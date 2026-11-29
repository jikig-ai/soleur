import * as Sentry from "@sentry/nextjs";
import logger from "@/server/logger";
import { isGithubInjectHost } from "./inject-hosts";
import { VEND_AUDIT_KEYS, VEND_REFUSED_MESSAGE, type VendAuditKey } from "./vend-audit-keys";

/**
 * The credential broker's action line `credential-vend` (#11637, CLO B-3/B-4): ids and closed-set tokens only. No path,
 * query, header value, body, workspace id or user id can reach it: every field is rebuilt through VEND_AUDIT_KEYS, the host
 * is one of the four inject hosts or the token `other`, and a reason is never database text.
 *
 * The only emitter in this directory. It uses the root logger (a child logger can carry bindings, so none is accepted) and
 * one constant-message Sentry capture in a cleared scope, never reportSilentFallback (which adds feature, op, err and a
 * user scope). server/sentry-scrub.ts rebuilds the event from the same allowlist at `beforeSend`.
 */

export const VEND_VENDED_MESSAGE = "credential-vend vended";
/** One Sentry event per (reason, subreason) per window per process; the pino line is emitted every time. */
export const VEND_REFUSAL_REPORT_TTL_MS = 10 * 60 * 1000;

export type VendAuditFields = Partial<Record<VendAuditKey, string>>;

const TOKEN = /^[A-Za-z0-9_.:-]{1,64}$/;
const lastReportedAt = new Map<string, number>();

/** Test seam: forget which refusals were reported in this process. */
export function resetVendRefusalReports(): void {
  lastReportedAt.clear();
}

/** Rebuild from the allowlist: an unknown key is dropped, and so is any value that is not a short token. */
function allowlisted(fields: VendAuditFields): VendAuditFields {
  const out: VendAuditFields = {};
  for (const key of VEND_AUDIT_KEYS) {
    if (!Object.hasOwn(fields, key)) continue;
    const value = fields[key];
    if (value === undefined) continue;
    if (key === "host") out.host = typeof value === "string" && isGithubInjectHost(value) ? value : "other";
    else if (typeof value === "string" && TOKEN.test(value)) {
      out[key] = key === "action_sha256" ? value.slice(0, 12) : value;
    }
  }
  return out;
}

/** The approval was consumed ("spent"), which is not "the write was delivered". Info: host journal only. */
export function emitCredentialVendLine(fields: VendAuditFields): void {
  const { action_sha256: _hash, reason: _reason, subreason: _sub, ...rest } = allowlisted(fields);
  logger.info({ ...rest, outcome: "vended" }, VEND_VENDED_MESSAGE);
}

/** A refusal: one warn line (Vector ships it to Better Stack) and one debounced Sentry warning. */
export function reportVendRefusal(fields: VendAuditFields & { reason: string }): void {
  const safe: VendAuditFields = { ...allowlisted(fields), outcome: "refused" };
  logger.warn({ ...safe }, VEND_REFUSED_MESSAGE);
  const key = `${safe.reason ?? ""}/${safe.subreason ?? ""}`;
  const now = Date.now();
  const last = lastReportedAt.get(key);
  if (last !== undefined && now - last < VEND_REFUSAL_REPORT_TTL_MS) return;
  lastReportedAt.set(key, now);
  Sentry.withScope((scope) => {
    scope.clear();
    Sentry.captureMessage(VEND_REFUSED_MESSAGE, {
      level: "warning",
      tags: { ...(safe.reason ? { reason: safe.reason } : {}), ...(safe.subreason ? { subreason: safe.subreason } : {}) },
      extra: { ...safe },
    });
  });
}
