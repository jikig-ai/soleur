// #11637 PR-3b2 Phase 6 (CTO F1, R11; CPO P-d, P-h, Q3, Q5; CLO L8, AC-L17): the one-time cause notice. A fail-open hook on
// PostToolUse(Bash) and PostToolUseFailure(Bash) reads the chain registry entry and injects the terminal cause's constant text
// once per (generation, agent_id ?? "main"), with (conversationId, generation) captured at registration.
import type { HookInput } from "@anthropic-ai/claude-agent-sdk";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { beforeEach, describe, expect, it, vi } from "vitest";

type Status = { generation: number; state: string; cause: string | null; stage: string | null; repoNotConnected?: true; chainCap?: true };
const reg = vi.hoisted(() => ({ chains: new Map<string, Status>(), throwOnRead: false }));
vi.mock("@/server/egress-chain", () => ({
  egressChainStatus: (c: string) => {
    if (reg.throwOnRead) throw new Error("registry read failed");
    return reg.chains.get(c);
  },
}));

import {
  createEgressChainNoticeHook,
  EGRESS_CHAIN_NOTICES,
  EGRESS_CHAIN_PROMPT_SECTIONS,
  egressChainNoticeFor,
  egressChainPromptSection,
} from "@/server/egress-chain-notice-hook";
import { VEND_AGENT_TEXT } from "@/server/credential-broker/vend-agent-text";
import { VEND_SUBREASONS } from "@/server/credential-broker/vend-audit-keys";

const CONV = "11111111-1111-4111-8111-111111111111";
const sig = () => ({ signal: new AbortController().signal });
const bash = (event: "PostToolUse" | "PostToolUseFailure", agentId?: string): HookInput => ({
  hook_event_name: event,
  session_id: "s",
  transcript_path: "/t",
  cwd: "/w",
  tool_name: "Bash",
  tool_input: { command: "git fetch" },
  tool_use_id: "t1",
  ...(event === "PostToolUse" ? { tool_response: "ok" } : { error: "exit 128", is_interrupt: false }),
  ...(agentId !== undefined ? { agent_id: agentId } : {}),
}) as HookInput;
const ctx = (out: unknown) => (out as { hookSpecificOutput?: { additionalContext?: string } }).hookSpecificOutput?.additionalContext;

beforeEach(() => {
  reg.chains.clear();
  reg.throwOnRead = false;
});

