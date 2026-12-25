"use client";

import {
  CONNECT_NOT_ELIGIBLE_CODE,
  INSTALLATION_NOT_BOUND_CODE,
  QUIET_WINDOW_CODE,
  REPO_ACCESS_DENIED_CODE,
  REPO_CONNECT_BLOCKED_CODE,
  WORKSPACE_OWNER_REQUIRED_CODE,
  WORKSPACE_SWITCH_REQUIRED_CODE,
} from "@/lib/repo-connect-codes";
import { XCircleIcon } from "@/components/icons";
import { Button } from "@/components/ui/button";
import { GOLD_GRADIENT } from "@/components/ui/constants";
import { Card } from "@/components/ui/card";
import { usePendingAction } from "@/hooks/use-pending-action";
import { createClient } from "@/lib/supabase/client";
import { reportSilentFallback } from "@/lib/client-observability";
import type { GitErrorCode } from "@/server/git-auth";

interface FailedStateProps {
  onRetry: () => void;
  onSkip?: () => void;
  onApply?: () => void;
  onTerminalNav?: () => void;
  navPending?: boolean;
  errorMessage?: string | null;
  errorCode?: GitErrorCode | string | null;
  // feat-repo-connect-block-offer-join: present ONLY for the switch state
  // (workspace_switch_required) and ONLY ever the caller's OWN solo id. The
  // decline state never receives it (no cross-user disclosure).
  existingWorkspaceId?: string | null;
}

type ErrorStep =
  | string
  | {
      before: string;
      link: { label: string; href: string };
      after: string;
    };

type ErrorCopy = {
  headline: string;
  body: string;
  steps: ErrorStep[];
  primaryCta?: {
    label: string;
    action: "retry" | "reinstall" | "choose" | "switch" | "apply";
    href?: string;
  };
  secondaryCta?: {
    label: string;
    action: "skip";
  };
  hideStatusPage?: boolean;
};

const ACCOUNT_INELIGIBLE_BASE: Omit<ErrorCopy, "steps"> = {
  headline: "Repo connection isn't available for your account yet",
  body: "Repository connection is currently limited to Soleur Beta Testers. Nothing was connected to your Soleur workspace.",
  primaryCta: {
    label: "Apply as a Beta Tester",
    action: "apply",
    href: "https://soleur.ai/pricing/#apply",
  },
  secondaryCta: { label: "Continue to dashboard", action: "skip" },
  hideStatusPage: true,
};

// feat-repo-connect-block-offer-join — connect-time block error codes returned
// by POST /api/repo/setup (NOT GitErrorCode clone failures). The page maps the
// 409 `code` into errorCode so these copy entries render. The literals are the
// single-source-of-truth in @/lib/repo-connect-codes (shared with the guard
// producer); re-exported here for existing ERROR_COPY-key consumers.
export { REPO_CONNECT_BLOCKED_CODE, WORKSPACE_SWITCH_REQUIRED_CODE };

// Sentinel for create-flow failures (string-keyed, not in GitErrorCode enum).
// Surfaces the "connect an existing repo instead" escape hatch when repo
// creation fails for an operator-side reason (template missing, App lost
// admin:write, etc.) — without it, the user sees a generic toast and bounces.
export const CREATE_FAILED_ERROR_CODE = "CREATE_FAILED" as const;

