"use client";

import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { PENDING_WATCHDOG_MS } from "@/lib/pending-timing";
import type {
  OpencodeCustomerCredentialVersion,
  OpencodeSettingsMode,
  OpencodeStatusApiResponse,
  OpencodeUiCopyProjection,
  OpencodeWorkspaceStatusPayload,
} from "@/lib/opencode-ui-types";
import { OpencodeConnectWizard } from "./opencode-connect-wizard";
import { OpencodeRotationStatusCard } from "./opencode-rotation-status-card";
import { OpencodeNoticeCard } from "./opencode-notice-card";
import { OpencodeDeleteDialog } from "./opencode-delete-dialog";
import {
  OpencodeOffboardingPanel,
  type OffboardingAction,
} from "./opencode-offboarding-panel";
import { OpencodeBudgetPanel } from "./opencode-budget-panel";

interface OpencodeByokSettingsSectionProps {
  mode: Exclude<OpencodeSettingsMode, "hidden">;
  workspaceId: string;
  initialStatus: OpencodeWorkspaceStatusPayload;
  policyProjection: OpencodeUiCopyProjection;
  hasConnectedRepo?: boolean;
}

export function OpencodeByokSettingsSection({
  mode,
  workspaceId,
  initialStatus,
  policyProjection,
  hasConnectedRepo = true,
}: OpencodeByokSettingsSectionProps) {
  const headingRef = useRef<HTMLHeadingElement | null>(null);
  const bindingRef = useRef<HTMLDivElement | null>(null);
  const offboardingRef = useRef<HTMLDivElement | null>(null);

  const [status, setStatus] = useState<OpencodeWorkspaceStatusPayload | null>(
    initialStatus,
  );
  const [statusConfirmed, setStatusConfirmed] = useState(true);
  const [checkingStatus, setCheckingStatus] = useState(false);
  const checkingStatusRef = useRef(false);
  const [activeSubPanel, setActiveSubPanel] = useState<"summary" | "details">(
    "details",
  );
  const [dialogTarget, setDialogTarget] = useState<{
    version: OpencodeCustomerCredentialVersion;
    mode: "revoke_local" | "delete_local";
  } | null>(null);

  const createWatchdogSignal = () =>
    typeof AbortSignal !== "undefined" &&
    typeof AbortSignal.timeout === "function"
      ? AbortSignal.timeout(PENDING_WATCHDOG_MS)
      : undefined;

  const checkSavedStatus = async (signal?: AbortSignal) => {
    if (checkingStatusRef.current) return;
    checkingStatusRef.current = true;
    setCheckingStatus(true);
    try {
      const res = await fetch("/api/services/opencode/status", {
        method: "GET",
        headers: { "x-soleur-workspace-id": workspaceId },
        cache: "no-store",
        signal: signal ?? createWatchdogSignal(),
      });
      if (!res.ok) {
        // Clear stale green badges on failed read-back.
        setStatusConfirmed(false);
        return;
      }
      const body = (await res.json()) as OpencodeStatusApiResponse;
      if (body.status) {
        setStatus(body.status);
        setStatusConfirmed(true);
      } else {
        setStatusConfirmed(false);
      }
    } catch {
      setStatusConfirmed(false);
    } finally {
      checkingStatusRef.current = false;
      setCheckingStatus(false);
    }
  };

  const handleConfirmRevokeOrDelete = async (signal?: AbortSignal) => {
    if (!dialogTarget) {
      return { ok: false as const, message: "No credential selected." };
    }
    const res = await fetch(
      `/api/services/credentials/${dialogTarget.version.id}/revoke`,
      {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId,
          mode: dialogTarget.mode,
        }),
        signal: signal ?? createWatchdogSignal(),
      },
    );
    if (!res.ok) {
      return {
        ok: false as const,
        message: "Local key change could not be confirmed. Use Check saved status.",
      };
    }
    const data = (await res.json()) as {
      localState: string;
      providerState: string;
    };
    await checkSavedStatus(signal);
    return {
      ok: true as const,
      localState: data.localState,
      providerState: data.providerState,
    };
  };

  const handleOffboardAction = async (action: OffboardingAction) => {
    const signal = createWatchdogSignal();
    const res = await fetch("/api/services/opencode/offboard", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ workspaceId, action }),
      signal,
    });
    if (!res.ok) {
      throw new Error("offboard_failed");
    }
    await checkSavedStatus(signal);
  };

  const handleReturnToServices = () => {
    setActiveSubPanel("summary");
    headingRef.current?.focus();
  };

  const handleReviewBinding = () => {
    setActiveSubPanel("details");
    bindingRef.current?.focus();
  };

  const handleErase = () => {
    setActiveSubPanel("details");
    const liveCred = status?.credentials.find(
      (c) =>
        c.status === "ACTIVE" ||
        c.status === "STORED_INACTIVE" ||
        c.status === "CANDIDATE_UNVALIDATED",
    );
    if (liveCred && (liveCred.canDeleteLocal || liveCred.canRevokeLocal)) {
      setDialogTarget({
        version: liveCred,
        mode: liveCred.canDeleteLocal ? "delete_local" : "revoke_local",
      });
      return;
    }
    offboardingRef.current?.focus();
  };

  const supportHref = `mailto:${policyProjection.supportNotice.email}`;

  return (
    <section
      data-testid="opencode-byok-settings-section"
      data-mode={mode}
      className="space-y-6 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/60 p-6"
    >
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div className="space-y-1">
          <h2
            ref={headingRef}
            tabIndex={-1}
            className="text-lg font-semibold text-soleur-text-primary focus:outline-none"
          >
            {policyProjection.offeringNames.byok}
          </h2>
          {mode === "safe_lifecycle_only" ? (
            <p className="text-sm text-amber-800 dark:text-amber-400">
              New OpenRouter BYOK setup is currently unavailable for this workspace.
              Existing keys, local teardown, and offboarding controls remain available
              below.
            </p>
          ) : (
            <p className="text-sm text-soleur-text-secondary">
              Connect and manage your workspace&apos;s own OpenRouter API key with
              independent local and provider status read-backs.
            </p>
          )}
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <Button
            variant="outlined"
            type="button"
            onClick={() =>
              setActiveSubPanel((prev) =>
                prev === "summary" ? "details" : "summary",
              )
            }
            className="min-h-11 px-3 py-2 text-sm"
          >
            {activeSubPanel === "summary" ? "View status" : "Return to Connected Services"}
          </Button>
          <a
            href={supportHref}
            className="inline-flex min-h-11 items-center rounded-lg border border-soleur-border-default px-3 py-2 text-sm text-soleur-accent-gold-text transition-colors hover:text-soleur-text-primary"
          >
            Contact Support
          </a>
        </div>
      </div>

      {activeSubPanel === "details" && (
        <div className="space-y-6">
          <div
            ref={bindingRef}
            tabIndex={-1}
            className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/40 p-4 text-sm text-soleur-text-secondary focus:outline-none"
          >
            <p className="font-medium text-soleur-text-primary">
              Route &amp; residency binding
            </p>
            <p className="mt-1">{policyProjection.routeBindingSummary}</p>
            {statusConfirmed && status && (
              <p className="mt-1 text-xs text-soleur-text-secondary">
                Residency policy: {status.residency.dataClass} /{" "}
                {status.residency.allowedRegion} (version{" "}
                {status.residency.policyVersion})
              </p>
            )}
          </div>

          {mode === "full" && (
            <OpencodeConnectWizard
              workspaceId={workspaceId}
              policyProjection={policyProjection}
              hasConnectedRepo={hasConnectedRepo}
            />
          )}

          <OpencodeRotationStatusCard
            viewerRole={status?.viewerRole ?? "member"}
            credentials={status?.credentials ?? []}
            checkingStatus={checkingStatus}
            statusConfirmed={statusConfirmed}
            onCheckSavedStatus={checkSavedStatus}
            onRequestRevokeLocal={(version) =>
              setDialogTarget({ version, mode: "revoke_local" })
            }
            onRequestDeleteLocal={(version) =>
              setDialogTarget({ version, mode: "delete_local" })
            }
          />

          {statusConfirmed && status && (
            <OpencodeBudgetPanel
              cap={status.cap}
              policyProjection={policyProjection}
            />
          )}

          <div ref={offboardingRef} tabIndex={-1} className="focus:outline-none">
            <OpencodeOffboardingPanel
              workspaceId={workspaceId}
              viewerRole={status?.viewerRole ?? "member"}
              offboarding={status?.offboarding ?? null}
              statusConfirmed={statusConfirmed}
              policyProjection={policyProjection}
              onAction={handleOffboardAction}
            />
          </div>

          {statusConfirmed &&
            status &&
            (status.residency.dataClass === "UNKNOWN" ||
              status.residency.allowedRegion === "UNKNOWN") && (
              <OpencodeNoticeCard
                variant="route_mismatch"
                policyProjection={policyProjection}
                onReviewBinding={handleReviewBinding}
                onErase={handleErase}
                onReturnToServices={handleReturnToServices}
              />
            )}

          {!statusConfirmed && (
            <OpencodeNoticeCard
              variant="safety_pause"
              policyProjection={policyProjection}
              checkedAtIso={status?.checkedAtIso ?? null}
              checkingStatus={checkingStatus}
              onCheckStatus={() => void checkSavedStatus()}
              onErase={handleErase}
              onReturnToServices={handleReturnToServices}
            />
          )}

          {mode === "full" && (
            <OpencodeNoticeCard
              variant="managed_coming_later"
              policyProjection={policyProjection}
            />
          )}
        </div>
      )}

      {dialogTarget && (
        <OpencodeDeleteDialog
          open={true}
          mode={dialogTarget.mode}
          credentialVersion={dialogTarget.version.credentialVersion}
          providerRevocationWindowSeconds={
            policyProjection.providerRevocationWindowSeconds
          }
          onClose={() => setDialogTarget(null)}
          onConfirm={handleConfirmRevokeOrDelete}
        />
      )}
    </section>
  );
}
