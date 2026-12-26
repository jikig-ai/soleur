import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import type { NewAgentSessionsPausedRead } from "@/lib/feature-flags/server";

// #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// fail-closed quiet-window control, zero synthetic exemption, strict count validation,
// and WARN+ reporter telemetry.

const {
  mockReadPausedDetailed,
  mockWarnSilentFallback,
  mockMirrorWarnWithDebounce,
  mockInfoSilentFallback,
  mockLogWarn,
} = vi.hoisted(() => ({
  mockReadPausedDetailed: vi.fn<() => Promise<NewAgentSessionsPausedRead>>(),
  mockWarnSilentFallback: vi.fn(),
  mockMirrorWarnWithDebounce: vi.fn(),
  mockInfoSilentFallback: vi.fn(),
  mockLogWarn: vi.fn(),
}));

vi.mock("@/lib/feature-flags/server", () => ({
  readNewAgentSessionsPausedDetailed: mockReadPausedDetailed,
}));

vi.mock("@/server/observability", () => ({
  warnSilentFallback: mockWarnSilentFallback,
  mirrorWarnWithDebounce: mockMirrorWarnWithDebounce,
  infoSilentFallback: mockInfoSilentFallback,
  reportSilentFallback: vi.fn(),
}));

vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({
    info: vi.fn(),
    warn: mockLogWarn,
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

import {
  QUIET_WINDOW_MESSAGE,
  newAgentSessionsRefused,
  formatLiveSessionsLine,
  startQuietWindowReporter,
  exemptionConfigured,
  trackSessionStart,
  inFlightStartCount,
  __resetQuietWindowCountersForTests,
} from "@/server/quiet-window";

const AUTH_OFF: NewAgentSessionsPausedRead = { status: "authoritative", paused: false };
const AUTH_ON: NewAgentSessionsPausedRead = { status: "authoritative", paused: true };

describe("newAgentSessionsRefused (fail-closed)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetQuietWindowCountersForTests();
  });

  it("authoritative paused:false -> sessions allowed", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_OFF);
    expect(await newAgentSessionsRefused()).toBe(false);
    expect(mockWarnSilentFallback).not.toHaveBeenCalled();
  });

  it("authoritative paused:true -> refused", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    expect(await newAgentSessionsRefused()).toBe(true);
  });

  it.each(["no-client", "fallback", "stale", "error"] as const)(
    "status=unknown reason=%s fails CLOSED (refuses), mirrors debounced to Sentry, and logs at WARN",
    async (reason) => {
      mockReadPausedDetailed.mockResolvedValue({ status: "unknown", reason });
      expect(await newAgentSessionsRefused()).toBe(true);
      expect(mockMirrorWarnWithDebounce).toHaveBeenCalledTimes(1);
      expect(mockMirrorWarnWithDebounce.mock.calls[0][1]).toMatchObject({
        feature: "quiet-window",
        op: "flag-read-unknown",
        extra: { reason },
      });
      expect(mockMirrorWarnWithDebounce.mock.calls[0][3]).toBe(`quiet-window:flag-read-${reason}`);
      expect(mockLogWarn).toHaveBeenCalledTimes(1);
      expect(mockLogWarn.mock.calls[0][0]).toMatchObject({
        feature: "quiet-window",
        op: "flag-read-unknown",
        flagStatus: "unknown",
        flagReason: reason,
      });
    },
  );

  it("a throwing flag read fails CLOSED (refuses), mirrors debounced to Sentry, and logs at WARN", async () => {
    mockReadPausedDetailed.mockRejectedValue(new Error("flagsmith exploded"));
    expect(await newAgentSessionsRefused()).toBe(true);
    expect(mockMirrorWarnWithDebounce).toHaveBeenCalledTimes(1);
    expect(mockMirrorWarnWithDebounce.mock.calls[0][1]).toMatchObject({
      feature: "quiet-window",
      op: "flag-read",
    });
    expect(mockLogWarn).toHaveBeenCalledTimes(1);
    expect(mockLogWarn.mock.calls[0][0]).toMatchObject({
      feature: "quiet-window",
      op: "flag-read",
      flagStatus: "unknown",
      flagReason: "error",
    });
  });

  it("observe:true on unknown flag still fails closed (returns true) without incrementing refused_since_last", async () => {
    mockReadPausedDetailed.mockResolvedValue({ status: "unknown", reason: "fallback" });
    expect(await newAgentSessionsRefused({ observe: true })).toBe(true);
    vi.useFakeTimers();
    try {
      mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
      const timer = startQuietWindowReporter({
        readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
        intervalMs: 1000,
      });
      await vi.advanceTimersByTimeAsync(0);
      expect(mockLogWarn.mock.calls.at(-1)?.[1]).toMatch(/refused_since_last=0$/);
      clearInterval(timer);
    } finally {
      vi.useRealTimers();
    }
  });
});

