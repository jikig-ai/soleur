import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { SlidingWindowCounter } from "../server/rate-limiter";
import { routeRevokeRead } from "./helpers/account-delete-ledger-fakes";

// ---------------------------------------------------------------------------
// Mock Supabase service client — must be defined before importing the module
// ---------------------------------------------------------------------------

const mockFrom = vi.fn();
const mockRpc = vi.fn();
const mockAuth = {
  admin: {
    getUserById: vi.fn(),
    deleteUser: vi.fn(),
  },
};
const mockStorageList = vi.fn();
const mockStorageRemove = vi.fn();
const mockStorageFrom = vi.fn();

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    from: mockFrom,
    rpc: routeRevokeRead(mockRpc), // step 3.0's revoke + member read answers solo (R4-2)
    auth: mockAuth,
    storage: { from: mockStorageFrom },
  }),
}));

// Mock agent-runner abortAllUserSessions
const mockAbortAllUserSessions = vi.fn();
vi.mock("@/server/agent-runner", () => ({
  abortAllUserSessions: (...args: unknown[]) => mockAbortAllUserSessions(...args),
}));

// Mock workspace deletion
const mockDeleteWorkspace = vi.fn();
vi.mock("@/server/workspace", () => ({
  purgeWorkspaceLogoObjects: vi.fn().mockResolvedValue(undefined),
  reapWorkspaceTenantArtifacts: (...args: unknown[]) => mockDeleteWorkspace(...args),
}));

// Art. 17 erasure of the shared git-data bare repo (#5274 Sub-PR 3.D, DL-1/AC9).
// account-delete imports ONLY removeGitDataRepo from this module, so a wholesale
// factory is safe (nothing else in the SUT graph reads its other exports).
const mockRemoveGitDataRepo = vi.fn();
vi.mock("@/server/git-data-replication", () => ({
  removeGitDataRepo: (...args: unknown[]) => mockRemoveGitDataRepo(...args),
}));

// (#8094) A failed Art. 17 erasure is a compliance event, so the cascade mirrors it to
// Sentry as well as returning it. PARTIAL mock: the SUT graph also reads hashUserId and
// warnSilentFallback from this module, and a wholesale factory would drop them and crash
// at call time (the sibling git-data-replication.test.ts documents the same trap).
const mockReportSilentFallback = vi.fn();
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: (...args: unknown[]) => mockReportSilentFallback(...args),
}));

// Records the bounded session wait in the order test. Everything else (and the wait itself)
// is the REAL registry, so the drain tests below still exercise real polling.
const mockWaitSpy = vi.fn();
vi.mock("@/server/agent-session-registry", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/agent-session-registry")>();
  return {
    ...actual,
    waitForUserSessionsToDeregister: (...args: Parameters<typeof actual.waitForUserSessionsToDeregister>) => {
      mockWaitSpy(...args);
      return actual.waitForUserSessionsToDeregister(...args);
    },
  };
});

// ---------------------------------------------------------------------------
// Import the module under test
// ---------------------------------------------------------------------------

import {
  ART17_ERASURE_FEATURE,
  ART17_ERASURE_OP,
  ART17_WORKSPACE_TREE_ERASURE_OP,
  deleteAccount,
} from "../server/account-delete";
import { registerSession, unregisterSession, __test_only__ } from "../server/agent-session-registry";
import { WorkspaceReapError } from "../server/workspace-reap-error";
import type { GitDataErasureOutcome } from "../server/git-data-replication";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function setupSupabaseMocks(overrides: {
  user?: { id: string; email: string } | null;
  getUserError?: { message: string };
  deleteAuthError?: { message: string } | null;
} = {}) {
  const user = overrides.user ?? { id: "user-123", email: "test@example.com" };

  mockAuth.admin.getUserById.mockResolvedValue(
    overrides.getUserError
      ? { data: { user: null }, error: overrides.getUserError }
      : { data: { user }, error: null },
  );

  mockAuth.admin.deleteUser.mockResolvedValue({
    data: {},
    error: overrides.deleteAuthError ?? null,
  });

  mockDeleteWorkspace.mockResolvedValue(undefined);
  mockRemoveGitDataRepo.mockResolvedValue({ status: "erased" });
  mockReportSilentFallback.mockReset();
  mockAbortAllUserSessions.mockReturnValue(undefined);

  mockStorageFrom.mockReturnValue({
    list: mockStorageList,
    remove: mockStorageRemove,
  });
  mockStorageList.mockResolvedValue({ data: [], error: null });
  mockStorageRemove.mockResolvedValue({ data: [], error: null });

  // Per plan rev-2 AC25: abort-DSAR-jobs is the first cascade step
  // (UPDATE in-flight jobs to failed). The mock returns success by
  // default — tests that want to track ordering install their own
  // tracker via mockFrom.mockImplementation.
  mockFrom.mockImplementation(() => ({
    update: () => ({
      eq: () => ({
        eq: () => ({
          in: () => Promise.resolve({ error: null }),
        }),
      }),
    }),
    delete: () => ({ eq: () => Promise.resolve({ error: null }) }),
    // mig 068 #4318 step 3.901 ordering-guard probe + Phase 5 storage-purge enum.
    select: () => ({
      eq: () => Promise.resolve({ count: 1, data: [], error: null }),
    }),
  }));

  // Default RPC mock: factory_erase_tenant_state returns fail-closed plain object,
  // anonymise_dsar_export_audit_pii and other scalar RPCs return 0.
  mockRpc.mockImplementation(async (name: string) => defaultRpcResult(name));
}

