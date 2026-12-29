import { describe, test, expect, vi, beforeEach } from "vitest";
import type { NewAgentSessionsPausedRead } from "@/lib/feature-flags/server";
import { _resetRepoBindRateLimitsForTesting } from "@/server/repo-bind-rate-limit";

// #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// POST /api/repo/setup is a NEW-session-class write that starts an unawaited
// background `provisionWorkspaceWithRepo` clone + `triggerHeadlessSync`.
// Contract:
//   - fail-closed 503 on authoritative paused:true OR unknown flag; zero exemption
//   - `trackSessionStart()` registered BEFORE `quietWindowRefusal`, released in
//     `finally` on early returns and held across the background clone + sync
//     until `.finally()` settles (success, reap, or error).

const {
  mockReadPausedDetailed,
  mockTriggerHeadlessSync,
} = vi.hoisted(() => ({
  mockReadPausedDetailed: vi.fn<() => Promise<NewAgentSessionsPausedRead>>(),
  mockTriggerHeadlessSync: vi.fn(async () => "started"),
}));

vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  readNewAgentSessionsPausedDetailed: mockReadPausedDetailed,
}));

const mockGetUser = vi.fn();
const mockRpc = vi.fn();
const mockServiceFrom = vi.fn();
const mockValidateOrigin = vi.fn();
const mockProvisionWorkspaceWithRepo = vi.fn();
const mockWriteRepoColsToWorkspace = vi.fn();
const mockWriteRepoCloningFlipToWorkspace = vi.fn();
const mockClearKbSyncHeldCols = vi.fn(async (..._a: unknown[]) => {});
const mockCheckBindingAuthority = vi.fn();
const mockResolveActiveWorkspace = vi.fn();
const mockEvaluateRepoConnect = vi.fn();

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({
    auth: { getUser: mockGetUser },
    rpc: mockRpc,
  }),
  createServiceClient: () => ({ from: mockServiceFrom }),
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
  clearKbSyncHeldCols: (...a: unknown[]) => mockClearKbSyncHeldCols(...a),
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
vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
  warnSilentFallback: vi.fn(),
  mirrorWarnWithDebounce: vi.fn(),
  infoSilentFallback: vi.fn(),
}));
vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => id,
}));
vi.mock("@sentry/nextjs", () => ({
  captureException: vi.fn(),
  withIsolationScope: (fn: () => void) => fn(),
  getCurrentScope: () => ({ setUser: vi.fn() }),
}));
vi.mock("@/server/reachable-installations", () => ({
  BINDING_AUTHORITY_DEADLINE_MS: 20_000,
  checkBindingAuthority: (...a: unknown[]) =>
    mockCheckBindingAuthority(...a),
}));
vi.mock("@/server/auto-sync-trigger", () => ({
  triggerHeadlessSync: mockTriggerHeadlessSync,
}));
vi.mock("@/server/github-login", () => ({
  resolveGithubLoginForUser: vi.fn(async () => ({ ok: true, login: "synthetic-caller" })),
}));
vi.mock("@/server/repo-connect-guard", () => ({
  evaluateRepoConnect: (...a: unknown[]) => mockEvaluateRepoConnect(...a),
}));

