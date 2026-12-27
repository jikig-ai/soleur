/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Guard 3: Anti-`tmpfs` Block-Storage Trap,
 * Non-Double-Counted KVM/`virtiofsd` Memory Accounting, Strict `stream_event` Delta Parser,
 * & CTO T1–T4 Threshold Evaluator Tests (4-row Mutation Matrix, always-on offline).
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero KVM dependency.
 */
import { describe, expect, it } from "vitest";
import { KATA_PIN } from "./kata-pin";
import {
  assertBlockBackedFilesystem,
  BTRFS_SUPER_MAGIC,
  computeHostMicroVmMemoryMiB,
  EXT4_SUPER_MAGIC,
  RAMFS_MAGIC,
  TMPFS_MAGIC,
  TmpfsBenchmarkTrapError,
} from "./kata-runner";
import {
  computeLatencySummary,
  evaluateS1bResults,
  extractDeltaLatenciesFromStreamLine,
  type S1bMeasuredInputs,
} from "./workloads";

function makeProcStatus(opts: {
  readonly name: string;
  readonly rssMiB: number;
  readonly hwmMiB: number;
  readonly anonMiB: number;
  readonly fileMiB: number;
  readonly shmemMiB: number;
}): string {
  const kib = (m: number): number => Math.round(m * 1024);
  return [
    `Name:\t${opts.name}`,
    `VmHWM:\t${kib(opts.hwmMiB)} kB`,
    `VmRSS:\t${kib(opts.rssMiB)} kB`,
    `RssAnon:\t${kib(opts.anonMiB)} kB`,
    `RssFile:\t${kib(opts.fileMiB)} kB`,
    `RssShmem:\t${kib(opts.shmemMiB)} kB`,
  ].join("\n");
}

function makePassingS1bInputs(): S1bMeasuredInputs {
  const summary = (count: number, p95Ms: number, maxMs = p95Ms) => ({
    count,
    minMs: p95Ms * 0.5,
    p50Ms: p95Ms * 0.8,
    p95Ms,
    maxMs,
    meanMs: p95Ms * 0.8,
  });

  return {
    s1b1aColdStart: { bare: summary(10, 120), kataVirtiofs: summary(10, 1200, 1800) },
    s1b1bWarmPool: { bare: summary(10, 120), kataVirtiofs: summary(10, 320, 480) },
    s1b2GitClone: {
      bare: summary(5, 180),
      kataVirtiofs: summary(5, 420),
      kataVirtioBlk: summary(5, 220),
    },
    s1b3NpmInstall: {
      bare: summary(5, 1100),
      kataVirtiofs: summary(5, 2200),
      kataVirtioBlk: summary(5, 1400),
    },
    s1b4OpenCloseIo: {
      bare: summary(5, 160),
      kataVirtiofs: summary(5, 520),
      kataVirtioBlk: summary(5, 210),
    },
    s1b5ToolRoundtrip: { bare: summary(10, 185), kataVirtiofs: summary(10, 290) },
    s1b6StreamingDelta: { bare: summary(250, 5), kataVirtiofs: summary(250, 18) },
    s1b7Memory: {
      bareSteadyMiB: 165,
      barePeakMiB: 170,
      kataSteadyMiB: 350,
      kataPeakMiB: 420,
      kataRawHwmMiB: 600,
    },
    s1b8Concurrent: {
      concurrency: 4,
      completed: 4,
      crashes: 0,
      crossVmLeaks: 0,
      singleVmP95Ms: 2500,
      concurrentP95Ms: 3200,
    },
    s1b9GuestKernelCompat: {
      guestKernelRelease: KATA_PIN.guestKernelRelease,
      isExpectedGuestKernel: true,
      unhandledEnosysCount: 0,
      allWorkloadsPassed: true,
    },
    s1b10SecurityPin: {
      sha256Verified: true,
      virtiofsdHardened: true,
      clhNoHostDevices: true,
      cuseBlocked: true,
      kvmBlocked: true,
      forbiddenHostDevsCount: 0,
      traversalBlocked: true,
      hostHomeIsolated: true,
    },
  };
}

