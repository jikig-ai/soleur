/**
 * Gate 1 Ask #4: Deterministic Worst-Case 3-Retry Metered Cloudflare COGS Calculator.
 *
 * Uses verified 2026/2027 published Cloudflare Workers Paid rates:
 * - Workers Paid base: $5.00/mo account-wide
 * - Workflows: 500k steps/mo included ($0.80/100k overage), shared 10M req ($0.30/M) &
 *   30M CPU-ms ($0.02/M) pool, 1 GB-mo state ($0.20/GB-mo, 7d retention), $0 wait CPU
 * - Durable Objects (SQLite, jurisdiction: "eu"): 1M req ($0.15/M), 400k GB-s ($12.50/M),
 *   5 GB SQLite storage ($0.20/GB-mo), 25B rowsRead ($0.001/M), 50M rowsWritten ($1.00/M)
 * - Queues (EU): 1M ops/mo ($0.40/M), 64 KB billing chunks, 128,000 byte hard limit, $0 egress
 * - R2 (EU): 10 GB-mo included ($0.0185/GB-mo 2027 Standard rate, $0 EU surcharge, $0 egress,
 *   90d TTL = 3x monthly steady-state storage), 1M Class A ($4.50/M), 10M Class B ($0.36/M), $0 deletes
 */

export const CLOUDFLARE_PRICING_2027 = {
  workersPaidBaseUsdPerMonth: 5.0,
  workflowStepsIncluded: 500_000,
  workflowStepsOverageUsdPer100k: 0.8,
  workerRequestsIncluded: 10_000_000,
  workerRequestsOverageUsdPerMillion: 0.3,
  workerCpuMsIncluded: 30_000_000,
  workerCpuMsOverageUsdPerMillion: 0.02,
  workflowStateIncludedGbMonth: 1,
  workflowStateOverageUsdPerGbMonth: 0.2,
  doRequestsIncluded: 1_000_000,
  doRequestsOverageUsdPerMillion: 0.15,
  doGbSecondsIncluded: 400_000,
  doGbSecondsOverageUsdPerMillion: 12.5,
  doSqliteIncludedGb: 5,
  doSqliteOverageUsdPerGbMonth: 0.2,
  doRowsReadIncluded: 25_000_000_000,
  doRowsReadOverageUsdPerMillion: 0.001,
  doRowsWrittenIncluded: 50_000_000,
  doRowsWrittenOverageUsdPerMillion: 1.0,
  queuesOpsIncluded: 1_000_000,
  queuesOpsOverageUsdPerMillion: 0.4,
  queuesChunkBytes: 65_536,
  queuesEnvelopeOverheadBytes: 100,
  queuesHardMessageBytes: 128_000,
  r2StorageIncludedGbMonth: 10,
  r2StorageUsdPerGbMonth: 0.0185,
  r2ClassAIncluded: 1_000_000,
  r2ClassAOverageUsdPerMillion: 4.5,
  r2ClassBIncluded: 10_000_000,
  r2ClassBOverageUsdPerMillion: 0.36,
} as const;

/** Estimated 3-node Hetzner EU Restate HA baseline floor (3x CX33/CPX22 + backups/LB). */
export const RESTATE_HETZNER_EU_MONTHLY_FLOOR_USD = 32.85;

/** G4a hard ceiling: unsubsidized marginal substrate COGS must stay <= 2.0% of revenue. */
export const G4A_MAX_MARGINAL_SUBSTRATE_COGS_PCT = 2.0;

/** DO hibernation trap threshold: > 10,000 GB-s per DO per month flags un-hibernated pinning. */
export const DO_HIBERNATION_TRAP_GB_SECONDS_PER_DO = 10_000;

const DO_MEMORY_GB = 0.128;
const SECONDS_PER_MONTH_30D = 30 * 24 * 60 * 60;

