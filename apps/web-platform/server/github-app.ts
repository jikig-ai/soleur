// ---------------------------------------------------------------------------
// GitHub App authentication and operations
//
// Handles JWT creation (RS256), installation token exchange, and
// repository listing/creation via the GitHub App API.
//
// Environment variables (server-only, NOT in agent allowlist):
//   GITHUB_APP_ID / GITHUB_APP_PRIVATE_KEY                   — internal ops App
//   CUSTOMER_GITHUB_APP_ID / CUSTOMER_GITHUB_APP_PRIVATE_KEY — customer repo App
// ---------------------------------------------------------------------------

import { createHash, randomUUID } from "crypto";
import { z } from "zod/v4";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";
import {
  APP_SLUG_LITERAL,
  AppCredentialsMissingError,
  appCredentials,
  createAppJwt,
  type AppKind,
} from "./github/app-private-key";
import {
  assertCustomerInstallationBound,
  getAllowedCustomerAccountSnapshot,
  isAllowedCustomerInstallationAccount,
} from "./github/customer-bindings";
import { isInstallationBindingRefusalError } from "./github/installation-errors";
import {
  assertOpsInstallationAllowed,
  isAllowedOpsInstallationAccount,
} from "./github/ops-bindings";
import { isRetryable, delay, MAX_RETRIES, BASE_DELAY_MS } from "./github-retry";
import { assertGithubApiAbsoluteUrl, githubEgressUrl } from "./github-url";
import { INSTALLATION_NOT_BOUND_ERROR } from "@/lib/repo-connect-codes";

const log = createChildLogger("github-app");

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

export interface Repo {
  name: string;
  fullName: string;
  private: boolean;
  description: string | null;
  language: string | null;
  updatedAt: string;
}

export interface PullRequestResult {
  number: number;
  htmlUrl: string;
  url: string;
}

export interface IssueResult {
  number: number;
  htmlUrl: string;
  url: string;
}

interface InstallationAccount {
  login: string;
  id: number;
  type: string; // "User" or "Organization"
}

/**
 * Result of {@link verifyInstallationOwnership}. Every refusal carries the one
 * shared 403 body and every upstream fault the one shared 502 body, so the
 * bodies are deep-equal by construction. The reason is logged inside the
 * function and never returned.
 */
export type VerifyResult =
  | { verified: true }
  | {
      verified: false;
      status: 403 | 502;
      error: string;
      code?: "installation_not_bound";
    };

/** The one body every installation-ownership refusal returns (403). */
export const INSTALLATION_REFUSAL_ERROR = INSTALLATION_NOT_BOUND_ERROR;
/** The one body every installation-ownership upstream fault returns (502). */
export const INSTALLATION_FAULT_ERROR =
  "Couldn't verify the GitHub installation right now. Please retry.";

class InstallationError extends Error {
  constructor(
    message: string,
    public readonly code: "NOT_FOUND" | "NO_ACCOUNT" | "FETCH_FAILED",
  ) {
    super(message);
  }
}

/**
 * Thrown when the GitHub API returns an error response.
 * Carries the HTTP status code so callers can distinguish user-correctable
 * 4xx errors from internal 5xx failures.
 */
export class GitHubApiError extends Error {
  constructor(
    message: string,
    public readonly statusCode: number,
  ) {
    super(message);
    this.name = "GitHubApiError";
  }
}

interface GitHubInstallationTokenResponse {
  token: string;
  expires_at: string;
  // The access-tokens POST returns these in the SAME body (no extra round-trip).
  // They make a wrong-installation token self-diagnosing at mint time:
  // `repository_selection: "selected"` with the connected repo absent from the
  // token's repo set is the wrong-installation signature. Both optional —
  // older/edge responses may omit them. Type widening is additive AND
  // single-consumer (only github-app.ts), so blast-radius is zero
  // (hr-type-widening-cross-consumer-grep).
  repository_selection?: "all" | "selected";
  permissions?: Record<string, string>;
  // Present when the request named repositories. Read by the `expectRepository`
  // check (#12668); entries are untrusted until that check has run.
  repositories?: { full_name?: unknown }[];
}

interface GitHubRepoResponse {
  name: string;
  full_name: string;
  private: boolean;
  description: string | null;
  language: string | null;
  updated_at: string;
  html_url: string;
}

// ---------------------------------------------------------------------------
// JWT signing (RS256)
// ---------------------------------------------------------------------------

function getAppId(kind: AppKind): string {
  return appCredentials(kind).appId;
}

/** The customer App's id, to find it in a list of who may skip a branch rule (#14893). */
export const customerAppId = (): string => getAppId("customer");

function getPrivateKey(kind: AppKind): string {
  return appCredentials(kind).privateKey;
}

// ---------------------------------------------------------------------------
// App slug resolution (defense-in-depth)
// ---------------------------------------------------------------------------

const cachedSlug: Record<AppKind, string | null> = {
  ops: null,
  customer: null,
};

const APP_SLUG_FETCH_TIMEOUT_MS = 5_000;
// GitHub app slugs: lowercase alphanumerics and single hyphens, no leading or
// trailing hyphen. Also guards the open-redirect-via-path-traversal use of the slug.
const APP_SLUG_RE = /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/;

/**
 * Return the requested App's slug. Customer uses its static literal; ops may
 * validate GET /app and caches only a successful, well-formed response.
 */
