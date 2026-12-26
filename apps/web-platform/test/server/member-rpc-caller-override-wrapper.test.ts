import { describe, test, expect, vi, beforeEach } from "vitest";

// Wrapper-level test for removeWorkspaceMember + updateWorkspaceMemberRole
// (#4779-followup).
//
// Both RPCs run under createServiceClient() (service-role key,
// persistSession:false) where auth.uid() is NULL. Migration 094 widens them to
// accept p_caller_user_id and resolves the caller via
// COALESCE(p_caller_user_id, auth.uid()); the wrappers MUST forward the
// route-verified callerUserId as p_caller_user_id or every call raises 28000 →
// rpc_failed → HTTP 500 (the "Failed to remove member" toast). Mirrors
// transfer-ownership-wrapper.test.ts (migration 092).

const {
  mockRpc,
  mockCreateServiceClient,
  mockAbortSessions,
  mockSessionsGet,
  mockReportSilentFallback,
} = vi.hoisted(() => ({
  mockRpc: vi.fn(),
  mockCreateServiceClient: vi.fn(),
  mockAbortSessions: vi.fn(),
  mockSessionsGet: vi.fn(() => undefined),
  mockReportSilentFallback: vi.fn(),
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: mockCreateServiceClient,
}));

vi.mock("@/server/agent-session-registry", () => ({
  abortAllWorkspaceMemberSessions: mockAbortSessions,
}));

vi.mock("@/server/session-registry", () => ({
  sessions: { get: mockSessionsGet },
}));

vi.mock("@/lib/ws-close-helper", () => ({
  closeWithPreamble: vi.fn(),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));

// (#13891, CLO L1) the removed member's host-only git-data markers in this workspace
const { mockRemoveMarkers } = vi.hoisted(() => ({
  mockRemoveMarkers: vi.fn((..._a: unknown[]) => ({ failed: 0 })),
}));
vi.mock("@/server/git-data-markers", () => ({
  removeUserGitDataMarkers: (...a: unknown[]) => mockRemoveMarkers(...a),
}));

import {
  removeWorkspaceMember,
  updateWorkspaceMemberRole,
} from "@/server/workspace-membership";

const CALLER_ID = "caller-owner-uuid";
const TARGET_ID = "target-member-uuid";
const WORKSPACE_ID = "ws-uuid";

beforeEach(() => {
  vi.clearAllMocks();
  mockSessionsGet.mockReturnValue(undefined);
  mockRpc.mockResolvedValue({ data: null, error: null });
  mockCreateServiceClient.mockReturnValue({ rpc: mockRpc });
});

describe("removeWorkspaceMember wrapper", () => {
  test("(#13891, CLO L1) a successful removal removes the member's git-data markers in THIS workspace only", async () => {
    mockRemoveMarkers.mockReturnValue({ failed: 0 });
    const result = await removeWorkspaceMember({ callerUserId: CALLER_ID, workspaceId: WORKSPACE_ID, inviteeUserId: TARGET_ID });
    expect(result).toEqual({ ok: true });
    expect(mockRemoveMarkers.mock.calls).toEqual([[TARGET_ID, WORKSPACE_ID]]);
  });

  test("(#13891) a refused removal removes no marker", async () => {
    mockRpc.mockResolvedValue({ data: null, error: { message: "not workspace owner" } });
    await removeWorkspaceMember({ callerUserId: CALLER_ID, workspaceId: WORKSPACE_ID, inviteeUserId: TARGET_ID });
    expect(mockRemoveMarkers).not.toHaveBeenCalled();
  });

  test("(#14597) a removal ends the removed member's sessions and preparing pushes in this workspace; a refused one ends nothing", async () => {
    await removeWorkspaceMember({ callerUserId: CALLER_ID, workspaceId: WORKSPACE_ID, inviteeUserId: TARGET_ID });
    expect(mockAbortSessions.mock.calls).toEqual([[WORKSPACE_ID, TARGET_ID]]);
    mockAbortSessions.mockClear();
    mockRpc.mockResolvedValue({ data: null, error: { message: "not workspace owner" } });
    await removeWorkspaceMember({ callerUserId: CALLER_ID, workspaceId: WORKSPACE_ID, inviteeUserId: TARGET_ID });
    expect(mockAbortSessions).not.toHaveBeenCalled();
  });

  // The report (8-hex prefix and count only) is made inside removeUserGitDataMarkers: test/git-data-markers.test.ts.
  test("(#13891) a failed marker removal never fails the removal", async () => {
    mockRemoveMarkers.mockReturnValue({ failed: 1 });
    const result = await removeWorkspaceMember({ callerUserId: CALLER_ID, workspaceId: WORKSPACE_ID, inviteeUserId: TARGET_ID });
    expect(result).toEqual({ ok: true });
  });

  test("forwards p_caller_user_id to the remove_workspace_member RPC payload", async () => {
    const result = await removeWorkspaceMember({
      callerUserId: CALLER_ID,
      workspaceId: WORKSPACE_ID,
      inviteeUserId: TARGET_ID,
    });

    expect(result).toEqual({ ok: true });
    expect(mockRpc).toHaveBeenCalledWith("remove_workspace_member", {
      p_workspace_id: WORKSPACE_ID,
      p_user_id: TARGET_ID,
      p_caller_user_id: CALLER_ID,
    });
  });

  test("short-circuits owner-removes-self before reaching the RPC", async () => {
    const result = await removeWorkspaceMember({
      callerUserId: CALLER_ID,
      workspaceId: WORKSPACE_ID,
      inviteeUserId: CALLER_ID,
    });
    expect(result).toEqual({ ok: false, reason: "owner_cannot_remove_self" });
    expect(mockRpc).not.toHaveBeenCalled();
  });
});

describe("updateWorkspaceMemberRole wrapper", () => {
  test("(#14597) a role change ends the member's sessions and preparing pushes in this workspace; a refused one ends nothing", async () => {
    const change = { callerUserId: CALLER_ID, workspaceId: WORKSPACE_ID, targetUserId: TARGET_ID, newRole: "member" } as const;
    await updateWorkspaceMemberRole(change);
    expect(mockAbortSessions.mock.calls).toEqual([[WORKSPACE_ID, TARGET_ID]]);
    mockAbortSessions.mockClear();
    mockRpc.mockResolvedValue({ data: null, error: { message: "not workspace owner" } });
    await updateWorkspaceMemberRole(change);
    expect(mockAbortSessions).not.toHaveBeenCalled();
  });

  test("forwards p_caller_user_id to the update_workspace_member_role RPC payload", async () => {
    const result = await updateWorkspaceMemberRole({
      callerUserId: CALLER_ID,
      workspaceId: WORKSPACE_ID,
      targetUserId: TARGET_ID,
      newRole: "member",
    });

    expect(result).toEqual({ ok: true });
    expect(mockRpc).toHaveBeenCalledWith("update_workspace_member_role", {
      p_workspace_id: WORKSPACE_ID,
      p_user_id: TARGET_ID,
      p_new_role: "member",
      p_caller_user_id: CALLER_ID,
    });
  });
});
