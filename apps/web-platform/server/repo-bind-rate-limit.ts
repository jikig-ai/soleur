import { NextResponse } from "next/server";
import {
  SlidingWindowCounter,
  logRateLimitRejection,
  startPruneInterval,
} from "@/server/rate-limiter";
import { hashUserIdValue } from "@/server/userid-pseudonymize";

const MAX_REFUSAL_WINDOW_MS = 24 * 60 * 60_000;
const MAX_REFUSAL_PER_WINDOW = 10_000;

/** Strict positive decimal integer parser with fail-closed fallback and upper bound. */
export function parsePositiveIntEnv(
  raw: string | undefined,
  fallback: number,
  max: number,
): number {
  if (!raw || !/^[1-9]\d*$/.test(raw.trim())) return fallback;
  const parsed = Number(raw.trim());
  return Number.isSafeInteger(parsed) && parsed > 0 && parsed <= max
    ? parsed
    : fallback;
}

const DEFAULT_REFUSAL_WINDOW_MS = 15 * 60_000;
const DEFAULT_REFUSAL_MAX_PER_WINDOW = 10;

/** Sliding window duration (ms) for cross-route per-user repo-connect refusals (#14373). */
export const REPO_REFUSAL_WINDOW_MS = parsePositiveIntEnv(
  process.env.REPO_CONNECT_REFUSAL_WINDOW_MS,
  DEFAULT_REFUSAL_WINDOW_MS,
  MAX_REFUSAL_WINDOW_MS,
);
/** Maximum security/authorization refusals allowed per user per window across repo-connect routes (#14373). */
export const REPO_REFUSAL_MAX_PER_WINDOW = parsePositiveIntEnv(
  process.env.REPO_CONNECT_REFUSAL_MAX,
  DEFAULT_REFUSAL_MAX_PER_WINDOW,
  MAX_REFUSAL_PER_WINDOW,
);

interface RepoBindRateLimitState {
  bindLimiter: SlidingWindowCounter;
  refusalLimiter: SlidingWindowCounter;
}

// Anchor on globalThis so Next.js Turbopack route chunks and dev HMR share one
// cross-route refusal counter and register each prune interval only once.
const REPO_BIND_RATE_LIMIT_KEY = Symbol.for("soleur.repoBindRateLimit.v1");

function getRateLimitState(): RepoBindRateLimitState {
  const g = globalThis as unknown as Record<
    symbol,
    RepoBindRateLimitState | undefined
  >;
  if (!g[REPO_BIND_RATE_LIMIT_KEY]) {
    const bindLimiter = new SlidingWindowCounter({
      windowMs: 60_000,
      maxRequests: 5,
    });
    startPruneInterval(bindLimiter);

    /**
     * Cross-route per-user refusal limiter (#14373, CTO T2).
     * Complements the per-route 5 req/min burst limiter by capping sustained
     * security/authorization refusals across setup, install, detect-installation,
     * and create to 10 refusals per 15 minutes per authenticated user.
     */
    const refusalLimiter = new SlidingWindowCounter({
      windowMs: REPO_REFUSAL_WINDOW_MS,
      maxRequests: REPO_REFUSAL_MAX_PER_WINDOW,
    });
    startPruneInterval(refusalLimiter);

    g[REPO_BIND_RATE_LIMIT_KEY] = { bindLimiter, refusalLimiter };
  }
  return g[REPO_BIND_RATE_LIMIT_KEY];
}

const { bindLimiter, refusalLimiter } = getRateLimitState();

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

/**
 * Check whether this user has exhausted the cross-route refusal budget without
 * consuming quota. Logs rejections with a hashed user id (never raw userId).
 */
export function repoRefusalRateLimited(route: string, userId: string): boolean {
  if (!refusalLimiter.isLimited(userId)) {
    return false;
  }
  const userIdHash = hashUserIdValue(userId);
  logRateLimitRejection("repo-connect-refusal", userIdHash, {
    route,
    userIdHash,
    retryAfterSeconds: refusalLimiter.retryAfterSeconds(userId),
  });
  return true;
}

/** Record one security/authorization refusal for this user across repo-connect routes. */
export function recordRepoConnectRefusal(userId: string): void {
  refusalLimiter.record(userId);
}

/** 429 response for a tripped cross-route refusal rate limit with dynamic Retry-After. */
export function repoRefusalRateLimitResponse(userId: string): NextResponse {
  return NextResponse.json(
    { error: "Too many requests. Please wait before trying again." },
    {
      status: 429,
      headers: { "Retry-After": String(refusalLimiter.retryAfterSeconds(userId)) },
    },
  );
}

export function _resetRepoBindRateLimitsForTesting(): void {
  bindLimiter.reset();
  refusalLimiter.reset();
}
