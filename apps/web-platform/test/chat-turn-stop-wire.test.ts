// #14551 wire test for the cc-soleur-go runner: refused, cut, rejected, capped and fallback turns, with the measured frames.
// The legacy runner's cases are in agent-auth-friendly-error-wire-legacy.test.ts, which has its harness.
import { beforeEach, describe, expect, it, vi } from "vitest";

import { createMockQueryScripted, flushMicrotasks, makeRecordingEvents } from "./helpers/soleur-go-fixtures";

const { mockReport, mockWarn } = vi.hoisted(() => ({ mockReport: vi.fn(), mockWarn: vi.fn() }));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReport,
  warnSilentFallback: mockWarn,
  mirrorWithDebounce: vi.fn(),
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));

import { AGENT_DEFAULT_MODEL } from "@/server/agent-model-defaults";
import { CHAT_TURN_STOP_OP, stoppedTurnCopy } from "@/server/chat-turn-stop";
import { createSoleurGoRunner, type QueryFactory } from "@/server/soleur-go-runner";
import * as f from "./helpers/chat-turn-frames";

const stopEvents = () =>
  [...mockReport.mock.calls, ...mockWarn.mock.calls].filter((c) => c[1]?.op === CHAT_TURN_STOP_OP).map((c) => c[1].tags);

async function start(cap = 1000) {
  const mock = createMockQueryScripted();
  /** The id of each message that the SDK was sent, in order. */
  const ids: Array<string | undefined> = [];
  const factory = vi.fn(({ prompt }: Parameters<QueryFactory>[0]) => {
    void (async () => {
      for await (const m of prompt) ids.push(m.uuid);
    })();
    return mock.query;
  });
  const runner = createSoleurGoRunner({
    queryFactory: factory,
    now: () => Date.now(),
    wallClockTriggerMs: 30_000,
    defaultCostCaps: { perWorkflow: {}, default: cap },
  });
  const order: string[] = [];
  const texts: string[] = [];
  const turnEnds: unknown[] = [];
  const models: unknown[] = [];
  const ended: unknown[] = [];
  const events = makeRecordingEvents();
  events.onWorkflowEnded = (e) => void ended.push(e);
  events.onText = (t: string) => void (texts.push(t), order.push("onText"));
  events.onResult = (r) => void (models.push(r.model), order.push("onResult"));
  events.onTextTurnEnd = (t) => void (turnEnds.push(t), order.push("onTextTurnEnd"));
  const dispatch = () =>
    runner.dispatch({
      persona: "command_center",
      conversationId: "conv-stop",
      userId: "user-A",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      events,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });
  await dispatch();
  const play = async (...messages: Array<ReturnType<typeof f.init>>) => {
    for (const m of messages) mock.emit(m);
    await flushMicrotasks(40);
  };
  /** Plays the frames; their result names these messages, counted from 0, as the ones it answers. */
  const playFor = async (sent: number[], ...messages: Parameters<typeof play>) => {
    await flushMicrotasks(10);
    const answered = sent.map((n) => ids[n]);
    expect(answered).not.toContain(undefined);
    await play(...messages.map((m) => (m.type === "result" ? ({ ...m, user_message_uuids: answered } as never) : m)));
  };
  return { ids, play, playFor, dispatch, factory, order, texts, turnEnds, models, ended, emitError: mock.emitError };
}

