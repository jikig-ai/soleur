// PR-B (#4379) AC10 — exhaustive coverage of `FAILURE_REASON_COPY` and
// Retry-eligibility per reason.

import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import {
  FAILURE_REASON_COPY,
  type FailureReason,
} from "@/components/dashboard/failure-reason-copy";
import { PER_SPAWN_COST_CEILING_CENTS } from "@/lib/leader-loop-constants";

// Source-of-truth list mirrors the FailureReason union. Adding a new
// reason: extend the union, add the row, extend this list. The Record<>
// type forces a copy entry; this list forces a TEST entry.
const ALL_REASONS: FailureReason[] = [
  "github_installation_unauthorized",
  "github_target_not_found",
  "github_api_error",
  "malformed_source_ref",
  "acknowledgment_persist_failed",
  "byok_cap_exceeded",
  "cost_ceiling_exceeded",
  "byok_lease_unavailable",
  "anthropic_timeout",
  "anthropic_rate_limited",
  "anthropic_request_rejected",
  "leader_max_turns_exceeded",
  "leader_response_truncated",
  "leader_refused",
  "leader_tool_invalid",
  "leader_class_disabled",
  // #8803: the leader loop ended without the handler recording a terminal state.
  "leader_internal_error",
  "cancelled_by_operator",
  // feat-l5-runaway-guard PR-A.
  "run_paused",
  "cap_check_unavailable",
];