// Partial because CLONE_UNKNOWN intentionally falls through to the
// generic copy (same shape as legacy plain-stderr rows).
const ERROR_COPY: Record<string, ErrorCopy> = {
  // #8211 quiet-window: new work is paused — not a failure of the user's project. Like QUIET_WINDOW_MESSAGE in
  // server/quiet-window.ts, the copy names no duration: a pause can last hours.
  [QUIET_WINDOW_CODE]: {
    headline: "Soleur isn't starting new projects right now",
    body: "Nothing was created or changed, and your existing work is safe.",
    steps: ["Please try again later."],
    primaryCta: { label: "Try Again", action: "retry" },
  },
  // POST /api/repo/setup and /api/repo/create refuse with this one code whenever the caller's GitHub
  // account cannot connect (or create) the repository. One entry, worded for both, that names what the
  // user can change without saying which condition failed. Choosing again is the forward path, not retry.
  [REPO_ACCESS_DENIED_CODE]: {
    headline: "Soleur can't set up this project",
    body: "Soleur only connects or creates a repository where your GitHub account can make changes and the Soleur GitHub App has access. Nothing was connected.",
    steps: [
      "Choose an existing repository your GitHub account can make changes to.",
      "Or ask the repository's owner to give your GitHub account the Write role on it, then choose it again.",
      "If the Soleur GitHub App should have access, update its repository access on GitHub, then try again.",
      "If your account already has that access, GitHub may have been briefly unavailable: wait a moment, then try again.",
    ],
    primaryCta: { label: "Choose a different repository", action: "choose" },
  },
  // STATE 1 — switch: the caller's OWN (ready) workspace already owns this repo,
  // reached while connecting from a different active workspace.
  [WORKSPACE_SWITCH_REQUIRED_CODE]: {
    headline: "You already have a workspace for this project",
    body: "This repository is already connected to one of your workspaces. Switch to it to keep working — there's no need to connect it again.",
    steps: [
      "Click Switch to that workspace to jump straight to it.",
      "Or pick a different repository to connect here.",
    ],
    primaryCta: { label: "Switch to that workspace", action: "switch" },
  },
  // STATE 2 — generic, non-disclosing decline. MUST NOT reveal that another
  // workspace/user owns the repo (info-disclosure): no "taken", no "already
  // connected by someone", no workspace/user reference. The forward CTA is true
  // for everyone (collaborator-gate is the deferred path).
  [REPO_CONNECT_BLOCKED_CODE]: {
    headline: "This repository can't be connected",
    body: "We can't connect this repository to your workspace right now.",
    steps: [
      "If you should have access, ask the repository's workspace owner to invite you.",
      "Or pick a different repository to connect.",
    ],
    primaryCta: { label: "Pick a different repository", action: "choose" },
  },
  [CREATE_FAILED_ERROR_CODE]: {
    headline: "Couldn't create your project",
    body: "GitHub couldn't create the new repository. This is usually a temporary issue on our side — you can try again, or connect an existing repo from your GitHub account instead.",
    steps: [
      "Click Try Again — most issues resolve on a second attempt.",
      "Or connect an existing repository from your GitHub account.",
      "If neither works, contact support with the time of the error.",
    ],
    primaryCta: { label: "Connect existing repo instead", action: "choose" },
  },
  [INSTALLATION_NOT_BOUND_CODE]: {
    ...ACCOUNT_INELIGIBLE_BASE,
    steps: [
      "Apply as a Beta Tester.",
      "Already accepted: keep the app installed, and reply to your onboarding email or write to hello@soleur.ai.",
      {
        before: "Not applying: ",
        link: {
          label: "remove the app",
          href: "https://github.com/settings/installations",
        },
        after: ".",
      },
    ],
  },
  [CONNECT_NOT_ELIGIBLE_CODE]: {
    ...ACCOUNT_INELIGIBLE_BASE,
    steps: [
      "Apply as a Beta Tester.",
      "Already accepted: reply to your onboarding email or write to hello@soleur.ai so we can finish enabling your account.",
    ],
  },
  [WORKSPACE_OWNER_REQUIRED_CODE]: {
    headline: "Only the workspace owner can connect a repository",
    body: "Repository connection is managed by the owner of this workspace. Nothing was changed.",
    steps: [
      "Ask the workspace owner to connect a repository from Settings.",
      "Or continue to your dashboard to keep working in this workspace.",
    ],
    secondaryCta: { label: "Continue to dashboard", action: "skip" },
    hideStatusPage: true,
  },
  REPO_ACCESS_REVOKED: {
    headline: "Soleur no longer has access",
    body: "The Soleur GitHub App no longer has access to this repository. Reinstall the app and try again.",
    steps: [
      "Reinstall the Soleur GitHub App on the repository's owner.",
      "Make sure the app has access to this repository.",
      "Return here and click Try Again.",
    ],
    primaryCta: { label: "Reinstall GitHub App", action: "reinstall" },
  },
  REPO_NOT_FOUND: {
    headline: "Repository not found",
    body: "We could not find this repository. It may have been deleted, renamed, or made private without granting Soleur access.",
    steps: [
      "Choose a different repository to connect.",
      "If this repo still exists, make sure the Soleur GitHub App has access to it.",
    ],
    primaryCta: { label: "Choose a different repository", action: "choose" },
  },
  AUTH_FAILED: {
    headline: "Authentication failed",
    body: "We could not authenticate with GitHub for this repository. Reinstalling the Soleur GitHub App usually resolves this.",
    steps: [
      "Reinstall the Soleur GitHub App.",
      "Return here and click Try Again.",
    ],
    primaryCta: { label: "Reinstall GitHub App", action: "reinstall" },
  },
  CLONE_TIMEOUT: {
    headline: "Repository clone timed out",
    body: "The clone took longer than expected. Large repositories sometimes need a second attempt.",
    steps: [
      "Click Try Again — transient timeouts usually resolve on retry.",
      "If it persists, contact support with the time of the error.",
    ],
    primaryCta: { label: "Try Again", action: "retry" },
  },
  CLONE_NETWORK_ERROR: {
    headline: "Network error during clone",
    body: "We could not reach GitHub to fetch your repository. This is usually a transient issue.",
    steps: [
      "Check GitHub's status page for ongoing incidents.",
      "Click Try Again.",
    ],
    primaryCta: { label: "Try Again", action: "retry" },
  },
};

