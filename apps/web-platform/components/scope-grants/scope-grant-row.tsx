"use client";

// PR-G (#3947) — Three-radio tier picker with pessimistic UI + second-click
// acknowledgement on `auto` tier (money-class load-bearing primitive per
// CPO advisory; single-user-incident threshold makes the friction required,
// not optional).
//
// Pessimistic UI: radio state mirrors the server-confirmed value; user
// selections do not commit until the POST returns. On failure, radio reverts
// to last known good state.

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button } from "@/components/ui/button";
import {
  PENDING_WATCHDOG_MS,
  usePendingAction,
} from "@/hooks/use-pending-action";
import {
  TRUST_TIER_COPY,
  type TrustTier,
} from "@/lib/messages/trust-tier-copy";
import {
  ACTION_CLASS_COPY,
  isRetiredActionClass,
} from "@/lib/messages/action-class-copy";
import type {
  ActionClass,
  ActionClassTier,
} from "@/server/scope-grants/action-class-map";

const RETIRED_GRANT_ERROR_COPY =
  "This action class is retired and can no longer be authorized.";
const TIMEOUT_ERROR_COPY = "Request timed out — please try again.";

function formatFetchError(e: unknown): string {
  if (e instanceof Error && e.name === "TimeoutError") {
    return TIMEOUT_ERROR_COPY;
  }
  return e instanceof Error ? e.message : "Network error";
}

interface Props {
  actionClass: ActionClass;
  currentTier: ActionClassTier | null;
  grantedAt: string | null;
}

const TIER_ORDER: TrustTier[] = [
  "approve_every_time",
  "draft_one_click",
  "auto",
];

