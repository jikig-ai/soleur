import { describe, test, expect, vi, beforeEach } from "vitest";
import { mockQueryChain } from "./helpers/mock-supabase";

// ---------------------------------------------------------------------------
// Mocks — vi.hoisted ensures these are available when vi.mock factories run
// ---------------------------------------------------------------------------

const {
  mockGetUser,
  mockFrom,
  mockDeleteWorkspace,
  mockIsAllowed,
  mockRpc,
  mockResolveActiveWorkspace,
  mockWriteRepoColsToWorkspace,
  mockAbortAllSessionsForWorkspace,
  mockWaitForWorkspaceSessions,
  mockReportSilentFallback,
  mockMirrorWithDebounce,
} = vi.hoisted(() => ({
  mockGetUser: vi.fn(),
  mockFrom: vi.fn(),
  mockDeleteWorkspace: vi.fn(),
  mockIsAllowed: vi.fn(),
  mockRpc: vi.fn(),
  mockResolveActiveWorkspace: vi.fn(),
  mockWriteRepoColsToWorkspace: vi.fn(),
  mockAbortAllSessionsForWorkspace: vi.fn(),
  mockWaitForWorkspaceSessions: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockMirrorWithDebounce: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: vi.fn(async () => ({
    auth: { getUser: mockGetUser },
    rpc: mockRpc,
  })),
  createServiceClient: vi.fn(() => ({
    from: mockFrom,
  })),
}));

vi.mock("@/server/workspace", () => ({
  deleteWorkspace: mockDeleteWorkspace,
}));

// ADR-044 PR-2: the route resolves its target workspace via the
// membership-verified resolver (session claim, never request input). Control
// its return per-test; db-error must fail-closed to 503.
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: mockResolveActiveWorkspace,
}));

// ADR-044 PR-2: the repo-column CLEAR is now authoritative on the `workspaces`
// row, written via the dynamically-imported mirror helper. Mock it so we can
// assert the exact (client, id, patch, opts) and exercise the fail-closed path.
// #12714 (D33(2)): the REAL `clearKbSyncHeldCols` runs against the service mock below, so the held-column UPDATE and
// its mirror are observed end to end.
vi.mock("@/server/workspace-repo-mirror", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-repo-mirror")>()),
  writeRepoColsToWorkspace: mockWriteRepoColsToWorkspace,
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: mockReportSilentFallback,
  mirrorWithDebounce: mockMirrorWithDebounce,
}));

// ADR-044 PR-2 / P0-6: live member agent sessions are aborted before teardown.
vi.mock("@/server/agent-session-registry", async (importOriginal) => ({
  // Real drainBeforeReap (the shared drain wording/logging), controlled abort + wait.
  ...(await importOriginal<typeof import("@/server/agent-session-registry")>()),
  abortAllSessionsForWorkspace: mockAbortAllSessionsForWorkspace,
  waitForWorkspaceSessionsToDeregister: mockWaitForWorkspaceSessions,
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: vi.fn(() => ({ valid: true, origin: "https://app.soleur.com" })),
  rejectCsrf: vi.fn(
    (_route: string, _origin: string | null) =>
      new Response(JSON.stringify({ error: "CSRF rejected" }), { status: 403 }),
  ),
}));

vi.mock("@/server/rate-limiter", () => ({
  SlidingWindowCounter: vi.fn().mockImplementation(function (
    this: Record<string, unknown>,
  ) {
    this.isAllowed = mockIsAllowed;
  }),
}));

vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), warn: vi.fn(), error: vi.fn() },
  createChildLogger: vi.fn(() => ({
    info: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  })),
}));

vi.mock("@sentry/nextjs", () => ({
  // verifiedUserId breadcrumbs on the absent-header fallback path.
  addBreadcrumb: vi.fn(),
  captureException: vi.fn(),
}));

// ---------------------------------------------------------------------------
// Import route handler AFTER mocks
// ---------------------------------------------------------------------------

