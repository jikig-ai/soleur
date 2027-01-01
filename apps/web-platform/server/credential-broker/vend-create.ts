import {
  ApprovalCanonicalError,
  canonicalizeVendAction,
  computeActionHashWithKey,
  type VendCanonicalAction,
} from "@/server/approval/canonical";
import { ApprovalServiceError, parseCreateApprovalResult, type ApprovalRpcClient, type ApprovalStatus, type RpcResult } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { isUuid } from "@/lib/is-uuid";
import { vendCreateRefusalReason } from "./vend-agent-text";
import { vendSubreason, type VendSubreason } from "./vend-audit-keys";
import { VEND_BODY_CAP_BYTES, VEND_CREATE_DEADLINE_MS } from "./vend-limits";
import { VendDeadlineError, within, withCode } from "./vend-rpc";

/**
 * Creates the credential vend approval row (#11637 PR-3a task 5.2, CTO F11; wired in PR-3c via `channel-deps.ts`): the one
 * TypeScript caller of mig 198's `create_vend_approval_request`, which is the only creator of vend rows. Reached in
 * production only through the dark-boundary seam (`b1-seam.ts` -> `channel-deps.ts`) when Flagsmith answers that
 * `credential-broker` is on for the workspace and the B-1/B-11 stores admit the session (test/credential-broker/dark-boundary.test.ts).
 *
 * The action is built by the same `canonicalizeVendAction` and hashed by the same canonical text and HMAC
 * (`computeActionHashWithKey`) that `decideVend` uses to look the row up, under the key the caller injects (review of #13848,
 * CTO R4): the dispatcher passes `deriveApprovalHashKey` (server/approval/hash-key.ts), as it does for `decideVend`'s
 * `actionHashKey()`, so the row created here is exactly the row the agent's retry will consume. Only the key's source moved
 * here: the hash construction, the canonical text, the HKDF info and hash-key.ts's derivation are unchanged. The caller passes
 * the classified request and the server-side session binding (CLO B-7), never anything the agent named.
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
      /**
       * The row's status (CTO R4). On a conflict (`created: false`) it is the live row's: `approved` there means the caller's
       * lookup missed a row the create found for the same action, so their hashes disagree.
       */
      status: ApprovalStatus;
    }
  /** `subreason`: a member of the audit's closed set (data P3-2: a new one that is not fails to compile). */
  | { ok: false; reason: "binding-invalid" | "invalid-action" | "body-too-large" | "approval-unavailable"; subreason?: VendSubreason }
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

export interface VendCreateDispatchOptions {
  /** Session repository allowlist (`admission.scope.repositories`): when provided, enforced before any RPC (S-3c-2). */
  allowedRepositories?: readonly string[];
}

export interface VendCreateDispatchResult {
  outcome: VendCreateOutcome;
  /** The exact canonicalized action persisted to `approval_request` on `outcome.ok === true` (CLO L31(b)). */
  canonicalAction?: VendCanonicalAction;
  /** The exact HMAC-SHA256 hash persisted to `approval_request` on `outcome.ok === true` (CLO L31(b)). */
  actionSha256?: string;
}

/**
 * Dispatcher-side vend create (#11637 PR-3c, CTO T3, S-3c-2, CLO L31(b)): canonicalizes the request once, enforces
 * `opts.allowedRepositories` before any RPC, hashes under `actionHashKey`, persists via `create_vend_approval_request`,
 * and returns the exact `(canonicalAction, actionSha256)` alongside `outcome` so card emission renders the exact object hashed.
 */
