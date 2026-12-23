// Sentry scrub helpers for `beforeSend` and `beforeBreadcrumb`.
//
// Sentry events nest sensitive data under request.headers, contexts, extra,
// tags, and breadcrumb.data. The recursive walk below replaces values whose
// key matches a case-insensitive sensitive set imported from
// `./sensitive-keys` (single source of truth shared with the pino redact
// paths in `./logger`).
//
// Cycle and shared-DAG correctness: a `Map<object, scrubbed>` memoizes the
// scrubbed copy on first visit and returns it on every subsequent visit.
// The prior WeakSet implementation returned the original (un-scrubbed)
// value on revisit, leaking credentials nested under shared sub-objects
// (e.g., a single `error.cause` chain referenced from multiple breadcrumbs).
// See PR #3240 review.
//
// userId rename special-case (#3710 PR-B deliverable 3): top-level and nested
// `userId` / `user_id` keys (case-insensitive) are renamed to `userIdHash`
// via the shared `hashUserIdValue` primitive. This is the structural
// backstop for direct `Sentry.captureException({extra: {userId}})` sites
// that bypass the centralised helpers (e.g., `server/ws-handler.ts`,
// `server/index.ts:120` startup capture). ADR-029 (rename-at-boundary).
// The rename wins over `SENSITIVE_LOWER.has()` so a future addition of
// `userId` to `SENSITIVE_KEY_NAMES` does not bury the pseudonymous
// identifier under `[Redacted]`.
//
// `founderId` (the same person id under the Inngest event-data name) is hashed
// in place as `founderIdHash` (#8719): the sentry-correlation middleware attaches
// the raw `inngest.event_data` to every event of a run, and several
// agent/workspace events carry `founderId`.

import { SENSITIVE_LOWER, SENSITIVE_KEY_NAMES } from "./sensitive-keys";
import { hashUserIdValue } from "./userid-pseudonymize";
import { redactEmailAddresses } from "./pii-redact";
import { safeVendFields, VEND_AUDIT_TAGS, VEND_REFUSED_MESSAGE, VEND_VENDED_MESSAGE, vendRefusalFingerprint } from "./credential-broker/vend-audit-keys";

// Canonical inventory of helper-migration sites bound to `Sentry.setUser` via
// `Sentry.withIsolationScope`. Single source of truth for the Article 30
// register PA8 §(c)(i) symmetric-coverage claim. Update this list whenever a
// new authenticated emit site adopts the helper+isolation wrap; the legal
// disclosure references this file path (not a PR number that ages out).
//
// HOC binding (4 routes inherit setUser via `server/with-user-rate-limit.ts`):
//   - app/api/conversations/route.ts          (per `withUserRateLimit`)
//   - app/api/kb/search/route.ts              (per `withUserRateLimit`)
//   - app/api/kb/tree/route.ts                (per `withUserRateLimit`)
//   - app/api/chat/thread-info/route.ts       (per `withUserRateLimit`)
//
// Inline helper-migration sites (each wraps reportSilentFallback in
// Sentry.withIsolationScope + setUser({id: hashUserIdValue(userId)})):
//   - app/(auth)/callback/route.ts            (auth-callback / user-upsert)
//   - app/(auth)/callback/route.ts            (auth-callback / workspace-provisioning)
//   - app/api/accept-terms/route.ts           (accept-terms / record — DB error)
//   - app/api/accept-terms/route.ts           (accept-terms / record — user row missing)
//   - app/api/auth/github-resolve/callback/route.ts (github-resolve / store-username)
//   - app/api/repo/setup/route.ts             (repo-setup / clone)
//   - app/api/services/route.ts               (services / store)
//   - app/api/services/route.ts               (services / list)
//   - app/api/services/route.ts               (services / delete)
//   - app/api/webhooks/stripe/route.ts        (stripe-webhook / checkout.session.completed)
//   - app/api/workspace/route.ts              (workspace / provisioning)
//
// Sites outside this inventory (e.g., server/ws-handler.ts, server/index.ts:120,
// app/api/attachments/presign/route.ts, app/api/keys/route.ts,
// app/api/checkout/route.ts, app/api/billing/portal/route.ts,
// app/api/repo/create/route.ts, app/api/repo/setup/route.ts:126/175/194)
// are covered by the rename special-case below as the structural backstop —
// they emit raw `userId` in extras which is rewritten to `userIdHash` at the
// scrub boundary.

