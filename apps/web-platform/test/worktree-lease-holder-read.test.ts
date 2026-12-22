/**
 * Unit tests — readWorktreeLeaseHolder (epic #5274 Phase 3 Sub-PR 3.B,
 * hardened in Vehicle #3 `web1-freeze-admission-prerequisite`, Ref #14081).
 *
 * Discriminated result (`live` | `cold` | `error`):
 *   - `live` when heartbeat is within `LEASE_LIVENESS_WINDOW_MS` and row fields are valid;
 *   - `cold` when row is absent or tombstoned/expired (valid heartbeat older than window);
 *   - `error` (`db-error` | `malformed-row`) on DB read error, thrown exception, or
 *     malformed `host_id` / `heartbeat_at` / `lease_generation` (never silently mapped to `cold`),
 *     mirrored to Sentry.
 */

import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

const { fromMock } = vi.hoisted(() => ({ fromMock: vi.fn() }));
vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({ from: fromMock }),
}));
const { reportSilentFallbackMock, warnSilentFallbackMock } = vi.hoisted(() => ({
  reportSilentFallbackMock: vi.fn(),
  warnSilentFallbackMock: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: reportSilentFallbackMock,
  warnSilentFallback: warnSilentFallbackMock,
}));

import {
  readWorktreeLeaseHolder,
  readWorktreeLeaseCensus,
  formatWorktreeLeaseCensusLine,
  LEASE_LIVENESS_WINDOW_MS,
} from "@/server/worktree-write-lease";
import type { HostIdentityBootReport } from "@/server/host-identity";

const WS = "11111111-1111-1111-1111-111111111111";
const WT = "22222222-2222-2222-2222-222222222222";

function stubRow(result: { data: unknown; error: unknown }) {
  const chain: Record<string, unknown> = {};
  for (const m of ["select", "eq"]) chain[m] = () => chain;
  chain.maybeSingle = () => Promise.resolve(result);
  fromMock.mockReturnValue(chain);
}

beforeEach(() => {
  fromMock.mockReset();
  reportSilentFallbackMock.mockReset();
  warnSilentFallbackMock.mockReset();
});
afterEach(() => vi.restoreAllMocks());

describe("readWorktreeLeaseHolder (discriminated live | cold | error)", () => {
  test("returns live holder when heartbeat is within the liveness window", async () => {
    const heartbeat = new Date(Date.now() - 10_000).toISOString();
    stubRow({
      data: { host_id: "web-1", lease_generation: 4, heartbeat_at: heartbeat },
      error: null,
    });
    const res = await readWorktreeLeaseHolder(WS, WT);
    expect(res).toEqual({
      status: "live",
      holder: { hostId: "web-1", leaseGeneration: 4, heartbeatAt: heartbeat },
    });
    expect(fromMock).toHaveBeenCalledWith("worktree_write_lease");
  });

  test("returns cold for a tombstoned/expired lease (heartbeat older than window)", async () => {
    const stale = new Date(Date.now() - LEASE_LIVENESS_WINDOW_MS - 5_000).toISOString();
    stubRow({
      data: { host_id: "host-dead", lease_generation: 9, heartbeat_at: stale },
      error: null,
    });
    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({ status: "cold" });
  });

  test("returns cold when no lease row exists", async () => {
    stubRow({ data: null, error: null });
    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({ status: "cold" });
  });

  test("fails CLOSED to error/db-error (never cold) and mirrors to Sentry on DB error", async () => {
    stubRow({ data: null, error: { code: "57014", message: "canceling statement" } });
    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({
      status: "error",
      reason: "db-error",
    });
    expect(reportSilentFallbackMock).toHaveBeenCalledTimes(1);
    const ctx = reportSilentFallbackMock.mock.calls[0][1] as { feature: string; op: string };
    expect(ctx.feature).toBe("worktree_lease");
    expect(ctx.op).toBe("readWorktreeLeaseHolder");
  });

  test("fails CLOSED to error/db-error when the query rejects unexpectedly", async () => {
    const chain: Record<string, unknown> = {};
    for (const m of ["select", "eq"]) chain[m] = () => chain;
    chain.maybeSingle = () => Promise.reject(new Error("socket hang up"));
    fromMock.mockReturnValue(chain);

    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({
      status: "error",
      reason: "db-error",
    });
    expect(reportSilentFallbackMock).toHaveBeenCalledTimes(1);
  });

  test.each([
    ["malformed heartbeat_at", { host_id: "web-1", lease_generation: 4, heartbeat_at: "not-a-date" }],
    ["empty host_id", { host_id: "   ", lease_generation: 4, heartbeat_at: new Date().toISOString() }],
    ["non-integer lease_generation", { host_id: "web-1", lease_generation: Number.NaN, heartbeat_at: new Date().toISOString() }],
    ["negative lease_generation", { host_id: "web-1", lease_generation: -1, heartbeat_at: new Date().toISOString() }],
  ])(
    "fails CLOSED to error/malformed-row (never cold) on %s",
    async (_label, badRow) => {
      stubRow({ data: badRow, error: null });
      expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({
        status: "error",
        reason: "malformed-row",
      });
      expect(reportSilentFallbackMock).toHaveBeenCalledTimes(1);
      expect((reportSilentFallbackMock.mock.calls[0][1] as { op: string }).op).toBe(
        "readWorktreeLeaseHolder.malformed-row",
      );
    },
  );
});

