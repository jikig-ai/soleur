// keyward compiled configuration (ADR-341).
//
// This is a module, not a binding (CTO C2): it is part of the deployed code, so
// the hourly deploy watcher hashes it. Changing an admin key is a reviewed
// commit to main followed by an attended `keyward-admin deploy`.
//
// Public values only. The Sentry DSN is the web-platform project's browser DSN
// (already public in every page). The admin keys are Ed25519 public keys in
// base64 SPKI form, written by `keyward-admin keygen` during act 1.

export const SENTRY_DSN = "https://f473d6708fcc759122278b9e48222dd9@o4511404939345920.ingest.de.sentry.io/4511404943671376";

// Ed25519 public keys (SPKI, base64) from act 1's keygen (#13670). The private halves
// live only on the operator's machine and in the password manager.
export const ADMIN_KEYS = {
  full: "MCowBQYDK2VwAyEAreaOvwmIlQln2O8PJ4DkInibdk7ZpydTkeMxmeeBNCk=",
  lock: "MCowBQYDK2VwAyEAmMtUtPwanZdisasNzLweY0V1OEJZ9XxlEFQUZA+0nQQ=",
};

// The only labels keyward serves. The Worker answers 404 for any other label
// before touching a Durable Object, and every label but "rehearsal" must be
// pinned to one IPv4 when its enroll window opens.
export const LABELS = ["prd", "rehearsal"];

export const LIMITS = {
  maxBodyBytes: 8192,
  // A post-quantum (ML-KEM-768 + X25519) armored age ciphertext of the 32-byte R is
  // 2,360 bytes; classic X25519 was 385.
  maxAgeRBytes: 4096,
  adminNotAfterMaxS: 600,
  windowMaxS: 1800,
  releaseLogSize: 64,
  statusReleases: 10,
  telemetryDegradedS: 3600,
  // /health degrades when a label's recovery escrow (age_r) stays unacknowledged this long.
  recoveryPendingMaxS: 86400,
  // At most one unauthenticated-refusal event per (label, reason) per window.
  refusalThrottleS: 60,
};
