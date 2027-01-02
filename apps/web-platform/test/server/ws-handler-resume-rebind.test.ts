/**
 * FR1 (#5240) — verified deterministic workspace rebind on resume.
 *
 * On `resume_session`, the agent cwd is resolved by
 * `resolveActiveWorkspacePath` → `resolveCurrentWorkspaceId`, which reads
 * `user_session_state.current_workspace_id` (falling back to the solo
 * userId). Nobody re-aligns that field with the conversation on resume, so
 * a reconnect resolves the stale (solo) workspace. FR1 writes
 * `current_workspace_id = conversations.workspace_id` via the existing
 * `set_current_workspace_id` switch (mirrors the `set_current_workspace_id` call after accept in `accept-invite/route.ts`).
 *
 * This is a deterministic unit test: it spies the tenant client's `.rpc`
 * call and asserts the switch fires with the conversation's workspace_id.
 * It does NOT assert via the in-memory `userWorkspaces` map (R1) — the cwd
 * resolver never reads it.
 */
import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";

import { TC_VERSION } from "@/lib/legal/tc-version";

const REPO_URL = "https://github.com/acme/repo.git";
const CONV_ID = "conv-resume-1";
// Valid UUID: production `conversations.workspace_id` is a NOT-NULL UUID FK
// (migration 059). `workspacePathForWorkspaceId` (called by the #5275 restore
// hook on resume) validates the format, so the fixture must be a real UUID —
// a `team` workspace whose id differs from USER_ID (cross-user shared tree).
const WORKSPACE_ID = "a1b2c3d4-0000-4000-8000-000000000123";
const USER_ID = "user-resume-A";

const { rpcSpy, singleSpy, engineRunSpy, workspaceStateSpy, qualification } = vi.hoisted(() => ({
  rpcSpy: vi.fn(
    async (name?: string): Promise<{
      data?: { id: string };
      error: { code: string; message: string } | null;
    }> => name === "start_agent_engine_attempt"
      ? { data: { id: "attempt-1" }, error: null } : { error: null },
  ),
  singleSpy: vi.fn(async () => ({
    data: {
      id: "conv-resume-1",
      status: "active",
      repo_url: "https://github.com/acme/repo.git",
      workspace_id: "a1b2c3d4-0000-4000-8000-000000000123",
      engine_binding_state: "legacy",
    },
    error: null,
  })),
  engineRunSpy: vi.fn(async (): Promise<{ data: Record<string, unknown> | null; error: null }> => ({ data: null, error: null })),
  workspaceStateSpy: vi.fn(async (): Promise<{ data: { current_workspace_id: string } | null; error: null }> => (
    { data: null, error: null }
  )),
  qualification: { syntheticDispatch: false },
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    rpc: rpcSpy,
    from: (table: string) => {
      const chain: Record<string, unknown> = {};
      chain.select = () => chain;
      chain.eq = () => chain;
      chain.maybeSingle = table === "agent_engine_runs" ? engineRunSpy : singleSpy;
      return chain;
    },
  }),
}));

