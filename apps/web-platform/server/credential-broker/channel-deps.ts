/**
 * Production `channelDepsFactory` for the egress chain (#11637 PR-3c, CTO T3, CLO L28(b), L31(a)-(b), S-F4, R6).
 *
 * Binds every hook channel request strictly to the server-derived `BrokerChannelBinding` (B-7):
 *   - `readFlag`: `resolveCredentialBrokerFlag({ workspaceId })` bounded by `VEND_FLAG_READ_DEADLINE_MS`.
 *   - `readWebAccess`: `resolveWebEgressStrict(requesterUserId, workspaceId)` (NEVER `resolveWebEgress`) bounded by
 *     `VEND_WEB_READ_DEADLINE_MS`; transient DB faults reject cleanly without latching `web-off`.
 *   - `listLive` (CLO B-7/L28(b)): `listLiveApprovals` bound to `binding.conversationId`, filtered strictly to
 *     `tool_name === CREDENTIAL_VEND_TOOL && conversation_id === binding.conversationId && workspace_id === binding.workspaceId && requested_by_user_id === binding.requesterUserId`,
 *     projected via `projectLiveApproval`.
 *   - `consume`: validates UUID + 64-hex hash, runs `consumeApproval` bounded by `VEND_CONSUME_DEADLINE_MS`, and on
 *     `consumed === true` emits non-blocking `emitVendApprovalConsumed` (CPO P-3c-2 invariant 5).
 *   - `createVend` (S-F4 / CLO L31(b)): calls `createVendApprovalRequestForDispatch` enforcing `allowedRepositories`
 *     before any RPC, and on `status === "pending"` fires non-blocking `emitVendApprovalCardAndNotify` from the exact
 *     `(canonicalAction, actionSha256)` persisted (never on CTO R4 `status === "approved"` hash-divergence).
 *   - `audit.vended` / `audit.refused` (CLO L31(a)): unconditionally overwrites `session` from `binding.conversationId`
 *     before `emitCredentialVendLine` / `reportVendRefusal` (which run `safeVendFields`).
 *   - Non-timeout dep failures (plus `createVend` timeouts, which settle at 3 s inside `egress-chain.ts`'s 5 s hook
 *     deadline and report via `channel-dep-failed` with `code: "create-timeout"`) report closed-set debounced
 *     `op: "channel-dep-failed"` (CTO fix-round R6); `VendDeadlineError` timeouts on the other deps are skipped
 *     because `egress-chain.ts` logs `channel-dep-timeout`.
 */
import { APPROVAL_SHA256_HEX_RE } from "@/lib/approval-wire";
import { isUuid } from "@/lib/is-uuid";
import { createServiceClient } from "@/lib/supabase/service";
import { getFreshTenantClient, RuntimeAuthError } from "@/lib/supabase/tenant";
import type { WSMessage } from "@/lib/types";
import { deriveApprovalHashKey } from "@/server/approval/hash-key";
import { toApprovalRpcClient } from "@/server/approval/rpc-client";
import {
  ApprovalServiceError,
  consumeApproval,
  listLiveApprovals,
  type ApprovalRpcClient,
} from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { emitVendApprovalCardAndNotify, emitVendApprovalConsumed } from "@/server/approval/vend-card-emit";
import type { EgressChainChannelDeps } from "@/server/egress-chain";
import { projectLiveApproval, type HookRequestType } from "@/server/egress-chain/protocol";
import { mirrorWithDebounce } from "@/server/observability";
import { resolveWebEgressStrict } from "@/server/resolve-web-egress";

import type { BrokerChannelBinding } from "./b1-seam";
import { resolveCredentialBrokerFlag, type BrokerFlag } from "./flag";
import { emitCredentialVendLine, reportVendRefusal } from "./vend-audit";
import { VEND_REASONS, VEND_RPC_CODES, type VendReason } from "./vend-audit-keys";
import { createVendApprovalRequestForDispatch } from "./vend-create";
import {
  VEND_CONSUME_DEADLINE_MS,
  VEND_FLAG_READ_DEADLINE_MS,
  VEND_LIST_DEADLINE_MS,
  VEND_WEB_READ_DEADLINE_MS,
} from "./vend-limits";
import { VendDeadlineError, within } from "./vend-rpc";

/** Closed set of `tags.code` emitted on `channel-dep-failed` (never DB error text; CLO B-4, CTO R6). */
export const CHANNEL_DEP_FAILURE_CODES = Object.freeze([
  ...VEND_RPC_CODES,
  "key-unavailable",
  "create-mismatch",
  "create-timeout",
  "rpc_error",
  "auth_error",
  "unexpected",
] as const);
export type ChannelDepFailureCode = (typeof CHANNEL_DEP_FAILURE_CODES)[number];