import { DELETE } from "@/app/api/repo/disconnect/route";
import { validateOrigin } from "@/lib/auth/validate-origin";
import * as Sentry from "@sentry/nextjs";
import { WorkspaceReapError } from "@/server/workspace-reap-error";
import logger from "@/server/logger";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function makeRequest(): Request {
  return new Request("https://app.soleur.com/api/repo/disconnect", {
    method: "DELETE",
    headers: { origin: "https://app.soleur.com" },
  });
}

const TEST_USER_ID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
const TEAM_WORKSPACE_ID = "11111111-2222-3333-4444-555555555555";

/**
 * Wire the service-role `workspaces` table mock chain.
 *
 * The route reads `workspaces.select("repo_status").eq("id", activeId).single()`
 * for the cloning-guard (ADR-044 PR-2: was `users`). Repo-column CLEAR and the
 * readiness reset on `users` are handled by separate mocks
 * (`writeRepoColsToWorkspace`, `mockUpdate`).
 *
 * Returns `mockUpdate` so callers can assert the `users.update(...)` readiness
 * reset (solo path) — or assert it was NOT called (team path).
 */
function setupServiceMocks(opts: {
  repoStatus?: string;
  selectError?: { message: string } | null;
  updateError?: { message: string } | null;
  heldUpdateError?: { message: string; code?: string } | null;
}) {
  const { repoStatus = "ready", selectError = null, updateError = null, heldUpdateError = null } = opts;
  // #12714 (D33(2)): the separate best-effort held-column UPDATE on `workspaces` (`update(row).eq("id", id).select("id")`).
  const mockHeldSelect = vi.fn().mockResolvedValue({ data: heldUpdateError ? null : [{ id: "ws" }], error: heldUpdateError });
  const mockHeldUpdateEq = vi.fn(() => ({ select: mockHeldSelect }));
  const mockHeldUpdate = vi.fn(() => ({ eq: mockHeldUpdateEq }));

  const selectChain = mockQueryChain(
    selectError ? null : { repo_status: repoStatus },
    selectError,
  );

  const mockUpdateEq = vi.fn().mockResolvedValue({ error: updateError });
  const mockUpdate = vi.fn(() => ({ eq: mockUpdateEq }));

  mockFrom.mockImplementation((table: string) => {
    if (table === "workspaces") {
      // Only the cloning-guard select hits this table directly; the CLEAR goes
      // through the mocked writeRepoColsToWorkspace helper.
      return { select: selectChain.select, update: mockHeldUpdate };
    }
    if (table === "users") {
      // Solo-only readiness reset (health_snapshot / workspace_status).
      return { update: mockUpdate };
    }
    return {};
  });

  return { mockUpdate, mockHeldUpdate, mockHeldUpdateEq };
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("DELETE /api/repo/disconnect", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockIsAllowed.mockReturnValue(true);
    mockWaitForWorkspaceSessions.mockResolvedValue({ drained: true, waitedMs: 0 });
    // ADR-044 PR-1 owner-gate: default to owner. The non-owner case overrides.
    mockRpc.mockResolvedValue({ data: true, error: null });
    // ADR-044 PR-2: default the resolver to SOLO (active == caller), so every
    // existing case (cloning-guard, fail-closed clear, idempotency) runs the
    // solo path unless a team test overrides it.
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEST_USER_ID,
    });
    // Default the credential-clear helper to succeed.
    mockWriteRepoColsToWorkspace.mockResolvedValue(undefined);
  });

  // -------------------------------------------------------------------------
  // ADR-044 PR-2 team write-cutover
  // -------------------------------------------------------------------------

  test("team workspace active + owner → proceeds and tears down the TEAM workspace (200)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEAM_WORKSPACE_ID,
    });
    const { mockUpdate } = setupServiceMocks({ repoStatus: "ready" });
    mockDeleteWorkspace.mockResolvedValue(undefined);

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);

    // Owner-gate is keyed to the RESOLVED active (team) id, NOT user.id.
    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: TEAM_WORKSPACE_ID,
      p_user_id: TEST_USER_ID,
    });

    // The repo columns are cleared AUTHORITATIVELY on the team workspaces row.
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      TEAM_WORKSPACE_ID,
      {
        github_installation_id: null,
        repo_url: null,
        repo_status: "not_connected",
        repo_last_synced_at: null,
        repo_error: null,
      },
      { throwOnError: true },
    );

    // ALL live member sessions bound to the team workspace aborted before
    // teardown (keyed to the team id, not the disconnecter).
    expect(mockAbortAllSessionsForWorkspace).toHaveBeenCalledWith(TEAM_WORKSPACE_ID, "repo_disconnected");

    // The team directory is torn down (NOT the caller's solo dir).
    expect(mockDeleteWorkspace).toHaveBeenCalledWith(TEAM_WORKSPACE_ID);

    // CRITICAL: the team path must NOT reset the caller's `users` readiness —
    // doing so corrupts their personal solo readiness and other owned teams.
    expect(mockUpdate).not.toHaveBeenCalled();
  });

  test("team workspace active + NON-owner → 403 before any mutation (owner-gate)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEAM_WORKSPACE_ID,
    });
    mockRpc.mockResolvedValueOnce({ data: false, error: null });
    const { mockUpdate } = setupServiceMocks({ repoStatus: "ready" });

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(403);
    const body = await res.json();
    expect(body.error).toMatch(/owner/i);

    // Owner-gate keyed to the RESOLVED active (team) id.
    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: TEAM_WORKSPACE_ID,
      p_user_id: TEST_USER_ID,
    });

    // Short-circuit BEFORE any mutation.
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockAbortAllSessionsForWorkspace).not.toHaveBeenCalled();
    expect(mockDeleteWorkspace).not.toHaveBeenCalled();
    expect(mockUpdate).not.toHaveBeenCalled();
  });

  test("resolver fails (db-error) → 503 fail-closed, no mutation, no teardown", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: false,
      reason: "db-error",
    });
    const { mockUpdate } = setupServiceMocks({ repoStatus: "ready" });

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(503);
    const body = await res.json();
    expect(body.error).toMatch(/active workspace/i);

    // A db-error at this destructive boundary must NEVER silently tear down the
    // caller's solo workspace under a team claim — fail closed before the
    // owner-gate AND every mutation.
    expect(mockRpc).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockAbortAllSessionsForWorkspace).not.toHaveBeenCalled();
    expect(mockDeleteWorkspace).not.toHaveBeenCalled();
    expect(mockUpdate).not.toHaveBeenCalled();
  });

  test("solo active workspace → owner-gate keyed to user.id, resets solo readiness, tears down solo dir (200)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    // resolver defaults to solo (workspaceId === user.id).
    const { mockUpdate } = setupServiceMocks({ repoStatus: "ready" });
    mockDeleteWorkspace.mockResolvedValue(undefined);

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);

    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: TEST_USER_ID,
      p_user_id: TEST_USER_ID,
    });

    // Authoritative CLEAR on the caller's own (solo) workspaces row.
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      TEST_USER_ID,
      {
        github_installation_id: null,
        repo_url: null,
        repo_status: "not_connected",
        repo_last_synced_at: null,
        repo_error: null,
      },
      { throwOnError: true },
    );

    // Solo readiness reset on `users` — ONLY the provisioning/readiness columns,
    // NEVER a repo column (those are relocated to `workspaces`).
    expect(mockUpdate).toHaveBeenCalledWith({
      health_snapshot: null,
      workspace_status: "provisioning",
    });

    expect(mockAbortAllSessionsForWorkspace).toHaveBeenCalledWith(TEST_USER_ID, "repo_disconnected");
    expect(mockDeleteWorkspace).toHaveBeenCalledWith(TEST_USER_ID);
  });

  // -------------------------------------------------------------------------
  // Auth / CSRF / rate-limit gates
  // -------------------------------------------------------------------------

  test("returns 401 when unauthenticated", async () => {
    mockGetUser.mockResolvedValue({ data: { user: null } });

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(401);
    const body = await res.json();
    expect(body.error).toMatch(/unauthorized/i);

    // No resolution / mutation before auth.
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
  });

  test("returns 429 when rate limited", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockIsAllowed.mockReturnValue(false);

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(429);
    const body = await res.json();
    expect(body.error).toMatch(/too many/i);
  });

  test("returns 403 on CSRF rejection", async () => {
    vi.mocked(validateOrigin).mockReturnValueOnce({
      valid: false,
      origin: "https://evil.com",
    });

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(403);
  });

  // -------------------------------------------------------------------------
  // Cloning-guard / db-error / fail-closed clear (adapted to workspaces row)
  // -------------------------------------------------------------------------

  test("returns 409 when the active workspace repo is currently cloning", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    setupServiceMocks({ repoStatus: "cloning" });

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(409);
    const body = await res.json();
    expect(body.error).toMatch(/in progress/i);

    // Guard precedes the destructive clear + teardown.
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockDeleteWorkspace).not.toHaveBeenCalled();
  });

  test("returns 500 when the workspaces cloning-guard select fails", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    setupServiceMocks({ selectError: { message: "database unreachable" } });

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(500);
    const body = await res.json();
    expect(body.error).toMatch(/failed to disconnect/i);

    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockDeleteWorkspace).not.toHaveBeenCalled();
  });

  test("returns 500 when the owner-gate rpc errors", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockRpc.mockResolvedValueOnce({ data: null, error: { message: "rpc boom" } });
    setupServiceMocks({ repoStatus: "ready" });

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(500);
    const body = await res.json();
    expect(body.error).toMatch(/failed to disconnect/i);

    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockDeleteWorkspace).not.toHaveBeenCalled();
  });

  test("returns 500 when the credential-clear fails CLOSED (ADR-044, helper throws)", async () => {
    // The read path is workspaces-only; a silently-failed clear would leave
    // github_installation_id + repo_url live (caller appears connected, agent
    // can still act under the revoked grant). The helper throws on db-error OR
    // 0-row no-op, so the route surfaces a 500 and the (idempotent) disconnect
    // is retried rather than falsely reporting success.
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    setupServiceMocks({ repoStatus: "ready" });
    mockWriteRepoColsToWorkspace.mockRejectedValue(
      new Error("mirror write failed"),
    );
    mockDeleteWorkspace.mockResolvedValue(undefined);

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(500);
    const body = await res.json();
    expect(body.error).toMatch(/failed to disconnect/i);

    // Failed CLOSED: teardown does NOT proceed after a failed credential clear.
    expect(mockDeleteWorkspace).not.toHaveBeenCalled();
  });

  test("workspace cleanup failure still returns 200 (best-effort)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    setupServiceMocks({ repoStatus: "ready" });
    mockDeleteWorkspace.mockRejectedValue(
      new Error("Directory already removed"),
    );

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);

    // The credential WAS cleared before the best-effort teardown failed.
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalled();
  });

  test("a reap failure is captured to Sentry with TAGS and no raw ids, and still returns 200 (#8211)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: TEAM_WORKSPACE_ID });
    setupServiceMocks({ repoStatus: "ready" });
    mockDeleteWorkspace.mockRejectedValue(
      new WorkspaceReapError([{ root: "worktree", kind: "moved-aside" }], [new Error("reap worktree moved-aside")], 2),
    );

    const res = await DELETE(makeRequest());

    expect(res.status).toBe(200);
    expect(Sentry.captureException).toHaveBeenCalledTimes(1);
    const [, ctx] = vi.mocked(Sentry.captureException).mock.calls[0] as [unknown, Record<string, unknown>];
    expect(ctx).toMatchObject({
      tags: { feature: "repo-disconnect", op: "workspace-tree-erasure" },
      extra: { failures: [{ root: "worktree", kind: "moved-aside" }] },
    });
    expect(JSON.stringify([ctx, vi.mocked(logger.warn).mock.calls])).not.toContain(TEAM_WORKSPACE_ID);
    expect(JSON.stringify(vi.mocked(logger.warn).mock.calls)).not.toContain(TEST_USER_ID);
  });

  test("order: abort sessions, wait for them to deregister, THEN reap (#8211)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: TEAM_WORKSPACE_ID });
    setupServiceMocks({ repoStatus: "ready" });
    const order: string[] = [];
    mockAbortAllSessionsForWorkspace.mockImplementation(() => void order.push("abort"));
    mockWaitForWorkspaceSessions.mockImplementation(async () => {
      order.push("wait");
      return { drained: true, waitedMs: 0 };
    });
    mockDeleteWorkspace.mockImplementation(async () => void order.push("reap"));

    await DELETE(makeRequest());

    expect(order).toEqual(["abort", "wait", "reap"]);
    expect(mockWaitForWorkspaceSessions).toHaveBeenCalledWith(TEAM_WORKSPACE_ID);
  });

  test("the drain bound elapsing logs a HASHED breadcrumb and still reaps", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: TEAM_WORKSPACE_ID });
    setupServiceMocks({ repoStatus: "ready" });
    mockWaitForWorkspaceSessions.mockResolvedValue({ drained: false, waitedMs: 5000 });

    const res = await DELETE(makeRequest());

    expect(res.status).toBe(200);
    expect(mockDeleteWorkspace).toHaveBeenCalledWith(TEAM_WORKSPACE_ID);
    const crumb = vi
      .mocked(logger.warn)
      .mock.calls.find(([, m]) => /drain bound/.test(String(m))) as [Record<string, unknown>, string];
    expect(crumb).toBeDefined();
    expect(crumb[0]).toMatchObject({ waitedMs: 5000 });
    expect(crumb[0]).toHaveProperty("workspaceIdHash");
    expect(JSON.stringify(crumb)).not.toContain(TEAM_WORKSPACE_ID);
  });

  test("returns 200 idempotently when the active workspace has no connected repo", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
    setupServiceMocks({ repoStatus: "not_connected" });
    mockDeleteWorkspace.mockResolvedValue(undefined);

    const res = await DELETE(makeRequest());
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);

    // Still clears authoritatively (idempotent no-op clear) and tears down.
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalled();
    expect(mockDeleteWorkspace).toHaveBeenCalledWith(TEST_USER_ID);
  });

  // -------------------------------------------------------------------------
  // ADR-044 exit criterion: ZERO repo-column writes to `users` on ANY path.
  // The whole point of PR-2 — repo state is authoritative on `workspaces`.
  // -------------------------------------------------------------------------

  test("NO repo-column write to `users` occurs on ANY path (solo + team)", async () => {
    const repoCols = ["repo_url", "github_installation_id", "repo_error"];

    // Solo path.
    {
      mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
      const { mockUpdate } = setupServiceMocks({ repoStatus: "ready" });
      mockDeleteWorkspace.mockResolvedValue(undefined);

      const res = await DELETE(makeRequest());
      expect(res.status).toBe(200);

      for (const call of mockUpdate.mock.calls) {
        const patch = ((call as unknown[])[0] ?? {}) as Record<string, unknown>;
        for (const col of repoCols) {
          expect(patch).not.toHaveProperty(col);
        }
      }
    }

    // Team path — `users.update` must not be called at all.
    {
      vi.clearAllMocks();
      mockIsAllowed.mockReturnValue(true);
      mockRpc.mockResolvedValue({ data: true, error: null });
      mockWriteRepoColsToWorkspace.mockResolvedValue(undefined);
      mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } } });
      mockResolveActiveWorkspace.mockResolvedValue({
        ok: true,
        workspaceId: TEAM_WORKSPACE_ID,
      });
      const { mockUpdate } = setupServiceMocks({ repoStatus: "ready" });
      mockDeleteWorkspace.mockResolvedValue(undefined);

      const res = await DELETE(makeRequest());
      expect(res.status).toBe(200);
      expect(mockUpdate).not.toHaveBeenCalled();
    }
  });
});

