/**
 * Stage-0 Bundled S2 Phase B + S0 cpx32 Conformance Evaluator (#9844, #9859, ADR-355).
 *
 * Implements the locked pre-run numeric thresholds for:
 *   - S2-7 (cpx32 system-bus ADR-161 scopes, BindsTo=, S0-OC 1024M sizing, ext4 p50+p95, N=4)
 *   - S2-8 (mandatory CTO T5 S3-2 streaming-tail re-measure: socat vs UDS-native + CUT_SHORT RST)
 *   - S5 carried-forward host inet OUTPUT nftables probe
 *   - S6 carried-forward pre-LUKS cpx32 two-tenant isolation parity (inner bwrap disabled)
 *   - S0-1..S0-6 Arm A vs. Arm B symmetric comparison & deterministic 12-month TCO decision rule
 *     (reporting both 8 GiB cpx32 and projected 32 GiB Stage-2 session densities).
 *
 * Strictly quarantined under `apps/web-platform/test/s0-cpx32-conformance-spike/`.
 * Zero production or cross-spike imports.
 */
import { z } from "zod/v4";

export const S2_7_THRESHOLDS = {
  memoryMaxBytes: 1024 * 1024 * 1024, // 1024 MiB
  tasksMax: 256,
  gitCloneRatioP95Max: 6.0,
  gitCloneAbsP95MsMax: 2000,
  concurrentCountRequired: 4,
  concurrentDegradationMax: 2.5,
  s0OcPeakRssMiB: 460.2,
  s0OcSteadyRssMiB: 309.4,
  s0OcMinHeadroomMiB: 500,
} as const;

export const S2_8_THRESHOLDS = {
  minDeltas: 250,
  p50MsMax: 5.0,
  dropsMax: 0,
  incrementalP95MsMax: 15.0,
  brokeredP95MsMax: 50.0,
} as const;

export const S0_THRESHOLDS = {
  launchP95MsMax: 1500,
  launchMaxMsMax: 3000,
  armAOrchestrationDeltaMsMax: 250,
  gitCloneRatioP95Max: 6.0,
  gitCloneAbsP95MsMax: 2000,
  armAIdleControlPlaneRssMiBMax: 128,
  armBIdleControlPlaneRssMiBMax: 2048,
  bringupSecondsMax: 300,
  opsHourlyRateEur: 120,
  armBTcoDiscountRequired: 0.85, // Arm B must be >= 15% cheaper over 12 months
  host8gUsableBudgetMiB: 6656, // 8192 MiB - 1536 MiB OS/app reserve
  host32gUsableBudgetMiB: 29696, // 32768 MiB - 3072 MiB OS/app reserve
  minSessionsOn8gForArmB: 4,
} as const;

export const StreamingMetricsSchema = z.strictObject({
  transport: z.enum(["socat", "uds-native"]),
  deltasMeasured: z.number().int().min(0),
  drops: z.number().int().min(0),
  p50Ms: z.number().finite().min(0),
  brokeredP95Ms: z.number().finite().min(0),
  incrementalP95Ms: z.number().finite(),
  cutShortRstPropagated: z.boolean(),
  sampleMemoryDisabled: z.boolean(),
});

export const S2PhaseBMetricsSchema = z.strictObject({
  systemBusScopeVerified: z.boolean(),
  memoryHighIsMax: z.boolean(),
  memoryMaxBytes: z.number().int().positive(),
  memorySwapMaxZero: z.boolean(),
  tasksMax: z.number().int().positive(),
  dualForkBombContained: z.boolean(),
  oom256mCleanKill: z.boolean(),
  bindsToKillAllZeroSurvivingPids: z.boolean(),
  s0OcEnvelopeMode: z.enum(["synthetic_s0_oc_rss_envelope", "pinned_opencode_binary"]),
  s0OcPeakRssMiB: z.number().finite().positive(),
  s0OcSteadyRssMiB: z.number().finite().positive(),
  s0OcOomEvents: z.number().int().min(0),
  s0OcSwapBytes: z.number().int().min(0),
  nativeGitCloneP50Ms: z.number().finite().positive(),
  nativeGitCloneP95Ms: z.number().finite().positive(),
  runscGitCloneP50Ms: z.number().finite().positive(),
  runscGitCloneP95Ms: z.number().finite().positive(),
  hostPersistenceVerified: z.boolean(),
  concurrentCompleted: z.number().int().min(0),
  concurrentOoms: z.number().int().min(0),
  concurrentLeaks: z.number().int().min(0),
  concurrentDegradationRatio: z.number().finite().positive(),
  streamingSocat: StreamingMetricsSchema,
  streamingUdsNative: StreamingMetricsSchema,
});

