"use client";

// Away-user landing surface for one approval request (#4672, wireframe 07). Renders the SAME card as the chat thread
// (layout="landing": full-width 48px buttons, Approve above Deny) and sends the decision over HTTP. It holds only the
// server's last word about the row; the card changes state when that word changes, never optimistically.

import { useCallback, useState } from "react";
import { ApprovalRequestCard } from "@/components/chat/approval-request-card";
import { formatExpiryDateTimeTz } from "@/lib/approval-copy";
import { isApprovalDecideOutcomeWire, isApprovalWireStatus } from "@/lib/approval-wire";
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

interface DecideResponse {
  outcome: ApprovalDecideOutcomeWire;
  approval: { status: ApprovalWireStatus; decided_at: string | null };
}

function parseDecideResponse(v: unknown): DecideResponse | null {
  if (!v || typeof v !== "object") return null;
  const o = v as { outcome?: unknown; approval?: { status?: unknown; decided_at?: unknown } };
  if (!isApprovalDecideOutcomeWire(o.outcome)) return null;
  if (!o.approval || !isApprovalWireStatus(o.approval.status)) return null;
  const decidedAt = typeof o.approval.decided_at === "string" ? o.approval.decided_at : null;
  return { outcome: o.outcome, approval: { status: o.approval.status, decided_at: decidedAt } };
}

export function ApprovalLanding({
  approvalId,
  view,
  initial,
  requestCount,
  requester,
  actionSha256,
  canApprove = true,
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
   * A credential vend row's bound `action_sha256` (#11637 PR-3a), passed by the server component for vend rows only. The card
   * echoes it on Approve; a tool-call row never has one, so its decide body is exactly `{ decision }`.
   */
  actionSha256?: string;
  /**
   * #11637 PR-3b2 (AC-B16): false when the server component found the credential broker off, or its flag unreadable, for this
   * vend row's workspace. Approve is then not drawn (frame 03D) and an approved row says it can't be used right now (03E).
   */
  canApprove?: boolean;
}) {
  const [row, setRow] = useState(initial);
  const [outcome, setOutcome] = useState<ApprovalDecideOutcomeWire | undefined>(undefined);

  const onDecide = useCallback(
    async (decision: ApprovalDecisionWire, shownActionSha256?: string): Promise<boolean> => {
      let res: Response;
      try {
        res = await fetch(`/api/approvals/${approvalId}/decide`, {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify(shownActionSha256 !== undefined ? { decision, shownActionSha256 } : { decision }),
        });
      } catch {
        return false;
      }
      // 409 = the vend approve was refused because this page did not show the current request (AP409). Nothing was
      // recorded and the row is unchanged: the card shows the out-of-date alert and offers a reload.
      if (res.status === 409) {
        const body = (await res.json().catch(() => null)) as { outcome?: unknown } | null;
        if (body?.outcome !== "stale") return false;
        setOutcome("stale");
        return true;
      }
      // 403 { outcome: "broker_off" } (AC-B16, frame 03C-L): the page was drawn with Approve, but the credential broker is
      // off for this workspace. Nothing was recorded: the card shows the broker alert, drops Approve and keeps Deny. Any
      // other 403 (the CSRF refusal) is the static error.
      if (res.status === 403) {
        const body = (await res.json().catch(() => null)) as { outcome?: unknown } | null;
        if (body?.outcome !== "broker_off") return false;
        setOutcome("broker_off");
        return true;
      }
      if (!res.ok) return false;
      const parsed = parseDecideResponse(await res.json().catch(() => null));
      if (!parsed) return false;
      setRow((r) => ({
        ...r,
        status: parsed.approval.status,
        decidedAt: parsed.approval.decided_at,
        decidedByViewer:
          parsed.outcome === "decided" || parsed.outcome === "unchanged" || parsed.outcome === "revoked" ? true : r.decidedByViewer,
        revoked: parsed.outcome === "revoked" ? true : r.revoked,
      }));
      setOutcome(parsed.outcome);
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
      decideOutcome={outcome}
      endedAt={row.endedAt}
      expiredAfterApproval={row.status === "expired" && row.decidedAt !== null}
      revoked={row.revoked}
      decidedLabel={decidedLabel}
      actionSha256={actionSha256}
      canApprove={canApprove}
      onDecide={onDecide}
    />
  );
}