const KNOWN_FAILURE_CODES: ReadonlySet<string> = new Set(CHANNEL_DEP_FAILURE_CODES);
const KNOWN_VEND_REASONS: ReadonlySet<string> = new Set(VEND_REASONS);

function closedFailureCode(raw: unknown, fallback: ChannelDepFailureCode = "unexpected"): ChannelDepFailureCode {
  if (typeof raw === "string" && KNOWN_FAILURE_CODES.has(raw)) return raw as ChannelDepFailureCode;
  return fallback;
}

function failureCodeFromError(err: unknown): ChannelDepFailureCode {
  if (err instanceof RuntimeAuthError) return "auth_error";
  if (err instanceof ApprovalServiceError) return closedFailureCode(err.code, "rpc_error");
  if (typeof err === "object" && err !== null) {
    const code = (err as { code?: unknown }).code;
    if (typeof code === "string" && KNOWN_FAILURE_CODES.has(code)) return code as ChannelDepFailureCode;
  }
  return "unexpected";
}

function failureCodeFromCreateSubreason(subreason: string | undefined): ChannelDepFailureCode {
  if (!subreason) return "rpc_error";
  if (subreason.startsWith("rpc_error:")) {
    return closedFailureCode(subreason.slice("rpc_error:".length), "rpc_error");
  }
  return closedFailureCode(subreason, "rpc_error");
}

function toVendReason(raw: string): VendReason {
  return KNOWN_VEND_REASONS.has(raw) ? (raw as VendReason) : "internal";
}

function reportChannelDepFailed(conversationId: string, request: HookRequestType, code: ChannelDepFailureCode): void {
  try {
    mirrorWithDebounce(
      null,
      {
        feature: "egress-chain",
        op: "channel-dep-failed",
        message: "egress chain channel dep failed",
        tags: { request, code },
        extra: { conversationId },
        fingerprint: ["egress-chain-channel-dep-failed", request, code],
      },
      conversationId,
      `channel-dep-failed:${request}`,
    );
  } catch {
    // Reporting must never break the refusal path.
  }
}

async function defaultResolveViewerRole(userId: string, workspaceId: string): Promise<"owner" | "member"> {
  const tenant = await getFreshTenantClient(userId);
  if (!tenant) throw new Error("viewer role read failed");
  const { data, error } = await tenant.rpc("is_workspace_owner", { p_workspace_id: workspaceId, p_user_id: userId });
  if (error || typeof data !== "boolean") throw new Error("viewer role read failed");
  return data === true ? "owner" : "member";
}

export interface CreateBrokerChannelDepsFactoryOptions {
  /** Session repository allowlist (`admission.scope.repositories`), enforced before `create_vend_approval_request`. */
  allowedRepositories: readonly string[];
  /** Injected WS sender (from `cc-dispatcher.ts`), so no broker or approval module imports `ws-handler.ts`. */
  sendToClient: (userId: string, payload: WSMessage) => boolean;
  /** Test seams; production uses defaults. */
  readFlag?: (workspaceId: string) => Promise<BrokerFlag>;
  readWebAccess?: (userId: string, workspaceId: string) => Promise<boolean>;
  serviceClient?: () => ApprovalRpcClient;
  actionHashKey?: () => Buffer;
  viewerRole?: (userId: string, workspaceId: string) => Promise<"owner" | "member">;
  notifyRequested?: (approvalId: string, workspaceId: string, expiresAt: string | null) => Promise<boolean>;
  audit?: {
    vended: typeof emitCredentialVendLine;
    refused: typeof reportVendRefusal;
  };
}

