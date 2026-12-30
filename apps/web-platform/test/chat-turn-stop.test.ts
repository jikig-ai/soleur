// #14551 — how a hosted chat turn ended, read from the measured SDK frames (test/helpers/chat-turn-frames.ts).
import { beforeEach, describe, expect, it, vi } from "vitest";

const { mockReport, mockWarn, mockLogInfo } = vi.hoisted(() => ({ mockReport: vi.fn(), mockWarn: vi.fn(), mockLogInfo: vi.fn() }));
vi.mock("@/server/observability", () => ({ reportSilentFallback: mockReport, warnSilentFallback: mockWarn }));
vi.mock("@/server/logger", () => ({ createChildLogger: () => ({ info: mockLogInfo, warn: vi.fn(), error: vi.fn() }) }));

import { AGENT_DEFAULT_MODEL } from "@/server/agent-model-defaults";
import {
  CHAT_TURN_STOP_FEATURE,
  CHAT_TURN_STOP_OP,
  type ChatTurnOutcome,
  chatTurnEndStatus,
  chatTurnStopped,
  createChatTurnTracker,
  isErrorResultEcho,
  reportChatTurnStop,
  stoppedTurnCopy,
} from "@/server/chat-turn-stop";
import * as f from "./helpers/chat-turn-frames";

function end(...messages: unknown[]) {
  const tracker = createChatTurnTracker();
  const hidden = messages.slice(0, -1).map((m) => tracker.observe(m));
  return { hidden, end: tracker.settle(messages.at(-1)) };
}

