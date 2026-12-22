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

const STAGE_GOAL_ENTRIES = Object.entries(GOAL_BY_STAGE) as ReadonlyArray<
  readonly [ConnectFunnelStage, ConnectFunnelGoal]
>;

const STAGE_BY_GOAL: ReadonlyMap<string, ConnectFunnelStage> = new Map(
  STAGE_GOAL_ENTRIES.map(([stage, goal]) => [goal, stage]),
);

/** Ordered list of canonical connect-funnel Plausible goal names. */
export const CONNECT_FUNNEL_GOALS: readonly ConnectFunnelGoal[] =
  STAGE_GOAL_ENTRIES.map(([, goal]) => goal);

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
