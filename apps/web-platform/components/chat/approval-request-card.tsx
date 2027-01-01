"use client";

// Durable approval request card (#4672, wireframes 01-05 and 07). ONE component for the in-thread card (WebSocket) and
// the away-user landing page. `layout` changes the looks and how the sign-in link opens; the caller's props say what it
// knows about the agent.
//
// Trust boundary (single-user-incident class):
//   - Every value shown comes from `view`, which the SERVER built from the canonical action that is also hashed
//     (server/approval/render.ts). The card never receives agent prose and renders every value as a plain React text
//     node (never markdown, never HTML, never a link built from a value). Invisible direction/zero-width controls are
//     made visible rather than dropped, so a right-to-left override cannot make one address look like another.
//   - Values are never truncated: a long block scrolls inside the card with a visible "N more lines" marker.
//   - Fail closed: a decide that cannot be confirmed shows a static error and unlocks the buttons. There is no
//     optimistic approved state; the card changes state only when the server reports it (props).
//   - A non-owner never gets Approve or Deny (they are absent, not disabled); the server refuses a non-owner decide too.
//   - No state claims an outcome. Approval releases the request to the agent; what the agent does next is not reported. The one
//     exception is a merge (#14893): the server sends how it ended, and "Merged" is shown only after GitHub confirmed it.
//   - Credential vend card (#11637 PR-3a, CTO F15): Approve echoes the `actionSha256` the server sent with THIS view,
//     unchanged and never recomputed, so the database records an approval only for the action that was on screen (AP409
//     otherwise, the "stale" outcome). A merge card (#14893) does the same. Any other tool-call card never sends a hash.
//   - Approving unavailable (#11637 PR-3b2, AC-B16, frames 03C-03E): while the credential broker is off for the workspace a
//     vend approve is refused before it is recorded (`broker_off`): the card shows the alert with Deny only and moves focus
//     to Deny. The landing page can also know it at render (`canApprove` false): no Approve, and an approved row says it
//     can't be used right now. A tool-call card is never affected.