describe("readWorktreeLeaseCensus & formatWorktreeLeaseCensusLine (Vehicle #3, Ref #14081)", () => {
  const ROSTER_ENV: NodeJS.ProcessEnv = {
    NODE_ENV: "production",
    SOLEUR_HOST_ROSTER: JSON.stringify({
      "web-1": "10.0.1.10",
      "web-2": "10.0.1.11",
      "web-3": "10.0.1.12",
    }),
  };

  const BOOT_REPORT: HostIdentityBootReport = {
    source: "web-host-key",
    line: "host_identity source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    reportFallback: false,
    bootId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
    numericServerId: "123931471",
  };

  function stubCensusQuery(result: { data: unknown; error: unknown }) {
    const selectMock = vi.fn();
    const gteMock = vi.fn().mockResolvedValue(result);
    selectMock.mockReturnValue({ gte: gteMock });
    fromMock.mockReturnValue({ select: selectMock });
    return { selectMock, gteMock };
  }

  test("selects ONLY host_id, heartbeat_at (zero PII columns) and classifies all live host classes", async () => {
    const nowMs = Date.parse("2026-12-22T22:00:00.000Z");
    const liveAt = new Date(nowMs - 10_000).toISOString();
    const expiredAt = new Date(nowMs - LEASE_LIVENESS_WINDOW_MS - 1_000).toISOString();
    const { selectMock } = stubCensusQuery({
      data: [
        { host_id: "web-1", heartbeat_at: liveAt },
        { host_id: "web-1", heartbeat_at: liveAt },
        { host_id: "web-2", heartbeat_at: liveAt },
        { host_id: "web-3", heartbeat_at: liveAt },
        { host_id: "hetzner-123931471", heartbeat_at: liveAt },
        { host_id: "machine-0123456789ab", heartbeat_at: liveAt },
        { host_id: "raw-unrecognized-host-secret", heartbeat_at: liveAt },
        { host_id: "web-1", heartbeat_at: expiredAt },
      ],
      error: null,
    });

    const census = await readWorktreeLeaseCensus({ env: ROSTER_ENV, nowMs });

    expect(fromMock).toHaveBeenCalledWith("worktree_write_lease");
    expect(selectMock).toHaveBeenCalledWith("host_id, heartbeat_at");
    expect(census).toEqual({
      status: "ok",
      counts: {
        web1: 2,
        web2: 1,
        otherRoster: 1,
        fallbackHetzner: 1,
        fallbackMachine: 1,
        unrecognized: 1,
        liveTotal: 7,
      },
    });

    const line = formatWorktreeLeaseCensusLine(census, BOOT_REPORT);
    expect(line).toBe(
      "worktree_lease_census status=ok web1=2 web2=1 other_roster=1 fallback_hetzner=1 fallback_machine=1 unrecognized=1 live_total=7 host_source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    );
    expect(line).not.toContain("raw-unrecognized-host-secret");
  });

  test("DB error returns status=unknown reason=db-error, mirrors warnSilentFallback, and formats unknown tokens", async () => {
    stubCensusQuery({ data: null, error: { code: "57014", message: "timeout" } });

    const census = await readWorktreeLeaseCensus({ env: ROSTER_ENV });

    expect(census).toEqual({ status: "unknown", reason: "db-error" });
    expect(warnSilentFallbackMock).toHaveBeenCalledTimes(1);
    expect(formatWorktreeLeaseCensusLine(census, BOOT_REPORT)).toBe(
      "worktree_lease_census status=unknown reason=db-error web1=unknown web2=unknown other_roster=unknown fallback_hetzner=unknown fallback_machine=unknown unrecognized=unknown live_total=unknown host_source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    );
  });

  test("malformed row in census fails CLOSED to status=unknown reason=malformed-row (never silent 0)", async () => {
    stubCensusQuery({
      data: [{ host_id: "web-1", heartbeat_at: "not-a-timestamp" }],
      error: null,
    });

    const census = await readWorktreeLeaseCensus({ env: ROSTER_ENV });

    expect(census).toEqual({ status: "unknown", reason: "malformed-row" });
    expect(warnSilentFallbackMock).toHaveBeenCalledTimes(1);
  });
});
