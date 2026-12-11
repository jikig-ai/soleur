// E10/E5 (PR #13387 review): unit tests of the workspace-tree erasure ledger RPC wrappers
// (server/workspace-tree-erasure-ledger.ts): the absent-ledger code map, the bounded/retried request write,
// the retained-reason and keyset-cursor argument shapes, and the 8-hex HMAC id prefix.
import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

const PEPPER = vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "test-pepper-ledger";
  return "test-pepper-ledger";
});

const mockReport = vi.fn();
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: (...args: unknown[]) => mockReport(...args),
}));

import { hashUserId } from "../server/observability";
import {
  __resetIdHashPrefixForTests,
  finalizeWorkspaceTreeErasure,
  idHashPrefix,
  listWorkspaceTreeErasureOpen,
  markWorkspaceTreeErasureDone,
  recordWorkspaceTreeErasureRequest,
  recordWorkspaceTreeErasureRequestWithRetry,
  revokeInvitationsAndReadMembers,
  touchWorkspaceTreeErasureHost,
  WORKSPACE_TREE_REQUEST_WRITE_ATTEMPTS,
  WORKSPACE_TREE_REQUEST_WRITE_TIMEOUT_MS,
  WorkspaceTreeLedgerAbsentError,
  WorkspaceTreeLedgerRpcError,
  workspaceTreeErasureOpenAges,
  workspaceTreeErasureOwnerGone,
} from "../server/workspace-tree-erasure-ledger";

const ID = "3f2504e0-4f89-41d3-9a0c-0305e82c3301";
const ok = (data: unknown = null) => ({ data, error: null });

beforeEach(() => {
  mockReport.mockReset();
  __resetIdHashPrefixForTests();
});
afterEach(() => vi.useRealTimers());

describe("absent-ledger code map", () => {
  for (const code of ["PGRST202", "42883", "42P01"]) {
    test(`${code} -> WorkspaceTreeLedgerAbsentError on every wrapper`, async () => {
      const svc = { rpc: vi.fn(async () => ({ data: null, error: { message: "missing", code } })) };
      await expect(recordWorkspaceTreeErasureRequest(svc as never, ID)).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
      await expect(listWorkspaceTreeErasureOpen(svc as never, "web-3", 5)).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
      await expect(markWorkspaceTreeErasureDone(svc as never, ID, "web-3")).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
      await expect(finalizeWorkspaceTreeErasure(svc as never, ["web-3"])).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
      await expect(workspaceTreeErasureOwnerGone(svc as never, ID)).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
      await expect(workspaceTreeErasureOpenAges(svc as never, ["web-3"], 5)).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
      await expect(touchWorkspaceTreeErasureHost(svc as never, "web-3")).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
      await expect(revokeInvitationsAndReadMembers(svc as never, ID)).rejects.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
    });
  }

  test("any other code is a WorkspaceTreeLedgerRpcError carrying the rpc name and code, never the message", async () => {
    const svc = { rpc: vi.fn(async () => ({ data: null, error: { message: `invalid input syntax for type uuid: "${ID}"`, code: "22P02" } })) };
    const err = await listWorkspaceTreeErasureOpen(svc as never, "web-3", 5).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(WorkspaceTreeLedgerRpcError);
    expect(err).not.toBeInstanceOf(WorkspaceTreeLedgerAbsentError);
    expect((err as WorkspaceTreeLedgerRpcError).rpc).toBe("list_workspace_tree_erasure_open");
    expect((err as WorkspaceTreeLedgerRpcError).code).toBe("22P02");
    expect((err as Error).message).not.toContain(ID);
  });
});

