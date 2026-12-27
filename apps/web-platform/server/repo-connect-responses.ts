// Shared responses and the shared binding decision for the repo-connect routes
// (POST /api/repo/setup, /api/repo/create, /api/repo/install,
// /api/repo/detect-installation, and /api/repo/eligibility) — authorization
// hardening on the repo-setup path.
//
// Every refusal of these routes is built here so the bodies stay identical
// across refusal reasons (no-write and not-visible share one body), and every
// inconclusive answer is reported here through the message path of
// reportSilentFallback with a literal feature/op and a `stage` tag.
//
// Logs carry only the outcome and a hashed user id — never a GitHub login, a
// repository URL or an installation id.

import { NextResponse } from "next/server";
import logger from "@/server/logger";
import { reportSilentFallback } from "@/server/observability";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import {
  GITHUB_IDENTITY_REQUIRED_CODE,
  INSTALLATION_NOT_BOUND_CODE,
  INSTALLATION_NOT_BOUND_ERROR,
  REPO_ACCESS_DENIED_CODE,
  REPO_CREATE_UNAVAILABLE_CODE,
} from "@/lib/repo-connect-codes";
export {
  recordRepoConnectRefusal,
  repoBindRateLimited,
  repoBindRateLimitResponse,
  repoRefusalRateLimited,
  repoRefusalRateLimitResponse,
  _resetRepoBindRateLimitsForTesting,
} from "@/server/repo-bind-rate-limit";
import { assertCustomerInstallationBound } from "@/server/github/customer-bindings";
import { isInstallationNotBoundError } from "@/server/github/installation-errors";
import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";
import type {
  resolveGithubLoginForUser,
  GithubLoginForUserResult,
} from "@/server/github-login";
import { isCoveredProbeFault } from "@/server/covered-probe";
import {
  BINDING_AUTHORITY_DEADLINE_MS,
  checkBindingAuthority,
  type IndeterminateStage,
} from "@/server/reachable-installations";

/** One deadline shared by every GitHub check of a single request (R3, #14374). */
export const REPO_ACCESS_CHECK_DEADLINE_MS = BINDING_AUTHORITY_DEADLINE_MS;
/**
 * Tighter deadline for the interactive pre-redirect eligibility check.
 * Paired with `CLIENT_ELIGIBILITY_TIMEOUT_MS` (6_000 ms) in
 * `app/(auth)/connect-repo/page.tsx` so the server finishes before the client
 * fails open.
 */
export const PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS = 5_000;
/** `Retry-After` (seconds) on every inconclusive 503. */
export const REPO_ACCESS_RETRY_AFTER_SECONDS = "30";

export const REPO_ACCESS_DENIED_ERROR =
  "Soleur can't connect this repository with your GitHub account. Check that the Soleur GitHub App has access to it and that your account has GitHub's Write role or higher on it. If both are already true, GitHub may have been briefly unavailable: try again in a moment.";
export const REPO_CREATE_DENIED_ERROR =
  "Your GitHub account can't create a repository where the Soleur GitHub App is installed. Nothing was created. Connect an existing repository you can make changes to instead.";
export const REPO_ACCESS_UNAVAILABLE_ERROR =
  "We couldn't check your access to this repository with GitHub just now. Nothing was changed. Try again in a minute.";
export const REPO_INSTALL_VERIFY_UNAVAILABLE_ERROR =
  "We couldn't verify your GitHub App installation with GitHub just now. Nothing was changed. Try again in a minute.";
export const REPO_CREATE_UNAVAILABLE_ERROR =
  "We couldn't check with GitHub whether your account can create a repository here. Nothing was created. Try again in a minute.";
export const REPO_CREATE_NOT_AVAILABLE_ERROR =
  "Repository creation is not available with this GitHub App. Nothing was created. Connect an existing repository instead.";
export const GITHUB_IDENTITY_REQUIRED_ERROR =
  "Connect your GitHub account before connecting a repository.";
export const GITHUB_IDENTITY_UNAVAILABLE_ERROR = "Failed to resolve GitHub identity";

