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
//   (f) CTO R3b: a BUSY warm Query (here a real runner holding a parked cost-cap message) is not closed, gets
//       exactly one direct card, and keeps its parked message and cost total.
//   (g) CTO R3a: the real `handleCcCloseQuery` with "workspace-recloned" skips the git-data save, detaches the lease
//       and keeps the map record (control: "stale-resume" still saves).
//
// Limit: the stub runner does not boot `realSdkQueryFactory` (too heavy here, as noted in
// workspace-storage-notice-dispatch.test.ts). That the cold factory sends the card after its clone and appends
// `workspaceStoragePromptDirective(...)` to the system prompt is pinned by the census rows in that file; this suite
// proves the warm turn reaches the cold path with the marker still present, so that factory code runs.
//
// The close hook's no-checkpoint behaviour for "workspace-recloned" is pinned in
// cc-dispatcher-checkpoint-on-disconnect.test.ts.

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
  mockReplicateToGitData,
} = vi.hoisted(() => ({
  USER: "754ee124-706a-4f21-a4f4-e828257b0380",
  WS: "6f1e2d3c-aaaa-4bbb-8ccc-ddddeeeeffff",
  mockReportSilentFallback: vi.fn(),
  mockFetchUserWorkspacePath: vi.fn(),
  mockMessagesInsert: vi.fn().mockResolvedValue({ error: null }),
  mockUpdateConversationFor: vi.fn().mockResolvedValue({ ok: true }),
  mockMirrorP0Deduped: vi.fn(),
  mockNewAgentSessionsRefused: vi.fn().mockResolvedValue(false),
  mockReplicateToGitData: vi.fn(),
}));

vi.mock("@/server/git-data-replication", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/git-data-replication")>()),
  replicateToGitData: mockReplicateToGitData,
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
vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));

