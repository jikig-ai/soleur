import { describe, it, expect, vi, beforeEach } from "vitest";

// #11086 — dispatcher-level wiring of the friendly auth-failure recovery: the lease-refusal arm of the dispatch catch and the
// `onAgentAuthFailure` / `onTextTurnEnd` events the runner calls. The runner-level behavior has its own wire tests
// (agent-auth-friendly-error-wire*.test.ts); THIS file pins what only the dispatcher does with it. Harness copied from
// cc-dispatcher-repo-gate.test.ts (#5394).

const {
  mockReportSilentFallback,
  mockMirrorP0Deduped,
  mockLogInfo,
  mockLogWarn,
  mockFetchUserWorkspacePath,
  mockMessagesInsert,
  mockUpdateConversationFor,
  mockNotifyTaskCompleted,
  mockNotifyTaskStopped,
} = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
  mockMirrorP0Deduped: vi.fn(),
  mockLogInfo: vi.fn(),
  mockLogWarn: vi.fn(),
  mockFetchUserWorkspacePath: vi.fn(),
  mockMessagesInsert: vi.fn().mockResolvedValue({ error: null }),
  mockUpdateConversationFor: vi.fn().mockResolvedValue({ ok: true }),
  mockNotifyTaskCompleted: vi.fn(),
  mockNotifyTaskStopped: vi.fn(),
}));

