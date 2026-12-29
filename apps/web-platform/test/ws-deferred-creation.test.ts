import { describe, it, expect, vi, beforeEach } from "vitest";
import { WebSocket } from "ws";

const qualification = vi.hoisted(() => ({ enabled: false }));
vi.mock("@/server/codex-dispatch-qualification", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/codex-dispatch-qualification")>();
  return { codexDispatchQualified: () => qualification.enabled || actual.codexDispatchQualified() };
});

// Track Supabase calls
const mockInsert = vi.fn().mockResolvedValue({ error: null });
const mockUpdateEq = vi.fn().mockResolvedValue({ error: null });
const mockUpdate = vi.fn().mockReturnValue({ eq: mockUpdateEq });
const mockSelectSingle = vi.fn().mockResolvedValue({
  data: { id: "conv-1", status: "active", workspace_id: "ws-mock-workspace-1", repo_url: "https://github.com/acme/repo" },
  error: null,
});
// Lazy-evaluated `users.repo_url` lets individual tests simulate a
// disconnected user (repo_url=null) to exercise the abort path.
let mockUserRepoUrl: string | null = "https://github.com/acme/repo";
let mockResolvedEngineConversationId: string | null = null;

const { mockRpc, mockEngine, mockStartAttemptError, mockDispatchSoleurGo } = vi.hoisted(() => ({
  mockEngine: { id: "claude-code" },
  mockStartAttemptError: { message: null as string | null },
  mockDispatchSoleurGo: vi.fn().mockResolvedValue(undefined),
  mockRpc: vi.fn((name: string, args?: Record<string, unknown>) => Promise.resolve(
    name === "bind_agent_engine_run"
      ? {
          data: {
            // The RPC returns the agent_engine_runs row itself (RETURNING *). Its `binding` column exists since
            // migration 210 and is null for a Claude run.
            id: "engine-run-1",
            workspace_id: String(args?.p_workspace_id ?? "ws-mock-workspace-1"),
            execution_kind: "conversation",
            conversation_id: String(args?.p_conversation_id ?? "conv-1"),
            engine_id: mockEngine.id,
            auth_mode: "managed",
            auth_mode_generation: 0,
            adapter_version: mockEngine.id === "codex" ? "codex-v1" : "claude-code-v1",
            created_at: "2026-09-30T00:00:00Z",
            binding: null,
          },
          error: null,
        }
      : name === "start_agent_engine_attempt"
        ? mockStartAttemptError.message
          ? { data: null, error: { message: mockStartAttemptError.message } }
          : { data: { id: "attempt-1" }, error: null }
      : name === "codex_history_transfer_acknowledged"
        ? { data: true, error: null }
      : {
          data: [{ status: "ok", active_count: 1, effective_cap: 2 }],
          error: null,
        },
  )),
}));

