import { quietWindowRefusal } from "@/server/quiet-window-http";
import { trackSessionStart } from "@/server/quiet-window";
import { NextResponse } from "next/server";
import * as Sentry from "@sentry/nextjs";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { createClient, createServiceClient } from "@/lib/supabase/server";
import {
  checkCallerCanCreateRepoUnder,
  createRepo,
  GitHubApiError,
} from "@/server/github-app";
import { resolveGithubLoginForUser } from "@/server/github-login";
import { resolveInstallationIdForWorkspace } from "@/server/resolve-installation-id-for-workspace";
import { resolveActiveWorkspace } from "@/server/workspace-resolver";
import {
  REPO_ACCESS_CHECK_DEADLINE_MS,
  customerBindingErrorCode,
  githubIdentityRequired,
  githubIdentityUnavailable,
  installationNotBoundRefusal,
  recordRepoConnectRefusal,
  repoAccessCheckUnavailable,
  repoBindRateLimited,
  repoBindRateLimitResponse,
  repoCreateDenied,
  repoCreateUnavailable,
  repoRefusalRateLimited,
  repoRefusalRateLimitResponse,
} from "@/server/repo-connect-responses";
import { reportSilentFallback } from "@/server/observability";
import { verifiedUserId } from "@/server/request-auth";
import { isInstallationNotBoundError } from "@/server/github/installation-errors";
import logger from "@/server/logger";

/**
 * POST /api/repo/create
 *
 * Creates a new GitHub repository using the GitHub App installation of the
 * caller's active workspace (Start Fresh). Checks run in order: quiet window,
 * workspace-owner gate, installation (400 when none), the caller's GitHub
 * login, then whether the caller can connect what is created — the setup that
 * follows must not refuse it (authorization hardening on the repo-setup path).
 *
 * Body: { name: string, private: boolean }
 */