export async function getAppSlug(kind: AppKind): Promise<string> {
  if (kind === "customer") return APP_SLUG_LITERAL.customer;
  if (cachedSlug.ops) return cachedSlug.ops;

  const fallback = APP_SLUG_LITERAL.ops;
  let jwt: string;
  try {
    jwt = createAppJwt(kind);
  } catch (err) {
    reportSilentFallback(
      {
        name: err instanceof Error ? err.name : typeof err,
        message: err instanceof Error ? err.message : String(err),
      },
      {
        feature: "github-app",
        op: "app-slug-credentials",
        message: "App slug credentials unavailable; using the ops literal",
      },
    );
    return fallback;
  }
  const response = await fetch(`https://api.github.com/app`, {
    headers: {
      Authorization: `Bearer ${jwt}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
    },
    signal: AbortSignal.timeout(APP_SLUG_FETCH_TIMEOUT_MS),
  });

  if (!response.ok) {
    log.error({ status: response.status }, "Failed to fetch app slug from GitHub API — using fallback (not cached)");
    return fallback;
  }

  const data = (await response.json()) as { slug?: unknown };
  if (typeof data.slug !== "string" || !APP_SLUG_RE.test(data.slug)) {
    log.error({ slugType: typeof data.slug }, "Invalid slug format from GitHub API — using fallback (not cached)");
    return fallback;
  }
  cachedSlug.ops = data.slug;
  return data.slug;
}

/** @internal Test-only: reset the cached slug so fallback paths can be tested. */
export function _resetSlugCacheForTesting(): void {
  cachedSlug.ops = null;
  cachedSlug.customer = null;
}

/** @internal Test-only: reset the in-memory installation token cache. */
export function _resetTokenCacheForTesting(): void {
  tokenCache.clear();
}

// ---------------------------------------------------------------------------
// GitHub API helpers
// ---------------------------------------------------------------------------

const GITHUB_API = "https://api.github.com";
const GITHUB_FETCH_TIMEOUT_MS = 15_000;
// Template-generate clones a repo server-side; tail latency exceeds /repos
// create. Bumped to 30s to avoid clipping legitimate generates that succeed
// server-side but time out client-side (and would 422 on user retry).
const GITHUB_GENERATE_TIMEOUT_MS = 30_000;

// GitHub username/org slug rules: 1-39 chars, alphanumerics and hyphens, no
// leading/trailing hyphens. Defense-in-depth — values from getInstallationAccount
// are GitHub-controlled but we don't trust upstream regressions.
const GITHUB_LOGIN_RE = /^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,38})$/;

/**
 * Login shape accepted by the authorization helpers: letters, digits, hyphen
 * and underscore, up to 100 characters (managed-user logins contain `_`).
 * GITHUB_LOGIN_RE above is intentionally unchanged.
 */
const HELPER_LOGIN_RE = /^[A-Za-z0-9][A-Za-z0-9_-]{0,99}$/;

// GitHub's GET /app/installations returns `SimpleUser | Enterprise | null` for
// `account` (EMU logins may contain `_` and Enterprise accounts omit `login`/
// `type`). Keep `login`/`type` nullable+optional here so an unrelated third-
// party EMU or Enterprise installation cannot poison the whole page, while
// rejecting malformed shapes (e.g. numeric `login`, null array elements).
const AppInstallationSummarySchema = z.object({
  id: z.int().positive(),
  account: z
    .object({
      id: z.int().positive().optional(),
      login: z.string().regex(HELPER_LOGIN_RE).nullable().optional(),
      type: z.string().min(1).nullable().optional(),
    })
    .nullable(),
  suspended_at: z.string().nullable().optional(),
});

type AppInstallationSummary = z.infer<typeof AppInstallationSummarySchema>;

export function assertInstallationKindAllowed(
  kind: AppKind,
  installationId: number,
): Promise<void> {
  switch (kind) {
    case "customer":
      return assertCustomerInstallationBound(installationId);
    case "ops":
      return assertOpsInstallationAllowed(installationId);
    default: {
      const unreachable: never = kind;
      return unreachable;
    }
  }
}

export async function awaitWithSignal<T>(
  promise: Promise<T>,
  signal?: AbortSignal,
): Promise<T> {
  const safePromise = Promise.resolve(promise);
  if (!signal) {
    return await safePromise;
  }
  if (signal.aborted) {
    void safePromise.catch(() => {});
    throw signal.reason instanceof Error
      ? signal.reason
      : new DOMException("Aborted", "AbortError");
  }
  // Avoid unhandled rejection if the caller signal aborts first; the
  // shared binding lookup completes cleanly in the background for other waiters.
  void safePromise.catch(() => {});
  let onAbort: (() => void) | undefined;
  try {
    return await Promise.race([
      safePromise,
      new Promise<never>((_, reject) => {
        onAbort = () =>
          reject(
            signal.reason instanceof Error
              ? signal.reason
              : new DOMException("Aborted", "AbortError"),
          );
        signal.addEventListener("abort", onAbort, { once: true });
      }),
    ]);
  } finally {
    if (onAbort) signal.removeEventListener("abort", onAbort);
  }
}

function installationEligible(
  kind: AppKind,
  installation: AppInstallationSummary,
): boolean {
  const accountId = installation.account?.id;
  switch (kind) {
    case "ops":
      return (
        typeof accountId === "number" &&
        isAllowedOpsInstallationAccount(accountId) &&
        installation.suspended_at == null
      );
    case "customer":
      return (
        typeof accountId === "number" &&
        isAllowedCustomerInstallationAccount(accountId, installation.id) &&
        installation.suspended_at == null
      );
    default: {
      const unreachable: never = kind;
      return unreachable;
    }
  }
}

async function githubFetch(
  url: string,
  options: RequestInit & { timeoutMs?: number } = {},
): Promise<Response> {
  // Egress pin (CodeQL #234 / #8857): every credential-bearing request goes to
  // api.github.com and only there — covers plumbed `url` params such as
  // postRepoCreate's, not just the `${GITHUB_API}/…` literal call sites
  // (server/github-url.ts › githubEgressUrl, which also mirrors the refusal to
  // pino + Sentry so this arm shares the url-refused liveness signal).
  url = githubEgressUrl(url, "github-app");
  // An optional caller `signal` (e.g. a per-request deadline shared by every
  // GitHub check in one request) is combined with the per-call timeout, so
  // either one aborts the request. Existing callers pass no signal and keep
  // the timeout-only behaviour.
  const { timeoutMs, signal: callerSignal, ...rest } = options;
  const timeoutSignal = AbortSignal.timeout(timeoutMs ?? GITHUB_FETCH_TIMEOUT_MS);
  const signal = callerSignal
    ? AbortSignal.any([callerSignal, timeoutSignal])
    : timeoutSignal;
  // The initial request URL is egress-pinned to https://api.github.com by
  // githubEgressUrl above (throws on any other origin), so alert #268 is a
  // false positive — the query cannot model a throwing hostname pin as a
  // sanitizer. The annotation must stay on the line directly above the fetch
  // (github-url.test.ts › suppression sentinel).
  // codeql[js/request-forgery]
  const response = await fetch(url, {
    ...rest,
    signal,
    headers: {
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      ...options.headers,
    },
  });
  return response;
}

// ---------------------------------------------------------------------------
// Installation account lookup
// ---------------------------------------------------------------------------

const InstallationSuspendedAtSchema = z.string().nullable().optional();

interface InstallationDetails {
  account: InstallationAccount;
  /** Raw `suspended_at` when it parsed; `null` when absent or null. */
  suspendedAt: string | null;
  /**
   * True when `suspended_at` is a timestamp OR does not parse. The new
   * authorization checks treat an unparseable value as suspended.
   */
  suspended: boolean;
}

/**
 * Fetch an installation (GET /app/installations/{id}, App JWT) and return its
 * account plus suspension state. Non-exported: `getInstallationAccount` keeps
 * its exported type for its existing callers.
 *
 * `opts.retry` routes the read through `fetchWithTransientRetry` (5xx / network
 * retried, redirects not followed) for the authorization checks; without it
 * the read is the single fetch `getInstallationAccount` has always made.
 * Throws `InstallationError` (NOT_FOUND / NO_ACCOUNT / FETCH_FAILED); any other
 * throw (network, abort, JWT signing) propagates.
 */
async function getInstallationDetails(
  kind: AppKind,
  installationId: number,
  opts: { signal?: AbortSignal; retry?: boolean } = {},
): Promise<InstallationDetails> {
  const url = `${GITHUB_API}/app/installations/${installationId}`;
  let response: Response;
  if (opts.retry) {
    const res = await fetchWithTransientRetry(
      url,
      () => ({ headers: { Authorization: `Bearer ${createAppJwt(kind)}` } }),
      { signal: opts.signal },
    );
    if (res === "exhausted") {
      throw new InstallationError("Failed to fetch installation: exhausted", "FETCH_FAILED");
    }
    response = res;
  } else {
    const jwt = createAppJwt(kind);
    response = await githubFetch(url, {
      headers: { Authorization: `Bearer ${jwt}` },
      ...(opts.signal ? { signal: opts.signal } : {}),
    });
  }

  if (!response.ok) {
    if (response.status === 404) {
      throw new InstallationError("Installation not found", "NOT_FOUND");
    }
    throw new InstallationError(
      `Failed to fetch installation: ${response.status}`,
      "FETCH_FAILED",
    );
  }

  const data = (await response.json()) as {
    account?: InstallationAccount;
    suspended_at?: unknown;
  };
  if (!data.account?.login) {
    throw new InstallationError("Installation has no account", "NO_ACCOUNT");
  }
  if (!GITHUB_LOGIN_RE.test(data.account.login)) {
    throw new InstallationError(
      `Installation account login does not match GitHub login format: ${data.account.login.slice(0, 50)}`,
      "NO_ACCOUNT",
    );
  }
  const parsedSuspendedAt = InstallationSuspendedAtSchema.safeParse(data.suspended_at);
  const suspendedAt = parsedSuspendedAt.success ? (parsedSuspendedAt.data ?? null) : null;
  return {
    account: data.account,
    suspendedAt,
    suspended: !parsedSuspendedAt.success || suspendedAt !== null,
  };
}

/**
 * Fetch the account (user or org) that owns a GitHub App installation.
 * Used by verifyInstallationOwnership and createRepo to determine
 * whether the installation is on a user account or an organization.
 */
export async function getInstallationAccount(
  kind: AppKind,
  installationId: number,
): Promise<InstallationAccount> {
  switch (kind) {
    case "ops":
      await assertOpsInstallationAllowed(installationId);
      break;
    case "customer":
      break;
    default: {
      const unreachable: never = kind;
      return unreachable;
    }
  }
  return (await getInstallationDetails(kind, installationId)).account;
}

// ---------------------------------------------------------------------------
// Installation ownership verification
// ---------------------------------------------------------------------------

type VerifyRefusalReason =
  | "not-found"
  | "no-account"
  | "invalid-login"
  | "suspended"
  | "org-not-member"
  | "personal-not-owner"
  | "not-bound";
type VerifyFaultReason =
  | "installation-fetch-failed"
  | "token-mint-failed"
  | "membership-indeterminate";

/**
 * Verify that a GitHub App installation belongs to the expected user:
 * GET /app/installations/{id} (App JWT), then either a case-insensitive
 * account-login match (personal) or a confirmed org membership (org).
 *
 * Contract (authorization hardening on the repo-setup path):
 *   - a suspended installation is refused before any token mint;
 *   - every refusal returns the one {@link INSTALLATION_REFUSAL_ERROR} 403 body,
 *     every upstream fault the one {@link INSTALLATION_FAULT_ERROR} 502 body;
 *   - the reason is logged here only (warn for refusals, error + a message-path
 *     Sentry event for faults) and never returned;
 *   - it never throws.
 */
export async function verifyInstallationOwnership(
  kind: AppKind,
  installationId: number,
  expectedLogin: string,
  signal?: AbortSignal,
): Promise<VerifyResult> {
  const refuse = (reason: VerifyRefusalReason): VerifyResult => {
    log.warn({ installationId, reason }, "Installation ownership refused");
    switch (kind) {
      case "customer":
        return {
          verified: false,
          status: 403,
          error: INSTALLATION_REFUSAL_ERROR,
          code: "installation_not_bound",
        };
      case "ops":
        return {
          verified: false,
          status: 403,
          error: INSTALLATION_REFUSAL_ERROR,
        };
      default: {
        const unreachable: never = kind;
        return unreachable;
      }
    }
  };
  const fault = (reason: VerifyFaultReason, err?: unknown): VerifyResult => {
    log.error(
      { installationId, reason, ...(err ? { errMessage: (err as Error)?.message } : {}) },
      "Installation ownership could not be verified",
    );
    reportSilentFallback(null, {
      feature: "github-app",
      op: "verify-installation-ownership",
      tags: { reason },
      extra: { installationId },
      message: "installation ownership could not be verified",
    });
    return { verified: false, status: 502, error: INSTALLATION_FAULT_ERROR };
  };

  try {
    if (!HELPER_LOGIN_RE.test(expectedLogin)) return refuse("invalid-login");
    if (signal?.aborted) return fault("installation-fetch-failed");
    try {
      await awaitWithSignal(assertInstallationKindAllowed(kind, installationId), signal);
    } catch (err) {
      if (signal?.aborted) return fault("installation-fetch-failed");
      if (isInstallationBindingRefusalError(err)) return refuse("not-bound");
      throw err;
    }

    let details: InstallationDetails;
    try {
      details = await getInstallationDetails(kind, installationId, { signal });
    } catch (err) {
      if (signal?.aborted) return fault("installation-fetch-failed");
      if (err instanceof InstallationError) {
        if (err.code === "NOT_FOUND") return refuse("not-found");
        if (err.code === "NO_ACCOUNT") return refuse("no-account");
      }
      return fault("installation-fetch-failed", err);
    }

    // Checked before any token mint.
    if (details.suspended) return refuse("suspended");

    const { account } = details;
    if (account.type === "Organization") {
      let token: string;
      try {
        token = await generateInstallationToken(kind, installationId, { signal });
      } catch (err) {
        if (signal?.aborted) return fault("token-mint-failed");
        if (isInstallationBindingRefusalError(err)) return refuse("not-bound");
        return fault("token-mint-failed", err);
      }
      const outcome = await probeOrgMembership(account.login, expectedLogin, token, signal);
      switch (outcome) {
        case "member":
          return { verified: true };
        case "not-member":
          return refuse("org-not-member");
        case "indeterminate":
          return fault("membership-indeterminate");
        default: {
          const unreachable: never = outcome;
          return unreachable;
        }
      }
    }

    // GitHub logins are case-insensitive.
    return account.login.toLowerCase() === expectedLogin.toLowerCase()
      ? { verified: true }
      : refuse("personal-not-owner");
  } catch (err) {
    return fault("installation-fetch-failed", err);
  }
}

// ---------------------------------------------------------------------------
// Installation discovery (auto-detect existing installs)
// ---------------------------------------------------------------------------

/**
 * Find a GitHub App installation for a given user login.
 *
 * First checks GET /users/{login}/installation for a personal installation.
 * If not found, iterates all app installations to find org installations
 * where the user is a member. Returns the installation ID if found, null
 * otherwise. Delegates to {@link findInstallationForLoginDetailed}.
 */
export async function findInstallationForLogin(
  kind: AppKind,
  githubLogin: string,
): Promise<number | null> {
  return (await findInstallationForLoginDetailed(kind, githubLogin)).installationId;
}

/**
 * {@link findInstallationForLogin} plus a `degraded` flag, set on every fault
 * the plain form swallows: a non-404 personal lookup, a failed installation
 * list, a token-mint failure for an org, and an inconclusive org probe.
 * `degraded` lets an empty answer be told apart from a clean "no install".
 */
export async function findInstallationForLoginDetailed(
  kind: AppKind,
  githubLogin: string,
  signal?: AbortSignal,
): Promise<{ installationId: number | null; degraded: boolean }> {
  const jwt = createAppJwt(kind);
  let degraded = false;

  // 1. Check personal account installation
  const response = await githubFetch(
    `${GITHUB_API}/users/${encodeURIComponent(githubLogin)}/installation`,
    { headers: { Authorization: `Bearer ${jwt}` }, ...(signal ? { signal } : {}) },
  );

  let ineligiblePersonalId: number | null = null;
  if (response.ok) {
    const data = (await response.json()) as {
      id?: number;
      account?: { id?: number; login?: string; type?: string } | null;
      suspended_at?: string | null;
    };
    if (typeof data.id === "number") {
      switch (kind) {
        case "ops":
          if (
            data.account != null &&
            typeof data.account.id === "number" &&
            isAllowedOpsInstallationAccount(data.account.id) &&
            data.suspended_at == null
          ) {
            return { installationId: data.id, degraded: false };
          }
          // Disallowed or suspended ops personal installs must never surface via
          // ineligiblePersonalId fallback.
          break;
        case "customer":
          if (
            data.account != null &&
            typeof data.account.id === "number" &&
            isAllowedCustomerInstallationAccount(data.account.id, data.id) &&
            data.suspended_at == null
          ) {
            return { installationId: data.id, degraded: false };
          }
          // Ineligible personal install on customer kind: check org installations
          // first so a bound org member is never shadowed by a personal install.
          // Preserve the ineligible personal ID as a fallback so a user who ONLY
          // has an unbound personal install still reaches the typed refusal.
          ineligiblePersonalId = data.id;
          break;
        default: {
          const unreachable: never = kind;
          return unreachable;
        }
      }
    }
  } else if (response.status !== 404) {
    degraded = true;
    log.warn(
      { status: response.status },
      "Unexpected status from /users/{login}/installation",
    );
  }

  // 2. Check org installations — iterate all app installations and look for
  //    orgs where the user is a member
  const org = await findOrgInstallationForUser(kind, jwt, githubLogin, signal);
  if (org.installationId !== null) {
    return { installationId: org.installationId, degraded: degraded || org.degraded };
  }
  return { installationId: ineligiblePersonalId, degraded: degraded || org.degraded };
}

// ---------------------------------------------------------------------------
// Org-membership probe (transient-robust, fail-closed)
//
// feat-one-shot-concierge-gh-403-self-heal (Bug A). A bare `status === 204`
// check collapses a genuine 404/302 ("not a member" → correctly deny) and a
// TRANSIENT 5xx / AbortSignal.timeout throw into the SAME "deny" outcome — so
// an ENTITLED org member is wrongly denied promotion (kept on the wrong
// installation → 403) purely because GitHub's /orgs/{org}/members/{login}
// endpoint 5xx'd or timed out for ~3s. Classify into three outcomes and retry
// ONLY the transient class, reusing the canonical backoff idiom from
// server/github-api.ts (isRetryable already classifies the AbortSignal.timeout
// DOMException + undici network codes as retryable).
//
// SECURITY (fail-closed): the retry gates an AUTHORIZATION decision, so a
// post-retry `indeterminate` DENIES promotion (only a confirmed 204 grants).
// Narrowing the false-negative must NOT widen the entitlement gate. No token
// value is ever logged (hr-github-app-auth-not-pat).
// ---------------------------------------------------------------------------

// Match the sibling install-token retry constants (INSTALL_TOKEN_MAX_RETRIES=2,
// INSTALL_TOKEN_BASE_DELAY_MS=1_000, defined later in this file) so the three
// retry sites stay consistent. Literals (not the named constants) to avoid a
// temporal-dead-zone reference — those consts are declared further down.
const MEMBER_PROBE_MAX_RETRIES = 2; // 3 total attempts
const MEMBER_PROBE_BASE_DELAY_MS = 1_000; // 1s, 2s

export type MembershipProbeOutcome = "member" | "not-member" | "indeterminate";

/**
 * Probe whether `githubLogin` is a member of org `owner`, using the org
 * installation's token (carries members:read). Returns a 3-value outcome:
 *   - `member`        — 204 (the ONLY path that grants promotion)
 *   - `not-member`    — 404 / 302 (authoritative; NOT retried — a definitive
 *                       answer; retrying it is a pure latency tax)
 *   - `indeterminate` — transient 5xx / thrown timeout/network (retried up to
 *                       MEMBER_PROBE_MAX_RETRIES), or any other non-authoritative
 *                       status (e.g. 403) after retries. Fail-closed: the caller
 *                       must DENY promotion on `indeterminate`.
 *
 * An optional `signal` (a caller deadline) is combined with the per-call
 * timeout; once it aborts the probe stops retrying and returns `indeterminate`.
 */
export async function probeOrgMembership(
  owner: string,
  githubLogin: string,
  installationToken: string,
  signal?: AbortSignal,
): Promise<MembershipProbeOutcome> {
  const url = `${GITHUB_API}/orgs/${encodeURIComponent(owner)}/members/${encodeURIComponent(githubLogin)}`;
  for (let attempt = 0; attempt <= MEMBER_PROBE_MAX_RETRIES; attempt++) {
    if (signal?.aborted) return "indeterminate";
    let response: Response;
    try {
      response = await githubFetch(url, {
        headers: { Authorization: `token ${installationToken}` },
        ...(signal ? { signal } : {}),
        // Do NOT follow the 302 GitHub returns for "requester not visible as an
        // org member" — following it lands on /public_members and turns one
        // authoritative deny into a second probe. Surface 302 as not-member,
        // matching verifyInstallationOwnership's redirect:"manual" precedent.
        redirect: "manual",
      });
    } catch (err) {
      // AbortSignal.timeout fires a DOMException; undici network errors throw.
      // Retry the transient class, else fail-closed → indeterminate.
      if (!signal?.aborted && attempt < MEMBER_PROBE_MAX_RETRIES && isRetryable(err)) {
        await abortableDelay(MEMBER_PROBE_BASE_DELAY_MS * 2 ** attempt, signal);
        continue;
      }
      return "indeterminate";
    }

    if (response.status === 204) return "member";
    // 404 = not a member; 302 = requester not visible as org member. Both are
    // authoritative — drain and return WITHOUT retrying.
    if (response.status === 404 || response.status === 302) {
      await response.text().catch(() => {});
      return "not-member";
    }
    // Drain before any sleep/return to avoid socket keep-alive leaks.
    await response.text().catch(() => {});
    // 5xx = transient → retry. Anything else (403, …) → indeterminate (no retry).
    if (response.status >= 500 && attempt < MEMBER_PROBE_MAX_RETRIES) {
      await abortableDelay(MEMBER_PROBE_BASE_DELAY_MS * 2 ** attempt, signal);
      continue;
    }
    return "indeterminate";
  }
  return "indeterminate";
}

const MAX_INSTALLATIONS_PAGES = 10;
const MAX_LINK_HEADER_CHARS = 4_096;
const ORG_PROBE_CONCURRENCY = 5;

type ParsedNextLink =
  | { status: "none" }
  | { status: "next"; url: string }
  | { status: "invalid" };

function parseNextLinkUrl(linkHeader: string | null): ParsedNextLink {
  if (!linkHeader) return { status: "none" };
  if (linkHeader.length > MAX_LINK_HEADER_CHARS) return { status: "invalid" };
  for (const segment of linkHeader.split(",")) {
    const match = /^\s*<([^>\s]+)>\s*;(.*)$/.exec(segment);
    if (!match) continue;
    const [, rawUrl, params] = match;
    if (!/(?:^|;)\s*rel\s*=\s*(?:"[^"]*\bnext\b[^"]*"|next(?:\s*;|\s*$))/i.test(params)) {
      continue;
    }
    try {
      // Delegate origin, userinfo, backslash, fragment, control-char, and
      // literal/percent-encoded dot-segment checks to the shared egress guard
      // so hostile Link headers fail cleanly without Sentry url-refused noise.
      const canonicalHref = assertGithubApiAbsoluteUrl(rawUrl);
      const parsed = new URL(canonicalHref);
      if (parsed.pathname !== "/app/installations") {
        return { status: "invalid" };
      }
      return { status: "next", url: canonicalHref };
    } catch {
      return { status: "invalid" };
    }
  }
  return { status: "none" };
}

async function listAppInstallations(
  kind: AppKind,
  jwt: string,
  signal?: AbortSignal,
  stopWhen?: (accumulated: readonly AppInstallationSummary[]) => boolean,
): Promise<{
  installations: AppInstallationSummary[];
  degraded: boolean;
  truncated: boolean;
}> {
  const installations: AppInstallationSummary[] = [];
  const seenUrls = new Set<string>();
  let nextUrl = `${GITHUB_API}/app/installations?per_page=100`;

  for (let pageIndex = 0; pageIndex < MAX_INSTALLATIONS_PAGES; pageIndex += 1) {
    if (signal?.aborted) {
      return { installations, degraded: true, truncated: false };
    }
    if (seenUrls.has(nextUrl)) {
      log.warn({ kind, pageIndex }, "Cycle detected in /app/installations pagination");
      return { installations, degraded: true, truncated: false };
    }
    seenUrls.add(nextUrl);

    let response: Response;
    try {
      response = await githubFetch(nextUrl, {
        headers: { Authorization: `Bearer ${jwt}` },
        redirect: "manual",
        ...(signal ? { signal } : {}),
      });
    } catch (err) {
      log.warn(
        { kind, errMessage: err instanceof Error ? err.message : String(err) },
        "Failed to list app installations",
      );
      return { installations, degraded: true, truncated: false };
    }

    // Check `typeof response.status === "number"` to stay compatible with
    // legacy statusless Vitest fetch mocks while rejecting real non-200s (e.g. 3xx).
    if (
      !response.ok ||
      (typeof response.status === "number" && response.status !== 200)
    ) {
      await response.body?.cancel().catch(() => {});
      log.warn(
        { kind, status: response.status },
        "Failed to list app installations",
      );
      return { installations, degraded: true, truncated: false };
    }

    let rawPage: unknown;
    try {
      rawPage = await response.json();
    } catch (err) {
      log.warn(
        { kind, errMessage: err instanceof Error ? err.message : String(err) },
        "Malformed JSON from /app/installations",
      );
      return { installations, degraded: true, truncated: false };
    }

    const parsedPage = z.array(AppInstallationSummarySchema).safeParse(rawPage);
    if (!parsedPage.success) {
      log.warn({ kind }, "Malformed payload from /app/installations");
      return { installations, degraded: true, truncated: false };
    }

    installations.push(...parsedPage.data);

    if (stopWhen?.(installations)) {
      return { installations, degraded: false, truncated: false };
    }

    // Guard `headers?.get` for legacy headerless Vitest fetch mocks.
    const linkHeader =
      typeof response.headers?.get === "function"
        ? response.headers.get("link")
        : null;
    const parsedNext = parseNextLinkUrl(linkHeader);
    switch (parsedNext.status) {
      case "invalid":
        log.warn({ kind, pageIndex }, "Invalid Link header from /app/installations");
        return { installations, degraded: true, truncated: false };
      case "none":
        return { installations, degraded: false, truncated: false };
      case "next":
        nextUrl = parsedNext.url;
        break;
      default: {
        const _exhaustive: never = parsedNext;
        return _exhaustive;
      }
    }
  }

  log.warn(
    { kind, maxPages: MAX_INSTALLATIONS_PAGES },
    "/app/installations pagination cap reached",
  );
  return { installations, degraded: false, truncated: true };
}

/**
 * Iterate all app installations looking for org installations where the
 * given user is a member. Returns the first matching installation ID, plus a
 * `degraded` flag set when the list failed, a token mint failed, or a
 * membership probe was inconclusive.
 */
async function findOrgInstallationForUser(
  kind: AppKind,
  jwt: string,
  githubLogin: string,
  signal?: AbortSignal,
): Promise<{ installationId: number | null; degraded: boolean }> {
  const list = await listAppInstallations(kind, jwt, signal);
  if (list.degraded && list.installations.length === 0) {
    return { installationId: null, degraded: true };
  }

  const orgInstallations = list.installations.filter(
    (i) => i.account?.type === "Organization" && installationEligible(kind, i),
  );

  let degraded = list.degraded || list.truncated;
  for (const inst of orgInstallations) {
    if (!inst.account?.login) continue;
    // Past the caller's deadline the remaining orgs are unchecked, not absent.
    if (signal?.aborted) {
      degraded = true;
      break;
    }
    // Use installation token (not App JWT) for org membership check —
    // GET /orgs/{org}/members/{user} requires members:read permission
    let installationToken: string;
    try {
      installationToken = await generateInstallationToken(kind, inst.id, { signal });
    } catch (err) {
      log.warn(
        { err, installationId: inst.id },
        "Failed to generate installation token for membership check",
      );
      degraded = true;
      continue;
    }

    // Transient-robust, fail-closed membership probe (Bug A). A transient 5xx /
    // timeout on one org no longer silently skips an entitled org — it retries
    // first; only a confirmed `member` returns the install.
    const outcome = await probeOrgMembership(
      inst.account.login,
      githubLogin,
      installationToken,
      signal,
    );
    if (outcome === "member") {
      log.info(
        { githubLogin, orgLogin: inst.account.login, installationId: inst.id },
        "Found org installation for user",
      );
      return { installationId: inst.id, degraded };
    }
    if (outcome === "indeterminate") degraded = true;
  }

  return { installationId: null, degraded };
}

/** Reason a pre-redirect customer eligibility check stayed fail-open. */
export type PreRedirectIndeterminateReason =
  | "invalid_login"
  | "config_degraded"
  | "credentials_unavailable"
  | "installations_fetch_failed"
  | "installations_truncated"
  | "membership_probe_failed"
  | "uninstalled_allowed_account";

/** Outcome of {@link checkCustomerPreRedirectEligibility}. */
export type CustomerPreRedirectEligibilityResult =
  | { status: "eligible" }
  | { status: "not_eligible" }
  | { status: "indeterminate"; reason: PreRedirectIndeterminateReason };

/**
 * Determine whether `githubLogin` can connect via the customer GitHub App
 * BEFORE redirecting the user to GitHub App installation.
 *
 * Returns `not_eligible` ONLY when:
 *   1. `githubLogin` is well-formed and customer Gate-A config is non-degraded;
 *   2. paginated `GET /app/installations` via the customer App JWT completes
 *      without fault or truncation;
 *   3. every account in `DOGFOOD_ACCOUNT_IDS ∪ activeGateA.byAccountId` already
 *      has an active non-suspended bound customer App installation; AND
 *   4. `githubLogin` matches none of those bound personal/org accounts (with
 *      zero degraded membership probes).
 *
 * Fails open (`indeterminate`) in every other case so a first-time Gate-A
 * partner or an upstream outage is never falsely blocked pre-redirect;
 * `POST /api/repo/install` stays fail-closed after installation. Never falls
 * back to `"ops"`.
 */
export async function checkCustomerPreRedirectEligibility(
  kind: "customer",
  githubLogin: string,
  signal?: AbortSignal,
): Promise<CustomerPreRedirectEligibilityResult> {
  if (!HELPER_LOGIN_RE.test(githubLogin)) {
    return { status: "indeterminate", reason: "invalid_login" };
  }

  const snapshot = getAllowedCustomerAccountSnapshot();
  if (snapshot.configDegraded) {
    return { status: "indeterminate", reason: "config_degraded" };
  }

  let jwt: string;
  try {
    jwt = createAppJwt(kind);
  } catch (err) {
    if (!(err instanceof AppCredentialsMissingError)) {
      reportSilentFallback(
        {
          name: err instanceof Error ? err.name : typeof err,
          message: err instanceof Error ? err.message : String(err),
        },
        {
          feature: "github-app",
          op: "app-credentials-invalid",
          tags: { kind: "customer" },
          message:
            "Customer GitHub App credentials unusable during pre-redirect eligibility check",
        },
      );
    }
    return { status: "indeterminate", reason: "credentials_unavailable" };
  }

  const targetLogin = githubLogin.toLowerCase();
  const coveredAccountIds = new Set<number>();
  let scannedIndex = 0;

  const stopWhen = (accumulated: readonly AppInstallationSummary[]): boolean => {
    for (; scannedIndex < accumulated.length; scannedIndex += 1) {
      const inst = accumulated[scannedIndex];
      if (!installationEligible(kind, inst)) continue;
      const account = inst.account;
      if (typeof account?.id === "number" && snapshot.accountIds.has(account.id)) {
        coveredAccountIds.add(account.id);
      }
      // Early-exit immediately when a bound active personal account already matches.
      if (
        account?.type === "User" &&
        typeof account.login === "string" &&
        account.login.toLowerCase() === targetLogin
      ) {
        return true;
      }
    }
    return coveredAccountIds.size === snapshot.accountIds.size;
  };

  const list = await listAppInstallations(kind, jwt, signal, stopWhen);
  if (list.degraded) {
    return { status: "indeterminate", reason: "installations_fetch_failed" };
  }
  if (list.truncated) {
    return { status: "indeterminate", reason: "installations_truncated" };
  }

  const eligibleInstallations = list.installations.filter((inst) =>
    installationEligible(kind, inst),
  );
  const orgCandidates: Array<{ id: number; login: string }> = [];
  let probeDegraded = false;

  for (const inst of eligibleInstallations) {
    const account = inst.account;
    if (!account || typeof account.login !== "string" || typeof account.type !== "string") {
      probeDegraded = true;
      continue;
    }
    if (account.type === "User") {
      if (account.login.toLowerCase() === targetLogin) {
        return { status: "eligible" };
      }
      continue;
    }
    if (account.type === "Organization") {
      orgCandidates.push({ id: inst.id, login: account.login });
      continue;
    }
    probeDegraded = true;
  }

  if (orgCandidates.length > 0) {
    const matchController = new AbortController();
    const probeSignal = signal
      ? AbortSignal.any([signal, matchController.signal])
      : matchController.signal;
    let matched = false;
    let nextCandidateIndex = 0;

    const workerCount = Math.min(ORG_PROBE_CONCURRENCY, orgCandidates.length);
    await Promise.all(
      Array.from({ length: workerCount }, async () => {
        while (!matched) {
          const idx = nextCandidateIndex;
          nextCandidateIndex += 1;
          if (idx >= orgCandidates.length) return;
          if (probeSignal.aborted) {
            if (!matched) probeDegraded = true;
            return;
          }
          const org = orgCandidates[idx];
          let installationToken: string;
          try {
            installationToken = await generateInstallationToken(kind, org.id, {
              permissions: { members: "read" },
              signal: probeSignal,
            });
          } catch (err) {
            if (!matched) {
              if (!probeSignal.aborted) {
                log.warn(
                  { err, installationId: org.id },
                  "Failed to generate installation token for pre-redirect eligibility check",
                );
              }
              probeDegraded = true;
            }
            continue;
          }
          const outcome = await probeOrgMembership(
            org.login,
            githubLogin,
            installationToken,
            probeSignal,
          );
          switch (outcome) {
            case "member":
              matched = true;
              matchController.abort();
              return;
            case "not-member":
              break;
            case "indeterminate":
              if (!matched) probeDegraded = true;
              break;
            default: {
              const _exhaustive: never = outcome;
              return _exhaustive;
            }
          }
        }
      }),
    );

    if (matched) {
      return { status: "eligible" };
    }
  }

  if (probeDegraded) {
    return { status: "indeterminate", reason: "membership_probe_failed" };
  }

  for (const allowedAccountId of snapshot.accountIds) {
    if (!coveredAccountIds.has(allowedAccountId)) {
      return { status: "indeterminate", reason: "uninstalled_allowed_account" };
    }
  }

  return { status: "not_eligible" };
}

/**
 * Find the GitHub App installation whose ACCOUNT LOGIN equals `login`
 * (case-insensitive) — i.e. the installation that OWNS that account's repos.
 *
 * This disambiguates the wrong-installation 403 root cause
 * (feat-one-shot-concierge-gh-403): a repo owned by an org can be reachable by
 * BOTH the org's installation (full grant, `issues: write`) and a cross-account
 * personal/collaborator installation (reduced grant, `issues: read`). A read
 * probe (`checkRepoAccess`) passes for BOTH, so it cannot tell them apart —
 * only the account-login match deterministically selects the owning install
 * that carries the full grant. Passing the repo OWNER here yields the
 * installation that can actually create issues, push, etc.
 *
 * Single `GET /app/installations` call (App JWT). Returns null when no account
 * matches or the listing degrades — the caller keeps its existing installation
 * (graceful: never block a dispatch on this probe). This is installation
 * SELECTION, never a permission change — the owning grant already exists.
 */
export async function findInstallationByAccountLogin(
  kind: AppKind,
  login: string,
): Promise<number | null> {
  const jwt = createAppJwt(kind);
  // Single page of 100 (`findOrgInstallationForUser` now paginates up to 10
  // pages via `listAppInstallations`). If the App ever exceeds 100
  // installations, an owner install on a later page is missed (returns null →
  // caller keeps its installation, fail-safe). Revisit with `listAppInstallations`
  // if the App scales past that.
  const response = await githubFetch(
    `${GITHUB_API}/app/installations?per_page=100`,
    { headers: { Authorization: `Bearer ${jwt}` } },
  );

  if (!response.ok) {
    log.warn(
      { status: response.status, login },
      "Failed to list app installations for account-login match",
    );
    return null;
  }

  const installations = (await response.json()) as AppInstallationSummary[];
  const target = login.toLowerCase();
  const match = installations.find(
    (i) =>
      installationEligible(kind, i) &&
      i.account?.login?.toLowerCase() === target,
  );
  return match?.id ?? null;
}

/**
 * Resolve the repo-OWNER's installation for `owner/...`, but ONLY when the
 * dispatching user (`githubLogin`) is ENTITLED to act through it. Returns the
 * installation id on entitlement, else null.
 *
 * Why the entitlement gate (security — feat-one-shot-concierge-gh-403, P1):
 * `findInstallationByAccountLogin` alone would let an OUTSIDE read-only
 * collaborator on an org repo (who can connect it — the read probe passes) be
 * promoted to the org's WRITE-capable installation, a cross-tenant privilege
 * escalation (the installation token acts as the APP with the org's full grant,
 * independent of the user's personal repo permission). Entitlement holds when:
 *   - the owner account IS the user's own account (personal repo — no escalation), OR
 *   - the user is a verified MEMBER of the owner org
 *     (`GET /orgs/{owner}/members/{login}` → 204, the same check
 *     `findOrgInstallationForUser` uses; the owner install carries members:read).
 * A non-member gets null → the caller keeps its current installation and the
 * honest 403 surfaces, rather than silently gaining write it was never granted.
 */
/**
 * Why the promotion was (or was not) granted. Surfaced to the orchestration
 * (cc-dispatcher) so a DENY/SKIP becomes a queryable Sentry event rather than
 * an observability-dark silent keep (feat-one-shot-concierge-gh-403-self-heal,
 * Bug B). `installationId !== null` only on `personal-repo` / `member`.
 */
export type RepoOwnerPromotionOutcome =
  | "no-github-login"
  | "no-owner-install"
  | "personal-repo"
  | "member"
  | "not-member"
  | "indeterminate"
  | "token-mint-failed";

export interface RepoOwnerInstallationResolution {
  /** The entitled owner installation id, or null when promotion is denied. */
  installationId: number | null;
  outcome: RepoOwnerPromotionOutcome;
}

export async function findRepoOwnerInstallationForUser(
  kind: AppKind,
  owner: string,
  githubLogin: string | null,
): Promise<RepoOwnerInstallationResolution> {
  if (!githubLogin)
    return { installationId: null, outcome: "no-github-login" };

  const ownerInstall = await findInstallationByAccountLogin(kind, owner);
  if (ownerInstall === null)
    return { installationId: null, outcome: "no-owner-install" };

  // Personal repo (owner is the user's own account) — no escalation possible.
  if (owner.toLowerCase() === githubLogin.toLowerCase())
    return { installationId: ownerInstall, outcome: "personal-repo" };

  // Org repo — require verified org membership before promoting. Mint the
  // owner install's token (members:read) and probe membership.
  let installationToken: string;
  try {
    installationToken = await generateInstallationToken(kind, ownerInstall);
  } catch (err) {
    log.warn(
      { err, ownerInstall, owner },
      "findRepoOwnerInstallationForUser: token mint failed — denying promotion",
    );
    return { installationId: null, outcome: "token-mint-failed" };
  }

  // Transient-robust, fail-closed (Bug A): the owner install is returned ONLY
  // on a confirmed `member` (204). A post-retry `indeterminate` (transient
  // 5xx/timeout) or an authoritative `not-member` both DENY — keeping the
  // stored install and the honest 403 rather than silently granting write.
  const outcome = await probeOrgMembership(owner, githubLogin, installationToken);
  return outcome === "member"
    ? { installationId: ownerInstall, outcome: "member" }
    : { installationId: null, outcome };
}

// ---------------------------------------------------------------------------
// Token cache (installation tokens are valid for 1 hour)
// ---------------------------------------------------------------------------

// Keyed on installationId AND the requested scope (permissions + repositories),
// NOT installationId alone. A narrowed cron token (#5046) and the broad token
// the ~10 interactive/agent callers mint share the SAME installation id; keying
// on the id alone would return whichever was minted first to BOTH — a silent
// over-privilege (broad caller served a narrow token → 403) OR under-containment
// (narrow caller served the broad token → the narrowing is defeated). The scope
// is folded into the key so differently-scoped requests never collide.
const tokenCache = new Map<string, { token: string; expiresAt: number }>();

const TOKEN_SAFETY_MARGIN_MS = 5 * 60 * 1000; // Refresh 5 minutes early

// Deterministic cache key. An UNSCOPED request (no permissions, no repositories)
// keys under the bare installation id so every existing broad-scope caller keeps
// its current keyspace (zero behavior change). A scoped request appends a stable,
// sorted serialization of the requested permissions + repositories.
function installationTokenCacheKey(
  installationId: number,
  permissions?: Record<string, string>,
  repositories?: string[],
  expectRepository?: string,
): string {
  if (!permissions && !repositories && !expectRepository) return String(installationId);
  // JSON-serialize a normalized, sorted structure (NOT a hand-joined
  // `k=v,…`/`r:…` string) so a permission value or repo name that contains a
  // delimiter can never alias another scope's key — future-proofing for PR-2,
  // which adds more scoped callers (possibly repository_ids / non-soleur repos).
  // The unscoped path stays the bare numeric id, disjoint from every scoped key
  // (those always carry the `|` separator, which a `String(number)` never does).
  const permEntries = permissions
    ? Object.keys(permissions)
        .sort()
        .map((k) => [k, permissions[k]] as const)
    : [];
  const repoList = repositories ? [...repositories].sort() : [];
  // `e` is the checked repository (#12668): a token cached without that check is
  // never served to a request that asks for it.
  return `${installationId}|${JSON.stringify({
    p: permEntries,
    r: repoList,
    ...(expectRepository ? { e: expectRepository } : {}),
  })}`;
}

// ---------------------------------------------------------------------------
// Read-back of a narrow request (#12668)
// ---------------------------------------------------------------------------

/** What GitHub's reply got wrong. Closed: it becomes a Sentry tag. */
type ScopeMismatchCause = "permissions_missing" | "level_not_read" | "level_not_asked" | "repository_mismatch";

/** A request that names permissions and wants every one of them at `read`. */
function isReadOnlyRequest(permissions?: Record<string, string>): boolean {
  const levels = Object.values(permissions ?? {});
  return levels.length > 0 && levels.every((level) => level === "read");
}

/**
 * Compare the reply with what was asked. The rule comes from the request, so no
 * caller can forget it: a read-only request must come back with read levels
 * only; a request for one checked repository that asks for more than read must
 * not come back with a level above read that was not asked for (#14893); and
 * `expectRepository` (lowercase `owner/repo`) must be the only
 * repository the token names. Returns null when the reply is acceptable.
 */
function scopeMismatch(
  data: GitHubInstallationTokenResponse,
  permissions: Record<string, string> | undefined,
  expectRepository: string | undefined,
): ScopeMismatchCause | null {
  if (isReadOnlyRequest(permissions)) {
    const got: unknown = data.permissions;
    if (typeof got !== "object" || got === null || Array.isArray(got)) return "permissions_missing";
    const levels = Object.values(got);
    if (levels.length === 0) return "permissions_missing";
    if (levels.some((level) => level !== "read")) return "level_not_read";
  } else if (expectRepository && permissions) {
    const got: unknown = data.permissions;
    if (typeof got !== "object" || got === null || Array.isArray(got)) return "permissions_missing";
    if (Object.entries(got).some(([name, level]) => level !== "read" && level !== permissions[name])) return "level_not_asked";
  }
  if (expectRepository) {
    const repos: unknown = data.repositories;
    if (!Array.isArray(repos) || repos.length !== 1) return "repository_mismatch";
    const name: unknown = repos[0]?.full_name;
    if (typeof name !== "string" || name.toLowerCase() !== expectRepository) return "repository_mismatch";
  }
  return null;
}

/**
 * Why a mint threw, on the error itself. Never named `status` or `statusCode`:
 * `failureExtra` in cc-github-push.ts reads those and would tell the user to
 * check the app's access on GitHub over a passing mint failure.
 */
export interface MintErrorFields {
  mintStatus?: number;
  mintReason?: "http_error" | "readback_refused";
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

/**
 * Exchange a GitHub App JWT for an installation access token.
 * Tokens are cached in memory and refreshed 5 minutes before expiry.
 *
 * @param installationId GitHub App installation id.
 * @param opts.minRemainingMs Minimum remaining lifetime (ms) the returned
 *   token MUST have. Callers that spawn long-running children (e.g. the
 *   cron-bug-fixer's 50-min claude-eval) pass a floor that exceeds their
 *   wall-clock budget to avoid mid-spawn auth failures when the cache is
 *   warm with a token whose lifetime is less than the budget remaining
 *   (TR9 PR-5 security HIGH-1).
 * @param opts.permissions Optional least-privilege permission subset for the
 *   minted token (e.g. `{ contents: "write", issues: "write" }`). Posted as the
 *   access_tokens body. The GitHub App install-time manifest is the hard ceiling
 *   — this can only narrow WITHIN the granted permissions, never widen. Omit for
 *   the full installation grant. Folded into the cache key (#5046).
 * @param opts.repositories Optional repo-name allowlist (e.g. `["soleur"]`) that
 *   bounds the token to those repositories — a leaked token cannot be replayed
 *   cross-repo. Posted as the access_tokens body. Omit for all installed repos.
 *   Folded into the cache key (#5046).
 * @param opts.expectRepository The one `owner/repo` the token may name (#12668).
 *   GitHub is asked by repository NAME, so only the reply shows the owner. Not
 *   sent to GitHub. Folded into the cache key, lowercase.
 * @throws Error with {@link MintErrorFields} when GitHub refuses, or when a
 *   read-only request or `expectRepository` does not match the reply; the token
 *   is then revoked, never cached and never returned.
 */
// Installation-token mint retry budget. Mirrors the canonical backoff idiom in
// server/github-api.ts (MAX_RETRIES=2, BASE_DELAY_MS=1_000 → 1s, 2s) but retries
// on 401 only (the mint's transient class is JWT-replication/clock-skew, not
// 5xx). 3 total attempts. #122537945.
const INSTALL_TOKEN_MAX_RETRIES = 2;
const INSTALL_TOKEN_BASE_DELAY_MS = 1_000;

export async function generateInstallationToken(
  kind: AppKind,
  installationId: number,
  opts: {
    minRemainingMs?: number;
    permissions?: Record<string, string>;
    repositories?: string[];
    expectRepository?: string;
    /** Caller deadline: aborts the exchange and its 401 backoff. */
    signal?: AbortSignal;
    /** Suppress per-installation WARN/ERROR logs and Sentry emits (counts-only callers). */
    quiet?: boolean;
  } = {},
): Promise<string> {
  const minRemainingMs = opts.minRemainingMs ?? TOKEN_SAFETY_MARGIN_MS;
  const { permissions, repositories, signal, quiet } = opts;
  const expectRepository = opts.expectRepository?.toLowerCase();
  if (signal?.aborted) {
    throw signal.reason instanceof Error
      ? signal.reason
      : new DOMException("Aborted", "AbortError");
  }
  await awaitWithSignal(
    assertInstallationKindAllowed(kind, installationId),
    signal,
  );
  const cacheKey = `${kind}:${installationTokenCacheKey(
    installationId,
    permissions,
    repositories,
    expectRepository,
  )}`;
  const cached = tokenCache.get(cacheKey);
  if (cached && cached.expiresAt > Date.now() + minRemainingMs) {
    return cached.token;
  }
  // Drop a cached-but-too-short-lived token so we always re-mint when the
  // floor is not met (otherwise the same stale entry would be reconsidered
  // by re-entrant callers).
  if (cached) {
    tokenCache.delete(cacheKey);
  }

  const pem = getPrivateKey(kind);
  const pemFingerprint = createHash("sha256").update(pem).digest("hex").slice(0, 8);

  function mintAndExchange() {
    const jwt = createAppJwt(kind);
    // Post a scoped body ONLY when narrowing is requested; an unscoped mint
    // stays bodyless (full installation grant) — byte-for-byte the prior
    // behavior for the ~10 broad-scope callers.
    const scopeBody: Record<string, unknown> = {};
    if (permissions) scopeBody.permissions = permissions;
    if (repositories) scopeBody.repositories = repositories;
    const hasScope = Object.keys(scopeBody).length > 0;
    return githubFetch(
      `${GITHUB_API}/app/installations/${installationId}/access_tokens`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${jwt}`,
          ...(hasScope ? { "Content-Type": "application/json" } : {}),
        },
        ...(hasScope ? { body: JSON.stringify(scopeBody) } : {}),
        ...(signal ? { signal } : {}),
      },
    );
  }

  let response = await mintAndExchange();

  // Retry on 401 with exponential backoff — defensive against transient GitHub
  // JWT-replication / clock-skew rejections of the token exchange. 401-only
  // (any non-401 breaks immediately, preserving 403/5xx semantics); a fresh JWT
  // is minted per attempt; the body is drained before each sleep to avoid
  // socket leaks. Mirrors the canonical backoff idiom in server/github-api.ts.
  // #122537945 — the single 1s retry from PR #4498 was insufficient (90 events
  // over 14 days); 2 retries (1s, 2s) covers the observed transient window.
  for (
    let attempt = 0;
    response.status === 401 && attempt < INSTALL_TOKEN_MAX_RETRIES;
    attempt++
  ) {
    if (!quiet) {
      log.warn(
        { installationId, attempt: attempt + 1, status: response.status },
        "401 on installation token — retrying with backoff",
      );
    }
    await response.text().catch(() => {});
    await abortableDelay(INSTALL_TOKEN_BASE_DELAY_MS * 2 ** attempt, signal);
    // The caller's deadline, not a mint failure: no log, no Sentry event.
    if (signal?.aborted) throw new Error("installation token mint aborted by caller deadline");
    response = await mintAndExchange();
  }

  if (!response.ok) {
    const body = await response.text();
    if (!quiet) {
      log.error(
        {
          status: response.status,
          body: body.slice(0, 500),
          installationId,
          appId: getAppId(kind),
          pemFingerprint,
        },
        "Failed to generate installation token",
      );
    }
    // The message is parsed by `classifyMintFailure` (git-auth.ts): keep it as it is.
    const err: Error & MintErrorFields = Object.assign(
      new Error(`GitHub installation token request failed: ${response.status}`),
      { mintStatus: response.status, mintReason: "http_error" as const },
    );
    if (!quiet) {
      // null first: an Error first would drop `message` and be grouped by its stack.
      reportSilentFallback(null, {
        feature: "github-app",
        op: "generate-installation-token",
        tags: { status: String(response.status) },
        extra: { installationId, status: response.status },
        // One Sentry issue per status: archiving the 404s of removed installations must not silence a new 401 or 5xx.
        fingerprint: ["generate-installation-token", String(response.status)],
        message: "GitHub refused to mint an installation token",
      });
    }
    throw err;
  }

  const data = (await response.json()) as GitHubInstallationTokenResponse;

  const cause = scopeMismatch(data, permissions, expectRepository);
  if (cause !== null) {
    if (typeof data.token === "string" && data.token !== "") void revokeInstallationToken(data.token);
    if (!quiet) {
      reportSilentFallback(null, {
        feature: "github-app",
        op: "installation-token-scope-mismatch",
        tags: { cause },
        extra: {
          cause,
          installationId,
          // Keys and levels only. A repository is counted, never named.
          permissionLevels: JSON.stringify(data.permissions ?? null).slice(0, 500),
          repositoryCount: Array.isArray(data.repositories) ? data.repositories.length : null,
        },
        message: "GitHub returned an installation token with another scope than requested; nobody got it and its revoke was requested",
      });
    }
    const err: Error & MintErrorFields = Object.assign(
      new Error("GitHub installation token refused: its scope is not the requested one"),
      { mintReason: "readback_refused" as const },
    );
    throw err;
  }

  // Mint-time observability (feat-one-shot-concierge-gh-403). Log the
  // installation id, the token's repository_selection, and the SORTED granted
  // permission KEYS so a future 403 is self-diagnosing without guessing which
  // installation/scope was used — a "selected" token missing the connected
  // repo, or a permission-key gap, is visible in the log line. NEVER log
  // `data.token` (hr-github-app-auth-not-pat) — keys/selection are non-secret
  // metadata; the token value is the secret.
  log.info(
    {
      installationId,
      repositorySelection: data.repository_selection,
      permissionKeys: Object.keys(data.permissions ?? {}).sort(),
      appId: getAppId(kind),
    },
    "Minted installation token",
  );

  tokenCache.set(cacheKey, {
    token: data.token,
    expiresAt: new Date(data.expires_at).getTime(),
  });

  return data.token;
}