export function FailedState({
  onRetry,
  onSkip,
  onApply,
  onTerminalNav,
  navPending = false,
  errorMessage,
  errorCode,
  existingWorkspaceId,
}: FailedStateProps) {
  const copy =
    errorCode && errorCode in ERROR_COPY ? ERROR_COPY[errorCode] : undefined;

  // Switch into the caller's OWN existing workspace for this repo. Mirrors the
  // canonical two-phase commit in org-switcher-container.tsx (#4917): the RPC
  // (set_current_workspace_id) is WRITE 1, then refreshSession re-mints the
  // current_workspace_id JWT claim (ADR-044 Decision.3), then a HARD navigation
  // to /dashboard converges server components onto the durable truth. Redirecting
  // WITHOUT the refresh would land on the stale prior-claim workspace.
  // feat-ui-action-feedback redirect latch (brief §3.6 / spec-flow C4): the
  // only terminal resolve path is the hard nav to /dashboard — latch() marks
  // it explicitly. The onRetry paths resolve and release normally, which is
  // also correct if onRetry did NOT unmount us (the CTA simply recovers).
  const switchAction = usePendingAction(
    async () => {
      if (!existingWorkspaceId) {
        onRetry();
        return;
      }
      const supabase = createClient();
    const { error } = await supabase.rpc("set_current_workspace_id", {
      p_workspace_id: existingWorkspaceId,
    });
    if (error) {
      // Membership revoked / workspace deleted between the connect read and this
      // click — nothing committed. Fall back to the generic decline + refresh
      // (GAP-3): onRetry returns the user to repo choice. Transient/expected —
      // console-only, mirrors org-switcher's failed_pre_rpc path.
      console.error(
        "[repo-connect-switch] set_current_workspace_id failed:",
        error,
      );
      onRetry();
      return;
    }
    try {
      await supabase.auth.refreshSession();
    } catch (err) {
      // The durable pointer is already committed; converge forward — the server
      // re-reads user_session_state on the hard navigation regardless. But the
      // post-commit refresh failing is the same brand-critical DB/JWT divergence
      // org-switcher-container.tsx mirrors (op:refresh-session-post-rpc) so an
      // aggregate pattern stays visible (cq-silent-fallback-must-mirror-to-sentry).
      reportSilentFallback(err, {
        feature: "repo-connect-switch",
        op: "refresh-session-post-rpc",
        message:
          "refreshSession failed after set_current_workspace_id committed — converging forward via hard nav",
      });
    }
    onTerminalNav?.();
    switchAction.latch();
    window.location.assign("/dashboard");
    },
  );

  // feat-ui-action-feedback: the reinstall CTA issues a hard nav OUTSIDE
  // switchAction.run() — without its own episode the primary Button stays
  // armed through the OAuth redirect commit (double-click fires two kicks,
  // zero visual feedback). Same latch contract: nav owns teardown.
  const reinstall = usePendingAction(async () => {
    onTerminalNav?.();
    reinstall.latch();
    window.location.assign("/api/repo/install");
  });

  const handlePrimary = () => {
    const primaryAction = copy?.primaryCta?.action;
    if (!copy || !primaryAction || primaryAction === "retry") {
      onRetry();
      return;
    }
    if (primaryAction === "reinstall") {
      reinstall.run();
      return;
    }
    if (primaryAction === "switch") {
      switchAction.run();
      return;
    }
    // "choose" — the parent page owns repo selection; onRetry takes the
    // user back to the choose step.
    onRetry();
  };

  return (
    <div className="mx-auto max-w-lg space-y-8 text-center">
      <div className="mx-auto flex h-16 w-16 items-center justify-center rounded-full bg-red-500/10">
        <XCircleIcon className="h-8 w-8 text-red-400" />
      </div>

      <div className="space-y-3">
        <h1 className="text-4xl font-semibold">
          {copy?.headline ?? "Project Setup Failed"}
        </h1>
        <p className="text-base text-soleur-text-secondary">
          {copy?.body ??
            "Something went wrong while setting up your project. This is usually a temporary issue."}
        </p>
      </div>

      {errorMessage && (
        <Card className="text-left">
          <details>
            <summary className="cursor-pointer text-sm font-medium text-soleur-text-primary">
              Error details (for support)
            </summary>
            <p className="mt-2 text-sm text-soleur-text-secondary font-mono break-all">
              {errorMessage}
            </p>
          </details>
        </Card>
      )}

      <Card className="text-left">
        <h3 className="mb-3 text-sm font-medium text-soleur-text-primary">What you can do</h3>
        <ol className="space-y-3">
          {(copy?.steps ?? [
            "Try again — most issues resolve on a second attempt.",
            "Check GitHub's status page for ongoing incidents.",
            "If the problem persists, contact support with the time of the error.",
          ]).map((step, i) => (
            <li key={i} className="flex items-start gap-3">
              <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full border border-soleur-border-default text-xs font-medium text-soleur-text-secondary">
                {i + 1}
              </span>
              <span className="text-sm text-soleur-text-secondary">
                {typeof step === "string" ? (
                  step
                ) : (
                  <>
                    {step.before}
                    <a className="underline" href={step.link.href}>
                      {step.link.label}
                    </a>
                    {step.after}
                  </>
                )}
              </span>
            </li>
          ))}
        </ol>
      </Card>

      {switchAction.error ? (
        <p role="alert" className="text-sm text-red-400">
          {switchAction.error.message}
        </p>
      ) : null}

      <div className="flex items-center justify-center gap-3">
        {copy?.primaryCta?.href ? (
          <a
            className="soleur-btn soleur-btn-pad text-soleur-text-on-accent hover:opacity-90"
            style={{ background: GOLD_GRADIENT }}
            href={copy.primaryCta.href}
            onClick={copy.primaryCta.action === "apply" ? onApply : undefined}
          >
            {copy.primaryCta.label}
          </a>
        ) : !copy || copy.primaryCta ? (
          <Button
            variant="gold"
            type="button"
            onClick={handlePrimary}
            disabled={switchAction.pending || reinstall.pending}
            loading={switchAction.pending || reinstall.pending}
          >
            {copy?.primaryCta?.label ?? "Try Again"}
          </Button>
        ) : null}
        {!copy?.hideStatusPage && (
          <Button
            variant="outlined"
            type="button"
            onClick={() => window.open("https://www.githubstatus.com", "_blank")}
          >
            GitHub Status Page
          </Button>
        )}
        {copy?.secondaryCta && (
          <Button
            variant={copy.primaryCta ? "ghost" : "gold"}
            type="button"
            onClick={onSkip ?? onRetry}
            disabled={navPending}
            loading={!copy.primaryCta && navPending}
          >
            {copy.secondaryCta.label}
          </Button>
        )}
      </div>
    </div>
  );
}