export interface StormRunProfile {
  readonly workflowStepsPerRun: number;
  readonly workerRequestsPerRun: number;
  readonly workerCpuMsPerRun: number;
  readonly workflowStateGbMonthPerRun: number;
  readonly doRequestsPerRun: number;
  readonly doActiveMsPerRequest: number;
  readonly doSqliteGbMonthPerRun: number;
  readonly doRowsReadPerRun: number;
  readonly doRowsWrittenPerRun: number;
  readonly queueMessagesPerRun: number;
  readonly queuePayloadBytes: number;
  readonly queueRetriesPerMessage: number;
  readonly r2ClassAOpsPerRun: number;
  readonly r2ClassBOpsPerRun: number;
  readonly r2ForensicTranscriptMb30dPerRun: number;
  readonly r2StructuredEvidenceMb90dPerRun: number;
  readonly compoundingExtraQueueMessagesPerRun: number;
  readonly compoundingExtraR2ClassAPerRun: number;
  readonly compoundingExtraR2ClassBPerRun: number;
  readonly compoundingExtraR2EvidenceMb90dPerRun: number;
}

/** Worst-case 3-retry storm run profile defined in Gate 1 plan §Test Scenarios. */
export const WORST_CASE_3_RETRY_RUN_PROFILE: StormRunProfile = {
  workflowStepsPerRun: 100,
  workerRequestsPerRun: 25,
  workerCpuMsPerRun: 150,
  workflowStateGbMonthPerRun: 0.0005,
  doRequestsPerRun: 100,
  doActiveMsPerRequest: 5,
  doSqliteGbMonthPerRun: 0.00001,
  doRowsReadPerRun: 500,
  doRowsWrittenPerRun: 200,
  queueMessagesPerRun: 5,
  queuePayloadBytes: 4_096,
  queueRetriesPerMessage: 3,
  r2ClassAOpsPerRun: 20,
  r2ClassBOpsPerRun: 40,
  r2ForensicTranscriptMb30dPerRun: 8,
  r2StructuredEvidenceMb90dPerRun: 2,
  compoundingExtraQueueMessagesPerRun: 1,
  compoundingExtraR2ClassAPerRun: 2,
  compoundingExtraR2ClassBPerRun: 4,
  compoundingExtraR2EvidenceMb90dPerRun: 0.1,
};

export interface QueueChunkEvaluation {
  readonly payloadBytes: number;
  readonly chunks: number;
  readonly opsPerMessage: number;
  readonly chunkMultiplierBreach: boolean;
  readonly hardLimitExceeded: boolean;
}

/**
 * Evaluates Cloudflare Queues 64 KB billing chunk multiplier (`chunks * (3 + retries)`)
 * and the 128,000-byte hard ceiling.
 */
export function evaluateQueueChunkTrap(
  payloadBytes: number,
  retries: number,
): QueueChunkEvaluation {
  const effectiveBytes = payloadBytes + CLOUDFLARE_PRICING_2027.queuesEnvelopeOverheadBytes;
  const chunks = Math.max(1, Math.ceil(effectiveBytes / CLOUDFLARE_PRICING_2027.queuesChunkBytes));
  const opsPerMessage = chunks * (3 + Math.max(0, retries));
  return {
    payloadBytes,
    chunks,
    opsPerMessage,
    chunkMultiplierBreach: chunks > 1,
    hardLimitExceeded: effectiveBytes > CLOUDFLARE_PRICING_2027.queuesHardMessageBytes,
  };
}

export interface DoHibernationEvaluation {
  readonly activePinnedDos: number;
  readonly hibernating: boolean;
  readonly gbSecondsPerDoPerMonth: number;
  readonly fleetGbSecondsPerMonth: number;
  readonly hibernationBreach: boolean;
}

/**
 * Evaluates the Durable Objects hibernation billing trap: a pinned non-hibernating
 * 128 MB DO burns `0.128 * 2,592,000 = 331,776 GB-s/mo` (well above the 10k trap threshold),
 * whereas a hibernating DO burns only active request ms (`<100 GB-s/mo`).
 */
