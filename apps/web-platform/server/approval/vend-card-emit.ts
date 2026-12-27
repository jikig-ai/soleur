/**
 * Vend approval card emission and live status updates (#11637 PR-3c, CTO T3, CLO L31(b), CPO P-3c-2).
 *
 * Lives under `server/approval/` so every production `renderApprovalView` / `approvalRequestFrame` sink stays inside
 * the scanned approval boundary (`test/approval/render-sink-scan.test.ts`), while importing neither `ws-handler.ts`,
 * `decide.ts`, nor the service-role Supabase client (`test/approval/decide-boundary.test.ts`).
 *
 * Enforces all five CPO P-3c-2 WS invariants:
 *   1. `agentWaiting: false` (the hook refused synchronously; the agent retries after approval);
 *   2. pending-only emission + bounded `notifyApprovalRequested` only when `created && notify`;
 *   3. `renderApprovalView` runs once on the exact `VendCanonicalAction` persisted for the row;
 *   4. fail-closed `viewerRole` -> `"member"` + `REQUESTER_SELF` behind `isVerifiedRequester`;
 *   5. best-effort non-blocking `approval_status` `"consumed"` frame on successful consume.
 */
import { REQUESTER_SELF } from "@/lib/approval-copy";
import type { WSMessage } from "@/lib/types";

import type { VendCanonicalAction } from "./canonical";
import { approvalRequestFrame } from "./card-frame";
import { isVerifiedRequester } from "./card-visibility";
import { ON_REQUESTED_DEADLINE_MS } from "./gate-flow";
import { notifyApprovalRequested } from "./notify";
import { logApprovalMarker, reportApprovalOp, type ApprovalOpContext } from "./ops";
import { renderApprovalView } from "./render";
import { CREDENTIAL_VEND_TOOL } from "./tools";

export const VIEWER_ROLE_DEADLINE_MS = 5_000;

export interface EmitVendApprovalCardArgs {
  approvalId: string;
  conversationId: string;
  workspaceId: string;
  userId: string;
  requestedByUserId: string | null;
  action: VendCanonicalAction;
  actionSha256: string;
  expiresAt: string;
  requestCount: number;
  created: boolean;
  notify: boolean;
  viewerRole: () => Promise<"owner" | "member">;
  sendToClient: (userId: string, payload: WSMessage) => boolean;
  notifyRequested?: (approvalId: string, workspaceId: string, expiresAt: string | null) => Promise<boolean>;
  onRequestedDeadlineMs?: number;
  viewerRoleDeadlineMs?: number;
}

export interface EmitVendApprovalConsumedArgs {
  approvalId: string;
  conversationId: string;
  workspaceId: string;
  userId: string;
  sendToClient: (userId: string, payload: WSMessage) => boolean;
}

type NotifyOutcome = { kind: "ok" } | { kind: "undelivered" } | { kind: "timeout" } | { kind: "error"; err: unknown };
type ViewerRoleOutcome = { kind: "ok"; role: "owner" | "member" } | { kind: "timeout" } | { kind: "error"; err: unknown };

