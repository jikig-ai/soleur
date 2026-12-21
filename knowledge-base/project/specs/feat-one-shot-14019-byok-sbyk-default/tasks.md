# Tasks — `feat-one-shot-14019-byok-sbyk-default`

**Plan:** `knowledge-base/project/plans/2026-12-21-feat-activate-byok-sbyk-envelope-writer-default-plan.md`
**Issue:** `#14019` (Follow-up to `#13772` / PR `#14016`; Parent Epic `#13780`, `ADR-343`)
**Branch:** `feat-one-shot-14019-byok-sbyk-default`
**Stack Skills:** `soleur:typescript-node`, `soleur:nextjs-react`

## Phase 1: RED — Update BYOK Unit Tests for Default-ON `"SBYK"` Output

- [x] **1.1** Edit `apps/web-platform/test/byok.test.ts`:
  - Remove `origByokEnvelopeV1` and `process.env.BYOK_ENVELOPE_V1` save/delete/restore hooks in `beforeEach`/`afterEach` while preserving `origByokEncryptionKey` save/restore.
  - Consolidate the expand-phase unprefixed default test and `BYOK_ENVELOPE_V1=1` opt-in test into a single default-ON test asserting `encryptKey()` unconditionally writes the 8-byte `"SBYK"` v1/alg1 header (`magic="SBYK"`, `version=1`, `algId=1`, `reserved=0x0000`), `inspectByokEnvelope(encrypted)` returns `{ version: 1, algorithmId: 1, algorithm: "aes-256-gcm-hkdf-sha256" }`, and `decryptKey()` round-trips (do NOT add a `BYOK_ENVELOPE_V1="0"` runtime test).
  - Remove `process.env.BYOK_ENVELOPE_V1 = "1"` from all remaining `"SBYK"` tests (`decryptKeyLegacy` rejection, empty/1-byte/UTF-8/4 KiB round-trips, base64 DB round-trip + `zeroize` isolation, AAD tampering/stripping).
  - Update the forged-header sub-test (*"Prepending SBYK v1 header onto an unprefixed v2 ciphertext fails GCM AAD verification"*) to build the raw unprefixed v2 ciphertext directly via `createCipheriv("aes-256-gcm", derivedKey, unprefixedIv, { authTagLength: 16 })` (fresh `randomBytes(12)`, no `setAAD`, reusing in-scope `derivedKey`/`header`/`plaintext`), assert `expect(inspectByokEnvelope(unprefixedEncrypted)).toBeNull()`, then prepend `header` and assert `decryptKey` throws.
  - Preserve all pre-envelope v2 HKDF decryption, legacy v1 `decryptKeyLegacy`, wire-contract AAD/IV/tag, and malformed-header static-error tests.
- [x] **1.2** Run `cd apps/web-platform && ./node_modules/.bin/vitest run test/byok.test.ts` and confirm the new default-ON `"SBYK"` assertions fail (RED) against the still-gated `server/byok.ts`.

## Phase 2: GREEN — Remove `BYOK_ENVELOPE_V1` Gate and Update Encryption Posture Ledger

- [x] **2.1** Edit `apps/web-platform/server/byok.ts`:
  - Delete the `// SOLEUR-DEBT: expand-phase BYOK_ENVELOPE_V1 env gate (#14019)...` comment and private `isByokEnvelopeWriteEnabled()` helper.
  - Update `encryptKey()` to unconditionally prepend `header` and bind `cipher.setAAD(header)` before `cipher.update()` — keeping `const header = BYOK_ENVELOPE_V1_ALG1_HEADER; cipher.setAAD(header);` verbatim to preserve Layer A Guard 3b (`MB-P6`) anchor `cipher.setAAD(header)` — and delete the unprefixed fallback branch.
  - Update both `encryptKey()` TSDoc body prose and `@returns` tag (remove `BYOK_ENVELOPE_V1 === "1"` / expand-phase wording and remove `optionally`).
  - Leave `decryptKey()`, `decryptKeyLegacy()`, `inspectByokEnvelope()`, `zeroize()`, `BYOK_ENVELOPE_V1_ALG1_HEADER`, and all exported constants/types unchanged.
- [x] **2.2** Edit `scripts/encryption-posture-ledger.json`:
  - Update `byok.encryption_envelope` `at_rest.does_not_defend` to: `"a compromised web-platform container holding BYOK_ENCRYPTION_KEY in process memory, V8 string internment after buffer-to-string conversion for SDK calls, or single-master-key rotation without KMS envelope versioning (tracked #2612); pre-existing unprefixed rows (legacy v1 and pre-#14019 v2) remain unprefixed without SBYK AAD header authentication until re-saved, lazily migrated, or rotated"`.
  - Keep `evidence`, `defends_against`, `disclosed_as`, `live_verification`, `symmetric_key_bits: 256`, and `pqc_status: "symmetric-256-grover-safe"` untouched.
  - Confirm ZERO edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/art30-reverification-triggers.yml`.

## Phase 3: Verification

- [x] **3.1** Run typecheck, lint, and all BYOK unit/consumer suites:
  - `cd apps/web-platform && ./node_modules/.bin/next typegen && ./node_modules/.bin/tsc --noEmit && ./node_modules/.bin/eslint server/byok.ts test/byok.test.ts && ./node_modules/.bin/vitest run test/byok.test.ts test/byok-buffer-refactor.test.ts test/server/byok-lease.test.ts test/byok-lease-auth-mode-binding.test.ts test/byok-lease-credential-type.test.ts test/codex-credential-provider.test.ts test/opencode-credential-provider.test.ts`
- [x] **3.2** Run Layer A encryption-posture sweep:
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` (expect `PASS`, 0 failing checks).
- [x] **3.3** Run zero-reference verification grep:
  - `git grep -nE '\bBYOK_ENVELOPE_V1\b|isByokEnvelopeWriteEnabled' -- . ':!**/archive/**' ':!knowledge-base/project/plans/*' ':!knowledge-base/project/specs/*'` (expect 0 matches).
- [ ] **3.4** Rely on CI's required `test` check on the pushed head for full repo-wide regression coverage.