describe("which cause gets which notice (the end-cause table)", () => {
  it.each([
    ["chain-dead", null, "chainDead"],
    ["token-expiry", null, "tokenExpiry"],
    ["web-off", null, "sessionRestart"],
    ["flag-off", null, "sessionRestart"],
    ["refused", "b1-refused", "refused"],
    ["refused", "mint-failed", "refused"],
    ["refused", "spawn-failed", "refused"],
    ["refused", "repository-fork-network", "refusedForkNetwork"],
    // CPO P4, CTO R8: an empty scope is not "no repository connected" unless the tombstone carries the marker (fail-safe).
    ["refused", "scope-empty", "refused"],
    ["refused", "flag-unreadable", "refused"],
    // CPO Q3: web access off, or unread, when the session started.
    ["refused", "web-off", "refusedWebOff"],
  ] as const)("%s (stage %s) -> %s", (cause, stage, key) => {
    expect(egressChainNoticeFor({ generation: 1, state: "ended", cause, stage } as never, false)).toBe(EGRESS_CHAIN_NOTICES[key]);
  });

  it("scope-empty with the repoNotConnected marker -> refusedNoRepository (CPO P4, CTO R8)", () => {
    expect(egressChainNoticeFor({ generation: 1, state: "ended", cause: "refused", stage: "scope-empty", repoNotConnected: true }, false)).toBe(
      EGRESS_CHAIN_NOTICES.refusedNoRepository,
    );
  });

  it.each(["flag-unreadable", "b1-refused"] as const)("%s with a forced marker still -> refused (only scope-empty reads it)", (stage) => {
    expect(egressChainNoticeFor({ generation: 1, state: "ended", cause: "refused", stage, repoNotConnected: true }, false)).toBe(EGRESS_CHAIN_NOTICES.refused);
  });

  // #11637 (CPO, 2026-12-30): the limit of simultaneous conversations has its own ending; any other failed start has not.
  it.each([[false, "refusedChainCap", "refused"], [true, "refusedChainCapOpen", "refusedOpen"]] as const)("spawn-failed with the chainCap marker, public reads %s -> %s, or %s when a new conversation would not help", (publicReads, key, general) => {
    const s = { generation: 1, state: "ended", cause: "refused", stage: "spawn-failed", chainCap: true } as const;
    expect(egressChainNoticeFor(s, publicReads, true)).toBe(EGRESS_CHAIN_NOTICES[key]);
    expect(egressChainPromptSection({ stage: "spawn-failed", publicReads, chainCap: true, newConversationMayHelp: true })).toBe(publicReads ? EGRESS_CHAIN_PROMPT_SECTIONS.refusedChainCapOpen : null);
    // Review of #15092 (CTO): the limit is met before the token is minted, so another cause can stand beside it.
    expect(egressChainNoticeFor(s, publicReads, false)).toBe(EGRESS_CHAIN_NOTICES[general]);
    expect(egressChainPromptSection({ stage: "spawn-failed", publicReads, chainCap: true })).toBe(publicReads ? EGRESS_CHAIN_PROMPT_SECTIONS.refusedOpen : null);
  });

  it.each(["flag-unreadable", "b1-refused", "mint-failed", "scope-empty"] as const)("%s with a forced chainCap marker keeps its text (only spawn-failed reads it)", (stage) => {
    const s = { generation: 1, state: "ended", cause: "refused", stage } as const;
    for (const [publicReads, newConversationMayHelp] of [[true, true], [true, false], [false, true], [false, false]]) {
      expect(egressChainNoticeFor({ ...s, chainCap: true }, publicReads, newConversationMayHelp)).toBe(egressChainNoticeFor(s, publicReads, newConversationMayHelp));
      expect(egressChainPromptSection({ stage, publicReads, chainCap: true, newConversationMayHelp })).toBe(egressChainPromptSection({ stage, publicReads, newConversationMayHelp }));
    }
  });

  // #11637 (CPO, 2026-12-31): a new conversation is suggested only where it can help.
  it("flag-unreadable: the retry ending only with public reads and the dispatcher's word that nothing else is wrong", () => {
    const s = { generation: 1, state: "ended", cause: "refused", stage: "flag-unreadable" } as const;
    expect(egressChainNoticeFor(s, true, true)).toBe(EGRESS_CHAIN_NOTICES.refusedFlagUnreadableOpen);
    expect(egressChainPromptSection({ stage: "flag-unreadable", publicReads: true, newConversationMayHelp: true })).toBe(EGRESS_CHAIN_PROMPT_SECTIONS.refusedFlagUnreadableOpen);
    expect(egressChainNoticeFor(s, true, false)).toBe(EGRESS_CHAIN_NOTICES.refusedOpen);
    expect(egressChainNoticeFor(s, false, true)).toBe(EGRESS_CHAIN_NOTICES.refused);
    expect(egressChainPromptSection({ stage: "flag-unreadable", publicReads: false, newConversationMayHelp: true })).toBeNull();
    // Another stage never reads it.
    expect(egressChainNoticeFor({ ...s, stage: "b1-refused" }, true, true)).toBe(EGRESS_CHAIN_NOTICES.refusedOpen);
  });

  // CPO Q1, Q8; CLO K7: a session that still reads public repositories never hears that GitHub can't be reached, and never the
  // no-connected-repository text, marker or not.
  it.each([
    ["b1-refused", "refusedOpen"],
    ["scope-empty", "refusedOpen"],
    ["mint-failed", "refusedOpen"],
    ["spawn-failed", "refusedOpen"],
    ["flag-unreadable", "refusedOpen"],
    ["repository-fork-network", "refusedForkNetworkOpen"],
  ] as const)("refused at %s with public reads -> %s, as notice and as prompt section", (stage, key) => {
    for (const marker of [{}, { repoNotConnected: true as const }]) {
      expect(egressChainNoticeFor({ generation: 1, state: "ended", cause: "refused", stage, ...marker }, true)).toBe(EGRESS_CHAIN_NOTICES[key]);
    }
    expect(egressChainPromptSection({ stage, publicReads: true })).toBe(EGRESS_CHAIN_PROMPT_SECTIONS[key]);
  });

  it("a closed session's prompt section: fork network and web access off only; the generic section covers the rest", () => {
    const section = (stage: Parameters<typeof egressChainPromptSection>[0]["stage"]) => egressChainPromptSection({ stage, publicReads: false });
    expect(section("repository-fork-network")).toBe(EGRESS_CHAIN_PROMPT_SECTIONS.refusedForkNetwork);
    expect(section("web-off")).toBe(EGRESS_CHAIN_PROMPT_SECTIONS.refusedWebOff);
    for (const stage of ["b1-refused", "scope-empty", "mint-failed", "spawn-failed", "flag-unreadable", "disposed"] as const) expect(section(stage), stage).toBeNull();
  });

  it.each(["chain-dead", "token-expiry", "web-off", "flag-off"])("%s: a chain that ran and ended has the same notice either way", (cause) => {
    const s = { generation: 1, state: "ended", cause, stage: null } as never;
    expect(egressChainNoticeFor(s, true)).toBe(egressChainNoticeFor(s, false));
  });

  it.each(["session-end", "factory-throw", "superseded"])("%s -> no notice", (cause) => {
    expect(egressChainNoticeFor({ generation: 1, state: "ended", cause, stage: null } as never, false)).toBeNull();
  });

  it.each(["starting", "live", "disposing"])("a %s chain -> no notice (only an ended chain has a terminal cause)", (state) => {
    expect(egressChainNoticeFor({ generation: 1, state, cause: "chain-dead", stage: null } as never, false)).toBeNull();
  });
});

