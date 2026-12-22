"use client";

import { useRouter } from "next/navigation";
import { Button } from "@/components/ui/button";
import { NavLink } from "@/components/ui/nav-link";
import { DisconnectRepoDialog } from "./disconnect-repo-dialog";
import { ReconnectNotice } from "@/components/repo/reconnect-notice";
import { useReconnect, type ReconnectRepoStatus } from "@/components/repo/use-reconnect";
import { kbSyncHeldNotice, type HeldNoticeAudience, type HeldRouteState } from "@/lib/kb-sync-held-copy";

// Single-sourced from use-reconnect.ts (the lower-level module) so the union
// can't drift across the two files. Re-exported under the existing name for
// settings-content.tsx / dashboard/settings/page.tsx consumers.
export type RepoStatus = ReconnectRepoStatus;

interface ProjectSetupCardProps {
  repoUrl: string | null;
  repoStatus: RepoStatus;
  repoLastSyncedAt: string | null;
  /**
   * #4712 — `ready` repo whose `github_installation_id` is NULL (the #4706
   * silent-freeze class). Suppresses the Connected view and renders the
   * reconnect affordance instead.
   */
  needsReconnect?: boolean;
  /**
   * #14429 — `ready` workspace whose stored customer GitHub App installation is
   * explicitly `"unbound"` (suspended/offboarded). Keeps Disconnect visible and
   * renders the G10 not-eligible notice instead of the green Connected pill.
   */
  connectionNotEligible?: boolean;
  /**
   * ADR-044 PR-1 (FR3) — whether the caller OWNS the active workspace. Members
   * (non-owners) see a READ-ONLY connection summary with NO connect/disconnect/
   * reconnect controls: they don't own the connection, and a control would
   * either no-op or (in PR-1) disconnect their OWN solo connection — a
   * confusing-but-not-cross-tenant action. Defaults to `true` (solo users are
   * always owners of workspace_id=user.id). Mirrors `RenameWorkspaceAction`
   * owner-gating.
   */
  isOwner?: boolean;
  /** Display label for the workspace owner (the team/org name), shown in the
   *  member read-only "managed by …" line. Omitted → generic fallback. */
  ownerLabel?: string | null;
  /**
   * #12714 — `workspaces.kb_sync_held_files`: code files the KB-only sync holds back from the repository's main branch.
   * Display-only. Only an integer in 1..10000 renders (D29(8)); 0, null or anything else shows nothing.
   */
  heldFiles?: number | null;
  /**
   * #12714 — the publish-route predicate for the VIEWER (`resolveCcGithubPushRoute`). Omitted reads as "unknown":
   * the transient copy, never the no-route sentence on a blip (V6(3)).
   */
  heldRoute?: HeldRouteState;
  /**
   * #12704 V10 — who reads the held notice: "unknown" when the role lookup failed, so neither the Owner nor the member
   * steps are shown. Omitted: derived from `isOwner` (the controls' own flag, unchanged).
   */
  heldAudience?: HeldNoticeAudience;
}

/**
 * #12714 — the neutral informational notice inside the Project card (wireframe kb-sync-held-commits.pen). No control:
 * the copy names the steps. The string is a React text child (no HTML), so an owner label renders literally.
 */
function HeldFilesNotice({ text }: { text: string }) {
  return (
    <div
      data-testid="kb-sync-held-notice"
      role="note"
      className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2 px-4 py-3 text-sm leading-relaxed text-soleur-text-primary"
    >
      {text}
    </div>
  );
}

function extractRepoName(url: string): string {
  try {
    const parts = new URL(url).pathname.split("/").filter(Boolean);
    return parts.length >= 2 ? `${parts[0]}/${parts[1]}` : url;
  } catch {
    return url;
  }
}

