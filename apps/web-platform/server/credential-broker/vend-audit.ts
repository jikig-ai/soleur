import * as Sentry from "@sentry/nextjs";
import logger from "@/server/logger";
import { safeVendFields, VEND_REFUSED_MESSAGE, VEND_VENDED_MESSAGE, vendRefusalFingerprint, type VendAuditFields, type VendReason } from "./vend-audit-keys";

/**
 * The credential broker's action line `credential-vend` (#11637, CLO B-3/B-4): ids and closed-set tokens only. Every field is
 * rebuilt by `safeVendFields` (vend-audit-keys.ts): an id is a UUID, a hash is hex, every other value is from a closed set, so
 * no path, query, header value, body, credential or database text can reach it, and a workspace or user id has no key (a UUID in the wrong key would pass).
 *
 * The only emitter in this directory. It uses the root logger (a child logger can carry bindings, so none is accepted) and
 * one constant-message Sentry capture in a cleared scope, never reportSilentFallback (which adds feature, op, err and a
 * user scope). server/sentry-scrub.ts rebuilds the event with the same validator at `beforeSend`, and drops the breadcrumb
 * the logger would otherwise leave on later events.
 */

/** One Sentry event per (reason, subreason) per window per process; the pino line is emitted every time. As approval/flag.ts. */
export const VEND_REFUSAL_REPORT_TTL_MS = 10 * 60 * 1000;

/** Bounded: both halves of the key are from closed sets. */
const lastReportedAt = new Map<string, number>();

/** Test seam: forget which refusals were reported in this process. */
export function resetVendRefusalReports(): void {
  lastReportedAt.clear();
}

/** The approval was consumed ("spent"), which is not "the write was delivered". Info: host journal only. */
export function emitCredentialVendLine(fields: VendAuditFields): void {
  const { action_sha256: _hash, reason: _reason, subreason: _sub, ...rest } = safeVendFields(fields);
  logger.info({ ...rest, outcome: "vended" }, VEND_VENDED_MESSAGE);
}

/** A refusal: one warn line (Vector ships it to Better Stack) and one debounced Sentry warning. */
export function reportVendRefusal(fields: VendAuditFields & { reason: VendReason }): void {
  const safe = safeVendFields({ ...fields, outcome: "refused" });
  logger.warn({ ...safe }, VEND_REFUSED_MESSAGE);
  const key = `${safe.reason ?? ""}/${safe.subreason ?? ""}`;
  const now = Date.now();
  const last = lastReportedAt.get(key);
  if (last !== undefined && now - last < VEND_REFUSAL_REPORT_TTL_MS) return;
  Sentry.withScope((scope) => {
    scope.clear();
    Sentry.captureMessage(VEND_REFUSED_MESSAGE, {
      level: "warning",
      tags: { ...(safe.reason ? { reason: safe.reason } : {}), ...(safe.subreason ? { subreason: safe.subreason } : {}) },
      extra: { ...safe },
      // One issue per (reason, subreason) (CTO G9): the credential-vend-refused alert throttles each pair on its own.
      fingerprint: vendRefusalFingerprint(safe),
    });
  });
  lastReportedAt.set(key, now);
}
