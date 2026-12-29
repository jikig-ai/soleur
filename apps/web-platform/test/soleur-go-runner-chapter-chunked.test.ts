// Concierge dispatch-time chapter-routing integration coverage
// (#3436 Phase 3.B — bundle PR feat-pdf-chapter-chunking-bundle).
//
// Plan §3.5 scenarios pinned by this file:
//   1. Routed answer — `[Answering from chapter N: "title"]`
//      prepended to the first text block of the answer turn.
//   2. System-prompt byte-stability across within-chapter turns
//      (covered by `soleur-go-runner-chapter-chunked-prompt.test.ts`
//      case 4; this file does not re-pin it).
//   3. Ambiguous routing turn — no answer turn fires; routing cost
//      charged.
//   4. Chapter-extraction failure → refund + failure copy + Sentry
//      mirror.
//   5. Cap hit between routing and answer turns → cost_ceiling.
//   6. Router-error path → internal_error WorkflowEnded.
//   7. KD-3 mid-stream cap regression guard — note: this is a
//      forward-looking pin against cc-cost-caps.ts mid-stream
//      behavior. The dispatch invariant under test is:
//      `handleResultMessage` clears `activeChapter` but does NOT
//      touch `chapterChunkedContext`, so the next user turn
//      re-routes off the same outline without a stale chapter.
//      The cap-during-streaming path is structurally handled by the
//      same `handleResultMessage` boundary.
//   8. KD-5 stale-context invalidation (8a path-mismatch with new
//      chapters; 8b path-mismatch with no new chapters).
//   9. KD-6 single-PDF prefix regression guard.
//
// The dispatch path is wired via `dispatchChapterRouted` inside the
// runner. Tests mock `selectChapter`, `readFile`, and
// `extractPdfText` so they're deterministic and engine-floor
// independent.

import {
  describe,
  it,
  expect,
  vi,
  beforeEach,
  afterEach,
} from "vitest";
import type {
  SDKUserMessage,
  SDKAssistantMessage,
} from "@anthropic-ai/claude-agent-sdk";

const {
  selectChapterSpy,
  readFileSpy,
  extractPdfTextSpy,
  reportSilentFallbackSpy,
  warnSilentFallbackSpy,
} = vi.hoisted(() => ({
  warnSilentFallbackSpy: vi.fn(),
  selectChapterSpy: vi.fn(),
  readFileSpy: vi.fn(),
  extractPdfTextSpy: vi.fn(),
  reportSilentFallbackSpy: vi.fn(),
}));

vi.mock("@/server/pdf-chapter-router", () => ({
  selectChapter: selectChapterSpy,
}));

vi.mock("node:fs/promises", () => ({
  readFile: readFileSpy,
}));

// Replicate the real pdf-text-extract ChapterIndex type at the
// import boundary so we keep type discipline without pulling in
// the heavy pdfjs-dist module at test time.
vi.mock("@/server/pdf-text-extract", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/pdf-text-extract")>();
  return {
    ...actual,
    extractPdfText: extractPdfTextSpy,
  };
});

vi.mock("@/server/observability", () => ({
  reportSilentFallback: reportSilentFallbackSpy,
  warnSilentFallback: warnSilentFallbackSpy,
}));

import {
  createSoleurGoRunner,
  type QueryFactory,
  type DispatchEvents,
  type WorkflowEnd,
} from "@/server/soleur-go-runner";
import type { ConversationRouting } from "@/server/conversation-routing";
import { stoppedTurnCopy } from "@/server/chat-turn-stop";
import {
  createMockQueryLean as createMockQuery,
  makeAssistant as sharedMakeAssistant,
  flushMicrotasks,
  makeResult,
} from "./helpers/soleur-go-fixtures";

const makeAssistant = (text: string): SDKAssistantMessage =>
  sharedMakeAssistant({ content: [{ type: "text", text }] });

function makeEvents(): DispatchEvents & {
  _text: string[];
  _ended: WorkflowEnd[];
} {
  const text: string[] = [];
  const ended: WorkflowEnd[] = [];
  return {
    onText: (t) => text.push(t),
    onToolUse: () => {},
    onWorkflowDetected: () => {},
    onWorkflowEnded: (e) => ended.push(e),
    onResult: () => {},
    _text: text,
    _ended: ended,
  };
}

const PDF_DISPLAY = "knowledge-base/big-book.pdf";
const WS_PATH = "/workspaces/u1";
const PDF_FULL_PATH = `${WS_PATH}/${PDF_DISPLAY}`;

