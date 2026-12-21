import { z } from "zod/v4";

import { githubEgressUrl } from "../github-url";
import { reportSilentFallback } from "../observability";
import { createAppJwt } from "./app-private-key";
import {
  InstallationNotBoundError,
  isInstallationNotBoundError,
} from "./installation-errors";

/** The complete committed binding set. Additions require a reviewed PR. */
export const DOGFOOD_ACCOUNT_IDS = [145963795] as const;

/** Single encapsulated predicate for whether a GitHub account ID is in the binding set. */
export function isAllowedCustomerAccountId(accountId: number): boolean {
  return DOGFOOD_ACCOUNT_IDS.some((id) => id === accountId);
}

export type CustomerBindingState = "bound" | "unbound" | "unknown";

type CacheableBindingState = Exclude<CustomerBindingState, "unknown">;

const BOUND_TTL_MS = 10 * 60 * 1000;
const UNBOUND_TTL_MS = 60 * 1000;
const LOOKUP_TIMEOUT_MS = 5_000;
// S14: authorization expiry is enforced at read time. Expired numeric-ID entries
// may remain physically until the same-key read or process restart; no size bound.
const cache = new Map<
  number,
  { state: CacheableBindingState; expiresAt: number }
>();
// S14: process-lifetime telemetry dedup only, with no size bound; never an
// authorization cache and never a substitute for the independent lookup above.
const refusedInstallations = new Set<number>();
// Coalesces concurrent lookups for the same installationId without caching
// post-settlement `unknown` states (cleared in `finally`).
const inFlight = new Map<number, Promise<CustomerBindingState>>();

/** @internal Test-only: reset module-level binding cache, in-flight map, and refusal dedup. */
export function _resetCustomerBindingStateForTesting(): void {
  cache.clear();
  refusedInstallations.clear();
  inFlight.clear();
}

const installationSchema = z.object({
  account: z
    .object({
      id: z.number(),
      login: z.string(),
      type: z.string(),
    })
    .nullable(),
  suspended_at: z.string().nullable().optional(),
});

function remember(
  installationId: number,
  state: CacheableBindingState,
): CustomerBindingState {
  cache.set(installationId, {
    state,
    expiresAt:
      Date.now() + (state === "bound" ? BOUND_TTL_MS : UNBOUND_TTL_MS),
  });
  return state;
}

/**
 * Classify an installation through its own customer-JWT lookup.
 * Unknown transport and upstream states are returned but never cached.
 */
export async function isCustomerInstallationBound(
  installationId: number,
): Promise<CustomerBindingState> {
  if (!Number.isSafeInteger(installationId) || installationId <= 0) {
    return "unknown";
  }
  const cached = cache.get(installationId);
  if (cached && cached.expiresAt > Date.now()) return cached.state;
  if (cached) cache.delete(installationId);

  const pending = inFlight.get(installationId);
  if (pending) return pending;

  const lookupPromise = (async (): Promise<CustomerBindingState> => {
    const jwt = createAppJwt("customer");
    let response: Response;
    try {
      response = await fetch(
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
    } catch {
      return "unknown";
    }

    if (response.status === 404) {
      await response.body?.cancel().catch(() => {});
      return remember(installationId, "unbound");
    }
    if (response.status !== 200) {
      await response.body?.cancel().catch(() => {});
      return "unknown";
    }

    const parsed = installationSchema.safeParse(
      await response.json().catch(() => null),
    );
    if (!parsed.success || parsed.data.account === null) {
      reportSilentFallback(null, {
        feature: "github-app",
        op: "installation-parse",
        extra: { installationId },
        message: "Customer installation lookup returned an invalid shape",
      });
      return remember(installationId, "unbound");
    }

    const { account, suspended_at: suspendedAt } = parsed.data;
    if (suspendedAt != null || !isAllowedCustomerAccountId(account.id)) {
      return remember(installationId, "unbound");
    }
    return remember(installationId, "bound");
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

/** Keep only bound installations; unknown is refused, reported, and never cached. */
export async function filterBoundInstallationIds(
  installationIds: readonly number[],
): Promise<number[]> {
  const bound = await Promise.all(
    installationIds.map(async (id) => {
      try {
        await assertCustomerInstallationBound(id);
        return true;
      } catch (err) {
        if (isInstallationNotBoundError(err)) return false;
        throw err;
      }
    }),
  );
  return installationIds.filter((_, index) => bound[index]);
}

/** Refuse every state other than bound, mirroring the refusal once per process. */
export async function assertCustomerInstallationBound(
  installationId: number,
): Promise<void> {
  const state = await isCustomerInstallationBound(installationId);
  if (state === "bound") return;

  const error = new InstallationNotBoundError(installationId);
  if (!refusedInstallations.has(installationId)) {
    refusedInstallations.add(installationId);
    reportSilentFallback(
      { name: error.name, message: error.message },
      {
        feature: "github-app",
        op: "customer-installation-not-bound",
        extra: { installationId, state },
        message: "Customer installation binding refused",
      },
    );
  }
  throw error;
}
