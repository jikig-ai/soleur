/**
 * #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
 * `new-sessions-paused` is the quiet-window kill-switch.
 *
 * Contract: pure fail-closed discriminated reader (`readNewAgentSessionsPausedDetailed`).
 * Bare-boolean `isNewAgentSessionsPaused()` and the 10-minute `_pausedLastKnown` hold
 * are removed. Only a fresh authoritative Flagsmith answer (`{ status: "authoritative",
 * paused: false }`) allows new sessions; missing client (`no-client`), cold env-mirror
 * fallback (`fallback`), expired-cache fallback (`stale`), or unexpected throw (`error`)
 * return `{ status: "unknown", reason }`.
 */
import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";

// Override the partial mock in test/setup-node.ts so this suite tests the real implementation.
vi.unmock("@/lib/feature-flags/server");

const { mockGetIdentityFlags, mockFlagsmithCtor, mockMirrorWarnWithDebounce } = vi.hoisted(() => ({
  mockGetIdentityFlags: vi.fn(),
  mockFlagsmithCtor: vi.fn(),
  mockMirrorWarnWithDebounce: vi.fn(),
}));

vi.mock("flagsmith-nodejs", () => ({
  Flagsmith: mockFlagsmithCtor.mockImplementation(function (
    this: Record<string, unknown>,
  ) {
    this.getIdentityFlags = mockGetIdentityFlags;
  }),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
  mirrorWarnWithDebounce: mockMirrorWarnWithDebounce,
}));

import * as featureFlagsServer from "@/lib/feature-flags/server";
import {
  readNewAgentSessionsPausedDetailed,
  __resetFeatureFlagsForTests,
} from "@/lib/feature-flags/server";

const ORIGINAL_ENV = process.env;

beforeEach(() => {
  process.env = { ...ORIGINAL_ENV };
  delete process.env.FLAG_NEW_SESSIONS_PAUSED;
  delete process.env.FLAGSMITH_ENVIRONMENT_KEY;
  mockGetIdentityFlags.mockReset();
  mockFlagsmithCtor.mockReset();
  mockMirrorWarnWithDebounce.mockReset();
  mockFlagsmithCtor.mockImplementation(function (
    this: Record<string, unknown>,
  ) {
    this.getIdentityFlags = mockGetIdentityFlags;
  });
  __resetFeatureFlagsForTests();
});

afterEach(() => {
  process.env = ORIGINAL_ENV;
});

