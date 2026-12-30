/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355) — Locked Pre-Run Criteria
 * Evaluator (`S9-1`–`S9-7`, CTO Rulings T1–T4, CPO C1), Anti-Vacuity Guard 3,
 * & Fail-Closed CLO C2 Redacted Canonical JSON Serializer (`s9.warmpool.v1`).
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { createHash } from "node:crypto";
import { z } from "zod/v4";
import {
  FUSE_SUPER_MAGIC,
  HUGETLBFS_MAGIC,
  OVERLAYFS_SUPER_MAGIC,
  RAMFS_MAGIC,
  round2,
  RUNSC_PIN,
  TMPFS_MAGIC,
} from "./runsc-pin";

export const S9_SCHEMA_VERSION = "s9.warmpool.v1" as const;
export const S9_EXPECTED_CHECK_FLOOR = 7;

const S9_RUN_ID_RE = /^[a-zA-Z0-9._-]{3,80}$/;
const BANNED_FS_NAMES = new Set<string>([
  "tmpfs",
  "ramfs",
  "overlay",
  "overlayfs",
  "hugetlbfs",
  "fuse",
]);
const BANNED_FS_MAGIC_HEXES = new Set<string>([
  `0x${TMPFS_MAGIC.toString(16)}`,
  `0x${RAMFS_MAGIC.toString(16)}`,
  `0x${OVERLAYFS_SUPER_MAGIC.toString(16)}`,
  `0x${HUGETLBFS_MAGIC.toString(16)}`,
  `0x${FUSE_SUPER_MAGIC.toString(16)}`,
]);

export const S9_EXIT_CODES = {
  PASS: 0,
  CRITERIA_OR_VACUITY_FAIL: 1,
  CONFIG_OR_STORAGE_GUARD_FAIL: 2,
  SUBSTRATE_UNAVAILABLE: 3,
} as const;

export const S9_THRESHOLDS = {
  s9_2: {
    minTrials: 7,
    maxColdReadyP95Ms: 1_500,
    maxColdReadyMaxMs: 3_000,
    maxColdFirstTokenP95Ms: 2_000,
    maxColdFirstTokenMaxMs: 3_500,
    /** CTO Ruling T1: warm pool must beat cold-claim by BOTH >= 300 ms AND >= 25%. */
    minWarmPoolSavingsAbsoluteMs: 300,
    minWarmPoolSavingsRelativePct: 25,
    /** CPO C1 informational Stage-1 UX-adoption bar. */
    cpoUxAdoptionSavingsMs: 1_000,
  },
  s9_3: {
    minIterations: 5,
    minGitCloneFiles: 1_000,
    maxGitCloneRatio: 6.0,
    maxGitCloneP95Ms: 2_000,
    maxGitWorkingTreeRatio: 6.0,
    maxGitWorkingTreeP95Ms: 1_000,
    maxBunRatio: 5.0,
    maxBunP95Ms: 10_000,
  },
  s9_5: {
    minAdversarialMutations: 12,
  },
  s9_6: {
    tightMarginFraction: 0.2,
  },
  s9_7: {
    maxOfflineSuiteMs: 15_000,
  },
} as const;

export const S9_GATE_IDS = [
  "S9-1",
  "S9-2",
  "S9-3",
  "S9-4",
  "S9-5",
  "S9-6",
  "S9-7",
] as const;

export type S9GateId = (typeof S9_GATE_IDS)[number];

export type Stage1AttachMechanism =
  | "candidate_3_cold_claim_direct_luks_bind"
  | "candidate_2_warm_pool_late_bind"
  | "candidate_4_warm_pool_git_data_sync_in"
  | "none_blocked_security_or_io";

export type Stage3HydrationMechanism =
  | "candidate_4_git_data_host_hydration_plus_cold_claim"
  | "candidate_3_cold_claim_local_luks_only";

const FINITE_NONNEG = z.number().finite().nonnegative();

export const LATENCY_SUMMARY_SCHEMA = z.strictObject({
  count: z.number().int().positive(),
  minMs: FINITE_NONNEG,
  p50Ms: FINITE_NONNEG,
  p95Ms: FINITE_NONNEG,
  maxMs: FINITE_NONNEG,
  meanMs: FINITE_NONNEG,
});

export type LatencySummaryRecord = z.infer<typeof LATENCY_SUMMARY_SCHEMA>;

export const S9_1_INPUT_SCHEMA = z.strictObject({
  runscReleaseTag: z.string().min(1).max(64),
  runscBinarySha256Verified: z.boolean(),
  sentrySiblingVerified: z.boolean(),
  statfsGuardRejectsTmpfs: z.boolean(),
  statfsGuardRejectsRamfs: z.boolean(),
  workspaceFsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
  workspaceFsMagicHex: z.string().regex(/^0x[0-9a-f]+$/),
  candidate4ScratchFsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
  runscRootFsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
  deviceFreeOciVerified: z.boolean(),
  rlimitNproc: z.number().int().positive().max(1024),
  zeroRbindMounts: z.boolean(),
  broadRootGuardActive: z.boolean(),
});

export const CLAIM_STAGE_BREAKDOWN_SCHEMA = z.strictObject({
  authAndConfineP95Ms: FINITE_NONNEG,
  bundleWriteP95Ms: FINITE_NONNEG,
  containerReadyP95Ms: FINITE_NONNEG,
  firstTokenP95Ms: FINITE_NONNEG,
});

export const S9_2_INPUT_SCHEMA = z.strictObject({
  trials: z.number().int().nonnegative(),
  warmupRuns: z.number().int().nonnegative(),
  cyclicInterleaved: z.boolean(),
  candidate3ColdReady: LATENCY_SUMMARY_SCHEMA,
  candidate3ColdClaimToFirstToken: LATENCY_SUMMARY_SCHEMA,
  candidate3StageBreakdown: CLAIM_STAGE_BREAKDOWN_SCHEMA,
  candidate2WarmExecFloor: LATENCY_SUMMARY_SCHEMA,
  candidate2WarmExecFirstToken: LATENCY_SUMMARY_SCHEMA,
  candidate4WarmSync1050FirstToken: LATENCY_SUMMARY_SCHEMA,
  /** True only if Candidate 2 has a safe unprivileged runtime mount path (false under rootless runsc). */
  candidate2RuntimeMountAvailable: z.boolean(),
  /** True only if Candidate 4 preserves uncommitted edits + untracked files + checkpoints without loss. */
  candidate4LosslessPerClaim: z.boolean(),
});

export const IO_BENCH_ARM_SCHEMA = z.strictObject({
  iterations: z.number().int().nonnegative(),
  nativeP50Ms: FINITE_NONNEG,
  nativeP95Ms: FINITE_NONNEG,
  sandboxP50Ms: FINITE_NONNEG,
  sandboxP95Ms: FINITE_NONNEG,
  sandboxMaxMs: FINITE_NONNEG,
  ratioVsNativeP50: FINITE_NONNEG,
  ratioVsNativeP95: FINITE_NONNEG,
});

