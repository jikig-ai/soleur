/**
 * Thin GitHub API fetch wrapper for platform MCP tools (#1927).
 *
 * All GitHub API calls from agent sessions route through this module.
 * Authentication uses generateInstallationToken() — the agent subprocess
 * never sees the token.
 *
 * Safety: DELETE method calls are rejected at this layer to prevent
 * accidental branch/ref deletion from cloud agents.
 */

import { generateInstallationToken, GitHubApiError } from "./github-app";
import { tokenScopeOptions, type GitHubTokenScope } from "./github-token-scope";
import { createChildLogger } from "./logger";
import { errorClass } from "./errno-code";
import { reportSilentFallback } from "./observability";
import type { GitHubRequestPhase } from "./github-request-phase";
import { isRetryable, delay, MAX_RETRIES, BASE_DELAY_MS } from "./github-retry";
import {
  githubApiUrl,
  githubEgressUrl,
  reportEgressRefusal,
} from "./github-url";

export { GitHubApiError };

const log = createChildLogger("github-api");

const GITHUB_FETCH_TIMEOUT_MS = 15_000;

/** The fixed message of a scrubbed 403 that says the plan does not offer this (#14893). Callers compare the whole text. */
export const GITHUB_PLAN_403 = "GitHub API 403: not offered on this plan";

// ---------------------------------------------------------------------------
// Retry wrapper for transient failures
//
// `isRetryable` + `delay` live in ./github-retry (dependency-free leaf) so the
// GitHub-App membership probe in ./github-app reuses the same classification
// without a circular import (feat-one-shot-concierge-gh-403-self-heal).
// ---------------------------------------------------------------------------

// Resolve a caller-supplied API path to an egress-pinned URL BEFORE any token
// is minted — never mint a credential for a request the guard refuses
// (server/github-url.ts › githubApiUrl). The refusal is loud: pino + Sentry,
// then rethrow as a plain Error (a programmer/attacker error, not a GitHub
// response error — GitHubApiError.statusCode would misroute it as a 502).
function resolveApiUrl(path: string): string {
  try {
    return githubApiUrl(path);
  } catch (err) {
    reportEgressRefusal(err, "github-api", path);
    throw err;
  }
}

async function fetchWithRetry(
  url: string,
  init: RequestInit,
  callerSignal?: AbortSignal,
  maxRetries: number = MAX_RETRIES,
  scrub: boolean = init.redirect === "manual",
): Promise<Response> {
  // Self-enforcing chokepoint: a future caller that skips githubApiUrl() still
  // cannot reach fetch with an unpinned URL — the last line before egress
  // always asserts (server/github-url.ts › githubEgressUrl), with the
  // url-refused mirror so the refusal is never silent.
  url = githubEgressUrl(url, "github-api");
  let lastError: Error | null = null;
  // Scrubbed: the URL can hold a PRIVATE repo's name or a branch name, and so can the text of a network error, so the line of a
  // retry carries neither.
  const logUrl = scrub ? {} : { url };
  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    // A caller that has given up (a staging deadline, #8623) gets no further
    // attempts — without this a deadline would leave the retry loop running on.
    if (callerSignal?.aborted) {
      throw callerSignal.reason instanceof Error
        ? callerSignal.reason
        : new Error("GitHub API request aborted by caller");
    }
    try {
      // Each attempt gets a fresh AbortSignal — a timed-out signal cannot be reused
      const timeout = AbortSignal.timeout(GITHUB_FETCH_TIMEOUT_MS);
      const response = await fetch(url, {
        ...init,
        signal: callerSignal ? AbortSignal.any([callerSignal, timeout]) : timeout,
      });
      // Retry on 5xx (GitHub transient errors)
      if (response.status >= 500 && attempt < maxRetries) {
        lastError = new Error(`GitHub API ${response.status}`);
        // Drain response body to prevent socket keep-alive issues
        await response.text().catch(() => {});
        // A caller that has given up gets no further attempt, so the log must not announce one.
        if (!callerSignal?.aborted) {
          log.warn(
            { attempt: attempt + 1, status: response.status, ...logUrl },
            "GitHub API fetch failed — retrying",
          );
        }
        await delay(BASE_DELAY_MS * 2 ** attempt);
        continue;
      }
      return response;
    } catch (err) {
      lastError = err instanceof Error ? err : new Error(String(err));
      if (attempt < maxRetries && isRetryable(err) && !callerSignal?.aborted) {
        log.warn(
          { attempt: attempt + 1, err: !scrub ? lastError.message : lastError.name === "TimeoutError" ? "TimeoutError" : errorClass(err), ...logUrl },
          "GitHub API fetch failed — retrying",
        );
        await delay(BASE_DELAY_MS * 2 ** attempt);
        continue;
      }
      throw lastError;
    }
  }
  // TypeScript exhaustiveness guard — loop always exits via return or throw above
  throw lastError;
}

