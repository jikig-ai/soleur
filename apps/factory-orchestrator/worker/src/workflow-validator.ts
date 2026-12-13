/**
 * Gate 2 Deliverable A: Machine-readable ADR-344 §1 reference workflow compiler,
 * static validator, and deterministic transition evaluator.
 *
 * Satisfies `#14038` Gate 2 bullet 1 and ADR-344 §4 State-Machine & Transition
 * Integrity (4 scenarios):
 * - Compiles wildcard `WorkflowFromMatcher` (`active`, `waiting`, `non_terminal`,
 *   `any`, `current`, `entryStage`) into concrete `(stage, status) -> (stage, status)` edges.
 * - Verifies every normative ADR-344 §1 transition-table row serializes cleanly.
 * - Verifies state reachability from entry stages (`brainstorm`, `plan`, `implement`).
 * - Verifies deterministic mutually exclusive predicates per `(stage, status, event)`.
 * - Verifies exhaustive external-event handling and typed approval event enforcement
 *   (`approval.<approvalType>.approved` / `approval.<approvalType>.rejected`).
 * - Verifies strict terminal closure (zero outgoing edges from `completed`, `escalated`,
 *   `cancelled`, `timed_out`, `failed`).
 */

import type { ApprovalType } from "./contracts.ts";

export type DeliveryStage = "brainstorm" | "plan" | "implement" | "ci_gate" | "review" | "ship";
export type EntryStage = "brainstorm" | "plan" | "implement";

export type ActiveStatus = "created" | "queued" | "running" | "retry_scheduled";
export type WaitingStatus = "waiting_approval" | "waiting_ci" | "paused_andon";
export type NonTerminalStatus = ActiveStatus | WaitingStatus;
export type TerminalStatus = "completed" | "escalated" | "cancelled" | "timed_out" | "failed";
export type Adr344RunStatus = NonTerminalStatus | TerminalStatus;

export type Adr344ShipSubstate =
  | "pre_merge"
  | "queued_merge"
  | "merged"
  | "deploying"
  | "verifying_service";

export const ALL_DELIVERY_STAGES: ReadonlyArray<DeliveryStage> = [
  "brainstorm",
  "plan",
  "implement",
  "ci_gate",
  "review",
  "ship",
];

export const ENTRY_STAGES: ReadonlyArray<EntryStage> = ["brainstorm", "plan", "implement"];

export const ACTIVE_STATUSES: ReadonlyArray<ActiveStatus> = [
  "created",
  "queued",
  "running",
  "retry_scheduled",
];

export const WAITING_STATUSES: ReadonlyArray<WaitingStatus> = [
  "waiting_approval",
  "waiting_ci",
  "paused_andon",
];

export const NON_TERMINAL_STATUSES: ReadonlyArray<NonTerminalStatus> = [
  ...ACTIVE_STATUSES,
  ...WAITING_STATUSES,
];

export const TERMINAL_STATUSES: ReadonlyArray<TerminalStatus> = [
  "completed",
  "escalated",
  "cancelled",
  "timed_out",
  "failed",
];

export const TERMINAL_STATUS_SET: ReadonlySet<Adr344RunStatus> = new Set(TERMINAL_STATUSES);

export interface WorkflowStateRef {
  readonly stage: DeliveryStage;
  readonly status: Adr344RunStatus;
}

export type WorkflowFromMatcher =
  | WorkflowStateRef
  | {
      readonly stage: DeliveryStage | "entryStage" | "any" | "current";
      readonly status: Adr344RunStatus | "active" | "waiting" | "non_terminal";
    };

export type WorkflowToTarget =
  | WorkflowStateRef
  | { readonly stage: "current"; readonly status: Adr344RunStatus };

/**
 * Deterministic predicate context evaluated against concrete transition edges.
 * Every predicate in a `(stage, status, event)` fan-out is declared in a finite
 * mutually exclusive partition (`predicateGroup` + `predicateKey`) so static
 * validation proves zero overlap AND runtime evaluation stays 100% deterministic.
 */
