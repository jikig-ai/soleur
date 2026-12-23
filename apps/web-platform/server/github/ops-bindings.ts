import { z } from "zod/v4";

import { delay, isRetryable, MAX_RETRIES } from "../github-retry";
import { githubEgressUrl } from "../github-url";
import { reportSilentFallback } from "../observability";
import { createAppJwt } from "./app-private-key";
import { OpsInstallationNotAllowedError } from "./installation-errors";

/**
 * The immutable owning-org account allowlist for the privileged ops GitHub App
 * (`soleur-ai`). Strictly disjoint from `DOGFOOD_ACCOUNT_IDS` (ADR-350): never
 * merge with customer bindings or widen for Design Partners.
 *
 * Cross-reference: `server/github/soleur-repo-owner.ts › getSoleurRepoOwner()`
 * (ADR-340) — any future `SOLEUR_REPO_OWNER` cutover MUST update this allowlist
 * before flipping the repo owner env.
 */
export const OPS_ALLOWED_ACCOUNT_IDS = [145963795] as const;

/**
 * Classification result for an ops GitHub App installation lookup:
 * - `"allowed"`: verified owning-org (`OPS_ALLOWED_ACCOUNT_IDS`), non-suspended.
 * - `"disallowed"`: authoritative 404, suspended, or outside `OPS_ALLOWED_ACCOUNT_IDS`.
 * - `"unknown"`: transient transport/upstream/schema anomaly (never cached).
 */
export type OpsBindingState = "allowed" | "disallowed" | "unknown";

type CacheableOpsBindingState = Exclude<OpsBindingState, "unknown">;

type OpsBindingReason =
  | "allowed"
  | "invalid_installation_id"
  | "not_found"
  | "http_401"
  | "http_5xx"
  | "http_other"
  | "network_error"
  | "schema_invalid"
  | "id_mismatch"
  | "account_null"
  | "suspended"
  | "account_not_allowed";

interface OpsClassification {
  state: OpsBindingState;
  reason: OpsBindingReason;
}

const ALLOWED_TTL_MS = 10 * 60 * 1000;
const DISALLOWED_TTL_MS = 60 * 1000;
const CACHE_TTL_MS: Readonly<Record<CacheableOpsBindingState, number>> = {
  allowed: ALLOWED_TTL_MS,
  disallowed: DISALLOWED_TTL_MS,
};
const MAX_CACHE_ENTRIES = 256;
const MAX_REPORTED_REFUSALS = 512;
const LOOKUP_TIMEOUT_MS = 5_000;
// Bounded transient retry: 3 attempts (MAX_RETRIES=2) with 500ms + 1000ms
// backoff -> 16.5s worst-case wall-clock bound (3 * 5_000 + 500 + 1_000).
const OPS_BINDING_RETRY_BASE_MS = 500;

const safePositiveInt = z.int().positive();

const opsInstallationSchema = z.object({
  id: safePositiveInt,
  account: z
    .object({
      id: safePositiveInt,
      login: z.string().optional(),
      type: z.string().optional(),
    })
    .nullable(),
  suspended_at: z.string().nullable().optional(),
});

export type OpsInstallationPayloadValidation =
  | { ok: true; installationId: number; accountId: number }
  | {
      ok: false;
      cacheable: boolean;
      reason:
        | "schema_invalid"
        | "id_mismatch"
        | "account_null"
        | "suspended"
        | "account_not_allowed";
    };

/**
 * Shared Zod payload validator for ops GitHub App installation objects
 * (`GET /app/installations/{id}` and `GET /repos/{owner}/{repo}/installation`).
 * Parse/shape anomalies are non-cacheable (`cacheable: false`); suspended or
 * non-allowed accounts are authoritative refusals (`cacheable: true`).
 */
export function validateOpsInstallationPayload(
  raw: unknown,
  expectedInstallationId?: number,
): OpsInstallationPayloadValidation {
  const parsed = opsInstallationSchema.safeParse(raw);
  if (!parsed.success) {
    return { ok: false, cacheable: false, reason: "schema_invalid" };
  }
  if (
    expectedInstallationId !== undefined &&
    parsed.data.id !== expectedInstallationId
  ) {
    return { ok: false, cacheable: false, reason: "id_mismatch" };
  }
  if (parsed.data.account === null) {
    return { ok: false, cacheable: false, reason: "account_null" };
  }
  if (parsed.data.suspended_at != null) {
    return { ok: false, cacheable: true, reason: "suspended" };
  }
  if (!isAllowedOpsInstallationAccount(parsed.data.account.id)) {
    return { ok: false, cacheable: true, reason: "account_not_allowed" };
  }
  return {
    ok: true,
    installationId: parsed.data.id,
    accountId: parsed.data.account.id,
  };
}