/** A present `scope` key without a value refuses, as in `git-auth.ts`: a lost scope never widens a token to the whole installation. */
function refuseLostScope(opts: { readonly scope?: GitHubTokenScope } | undefined): void {
  if (opts !== undefined && "scope" in opts && opts.scope === undefined) throw new Error("GitHub API request: the token scope is undefined");
}

/** Options of `githubApiGet`. `redirect: "manual"` makes any 3xx fail closed (see the call body). */
export interface GithubGetOpts {
  signal?: AbortSignal;
  redirect?: "manual";
  /** The token of this call names this repository and these permissions only. */
  scope?: GitHubTokenScope;
  /** A failing status that answers this question ("there is none"): it still throws, but is no error line in the log. */
  normalStatus?: number;
}

/**
 * Make an authenticated GET request to the GitHub API.
 * Handles 403 (permission upgrade needed) with a descriptive message.
 * `opts.signal` lets a caller abandon the request AND its retries (#8623).
 */
export async function githubApiGet<T = unknown>(
  installationId: number,
  path: string,
  opts?: GithubGetOpts,
): Promise<T> {
  refuseLostScope(opts);
  const url = resolveApiUrl(path);
  const token = await generateInstallationToken("customer", installationId, {
    signal: opts?.signal,
    ...(opts?.scope ? tokenScopeOptions(opts.scope) : {}),
  });

  const response = await fetchWithRetry(
    url,
    {
      headers: {
        Authorization: `token ${token}`,
        Accept: "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
      },
      // Opt-in (cc read tools): a 3xx is returned as-is, so `!response.ok` below fails closed instead of following a
      // redirect with the installation token attached. Absent => default fetch behaviour, unchanged for legacy callers.
      ...(opts?.redirect === "manual" ? { redirect: "manual" as const } : {}),
    },
    opts?.signal,
  );

  if (!response.ok) {
    // The cc read tools pass `redirect: "manual"`; their callers may hold a PRIVATE repo's name in `path`, so those faults are
    // mirrored without the path or GitHub's message (status only). Every other caller keeps the full diagnostic.
    await handleErrorResponse(response, path, opts?.redirect === "manual", opts?.normalStatus);
  }

  return response.json() as Promise<T>;
}

/**
 * Make an authenticated GET request that returns plain text (e.g., job logs).
 * Same auth and error handling as githubApiGet, but returns text instead of JSON.
 */
