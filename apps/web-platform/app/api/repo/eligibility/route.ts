import { NextResponse } from "next/server";
import { createClient, createServiceClient } from "@/lib/supabase/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { CONNECT_NOT_ELIGIBLE_CODE } from "@/lib/repo-connect-codes";
import {
  checkCustomerPreRedirectEligibility,
  type PreRedirectIndeterminateReason,
} from "@/server/github-app";
import { resolveGithubLoginForUser } from "@/server/github-login";
import { resolveActiveWorkspace } from "@/server/workspace-resolver";
import { verifiedUserId } from "@/server/request-auth";
import {
  PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS,
  githubIdentityRequired,
  repoBindRateLimited,
  repoBindRateLimitResponse,
} from "@/server/repo-connect-responses";
import { hashUserId, reportSilentFallback } from "@/server/observability";
import logger from "@/server/logger";

type EligibilityCheckOutcome =
  | "eligible"
  | "not_eligible"
  | "indeterminate"
  | "identity_required"
  | "non_owner";

type EligibilityCheckReason =
  | "bound"
  | "not_bound"
  | "not_workspace_owner"
  | "workspace_check_failed"
  | "identity_degraded"
  | "no_github_identity"
  | PreRedirectIndeterminateReason;

function logEligibilityCheck(
  outcome: EligibilityCheckOutcome,
  reason: EligibilityCheckReason,
): void {
  // Emit at warn (level 40) so Vector's app_container_warn_filter forwards it
  // to Better Stack Logs without SSH or vector.toml edits, and without Sentry
  // exception noise. Strictly 3 keys — zero PII, userId, workspaceId, login,
  // or installationId.
  logger.warn(
    { event: "connect_eligibility_check", outcome, reason },
    "connect-eligibility check completed",
  );
}

/**
 * POST /api/repo/eligibility
 *
 * Read-only pre-redirect eligibility check backed by the customer GitHub App
 * binding predicate. Never mutates workspaces, never falls back to the ops
 * App, and fails open (`200 { eligible: true }`) on uninstalled allowed Gate-A
 * accounts or any degraded lookup while `POST /api/repo/install` stays
 * fail-closed.
 */
export async function POST(request: Request): Promise<Response> {
  const { valid, origin } = validateOrigin(request);
  if (!valid) return rejectCsrf("api/repo/eligibility", origin);

  const userId = await verifiedUserId(request);
  if (!userId) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  if (repoBindRateLimited("eligibility", userId)) {
    return repoBindRateLimitResponse();
  }

  // Resolve active workspace and verify owner role using cookie-scoped client
  // (`public.is_workspace_owner` revokes EXECUTE from `service_role`).
  const supabase = await createClient();
  const activeResolution = await resolveActiveWorkspace(userId, supabase);
  if (!activeResolution.ok) {
    logEligibilityCheck("indeterminate", "workspace_check_failed");
    return NextResponse.json({ eligible: true });
  }
  const activeWorkspaceId = activeResolution.workspaceId;

  const ownerRes = await supabase.rpc("is_workspace_owner", {
    p_workspace_id: activeWorkspaceId,
    p_user_id: userId,
  });
  if (ownerRes.error) {
    reportSilentFallback(null, {
      feature: "repo-eligibility",
      op: "is-workspace-owner",
      extra: { userId, workspaceIdHash: hashUserId(activeWorkspaceId) },
      message: "is_workspace_owner check failed during repo eligibility check",
    });
    logEligibilityCheck("indeterminate", "workspace_check_failed");
    return NextResponse.json({ eligible: true });
  }
  if (ownerRes.data !== true) {
    logEligibilityCheck("non_owner", "not_workspace_owner");
    return NextResponse.json(
      { error: "Only the workspace owner can connect a repository." },
      { status: 403 },
    );
  }

  const serviceClient = createServiceClient();
  const identity = await resolveGithubLoginForUser(
    serviceClient,
    userId,
    "repo-eligibility",
  );
  if (!identity.ok) {
    logEligibilityCheck("indeterminate", "identity_degraded");
    return NextResponse.json({ eligible: true });
  }
  if (!identity.login) {
    logEligibilityCheck("identity_required", "no_github_identity");
    return githubIdentityRequired({ route: "eligibility", userId });
  }

  const result = await checkCustomerPreRedirectEligibility(
    "customer",
    identity.login,
    AbortSignal.timeout(PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS),
  );

  switch (result.status) {
    case "not_eligible":
      logEligibilityCheck("not_eligible", "not_bound");
      return NextResponse.json({
        eligible: false,
        code: CONNECT_NOT_ELIGIBLE_CODE,
      });
    case "eligible":
      logEligibilityCheck("eligible", "bound");
      return NextResponse.json({ eligible: true });
    case "indeterminate":
      logEligibilityCheck("indeterminate", result.reason);
      return NextResponse.json({ eligible: true });
    default: {
      const _exhaustive: never = result;
      return _exhaustive;
    }
  }
}
