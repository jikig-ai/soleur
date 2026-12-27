import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import {
  _resetRepoBindRateLimitsForTesting,
  recordRepoConnectRefusal,
} from "@/server/repo-bind-rate-limit";

// POST /api/repo/setup — which installation a repository is bound with, and
// who may bind it (authorization hardening on the repo-setup path). The
// shared binding authority (checkBindingAuthority) is mocked here; its own
// suite covers its logic. This suite pins the route's mapping of every outcome.

// ---------------------------------------------------------------------------
// Mocks (declared before the route import)
// ---------------------------------------------------------------------------
const mockGetUser = vi.fn();
const mockRpc = vi.fn();
const mockServiceFrom = vi.fn();
const mockValidateOrigin = vi.fn();
const mockProvisionWorkspaceWithRepo = vi.fn();
const mockWriteRepoColsToWorkspace = vi.fn();
const mockWriteRepoCloningFlipToWorkspace = vi.fn();
const mockCheckBindingAuthority = vi.fn();
const mockResolveActiveWorkspace = vi.fn();
const { mockLoggerWarn } = vi.hoisted(() => ({ mockLoggerWarn: vi.fn() }));

vi.mock("@/lib/supabase/server", () => ({
  // ADR-044 owner-gate: default to owner (solo users always own
  // workspace_id=user.id); the non-owner test overrides mockRpc.
  createClient: async () => ({
    auth: { getUser: mockGetUser },
    rpc: mockRpc,
  }),
  createServiceClient: () => ({ from: mockServiceFrom }),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: (...a: unknown[]) =>
    mockValidateOrigin(...(a as Parameters<typeof mockValidateOrigin>)),
  rejectCsrf: () =>
    new Response(JSON.stringify({ error: "forbidden" }), { status: 403 }),
}));

vi.mock("@/server/workspace", () => ({
  provisionWorkspaceWithRepo: (...a: unknown[]) =>
    mockProvisionWorkspaceWithRepo(...a),
}));

vi.mock("@/server/project-scanner", () => ({
  scanProjectHealth: vi.fn(() => null),
}));

// Stub the heavy agent-runner SDK that triggerHeadlessSync lazy-imports in the
// route's fire-and-forget auto-sync path — otherwise the real import throws a
// VitestMocker error that escapes as an unhandled post-test rejection.
vi.mock("@/server/agent-runner", () => ({
  startAgentSession: vi.fn(async () => {}),
}));

vi.mock("@/lib/repo-url", () => ({
  normalizeRepoUrl: (u: string) => u,
}));

// ADR-044 PR-2: the route's authoritative repo-connection write now targets the
// `workspaces` row via writeRepoColsToWorkspace (was the solo-`users` mirror).
// #12714 (D33(2)): the REAL `clearKbSyncHeldCols` runs against the service mock, so its UPDATE and mirror are observed.
vi.mock("@/server/workspace-repo-mirror", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-repo-mirror")>()),
  writeRepoColsToWorkspace: (...a: unknown[]) =>
    (a[3] as { cloningFlip?: boolean } | undefined)?.cloningFlip
      ? mockWriteRepoCloningFlipToWorkspace(...a)
      : mockWriteRepoColsToWorkspace(...a),
}));

// ADR-044 PR-2: the active workspace id is resolved server-side via the
// membership-verified resolver. Default to SOLO (== user.id) in beforeEach; the
// team / db-error tests override.
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: (...a: unknown[]) => mockResolveActiveWorkspace(...a),
  resolveCurrentWorkspaceId: vi.fn(async (userId: string) => userId),
}));

vi.mock("@/server/git-auth", () => ({
  GitOperationError: class extends Error {},
  sanitizeGitStderr: (s: string) => s,
}));

vi.mock("@/server/logger", () => ({
  default: { warn: mockLoggerWarn, error: vi.fn(), info: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({
    warn: mockLoggerWarn,
    error: vi.fn(),
    info: vi.fn(),
    debug: vi.fn(),
  }),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
  mirrorWithDebounce: vi.fn(),
}));

vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => `hash:${id}`,
}));

