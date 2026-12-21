import { NextResponse } from "next/server";
import {
  SlidingWindowCounter,
  startPruneInterval,
} from "@/server/rate-limiter";

const bindLimiter = new SlidingWindowCounter({
  windowMs: 60_000,
  maxRequests: 5,
});
startPruneInterval(bindLimiter);

/** Five requests per route and user per minute accommodates connect retries (S12). */
export function repoBindRateLimited(route: string, userId: string): boolean {
  return !bindLimiter.isAllowed(`${route}:${userId}`);
}

export function repoBindRateLimitResponse(): NextResponse {
  return NextResponse.json(
    { error: "Too many requests. Please wait before trying again." },
    { status: 429, headers: { "Retry-After": "60" } },
  );
}

export function _resetRepoBindRateLimitsForTesting(): void {
  bindLimiter.reset();
}
