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
      login: z.string(),
      type: z.string(),
    })
    .nullable(),
  suspended_at: z.string().nullable().optional(),
});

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

function remember(
  installationId: number,
  state: CacheableOpsBindingState,
  reason: OpsBindingReason,
): OpsClassification {
  cache.set(installationId, {
    state,
    reason,
    expiresAt:
      Date.now() + (state === "allowed" ? ALLOWED_TTL_MS : DISALLOWED_TTL_MS),
  });
  if (state === "allowed") {
    reportedRefusals.delete(`${installationId}:unknown`);
    reportedRefusals.delete(`${installationId}:disallowed`);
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
    let response: Response | null = null;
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
        response = res;
        break;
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

    if (!response) {
      return { state: "unknown", reason: lastReason };
    }

    const parsed = opsInstallationSchema.safeParse(
      await response.json().catch(() => null),
    );
    if (
      !parsed.success ||
      parsed.data.id !== installationId ||
      parsed.data.account === null
    ) {
      const reason: OpsBindingReason = !parsed.success
        ? "schema_invalid"
        : parsed.data.id !== installationId
          ? "id_mismatch"
          : "account_null";
      return remember(installationId, "disallowed", reason);
    }

    const { account, suspended_at: suspendedAt } = parsed.data;
    if (suspendedAt != null) {
      return remember(installationId, "disallowed", "suspended");
    }
    if (!isAllowedOpsInstallationAccount(account.id)) {
      return remember(installationId, "disallowed", "account_not_allowed");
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
 * Unknown transport and upstream states are returned but never cached.
 */
export async function isOpsInstallationAllowed(
  installationId: number,
): Promise<OpsBindingState> {
  return (await classifyOpsInstallation(installationId)).state;
}

/**
 * Refuse every ops installation state other than `"allowed"`, emitting neutral
 * Sentry telemetry (strictly omitting `installationId`) once per `(id, state)`.
 */
export async function assertOpsInstallationAllowed(
  installationId: number,
): Promise<void> {
  const { state, reason } = await classifyOpsInstallation(installationId);
  if (state === "allowed") return;

  const error = new OpsInstallationNotAllowedError();
  const dedupKey = `${installationId}:${state}`;
  if (!reportedRefusals.has(dedupKey)) {
    reportedRefusals.add(dedupKey);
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
