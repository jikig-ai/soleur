/**
 * #11637 PR-3a task 4.4 (AC-A6, AC-A20, AC-A26, AC-A28): one reason -> agent-text map for every `VEND_REASONS` value, the
 * widened reason set (13 -> 18), and the create-refusal mapping that keeps a cap or a deny block off the paging reasons.
 * Copy source: knowledge-base/product/design/approvals/credential-vend-copy-deck.md (Agent rows).
 */
import { describe, expect, it } from "vitest";
import { VEND_REASONS, VEND_RPC_CODES, safeVendFields, type VendReason } from "@/server/credential-broker/vend-audit-keys";
import { VEND_AGENT_TEXT, vendAgentText, vendCreateRefusalReason } from "@/server/credential-broker/vend-agent-text";

const OUTCOME_WORDS = /\b(sent|executed|delivered|pushed|succeeded)\b|\bran\b(?! nothing\b)/i;

describe("VEND_REASONS widening (AC-A20)", () => {
  it("gains denied, expired, cap, denied-recently and body-too-large, and nothing PR-3b owns", () => {
    for (const r of ["denied", "expired", "cap", "denied-recently", "body-too-large"]) expect(VEND_REASONS).toContain(r);
    for (const r of ["chain-dead", "session-restart-required", "push-not-vended"]) expect(VEND_REASONS).not.toContain(r);
    expect(VEND_REASONS).toHaveLength(18);
    expect(new Set(VEND_REASONS).size).toBe(VEND_REASONS.length);
  });

  it("the audit validator keeps every reason, and an unknown one still falls back to internal", () => {
    for (const r of VEND_REASONS) expect(safeVendFields({ reason: r })).toEqual({ reason: r });
    expect(safeVendFields({ reason: "chain-dead" })).toEqual({ reason: "internal" });
  });

  it("AP431 joins the closed RPC code set (19)", () => {
    expect(VEND_RPC_CODES).toContain("AP431");
    expect(VEND_RPC_CODES).toHaveLength(19);
    expect(safeVendFields({ subreason: "rpc_error:AP431" })).toEqual({ subreason: "rpc_error:AP431" });
  });
});

describe("agent text map (AC-A6 exhaustiveness)", () => {
  it("has exactly one entry per reason", () => {
    expect(Object.keys(VEND_AGENT_TEXT).sort()).toEqual([...VEND_REASONS].sort());
  });

  it.each([...VEND_REASONS])("%s: non-empty, names no outcome, and scopes 'not used' to this push or request", (reason) => {
    for (const kind of ["git-push", "rest", undefined] as const) {
      const t = vendAgentText(reason, { kind, liftsAt: "10:42 UTC" });
      expect(t.length).toBeGreaterThan(20);
      expect(t, t).not.toMatch(OUTCOME_WORDS);
      expect(t).not.toMatch(/never receives your token/i);
      expect(t).not.toMatch(/\{|\}/);
      if (/was not used/.test(t)) expect(t).toMatch(/was not used for this (push|request)\b/);
    }
  });

  it("the kind decides push versus request", () => {
    expect(vendAgentText("denied", { kind: "git-push" })).toContain("was not used for this push");
    expect(vendAgentText("denied", { kind: "rest" })).toContain("was not used for this request");
    expect(vendAgentText("denied", {})).toContain("was not used for this request");
  });

  it("copy deck rows, verbatim", () => {
    expect(vendAgentText("pending", {})).toBe(
      "An approval for this exact request is still waiting for the workspace Owner. Retry the same command unchanged after they decide. Do not amend, rebase or add commits: a new commit changes the request and needs a new approval.",
    );
    expect(vendAgentText("pending", { requesterIsMember: true })).toBe(
      "This is waiting for a workspace Owner. Only an Owner can approve it. Retry the same command unchanged after they decide.",
    );
    expect(vendAgentText("no-approval", {})).toMatch(/^This needs the workspace Owner's approval to use their GitHub access\./);
    expect(vendAgentText("no-approval", { afterUsedApproval: true })).toMatch(/already released and used once/);
    expect(vendAgentText("denied-recently", { kind: "git-push", liftsAt: "10:42 UTC" })).toContain("You can ask again after 10:42 UTC.");
    expect(vendAgentText("expired", { kind: "git-push" })).toBe(
      "Nobody decided within 1 hour, so this request expired. The Owner's GitHub access was not used for this push. Retrying the same command shows the Owner a new approval card.",
    );
    expect(vendAgentText("body-too-large", { kind: "rest" })).toContain("larger than 3 MiB");
    expect(vendAgentText("graphql-refused", {})).toContain("`create_pull_request`");
    expect(vendAgentText("flag-off", {})).toContain("`github_push_branch`");
  });

  it("the cap text states the limit that was hit", () => {
    expect(vendAgentText("cap", { capScope: "workspace" })).toMatch(/^This workspace already has 20 requests/);
    expect(vendAgentText("cap", { capScope: "conversation" })).toMatch(/^This conversation already has 5 requests/);
    expect(vendAgentText("cap", {})).toMatch(/^This workspace already has 20 requests/);
  });

  it("denied-recently without a time still reads as a sentence", () => {
    expect(vendAgentText("denied-recently", {})).toContain("You can ask again in an hour at most.");
  });
});

describe("create refusal mapping (AC-A28)", () => {
  const PAGING: VendReason[] = ["internal", "approval-unavailable", "consume-failed"];
  it("AP429 and AP430 are cap, AP431 is denied-recently, never a paging reason", () => {
    expect(vendCreateRefusalReason("AP429")).toEqual({ reason: "cap", capScope: "conversation" });
    expect(vendCreateRefusalReason("AP430")).toEqual({ reason: "cap", capScope: "workspace" });
    expect(vendCreateRefusalReason("AP431")).toEqual({ reason: "denied-recently" });
    for (const c of ["AP429", "AP430", "AP431"]) expect(PAGING).not.toContain(vendCreateRefusalReason(c).reason);
  });
  it("any other code is approval-unavailable", () => {
    for (const c of ["57014", "42501", "", "AP432", "XX"]) expect(vendCreateRefusalReason(c)).toEqual({ reason: "approval-unavailable" });
  });
});
