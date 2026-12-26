/**
 * Stage 0 Spike S4 (#9846) — Framing Edge-Case Unit Tests (T-U1),
 * Credit-Based Bounded Backpressure under Slow WebSocket Client (T-I5),
 * Non-Deadlock Control-Plane Proof while Queue Saturated (T-I5b),
 * and Fail-Closed Rogue Peer Fuse.
 */
import v8 from "node:v8";
import vm from "node:vm";
import { afterEach, describe, expect, it } from "vitest";

import { SYNTHETIC_CONVERSATION_ID, SYNTHETIC_SESSION_ID, SYNTHETIC_WORKSPACE_ID } from "./fixtures/recorded-sdk-stream";
import { FrameDecoder, encodeFrame } from "./framing";
import {
  ExecutorToParentFrameSchema,
  INITIAL_CREDIT_BYTES,
  INITIAL_CREDIT_FRAMES,
  MAX_FRAME_BYTES,
  ProtocolBackpressureViolationError,
  ProtocolFrameError,
  type RemoteQueryInitPayload,
} from "./protocol";
import { createRemoteQuery } from "./remote-query";
import { spawnFramedMtlsWorker, spawnSocketpairWorker, type SpawnedTransportSession } from "./transports";

type TransportKind = "socketpair" | "mtls";

v8.setFlagsFromString("--expose_gc");
const triggerV8Gc = vm.runInNewContext("gc") as () => void;

const activeSessions: SpawnedTransportSession[] = [];
afterEach(() => {
  while (activeSessions.length > 0) {
    activeSessions.pop()?.cleanup();
  }
});

function buildBackpressureInit(overrides?: Partial<RemoteQueryInitPayload>): RemoteQueryInitPayload {
  return {
    sessionId: SYNTHETIC_SESSION_ID,
    conversationId: SYNTHETIC_CONVERSATION_ID,
    persona: "command_center",
    workspaceId: SYNTHETIC_WORKSPACE_ID,
    resolvedCwd: "/workspaces/s4-synthetic",
    systemPrompt: "Backpressure benchmark",
    credentialHandle: "s4-cred-bp-001",
    authScheme: "api_key",
    bashAutonomous: false,
    autonomousAckAtMs: null,
    sdkHygiene: {
      settingSources: [],
      claudeConfigDir: "/var/lib/soleur/claude-config/s4-bp",
      disableAutoMemory: "1",
      fineGrainedToolStreaming: "1",
      byteStreamIdleTimeoutMs: "180000",
      allowedTools: ["Read", "Bash"],
      disallowedTools: [],
    },
    initialCreditFrames: INITIAL_CREDIT_FRAMES,
    initialCreditBytes: INITIAL_CREDIT_BYTES,
    scenario: "backpressure",
    ...overrides,
  };
}

describe("T-U1: hardened 4-byte uint32BE framing edge cases", () => {
  it("decodes byte-by-byte header splits and coalesced multi-frame chunks identically in FIFO order", () => {
    const f1 = encodeFrame({ type: "input_eof" });
    const f2 = encodeFrame({ type: "close", reason: "done" });
    const combined = Buffer.concat([f1, f2]);

    // Byte-by-byte feed
    const decSplit = new FrameDecoder();
    const outSplit: unknown[] = [];
    for (let i = 0; i < combined.length; i += 1) {
      for (const item of decSplit.push(combined.subarray(i, i + 1))) {
        outSplit.push(item.payload);
      }
    }
    decSplit.assertCleanEof();

    // Single coalesced chunk feed
    const decCoalesced = new FrameDecoder();
    const outCoalesced = decCoalesced.push(combined).map((x) => x.payload);
    decCoalesced.assertCleanEof();

    expect(outSplit).toEqual([{ type: "input_eof" }, { type: "close", reason: "done" }]);
    expect(outCoalesced).toEqual(outSplit);
  });

  it("rejects zero-length, oversized (> 4 MiB) pre-allocation, invalid UTF-8, unknown keys, and truncated EOF, latching failed state", () => {
    // Zero-length header
    const decZero = new FrameDecoder();
    expect(() => decZero.push(Buffer.from([0, 0, 0, 0]))).toThrow(ProtocolFrameError);
    expect(decZero.isFailed).toBe(true);
    // Latched failed state rejects subsequent valid frames.
    expect(() => decZero.push(encodeFrame({ type: "input_eof" }))).toThrow(ProtocolFrameError);

    // Oversized header (4 MiB + 1) rejected immediately on 4-byte header BEFORE body arrives.
    const decLarge = new FrameDecoder(MAX_FRAME_BYTES);
    const hdr = Buffer.alloc(4);
    hdr.writeUInt32BE(MAX_FRAME_BYTES + 1, 0);
    expect(() => decLarge.push(hdr)).toThrow(/exceeding hard cap/);
    expect(decLarge.isFailed).toBe(true);

    // encodeFrame cap
    const hugePayload = { data: "x".repeat(MAX_FRAME_BYTES + 10) };
    expect(() => encodeFrame(hugePayload)).toThrow(/exceeds hard cap/);

    // Invalid UTF-8 fatal decode
    const decUtf8 = new FrameDecoder();
    const badUtf8Body = Buffer.from([0xff, 0xfe, 0xfd]);
    const badUtf8Hdr = Buffer.alloc(4);
    badUtf8Hdr.writeUInt32BE(badUtf8Body.length, 0);
    expect(() => decUtf8.push(Buffer.concat([badUtf8Hdr, badUtf8Body]))).toThrow(/invalid UTF-8/i);

    // Truncated mid-frame EOF caught by assertCleanEof()
    const decTrunc = new FrameDecoder();
    const full = encodeFrame({ type: "input_eof" });
    expect(decTrunc.push(full.subarray(0, full.length - 2))).toEqual([]);
    expect(() => decTrunc.assertCleanEof()).toThrow(/trailing bytes/);

    // z.strictObject rejects unknown keys on executor frames (AP-020).
    const strictRes = ExecutorToParentFrameSchema.safeParse({
      type: "exit",
      code: 0,
      reason: "completed",
      userId: "forged-tenant-id",
    });
    expect(strictRes.success).toBe(false);
  });
});