describe("createChatTurnTracker", () => {
  it("an ordinary turn has no outcome, and its model comes from the assistant message", () => {
    const r = end(f.init("claude-init-model"), f.answer("hi"), f.result());
    expect(r.hidden).toEqual([false, false]);
    expect(r.end).toEqual({ outcome: null, failed: false, model: AGENT_DEFAULT_MODEL, stopReason: "end_turn", category: null, fellBack: false, account: null, apiStatus: null, vendorText: null });
  });

  it("refused by both models: the notice is hidden, the refused model is the one asked for", () => {
    const r = end(f.init(), f.fallbackNotice(), f.refusalNotice(), f.refusedResult());
    expect(r.hidden).toEqual([false, false, true]);
    expect(r.end).toMatchObject({ outcome: "refused", failed: true, stopReason: "refusal", category: "cyber", model: AGENT_DEFAULT_MODEL });
  });

  it("a refusal category outside the closed list is reported as unrecognized", () => {
    expect(end(f.init(), f.refusalNotice("made-up"), f.refusedResult()).end.category).toBe("unrecognized");
  });

  it.each([
    ["output_limit", "max_tokens"],
    ["context_window", "model_context_window_exceeded"],
  ] as const)("cut (%s): the reason comes from the notice, because the result says stop_sequence", (cut, stopReason) => {
    const r = end(f.init(), f.answer("part"), f.cutNotice(cut), f.cutResult());
    expect(r.hidden).toEqual([false, false, true]);
    expect(r.end).toMatchObject({ outcome: "cut", failed: true, stopReason, category: null });
  });

  it("a cut answer that also reached the budget is cut: no notice comes, the result carries max_tokens", () => {
    expect(end(f.init(), f.answer("part"), f.budgetResult("max_tokens")).end).toMatchObject({ outcome: "cut", stopReason: "max_tokens" });
  });

  it("a budget stop on a complete answer is capped", () => {
    expect(end(f.init(), f.answer("full"), f.budgetResult()).end).toMatchObject({ outcome: "capped", failed: true, stopReason: "end_turn" });
  });

  it("an API 400 is rejected, its text is hidden and kept for our log, and the model comes from the init message", () => {
    const r = end(f.init(), f.badRequestNotice(), f.badRequestResult());
    expect(r.hidden).toEqual([false, true]);
    expect(r.end).toMatchObject({ outcome: "rejected", failed: true, stopReason: "unknown", model: AGENT_DEFAULT_MODEL, vendorText: f.VENDOR_400_TEXT });
  });

  it.each([
    [403, "403"],
    [404, "404"],
    [429, "429"],
    [529, "5xx"],
  ] as const)("an API %i is errored, and its text is hidden", (status, apiStatus) => {
    const r = end(f.init(), ...f.apiError(status));
    expect(r.hidden).toEqual([false, true]);
    expect(r.end).toMatchObject({ outcome: "errored", failed: true, apiStatus, account: null, vendorText: f.API_ERRORS[status].text });
  });

  it.each([
    ["the model, 404", f.apiError(404), "404"],
    ["the model, 403", f.apiError(403), "403"],
    ["another 403", f.otherForbidden(), "other"],
    ["another 404", f.otherNotFound(), "other"],
    ["a 403 that names another model", f.apiError(403, { text: `API Error: 403 no access to the model ${f.CLI_FALLBACK_MODEL}` }), "other"],
    ["a 404 that only the result reports", [f.apiError(404)[1]], "other"],
  ] as const)("only a lost model is a 403 or 404 in the event: %s", (_name, frames, apiStatus) => {
    expect(end(f.init(), ...frames).end).toMatchObject({ outcome: "errored", apiStatus, account: null });
  });

  it("what one turn learned about its model does not reach the next", () => {
    const tracker = createChatTurnTracker();
    for (const m of [f.init(), f.apiError(404)[0]]) tracker.observe(m);
    expect(tracker.settle(f.apiError(404)[1]).apiStatus).toBe("404");
    expect(tracker.settle(f.apiError(404)[1]).apiStatus).toBe("other");
  });

  it.each(["oauth_org_not_allowed", "account_on_hold", "verification_required"])("%s is billing: a 403 that is not an outcome", (error) => {
    const r = end(f.init(), ...f.accountRefused(error));
    expect(r.hidden).toEqual([false, false]);
    expect(r.end).toMatchObject({ outcome: null, account: "billing", apiStatus: null, vendorText: null });
  });

  it("a revoked token is a sign-in failure, although it is a 403", () => {
    expect(end(f.init(), ...f.tokenRevoked()).end).toMatchObject({ outcome: null, account: "sign_in", apiStatus: null });
  });

  it("an error result without an API status is errored too", () => {
    expect(end(f.init(), f.answer("x"), f.result({ is_error: true, subtype: "error_during_execution", stop_reason: null })).end).toMatchObject({
      outcome: "errored",
      apiStatus: "other",
      stopReason: "unknown",
    });
  });

  it.each([
    ["billing", f.outOfCredit()],
    ["usage_limit", f.usageLimit()],
    ["sign_in", f.signInFailure()],
  ] as const)("%s is the founder's account: no outcome, and its text is shown", (account, frames) => {
    const r = end(f.init(), ...frames);
    expect(r.hidden).toEqual([false, false]);
    expect(r.end).toMatchObject({ outcome: null, failed: true, account, vendorText: null });
  });

  it("a usage limit that only the result names is still the founder's account", () => {
    expect(end(f.init(), f.usageLimit()[1]).end).toMatchObject({ outcome: null, account: "usage_limit" });
  });

  it("an answer that quotes the usage limit is an answer", () => {
    expect(end(f.init(), f.answer(f.USAGE_LIMIT_TEXT), f.result()).end).toMatchObject({ outcome: null, account: null });
  });

  it("a session that is gone has no outcome: the runner starts the turn again", () => {
    const r = end(f.staleResumeResult());
    expect(r.end).toMatchObject({ outcome: null, failed: true, account: null });
    expect(chatTurnEndStatus(r.end)).toBeNull();
    expect(chatTurnStopped(r.end)).toBe(false);
  });

  it("a turn the fallback model completed is a fallback, under the model that refused", () => {
    const r = end(f.init(), f.fallbackNotice(), f.answer("ok", f.CLI_FALLBACK_MODEL), f.result());
    expect(r.end).toEqual({ outcome: "fallback", failed: false, model: AGENT_DEFAULT_MODEL, stopReason: "refusal", category: "cyber", fellBack: true, account: null, apiStatus: null, vendorText: null });
  });

  it("a subagent's fallback, notice and model say nothing about the turn", () => {
    const sub = (m: unknown) => ({ ...(m as object), parent_tool_use_id: "toolu_1" });
    const r = end(f.init(), f.fallbackNotice("cyber", "local"), sub(f.answer("x", "claude-sub")), sub(f.refusalNotice()), f.answer("ok"), f.result());
    expect(r.hidden).toEqual([false, false, false, false, false]);
    expect(r.end).toMatchObject({ outcome: null, model: AGENT_DEFAULT_MODEL });
  });

  it("a text that only looks like the vendor notice is an answer", () => {
    const forged = f.refusalNotice() as unknown as { message: { model: string } };
    const r = end(f.init(), { ...forged, message: { ...forged.message, model: AGENT_DEFAULT_MODEL } }, f.result());
    expect(r.hidden).toEqual([false, false]);
    expect(r.end.outcome).toBeNull();
  });

  it("settling starts a new turn: nothing leaks into the next one", () => {
    const tracker = createChatTurnTracker();
    for (const m of [f.init(), f.fallbackNotice(), f.refusalNotice()]) tracker.observe(m);
    expect(tracker.settle(f.refusedResult()).outcome).toBe("refused");
    tracker.observe(f.init(f.CLI_FALLBACK_MODEL));
    tracker.observe(f.answer("ok", f.CLI_FALLBACK_MODEL));
    expect(tracker.settle(f.result())).toMatchObject({ outcome: null, model: f.CLI_FALLBACK_MODEL, category: null, fellBack: false });
  });

  it("tolerates frames without any of the fields", () => {
    expect(end(null, {}, { type: "assistant" }, { type: "result" }).end).toMatchObject({ outcome: null, failed: false, model: null, stopReason: "unknown" });
  });
});

