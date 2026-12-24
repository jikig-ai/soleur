// Shared fixtures for the deleteAccount -> git-data erasure ledger tests
// (account-delete-git-data-ledger*.test.ts). `vi.mock` calls must stay in each test file (hoisting),
// so this exports only the id, the RPC name and the happy-path wiring of the supabase fakes.
import { vi, type Mock } from "vitest";

export const UID = "3f2504e0-4f89-41d3-9a0c-0305e82c3301";
export const LEDGER_RPC = "record_git_data_erasure_pending";
/** Step 3.0 (R4-2, migration 197): the invitation revoke + member read, one call. */
export const REVOKE_READ_RPC = "revoke_invitations_and_read_members";
/** Its solo answer (any user id): no pending invitation revoked, no member row left. */
export const REVOKE_READ_SOLO = { data: [{ revoked: 0, member_user_ids: [] as string[] }], error: null };
/** Step 1.1 (W38, migration 212): OpenCode GDPR Art. 17(3)(e) legal-hold pre-check RPC. */
export const OPENCODE_LEGAL_HOLD_RPC = "has_active_opencode_legal_hold_for_user";
/** Its clear answer: strict boolean false (non-boolean fails closed). */
export const OPENCODE_LEGAL_HOLD_CLEAR = { data: false, error: null };
/** Step 3.9996 (ADR-344, migrations 204–206): Factory Orchestrator Postgres erasure RPC. */
export const FACTORY_ERASE_RPC = "factory_erase_tenant_state";
/** Its solo answer: account-delete fails closed unless tenantErased === true. */
export const FACTORY_ERASE_SOLO = { data: { tenantErased: true }, error: null };
/**
 * Route a service-client rpc fake: step 3.0's revoke + member read answers the solo row, every other RPC goes to
 * `rpc`. For deleteAccount tests that do not exercise step 3.0 (account-delete fails closed on a malformed row).
 */
export const routeRevokeRead =
  (rpc: (name: string, args: unknown) => unknown) =>
  (name: string, args: unknown): unknown =>
    name === REVOKE_READ_RPC ? Promise.resolve(REVOKE_READ_SOLO) : rpc(name, args);

export interface AccountDeleteFakes {
  mockFrom: Mock;
  mockRpc: Mock;
  mockAuth: { admin: { getUserById: Mock; deleteUser: Mock } };
  mockStorageFrom: Mock;
}

/** Wire the supabase fakes so deleteAccount(UID, ...) runs its whole cascade successfully. */
export function setupAccountDeleteFakes({ mockFrom, mockRpc, mockAuth, mockStorageFrom }: AccountDeleteFakes): void {
  mockAuth.admin.getUserById.mockResolvedValue({ data: { user: { id: UID, email: "t@example.test" } }, error: null });
  mockAuth.admin.deleteUser.mockResolvedValue({ data: {}, error: null });
  mockStorageFrom.mockReturnValue({
    list: vi.fn().mockResolvedValue({ data: [], error: null }),
    remove: vi.fn().mockResolvedValue({ data: [], error: null }),
  });
  mockFrom.mockImplementation(() => ({
    update: () => ({ eq: () => ({ in: () => Promise.resolve({ error: null }) }) }),
    delete: () => ({ eq: () => Promise.resolve({ error: null }) }),
    select: () => ({ eq: () => Promise.resolve({ count: 1, data: [], error: null }) }),
  }));
  // Step 1.1 legal-hold check, step 3.0 revoke+read, and step 3.9996 factory_erase_tenant_state
  // must answer their shapes: account-delete fails closed on anything else.
  mockRpc.mockImplementation(async (name: string) => {
    if (name === OPENCODE_LEGAL_HOLD_RPC) return OPENCODE_LEGAL_HOLD_CLEAR;
    if (name === REVOKE_READ_RPC) return REVOKE_READ_SOLO;
    if (name === FACTORY_ERASE_RPC) return FACTORY_ERASE_SOLO;
    return { data: 0, error: null };
  });
}
