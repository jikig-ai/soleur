import { describe, test, expect, vi, beforeEach } from "vitest";
import { _resetRepoBindRateLimitsForTesting } from "@/server/repo-bind-rate-limit";

// feat-repo-connect-block-offer-join — route-level mapping of the connect-time
// guard's outcome to the HTTP contract. The guard's BRANCH logic is unit-tested
// in test/repo-connect-guard.test.ts; here the guard is mocked and we assert
// that repo/setup/route.ts maps:
//   ok      → 200 { status: "cloning" }       (cloning flip reached)
//   switch  → 409 { outcome: "switch", existingWorkspaceId, ... } (flip NOT reached)
//   decline → 409 { outcome: "decline", ... }  (flip NOT reached, no id leak)
// and that the decline body is byte-identical across decline sub-cases (AC4).

const mockGetUser = vi.fn();
const mockRpc = vi.fn();
const mockServiceFrom = vi.fn();
const mockValidateOrigin = vi.fn();
const mockProvisionWorkspaceWithRepo = vi.fn();
const mockWriteRepoColsToWorkspace = vi.fn();
const mockWriteRepoCloningFlipToWorkspace = vi.fn();
const mockResolveReachable = vi.fn();
const mockResolveOwning = vi.fn();
const mockResolveActiveWorkspace = vi.fn();
const mockEvaluateRepoConnect = vi.fn();

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({
    auth: { getUser: mockGetUser },
    rpc: mockRpc,
  }),
  createServiceClient: vi.fn(() => ({ from: mockServiceFrom })),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: (...a: unknown[]) => mockValidateOrigin(...a),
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
vi.mock("@/server/agent-runner", () => ({
  startAgentSession: vi.fn(async () => {}),
}));
vi.mock("@/lib/repo-url", () => ({ normalizeRepoUrl: (u: string) => u }));
vi.mock("@/server/workspace-repo-mirror", () => ({
  writeRepoColsToWorkspace: (...a: unknown[]) =>
    (a[3] as { cloningFlip?: boolean } | undefined)?.cloningFlip
      ? mockWriteRepoCloningFlipToWorkspace(...a)
      : mockWriteRepoColsToWorkspace(...a),
  clearKbSyncHeldCols: vi.fn(async () => {}),
}));
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: (...a: unknown[]) => mockResolveActiveWorkspace(...a),
  resolveCurrentWorkspaceId: vi.fn(async (userId: string) => userId),
}));
vi.mock("@/server/git-auth", () => ({
  GitOperationError: class extends Error {},
  sanitizeGitStderr: (s: string) => s,
}));
vi.mock("@/server/logger", () => {
  const noop = { warn: vi.fn(), error: vi.fn(), info: vi.fn(), debug: vi.fn() };
  return { default: noop, createChildLogger: vi.fn(() => noop) };
});
vi.mock("@/server/observability", () => ({ reportSilentFallback: vi.fn() }));
vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => id,
}));
vi.mock("@sentry/nextjs", () => ({
  captureException: vi.fn(),
  withIsolationScope: (fn: () => void) => fn(),
  getCurrentScope: () => ({ setUser: vi.fn() }),
}));
vi.mock("@/server/reachable-installations", () => ({
  resolveReachableInstallationIdsDetailed: (...a: unknown[]) =>
    mockResolveReachable(...a),
  resolveOwningInstallationForRepoDetailed: (...a: unknown[]) =>
    mockResolveOwning(...a),
}));
vi.mock("@/server/auto-sync-trigger", () => ({
  triggerHeadlessSync: vi.fn(async () => {}),
}));
vi.mock("@/server/github-login", () => ({
  resolveGithubLoginForUser: vi.fn(async () => ({ ok: true, login: "synthetic-caller" })),
}));
vi.mock("@/server/repo-connect-guard", () => ({
  evaluateRepoConnect: (...a: unknown[]) => mockEvaluateRepoConnect(...a),
}));

import { POST } from "../app/api/repo/setup/route";
import { createServiceClient as mockCreateServiceClient } from "@/lib/supabase/server";

const OTHER_USER = "99999999-9999-9999-9999-999999999999";
// Tracks whether the cloning-flip UPDATE on `workspaces` was issued.
let cloningFlipCalled = false;