const REDACTED = "[Redacted]";

// Re-export under the legacy name so existing test surface keeps stable.
// `SENSITIVE_KEY_NAMES` is the canonical export from `./sensitive-keys`.
export const SENTRY_SENSITIVE_KEYS = SENSITIVE_KEY_NAMES;

function scrubRecursive(
  value: unknown,
  memo: Map<object, unknown>,
): unknown {
  // Value-based layer (#8532 PR-0): an address inside ANY string — the
  // exception value that becomes the issue title, `event.message`, a
  // breadcrumb message — is redacted, whichever capture path produced it.
  if (typeof value === "string") return redactEmailAddresses(value);
  if (value === null || typeof value !== "object") return value;
  const obj = value as object;

  const cached = memo.get(obj);
  if (cached !== undefined) return cached;

  if (Array.isArray(value)) {
    const out: unknown[] = [];
    memo.set(obj, out);
    for (const v of value) out.push(scrubRecursive(v, memo));
    return out;
  }

  const out: Record<string, unknown> = {};
  memo.set(obj, out);

  // Pre-scan for the rename special-cases so defensive precedence wins:
  // when both a raw user-id key and its preset `*Hash` are present, the
  // caller-supplied `*Hash` is preserved verbatim and the raw key is
  // dropped — prevents re-hashing an already-pseudonymous value across
  // re-entries (mirrors `renameUserIdToHash` defensive branch).
  // `userIdHash` is the ADR-029 §I8 reserved emit-key.
  let hasUserIdHashPreset = false;
  let hasActorUserIdHashPreset = false;
  let hasCredentialOwnerUserIdHashPreset = false;
  for (const k of Object.keys(value as Record<string, unknown>)) {
    if (k === "userIdHash") hasUserIdHashPreset = true;
    else if (k === "actorUserIdHash") hasActorUserIdHashPreset = true;
    else if (k === "credentialOwnerUserIdHash") {
      hasCredentialOwnerUserIdHashPreset = true;
    }
  }

  let renamedHashWritten = false;
  let actorHashWritten = false;
  let ownerHashWritten = false;
  for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
    const keyLower = k.toLowerCase();

    // userId / user_id rename special-case — wins over SENSITIVE_LOWER.has().
    if (keyLower === "userid" || keyLower === "user_id") {
      if (hasUserIdHashPreset) {
        // Defensive precedence — keep preset, drop raw.
        continue;
      }
      if (!renamedHashWritten) {
        out["userIdHash"] = hashUserIdValue(v);
        renamedHashWritten = true;
      }
      continue;
    }

    if (keyLower === "founderid") {
      out["founderIdHash"] = hashUserIdValue(v);
      continue;
    }

    // #14404 Stage-2 PR C (Security MECH-2, ADR-029): pseudonymize OpenCode actor/owner user IDs.
    if (keyLower === "actoruserid" || keyLower === "actor_user_id") {
      if (hasActorUserIdHashPreset) {
        continue;
      }
      if (!actorHashWritten) {
        out["actorUserIdHash"] = hashUserIdValue(v);
        actorHashWritten = true;
      }
      continue;
    }
    if (
      keyLower === "credentialowneruserid" ||
      keyLower === "credential_owner_user_id"
    ) {
      if (hasCredentialOwnerUserIdHashPreset) {
        continue;
      }
      if (!ownerHashWritten) {
        out["credentialOwnerUserIdHash"] = hashUserIdValue(v);
        ownerHashWritten = true;
      }
      continue;
    }

    if (SENSITIVE_LOWER.has(keyLower)) {
      out[k] = REDACTED;
    } else {
      out[k] = scrubRecursive(v, memo);
    }
  }
  return out;
}

