import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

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
/**
 * R4-2: step 3.0's ONE call (migration 197 revoke_invitations_and_read_members) is routed to its own mock, so it
 * answers the membership the test scripted (withMemberReads) whatever the test does with mockRpc.
 */
const REVOKE_RPC = "revoke_invitations_and_read_members";
const mockRevoke = vi.fn();
const mockAuth = { admin: { getUserById: vi.fn(), deleteUser: vi.fn() } };
const mockStorageFrom = vi.fn();
const mockReap = vi.fn();
const mockRoster = vi.fn(() => ({}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    from: mockFrom,
    rpc: (name: string, args: unknown) => (name === REVOKE_RPC ? mockRevoke(name, args) : mockRpc(name, args)),
    auth: mockAuth,
    storage: { from: mockStorageFrom },
  }),
}));
const mockAbortUser = vi.fn();
const mockAbortWorkspace = vi.fn();
const mockWaitWorkspace = vi.fn(async () => ({ drained: true, waitedMs: 0 }));
const mockWaitUser = vi.fn(async () => ({ drained: true, waitedMs: 0 }));
const mockRemoveGit = vi.fn();
vi.mock("@/server/agent-runner", () => ({ abortAllUserSessions: (...a: unknown[]) => mockAbortUser(...a) }));
vi.mock("@/server/agent-session-registry", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/agent-session-registry")>()),
  abortAllSessionsForWorkspace: (...a: unknown[]) => mockAbortWorkspace(...a),
  waitForWorkspaceSessionsToDeregister: (...a: unknown[]) => mockWaitWorkspace(...(a as [])),
  waitForUserSessionsToDeregister: (...a: unknown[]) => mockWaitUser(...(a as [])),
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
// (#13891, CLO L1) the user's host-only git-data markers, in every workspace on this host
const mockRemoveMarkers = vi.fn((..._a: unknown[]) => ({ failed: 0 }));
vi.mock("@/server/git-data-markers", () => ({
  removeUserGitDataMarkers: (...a: unknown[]) => mockRemoveMarkers(...a),
}));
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

/**
 * The plain stdout lines account-delete writes (vector.toml ships non-JSON stdout lines but drops pino JSON below
 * level 40, so an INFO pino line would never reach Better Stack). Spied per test.
 */
let stdoutLines: string[] = [];
function spyStdout(): void {
  stdoutLines = [];
  const real = process.stdout.write.bind(process.stdout);
  vi.spyOn(process.stdout, "write").mockImplementation(((chunk: unknown, ...rest: unknown[]) => {
    if (typeof chunk === "string" && chunk.startsWith("workspace_tree_erasure_retained ")) {
      stdoutLines.push(chunk);
      return true;
    }
    return (real as (...a: unknown[]) => boolean)(chunk, ...rest);
  }) as typeof process.stdout.write);
}
const RETAINED_LINE = /^workspace_tree_erasure_retained kind=retained-members-remain workspace_hash_prefix=[0-9a-f]{8} phase=(pre-delete|pre-reap)\n$/;
import { UID, setupAccountDeleteFakes } from "./helpers/account-delete-ledger-fakes";

const REQUEST_RPC = "record_workspace_tree_erasure_request";
/** The revoke + member read's row for these members (the user's own row included, as the RPC returns it). */
const revokeRow = (memberIds: string[], revoked = 0) => ({ data: [{ revoked, member_user_ids: memberIds }], error: null });
const revokeCalls = () => mockRevoke.mock.calls;
beforeEach(() => {
  // default: solo at step 3.0 (only the user's own row), no pending invitation
  mockRevoke.mockReset().mockResolvedValue(revokeRow([UID]));
});
afterEach(() => {
  vi.restoreAllMocks();
});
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

type MemberRead = { user_id: string }[] | { error: { message: string } } | "throw";
/** Every membership read, as the selector account-delete sent (strict fake below). */
const memberSelectors: string[] = [];

/**
 * Wire workspace_members STRICTLY: the membership read must be exactly `select("user_id").eq("workspace_id", UID)`;
 * any other selector answers an error (so a drifted query cannot pass on a permissive fake). The n-th read gets
 * reads[n] (the last repeats). The step-3.9 ordering-guard count probe keeps the happy fake. Every other table too.
 * R4-2: step 3.0's re-read is the revoke_invitations_and_read_members RPC; it consumes the NEXT entry of the same
 * sequence (logged as `rpc:revoke_invitations_and_read_members`), so reads[0] is step 1.2 and reads[1] is step 3.0
 * (R5-1: step 3.0 runs on the solo path only; a kept-workspace path test never reaches it).
 */
function withMemberReads(reads: MemberRead[], calls?: string[]) {
  const base = mockFrom.getMockImplementation()!;
  let n = 0;
  mockRevoke.mockImplementation(async () => {
    calls?.push(`rpc:${REVOKE_RPC}`);
    const members = reads[Math.min(n++, reads.length - 1)];
    if (members === "throw") throw new Error(`socket hang up ${UID}`);
    if ("error" in members) return { data: null, error: members.error };
    return revokeRow(members.map((m) => m.user_id));
  });
  mockFrom.mockImplementation((table: string) => {
    calls?.push(`from:${table}`);
    if (table !== "workspace_members") return base(table);
    return {
      ...base(table),
      select: (cols: string, opts?: { count?: string; head?: boolean }) => {
        if (cols === "workspace_id" && opts?.head === true) return base(table).select(cols, opts); // ordering guard
        return {
          eq: async (col: string, val: string) => {
            const selector = `select(${JSON.stringify(cols)}${opts ? `,${JSON.stringify(opts)}` : ""}).eq(${col},${val === UID ? "UID" : val})`;
            memberSelectors.push(selector);
            calls?.push("read:workspace_members");
            if (cols !== "user_id" || opts !== undefined || col !== "workspace_id" || val !== UID) {
              return { data: null, count: null, error: { message: `unexpected membership selector ${selector}` } };
            }
            const members = reads[Math.min(n++, reads.length - 1)];
            if (members === "throw") throw new Error(`socket hang up ${UID}`);
            if ("error" in members) return { data: null, count: null, error: members.error };
            return { data: members, count: members.length, error: null };
          },
        };
      },
    };
  });
}
const withMembers = (members: MemberRead, calls?: string[]) => withMemberReads([members], calls);

describe("deleteAccount -> co-member retention and the pre-deletion membership read (E1)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
    mockRemoveGit.mockReset().mockResolvedValue({ status: "erased" });
    mockPurgeLogo.mockReset().mockResolvedValue(undefined);
    mockWarn.mockReset();
    mockWaitWorkspace.mockClear();
    logCalls.length = 0;
    memberSelectors.length = 0;
    setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom });
  });

  test("the membership read is exactly select(user_id).eq(workspace_id, the user's own id = the workspace id)", async () => {
    withMembers([{ user_id: UID }]);
    await deleteAccount(UID, "t@example.test");
    expect(memberSelectors.length).toBeGreaterThan(0);
    for (const s of memberSelectors) expect(s).toBe('select("user_id").eq(workspace_id,UID)');
  });

  test("the strict fake refuses a drifted selector (positive control: a wrong column reads as a failure)", async () => {
    withMembers([{ user_id: UID }]);
    const fake = mockFrom("workspace_members") as { select: (c: string) => { eq: (c: string, v: string) => Promise<{ error: unknown }> } };
    expect((await fake.select("*").eq("workspace_id", UID)).error).toBeTruthy();
    expect((await fake.select("user_id").eq("user_id", UID)).error).toBeTruthy();
    expect((await fake.select("user_id").eq("workspace_id", UID)).error).toBeNull();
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
    expect(mockWaitWorkspace).not.toHaveBeenCalled(); // the co-members' sessions are neither aborted nor drained
    expect(mockAuth.admin.deleteUser).toHaveBeenCalled();
    // members at the first read: nothing is reaped, so there is nothing to re-check before a reap
    expect(memberSelectors).toHaveLength(1);
    // R5-1: the kept-workspace path makes no step-3.0 call (no revoke: co-owners' invitations stay pending)
    expect(revokeCalls()).toEqual([]);
  });

  test("members remain: kind=retained-members-remain is ONE plain stdout line (it reaches Better Stack), never a Sentry event", async () => {
    spyStdout();
    withMembers([{ user_id: UID }, { user_id: OTHER }]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    // An expected outcome: the op-only art17_workspace_tree_erasure_incomplete rule would email an Art. 17 alarm.
    const sentryCalls = [...mockReport.mock.calls, ...mockWarn.mock.calls];
    expect(sentryCalls.filter((c) => JSON.stringify(c).includes("retained"))).toEqual([]);
    expect(stdoutLines).toHaveLength(1);
    expect(stdoutLines[0]).toMatch(RETAINED_LINE);
    expect(stdoutLines[0]).toMatch(/ phase=pre-delete\n$/);
    expect(stdoutLines[0]).not.toContain(UID);
    expect(stdoutLines[0]).not.toContain(OTHER);
    // not an INFO pino line: vector drops pino JSON below level 40, so it would never reach Better Stack
    expect(logCalls.some((l) => JSON.stringify(l.args).includes("retained-members-remain"))).toBe(false);
  });

  test("a failed RETAINED request write still fails closed (nothing deleted)", async () => {
    spyStdout();
    withMembers([{ user_id: OTHER }]);
    mockRpc.mockImplementation(async (name: string) =>
      name === REQUEST_RPC ? { data: null, error: { message: "boom" } } : { data: 0, error: null },
    );
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    expect(stdoutLines).toEqual([]);
  });

  test("solo (only the user's own row): the workspace's sessions are aborted (workspace-keyed, CTO D1), then the reap and the store erasure run", async () => {
    spyStdout();
    withMembers([{ user_id: UID }]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(mockAbortWorkspace).toHaveBeenCalledWith(UID);
    expect(mockWaitWorkspace).toHaveBeenCalledWith(UID); // the workspace-keyed drain (CTO D1)
    expect(mockAbortUser).toHaveBeenCalledWith(UID);
    expect(mockReap).toHaveBeenCalledWith(UID);
    expect(mockRemoveGit).toHaveBeenCalledWith(UID);
    expect(mockPurgeLogo).toHaveBeenCalledWith(UID, expect.anything());
    expect(stdoutLines).toEqual([]);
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

// ---------------------------------------------------------------------------------------------------
// R2-1 (fix round 2): a member who joins between the step-1.2 read and the local reap. account-delete re-reads
// the membership immediately before its reap and store removal; members now -> re-recorded RETAINED, no reap.
// ---------------------------------------------------------------------------------------------------
describe("deleteAccount -> the membership is re-read right before the local reap (R2-1)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
    mockRemoveGit.mockReset().mockResolvedValue({ status: "erased" });
    mockPurgeLogo.mockReset().mockResolvedValue(undefined);
    mockWarn.mockReset();
    mockWaitWorkspace.mockClear();
    logCalls.length = 0;
    memberSelectors.length = 0;
    setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom });
  });

  test("solo at both reads: the second read runs after the drains and before the reap, and the reap runs", async () => {
    const order: string[] = [];
    withMemberReads([[{ user_id: UID }], [{ user_id: UID }]], order);
    mockWaitWorkspace.mockImplementation(async () => (order.push("drain:workspace"), { drained: true, waitedMs: 0 }));
    mockReap.mockImplementation(async () => void order.push("reap"));
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(order.filter((o) => o === "read:workspace_members")).toHaveLength(1); // step 1.2
    const reRead = order.indexOf(`rpc:${REVOKE_RPC}`); // step 3.0 (R4-2: the revoke + member read, one call)
    expect(reRead).toBeGreaterThan(order.indexOf("read:workspace_members"));
    expect(reRead).toBeGreaterThan(order.indexOf("drain:workspace"));
    expect(reRead).toBeLessThan(order.indexOf("reap"));
    expect(requestCalls()).toEqual([[REQUEST_RPC, { p_workspace_id: UID }]]);
  });

  test("solo at step 1.2, a member at step 3: re-recorded RETAINED, no tree/store/logo removal, the deletion still completes", async () => {
    spyStdout();
    withMemberReads([[{ user_id: UID }], [{ user_id: UID }, { user_id: OTHER }]]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(result.gitDataErasurePending).toBeFalsy();
    expect(requestCalls()).toEqual([
      [REQUEST_RPC, { p_workspace_id: UID }],
      [REQUEST_RPC, { p_workspace_id: UID, p_retained_reason: "workspace_has_members" }],
    ]);
    expect(mockReap).not.toHaveBeenCalled();
    expect(mockRemoveGit).not.toHaveBeenCalled();
    expect(mockPurgeLogo).not.toHaveBeenCalled();
    expect(mockAuth.admin.deleteUser).toHaveBeenCalled();
    expect(stdoutLines).toHaveLength(1);
    expect(stdoutLines[0]).toMatch(RETAINED_LINE);
    expect(stdoutLines[0]).toMatch(/ phase=pre-reap\n$/);
    expect(stdoutLines[0]).not.toContain(UID);
    expect(stdoutLines[0]).not.toContain(OTHER);
  });

  for (const [label, failure] of [
    ["an error", { error: { message: `permission denied ${UID}` } }],
    ["a throw", "throw"],
  ] as const) {
    test(`a re-read failure (${label}) refuses the deletion before the reap (same as step 1.2)`, async () => {
      withMemberReads([[{ user_id: UID }], failure as MemberRead]);
      const result = await deleteAccount(UID, "t@example.test");
      expect(result).toEqual({ success: false, error: "Account deletion failed at workspace-membership-read. Please try again." });
      expect(mockReap).not.toHaveBeenCalled();
      expect(mockRemoveGit).not.toHaveBeenCalled();
      expect(mockPurgeLogo).not.toHaveBeenCalled();
      expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
      const ev = mockReport.mock.calls.filter((c) => (c[1] as { tags?: Record<string, string> }).tags?.kind === "membership-read-failed");
      expect(ev).toHaveLength(1);
      expect(ev[0][1]).toMatchObject({ op: ART17_WORKSPACE_TREE_ERASURE_OP, extra: { phase: "pre-reap" } });
      expect(JSON.stringify(ev[0][1])).not.toContain(UID);
    });
  }

  test("a member at step 3 whose RETAINED re-record fails refuses the deletion (nothing reaped)", async () => {
    withMemberReads([[{ user_id: UID }], [{ user_id: OTHER }]]);
    let n = 0;
    mockRpc.mockImplementation(async (name: string) =>
      name === REQUEST_RPC && ++n > 1 ? { data: null, error: { message: "boom" } } : { data: 0, error: null },
    );
    const result = await deleteAccount(UID, "t@example.test");
    expect(result).toEqual({ success: false, error: "Account deletion failed at workspace-erasure-record. Please try again." });
    expect(mockReap).not.toHaveBeenCalled();
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    const ev = mockReport.mock.calls.filter((c) => (c[1] as { tags?: Record<string, string> }).tags?.kind === "ledger-write-failed");
    expect(ev).toHaveLength(1);
  });
});

