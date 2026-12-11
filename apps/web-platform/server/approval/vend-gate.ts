/**
 * The credential broker's off switch on the human side (#11637 PR-3b2, AC-B16; CTO G10, R8 and Phase 8 forks A-E).
 *
 * While the `credential-broker` flag is not on for a vend row's workspace, an Owner cannot approve that row: the decide
 * route and the WebSocket decide refuse it before the RPC (`ApprovalBrokerOffError` in decide.ts, outcome `broker_off`),
 * the landing page draws no Approve, and reattach re-sends no vend card. Deny and revoke are never gated.
 *
 * This is the ONE module outside server/credential-broker/ that reads the broker flag for the human surfaces
 * (test/credential-broker/dark-boundary.test.ts SANCTIONED key): one import statement, and the flag's own type is not
 * re-exported (callers use `VendGate`). Nothing in intercept.ts's import closure may import this file.
 *
 * `readDecideTarget` is the decide gate's user-context RLS pre-read (policy `approval_request_owner_select`, Owner only):
 * the row's tool name and workspace, two scalar columns, never the action text. It is the fourth reader in the approval-row
 * census (test/approval/reattach-vend-row.test.ts), which pins the select. The client is the caller's RAW user-context
 * client (SSR or tenant), never the narrowed approval RPC client and never the service client.
 */

import type { SupabaseClient } from "@supabase/supabase-js";
import { resolveCredentialBrokerFlag, type BrokerFlag } from "@/server/credential-broker/flag";

/** The broker flag for a workspace, as the decide surfaces read it. */
export type VendGate = (workspaceId: string) => Promise<BrokerFlag>;

/** The broker flag for the workspace. A throw is a failed read (never on). */
export const resolveVendGate: VendGate = async (workspaceId) => {
  try {
    return await resolveCredentialBrokerFlag({ workspaceId });
  } catch {
    return { on: false, subreason: "read-failed" };
  }
};

/** True when the flag was not read definitively (Flagsmith failed or the env mirror answered): reported as `vendFlagReadFailed`. */
export function isVendFlagReadFailure(flag: Awaited<ReturnType<VendGate>>): boolean {
  return flag.on === false && (flag.subreason === "read-failed" || flag.subreason === "fell-back");
}

/** What the decide gate needs to know about a row. */
export interface DecideTarget {
  toolName: string;
  workspaceId: string;
}

/** The slice of a Supabase client the pre-read uses (structural; never the approval RPC client type). */
export interface DecideTargetClient {
  from(table: string): {
    select(columns: string): {
      eq(column: string, value: string): { maybeSingle(): PromiseLike<{ data: unknown; error: unknown }> };
    };
  };
}

/**
 * The user-context RLS pre-read of one row. Null when no row is visible (an unknown id, or a non-Owner whose RLS hides it):
 * the caller then lets `decide_approval` answer as it does today (42501, a 404). A read error or a malformed row throws.
 */
export async function readDecideTarget(client: DecideTargetClient, id: string): Promise<DecideTarget | null> {
  const { data, error } = await client.from("approval_request").select("tool_name, workspace_id").eq("id", id).maybeSingle();
  if (error) throw new Error("approval decide pre-read failed");
  if (data === null || data === undefined) return null;
  const d = data as { tool_name?: unknown; workspace_id?: unknown };
  if (typeof d.tool_name !== "string" || typeof d.workspace_id !== "string") throw new Error("approval decide pre-read: malformed row");
  return { toolName: d.tool_name, workspaceId: d.workspace_id };
}

/**
 * The decide gate's `readTarget` for a caller's raw user-context client (the SSR client in the route, the socket user's tenant
 * client in ws-handler). The one place the Supabase client is narrowed to `DecideTargetClient`, so neither call site carries a
 * cast, and the narrowed approval RPC client (`toApprovalRpcClient`, which has no `from`) does not compile there.
 */
export function decideTargetReader(client: SupabaseClient): (id: string) => Promise<DecideTarget | null> {
  const narrowed: DecideTargetClient = client as unknown as DecideTargetClient;
  return (id) => readDecideTarget(narrowed, id);
}