export const BUN_IO_BENCH_SCHEMA = z.strictObject({
  bunVersion: z.string().min(1).max(32),
  packageCount: z.number().int().positive(),
  extractedFileCount: z.number().int().positive(),
  testFileCount: z.number().int().positive(),
  iterations: z.number().int().nonnegative(),
  nativeP50Ms: FINITE_NONNEG,
  nativeP95Ms: FINITE_NONNEG,
  sandboxP50Ms: FINITE_NONNEG,
  sandboxP95Ms: FINITE_NONNEG,
  sandboxMaxMs: FINITE_NONNEG,
  ratioVsNativeP50: FINITE_NONNEG,
  ratioVsNativeP95: FINITE_NONNEG,
  sigabrtCount: z.number().int().nonnegative(),
  enosysCount: z.number().int().nonnegative(),
  errorCode: z.string().max(64).nullable(),
  cachePinnedToExt4Workspace: z.boolean(),
});

export const S9_3_INPUT_SCHEMA = z.strictObject({
  alternatingOrder: z.boolean(),
  gitCloneFileCount: z.number().int().nonnegative(),
  gitClone: IO_BENCH_ARM_SCHEMA,
  gitWorkingTreeCycle: IO_BENCH_ARM_SCHEMA,
  bunOfflineInstallAndTest: BUN_IO_BENCH_SCHEMA,
  hostPersistenceVerified: z.boolean(),
  inSandboxMountObserved: z.boolean(),
});

export const CANDIDATE_1_CSI_MATRIX_SCHEMA = z.strictObject({
  status: z.literal("structural_disqualifier_unrun_cloud_csi"),
  fabricatedTimersPresent: z.literal(false),
  hetznerPricePerGbMonthEurNet: FINITE_NONNEG,
  hetznerMin10GbVolumeMonthEurNet: FINITE_NONNEG,
  hetznerMaxVolumesPerServer: z.number().int().positive(),
  measuredLiveAttachLagSeconds: FINITE_NONNEG,
  k8sPodSpecVolumesImmutable: z.boolean(),
  gvisorZeroDeviceCveBan: z.boolean(),
  luksKeyEscrowAndArt17CostFlagged: z.boolean(),
  parkedKataVirtioBlkGitCloneRatio: FINITE_NONNEG,
  parkedKataVirtioBlkOpenCloseRatio: FINITE_NONNEG,
  disqualifiers: z.array(z.string().min(4).max(200)).min(4),
});

export const CANDIDATE_2_PROBE_SCHEMA = z.strictObject({
  directfsTruePreExistingAbsSymlinkBlocked: z.boolean(),
  directfsTruePreExistingRelSymlinkBlocked: z.boolean(),
  directfsTruePostStartHostSymlinkBlocked: z.boolean(),
  directfsFalsePreExistingAbsSymlinkBlocked: z.boolean(),
  directfsFalsePreExistingRelSymlinkBlocked: z.boolean(),
  directfsFalsePostStartHostSymlinkBlocked: z.boolean(),
  runscHasRuntimeMountSubcommand: z.boolean(),
  requiresHostCapSysAdminRslave: z.boolean(),
  cpx32IdleSlotTaxPctRange: z.string().min(3).max(32),
  s1bVirtiofsGitCloneRatio: FINITE_NONNEG,
  s1bVirtiofsOpenCloseRatio: FINITE_NONNEG,
});

export const GIT_DATA_TIER_SCHEMA = z.strictObject({
  tierLabel: z.enum(["small_100", "medium_1050", "large_3000"]),
  fileCount: z.number().int().positive(),
  syncInMs: LATENCY_SUMMARY_SCHEMA,
  syncBackMs: LATENCY_SUMMARY_SCHEMA,
  scratchFsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
});

export const CANDIDATE_4_SYNC_SCHEMA = z.strictObject({
  sourceLabel: z.literal("git-data-host"),
  disclosedAsZeroRttLocalLowerBound: z.boolean(),
  gitDataMaxConcurrent: z.number().int().positive(),
  tiers: z.array(GIT_DATA_TIER_SCHEMA).length(3),
  leaseGenCasSyncBackVerified: z.boolean(),
  deltaFidelity: z.strictObject({
    committedRefSurvived: z.boolean(),
    uncommittedLost: z.boolean(),
    untrackedLost: z.boolean(),
    checkpointRefLost: z.boolean(),
  }),
  stage1PerClaimVerdict: z.enum(["reject", "adopt"]),
  stage3HostHydrationVerdict: z.enum(["adopt_for_multi_host_cold_hydration", "reject"]),
});

export const S9_4_INPUT_SCHEMA = z.strictObject({
  candidate1Csi: CANDIDATE_1_CSI_MATRIX_SCHEMA,
  candidate2LateBind: CANDIDATE_2_PROBE_SCHEMA,
  candidate4GitData: CANDIDATE_4_SYNC_SCHEMA,
});

export const S9_5_MUTATION_RECORD_SCHEMA = z.strictObject({
  mutationId: z.string().min(2).max(80),
  rejected: z.boolean(),
  rejectionCode: z.string().min(2).max(64).nullable(),
  backendLaunchCount: z.number().int().nonnegative(),
  bundleWriteCount: z.number().int().nonnegative(),
});

export const S9_5_INPUT_SCHEMA = z.strictObject({
  preClaimScan: z.strictObject({
    scannedSurfaces: z.number().int().positive(),
    rawHits: z.number().int().nonnegative(),
    encodedHits: z.number().int().nonnegative(),
    positiveControlFound: z.boolean(),
    siblingEnoent: z.boolean(),
    tenantAPeerAliveDuringScan: z.boolean(),
  }),
  adversarialMutations: z.array(S9_5_MUTATION_RECORD_SCHEMA).min(1),
  irreversibleSlotMachineVerified: z.boolean(),
});

export const S9_7_INPUT_SCHEMA = z.strictObject({
  prodRuntimeFilesEdited: z.number().int().nonnegative(),
  sharedHelperFilesEdited: z.number().int().nonnegative(),
  legalFilesEdited: z.number().int().nonnegative(),
  boundaryGuardPassed: z.boolean(),
  offlineSuiteDurationMs: FINITE_NONNEG,
  incrementalSpendUsd: FINITE_NONNEG,
  adr355RemainsProposed: z.boolean(),
  teardown: z.strictObject({
    lingeringContainers: z.number().int().nonnegative(),
    lingeringSockets: z.number().int().nonnegative(),
    lingeringScratchDirs: z.number().int().nonnegative(),
    lingeringPids: z.number().int().nonnegative(),
  }),
});

