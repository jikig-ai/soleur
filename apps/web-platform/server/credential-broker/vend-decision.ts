import { ApprovalCanonicalError, type VendCanonicalAction, canonicalizeVendAction, computeActionHash } from "@/server/approval/canonical";
import { type ConsumeResult, type LiveApproval } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import type { BrokerFlag } from "./flag";
import { isGithubInjectHost } from "./inject-hosts";
import type { VendAuditFields } from "./vend-audit";

/**
 * The vend decision (#11637, ADR-311 D4/D5): may the broker vend one GitHub credential for exactly this request? Pure apart
 * from its injected deps, and dark: no production module calls it (test/credential-broker/dark-boundary.test.ts).
 *
 * The only allow is a consumed approval: one approved, unexpired, action-bound row, consumed atomically by its action hash.
 * Everything else, including anything unexpected, refuses. Each refusal emits exactly one audit refusal. `consumed` means
 * "approval spent", not "write delivered". It never creates a row (the proposal path and the card are PR-3).
 */

export const VEND_REASONS = [
  "flag-off",
  "binding-invalid",
  "not-allowlisted",
  "graphql-refused",
  "read-not-supported",
  "unclassified",
  "invalid-action",
  "approval-unavailable",
  "no-approval",
  "ambiguous-approval",
  "pending",
  "consume-failed",
  "internal",
] as const;
export type VendReason = (typeof VEND_REASONS)[number];

/** From the server-side session registry only, never from request fields (CLO B-7). */
export interface VendBinding {
  sessionId: string;
  workspaceId: string;
  conversationId: string;
  requesterUserId: string;
}

/** Already classified: raw path and receive-pack parsing is PR-3. */
export interface VendRequest {
  host: string;
  method: string;
  kind: "git-push" | "rest" | "graphql" | "read" | "unknown";
  fields: unknown;
}

export interface VendDeps {
  readFlag(p: { workspaceId: string | null }): Promise<BrokerFlag>;
  listLive(conversationId: string): Promise<LiveApproval[]>;
  consume(p: { id: string; hash: string; conversationId: string }): Promise<ConsumeResult>;
  audit: {
    vended(fields: VendAuditFields): void;
    refused(fields: VendAuditFields & { reason: string }): void;
  };
  randomId(): string;
}

export type VendDecision =
  | { allow: true; approvalId: string }
  | { allow: false; reason: VendReason; subreason?: string; approvalId?: string };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const METHODS = new Set(["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"]);
const KINDS = new Set(["git-push", "rest", "graphql", "read"]);
const CONSUME_REASONS = new Set([
  "not_found",
  "hash_mismatch",
  "wrong_conversation",
  "expired",
  "decider_not_owner",
  "requester_not_member",
  "not_approved",
  "already_consumed",
  "rpc_error",
  "bad_request",
]);

const bindingValid = (b: VendBinding): boolean =>
  [b.sessionId, b.workspaceId, b.conversationId, b.requesterUserId].every((v) => typeof v === "string" && UUID.test(v));

export async function decideVend(deps: VendDeps, binding: VendBinding, request: VendRequest): Promise<VendDecision> {
  let base: VendAuditFields = {};
  const refuse = (reason: VendReason, subreason?: string, ids?: { approvalId: string; hash: string }): VendDecision => {
    deps.audit.refused({
      ...base,
      reason,
      ...(subreason ? { subreason } : {}),
      ...(ids ? { approval_id: ids.approvalId, action_sha256: ids.hash } : {}),
    });
    return { allow: false, reason, ...(subreason ? { subreason } : {}), ...(ids ? { approvalId: ids.approvalId } : {}) };
  };
  let vended: { approvalId: string; hash: string } | null = null;
  try {
    base = {
      session: binding.sessionId,
      request_id: deps.randomId(),
      source: "decision",
      host: request.host,
      method: METHODS.has(request.method) ? request.method : "other",
      class: KINDS.has(request.kind) ? request.kind : "unknown",
    };
    // 0. The flag. Off means nothing below runs: no host check, no approval read.
    const flag = await deps.readFlag({ workspaceId: binding.workspaceId });
    if (flag.on !== true) return refuse("flag-off", flag.subreason);
    // 1-3. Binding, host, kind.
    if (!bindingValid(binding)) return refuse("binding-invalid");
    if (!isGithubInjectHost(request.host)) return refuse("not-allowlisted");
    if (request.kind === "graphql") return refuse("graphql-refused");
    if (request.kind === "read") return refuse("read-not-supported");
    if (request.kind !== "git-push" && request.kind !== "rest") return refuse("unclassified");
    // 4-5. The action and its hash.
    let action: VendCanonicalAction;
    let hash: string;
    try {
      action = canonicalizeVendAction(request.kind, request.host, request.fields);
      hash = computeActionHash({
        toolName: CREDENTIAL_VEND_TOOL,
        workspaceId: binding.workspaceId,
        conversationId: binding.conversationId,
        action,
      });
    } catch (e) {
      return e instanceof ApprovalCanonicalError && e.code === "key_unavailable"
        ? refuse("approval-unavailable", "key-unavailable")
        : refuse("invalid-action");
    }
    // 6. Exactly one live row bound to this action, workspace and requester.
    let live: LiveApproval[];
    try {
      live = await deps.listLive(binding.conversationId);
    } catch {
      return refuse("approval-unavailable", "list-failed");
    }
    const rows = live
      .map((l) => l.approval)
      .filter(
        (r) =>
          r.tool_name === CREDENTIAL_VEND_TOOL &&
          r.action_sha256 === hash &&
          r.workspace_id === binding.workspaceId &&
          r.conversation_id === binding.conversationId &&
          r.requested_by_user_id === binding.requesterUserId,
      );
    if (rows.length > 1) return refuse("ambiguous-approval");
    const row = rows[0];
    if (!row) return refuse("no-approval");
    if (row.status === "pending") return refuse("pending", undefined, { approvalId: row.id, hash });
    if (row.status !== "approved") return refuse("no-approval");
    // 7. Spend it. Only the database's own `consumed: true` is an allow.
    const c = await deps.consume({ id: row.id, hash, conversationId: binding.conversationId });
    if (c.consumed !== true) {
      return refuse("consume-failed", CONSUME_REASONS.has(c.reason) ? c.reason : "unknown", { approvalId: row.id, hash });
    }
    vended = { approvalId: row.id, hash };
  } catch {
    // Never passes the error on: its text could carry a path, a query or database text.
    try {
      return refuse("internal");
    } catch {
      return { allow: false, reason: "internal" };
    }
  }
  try {
    deps.audit.vended({ ...base, approval_id: vended.approvalId });
  } catch {
    // The approval is already spent; a failed log line does not change the answer.
  }
  return { allow: true, approvalId: vended.approvalId };
}
