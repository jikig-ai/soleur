// The dispatcher's read of `untrusted-content-classify` for a PDF with chapters (#10194, ADR-287 addendum
// 2026-12-28): once per dispatch, ahead of the turn-start status write, never without chapters, off on failure.
// The real resolver runs; only the flag function under it is mocked. Mocks follow `cc-dispatcher-stale-resume.test.ts`.

import { beforeEach, describe, expect, it, vi } from "vitest";

const { mockReport, mockMirror, mockClassify, mockResolve, mockMessagesInsert, mockUpdateConversationFor } = vi.hoisted(() => ({
  mockReport: vi.fn(),
  mockMirror: vi.fn(),
  mockClassify: vi.fn(),
  mockResolve: vi.fn(),
  mockMessagesInsert: vi.fn(),
  mockUpdateConversationFor: vi.fn(),
}));

vi.mock("@/server/resolve-untrusted-content-flags", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/resolve-untrusted-content-flags")>();
  return { ...actual, resolveUntrustedContentFlags: mockResolve.mockImplementation(actual.resolveUntrustedContentFlags) };
});
vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  isUntrustedContentClassifyEnabled: mockClassify,
  isUntrustedContentWrapEnabled: vi.fn(async () => false),
  // This mock replaces the one in setup-node.ts, so it repeats its default: new sessions are allowed.
  readNewAgentSessionsPausedDetailed: async () => ({ status: "authoritative" as const, paused: false }),
}));
vi.mock("@/server/conversation-writer", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/conversation-writer")>()),
  updateConversationFor: mockUpdateConversationFor,
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: mockReport,
  mirrorWithDebounce: mockMirror,
}));
vi.mock("@/server/egress-forwarder", () => ({
  markEgressRevoked: vi.fn(),
  EgressRevokedError: class extends Error {},
  egressRevocationEpoch: () => 0,
  isEgressRevoked: () => false,
  spawnEgressForwarder: vi.fn(),
  teardownEgressForwarder: vi.fn(),
  reapOrphanEgressForwarders: vi.fn(),
  hasEgressForwarder: vi.fn(() => false),
  egressForwarderWorkspaceId: vi.fn(() => undefined),
}));
vi.mock("@/server/kb-document-resolver", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/kb-document-resolver")>()),
  fetchUserWorkspacePath: vi.fn(async () => "/tmp/claude-XXXX/workspace"),
}));

const db = vi.hoisted(() => ({
  from: (table: string) => {
    if (table === "messages") {
      const chain: Record<string, unknown> = {
        eq: () => chain,
        neq: () => chain,
        is: () => chain,
        in: () => chain,
        order: () => chain,
        limit: async () => ({ data: [], error: null }),
      };
      return { insert: mockMessagesInsert, select: () => chain };
    }
    const row = table === "users" ? { role: "prd" } : { workspace_id: "ws-test" };
    if (table !== "users" && table !== "conversations") throw new Error(`unexpected table: ${table}`);
    return { select: () => ({ eq: () => ({ single: async () => ({ data: row, error: null }) }) }) };
  },
}));
vi.mock("@/lib/supabase/service", () => ({
  serverUrl: () => "https://test.supabase.co",
  createServiceClient: () => ({ ...db, storage: { from: () => ({ download: vi.fn() }) } }),
}));
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => db),
  mintFounderJwt: vi.fn(),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));
vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));

import { dispatchSoleurGo, __resetDispatcherForTests, __setCcRunnerForTests } from "@/server/cc-dispatcher";
import { flushMicrotasks } from "./helpers/soleur-go-fixtures";

const META = {
  numPages: 403,
  chapters: [{ title: "Introduction", startPage: 1, endPage: 12, depth: 0 }],
  fullExtractedText: "(body)",
};

type RunnerArgs = {
  documentExtractMeta?: Record<string, unknown>;
  events: { onStaleResume?: (i: { deadSessionId: string; lastBlockKind: "text" | "tool_use" | null }) => void };
};