export function createBrokerChannelDepsFactory(
  opts: CreateBrokerChannelDepsFactoryOptions,
): (binding: BrokerChannelBinding) => EgressChainChannelDeps {
  const allowedRepositories = Object.freeze([...opts.allowedRepositories]);
  const readFlagFn = opts.readFlag ?? ((workspaceId: string) => resolveCredentialBrokerFlag({ workspaceId }));
  const readWebAccessFn = opts.readWebAccess ?? ((userId: string, workspaceId: string) => resolveWebEgressStrict(userId, workspaceId));
  const actionHashKeyFn = opts.actionHashKey ?? (() => deriveApprovalHashKey());
  const viewerRoleFn = opts.viewerRole ?? defaultResolveViewerRole;
  const auditVended = opts.audit?.vended ?? emitCredentialVendLine;
  const auditRefused = opts.audit?.refused ?? reportVendRefusal;

  return (binding: BrokerChannelBinding): EgressChainChannelDeps => {
    let cachedRpc: ApprovalRpcClient | null = null;
    const rpc = (): ApprovalRpcClient => (cachedRpc ??= (opts.serviceClient ?? (() => toApprovalRpcClient(createServiceClient())))());

    return {
      async readFlag() {
        try {
          return await within(Promise.resolve(readFlagFn(binding.workspaceId)), VEND_FLAG_READ_DEADLINE_MS);
        } catch (err) {
          if (err instanceof VendDeadlineError) throw err;
          reportChannelDepFailed(binding.conversationId, "readFlag", failureCodeFromError(err));
          throw new Error("broker flag read failed");
        }
      },

      async readWebAccess() {
        try {
          const on = await within(
            Promise.resolve(readWebAccessFn(binding.requesterUserId, binding.workspaceId)),
            VEND_WEB_READ_DEADLINE_MS,
          );
          return on === true;
        } catch (err) {
          if (err instanceof VendDeadlineError) throw err;
          reportChannelDepFailed(binding.conversationId, "readWebAccess", failureCodeFromError(err));
          throw new Error("web access read failed");
        }
      },

      async listLive() {
        try {
          const rows = await within(listLiveApprovals(rpc(), binding.conversationId), VEND_LIST_DEADLINE_MS);
          return rows
            .filter(
              (r) =>
                r.approval.tool_name === CREDENTIAL_VEND_TOOL &&
                r.approval.conversation_id === binding.conversationId &&
                r.approval.workspace_id === binding.workspaceId &&
                r.approval.requested_by_user_id === binding.requesterUserId,
            )
            .map(projectLiveApproval);
        } catch (err) {
          if (err instanceof VendDeadlineError) throw err;
          reportChannelDepFailed(binding.conversationId, "listLive", failureCodeFromError(err));
          throw err instanceof ApprovalServiceError ? err : new ApprovalServiceError("list_live_approvals", "rpc_error");
        }
      },

      async consume(approvalId, hash) {
        if (!isUuid(approvalId) || !APPROVAL_SHA256_HEX_RE.test(hash)) {
          return { consumed: false, reason: "bad_request" };
        }
        let res: Awaited<ReturnType<typeof consumeApproval>>;
        try {
          res = await within(
            consumeApproval(rpc(), { id: approvalId, hash, conversationId: binding.conversationId }),
            VEND_CONSUME_DEADLINE_MS,
          );
        } catch (err) {
          if (err instanceof VendDeadlineError) throw err;
          reportChannelDepFailed(binding.conversationId, "consume", failureCodeFromError(err));
          return { consumed: false, reason: "rpc_error" };
        }
        if (!res.consumed && res.reason === "rpc_error") {
          reportChannelDepFailed(binding.conversationId, "consume", closedFailureCode(res.code, "rpc_error"));
        }
        if (res.consumed === true) {
          emitVendApprovalConsumed({
            approvalId,
            conversationId: binding.conversationId,
            workspaceId: binding.workspaceId,
            userId: binding.requesterUserId,
            sendToClient: opts.sendToClient,
          });
        }
        return res;
      },

      async createVend(request) {
        let res: Awaited<ReturnType<typeof createVendApprovalRequestForDispatch>>;
        try {
          res = await createVendApprovalRequestForDispatch(rpc(), binding, request, actionHashKeyFn, {
            allowedRepositories,
          });
        } catch (err) {
          reportChannelDepFailed(binding.conversationId, "createVend", failureCodeFromError(err));
          return { ok: false, reason: "approval-unavailable", subreason: "rpc_error" };
        }
        const { outcome } = res;
        if (!outcome.ok && outcome.reason === "approval-unavailable") {
          reportChannelDepFailed(binding.conversationId, "createVend", failureCodeFromCreateSubreason(outcome.subreason));
        }
        if (outcome.ok && outcome.status === "pending" && res.canonicalAction && res.actionSha256) {
          // Non-blocking: card emission + bounded push must never hold open VEND_CREATE_HOOK_DEADLINE_MS (CTO T3).
          void emitVendApprovalCardAndNotify({
            approvalId: outcome.approvalId,
            conversationId: binding.conversationId,
            workspaceId: binding.workspaceId,
            userId: binding.requesterUserId,
            requestedByUserId: binding.requesterUserId,
            action: res.canonicalAction,
            actionSha256: res.actionSha256,
            expiresAt: outcome.expiresAt,
            requestCount: outcome.requestCount,
            created: outcome.created,
            notify: outcome.notify,
            viewerRole: () => viewerRoleFn(binding.requesterUserId, binding.workspaceId),
            sendToClient: opts.sendToClient,
            notifyRequested: opts.notifyRequested,
          });
        }
        return outcome;
      },

      audit: {
        vended(fields) {
          auditVended({ ...fields, session: binding.conversationId });
        },
        refused(fields) {
          auditRefused({ ...fields, reason: toVendReason(fields.reason), session: binding.conversationId });
        },
      },
    };
  };
}