vi.mock("@/server/observability", async () => {
  const { observabilityFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return observabilityFactory({
    mockReportSilentFallback,
    mockMirrorP0Deduped,
    withTtlDedupWrapper: true,
  });
});

vi.mock("@/server/conversation-writer", async () => {
  const { conversationWriterFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return conversationWriterFactory({ mockUpdateConversationFor });
});

vi.mock("@/server/cost-writer", async () => {
  const { costWriterFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return costWriterFactory();
});

vi.mock("@/server/kb-document-resolver", async () => {
  const { kbDocumentResolverFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return kbDocumentResolverFactory({ mockFetchUserWorkspacePath });
});

vi.mock("@/lib/supabase/tenant", async () => {
  const { supabaseTenantFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return supabaseTenantFactory({
    mockMessagesInsert,
    mockConversationWorkspaceId: "ws-A",
  });
});

vi.mock("@/lib/supabase/service", async () => {
  const { supabaseServiceFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return supabaseServiceFactory({
    mockMessagesInsert,
    mockConversationWorkspaceId: "ws-A",
  });
});

vi.mock("@/server/cc-reprovision", () => ({
  reprovisionWorkspaceOnDispatch: vi.fn().mockResolvedValue("ok"),
}));

vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, error: vi.fn(), warn: mockLogWarn, debug: vi.fn() },
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: mockLogWarn,
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

vi.mock("@/server/notifications", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/notifications")>();
  return { ...actual, notifyTaskCompleted: mockNotifyTaskCompleted, notifyTaskStopped: mockNotifyTaskStopped, notifyOfflineUser: vi.fn() };
});

vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));

import {
  dispatchSoleurGo,
  __setCcRunnerForTests,
  __resetDispatcherForTests,
  __registerCcWorktreeLeaseForTests,
} from "@/server/cc-dispatcher";
import { ByokLeaseError } from "@/server/byok-lease";
import { authFailureCopy, authModeUnresolvedFrame } from "@/server/agent-auth-user-message";

function dispatchMirrorCalls() {
  return mockReportSilentFallback.mock.calls.filter(
    ([, ctx]) =>
      (ctx as { feature?: string; op?: string })?.feature === "cc-dispatcher" &&
      (ctx as { op?: string })?.op === "dispatch",
  );
}


type WsFrame = { type?: string; message?: string; errorCode?: string; credentialScheme?: string };

function stubRunner(dispatch: (args: { events: Record<string, (...a: unknown[]) => void> }) => Promise<void>) {
  return {
    dispatch: vi.fn(dispatch),
    hasActiveQuery: () => false,
    activeQueriesSize: () => 0,
    reapIdle: () => 0,
    closeConversation: () => {},
    respondToToolUse: () => false,
    notifyAwaitingUser: () => {},
    // biome-ignore lint/suspicious/noExplicitAny: minimal stub
  } as any;
}

function frames(sendToClient: ReturnType<typeof vi.fn>): WsFrame[] {
  return sendToClient.mock.calls.map(([, msg]) => msg as WsFrame).filter((m) => m && typeof m === "object");
}

const BASE = {
  userId: "u-auth",
  conversationId: "conv-auth",
  userMessage: "hi",
  currentRouting: { kind: "soleur_go_pending" as const },
  persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
};

describe("cc-dispatcher — lease refusal for an unusable stored credential (#11086)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetDispatcherForTests();
    mockFetchUserWorkspacePath.mockResolvedValue("/tmp/ws-auth");
    mockMessagesInsert.mockResolvedValue({ error: null });
    mockUpdateConversationFor.mockResolvedValue({ ok: true });
  });

  it("sends the oauth recovery frame, does NOT clear a resumable session_id, and adds no dispatcher mirror", async () => {
    __setCcRunnerForTests(
      stubRunner(async () => {
        throw new ByokLeaseError("oauth_unusable", "refused");
      }),
    );
    const sendToClient = vi.fn().mockReturnValue(true);
    const onSessionIdPersisted = vi.fn();

    await dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient, sessionId: "sess-1", onSessionIdPersisted });

    const errs = frames(sendToClient).filter((f) => f.type === "error");
    expect(errs).toEqual([
      {
        type: "error",
        message: authFailureCopy("oauth_unusable", "oauth_token"),
        errorCode: "key_invalid",
        credentialScheme: "oauth_token",
      },
    ]);
    // The arm sits ABOVE the generic `else` that clears the session and mirrors.
    expect(onSessionIdPersisted).not.toHaveBeenCalledWith(null);
    expect(dispatchMirrorCalls()).toHaveLength(0);
    expect(
      mockLogInfo.mock.calls.filter(([, msg]) => msg === "lease refused a stored credential the CLI cannot use"),
    ).toHaveLength(1);
  });

  // #11599 — the Concierge path used to render an unresolvable authentication mode as "Dashboard router is unavailable" and
  // cleared the resumable session_id. It now sends the typed frame above the generic else.
  it.each(["auth_mode_unresolved", "auth_mode_unavailable"] as const)(
    "%s: sends the typed frame, keeps the resumable session_id, adds no dispatcher mirror, logs at WARN (info never ships)",
    async (cause) => {
      __setCcRunnerForTests(
        stubRunner(async () => {
          throw new ByokLeaseError(cause, "refused", cause === "auth_mode_unresolved" ? "unbound" : "read_failed");
        }),
      );
      const sendToClient = vi.fn().mockReturnValue(true);
      const onSessionIdPersisted = vi.fn();

      await dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient, sessionId: "sess-1", onSessionIdPersisted });

      expect(frames(sendToClient).filter((f) => f.type === "error")).toEqual([authModeUnresolvedFrame(cause)]);
      expect(onSessionIdPersisted).not.toHaveBeenCalledWith(null);
      expect(dispatchMirrorCalls()).toHaveLength(0);
      // WARN, not INFO: the log shipper forwards WARN and above, and this line is the only one carrying the conversation.
      const refused = (calls: unknown[][]) => calls.filter(([, msg]) => typeof msg === "string" && /lease refused/.test(msg));
      expect(refused(mockLogInfo.mock.calls)).toHaveLength(0);
      const warned = refused(mockLogWarn.mock.calls);
      expect(warned).toHaveLength(1);
      expect(warned[0][0]).toMatchObject({ op: "auth-mode-unresolved-gate", conversationId: BASE.conversationId });
      expect(JSON.stringify(warned[0][0])).not.toContain(BASE.userId);
    },
  );

  it("drops the worktree lease record kept by an auth-failed close for the new causes too", async () => {
    const release = vi.fn().mockResolvedValue(undefined);
    __registerCcWorktreeLeaseForTests(BASE.userId, BASE.conversationId, { leaseGeneration: 1, release, detach: vi.fn() });
    __setCcRunnerForTests(
      stubRunner(async () => {
        throw new ByokLeaseError("auth_mode_unresolved", "refused", "unbound");
      }),
    );
    await dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient: vi.fn().mockReturnValue(true) });
    await new Promise((r) => setTimeout(r, 0));
    expect(release).toHaveBeenCalledTimes(1);
  });

  it("drops a worktree lease record kept by an auth-failed close, so a refused re-lease does not leak it", async () => {
    const release = vi.fn().mockResolvedValue(undefined);
    __registerCcWorktreeLeaseForTests(BASE.userId, BASE.conversationId, { leaseGeneration: 1, release, detach: vi.fn() });
    __setCcRunnerForTests(
      stubRunner(async () => {
        throw new ByokLeaseError("oauth_unusable", "refused");
      }),
    );

    await dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient: vi.fn().mockReturnValue(true) });
    await new Promise((r) => setTimeout(r, 0));

    expect(release).toHaveBeenCalledTimes(1);
  });

  it("positive control: any other lease cause takes the generic path (mirror + session clear)", async () => {
    __setCcRunnerForTests(
      stubRunner(async () => {
        throw new ByokLeaseError("fetch_failed", "boom");
      }),
    );
    const sendToClient = vi.fn().mockReturnValue(true);
    const onSessionIdPersisted = vi.fn();

    await dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient, sessionId: "sess-1", onSessionIdPersisted });

    expect(dispatchMirrorCalls()).toHaveLength(1);
    expect(onSessionIdPersisted).toHaveBeenCalledWith(null);
    expect(frames(sendToClient).filter((f) => f.type === "error")[0]?.credentialScheme).toBeUndefined();
    // A real fetch_failed is never mistaken for a reported refusal: still the generic frame, not a typed auth-mode frame.
    expect(frames(sendToClient).filter((f) => f.type === "error")[0]?.errorCode ?? "").not.toMatch(/^auth_mode_/);
  });
});

