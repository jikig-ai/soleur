import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { mockLogRateLimitRejection } = vi.hoisted(() => ({
  mockLogRateLimitRejection: vi.fn(),
}));

vi.mock("@/server/rate-limiter", async () => {
  const actual = await vi.importActual<typeof import("@/server/rate-limiter")>(
    "@/server/rate-limiter",
  );
  return {
    ...actual,
    logRateLimitRejection: mockLogRateLimitRejection,
  };
});

import { SlidingWindowCounter } from "@/server/rate-limiter";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import {
  _resetRepoBindRateLimitsForTesting,
  recordRepoConnectRefusal,
  repoBindRateLimited,
  repoBindRateLimitResponse,
  repoRefusalRateLimited,
  repoRefusalRateLimitResponse,
} from "@/server/repo-bind-rate-limit";

describe("SlidingWindowCounter non-consuming refusal helpers", () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it("isLimited never consumes quota, record adds entries, and retryAfterSeconds clamps to window", () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-23T12:00:00Z"));
    const counter = new SlidingWindowCounter({ windowMs: 60_000, maxRequests: 2 });

    expect(counter.retryAfterSeconds("k")).toBe(1);
    for (let i = 0; i < 50; i += 1) {
      expect(counter.isLimited("k")).toBe(false);
    }
    expect(counter.size).toBe(0);

    counter.record("k");
    expect(counter.isLimited("k")).toBe(false);
    vi.advanceTimersByTime(10_000);
    counter.record("k");
    expect(counter.isLimited("k")).toBe(true);
    expect(counter.retryAfterSeconds("k")).toBe(50);

    vi.advanceTimersByTime(50_001);
    expect(counter.isLimited("k")).toBe(false);
    expect(counter.retryAfterSeconds("k")).toBe(10);
  });
});

describe("repo bind rate limit", () => {
  beforeEach(() => {
    _resetRepoBindRateLimitsForTesting();
    mockLogRateLimitRejection.mockReset();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it("allows five requests per route and user per minute, then returns 429", () => {
    const verdicts = Array.from({ length: 6 }, () =>
      repoBindRateLimited("install", "user-1"),
    );

    expect(verdicts).toEqual([false, false, false, false, false, true]);
    expect(repoBindRateLimitResponse().status).toBe(429);
  });

  it("tracks routes and users independently", () => {
    for (let index = 0; index < 5; index += 1) {
      expect(repoBindRateLimited("install", "user-1")).toBe(false);
    }

    expect(repoBindRateLimited("setup", "user-1")).toBe(false);
    expect(repoBindRateLimited("install", "user-2")).toBe(false);
    expect(repoBindRateLimited("install", "user-1")).toBe(true);
  });

  it("enforces cross-route 10 refusals / 15 min per user without charging checks and hashes userId in logs", () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-23T12:00:00Z"));
    const userId = "00000000-0000-4000-8000-000000000042";

    // Non-refusal checks never consume quota
    for (let i = 0; i < 25; i += 1) {
      expect(repoRefusalRateLimited("setup", userId)).toBe(false);
    }

    // 10 refusals spread across all four routes
    for (let i = 0; i < 4; i += 1) recordRepoConnectRefusal(userId);
    expect(repoRefusalRateLimited("install", userId)).toBe(false);
    for (let i = 0; i < 3; i += 1) recordRepoConnectRefusal(userId);
    expect(repoRefusalRateLimited("detect", userId)).toBe(false);
    for (let i = 0; i < 3; i += 1) recordRepoConnectRefusal(userId);

    // 11th request on any route is blocked and logs hashed userId (never raw userId)
    expect(repoRefusalRateLimited("create", userId)).toBe(true);
    expect(mockLogRateLimitRejection).toHaveBeenCalledTimes(1);
    expect(mockLogRateLimitRejection).toHaveBeenCalledWith(
      "repo-connect-refusal",
      hashUserIdValue(userId),
      { route: "create" },
    );
    expect(mockLogRateLimitRejection.mock.calls[0][1]).not.toContain(userId);

    const res = repoRefusalRateLimitResponse(userId);
    expect(res.status).toBe(429);
    const retryAfter = Number(res.headers.get("Retry-After"));
    expect(retryAfter).toBeGreaterThanOrEqual(1);
    expect(retryAfter).toBeLessThanOrEqual(900);

    // Independent user is unaffected
    expect(repoRefusalRateLimited("setup", "user-other")).toBe(false);

    // Window expiry restores access
    vi.advanceTimersByTime(15 * 60_000 + 1);
    expect(repoRefusalRateLimited("setup", userId)).toBe(false);
  });
});
