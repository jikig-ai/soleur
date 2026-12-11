// #13891 (keyward B-3, CTO D7) — a WARM turn whose workspace was just re-cloned starts COLD when a storage marker
// is present, so the cold factory sends the storage card once and builds the "## Project history notice" directive.
//
// Rows:
//   (a) warm + re-clone ran + overlay marker → closeConversation("workspace-recloned") BEFORE runner.dispatch, the
//       dispatch sees no warm Query (cold path), the dispatcher itself sends no card (the cold factory's one), and
//       the directive the cold factory builds at that moment carries the section.
//   (b) warm + ready-tree short-circuit (no re-clone) → no close.
//   (c) warm + re-clone ran + no marker → no close.
//   (d) quiet window on → no close (a cold start would bypass the window), exactly one direct card.
//   (e) flag off → no close even with a leftover marker.
//
// Limit: the stub runner does not boot `realSdkQueryFactory` (too heavy here, as noted in
// workspace-storage-notice-dispatch.test.ts). That the cold factory sends the card after its clone and appends
// `workspaceStoragePromptDirective(...)` to the system prompt is pinned by the census rows in that file; this suite
// proves the warm turn reaches the cold path with the marker still present, so that factory code runs.
//
// The close hook's lease handling for "workspace-recloned" is pinned in cc-dispatcher-stale-resume.test.ts and its
// no-checkpoint behaviour in cc-dispatcher-checkpoint-on-disconnect.test.ts.

import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const {
  USER,
  WS,
  mockReportSilentFallback,
  mockFetchUserWorkspacePath,
  mockMessagesInsert,
  mockUpdateConversationFor,
  mockMirrorP0Deduped,
  mockNewAgentSessionsRefused,
} = vi.hoisted(() => ({
  USER: "754ee124-706a-4f21-a4f4-e828257b0380",
  WS: "6f1e2d3c-aaaa-4bbb-8ccc-ddddeeeeffff",
  mockReportSilentFallback: vi.fn(),
  mockFetchUserWorkspacePath: vi.fn(),
  mockMessagesInsert: vi.fn().mockResolvedValue({ error: null }),
  mockUpdateConversationFor: vi.fn().mockResolvedValue({ ok: true }),
  mockMirrorP0Deduped: vi.fn(),
  mockNewAgentSessionsRefused: vi.fn().mockResolvedValue(false),
}));