describe("cc-dispatcher — runner events for a terminal sign-in failure (#11086)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetDispatcherForTests();
    mockFetchUserWorkspacePath.mockResolvedValue("/tmp/ws-auth");
    mockMessagesInsert.mockResolvedValue({ error: null });
    mockUpdateConversationFor.mockResolvedValue({ ok: true });
  });

  const FRAME = {
    type: "error",
    message: "x",
    errorCode: "key_invalid",
    credentialScheme: "api_key",
  };

  async function runTurn(persona: "command_center" | "support", authFailure: boolean) {
    __setCcRunnerForTests(
      stubRunner(async ({ events }) => {
        events.onText("friendly text");
        events.onResult({ totalCostUsd: 0, usage: { input_tokens: 0, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 } });
        events.onTextTurnEnd(authFailure ? { authFailure: true } : undefined);
        if (authFailure) events.onAgentAuthFailure(FRAME);
      }),
    );
    const sendToClient = vi.fn().mockReturnValue(true);
    await dispatchSoleurGo({ ...BASE, persona, sendToClient });
    return sendToClient;
  }

  it("forwards onAgentAuthFailure to the client (the runner wire test pins the stream_end ordering)", async () => {
    const sendToClient = await runTurn("command_center", true);
    const kinds = frames(sendToClient).map((f) => f.type);
    expect(kinds.indexOf("stream_end")).toBeGreaterThanOrEqual(0);
    expect(kinds.lastIndexOf("error")).toBeGreaterThan(kinds.indexOf("stream_end"));
    expect(frames(sendToClient).filter((f) => f.type === "error")).toEqual([FRAME]);
  });

  it("support persona keeps the friendly bubble only: no error frame", async () => {
    const sendToClient = await runTurn("support", true);
    expect(frames(sendToClient).some((f) => f.type === "error")).toBe(false);
  });

  it("a turn that ended in an auth failure is not announced as finished", async () => {
    await runTurn("command_center", true);
    expect(mockNotifyTaskCompleted).not.toHaveBeenCalled();
  });

  it("positive control: an ordinary completed turn IS announced", async () => {
    await runTurn("command_center", false);
    expect(mockNotifyTaskCompleted).toHaveBeenCalledTimes(1);
  });

  it("a refused or cut turn keeps its text and its stream_end, and is not announced as finished (#14551)", async () => {
    __setCcRunnerForTests(
      stubRunner(async ({ events }) => {
        events.onText("partial\n\nour copy");
        events.onResult({ totalCostUsd: 0, usage: { input_tokens: 0, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 }, model: null });
        events.onTextTurnEnd({ authFailure: false, failed: true });
      }),
    );
    const sendToClient = vi.fn().mockReturnValue(true);
    await dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient });
    expect(mockNotifyTaskCompleted).not.toHaveBeenCalled();
    expect(frames(sendToClient).map((x) => x.type)).toEqual(expect.arrayContaining(["stream", "stream_end"]));
    const assistantRows = mockMessagesInsert.mock.calls.map(([row]) => row).filter((r) => r?.role === "assistant");
    expect(assistantRows.map((r) => r.content)).toEqual(["partial\n\nour copy"]);
  });
});

