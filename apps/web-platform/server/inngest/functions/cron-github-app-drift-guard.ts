// TR9 PR-4 (#4235) — GitHub App drift-guard migrated to Inngest cron.
//
// Migrated from the GHA scheduled-github-app-drift-guard workflow
// (deleted in the same PR per TR9 I-13 hygiene). Carry-forward of PR-1 /
// PR-2 / PR-3 substrate; ADR-030 + ADR-033 invariants apply.
//
// FAILURE MODE TAXONOMY (preserved verbatim from GHA bash + #14428 ops posture modes):
//   missing_app_id, app_id_not_numeric, missing_expected_client_id,
//   missing_private_key, pem_b64_decode_failed, pem_shape_invalid,
//   jwt_mint_failed, jwt_mint_empty, github_api_network, github_app_401,
//   github_api_http, github_api_invalid_json, github_api_missing_fields,
//   app_id_mismatch, client_id_mismatch, ops_slug_mismatch,
//   ops_external_installation, ops_app_public, ops_visibility_probe_failed,
//   customer_slug_mismatch, permission_drift,
//   permission_unexpected_grant, response_shape_unparseable,
//   manifest_diff_unknown_mode, manifest_unparseable,
//   installation_api_http, installation_list_truncated,
//   installation_list_shape_unparseable, installation_permission_drift,
//   installation_unexpected_grant, installation_response_shape_unparseable,
//   installation_diff_unknown_mode.
//
// ROUTING TABLE (mode → label):
//   ci/auth-broken (drift detected, user-impacting):
//     github_app_401, app_id_mismatch, client_id_mismatch,
//     ops_slug_mismatch, ops_external_installation, ops_app_public,
//     customer_slug_mismatch, permission_drift, installation_permission_drift
//     (and permission_unexpected_grant / installation_unexpected_grant on customer App)
//   ci/guard-broken (guard malfunctioned):
//     all other modes (including ops_visibility_probe_failed)
//   security/leak-suspected (set ONLY by tripwire branch):
//     LeakDetectedError caught INSIDE the step that raised it, and returned
//     from that step as `{ leakDetected: true }` (#8726 — a thrown class does
//     not survive the Inngest step boundary, and a flag assigned inside a step
//     callback does not survive the handler's re-entry after the step)
//
// First-failure-wins semantics (matches bash `record_failure`'s
// `[[ -z "$failure_mode" ]]` guard).
//
// NAME NOTE: Sentry monitor slug stays "scheduled-github-app-drift-guard"
// for historical check-in continuity (the GHA workflow used that slug;
// the existing sentry_cron_monitor.scheduled_github_app_drift_guard
// Terraform resource is updated in-place).

import { existsSync } from "node:fs";
import { readFile } from "node:fs/promises";
import type { Octokit } from "@octokit/core";
import { inngest } from "@/server/inngest/client";
import { reportSilentFallback } from "@/server/observability";
import {
  createAppJwtOctokit,
  createProbeOctokit,
  PROBE_ISSUE_OWNER,
  PROBE_ISSUE_REPO,
} from "@/server/github/probe-octokit";
import { withGithubRetry } from "@/server/github-retry";
import { githubEgressUrl } from "@/server/github-url";
import { APP_SLUG_LITERAL } from "@/server/github/app-private-key";
import { isAllowedOpsInstallationAccount } from "@/server/github/ops-bindings";
import {
  isFinalAttempt,
  postSentryHeartbeat,
  type HandlerArgs,
} from "./_cron-shared";
import {
  diffGithubAppManifest,
  type AppManifest,
  type ManifestDiffResult,
} from "@/server/github/manifest-diff";

const SENTRY_MONITOR_SLUG = "scheduled-github-app-drift-guard";
const RESEND_TIMEOUT_MS = 10_000;

// Issue titles — match workflow lines 603, 606, 577 verbatim.
const ISSUE_TITLE_AUTH_BROKEN = "[ci/auth-broken] GitHub App drift-guard fired";
const ISSUE_TITLE_GUARD_BROKEN =
  "[ci/guard-broken] GitHub App drift-guard malfunctioned";
const ISSUE_TITLE_CUSTOMER_AUTH_BROKEN =
  "[ci/auth-broken] Customer GitHub App drift-guard fired";
const ISSUE_TITLE_CUSTOMER_GUARD_BROKEN =
  "[ci/guard-broken] Customer GitHub App drift-guard malfunctioned";
const ISSUE_TITLE_LEAK_SUSPECTED =
  "[security/leak-suspected] GitHub App drift-guard log-leak tripwire";

// Manifest paths (workflow line 315-316 + Docker /app/infra fallback for prod runner).
const MANIFEST_FILE = "apps/web-platform/infra/github-app-manifest.json";
const MANIFEST_FILE_RUNNER = "infra/github-app-manifest.json";
const CUSTOMER_MANIFEST_FILE =
  "apps/web-platform/infra/github-app-customer-manifest.json";
const CUSTOMER_MANIFEST_FILE_RUNNER = "infra/github-app-customer-manifest.json";
const SUPPRESS_FILE = "apps/web-platform/infra/MANIFEST_DRIFT_SUPPRESS_UNTIL";

function resolveManifestPath(repoRel: string, runnerRel: string): string | null {
  if (existsSync(repoRel)) return repoRel;
  if (existsSync(runnerRel)) return runnerRel;
  return null;
}

// Suppression: strict ISO-8601 UTC + 30-day cap (workflow lines 328-334).
const SUPPRESS_TIMESTAMP_RE =
  /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$/;
const SUPPRESS_MAX_WINDOW_MS = 30 * 24 * 3600 * 1000;

// =============================================================================
// Leak tripwire — load-bearing security regex constants.
//
// Re-anchored here from the deleted contract test at
// apps/web-platform/test/github-app-drift-guard-contract.test.ts:26-34
// (deleted by TR9 PR-4). The base64-of-PEM tripwire catches the future-PR
// mistake where someone echoes $PRIVATE_KEY_B64 directly without decoding
// — the decoded PEM lines are individually scanned, but the un-decoded
// base64 form is a single line that bypasses line-by-line registration.
//
// `LS0tLS1CRUdJTi` is the deterministic base64 prefix of any standard PEM
// (`-----BEGIN `); the trailing `[A-Za-z0-9+/]` ensures the constant itself
// (no trailing alphanum) does NOT false-positive.
//
// CODEOWNERS gates future drift on these constants.
// =============================================================================

export const LEAK_TRIPWIRE_PEM_REGEX = "BEGIN [A-Z ]*PRIVATE KEY";
export const LEAK_TRIPWIRE_PEM_B64_REGEX = "LS0tLS1CRUdJTi[A-Za-z0-9+/]";
export const LEAK_TRIPWIRE_JWT_REGEX = "eyJ[A-Za-z0-9_-]{20,}";

// Hoisted to module scope (P3.1) so assertNoLeak doesn't recompile on each call.
const LEAK_TRIPWIRE_RE = new RegExp(
  `${LEAK_TRIPWIRE_PEM_REGEX}|${LEAK_TRIPWIRE_PEM_B64_REGEX}|${LEAK_TRIPWIRE_JWT_REGEX}`,
);

export class LeakDetectedError extends Error {
  constructor(label: string, matched: string) {
    super(`Leak tripwire fired at '${label}': pattern ${matched}`);
    this.name = "LeakDetectedError";
  }
}

