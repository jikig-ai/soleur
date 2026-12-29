/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Locked Pre-Run Criteria
 * Evaluator (`S2-1`–`S2-8`, CTO Rulings T1–T4), Anti-Vacuity Guard 3, &
 * Fail-Closed Redacted `s2.conformance.v1` Canonical JSON Serializer (CLO C2).
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { createHash } from "node:crypto";
import { z } from "zod/v4";

export const S2_SCHEMA_VERSION = "s2.conformance.v1" as const;
export const S2_PHASE_A_EXPECTED_CHECK_FLOOR = 6;
export const S2_FULL_EXPECTED_CHECK_FLOOR = 8;

export const S2_EXIT_CODES = {
  PASS: 0,
  CRITERIA_OR_VACUITY_FAIL: 1,
  CONFIG_OR_STORAGE_GUARD_FAIL: 2,
  SUBSTRATE_UNAVAILABLE: 3,
} as const;

export const S2_THRESHOLDS = {
  s2_1: {
    minTrials: 10,
    maxReadyP95Ms: 1_500,
    maxReadyMaxMs: 3_000,
    maxOrchestrationDeltaP95Ms: 250,
  },
  s2_2: {
    defaultMemoryHighBytes: null,
    defaultMemoryMaxBytes: 1024 * 1024 * 1024,
    defaultMemorySwapMaxBytes: 0,
    defaultTasksMax: 256,
    maxPidsPeak: 256,
  },
  s2_3: {
    maxParentDeathReapMaxMs: 2_000,
    maxParentDeathReapP95Ms: 1_500,
    maxCrashReconcileMs: 3_000,
    maxPostReconcileReapMs: 2_000,
  },
  s2_4: {
    minFiles: 1_000,
    minIterations: 5,
    maxDirectfsRatio: 6.0,
    maxDirectfsP95Ms: 2_000,
  },
  s2_6: {
    maxOfflineSuiteMs: 10_000,
  },
  s2_7: {
    maxS1a2Ratio: 6.0,
    maxS1a2P95Ms: 2_000,
    maxS1a6P50Ms: 5,
    maxS1a6P95Ms: 50,
    maxS1a6DeltaMs: 40,
    minS1a8Concurrent: 4,
    maxS1a8Slowdown: 2.5,
  },
  s2_8: {
    minTurns: 5,
    minDeltas: 250,
    maxP50Ms: 5,
    maxBrokerHopIncP95Ms: 15,
    maxTotalBrokeredP95Ms: 50,
  },
} as const;

const FINITE_NONNEG = z.number().finite().nonnegative();

export const S2_1_MEASUREMENT_SCHEMA = z.strictObject({
  authRejectionsPassed: z.boolean(),
  authRejectionCasesPassed: z.number().int().nonnegative(),
  authRejectionCasesTotal: z.number().int().positive(),
  trials: z.number().int().nonnegative(),
  bareRunscReadyP95Ms: FINITE_NONNEG,
  supervisedReadyP95Ms: FINITE_NONNEG,
  supervisedReadyMaxMs: FINITE_NONNEG,
  orchestrationDeltaP95Ms: z.number().finite(),
  stageBreakdownP95Ms: z.strictObject({
    authMs: FINITE_NONNEG,
    stateFsyncMs: FINITE_NONNEG,
    launchMs: FINITE_NONNEG,
  }),
});

export const S2_2_MEASUREMENT_SCHEMA = z.strictObject({
  cgroupV2ReadbackVerified: z.boolean(),
  userControlDirUnchanged: z.boolean(),
  guestRlimitNprocBlocked: z.boolean(),
  guestPidsPeak: z.number().int().nonnegative(),
  hostCgroupPidsMaxBlocked: z.boolean(),
  hostPidsMaxEventsDelta: z.number().int().nonnegative(),
  oomResultObserved: z.string().regex(/^[a-z0-9_-]{1,32}$/),
  sliceOomKillDelta: z.number().int().nonnegative(),
  swapCurrentBytes: z.number().int().nonnegative(),
  watchdogTimedOut: z.boolean(),
  lingeringScopesAfterExit: z.number().int().nonnegative(),
});

export const S2_3_MEASUREMENT_SCHEMA = z.strictObject({
  parentDeathReapP95Ms: FINITE_NONNEG,
  parentDeathReapMaxMs: FINITE_NONNEG,
  orphanedPidsAfterParentKill: z.number().int().nonnegative(),
  orphanedContainersAfterParentKill: z.number().int().nonnegative(),
  orphanedScopesAfterParentKill: z.number().int().nonnegative(),
  crashReconcileElapsedMs: FINITE_NONNEG,
  orphansAfterCrashReconcile: z.number().int().nonnegative(),
  phantomLaunchingCleaned: z.boolean(),
  livePeerPreserved: z.boolean(),
  postReconcileReapMs: FINITE_NONNEG,
  reapTargetsScopeAndContainer: z.boolean(),
});

export const S2_4_ARM_SCHEMA = z.strictObject({
  p50Ms: FINITE_NONNEG,
  p95Ms: FINITE_NONNEG,
  maxMs: FINITE_NONNEG,
  ratioVsNativeP50: FINITE_NONNEG,
  ratioVsNativeP95: FINITE_NONNEG,
  hostPersistedMarker: z.boolean(),
  inSandboxMountObserved: z.boolean(),
});

