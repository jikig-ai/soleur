/**
 * The one builder of the `approval_request` card frame (#11637 PR-3a, CTO F16). The gate flow (a tool-call request), the
 * reattach re-send and, from PR-3b, the credential broker's dispatcher (a vend request) all emit a card through it, so the
 * frame's shape is decided in one place: a credential vend or merge card carries the row's `action_sha256`, which the card echoes
 * on approve (CTO F15); any other card carries none. The wire schema refuses a frame that breaks that rule.
 */

import type { ApprovalCardView, WSMessage } from "@/lib/types";
import { approvalNeedsShownHash } from "@/lib/approval-wire";

export type ApprovalRequestFrame = Extract<WSMessage, { type: "approval_request" }>;

export interface ApprovalCardFrameInput {
  approvalId: string;
  conversationId: string;
  /** The row's tool name, or "redacted" for a viewer the action is withheld from. */
  toolName: string;
  /** The row's `action_sha256`; carried on the frame only for a credential vend or merge card. */
  actionSha256: string;
  view: ApprovalCardView | null;
  status: "pending" | "approved";
  expiresAt: string;
  requestCount: number;
  viewerRole: "owner" | "member";
  agentWaiting?: boolean;
  requester?: string;
}

export function approvalRequestFrame(i: ApprovalCardFrameInput): ApprovalRequestFrame {
  return {
    type: "approval_request",
    approvalId: i.approvalId,
    conversationId: i.conversationId,
    toolName: i.toolName,
    view: i.view,
    status: i.status,
    expiresAt: i.expiresAt,
    requestCount: i.requestCount,
    viewerRole: i.viewerRole,
    ...(i.agentWaiting !== undefined ? { agentWaiting: i.agentWaiting } : {}),
    ...(i.requester !== undefined ? { requester: i.requester } : {}),
    ...(approvalNeedsShownHash(i.toolName) ? { actionSha256: i.actionSha256 } : {}),
  };
}