import { POST } from "../app/api/repo/setup/route";
import {
  QUIET_WINDOW_MESSAGE,
  inFlightStartCount,
  __resetQuietWindowCountersForTests,
} from "@/server/quiet-window";
import { isWorkspaceBeingProvisioned, runExclusiveReap } from "@/server/workspace-reap-guard";
import { WorkspaceReapInProgressError } from "@/server/workspace-reap-error";
import * as SentryMod from "@sentry/nextjs";
import { reportSilentFallback } from "@/server/observability";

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
        update: () => ({
          eq: async () => ({ error: null }),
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

describe("POST /api/repo/setup — quiet-window kill-switch & background start tracking (#8211, Ref #14081)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    _resetRepoBindRateLimitsForTesting();
    __resetQuietWindowCountersForTests();
    mockReadPausedDetailed.mockResolvedValue({ status: "authoritative", paused: false });
    mockTriggerHeadlessSync.mockResolvedValue("started");
    mockValidateOrigin.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    mockGetUser.mockResolvedValue({ data: { user: { id: "user-1", email: "u@example.com" } } });
    mockRpc.mockResolvedValue({ data: true, error: null });
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: "user-1" });
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "owned", installId: 42 });
    mockProvisionWorkspaceWithRepo.mockResolvedValue("/workspaces/user-1");
    mockWriteRepoColsToWorkspace.mockResolvedValue(undefined);
    mockWriteRepoCloningFlipToWorkspace.mockImplementation(
      async (_service: unknown, _workspaceId: string, patch: Record<string, unknown>) => {
        if (patch.repo_status === "cloning") cloningFlipCalled = true;
        return { data: { id: "user-1" }, error: null };
      },
    );
    mockEvaluateRepoConnect.mockResolvedValue({ outcome: "ok" });
    setupServiceClient();
  });

  test("authoritative paused:true -> 503 + maintenance message + Retry-After; in-flight count tracked before gate and released", async () => {
    let observedInFlightDuringGate = -1;
    mockReadPausedDetailed.mockImplementation(async () => {
      observedInFlightDuringGate = inFlightStartCount();
      return { status: "authoritative", paused: true };
    });

    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));

    expect(observedInFlightDuringGate).toBeGreaterThanOrEqual(1);
    expect(inFlightStartCount()).toBe(0);
    expect(res.status).toBe(503);
    expect(res.headers.get("Retry-After")).toBe("300");
    expect(await res.json()).toEqual({ error: QUIET_WINDOW_MESSAGE, code: "quiet_window" });
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
    expect(cloningFlipCalled).toBe(false);
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
    expect(mockServiceFrom).not.toHaveBeenCalled();
  });

  test("unknown flag (fallback / no-client) fails CLOSED with 503 and releases in-flight count", async () => {
    mockReadPausedDetailed.mockResolvedValue({ status: "unknown", reason: "fallback" });

    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));

    expect(res.status).toBe(503);
    expect(inFlightStartCount()).toBe(0);
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();
  });

  test("synthetic exemption disabled: even the configured UUID is refused 503 while paused", async () => {
    const EXEMPT = "0b8f6f1e-3c1d-4a53-9a55-5b6f7c8d9e01";
    const OTHER = "1c9a7a2f-4d2e-4b64-8b66-6c7a8d9e0f12";
    mockReadPausedDetailed.mockResolvedValue({ status: "authoritative", paused: true });
    process.env.QUIET_WINDOW_EXEMPT_USER_ID = EXEMPT;
    try {
      mockGetUser.mockResolvedValue({ data: { user: { id: EXEMPT, email: "s@example.com" } } });
      mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: EXEMPT });
      const refusedExempt = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
      expect(refusedExempt.status).toBe(503);
      expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();

      mockGetUser.mockResolvedValue({ data: { user: { id: OTHER, email: "o@example.com" } } });
      const refusedOther = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
      expect(refusedOther.status).toBe(503);
      expect(inFlightStartCount()).toBe(0);
    } finally {
      delete process.env.QUIET_WINDOW_EXEMPT_USER_ID;
    }
  });

  test("unauthenticated still 401 (the gate does not precede auth)", async () => {
    mockReadPausedDetailed.mockResolvedValue({ status: "authoritative", paused: true });
    mockGetUser.mockResolvedValue({ data: { user: null } });

    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));

    expect(res.status).toBe(401);
    expect(inFlightStartCount()).toBe(0);
  });

  test("background clone + triggerHeadlessSync handoff: inFlightStartCount stays >= 1 after POST returns until clone and sync complete", async () => {
    let resolveClone!: (path: string) => void;
    let resolveSync!: (outcome: string) => void;
    mockProvisionWorkspaceWithRepo.mockImplementation(
      () => new Promise<string>((r) => { resolveClone = r; }),
    );
    mockTriggerHeadlessSync.mockImplementation(
      () => new Promise<string>((r) => { resolveSync = r; }),
    );

    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    expect(res.status).toBe(200);
    expect(cloningFlipCalled).toBe(true);
    // Still >= 1 while the unawaited background clone is running!
    expect(inFlightStartCount()).toBe(1);

    resolveClone("/workspaces/user-1");
    await vi.waitFor(() => expect(mockTriggerHeadlessSync).toHaveBeenCalledTimes(1));
    // Still >= 1 while triggerHeadlessSync is running!
    expect(inFlightStartCount()).toBe(1);

    resolveSync("started");
    await vi.waitFor(() => expect(inFlightStartCount()).toBe(0));
  });

  test("a reap of THIS workspace in flight -> calm retryable 409, lock and clone untouched, in-flight count released; after it settles -> 200", async () => {
    let release!: () => void;
    const reaping = runExclusiveReap("user-1", () => new Promise<void>((r) => (release = r)));

    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));

    expect(res.status).toBe(409);
    expect(inFlightStartCount()).toBe(0);
    expect(res.headers.get("Retry-After")).toBe("5");
    expect(await res.json()).toEqual({ error: "Setup already in progress" });
    expect(cloningFlipCalled).toBe(false);
    expect(mockProvisionWorkspaceWithRepo).not.toHaveBeenCalled();

    release();
    await reaping;
    const after = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    expect(after.status).toBe(200);
    expect(mockProvisionWorkspaceWithRepo).toHaveBeenCalledTimes(1);
    await vi.waitFor(() => expect(inFlightStartCount()).toBe(0));
  });

  test("a reap that registers AFTER the guard check (provision refuses in the background): calm, no Sentry, disconnect restored, in-flight released", async () => {
    mockProvisionWorkspaceWithRepo.mockRejectedValue(new WorkspaceReapInProgressError());

    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    expect(res.status).toBe(200);
    await vi.waitFor(() => expect(inFlightStartCount()).toBe(0));

    expect(vi.mocked(reportSilentFallback)).not.toHaveBeenCalled();
    expect(vi.mocked(SentryMod.captureException)).not.toHaveBeenCalled();
    const writes = mockWriteRepoColsToWorkspace.mock.calls.map((c) => c[2] as Record<string, unknown>);
    expect(writes).toHaveLength(1);
    expect(writes[0]).toEqual({
      github_installation_id: null,
      repo_url: null,
      repo_status: "not_connected",
      repo_last_synced_at: null,
      repo_error: null,
    });
    expect(writes.some((w) => w.repo_status === "error")).toBe(false);
    expect(mockClearKbSyncHeldCols).toHaveBeenCalledTimes(2);
    expect(mockClearKbSyncHeldCols.mock.calls[1]).toEqual([expect.anything(), "user-1"]);
    expect(mockWriteRepoColsToWorkspace.mock.invocationCallOrder.at(-1)!).toBeLessThan(
      mockClearKbSyncHeldCols.mock.invocationCallOrder[1],
    );
  });

  test("any OTHER background provisioning failure is reported, written as error, and releases in-flight count", async () => {
    mockProvisionWorkspaceWithRepo.mockRejectedValue(new Error("clone blew up"));

    await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    await vi.waitFor(() => expect(inFlightStartCount()).toBe(0));

    expect(vi.mocked(reportSilentFallback)).toHaveBeenCalledTimes(1);
    const writes = mockWriteRepoColsToWorkspace.mock.calls.map((c) => c[2] as Record<string, unknown>);
    expect(writes[0].repo_status).toBe("error");
  });

  test("a reap of ANOTHER workspace does not block this one", async () => {
    let release!: () => void;
    const reaping = runExclusiveReap("someone-else", () => new Promise<void>((r) => (release = r)));
    const res = await POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    expect(res.status).toBe(200);
    await vi.waitFor(() => expect(inFlightStartCount()).toBe(0));
    release();
    await reaping;
  });

  // #14806 (cto-ruling-pr-1b-1.md Q3): the hold that keeps a session start on this host from deleting the new copy.
  describe("the setup hold", () => {
    const post = () => POST(makeRequest({ repoUrl: "https://github.com/synthetic-org/synthetic-repo" }));
    const held = () => isWorkspaceBeingProvisioned("user-1");

    test("taken before the row changes, kept while the clone runs, released before the first sync starts", async () => {
      let heldAtFlip: boolean | undefined;
      mockWriteRepoCloningFlipToWorkspace.mockImplementation(async () => {
        heldAtFlip = held();
        return { data: { id: "user-1" }, error: null };
      });
      let resolveClone!: (path: string) => void;
      let heldAtSync: boolean | undefined;
      mockProvisionWorkspaceWithRepo.mockImplementation(() => new Promise<string>((r) => (resolveClone = r)));
      // The sync is a session: held, it could not replace this host's session copy of the earlier repository.
      mockTriggerHeadlessSync.mockImplementation(async () => {
        heldAtSync = held();
        return "started";
      });
      expect((await post()).status).toBe(200);
      expect(heldAtFlip).toBe(true);
      expect(held()).toBe(true);
      resolveClone("/workspaces/user-1");
      await vi.waitFor(() => expect(mockTriggerHeadlessSync).toHaveBeenCalledTimes(1));
      expect(heldAtSync).toBe(false);
      expect(held()).toBe(false);
    });

    test.each([
      ["the lock is taken", () => mockWriteRepoCloningFlipToWorkspace.mockResolvedValue({ data: null, error: null })],
      ["the write fails", () => mockWriteRepoCloningFlipToWorkspace.mockResolvedValue({ data: null, error: new Error("db") })],
      ["the write throws", () => mockWriteRepoCloningFlipToWorkspace.mockRejectedValue(new Error("db"))],
      ["the clone fails", () => mockProvisionWorkspaceWithRepo.mockRejectedValue(new Error("clone"))],
    ])("released when %s", async (_n, arrange) => {
      arrange();
      await post().catch(() => undefined);
      expect(mockWriteRepoCloningFlipToWorkspace).toHaveBeenCalled();
      await vi.waitFor(() => expect(held()).toBe(false));
    });
  });
});
