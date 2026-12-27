"use client";

import { NavLink } from "@/components/ui/nav-link";
import { useReconnect } from "@/components/repo/use-reconnect";
import {
  HELD_OWNER_LABEL_FALLBACK,
  type HeldNoticeAudience,
} from "@/lib/kb-sync-held-copy";

type MissingInstallationNoticeProps = {
  /**
   * `card`  — inside the settings ProjectSetupCard body (constrained width).
   * `banner` — full-width above the KB tree. Variant only adjusts layout.
   */
  variant: "card" | "banner";
  mode?: "missing-installation";
  /**
   * Surface-specific refresh on a successful reconnect. Settings passes
   * `router.refresh()` (server-rendered prop); the KB view passes
   * `refreshTree` (client-fetched state) — NOT `router.refresh()`.
   */
  onReconnected: () => void;
  audience?: never;
  ownerLabel?: never;
};

type NotEligibleBannerNoticeProps = {
  /** Full-width above the KB tree or empty state; renders an Open Settings link. */
  variant: "banner";
  mode: "not-eligible";
  audience?: never;
  ownerLabel?: never;
  onReconnected?: never;
};

type NotEligibleCardNoticeProps = {
  /** Constrained inside Settings ProjectSetupCard; zero inline CTA (Disconnect sits below). */
  variant: "card";
  mode: "not-eligible";
  /** Reader role controlling Settings card copy (`owner`, `member`, or `unknown`). */
  audience?: HeldNoticeAudience;
  /** Workspace owner/team display label used in `audience="member"` copy. */
  ownerLabel?: string | null;
  onReconnected?: never;
};

type NotEligibleNoticeProps =
  | NotEligibleBannerNoticeProps
  | NotEligibleCardNoticeProps;

/**
 * Discriminated props for {@link ReconnectNotice}.
 *
 * - Default / `mode: "missing-installation"`: `#4712` recovery notice with a
 *   Reconnect button wired to `useReconnect(onReconnected)`.
 * - `mode: "not-eligible"`: `#14429` G10 notice for unbound customer GitHub App
 *   installations (`variant="banner"` links to `/dashboard/settings#project`;
 *   `variant="card"` adapts copy by `audience` with zero inline controls).
 */
export type ReconnectNoticeProps =
  | MissingInstallationNoticeProps
  | NotEligibleNoticeProps;

const NOTICE_CONTAINER_CLASS =
  "flex flex-col gap-3 rounded-lg border border-amber-300 bg-amber-50 p-4 text-amber-900 dark:border-amber-800 dark:bg-amber-950/50 dark:text-amber-400 sm:flex-row sm:items-center sm:justify-between";

const NOTICE_ACTION_CLASS =
  "inline-flex min-h-11 shrink-0 items-center justify-center rounded-lg border border-amber-400 bg-amber-100/80 px-4 py-2 text-sm font-medium text-amber-950 transition-colors hover:bg-amber-200/80 dark:border-amber-800 dark:bg-amber-950/50 dark:text-amber-300 dark:hover:bg-amber-900/50 dark:hover:text-amber-200 sm:min-h-0";

// Single honest copy string for missing installation (#4712).
const MISSING_INSTALLATION_COPY =
  "This project can't sync — reconnect to restore Knowledge Base updates. " +
  "Reconnect re-authorizes GitHub access so syncing can resume.";

// Neutral copy for G10 not-eligible banner (#14429), aligned with
// INSTALLATION_NOT_BOUND_SESSION_MESSAGE.
const NOT_ELIGIBLE_BANNER_COPY =
  "This project's GitHub connection isn't enabled for Soleur. " +
  "Open Settings, choose Disconnect, then connect the repository again.";

function notEligibleCardCopy(
  audience: HeldNoticeAudience,
  ownerLabel: string | null | undefined,
): string {
  switch (audience) {
    case "owner":
      return (
        "This project's GitHub connection isn't enabled for Soleur. " +
        "Choose Disconnect below, then connect the repository again."
      );
    case "member": {
      const owner = ownerLabel?.trim() || HELD_OWNER_LABEL_FALLBACK;
      return (
        `This project's GitHub connection isn't enabled for Soleur. ` +
        `Ask ${owner} to open Settings, choose Disconnect, and connect the repository again.`
      );
    }
    case "unknown":
      return (
        "This project's GitHub connection isn't enabled for Soleur. " +
        "Your role in this workspace could not be checked right now — reload this page to check again."
      );
    default: {
      const _exhaustive: never = audience;
      return _exhaustive;
    }
  }
}

function MissingInstallationNotice({
  variant,
  onReconnected,
}: MissingInstallationNoticeProps) {
  const { reconnect, isPending } = useReconnect(onReconnected);

  // Amber notice family, mirroring the existing red treatment
  // (`border-red-800 bg-red-950/50 text-red-400`) in amber.
  return (
    <div
      role="alert"
      className={`${NOTICE_CONTAINER_CLASS} ${variant === "banner" ? "w-full" : ""}`}
    >
      <p className="text-sm">{MISSING_INSTALLATION_COPY}</p>
      <button
        type="button"
        data-button-exempt="amber alert action — bespoke amber border/fill/hover inside the amber reconnect notice has no variant equivalent (caller bg-* loses to variant base under Tailwind v4 emission order); pending still disables + swaps the label"
        onClick={reconnect}
        disabled={isPending}
        className={`${NOTICE_ACTION_CLASS} disabled:cursor-not-allowed disabled:opacity-60`}
      >
        {isPending ? "Reconnecting…" : "Reconnect"}
      </button>
    </div>
  );
}

function NotEligibleNotice(props: NotEligibleNoticeProps) {
  const copy =
    props.variant === "banner"
      ? NOT_ELIGIBLE_BANNER_COPY
      : notEligibleCardCopy(props.audience ?? "owner", props.ownerLabel);

  return (
    <div
      role="alert"
      data-testid="reconnect-notice-not-eligible"
      className={`${NOTICE_CONTAINER_CLASS} ${props.variant === "banner" ? "w-full" : ""}`}
    >
      <p className="text-sm">{copy}</p>
      {props.variant === "banner" && (
        <NavLink
          href="/dashboard/settings#project"
          className={NOTICE_ACTION_CLASS}
        >
          Open Settings
        </NavLink>
      )}
    </div>
  );
}

/**
 * Renders the amber GitHub connection notice for either a missing installation
 * (`#4712`) or an unbound/not-eligible customer installation (`#14429`).
 */
export function ReconnectNotice(props: ReconnectNoticeProps) {
  if (props.mode === "not-eligible") {
    return <NotEligibleNotice {...props} />;
  }
  return <MissingInstallationNotice {...props} />;
}