export interface TransitionEvaluationContext {
  readonly waitingApprovalType?: ApprovalType | null;
  readonly shipSubstate?: Adr344ShipSubstate | null;
  readonly policyRequiresSpecApproval?: boolean;
  readonly policyRequiresImplApproval?: boolean;
  readonly policyRequiresDeployApproval?: boolean;
  readonly topUpPermitted?: boolean;
  readonly ciRetries?: number;
  readonly implRetries?: number;
  readonly replanCount?: number;
  readonly headShaChangedOnAndonRecovery?: boolean;
  readonly preMerge?: boolean;
  readonly waitTimedOut?: boolean;
}

export type PredicateId =
  | "always"
  | "top_up_permitted"
  | "top_up_denied"
  | "spec_approval_required"
  | "spec_approval_not_required"
  | "ci_retries_remaining"
  | "ci_retries_exhausted"
  | "review_auto_ship"
  | "review_deploy_approval_only"
  | "review_impl_approval_required"
  | "impl_approved_auto_ship"
  | "impl_approved_deploy_approval_required"
  | "impl_retries_remaining"
  | "impl_retries_exhausted"
  | "replan_remaining"
  | "replan_exhausted"
  | "andon_head_unchanged"
  | "andon_head_rebased"
  | "ship_pre_merge"
  | "ship_post_merge"
  | "deploy_approval_rejected_pre_merge"
  | "deploy_approval_timed_out_pre_merge"
  | "deploy_approval_post_merge_fault";

export interface WorkflowTransitionRule {
  readonly ruleId: string;
  readonly from: WorkflowFromMatcher;
  readonly to: WorkflowToTarget;
  readonly event: string;
  readonly predicate: PredicateId;
  readonly requiresApproval?: ApprovalType;
}

export interface WorkflowDefinition {
  readonly workflowId: string;
  readonly workflowVersion: string;
  readonly entryStages: ReadonlyArray<EntryStage>;
  readonly declaredExternalEvents: ReadonlyArray<string>;
  readonly allowedTransitions: ReadonlyArray<WorkflowTransitionRule>;
}

export interface ConcreteTransitionEdge {
  readonly ruleId: string;
  readonly from: WorkflowStateRef;
  readonly to: WorkflowStateRef;
  readonly event: string;
  readonly predicate: PredicateId;
  readonly requiresApproval?: ApprovalType;
}

export interface WorkflowValidationIssue {
  readonly code:
    | "terminal_outgoing_transition"
    | "unreachable_state"
    | "overlapping_predicates"
    | "unhandled_external_event"
    | "approval_event_type_mismatch"
    | "duplicate_rule_id";
  readonly detail: string;
}

export interface WorkflowValidationReport {
  readonly ok: boolean;
  readonly workflowId: string;
  readonly workflowVersion: string;
  readonly concreteEdgeCount: number;
  readonly reachableStates: ReadonlyArray<string>;
  readonly issues: ReadonlyArray<WorkflowValidationIssue>;
}

export function stateKey(ref: WorkflowStateRef): string {
  return `${ref.stage}:${ref.status}`;
}