export const S2_4_MEASUREMENT_SCHEMA = z.strictObject({
  fsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
  fsMagicHex: z.string().regex(/^0x[0-9a-f]+$/),
  statfsGuardRejectsTmpfs: z.boolean(),
  siblingWorkspaceEnoent: z.boolean(),
  bindIndirectionRejectedBeforeLaunch: z.boolean(),
  fileCount: z.number().int().nonnegative(),
  iterations: z.number().int().nonnegative(),
  nativeBind: S2_4_ARM_SCHEMA,
  directfsTrueOverlayNone: S2_4_ARM_SCHEMA,
  directfsFalseOverlayNone: S2_4_ARM_SCHEMA,
  directfsTrueOverlayRootSelf: S2_4_ARM_SCHEMA,
  directfsTrueOverlayAllMemory: S2_4_ARM_SCHEMA,
});

export const S2_5_MEASUREMENT_SCHEMA = z.strictObject({
  dockerTupleCheckPassed: z.boolean(),
  dockerTupleCount: z.number().int().nonnegative(),
  dockerTuplePostureHash: z.string().regex(/^[0-9a-f]{8,64}$/),
  capAddCountAcrossTuples: z.number().int().nonnegative(),
  bootstrapControlsDelivered: z.boolean(),
  web1Image: z.string().min(1).max(64),
  web2Image: z.string().min(1).max(64),
});

export const S2_6_MEASUREMENT_SCHEMA = z.strictObject({
  prodRuntimeFilesEdited: z.number().int().nonnegative(),
  boundaryGuardPassed: z.boolean(),
  offlineSuiteDurationMs: FINITE_NONNEG,
  adr355RemainsProposed: z.boolean(),
});

export const S2_7_MEASUREMENT_SCHEMA = z.strictObject({
  hostClass: z.literal("cpx32"),
  osVersion: z.string().min(1).max(64),
  systemBusScopesVerified: z.boolean(),
  bindsToKillAllSurvivingPids: z.number().int().nonnegative(),
  postRestartStaleRunscDirs: z.number().int().nonnegative(),
  ubuntuUsernsRestrictVerified: z.boolean(),
  s1a2GitCloneRatio: FINITE_NONNEG,
  s1a2GitCloneP95Ms: FINITE_NONNEG,
  s1a6DirectStreamP50Ms: FINITE_NONNEG,
  s1a6DirectStreamP95Ms: FINITE_NONNEG,
  s1a6DirectStreamDeltaMs: z.number().finite(),
  s1a8ConcurrentCompleted: z.number().int().nonnegative(),
  s1a8ConcurrentTotal: z.number().int().positive(),
  s1a8CrashesOrOomsOrLeaks: z.number().int().nonnegative(),
  s1a8SlowdownRatio: FINITE_NONNEG,
});

export const S2_8_BRIDGE_ARM_SCHEMA = z.strictObject({
  bridgeKind: z.enum(["socat", "uds-native"]),
  turnsCompleted: z.number().int().nonnegative(),
  totalDeltas: z.number().int().nonnegative(),
  droppedDeltas: z.number().int().nonnegative(),
  p50Ms: FINITE_NONNEG,
  directP95Ms: FINITE_NONNEG,
  brokeredP95Ms: FINITE_NONNEG,
  incP95Ms: z.number().finite(),
  sampleMemory: z.boolean(),
  cutShortResetVerified: z.boolean(),
});

export const S2_8_MEASUREMENT_SCHEMA = z.strictObject({
  socat: S2_8_BRIDGE_ARM_SCHEMA.extend({ bridgeKind: z.literal("socat") }),
  udsNative: S2_8_BRIDGE_ARM_SCHEMA.extend({ bridgeKind: z.literal("uds-native") }),
});

export const S2_PHASE_A_INPUT_SCHEMA = z.strictObject({
  s2_1: S2_1_MEASUREMENT_SCHEMA,
  s2_2: S2_2_MEASUREMENT_SCHEMA,
  s2_3: S2_3_MEASUREMENT_SCHEMA,
  s2_4: S2_4_MEASUREMENT_SCHEMA,
  s2_5: S2_5_MEASUREMENT_SCHEMA,
  s2_6: S2_6_MEASUREMENT_SCHEMA,
});

export const S2_PHASE_B_INPUT_SCHEMA = z.strictObject({
  s2_7: S2_7_MEASUREMENT_SCHEMA,
  s2_8: S2_8_MEASUREMENT_SCHEMA,
});

export type S2PhaseAMeasurements = z.infer<typeof S2_PHASE_A_INPUT_SCHEMA>;
export type S2PhaseBMeasurements = z.infer<typeof S2_PHASE_B_INPUT_SCHEMA>;
export type S2BridgeArmMeasurement = z.infer<typeof S2_8_BRIDGE_ARM_SCHEMA>;

export const S2_GATE_RESULT_SCHEMA = z.strictObject({
  gate: z.enum(["S2-1", "S2-2", "S2-3", "S2-4", "S2-5", "S2-6", "S2-7", "S2-8"]),
  passed: z.boolean(),
  reasons: z.array(z.string().max(256)),
});