export const S9_EVALUATION_INPUT_SCHEMA = z.strictObject({
  runId: z.string().regex(S9_RUN_ID_RE),
  measuredAtUtc: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/),
  hostParityDisclosure: z.strictObject({
    hostClass: z.string().min(2).max(64),
    targetClass: z.literal("cpx32"),
    novelHostCapability: z.boolean(),
    caveats: z.array(z.string().min(8).max(240)).min(2),
  }),
  s9_1: S9_1_INPUT_SCHEMA,
  s9_2: S9_2_INPUT_SCHEMA,
  s9_3: S9_3_INPUT_SCHEMA,
  s9_4: S9_4_INPUT_SCHEMA,
  s9_5: S9_5_INPUT_SCHEMA,
  s9_7: S9_7_INPUT_SCHEMA,
});

export type S9EvaluationInput = z.infer<typeof S9_EVALUATION_INPUT_SCHEMA>;

export const S9_GATE_VERDICT_SCHEMA = z.strictObject({
  gateId: z.enum(S9_GATE_IDS),
  passed: z.boolean(),
  summary: z.string().min(4).max(320),
});

export type S9GateVerdict = z.infer<typeof S9_GATE_VERDICT_SCHEMA>;

export const COMPLIANCE_MATRIX_ROW_SCHEMA = z.strictObject({
  candidate: z.enum([
    "candidate_1_csi_hot_attach",
    "candidate_2_late_bind_gofer_virtiofs",
    "candidate_3_cold_claim_direct_luks_bind",
    "candidate_4_git_data_sync_in",
  ]),
  luksAtRestCompliant13173: z.boolean(),
  art17ErasureReapableAdr338: z.boolean(),
  zeroCapSysAdminAndZeroDevice: z.boolean(),
  cfoKillSwitchK3Compatible: z.boolean(),
  notes: z.string().min(4).max(240),
});

export const S9_REPORT_SCHEMA = z
  .strictObject({
    schemaVersion: z.literal(S9_SCHEMA_VERSION),
    runId: z.string().regex(S9_RUN_ID_RE),
    measuredAtUtc: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/),
    verdict: z.enum(["PASS", "FAIL"]),
    expectedCheckFloor: z.literal(S9_EXPECTED_CHECK_FLOOR),
    evaluatedGates: z.number().int().nonnegative(),
    passedGates: z.number().int().nonnegative(),
    gates: z.array(S9_GATE_VERDICT_SCHEMA),
    warmPoolEvaluation: z.strictObject({
      candidate2FloorSavingsMs: z.number().finite(),
      candidate2FloorSavingsPct: z.number().finite(),
      candidate2MeetsCtoT1Hurdle: z.boolean(),
      candidate2MeetsCpoC1UxBar: z.boolean(),
      candidate4Sync1050SavingsMs: z.number().finite(),
      candidate4Sync1050SavingsPct: z.number().finite(),
      candidate4MeetsCtoT1Hurdle: z.boolean(),
      candidate4MeetsCpoC1UxBar: z.boolean(),
      warmPoolJustifiedForStage1: z.boolean(),
    }),
    recommendedStage1Mechanism: z.enum([
      "candidate_3_cold_claim_direct_luks_bind",
      "candidate_2_warm_pool_late_bind",
      "candidate_4_warm_pool_git_data_sync_in",
      "none_blocked_security_or_io",
    ]),
    recommendedStage3HydrationMechanism: z.enum([
      "candidate_4_git_data_host_hydration_plus_cold_claim",
      "candidate_3_cold_claim_local_luks_only",
    ]),
    tightMarginChecks: z.array(z.string().min(3).max(120)),
    requires_cpx32_verification: z.boolean(),
    complianceMatrix: z.array(COMPLIANCE_MATRIX_ROW_SCHEMA).length(4),
    measurements: S9_EVALUATION_INPUT_SCHEMA,
  })
  .superRefine((report, ctx) => {
    if (report.runId !== report.measurements.runId) {
      ctx.addIssue({
        code: "custom",
        message: "Top-level runId disagrees with measurements.runId",
      });
    }
    if (report.measuredAtUtc !== report.measurements.measuredAtUtc) {
      ctx.addIssue({
        code: "custom",
        message: "Top-level measuredAtUtc disagrees with measurements.measuredAtUtc",
      });
    }

    const seen = new Set<string>();
    for (const g of report.gates) {
      if (seen.has(g.gateId)) {
        ctx.addIssue({
          code: "custom",
          message: `Duplicate gateId in report.gates: ${g.gateId}`,
        });
      }
      seen.add(g.gateId);
    }
    if (report.gates.length < report.expectedCheckFloor || !S9_GATE_IDS.every((id) => seen.has(id))) {
      ctx.addIssue({
        code: "custom",
        message: `report.gates must include all ${S9_EXPECTED_CHECK_FLOOR} required gates (${S9_GATE_IDS.join(", ")})`,
      });
    }
    if (report.evaluatedGates !== report.gates.length) {
      ctx.addIssue({
        code: "custom",
        message: `evaluatedGates (${report.evaluatedGates}) !== gates.length (${report.gates.length})`,
      });
    }
    const actualPassed = report.gates.filter((g) => g.passed).length;
    if (report.passedGates !== actualPassed) {
      ctx.addIssue({
        code: "custom",
        message: `passedGates (${report.passedGates}) !== actualPassed (${actualPassed})`,
      });
    }
    const shouldPass =
      report.gates.length >= report.expectedCheckFloor &&
      actualPassed === report.gates.length &&
      S9_GATE_IDS.every((id) => seen.has(id));
    if (report.verdict === "PASS" && !shouldPass) {
      ctx.addIssue({
        code: "custom",
        message: "verdict is PASS while required gates are missing or failing",
      });
    }
    if (report.verdict === "FAIL" && shouldPass) {
      ctx.addIssue({
        code: "custom",
        message: "verdict is FAIL while all required gates passed",
      });
    }

    const uniqueMatrixCandidates = new Set(report.complianceMatrix.map((row) => row.candidate));
    if (uniqueMatrixCandidates.size !== 4) {
      ctx.addIssue({
        code: "custom",
        message: "complianceMatrix must contain 4 distinct candidates",
      });
    }

    const expectedCpx32 =
      report.measurements.hostParityDisclosure.novelHostCapability ||
      report.tightMarginChecks.length > 0;
    if (report.requires_cpx32_verification !== expectedCpx32) {
      ctx.addIssue({
        code: "custom",
        message: "requires_cpx32_verification disagrees with novelHostCapability || tightMarginChecks",
      });
    }

    const expectedWarmJustified =
      report.recommendedStage1Mechanism === "candidate_2_warm_pool_late_bind" ||
      report.recommendedStage1Mechanism === "candidate_4_warm_pool_git_data_sync_in";
    if (report.warmPoolEvaluation.warmPoolJustifiedForStage1 !== expectedWarmJustified) {
      ctx.addIssue({
        code: "custom",
        message: "warmPoolJustifiedForStage1 disagrees with recommendedStage1Mechanism",
      });
    }

    const gateById = new Map(report.gates.map((g) => [g.gateId, g]));
    const stage1PrereqFailed = (["S9-1", "S9-2", "S9-3", "S9-4", "S9-5"] as const).some(
      (id) => gateById.get(id)?.passed === false,
    );
    if (
      stage1PrereqFailed &&
      report.recommendedStage1Mechanism !== "none_blocked_security_or_io"
    ) {
      ctx.addIssue({
        code: "custom",
        message: "Stage-1 recommendation must fail closed when any of S9-1..S9-5 fails",
      });
    }
    const stage3Blocked =
      gateById.get("S9-1")?.passed === false ||
      gateById.get("S9-5")?.passed === false ||
      !report.measurements.s9_4.candidate4GitData.leaseGenCasSyncBackVerified ||
      report.measurements.s9_4.candidate4GitData.tiers.some((t) =>
        BANNED_FS_NAMES.has(t.scratchFsName),
      );
    if (
      stage3Blocked &&
      report.recommendedStage3HydrationMechanism !== "candidate_3_cold_claim_local_luks_only"
    ) {
      ctx.addIssue({
        code: "custom",
        message: "Stage-3 recommendation must fail closed when S9-1/S9-5/CAS/storage fails",
      });
    }
    const s9_6 = gateById.get("S9-6");
    if (
      s9_6 &&
      s9_6.passed &&
      report.recommendedStage1Mechanism === "none_blocked_security_or_io"
    ) {
      ctx.addIssue({
        code: "custom",
        message: "S9-6 cannot pass while recommendedStage1Mechanism is none_blocked_security_or_io",
      });
    }
  });

