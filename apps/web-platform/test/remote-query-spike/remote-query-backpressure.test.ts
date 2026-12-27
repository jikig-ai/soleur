/**
 * Stage 0 Spike S4 (#9846) — Framing Edge-Case Unit Tests (T-U1),
 * Credit-Based Bounded Backpressure under Slow WebSocket Client (T-I5: both 64-frame cap
 * and 4 MiB byte cap), Non-Deadlock Control-Plane Proof while Queue Saturated (T-I5b),
 * and Fail-Closed Rogue Peer Fuse (frame cap & byte cap).
 *
 * Per CTO Ruling T1-r2 (2026-12-26): S4-3 gates on post-GC `heapUsed + external` delta
 * `<= 32 MiB` (noting `external` already includes `arrayBuffers` in Node v26), paired with
 * deterministic `recvQueue <= 64 frames` and `<= 4 MiB`, while logging `rss` observationally.
 */
import v8 from "node:v8";
import vm from "node:vm";
import { afterEach, describe, expect, it, vi } from "vitest";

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

let cachedGc: (() => void) | null = null;
function triggerV8Gc(): void {
  if (cachedGc === null) {
    v8.setFlagsFromString("--expose_gc");
    cachedGc = vm.runInNewContext("gc") as () => void;
  }
  cachedGc();
}