describe("request write (CTO B-10)", () => {
  test("solo: sends only p_workspace_id (resolves against a 195-only database during a rolling deploy)", async () => {
    const svc = { rpc: vi.fn(async () => ok()) };
    await recordWorkspaceTreeErasureRequest(svc as never, ID);
    expect(svc.rpc).toHaveBeenCalledWith("record_workspace_tree_erasure_request", { p_workspace_id: ID });
  });

  test("members remain: sends p_retained_reason = workspace_has_members", async () => {
    const svc = { rpc: vi.fn(async () => ok()) };
    await recordWorkspaceTreeErasureRequest(svc as never, ID, "workspace_has_members");
    expect(svc.rpc).toHaveBeenCalledWith("record_workspace_tree_erasure_request", {
      p_workspace_id: ID,
      p_retained_reason: "workspace_has_members",
    });
  });

  test(`retries up to ${WORKSPACE_TREE_REQUEST_WRITE_ATTEMPTS} attempts and reports a closed cause word`, async () => {
    const svc = { rpc: vi.fn(async () => ({ data: null, error: { message: `boom ${ID}` } })) };
    const out = await recordWorkspaceTreeErasureRequestWithRetry(svc as never, ID);
    expect(out).toEqual({ recorded: false, attempts: 3, cause: "rpc_error" });
    expect(svc.rpc).toHaveBeenCalledTimes(3);
  });

  test("an absent ledger is cause=ledger_absent", async () => {
    const svc = { rpc: vi.fn(async () => ({ data: null, error: { message: "x", code: "PGRST202" } })) };
    expect(await recordWorkspaceTreeErasureRequestWithRetry(svc as never, ID, { attempts: 2 })).toEqual({
      recorded: false,
      attempts: 2,
      cause: "ledger_absent",
    });
  });

  test("a hung attempt is bounded by the timeout and counts as cause=timeout", async () => {
    vi.useFakeTimers();
    const svc = { rpc: vi.fn(() => new Promise(() => {})) };
    const p = recordWorkspaceTreeErasureRequestWithRetry(svc as never, ID);
    await vi.advanceTimersByTimeAsync(WORKSPACE_TREE_REQUEST_WRITE_TIMEOUT_MS * 3 + 10);
    expect(await p).toEqual({ recorded: false, attempts: 3, cause: "timeout" });
  });

  test("a later attempt succeeding records the row and forwards the retained reason each time", async () => {
    let n = 0;
    const svc = { rpc: vi.fn(async () => (++n < 2 ? { data: null, error: { message: "reset" } } : ok())) };
    expect(await recordWorkspaceTreeErasureRequestWithRetry(svc as never, ID, { retainedReason: "workspace_has_members" })).toEqual({
      recorded: true,
    });
    for (const c of svc.rpc.mock.calls as unknown as [string, Record<string, unknown>][]) {
      expect(c[1]).toEqual({ p_workspace_id: ID, p_retained_reason: "workspace_has_members" });
    }
  });
});

describe("fix round 3/4 wrappers (R3-1 heartbeat, R3-5 a + R4-2 invitation revoke and member read)", () => {
  test("the heartbeat sends only the host key and resolves on success", async () => {
    const svc = { rpc: vi.fn(async () => ok()) };
    await expect(touchWorkspaceTreeErasureHost(svc as never, "web-3")).resolves.toBeUndefined();
    expect(svc.rpc).toHaveBeenCalledWith("touch_workspace_tree_erasure_host", { p_host_key: "web-3" });
  });

  test("the one call sends only the workspace id and returns the revoked count and the member ids", async () => {
    const M = "aaaaaaaa-1111-4111-8111-111111111111";
    const svc = { rpc: vi.fn(async () => ok([{ revoked: 2, member_user_ids: [ID, M] }])) };
    await expect(revokeInvitationsAndReadMembers(svc as never, ID)).resolves.toEqual({ revoked: 2, memberUserIds: [ID, M] });
    expect(svc.rpc).toHaveBeenCalledWith("revoke_invitations_and_read_members", { p_workspace_id: ID });
    // a bare object row (not an array) is accepted too
    const one = { rpc: vi.fn(async () => ok({ revoked: 0, member_user_ids: [] })) };
    await expect(revokeInvitationsAndReadMembers(one as never, ID)).resolves.toEqual({ revoked: 0, memberUserIds: [] });
  });

  test("a malformed result is NEVER read as 'no member': it throws rpc_error code=malformed", async () => {
    for (const data of [null, [], [{ revoked: 1 }], [{ revoked: 1, member_user_ids: null }], [{ revoked: "1", member_user_ids: [] }], [{ revoked: 1, member_user_ids: [7] }], 0]) {
      const err = await revokeInvitationsAndReadMembers({ rpc: vi.fn(async () => ok(data)) } as never, ID).catch((e: unknown) => e);
      expect(err, JSON.stringify(data)).toBeInstanceOf(WorkspaceTreeLedgerRpcError);
      expect((err as WorkspaceTreeLedgerRpcError).code).toBe("malformed");
    }
  });

  test("an RPC error throws a WorkspaceTreeLedgerRpcError naming the RPC, never the message", async () => {
    const svc = { rpc: vi.fn(async () => ({ data: null, error: { message: `boom ${ID}`, code: "57014" } })) };
    const err = await revokeInvitationsAndReadMembers(svc as never, ID).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(WorkspaceTreeLedgerRpcError);
    expect((err as WorkspaceTreeLedgerRpcError).rpc).toBe("revoke_invitations_and_read_members");
    expect((err as Error).message).not.toContain(ID);
  });

  test("R4-5: finalize returns the retained count; a 196-shaped row (no retained column) reads 0", async () => {
    const svc = { rpc: vi.fn(async () => ok([{ finalized: 3, mismatch_host_keys: ["web-9"], retained: 2 }])) };
    await expect(finalizeWorkspaceTreeErasure(svc as never, ["web-3"])).resolves.toEqual({ finalized: 3, mismatchHostKeys: ["web-9"], retained: 2 });
    const old = { rpc: vi.fn(async () => ok([{ finalized: 1, mismatch_host_keys: [] }])) };
    await expect(finalizeWorkspaceTreeErasure(old as never, ["web-3"])).resolves.toEqual({ finalized: 1, mismatchHostKeys: [], retained: 0 });
  });
});

