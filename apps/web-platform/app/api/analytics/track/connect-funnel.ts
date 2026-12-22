import {
  SlidingWindowCounter,
  startPruneInterval,
} from "@/server/rate-limiter";

/** Canonical connect-funnel stages emitted from `/connect-repo`. */
export type ConnectFunnelStage =
  | "apply"
  | "install"
  | "refusal"
  | "abandonment";

/** Map from allowlisted prop-free Plausible goal name to canonical funnel stage. */
export const CONNECT_FUNNEL_STAGE_BY_GOAL = {
  "connect.funnel.apply": "apply",
  "connect.funnel.install": "install",
  "connect.funnel.refusal": "refusal",
  "connect.funnel.abandonment": "abandonment",
} as const satisfies Record<string, ConnectFunnelStage>;

/** Allowlisted connect-funnel Plausible goal names. */
export type ConnectFunnelGoal = keyof typeof CONNECT_FUNNEL_STAGE_BY_GOAL;

/** Ordered list of canonical connect-funnel Plausible goal names. */
export const CONNECT_FUNNEL_GOALS: readonly ConnectFunnelGoal[] = Object.keys(
  CONNECT_FUNNEL_STAGE_BY_GOAL,
) as ConnectFunnelGoal[];

/**
 * Resolve an incoming analytics goal to a canonical connect-funnel stage,
 * or return `null` when the goal is outside the connect-funnel allowlist.
 */
export function resolveConnectFunnelStage(
  goal: string,
): ConnectFunnelStage | null {
  if (Object.hasOwn(CONNECT_FUNNEL_STAGE_BY_GOAL, goal)) {
    return CONNECT_FUNNEL_STAGE_BY_GOAL[goal as ConnectFunnelGoal];
  }
  return null;
}

/**
 * Dedicated per-IP throttle (15 req/min) gating Better Stack `connect_funnel`
 * warn logs so an unauthenticated IP cannot exhaust daily log quota while
 * preserving normal `204` responses.
 */
export const connectFunnelLogThrottle = new SlidingWindowCounter({
  windowMs: 60_000,
  maxRequests: 15,
});

startPruneInterval(connectFunnelLogThrottle);

/** @internal Test-only reset for the connect-funnel warn-log throttle. */
export function __resetConnectFunnelLogThrottleForTest(): void {
  connectFunnelLogThrottle.reset();
}