// ---------------------------------------------------------------------------------------------------
// R3-5 (a) + R4-2 (fix rounds 3-4): step 3.0 is ONE call, revoke_invitations_and_read_members (migration 197): it
// revokes the workspace's pending invitations and THEN reads its members, in one transaction. R5-1 (fix round 5): it
// runs on the SOLO path only. A workspace can have several owners (ADR-073, mig 117) and 197 revokes every pending
// invitation of the workspace, so on the kept-workspace path it would cancel co-owners' invitations; that path is already
// RETAINED at step 1.3 and reaps nothing, so it makes no call. accept_workspace_invitation (mig 090) locks the row FOR
// UPDATE and refuses a revoked one, so the revoke closes the invitation-accept path; a direct owner add or a later
// invitation is caught by finalize's retain mark. Any failure (error, throw, absent, malformed) refuses the deletion,
// as a membership-read failure does.
// ---------------------------------------------------------------------------------------------------
describe("deleteAccount -> pending invitations are revoked and the members read in one call (R3-5 a, R4-2)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
    mockRemoveGit.mockReset().mockResolvedValue({ status: "erased" });
    mockPurgeLogo.mockReset().mockResolvedValue(undefined);
    mockWaitWorkspace.mockClear();
    logCalls.length = 0;
    memberSelectors.length = 0;
    setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom });
  });

  test("solo: ONE call for the user's own workspace, after the step-1.2 read and the drains, before the reap", async () => {
    const order: string[] = [];
    withMemberReads([[{ user_id: UID }], [{ user_id: UID }]], order);
    mockWaitWorkspace.mockImplementation(async () => (order.push("drain:workspace"), { drained: true, waitedMs: 0 }));
    mockReap.mockImplementation(async () => void order.push("reap"));
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(revokeCalls()).toEqual([[REVOKE_RPC, { p_workspace_id: UID }]]);
    const revoke = order.indexOf(`rpc:${REVOKE_RPC}`);
    expect(revoke).toBeGreaterThan(order.indexOf("read:workspace_members"));
    expect(revoke).toBeGreaterThan(order.indexOf("drain:workspace"));
    expect(revoke).toBeLessThan(order.indexOf("reap"));
    // no separate revoke RPC and no second table read: the revoke and the read are one transaction
    expect(mockRpc.mock.calls.map((c) => c[0])).not.toContain("revoke_workspace_invitations_for_erasure");
    expect(order.filter((o) => o === "read:workspace_members")).toHaveLength(1);
  });

  test("members at step 1.2 (the kept-workspace path): NO step-3.0 call, so no co-owner's pending invitation is revoked (R5-1)", async () => {
    withMemberReads([[{ user_id: UID }, { user_id: OTHER }], [{ user_id: UID }, { user_id: OTHER }]]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(revokeCalls()).toEqual([]);
    expect(mockRpc.mock.calls.map((c) => c[0])).not.toContain(REVOKE_RPC);
    expect(mockReap).not.toHaveBeenCalled();
    expect(mockRemoveGit).not.toHaveBeenCalled();
    expect(mockPurgeLogo).not.toHaveBeenCalled();
    // retained once, at step 1.3; nothing later re-records it
    expect(requestCalls()).toEqual([[REQUEST_RPC, { p_workspace_id: UID, p_retained_reason: "workspace_has_members" }]]);
  });

  test("kept-workspace path: a revoke answer that would fail is never consulted, the deletion completes (R5-1)", async () => {
    withMemberReads([[{ user_id: UID }, { user_id: OTHER }]]);
    mockRevoke.mockImplementation(async () => ({ data: null, error: { message: "would fail", code: "42501" } }));
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(revokeCalls()).toEqual([]);
    expect(mockAuth.admin.deleteUser).toHaveBeenCalled();
    expect(mockReport.mock.calls.filter((c) => (c[1] as { tags?: Record<string, string> }).tags?.kind === "membership-read-failed")).toEqual([]);
  });

  test("solo at step 1.2, a member in the call's read: RETAINED, nothing reaped (the read follows the revoke)", async () => {
    withMemberReads([[{ user_id: UID }], [{ user_id: UID }, { user_id: OTHER }]]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(mockReap).not.toHaveBeenCalled();
    expect(mockRemoveGit).not.toHaveBeenCalled();
    expect(requestCalls()[1]).toEqual([REQUEST_RPC, { p_workspace_id: UID, p_retained_reason: "workspace_has_members" }]);
  });

  for (const [label, answer, cause, pgCode] of [
    ["an RPC error", async () => ({ data: null, error: { message: `permission denied ${UID}`, code: "42501" } }), "revoke_read_rpc_error", "42501"],
    ["a throw", async () => Promise.reject(new Error(`socket hang up ${UID}`)), "revoke_read_threw", undefined],
    ["an absent RPC (migration 197 not applied)", async () => ({ data: null, error: { message: "missing", code: "PGRST202" } }), "revoke_read_absent", undefined],
    ["a malformed result (never read as 'no member')", async () => ({ data: 0, error: null }), "revoke_read_malformed", undefined],
  ] as const) {
    test(`solo: a failure (${label}) refuses the deletion before anything is reaped`, async () => {
      withMemberReads([[{ user_id: UID }]]);
      mockRevoke.mockImplementation(answer);
      const result = await deleteAccount(UID, "t@example.test");
      expect(result).toEqual({ success: false, error: "Account deletion failed at workspace-membership-read. Please try again." });
      expect(mockReap).not.toHaveBeenCalled();
      expect(mockRemoveGit).not.toHaveBeenCalled();
      expect(mockPurgeLogo).not.toHaveBeenCalled();
      expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
      const ev = mockReport.mock.calls.filter((c) => (c[1] as { tags?: Record<string, string> }).tags?.kind === "membership-read-failed");
      expect(ev).toHaveLength(1);
      expect(ev[0][1]).toMatchObject({
        op: ART17_WORKSPACE_TREE_ERASURE_OP,
        extra: { phase: "pre-reap", cause, workspaceIdHashPrefix: expect.stringMatching(/^[0-9a-f]{8}$/) },
      });
      expect((ev[0][1] as { extra: Record<string, unknown> }).extra.pgCode).toBe(pgCode);
      expect(String((ev[0][1] as { message: string }).message)).toMatch(
        /pending invitations could not be revoked and its membership re-read \(one call, rolled back together\)/,
      );
      expect(JSON.stringify(ev[0][1])).not.toContain(UID);
    });
  }
});