export async function POST(request: Request) {
  const { valid, origin } = validateOrigin(request);
  if (!valid) return rejectCsrf("api/repo/create", origin);

  const supabase = await createClient();
  const userId = await verifiedUserId(request);

  if (!userId) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  if (repoRefusalRateLimited("create", userId)) {
    return repoRefusalRateLimitResponse(userId);
  }
  if (repoBindRateLimited("create", userId)) {
    return repoBindRateLimitResponse();
  }

  // #8211 / Vehicle #3 quiet-window (CTO Fork T5): register in-flight start strictly
  // BEFORE the gate and release deterministically in `finally` on refusal, success, or throw.
  const releaseStart = trackSessionStart();
  try {
    const quietWindow = await quietWindowRefusal("repo-create", userId);
    if (quietWindow) return quietWindow;

    const body = await request.json().catch(() => null);
    if (!body?.name || typeof body.name !== "string") {
      return NextResponse.json(
        { error: "Missing or invalid name" },
        { status: 400 },
      );
    }

    // Server-side name validation (GitHub repo name rules)
    const name = body.name.trim();
    if (!/^[a-zA-Z0-9][a-zA-Z0-9._-]*$/.test(name) || name.length > 100) {
      return NextResponse.json(
        { error: "Invalid repository name" },
        { status: 400 },
      );
    }

    const isPrivate = body.private !== false; // Default to private

    // Workspace-owner gate (G4), the same RPC and body as the setup route: only
    // the owner of the active workspace may start a repository that setup then
    // connects to it. The active id is membership-verified and server-derived;
    // a db-error fails closed (503).
    const activeResolution = await resolveActiveWorkspace(userId, supabase);
    if (!activeResolution.ok) {
      return NextResponse.json(
        { error: "Could not resolve your active workspace. Please retry." },
        { status: 503 },
      );
    }
    const activeWorkspaceId = activeResolution.workspaceId;
    const ownerRes = await supabase.rpc("is_workspace_owner", {
      p_workspace_id: activeWorkspaceId,
      p_user_id: userId,
    });
    if (ownerRes.error) {
      logger.error(
        { err: ownerRes.error, userId },
        "is_workspace_owner check failed during repo create",
      );
      return NextResponse.json(
        { error: "Failed to create repository" },
        { status: 500 },
      );
    }
    if (ownerRes.data !== true) {
      return NextResponse.json(
        { error: "Only the workspace owner can connect a repository." },
        { status: 403 },
      );
    }

    // The installation of the SAME workspace the gate checked. Returns null for
    // "no install" or a read error (Sentry-mirrored inside the resolver) — both
    // keep the existing 400, so an email-only user without an installation keeps
    // the install recovery path.
    const service = createServiceClient();
    const installationId = await resolveInstallationIdForWorkspace(
      activeWorkspaceId,
      service,
    );

    if (!installationId) {
      return NextResponse.json(
        { error: "GitHub App not installed. Please install the app first." },
        { status: 400 },
      );
    }

    // The caller's GitHub login (D3). A degraded read fails closed and loud.
    const identity = await resolveGithubLoginForUser(service, userId, "repo-create");
    if (!identity.ok) return githubIdentityUnavailable();
    if (!identity.login) {
      return githubIdentityRequired({ route: "create", userId });
    }

    if (await customerBindingErrorCode(installationId)) {
      recordRepoConnectRefusal(userId);
      return installationNotBoundRefusal();
    }

    // Can the caller connect what is created (F12)? Personal installation: the
    // caller is the account; organization installation: the caller is an active
    // org admin. Suspended or any other account type is denied.
    let createCheck: Awaited<ReturnType<typeof checkCallerCanCreateRepoUnder>>;
    try {
      createCheck = await checkCallerCanCreateRepoUnder("customer", {
        installationId,
        callerLogin: identity.login,
        signal: AbortSignal.timeout(REPO_ACCESS_CHECK_DEADLINE_MS),
      });
    } catch (err) {
      if (isInstallationNotBoundError(err)) {
        recordRepoConnectRefusal(userId);
        return installationNotBoundRefusal();
      }
      throw err;
    }
    switch (createCheck.status) {
      case "allowed":
        break;
      case "denied":
        recordRepoConnectRefusal(userId);
        return repoCreateDenied({ reasonClass: createCheck.reasonClass, userId });
      case "indeterminate":
        return repoAccessCheckUnavailable("create", createCheck.reasonClass);
      default: {
        const unreachable: never = createCheck.status;
        return unreachable;
      }
    }

    try {
      const result = await createRepo(
        "customer",
        installationId,
        name,
        isPrivate,
      );
      return NextResponse.json(result);
    } catch (err) {
      if (isInstallationNotBoundError(err)) {
        recordRepoConnectRefusal(userId);
        return installationNotBoundRefusal();
      }
      if (err instanceof GitHubApiError && (err.statusCode === 422 || err.statusCode === 403)) {
        const status = err.statusCode === 422 ? 409 : 403;
        logger.warn(
          { statusCode: err.statusCode, userId, repoName: name },
          "GitHub API rejected repo creation (user-correctable)",
        );
        // 403 here is unexpected post-fix (the original /user/repos 403 is gone);
        // it now means an installation lost administration:write or the App was
        // partially uninstalled. Mirror to Sentry so ops triages — pino warn goes
        // to stdout only. 422 stays warn-only (legitimate user-side name conflict).
        if (err.statusCode === 403) {
          reportSilentFallback(err, {
            feature: "repo-create",
            op: "createRepo",
            extra: { statusCode: 403, userId, repoName: name },
          });
        }
        if (err.statusCode === 403) return repoCreateUnavailable();
        return NextResponse.json({ error: err.message }, { status });
      }

      logger.error(
        { err, userId, repoName: name },
        "Failed to create repository",
      );
      Sentry.captureException(err);

      return NextResponse.json(
        { error: "Failed to create repository" },
        { status: 500 },
      );
    }
  } finally {
    releaseStart();
  }
}