/** Return the typed code for an unbound/unknown installation, or null when bound. */
export async function customerBindingErrorCode(
  installationId: number,
): Promise<string | null> {
  try {
    await assertCustomerInstallationBound(installationId);
    return null;
  } catch (err) {
    if (isInstallationNotBoundError(err)) return INSTALLATION_NOT_BOUND_CODE;
    throw err;
  }
}

/** One typed body for an unbound installation and for bound-but-not-owned refusals. */
export function installationNotBoundRefusal(): NextResponse {
  return NextResponse.json(
    {
      error: INSTALLATION_NOT_BOUND_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    },
    { status: 403 },
  );
}

/** The route a repo-connect response or report belongs to. */
export type RepoConnectRoute =
  | "connect"
  | "create"
  | "install"
  | "detect"
  | "eligibility";

// Literal Sentry feature/op per route. `caller-write-indeterminate` is the op
// for every binding check; `caller-create-indeterminate` for Start Fresh.
export type IndeterminateReportRoute = Exclude<RepoConnectRoute, "eligibility">;

export const INDETERMINATE_REPORT = {
  connect: { feature: "repo-setup", op: "caller-write-indeterminate" },
  install: { feature: "repo-install", op: "caller-write-indeterminate" },
  detect: { feature: "repo-detect", op: "caller-write-indeterminate" },
  create: { feature: "repo-create", op: "caller-create-indeterminate" },
} as const satisfies Record<
  IndeterminateReportRoute,
  { readonly feature: string; readonly op: string }
>;

/** Why a repo-connect request was refused — logged, never returned. */
export type RepoConnectRefusalOutcome =
  | "no-write"
  | "not-visible"
  | "identity-required"
  | "installation-not-bound"
  | "unparseable-repo-url"
  | "other-installation";

/** One warn line per refusal: outcome and hashed user id only. */
export function logRepoConnectRefusal(args: {
  route: RepoConnectRoute;
  outcome: RepoConnectRefusalOutcome | "create-denied";
  userId: string;
  reasonClass?: string;
}): void {
  const { route, outcome, userId, reasonClass } = args;
  logger.warn(
    {
      route,
      outcome,
      userIdHash: hashUserIdValue(userId),
      ...(reasonClass ? { reasonClass } : {}),
    },
    "repo-connect: request refused",
  );
}

/**
 * Report an inconclusive access check through the message path (a `null`
 * first argument keeps the feature/op/stage tags on the Sentry event).
 */
export function reportRepoAccessIndeterminate(
  route: IndeterminateReportRoute,
  stage: string,
): void {
  const { feature, op } = INDETERMINATE_REPORT[route];
  reportSilentFallback(null, {
    feature,
    op,
    tags: { stage },
    message:
      route === "create"
        ? "Could not determine whether the caller can create a repository under the installation"
        : "Could not determine the caller's access to the repository",
  });
}

/**
 * 403 for a repository the caller cannot connect. `no-write` and
 * `not-visible` return the same body and status.
 */
export function repoAccessDenied(args: {
  route: RepoConnectRoute;
  outcome: "no-write" | "not-visible";
  userId: string;
}): NextResponse {
  logRepoConnectRefusal(args);
  return NextResponse.json(
    { error: REPO_ACCESS_DENIED_ERROR, code: REPO_ACCESS_DENIED_CODE },
    { status: 403 },
  );
}

/** 403 for a Start Fresh create the caller could not connect afterwards. */
export function repoCreateDenied(args: {
  reasonClass: string;
  userId: string;
}): NextResponse {
  logRepoConnectRefusal({
    route: "create",
    outcome: "create-denied",
    userId: args.userId,
    reasonClass: args.reasonClass,
  });
  return NextResponse.json(
    { error: REPO_CREATE_DENIED_ERROR, code: REPO_ACCESS_DENIED_CODE },
    { status: 403 },
  );
}