describe("the hook (R11)", () => {
  it("live chain: nothing injected", async () => {
    reg.chains.set(CONV, { generation: 3, state: "live", cause: null, stage: null });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    expect(await hook(bash("PostToolUse"), "t1", sig())).toEqual({});
  });

  it("dead chain: exactly one injection across two Bash calls, the first a non-zero exit through PostToolUseFailure", async () => {
    reg.chains.set(CONV, { generation: 3, state: "ended", cause: "chain-dead", stage: "hook-exit" });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    const first = await hook(bash("PostToolUseFailure"), "t1", sig());
    expect(first).toEqual({ hookSpecificOutput: { hookEventName: "PostToolUseFailure", additionalContext: EGRESS_CHAIN_NOTICES.chainDead } });
    expect(await hook(bash("PostToolUse"), "t2", sig())).toEqual({});
    expect(await hook(bash("PostToolUseFailure"), "t3", sig())).toEqual({});
  });

  it("a PostToolUse delivery names its own event", async () => {
    reg.chains.set(CONV, { generation: 3, state: "ended", cause: "token-expiry", stage: null });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    expect(await hook(bash("PostToolUse"), "t1", sig())).toEqual({
      hookSpecificOutput: { hookEventName: "PostToolUse", additionalContext: EGRESS_CHAIN_NOTICES.tokenExpiry },
    });
  });

  it("a subagent call then a main-agent call: one injection each, and a second call of either gets none", async () => {
    reg.chains.set(CONV, { generation: 3, state: "ended", cause: "web-off", stage: null });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    expect(ctx(await hook(bash("PostToolUse", "agent-a"), "t1", sig()))).toBe(EGRESS_CHAIN_NOTICES.sessionRestart);
    expect(ctx(await hook(bash("PostToolUse"), "t2", sig()))).toBe(EGRESS_CHAIN_NOTICES.sessionRestart);
    expect(await hook(bash("PostToolUse", "agent-a"), "t3", sig())).toEqual({});
    expect(await hook(bash("PostToolUseFailure"), "t4", sig())).toEqual({});
    expect(ctx(await hook(bash("PostToolUseFailure", "agent-b"), "t5", sig()))).toBe(EGRESS_CHAIN_NOTICES.sessionRestart);
  });

  it("a superseded generation: none (the registry holds a later generation)", async () => {
    reg.chains.set(CONV, { generation: 4, state: "ended", cause: "chain-dead", stage: "probe-timeout" });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    expect(await hook(bash("PostToolUse"), "t1", sig())).toEqual({});
  });

  it("no registry entry (session-end removed it): none", async () => {
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    expect(await hook(bash("PostToolUse"), "t1", sig())).toEqual({});
  });

  it("a refused session gets the refused notice once; scope-empty with no repository connected gets the no-connected-repository variant (AC-B27, CTO R8)", async () => {
    reg.chains.set(CONV, { generation: 7, state: "ended", cause: "refused", stage: "b1-refused" });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 7, publicReads: false });
    expect(ctx(await hook(bash("PostToolUse"), "t1", sig()))).toBe(EGRESS_CHAIN_NOTICES.refused);
    expect(await hook(bash("PostToolUse"), "t2", sig())).toEqual({});
    reg.chains.set(CONV, { generation: 8, state: "ended", cause: "refused", stage: "scope-empty", repoNotConnected: true });
    const hook2 = createEgressChainNoticeHook({ conversationId: CONV, generation: 8, publicReads: false });
    expect(ctx(await hook2(bash("PostToolUse"), "t3", sig()))).toBe(EGRESS_CHAIN_NOTICES.refusedNoRepository);
  });

  it("the hook passes `publicReads` on: a refused session that still reads public repositories gets the open notice", async () => {
    reg.chains.set(CONV, { generation: 9, state: "ended", cause: "refused", stage: "scope-empty", repoNotConnected: true });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 9, publicReads: true });
    expect(ctx(await hook(bash("PostToolUse"), "t1", sig()))).toBe(EGRESS_CHAIN_NOTICES.refusedOpen);
  });

  it("the hook passes `newConversationMayHelp` and the chainCap marker on; without the first the general text stays", async () => {
    reg.chains.set(CONV, { generation: 9, state: "ended", cause: "refused", stage: "flag-unreadable" });
    const at = { conversationId: CONV, generation: 9, publicReads: true };
    expect(ctx(await createEgressChainNoticeHook({ ...at, newConversationMayHelp: true })(bash("PostToolUse"), "t1", sig()))).toBe(EGRESS_CHAIN_NOTICES.refusedFlagUnreadableOpen);
    expect(ctx(await createEgressChainNoticeHook(at)(bash("PostToolUse"), "t2", sig()))).toBe(EGRESS_CHAIN_NOTICES.refusedOpen);
    reg.chains.set(CONV, { generation: 9, state: "ended", cause: "refused", stage: "spawn-failed", chainCap: true });
    expect(ctx(await createEgressChainNoticeHook({ ...at, newConversationMayHelp: true })(bash("PostToolUse"), "t3", sig()))).toBe(EGRESS_CHAIN_NOTICES.refusedChainCapOpen);
    expect(ctx(await createEgressChainNoticeHook(at)(bash("PostToolUse"), "t4", sig()))).toBe(EGRESS_CHAIN_NOTICES.refusedOpen);
  });

  it("a throw: no output, and the hook stays usable", async () => {
    reg.throwOnRead = true;
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    expect(await hook(bash("PostToolUse"), "t1", sig())).toEqual({});
    reg.throwOnRead = false;
    reg.chains.set(CONV, { generation: 3, state: "ended", cause: "chain-dead", stage: "hook-exit" });
    expect(ctx(await hook(bash("PostToolUse"), "t2", sig()))).toBe(EGRESS_CHAIN_NOTICES.chainDead);
  });

  it("a non-Bash tool, or another event, gets nothing and does not spend the notice", async () => {
    reg.chains.set(CONV, { generation: 3, state: "ended", cause: "chain-dead", stage: "hook-exit" });
    const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: 3, publicReads: false });
    expect(await hook({ ...bash("PostToolUse"), tool_name: "Read" } as HookInput, "t1", sig())).toEqual({});
    expect(await hook({ ...bash("PostToolUse"), hook_event_name: "PreToolUse" } as HookInput, "t1", sig())).toEqual({});
    expect(await hook(null as never, "t1", sig())).toEqual({});
    expect(ctx(await hook(bash("PostToolUse"), "t2", sig()))).toBe(EGRESS_CHAIN_NOTICES.chainDead);
  });

  it("never sets updatedToolOutput, for any cause and either event (ADR-287 decision 7)", async () => {
    const causes = ["chain-dead", "token-expiry", "web-off", "flag-off", "refused", "session-end", "superseded"];
    let driven = 0;
    for (const [i, cause] of causes.entries()) {
      reg.chains.set(CONV, { generation: i, state: "ended", cause, stage: cause === "refused" ? "scope-empty" : null });
      const hook = createEgressChainNoticeHook({ conversationId: CONV, generation: i, publicReads: false });
      for (const ev of ["PostToolUse", "PostToolUseFailure"] as const) {
        const s = JSON.stringify(await hook(bash(ev, ev), "t", sig()));
        expect(s).not.toContain("updatedToolOutput");
        expect(s).not.toContain("updatedMCPToolOutput");
        driven += 1;
      }
    }
    expect(driven).toBe(causes.length * 2);
  });
});