describe("cc runner — a turn that did not end normally (#14551)", () => {
  beforeEach(() => vi.clearAllMocks());

  it("refused: our copy instead of the vendor's, before the turn ends, one event, no 'finished'", async () => {
    const t = await start();
    await t.play(f.init(), f.fallbackNotice(), f.refusalNotice(), f.refusedResult());
    expect(t.texts).toEqual([stoppedTurnCopy("refused")]);
    expect(t.order).toEqual(["onText", "onResult", "onTextTurnEnd"]);
    expect(t.turnEnds).toEqual([{ authFailure: false, failed: true, status: "waiting_for_user", stopped: true }]);
    expect(stopEvents()).toEqual([
      { outcome: "refused", stop_reason: "refusal", category: "cyber", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go" },
    ]);
    const emitted = JSON.stringify([mockReport.mock.calls, mockWarn.mock.calls]);
    expect(emitted).not.toContain(f.VENDOR_EXPLANATION);
    expect(emitted).not.toContain("API Error");
  });

  it("cut after a partial answer: onText REPLACES the bubble, so the copy carries the partial answer with it", async () => {
    const t = await start();
    await t.play(f.init(), f.answer("part one."), f.answer("part two."), f.cutNotice(), f.cutResult());
    expect(t.texts).toEqual(["part one.", "part two.", `part two.\n\n${stoppedTurnCopy("cut")}`]);
    expect(t.turnEnds).toEqual([{ authFailure: false, failed: true, status: "waiting_for_user", stopped: true }]);
    expect(stopEvents()).toEqual([{ outcome: "cut", stop_reason: "max_tokens", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go" }]);
  });

  it("cut four times: the bubble keeps every part, and the CLI's instruction is not in it", async () => {
    const t = await start();
    const parts = ["1 ", "2 ", "3 ", "4"].flatMap((p) => [f.answer(p), f.resumeInstruction()]).slice(0, -1);
    await t.play(f.init(), ...parts, f.cutNotice(), f.cutResult());
    expect(t.texts).toEqual(["1 ", "1 2 ", "1 2 3 ", "1 2 3 4", `1 2 3 4\n\n${stoppedTurnCopy("cut")}`]);
  });

  it("cut once, then completed: the last text is the whole answer", async () => {
    const t = await start();
    await t.play(f.init(), f.answer("first half,"), f.resumeInstruction(), f.answer(" second half."), f.result());
    expect(t.texts.at(-1)).toBe("first half, second half.");
    expect(t.turnEnds).toEqual([{ authFailure: false }]);
    expect(stopEvents()).toEqual([]);
  });

  it("refused by both models after partial answers: the last one, then our copy", async () => {
    const t = await start();
    await t.play(f.init(), ...f.refusedTwice("Partial B."), f.refusalNotice(), f.refusedResult());
    expect(t.texts.at(-1)).toBe(`Partial B.\n\n${stoppedTurnCopy("refused")}`);
    expect(stopEvents()).toHaveLength(1);
  });

  it("the partial answer of one turn does not reach the next one", async () => {
    const t = await start();
    await t.play(f.init(), f.answer("first answer"), f.result());
    await t.dispatch();
    await t.play(f.init(), f.refusalNotice(), f.refusedResult());
    expect(t.texts).toEqual(["first answer", stoppedTurnCopy("refused")]);
  });

  it("the Query stays warm after a refused turn, so the conversation goes on", async () => {
    const t = await start();
    await t.play(f.init(), f.refusalNotice(), f.refusedResult());
    await t.dispatch();
    await t.play(f.init(), f.answer("fine"), f.result());
    expect(t.factory).toHaveBeenCalledTimes(1);
    expect(t.texts.at(-1)).toBe("fine");
    expect(t.turnEnds.at(-1)).toEqual({ authFailure: false });
    expect(stopEvents()).toHaveLength(1);
  });

  it("a turn that the fallback model completed is finished as usual, and reported", async () => {
    const t = await start();
    await t.play(f.init(), f.fallbackNotice(), f.answer("ok", f.CLI_FALLBACK_MODEL), f.result());
    expect(t.texts).toEqual(["ok"]);
    expect(t.turnEnds).toEqual([{ authFailure: false }]);
    expect(stopEvents()).toEqual([
      { outcome: "fallback", stop_reason: "refusal", category: "cyber", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go" },
    ]);
  });

  it.each([
    ["rejected", 400, {}],
    ["errored", 403, { api_status: "403" }],
    ["errored", 529, { api_status: "5xx" }],
  ] as const)("%s (%i): our copy under the partial answer, one event, the conversation failed", async (outcome, status, more) => {
    const t = await start();
    await t.play(f.init(), f.answer("part"), ...f.apiError(status));
    expect(t.texts.at(-1)).toBe(`part\n\n${stoppedTurnCopy(outcome)}`);
    expect(JSON.stringify(t.texts)).not.toContain("API Error");
    expect(t.turnEnds).toEqual([{ authFailure: false, failed: true, status: "failed", stopped: true }]);
    expect(stopEvents()).toEqual([{ outcome, stop_reason: "unknown", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go", ...more }]);
  });

  it.each([
    ["billing", f.outOfCredit(), f.CREDIT_TEXT],
    ["usage limit", f.usageLimit(), f.USAGE_LIMIT_TEXT],
  ] as const)("%s: the message is kept, under the partial answer, with no event", async (_name, frames, text) => {
    const t = await start();
    await t.play(f.init(), f.answer("part"), ...frames);
    expect(t.texts.at(-1)).toBe(`part\n\n${text}`);
    expect(t.turnEnds).toEqual([{ authFailure: false, failed: true, status: "failed", stopped: true }]);
    expect(stopEvents()).toEqual([]);
    expect(JSON.stringify([mockReport.mock.calls, mockWarn.mock.calls])).not.toContain(text);
  });

  it("a sign-in failure keeps its text, under the partial answer, and the dispatcher learns that it is one", async () => {
    const t = await start();
    await t.play(f.init(), f.answer("part"), ...f.signInFailure());
    expect(t.texts.at(-1)).toMatch(/^part\n\n\S/);
    expect(t.texts.at(-1)).not.toContain(f.SIGN_IN_TEXT);
    expect(t.turnEnds).toEqual([{ authFailure: true, failed: true }]);
    expect(stopEvents()).toEqual([]);
  });

  it("a text that a retry withdrew leaves the bubble at once, and does not come back under our copy", async () => {
    const t = await start();
    await t.play(f.init(), f.namedAnswer("Partial A.", "1"), f.retryInstruction("msg-1"));
    expect(t.texts).toEqual(["Partial A.", ""]);
    await t.play(f.refusalNotice(), f.refusedResult());
    expect(t.texts.at(-1)).toBe(stoppedTurnCopy("refused"));
  });

  it("every message is sent with an id of its own", async () => {
    const t = await start();
    await t.dispatch();
    await flushMicrotasks(10);
    expect(new Set(t.ids).size).toBe(2);
    expect(t.ids.every((id) => /^[0-9a-f]{8}-/.test(id ?? ""))).toBe(true);
  });

  // Which messages one result answers was measured on CLI 2.1.354: it answers a message that waits during a text answer on its
  // own, takes one that comes during a tool round into the running turn, and answers two that wait together.
  const stopped = { authFailure: false, failed: true, stopped: true };
  it("a turn that ends while a newer message waits says so and names no status; the last one does", async () => {
    const t = await start();
    await t.play(f.init(), f.answer("part"));
    await t.dispatch();
    await t.dispatch();
    await t.playFor([0], ...f.apiError(529));
    await t.playFor([1], f.init(), ...f.apiError(529));
    await t.playFor([2], f.init(), f.refusalNotice(), f.refusedResult());
    expect(t.turnEnds).toEqual([{ ...stopped, replaced: true }, { ...stopped, replaced: true }, { ...stopped, status: "waiting_for_user" }]);
  });

  it.each([
    ["the message was taken into the running turn", [0, 1]],
    ["the CLI passed over the first one", [1]],
  ])("one result ends both messages when %s", async (_name, answered) => {
    const t = await start();
    await t.play(f.init(), f.answer("part"));
    await t.dispatch();
    await t.playFor(answered, ...f.apiError(529));
    expect(t.turnEnds).toEqual([{ ...stopped, status: "failed" }]);
  });

  it("two messages that waited together end with one result, and the one after them is still to come", async () => {
    const t = await start();
    for (let i = 0; i < 2; i++) await t.dispatch();
    await t.playFor([0, 1], f.init(), ...f.apiError(529));
    await t.playFor([2], f.init(), ...f.apiError(529));
    expect(t.turnEnds).toEqual([{ ...stopped, replaced: true }, { ...stopped, status: "failed" }]);
  });

  it("a result that names no message is the end of all of them: the CLI failed at startup", async () => {
    const t = await start();
    await t.dispatch();
    await t.play(f.init(), ...f.apiError(529));
    expect(t.turnEnds).toEqual([{ ...stopped, status: "failed" }]);
  });

  it("the SDK repeating the error result ends the workflow without the vendor's text, for the founder and in Sentry", async () => {
    const t = await start();
    await t.play(f.init(), ...f.usageLimit());
    t.emitError(f.errorResultEcho(f.USAGE_LIMIT_TEXT));
    await flushMicrotasks(40);
    expect(t.ended).toEqual([{ status: "internal_error", error: "the SDK repeated the error result of an earlier turn" }]);
    const streamReports = mockReport.mock.calls.filter((c) => c[1]?.op === "consumeStream");
    expect(streamReports.map((c) => [c[0], c[1].message])).toEqual([[null, "the SDK repeated the error result of an earlier turn"]]);
    expect(JSON.stringify([mockReport.mock.calls, mockWarn.mock.calls])).not.toContain("API usage limits");
  });

  it("any other stream error keeps its own text", async () => {
    const t = await start();
    const err = new Error("socket hang up");
    t.emitError(err);
    await flushMicrotasks(40);
    expect(t.ended).toEqual([{ status: "internal_error", error: "socket hang up" }]);
    expect(mockReport.mock.calls.filter((c) => c[1]?.op === "consumeStream").map((c) => c[0])).toEqual([err]);
  });

  it("messages between two turns do not make the next turn look replaced", async () => {
    const t = await start();
    await t.play(f.init(), f.answer("fine"), f.result(), { type: "system", subtype: "session_state_changed", session_id: "sess-1" } as never);
    await t.dispatch();
    await t.play(f.init(), f.refusalNotice(), f.refusedResult());
    expect(t.turnEnds.at(-1)).toEqual({ authFailure: false, failed: true, status: "waiting_for_user", stopped: true });
  });

  it("a stop after a fallback carries it on the one event, beside the crossing of the cap", async () => {
    const extras = () =>
      [...mockReport.mock.calls, ...mockWarn.mock.calls].filter((c) => c[1]?.op === CHAT_TURN_STOP_OP).map((c) => [c[1].tags.outcome, c[1].extra]);
    const refused = await start();
    await refused.play(f.init(), f.fallbackNotice(), f.refusalNotice(), f.refusedResult());
    expect(extras()).toEqual([["refused", { conversationId: "conv-stop", fellBack: true }]]);

    vi.clearAllMocks();
    const both = await start(0.01);
    await both.play(f.init(), f.fallbackNotice(), f.refusalNotice(), f.refusedResult());
    expect(extras()).toEqual([["refused", { conversationId: "conv-stop", capped: true, fellBack: true }]]);

    vi.clearAllMocks();
    const capped = await start(0.01);
    await capped.play(f.init(), f.fallbackNotice(), f.answer("ok", f.CLI_FALLBACK_MODEL), f.result());
    expect(extras()).toEqual([["capped", { conversationId: "conv-stop", fellBack: true }]]);
  });

  it("an ordinary turn reports nothing and hands the cost marker its model", async () => {
    const t = await start();
    await t.play(f.init(), f.answer("fine"), f.result());
    expect(stopEvents()).toEqual([]);
    expect(t.models).toEqual([AGENT_DEFAULT_MODEL]);
  });

  it("a cut turn that also crosses the cap is one event, and the answer that crossed it alone is 'capped'", async () => {
    const cut = await start(0.01);
    await cut.play(f.init(), f.cutNotice(), f.cutResult());
    expect(stopEvents().map((e) => e.outcome)).toEqual(["cut"]);

    vi.clearAllMocks();
    const capped = await start(0.01);
    await capped.play(f.init(), f.answer("fine"), f.result());
    // The answer is complete, and the conversation waits for the founder's word on the cap.
    expect(capped.turnEnds).toEqual([{ authFailure: false, status: "waiting_for_user" }]);
    expect(stopEvents()).toEqual([
      { outcome: "capped", stop_reason: "end_turn", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go" },
    ]);
  });
});
