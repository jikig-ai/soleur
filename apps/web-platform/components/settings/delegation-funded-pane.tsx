"use client";

import { useState, useEffect } from "react";
import type { GrantorDelegation } from "@/server/byok-delegation-ui-resolver";
import { useIsMobile } from "@/hooks/use-is-mobile";
import { usePendingAction } from "@/hooks/use-pending-action";
import { Button } from "@/components/ui/button";

interface DelegationFundedPaneProps {
  workspaceId: string;
  flagEnabled: boolean;
}

export function DelegationFundedPane({ workspaceId, flagEnabled }: DelegationFundedPaneProps) {
  if (!flagEnabled) return null;

  return <FundedPaneInner workspaceId={workspaceId} />;
}

// `null` = the spend read failed (#7829). A billing surface must never render
// an unknown figure as a confident `$0.00`; an em dash plus the section-level
// notice below is the honest state. Same treatment as `formatLastRun`'s "—" for
// "no run yet", so the degraded cell is visually consistent with the pane.
function formatUsd(cents: number | null): string {
  return cents === null ? "—" : `$${(cents / 100).toFixed(2)}`;
}

function formatLastRun(lastInvocationAt: GrantorDelegation["lastInvocationAt"]): string {
  return lastInvocationAt
    ? new Date(lastInvocationAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
    : "—";
}

function FundedPaneInner({ workspaceId }: { workspaceId: string }) {
  const isMobile = useIsMobile();
  const [delegations, setDelegations] = useState<GrantorDelegation[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    fetch(`/api/workspace/delegations?workspaceId=${encodeURIComponent(workspaceId)}`)
      .then((res) => res.json())
      .then((data) => {
        setDelegations(data.delegations ?? []);
        setLoading(false);
      })
      .catch(() => setLoading(false));
  }, [workspaceId]);

  // feat-ui-action-feedback: the revoke buttons had NO pending guard — a
  // second click could fire a duplicate DELETE mid-flight. usePendingAction
  // supplies disabled + aria-busy + a terminating pending episode.
  const { run: handleRevoke, pending: revokePending } = usePendingAction(
    async (delegationId: string) => {
      if (
        !window.confirm(
          "Revoke this delegation? New requests will be blocked immediately, though any turn already in progress may finish and bill to your Anthropic account.",
        )
      ) {
        return;
      }
      let res: Response;
      try {
        res = await fetch("/api/workspace/delegations", {
          method: "DELETE",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ delegationId, reason: "grantor_revoke" }),
        });
      } catch {
        // The hook releases pending on resolve either way — surface the
        // failure so the release isn't a silent dead click.
        window.alert("Couldn't revoke the delegation — network error. Try again.");
        return;
      }
      if (res.ok) {
        setDelegations((prev) => prev.filter((d) => d.id !== delegationId));
      } else {
        window.alert(`Couldn't revoke the delegation (${res.status}). Try again.`);
      }
    },
  );

  if (loading) return null;
  if (delegations.length === 0) return null;

  // The resolver nulls every spend field together (one read feeds all three),
  // so one flag covers the whole pane.
  const spendUnavailable = delegations.some((d) => d.todaySpentCents === null);

  return (
    <section className="mt-8 rounded-lg border border-soleur-border-default">
      <div className="border-b border-soleur-border-default px-6 py-4">
        <h2 className="text-base font-semibold text-soleur-text-primary">Funded for Others</h2>
        <p className="mt-0.5 text-xs text-soleur-text-muted">
          Members running on your API key via BYOK delegation. Configured daily
          and hourly thresholds are recorded post-hoc for accounting and audit
          attribution — they do not block requests before dispatch or cap
          billing at Anthropic. Revoking a delegation blocks new delegated key
          leases; in-flight turns and late provider adjustments still bill to
          your Anthropic account.
        </p>
        {spendUnavailable && (
          <p className="mt-2 text-xs text-soleur-accent-gold-text" role="status">
            Spend figures are temporarily unavailable — dashes below mean
            unknown, not zero. Revoking a delegation still blocks new delegated
            key leases, while delegation thresholds remain post-hoc accounting
            controls only; all usage on your key (including in-flight turns and
            late adjustments) bills directly to your Anthropic account. Set a
            provider-side limit in your Anthropic Console, and try again
            shortly.
          </p>
        )}
      </div>
      {isMobile ? (
        <div className="space-y-3 p-3">
          {delegations.map((d) => (
            <div
              key={d.id}
              className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 p-3"
            >
              <div className="min-w-0">
                <p className="min-w-0 truncate font-medium text-soleur-text-primary">
                  {d.granteeDisplayName}
                </p>
                <p className="mt-0.5 text-xs text-soleur-text-muted">
                  Running on your API key · BYOK delegation
                </p>
              </div>
              <div className="mt-3 grid grid-cols-2 gap-2">
                <div className="rounded-md border border-soleur-border-default bg-soleur-bg-surface-2 p-2">
                  <p className="text-[11px] font-medium uppercase tracking-wider text-soleur-text-muted">
                    Today
                  </p>
                  <p className="mt-0.5 text-sm font-semibold text-soleur-text-primary">
                    {formatUsd(d.todaySpentCents)}
                  </p>
                </div>
                <div className="rounded-md border border-soleur-border-default bg-soleur-bg-surface-2 p-2">
                  <p className="text-[11px] font-medium uppercase tracking-wider text-soleur-text-muted">
                    MTD
                  </p>
                  <p className="mt-0.5 text-sm font-semibold text-soleur-text-primary">
                    {formatUsd(d.mtdSpentCents)}
                  </p>
                </div>
                <div className="rounded-md border border-soleur-border-default bg-soleur-bg-surface-2 p-2">
                  <p className="text-[11px] font-medium uppercase tracking-wider text-soleur-text-muted">
                    Est. Limit Left
                  </p>
                  <p className="mt-0.5 text-sm font-semibold text-soleur-accent-gold-text">
                    {formatUsd(d.capRemainingCents)}
                  </p>
                </div>
                <div className="rounded-md border border-soleur-border-default bg-soleur-bg-surface-2 p-2">
                  <p className="text-[11px] font-medium uppercase tracking-wider text-soleur-text-muted">
                    Last Run
                  </p>
                  <p className="mt-0.5 text-sm font-semibold text-soleur-text-secondary">
                    {formatLastRun(d.lastInvocationAt)}
                  </p>
                </div>
              </div>
              <Button
                variant="danger"
                type="button"
                onClick={() => handleRevoke(d.id)}
                loading={revokePending}
                loadingLabel="Revoking"
                className="mt-3 min-h-11 w-full"
              >
                Revoke delegation
              </Button>
            </div>
          ))}
        </div>
      ) : (
        <div className="divide-y divide-soleur-border-default">
          <div className="grid grid-cols-[1fr_auto_auto_auto_auto_auto] items-center gap-4 px-6 py-2 text-xs font-medium uppercase tracking-wider text-soleur-text-muted">
            <span>Member</span>
            <span>Today</span>
            <span>MTD</span>
            <span>Est. Limit Left</span>
            <span>Last Run</span>
            <span className="w-16" />
          </div>
          {delegations.map((d) => (
            <div
              key={d.id}
              className="grid grid-cols-[1fr_auto_auto_auto_auto_auto] items-center gap-4 px-6 py-3"
            >
              <span className="truncate text-sm text-soleur-text-primary">{d.granteeDisplayName}</span>
              <span className="text-xs text-soleur-text-secondary">{formatUsd(d.todaySpentCents)}</span>
              <span className="text-xs text-soleur-text-secondary">{formatUsd(d.mtdSpentCents)}</span>
              <span className="text-xs text-soleur-text-secondary">{formatUsd(d.capRemainingCents)}</span>
              <span className="text-xs text-soleur-text-muted">{formatLastRun(d.lastInvocationAt)}</span>
              <Button
                variant="danger"
                type="button"
                onClick={() => handleRevoke(d.id)}
                loading={revokePending}
                loadingLabel="Revoking"
                className="text-xs"
              >
                Revoke
              </Button>
            </div>
          ))}
        </div>
      )}
      <p className="border-t border-soleur-border-default px-6 py-3 text-xs text-soleur-text-muted">
        Settled spend only — excludes in-flight turns and late provider
        adjustments. Dashes (—) mean unknown, not $0. Delegation thresholds are
        post-hoc accounting and attribution controls only (not pre-request
        spend blocks or provider billing caps); set a provider-side limit in
        your Anthropic Console.
      </p>
    </section>
  );
}
