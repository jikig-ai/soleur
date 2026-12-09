import { ApprovalCanonicalError, canonicalizeVendAction } from "@/server/approval/canonical";
import { computeActionHash } from "@/server/approval/hash-key";
import { ApprovalServiceError, parseCreateApprovalResult, type ApprovalRpcClient, type RpcResult } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { isUuid } from "@/lib/is-uuid";
import { vendCreateRefusalReason } from "./vend-agent-text";
import { VEND_BODY_CAP_BYTES, VEND_CREATE_DEADLINE_MS } from "./vend-limits";
import { VendDeadlineError, within, withCode } from "./vend-rpc";

/**
 * Creates the credential vend approval row (#11637 PR-3a task 5.2, CTO F11): the one TypeScript caller of mig 198's
 * `create_vend_approval_request`, which is the only creator of vend rows. Dark: no production module calls it yet; PR-3b's
 * dispatcher does, after `decideVend` refused `no-approval` (test/credential-broker/dark-boundary.test.ts).
 *
 * The action is built by the same `canonicalizeVendAction` and hashed by the same canonical text and HMAC (`computeActionHash`
 * is `computeActionHashWithKey` under `deriveApprovalHashKey()`, server/approval/hash-key.ts) that `decideVend` uses with its
 * `actionHashKey()` to look the row up, so the row created here is exactly the row the agent's retry will consume. The caller passes the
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
  /**
   * The REST body's size in bytes (PR-3b's hook reads it to hash it). Required for `kind = rest` (CTO F57): missing is
   * `invalid-action`. Over `VEND_BODY_CAP_BYTES` is refused before any RPC.
   */
  bodyBytes?: number;
}

export type VendCreateOutcome =
  | {
      ok: true;
      approvalId: string;
      created: boolean;
      notify: boolean;
      expiresAt: string;
      requestCount: number;
      /** An earlier approval for this exact action was already used once (the agent text's `afterUsedApproval`). */
      afterUsedApproval: boolean;
    }
  | { ok: false; reason: "binding-invalid" | "invalid-action" | "body-too-large" | "approval-unavailable"; subreason?: string }
  | { ok: false; reason: "denied-recently"; liftsAt?: string }
  | { ok: false; reason: "cap"; capScope: "conversation" | "workspace" };

/** AP431's HINT, strictly: an ISO-8601 UTC instant to the second, or nothing. */
const LIFT_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/;

/**
 * The block's lift instant as the agent text reads it ("10:42 UTC"), rounded UP to the minute so "after 10:42" is never
 * before the block lifts. Anything else in HINT is dropped, and the text falls back to "in an hour at most".
 */
export function vendLiftsAt(hint: unknown): string | undefined {
  if (typeof hint !== "string" || !LIFT_RE.test(hint)) return undefined;
  const t = Date.parse(hint);
  if (!Number.isFinite(t)) return undefined;
  const up = new Date(Math.ceil(t / 60_000) * 60_000);
  const hh = String(up.getUTCHours()).padStart(2, "0");
  const mm = String(up.getUTCMinutes()).padStart(2, "0");
  return `${hh}:${mm} UTC`;
}

export async function createVendApprovalRequest(client: ApprovalRpcClient, b: VendCreateBinding, r: VendCreateRequest): Promise<VendCreateOutcome> {
  if (![b.workspaceId, b.conversationId, b.requesterUserId].every(isUuid)) return { ok: false, reason: "binding-invalid" };
  if (r.kind === "rest" && r.bodyBytes === undefined) return { ok: false, reason: "invalid-action" };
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
  // Exactly the function's five parameters, by name (the contract test reads them from the live catalog). No tool name:
  // the RPC writes the vend name itself (CTO F56).
  let res: RpcResult;
  try {
    res = await within(
      Promise.resolve(
        client.rpc("create_vend_approval_request", {
          p_workspace_id: b.workspaceId,
          p_conversation_id: b.conversationId,
          p_requested_by: b.requesterUserId,
          p_action_sha256: hash,
          p_canonical_action: action,
        }),
      ),
      VEND_CREATE_DEADLINE_MS,
    );
  } catch (e) {
    return { ok: false, reason: "approval-unavailable", subreason: e instanceof VendDeadlineError ? "create-timeout" : "rpc_error" };
  }
  const { data, error } = res;
  if (error) {
    const code = typeof error.code === "string" ? error.code : "";
    const refusal = vendCreateRefusalReason(code);
    switch (refusal.reason) {
      case "cap":
        return { ok: false, reason: "cap", capScope: refusal.capScope };
      case "denied-recently": {
        const liftsAt = vendLiftsAt(error.hint);
        return liftsAt ? { ok: false, reason: "denied-recently", liftsAt } : { ok: false, reason: "denied-recently" };
      }
      case "binding-invalid":
        return { ok: false, reason: "binding-invalid", subreason: `create-refused:${code}` };
      default:
        return { ok: false, reason: "approval-unavailable", subreason: withCode("rpc_error", code) };
    }
  }
  try {
    const out = parseCreateApprovalResult("create_vend_approval_request", data);
    // The row must be the one asked for: a row for another action, conversation or class is never reported as this
    // request's (CTO F54), and a row filed for another requester is a binding fault, not a store fault.
    if (out.approval.action_sha256 !== hash || out.approval.conversation_id !== b.conversationId || out.approval.tool_name !== CREDENTIAL_VEND_TOOL) {
      return { ok: false, reason: "approval-unavailable", subreason: "bad_payload" };
    }
    if (out.approval.requested_by_user_id !== b.requesterUserId) {
      return { ok: false, reason: "binding-invalid", subreason: "requester-mismatch" };
    }
    return {
      ok: true,
      approvalId: out.approval.id,
      created: out.created,
      notify: out.notify,
      expiresAt: out.expiresAt,
      requestCount: out.requestCount,
      afterUsedApproval: out.previousStatus === "consumed",
    };
  } catch (e) {
    return { ok: false, reason: "approval-unavailable", subreason: e instanceof ApprovalServiceError ? (e.code ?? "bad_payload") : "bad_payload" };
  }
}