export function ProjectSetupCard({
  repoUrl,
  repoStatus,
  repoLastSyncedAt,
  needsReconnect = false,
  connectionNotEligible = false,
  isOwner = true,
  ownerLabel = null,
  heldFiles = null,
  heldRoute = "unknown",
  heldAudience,
}: ProjectSetupCardProps) {
  const router = useRouter();
  const audience: HeldNoticeAudience = heldAudience ?? (isOwner ? "owner" : "member");
  const showNotEligible =
    repoStatus === "ready" &&
    Boolean(repoUrl) &&
    !needsReconnect &&
    connectionNotEligible;
  // V6: n = 0, null or a repo that is not `ready` shows nothing; the Owner's reconnect state shows ReconnectNotice only.
  const heldText =
    repoStatus === "ready" && repoUrl
      ? kbSyncHeldNotice({ audience, route: heldRoute, count: heldFiles, ownerLabel })
      : null;

  // ADR-044 PR-1 (FR3) — member (non-owner) read-only variant. No connect /
  // disconnect / reconnect controls; the member doesn't own the connection.
  if (!isOwner) {
    const managedBy = ownerLabel
      ? `managed by ${ownerLabel}`
      : "managed by your workspace owner";
    return (
      <section id="project" className="scroll-mt-6">
        <h2 className="mb-4 text-lg font-semibold text-soleur-text-primary">
          Project
        </h2>
        <div className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/50 p-4 sm:p-6">
          {repoStatus === "ready" && repoUrl ? (
            <div className="space-y-4">
              <div className="space-y-1">
                <div className="flex items-center gap-2">
                  <p className="text-sm font-medium text-soleur-text-primary">
                    {extractRepoName(repoUrl)}
                  </p>
                  {showNotEligible ? (
                    <span className="rounded-full bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-900 dark:bg-amber-900/50 dark:text-amber-400">
                      Not enabled
                    </span>
                  ) : (
                    <span className="rounded-full bg-green-900/50 px-2 py-0.5 text-xs font-medium text-green-400">
                      Connected
                    </span>
                  )}
                </div>
                <p className="text-sm text-soleur-text-secondary">{managedBy}</p>
              </div>
              {showNotEligible && (
                <ReconnectNotice
                  variant="card"
                  mode="not-eligible"
                  audience={audience}
                  ownerLabel={ownerLabel}
                />
              )}
              {heldText && <HeldFilesNotice text={heldText} />}
            </div>
          ) : (
            <p className="text-sm text-soleur-text-secondary">
              No project connected — {managedBy}.
            </p>
          )}
        </div>
      </section>
    );
  }

  return (
    <section id="project" className="scroll-mt-6">
      <h2 className="mb-4 text-lg font-semibold text-soleur-text-primary">Project</h2>
      <div className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/50 p-4 sm:p-6">
        {repoStatus === "not_connected" && (
          <div>
            <p className="mb-4 text-sm text-soleur-text-secondary">
              Connect a GitHub project so your AI team has full context on your
              codebase.
            </p>
            <NavLink
              href="/connect-repo?return_to=/dashboard/settings"
              className="inline-block rounded-lg bg-soleur-accent-gold-fill px-4 py-2 text-sm font-medium text-soleur-text-on-accent transition-colors hover:opacity-90"
            >
              Set Up Project
            </NavLink>
          </div>
        )}

        {repoStatus === "ready" && needsReconnect && (
          <ReconnectNotice
            variant="card"
            onReconnected={() => router.refresh()}
          />
        )}

        {repoStatus === "ready" && repoUrl && !needsReconnect && (
          <div className="space-y-4">
            <div className="space-y-1">
              <div className="flex items-center gap-2">
                <p className="text-sm font-medium text-soleur-text-primary">
                  {extractRepoName(repoUrl)}
                </p>
                {showNotEligible ? (
                  <span className="rounded-full bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-900 dark:bg-amber-900/50 dark:text-amber-400">
                    Not enabled
                  </span>
                ) : (
                  <span className="rounded-full bg-green-900/50 px-2 py-0.5 text-xs font-medium text-green-400">
                    Connected
                  </span>
                )}
              </div>
              {/* V2/W5: only the session-start pull stamps this column, so the line says where the update came from. */}
              {repoLastSyncedAt && (
                <p className="text-sm text-soleur-text-secondary">
                  {`Updated from GitHub: ${new Date(repoLastSyncedAt).toLocaleDateString()}`}
                </p>
              )}
            </div>
            {showNotEligible && (
              <ReconnectNotice variant="card" mode="not-eligible" />
            )}
            {heldText && <HeldFilesNotice text={heldText} />}
            <DisconnectRepoDialog
              repoName={extractRepoName(repoUrl)}
              // V8: the same count as the notice; an unknown role gets no publish instruction (V10: the steps are not shown).
              heldFiles={heldFiles}
              heldRoute={audience === "owner" ? heldRoute : "unknown"}
            />
          </div>
        )}

        {repoStatus === "error" && (
          <RepoErrorRecovery repoUrl={repoUrl} />
        )}

        {repoStatus === "cloning" && (
          <div className="flex items-center gap-2">
            <div className="h-4 w-4 animate-spin rounded-full border-2 border-soleur-border-default border-t-soleur-text-primary" />
            <p className="text-sm text-soleur-text-secondary">Setting up your project...</p>
          </div>
        )}
      </div>
    </section>
  );
}