// ---------------------------------------------------------------------------
// #12714 (D29(1), D33(2)): the held columns are nulled by a SEPARATE best-effort UPDATE after the repo-column clear.
// ---------------------------------------------------------------------------

describe("DELETE /api/repo/disconnect — held-files columns (#12714)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockIsAllowed.mockReturnValue(true);
    mockWaitForWorkspaceSessions.mockResolvedValue({ drained: true, waitedMs: 0 });
    mockRpc.mockResolvedValue({ data: true, error: null });
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: TEAM_WORKSPACE_ID });
    mockGetUser.mockResolvedValue({ data: { user: { id: TEST_USER_ID } }, error: null });
    mockWriteRepoColsToWorkspace.mockResolvedValue(undefined);
    mockDeleteWorkspace.mockResolvedValue(undefined);
  });

  const heldMirrors = () =>
    mockMirrorWithDebounce.mock.calls.filter((c) => (c[1] as { op?: string } | undefined)?.op === "kb-sync-held.clear");

  test("clears the held columns on the active workspace, in its own UPDATE after the drain and before the reap (D39(f))", async () => {
    const { mockHeldUpdate, mockHeldUpdateEq } = setupServiceMocks({});
    const before = Date.now();
    const res = await DELETE(makeRequest());
    expect(res.status).toBe(200);
    // count and pull-blocked null; checked_at STAMPED with the clear's instant, never null (verify-data-sec P3-3), so
    // a session that read T before the disconnect loses the D39(f) guard after a reconnect
    expect(mockHeldUpdate).toHaveBeenCalledWith({
      kb_sync_held_files: null,
      kb_sync_held_checked_at: expect.stringMatching(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/),
      kb_sync_pull_blocked: null,
    });
    const stamped = Date.parse(((mockHeldUpdate.mock.calls[0] as unknown[])[0] as { kb_sync_held_checked_at: string }).kb_sync_held_checked_at);
    expect(stamped).toBeGreaterThanOrEqual(before);
    expect(stamped).toBeLessThanOrEqual(Date.now());
    expect(mockHeldUpdateEq).toHaveBeenCalledWith("id", TEAM_WORKSPACE_ID);
    const heldAt = mockHeldUpdate.mock.invocationCallOrder[0];
    expect(mockWriteRepoColsToWorkspace.mock.invocationCallOrder[0]).toBeLessThan(heldAt);
    // History H2: an in-flight sync that already read its installation could repopulate a count cleared earlier, so
    // the clear runs after the sessions are aborted and drained, and before the workspace is deleted.
    expect(mockAbortAllSessionsForWorkspace.mock.invocationCallOrder[0]).toBeLessThan(heldAt);
    expect(mockWaitForWorkspaceSessions.mock.invocationCallOrder[0]).toBeLessThan(heldAt);
    expect(heldAt).toBeLessThan(mockDeleteWorkspace.mock.invocationCallOrder[0]);
    expect(heldMirrors()).toHaveLength(0);
  });

  test("a failing held UPDATE (column missing) leaves the route's status and body unchanged, and mirrors once", async () => {
    setupServiceMocks({ heldUpdateError: { message: "column workspaces.kb_sync_held_files does not exist", code: "42703" } });
    const res = await DELETE(makeRequest());
    expect(res.status).toBe(200);
    expect((await res.json()).ok).toBe(true);
    expect(mockDeleteWorkspace).toHaveBeenCalledWith(TEAM_WORKSPACE_ID);
    expect(heldMirrors()).toHaveLength(1);
  });
});