describe.each<TransportKind>(["socketpair", "mtls"])("T-I5 & T-I5b: credit-based bounded backpressure over %s", (transportKind) => {
  it("streams 2,000 large frames (>= 16 MiB) under burst-stall slow WS within <= 64 frames / 4 MiB queue and <= 32 MiB post-GC heap delta with 0 drops", async () => {
    const frameCount = 2_000;
    const payloadChars = 8_500; // ~8.8 KiB/frame -> ~17.6 MiB total payload

    const session =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(session);

    triggerV8Gc();
    const baselineMem = process.memoryUsage();

    let maxHeapDeltaBytes = 0;
    let maxRssDeltaBytes = 0;

    const handle = await createRemoteQuery({
      transport: session.transport,
      secret: session.secret,
      init: buildBackpressureInit({
        scenario: "backpressure",
        scenarioConfig: { frameCount, payloadChars },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "start backpressure" } } as never;
      })(),
    });

    const pauseAt = new Set([100, 750, 1400]);
    let receivedDataFrames = 0;
    let lastIndex = -1;

    for await (const msg of handle.query) {
      if (msg.type === "assistant") {
        const text = (msg.message.content[0] as { text?: string })?.text ?? "";
        const idx = Number(text.slice(3, text.indexOf(":")));
        expect(idx).toBe(lastIndex + 1);
        lastIndex = idx;
        receivedDataFrames += 1;

        if (pauseAt.has(receivedDataFrames)) {
          // Simulate slow WebSocket client stall (3 x 150 ms) while executor keeps attempting to blast frames.
          await new Promise((r) => setTimeout(r, 150));
          triggerV8Gc();
          const cur = process.memoryUsage();
          maxHeapDeltaBytes = Math.max(maxHeapDeltaBytes, cur.heapUsed - baselineMem.heapUsed);
          maxRssDeltaBytes = Math.max(maxRssDeltaBytes, cur.rss - baselineMem.rss);
        }
      } else if (msg.type === "result") {
        break;
      }
    }

    const stats = handle.getStats();
    handle.query.close();
    await handle.waitForClosed();

    triggerV8Gc();
    const postMem = process.memoryUsage();
    maxHeapDeltaBytes = Math.max(maxHeapDeltaBytes, postMem.heapUsed - baselineMem.heapUsed);
    maxRssDeltaBytes = Math.max(maxRssDeltaBytes, postMem.rss - baselineMem.rss);

    const maxHeapDeltaMiB = maxHeapDeltaBytes / (1024 * 1024);
    const maxRssDeltaMiB = maxRssDeltaBytes / (1024 * 1024);

    console.info(
      "S4_BENCHMARK_JSON:",
      JSON.stringify({
        metric: "backpressure_2000_frames",
        transport: transportKind,
        framesDelivered: receivedDataFrames,
        approxTotalMiB: Number(((frameCount * (payloadChars + 300)) / (1024 * 1024)).toFixed(2)),
        maxObservedQueueFrames: stats.maxObservedQueueFrames,
        maxObservedQueueBytes: stats.maxObservedQueueBytes,
        totalCreditsSent: stats.totalCreditsSent,
        maxPostGcHeapDeltaMiB: Number(maxHeapDeltaMiB.toFixed(2)),
        maxRssDeltaMiB: Number(maxRssDeltaMiB.toFixed(2)),
      }),
    );

    expect(receivedDataFrames).toBe(frameCount);
    expect(stats.maxObservedQueueFrames).toBeLessThanOrEqual(INITIAL_CREDIT_FRAMES);
    expect(stats.maxObservedQueueBytes).toBeLessThanOrEqual(INITIAL_CREDIT_BYTES);
    expect(maxHeapDeltaMiB).toBeLessThanOrEqual(32);
    expect(stats.totalCreditsSent).toBeGreaterThan(0);
  });

  it("T-I5b: completes approval_request in < 30ms while recvQueue is saturated (zero head-of-line deadlock) and trips fail-closed fuse on rogue peer", async () => {
    // 1. Control plane stays live while sdk_message credit window is full!
    const session =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(session);

    let approvalHandled = false;
    // Do NOT start consuming `for await` yet — let the worker blast frames 0..63 to completely
    // saturate `recvQueue` at 64/64 frames (`totalSdkMessagesConsumed === 0`), then handle the
    // live `approval_request` emitted at frame 64 BEFORE a single sdk_message is consumed!
    let approvalDurationMs = -1;
    let queueFramesAtApproval = 0;
    let consumedAtApproval = -1;
    let resolveApprovalSeen: (() => void) | null = null;
    const approvalSeen = new Promise<void>((resolve) => {
      resolveApprovalSeen = resolve;
    });
    let handleRef: Awaited<ReturnType<typeof createRemoteQuery>> | null = null;

    const handle = await createRemoteQuery({
      transport: session.transport,
      secret: session.secret,
      init: buildBackpressureInit({
        scenario: "backpressure",
        scenarioConfig: {
          frameCount: 150,
          payloadChars: 8_500,
          triggerApprovalAtFrame: INITIAL_CREDIT_FRAMES,
        },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "control plane live check" } } as never;
      })(),
      approvalHooks: {
        handleApprovalRequest: async () => {
          approvalHandled = true;
          const st = handleRef?.getStats();
          queueFramesAtApproval = st?.maxObservedQueueFrames ?? 0;
          consumedAtApproval = st?.totalSdkMessagesConsumed ?? -1;
          resolveApprovalSeen?.();
          return { decision: "allow" };
        },
      },
    });
    handleRef = handle;

    // Wait for approval_request to arrive & be answered while recvQueue is 100% saturated and unconsumed.
    await approvalSeen;

    for await (const msg of handle.query) {
      if (msg.type === "result" && "result" in msg && typeof msg.result === "string") {
        const parsed = JSON.parse(msg.result) as { approvalDurationMs: number };
        approvalDurationMs = parsed.approvalDurationMs;
        break;
      }
    }
    const satStats = handle.getStats();
    handle.query.close();
    await handle.waitForClosed();

    console.info(
      "S4_BENCHMARK_JSON:",
      JSON.stringify({
        metric: "backpressure_live_approval_while_saturated",
        transport: transportKind,
        approvalDurationMs: Number(approvalDurationMs.toFixed(3)),
        queueFramesAtApproval,
        consumedAtApproval,
        maxObservedQueueFrames: satStats.maxObservedQueueFrames,
      }),
    );

    expect(approvalHandled).toBe(true);
    expect(consumedAtApproval).toBe(0);
    expect(queueFramesAtApproval).toBe(INITIAL_CREDIT_FRAMES);
    expect(satStats.maxObservedQueueFrames).toBe(INITIAL_CREDIT_FRAMES);
    expect(approvalDurationMs).toBeGreaterThanOrEqual(0);
    expect(approvalDurationMs).toBeLessThan(30);

    // 2. Hostile credit-ignoring peer trips parent fail-closed ProtocolBackpressureViolationError fuse.
    const rogueSession =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(rogueSession);

    const rogueHandle = await createRemoteQuery({
      transport: rogueSession.transport,
      secret: rogueSession.secret,
      init: buildBackpressureInit({
        scenario: "backpressure",
        scenarioConfig: {
          frameCount: 200,
          payloadChars: 2_000,
          ignoreCredits: true,
        },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "rogue blast" } } as never;
      })(),
    });

    // Stall consumer while rogue peer overflows the 64-frame cap.
    await new Promise((r) => setTimeout(r, 150));
    await expect(async () => {
      for await (const _m of rogueHandle.query) {
        void _m;
      }
    }).rejects.toThrow(ProtocolBackpressureViolationError);
  });
});
