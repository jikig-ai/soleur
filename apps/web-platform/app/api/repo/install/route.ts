import { NextResponse } from "next/server";
import { createClient, createServiceClient } from "@/lib/supabase/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { verifyInstallationOwnership } from "@/server/github-app";
import { resolveGithubLoginForUser } from "@/server/github-login";
import { resolveActiveWorkspace } from "@/server/workspace-resolver";
import { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror";
import { verifiedUserId } from "@/server/request-auth";
import { GITHUB_IDENTITY_REQUIRED_CODE } from "@/lib/repo-connect-codes";
import { isInstallationNotBoundError } from "@/server/github/installation-errors";
import {
  REPO_ACCESS_CHECK_DEADLINE_MS,
  REPO_ACCESS_RETRY_AFTER_SECONDS,
  customerBindingErrorCode,
  decideInstallationWriteForWorkspace,
  installationNotBoundRefusal,
  logRepoConnectRefusal,
  recordRepoConnectRefusal,
  repoAccessCheckUnavailable,
  repoBindRateLimited,
  repoBindRateLimitResponse,
  repoRefusalRateLimited,
  repoRefusalRateLimitResponse,
} from "@/server/repo-connect-responses";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import logger from "@/server/logger";

/**
 * POST /api/repo/install
 *
 * Stores the GitHub App installation ID on the active workspace after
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
  if (repoBindRateLimited("install", userId)) {
    return repoBindRateLimitResponse();
  }
  if (repoRefusalRateLimited("install", userId)) {
    return repoRefusalRateLimitResponse(userId);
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

  // SECURITY: store an installation only after verifying it is owned by the
  // caller's GitHub login (provider identity, else the OAuth-callback-written
  // `users.github_username`; never `user_metadata`). No login -> refuse before
  // any GitHub call or write: an installation existing proves nothing about who
  // owns it.
  const serviceClient = createServiceClient();
  const resolution = await resolveGithubLoginForUser(
    serviceClient,
    userId,
    "repo-install",
  );
  if (!resolution.ok) {
    // Fail closed AND loud (mirrored to Sentry by the helper): a degraded
    // users or identity read must not masquerade as "no GitHub identity".
    return NextResponse.json(
      { error: "Failed to resolve GitHub identity" },
      { status: 500 },
    );
  }
  const githubLogin = resolution.login;

  if (!githubLogin) {
    logger.warn(
      { userId, installationId: body.installationId },
      "Installation registration refused: no verified GitHub identity",
    );
    return NextResponse.json(
      {
        error: "Connect your GitHub account before connecting a repository.",
        code: GITHUB_IDENTITY_REQUIRED_CODE,
      },
      { status: 403 },
    );
  }

  if (await customerBindingErrorCode(body.installationId)) {
    recordRepoConnectRefusal(userId);
    return installationNotBoundRefusal();
  }

  // One request-level deadline shared across verification and binding check (#14374).
  const deadline = AbortSignal.timeout(REPO_ACCESS_CHECK_DEADLINE_MS);
  const verification = await verifyInstallationOwnership(
    "customer",
    body.installationId,
    githubLogin,
    deadline,
  );

  if (!verification.verified) {
    logger.warn(
      {
        userIdHash: hashUserIdValue(userId),
        installationId: body.installationId,
        status: verification.status,
      },
      "Installation ownership verification failed",
    );
    if (verification.status === 403) {
      recordRepoConnectRefusal(userId);
      return installationNotBoundRefusal();
    }
    // CTO T1 + CPO Condition 4: keep 502 with Retry-After on upstream verification
    // faults so bound customers never see Beta-ineligibility UI during outages.
    return NextResponse.json(
      { error: verification.error },
      {
        status: verification.status,
        headers: { "Retry-After": REPO_ACCESS_RETRY_AFTER_SECONDS },
      },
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

  // G1: on a workspace that already has a repository, writing the installation
  // id completes a binding, so it passes the same binding authority as the
  // setup route — `owned` with this very id, written only while repo_url is
  // unchanged. Any other answer writes nothing: the connect page then goes to
  // setup, which binds or explains the refusal. An inconclusive answer is a
  // retryable 503. A workspace with no repository keeps today's write.
  const decision = await decideInstallationWriteForWorkspace({
    service: serviceClient,
    workspaceId: activeWorkspaceId,
    userId,
    candidateInstallationId: body.installationId,
    feature: "repo-install",
    identity: resolution,
    signal: deadline,
  });
  // Every write is conditional on the repo_url the decision was made against:
  // `null` for no-repo, so a setup that binds a repo in between is not
  // completed with an installation the authority never checked.
  let match: { repo_url: string | null };
  switch (decision.kind) {
    case "no-repo":
      match = { repo_url: null };
      break;
    case "write":
      match = { repo_url: decision.repoUrl };
      break;
    case "refuse":
      logRepoConnectRefusal({ route: "install", outcome: decision.outcome, userId });
      if (
        decision.outcome === "installation-not-bound" ||
        decision.outcome === "no-write" ||
        decision.outcome === "not-visible" ||
        decision.outcome === "other-installation"
      ) {
        recordRepoConnectRefusal(userId);
        return installationNotBoundRefusal();
      }
      return NextResponse.json({ ok: true });
    case "indeterminate":
      return repoAccessCheckUnavailable("install", decision.stage);
    default: {
      const unreachable: never = decision;
      return unreachable;
    }
  }

  // Fail-closed: a silently-failed credential write (db error OR 0-row no-op —
  // including a repo_url changed since the check) would leave the
  // workspaces-only credential read (resolve_workspace_installation_id) unable
  // to see the install — surface a 500 so the (idempotent) install retries.
  try {
    await writeRepoColsToWorkspace(
      serviceClient,
      activeWorkspaceId,
      { github_installation_id: body.installationId },
      { throwOnError: true, match },
    );
  } catch (writeErr) {
    if (isInstallationNotBoundError(writeErr)) {
      recordRepoConnectRefusal(userId);
      return installationNotBoundRefusal();
    }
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