// Pin TC_VERSION so the mock row's tc_accepted_version stays in lockstep
// with recheckTcMidSession. Insulates this test from future TC_VERSION
// bumps (the bump PR would otherwise need to touch unrelated WS tests).
vi.mock("@/lib/legal/tc-version", () => ({
  TC_VERSION: "1.0.0",
  TC_DOCUMENT_SHA:
    "79b2d2c00136cfcd1e61cb7ee9654aeb2b80cf21f2b2d33d1f063f10948d9300",
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    from: (table: string) => {
      if (table === "users") {
        // `users` reads go through .select().eq().maybeSingle() to fetch
        // repo_url so conversation inserts can be scoped to the current repo.
        // Return shape is evaluated at call time so individual tests can
        // simulate the disconnected state via `mockUserRepoUrl = null`.
        //
        // NOT migrated to `test/mocks/supabase-query-builder.ts`: this
        // inline `chain` is a predicate-aware recursive mock that
        // `start_session` tests rely on for `.eq()` predicate inspection.
        // The shared `buildSupabaseQueryBuilder` serves non-predicate-aware
        // cases. See plan
        // `2026-04-22-refactor-drain-web-platform-code-review-2775-2776-2777-plan.md`
        // §Non-Goals / R5 for the deliberate carve-out.
        const chain = {
          select: vi.fn(() => chain),
          eq: vi.fn(() => chain),
          maybeSingle: vi.fn(async () => ({
            data: { repo_url: mockUserRepoUrl },
            error: null,
          })),
          // recheckTcMidSession (feat-oauth-tc-consent-3205) reads
          // tc_accepted_version via .single() on every gated inbound
          // message. Return the current TC_VERSION so the mid-session
          // re-check passes; tests that want to exercise the close
          // branch override .single via mockReturnValueOnce.
          single: vi.fn(async () => ({
            data: { tc_accepted_version: "1.0.0", repo_url: mockUserRepoUrl },
            error: null,
          })),
        };
        return chain;
      }
      if (table === "agent_engine_runs") {
        const chain = {
          select: vi.fn(() => chain),
          eq: vi.fn(() => chain),
          maybeSingle: vi.fn(async () => ({
            data: {
              id: "run-codex-1",
              workspace_id: "ws-mock-workspace-1",
              execution_kind: "conversation",
              conversation_id: mockResolvedEngineConversationId ?? String(mockInsert.mock.calls.at(-1)?.[0]?.id ?? "conv-1"),
              engine_id: mockEngine.id,
              auth_mode: "api-key",
              auth_mode_generation: 7,
              adapter_version: mockEngine.id === "codex" ? "codex-v1" : "claude-code-v1",
              created_at: new Date().toISOString(),
            },
            error: null,
          })),
        };
        return chain;
      }
      const convChain: Record<string, unknown> = {
        insert: mockInsert,
        update: mockUpdate,
      };
      const eqChain: Record<string, unknown> = {};
      eqChain.eq = vi.fn(() => eqChain);
      eqChain.is = vi.fn(() => eqChain);
      eqChain.order = vi.fn(() => eqChain);
      eqChain.limit = vi.fn(() => eqChain);
      eqChain.maybeSingle = mockSelectSingle;
      eqChain.single = mockSelectSingle;
      convChain.select = vi.fn(() => eqChain);
      return convChain;
    },
    auth: {
      getUser: vi.fn().mockResolvedValue({
        data: { user: { id: "user-1" } },
        error: null,
      }),
    },
    rpc: mockRpc,
  }),
}));

// PR-C §2.10 (#3244): ws-handler now mints tenant clients via
// `getFreshTenantClient`. Reuse the same dispatcher shape from the
// service mock — `users` chain serves both `repo_url` reads and the
// auth-probe (`.maybeSingle()` returns non-error).
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({
    from: (table: string) => {
      if (table === "users") {
        const chain: { select: unknown; eq: unknown; maybeSingle: unknown } = {
          select: vi.fn(() => chain),
          eq: vi.fn(() => chain),
          maybeSingle: vi.fn(async () => ({
            data: { id: "user-1", repo_url: mockUserRepoUrl },
            error: null,
          })),
        };
        return chain;
      }
      if (table === "workspaces") {
        // ADR-044 read-cutover: getCurrentRepoUrl reads workspaces.repo_url.
        const chain: { select: unknown; eq: unknown; maybeSingle: unknown } = {
          select: vi.fn(() => chain),
          eq: vi.fn(() => chain),
          maybeSingle: vi.fn(async () => ({
            data: { repo_url: mockUserRepoUrl },
            error: null,
          })),
        };
        return chain;
      }
      if (table === "user_session_state") {
        // Ordinary fixtures use the solo fallback. Codex admission reads the active row.
        const chain: { select: unknown; eq: unknown; maybeSingle: unknown } = {
          select: vi.fn(() => chain),
          eq: vi.fn(() => chain),
          maybeSingle: vi.fn(async () => ({
            data: { current_workspace_id: qualification.enabled ? "ws-mock-workspace-1" : null },
            error: null,
          })),
        };
        return chain;
      }
      if (table === "agent_engine_runs") {
        const chain = {
          select: vi.fn(() => chain),
          eq: vi.fn(() => chain),
          maybeSingle: vi.fn(async () => ({
            data: {
              id: "run-codex-1",
              workspace_id: "ws-mock-workspace-1",
              execution_kind: "conversation",
              conversation_id: mockResolvedEngineConversationId ?? String(mockInsert.mock.calls.at(-1)?.[0]?.id ?? "conv-1"),
              engine_id: mockEngine.id,
              auth_mode: "api-key",
              auth_mode_generation: 7,
              adapter_version: mockEngine.id === "codex" ? "codex-v1" : "claude-code-v1",
              created_at: new Date().toISOString(),
            },
            error: null,
          })),
        };
        return chain;
      }
      const convChain: Record<string, unknown> = {
        insert: mockInsert,
        update: mockUpdate,
      };
      const eqChain: Record<string, unknown> = {};
      eqChain.eq = vi.fn(() => eqChain);
      eqChain.is = vi.fn(() => eqChain);
      eqChain.order = vi.fn(() => eqChain);
      eqChain.limit = vi.fn(() => eqChain);
      eqChain.maybeSingle = mockSelectSingle;
      eqChain.single = mockSelectSingle;
      convChain.select = vi.fn(() => eqChain);
      return convChain;
    },
    rpc: mockRpc,
  })),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));