/**
 * Scans `s` against the three leak-tripwire regex alternations. Throws
 * `LeakDetectedError` on match. Call at every emission site (Sentry
 * breadcrumb, issue body, Resend body, logs) BEFORE the value is emitted.
 *
 * Note: unlike the GHA workflow which scanned a tee-captured step-output.log
 * post-step, this TS implementation is a pre-emission gate. The defense
 * surface is structurally narrower (no implicit capture surface in Node);
 * the gate fires only at explicit `assertNoLeak` call sites. Any future
 * refactor that adds a new emission path MUST also route through this gate.
 */
export function assertNoLeak(label: string, s: string): void {
  const m = s.match(LEAK_TRIPWIRE_RE);
  if (m) {
    throw new LeakDetectedError(label, m[0].slice(0, 16) + "...");
  }
}

/**
 * Wrap a raw error before passing it to `reportSilentFallback`. If the
 * `.message` carries a PEM/JWT shape from an upstream library, replace it
 * with a redaction marker so Sentry never sees the leaked bytes. The
 * tripwire branch downstream still flips `leakDetected` separately.
 *
 * P2.1: previously every catch fed raw upstream errors through Sentry,
 * which could leak PEM bytes if @octokit/auth-app's error message ever
 * included the key body. This is a defensive ban on raw .message
 * forwarding to the observability pipe.
 */
export function redactedError(e: unknown): Error {
  const orig = e instanceof Error ? e : new Error(String(e));
  const msg = orig.message ?? "";
  const safeMsg = LEAK_TRIPWIRE_RE.test(msg)
    ? "[REDACTED — error message contained PEM/JWT shape]"
    : msg;
  const clean = new Error(safeMsg);
  clean.name = orig.name;
  return clean;
}

/**
 * Does a thrown error carry a PEM/JWT shape anywhere Inngest would persist it
 * (message, stack, Octokit request Authorization header, or the `cause` chain
 * it serializes to depth 5)? A leak that arrives as a THROWN error must take
 * the leak path, not be redacted into a routine `github_api_network` failure (#8726).
 */
function errorCarriesLeak(e: unknown, depth = 0): boolean {
  if (depth > 5 || e === null || e === undefined) return false;
  if (typeof e === "string") return LEAK_TRIPWIRE_RE.test(e);
  if (typeof e !== "object") return false;
  const rec = e as {
    message?: unknown;
    stack?: unknown;
    cause?: unknown;
    request?: { headers?: { authorization?: unknown; Authorization?: unknown } };
  };
  const authHdr =
    rec.request?.headers?.authorization ?? rec.request?.headers?.Authorization;
  return (
    LEAK_TRIPWIRE_RE.test(String(rec.message ?? "")) ||
    LEAK_TRIPWIRE_RE.test(String(rec.stack ?? "")) ||
    LEAK_TRIPWIRE_RE.test(String(authHdr ?? "")) ||
    errorCarriesLeak(rec.cause, depth + 1)
  );
}

/**
 * Pre-#8726 runs memoized `drift-check` as a bare DriftResult; a run resuming
 * across the deploy must still read it.
 */
function readDriftCheck(
  stored: { result: DriftResult; leakDetected: boolean } | DriftResult,
): { result: DriftResult; leakDetected: boolean } {
  return "result" in stored ? stored : { result: stored, leakDetected: false };
}

// =============================================================================
// Failure-routing types
// =============================================================================

type FailureLabel = "ci/auth-broken" | "ci/guard-broken";

interface DriftResult {
  failureMode: string;
  failureDetail: string;
  failureLabel: FailureLabel;
}

const EMPTY_RESULT: DriftResult = {
  failureMode: "",
  failureDetail: "",
  failureLabel: "ci/guard-broken",
};

function makeFailure(
  mode: string,
  detail: string,
  label: FailureLabel,
): DriftResult {
  return { failureMode: mode, failureDetail: detail, failureLabel: label };
}

// =============================================================================
// Manifest-diff routing (in-process now, no spawn) — AC8
// =============================================================================

/**
 * Map the pure manifest-diff TS module's result to a DriftResult.
 *
 * `scopePrefix === "installation_"` causes the failure-mode names to be
 * prefixed to preserve the existing routing taxonomy (installation_* family).
 * `installId` decorates the detail string with the installation id for
 * operator triage.
 */
function routeDiffResult(
  result: ManifestDiffResult,
  scopePrefix: "" | "installation_",
  installId?: string,
  unexpectedGrantLabel: FailureLabel = "ci/guard-broken",
): DriftResult | null {
  if (result.kind === "ok") return null;
  const installSuffix = installId ? `installation_id=${installId} ` : "";
  switch (result.kind) {
    case "permission_drift":
      if (scopePrefix === "installation_") {
        return makeFailure(
          "installation_permission_drift",
          `${installSuffix}${result.detail}`,
          "ci/auth-broken",
        );
      }
      return makeFailure("permission_drift", result.detail, "ci/auth-broken");
    case "permission_unexpected_grant":
      if (scopePrefix === "installation_") {
        return makeFailure(
          "installation_unexpected_grant",
          `${installSuffix}${result.detail}`,
          unexpectedGrantLabel,
        );
      }
      return makeFailure(
        "permission_unexpected_grant",
        result.detail,
        unexpectedGrantLabel,
      );
    case "response_shape_unparseable":
      if (scopePrefix === "installation_") {
        return makeFailure(
          "installation_response_shape_unparseable",
          `${installSuffix}${result.detail}`,
          "ci/guard-broken",
        );
      }
      return makeFailure(
        "response_shape_unparseable",
        result.detail,
        "ci/guard-broken",
      );
  }
}

// =============================================================================
// MANIFEST_DRIFT_SUPPRESS_UNTIL gate (AC9)
// =============================================================================

interface SuppressOutcome {
  active: boolean;
  warning?: string;
}

async function readSuppression(now: Date): Promise<SuppressOutcome> {
  if (!existsSync(SUPPRESS_FILE)) return { active: false };
  let raw = "";
  try {
    raw = await readFile(SUPPRESS_FILE, "utf-8");
  } catch {
    return { active: false };
  }
  const trimmed = raw.replace(/[\s\r\n]/g, "");
  if (!trimmed) return { active: false };
  if (!SUPPRESS_TIMESTAMP_RE.test(trimmed)) {
    return {
      active: false,
      warning: `MANIFEST_DRIFT_SUPPRESS_UNTIL must be strict ISO-8601 UTC; got '${trimmed.slice(0, 64)}'. Ignoring suppression.`,
    };
  }
  const suppressEpochMs = Date.parse(trimmed);
  if (Number.isNaN(suppressEpochMs)) {
    return {
      active: false,
      warning:
        "MANIFEST_DRIFT_SUPPRESS_UNTIL contains an unparseable timestamp; ignoring suppression.",
    };
  }
  const nowMs = now.getTime();
  if (suppressEpochMs - nowMs > SUPPRESS_MAX_WINDOW_MS) {
    return {
      active: false,
      warning: `MANIFEST_DRIFT_SUPPRESS_UNTIL exceeds 30-day cap (until ${trimmed}); ignoring suppression to prevent indefinite silence.`,
    };
  }
  if (nowMs < suppressEpochMs) {
    return { active: true, warning: `Manifest drift suppressed until ${trimmed}.` };
  }
  return { active: false };
}

// =============================================================================
// Probe — env guards + /app + manifest-diff + installation-diff (AC2, AC3, AC10)
// =============================================================================