function setupServiceClient() {
  cloningFlipCalled = false;
  mockServiceFrom.mockImplementation((table: string) => {
    if (table === "users") {
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({
              data: { email: "u@example.com" },
              error: null,
            }),
          }),
        }),
      };
    }
    if (table === "workspaces") {
      return {
        update: () => {
          const chain: Record<string, unknown> = {
            eq: () => chain,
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

describe("POST /api/repo/setup — connect-time block mapping", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    _resetRepoBindRateLimitsForTesting();
    mockValidateOrigin.mockReturnValue({
      valid: true,
      origin: "https://app.soleur.ai",
    });
    mockGetUser.mockResolvedValue({
      data: { user: { id: "user-1", email: "u@example.com" } },
    });
    mockRpc.mockResolvedValue({ data: true, error: null }); // owner-gate
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: "user-1",
    });
    mockResolveReachable.mockResolvedValue({
      ids: [42],
      membershipIds: [],
      membershipDegraded: false,
      loginLookupDegraded: false,
    });
    mockResolveOwning.mockResolvedValue({ outcome: "owned", installId: 42 });
    mockProvisionWorkspaceWithRepo.mockResolvedValue("/workspaces/user-1");
    mockWriteRepoColsToWorkspace.mockResolvedValue(undefined);
    mockWriteRepoCloningFlipToWorkspace.mockImplementation(
      async (_service: unknown, _workspaceId: string, patch: Record<string, unknown>) => {
        if (patch.repo_status === "cloning") cloningFlipCalled = true;
        return { data: { id: "user-1" }, error: null };
      },
    );
    setupServiceClient();
  });

  test("ok → 200 cloning, flip reached", async () => {
    mockEvaluateRepoConnect.mockResolvedValue({ outcome: "ok" });
    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ status: "cloning" });
    expect(cloningFlipCalled).toBe(true);
    expect(mockWriteRepoCloningFlipToWorkspace).toHaveBeenCalledTimes(1);
  });

  test("AC2 switch → 409 carries existingWorkspaceId, flip NOT reached", async () => {
    mockEvaluateRepoConnect.mockResolvedValue({
      outcome: "switch",
      code: "workspace_switch_required",
      existingWorkspaceId: "user-1",
      canRequestJoin: false,
    });
    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    expect(res.status).toBe(409);
    const body = await res.json();
    expect(body.outcome).toBe("switch");
    expect(body.code).toBe("workspace_switch_required");
    expect(body.existingWorkspaceId).toBe("user-1");
    expect(cloningFlipCalled).toBe(false);
  });

  test("AC1/AC4 decline → 409 generic, flip NOT reached, no id leak", async () => {
    mockEvaluateRepoConnect.mockResolvedValue({
      outcome: "decline",
      code: "repo_connect_blocked",
      canRequestJoin: false,
    });
    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    expect(res.status).toBe(409);
    const body = await res.json();
    expect(body).toEqual({
      outcome: "decline",
      code: "repo_connect_blocked",
      canRequestJoin: false,
      error: "This repository can't be connected.",
    });
    expect(cloningFlipCalled).toBe(false);
    // Security P1: the decline response never carries a workspace/user reference.
    const serialized = JSON.stringify(body);
    expect(serialized).not.toContain(OTHER_USER);
    expect(serialized).not.toContain("existingWorkspaceId");
    expect(serialized).not.toContain("founderId");
  });

  test("rate limit: five requests pass the limiter to URL validation; the sixth returns 429 after auth before service, GitHub or writes", async () => {
    const statuses: number[] = [];
    for (let index = 0; index < 5; index += 1) {
      const response = await POST(
        makeRequest({ repoUrl: "https://gitlab.com/synthetic-org/synthetic-repo" }),
      );
      statuses.push(response.status);
      expect(await response.json()).toEqual({ error: "Invalid GitHub repository URL" });
    }
    expect(statuses).toEqual([400, 400, 400, 400, 400]);
    expect(mockCreateServiceClient).not.toHaveBeenCalled();

    vi.clearAllMocks();
    const sixth = await POST(
      makeRequest({ repoUrl: "https://gitlab.com/synthetic-org/synthetic-repo" }),
    );

    expect(sixth.status).toBe(429);
    expect(await sixth.json()).toEqual({
      error: "Too many requests. Please wait before trying again.",
    });
    expect(mockGetUser).toHaveBeenCalledTimes(1);
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
    expect(mockRpc).not.toHaveBeenCalled();
    expect(mockServiceFrom).not.toHaveBeenCalled();
    expect(mockResolveReachable).not.toHaveBeenCalled();
    expect(mockResolveOwning).not.toHaveBeenCalled();
    expect(mockEvaluateRepoConnect).not.toHaveBeenCalled();
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockWriteRepoCloningFlipToWorkspace).not.toHaveBeenCalled();
  });

  // AC4 cross-sub-case byte-identity is proven where it actually varies: at the
  // GUARD level (test/repo-connect-guard.test.ts asserts every decline sub-case —
  // different-user / own-not-ready / ambiguous / db-error — `toEqual` the single
  // shared DECLINE shape). The route only ever receives one `{ outcome: "decline" }`
  // shape and maps it to the fixed body asserted by the "AC1/AC4 decline" test
  // above (exact `toEqual`), so the route structurally cannot introduce sub-case
  // variance. A route-level replay of one mocked result 3× would be tautological,
  // so it is intentionally omitted rather than asserted vacuously.
});