/** 403 when the customer App cannot create repositories by design (G9/S8). */
export function repoCreateUnavailable(): NextResponse {
  return NextResponse.json(
    {
      error: REPO_CREATE_NOT_AVAILABLE_ERROR,
      code: REPO_CREATE_UNAVAILABLE_CODE,
    },
    { status: 403 },
  );
}

/**
 * 503 with `Retry-After: 30` for an inconclusive access check (GitHub fault,
 * degraded membership read, or the shared deadline). Reports once.
 */
export function repoAccessCheckUnavailable(
  route: "connect" | "create" | "install",
  stage: string,
): NextResponse {
  reportRepoAccessIndeterminate(route, stage);
  return NextResponse.json(
    {
      error:
        route === "create"
          ? REPO_CREATE_UNAVAILABLE_ERROR
          : REPO_ACCESS_UNAVAILABLE_ERROR,
    },
    {
      status: 503,
      headers: { "Retry-After": REPO_ACCESS_RETRY_AFTER_SECONDS },
    },
  );
}

/**
 * 503 with `Retry-After: 30` when installation ownership verification fails
 * upstream on `POST /api/repo/detect-installation` (#14377). Does not emit a
 * duplicate Sentry event — `verifyInstallationOwnership` already reported it.
 */
export function repoInstallVerifyUnavailable(): NextResponse {
  return NextResponse.json(
    { error: REPO_INSTALL_VERIFY_UNAVAILABLE_ERROR },
    {
      status: 503,
      headers: { "Retry-After": REPO_ACCESS_RETRY_AFTER_SECONDS },
    },
  );
}

/** 403 for a caller with no GitHub login; the client routes it to GitHub sign-in. */
export function githubIdentityRequired(args: {
  route: RepoConnectRoute;
  userId: string;
}): NextResponse {
  logRepoConnectRefusal({ ...args, outcome: "identity-required" });
  return NextResponse.json(
    { error: GITHUB_IDENTITY_REQUIRED_ERROR, code: GITHUB_IDENTITY_REQUIRED_CODE },
    { status: 403 },
  );
}

/**
 * 500 for a degraded identity read (already reported by
 * resolveGithubLoginForUser). Never read as "no GitHub identity".
 */
export function githubIdentityUnavailable(): NextResponse {
  return NextResponse.json(
    { error: GITHUB_IDENTITY_UNAVAILABLE_ERROR },
    { status: 500 },
  );
}

// ---------------------------------------------------------------------------
// Installation-id writes on a workspace that already has a repository (G1).
// ---------------------------------------------------------------------------

/** Stage of an inconclusive installation-write decision. */
export type InstallationWriteStage = IndeterminateStage | "workspace-read" | "identity";

/**
 * What the detect and install routes may do with a candidate installation id
 * for a workspace:
 *   - `no-repo`: the workspace has no repository; today's write applies.
 *   - `write`: the workspace's repository is `owned` by the candidate id for
 *     this caller; write conditionally on `repoUrl` being unchanged.
 *   - `refuse`: do not write (the binding authority did not answer `owned`
 *     with the candidate id, the repository URL does not parse strictly, the
 *     caller verifiably has no GitHub login, or the probe of a covering
 *     installation faulted — answered like not-visible, reported to Sentry).
 *   - `indeterminate`: do not write; the answer was inconclusive (including a
 *     failed read of the caller's login).
 */
export type InstallationWriteDecision =
  | { kind: "no-repo" }
  | { kind: "write"; repoUrl: string }
  | { kind: "refuse"; outcome: RepoConnectRefusalOutcome }
  | { kind: "indeterminate"; stage: InstallationWriteStage };

interface InstallationWriteServiceLike {
  from: (table: string) => unknown;
  auth: Parameters<typeof resolveGithubLoginForUser>[0]["auth"];
}

type RepoUrlReadChain = {
  select: (cols: string) => {
    eq: (
      col: string,
      val: string,
    ) => {
      maybeSingle: () => PromiseLike<{
        data: { repo_url: string | null } | null;
        error: unknown;
      }>;
    };
  };
};

