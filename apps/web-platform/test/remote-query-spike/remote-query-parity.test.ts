/**
 * Stage 0 Spike S4 (#9846) — Differential Parity, Collapsed Approvals + Latency Benchmark,
 * Crash Equivalence + Gate Cancellation, Error Fidelity, Claim Auth, mTLS Negative Controls
 * (against real `createFramedMtlsServer` with positive control), Drain/SIGTERM Teardown,
 * Instance-Identity Detach Guard, & Protocol Unit Negative Controls (T-I1..T-I4, T-U2).
 *
 * Runs over BOTH `SocketpairTransport` (inherited fd-3 anonymous socketpair) and
 * `FramedMtlsTransport` (TLS 1.3 mutual-TLS with dual ephemeral ECDSA P-256 roots).
 */
import type { Query, SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import { once } from "node:events";
import tls from "node:tls";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("@/server/revocation-emit", () => ({
  lookupRevocationStatusSafe: vi.fn(async () => ({
    reason: "synthetic_jti_revoked",
    deniedAt: "2026-12-26T00:00:00.000Z",
  })),
}));

import { RuntimeAuthError } from "@/lib/supabase/tenant";
import { tapAgentAuthFailure } from "@/server/agent-auth-failure";
import { SDK_STALE_RESUME_SESSION_ID } from "@/server/claude-error-signatures";
import { mintLeaf, mintRoot } from "@/server/egress-chain/x509";
import {
  createSoleurGoRunner,
  type DispatchEvents,
  type QueryFactoryArgs,
  type SoleurGoRunner,
  type WorkflowEnd,
} from "@/server/soleur-go-runner";
import {
  buildAuthFailureMessages,
  buildTurn1Messages,
  buildTurn2Messages,
  SYNTHETIC_CONVERSATION_ID,
  SYNTHETIC_SESSION_ID,
  SYNTHETIC_USER_ID,
  SYNTHETIC_WORKSPACE_ID,
} from "./fixtures/recorded-sdk-stream";
import {
  attachUnsupportedQueryMethods,
  INITIAL_CREDIT_BYTES,
  INITIAL_CREDIT_FRAMES,
  MAX_PENDING_APPROVALS,
  PROTOCOL_VERSION,
  ProtocolFrameError,
  RemoteQueryCliExitError,
  RemoteQueryUnsupportedMethodError,
  type ExecutorToParentFrame,
  type FatalFrame,
  type ParentToExecutorFrame,
  type RemoteQueryInitPayload,
  type RemoteQueryTransport,
} from "./protocol";
import {
  createRemoteQuery,
  type RemoteQueryApprovalHooks,
  type RemoteQueryHandle,
} from "./remote-query";
import {
  createFramedMtlsServer,
  mintEphemeralMtlsBundle,
  spawnFramedMtlsWorker,
  spawnSocketpairWorker,
  type SpawnedTransportSession,
} from "./transports";

type TransportKind = "socketpair" | "mtls";

function logBenchmark(payload: Record<string, unknown>): void {
  const flag = process.env.S4_BENCHMARK_LOG;
  if (flag && flag !== "0" && flag !== "false") {
    console.info("S4_BENCHMARK_JSON:", JSON.stringify(payload));
  }
}

interface RecordedDispatchEvents {
  texts: string[];
  toolUses: Array<{ name: string; input: Record<string, unknown>; toolUseId: string }>;
  toolResults: Array<{ toolUseId: string; command: string; output: string; isError?: boolean }>;
  toolProgress: Array<{ toolUseId: string; toolName: string; elapsedSeconds: number }>;
  results: Array<{
    totalCostUsd: number;
    usage: {
      input_tokens: number;
      output_tokens: number;
      cache_read_input_tokens: number;
      cache_creation_input_tokens: number;
    };
  }>;
  turnEnds: Array<{ authFailure?: boolean } | undefined>;
  authFailures: unknown[];
  sessionIds: string[];
  workflows: string[];
  workflowEnds: WorkflowEnd[];
  staleResumes: Array<{ deadSessionId: string; lastBlockKind: "text" | "tool_use" | null }>;
}

function createEventRecorder(): {
  recorded: RecordedDispatchEvents;
  events: DispatchEvents;
  waitForTurnEnd: () => Promise<void>;
  waitForWorkflowEnd: () => Promise<WorkflowEnd>;
  waitForStaleResume: () => Promise<{ deadSessionId: string; lastBlockKind: "text" | "tool_use" | null }>;
} {
  const recorded: RecordedDispatchEvents = {
    texts: [],
    toolUses: [],
    toolResults: [],
    toolProgress: [],
    results: [],
    turnEnds: [],
    authFailures: [],
    sessionIds: [],
    workflows: [],
    workflowEnds: [],
    staleResumes: [],
  };
  let turnEndResolve: (() => void) | null = null;
  let workflowEndResolve: ((end: WorkflowEnd) => void) | null = null;
  let staleResumeResolve:
    | ((info: { deadSessionId: string; lastBlockKind: "text" | "tool_use" | null }) => void)
    | null = null;

  const events: DispatchEvents = {
    onText: (text) => recorded.texts.push(text),
    onToolUse: (block) => recorded.toolUses.push(block),
    onToolResult: (block) => recorded.toolResults.push(block),
    onToolProgress: (block) => recorded.toolProgress.push(block),
    onResult: (res) => recorded.results.push(res),
    onTextTurnEnd: (turn) => {
      recorded.turnEnds.push(turn);
      turnEndResolve?.();
      turnEndResolve = null;
    },
    onAgentAuthFailure: (frame) => recorded.authFailures.push(frame),
    onSessionIdCaptured: (sid) => recorded.sessionIds.push(sid),
    onWorkflowDetected: (wf) => recorded.workflows.push(wf),
    onWorkflowEnded: (end) => {
      recorded.workflowEnds.push(end);
      workflowEndResolve?.(end);
      workflowEndResolve = null;
    },
    onStaleResume: (info) => {
      recorded.staleResumes.push(info);
      staleResumeResolve?.(info);
      staleResumeResolve = null;
    },
  };

  return {
    recorded,
    events,
    waitForTurnEnd: () =>
      recorded.turnEnds.length > 0
        ? Promise.resolve()
        : new Promise<void>((resolve) => {
            turnEndResolve = resolve;
          }),
    waitForWorkflowEnd: () =>
      recorded.workflowEnds.length > 0
        ? Promise.resolve(recorded.workflowEnds[recorded.workflowEnds.length - 1])
        : new Promise<WorkflowEnd>((resolve) => {
            workflowEndResolve = resolve;
          }),
    waitForStaleResume: () =>
      recorded.staleResumes.length > 0
        ? Promise.resolve(recorded.staleResumes[0])
        : new Promise((resolve) => {
            staleResumeResolve = resolve;
          }),
  };
}

function buildBaseInit(overrides?: Partial<RemoteQueryInitPayload>): RemoteQueryInitPayload {
  return {
    sessionId: SYNTHETIC_SESSION_ID,
    conversationId: SYNTHETIC_CONVERSATION_ID,
    persona: "command_center",
    workspaceId: SYNTHETIC_WORKSPACE_ID,
    resolvedCwd: "/workspaces/s4-synthetic",
    systemPrompt: "Synthetic S4 system prompt",
    credentialHandle: "s4-cred-handle-001",
    authScheme: "api_key",
    bashAutonomous: false,
    autonomousAckAtMs: null,
    sdkHygiene: {
      settingSources: [],
      claudeConfigDir: "/var/lib/soleur/claude-config/s4-synthetic",
      disableAutoMemory: "1",
      fineGrainedToolStreaming: "1",
      byteStreamIdleTimeoutMs: "180000",
      allowedTools: ["Read", "Grep", "Glob", "AskUserQuestion"],
      disallowedTools: ["Edit", "Write"],
    },
    initialCreditFrames: INITIAL_CREDIT_FRAMES,
    initialCreditBytes: INITIAL_CREDIT_BYTES,
    ...overrides,
  };
}

function mapSpikeFatalError(fatal: FatalFrame, init: RemoteQueryInitPayload): Error {
  if (fatal.code === "runtime_auth_denied_jti") {
    return new RuntimeAuthError("denied_jti", fatal.message);
  }
  if (fatal.code === "stale_resume" && init.resumeSessionId) {
    return new Error(`${SDK_STALE_RESUME_SESSION_ID}: ${fatal.message}`);
  }
  return new RemoteQueryCliExitError(`Executor fatal (${fatal.code}): ${fatal.message}`);
}

function createInProcessOracleQuery(turns: SDKMessage[][], prompt: QueryFactoryArgs["prompt"]): Query {
  let closed = false;
  async function* run(): AsyncGenerator<SDKMessage, void> {
    let idx = 0;
    for await (const _userMsg of prompt) {
      void _userMsg;
      if (closed) return;
      const batch = turns[idx] ?? [];
      idx += 1;
      for (const msg of batch) {
        if (closed) return;
        yield msg;
      }
    }
  }
  return attachUnsupportedQueryMethods(run(), () => {
    closed = true;
  });
}

function percentile(sorted: readonly number[], p: number): number {
  if (sorted.length === 0) return 0;
  const idx = Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1);
  return sorted[Math.max(0, idx)];
}

