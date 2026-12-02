import { describe, test, expect, vi, beforeEach } from "vitest";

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
vi.mock("@/server/agent-runner", () => ({ abortAllUserSessions: vi.fn() }));
vi.mock("@/server/workspace", () => ({
  reapWorkspaceTenantArtifacts: (...a: unknown[]) => mockReap(...a),
  purgeWorkspaceLogoObjects: vi.fn().mockResolvedValue(undefined),
}));
vi.mock("@/server/git-data-replication", () => ({
  removeGitDataRepo: vi.fn().mockResolvedValue({ status: "skipped" }),
}));
vi.mock("@/server/host-roster", () => ({ loadHostRoster: () => mockRoster() }));
const mockReport = vi.fn();
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: (...args: unknown[]) => mockReport(...args),
}));

import { ART17_ERASURE_FEATURE, ART17_WORKSPACE_TREE_ERASURE_OP, deleteAccount } from "../server/account-delete";
import { UID, setupAccountDeleteFakes } from "./helpers/account-delete-ledger-fakes";

const REQUEST_RPC = "record_workspace_tree_erasure_request";
const requestCalls = () => mockRpc.mock.calls.filter((c) => c[0] === REQUEST_RPC);

describe("deleteAccount -> workspace-tree erasure request (#13364)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReport.mockReset();
    mockReap.mockReset().mockResolvedValue(undefined);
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