// ---------------------------------------------------------------------------
// Repo-setup authorization helpers (authorization hardening on the repo-setup
// path). Shared rules:
//   - the JWT comes only from createAppJwt(kind), the token only from
//     generateInstallationToken;
//   - every request goes through fetchWithTransientRetry (redirects are never
//     followed) and every body through a zod safeParse; a failed parse or a
//     .json() throw is `indeterminate`;
//   - an abort (the caller's deadline) is `indeterminate`, never a refusal;
//   - logins are checked against HELPER_LOGIN_RE and every path segment is
//     encodeURIComponent-ed.
// A future typed "not bound" error must be re-thrown by these catches, never
// mapped to `indeterminate`.
// ---------------------------------------------------------------------------

/** `delay` that resolves early once `signal` aborts. */
function abortableDelay(ms: number, signal?: AbortSignal): Promise<void> {
  if (!signal) return delay(ms);
  if (signal.aborted) return Promise.resolve();
  return new Promise((resolve) => {
    const done = () => {
      clearTimeout(timer);
      signal.removeEventListener("abort", done);
      resolve();
    };
    const timer = setTimeout(done, ms);
    signal.addEventListener("abort", done, { once: true });
  });
}

async function drain(response: Response): Promise<void> {
  if (typeof response.text === "function") {
    await response.text().catch(() => {});
  }
}