describe("newAgentSessionsRefused: synthetic exemption disabled (zero bypass)", () => {
  const EXEMPT = "0b8f6f1e-3c1d-4a53-9a55-5b6f7c8d9e01";
  const OTHER = "1c9a7a2f-4d2e-4b64-8b66-6c7a8d9e0f12";
  const original = process.env.QUIET_WINDOW_EXEMPT_USER_ID;

  beforeEach(() => {
    vi.clearAllMocks();
    __resetQuietWindowCountersForTests();
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    process.env.QUIET_WINDOW_EXEMPT_USER_ID = EXEMPT;
  });
  afterEach(() => {
    if (original === undefined) delete process.env.QUIET_WINDOW_EXEMPT_USER_ID;
    else process.env.QUIET_WINDOW_EXEMPT_USER_ID = original;
  });

  it("pause on: even the exact configured UUID is refused and counted (no exempt pass)", async () => {
    expect(await newAgentSessionsRefused({ userId: EXEMPT })).toBe(true);
    expect(await newAgentSessionsRefused({ userId: OTHER })).toBe(true);
    expect(mockInfoSilentFallback).not.toHaveBeenCalled();

    vi.useFakeTimers();
    try {
      const timer = startQuietWindowReporter({
        readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      });
      await vi.advanceTimersByTimeAsync(0);
      expect(mockLogWarn.mock.calls.at(-1)?.[1]).toMatch(
        /new_sessions_paused=1 refused_since_last=2$/,
      );
      clearInterval(timer);
    } finally {
      vi.useRealTimers();
    }
  });

  it("exemptionConfigured() ALWAYS returns false and warns once with length only (never value) when env is non-empty", () => {
    expect(exemptionConfigured()).toBe(false);
    expect(exemptionConfigured()).toBe(false);
    expect(mockMirrorWarnWithDebounce).toHaveBeenCalledTimes(1);
    const opts = mockMirrorWarnWithDebounce.mock.calls[0][1];
    expect(opts).toMatchObject({
      feature: "quiet-window",
      op: "exempt-config-disabled",
      extra: { length: EXEMPT.length },
    });
    expect(JSON.stringify(opts)).not.toContain(EXEMPT);
    expect(mockLogWarn).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(mockLogWarn.mock.calls[0])).not.toContain(EXEMPT);
  });

  it("exemptionConfigured() is silent when env is unset or empty", () => {
    delete process.env.QUIET_WINDOW_EXEMPT_USER_ID;
    expect(exemptionConfigured()).toBe(false);
    process.env.QUIET_WINDOW_EXEMPT_USER_ID = "";
    expect(exemptionConfigured()).toBe(false);
    expect(mockMirrorWarnWithDebounce).not.toHaveBeenCalled();
    expect(mockLogWarn).not.toHaveBeenCalled();
  });

  it("the reporter ALWAYS publishes exemptConfigured=false even when QUIET_WINDOW_EXEMPT_USER_ID is set", async () => {
    vi.useFakeTimers();
    try {
      const timer = startQuietWindowReporter({
        readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      });
      await vi.advanceTimersByTimeAsync(0);
      const payload = mockLogWarn.mock.calls.at(-1)?.[0] as Record<string, unknown>;
      expect(payload.exemptConfigured).toBe(false);
      expect(JSON.stringify(mockLogWarn.mock.calls.at(-1))).not.toContain(EXEMPT);
      clearInterval(timer);
    } finally {
      vi.useRealTimers();
    }
  });
});