// ---------------------------------------------------------------------------------------------------
// R3-11 (fix round 3): from step 1.5 through the logo purge, every warn line carries ONLY the 8-hex workspace hash
// prefix: no top-level userId (pino would rename it to the FULL userIdHash) and no userIdHash.
// ---------------------------------------------------------------------------------------------------
describe("erasure-path warn lines carry the 8-hex workspace hash prefix, never the full user hash", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
    mockRemoveGit.mockReset().mockResolvedValue({ status: "erased" });
    mockPurgeLogo.mockReset().mockResolvedValue(undefined);
    mockWaitUser.mockReset().mockResolvedValue({ drained: true, waitedMs: 0 });
    logCalls.length = 0;
    memberSelectors.length = 0;
    setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom });
  });

  const warnFields = (msg: RegExp) =>
    logCalls.filter((l) => l.level === "warn" && msg.test(String(l.args[1]))).map((l) => l.args[0] as Record<string, unknown>);
  const expectPrefixOnly = (re: RegExp) => {
    const f = warnFields(re);
    expect(f, String(re)).toHaveLength(1);
    expect(f[0].workspaceIdHashPrefix).toMatch(/^[0-9a-f]{8}$/);
    expect(f[0]).not.toHaveProperty("userIdHash");
    expect(f[0]).not.toHaveProperty("userId");
    expect(JSON.stringify(f[0])).not.toContain(UID);
  };

  test("a failed workspace-session abort and a failed logo purge", async () => {
    withMembers([{ user_id: UID }]);
    mockAbortWorkspace.mockImplementationOnce(() => {
      throw new Error("abort failed");
    });
    mockPurgeLogo.mockRejectedValueOnce(new Error("storage down"));
    await deleteAccount(UID, "t@example.test");
    for (const re of [/Failed to abort workspace sessions/, /Failed to purge workspace logo/]) expectPrefixOnly(re);
  });

  test("a failed user-session abort and a user-session drain that times out (R3-11)", async () => {
    withMembers([{ user_id: UID }]);
    mockAbortUser.mockImplementationOnce(() => {
      throw new Error("abort failed");
    });
    mockWaitUser.mockResolvedValueOnce({ drained: false, waitedMs: 5_000 });
    await deleteAccount(UID, "t@example.test");
    expectPrefixOnly(/Failed to abort session during deletion/);
    expectPrefixOnly(/Sessions still registered after the drain bound/);
  });

  for (const mode of ["error", "throw"] as const) {
    test(`a DSAR-job abort ${mode} (step 1.5) (R3-11)`, async () => {
      withMembers([{ user_id: UID }]);
      const base = mockFrom.getMockImplementation()!;
      mockFrom.mockImplementation((table: string) =>
        table !== "dsar_export_jobs"
          ? base(table)
          : {
              ...base(table),
              update: () => ({
                eq: () => ({
                  in: () => (mode === "error" ? Promise.resolve({ error: { message: "boom" } }) : Promise.reject(new Error("boom"))),
                }),
              }),
            },
      );
      await deleteAccount(UID, "t@example.test");
      expectPrefixOnly(mode === "error" ? /Failed to abort in-flight DSAR jobs/ : /abort-dsar-jobs threw/);
    });
  }
});

