import {
  getFreshTenantClient,
  RuntimeAuthError,
} from "@/lib/supabase/tenant";
import { reportSilentFallback } from "@/server/observability";
import type { Conversation } from "@/lib/types";
import { withRpcDeadline } from "@/lib/supabase/rpc-deadline";

/**
 * Single-conversation targeted-write wrapper enforcing the R8 composite-key
 * invariant (`.eq("id", conversationId).eq("user_id", userId)`) for every
 * update against the `conversations` table from `apps/web-platform/server/`.
 *
 * Generalizes the pattern introduced in PR #2954 at `cc-dispatcher.ts`'s
 * `updateConversationStatus` closure. See issue #2956 for the audit and
 * `scripts/lint-conversations-update-callsites.sh` for the CI detector that
 * enforces single-source ownership of direct `.from("conversations").update`
 * calls.
 *
 * Bulk updates (status sweeps with `.in(...)` + `.lt(...)` filters and no
 * per-user dimension) MUST NOT use this wrapper — they have no composite
 * key. Mark such sites with `// allow-direct-conversation-update: <reason>`
 * on the line above the `.from("conversations")` call so the linter accepts
 * them.
 *
 * 0-rows-affected is silent success: every migrated caller derives both
 * `userId` and `conversationId` server-side, so a 0-row outcome means the
 * conversation no longer matches the composite key (legitimate
 * concurrent-close race), not an attacker probing a foreign id.
 */

// PR-C §2.4 (#3244): the single `.from("conversations").update(...)` site
// below migrates to a per-call tenant client. RLS on `conversations`
// enforces `auth.uid() = user_id`, layered on top of the composite-key
// `.eq("id", conversationId).eq("user_id", userId)` invariant the
// wrapper enforces. The module-level lazy `supabase()` singleton is
// retired; `getFreshTenantClient(userId)` has its own TTL cache so
// per-call mint cost is bounded.

/**
 * Per-(feature, op, kind) Sentry-mirror dedup window. Caps the
 * `reportSilentFallback` rate to one mirror per minute per call class
 * during error storms (Supabase outage, sustained 0-rows-affected
 * loop). The first occurrence in each window is always reported so
 * outages are observable; suppressed events still hit the pino log.
 *
 * Module-scoped Map; survives across calls but resets on process
 * restart. Acceptable: Sentry already tracks event groups and
 * volume-spikes via its own dedup, this is just a local-process
 * blast-cap.
 */
const SENTRY_DEDUP_WINDOW_MS = 60_000;
const recentReports = new Map<string, number>();

function shouldReportToSentry(feature: string, op: string, kind: string): boolean {
  const key = `${feature}:${op}:${kind}`;
  const now = Date.now();
  const last = recentReports.get(key);
  if (last !== undefined && now - last < SENTRY_DEDUP_WINDOW_MS) {
    return false;
  }
  recentReports.set(key, now);
  // Best-effort GC of stale entries to bound memory.
  if (recentReports.size > 100) {
    for (const [k, t] of recentReports) {
      if (now - t > SENTRY_DEDUP_WINDOW_MS) recentReports.delete(k);
    }
  }
  return true;
}

/** Test-only — clears the per-process Sentry dedup map. */
export function __resetSentryDedupForTests(): void {
  recentReports.clear();
}

/**
 * Allowed columns for a single-conversation targeted update.
 *
 * Hand-written rather than `Pick<Database["public"]["Tables"]["conversations"]["Update"], …>`
 * because the rest of `apps/web-platform/server/` imports `Conversation`
 * from `@/lib/types`, not the Supabase generated types. Adding a new column
 * here is a one-line edit at the migration call site that surfaces via
 * TS error.
 *
 * Scoped to fields the migrated callers actively write. Archive/repo_url
 * flows live in `conversations-tools.ts` (3-column composite key
 * `id, user_id, repo_url`) and are intentionally outside this wrapper —
 * see `scripts/lint-conversations-update-callsites.sh` allowlist.
 */
export interface ConversationPatch {
  status?: Conversation["status"];
  last_active?: string;
  session_id?: string | null;
  active_workflow?: string | null;
  workflow_ended_at?: string | null;
  domain_leader?: Conversation["domain_leader"];
  /** feat-cc-cap-raise-resume (#9565) — per-conversation USD cap
   *  override chosen by the user via the in-chat raise prompt. */
  cc_cost_cap_usd?: number | null;
}