const cache = new Map<
  number,
  { state: CacheableOpsBindingState; reason: OpsBindingReason; expiresAt: number }
>();
const reportedRefusals = new Set<string>();
const inFlight = new Map<number, Promise<OpsClassification>>();

/** @internal Test-only: reset module-level ops binding cache, in-flight map, and refusal dedup. */
export function _resetOpsBindingStateForTesting(): void {
  cache.clear();
  reportedRefusals.clear();
  inFlight.clear();
}

/** Return true only when `accountId` is a positive safe integer in `OPS_ALLOWED_ACCOUNT_IDS`. */
export function isAllowedOpsInstallationAccount(accountId: number): boolean {
  return (
    Number.isSafeInteger(accountId) &&
    accountId > 0 &&
    OPS_ALLOWED_ACCOUNT_IDS.some((id) => id === accountId)
  );
}

function evictCacheIfFull(now: number): void {
  if (cache.size < MAX_CACHE_ENTRIES) return;
  for (const [k, entry] of cache) {
    if (entry.expiresAt <= now) cache.delete(k);
  }
  if (cache.size < MAX_CACHE_ENTRIES) return;
  for (const [k, entry] of cache) {
    if (entry.state === "disallowed") {
      cache.delete(k);
      if (cache.size < MAX_CACHE_ENTRIES) return;
    }
  }
  const oldestKey = cache.keys().next().value;
  if (oldestKey !== undefined) cache.delete(oldestKey);
}

function clearRefusalsForInstallation(installationId: number): void {
  const prefix = `${installationId}:`;
  for (const key of reportedRefusals) {
    if (key.startsWith(prefix)) reportedRefusals.delete(key);
  }
}

function recordRefusalKey(dedupKey: string): boolean {
  if (reportedRefusals.has(dedupKey)) return false;
  if (reportedRefusals.size >= MAX_REPORTED_REFUSALS) {
    const oldest = reportedRefusals.values().next().value;
    if (oldest !== undefined) reportedRefusals.delete(oldest);
  }
  reportedRefusals.add(dedupKey);
  return true;
}

function remember(
  installationId: number,
  state: CacheableOpsBindingState,
  reason: OpsBindingReason,
): OpsClassification {
  const now = Date.now();
  if (!cache.has(installationId)) {
    evictCacheIfFull(now);
  }
  cache.set(installationId, {
    state,
    reason,
    expiresAt: now + CACHE_TTL_MS[state],
  });
  switch (state) {
    case "allowed":
      clearRefusalsForInstallation(installationId);
      break;
    case "disallowed":
      break;
    default: {
      const unreachable: never = state;
      return unreachable;
    }
  }
  return { state, reason };
}