function defaultRpcResult(name: string): { data: unknown; error: null } {
  if (name === "has_active_opencode_legal_hold_for_user") {
    return { data: false, error: null };
  }
  if (name === "factory_erase_tenant_state") {
    return { data: { tenantErased: true }, error: null };
  }
  return { data: 0, error: null };
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("deleteAccount", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  test("returns error when confirmEmail does not match user email", async () => {
    setupSupabaseMocks({ user: { id: "user-123", email: "real@example.com" } });

    const result = await deleteAccount("user-123", "wrong@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/email.*match/i);
  });

  test("returns error when user is not found", async () => {
    setupSupabaseMocks({
      user: null,
      getUserError: { message: "User not found" },
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/not found/i);
  });

  test("executes deletion cascade in correct order per plan rev-2 AC25", async () => {
    setupSupabaseMocks();
    const callOrder: string[] = [];

    mockAbortAllUserSessions.mockImplementation(() => {
      callOrder.push("abort");
    });
    mockDeleteWorkspace.mockImplementation(async () => {
      callOrder.push("workspace");
    });
    mockFrom.mockImplementation((table: string) => {
      if (table === "dsar_export_jobs") {
        return {
          update: () => ({
            eq: () => ({
              eq: (column: string, value: unknown) => ({
                in: () => {
                  callOrder.push(column === "notice_snapshot_required" && value === false
                    ? "abort-dsar-jobs" : "unscoped-dsar-abort");
                  return Promise.resolve({ error: null });
                },
              }),
            }),
          }),
        };
      }
      if (table === "users") {
        return {
          delete: () => ({
            eq: () => {
              callOrder.push("public.users");
              return Promise.resolve({ error: null });
            },
          }),
        };
      }
      return {
        delete: () => ({ eq: () => Promise.resolve({ error: null }) }),
        // mig 068 #4318 step 3.901 ordering-guard probe on workspace_members.
        select: () => ({
          eq: () => Promise.resolve({ count: 1, data: [], error: null }),
        }),
      };
    });
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "anonymise_dsar_export_audit_pii") {
        callOrder.push("anonymise-dsar-audit");
      } else if (name === "anonymise_tc_acceptances") {
        callOrder.push("anonymise-tc-acceptances");
      } else if (name === "anonymise_workspace_member_attestations") {
        callOrder.push("anonymise-workspace-attestations");
      } else if (name === "anonymise_departed_user_across_workspaces") {
        callOrder.push("anonymise-departed-user-messages");
      } else if (name === "anonymise_workspace_member_removals") {
        callOrder.push("anonymise-workspace-removals");
      } else if (name === "anonymise_workspace_members") {
        callOrder.push("anonymise-workspace-members");
      } else if (name === "anonymise_organization_membership") {
        callOrder.push("anonymise-org-membership");
      } else if (name === "anonymise_workspace_member_actions") {
        callOrder.push("anonymise-workspace-actions");
      } else if (name === "anonymise_byok_delegations") {
        callOrder.push("anonymise-byok-delegations");
      } else if (name === "anonymise_byok_delegation_acceptances") {
        callOrder.push("anonymise-byok-acceptances");
      } else if (name === "anonymise_byok_delegation_withdrawals") {
        callOrder.push("anonymise-byok-withdrawals");
      }
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth");
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(callOrder).toEqual([
      "abort-dsar-jobs",
      "abort",
      "workspace",
      "anonymise-dsar-audit",
      "anonymise-tc-acceptances",
      "anonymise-workspace-attestations",
      "anonymise-departed-user-messages",
      "anonymise-workspace-removals",
      "anonymise-workspace-members",
      "anonymise-org-membership",
      "anonymise-workspace-actions",
      "anonymise-byok-delegations",
      "anonymise-byok-acceptances",
      "anonymise-byok-withdrawals",
      "auth",
    ]);
  });

  test("returns success on successful deletion", async () => {
    setupSupabaseMocks();

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(result.error).toBeUndefined();
  });

  test("calls abortSession with the correct userId", async () => {
    setupSupabaseMocks();

    await deleteAccount("user-123", "test@example.com");

    expect(mockAbortAllUserSessions).toHaveBeenCalledWith("user-123");
  });

  test("calls deleteWorkspace with the correct userId", async () => {
    setupSupabaseMocks();

    await deleteAccount("user-123", "test@example.com");

    expect(mockDeleteWorkspace).toHaveBeenCalledWith("user-123");
  });

  test("a deleteWorkspace throw is Sentry-mirrored (workspace-tree-erasure) and NEVER blocks the cascade (#8211)", async () => {
    setupSupabaseMocks();
    const raw = "11111111-2222-4333-8444-555555555555";
    mockDeleteWorkspace.mockRejectedValue(
      new WorkspaceReapError(
        [
          { root: "worktree", kind: "moved-aside" },
          { root: "workspaces", kind: "error", code: "EACCES" },
          { root: "resolver", kind: "error", label: "worktree" },
          { root: "worktree", kind: "timeout", code: "ETIMEDOUT" },
        ],
        [new Error(`rm failed for /var/lib/soleur/worktrees/${raw}`)],
        5,
      ),
    );

    const result = await deleteAccount("user-123", "test@example.com");

    // The cascade completes: git-data erasure and the auth-user delete both still run.
    expect(mockRemoveGitDataRepo).toHaveBeenCalledWith("user-123");
    expect(mockAuth.admin.deleteUser).toHaveBeenCalledWith("user-123");
    expect(result.success).toBe(true);

    const call = mockReportSilentFallback.mock.calls.find(
      ([, opts]) => (opts as { op?: string }).op === ART17_WORKSPACE_TREE_ERASURE_OP,
    );
    expect(call).toBeDefined();
    const [errArg, opts] = call as [unknown, Record<string, unknown>];
    expect(opts.feature).toBe(ART17_ERASURE_FEATURE);
    expect(ART17_WORKSPACE_TREE_ERASURE_OP).toBe("workspace-tree-erasure");
    // MESSAGE path with no Error object, and no raw path/id anywhere in the payload.
    expect(errArg).toBeNull();
    expect(JSON.stringify(opts)).not.toContain(raw);
    expect(JSON.stringify(opts)).not.toContain("/var/lib/soleur");
    // Which root failed (label), why, and the errno code: not just "AggregateError".
    expect(opts.extra).toMatchObject({
      errorName: "WorkspaceReapError",
      failedRoots: ["worktree", "workspaces", "resolver:worktree", "worktree"],
      failureKinds: ["moved-aside", "error", "error", "timeout"],
      errorCodes: ["EACCES", "ETIMEDOUT"],
    });
  });

  test("order: sessions aborted, THEN waited on, THEN the tree is reaped, THEN the bare repo, THEN the auth user (#8211)", async () => {
    setupSupabaseMocks();
    const order: string[] = [];
    mockAbortAllUserSessions.mockImplementation(() => void order.push("abort"));
    mockWaitSpy.mockImplementation(() => void order.push("wait"));
    mockDeleteWorkspace.mockImplementation(async () => void order.push("reap"));
    mockRemoveGitDataRepo.mockImplementation(async () => {
      order.push("removeGitDataRepo");
      return { status: "erased" };
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      order.push("deleteUser");
      return { data: {}, error: null };
    });

    await deleteAccount("user-123", "test@example.com");

    expect(order).toEqual(["abort", "wait", "reap", "removeGitDataRepo", "deleteUser"]);
    mockWaitSpy.mockReset();
  });

  describe("bounded wait for aborted sessions before the reap (#8211)", () => {
    afterEach(() => {
      vi.useRealTimers();
      __test_only__.clear();
    });

    test("the reap waits for the user's registered session to deregister", async () => {
      vi.useFakeTimers();
      setupSupabaseMocks();
      registerSession("user-123", "conv-1", {
        abort: new AbortController(),
        reviewGateResolvers: new Map(),
        sessionId: null,
      });

      const p = deleteAccount("user-123", "test@example.com");
      await vi.advanceTimersByTimeAsync(1_000);
      expect(mockDeleteWorkspace).not.toHaveBeenCalled();

      unregisterSession("user-123", "conv-1");
      await vi.advanceTimersByTimeAsync(200);
      expect(mockDeleteWorkspace).toHaveBeenCalledWith("user-123");
      await vi.advanceTimersByTimeAsync(10_000);
      expect((await p).success).toBe(true);
    });

    test("a session that never deregisters does not block the erasure past the bound", async () => {
      vi.useFakeTimers();
      setupSupabaseMocks();
      registerSession("user-123", "conv-stuck", {
        abort: new AbortController(),
        reviewGateResolvers: new Map(),
        sessionId: null,
      });

      const p = deleteAccount("user-123", "test@example.com");
      // The 5 s bound, probed tightly: still waiting at 4.9 s, proceeding by 5.1 s.
      await vi.advanceTimersByTimeAsync(4_900);
      expect(mockDeleteWorkspace).not.toHaveBeenCalled();
      await vi.advanceTimersByTimeAsync(200);
      expect(mockDeleteWorkspace).toHaveBeenCalledWith("user-123");
      await vi.advanceTimersByTimeAsync(10_000);
      expect((await p).success).toBe(true);
    });
  });

  test("erases the shared git-data bare repo for the deleted user (Art. 17 / AC9)", async () => {
    setupSupabaseMocks();

    await deleteAccount("user-123", "test@example.com");

    // userId === workspaces.id (mig 053 N2 invariant) → the sole-owned workspace's
    // git-data repo is keyed on userId, mirroring deleteWorkspace(userId). Best-effort
    // (removeGitDataRepo gates on arming, not the live flag: an unarmed env gets `skipped`),
    // so the reach — not the transport — is what this asserts; the arming gate + key
    // authority are covered in git-data-replication.test.ts.
    expect(mockRemoveGitDataRepo).toHaveBeenCalledWith("user-123");
  });

  // --------------------------------------------------------------------------------
  // (#8094) NEVER REPORT AN ERASURE THIS CASCADE DID NOT OBSERVE.
  //
  // Today the store holds nothing, so a swallowed refusal is substantively accurate. At
  // the GIT_DATA_STORE_ENABLED cutover it becomes an Art. 17 erasure reported as success
  // against three already-published statements (DPD s10.3(b), T&C s14.1b, and the Delete
  // Account dialog). The cascade still COMPLETES on a refusal — a git-data fault must not
  // strand the auth-user deletion — but it must say so.

  test("host REFUSES the erasure: deletion still succeeds, and the result says erasure is PENDING", async () => {
    setupSupabaseMocks();
    mockRemoveGitDataRepo.mockResolvedValue({
      status: "refused",
      exitCode: 3,
      detail: "git-data-remove: /mnt/git-data is not mounted; refusing",
    });

    const result = await deleteAccount("user-123", "test@example.com");

    // The cascade is NOT aborted — that is the deliberate part.
    expect(result.success).toBe(true);
    // But the caller is told, so the dialog can stop claiming "permanently deleted".
    expect(result.gitDataErasurePending).toBe(true);
    // And it remains a compliance event in Sentry, not merely a return value.
    expect(mockReportSilentFallback).toHaveBeenCalled();
  });

  test("git-data UNREACHABLE: deletion succeeds and erasure is still reported PENDING", async () => {
    setupSupabaseMocks();
    mockRemoveGitDataRepo.mockResolvedValue({
      status: "unreachable",
      detail: "ssh: connect to host 10.0.1.20 port 22: Connection refused",
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    // A blip leaves the repo in an UNKNOWN state, and unknown is not erased. Reporting
    // this as done would be the same lie as reporting a refusal as done.
    expect(result.gitDataErasurePending).toBe(true);
  });

  // (#7226 review) EVERY non-terminal outcome must be pending + reported under its own
  // tag. The table is derived from the GitDataErasureOutcome union: the mapped type makes
  // tsc demand one row per non-terminal status and `satisfies` forbids extras, so a new
  // status added to the union without a row here is a type error, not a silent gap.
  type PendingStatus = Exclude<GitDataErasureOutcome["status"], "erased" | "skipped">;
  const PENDING_OUTCOMES = {
    refused: { status: "refused", exitCode: 3, detail: "refusing" },
    unauthorized: { status: "unauthorized", detail: "Permission denied (publickey)." },
    unconfigured: { status: "unconfigured", detail: "pin_absent: git-data: GIT_DATA_SSH_HOST_KEY is unset" },
    unreachable: { status: "unreachable", detail: "Connection refused" },
    host_key_mismatch: { status: "host_key_mismatch", detail: "Host key verification failed." },
  } satisfies { [S in PendingStatus]: Extract<GitDataErasureOutcome, { status: S }> };

  test.each(Object.values(PENDING_OUTCOMES).map((o) => [o.status, o] as const))(
    "non-terminal outcome %s: deletion succeeds, erasure PENDING, reported with erasure_outcome tag",
    async (status, outcome) => {
      setupSupabaseMocks();
      mockRemoveGitDataRepo.mockResolvedValue(outcome);

      const result = await deleteAccount("user-123", "test@example.com");

      expect(result.success).toBe(true);
      expect(result.gitDataErasurePending).toBe(true);
      // Message path (err === null, #5914 / #8629): an Error-path report is pre-captured by
      // the pino mirror with only `feature=pino-mirror`, so the `feature`/`op`/
      // `erasure_outcome` tags art17_erasure_incomplete filters on would never arrive.
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "account-delete",
          op: "git-data-bare-repo-erasure",
          tags: expect.objectContaining({ erasure_outcome: status }),
          // Status first, so each outcome groups into its own Sentry issue.
          message: expect.stringMatching(new RegExp(`^git-data erasure ${status}[: ]`)),
          // The sweep locates the un-erased repo by gitDataRepoId, and `detail` is the only
          // carrier of the fault's reason word — dropping either is silent without this.
          extra: expect.objectContaining({ gitDataRepoId: "user-123", detail: outcome.detail }),
        }),
      );
    },
  );

  // An `unconfigured` has three different faults with three different remedies; they must
  // not share one Sentry issue, or an open `remove_key_absent` issue hides a later
  // `pin_absent` (the alert fires on first-seen / reappeared / regression only).
  test.each([
    ["pin_absent", "pin_absent: git-data: GIT_DATA_SSH_HOST_KEY is unset"],
    ["pin_invalid", "pin_invalid: git-data: GIT_DATA_SSH_HOST_KEY is malformed"],
    ["remove_key_absent", "remove_key_absent: GIT_REMOVE_SSH_PRIVATE_KEY is absent"],
    ["ssh_client_absent", "ssh_client_absent: spawn ssh ENOENT, nothing dialed"],
  ])("unconfigured %s: the reason word rides the message and a tag", async (reason, detail) => {
    setupSupabaseMocks();
    mockRemoveGitDataRepo.mockResolvedValue({ status: "unconfigured", detail });
    await deleteAccount("user-123", "test@example.com");
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        tags: expect.objectContaining({ erasure_outcome: "unconfigured", erasure_reason: reason }),
        message: expect.stringMatching(new RegExp(`^git-data erasure unconfigured \\(${reason}\\): `)),
      }),
    );
  });

  test("an unconfigured detail with no reason word gets no reason tag and the plain message", async () => {
    setupSupabaseMocks();
    mockRemoveGitDataRepo.mockResolvedValue({ status: "unconfigured", detail: "Weird Free Text: x" });
    await deleteAccount("user-123", "test@example.com");
    const opts = mockReportSilentFallback.mock.calls.find(
      (c) => (c[1] as { op?: string }).op === "git-data-bare-repo-erasure",
    )![1] as { tags: Record<string, string>; message: string };
    expect(opts.tags.erasure_reason).toBeUndefined();
    expect(opts.message).toMatch(/^git-data erasure unconfigured: /);
  });

  // #8572: the Art. 17 report routes through art17_erasure_incomplete ONLY. A `pin_fault`
  // tag here would ALSO match git-data-host-key-pin-fault and send two emails per refusal
  // (CLO ruling). Each case first proves the report was made, so "no pin_fault" cannot pass
  // on a report that never happened.
  test.each([
    ...Object.values(PENDING_OUTCOMES).map((o) => [o.status, () => mockRemoveGitDataRepo.mockResolvedValue(o)] as const),
    ["threw", () => mockRemoveGitDataRepo.mockRejectedValue(new Error("boom"))] as const,
  ])("%s: the erasure report carries the rule's literals and never a pin_fault tag", async (outcome, arrange) => {
    setupSupabaseMocks();
    arrange();
    await deleteAccount("user-123", "test@example.com");
    const reports = mockReportSilentFallback.mock.calls.filter(
      (c) => (c[1] as { op?: string }).op === ART17_ERASURE_OP,
    );
    expect(reports).toHaveLength(1);
    const opts = reports[0][1] as { feature: string; tags: Record<string, string> };
    expect(opts.feature).toBe(ART17_ERASURE_FEATURE);
    expect(opts.tags.erasure_outcome).toBe(outcome);
    expect(opts.tags).not.toHaveProperty("pin_fault");
  });

  test("the exported literals are the ones the report has always used", () => {
    expect(ART17_ERASURE_FEATURE).toBe("account-delete");
    expect(ART17_ERASURE_OP).toBe("git-data-bare-repo-erasure");
  });

  test("erasure succeeds: NOT pending, and no compliance report", async () => {
    setupSupabaseMocks();
    mockRemoveGitDataRepo.mockResolvedValue({ status: "erased" });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(result.gitDataErasurePending).toBeFalsy();
  });

  test("no git-data in this env (skipped): NOT pending — nothing was ever stored to erase", async () => {
    setupSupabaseMocks();
    mockRemoveGitDataRepo.mockResolvedValue({ status: "skipped" });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    // `skipped` must not read as `pending`, or every delete in a non-git-data env would
    // tell the user their repository erasure is outstanding when there is no repository.
    expect(result.gitDataErasurePending).toBeFalsy();
  });

  test("removeGitDataRepo THROWS (unexpected): deletion still succeeds, pending, and reported", async () => {
    setupSupabaseMocks();
    mockRemoveGitDataRepo.mockRejectedValue(new Error("boom"));

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    // The throw path must reach the same honest answer as the refusal path — otherwise
    // the one route that bypasses the new outcome type silently restores the old lie.
    expect(result.gitDataErasurePending).toBe(true);
    // Message path too (#8629): an Error-path report never reaches art17_erasure_incomplete.
    // The thrown message is NOT copied into the Sentry message (assertSafeWorkspaceId's
    // message embeds the raw id); only the error NAME rides extra.
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "account-delete",
        op: "git-data-bare-repo-erasure",
        tags: expect.objectContaining({ erasure_outcome: "threw" }),
        message: expect.stringMatching(/^git-data erasure threw: /),
        extra: expect.objectContaining({ errorName: "Error" }),
      }),
    );
    const call = mockReportSilentFallback.mock.calls.find(
      (c) => (c[1] as { tags?: Record<string, string> }).tags?.erasure_outcome === "threw",
    )!;
    expect(JSON.stringify(call)).not.toContain("boom");
  });

  test("when auth deletion fails, public.users data remains intact (no partial deletion)", async () => {
    setupSupabaseMocks({
      deleteAuthError: { message: "Auth API unavailable" },
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/failed/i);
    // Critical: from("users").delete() must NOT be called when auth fails first
    expect(mockFrom).not.toHaveBeenCalledWith("users");
  });

  test("returns error when auth deletion fails", async () => {
    setupSupabaseMocks({
      deleteAuthError: { message: "Auth deletion failed" },
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/failed/i);
  });

  // -------------------------------------------------------------------------
  // Storage blob purge (step 3.5) — GDPR Article 17
  // -------------------------------------------------------------------------

  test("purges Storage blobs with correct paths from nested folder/file listing", async () => {
    setupSupabaseMocks();

    mockStorageList.mockImplementation(async (folder: string) => {
      if (folder === "user-123") {
        return { data: [{ name: "conv-1" }, { name: "conv-2" }], error: null };
      }
      if (folder === "user-123/conv-1") {
        return { data: [{ name: "img1.png" }, { name: "doc1.pdf" }], error: null };
      }
      if (folder === "user-123/conv-2") {
        return { data: [{ name: "img2.jpg" }], error: null };
      }
      return { data: [], error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(mockStorageFrom).toHaveBeenCalledWith("chat-attachments");
    expect(mockStorageRemove).toHaveBeenCalledWith([
      "user-123/conv-1/img1.png",
      "user-123/conv-1/doc1.pdf",
      "user-123/conv-2/img2.jpg",
    ]);
  });

  test("Storage list() error is non-fatal — deletion still succeeds", async () => {
    setupSupabaseMocks();

    mockStorageList.mockRejectedValue(new Error("Storage unavailable"));

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(mockAuth.admin.deleteUser).toHaveBeenCalledWith("user-123");
  });

  test("Storage remove() error is non-fatal — deletion still succeeds", async () => {
    setupSupabaseMocks();

    mockStorageList.mockImplementation(async (folder: string) => {
      if (folder === "user-123") {
        return { data: [{ name: "conv-1" }], error: null };
      }
      if (folder === "user-123/conv-1") {
        return { data: [{ name: "file.png" }], error: null };
      }
      return { data: [], error: null };
    });
    mockStorageRemove.mockRejectedValue(new Error("Storage remove failed"));

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(mockAuth.admin.deleteUser).toHaveBeenCalledWith("user-123");
  });

  test("cascade order: full AC25 sequence with storage purge + anonymise", async () => {
    setupSupabaseMocks();
    const callOrder: string[] = [];

    mockAbortAllUserSessions.mockImplementation(() => {
      callOrder.push("abort");
    });
    mockDeleteWorkspace.mockImplementation(async () => {
      callOrder.push("workspace");
    });
    mockFrom.mockImplementation((table: string) => {
      if (table === "dsar_export_jobs") {
        return {
          update: () => ({
            eq: () => ({
              eq: (column: string, value: unknown) => ({
                in: () => {
                  callOrder.push(column === "notice_snapshot_required" && value === false
                    ? "abort-dsar-jobs" : "unscoped-dsar-abort");
                  return Promise.resolve({ error: null });
                },
              }),
            }),
          }),
        };
      }
      return {
        delete: () => ({ eq: () => Promise.resolve({ error: null }) }),
        // mig 068 #4318 step 3.901 ordering-guard probe on workspace_members.
        select: () => ({
          eq: () => Promise.resolve({ count: 1, data: [], error: null }),
        }),
      };
    });
    mockStorageList.mockImplementation(async (folder: string) => {
      if (folder === "user-123") {
        // chat-attachments + dsar-exports both list the same prefix;
        // we yield a single conv folder for chat-attachments and a
        // file for dsar-exports's first list.
        return { data: [{ name: "conv-1" }], error: null };
      }
      if (folder === "user-123/conv-1") {
        return { data: [{ name: "file.png" }], error: null };
      }
      return { data: [], error: null };
    });
    mockStorageRemove.mockImplementation(async () => {
      callOrder.push("storage-purge");
      return { data: [], error: null };
    });
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "anonymise_dsar_export_audit_pii") {
        callOrder.push("anonymise-dsar-audit");
      } else if (name === "anonymise_tc_acceptances") {
        callOrder.push("anonymise-tc-acceptances");
      } else if (name === "anonymise_workspace_member_attestations") {
        callOrder.push("anonymise-workspace-attestations");
      } else if (name === "anonymise_departed_user_across_workspaces") {
        callOrder.push("anonymise-departed-user-messages");
      } else if (name === "anonymise_workspace_member_removals") {
        callOrder.push("anonymise-workspace-removals");
      } else if (name === "anonymise_workspace_members") {
        callOrder.push("anonymise-workspace-members");
      } else if (name === "anonymise_organization_membership") {
        callOrder.push("anonymise-org-membership");
      } else if (name === "anonymise_workspace_member_actions") {
        callOrder.push("anonymise-workspace-actions");
      } else if (name === "anonymise_byok_delegations") {
        callOrder.push("anonymise-byok-delegations");
      } else if (name === "anonymise_byok_delegation_acceptances") {
        callOrder.push("anonymise-byok-acceptances");
      } else if (name === "anonymise_byok_delegation_withdrawals") {
        callOrder.push("anonymise-byok-withdrawals");
      }
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth");
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    // Storage-purge runs twice (chat-attachments then dsar-exports).
    // The trace collapses duplicate adjacent steps for readability.
    const deduped: string[] = [];
    for (const step of callOrder) {
      if (deduped[deduped.length - 1] !== step) deduped.push(step);
    }
    expect(deduped).toEqual([
      "abort-dsar-jobs",
      "abort",
      "workspace",
      "storage-purge",
      "anonymise-dsar-audit",
      "anonymise-tc-acceptances",
      "anonymise-workspace-attestations",
      "anonymise-departed-user-messages",
      "anonymise-workspace-removals",
      "anonymise-workspace-members",
      "anonymise-org-membership",
      "anonymise-workspace-actions",
      "anonymise-byok-delegations",
      "anonymise-byok-acceptances",
      "anonymise-byok-withdrawals",
      "auth",
    ]);
  });

  test("Art. 17 — anonymise_email_triage_items precedes auth.admin.deleteUser (FK ON DELETE RESTRICT, migration 102)", async () => {
    setupSupabaseMocks();
    const callOrder: string[] = [];

    mockRpc.mockImplementation(async (name: string) => {
      callOrder.push(`rpc:${name}`);
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth.deleteUser");
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    const triageIdx = callOrder.indexOf("rpc:anonymise_email_triage_items");
    const authIdx = callOrder.indexOf("auth.deleteUser");
    expect(triageIdx).toBeGreaterThanOrEqual(0);
    expect(authIdx).toBeGreaterThanOrEqual(0);
    expect(triageIdx).toBeLessThan(authIdx);
  });

  test("Art. 17 — anonymise_email_triage_items failure aborts cascade BEFORE auth-delete", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "anonymise_email_triage_items") {
        return { data: null, error: { message: "RPC unavailable" } };
      }
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
  });

  test("Art. 17 — erase_egress_audit_rollup runs for the solo workspace id, after the anonymise steps and before auth-delete (#9545, step 5.15)", async () => {
    setupSupabaseMocks();
    const callOrder: string[] = [];
    let erasedWith: unknown;

    mockRpc.mockImplementation(async (name: string, args?: unknown) => {
      callOrder.push(`rpc:${name}`);
      if (name === "erase_egress_audit_rollup") erasedWith = args;
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth.deleteUser");
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    // The solo workspace id equals the user id (migration 053 N2), so the
    // workspace argument is the user id.
    expect(erasedWith).toEqual({ p_workspace: "user-123" });
    const eraseIdx = callOrder.indexOf("rpc:erase_egress_audit_rollup");
    const engineIdx = callOrder.indexOf("rpc:anonymise_agent_engine_data");
    const membersIdx = callOrder.indexOf("rpc:anonymise_workspace_members");
    const authIdx = callOrder.indexOf("auth.deleteUser");
    expect(eraseIdx).toBeGreaterThanOrEqual(0);
    expect(eraseIdx).toBeGreaterThan(engineIdx);
    // The erase RPC only erases a workspace with no member row left, so it must run after the
    // member rows are removed.
    expect(membersIdx).toBeGreaterThanOrEqual(0);
    expect(eraseIdx).toBeGreaterThan(membersIdx);
    expect(eraseIdx).toBeLessThan(authIdx);
  });

  test("Art. 17 — erase_egress_audit_rollup failure aborts cascade BEFORE auth-delete (#9545)", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "erase_egress_audit_rollup") {
        return { data: null, error: { message: "RPC unavailable" } };
      }
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/erase-egress-audit-rollup/);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        feature: "account-delete",
        op: "erase-egress-audit-rollup",
        extra: { userId: "user-123" },
      }),
    );
  });

  test("Art. 17 — erase_egress_audit_rollup throwing aborts cascade BEFORE auth-delete (#9545)", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "erase_egress_audit_rollup") throw new Error("network down");
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ feature: "account-delete", op: "erase-egress-audit-rollup" }),
    );
  });

  test("Art. 17 — anonymise_approval_request runs for the user id, before auth-delete (#4672, step 5.16)", async () => {
    setupSupabaseMocks();
    const callOrder: string[] = [];
    let anonymisedWith: unknown;

    mockRpc.mockImplementation(async (name: string, args?: unknown) => {
      callOrder.push(`rpc:${name}`);
      if (name === "anonymise_approval_request") anonymisedWith = args;
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth.deleteUser");
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(anonymisedWith).toEqual({ p_user_id: "user-123" });
    const anonIdx = callOrder.indexOf("rpc:anonymise_approval_request");
    const authIdx = callOrder.indexOf("auth.deleteUser");
    expect(anonIdx).toBeGreaterThanOrEqual(0);
    expect(anonIdx).toBeLessThan(authIdx);
    // The RPC deletes a personal workspace's rows only when no member is left, so it MUST run after the membership
    // removal (step 5.7) and after the egress-rollup erase (step 5.15), which use the same memberless-workspace rule.
    const membersIdx = callOrder.indexOf("rpc:anonymise_workspace_members");
    const rollupIdx = callOrder.indexOf("rpc:erase_egress_audit_rollup");
    expect(membersIdx).toBeGreaterThanOrEqual(0);
    expect(membersIdx).toBeLessThan(anonIdx);
    expect(rollupIdx).toBeGreaterThanOrEqual(0);
    expect(rollupIdx).toBeLessThan(anonIdx);
  });

  test("Art. 17 — anonymise_approval_request failure aborts cascade BEFORE auth-delete (#4672)", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "anonymise_approval_request") {
        return { data: null, error: { message: "RPC unavailable", code: "XX000" } };
      }
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/anonymise-approval-request/);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    // A LITERAL null first argument: an Error object would be captured by the pino mirror (feature=pino-mirror) and the
    // art17_approval_anonymise_failed alert (feature=account-delete, op=anonymise-approval-request) could never fire.
    const call = mockReportSilentFallback.mock.calls.find((c) => (c[1] as { op?: string })?.op === "anonymise-approval-request");
    expect(call).toBeDefined();
    expect(call![0]).toBeNull();
    expect(call![1]).toMatchObject({
      feature: "account-delete",
      op: "anonymise-approval-request",
      extra: { userId: "user-123", code: "XX000" },
    });
  });

  test("Art. 17 — anonymise_approval_request throwing aborts cascade BEFORE auth-delete (#4672)", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "anonymise_approval_request") throw new Error("network down");
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    const call = mockReportSilentFallback.mock.calls.find((c) => (c[1] as { op?: string })?.op === "anonymise-approval-request");
    expect(call).toBeDefined();
    expect(call![0]).toBeNull(); // see the RPC-error case: an Error here would steal the capture and mute the alert
    expect(call![1]).toMatchObject({ feature: "account-delete", op: "anonymise-approval-request", extra: { userId: "user-123", errName: "Error" } });
    expect(JSON.stringify(call![1])).not.toContain("network down");
  });

  test("Art. 17 — erase_credential_broker_b1_b11_user runs after member/approval anonymise and before auth-delete (#11637 PR-3c, step 5.17)", async () => {
    setupSupabaseMocks();
    const callOrder: string[] = [];
    let erasedWith: unknown = null;

    mockRpc.mockImplementation(async (name: string, args?: unknown) => {
      callOrder.push(`rpc:${name}`);
      if (name === "erase_credential_broker_b1_b11_user") erasedWith = args;
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth.deleteUser");
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(erasedWith).toEqual({ p_user_id: "user-123" });
    const membersIdx = callOrder.indexOf("rpc:anonymise_workspace_members");
    const approvalIdx = callOrder.indexOf("rpc:anonymise_approval_request");
    const brokerIdx = callOrder.indexOf("rpc:erase_credential_broker_b1_b11_user");
    const authIdx = callOrder.indexOf("auth.deleteUser");
    expect(brokerIdx).toBeGreaterThanOrEqual(0);
    expect(membersIdx).toBeLessThan(brokerIdx);
    expect(approvalIdx).toBeLessThan(brokerIdx);
    expect(brokerIdx).toBeLessThan(authIdx);
  });

  test("Art. 17 — erase_credential_broker_b1_b11_user failure aborts cascade BEFORE auth-delete (#11637 PR-3c)", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "erase_credential_broker_b1_b11_user") {
        return { data: null, error: { message: "RPC unavailable", code: "XX000" } };
      }
      return defaultRpcResult(name);
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/erase-credential-broker-b1-b11-user/);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    const call = mockReportSilentFallback.mock.calls.find(
      (c) => (c[1] as { op?: string })?.op === "erase-credential-broker-b1-b11-user",
    );
    expect(call).toBeDefined();
    expect(call![0]).toBeNull();
    expect(call![1]).toMatchObject({
      feature: "account-delete",
      op: "erase-credential-broker-b1-b11-user",
      extra: { userId: "user-123", code: "XX000" },
    });
  });

  test("Art. 17 — erase_credential_broker_b1_b11_user throwing aborts cascade BEFORE auth-delete (#11637 PR-3c)", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "erase_credential_broker_b1_b11_user") throw new Error("network down");
      return defaultRpcResult(name);
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/erase-credential-broker-b1-b11-user/);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    const call = mockReportSilentFallback.mock.calls.find(
      (c) => (c[1] as { op?: string })?.op === "erase-credential-broker-b1-b11-user",
    );
    expect(call).toBeDefined();
    expect(call![0]).toBeNull();
    expect(call![1]).toMatchObject({
      feature: "account-delete",
      op: "erase-credential-broker-b1-b11-user",
      extra: { userId: "user-123", errName: "Error" },
    });
    expect(JSON.stringify(call![1])).not.toContain("network down");
  });

  test("Art. 17 — ADR-344 Factory disabled (env unset) runs factory_erase_tenant_state with p_erase_tenant:true, skips HTTP, and returns exact { success: true }", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "");
    vi.stubEnv("PRIVACY_HMAC_SECRET", "");
    setupSupabaseMocks();
    const fetchSpy = vi.spyOn(globalThis, "fetch");
    let factoryRpcArgs: unknown = null;
    const callOrder: string[] = [];

    mockRpc.mockImplementation(async (name: string, args?: unknown) => {
      callOrder.push(`rpc:${name}`);
      if (name === "factory_erase_tenant_state") factoryRpcArgs = args;
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth.deleteUser");
      return { data: {}, error: null };
    });

    try {
      const result = await deleteAccount("user-123", "test@example.com");
      expect(result).toEqual({ success: true });
      expect(fetchSpy).not.toHaveBeenCalled();
      expect(factoryRpcArgs).toEqual({
        p_user_id: "user-123",
        p_tenant_id: "user-123",
        p_erase_tenant: true,
      });
      const brokerIdx = callOrder.indexOf("rpc:erase_credential_broker_b1_b11_user");
      const factoryIdx = callOrder.indexOf("rpc:factory_erase_tenant_state");
      const authIdx = callOrder.indexOf("auth.deleteUser");
      expect(brokerIdx).toBeLessThan(factoryIdx);
      expect(factoryIdx).toBeLessThan(authIdx);
    } finally {
      fetchSpy.mockRestore();
      vi.unstubAllEnvs();
    }
  });

  test("Art. 17 — ADR-344 Factory armed solo workspace calls Worker erase BEFORE factory_erase_tenant_state, and fails closed on half-config/error before auth-delete", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "https://soleur-factory-orchestrator-staging.soleur.workers.dev");
    vi.stubEnv("PRIVACY_HMAC_SECRET", "privacy-hmac-secret-test-32-chars-minimum");
    setupSupabaseMocks();
    const callOrder: string[] = [];

    const fetchSpy = vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
      callOrder.push("worker:erase");
      return new Response(
        JSON.stringify({
          status: "erased",
          tenantId: "user-123",
          deletedCount: 1,
          pagesScanned: 3,
          verifiedEmpty: true,
          tombstoneInstalled: true,
          tombstoneExpiresAtIso: "2027-01-15T00:00:00.000Z",
          cancelledRunCount: 1,
          postgresRowsDeleted: 2,
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      );
    });
    mockRpc.mockImplementation(async (name: string) => {
      callOrder.push(`rpc:${name}`);
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth.deleteUser");
      return { data: {}, error: null };
    });

    try {
      const okRes = await deleteAccount("user-123", "test@example.com");
      expect(okRes).toEqual({ success: true });
      expect(callOrder.indexOf("worker:erase")).toBeGreaterThan(-1);
      expect(callOrder.indexOf("worker:erase")).toBeLessThan(callOrder.indexOf("rpc:factory_erase_tenant_state"));

      // Half-configured fails closed before DB erase and auth-delete
      vi.stubEnv("PRIVACY_HMAC_SECRET", "");
      mockAuth.admin.deleteUser.mockClear();
      mockReportSilentFallback.mockClear();
      const failRes = await deleteAccount("user-123", "test@example.com");
      expect(failRes.success).toBe(false);
      expect(failRes.error).toBe("Account deletion failed. Please try again.");
      expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
      const call = mockReportSilentFallback.mock.calls.find(
        (c) => (c[1] as { op?: string })?.op === "factory-orchestrator-erasure",
      );
      expect(call).toBeDefined();
      expect(call![0]).toBeNull();
      expect(JSON.stringify(call![1])).not.toContain("user-123");
    } finally {
      fetchSpy.mockRestore();
      vi.unstubAllEnvs();
    }
  });

  test("Art. 17 — ADR-344 Factory co-member workspace (membersRemain=true) skips Worker erase and runs factory_erase_tenant_state with p_erase_tenant:false", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "https://soleur-factory-orchestrator-staging.soleur.workers.dev");
    vi.stubEnv("PRIVACY_HMAC_SECRET", "privacy-hmac-secret-test-32-chars-minimum");
    setupSupabaseMocks();
    mockFrom.mockImplementation((table: string) => {
      if (table === "workspace_members") {
        return {
          select: () => ({
            eq: () =>
              Promise.resolve({
                count: 2,
                data: [{ user_id: "user-123" }, { user_id: "co-member-456" }],
                error: null,
              }),
          }),
        };
      }
      return {
        update: () => ({ eq: () => ({ in: () => Promise.resolve({ error: null }) }) }),
        delete: () => ({ eq: () => Promise.resolve({ error: null }) }),
        select: () => ({ eq: () => Promise.resolve({ count: 1, data: [], error: null }) }),
      };
    });
    const fetchSpy = vi.spyOn(globalThis, "fetch");
    let factoryRpcArgs: unknown = null;

    mockRpc.mockImplementation(async (name: string, args?: unknown) => {
      if (name === "factory_erase_tenant_state") factoryRpcArgs = args;
      return defaultRpcResult(name);
    });

    try {
      const result = await deleteAccount("user-123", "test@example.com");
      expect(result).toEqual({ success: true });
      expect(fetchSpy).not.toHaveBeenCalled();
      expect(factoryRpcArgs).toEqual({
        p_user_id: "user-123",
        p_tenant_id: "user-123",
        p_erase_tenant: false,
      });
    } finally {
      fetchSpy.mockRestore();
      vi.unstubAllEnvs();
    }
  });

  test("Art. 17 — ADR-344 Factory Worker 503 aborts before factory_erase_tenant_state and deleteUser; DB error/throw/refusal also abort fail-closed", async () => {
    // 1. Worker 503 art17_purge_incomplete aborts before DB RPC and auth.deleteUser.
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "https://soleur-factory-orchestrator-staging.soleur.workers.dev");
    vi.stubEnv("PRIVACY_HMAC_SECRET", "privacy-hmac-secret-test-32-chars-minimum");
    setupSupabaseMocks();
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockImplementation(
      async () =>
        new Response(JSON.stringify({ status: "incomplete", reason: "art17_purge_incomplete" }), { status: 503 }),
    );
    let factoryDbCalled = false;
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "factory_erase_tenant_state") {
        factoryDbCalled = true;
        return { data: { tenantErased: true }, error: null };
      }
      return defaultRpcResult(name);
    });
    try {
      const res503 = await deleteAccount("user-123", "test@example.com");
      expect(res503.success).toBe(false);
      expect(factoryDbCalled).toBe(false);
      expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
      expect(fetchSpy).toHaveBeenCalledTimes(4);
      const workerErrCall = mockReportSilentFallback.mock.calls.find(
        (c) => (c[1] as { op?: string })?.op === "factory-orchestrator-erasure",
      );
      expect(workerErrCall).toBeDefined();
      expect((workerErrCall?.[1] as { tags?: Record<string, string> })?.tags?.erasure_outcome).toBe(
        "art17_purge_incomplete",
      );
    } finally {
      fetchSpy.mockRestore();
      vi.unstubAllEnvs();
    }

    // 2. factory_erase_tenant_state SQL error aborts before deleteUser with PII-free Sentry fallback.
    setupSupabaseMocks();
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "factory_erase_tenant_state") {
        return { data: null, error: { code: "XX000", message: "boom" } };
      }
      return defaultRpcResult(name);
    });
    const resDbErr = await deleteAccount("user-123", "test@example.com");
    expect(resDbErr.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    const dbErrCall = mockReportSilentFallback.mock.calls.find(
      (c) => (c[1] as { op?: string })?.op === "factory-orchestrator-db-erasure",
    );
    expect(dbErrCall).toBeDefined();
    expect(dbErrCall![0]).toBeNull();
    expect(JSON.stringify(dbErrCall![1])).not.toContain("user-123");

    // 3. factory_erase_tenant_state throw aborts before deleteUser.
    setupSupabaseMocks();
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "factory_erase_tenant_state") {
        throw new Error("network reset");
      }
      return defaultRpcResult(name);
    });
    const resDbThrow = await deleteAccount("user-123", "test@example.com");
    expect(resDbThrow.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();

    // 4. factory_erase_tenant_state returning tenantErased: false on solo user aborts fail-closed.
    setupSupabaseMocks();
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "factory_erase_tenant_state") {
        return { data: { tenantErased: false, deletedRuns: 0, deletedApprovals: 0, deletedIntents: 0 }, error: null };
      }
      return defaultRpcResult(name);
    });
    const resRefused = await deleteAccount("user-123", "test@example.com");
    expect(resRefused.success).toBe(false);
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
  });

  test("Art. 17 — anonymise_tc_acceptances precedes auth.admin.deleteUser (FK ON DELETE RESTRICT)", async () => {
    setupSupabaseMocks();
    const callOrder: string[] = [];

    mockRpc.mockImplementation(async (name: string) => {
      callOrder.push(`rpc:${name}`);
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      callOrder.push("auth.deleteUser");
      return { data: {}, error: null };
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    const tcIdx = callOrder.indexOf("rpc:anonymise_tc_acceptances");
    const authIdx = callOrder.indexOf("auth.deleteUser");
    expect(tcIdx).toBeGreaterThanOrEqual(0);
    expect(authIdx).toBeGreaterThanOrEqual(0);
    expect(tcIdx).toBeLessThan(authIdx);
  });

  test("Art. 17 — anonymise_tc_acceptances failure aborts cascade BEFORE auth-delete", async () => {
    setupSupabaseMocks();

    mockRpc.mockImplementation(async (name: string) => {
      if (name === "anonymise_tc_acceptances") {
        return { data: null, error: { message: "RPC unavailable" } };
      }
      return defaultRpcResult(name);
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toMatch(/failed/i);
    // FK is ON DELETE RESTRICT — auth-delete must NOT be attempted
    // because the cascade would abort with a FK violation anyway.
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
  });

  test("paginates when folder list returns PAGE_SIZE (1000) items", async () => {
    setupSupabaseMocks();

    const fullPage = Array.from({ length: 1_000 }, (_, i) => ({ name: `conv-${i}` }));

    // The chat-attachments list is called BEFORE the dsar-exports
    // list. We track the chat-attachments calls only — bucket
    // discrimination is implicit via mockStorageFrom.
    let chatAttachmentsListCount = 0;
    const bucketCalls: string[] = [];
    mockStorageFrom.mockImplementation((bucket: string) => {
      bucketCalls.push(bucket);
      return { list: mockStorageList, remove: mockStorageRemove };
    });

    mockStorageList.mockImplementation(async (folder: string) => {
      if (folder === "user-123") {
        // Both buckets list the same user prefix; count only the calls
        // that arrive while chat-attachments is the active bucket.
        const activeBucket = bucketCalls[bucketCalls.length - 1];
        if (activeBucket === "chat-attachments") {
          chatAttachmentsListCount++;
          if (chatAttachmentsListCount === 1) {
            return { data: fullPage, error: null };
          }
        }
        return { data: [], error: null };
      }
      return { data: [], error: null };
    });

    await deleteAccount("user-123", "test@example.com");

    // With pagination, chat-attachments folder-level list must be
    // called exactly twice (first page returned PAGE_SIZE items ->
    // fetch second page -> empty -> done).
    expect(chatAttachmentsListCount).toBe(2);
  });

  test("AC25 recovery: anonymise succeeds, auth-delete fails — anonymise re-runs as no-op on retry", async () => {
    // The cascade is designed to be re-runnable. anonymise rows
    // already with requester_ip=NULL + user_agent=NULL is a no-op
    // on the next call (per migration 041 RPC). This test asserts
    // the cascade returns a failure (so callers can retry) WITHOUT
    // skipping anonymise on the second attempt.
    setupSupabaseMocks({
      deleteAuthError: { message: "Auth API timeout" },
    });

    let anonymiseCallCount = 0;
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "anonymise_dsar_export_audit_pii") {
        anonymiseCallCount++;
        return { data: anonymiseCallCount === 1 ? 5 : 0, error: null };
      }
      return defaultRpcResult(name);
    });

    // First attempt: anonymise runs, auth-delete fails.
    const first = await deleteAccount("user-123", "test@example.com");
    expect(first.success).toBe(false);
    expect(anonymiseCallCount).toBe(1);

    // Second attempt: anonymise re-runs (no-op against the empty
    // result set), then auth-delete is re-attempted. The RPC MUST
    // be called again — skipping it would risk anonymise being
    // missed on a code path that succeeded mid-cascade.
    mockAuth.admin.deleteUser.mockResolvedValueOnce({ data: {}, error: null });
    const second = await deleteAccount("user-123", "test@example.com");
    expect(second.success).toBe(true);
    expect(anonymiseCallCount).toBe(2);
  });

  test("does not call remove() when user has zero attachments", async () => {
    setupSupabaseMocks();
    // Default mock already returns { data: [], error: null }

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(true);
    expect(mockStorageRemove).not.toHaveBeenCalled();
  });

  test("Art. 17(3)(e) W38 — pauses at step 1.1 on active OpenCode legal hold before any destructive step and emits Art. 12(4) copy", async () => {
    setupSupabaseMocks({ user: { id: "user-123", email: "test@example.com" } });
    mockRpc.mockImplementation(async (name: string) => {
      if (name === "has_active_opencode_legal_hold_for_user") {
        return { data: true, error: null };
      }
      return defaultRpcResult(name);
    });

    const result = await deleteAccount("user-123", "test@example.com");

    expect(result.success).toBe(false);
    expect(result.error).toContain("GDPR Art. 17(3)(e)");
    expect(result.error).toContain("legal@jikigai.com");
    expect(result.error).toContain("Jikigai operates Soleur");
    expect(result.error).toContain("CNIL");
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockDeleteWorkspace).not.toHaveBeenCalled();
    expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    expect(mockRpc).toHaveBeenCalledTimes(1);
    expect(mockRpc).toHaveBeenCalledWith("has_active_opencode_legal_hold_for_user", {
      p_user_id: "user-123",
    });
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "account-delete",
        op: "opencode-legal-hold-pause",
      }),
    );
  });

  test("Art. 17(3)(e) W38 — fails closed at step 1.1 on RPC error, non-boolean data, or throw, and calls atomic anonymise_opencode_all_with_legal_hold_guard before deleteUser when clear", async () => {
    for (const badAnswer of [
      { data: null, error: { code: "57014", message: "timeout" } },
      { data: 0, error: null },
      { data: null, error: null },
    ]) {
      setupSupabaseMocks({ user: { id: "user-123", email: "test@example.com" } });
      mockRpc.mockImplementation(async (name: string) => {
        if (name === "has_active_opencode_legal_hold_for_user") {
          return badAnswer;
        }
        return defaultRpcResult(name);
      });
      const res = await deleteAccount("user-123", "test@example.com");
      expect(res.success).toBe(false);
      expect(res.error).toContain("could not be verified");
      expect(mockFrom).not.toHaveBeenCalled();
      expect(mockAuth.admin.deleteUser).not.toHaveBeenCalled();
    }

    // Happy path invokes atomic anonymise_opencode_all_with_legal_hold_guard strictly before deleteUser
    setupSupabaseMocks({ user: { id: "user-123", email: "test@example.com" } });
    const order: string[] = [];
    mockRpc.mockImplementation(async (name: string) => {
      order.push(`rpc:${name}`);
      return defaultRpcResult(name);
    });
    mockAuth.admin.deleteUser.mockImplementation(async () => {
      order.push("auth:deleteUser");
      return { data: {}, error: null };
    });

    const ok = await deleteAccount("user-123", "test@example.com");
    expect(ok).toEqual({ success: true });
    expect(order.indexOf("rpc:has_active_opencode_legal_hold_for_user")).toBe(0);
    expect(order.indexOf("rpc:anonymise_opencode_all_with_legal_hold_guard")).toBeGreaterThan(0);
    expect(order.indexOf("rpc:anonymise_opencode_all_with_legal_hold_guard")).toBeLessThan(
      order.indexOf("auth:deleteUser"),
    );
  });
});