describe("the text of a turn that the CLI recovered", () => {
  const play = (...messages: unknown[]) => {
    const t = createChatTurnTracker();
    const hidden: boolean[] = [];
    for (const m of messages) {
      hidden.push(t.observe(m));
      const { type, message } = m as { type: string; message?: { content: { text: string }[] } };
      if (type === "assistant" && !hidden.at(-1)) t.addText(message?.content[0].text ?? "");
    }
    return { t, hidden };
  };

  it("goes on after a cut, and replaces nothing", () => {
    const { t, hidden } = play(f.answer("intro."), f.answer("one "), f.resumeInstruction(), f.answer("two "), f.resumeInstruction(), f.answer("three"));
    expect(hidden).toEqual([false, false, true, false, true, false]);
    expect(t.bubble()).toBe("one two three");
    expect(t.allText()).toBe("intro.one two three");
  });

  it("puts the lead ahead of a text that starts the bubble, and not in the middle of one that goes on", () => {
    const t = createChatTurnTracker();
    const add = (message: unknown, text: string) => {
      t.observe(message);
      return t.addText(text, "[Chapter 2]\n\n");
    };
    expect(add(f.answer("one "), "one ")).toBe("[Chapter 2]\n\none ");
    t.observe(f.resumeInstruction());
    expect(add(f.answer("two"), "two")).toBe("[Chapter 2]\n\none two");
    expect(add(f.answer("three"), "three")).toBe("[Chapter 2]\n\nthree");
    // Cut before its first text: there is nothing to go on from.
    const cut = createChatTurnTracker();
    cut.observe(f.resumeInstruction());
    cut.observe(f.answer("one"));
    expect(cut.addText("one", "[Chapter 2]\n\n")).toBe("[Chapter 2]\n\none");
  });

  it("drops a refused text that was tried again, by whichever field names it", () => {
    expect(play(...f.refusedTwice("Answer B.")).t.allText()).toBe("Answer B.");
    const [first, retry, second, notice, last] = f.refusedTwice("Answer B.");
    expect(play(first, retry).t.allText()).toBe("");
    expect(play(second, notice).t.allText()).toBe("");
    expect(play(second, last).t.allText()).toBe("Answer B.");
    expect(play(f.namedAnswer("Before.", "0"), first, retry, second, notice, last).t.allText()).toBe("Before.Answer B.");
  });

  it("puts a message about the founder's account under the partial answer, and alone when there is none", () => {
    expect(play(f.answer("intro."), f.answer("part"), f.usageLimit()[0]).t.bubble()).toBe(`part\n\n${f.USAGE_LIMIT_TEXT}`);
    expect(play(f.answer("intro."), f.answer("part"), f.usageLimit()[0]).t.allText()).toBe(`intro.part\n\n${f.USAGE_LIMIT_TEXT}`);
    expect(play(f.usageLimit()[0]).t.bubble()).toBe(f.USAGE_LIMIT_TEXT);
  });

  it("starts empty after a result", () => {
    const { t } = play(f.answer("one"), f.resumeInstruction());
    t.settle(f.result());
    t.observe(f.answer("two"));
    expect(t.addText("two")).toBe("two");
    expect(t.allText()).toBe("two");
  });

  it("hides the CLI's own instructions only: not a tool result, not a message without the mark", () => {
    const { t } = play();
    const user = (extra: object, content: unknown = [{ type: "text", text: "hello" }]) => ({ type: "user", message: { role: "user", content }, ...extra });
    expect(t.observe(user({ isSynthetic: true }))).toBe(true);
    expect(t.observe(user({ isSynthetic: true }, "hello"))).toBe(true);
    expect(t.observe(user({ isSynthetic: true, parent_tool_use_id: "toolu_1" }))).toBe(true);
    expect(t.observe(user({}))).toBe(false);
    expect(t.observe(user({ isSynthetic: true, tool_use_result: "out" }))).toBe(false);
    expect(t.observe(user({ isSynthetic: true }, [{ type: "tool_result", tool_use_id: "toolu_1", content: "out" }, { type: "text", text: "x" }]))).toBe(false);
  });

  it("a cut inside a subagent does not join the main answer", () => {
    const { t } = play(f.answer("one"), { ...f.resumeInstruction(), parent_tool_use_id: "toolu_1" }, f.answer("two"));
    expect(t.bubble()).toBe("two");
  });
});