describe("FAILURE_REASON_COPY", () => {
  it("covers every reason in the FailureReason union", () => {
    const keys = Object.keys(FAILURE_REASON_COPY).sort();
    expect(keys).toEqual([...ALL_REASONS].sort());
  });

  it.each(ALL_REASONS)(
    "%s: copy is non-empty and does not echo the raw reason key (CPO-2)",
    (reason) => {
      const row = FAILURE_REASON_COPY[reason];
      expect(row.copy.length).toBeGreaterThan(0);
      // No raw `failure_reason` strings should leak into operator copy
      // (e.g., "byok_cap_exceeded" rendered as-is). Per AC22 CPO-2.
      expect(row.copy).not.toContain(reason);
    },
  );

  it.each(ALL_REASONS)(
    "%s: retryEligible is boolean (not undefined)",
    (reason) => {
      const row = FAILURE_REASON_COPY[reason];
      expect(typeof row.retryEligible).toBe("boolean");
    },
  );

  it("Retry eligibility is consistent with AC10 spec table", () => {
    // The plan's AC10 table fixes Retry-eligibility per reason. Pin
    // exact values so a casual edit can't silently flip the button on
    // a reason where retrying is harmful (e.g., anthropic_rate_limited).
    expect(FAILURE_REASON_COPY.byok_cap_exceeded.retryEligible).toBe(false);
    expect(FAILURE_REASON_COPY.cost_ceiling_exceeded.retryEligible).toBe(false);
    expect(FAILURE_REASON_COPY.byok_lease_unavailable.retryEligible).toBe(true);
    expect(FAILURE_REASON_COPY.anthropic_timeout.retryEligible).toBe(true);
    expect(FAILURE_REASON_COPY.anthropic_rate_limited.retryEligible).toBe(
      false,
    );
    expect(FAILURE_REASON_COPY.anthropic_request_rejected.retryEligible).toBe(
      false,
    );
    expect(FAILURE_REASON_COPY.leader_max_turns_exceeded.retryEligible).toBe(
      false,
    );
    expect(FAILURE_REASON_COPY.leader_response_truncated.retryEligible).toBe(
      true,
    );
    expect(FAILURE_REASON_COPY.leader_tool_invalid.retryEligible).toBe(false);
    expect(FAILURE_REASON_COPY.cancelled_by_operator.retryEligible).toBe(false);
    // PR-A inherited:
    expect(
      FAILURE_REASON_COPY.github_installation_unauthorized.retryEligible,
    ).toBe(false);
    expect(FAILURE_REASON_COPY.github_target_not_found.retryEligible).toBe(
      false,
    );
    expect(FAILURE_REASON_COPY.github_api_error.retryEligible).toBe(true);
    expect(FAILURE_REASON_COPY.malformed_source_ref.retryEligible).toBe(false);
    expect(
      FAILURE_REASON_COPY.acknowledgment_persist_failed.retryEligible,
    ).toBe(false);
    expect(FAILURE_REASON_COPY.leader_class_disabled.retryEligible).toBe(false);
    // #8803: Retry cannot re-fire an archived message (#8840), and a defect
    // on our side is not the founder's to retry.
    expect(FAILURE_REASON_COPY.leader_internal_error.retryEligible).toBe(false);
    expect(FAILURE_REASON_COPY.leader_internal_error.copy).toContain(
      "CTO has been notified",
    );
    // feat-l5-runaway-guard: a paused account must be cleared out-of-band
    // (operator resume), and a failed cap-check needs a wait — neither shows
    // an inline Retry.
    expect(FAILURE_REASON_COPY.run_paused.retryEligible).toBe(false);
    expect(FAILURE_REASON_COPY.cap_check_unavailable.retryEligible).toBe(false);
  });

  it("run_paused copy points the operator to Resume and uses spending limit wording (OD-08)", () => {
    expect(FAILURE_REASON_COPY.run_paused.copy).toMatch(/paused/i);
    expect(FAILURE_REASON_COPY.run_paused.copy).toMatch(/Resume/);
    expect(FAILURE_REASON_COPY.run_paused.copy).toMatch(/spending limit/i);
    expect(FAILURE_REASON_COPY.run_paused.copy).not.toMatch(/spending cap/i);
  });

  it("cap_check_unavailable copy reads as transient, uses spending limit and blocked wording (OD-08)", () => {
    expect(FAILURE_REASON_COPY.cap_check_unavailable.copy).not.toMatch(
      /exceeded|over your (cap|budget|limit)/i,
    );
    expect(FAILURE_REASON_COPY.cap_check_unavailable.copy).toMatch(
      /again|moment|temporar/i,
    );
    expect(FAILURE_REASON_COPY.cap_check_unavailable.copy).toMatch(
      /spending limit/i,
    );
    expect(FAILURE_REASON_COPY.cap_check_unavailable.copy).toMatch(
      /blocked as a precaution/i,
    );
  });

  it("byok_cap_exceeded copy explains stop-new-runs, in-progress billing, Settings → BYOK, and Resume (OD-08)", () => {
    const copy = FAILURE_REASON_COPY.byok_cap_exceeded.copy;
    expect(copy).toContain("Hourly BYOK spend limit reached");
    expect(copy).toMatch(/new runs are paused/i);
    expect(copy).toMatch(/already in progress still bills to your Anthropic account/i);
    expect(copy).toContain("Settings → BYOK");
    expect(copy).toContain("Resume");
  });

  it("cost_ceiling_exceeded copy derives from PER_SPAWN_COST_CEILING_CENTS ($2.60), never $2.00, explains triggering turn billing, and mentions Undo (OD-08 CTO T2)", () => {
    const expectedLabel = `$${(PER_SPAWN_COST_CEILING_CENTS / 100).toFixed(2)}`;
    const copy = FAILURE_REASON_COPY.cost_ceiling_exceeded.copy;
    expect(PER_SPAWN_COST_CEILING_CENTS).toBe(260);
    expect(copy).toContain(expectedLabel);
    expect(copy).not.toContain("$2.00");
    expect(copy).toMatch(/no further turns were started/i);
    expect(copy).toMatch(/turn that tripped the limit still bills to your Anthropic account/i);
    expect(copy).toMatch(/undo/i);
  });

  it("cancelled_by_operator copy discloses in-flight turn billing to Anthropic account (OD-08)", () => {
    const copy = FAILURE_REASON_COPY.cancelled_by_operator.copy;
    expect(copy).toMatch(/in-flight turn finished before stopping/i);
    expect(copy).toMatch(/still bills to your Anthropic account/i);
    expect(copy).toMatch(/undo/i);
  });

  it("pins the zero-import leaf invariant on lib/leader-loop-constants.ts (CTO T2 dissent)", () => {
    const leafPath = join(__dirname, "../../..", "lib", "leader-loop-constants.ts");
    const raw = readFileSync(leafPath, "utf8");
    const stripped = raw.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
    expect(stripped).toMatch(/^\s*export\s+const\s+PER_SPAWN_COST_CEILING_CENTS\s*=\s*260\b/m);
    expect(stripped).not.toMatch(/^\s*import\b/m);
    expect(stripped).not.toMatch(/\bimport\s*\(/);
    expect(stripped).not.toMatch(/^\s*export\b[^;]*\bfrom\b/m);
    expect(stripped).not.toMatch(/\brequire\s*\(/);
  });
});
