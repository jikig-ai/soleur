import { NavLink } from "@/components/ui/nav-link";
import { KeyRotationForm } from "./key-rotation-form";
import { DeleteAccountDialog } from "./delete-account-dialog";
import { ProjectSetupCard, type RepoStatus } from "./project-setup-card";
import { RenameWorkspaceAction } from "./rename-workspace-action";
import { WorkspaceLogoSettings } from "./workspace-logo-settings";
import { KeyboardShortcutsToggle } from "./keyboard-shortcuts-toggle";
import type { WorkspaceIdentity } from "@/server/workspace-identity-resolver";
import { AgentEngineSettings } from "./agent-engine-settings";
import { describeCredentialBasis } from "@/lib/credential-basis";
import type { HeldRouteState } from "@/lib/kb-sync-held-copy";

interface SettingsContentProps {
  userEmail: string;
  hasApiKey: boolean;
  apiKeyProvider: string | null;
  apiKeyLastValidated: string | null;
  repoUrl: string | null;
  repoStatus: RepoStatus;
  repoLastSyncedAt: string | null;
  needsReconnect: boolean;
  /** #14429 — `ready` workspace whose stored customer installation is unbound. */
  connectionNotEligible?: boolean;
  /**
   * feat-operator-cc-oauth — operator+kill-switch gated; surfaces the
   * subscription-token toggle in the key form. Default false (non-operator).
   */
  canUseOauthCredential?: boolean;
  /**
   * #11524 — an `anthropic_oauth` row is stored (any validity). Drives the
   * status lines and the Remove control, independent of
   * `canUseOauthCredential`.
   */
  hasOauthToken?: boolean;
  /** #11524 — the stored token is what conversations use now (flag on AND valid). */
  oauthInEffect?: boolean;
  /** #11524 — the stored row's `updated_at` (ISO), for `saved <date>`. */
  oauthTokenSavedAt?: string | null;
  /**
   * #4916 follow-up: workspace-identity controls (logo + rename) relocated here
   * from the flag-gated Team page so they are reachable for all users. Absent →
   * the controls don't render (e.g. an unresolvable workspace).
   */
  workspaceIdentity?: WorkspaceIdentity | null;
  /** #12714 — `workspaces.kb_sync_held_files` (display-only; null = nothing shown). */
  heldFiles?: number | null;
  /** #12714 — the viewer's publish-route predicate result; omitted = "unknown" (transient copy). */
  heldRoute?: HeldRouteState;
}

function formatDate(iso: string): string {
  // UTC-pinned so the rendered date does not depend on the server process's
  // timezone (this module is server-rendered only; it has no "use client").
  return new Date(iso).toLocaleDateString("en-US", {
    timeZone: "UTC",
    month: "short",
    day: "numeric",
    year: "numeric",
  });
}