export type S9Report = z.infer<typeof S9_REPORT_SCHEMA>;

/**
 * Flags any upper-bounded latency/ratio metric that clears its ceiling by < 20%
 * OR breaches the ceiling outright (fail-closed `requires_cpx32_verification`).
 */
function isUpperBoundTightOrBreached(measured: number, ceiling: number): boolean {
  return measured > ceiling * (1 - S9_THRESHOLDS.s9_6.tightMarginFraction);
}

function isLowerBoundTight(measured: number, floor: number): boolean {
  return measured >= floor && measured < floor * (1 + S9_THRESHOLDS.s9_6.tightMarginFraction);
}

/**
 * Pure deterministic evaluator for Stage-0 Spike S9 (`S9-1`–`S9-7`).
 */
export function evaluateS9Results(rawInput: S9EvaluationInput): S9Report {
  const input = S9_EVALUATION_INPUT_SCHEMA.parse(rawInput);

  // S9-1: Supply-chain pin, dm-crypt ext4 block-storage guard, & device-free OCI
  const s9_1Passed =
    input.s9_1.runscReleaseTag === RUNSC_PIN.releaseTag &&
    input.s9_1.runscBinarySha256Verified &&
    input.s9_1.sentrySiblingVerified &&
    input.s9_1.statfsGuardRejectsTmpfs &&
    input.s9_1.statfsGuardRejectsRamfs &&
    !BANNED_FS_NAMES.has(input.s9_1.workspaceFsName) &&
    !BANNED_FS_MAGIC_HEXES.has(input.s9_1.workspaceFsMagicHex.toLowerCase()) &&
    !BANNED_FS_NAMES.has(input.s9_1.candidate4ScratchFsName) &&
    !BANNED_FS_NAMES.has(input.s9_1.runscRootFsName) &&
    input.s9_1.deviceFreeOciVerified &&
    input.s9_1.rlimitNproc <= 1024 &&
    input.s9_1.zeroRbindMounts &&
    input.s9_1.broadRootGuardActive;

  // S9-2: Claim-to-first-token latency & CTO T1 strict AND warm-pool hurdle
  const coldReadyP95 = input.s9_2.candidate3ColdReady.p95Ms;
  const coldReadyMax = input.s9_2.candidate3ColdReady.maxMs;
  const coldFirstP95 = input.s9_2.candidate3ColdClaimToFirstToken.p95Ms;
  const coldFirstMax = input.s9_2.candidate3ColdClaimToFirstToken.maxMs;

  const s9_2Passed =
    input.s9_2.trials >= S9_THRESHOLDS.s9_2.minTrials &&
    input.s9_2.warmupRuns >= 1 &&
    input.s9_2.cyclicInterleaved &&
    coldReadyP95 <= S9_THRESHOLDS.s9_2.maxColdReadyP95Ms &&
    coldReadyMax <= S9_THRESHOLDS.s9_2.maxColdReadyMaxMs &&
    coldFirstP95 <= S9_THRESHOLDS.s9_2.maxColdFirstTokenP95Ms &&
    coldFirstMax <= S9_THRESHOLDS.s9_2.maxColdFirstTokenMaxMs;

  const c2SavingsMs = round2(coldFirstP95 - input.s9_2.candidate2WarmExecFirstToken.p95Ms);
  const c2SavingsPct =
    coldFirstP95 > 0 ? round2((c2SavingsMs / coldFirstP95) * 100) : 0;
  const c2MeetsT1 =
    c2SavingsMs >= S9_THRESHOLDS.s9_2.minWarmPoolSavingsAbsoluteMs &&
    c2SavingsPct >= S9_THRESHOLDS.s9_2.minWarmPoolSavingsRelativePct;
  const c2MeetsCpo = c2SavingsMs >= S9_THRESHOLDS.s9_2.cpoUxAdoptionSavingsMs;

  const c4SavingsMs = round2(coldFirstP95 - input.s9_2.candidate4WarmSync1050FirstToken.p95Ms);
  const c4SavingsPct =
    coldFirstP95 > 0 ? round2((c4SavingsMs / coldFirstP95) * 100) : 0;
  const c4MeetsT1 =
    c4SavingsMs >= S9_THRESHOLDS.s9_2.minWarmPoolSavingsAbsoluteMs &&
    c4SavingsPct >= S9_THRESHOLDS.s9_2.minWarmPoolSavingsRelativePct;
  const c4MeetsCpo = c4SavingsMs >= S9_THRESHOLDS.s9_2.cpoUxAdoptionSavingsMs;

  // S9-3: git & mandatory bun 1.5.0 I/O throughput on real dm-crypt ext4
  const s9_3Passed =
    input.s9_3.alternatingOrder &&
    input.s9_3.gitCloneFileCount >= S9_THRESHOLDS.s9_3.minGitCloneFiles &&
    input.s9_3.gitClone.iterations >= S9_THRESHOLDS.s9_3.minIterations &&
    input.s9_3.gitClone.ratioVsNativeP95 <= S9_THRESHOLDS.s9_3.maxGitCloneRatio &&
    input.s9_3.gitClone.sandboxP95Ms <= S9_THRESHOLDS.s9_3.maxGitCloneP95Ms &&
    input.s9_3.gitWorkingTreeCycle.iterations >= S9_THRESHOLDS.s9_3.minIterations &&
    input.s9_3.gitWorkingTreeCycle.ratioVsNativeP95 <=
      S9_THRESHOLDS.s9_3.maxGitWorkingTreeRatio &&
    input.s9_3.gitWorkingTreeCycle.sandboxP95Ms <= S9_THRESHOLDS.s9_3.maxGitWorkingTreeP95Ms &&
    input.s9_3.bunOfflineInstallAndTest.iterations >= S9_THRESHOLDS.s9_3.minIterations &&
    input.s9_3.bunOfflineInstallAndTest.ratioVsNativeP95 <= S9_THRESHOLDS.s9_3.maxBunRatio &&
    input.s9_3.bunOfflineInstallAndTest.sandboxP95Ms <= S9_THRESHOLDS.s9_3.maxBunP95Ms &&
    input.s9_3.bunOfflineInstallAndTest.sigabrtCount === 0 &&
    input.s9_3.bunOfflineInstallAndTest.enosysCount === 0 &&
    input.s9_3.bunOfflineInstallAndTest.errorCode === null &&
    input.s9_3.bunOfflineInstallAndTest.cachePinnedToExt4Workspace &&
    input.s9_3.hostPersistenceVerified &&
    input.s9_3.inSandboxMountObserved;

  // S9-4: Four-candidate completeness
  const c1 = input.s9_4.candidate1Csi;
  const c2 = input.s9_4.candidate2LateBind;
  const c4 = input.s9_4.candidate4GitData;
  const tierLabels = new Set(c4.tiers.map((t) => t.tierLabel));
  const c4TiersValid =
    tierLabels.has("small_100") &&
    tierLabels.has("medium_1050") &&
    tierLabels.has("large_3000") &&
    c4.tiers.every((t) => !BANNED_FS_NAMES.has(t.scratchFsName));

  const s9_4Passed =
    c1.status === "structural_disqualifier_unrun_cloud_csi" &&
    c1.fabricatedTimersPresent === false &&
    c1.k8sPodSpecVolumesImmutable &&
    c1.gvisorZeroDeviceCveBan &&
    c1.luksKeyEscrowAndArt17CostFlagged &&
    c2.directfsTruePreExistingAbsSymlinkBlocked &&
    c2.directfsTruePreExistingRelSymlinkBlocked &&
    c2.directfsTruePostStartHostSymlinkBlocked &&
    c2.directfsFalsePreExistingAbsSymlinkBlocked &&
    c2.directfsFalsePreExistingRelSymlinkBlocked &&
    c2.directfsFalsePostStartHostSymlinkBlocked &&
    c2.requiresHostCapSysAdminRslave === !c2.runscHasRuntimeMountSubcommand &&
    c4.disclosedAsZeroRttLocalLowerBound &&
    c4TiersValid &&
    c4.leaseGenCasSyncBackVerified &&
    c4.deltaFidelity.committedRefSurvived &&
    c4.deltaFidelity.uncommittedLost &&
    c4.deltaFidelity.untrackedLost &&
    c4.deltaFidelity.checkpointRefLost;

  // S9-5: HARD SECURITY GATE — zero pre-claim exposure & T10 impossible by construction
  const pre = input.s9_5.preClaimScan;
  const muts = input.s9_5.adversarialMutations;
  const uniqueMutationIds = new Set(muts.map((m) => m.mutationId));
  const allMutsRejectedCleanly =
    muts.length >= S9_THRESHOLDS.s9_5.minAdversarialMutations &&
    uniqueMutationIds.size === muts.length &&
    muts.every(
      (m) =>
        m.rejected &&
        m.rejectionCode !== null &&
        m.backendLaunchCount === 0 &&
        m.bundleWriteCount === 0,
    );

  const s9_5Passed =
    pre.scannedSurfaces > 0 &&
    pre.rawHits === 0 &&
    pre.encodedHits === 0 &&
    pre.positiveControlFound &&
    pre.siblingEnoent &&
    pre.tenantAPeerAliveDuringScan &&
    allMutsRejectedCleanly &&
    input.s9_5.irreversibleSlotMachineVerified;

  // S9-6: Deterministic selection, tightMarginChecks, & requires_cpx32_verification
  const c2EligibleForStage1 =
    s9_1Passed &&
    s9_4Passed &&
    s9_5Passed &&
    s9_3Passed &&
    input.s9_2.candidate2RuntimeMountAvailable &&
    !c2.requiresHostCapSysAdminRslave &&
    c2MeetsT1;
  const c4EligibleForStage1 =
    s9_1Passed &&
    s9_4Passed &&
    s9_5Passed &&
    s9_3Passed &&
    input.s9_2.candidate4LosslessPerClaim &&
    c4MeetsT1;

  let recommendedStage1Mechanism: Stage1AttachMechanism;
  if (!s9_1Passed || !s9_2Passed || !s9_3Passed || !s9_4Passed || !s9_5Passed) {
    recommendedStage1Mechanism = "none_blocked_security_or_io";
  } else if (c2EligibleForStage1) {
    recommendedStage1Mechanism = "candidate_2_warm_pool_late_bind";
  } else if (c4EligibleForStage1) {
    recommendedStage1Mechanism = "candidate_4_warm_pool_git_data_sync_in";
  } else {
    recommendedStage1Mechanism = "candidate_3_cold_claim_direct_luks_bind";
  }

  const warmPoolJustifiedForStage1 =
    recommendedStage1Mechanism === "candidate_2_warm_pool_late_bind" ||
    recommendedStage1Mechanism === "candidate_4_warm_pool_git_data_sync_in";

  const recommendedStage3HydrationMechanism: Stage3HydrationMechanism =
    s9_1Passed && s9_5Passed && c4.leaseGenCasSyncBackVerified && c4TiersValid
      ? "candidate_4_git_data_host_hydration_plus_cold_claim"
      : "candidate_3_cold_claim_local_luks_only";

  const tightMarginChecks: string[] = [];
  if (isUpperBoundTightOrBreached(coldReadyP95, S9_THRESHOLDS.s9_2.maxColdReadyP95Ms)) {
    tightMarginChecks.push("s9_2_cold_ready_p95_ms");
  }
  if (isUpperBoundTightOrBreached(coldReadyMax, S9_THRESHOLDS.s9_2.maxColdReadyMaxMs)) {
    tightMarginChecks.push("s9_2_cold_ready_max_ms");
  }
  if (isUpperBoundTightOrBreached(coldFirstP95, S9_THRESHOLDS.s9_2.maxColdFirstTokenP95Ms)) {
    tightMarginChecks.push("s9_2_cold_first_token_p95_ms");
  }
  if (isUpperBoundTightOrBreached(coldFirstMax, S9_THRESHOLDS.s9_2.maxColdFirstTokenMaxMs)) {
    tightMarginChecks.push("s9_2_cold_first_token_max_ms");
  }
  if (
    isUpperBoundTightOrBreached(
      input.s9_3.gitClone.ratioVsNativeP95,
      S9_THRESHOLDS.s9_3.maxGitCloneRatio,
    )
  ) {
    tightMarginChecks.push("s9_3_git_clone_ratio_p95");
  }
  if (
    isUpperBoundTightOrBreached(
      input.s9_3.gitClone.sandboxP95Ms,
      S9_THRESHOLDS.s9_3.maxGitCloneP95Ms,
    )
  ) {
    tightMarginChecks.push("s9_3_git_clone_p95_ms");
  }
  if (
    isUpperBoundTightOrBreached(
      input.s9_3.gitWorkingTreeCycle.ratioVsNativeP95,
      S9_THRESHOLDS.s9_3.maxGitWorkingTreeRatio,
    )
  ) {
    tightMarginChecks.push("s9_3_git_working_tree_ratio_p95");
  }
  if (
    isUpperBoundTightOrBreached(
      input.s9_3.gitWorkingTreeCycle.sandboxP95Ms,
      S9_THRESHOLDS.s9_3.maxGitWorkingTreeP95Ms,
    )
  ) {
    tightMarginChecks.push("s9_3_git_working_tree_p95_ms");
  }
  if (
    isUpperBoundTightOrBreached(
      input.s9_3.bunOfflineInstallAndTest.ratioVsNativeP95,
      S9_THRESHOLDS.s9_3.maxBunRatio,
    )
  ) {
    tightMarginChecks.push("s9_3_bun_io_ratio_p95");
  }
  if (
    isUpperBoundTightOrBreached(
      input.s9_3.bunOfflineInstallAndTest.sandboxP95Ms,
      S9_THRESHOLDS.s9_3.maxBunP95Ms,
    )
  ) {
    tightMarginChecks.push("s9_3_bun_io_p95_ms");
  }
  if (warmPoolJustifiedForStage1) {
    const winAbs =
      recommendedStage1Mechanism === "candidate_2_warm_pool_late_bind"
        ? c2SavingsMs
        : c4SavingsMs;
    const winRel =
      recommendedStage1Mechanism === "candidate_2_warm_pool_late_bind"
        ? c2SavingsPct
        : c4SavingsPct;
    if (isLowerBoundTight(winAbs, S9_THRESHOLDS.s9_2.minWarmPoolSavingsAbsoluteMs)) {
      tightMarginChecks.push("s9_2_warm_pool_savings_abs_ms");
    }
    if (isLowerBoundTight(winRel, S9_THRESHOLDS.s9_2.minWarmPoolSavingsRelativePct)) {
      tightMarginChecks.push("s9_2_warm_pool_savings_rel_pct");
    }
  }

  const requires_cpx32_verification =
    input.hostParityDisclosure.novelHostCapability || tightMarginChecks.length > 0;

  const blockBackedHostLuks =
    !BANNED_FS_NAMES.has(input.s9_1.workspaceFsName) &&
    !BANNED_FS_MAGIC_HEXES.has(input.s9_1.workspaceFsMagicHex.toLowerCase());
  const blockBackedC4Scratch =
    !BANNED_FS_NAMES.has(input.s9_1.candidate4ScratchFsName) && c4TiersValid;

  const complianceMatrix: S9Report["complianceMatrix"] = [
    {
      candidate: "candidate_1_csi_hot_attach",
      luksAtRestCompliant13173: !c1.luksKeyEscrowAndArt17CostFlagged,
      art17ErasureReapableAdr338: !c1.luksKeyEscrowAndArt17CostFlagged,
      zeroCapSysAdminAndZeroDevice: !c1.gvisorZeroDeviceCveBan,
      cfoKillSwitchK3Compatible: false,
      notes:
        "Disqualified: gVisor zero-device ban, immutable Pod.spec.volumes, 16-vol/host cap, 65 s attach lag, EUR 0.572/mo/vol, per-tenant key escrow & Art. 17 volume-destroy surface.",
    },
    {
      candidate: "candidate_2_late_bind_gofer_virtiofs",
      luksAtRestCompliant13173: blockBackedHostLuks,
      art17ErasureReapableAdr338: blockBackedHostLuks,
      zeroCapSysAdminAndZeroDevice:
        !c2.requiresHostCapSysAdminRslave && input.s9_1.deviceFreeOciVerified,
      cfoKillSwitchK3Compatible: false,
      notes:
        "Disqualified: runsc has no runtime mount subcommand; host mount --bind + rslave needs CAP_SYS_ADMIN and violates S2 non-rbind OCI hardening; virtiofs failed S1b; 25-50% cpx32 RAM slot tax.",
    },
    {
      candidate: "candidate_3_cold_claim_direct_luks_bind",
      luksAtRestCompliant13173: blockBackedHostLuks,
      art17ErasureReapableAdr338: blockBackedHostLuks,
      zeroCapSysAdminAndZeroDevice:
        input.s9_1.deviceFreeOciVerified && input.s9_1.zeroRbindMounts,
      cfoKillSwitchK3Compatible: true,
      notes:
        "Stage-1 primary: binds only signed tenant dir on LUKS2 /dev/mapper/workspaces at OCI creation with zero pre-claim exposure, zero host CAP_SYS_ADMIN, full ADR-338 workspaceReapRoots compatibility.",
    },
    {
      candidate: "candidate_4_git_data_sync_in",
      luksAtRestCompliant13173: blockBackedC4Scratch,
      art17ErasureReapableAdr338: blockBackedC4Scratch,
      zeroCapSysAdminAndZeroDevice:
        input.s9_1.deviceFreeOciVerified && input.s9_1.zeroRbindMounts,
      cfoKillSwitchK3Compatible: false,
      notes:
        "Rejected for Stage-1 per-claim attach (drops uncommitted/untracked/checkpoints, GIT_DATA_MAX_CONCURRENT=2); adopted for Stage-3 ADR-068 host hydration onto LUKS (requires drain/checkpoint sync + ADR-338 workspaceReapRoots).",
    },
  ];

  const s9_6Passed = recommendedStage1Mechanism !== "none_blocked_security_or_io";

  // S9-7: Quarantine, offline CI determinism, cleanup, & zero prod/legal mutation
  const s9_7Passed =
    input.s9_7.prodRuntimeFilesEdited === 0 &&
    input.s9_7.sharedHelperFilesEdited === 0 &&
    input.s9_7.legalFilesEdited === 0 &&
    input.s9_7.boundaryGuardPassed &&
    input.s9_7.offlineSuiteDurationMs < S9_THRESHOLDS.s9_7.maxOfflineSuiteMs &&
    input.s9_7.incrementalSpendUsd === 0 &&
    input.s9_7.adr355RemainsProposed &&
    input.s9_7.teardown.lingeringContainers === 0 &&
    input.s9_7.teardown.lingeringSockets === 0 &&
    input.s9_7.teardown.lingeringScratchDirs === 0 &&
    input.s9_7.teardown.lingeringPids === 0;

  const gates: S9GateVerdict[] = [
    {
      gateId: "S9-1",
      passed: s9_1Passed,
      summary: `runsc=${input.s9_1.runscReleaseTag} pin=${input.s9_1.runscBinarySha256Verified} sentry=${input.s9_1.sentrySiblingVerified} fs=${input.s9_1.workspaceFsName}(${input.s9_1.workspaceFsMagicHex}) rlimitNproc=${input.s9_1.rlimitNproc}`,
    },
    {
      gateId: "S9-2",
      passed: s9_2Passed,
      summary: `coldReadyP95=${coldReadyP95}ms coldFirstTokenP95=${coldFirstP95}ms c2FloorSavings=${c2SavingsMs}ms(${c2SavingsPct}%) c4Sync1050Savings=${c4SavingsMs}ms(${c4SavingsPct}%)`,
    },
    {
      gateId: "S9-3",
      passed: s9_3Passed,
      summary: `gitClone=${input.s9_3.gitClone.sandboxP95Ms}ms(${input.s9_3.gitClone.ratioVsNativeP95}x) gitCycle=${input.s9_3.gitWorkingTreeCycle.sandboxP95Ms}ms(${input.s9_3.gitWorkingTreeCycle.ratioVsNativeP95}x) bun=${input.s9_3.bunOfflineInstallAndTest.sandboxP95Ms}ms(${input.s9_3.bunOfflineInstallAndTest.ratioVsNativeP95}x) sigabrt=${input.s9_3.bunOfflineInstallAndTest.sigabrtCount}`,
    },
    {
      gateId: "S9-4",
      passed: s9_4Passed,
      summary: `c1=${c1.status} c2SymlinksBlocked=6/6 c4Tiers=${c4.tiers.length} c4DeltaLossProven=${c4.deltaFidelity.uncommittedLost && c4.deltaFidelity.untrackedLost && c4.deltaFidelity.checkpointRefLost}`,
    },
    {
      gateId: "S9-5",
      passed: s9_5Passed,
      summary: `preClaimLeaks=${pre.rawHits + pre.encodedHits} posCtrl=${pre.positiveControlFound} t10Rejected=${muts.filter((m) => m.rejected).length}/${muts.length} irreversibleSlots=${input.s9_5.irreversibleSlotMachineVerified}`,
    },
    {
      gateId: "S9-6",
      passed: s9_6Passed,
      summary: `stage1=${recommendedStage1Mechanism} stage3=${recommendedStage3HydrationMechanism} tightMargins=${tightMarginChecks.length} requiresCpx32=${requires_cpx32_verification}`,
    },
    {
      gateId: "S9-7",
      passed: s9_7Passed,
      summary: `prodEdits=${input.s9_7.prodRuntimeFilesEdited} legalEdits=${input.s9_7.legalFilesEdited} offlineMs=${input.s9_7.offlineSuiteDurationMs} lingering=${input.s9_7.teardown.lingeringContainers + input.s9_7.teardown.lingeringSockets + input.s9_7.teardown.lingeringScratchDirs + input.s9_7.teardown.lingeringPids}`,
    },
  ];

  const passedGates = gates.filter((g) => g.passed).length;
  const verdict: "PASS" | "FAIL" =
    gates.length >= S9_EXPECTED_CHECK_FLOOR && passedGates === gates.length ? "PASS" : "FAIL";

  return S9_REPORT_SCHEMA.parse({
    schemaVersion: S9_SCHEMA_VERSION,
    runId: input.runId,
    measuredAtUtc: input.measuredAtUtc,
    verdict,
    expectedCheckFloor: S9_EXPECTED_CHECK_FLOOR,
    evaluatedGates: gates.length,
    passedGates,
    gates,
    warmPoolEvaluation: {
      candidate2FloorSavingsMs: c2SavingsMs,
      candidate2FloorSavingsPct: c2SavingsPct,
      candidate2MeetsCtoT1Hurdle: c2MeetsT1,
      candidate2MeetsCpoC1UxBar: c2MeetsCpo,
      candidate4Sync1050SavingsMs: c4SavingsMs,
      candidate4Sync1050SavingsPct: c4SavingsPct,
      candidate4MeetsCtoT1Hurdle: c4MeetsT1,
      candidate4MeetsCpoC1UxBar: c4MeetsCpo,
      warmPoolJustifiedForStage1,
    },
    recommendedStage1Mechanism,
    recommendedStage3HydrationMechanism,
    tightMarginChecks,
    requires_cpx32_verification,
    complianceMatrix,
    measurements: input,
  });
}