async function classifyOpsInstallation(
  installationId: number,
): Promise<OpsClassification> {
  if (!Number.isSafeInteger(installationId) || installationId <= 0) {
    return { state: "unknown", reason: "invalid_installation_id" };
  }

  const cached = cache.get(installationId);
  if (cached && cached.expiresAt > Date.now()) {
    return { state: cached.state, reason: cached.reason };
  }
  if (cached) cache.delete(installationId);

  const pending = inFlight.get(installationId);
  if (pending) return pending;

  const lookupPromise = (async (): Promise<OpsClassification> => {
    let rawPayload: unknown = undefined;
    let hasPayload = false;
    let lastReason: OpsBindingReason = "network_error";

    for (let attempt = 0; attempt <= MAX_RETRIES; attempt += 1) {
      // Keep createAppJwt("ops") OUTSIDE the fetch try/catch so missing/invalid
      // env credentials (AppCredentialsMissingError) propagate immediately
      // without retry or silent conversion to "unknown".
      const jwt = createAppJwt("ops");

      let res: Response;
      try {
        res = await fetch(
          githubEgressUrl(
            `https://api.github.com/app/installations/${installationId}`,
            "github-app",
          ),
          {
            headers: {
              Authorization: `Bearer ${jwt}`,
              Accept: "application/vnd.github+json",
              "X-GitHub-Api-Version": "2022-11-28",
            },
            redirect: "manual",
            signal: AbortSignal.timeout(LOOKUP_TIMEOUT_MS),
          },
        );
      } catch (err) {
        lastReason = "network_error";
        if (attempt < MAX_RETRIES && isRetryable(err)) {
          await delay(OPS_BINDING_RETRY_BASE_MS * 2 ** attempt);
          continue;
        }
        return { state: "unknown", reason: lastReason };
      }

      if (res.status === 200) {
        try {
          rawPayload = await res.json();
          hasPayload = true;
          break;
        } catch (err) {
          if (attempt < MAX_RETRIES && isRetryable(err)) {
            lastReason = "network_error";
            await delay(OPS_BINDING_RETRY_BASE_MS * 2 ** attempt);
            continue;
          }
          if (isRetryable(err)) {
            return { state: "unknown", reason: "network_error" };
          }
          reportSilentFallback(
            {
              name: "OpsInstallationParseError",
              message: "Ops GitHub App installation response JSON unparseable",
            },
            {
              feature: "github-app",
              op: "installation-parse",
              tags: { kind: "ops", reason: "schema_invalid" },
              extra: { kind: "ops", reason: "schema_invalid" },
              message: "Ops GitHub App installation payload failed JSON parse",
            },
          );
          return { state: "unknown", reason: "schema_invalid" };
        }
      }

      if (res.status === 404) {
        await res.body?.cancel().catch(() => {
          /* review: swallowed */
        });
        return remember(installationId, "disallowed", "not_found");
      }

      if (res.status === 401 || res.status >= 500) {
        await res.body?.cancel().catch(() => {
          /* review: swallowed */
        });
        lastReason = res.status === 401 ? "http_401" : "http_5xx";
        if (attempt < MAX_RETRIES) {
          await delay(OPS_BINDING_RETRY_BASE_MS * 2 ** attempt);
          continue;
        }
        return { state: "unknown", reason: lastReason };
      }

      await res.body?.cancel().catch(() => {
        /* review: swallowed */
      });
      return { state: "unknown", reason: "http_other" };
    }

    if (!hasPayload) {
      return { state: "unknown", reason: lastReason };
    }

    const validated = validateOpsInstallationPayload(rawPayload, installationId);
    if (!validated.ok) {
      if (!validated.cacheable) {
        reportSilentFallback(
          {
            name: "OpsInstallationParseError",
            message: `Ops GitHub App installation payload anomaly (${validated.reason})`,
          },
          {
            feature: "github-app",
            op: "installation-parse",
            tags: { kind: "ops", reason: validated.reason },
            extra: { kind: "ops", reason: validated.reason },
            message: "Ops GitHub App installation payload failed validation",
          },
        );
        return { state: "unknown", reason: validated.reason };
      }
      return remember(installationId, "disallowed", validated.reason);
    }

    return remember(installationId, "allowed", "allowed");
  })();

  inFlight.set(installationId, lookupPromise);
  try {
    return await lookupPromise;
  } finally {
    if (inFlight.get(installationId) === lookupPromise) {
      inFlight.delete(installationId);
    }
  }
}

/**
 * Classify an ops installation through its own ops-JWT lookup.
 * Unknown transport, upstream, and payload-parse states are returned but never cached.
 */
export async function isOpsInstallationAllowed(
  installationId: number,
): Promise<OpsBindingState> {
  return (await classifyOpsInstallation(installationId)).state;
}

/**
 * Refuse every ops installation state other than `"allowed"`, emitting neutral
 * Sentry telemetry (strictly omitting `installationId`) once per `(id, state, reason)`.
 */
export async function assertOpsInstallationAllowed(
  installationId: number,
): Promise<void> {
  const { state, reason } = await classifyOpsInstallation(installationId);
  switch (state) {
    case "allowed":
      return;
    case "disallowed":
    case "unknown": {
      const error = new OpsInstallationNotAllowedError();
      const idKey =
        reason === "invalid_installation_id"
          ? "invalid"
          : String(installationId);
      const dedupKey = `${idKey}:${state}:${reason}`;
      if (recordRefusalKey(dedupKey)) {
        reportSilentFallback(
          { name: error.name, message: error.message },
          {
            feature: "github-app",
            op: "ops-installation-binding",
            tags: { state, reason },
            extra: { state, reason },
            message: "Ops GitHub App installation binding refused",
          },
        );
      }
      throw error;
    }
    default: {
      const unreachable: never = state;
      return unreachable;
    }
  }
}