export const S2_VERDICT_SCHEMA = z.enum([
  "PHASE-A PASS (PENDING PHASE-B CPX32 CONFORMANCE)",
  "PASS",
  "FAIL",
]);

export type S2Verdict = z.infer<typeof S2_VERDICT_SCHEMA>;

const S2_REPORT_COMMON_FIELDS = {
  schemaVersion: z.literal(S2_SCHEMA_VERSION),
  runId: z.string().regex(/^[a-zA-Z0-9._-]{3,80}$/),
  recordedAtUtc: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/),
  expectedFloor: z.number().int().min(S2_PHASE_A_EXPECTED_CHECK_FLOOR),
  evaluatedGates: z.number().int().nonnegative(),
  passedGates: z.number().int().nonnegative(),
  gates: z.array(S2_GATE_RESULT_SCHEMA),
  phaseA: S2_PHASE_A_INPUT_SCHEMA,
};

export const S2_CONFORMANCE_REPORT_SCHEMA = z
  .discriminatedUnion("phase", [
    z.strictObject({
      ...S2_REPORT_COMMON_FIELDS,
      phase: z.literal("phase-a"),
      verdict: z.enum(["PHASE-A PASS (PENDING PHASE-B CPX32 CONFORMANCE)", "FAIL"]),
      selectedBridge: z.null(),
      persistentBridgeMandatory: z.literal(false),
      phaseB: z.null(),
    }),
    z.strictObject({
      ...S2_REPORT_COMMON_FIELDS,
      phase: z.literal("phase-a+b"),
      verdict: z.enum(["PASS", "FAIL"]),
      selectedBridge: z.enum(["socat", "uds-native", "none"]),
      persistentBridgeMandatory: z.boolean(),
      phaseB: S2_PHASE_B_INPUT_SCHEMA,
    }),
  ])
  .superRefine((report, ctx) => {
    const seen = new Set<string>();
    for (const g of report.gates) {
      if (seen.has(g.gate)) {
        ctx.addIssue({
          code: "custom",
          message: `Duplicate gate entry: ${g.gate}`,
        });
      }
      seen.add(g.gate);
    }
    if (report.evaluatedGates !== report.gates.length) {
      ctx.addIssue({
        code: "custom",
        message: `evaluatedGates=${report.evaluatedGates} != gates.length=${report.gates.length}`,
      });
    }
    const actualPassed = report.gates.filter((g) => g.passed).length;
    if (report.passedGates !== actualPassed) {
      ctx.addIssue({
        code: "custom",
        message: `passedGates=${report.passedGates} != actual passed count=${actualPassed}`,
      });
    }
    const expectedPassVerdict =
      report.phase === "phase-a"
        ? "PHASE-A PASS (PENDING PHASE-B CPX32 CONFORMANCE)"
        : "PASS";
    if (report.phase === "phase-a+b" && report.expectedFloor < S2_FULL_EXPECTED_CHECK_FLOOR) {
      ctx.addIssue({
        code: "custom",
        message: `phase-a+b requires expectedFloor >= ${S2_FULL_EXPECTED_CHECK_FLOOR}`,
      });
    }
    const shouldPass =
      report.evaluatedGates >= report.expectedFloor &&
      report.passedGates === report.evaluatedGates;
    const expectedVerdict = shouldPass ? expectedPassVerdict : "FAIL";
    if (report.verdict !== expectedVerdict) {
      ctx.addIssue({
        code: "custom",
        message: `verdict=${report.verdict} contradicts gate results (expected ${expectedVerdict})`,
      });
    }
  });

export type S2ConformanceReport = z.infer<typeof S2_CONFORMANCE_REPORT_SCHEMA>;
export type S2GateResult = z.infer<typeof S2_GATE_RESULT_SCHEMA>;

function bridgeArmPassesS2_8(arm: S2BridgeArmMeasurement): {
  readonly passed: boolean;
  readonly reasons: string[];
} {
  const reasons: string[] = [];
  if (arm.sampleMemory !== false) {
    reasons.push(`${arm.bridgeKind}: sampleMemory must be false during streaming measurement`);
  }
  if (arm.turnsCompleted < S2_THRESHOLDS.s2_8.minTurns) {
    reasons.push(`${arm.bridgeKind}: turnsCompleted=${arm.turnsCompleted} < ${S2_THRESHOLDS.s2_8.minTurns}`);
  }
  if (arm.totalDeltas < S2_THRESHOLDS.s2_8.minDeltas) {
    reasons.push(`${arm.bridgeKind}: totalDeltas=${arm.totalDeltas} < ${S2_THRESHOLDS.s2_8.minDeltas}`);
  }
  if (arm.droppedDeltas !== 0) {
    reasons.push(`${arm.bridgeKind}: droppedDeltas=${arm.droppedDeltas} != 0`);
  }
  if (arm.p50Ms > S2_THRESHOLDS.s2_8.maxP50Ms) {
    reasons.push(`${arm.bridgeKind}: p50Ms=${arm.p50Ms.toFixed(2)} > ${S2_THRESHOLDS.s2_8.maxP50Ms}`);
  }
  if (arm.incP95Ms > S2_THRESHOLDS.s2_8.maxBrokerHopIncP95Ms) {
    reasons.push(
      `${arm.bridgeKind}: incP95Ms=${arm.incP95Ms.toFixed(2)} > ${S2_THRESHOLDS.s2_8.maxBrokerHopIncP95Ms}`,
    );
  }
  if (arm.brokeredP95Ms > S2_THRESHOLDS.s2_8.maxTotalBrokeredP95Ms) {
    reasons.push(
      `${arm.bridgeKind}: brokeredP95Ms=${arm.brokeredP95Ms.toFixed(2)} > ${S2_THRESHOLDS.s2_8.maxTotalBrokeredP95Ms}`,
    );
  }
  if (!arm.cutShortResetVerified) {
    reasons.push(`${arm.bridgeKind}: CUT_SHORT TCP RST fidelity not verified`);
  }
  return { passed: reasons.length === 0, reasons };
}

