"use client";

// The merge card's own parts (#14893, wireframes 42 to 44 and 56). `ApprovalRequestCard` owns the frame, the state and the decision;
// this file holds what a merge shows inside it and what it says after a decision. Texts: `MERGE_CARD_COPY`. Every value is the hashed
// action's, shown as a plain text node with hidden characters made visible. The links were built by the server and the wire schema
// lets them lead to GitHub only.

import { useEffect, useState, type ReactNode } from "react";
import { MERGE_CARD_COPY as COPY, formatExpiryDateTimeTz } from "@/lib/approval-copy";
import { MERGE_RESULT_WAIT_MS } from "@/lib/approval-merge";
import { revealInvisible, type ApprovalCardState } from "@/lib/approval-card-state";
import type { ApprovalCardMergeView, ApprovalMergeResultWire, ApprovalWireStatus } from "@/lib/types";

const LABEL = "pt-0.5 text-[11px] font-medium uppercase tracking-[0.14em] text-soleur-text-muted";
const HELPER = "mt-1 text-xs text-soleur-text-secondary [overflow-wrap:anywhere]";
/** Readable on the light and the dark card. */
const AMBER = "text-amber-800 dark:text-amber-300";
const GREEN = "text-green-800 dark:text-green-400";
const AMBER_BOX = "rounded-lg border border-amber-500/50 bg-amber-500/10 px-3 py-2.5 [overflow-wrap:anywhere]";

function GithubLink({ href, children }: { href: string; children: string }) {
  return (
    <a
      href={href}
      target="_blank"
      rel="noopener noreferrer"
      aria-label={`${children}${COPY.link.newTab}`}
      className="text-sm font-medium text-soleur-accent-gold-text underline-offset-2 hover:underline"
    >
      {children}
    </a>
  );
}

function Row({ label, helper, children }: { label: string; helper?: string | null; children: ReactNode }) {
  return (
    <div className="contents">
      <dt className={LABEL}>{label}</dt>
      <dd className="m-0 min-w-0">
        {children}
        {helper && <p className={HELPER}>{revealInvisible(helper)}</p>}
      </dd>
    </div>
  );
}

/** `decided`: only what was merged and how, with no findings from before the decision. */
export function MergeBoundBlock({ merge, decided }: { merge: ApprovalCardMergeView; decided: boolean }) {
  return (
    <div data-testid="approval-bound-block" className="mt-3 rounded-lg border border-soleur-border-default bg-soleur-bg-base/60 p-3 md:p-4">
      <h4 className="text-sm font-medium text-soleur-accent-gold-text">{COPY.boxHeading}</h4>
      <p className={HELPER}>{COPY.boxIntro}</p>
      <dl className="mt-3 grid grid-cols-1 gap-x-4 gap-y-3 sm:grid-cols-[8rem_1fr]">
        {merge.rows.map((r) => (
          <Row key={r.label} label={r.label} helper={r.helper}>
            <p className={`text-sm text-soleur-text-primary [overflow-wrap:anywhere] ${r.code ? "font-mono" : "font-medium"}`}>{revealInvisible(r.value)}</p>
          </Row>
        ))}
        {!decided && (
          <>
            <Row label="FILES CHANGED">
              <p className="text-sm font-medium text-soleur-text-primary">{merge.files}</p>
              <p className="mt-1">
                <GithubLink href={merge.filesUrl}>{COPY.link.files}</GithubLink>
              </p>
            </Row>
            <Row label="AREAS TOUCHED" helper={COPY.helper.areas}>
              <ul className="flex flex-col gap-1">
                {merge.areas.map((a) => (
                  <li
                    key={a.name}
                    data-testid="merge-area"
                    data-touched={a.touched}
                    className={`flex flex-wrap items-baseline justify-between gap-x-3 rounded border px-2.5 py-1.5 text-sm ${
                      a.touched ? "border-amber-500/50 bg-amber-500/10" : "border-soleur-border-default"
                    }`}
                  >
                    <span className="sr-only">{`${a.name}, ${a.hint}: ${a.value}`}</span>
                    <span aria-hidden="true">
                      <span className="font-medium text-soleur-text-primary">{a.name}</span> <span className="text-xs text-soleur-text-secondary">{a.hint}</span>
                    </span>
                    <span aria-hidden="true" className={a.touched ? `font-medium ${AMBER}` : "text-soleur-text-secondary"}>
                      {a.value}
                    </span>
                  </li>
                ))}
              </ul>
            </Row>
            <Row label="CHECKS" helper={COPY.helper.checks}>
              <p data-testid="merge-checks" data-amber={merge.checks.amber} className={`text-sm font-medium ${merge.checks.amber ? AMBER : GREEN}`}>
                {merge.checks.value}
              </p>
            </Row>
          </>
        )}
      </dl>
      {!decided && (
        <p className="mt-4">
          <GithubLink href={merge.pullUrl}>{COPY.link.pull(merge.number)}</GithubLink>
        </p>
      )}
    </div>
  );
}