export function SettingsContent({
  userEmail,
  hasApiKey,
  apiKeyProvider,
  apiKeyLastValidated,
  repoUrl,
  repoStatus,
  repoLastSyncedAt,
  needsReconnect,
  connectionNotEligible = false,
  canUseOauthCredential = false,
  hasOauthToken = false,
  oauthInEffect = false,
  oauthTokenSavedAt = null,
  workspaceIdentity = null,
  heldFiles = null,
  heldRoute = "unknown",
}: SettingsContentProps) {
  // Computed ONCE and passed to KeyRotationForm (null iff no token stored), so
  // the status line and the remove-token confirm dialog cannot disagree.
  const basis = describeCredentialBasis({
    hasOauthToken,
    oauthInEffect,
    hasApiKey,
  });

  return (
    <div className="space-y-10">
      <h1 className="mb-8 text-2xl font-semibold text-soleur-text-primary">Settings</h1>

      {/* Workspace Section — identity (name + logo). Relocated from Team so it is
          reachable regardless of the team-invite flag (#4916). */}
      {workspaceIdentity && (
        <section>
          <h2 className="mb-4 text-lg font-semibold text-soleur-text-primary">Workspace</h2>
          {workspaceIdentity.organizationId && workspaceIdentity.canRename && (
            <RenameWorkspaceAction
              organizationId={workspaceIdentity.organizationId}
              organizationName={workspaceIdentity.organizationName}
              isOwner={workspaceIdentity.isOwner}
            />
          )}
          <WorkspaceLogoSettings
            workspaceId={workspaceIdentity.workspaceId}
            workspaceName={workspaceIdentity.organizationName ?? ""}
            isOwner={workspaceIdentity.isOwner}
            initialHasLogo={workspaceIdentity.hasLogo}
          />
        </section>
      )}

      <AgentEngineSettings isOwner={workspaceIdentity?.isOwner ?? true} />

      {/* Account Section */}
      <section>
        <h2 className="mb-4 text-lg font-semibold text-soleur-text-primary">Account</h2>
        <div className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/50 p-6">
          <div className="space-y-1">
            <p className="text-sm text-soleur-text-secondary">Email</p>
            <p className="text-sm font-medium text-soleur-text-primary">{userEmail}</p>
          </div>
        </div>
      </section>

      {/* Project Section */}
      <ProjectSetupCard
        repoUrl={repoUrl}
        repoStatus={repoStatus}
        repoLastSyncedAt={repoLastSyncedAt}
        needsReconnect={needsReconnect}
        connectionNotEligible={connectionNotEligible}
        // ADR-044 PR-1 (FR3): members of a team workspace see the read-only
        // connection summary (no connect/disconnect). Solo users (no identity,
        // or owner of their own workspace) keep the full controls.
        isOwner={workspaceIdentity?.isOwner ?? true}
        ownerLabel={workspaceIdentity?.organizationName ?? null}
        heldFiles={heldFiles}
        heldRoute={heldRoute}
        // #12704 V10: the held notice's audience is "unknown" when the identity did not resolve or the owner check failed;
        // the controls keep their own rule (out of scope, V10): `isOwner ?? true` applies only when the identity is null; a
        // failed owner check resolves `isOwner` false (fail closed, workspace-identity-resolver), so an Owner whose check
        // failed sees the read-only card. Never the notice's rule.
        heldAudience={
          !workspaceIdentity || workspaceIdentity.ownerCheck === "unknown"
            ? "unknown"
            : workspaceIdentity.ownerCheck === "owner"
              ? "owner"
              : "member"
        }
      />

      {/* API Key Section */}
      <section>
        <h2 className="mb-4 text-lg font-semibold text-soleur-text-primary">API Key</h2>
        <div className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/50 p-6">
          {/* Key status */}
          <div className="mb-6">
            {hasApiKey ? (
              <div className="space-y-1">
                <p className="text-sm text-soleur-text-secondary">
                  Provider:{" "}
                  <span className="font-medium text-soleur-text-primary capitalize">
                    {apiKeyProvider}
                  </span>
                </p>
                {apiKeyLastValidated && (
                  <p className="text-sm text-soleur-text-secondary">
                    Last validated:{" "}
                    {formatDate(apiKeyLastValidated)}
                  </p>
                )}
              </div>
            ) : (
              <p className="text-sm text-soleur-text-secondary">No key configured</p>
            )}
            {basis && (
              <div className="mt-1 space-y-1">
                <p className="text-sm text-soleur-text-secondary">
                  Subscription token: saved
                  {oauthTokenSavedAt
                    ? ` ${formatDate(oauthTokenSavedAt)}`
                    : ""}
                </p>
                <p className="text-sm text-soleur-text-secondary">
                  Conversations use: {basis.conversationsUse}
                </p>
              </div>
            )}
          </div>

          <KeyRotationForm
            hasExistingKey={hasApiKey}
            canUseOauthCredential={canUseOauthCredential}
            basis={basis}
          />
        </div>
      </section>

      {/* Preferences Section — device-local UI prefs. Self-gates on the
          command-palette flag: renders the whole section (heading + card) only
          when the flag is on, so an off flag leaves no empty card. */}
      <KeyboardShortcutsToggle />

      {/* Privacy Section */}
      <section>
        <h2 className="mb-4 text-lg font-semibold text-soleur-text-primary">
          Privacy
        </h2>
        <div className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/50 p-6">
          <p className="mb-4 text-sm text-soleur-text-secondary">
            Request a copy of your data, view your export history, or contact
            legal@jikigai.com for manual fulfilment of GDPR rights.
          </p>
          <NavLink
            href="/dashboard/settings/privacy"
            className="inline-block rounded-lg border border-soleur-border-default bg-soleur-bg-surface-1 px-4 py-2 text-sm font-medium text-soleur-text-primary transition-colors hover:bg-soleur-bg-surface-2"
          >
            Manage privacy
          </NavLink>
        </div>
      </section>

      {/* Danger Zone Section */}
      <section>
        <h2 className="mb-4 text-lg font-semibold text-red-400">Danger Zone</h2>
        <div className="rounded-xl border border-red-900/30 bg-soleur-bg-surface-1/50 p-6">
          <p className="mb-4 text-sm text-soleur-text-secondary">
            Permanently delete your account and all associated data. This action
            is irreversible and complies with GDPR Article 17 (Right to Erasure).
          </p>
          <DeleteAccountDialog userEmail={userEmail} />
        </div>
      </section>
    </div>
  );
}
