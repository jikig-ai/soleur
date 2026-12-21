import { beforeEach, describe, expect, it } from "vitest";

import {
  _resetRepoBindRateLimitsForTesting,
  repoBindRateLimited,
  repoBindRateLimitResponse,
} from "@/server/repo-bind-rate-limit";

describe("repo bind rate limit", () => {
  beforeEach(() => {
    _resetRepoBindRateLimitsForTesting();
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
});