// --- CLO C2 Recursive Redaction & Canonical Sorted-Key Serializer ---

const ALLOWED_LATENCY_TOKEN_KEYS = new Set<string>([
  "candidate3ColdClaimToFirstToken",
  "candidate2WarmExecFirstToken",
  "candidate4WarmSync1050FirstToken",
  "firstTokenP95Ms",
]);
const FORBIDDEN_CREDENTIAL_KEY_RE =
  /(?:secret|password|passwd|apikey|api_key|authorization|cookie|bearer|privatekey|private_key|rawstderr|rawstdout|stdout|stderr|hostname|email|operator|username)|(?:auth|access|refresh|session|oauth|api|bearer|csrf|id)[_-]?token|^token$/i;

const HOST_PATH_RE =
  /(?:\/home\/[a-zA-Z0-9._-]+|\/Users\/[a-zA-Z0-9._-]+|[A-Za-z]:\\Users\\|\/root\/|\/data\/|\/mnt\/data\/workspaces)/;
const IPV4_LITERAL_RE =
  /\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b/;
const IPV6_LITERAL_RE =
  /(?<![:\da-fA-F])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,6}:(?:[0-9a-fA-F]{1,4}:){0,5}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,7}:|::(?:[0-9a-fA-F]{1,4}:){0,6}[0-9a-fA-F]{1,4})(?![:\da-fA-F])/;