// Case-insensitive RFC 8288 Link header `rel=next` detector (handles quoted and unquoted rel=next, including comma-delimited entries).
const LINK_NEXT_REL_RE = /(?:^|;)\s*rel\s*=\s*(?:"[^"]*\bnext\b[^"]*"|next(?:\s*[;,]|\s*$))/i;
// Log/detail control-char sanitizer without regex control-char literals (avoids no-control-regex warnings).
function stripControlChars(input: string): string {
  let out = "";
  for (let i = 0; i < input.length; i += 1) {
    const code = input.charCodeAt(i);
    if (
      code <= 0x1f ||
      code === 0x7f ||
      code === 0x2028 ||
      code === 0x2029
    ) {
      out += " ";
    } else {
      out += input[i];
    }
  }
  return out;
}
const OPS_EXTERNAL_INSTALL_DETAIL =
  "Privileged ops GitHub App has one or more installations outside the owning ops account; run scripts/restrict-ops-github-app.sh --stage audit and prune external installations.";

async function probeDriftGuard(args: {
  octokit: Octokit;
  logger: HandlerArgs["logger"];
}): Promise<DriftResult> {
  const { octokit, logger } = args;

  // --- Env guards (workflow lines 175-189; OAUTH_PROBE_GITHUB_CLIENT_ID moved to probeCustomerDriftGuard in #14428) ---
  const appId = process.env.GH_APP_DRIFTGUARD_APP_ID ?? "";
  const privateKeyB64 = process.env.GH_APP_DRIFTGUARD_PRIVATE_KEY_B64 ?? "";

  if (!appId) {
    return makeFailure(
      "missing_app_id",
      "GH_APP_DRIFTGUARD_APP_ID secret is not set",
      "ci/guard-broken",
    );
  }
  if (!/^[1-9][0-9]+$/.test(appId)) {
    return makeFailure(
      "app_id_not_numeric",
      "GH_APP_DRIFTGUARD_APP_ID is not a positive integer",
      "ci/guard-broken",
    );
  }
  if (!privateKeyB64) {
    return makeFailure(
      "missing_private_key",
      "GH_APP_DRIFTGUARD_PRIVATE_KEY_B64 secret is not set",
      "ci/guard-broken",
    );
  }

  // --- GET /app (workflow lines 243-292) ---
  let appData: {
    id?: number | string;
    slug?: string;
    client_id?: string;
    permissions?: Record<string, string>;
    events?: string[];
    [k: string]: unknown;
  };
  let appHeaders: Record<string, string | undefined> = {};
  try {
    // withGithubRetry absorbs a transient connect-timeout that previously threw
    // out of probeDriftGuard (landing in the handler catch → github_api_network).
    // It fires ONLY on a *thrown* transient network error — a real 401 is caught
    // below and *returned* as a DriftResult, never thrown, so the handler-level
    // github_app_401 retry (status-driven on the returned result) stays orthogonal
    // and the two layers never double-retry the same failure (#5230).
    const res = await withGithubRetry(() => octokit.request("GET /app"));
    appData = res.data as typeof appData;
    appHeaders = (res.headers ?? {}) as Record<string, string | undefined>;
  } catch (err) {
    if (err instanceof LeakDetectedError || errorCarriesLeak(err)) throw err;
    const e = err as Error & { status?: number; message?: string };
    if (e.status === 401) {
      return makeFailure(
        "github_app_401",
        `GET /app -> 401 Bad credentials. Either App ID ${appId} was deleted/suspended/swapped (drift) OR our PEM is stale vs GitHub-side rotation (guard mis-bootstrap). See runbook 401-disambiguation.`,
        "ci/auth-broken",
      );
    }
    if (typeof e.status === "number") {
      return makeFailure(
        "github_api_http",
        `GET /app -> HTTP ${e.status}`,
        "ci/guard-broken",
      );
    }
    return makeFailure(
      "github_api_network",
      `GET /app -> network error: ${e.name}: ${e.message ?? ""}`,
      "ci/guard-broken",
    );
  }
  void appHeaders;

  if (!appData || typeof appData !== "object") {
    return makeFailure(
      "github_api_invalid_json",
      "GET /app returned non-object body",
      "ci/guard-broken",
    );
  }

  const actualId =
    appData.id === undefined || appData.id === null ? "" : String(appData.id);
  if (!actualId) {
    return makeFailure(
      "github_api_missing_fields",
      "GET /app response missing id field",
      "ci/guard-broken",
    );
  }
  if (actualId !== appId) {
    return makeFailure(
      "app_id_mismatch",
      `GitHub App database ID drift: expected ${appId}, got ${actualId}`,
      "ci/auth-broken",
    );
  }

  // Unsuppressible ops App slug check (#14428).
  const actualSlug =
    typeof appData.slug === "string"
      ? stripControlChars(appData.slug).slice(0, 64)
      : "";
  if (actualSlug !== APP_SLUG_LITERAL.ops) {
    return makeFailure(
      "ops_slug_mismatch",
      `Ops GitHub App slug drift: expected ${APP_SLUG_LITERAL.ops}, got ${actualSlug || "<missing>"}`,
      "ci/auth-broken",
    );
  }

  // --- Single GET /app/installations (unsuppressible external-install scan BEFORE suppression & manifest diff) ---
  let installRes: {
    data: unknown;
    headers: Record<string, string | undefined>;
  };
  try {
    const r = await withGithubRetry(() =>
      octokit.request("GET /app/installations", {
        per_page: 100,
      }),
    );
    installRes = {
      data: r.data,
      headers: (r.headers ?? {}) as Record<string, string | undefined>,
    };
  } catch (err) {
    if (err instanceof LeakDetectedError || errorCarriesLeak(err)) throw err;
    const e = err as Error & { status?: number };
    return makeFailure(
      "installation_api_http",
      `GET /app/installations -> HTTP ${e.status ?? "network_error"}`,
      "ci/guard-broken",
    );
  }
  if (!Array.isArray(installRes.data)) {
    return makeFailure(
      "installation_list_shape_unparseable",
      "GET /app/installations response root is not an array",
      "ci/guard-broken",
    );
  }

  type ValidOpsInstallItem = {
    id?: number;
    account: { id: number };
    permissions?: Record<string, string>;
    events?: string[];
  };
  const validOpsInstalls: ValidOpsInstallItem[] = [];
  let sawMalformedInstall = false;
  let sawExternalInstall = false;

  for (const rawInstall of installRes.data) {
    if (
      typeof rawInstall !== "object" ||
      rawInstall === null ||
      Array.isArray(rawInstall)
    ) {
      sawMalformedInstall = true;
      continue;
    }
    const rec: Record<string, unknown> = rawInstall;
    const rawAccount = rec.account;
    if (
      typeof rawAccount !== "object" ||
      rawAccount === null ||
      Array.isArray(rawAccount)
    ) {
      sawMalformedInstall = true;
      continue;
    }
    const accountId = (rawAccount as Record<string, unknown>).id;
    if (
      typeof accountId !== "number" ||
      !Number.isSafeInteger(accountId) ||
      accountId <= 0
    ) {
      sawMalformedInstall = true;
      continue;
    }
    if (!isAllowedOpsInstallationAccount(accountId)) {
      sawExternalInstall = true;
      continue;
    }
    validOpsInstalls.push({
      id: typeof rec.id === "number" ? rec.id : undefined,
      account: { id: accountId },
      permissions:
        typeof rec.permissions === "object" &&
        rec.permissions !== null &&
        !Array.isArray(rec.permissions)
          ? (rec.permissions as Record<string, string>)
          : undefined,
      events: Array.isArray(rec.events)
        ? rec.events.filter((e): e is string => typeof e === "string")
        : undefined,
    });
  }

  // External installation always escalates as ci/auth-broken ahead of malformed siblings,
  // pagination truncation, suppression, or manifest diff, with strictly neutral detail.
  if (sawExternalInstall) {
    return makeFailure(
      "ops_external_installation",
      OPS_EXTERNAL_INSTALL_DETAIL,
      "ci/auth-broken",
    );
  }
  if (sawMalformedInstall) {
    return makeFailure(
      "installation_list_shape_unparseable",
      "GET /app/installations contained an entry with missing or invalid account.id",
      "ci/guard-broken",
    );
  }

  const linkHeader = installRes.headers.link ?? "";
  if (LINK_NEXT_REL_RE.test(linkHeader)) {
    return makeFailure(
      "installation_list_truncated",
      'GET /app/installations returned a paginated response (Link: rel="next" present); per-page bump or pagination loop required',
      "ci/guard-broken",
    );
  }

  // --- Unauthenticated GET /apps/soleur-ai visibility probe (unsuppressible, #14428) ---
  // Note: withGithubRetry retries only thrown transient network errors and shares
  // GitHub's 60 req/hr unauthenticated IP budget (1 call/hr from this cron).
  try {
    const visUrl = githubEgressUrl(
      `https://api.github.com/apps/${APP_SLUG_LITERAL.ops}`,
      "cron-github-app-drift-guard",
    );
    const visRes = await withGithubRetry(() =>
      fetch(visUrl, {
        method: "GET",
        redirect: "manual",
        headers: {
          Accept: "application/vnd.github+json",
          "X-GitHub-Api-Version": "2022-11-28",
          "User-Agent": "soleur-drift-guard/1.0",
        },
        signal: AbortSignal.timeout(10_000),
      }),
    );
    await visRes.body?.cancel().catch(() => {
      /* review: swallowed */
    });
    if (visRes.status === 200) {
      return makeFailure(
        "ops_app_public",
        "Ops GitHub App visibility probe returned HTTP 200 (public); expected HTTP 404 (private).",
        "ci/auth-broken",
      );
    }
    if (visRes.status !== 404) {
      const rawRemaining = visRes.headers.get("x-ratelimit-remaining") ?? "";
      const remaining = /^\d+$/.test(rawRemaining) ? rawRemaining : "unknown";
      const rawReset = visRes.headers.get("x-ratelimit-reset") ?? "";
      const reset = /^\d+$/.test(rawReset) ? rawReset : "unknown";
      return makeFailure(
        "ops_visibility_probe_failed",
        `Unauthenticated ops App visibility probe returned HTTP ${visRes.status} (x-ratelimit-remaining=${remaining}, x-ratelimit-reset=${reset}).`,
        "ci/guard-broken",
      );
    }
  } catch (err) {
    if (err instanceof LeakDetectedError || errorCarriesLeak(err)) throw err;
    const cleanErr = redactedError(err);
    const safeMsg = stripControlChars(cleanErr.message).slice(0, 200);
    return makeFailure(
      "ops_visibility_probe_failed",
      `Unauthenticated ops App visibility probe failed: ${cleanErr.name}: ${safeMsg}`,
      "ci/guard-broken",
    );
  }

  // --- Manifest-diff (App-level + per-installation; gated by MANIFEST_DRIFT_SUPPRESS_UNTIL) ---
  const suppress = await readSuppression(new Date());
  if (suppress.warning) {
    // P2.2: the operator-written suppression-warning string is bounded but
    // could in theory be tampered with. Gate it through the leak tripwire
    // so an attacker who lands a PEM into the file can't smuggle it into
    // the pino log via this code path.
    assertNoLeak("suppress-warning", suppress.warning);
    logger.warn({ fn: "cron-github-app-drift-guard" }, suppress.warning);
  }

  // P3.4: single existsSync read (was twice — wasteful + race-y).
  const manifestPath = resolveManifestPath(MANIFEST_FILE, MANIFEST_FILE_RUNNER);
  if (suppress.active || !manifestPath) {
    return EMPTY_RESULT;
  }

  // Read manifest ONCE. Parse failures are an operator-fixable inventory bug,
  // not a drift signal — route to ci/guard-broken via a dedicated failure mode.
  let manifest: AppManifest;
  try {
    const raw = await readFile(manifestPath, "utf-8");
    manifest = JSON.parse(raw) as AppManifest;
  } catch (err) {
    const e = err as Error;
    return makeFailure(
      "manifest_unparseable",
      `Could not read/parse ${manifestPath}: ${e.name}: ${e.message}`,
      "ci/guard-broken",
    );
  }

  // App-level diff: feed parsed /app body directly to the pure diff module.
  {
    const result = diffGithubAppManifest(manifest, {
      permissions: appData.permissions,
      events: appData.events,
    });
    const routed = routeDiffResult(result, "");
    if (routed) return routed;
  }

  // Per-installation diff: explicitly restricted to allowed ops accounts (CLO L2 defense-in-depth).
  for (const install of validOpsInstalls) {
    if (!isAllowedOpsInstallationAccount(install.account.id)) continue;
    const installId = install.id ? String(install.id) : "unknown";
    const result = diffGithubAppManifest(manifest, {
      permissions: install.permissions ?? {},
      events: install.events ?? [],
    });
    const routed = routeDiffResult(result, "installation_", installId);
    if (routed) return routed;
  }

  return EMPTY_RESULT;
}