/**
 * FIX 1b — the recovery affordance for a broken (`error`) checkout. This is the
 * state that actually renders for a broken workspace (`ReconnectNotice` only
 * mounts for `ready`). The button does what the error copy promises: re-verify
 * the GitHub App, then re-trigger the canonical `POST /api/repo/setup`
 * (wipe-and-reclone) for the connected repo and poll status to terminal —
 * rather than only bouncing the user to `/connect-repo`.
 *
 * On a terminal background-clone failure (`resetupError`) it surfaces an
 * actionable terminal state with a `/connect-repo` escape hatch, so the user is
 * never stuck on a spinner-forever (only the connect-repo page polls otherwise).
 * A `repo_access_denied` refusal (`resetupError === "access_denied"`) shows the
 * refusal, keeps Reconnect (the refusal may be a transient GitHub fault) and
 * relabels the escape hatch.
 */
function RepoErrorRecovery({ repoUrl }: { repoUrl: string | null }) {
  const router = useRouter();
  const { reconnect, isPending, resetupError } = useReconnect(
    () => router.refresh(),
    { repoUrl, repoStatus: "error" },
  );

  // Setup refused this account on this repository. The refusal is uniform, so
  // it may be a transient GitHub fault: Reconnect stays, next to choosing
  // another repository.
  const accessDenied = resetupError === "access_denied";

  return (
    <div>
      <p className="mb-4 text-sm text-red-400">
        {accessDenied
          ? "Soleur couldn't confirm that your GitHub account can make changes to this repository. Choose a different repository, or ask the repository's owner to give your GitHub account the Write role. If your account already has that access, GitHub may have been briefly unavailable: try Reconnect again in a moment."
          : resetupError
            ? "We couldn't finish setting up your project. Try reconnecting, or re-select the repository."
            : "Something went wrong during project setup."}
      </p>
      <div className="flex flex-wrap items-center gap-3">
        {repoUrl ? (
          <Button
            variant="danger"
            type="button"
            onClick={reconnect}
            disabled={isPending}
            loading={isPending}
            loadingLabel="Reconnecting"
          >
            Reconnect
          </Button>
        ) : null}
        <NavLink
          href="/connect-repo?return_to=/dashboard/settings"
          className="inline-block rounded-lg border border-red-800 bg-red-950/50 px-4 py-2 text-sm font-medium text-red-400 transition-colors hover:bg-red-900/50 hover:text-red-300"
        >
          {accessDenied ? "Choose a different repository" : "Retry Setup"}
        </NavLink>
      </div>
    </div>
  );
}