/**
 * GET with the shared transient-retry budget (github-retry.ts MAX_RETRIES /
 * BASE_DELAY_MS: 3 attempts, 1 s then 2 s). Retries 5xx and retryable network
 * errors always, 401 / 404 only when asked. The body is drained before every
 * sleep; an abort stops the loop early. Redirects are never followed.
 *
 * Returns the last Response, or `"exhausted"` when no usable response was
 * obtained (network failure after retries, or the signal aborted).
 * `init` may be a factory so every attempt gets a fresh App JWT.
 */
async function fetchWithTransientRetry(
  url: string,
  init: RequestInit | (() => RequestInit),
  opts: { retryOn401?: boolean; retryOn404?: boolean; signal?: AbortSignal } = {},
): Promise<Response | "exhausted"> {
  const { signal } = opts;
  for (let attempt = 0; attempt <= MAX_RETRIES; attempt++) {
    if (signal?.aborted) return "exhausted";
    const base = typeof init === "function" ? init() : init;
    let response: Response;
    try {
      response = await githubFetch(url, {
        ...base,
        redirect: "manual",
        ...(signal ? { signal } : {}),
      });
    } catch (err) {
      if (!signal?.aborted && attempt < MAX_RETRIES && isRetryable(err)) {
        await abortableDelay(BASE_DELAY_MS * 2 ** attempt, signal);
        continue;
      }
      return "exhausted";
    }
    const retryable =
      response.status >= 500 ||
      (opts.retryOn401 === true && response.status === 401) ||
      (opts.retryOn404 === true && response.status === 404);
    if (retryable && attempt < MAX_RETRIES) {
      await drain(response);
      await abortableDelay(BASE_DELAY_MS * 2 ** attempt, signal);
      continue;
    }
    return response;
  }
  return "exhausted";
}