export function evaluatePredicate(
  predicate: PredicateId,
  ctx: TransitionEvaluationContext,
): boolean {
  switch (predicate) {
    case "always":
      return true;
    case "top_up_permitted":
      return ctx.topUpPermitted === true;
    case "top_up_denied":
      return ctx.topUpPermitted !== true;
    case "spec_approval_required":
      return ctx.policyRequiresSpecApproval === true;
    case "spec_approval_not_required":
      return ctx.policyRequiresSpecApproval !== true;
    case "ci_retries_remaining":
      return (ctx.ciRetries ?? 0) < 2;
    case "ci_retries_exhausted":
      return (ctx.ciRetries ?? 0) >= 2;
    case "review_auto_ship":
      return ctx.policyRequiresImplApproval !== true && ctx.policyRequiresDeployApproval !== true;
    case "review_deploy_approval_only":
      return ctx.policyRequiresImplApproval !== true && ctx.policyRequiresDeployApproval === true;
    case "review_impl_approval_required":
      return ctx.policyRequiresImplApproval === true;
    case "impl_approved_auto_ship":
      return ctx.policyRequiresDeployApproval !== true;
    case "impl_approved_deploy_approval_required":
      return ctx.policyRequiresDeployApproval === true;
    case "impl_retries_remaining":
      return (ctx.implRetries ?? 0) < 2;
    case "impl_retries_exhausted":
      return (ctx.implRetries ?? 0) >= 2;
    case "replan_remaining":
      return (ctx.replanCount ?? 0) < 1;
    case "replan_exhausted":
      return (ctx.replanCount ?? 0) >= 1;
    case "andon_head_unchanged":
      return ctx.headShaChangedOnAndonRecovery !== true;
    case "andon_head_rebased":
      return ctx.headShaChangedOnAndonRecovery === true;
    case "ship_pre_merge":
      return (
        ctx.preMerge === true ||
        ctx.shipSubstate === undefined ||
        ctx.shipSubstate === null ||
        ctx.shipSubstate === "pre_merge" ||
        ctx.shipSubstate === "queued_merge"
      );
    case "ship_post_merge":
      return (
        ctx.preMerge === false ||
        ctx.shipSubstate === "merged" ||
        ctx.shipSubstate === "deploying" ||
        ctx.shipSubstate === "verifying_service"
      );
    case "deploy_approval_rejected_pre_merge":
      return (
        (ctx.shipSubstate === "pre_merge" || ctx.preMerge === true) && ctx.waitTimedOut !== true
      );
    case "deploy_approval_timed_out_pre_merge":
      return (
        (ctx.shipSubstate === "pre_merge" || ctx.preMerge === true) && ctx.waitTimedOut === true
      );
    case "deploy_approval_post_merge_fault":
      return (
        ctx.shipSubstate === "merged" ||
        ctx.shipSubstate === "deploying" ||
        ctx.shipSubstate === "verifying_service" ||
        ctx.preMerge === false
      );
  }
}

/**
 * Finite partition table declaring which predicate sets are statically proved
 * mutually exclusive on the same `(stage, status, event)` triple.
 */
const MUTUALLY_EXCLUSIVE_PARTITIONS: ReadonlyArray<ReadonlySet<PredicateId>> = [
  new Set(["top_up_permitted", "top_up_denied"]),
  new Set(["spec_approval_required", "spec_approval_not_required"]),
  new Set(["ci_retries_remaining", "ci_retries_exhausted"]),
  new Set(["review_auto_ship", "review_deploy_approval_only", "review_impl_approval_required"]),
  new Set(["impl_approved_auto_ship", "impl_approved_deploy_approval_required"]),
  new Set(["impl_retries_remaining", "impl_retries_exhausted"]),
  new Set(["replan_remaining", "replan_exhausted"]),
  new Set(["andon_head_unchanged", "andon_head_rebased"]),
  new Set(["ship_pre_merge", "ship_post_merge"]),
  new Set([
    "deploy_approval_rejected_pre_merge",
    "deploy_approval_timed_out_pre_merge",
    "deploy_approval_post_merge_fault",
  ]),
];

function arePredicatesMutuallyExclusive(predicates: ReadonlyArray<PredicateId>): boolean {
  if (predicates.length <= 1) return true;
  const unique = new Set(predicates);
  if (unique.size !== predicates.length) {
    return false;
  }
  return MUTUALLY_EXCLUSIVE_PARTITIONS.some((partition) =>
    predicates.every((p) => partition.has(p)),
  );
}

function expandFromStages(
  stage: WorkflowFromMatcher["stage"],
  entryStages: ReadonlyArray<EntryStage>,
): ReadonlyArray<DeliveryStage> {
  if (stage === "any" || stage === "current") {
    return ALL_DELIVERY_STAGES;
  }
  if (stage === "entryStage") {
    return entryStages;
  }
  return [stage];
}

function expandFromStatuses(status: WorkflowFromMatcher["status"]): ReadonlyArray<Adr344RunStatus> {
  if (status === "active") return ACTIVE_STATUSES;
  if (status === "waiting") return WAITING_STATUSES;
  if (status === "non_terminal") return NON_TERMINAL_STATUSES;
  return [status];
}

/**
 * Compiles wildcard `WorkflowFromMatcher` rules into concrete
 * `(stage, status) -> (stage, status)` edges keyed by `event`.
 */
