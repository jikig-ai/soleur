"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { DelegationAcceptanceModal } from "@/components/settings/delegation-acceptance-modal";
import { Button } from "@/components/ui/button";

export interface DelegationBannerProps {
  grantorDisplayName: string;
  /**
   * `null` = the spend read failed (#7829). Renders as an explicit "spend
   * unavailable" rather than `$0.00 of $X today`, which would tell the grantee
   * their funded budget is untouched when it may be nearly exhausted.
   */
  todaySpentCents: number | null;
  dailyCapCents: number;
  hourlyCapCents: number | null;
  delegationId: string;
  sideLetterVersion: string;
  alreadyAccepted: boolean;
  withdrawn: boolean;
}

export function DelegationBanner({
  grantorDisplayName,
  todaySpentCents,
  dailyCapCents,
  hourlyCapCents,
  delegationId,
  sideLetterVersion,
  alreadyAccepted,
  withdrawn,
}: DelegationBannerProps) {
  const router = useRouter();
  const [open, setOpen] = useState(false);

  // 3-state enum per `AcceptanceStatus` (byok-delegation-ui-resolver.ts):
  //   never-accepted (!alreadyAccepted && !withdrawn) → accept flow
  //   active         (alreadyAccepted && !withdrawn)  → manage / withdraw
  //   withdrawn      (withdrawn=true)                 → re-accept (same as
  //                                                    never-accepted; the
  //                                                    SQL gate at mig 075
  //                                                    closes out on
  //                                                    withdrawn=true).
  const showAcceptFlow = !alreadyAccepted || withdrawn;

  // 3 distinct refresh call sites — success-only — required so a future
  // refactor cannot hoist into a shared finally and clobber the modal's
  // pessimistic-revert (learning 2026-05-19).
  const handleAccepted = () => {
    setOpen(false);
    router.refresh();
  };
  const handleDeclined = () => {
    setOpen(false);
    router.refresh();
  };
  const handleWithdrawn = () => {
    setOpen(false);
    router.refresh();
  };

  if (showAcceptFlow) {
    return (
      <div className="flex items-center gap-2 border-b border-soleur-accent-gold-fg/20 bg-soleur-accent-gold-fill/10 px-4 py-2 text-sm text-soleur-accent-gold-fg">
        <span className="font-medium">Pending acceptance</span>
        <span className="text-soleur-text-muted">—</span>
        <span>
          {grantorDisplayName} has offered to fund your runs. Accept the
          Delegation Consent Side Letter to activate.
        </span>
        <Button
          variant="gold"
          type="button"
          onClick={() => setOpen(true)}
          className="ml-auto rounded-md bg-soleur-accent-gold-fg px-3 py-1 text-xs font-medium text-soleur-bg-surface-1 hover:opacity-90"
        >
          Review &amp; accept
        </Button>
        {open && (
          <DelegationAcceptanceModal
            delegationId={delegationId}
            grantorDisplayName={grantorDisplayName}
            dailyCapCents={dailyCapCents}
            hourlyCapCents={hourlyCapCents}
            sideLetterVersion={sideLetterVersion}
            alreadyAccepted={false}
            onAccepted={handleAccepted}
            onDeclined={handleDeclined}
          />
        )}
      </div>
    );
  }

  return (
    <div
      className="flex items-center gap-2 border-b border-soleur-accent-gold-fg/20 bg-soleur-accent-gold-fill/10 px-4 py-2 text-sm text-soleur-accent-gold-fg"
      role="status"
      aria-live="polite"
    >
      <span className="font-medium">
        Running on {grantorDisplayName}&apos;s key
      </span>
      <span className="text-soleur-text-muted">—</span>
      {todaySpentCents === null ? (
        <span className="text-soleur-text-muted">
          Today&apos;s spend is unavailable — unknown, not $0.00. Your $
          {(dailyCapCents / 100).toFixed(0)} daily delegation threshold is
          tracked post-hoc for accounting and attribution only (all usage,
          including in-flight turns and late adjustments, bills directly to{" "}
          {grantorDisplayName}&apos;s Anthropic account).
        </span>
      ) : (
        <span title="Recorded completed turns only — excludes in-flight turns and late provider adjustments. Delegation thresholds are post-hoc accounting controls only (not provider billing caps).">
          ${(todaySpentCents / 100).toFixed(2)} of $
          {(dailyCapCents / 100).toFixed(0)} recorded today
        </span>
      )}
      <Button
        variant="ghost"
        type="button"
        onClick={() => setOpen(true)}
        className="ml-auto text-xs underline hover:text-soleur-accent-gold-fg/80"
      >
        Manage
      </Button>
      {open && (
        <DelegationAcceptanceModal
          delegationId={delegationId}
          grantorDisplayName={grantorDisplayName}
          dailyCapCents={dailyCapCents}
          hourlyCapCents={hourlyCapCents}
          sideLetterVersion={sideLetterVersion}
          alreadyAccepted={true}
          onAccepted={handleAccepted}
          onDeclined={handleDeclined}
          onWithdrawn={handleWithdrawn}
        />
      )}
    </div>
  );
}
