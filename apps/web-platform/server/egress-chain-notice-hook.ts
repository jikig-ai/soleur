/**
 * The one-time cause notice (#11637 PR-3b2 Phase 6; CTO F1, R11; CPO P-d, P-h, Q3, Q5; CLO L8, AC-L17, AC-B25, AC-B27).
 *
 * A fail-open hook on PostToolUse(Bash) and PostToolUseFailure(Bash), registered by the dispatcher only for a session whose
 * broker chain was attempted (flag on and the posture reached the B-1 seam), so the flag-off options are byte-identical. It
 * captures (conversationId, generation) at registration, reads the chain registry's secret-free tombstone
 * (`egressChainStatus`), and once the chain has ended adds the terminal cause's constant text as `additionalContext`, once
 * per (generation, agent_id ?? "main"): a failed `git` call (PostToolUseFailure) is the likeliest trigger, and a subagent
 * needs its own notice. One instance serves both events, so the memory of what was sent is shared.
 *
 * Additive only: it never sets `updatedToolOutput` (ADR-287 decision 7). Every text is a constant copy-deck row
 * (knowledge-base/product/design/approvals/credential-vend-copy-deck.md, "Agent notice"; pinned byte for byte by
 * test/egress-chain-notice-hook.test.ts): no request byte, path, repository, token, B-1 condition or member (CLO L8). The
 * forwarder's 503 body (the cause-neutral P-d text) stays the per-request signal; this notice carries the cause.
 *
 * The texts are literals here rather than an import of the broker's text module, so this file adds no edge across the dark
 * boundary; the test pins the session-restart notice to open with the `session-restart-required` cause sentence and to share
 * token-expiry's session block (CPO P-d as amended 2026-12-11, copywriter C4).
 */
import type { HookCallback, HookInput } from "@anthropic-ai/claude-agent-sdk";

import { egressChainStatus } from "./egress-chain";

/** The notice texts, by terminal cause (the end-cause table in the PR-3b2 plan). Printable ASCII, no placeholder. */
export const EGRESS_CHAIN_NOTICES = Object.freeze({
  chainDead:
    "Soleur notice: the connection this session uses to reach GitHub is down and does not come back in this session. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them in a loop or try to work around the failure. Tell the user GitHub can't be reached with the Owner's GitHub access from this conversation right now. Use the platform tools instead if they are in your tool list: `github_push_branch` for a push, and the `github_read_*` and `github_list_*` tools to read. After a push, the user opens the pull request for that branch on GitHub. If the user asks again later, retry the same command unchanged once. An approval the Owner gave that was not used yet still covers it until 1 hour after it was requested; otherwise the Owner must approve again. If that retry fails the same way, suggest starting a new conversation; an approval the Owner gave in this conversation does not carry over to it.",
  tokenExpiry:
    "Soleur notice: this session has reached its limit of about 1 hour for using the Owner's GitHub access. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them or try to work around the failure. Use the platform tools instead if they are in your tool list: `github_push_branch` for a push, and the `github_read_*` and `github_list_*` tools to read. After a push, the user opens the pull request for that branch on GitHub. If the user needs `git` or `gh` with GitHub again, tell them about the 1-hour limit and suggest starting a new conversation. An approval the Owner gave in this conversation does not carry over to it.",
  sessionRestart:
    "Soleur notice: GitHub access settings for this workspace changed during this conversation. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them or try to work around the failure. Use the platform tools instead if they are in your tool list: `github_push_branch` for a push, and the `github_read_*` and `github_list_*` tools to read. After a push, the user opens the pull request for that branch on GitHub. If the user's request needs `git` or `gh` with GitHub, tell the user this workspace's GitHub access settings changed and suggest starting a new conversation, where the current settings apply. An approval the Owner gave in this conversation does not carry over to it.",
  refused:
    "Soleur notice: this session has no GitHub access for `git` or `gh`, so commands that reach GitHub will fail here, including reads such as `git clone`, `git fetch` and `gh api`. The Owner's GitHub access can't be used from the command line in this session. Do not retry those commands or try to work around the failure. Use the platform tools instead if they are in your tool list: `github_push_branch` for a push, and the `github_read_*` and `github_list_*` tools to read. After a push, the user opens the pull request for that branch on GitHub. If the user's request needs something these tools can't do, tell the user it can't be done from this conversation right now; otherwise you do not need to mention this.",
  refusedNoRepository:
    "Soleur notice: this conversation is not connected to a GitHub repository, so `git` and `gh` commands that reach GitHub will fail here, including reads such as `git clone` and `gh api`. The Owner's GitHub access can't be used in this session. Do not retry those commands or try to work around the failure. If the user's request needs GitHub, tell the user this conversation is not connected to a GitHub repository; to work on one, the workspace owner selects Set Up Project in the Project section of the workspace settings, and then the user starts a new conversation.",
  refusedForkNetwork:
    "Soleur notice: this session has no GitHub access for `git` or `gh`, so commands that reach GitHub will fail here, including reads such as `git clone`, `git fetch` and `gh api`. The reason is a safety rule: a private repository connected to this conversation is a fork, has forks, or allows forking, and GitHub may serve content from another fork through a repository like that. Do not run or retry those commands, and do not try to work around this; a new conversation is refused too while any of these is still true. For a push, use `github_push_branch` if it is in your tool list. After a push, the user opens the pull request for that branch on GitHub. If `github_push_branch` is not in your tool list, tell the user before you start work that would need a push that it can't be pushed from this conversation right now, and give the reason above. If the user's request needs something else from GitHub that your tools can't do, tell the user it can't be done from this conversation right now and give the reason above; otherwise you do not need to mention this. If the user asks what they can change: turning off forking on GitHub can help only if the repository is not a fork and has no forks, and not in this session; a new conversation picks up the change. It takes someone who can change that repository's settings. GitHub documents that setting for private repositories an organization owns; a private repository on a personal account may not have it. Do not suggest deleting a fork to get past this rule.",
} as const);