describe("list_open keyset cursor (CTO D3)", () => {
  test("no cursor: only host + limit (an older 2-arg function still resolves)", async () => {
    const svc = { rpc: vi.fn(async () => ok([])) };
    await listWorkspaceTreeErasureOpen(svc as never, "web-3", 25);
    expect(svc.rpc).toHaveBeenCalledWith("list_workspace_tree_erasure_open", { p_host_key: "web-3", p_limit: 25 });
  });

  test("a cursor sends both keyset params", async () => {
    const svc = { rpc: vi.fn(async () => ok([])) };
    await listWorkspaceTreeErasureOpen(svc as never, "web-3", 25, { requestedAt: "2026-12-01T00:00:00Z", workspaceId: ID });
    expect(svc.rpc).toHaveBeenCalledWith("list_workspace_tree_erasure_open", {
      p_host_key: "web-3",
      p_limit: 25,
      p_after_requested_at: "2026-12-01T00:00:00Z",
      p_after_workspace_id: ID,
    });
  });

  test("rows that are not a uuid are dropped", async () => {
    const svc = {
      rpc: vi.fn(async () =>
        ok([
          { workspace_id: ID, requested_at: "2026-12-01T00:00:00Z" },
          { workspace_id: "../etc", requested_at: "2026-12-01T00:00:00Z" },
        ]),
      ),
    };
    expect(await listWorkspaceTreeErasureOpen(svc as never, "web-3", 25)).toEqual([{ workspaceId: ID, requestedAt: "2026-12-01T00:00:00Z" }]);
  });
});

describe("idHashPrefix (CTO D4 / E5)", () => {
  test("is the first 8 hex of the pepper-keyed hashUserId of the lowercased id", () => {
    expect(idHashPrefix(ID)).toBe(hashUserId(ID, PEPPER).slice(0, 8));
    expect(idHashPrefix(ID.toUpperCase())).toBe(idHashPrefix(ID));
    expect(idHashPrefix(ID)).toMatch(/^[0-9a-f]{8}$/);
    expect(mockReport).not.toHaveBeenCalled();
  });

  test("an unset pepper fails LOUDLY: the full sentinel (never a collapsed 8-char prefix) and ONE Sentry event", () => {
    expect(idHashPrefix(ID, "")).toBe("pepper_unset");
    expect(idHashPrefix("aaaaaaaa-1111-4111-8111-111111111111", "")).toBe("pepper_unset");
    expect(mockReport).toHaveBeenCalledTimes(1);
    expect(mockReport.mock.calls[0][0]).toBeNull();
    expect(mockReport.mock.calls[0][1]).toMatchObject({ op: "workspace-tree-erasure", tags: { kind: "pepper-unset" } });
    expect(JSON.stringify(mockReport.mock.calls[0][1])).not.toContain(ID);
  });
});