import { useEffect, useId, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { usePendingAction } from "@/hooks/use-pending-action";
import {
  AGENT_WAIT_MINUTES,
  APPROVAL_COPY,
  APPROVAL_RETENTION_DAYS,
  APPROVAL_STATE_COPY,
  MERGE_CARD_COPY,
  REQUESTER_SELF,
  VEND_CARD_COPY,
  formatExpiry,
  formatExpiryDateTimeTz,
} from "@/lib/approval-copy";
import { approvalSignInPath } from "@/lib/approval-decide-client";
import { warnSilentFallback } from "@/lib/client-observability";
import {
  BLOCK_VISIBLE_LINES,
  deriveApprovalCardState,
  isDecidable,
  isRevocable,
  isRevokeTooLate,
  revealInvisible,
  VEND_FOLD_LINES,
  type ApprovalCardState,
} from "@/lib/approval-card-state";
import {
  MergeBoundBlock,
  MergePendingNotices,
  MergePullLink,
  mergeStateText,
  useMergeWaitOver,
  type MergeTone,
} from "@/components/chat/merge-approval-card";
import type {
  ApprovalCardVendBody,
  ApprovalCardVendBodyEntry,
  ApprovalCardVendView,
  ApprovalCardView,
  ApprovalCardViewSpan,
  ApprovalDecideOutcomeWire,
  ApprovalDecisionWire,
  ApprovalMergeResultWire,
  ApprovalWireStatus,
} from "@/lib/types";

/** What a decision came to for the card: applied, no usable answer, or not recorded because the Owner must sign in again. */
export type ApprovalDecideReply = boolean | "signed_out";

export interface ApprovalRequestCardProps {
  approvalId: string;
  /**
   * Null means one of two different things, told apart by the viewer's role (the wire has no third flag): for an Owner the
   * stored text was removed by the retention scrub (the details-removed state); for a member the action text is WITHHELD
   * from this viewer (#9601) and the card shows the waiting copy with no bound block.
   */
  view: ApprovalCardView | null;
  status: ApprovalWireStatus;
  expiresAt: string;
  requestCount: number;
  viewerRole: "owner" | "member";
  /**
   * Who raised the request (#9601): "you" for the verified requester, an email or "a workspace member" for an Owner. Shown as
   * a plain-text line for an Owner only; absent when the server sent none (a failed lookup omits it).
   */
  requester?: string;
  /** True while the agent is still inside its in-session wait (server truth, except when `agentWaitUnknown` is set). */
  agentWaiting: boolean;
  /**
   * Nobody can tell this card whether the agent still waits: always on the landing page, and in the chat after an answer that
   * came while the socket was down. The card then makes no claim about it and states no duration.
   */
  agentWaitUnknown?: boolean;
  /** The server's reply to THIS viewer's own decide, when there was one (conflict, already_decided, revoked, expired and closed). */
  decideOutcome?: ApprovalDecideOutcomeWire;
  /** Approved, but the server found it can never be used (decider lost Owner standing, requester left, or no commit in the request): no "ask again" and no revoke hint. */
  approvalUnusable?: boolean;
  /** Why, when it is not a change of membership or roles. */
  approvalUnusableLine?: string;
  /** Approved, then expired unused. The landing page knows it from the row; the chat when it saw the approval or a decide answer says so. */
  expiredAfterApproval?: boolean;
  /** A rejected request that was an approval taken back (revoked). The landing page can tell from the row; the live wire says `revoked` as the outcome. */
  revoked?: boolean;
  /** Render-time banner on an older pending card when a newer one exists for the same conversation and tool. */
  newerRequestExists?: boolean;
  /**
   * When the request reached its final state (the retention clock: consume, expiry, revoke or decision time). Lets the
   * details-removed card name the day count only when the row is at least that many days past its end, i.e. the removal
   * was the schedule; any other case (early removal on account erasure, unknown end) reads the neutral variant.
   */
  endedAt?: string | null;
  /** False when somebody else decided, or nobody knows who did: the denied card then does not say "you". */
  decidedByViewer?: boolean;
  /** Right-hand meta of a resolved card, e.g. "Today 10:42 · by you". Built by the caller from data it holds. */
  decidedLabel?: string;
  /** Name and role of whoever decided first, for the loser state. Absent = the neutral wording (the wire does not carry it). */
  alreadyDecidedBy?: { name: string; role: string } | null;
  /**
   * Sends the decision and resolves when the server's answer is applied to this card's props. Return false (or throw) when
   * there is no usable answer: the card then shows the static error. Return "signed_out" when the decision was not recorded
   * because the Owner must sign in again: the card says so instead, with a link. It never leaves the page by itself, because the
   * chat can hold a message that was not sent yet.
   */
  onDecide: (decision: ApprovalDecisionWire, shownActionSha256?: string) => ApprovalDecideReply | Promise<ApprovalDecideReply>;
  /**
   * The bound `action_sha256` of a vend or merge row, as the server sent it with this view. Echoed as `onDecide`'s second argument
   * on Approve only, and only when the view is one of these; the caller passes it for these rows only.
   */
  actionSha256?: string;
  /** How a released merge ended, when this page was told. */
  mergeResult?: ApprovalMergeResultWire;
  /**
   * #11637 PR-3b2 (AC-B16): false when the server component found the credential broker off (or unreadable) for this vend
   * row's workspace at render. Then Approve is not drawn, a pending card shows the approving-unavailable note and an approved
   * card says it can't be used right now. Ignored for a tool-call card. Defaults to true (the chat card never passes it).
   */
  canApprove?: boolean;
  layout?: "chat" | "landing";
  /** Test seam for the countdown. */
  now?: () => number;
}

interface StateStyle {
  box: string;
  badge: string;
  icon: "none" | "lock" | "check" | "warn" | "x" | "info";
}

const BOX_BASE = "rounded-xl border-2 p-4 md:p-5";

const STATE_STYLE: Record<ApprovalCardState, StateStyle> = {
  pending_owner: {
    box: `${BOX_BASE} border-soleur-border-emphasized bg-soleur-accent-gold-fill/[0.07]`,
    badge: "bg-soleur-accent-gold-fill text-soleur-text-on-accent",
    icon: "none",
  },
  pending_member: {
    box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`,
    badge: "bg-soleur-bg-surface-2 text-soleur-accent-gold-text",
    icon: "lock",
  },
  released: {
    box: `${BOX_BASE} border-green-500/60 bg-green-950/20`,
    badge: "bg-green-500/15 text-green-400",
    icon: "check",
  },
  approved_late: {
    box: `${BOX_BASE} border-amber-500/60 bg-amber-950/20`,
    badge: "bg-amber-500/15 text-amber-400",
    icon: "warn",
  },
  denied: { box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`, badge: "bg-soleur-bg-surface-2 text-soleur-text-secondary", icon: "x" },
  revoked: { box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`, badge: "bg-soleur-bg-surface-2 text-soleur-text-secondary", icon: "x" },
  expired: { box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`, badge: "bg-soleur-bg-surface-2 text-soleur-text-secondary", icon: "x" },
  expired_after_approval: {
    box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`,
    badge: "bg-soleur-bg-surface-2 text-soleur-text-secondary",
    icon: "x",
  },
  already_decided: {
    box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`,
    badge: "bg-soleur-bg-surface-2 text-soleur-text-secondary",
    icon: "info",
  },
  conversation_closed: {
    box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`,
    badge: "bg-soleur-bg-surface-2 text-soleur-text-secondary",
    icon: "lock",
  },
  details_removed: {
    box: `${BOX_BASE} border-soleur-border-default bg-soleur-bg-surface-1`,
    badge: "bg-soleur-bg-surface-2 text-soleur-text-secondary",
    icon: "x",
  },
};

/** The looks of a decided merge: green only once GitHub confirmed it (wireframe 56). */
const MERGE_TONE: Record<MergeTone, StateStyle> = {
  green: STATE_STYLE.released,
  amber: STATE_STYLE.approved_late,
  neutral: { ...STATE_STYLE.denied, icon: "info" },
};

const BADGE_TEXT: Record<ApprovalCardState, string> = {
  pending_owner: APPROVAL_STATE_COPY.badge.pending,
  pending_member: APPROVAL_STATE_COPY.badge.waitingForOwner,
  released: APPROVAL_STATE_COPY.badge.released,
  approved_late: APPROVAL_STATE_COPY.badge.approvedLate,
  denied: APPROVAL_STATE_COPY.badge.denied,
  revoked: APPROVAL_STATE_COPY.badge.revoked,
  expired: APPROVAL_STATE_COPY.badge.expired,
  expired_after_approval: APPROVAL_STATE_COPY.badge.expiredAfterApproval,
  already_decided: APPROVAL_STATE_COPY.badge.alreadyDecided,
  conversation_closed: APPROVAL_STATE_COPY.badge.notRecorded,
  details_removed: APPROVAL_STATE_COPY.badge.detailsRemoved,
};

function Icon({ name, className = "h-4 w-4" }: { name: StateStyle["icon"] | "timer" | "repeat"; className?: string }) {
  const common = { className: `${className} shrink-0`, viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", strokeWidth: 2, strokeLinecap: "round" as const, strokeLinejoin: "round" as const, "aria-hidden": true };
  switch (name) {
    case "lock":
      return (
        <svg {...common}>
          <rect x="5" y="11" width="14" height="10" rx="2" />
          <path d="M8 11V7a4 4 0 0 1 8 0v4" />
        </svg>
      );
    case "check":
      return (
        <svg {...common}>
          <polyline points="20 6 9 17 4 12" />
        </svg>
      );
    case "warn":
      return (
        <svg {...common}>
          <path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z" />
          <line x1="12" y1="9" x2="12" y2="13" />
          <line x1="12" y1="17" x2="12.01" y2="17" />
        </svg>
      );
    case "x":
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="10" />
          <line x1="15" y1="9" x2="9" y2="15" />
          <line x1="9" y1="9" x2="15" y2="15" />
        </svg>
      );
    case "timer":
      return (
        <svg {...common}>
          <circle cx="12" cy="13" r="8" />
          <polyline points="12 9 12 13 14 15" />
          <line x1="10" y1="2" x2="14" y2="2" />
        </svg>
      );
    case "repeat":
      return (
        <svg {...common}>
          <polyline points="17 1 21 5 17 9" />
          <path d="M3 11V9a4 4 0 0 1 4-4h14" />
          <polyline points="7 23 3 19 7 15" />
          <path d="M21 13v2a4 4 0 0 1-4 4H3" />
        </svg>
      );
    case "info":
    case "none":
    default:
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="10" />
          <line x1="12" y1="16" x2="12" y2="12" />
          <line x1="12" y1="8" x2="12.01" y2="8" />
        </svg>
      );
  }
}

function BoundValue({ label, value, kind }: { label: string; value: string; kind: "text" | "code" | "block" }) {
  const shown = revealInvisible(value);
  if (kind === "block") {
    const lines = shown.split("\n").length;
    const scrolls = lines > BLOCK_VISIBLE_LINES;
    return (
      <div className="min-w-0">
        <div
          // A long block scrolls inside the card (never ellipsised); keyboard users can focus it to scroll.
          role={scrolls ? "region" : undefined}
          aria-label={scrolls ? `${label}, ${lines} lines, scrollable` : undefined}
          tabIndex={scrolls ? 0 : undefined}
          className={`rounded-lg bg-soleur-bg-surface-2/70 px-3 py-2.5 text-sm leading-relaxed text-soleur-text-primary whitespace-pre-wrap [overflow-wrap:anywhere] ${
            scrolls ? "max-h-72 overflow-y-auto" : ""
          }`}
        >
          {shown}
        </div>
        {scrolls && (
          <p className="mt-1 text-xs text-soleur-text-muted">{lines - BLOCK_VISIBLE_LINES} more lines</p>
        )}
      </div>
    );
  }
  return (
    <p
      className={`min-w-0 text-sm whitespace-pre-wrap [overflow-wrap:anywhere] ${
        kind === "code" ? "font-mono text-soleur-text-primary" : "font-medium text-soleur-text-primary"
      }`}
    >
      {shown}
    </p>
  );
}

function Spans({ spans }: { spans: ApprovalCardViewSpan[] }) {
  return (
    <>
      {spans.map((x, i) => (
        <span key={i}>
          {i > 0 ? " " : ""}
          {x.code ? (
            <code className="rounded bg-soleur-bg-surface-2/80 px-1 font-mono text-[0.95em] [overflow-wrap:anywhere]">{revealInvisible(x.text)}</code>
          ) : (
            revealInvisible(x.text)
          )}
        </span>
      ))}
    </>
  );
}

/** Every line in full; a list longer than VEND_FOLD_LINES folds behind an expand control, never cut without one. */
function VendLines({ lines, inline }: { lines: string[]; inline: boolean }) {
  const [open, setOpen] = useState(false);
  if (inline) {
    return <p className="min-w-0 font-mono text-sm text-soleur-text-primary [overflow-wrap:anywhere]">{lines.map(revealInvisible).join(" · ")}</p>;
  }
  const folds = lines.length > VEND_FOLD_LINES;
  const shown = folds && !open ? lines.slice(0, VEND_FOLD_LINES) : lines;
  return (
    <div className="min-w-0">
      {shown.map((l, i) => (
        <p key={i} className="font-mono text-sm text-soleur-text-primary whitespace-pre-wrap [overflow-wrap:anywhere]">
          {revealInvisible(l)}
        </p>
      ))}
      {folds && !open && (
        <Button variant="ghost" type="button" onClick={() => setOpen(true)} data-testid="vend-show-more" className="mt-1 px-0 py-0.5 text-sm text-soleur-accent-gold-text">
          {VEND_CARD_COPY.showMore(lines.length - VEND_FOLD_LINES)}
        </Button>
      )}
    </div>
  );
}

function VendChip({ text, red }: { text: string; red: boolean }) {
  return (
    <span
      className={`inline-flex rounded border px-1.5 py-0.5 text-[11px] font-semibold tracking-[0.12em] ${
        red ? "border-red-500/60 text-red-400" : "border-soleur-border-emphasized text-soleur-accent-gold-text"
      }`}
    >
      {text}
    </span>
  );
}

function VendWarnings({ vend }: { vend: ApprovalCardVendView }) {
  if (vend.warnings.length === 0) return null;
  return (
    <div className="mt-3 flex flex-col gap-2">
      {vend.warnings.map((w, i) => (
        <div key={i} role="note" data-testid="vend-warning" data-warning-kind={w.kind} className="rounded-lg border border-red-500/60 bg-red-950/30 px-3 py-2.5">
          <p className="flex items-start gap-2 text-sm font-medium text-red-400">
            <Icon name="warn" className="mt-0.5 h-4 w-4" />
            <span className="min-w-0 [overflow-wrap:anywhere]">
              <Spans spans={w.title} />
            </span>
          </p>
          <p className="mt-1 pl-6 text-sm text-soleur-text-primary [overflow-wrap:anywhere]">
            <Spans spans={w.body} />
          </p>
          {w.note && <p className="mt-1 pl-6 text-sm text-soleur-text-secondary">{w.note}</p>}
        </div>
      ))}
    </div>
  );
}

function VendRow({ row }: { row: ApprovalCardVendView["rows"][number] }) {
  return (
    <div className="contents">
      <dt className="pt-0.5 text-[11px] font-medium uppercase tracking-[0.14em] text-soleur-text-muted">{row.label}</dt>
      <dd className="m-0 min-w-0">
        <div className="flex min-w-0 items-start gap-2">
          {row.methodChip && <VendChip text={row.methodChip} red={false} />}
          <VendLines lines={row.lines} inline={row.inline} />
        </div>
        {row.helper && <p className="mt-1 text-xs text-soleur-text-muted">{row.helper}</p>}
        {row.notes.map((n, i) => (
          <p key={i} className="mt-1 text-xs text-soleur-text-muted">
            {n}
          </p>
        ))}
      </dd>
    </div>
  );
}

/** Branch names use the code font, as in the push card, where l, I and 1 differ. */
const VEND_BODY_CODE_LABELS: ReadonlySet<string> = new Set([VEND_CARD_COPY.label.prHead, VEND_CARD_COPY.label.prBase]);

/** One member of a REST write's body. The agent's text is a React text node with hidden characters made visible: never markup, never a link. */
function VendBodyEntry({ entry }: { entry: ApprovalCardVendBodyEntry }) {
  const wrap = "whitespace-pre-wrap [overflow-wrap:anywhere]";
  const helperId = useId();
  // Up to 64 KiB of text: marked once, not again on every tick of the card's clock.
  const shown = useMemo(() => revealInvisible(entry.text), [entry.text]);
  return (
    <div className="contents">
      <dt className="pt-0.5 text-[11px] font-medium uppercase tracking-[0.14em] text-soleur-text-muted">{entry.label}</dt>
      <dd className="m-0 min-w-0">
        {entry.kind === "note" ? (
          <p data-testid="vend-body-note" className="text-sm text-soleur-text-muted">
            {entry.text}
          </p>
        ) : entry.kind === "line" ? (
          // Its own clipped block with its own direction: stacked marks or right-to-left text cannot paint over another row.
          <p dir="auto" className={`min-w-0 overflow-hidden text-sm text-soleur-text-primary ${VEND_BODY_CODE_LABELS.has(entry.label) ? "font-mono" : "font-medium"} ${wrap}`}>
            {shown}
          </p>
        ) : (
          // Always bounded and always a tab stop: how long the text is must not depend on a guess about its layout. The size
          // line under it says how much there is, so a text that starts with blank lines cannot look short.
          <div
            role="region"
            aria-label={entry.label}
            aria-describedby={helperId}
            tabIndex={0}
            className={`max-h-[min(18rem,50dvh)] overflow-y-auto rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/70 px-3 py-2.5 text-sm leading-relaxed text-soleur-text-primary ${wrap}`}
          >
            {shown}
          </div>
        )}
        {entry.kind !== "note" && entry.helper && (
          <p id={helperId} className="mt-1 text-xs text-soleur-text-muted">
            {entry.helper}
          </p>
        )}
      </dd>
    </div>
  );
}

/** What a REST write posts (#13872), last in the bound area: the text is the last thing the Owner reads before the buttons. */
function VendBody({ body }: { body: ApprovalCardVendBody }) {
  return (
    <div data-testid="vend-body" className="mt-4 border-t border-soleur-border-default pt-4">
      <h4 className="text-sm font-medium text-soleur-accent-gold-text">{VEND_CARD_COPY.bodyBlock.heading}</h4>
      <p className="mt-1 text-xs text-soleur-text-secondary">{VEND_CARD_COPY.bodyBlock.intro}</p>
      {body.endpoint === "pull-request" && <p className="mt-1 text-xs text-soleur-text-secondary">{VEND_CARD_COPY.bodyBlock.prScope}</p>}
      <dl className="mt-3 grid grid-cols-1 gap-x-4 gap-y-3 sm:grid-cols-[8rem_1fr]">
        {body.entries.map((e, i) => (
          <VendBodyEntry key={i} entry={e} />
        ))}
      </dl>
    </div>
  );
}

function VendBoundBlock({ vend, contentMissing }: { vend: ApprovalCardVendView; contentMissing: boolean }) {
  return (
    <div data-testid="approval-bound-block" className="mt-3 rounded-lg border border-soleur-border-default bg-soleur-bg-base/60 p-3 md:p-4">
      <VendBoundRows vend={vend} />
      {vend.body && <VendBody body={vend.body} />}
      {contentMissing && (
        <p data-testid="vend-body-missing" className="mt-4 flex items-start gap-2 border-t border-soleur-border-default pt-4 text-sm text-soleur-text-primary">
          <span className="text-amber-400">
            <Icon name="warn" className="mt-0.5 h-4 w-4" />
          </span>
          <span className="min-w-0">{VEND_CARD_COPY.bodyBlock.missing}</span>
        </p>
      )}
    </div>
  );
}

function VendBoundRows({ vend }: { vend: ApprovalCardVendView }) {
  // Frame 06 order: a push shows Repository and Host, then the branch changes, then the rest; a request has no changes.
  return (
    <dl className="grid grid-cols-1 gap-x-4 gap-y-3 sm:grid-cols-[8rem_1fr]">
      {vend.rows.slice(0, 2).map((r, i) => (
        <VendRow key={`a${i}`} row={r} />
      ))}
      {vend.changesLabel && (
        <div className="contents">
          <dt className="pt-0.5 text-[11px] font-medium uppercase tracking-[0.14em] text-soleur-text-muted">{vend.changesLabel}</dt>
          <dd className="m-0 flex min-w-0 flex-col gap-3">
            {vend.changes.map((c, i) => (
              <div key={i} data-testid="vend-change" className="min-w-0">
                <p className="flex flex-wrap items-center gap-2">
                  <VendChip text={c.chip} red={c.newNone} />
                  {c.forcePush && <VendChip text={VEND_CARD_COPY.chip.forcePush} red />}
                  <span className="font-mono text-sm text-soleur-text-primary [overflow-wrap:anywhere]">{revealInvisible(c.branch)}</span>
                </p>
                <p className="mt-1 font-mono text-xs text-soleur-text-muted [overflow-wrap:anywhere]">{revealInvisible(c.ref)}</p>
                <p className="font-mono text-xs text-soleur-text-secondary [overflow-wrap:anywhere]">
                  {VEND_CARD_COPY.old} {c.old}
                  {c.oldNone ? ` ${VEND_CARD_COPY.zeroSha}` : ""}
                </p>
                <p className="font-mono text-xs text-soleur-text-secondary [overflow-wrap:anywhere]">
                  {VEND_CARD_COPY.new} {c.new}
                  {c.newNone ? ` ${VEND_CARD_COPY.zeroSha}` : ""}
                </p>
              </div>
            ))}
            {vend.changesHelper && <p className="text-xs text-soleur-text-muted">{vend.changesHelper}</p>}
          </dd>
        </div>
      )}
      {vend.rows.slice(2).map((r, i) => (
        <VendRow key={`b${i}`} row={r} />
      ))}
    </dl>
  );
}

function BoundBlock({ view }: { view: ApprovalCardView }) {
  return (
    <dl
      data-testid="approval-bound-block"
      className="mt-3 grid grid-cols-1 gap-x-4 gap-y-2 rounded-lg border border-soleur-border-default bg-soleur-bg-base/60 p-3 sm:grid-cols-[8rem_1fr] md:p-4"
    >
      {view.fields.map((f, i) => (
        <div key={`${f.label}-${i}`} className="contents">
          <dt className="pt-0.5 text-[11px] font-medium uppercase tracking-[0.14em] text-soleur-text-muted">{f.label}</dt>
          <dd className="m-0 min-w-0">
            <BoundValue label={f.label} value={f.value} kind={f.kind} />
          </dd>
        </div>
      ))}
    </dl>
  );
}

export function ApprovalRequestCard(props: ApprovalRequestCardProps) {
  const {
    approvalId,
    view,
    status,
    expiresAt,
    requestCount,
    viewerRole,
    requester,
    agentWaiting,
    agentWaitUnknown = false,
    decideOutcome,
    approvalUnusable,
    approvalUnusableLine = APPROVAL_STATE_COPY.approvedUnusableLine,
    expiredAfterApproval,
    revoked,
    newerRequestExists,
    endedAt,
    decidedByViewer = true,
    decidedLabel,
    alreadyDecidedBy,
    onDecide,
    actionSha256,
    mergeResult,
    canApprove = true,
    layout = "chat",
    now = Date.now,
  } = props;

  const titleId = useId();
  // A null view is "withheld" for a member and "scrubbed" otherwise (see the prop). A withheld card never claims the scrub.
  const withheld = view === null && viewerRole === "member";
  const state = deriveApprovalCardState({
    status,
    viewerRole,
    agentWaiting,
    decideOutcome,
    detailsRemoved: view === null && viewerRole !== "member",
    expiredAfterApproval,
    revoked,
  });
  const style = STATE_STYLE[state];
  const noun = view ? view.noun : "request";
  const vend = view?.vend;
  const merge = view?.merge;
  // The approve of a vend or a merge must name the action that was on screen.
  const needsShownHash = vend !== undefined || merge !== undefined;
  // An approve the database refused because this card did not show the current request (AP409, "stale").
  const stale = needsShownHash && decideOutcome === "stale" && state === "pending_owner";
  // AC-B16: a vend approve refused because the credential broker is off (or its flag could not be read): Deny only.
  const brokerOff = vend !== undefined && decideOutcome === "broker_off" && state === "pending_owner";
  // AC-B16: the landing page knew at render that approving is unavailable (frames 03D, 03E).
  const approveUnavailable = vend !== undefined && !canApprove;
  // #13872 (CTO T12, CPO P8): a pending REST card that did not get the content it asks about. Nobody can approve what the card
  // does not show, so Approve and its promises go, Deny stays, and the bound block says why.
  const pendingState = state === "pending_owner" || state === "pending_member";
  const contentMissing = vend !== undefined && vend.kind === "rest" && vend.body === undefined && pendingState;
  const approveHidden = brokerOff || approveUnavailable || contentMissing;
  const decidable = isDecidable(state, viewerRole) && view !== null;
  const revocable = isRevocable(state, status, viewerRole) && view !== null;

  // The frame was valid and the card is safe, so no other layer can see this state. This call passes no id and no text.
  useEffect(() => {
    if (!contentMissing) return;
    warnSilentFallback(null, {
      feature: "approval-queue",
      op: "approval-card-content-missing",
      message: "Approval card: a pending GitHub request arrived without its content, so it cannot be approved",
    });
  }, [contentMissing, approvalId]);

  // The countdown re-renders every 30 s. SSR and the first client render can disagree by a tick: the chip opts out of
  // the hydration warning (it is a clock, not content).
  const [, setTick] = useState(0);
  useEffect(() => {
    if (!pendingState) return;
    const t = setInterval(() => setTick((n) => n + 1), 30_000);
    return () => clearInterval(t);
  }, [pendingState]);
  const expiry = formatExpiry(expiresAt, now());
  const mergeWaitOver = useMergeWaitOver(merge !== undefined && status === "consumed" && mergeResult === undefined);

  // --- decide (usePendingAction: double-submit guard, 30 s watchdog, focus restore). Fails closed: onDecide returns false or
  // throws => static error, buttons unlock, card unchanged. The buttons are locked only while a request is in flight.
  const [choice, setChoice] = useState<ApprovalDecisionWire | null>(null);
  // What the card showed when the decision was sent. Once the server says something else, the error line is out of date.
  const [sentFrom, setSentFrom] = useState<{ status: ApprovalWireStatus; decideOutcome?: ApprovalDecideOutcomeWire } | null>(null);

  // The last decision was refused because the Owner must sign in again.
  const [signInAgain, setSignInAgain] = useState(false);

  const { run, pending: locked, error } = usePendingAction(async (decision: ApprovalDecisionWire): Promise<void> => {
    // The hash goes with a vend or merge Approve only, exactly as received; every other decide is the one-argument call.
    const shown = decision === "approve" && needsShownHash ? actionSha256 : undefined;
    const sent = await (shown !== undefined ? onDecide(decision, shown) : onDecide(decision));
    setSignInAgain(sent === "signed_out");
    if (sent !== true) throw new Error("approval decide was not confirmed");
  });
  const showError = error !== null && sentFrom !== null && sentFrom.status === status && sentFrom.decideOutcome === decideOutcome;

  // AC-B16 (frame 03C): when the broker refusal lands, the Approve the Owner pressed is gone; focus moves to Deny once it is
  // enabled again, so a keyboard or screen-reader user is not left on the page body. The role=alert node announces itself.
  const denyRef = useRef<HTMLButtonElement>(null);
  const brokerFocusDone = useRef(false);
  useEffect(() => {
    if (!brokerOff) {
      brokerFocusDone.current = false;
      return;
    }
    if (locked || brokerFocusDone.current) return;
    brokerFocusDone.current = true;
    denyRef.current?.focus();
  }, [brokerOff, locked]);
  const decide = (decision: ApprovalDecisionWire) => {
    setChoice(decision);
    setSentFrom({ status, decideOutcome });
    setSignInAgain(false);
    run(decision);
  };

  // --- copy per state
  let title: string;
  let infoLine: string | null = null;
  let infoIcon: StateStyle["icon"] = "info";
  switch (state) {
    case "pending_owner":
      title = view?.title ?? "";
      infoLine = view?.consequence ?? null;
      break;
    case "pending_member":
      // Chosen independently of `view`: the requester keeps their full card, a withheld card says only that it is waiting.
      title =
        requester === REQUESTER_SELF
          ? APPROVAL_COPY.memberWaitingOwn
          : withheld
            ? APPROVAL_COPY.memberWaitingRedacted
            : APPROVAL_COPY.nonOwnerWaiting;
      infoLine = APPROVAL_STATE_COPY.memberLine;
      break;
    case "released":
      // With no word about the agent's wait the card never says the agent "is continuing", only what the server recorded.
      // A revoke that lost to the agent's repeat says so (the Owner's tap otherwise vanishes without a word).
      title = isRevokeTooLate(status, decideOutcome, choice)
        ? APPROVAL_COPY.revokeTooLate
        : agentWaitUnknown
          ? APPROVAL_COPY.releasedTitleNeutral
          : APPROVAL_COPY.releasedTitle;
      infoLine = `${APPROVAL_COPY.releasedBadge}. ${APPROVAL_STATE_COPY.releasedLine}`;
      infoIcon = "check";
      break;
    case "approved_late":
      title = agentWaitUnknown ? APPROVAL_COPY.approvedLateNeutral : APPROVAL_COPY.approvedLate;
      infoLine = agentWaitUnknown ? APPROVAL_STATE_COPY.approvedLateNeutralLine : APPROVAL_STATE_COPY.approvedLateLine(AGENT_WAIT_MINUTES);
      // The row stays approved but can never be applied: "ask again" would be false.
      if (approvalUnusable) {
        title = APPROVAL_COPY.approvedUnusable;
        infoLine = approvalUnusableLine;
      }
      infoIcon = "warn";
      break;
    case "denied":
      title = decidedByViewer ? APPROVAL_STATE_COPY.deniedTitle(noun) : APPROVAL_STATE_COPY.deniedTitleNeutral(noun);
      infoLine = APPROVAL_COPY.resolvedNothing;
      infoIcon = "x";
      break;
    case "revoked":
      title = APPROVAL_COPY.revokedTitle;
      infoLine = APPROVAL_STATE_COPY.revokedLine;
      infoIcon = "x";
      break;
    case "expired":
      title = APPROVAL_STATE_COPY.expiredTitle;
      infoLine = APPROVAL_STATE_COPY.expiredLine(noun);
      infoIcon = "x";
      break;
    case "expired_after_approval":
      title = APPROVAL_COPY.approvedThenExpired;
      // Only Owners have the inbox item (its row has no user, and the read policy admits Owners only).
      infoLine = viewerRole === "owner" ? APPROVAL_STATE_COPY.expiredAfterApprovalLine : APPROVAL_STATE_COPY.expiredLine(noun);
      infoIcon = "x";
      break;
    case "already_decided":
      if (alreadyDecidedBy) title = APPROVAL_COPY.alreadyDecided(alreadyDecidedBy.name, alreadyDecidedBy.role);
      else if (decideOutcome === "already_decided") title = APPROVAL_COPY.alreadyDecidedByAnotherOwner;
      else title = APPROVAL_STATE_COPY.alreadyDecidedAnonymous;
      infoLine = decideOutcome === "already_decided" ? APPROVAL_STATE_COPY.alreadyDecidedSameLine : APPROVAL_STATE_COPY.alreadyDecidedLine;
      break;
    case "conversation_closed":
      title = APPROVAL_COPY.conversationClosed;
      infoLine = APPROVAL_STATE_COPY.closedLine(noun);
      infoIcon = "x";
      break;
    case "details_removed":
      title = APPROVAL_COPY.detailsRemoved;
      {
        const ended = endedAt ? Date.parse(endedAt) : Number.NaN;
        const scheduled = !Number.isNaN(ended) && now() - ended >= APPROVAL_RETENTION_DAYS * 86_400_000;
        infoLine = scheduled
          ? APPROVAL_STATE_COPY.detailsRemovedLine(APPROVAL_RETENTION_DAYS)
          : APPROVAL_STATE_COPY.detailsRemovedNeutralLine;
      }
      infoIcon = "x";
      break;
  }

  // The credential vend card's own lines (copy deck): every decided state says what happened to the GitHub access.
  if (vend) {
    const what = vend.what;
    switch (state) {
      case "released":
        // `released` is also an approved row whose agent is still waiting (deriveApprovalCardState): only a consumed row
        // was used, so only it says so.
        if (status === "consumed") {
          title = isRevokeTooLate(status, decideOutcome, choice) ? VEND_CARD_COPY.revokeTooLate(what) : VEND_CARD_COPY.usedLine(what);
          infoLine = null;
        } else {
          title = VEND_CARD_COPY.approvedTitle(what);
          infoLine = VEND_CARD_COPY.approvedLine(what);
          infoIcon = "check";
        }
        break;
      case "approved_late":
        if (!approvalUnusable) {
          title = agentWaitUnknown ? VEND_CARD_COPY.approvedLateNeutral(what) : VEND_CARD_COPY.approvedTitle(what);
          infoLine = VEND_CARD_COPY.approvedLine(what);
          infoIcon = "check";
        }
        break;
      case "pending_owner":
        // AC-B16 (frame 03D): the approving-unavailable note replaces the info line; it is not an alert. With the broker
        // alert showing (frames 03C, 03C-L) there is no info line at all (CPO 2026-12-11): it promises what Approve would do.
        if (brokerOff) infoLine = null;
        else if (approveUnavailable) infoLine = VEND_CARD_COPY.brokerOff.pendingNote(what);
        else if (contentMissing) infoLine = null;
        break;
      case "denied":
        infoLine = VEND_CARD_COPY.deniedLine(what);
        break;
      case "revoked":
        infoLine = VEND_CARD_COPY.revokedLine(what);
        break;
      case "expired":
      case "expired_after_approval":
        infoLine = VEND_CARD_COPY.expiredLine(what);
        break;
      default:
        break;
    }
    // AC-B16 (frame 03E): an approval that is recorded but can't be used right now. The line carries the expiry time, the
    // badge and Revoke stay.
    if (approveUnavailable && status === "approved" && (state === "released" || state === "approved_late")) {
      title = VEND_CARD_COPY.brokerOff.approvedTitle(what);
      infoLine = VEND_CARD_COPY.brokerOff.approvedLine(what, formatExpiryDateTimeTz(expiresAt));
      infoIcon = "warn";
    }
  }

  // The merge card's own words (#14893), after the common ones: an absent field keeps them.
  const mergeText = merge
    ? mergeStateText({ merge, state, status, result: mergeResult, agentWaitUnknown, waitedLongEnough: mergeWaitOver, unusable: approvalUnusable === true, viewerRole })
    : undefined;
  if (mergeText) {
    // A revoke that came too late keeps its title; the line then says what became of the merge.
    if (mergeText.title && !isRevokeTooLate(status, decideOutcome, choice)) title = mergeText.title;
    if (mergeText.lines) infoLine = mergeText.lines.join("\n");
    if (mergeText.tone) infoIcon = MERGE_TONE[mergeText.tone].icon;
    if (infoLine) infoLine = revealInvisible(infoLine);
  }

  // AC-B16 (frame 03C): the out-of-date alert's slot and amber tokens; title and body read together. With the content missing it
  // goes below the bound block, so the reason for this card comes first (P8).
  const brokerOffAlert = brokerOff && vend && (
    <div role="alert" data-testid="vend-broker-off" className="mt-3 rounded-lg border border-amber-500/50 bg-amber-500/10 px-3 py-2.5">
      <p className="text-sm font-medium text-amber-300">{VEND_CARD_COPY.brokerOff.title}</p>
      <p className="mt-1 text-sm text-soleur-text-primary">{VEND_CARD_COPY.brokerOff.body(vend.what)}</p>
    </div>
  );

  // A withheld card can still be handed a non-pending status: reattach skips approved rows for such a viewer, but the gate
  // also emits `approval_status` to the proposing user (gate-flow `emitStatus`) after a reattach redacted that user's card. Say nothing about the agent,
  // the action or an outcome.
  const withheldSettled = withheld && state !== "pending_member";
  if (withheldSettled) {
    title = APPROVAL_COPY.withheldSettledTitle;
    infoLine = null;
    infoIcon = "info";
  }

  const danger = view?.danger === true && state === "pending_owner";
  const vendTitle = vend !== undefined && state === "pending_owner";
  const tone = mergeText?.tone ? MERGE_TONE[mergeText.tone] : undefined;
  const boxClass = danger ? `${BOX_BASE} border-red-500/70 bg-red-950/20` : (tone ?? style).box;
  const badgeClass = danger ? "bg-red-500 text-soleur-text-on-accent" : (tone ?? style).badge;
  // A vend agent never waits in-session (it retries), so its card shows the deck's sub-line, not "stopped waiting".
  const showSubline = state === "pending_owner" && !agentWaiting && !vend;
  const landing = layout === "landing";

  return (
    <section
      role="group"
      aria-labelledby={titleId}
      aria-busy={locked}
      data-testid="approval-request-card"
      data-approval-id={approvalId}
      data-approval-state={state}
      className={boxClass}
    >
      {requestCount >= 2 && (
        <p data-testid="approval-request-count" className="mb-2 flex items-center gap-1.5 text-xs text-soleur-text-secondary">
          <Icon name="repeat" className="h-3.5 w-3.5" />
          {APPROVAL_COPY.requestCount(requestCount)}
        </p>
      )}

      <div className="flex flex-wrap items-center justify-between gap-2">
        <span
          data-testid="approval-badge"
          className={`inline-flex items-center gap-1.5 rounded-md px-2.5 py-1 text-[11px] font-semibold uppercase tracking-[0.16em] ${badgeClass}`}
        >
          {style.icon !== "none" && <Icon name={(tone ?? style).icon} className="h-3.5 w-3.5" />}
          {withheldSettled
            ? APPROVAL_STATE_COPY.badge.withheldSettled
            : mergeText?.badge
              ? mergeText.badge
            : state === "approved_late" && approvalUnusable
              ? APPROVAL_STATE_COPY.badge.approvedUnusable
              : vend && state === "released" && status === "consumed"
                ? VEND_CARD_COPY.badge.used
                : vend && (state === "approved_late" || state === "released")
                  ? VEND_CARD_COPY.badge.approved
                  : state === "approved_late" && agentWaitUnknown
                    ? APPROVAL_STATE_COPY.badge.approvedNeutral
                    : BADGE_TEXT[state]}
        </span>
        {pendingState && expiry.text ? (
          <span
            data-testid="approval-expiry"
            suppressHydrationWarning
            className={`inline-flex items-center gap-1.5 text-xs font-medium ${expiry.urgent ? "text-amber-400" : "text-soleur-accent-gold-text"}`}
          >
            <Icon name="timer" className="h-3.5 w-3.5" />
            {expiry.text}
          </span>
        ) : decidedLabel ? (
          <span data-testid="approval-decided-label" className="text-xs text-soleur-text-secondary">
            {decidedLabel}
          </span>
        ) : null}
      </div>

      {newerRequestExists && state === "pending_owner" && (
        <p
          role="note"
          data-testid="approval-newer-banner"
          className="mt-3 flex items-start gap-2 rounded-lg border border-amber-500/50 bg-amber-500/10 px-3 py-2 text-sm text-amber-300"
        >
          <Icon name="warn" className="mt-0.5 h-4 w-4" />
          <span>
            {APPROVAL_COPY.newerRequestBanner}. {APPROVAL_COPY.newerRequestBannerDetail}
          </span>
        </p>
      )}

      {/* The requester line: plain text (never a link or markdown), invisible controls made visible, wrapped and never truncated,
          outside the live region, above the title. An Owner only; hidden when the details were removed. */}
      {viewerRole === "owner" && requester && state !== "details_removed" && (
        <p
          data-testid="approval-requester"
          className="mt-3 min-w-0 text-sm text-soleur-text-secondary [overflow-wrap:anywhere]"
        >
          {APPROVAL_COPY.requestedBy(revealInvisible(requester))}
        </p>
      )}

      {/* A merge's end comes minutes after the decision: this node is always there, so a screen reader says it. */}
      {merge && (
        <p role="status" data-testid="merge-result-status" className="sr-only">
          {status === "consumed" ? [title, ...(mergeText?.lines ?? [])].join(" ") : ""}
        </p>
      )}

      <div aria-live={merge && status === "consumed" ? "off" : "polite"}>
        <h3 id={titleId} className="mt-3 text-lg font-medium text-soleur-text-primary [overflow-wrap:anywhere]">
          {vendTitle && vend ? <Spans spans={vend.title} /> : title}
        </h3>
        {vendTitle && vend && !contentMissing && (
          <p data-testid="approval-subline" className="mt-1 text-sm text-soleur-text-secondary">
            {vend.subLine}
          </p>
        )}
        {merge && pendingState && (
          <p data-testid="merge-subline" className="mt-1 text-sm text-soleur-text-secondary">
            {MERGE_CARD_COPY.subline}
          </p>
        )}
        {showSubline && (
          <p data-testid="approval-subline" className="mt-1 text-sm text-soleur-text-secondary">
            {agentWaitUnknown ? APPROVAL_STATE_COPY.pendingSublineNeutral : APPROVAL_COPY.pendingSubline(AGENT_WAIT_MINUTES)}
          </p>
        )}
      </div>

      {stale && (
        <div role="alert" data-testid="vend-stale" className="mt-3 rounded-lg border border-amber-500/50 bg-amber-500/10 px-3 py-2.5">
          <p className="text-sm font-medium text-amber-300">{VEND_CARD_COPY.stale.title}</p>
          <p className="mt-1 text-sm text-soleur-text-primary">{vend ? VEND_CARD_COPY.stale.body(vend.what) : MERGE_CARD_COPY.staleBody}</p>
        </div>
      )}

      {!contentMissing && brokerOffAlert}

      {vend && state === "pending_owner" && <VendWarnings vend={vend} />}

      {view &&
        (vend ? (
          <VendBoundBlock vend={vend} contentMissing={contentMissing} />
        ) : merge ? (
          <MergeBoundBlock merge={merge} decided={!pendingState} />
        ) : (
          <BoundBlock view={view} />
        ))}
      {merge && pendingState && <MergePendingNotices merge={merge} />}

      {contentMissing && brokerOffAlert}

      {infoLine && (
        <p data-testid="approval-info" className="mt-3 flex items-start gap-2 text-sm text-soleur-text-primary">
          <span
            className={
              infoIcon === "check" ? "text-green-400" : infoIcon === "warn" ? "text-amber-400" : danger ? "text-red-400" : "text-soleur-accent-gold-text"
            }
          >
            <Icon name={infoIcon} className="mt-0.5 h-4 w-4" />
          </span>
          <span className="min-w-0 whitespace-pre-line [overflow-wrap:anywhere]">{infoLine}</span>
        </p>
      )}

      {merge && mergeText?.link && <MergePullLink merge={merge} />}

      {state === "pending_member" && (
        <p data-testid="approval-member-role" className="mt-3 flex items-center gap-2 rounded-lg bg-soleur-bg-surface-2/60 px-3 py-2 text-sm text-soleur-text-secondary">
          <Icon name="lock" className="h-4 w-4" />
          {APPROVAL_STATE_COPY.memberRoleLine}
        </p>
      )}

      {decidable && view && (
        <div
          className={`mt-4 flex gap-3 ${landing ? "flex-col" : "flex-wrap items-center"}`}
          data-testid="approval-actions"
        >
          <div className={`flex gap-3 ${landing ? "flex-col" : "flex-row"} ${landing ? "w-full" : ""}`}>
            {/* Landing stacks Approve above Deny at full width (wireframe 07b); the thread card puts Deny first (04A). */}
            <Button
              ref={denyRef}
              aria-label={merge && !(locked && choice === "deny") ? MERGE_CARD_COPY.aria.deny(merge.number) : undefined}
              variant="outlined"
              type="button"
              disabled={locked}
              loading={locked && choice === "deny"}
              loadingLabel={APPROVAL_STATE_COPY.denying}
              onClick={() => decide("deny")}
              className={`${landing ? "order-2 min-h-12 w-full" : "min-h-10 px-5 py-2"}`}
            >
              {view.denyLabel}
            </Button>
            {brokerOff || approveUnavailable ? null : stale ? (
              // Approve returns only after a reload shows the current request (copy deck, 409 row).
              <Button
                variant="gold"
                type="button"
                disabled={locked}
                onClick={() => window.location.reload()}
                data-testid="vend-reload"
                className={`${landing ? "order-1 min-h-12 w-full" : "min-h-10 px-5 py-2"}`}
              >
                {VEND_CARD_COPY.stale.reload}
              </Button>
            ) : contentMissing ? null : (
              <Button
                variant="gold"
                type="button"
                disabled={locked}
                loading={locked && choice === "approve"}
                loadingLabel={APPROVAL_STATE_COPY.approving}
                aria-label={merge && !(locked && choice === "approve") ? MERGE_CARD_COPY.aria.approve(merge.number) : undefined}
                onClick={() => decide("approve")}
                className={`${landing ? "order-1 min-h-12 w-full" : "min-h-10 px-5 py-2"}`}
              >
                {view.approveLabel}
              </Button>
            )}
          </div>
          {/* AC-B16: no footer hint with Approve hidden (no "One-time ..." and never "Approve returns after a reload"). */}
          {(locked || !approveHidden) && (
            <p className={`text-xs text-soleur-text-muted ${landing ? "text-center" : "ml-auto"}`}>
              {locked ? APPROVAL_STATE_COPY.recordingDecision : stale ? VEND_CARD_COPY.stale.footer : view.singleUse}
            </p>
          )}
        </div>
      )}

      {revocable && view && (
        <div className="mt-4" data-testid="approval-revoke">
          {!approvalUnusable && (
            <p className="mb-2 text-xs text-soleur-text-muted">{vend ? VEND_CARD_COPY.revokeHint(vend.what) : APPROVAL_STATE_COPY.revokeHint}</p>
          )}
          <Button
            variant="outlined"
            type="button"
            disabled={locked}
            loading={locked && choice === "deny"}
            loadingLabel={APPROVAL_STATE_COPY.revoking}
            onClick={() => decide("deny")}
            className={landing ? "min-h-12 w-full" : "min-h-10 px-5 py-2"}
          >
            {APPROVAL_COPY.revoke}
          </Button>
        </div>
      )}

      {showError && (
        <p role="alert" data-testid="approval-decide-error" className="mt-3 text-sm text-red-400">
          {signInAgain ? (
            <>
              {APPROVAL_STATE_COPY.signInAgain.before}
              {/* The chat keeps its page, and with it a message that was not sent yet. */}
              <a
                href={approvalSignInPath(approvalId)}
                data-nav-exempt="sign-in boundary: hard navigation, a new tab in the chat"
                className="font-medium underline underline-offset-2"
                {...(landing ? {} : { target: "_blank", rel: "noopener noreferrer" })}
              >
                {APPROVAL_STATE_COPY.signInAgain.link}
                {!landing && <span className="sr-only">{APPROVAL_STATE_COPY.signInAgain.newTab}</span>}
              </a>
              {APPROVAL_STATE_COPY.signInAgain.after}
            </>
          ) : (
            APPROVAL_STATE_COPY.decideFailed
          )}
        </p>
      )}
    </section>
  );
}