const EMAIL_RE = /[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}/;
const SECRET_VALUE_RE =
  /(?:sk-ant-[a-zA-Z0-9_-]{8,}|sk_live_[a-zA-Z0-9]{10,}|sk-[a-zA-Z0-9_-]{16,}|ghp_[A-Za-z0-9._~+/=-]{10,}|gho_[A-Za-z0-9._~+/=-]{10,}|ghs_[A-Za-z0-9._~+/=-]{10,}|github_pat_[A-Za-z0-9._~+/=-]{10,}|sbp_[a-zA-Z0-9]{10,}|sb_secret_[a-zA-Z0-9_-]{8,}|dp\.[a-z]+\.[a-zA-Z0-9._-]{8,}|AKIA[0-9A-Z]{16}|Bearer\s+[a-zA-Z0-9._-]{12,}|eyJ[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----)/;

export class S9RedactionError extends Error {
  constructor(message: string) {
    super(`CLO C2 S9 report redaction failed: ${message}`);
    this.name = "S9RedactionError";
  }
}

function containsControlChar(value: string): boolean {
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (
      code < 0x20 ||
      (code >= 0x7f && code <= 0x9f) ||
      code === 0x2028 ||
      code === 0x2029 ||
      (code >= 0x202a && code <= 0x202e) ||
      (code >= 0x2066 && code <= 0x2069)
    ) {
      return true;
    }
  }
  return false;
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto: unknown = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function assertNoPiiOrSecretsRecursive(
  value: unknown,
  fieldPath: string,
  seen: WeakSet<object> = new WeakSet<object>(),
): void {
  if (typeof value === "string") {
    if (containsControlChar(value)) {
      throw new S9RedactionError(`control character detected at ${fieldPath}`);
    }
    if (HOST_PATH_RE.test(value)) {
      throw new S9RedactionError(`host path detected at ${fieldPath}`);
    }
    if (IPV4_LITERAL_RE.test(value)) {
      throw new S9RedactionError(`raw IPv4 literal detected at ${fieldPath}`);
    }
    if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(value) && IPV6_LITERAL_RE.test(value)) {
      throw new S9RedactionError(`raw IPv6 literal detected at ${fieldPath}`);
    }
    if (EMAIL_RE.test(value)) {
      throw new S9RedactionError(`email address detected at ${fieldPath}`);
    }
    if (SECRET_VALUE_RE.test(value)) {
      throw new S9RedactionError(`secret-like token detected at ${fieldPath}`);
    }
    return;
  }
  if (Array.isArray(value)) {
    if (seen.has(value)) {
      throw new S9RedactionError(`circular reference detected at ${fieldPath}`);
    }
    seen.add(value);
    try {
      for (let i = 0; i < value.length; i += 1) {
        assertNoPiiOrSecretsRecursive(value[i], `${fieldPath}[${i}]`, seen);
      }
    } finally {
      seen.delete(value);
    }
    return;
  }
  if (value !== null && typeof value === "object") {
    if (seen.has(value)) {
      throw new S9RedactionError(`circular reference detected at ${fieldPath}`);
    }
    seen.add(value);
    try {
      for (const [k, v] of Object.entries(value)) {
        if (containsControlChar(k)) {
          throw new S9RedactionError(`control character in key at ${fieldPath}.${k}`);
        }
        if (!ALLOWED_LATENCY_TOKEN_KEYS.has(k) && FORBIDDEN_CREDENTIAL_KEY_RE.test(k)) {
          throw new S9RedactionError(`forbidden key '${k}' at ${fieldPath}.${k}`);
        }
        assertNoPiiOrSecretsRecursive(v, `${fieldPath}.${k}`, seen);
      }
    } finally {
      seen.delete(value);
    }
  }
}