type CustomerDriftStatus = "unprovisioned" | "ok" | "failed";

/**
 * ADR-350 (Wave 3B PR 1): Least-privilege Customer GitHub App drift probe.
 * Skips cleanly ONLY when BOTH CUSTOMER_GITHUB_APP_ID and CUSTOMER_GITHUB_APP_PRIVATE_KEY
 * are unset. Half-provisioned state fails loud (ci/guard-broken).
 */
async function probeCustomerDriftGuard(args: {
  logger: HandlerArgs["logger"];
}): Promise<{ status: CustomerDriftStatus; result: DriftResult }> {
  const { logger } = args;
  const appId = (process.env.CUSTOMER_GITHUB_APP_ID ?? "").trim();
  const privateKey = process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY ?? "";

  if (!appId && !privateKey) {
    return { status: "unprovisioned", result: EMPTY_RESULT };
  }
  if (!appId) {
    return {
      status: "failed",
      result: makeFailure(
        "customer_missing_app_id",
        "CUSTOMER_GITHUB_APP_PRIVATE_KEY is set but CUSTOMER_GITHUB_APP_ID is unset",
        "ci/guard-broken",
      ),
    };
  }
  if (!/^[1-9][0-9]+$/.test(appId)) {
    return {
      status: "failed",
      result: makeFailure(
        "customer_app_id_not_numeric",
        "CUSTOMER_GITHUB_APP_ID is not a positive integer",
        "ci/guard-broken",
      ),
    };
  }
  if (!privateKey) {
    return {
      status: "failed",
      result: makeFailure(
        "customer_missing_private_key",
        "CUSTOMER_GITHUB_APP_ID is set but CUSTOMER_GITHUB_APP_PRIVATE_KEY is unset",
        "ci/guard-broken",
      ),
    };
  }
  const expectedClientId = (process.env.OAUTH_PROBE_GITHUB_CLIENT_ID ?? "").trim();

  const { octokit } = await createAppJwtOctokit({
    appIdEnv: "CUSTOMER_GITHUB_APP_ID",
    privateKeyEnv: "CUSTOMER_GITHUB_APP_PRIVATE_KEY",
  });

  let appData: {
    id?: number | string;
    client_id?: string;
    slug?: string;
    permissions?: Record<string, string>;
    events?: string[];
    [k: string]: unknown;
  };
  try {
    const res = await withGithubRetry(() =>
      (octokit as unknown as Octokit).request("GET /app"),
    );
    appData = res.data as typeof appData;
  } catch (err) {
    if (err instanceof LeakDetectedError || errorCarriesLeak(err)) throw err;
    const e = err as Error & { status?: number; message?: string };
    if (e.status === 401) {
      return {
        status: "failed",
        result: makeFailure(
          "github_app_401",
          `Customer GET /app -> 401 Bad credentials for App ID ${appId}`,
          "ci/auth-broken",
        ),
      };
    }
    if (typeof e.status === "number") {
      return {
        status: "failed",
        result: makeFailure(
          "github_api_http",
          `Customer GET /app -> HTTP ${e.status}`,
          "ci/guard-broken",
        ),
      };
    }
    return {
      status: "failed",
      result: makeFailure(
        "github_api_network",
        `Customer GET /app -> network error: ${e.name}: ${e.message ?? ""}`,
        "ci/guard-broken",
      ),
    };
  }

  if (!appData || typeof appData !== "object") {
    return {
      status: "failed",
      result: makeFailure(
        "github_api_invalid_json",
        "Customer GET /app returned non-object body",
        "ci/guard-broken",
      ),
    };
  }

  const actualId =
    appData.id === undefined || appData.id === null ? "" : String(appData.id);
  const actualClientId =
    typeof appData.client_id === "string"
      ? stripControlChars(appData.client_id).slice(0, 64)
      : "";
  if (!actualId || !actualClientId) {
    return {
      status: "failed",
      result: makeFailure(
        "github_api_missing_fields",
        "Customer GET /app response missing id or client_id field",
        "ci/guard-broken",
      ),
    };
  }
  if (actualId !== appId) {
    return {
      status: "failed",
      result: makeFailure(
        "app_id_mismatch",
        `Customer GitHub App ID drift: expected ${appId}, got ${actualId}`,
        "ci/auth-broken",
      ),
    };
  }
  const actualSlug =
    typeof appData.slug === "string"
      ? stripControlChars(appData.slug).slice(0, 64)
      : "";
  if (actualSlug !== APP_SLUG_LITERAL.customer) {
    return {
      status: "failed",
      result: makeFailure(
        "customer_slug_mismatch",
        `Customer GitHub App slug drift: expected ${APP_SLUG_LITERAL.customer}, got ${actualSlug || "<missing>"}`,
        "ci/auth-broken",
      ),
    };
  }

  // Evaluate OAuth client_id parity AFTER slug + CLO C3 manifest/installation
  // privilege-escalation checks so pre-O1 client_id_mismatch never blinds
  // unexpected permission grants on soleur-customer, while remaining unsuppressible
  // when MANIFEST_DRIFT_SUPPRESS_UNTIL is active.
  const oauthClientIdFailure: DriftResult | null = !expectedClientId
    ? makeFailure(
        "missing_expected_client_id",
        "OAUTH_PROBE_GITHUB_CLIENT_ID secret is not set",
        "ci/guard-broken",
      )
    : actualClientId !== expectedClientId
      ? makeFailure(
          "client_id_mismatch",
          `Customer GitHub App client_id drift: expected ${stripControlChars(expectedClientId).slice(0, 64)}, got ${actualClientId}`,
          "ci/auth-broken",
        )
      : null;

  const suppress = await readSuppression(new Date());
  if (!suppress.active) {
    const manifestPath = resolveManifestPath(
      CUSTOMER_MANIFEST_FILE,
      CUSTOMER_MANIFEST_FILE_RUNNER,
    );
    if (!manifestPath) {
      return {
        status: "failed",
        result: makeFailure(
          "manifest_unparseable",
          `Customer manifest missing at ${CUSTOMER_MANIFEST_FILE} and ${CUSTOMER_MANIFEST_FILE_RUNNER}`,
          "ci/guard-broken",
        ),
      };
    }

    let manifest: AppManifest;
    try {
      manifest = JSON.parse(await readFile(manifestPath, "utf-8")) as AppManifest;
    } catch (err) {
      const e = err as Error;
      return {
        status: "failed",
        result: makeFailure(
          "manifest_unparseable",
          `Could not read/parse ${manifestPath}: ${e.name}: ${e.message}`,
          "ci/guard-broken",
        ),
      };
    }

    // On the least-privilege Customer App (ADR-350 / CLO C3), ANY unexpected permission grant
    // (e.g. secrets:write, administration:write) is a high-priority privilege-escalation alarm
    // routed to ci/auth-broken rather than low-priority ci/guard-broken.
    const appDiff = routeDiffResult(
      diffGithubAppManifest(manifest, {
        permissions: appData.permissions,
        events: appData.events,
      }),
      "",
      undefined,
      "ci/auth-broken",
    );
    if (appDiff) return { status: "failed", result: appDiff };

    let installRes: {
      data: unknown;
      headers: Record<string, string | undefined>;
    };
    try {
      const r = await withGithubRetry(() =>
        (octokit as unknown as Octokit).request("GET /app/installations", {
          per_page: 100,
        }),
      );
      installRes = {
        data: r.data,
        headers: (r.headers ?? {}) as Record<string, string | undefined>,
      };
    } catch (err) {
      if (err instanceof LeakDetectedError || errorCarriesLeak(err)) throw err;
      const e = err as Error & { status?: number };
      return {
        status: "failed",
        result: makeFailure(
          "installation_api_http",
          `Customer GET /app/installations -> HTTP ${e.status ?? "network_error"}`,
          "ci/guard-broken",
        ),
      };
    }
    if (LINK_NEXT_REL_RE.test(installRes.headers.link ?? "")) {
      return {
        status: "failed",
        result: makeFailure(
          "installation_list_truncated",
          "Customer GET /app/installations returned paginated response",
          "ci/guard-broken",
        ),
      };
    }
    if (!Array.isArray(installRes.data)) {
      return {
        status: "failed",
        result: makeFailure(
          "installation_list_shape_unparseable",
          "Customer GET /app/installations response root is not an array",
          "ci/guard-broken",
        ),
      };
    }
    for (const rawInstall of installRes.data) {
      if (
        typeof rawInstall !== "object" ||
        rawInstall === null ||
        Array.isArray(rawInstall)
      ) {
        return {
          status: "failed",
          result: makeFailure(
            "installation_list_shape_unparseable",
            "Customer GET /app/installations contained a malformed entry",
            "ci/guard-broken",
          ),
        };
      }
      const rec: Record<string, unknown> = rawInstall;
      const permissions =
        typeof rec.permissions === "object" &&
        rec.permissions !== null &&
        !Array.isArray(rec.permissions)
          ? (rec.permissions as Record<string, string>)
          : {};
      const events = Array.isArray(rec.events)
        ? rec.events.filter((e): e is string => typeof e === "string")
        : [];
      // Keep public issue detail neutral: omit raw customer installation IDs.
      const routed = routeDiffResult(
        diffGithubAppManifest(manifest, {
          permissions,
          events,
        }),
        "installation_",
        undefined,
        "ci/auth-broken",
      );
      if (routed) return { status: "failed", result: routed };
    }
  }

  if (oauthClientIdFailure) {
    return { status: "failed", result: oauthClientIdFailure };
  }

  logger.info(
    { fn: "cron-github-app-drift-guard", target: "customer" },
    "Customer GitHub App drift-guard green",
  );
  return { status: "ok", result: EMPTY_RESULT };
}

