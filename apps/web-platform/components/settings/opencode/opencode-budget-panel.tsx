"use client";

import { useId } from "react";
import { Button } from "@/components/ui/button";
import type {
  OpencodeCustomerCapSummary,
  OpencodeUiCopyProjection,
} from "@/lib/opencode-ui-types";

interface OpencodeBudgetPanelProps {
  cap: OpencodeCustomerCapSummary;
  policyProjection: OpencodeUiCopyProjection;
  providerCreditExhausted?: boolean;
  providerRateLimited?: boolean;
  onStartNewRequest?: () => void;
}

function formatMicroUsd(microUsd: number): string {
  const usd = microUsd / 1_000_000;
  return usd < 0 ? `-$${Math.abs(usd).toFixed(2)}` : `$${usd.toFixed(2)}`;
}

export function OpencodeBudgetPanel({
  cap,
  policyProjection,
  providerCreditExhausted = false,
  providerRateLimited = false,
  onStartNewRequest,
}: OpencodeBudgetPanelProps) {
  const blockReasonId = useId();
  const hasUnknownHold =
    cap.statusUnavailable ||
    cap.periodUnknownExposureCount > 0 ||
    cap.crossPeriodUnknownExposureCount > 0;
  const monthlyCapUsd = cap.statusUnavailable
    ? policyProjection.capAccountingLabels.unavailableLabel
    : cap.monthlyCapMicroUsd !== null
      ? formatMicroUsd(cap.monthlyCapMicroUsd)
      : "Not configured";
  const capExceeded =
    cap.monthlyCapMicroUsd === null ||
    cap.monthlyCapMicroUsd === 0 ||
    cap.overageAboveMonthlyCapMicroUsd > 0 ||
    cap.effectiveExposureMicroUsd >= cap.monthlyCapMicroUsd;
  const blocked =
    hasUnknownHold || capExceeded || providerCreditExhausted || providerRateLimited;

  return (
    <section
      aria-label="Monthly OpenRouter BYOK spend cap"
      className="space-y-4 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1 p-5"
    >
      <div className="space-y-1">
        <h3 className="text-base font-semibold text-soleur-text-primary">
          Monthly USD cap ({cap.billingPeriodYyyymm} UTC)
        </h3>
        <p className="text-sm text-soleur-text-secondary">
          {policyProjection.capStopPhrase}
        </p>
      </div>

      <dl className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3">
          <dt className="text-xs text-soleur-text-secondary">Configured monthly cap</dt>
          <dd className="mt-1 text-base font-semibold text-soleur-text-primary">
            {monthlyCapUsd}
          </dd>
        </div>

        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3">
          <dt className="text-xs text-soleur-text-secondary">
            {policyProjection.capAccountingLabels.actual}
          </dt>
          <dd className="mt-1 text-base font-semibold text-soleur-text-primary">
            {hasUnknownHold ? (
              <span className="text-amber-800 dark:text-amber-400">
                {policyProjection.capAccountingLabels.unavailableLabel}
              </span>
            ) : (
              formatMicroUsd(cap.settledActualMicroUsd)
            )}
          </dd>
        </div>

        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3">
          <dt className="text-xs text-soleur-text-secondary">
            {policyProjection.capAccountingLabels.aboveReservation}
          </dt>
          <dd className="mt-1 text-base font-semibold text-soleur-text-primary">
            {hasUnknownHold
              ? policyProjection.capAccountingLabels.unavailableLabel
              : formatMicroUsd(cap.aboveReservationMicroUsd)}
          </dd>
        </div>

        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3">
          <dt className="text-xs text-soleur-text-secondary">
            {policyProjection.capAccountingLabels.headroomDelta}
          </dt>
          <dd className="mt-1 text-base font-semibold text-soleur-text-primary">
            {hasUnknownHold
              ? policyProjection.capAccountingLabels.unavailableLabel
              : formatMicroUsd(cap.headroomDeltaMicroUsd)}
          </dd>
        </div>
      </dl>

      <p className="text-xs leading-5 text-soleur-text-secondary">
        {policyProjection.capAccountingLabels.overageRule}
      </p>

      {(cap.crossPeriodUnsettledCount > 0 || cap.crossPeriodUnknownExposureCount > 0) && (
        <div
          role="note"
          className="rounded-lg border border-amber-800/40 bg-soleur-bg-surface-2 p-3 text-sm text-amber-800 dark:text-amber-400"
        >
          Cross-month holds open: {cap.crossPeriodUnsettledCount} unsettled reservation(s),{" "}
          {cap.crossPeriodUnknownExposureCount} unknown-spend hold(s).
        </div>
      )}

      {blocked && (
        <div
          id={blockReasonId}
          role="alert"
          className="space-y-1 rounded-lg border border-red-700/40 bg-soleur-bg-surface-2 p-3 text-sm text-red-700 dark:text-red-400"
        >
          {hasUnknownHold && (
            <p>
              Spend reconciliation hold active: new requests are paused until unknown
              spend clears.
            </p>
          )}
          {!hasUnknownHold && capExceeded && (
            <p>
              Soleur monthly cap reached (HTTP 403): new requests are paused until the
              next UTC month or until a workspace owner raises the cap.
            </p>
          )}
          {providerCreditExhausted && (
            <p>
              OpenRouter reported insufficient account credit (HTTP 402). Add credit in
              your OpenRouter billing dashboard.
            </p>
          )}
          {providerRateLimited && (
            <p>
              OpenRouter rate limit reached (HTTP 429). Wait before starting another
              request.
            </p>
          )}
        </div>
      )}

      {onStartNewRequest && (
        <Button
          variant="outlined"
          type="button"
          disabled={blocked}
          aria-describedby={blocked ? blockReasonId : undefined}
          onClick={onStartNewRequest}
          className="min-h-11 px-3 py-2 text-sm"
        >
          Start OpenRouter request
        </Button>
      )}
    </section>
  );
}
