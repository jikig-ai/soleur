import { NextResponse } from "next/server";
import { createClient, createServiceClient } from "@/lib/supabase/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import {
  findInstallationForLogin,
  listInstallationRepos,
  verifyInstallationOwnership,
  type Repo,
} from "@/server/github-app";
import { resolveReachableInstallationIds } from "@/server/reachable-installations";
import { filterBoundInstallationIds } from "@/server/github/customer-bindings";
import { isInstallationNotBoundError } from "@/server/github/installation-errors";
import { INSTALLATION_NOT_BOUND_CODE } from "@/lib/repo-connect-codes";
import { resolveGithubLogin } from "@/server/github-login";
import { resolveInstallationIdForWorkspace } from "@/server/resolve-installation-id-for-workspace";
import { resolveActiveWorkspace } from "@/server/workspace-resolver";
import { verifiedUserId } from "@/server/request-auth";
import {
  customerBindingErrorCode,
  decideInstallationWriteForWorkspace,
  logRepoConnectRefusal,
  repoBindRateLimited,
  repoBindRateLimitResponse,
  reportRepoAccessIndeterminate,
} from "@/server/repo-connect-responses";
import { reportSilentFallback } from "@/server/observability";
import logger from "@/server/logger";

/**
 * Aggregate repos across a set of installs, de-duped on fullName. A per-install
 * failure is logged and skipped (a stale/revoked sibling install must not fail
 * the whole list).
 */
async function aggregateReposForInstalls(
  installationIds: number[],
  userId: string,
): Promise<Repo[]> {
  const seen = new Set<string>();
  const repos: Repo[] = [];
  for (const id of installationIds) {
    try {
      const installRepos = await listInstallationRepos("customer", id);
      for (const r of installRepos) {
        if (!seen.has(r.fullName)) {
          seen.add(r.fullName);
          repos.push(r);
        }
      }
    } catch (err) {
      logger.error(
        { err, userId, installationId: id },
        "Failed to list repos for a reachable installation — skipping",
      );
    }
  }
  return repos;
}

/**
 * POST /api/repo/detect-installation
 *
 * Auto-detects whether the Soleur GitHub App is already installed for the
 * authenticated user's GitHub account, even when `github_installation_id`
 * is not stored in our database.
 *
 * This breaks the redirect loop where:
 * 1. User has the app installed on GitHub
 * 2. But `github_installation_id` is NULL (callback never fired)
 * 3. /api/repo/repos returns 400 → user gets sent to GitHub → app already
 *    installed → GitHub may not redirect back → loop
 *
 * If an installation is found, it is verified, stored, and repos are returned.
 *
 * Returns:
 * - { installed: true, repos: [...] } — installation found and registered on
 *   the caller's active workspace
 * - { installed: true, repos: [...], bound: false } — installation found, but
 *   the caller's active workspace already has a repository this installation
 *   was not written for (G1); the client continues to POST /api/repo/setup,
 *   which binds or explains the refusal
 * - { installed: false, reason: string } — no installation detected
 */