// ---------------------------------------------------------------------------------------------------
// #13891 (CLO L1): the per-user git-data marker file names are pseudonymous personal data. Erasure removes the
// user's markers in EVERY workspace on this host, the retained (members remain) branch included; a failed removal
// never stops the erasure and is reported with only the 8-hex hash prefix.
// ---------------------------------------------------------------------------------------------------
describe("deleteAccount -> the user's git-data markers are erased (CLO L1)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
    mockRemoveGit.mockReset().mockResolvedValue({ status: "skipped" });
    mockRemoveMarkers.mockReset().mockReturnValue({ failed: 0 });
    setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom });
  });

  test("solo: every workspace on this host (no workspace argument)", async () => {
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(mockRemoveMarkers.mock.calls).toEqual([[UID]]);
  });

  test("members remain (RETAINED): the user's markers are still removed", async () => {
    withMembers([{ user_id: UID }, { user_id: OTHER }]);
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(mockReap).not.toHaveBeenCalled();
    expect(mockRemoveMarkers.mock.calls).toEqual([[UID]]);
  });

  test("a failed removal does not stop the erasure and reports only the 8-hex prefix (no id, no path)", async () => {
    mockRemoveMarkers.mockReturnValue({ failed: 2 });
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    expect(mockAuth.admin.deleteUser).toHaveBeenCalled();
    const call = mockReport.mock.calls.find((c) => (c[1] as { op?: string }).op === "git-data-marker-erasure-incomplete");
    expect(call).toBeDefined();
    expect(call![0]).toBeNull();
    const extra = (call![1] as { extra: Record<string, unknown> }).extra;
    expect(extra.workspaceIdHashPrefix).toMatch(/^[0-9a-f]{8}$/);
    expect(extra.failed).toBe(2);
    expect(JSON.stringify(call)).not.toContain(UID);
    expect(JSON.stringify(call)).not.toContain(".soleur-markers");
  });

  test("a throwing removal is contained the same way", async () => {
    mockRemoveMarkers.mockImplementation(() => {
      throw new Error(`EACCES /var/lib/soleur/worktrees/.soleur-markers/${UID}`);
    });
    const result = await deleteAccount(UID, "t@example.test");
    expect(result.success).toBe(true);
    const call = mockReport.mock.calls.find((c) => (c[1] as { op?: string }).op === "git-data-marker-erasure-incomplete");
    expect(call).toBeDefined();
    expect(JSON.stringify(call)).not.toContain(UID);
  });
});
