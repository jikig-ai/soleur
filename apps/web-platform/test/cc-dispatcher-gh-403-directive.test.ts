/**
 * What the Concierge is told about GitHub from the command line (#12668; before it, feat-one-shot-concierge-gh-403). The text
 * is built per session, so every session kind is checked for what it must and must not say. The prompt a real session gets is
 * checked in cc-dispatcher-real-factory.test.ts.
 */
import { describe, test, expect } from "vitest";

import { ccGithubShellDirective, type CcGithubShellState } from "@/server/cc-github-shell-text";
import { buildPushToolMissingAgentLine } from "@/server/kb-sync-held-agent-line";

/** The section the push message points to, by the title that section really has. */
const PUSH_MISSING_TITLE = (buildPushToolMissingAgentLine("transient", false) as string).split("\n")[0].replace(/^## /, "");

const STATES: Record<string, CcGithubShellState> = {
  "read-only token, push tool": { hasToken: true, webGranted: false, pushTool: true, readsCi: true },
  "read-only token, no push tool": { hasToken: true, webGranted: false, pushTool: false, readsCi: true },
  "web access granted, public repository": { hasToken: true, webGranted: true, pushTool: true, readsCi: true },
  "web access granted, private repository": { hasToken: true, webGranted: true, pushTool: true, readsCi: false },
  "no token": { hasToken: false, webGranted: false, pushTool: false, readsCi: false },
};
const ROWS = Object.entries(STATES);
const READ_ONLY_CLAIM = "can only read from GitHub";
const OWNER_OFFER = "I can ask the workspace Owner to approve pushing this branch";

describe("ccGithubShellDirective: every session", () => {
  test.each(ROWS)("%s: keeps the honesty rules about a refused command", (_name, state) => {
    const d = ccGithubShellDirective(state);
    expect(d.length).toBeGreaterThan(1000);
    expect(d).toContain("literal output");
    expect(d).toMatch(/do not speculate/i);
    expect(d).toContain("change GitHub App permissions");
    expect(d).toContain("re-consent");
    expect(d).not.toMatch(/sanctioned next step|persists across retries/i);
  });

  test.each(ROWS)("%s: a refused write is expected, never retried or worked around, and nothing is retried by the platform", (_name, state) => {
    const d = ccGithubShellDirective(state);
    expect(d).toContain("A refused write is expected");
    expect(d).toContain("Do not retry it, look for another credential or ask for a token");
    expect(d).not.toMatch(/will retry|repairs|automatically/i);
  });

  test.each(ROWS)("%s: forbids opening an issue from the shell, also when a skill says to", (_name, state) => {
    const d = ccGithubShellDirective(state);
    expect(d).toContain("Never open an issue from the shell, with `gh issue create`, `gh api` or a script, also when a skill says to");
    expect(d).toContain("the text is public at once");
    expect(d).toContain("If one was created anyway, say so and give its link; do not say that nothing was posted");
  });

  test.each(ROWS)("%s: a refused push does not stop the work, and unfinished work is never reported as shipped", (_name, state) => {
    const d = ccGithubShellDirective(state);
    expect(d).toContain("refused at the start of a skill is not a stop");
    expect(d).toContain("Never report work as shipped when its last write was refused");
    expect(d).toContain("Commit finished work to a named branch");
    expect(d).toContain("do not print the skill's completion marker");
    expect(d).toContain("workspace Owner");
  });

  test.each(ROWS)("%s: carries the CPO's messages for a pull request, a merge and an issue", (_name, state) => {
    const d = ccGithubShellDirective(state);
    for (const message of [
      "I can't open pull requests from a web conversation yet. Your branch is on GitHub: open this link, paste the title and text below, and create the pull request there.",
      "I can't open pull requests from a web conversation yet, and your branch is not on GitHub, so there is no link to give you yet.",
      "I can't merge from a web conversation, so nothing was merged. When you're ready, merge it on GitHub here: [link].",
      "I don't create or change issues or comments on GitHub from a web conversation, so nothing was posted. Here is the text, ready to paste, and the link where it goes.",
      "I can't start or re-run GitHub workflows from a web conversation, so nothing was started. You can do it on GitHub here: [link].",
    ]) {
      expect(d).toContain(message);
    }
  });
});

describe("ccGithubShellDirective: with the merge tool (#14893)", () => {
  const base = { hasToken: false, webGranted: true, pushTool: true, pullRequestTool: true, readsCi: true };
  const [without, withTool] = [ccGithubShellDirective(base), ccGithubShellDirective({ ...base, mergeTool: true })];

  test("nothing says any more that a merge is not possible, and the tool is named where a merge comes up", () => {
    expect(without).toContain("I can't merge from a web conversation");
    expect(withTool).not.toContain("I can't merge from a web conversation");
    expect(withTool).toContain("I can ask the workspace Owner to approve the merge instead.");
    expect(withTool).toContain("Merge only when the user asks for it, with `github_merge_pull_request`. Otherwise stop after the approved push");
    expect(withTool).toContain("unless the result of `github_push_branch`, `create_pull_request` or `github_merge_pull_request` tells you to.");
  });

  test("without it no text names it", () => {
    expect(without).not.toContain("github_merge_pull_request");
  });
});

describe("ccGithubShellDirective: what depends on the session", () => {
  test.each(ROWS)("%s: says the command line can read only when the shell itself can", (_name, state) => {
    const reads = state.hasToken && !state.webGranted;
    expect(ccGithubShellDirective(state).includes(READ_ONLY_CLAIM)).toBe(reads && state.pushTool);
    expect(ccGithubShellDirective(state).includes("is for reading only, by design")).toBe(reads);
  });

  test.each(ROWS)("%s: offers the Owner's approval only with the push tool", (_name, state) => {
    const d = ccGithubShellDirective(state);
    expect(d.includes(OWNER_OFFER)).toBe(state.pushTool);
    expect(d.includes("I can't push from this conversation, so nothing was pushed. Your changes are still in this workspace.")).toBe(!state.pushTool);
    expect(d.includes(`add the reason and the next step from the section "${PUSH_MISSING_TITLE}", if this prompt has it.`)).toBe(!state.pushTool);
    expect(d.includes("say so before you start")).toBe(!state.pushTool);
  });

  test.each(ROWS)("%s: explains an expired token only where the shell can read", (_name, state) => {
    const reads = state.hasToken && !state.webGranted;
    const d = ccGithubShellDirective(state);
    // Git prints its own words for an expired token, not the status.
    expect(d.includes("A 401, `Authentication failed` or `Invalid username or token` on a command that worked earlier")).toBe(reads);
    expect(d.includes("`github_push_branch` still works")).toBe(reads && state.pushTool);
  });

  test.each(ROWS)("%s: promises to read a workflow result only where it can", (_name, state) => {
    const d = ccGithubShellDirective(state);
    expect(d.includes("Tell me when it finishes and I'll read the result.")).toBe(state.readsCi);
    expect(d.includes("Tell me the result, or paste the log, and I'll continue.")).toBe(!state.readsCi);
  });

  test.each(ROWS)("%s: a private repository other than the connected one is out of reach, not gone", (_name, state) => {
    const d = ccGithubShellDirective(state);
    const reads = state.hasToken && !state.webGranted;
    expect(d.includes("covers the connected repository only")).toBe(reads);
    expect(d.includes("means that this session cannot reach it, not that it does not exist")).toBe(reads);
  });

  test.each(ROWS)("%s: a no-access section wins only where the shell cannot read", (_name, state) => {
    const reads = state.hasToken && !state.webGranted;
    expect(ccGithubShellDirective(state).includes("If one says that this session has no GitHub access, it wins over")).toBe(!reads);
  });

  // The tool registers only beside the push tool.
  test.each(ROWS.filter(([, state]) => state.pushTool))("%s: with the pull request tool it offers the Owner's approval instead of a link (#14893)", (_name, state) => {
    const d = ccGithubShellDirective({ ...state, pullRequestTool: true });
    expect(d).toContain("I can ask the workspace Owner to approve opening the pull request instead.");
    expect(d).toContain("If the branch is not on GitHub yet, ask for the push first.");
    expect(d).not.toContain("I can't open pull requests from a web conversation");
    // The results of the tools name what the Owner can check on GitHub.
    expect(d).toContain("re-consent, unless the result of `github_push_branch` or `create_pull_request` tells you to.");
    expect(ccGithubShellDirective(state)).toContain("approve new permissions or re-consent.\n");
    expect(d).toContain("Stop after the approved push, the approved pull request and the hand-off");
    expect(d).toContain("I can't merge from a web conversation");
    expect(ccGithubShellDirective({ ...state, pullRequestTool: false })).toBe(ccGithubShellDirective(state));
  });

  test("a storage notice wins over the message that the changes are still there", () => {
    expect(ccGithubShellDirective(STATES["no token"])).toContain("a storage notice elsewhere in this prompt wins");
  });
});
