import { RepoNotReadyError } from "./repo-readiness";
import { WorkspaceNotReadyError } from "./workspace-not-ready";
import { resolveActiveWorkspaceRepoMeta } from "./workspace-resolver";
import { assertCustomerInstallationBound } from "./github/customer-bindings";
import {
  INSTALLATION_NOT_BOUND_SESSION_MESSAGE,
  isInstallationNotBoundError,
} from "./github/installation-errors";

/**
 * Session-boundary refusal for a repository whose stored customer-App
 * installation is not in the committed binding set.
 *
 * This is deliberately a RepoNotReadyError subclass: the existing interactive
 * dispatch boundaries already emit RepoNotReadyError's honest client copy and
 * suppress the generic incident mirror. `reason` is distinct from the base
 * class's cloning/error `code` because this refusal has its own stable reason.
 */
export class InstallationNotBoundSessionError extends RepoNotReadyError {
  readonly reason = "installation_not_bound" as const;

  constructor() {
    super("error", INSTALLATION_NOT_BOUND_SESSION_MESSAGE);
    this.name = "InstallationNotBoundSessionError";
  }
}

/** Narrow a caught refusal without relying on a mocked module identity. */
export function isInstallationNotBoundSessionError(
  err: unknown,
): err is InstallationNotBoundSessionError {
  if (err instanceof InstallationNotBoundSessionError) return true;
  return (
    typeof err === "object" &&
    err !== null &&
    "name" in err &&
    err.name === "InstallationNotBoundSessionError" &&
    "reason" in err &&
    err.reason === "installation_not_bound"
  );
}

export type WorkspaceBindingMetadata =
  | { repoUrl: string | null; installationId: number | null }
  | { repoUrl: string | null; githubInstallationId: number | null }
  | { repo_url: string | null; github_installation_id: number | null };

function metadataValues(workspace: WorkspaceBindingMetadata): {
  repoUrl: string | null;
  installationId: number | null;
} {
  const repoUrl = "repoUrl" in workspace ? workspace.repoUrl : workspace.repo_url;
  const installationId =
    "installationId" in workspace
      ? workspace.installationId
      : "githubInstallationId" in workspace
        ? workspace.githubInstallationId
        : workspace.github_installation_id;
  return { repoUrl: repoUrl ?? null, installationId: installationId ?? null };
}

/**
 * Assert the STORED installation binding for one repo metadata snapshot.
 * No effective-installation selection belongs here: promotion/self-heal must
 * never launder an unbound stored credential into an admitted session.
 */
export async function assertWorkspaceBound(
  workspace: WorkspaceBindingMetadata,
): Promise<void> {
  const { repoUrl, installationId } = metadataValues(workspace);
  if (repoUrl === null) return;
  if (installationId === null) throw new InstallationNotBoundSessionError();

  try {
    await assertCustomerInstallationBound(installationId);
  } catch (err) {
    if (isInstallationNotBoundError(err)) {
      throw new InstallationNotBoundSessionError();
    }
    throw err;
  }
}

type WorkspaceClient = Parameters<typeof resolveActiveWorkspaceRepoMeta>[1];

/**
 * Interactive-session form of the gate. The ACTIVE workspace is resolved by
 * the existing membership-checked metadata resolver, never inferred from a
 * conversation's possibly stale workspace_id.
 *
 * 404 = no repo (the gate no-ops), 400 = repo without a stored installation
 * (typed refusal), 503 = metadata unavailable (fail closed as db-error).
 */
export async function assertActiveWorkspaceBound(
  userId: string,
  supabase: WorkspaceClient,
  preResolvedActiveWorkspaceId?: string,
): Promise<void> {
  const meta = await resolveActiveWorkspaceRepoMeta(
    userId,
    supabase,
    preResolvedActiveWorkspaceId,
  );
  if (!meta.ok) {
    if (meta.status === 404) return;
    if (meta.status === 400) throw new InstallationNotBoundSessionError();
    throw new WorkspaceNotReadyError({ kind: "db-error" });
  }

  await assertWorkspaceBound({
    repoUrl: meta.repoUrl,
    installationId: meta.githubInstallationId,
  });
}