describe("cc-dispatcher: what a turn's end leaves behind (#14551)", () => {
  /** The conversation row: a guarded write lands only when the guard allows the status before it. */
  let row: { status: string };
  beforeEach(() => {
    vi.clearAllMocks();
    __resetDispatcherForTests();
    row = { status: "completed" };
    mockFetchUserWorkspacePath.mockResolvedValue("/tmp/ws-auth");
    mockMessagesInsert.mockResolvedValue({ error: null });
    mockUpdateConversationFor.mockImplementation(async (_user, _conversation, patch, opts) => {
      if (patch.status && (!opts.onlyIfStatusIn || opts.onlyIfStatusIn.includes(row.status))) row.status = patch.status;
      return { ok: true };
    });
  });

  type Events = Record<string, (...a: unknown[]) => void>;
  const assistantRows = () => mockMessagesInsert.mock.calls.map(([r]) => r).filter((r) => r?.role === "assistant");
  const settle = () => new Promise((r) => setTimeout(r, 0));
  async function runTurn(turnEnd: unknown, opts: { persona?: "command_center" | "support"; before?: () => void } = {}) {
    __setCcRunnerForTests(
      stubRunner(async ({ events }) => {
        events.onText("partial\n\ncopy");
        opts.before?.();
        events.onTextTurnEnd(turnEnd);
      }),
    );
    await dispatchSoleurGo({ ...BASE, persona: opts.persona ?? "command_center", sendToClient: vi.fn().mockReturnValue(true) });
    await settle();
  }

  it.each(["waiting_for_user", "failed"] as const)("a stopped turn: the row is %s, the answer is saved, one inbox item", async (status) => {
    await runTurn({ authFailure: false, failed: true, status, stopped: true });
    expect(row.status).toBe(status);
    expect(assistantRows().map((r) => r.content)).toEqual(["partial\n\ncopy"]);
    expect(mockNotifyTaskStopped.mock.calls).toEqual([
      [{ userId: BASE.userId, conversationId: BASE.conversationId, workspaceId: "ws-auth", turnId: assistantRows()[0].id }],
    ]);
    expect(mockNotifyTaskCompleted).not.toHaveBeenCalled();
  });

  it("a sign-in failure: the row is failed, and no inbox item", async () => {
    await runTurn({ authFailure: true, failed: true });
    expect(row.status).toBe("failed");
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
  });

  it("an ordinary turn keeps its status and is only announced as finished", async () => {
    await runTurn({ authFailure: false });
    expect(row.status).toBe("active");
    expect(mockNotifyTaskCompleted).toHaveBeenCalledTimes(1);
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
  });

  it("support chat: no status and no inbox item", async () => {
    await runTurn({ authFailure: false, failed: true, status: "failed", stopped: true }, { persona: "support" });
    expect(row.status).toBe("active");
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
  });

  it("an unresolved workspace: no inbox item, but the status is written", async () => {
    mockFetchUserWorkspacePath.mockRejectedValue(new Error("unresolved"));
    await runTurn({ authFailure: false, failed: true, status: "failed", stopped: true });
    expect(row.status).toBe("failed");
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
  });

  it("a row that is no longer active keeps its status", async () => {
    await runTurn({ authFailure: false, failed: true, status: "failed", stopped: true }, { before: () => void (row.status = "completed") });
    expect(row.status).toBe("completed");
  });

  it("a turn that the next message replaced writes no status and makes no inbox item", async () => {
    await runTurn({ authFailure: false, failed: true, status: "failed", stopped: true, replaced: true });
    expect(row.status).toBe("active");
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
    await runTurn({ authFailure: true, failed: true, replaced: true });
    expect(row.status).toBe("active");
  });

  it("a stopped turn makes no inbox item when the next message is already waiting for it to start", async () => {
    let next: Promise<unknown> | undefined;
    let turns = 0;
    const dispatch = () => dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient: vi.fn().mockReturnValue(true) });
    __setCcRunnerForTests(
      stubRunner(async ({ events }) => {
        if (++turns > 1) return;
        next = dispatch();
        await vi.waitFor(() => expect(mockMessagesInsert.mock.calls.filter(([r]) => r?.role === "user").length).toBeGreaterThan(1));
        await settle();
        events.onText("copy");
        events.onTextTurnEnd({ authFailure: false, failed: true, status: "failed", stopped: true });
      }),
    );
    await dispatch();
    await next;
    await settle();
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
    expect(row.status).toBe("active");
  });

  it("the end of an older dispatch does not touch the row of a newer one", async () => {
    let older: Events | undefined;
    __setCcRunnerForTests(
      stubRunner(async ({ events }) => {
        older ??= events;
      }),
    );
    const dispatch = () => dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient: vi.fn().mockReturnValue(true) });
    await dispatch();
    await dispatch();
    older?.onText("partial");
    older?.onTextTurnEnd({ authFailure: false, failed: true, status: "failed", stopped: true });
    await settle();
    expect(row.status).toBe("active");
  });

  it("only the status write at a turn's end has a deadline, because the next turn waits for it", async () => {
    await runTurn({ authFailure: false, failed: true, status: "failed", stopped: true });
    const writes = mockUpdateConversationFor.mock.calls.filter(([, , patch]) => patch.status).map(([, , patch, opts]) => [patch.status, opts.deadline]);
    expect(writes).toEqual([["active", undefined], ["failed", true]]);
  });

  it("a slow status write of one turn is over before the next turn makes the row active", async () => {
    let release = () => {};
    const slow = new Promise<void>((r) => {
      release = r;
    });
    const plain = mockUpdateConversationFor.getMockImplementation()!;
    mockUpdateConversationFor.mockImplementation(async (user, conversation, patch, opts) => {
      if (patch.status === "failed") await slow;
      return plain(user, conversation, patch, opts);
    });
    const writes = () => mockUpdateConversationFor.mock.calls.map((c) => c[2].status).filter(Boolean);
    await runTurn({ authFailure: false, failed: true, status: "failed", stopped: true });
    expect(writes()).toEqual(["active", "failed"]);
    __setCcRunnerForTests(stubRunner(async () => {}));
    const next = dispatchSoleurGo({ ...BASE, persona: "command_center", sendToClient: vi.fn().mockReturnValue(true) });
    // The message is saved right before the write, so the dispatch has come that far.
    const userRows = () => mockMessagesInsert.mock.calls.map(([r]) => r).filter((r) => r?.role === "user");
    await vi.waitFor(() => expect(userRows()).toHaveLength(2));
    await new Promise((r) => setTimeout(r, 20));
    expect(writes()).toEqual(["active", "failed"]);
    release();
    await next;
    expect(row.status).toBe("active");
  });
});