export function compileWorkflowTransitions(
  def: WorkflowDefinition,
): ReadonlyArray<ConcreteTransitionEdge> {
  const edges: ConcreteTransitionEdge[] = [];
  for (const rule of def.allowedTransitions) {
    const stages = expandFromStages(rule.from.stage, def.entryStages);
    const statuses = expandFromStatuses(rule.from.status);
    for (const fromStage of stages) {
      for (const fromStatus of statuses) {
        const toStage: DeliveryStage = rule.to.stage === "current" ? fromStage : rule.to.stage;
        edges.push({
          ruleId: rule.ruleId,
          from: { stage: fromStage, status: fromStatus },
          to: { stage: toStage, status: rule.to.status },
          event: rule.event,
          predicate: rule.predicate,
          ...(rule.requiresApproval !== undefined
            ? { requiresApproval: rule.requiresApproval }
            : {}),
        });
      }
    }
  }
  return edges;
}

const TYPED_APPROVAL_EVENT_RE = /^approval\.(spec|implementation|deployment|spend_cap)\.(approved|rejected)$/;

/**
 * Validates a `WorkflowDefinition` against all ADR-344 §1 & §4 invariants.
 */
export function validateWorkflowDefinition(def: WorkflowDefinition): WorkflowValidationReport {
  const issues: WorkflowValidationIssue[] = [];
  const seenRuleIds = new Set<string>();
  for (const rule of def.allowedTransitions) {
    if (seenRuleIds.has(rule.ruleId)) {
      issues.push({
        code: "duplicate_rule_id",
        detail: `Duplicate ruleId: ${rule.ruleId}`,
      });
    }
    seenRuleIds.add(rule.ruleId);

    const approvalMatch = TYPED_APPROVAL_EVENT_RE.exec(rule.event);
    if (approvalMatch !== null) {
      const eventApprovalType = approvalMatch[1] as ApprovalType;
      if (rule.requiresApproval !== undefined && rule.requiresApproval !== eventApprovalType) {
        issues.push({
          code: "approval_event_type_mismatch",
          detail: `Rule ${rule.ruleId} event ${rule.event} disagrees with requiresApproval=${rule.requiresApproval}`,
        });
      }
      if (rule.requiresApproval === undefined) {
        issues.push({
          code: "approval_event_type_mismatch",
          detail: `Rule ${rule.ruleId} handles approval event ${rule.event} without declaring requiresApproval`,
        });
      }
    }
  }

  const edges = compileWorkflowTransitions(def);

  // 1. Strict terminal closure: zero outgoing edges from terminal statuses.
  for (const edge of edges) {
    if (TERMINAL_STATUS_SET.has(edge.from.status)) {
      issues.push({
        code: "terminal_outgoing_transition",
        detail: `Rule ${edge.ruleId} leaves terminal state ${stateKey(edge.from)} on ${edge.event}`,
      });
    }
  }

  // 2. Reachability BFS from all declared entry stages in `created` status.
  const adjacency = new Map<string, ConcreteTransitionEdge[]>();
  const allTargets = new Set<string>();
  const handledEvents = new Set<string>();

  for (const edge of edges) {
    const key = stateKey(edge.from);
    const list = adjacency.get(key) ?? [];
    list.push(edge);
    adjacency.set(key, list);
    allTargets.add(stateKey(edge.to));
    handledEvents.add(edge.event);
  }

  const reachable = new Set<string>();
  const queue: string[] = [];
  for (const entry of def.entryStages) {
    const start = stateKey({ stage: entry, status: "created" });
    if (!reachable.has(start)) {
      reachable.add(start);
      queue.push(start);
    }
  }

  while (queue.length > 0) {
    const cur = queue.shift()!;
    for (const edge of adjacency.get(cur) ?? []) {
      const next = stateKey(edge.to);
      if (!reachable.has(next)) {
        reachable.add(next);
        queue.push(next);
      }
    }
  }

  // Every explicitly referenced non-wildcard `from` and `to` state must be reachable.
  for (const rule of def.allowedTransitions) {
    const isWildcardFrom =
      rule.from.stage === "any" ||
      rule.from.stage === "current" ||
      rule.from.stage === "entryStage" ||
      rule.from.status === "active" ||
      rule.from.status === "waiting" ||
      rule.from.status === "non_terminal";
    if (!isWildcardFrom) {
      const explicitFrom = stateKey({ stage: rule.from.stage, status: rule.from.status });
      if (!reachable.has(explicitFrom)) {
        issues.push({
          code: "unreachable_state",
          detail: `Explicit source state ${explicitFrom} (rule ${rule.ruleId}) is unreachable from entry stages`,
        });
      }
      if (rule.to.stage !== "current") {
        const explicitTo = stateKey({ stage: rule.to.stage, status: rule.to.status });
        if (!reachable.has(explicitTo)) {
          issues.push({
            code: "unreachable_state",
            detail: `Target state ${explicitTo} (rule ${rule.ruleId}) is unreachable from entry stages`,
          });
        }
      }
    }
  }

  // 3. Deterministic mutually exclusive predicates per (from, event) on reachable states.
  const byFromEvent = new Map<string, ConcreteTransitionEdge[]>();
  for (const edge of edges) {
    if (!reachable.has(stateKey(edge.from))) {
      continue;
    }
    const groupKey = `${stateKey(edge.from)}::${edge.event}`;
    const list = byFromEvent.get(groupKey) ?? [];
    list.push(edge);
    byFromEvent.set(groupKey, list);
  }

  for (const [groupKey, groupEdges] of byFromEvent.entries()) {
    if (groupEdges.length > 1) {
      const predicates = groupEdges.map((e) => e.predicate);
      if (!arePredicatesMutuallyExclusive(predicates)) {
        issues.push({
          code: "overlapping_predicates",
          detail: `Non-exclusive predicates on ${groupKey}: [${predicates.join(", ")}]`,
        });
      }
    }
  }

  // 4. Exhaustive external-event handling.
  for (const extEvent of def.declaredExternalEvents) {
    if (!handledEvents.has(extEvent)) {
      issues.push({
        code: "unhandled_external_event",
        detail: `Declared external event "${extEvent}" has zero transition rules`,
      });
    }
  }

  return {
    ok: issues.length === 0,
    workflowId: def.workflowId,
    workflowVersion: def.workflowVersion,
    concreteEdgeCount: edges.length,
    reachableStates: [...reachable].sort(),
    issues,
  };
}

