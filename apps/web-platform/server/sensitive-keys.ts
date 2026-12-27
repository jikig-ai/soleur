// Single source of truth for credential-bearing key names that must be
// stripped from logs (pino) and Sentry events. Any new auth/secret field
// added to the codebase belongs here — splitting the list across modules
// has caused silent drift in past PRs.
//
// Coverage rationale:
//   - BYOK envelope (`apps/web-platform/server/byok.ts:encryptKey`):
//     `encrypted`, `iv`, `tag` are the real return-shape field names.
//     `encryptedKey`/`auth_tag` are also listed because earlier plan
//     drafts and call sites use those spellings; defensive depth.
//   - HTTP/auth headers: `cookie`, `x-nonce` (CSP), `Authorization` /
//     `authorization` (case variants), `x-api-key` (vendor variant).
//   - API/secret/token names from `apps/web-platform/server/providers.ts`
//     (`*_API_KEY`, `*_API_TOKEN`, `*_BEARER_TOKEN`, `*_APP_PASSWORD`)
//     and OAuth surfaces: `apiKey`, `api_key`, `password`, `token`,
//     `access_token`, `refresh_token`, `bearer`, `client_secret`,
//     `private_key`, `secret`.
//
// Key matching is case-insensitive (callers lowercase before comparing).
// Pino's `fast-redact` does NOT support recursive wildcards — `REDACT_PATHS`
// derives top-level + 1-deep wildcard paths from `SENSITIVE_KEY_NAMES`,
// plus the existing `req.headers.*` literal paths. Deeper-nested credential
// objects must be filtered at the call site or routed through the BYOK
// lease (PR-B §1.4) which is the canonical handling path.