/** Dispatches one turn on a stub runner and returns the arguments of every runner dispatch. */
async function run(over: Record<string, unknown>, onDispatch: (a: RunnerArgs, n: number) => void = () => {}) {
  const dispatch = vi.fn(async (a: RunnerArgs) => {
    onDispatch(a, dispatch.mock.calls.length);
    return { queryReused: false };
  });
  __setCcRunnerForTests({
    dispatch,
    hasActiveQuery: () => false,
    activeQueriesSize: () => 0,
    reapIdle: () => 0,
    closeConversation: () => {},
    respondToToolUse: () => false,
    notifyAwaitingUser: () => {},
    // biome-ignore lint/suspicious/noExplicitAny: minimal stub
  } as any);
  await dispatchSoleurGo({
    persona: "command_center" as const,
    userId: "u-label",
    conversationId: "conv-label",
    userMessage: "hi",
    currentRouting: { kind: "soleur_go_pending" as const },
    sendToClient: vi.fn(() => true),
    persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    onSessionIdPersisted: vi.fn(),
    artifactPath: "knowledge-base/big-book.pdf",
    documentKind: "pdf",
    ...over,
  });
  await flushMicrotasks(20);
  return dispatch.mock.calls.map(([a]) => a);
}

beforeEach(() => {
  __resetDispatcherForTests();
  vi.clearAllMocks();
  mockClassify.mockResolvedValue(true);
  mockMessagesInsert.mockResolvedValue({ error: null });
  mockUpdateConversationFor.mockResolvedValue({ ok: true });
});

describe("dispatchSoleurGo: the document label flag", () => {
  it.each([true, false])("a document with chapters carries the flag's value (%s) on a new object", async (value) => {
    mockClassify.mockResolvedValue(value);
    const meta = { ...META };
    const [sent] = await run({ documentExtractMeta: meta });
    expect(sent!.documentExtractMeta).toEqual({ ...META, labelAsData: value });
    expect(meta).toEqual(META);
  });

  it("reads the flag once, with the user's id, and finishes before the turn-start status write", async () => {
    const statusWrites = () =>
      mockUpdateConversationFor.mock.calls.filter(([, , patch]) => (patch as { status?: string }).status === "active");
    let release!: (value: boolean) => void;
    mockClassify.mockReturnValue(new Promise<boolean>((resolve) => { release = resolve; }));
    const turn = run({ documentExtractMeta: META });
    await vi.waitFor(() => expect(mockClassify).toHaveBeenCalledTimes(1));
    await flushMicrotasks(20);
    expect(statusWrites()).toHaveLength(0);
    release(true);
    expect(await turn).toHaveLength(1);
    expect(statusWrites()).toHaveLength(1);
    expect(mockResolve.mock.calls).toEqual([["u-label"]]);
  });

  it.each([
    ["no document", undefined],
    ["no chapters", { numPages: 403 }],
    ["an empty chapter list", { numPages: 403, chapters: [] }],
  ])("never reads the flag with %s, and passes the object on unchanged", async (_n, documentExtractMeta) => {
    const [sent] = await run({ documentExtractMeta });
    expect(mockResolve).not.toHaveBeenCalled();
    expect(sent!.documentExtractMeta).toBe(documentExtractMeta);
  });

  it("a failed flag read dispatches the turn with the label off", async () => {
    mockClassify.mockRejectedValue(new Error("flag service down"));
    const sent = await run({ documentExtractMeta: META });
    expect(sent).toHaveLength(1);
    expect(sent[0]!.documentExtractMeta).toEqual({ ...META, labelAsData: false });
    expect(mockMirror.mock.calls.map((c) => (c[1] as { op: string }).op)).toEqual(["flag-unresolved"]);
  });

  it("the stale-resume retry carries the same value and does not read the flag again", async () => {
    const sent = await run({ documentExtractMeta: META, sessionId: "sess-dead" }, (a, n) => {
      if (n === 1) a.events.onStaleResume?.({ deadSessionId: "sess-dead", lastBlockKind: "text" });
    });
    expect(sent.map((a) => a.documentExtractMeta)).toEqual([
      { ...META, labelAsData: true },
      { ...META, labelAsData: true },
    ]);
    expect(mockResolve).toHaveBeenCalledTimes(1);
  });
});