describe("QUIET_WINDOW_MESSAGE", () => {
  it("tells the user existing work is safe and to retry, and promises no duration", () => {
    expect(QUIET_WINDOW_MESSAGE).toMatch(/existing work is safe/i);
    expect(QUIET_WINDOW_MESSAGE).toMatch(/try again later/i);
    expect(QUIET_WINDOW_MESSAGE).not.toMatch(/minute|hour|short/i);
  });
});

describe("formatLiveSessionsLine (counts only, fail-closed unknown)", () => {
  it("renders fixed key=value integers and the paused bit for authoritative valid inputs", () => {
    expect(formatLiveSessionsLine({ ccQueries: 2, legacySessions: 1 }, AUTH_OFF)).toBe(
      "agent_sessions_live=3 cc_queries=2 legacy_sessions=1 starting=0 new_sessions_paused=0 refused_since_last=0",
    );
    expect(formatLiveSessionsLine({ ccQueries: 0, legacySessions: 0 }, AUTH_ON)).toBe(
      "agent_sessions_live=0 cc_queries=0 legacy_sessions=0 starting=0 new_sessions_paused=1 refused_since_last=0",
    );
  });

  it("renders literal unknown (never 0) for NaN, negative, Infinity, non-integer, or non-number counts", () => {
    const line = formatLiveSessionsLine(
      { ccQueries: Number.NaN, legacySessions: -4 },
      AUTH_OFF,
    );
    expect(line).toBe(
      "agent_sessions_live=unknown cc_queries=unknown legacy_sessions=unknown starting=0 new_sessions_paused=0 refused_since_last=0",
    );
    expect(
      formatLiveSessionsLine({ ccQueries: 1.5, legacySessions: Number.POSITIVE_INFINITY }, AUTH_ON),
    ).toBe(
      "agent_sessions_live=unknown cc_queries=unknown legacy_sessions=unknown starting=0 new_sessions_paused=1 refused_since_last=0",
    );
  });

  it("renders unknown for null counts (thrown readCounts) and unknown flag reads", () => {
    expect(
      formatLiveSessionsLine(null, { status: "unknown", reason: "fallback" }),
    ).toBe(
      "agent_sessions_live=unknown cc_queries=unknown legacy_sessions=unknown starting=unknown new_sessions_paused=unknown refused_since_last=unknown",
    );
    expect(
      formatLiveSessionsLine(
        { ccQueries: 0, legacySessions: 0, startingSessions: 1, refusedSinceLast: 2 },
        { status: "unknown", reason: "stale" },
      ),
    ).toBe(
      "agent_sessions_live=1 cc_queries=0 legacy_sessions=0 starting=1 new_sessions_paused=unknown refused_since_last=2",
    );
  });

  it("caps valid large integers cleanly without scientific notation", () => {
    const line = formatLiveSessionsLine(
      { ccQueries: 5e9, legacySessions: 1, startingSessions: 0, refusedSinceLast: 5e9 },
      AUTH_OFF,
    );
    expect(line).toBe(
      "agent_sessions_live=1000000001 cc_queries=1000000000 legacy_sessions=1 starting=0 new_sessions_paused=0 refused_since_last=1000000000",
    );
    expect(line).not.toMatch(/e\+|Infinity|NaN/);
  });
});

