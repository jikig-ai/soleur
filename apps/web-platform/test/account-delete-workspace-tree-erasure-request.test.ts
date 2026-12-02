import { describe, test, expect, vi, beforeEach } from "vitest";

// The 8-hex id prefix is pepper-keyed (CTO D4): set one before observability.ts reads it at module init.
vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "test-pepper-account-delete";
});

// #13364 (AC-8, CTO B-10): account deletion records ONE cross-host workspace-tree erasure request
// (record_workspace_tree_erasure_request) BEFORE its local reap, never reads the host roster, and fails
// CLOSED when the write fails 3 times: the named refusal string + op=workspace-tree-erasure
// kind=ledger-write-failed, and nothing after the write runs (no reap, no auth delete).

const mockFrom = vi.fn();
const mockRpc = vi.fn();
const mockAuth = { admin: { getUserById: vi.fn(), deleteUser: vi.fn() } };
const mockStorageFrom = vi.fn();
const mockReap = vi.fn();
const mockRoster = vi.fn(() => ({}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({ from: mockFrom, rpc: mockRpc, auth: mockAuth, storage: { from: mockStorageFrom } }),
}));
const mockAbortUser = vi.fn();
const mockAbortWorkspace = vi.fn();
const mockRemoveGit = vi.fn();
vi.mock("@/server/agent-runner", () => ({ abortAllUserSessions: (...a: unknown[]) => mockAbortUser(...a) }));
vi.mock("@/server/agent-session-registry", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/agent-session-registry")>()),
  abortAllSessionsForWorkspace: (...a: unknown[]) => mockAbortWorkspace(...a),
}));
vi.mock("@/server/workspace", () => ({
  reapWorkspaceTenantArtifacts: (...a: unknown[]) => mockReap(...a),
  purgeWorkspaceLogoObjects: (...a: unknown[]) => mockPurgeLogo(...a),
}));
const mockPurgeLogo = vi.fn();
vi.mock("@/server/git-data-replication", () => ({
  removeGitDataRepo: (...a: unknown[]) => mockRemoveGit(...a),
}));
vi.mock("@/server/host-roster", () => ({ loadHostRoster: () => mockRoster() }));
const mockReport = vi.fn();
const mockWarn = vi.fn();
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: (...args: unknown[]) => mockReport(...args),
  warnSilentFallback: (...args: unknown[]) => mockWarn(...args),
}));
// Captures account-delete's pino child logger (the Better Stack path), keyed by child context.
const logCalls: { ctx: string; level: string; args: unknown[] }[] = [];
vi.mock("@/server/logger", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/logger")>();
  return {
    ...actual,
    createChildLogger: (ctx: string) => {
      const real = actual.createChildLogger(ctx);
      const wrap = (level: "info" | "warn" | "error" | "debug") => (...args: unknown[]) => {
        logCalls.push({ ctx, level, args });
        return (real[level] as (...a: unknown[]) => void)(...args);
      };
      return { ...real, info: wrap("info"), warn: wrap("warn"), error: wrap("error"), debug: wrap("debug") };
    },
  };
});

import { ART17_ERASURE_FEATURE, ART17_WORKSPACE_TREE_ERASURE_OP, deleteAccount } from "../server/account-delete";
import { UID, setupAccountDeleteFakes } from "./helpers/account-delete-ledger-fakes";

const REQUEST_RPC = "record_workspace_tree_erasure_request";
const requestCalls = () => mockRpc.mock.calls.filter((c) => c[0] === REQUEST_RPC);