async function spawnTransport(
  kind: TransportKind,
  opts?: { secret?: string; idleTimeoutMs?: number },
): Promise<SpawnedTransportSession> {
  return kind === "socketpair" ? await spawnSocketpairWorker(opts) : await spawnFramedMtlsWorker(opts);
}

/** In-memory transport for fast deterministic unit testing of RemoteQuery state-machine edges. */
function createInMemoryTransport(): {
  transport: RemoteQueryTransport;
  sent: ParentToExecutorFrame[];
  emitFrame: (frame: ExecutorToParentFrame, byteLength?: number) => void;
  emitClose: () => void;
} {
  const sent: ParentToExecutorFrame[] = [];
  let frameHandler: ((frame: ExecutorToParentFrame, byteLength: number) => void) | null = null;
  let closeHandler: (() => void) | null = null;
  let destroyed = false;

  const transport: RemoteQueryTransport = {
    kind: "socketpair",
    async send(frame) {
      if (destroyed) throw new Error("closed");
      sent.push(frame);
      if (frame.type === "claim") {
        queueMicrotask(() => {
          frameHandler?.({ type: "claim_ack", protocolVersion: PROTOCOL_VERSION, workerPid: 1234 }, 48);
        });
      } else if (frame.type === "init") {
        queueMicrotask(() => {
          frameHandler?.(
            {
              type: "ready",
              authContext: {
                runner: "cc-soleur-go",
                credential_scheme: frame.payload.authScheme,
                auth_env_present: "false",
                seccomp_artifact: "base",
                has_egress: "false",
                sandbox: "on",
                outer_wrap: "true",
              },
              hygieneVerified: {
                settingSourcesCount: 0,
                claudeConfigDir: frame.payload.sdkHygiene.claudeConfigDir,
                disableAutoMemory: "1",
                fineGrainedToolStreaming: "1",
                byteStreamIdleTimeoutMs: "180000",
                cwd: frame.payload.resolvedCwd,
                allowedToolsCount: frame.payload.sdkHygiene.allowedTools.length,
                disallowedToolsCount: frame.payload.sdkHygiene.disallowedTools.length,
              },
            },
            200,
          );
        });
      }
    },
    onFrame(h) {
      frameHandler = h;
    },
    onError() {
      // Unused in mock.
    },
    onClose(h) {
      closeHandler = h;
    },
    destroy() {
      destroyed = true;
    },
  };

  return {
    transport,
    sent,
    emitFrame: (frame, byteLength = 64) => frameHandler?.(frame, byteLength),
    emitClose: () => closeHandler?.(),
  };
}

const activeSessions: SpawnedTransportSession[] = [];
const activeRunners: SoleurGoRunner[] = [];
function trackRunner(runner: SoleurGoRunner): SoleurGoRunner {
  activeRunners.push(runner);
  return runner;
}

afterEach(() => {
  while (activeRunners.length > 0) {
    activeRunners.pop()?.closeAllForShutdown();
  }
  while (activeSessions.length > 0) {
    activeSessions.pop()?.cleanup();
  }
});