describe("startQuietWindowReporter", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetQuietWindowCountersForTests();
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("emits once at start and then on every interval with authoritative flag state", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    const readCounts = vi.fn(() => ({ ccQueries: 1, legacySessions: 0 }));
    const timer = startQuietWindowReporter({ readCounts, intervalMs: 1000 });

    await vi.advanceTimersByTimeAsync(0);
    expect(mockLogWarn).toHaveBeenCalledTimes(1);
    expect(mockLogWarn.mock.calls[0][1]).toBe(
      "agent_sessions_live=1 cc_queries=1 legacy_sessions=0 starting=0 new_sessions_paused=1 refused_since_last=0",
    );

    await vi.advanceTimersByTimeAsync(2000);
    expect(mockLogWarn).toHaveBeenCalledTimes(3);
    clearInterval(timer);
  });

  it("a throwing counts source STILL emits a WARN unknown line (never silently skips emitOnce) and mirrors", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_OFF);
    const timer = startQuietWindowReporter({
      readCounts: () => {
        throw new Error("registry boom");
      },
      intervalMs: 1000,
    });
    await expect(vi.advanceTimersByTimeAsync(0)).resolves.not.toThrow();
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockLogWarn).toHaveBeenCalledTimes(1);
    expect(mockLogWarn.mock.calls[0][1]).toBe(
      "agent_sessions_live=unknown cc_queries=unknown legacy_sessions=unknown starting=0 new_sessions_paused=0 refused_since_last=0",
    );
    expect(mockLogWarn.mock.calls[0][0]).toMatchObject({
      agentSessionsLive: null,
      ccQueries: null,
      legacySessions: null,
      startingSessions: 0,
      newSessionsPaused: false,
      refusedSinceLast: 0,
      exemptConfigured: false,
      countsStatus: "error",
      flagStatus: "authoritative",
    });
    clearInterval(timer);
  });

  it("an unknown or throwing flag read in the reporter emits new_sessions_paused=unknown at WARN", async () => {
    mockReadPausedDetailed.mockRejectedValue(new Error("flagsmith down"));
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(mockLogWarn).toHaveBeenCalledTimes(1);
    expect(mockLogWarn.mock.calls[0][1]).toBe(
      "agent_sessions_live=0 cc_queries=0 legacy_sessions=0 starting=0 new_sessions_paused=unknown refused_since_last=0",
    );
    expect(mockLogWarn.mock.calls[0][0]).toMatchObject({
      newSessionsPaused: null,
      flagStatus: "unknown",
      flagReason: "error",
      countsStatus: "ok",
    });
    clearInterval(timer);
  });

  it("invalid counts emit countsStatus=invalid and null numeric fields (never 0)", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: Number.NaN, legacySessions: 1 }),
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(mockLogWarn).toHaveBeenCalledTimes(1);
    expect(mockLogWarn.mock.calls[0][1]).toBe(
      "agent_sessions_live=unknown cc_queries=unknown legacy_sessions=1 starting=0 new_sessions_paused=1 refused_since_last=0",
    );
    expect(mockLogWarn.mock.calls[0][0]).toMatchObject({
      agentSessionsLive: null,
      ccQueries: null,
      legacySessions: 1,
      countsStatus: "invalid",
      flagStatus: "authoritative",
    });
    clearInterval(timer);
  });

  it("the interval is unref'd so it cannot block shutdown", () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_OFF);
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      intervalMs: 1000,
    });
    expect((timer as unknown as { hasRef: () => boolean }).hasRef()).toBe(false);
    clearInterval(timer);
  });
});

describe("in-flight starts and refusal counts (review P2)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetQuietWindowCountersForTests();
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("trackSessionStart counts until released; release is idempotent and never goes negative", () => {
    const base = inFlightStartCount();
    const r1 = trackSessionStart();
    const r2 = trackSessionStart();
    expect(inFlightStartCount()).toBe(base + 2);
    r1();
    r1();
    expect(inFlightStartCount()).toBe(base + 1);
    r2();
    expect(inFlightStartCount()).toBe(base);
  });

  it("a start that passed the gate but has not registered keeps agent_sessions_live above 0 in the emitted line", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    const release = trackSessionStart();
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(String(mockLogWarn.mock.calls[0][1])).toMatch(
      /^agent_sessions_live=[1-9]\d* cc_queries=0 legacy_sessions=0 starting=[1-9]\d* /,
    );
    release();
    clearInterval(timer);
  });

  it("refused_since_last counts real refusals, resets on each emit, and the reporter's own read is not a refusal", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    await newAgentSessionsRefused();
    await newAgentSessionsRefused();
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(String(mockLogWarn.mock.calls[0][1])).toMatch(/refused_since_last=2$/);
    await vi.advanceTimersByTimeAsync(1000);
    expect(String(mockLogWarn.mock.calls[1][1])).toMatch(/refused_since_last=0$/);
    clearInterval(timer);
  });
});

