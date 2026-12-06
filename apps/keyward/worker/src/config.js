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

// null until act 1: with no key compiled in, every admin call fails closed.
export const ADMIN_KEYS = {
  full: null,
  lock: null,
};

export const LIMITS = {
  maxBodyBytes: 4096,
  maxAgeRBytes: 1024,
  adminNotAfterMaxS: 600,
  windowMaxS: 1800,
  releaseLogSize: 64,
  statusReleases: 10,
  telemetryDegradedS: 3600,
};