export function ScopeGrantRow({
  actionClass,
  currentTier,
  grantedAt,
}: Props) {
  const isRetired = isRetiredActionClass(actionClass);

  // `selectedTier` is the radio's UI state (may be ahead of server).
  // `committedTier` is the last confirmed server state.
  const [selectedTier, setSelectedTier] = useState<TrustTier | null>(
    currentTier,
  );
  const [committedTier, setCommittedTier] = useState<TrustTier | null>(
    currentTier,
  );
  const [prevCurrentTier, setPrevCurrentTier] = useState<TrustTier | null>(
    currentTier,
  );
  const [acked, setAcked] = useState(false);
  const [justRevoked, setJustRevoked] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const router = useRouter();

  // Sync server-confirmed tier across router.refresh() without clobbering
  // an in-progress radio selection.
  if (currentTier !== prevCurrentTier) {
    setPrevCurrentTier(currentTier);
    const wasClean = selectedTier === committedTier;
    setCommittedTier(currentTier);
    if (wasClean) setSelectedTier(currentTier);
    setJustRevoked(false);
  }

  // One shared flag for grant/revoke — a pending write disables the whole
  // row (fieldset + both buttons), same as the hand-rolled useTransition.
  // Per-row granularity is preserved: each row instance owns its hook.
  // asyncFn never throws — failures land on the local `error` surface.
  const { run, pending: isPending } = usePendingAction(
    async (op: "grant" | "revoke") => {
      setError(null);
      if (op === "grant") {
        if (!selectedTier) return;
        try {
          const res = await fetch("/api/scope-grants/grant", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              action_class: actionClass,
              tier: selectedTier,
            }),
            signal: AbortSignal.timeout(PENDING_WATCHDOG_MS),
          });
          if (!res.ok) {
            setError(
              res.status === 410
                ? RETIRED_GRANT_ERROR_COPY
                : `Failed to save (${res.status})`,
            );
            // Pessimistic revert.
            setSelectedTier(committedTier);
            setAcked(false);
            return;
          }
          setCommittedTier(selectedTier);
          setAcked(false);
          router.refresh();
        } catch (e) {
          setError(formatFetchError(e));
          setSelectedTier(committedTier);
          setAcked(false);
        }
        return;
      }
      try {
        const res = await fetch("/api/scope-grants/revoke", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            action_class: actionClass,
            reason: "user_revoke",
          }),
          signal: AbortSignal.timeout(PENDING_WATCHDOG_MS),
        });
        if (!res.ok) {
          setError(`Failed to revoke (${res.status})`);
          return;
        }
        setCommittedTier(null);
        setSelectedTier(null);
        setAcked(false);
        if (isRetired) setJustRevoked(true);
        router.refresh();
      } catch (e) {
        setError(formatFetchError(e));
      }
    },
  );

  const isDirty = selectedTier !== committedTier;
  const isAutoSelected = selectedTier === "auto";
  // Disabled-submit invariant: any tier change requires submit; auto-tier
  // additionally requires the acknowledgement checkbox.
  const canSubmit =
    !isPending &&
    isDirty &&
    selectedTier !== null &&
    (!isAutoSelected || acked);

  function onSelect(t: TrustTier) {
    setSelectedTier(t);
    setError(null);
    if (t !== "auto") setAcked(false);
  }

  const onGrant = () => run("grant");
  const onRevoke = () => run("revoke");

  const copy = ACTION_CLASS_COPY[actionClass];

  if (isRetired) {
    // Transient confirmation while router.refresh() removes the retired section.
    if (justRevoked) {
      return (
        <div
          role="status"
          className="rounded-none border border-soleur-border-default bg-soleur-bg-surface-1 p-4 text-sm text-soleur-text-secondary"
        >
          Revoked — updating…
        </div>
      );
    }

    // Fail closed for retired classes with no historical grant.
    if (!committedTier) {
      return null;
    }

    // Revoke-only card for pre-existing unrevoked historical grants on a retired class.
    const parsed = grantedAt ? new Date(grantedAt) : null;
    const formattedDate =
      parsed && !Number.isNaN(parsed.getTime())
        ? parsed.toLocaleDateString()
        : null;

    return (
      <div className="rounded-none border border-soleur-border-default bg-soleur-bg-surface-1 p-5">
        <header className="flex items-start justify-between gap-4">
          <div className="min-w-0 flex-1">
            <div className="flex flex-wrap items-center gap-2">
              <h3 className="font-medium text-soleur-text-primary">
                {copy.title}
              </h3>
              <span className="rounded-none border border-soleur-border-default bg-soleur-bg-surface-2 px-2 py-0.5 text-xs text-soleur-text-muted">
                Retired
              </span>
            </div>
            <p className="mt-1 text-sm text-soleur-text-secondary">
              {copy.description}
            </p>
            <p
              suppressHydrationWarning
              className="mt-1 text-xs text-soleur-text-muted"
            >
              {formattedDate
                ? `Retired — inactive (historical grant recorded ${formattedDate})`
                : "Retired — inactive (historical grant)"}
            </p>
            <code className="mt-2 block text-xs text-soleur-text-muted">
              {actionClass}
            </code>
          </div>
          <Button
            variant="danger"
            type="button"
            onClick={onRevoke}
            disabled={isPending}
            loading={isPending}
            loadingLabel="Revoking"
            aria-label={`Revoke ${copy.title}`}
            aria-describedby={error ? `${actionClass}-error` : undefined}
            className="min-h-[44px] shrink-0 rounded-none text-xs"
          >
            Revoke
          </Button>
        </header>
        {error ? (
          <p
            id={`${actionClass}-error`}
            role="alert"
            className="mt-3 text-sm text-red-700 dark:text-red-400"
          >
            {error}
          </p>
        ) : null}
      </div>
    );
  }

  return (
    <div className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 p-5">
      <header className="mb-4 flex items-start justify-between gap-4">
        <div className="min-w-0 flex-1">
          <h3 className="font-medium text-soleur-text-primary">{copy.title}</h3>
          <p className="mt-1 text-sm text-soleur-text-secondary">
            {copy.description}
          </p>
          {committedTier && grantedAt ? (
            <p className="mt-1 text-xs text-soleur-text-muted">
              Active at {TRUST_TIER_COPY[committedTier].label} since{" "}
              {new Date(grantedAt).toLocaleDateString()}
            </p>
          ) : (
            <p className="mt-1 text-xs text-soleur-text-muted">
              Not authorized — Soleur will not act on this class.
            </p>
          )}
          <code className="mt-2 block text-xs text-soleur-text-muted">
            {actionClass}
          </code>
        </div>
        {committedTier ? (
          <Button
            variant="danger"
            type="button"
            onClick={onRevoke}
            disabled={isPending}
            loading={isPending}
            loadingLabel="Revoking"
            className="rounded-md text-xs"
          >
            Revoke
          </Button>
        ) : null}
      </header>

      <fieldset
        className="space-y-2"
        disabled={isPending}
        aria-describedby={`${actionClass}-error`}
      >
        <legend className="sr-only">Trust tier for {copy.title}</legend>
        {TIER_ORDER.map((t) => {
          const copy = TRUST_TIER_COPY[t];
          const checked = selectedTier === t;
          return (
            <label
              key={t}
              className={`flex cursor-pointer items-start gap-3 rounded-md border p-3 ${
                checked
                  ? "border-soleur-gold bg-soleur-bg-surface-2"
                  : "border-soleur-border-default hover:bg-soleur-bg-surface-2/50"
              }`}
            >
              <input
                type="radio"
                name={`tier-${actionClass}`}
                value={t}
                checked={checked}
                onChange={() => onSelect(t)}
                className="mt-1"
              />
              <span className="flex-1">
                <span className="flex items-center gap-2">
                  <span className="font-medium text-soleur-text-primary">
                    {copy.label}
                  </span>
                  <span
                    className={`rounded px-1.5 py-0.5 text-xs ${
                      t === "auto"
                        ? "bg-red-900/40 text-red-200"
                        : t === "approve_every_time"
                          ? "bg-green-900/40 text-green-200"
                          : "bg-soleur-bg-surface-2 text-soleur-text-secondary"
                    }`}
                  >
                    {copy.badge}
                  </span>
                </span>
                <span className="mt-1 block text-sm text-soleur-text-secondary">
                  {copy.description}
                </span>
              </span>
            </label>
          );
        })}
      </fieldset>

      {isAutoSelected && isDirty ? (
        <div className="mt-4 rounded-md border border-red-900/50 bg-red-950/30 p-3">
          <label className="flex items-start gap-2 text-sm text-soleur-text-primary">
            <input
              type="checkbox"
              checked={acked}
              onChange={(e) => setAcked(e.target.checked)}
              className="mt-1"
            />
            <span>{TRUST_TIER_COPY.auto.confirmText}</span>
          </label>
        </div>
      ) : null}

      {error ? (
        <p
          id={`${actionClass}-error`}
          role="alert"
          className="mt-3 text-sm text-red-700 dark:text-red-400"
        >
          {error}
        </p>
      ) : null}

      <footer className="mt-4 flex items-center justify-between gap-4">
        <p className="text-xs text-soleur-text-muted">
          Cost disclosure: Runs use your BYOK Anthropic key and bill directly to
          your Anthropic account. Soleur spending limits stop new requests once
          reached, but cannot abort turns already in progress — set a
          provider-side limit in your Anthropic Console too.
        </p>
        {/* bg-soleur-gold / text-soleur-bg-page reference tokens absent from
            the @theme map (dead classes — the CTA rendered unstyled).
            variant="gold" is the live gold-CTA treatment. */}
        <Button
          variant="gold"
          type="button"
          onClick={onGrant}
          disabled={!canSubmit}
          loading={isPending}
          loadingLabel="Saving"
          className="rounded-md disabled:opacity-40"
        >
          {committedTier ? "Update" : "Authorize"}
        </Button>
      </footer>
    </div>
  );
}
