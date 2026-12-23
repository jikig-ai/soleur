import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { stripComments } from "./helpers/strip-comments";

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
  parsePositiveIntEnv,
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

  it("bounds retained timestamps on concurrent record() overshoot and computes exact Retry-After", () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-23T12:00:00Z"));
    const counter = new SlidingWindowCounter({ windowMs: 60_000, maxRequests: 2 });

    // Record 4 events spaced 5s apart: t=0, t=5s, t=10s, t=15s.
    // Dropping below maxRequests=2 requires t=10s to expire (55s from t=15s), NOT t=0 (45s).
    counter.record("k");
    vi.advanceTimersByTime(5_000);
    counter.record("k");
    vi.advanceTimersByTime(5_000);
    counter.record("k");
    vi.advanceTimersByTime(5_000);
    counter.record("k");

    expect(counter.isLimited("k")).toBe(true);
    expect(counter.retryAfterSeconds("k")).toBe(55);

    // At t=61s (after t=0 and t=5s expired, while t=10s and t=15s remain), still limited!
    vi.advanceTimersByTime(46_000);
    expect(counter.isLimited("k")).toBe(true);
    expect(counter.retryAfterSeconds("k")).toBe(9);

    // At t=71s (after t=10s expired, only t=15s remains), unlocked!
    vi.advanceTimersByTime(10_000);
    expect(counter.isLimited("k")).toBe(false);
  });
});

describe("parsePositiveIntEnv", () => {
  it("accepts strict positive decimal integers within max and fails closed on invalid inputs", () => {
    expect(parsePositiveIntEnv("42", 10, 100)).toBe(42);
    expect(parsePositiveIntEnv(" 100 ", 10, 100)).toBe(100);
    expect(parsePositiveIntEnv(undefined, 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("", 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("0", 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("-5", 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("1.5", 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("0x10", 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("1e2", 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("101", 10, 100)).toBe(10);
    expect(parsePositiveIntEnv("NaN", 10, 100)).toBe(10);
  });
});

describe("repo bind rate limit", () => {
  beforeEach(() => {
    _resetRepoBindRateLimitsForTesting();
    mockLogRateLimitRejection.mockReset();
  });

  afterEach(() => {
    _resetRepoBindRateLimitsForTesting();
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

  it("anchors limiter state on globalThis via Symbol.for and shares state across module re-evaluations", async () => {
    const key = Symbol.for("soleur.repoBindRateLimit.v1");
    expect((globalThis as Record<symbol, unknown>)[key]).toBeDefined();
    const userId = "user-shared-across-chunks";
    for (let i = 0; i < 10; i += 1) recordRepoConnectRefusal(userId);
    vi.resetModules();
    const reloaded = await import("@/server/repo-bind-rate-limit");
    expect(reloaded.repoRefusalRateLimited("setup", userId)).toBe(true);
    reloaded._resetRepoBindRateLimitsForTesting();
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
    const expectedHash = hashUserIdValue(userId);
    expect(mockLogRateLimitRejection).toHaveBeenCalledWith(
      "repo-connect-refusal",
      expectedHash,
      { route: "create", userIdHash: expectedHash, retryAfterSeconds: 900 },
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

describe("Guard 3 — repo-connect route refusal rate-limit wiring census (#14373)", () => {
  const APP_ROOT = resolve(__dirname, "..");
  const GATED_ROUTES = [
    "app/api/repo/create/route.ts",
    "app/api/repo/detect-installation/route.ts",
    "app/api/repo/install/route.ts",
    "app/api/repo/setup/route.ts",
  ] as const;
  // Explicitly non-refusal routes under app/api/repo/** (read-only / disconnect / fail-open eligibility).
  const NON_GATED_ROUTES = [
    "app/api/repo/app-info/route.ts",
    "app/api/repo/disconnect/route.ts",
    "app/api/repo/eligibility/route.ts",
    "app/api/repo/repos/route.ts",
    "app/api/repo/status/route.ts",
  ] as const;

  it("partitions every route under app/api/repo/** into gated or explicitly non-gated", () => {
    const entries = readdirSync(join(APP_ROOT, "app/api/repo"), {
      recursive: true,
    }) as string[];
    const actualRoutes = entries
      .filter((rel) => rel.endsWith("route.ts"))
      .map((rel) => `app/api/repo/${rel.replaceAll("\\", "/")}`)
      .sort();
    expect(actualRoutes).toEqual([...GATED_ROUTES, ...NON_GATED_ROUTES].sort());
  });

  it.each(GATED_ROUTES)(
    "%s checks repoRefusalRateLimited before repoBindRateLimited and calls recordRepoConnectRefusal",
    (relativePath) => {
      const raw = readFileSync(join(APP_ROOT, relativePath), "utf8");
      const code = stripComments(raw, relativePath);
      const refusalIdx = code.search(/\brepoRefusalRateLimited\s*\(/);
      const bindIdx = code.search(/\brepoBindRateLimited\s*\(/);
      const responseIdx = code.search(/\brepoRefusalRateLimitResponse\s*\(/);
      const recordIdx = code.search(/\brecordRepoConnectRefusal\s*\(/);

      expect(refusalIdx).toBeGreaterThan(-1);
      expect(bindIdx).toBeGreaterThan(-1);
      expect(responseIdx).toBeGreaterThan(-1);
      expect(recordIdx).toBeGreaterThan(-1);
      expect(refusalIdx).toBeLessThan(responseIdx);
      expect(responseIdx).toBeLessThan(bindIdx);
    },
  );
});