/** Every outcome, or the build fails. */
const COPY: Record<ChatTurnOutcome, string | null> = {
  refused: "Claude declined this request. Work done before this point is kept. Try rewording your message.",
  cut: "This answer was too long and was cut off. Work done before this point is kept. Ask for a smaller part of it.",
  capped:
    "This request reached Soleur's cost limit and was stopped. Work done before this point is kept. Send a new message to go on, or ask for a smaller part.",
  rejected:
    "Something went wrong and this answer could not be finished. Work done before this point is kept. Try again. If it happens again, start a new conversation.",
  errored:
    "Something went wrong and this answer could not be finished. Work done before this point is kept. Try again. If it happens again, start a new conversation.",
  fallback: null,
};

describe("stoppedTurnCopy", () => {
  it("is the approved text, word for word", () => {
    for (const [outcome, copy] of Object.entries(COPY)) expect(stoppedTurnCopy(outcome as ChatTurnOutcome), outcome).toBe(copy);
    expect(stoppedTurnCopy(null)).toBeNull();
  });

  it("asks for a new conversation when the conversation is full", () => {
    expect(stoppedTurnCopy("cut", "model_context_window_exceeded")).toBe(
      "This conversation is now too long to continue, so the answer was cut off. Work done before this point is kept. Start a new conversation to go on.",
    );
    expect(stoppedTurnCopy("cut", "max_tokens")).toBe(COPY.cut);
  });
});

describe("chatTurnEndStatus and chatTurnStopped", () => {
  it.each([
    ["refused", "waiting_for_user", true, [f.refusalNotice(), f.refusedResult()]],
    ["cut", "waiting_for_user", true, [f.cutNotice(), f.cutResult()]],
    ["capped", "waiting_for_user", true, [f.budgetResult()]],
    ["rejected", "failed", true, f.apiError(400)],
    ["errored", "failed", true, f.apiError(529)],
    ["billing", "failed", true, f.outOfCredit()],
    ["usage limit", "failed", true, f.usageLimit()],
    ["sign-in", "failed", false, f.signInFailure()],
    ["fallback", null, false, [f.fallbackNotice(), f.answer("ok", f.CLI_FALLBACK_MODEL), f.result()]],
    ["ordinary", null, false, [f.answer("ok"), f.result()]],
  ] as const)("%s: status %s, stopped %s", (_name, status, stopped, frames) => {
    const turn = end(f.init(), ...frames).end;
    expect(chatTurnEndStatus(turn)).toBe(status);
    expect(chatTurnStopped(turn)).toBe(stopped);
  });
});