async function boundedViewerRole(
  fn: () => Promise<"owner" | "member">,
  deadlineMs: number,
): Promise<ViewerRoleOutcome> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const callPromise: Promise<ViewerRoleOutcome> = Promise.resolve()
    .then(fn)
    .then(
      (resolved): ViewerRoleOutcome => ({ kind: "ok", role: resolved === "owner" ? "owner" : "member" }),
      (err): ViewerRoleOutcome => ({ kind: "error", err }),
    );
  callPromise.catch(() => {});
  const timeoutPromise = new Promise<ViewerRoleOutcome>((resolve) => {
    timer = setTimeout(() => resolve({ kind: "timeout" }), deadlineMs);
  });
  try {
    return await Promise.race([callPromise, timeoutPromise]);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

async function boundedNotify(
  fn: () => Promise<boolean>,
  deadlineMs: number,
): Promise<NotifyOutcome> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const callPromise: Promise<NotifyOutcome> = Promise.resolve()
    .then(fn)
    .then(
      (delivered): NotifyOutcome => (delivered ? { kind: "ok" } : { kind: "undelivered" }),
      (err): NotifyOutcome => ({ kind: "error", err }),
    );
  callPromise.catch(() => {});
  const timeoutPromise = new Promise<NotifyOutcome>((resolve) => {
    timer = setTimeout(() => resolve({ kind: "timeout" }), deadlineMs);
  });
  try {
    return await Promise.race([callPromise, timeoutPromise]);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

/**
 * Emits the Owner/requester WS `approval_request` card for a newly created or re-requested pending vend approval,
 * logs `SOLEUR_APPROVAL_REQUESTED`, and dispatches bounded push/email notification when `created && notify`. Never throws.
 */
export async function emitVendApprovalCardAndNotify(a: EmitVendApprovalCardArgs): Promise<void> {
  const ctx: ApprovalOpContext = {
    approvalId: a.approvalId,
    toolName: CREDENTIAL_VEND_TOOL,
    conversationId: a.conversationId,
    workspaceId: a.workspaceId,
    userId: a.userId,
  };

  try {
    logApprovalMarker("SOLEUR_APPROVAL_REQUESTED", {
      approval_id: a.approvalId,
      tool: CREDENTIAL_VEND_TOOL,
      conversation_id: a.conversationId,
      created: a.created,
      request_count: a.requestCount,
    });
  } catch {
    // Logging must never prevent WS card emission or push notification.
  }

  let viewerRole: "owner" | "member";
  const roleOutcome = await boundedViewerRole(a.viewerRole, a.viewerRoleDeadlineMs ?? VIEWER_ROLE_DEADLINE_MS);
  if (roleOutcome.kind === "ok") {
    viewerRole = roleOutcome.role;
  } else if (roleOutcome.kind === "timeout") {
    reportApprovalOp("viewerRoleFailed", null, { ...ctx, extra: { cause: "timeout", code: "role_read_timeout" } });
    viewerRole = "member";
  } else {
    reportApprovalOp("viewerRoleFailed", roleOutcome.err, ctx);
    viewerRole = "member";
  }

  const isSelf = isVerifiedRequester(a.userId, a.requestedByUserId);
  try {
    a.sendToClient(
      a.userId,
      approvalRequestFrame({
        approvalId: a.approvalId,
        conversationId: a.conversationId,
        toolName: CREDENTIAL_VEND_TOOL,
        actionSha256: a.actionSha256,
        view: renderApprovalView(a.action),
        status: "pending",
        expiresAt: a.expiresAt,
        requestCount: a.requestCount,
        viewerRole,
        agentWaiting: false,
        ...(isSelf ? { requester: REQUESTER_SELF } : {}),
      }),
    );
  } catch (err) {
    reportApprovalOp("notifyFailed", err, { ...ctx, extra: { channel: "ws-card" } });
  }

  if (a.created && a.notify) {
    const notifyFn = a.notifyRequested ?? notifyApprovalRequested;
    const deadlineMs = a.onRequestedDeadlineMs ?? ON_REQUESTED_DEADLINE_MS;
    const outcome = await boundedNotify(() => notifyFn(a.approvalId, a.workspaceId, a.expiresAt), deadlineMs);
    if (outcome.kind === "timeout") {
      reportApprovalOp("notifyFailed", null, { ...ctx, extra: { channel: "onRequested", cause: "timeout" } });
    } else if (outcome.kind === "undelivered") {
      reportApprovalOp("notifyFailed", new Error("approval notification not delivered"), { ...ctx, extra: { channel: "onRequested" } });
    } else if (outcome.kind === "error") {
      reportApprovalOp("notifyFailed", outcome.err, { ...ctx, extra: { channel: "onRequested" } });
    }
  }
}

/**
 * Best-effort non-blocking WS status update after a vend approval is consumed so open cards transition to `consumed`.
 * Never throws.
 */
export function emitVendApprovalConsumed(a: EmitVendApprovalConsumedArgs): void {
  try {
    a.sendToClient(a.userId, {
      type: "approval_status",
      approvalId: a.approvalId,
      conversationId: a.conversationId,
      status: "consumed",
      agentWaiting: false,
    });
  } catch (err) {
    reportApprovalOp("notifyFailed", err, {
      approvalId: a.approvalId,
      toolName: CREDENTIAL_VEND_TOOL,
      conversationId: a.conversationId,
      workspaceId: a.workspaceId,
      userId: a.userId,
      extra: { channel: "ws-status" },
    });
  }
}