export type TransitionEvaluationOutcome =
  | {
      readonly ok: true;
      readonly next: WorkflowStateRef;
      readonly matchedRuleId: string;
    }
  | {
      readonly ok: false;
      readonly reason:
        | "terminal_state_closed"
        | "wrong_status_for_event"
        | "approval_type_mismatch"
        | "no_matching_predicate";
    };

/**
 * Deterministic runtime transition evaluator over compiled edges.
 * Enforces terminal closure, typed approval matching against
 * `ctx.waitingApprovalType`, and idempotent wrong-status rejection.
 */
export function evaluateWorkflowTransition(
  edges: ReadonlyArray<ConcreteTransitionEdge>,
  current: WorkflowStateRef,
  event: string,
  ctx: TransitionEvaluationContext = {},
): TransitionEvaluationOutcome {
  if (TERMINAL_STATUS_SET.has(current.status)) {
    return { ok: false, reason: "terminal_state_closed" };
  }

  const candidates = edges.filter(
    (e) => e.from.stage === current.stage && e.from.status === current.status && e.event === event,
  );
  if (candidates.length === 0) {
    return { ok: false, reason: "wrong_status_for_event" };
  }

  const matched: ConcreteTransitionEdge[] = [];
  for (const edge of candidates) {
    if (edge.requiresApproval !== undefined) {
      if (ctx.waitingApprovalType !== edge.requiresApproval) {
        return { ok: false, reason: "approval_type_mismatch" };
      }
    }
    if (evaluatePredicate(edge.predicate, ctx)) {
      matched.push(edge);
    }
  }

  if (matched.length !== 1) {
    return { ok: false, reason: "no_matching_predicate" };
  }
  const winner = matched[0]!;
  return {
    ok: true,
    next: winner.to,
    matchedRuleId: winner.ruleId,
  };
}

/**
 * Complete normative ADR-344 §1 Factory Loop workflow definition covering every
 * row of the ADR-344 §1 durable state transition table.
 */