vi.mock("@sentry/nextjs", () => ({
  addBreadcrumb: vi.fn(),
  captureException: vi.fn(),
  withIsolationScope: (fn: () => void) => fn(),
  getCurrentScope: () => ({ setUser: vi.fn() }),
}));

vi.mock("@/server/byok-resolver", () => ({
  userHasEffectiveByokKey: vi.fn(async () => false),
}));

vi.mock("@/server/reachable-installations", () => ({
  BINDING_AUTHORITY_DEADLINE_MS: 20_000,
  checkBindingAuthority: (...a: unknown[]) =>
    mockCheckBindingAuthority(...a),
}));

// The connect-time block guard is exercised by its own unit suite
// (test/repo-connect-guard.test.ts) and a route-level mapping suite
// (test/setup-route-connect-block.test.ts). Here it defaults to "ok" so the
// install-resolution path under test is reached unchanged.
const mockEvaluateRepoConnect = vi.fn();
vi.mock("@/server/repo-connect-guard", () => ({
  evaluateRepoConnect: (...a: unknown[]) => mockEvaluateRepoConnect(...a),
}));

import { POST } from "../app/api/repo/setup/route";
import { reportSilentFallback } from "@/server/observability";
import {
  INSTALLATION_NOT_BOUND_CODE,
  INSTALLATION_NOT_BOUND_ERROR,
} from "@/lib/repo-connect-codes";
import { InstallationNotBoundError } from "@/server/github/installation-errors";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------
const CALLER_LOGIN = "synthetic-caller";
const REPO_URL = "https://github.com/synthetic-org/synthetic-repo";

// The installation id stored on the active workspace. The route must never
// read it: the binding authority alone decides which id is written.
let storedInstallationId: number | null = null;
let workspacesSelectCalled = false;
let heldUpdateError: { message: string; code?: string } | null = null;
let workspacesUpdateCalls: Array<{
  patch: Record<string, unknown>;
  id: string;
}> = [];
let workspaceOperationOrder: string[] = [];

function setupServiceClient() {
  mockServiceFrom.mockImplementation((table: string) => {
    if (table === "users") {
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({
              data: { email: "user@example.com" },
              error: null,
            }),
          }),
        }),
        update: (patch: Record<string, unknown>) => {
          // A users write must NEVER carry the installation id.
          expect(patch).not.toHaveProperty("github_installation_id");
          return { eq: async () => ({ error: null }) };
        },
      };
    }
    if (table === "workspaces") {
      return {
        select: () => {
          workspacesSelectCalled = true;
          return {
            eq: () => ({
              maybeSingle: async () => ({
                data:
                  storedInstallationId == null
                    ? null
                    : { github_installation_id: storedInstallationId },
                error: null,
              }),
            }),
          };
        },
        // Optimistic cloning-flip lock:
        // .update(patch).eq("id", activeId).neq("repo_status","cloning").select("id").maybeSingle()
        update: (patch: Record<string, unknown>) => {
          const chain: Record<string, unknown> = {
            eq: (_col: string, id: string) => {
              workspacesUpdateCalls.push({ patch, id });
              // #12714 (D33(2)): the held clear is `.eq("id", id).select("id")`, resolving to the matched rows.
              if ("kb_sync_held_files" in patch) {
                workspaceOperationOrder.push("held-clear");
                return { select: async () => ({ data: heldUpdateError ? null : [{ id }], error: heldUpdateError }) };
              }
              workspaceOperationOrder.push("direct-repo-write");
              return chain;
            },
            neq: () => chain,
            select: () => chain,
            maybeSingle: async () => ({ data: { id: "user-1" }, error: null }),
          };
          return chain;
        },
      };
    }
    throw new Error(`unexpected table: ${table}`);
  });
}