/** Parse a 200 body with `schema`; `null` on a .json() throw or a failed parse. */
async function readBody<T>(response: Response, schema: z.ZodType<T>): Promise<T | null> {
  let raw: unknown;
  try {
    raw = await response.json();
  } catch {
    return null;
  }
  const parsed = schema.safeParse(raw);
  return parsed.success ? parsed.data : null;
}

const RepoInstallationLookupSchema = z.object({
  id: z.number().int().positive(),
  suspended_at: z.string().nullable().optional(),
  account: z.object({
    id: z.int().positive().optional(),
    login: z.string(),
    type: z.string(),
  }),
});
const CollaboratorPermissionSchema = z.object({ permission: z.string() });
const OrgMembershipSchema = z.object({ role: z.string(), state: z.string() });

export type RepoInstallationLookup =
  | {
      status: "found";
      installationId: number;
      suspended: boolean;
      account: { login: string; type: string };
    }
  | { status: "not-found" }
  | { status: "indeterminate" };

/**
 * Ask GitHub which installation of this App covers `owner/repo`
 * (GET /repos/{owner}/{repo}/installation, App JWT).
 *
 *   200                      → found (with `suspended` and `account`)
 *   404                      → retried twice (1 s, 2 s), then not-found; with
 *                              `retryOn404: false`, not-found at once
 *   3xx                      → not-found, not retried
 *   401                      → retried, then indeterminate
 *   5xx / network failure    → retried, then indeterminate
 *   403 / any other / abort  → indeterminate
 */