/**
 * Exhaustive classification of {@link RepoConnectRefusalOutcome} into security
 * refusals that count against the cross-route refusal limiter (#14373) vs.
 * non-security preconditions (`identity-required`, `unparseable-repo-url`).
 */
export function isSecurityRepoConnectRefusal(
  outcome: RepoConnectRefusalOutcome,
): boolean {
  switch (outcome) {
    case "installation-not-bound":
    case "no-write":
    case "not-visible":
    case "other-installation":
      return true;
    case "identity-required":
    case "unparseable-repo-url":
      return false;
    default: {
      const unreachable: never = outcome;
      return unreachable;
    }
  }
}

/**
 * Decide whether `candidateInstallationId` may be written to `workspaceId`.
 * Any write that leaves `repo_url` and `github_installation_id` both non-null
 * completes a binding, so it passes the same `checkBindingAuthority` helper
 * used by setup, cron-workspace-sync-health, and recheck-repo-bindings (#14374),
 * with owner/repo from `parseGithubOwnerRepoStrict`.
 *
 * `identity` and `signal` may be passed when the route already resolved the
 * caller's login or owns a request-level deadline.
 */
export async function decideInstallationWriteForWorkspace(args: {
  service: InstallationWriteServiceLike;
  workspaceId: string;
  userId: string;
  candidateInstallationId: number;
  feature: (typeof INDETERMINATE_REPORT)["install" | "detect"]["feature"];
  identity?: GithubLoginForUserResult;
  signal?: AbortSignal;
}): Promise<InstallationWriteDecision> {
  const { service, workspaceId, userId, candidateInstallationId, feature } = args;

  let repoUrl: string | null;
  try {
    const { data, error } = await (service.from("workspaces") as RepoUrlReadChain)
      .select("repo_url")
      .eq("id", workspaceId)
      .maybeSingle();
    if (error) {
      reportSilentFallback(error, {
        feature,
        op: "read-workspace-repo-url",
        extra: { workspaceId },
        message: "workspaces.repo_url read failed before an installation write",
      });
      return { kind: "indeterminate", stage: "workspace-read" };
    }
    repoUrl = data?.repo_url ?? null;
  } catch (err) {
    reportSilentFallback(err, {
      feature,
      op: "read-workspace-repo-url",
      extra: { workspaceId },
      message: "workspaces.repo_url read threw before an installation write",
    });
    return { kind: "indeterminate", stage: "workspace-read" };
  }
  if (repoUrl == null) return { kind: "no-repo" };

  const parsed = parseGithubOwnerRepoStrict(repoUrl);
  if (!parsed) return { kind: "refuse", outcome: "unparseable-repo-url" };

  const owning = await checkBindingAuthority("customer", {
    service,
    userId,
    owner: parsed.owner,
    repo: parsed.repo,
    feature,
    identity: args.identity,
    signal: args.signal,
  });
  switch (owning.outcome) {
    case "owned":
      return owning.installId === candidateInstallationId
        ? { kind: "write", repoUrl }
        : { kind: "refuse", outcome: "other-installation" };
    case "installation-not-bound":
    case "no-write":
    case "not-visible":
    case "identity-required":
      return { kind: "refuse", outcome: owning.outcome };
    case "identity-unavailable":
      // A failed identity read is inconclusive, not a refusal: it must stay visible.
      return { kind: "indeterminate", stage: "identity" };
    case "indeterminate":
      // Refused like not-visible so the route's answer cannot show the
      // repo is covered; the fault itself stays visible in Sentry.
      if (isCoveredProbeFault(owning)) {
        let route: "install" | "detect";
        switch (feature) {
          case "repo-install":
            route = "install";
            break;
          case "repo-detect":
            route = "detect";
            break;
          default: {
            const unreachable: never = feature;
            return unreachable;
          }
        }
        reportRepoAccessIndeterminate(route, owning.stage);
        return { kind: "refuse", outcome: "not-visible" };
      }
      return { kind: "indeterminate", stage: owning.stage };
    default: {
      const unreachable: never = owning;
      return unreachable;
    }
  }
}
