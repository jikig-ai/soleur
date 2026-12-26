/**
 * Stage 0 Spike S4 (#9846) — Standalone isolated executor worker process (spawned via `tsx`).
 *
 * Strictly zero Supabase, BYOK, service-role, cc-dispatcher, or control-plane-prep imports
 * (enforced by Guard 1 Scan 2 in `boundary-guard.test.ts`). Uses relative imports only.
 *
 * Lifecycle (Anthropic Managed Agents worker contract):
 *   PARKED (5s idle timeout) -> CLAIMED (timingSafeEqual SHA-256 secret) -> READY
 *   -> DRAINING / CLOSING -> EXITED
 */
import { createHash, timingSafeEqual } from "node:crypto";
import net from "node:net";
import readline from "node:readline";
import type { Duplex } from "node:stream";
import tls from "node:tls";
import { z } from "zod/v4";

import { constructExecutorQuery, type ConstructedExecutorQuery } from "./executor-query";
import { FrameDecoder, encodeFrame } from "./framing";
import {
  PROTOCOL_VERSION,
  ParentToExecutorFrameSchema,
  type ApprovalDecisionFrame,
  type ApprovalKind,
  type ExecutorToParentFrame,
  type ParentToExecutorFrame,
  type RemoteQueryInitPayload,
} from "./protocol";

const BootstrapSchema = z.strictObject({
  expectedSecretSha256: z.string().regex(/^[0-9a-f]{64}$/),
  transportMode: z.enum(["socketpair", "mtls"]),
  idleTimeoutMs: z.number().int().min(100).max(60_000).default(5_000),
  mtls: z
    .strictObject({
      port: z.number().int().min(1).max(65535),
      serverCaPem: z.string().min(1),
      clientCertPem: z.string().min(1),
      clientKeyPem: z.string().min(1),
    })
    .optional(),
});

type WorkerState = "PARKED" | "CLAIMED" | "READY" | "DRAINING" | "CLOSING" | "EXITED";

async function readBootstrapLine(): Promise<z.infer<typeof BootstrapSchema>> {
  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
  const line = await new Promise<string>((resolve, reject) => {
    let resolved = false;
    rl.once("line", (l) => {
      resolved = true;
      rl.close();
      resolve(l);
    });
    rl.once("close", () => {
      if (!resolved) reject(new Error("stdin closed without bootstrap line"));
    });
  });
  const parsedJson: unknown = JSON.parse(line);
  return BootstrapSchema.parse(parsedJson);
}

async function openWorkerSocket(bootstrap: z.infer<typeof BootstrapSchema>): Promise<Duplex> {
  if (bootstrap.transportMode === "socketpair") {
    return new net.Socket({ fd: 3, readable: true, writable: true, allowHalfOpen: false });
  }
  if (!bootstrap.mtls) {
    throw new Error("mtls transportMode requires mtls bootstrap config");
  }
  const { port, serverCaPem, clientCertPem, clientKeyPem } = bootstrap.mtls;
  return await new Promise<Duplex>((resolve, reject) => {
    const sock = tls.connect({
      host: "127.0.0.1",
      port,
      servername: "localhost",
      minVersion: "TLSv1.3",
      maxVersion: "TLSv1.3",
      ca: serverCaPem,
      cert: clientCertPem,
      key: clientKeyPem,
      rejectUnauthorized: true,
    });
    sock.once("secureConnect", () => {
      if (!sock.authorized) {
        sock.destroy();
        reject(new Error(`Server TLS certificate not authorized: ${String(sock.authorizationError)}`));
        return;
      }
      resolve(sock);
    });
    sock.once("error", reject);
  });
}