// =============================================================================
// Issue body builders + filing (AC4, AC6)
// =============================================================================

function buildFailureIssueBody(args: {
  failureMode: string;
  failureDetail: string;
  failureLabel: FailureLabel;
  detectedAtIso: string;
  runUrl: string;
  runbookUrl: string;
}): string {
  return [
    "## GitHub App drift-guard failed",
    "",
    `- **Failure mode:** \`${args.failureMode}\``,
    `- **Detail:** ${args.failureDetail}`,
    `- **Routed to:** \`${args.failureLabel}\``,
    `- **Detected at:** ${args.detectedAtIso}`,
    `- **Run log:** ${args.runUrl}`,
    "",
    "### What to do",
    "",
    `See [github-app-drift.md runbook](${args.runbookUrl}).`,
    "",
    "**Tracks:** #3187",
    "",
  ].join("\n");
}

function buildLeakIssueBody(args: {
  detectedAtIso: string;
  runUrl: string;
}): string {
  return [
    "## Leak tripwire fired",
    "",
    "A PEM-block header or JWT-shaped string was found in handler-emitted output. Treat as credential leak suspected until proven otherwise.",
    "",
    `- **Detected at:** ${args.detectedAtIso}`,
    `- **Run log:** ${args.runUrl}`,
    "",
    "### What to do",
    "",
    "1. Open the run log and inspect the offending lines (do NOT paste them here).",
    "2. If a real credential leaked: rotate the GitHub App private key immediately (see runbook).",
    "3. Update the handler to mask whatever path leaked.",
    "",
    "**Tracks:** #3187",
    "",
  ].join("\n");
}