function logBenchmark(payload: Record<string, unknown>): void {
  const flag = process.env.S4_BENCHMARK_LOG;
  if (flag && flag !== "0" && flag !== "false") {
    console.info("S4_BENCHMARK_JSON:", JSON.stringify(payload));
  }
}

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
      allowedTools: ["Read", "Grep", "Glob"],
      disallowedTools: ["Edit", "Write"],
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

    const decSplit = new FrameDecoder();
    const outSplit: unknown[] = [];
    for (let i = 0; i < combined.length; i += 1) {
      for (const item of decSplit.push(combined.subarray(i, i + 1))) {
        outSplit.push(item.payload);
      }
    }
    decSplit.assertCleanEof();

    const decCoalesced = new FrameDecoder();
    const outCoalesced = decCoalesced.push(combined).map((x) => x.payload);
    decCoalesced.assertCleanEof();

    expect(outSplit).toEqual([{ type: "input_eof" }, { type: "close", reason: "done" }]);
    expect(outCoalesced).toEqual(outSplit);
  });

  it("rejects zero-length, oversized (> 4 MiB) pre-alloc, malformed JSON, buffer/chunk overflow, invalid UTF-8, unknown keys, and truncated EOF", () => {
    // Zero-length header + latched failed state
    const decZero = new FrameDecoder();
    expect(() => decZero.push(Buffer.from([0, 0, 0, 0]))).toThrow(ProtocolFrameError);
    expect(decZero.isFailed).toBe(true);
    expect(() => decZero.push(encodeFrame({ type: "input_eof" }))).toThrow(ProtocolFrameError);

    // Oversized header (4 MiB + 1) rejected immediately on 4-byte header BEFORE body arrives.
    const decLarge = new FrameDecoder(MAX_FRAME_BYTES);
    const hdr = Buffer.alloc(4);
    hdr.writeUInt32BE(MAX_FRAME_BYTES + 1, 0);
    expect(() => decLarge.push(hdr)).toThrow(/exceeding hard cap/);
    expect(decLarge.isFailed).toBe(true);

    // encodeFrame cap (pre-alloc check)
    const hugePayload = { data: "x".repeat(MAX_FRAME_BYTES + 10) };
    expect(() => encodeFrame(hugePayload)).toThrow(/exceeds hard cap/);

    // Invalid JSON payload
    const decJson = new FrameDecoder();
    const badJsonBody = Buffer.from("{not-valid-json", "utf8");
    const badJsonHdr = Buffer.alloc(4);
    badJsonHdr.writeUInt32BE(badJsonBody.length, 0);
    expect(() => decJson.push(Buffer.concat([badJsonHdr, badJsonBody]))).toThrow(/not valid JSON/);

    // Invalid UTF-8 fatal decode
    const decUtf8 = new FrameDecoder();
    const badUtf8Body = Buffer.from([0xff, 0xfe, 0xfd]);
    const badUtf8Hdr = Buffer.alloc(4);
    badUtf8Hdr.writeUInt32BE(badUtf8Body.length, 0);
    expect(() => decUtf8.push(Buffer.concat([badUtf8Hdr, badUtf8Body]))).toThrow(/invalid UTF-8/i);

    // Byte buffer overflow cap
    const decBufOver = new FrameDecoder(1_024);
    const partialHdr = Buffer.alloc(4);
    partialHdr.writeUInt32BE(1_000, 0);
    decBufOver.push(partialHdr);
    expect(() => decBufOver.push(Buffer.alloc(2_500))).toThrow(/exceed hard ceiling/);

    // Small-chunk count cap (defeats O(K^2) tiny-chunk heap amplification)
    const decChunkOver = new FrameDecoder(MAX_FRAME_BYTES, 16);
    const hdrChunk = Buffer.alloc(4);
    hdrChunk.writeUInt32BE(100, 0);
    decChunkOver.push(hdrChunk);
    expect(() => {
      for (let i = 0; i < 20; i += 1) {
        decChunkOver.push(Buffer.from("a"));
      }
    }).toThrow(/queued chunks/);

    // Truncated mid-frame EOF caught by assertCleanEof()
    const decTrunc = new FrameDecoder();
    const full = encodeFrame({ type: "input_eof" });
    expect(decTrunc.push(full.subarray(0, full.length - 2))).toEqual([]);
    expect(() => decTrunc.assertCleanEof()).toThrow(/trailing bytes/);

    // z.strictObject rejects unknown keys on executor frames.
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
  it("T-I5a: streams 2,000 large frames (>= 16 MiB) under burst-stall slow WS within <= 64 frames / 4 MiB queue and <= 32 MiB post-GC (heapUsed+external) delta", async () => {
    const frameCount = 2_000;
    const payloadChars = 8_500;

    const session =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(session);

    triggerV8Gc();
    const baselineMem = process.memoryUsage();
    const baselineManaged = baselineMem.heapUsed + baselineMem.external;

    let maxHeapDeltaBytes = 0;
    let maxManagedDeltaBytes = 0;
    let maxArrayBuffersDeltaBytes = 0;
    let maxRssDeltaBytes = 0;

    const sampleMemory = (): void => {
      triggerV8Gc();
      const cur = process.memoryUsage();
      maxHeapDeltaBytes = Math.max(maxHeapDeltaBytes, cur.heapUsed - baselineMem.heapUsed);
      maxManagedDeltaBytes = Math.max(maxManagedDeltaBytes, cur.heapUsed + cur.external - baselineManaged);
      maxArrayBuffersDeltaBytes = Math.max(
        maxArrayBuffersDeltaBytes,
        cur.arrayBuffers - baselineMem.arrayBuffers,
      );
      maxRssDeltaBytes = Math.max(maxRssDeltaBytes, cur.rss - baselineMem.rss);
    };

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
          await new Promise((r) => setTimeout(r, 150));
          sampleMemory();
        }
      } else if (msg.type === "result") {
        break;
      }
    }

    const stats = handle.getStats();
    handle.query.close();
    await handle.waitForClosed();
    sampleMemory();

    const maxHeapDeltaMiB = maxHeapDeltaBytes / (1024 * 1024);
    const maxManagedDeltaMiB = maxManagedDeltaBytes / (1024 * 1024);
    const maxArrayBuffersDeltaMiB = maxArrayBuffersDeltaBytes / (1024 * 1024);
    const maxRssDeltaMiB = maxRssDeltaBytes / (1024 * 1024);

    logBenchmark({
      metric: "backpressure_2000_frames",
      transport: transportKind,
      framesDelivered: receivedDataFrames,
      approxTotalMiB: Number(((frameCount * (payloadChars + 300)) / (1024 * 1024)).toFixed(2)),
      maxObservedQueueFrames: stats.maxObservedQueueFrames,
      maxObservedQueueBytes: stats.maxObservedQueueBytes,
      totalCreditsSent: stats.totalCreditsSent,
      maxPostGcHeapDeltaMiB: Number(maxHeapDeltaMiB.toFixed(2)),
      maxPostGcHeapPlusExternalDeltaMiB: Number(maxManagedDeltaMiB.toFixed(2)),
      maxArrayBuffersDeltaMiB: Number(maxArrayBuffersDeltaMiB.toFixed(2)),
      maxRssDeltaMiB: Number(maxRssDeltaMiB.toFixed(2)),
    });

    expect(receivedDataFrames).toBe(frameCount);
    expect(stats.maxObservedQueueFrames).toBeLessThanOrEqual(INITIAL_CREDIT_FRAMES);
    expect(stats.maxObservedQueueBytes).toBeLessThanOrEqual(INITIAL_CREDIT_BYTES);
    // CTO ruling T1-r2: gate on non-overlapping heapUsed + external <= 32 MiB!
    expect(maxManagedDeltaMiB).toBeLessThanOrEqual(32);
    // Batched credit replenishment must NOT storm 1:1 per frame.
    expect(stats.totalCreditsSent).toBeGreaterThan(0);
    expect(stats.totalCreditsSent).toBeLessThan(frameCount / 4);
  });

  it("T-I5c: exercises the 4 MiB byte-credit ceiling with 32 x 320 KiB frames (binding byte cap before 64-frame cap)", async () => {
    const frameCount = 32;
    const payloadChars = 320_000; // ~320 KiB/frame -> ~12 frames hit the 4 MiB byte ceiling!

    const session =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(session);

    const handle = await createRemoteQuery({
      transport: session.transport,
      secret: session.secret,
      init: buildBackpressureInit({
        scenario: "backpressure",
        scenarioConfig: { frameCount, payloadChars },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "start byte-cap test" } } as never;
      })(),
    });

    // Wait until the byte-credit window fills (>= 3 MiB queued) before starting consumption.
    await vi.waitFor(() => {
      expect(handle.getStats().maxObservedQueueBytes).toBeGreaterThan(3 * 1024 * 1024);
    });

    let delivered = 0;
    for await (const msg of handle.query) {
      if (msg.type === "assistant") {
        delivered += 1;
      } else if (msg.type === "result") {
        break;
      }
    }
    const stats = handle.getStats();
    handle.query.close();
    await handle.waitForClosed();

    logBenchmark({
      metric: "backpressure_byte_cap_4mib",
      transport: transportKind,
      framesDelivered: delivered,
      maxObservedQueueFrames: stats.maxObservedQueueFrames,
      maxObservedQueueBytes: stats.maxObservedQueueBytes,
      totalCreditsSent: stats.totalCreditsSent,
    });

    expect(delivered).toBe(frameCount);
    // Bound by the 4 MiB byte window well before reaching 64 frames!
    expect(stats.maxObservedQueueFrames).toBeLessThan(20);
    expect(stats.maxObservedQueueBytes).toBeGreaterThan(3 * 1024 * 1024);
    expect(stats.maxObservedQueueBytes).toBeLessThanOrEqual(INITIAL_CREDIT_BYTES);
  });

  it("T-I5b: completes approval_request while recvQueue is deterministically saturated 64/64 (zero head-of-line deadlock)", async () => {
    const session =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(session);

    let approvalHandled = false;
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
        handleApprovalRequest: async ({ request }) => {
          if (request.requestId === "bp-live-approval") {
            approvalHandled = true;
            const st = handleRef?.getStats();
            queueFramesAtApproval = st?.maxObservedQueueFrames ?? 0;
            consumedAtApproval = st?.totalSdkMessagesConsumed ?? -1;
            resolveApprovalSeen?.();
          }
          return { decision: "allow" };
        },
      },
    });
    handleRef = handle;

    // Deterministically wait until parent observes full 64/64 saturation (zero blind sleep!),
    // then signal worker via egress_state to fire approval_request while consumer is still paused.
    await vi.waitFor(() => {
      expect(handle.getStats().maxObservedQueueFrames).toBe(INITIAL_CREDIT_FRAMES);
    });
    await handle.sendEgressState({ epoch: 1, chainLive: true, revoked: false });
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

    logBenchmark({
      metric: "backpressure_live_approval_while_saturated",
      transport: transportKind,
      approvalDurationMs: Number(approvalDurationMs.toFixed(3)),
      queueFramesAtApproval,
      consumedAtApproval,
      maxObservedQueueFrames: satStats.maxObservedQueueFrames,
    });

    expect(approvalHandled).toBe(true);
    expect(consumedAtApproval).toBe(0);
    expect(queueFramesAtApproval).toBe(INITIAL_CREDIT_FRAMES);
    expect(satStats.maxObservedQueueFrames).toBe(INITIAL_CREDIT_FRAMES);
    expect(approvalDurationMs).toBeGreaterThanOrEqual(0);
    expect(approvalDurationMs).toBeLessThan(30);
  });

  it("T-I5d: trips fail-closed ProtocolBackpressureViolationError fuse on both frame-cap and byte-cap rogue peers", async () => {
    // 1. Frame-cap violation (200 small frames with ignoreCredits: true)
    const frameRogue =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(frameRogue);

    const frameRogueHandle = await createRemoteQuery({
      transport: frameRogue.transport,
      secret: frameRogue.secret,
      init: buildBackpressureInit({
        scenario: "backpressure",
        scenarioConfig: {
          frameCount: 200,
          payloadChars: 2_000,
          ignoreCredits: true,
        },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "rogue frame blast" } } as never;
      })(),
    });

    // Deterministic wait (no blind setTimeout): waitForClosed resolves the instant the fuse trips!
    await frameRogueHandle.waitForClosed();
    await expect(async () => {
      for await (const _m of frameRogueHandle.query) {
        void _m;
      }
    }).rejects.toThrow(ProtocolBackpressureViolationError);

    // 2. Byte-cap violation (20 x 300 KiB = 6 MiB > 4 MiB with ignoreCredits: true, < 64 frames!)
    const byteRogue =
      transportKind === "socketpair" ? await spawnSocketpairWorker() : await spawnFramedMtlsWorker();
    activeSessions.push(byteRogue);

    const byteRogueHandle = await createRemoteQuery({
      transport: byteRogue.transport,
      secret: byteRogue.secret,
      init: buildBackpressureInit({
        scenario: "backpressure",
        scenarioConfig: {
          frameCount: 20,
          payloadChars: 300_000,
          ignoreCredits: true,
        },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "rogue byte blast" } } as never;
      })(),
    });

    await byteRogueHandle.waitForClosed();
    await expect(async () => {
      for await (const _m of byteRogueHandle.query) {
        void _m;
      }
    }).rejects.toThrow(ProtocolBackpressureViolationError);
  });
});