/** The notices the approval records, then what a merge can set off, and what nobody checked. All above the buttons and never folded. */
export function MergePendingNotices({ merge }: { merge: ApprovalCardMergeView }) {
  return (
    <div className="mt-3 flex flex-col gap-3">
      {[...merge.notices, { heading: COPY.liveHeading, body: COPY.liveBody(revealInvisible(merge.main)) }].map((n) => (
        <div key={n.body} role="note" data-testid="merge-notice" className={AMBER_BOX}>
          {n.heading && <p className={`text-sm font-medium ${AMBER}`}>{n.heading}</p>}
          <p className={`text-sm text-soleur-text-primary ${n.heading ? "mt-1" : ""}`}>{n.body}</p>
        </div>
      ))}
      <p className="text-sm text-soleur-text-primary">{COPY.undo(merge.number)}</p>
      <p data-testid="merge-not-checked" className="text-sm text-soleur-text-primary">
        {COPY.notChecked}
      </p>
    </div>
  );
}

export type MergeTone = "green" | "amber" | "neutral";

/** What a merge card says instead of the common words. An absent field keeps the common one. */
interface MergeStateText {
  title?: string;
  lines?: string[];
  badge?: string;
  tone?: MergeTone;
  link?: boolean;
}

interface MergeStateInput {
  merge: ApprovalCardMergeView;
  state: ApprovalCardState;
  status: ApprovalWireStatus;
  result: ApprovalMergeResultWire | undefined;
  /** Nobody can tell whether the agent waits: the approval page, or the chat with its socket down. */
  agentWaitUnknown: boolean;
  /** No result came in the time a merge can take. */
  waitedLongEnough: boolean;
  unusable: boolean;
  /** Only an Owner has the request in the inbox. */
  viewerRole: "owner" | "member";
}

const NOT_MERGED_LINE = { not_merged_github: COPY.notMergedByGithub, not_merged_soleur: COPY.notMergedBySoleur, stopped: COPY.stoppedLine } as const;

export function mergeStateText(i: MergeStateInput): MergeStateText {
  const { merge, result } = i;
  const main = revealInvisible(merge.main);
  switch (i.state) {
    case "released":
      if (i.status !== "consumed") return { title: COPY.approved.title, lines: [COPY.approved.line], badge: COPY.badge.approved, tone: "neutral", link: true };
      if (result === undefined) {
        // The card follows the conversation. Where no result can arrive any more it says so, and never "waiting".
        if (i.agentWaitUnknown || i.waitedLongEnough) return { title: COPY.noResult.title, lines: [COPY.noResult.line], tone: "neutral", link: true };
        return { title: COPY.waiting.title, lines: [COPY.waiting.line], badge: COPY.badge.approved, tone: "neutral", link: true };
      }
      switch (result.result) {
        case "merged":
          return {
            title: COPY.merged.title(merge.number, main),
            lines: [COPY.merged.line(main, formatExpiryDateTimeTz(result.at)), COPY.merged.undo(merge.number)],
            badge: COPY.badge.merged,
            tone: "green",
            link: true,
          };
        case "already_merged":
          return { title: COPY.alreadyMerged.title(merge.number), lines: [COPY.alreadyMerged.line], badge: COPY.badge.alreadyMerged, tone: "neutral", link: true };
        case "not_merged_github":
        case "not_merged_soleur":
        case "stopped":
          return { title: COPY.notMergedTitle(merge.number), lines: [NOT_MERGED_LINE[result.result]], badge: COPY.badge.notMerged, tone: "amber", link: true };
        case "unknown":
          return { title: COPY.unknown.title, lines: [COPY.unknown.line], badge: COPY.badge.unknown, tone: "amber", link: true };
        default:
          return result.result satisfies never;
      }
    case "approved_late":
      if (i.unusable) return {};
      return { lines: [i.agentWaitUnknown ? COPY.approvedLateNeutralLine : COPY.approvedLateLine], tone: "neutral", link: true };
    case "denied":
      return { lines: [COPY.deniedLine] };
    case "revoked":
      return { lines: [COPY.revokedLine] };
    case "expired":
      return { lines: [COPY.expiredLine] };
    case "expired_after_approval":
      return { lines: [i.viewerRole === "owner" ? COPY.expiredAfterApprovalLine : COPY.expiredLine] };
    default:
      return {};
  }
}

/** True once a released merge has been without a result for longer than one can take. */
export function useMergeWaitOver(waiting: boolean): boolean {
  const [over, setOver] = useState(false);
  useEffect(() => {
    if (!waiting) return;
    setOver(false);
    const t = setTimeout(() => setOver(true), MERGE_RESULT_WAIT_MS);
    return () => clearTimeout(t);
  }, [waiting]);
  return over;
}

export function MergePullLink({ merge }: { merge: ApprovalCardMergeView }) {
  return (
    <p className="mt-3">
      <GithubLink href={merge.pullUrl}>{COPY.link.pull(merge.number)}</GithubLink>
    </p>
  );
}
