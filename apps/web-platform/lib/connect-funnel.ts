/** Canonical connect-funnel stages emitted from `/connect-repo`. */
export type ConnectFunnelStage =
  | "apply"
  | "install"
  | "refusal"
  | "abandonment";

/** Allowlisted prop-free Plausible goal names for the connect funnel. */
export type ConnectFunnelGoal =
  | "connect.funnel.apply"
  | "connect.funnel.install"
  | "connect.funnel.refusal"
  | "connect.funnel.abandonment";

const GOAL_BY_STAGE: Readonly<Record<ConnectFunnelStage, ConnectFunnelGoal>> = {
  apply: "connect.funnel.apply",
  install: "connect.funnel.install",
  refusal: "connect.funnel.refusal",
  abandonment: "connect.funnel.abandonment",
};

const STAGE_BY_GOAL: ReadonlyMap<string, ConnectFunnelStage> = new Map<
  string,
  ConnectFunnelStage
>([
  ["connect.funnel.apply", "apply"],
  ["connect.funnel.install", "install"],
  ["connect.funnel.refusal", "refusal"],
  ["connect.funnel.abandonment", "abandonment"],
]);

/** Ordered list of canonical connect-funnel Plausible goal names. */
export const CONNECT_FUNNEL_GOALS: readonly ConnectFunnelGoal[] = [
  "connect.funnel.apply",
  "connect.funnel.install",
  "connect.funnel.refusal",
  "connect.funnel.abandonment",
] as const;

/** Return the canonical Plausible goal name for a connect-funnel stage. */
export function connectFunnelGoal(stage: ConnectFunnelStage): ConnectFunnelGoal {
  return GOAL_BY_STAGE[stage];
}

/**
 * Resolve an incoming analytics goal to a canonical connect-funnel stage,
 * or return `null` when the goal is outside the connect-funnel allowlist.
 */
export function resolveConnectFunnelStage(
  goal: string,
): ConnectFunnelStage | null {
  return STAGE_BY_GOAL.get(goal) ?? null;
}
