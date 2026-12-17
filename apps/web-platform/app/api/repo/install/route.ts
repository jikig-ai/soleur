import { NextResponse } from "next/server";
import { createClient, createServiceClient } from "@/lib/supabase/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { verifyInstallationOwnership } from "@/server/github-app";
import { resolveGithubLogin } from "@/server/github-login";
import { resolveActiveWorkspace } from "@/server/workspace-resolver";
import { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror";
import { verifiedUserId } from "@/server/request-auth";
import logger from "@/server/logger";

/**
 * POST /api/repo/install
 *
 * Stores the GitHub App installation ID on the user record after
 * the user completes the GitHub App installation flow.
 * Verifies the authenticated user owns the installation before storing.
 *
 * Body: { installationId: number }
 */
export async function POST(request: Request) {
  const { valid, origin } = validateOrigin(request);
  if (!valid) return rejectCsrf("api/repo/install", origin);

  const supabase = await createClient();
  const userId = await verifiedUserId(request);

  if (!userId) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const body = await request.json().catch(() => null);
  if (
    !body?.installationId ||
    typeof body.installationId !== "number" ||
    !Number.isInteger(body.installationId) ||
    body.installationId <= 0
  ) {
    return NextResponse.json(
      { error: "Missing or invalid installationId" },
      { status: 400 },
    );
  }

  // SECURITY: an installation is stored only after it is verified as owned by
  // the caller's GitHub login. The login comes from `resolveGithubLogin`: the
  // provider-controlled GitHub identity (GoTrue admin API), else the stored
  // `users.github_username`, which only the server-side GitHub OAuth callback
  // writes (RLS forbids client updates, mig 016/176). `user_metadata` is
  // user-mutable and never trusted. A caller with no verified login is refused
  // before any GitHub call or write: the existence of an installation proves
  // nothing about who owns it.
  const serviceClient = createServiceClient();
  let githubLogin: string | null;
  try {
    const { data: userRow } = await serviceClient
      .from("users")
      .select("github_username")
      .eq("id", userId)
      .single();
    githubLogin = await resolveGithubLogin(
      serviceClient,
      userId,
      userRow?.github_username,
    );
  } catch (err) {
    logger.error(
      { err, userId },
      "GitHub login resolution threw — check SUPABASE_SERVICE_ROLE_KEY and server connectivity",
    );
    return NextResponse.json(
      { error: "Failed to resolve GitHub identity" },
      { status: 500 },
    );
  }

  if (!githubLogin) {
    logger.warn(
      { userId, installationId: body.installationId },
      "Installation registration refused: no verified GitHub identity",
    );
    return NextResponse.json(
      {
        error: "Connect your GitHub account before connecting a repository.",
        code: "github_identity_required",
      },
      { status: 403 },
    );
  }

  const verification = await verifyInstallationOwnership(
    body.installationId,
    githubLogin,
  );

  if (!verification.verified) {
    logger.warn(
      { userId, installationId: body.installationId, error: verification.error },
      "Installation ownership verification failed",
    );
    return NextResponse.json(
      { error: verification.error },
      { status: verification.status ?? 403 },
    );
  }

  // ADR-044 PR-2: the installation grant lands AUTHORITATIVELY on the active
  // `workspaces` row (was the `users` row). Resolve the target id server-side via
  // the membership-verified resolver (IDOR-safe; fail-closed 503 on db-error,
  // never write a credential into the caller's solo workspace under a team claim).
  const activeResolution = await resolveActiveWorkspace(userId, supabase);
  if (!activeResolution.ok) {
    return NextResponse.json(
      { error: "Could not resolve your active workspace. Please retry." },
      { status: 503 },
    );
  }
  const activeWorkspaceId = activeResolution.workspaceId;

  // Owner-gate (confused-deputy parity with setup/disconnect): a credential write
  // to a team workspace must be owner-only — a non-owner member must not overwrite
  // the team's installation grant with their own. No-op for solo (a solo user owns
  // workspace_id=userId).
  const ownerRes = await supabase.rpc("is_workspace_owner", {
    p_workspace_id: activeWorkspaceId,
    p_user_id: userId,
  });
  if (ownerRes.error) {
    logger.error(
      { err: ownerRes.error, userId, workspaceId: activeWorkspaceId },
      "is_workspace_owner check failed during install",
    );
    return NextResponse.json(
      { error: "Failed to store installation ID" },
      { status: 500 },
    );
  }
  if (ownerRes.data !== true) {
    return NextResponse.json(
      { error: "Only the workspace owner can connect the GitHub App to this workspace." },
      { status: 403 },
    );
  }

  // Fail-closed: a silently-failed credential write (db error OR 0-row no-op) would
  // leave the workspaces-only credential read (resolve_workspace_installation_id)
  // unable to see the install — surface a 500 so the (idempotent) install retries.
  try {
    await writeRepoColsToWorkspace(
      serviceClient,
      activeWorkspaceId,
      { github_installation_id: body.installationId },
      { throwOnError: true },
    );
  } catch (writeErr) {
    logger.error(
      { err: writeErr, userId, workspaceId: activeWorkspaceId },
      "Failed to store installation ID on the active workspace",
    );
    return NextResponse.json(
      { error: "Failed to store installation ID" },
      { status: 500 },
    );
  }

  return NextResponse.json({ ok: true });
}
