/**
 * #11637 PR-3a task 4.4 (AC-A6, AC-A20, AC-A26, AC-A28): one reason -> agent-text map for every `VEND_REASONS` value, the
 * widened reason set (13 -> 16; CTO F57 dropped the producer-less denied and expired; PR-3b1 F79 adds session-restart-required: 17),
 * and the create-refusal mapping that keeps a cap or a deny block off the paging reasons.
 * Copy source: knowledge-base/product/design/approvals/credential-vend-copy-deck.md (Agent rows).
 */
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { VEND_REASONS, VEND_RPC_CODES, safeVendFields, type VendReason } from "@/server/credential-broker/vend-audit-keys";
import { VEND_AGENT_TEXT, vendAgentText, vendCreateRefusalReason } from "@/server/credential-broker/vend-agent-text";

const OUTCOME_WORDS = /\b(sent|executed|delivered|pushed|succeeded)\b|\bran\b(?! nothing\b)/i;

describe("VEND_REASONS widening (AC-A20)", () => {
  it("gains cap, denied-recently and body-too-large, not the producer-less denied/expired (CTO F57); PR-3b1 adds only session-restart-required", () => {
    for (const r of ["cap", "denied-recently", "body-too-large", "session-restart-required"]) expect(VEND_REASONS).toContain(r);
    // chain-dead waits for its emitter in PR-3b2 (F34); push-not-vended is no reason (F79).
    for (const r of ["denied", "expired", "chain-dead", "push-not-vended"]) expect(VEND_REASONS).not.toContain(r);
    expect(VEND_REASONS).toHaveLength(17);
    expect(new Set(VEND_REASONS).size).toBe(VEND_REASONS.length);
  });

  it("the audit validator keeps every reason, and an unknown one still falls back to internal", () => {
    for (const r of VEND_REASONS) expect(safeVendFields({ reason: r })).toEqual({ reason: r });
    expect(safeVendFields({ reason: "chain-dead" })).toEqual({ reason: "internal" });
  });

  it("AP431 is not a fault code (CTO F57: it is denied-recently); the closed RPC code set stays 18", () => {
    expect(VEND_RPC_CODES).not.toContain("AP431");
    expect(VEND_RPC_CODES).toHaveLength(18);
    expect(safeVendFields({ subreason: "rpc_error:AP431" })).toEqual({ subreason: "unknown" });
  });

  it("the create's own subreasons pass the audit validator (CTO F54, F58, F60)", () => {
    for (const v of ["create-timeout", "requester-mismatch", "create-refused:22023", "create-refused:42501", "create-refused:P0001"]) {
      expect(safeVendFields({ subreason: v })).toEqual({ subreason: v });
    }
    expect(safeVendFields({ subreason: "create-refused:XX000" })).toEqual({ subreason: "unknown" });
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
    expect(vendAgentText("consume-failed", { kind: "git-push" })).toContain("was not used for this push");
    expect(vendAgentText("consume-failed", { kind: "rest" })).toContain("was not used for this request");
    expect(vendAgentText("consume-failed", {})).toContain("was not used for this request");
  });

  it("every wait or repeat reason ends the loop (CTO F58)", () => {
    for (const c of [{}, { requesterIsMember: true }]) expect(vendAgentText("pending", c)).toMatch(/Tell the user and stop; do not retry in a loop\./);
    expect(vendAgentText("no-approval", {})).toMatch(/stop; do not retry in a loop\./);
    expect(vendAgentText("no-approval", { afterUsedApproval: true })).toMatch(/If GitHub rejected the first attempt, do not retry it/);
    expect(vendAgentText("consume-failed", {})).toMatch(/If it fails again for the same command, stop and tell the user\.$/);
  });

  it("copy deck rows, verbatim", () => {
    expect(vendAgentText("pending", {})).toBe(
      "An approval for this exact request is still waiting for the workspace Owner. Tell the user and stop; do not retry in a loop. Retry the same command unchanged only after they decide. Do not amend, rebase or add commits: a new commit changes the request and needs a new approval.",
    );
    expect(vendAgentText("pending", { requesterIsMember: true })).toBe(
      "This is waiting for a workspace Owner. Only an Owner can approve it. Tell the user and stop; do not retry in a loop. Retry the same command unchanged only after they decide.",
    );
    expect(vendAgentText("no-approval", {})).toMatch(/^This needs the workspace Owner's approval to use their GitHub access\./);
    expect(vendAgentText("no-approval", { afterUsedApproval: true })).toMatch(/^The Owner's approval for this exact request was already used once\./);
    expect(vendAgentText("denied-recently", { kind: "git-push", liftsAt: "10:42 UTC" })).toContain("You can ask again after 10:42 UTC.");
    expect(vendAgentText("body-too-large", { kind: "rest" })).toContain("larger than 3 MiB");
    expect(vendAgentText("graphql-refused", {})).toContain("`create_pull_request`");
    expect(vendAgentText("flag-off", {})).toContain("`github_push_branch`");
  });

  it("session-restart-required equals the copy deck's Agent row exactly, for a push and a request (F79, CPO)", () => {
    const deck = readFileSync(resolve(__dirname, "../../../../knowledge-base/product/design/approvals/credential-vend-copy-deck.md"), "utf8");
    const rows = deck.split("\n").filter((l) => l.startsWith("| Agent | session-restart-required |"));
    expect(rows).toHaveLength(1);
    const cell = rows[0].replace(/^\| Agent \| session-restart-required \| /, "").replace(/ \|$/, "");
    expect(cell).toContain("`github_push_branch`");
    expect(vendAgentText("session-restart-required", { kind: "git-push" })).toBe(cell.replace("{push / request}", "push"));
    expect(vendAgentText("session-restart-required", { kind: "rest" })).toBe(cell.replace("{push / request}", "request"));
    expect(vendAgentText("session-restart-required", {})).toBe(cell.replace("{push / request}", "request"));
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
  it("a refusal of the call itself is binding-invalid (CTO F58); any other code is approval-unavailable", () => {
    for (const c of ["22023", "42501", "P0001"]) expect(vendCreateRefusalReason(c)).toEqual({ reason: "binding-invalid" });
    for (const c of ["57014", "40001", "", "AP432", "XX"]) expect(vendCreateRefusalReason(c)).toEqual({ reason: "approval-unavailable" });
  });
});
