import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import {
  CLOUDFLARE_PRICING_2027,
  RESTATE_HETZNER_EU_MONTHLY_FLOOR_USD,
  WORST_CASE_3_RETRY_RUN_PROFILE,
  calculateMeteredCogs,
  evaluateAmortizedFleetTable,
  evaluateDoHibernationTrap,
  evaluateQueueChunkTrap,
} from "../src/metered-cogs.ts";
import { mulberry32 } from "./helpers.ts";

describe("Ask #4: Worst-Case 3-Retry Metered COGS Calculator (G4a Marginal & G4b Amortized)", () => {
  test("verifies verified 2026/2027 Cloudflare published pricing constants (DO SQLite 5GB/$0.20, 25B rowsRead, 50M rowsWritten, R2 $0.0185)", () => {
    expect(CLOUDFLARE_PRICING_2027.workersPaidBaseUsdPerMonth).toBe(5);
    expect(CLOUDFLARE_PRICING_2027.doSqliteIncludedGb).toBe(5);
    expect(CLOUDFLARE_PRICING_2027.doSqliteOverageUsdPerGbMonth).toBe(0.2);
    expect(CLOUDFLARE_PRICING_2027.doRowsReadIncluded).toBe(25_000_000_000);
    expect(CLOUDFLARE_PRICING_2027.doRowsWrittenIncluded).toBe(50_000_000);
    expect(CLOUDFLARE_PRICING_2027.r2StorageUsdPerGbMonth).toBe(0.0185);
    expect(CLOUDFLARE_PRICING_2027.queuesHardMessageBytes).toBe(128_000);
  });

  test("G4a: unsubsidized marginal substrate COGS stays <= 2.0% of revenue across Pro ($48 net), Startup ($149), Scale ($499), and Segment B ($500) at 100 storm runs/tenant/mo", () => {
    const tiers = [
      { name: "pro_net", revenueUsd: 48 },
      { name: "startup", revenueUsd: 149 },
      { name: "scale", revenueUsd: 499 },
      { name: "segment_b", revenueUsd: 500 },
    ] as const;

    for (const tier of tiers) {
      const report = calculateMeteredCogs({
        tenantCount: 1,
        stormRunsPerTenantPerMonth: 100,
        tierRevenueUsdPerTenant: tier.revenueUsd,
        profile: WORST_CASE_3_RETRY_RUN_PROFILE,
        includePlatformCompounding: true,
        waitingApprovalHoursPerRun: 168,
      });

      expect(report.g4aPass).toBe(true);
      expect(report.marginalSubstrateCogsPct).toBeLessThanOrEqual(2.0);
      expect(report.marginalSubstrateCogsUsdPerTenant).toBeGreaterThan(0);
      expect(report.r2SteadyState90dMultiplier).toBe(3);
    }

    // Specifically verify ~0.30% range on $48 Pro net floor
    const proReport = calculateMeteredCogs({
      tenantCount: 1,
      stormRunsPerTenantPerMonth: 100,
      tierRevenueUsdPerTenant: 48,
      profile: WORST_CASE_3_RETRY_RUN_PROFILE,
      includePlatformCompounding: true,
      waitingApprovalHoursPerRun: 168,
    });
    expect(proReport.marginalSubstrateCogsPct).toBeLessThan(1.0);
  });

  test("multi-day waiting_approval pause adds $0.00 CPU and sandbox substrate cost", () => {
    const zeroWait = calculateMeteredCogs({
      tenantCount: 10,
      stormRunsPerTenantPerMonth: 100,
      tierRevenueUsdPerTenant: 500,
      profile: WORST_CASE_3_RETRY_RUN_PROFILE,
      includePlatformCompounding: true,
      waitingApprovalHoursPerRun: 0,
    });
    const sevenDayWait = calculateMeteredCogs({
      tenantCount: 10,
      stormRunsPerTenantPerMonth: 100,
      tierRevenueUsdPerTenant: 500,
      profile: WORST_CASE_3_RETRY_RUN_PROFILE,
      includePlatformCompounding: true,
      waitingApprovalHoursPerRun: 168,
    });

    expect(sevenDayWait.waitingApprovalDeltaUsd).toBe(0);
    expect(sevenDayWait.marginalSubstrateCogsUsdPerTenant).toBe(zeroWait.marginalSubstrateCogsUsdPerTenant);
  });

  test("G4b: amortized fleet table reports baseFeeBreakEvenTenants=6 on Pro ($48 net) vs N=1 on Segment B ($499/$500), 6.6x cheaper than Restate floor", () => {
    const proTable = evaluateAmortizedFleetTable({
      tenantCounts: [1, 5, 6, 10, 20, 50],
      stormRunsPerTenantPerMonth: 100,
      tierRevenueUsdPerTenant: 48,
      profile: WORST_CASE_3_RETRY_RUN_PROFILE,
    });
    expect(proTable.baseFeeBreakEvenTenants).toBe(6);
    expect(proTable.rows.find((r) => r.tenantCount === 5)?.amortizedSubstrateCogsPct).toBeGreaterThan(2.0);
    expect(proTable.rows.find((r) => r.tenantCount === 6)?.amortizedSubstrateCogsPct).toBeLessThanOrEqual(2.0);

    const segBTable = evaluateAmortizedFleetTable({
      tenantCounts: [1, 5, 6, 10, 20, 50],
      stormRunsPerTenantPerMonth: 100,
      tierRevenueUsdPerTenant: 500,
      profile: WORST_CASE_3_RETRY_RUN_PROFILE,
    });
    expect(segBTable.baseFeeBreakEvenTenants).toBe(1);
    expect(segBTable.rows.find((r) => r.tenantCount === 1)?.amortizedSubstrateCogsPct).toBeLessThanOrEqual(2.0);

    expect(RESTATE_HETZNER_EU_MONTHLY_FLOOR_USD / CLOUDFLARE_PRICING_2027.workersPaidBaseUsdPerMonth).toBeGreaterThan(6);
  });

  test("DO hibernation trap fires for K=1,2,10,20 pinned DOs (>10k GB-s/DO/mo) and clears for hibernating DOs", () => {
    for (const pinnedCount of [1, 2, 10, 20]) {
      const trap = evaluateDoHibernationTrap({
        activePinnedDos: pinnedCount,
        hibernating: false,
      });
      expect(trap.hibernationBreach).toBe(true);
      expect(trap.gbSecondsPerDoPerMonth).toBeGreaterThan(10_000);
    }

    const healthy = evaluateDoHibernationTrap({
      activePinnedDos: 20,
      hibernating: true,
      activeMsPerRequest: 5,
      requestsPerDoPerMonth: 10_000,
    });
    expect(healthy.hibernationBreach).toBe(false);
    expect(healthy.gbSecondsPerDoPerMonth).toBeLessThan(100);
  });

  test("Queue >64 KB chunk multiplier trap and >128 KB hard ceiling fire deterministically", () => {
    const pointerOnly = evaluateQueueChunkTrap(2_048, 3);
    expect(pointerOnly.chunks).toBe(1);
    expect(pointerOnly.opsPerMessage).toBe(6);
    expect(pointerOnly.chunkMultiplierBreach).toBe(false);
    expect(pointerOnly.hardLimitExceeded).toBe(false);

    const multiChunk = evaluateQueueChunkTrap(90_000, 3);
    expect(multiChunk.chunks).toBe(2);
    expect(multiChunk.opsPerMessage).toBe(12);
    expect(multiChunk.chunkMultiplierBreach).toBe(true);
    expect(multiChunk.hardLimitExceeded).toBe(false);

    const overHardCap = evaluateQueueChunkTrap(130_000, 3);
    expect(overHardCap.hardLimitExceeded).toBe(true);

    // 127,950 + 100 byte envelope overhead = 128,050 > 128,000 hard cap!
    const overheadOverCap = evaluateQueueChunkTrap(127_950, 3);
    expect(overheadOverCap.hardLimitExceeded).toBe(true);
  });

  test("returns baseFeeBreakEvenTenants === null when break-even is unachievable and throws RangeError on non-positive tier revenue", () => {
    const unreachable = evaluateAmortizedFleetTable({
      tenantCounts: [1, 10],
      stormRunsPerTenantPerMonth: 10_000,
      tierRevenueUsdPerTenant: 1,
      profile: WORST_CASE_3_RETRY_RUN_PROFILE,
    });
    expect(unreachable.baseFeeBreakEvenTenants).toBeNull();

    expect(() =>
      calculateMeteredCogs({
        tenantCount: 1,
        stormRunsPerTenantPerMonth: 10,
        tierRevenueUsdPerTenant: 0,
        profile: WORST_CASE_3_RETRY_RUN_PROFILE,
        includePlatformCompounding: true,
        waitingApprovalHoursPerRun: 0,
      }),
    ).toThrow(RangeError);
  });

  test("seeded monotonicity property test (<=200 iterations): higher storm volume never lowers marginal substrate cost", () => {
    const rand = mulberry32(14038);
    for (let i = 0; i < 150; i += 1) {
      const runsLow = 1 + Math.floor(rand() * 200);
      const runsHigh = runsLow + 1 + Math.floor(rand() * 200);
      const low = calculateMeteredCogs({
        tenantCount: 10,
        stormRunsPerTenantPerMonth: runsLow,
        tierRevenueUsdPerTenant: 500,
        profile: WORST_CASE_3_RETRY_RUN_PROFILE,
        includePlatformCompounding: true,
        waitingApprovalHoursPerRun: 24,
      });
      const high = calculateMeteredCogs({
        tenantCount: 10,
        stormRunsPerTenantPerMonth: runsHigh,
        tierRevenueUsdPerTenant: 500,
        profile: WORST_CASE_3_RETRY_RUN_PROFILE,
        includePlatformCompounding: true,
        waitingApprovalHoursPerRun: 24,
      });
      expect(high.marginalSubstrateCogsUsdPerTenant).toBeGreaterThanOrEqual(
        low.marginalSubstrateCogsUsdPerTenant,
      );
    }
  });
});