// Token-bearing public path prefixes and the URL/transaction-name
// sanitizers live in `../lib/sentry-url-sanitize` — a single source of truth
// shared with `sentry.client.config.ts` (browser tracing envelopes, #9178).
// Duplicating the prefix list here is the replicated-literal parity-drift
// class: a prefix added on one side only reopens the leak the other closed.
import {
  reduceTransactionName,
  sanitizeRequestUrl,
} from "@/lib/sentry-url-sanitize";

/** Strip query, raw request body, and token-bearing path tails off `event.request` fields. */
function sanitizeRequestForSentry<T>(event: T): T {
  const req = (
    event as {
      request?: { url?: unknown; query_string?: unknown; data?: unknown };
    }
  ).request;
  if (req && typeof req === "object") {
    if (typeof req.url === "string") {
      req.url = sanitizeRequestUrl(req.url);
    }
    delete (req as { query_string?: unknown }).query_string;
    delete (req as { data?: unknown }).data;
  }

  // Transaction names carry raw path tails for unrouted requests
  // ("GET /invite/<token>") — same prefix reduction as request.url.
  const tx = (event as { transaction?: unknown }).transaction;
  if (typeof tx === "string") {
    (event as { transaction?: unknown }).transaction =
      reduceTransactionName(tx);
  }
  return event;
}

const VEND_EVENT_KEYS = ["event_id", "timestamp", "platform", "level", "environment", "release"] as const;

function pick(source: unknown, keys: readonly string[]): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  if (typeof source !== "object" || source === null) return out;
  for (const k of keys) if (Object.hasOwn(source, k)) out[k] = (source as Record<string, unknown>)[k];
  return out;
}

/**
 * A credential-vend refusal (#11637, CLO B-4) is REBUILT from an allowlist, not scrubbed: the ambient scope (user, request,
 * contexts, breadcrumbs, other tags) of whatever turn the refusal happened in must not travel with it. Values pass the same
 * validator as the emitter's. The fingerprint (CTO G9, one issue per (reason, subreason)) is recomputed from the rebuilt tags,
 * never copied from the event, with the emitter's own builder.
 */
function rebuildVendRefusal<T>(event: T): T {
  const e = event as { tags?: unknown; extra?: unknown };
  const tags = pick(safeVendFields(e.tags), VEND_AUDIT_TAGS) as { reason?: string; subreason?: string };
  const fingerprint = vendRefusalFingerprint(tags);
  return {
    ...pick(event, VEND_EVENT_KEYS),
    message: VEND_REFUSED_MESSAGE,
    tags,
    extra: safeVendFields(e.extra),
    ...(fingerprint ? { fingerprint } : {}),
  } as T;
}

export function scrubSentryEvent<T>(event: T): T {
  if ((event as { message?: unknown } | null)?.message === VEND_REFUSED_MESSAGE) event = rebuildVendRefusal(event);
  return sanitizeRequestForSentry(scrubRecursive(event, new Map()) as T);
}

/**
 * A credential-vend line is never a breadcrumb (#11637, CLO L7): on a later event it would sit beside that event's user and
 * workspace. The message is matched exactly, at whatever level `SENTRY_BREADCRUMB_LEVEL` admits.
 */
export function scrubSentryBreadcrumb<T>(breadcrumb: T): T | null {
  const message = (breadcrumb as { message?: unknown } | null)?.message;
  if (message === VEND_REFUSED_MESSAGE || message === VEND_VENDED_MESSAGE) return null;
  return scrubRecursive(breadcrumb, new Map()) as T;
}