export function evaluatePhaseAResults(rawInput: S2PhaseAMeasurements): readonly S2GateResult[] {
  const input = S2_PHASE_A_INPUT_SCHEMA.parse(rawInput);

  // S2-1
  const r1: string[] = [];
  if (!input.s2_1.authRejectionsPassed || input.s2_1.authRejectionCasesPassed < input.s2_1.authRejectionCasesTotal) {
    r1.push("authN rejection matrix incomplete");
  }
  if (input.s2_1.trials < S2_THRESHOLDS.s2_1.minTrials) {
    r1.push(`trials=${input.s2_1.trials} < ${S2_THRESHOLDS.s2_1.minTrials}`);
  }
  if (input.s2_1.supervisedReadyP95Ms > S2_THRESHOLDS.s2_1.maxReadyP95Ms) {
    r1.push(`supervisedReadyP95Ms=${input.s2_1.supervisedReadyP95Ms.toFixed(1)} > ${S2_THRESHOLDS.s2_1.maxReadyP95Ms}`);
  }
  if (input.s2_1.supervisedReadyMaxMs > S2_THRESHOLDS.s2_1.maxReadyMaxMs) {
    r1.push(`supervisedReadyMaxMs=${input.s2_1.supervisedReadyMaxMs.toFixed(1)} > ${S2_THRESHOLDS.s2_1.maxReadyMaxMs}`);
  }
  if (input.s2_1.orchestrationDeltaP95Ms > S2_THRESHOLDS.s2_1.maxOrchestrationDeltaP95Ms) {
    r1.push(
      `orchestrationDeltaP95Ms=${input.s2_1.orchestrationDeltaP95Ms.toFixed(1)} > ${S2_THRESHOLDS.s2_1.maxOrchestrationDeltaP95Ms}`,
    );
  }

  // S2-2
  const r2: string[] = [];
  if (!input.s2_2.cgroupV2ReadbackVerified) r2.push("cgroup v2 readback not verified");
  if (!input.s2_2.userControlDirUnchanged) r2.push("persistent systemd user.control directory mutated");
  if (!input.s2_2.guestRlimitNprocBlocked || input.s2_2.guestPidsPeak > S2_THRESHOLDS.s2_2.maxPidsPeak) {
    r2.push(`guest RLIMIT_NPROC fork-bomb check failed (peak=${input.s2_2.guestPidsPeak})`);
  }
  if (!input.s2_2.hostCgroupPidsMaxBlocked || input.s2_2.hostPidsMaxEventsDelta < 1) {
    r2.push(`host cgroup pids.max check failed (eventsDelta=${input.s2_2.hostPidsMaxEventsDelta})`);
  }
  if (input.s2_2.oomResultObserved !== "oom-kill") {
    r2.push(`expected Result=oom-kill, got ${input.s2_2.oomResultObserved}`);
  }
  if (input.s2_2.sliceOomKillDelta < 1) {
    r2.push(`slice hierarchical oom_kill delta=${input.s2_2.sliceOomKillDelta} < 1`);
  }
  if (input.s2_2.swapCurrentBytes !== 0) {
    r2.push(`swapCurrentBytes=${input.s2_2.swapCurrentBytes} != 0`);
  }
  if (input.s2_2.watchdogTimedOut) r2.push("OOM probe hit watchdog timeout");
  if (input.s2_2.lingeringScopesAfterExit !== 0) {
    r2.push(`lingeringScopesAfterExit=${input.s2_2.lingeringScopesAfterExit} != 0`);
  }

  // S2-3
  const r3: string[] = [];
  if (input.s2_3.parentDeathReapP95Ms > S2_THRESHOLDS.s2_3.maxParentDeathReapP95Ms) {
    r3.push(`parentDeathReapP95Ms=${input.s2_3.parentDeathReapP95Ms.toFixed(1)} > ${S2_THRESHOLDS.s2_3.maxParentDeathReapP95Ms}`);
  }
  if (input.s2_3.parentDeathReapMaxMs > S2_THRESHOLDS.s2_3.maxParentDeathReapMaxMs) {
    r3.push(`parentDeathReapMaxMs=${input.s2_3.parentDeathReapMaxMs.toFixed(1)} > ${S2_THRESHOLDS.s2_3.maxParentDeathReapMaxMs}`);
  }
  if (
    input.s2_3.orphanedPidsAfterParentKill !== 0 ||
    input.s2_3.orphanedContainersAfterParentKill !== 0 ||
    input.s2_3.orphanedScopesAfterParentKill !== 0
  ) {
    r3.push("orphans survived parent kill");
  }
  if (input.s2_3.crashReconcileElapsedMs > S2_THRESHOLDS.s2_3.maxCrashReconcileMs) {
    r3.push(`crashReconcileElapsedMs=${input.s2_3.crashReconcileElapsedMs.toFixed(1)} > ${S2_THRESHOLDS.s2_3.maxCrashReconcileMs}`);
  }
  if (input.s2_3.orphansAfterCrashReconcile !== 0) {
    r3.push(`orphansAfterCrashReconcile=${input.s2_3.orphansAfterCrashReconcile} != 0`);
  }
  if (!input.s2_3.phantomLaunchingCleaned) r3.push("phantom launching state record not cleaned");
  if (!input.s2_3.livePeerPreserved) r3.push("live peer positive control was prematurely reaped");
  if (input.s2_3.postReconcileReapMs > S2_THRESHOLDS.s2_3.maxPostReconcileReapMs) {
    r3.push(`postReconcileReapMs=${input.s2_3.postReconcileReapMs.toFixed(1)} > ${S2_THRESHOLDS.s2_3.maxPostReconcileReapMs}`);
  }
  if (!input.s2_3.reapTargetsScopeAndContainer) {
    r3.push("reap must target scope unit + container ID");
  }

  // S2-4
  const r4: string[] = [];
  const normFsMagic = input.s2_4.fsMagicHex.toLowerCase();
  if (
    input.s2_4.fsName === "tmpfs" ||
    input.s2_4.fsName === "ramfs" ||
    normFsMagic === "0x1021994" ||
    normFsMagic === "0x01021994" ||
    normFsMagic === "0x858458f6"
  ) {
    r4.push(`RAM-backed filesystem rejected for S2-4 (${input.s2_4.fsName} / ${input.s2_4.fsMagicHex})`);
  }
  if (!input.s2_4.nativeBind.hostPersistedMarker || !input.s2_4.nativeBind.inSandboxMountObserved) {
    r4.push("nativeBind baseline failed hostPersistedMarker or mount check");
  }
  if (!input.s2_4.statfsGuardRejectsTmpfs) r4.push("bigint statfs guard did not reject tmpfs");
  if (!input.s2_4.siblingWorkspaceEnoent) r4.push("sibling tenant workspace did not return ENOENT");
  if (!input.s2_4.bindIndirectionRejectedBeforeLaunch) {
    r4.push("#9767 bind-source indirection not rejected pre-launch");
  }
  if (input.s2_4.fileCount < S2_THRESHOLDS.s2_4.minFiles) {
    r4.push(`fileCount=${input.s2_4.fileCount} < ${S2_THRESHOLDS.s2_4.minFiles}`);
  }
  if (input.s2_4.iterations < S2_THRESHOLDS.s2_4.minIterations) {
    r4.push(`iterations=${input.s2_4.iterations} < ${S2_THRESHOLDS.s2_4.minIterations}`);
  }
  for (const [label, arm] of [
    ["directfs=true/overlay=none", input.s2_4.directfsTrueOverlayNone],
    ["directfs=true/overlay=root:self", input.s2_4.directfsTrueOverlayRootSelf],
  ] as const) {
    if (arm.ratioVsNativeP95 > S2_THRESHOLDS.s2_4.maxDirectfsRatio) {
      r4.push(`${label}: ratio=${arm.ratioVsNativeP95.toFixed(2)}x > ${S2_THRESHOLDS.s2_4.maxDirectfsRatio}x`);
    }
    if (arm.p95Ms > S2_THRESHOLDS.s2_4.maxDirectfsP95Ms) {
      r4.push(`${label}: p95Ms=${arm.p95Ms.toFixed(1)} > ${S2_THRESHOLDS.s2_4.maxDirectfsP95Ms}`);
    }
    if (!arm.hostPersistedMarker) r4.push(`${label}: workspace marker did not persist to host`);
    if (!arm.inSandboxMountObserved) r4.push(`${label}: /workspace missing from /proc/mounts`);
  }
  if (!input.s2_4.directfsFalseOverlayNone.hostPersistedMarker) {
    r4.push("directfs=false/overlay=none: workspace marker did not persist to host");
  }
  if (input.s2_4.directfsTrueOverlayAllMemory.hostPersistedMarker) {
    r4.push("overlay2=all:memory unexpectedly persisted writes to host");
  }

  // S2-5
  const r5: string[] = [];
  if (!input.s2_5.dockerTupleCheckPassed || input.s2_5.dockerTupleCount !== 3) {
    r5.push("docker-run-tuple.py check did not pass with 3 tuples");
  }
  if (input.s2_5.capAddCountAcrossTuples !== 0) {
    r5.push(`unexpected --cap-add count=${input.s2_5.capAddCountAcrossTuples}`);
  }
  if (!input.s2_5.bootstrapControlsDelivered) {
    r5.push("ADR-122 bootstrap security controls missing");
  }

  // S2-6
  const r6: string[] = [];
  if (input.s2_6.prodRuntimeFilesEdited !== 0) {
    r6.push(`prodRuntimeFilesEdited=${input.s2_6.prodRuntimeFilesEdited} != 0`);
  }
  if (!input.s2_6.boundaryGuardPassed) r6.push("Guard 1 boundary-guard.test.ts failed");
  if (input.s2_6.offlineSuiteDurationMs >= S2_THRESHOLDS.s2_6.maxOfflineSuiteMs) {
    r6.push(`offlineSuiteDurationMs=${input.s2_6.offlineSuiteDurationMs} >= ${S2_THRESHOLDS.s2_6.maxOfflineSuiteMs}`);
  }
  if (!input.s2_6.adr355RemainsProposed) r6.push("ADR-355 must remain status: proposed in Stage 0");

  return [
    { gate: "S2-1", passed: r1.length === 0, reasons: r1 },
    { gate: "S2-2", passed: r2.length === 0, reasons: r2 },
    { gate: "S2-3", passed: r3.length === 0, reasons: r3 },
    { gate: "S2-4", passed: r4.length === 0, reasons: r4 },
    { gate: "S2-5", passed: r5.length === 0, reasons: r5 },
    { gate: "S2-6", passed: r6.length === 0, reasons: r6 },
  ];
}

