import { hashUserId } from "@/server/observability";

/**
 * Pseudonymisation primitives for `userId` emissions.
 *
 * Single source of truth for renaming `userId` → `userIdHash` across pino
 * (`logger.ts:formatters.log`) and the observability helper (`observability.ts:hashExtraUserId`).
 * Architectural contract documented in
 * `knowledge-base/engineering/architecture/decisions/ADR-029-rename-at-boundary-userid-pseudonymisation.md`.
 *
 * Boundary invariants (do NOT widen without an explicit decision):
 * - Top-level only. Nested `{extra: {userId: "x"}}` shapes are NOT rewritten.
 *   At merge time the formatter covers all 61 direct call sites across
 *   `apps/web-platform/{server,app}/**` (10 in `app/api/**` direct emit,
 *   1 `app/api/auth/github-resolve/callback/route.ts:157` leave-and-cover,
 *   ~50 in `server/**` via `createChildLogger` — pino inherits parent
 *   `formatters.log` per `pino/lib/proto.js:102,142`). The plan-time
 *   inventory captured 11; the corrected baseline is recorded in
 *   `knowledge-base/project/specs/archive/20261013-014038-feat-pino-userid-redaction-3698/tasks.md` §5.7.2.
 *   Widening to nested requires a test fixture flip and ADR update.
 * - Null/undefined values resolve to the `"pepper_unset_null"` sentinel —
 *   mirrors `observability.ts:hashExtraUserId` (L48-55) so the empty-string
 *   collision class doesn't occur.
 * - Missing pepper resolves to the `"pepper_unset"` sentinel via the
 *   `hashUserId` primitive — fail-closed, boot-warning surfaced.
 */

/**
 * Hash a single `userId` value (or yield a sentinel for null/undefined).
 * Used as the value-level primitive by the recursive walker and by any
 * other site that needs to compute `userIdHash` without re-introducing
 * its own crypto import.
 */
export function hashUserIdValue(rawValue: unknown): string {
  if (rawValue == null) return "pepper_unset_null";
  return hashUserId(String(rawValue));
}

const USER_ID_RENAME_SPECS = [
  { camel: "userId", snake: "user_id", hashKey: "userIdHash" },
  { camel: "actorUserId", snake: "actor_user_id", hashKey: "actorUserIdHash" },
  {
    camel: "credentialOwnerUserId",
    snake: "credential_owner_user_id",
    hashKey: "credentialOwnerUserIdHash",
  },
] as const;

/**
 * Rename top-level `userId`/`user_id` → `userIdHash`, `actorUserId`/`actor_user_id` →
 * `actorUserIdHash`, and `credentialOwnerUserId`/`credential_owner_user_id` →
 * `credentialOwnerUserIdHash`, computing each hash via `hashUserIdValue`. Returns
 * the original `obj` unchanged when none of those raw keys are present. Defensive:
 * if a preset `*Hash` key AND its raw counterpart are both present, keep the preset
 * `*Hash` and drop the raw key(s) (prevents double-hash from re-application across
 * re-entry).
 *
 * **Top-level only.** This walker does NOT recurse into nested objects.
 * If a future caller needs `extra.userId` rewriting, widen with intent +
 * test + ADR update — silent recursion is forbidden.
 */
export function renameUserIdToHash(
  obj: Record<string, unknown>,
): Record<string, unknown> {
  let needsRewrite = false;
  for (const spec of USER_ID_RENAME_SPECS) {
    if (spec.camel in obj || spec.snake in obj) {
      needsRewrite = true;
      break;
    }
  }
  if (!needsRewrite) return obj;

  const out: Record<string, unknown> = { ...obj };
  for (const spec of USER_ID_RENAME_SPECS) {
    const hasCamel = spec.camel in out;
    const hasSnake = spec.snake in out;
    if (!hasCamel && !hasSnake) continue;

    const hasPreset = spec.hashKey in out;
    const rawValue = hasCamel ? out[spec.camel] : out[spec.snake];
    if (hasCamel) delete out[spec.camel];
    if (hasSnake) delete out[spec.snake];
    if (!hasPreset) {
      out[spec.hashKey] = hashUserIdValue(rawValue);
    }
  }
  return out;
}