export async function findRepoInstallation(kind: AppKind, args: {
  owner: string;
  repo: string;
  signal?: AbortSignal;
  quiet?: boolean;
  retryOn404?: boolean;
}): Promise<RepoInstallationLookup> {
  const { owner, repo, signal, quiet, retryOn404 = true } = args;
  try {
    const url = `${GITHUB_API}/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/installation`;
    const response = await fetchWithTransientRetry(
      url,
      () => ({ headers: { Authorization: `Bearer ${createAppJwt(kind)}` } }),
      { retryOn401: true, retryOn404, signal },
    );
    if (response === "exhausted") return { status: "indeterminate" };
    if (response.status === 200) {
      const body = await readBody(response, RepoInstallationLookupSchema);
      if (!body) return { status: "indeterminate" };
      switch (kind) {
        case "ops":
          if (
            body.suspended_at != null ||
            typeof body.account.id !== "number" ||
            !isAllowedOpsInstallationAccount(body.account.id)
          ) {
            return { status: "not-found" };
          }
          break;
        case "customer":
          break;
        default: {
          const unreachable: never = kind;
          return unreachable;
        }
      }
      return {
        status: "found",
        installationId: body.id,
        suspended: body.suspended_at != null,
        account: { login: body.account.login, type: body.account.type },
      };
    }
    await drain(response);
    if (response.status === 404) return { status: "not-found" };
    if (response.status >= 300 && response.status < 400) return { status: "not-found" };
    return { status: "indeterminate" };
  } catch (err) {
    if (!quiet) {
      log.warn({ errName: (err as Error)?.name }, "findRepoInstallation: lookup failed");
    }
    return { status: "indeterminate" };
  }
}

export type CallerRepoWriteStatus = "write" | "no-write" | "indeterminate";

/**
 * Does `login` hold GitHub's Write role or higher on `owner/repo`? One
 * GET /repos/{owner}/{repo}/collaborators/{login}/permission with the token of
 * `installationId` (the id findRepoInstallation found).
 *
 *   200 permission exactly "admin" | "write"  → write (`role_name` ignored)
 *   200 any other permission / 404            → no-write
 *   invalid login                             → no-write, no fetch
 *   mint failure / 3xx / 401 / 403 / other 4xx → indeterminate
 *   5xx (retried) / network / abort / bad body → indeterminate
 */
export async function checkCallerRepoWriteAccess(kind: AppKind, args: {
  installationId: number;
  owner: string;
  repo: string;
  login: string;
  signal?: AbortSignal;
  quiet?: boolean;
}): Promise<CallerRepoWriteStatus> {
  const { installationId, owner, repo, login, signal, quiet } = args;
  if (!HELPER_LOGIN_RE.test(login)) return "no-write";
  if (signal?.aborted) return "indeterminate";
  try {
    let token: string;
    try {
      token = await generateInstallationToken(kind, installationId, {
        signal,
        ...(quiet ? { quiet: true } : {}),
      });
    } catch (err) {
      if (isInstallationBindingRefusalError(err)) throw err;
      return "indeterminate";
    }
    const url = `${GITHUB_API}/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/collaborators/${encodeURIComponent(login)}/permission`;
    const response = await fetchWithTransientRetry(
      url,
      { headers: { Authorization: `token ${token}` } },
      { signal },
    );
    if (response === "exhausted") return "indeterminate";
    if (response.status === 200) {
      const body = await readBody(response, CollaboratorPermissionSchema);
      if (!body) return "indeterminate";
      return body.permission === "admin" || body.permission === "write"
        ? "write"
        : "no-write";
    }
    await drain(response);
    if (response.status === 404) return "no-write";
    return "indeterminate";
  } catch (err) {
    if (isInstallationBindingRefusalError(err)) throw err;
    if (!quiet) {
      log.warn({ installationId, errName: (err as Error)?.name }, "checkCallerRepoWriteAccess: check failed");
    }
    return "indeterminate";
  }
}

export type CallerCreateStatus = "allowed" | "denied" | "indeterminate";
/** Why checkCallerCanCreateRepoUnder decided as it did — for logs only. */
export type CallerCreateReasonClass =
  | "invalid-login"
  | "installation-unavailable"
  | "installation-fault"
  | "suspended"
  | "personal-owner"
  | "personal-not-owner"
  | "org-admin"
  | "org-not-admin"
  | "org-not-member"
  | "org-check-fault"
  | "token-mint-failed"
  | "unsupported-account-type"
  | "aborted";
export interface CallerCreateCheck {
  status: CallerCreateStatus;
  reasonClass: CallerCreateReasonClass;
}

/**
 * Can `callerLogin` connect a repository the App creates under
 * `installationId`? Checked in order:
 *   1. invalid login → denied, no fetch
 *   2. installation details; suspended → denied before any mint
 *   3. personal account → allowed only when the account login equals
 *      `callerLogin` (case-insensitive)
 *   4. org account → GET /orgs/{org}/memberships/{login} with the installation
 *      token: allowed only for role admin + state active; another role/state or
 *      404 → denied; mint failure / 5xx / network / abort / bad body →
 *      indeterminate
 *   5. any other account type → denied
 * `reasonClass` is returned beside the status for logging only.
 */
export async function checkCallerCanCreateRepoUnder(kind: AppKind, args: {
  installationId: number;
  callerLogin: string;
  signal?: AbortSignal;
}): Promise<CallerCreateCheck> {
  const { installationId, callerLogin, signal } = args;
  const result = (status: CallerCreateStatus, reasonClass: CallerCreateReasonClass): CallerCreateCheck => ({
    status,
    reasonClass,
  });
  if (!HELPER_LOGIN_RE.test(callerLogin)) return result("denied", "invalid-login");
  if (signal?.aborted) return result("indeterminate", "aborted");

  try {
    switch (kind) {
      case "ops":
        await awaitWithSignal(assertOpsInstallationAllowed(installationId), signal);
        break;
      case "customer":
        break;
      default: {
        const unreachable: never = kind;
        return unreachable;
      }
    }
    let details: InstallationDetails;
    try {
      details = await getInstallationDetails(kind, installationId, { signal, retry: true });
    } catch (err) {
      if (signal?.aborted) return result("indeterminate", "aborted");
      if (
        err instanceof InstallationError &&
        (err.code === "NOT_FOUND" || err.code === "NO_ACCOUNT")
      ) {
        return result("denied", "installation-unavailable");
      }
      return result("indeterminate", "installation-fault");
    }

    // Checked before any token mint.
    if (details.suspended) return result("denied", "suspended");

    const { account } = details;
    if (account.type === "User") {
      return account.login.toLowerCase() === callerLogin.toLowerCase()
        ? result("allowed", "personal-owner")
        : result("denied", "personal-not-owner");
    }
    if (account.type !== "Organization") {
      return result("denied", "unsupported-account-type");
    }

    let token: string;
    try {
      token = await generateInstallationToken(kind, installationId, { signal });
    } catch (err) {
      if (isInstallationBindingRefusalError(err)) throw err;
      return result("indeterminate", "token-mint-failed");
    }
    // uses /memberships because the role is needed
    const url = `${GITHUB_API}/orgs/${encodeURIComponent(account.login)}/memberships/${encodeURIComponent(callerLogin)}`;
    const response = await fetchWithTransientRetry(
      url,
      { headers: { Authorization: `token ${token}` } },
      { signal },
    );
    if (response === "exhausted") {
      return result("indeterminate", signal?.aborted ? "aborted" : "org-check-fault");
    }
    if (response.status === 200) {
      const body = await readBody(response, OrgMembershipSchema);
      if (!body) return result("indeterminate", "org-check-fault");
      return body.role === "admin" && body.state === "active"
        ? result("allowed", "org-admin")
        : result("denied", "org-not-admin");
    }
    await drain(response);
    if (response.status === 404) return result("denied", "org-not-member");
    return result("indeterminate", "org-check-fault");
  } catch (err) {
    if (isInstallationBindingRefusalError(err)) throw err;
    log.warn({ installationId, errName: (err as Error)?.name }, "checkCallerCanCreateRepoUnder: check failed");
    return result("indeterminate", signal?.aborted ? "aborted" : "installation-fault");
  }
}

/**
 * One App-JWT GET /app: true only on a 200. Read-only preflight for the
 * post-deploy re-check; never throws.
 */
export async function checkAppAuth(kind: AppKind): Promise<boolean> {
  try {
    const response = await githubFetch(`${GITHUB_API}/app`, {
      headers: { Authorization: `Bearer ${createAppJwt(kind)}` },
      redirect: "manual",
    });
    await drain(response);
    return response.status === 200;
  } catch {
    return false;
  }
}

// ---------------------------------------------------------------------------
// Scoped broker mint (#11637 PR-3b2; CTO G7, F4; CLO L11; AC-L15; Guard 13)
// ---------------------------------------------------------------------------

/** A permission level the scoped mint can request or accept back. */
export type ScopedPermissionLevel = "read" | "write";

const SCOPED_LEVEL_RANK: Readonly<Record<ScopedPermissionLevel, number>> = Object.freeze({ read: 1, write: 2 });

/** The scoped mint's readback: what GitHub says the token carries, checked against the request. */
export interface ScopedInstallationToken<P extends string = string> {
  token: string;
  /** Epoch ms, from `Date.parse(expires_at)`; a NaN fails closed before this is returned. */
  expiresAt: number;
  repositorySelection: "selected";
  /** Lowercase `owner/repo` in `fullName`, each in the caller's allowlist; never empty. */
  repositories: { id: number; fullName: string }[];
  /** A subset of the requested map, each at or below the requested level. */
  permissions: Readonly<Partial<Record<P, ScopedPermissionLevel>>>;
}

/** Why a scoped mint refused (a closed set; no token, body or GitHub text in the message). */
export type ScopedMintRefusal =
  | "scope-empty"
  | "scope-mismatch"
  | "mint-failed"
  | "malformed-reply"
  | "selection-not-selected"
  | "repositories-empty"
  | "repository-outside-allowlist"
  | "permission-excess"
  | "repository-fork-fields-missing"
  | "repository-fork-network";

export class ScopedMintError extends Error {
  constructor(
    public readonly reason: ScopedMintRefusal,
    public readonly status?: number,
  ) {
    super(`scoped installation token refused: ${reason}${status === undefined ? "" : ` (${status})`}`);
    this.name = "ScopedMintError";
  }
}

// GitHub's access-tokens reply. Non-strict objects: GitHub adds fields (each repository is a full repo object); only the
// fields read back are checked. `permissions` values stay strings here so an unknown level is a readback refusal, and the
// four fork-network fields stay unknown so a missing or wrong-typed one never reads as `malformed-reply`.
const ScopedTokenReplySchema = z.object({
  token: z.string().min(1),
  expires_at: z.string(),
  repository_selection: z.string(),
  permissions: z.record(z.string(), z.string()),
  repositories: z.array(
    z.object({
      id: z.number().int(),
      full_name: z.string(),
      private: z.unknown().optional(),
      fork: z.unknown().optional(),
      forks_count: z.unknown().optional(),
      allow_forking: z.unknown().optional(),
    }),
  ),
});

/**
 * Mint the broker's per-chain installation token, scoped to the session's repositories and the broker permission map,
 * and read the scope back (AC-L15). Uncached: it never reads or writes `tokenCache`, so `generateInstallationToken`
 * stays byte-equal (A-1). Fails closed, minting nothing, on an empty scope or a repository name that is no allowlist
 * entry's repo half; after the mint, on `repository_selection !== "selected"`, an empty or off-allowlist repository set,
 * any permission key outside `permissions` or above its level, an unparseable `expires_at`, a schema miss, or a repository
 * that is not explicitly public and is a fork, has forks, allows forking or lacks one of those fields (GitHub may serve a
 * fork network's objects through any repository in it: ADR-325, amendment of 2026-12-24) - and then revokes the token it
 * got, best effort. There is no unscoped fallback (Guard 13 mutation 3). Only caller:
 * `egress-chain.ts` (one mint per chain).
 *
 * The excess check reads the `permissions` ARGUMENT, so this file imports nothing from `credential-broker/`.
 *
 * @param opts.repositories Repository NAMES to post (`sessionRepoScope(...).tokenRepositoryNames`).
 * @param opts.allowlist Lowercase `owner/repo` the readback must stay inside (`sessionRepoScope(...).repositories`).
 * @param opts.permissions The requested map (`BROKER_TOKEN_PERMISSIONS`).
 */