async function handleFailureIssue(args: {
  octokit: Octokit;
  result: DriftResult;
  detectedAtIso: string;
  runUrl: string;
  runbookUrl: string;
  authBrokenTitle?: string;
  guardBrokenTitle?: string;
}): Promise<void> {
  const { octokit, result } = args;
  const owner = PROBE_ISSUE_OWNER;
  const repo = PROBE_ISSUE_REPO;
  const authBrokenTitle = args.authBrokenTitle ?? ISSUE_TITLE_AUTH_BROKEN;
  const guardBrokenTitle = args.guardBrokenTitle ?? ISSUE_TITLE_GUARD_BROKEN;
  const title =
    result.failureLabel === "ci/auth-broken"
      ? authBrokenTitle
      : guardBrokenTitle;
  const body = buildFailureIssueBody({
    failureMode: result.failureMode,
    failureDetail: result.failureDetail,
    failureLabel: result.failureLabel,
    detectedAtIso: args.detectedAtIso,
    runUrl: args.runUrl,
    runbookUrl: args.runbookUrl,
  });

  // Pre-emission leak scan — guards against the failureDetail field
  // accidentally containing a PEM/JWT (e.g., a future bug echoing $JWT).
  assertNoLeak("issue-body", body);

  // Failure path: file new issue OR add comment to existing one matching EXACT title
  // (prevents ops/customer drift issues from colliding under substring search).
  if (result.failureMode !== "") {
    const search = await withGithubRetry(() =>
      octokit.request("GET /search/issues", {
        q: `repo:${owner}/${repo} is:issue is:open label:"${result.failureLabel}" in:title "GitHub App drift-guard"`,
        per_page: 20,
      }),
    );
    const items = (search.data.items ?? []) as Array<{
      number: number;
      title?: string;
    }>;
    const existing = items.find((i) => i.title === title);
    if (existing) {
      const commentBody = `Drift-guard failed again at ${args.detectedAtIso} — \`${result.failureMode}\`: ${result.failureDetail}. Run: ${args.runUrl}`;
      assertNoLeak("issue-comment", commentBody);
      await withGithubRetry(() =>
        octokit.request(
          "POST /repos/{owner}/{repo}/issues/{issue_number}/comments",
          {
            owner,
            repo,
            issue_number: existing.number,
            body: commentBody,
          },
        ),
      );
      return;
    }
    await withGithubRetry(() =>
      octokit.request("POST /repos/{owner}/{repo}/issues", {
        owner,
        repo,
        title,
        labels: [result.failureLabel, "priority/p1-high"],
        body,
      }),
    );
    return;
  }

  // Success path: auto-close stale issues ONLY when title matches this target's exact title.
  for (const label of ["ci/auth-broken", "ci/guard-broken"] as const) {
    const expectedTitle =
      label === "ci/auth-broken" ? authBrokenTitle : guardBrokenTitle;
    const search = await withGithubRetry(() =>
      octokit.request("GET /search/issues", {
        q: `repo:${owner}/${repo} is:issue is:open label:"${label}" in:title "GitHub App drift-guard"`,
        per_page: 20,
      }),
    );
    const items = (search.data.items ?? []) as Array<{
      number: number;
      title?: string;
    }>;
    const stale = items.find((i) => i.title === expectedTitle);
    if (!stale) continue;
    await withGithubRetry(() =>
      octokit.request(
        "POST /repos/{owner}/{repo}/issues/{issue_number}/comments",
        {
          owner,
          repo,
          issue_number: stale.number,
          body: `Drift-guard green at ${args.detectedAtIso}. App identity and manifest permissions matched; leak tripwire passed. Run: ${args.runUrl}`,
        },
      ),
    );
    await withGithubRetry(() =>
      octokit.request("PATCH /repos/{owner}/{repo}/issues/{issue_number}", {
        owner,
        repo,
        issue_number: stale.number,
        state: "closed",
      }),
    );
  }
}

async function handleLeakIssue(args: {
  octokit: Octokit;
  detectedAtIso: string;
  runUrl: string;
}): Promise<void> {
  const { octokit } = args;
  const owner = PROBE_ISSUE_OWNER;
  const repo = PROBE_ISSUE_REPO;
  // Non-idempotent POST — own withGithubRetry wrapper (#5230).
  await withGithubRetry(() =>
    octokit.request("POST /repos/{owner}/{repo}/issues", {
      owner,
      repo,
      title: ISSUE_TITLE_LEAK_SUSPECTED,
      labels: ["security/leak-suspected", "ci/guard-broken", "priority/p1-high"],
      body: buildLeakIssueBody({
        detectedAtIso: args.detectedAtIso,
        runUrl: args.runUrl,
      }),
    }),
  );
}

// =============================================================================
// Resend HTTP POST (AC5)
// =============================================================================