export async function createVendApprovalRequestForDispatch(
  client: ApprovalRpcClient,
  b: VendCreateBinding,
  r: VendCreateRequest,
  actionHashKey: () => Buffer,
  opts?: VendCreateDispatchOptions,
): Promise<VendCreateDispatchResult> {
  if (![b.workspaceId, b.conversationId, b.requesterUserId].every(isUuid)) return { outcome: { ok: false, reason: "binding-invalid" } };
  if (r.kind === "rest" && r.bodyBytes === undefined) return { outcome: { ok: false, reason: "invalid-action" } };
  if (r.bodyBytes !== undefined && !(Number.isSafeInteger(r.bodyBytes) && r.bodyBytes >= 0 && r.bodyBytes <= VEND_BODY_CAP_BYTES)) {
    return { outcome: { ok: false, reason: "body-too-large" } };
  }
  let action: VendCanonicalAction;
  try {
    action = canonicalizeVendAction(r.kind, r.host, r.fields);
  } catch {
    return { outcome: { ok: false, reason: "invalid-action" } };
  }
  if (opts?.allowedRepositories !== undefined) {
    const repo = action.fields.repository;
    if (typeof repo !== "string" || !opts.allowedRepositories.includes(repo)) {
      return { outcome: { ok: false, reason: "invalid-action", subreason: "outside-allowlist" } };
    }
  }
  // The key in its own try: whatever the source throws is a key failure, never its text.
  let key: Buffer;
  try {
    key = actionHashKey();
  } catch {
    return { outcome: { ok: false, reason: "approval-unavailable", subreason: "key-unavailable" } };
  }
  let hash: string;
  try {
    hash = computeActionHashWithKey({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: b.workspaceId, conversationId: b.conversationId, action }, key);
  } catch (e) {
    return e instanceof ApprovalCanonicalError && e.code === "key_unavailable"
      ? { outcome: { ok: false, reason: "approval-unavailable", subreason: "key-unavailable" } }
      : { outcome: { ok: false, reason: "invalid-action" } };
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
    return { outcome: { ok: false, reason: "approval-unavailable", subreason: e instanceof VendDeadlineError ? "create-timeout" : "rpc_error" } };
  }
  const { data, error } = res;
  if (error) {
    const code = typeof error.code === "string" ? error.code : "";
    const refusal = vendCreateRefusalReason(code);
    switch (refusal.reason) {
      case "cap":
        return { outcome: { ok: false, reason: "cap", capScope: refusal.capScope } };
      case "denied-recently": {
        const liftsAt = vendLiftsAt(error.hint);
        return { outcome: liftsAt ? { ok: false, reason: "denied-recently", liftsAt } : { ok: false, reason: "denied-recently" } };
      }
      case "binding-invalid":
        // vendCreateRefusalReason answered binding-invalid only for a VEND_CREATE_REFUSED_CODES member; filtered all the same.
        return { outcome: { ok: false, reason: "binding-invalid", subreason: vendSubreason(`create-refused:${code}`) } };
      default:
        return { outcome: { ok: false, reason: "approval-unavailable", subreason: withCode("rpc_error", code) } };
    }
  }
  try {
    const out = parseCreateApprovalResult("create_vend_approval_request", data);
    // The row must be the one asked for: a row for another action, conversation or class is never reported as this
    // request's (CTO F54; `create-mismatch`, told apart from a payload that did not parse, CTO R4), and a row filed for
    // another requester is a binding fault, not a store fault.
    if (out.approval.action_sha256 !== hash || out.approval.conversation_id !== b.conversationId || out.approval.tool_name !== CREDENTIAL_VEND_TOOL) {
      return { outcome: { ok: false, reason: "approval-unavailable", subreason: "create-mismatch" } };
    }
    if (out.approval.requested_by_user_id !== b.requesterUserId) {
      return { outcome: { ok: false, reason: "binding-invalid", subreason: "requester-mismatch" } };
    }
    return {
      outcome: {
        ok: true,
        approvalId: out.approval.id,
        created: out.created,
        notify: out.notify,
        expiresAt: out.expiresAt,
        requestCount: out.requestCount,
        // `used_before` (mig 214) sees past a later card that expired or was denied; a database before 214 does not answer it.
        afterUsedApproval: out.usedBefore ?? out.previousStatus === "consumed",
        status: out.approval.status,
      },
      canonicalAction: action,
      actionSha256: hash,
    };
  } catch (e) {
    // A service error's code is free text: kept only when it is a closed-set member (it is `bad_payload` today).
    return {
      outcome: {
        ok: false,
        reason: "approval-unavailable",
        subreason: e instanceof ApprovalServiceError && e.code !== undefined ? vendSubreason(e.code) : "bad_payload",
      },
    };
  }
}

/**
 * `actionHashKey`: the 32-byte action-hash key, the same one the caller's `decideVend` hashes with. Any throw, a key that is not
 * 32 bytes, or an all-zero key refuses `approval-unavailable` / `key-unavailable` before any RPC.
 */
export async function createVendApprovalRequest(
  client: ApprovalRpcClient,
  b: VendCreateBinding,
  r: VendCreateRequest,
  actionHashKey: () => Buffer,
): Promise<VendCreateOutcome> {
  const res = await createVendApprovalRequestForDispatch(client, b, r, actionHashKey);
  return res.outcome;
}
