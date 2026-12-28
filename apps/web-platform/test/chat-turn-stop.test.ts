// #14551 — how a hosted chat turn ended, read from the measured SDK frames (test/helpers/chat-turn-frames.ts).
import { beforeEach, describe, expect, it, vi } from "vitest";

const { mockReport, mockWarn } = vi.hoisted(() => ({ mockReport: vi.fn(), mockWarn: vi.fn() }));
vi.mock("@/server/observability", () => ({ reportSilentFallback: mockReport, warnSilentFallback: mockWarn }));

import { AGENT_DEFAULT_MODEL } from "@/server/agent-model-defaults";
import {
  CHAT_TURN_STOP_FEATURE,
  CHAT_TURN_STOP_OP,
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
    expect(r.end).toEqual({ outcome: null, failed: false, model: AGENT_DEFAULT_MODEL, stopReason: "end_turn", category: null, fellBack: false });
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

  it("an API 400 is rejected, its text is not hidden, and the model comes from the init message", () => {
    const r = end(f.init(), f.badRequestNotice(), f.badRequestResult());
    expect(r.hidden).toEqual([false, false]);
    expect(r.end).toMatchObject({ outcome: "rejected", failed: true, stopReason: "unknown", model: AGENT_DEFAULT_MODEL });
  });

  it("an empty credit balance is also a 400, but not a rejected request", () => {
    expect(end(f.init(), f.creditNotice(), f.badRequestResult()).end).toMatchObject({ outcome: null, failed: true });
  });

  it("a turn the fallback model completed is a fallback, under the model that refused", () => {
    const r = end(f.init(), f.fallbackNotice(), f.answer("ok", f.CLI_FALLBACK_MODEL), f.result());
    expect(r.end).toEqual({ outcome: "fallback", failed: false, model: AGENT_DEFAULT_MODEL, stopReason: "refusal", category: "cyber", fellBack: true });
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

  it("drops a refused text that was tried again, by whichever field names it", () => {
    expect(play(...f.refusedTwice("Answer B.")).t.allText()).toBe("Answer B.");
    const [first, retry, second, notice, last] = f.refusedTwice("Answer B.");
    expect(play(first, retry).t.allText()).toBe("");
    expect(play(second, notice).t.allText()).toBe("");
    expect(play(second, last).t.allText()).toBe("Answer B.");
    expect(play(f.namedAnswer("Before.", "0"), first, retry, second, notice, last).t.allText()).toBe("Before.Answer B.");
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

describe("stoppedTurnCopy", () => {
  it("is the approved draft, word for word, and exists only for refused and cut", () => {
    expect(stoppedTurnCopy("refused")).toBe(
      "Claude declined this request. Work done before this point is kept. Try rewording your message.",
    );
    expect(stoppedTurnCopy("cut")).toBe(
      "This answer was too long and was cut off. Work done before this point is kept. Ask for a smaller part of it.",
    );
    for (const o of ["rejected", "capped", "fallback", null] as const) expect(stoppedTurnCopy(o)).toBeNull();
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

  it("failures are errors; capped and fallback are warnings", () => {
    for (const outcome of ["refused", "cut", "rejected", "capped", "fallback"] as const) {
      reportChatTurnStop({ ...base, outcome, runner: "agent-runner", conversationId: "c" });
    }
    expect(mockReport.mock.calls.map((c) => c[1].tags.outcome)).toEqual(["refused", "cut", "rejected"]);
    expect(mockWarn.mock.calls.map((c) => c[1].tags.outcome)).toEqual(["capped", "fallback"]);
  });
});

describe("isErrorResultEcho", () => {
  it("matches only the SDK's echo of an error result", () => {
    expect(isErrorResultEcho(f.errorResultEcho("x"))).toBe(true);
    expect(isErrorResultEcho(new Error("boom"))).toBe(false);
    expect(isErrorResultEcho("Claude Code returned an error result: x")).toBe(false);
  });
});
