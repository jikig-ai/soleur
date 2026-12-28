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
import { createSoleurGoRunner } from "@/server/soleur-go-runner";
import * as f from "./helpers/chat-turn-frames";

const stopEvents = () =>
  [...mockReport.mock.calls, ...mockWarn.mock.calls].filter((c) => c[1]?.op === CHAT_TURN_STOP_OP).map((c) => c[1].tags);

async function start(cap = 1000) {
  const mock = createMockQueryScripted();
  const factory = vi.fn(() => mock.query);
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
  const events = makeRecordingEvents();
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
  return { play, dispatch, factory, order, texts, turnEnds, models };
}

describe("cc runner — a turn that did not end normally (#14551)", () => {
  beforeEach(() => vi.clearAllMocks());

  it("refused: our copy instead of the vendor's, before the turn ends, one event, no 'finished'", async () => {
    const t = await start();
    await t.play(f.init(), f.fallbackNotice(), f.refusalNotice(), f.refusedResult());
    expect(t.texts).toEqual([stoppedTurnCopy("refused")]);
    expect(t.order).toEqual(["onText", "onResult", "onTextTurnEnd"]);
    expect(t.turnEnds).toEqual([{ authFailure: false, failed: true }]);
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
    expect(t.turnEnds).toEqual([{ authFailure: false, failed: true }]);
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

  it("rejected: the text is as before, one event, no 'finished'", async () => {
    const t = await start();
    await t.play(f.init(), f.badRequestNotice(), f.badRequestResult());
    expect(t.texts).toEqual([f.VENDOR_400_TEXT]);
    expect(t.turnEnds).toEqual([{ authFailure: false, failed: true }]);
    expect(stopEvents()).toEqual([
      { outcome: "rejected", stop_reason: "unknown", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go" },
    ]);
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
    expect(capped.turnEnds).toEqual([{ authFailure: false }]);
    expect(stopEvents()).toEqual([
      { outcome: "capped", stop_reason: "end_turn", model: AGENT_DEFAULT_MODEL, runner: "cc-soleur-go" },
    ]);
  });
});
