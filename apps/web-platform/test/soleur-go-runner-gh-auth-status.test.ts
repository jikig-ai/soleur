import { describe, it, expect } from "vitest";

import {
  GH_AUTH_STATUS_GUIDANCE_DIRECTIVE,
  buildSoleurGoSystemPrompt,
} from "@/server/soleur-go-runner";

// Item 2 (plan §Phase 2) — Concierge stops self-blocking on `gh auth status`.
//
// GitHub App *installation* tokens cannot call `GET /user`, which `gh auth
// status` probes — so it ALWAYS reports the token "invalid" even though the
// SAME token works for `gh issue view -R owner/repo`, `gh pr create`, and
// git-over-HTTPS. The agent trusted that false negative and refused to
// proceed. The fix is system-prompt guidance baked into the baseline.
//
// Assertions use paren-safe substrings (no phrase straddles a punctuation
// boundary) per the CI-sentinel Sharp Edge — each anchor is a clean token.

describe("buildSoleurGoSystemPrompt — gh auth status guidance (item 2)", () => {
  it("exports a non-empty GH_AUTH_STATUS_GUIDANCE_DIRECTIVE string", () => {
    expect(typeof GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toBe("string");
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE.length).toBeGreaterThan(50);
  });

  it("baseline prompt embeds the directive verbatim", () => {
    expect(buildSoleurGoSystemPrompt()).toContain(
      GH_AUTH_STATUS_GUIDANCE_DIRECTIVE,
    );
  });

  it("directive tells the agent not to self-block on gh auth status", () => {
    // Paren-safe anchor #1.
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain("gh auth status");
  });

  it("directive mandates passing -R owner/repo on repo gh operations", () => {
    // Paren-safe anchor #2.
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain("-R owner/repo");
  });

  // #14892: `gh pr diff` and `gh api` of gh 2.108.0 print nothing of a text with colour codes. An agent that drops gh's error output would report it as empty.
  it("directive names the flag for coloured output, keeps the error output, and rules out gh event listen", () => {
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain("gh pr diff or gh api command again with --allow-escape-sequences");
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain("Do not discard gh's error output");
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain("Do not run gh event listen");
  });

  it("baseline prompt itself contains both anchors (integration)", () => {
    const prompt = buildSoleurGoSystemPrompt();
    expect(prompt).toContain("gh auth status");
    expect(prompt).toContain("-R owner/repo");
  });

  // AC2 (feat-one-shot-concierge-workspace-repo-context) — the baseline no
  // longer tells the agent to infer owner/repo from the git origin remote.
  // On a `.git`-less workspace `git config --get remote.origin.url` returns
  // empty, producing the false "no connected git repository" reply. The
  // server-resolved owner/repo (injected per-dispatch by cc-dispatcher) is the
  // authoritative source; the baseline must point at the connected repository
  // named in the agent's context, not a git remote.
  it("directive no longer instructs deriving owner/repo from the git origin remote", () => {
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).not.toContain(
      "remote.origin.url",
    );
  });

  // #12704 D41(b): the baseline must not tell the agent that raw `git push` is credentialed (the KB-only sync and the
  // Owner-approved push tool are the only publish routes) and must not model `gh pr create` (cc has no PR tool). Exactly
  // that is removed: the fetch/pull credential sentence and the `gh issue view` example stay (the merge-blocked lines tell
  // the agent to run `git fetch origin`).
  it("directive routes a push through github_push_branch, never raw git push, and has no gh pr create example", () => {
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain(
      "To push a branch, use `github_push_branch` when it is listed; never run `git push`.",
    );
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).not.toMatch(/\bpush\b[^.]*credentialed/i);
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).not.toMatch(/gh pr create/);
  });

  // #12668: the token reads; the one write GitHub would still accept (a new issue on a public repository) is forbidden by text.
  it("directive says the token is for reading only and must not open issues", () => {
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain(
      "Use this token for reading only: pushes, pull requests, merges, workflow starts and comments are refused, and you must not open issues with it.",
    );
  });

  it("D41(b) removes only push: raw git fetch and pull stay credentialed, and the gh issue view example stays", () => {
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain(
      "Raw git fetch and pull against your connected repo are credentialed automatically in your workspace",
    );
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toContain("(for example: gh issue view 123 -R owner/repo)");
  });

  it("directive references the connected repository named in the agent context", () => {
    expect(GH_AUTH_STATUS_GUIDANCE_DIRECTIVE).toMatch(
      /connected repository/i,
    );
  });
});