export function evaluateDoHibernationTrap(input: {
  readonly activePinnedDos: number;
  readonly hibernating: boolean;
  readonly activeMsPerRequest?: number;
  readonly requestsPerDoPerMonth?: number;
}): DoHibernationEvaluation {
  const gbSecondsPerDoPerMonth = input.hibernating
    ? ((input.requestsPerDoPerMonth ?? 10_000) * ((input.activeMsPerRequest ?? 5) / 1000)) * DO_MEMORY_GB
    : SECONDS_PER_MONTH_30D * DO_MEMORY_GB;
  const fleetGbSecondsPerMonth = gbSecondsPerDoPerMonth * Math.max(1, input.activePinnedDos);
  return {
    activePinnedDos: input.activePinnedDos,
    hibernating: input.hibernating,
    gbSecondsPerDoPerMonth,
    fleetGbSecondsPerMonth,
    hibernationBreach: gbSecondsPerDoPerMonth > DO_HIBERNATION_TRAP_GB_SECONDS_PER_DO,
  };
}

export interface MeteredCogsInput {
  readonly tenantCount: number;
  readonly stormRunsPerTenantPerMonth: number;
  readonly tierRevenueUsdPerTenant: number;
  readonly profile: StormRunProfile;
  readonly includePlatformCompounding: boolean;
  readonly waitingApprovalHoursPerRun: number;
}

export interface MeteredCogsBreakdown {
  readonly workflowsUsdPerTenant: number;
  readonly durableObjectsUsdPerTenant: number;
  readonly queuesUsdPerTenant: number;
  readonly r2UsdPerTenant: number;
}

export interface MeteredCogsReport {
  readonly tenantCount: number;
  readonly stormRunsPerTenantPerMonth: number;
  readonly tierRevenueUsdPerTenant: number;
  readonly r2SteadyState90dMultiplier: 3;
  readonly waitingApprovalDeltaUsd: 0;
  readonly marginalSubstrateCogsUsdPerTenant: number;
  readonly marginalSubstrateCogsPct: number;
  readonly g4aPass: boolean;
  readonly amortizedFleetTotalUsd: number;
  readonly amortizedSubstrateCogsUsdPerTenant: number;
  readonly amortizedSubstrateCogsPct: number;
  readonly marginalBreakdown: MeteredCogsBreakdown;
  readonly queueTrap: QueueChunkEvaluation;
  readonly hibernationTrap: DoHibernationEvaluation;
}

/**
 * Computes both:
 * - **G4a (Unsubsidized Marginal):** prices every metered unit at published overage rate
 *   with zero free-tier subsidy (valid at arbitrary scale `N >= 1`).
 * - **G4b (Actual Billed Amortized):** `$5/mo` Workers Paid base plus account-wide overages
 *   above included monthly quotas, divided by `tenantCount`.
 */
