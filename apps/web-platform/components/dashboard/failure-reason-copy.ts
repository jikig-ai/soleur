// PR-B (#4379) AC10 — operator-facing copy + Retry-eligibility per
// `action_sends.failure_reason` value.
//
// Mirrors the `DENY_REASON_COPY` pattern in `today-card.tsx`. Source-of-
// truth for the per-reason strings rendered by the Today card state
// matrix (AC11). Adding a new failure_reason: extend the `FailureReason`
// union in `lib/failure-reason.ts` and add its `PAGES_OPERATOR` row there
// (when `true`, also the `in` list of sentry_alert.spawn_agent_dead_letter —
// #8719), then add a row to `FAILURE_REASON_COPY` here and extend the
// exhaustive test in `failure-reason-copy.test.ts`. Copy that promises the
// CTO "has been notified" requires `PAGES_OPERATOR` true (contract test).
// The exhaustive type-level check on `FAILURE_REASON_COPY:
// Record<FailureReason, ...>` catches a missing row at `tsc` time.

import type { FailureReason } from "@/lib/failure-reason";
import { PER_SPAWN_COST_CEILING_CENTS } from "@/lib/leader-loop-constants";

export type { FailureReason };

const PER_SPAWN_COST_CEILING_LABEL = `$${(PER_SPAWN_COST_CEILING_CENTS / 100).toFixed(2)}`;

export interface FailureReasonRow {
  /**
   * Operator-facing copy rendered on the Today card. Per CPO-2 (AC22):
   * no raw `failure_reason` string ever surfaces. Single sentence; first
   * sentence states what happened, second states the recovery path.
   */
  copy: string;
  /**
   * Whether the Today card surfaces a "Retry" button. Per AC10:
   *   - "Retry" is shown for transient failures the operator can re-fire
   *     (anthropic_timeout, anthropic_rate_limited's copy says try later
   *     but the button itself is NOT shown — clicking re-triggers).
   *   - "Retry" is NOT shown for failures the operator must resolve out-
   *     of-band (byok_cap_exceeded → raise cap; cost_ceiling_exceeded →
   *     manual review; cancelled_by_operator → user-initiated;
   *     leader_max_turns_exceeded → task refinement;
   *     leader_tool_invalid → CTO investigates;
   *     anthropic_request_rejected → the same request fails the same way;
   *     leader_refused → the model declined the task;
   *     leader_internal_error → CTO investigates).
   */
  retryEligible: boolean;
}

export const FAILURE_REASON_COPY: Record<FailureReason, FailureReasonRow> = {
  // PR-A reasons.
  github_installation_unauthorized: {
    copy:
      "Couldn't reach GitHub on your behalf. Reconnect the GitHub app in Settings → Integrations.",
    retryEligible: false,
  },
  github_target_not_found: {
    copy:
      "The PR or issue this card pointed to is gone (deleted or never existed).",
    retryEligible: false,
  },
  github_api_error: {
    copy: "GitHub returned an error. Retry usually works.",
    retryEligible: true,
  },
  malformed_source_ref: {
    copy:
      "This card's source reference couldn't be parsed. Discard the card; a fresh one will reappear on the next event.",
    retryEligible: false,
  },
  acknowledgment_persist_failed: {
    copy:
      "The agent finished but couldn't record the result. The artifact on GitHub is the canonical record.",
    retryEligible: false,
  },
  // PR-B reasons.
  byok_cap_exceeded: {
    copy:
      "Hourly BYOK spend limit reached — new runs are paused (any turn already in progress still bills to your Anthropic account). Adjust your limit in Settings → BYOK, select Resume to clear the pause, then start a fresh run.",
    retryEligible: false,
  },
  cost_ceiling_exceeded: {
    copy: `Per-run spend limit (${PER_SPAWN_COST_CEILING_LABEL}) reached — no further turns were started (the turn that tripped the limit still bills to your Anthropic account). Use Undo to remove any partial artifact.`,
    retryEligible: false,
  },
  byok_lease_unavailable: {
    copy:
      "Couldn't acquire your BYOK key. Verify your API key in Settings → BYOK.",
    retryEligible: true,
  },
  anthropic_timeout: {
    copy: "Anthropic API timeout. Retry usually works.",
    retryEligible: true,
  },
  anthropic_rate_limited: {
    // Retry is intentionally NOT eligible — a second click would re-fire
    // the same rate-limited request. The copy tells the operator to wait.
    copy: "Anthropic rate-limited. Try again in a minute.",
    retryEligible: false,
  },
  anthropic_request_rejected: {
    // A deterministic 4xx (400/404/413/422…): the request Soleur built was
    // refused, so a retry would be refused too. Key/billing problems
    // (401/402/403, and the 400s for an exhausted credit balance or the
    // founder's own spend cap) map to byok_lease_unavailable instead.
    copy:
      "Anthropic rejected this request, so retrying won't help. CTO has been notified.",
    retryEligible: false,
  },
  leader_max_turns_exceeded: {
    copy: "Agent ran out of turns. Refine the task or contact CTO.",
    retryEligible: false,
  },
  leader_response_truncated: {
    copy:
      "Model response truncated (max_tokens). Retry usually works.",
    retryEligible: true,
  },
  leader_refused: {
    // stop_reason=refusal: the model declined the task. Retrying the same
    // task is refused the same way.
    copy: "The agent declined this task. CTO has been notified.",
    retryEligible: false,
  },
  leader_tool_invalid: {
    copy: "Agent tried an unauthorized action. CTO has been notified.",
    retryEligible: false,
  },
  leader_class_disabled: {
    copy:
      "Autonomous agent for this card class is not enabled yet. CTO has been notified.",
    retryEligible: false,
  },
  leader_internal_error: {
    // #8803: the run ended with no recognised cause (a crash, a timeout, an
    // Inngest-level cancel). Retry cannot re-fire an archived message (#8840).
    copy: "Something went wrong on our side and this run stopped. CTO has been notified.",
    retryEligible: false,
  },
  cancelled_by_operator: {
    // Per AC10 + M5 + OD-08 (#14514) — surface the in-flight turn billing
    // consequence so the operator isn't surprised by non-zero spend on
    // "Stopped".
    copy:
      "Stopped. The in-flight turn finished before stopping and still bills to your Anthropic account. Undo any artifacts below.",
    retryEligible: false,
  },
  // feat-l5-runaway-guard PR-A reasons.
  run_paused: {
    // The founder's account is paused (a spending limit tripped earlier). No
    // spend on this attempt. Recovery is out-of-band: select Resume.
    copy:
      "New runs are paused because a spending limit was reached earlier. Select Resume (or clear the pause from the halt banner) to start a fresh run.",
    retryEligible: false,
  },
  cap_check_unavailable: {
    // A transient budget-check failure — NOT a budget breach (P2-H). Honest
    // copy: temporary, blocked as a precaution, try again shortly.
    copy:
      "We couldn't verify your spend against your spending limit due to a temporary issue, so this run was blocked as a precaution. Try again in a moment.",
    retryEligible: false,
  },
};