export const S5NftablesMetricsSchema = z.strictObject({
  tableCreatedAndFlushed: z.boolean(),
  blockedImds: z.boolean(),
  blockedRfc1918: z.boolean(),
  blockedIpv6LinkLocal: z.boolean(),
  hostAllowlistedOutputOk: z.boolean(),
});

export const S6ParityMetricsSchema = z.strictObject({
  stage0PreLuksCpx32Parity: z.literal(true),
  innerBwrapDisabled: z.boolean(),
  canaryLeaks: z.number().int().min(0),
  positiveControlFound: z.boolean(),
  deviceNodesBlocked: z.boolean(),
  gitTraversalBlocked: z.boolean(),
  lingeringResources: z.number().int().min(0),
});

const S0ArmMetricsBaseShape = {
  bringupSeconds: z.number().finite().min(0),
  coldStartP95Ms: z.number().finite().positive(),
  coldStartMaxMs: z.number().finite().positive(),
  orchestrationDeltaMs: z.number().finite().min(0).optional(),
  warmPoolP95Ms: z.number().finite().positive().optional(),
  warmPoolMaxMs: z.number().finite().positive().optional(),
  gitCloneP50Ms: z.number().finite().positive(),
  gitCloneP95Ms: z.number().finite().positive(),
  gitClonePersistenceVerified: z.boolean(),
  streaming: StreamingMetricsSchema,
  idleControlPlaneRssMiB: z.number().finite().min(0),
  steadySessionRssMiB: z.number().finite().positive(),
  concurrentCompleted: z.number().int().min(0),
  concurrentOoms: z.number().int().min(0),
  concurrentLeaks: z.number().int().min(0),
  concurrentDegradationRatio: z.number().finite().positive(),
  zeroSshCompatible: z.boolean(),
  luksCompatible: z.boolean(),
  monthlyComputeEur: z.number().finite().positive(),
  estimatedOpsHoursPerMonth: z.number().finite().min(0),
};

export const S0ArmAMetricsSchema = z.strictObject({
  arm: z.literal("arm_a_bespoke_runsc"),
  ...S0ArmMetricsBaseShape,
});

export const S0ArmBMetricsSchema = z.strictObject({
  arm: z.literal("arm_b_k3s_agent_sandbox_gvisor"),
  ...S0ArmMetricsBaseShape,
});

export const BundledConformanceReportSchema = z.strictObject({
  schemaVersion: z.literal("s0.cpx32.bundled.v1"),
  runId: z.string().regex(/^[0-9]{1,20}$/),
  repoCommitSha: z.string().regex(/^[0-9a-f]{40}$/),
  preK3sOrderingVerified: z.boolean(),
  s2PhaseB: S2PhaseBMetricsSchema,
  s5Nftables: S5NftablesMetricsSchema,
  s6Parity: S6ParityMetricsSchema,
  s0ArmA: S0ArmAMetricsSchema,
  s0ArmB: S0ArmBMetricsSchema,
});

export type BundledConformanceReport = z.infer<typeof BundledConformanceReportSchema>;
export type S0ArmMetrics =
  | z.infer<typeof S0ArmAMetricsSchema>
  | z.infer<typeof S0ArmBMetricsSchema>;

export interface GateResult {
  readonly id: string;
  readonly passed: boolean;
  readonly reasons: readonly string[];
}

export interface ArmEvaluation {
  readonly arm: S0ArmMetrics["arm"];
  readonly gates: readonly GateResult[];
  readonly allPassed: boolean;
  readonly maxSessions8g: number;
  readonly maxSessions32g: number;
  readonly tco12mEur: number;
}

export interface BundledEvaluationResult {
  readonly overallPassed: boolean;
  readonly s2_7: GateResult;
  readonly s2_8: GateResult;
  readonly s5: GateResult;
  readonly s6: GateResult;
  readonly armA: ArmEvaluation;
  readonly armB: ArmEvaluation;
  readonly selectedArm: "arm_a_bespoke_runsc" | "arm_b_k3s_agent_sandbox_gvisor" | "none";
  readonly selectionReason: string;
}