export function calculateMeteredCogs(input: MeteredCogsInput): MeteredCogsReport {
  if (!Number.isFinite(input.tierRevenueUsdPerTenant) || input.tierRevenueUsdPerTenant <= 0) {
    throw new RangeError("tierRevenueUsdPerTenant must be a finite positive number");
  }
  if (!Number.isFinite(input.tenantCount) || input.tenantCount < 1) {
    throw new RangeError("tenantCount must be a finite number >= 1");
  }
  if (!Number.isFinite(input.stormRunsPerTenantPerMonth) || input.stormRunsPerTenantPerMonth < 0) {
    throw new RangeError("stormRunsPerTenantPerMonth must be a finite non-negative number");
  }
  const n = Math.max(1, Math.floor(input.tenantCount));
  const runsPerTenant = Math.max(0, input.stormRunsPerTenantPerMonth);
  const p = input.profile;
  const compMul = input.includePlatformCompounding ? 1 : 0;

  const queueTrap = evaluateQueueChunkTrap(p.queuePayloadBytes, p.queueRetriesPerMessage);
  const queueMessagesPerRun = p.queueMessagesPerRun + compMul * p.compoundingExtraQueueMessagesPerRun;
  const queueOpsPerRun = queueMessagesPerRun * queueTrap.opsPerMessage;

  const doGbSecondsPerRun = p.doRequestsPerRun * (p.doActiveMsPerRequest / 1000) * DO_MEMORY_GB;
  const r2ClassAPerRun = p.r2ClassAOpsPerRun + compMul * p.compoundingExtraR2ClassAPerRun;
  const r2ClassBPerRun = p.r2ClassBOpsPerRun + compMul * p.compoundingExtraR2ClassBPerRun;

  // 30d TTL = 1x monthly steady-state; 90d TTL = 3x monthly steady-state storage!
  const r2SteadyState90dMultiplier = 3 as const;
  const r2EvidenceMb90dPerRun =
    p.r2StructuredEvidenceMb90dPerRun + compMul * p.compoundingExtraR2EvidenceMb90dPerRun;
  const r2GbMonthPerRun =
    (p.r2ForensicTranscriptMb30dPerRun + r2EvidenceMb90dPerRun * r2SteadyState90dMultiplier) / 1000;

  // Per-tenant monthly usage volumes
  const stepsPerTenant = runsPerTenant * p.workflowStepsPerRun;
  const reqsPerTenant = runsPerTenant * p.workerRequestsPerRun;
  const cpuMsPerTenant = runsPerTenant * p.workerCpuMsPerRun;
  const wfStateGbPerTenant = runsPerTenant * p.workflowStateGbMonthPerRun;
  const doReqsPerTenant = runsPerTenant * p.doRequestsPerRun;
  const doGbSecPerTenant = runsPerTenant * doGbSecondsPerRun;
  const doSqliteGbPerTenant = runsPerTenant * p.doSqliteGbMonthPerRun;
  const doRowsReadPerTenant = runsPerTenant * p.doRowsReadPerRun;
  const doRowsWrittenPerTenant = runsPerTenant * p.doRowsWrittenPerRun;
  const queueOpsPerTenant = runsPerTenant * queueOpsPerRun;
  const r2GbPerTenant = runsPerTenant * r2GbMonthPerRun;
  const r2ClassAPerTenant = runsPerTenant * r2ClassAPerRun;
  const r2ClassBPerTenant = runsPerTenant * r2ClassBPerRun;

  // 1. G4a: Unsubsidized marginal substrate cost per tenant
  const workflowsUsdPerTenant =
    (stepsPerTenant / 100_000) * CLOUDFLARE_PRICING_2027.workflowStepsOverageUsdPer100k +
    (reqsPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.workerRequestsOverageUsdPerMillion +
    (cpuMsPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.workerCpuMsOverageUsdPerMillion +
    wfStateGbPerTenant * CLOUDFLARE_PRICING_2027.workflowStateOverageUsdPerGbMonth;

  const durableObjectsUsdPerTenant =
    (doReqsPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.doRequestsOverageUsdPerMillion +
    (doGbSecPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.doGbSecondsOverageUsdPerMillion +
    doSqliteGbPerTenant * CLOUDFLARE_PRICING_2027.doSqliteOverageUsdPerGbMonth +
    (doRowsReadPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.doRowsReadOverageUsdPerMillion +
    (doRowsWrittenPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.doRowsWrittenOverageUsdPerMillion;

  const queuesUsdPerTenant =
    (queueOpsPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.queuesOpsOverageUsdPerMillion;

  const r2UsdPerTenant =
    r2GbPerTenant * CLOUDFLARE_PRICING_2027.r2StorageUsdPerGbMonth +
    (r2ClassAPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.r2ClassAOverageUsdPerMillion +
    (r2ClassBPerTenant / 1_000_000) * CLOUDFLARE_PRICING_2027.r2ClassBOverageUsdPerMillion;

  const marginalSubstrateCogsUsdPerTenant =
    workflowsUsdPerTenant + durableObjectsUsdPerTenant + queuesUsdPerTenant + r2UsdPerTenant;
  const marginalSubstrateCogsPct =
    (marginalSubstrateCogsUsdPerTenant / input.tierRevenueUsdPerTenant) * 100;

  // 2. G4b: Actual billed account-wide amortized cost across N tenants (base + overages)
  const overage = (fleetTotal: number, included: number): number => Math.max(0, fleetTotal - included);
  const fleetOverageUsd =
    (overage(stepsPerTenant * n, CLOUDFLARE_PRICING_2027.workflowStepsIncluded) / 100_000) *
      CLOUDFLARE_PRICING_2027.workflowStepsOverageUsdPer100k +
    (overage(reqsPerTenant * n, CLOUDFLARE_PRICING_2027.workerRequestsIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.workerRequestsOverageUsdPerMillion +
    (overage(cpuMsPerTenant * n, CLOUDFLARE_PRICING_2027.workerCpuMsIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.workerCpuMsOverageUsdPerMillion +
    overage(wfStateGbPerTenant * n, CLOUDFLARE_PRICING_2027.workflowStateIncludedGbMonth) *
      CLOUDFLARE_PRICING_2027.workflowStateOverageUsdPerGbMonth +
    (overage(doReqsPerTenant * n, CLOUDFLARE_PRICING_2027.doRequestsIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.doRequestsOverageUsdPerMillion +
    (overage(doGbSecPerTenant * n, CLOUDFLARE_PRICING_2027.doGbSecondsIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.doGbSecondsOverageUsdPerMillion +
    overage(doSqliteGbPerTenant * n, CLOUDFLARE_PRICING_2027.doSqliteIncludedGb) *
      CLOUDFLARE_PRICING_2027.doSqliteOverageUsdPerGbMonth +
    (overage(doRowsReadPerTenant * n, CLOUDFLARE_PRICING_2027.doRowsReadIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.doRowsReadOverageUsdPerMillion +
    (overage(doRowsWrittenPerTenant * n, CLOUDFLARE_PRICING_2027.doRowsWrittenIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.doRowsWrittenOverageUsdPerMillion +
    (overage(queueOpsPerTenant * n, CLOUDFLARE_PRICING_2027.queuesOpsIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.queuesOpsOverageUsdPerMillion +
    overage(r2GbPerTenant * n, CLOUDFLARE_PRICING_2027.r2StorageIncludedGbMonth) *
      CLOUDFLARE_PRICING_2027.r2StorageUsdPerGbMonth +
    (overage(r2ClassAPerTenant * n, CLOUDFLARE_PRICING_2027.r2ClassAIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.r2ClassAOverageUsdPerMillion +
    (overage(r2ClassBPerTenant * n, CLOUDFLARE_PRICING_2027.r2ClassBIncluded) / 1_000_000) *
      CLOUDFLARE_PRICING_2027.r2ClassBOverageUsdPerMillion;

  const amortizedFleetTotalUsd = CLOUDFLARE_PRICING_2027.workersPaidBaseUsdPerMonth + fleetOverageUsd;
  const amortizedSubstrateCogsUsdPerTenant = amortizedFleetTotalUsd / n;
  const amortizedSubstrateCogsPct =
    (amortizedSubstrateCogsUsdPerTenant / input.tierRevenueUsdPerTenant) * 100;

  const hibernationTrap = evaluateDoHibernationTrap({
    activePinnedDos: n,
    hibernating: true,
    activeMsPerRequest: p.doActiveMsPerRequest,
    requestsPerDoPerMonth: doReqsPerTenant,
  });

  // Note: `waitingApprovalHoursPerRun` intentionally contributes $0.00 because Cloudflare
  // Workflows `step.waitForEvent` hibernates with zero CPU/sandbox/DO billing.
  void input.waitingApprovalHoursPerRun;

  return {
    tenantCount: n,
    stormRunsPerTenantPerMonth: runsPerTenant,
    tierRevenueUsdPerTenant: input.tierRevenueUsdPerTenant,
    r2SteadyState90dMultiplier,
    waitingApprovalDeltaUsd: 0,
    marginalSubstrateCogsUsdPerTenant,
    marginalSubstrateCogsPct,
    g4aPass:
      marginalSubstrateCogsPct <= G4A_MAX_MARGINAL_SUBSTRATE_COGS_PCT &&
      !hibernationTrap.hibernationBreach &&
      !queueTrap.hardLimitExceeded,
    amortizedFleetTotalUsd,
    amortizedSubstrateCogsUsdPerTenant,
    amortizedSubstrateCogsPct,
    marginalBreakdown: {
      workflowsUsdPerTenant,
      durableObjectsUsdPerTenant,
      queuesUsdPerTenant,
      r2UsdPerTenant,
    },
    queueTrap,
    hibernationTrap,
  };
}

export interface AmortizedFleetTable {
  readonly tierRevenueUsdPerTenant: number;
  readonly baseFeeBreakEvenTenants: number | null;
  readonly rows: ReadonlyArray<{
    readonly tenantCount: number;
    readonly amortizedFleetTotalUsd: number;
    readonly amortizedSubstrateCogsUsdPerTenant: number;
    readonly amortizedSubstrateCogsPct: number;
    readonly marginalSubstrateCogsPct: number;
  }>;
}

/**
 * Evaluates G4b amortized blended COGS across tenant counts and computes the minimum
 * `baseFeeBreakEvenTenants` where actual billed substrate COGS drops to `<= 2.0%`.
 */
export function evaluateAmortizedFleetTable(input: {
  readonly tenantCounts: ReadonlyArray<number>;
  readonly stormRunsPerTenantPerMonth: number;
  readonly tierRevenueUsdPerTenant: number;
  readonly profile: StormRunProfile;
  readonly includePlatformCompounding?: boolean;
}): AmortizedFleetTable {
  const rows = input.tenantCounts.map((tenantCount) => {
    const r = calculateMeteredCogs({
      tenantCount,
      stormRunsPerTenantPerMonth: input.stormRunsPerTenantPerMonth,
      tierRevenueUsdPerTenant: input.tierRevenueUsdPerTenant,
      profile: input.profile,
      includePlatformCompounding: input.includePlatformCompounding ?? true,
      waitingApprovalHoursPerRun: 168,
    });
    return {
      tenantCount,
      amortizedFleetTotalUsd: r.amortizedFleetTotalUsd,
      amortizedSubstrateCogsUsdPerTenant: r.amortizedSubstrateCogsUsdPerTenant,
      amortizedSubstrateCogsPct: r.amortizedSubstrateCogsPct,
      marginalSubstrateCogsPct: r.marginalSubstrateCogsPct,
    };
  });

  let breakEven: number | null = null;
  for (let n = 1; n <= 1_000; n += 1) {
    const r = calculateMeteredCogs({
      tenantCount: n,
      stormRunsPerTenantPerMonth: input.stormRunsPerTenantPerMonth,
      tierRevenueUsdPerTenant: input.tierRevenueUsdPerTenant,
      profile: input.profile,
      includePlatformCompounding: input.includePlatformCompounding ?? true,
      waitingApprovalHoursPerRun: 168,
    });
    if (r.amortizedSubstrateCogsPct <= G4A_MAX_MARGINAL_SUBSTRATE_COGS_PCT) {
      breakEven = n;
      break;
    }
  }

  return {
    tierRevenueUsdPerTenant: input.tierRevenueUsdPerTenant,
    baseFeeBreakEvenTenants: breakEven,
    rows,
  };
}

/**
 * Single empirical run telemetry sample collected from staging or pilot runs
 * (Gate 2 hardening: empirical G4 run-profile calibration).
 */
export interface StageTelemetrySample {
  readonly runId: string;
  readonly workflowSteps: number;
  readonly workerRequests: number;
  readonly workerCpuMs: number;
  readonly workflowStateGbMonth: number;
  readonly doRequests: number;
  readonly doActiveMsPerRequest: number;
  readonly doRowsRead: number;
  readonly doRowsWritten: number;
  readonly doSqliteGbMonth: number;
  readonly queueMessages: number;
  /** Raw Queue message payload bytes (before Cloudflare's 100-byte envelope overhead). */
  readonly queuePayloadBytes: number;
  readonly queueRetriesPerMessage: number;
  readonly r2ClassAOps: number;
  readonly r2ClassBOps: number;
  readonly r2ForensicTranscriptMb30d: number;
  readonly r2StructuredEvidenceMb90d: number;
}

export interface EmpiricalCalibrationReport {
  readonly sampleCount: number;
  readonly quantile: number;
  readonly calibratedProfile: StormRunProfile;
  readonly maxQueuePayloadBytes: number;
  readonly maxQueueHardLimitExceeded: boolean;
  readonly baselineMarginalCogsUsdPerTenant: number;
  readonly calibratedMarginalCogsUsdPerTenant: number;
  readonly driftRatio: number;
  readonly driftWarning: boolean;
  readonly g4aPassProFloor: boolean;
  readonly g4aPassSegmentB: boolean;
}

function nearestRankQuantile(values: ReadonlyArray<number>, q: number): number {
  const sorted = [...values].sort((a, b) => a - b);
  const rank = Math.ceil(Number((q * sorted.length).toPrecision(12)));
  const idx = Math.min(sorted.length - 1, Math.max(0, rank - 1));
  return sorted[idx] ?? 0;
}

/**
 * Calibrates a `StormRunProfile` from empirical staging/pilot telemetry samples
 * at a configurable quantile (default p95), evaluates Cloudflare Queues' 128 KB
 * hard limit on `max(queuePayloadBytes)` (p100) so tail rejections can never be
 * masked by p95, compares marginal COGS against `WORST_CASE_3_RETRY_RUN_PROFILE`,
 * and re-verifies G4a `<= 2.0%` on `$48` Pro floor and `$500` Segment B.
 */
export function calibrateRunProfileFromTelemetry(
  samples: ReadonlyArray<StageTelemetrySample>,
  opts?: {
    readonly quantile?: number;
    readonly stormRunsPerTenantPerMonth?: number;
    readonly driftWarningThreshold?: number;
  },
): EmpiricalCalibrationReport {
  if (samples.length === 0) {
    throw new RangeError("At least one empirical telemetry sample is required");
  }
  const q = opts?.quantile ?? 0.95;
  if (!Number.isFinite(q) || q <= 0 || q > 1) {
    throw new RangeError("quantile must be in (0, 1]");
  }
  const stormRuns = opts?.stormRunsPerTenantPerMonth ?? 100;
  if (!Number.isFinite(stormRuns) || stormRuns <= 0) {
    throw new RangeError("stormRunsPerTenantPerMonth must be finite and > 0");
  }
  const driftThreshold = opts?.driftWarningThreshold ?? 1.25;
  if (!Number.isFinite(driftThreshold) || driftThreshold <= 0) {
    throw new RangeError("driftWarningThreshold must be finite and > 0");
  }

  for (const s of samples) {
    const nums = [
      s.workflowSteps,
      s.workerRequests,
      s.workerCpuMs,
      s.workflowStateGbMonth,
      s.doRequests,
      s.doActiveMsPerRequest,
      s.doRowsRead,
      s.doRowsWritten,
      s.doSqliteGbMonth,
      s.queueMessages,
      s.queuePayloadBytes,
      s.queueRetriesPerMessage,
      s.r2ClassAOps,
      s.r2ClassBOps,
      s.r2ForensicTranscriptMb30d,
      s.r2StructuredEvidenceMb90d,
    ];
    if (nums.some((v) => !Number.isFinite(v) || v < 0)) {
      throw new RangeError(`Non-finite or negative metric in telemetry sample ${s.runId}`);
    }
  }

  const maxQueuePayloadBytes = Math.max(...samples.map((s) => s.queuePayloadBytes));
  const maxQueueTrap = evaluateQueueChunkTrap(maxQueuePayloadBytes, 0);

  const calibratedProfile: StormRunProfile = {
    workflowStepsPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.workflowSteps), q)),
    workerRequestsPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.workerRequests), q)),
    workerCpuMsPerRun: nearestRankQuantile(samples.map((s) => s.workerCpuMs), q),
    workflowStateGbMonthPerRun: nearestRankQuantile(samples.map((s) => s.workflowStateGbMonth), q),
    doRequestsPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.doRequests), q)),
    doActiveMsPerRequest: nearestRankQuantile(samples.map((s) => s.doActiveMsPerRequest), q),
    doRowsReadPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.doRowsRead), q)),
    doRowsWrittenPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.doRowsWritten), q)),
    doSqliteGbMonthPerRun: nearestRankQuantile(samples.map((s) => s.doSqliteGbMonth), q),
    queueMessagesPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.queueMessages), q)),
    queuePayloadBytes: Math.ceil(nearestRankQuantile(samples.map((s) => s.queuePayloadBytes), q)),
    queueRetriesPerMessage: Math.ceil(
      nearestRankQuantile(samples.map((s) => s.queueRetriesPerMessage), q),
    ),
    r2ClassAOpsPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.r2ClassAOps), q)),
    r2ClassBOpsPerRun: Math.ceil(nearestRankQuantile(samples.map((s) => s.r2ClassBOps), q)),
    r2ForensicTranscriptMb30dPerRun: nearestRankQuantile(
      samples.map((s) => s.r2ForensicTranscriptMb30d),
      q,
    ),
    r2StructuredEvidenceMb90dPerRun: nearestRankQuantile(
      samples.map((s) => s.r2StructuredEvidenceMb90d),
      q,
    ),
    compoundingExtraQueueMessagesPerRun:
      WORST_CASE_3_RETRY_RUN_PROFILE.compoundingExtraQueueMessagesPerRun,
    compoundingExtraR2ClassAPerRun: WORST_CASE_3_RETRY_RUN_PROFILE.compoundingExtraR2ClassAPerRun,
    compoundingExtraR2ClassBPerRun: WORST_CASE_3_RETRY_RUN_PROFILE.compoundingExtraR2ClassBPerRun,
    compoundingExtraR2EvidenceMb90dPerRun:
      WORST_CASE_3_RETRY_RUN_PROFILE.compoundingExtraR2EvidenceMb90dPerRun,
  };

  const baselinePro = calculateMeteredCogs({
    tenantCount: 1,
    stormRunsPerTenantPerMonth: stormRuns,
    tierRevenueUsdPerTenant: 48,
    profile: WORST_CASE_3_RETRY_RUN_PROFILE,
    includePlatformCompounding: true,
    waitingApprovalHoursPerRun: 168,
  });
  const calibratedPro = calculateMeteredCogs({
    tenantCount: 1,
    stormRunsPerTenantPerMonth: stormRuns,
    tierRevenueUsdPerTenant: 48,
    profile: calibratedProfile,
    includePlatformCompounding: true,
    waitingApprovalHoursPerRun: 168,
  });
  const calibratedSegB = calculateMeteredCogs({
    tenantCount: 1,
    stormRunsPerTenantPerMonth: stormRuns,
    tierRevenueUsdPerTenant: 500,
    profile: calibratedProfile,
    includePlatformCompounding: true,
    waitingApprovalHoursPerRun: 168,
  });

  const driftRatio =
    baselinePro.marginalSubstrateCogsUsdPerTenant > 0
      ? calibratedPro.marginalSubstrateCogsUsdPerTenant /
        baselinePro.marginalSubstrateCogsUsdPerTenant
      : 0;

  return {
    sampleCount: samples.length,
    quantile: q,
    calibratedProfile,
    maxQueuePayloadBytes,
    maxQueueHardLimitExceeded: maxQueueTrap.hardLimitExceeded,
    baselineMarginalCogsUsdPerTenant: baselinePro.marginalSubstrateCogsUsdPerTenant,
    calibratedMarginalCogsUsdPerTenant: calibratedPro.marginalSubstrateCogsUsdPerTenant,
    driftRatio,
    driftWarning: driftRatio > driftThreshold,
    g4aPassProFloor: calibratedPro.g4aPass && !maxQueueTrap.hardLimitExceeded,
    g4aPassSegmentB: calibratedSegB.g4aPass && !maxQueueTrap.hardLimitExceeded,
  };
}