export const SENSITIVE_KEY_NAMES = [
  // BYOK envelope (real shape)
  "encrypted",
  "iv",
  "tag",
  // BYOK envelope (alt spellings — defensive)
  "encryptedKey",
  "auth_tag",
  // API keys
  "apiKey",
  "api_key",
  "x-api-key",
  // Auth headers
  "Authorization",
  "authorization",
  "bearer",
  // Tokens
  "token",
  "access_token",
  "refresh_token",
  // Passwords / secrets
  "password",
  "client_secret",
  "private_key",
  "secret",
  // Note (#3363 Resolution C): The PR-B-era allowlist entries
  // `jwt_secret` + `supabase_jwt_secret` were removed when the HS256
  // substrate was retired — Node no longer holds a signing key. The
  // exact-name `secret` match above still covers any residual leak
  // shape (e.g., `service_role_secret`). Supabase's asymmetric private
  // keys never leave Supabase, so no replacement allowlist entry is
  // needed for the signing material itself.
  // Dev-only sign-in passwords (R3 / feat-dev-signin-bypass). Exact-name
  // match on `password` does NOT cover the per-slot env-var key names
  // that may appear in error reports or config-snapshot dumps. These
  // keys must never reach Sentry even though they are dev-only — a
  // leak of the dev passwords is a vector to authenticate as the
  // seeded test users in the dev Supabase project.
  "DEV_USER_1_PASSWORD",
  "DEV_USER_2_PASSWORD",
  "DEV_USER_3_PASSWORD",
  // Sentry userId pseudonymization pepper (#3638). Held in Doppler, read
  // once at module init in `server/observability.ts`. Listed here so a
  // future env-block dump or config-snapshot log cannot leak the pepper —
  // the value is what the helper's confidentiality leans on (Recital 26).
  "SENTRY_USERID_PEPPER",
  "pepper",
  // Origin TLS private key (#10479): base64 of the PEM, delivered through the container env-file.
  // The listener deletes it from process.env after boot; this keeps an env dump from shipping it.
  "ORIGIN_TLS_KEY_B64",
  // Session-proxy TLS private key (PEM, #12167), delivered through the container env-file.
  // PROXY_TLS_CERT is the public certificate and is deliberately NOT listed.
  "PROXY_TLS_KEY",
  // Session-relay hello-signing key (64 lowercase hex, 32 CSPRNG bytes, #12289), minted into Doppler prd by
  // infra/proxy-hello-hmac.tf and read ONLY by server/proxy-tls.ts (loadProxyHelloKeys). It must never reach a
  // log line, a Sentry event, an agent subprocess env or a service-token name (test/proxy-hello-key-isolation).
  "PROXY_HELLO_HMAC_KEY",
  // Its verify-only slot (ADR-323 Decision 9): same rules as the key above.
  "PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO",
  // Inbound email triage (feat-operator-inbox-delegation #5103). The
  // Inngest sentry-correlation middleware ships ctx.event.data to Sentry as
  // `extra` on every captured pipeline error (sentry-correlation.ts:76,135)
  // and the scrubber is key-name-based only — without these, Layer 1 itself
  // ships third-party mail PII (TR3 violation) and falsifies the
  // sub-processor disclosures. Also hardens pino's derived REDACT_PATHS.
  "subject",
  "sender",
  "from",
  "to",
  // ADR-269 routing key: normalized To/received_for addresses ride in the same
  // event_data (a co-addressed third party's address is PII, PA-27 (d)).
  "recipients",
  // Attachment filenames are third-party-controlled PII (e.g.
  // "DSAR_jane_doe.pdf") and ride along in event_data via the same
  // middleware setExtra path — scrub the array key and the per-item key.
  "attachments",
  "filename",
  // Plaintext addresses (#8532 PR-0). notifications.ts logs `email` and
  // `inviteeEmail` on every send and failure; `recipient` is the outbound
  // vocabulary. The published privacy policy states the outbound recipient
  // address is never stored, and journald on the web host is a store.
  "email",
  "inviteeEmail",
  "recipient",
  // Beta Tester application free text (#13980, ADR-345): untrusted applicant
  // free text ("Something else") may accidentally include personal or customer
  // data and must never reach Sentry or pino logs (both snake_case and camelCase).
  "trigger_other",
  "triggerOther",
  // Bulk user/workspace id list (#8211 PR-B2): the manual git-data erasure seed carries up to 500 raw
  // account UUIDs in `data.ids`, and the Inngest sentry-correlation middleware ships the whole
  // event_data to every Sentry event of the run. Redact the list (and any pino `ids` / `*.ids` field).
  "ids",
  // Hosted OpenCode sibling broker & credential lifecycle (#14404 Stage-2 PR C, Security MECH-2):
  "OPENROUTER_API_KEY",
  "OPENCODE_BROKER_ENCRYPTION_KEY",
  "OPENCODE_TELEMETRY_SYNTHETIC_TOKEN",
  "capabilityId",
  "capabilityToken",
  "rawKey",
  "plaintext",
  "ciphertext",
  "encrypted_key",
  "authTag",
  "encryptedKeyBase64",
  "ivBase64",
  "authTagBase64",
  // HTTP transport
  "cookie",
  "x-nonce",
] as const;

/**
 * Lowercased Set used by the Sentry recursive scrubber. Lookups are
 * case-insensitive — `SENSITIVE_LOWER.has(key.toLowerCase())`.
 */
export const SENSITIVE_LOWER: ReadonlySet<string> = new Set(
  SENSITIVE_KEY_NAMES.map((k) => k.toLowerCase()),
);

/**
 * Pino redact paths covering top-level + 1-deep wildcard for every
 * sensitive key name, plus the canonical `req.headers.*` literals
 * the Next.js logger sees on inbound requests.
 */
export const REDACT_PATHS: readonly string[] = [
  "req.headers['x-nonce']",
  "req.headers.cookie",
  "req.headers.authorization",
  "req.headers['x-api-key']",
  ...SENSITIVE_KEY_NAMES.flatMap((k) => [k, `*.${k}`]),
];
