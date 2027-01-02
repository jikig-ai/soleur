// A founder who writes again while an answer is running (#14551). The real dispatcher saves, the real runner decides whose events
// an answer ends on, and the real client reducer shows it. Only the SDK, the chapter choice and the database are replaced.
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { mockMessagesInsert, mockFetchUserWorkspacePath, selectChapterSpy, extractPdfTextSpy } = vi.hoisted(() => ({
  extractPdfTextSpy: vi.fn(),
  mockMessagesInsert: vi.fn(),
  mockFetchUserWorkspacePath: vi.fn(),
  selectChapterSpy: vi.fn(),
}));

vi.mock("@/server/pdf-text-extract", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/pdf-text-extract")>()),
  extractPdfText: extractPdfTextSpy,
}));
vi.mock("@/server/conversation-writer", async () => {
  const { conversationWriterFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return conversationWriterFactory({ mockUpdateConversationFor: vi.fn().mockResolvedValue({ ok: true }) });
});
vi.mock("@/server/observability", async () => {
  const { observabilityFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return observabilityFactory({ mockReportSilentFallback: vi.fn(), mockMirrorP0Deduped: vi.fn(), withTtlDedupWrapper: true });
});
vi.mock("@/server/cost-writer", async () => (await import("@/test/helpers/cc-dispatcher-harness")).costWriterFactory());
vi.mock("@/server/kb-document-resolver", async () => {
  const { kbDocumentResolverFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return kbDocumentResolverFactory({ mockFetchUserWorkspacePath });
});
vi.mock("@/lib/supabase/tenant", async () => {
  const { supabaseTenantFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return supabaseTenantFactory({ mockMessagesInsert, mockConversationWorkspaceId: "ws-A" });
});
vi.mock("@/lib/supabase/service", async () => {
  const { supabaseServiceFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return supabaseServiceFactory({ mockMessagesInsert, mockConversationWorkspaceId: "ws-A" });
});
vi.mock("@/server/cc-reprovision", () => ({ reprovisionWorkspaceOnDispatch: vi.fn().mockResolvedValue("ok") }));
vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));

import { chatReducer, type ChatState } from "@/lib/ws-client";
import { dispatchSoleurGo, __resetDispatcherForTests, __setCcRunnerForTests } from "@/server/cc-dispatcher";
import { createSoleurGoRunner, type QueryFactory } from "@/server/soleur-go-runner";
import { createMockQueryScripted, flushMicrotasks, makeAssistant, makeResult } from "./helpers/soleur-go-fixtures";

const SHOWN = new Set(["stream_start", "stream", "stream_end", "tool_use", "tool_progress"]);
const ANSWER = "The whole answer to the first message";

/** `documentOn`: the messages that carry the document. Production resolves it only when the Query starts, so for the first one. */
async function conversation(withChapters: boolean, documentOn: "every message" | "the first message" = "every message") {
  const mock = createMockQueryScripted();
  const ids: Array<string | undefined> = [];
  const given: string[] = [];
  const queryFactory: QueryFactory = ({ prompt }) => {
    void (async () => {
      for await (const m of prompt) {
        ids.push(m.uuid);
        given.push(JSON.stringify(m.message.content));
      }
    })();
    return mock.query;
  };
  __setCcRunnerForTests(createSoleurGoRunner({ pickChapter: selectChapterSpy, queryFactory, now: () => 0 }));
  let chat: ChatState = {
    messages: [],
    activeStreams: new Map(),
    workflow: { state: "idle" },
    spawnIndex: new Set(),
    streamState: "idle",
    connection: { phase: "live" },
    liveNarration: null,
  };
  const chapters = withChapters
    ? {
        artifactPath: "knowledge-base/book.pdf",
        documentKind: "pdf" as const,
        documentExtractMeta: {
          numPages: 403,
          chapters: [
            { title: "Introduction", startPage: 1, endPage: 12, depth: 0 },
            { title: "Payment terms", startPage: 13, endPage: 40, depth: 0 },
          ],
          openingPages: { last: 5, partial: false },
          sha256: createHash("sha256").update("pdf").digest("hex"),
        },
      }
    : {};
  const send = async (userMessage: string) => {
    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-second",
      conversationId: "conv-second",
      userMessage,
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient: (_user, msg) => {
        if (SHOWN.has(msg.type)) chat = chatReducer(chat, { type: "stream_event", msg } as never);
        return true;
      },
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
      ...(documentOn === "every message" || ids.length === 0 ? chapters : {}),
    });
    await flushMicrotasks(60);
  };
  const say = async (text: string) => {
    mock.emit(makeAssistant({ content: [{ type: "text", text }] }));
    await flushMicrotasks(60);
  };
  const end = async (...answered: number[]) => {
    mock.emit({ ...makeResult(0), user_message_uuids: answered.map((n) => ids[n]) } as never);
    await flushMicrotasks(60);
  };
  const saved = () =>
    mockMessagesInsert.mock.calls.map(([row]) => row).filter((r) => r.role === "assistant").map((r) => r.content);
  const shown = () => chat.messages.filter((m) => m.role === "assistant").map((m) => m.content);
  return { mock, ids, given, send, say, end, saved, shown, state: () => chat };
}

describe("a second message while an answer is running (#14551)", () => {
  beforeEach(() => {
    __resetDispatcherForTests();
    selectChapterSpy.mockReset();
    mockMessagesInsert.mockReset().mockResolvedValue({ error: null });
    mockFetchUserWorkspacePath.mockResolvedValue("/tmp/claude-XXXX/workspace");
  });

  it("the running answer is saved, although it said nothing more after the second message", async () => {
    const t = await conversation(false);
    await t.send("one");
    await t.say(ANSWER);
    await t.send("two");
    expect(t.ids).toHaveLength(2);
    expect(t.shown()).toEqual([ANSWER]);
    await t.end(0);
    expect(t.saved()).toEqual([ANSWER]);
    await t.say("The second answer");
    await t.end(1);
    expect(t.saved()).toEqual([ANSWER, "The second answer"]);
    expect(t.shown()).toEqual([ANSWER, "The second answer"]);
    expect(t.state().streamState).toBe("idle");
  });

  it("the answer is kept through a third message too", async () => {
    const t = await conversation(false);
    await t.send("one");
    await t.say(ANSWER);
    await t.send("two");
    await t.send("three");
    await t.end(0, 1, 2);
    expect(t.saved()).toEqual([ANSWER]);
  });

  it("what the answer adds after the second message is what is saved", async () => {
    const t = await conversation(false);
    await t.send("one");
    await t.say("First block");
    await t.send("two");
    await t.say("Last block");
    await t.end(0, 1);
    expect(t.saved()).toEqual(["Last block"]);
  });

  it("a second message after the answer has ended does not save it again", async () => {
    const t = await conversation(false);
    await t.send("one");
    await t.say(ANSWER);
    await t.end(0);
    await t.send("two");
    await t.end(1);
    expect(t.saved()).toEqual([ANSWER]);
  });

  it("an answer that breaks off after the second message is saved as far as it got", async () => {
    const t = await conversation(false);
    await t.send("one");
    await t.say(ANSWER);
    await t.send("two");
    t.mock.emitError(new Error("the stream broke"));
    await flushMicrotasks(60);
    expect(t.saved()).toEqual([ANSWER]);
  });

  describe("in a conversation about a PDF with chapters", () => {
    const chosen = { kind: "selected", chapterIndex: 0, routingCostUsd: 0 };
    const another = { kind: "selected", chapterIndex: 1, routingCostUsd: 0 };
    let workspace: string;
    const pdf = () => join(workspace, "knowledge-base/book.pdf");
    beforeEach(() => {
      workspace = realpathSync(mkdtempSync(join(tmpdir(), "second-message-")));
      mkdirSync(join(workspace, "knowledge-base"));
      writeFileSync(pdf(), "pdf");
      mockFetchUserWorkspacePath.mockResolvedValue(workspace);
      extractPdfTextSpy.mockReset().mockImplementation(async (_pdf, _cap, { startPage, endPage }) => ({
        text: `text of pages ${startPage} to ${endPage}`,
        truncated: false,
        pageCount: 40,
        lastPage: endPage,
        lastPagePartial: false,
        pagesWithText: Array.from({ length: endPage - startPage + 1 }, (_, i) => startPage + i),
        timedOut: false,
      }));
      selectChapterSpy.mockResolvedValueOnce(chosen);
    });
    afterEach(() => rmSync(workspace, { recursive: true, force: true }));

    it.each<[string, () => void]>([
      ["fits no chapter", () => selectChapterSpy.mockResolvedValueOnce({ kind: "ambiguous", routingCostUsd: 0 })],
      ["finds the PDF deleted", () => (rmSync(pdf()), selectChapterSpy.mockResolvedValueOnce(another))],
      [
        "gets a chapter that cannot be read",
        () => (extractPdfTextSpy.mockResolvedValueOnce({ error: "parse_error" }), selectChapterSpy.mockResolvedValueOnce(another)),
      ],
    ])("a second message that %s goes to the agent: both answers are saved and shown, and nothing else", async (_name, arrange) => {
      const t = await conversation(true);
      await t.send("one");
      await t.say(ANSWER);
      arrange();
      await t.send("two");
      expect(t.given[1]).toContain("[Note from Soleur: ");
      await t.end(0);
      await t.say("The second answer");
      await t.end(1);
      expect(t.saved()).toEqual([`[Pages given for this answer: "Introduction", PDF pages 1-12]\n\n${ANSWER}`, "The second answer"]);
      expect(t.shown()).toEqual(t.saved());
      expect(t.state().streamState).toBe("idle");
    });

    it("a first message that fits no chapter gets an answer, not a question of ours (#14980)", async () => {
      selectChapterSpy.mockReset().mockResolvedValueOnce({ kind: "ambiguous", routingCostUsd: 0 });
      const t = await conversation(true);
      await t.send("Summarise this document");
      await t.say(ANSWER);
      await t.end(0);
      expect(t.saved()).toEqual([ANSWER]);
      expect(t.shown()).toEqual(t.saved());
      expect(t.state().streamState).toBe("idle");
    });

    it("the running answer is saved when it ends while the chapter for the second message is being picked", async () => {
      const t = await conversation(true);
      await t.send("one");
      await t.say(ANSWER);
      let pick!: (r: unknown) => void;
      selectChapterSpy.mockReturnValueOnce(new Promise((r) => (pick = r)));
      const second = t.send("two");
      await flushMicrotasks(60);
      await t.end(0);
      expect(t.saved()).toEqual([expect.stringContaining(ANSWER)]);
      pick(chosen);
      await second;
      await t.say("The second answer");
      await t.end(1);
      expect(t.saved()).toHaveLength(2);
      expect(t.saved()[1]).toContain("The second answer");
    });

    it("a follow-up without the document still gets the text of another chapter, and both answers are saved and shown (#14871)", async () => {
      const t = await conversation(true, "the first message");
      await t.send("one");
      await t.say(ANSWER);
      await t.end(0);
      selectChapterSpy.mockResolvedValueOnce(another);
      await t.send("When do we pay?");
      expect(t.given).toHaveLength(2);
      expect(t.given[1]).toContain("A part of the PDF is attached: PDF pages 13-40.");
      expect(t.given[1]).toContain("text of pages 13 to 40");
      await t.say("In thirty days");
      await t.end(1);
      expect(t.saved()).toEqual([
        `[Pages given for this answer: "Introduction", PDF pages 1-12]\n\n${ANSWER}`,
        '[Pages given for this answer: "Payment terms", PDF pages 13-40]\n\nIn thirty days',
      ]);
      expect(t.shown()).toEqual(t.saved());
    });
  });
});