function evaluateStreaming(m: z.infer<typeof StreamingMetricsSchema>): string[] {
  const reasons: string[] = [];
  if (!m.sampleMemoryDisabled) reasons.push("sample_memory_must_be_disabled");
  if (m.deltasMeasured < S2_8_THRESHOLDS.minDeltas) reasons.push("deltas_below_250");
  if (m.drops > S2_8_THRESHOLDS.dropsMax) reasons.push(`drops=${m.drops}>0`);
  if (m.p50Ms > S2_8_THRESHOLDS.p50MsMax) reasons.push(`p50Ms=${m.p50Ms}>5`);
  if (m.incrementalP95Ms > S2_8_THRESHOLDS.incrementalP95MsMax) {
    reasons.push(`incrementalP95Ms=${m.incrementalP95Ms}>15`);
  }
  if (m.brokeredP95Ms > S2_8_THRESHOLDS.brokeredP95MsMax) {
    reasons.push(`brokeredP95Ms=${m.brokeredP95Ms}>50`);
  }
  if (!m.cutShortRstPropagated) reasons.push("cut_short_rst_not_propagated");
  return reasons;
}

function computeDensity(
  hostBudgetMiB: number,
  idleControlPlaneRssMiB: number,
  steadySessionRssMiB: number,
): number {
  const avail = hostBudgetMiB - idleControlPlaneRssMiB;
  if (avail <= 0) return 0;
  return Math.floor(avail / steadySessionRssMiB);
}

function computeTco12mEur(arm: S0ArmMetrics): number {
  return Number(
    (
      12 * arm.monthlyComputeEur +
      12 * arm.estimatedOpsHoursPerMonth * S0_THRESHOLDS.opsHourlyRateEur
    ).toFixed(2),
  );
}

function evaluateS0Arm(
  arm: S0ArmMetrics,
  nativeGitCloneP95Ms: number,
  s5Passed: boolean,
  s6Passed: boolean,
): ArmEvaluation {
  const isArmA = arm.arm === "arm_a_bespoke_runsc";

  // S0-1 Launch
  const r1: string[] = [];
  if (isArmA) {
    if (arm.coldStartP95Ms > S0_THRESHOLDS.launchP95MsMax) r1.push("cold_p95_exceeds_1500ms");
    if (arm.coldStartMaxMs > S0_THRESHOLDS.launchMaxMsMax) r1.push("cold_max_exceeds_3000ms");
    if (
      arm.orchestrationDeltaMs === undefined ||
      arm.orchestrationDeltaMs > S0_THRESHOLDS.armAOrchestrationDeltaMsMax
    ) {
      r1.push("orchestration_delta_exceeds_250ms");
    }
  } else {
    if (arm.warmPoolP95Ms === undefined || arm.warmPoolP95Ms > S0_THRESHOLDS.launchP95MsMax) {
      r1.push("warm_pool_p95_missing_or_exceeds_1500ms");
    }
    if (arm.warmPoolMaxMs === undefined || arm.warmPoolMaxMs > S0_THRESHOLDS.launchMaxMsMax) {
      r1.push("warm_pool_max_missing_or_exceeds_3000ms");
    }
  }

  // S0-2 Git clone ext4
  const r2: string[] = [];
  const ratioP95 = arm.gitCloneP95Ms / nativeGitCloneP95Ms;
  if (ratioP95 > S0_THRESHOLDS.gitCloneRatioP95Max) {
    r2.push(`git_clone_ratio_p95=${ratioP95.toFixed(2)}x>6.0x`);
  }
  if (arm.gitCloneP95Ms > S0_THRESHOLDS.gitCloneAbsP95MsMax) {
    r2.push(`git_clone_p95=${arm.gitCloneP95Ms}>2000ms`);
  }
  if (!arm.gitClonePersistenceVerified) r2.push("git_clone_persistence_unverified");

  // S0-3 Streaming
  const r3 = evaluateStreaming(arm.streaming);

  // S0-4 RAM & concurrency
  const r4: string[] = [];
  const idleCap = isArmA
    ? S0_THRESHOLDS.armAIdleControlPlaneRssMiBMax
    : S0_THRESHOLDS.armBIdleControlPlaneRssMiBMax;
  if (arm.idleControlPlaneRssMiB > idleCap) {
    r4.push(`idle_control_plane_rss=${arm.idleControlPlaneRssMiB}>${idleCap}MiB`);
  }
  if (arm.concurrentCompleted < S2_7_THRESHOLDS.concurrentCountRequired) {
    r4.push(`concurrent_completed=${arm.concurrentCompleted}<4`);
  }
  if (arm.concurrentOoms > 0) r4.push(`concurrent_ooms=${arm.concurrentOoms}>0`);
  if (arm.concurrentLeaks > 0) r4.push(`concurrent_leaks=${arm.concurrentLeaks}>0`);
  if (arm.concurrentDegradationRatio > S2_7_THRESHOLDS.concurrentDegradationMax) {
    r4.push(`concurrent_degradation=${arm.concurrentDegradationRatio}>2.5x`);
  }

  // S0-5 Ops surface
  const r5: string[] = [];
  if (arm.bringupSeconds > S0_THRESHOLDS.bringupSecondsMax) {
    r5.push(`bringup_seconds=${arm.bringupSeconds}>300s`);
  }
  if (!arm.zeroSshCompatible) r5.push("requires_ssh");
  if (!arm.luksCompatible) r5.push("luks_incompatible");
  if (!s5Passed) r5.push("s5_nftables_failed");
  if (!s6Passed) r5.push("s6_isolation_failed");

  const gates: GateResult[] = [
    { id: "S0-1", passed: r1.length === 0, reasons: r1 },
    { id: "S0-2", passed: r2.length === 0, reasons: r2 },
    { id: "S0-3", passed: r3.length === 0, reasons: r3 },
    { id: "S0-4", passed: r4.length === 0, reasons: r4 },
    { id: "S0-5", passed: r5.length === 0, reasons: r5 },
  ];

  return {
    arm: arm.arm,
    gates,
    allPassed: gates.every((g) => g.passed),
    maxSessions8g: computeDensity(
      S0_THRESHOLDS.host8gUsableBudgetMiB,
      arm.idleControlPlaneRssMiB,
      arm.steadySessionRssMiB,
    ),
    maxSessions32g: computeDensity(
      S0_THRESHOLDS.host32gUsableBudgetMiB,
      arm.idleControlPlaneRssMiB,
      arm.steadySessionRssMiB,
    ),
    tco12mEur: computeTco12mEur(arm),
  };
}