export async function mintScopedInstallationToken<P extends string>(
  kind: AppKind,
  installationId: number,
  opts: {
    repositories: readonly string[];
    allowlist: readonly string[];
    permissions: Readonly<Record<P, ScopedPermissionLevel>>;
  },
): Promise<ScopedInstallationToken<P>> {
  await assertInstallationKindAllowed(kind, installationId);
  const { repositories, allowlist, permissions } = opts;
  const requested = Object.entries(permissions) as [string, ScopedPermissionLevel][];
  if (repositories.length === 0 || allowlist.length === 0 || requested.length === 0) {
    throw new ScopedMintError("scope-empty");
  }
  const allowed = new Set(allowlist.map((r) => r.toLowerCase()));
  const allowedNames = new Set([...allowed].map((r) => r.slice(r.indexOf("/") + 1)));
  if (repositories.some((name) => !allowedNames.has(name.toLowerCase()))) {
    throw new ScopedMintError("scope-mismatch");
  }

  const body = JSON.stringify({ repositories: [...repositories], permissions: Object.fromEntries(requested) });
  const post = () =>
    githubFetch(`${GITHUB_API}/app/installations/${installationId}/access_tokens`, {
      method: "POST",
      headers: { Authorization: `Bearer ${createAppJwt(kind)}`, "Content-Type": "application/json" },
      body,
    });

  let response: Response;
  try {
    response = await post();
    // The unscoped mint's 401-only retry budget (JWT replication / clock skew), with a fresh JWT each time.
    for (let attempt = 0; response.status === 401 && attempt < INSTALL_TOKEN_MAX_RETRIES; attempt++) {
      await response.text().catch(() => {});
      await new Promise((r) => setTimeout(r, INSTALL_TOKEN_BASE_DELAY_MS * 2 ** attempt));
      response = await post();
    }
  } catch {
    log.warn({ installationId }, "Scoped installation token mint failed: network");
    throw new ScopedMintError("mint-failed");
  }
  if (!response.ok) {
    await response.text().catch(() => {});
    log.warn({ installationId, status: response.status }, "Scoped installation token mint failed");
    throw new ScopedMintError("mint-failed", response.status);
  }

  const raw: unknown = await response.json().catch(() => undefined);
  const parsed = ScopedTokenReplySchema.safeParse(raw);
  // A token string is revoked on any readback refusal, even when the rest of the reply is malformed.
  const minted = typeof (raw as { token?: unknown } | null)?.token === "string" ? (raw as { token: string }).token : "";
  const refuse = (reason: ScopedMintRefusal): never => {
    if (minted !== "") void revokeInstallationToken(minted);
    log.warn({ installationId, reason }, "Scoped installation token readback refused");
    throw new ScopedMintError(reason);
  };
  if (!parsed.success) return refuse("malformed-reply");
  const data = parsed.data;
  const expiresAt = Date.parse(data.expires_at);
  if (Number.isNaN(expiresAt)) return refuse("malformed-reply");
  if (data.repository_selection !== "selected") return refuse("selection-not-selected");
  if (data.repositories.length === 0) return refuse("repositories-empty");
  const readRepos = data.repositories.map((r) => ({ id: r.id, fullName: r.full_name.toLowerCase() }));
  if (readRepos.some((r) => !allowed.has(r.fullName))) return refuse("repository-outside-allowlist");
  const requestedRank = new Map(requested.map(([k, v]) => [k, SCOPED_LEVEL_RANK[v]] as const));
  for (const [key, level] of Object.entries(data.permissions)) {
    const want = requestedRank.get(key);
    const got = Object.hasOwn(SCOPED_LEVEL_RANK, level) ? SCOPED_LEVEL_RANK[level as ScopedPermissionLevel] : undefined;
    if (want === undefined || got === undefined || got > want) return refuse("permission-excess");
  }
  // Last, because the fork-network refusal does not page and must not hide one that does. For the same reason a missing field
  // on any repository that is not explicitly public comes before a fork refusal on another. A public one passes unread.
  const notPublic = data.repositories.filter((r) => r.private !== false);
  if (
    notPublic.some(
      (r) =>
        typeof r.private !== "boolean" ||
        typeof r.fork !== "boolean" ||
        typeof r.forks_count !== "number" ||
        typeof r.allow_forking !== "boolean",
    )
  ) {
    return refuse("repository-fork-fields-missing");
  }
  if (notPublic.some((r) => r.fork !== false || r.forks_count !== 0 || r.allow_forking !== false)) {
    return refuse("repository-fork-network");
  }

  log.info(
    {
      installationId,
      repositorySelection: data.repository_selection,
      repositoryCount: readRepos.length,
      permissionKeys: Object.keys(data.permissions).sort(),
    },
    "Minted scoped installation token",
  );
  return {
    token: data.token,
    expiresAt,
    repositorySelection: "selected",
    repositories: readRepos,
    permissions: Object.freeze({ ...data.permissions }) as Readonly<Partial<Record<P, ScopedPermissionLevel>>>,
  };
}

/**
 * Revoke an installation token (`DELETE /installation/token`, authenticated by the token itself), best effort: the
 * chain's dispose and the reaper call it, and a scoped mint whose readback refused calls it. Never rejects. A 204 is
 * success and a 401 means the token is already expired or revoked; anything else, or a network error, is mirrored to
 * Sentry (cq-silent-fallback-must-mirror-to-sentry) with the status only, never the token.
 */
export async function revokeInstallationToken(token: string): Promise<void> {
  try {
    const response = await githubFetch(`${GITHUB_API}/installation/token`, {
      method: "DELETE",
      headers: { Authorization: `Bearer ${token}` },
    });
    await response.text().catch(() => {});
    if (response.status === 204 || response.status === 401) return;
    // null first: with an Error first Sentry keeps only the event without these tags (#8629), and the README searches by op.
    reportSilentFallback(null, {
      feature: "github-app",
      op: "revoke-installation-token",
      tags: { status: String(response.status) },
      extra: { status: response.status },
      message: "installation token revoke failed",
    });
  } catch (err) {
    reportSilentFallback(null, {
      feature: "github-app",
      op: "revoke-installation-token",
      tags: { status: "none" },
      extra: { status: null, errName: err instanceof Error ? err.name : "unknown" },
      message: "installation token revoke failed",
    });
  }
}

/**
 * @deprecated No prod call sites after the GIT_ASKPASS migration — the
 * replacement is `gitWithInstallationAuth` in `./git-auth`. Kept as an
 * export only because several vitest files still construct helper paths
 * in their mocks of this module; those mocks are harmless no-ops under
 * the new code. Safe to remove once all test files are migrated.
 */
export function randomCredentialPath(): string {
  return `/tmp/git-cred-${randomUUID()}`;
}

// ---------------------------------------------------------------------------
// Repo-access preflight
// ---------------------------------------------------------------------------

/**
 * Classification returned by `checkRepoAccess`. Maps GitHub REST status
 * codes into a small closed set the calling workspace code can branch on.
 */
export type RepoAccessStatus =
  | "ok"
  | "not_found"
  | "access_revoked"
  | "degraded";

/**
 * Probe repository access before attempting a clone. Distinguishes
 * "repo is gone / app has no access" (user-correctable — reinstall CTA)
 * from "api.github.com hiccup" (likely still OK to clone).
 *
 * 200            → `ok`              — proceed to clone
 * 404            → `not_found`       — surface REPO_NOT_FOUND to user
 * 403            → `access_revoked`  — surface reinstall CTA
 * 5xx / network  → `degraded`        — proceed to clone; let git surface
 *                                     the real failure if any
 */
export async function checkRepoAccess(
  kind: AppKind,
  installationId: number,
  owner: string,
  repo: string,
): Promise<RepoAccessStatus> {
  let token: string;
  try {
    token = await generateInstallationToken(kind, installationId);
  } catch (err) {
    if (isInstallationBindingRefusalError(err)) throw err;
    // Token-gen failure is its own error class and is wrapped upstream;
    // report as degraded so the clone path still runs — the underlying
    // clone will fail loudly if auth is actually broken.
    log.warn(
      { installationId, err: (err as Error).message },
      "checkRepoAccess: token generation failed — treating as degraded",
    );
    return "degraded";
  }

  let response: Response;
  try {
    response = await githubFetch(`${GITHUB_API}/repos/${owner}/${repo}`, {
      headers: { Authorization: `token ${token}` },
    });
  } catch (err) {
    log.warn(
      { installationId, owner, repo, err: (err as Error).message },
      "checkRepoAccess: network error — treating as degraded",
    );
    return "degraded";
  }

  if (response.status === 200) return "ok";
  if (response.status === 404) return "not_found";
  if (response.status === 403) return "access_revoked";
  if (response.status >= 500) return "degraded";
  // 401 would mean the token itself is broken — treat as access-revoked so
  // the user sees a reinstall CTA rather than a generic clone-failure.
  if (response.status === 401) return "access_revoked";
  // Other 4xx: unknown classification; default to degraded to let git
  // attempt the clone and surface the real error.
  return "degraded";
}

/**
 * Latest commit timestamp (epoch ms) on a repo's DEFAULT branch, via the
 * installation token. Used by the KB-sync went-quiet detector (#4717) to
 * correlate real default-branch activity against the last successful sync —
 * the out-of-band signal that `kb_sync_history` cannot provide once a workspace
 * goes quiet (it stops writing rows).
 *
 * `GET /commits?per_page=1` with no `sha` lists the repo's default branch.
 * Returns the HEAD commit's `committer.date` as epoch ms; `null` when the repo
 * has no commits (brand-new repo → GitHub 409 Conflict, or an empty array).
 * Throws on token / network / other non-200 so the caller can classify it as a
 * probe error (reportSilentFallback). Mirrors `checkRepoAccess` above.
 */
export async function getDefaultBranchHeadCommitAt(
  kind: AppKind,
  installationId: number,
  owner: string,
  repo: string,
): Promise<number | null> {
  const token = await generateInstallationToken(kind, installationId);
  // Encode the path segments (defense-in-depth, matching this file's upstream-
  // distrust posture): repo_url is DB-sourced and canonical today, but encoding
  // forecloses any `?`/`#`/`..`-in-segment from reshaping the GitHub API path.
  const response = await githubFetch(
    `${GITHUB_API}/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/commits?per_page=1`,
    { headers: { Authorization: `token ${token}` } },
  );
  // Empty repository → GitHub returns 409 ("Git Repository is empty"); not an
  // error for our purposes — there is simply nothing to have gone quiet.
  if (response.status === 409) return null;
  if (response.status !== 200) {
    throw new Error(
      `GitHub GET /commits returned ${response.status} for ${owner}/${repo}`,
    );
  }
  const body = (await response.json()) as Array<{
    commit?: { committer?: { date?: string } };
  }>;
  if (!Array.isArray(body) || body.length === 0) return null;
  const dateStr = body[0]?.commit?.committer?.date;
  if (!dateStr) return null;
  const ms = Date.parse(dateStr);
  return Number.isNaN(ms) ? null : ms;
}

/**
 * List repositories accessible to a GitHub App installation.
 */
export async function listInstallationRepos(
  kind: AppKind,
  installationId: number,
): Promise<Repo[]> {
  const token = await generateInstallationToken(kind, installationId);

  const repos: Repo[] = [];
  let page = 1;
  const perPage = 100;

  // Paginate through all repos (most installations have < 100)
  while (true) {
    const response = await githubFetch(
      `${GITHUB_API}/installation/repositories?per_page=${perPage}&page=${page}`,
      {
        headers: {
          Authorization: `token ${token}`,
        },
      },
    );

    if (!response.ok) {
      const body = await response.text();
      log.error(
        { status: response.status, body: body.slice(0, 500), installationId },
        "Failed to list installation repos",
      );
      throw new Error(`GitHub list repos failed: ${response.status}`);
    }

    const data = (await response.json()) as {
      repositories: GitHubRepoResponse[];
      total_count: number;
    };

    for (const r of data.repositories) {
      repos.push({
        name: r.name,
        fullName: r.full_name,
        private: r.private,
        description: r.description,
        language: r.language,
        updatedAt: r.updated_at,
      });
    }

    if (repos.length >= data.total_count || data.repositories.length < perPage) {
      break;
    }
    page++;
  }

  return repos;
}