describe("the texts: constant copy-deck rows (AC-L17, CLO L8)", () => {
  const DECK_PATH = resolve(__dirname, "../../../knowledge-base/product/design/approvals/credential-vend-copy-deck.md");
  const deck = readFileSync(DECK_PATH, "utf8");
  const rows = new Map(
    deck
      .split("\n")
      .filter((l) => l.startsWith("| Agent notice | "))
      .map((l) => {
        const m = /^\| Agent notice \| (.+?) \| (.+) \|$/.exec(l);
        if (!m) throw new Error(`unparsed deck row: ${l}`);
        return [m[1], m[2]] as const;
      }),
  );
  const SIGNED = "copywriter signed off 2026-12-26";
  const BY_LABEL: ReadonlyArray<[string, keyof typeof EGRESS_CHAIN_NOTICES]> = [
    [`chain-dead (${SIGNED})`, "chainDead"],
    [`token-expiry (${SIGNED})`, "tokenExpiry"],
    [`web-off, flag-off (opens with the \`session-restart-required\` cause sentence, session block shared with token-expiry; ${SIGNED})`, "sessionRestart"],
    [`refused, default (${SIGNED})`, "refused"],
    [`refused, no connected repository (${SIGNED})`, "refusedNoRepository"],
    [`refused, private repository in a fork network (${SIGNED})`, "refusedForkNetwork"],
    [`refused, public reads still work (${SIGNED})`, "refusedOpen"],
    [`refused, Agent web access off or unread when the session started (${SIGNED})`, "refusedWebOff"],
    [`refused, private repository in a fork network, public reads still work (${SIGNED})`, "refusedForkNetworkOpen"],
    ["refused, limit of simultaneous conversations reached (#11637, 2026-12-31)", "refusedChainCap"],
    ["refused, limit of simultaneous conversations reached, public reads still work (#11637, 2026-12-31)", "refusedChainCapOpen"],
    ["refused, GitHub access setting unread when the session started, public reads still work (#11637, 2026-12-31)", "refusedFlagUnreadableOpen"],
  ];

  it("the endings of the limit and of the unread setting, in full (CPO, 2026-12-30 and 2026-12-31)", () => {
    const CAP =
      "If the user's request needs something from GitHub that your tools can't do, tell the user that Soleur has reached its limit of conversations using GitHub access at the same time, so it can't be done from this conversation right now. Suggest starting a new conversation in about 15 minutes; it may get access then. Otherwise you do not need to mention this.";
    const UNREAD =
      "If the user's request needs something from GitHub that your tools can't do, tell the user that Soleur could not read this workspace's GitHub access setting when this session started, so it can't be done from this conversation right now. Suggest starting a new conversation; it may get access then, because Soleur reads the setting again. Otherwise you do not need to mention this.";
    for (const key of ["refusedChainCap", "refusedChainCapOpen"] as const) expect(EGRESS_CHAIN_NOTICES[key].endsWith(` ${CAP}`), key).toBe(true);
    expect(EGRESS_CHAIN_NOTICES.refusedFlagUnreadableOpen.endsWith(` ${UNREAD}`)).toBe(true);
  });

  it.each(BY_LABEL)("%s equals the deck row byte for byte", (label, key) => {
    expect(rows.get(label), label).toBeDefined();
    expect(EGRESS_CHAIN_NOTICES[key]).toBe(rows.get(label));
  });

  it("every Agent notice row of the deck is produced, and every notice has a row", () => {
    expect([...rows.keys()].sort()).toEqual(BY_LABEL.map(([l]) => l).sort());
    expect(Object.keys(EGRESS_CHAIN_NOTICES).sort()).toEqual(BY_LABEL.map(([, k]) => k).sort());
  });

  it("the web-off / flag-off notice opens with the session-restart-required cause sentence and shares token-expiry's session block (CPO P-d as amended 2026-12-11)", () => {
    const original = VEND_AGENT_TEXT["session-restart-required"]({ subreason: "flag-off" }, "request");
    const cause = "GitHub access settings for this workspace changed during this conversation.";
    expect(original.startsWith(cause)).toBe(true);
    expect(EGRESS_CHAIN_NOTICES.sessionRestart.startsWith(`Soleur notice: ${cause} `)).toBe(true);
    const block = (t: string) => {
      const a = t.indexOf("If a recent `git` or `gh` command failed");
      const end = "After a push, the user opens the pull request for that branch on GitHub.";
      const b = t.indexOf(end);
      expect(a, t).toBeGreaterThan(0);
      expect(b, t).toBeGreaterThan(a);
      return t.slice(a, b + end.length);
    };
    expect(block(EGRESS_CHAIN_NOTICES.sessionRestart)).toBe(block(EGRESS_CHAIN_NOTICES.tokenExpiry));
    // A notice is attached to no command: nothing to "retry there" (copywriter C4, CPO 2026-12-11).
    expect(EGRESS_CHAIN_NOTICES.sessionRestart).not.toMatch(/retry there/);
    // CPO review P10 as amended by fix-round P5 (2026-12-11): an approval does not carry over; no gate is promised that a
    // flag-off new conversation would not have.
    expect(EGRESS_CHAIN_NOTICES.sessionRestart).toMatch(
      /suggest starting a new conversation, where the current settings apply\. An approval the Owner gave in this conversation does not carry over to it\.$/,
    );
  });

  it("the platform-tool sentence names a tool only if it is in the tool list, and the user opens the pull request (CPO review P3)", () => {
    const TOOLS =
      "Use the platform tools instead if they are in your tool list: `github_push_branch` for a push, and the `github_read_*` and `github_list_*` tools to read. After a push, the user opens the pull request for that branch on GitHub.";
    for (const key of ["chainDead", "tokenExpiry", "sessionRestart", "refused", "refusedOpen", "refusedChainCap", "refusedChainCapOpen", "refusedFlagUnreadableOpen"] as const) expect(EGRESS_CHAIN_NOTICES[key], key).toContain(TOOLS);
    // CPO 2026-12-24: the read tools never register for a private repository, and a missing push tool is said before the work starts.
    for (const fork of [EGRESS_CHAIN_NOTICES.refusedForkNetwork, EGRESS_CHAIN_NOTICES.refusedForkNetworkOpen]) {
    expect(fork).toContain("For a push, use `github_push_branch` if it is in your tool list. After a push, the user opens the pull request for that branch on GitHub.");
    expect(fork).toContain("If `github_push_branch` is not in your tool list, tell the user before you start work that would need a push");
    expect(fork).not.toMatch(/github_(read|list)_/);
    }
    // CPO Q3: none is registered with web access off.
    expect(EGRESS_CHAIN_NOTICES.refusedWebOff).not.toMatch(/platform tool|github_/);
    expect(EGRESS_CHAIN_NOTICES.refusedNoRepository).not.toContain("github_push_branch");
  });

  it("chain-dead: an approval still covers a later retry only if it was not used yet (CPO review P8)", () => {
    expect(EGRESS_CHAIN_NOTICES.chainDead).toContain(
      "If the user asks again later, retry the same command unchanged once. An approval the Owner gave that was not used yet still covers it until 1 hour after it was requested; otherwise the Owner must approve again.",
    );
    expect(EGRESS_CHAIN_NOTICES.chainDead).not.toMatch(/already gave still covers/);
  });

  // CPO review P2 (2026-12-11): there is no `create_pull_request` tool to point the agent at, in any refusal text or notice.
  it("no string in VEND_AGENT_TEXT or EGRESS_CHAIN_NOTICES contains `create_pull_request` (CPO review P2)", () => {
    for (const [key, t] of Object.entries(EGRESS_CHAIN_NOTICES)) expect(t, key).not.toContain("create_pull_request");
    const SUBREASONS = [undefined, ...VEND_SUBREASONS];
    const CONTEXTS = [{}, { read: true }, { read: false }, { webAccessSeenOn: false }, { webAccessSeenOn: true }, { afterUsedApproval: true }, { capScope: "conversation" as const }, { liftsAt: "10:42 UTC" }];
    let checked = 0;
    for (const [reason, text] of Object.entries(VEND_AGENT_TEXT)) {
      for (const what of ["push", "request"] as const) {
        for (const subreason of SUBREASONS) {
          for (const ctx of CONTEXTS) {
            expect(text({ ...ctx, subreason }, what), `${reason} ${what} ${subreason} ${JSON.stringify(ctx)}`).not.toContain("create_pull_request");
            checked++;
          }
        }
      }
    }
    expect(checked).toBeGreaterThan(0);
  });

  // CPO fix-round P5 (2026-12-11): a new conversation is promised no approval gate it may not have (UI-3). The `pending` row's
  // "a new commit changes the request and needs a new approval" is a same-conversation sentence the ruling keeps unchanged
  // ("No other sentence changes"). For a request, `pending` and `no-approval` end with the second sentence (CPO AN-E3, 2026-12-27),
  // of the same kind. These two are the allowed occurrences of "needs a new approval".
  it("no string in EGRESS_CHAIN_NOTICES or VEND_AGENT_TEXT promises a new approval in a new conversation (CPO fix-round P5)", () => {
    const BANNED = ["needs a new approval", "where the Owner must approve again", "must approve again there"];
    const KEPT = ["a new commit changes the request and needs a new approval", "Do not change the request or any file it reads: any change needs a new approval"];
    const check = (t: string, label: string) => {
      const scrubbed = KEPT.reduce((text, kept) => text.split(kept).join(""), t);
      for (const b of BANNED) expect(scrubbed, `${label}: ${b}`).not.toContain(b);
    };
    for (const [key, t] of Object.entries(EGRESS_CHAIN_NOTICES)) check(t, key);
    const SUBREASONS = [undefined, ...VEND_SUBREASONS];
    const CONTEXTS = [{}, { read: true }, { read: false }, { webAccessSeenOn: false }, { webAccessSeenOn: true }, { afterUsedApproval: true }, { capScope: "conversation" as const }, { liftsAt: "10:42 UTC" }];
    let checked = 0;
    for (const [reason, text] of Object.entries(VEND_AGENT_TEXT)) {
      for (const what of ["push", "request"] as const) {
        for (const subreason of SUBREASONS) {
          for (const ctx of CONTEXTS) {
            check(text({ ...ctx, subreason }, what), `${reason} ${what} ${subreason} ${JSON.stringify(ctx)}`);
            checked++;
          }
        }
      }
    }
    expect(checked).toBeGreaterThan(0);
  });

  it("every notice starts with the platform prefix", () => {
    for (const t of Object.values(EGRESS_CHAIN_NOTICES)) expect(t.startsWith("Soleur notice: "), t).toBe(true);
  });

  it("no notice interpolates anything: printable ASCII, no placeholder, no B-1 condition or member named (CLO L8)", () => {
    for (const t of Object.values(EGRESS_CHAIN_NOTICES)) {
      expect(t).toMatch(/^[\x20-\x7e]+$/);
      expect(t).not.toMatch(/[{}]/);
      expect(t).not.toMatch(/b1|store-absent|personnel|org-list|allowlist/i);
    }
  });

  it("the module holds the texts as literals: no template substitution and no import of the broker", () => {
    const file = resolve(__dirname, "../server/egress-chain-notice-hook.ts");
    const src = readFileSync(file, "utf8");
    expect(src).not.toMatch(/\$\{/);
    expect(src).not.toMatch(/credential-broker/);
  });
});
