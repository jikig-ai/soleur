import { getFreshTenantClient } from "@/lib/supabase/tenant";
import {
  isUntrustedContentClassifyEnabled,
  isUntrustedContentWrapEnabled,
  type Identity,
  type Role,
} from "@/lib/feature-flags/server";
import { mirrorWithDebounce } from "./observability";

export interface UntrustedContentFlags {
  classify: boolean;
  /** Subordinate to classify: wrap is forced false whenever classify is false. */
  wrap: boolean;
}

const OFF: UntrustedContentFlags = { classify: false, wrap: false };

/** Its own name, so the `cause` on the event tells a slow read from a database fault. */
class UntrustedFlagTimeoutError extends Error {
  override name = "UntrustedFlagTimeoutError";
}

/** Upper bound on the whole resolution: a hung DB/Flagsmith read must not delay a turn start. */
export const RESOLVE_TIMEOUT_MS = 2000;

function withTimeout<T>(p: Promise<T>, ms: number): Promise<T> {
  let t: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    t = setTimeout(() => reject(new UntrustedFlagTimeoutError("untrusted-content flag resolve timed out")), ms);
  });
  return Promise.race([p, timeout]).finally(() => {
    if (t !== undefined) clearTimeout(t);
  });
}

async function resolve(userId: string): Promise<UntrustedContentFlags> {
  const tenant = await getFreshTenantClient(userId);
  const { data: roleRow, error } = await tenant
    .from("users")
    .select("role")
    .eq("id", userId)
    .single<{ role: unknown }>();
  if (error) {
    // The role only picks the dev/prd Flagsmith segment. Degrade to prd (the default
    // segment) rather than disabling the control, but leave one debounced signal.
    mirrorWithDebounce(
      error,
      { feature: "untrusted-content", op: "role-read", message: "users.role read failed; resolving flags as prd" },
      userId,
      "untrusted-content-role-read",
    );
  }
  const role: Role = roleRow?.role === "dev" ? "dev" : "prd";
  const identity: Identity = { userId, role, orgId: null, email: null, subscriptionStatus: null };
  const classify = await isUntrustedContentClassifyEnabled(identity);
  if (!classify) return OFF;
  const wrap = await isUntrustedContentWrapEnabled(identity);
  return { classify: true, wrap };
}

/**
 * Resolve the two #4671 flags against the dispatch user's identity (role segment only: the
 * Flagsmith identifier is `role:<role>` and orgId is null, so this selects dev vs prd, not a
 * per-user canary). FAIL-OPEN to OFF: a throw or a 2 s timeout counts as off for that read (the scan,
 * notes and labels are annotate-only and best-effort, so "off" is the safe degraded state) and emits
 * ONE debounced Sentry event (`flag-unresolved`). Two faults can end without it: a `users.role` query error
 * (op `role-read`) resolves as the prd segment, and a Flagsmith error answered within the cap (op
 * `flagsmith.getIdentityFlags`) uses the env mirror. An unreachable Flagsmith is retried past the cap, so
 * it counts as off here. Never rejects.
 *
 * Callers, each with its own read:
 *   - the Concierge query factory, once per COLD conversation with web access (skipped on warm reuse), so a
 *     flag flip reaches the next conversation start and a live conversation keeps its hooks until it is
 *     reaped (~10 min idle, ADR-287);
 *   - the Concierge dispatcher and the leader runner, before a start on a PDF with chapters (#10194);
 *   - the board write tools, started with the write and awaited once it is saved (#10194).
 * A cold Concierge start on such a PDF with web access reads twice. The two reads can differ; each fails to off.
 */
export async function resolveUntrustedContentFlags(
  userId: string,
): Promise<UntrustedContentFlags> {
  try {
    return await withTimeout(resolve(userId), RESOLVE_TIMEOUT_MS);
  } catch (err) {
    try {
      mirrorWithDebounce(
        // null, never an Error (#8629): the logger's own Sentry mirror captures an Error first, and the tagged event is
        // dropped. `cause` is the error CLASS NAME only.
        null,
        {
          feature: "untrusted-content",
          op: "flag-unresolved",
          message: "untrusted-content flag resolve failed; this read treated as off",
          extra: { cause: err instanceof Error ? err.name : "non-error" },
        },
        userId,
        "untrusted-content-flag-unresolved",
      );
    } catch {
      // review: swallowed -- the mirror itself failed; telemetry must never fail a session start or a saved write.
    }
    return OFF;
  }
}
