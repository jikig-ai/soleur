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
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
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
      data: { host_id: "web-3", lease_generation: 4, heartbeat_at: heartbeat },
      error: null,
    });
    const res = await readWorktreeLeaseHolder(WS, WT);
    expect(res).toEqual({
      status: "live",
      holder: { hostId: "web-3", leaseGeneration: 4, heartbeatAt: heartbeat },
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

  test("returns cold for a valid '-infinity' tombstone written by release_worktree_lease (mig 116)", async () => {
    stubRow({
      data: { host_id: "web-3", lease_generation: 4, heartbeat_at: "-infinity" },
      error: null,
    });
    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({ status: "cold" });
    expect(reportSilentFallbackMock).not.toHaveBeenCalled();
  });

  test("returns cold when no lease row exists", async () => {
    stubRow({ data: null, error: null });
    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({ status: "cold" });
  });

  test("fails CLOSED to error/db-error (never cold) and mirrors hashed IDs only (CLO M6)", async () => {
    stubRow({ data: null, error: { code: "57014", message: "canceling statement" } });
    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({
      status: "error",
      reason: "db-error",
    });
    expect(reportSilentFallbackMock).toHaveBeenCalledTimes(1);
    const ctx = reportSilentFallbackMock.mock.calls[0][1] as {
      feature: string;
      op: string;
      extra?: Record<string, unknown>;
    };
    expect(ctx.feature).toBe("worktree_lease");
    expect(ctx.op).toBe("readWorktreeLeaseHolder");
    expect(ctx.extra).toHaveProperty("workspaceIdHash");
    expect(ctx.extra).toHaveProperty("worktreeIdHash");
    expect(JSON.stringify(ctx.extra)).not.toContain(WS);
    expect(JSON.stringify(ctx.extra)).not.toContain(WT);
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
    expect(JSON.stringify(reportSilentFallbackMock.mock.calls[0][1])).not.toContain(WS);
    expect(JSON.stringify(reportSilentFallbackMock.mock.calls[0][1])).not.toContain(WT);
  });

  test.each([
    ["malformed heartbeat_at", { host_id: "web-3", lease_generation: 4, heartbeat_at: "not-a-date" }],
    ["positive infinity heartbeat_at", { host_id: "web-3", lease_generation: 4, heartbeat_at: "infinity" }],
    ["non-ISO numeric heartbeat_at", { host_id: "web-3", lease_generation: 4, heartbeat_at: "1" }],
    ["null heartbeat_at", { host_id: "web-3", lease_generation: 4, heartbeat_at: null }],
    ["empty host_id", { host_id: "   ", lease_generation: 4, heartbeat_at: new Date().toISOString() }],
    ["whitespace-padded host_id", { host_id: " web-3 ", lease_generation: 4, heartbeat_at: new Date().toISOString() }],
    ["non-integer lease_generation (NaN)", { host_id: "web-3", lease_generation: Number.NaN, heartbeat_at: new Date().toISOString() }],
    ["fractional lease_generation (1.5)", { host_id: "web-3", lease_generation: 1.5, heartbeat_at: new Date().toISOString() }],
    ["negative lease_generation", { host_id: "web-3", lease_generation: -1, heartbeat_at: new Date().toISOString() }],
    ["zero lease_generation", { host_id: "web-3", lease_generation: 0, heartbeat_at: new Date().toISOString() }],
    ["null lease_generation (Number coercion trap)", { host_id: "web-3", lease_generation: null, heartbeat_at: new Date().toISOString() }],
    ["empty string lease_generation (Number coercion trap)", { host_id: "web-3", lease_generation: "", heartbeat_at: new Date().toISOString() }],
    ["boolean false lease_generation (Number coercion trap)", { host_id: "web-3", lease_generation: false, heartbeat_at: new Date().toISOString() }],
    ["boolean true lease_generation (Number coercion trap)", { host_id: "web-3", lease_generation: true, heartbeat_at: new Date().toISOString() }],
  ])(
    "fails CLOSED to error/malformed-row (never cold) on %s with hashed IDs only (CLO M6)",
    async (_label, badRow) => {
      stubRow({ data: badRow, error: null });
      expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({
        status: "error",
        reason: "malformed-row",
      });
      expect(reportSilentFallbackMock).toHaveBeenCalledTimes(1);
      const ctx = reportSilentFallbackMock.mock.calls[0][1] as {
        op: string;
        extra?: Record<string, unknown>;
      };
      expect(ctx.op).toBe("readWorktreeLeaseHolder.malformed-row");
      expect(JSON.stringify(ctx.extra)).not.toContain(WS);
      expect(JSON.stringify(ctx.extra)).not.toContain(WT);
    },
  );
});