describe("payload values and line grammar", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetQuietWindowCountersForTests();
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("the structured payload carries the SAME values as the message line (sum, paused bit, starting)", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    const release = trackSessionStart();
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 2, legacySessions: 1 }),
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(mockLogWarn.mock.calls[0][0]).toEqual({
      agentSessionsLive: 4,
      ccQueries: 2,
      legacySessions: 1,
      startingSessions: 1,
      newSessionsPaused: true,
      refusedSinceLast: 0,
      exemptConfigured: false,
      countsStatus: "ok",
      flagStatus: "authoritative",
    });
    expect(mockLogWarn.mock.calls[0][1]).toBe(
      "agent_sessions_live=4 cc_queries=2 legacy_sessions=1 starting=1 new_sessions_paused=1 refused_since_last=0",
    );
    release();
    clearInterval(timer);
  });

  it("hostile numeric readings render as literal unknown (never NaN, Infinity, sign, or silent 0)", () => {
    const unknownGrammar =
      /^agent_sessions_live=(?:\d+|unknown) cc_queries=(?:\d+|unknown) legacy_sessions=(?:\d+|unknown) starting=(?:\d+|unknown) new_sessions_paused=(?:[01]|unknown) refused_since_last=(?:\d+|unknown)$/;
    const hostile: unknown[] = [
      1.5,
      Number.POSITIVE_INFINITY,
      Number.NEGATIVE_INFINITY,
      Number.NaN,
      -3,
      "7",
      null,
      undefined,
    ];
    for (const v of hostile) {
      const line = formatLiveSessionsLine(
        {
          ccQueries: v as number,
          legacySessions: v as number,
          startingSessions: v as number,
          refusedSinceLast: v as number,
        },
        AUTH_OFF,
      );
      expect(line, `input ${String(v)}`).toMatch(unknownGrammar);
      expect(line, `input ${String(v)}`).toContain("agent_sessions_live=unknown");
      expect(line).not.toMatch(/Infinity|NaN|\.|e\+/);
    }
  });
});