export interface UpdateConversationOptions {
  /** Sentry tag — typically the route or module short name. */
  feature?: string;
  /** Sentry sub-tag — the specific operation. */
  op?: string;
  /** Caller-supplied extra context merged into the Sentry `extra` payload. */
  extra?: Record<string, unknown>;
  /**
   * When `true`, treat a 0-rows-affected outcome as failure: the wrapper
   * issues `.select("id")` on the update and returns `{ ok: false }` if
   * no row matched the composite key. Use for paths whose downstream
   * effects (slot release, `session_ended` emission, `waiting_for_user`
   * prompt) would otherwise act on a stale or missing DB row. Default
   * `false` — see module docstring on why silent-success is the
   * baseline contract.
   */
  expectMatch?: boolean;
  /**
   * Status-column guard: when provided, the wrapper appends
   * `.in("status", onlyIfStatusIn)` to the composite-key UPDATE. A row
   * whose current `status` is not in the set is left untouched and the
   * call returns 0-rows-affected.
   *
   * Pair with `expectMatch: false` (the default) for race-window
   * narrowing: e.g., the abort branch's `failed`-write must not stomp a
   * row already at `waiting_for_user` written by a concurrent result
   * branch (#3463). For those sites a 0-rows outcome IS the success
   * case and must NOT mirror to Sentry — the existing `expectMatch:
   * false` semantics already do the right thing.
   *
   * `expectMatch: true` together with `onlyIfStatusIn` keeps the strict
   * "row must match" contract: a row excluded by the guard surfaces as
   * failure (mirrored to Sentry) just like a missing composite key.
   */
  onlyIfStatusIn?: ReadonlyArray<Conversation["status"]>;
  /**
   * Session-id CAS guard (#13389): when provided, appends
   * `.eq("session_id", onlyIfSessionId)` so a lagging stale-session clear
   * cannot overwrite a newer turn's persisted `session_id` back to `NULL`.
   */
  onlyIfSessionId?: string;
  /** Give up on the UPDATE after `withRpcDeadline`'s bound, for a caller that something else waits for. */
  deadline?: boolean;
}

export interface UpdateConversationResult {
  ok: boolean;
  /** Underlying Supabase error if the update failed. */
  error?: Error;
}

/**
 * Update a single conversation row scoped to `(id, user_id)`.
 *
 * Returns `{ ok }` rather than throwing. Errors are mirrored to Sentry via
 * `reportSilentFallback` per `cq-silent-fallback-must-mirror-to-sentry` so
 * call sites do not each have to remember; callers decide whether the
 * failure is fatal (close-conversation handler) or degraded (session_id
 * persist).
 */
export async function updateConversationFor(
  userId: string,
  conversationId: string,
  patch: ConversationPatch,
  options: UpdateConversationOptions = {},
): Promise<UpdateConversationResult> {
  // PR-C §2.4 (#3244): tenant client. Auth probe is IMPLICIT in
  // `getFreshTenantClient` — the `precheck_jwt_mint` RPC throws
  // `RuntimeAuthError` on rate-limit, RPC error, or missing secret.
  // Per `agent-runner.ts:188` precedent we do NOT layer an additional
  // SELECT probe: the subsequent UPDATE is itself RLS-filtered to
  // `auth.uid()`, and the wrapper's `expectMatch:false` default treats
  // 0-rows-affected as silent-success — adding a probe would change
  // the silent-success semantics for a transient JWT blip.
  let tenant;
  try {
    tenant = await getFreshTenantClient(userId);
  } catch (err) {
    if (err instanceof RuntimeAuthError) {
      const feature = options.feature ?? "conversation-writer";
      const op = options.op ?? "update";
      if (shouldReportToSentry(feature, op, "tenant-mint")) {
        reportSilentFallback(err, {
          feature,
          op: `${op}.tenant-mint`,
          extra: { userId, conversationId, ...options.extra },
        });
      }
      return { ok: false, error: err };
    }
    throw err;
  }

  // visibility-sweep-audit: owner-scoped — conversation metadata updates are owner-only
  const baseQuery = tenant
    .from("conversations")
    .update(patch)
    .eq("id", conversationId)
    .eq("user_id", userId);

  let guardedQuery = options.onlyIfStatusIn
    ? baseQuery.in("status", options.onlyIfStatusIn as readonly string[])
    : baseQuery;
  if (options.onlyIfSessionId !== undefined) {
    guardedQuery = guardedQuery.eq("session_id", options.onlyIfSessionId);
  }
  if (options.deadline) guardedQuery = withRpcDeadline(guardedQuery);

  const result = options.expectMatch
    ? await guardedQuery.select("id")
    : await guardedQuery;
  const error = result.error;
  const data = options.expectMatch
    ? (result as { data: { id: string }[] | null }).data
    : undefined;

  if (error) {
    const feature = options.feature ?? "conversation-writer";
    const op = options.op ?? "update";
    if (shouldReportToSentry(feature, op, "error")) {
      reportSilentFallback(error, {
        feature,
        op,
        extra: {
          userId,
          conversationId,
          patchKeys: Object.keys(patch),
          ...options.extra,
        },
      });
    }
    return {
      ok: false,
      error: new Error(error.message, { cause: error }),
    };
  }

  if (options.expectMatch && (!data || data.length === 0)) {
    // 0-rows-affected with expectMatch: surface as failure. Mirror to
    // Sentry via reportSilentFallback so the downstream caller's
    // degraded path is observable. The composite key (id, user_id)
    // didn't match — caller should treat this as "row no longer
    // eligible" (deleted, archived, owned by someone else after a
    // tenant migration).
    const feature = options.feature ?? "conversation-writer";
    const op = options.op ?? "update";
    if (shouldReportToSentry(feature, op, "0rows")) {
      reportSilentFallback(null, {
        feature,
        op,
        message: "conversation update affected 0 rows (expectMatch)",
        extra: {
          userId,
          conversationId,
          patchKeys: Object.keys(patch),
          ...options.extra,
        },
      });
    }
    return {
      ok: false,
      error: new Error("conversation update affected 0 rows"),
    };
  }

  return { ok: true };
}
