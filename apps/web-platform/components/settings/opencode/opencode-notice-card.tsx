"use client";

import { useId } from "react";
import { Button } from "@/components/ui/button";
import type { OpencodeUiCopyProjection } from "@/lib/opencode-ui-types";

export type OpencodeNoticeVariant =
  | "route_mismatch"
  | "safety_pause"
  | "managed_coming_later";

interface OpencodeNoticeCardProps {
  variant: OpencodeNoticeVariant;
  policyProjection: OpencodeUiCopyProjection;
  hasActiveRun?: boolean;
  checkedAtIso?: string | null;
  checkingStatus?: boolean;
  onReviewBinding?: () => void;
  onCheckStatus?: () => void;
  onCancelRun?: () => void;
  onErase?: () => void;
  onReturnToServices?: () => void;
}

export function OpencodeNoticeCard({
  variant,
  policyProjection,
  hasActiveRun = false,
  checkedAtIso = null,
  checkingStatus = false,
  onReviewBinding,
  onCheckStatus,
  onCancelRun,
  onErase,
  onReturnToServices,
}: OpencodeNoticeCardProps) {
  const headingId = useId();
  const supportHref = `mailto:${policyProjection.supportNotice.email}`;

  if (variant === "managed_coming_later") {
    return (
      <section
        aria-labelledby={headingId}
        className="space-y-2 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1 p-5"
      >
        <h3
          id={headingId}
          className="text-base font-semibold text-soleur-text-primary"
        >
          {policyProjection.offeringNames.managed} — coming later
        </h3>
        <p className="text-sm leading-6 text-soleur-text-secondary">
          {policyProjection.managedComingLaterNotice}
        </p>
      </section>
    );
  }

  if (variant === "route_mismatch") {
    return (
      <section
        aria-labelledby={headingId}
        className="space-y-4 rounded-xl border border-amber-800/40 bg-soleur-bg-surface-1 p-5"
      >
        <div className="space-y-1">
          <h3
            id={headingId}
            className="text-base font-semibold text-amber-800 dark:text-amber-400"
          >
            Route or residency policy blocked dispatch
          </h3>
          <p className="text-sm text-soleur-text-secondary">
            {policyProjection.routeBindingSummary}
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <Button
            variant="outlined"
            type="button"
            onClick={onReviewBinding}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Review binding
          </Button>
          <Button
            variant="outlined"
            type="button"
            disabled={!hasActiveRun || !onCancelRun}
            onClick={onCancelRun}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Cancel
          </Button>
          <Button
            variant="danger"
            type="button"
            onClick={onErase}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Erase
          </Button>
          <Button
            variant="ghost"
            type="button"
            onClick={onReturnToServices}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Return to Connected Services
          </Button>
          <a
            href={supportHref}
            className="inline-flex min-h-11 items-center rounded-lg border border-soleur-border-default px-3 py-2 text-sm text-soleur-accent-gold-text transition-colors hover:text-soleur-text-primary"
          >
            Contact Support
          </a>
        </div>
      </section>
    );
  }

  // variant === "safety_pause"
  return (
    <section
      aria-labelledby={headingId}
      className="space-y-4 rounded-xl border border-red-700/40 bg-soleur-bg-surface-1 p-5"
    >
      <div className="space-y-1">
        <h3
          id={headingId}
          className="text-base font-semibold text-red-700 dark:text-red-400"
        >
          Safety check unavailable — new requests paused
        </h3>
        <p className="text-sm text-soleur-text-secondary">
          A required safety or policy check could not be confirmed, so dispatch is paused.
          Check saved status for the latest read-back rather than assuming alerts were
          delivered.
        </p>
        {checkedAtIso && (
          <p className="text-xs text-soleur-text-secondary">
            Last checked: {checkedAtIso}
          </p>
        )}
      </div>
      <div className="flex flex-wrap items-center gap-2">
        <Button
          variant="outlined"
          type="button"
          loading={checkingStatus}
          loadingLabel="Checking saved status"
          onClick={onCheckStatus}
          className="min-h-11 px-3 py-2 text-sm"
        >
          Check saved status
        </Button>
        {policyProjection.supportNotice.incidentStatusUrl ? (
          <a
            href={policyProjection.supportNotice.incidentStatusUrl}
            target="_blank"
            rel="noopener noreferrer"
            className="inline-flex min-h-11 items-center rounded-lg border border-soleur-border-default px-3 py-2 text-sm text-soleur-accent-gold-text transition-colors hover:text-soleur-text-primary"
          >
            View incident status
            <span className="sr-only"> (opens in new tab)</span>
          </a>
        ) : (
          <a
            href={supportHref}
            className="inline-flex min-h-11 items-center rounded-lg border border-soleur-border-default px-3 py-2 text-sm text-soleur-accent-gold-text transition-colors hover:text-soleur-text-primary"
          >
            View incident status
          </a>
        )}
        <Button
          variant="outlined"
          type="button"
          disabled={!hasActiveRun || !onCancelRun}
          onClick={onCancelRun}
          className="min-h-11 px-3 py-2 text-sm"
        >
          Cancel run
        </Button>
        <Button
          variant="danger"
          type="button"
          onClick={onErase}
          className="min-h-11 px-3 py-2 text-sm"
        >
          Erase data
        </Button>
        <Button
          variant="ghost"
          type="button"
          onClick={onReturnToServices}
          className="min-h-11 px-3 py-2 text-sm"
        >
          Return to Connected Services
        </Button>
        <a
          href={supportHref}
          className="inline-flex min-h-11 items-center rounded-lg border border-soleur-border-default px-3 py-2 text-sm text-soleur-accent-gold-text transition-colors hover:text-soleur-text-primary"
        >
          Contact Support
        </a>
      </div>
    </section>
  );
}