async function notifyOpsEmail(args: {
  result: DriftResult;
  leakDetected: boolean;
  runUrl: string;
  target?: "ops" | "customer";
}): Promise<void> {
  const apiKey = process.env.RESEND_API_KEY;
  if (!apiKey) return; // silent skip mirrors GHA composite action gate
  const runbookUrl =
    "https://github.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/operations/runbooks/github-app-drift.md";
  const target = args.target ?? "ops";
  const targetPrefix = target === "customer" && !args.leakDetected ? "Customer " : "";
  const subjectMode = args.leakDetected ? "leak-suspected" : args.result.failureMode;
  const subject = `[Soleur Ops] ${targetPrefix}GitHub App drift-guard: ${subjectMode}`;
  const failureMode = args.leakDetected
    ? "leak_tripwire_fired"
    : args.result.failureMode;
  const detail = args.leakDetected
    ? "PEM or JWT-shaped string found in handler-emitted output"
    : args.result.failureDetail;
  const label = args.leakDetected
    ? "security/leak-suspected"
    : args.result.failureLabel;
  const html = [
    `<p><strong>Target:</strong> ${target}</p>`,
    `<p><strong>Failure mode:</strong> ${failureMode}</p>`,
    `<p><strong>Detail:</strong> ${detail}</p>`,
    `<p><strong>Label:</strong> ${label}</p>`,
    `<p><a href="${args.runUrl}">Run log</a></p>`,
    `<p>Runbook: <a href="${runbookUrl}">github-app-drift.md</a></p>`,
  ].join("\n");
  assertNoLeak("resend-body", html);
  assertNoLeak("resend-subject", subject);
  // `from` must sit on a Resend-VERIFIED domain. jikigai.com carries neither
  // `resend._domainkey` nor `send.` records, so a send from it is rejected by
  // the vendor outright -- this alert path had been dead since it was written.
  const resp = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: "Soleur Ops <noreply@soleur.ai>",
      to: ["ops@jikigai.com"],
      subject,
      html,
    }),
    signal: AbortSignal.timeout(RESEND_TIMEOUT_MS),
  });
  if (!resp.ok) {
    // Discarding this response is what made the dead sender invisible: a
    // drift-guard that cannot deliver its alarm still reported success.
    //
    // The body carries the reason the status does not. This file handles PEM
    // and JWT material, so the vendor text goes through assertNoLeak before it
    // reaches Sentry -- same treatment every other outbound string here gets.
    const detail = (await resp.text().catch(() => "")).slice(0, 512);
    assertNoLeak("resend-error-body", detail);
    reportSilentFallback(
      redactedError(new Error(`Resend POST returned ${resp.status}`)),
      {
        feature: "cron-github-app-drift-guard",
        op: "notify-ops-email",
        message: "Resend email POST failed",
        tags: { resend_status: String(resp.status) },
        extra: {
          fn: "cron-github-app-drift-guard",
          statusCode: resp.status,
          detail,
        },
      },
    );
  }
}

// =============================================================================
// Handler entry point
// =============================================================================

/**
 * Every leak arm reports here, INSIDE its step so a replay does not repeat it
 * (#8726). Carries no matched text: that is the thing the tripwire withholds.
 */
function reportLeakTripwire(stepId: string, coFailureMode = ""): void {
  reportSilentFallback(null, {
    feature: "cron-github-app-drift-guard",
    op: "leak-tripwire",
    message: "Leak tripwire fired — routing to [security/leak-suspected]",
    // coFailureMode: the drift verdict the leak displaced (an enum, never text).
    extra: { fn: "cron-github-app-drift-guard", step: stepId, coFailureMode },
  });
}