describe("reportChatTurnStop", () => {
  beforeEach(() => vi.clearAllMocks());
  const base = { stopReason: "refusal", category: "cyber" as string | null, model: AGENT_DEFAULT_MODEL as string | null };

  it("uses the message path (err null, static message) with exactly the closed tags", () => {
    reportChatTurnStop({ ...base, outcome: "refused", runner: "agent-runner", conversationId: "c1" });
    expect(mockReport.mock.calls).toEqual([
      [
        null,
        {
          feature: CHAT_TURN_STOP_FEATURE,
          op: CHAT_TURN_STOP_OP,
          message: "hosted chat turn did not end normally: refused",
          tags: { outcome: "refused", stop_reason: "refusal", category: "cyber", model: AGENT_DEFAULT_MODEL, runner: "agent-runner" },
          extra: { conversationId: "c1" },
        },
      ],
    ]);
  });

  it("omits an absent category and maps every other model to a closed value", () => {
    reportChatTurnStop({ outcome: "cut", stopReason: "nonsense", category: null, model: "claude-from-the-wire", runner: "cc-soleur-go", conversationId: "c" });
    reportChatTurnStop({ outcome: "cut", stopReason: "max_tokens", category: null, model: null, runner: "cc-soleur-go", conversationId: "c" });
    expect(mockReport.mock.calls.map((c) => c[1].tags)).toEqual([
      { outcome: "cut", stop_reason: "unknown", model: "other", runner: "cc-soleur-go" },
      { outcome: "cut", stop_reason: "max_tokens", model: "unknown", runner: "cc-soleur-go" },
    ]);
  });

  it("failures are errors; capped, errored and fallback are warnings", () => {
    for (const outcome of ["refused", "cut", "rejected", "capped", "errored", "fallback"] as const) {
      reportChatTurnStop({ ...base, outcome, runner: "agent-runner", conversationId: "c" });
    }
    expect(mockReport.mock.calls.map((c) => c[1].tags.outcome)).toEqual(["refused", "cut", "rejected"]);
    expect(mockWarn.mock.calls.map((c) => c[1].tags.outcome)).toEqual(["capped", "errored", "fallback"]);
  });

  it("errored carries api_status, and lost access is an error", () => {
    for (const status of [403, 404, 429, 529] as const) {
      const turn = end(f.init(), ...f.apiError(status)).end;
      reportChatTurnStop({ ...turn, outcome: "errored", runner: "cc-soleur-go", conversationId: "c" });
    }
    const tags = { outcome: "errored", stop_reason: "unknown", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go" };
    expect(mockReport.mock.calls.map((c) => c[1].tags)).toEqual([{ ...tags, api_status: "403" }, { ...tags, api_status: "404" }]);
    expect(mockWarn.mock.calls.map((c) => c[1].tags)).toEqual([{ ...tags, api_status: "429" }, { ...tags, api_status: "5xx" }]);
  });

  it("a routing turn has its own tag, and any other turn has none", () => {
    const turn = { ...base, outcome: "refused", runner: "cc-soleur-go", conversationId: "c" } as const;
    reportChatTurnStop({ ...turn, also: { routing: true, fellBack: true } });
    reportChatTurnStop({ ...turn, also: { fellBack: true } });
    expect(mockReport.mock.calls.map((c) => c[1].tags.routing)).toEqual(["true", undefined]);
    expect("routing" in mockReport.mock.calls[1][1].tags).toBe(false);
    expect(mockReport.mock.calls.map((c) => c[1].extra)).toEqual([{ conversationId: "c", fellBack: true }, { conversationId: "c", fellBack: true }]);
  });

  it("the vendor's text goes to our log at INFO, cut to length, and never to Sentry", () => {
    const vendorText = `API Error: ${"x".repeat(2000)}`;
    reportChatTurnStop({ ...base, outcome: "rejected", vendorText, runner: "agent-runner", conversationId: "c" });
    expect(mockLogInfo).toHaveBeenCalledTimes(1);
    expect(mockLogInfo.mock.calls[0][0].vendorText).toBe(vendorText.slice(0, 500));
    expect(JSON.stringify([mockReport.mock.calls, mockWarn.mock.calls])).not.toContain("API Error");
  });
});

describe("isErrorResultEcho", () => {
  it("matches only the SDK's echo of an error result", () => {
    expect(isErrorResultEcho(f.errorResultEcho("x"))).toBe(true);
    expect(isErrorResultEcho(new Error("boom"))).toBe(false);
    expect(isErrorResultEcho("Claude Code returned an error result: x")).toBe(false);
  });
});