async function main(): Promise<void> {
  const bootstrap = await readBootstrapLine();
  const expectedSecretBuf = Buffer.from(bootstrap.expectedSecretSha256, "hex");
  const socket = await openWorkerSocket(bootstrap);

  let state: WorkerState = "PARKED";
  let initPayload: RemoteQueryInitPayload | null = null;
  let constructed: ConstructedExecutorQuery | null = null;

  // Protocol-layer credit flow control (applies to `sdk_message` frames ONLY).
  let creditFrames = 0;
  let creditBytes = 0;
  let creditWaiters: Array<() => void> = [];

  // Executor-local approval state.
  const bashApprovalCache = new Set<string>();
  let liveAckPostureMs: number | null = null;
  let inFlightDisclosurePromise: Promise<ApprovalDecisionFrame> | null = null;
  let egressRevoked = false;
  let egressEpoch = 0;
  const pendingApprovalResolvers = new Map<
    string,
    {
      kind: ApprovalKind;
      resolve: (decision: ApprovalDecisionFrame) => void;
      reject: (err: Error) => void;
    }
  >();

  let sdkSeq = 0;
  let turnIndex = 0;
  let activeScenarioWork: Promise<void> | null = null;

  const wakeCreditWaiters = (): void => {
    const waiters = creditWaiters;
    creditWaiters = [];
    for (const w of waiters) w();
  };

  const sendRaw = async (frame: ExecutorToParentFrame): Promise<void> => {
    if (socket.destroyed || !socket.writable) return;
    const wire = encodeFrame(frame);
    const ok = socket.write(wire);
    if (!ok) {
      await new Promise<void>((resolve) => {
        const onDone = (): void => {
          socket.off("drain", onDone);
          socket.off("close", onDone);
          socket.off("error", onDone);
          resolve();
        };
        socket.once("drain", onDone);
        socket.once("close", onDone);
        socket.once("error", onDone);
      });
    }
  };

  const sendSdkMessage = async (
    message: Record<string, unknown>,
    opts?: { ignoreCredits?: boolean },
  ): Promise<void> => {
    const frame: ExecutorToParentFrame = {
      type: "sdk_message",
      seq: sdkSeq,
      message,
    };
    const encodedBodyBytes = Buffer.byteLength(JSON.stringify(frame), "utf8");
    if (!opts?.ignoreCredits) {
      while (
        (creditFrames < 1 || creditBytes < encodedBodyBytes) &&
        state !== "CLOSING" &&
        state !== "EXITED"
      ) {
        await new Promise<void>((resolve) => {
          creditWaiters.push(resolve);
        });
      }
      if (state === "CLOSING" || state === "EXITED") return;
      creditFrames -= 1;
      creditBytes = Math.max(0, creditBytes - encodedBodyBytes);
    }
    sdkSeq += 1;
    await sendRaw(frame);
  };

  const requestApproval = async (args: {
    requestId: string;
    kind: ApprovalKind;
    toolName: string;
    command?: string;
    summary: string;
    options: string[];
    timeoutMs: number;
  }): Promise<ApprovalDecisionFrame> => {
    const promise = new Promise<ApprovalDecisionFrame>((resolve, reject) => {
      pendingApprovalResolvers.set(args.requestId, {
        kind: args.kind,
        resolve,
        reject,
      });
    });
    await sendRaw({
      type: "approval_request",
      requestId: args.requestId,
      kind: args.kind,
      toolName: args.toolName,
      ...(args.command !== undefined ? { command: args.command } : {}),
      summary: args.summary,
      options: args.options,
      timeoutMs: args.timeoutMs,
    });
    return await promise;
  };

  const requestAutonomousDisclosureSingleFlight = async (
    requestId: string,
    command: string,
  ): Promise<ApprovalDecisionFrame> => {
    if (liveAckPostureMs !== null && Number.isFinite(liveAckPostureMs) && liveAckPostureMs > 0) {
      return {
        type: "approval_decision",
        requestId,
        kind: "autonomous_disclosure",
        decision: "allow",
        ackPostureMs: liveAckPostureMs,
      };
    }
    if (inFlightDisclosurePromise !== null) {
      return await inFlightDisclosurePromise;
    }
    const p = requestApproval({
      requestId,
      kind: "autonomous_disclosure",
      toolName: "Bash",
      command,
      summary: "Autonomous command execution disclosure",
      options: ["Acknowledge & Continue", "Cancel"],
      timeoutMs: 30_000,
    }).finally(() => {
      inFlightDisclosurePromise = null;
    });
    inFlightDisclosurePromise = p;
    return await p;
  };

  const shutdownAndExit = async (
    exitCode: number,
    reason: "completed" | "closed" | "drained" | "sigterm" | "fatal",
  ): Promise<void> => {
    if (state === "EXITED") return;
    state = "EXITED";
    wakeCreditWaiters();
    for (const [, entry] of pendingApprovalResolvers.entries()) {
      entry.reject(new Error(`Worker exiting (${reason})`));
    }
    pendingApprovalResolvers.clear();

    const flushCap = setTimeout(() => {
      process.exit(exitCode);
    }, 150);
    flushCap.unref();
    try {
      await sendRaw({ type: "exit", code: exitCode, reason });
      socket.end();
    } catch {
      // Ignore write failures on exit.
    }
    clearTimeout(flushCap);
    process.exit(exitCode);
  };

  process.on("SIGTERM", () => {
    void shutdownAndExit(143, "sigterm");
  });

  // PARKED idle timeout (Managed Agents contract).
  const idleTimer = setTimeout(() => {
    if (state === "PARKED") {
      void (async () => {
        await sendRaw({
          type: "fatal",
          code: "auth_failed",
          message: "Worker PARKED idle timeout elapsed before claim",
        });
        await shutdownAndExit(1, "fatal");
      })();
    }
  }, bootstrap.idleTimeoutMs);
  idleTimer.unref();

  const runScenarioForTurn = async (userMsg: Record<string, unknown>, currentTurn: number): Promise<void> => {
    if (!initPayload || !constructed) return;
    const scenario = initPayload.scenario ?? "replay";
    const cfg = (initPayload.scenarioConfig ?? {}) as Record<string, unknown>;

    if (scenario === "replay") {
      const turns = (cfg.turns as Array<Array<Record<string, unknown>>> | undefined) ?? [];
      const msgs = turns[currentTurn] ?? [];
      for (const m of msgs) {
        if (state === "CLOSING" || state === "EXITED") return;
        await sendSdkMessage(m);
      }
      return;
    }

    if (scenario === "tool_use_echo") {
      // Turn 1 emits a result or waits for respondToToolUse user message, echoing what it received.
      const turns = (cfg.turns as Array<Array<Record<string, unknown>>> | undefined) ?? [];
      const msgs = turns[currentTurn] ?? [];
      for (const m of msgs) {
        await sendSdkMessage(m);
      }
      if (currentTurn === 1) {
        const contentStr = JSON.stringify(userMsg);
        await sendSdkMessage({
          type: "assistant",
          session_id: initPayload.sessionId,
          uuid: "00000000-0000-4000-8000-000000000901",
          parent_tool_use_id: null,
          message: {
            id: "msg_tool_echo",
            type: "message",
            role: "assistant",
            model: "claude-sonnet-4-6",
            content: [{ type: "text", text: `echo:${contentStr.includes("tool_result") ? "tool_result_ok" : "plain"}` }],
            stop_reason: "end_turn",
            stop_sequence: null,
            usage: { input_tokens: 10, output_tokens: 5, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
          },
        });
        await sendSdkMessage({
          type: "result",
          subtype: "success",
          session_id: initPayload.sessionId,
          uuid: "00000000-0000-4000-8000-000000000902",
          is_error: false,
          duration_ms: 10,
          duration_api_ms: 5,
          num_turns: 2,
          result: "ok",
          total_cost_usd: 0.0001,
          usage: { input_tokens: 10, output_tokens: 5, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
          modelUsage: {},
          permission_denials: [],
        });
      }
      return;
    }

    if (scenario === "approval_flow") {
      const mode = String(cfg.mode ?? "cache_and_concurrent");
      if (mode === "benchmark") {
        const count = Number(cfg.roundTrips ?? 100);
        const latenciesMs: number[] = [];
        for (let i = 0; i < count; i += 1) {
          const startedAt = performance.now();
          const d = await requestApproval({
            requestId: `bench-${i}`,
            kind: "review",
            toolName: "Bash",
            command: `echo bench-${i}`,
            summary: `Benchmark approval ${i}`,
            options: ["Allow", "Deny"],
            timeoutMs: 10_000,
          });
          latenciesMs.push(performance.now() - startedAt);
          if (d.decision !== "allow") {
            throw new Error(`Unexpected benchmark deny at ${i}`);
          }
        }
        await sendSdkMessage({
          type: "result",
          subtype: "success",
          session_id: initPayload.sessionId,
          uuid: "00000000-0000-4000-8000-000000000910",
          is_error: false,
          duration_ms: 50,
          duration_api_ms: 10,
          num_turns: 1,
          result: JSON.stringify({ count, latenciesMs }),
          total_cost_usd: 0,
          usage: { input_tokens: 1, output_tokens: 1, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
          modelUsage: {},
          permission_denials: [],
        });
        return;
      }

      if (mode === "cache_and_concurrent") {
        // 1. First Bash call -> requests approval & caches grantPrefix ("git status")
        const d1 = await requestApproval({
          requestId: "req-bash-1",
          kind: "review",
          toolName: "Bash",
          command: "git status --short",
          summary: "Approve git status",
          options: ["Allow once", "Allow prefix", "Deny"],
          timeoutMs: 10_000,
        });
        if (d1.decision === "allow" && d1.grantPrefix) {
          bashApprovalCache.add(d1.grantPrefix);
        }
        // 2. Second matching Bash call -> hits executor bashApprovalCache (0 parent RPCs!)
        const secondCmd = "git status -sb";
        const cacheHit = [...bashApprovalCache].some((prefix) => secondCmd.startsWith(prefix));

        // 3. Two concurrent gates -> parent ref-count stays waiting_for_user until BOTH settle.
        const [c1, c2] = await Promise.all([
          requestApproval({
            requestId: "req-concurrent-1",
            kind: "review",
            toolName: "Bash",
            command: "npm test",
            summary: "Concurrent gate 1",
            options: ["Allow", "Deny"],
            timeoutMs: 10_000,
          }),
          requestApproval({
            requestId: "req-concurrent-2",
            kind: "durable_approval",
            toolName: "github_push_branch",
            summary: "Concurrent gate 2",
            options: ["Approve push", "Deny"],
            timeoutMs: 10_000,
          }),
        ]);

        // 4. Two concurrent autonomous_disclosure calls -> single-flight coalescing to ONE parent RPC.
        const [a1, a2] = await Promise.all([
          requestAutonomousDisclosureSingleFlight("req-auto-1", "echo first"),
          requestAutonomousDisclosureSingleFlight("req-auto-2", "echo second"),
        ]);

        // 5. Approval cancel test (executor cancels before parent resolves).
        const cancelReqId = "req-cancel-1";
        void requestApproval({
          requestId: cancelReqId,
          kind: "review",
          toolName: "Bash",
          command: "sleep 1",
          summary: "Will cancel locally",
          options: ["Allow", "Deny"],
          timeoutMs: 10_000,
        }).catch(() => {
          // Expected local cancel.
        });
        await new Promise((r) => setTimeout(r, 15));
        pendingApprovalResolvers.delete(cancelReqId);
        await sendRaw({ type: "approval_cancel", requestId: cancelReqId, reason: "local_abort" });

        await sendSdkMessage({
          type: "result",
          subtype: "success",
          session_id: initPayload.sessionId,
          uuid: "00000000-0000-4000-8000-000000000911",
          is_error: false,
          duration_ms: 20,
          duration_api_ms: 5,
          num_turns: 1,
          result: JSON.stringify({
            cacheHit,
            c1: c1.decision,
            c2: c2.decision,
            a1: a1.decision,
            a2: a2.decision,
            ackPostureMs: liveAckPostureMs,
            egressRevoked,
            egressEpoch,
          }),
          total_cost_usd: 0,
          usage: { input_tokens: 1, output_tokens: 1, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
          modelUsage: {},
          permission_denials: [],
        });
        return;
      }

      if (mode === "send_forbidden_ack_posture") {
        // Negative test: executor attempts to emit a parent-only ack_posture frame.
        const badWire = encodeFrame({ type: "ack_posture", ackPostureMs: Date.now() });
        socket.write(badWire);
        return;
      }

      if (mode === "duplicate_request_id") {
        void requestApproval({
          requestId: "dup-1",
          kind: "review",
          toolName: "Bash",
          summary: "first",
          options: ["Allow", "Deny"],
          timeoutMs: 10_000,
        }).catch(() => {
          // Ignored on expected disconnect.
        });
        await sendRaw({
          type: "approval_request",
          requestId: "dup-1",
          kind: "review",
          toolName: "Bash",
          summary: "duplicate",
          options: ["Allow", "Deny"],
          timeoutMs: 10_000,
        });
        return;
      }
    }

    if (scenario === "crash_mid_approval") {
      const pendingCount = Number(cfg.pendingCount ?? 3);
      for (let i = 0; i < pendingCount; i += 1) {
        void requestApproval({
          requestId: `crash-gate-${i}`,
          kind: "review",
          toolName: "Bash",
          command: `echo pending-${i}`,
          summary: `Pending gate ${i}`,
          options: ["Allow", "Deny"],
          timeoutMs: 30_000,
        }).catch(() => {
          // Expected on crash.
        });
      }
      if (cfg.selfHalfCloseEof === true) {
        await new Promise((r) => setTimeout(r, 20));
        socket.end();
      }
      return;
    }

    if (scenario === "fatal_stale_resume") {
      await sendRaw({
        type: "fatal",
        code: "stale_resume",
        message: "No conversation found with session ID",
      });
      // Immediately exit non-zero to exercise Dual-Signal Precedence (buffered fatal beats exit).
      process.exit(1);
    }

    if (scenario === "fatal_denied_jti") {
      await sendRaw({
        type: "fatal",
        code: "runtime_auth_denied_jti",
        message: "Session token revoked via denied_jti",
      });
      process.exit(1);
    }

    if (scenario === "backpressure") {
      const frameCount = Number(cfg.frameCount ?? 2_000);
      const payloadChars = Number(cfg.payloadChars ?? 8_500);
      const ignoreCredits = cfg.ignoreCredits === true;
      const triggerApprovalAtFrame =
        typeof cfg.triggerApprovalAtFrame === "number" ? cfg.triggerApprovalAtFrame : -1;
      const chunk = "S".repeat(payloadChars);

      let approvalPromise: Promise<ApprovalDecisionFrame> | null = null;
      let approvalDurationMs = -1;

      for (let i = 0; i < frameCount; i += 1) {
        if (state === "CLOSING" || state === "EXITED") return;
        if (i === triggerApprovalAtFrame) {
          // Wait briefly so the preceding burst has fully saturated parent recvQueue at 64 frames
          // and our sdk_message credit window is exhausted (creditFrames === 0), then measure a
          // live approval_request round trip while sdk_message emission is completely stalled.
          await new Promise((r) => setTimeout(r, 25));
          const startedAt = performance.now();
          approvalPromise = requestApproval({
            requestId: "bp-live-approval",
            kind: "review",
            toolName: "Bash",
            command: "echo unblocked-control-plane",
            summary: "Control frame must not deadlock behind full sdk_message queue",
            options: ["Allow", "Deny"],
            timeoutMs: 5_000,
          }).then((d) => {
            approvalDurationMs = performance.now() - startedAt;
            return d;
          });
        }
        await sendSdkMessage(
          {
            type: "assistant",
            session_id: initPayload.sessionId,
            uuid: `00000000-0000-4000-9000-${String(i).padStart(12, "0")}`,
            parent_tool_use_id: null,
            message: {
              id: `msg_bp_${i}`,
              type: "message",
              role: "assistant",
              model: "claude-sonnet-4-6",
              content: [{ type: "text", text: `bp-${i}:${chunk}` }],
              stop_reason: null,
              stop_sequence: null,
              usage: { input_tokens: 1, output_tokens: 1, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
            },
          },
          { ignoreCredits },
        );
      }

      if (approvalPromise !== null) {
        await approvalPromise;
      }

      await sendSdkMessage({
        type: "result",
        subtype: "success",
        session_id: initPayload.sessionId,
        uuid: "00000000-0000-4000-9999-000000000001",
        is_error: false,
        duration_ms: 100,
        duration_api_ms: 10,
        num_turns: 1,
        result: JSON.stringify({ frameCount, approvalDurationMs }),
        total_cost_usd: 0,
        usage: { input_tokens: frameCount, output_tokens: frameCount, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
        modelUsage: {},
        permission_denials: [],
      });
    }
  };

  const handleParentFrame = (frame: ParentToExecutorFrame): void => {
    switch (frame.type) {
      case "claim": {
        if (state !== "PARKED") {
          void (async () => {
            await sendRaw({
              type: "fatal",
              code: "protocol_error",
              message: `Duplicate or out-of-order claim in state ${state}`,
            });
            await shutdownAndExit(1, "fatal");
          })();
          return;
        }
        if (frame.protocolVersion !== PROTOCOL_VERSION) {
          void (async () => {
            await sendRaw({
              type: "fatal",
              code: "version_mismatch",
              message: `Unsupported protocolVersion ${frame.protocolVersion} (expected ${PROTOCOL_VERSION})`,
            });
            await shutdownAndExit(1, "fatal");
          })();
          return;
        }
        // Constant-time SHA-256 verification (always 32 bytes vs 32 bytes — zero RangeError / length oracle).
        const actualHash = createHash("sha256").update(frame.secret, "utf8").digest();
        if (!timingSafeEqual(actualHash, expectedSecretBuf)) {
          void (async () => {
            await sendRaw({
              type: "fatal",
              code: "auth_failed",
              message: "Invalid claim session secret",
            });
            await shutdownAndExit(1, "fatal");
          })();
          return;
        }
        clearTimeout(idleTimer);
        state = "CLAIMED";
        void sendRaw({
          type: "claim_ack",
          protocolVersion: PROTOCOL_VERSION,
          workerPid: process.pid,
        });
        return;
      }

      case "init": {
        if (state !== "CLAIMED") {
          void (async () => {
            await sendRaw({
              type: "fatal",
              code: "protocol_error",
              message: `Received init in state ${state} (expected CLAIMED)`,
            });
            await shutdownAndExit(1, "fatal");
          })();
          return;
        }
        initPayload = frame.payload;
        constructed = constructExecutorQuery(initPayload);
        creditFrames = initPayload.initialCreditFrames;
        creditBytes = initPayload.initialCreditBytes;
        liveAckPostureMs = initPayload.autonomousAckAtMs;
        state = "READY";

        void sendRaw({
          type: "ready",
          authContext: {
            runner: "cc",
            credential_scheme: initPayload.authScheme,
            auth_env_present: "false",
            seccomp_artifact: "base",
            has_egress: "false",
            sandbox: "on",
            outer_wrap: "true",
          },
          hygieneVerified: constructed.hygieneVerified,
        });
        return;
      }

      case "user_message": {
        if (state !== "READY") {
          // Reject new user messages while DRAINING or before READY.
          return;
        }
        const thisTurn = turnIndex;
        turnIndex += 1;
        activeScenarioWork = runScenarioForTurn(frame.message, thisTurn).catch(async (err: unknown) => {
          const msg = err instanceof Error ? err.message : String(err);
          await sendRaw({ type: "fatal", code: "sdk_error", message: msg });
          await shutdownAndExit(1, "fatal");
        });
        return;
      }

      case "input_eof": {
        return;
      }

      case "approval_decision": {
        const pending = pendingApprovalResolvers.get(frame.requestId);
        if (!pending) {
          // Late decision for an already-cancelled/settled request is an idempotent no-op.
          return;
        }
        if (pending.kind !== frame.kind) {
          pendingApprovalResolvers.delete(frame.requestId);
          pending.reject(new Error(`Cross-kind approval decision mismatch: expected ${pending.kind}, got ${frame.kind}`));
          return;
        }
        pendingApprovalResolvers.delete(frame.requestId);
        pending.resolve(frame);
        return;
      }

      case "ack_posture": {
        if (Number.isFinite(frame.ackPostureMs) && frame.ackPostureMs > 0) {
          liveAckPostureMs = frame.ackPostureMs;
        }
        return;
      }

      case "egress_state": {
        egressEpoch = frame.epoch;
        egressRevoked = frame.revoked || !frame.chainLive;
        return;
      }

      case "credit": {
        creditFrames += frame.addFrames;
        creditBytes += frame.addBytes;
        wakeCreditWaiters();
        return;
      }

      case "drain": {
        if (state !== "READY") return;
        state = "DRAINING";
        void (async () => {
          if (activeScenarioWork) {
            await Promise.race([
              activeScenarioWork,
              new Promise((r) => setTimeout(r, frame.graceMs)),
            ]);
          }
          await shutdownAndExit(0, "drained");
        })();
        return;
      }

      case "close": {
        state = "CLOSING";
        void shutdownAndExit(0, "closed");
        return;
      }
    }
  };

  const decoder = new FrameDecoder();
  socket.on("data", (chunk: Buffer) => {
    let decoded;
    try {
      decoded = decoder.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      void (async () => {
        await sendRaw({ type: "fatal", code: "protocol_error", message: msg });
        await shutdownAndExit(1, "fatal");
      })();
      return;
    }

    for (const item of decoded) {
      const parsed = ParentToExecutorFrameSchema.safeParse(item.payload);
      if (!parsed.success) {
        void (async () => {
          await sendRaw({
            type: "fatal",
            code: "protocol_error",
            message: `Invalid parent frame: ${parsed.error.message.slice(0, 200)}`,
          });
          await shutdownAndExit(1, "fatal");
        })();
        return;
      }
      handleParentFrame(parsed.data);
    }
  });

  socket.on("close", () => {
    if (state !== "EXITED") {
      process.exit(0);
    }
  });
}

void main().catch((err: unknown) => {
  process.stderr.write(`executor-worker fatal: ${err instanceof Error ? err.message : String(err)}\n`);
  process.exit(1);
});