vi.mock("@/server/agent-runner", () => ({
  startAgentSession: vi.fn().mockResolvedValue(undefined),
  sendUserMessage: vi.fn().mockResolvedValue(undefined),
  resolveReviewGate: vi.fn().mockResolvedValue(undefined),
  abortSession: vi.fn(),
}));

vi.mock("@/server/cc-dispatcher", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/cc-dispatcher")>();
  return {
    ...actual,
    dispatchSoleurGo: mockDispatchSoleurGo,
    hasActiveCcQuery: () => false,
    resolveConciergeDocumentContext: async () => ({}),
  };
});

vi.mock("@sentry/nextjs", () => ({
  captureException: vi.fn(),
  addBreadcrumb: vi.fn(),
}));

vi.mock("@/server/codex-conversation-runtime", () => ({
  codexConversationRuntime: (userId: string) => ({
    dataClass: "synthetic",
    runtime: {
      userId,
      transport: {},
      apiKeyProvider: { mode: "api-key", acquire: vi.fn(), refresh: vi.fn(), logout: vi.fn() },
      createCodex: () => ({
        start: async function* (context: { runId: string }) {
          yield { runId: context.runId, eventId: "e-1", sequence: 1, payload: { type: "status", status: "running" } };
          yield { runId: context.runId, eventId: "e-2", sequence: 2, payload: { type: "text", text: "Synthetic answer" } };
          yield { runId: context.runId, eventId: "e-3", sequence: 3, payload: { type: "status", status: "completed" } };
        },
        dispose: async () => undefined,
      }),
    },
    registry: {
      get: () => ({ id: "codex", enabledForExistingRuns: true }),
      resolve: () => ({ id: "codex", enabledForExistingRuns: true }),
    },
    evidence: {
      endpoint: "https://api.openai.com/v1", allowedHosts: ["api.openai.com"],
      acceptedDataClasses: ["synthetic"], vendorDpaStatus: "verified",
      transferGeography: "scc", deletionSupport: "verified", approvalRequired: false,
    },
  }),
}));

vi.mock("./error-sanitizer", () => ({
  sanitizeErrorForClient: (err: Error) => err.message,
}));

vi.mock("./logger", () => ({
  createChildLogger: () => ({
    info: vi.fn(),
    debug: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
  }),
}));

vi.mock("./rate-limiter", () => ({
  connectionThrottle: { isAllowed: () => true },
  sessionThrottle: { isAllowed: () => true },
  pendingConnections: { add: () => true, remove: () => {}, get: () => 0 },
  extractClientIp: () => "127.0.0.1",
  logRateLimitRejection: vi.fn(),
}));

vi.mock("./context-validation", () => ({
  validateConversationContext: (ctx: unknown) => ctx,
}));

vi.mock("@/server/agent-session-registry", async (importOriginal) => {
  const actual = await importOriginal<Record<string, unknown>>();
  return {
    ...actual,
    getUserWorkspace: vi.fn(() => "ws-mock-workspace-1"),
    // AC4 (#5240): consumers now resolve the workspace binding durably via
    // resolveUserWorkspaceBinding (Map → DB rehydrate) rather than reading the
    // raw Map. Stub it to the fixed workspace so the deferred-creation flow
    // under test is decoupled from workspace resolution (covered by
    // durable-workspace-binding-resolver.test.ts).
    resolveUserWorkspaceBinding: vi.fn(async () => "ws-mock-workspace-1"),
  };
});