export async function githubApiGetText(
  installationId: number,
  path: string,
): Promise<string> {
  const url = resolveApiUrl(path);
  const token = await generateInstallationToken("customer", installationId);

  const response = await fetchWithRetry(url, {
    headers: {
      Authorization: `token ${token}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
    },
  });

  if (!response.ok) {
    await handleErrorResponse(response, path);
  }

  return response.text();
}

/**
 * A `retry: false` request that failed without a non-2xx answer (that case keeps `GitHubApiError`). The message is static;
 * the original error is the `cause`. Callers match by `name` and `phase`, not by `instanceof`.
 */
class GitHubRequestPhaseError extends Error {
  readonly phase: GitHubRequestPhase;
  constructor(phase: GitHubRequestPhase, cause: unknown) {
    super(`GitHub API request failed: ${phase}`, { cause });
    this.name = "GitHubRequestPhaseError";
    this.phase = phase;
  }
}

/** Options of `githubApiPost`. Without them a call behaves as it always did. */
interface GithubPostOpts {
  /** Abandons the token mint, the request, its retries and the body read. */
  signal?: AbortSignal;
  /** `false` sends the request once and reports how far it got (`GitHubRequestPhaseError`). Default true. */
  retry?: boolean;
  /** Log lines and messages carry the status or the class of the error only: no path, no URL, no GitHub text. */
  scrub?: boolean;
  /** A 3xx comes back as a failed answer instead of being followed with the token attached. */
  redirect?: "manual";
  /** The token of this call names this repository and these permissions only. */
  scope?: GitHubTokenScope;
  /** Called once, with the token in hand and just before the request. If it throws, nothing is sent. */
  onSend?: () => void;
}

/**
 * Make an authenticated POST (or other method) request to the GitHub API.
 * DELETE method is rejected unconditionally as a safety guard.
 */
export async function githubApiPost<T = unknown>(
  installationId: number,
  path: string,
  body: Record<string, unknown>,
  method: string = "POST",
  opts?: GithubPostOpts,
): Promise<T | null> {
  if (method.toUpperCase() === "DELETE") {
    throw new Error("DELETE method is not allowed from cloud agents");
  }
  refuseLostScope(opts);

  let phase: GitHubRequestPhase = "not_sent";
  try {
    const url = resolveApiUrl(path);
    const token = await generateInstallationToken("customer", installationId, {
      signal: opts?.signal,
      ...(opts?.scope ? tokenScopeOptions(opts.scope) : {}),
    });

    opts?.onSend?.();
    phase = "sent";
    const response = await fetchWithRetry(
      url,
      {
        method: method.toUpperCase(),
        headers: {
          Authorization: `token ${token}`,
          Accept: "application/vnd.github+json",
          "X-GitHub-Api-Version": "2022-11-28",
          "Content-Type": "application/json",
        },
        body: JSON.stringify(body),
        ...(opts?.redirect === "manual" ? { redirect: "manual" as const } : {}),
      },
      opts?.signal,
      opts?.retry === false ? 0 : MAX_RETRIES,
      opts?.scrub === true || opts?.redirect === "manual",
    );

    if (!response.ok) {
      await handleErrorResponse(response, path, opts?.scrub);
    }
    phase = "accepted";

    // 204 No Content (e.g., workflow_dispatch) returns no body
    if (response.status === 204) {
      return null;
    }

    return (await response.json()) as T;
  } catch (err) {
    if (opts?.retry !== false) throw err;
    // A failed token mint can also throw GitHubApiError; its status is not an answer to THIS request.
    if (phase === "sent" && err instanceof GitHubApiError) throw err;
    throw new GitHubRequestPhaseError(phase, err);
  }
}

/**
 * Make an authenticated DELETE request to the GitHub API.
 * Restricted to first-party API routes — NOT exposed to cloud agent sessions.
 * The githubApiPost DELETE guard remains in place for agent safety.
 */
export async function githubApiDelete<T = unknown>(
  installationId: number,
  path: string,
  body: Record<string, unknown>,
): Promise<T | null> {
  const url = resolveApiUrl(path);
  const token = await generateInstallationToken("customer", installationId);

  // The assert re-runs at the last line before egress, same invariant as
  // fetchWithRetry — this sink does not pass through it.
  const response = await fetch(githubEgressUrl(url, "github-api"), {
    method: "DELETE",
    headers: {
      Authorization: `token ${token}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  });

  if (!response.ok) {
    await handleErrorResponse(response, path);
  }

  if (response.status === 204) {
    return null;
  }

  return response.json() as Promise<T>;
}

async function handleErrorResponse(
  response: Response,
  path: string,
  scrub = false,
  normalStatus?: number,
): Promise<never> {
  // Scrubbed mode (the cc read tools): a body stream that aborts mid-read must not turn an HTTP answer into "could not be
  // reached" because the status alone is enough, so a failed read degrades to an empty body. The legacy callers keep the
  // historical behaviour (the abort propagates).
  let bodyText: string;
  if (scrub) {
    try {
      bodyText = await response.text();
    } catch {
      // review: swallowed — the status is the signal; the body is only sniffed for the rate-limit phrase
      bodyText = "";
    }
  } else {
    bodyText = await response.text();
  }

  if (scrub) {
    // Status only on every sink: no path (it embeds owner/repo), no GitHub message, no body.
    // A secondary rate limit / abuse-detection 403 is not an access fault; keep that ONE fact (a fixed phrase, never GitHub's text)
    // so the caller can tell the two apart.
    const limited = response.status === 403 && /rate limit|abuse detection/i.test(bodyText.slice(0, 2000));
    // The other fact kept the same way: the repository's plan does not offer what was asked for (branch rules).
    const plan = response.status === 403 && /\bupgrade to github\b/i.test(bodyText.slice(0, 2000));
    if (response.status === 403) {
      // Breadcrumb only. No Sentry mirror here: this site has no user or tool identity and no debounce, so a looping agent would
      // send one event per call. The caller's debounced onFault (cc-github-read-tool) carries tool + class + status.
      log.warn({ status: 403, limited }, "GitHub API 403 (scrubbed)");
    } else if (response.status !== normalStatus) {
      log.error({ status: response.status }, "GitHub API request failed (scrubbed)");
    }
    throw new GitHubApiError(
      limited
        ? "GitHub API 403: rate limit"
        : plan
          ? GITHUB_PLAN_403
          : response.status === 403
            ? "GitHub API 403: the installation cannot access this resource"
            : `GitHub API request failed: ${response.status}`,
      response.status,
    );
  }

  if (response.status === 403) {
    // Surface the ACTUAL GitHub `message` instead of inventing a cause
    // (feat-one-shot-concierge-gh-403). A 403 on an org repo is usually a
    // WRONG-INSTALLATION token (a cross-account install that can read the repo
    // but lacks write), NOT a missing permission scope the user can re-consent
    // away — the org grant already exists. The old text ("approve new
    // permissions in installation settings") sent users on a fruitless
    // re-consent loop. Parse the real message; degrade honestly.
    let githubMessage = "";
    try {
      githubMessage = (JSON.parse(bodyText) as { message?: string }).message ?? "";
    } catch {
      githubMessage = bodyText.slice(0, 200);
    }
    log.warn(
      { status: 403, path, githubMessage, body: bodyText.slice(0, 500) },
      "GitHub API 403",
    );
    // cq-silent-fallback-must-mirror-to-sentry: make 403s queryable rather
    // than swallowing the real cause behind a hard-coded message.
    reportSilentFallback(new Error(`GitHub API 403: ${path}`), {
      feature: "github-api",
      op: "handle-403",
      extra: { path, githubMessage, status: 403 },
      message: "GitHub API returned 403",
    });
    throw new GitHubApiError(
      `GitHub API 403 for ${path}` +
        (githubMessage ? `: "${githubMessage}"` : "") +
        ". This usually means the installation cannot access this resource " +
        "(e.g. a wrong-installation token) — not a missing permission scope.",
      403,
    );
  }

  log.error(
    { status: response.status, path, body: bodyText.slice(0, 500) },
    "GitHub API request failed",
  );
  throw new GitHubApiError(
    `GitHub API request failed: ${response.status} ${path}`,
    response.status,
  );
}