export function evaluatePhaseBResults(rawInput: S2PhaseBMeasurements): {
  readonly gates: readonly S2GateResult[];
  readonly selectedBridge: "socat" | "uds-native" | "none";
  readonly persistentBridgeMandatory: boolean;
} {
  const input = S2_PHASE_B_INPUT_SCHEMA.parse(rawInput);

  // S2-7
  const r7: string[] = [];
  if (!input.s2_7.systemBusScopesVerified) r7.push("system-bus ADR-161 scopes not verified");
  if (input.s2_7.bindsToKillAllSurvivingPids !== 0) {
    r7.push(`BindsTo kill-all left ${input.s2_7.bindsToKillAllSurvivingPids} surviving PIDs`);
  }
  if (input.s2_7.postRestartStaleRunscDirs !== 0) {
    r7.push(`post-restart reconcile left ${input.s2_7.postRestartStaleRunscDirs} stale runsc state dirs`);
  }
  if (!input.s2_7.ubuntuUsernsRestrictVerified) {
    r7.push("Ubuntu 26.04 apparmor_restrict_unprivileged_userns=1 + runsc not verified");
  }
  if (
    input.s2_7.s1a2GitCloneRatio > S2_THRESHOLDS.s2_7.maxS1a2Ratio ||
    input.s2_7.s1a2GitCloneP95Ms > S2_THRESHOLDS.s2_7.maxS1a2P95Ms
  ) {
    r7.push(
      `S1a-2 cpx32 breach (ratio=${input.s2_7.s1a2GitCloneRatio.toFixed(2)}x, p95=${input.s2_7.s1a2GitCloneP95Ms.toFixed(1)} ms)`,
    );
  }
  if (
    input.s2_7.s1a6DirectStreamP50Ms > S2_THRESHOLDS.s2_7.maxS1a6P50Ms ||
    input.s2_7.s1a6DirectStreamP95Ms > S2_THRESHOLDS.s2_7.maxS1a6P95Ms ||
    input.s2_7.s1a6DirectStreamDeltaMs > S2_THRESHOLDS.s2_7.maxS1a6DeltaMs
  ) {
    r7.push("S1a-6 cpx32 direct stream tail breach");
  }
  if (
    input.s2_7.s1a8ConcurrentCompleted < S2_THRESHOLDS.s2_7.minS1a8Concurrent ||
    input.s2_7.s1a8ConcurrentCompleted !== input.s2_7.s1a8ConcurrentTotal ||
    input.s2_7.s1a8CrashesOrOomsOrLeaks !== 0 ||
    input.s2_7.s1a8SlowdownRatio > S2_THRESHOLDS.s2_7.maxS1a8Slowdown
  ) {
    r7.push("S1a-8 cpx32 N=4 concurrent breach");
  }

  // S2-8 (mandatory CTO T5)
  const socatCheck = bridgeArmPassesS2_8(input.s2_8.socat);
  const udsNativeCheck = bridgeArmPassesS2_8(input.s2_8.udsNative);

  let selectedBridge: "socat" | "uds-native" | "none" = "none";
  let persistentBridgeMandatory = false;
  const r8: string[] = [];

  if (socatCheck.passed && udsNativeCheck.passed) {
    selectedBridge =
      input.s2_8.udsNative.brokeredP95Ms <= input.s2_8.socat.brokeredP95Ms ? "uds-native" : "socat";
    persistentBridgeMandatory = false;
  } else if (udsNativeCheck.passed) {
    selectedBridge = "uds-native";
    persistentBridgeMandatory = true;
  } else if (socatCheck.passed) {
    selectedBridge = "socat";
    persistentBridgeMandatory = false;
  } else {
    r8.push(...socatCheck.reasons, ...udsNativeCheck.reasons);
  }

  return {
    gates: [
      { gate: "S2-7", passed: r7.length === 0, reasons: r7 },
      { gate: "S2-8", passed: r8.length === 0, reasons: r8 },
    ],
    selectedBridge,
    persistentBridgeMandatory,
  };
}