import { captureException } from "@sentry/nextjs";
import { handleMessage, sessions, type ClientSession } from "@/server/ws-handler";

/** Create a fake WS that captures sent messages. */
function createMockSession(): { session: ClientSession; sent: unknown[] } {
  const sent: unknown[] = [];
  const ws = {
    readyState: WebSocket.OPEN,
    send: (data: string) => sent.push(JSON.parse(data)),
    ping: vi.fn(),
    close: vi.fn(),
  } as unknown as WebSocket;
  const session: ClientSession = { ws, lastActivity: Date.now() };
  return { session, sent };
}

describe("deferred conversation creation", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    qualification.enabled = false;
    sessions.clear();
    mockStartAttemptError.message = null;
    mockUserRepoUrl = "https://github.com/acme/repo";
    mockResolvedEngineConversationId = null;
    mockEngine.id = "claude-code";
    mockSelectSingle.mockImplementation(async () => ({
      data: {
        id: String(mockInsert.mock.calls.at(-1)?.[0]?.id ?? "conv-1"),
        status: "active", workspace_id: "ws-mock-workspace-1", repo_url: mockUserRepoUrl,
      },
      error: null,
    }));
  });

  it("start_session does not insert a conversation row", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "start_session" }));

    // No insert should have been called — conversation deferred
    expect(mockInsert).not.toHaveBeenCalled();

    // session_started should be sent with a pending UUID
    const started = sent.find((m: any) => m.type === "session_started") as any;
    expect(started).toBeTruthy();
    expect(started.conversationId).toBeTruthy();

    // Session should have pending state, not conversationId
    expect(session.pending?.id).toBe(started.conversationId);
    expect(session.conversationId).toBeUndefined();
  });

  it("first chat message with real content creates the conversation", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    // Step 1: start_session (deferred)
    await handleMessage("user-1", JSON.stringify({ type: "start_session", leaderId: "cto" }));
    const started = sent.find((m: any) => m.type === "session_started") as any;
    expect(session.pending?.id).toBe(started.conversationId);

    // Step 2: send chat with real content
    await handleMessage("user-1", JSON.stringify({
      type: "chat",
      content: "Set up Stripe webhooks",
    }));

    // Now a conversation should have been inserted
    expect(mockInsert).toHaveBeenCalled();
    // Session should transition from pending to active
    expect(session.conversationId).toBe(started.conversationId);
    expect(session.pending?.id).toBeUndefined();
    expect(mockDispatchSoleurGo).toHaveBeenCalledWith(expect.objectContaining({
      userId: "user-1",
      conversationId: started.conversationId,
      userMessage: "Set up Stripe webhooks",
      currentRouting: { kind: "soleur_go_pending" },
      sessionId: null,
    }));
    expect((await import("@/server/agent-runner")).sendUserMessage).not.toHaveBeenCalled();
    expect(sent).not.toContainEqual(expect.objectContaining({ type: "error" }));
  });

  it("routes a Codex-bound first turn without invoking the Claude runner", async () => {
    qualification.enabled = true;
    mockEngine.id = "codex";
    const clientTurnId = "c5aefeb4-6362-448c-90eb-7989df852f1a";
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "start_session" }));
    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "Synthetic first turn", clientTurnId }));

    expect(session.conversationId).toBeTruthy();
    expect(sent.filter((message: any) => message.type === "error")).toEqual([]);
    expect((await import("@/server/agent-runner")).sendUserMessage).not.toHaveBeenCalled();
    expect(mockDispatchSoleurGo).not.toHaveBeenCalled();
    expect(mockRpc).toHaveBeenCalledWith("codex_history_transfer_acknowledged", {
      p_conversation_id: session.conversationId,
      p_auth_mode_generation: 7,
    });
    expect(mockRpc).toHaveBeenCalledWith("append_agent_engine_lifecycle_event", expect.objectContaining({
      p_run_id: expect.any(String),
    }));
    expect(mockRpc).toHaveBeenCalledWith("start_agent_engine_attempt", expect.objectContaining({
      p_attempt_key: clientTurnId,
      p_expected_auth_mode: "api-key",
      p_expected_generation: 7,
    }));
    expect(sent.some((message: any) => message.type === "stream")).toBe(true);
  });

  it("addresses a held Codex response to the pending ID after a context collision", async () => {
    mockEngine.id = "codex";
    const { session, sent } = createMockSession();
    const pendingId = "pending-synthetic-conversation";
    mockResolvedEngineConversationId = "existing-synthetic-conversation";
    session.pending = { id: pendingId, contextPath: "synthetic.md" };
    sessions.set("user-1", session);
    mockInsert.mockResolvedValueOnce({ error: { code: "23505", constraint: "conversations_context_path_user_uniq" } });
    mockSelectSingle.mockResolvedValue({ data: { id: "existing-synthetic-conversation", workspace_id: "ws-mock-workspace-1", context_path: "synthetic.md", active_workflow: null, engine_binding_state: "bound" }, error: null });
    const clientTurnId = "c5aefeb4-6362-448c-90eb-7989df852f1a";
    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "Copyable synthetic draft", clientTurnId }));
    expect(sent).toContainEqual(expect.objectContaining({ type: "error", errorCode: "codex_dispatch_unavailable", conversationId: pendingId, clientTurnId }));
    expect(mockRpc).not.toHaveBeenCalledWith("start_agent_engine_attempt", expect.anything());
    expect((await import("@/server/agent-runner")).sendUserMessage).not.toHaveBeenCalled();
  });

  it("does not bind or dispatch a first-turn Codex message when conversation creation resolves after close", async () => {
    mockEngine.id = "codex";
    const { session } = createMockSession();
    sessions.set("user-1", session);
    await handleMessage("user-1", JSON.stringify({ type: "start_session" }));

    let resolveInsert: ((value: { error: null }) => void) | undefined;
    mockInsert.mockImplementationOnce(() => new Promise((resolve) => {
      resolveInsert = resolve;
    }));
    const firstTurn = handleMessage("user-1", JSON.stringify({
      type: "chat", content: "Synthetic first turn", clientTurnId: "held-first-turn",
    }));
    await vi.waitFor(() => expect(resolveInsert).toBeTypeOf("function"));

    await handleMessage("user-1", JSON.stringify({ type: "close_conversation" }));
    resolveInsert?.({ error: null });
    await firstTurn;

    expect(session.conversationId).toBeUndefined();
    expect(mockRpc).not.toHaveBeenCalledWith("bind_agent_engine_run", expect.anything());
    expect(mockRpc).not.toHaveBeenCalledWith("start_agent_engine_attempt", expect.anything());
    expect((await import("@/server/agent-runner")).sendUserMessage).not.toHaveBeenCalled();
  });

  it("routes a Codex-bound continuation without invoking the Claude runner", async () => {
    qualification.enabled = true;
    mockEngine.id = "codex";
    const clientTurnId = "18b2fe21-52aa-4fd3-96ba-7f17b3fc195e";
    const { session, sent } = createMockSession();
    session.conversationId = "conv-1";
    session.routing = { kind: "legacy" };
    session.contextPath = null;
    session.sessionId = null;
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "Synthetic second turn", clientTurnId }));

    expect(sent.filter((message: any) => message.type === "error")).toEqual([]);
    expect((await import("@/server/agent-runner")).sendUserMessage).not.toHaveBeenCalled();
    expect(mockDispatchSoleurGo).not.toHaveBeenCalled();
    expect(mockRpc).toHaveBeenCalledWith("codex_history_transfer_acknowledged", {
      p_conversation_id: "conv-1",
      p_auth_mode_generation: 7,
    });
    expect(mockRpc).toHaveBeenCalledWith("append_agent_engine_lifecycle_event", expect.objectContaining({
      p_run_id: "run-codex-1",
    }));
    expect(mockRpc).toHaveBeenCalledWith("start_agent_engine_attempt", expect.objectContaining({
      p_attempt_key: clientTurnId,
      p_expected_auth_mode: "api-key",
      p_expected_generation: 7,
    }));
    expect(sent.some((message: any) => message.type === "stream")).toBe(true);
  });

  it("does not stream a Codex turn when the persisted auth generation changed", async () => {
    qualification.enabled = true;
    mockEngine.id = "codex";
    mockStartAttemptError.message = "auth mode generation changed";
    const clientTurnId = "3e8af712-5aa3-4a68-b741-0758c9e8ee8e";
    const { session, sent } = createMockSession();
    session.conversationId = "conv-1";
    session.routing = { kind: "legacy" };
    session.contextPath = null;
    session.sessionId = null;
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "Stale generation", clientTurnId }));

    expect(mockRpc).toHaveBeenCalledWith("start_agent_engine_attempt", expect.objectContaining({
      p_attempt_key: clientTurnId,
      p_expected_auth_mode: "api-key",
      p_expected_generation: 7,
    }));
    expect(sent.some((message: any) => message.type === "error")).toBe(true);
    expect(sent.some((message: any) => message.type === "stream")).toBe(false);
    expect((await import("@/server/agent-runner")).sendUserMessage).not.toHaveBeenCalled();
  });

  it("refuses a new chat whose workspace default has no WebSocket dispatcher", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);
    await handleMessage("user-1", JSON.stringify({ type: "start_session" }));
    mockEngine.id = "opencode";

    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "Set up Stripe webhooks" }));

    expect(mockRpc).toHaveBeenCalledWith("bind_agent_engine_run", expect.anything());
    expect(sent.some((m: any) => m.type === "error")).toBe(true);
    // The logger may also mirror the same error with separate Sentry tags.
    const direct = vi.mocked(captureException).mock.calls.filter((args) => args.length === 1);
    expect(direct).toEqual([[expect.objectContaining({ code: "engine_dispatch_required" })]]);
    expect(session.conversationId).toBeUndefined();
    expect(mockDispatchSoleurGo).not.toHaveBeenCalled();
    expect((await import("@/server/agent-runner")).sendUserMessage).not.toHaveBeenCalled();
    expect(mockRpc).not.toHaveBeenCalledWith("start_agent_engine_attempt", expect.anything());
  });

  it("chat with only @-mention does not create conversation", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({
      type: "start_session",
      leaderId: "cto",
    }));

    await handleMessage("user-1", JSON.stringify({
      type: "chat",
      content: "@cto",
    }));

    expect(mockInsert).not.toHaveBeenCalled();
    const errorMsg = sent.find((m: any) => m.type === "error") as any;
    expect(errorMsg).toBeTruthy();
    expect(errorMsg.message).toContain("@-mention");
  });

  it("chat after disconnect (users.repo_url=null) aborts without inserting", async () => {
    // Plan risk R-D: user disconnects between start_session and their
    // first real chat message. createConversation must abort rather than
    // orphan a row stamped with a stale repo_url (or no repo_url at all).
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    // Connected for start_session; disconnected before the chat arrives.
    mockUserRepoUrl = "https://github.com/acme/repo";
    await handleMessage("user-1", JSON.stringify({ type: "start_session" }));

    mockUserRepoUrl = null;
    await handleMessage(
      "user-1",
      JSON.stringify({ type: "chat", content: "First message" }),
    );

    // No conversation row inserted.
    expect(mockInsert).not.toHaveBeenCalled();
    // An error was surfaced to the client.
    const errorMsg = sent.find((m: any) => m.type === "error") as any;
    expect(errorMsg).toBeTruthy();
    // Pending state retained so a reconnect could retry (or the client
    // can close cleanly).
    expect(session.conversationId).toBeUndefined();
  });

  it("close_conversation with pending state cleans up without DB update", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "start_session" }));
    expect(session.pending?.id).toBeTruthy();

    await handleMessage("user-1", JSON.stringify({ type: "close_conversation" }));

    // No DB update — conversation was never created
    expect(mockUpdate).not.toHaveBeenCalled();
    // Pending state cleaned up
    expect(session.pending?.id).toBeUndefined();
    // session_ended should be sent
    const ended = sent.find((m: any) => m.type === "session_ended") as any;
    expect(ended).toBeTruthy();
  });
});