describe("deleteAccount -> workspace-tree erasure request (#13364)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
    mockRemoveGit.mockReset().mockResolvedValue({ status: "skipped" });
    setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom });
  });

  test("writes exactly one request row, BEFORE the local reap, and never reads the roster", async () => {
    const order: string[] = [];
    mockRpc.mockImplementation(async (name: string) => {
      order.push(`rpc:${name}`);
      return { data: null, error: null };
    });
    mockReap.mockImplementation(async () => {
      order.push("reap");
    });
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    // solo (no other member): no retained reason, so the call also binds the 195 one-arg signature
    expect(requestCalls()).toEqual([[REQUEST_RPC, { p_workspace_id: UID }]]);
    expect(order.indexOf(`rpc:${REQUEST_RPC}`)).toBeGreaterThan(-1);
    expect(order.indexOf(`rpc:${REQUEST_RPC}`)).toBeLessThan(order.indexOf("reap"));
    expect(mockRoster).not.toHaveBeenCalled();
    expect(mockReap).toHaveBeenCalledWith(UID);
  });

  test("a transient failure is retried; the deletion proceeds once a later attempt succeeds", async () => {
    let n = 0;
    mockRpc.mockImplementation(async (name: string) => {
      if (name === REQUEST_RPC && ++n < 3) return { data: null, error: { message: "connection reset" } };
      return { data: null, error: null };
    });
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(requestCalls()).toHaveLength(3);
  });

  test("3 failed attempts fail the deletion CLOSED with the named error and kind=ledger-write-failed; nothing is deleted", async () => {
    mockRpc.mockImplementation(async (name: string) =>
      name === REQUEST_RPC ? { data: null, error: { message: "boom" } } : { data: null, error: null },
    );
    const result = await deleteAccount(UID, "t@example.test");
    expect(result).toEqual({
      success: false,
      error: "Account deletion failed at workspace-erasure-record. Please try again.",
    });
    expect(requestCalls()).toHaveLength(3);
    expect(mockReap).not.toHaveBeenCalled();
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    const events = mockReport.mock.calls.filter(
      (c) => (c[1] as { op?: string; tags?: Record<string, string> }).tags?.kind === "ledger-write-failed",
    );
    expect(events).toHaveLength(1);
    expect(events[0][0]).toBeNull();
    expect(events[0][1]).toMatchObject({
      feature: ART17_ERASURE_FEATURE,
      op: ART17_WORKSPACE_TREE_ERASURE_OP,
      tags: { kind: "ledger-write-failed" },
    });
    // the event carries an 8-hex hash prefix and a closed cause word, never the raw id (CLO L1)
    expect(JSON.stringify(events[0][1])).not.toContain(UID);
    expect((events[0][1] as { extra: Record<string, unknown> }).extra).toMatchObject({
      workspaceIdHashPrefix: expect.stringMatching(/^[0-9a-f]{8}$/),
      attempts: 3,
      cause: "rpc_error",
    });
    // the refusal claims nothing was deleted
    expect(result.error).not.toMatch(/deleted|erased|removed/i);
  });

  test("a hung write counts as a failed attempt (bounded), still failing closed", async () => {
    vi.useFakeTimers();
    try {
      mockRpc.mockImplementation((name: string) =>
        name === REQUEST_RPC ? new Promise(() => {}) : Promise.resolve({ data: null, error: null }),
      );
      const p = deleteAccount(UID, "t@example.test");
      await vi.advanceTimersByTimeAsync(3 * 5_000 + 100);
      const result = await p;
      expect(result.success).toBe(false);
      expect(mockReap).not.toHaveBeenCalled();
    } finally {
      vi.useRealTimers();
    }
  });
});

// ---------------------------------------------------------------------------------------------------
// E1 (CLO co-member ruling, CTO D1; PR #13387 review). The membership read and the request write run BEFORE
// anything is deleted (before the DSAR-job abort of step 1.5). Members remain -> the workspace is RETAINED.
// ---------------------------------------------------------------------------------------------------
const OTHER = "9b2c1d3e-4f50-4617-8829-30a1b2c3d4e5";

/** Wire workspace_members to a membership list (or a read failure); every other table keeps the happy fakes. */
function withMembers(members: { user_id: string }[] | { error: { message: string } } | "throw", calls?: string[]) {
  const base = mockFrom.getMockImplementation()!;
  mockFrom.mockImplementation((table: string) => {
    calls?.push(`from:${table}`);
    if (table !== "workspace_members") return base(table);
    return {
      ...base(table),
      select: () => ({
        eq: async () => {
          if (members === "throw") throw new Error(`socket hang up ${UID}`);
          if ("error" in members) return { data: null, count: null, error: members.error };
          return { data: members, count: members.length, error: null };
        },
      }),
    };
  });
}