type ChainStatus = NonNullable<ReturnType<typeof egressChainStatus>>;

/** The notice an ended chain's tombstone selects, or null (a live or starting chain, or a cause that tells the agent nothing). */
export function egressChainNoticeFor(s: ChainStatus): string | null {
  if (s.state !== "ended") return null;
  switch (s.cause) {
    case "chain-dead":
      return EGRESS_CHAIN_NOTICES.chainDead;
    case "token-expiry":
      return EGRESS_CHAIN_NOTICES.tokenExpiry;
    case "web-off":
    case "flag-off":
      return EGRESS_CHAIN_NOTICES.sessionRestart;
    case "refused":
      // CPO Q5 (AC-B27), narrowed by CPO P4 and CTO R8: the no-connected-repository variant only for an empty scope whose
      // tombstone carries the `repoNotConnected` marker (no repository connected, read not degraded). An empty scope for any
      // other reason (a connected repository with no App installation, a degraded read) and the remaining stages get the default
      // text, which is true in every case: a path that forgets the marker fails safe. A fork-network refusal names its cause,
      // because a new conversation is refused too until the repository changes.
      if (s.stage === "repository-fork-network") return EGRESS_CHAIN_NOTICES.refusedForkNetwork;
      return s.stage === "scope-empty" && s.repoNotConnected === true ? EGRESS_CHAIN_NOTICES.refusedNoRepository : EGRESS_CHAIN_NOTICES.refused;
    case "session-end":
    case "factory-throw":
    case "superseded":
    case null:
      return null;
    default: {
      // Exhaustive: a new end cause fails to compile here until it is given a notice or none.
      const unhandled: never = s.cause;
      void unhandled;
      return null;
    }
  }
}

const EVENTS = new Set(["PostToolUse", "PostToolUseFailure"]);

/** Never throws: any failure returns `{}` (no output). */
export function createEgressChainNoticeHook(at: { conversationId: string; generation: number }): HookCallback {
  const sent = new Set<string>();
  return async (input: HookInput) => {
    try {
      const i = input as { hook_event_name?: unknown; tool_name?: unknown; agent_id?: unknown } | null | undefined;
      if (!i || typeof i.hook_event_name !== "string" || !EVENTS.has(i.hook_event_name) || i.tool_name !== "Bash") return {};
      const status = egressChainStatus(at.conversationId);
      if (!status || status.generation !== at.generation) return {};
      const text = egressChainNoticeFor(status);
      if (text === null) return {};
      const agent = typeof i.agent_id === "string" && i.agent_id !== "" ? "agent:" + i.agent_id : "main";
      if (sent.has(agent)) return {};
      sent.add(agent);
      return {
        hookSpecificOutput: { hookEventName: i.hook_event_name as "PostToolUse" | "PostToolUseFailure", additionalContext: text },
      };
    } catch {
      return {};
    }
  };
}
