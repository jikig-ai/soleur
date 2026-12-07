import { ApprovalCanonicalError, canonicalizeVendAction, computeActionHash } from "@/server/approval/canonical";
import { ApprovalServiceError, parseCreateApprovalResult, type ApprovalRpcClient } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { isUuid } from "@/lib/is-uuid";
import { vendCreateRefusalReason } from "./vend-agent-text";
import { VEND_BODY_CAP_BYTES } from "./vend-limits";

/**
 * Creates the credential vend approval row (#11637 PR-3a task 5.2, CTO F11): the one TypeScript caller of mig 198's
 * `create_vend_approval_request`, which is the only creator of vend rows. Dark: no production module calls it yet; PR-3b's
 * dispatcher does, after `decideVend` refused `no-approval` (test/credential-broker/dark-boundary.test.ts).
 *
 * The action is built by the same `canonicalizeVendAction` and hashed by the same `computeActionHash` that `decideVend` uses
 * to look the row up, so the row created here is exactly the row the agent's retry will consume. The caller passes the
 * classified request and the server-side session binding (CLO B-7), never anything the agent named.
 */
export interface VendCreateBinding {
  workspaceId: string;
  conversationId: string;
  requesterUserId: string;
}

export interface VendCreateRequest {
  kind: string;
  host: string;
  fields: unknown;
  /** The REST body's size in bytes (PR-3b's hook reads it to hash it). Over `VEND_BODY_CAP_BYTES` is refused before any RPC. */
  bodyBytes?: number;
}

export type VendCreateOutcome =
  | { ok: true; approvalId: string; created: boolean; notify: boolean; expiresAt: string; requestCount: number }
  | { ok: false; reason: "binding-invalid" | "invalid-action" | "body-too-large" | "denied-recently" | "approval-unavailable"; subreason?: string }
  | { ok: false; reason: "cap"; capScope: "conversation" | "workspace" };

export async function createVendApprovalRequest(client: ApprovalRpcClient, b: VendCreateBinding, r: VendCreateRequest): Promise<VendCreateOutcome> {
  if (![b.workspaceId, b.conversationId, b.requesterUserId].every(isUuid)) return { ok: false, reason: "binding-invalid" };
  if (r.bodyBytes !== undefined && !(Number.isSafeInteger(r.bodyBytes) && r.bodyBytes >= 0 && r.bodyBytes <= VEND_BODY_CAP_BYTES)) {
    return { ok: false, reason: "body-too-large" };
  }
  let action;
  let hash: string;
  try {
    action = canonicalizeVendAction(r.kind, r.host, r.fields);
    hash = computeActionHash({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: b.workspaceId, conversationId: b.conversationId, action });
  } catch (e) {
    return e instanceof ApprovalCanonicalError && e.code === "key_unavailable"
      ? { ok: false, reason: "approval-unavailable", subreason: "key-unavailable" }
      : { ok: false, reason: "invalid-action" };
  }
  // Exactly the function's six parameters, by name (the contract test reads them from the live catalog).
  let data: unknown;
  let error: { code?: string } | null;
  try {
    ({ data, error } = await client.rpc("create_vend_approval_request", {
      p_workspace_id: b.workspaceId,
      p_conversation_id: b.conversationId,
      p_requested_by: b.requesterUserId,
      p_tool_name: CREDENTIAL_VEND_TOOL,
      p_action_sha256: hash,
      p_canonical_action: action,
    }));
  } catch {
    return { ok: false, reason: "approval-unavailable", subreason: "rpc_error" };
  }
  if (error) {
    const refusal = vendCreateRefusalReason(typeof error.code === "string" ? error.code : "");
    return refusal.reason === "cap" ? { ok: false, reason: "cap", capScope: refusal.capScope } : { ok: false, reason: refusal.reason };
  }
  try {
    const res = parseCreateApprovalResult("create_vend_approval_request", data);
    // The row must be the one asked for: a row for another action or conversation is never reported as this request's.
    if (res.approval.action_sha256 !== hash || res.approval.conversation_id !== b.conversationId) {
      return { ok: false, reason: "approval-unavailable", subreason: "bad_payload" };
    }
    return { ok: true, approvalId: res.approval.id, created: res.created, notify: res.notify, expiresAt: res.expiresAt, requestCount: res.requestCount };
  } catch (e) {
    return { ok: false, reason: "approval-unavailable", subreason: e instanceof ApprovalServiceError ? e.code : "bad_payload" };
  }
}