describe("readNewAgentSessionsPausedDetailed", () => {
  it("deletes bare-boolean isNewAgentSessionsPaused export completely", () => {
    expect("isNewAgentSessionsPaused" in featureFlagsServer).toBe(false);
  });

  it.each([
    ["unset", undefined],
    ["0", "0"],
    ["1", "1"],
  ])(
    "FLAGSMITH_ENVIRONMENT_KEY unset with FLAG_NEW_SESSIONS_PAUSED=%s -> unknown/no-client (env mirror never authorizes)",
    async (_label, envVal) => {
      if (envVal !== undefined) process.env.FLAG_NEW_SESSIONS_PAUSED = envVal;
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "unknown",
        reason: "no-client",
      });
    },
  );

  it("Flagsmith reachable and feature disabled/absent -> authoritative paused:false (even if env mirror=1)", async () => {
    process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
    process.env.FLAG_NEW_SESSIONS_PAUSED = "1";
    mockGetIdentityFlags.mockResolvedValue({
      isFeatureEnabled: () => false,
    });
    await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
      status: "authoritative",
      paused: false,
    });
  });

  it("Flagsmith reachable and feature enabled -> authoritative paused:true (even if env mirror=0)", async () => {
    process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
    process.env.FLAG_NEW_SESSIONS_PAUSED = "0";
    mockGetIdentityFlags.mockResolvedValue({
      isFeatureEnabled: (name: string) => name === "new-sessions-paused",
    });
    await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
      status: "authoritative",
      paused: true,
    });
  });

  it("asks Flagsmith with the anonymous prd identity (global, never per-user)", async () => {
    process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
    mockGetIdentityFlags.mockResolvedValue({ isFeatureEnabled: () => false });
    await readNewAgentSessionsPausedDetailed();
    expect(mockGetIdentityFlags).toHaveBeenCalledTimes(1);
    expect(mockGetIdentityFlags.mock.calls[0][0]).toBe("role:prd");
  });

  it("cold start with Flagsmith failing -> unknown/fallback (regardless of env mirror 0 or 1)", async () => {
    process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
    process.env.FLAG_NEW_SESSIONS_PAUSED = "0";
    mockGetIdentityFlags.mockRejectedValue(new Error("down"));
    await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
      status: "unknown",
      reason: "fallback",
    });

    __resetFeatureFlagsForTests();
    process.env.FLAG_NEW_SESSIONS_PAUSED = "1";
    await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
      status: "unknown",
      reason: "fallback",
    });
  });

  it("after authoritative paused:false, TTL expiry + Flagsmith timeout -> unknown/stale (NO 10-minute stale hold)", async () => {
    vi.useFakeTimers();
    try {
      process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
      process.env.FLAG_NEW_SESSIONS_PAUSED = "0";
      mockGetIdentityFlags.mockResolvedValueOnce({
        isFeatureEnabled: () => false,
      });
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "authoritative",
        paused: false,
      });

      vi.advanceTimersByTime(31_000);
      mockGetIdentityFlags.mockRejectedValueOnce(new Error("timeout"));
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "unknown",
        reason: "stale",
      });
    } finally {
      vi.useRealTimers();
    }
  });

  it("after authoritative paused:true, TTL expiry + Flagsmith timeout -> unknown/stale", async () => {
    vi.useFakeTimers();
    try {
      process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
      process.env.FLAG_NEW_SESSIONS_PAUSED = "0";
      mockGetIdentityFlags.mockResolvedValueOnce({
        isFeatureEnabled: (n: string) => n === "new-sessions-paused",
      });
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "authoritative",
        paused: true,
      });

      vi.advanceTimersByTime(31_000);
      mockGetIdentityFlags.mockRejectedValueOnce(new Error("timeout"));
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "unknown",
        reason: "stale",
      });
    } finally {
      vi.useRealTimers();
    }
  });

  it("recovers back to authoritative once Flagsmith answers after a stale window", async () => {
    vi.useFakeTimers();
    try {
      process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
      mockGetIdentityFlags.mockResolvedValueOnce({
        isFeatureEnabled: (n: string) => n === "new-sessions-paused",
      });
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "authoritative",
        paused: true,
      });

      vi.advanceTimersByTime(31_000);
      mockGetIdentityFlags.mockRejectedValueOnce(new Error("blip"));
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "unknown",
        reason: "stale",
      });

      vi.advanceTimersByTime(31_000);
      mockGetIdentityFlags.mockResolvedValueOnce({
        isFeatureEnabled: () => false,
      });
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "authoritative",
        paused: false,
      });
    } finally {
      vi.useRealTimers();
    }
  });

  it("unexpected throw during client initialization -> unknown/error and mirrors debounced to Sentry", async () => {
    process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
    mockFlagsmithCtor.mockImplementationOnce(function () {
      throw new Error("bad flagsmith client config");
    });
    await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
      status: "unknown",
      reason: "error",
    });
    expect(mockMirrorWarnWithDebounce).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({
        feature: "feature-flags",
        op: "readNewAgentSessionsPausedDetailed",
      }),
      expect.any(String),
      "flagsmith:new-sessions-paused-error",
    );
  });

  it("coalesces concurrent cold fetches (single-flight) and recovers from fallback after 5s negative TTL", async () => {
    vi.useFakeTimers();
    try {
      process.env.FLAGSMITH_ENVIRONMENT_KEY = "ser.test-key";
      let resolveFetch!: (v: { isFeatureEnabled: () => boolean }) => void;
      mockGetIdentityFlags.mockImplementationOnce(
        () => new Promise((r) => { resolveFetch = r; }),
      );

      const p1 = readNewAgentSessionsPausedDetailed();
      const p2 = readNewAgentSessionsPausedDetailed();
      expect(mockGetIdentityFlags).toHaveBeenCalledTimes(1);
      resolveFetch({ isFeatureEnabled: () => false });
      await expect(Promise.all([p1, p2])).resolves.toEqual([
        { status: "authoritative", paused: false },
        { status: "authoritative", paused: false },
      ]);

      // Advance past 30s authoritative TTL, fail once -> stale cached only for 5s negative TTL
      vi.advanceTimersByTime(31_000);
      mockGetIdentityFlags.mockRejectedValueOnce(new Error("brief blip"));
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "unknown",
        reason: "stale",
      });

      // Within 5s negative TTL, returns stale without re-dialing Flagsmith
      vi.advanceTimersByTime(2_000);
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "unknown",
        reason: "stale",
      });
      expect(mockGetIdentityFlags).toHaveBeenCalledTimes(2);

      // Past 5s negative TTL, re-probes Flagsmith and recovers to authoritative immediately
      vi.advanceTimersByTime(4_000);
      mockGetIdentityFlags.mockResolvedValueOnce({ isFeatureEnabled: () => false });
      await expect(readNewAgentSessionsPausedDetailed()).resolves.toEqual({
        status: "authoritative",
        paused: false,
      });
      expect(mockGetIdentityFlags).toHaveBeenCalledTimes(3);
    } finally {
      vi.useRealTimers();
    }
  });
});