vi.mock("@/server/conversation-writer", async () => {
  const { conversationWriterFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return conversationWriterFactory({ mockUpdateConversationFor });
});

vi.mock("@/server/observability", async () => {
  const { observabilityFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return observabilityFactory({
    mockReportSilentFallback,
    mockMirrorP0Deduped,
    withTtlDedupWrapper: true,
  });
});

vi.mock("@/server/cost-writer", async () => {
  const { costWriterFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return costWriterFactory();
});

vi.mock("@/server/kb-document-resolver", async () => {
  const { kbDocumentResolverFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return kbDocumentResolverFactory({ mockFetchUserWorkspacePath });
});

vi.mock("@/lib/supabase/tenant", async () => {
  const { supabaseTenantFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return supabaseTenantFactory({ mockMessagesInsert, mockConversationWorkspaceId: WS });
});

vi.mock("@/lib/supabase/service", async () => {
  const { supabaseServiceFactory } = await import("@/test/helpers/cc-dispatcher-harness");
  return supabaseServiceFactory({ mockMessagesInsert, mockConversationWorkspaceId: WS });
});

vi.mock("@/server/quiet-window", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/quiet-window")>()),
  newAgentSessionsRefused: mockNewAgentSessionsRefused,
}));

vi.mock("@/server/cc-reprovision", () => ({
  reprovisionWorkspaceOnDispatch: vi.fn().mockResolvedValue("ok"),
}));

import { dispatchSoleurGo, __setCcRunnerForTests, __resetDispatcherForTests } from "@/server/cc-dispatcher";
import { reprovisionWorkspaceOnDispatch, type ReprovisionObserver } from "@/server/cc-reprovision";
import { __resetMirrorP0DedupForTests } from "@/server/observability";
import { writeGitDataMarker } from "@/server/git-data-markers";
import { workspaceStoragePromptDirective } from "@/server/workspace-storage-notice";
import type { WSMessage } from "@/lib/types";

/** The re-clone ran (`ensureWorkspaceRepoCloned` reached) and returned "ok". */
function recloneRan(): void {
  vi.mocked(reprovisionWorkspaceOnDispatch).mockImplementationOnce(async (_u: string, observe?: ReprovisionObserver) => {
    if (observe) observe.recloned = { workspaceId: WS };
    return "ok";
  });
}

/** The ready-tree short-circuit: "ok" without touching the observer. */
function readyTree(): void {
  vi.mocked(reprovisionWorkspaceOnDispatch).mockResolvedValueOnce("ok");
}

/** A warm Query that goes cold when closed; records what each dispatch saw. */
function makeStubRunner() {
  let warm = true;
  const order: string[] = [];
  const closeReasons: Array<string | undefined> = [];
  const directiveAtDispatch: Array<string | null> = [];
  const runner = {
    dispatch: vi.fn(async () => {
      order.push(warm ? "dispatch-warm" : "dispatch-cold");
      // What the cold factory's `workspaceStoragePromptDirective(userId, activeWorkspaceId, workspacePath)` returns now.
      directiveAtDispatch.push(workspaceStoragePromptDirective(USER, WS));
      return { queryReused: warm };
    }),
    hasActiveQuery: () => warm,
    hasWarmQuery: () => warm,
    activeQueriesSize: () => (warm ? 1 : 0),
    reapIdle: () => 0,
    closeConversation: vi.fn((_id: string, reason?: string) => {
      order.push("close");
      closeReasons.push(reason);
      warm = false;
    }),
    respondToToolUse: () => false,
    notifyAwaitingUser: () => {},
  };
  return { runner, order, closeReasons, directiveAtDispatch };
}

type SendMock = ReturnType<typeof vi.fn<(userId: string, message: WSMessage) => boolean>>;

function newSend(): SendMock {
  return vi.fn<(userId: string, message: WSMessage) => boolean>().mockReturnValue(true);
}

function storageNotices(sendToClient: SendMock): WSMessage[] {
  return sendToClient.mock.calls
    .map(([, msg]) => msg)
    .filter((msg) => msg?.type === "workspace_storage_notice");
}

async function dispatchWarm(sendToClient: SendMock, conversationId: string): Promise<void> {
  await dispatchSoleurGo({
    persona: "command_center",
    userId: USER,
    conversationId,
    userMessage: "resume",
    currentRouting: { kind: "soleur_go_pending" as const },
    persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    sendToClient,
  });
}

let sandbox: string;

describe("dispatchSoleurGo — warm re-clone with a storage marker starts cold (#13891 D7)", () => {
  beforeEach(() => {
    __resetDispatcherForTests();
    __resetMirrorP0DedupForTests();
    mockReportSilentFallback.mockClear();
    mockFetchUserWorkspacePath.mockReset();
    mockFetchUserWorkspacePath.mockResolvedValue("/tmp/claude-XXXX/workspace");
    mockMessagesInsert.mockClear();
    mockUpdateConversationFor.mockClear();
    mockUpdateConversationFor.mockResolvedValue({ ok: true });
    mockNewAgentSessionsRefused.mockReset();
    mockNewAgentSessionsRefused.mockResolvedValue(false);
    vi.mocked(reprovisionWorkspaceOnDispatch).mockReset();
    vi.mocked(reprovisionWorkspaceOnDispatch).mockResolvedValue("ok");
    sandbox = mkdtempSync(join(tmpdir(), "warm-reclone-notice-"));
    vi.stubEnv("WORKTREE_ROOT", join(sandbox, "wt"));
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    rmSync(sandbox, { recursive: true, force: true });
  });

  it("(a) re-clone ran + overlay marker → closed with workspace-recloned before dispatch; the turn runs cold with the directive", async () => {
    writeGitDataMarker("overlay-pending", WS, USER); // the fresh graft could not reach the store
    const { runner, order, closeReasons, directiveAtDispatch } = makeStubRunner();
    __setCcRunnerForTests(runner as never);
    recloneRan();

    const sendToClient = newSend();
    await dispatchWarm(sendToClient, "conv-a");

    expect(runner.closeConversation).toHaveBeenCalledTimes(1);
    expect(closeReasons).toEqual(["workspace-recloned"]);
    expect(order).toEqual(["close", "dispatch-cold"]);
    // The dispatcher sends no card on this path: the cold factory sends the one notice after its clone.
    expect(storageNotices(sendToClient)).toEqual([]);
    // The marker still holds when the cold factory builds this turn's system prompt.
    expect(directiveAtDispatch).toHaveLength(1);
    expect(directiveAtDispatch[0]).toMatch(/^## Project history notice\n/);
    expect(directiveAtDispatch[0]).toMatch(/may be missing/);
    expect(mockReportSilentFallback).not.toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ op: "warm-reclone-cold-start" }));
  });

  it("(a') a backup-pending marker alone also starts the turn cold", async () => {
    writeGitDataMarker("backup-pending", WS, USER);
    const { runner, order } = makeStubRunner();
    __setCcRunnerForTests(runner as never);
    recloneRan();

    await dispatchWarm(newSend(), "conv-a2");

    expect(order).toEqual(["close", "dispatch-cold"]);
  });

  it("(b) ready-tree short-circuit (no re-clone) → no close, even with a marker", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    const { runner, order } = makeStubRunner();
    __setCcRunnerForTests(runner as never);
    readyTree();

    const sendToClient = newSend();
    await dispatchWarm(sendToClient, "conv-b");

    expect(runner.closeConversation).not.toHaveBeenCalled();
    expect(order).toEqual(["dispatch-warm"]);
    expect(storageNotices(sendToClient)).toEqual([]);
  });

  it("(c) re-clone ran but no marker → no close", async () => {
    const { runner, order } = makeStubRunner();
    __setCcRunnerForTests(runner as never);
    recloneRan();

    const sendToClient = newSend();
    await dispatchWarm(sendToClient, "conv-c");

    expect(runner.closeConversation).not.toHaveBeenCalled();
    expect(order).toEqual(["dispatch-warm"]);
    expect(storageNotices(sendToClient)).toEqual([]);
  });

  it("(d) quiet window on → no close (no new session), exactly one direct card", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    mockNewAgentSessionsRefused.mockResolvedValue(true);
    const { runner, order } = makeStubRunner();
    __setCcRunnerForTests(runner as never);
    recloneRan();

    const sendToClient = newSend();
    await dispatchWarm(sendToClient, "conv-d");

    expect(runner.closeConversation).not.toHaveBeenCalled();
    expect(order).toEqual(["dispatch-warm"]);
    expect(storageNotices(sendToClient)).toEqual([
      { type: "workspace_storage_notice", variant: "stale_workspace", conversationId: "conv-d" },
    ]);
  });

  it("(e) store disabled → no close, no card, even with a leftover marker", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    const { runner, order } = makeStubRunner();
    __setCcRunnerForTests(runner as never);
    recloneRan();

    const sendToClient = newSend();
    await dispatchWarm(sendToClient, "conv-e");

    expect(runner.closeConversation).not.toHaveBeenCalled();
    expect(order).toEqual(["dispatch-warm"]);
    expect(storageNotices(sendToClient)).toEqual([]);
    expect(mockNewAgentSessionsRefused).not.toHaveBeenCalled();
  });
});