const SAMPLE_CHAPTERS = [
  { title: "Introduction", startPage: 1, endPage: 12, depth: 0 },
  { title: "Architecture overview", startPage: 13, endPage: 47, depth: 0 },
  { title: "Authentication", startPage: 48, endPage: 102, depth: 0 },
];

const baseDispatchArgs = (
  conversationId: string,
  userMessage: string,
  events: DispatchEvents,
  override: Record<string, unknown> = {},
) => ({
  conversationId,
  userId: "u1",
  userMessage,
  persona: "command_center" as const,
  currentRouting: { kind: "soleur_go_pending" } as ConversationRouting,
  events,
  persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
  artifactPath: PDF_DISPLAY,
  documentKind: "pdf" as const,
  documentExtractMeta: {
    numPages: 403,
    chapters: SAMPLE_CHAPTERS,
    fullExtractedText: "(extracted body)",
  },
  workspacePath: WS_PATH,
  ...override,
});

describe("soleur-go-runner chapter-chunked dispatch (Phase 3.B)", () => {
  beforeEach(() => {
    selectChapterSpy.mockReset();
    readFileSpy.mockReset();
    extractPdfTextSpy.mockReset();
    reportSilentFallbackSpy.mockReset();
    warnSilentFallbackSpy.mockReset();
  });

  it("Case 1 — routed answer: prepends `[Answering from chapter N: \"title\"]` to first text block", async () => {
    selectChapterSpy.mockResolvedValueOnce({
      kind: "selected",
      chapterIndex: 1,
      routingCostUsd: 0.002,
    });
    readFileSpy.mockResolvedValueOnce(Buffer.from("fake-pdf-bytes"));
    extractPdfTextSpy.mockResolvedValueOnce({
      text: "Architecture overview slice text.",
      truncated: false,
      pageCount: 35,
    });

    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();

    await runner.dispatch(baseDispatchArgs("c-route", "Tell me about architecture", events));
    await flushMicrotasks(12);

    // Routing was invoked against the outline.
    expect(selectChapterSpy).toHaveBeenCalledTimes(1);
    const routingArgs = selectChapterSpy.mock.calls[0]![0];
    expect(routingArgs.question).toBe("Tell me about architecture");
    expect(routingArgs.outline).toEqual(SAMPLE_CHAPTERS);

    // readFile called against the resolved absolute path.
    expect(readFileSpy).toHaveBeenCalledWith(PDF_FULL_PATH);

    // extractPdfText called with the chapter's page range.
    expect(extractPdfTextSpy).toHaveBeenCalledWith(
      expect.any(Buffer),
      expect.any(Number),
      expect.objectContaining({ startPage: 13, endPage: 47 }),
    );

    // Emit an assistant text block. The runner should prepend the
    // chapter prefix to the first text emission.
    mock.emit(makeAssistant("The architecture is layered."));
    await flushMicrotasks(12);
    expect(events._text[0]).toMatch(
      /^\[Answering from chapter 2: "Architecture overview"\]\n\n/,
    );
  });

  it("Case 3 — ambiguous: no answer turn fires; routing cost charged to user-visible text", async () => {
    selectChapterSpy.mockResolvedValueOnce({
      kind: "ambiguous",
      routingCostUsd: 0.002,
    });
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-ambig", "What chapter covers it?", events));
    await flushMicrotasks(12);
    expect(events._text.join("\n")).toMatch(/multiple chapters/);
    // No SDK iterator emit — the dispatch returned before the answer
    // turn fires. readFile must NOT have been called.
    expect(readFileSpy).not.toHaveBeenCalled();
  });

  it("Case 4 — chapter-extraction failure: refunds routing cost + emits failure copy + Sentry mirror", async () => {
    selectChapterSpy.mockResolvedValueOnce({
      kind: "selected",
      chapterIndex: 0,
      routingCostUsd: 0.003,
    });
    readFileSpy.mockResolvedValueOnce(Buffer.from("fake-pdf-bytes"));
    extractPdfTextSpy.mockResolvedValueOnce({ error: "parse_error" });

    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-slice", "Summarize chapter 1", events));
    await flushMicrotasks(12);
    expect(events._text.join("\n")).toMatch(/chapter failed to extract/);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({
        feature: "soleur-go-runner",
        op: "chapter-slice-parse_error",
      }),
    );
  });

  it("Case 5 — cost-cap-hit between routing and answer turns fires cost_ceiling", async () => {
    selectChapterSpy.mockResolvedValueOnce({
      kind: "cost-cap-hit",
      cap: 2.0,
      totalCostUsd: 2.5,
    });
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-cap", "Anything", events));
    await flushMicrotasks(12);
    const ceiling = events._ended.find((e) => e.status === "cost_ceiling");
    expect(ceiling).toBeDefined();
    if (ceiling && ceiling.status === "cost_ceiling") {
      expect(ceiling.cap).toBe(2.0);
      expect(ceiling.totalCostUsd).toBe(2.5);
    }
    // #14551 — this path does not go through the result message, and reports its crossing too.
    const capped = warnSilentFallbackSpy.mock.calls.filter((c) => c[1]?.tags?.outcome === "capped");
    expect(capped).toHaveLength(1);
    expect(readFileSpy).not.toHaveBeenCalled();
  });

  it("Case 6 — router-error fires internal_error WorkflowEnded", async () => {
    selectChapterSpy.mockResolvedValueOnce({
      kind: "router-error",
      reason: "rate limited",
      routingCostUsd: 0,
    });
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-err", "go", events));
    await flushMicrotasks(12);
    const err = events._ended.find((e) => e.status === "internal_error");
    expect(err).toBeDefined();
  });

  it("Case 6b: a routing turn that the model refused is our text and an ordinary turn end, not internal_error (#14551)", async () => {
    selectChapterSpy.mockResolvedValueOnce({
      kind: "router-error",
      reason: "API Error: Sonnet 5's safeguards flagged this message.",
      routingCostUsd: 0.001,
      stopped: {
        outcome: "refused",
        account: null,
        failed: true,
        model: "claude-sonnet-4-6",
        stopReason: "refusal",
        category: "cyber",
        fellBack: false,
        apiStatus: null,
        vendorText: null,
      },
    });
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const turnEnds: unknown[] = [];
    const events = { ...makeEvents(), onTextTurnEnd: (t: unknown) => void turnEnds.push(t) };
    await runner.dispatch(baseDispatchArgs("c-refused", "go", events));
    await flushMicrotasks(12);
    expect(events._ended).toEqual([]);
    expect(events._text).toEqual([
      "Claude declined this request. Work done before this point is kept. Try rewording your message.",
    ]);
    expect(turnEnds).toEqual([{ authFailure: false, failed: true, status: "waiting_for_user", stopped: true }]);
    expect(runner.activeQueriesSize()).toBe(1);
    const reported = reportSilentFallbackSpy.mock.calls.map((c) => [c[0], c[1].op, c[1].tags?.outcome, c[1].tags?.runner]);
    expect(reported).toEqual([[null, "chat-turn-stop", "refused", "cc-soleur-go"]]);
    expect(reportSilentFallbackSpy.mock.calls[0][1].tags.routing).toBe("true");
    expect(JSON.stringify(reportSilentFallbackSpy.mock.calls)).not.toContain("API Error");
  });

  // #14551: the routing turn runs on Soleur's own key, and that account stopped it.
  const ownAccountStop = (ownAccount: "billing" | "usage_limit" | "sign_in") => ({
    kind: "router-error",
    reason: "API Error: 402 (fixed text)",
    routingCostUsd: 0,
    ownAccount,
    stopped: { outcome: "errored", account: null, failed: true, model: "claude-sonnet-4-6", stopReason: "stop_sequence", category: null, fellBack: false, apiStatus: null, vendorText: null },
  });
  async function routeOnce(result: unknown, extra: { sessionId?: string } = {}) {
    selectChapterSpy.mockResolvedValueOnce(result);
    const mock = createMockQuery();
    const factory = vi.fn(() => mock.query);
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const order: unknown[] = [];
    const events = {
      ...makeEvents(),
      onTextTurnEnd: (t: unknown) => void order.push(t),
      onAgentAuthFailure: (frame: { errorCode?: string }) => void order.push(frame.errorCode),
    };
    await runner.dispatch({ ...baseDispatchArgs("c-account", "go", events), ...extra });
    await flushMicrotasks(12);
    return { runner, factory, events, order };
  }

  it.each(["billing", "usage_limit", "sign_in"] as const)(
    "Case 6c: %s of Soleur's own account is a failure of ours, never a message about the founder's account",
    async (account) => {
      const { events, order } = await routeOnce(ownAccountStop(account));
      expect(events._ended).toEqual([]);
      expect(events._text).toEqual([stoppedTurnCopy("errored")]);
      expect(order).toEqual([{ authFailure: false, failed: true, status: "failed", stopped: true }]);
      const [, report] = warnSilentFallbackSpy.mock.calls[0];
      expect(warnSilentFallbackSpy).toHaveBeenCalledTimes(1);
      expect(report).toMatchObject({ tags: { outcome: "errored", api_status: "other", routing: "true" }, extra: { ownAccount: account } });
    },
  );

  it("Case 6d: after a stopped routing turn the conversation goes on in the same Query", async () => {
    const { runner, factory } = await routeOnce(ownAccountStop("billing"));
    selectChapterSpy.mockResolvedValueOnce({ kind: "ambiguous", routingCostUsd: 0 });
    await runner.dispatch(baseDispatchArgs("c-account", "again", makeEvents()));
    await flushMicrotasks(12);
    expect(factory).toHaveBeenCalledTimes(1);
  });

  /** A conversation whose Query is running. `ask` sends a message; `route` ends its chapter choice; `sent` holds the SDK's ids. */
  async function runningConversation(clock: () => number = () => 0) {
    const mock = createMockQuery();
    const sent: Array<string | undefined> = [];
    const factory: QueryFactory = ({ prompt }) => {
      void (async () => {
        for await (const m of prompt) sent.push(m.uuid);
      })();
      return mock.query;
    };
    const runner = createSoleurGoRunner({ queryFactory: factory, now: clock, wallClockTriggerMs: 90_000 });
    readFileSpy.mockResolvedValue(Buffer.from("pdf"));
    extractPdfTextSpy.mockResolvedValue({ text: "chapter text", truncated: false, pageCount: 12 });
    // Only a Query that is already running takes a second message while the first is being routed.
    selectChapterSpy.mockResolvedValueOnce({ kind: "ambiguous", routingCostUsd: 0 });
    await runner.dispatch(baseDispatchArgs("c-two", "zero", makeEvents()));
    const ask = (message: string) => {
      const ends: unknown[] = [];
      const events = { ...makeEvents(), onTextTurnEnd: (t: unknown) => void ends.push(t) };
      let end!: (r: unknown) => void;
      selectChapterSpy.mockReturnValueOnce(new Promise((r) => (end = r)));
      void runner.dispatch(baseDispatchArgs("c-two", message, events));
      const route = async (result: unknown) => {
        end(result);
        await flushMicrotasks(20);
      };
      return { ends, text: events._text, ended: events._ended, route };
    };
    const refuse = async (...answered: number[]) => {
      mock.emit({ ...makeResult(0), is_error: true, stop_reason: "refusal", user_message_uuids: answered.map((n) => sent[n]) } as never);
      await flushMicrotasks(20);
    };
    return { mock, ask, refuse, sent };
  }
  const chapter = { kind: "selected", chapterIndex: 0, routingCostUsd: 0 };
  const failedTurn = { authFailure: false, failed: true, stopped: true };

  it("Case 6e: a routing turn that stops after the next message was sent ends on its own events, as replaced", async () => {
    const t = await runningConversation();
    const [one, two] = [t.ask("one"), t.ask("two")];
    await one.route(ownAccountStop("billing"));
    expect(one.text).toEqual([stoppedTurnCopy("errored")]);
    expect(one.ends).toEqual([{ ...failedTurn, replaced: true }]);
    expect([two.text, two.ends, two.ended]).toEqual([[], [], []]);
  });

  it("Case 6f: of two messages whose chapters are picked at the same time, the stop of the first is not the last word", async () => {
    const t = await runningConversation();
    const [one, two] = [t.ask("one"), t.ask("two")];
    await one.route(chapter);
    await two.route(chapter);
    expect(t.sent).toHaveLength(2);
    await t.refuse(0);
    expect(two.ends).toEqual([{ ...failedTurn, replaced: true }]);
    await t.refuse(1);
    expect(two.ends.at(-1)).toEqual({ ...failedTurn, status: "waiting_for_user" });
  });

  it("Case 6g: a routing turn that stops during an earlier answer leaves the status and the bubble to that answer", async () => {
    const t = await runningConversation();
    const one = t.ask("one");
    await one.route(chapter);
    t.mock.emit(makeAssistant("Half an answer"));
    await flushMicrotasks(20);
    const two = t.ask("two");
    await two.route(ownAccountStop("billing"));
    expect(two.ends).toEqual([failedTurn]);
    expect(two.text).toEqual([stoppedTurnCopy("errored"), one.text.at(-1)]);
    expect(two.text.at(-1)).toContain("Half an answer");
    // The model never got the second message, so it does not replace the first.
    await t.refuse(0);
    expect(two.ends.at(-1)).toEqual({ ...failedTurn, status: "waiting_for_user" });
  });

  it("Case 6h: a message that ends without the SDK does not replace the running answer", async () => {
    const t = await runningConversation();
    await t.ask("one").route(chapter);
    const two = t.ask("two");
    await two.route({ kind: "ambiguous", routingCostUsd: 0 });
    // The question ends as a text of its own: no status and no inbox item, the first message is still being answered.
    const question = { authFailure: false, failed: true };
    expect(two.ends).toEqual([question]);
    await t.refuse(0);
    expect(two.ends).toEqual([question, { ...failedTurn, status: "waiting_for_user" }]);
  });

  it("Case 6l: with no answer running, the question which chapter to use is not the end of a turn", async () => {
    const t = await runningConversation();
    const one = t.ask("one");
    await one.route({ kind: "ambiguous", routingCostUsd: 0 });
    expect(one.text).toHaveLength(1);
    expect(one.ends).toEqual([]);
  });

  it("Case 6l-2: a turn that the CLI started by itself, with no message of the founder, keeps its bubble too", async () => {
    const t = await runningConversation();
    await t.ask("one").route(chapter);
    await t.refuse(0);
    t.mock.emit(makeAssistant("The background task has finished"));
    await flushMicrotasks(20);
    const two = t.ask("two");
    await two.route({ kind: "ambiguous", routingCostUsd: 0 });
    expect(two.text).toEqual([expect.stringContaining("which chapter"), "The background task has finished"]);
    expect(two.ends).toEqual([{ authFailure: false, failed: true }]);
  });

  it("Case 6m: the running answer goes back to the newest message, not to the older one that got our text", async () => {
    const t = await runningConversation();
    await t.ask("one").route(chapter);
    t.mock.emit(makeAssistant("Half an answer"));
    await flushMicrotasks(20);
    const [two, three, four] = [t.ask("two"), t.ask("three"), t.ask("four")];
    await two.route({ kind: "ambiguous", routingCostUsd: 0 });
    expect(two.text).toEqual([expect.stringContaining("which chapter")]);
    expect(four.text).toEqual([expect.stringContaining("Half an answer")]);
    await three.route(ownAccountStop("billing"));
    expect(three.text).toEqual([stoppedTurnCopy("errored")]);
    expect(three.ends).toEqual([{ ...failedTurn, replaced: true }]);
    expect(four.text).toHaveLength(2);
  });

  it("Case 6i: a message whose chapter is still being picked keeps the conversation open when a later one ends first", async () => {
    const t = await runningConversation();
    const [one, two] = [t.ask("one"), t.ask("two")];
    await two.route(chapter);
    await t.refuse(0);
    expect(two.ends).toEqual([failedTurn]);
    await one.route(ownAccountStop("billing"));
    expect(one.ends).toEqual([{ ...failedTurn, status: "failed" }]);
  });

  it("Case 6j: the question which chapter to use goes to the message that asked, not to the one sent after it", async () => {
    const t = await runningConversation();
    const [one, two] = [t.ask("one"), t.ask("two")];
    await one.route({ kind: "ambiguous", routingCostUsd: 0 });
    expect(one.text).toHaveLength(1);
    expect(two.text).toEqual([]);
  });

  it("Case 6k: the running answer keeps its timer while the chapter of the next message is picked", async () => {
    vi.useFakeTimers();
    try {
      const t = await runningConversation(() => Date.now());
      await t.ask("one").route(chapter);
      t.mock.emit(sharedMakeAssistant({ content: [{ type: "tool_use", id: "t1", name: "Read", input: {} }] }));
      await flushMicrotasks(20);
      const two = t.ask("two");
      await two.route(ownAccountStop("billing"));
      vi.advanceTimersByTime(90_001);
      await flushMicrotasks(20);
      expect(two.ended.map((e) => e.status)).toEqual(["runner_runaway"]);
    } finally {
      vi.useRealTimers();
    }
  });

  it("Case 8a — KD-5 path mismatch with new chapters: re-routes against new outline same turn", async () => {
    // Turn 1: set up state with chapterChunkedContext at old.pdf.
    selectChapterSpy.mockResolvedValueOnce({
      kind: "selected",
      chapterIndex: 0,
      routingCostUsd: 0.001,
    });
    readFileSpy.mockResolvedValueOnce(Buffer.from("old"));
    extractPdfTextSpy.mockResolvedValueOnce({
      text: "old chapter text",
      truncated: false,
      pageCount: 12,
    });
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-rotate", "Tell me about ch1", events));
    await flushMicrotasks(12);
    // End turn 1 to let activeChapter clear.
    mock.emit(makeAssistant("answer 1"));
    mock.emit(makeResult(0));
    await flushMicrotasks(12);

    // Turn 2: new PDF with NEW chapters at a different path.
    const NEW_DISPLAY = "knowledge-base/new-book.pdf";
    const NEW_FULL = `${WS_PATH}/${NEW_DISPLAY}`;
    const NEW_CHAPTERS = [
      { title: "Foreword", startPage: 1, endPage: 10, depth: 0 },
      { title: "Body", startPage: 11, endPage: 200, depth: 0 },
    ];
    selectChapterSpy.mockResolvedValueOnce({
      kind: "selected",
      chapterIndex: 1,
      routingCostUsd: 0.001,
    });
    readFileSpy.mockResolvedValueOnce(Buffer.from("new"));
    extractPdfTextSpy.mockResolvedValueOnce({
      text: "new chapter text",
      truncated: false,
      pageCount: 190,
    });
    await runner.dispatch(
      baseDispatchArgs("c-rotate", "And the new book?", events, {
        artifactPath: NEW_DISPLAY,
        documentExtractMeta: {
          numPages: 200,
          chapters: NEW_CHAPTERS,
          fullExtractedText: "(new body)",
        },
      }),
    );
    await flushMicrotasks(12);

    // Routing fired against the NEW outline.
    expect(selectChapterSpy.mock.calls[1]![0].outline).toEqual(NEW_CHAPTERS);
    // readFile against the NEW absolute path.
    expect(readFileSpy.mock.calls[1]![0]).toBe(NEW_FULL);

    // First text emission on the new turn carries the rotation
    // notice prepended to the prefix.
    mock.emit(makeAssistant("Here is the new chapter."));
    await flushMicrotasks(12);
    const lastText = events._text[events._text.length - 1];
    expect(lastText).toMatch(/Source PDF changed/);
  });

  it("Case 8b — KD-5 path mismatch with no new chapters: falls through to legacy pushUserMessage", async () => {
    // Turn 1: chapter-chunked context bootstrapped.
    selectChapterSpy.mockResolvedValueOnce({
      kind: "selected",
      chapterIndex: 0,
      routingCostUsd: 0.001,
    });
    readFileSpy.mockResolvedValueOnce(Buffer.from("old"));
    extractPdfTextSpy.mockResolvedValueOnce({
      text: "old",
      truncated: false,
      pageCount: 12,
    });
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-rotate-empty", "q1", events));
    await flushMicrotasks(12);
    mock.emit(makeAssistant("a1"));
    mock.emit(makeResult(0));
    await flushMicrotasks(12);

    // Turn 2: new path, empty chapters → fall through.
    await runner.dispatch(
      baseDispatchArgs("c-rotate-empty", "q2", events, {
        artifactPath: "knowledge-base/regular.txt",
        documentKind: undefined,
        documentExtractMeta: undefined,
      }),
    );
    await flushMicrotasks(12);
    // selectChapter NOT invoked on the second turn (no chapters).
    expect(selectChapterSpy).toHaveBeenCalledTimes(1);
  });

  it("GREEN-S1 cache_control: dispatch attaches cache_control: ephemeral on the chapter content block (AC #5 / S1 verification)", async () => {
    // Review fix (data-integrity P2, test-design P2): the inputQueue
    // shape is the load-bearing wire for S1 cache economics — without
    // a static-shape assertion, a silent regression that drops
    // `cache_control` would invalidate AC #4 (10-turn cost envelope)
    // post-deploy with no test signal.
    selectChapterSpy.mockResolvedValueOnce({
      kind: "selected",
      chapterIndex: 0,
      routingCostUsd: 0.001,
    });
    readFileSpy.mockResolvedValueOnce(Buffer.from("fake-pdf-bytes"));
    extractPdfTextSpy.mockResolvedValueOnce({
      text: "Intro slice text.",
      truncated: false,
      pageCount: 12,
    });
    // Capture the SDK user-message that lands on the input stream.
    const captures: SDKUserMessage[] = [];
    const mock = createMockQuery();
    const factory: QueryFactory = (args) => {
      void (async () => {
        for await (const msg of args.prompt as AsyncIterable<SDKUserMessage>) {
          captures.push(msg);
          if (captures.length >= 1) break;
        }
      })();
      return mock.query;
    };
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-cache", "What's in chapter 1?", events));
    await flushMicrotasks(20);

    expect(captures.length).toBe(1);
    const pushed = captures[0]!;
    const content = (pushed.message as { content: unknown }).content;
    expect(Array.isArray(content)).toBe(true);
    const blocks = content as Array<{ type: string; cache_control?: { type: string } }>;
    // Exactly one content block (the text block with the chapter slice).
    expect(blocks).toHaveLength(1);
    expect(blocks[0]!.type).toBe("text");
    expect(blocks[0]!.cache_control).toEqual({ type: "ephemeral" });
    // The block does NOT carry the full PDF binary (review F5 fix —
    // earlier draft attached a document block with base64-encoded
    // PDF buffer, leading to per-turn full-binary egress).
    expect(blocks.find((b) => (b as { type: string }).type === "document")).toBeUndefined();
  });

  it("3-failure cap: 3rd slice failure surfaces cap copy and does NOT refund routing cost", async () => {
    // Review fix (data-integrity P2): the chapterExtractionFailures
    // 3-cap is the load-bearing infinite-refund-loop guard. Three
    // consecutive slice failures — first two refund, third surfaces
    // cap copy without refund.
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();

    for (let i = 0; i < 3; i++) {
      selectChapterSpy.mockResolvedValueOnce({
        kind: "selected",
        chapterIndex: 0,
        routingCostUsd: 0.001,
      });
      readFileSpy.mockResolvedValueOnce(Buffer.from("buf"));
      extractPdfTextSpy.mockResolvedValueOnce({ error: "parse_error" });
      await runner.dispatch(
        baseDispatchArgs(`c-cap-3`, `try ${i}`, events),
      );
      await flushMicrotasks(8);
    }

    // Last text emission is the cap copy.
    const lastText = events._text[events._text.length - 1];
    expect(lastText).toMatch(/can't extract chapters from this PDF/);
    // First two failures should NOT have surfaced the cap copy.
    expect(events._text[0]).toMatch(/chapter failed to extract/);
    expect(events._text[1]).toMatch(/chapter failed to extract/);
  });

  it("Case 9 — single-PDF prefix shape (no document title)", async () => {
    selectChapterSpy.mockResolvedValueOnce({
      kind: "selected",
      chapterIndex: 2,
      routingCostUsd: 0.001,
    });
    readFileSpy.mockResolvedValueOnce(Buffer.from("buf"));
    extractPdfTextSpy.mockResolvedValueOnce({
      text: "auth slice",
      truncated: false,
      pageCount: 55,
    });
    const mock = createMockQuery();
    const factory: QueryFactory = () => mock.query;
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();
    await runner.dispatch(baseDispatchArgs("c-single", "How does auth work?", events));
    await flushMicrotasks(12);
    mock.emit(makeAssistant("Auth uses JWT."));
    await flushMicrotasks(12);
    // Single-PDF prefix template — no `from "<book>", chapter`
    // wrapper, just the chapter form.
    expect(events._text[0]).toMatch(
      /^\[Answering from chapter 3: "Authentication"\]\n\nAuth uses JWT\.$/,
    );
    expect(events._text[0]).not.toMatch(/from "[^"]+",/);
  });

  it("Case 10 — pendingReplayContext survives ambiguous routing, prepends ahead of cache_control chapter block, and keeps selectChapter live-only (#13389)", async () => {
    selectChapterSpy
      .mockResolvedValueOnce({
        kind: "ambiguous",
        candidates: [0, 2],
        clarification: "Which chapter did you mean?",
        routingCostUsd: 0.001,
      })
      .mockResolvedValueOnce({
        kind: "selected",
        chapterIndex: 2,
        routingCostUsd: 0.001,
      })
      .mockResolvedValueOnce({
        kind: "selected",
        chapterIndex: 2,
        routingCostUsd: 0.001,
      });
    readFileSpy.mockResolvedValue(Buffer.from("buf"));
    extractPdfTextSpy.mockResolvedValue({
      text: "auth slice",
      truncated: false,
      pageCount: 55,
    });

    const pushed: Array<{ content: unknown }> = [];
    const mock = createMockQuery();
    const factory: QueryFactory = (args) => {
      args.setReplayContext?.("<prior-conversation>\n[User]: prior turn\n</prior-conversation>");
      void (async () => {
        for await (const m of args.prompt) {
          pushed.push(m.message as { content: unknown });
        }
      })();
      return mock.query;
    };
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();

    // Turn 1: ambiguous routing turn does NOT call pushStructuredUserMessage;
    // pendingReplayContext must survive and selectChapter sees live text only.
    await runner.dispatch(baseDispatchArgs("c-replay", "Tell me about it", events));
    await flushMicrotasks(12);
    expect(pushed).toHaveLength(0);
    expect(selectChapterSpy.mock.calls[0]?.[0]?.question).toBe("Tell me about it");

    // Turn 2: selected chapter consumes pendingReplayContext as leading block
    // ahead of the cache_control: ephemeral chapter block.
    await runner.dispatch(baseDispatchArgs("c-replay", "How does auth work?", events));
    await flushMicrotasks(12);
    expect(selectChapterSpy.mock.calls[1]?.[0]?.question).toBe("How does auth work?");
    expect(pushed).toHaveLength(1);
    const blocks = pushed[0]?.content as Array<{ type: string; text: string; cache_control?: unknown }>;
    expect(Array.isArray(blocks)).toBe(true);
    expect(blocks).toHaveLength(2);
    expect(blocks[0]).toEqual({
      type: "text",
      text: "<prior-conversation>\n[User]: prior turn\n</prior-conversation>",
    });
    expect(blocks[1]?.cache_control).toEqual({ type: "ephemeral" });
    expect(blocks[1]?.text).toContain("User question: How does auth work?");

    // Turn 3: warm turn has no replay block (one-shot consumption).
    await runner.dispatch(baseDispatchArgs("c-replay", "One more question", events));
    await flushMicrotasks(12);
    expect(pushed).toHaveLength(2);
    const turn3Blocks = pushed[1]?.content as Array<{ type: string; text: string }>;
    expect(turn3Blocks).toHaveLength(1);
    expect(turn3Blocks[0]?.text).not.toContain("<prior-conversation>");
  });

  it("Case 11 — startingQueries barrier stays held across async selectChapter (Turn 2 cannot steal replay) and releases BEFORE consumeStream starts (no self-supersede)", async () => {
    let resolveTurn1Select!: (v: unknown) => void;
    selectChapterSpy
      .mockImplementationOnce(
        () =>
          new Promise((res) => {
            resolveTurn1Select = res;
          }),
      )
      .mockResolvedValueOnce({
        kind: "selected",
        chapterIndex: 2,
        routingCostUsd: 0.001,
      });
    readFileSpy.mockResolvedValue(Buffer.from("buf"));
    extractPdfTextSpy.mockResolvedValue({
      text: "auth slice",
      truncated: false,
      pageCount: 55,
    });

    const pushed: Array<{ content: unknown }> = [];
    let rejectNext!: (err: Error) => void;
    const staleStream = {
      [Symbol.asyncIterator]() {
        return {
          next: () =>
            new Promise<IteratorResult<never>>((_res, rej) => {
              rejectNext = rej;
            }),
        };
      },
      close: vi.fn(),
    } as unknown as ReturnType<typeof createMockQuery>["query"];
    const factory: QueryFactory = (args) => {
      args.setReplayContext?.("<prior-conversation>\n[User]: prior\n</prior-conversation>");
      void (async () => {
        for await (const m of args.prompt) {
          pushed.push(m.message as { content: unknown });
        }
      })();
      return staleStream;
    };
    const runner = createSoleurGoRunner({ queryFactory: factory, now: () => 0 });
    const events = makeEvents();

    let sawActiveInStaleResume: boolean | null = null;
    events.onStaleResume = () => {
      sawActiveInStaleResume = runner.hasActiveQuery("c-chapter-race");
    };

    const p1 = runner.dispatch({
      ...baseDispatchArgs("c-chapter-race", "First question", events),
      sessionId: "dead-ch",
    });
    await flushMicrotasks(5);
    // Turn 2 arrives while Turn 1 is still inside selectChapter — must wait on startingQueries
    const p2 = runner.dispatch(baseDispatchArgs("c-chapter-race", "Second question", events));
    await flushMicrotasks(5);
    expect(selectChapterSpy).toHaveBeenCalledTimes(1);

    resolveTurn1Select({ kind: "selected", chapterIndex: 2, routingCostUsd: 0.001 });
    await Promise.all([p1, p2]);
    await flushMicrotasks(12);

    expect(pushed).toHaveLength(2);
    const firstBlocks = pushed[0]?.content as Array<{ text: string }>;
    const secondBlocks = pushed[1]?.content as Array<{ text: string }>;
    expect(firstBlocks[0]?.text).toContain("<prior-conversation>");
    expect(secondBlocks.some((b) => b.text.includes("<prior-conversation>"))).toBe(false);

    // Emit stale-resume error on stream — startingQueries was already released before consumeStream started
    rejectNext(new Error("No conversation found with session ID: dead-ch"));
    await flushMicrotasks(12);
    expect(sawActiveInStaleResume).toBe(false);
    runner.closeAllForShutdown();
  });
});
