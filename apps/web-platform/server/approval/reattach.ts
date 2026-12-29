/**
 * Re-send live approval cards when a client attaches to a conversation (#4672).
 *
 * The stream replay ring buffer does not carry approval frames (a reconnected client would otherwise get no card while
 * the agent stays blocked), so on every session attach the server reads the conversation's `pending` and `approved`
 * rows and emits one `approval_request` per row. The client upserts by approval id, so a re-send is idempotent.
 *
 * Gated by the same flag seam as the gate (no `approval_request` read while the flag is off for the attaching workspace). Each card is rebuilt from the STORED
 * canonical action and re-verified against the stored hash before it is shown: a card that does not hash to the bound
 * value is never rendered (P6: the text the Owner reads cannot disagree with the action that would be consumed).
 *
 * Who sees the action (#9601, ADR-309 flip item 1): the full card goes only to a verified Owner or to the row's verified
 * requester (`canSeeAction`). A redacted waiting frame (`view: null`, `toolName: "redacted"`, no requester key, no field
 * value) is sent for PENDING rows only; an approved row, and a row whose viewer role could not be read, send NO frame to a
 * viewer who cannot see the action. A viewer who is the verified requester gets the literal "you"; an Owner gets the
 * labeler's value for the row's requester. Attach is
 * conversation-creator-only today, so for a non-Owner non-requester this is a defence-in-depth invariant that becomes
 * reachable with shared conversations; test/approval/render-sink-scan.test.ts pins that this file has exactly one gate and
 * one render call.
 */

import { REQUESTER_SELF } from "@/lib/approval-copy";
import type { WSMessage } from "@/lib/types";
import { ApprovalCanonicalError, CANONICAL_VERSION, type CanonicalAction, type VendCanonicalAction } from "./canonical";
import { computeActionHash } from "./hash-key";
import { isApprovalQueueEnabled } from "./flag";
import { reportApprovalOp } from "./ops";
import { renderApprovalView, type ApprovalView } from "./render";
import { approvalRequestFrame } from "./card-frame";
import { canSeeAction, isVerifiedRequester, type RequesterLabelFn } from "./card-visibility";
import { hasWaiter } from "./waiters";
import { listLiveApprovals, type ApprovalRpcClient } from "./service";
import { isSupersededWorkflowAction } from "./superseded";
import { CREDENTIAL_VEND_TOOL, isToolCallApprovalTool } from "./tools";
import { isObj } from "./is-obj";
import type { VendGate } from "./vend-gate";

export interface ReemitArgs {
  userId: string;
  conversationId: string;
  send: (userId: string, payload: WSMessage) => boolean;
  /** Service-role client (list_live_approvals is service-only). */
  client: () => ApprovalRpcClient;
  /** Role of the viewing user in the approval's workspace; a failure is a member (read-only). Read once per workspace per attach. */
  viewerRole: (workspaceId: string) => Promise<"owner" | "member">;
  /**
   * The workspace of the session that is attaching (REQUIRED: the flag is evaluated per workspace, so reading it with no
   * workspace would lose the live card for a workspace-scoped cohort that the gate itself serves). Each row is then
   * checked again against its own `workspace_id`.
   */
  workspaceId: string;
  /**
   * The requester label for an Owner viewer (REQUIRED: a call site that stops passing it fails type-check instead of
   * silently dropping the label). Called with the ROW's workspace, never the attaching session's.
   */
  requesterLabel: RequesterLabelFn;
  /** Test seam; defaults to the flag read for `{userId, workspaceId}`. */
  isEnabled?: (workspaceId: string) => Promise<boolean>;
  /**
   * #11637 PR-3b2 (AC-B16, CTO G10 and Phase 8 fork D): the credential broker flag for a vend row's workspace (REQUIRED, so a
   * call site cannot silently show vend cards while the broker is off). Read only when a live vend row is reached, once per
   * workspace for this attach. Not on: the vend row (pending or approved) is skipped with no frame and no chat line (CPO
   * P-e); the inbox row and the landing page remain. A failed read also reports `vendFlagReadFailed`, once per workspace.
   */
  vendGate: VendGate;
}

