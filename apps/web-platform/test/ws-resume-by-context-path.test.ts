import { describe, it, expect, vi, beforeEach } from "vitest";
import { WebSocket } from "ws";

const qualification = vi.hoisted(() => ({ enabled: false }));
vi.mock("@/server/codex-dispatch-qualification", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/codex-dispatch-qualification")>();
  return { codexDispatchQualified: () => qualification.enabled || actual.codexDispatchQualified() };
});

const mockInsert = vi.fn().mockResolvedValue({ error: null });
const mockUpdateEq = vi.fn().mockResolvedValue({ error: null });
const mockUpdate = vi.fn().mockReturnValue({ eq: mockUpdateEq });

// conversations lookup by context_path
// from().select().eq(user_id, ...).eq(context_path, ...).is(archived_at, null).order().limit().maybeSingle()
let conversationLookupResult: { data: unknown; error: unknown } = { data: null, error: null };
let messageCountResult: { count: number; error: unknown } = { count: 0, error: null };
let engineRunLookupResult: { data: unknown; error: unknown } = { data: null, error: null };

function codexRun(conversationId: string) {
  return {
    id: "run-1",
    execution_kind: "conversation",
    conversation_id: conversationId,
    workspace_id: "user-1",
    engine_id: "codex",
    auth_mode: "api-key",
    auth_mode_generation: 7,
    adapter_version: "codex-v1",
    created_at: "2026-09-27T00:00:00Z",
  };
}

const mockMaybeSingle = vi.fn(() => Promise.resolve(conversationLookupResult));
const mockCountQuery = vi.fn(() => Promise.resolve(messageCountResult));
const { mockRpc } = vi.hoisted(() => ({
  mockRpc: vi.fn(async (name: string) => name === "codex_history_transfer_acknowledged"
    ? { data: true, error: null }
    : name === "start_agent_engine_attempt"
      ? { data: { id: "attempt-1" }, error: null }
      : { data: [{ status: "ok", active_count: 1, effective_cap: 2 }], error: null }),
}));

vi.mock("@/server/codex-conversation-runtime", () => ({
  codexConversationRuntime: (userId: string) => ({
    dataClass: "synthetic",
    runtime: { userId, transport: {},
      apiKeyProvider: { mode: "api-key", acquire: vi.fn(), refresh: vi.fn(), logout: vi.fn() },
      createCodex: () => ({ start: async function* (context: { runId: string }) {
        yield { runId: context.runId, eventId: "e-1", sequence: 1, payload: { type: "status", status: "running" } };
        yield { runId: context.runId, eventId: "e-2", sequence: 2, payload: { type: "text", text: "synthetic answer" } };
        yield { runId: context.runId, eventId: "e-3", sequence: 3, payload: { type: "status", status: "completed" } };
      }, dispose: async () => undefined }),
    },
    registry: { get: () => ({ id: "codex", enabledForExistingRuns: true }), resolve: () => ({ id: "codex", enabledForExistingRuns: true }) },
    evidence: { endpoint: "https://api.openai.com/v1", allowedHosts: ["api.openai.com"], acceptedDataClasses: ["synthetic"], vendorDpaStatus: "verified", transferGeography: "scc", deletionSupport: "verified", approvalRequired: false },
  }),
}));

// Pin TC_VERSION so the mock row's tc_accepted_version stays in lockstep
// with recheckTcMidSession. Insulates this test from future TC_VERSION
// bumps.
vi.mock("@/lib/legal/tc-version", () => ({
  TC_VERSION: "1.0.0",
  TC_DOCUMENT_SHA:
    "79b2d2c00136cfcd1e61cb7ee9654aeb2b80cf21f2b2d33d1f063f10948d9300",
}));

