/**
 * The vend audit's constants (#11637, CLO B-4). Import-free on purpose: `server/sentry-scrub.ts` (the `beforeSend`
 * chokepoint) reads them to rebuild a vend-refused event from this allowlist.
 */

/** The marker of a refusal: the pino message and the Sentry message. Declared once, here. */
export const VEND_REFUSED_MESSAGE = "credential-vend refused";

/** The only keys a vend line or event may carry. Never workspace_id, a user id, a path, a query, a header or a body. */
export const VEND_AUDIT_KEYS = Object.freeze([
  "session",
  "request_id",
  "source",
  "host",
  "method",
  "class",
  "reason",
  "subreason",
  "outcome",
  "approval_id",
  "action_sha256",
] as const);
export type VendAuditKey = (typeof VEND_AUDIT_KEYS)[number];

/** The only Sentry tags of a refusal. */
export const VEND_AUDIT_TAGS = Object.freeze(["reason", "subreason"] as const);