function makeRequest(body: unknown) {
  return new Request("https://app.soleur.ai/api/repo/setup", {
    method: "POST",
    headers: { Origin: "https://app.soleur.ai" },
    body: JSON.stringify(body),
  });
}

function cloningFlips() {
  return mockWriteRepoCloningFlipToWorkspace.mock.calls.map((call) => ({
    patch: call[2] as Record<string, unknown>,
    id: call[1] as string,
  }));
}

describe("POST /api/repo/setup — install resolution", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    _resetRepoBindRateLimitsForTesting();
    storedInstallationId = null;
    workspacesSelectCalled = false;
    workspacesUpdateCalls = [];
    workspaceOperationOrder = [];
    heldUpdateError = null;
    mockValidateOrigin.mockReturnValue({
      valid: true,
      origin: "https://app.soleur.ai",
    });
    mockGetUser.mockResolvedValue({
      data: { user: { id: "user-1", email: "user@example.com" } },
    });
    mockProvisionWorkspaceWithRepo.mockResolvedValue("/workspaces/user-1");
    mockWriteRepoColsToWorkspace.mockResolvedValue(undefined);
    mockWriteRepoCloningFlipToWorkspace.mockImplementation(async () => {
      workspaceOperationOrder.push("cloning-flip");
      return { data: { id: "user-1" }, error: null };
    });
    mockRpc.mockResolvedValue({ data: true, error: null });
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: "user-1",
    });
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "owned", installId: 42 });
    mockEvaluateRepoConnect.mockResolvedValue({ outcome: "ok" });
    setupServiceClient();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
  });

  test("team workspace active and caller is its owner: provisions the team workspace", async () => {
    const TEAM_WORKSPACE_ID = "11111111-2222-3333-4444-555555555555";
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEAM_WORKSPACE_ID,
    });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ status: "cloning" });
    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: TEAM_WORKSPACE_ID,
      p_user_id: "user-1",
    });
    expect(mockProvisionWorkspaceWithRepo.mock.calls[0][0]).toBe(TEAM_WORKSPACE_ID);
  });

  test("team workspace active and caller is not its owner: 403, no clone", async () => {
    const TEAM_WORKSPACE_ID = "11111111-2222-3333-4444-555555555555";
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEAM_WORKSPACE_ID,
    });
    mockRpc.mockResolvedValueOnce({ data: false, error: null });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(403);
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(mockCheckBindingAuthority).not.toHaveBeenCalled();
  });

  test("active-workspace read fails: 503 before the owner gate, no clone", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: false, reason: "db-error" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(503);
    expect(mockRpc).not.toHaveBeenCalled();
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
  });

  test.each([
    ["another host", "https://gitlab.com/synthetic-org/synthetic-repo"],
    ["three path segments", "https://github.com/synthetic-org/synthetic-repo/extra"],
    ["a dot-dot segment", "https://github.com/synthetic-org/.."],
    ["a single-dot segment", "https://github.com/./synthetic-repo"],
  ])("a repository URL with %s is refused with 400 before any identity or GitHub call", async (_label, url) => {
    const res = await POST(makeRequest({ repoUrl: url }));
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: "Invalid GitHub repository URL" });
    expect(mockCheckBindingAuthority).not.toHaveBeenCalled();
  });

  test("delegates binding authority to checkBindingAuthority with customer kind and parsed repo", async () => {
    await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(mockCheckBindingAuthority).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        userId: "user-1",
        owner: "synthetic-org",
        repo: "synthetic-repo",
        feature: "repo-setup",
      }),
    );
  });

  test("a degraded identity read answers 500 and makes no write or refusal charge", async () => {
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "identity-unavailable" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "Failed to resolve GitHub identity" });
    expect(workspacesUpdateCalls).toEqual([]);
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    // Did not increment refusal counter: next request still reaches checkBindingAuthority
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(500);
  });

  test("a caller with no GitHub login gets 403 github_identity_required and does not consume refusal quota", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "identity-required" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: "Connect your GitHub account before connecting a repository.",
      code: "github_identity_required",
    });
    expect(workspacesUpdateCalls).toEqual([]);
  });

  test("uncovered / uninstalled repo answers uniform 403 installation_not_bound (no separate 400 pre-check, CTO T3)", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "not-visible" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: INSTALLATION_NOT_BOUND_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
  });

  test("a degraded membership read answers 503 with Retry-After", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "indeterminate", stage: "membership-degraded" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(503);
    expect(res.headers.get("Retry-After")).toBe("30");
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(workspacesUpdateCalls).toEqual([]);
  });

  test("owned: checkBindingAuthority receives the parsed repository and the flip writes the owned id", async () => {
    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(200);
    expect(mockCheckBindingAuthority).toHaveBeenCalledTimes(1);
    const args = mockCheckBindingAuthority.mock.calls[0][1];
    expect(args).toMatchObject({
      userId: "user-1",
      owner: "synthetic-org",
      repo: "synthetic-repo",
      feature: "repo-setup",
    });
    expect(cloningFlips()).toHaveLength(1);
    expect(cloningFlips()[0].patch).toMatchObject({
      repo_url: REPO_URL,
      github_installation_id: 42,
    });
    expect(mockProvisionWorkspaceWithRepo.mock.calls[0][2]).toBe(42);
  });

  test("a write-boundary InstallationNotBoundError keeps the typed 403 and provisions nothing", async () => {
    mockWriteRepoCloningFlipToWorkspace.mockRejectedValueOnce(
      new InstallationNotBoundError(42),
    );

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));

    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: INSTALLATION_NOT_BOUND_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(workspacesUpdateCalls).toEqual([]);
  });

  test("a cloning-flip database error keeps the 500 response and provisions nothing", async () => {
    mockWriteRepoCloningFlipToWorkspace.mockResolvedValueOnce({
      data: null,
      error: { message: "synthetic database failure" },
    });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));

    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "Failed to start setup" });
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(workspacesUpdateCalls).toEqual([]);
  });

  test("a cloning-flip with no matched row keeps the 409 response and provisions nothing", async () => {
    mockWriteRepoCloningFlipToWorkspace.mockResolvedValueOnce({
      data: null,
      error: null,
    });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));

    expect(res.status).toBe(409);
    expect(await res.json()).toEqual({ error: "Setup already in progress" });
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(workspacesUpdateCalls).toEqual([]);
  });

  test("an unbound installation returns the typed refusal without provisioning or writing", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "installation-not-bound" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));

    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: INSTALLATION_NOT_BOUND_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("no-write and not-visible answer byte-identical 403 installation_not_bound bodies", async () => {
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "no-write" });
    const a = await POST(makeRequest({ repoUrl: REPO_URL }));
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "not-visible" });
    const b = await POST(makeRequest({ repoUrl: REPO_URL }));

    expect(a.status).toBe(403);
    expect(b.status).toBe(403);
    const textA = await a.text();
    const textB = await b.text();
    expect(textA).toBe(textB);
    expect([...a.headers.entries()]).toEqual([...b.headers.entries()]);
    expect(JSON.parse(textA)).toEqual({
      error: INSTALLATION_NOT_BOUND_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
  });

  test("a covered repo whose probe faulted answers exactly like not-visible (status, body, headers)", async () => {
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "indeterminate", stage: "covered-probe" });
    const faulted = await POST(makeRequest({ repoUrl: REPO_URL }));
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "not-visible" });
    const uncovered = await POST(makeRequest({ repoUrl: REPO_URL }));

    expect(faulted.status).toBe(403);
    expect(faulted.status).toBe(uncovered.status);
    expect([...faulted.headers.entries()]).toEqual([...uncovered.headers.entries()]);
    expect(await faulted.text()).toBe(await uncovered.text());
  });

  test("a covered-probe refusal is still reported to Sentry with its stage", async () => {
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "indeterminate", stage: "covered-probe" });
    await POST(makeRequest({ repoUrl: REPO_URL }));
    const tagged = vi
      .mocked(reportSilentFallback)
      .mock.calls.filter((c) => (c[1] as { tags?: { stage?: string } })?.tags?.stage === "covered-probe");
    expect(tagged).toHaveLength(1);
    expect(tagged[0][1]).toMatchObject({ feature: "repo-setup", op: "caller-write-indeterminate" });
  });

  test("any other indeterminate stage still answers 503", async () => {
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "indeterminate", stage: "lookup" });
    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(503);
  });

  test.each(["no-write", "not-visible"] as const)(
    "a %s refusal writes nothing, provisions nothing and logs one warn line without login, URL or installation id",
    async (outcome) => {
      mockCheckBindingAuthority.mockResolvedValue({ outcome });

      await POST(makeRequest({ repoUrl: REPO_URL }));
      expect(workspacesUpdateCalls).toEqual([]);
      expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
      expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
      expect(mockEvaluateRepoConnect).not.toHaveBeenCalled();
      expect(mockLoggerWarn).toHaveBeenCalledTimes(1);
      const [fields] = mockLoggerWarn.mock.calls[0];
      expect(fields).toMatchObject({ outcome, userIdHash: "hash:user-1" });
      const serialized = JSON.stringify(mockLoggerWarn.mock.calls[0]);
      expect(serialized).not.toContain(CALLER_LOGIN);
      expect(serialized).not.toContain("synthetic-org");
      expect(serialized).not.toContain("synthetic-repo");
      expect(serialized).not.toContain("42");
    },
  );

  test("an inconclusive answer is 503 with Retry-After 30 and one tagged message-path report", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "indeterminate", stage: "write-check" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(503);
    expect(res.headers.get("Retry-After")).toBe("30");
    expect(await res.json()).toEqual({
      error:
        "We couldn't check your access to this repository with GitHub just now. Nothing was changed. Try again in a minute.",
    });
    const reports = vi.mocked(reportSilentFallback).mock.calls;
    expect(reports).toHaveLength(1);
    expect(reports[0][0]).toBeNull();
    expect(reports[0][1]).toMatchObject({
      feature: "repo-setup",
      op: "caller-write-indeterminate",
      tags: { stage: "write-check" },
    });
    expect(workspacesUpdateCalls).toEqual([]);
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
  });

  test("the stored installation is never a fallback: stored 42, owned 77 writes 77", async () => {
    storedInstallationId = 42;
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "owned", installId: 77 });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(200);
    expect(cloningFlips()[0].patch.github_installation_id).toBe(77);
    expect(mockProvisionWorkspaceWithRepo.mock.calls[0][2]).toBe(77);
    expect(workspacesSelectCalled).toBe(false);
  });

  test("the stored installation is never a fallback: stored id and an inconclusive answer is 503 with no write", async () => {
    storedInstallationId = 42;
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "indeterminate", stage: "lookup" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(503);
    expect(workspacesUpdateCalls).toEqual([]);
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
  });

  test("blocks with 429 before any workspace or authority check once the cross-route refusal budget is exhausted", async () => {
    for (let i = 0; i < 10; i += 1) {
      recordRepoConnectRefusal("user-1");
    }

    for (let i = 0; i < 6; i += 1) {
      const res = await POST(makeRequest({ repoUrl: REPO_URL }));
      expect(res.status).toBe(429);
      expect(Number(res.headers.get("Retry-After"))).toBeGreaterThan(60);
    }
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
    expect(mockCheckBindingAuthority).not.toHaveBeenCalled();
  });

  test("records security refusals toward the cross-route cap without charging identity-required or 503 faults", async () => {
    // 9 pre-existing refusals + non-refusals must NOT trip the cap
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "identity-required" });
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(403);
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "indeterminate", stage: "lookup" });
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(503);

    // 10th real security refusal trips the cap on the next request
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "not-visible" });
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(403);

    const blocked = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(blocked.status).toBe(429);
    expect(mockCheckBindingAuthority).toHaveBeenCalledTimes(3);
  });

  test("records refusal quota on collapsed covered-probe and write-boundary InstallationNotBoundError (#14373)", async () => {
    const { InstallationNotBoundError } = await import("@/server/github/installation-errors");
    const { COVERED_PROBE_STAGE } = await import("@/server/covered-probe");

    // 1. collapsed covered-probe refusal
    _resetRepoBindRateLimitsForTesting();
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockCheckBindingAuthority.mockResolvedValueOnce({
      outcome: "indeterminate",
      stage: COVERED_PROBE_STAGE,
    });
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(403);
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(429);

    // 2. write-boundary InstallationNotBoundError during cloning flip
    _resetRepoBindRateLimitsForTesting();
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockCheckBindingAuthority.mockResolvedValueOnce({ outcome: "owned", installId: 77 });
    mockWriteRepoCloningFlipToWorkspace.mockRejectedValueOnce(new InstallationNotBoundError(77));
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(403);
    expect((await POST(makeRequest({ repoUrl: REPO_URL }))).status).toBe(429);
  });

  test("when checkBindingAuthority reports deadline expiry the route answers 503 with the deadline stage", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "indeterminate", stage: "deadline" });

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(503);
    expect(res.headers.get("Retry-After")).toBe("30");
    const report = vi.mocked(reportSilentFallback).mock.calls.find(
      (c) => (c[1] as { op?: string }).op === "caller-write-indeterminate",
    );
    expect(report?.[1]).toMatchObject({ tags: { stage: "deadline" } });
    expect(workspacesUpdateCalls).toEqual([]);
  });

  test("#12714 (D29(1), D33(2), D42): after the cloning flip, a SEPARATE update clears the held columns; the flip payload is unchanged", async () => {
    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(200);

    const flipIdx = workspaceOperationOrder.indexOf("cloning-flip");
    const heldIdx = workspaceOperationOrder.indexOf("held-clear");
    const flip = cloningFlips()[0];
    const held = workspacesUpdateCalls.find((c) => "kb_sync_held_files" in c.patch);
    expect(flipIdx).toBeGreaterThanOrEqual(0);
    expect(flip).toBeDefined();
    expect(flip.patch).not.toHaveProperty("kb_sync_held_files");
    expect(flip.patch).not.toHaveProperty("kb_sync_held_checked_at");
    expect(heldIdx).toBeGreaterThan(flipIdx);
    // checked_at is stamped, never null (verify-data-sec P3-3): a run that read T before the re-clone loses the guard
    expect(held).toEqual({
      patch: {
        kb_sync_held_files: null,
        kb_sync_held_checked_at: expect.stringMatching(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/),
        kb_sync_pull_blocked: null,
      },
      id: "user-1",
    });
  });

  test("#12714 (D33(2)): a failing held update (column missing) leaves the route's status and body unchanged, and mirrors once", async () => {
    heldUpdateError = { message: "column workspaces.kb_sync_held_files does not exist", code: "42703" };

    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ status: "cloning" });
    const { mirrorWithDebounce } = await import("@/server/observability");
    const held = vi.mocked(mirrorWithDebounce).mock.calls.filter(
      (c) => (c[1] as { op?: string } | undefined)?.op === "kb-sync-held.clear",
    );
    expect(held).toHaveLength(1);
  });

  test("invalid origin → 403 (CSRF gate preserved)", async () => {
    mockValidateOrigin.mockReturnValue({ valid: false, origin: null });
    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(403);
  });

  test("unauthenticated → 401 (auth gate preserved)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: null } });
    const res = await POST(makeRequest({ repoUrl: REPO_URL }));
    expect(res.status).toBe(401);
  });
});