export async function POST(request: Request) {
  const { valid, origin } = validateOrigin(request);
  if (!valid) return rejectCsrf("api/repo/detect-installation", origin);

  const userId = await verifiedUserId(request);

  if (!userId) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  if (repoBindRateLimited("detect", userId)) {
    return repoBindRateLimitResponse();
  }

  // Resolve the caller's membership-verified active workspace and enforce an
  // upfront owner check using the cookie-scoped `authenticated` client
  // (`public.is_workspace_owner` revokes EXECUTE from `service_role`) before
  // touching `createServiceClient()`, GitHub APIs, or workspace writes.
  const supabase = await createClient();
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
      "repo detect: stale team claim reset to caller's solo workspace",
    );
  }

  const ownerRes = await supabase.rpc("is_workspace_owner", {
    p_workspace_id: activeWorkspaceId,
    p_user_id: userId,
  });
  if (ownerRes.error) {
    reportSilentFallback(ownerRes.error, {
      feature: "repo-detect",
      op: "is-workspace-owner",
      extra: { userId, workspaceId: activeWorkspaceId },
      message: "is_workspace_owner check failed during detect-installation",
    });
    return NextResponse.json(
      { error: "Failed to detect repository installation" },
      { status: 500 },
    );
  }
  if (ownerRes.data !== true) {
    return NextResponse.json(
      { error: "Only the workspace owner can connect a repository." },
      { status: 403 },
    );
  }

  const serviceClient = createServiceClient();

  // Read the stored installation from the caller's ACTIVE `workspaces` row
  // (never unconditionally from the solo workspace `userId` — #14515).
  // `github_username` is user-scoped and stays a `users` read.
  const storedInstallationId = await resolveInstallationIdForWorkspace(
    activeWorkspaceId,
    serviceClient,
  );

  const { data: userData } = await serviceClient
    .from("users")
    .select("github_username")
    .eq("id", userId)
    .single();

  // Resolve GitHub login from identity (shared helper, github_username fallback)
  const githubLogin = await resolveGithubLogin(
    serviceClient,
    userId,
    userData?.github_username,
  );

  if (storedInstallationId) {
    if (await customerBindingErrorCode(storedInstallationId)) {
      return NextResponse.json({
        installed: false,
        reason: INSTALLATION_NOT_BOUND_CODE,
      });
    }
    // A stored personal install does not preclude a separate workspace org
    // install — aggregate repos across the full reachable set so org-owned
    // repos appear here too.
    const reachable = await resolveReachableInstallationIds("customer",
      serviceClient,
      userId,
      githubLogin,
    );
    const boundReachable = await filterBoundInstallationIds(reachable);
    const repos = await aggregateReposForInstalls(boundReachable, userId);
    return NextResponse.json({ installed: true, repos });
  }

  if (!githubLogin) {
    return NextResponse.json({
      installed: false,
      reason: "no_github_identity",
    });
  }

  // Check for a login-matched personal install (own account or GitHub-reported
  // org member). When verified and owner-gated above, it is persisted to the
  // caller's active workspace (`workspaces.id = activeWorkspaceId`). If the
  // owner later selects an org repo under a different installation,
  // `POST /api/repo/setup` overwrites `github_installation_id` with the repo's
  // owning installation.
  const personalInstallationId = await findInstallationForLogin("customer", githubLogin);

  // `false` when the found installation was NOT written because the active
  // workspace already has a repository it was not authorized for (G1).
  let bound: false | undefined;

  if (personalInstallationId) {
    if (await customerBindingErrorCode(personalInstallationId)) {
      return NextResponse.json({
        installed: false,
        reason: INSTALLATION_NOT_BOUND_CODE,
      });
    }
    // Verify ownership before storing.
    const verification = await verifyInstallationOwnership(
      "customer",
      personalInstallationId,
      githubLogin,
    );
    if (!verification.verified) {
      logger.warn(
        {
          userId,
          installationId: personalInstallationId,
          error: verification.error,
        },
        "Detected installation failed ownership verification",
      );
      return NextResponse.json({
        installed: false,
        reason:
          verification.status === 403
            ? INSTALLATION_NOT_BOUND_CODE
            : "ownership_verification_failed",
      });
    }

    // ADR-044 / #14515: persist the verified login-matched installation onto
    // the caller's owner-gated ACTIVE workspace (`workspaces.id = activeWorkspaceId`).
    // `workspaces.github_installation_id` is intentionally non-unique (ADR-044
    // fan-out, mig 079), so multiple workspaces owned by the user can share an
    // installation ID; cross-tenant attribution is enforced by webhook fan-out
    // over `(installation_id, normalizeRepoUrl(repo_url))`. If the owner later
    // picks an org repo belonging to another installation, `POST /api/repo/setup`
    // overwrites `workspaces.github_installation_id` with that repo's owning
    // installation.
    //
    // G1: when the active workspace already has a repository, writing the
    // installation id completes a binding, so it passes the setup route's
    // binding authority — `owned` with this very id — and is written only while
    // repo_url is unchanged. Anything else writes nothing and answers
    // `bound: false` (or `installation_not_bound` on explicit refusal).
    const { writeRepoColsToWorkspace } = await import(
      "@/server/workspace-repo-mirror"
    );
    const decision = await decideInstallationWriteForWorkspace({
      service: serviceClient,
      workspaceId: activeWorkspaceId,
      userId,
      candidateInstallationId: personalInstallationId,
      feature: "repo-detect",
    });
    switch (decision.kind) {
      case "no-repo": {
        // Conditional on repo_url still being NULL: a setup that binds a repo
        // between the read and this write must not be completed unchecked.
        try {
          const { written } = await writeRepoColsToWorkspace(
            serviceClient,
            activeWorkspaceId,
            { github_installation_id: personalInstallationId },
            { match: { repo_url: null } },
          );
          if (!written) {
            bound = false;
            break;
          }
        } catch (writeErr) {
          if (isInstallationNotBoundError(writeErr)) {
            return NextResponse.json({
              installed: false,
              reason: INSTALLATION_NOT_BOUND_CODE,
            });
          }
          throw writeErr;
        }
        logger.info(
          {
            userId,
            workspaceId: activeWorkspaceId,
            installationId: personalInstallationId,
            githubLogin,
          },
          "Auto-detected and registered GitHub App installation",
        );
        break;
      }
      case "write": {
        try {
          const { written } = await writeRepoColsToWorkspace(
            serviceClient,
            activeWorkspaceId,
            { github_installation_id: personalInstallationId },
            { match: { repo_url: decision.repoUrl } },
          );
          if (!written) bound = false;
        } catch (writeErr) {
          if (isInstallationNotBoundError(writeErr)) {
            return NextResponse.json({
              installed: false,
              reason: INSTALLATION_NOT_BOUND_CODE,
            });
          }
          throw writeErr;
        }
        break;
      }
      case "refuse":
        logRepoConnectRefusal({ route: "detect", outcome: decision.outcome, userId });
        if (
          decision.outcome === "installation-not-bound" ||
          decision.outcome === "no-write" ||
          decision.outcome === "not-visible" ||
          decision.outcome === "other-installation"
        ) {
          return NextResponse.json({
            installed: false,
            reason: INSTALLATION_NOT_BOUND_CODE,
          });
        }
        bound = false;
        break;
      case "indeterminate":
        reportRepoAccessIndeterminate("detect", decision.stage);
        bound = false;
        break;
      default: {
        const unreachable: never = decision;
        return unreachable;
      }
    }
  }

  // Aggregate repos across the full reachable set (personal + org-membership
  // installs), so an org-owned repo (org login != user login) appears on the
  // first call — no double-connect.
  const reachable = await resolveReachableInstallationIds("customer",
    serviceClient,
    userId,
    githubLogin,
  );

  // No personal install matched AND no membership-reachable install exists →
  // the app is not installed for this user (preserve the contract).
  if (reachable.length === 0) {
    return NextResponse.json({ installed: false, reason: "not_installed" });
  }

  const boundReachable = await filterBoundInstallationIds(reachable);
  if (boundReachable.length === 0) {
    return NextResponse.json({
      installed: false,
      reason: INSTALLATION_NOT_BOUND_CODE,
    });
  }

  const repos = await aggregateReposForInstalls(boundReachable, userId);
  return NextResponse.json({
    installed: true,
    repos,
    ...(bound === false ? { bound } : {}),
  });
}
