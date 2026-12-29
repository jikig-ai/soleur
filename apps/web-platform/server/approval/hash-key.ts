/**
 * The dispatcher-side action-hash key (#11637 PR-3b1, F81): the one place the approval hash reads its secret.
 *
 * `key = HKDF-SHA256(ikm = SENTRY_USERID_PEPPER, salt = empty, info = "soleur:approval-request:action-sha256:v1", 32 bytes)`
 * (RFC 5869; the derivation and its rationale are documented in `./canonical.ts`). An unset or empty pepper FAILS CLOSED
 * (`key_unavailable`): there is never a fallback to an unkeyed hash. The canonical text and the HMAC construction stay in
 * `./canonical.ts` (`computeActionHashWithKey`); this module only reads the pepper and derives the key, so the
 * credential-broker core, which hashes with an injected subkey, imports no `hkdfSync` and reads no environment.
 */

import { hkdfSync } from "node:crypto";
import { ApprovalCanonicalError, actionHashText, hmacActionTextWithKey, type ActionHashInput } from "./canonical";

const HASH_KEY_INFO = "soleur:approval-request:action-sha256:v1";

/** Domain-separated HMAC key: HKDF-SHA256 over the pepper with the purpose label as `info`. Read at call time; unset/empty fails closed. */
export function deriveApprovalHashKey(pepper: string | undefined = process.env.SENTRY_USERID_PEPPER): Buffer {
  if (!pepper) throw new ApprovalCanonicalError("key_unavailable");
  return Buffer.from(hkdfSync("sha256", Buffer.from(pepper, "utf8"), Buffer.alloc(0), HASH_KEY_INFO, 32));
}

/** HMAC-SHA256 hex of the canonical text under the derived key (exported for the known-answer test). */
export function hmacActionText(text: string, pepper?: string): string {
  return hmacActionTextWithKey(text, deriveApprovalHashKey(pepper));
}

/**
 * `action_sha256` under the key derived from `SENTRY_USERID_PEPPER` (read at call time). Equals
 * `computeActionHashWithKey(input, deriveApprovalHashKey())`; the input is checked before the pepper is read.
 */
export function computeActionHash(input: ActionHashInput): string {
  return hmacActionText(actionHashText(input));
}
