import { NextResponse } from "next/server";
import * as Sentry from "@sentry/nextjs";
import { createClient, createServiceClient } from "@/lib/supabase/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { SlidingWindowCounter } from "@/server/rate-limiter";
import { deleteWorkspace } from "@/server/workspace";
import { resolveActiveWorkspace } from "@/server/workspace-resolver";
import {
  abortAllSessionsForWorkspace,
  drainBeforeReap,
  waitForWorkspaceSessionsToDeregister,
} from "@/server/agent-session-registry";
import { hashUserId } from "@/server/observability";
import {
  WORKSPACE_TREE_ERASURE_OP,
  WorkspaceReapError,
  type ReapFailure,
} from "@/server/workspace-reap-error";
import { verifiedUserId } from "@/server/request-auth";
import logger from "@/server/logger";

const disconnectLimiter = new SlidingWindowCounter({
  windowMs: 60_000,
  maxRequests: 1,
});

/**
 * DELETE /api/repo/disconnect
 *
 * Clears all repo-related fields on the user record and deletes the
 * workspace directory on disk. Workspace cleanup is best-effort —
 * the user is disconnected even if disk cleanup fails.
 */
export async function DELETE(request: Request) {
  const { valid, origin } = validateOrigin(request);
  if (!valid) return rejectCsrf("api/repo/disconnect", origin);

  const supabase = await createClient();
  const userId = await verifiedUserId(request);

  if (!userId) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  if (!disconnectLimiter.isAllowed(userId)) {
    return NextResponse.json(
      { error: "Too many requests. Please wait before trying again." },
      { status: 429 },
    );
  }

  // ADR-044 PR-2 team write-cutover (#5462): resolve the target workspace id
  // server-side via the MEMBERSHIP-VERIFIED resolver (IDOR-safe — session claim,
  // never request input). At this destructive boundary a db-error must FAIL-CLOSED
  // (503), never silently disconnect the caller's solo workspace under a team
  // claim. A removed/non-member of a stale team claim is reset to their OWN solo
  // id (`resetFromClaim`) — so a removed member disconnecting tears down their OWN
  // repo, never the team's.
  const activeResolution = await resolveActiveWorkspace(userId, supabase);
  if (!activeResolution.ok) {
    return NextResponse.json(
      { error: "Could not resolve your active workspace. Please retry." },
      { status: 503 },
    );
  }
  const activeWorkspaceId = activeResolution.workspaceId;
  if (activeResolution.resetFromClaim) {
    logger.info(
      { userId, staleClaim: activeResolution.resetFromClaim },
      "repo disconnect: stale team claim reset to caller's solo workspace",
    );
  }

  // ADR-044 owner-gate (confused-deputy): only the OWNER of the workspace this
  // handler mutates may disconnect it. `p_workspace_id` MUST equal the id the
  // handler actually mutates — now the RESOLVED active id (team or solo). A
  // non-owner member disconnecting a team workspace gets 403; a solo user owns
  // workspace_id=userId so it stays a no-op for solo. `is_workspace_owner` is
  // SECURITY DEFINER (mig 098), GRANT authenticated.
  const ownerRes = await supabase.rpc("is_workspace_owner", {
    p_workspace_id: activeWorkspaceId,
    p_user_id: userId,
  });
  if (ownerRes.error) {
    logger.error(
      { err: ownerRes.error, userId },
      "is_workspace_owner check failed during disconnect",
    );
    return NextResponse.json(
      { error: "Failed to disconnect repository" },
      { status: 500 },
    );
  }
  if (ownerRes.data !== true) {
    return NextResponse.json(
      { error: "Only the workspace owner can disconnect the repository." },
      { status: 403 },
    );
  }

  const serviceClient = createServiceClient();

  // Reject disconnect while clone is in progress — the background
  // provisionWorkspaceWithRepo would overwrite cleared fields on completion.
  // ADR-044 PR-2: read `repo_status` from the ACTIVE WORKSPACE (was the caller's
  // `users` row). For a team disconnect, the disconnecter's personal row is not
  // cloning even when the SHARED team clone is in flight — reading `users` would
  // let the teardown delete a workspace whose clone is mid-write.
  const { data: currentWorkspace, error: fetchError } = await serviceClient
    .from("workspaces")
    .select("repo_status")
    .eq("id", activeWorkspaceId)
    .single();

  if (fetchError) {
    logger.error(
      { err: fetchError, userId, workspaceId: activeWorkspaceId },
      "Failed to fetch workspace record for disconnect",
    );
    return NextResponse.json(
      { error: "Failed to disconnect repository" },
      { status: 500 },
    );
  }

  if (currentWorkspace?.repo_status === "cloning") {
    return NextResponse.json(
      { error: "Cannot disconnect while repository setup is in progress. Please wait for cloning to complete." },
      { status: 409 },
    );
  }

  // ADR-044 PR-2: clear the repo-connection columns AUTHORITATIVELY on the active
  // `workspaces` row (was the `users` row). Fail CLOSED: the read path is
  // workspaces-only, so a silently-failed clear (db error OR 0-row no-op) would
  // leave the credential (github_installation_id) + repo_url live — the user
  // appears connected and the agent could still act under the revoked GitHub
  // grant. The helper throws on either failure so we surface a 500 and the
  // (idempotent) disconnect is retried.
  const { writeRepoColsToWorkspace, clearKbSyncHeldCols } = await import(
    "@/server/workspace-repo-mirror"
  );
  try {
    await writeRepoColsToWorkspace(
      serviceClient,
      activeWorkspaceId,
      {
        github_installation_id: null,
        repo_url: null,
        repo_status: "not_connected",
        repo_last_synced_at: null,
        repo_error: null,
      },
      { throwOnError: true },
    );
  } catch (clearErr) {
    logger.error(
      { err: clearErr, userId, workspaceId: activeWorkspaceId },
      "Failed to clear repo fields on the active workspace (credential may persist on the read path)",
    );
    return NextResponse.json(
      { error: "Failed to disconnect repository" },
      { status: 500 },
    );
  }

  // The provisioning/readiness columns (`workspace_status`, `health_snapshot`)
  // are NOT relocated by ADR-044 — reset them on the caller's `users` row only for
  // a SOLO disconnect. For a team disconnect, resetting the (owner) caller's
  // `users.workspace_status` would corrupt their PERSONAL solo readiness AND any
  // other team they own (the readiness gate reads the org owner's row).
  // `workspace_path` is intentionally NOT cleared — access is gated by
  // `workspace_status`, not an empty path, and writing it trips the
  // zero-`users.*`-write exit criterion.
  if (activeWorkspaceId === userId) {
    const { error: readinessError } = await serviceClient
      .from("users")
      .update({ health_snapshot: null, workspace_status: "provisioning" })
      .eq("id", userId);
    if (readinessError) {
      logger.error(
        { err: readinessError, userId },
        "Failed to reset solo readiness during disconnect (non-fatal — repo already cleared)",
      );
    }
  }

  // P0-6: a team workspace dir is SHARED across members. Abort EVERY live session
  // bound to this workspace (all members, not just the disconnecter) BEFORE the
  // `rm` so no agent is mid-write when the shared clone disappears (otherwise it
  // gets ENOENT mid-operation). Owner-only disconnect, so tearing down the shared
  // clone for everyone is intended. No-op when no session is bound (e.g. solo).
  try {
    abortAllSessionsForWorkspace(activeWorkspaceId, "repo_disconnected");
  } catch (abortErr) {
    logger.warn(
      { err: abortErr, userId, workspaceId: activeWorkspaceId },
      "Failed to abort live member sessions before workspace teardown (best-effort)",
    );
  }

  // Abort only SIGNALS: wait (bounded) for the aborted sessions to deregister before the reap.
  const workspaceIdHash = hashUserId(activeWorkspaceId);
  await drainBeforeReap(() => waitForWorkspaceSessionsToDeregister(activeWorkspaceId), logger, {
    workspaceIdHash,
  });

  // #12714 (D29(1), D33(2), D39(f), D42): the held-files columns describe this connection, so they must not reappear
  // after a reconnect. Cleared AFTER the drain (history H2: a sync that already read its installation could otherwise
  // write a count back after an earlier clear; `repo_status = 'not_connected'` above already makes any later held
  // write a no-op) and BEFORE the reap. A SEPARATE best-effort UPDATE: it never throws, and a failure (a missing
  // column) sends one debounced mirror and leaves this route's status and response unchanged.
  await clearKbSyncHeldCols(serviceClient, activeWorkspaceId);

  // Best-effort workspace cleanup — deleteWorkspace derives the paths from every
  // tenant root + the workspace identifier and handles non-existent directories.
  // Tears down `/workspaces/<activeWorkspaceId>` AND the live clone under
  // `WORKTREE_ROOT/<activeWorkspaceId>` (team or solo; #8211).
  try {
    await deleteWorkspace(activeWorkspaceId);
  } catch (err) {
    // Hashed ids and path-free failure summaries only: a raw error from rm/unlink/lstat
    // embeds `<root>/<workspace uuid>`, and WorkspaceReapError carries none of that.
    const failures: readonly ReapFailure[] = err instanceof WorkspaceReapError ? err.failures : [];
    logger.warn(
      { err, userIdHash: hashUserId(userId), workspaceIdHash },
      "Workspace cleanup failed during disconnect (best-effort)",
    );
    Sentry.captureException(err, {
      // Same op as the account-delete leg: the sibling alert pages on the op, whatever the feature.
      tags: { feature: "repo-disconnect", op: WORKSPACE_TREE_ERASURE_OP },
      extra: { workspaceIdHash, failures },
    });
  }

  return NextResponse.json({ ok: true });
}
