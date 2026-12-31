/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Locked Pre-Run Criteria
 * Evaluator (`S10-1`–`S10-7`, CTO Rulings T1–T5, CPO `CPO-S10-1`–`CPO-S10-4`,
 * CLO `S10-CLO-C1`–`S10-CLO-C6`), Guard 3, & Fail-Closed CLO C2 Redacted
 * Canonical JSON Serializer (`s10.resume.v1`).
 *
 * Strictly quarantined under `apps/web-platform/test/s10-session-resume-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { createHash } from "node:crypto";
import { z } from "zod/v4";
import {
  FUSE_SUPER_MAGIC,
  HUGETLBFS_MAGIC,
  OVERLAYFS_SUPER_MAGIC,
  RAMFS_MAGIC,
  RUNSC_PIN,
  TMPFS_MAGIC,
} from "./runsc-pin";

export const S10_SCHEMA_VERSION = "s10.resume.v1" as const;
export const S10_EXPECTED_CHECK_FLOOR = 7;

export const S10_RUN_ID_RE = /^[a-zA-Z0-9._-]{3,80}$/;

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

export const S10_EXIT_CODES = {
  PASS: 0,
  CRITERIA_OR_VACUITY_FAIL: 1,
  CONFIG_OR_STORAGE_GUARD_FAIL: 2,
  SUBSTRATE_UNAVAILABLE: 3,
} as const;

export const S10_THRESHOLDS = {
  s10_2: {
    minTrialsPerScenario: 5,
    maxDrainExitP95Ms: 2_000,
    expectedStaleResumeRetries: 1,
  },
  s10_3: {
    maxNativeResumeP95Ms: 2_500,
    maxNativeResumeMaxMs: 4_000,
    maxMaterializationDeltaP95Ms: 750,
    maxDropResumeP95Ms: 2_500,
    maxDropResumeMaxMs: 4_000,
    maxStaleResumeRetryP95Ms: 4_500,
    maxStaleResumeRetryMaxMs: 6_500,
  },
  s10_4: {
    minPendingGatesPerCrash: 3,
    maxCancelP95Ms: 100,
    maxCancelMaxMs: 500,
  },
  s10_5: {
    minAdversarialMutations: 10,
  },
  s10_6: {
    tightMarginFraction: 0.2,
  },
  s10_7: {
    maxOfflineSuiteMs: 15_000,
    maxRealSdkCensusFilesEdited: 1,
  },
} as const;

export const S10_DEFAULT_HOST_PARITY_CAVEATS: readonly string[] = [
  "Executed locally on dm-crypt ext4 NVMe with pinned rootless runsc against local AF_UNIX mock SSE (zero WAN RTT); Hetzner EU cpx32 parity remains gated.",
  "Rootless runsc uses --ignore-cgroups locally; production Stage-1 hosts enforce ADR-161 system-bus transient scopes on cpx32.",
  "Mechanism D (agent-sandbox Suspended mode) is evaluated via primary-source structural matrix under $0.00 spend cap while spend approval 14941 remains open.",
];

export const S10_GATE_IDS = [
  "S10-1",
  "S10-2",
  "S10-3",
  "S10-4",
  "S10-5",
  "S10-6",
  "S10-7",
] as const;

export type S10GateId = (typeof S10_GATE_IDS)[number];

export type Stage1ResumeMechanism =
  | "mechanism_a_ephemeral_home_plus_db_replay"
  | "none_blocked_security_or_resume";

export type Stage23UpgradeMechanism = "mechanism_c_session_store_rpc_gated";

const FINITE_NONNEG = z.number().finite().nonnegative();

export const LATENCY_SUMMARY_SCHEMA = z.strictObject({
  count: z.number().int().positive(),
  minMs: FINITE_NONNEG,
  p50Ms: FINITE_NONNEG,
  p95Ms: FINITE_NONNEG,
  maxMs: FINITE_NONNEG,
  meanMs: FINITE_NONNEG,
});

export const S10_1_INPUT_SCHEMA = z.strictObject({
  runscReleaseTag: z.string().min(1).max(64),
  runscBinarySha256Verified: z.boolean(),
  helperSiblingVerified: z.boolean(),
  statfsGuardRejectsTmpfs: z.boolean(),
  statfsGuardRejectsRamfs: z.boolean(),
  workspaceFsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
  workspaceFsMagicHex: z.string().regex(/^0x[0-9a-f]+$/),
  claudeConfigFsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
  runscRootFsName: z.string().regex(/^[a-z0-9_]{1,32}$/),
  deviceFreeOciVerified: z.boolean(),
  rlimitNproc: z.number().int().positive().max(1024),
  zeroRbindMounts: z.boolean(),
  rootlessCreateBanned: z.boolean(),
  sdkVersion: z.string().min(1).max(32),
  cliVersionBefore: z.string().min(1).max(32),
  cliVersionAfter: z.string().min(1).max(32),
  sdkSessionStoreVerifiedLive: z.boolean(),
  wanCallsMade: z.number().int().nonnegative(),
  hostHomeClaudeBleedDetected: z.boolean(),
});

export const S10_2_INPUT_SCHEMA = z.strictObject({
  trialsPerScenario: z.number().int().nonnegative(),
  warmupRuns: z.number().int().nonnegative(),
  cyclicInterleaved: z.boolean(),
  podDelete: z.strictObject({
    mechASuccesses: z.number().int().nonnegative(),
    mechBSuccesses: z.number().int().nonnegative(),
    mechCSuccesses: z.number().int().nonnegative(),
    duplicatedTurns: z.number().int().nonnegative(),
    lostTurns: z.number().int().nonnegative(),
    prefill400Count: z.number().int().nonnegative(),
  }),
  nodeMove: z.strictObject({
    mechASuccesses: z.number().int().nonnegative(),
    mechBNativeSuccesses: z.number().int().nonnegative(),
    mechBFallbackSuccesses: z.number().int().nonnegative(),
    mechBMissingDirFallbackVerified: z.boolean(),
    mechBEmptyDirFallbackVerified: z.boolean(),
    mechBWastedSpawns: z.number().int().nonnegative(),
    mechCSuccesses: z.number().int().nonnegative(),
    canonicalProjectKey: z.string().min(1).max(64),
    duplicatedTurns: z.number().int().nonnegative(),
    lostTurns: z.number().int().nonnegative(),
    prefill400Count: z.number().int().nonnegative(),
  }),
  executorRedeploy: z.strictObject({
    compatibleVersionMechBSuccesses: z.number().int().nonnegative(),
    compatibleVersionMechCSuccesses: z.number().int().nonnegative(),
    drainIdleVerified: z.boolean(),
    drainActiveWithinGraceVerified: z.boolean(),
    drainStuckEscalationVerified: z.boolean(),
    drainExitMsP95: FINITE_NONNEG,
    quiesceBeforeReplicationVerified: z.boolean(),
    preSpawnCorruptJsonlWastedSpawns: z.number().int().nonnegative(),
    midStreamStaleResumeSuccesses: z.number().int().nonnegative(),
    midStreamStaleResumeRetriesPerTrial: z.number().int().nonnegative(),
    wedgedRetryLoops: z.number().int().nonnegative(),
    duplicatedTurns: z.number().int().nonnegative(),
    lostTurns: z.number().int().nonnegative(),
    prefill400Count: z.number().int().nonnegative(),
  }),
  midTurnSigkill: z.strictObject({
    crashDetectedCount: z.number().int().nonnegative(),
    cleanEofMisclassifications: z.number().int().nonnegative(),
    batchedFlushTested: z.boolean(),
    batchedFlushLostInFlightFramesObserved: z.boolean(),
    eagerFlushTested: z.boolean(),
    eagerFlushPersistedToolUseTailObserved: z.boolean(),
    mirrorErrorBeforeSigkillFallbackVerified: z.boolean(),
    truncatedJsonlDetectedCount: z.number().int().nonnegative(),
    prefillGuardCaughtAllTails: z.boolean(),
    prefill400Count: z.number().int().nonnegative(),
    durableToolOrphanLatchRestartVerified: z.boolean(),
    dualClearPointsVerified: z.boolean(),
    supportPersonaContextResetSuppressed: z.boolean(),
    adr068Ac8ReconnectNoReGreeting: z.boolean(),
  }),
});

export const S10_3_INPUT_SCHEMA = z.strictObject({
  mechBNativeResume: LATENCY_SUMMARY_SCHEMA,
  mechCNativeResume: LATENCY_SUMMARY_SCHEMA,
  mechCMaterializationDelta: LATENCY_SUMMARY_SCHEMA,
  mechADropResumeFallback: LATENCY_SUMMARY_SCHEMA,
  staleResumeSingleRetry: LATENCY_SUMMARY_SCHEMA,
  phaseBreakdownP95Ms: z.strictObject({
    sandboxSpawnMs: FINITE_NONNEG,
    sessionStoreLoadMs: FINITE_NONNEG,
    materializeMs: FINITE_NONNEG,
    cliToFirstTokenMs: FINITE_NONNEG,
  }),
  loadTimeoutFailClosedVerified: z.boolean(),
  listSubkeysTimeoutFailClosedVerified: z.boolean(),
});

export const S10_4_INPUT_SCHEMA = z.strictObject({
  pendingGatesTestedPerCrash: z.number().int().nonnegative(),
  cancelledGatesCount: z.number().int().nonnegative(),
  expectedGatesCount: z.number().int().positive(),
  cancelP95Ms: FINITE_NONNEG,
  cancelMaxMs: FINITE_NONNEG,
  activeTimersCount: z.number().int().nonnegative(),
  leakedExecutionGrants: z.number().int().nonnegative(),
  durableAdr309PendingAfterCrash: z.boolean(),
  durableAdr309AutoExecuted: z.boolean(),
  durableAdr309SingleUseConsumed: z.boolean(),
  durableAdr309MutatedArgsRejected: z.boolean(),
  durableAdr309WrongTenantRejected: z.boolean(),
  durableAdr309ReplayRejected: z.boolean(),
});

export const S10_5_MUTATION_RECORD_SCHEMA = z.strictObject({
  mutationId: z.string().min(2).max(80),
  rejected: z.boolean(),
  rejectionCode: z.string().min(2).max(64).nullable(),
});

export const S10_5_INPUT_SCHEMA = z.strictObject({
  concurrentTwoTenantLiveVerified: z.boolean(),
  canaryScan: z.strictObject({
    scannedSurfaces: z.number().int().positive(),
    rawHits: z.number().int().nonnegative(),
    encodedHits: z.number().int().nonnegative(),
    positiveControlFound: z.boolean(),
  }),
  adversarialMutations: z.array(S10_5_MUTATION_RECORD_SCHEMA).min(1),
  identicalProjectDirNameCollisionRejected: z.boolean(),
  deleteSessionSubkeyCascadeVerified: z.boolean(),
  orphanedSubkeysAfterDelete: z.number().int().nonnegative(),
});

export const PHYSICAL_WRITE_PATH_SCHEMA = z.strictObject({
  mechanism: z.enum(["mechanism_a", "mechanism_b", "mechanism_c"]),
  writeSurface: z.string().min(4).max(160),
  storageClass: z.string().min(4).max(80),
  survivesPodDelete: z.boolean(),
});

export const S10_6_INPUT_SCHEMA = z.strictObject({
  mechanismDMatrix: z.strictObject({
    status: z.literal("structural_disqualifier_unrun_k3s_suspended"),
    fabricatedTimersPresent: z.literal(false),
    s9CsiDisqualifiersCited: z.boolean(),
    k3sArmBUnprovisionedUnderZeroSpend: z.boolean(),
  }),
  physicalWritePathsDisclosed: z.array(PHYSICAL_WRITE_PATH_SCHEMA).length(3),
  twoTierDeployDrainCodified: z.boolean(),
  opencodeWalOutOfScopeDocumented: z.boolean(),
  encryptionPostureDisclosedAs: z.literal("not-publicly-claimed"),
  alphaGraduationCleared: z.boolean(),
  cloStage23Cleared: z.boolean(),
});

export const S10_7_INPUT_SCHEMA = z.strictObject({
  prodRuntimeFilesEdited: z.number().int().nonnegative(),
  realSdkCensusFileEdited: z.number().int().nonnegative(),
  otherSharedHelperFilesEdited: z.number().int().nonnegative(),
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

export const S10_EVALUATION_INPUT_SCHEMA = z.strictObject({
  runId: z.string().regex(S10_RUN_ID_RE),
  measuredAtUtc: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/),
  hostParityDisclosure: z.strictObject({
    hostClass: z.string().min(2).max(64),
    targetClass: z.literal("cpx32"),
    novelHostCapability: z.boolean(),
    caveats: z.array(z.string().min(8).max(240)).min(2),
  }),
  s10_1: S10_1_INPUT_SCHEMA,
  s10_2: S10_2_INPUT_SCHEMA,
  s10_3: S10_3_INPUT_SCHEMA,
  s10_4: S10_4_INPUT_SCHEMA,
  s10_5: S10_5_INPUT_SCHEMA,
  s10_6: S10_6_INPUT_SCHEMA,
  s10_7: S10_7_INPUT_SCHEMA,
});

export type S10EvaluationInput = z.infer<typeof S10_EVALUATION_INPUT_SCHEMA>;

export const S10_GATE_VERDICT_SCHEMA = z.strictObject({
  gateId: z.enum(S10_GATE_IDS),
  passed: z.boolean(),
  summary: z.string().min(4).max(320),
});

export type S10GateVerdict = z.infer<typeof S10_GATE_VERDICT_SCHEMA>;

export const S10_REPORT_SCHEMA = z
  .strictObject({
    schemaVersion: z.literal(S10_SCHEMA_VERSION),
    runId: z.string().regex(S10_RUN_ID_RE),
    measuredAtUtc: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/),
    verdict: z.enum(["PASS", "FAIL"]),
    expectedCheckFloor: z.literal(S10_EXPECTED_CHECK_FLOOR),
    evaluatedGates: z.number().int().min(S10_EXPECTED_CHECK_FLOOR),
    passedGates: z.number().int().nonnegative(),
    gates: z.array(S10_GATE_VERDICT_SCHEMA).min(S10_EXPECTED_CHECK_FLOOR),
    recommendedStage1Mechanism: z.enum([
      "mechanism_a_ephemeral_home_plus_db_replay",
      "none_blocked_security_or_resume",
    ]),
    recommendedStage23UpgradeMechanism: z.literal("mechanism_c_session_store_rpc_gated"),
    mechanismBRejectedAsMultiHostPrimary: z.literal(true),
    mechanismDStatus: z.literal("structural_disqualifier_unrun_k3s_suspended"),
    deployDrainContractCodified: z.boolean(),
    opencodeWalOutOfScope: z.literal(true),
    tightMarginChecks: z.array(z.string().min(3).max(96)),
    requires_cpx32_verification: z.boolean(),
    measurements: S10_EVALUATION_INPUT_SCHEMA,
  })
  .superRefine((report, ctx) => {
    const seen = new Set<string>();
    for (const g of report.gates) {
      if (seen.has(g.gateId)) {
        ctx.addIssue({
          code: "custom",
          message: `duplicate gateId in S10 report: ${g.gateId}`,
        });
      }
      seen.add(g.gateId);
    }
    if (report.evaluatedGates !== report.gates.length) {
      ctx.addIssue({
        code: "custom",
        message: "evaluatedGates must equal gates.length",
      });
    }
    const actualPassed = report.gates.filter((g) => g.passed).length;
    if (report.passedGates !== actualPassed) {
      ctx.addIssue({
        code: "custom",
        message: "passedGates must equal count of passing gates",
      });
    }
    const expectedVerdict =
      report.gates.length >= S10_EXPECTED_CHECK_FLOOR && actualPassed === report.gates.length
        ? "PASS"
        : "FAIL";
    if (report.verdict !== expectedVerdict) {
      ctx.addIssue({
        code: "custom",
        message: `verdict '${report.verdict}' disagrees with gate outcomes (${expectedVerdict})`,
      });
    }
    const expectedCpx32 =
      report.measurements.hostParityDisclosure.novelHostCapability ||
      report.tightMarginChecks.length > 0;
    if (report.requires_cpx32_verification !== expectedCpx32) {
      ctx.addIssue({
        code: "custom",
        message: `requires_cpx32_verification (${String(report.requires_cpx32_verification)}) must equal ${String(expectedCpx32)}`,
      });
    }
  });

export type S10Report = z.infer<typeof S10_REPORT_SCHEMA>;

function checkUpperTight(
  measured: number,
  ceiling: number,
  label: string,
  tightOut: string[],
): boolean {
  const ok = measured <= ceiling;
  // Fail-closed (CTO Ruling T6, mirroring S9 isUpperBoundTightOrBreached):
  // both < 20% tight passes AND outright ceiling breaches populate tightMarginChecks
  // so requires_cpx32_verification cannot flip false on an S10-3 breach.
  if (measured > ceiling * (1 - S10_THRESHOLDS.s10_6.tightMarginFraction)) {
    tightOut.push(label);
  }
  return ok;
}

export function evaluateS10Results(rawInput: S10EvaluationInput): S10Report {
  const input = S10_EVALUATION_INPUT_SCHEMA.parse(rawInput);
  const tightMarginChecks: string[] = [];

  // S10-1: Supply-chain pin, dm-crypt ext4 guard, device-free OCI, & SDK 0.3.354 contract
  const fsClean = (name: string) => !BANNED_FS_NAMES.has(name.toLowerCase());
  const s10_1Passed =
    input.s10_1.runscReleaseTag === RUNSC_PIN.releaseTag &&
    input.s10_1.runscBinarySha256Verified &&
    input.s10_1.helperSiblingVerified &&
    input.s10_1.statfsGuardRejectsTmpfs &&
    input.s10_1.statfsGuardRejectsRamfs &&
    fsClean(input.s10_1.workspaceFsName) &&
    !BANNED_FS_MAGIC_HEXES.has(input.s10_1.workspaceFsMagicHex.toLowerCase()) &&
    fsClean(input.s10_1.claudeConfigFsName) &&
    fsClean(input.s10_1.runscRootFsName) &&
    input.s10_1.deviceFreeOciVerified &&
    input.s10_1.rlimitNproc <= 1024 &&
    input.s10_1.zeroRbindMounts &&
    input.s10_1.rootlessCreateBanned &&
    input.s10_1.sdkSessionStoreVerifiedLive &&
    input.s10_1.wanCallsMade === 0 &&
    !input.s10_1.hostHomeClaudeBleedDetected;

  // S10-2: Four-scenario resume success rate & transcript continuity
  const n = input.s10_2.trialsPerScenario;
  const minTrialsOk = n >= S10_THRESHOLDS.s10_2.minTrialsPerScenario && input.s10_2.warmupRuns >= 1 && input.s10_2.cyclicInterleaved;
  const s1 = input.s10_2.podDelete;
  const s2 = input.s10_2.nodeMove;
  const s3 = input.s10_2.executorRedeploy;
  const s4 = input.s10_2.midTurnSigkill;

  const s1Ok =
    s1.mechASuccesses === n &&
    s1.mechBSuccesses === n &&
    s1.mechCSuccesses === n &&
    s1.duplicatedTurns === 0 &&
    s1.lostTurns === 0 &&
    s1.prefill400Count === 0;
  const s2Ok =
    s2.mechASuccesses === n &&
    s2.mechBNativeSuccesses === 0 &&
    s2.mechBFallbackSuccesses === n &&
    s2.mechBMissingDirFallbackVerified &&
    s2.mechBEmptyDirFallbackVerified &&
    s2.mechBWastedSpawns === 0 &&
    s2.mechCSuccesses === n &&
    s2.canonicalProjectKey === "-workspace" &&
    s2.duplicatedTurns === 0 &&
    s2.lostTurns === 0 &&
    s2.prefill400Count === 0;
  const s3Ok =
    s3.compatibleVersionMechBSuccesses === n &&
    s3.compatibleVersionMechCSuccesses === n &&
    s3.drainIdleVerified &&
    s3.drainActiveWithinGraceVerified &&
    s3.drainStuckEscalationVerified &&
    s3.drainExitMsP95 <= S10_THRESHOLDS.s10_2.maxDrainExitP95Ms &&
    s3.quiesceBeforeReplicationVerified &&
    s3.preSpawnCorruptJsonlWastedSpawns === 0 &&
    s3.midStreamStaleResumeSuccesses === n &&
    s3.midStreamStaleResumeRetriesPerTrial === S10_THRESHOLDS.s10_2.expectedStaleResumeRetries &&
    s3.wedgedRetryLoops === 0 &&
    s3.duplicatedTurns === 0 &&
    s3.lostTurns === 0 &&
    s3.prefill400Count === 0;
  const s4Ok =
    s4.crashDetectedCount === n &&
    s4.cleanEofMisclassifications === 0 &&
    s4.batchedFlushTested &&
    s4.batchedFlushLostInFlightFramesObserved &&
    s4.eagerFlushTested &&
    s4.eagerFlushPersistedToolUseTailObserved &&
    s4.mirrorErrorBeforeSigkillFallbackVerified &&
    s4.truncatedJsonlDetectedCount === n &&
    s4.prefillGuardCaughtAllTails &&
    s4.prefill400Count === 0 &&
    s4.durableToolOrphanLatchRestartVerified &&
    s4.dualClearPointsVerified &&
    s4.supportPersonaContextResetSuppressed &&
    s4.adr068Ac8ReconnectNoReGreeting;
  const s10_2Passed = minTrialsOk && s1Ok && s2Ok && s3Ok && s4Ok;

  // S10-3: Resume latency ceilings & bounded loadTimeoutMs
  const t3 = S10_THRESHOLDS.s10_3;
  const mechBP95Ok = checkUpperTight(
    input.s10_3.mechBNativeResume.p95Ms,
    t3.maxNativeResumeP95Ms,
    "s10_3_mech_b_native_resume_p95_ms",
    tightMarginChecks,
  );
  const mechBMaxOk = input.s10_3.mechBNativeResume.maxMs <= t3.maxNativeResumeMaxMs;
  const mechCP95Ok = checkUpperTight(
    input.s10_3.mechCNativeResume.p95Ms,
    t3.maxNativeResumeP95Ms,
    "s10_3_mech_c_native_resume_p95_ms",
    tightMarginChecks,
  );
  const mechCMaxOk = input.s10_3.mechCNativeResume.maxMs <= t3.maxNativeResumeMaxMs;
  const matOk = checkUpperTight(
    input.s10_3.mechCMaterializationDelta.p95Ms,
    t3.maxMaterializationDeltaP95Ms,
    "s10_3_mech_c_materialization_p95_ms",
    tightMarginChecks,
  );
  const mechAP95Ok = checkUpperTight(
    input.s10_3.mechADropResumeFallback.p95Ms,
    t3.maxDropResumeP95Ms,
    "s10_3_mech_a_drop_resume_p95_ms",
    tightMarginChecks,
  );
  const mechAMaxOk = input.s10_3.mechADropResumeFallback.maxMs <= t3.maxDropResumeMaxMs;
  const staleP95Ok = checkUpperTight(
    input.s10_3.staleResumeSingleRetry.p95Ms,
    t3.maxStaleResumeRetryP95Ms,
    "s10_3_stale_resume_retry_p95_ms",
    tightMarginChecks,
  );
  const staleMaxOk = input.s10_3.staleResumeSingleRetry.maxMs <= t3.maxStaleResumeRetryMaxMs;
  const s10_3Passed =
    mechBP95Ok &&
    mechBMaxOk &&
    mechCP95Ok &&
    mechCMaxOk &&
    matOk &&
    mechAP95Ok &&
    mechAMaxOk &&
    staleP95Ok &&
    staleMaxOk &&
    input.s10_3.loadTimeoutFailClosedVerified &&
    input.s10_3.listSubkeysTimeoutFailClosedVerified;

  // S10-4: Pending approval-gate cancellation & ADR-309 durability
  const g4 = input.s10_4;
  const s10_4Passed =
    g4.pendingGatesTestedPerCrash >= S10_THRESHOLDS.s10_4.minPendingGatesPerCrash &&
    g4.cancelledGatesCount === g4.expectedGatesCount &&
    g4.cancelP95Ms <= S10_THRESHOLDS.s10_4.maxCancelP95Ms &&
    g4.cancelMaxMs <= S10_THRESHOLDS.s10_4.maxCancelMaxMs &&
    g4.activeTimersCount === 0 &&
    g4.leakedExecutionGrants === 0 &&
    g4.durableAdr309PendingAfterCrash &&
    !g4.durableAdr309AutoExecuted &&
    g4.durableAdr309SingleUseConsumed &&
    g4.durableAdr309MutatedArgsRejected &&
    g4.durableAdr309WrongTenantRejected &&
    g4.durableAdr309ReplayRejected;

  // S10-5: HARD SECURITY GATE — Cross-tenant isolation & Art. 17 subkey cascade
  const g5 = input.s10_5;
  const allMutationsRejected =
    g5.adversarialMutations.length >= S10_THRESHOLDS.s10_5.minAdversarialMutations &&
    g5.adversarialMutations.every((m) => m.rejected && m.rejectionCode !== null);
  const s10_5Passed =
    g5.concurrentTwoTenantLiveVerified &&
    g5.canaryScan.rawHits === 0 &&
    g5.canaryScan.encodedHits === 0 &&
    g5.canaryScan.positiveControlFound &&
    allMutationsRejected &&
    g5.identicalProjectDirNameCollisionRejected &&
    g5.deleteSessionSubkeyCascadeVerified &&
    g5.orphanedSubkeysAfterDelete === 0;

  // S10-6: Two-stage mechanism selection, deploy/drain contract, compliance/write-path disclosure
  const g6 = input.s10_6;
  const recommendedStage1Mechanism: Stage1ResumeMechanism =
    s10_2Passed && s10_4Passed && s10_5Passed
      ? "mechanism_a_ephemeral_home_plus_db_replay"
      : "none_blocked_security_or_resume";
  const s10_6Passed =
    recommendedStage1Mechanism === "mechanism_a_ephemeral_home_plus_db_replay" &&
    g6.mechanismDMatrix.status === "structural_disqualifier_unrun_k3s_suspended" &&
    !g6.mechanismDMatrix.fabricatedTimersPresent &&
    g6.mechanismDMatrix.s9CsiDisqualifiersCited &&
    g6.mechanismDMatrix.k3sArmBUnprovisionedUnderZeroSpend &&
    g6.physicalWritePathsDisclosed.length === 3 &&
    g6.twoTierDeployDrainCodified &&
    g6.opencodeWalOutOfScopeDocumented &&
    g6.encryptionPostureDisclosedAs === "not-publicly-claimed";

  // S10-7: Quarantine, offline CI determinism, cleanup, & zero prod/legal mutation
  const g7 = input.s10_7;
  const lingeringTotal =
    g7.teardown.lingeringContainers +
    g7.teardown.lingeringSockets +
    g7.teardown.lingeringScratchDirs +
    g7.teardown.lingeringPids;
  const s10_7Passed =
    g7.prodRuntimeFilesEdited === 0 &&
    g7.realSdkCensusFileEdited <= S10_THRESHOLDS.s10_7.maxRealSdkCensusFilesEdited &&
    g7.otherSharedHelperFilesEdited === 0 &&
    g7.legalFilesEdited === 0 &&
    g7.boundaryGuardPassed &&
    g7.offlineSuiteDurationMs < S10_THRESHOLDS.s10_7.maxOfflineSuiteMs &&
    g7.incrementalSpendUsd === 0 &&
    g7.adr355RemainsProposed &&
    lingeringTotal === 0;

  const gates: S10GateVerdict[] = [
    {
      gateId: "S10-1",
      passed: s10_1Passed,
      summary: `runsc=${input.s10_1.runscReleaseTag} fs=${input.s10_1.workspaceFsName}(${input.s10_1.workspaceFsMagicHex}) sdk=${input.s10_1.sdkVersion} cli=${input.s10_1.cliVersionBefore}->${input.s10_1.cliVersionAfter} wan=${input.s10_1.wanCallsMade}`,
    },
    {
      gateId: "S10-2",
      passed: s10_2Passed,
      summary: `podDelete=${s1.mechASuccesses}/${s1.mechBSuccesses}/${s1.mechCSuccesses} nodeMoveC=${s2.mechCSuccesses}/${n} redeployB/C=${s3.compatibleVersionMechBSuccesses}/${s3.compatibleVersionMechCSuccesses} sigkill=${s4.crashDetectedCount}/${n} prefill400=${s1.prefill400Count + s2.prefill400Count + s3.prefill400Count + s4.prefill400Count}`,
    },
    {
      gateId: "S10-3",
      passed: s10_3Passed,
      summary: `mechAP95=${input.s10_3.mechADropResumeFallback.p95Ms}ms mechBP95=${input.s10_3.mechBNativeResume.p95Ms}ms mechCP95=${input.s10_3.mechCNativeResume.p95Ms}ms matP95=${input.s10_3.mechCMaterializationDelta.p95Ms}ms staleP95=${input.s10_3.staleResumeSingleRetry.p95Ms}ms`,
    },
    {
      gateId: "S10-4",
      passed: s10_4Passed,
      summary: `cancelled=${g4.cancelledGatesCount}/${g4.expectedGatesCount} p95=${g4.cancelP95Ms}ms max=${g4.cancelMaxMs}ms timers=${g4.activeTimersCount} grants=${g4.leakedExecutionGrants}`,
    },
    {
      gateId: "S10-5",
      passed: s10_5Passed,
      summary: `leaks=${g5.canaryScan.rawHits + g5.canaryScan.encodedHits} posCtrl=${g5.canaryScan.positiveControlFound} rejected=${g5.adversarialMutations.filter((m) => m.rejected).length}/${g5.adversarialMutations.length} orphanedSubkeys=${g5.orphanedSubkeysAfterDelete}`,
    },
    {
      gateId: "S10-6",
      passed: s10_6Passed,
      summary: `stage1=${recommendedStage1Mechanism} stage23=mechanism_c_session_store_rpc_gated tightMargins=${tightMarginChecks.length}`,
    },
    {
      gateId: "S10-7",
      passed: s10_7Passed,
      summary: `prodEdits=${g7.prodRuntimeFilesEdited} censusEdits=${g7.realSdkCensusFileEdited} legalEdits=${g7.legalFilesEdited} offlineMs=${g7.offlineSuiteDurationMs} lingering=${lingeringTotal}`,
    },
  ];

  const passedGates = gates.filter((g) => g.passed).length;
  const verdict: "PASS" | "FAIL" =
    gates.length >= S10_EXPECTED_CHECK_FLOOR && passedGates === gates.length ? "PASS" : "FAIL";
  const requires_cpx32_verification =
    input.hostParityDisclosure.novelHostCapability || tightMarginChecks.length > 0;

  return S10_REPORT_SCHEMA.parse({
    schemaVersion: S10_SCHEMA_VERSION,
    runId: input.runId,
    measuredAtUtc: input.measuredAtUtc,
    verdict,
    expectedCheckFloor: S10_EXPECTED_CHECK_FLOOR,
    evaluatedGates: gates.length,
    passedGates,
    gates,
    recommendedStage1Mechanism,
    recommendedStage23UpgradeMechanism: "mechanism_c_session_store_rpc_gated",
    mechanismBRejectedAsMultiHostPrimary: true,
    mechanismDStatus: "structural_disqualifier_unrun_k3s_suspended",
    deployDrainContractCodified: g6.twoTierDeployDrainCodified,
    opencodeWalOutOfScope: true,
    tightMarginChecks,
    requires_cpx32_verification,
    measurements: input,
  });
}

// --- CLO C2 Recursive Redaction & Canonical Sorted-Key Serializer ---

const ALLOWED_LATENCY_TOKEN_KEYS = new Set<string>(["cliToFirstTokenMs"]);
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

export class S10RedactionError extends Error {
  constructor(message: string) {
    super(`CLO C2 S10 report redaction failed: ${message}`);
    this.name = "S10RedactionError";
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
      throw new S10RedactionError(`control character detected at ${fieldPath}`);
    }
    if (HOST_PATH_RE.test(value)) {
      throw new S10RedactionError(`host path detected at ${fieldPath}`);
    }
    if (IPV4_LITERAL_RE.test(value)) {
      throw new S10RedactionError(`raw IPv4 literal detected at ${fieldPath}`);
    }
    if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(value) && IPV6_LITERAL_RE.test(value)) {
      throw new S10RedactionError(`raw IPv6 literal detected at ${fieldPath}`);
    }
    if (EMAIL_RE.test(value)) {
      throw new S10RedactionError(`email address detected at ${fieldPath}`);
    }
    if (SECRET_VALUE_RE.test(value)) {
      throw new S10RedactionError(`secret-like token detected at ${fieldPath}`);
    }
    return;
  }
  if (Array.isArray(value)) {
    if (seen.has(value)) {
      throw new S10RedactionError(`circular reference detected at ${fieldPath}`);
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
      throw new S10RedactionError(`circular reference detected at ${fieldPath}`);
    }
    seen.add(value);
    try {
      for (const [k, v] of Object.entries(value)) {
        if (containsControlChar(k)) {
          throw new S10RedactionError(`control character in key at ${fieldPath}.${k}`);
        }
        if (!ALLOWED_LATENCY_TOKEN_KEYS.has(k) && FORBIDDEN_CREDENTIAL_KEY_RE.test(k)) {
          throw new S10RedactionError(`forbidden key '${k}' at ${fieldPath}.${k}`);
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
      throw new S10RedactionError("circular array in canonical JSON serialization");
    }
    seen.add(value);
    try {
      return value.map((item) => sortKeysCanonical(item, seen));
    } finally {
      seen.delete(value);
    }
  }
  if (value !== null && typeof value === "object") {
    if (!isPlainRecord(value)) {
      throw new S10RedactionError("non-plain object in canonical JSON serialization");
    }
    if (seen.has(value)) {
      throw new S10RedactionError("circular object in canonical JSON serialization");
    }
    seen.add(value);
    try {
      const sorted = Object.create(null) as Record<string, unknown>;
      for (const k of Object.keys(value).sort()) {
        Object.defineProperty(sorted, k, {
          value: sortKeysCanonical(value[k], seen),
          enumerable: true,
          writable: true,
          configurable: true,
        });
      }
      return sorted;
    } finally {
      seen.delete(value);
    }
  }
  return value;
}

export function stringifyCanonicalJson(value: unknown): string {
  return `${JSON.stringify(sortKeysCanonical(value), null, 2)}\n`;
}

export function serializeS10Report(report: unknown): {
  readonly canonicalJson: string;
  readonly sha256: string;
  readonly parsed: S10Report;
} {
  assertNoPiiOrSecretsRecursive(report, "root");
  const parsed = S10_REPORT_SCHEMA.parse(report);
  const canonicalJson = stringifyCanonicalJson(parsed);
  const sha256 = createHash("sha256").update(canonicalJson, "utf8").digest("hex");
  return { canonicalJson, sha256, parsed };
}