/** The stored action when it names a tool with a card (the eight tool-call names, or the credential vend since PR-3a). */
function asCanonical(v: unknown): CanonicalAction | VendCanonicalAction | null {
  if (!isObj(v) || v.v !== CANONICAL_VERSION || typeof v.tool !== "string" || !isObj(v.fields)) return null;
  if (!isToolCallApprovalTool(v.tool) && v.tool !== CREDENTIAL_VEND_TOOL) return null;
  return v as unknown as CanonicalAction | VendCanonicalAction;
}

/** Returns the number of cards re-sent. Never throws: a failure is one op and the inbox row remains the fallback. */
export async function reemitLiveApprovals(a: ReemitArgs): Promise<number> {
  let sent = 0;
  try {
    // The flag, per workspace, memoised for this attach. An error is OFF (an unreadable flag never shows a card).
    const flagByWorkspace = new Map<string, Promise<boolean>>();
    const enabledFor = (workspaceId: string): Promise<boolean> => {
      let p = flagByWorkspace.get(workspaceId);
      if (!p) {
        p = (async () => {
          try {
            return (await (a.isEnabled ?? ((w: string) => isApprovalQueueEnabled({ userId: a.userId, workspaceId: w })))(workspaceId)) === true;
          } catch {
            return false;
          }
        })();
        flagByWorkspace.set(workspaceId, p);
      }
      return p;
    };
    // The viewer's role, per workspace, memoised for this attach (a conversation's rows share a workspace almost always). A
    // failed read is memoised too, so `viewerRoleFailed` is reported once per workspace, and stays fail-closed (member).
    const roleByWorkspace = new Map<string, Promise<{ role: "owner" | "member"; failed: boolean }>>();
    const roleFor = (row: { id: string; tool_name: string; workspace_id: string }): Promise<{ role: "owner" | "member"; failed: boolean }> => {
      let p = roleByWorkspace.get(row.workspace_id);
      if (!p) {
        p = (async () => {
          try {
            // Only a literal "owner" or "member" is a role; any other value (a runtime garbage role included) is a failed read.
            const role = await a.viewerRole(row.workspace_id);
            if (role !== "owner" && role !== "member") throw new Error("viewer role read failed");
            return { role, failed: false };
          } catch (err) {
            reportApprovalOp("viewerRoleFailed", err, { approvalId: row.id, toolName: row.tool_name, conversationId: a.conversationId });
            return { role: "member" as const, failed: true };
          }
        })();
        roleByWorkspace.set(row.workspace_id, p);
      }
      return p;
    };
    // The broker flag per workspace (AC-B16), memoised for this attach and read only for a live vend row. A failed read is
    // reported once per workspace (the memoised promise) and stays closed.
    const brokerByWorkspace = new Map<string, Promise<boolean>>();
    const brokerOnFor = (row: { id: string; workspace_id: string }): Promise<boolean> => {
      let p = brokerByWorkspace.get(row.workspace_id);
      if (!p) {
        p = (async () => {
          let failed = false;
          let on = false;
          try {
            const flag = await a.vendGate(row.workspace_id);
            on = flag.on === true;
            failed = flag.on === false && (flag.subreason === "read-failed" || flag.subreason === "fell-back");
          } catch {
            failed = true;
          }
          if (failed) {
            reportApprovalOp("vendFlagReadFailed", null, { approvalId: row.id, toolName: CREDENTIAL_VEND_TOOL, conversationId: a.conversationId, extra: { stage: "reattach" } });
          }
          return on;
        })();
        brokerByWorkspace.set(row.workspace_id, p);
      }
      return p;
    };
    // Dormant: zero database reads while the flag is off for the attaching session's workspace.
    if (!(await enabledFor(a.workspaceId))) return 0;

    const live = await listLiveApprovals(a.client(), a.conversationId);
    for (const { approval, requestCount } of live) {
      if (approval.status !== "pending" && approval.status !== "approved") continue;
      // #11637 PR-3a: a credential-vend row is re-sent like a tool-call row (its card echoes `action_sha256` on approve). A
      // vend action that is not builder-shaped fails `computeActionHash` below and is a `reattachFailed`, never a card.
      // The row's own workspace decides whether the flow is on for it (a conversation's rows can sit in another workspace
      // than the one the attaching session is bound to).
      if (!(await enabledFor(approval.workspace_id))) continue;
      // AC-B16: no vend card while the credential broker is off (or unreadable) for the row's workspace.
      if (approval.tool_name === CREDENTIAL_VEND_TOOL && !(await brokerOnFor(approval))) continue;
      const action = asCanonical(approval.canonical_action);
      let verified = false;
      let keyUnavailable = false;
      if (action) {
        try {
          verified =
            computeActionHash({
              toolName: approval.tool_name,
              workspaceId: approval.workspace_id,
              conversationId: approval.conversation_id,
              action,
            }) === approval.action_sha256;
        } catch (err) {
          verified = false;
          if (err instanceof ApprovalCanonicalError && err.code === "key_unavailable") keyUnavailable = true;
        }
      }
      if (keyUnavailable) {
        // The hash key is unset: no card can be verified. Same op as the gate's, so one alert covers a mis-deployed container.
        reportApprovalOp("keyUnavailable", null, {
          approvalId: approval.id,
          toolName: approval.tool_name,
          conversationId: a.conversationId,
          extra: { code: "key_unavailable", stage: "reattach" },
        });
        continue;
      }
      if (!action || !verified) {
        reportApprovalOp("reattachFailed", null, {
          approvalId: approval.id,
          toolName: approval.tool_name,
          conversationId: a.conversationId,
          extra: { cause: action ? "hash-mismatch" : "no-canonical-action" },
        });
        continue;
      }
      // #14595: a workflow request saved without its commit cannot be used by any gate, approved or not. No card, and no fault.
      if (isSupersededWorkflowAction(action)) continue;
      const { role: viewerRole, failed: roleReadFailed } = await roleFor(approval);
      const mayView = canSeeAction(a.userId, viewerRole === "owner", approval.requested_by_user_id);
      // A viewer who cannot see the action gets no frame for an approved request (it is not a waiting card), and none when
      // their role could not be read: a redacted "waiting" card shown to an Owner we could not identify would mislead. The
      // next attach recovers; the inbox row and the landing page remain.
      if (!mayView && (roleReadFailed || approval.status === "approved")) continue;
      // The requester line: "you" for the verified requester (no read); an Owner viewer gets the labeler's value for the row's
      // own requester; everyone else gets no key. `requestCount` is a row count of any status and plays no part here.
      let requester: string | undefined;
      try {
        requester = isVerifiedRequester(a.userId, approval.requested_by_user_id)
          ? REQUESTER_SELF
          : viewerRole === "owner"
            ? await a.requesterLabel(approval.workspace_id, a.userId, approval.requested_by_user_id)
            : undefined;
      } catch {
        requester = undefined; // a lookup never costs the card
      }
      // #13872 (T28): built on its own, so a view that cannot be built costs this card and not the ones after it.
      let view: ApprovalView | null;
      try {
        view = mayView ? renderApprovalView(action) : null;
      } catch (err) {
        reportApprovalOp("reattachFailed", err, {
          approvalId: approval.id,
          toolName: approval.tool_name,
          conversationId: a.conversationId,
          extra: { cause: "render" },
        });
        continue;
      }
      a.send(
        a.userId,
        approvalRequestFrame({
          approvalId: approval.id,
          conversationId: approval.conversation_id,
          toolName: mayView ? approval.tool_name : "redacted",
          actionSha256: approval.action_sha256,
          view,
          status: approval.status,
          expiresAt: approval.expires_at,
          requestCount,
          viewerRole,
          // True only when this process still holds the agent's live wait for the request (the session is on this host).
          agentWaiting: hasWaiter(approval.id),
          ...(requester !== undefined ? { requester } : {}),
        }),
      );
      sent += 1;
    }
  } catch (err) {
    reportApprovalOp("reattachFailed", err, { conversationId: a.conversationId, userId: a.userId });
  }
  return sent;
}