export function evaluateS2Results(opts: {
  readonly runId: string;
  readonly recordedAtUtc?: string;
  readonly phaseA: S2PhaseAMeasurements;
  readonly phaseB: S2PhaseBMeasurements | null;
  readonly expectedFloorOverride?: number;
}): S2ConformanceReport {
  const phaseAGates = evaluatePhaseAResults(opts.phaseA);
  const recordedAtUtc = opts.recordedAtUtc ?? new Date().toISOString();

  if (opts.phaseB === null) {
    const expectedFloor = opts.expectedFloorOverride ?? S2_PHASE_A_EXPECTED_CHECK_FLOOR;
    const passedGates = phaseAGates.filter((g) => g.passed).length;
    const phaseAPassed =
      phaseAGates.length >= expectedFloor && passedGates === phaseAGates.length;
    const verdict: S2Verdict = phaseAPassed
      ? "PHASE-A PASS (PENDING PHASE-B CPX32 CONFORMANCE)"
      : "FAIL";
    return S2_CONFORMANCE_REPORT_SCHEMA.parse({
      schemaVersion: S2_SCHEMA_VERSION,
      runId: opts.runId,
      recordedAtUtc,
      phase: "phase-a",
      verdict,
      expectedFloor,
      evaluatedGates: phaseAGates.length,
      passedGates,
      gates: [...phaseAGates],
      selectedBridge: null,
      persistentBridgeMandatory: false,
      phaseA: opts.phaseA,
      phaseB: null,
    });
  }

  const phaseBEval = evaluatePhaseBResults(opts.phaseB);
  const allGates = [...phaseAGates, ...phaseBEval.gates];
  const expectedFloor = opts.expectedFloorOverride ?? S2_FULL_EXPECTED_CHECK_FLOOR;
  const passedGates = allGates.filter((g) => g.passed).length;
  const allPassed = allGates.length >= expectedFloor && passedGates === allGates.length;
  const verdict: S2Verdict = allPassed ? "PASS" : "FAIL";

  return S2_CONFORMANCE_REPORT_SCHEMA.parse({
    schemaVersion: S2_SCHEMA_VERSION,
    runId: opts.runId,
    recordedAtUtc,
    phase: "phase-a+b",
    verdict,
    expectedFloor,
    evaluatedGates: allGates.length,
    passedGates,
    gates: allGates,
    selectedBridge: phaseBEval.selectedBridge,
    persistentBridgeMandatory: phaseBEval.persistentBridgeMandatory,
    phaseA: opts.phaseA,
    phaseB: opts.phaseB,
  });
}

