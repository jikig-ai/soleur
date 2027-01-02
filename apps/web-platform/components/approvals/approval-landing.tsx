"use client";

// Away-user landing surface for one approval request (#4672, wireframe 07). Renders the SAME card as the chat thread
// (layout="landing": full-width 48px buttons, Approve above Deny) and sends the decision over HTTP. It holds only the
// server's last word about the row; the card changes state when that word changes, never optimistically.

import { useCallback, useState } from "react";
import { ApprovalRequestCard, type ApprovalDecideReply } from "@/components/chat/approval-request-card";
import { APPROVAL_STATE_COPY, formatExpiryDateTimeTz } from "@/lib/approval-copy";
import { sendApprovalDecision } from "@/lib/approval-decide-client";
import type { ApprovalCardView, ApprovalDecideOutcomeWire, ApprovalDecisionWire, ApprovalWireStatus } from "@/lib/types";

export interface ApprovalLandingRow {
  status: ApprovalWireStatus;
  expiresAt: string;
  decidedAt: string | null;
  /** True when the viewer is the one who decided (drives "by you"). */
  decidedByViewer: boolean;
  /** The retention clock of the row (consume, expiry, revoke or decision time), or null while it is still open. */
  endedAt?: string | null;
  /** True when the request was approved and then taken back (status `rejected` with `revoked_at` set). */
  revoked: boolean;
}

export function ApprovalLanding({
  approvalId,
  view,
  initial,
  requestCount,
  requester,
  actionSha256,
  canApprove = true,
  withoutCommit = false,
}: {
  approvalId: string;
  view: ApprovalCardView | null;
  initial: ApprovalLandingRow;
  requestCount: number;
  /**
   * Who raised the request (#9601), computed by the server component (this client component never imports the labeler,
   * which would drag the service-role client into the browser bundle). Absent when none applies or the lookup failed.
   */
  requester?: string;
  /**
   * The bound `action_sha256` of a credential vend or merge row (#11637 PR-3a, #14893), passed by the server component for these
   * only. The card echoes it on Approve; any other row never has one, so its decide body is exactly `{ decision }`.
   */
  actionSha256?: string;
  /**
   * #11637 PR-3b2 (AC-B16): false when the server component found the credential broker off, or its flag unreadable, for this
   * vend row's workspace. Approve is then not drawn (frame 03D) and an approved row says it can't be used right now (03E).
   */
  canApprove?: boolean;
  /** A workflow request saved before approvals covered a commit (#14595): read only while it is approved and unused, when it can only be revoked or expire. */
  withoutCommit?: boolean;
}) {
  const [row, setRow] = useState(initial);
  const [outcome, setOutcome] = useState<ApprovalDecideOutcomeWire | undefined>(undefined);

  const onDecide = useCallback(
    async (decision: ApprovalDecisionWire, shownActionSha256?: string): Promise<ApprovalDecideReply> => {
      const answer = await sendApprovalDecision({ approvalId, decision, shownActionSha256 });
      if (answer.kind === "signed_out") return "signed_out";
      if (answer.kind === "failed") return false;
      // `stale`: this page did not show the current request (AP409); the card shows the out-of-date alert and offers a reload.
      // `broker_off` (AC-B16, frame 03C-L): the page was drawn with Approve, but the credential broker is off for this
      // workspace; the card shows the broker alert, drops Approve and keeps Deny. Nothing was recorded in either case.
      if (answer.kind !== "settled") {
        setOutcome(answer.kind);
        return true;
      }
      setRow((r) => ({
        ...r,
        status: answer.status,
        decidedAt: answer.decidedAt,
        decidedByViewer:
          answer.outcome === "decided" || answer.outcome === "unchanged" || answer.outcome === "revoked" ? true : r.decidedByViewer,
        revoked: answer.outcome === "revoked" ? true : r.revoked,
      }));
      setOutcome(answer.outcome);
      return true;
    },
    [approvalId],
  );

  const decidedLabel =
    row.decidedAt && row.status !== "expired" && !row.revoked
      ? `${formatExpiryDateTimeTz(row.decidedAt)}${row.decidedByViewer ? " · by you" : ""}`
      : undefined;

  return (
    <ApprovalRequestCard
      layout="landing"
      approvalId={approvalId}
      view={view}
      status={row.status}
      expiresAt={row.expiresAt}
      requestCount={requestCount}
      viewerRole="owner"
      requester={requester}
      // The landing page has no live socket and cannot see the agent's wait: it never claims the agent is waiting or
      // continuing. An approved request is "ask your agent again" until the row says it was used (`consumed`).
      agentWaiting={false}
      agentWaitUnknown
      decideOutcome={outcome}
      endedAt={row.endedAt}
      expiredAfterApproval={row.status === "expired" && row.decidedAt !== null}
      revoked={row.revoked}
      decidedByViewer={row.decidedByViewer}
      decidedLabel={decidedLabel}
      actionSha256={actionSha256}
      canApprove={canApprove}
      approvalUnusable={withoutCommit}
      approvalUnusableLine={withoutCommit ? APPROVAL_STATE_COPY.approvedNoCommitLine : undefined}
      onDecide={onDecide}
    />
  );
}