describe("startQuietWindowReporter — optional worktree_lease_census tick (Vehicle #3, Ref #14081)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetQuietWindowCountersForTests();
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  const BOOT = {
    source: "web-host-key" as const,
    line: "host_identity source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    reportFallback: false,
    bootId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
    numericServerId: "123931471",
  };

  it("emits worktree_lease_census at WARN after agent_sessions_live when readLeaseCensus + hostBootReport are wired", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    const readLeaseCensus = vi.fn().mockResolvedValue({
      status: "ok",
      counts: {
        rosterHosts: { "web-3": 1, "web-2": 0 },
        rosterTotal: 1,
        fallbackHetzner: 0,
        fallbackMachine: 0,
        unrecognized: 0,
        liveTotal: 1,
      },
    });
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      readLeaseCensus,
      hostBootReport: BOOT,
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(mockLogWarn).toHaveBeenCalledTimes(2);
    expect(String(mockLogWarn.mock.calls[0][1])).toMatch(/^agent_sessions_live=0 /);
    expect(mockLogWarn.mock.calls[1][0]).toEqual({
      feature: "quiet-window",
      op: "lease-census",
      status: "ok",
      rosterHosts: { "web-3": 1, "web-2": 0 },
      rosterTotal: 1,
      fallbackHetzner: 0,
      fallbackMachine: 0,
      unrecognized: 0,
      liveTotal: 1,
      hostSource: "web-host-key",
      bootId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
      serverId: "123931471",
    });
    expect(String(mockLogWarn.mock.calls[1][1])).toBe(
      "worktree_lease_census status=ok roster_hosts=web-2:0,web-3:1 roster_total=1 fallback_hetzner=0 fallback_machine=0 unrecognized=0 live_total=1 host_source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    );
    clearInterval(timer);
  });

  it("defaultFormatLeaseCensusLine enforces HOST_KEY_RE parity (rejects leading-digit and 32-char keys, emits roster_hosts=none)", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_OFF);
    const readLeaseCensus = vi.fn().mockResolvedValue({
      status: "ok",
      counts: {
        rosterHosts: { "1web": 2, ["a".repeat(32)]: 3 },
        rosterTotal: 0,
        fallbackHetzner: 0,
        fallbackMachine: 0,
        unrecognized: 0,
        liveTotal: 0,
      },
    });
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      readLeaseCensus,
      hostBootReport: BOOT,
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(String(mockLogWarn.mock.calls[1][1])).toBe(
      "worktree_lease_census status=ok roster_hosts=none roster_total=0 fallback_hetzner=0 fallback_machine=0 unrecognized=0 live_total=0 host_source=web-host-key boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee server_id=123931471",
    );
    clearInterval(timer);
  });

  it("a throwing readLeaseCensus emits status=unknown at WARN with structured payload and NEVER suppresses agent_sessions_live", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_OFF);
    const readLeaseCensus = vi.fn().mockRejectedValue(new Error("lease db down"));
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 1, legacySessions: 0 }),
      readLeaseCensus,
      hostBootReport: BOOT,
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(mockLogWarn).toHaveBeenCalledTimes(2);
    expect(String(mockLogWarn.mock.calls[0][1])).toMatch(/^agent_sessions_live=1 /);
    expect(mockLogWarn.mock.calls[1][0]).toEqual({
      feature: "quiet-window",
      op: "lease-census",
      status: "unknown",
      reason: "db-error",
      hostSource: "web-host-key",
      bootId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
      serverId: "123931471",
    });
    expect(String(mockLogWarn.mock.calls[1][1])).toMatch(/^worktree_lease_census status=unknown reason=db-error /);
    expect(mockWarnSilentFallback).toHaveBeenCalled();
    clearInterval(timer);
  });

  it("mirrors countsStatus=invalid via warnSilentFallback and reporter no-client via mirrorWarnWithDebounce", async () => {
    mockReadPausedDetailed.mockResolvedValue({ status: "unknown", reason: "no-client" });
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: Number.NaN, legacySessions: 0 }),
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "quiet-window", op: "read-counts", extra: { countsStatus: "invalid" } }),
    );
    expect(mockMirrorWarnWithDebounce).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "quiet-window", op: "reporter-flag-read", extra: { reason: "no-client" } }),
      "quiet-window:reporter",
      "quiet-window:reporter-no-client",
    );
    clearInterval(timer);
  });

  it("single-flight guard skips spawning overlapping readLeaseCensus and emits status=unknown immediately on overlap", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_OFF);
    let resolveFirst!: (v: { status: "unknown"; reason: "db-error" }) => void;
    const readLeaseCensus = vi.fn().mockImplementation(
      () => new Promise((r) => { resolveFirst = r; }),
    );
    const timer = startQuietWindowReporter({
      readCounts: () => ({ ccQueries: 0, legacySessions: 0 }),
      readLeaseCensus,
      hostBootReport: BOOT,
      intervalMs: 1000,
    });
    await vi.advanceTimersByTimeAsync(0);
    expect(readLeaseCensus).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(1000);
    // Second tick must NOT spawn a 2nd overlapping query; emits unknown census immediately.
    expect(readLeaseCensus).toHaveBeenCalledTimes(1);
    expect(
      mockLogWarn.mock.calls.some(
        ([, line]) =>
          typeof line === "string" &&
          line.startsWith("worktree_lease_census status=unknown reason=db-error "),
      ),
    ).toBe(true);
    resolveFirst({ status: "unknown", reason: "db-error" });
    await vi.advanceTimersByTimeAsync(0);
    clearInterval(timer);
  });
});