describe.each<TransportKind>(["socketpair", "mtls"])("S4 RemoteQuery over %s transport", (transportKind) => {
  it("T-I1: achieves 100% multi-turn DispatchEvents parity vs in-process oracle and supports tapAgentAuthFailure", async () => {
    const turn1 = buildTurn1Messages();
    const turn2 = buildTurn2Messages();

    const oracleRunner = trackRunner(
      createSoleurGoRunner({
        queryFactory: (args) => createInProcessOracleQuery([turn1, turn2], args.prompt),
      }),
    );
    const oracleRec1 = createEventRecorder();
    const oracleRes1 = await oracleRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 1 check",
      currentRouting: { kind: "soleur_go_pending" },
      events: oracleRec1.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await oracleRec1.waitForTurnEnd();

    const oracleRec2 = createEventRecorder();
    const oracleRes2 = await oracleRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 2 warm reuse",
      currentRouting: { kind: "soleur_go_pending" },
      events: oracleRec2.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await oracleRec2.waitForTurnEnd();
    oracleRunner.closeConversation(SYNTHETIC_CONVERSATION_ID);

    // Non-empty oracle baseline assertions (prevents vacuous [] === []).
    expect(oracleRec1.recorded.texts.length).toBeGreaterThan(0);
    expect(oracleRec1.recorded.toolUses.length).toBeGreaterThan(0);
    expect(oracleRec1.recorded.toolResults.length).toBeGreaterThan(0);
    expect(oracleRec1.recorded.toolProgress.length).toBeGreaterThan(0);
    expect(oracleRec1.recorded.results).toHaveLength(1);
    expect(oracleRec1.recorded.sessionIds).toEqual([SYNTHETIC_SESSION_ID]);
    expect(oracleRec2.recorded.texts.length).toBeGreaterThan(0);
    expect(oracleRec2.recorded.results).toHaveLength(1);

    const observedByTap: unknown[] = [];
    let capturedHandle: RemoteQueryHandle | null = null;
    const remoteRunner = trackRunner(
      createSoleurGoRunner({
        queryFactory: async (args) => {
          const session = await spawnTransport(transportKind);
          activeSessions.push(session);
          const handle = await createRemoteQuery({
            transport: session.transport,
            secret: session.secret,
            init: buildBaseInit({
              scenario: "replay",
              scenarioConfig: { turns: [turn1, turn2] },
            }),
            prompt: args.prompt,
            mapFatalError: mapSpikeFatalError,
          });
          capturedHandle = handle;
          return tapAgentAuthFailure(handle.query, {
            observe: (m) => {
              observedByTap.push(m);
            },
          });
        },
      }),
    );

    const remoteRec1 = createEventRecorder();
    const remoteRes1 = await remoteRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 1 check",
      currentRouting: { kind: "soleur_go_pending" },
      events: remoteRec1.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await remoteRec1.waitForTurnEnd();

    const remoteRec2 = createEventRecorder();
    const remoteRes2 = await remoteRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 2 warm reuse",
      currentRouting: { kind: "soleur_go_pending" },
      events: remoteRec2.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await remoteRec2.waitForTurnEnd();

    remoteRunner.closeConversation(SYNTHETIC_CONVERSATION_ID);
    const verifiedHandle = capturedHandle as RemoteQueryHandle | null;
    expect(verifiedHandle).not.toBeNull();
    if (verifiedHandle !== null) {
      await verifiedHandle.waitForClosed();
      expect(verifiedHandle.readyFrame.authContext.runner).toBe("cc-soleur-go");
      expect(verifiedHandle.readyFrame.hygieneVerified).toMatchObject({
        settingSourcesCount: 0,
        disableAutoMemory: "1",
        fineGrainedToolStreaming: "1",
        byteStreamIdleTimeoutMs: "180000",
        cwd: "/workspaces/s4-synthetic",
      });
      await expect(verifiedHandle.query.setModel("claude-sonnet-4-6")).rejects.toThrow(
        RemoteQueryUnsupportedMethodError,
      );
    }

    expect(remoteRes1.queryReused).toBe(false);
    expect(remoteRes2.queryReused).toBe(true);
    expect(remoteRes1.queryReused).toBe(oracleRes1.queryReused);
    expect(remoteRes2.queryReused).toBe(oracleRes2.queryReused);
    expect(remoteRec1.recorded).toEqual(oracleRec1.recorded);
    expect(remoteRec2.recorded).toEqual(oracleRec2.recorded);
    expect(remoteRec1.recorded.workflowEnds).toHaveLength(0);
    expect(remoteRec2.recorded.workflowEnds).toHaveLength(0);
    expect(
      observedByTap.some(
        (m) => (m as { type?: string; subtype?: string }).type === "system" && (m as { subtype?: string }).subtype === "init",
      ),
    ).toBe(true);
  });

  it("T-I1b: preserves auth-failure rewrite parity (exact 1 AuthFailureFrame)", async () => {
    const authMsgs = buildAuthFailureMessages();
    const authOracleRunner = trackRunner(
      createSoleurGoRunner({
        queryFactory: (args) => createInProcessOracleQuery([authMsgs], args.prompt),
      }),
    );
    const authOracleRec = createEventRecorder();
    await authOracleRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-auth`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Trigger auth check",
      currentRouting: { kind: "soleur_go_pending" },
      events: authOracleRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await authOracleRec.waitForTurnEnd();
    authOracleRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-auth`);
    expect(authOracleRec.recorded.authFailures).toHaveLength(1);

    const authRemoteRunner = trackRunner(
      createSoleurGoRunner({
        queryFactory: async (args) => {
          const session = await spawnTransport(transportKind);
          activeSessions.push(session);
          const handle = await createRemoteQuery({
            transport: session.transport,
            secret: session.secret,
            init: buildBaseInit({
              conversationId: `${SYNTHETIC_CONVERSATION_ID}-auth`,
              scenario: "replay",
              scenarioConfig: { turns: [authMsgs] },
            }),
            prompt: args.prompt,
            mapFatalError: mapSpikeFatalError,
          });
          return handle.query;
        },
      }),
    );
    const authRemoteRec = createEventRecorder();
    await authRemoteRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-auth`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Trigger auth check",
      currentRouting: { kind: "soleur_go_pending" },
      events: authRemoteRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await authRemoteRec.waitForTurnEnd();
    authRemoteRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-auth`);
    expect(authRemoteRec.recorded).toEqual(authOracleRec.recorded);
  });

  it("T-I1c: preserves respondToToolUse delivery over RemoteQuery", async () => {
    const turn1 = buildTurn1Messages();
    const toolRunner = trackRunner(
      createSoleurGoRunner({
        queryFactory: async (args) => {
          const session = await spawnTransport(transportKind);
          activeSessions.push(session);
          const handle = await createRemoteQuery({
            transport: session.transport,
            secret: session.secret,
            init: buildBaseInit({
              conversationId: `${SYNTHETIC_CONVERSATION_ID}-tool`,
              scenario: "tool_use_echo",
              scenarioConfig: { turns: [turn1] },
            }),
            prompt: args.prompt,
          });
          return handle.query;
        },
      }),
    );
    const toolRec = createEventRecorder();
    await toolRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-tool`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Start tool use",
      currentRouting: { kind: "soleur_go_pending" },
      events: toolRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await toolRec.waitForTurnEnd();
    const sentToolResult = toolRunner.respondToToolUse({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-tool`,
      toolUseId: "toolu_s4_ask_1",
      content: "User selected option A",
    });
    expect(sentToolResult).toBe(true);
    await vi.waitFor(() => {
      expect(toolRec.recorded.texts.some((t) => t.includes("echo:tool_result_ok"))).toBe(true);
    });
    toolRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-tool`);
  });

  it("T-I2: collapses approvals with verified 2->1 ref-count, cache hit, race-free single-flight disclosure, cancel, and egress_state", async () => {
    const session = await spawnTransport(transportKind);
    activeSessions.push(session);

    const awaitingTransitions: boolean[] = [];
    const seenRequests: string[] = [];
    const cancelledRequests: string[] = [];
    let verifyAckCalls = 0;

    // Deterministic Deferred barriers to prove 2->1 ref-count stays `waiting_for_user`!
    let resolveGate2Wait!: () => void;
    const gate2CanSettle = new Promise<void>((resolve) => {
      resolveGate2Wait = resolve;
    });
    let resolveBothArrived!: () => void;
    const bothArrived = new Promise<void>((resolve) => {
      resolveBothArrived = resolve;
    });
    let concurrentArrived = 0;
    let transitionsAfterGate1 = -1;
    let pendingCountAfterGate1 = -1;
    let handleRef: RemoteQueryHandle | null = null;
    let releasePromptEnd!: () => void;
    const promptDone = new Promise<void>((resolve) => {
      releasePromptEnd = resolve;
    });

    const approvalHooks: RemoteQueryApprovalHooks = {
      onAwaitingUserChange: (awaiting) => awaitingTransitions.push(awaiting),
      onApprovalCancelled: (reqId) => cancelledRequests.push(reqId),
      verifyAutonomousAck: async () => {
        verifyAckCalls += 1;
        return Date.now();
      },
      handleApprovalRequest: async ({ request, signal }) => {
        seenRequests.push(`${request.kind}:${request.requestId}`);
        if (request.requestId === "req-bash-1") {
          return { decision: "allow", selectedOption: "Allow prefix", grantPrefix: "git status" };
        }
        if (request.requestId === "req-concurrent-1") {
          concurrentArrived += 1;
          if (concurrentArrived === 2) resolveBothArrived();
          await bothArrived;
          // Resolve gate 1 FIRST while gate 2 stays held open; once RemoteQuery settles gate 1
          // (pendingApprovalsCount drops 2 -> 1), snapshot transitions and release gate 2.
          void vi
            .waitFor(() => {
              expect(handleRef?.getStats().pendingApprovalsCount).toBe(1);
            })
            .then(() => {
              transitionsAfterGate1 = awaitingTransitions.length;
              pendingCountAfterGate1 = handleRef?.getStats().pendingApprovalsCount ?? -1;
              resolveGate2Wait();
            });
          return { decision: "allow" };
        }
        if (request.requestId === "req-concurrent-2") {
          concurrentArrived += 1;
          if (concurrentArrived === 2) resolveBothArrived();
          await gate2CanSettle;
          return { decision: "allow" };
        }
        if (request.kind === "autonomous_disclosure") {
          return { decision: "allow", selectedOption: "Acknowledge & Continue" };
        }
        if (request.requestId === "req-cancel-1") {
          // Signal worker via egress_state to cancel req-cancel-1 (zero fixed sleep!).
          void handleRef?.sendEgressState({ epoch: 7, chainLive: false, revoked: true, reason: "toggle_off" });
          await new Promise<void>((_resolve, reject) => {
            signal.addEventListener("abort", () => reject(new Error("aborted")), { once: true });
          });
        }
        return { decision: "allow" };
      },
    };

    const promptQueue = (async function* () {
      yield {
        type: "user",
        message: { role: "user", content: "run approval flow" },
        parent_tool_use_id: null,
        session_id: SYNTHETIC_SESSION_ID,
      } as never;
      await promptDone;
    })();

    const handle = await createRemoteQuery({
      transport: session.transport,
      secret: session.secret,
      init: buildBaseInit({
        bashAutonomous: true,
        autonomousAckAtMs: null,
        scenario: "approval_flow",
        scenarioConfig: { mode: "cache_and_concurrent" },
      }),
      prompt: promptQueue,
      approvalHooks,
    });
    handleRef = handle;

    let resultPayload: Record<string, unknown> | null = null;
    for await (const msg of handle.query) {
      if (msg.type === "result" && "result" in msg && typeof msg.result === "string") {
        resultPayload = JSON.parse(msg.result) as Record<string, unknown>;
        break;
      }
    }
    releasePromptEnd();
    handle.query.close();
    await handle.waitForClosed();

    expect(resultPayload).not.toBeNull();
    expect(resultPayload?.cacheHit).toBe(true);
    expect(resultPayload?.c1).toBe("allow");
    expect(resultPayload?.c2).toBe("allow");
    expect(resultPayload?.a1).toBe("allow");
    expect(resultPayload?.a2).toBe("allow");
    expect(resultPayload?.a3).toBe("allow");
    expect(typeof resultPayload?.ackPostureMs).toBe("number");
    expect(resultPayload?.egressRevoked).toBe(true);
    expect(resultPayload?.egressEpoch).toBe(7);

    // 2->1 ref-count proof: after gate 1 settled, 1 gate remained pending and no `false` was emitted!
    expect(pendingCountAfterGate1).toBe(1);
    expect(awaitingTransitions.slice(0, transitionsAfterGate1).at(-1)).toBe(true);
    // Exact full transition sequence: bash-1 (T,F), concurrent 1+2 (T,F), disclosure (T,F), cancel (T,F).
    expect(awaitingTransitions).toEqual([true, false, true, false, true, false, true, false]);

    // Single-flight disclosure + immediate 3rd call cached (1 RPC total for 3 calls!).
    expect(seenRequests.filter((r) => r.startsWith("autonomous_disclosure:"))).toHaveLength(1);
    expect(verifyAckCalls).toBe(1);
    expect(seenRequests.filter((r) => r === "review:req-bash-1")).toHaveLength(1);
    expect(cancelledRequests).toContain("req-cancel-1");
  });

  it("T-I2c: rejects forbidden executor ack_posture fail-closed", async () => {
    const badAckSession = await spawnTransport(transportKind);
    activeSessions.push(badAckSession);
    const badAckHandle = await createRemoteQuery({
      transport: badAckSession.transport,
      secret: badAckSession.secret,
      init: buildBaseInit({
        scenario: "approval_flow",
        scenarioConfig: { mode: "send_forbidden_ack_posture" },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "bad ack" } } as never;
      })(),
    });
    await expect(async () => {
      for await (const _m of badAckHandle.query) {
        void _m;
      }
    }).rejects.toThrow(ProtocolFrameError);
  });

  it("T-I2d: rejects duplicate approval requestId fail-closed", async () => {
    const dupSession = await spawnTransport(transportKind);
    activeSessions.push(dupSession);
    const dupHandle = await createRemoteQuery({
      transport: dupSession.transport,
      secret: dupSession.secret,
      init: buildBaseInit({
        scenario: "approval_flow",
        scenarioConfig: { mode: "duplicate_request_id" },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "dup req" } } as never;
      })(),
      approvalHooks: {
        handleApprovalRequest: async () => new Promise(() => undefined),
      },
    });
    await expect(async () => {
      for await (const _m of dupHandle.query) {
        void _m;
      }
    }).rejects.toThrow(/Duplicate approval requestId/);
  });

  it("T-I2b: meets ADR-355 T1 approval round-trip latency gate over 100 post-warmup round trips", async () => {
    const benchSession = await spawnTransport(transportKind);
    activeSessions.push(benchSession);
    const warmup = 15;
    const roundTrips = 100;

    const benchHandle = await createRemoteQuery({
      transport: benchSession.transport,
      secret: benchSession.secret,
      init: buildBaseInit({
        scenario: "approval_flow",
        scenarioConfig: { mode: "benchmark", warmup, roundTrips },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "run bench" } } as never;
      })(),
      approvalHooks: {
        handleApprovalRequest: async () => ({ decision: "allow" }),
      },
    });

    let latenciesMs: number[] = [];
    for await (const msg of benchHandle.query) {
      if (msg.type === "result" && "result" in msg && typeof msg.result === "string") {
        const parsed = JSON.parse(msg.result) as { count: number; latenciesMs: number[] };
        latenciesMs = parsed.latenciesMs;
        break;
      }
    }
    benchHandle.query.close();
    await benchHandle.waitForClosed();

    const sorted = [...latenciesMs].sort((a, b) => a - b);
    const p50 = percentile(sorted, 50);
    const p95 = percentile(sorted, 95);
    const max = sorted[sorted.length - 1] ?? 0;

    logBenchmark({
      metric: "approval_round_trip",
      transport: transportKind,
      warmup,
      samples: sorted.length,
      p50Ms: Number(p50.toFixed(3)),
      p95Ms: Number(p95.toFixed(3)),
      maxMs: Number(max.toFixed(3)),
    });

    expect(sorted).toHaveLength(roundTrips);
    const p95Cap = transportKind === "socketpair" ? 15 : 30;
    const maxCap = transportKind === "socketpair" ? 50 : 100;
    expect(p95).toBeLessThanOrEqual(p95Cap);
    expect(max).toBeLessThanOrEqual(maxCap);
  });

  it("T-I3: maps SIGKILL/SIGTERM/EOF to CLI-exit throw, cancels 9/9 pending gates <= 500ms with 0 leaked timers", async () => {
    const cancelLatenciesMs: number[] = [];
    for (const killMode of ["SIGKILL", "SIGTERM", "EOF"] as const) {
      const session = await spawnTransport(transportKind);
      activeSessions.push(session);

      let pendingArrived = 0;
      let allArrivedResolve: (() => void) | null = null;
      const allArrived = new Promise<void>((resolve) => {
        allArrivedResolve = resolve;
      });
      let killSentAt = 0;
      const cancelledIds: string[] = [];
      let capturedHandle: RemoteQueryHandle | null = null;

      const runner = trackRunner(
        createSoleurGoRunner({
          queryFactory: async (args) => {
            const handle = await createRemoteQuery({
              transport: session.transport,
              secret: session.secret,
              init: buildBaseInit({
                conversationId: `${SYNTHETIC_CONVERSATION_ID}-${killMode}`,
                scenario: "crash_mid_approval",
                scenarioConfig: {
                  pendingCount: 3,
                  waitForEofTrigger: killMode === "EOF",
                },
              }),
              prompt: args.prompt,
              approvalHooks: {
                handleApprovalRequest: async ({ signal }) => {
                  pendingArrived += 1;
                  if (pendingArrived === 3) {
                    allArrivedResolve?.();
                  }
                  return await new Promise((_resolve, reject) => {
                    signal.addEventListener("abort", () => reject(new Error("gate_cancelled")), { once: true });
                  });
                },
                onApprovalCancelled: (reqId, _reason, atMs) => {
                  cancelledIds.push(reqId);
                  if (killSentAt > 0) {
                    cancelLatenciesMs.push(Math.max(0, atMs - killSentAt));
                  }
                },
              },
            });
            capturedHandle = handle;
            return handle.query;
          },
        }),
      );

      const rec = createEventRecorder();
      await runner.dispatch({
        conversationId: `${SYNTHETIC_CONVERSATION_ID}-${killMode}`,
        userId: SYNTHETIC_USER_ID,
        userMessage: `trigger ${killMode}`,
        currentRouting: { kind: "soleur_go_pending" },
        events: rec.events,
        persistActiveWorkflow: async () => undefined,
        persona: "command_center",
      });

      await allArrived;
      killSentAt = Date.now();
      if (killMode === "SIGKILL") {
        session.child.kill("SIGKILL");
      } else if (killMode === "SIGTERM") {
        session.child.kill("SIGTERM");
      } else {
        // Deterministically trigger worker socket.end() at exact killSentAt (zero artificial sleep!).
        await (capturedHandle as RemoteQueryHandle | null)?.sendEgressState({
          epoch: 1,
          chainLive: true,
          revoked: false,
        });
      }

      const end = await rec.waitForWorkflowEnd();
      expect(end.status).toBe("internal_error");
      expect(cancelledIds).toHaveLength(3);

      // Wait for child exit so sigkillTimer clears, then assert 0 leaked timers & 0 pending approvals!
      if (session.child.exitCode === null && session.child.signalCode === null) {
        await once(session.child, "exit");
      }
      const stats = (capturedHandle as RemoteQueryHandle | null)?.getStats();
      expect(stats?.pendingApprovalsCount).toBe(0);
      expect(stats?.activeTimersCount).toBe(0);
    }

    const sortedCancel = [...cancelLatenciesMs].sort((a, b) => a - b);
    expect(sortedCancel).toHaveLength(9);
    const cancelP95 = percentile(sortedCancel, 95);
    const cancelMax = sortedCancel[sortedCancel.length - 1] ?? 0;
    logBenchmark({
      metric: "crash_gate_cancel",
      transport: transportKind,
      samples: sortedCancel.length,
      p95Ms: cancelP95,
      maxMs: cancelMax,
    });
    expect(cancelMax).toBeLessThanOrEqual(500);
    expect(cancelP95).toBeLessThanOrEqual(100);
  }, 30_000);

  it("T-I3b: preserves stale_resume cold re-dispatch with instance-identity registry guard", async () => {
    const activeRegistry = new Map<string, RemoteQueryHandle>();
    let dispatchCount = 0;
    const staleRunner = trackRunner(
      createSoleurGoRunner({
        queryFactory: async (args) => {
          dispatchCount += 1;
          const isFirst = dispatchCount === 1;
          const session = await spawnTransport(transportKind);
          activeSessions.push(session);
          const handle = await createRemoteQuery({
            transport: session.transport,
            secret: session.secret,
            init: buildBaseInit({
              conversationId: `${SYNTHETIC_CONVERSATION_ID}-stale`,
              resumeSessionId: args.resumeSessionId,
              scenario: isFirst ? "fatal_stale_resume" : "replay",
              scenarioConfig: isFirst ? {} : { turns: [buildTurn1Messages()] },
            }),
            prompt: args.prompt,
            mapFatalError: mapSpikeFatalError,
            onDetachRegistry: (inst) => {
              if (activeRegistry.get(args.conversationId) === inst) {
                activeRegistry.delete(args.conversationId);
              }
            },
          });
          activeRegistry.set(args.conversationId, handle);
          return handle.query;
        },
      }),
    );

    const rec1 = createEventRecorder();
    await staleRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-stale`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "resume dead session",
      sessionId: "dead-session-id-123",
      currentRouting: { kind: "soleur_go_pending" },
      events: rec1.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    const staleInfo = await rec1.waitForStaleResume();
    expect(staleInfo.deadSessionId).toBe("dead-session-id-123");

    const rec2 = createEventRecorder();
    const res2 = await staleRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-stale`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "retry cold after stale resume",
      sessionId: null,
      currentRouting: { kind: "soleur_go_pending" },
      events: rec2.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await rec2.waitForTurnEnd();
    expect(res2.queryReused).toBe(false);
    expect(rec2.recorded.results).toHaveLength(1);
    expect(activeRegistry.has(`${SYNTHETIC_CONVERSATION_ID}-stale`)).toBe(true);
    staleRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-stale`);
  });

  it("T-I3c: preserves Dual-Signal Precedence fatal(runtime_auth_denied_jti) -> session_revoked", async () => {
    const jtiRunner = trackRunner(
      createSoleurGoRunner({
        queryFactory: async (args) => {
          const session = await spawnTransport(transportKind);
          activeSessions.push(session);
          const handle = await createRemoteQuery({
            transport: session.transport,
            secret: session.secret,
            init: buildBaseInit({
              conversationId: `${SYNTHETIC_CONVERSATION_ID}-jti`,
              scenario: "fatal_denied_jti",
            }),
            prompt: args.prompt,
            mapFatalError: mapSpikeFatalError,
          });
          return handle.query;
        },
      }),
    );
    const jtiRec = createEventRecorder();
    await jtiRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-jti`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "revoked turn",
      currentRouting: { kind: "soleur_go_pending" },
      events: jtiRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    const jtiEnd = await jtiRec.waitForWorkflowEnd();
    expect(jtiEnd).toEqual({
      status: "session_revoked",
      reason: "synthetic_jti_revoked",
      deniedAt: "2026-12-26T00:00:00.000Z",
    });
  });

  it("T-I3d: orderly close before .next() resolves { done: true } with 0 leaked timers", async () => {
    const cancelColdSession = await spawnTransport(transportKind);
    activeSessions.push(cancelColdSession);
    const cancelColdHandle = await createRemoteQuery({
      transport: cancelColdSession.transport,
      secret: cancelColdSession.secret,
      init: buildBaseInit({ scenario: "replay", scenarioConfig: { turns: [buildTurn1Messages()] } }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "never consumed" } } as never;
      })(),
    });
    cancelColdHandle.query.close();
    const first = await cancelColdHandle.query.next();
    expect(first.done).toBe(true);
    await cancelColdHandle.waitForClosed();
    if (cancelColdSession.child.exitCode === null && cancelColdSession.child.signalCode === null) {
      await once(cancelColdSession.child, "exit");
    }
    expect(cancelColdHandle.getStats().pendingApprovalsCount).toBe(0);
    expect(cancelColdHandle.getStats().activeTimersCount).toBe(0);
  });

  const waitForChildExitCode = async (
    child: Awaited<ReturnType<typeof spawnTransport>>["child"],
    preAttachedExit: Promise<unknown[]>,
  ): Promise<number | null> => {
    if (child.exitCode !== null || child.signalCode !== null) {
      return child.exitCode;
    }
    const [code] = (await preAttachedExit) as [number | null];
    return code;
  };

  it("T-I4: rejects bad claim secret and pipelined brute-force after bad claim fail-closed", async () => {
    const badSecretSession = await spawnTransport(transportKind);
    activeSessions.push(badSecretSession);
    const exitPromise = once(badSecretSession.child, "exit");
    const badFatal = new Promise<string>((resolve) => {
      badSecretSession.transport.onFrame((f) => {
        if (f.type === "fatal") resolve(f.code);
      });
    });
    await badSecretSession.transport.send({
      type: "claim",
      protocolVersion: PROTOCOL_VERSION,
      sessionId: SYNTHETIC_SESSION_ID,
      secret: "short-wrong-secret",
    });
    // Immediately pipeline the REAL secret right behind the failed attempt — worker must ignore it!
    await badSecretSession.transport
      .send({
        type: "claim",
        protocolVersion: PROTOCOL_VERSION,
        sessionId: SYNTHETIC_SESSION_ID,
        secret: badSecretSession.secret,
      })
      .catch(() => {
        // Socket may already be closing.
      });
    expect(await badFatal).toBe("auth_failed");
    const badCode = await waitForChildExitCode(badSecretSession.child, exitPromise);
    expect(badCode).not.toBe(0);
  });

  it("T-I4a: rejects pre-claim non-claim frame (ack_posture while PARKED) fail-closed", async () => {
    const preClaimSession = await spawnTransport(transportKind);
    activeSessions.push(preClaimSession);
    const exitPromise = once(preClaimSession.child, "exit");
    const fatalPromise = new Promise<string>((resolve) => {
      preClaimSession.transport.onFrame((f) => {
        if (f.type === "fatal") resolve(f.code);
      });
    });
    await preClaimSession.transport.send({ type: "ack_posture", ackPostureMs: Date.now() });
    expect(await fatalPromise).toBe("protocol_error");
    const preCode = await waitForChildExitCode(preClaimSession.child, exitPromise);
    expect(preCode).not.toBe(0);
  });

  it("T-I4c: rejects wrong protocolVersion fail-closed with non-zero exit", async () => {
    const badVerSession = await spawnTransport(transportKind);
    activeSessions.push(badVerSession);
    const exitPromise = once(badVerSession.child, "exit");
    const verFatalPromise = new Promise<string>((resolve) => {
      badVerSession.transport.onFrame((f) => {
        if (f.type === "fatal") resolve(f.code);
      });
    });
    await badVerSession.transport.send({
      type: "claim",
      protocolVersion: 99,
      sessionId: SYNTHETIC_SESSION_ID,
      secret: badVerSession.secret,
    });
    expect(await verFatalPromise).toBe("version_mismatch");
    const verCode = await waitForChildExitCode(badVerSession.child, exitPromise);
    expect(verCode).not.toBe(0);
  });

  it("T-I4b: genuinely transmits drain frame (no premature for-await break), transitions DRAINING -> CLOSED, and resolves .next() { done: true }", async () => {
    const drainSession = await spawnTransport(transportKind);
    activeSessions.push(drainSession);

    let releasePrompt!: () => void;
    const promptWait = new Promise<void>((resolve) => {
      releasePrompt = resolve;
    });

    const drainHandle = await createRemoteQuery({
      transport: drainSession.transport,
      secret: drainSession.secret,
      init: buildBaseInit({ scenario: "replay", scenarioConfig: { turns: [buildTurn1Messages()] } }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "drain test" } } as never;
        await promptWait;
      })(),
    });

    // Manually step iterator WITHOUT `for await ... break` so generator.return() does NOT prematurely close!
    const iter = drainHandle.query[Symbol.asyncIterator]();
    while (true) {
      const step = await iter.next();
      expect(step.done).toBe(false);
      if (!step.done && step.value.type === "result") break;
    }

    // Handle is STILL READY before drain().
    expect(drainHandle.getStats().state).toBe("READY");
    const drainPromise = drainHandle.drain(1_000);
    expect(drainHandle.getStats().state).toBe("DRAINING");

    // Next pull resolves cleanly with `{ done: true }` once worker emits `exit(0, "drained")`.
    const postDrain = await iter.next();
    expect(postDrain.done).toBe(true);
    await drainPromise;
    releasePrompt();

    const [exitCode] = (
      drainSession.child.exitCode !== null
        ? [drainSession.child.exitCode]
        : await once(drainSession.child, "exit")
    ) as [number | null];
    expect(exitCode).toBe(0);
    expect(drainHandle.getStats().state).toBe("CLOSED");
    expect(drainHandle.getStats().activeTimersCount).toBe(0);
  });
});

describe("T-U2: real FramedMtlsTransport TLS 1.3 mTLS positive & negative handshake controls", () => {
  it("accepts valid pinned clientLeaf (positive control) and rejects 5 negative controls", async () => {
    const bundle = mintEphemeralMtlsBundle();
    const rogueRoot = mintRoot("soleur-s4-rogue-root");
    const rogueClientLeaf = mintLeaf(rogueRoot, "soleur-s4-rogue-client", [], "clientAuth");
    const wrongEkuClientLeaf = mintLeaf(bundle.clientRoot, "soleur-s4-wrong-eku", ["localhost"], "serverAuth");
    // Valid clientRoot-signed leaf with a DIFFERENT fingerprint256 (pins transports.ts fingerprint check!).
    const wrongFingerprintClientLeaf = mintLeaf(bundle.clientRoot, "soleur-s4-other-client", [], "clientAuth");

    // Uses the REAL FramedMtlsTransport server factory from transports.ts!
    const server = createFramedMtlsServer(bundle, (sock) => {
      sock.end("OK\n");
    });
    server.listen(0, "127.0.0.1");
    await once(server, "listening");
    const addr = server.address();
    if (!addr || typeof addr === "string") {
      server.close();
      throw new Error("Expected numeric TLS port");
    }
    const port = addr.port;

    const attempt = (opts: tls.ConnectionOptions): Promise<boolean> =>
      new Promise((resolve) => {
        const sock = tls.connect({
          host: "127.0.0.1",
          port,
          minVersion: "TLSv1.3",
          maxVersion: "TLSv1.3",
          ca: bundle.serverRoot.certPem,
          rejectUnauthorized: true,
          ...opts,
        });
        let settled = false;
        let received = "";
        const finish = (ok: boolean): void => {
          if (settled) return;
          settled = true;
          sock.destroy();
          resolve(ok);
        };
        sock.on("data", (buf: Buffer) => {
          received += buf.toString("utf8");
          if (received.includes("OK\n")) {
            finish(true);
          }
        });
        sock.once("error", () => finish(false));
        sock.once("close", () => finish(false));
      });

    try {
      // 0. POSITIVE CONTROL: valid pinned clientLeaf + servername "localhost" MUST succeed!
      expect(
        await attempt({
          servername: "localhost",
          cert: bundle.clientLeaf.certPem,
          key: bundle.clientLeaf.keyPem,
        }),
      ).toBe(true);

      // 1. Missing client cert -> rejected.
      expect(await attempt({ servername: "localhost" })).toBe(false);
      // 2. Wrong-CA client cert -> rejected.
      expect(
        await attempt({
          servername: "localhost",
          cert: rogueClientLeaf.certPem,
          key: rogueClientLeaf.keyPem,
        }),
      ).toBe(false);
      // 3. serverAuth leaf presented as client cert -> rejected (EKU mismatch).
      expect(
        await attempt({
          servername: "localhost",
          cert: wrongEkuClientLeaf.certPem,
          key: wrongEkuClientLeaf.keyPem,
        }),
      ).toBe(false);
      // 4. Wrong servername (not "localhost") -> rejected by hostname verification.
      expect(
        await attempt({
          servername: "wrong-host.example",
          cert: bundle.clientLeaf.certPem,
          key: bundle.clientLeaf.keyPem,
        }),
      ).toBe(false);
      // 5. Valid clientRoot-signed cert with non-matching fingerprint256 -> rejected by fingerprint pin!
      expect(
        await attempt({
          servername: "localhost",
          cert: wrongFingerprintClientLeaf.certPem,
          key: wrongFingerprintClientLeaf.keyPem,
        }),
      ).toBe(false);
    } finally {
      server.close();
    }
  });
});

describe("Protocol state-machine unit negative controls (in-memory, fast, deterministic)", () => {
  it("enforces instance-identity detach guard against Executor #1 clobbering Executor #2", async () => {
    const m1 = createInMemoryTransport();
    const m2 = createInMemoryTransport();
    const registry = new Map<string, RemoteQueryHandle>();
    const convId = "conv-clobber-race";

    const h1 = await createRemoteQuery({
      transport: m1.transport,
      secret: "sec-1",
      init: buildBaseInit({ conversationId: convId }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "1" } } as never;
      })(),
      onDetachRegistry: (inst) => {
        if (registry.get(convId) === inst) {
          registry.delete(convId);
        }
      },
    });
    const h2 = await createRemoteQuery({
      transport: m2.transport,
      secret: "sec-2",
      init: buildBaseInit({ conversationId: convId }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "2" } } as never;
      })(),
      onDetachRegistry: (inst) => {
        if (registry.get(convId) === inst) {
          registry.delete(convId);
        }
      },
    });

    // Register h2 BEFORE h1 closes — h1's teardown MUST NOT delete h2 from registry!
    registry.set(convId, h2);
    h1.query.close();
    await h1.waitForClosed();
    expect(registry.get(convId)).toBe(h2);
    expect(h1.getStats().activeTimersCount).toBe(0);

    h2.query.close();
    await h2.waitForClosed();
    expect(registry.has(convId)).toBe(false);
    expect(h2.getStats().activeTimersCount).toBe(0);
  });

  it("enforces handshakeTimeoutMs, MAX_PENDING_APPROVALS cap, invalid selectedOption deny, and NaN ackPostureMs fail-closed", async () => {
    // 1. Handshake timeout fails createRemoteQuery cleanly with 0 leaked timers.
    const silentTransport: RemoteQueryTransport = {
      kind: "socketpair",
      send: async () => undefined,
      onFrame: () => undefined,
      onError: () => undefined,
      onClose: () => undefined,
      destroy: () => undefined,
    };
    await expect(
      createRemoteQuery({
        transport: silentTransport,
        secret: "sec",
        init: buildBaseInit(),
        prompt: (async function* () {
          yield { type: "user", message: { role: "user", content: "x" } } as never;
        })(),
        handshakeTimeoutMs: 40,
      }),
    ).rejects.toThrow(/handshake timed out/);

    // 2. Invalid selectedOption & NaN ackPostureMs fail closed to `deny` (never allow!).
    const mock = createInMemoryTransport();
    const h = await createRemoteQuery({
      transport: mock.transport,
      secret: "sec",
      init: buildBaseInit({ bashAutonomous: true }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "x" } } as never;
      })(),
      approvalHooks: {
        verifyAutonomousAck: async () => Number.NaN,
        handleApprovalRequest: async ({ request }) => {
          if (request.requestId === "bad-opt") {
            return { decision: "allow", selectedOption: "Forged Option" };
          }
          return { decision: "allow" };
        },
      },
    });

    mock.emitFrame({
      type: "approval_request",
      requestId: "bad-opt",
      kind: "review",
      toolName: "Bash",
      summary: "bad option test",
      options: ["Allow", "Deny"],
      timeoutMs: 5_000,
    });
    mock.emitFrame({
      type: "approval_request",
      requestId: "nan-ack",
      kind: "autonomous_disclosure",
      toolName: "Bash",
      summary: "nan ack test",
      options: ["Ack"],
      timeoutMs: 5_000,
    });

    await vi.waitFor(() => {
      const decisions = mock.sent.filter((f) => f.type === "approval_decision");
      expect(decisions).toHaveLength(2);
    });
    const decisions = mock.sent.filter((f) => f.type === "approval_decision");
    expect(decisions[0]).toMatchObject({ requestId: "bad-opt", decision: "deny", reason: "invalid_option_selection" });
    expect(decisions[1]).toMatchObject({ requestId: "nan-ack", decision: "deny", reason: "invalid_ack_posture" });
    h.query.close();
    await h.waitForClosed();

    // 3. MAX_PENDING_APPROVALS overflow fails closed.
    const capMock = createInMemoryTransport();
    const hCap = await createRemoteQuery({
      transport: capMock.transport,
      secret: "sec",
      init: buildBaseInit(),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "x" } } as never;
      })(),
      approvalHooks: {
        handleApprovalRequest: async () => new Promise(() => undefined),
      },
    });
    for (let i = 0; i <= MAX_PENDING_APPROVALS; i += 1) {
      capMock.emitFrame({
        type: "approval_request",
        requestId: `cap-${i}`,
        kind: "review",
        toolName: "Bash",
        summary: `cap ${i}`,
        options: ["Allow", "Deny"],
        timeoutMs: 5_000,
      });
    }
    await expect(hCap.query.next()).rejects.toThrow(/Pending approvals cap/);
    expect(hCap.getStats().activeTimersCount).toBe(0);
  });
});