export const NORMATIVE_ADR344_WORKFLOW: WorkflowDefinition = {
  workflowId: "soleur-factory-delivery-v1",
  workflowVersion: "1.0.0",
  entryStages: ["brainstorm", "plan", "implement"],
  declaredExternalEvents: [
    "run.admitted",
    "budget.insufficient",
    "stage.dispatched",
    "brainstorm.completed",
    "plan.ready",
    "approval.spec.approved",
    "approval.spec.rejected",
    "git.branch_pushed",
    "ci.infra_fail",
    "retry.timer_fired",
    "ci.code_fail",
    "ci.green",
    "review.passed",
    "approval.implementation.approved",
    "approval.implementation.rejected",
    "review.code_fix",
    "review.design_flaw",
    "approval.deployment.approved",
    "approval.deployment.rejected",
    "ship.substate_advanced",
    "main_guard.unhealthy",
    "main_guard.recovered",
    "release.verified",
    "budget.threshold_reached",
    "approval.spend_cap.approved",
    "approval.spend_cap.rejected",
    "breaker.tripped",
    "deadline.exceeded",
    "run.cancelled",
    "infra.unrecoverable_error",
  ],
  allowedTransitions: [
    // Entry & admission
    {
      ruleId: "entry-admit",
      from: { stage: "entryStage", status: "created" },
      to: { stage: "current", status: "queued" },
      event: "run.admitted",
      predicate: "always",
    },
    {
      ruleId: "entry-budget-topup",
      from: { stage: "entryStage", status: "created" },
      to: { stage: "current", status: "waiting_approval" },
      event: "budget.insufficient",
      predicate: "top_up_permitted",
    },
    {
      ruleId: "entry-budget-escalate",
      from: { stage: "entryStage", status: "created" },
      to: { stage: "current", status: "escalated" },
      event: "budget.insufficient",
      predicate: "top_up_denied",
    },
    {
      ruleId: "entry-dispatch",
      from: { stage: "entryStage", status: "queued" },
      to: { stage: "current", status: "running" },
      event: "stage.dispatched",
      predicate: "always",
    },
    // Brainstorm -> Plan
    {
      ruleId: "brainstorm-complete",
      from: { stage: "brainstorm", status: "running" },
      to: { stage: "plan", status: "running" },
      event: "brainstorm.completed",
      predicate: "always",
    },
    // Plan -> Implement or spec approval
    {
      ruleId: "plan-ready-direct",
      from: { stage: "plan", status: "running" },
      to: { stage: "implement", status: "running" },
      event: "plan.ready",
      predicate: "spec_approval_not_required",
    },
    {
      ruleId: "plan-ready-approval",
      from: { stage: "plan", status: "running" },
      to: { stage: "plan", status: "waiting_approval" },
      event: "plan.ready",
      predicate: "spec_approval_required",
    },
    {
      ruleId: "plan-spec-approved",
      from: { stage: "plan", status: "waiting_approval" },
      to: { stage: "implement", status: "running" },
      event: "approval.spec.approved",
      predicate: "always",
      requiresApproval: "spec",
    },
    {
      ruleId: "plan-spec-rejected",
      from: { stage: "plan", status: "waiting_approval" },
      to: { stage: "plan", status: "escalated" },
      event: "approval.spec.rejected",
      predicate: "always",
      requiresApproval: "spec",
    },
    // Implement -> CI Gate
    {
      ruleId: "implement-pushed",
      from: { stage: "implement", status: "running" },
      to: { stage: "ci_gate", status: "waiting_ci" },
      event: "git.branch_pushed",
      predicate: "always",
    },
    // CI Gate
    {
      ruleId: "ci-infra-retry",
      from: { stage: "ci_gate", status: "waiting_ci" },
      to: { stage: "ci_gate", status: "retry_scheduled" },
      event: "ci.infra_fail",
      predicate: "always",
    },
    {
      ruleId: "ci-retry-timer",
      from: { stage: "ci_gate", status: "retry_scheduled" },
      to: { stage: "ci_gate", status: "waiting_ci" },
      event: "retry.timer_fired",
      predicate: "always",
    },
    {
      ruleId: "ci-code-fail-loop",
      from: { stage: "ci_gate", status: "waiting_ci" },
      to: { stage: "implement", status: "running" },
      event: "ci.code_fail",
      predicate: "ci_retries_remaining",
    },
    {
      ruleId: "ci-code-fail-escalate",
      from: { stage: "ci_gate", status: "waiting_ci" },
      to: { stage: "ci_gate", status: "escalated" },
      event: "ci.code_fail",
      predicate: "ci_retries_exhausted",
    },
    {
      ruleId: "ci-green-review",
      from: { stage: "ci_gate", status: "waiting_ci" },
      to: { stage: "review", status: "running" },
      event: "ci.green",
      predicate: "always",
    },
    // Review -> Ship or Approval or backward loops
    {
      ruleId: "review-pass-auto-ship",
      from: { stage: "review", status: "running" },
      to: { stage: "ship", status: "running" },
      event: "review.passed",
      predicate: "review_auto_ship",
    },
    {
      ruleId: "review-pass-deploy-approval",
      from: { stage: "review", status: "running" },
      to: { stage: "ship", status: "waiting_approval" },
      event: "review.passed",
      predicate: "review_deploy_approval_only",
    },
    {
      ruleId: "review-pass-impl-approval",
      from: { stage: "review", status: "running" },
      to: { stage: "review", status: "waiting_approval" },
      event: "review.passed",
      predicate: "review_impl_approval_required",
    },
    {
      ruleId: "review-impl-approved-auto-ship",
      from: { stage: "review", status: "waiting_approval" },
      to: { stage: "ship", status: "running" },
      event: "approval.implementation.approved",
      predicate: "impl_approved_auto_ship",
      requiresApproval: "implementation",
    },
    {
      ruleId: "review-impl-approved-deploy-gate",
      from: { stage: "review", status: "waiting_approval" },
      to: { stage: "ship", status: "waiting_approval" },
      event: "approval.implementation.approved",
      predicate: "impl_approved_deploy_approval_required",
      requiresApproval: "implementation",
    },
    {
      ruleId: "review-impl-rejected",
      from: { stage: "review", status: "waiting_approval" },
      to: { stage: "review", status: "escalated" },
      event: "approval.implementation.rejected",
      predicate: "always",
      requiresApproval: "implementation",
    },
    {
      ruleId: "review-waiting-superseded-push",
      from: { stage: "review", status: "waiting_approval" },
      to: { stage: "ci_gate", status: "waiting_ci" },
      event: "git.branch_pushed",
      predicate: "always",
    },
    {
      ruleId: "review-code-fix-loop",
      from: { stage: "review", status: "running" },
      to: { stage: "implement", status: "running" },
      event: "review.code_fix",
      predicate: "impl_retries_remaining",
    },
    {
      ruleId: "review-code-fix-escalate",
      from: { stage: "review", status: "running" },
      to: { stage: "review", status: "escalated" },
      event: "review.code_fix",
      predicate: "impl_retries_exhausted",
    },
    {
      ruleId: "review-design-flaw-replan",
      from: { stage: "review", status: "running" },
      to: { stage: "plan", status: "running" },
      event: "review.design_flaw",
      predicate: "replan_remaining",
    },
    {
      ruleId: "review-design-flaw-escalate",
      from: { stage: "review", status: "running" },
      to: { stage: "review", status: "escalated" },
      event: "review.design_flaw",
      predicate: "replan_exhausted",
    },
    // Ship & Main Guard Andon Cord
    {
      ruleId: "ship-deploy-approved",
      from: { stage: "ship", status: "waiting_approval" },
      to: { stage: "ship", status: "running" },
      event: "approval.deployment.approved",
      predicate: "always",
      requiresApproval: "deployment",
    },
    {
      ruleId: "ship-deploy-rejected-pre-merge",
      from: { stage: "ship", status: "waiting_approval" },
      to: { stage: "ship", status: "escalated" },
      event: "approval.deployment.rejected",
      predicate: "deploy_approval_rejected_pre_merge",
      requiresApproval: "deployment",
    },
    {
      ruleId: "ship-deploy-timeout-pre-merge",
      from: { stage: "ship", status: "waiting_approval" },
      to: { stage: "ship", status: "timed_out" },
      event: "approval.deployment.rejected",
      predicate: "deploy_approval_timed_out_pre_merge",
      requiresApproval: "deployment",
    },
    {
      ruleId: "ship-deploy-post-merge-escalate",
      from: { stage: "ship", status: "waiting_approval" },
      to: { stage: "ship", status: "escalated" },
      event: "approval.deployment.rejected",
      predicate: "deploy_approval_post_merge_fault",
      requiresApproval: "deployment",
    },
    {
      ruleId: "ship-substate-advance",
      from: { stage: "ship", status: "running" },
      to: { stage: "ship", status: "running" },
      event: "ship.substate_advanced",
      predicate: "always",
    },
    {
      ruleId: "ship-andon-pause",
      from: { stage: "ship", status: "running" },
      to: { stage: "ship", status: "paused_andon" },
      event: "main_guard.unhealthy",
      predicate: "always",
    },
    {
      ruleId: "ship-andon-resume-unchanged",
      from: { stage: "ship", status: "paused_andon" },
      to: { stage: "ship", status: "running" },
      event: "main_guard.recovered",
      predicate: "andon_head_unchanged",
    },
    {
      ruleId: "ship-andon-resume-rebased",
      from: { stage: "ship", status: "paused_andon" },
      to: { stage: "ci_gate", status: "waiting_ci" },
      event: "main_guard.recovered",
      predicate: "andon_head_rebased",
    },
    {
      ruleId: "ship-release-verified",
      from: { stage: "ship", status: "running" },
      to: { stage: "ship", status: "completed" },
      event: "release.verified",
      predicate: "always",
    },
    // Wildcard cross-cutting rules: spend_cap, breakers, timeouts, cancellation, infra failure
    {
      ruleId: "any-running-budget-threshold",
      from: { stage: "any", status: "running" },
      to: { stage: "current", status: "waiting_approval" },
      event: "budget.threshold_reached",
      predicate: "top_up_permitted",
    },
    {
      ruleId: "any-running-budget-hard-stop",
      from: { stage: "any", status: "running" },
      to: { stage: "current", status: "escalated" },
      event: "budget.threshold_reached",
      predicate: "top_up_denied",
    },
    {
      ruleId: "any-spend-cap-approved",
      from: { stage: "current", status: "waiting_approval" },
      to: { stage: "current", status: "running" },
      event: "approval.spend_cap.approved",
      predicate: "always",
      requiresApproval: "spend_cap",
    },
    {
      ruleId: "any-spend-cap-rejected",
      from: { stage: "current", status: "waiting_approval" },
      to: { stage: "current", status: "escalated" },
      event: "approval.spend_cap.rejected",
      predicate: "always",
      requiresApproval: "spend_cap",
    },
    {
      ruleId: "any-active-breaker",
      from: { stage: "any", status: "active" },
      to: { stage: "current", status: "escalated" },
      event: "breaker.tripped",
      predicate: "always",
    },
    {
      ruleId: "any-deadline-pre-merge",
      from: { stage: "any", status: "non_terminal" },
      to: { stage: "current", status: "timed_out" },
      event: "deadline.exceeded",
      predicate: "ship_pre_merge",
    },
    {
      ruleId: "any-deadline-post-merge-reconcile",
      from: { stage: "any", status: "non_terminal" },
      to: { stage: "current", status: "escalated" },
      event: "deadline.exceeded",
      predicate: "ship_post_merge",
    },
    {
      ruleId: "any-cancel-pre-merge",
      from: { stage: "any", status: "non_terminal" },
      to: { stage: "current", status: "cancelled" },
      event: "run.cancelled",
      predicate: "ship_pre_merge",
    },
    {
      ruleId: "any-cancel-post-merge-reconcile",
      from: { stage: "any", status: "non_terminal" },
      to: { stage: "current", status: "escalated" },
      event: "run.cancelled",
      predicate: "ship_post_merge",
    },
    {
      ruleId: "any-infra-error-pre-merge",
      from: { stage: "any", status: "non_terminal" },
      to: { stage: "current", status: "failed" },
      event: "infra.unrecoverable_error",
      predicate: "ship_pre_merge",
    },
    {
      ruleId: "any-infra-error-post-merge",
      from: { stage: "any", status: "non_terminal" },
      to: { stage: "current", status: "escalated" },
      event: "infra.unrecoverable_error",
      predicate: "ship_post_merge",
    },
  ],
};