vi.mock("@/server/codex-conversation-runtime", () => ({
  codexConversationRuntime: (userId: string) => ({
    dataClass: "synthetic",
    runtime: {
      userId, transport: {},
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

vi.mock("@/server/current-repo-url", () => ({
  getCurrentRepoUrl: vi.fn(async () => REPO_URL),
  readCurrentRepoUrlResult: vi.fn(async () => ({ url: REPO_URL, degraded: false })),
}));

vi.mock("@/server/codex-dispatch-qualification", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/codex-dispatch-qualification")>();
  return {
    codexDispatchQualified: () => qualification.syntheticDispatch || actual.codexDispatchQualified(),
  };
});

// #5275 — this suite covers the FR1 rebind, not the in-flight restore. Stub the
// restore helper so no real `git` subprocess runs against a synthetic workspace
// path; the restore-refused / restored branches have their own unit coverage in
// test/inflight-checkpoint.test.ts.
vi.mock("@/server/inflight-checkpoint", () => ({
  restoreInflightCheckpoint: vi.fn(async () => ({
    restored: false,
    reason: "no-checkpoint" as const,
  })),
  CHECKPOINT_REFUSED_MESSAGE: "stubbed-refused-message",
}));

vi.mock("@/lib/supabase/tenant", () => {
  class RuntimeAuthError extends Error {
    cause: string;
    constructor(message: string, cause = "unknown") {
      super(message);
      this.cause = cause;
    }
  }
  // Recursive-by-default chain: every builder method returns the same chain, so
  // both the conversation read (`.select().eq().eq().single()`) AND the #5275
  // sibling-slot probe (`.select().eq().neq().gte()`, awaited directly) resolve.
  // `.single()` yields the conversation row; awaiting the chain yields an empty
  // slot set (no live sibling).
  const makeChain = (table: string) => {
    const chain: Record<string, unknown> = {};
    for (const m of ["select", "eq", "neq", "gte", "lte", "order", "limit"]) {
      chain[m] = () => chain;
    }
    chain.single = singleSpy;
    chain.maybeSingle = table === "user_session_state" ? workspaceStateSpy
      : table === "agent_engine_runs" ? engineRunSpy : singleSpy;
    // Thenable so `await tenantClient.from(...).select().eq().neq().gte()`
    // resolves to an empty (no live sibling slot) result.
    chain.then = (resolve: (v: { data: unknown[]; error: null }) => unknown) =>
      resolve({ data: [], error: null });
    return chain;
  };
  const tenantClient = {
    from: (table: string) => makeChain(table),
    rpc: rpcSpy,
  };
  return {
    getFreshTenantClient: vi.fn(async () => tenantClient),
    getMyRevocationStatus: vi.fn(async () => null),
    RuntimeAuthError,
  };
});

import { handleMessage, sessions, type ClientSession } from "@/server/ws-handler";
import { streamReplayBuffer } from "@/server/stream-replay-buffer";

function makeSession(): ClientSession {
  const ws = {
    readyState: 1, // WebSocket.OPEN
    send: vi.fn(),
    close: vi.fn(),
    // biome-ignore lint/suspicious/noExplicitAny: minimal WS test double
  } as any;
  return {
    ws,
    lastActivity: Date.now(),
    // Bypass the mid-session TC recheck DB round-trip: baseline matches the
    // current constant and the recheck cache is fresh.
    tcVersionAtHandshake: TC_VERSION,
    tcRecheckCacheUntil: Date.now() + 1_000_000,
  };
}

describe("ws-handler resume_session — FR1 workspace rebind", () => {
  beforeEach(() => {
    rpcSpy.mockClear();
    singleSpy.mockClear();
    engineRunSpy.mockReset();
    engineRunSpy.mockResolvedValue({ data: null, error: null });
    workspaceStateSpy.mockReset().mockResolvedValue({ data: null, error: null });
    streamReplayBuffer.reset();
  });

  afterEach(() => {
    qualification.syntheticDispatch = false;
    sessions.delete(USER_ID);
    streamReplayBuffer.reset();
  });

  it("aligns current_workspace_id to conversations.workspace_id via set_current_workspace_id", async () => {
    sessions.set(USER_ID, makeSession());

    await handleMessage(
      USER_ID,
      JSON.stringify({ type: "resume_session", conversationId: CONV_ID }),
    );

    // The resume path bound the conversation...
    expect(sessions.get(USER_ID)?.conversationId).toBe(CONV_ID);
    // ...and re-aligned the resolver's field (the load-bearing fix).
    expect(rpcSpy).toHaveBeenCalledWith("set_current_workspace_id", {
      p_workspace_id: WORKSPACE_ID,
    });
  });

  it("fails loud (honest client error, no binding) when the switch errors", async () => {
    rpcSpy.mockResolvedValueOnce({
      error: { code: "PGRST", message: "boom" },
    });
    const session = makeSession();
    sessions.set(USER_ID, session);

    await handleMessage(
      USER_ID,
      JSON.stringify({ type: "resume_session", conversationId: CONV_ID }),
    );

    // No silent solo-fallback: the session must NOT be left bound...
    expect(sessions.get(USER_ID)?.conversationId).toBeUndefined();
    // ...and the client receives an honest error frame (terminal catch).
    const sendMock = session.ws.send as unknown as {
      mock: { calls: unknown[][] };
    };
    const frames = sendMock.mock.calls.map(
      (c: unknown[]) => JSON.parse(c[0] as string).type,
    );
    expect(frames).toContain("error");
    expect(frames).not.toContain("session_started");
  });

  it("rejoin replay: buffered debug_event frames re-emit marked `replayed` (leave-and-return)", async () => {
    // fix-debug-stream-replay — a remount sends resume_session, never
    // resume_stream, so the debug panel would otherwise come back empty.
    // The rebind tail replays the conversation's buffered debug frames.
    streamReplayBuffer.stamp(CONV_ID, {
      type: "stream",
      content: "not-replayed",
      partial: true,
      leaderId: "cto",
    });
    streamReplayBuffer.stamp(CONV_ID, {
      type: "debug_event",
      kind: "tool_use",
      label: "tool",
      body: "{}",
    });
    const session = makeSession();
    sessions.set(USER_ID, session);

    await handleMessage(
      USER_ID,
      JSON.stringify({ type: "resume_session", conversationId: CONV_ID }),
    );

    const sendMock2 = session.ws.send as unknown as { mock: { calls: unknown[][] } };
    const rejoinFrames = sendMock2.mock.calls.map(
      (c: unknown[]) => JSON.parse(c[0] as string) as { type: string; replayed?: boolean },
    );
    // The debug frame replays marked replayed; stream frames do NOT — the
    // remount's history fetch owns the persisted transcript.
    const debug = rejoinFrames.filter((f) => f.type === "debug_event");
    expect(debug).toHaveLength(1);
    expect(debug[0].replayed).toBe(true);
    expect(rejoinFrames.some((f) => f.type === "stream")).toBe(false);
    expect(rejoinFrames.some((f) => f.type === "session_started")).toBe(true);
  });

  it("does NOT rebind when the conversation's repo is out of scope (gate precedes the switch)", async () => {
    // Repo-scope mismatch: the conversation belongs to a different repo than
    // the session's current repo. The resume path must return "Conversation
    // not found" BEFORE the rebind fires — the switch must never run for a
    // conversation that fails the ownership/repo-scope gate.
    singleSpy.mockResolvedValueOnce({
      data: {
        id: CONV_ID,
        status: "active",
        repo_url: "https://github.com/other/repo.git",
        workspace_id: WORKSPACE_ID,
        engine_binding_state: "legacy",
      },
      error: null,
    });
    const session = makeSession();
    sessions.set(USER_ID, session);

    await handleMessage(
      USER_ID,
      JSON.stringify({ type: "resume_session", conversationId: CONV_ID }),
    );

    expect(rpcSpy).not.toHaveBeenCalled();
    expect(sessions.get(USER_ID)?.conversationId).toBeUndefined();
    const sendMock = session.ws.send as unknown as {
      mock: { calls: unknown[][] };
    };
    const frames = sendMock.mock.calls.map(
      (c: unknown[]) => JSON.parse(c[0] as string).type,
    );
    expect(frames).toContain("error");
    expect(frames).not.toContain("session_started");
  });

  it("resumes a Codex-bound conversation after the workspace rebind", async () => {
    engineRunSpy.mockResolvedValueOnce({
      data: {
        id: "run-codex-1",
        execution_kind: "conversation",
        conversation_id: CONV_ID,
        workspace_id: WORKSPACE_ID,
        engine_id: "codex",
        auth_mode: "api-key",
        auth_mode_generation: 0,
        adapter_version: "codex-v1",
        created_at: "2026-01-01T00:00:00Z",
      },
      error: null,
    });
    const session = makeSession();
    sessions.set(USER_ID, session);

    await handleMessage(USER_ID, JSON.stringify({ type: "resume_session", conversationId: CONV_ID }));

    expect(engineRunSpy).toHaveBeenCalled();
    expect(rpcSpy).toHaveBeenCalledWith("set_current_workspace_id", { p_workspace_id: WORKSPACE_ID });
    expect(sessions.get(USER_ID)?.conversationId).toBe(CONV_ID);
    const frames = (session.ws.send as ReturnType<typeof vi.fn>).mock.calls.map(
      (call: unknown[]) => JSON.parse(call[0] as string).type,
    );
    expect(frames).not.toContain("error");
    expect(frames).toContain("session_started");
  });

  it.each(["pending", "bound"])("keeps a %s conversation with no persisted run closed on resume", async (state) => {
    singleSpy.mockResolvedValueOnce({
      data: { id: CONV_ID, status: "active", repo_url: REPO_URL, workspace_id: WORKSPACE_ID, engine_binding_state: state },
      error: null,
    }).mockResolvedValueOnce({
      data: { id: CONV_ID, status: "active", repo_url: REPO_URL, workspace_id: WORKSPACE_ID, engine_binding_state: state },
      error: null,
    });
    const session = makeSession();
    sessions.set(USER_ID, session);

    await handleMessage(USER_ID, JSON.stringify({ type: "resume_session", conversationId: CONV_ID }));

    expect(engineRunSpy).toHaveBeenCalledOnce();
    expect(rpcSpy).not.toHaveBeenCalledWith("set_current_workspace_id", expect.anything());
    expect(session.conversationId).toBeUndefined();
    const frames = (session.ws.send as ReturnType<typeof vi.fn>).mock.calls.map(
      (call: unknown[]) => JSON.parse(call[0] as string).type,
    );
    expect(frames).toContain("error");
    expect(frames).not.toContain("session_started");
  });

  it("keeps an invalid persisted engine binding closed on resume", async () => {
    engineRunSpy.mockResolvedValueOnce({
      data: {
        id: "run-invalid-1", execution_kind: "conversation", conversation_id: CONV_ID,
        workspace_id: WORKSPACE_ID, engine_id: "unreviewed-engine", auth_mode: "api-key",
        adapter_version: "unknown-v1", created_at: "2026-09-27T00:00:00Z",
      },
      error: null,
    });
    const session = makeSession();
    sessions.set(USER_ID, session);

    await handleMessage(USER_ID, JSON.stringify({ type: "resume_session", conversationId: CONV_ID }));

    expect(rpcSpy).not.toHaveBeenCalledWith("set_current_workspace_id", expect.anything());
    expect(session.conversationId).toBeUndefined();
    const frames = (session.ws.send as ReturnType<typeof vi.fn>).mock.calls.map(
      (call: unknown[]) => JSON.parse(call[0] as string).type,
    );
    expect(frames).toContain("error");
    expect(frames).not.toContain("session_started");
  });

  it("dispatches a qualified synthetic Codex turn on an already resumed session", async () => {
    qualification.syntheticDispatch = true;
    workspaceStateSpy.mockResolvedValue({ data: { current_workspace_id: WORKSPACE_ID }, error: null });
    engineRunSpy.mockResolvedValue({
      data: {
        id: "run-codex-1",
        execution_kind: "conversation",
        conversation_id: CONV_ID,
        workspace_id: WORKSPACE_ID,
        engine_id: "codex",
        auth_mode: "api-key",
        auth_mode_generation: 0,
        adapter_version: "codex-v1",
        created_at: "2026-01-01T00:00:00Z",
      },
      error: null,
    });
    const session = makeSession();
    session.conversationId = CONV_ID;
    sessions.set(USER_ID, session);

    await handleMessage(USER_ID, JSON.stringify({ type: "chat", content: "synthetic hello" }));

    expect(engineRunSpy).toHaveBeenCalled();
    const frames = (session.ws.send as ReturnType<typeof vi.fn>).mock.calls.map(
      (call: unknown[]) => JSON.parse(call[0] as string).type,
    );
    expect(frames).not.toContain("error");
    expect(frames).toContain("stream");
    expect(rpcSpy).toHaveBeenCalledWith("append_agent_engine_lifecycle_event", expect.objectContaining({
      p_run_id: "run-codex-1",
    }));
  });
});