describe("readWorktreeLeaseCensus & formatWorktreeLeaseCensusLine (Vehicle #3, Ref #14081)", () => {
  const ROSTER_ENV: NodeJS.ProcessEnv = {
    NODE_ENV: "production",
    SOLEUR_HOST_ROSTER: JSON.stringify({
      "web-2": "10.0.1.11",
      "web-3": "10.0.1.12",
      "web-4": "10.0.1.13",
    }),
  };

  const BOOT_REPORT: HostIdentityBootReport = {
    source: "web-host-key",
    line: "host_identity source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    reportFallback: false,
    bootId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
    numericServerId: "123931471",
  };

  function stubCensusQuery(result: { data: unknown; error: unknown; count?: number | null }) {
    const selectMock = vi.fn();
    const gteMock = vi.fn().mockResolvedValue(result);
    selectMock.mockReturnValue({ gte: gteMock });
    fromMock.mockReturnValue({ select: selectMock });
    return { selectMock, gteMock };
  }

  test("selects ONLY host_id, heartbeat_at with exact count (zero PII columns) and classifies all live host classes", async () => {
    const nowMs = Date.parse("2026-12-22T22:00:00.000Z");
    const liveAt = new Date(nowMs - 10_000).toISOString();
    const expiredAt = new Date(nowMs - LEASE_LIVENESS_WINDOW_MS - 1_000).toISOString();
    const rows = [
      { host_id: "web-3", heartbeat_at: liveAt },
      { host_id: "web-3", heartbeat_at: liveAt },
      { host_id: "web-2", heartbeat_at: liveAt },
      { host_id: "web-4", heartbeat_at: liveAt },
      { host_id: "hetzner-123931471", heartbeat_at: liveAt },
      { host_id: "machine-0123456789ab", heartbeat_at: liveAt },
      { host_id: "raw-unrecognized-host-secret", heartbeat_at: liveAt },
      { host_id: "web-3", heartbeat_at: expiredAt },
      { host_id: "web-2", heartbeat_at: "-infinity" },
    ];
    const { selectMock } = stubCensusQuery({ data: rows, error: null, count: rows.length });

    const census = await readWorktreeLeaseCensus({ env: ROSTER_ENV, nowMs });

    expect(fromMock).toHaveBeenCalledWith("worktree_write_lease");
    expect(selectMock).toHaveBeenCalledWith("host_id, heartbeat_at", { count: "exact" });
    expect(census).toEqual({
      status: "ok",
      counts: {
        rosterHosts: { "web-2": 1, "web-3": 2, "web-4": 1 },
        rosterTotal: 4,
        fallbackHetzner: 1,
        fallbackMachine: 1,
        unrecognized: 1,
        liveTotal: 7,
      },
    });

    const line = formatWorktreeLeaseCensusLine(census, BOOT_REPORT);
    expect(line).toBe(
      "worktree_lease_census status=ok roster_hosts=web-2:1,web-3:2,web-4:1 roster_total=4 fallback_hetzner=1 fallback_machine=1 unrecognized=1 live_total=7 host_source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    );
    expect(line).not.toContain("raw-unrecognized-host-secret");
  });

  test("PostgREST truncation (exact count > returned rows) fails CLOSED to status=unknown reason=truncated", async () => {
    const liveAt = new Date().toISOString();
    stubCensusQuery({
      data: [{ host_id: "web-3", heartbeat_at: liveAt }],
      error: null,
      count: 1005,
    });

    const census = await readWorktreeLeaseCensus({ env: ROSTER_ENV });

    expect(census).toEqual({ status: "unknown", reason: "truncated" });
    expect(warnSilentFallbackMock).toHaveBeenCalledTimes(1);
    expect(formatWorktreeLeaseCensusLine(census, BOOT_REPORT)).toContain(
      "worktree_lease_census status=unknown reason=truncated ",
    );
  });

  test("DB error, rejected query, or non-array data returns status=unknown reason=db-error", async () => {
    stubCensusQuery({ data: null, error: { code: "57014", message: "timeout" } });
    const censusErr = await readWorktreeLeaseCensus({ env: ROSTER_ENV });
    expect(censusErr).toEqual({ status: "unknown", reason: "db-error" });
    expect(formatWorktreeLeaseCensusLine(censusErr, BOOT_REPORT)).toBe(
      "worktree_lease_census status=unknown reason=db-error roster_hosts=unknown roster_total=unknown fallback_hetzner=unknown fallback_machine=unknown unrecognized=unknown live_total=unknown host_source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    );

    stubCensusQuery({ data: null, error: null });
    expect(await readWorktreeLeaseCensus({ env: ROSTER_ENV })).toEqual({
      status: "unknown",
      reason: "db-error",
    });

    const selectMock = vi.fn().mockReturnValue({
      gte: vi.fn().mockRejectedValue(new Error("network reset")),
    });
    fromMock.mockReturnValue({ select: selectMock });
    expect(await readWorktreeLeaseCensus({ env: ROSTER_ENV })).toEqual({
      status: "unknown",
      reason: "db-error",
    });
    expect(warnSilentFallbackMock).toHaveBeenCalledTimes(3);
  });

  test.each([
    ["malformed heartbeat_at", [{ host_id: "web-3", heartbeat_at: "not-a-timestamp" }]],
    ["positive infinity heartbeat_at", [{ host_id: "web-3", heartbeat_at: "infinity" }]],
    ["non-ISO heartbeat_at", [{ host_id: "web-3", heartbeat_at: "1" }]],
    ["whitespace host_id", [{ host_id: " web-3 ", heartbeat_at: new Date().toISOString() }]],
    ["empty host_id", [{ host_id: "", heartbeat_at: new Date().toISOString() }]],
  ])("malformed row (%s) in census fails CLOSED to status=unknown reason=malformed-row", async (_label, rows) => {
    stubCensusQuery({ data: rows, error: null, count: rows.length });
    expect(await readWorktreeLeaseCensus({ env: ROSTER_ENV })).toEqual({
      status: "unknown",
      reason: "malformed-row",
    });
    expect(warnSilentFallbackMock).toHaveBeenCalledTimes(1);
  });

  test("chains abortSignal timeout on both readWorktreeLeaseHolder and readWorktreeLeaseCensus when supported", async () => {
    const holderAbortSpy = vi.fn();
    const holderChain: Record<string, unknown> = {};
    for (const m of ["select", "eq"]) holderChain[m] = () => holderChain;
    holderChain.abortSignal = (sig: AbortSignal) => {
      holderAbortSpy(sig);
      return holderChain;
    };
    holderChain.maybeSingle = () => Promise.resolve({ data: null, error: null });
    fromMock.mockReturnValueOnce(holderChain);
    expect(await readWorktreeLeaseHolder(WS, WT)).toEqual({ status: "cold" });
    expect(holderAbortSpy).toHaveBeenCalledWith(expect.any(AbortSignal));

    const censusAbortSpy = vi.fn();
    const censusChain = {
      abortSignal: (sig: AbortSignal) => {
        censusAbortSpy(sig);
        return Promise.resolve({ data: [], error: null, count: 0 });
      },
    };
    fromMock.mockReturnValueOnce({
      select: () => ({ gte: () => censusChain }),
    });
    expect(await readWorktreeLeaseCensus({ env: ROSTER_ENV })).toMatchObject({ status: "ok" });
    expect(censusAbortSpy).toHaveBeenCalledWith(expect.any(AbortSignal));
  });

  test("formatWorktreeLeaseCensusLine emits roster_hosts=none and boot_id=unknown server_id=unknown when empty/null, and filters non-HOST_KEY_RE keys", () => {
    const line = formatWorktreeLeaseCensusLine(
      {
        status: "ok",
        counts: {
          rosterHosts: {
            "1bad-digit": 5,
            ["a".repeat(32)]: 4,
          },
          rosterTotal: 0,
          fallbackHetzner: 0,
          fallbackMachine: 0,
          unrecognized: 0,
          liveTotal: 0,
        },
      },
      {
        source: "unresolved",
        line: "host_identity source=unresolved boot_id=unknown server_id=unknown",
        reportFallback: true,
        bootId: null,
        numericServerId: null,
      },
    );
    expect(line).toBe(
      "worktree_lease_census status=ok roster_hosts=none roster_total=0 fallback_hetzner=0 fallback_machine=0 unrecognized=0 live_total=0 host_source=unresolved boot_id=unknown server_id=unknown",
    );
  });
});