import {
  dispatchSoleurGo,
  handleCcCloseQuery,
  __registerCcWorktreeLeaseForTests,
  __setCcRunnerForTests,
  __resetDispatcherForTests,
} from "@/server/cc-dispatcher";
import {
  createSoleurGoRunner,
  warmQueryStateIsIdle,
  type QueryFactory,
  type WorkflowEnd,
} from "@/server/soleur-go-runner";
import { PendingPromptRegistry } from "@/server/pending-prompt-registry";
import { createMockQueryLean, flushMicrotasks, makeResult } from "./helpers/soleur-go-fixtures";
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
function makeStubRunner(opts: { idle?: boolean } = {}) {
  let warm = true;
  const order: string[] = [];
  const closeReasons: Array<string | undefined> = [];
  const directiveAtDispatch: Array<string | null> = [];
  const runner = {
    dispatch: vi.fn(async () => {
      order.push(warm ? "dispatch-warm" : "dispatch-cold");
      // What the cold factory's `workspaceStoragePromptDirective(userId, activeWorkspaceId, workspacePath)` returns now.
      // The workspace has no rescue branch (no repo at all), so only the marker decides.
      directiveAtDispatch.push(workspaceStoragePromptDirective(USER, WS, join(sandbox, "workspace")));
      return { queryReused: warm };
    }),
    hasActiveQuery: () => warm,
    hasWarmQuery: () => warm,
    isWarmQueryIdle: () => opts.idle ?? true,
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
    mockReplicateToGitData.mockReset();
    mockReplicateToGitData.mockResolvedValue({ status: "replicated" });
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
    expect(mockReportSilentFallback.mock.calls.filter((c) => (c[1] as { op?: string }).op === "warm-reclone-cold-start")).toEqual([]);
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
    // The warm turn still runs, so this read refuses nothing: observe, never counted in refused_since_last.
    expect(mockNewAgentSessionsRefused.mock.calls).toEqual([[{ observe: true, userId: USER }]]);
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

  // Review (#8629): on the Error path the pino mirror captures the Error first and the op-tagged capture is dropped,
  // so the failure is reported on the MESSAGE path with the error's class name only.
  it("(h) a failure keeps the Query warm and is reported on the message path with errName", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    mockNewAgentSessionsRefused.mockRejectedValue(new TypeError("quiet-window read failed"));
    const { runner, order } = makeStubRunner();
    __setCcRunnerForTests(runner as never);
    recloneRan();

    await dispatchWarm(newSend(), "conv-h");

    expect(runner.closeConversation).not.toHaveBeenCalled();
    expect(order).toEqual(["dispatch-warm"]);
    const reports = mockReportSilentFallback.mock.calls.filter((c) => (c[1] as { op?: string }).op === "warm-reclone-cold-start");
    expect(reports).toHaveLength(1);
    expect(reports[0][0]).toBeNull();
    expect(reports[0][1]).toMatchObject({ feature: "cc-dispatcher", extra: { errName: "TypeError" } });
    expect(String((reports[0][1] as { message?: string }).message)).toMatch(/warm re-clone/);
    // workspace id === auth.users.id: only its hash rides the report (fix round 2, security).
    expect(JSON.stringify(reports[0][1])).not.toContain(WS);
  });

  // Fix round 2 (typescript): idleness is read AFTER the quiet-window await, so a turn that starts during it keeps its Query.
  it("(i) a Query that turns busy while the quiet-window read is in flight is not closed", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    const stub = { idle: true };
    const { runner } = makeStubRunner(stub);
    runner.isWarmQueryIdle = () => stub.idle;
    mockNewAgentSessionsRefused.mockImplementation(async () => {
      stub.idle = false; // a warm turn starts during the await
      return false;
    });
    __setCcRunnerForTests(runner as never);
    recloneRan();

    await dispatchWarm(newSend(), "conv-i");

    expect(runner.closeConversation).not.toHaveBeenCalled();
  });

  it("(f) a busy warm Query (parked cost-cap message) is not closed, gets one card, keeps its parked message and cost total", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    const conversationId = "conv-f";
    // A REAL runner with a BYOK cost cap of $1, so the parked message and the cost total are the runner's own state.
    const mock = createMockQueryLean();
    const pushed: string[] = [];
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      void (async () => {
        for await (const m of args.prompt) pushed.push(String((m.message as { content: unknown }).content));
      })();
      return mock.query;
    });
    const capPrompts: unknown[] = [];
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: new PendingPromptRegistry(),
      emitInteractivePrompt: (_u, event) => capPrompts.push(event),
    });
    const runnerEvents = () => ({
      onText: vi.fn(),
      onToolUse: vi.fn(),
      onWorkflowDetected: vi.fn(),
      onWorkflowEnded: vi.fn<(end: WorkflowEnd) => void>(),
      onResult: vi.fn(),
    });
    const runnerArgs = (userMessage: string) => ({
      persona: "command_center" as const,
      conversationId,
      userId: USER,
      userMessage,
      currentRouting: { kind: "soleur_go_pending" as const },
      events: runnerEvents(),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });
    await runner.dispatch(runnerArgs("first"));
    await flushMicrotasks(10);
    mock.emit(makeResult({ totalCostUsd: 1.5 })); // over the cap: the raise prompt parks the Query
    await flushMicrotasks(10);
    await runner.dispatch(runnerArgs("parked while over the cap"));
    await flushMicrotasks(10);
    expect(pushed).toHaveLength(1);
    expect(runner.isWarmQueryIdle?.(conversationId)).toBe(false);
    const promptsBefore = capPrompts.length;

    const closeSpy = vi.spyOn(runner, "closeConversation");
    __setCcRunnerForTests(runner);
    recloneRan();
    const sendToClient = newSend();
    await dispatchWarm(sendToClient, conversationId);
    await flushMicrotasks(10);

    expect(closeSpy).not.toHaveBeenCalled();
    expect(factory).toHaveBeenCalledTimes(1); // never rebuilt cold
    expect(storageNotices(sendToClient)).toEqual([
      { type: "workspace_storage_notice", variant: "stale_workspace", conversationId },
    ]);
    // The cost total survived: this turn hit the same cap (parked + prompt re-sent) instead of reaching the SDK.
    expect(pushed).toHaveLength(1);
    expect(capPrompts.length).toBeGreaterThan(promptsBefore);
    // The parked message survived: a raise releases it into the same Query.
    expect(runner.applyCostCapRaise({ conversationId, response: "Raise to $10" })).toBe(true);
    await flushMicrotasks(10);
    expect(pushed).toHaveLength(2);
    expect(pushed[1]).toContain("resume");

    runner.closeConversation(conversationId);
    mock.finish();
    await flushMicrotasks(5);
  });

  // Test-design P3: (f) sets parkedUserMessage and capPromptId (and awaitingUser) together, so dropping one clause of
  // isWarmQueryIdle survives there. Each busy clause alone, plus the idle control, on the predicate the runner calls.
  const idleState = { awaitingUser: false, parkedUserMessage: null, capPromptId: null, turnHardCap: null, unanswered: new Map() };
  it.each([
    ["awaitingUser", { awaitingUser: true }],
    ["parkedUserMessage", { parkedUserMessage: { text: "parked", arrival: 1 } }],
    ["capPromptId", { capPromptId: "prompt-1" }],
    ["turnHardCap", { turnHardCap: setTimeout(() => {}, 0) }],
    ["a message whose chapter is being picked", { unanswered: new Map([["m-1", "routing"]]) }],
  ])("(f2) a warm Query held only by %s is busy", (_n, busy) => {
    const state = { ...idleState, ...busy } as Parameters<typeof warmQueryStateIsIdle>[0];
    expect(warmQueryStateIsIdle(state)).toBe(false);
    if (state.turnHardCap) clearTimeout(state.turnHardCap);
  });
  it("(f2 control) a warm Query with none of them set is idle", () => {
    expect(warmQueryStateIsIdle(idleState)).toBe(true);
    // A message that the SDK already has is not a reason of its own: its turn arms `turnHardCap` (#14871).
    expect(warmQueryStateIsIdle({ ...idleState, unanswered: new Map([["m-1", "sent" as const]]) })).toBe(true);
  });

  it("(g) handleCcCloseQuery(workspace-recloned) skips the git-data save, detaches, keeps the lease record", async () => {
    const release = vi.fn().mockResolvedValue(undefined);
    const detach = vi.fn();
    __registerCcWorktreeLeaseForTests(USER, "conv-g", { leaseGeneration: 1, release, detach });

    handleCcCloseQuery({ conversationId: "conv-g", userId: USER, reason: "workspace-recloned" });
    await flushMicrotasks(20);

    expect(mockReplicateToGitData).toHaveBeenCalledTimes(0);
    expect(detach).toHaveBeenCalledTimes(1);
    expect(release).toHaveBeenCalledTimes(0);

    // The map record was kept: a later plain close still reaches the handle and releases it.
    handleCcCloseQuery({ conversationId: "conv-g", userId: USER });
    await flushMicrotasks(20);
    expect(release).toHaveBeenCalledTimes(1);
  });

  it("(g2, #14806) handleCcCloseQuery(workspace-stale) saves nothing and releases the lease", async () => {
    const release = vi.fn().mockResolvedValue(undefined);
    __registerCcWorktreeLeaseForTests(USER, "conv-g3", { leaseGeneration: 1, release, detach: vi.fn() });

    handleCcCloseQuery({ conversationId: "conv-g3", userId: USER, reason: "workspace-stale" });
    await flushMicrotasks(20);

    expect(mockReplicateToGitData).toHaveBeenCalledTimes(0);
    expect(release).toHaveBeenCalledTimes(1);
  });

  it("(g control) handleCcCloseQuery(stale-resume) still runs the git-data save", async () => {
    __registerCcWorktreeLeaseForTests(USER, "conv-g2", {
      leaseGeneration: 1,
      release: vi.fn().mockResolvedValue(undefined),
      detach: vi.fn(),
    });

    handleCcCloseQuery({ conversationId: "conv-g2", userId: USER, reason: "stale-resume" });
    await flushMicrotasks(20);

    expect(mockReplicateToGitData).toHaveBeenCalledTimes(1);
  });
});