// ---------------------------------------------------------------------------
// Rate limiting for account deletion (reuses SlidingWindowCounter)
// ---------------------------------------------------------------------------

describe("account deletion rate limiting", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  test("allows 1 deletion request per 60s window", () => {
    const limiter = new SlidingWindowCounter({
      windowMs: 60_000,
      maxRequests: 1,
    });

    expect(limiter.isAllowed("user-123")).toBe(true);
    expect(limiter.isAllowed("user-123")).toBe(false);
  });

  test("allows deletion again after window expires", () => {
    const limiter = new SlidingWindowCounter({
      windowMs: 60_000,
      maxRequests: 1,
    });

    expect(limiter.isAllowed("user-123")).toBe(true);
    expect(limiter.isAllowed("user-123")).toBe(false);

    vi.advanceTimersByTime(61_000);

    expect(limiter.isAllowed("user-123")).toBe(true);
  });

  test("tracks users independently for deletion rate limit", () => {
    const limiter = new SlidingWindowCounter({
      windowMs: 60_000,
      maxRequests: 1,
    });

    expect(limiter.isAllowed("user-a")).toBe(true);
    expect(limiter.isAllowed("user-a")).toBe(false);
    // Different user is unaffected
    expect(limiter.isAllowed("user-b")).toBe(true);
  });
});