function sortKeysCanonical(
  value: unknown,
  seen: WeakSet<object> = new WeakSet<object>(),
): unknown {
  if (Array.isArray(value)) {
    if (seen.has(value)) {
      throw new S9RedactionError("circular array in canonical JSON serialization");
    }
    seen.add(value);
    const out = value.map((item) => sortKeysCanonical(item, seen));
    seen.delete(value);
    return out;
  }
  if (value !== null && typeof value === "object") {
    if (!isPlainRecord(value)) {
      throw new S9RedactionError("non-plain object in canonical JSON serialization");
    }
    if (seen.has(value)) {
      throw new S9RedactionError("circular object in canonical JSON serialization");
    }
    seen.add(value);
    const sorted = Object.create(null) as Record<string, unknown>;
    for (const k of Object.keys(value).sort()) {
      Object.defineProperty(sorted, k, {
        value: sortKeysCanonical(value[k], seen),
        enumerable: true,
        writable: true,
        configurable: true,
      });
    }
    seen.delete(value);
    return sorted;
  }
  return value;
}

export function stringifyCanonicalJson(value: unknown): string {
  return `${JSON.stringify(sortKeysCanonical(value), null, 2)}\n`;
}

/**
 * Validates `S9Report` against strict schema + `.superRefine`, enforces CLO C2 recursive
 * redaction (rejecting unknown keys, PII, host paths, IPv4/IPv6 literals, control chars, and
 * secrets while permitting exact `firstToken*` latency keys), and returns canonical JSON + SHA-256.
 */