// Fail-closed CLO C2 PII / host-path / secret / log-injection patterns.
const FORBIDDEN_VALUE_PATTERNS: readonly { readonly label: string; readonly re: RegExp }[] = [
  { label: "linux_home_path", re: /\/home\/[^/\s]+/i },
  { label: "macos_users_path", re: /\/Users\/[^/\s]+/i },
  { label: "email_address", re: /\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/i },
  { label: "ipv4_address", re: /\b(?:\d{1,3}\.){3}\d{1,3}\b/ },
  { label: "jwt_token", re: /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/ },
  { label: "pem_block", re: /-----BEGIN [A-Z ]+-----/ },
  { label: "anthropic_key", re: /\bsk-ant-[A-Za-z0-9_-]+/i },
  { label: "generic_sk_key", re: /\bsk-[A-Za-z0-9_-]{8,}/i },
  { label: "github_token", re: /\b(?:ghp|ghs|gho|ghu|ghr|github_pat)_[A-Za-z0-9._~+/=-]+/ },
  { label: "doppler_token", re: /\bdp\.(?:st|pt|sa)\.[A-Za-z0-9._-]+/ },
  { label: "aws_access_key", re: /\bAKIA[0-9A-Z]{16}\b/ },
  { label: "bearer_header", re: /\bBearer\s+\S+/i },
];

const FORBIDDEN_KEY_RE = /(?:email|password|secret|token|stderr|stdout|hostname|username)/i;

function hasControlOrLineSep(value: string): boolean {
  for (let i = 0; i < value.length; i += 1) {
    const c = value.charCodeAt(i);
    if (c <= 0x1f || c === 0x7f || c === 0x2028 || c === 0x2029) return true;
  }
  return false;
}

export function assertNoPiiOrSecretsRecursive(value: unknown, pathTrail: string): void {
  if (typeof value === "string") {
    if (hasControlOrLineSep(value)) {
      throw new Error(
        `CLO C2 redaction guard blocked forbidden value (control_or_line_sep) at ${pathTrail}`,
      );
    }
    for (const pat of FORBIDDEN_VALUE_PATTERNS) {
      if (pat.re.test(value)) {
        throw new Error(
          `CLO C2 redaction guard blocked forbidden value (${pat.label}) at ${pathTrail}`,
        );
      }
    }
    return;
  }
  if (Array.isArray(value)) {
    value.forEach((item, idx) => assertNoPiiOrSecretsRecursive(item, `${pathTrail}[${idx}]`));
    return;
  }
  if (value !== null && typeof value === "object") {
    for (const [k, v] of Object.entries(value)) {
      if (FORBIDDEN_KEY_RE.test(k)) {
        throw new Error(`CLO C2 redaction guard blocked forbidden key "${k}" at ${pathTrail}`);
      }
      assertNoPiiOrSecretsRecursive(v, `${pathTrail}.${k}`);
    }
  }
}

