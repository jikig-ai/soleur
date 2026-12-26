/**
 * Stage 0 Spike S4 (#9846) — Runtime-neutral RemoteQuery client implementing the
 * Claude Agent SDK `Query` surface consumed by `soleur-go-runner.ts` (`for await` + `close()`).
 *
 * Transport-neutral core: imports ONLY `./protocol`, `./framing`, and type-only
 * `@anthropic-ai/claude-agent-sdk` (enforced by Guard 1 in `boundary-guard.test.ts`).
 */
import type { Query, SDKMessage, SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import {
  INITIAL_CREDIT_BYTES,
  INITIAL_CREDIT_FRAMES,
  MAX_APPROVAL_TIMEOUT_MS,
  MAX_PENDING_APPROVALS,
  MIN_APPROVAL_TIMEOUT_MS,
  PROTOCOL_VERSION,
  ProtocolBackpressureViolationError,
  ProtocolFrameError,
  RemoteQueryCliExitError,
  RemoteQueryUnsupportedMethodError,
  type ApprovalDecisionFrame,
  type ApprovalKind,
  type ApprovalRequestFrame,
  type ExecutorToParentFrame,
  type FatalFrame,
  type ReadyFrame,
  type RemoteQueryInitPayload,
  type RemoteQueryTransport,
  type TransportExitInfo,
} from "./protocol";

export type RemoteQueryState =
  | "CONNECTING"
  | "CLAIMING"
  | "INITIALIZING"
  | "READY"
  | "DRAINING"
  | "CLOSING"
  | "CLOSED"
  | "FAILED";

export interface PendingApprovalDecision {
  readonly decision: "allow" | "deny";
  readonly selectedOption?: string;
  readonly grantPrefix?: string;
  readonly ackPostureMs?: number;
  readonly reason?: string;
}

export interface ApprovalHandlerContext {
  readonly request: ApprovalRequestFrame;
  readonly signal: AbortSignal;
}

export interface RemoteQueryApprovalHooks {
  /**
   * Called on parent when executor emits `approval_request`. Must resolve with a decision
   * or reject/abort when `signal` aborts (e.g. on executor death or `approval_cancel`).
   */
  handleApprovalRequest: (ctx: ApprovalHandlerContext) => Promise<PendingApprovalDecision>;
  /**
   * Called on ref-count 0 -> 1 (`true`) and 1 -> 0 (`false`, only while READY).
   * Mirrors `updateConversationStatus("waiting_for_user"/"active")` + `notifyAwaitingUser`.
   */
  onAwaitingUserChange?: (awaiting: boolean) => void;
  /**
   * Required gate before releasing `kind === "autonomous_disclosure"` (mirrors `verifyAutonomousAck`).
   */
  verifyAutonomousAck?: (requestId: string) => Promise<number> | number;
  /**
   * Invoked whenever a pending approval is cancelled due to executor crash/close/cancel.
   */
  onApprovalCancelled?: (requestId: string, reason: string, cancelledAtMs: number) => void;
}

export interface CreateRemoteQueryOptions {
  readonly transport: RemoteQueryTransport;
  readonly secret: string;
  readonly init: RemoteQueryInitPayload;
  readonly prompt: AsyncIterable<SDKUserMessage>;
  readonly approvalHooks?: RemoteQueryApprovalHooks;
  /**
   * Injectable fatal error mapper so core stays 100% free of `lib/supabase/*` while preserving
   * `RuntimeAuthError("denied_jti", msg)` and `SDK_STALE_RESUME_SESSION_ID` fidelity.
   */
  readonly mapFatalError?: (fatal: FatalFrame, init: RemoteQueryInitPayload) => Error;
  /**
   * Synchronously invoked inside `terminate()` with instance-identity safety to detach
   * parent registries before any async exit settles.
   */
  readonly onDetachRegistry?: (instance: RemoteQueryHandle) => void;
  readonly handshakeTimeoutMs?: number;
  readonly exitFlushGraceMs?: number;
  readonly sigkillGraceMs?: number;
}

export interface RemoteQueryStats {
  readonly maxObservedQueueFrames: number;
  readonly maxObservedQueueBytes: number;
  readonly totalSdkMessagesReceived: number;
  readonly totalSdkMessagesConsumed: number;
  readonly totalCreditsSent: number;
  readonly pendingApprovalsCount: number;
  readonly activeTimersCount: number;
  readonly state: RemoteQueryState;
}

export interface RemoteQueryHandle {
  readonly query: Query;
  readonly readyFrame: ReadyFrame;
  drain(graceMs?: number): Promise<void>;
  sendEgressState(args: { epoch: number; chainLive: boolean; revoked: boolean; reason?: string }): Promise<void>;
  getStats(): RemoteQueryStats;
  waitForClosed(): Promise<void>;
}

interface QueuedSdkMessage {
  readonly msg: SDKMessage;
  readonly bytes: number;
}

interface PendingApprovalEntry {
  readonly requestId: string;
  readonly kind: ApprovalKind;
  readonly options: readonly string[];
  readonly controller: AbortController;
  readonly safetyTimer: ReturnType<typeof setTimeout>;
  settled: boolean;
}

type TerminateOutcome = { readonly kind: "closed" } | { readonly kind: "failed"; readonly error: Error };

function unsupportedSdkMethod(methodName: string): () => Promise<never> {
  return async (): Promise<never> => {
    throw new RemoteQueryUnsupportedMethodError(methodName);
  };
}

function defaultMapFatalError(fatal: FatalFrame): Error {
  return new RemoteQueryCliExitError(`Executor fatal (${fatal.code}): ${fatal.message}`);
}

export async function createRemoteQuery(opts: CreateRemoteQueryOptions): Promise<RemoteQueryHandle> {
  const {
    transport,
    secret,
    init,
    prompt,
    approvalHooks,
    mapFatalError = defaultMapFatalError,
    onDetachRegistry,
    handshakeTimeoutMs = 10_000,
    exitFlushGraceMs = 75,
    sigkillGraceMs = 500,
  } = opts;

  let state: RemoteQueryState = "CONNECTING";
  const maxQueueFrames = Math.min(init.initialCreditFrames, INITIAL_CREDIT_FRAMES);
  const maxQueueBytes = Math.min(init.initialCreditBytes, INITIAL_CREDIT_BYTES);

  const recvQueue: QueuedSdkMessage[] = [];
  let recvQueueBytes = 0;
  let maxObservedQueueFrames = 0;
  let maxObservedQueueBytes = 0;
  let totalSdkMessagesReceived = 0;
  let totalSdkMessagesConsumed = 0;
  let totalCreditsSent = 0;
  let unreturnedFrames = 0;
  let unreturnedBytes = 0;

  let nextWaiter:
    | {
        resolve: (item: IteratorResult<SDKMessage, void>) => void;
        reject: (err: Error) => void;
      }
    | null = null;
  let terminalOutcome: TerminateOutcome | null = null;

  const pendingApprovals = new Map<string, PendingApprovalEntry>();
  const seenRequestIds = new Set<string>();
  let awaitingUserActive = false;

  const activeTimers = new Set<ReturnType<typeof setTimeout>>();
  const trackTimer = (fn: () => void, ms: number): ReturnType<typeof setTimeout> => {
    const t = setTimeout(() => {
      activeTimers.delete(t);
      fn();
    }, ms);
    t.unref();
    activeTimers.add(t);
    return t;
  };
  const cancelTimer = (t: ReturnType<typeof setTimeout> | null): void => {
    if (t !== null) {
      clearTimeout(t);
      activeTimers.delete(t);
    }
  };

  let childExitInfo: TransportExitInfo | null = null;
  let exitFlushTimer: ReturnType<typeof setTimeout> | null = null;
  let drainTimer: ReturnType<typeof setTimeout> | null = null;
  let sigkillTimer: ReturnType<typeof setTimeout> | null = null;
  let promptPumpStopped = false;
  let promptIterator: AsyncIterator<SDKUserMessage> | null = null;

  let closedResolve: (() => void) | null = null;
  const closedPromise = new Promise<void>((resolve) => {
    closedResolve = resolve;
  });

  // Handshake resolvers (settled before createRemoteQuery returns).
  let readyResolve: ((frame: ReadyFrame) => void) | null = null;
  let readyReject: ((err: Error) => void) | null = null;
  let claimAcked = false;
  const readyPromise = new Promise<ReadyFrame>((resolve, reject) => {
    readyResolve = resolve;
    readyReject = reject;
  });

  // Placeholder handle ref so onDetachRegistry receives exact handle identity.
  let handleRef: RemoteQueryHandle | null = null;

  const safeSend = (frame: Parameters<RemoteQueryTransport["send"]>[0]): void => {
    transport.send(frame).catch(() => {
      // Transport teardown handles send errors on closed sockets cleanly.
    });
  };

  const maybeReplenishCredits = (): void => {
    if (state !== "READY" && state !== "DRAINING") return;
    if (unreturnedFrames <= 0 && unreturnedBytes <= 0) return;
    const frameThreshold = Math.max(1, Math.floor(maxQueueFrames / 4));
    const byteThreshold = Math.max(1024, Math.floor(maxQueueBytes / 4));
    if (unreturnedFrames >= frameThreshold || unreturnedBytes >= byteThreshold || recvQueue.length === 0) {
      const addFrames = Math.min(unreturnedFrames, INITIAL_CREDIT_FRAMES);
      const addBytes = Math.min(Math.max(unreturnedBytes, 1), INITIAL_CREDIT_BYTES);
      unreturnedFrames -= addFrames;
      unreturnedBytes = Math.max(0, unreturnedBytes - addBytes);
      totalCreditsSent += 1;
      safeSend({ type: "credit", addFrames, addBytes });
    }
  };

  const updateAwaitingRefCount = (allowRestoreToActive: boolean): void => {
    const count = pendingApprovals.size;
    if (count > 0 && !awaitingUserActive) {
      awaitingUserActive = true;
      approvalHooks?.onAwaitingUserChange?.(true);
    } else if (count === 0 && awaitingUserActive) {
      awaitingUserActive = false;
      if (allowRestoreToActive && state === "READY") {
        approvalHooks?.onAwaitingUserChange?.(false);
      }
    }
  };

  const cancelAllPendingApprovals = (reason: string): void => {
    const nowMs = Date.now();
    for (const [requestId, entry] of pendingApprovals.entries()) {
      if (entry.settled) continue;
      entry.settled = true;
      cancelTimer(entry.safetyTimer);
      pendingApprovals.delete(requestId);
      entry.controller.abort(new RemoteQueryCliExitError(reason));
      approvalHooks?.onApprovalCancelled?.(requestId, reason, nowMs);
    }
    awaitingUserActive = false;
  };

  const terminate = (outcome: TerminateOutcome, optsArg?: { sendCloseFrame?: boolean }): void => {
    if (terminalOutcome !== null) {
      return;
    }
    terminalOutcome = outcome;
    state = outcome.kind === "closed" ? "CLOSED" : "FAILED";
    promptPumpStopped = true;

    cancelTimer(exitFlushTimer);
    exitFlushTimer = null;
    cancelTimer(drainTimer);
    drainTimer = null;

    // Synchronously detach parent registries with instance-identity guard before async cleanup.
    if (handleRef !== null) {
      onDetachRegistry?.(handleRef);
    }

    // Immediately cancel 100% of pending approval gates.
    cancelAllPendingApprovals(
      outcome.kind === "failed" ? outcome.error.message : "RemoteQuery closed",
    );

    // Stop prompt iterator cleanly (never throw unhandled rejection).
    if (promptIterator && typeof promptIterator.return === "function") {
      try {
        void Promise.resolve(promptIterator.return()).catch(() => {
          // Best-effort prompt iterator teardown.
        });
      } catch {
        // Best-effort prompt iterator teardown.
      }
    }

    // Settle handshake if still in flight.
    if (readyReject !== null) {
      const rejectFn = readyReject;
      readyReject = null;
      readyResolve = null;
      rejectFn(
        outcome.kind === "failed"
          ? outcome.error
          : new RemoteQueryCliExitError("RemoteQuery closed before ready"),
      );
    }

    // Settle any blocked .next() waiter.
    if (nextWaiter !== null) {
      const waiter = nextWaiter;
      nextWaiter = null;
      if (outcome.kind === "closed") {
        waiter.resolve({ value: undefined, done: true });
      } else {
        waiter.reject(outcome.error);
      }
    }

    if (optsArg?.sendCloseFrame) {
      safeSend({ type: "close", reason: "parent_close" });
    }

    // Destroy transport and schedule bounded SIGTERM -> SIGKILL child reaper if still alive.
    try {
      transport.destroy();
    } catch {
      // Transport already destroyed.
    }

    if (childExitInfo === null && typeof transport.signalChild === "function") {
      try {
        transport.signalChild("SIGTERM");
      } catch {
        // Child already exited.
      }
      sigkillTimer = trackTimer(() => {
        sigkillTimer = null;
        if (childExitInfo === null) {
          try {
            transport.signalChild?.("SIGKILL");
          } catch {
            // Child exited right before SIGKILL.
          }
        }
      }, sigkillGraceMs);
    }

    closedResolve?.();
  };

  const handleInboundApprovalRequest = (frame: ApprovalRequestFrame): void => {
    if (state !== "READY" && state !== "DRAINING") {
      return;
    }
    if (seenRequestIds.has(frame.requestId)) {
      terminate({
        kind: "failed",
        error: new ProtocolFrameError("schema_invalid", `Duplicate approval requestId '${frame.requestId}'`),
      });
      return;
    }
    if (pendingApprovals.size >= MAX_PENDING_APPROVALS) {
      terminate({
        kind: "failed",
        error: new ProtocolFrameError(
          "schema_invalid",
          `Pending approvals cap (${MAX_PENDING_APPROVALS}) exceeded`,
        ),
      });
      return;
    }
    seenRequestIds.add(frame.requestId);

    const clampedTimeoutMs = Math.min(
      MAX_APPROVAL_TIMEOUT_MS,
      Math.max(MIN_APPROVAL_TIMEOUT_MS, frame.timeoutMs),
    );
    const controller = new AbortController();
    const safetyTimer = trackTimer(() => {
      const existing = pendingApprovals.get(frame.requestId);
      if (!existing || existing.settled) return;
      existing.settled = true;
      pendingApprovals.delete(frame.requestId);
      controller.abort(new Error("Approval safety timeout elapsed"));
      updateAwaitingRefCount(true);
      safeSend({
        type: "approval_decision",
        requestId: frame.requestId,
        kind: frame.kind,
        decision: "deny",
        reason: "approval_timeout",
      });
    }, clampedTimeoutMs + 5_000);

    const entry: PendingApprovalEntry = {
      requestId: frame.requestId,
      kind: frame.kind,
      options: frame.options,
      controller,
      safetyTimer,
      settled: false,
    };
    pendingApprovals.set(frame.requestId, entry);
    updateAwaitingRefCount(true);

    if (!approvalHooks) {
      entry.settled = true;
      cancelTimer(safetyTimer);
      pendingApprovals.delete(frame.requestId);
      updateAwaitingRefCount(true);
      safeSend({
        type: "approval_decision",
        requestId: frame.requestId,
        kind: frame.kind,
        decision: "deny",
        reason: "no_approval_handler",
      });
      return;
    }

    void approvalHooks
      .handleApprovalRequest({ request: frame, signal: controller.signal })
      .then(async (res) => {
        if (entry.settled || terminalOutcome !== null) return;

        // Validate selectedOption against offered options if provided.
        if (res.selectedOption !== undefined && !entry.options.includes(res.selectedOption)) {
          entry.settled = true;
          cancelTimer(safetyTimer);
          pendingApprovals.delete(frame.requestId);
          updateAwaitingRefCount(true);
          safeSend({
            type: "approval_decision",
            requestId: frame.requestId,
            kind: frame.kind,
            decision: "deny",
            reason: "invalid_option_selection",
          });
          return;
        }

        let ackPostureMs: number | undefined = res.ackPostureMs;
        if (frame.kind === "autonomous_disclosure" && res.decision === "allow") {
          if (approvalHooks.verifyAutonomousAck) {
            try {
              ackPostureMs = await approvalHooks.verifyAutonomousAck(frame.requestId);
            } catch {
              ackPostureMs = undefined;
            }
          }
          // Fail closed if ackPostureMs is missing or non-finite/non-positive (ADR learning).
          if (typeof ackPostureMs !== "number" || !Number.isFinite(ackPostureMs) || ackPostureMs <= 0) {
            entry.settled = true;
            cancelTimer(safetyTimer);
            pendingApprovals.delete(frame.requestId);
            updateAwaitingRefCount(true);
            safeSend({
              type: "approval_decision",
              requestId: frame.requestId,
              kind: frame.kind,
              decision: "deny",
              reason: "invalid_ack_posture",
            });
            return;
          }
        }

        if (entry.settled || terminalOutcome !== null) return;
        entry.settled = true;
        cancelTimer(safetyTimer);
        pendingApprovals.delete(frame.requestId);
        updateAwaitingRefCount(true);

        const decisionFrame: ApprovalDecisionFrame = {
          type: "approval_decision",
          requestId: frame.requestId,
          kind: frame.kind,
          decision: res.decision,
          ...(res.selectedOption !== undefined ? { selectedOption: res.selectedOption } : {}),
          ...(res.grantPrefix !== undefined ? { grantPrefix: res.grantPrefix } : {}),
          ...(ackPostureMs !== undefined ? { ackPostureMs } : {}),
          ...(res.reason !== undefined ? { reason: res.reason } : {}),
        };
        safeSend(decisionFrame);

        if (frame.kind === "autonomous_disclosure" && res.decision === "allow" && ackPostureMs !== undefined) {
          safeSend({ type: "ack_posture", ackPostureMs });
        }
      })
      .catch((err: unknown) => {
        if (entry.settled || terminalOutcome !== null) return;
        entry.settled = true;
        cancelTimer(safetyTimer);
        pendingApprovals.delete(frame.requestId);
        updateAwaitingRefCount(true);
        const reason = err instanceof Error ? err.message.slice(0, 200) : "approval_handler_failed";
        safeSend({
          type: "approval_decision",
          requestId: frame.requestId,
          kind: frame.kind,
          decision: "deny",
          reason,
        });
      });
  };

  const handleInboundFrame = (frame: ExecutorToParentFrame, byteLength: number): void => {
    if (terminalOutcome !== null) return;

    switch (frame.type) {
      case "claim_ack": {
        if (state !== "CLAIMING" || claimAcked) {
          terminate({
            kind: "failed",
            error: new ProtocolFrameError("schema_invalid", `Unexpected claim_ack in state ${state}`),
          });
          return;
        }
        claimAcked = true;
        state = "INITIALIZING";
        safeSend({ type: "init", payload: init });
        return;
      }

      case "ready": {
        if (state !== "INITIALIZING") {
          terminate({
            kind: "failed",
            error: new ProtocolFrameError("schema_invalid", `Unexpected ready in state ${state}`),
          });
          return;
        }
        state = "READY";
        if (readyResolve !== null) {
          const resolveFn = readyResolve;
          readyResolve = null;
          readyReject = null;
          resolveFn(frame);
        }
        return;
      }

      case "sdk_message": {
        if (state !== "READY" && state !== "DRAINING") {
          return;
        }
        totalSdkMessagesReceived += 1;
        const msg = frame.message as unknown as SDKMessage;
        if (nextWaiter !== null && recvQueue.length === 0) {
          const waiter = nextWaiter;
          nextWaiter = null;
          totalSdkMessagesConsumed += 1;
          unreturnedFrames += 1;
          unreturnedBytes += byteLength;
          maybeReplenishCredits();
          waiter.resolve({ value: msg, done: false });
          return;
        }
        // Fail-closed fuse against a rogue credit-ignoring peer.
        if (recvQueue.length + 1 > maxQueueFrames || recvQueueBytes + byteLength > maxQueueBytes) {
          terminate({
            kind: "failed",
            error: new ProtocolBackpressureViolationError(
              recvQueue.length + 1,
              recvQueueBytes + byteLength,
              `Executor exceeded credit window (${recvQueue.length + 1} frames / ${recvQueueBytes + byteLength} bytes > ${maxQueueFrames} / ${maxQueueBytes})`,
            ),
          });
          return;
        }
        recvQueue.push({ msg, bytes: byteLength });
        recvQueueBytes += byteLength;
        if (recvQueue.length > maxObservedQueueFrames) {
          maxObservedQueueFrames = recvQueue.length;
        }
        if (recvQueueBytes > maxObservedQueueBytes) {
          maxObservedQueueBytes = recvQueueBytes;
        }
        return;
      }

      case "approval_request": {
        handleInboundApprovalRequest(frame);
        return;
      }

      case "approval_cancel": {
        const entry = pendingApprovals.get(frame.requestId);
        if (!entry || entry.settled) return;
        entry.settled = true;
        cancelTimer(entry.safetyTimer);
        pendingApprovals.delete(frame.requestId);
        entry.controller.abort(new Error(frame.reason));
        approvalHooks?.onApprovalCancelled?.(frame.requestId, frame.reason, Date.now());
        updateAwaitingRefCount(true);
        return;
      }

      case "fatal": {
        // Dual-Signal Precedence: buffered fatal frame beats bare child exit.
        const mapped = mapFatalError(frame, init);
        terminate({ kind: "failed", error: mapped });
        return;
      }

      case "exit": {
        if (state === "CLOSING" || state === "DRAINING") {
          terminate({ kind: "closed" });
          return;
        }
        if (frame.reason === "completed" && frame.code === 0) {
          terminate({ kind: "closed" });
          return;
        }
        // Unsolicited exit (e.g. external SIGTERM) while READY MUST throw CLI-exit-equivalent!
        terminate({
          kind: "failed",
          error: new RemoteQueryCliExitError(
            `Executor exited unexpectedly (reason=${frame.reason}, code=${frame.code})`,
            frame.code,
            frame.reason === "sigterm" ? "SIGTERM" : null,
          ),
        });
        return;
      }
    }
  };

  transport.onFrame((frame, byteLength) => {
    handleInboundFrame(frame, byteLength);
  });

  transport.onError((err) => {
    if (state === "CLOSING" || state === "CLOSED") return;
    terminate({ kind: "failed", error: err });
  });

  transport.onClose(() => {
    if (terminalOutcome !== null) return;
    if (state === "CLOSING" || state === "DRAINING") {
      terminate({ kind: "closed" });
      return;
    }
    const detail = childExitInfo
      ? `code=${String(childExitInfo.code)} signal=${String(childExitInfo.signal)}`
      : "unexpected EOF";
    terminate({
      kind: "failed",
      error: new RemoteQueryCliExitError(
        `Executor transport closed unexpectedly (${detail})`,
        childExitInfo?.code ?? null,
        childExitInfo?.signal ?? null,
      ),
    });
  });

  transport.onChildExit?.((info) => {
    childExitInfo = info;
    cancelTimer(sigkillTimer);
    sigkillTimer = null;
    if (terminalOutcome !== null) return;
    if (state === "CLOSING") {
      terminate({ kind: "closed" });
      return;
    }
    // Dual-Signal Precedence: allow brief flush grace for any buffered fatal frame on socket.
    if (exitFlushTimer === null) {
      exitFlushTimer = trackTimer(() => {
        exitFlushTimer = null;
        if (terminalOutcome !== null) return;
        terminate({
          kind: "failed",
          error: new RemoteQueryCliExitError(
            `Executor process exited unexpectedly (code=${String(info.code)}, signal=${String(info.signal)})`,
            info.code,
            info.signal,
          ),
        });
      }, exitFlushGraceMs);
    }
  });

  // Handshake: CLAIM -> CLAIM_ACK -> INIT -> READY (awaited inside queryFactory).
  state = "CLAIMING";
  const handshakeTimer = trackTimer(() => {
    terminate({
      kind: "failed",
      error: new RemoteQueryCliExitError(
        `Executor handshake timed out after ${handshakeTimeoutMs}ms in state ${state}`,
      ),
    });
  }, handshakeTimeoutMs);

  let readyFrame: ReadyFrame;
  try {
    await transport.send({
      type: "claim",
      protocolVersion: PROTOCOL_VERSION,
      sessionId: init.sessionId,
      secret,
    });
    readyFrame = await readyPromise;
  } catch (err) {
    cancelTimer(handshakeTimer);
    const error = err instanceof Error ? err : new RemoteQueryCliExitError(String(err));
    terminate({ kind: "failed", error });
    throw error;
  }
  cancelTimer(handshakeTimer);

  // Start supervised background prompt pump (never blocks queryFactory return).
  const startPromptPump = (): void => {
    void (async () => {
      let seq = 0;
      try {
        promptIterator = prompt[Symbol.asyncIterator]();
        while (!promptPumpStopped && state === "READY") {
          const next = await promptIterator.next();
          if (promptPumpStopped || state !== "READY") break;
          if (next.done) {
            safeSend({ type: "input_eof" });
            break;
          }
          await transport.send({
            type: "user_message",
            seq,
            message: next.value as unknown as Record<string, unknown>,
          });
          seq += 1;
        }
      } catch {
        // Post-close / post-crash write rejections are absorbed cleanly.
      }
    })();
  };
  startPromptPump();

  const pullNextMessage = (): Promise<IteratorResult<SDKMessage, void>> => {
    if (recvQueue.length > 0) {
      const item = recvQueue.shift() as QueuedSdkMessage;
      recvQueueBytes -= item.bytes;
      totalSdkMessagesConsumed += 1;
      unreturnedFrames += 1;
      unreturnedBytes += item.bytes;
      maybeReplenishCredits();
      return Promise.resolve({ value: item.msg, done: false });
    }
    if (terminalOutcome !== null) {
      if (terminalOutcome.kind === "closed") {
        return Promise.resolve({ value: undefined, done: true });
      }
      return Promise.reject(terminalOutcome.error);
    }
    return new Promise<IteratorResult<SDKMessage, void>>((resolve, reject) => {
      nextWaiter = { resolve, reject };
    });
  };

  async function* messageGenerator(): AsyncGenerator<SDKMessage, void> {
    try {
      while (true) {
        const next = await pullNextMessage();
        if (next.done) {
          return;
        }
        yield next.value;
      }
    } finally {
      if (terminalOutcome === null) {
        state = "CLOSING";
        terminate({ kind: "closed" }, { sendCloseFrame: true });
      }
    }
  }

  const gen = messageGenerator();

  const close = (): void => {
    if (terminalOutcome !== null) return;
    state = "CLOSING";
    terminate({ kind: "closed" }, { sendCloseFrame: true });
  };

  // Attach all unused SDK Query control methods cleanly via typed Promise<never> helper (zero `as any`).
  const query: Query = Object.assign(gen, {
    interrupt: unsupportedSdkMethod("interrupt"),
    setPermissionMode: unsupportedSdkMethod("setPermissionMode"),
    setMcpPermissionModeOverride: unsupportedSdkMethod("setMcpPermissionModeOverride"),
    setModel: unsupportedSdkMethod("setModel"),
    setMaxThinkingTokens: unsupportedSdkMethod("setMaxThinkingTokens"),
    applyFlagSettings: unsupportedSdkMethod("applyFlagSettings"),
    updateSettings: unsupportedSdkMethod("updateSettings"),
    initializationResult: unsupportedSdkMethod("initializationResult"),
    reinitialize: unsupportedSdkMethod("reinitialize"),
    supportedCommands: unsupportedSdkMethod("supportedCommands"),
    supportedModels: unsupportedSdkMethod("supportedModels"),
    supportedAgents: unsupportedSdkMethod("supportedAgents"),
    mcpServerStatus: unsupportedSdkMethod("mcpServerStatus"),
    getContextUsage: unsupportedSdkMethod("getContextUsage"),
    usage_EXPERIMENTAL_MAY_CHANGE_DO_NOT_RELY_ON_THIS_API_YET: unsupportedSdkMethod(
      "usage_EXPERIMENTAL_MAY_CHANGE_DO_NOT_RELY_ON_THIS_API_YET",
    ),
    readFile: unsupportedSdkMethod("readFile"),
    reloadPlugins: unsupportedSdkMethod("reloadPlugins"),
    reloadSkills: unsupportedSdkMethod("reloadSkills"),
    reloadOutputStyles: unsupportedSdkMethod("reloadOutputStyles"),
    accountInfo: unsupportedSdkMethod("accountInfo"),
    rewindFiles: unsupportedSdkMethod("rewindFiles"),
    seedReadState: unsupportedSdkMethod("seedReadState"),
    reconnectMcpServer: unsupportedSdkMethod("reconnectMcpServer"),
    toggleMcpServer: unsupportedSdkMethod("toggleMcpServer"),
    readMcpResource: unsupportedSdkMethod("readMcpResource"),
    setMcpServers: unsupportedSdkMethod("setMcpServers"),
    streamInput: unsupportedSdkMethod("streamInput"),
    stopTask: unsupportedSdkMethod("stopTask"),
    backgroundTasks: unsupportedSdkMethod("backgroundTasks"),
    close,
  }) satisfies Query;

  const drain = async (graceMs: number = 2_000): Promise<void> => {
    if (terminalOutcome !== null) return;
    state = "DRAINING";
    promptPumpStopped = true;
    safeSend({ type: "drain", graceMs });
    drainTimer = trackTimer(() => {
      drainTimer = null;
      if (terminalOutcome === null) {
        terminate({
          kind: "failed",
          error: new RemoteQueryCliExitError(`Executor drain timed out after ${graceMs}ms`),
        });
      }
    }, graceMs + 500);
    await closedPromise;
  };

  const sendEgressState = async (args: {
    epoch: number;
    chainLive: boolean;
    revoked: boolean;
    reason?: string;
  }): Promise<void> => {
    if (state !== "READY" && state !== "DRAINING") return;
    await transport.send({
      type: "egress_state",
      epoch: args.epoch,
      chainLive: args.chainLive,
      revoked: args.revoked,
      ...(args.reason !== undefined ? { reason: args.reason } : {}),
    });
  };

  const handle: RemoteQueryHandle = {
    query,
    readyFrame,
    drain,
    sendEgressState,
    getStats: (): RemoteQueryStats => ({
      maxObservedQueueFrames,
      maxObservedQueueBytes,
      totalSdkMessagesReceived,
      totalSdkMessagesConsumed,
      totalCreditsSent,
      pendingApprovalsCount: pendingApprovals.size,
      activeTimersCount: activeTimers.size,
      state,
    }),
    waitForClosed: () => closedPromise,
  };
  handleRef = handle;

  return handle;
}