// Shared `from(table)` dispatcher reused by both the service mock
// (legacy auth.getUser path) and the PR-C tenant mock (all tenant
// data reads).
function makeFromDispatcher(): (table: string) => unknown {
  return (table: string) => {
    if (table === "users") {
      // PR-C §2.10 (#3244): probe + repo_url SELECT terminate in
      // `.maybeSingle()`. T&C mid-session re-check (#3853 / main
      // feat-oauth-tc-consent-3205) terminates in `.single()` and
      // needs `tc_accepted_version` on the row to pass.
      const chain: {
        select: unknown;
        eq: unknown;
        maybeSingle: unknown;
        single: unknown;
      } = {
        select: vi.fn(() => chain),
        eq: vi.fn(() => chain),
        maybeSingle: vi.fn(async () => ({
          data: {
            id: "user-1",
            repo_url: mockUserRepoUrl,
            tc_accepted_version: "1.0.0",
          },
          error: null,
        })),
        single: vi.fn(async () => ({
          data: {
            id: "user-1",
            repo_url: mockUserRepoUrl,
            tc_accepted_version: "1.0.0",
          },
          error: null,
        })),
      };
      return chain;
    }
    if (table === "messages") {
      return {
        select: () => ({
          eq: () => mockCountQuery(),
        }),
      };
    }
    if (table === "user_session_state") {
      const chain = {
        select: () => chain,
        eq: () => chain,
        maybeSingle: async () => ({ data: { current_workspace_id: "user-1" }, error: null }),
      };
      return chain;
    }
    if (table === "agent_engine_runs") {
      const engineEqChain: Record<string, unknown> = {};
      engineEqChain.eq = vi.fn(() => engineEqChain);
      engineEqChain.maybeSingle = () => Promise.resolve(engineRunLookupResult);
      return {
        select: () => engineEqChain,
      };
    }
    return {
      insert: mockInsert,
      update: mockUpdate,
      select: () => {
        const tail = {
          is: () => ({
            order: () => ({
              limit: () => ({
                maybeSingle: mockMaybeSingle,
              }),
            }),
          }),
        };
        const eqChain: Record<string, unknown> = {
          eq: (...args: unknown[]) => {
            void args;
            return eqChain;
          },
          single: vi.fn().mockResolvedValue({
            // tc_accepted_version added for recheckTcMidSession
            // (feat-oauth-tc-consent-3205) which queries users on
            // every gated inbound message.
          data: {
              id: (conversationLookupResult.data as { id?: string } | null)?.id ?? "conv-1",
              status: "active",
              repo_url: mockUserRepoUrl,
              workspace_id: "user-1",
              tc_accepted_version: "1.0.0",
            },
            error: null,
          }),
          maybeSingle: mockMaybeSingle,
          ...tail,
        };
        return eqChain;
      },
    };
  };
}

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    rpc: mockRpc,
    from: makeFromDispatcher(),
    auth: {
      getUser: vi.fn().mockResolvedValue({
        data: { user: { id: "user-1" } },
        error: null,
      }),
    },
  }),
}));

vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({
    from: makeFromDispatcher(),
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

vi.mock("@sentry/nextjs", () => ({ captureException: vi.fn() }));
vi.mock("./error-sanitizer", () => ({ sanitizeErrorForClient: (err: Error) => err.message }));
vi.mock("./logger", () => ({
  createChildLogger: () => ({ info: vi.fn(), debug: vi.fn(), warn: vi.fn(), error: vi.fn() }),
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

// getCurrentRepoUrl is read before the context_path lookup so the query
// can scope by (user_id, repo_url, context_path). Tests default to a
// connected repo; null simulates the disconnected state.
let mockUserRepoUrl: string | null = "https://github.com/acme/repo";
vi.mock("@/server/current-repo-url", () => ({
  getCurrentRepoUrl: () => Promise.resolve(mockUserRepoUrl),
  readCurrentRepoUrlResult: async () => ({ url: mockUserRepoUrl, degraded: false }),
}));

import { handleMessage, sessions, type ClientSession } from "@/server/ws-handler";
import { setUserWorkspace } from "@/server/agent-session-registry";
import { getCcStartSessionRateLimiter } from "@/server/cc-dispatcher";
import { sendUserMessage } from "@/server/agent-runner";

function createMockSession(): { session: ClientSession; sent: any[] } {
  const sent: any[] = [];
  const ws = {
    readyState: WebSocket.OPEN,
    send: (data: string) => sent.push(JSON.parse(data)),
    ping: vi.fn(),
    close: vi.fn(),
  } as unknown as WebSocket;
  const session: ClientSession = { ws, lastActivity: Date.now() };
  return { session, sent };
}

describe("start_session resumeByContextPath", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    qualification.enabled = false;
    vi.spyOn(getCcStartSessionRateLimiter(), "check").mockReturnValue({ allowed: true });
    sessions.clear();
    conversationLookupResult = { data: null, error: null };
    messageCountResult = { count: 0, error: null };
    engineRunLookupResult = { data: null, error: null };
    // Fall-through-to-pending paths reach the slot acquire, which resolves
    // getUserWorkspace(userId) (set at session-open in prod) and fails loud if
    // absent — mig 093 passes it as the slot's NOT NULL workspace_id.
    setUserWorkspace("user-1", "user-1");
  });

  it("resumes existing conversation when context_path row is found", async () => {
    conversationLookupResult = {
      data: {
        id: "existing-conv-123",
        last_active: "2026-04-15T10:00:00Z",
        context_path: "knowledge-base/product/roadmap.md",
        engine_binding_state: "legacy",
      },
      error: null,
    };
    messageCountResult = { count: 7, error: null };

    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        context: { path: "knowledge-base/product/roadmap.md", type: "kb-viewer" },
        resumeByContextPath: "knowledge-base/product/roadmap.md",
      }),
    );

    const resumed = sent.find((m) => m.type === "session_resumed");
    expect(resumed).toBeTruthy();
    expect(resumed.conversationId).toBe("existing-conv-123");
    expect(resumed.resumedFromTimestamp).toBe("2026-04-15T10:00:00Z");
    expect(resumed.messageCount).toBe(7);
    expect(session.conversationId).toBe("existing-conv-123");
    expect(session.pending).toBeUndefined();
    expect(mockInsert).not.toHaveBeenCalled();
  });

  it("resumes a Codex-bound context-path conversation without changing its binding", async () => {
    conversationLookupResult = {
      data: {
        id: "existing-conv-123",
        last_active: "2026-04-15T10:00:00Z",
        context_path: "knowledge-base/product/roadmap.md",
        workspace_id: "user-1",
      },
      error: null,
    };
    engineRunLookupResult = {
      data: codexRun("existing-conv-123"),
      error: null,
    };
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({
      type: "start_session",
      context: { path: "knowledge-base/product/roadmap.md", type: "kb-viewer" },
      resumeByContextPath: "knowledge-base/product/roadmap.md",
    }));

    expect(session.conversationId).toBe("existing-conv-123");
    expect(sent.some((m) => m.type === "session_resumed")).toBe(true);
    expect(sent.some((m) => m.type === "error")).toBe(false);
    expect(mockInsert).not.toHaveBeenCalled();
  });

  it.each(["pending", "bound"])("does not resume a %s context-path conversation with no run", async (state) => {
    conversationLookupResult = {
      data: {
        id: "existing-conv-123",
        last_active: "2026-04-15T10:00:00Z",
        context_path: "knowledge-base/product/roadmap.md",
        engine_binding_state: state,
      },
      error: null,
    };
    engineRunLookupResult = { data: null, error: null };
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({
      type: "start_session",
      context: { path: "knowledge-base/product/roadmap.md", type: "kb-viewer" },
      resumeByContextPath: "knowledge-base/product/roadmap.md",
    }));

    expect(session.conversationId).toBeUndefined();
    expect(sent.some((m) => m.type === "session_resumed")).toBe(false);
    expect(sent.some((m) => m.type === "error")).toBe(true);
  });

  it("uses the existing Codex binding after a context-path create collision", async () => {
    qualification.enabled = true;
    conversationLookupResult = {
      data: {
        id: "existing-conv-123",
        last_active: "2026-04-15T10:00:00Z",
        context_path: "knowledge-base/product/roadmap.md",
        workspace_id: "user-1",
      },
      error: null,
    };
    mockMaybeSingle.mockResolvedValueOnce({ data: null, error: null });
    mockInsert.mockResolvedValueOnce({
      error: { code: "23505", constraint: "conversations_context_path_user_uniq", message: "duplicate" },
    });
    engineRunLookupResult = {
      data: codexRun("existing-conv-123"),
      error: null,
    };
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({
      type: "start_session",
      context: { path: "knowledge-base/product/roadmap.md", type: "kb-viewer" },
      resumeByContextPath: "knowledge-base/product/roadmap.md",
    }));
    expect(session.pending).toBeDefined();
    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "synthetic hello" }));

    expect(mockInsert).toHaveBeenCalledOnce();
    expect(session.conversationId).toBe("existing-conv-123");
    expect(sendUserMessage).not.toHaveBeenCalled();
    expect(sent.some((m) => m.type === "error")).toBe(false);
    expect(mockRpc).toHaveBeenCalledWith("append_agent_engine_lifecycle_event", expect.objectContaining({
      p_run_id: "run-1",
    }));
    expect(sent.some((m) => m.type === "stream")).toBe(true);
  });

  it("falls through to pending creation when no existing row found", async () => {
    conversationLookupResult = { data: null, error: null };

    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        context: { path: "knowledge-base/new-doc.md", type: "kb-viewer" },
        resumeByContextPath: "knowledge-base/new-doc.md",
      }),
    );

    const started = sent.find((m) => m.type === "session_started");
    expect(started).toBeTruthy();
    expect(session.pending?.id).toBe(started.conversationId);
    expect(session.pending?.contextPath).toBe("knowledge-base/new-doc.md");
    expect(session.conversationId).toBeUndefined();
    expect(mockInsert).not.toHaveBeenCalled();
  });

  it("rejects non-string resumeByContextPath (review #2381)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        resumeByContextPath: { path: "knowledge-base/x.md" },
      }),
    );

    const err = sent.find((m) => m.type === "error");
    expect(err).toBeTruthy();
    expect(err.message).toMatch(/invalid/i);
    expect(session.pending).toBeUndefined();
    expect(mockMaybeSingle).not.toHaveBeenCalled();
  });

  it("rejects resumeByContextPath > 512 chars (review #2381)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    const long = "knowledge-base/" + "a".repeat(600);
    await handleMessage(
      "user-1",
      JSON.stringify({ type: "start_session", resumeByContextPath: long }),
    );

    const err = sent.find((m) => m.type === "error");
    expect(err).toBeTruthy();
    expect(mockMaybeSingle).not.toHaveBeenCalled();
  });

  it("rejects resumeByContextPath without knowledge-base/ prefix (review #2381)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        resumeByContextPath: "/etc/passwd",
      }),
    );

    const err = sent.find((m) => m.type === "error");
    expect(err).toBeTruthy();
    expect(mockMaybeSingle).not.toHaveBeenCalled();
  });

  it("rejects resumeByContextPath with disallowed characters (review #2381)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        resumeByContextPath: "knowledge-base/x; DROP TABLE conversations;",
      }),
    );

    const err = sent.find((m) => m.type === "error");
    expect(err).toBeTruthy();
    expect(mockMaybeSingle).not.toHaveBeenCalled();
  });

  it("accepts resumeByContextPath with spaces and unicode (review #2412)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        resumeByContextPath: "knowledge-base/overview/Au Chat Pôtan - Pitch Projet.pdf",
      }),
    );

    // Should NOT get an error — path is valid
    const err = sent.find((m) => m.type === "error" && /invalid resumeByContextPath/i.test(m.message));
    expect(err).toBeUndefined();
  });

  it("rejects resumeByContextPath with path traversal (review #2412)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        resumeByContextPath: "knowledge-base/../../../etc/passwd",
      }),
    );

    const err = sent.find((m) => m.type === "error");
    expect(err).toBeTruthy();
    expect(mockMaybeSingle).not.toHaveBeenCalled();
  });

  it("rejects resumeByContextPath with dotfile (review #2412)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({
        type: "start_session",
        resumeByContextPath: "knowledge-base/.env",
      }),
    );

    const err = sent.find((m) => m.type === "error");
    expect(err).toBeTruthy();
    expect(mockMaybeSingle).not.toHaveBeenCalled();
  });

  it("start_session without resumeByContextPath behaves as before (pending)", async () => {
    const { session, sent } = createMockSession();
    sessions.set("user-1", session);

    await handleMessage(
      "user-1",
      JSON.stringify({ type: "start_session" }),
    );

    const started = sent.find((m) => m.type === "session_started");
    expect(started).toBeTruthy();
    expect(session.pending?.id).toBeTruthy();
    expect(session.pending?.contextPath).toBeUndefined();
  });
});