function isNonJsonValue(value: unknown): boolean {
  return value === undefined || typeof value === "function" || typeof value === "symbol";
}

/**
 * Direct recursive canonical JSON stringifier with strict lexicographical key sorting
 * (independent of ECMAScript array-index numeric property ordering).
 * Omits non-JSON object properties (`undefined`/function/symbol) and maps non-JSON array
 * elements to `null`, matching RFC 8259 / `JSON.stringify` semantics.
 */
export function stringifyCanonicalJson(value: unknown): string {
  if (value === null || typeof value !== "object") {
    const serialized = JSON.stringify(value);
    if (serialized === undefined) {
      throw new TypeError(`stringifyCanonicalJson: non-JSON root value (${typeof value})`);
    }
    return serialized;
  }
  if (Array.isArray(value)) {
    return `[${Array.from(value, (item) => (isNonJsonValue(item) ? "null" : stringifyCanonicalJson(item))).join(",")}]`;
  }
  const entries = Object.entries(value)
    .filter(([, v]) => !isNonJsonValue(v))
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  return `{${entries.map(([k, v]) => `${JSON.stringify(k)}:${stringifyCanonicalJson(v)}`).join(",")}}`;
}

/**
 * Guard 3 / CLO C2 fail-closed serializer:
 * Validates against `S2_CONFORMANCE_REPORT_SCHEMA` (`z.strictObject` + cross-field T3 checks),
 * recursively scans every key AND string value for PII/OS-paths/secrets/control-chars,
 * normalizes `gates` order, and returns canonical sorted-key JSON alongside its SHA-256 digest.
 */
export function serializeS2ConformanceReport(report: unknown): {
  readonly canonicalJson: string;
  readonly sha256: string;
} {
  const parsed = S2_CONFORMANCE_REPORT_SCHEMA.parse(report);
  const normalized: S2ConformanceReport = {
    ...parsed,
    gates: [...parsed.gates].sort((a, b) => (a.gate < b.gate ? -1 : a.gate > b.gate ? 1 : 0)),
  };
  assertNoPiiOrSecretsRecursive(normalized, "$");
  const canonicalJson = stringifyCanonicalJson(normalized);
  const sha256 = createHash("sha256").update(canonicalJson, "utf8").digest("hex");
  return { canonicalJson, sha256 };
}

export interface ParsedS2CliArgs {
  readonly runscPath: string;
  readonly benchDir: string;
  readonly runId: string;
  readonly outPath?: string;
  readonly bus: "user" | "system";
  readonly bindsToService?: string;
  readonly claudeBin?: string;
}

const ALLOWED_CLI_FLAGS = new Set<string>([
  "runsc",
  "bench-dir",
  "run-id",
  "out",
  "bus",
  "binds-to-service",
  "claude-bin",
]);

const RUN_ID_RE = /^[a-zA-Z0-9._-]{3,80}$/;

export function parseS2CliArgs(argv: readonly string[]): ParsedS2CliArgs {
  const map = new Map<string, string>();
  for (let i = 0; i < argv.length; i += 1) {
    const tok = argv[i];
    if (!tok.startsWith("--")) {
      throw new Error(`Unexpected positional CLI argument: ${tok}`);
    }
    const eq = tok.indexOf("=");
    let key: string;
    let val: string;
    if (eq > 2) {
      key = tok.slice(2, eq);
      if (!ALLOWED_CLI_FLAGS.has(key)) {
        throw new Error(`Unknown CLI flag: --${key}`);
      }
      val = tok.slice(eq + 1);
      if (val.length === 0) {
        throw new Error(`CLI flag --${key} requires a non-empty value`);
      }
    } else {
      key = tok.slice(2);
      if (!ALLOWED_CLI_FLAGS.has(key)) {
        throw new Error(`Unknown CLI flag: --${key}`);
      }
      if (i + 1 >= argv.length || argv[i + 1].startsWith("--") || argv[i + 1].length === 0) {
        throw new Error(`CLI flag --${key} requires a value`);
      }
      val = argv[i + 1];
      i += 1;
    }
    map.set(key, val);
  }
  const runscPath = map.get("runsc") ?? "";
  const benchDir = map.get("bench-dir") ?? "";
  const runId = map.get("run-id") ?? `s2-run-${Date.now()}`;
  if (!RUN_ID_RE.test(runId)) {
    throw new Error(`Invalid --run-id value "${runId}" (must match ${RUN_ID_RE.source})`);
  }
  const outPath = map.get("out");
  const rawBus = map.get("bus") ?? "user";
  if (rawBus !== "user" && rawBus !== "system") {
    throw new Error(`Invalid --bus value "${rawBus}" (expected user|system)`);
  }
  return {
    runscPath,
    benchDir,
    runId,
    outPath,
    bus: rawBus,
    bindsToService: map.get("binds-to-service"),
    claudeBin: map.get("claude-bin"),
  };
}