export async function cronGithubAppDriftGuardHandler({
  step,
  logger,
  attempt,
  maxAttempts,
}: HandlerArgs): Promise<{
  failureMode: string;
  failureLabel: FailureLabel | "security/leak-suspected";
  leakDetected: boolean;
  customerStatus: CustomerDriftStatus;
}> {
  // Step 1: drift-check (env guards + /app + manifest-diff + install-diff).
  // App-level JWT Octokit — the only auth that hits GET /app + GET /app/installations.
  // #8726 — every verdict leaves this step as a RETURNED value, decided while
  // the error is live: a LeakDetectedError (or any leak-carrying error) thrown
  // out would reach the handler as the SDK's rebuilt StepError, with its class,
  // name and fields gone. A non-final attempt still throws so Inngest retries.
  const drift = readDriftCheck(
    await step.run(
      "drift-check",
      async (): Promise<{ result: DriftResult; leakDetected: boolean }> => {
        let probedMode = "";
        try {
          const { octokit } = await createAppJwtOctokit();
          let probed = await probeDriftGuard({
            octokit: octokit as unknown as Octokit,
            logger,
          });
          if (probed.failureMode === "github_app_401") {
            logger.warn(
              { fn: "cron-github-app-drift-guard" },
              "github_app_401 on drift-check — retrying once after 1s",
            );
            await new Promise((r) => setTimeout(r, 1_000));
            const { octokit: retryOctokit } = await createAppJwtOctokit();
            probed = await probeDriftGuard({
              octokit: retryOctokit as unknown as Octokit,
              logger,
            });
          }
          probedMode = probed.failureMode;
          // A step's return value is persisted in Inngest run state, and the
          // network branch echoes raw upstream error text into failureDetail.
          // Scan it before it leaves the step.
          assertNoLeak("drift-result", JSON.stringify(probed));
          return { result: probed, leakDetected: false };
        } catch (err) {
          if (err instanceof LeakDetectedError || errorCarriesLeak(err)) {
            reportLeakTripwire("drift-check", probedMode);
            return { result: EMPTY_RESULT, leakDetected: true };
          }
          if (!isFinalAttempt({ attempt, maxAttempts })) throw err;
          // Final attempt: report once, here, with the live error's name (the
          // rebuilt StepError outside the step would say "Error").
          const e = redactedError(err);
          reportSilentFallback(e, {
            feature: "cron-github-app-drift-guard",
            op: "probeDriftGuard",
            message: "Drift probe threw — converting to github_api_network",
            extra: { fn: "cron-github-app-drift-guard" },
          });
          return {
            result: makeFailure(
              "github_api_network",
              `probeDriftGuard threw: ${e.name}: ${e.message}`,
              "ci/guard-broken",
            ),
            leakDetected: false,
          };
        }
      },
    ),
  );
  const result = drift.result;
  let leakDetected = drift.leakDetected;

  // Step 1b (ADR-350): isolated customer GitHub App drift check.
  const customerDrift = await step.run(
    "drift-check-customer",
    async (): Promise<{
      status: CustomerDriftStatus;
      result: DriftResult;
      leakDetected: boolean;
    }> => {
      let probedMode = "";
      try {
        let probed = await probeCustomerDriftGuard({ logger });
        if (probed.result.failureMode === "github_app_401") {
          logger.warn(
            { fn: "cron-github-app-drift-guard", target: "customer", attempt: 1 },
            "Customer drift-guard hit transient github_app_401; retrying once after 1s with fresh JWT",
          );
          await new Promise((r) => setTimeout(r, 1_000));
          probed = await probeCustomerDriftGuard({ logger });
        }
        probedMode = probed.result.failureMode;
        assertNoLeak("customer-drift-result", JSON.stringify(probed.result));
        return {
          status: probed.status,
          result: probed.result,
          leakDetected: false,
        };
      } catch (err) {
        if (err instanceof LeakDetectedError || errorCarriesLeak(err)) {
          reportLeakTripwire("drift-check-customer", probedMode);
          return {
            status: "failed",
            result: EMPTY_RESULT,
            leakDetected: true,
          };
        }
        if (!isFinalAttempt({ attempt, maxAttempts })) throw err;
        const e = redactedError(err);
        reportSilentFallback(e, {
          feature: "cron-github-app-drift-guard",
          op: "probeCustomerDriftGuard",
          message: "Customer drift probe threw — converting to github_api_network",
          extra: { fn: "cron-github-app-drift-guard", target: "customer" },
        });
        return {
          status: "failed",
          result: makeFailure(
            "github_api_network",
            `probeCustomerDriftGuard threw: ${e.name}: ${e.message}`,
            "ci/guard-broken",
          ),
          leakDetected: false,
        };
      }
    },
  );
  const customerStatus = customerDrift.status;
  const customerResult = customerDrift.result;
  leakDetected = leakDetected || customerDrift.leakDetected;

  const detectedAtIso = new Date().toISOString();
  // P2.3: previously a dead GHA actions URL. The drift-guard now lives in
  // Inngest + Sentry Crons, so point operator triage at the Sentry monitor.
  const runUrl =
    "https://de.sentry.io/organizations/jikigai-eu/crons/scheduled-github-app-drift-guard/";
  const runbookUrl =
    "https://github.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/operations/runbooks/github-app-drift.md";

  // Step 2: issue-handling — failure / leak / recovery paths.
  //
  // Sharp-Edge #2 (TR9 PR-4 plan): issue ops MUST use an installation-scoped
  // Octokit. The app-level JWT (correct for /app + /app/installations) 404s
  // on /repos/{owner}/{repo}/issues — the JWT has no installation context to
  // bind a repo write to. `createProbeOctokit()` discovers the installation
  // for jikig-ai/soleur and returns an installation-scoped client. Mirror of
  // cron-oauth-probe.ts's same split.
  // Each later step returns its own leak verdict from a callback-local flag,
  // and the handler folds it in below: a handler-scope assignment inside the
  // callback would be lost when Inngest re-enters the handler (#8726).
  const issueHandling = await step.run("issue-handling", async () => {
    let leak = false;
    const reportIssueWriteError = (err: unknown, targetFailureMode: string) => {
      const op =
        (err as { status?: number }).status === 403
          ? "issue_write_403"
          : "handleIssue";
      reportSilentFallback(redactedError(err), {
        feature: "cron-github-app-drift-guard",
        op,
        message: "GitHub tracking-issue file/comment/close failed",
        extra: {
          fn: "cron-github-app-drift-guard",
          failureMode: targetFailureMode,
          leakDetected: leakDetected || leak,
        },
      });
    };
    let octokit: Octokit;
    try {
      octokit = (await createProbeOctokit()) as unknown as Octokit;
    } catch (err) {
      if (err instanceof LeakDetectedError || errorCarriesLeak(err)) {
        leak = true;
        reportLeakTripwire("issue-handling");
        return { leakDetected: leak };
      }
      reportIssueWriteError(
        err,
        result.failureMode !== "" ? result.failureMode : customerResult.failureMode,
      );
      return { leakDetected: leak };
    }
    if (leakDetected) {
      try {
        await handleLeakIssue({ octokit, detectedAtIso, runUrl });
      } catch (err) {
        reportIssueWriteError(err, result.failureMode);
      }
      return { leakDetected: leak };
    }

    const targets: Array<{
      res: DriftResult;
      authBrokenTitle?: string;
      guardBrokenTitle?: string;
    }> = [{ res: result }];
    if (customerStatus !== "unprovisioned") {
      targets.push({
        res: customerResult,
        authBrokenTitle: ISSUE_TITLE_CUSTOMER_AUTH_BROKEN,
        guardBrokenTitle: ISSUE_TITLE_CUSTOMER_GUARD_BROKEN,
      });
    }

    for (const t of targets) {
      try {
        await handleFailureIssue({
          octokit,
          result: t.res,
          detectedAtIso,
          runUrl,
          runbookUrl,
          authBrokenTitle: t.authBrokenTitle,
          guardBrokenTitle: t.guardBrokenTitle,
        });
      } catch (err) {
        if (err instanceof LeakDetectedError || errorCarriesLeak(err)) {
          leak = true;
          reportLeakTripwire("issue-handling");
          try {
            await handleLeakIssue({ octokit, detectedAtIso, runUrl });
          } catch (leakWriteErr) {
            reportIssueWriteError(leakWriteErr, t.res.failureMode);
          }
          break;
        }
        reportIssueWriteError(err, t.res.failureMode);
      }
    }
    return { leakDetected: leak };
  });
  leakDetected = leakDetected || issueHandling?.leakDetected === true;

  const effectiveResult =
    result.failureMode !== "" ? result : customerResult;

  // Step 3: notify-ops-email — fires on failure (ops, customer, or BOTH) OR leak.
  if (effectiveResult.failureMode !== "" || leakDetected) {
    const notify = await step.run("notify-ops-email", async () => {
      let leak = false;
      const sendTarget = async (
        res: DriftResult,
        target: "ops" | "customer",
        isLeak: boolean,
      ) => {
        try {
          await notifyOpsEmail({ result: res, leakDetected: isLeak, runUrl, target });
        } catch (err) {
          if (err instanceof LeakDetectedError || errorCarriesLeak(err)) {
            leak = true;
            reportLeakTripwire("notify-ops-email");
          } else {
            reportSilentFallback(redactedError(err), {
              feature: "cron-github-app-drift-guard",
              op: "notify-ops-email",
              message: "Resend HTTP POST failed",
              extra: {
                fn: "cron-github-app-drift-guard",
                target,
                failureMode: res.failureMode,
                leakDetected: isLeak,
              },
            });
          }
        }
      };
      if (leakDetected) {
        await sendTarget(effectiveResult, result.failureMode !== "" ? "ops" : "customer", true);
      } else {
        if (result.failureMode !== "") {
          await sendTarget(result, "ops", false);
        }
        if (customerResult.failureMode !== "") {
          await sendTarget(customerResult, "customer", false);
        }
      }
      return { leakDetected: leak };
    });
    leakDetected = leakDetected || notify?.leakDetected === true;
  }

  // Step 4: sentry-heartbeat — single end-of-job POST.
  await step.run("sentry-heartbeat", async () => {
    await postSentryHeartbeat({
      ok: effectiveResult.failureMode === "" && !leakDetected,
      sentryMonitorSlug: SENTRY_MONITOR_SLUG,
      cronName: "cron-github-app-drift-guard",
      logger,
    });
  });

  return {
    failureMode: leakDetected ? "leak_tripwire_fired" : effectiveResult.failureMode,
    failureLabel: leakDetected
      ? "security/leak-suspected"
      : effectiveResult.failureLabel,
    leakDetected,
    customerStatus,
  };
}

// =============================================================================
// Registration (AC1)
// =============================================================================

export const cronGithubAppDriftGuard = inngest.createFunction(
  {
    id: "cron-github-app-drift-guard",
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-platform"', limit: 1 },
    ],
    retries: 1,
    triggers: [
      { cron: "0 * * * *" },
      { event: "cron/github-app-drift-guard.manual-trigger" },
    ],
  },
  cronGithubAppDriftGuardHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);

// Test surface — exported only for vitest. Pruned (P2.6) to the 4 constants
// + assertNoLeak the tests actually consume; all other helpers are now
// internal and exercised through the public handler entry point.
export const __TESTING__ = {
  assertNoLeak,
  LEAK_TRIPWIRE_PEM_REGEX,
  LEAK_TRIPWIRE_PEM_B64_REGEX,
  LEAK_TRIPWIRE_JWT_REGEX,
};