// Public template under the Soleur org used to seed user-account repos.
// User installations cannot call POST /user/repos with installation tokens
// (returns 403 "Resource not accessible by integration" — UAT-only endpoint),
// so we route through the template-generate endpoint, which DOES accept
// installation tokens. Live-verified against the production App on 2026-05-07.
//
// Template MUST be public + is_template — cross-account /generate calls
// from a user-installation token return 404 against private templates.
//
// Owner/name are env-overridable so staging/preview environments can pin a
// per-environment template without a code deploy.
export const KB_TEMPLATE_OWNER =
  process.env.KB_TEMPLATE_OWNER ?? "jikig-ai";
export const KB_TEMPLATE_NAME =
  process.env.KB_TEMPLATE_NAME ?? "kb-template";

async function parseGitHubError(
  response: Response,
  fallbackPrefix: string,
): Promise<{ message: string; body: string }> {
  const body = await response.text();
  let message = `${fallbackPrefix}: ${response.status}`;
  try {
    const parsed = JSON.parse(body);
    if (parsed.errors?.[0]?.message) {
      message = parsed.errors[0].message;
    } else if (parsed.message) {
      message = `${fallbackPrefix}: ${response.status} - ${parsed.message}`;
    }
  } catch {
    // Non-JSON response
  }
  return { message, body };
}

/**
 * Shared body for the two repo-create helpers. POSTs to {url} with the
 * installation token, parses errors via parseGitHubError, validates the
 * response shape (defends against 202-async or stripped payloads), and
 * returns the canonical {repoUrl, fullName} pair.
 */
async function postRepoCreate(
  kind: AppKind,
  installationId: number,
  url: string,
  payload: Record<string, unknown>,
  logCtx: { op: string; name: string; ownerLogin?: string },
  options: { timeoutMs?: number } = {},
): Promise<{ repoUrl: string; fullName: string }> {
  // The plumbed `url` param is the one caller-shaped input on this path —
  // assert it before minting so a refused request never burns a token.
  // (githubFetch re-asserts at the chokepoint either way.)
  url = githubEgressUrl(url, "github-app");

  const token = await generateInstallationToken(kind, installationId);

  const response = await githubFetch(url, {
    method: "POST",
    headers: {
      Authorization: `token ${token}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(payload),
    timeoutMs: options.timeoutMs,
  });

  if (!response.ok) {
    const { message, body } = await parseGitHubError(
      response,
      "GitHub create repo failed",
    );
    log.error(
      {
        status: response.status,
        body: body.slice(0, 500),
        installationId,
        ...logCtx,
      },
      "Failed to create repo",
    );
    throw new GitHubApiError(message, response.status);
  }

  const data = (await response.json()) as Partial<GitHubRepoResponse>;
  if (typeof data.html_url !== "string" || typeof data.full_name !== "string") {
    log.error(
      {
        installationId,
        responseKeys: Object.keys(data),
        ...logCtx,
      },
      "GitHub repo create returned malformed response (missing html_url/full_name)",
    );
    throw new GitHubApiError(
      "GitHub returned a malformed repo creation response",
      502,
    );
  }
  log.info(
    { installationId, fullName: data.full_name, ...logCtx },
    "Created repo",
  );
  return { repoUrl: data.html_url, fullName: data.full_name };
}

async function createRepoForOrg(
  kind: AppKind,
  installationId: number,
  orgLogin: string,
  name: string,
  isPrivate: boolean,
): Promise<{ repoUrl: string; fullName: string }> {
  return postRepoCreate(
    kind,
    installationId,
    `${GITHUB_API}/orgs/${encodeURIComponent(orgLogin)}/repos`,
    {
      name,
      private: isPrivate,
      auto_init: true,
      description: "Knowledge base managed by Soleur",
    },
    { op: "createRepoForOrg", name },
  );
}

/**
 * Create a repository for a user installation by generating from the
 * Soleur KB template. Used because POST /user/repos does not accept
 * installation tokens (UAT-only endpoint, returns 403). The template-generate
 * endpoint DOES accept installation tokens, provided the template is public
 * and marked is_template (private templates return 404 to cross-account
 * installation tokens — live-verified GitHub API limitation).
 */
async function createRepoFromTemplate(
  kind: AppKind,
  installationId: number,
  ownerLogin: string,
  name: string,
  isPrivate: boolean,
): Promise<{ repoUrl: string; fullName: string }> {
  return postRepoCreate(
    kind,
    installationId,
    `${GITHUB_API}/repos/${KB_TEMPLATE_OWNER}/${KB_TEMPLATE_NAME}/generate`,
    {
      owner: ownerLogin,
      name,
      private: isPrivate,
      include_all_branches: false,
      description: "Knowledge base managed by Soleur",
    },
    { op: "createRepoFromTemplate", name, ownerLogin },
    { timeoutMs: GITHUB_GENERATE_TIMEOUT_MS },
  );
}

/**
 * Create a repository using the GitHub App installation token.
 *
 * Determines whether the installation is on a user account or an
 * organization, then calls the appropriate GitHub API endpoint:
 * - Organization: POST /orgs/{org}/repos (requires administration:write)
 * - User: POST /repos/{template_owner}/{template_repo}/generate
 *   (POST /user/repos does not accept installation tokens — see
 *    createRepoFromTemplate for details)
 */
export async function createRepo(
  kind: AppKind,
  installationId: number,
  name: string,
  isPrivate: boolean,
): Promise<{ repoUrl: string; fullName: string }> {
  const account = await getInstallationAccount(kind, installationId);

  if (account.type === "Organization") {
    return createRepoForOrg(kind, installationId, account.login, name, isPrivate);
  }

  // User installation: template-generate is the only working option.
  // POST /user/repos returns 403 "Resource not accessible by integration"
  // when called with an installation token (live-verified).
  return createRepoFromTemplate(kind, installationId, account.login, name, isPrivate);
}

/**
 * Create a pull request on a repository using the GitHub App installation token.
 *
 * For same-repo PRs, `head` is just the branch name (not `owner:branch`).
 * Throws on error with a descriptive message extracted from GitHub's response.
 */
export async function createPullRequest(
  kind: AppKind,
  installationId: number,
  owner: string,
  repo: string,
  head: string,
  base: string,
  title: string,
  body?: string,
): Promise<PullRequestResult> {
  const token = await generateInstallationToken(kind, installationId);

  const response = await githubFetch(
    `${GITHUB_API}/repos/${owner}/${repo}/pulls`,
    {
      method: "POST",
      headers: {
        Authorization: `token ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ head, base, title, body }),
    },
  );

  if (!response.ok) {
    const { message: errorMessage, body: errorBody } = await parseGitHubError(
      response,
      "GitHub create PR failed",
    );
    log.error(
      { status: response.status, body: errorBody.slice(0, 500), installationId, owner, repo },
      "Failed to create pull request",
    );
    throw new Error(errorMessage);
  }

  const data = (await response.json()) as {
    number: number;
    html_url: string;
    url: string;
  };

  return {
    number: data.number,
    htmlUrl: data.html_url,
    url: data.url,
  };
}

/** One pull request of `listPullRequestsForHead`: its state, whether it merged, and the head commit it points at. */
export interface PullRequestHeadState extends PullRequestResult {
  state: "open" | "closed";
  merged: boolean;
  headSha: string;
}

const PR_HEAD_SHA_RE = /^[0-9a-f]{40}$/;

/**
 * The ONE pull-request list GET behind `findOpenPullRequest` and `listPullRequestsForHead` (#12600, CTO ruling D23): `head` is
 * owner-qualified (`{owner}:{branch}`, what `GET /pulls?head=` expects for a same-repo PR), one page of the 10 most recently
 * updated PRs. Every entry is validated (number, html_url, state, a 40-hex `head.sha`), so a malformed body throws instead of
 * dropping an entry a caller decides on; a non-OK reply logs `helper` (the caller's name) and throws.
 */
async function listPullRequests(
  kind: AppKind,
  helper: "findOpenPullRequest" | "listPullRequestsForHead",
  installationId: number,
  owner: string,
  repo: string,
  head: string,
  base: string,
  state: "open" | "all",
): Promise<PullRequestHeadState[]> {
  const token = await generateInstallationToken(kind, installationId);
  const headParam = encodeURIComponent(`${owner}:${head}`);
  const baseParam = encodeURIComponent(base);
  const response = await githubFetch(
    `${GITHUB_API}/repos/${owner}/${repo}/pulls?head=${headParam}&base=${baseParam}&state=${state}&sort=updated&direction=desc&per_page=10`,
    {
      method: "GET",
      headers: { Authorization: `token ${token}` },
    },
  );
  if (!response.ok) {
    const { message: errorMessage, body: errorBody } = await parseGitHubError(response, "GitHub list PRs failed");
    log.error(
      { helper, status: response.status, body: errorBody.slice(0, 500), installationId, owner, repo },
      "Failed to list pull requests",
    );
    throw new Error(errorMessage);
  }
  const data = (await response.json()) as unknown;
  if (!Array.isArray(data)) throw new Error("GitHub list PRs returned a non-array body");
  return data.map((raw) => {
    const pr = raw as { number?: unknown; html_url?: unknown; url?: unknown; state?: unknown; merged_at?: unknown; head?: { sha?: unknown } };
    const headSha = pr.head?.sha;
    if (
      typeof pr.number !== "number" ||
      typeof pr.html_url !== "string" ||
      (pr.state !== "open" && pr.state !== "closed") ||
      typeof headSha !== "string" ||
      !PR_HEAD_SHA_RE.test(headSha)
    ) {
      throw new Error("GitHub list PRs returned a malformed entry");
    }
    return {
      number: pr.number,
      htmlUrl: pr.html_url,
      url: typeof pr.url === "string" ? pr.url : "",
      state: pr.state,
      merged: typeof pr.merged_at === "string" && pr.merged_at !== "",
      headSha,
    };
  });
}

/**
 * Find the first OPEN pull request matching `head` → `base` on a repository, via the GitHub App installation token; `null`
 * when none is open. A filter over the shared lister (D23). Lets the kb-sync protected-fallback (#5426) create-or-update a
 * single durable `soleur/kb-sync` PR without recreating it every session. Throws on a non-OK response or a malformed body (so
 * the caller's try/catch preserves writes-on-default for retry rather than silently recreating).
 */
export async function findOpenPullRequest(
  kind: AppKind,
  installationId: number,
  owner: string,
  repo: string,
  head: string,
  base: string,
): Promise<PullRequestResult | null> {
  const prs = await listPullRequests(kind, "findOpenPullRequest", installationId, owner, repo, head, base, "open");
  const pr = prs.find((p) => p.state === "open");
  return pr ? { number: pr.number, htmlUrl: pr.htmlUrl, url: pr.url } : null;
}

/**
 * Every pull request (open AND closed, `state=all`, the 10 most recently updated) matching `head` → `base`, via the GitHub App
 * installation token, for the kb-sync `side_pending` re-check (#12600, CTO ruling D17): an Owner-closed PR for the same head
 * commit must not be reopened, and a missing one must be created. Throws on a non-OK response or a malformed body (including
 * a `head.sha` that is not 40-hex, D23), so the caller fails toward creating nothing.
 */
export async function listPullRequestsForHead(
  kind: AppKind,
  installationId: number,
  owner: string,
  repo: string,
  head: string,
  base: string,
): Promise<PullRequestHeadState[]> {
  return listPullRequests(kind, "listPullRequestsForHead", installationId, owner, repo, head, base, "all");
}

/**
 * Create an issue on a repository using the GitHub App installation token.
 *
 * Mirrors `createPullRequest`: same auth surface (`issues: write` already
 * granted), same `parseGitHubError` error path. Throws on error with a
 * descriptive message extracted from GitHub's response.
 */
export async function createIssue(
  kind: AppKind,
  installationId: number,
  owner: string,
  repo: string,
  title: string,
  body?: string,
  labels?: string[],
): Promise<IssueResult> {
  const token = await generateInstallationToken(kind, installationId);

  const response = await githubFetch(
    `${GITHUB_API}/repos/${owner}/${repo}/issues`,
    {
      method: "POST",
      headers: {
        Authorization: `token ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ title, body, labels }),
    },
  );

  if (!response.ok) {
    const { message: errorMessage, body: errorBody } = await parseGitHubError(
      response,
      "GitHub create issue failed",
    );
    log.error(
      { status: response.status, body: errorBody.slice(0, 500), installationId, owner, repo },
      "Failed to create issue",
    );
    throw new Error(errorMessage);
  }

  const data = (await response.json()) as {
    number: number;
    html_url: string;
    url: string;
  };

  return {
    number: data.number,
    htmlUrl: data.html_url,
    url: data.url,
  };
}
