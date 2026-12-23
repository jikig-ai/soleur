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
import { resolveGithubLoginForUser } from "@/server/github-login";
import { resolveInstallationIdForWorkspace } from "@/server/resolve-installation-id-for-workspace";
import { resolveActiveWorkspace } from "@/server/workspace-resolver";
import { verifiedUserId } from "@/server/request-auth";
import {
  REPO_ACCESS_CHECK_DEADLINE_MS,
  customerBindingErrorCode,
  decideInstallationWriteForWorkspace,
  githubIdentityUnavailable,
  logRepoConnectRefusal,
  recordRepoConnectRefusal,
  repoBindRateLimited,
  repoBindRateLimitResponse,
  repoInstallVerifyUnavailable,
  repoRefusalRateLimited,
  repoRefusalRateLimitResponse,
  reportRepoAccessIndeterminate,
} from "@/server/repo-connect-responses";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import { hashUserId, reportSilentFallback } from "@/server/observability";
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
 *   not written to the active workspace (either because the active workspace is
 *   a shared non-solo workspace — never auto-persisted on mount, bound
 *   explicitly via `POST /api/repo/setup` or `/api/repo/install` — or because
 *   the solo workspace already has a repository this installation was not
 *   authorized for under G1)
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
  if (repoRefusalRateLimited("detect", userId)) {
    return repoRefusalRateLimitResponse(userId);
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
      extra: { userId, workspaceIdHash: hashUserId(activeWorkspaceId) },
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

  // Resolve GitHub login through the shared helper (#14377). A degraded read
  // fails closed with 500 instead of masquerading as "no GitHub identity".
  const identity = await resolveGithubLoginForUser(
    serviceClient,
    userId,
    "repo-detect",
  );
  if (!identity.ok) {
    return githubIdentityUnavailable();
  }
  const githubLogin = identity.login;

  if (storedInstallationId) {
    if (await customerBindingErrorCode(storedInstallationId)) {
      recordRepoConnectRefusal(userId);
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

  // `false` when the active workspace was NOT bound by this call — either
  // because it is a disconnected non-solo shared workspace (never auto-persisted
  // on mount) or because the solo workspace already has a repository it was not
  // authorized for (G1).
  let bound: false | undefined;

  if (activeWorkspaceId === userId) {
    // Auto-persist a verified login-matched personal installation ONLY onto the
    // caller's own solo workspace (`workspaces.id === userId`). On a shared
    // non-solo workspace, writing the owner's personal installation on passive
    // `/connect-repo` mount would expose their private personal repos to
    // non-owner workspace members via `GET /api/repo/repos`
    // (`resolveReachableInstallationIds` unions `workspace_members` installs).
    //
    // G1: when the solo workspace already has a repository, writing the
    // installation id completes a binding, so it passes the setup route's
    // binding authority — `owned` with this very id — and is written only while
    // repo_url is unchanged. Anything else writes nothing and answers
    // `bound: false` (or `installation_not_bound` on explicit refusal).
    const personalInstallationId = await findInstallationForLogin("customer", githubLogin);

    if (personalInstallationId) {
      if (await customerBindingErrorCode(personalInstallationId)) {
        recordRepoConnectRefusal(userId);
        return NextResponse.json({
          installed: false,
          reason: INSTALLATION_NOT_BOUND_CODE,
        });
      }
      // One request-level deadline shared across verification and binding check (#14374).
      const deadline = AbortSignal.timeout(REPO_ACCESS_CHECK_DEADLINE_MS);
      // Verify ownership before storing.
      const verification = await verifyInstallationOwnership(
        "customer",
        personalInstallationId,
        githubLogin,
        deadline,
      );
      if (!verification.verified) {
        logger.warn(
          {
            userIdHash: hashUserIdValue(userId),
            installationId: personalInstallationId,
            status: verification.status,
          },
          "Detected installation failed ownership verification",
        );
        if (verification.status === 403) {
          recordRepoConnectRefusal(userId);
          return NextResponse.json({
            installed: false,
            reason: INSTALLATION_NOT_BOUND_CODE,
          });
        }
        // Upstream verification fault (502): surface retryable 503 instead of
        // "app not installed" (#14377, CTO T4, CPO Condition 5).
        return repoInstallVerifyUnavailable();
      }

      const { writeRepoColsToWorkspace } = await import(
        "@/server/workspace-repo-mirror"
      );
      const decision = await decideInstallationWriteForWorkspace({
        service: serviceClient,
        workspaceId: activeWorkspaceId,
        userId,
        candidateInstallationId: personalInstallationId,
        feature: "repo-detect",
        identity,
        signal: deadline,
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
              recordRepoConnectRefusal(userId);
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
              workspaceIdHash: hashUserId(activeWorkspaceId),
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
              recordRepoConnectRefusal(userId);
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
            recordRepoConnectRefusal(userId);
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
  } else {
    // Disconnected non-solo workspace: never auto-persist a personal install;
    // return `bound: false` so Start Fresh routes to explicit GitHub install
    // selection (`github_redirect` -> `POST /api/repo/install`) while Connect
    // Existing still renders all bound reachable repositories below.
    bound = false;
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
    recordRepoConnectRefusal(userId);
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