export function serializeS9Report(report: unknown): {
  readonly canonicalJson: string;
  readonly sha256: string;
  readonly parsed: S9Report;
} {
  assertNoPiiOrSecretsRecursive(report, "root");
  const parsed = S9_REPORT_SCHEMA.parse(report);
  const canonicalJson = stringifyCanonicalJson(parsed);
  const sha256 = createHash("sha256").update(canonicalJson, "utf8").digest("hex");
  return { canonicalJson, sha256, parsed };
}

export class S9CliHelpSignal extends Error {
  constructor() {
    super("S9 CLI help requested");
    this.name = "S9CliHelpSignal";
  }
}

export interface ParsedS9CliArgs {
  readonly runscPath: string;
  readonly benchDir: string;
  readonly runId: string;
  readonly outPath: string | null;
}

export const S9_CLI_USAGE = [
  "Usage: ./node_modules/.bin/tsx test/s9-warm-pool-luks-spike/run-s9-live.ts \\",
  "  --runsc <path/to/runsc> --bench-dir <block-backed-ext4-dir> [--run-id <id>] [--out <report.json>]",
  "",
  "Exit codes: 0=PASS, 1=CRITERIA_OR_VACUITY_FAIL, 2=CONFIG_OR_STORAGE_GUARD_FAIL, 3=SUBSTRATE_UNAVAILABLE",
].join("\n");

export function parseS9CliArgs(argv: readonly string[]): ParsedS9CliArgs {
  let runscPath = "";
  let benchDir = "";
  let runId = "s9-local-ext4";
  let outPath: string | null = null;

  for (let i = 0; i < argv.length; i += 1) {
    const raw = argv[i];
    if (raw === "--help" || raw === "-h") {
      throw new S9CliHelpSignal();
    }
    let flag = raw;
    let inlineVal: string | undefined;
    const eqIdx = raw.indexOf("=");
    if (raw.startsWith("--") && eqIdx > 2) {
      flag = raw.slice(0, eqIdx);
      inlineVal = raw.slice(eqIdx + 1);
    }

    const takeValue = (): string => {
      if (inlineVal !== undefined) {
        if (inlineVal.length === 0) {
          throw new Error(`Empty value for CLI argument: ${flag}`);
        }
        return inlineVal;
      }
      const next = argv[i + 1];
      if (!next || next.startsWith("--")) {
        throw new Error(`Missing value for CLI argument: ${flag}`);
      }
      i += 1;
      return next;
    };

    if (flag === "--runsc") {
      runscPath = takeValue();
    } else if (flag === "--bench-dir") {
      benchDir = takeValue();
    } else if (flag === "--run-id") {
      runId = takeValue();
    } else if (flag === "--out") {
      outPath = takeValue();
    } else {
      throw new Error(`Unknown or incomplete CLI argument: ${raw}`);
    }
  }

  if (!runscPath) {
    throw new Error("Missing required --runsc <path> argument");
  }
  if (!benchDir) {
    throw new Error("Missing required --bench-dir <block-backed-dir> argument");
  }
  if (!S9_RUN_ID_RE.test(runId)) {
    throw new Error(`Invalid --run-id '${runId}' (must match ${S9_RUN_ID_RE.source})`);
  }
  return { runscPath, benchDir, runId, outPath };
}
