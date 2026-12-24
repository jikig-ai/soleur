"use client";

import { useState } from "react";
import { Button } from "@/components/ui/button";
import type {
  OpencodeOffboardingCustomerSummary,
  OpencodeUiCopyProjection,
  OpencodeViewerRole,
} from "@/lib/opencode-ui-types";

export type OffboardingAction =
  | "start"
  | "confirm_provider_revoked"
  | "report_provider_failed"
  | "recheck";

interface OpencodeOffboardingPanelProps {
  workspaceId: string;
  viewerRole: OpencodeViewerRole;
  offboarding: OpencodeOffboardingCustomerSummary | null;
  statusConfirmed?: boolean;
  policyProjection: OpencodeUiCopyProjection;
  onAction: (action: OffboardingAction) => Promise<void>;
}

function layerTone(state: string): string {
  if (state === "confirmed") return "text-emerald-800 dark:text-emerald-400";
  if (state === "failed") return "text-red-700 dark:text-red-400";
  return "text-amber-800 dark:text-amber-400";
}

export function OpencodeOffboardingPanel({
  workspaceId,
  viewerRole,
  offboarding,
  statusConfirmed = true,
  policyProjection,
  onAction,
}: OpencodeOffboardingPanelProps) {
  const [pendingAction, setPendingAction] = useState<OffboardingAction | null>(
    null,
  );
  const [actionError, setActionError] = useState<string | null>(null);

  const runAction = async (action: OffboardingAction) => {
    setPendingAction(action);
    setActionError(null);
    try {
      await onAction(action);
    } catch {
      setActionError(
        "Offboarding status could not be updated right now. Check saved status before retrying.",
      );
    } finally {
      setPendingAction(null);
    }
  };

  const canMutate = viewerRole === "owner";

  return (
    <section
      aria-label="Cohort support and four-layer offboarding"
      data-workspace-id={workspaceId}
      className="space-y-4 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1 p-5"
    >
      <div className="space-y-1">
        <h3 className="text-base font-semibold text-soleur-text-primary">
          Cohort window, operational support &amp; offboarding
        </h3>
        <p className="text-sm text-soleur-text-secondary">
          Evaluation cohorts run for a {policyProjection.supportNotice.cohortWindowDays}-day
          window. {policyProjection.supportNotice.nonSlaDisclaimer}
        </p>
      </div>

      {offboarding?.legalHoldActive && (
        <div
          role="alert"
          className="space-y-2 rounded-lg border border-amber-800/50 bg-soleur-bg-surface-2 p-4 text-sm"
        >
          <p className="font-semibold text-amber-800 dark:text-amber-400">
            Legal preservation hold active
          </p>
          <p className="text-soleur-text-secondary">
            {policyProjection.legalHoldContact.pauseExplanation}
          </p>
          <p className="text-xs text-soleur-text-secondary">
            Contact{" "}
            <a
              href={`mailto:${policyProjection.legalHoldContact.email}`}
              className="font-medium text-soleur-accent-gold-text underline hover:text-soleur-text-primary"
            >
              {policyProjection.legalHoldContact.email}
            </a>{" "}
            ({policyProjection.legalHoldContact.attribution}).
          </p>
        </div>
      )}

      <div className="grid gap-3 sm:grid-cols-2">
        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3 text-sm">
          <div className="font-medium text-soleur-text-primary">
            Layer 1 — Local Soleur keys &amp; grants
          </div>
          <div
            className={`mt-1 text-xs font-medium ${layerTone(statusConfirmed ? (offboarding?.layer1LocalState ?? "pending") : "unknown")}`}
          >
            Status: {statusConfirmed ? (offboarding?.layer1LocalState ?? "not started") : "unconfirmed"}
          </div>
        </div>

        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3 text-sm">
          <div className="font-medium text-soleur-text-primary">
            Layer 2 — OpenRouter provider revocation
          </div>
          <div
            className={`mt-1 text-xs font-medium ${layerTone(statusConfirmed ? (offboarding?.layer2ProviderState ?? "pending") : "unknown")}`}
          >
            Status:{" "}
            {statusConfirmed
              ? (offboarding?.layer2ProviderState ?? "pending customer action")
              : "unconfirmed"}
          </div>
          <p className="mt-1 text-xs text-soleur-text-secondary">
            Revoke your key in your OpenRouter dashboard (allow{" "}
            {policyProjection.providerRevocationWindowSeconds} seconds) and confirm below.
          </p>
        </div>

        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3 text-sm">
          <div className="font-medium text-soleur-text-primary">
            Layer 3 — Spend settlement &amp; open holds
          </div>
          <div
            className={`mt-1 text-xs font-medium ${layerTone(statusConfirmed ? (offboarding?.layer3SettlementState ?? "pending") : "unknown")}`}
          >
            Status: {statusConfirmed ? (offboarding?.layer3SettlementState ?? "pending check") : "unconfirmed"}
          </div>
        </div>

        <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-3 text-sm">
          <div className="font-medium text-soleur-text-primary">
            Layer 4 — Continuing backup &amp; audit retention
          </div>
          <div
            className={`mt-1 text-xs font-medium ${layerTone(statusConfirmed ? (offboarding?.layer4RetentionState ?? "pending") : "unknown")}`}
          >
            Status: {statusConfirmed ? (offboarding?.layer4RetentionState ?? "disclosed") : "unconfirmed"}
          </div>
          <p className="mt-1 text-xs text-soleur-text-secondary">
            {policyProjection.auditRetention.layer4Summary}
          </p>
        </div>
      </div>

      {actionError && (
        <p role="alert" className="text-sm text-red-700 dark:text-red-400">
          {actionError}
        </p>
      )}

      {canMutate ? (
        <div className="flex flex-wrap items-center gap-2">
          <Button
            variant="danger"
            type="button"
            loading={pendingAction === "start"}
            loadingLabel="Starting offboarding"
            disabled={pendingAction !== null}
            onClick={() => runAction("start")}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Start local offboarding
          </Button>
          <Button
            variant="outlined"
            type="button"
            loading={pendingAction === "confirm_provider_revoked"}
            loadingLabel="Recording revocation"
            disabled={pendingAction !== null}
            onClick={() => runAction("confirm_provider_revoked")}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Confirm OpenRouter key revoked
          </Button>
          <Button
            variant="outlined"
            type="button"
            loading={pendingAction === "report_provider_failed"}
            loadingLabel="Recording issue"
            disabled={pendingAction !== null}
            onClick={() => runAction("report_provider_failed")}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Report revocation issue
          </Button>
          <Button
            variant="ghost"
            type="button"
            loading={pendingAction === "recheck"}
            loadingLabel="Rechecking settlement"
            disabled={pendingAction !== null}
            onClick={() => runAction("recheck")}
            className="min-h-11 px-3 py-2 text-sm"
          >
            Recheck settlement
          </Button>
        </div>
      ) : (
        <p className="text-xs text-soleur-text-secondary">
          Only a workspace owner can run workspace-level offboarding actions.
        </p>
      )}
    </section>
  );
}
