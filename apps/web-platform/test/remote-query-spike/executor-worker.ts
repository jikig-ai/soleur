/**
 * Stage 0 Spike S4 (#9846) — Standalone isolated executor worker process (spawned via `tsx`).
 *
 * Strictly zero Supabase, BYOK, service-role, cc-dispatcher, or control-plane-prep imports
 * (enforced by Guard 1 Scan 2 closed allowlist in `boundary-guard.test.ts`). Relative imports only.
 *
 * Lifecycle (Anthropic Managed Agents worker contract):
 *   PARKED (idle timeout) -> CLAIMED (timingSafeEqual SHA-256 secret) -> READY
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
  type FatalCode,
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
    const onError = (err: Error): void => {
      sock.off("secureConnect", onSecureConnect);
      reject(err);
    };
    const onSecureConnect = (): void => {
      sock.off("error", onError);
      if (!sock.authorized) {
        sock.destroy();
        reject(new Error(`Server TLS certificate not authorized: ${String(sock.authorizationError)}`));
        return;
      }
      sock.setNoDelay(true);
      resolve(sock);
    };
    sock.once("secureConnect", onSecureConnect);
    sock.once("error", onError);
  });
}

async function main(): Promise<void> {
  const bootstrap = await readBootstrapLine();
  const expectedSecretBuf = Buffer.from(bootstrap.expectedSecretSha256, "hex");
  const socket = await openWorkerSocket(bootstrap);

  let state: WorkerState = "PARKED";
  let claimedSessionId: string | null = null;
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
  let egressHookResolve: (() => void) | null = null;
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
  const activeScenarioWork = new Set<Promise<void>>();

  // Persistent post-connect socket error handler prevents uncaught EventEmitter crashes.
  socket.on("error", () => {
    if (state !== "EXITED") {
      state = "EXITED";
      process.exit(1);
    }
  });

  const isClosingOrExited = (): boolean => state === "CLOSING" || state === "EXITED";

  const wakeCreditWaiters = (): void => {
    const waiters = creditWaiters;
    creditWaiters = [];
    for (const w of waiters) w();
  };

  const writeWire = async (wire: Buffer): Promise<void> => {
    if (socket.destroyed || !socket.writable) return;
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

  const sendRaw = async (frame: ExecutorToParentFrame): Promise<void> => {
    await writeWire(encodeFrame(frame));
  };

  const flushSocketEnd = async (timeoutMs: number = 150): Promise<void> => {
    if (socket.destroyed) return;
    await Promise.race([
      new Promise<void>((resolve) => {
        try {
          socket.end(() => resolve());
        } catch {
          resolve();
        }
      }),
      new Promise<void>((resolve) => {
        const t = setTimeout(resolve, timeoutMs);
        t.unref();
      }),
    ]);
  };

  const shutdownAndExit = async (
    exitCode: number,
    reason: "completed" | "closed" | "drained" | "sigterm" | "fatal",
    opts?: { skipExitFrame?: boolean },
  ): Promise<void> => {
    if (state === "EXITED") return;
    state = "EXITED";
    socket.pause();
    wakeCreditWaiters();
    for (const [, entry] of pendingApprovalResolvers.entries()) {
      entry.reject(new Error(`Worker exiting (${reason})`));
    }
    pendingApprovalResolvers.clear();

    try {
      if (!opts?.skipExitFrame) {
        await sendRaw({ type: "exit", code: exitCode, reason });
      }
      await flushSocketEnd(150);
    } catch {
      // Best-effort flush on exit.
    }
    process.exit(exitCode);
  };

  /**
   * Synchronously latches `state = "CLOSING"` and pauses socket reads BEFORE awaiting any I/O,
   * eliminating pipelined post-fatal `claim` brute-force or frame execution races.
   */
  let fatalExitCode: number | null = null;

  const failFatal = (code: FatalCode, rawMessage: string): void => {
    if (state === "CLOSING" || state === "EXITED") return;
    fatalExitCode = 1;
    state = "CLOSING";
    socket.pause();
    clearTimeout(idleTimer);
    const safeMsg = (rawMessage.trim() || "executor fatal error").slice(0, 2048);
    void (async () => {
      try {
        await sendRaw({ type: "fatal", code, message: safeMsg });
        await shutdownAndExit(1, "fatal", { skipExitFrame: true });
      } catch {
        process.exit(1);
      }
    })();
  };

  const sendSdkMessage = async (
    message: { type: string } & Record<string, unknown>,
    opts?: { ignoreCredits?: boolean },
  ): Promise<void> => {
    if (isClosingOrExited()) return;
    const seq = sdkSeq;
    sdkSeq += 1;
    const wire = encodeFrame({ type: "sdk_message", seq, message });
    const encodedBodyBytes = wire.byteLength - 4;

    if (!opts?.ignoreCredits) {
      if (initPayload && encodedBodyBytes > initPayload.initialCreditBytes) {
        failFatal(
          "protocol_error",
          `Single sdk_message (${encodedBodyBytes}B) exceeds initialCreditBytes (${initPayload.initialCreditBytes}B)`,
        );
        return;
      }
      while ((creditFrames < 1 || creditBytes < encodedBodyBytes) && !isClosingOrExited()) {
        await new Promise<void>((resolve) => {
          creditWaiters.push(resolve);
        });
      }
      if (isClosingOrExited()) return;
      creditFrames -= 1;
      creditBytes = Math.max(0, creditBytes - encodedBodyBytes);
    }
    await writeWire(wire);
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

  process.on("SIGTERM", () => {
    void shutdownAndExit(143, "sigterm");
  });

  // PARKED idle timeout (Managed Agents contract).
  const idleTimer = setTimeout(() => {
    if (state === "PARKED") {
      failFatal("auth_failed", "Worker PARKED idle timeout elapsed before claim");
    }
  }, bootstrap.idleTimeoutMs);
  idleTimer.unref();

  const runScenarioForTurn = async (userMsg: Record<string, unknown>, currentTurn: number): Promise<void> => {
    if (!initPayload || !constructed) return;
    const scenario = initPayload.scenario ?? "replay";
    const cfg = (initPayload.scenarioConfig ?? {}) as Record<string, unknown>;

    if (scenario === "replay") {
      const turns = (cfg.turns as Array<Array<{ type: string } & Record<string, unknown>>> | undefined) ?? [];
      const msgs = turns[currentTurn] ?? [];
      for (const m of msgs) {
        if (state === "CLOSING" || state === "EXITED") return;
        await sendSdkMessage(m);
      }
      return;
    }

    if (scenario === "tool_use_echo") {
      const turns = (cfg.turns as Array<Array<{ type: string } & Record<string, unknown>>> | undefined) ?? [];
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
        const warmup = Number(cfg.warmup ?? 15);
        const count = Number(cfg.roundTrips ?? 100);
        const latenciesMs: number[] = [];
        for (let i = 0; i < warmup + count; i += 1) {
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
          const elapsed = performance.now() - startedAt;
          if (i >= warmup) {
            latenciesMs.push(elapsed);
          }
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
          result: JSON.stringify({ count, warmup, latenciesMs }),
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

        // 3. Two concurrent gates -> parent holds gate 2 open after gate 1 settles to prove 2->1 ref-count!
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

        // 4. Two concurrent autonomous_disclosure calls -> single-flight coalescing to ONE parent RPC,
        //    followed immediately by a 3rd call proving liveAckPostureMs is already populated with zero race.
        const [a1, a2] = await Promise.all([
          requestAutonomousDisclosureSingleFlight("req-auto-1", "echo first"),
          requestAutonomousDisclosureSingleFlight("req-auto-2", "echo second"),
        ]);
        const a3 = await requestAutonomousDisclosureSingleFlight("req-auto-3", "echo third-cached");

        // 5. Approval cancel test (executor cancels once parent signals via egress_state or immediately).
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
        await new Promise<void>((resolve) => {
          egressHookResolve = resolve;
        });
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
            a3: a3.decision,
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
        await writeWire(encodeFrame({ type: "ack_posture", ackPostureMs: Date.now() }));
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

      if (mode === "single_approval") {
        const kind = (cfg.kind as ApprovalKind | undefined) ?? "review";
        const d = await requestApproval({
          requestId: "req-single-1",
          kind,
          toolName: "Bash",
          command: "echo single",
          summary: "Single approval check",
          options: ["Allow", "Deny"],
          timeoutMs: 10_000,
        });
        await sendSdkMessage({
          type: "result",
          subtype: "success",
          session_id: initPayload.sessionId,
          uuid: "00000000-0000-4000-8000-000000000912",
          is_error: false,
          duration_ms: 10,
          duration_api_ms: 5,
          num_turns: 1,
          result: JSON.stringify({ decision: d.decision, reason: d.reason ?? null }),
          total_cost_usd: 0,
          usage: { input_tokens: 1, output_tokens: 1, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
          modelUsage: {},
          permission_denials: [],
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
      if (cfg.waitForEofTrigger === true) {
        await new Promise<void>((resolve) => {
          egressHookResolve = resolve;
        });
        socket.end();
      }
      return;
    }

    if (scenario === "fatal_stale_resume") {
      failFatal("stale_resume", "No conversation found with session ID");
      return;
    }

    if (scenario === "fatal_denied_jti") {
      failFatal("runtime_auth_denied_jti", "Session token revoked via denied_jti");
      return;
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
          // Wait for explicit parent signal (via egress_state once parent observes 64/64 recvQueue)
          // so saturation measurement is 100% deterministic with zero blind sleep.
          await new Promise<void>((resolve) => {
            egressHookResolve = resolve;
          });
          // 1 warmup RPC while still 64/64 saturated (eliminates cold-JIT skew under parallel CI load)
          // followed by the measured HoL-freedom approval RPC before sending frame 64.
          await requestApproval({
            requestId: "bp-live-approval-warmup",
            kind: "review",
            toolName: "Bash",
            command: "echo warmup-unblocked-control-plane",
            summary: "Warmup control frame while sdk_message queue is saturated",
            options: ["Allow", "Deny"],
            timeoutMs: 5_000,
          });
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
          await approvalPromise;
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
    if (state === "CLOSING" || state === "EXITED") return;

    // Spec §4.2: ANY non-claim frame while PARKED fails closed immediately (fatal + exit non-zero).
    if (state === "PARKED" && frame.type !== "claim") {
      failFatal("protocol_error", `Received '${frame.type}' while PARKED (expected claim)`);
      return;
    }

    switch (frame.type) {
      case "claim": {
        if (state !== "PARKED") {
          failFatal("protocol_error", `Duplicate or out-of-order claim in state ${state}`);
          return;
        }
        if (frame.protocolVersion !== PROTOCOL_VERSION) {
          failFatal(
            "version_mismatch",
            `Unsupported protocolVersion ${frame.protocolVersion} (expected ${PROTOCOL_VERSION})`,
          );
          return;
        }
        // Constant-time SHA-256 verification (always 32 bytes vs 32 bytes — zero RangeError / length oracle).
        const actualHash = createHash("sha256").update(frame.secret, "utf8").digest();
        if (!timingSafeEqual(actualHash, expectedSecretBuf)) {
          failFatal("auth_failed", "Invalid claim session secret");
          return;
        }
        clearTimeout(idleTimer);
        claimedSessionId = frame.sessionId;
        state = "CLAIMED";
        void sendRaw({
          type: "claim_ack",
          protocolVersion: PROTOCOL_VERSION,
          workerPid: process.pid,
        }).catch(() => {
          process.exit(1);
        });
        return;
      }

      case "init": {
        if (state !== "CLAIMED") {
          failFatal("protocol_error", `Received init in state ${state} (expected CLAIMED)`);
          return;
        }
        if (claimedSessionId !== null && frame.payload.sessionId !== claimedSessionId) {
          failFatal(
            "protocol_error",
            `init.sessionId '${frame.payload.sessionId}' does not match claimed sessionId '${claimedSessionId}'`,
          );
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
            runner: "cc-soleur-go",
            credential_scheme: initPayload.authScheme,
            auth_env_present: "false",
            seccomp_artifact: "base",
            has_egress: "false",
            sandbox: "on",
            outer_wrap: "true",
          },
          hygieneVerified: constructed.hygieneVerified,
        }).catch(() => {
          process.exit(1);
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
        const work = runScenarioForTurn(frame.message, thisTurn)
          .catch((err: unknown) => {
            const msg = err instanceof Error ? err.message : String(err);
            failFatal("sdk_error", msg);
          })
          .finally(() => {
            activeScenarioWork.delete(work);
          });
        activeScenarioWork.add(work);
        return;
      }

      case "input_eof": {
        return;
      }

      case "approval_decision": {
        if (state !== "READY" && state !== "DRAINING") {
          failFatal("protocol_error", `Received approval_decision in state ${state}`);
          return;
        }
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
        if (
          frame.kind === "autonomous_disclosure" &&
          frame.decision === "allow" &&
          typeof frame.ackPostureMs === "number" &&
          Number.isFinite(frame.ackPostureMs) &&
          frame.ackPostureMs > 0
        ) {
          liveAckPostureMs = frame.ackPostureMs;
        }
        pendingApprovalResolvers.delete(frame.requestId);
        pending.resolve(frame);
        return;
      }

      case "ack_posture": {
        if (state !== "READY" && state !== "DRAINING") {
          failFatal("protocol_error", `Received ack_posture in state ${state}`);
          return;
        }
        if (Number.isFinite(frame.ackPostureMs) && frame.ackPostureMs > 0) {
          liveAckPostureMs = frame.ackPostureMs;
        }
        return;
      }

      case "egress_state": {
        if (state !== "READY" && state !== "DRAINING") {
          failFatal("protocol_error", `Received egress_state in state ${state}`);
          return;
        }
        egressEpoch = frame.epoch;
        egressRevoked = frame.revoked || !frame.chainLive;
        if (egressHookResolve !== null) {
          const r = egressHookResolve;
          egressHookResolve = null;
          r();
        }
        return;
      }

      case "credit": {
        if (state !== "READY" && state !== "DRAINING") {
          failFatal("protocol_error", `Received credit in state ${state}`);
          return;
        }
        creditFrames += frame.addFrames;
        creditBytes += frame.addBytes;
        wakeCreditWaiters();
        return;
      }

      case "drain": {
        if (state !== "READY") {
          if (state === "CLAIMED") {
            failFatal("protocol_error", "Received drain before init/READY");
          }
          return;
        }
        state = "DRAINING";
        void (async () => {
          try {
            if (activeScenarioWork.size > 0) {
              await Promise.race([
                Promise.allSettled([...activeScenarioWork]),
                new Promise<void>((r) => {
                  const t = setTimeout(r, frame.graceMs);
                  t.unref();
                }),
              ]);
            }
            await shutdownAndExit(0, "drained");
          } catch {
            process.exit(1);
          }
        })();
        return;
      }

      case "close": {
        state = "CLOSING";
        void shutdownAndExit(0, "closed").catch(() => {
          process.exit(0);
        });
        return;
      }
    }
  };

  const decoder = new FrameDecoder();
  socket.on("data", (chunk: Buffer) => {
    if (isClosingOrExited()) return;
    let decoded;
    try {
      decoded = decoder.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    } catch (err) {
      failFatal("protocol_error", err instanceof Error ? err.message : String(err));
      return;
    }

    for (const item of decoded) {
      if (isClosingOrExited()) break;
      const parsed = ParentToExecutorFrameSchema.safeParse(item.payload);
      if (!parsed.success) {
        failFatal("protocol_error", `Invalid parent frame: ${parsed.error.message.slice(0, 200)}`);
        break;
      }
      handleParentFrame(parsed.data);
    }
  });

  socket.on("end", () => {
    if (isClosingOrExited()) return;
    try {
      decoder.assertCleanEof();
    } catch {
      state = "EXITED";
      process.exit(1);
    }
  });

  socket.on("close", () => {
    if (!isClosingOrExited()) {
      state = "EXITED";
      process.exit(fatalExitCode ?? 0);
    }
  });
}

void main().catch((err: unknown) => {
  process.stderr.write(`executor-worker fatal: ${err instanceof Error ? err.message : String(err)}\n`);
  process.exit(1);
});