describe("deleteAccount -> co-member retention and the pre-deletion membership read (E1)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
    mockRemoveGit.mockReset().mockResolvedValue({ status: "erased" });
    mockPurgeLogo.mockReset().mockResolvedValue(undefined);
    mockWarn.mockReset();
    logCalls.length = 0;
    setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom });
  });

  test("the membership read and the request write both run BEFORE step 1.5 (the DSAR-job abort)", async () => {
    const order: string[] = [];
    withMembers([{ user_id: UID }], order);
    mockRpc.mockImplementation(async (name: string) => {
      order.push(`rpc:${name}`);
      return { data: 0, error: null };
    });
    await deleteAccount(UID, "t@example.test");
    const members = order.indexOf("from:workspace_members");
    const record = order.indexOf(`rpc:${REQUEST_RPC}`);
    const dsar = order.indexOf("from:dsar_export_jobs");
    expect(members).toBeGreaterThan(-1);
    expect(record).toBeGreaterThan(members);
    expect(dsar).toBeGreaterThan(record);
  });

  for (const [label, failure] of [
    ["an error", { error: { message: `permission denied ${UID}` } }],
    ["a throw", "throw"],
  ] as const) {
    test(`a membership read failure (${label}) refuses the deletion before ANYTHING is deleted or recorded`, async () => {
      const order: string[] = [];
      withMembers(failure as never, order);
      const result = await deleteAccount(UID, "t@example.test");
      expect(result).toEqual({ success: false, error: "Account deletion failed at workspace-membership-read. Please try again." });
      expect(requestCalls()).toHaveLength(0);
      expect(order).not.toContain("from:dsar_export_jobs");
      expect(mockAbortUser).not.toHaveBeenCalled();
      expect(mockReap).not.toHaveBeenCalled();
      expect(mockRemoveGit).not.toHaveBeenCalled();
      expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
      const ev = mockReport.mock.calls.filter((c) => (c[1] as { tags?: Record<string, string> }).tags?.kind === "membership-read-failed");
      expect(ev).toHaveLength(1);
      expect(ev[0][0]).toBeNull();
      expect(ev[0][1]).toMatchObject({ feature: ART17_ERASURE_FEATURE, op: ART17_WORKSPACE_TREE_ERASURE_OP });
      expect(JSON.stringify(ev[0][1])).not.toContain(UID);
    });
  }

  test("members remain: RETAINED request, no tree/store/transcript/logo purge, only the user's own sessions", async () => {
    withMembers([{ user_id: UID }, { user_id: OTHER }]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(result.gitDataErasurePending).toBeFalsy();
    expect(requestCalls()).toEqual([[REQUEST_RPC, { p_workspace_id: UID, p_retained_reason: "workspace_has_members" }]]);
    expect(mockReap).not.toHaveBeenCalled();
    expect(mockRemoveGit).not.toHaveBeenCalled();
    // the logo is content of the surviving workspace (same rationale as the CLO co-member ruling)
    expect(mockPurgeLogo).not.toHaveBeenCalled();
    expect(mockAbortUser).toHaveBeenCalledWith(UID);
    expect(mockAbortWorkspace).not.toHaveBeenCalled();
    expect(mockAuth.admin.deleteUser).toHaveBeenCalled();
  });

  test("members remain: kind=retained-members-remain is ONE info log line (Better Stack), never a Sentry event", async () => {
    withMembers([{ user_id: UID }, { user_id: OTHER }]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    // An expected outcome: the op-only art17_workspace_tree_erasure_incomplete rule would email an Art. 17 alarm.
    const sentryCalls = [...mockReport.mock.calls, ...mockWarn.mock.calls];
    expect(sentryCalls.filter((c) => JSON.stringify(c).includes("retained"))).toEqual([]);
    const lines = logCalls.filter((l) => JSON.stringify(l.args).includes("retained-members-remain"));
    expect(lines).toHaveLength(1);
    expect(lines[0].ctx).toBe("account-delete");
    expect(lines[0].level).toBe("info");
    expect(lines[0].args[0]).toEqual({
      kind: "retained-members-remain",
      workspaceIdHashPrefix: expect.stringMatching(/^[0-9a-f]{8}$/),
    });
    const serialized = JSON.stringify(lines[0].args);
    expect(serialized).not.toContain(UID);
    expect(serialized).not.toContain(OTHER);
  });

  test("a failed RETAINED request write still fails closed (nothing deleted)", async () => {
    withMembers([{ user_id: OTHER }]);
    mockRpc.mockImplementation(async (name: string) =>
      name === REQUEST_RPC ? { data: null, error: { message: "boom" } } : { data: 0, error: null },
    );
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    expect(logCalls.some((l) => JSON.stringify(l.args).includes("retained-members-remain"))).toBe(false);
  });

  test("solo (only the user's own row): the workspace's sessions are aborted (workspace-keyed, CTO D1), then the reap and the store erasure run", async () => {
    withMembers([{ user_id: UID }]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(mockAbortWorkspace).toHaveBeenCalledWith(UID);
    expect(mockAbortUser).toHaveBeenCalledWith(UID);
    expect(mockReap).toHaveBeenCalledWith(UID);
    expect(mockRemoveGit).toHaveBeenCalledWith(UID);
    expect(mockPurgeLogo).toHaveBeenCalledWith(UID, expect.anything());
    expect(logCalls.some((l) => JSON.stringify(l.args).includes("retained-members-remain"))).toBe(false);
  });

  test("the reap-failure report names the real reaper, not the stale deleteWorkspace", async () => {
    withMembers([]);
    mockReap.mockRejectedValue(new Error("boom"));
    await deleteAccount(UID, "t@example.test");
    const ev = mockReport.mock.calls.find((c) => /workspace tree erasure failed/.test(String((c[1] as { message?: string }).message)));
    expect(String((ev?.[1] as { message: string }).message)).toMatch(/reapWorkspaceTenantArtifacts did not reap every tenant artifact/);
    expect(String((ev?.[1] as { message: string }).message)).not.toMatch(/deleteWorkspace/);
  });
});