export function evaluateBundledConformanceReport(raw: unknown): BundledEvaluationResult {
  const report = BundledConformanceReportSchema.parse(raw);

  // S2-7
  const r27: string[] = [];
  const s2 = report.s2PhaseB;
  if (!report.preK3sOrderingVerified) r27.push("pre_k3s_ordering_not_verified");
  if (!s2.systemBusScopeVerified) r27.push("system_bus_scope_unverified");
  if (!s2.memoryHighIsMax) r27.push("memory_high_not_max");
  if (s2.memoryMaxBytes !== S2_7_THRESHOLDS.memoryMaxBytes) r27.push("memory_max_not_1024M");
  if (!s2.memorySwapMaxZero) r27.push("memory_swap_max_not_zero");
  if (s2.tasksMax !== S2_7_THRESHOLDS.tasksMax) r27.push("tasks_max_not_256");
  if (!s2.dualForkBombContained) r27.push("dual_fork_bomb_not_contained");
  if (!s2.oom256mCleanKill) r27.push("oom_256m_not_clean");
  if (!s2.bindsToKillAllZeroSurvivingPids) r27.push("binds_to_kill_all_failed");
  if (s2.s0OcOomEvents > 0 || s2.s0OcSwapBytes > 0) r27.push("s0_oc_sizing_oom_or_swap");
  if (s2.s0OcPeakRssMiB < S2_7_THRESHOLDS.s0OcPeakRssMiB) {
    r27.push(`s0_oc_peak_below_envelope=${s2.s0OcPeakRssMiB}<${S2_7_THRESHOLDS.s0OcPeakRssMiB}`);
  }
  if (s2.s0OcSteadyRssMiB < S2_7_THRESHOLDS.s0OcSteadyRssMiB) {
    r27.push(
      `s0_oc_steady_below_envelope=${s2.s0OcSteadyRssMiB}<${S2_7_THRESHOLDS.s0OcSteadyRssMiB}`,
    );
  }
  if (1024 - s2.s0OcPeakRssMiB < S2_7_THRESHOLDS.s0OcMinHeadroomMiB) {
    r27.push("s0_oc_headroom_below_500MiB");
  }
  const s2RatioP95 = s2.runscGitCloneP95Ms / s2.nativeGitCloneP95Ms;
  if (s2RatioP95 > S2_7_THRESHOLDS.gitCloneRatioP95Max) {
    r27.push(`s2_git_clone_ratio_p95=${s2RatioP95.toFixed(2)}x>6.0x`);
  }
  if (s2.runscGitCloneP95Ms > S2_7_THRESHOLDS.gitCloneAbsP95MsMax) {
    r27.push(`s2_git_clone_p95=${s2.runscGitCloneP95Ms}>2000ms`);
  }
  if (!s2.hostPersistenceVerified) r27.push("host_persistence_unverified");
  if (s2.concurrentCompleted < S2_7_THRESHOLDS.concurrentCountRequired) {
    r27.push("concurrent_below_4");
  }
  if (s2.concurrentOoms > 0 || s2.concurrentLeaks > 0) r27.push("concurrent_oom_or_leak");
  if (s2.concurrentDegradationRatio > S2_7_THRESHOLDS.concurrentDegradationMax) {
    r27.push("concurrent_degradation_exceeds_2.5x");
  }
  const s2_7: GateResult = { id: "S2-7", passed: r27.length === 0, reasons: r27 };

  // S2-8 (requires uds-native bridge to pass all CTO T5 thresholds; socat recorded for comparison)
  const r28 = evaluateStreaming(s2.streamingUdsNative);
  const s2_8: GateResult = { id: "S2-8", passed: r28.length === 0, reasons: r28 };

  // S5 carried-forward
  const r5: string[] = [];
  if (!report.s5Nftables.tableCreatedAndFlushed) r5.push("table_not_created_and_flushed");
  if (!report.s5Nftables.blockedImds) r5.push("imds_not_blocked");
  if (!report.s5Nftables.blockedRfc1918) r5.push("rfc1918_not_blocked");
  if (!report.s5Nftables.blockedIpv6LinkLocal) r5.push("ipv6_link_local_not_blocked");
  if (!report.s5Nftables.hostAllowlistedOutputOk) r5.push("host_allowlisted_output_broken");
  const s5: GateResult = { id: "S5-cpx32", passed: r5.length === 0, reasons: r5 };

  // S6 carried-forward
  const r6: string[] = [];
  if (!report.s6Parity.innerBwrapDisabled) r6.push("inner_bwrap_not_disabled");
  if (report.s6Parity.canaryLeaks > 0) r6.push(`canary_leaks=${report.s6Parity.canaryLeaks}`);
  if (!report.s6Parity.positiveControlFound) r6.push("positive_control_missing");
  if (!report.s6Parity.deviceNodesBlocked) r6.push("device_nodes_not_blocked");
  if (!report.s6Parity.gitTraversalBlocked) r6.push("git_traversal_not_blocked");
  if (report.s6Parity.lingeringResources > 0) r6.push("lingering_resources_nonzero");
  const s6: GateResult = { id: "S6-cpx32", passed: r6.length === 0, reasons: r6 };

  // S0 Arm A & Arm B
  const armA = evaluateS0Arm(report.s0ArmA, s2.nativeGitCloneP95Ms, s5.passed, s6.passed);
  const armB = evaluateS0Arm(report.s0ArmB, s2.nativeGitCloneP95Ms, s5.passed, s6.passed);

  // S0-6 Deterministic Selection Rule (ADR-355 CTO Ruling T2)
  let selectedArm: BundledEvaluationResult["selectedArm"] = "none";
  let selectionReason = "Neither Arm A nor Arm B passed S0-1..S0-5";

  if (armA.allPassed && !armB.allPassed) {
    selectedArm = "arm_a_bespoke_runsc";
    selectionReason = "Arm A passed S0-1..S0-5 while Arm B failed one or more gates";
  } else if (!armA.allPassed && armB.allPassed) {
    selectedArm = "arm_b_k3s_agent_sandbox_gvisor";
    selectionReason = "Arm B passed S0-1..S0-5 while Arm A failed one or more gates";
  } else if (armA.allPassed && armB.allPassed) {
    const tcoThreshold = armA.tco12mEur * S0_THRESHOLDS.armBTcoDiscountRequired;
    const armBWarmOk =
      report.s0ArmB.warmPoolP95Ms !== undefined &&
      report.s0ArmB.warmPoolP95Ms <= S0_THRESHOLDS.launchP95MsMax;
    if (
      armB.tco12mEur <= tcoThreshold &&
      armB.maxSessions8g >= S0_THRESHOLDS.minSessionsOn8gForArmB &&
      armBWarmOk
    ) {
      selectedArm = "arm_b_k3s_agent_sandbox_gvisor";
      selectionReason = `Arm B cleared >=15% lower 12m TCO (${armB.tco12mEur} <= ${tcoThreshold.toFixed(2)} EUR), >=4 sessions/8g (${armB.maxSessions8g}), and WarmPool p95 <= 1500 ms`;
    } else {
      selectedArm = "arm_a_bespoke_runsc";
      selectionReason = `Both arms passed; keeping Arm A for Stage 1 (Arm B TCO ${armB.tco12mEur} EUR vs threshold ${tcoThreshold.toFixed(2)} EUR, 8g density ${armB.maxSessions8g})`;
    }
  }

  return {
    overallPassed: s2_7.passed && s2_8.passed && s5.passed && s6.passed && selectedArm !== "none",
    s2_7,
    s2_8,
    s5,
    s6,
    armA,
    armB,
    selectedArm,
    selectionReason,
  };
}