describe("S1b Guard 3 — Anti-tmpfs Trap, Non-Double-Counted MicroVM Memory, & stream_event Parser", () => {
  it("Mutation Row 1 (RED): rejects TMPFS_MAGIC and RAMFS_MAGIC for both virtiofs and virtio-blk paths", () => {
    expect(() =>
      assertBlockBackedFilesystem("/data/s1b/virtiofs-ws", () => TMPFS_MAGIC),
    ).toThrow(TmpfsBenchmarkTrapError);

    expect(() =>
      assertBlockBackedFilesystem("/data/s1b/blk-dir", () => RAMFS_MAGIC),
    ).toThrow(TmpfsBenchmarkTrapError);

    expect(() => assertBlockBackedFilesystem("/data/s1b/invalid", () => 0)).toThrow(
      TmpfsBenchmarkTrapError,
    );
  });

  it("Mutation Row 2 (RED): prevents 2x double-counting of shared guest-RAM memfd between cloud-hypervisor and virtiofsd", () => {
    const statusCache = new Map<number, string>([
      [
        1001,
        makeProcStatus({
          name: "cloud-hypervisor",
          rssMiB: 230,
          hwmMiB: 240,
          anonMiB: 40,
          fileMiB: 10,
          shmemMiB: 180,
        }),
      ],
      [
        1002,
        makeProcStatus({
          name: "virtiofsd",
          rssMiB: 196,
          hwmMiB: 200,
          anonMiB: 12,
          fileMiB: 4,
          shmemMiB: 180,
        }),
      ],
    ]);
    const exeMap = new Map<number, string>([
      [1001, "/opt/kata/bin/cloud-hypervisor"],
      [1002, "/opt/kata/libexec/virtiofsd"],
    ]);

    const res = computeHostMicroVmMemoryMiB([1001, 1002], statusCache, exeMap);
    // Naive sum would be 230 + 196 = 426 MiB (double-counting 180 MiB shared guest memfd).
    // Deduplicated effective physical RAM = (40 + 12) + (10 + 4) + max(180, 180) = 246 MiB.
    expect(res.totalRssMiB).toBe(426);
    expect(res.effectiveMemMiB).toBe(246);
    expect(res.effectiveMemMiB).toBeLessThan(res.totalRssMiB);

    // Order-independence check: reversed PID order must yield identical result.
    const reversed = computeHostMicroVmMemoryMiB([1002, 1001], statusCache, exeMap);
    expect(reversed.effectiveMemMiB).toBe(res.effectiveMemMiB);

    // Duplicate PIDs must be deduplicated, and same-executable RssFile must take max once.
    const duped = computeHostMicroVmMemoryMiB([1001, 1001, 1002], statusCache, exeMap);
    expect(duped.effectiveMemMiB).toBe(res.effectiveMemMiB);

    const twoSameExe = new Map<number, string>([
      [2001, makeProcStatus({ name: "virtiofsd", rssMiB: 20, hwmMiB: 20, anonMiB: 5, fileMiB: 10, shmemMiB: 5 })],
      [2002, makeProcStatus({ name: "virtiofsd", rssMiB: 18, hwmMiB: 18, anonMiB: 4, fileMiB: 9, shmemMiB: 5 })],
    ]);
    const sameExeMap = new Map<number, string>([
      [2001, "/opt/kata/libexec/virtiofsd"],
      [2002, "/opt/kata/libexec/virtiofsd"],
    ]);
    // (5 + 4) anon + max(10, 9) file + max(5, 5) shmem = 24 MiB (not 33 MiB)
    expect(computeHostMicroVmMemoryMiB([2001, 2002], twoSameExe, sameExeMap).effectiveMemMiB).toBe(24);
  });

  it("Mutation Row 3 (RED): extracts deltas strictly from stream_event content_block_delta and ignores assistant/result echoes", () => {
    const emitted = 1798320000000;
    const received = emitted + 7;
    const token = `[D1:${emitted}] `;

    const streamEventLine = JSON.stringify({
      type: "stream_event",
      event: {
        type: "content_block_delta",
        index: 0,
        delta: { type: "text_delta", text: token },
      },
    });
    const assistantEchoLine = JSON.stringify({
      type: "assistant",
      message: { content: [{ type: "text", text: token }] },
    });
    const resultEchoLine = JSON.stringify({
      type: "result",
      result: token,
    });

    const inputJsonDeltaLine = JSON.stringify({
      type: "stream_event",
      event: {
        type: "content_block_delta",
        index: 0,
        delta: { type: "input_json_delta", text: token },
      },
    });

    expect(extractDeltaLatenciesFromStreamLine(streamEventLine, received)).toEqual([7]);
    expect(extractDeltaLatenciesFromStreamLine(inputJsonDeltaLine, received)).toEqual([]);
    expect(extractDeltaLatenciesFromStreamLine(streamEventLine, Number.NaN)).toEqual([]);
    expect(extractDeltaLatenciesFromStreamLine(assistantEchoLine, received)).toEqual([]);
    expect(extractDeltaLatenciesFromStreamLine(resultEchoLine, received)).toEqual([]);
    expect(extractDeltaLatenciesFromStreamLine("not-json-line", received)).toEqual([]);
  });

  it("Mutation Row 4 (non-canonical must-PASS): accepts EXT4/BTRFS magics and clean S1b evaluation matrix", () => {
    expect(assertBlockBackedFilesystem("/data/s1b", () => EXT4_SUPER_MAGIC)).toEqual({
      fsMagic: EXT4_SUPER_MAGIC,
      fsName: "ext4",
    });
    expect(assertBlockBackedFilesystem("/home/s1b", () => BTRFS_SUPER_MAGIC)).toEqual({
      fsMagic: BTRFS_SUPER_MAGIC,
      fsName: "btrfs",
    });

    const evalPass = evaluateS1bResults(makePassingS1bInputs());
    expect(evalPass.overallPassed).toBe(true);
    expect(evalPass.virtioBlkIoPassed).toBe(true);
    expect(evalPass.criteria).toHaveLength(11);
  });

  it("enforces CTO T3: virtiofs S1b-2 breach fails overall S1b even when virtio-blk passes", () => {
    const inputs = makePassingS1bInputs();
    const mutated: S1bMeasuredInputs = {
      ...inputs,
      s1b2GitClone: {
        bare: inputs.s1b2GitClone.bare,
        // 900 / 180 = 5.0x > 4.0x on virtiofs, while virtio-blk is 220 / 180 = 1.22x
        kataVirtiofs: { count: 5, minMs: 800, p50Ms: 850, p95Ms: 900, maxMs: 950, meanMs: 860 },
        kataVirtioBlk: inputs.s1b2GitClone.kataVirtioBlk,
      },
    };
    const res = evaluateS1bResults(mutated);
    expect(res.overallPassed).toBe(false);
    expect(res.virtioBlkIoPassed).toBe(true);
    expect(res.criteria.find((c) => c.id === "S1b-2")?.passed).toBe(false);
  });

  it("computes deterministic latency percentiles", () => {
    const s = computeLatencySummary([50, 10, 40, 20, 30]);
    expect(s.count).toBe(5);
    expect(s.minMs).toBe(10);
    expect(s.p50Ms).toBe(30);
    expect(s.p95Ms).toBe(50);
    expect(s.maxMs).toBe(50);
    expect(s.meanMs).toBe(30);
  });
});
