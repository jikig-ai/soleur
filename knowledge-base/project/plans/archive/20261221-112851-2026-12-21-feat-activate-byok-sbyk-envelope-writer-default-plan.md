---
title: "feat(pqc): activate BYOK SBYK versioned envelope writer by default after #13772 soak"
type: feat
date: 2026-12-21
slug: activate-byok-sbyk-envelope-writer-default
branch: feat-one-shot-14019-byok-sbyk-default
issue: 14019
closes: 14019
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): activate BYOK SBYK versioned envelope writer by default after #13772 soak

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** Overview, Research Insights, Files to Edit, User-Brand Impact, Observability, Encryption Posture, Acceptance Criteria, Domain Review, Dependencies & Risks
**Research & review passes used:** CPO + CLO domain review, CTO + Architecture Strategist + SpecFlow Analyzer, TypeScript Reviewer + Code Simplicity Reviewer (`### Goal Verification`), Security Sentinel + Data Integrity Guardian + User-Impact Reviewer + Phase 4.45 Verify-the-Negative pass, Sharp-Edges & Deepen-Plan Quality-Gate Auditor

### Key Improvements
1. **Deepen-plan §4.7 / preflight Check 10 halt-gate fix:** Tightened `discoverability_test.expected_output` from `"0 failing checks -> PASS"` (single whitespace-containing token rejected by `tokenizeExpected`) to `"PASS"`.
2. **Verify-the-Negative precision fix on Observability & User-Brand Impact:** Corrected `byok-lease.ts` Sentry attribution (Sentry capture happens at the `agent-runner.ts` outer catch, not inside `byok-lease.ts`), and added OpenCode (`opencode_credentials_invalid`), Codex (`codex_credentials_invalid`), silent service-token drop (`getUserServiceTokens`), and next-turn lazy v1->v2 migration lockout surfaces.
3. **CLO-drafted ledger honesty & TSDoc completeness:** Tightened `byok.encryption_envelope` `does_not_defend` to name both unprefixed vintages (`legacy v1` and `pre-#14019 v2`) lacking SBYK AAD header authentication until re-saved, lazily migrated, or rotated; added `encryptKey()` `@returns` TSDoc cleanup (`optionally` removed); widened AC4 grep scope to cover `.github/` and root files without self-grep; chained AC5 under a single `cd apps/web-platform && ...` command.

### New Considerations Discovered
- `apps/web-platform/server/byok.ts` must preserve `const header = BYOK_ENVELOPE_V1_ALG1_HEADER; cipher.setAAD(header);` verbatim so Layer A Guard 3b (`MB-P6`) anchor `cipher.setAAD(header)` remains satisfied.
- `apps/web-platform/test/byok.test.ts` forged-header sub-test must construct raw unprefixed v2 ciphertext directly via `createCipheriv` (reusing in-scope `derivedKey`, `header`, `plaintext`, and a fresh 12-byte IV) and assert `inspectByokEnvelope(unprefixedEncrypted) === null` before prepending `header`, rather than calling `encryptKey()` (which would double-prefix `"SBYK"`).
- `apps/web-platform/test/byok.test.ts` contains 15 `\bBYOK_ENVELOPE_V1\b` lines plus 2 `origByokEnvelopeV1` lines; do not add a runtime test setting `BYOK_ENVELOPE_V1="0"` because AC4's static zero-reference grep proves the env var is never read.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Overview

Complete Phase 2 of the `#13772` (CTO ruling `T1-r`, CPO Condition 1; Epic `#13780`, `ADR-343`) expand/contract rollout for hosted BYOK API key encryption by removing the temporary `BYOK_ENVELOPE_V1` environment-variable gate in `apps/web-platform/server/byok.ts`. Once merged, `encryptKey()` unconditionally writes the 8-byte `"SBYK"` v1 AAD-authenticated binary envelope header, `apps/web-platform/test/byok.test.ts` asserts `"SBYK"` output by default while preserving pre-envelope v2 and legacy v1 decryption regressions, and `scripts/encryption-posture-ledger.json` (`byok.encryption_envelope`) removes the expand-phase gate clause.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issue state (live `gh issue view`):**
  - `#14019`: `OPEN`, labels `priority/p2-medium`, `domain/engineering`, `type/security`, `closedByPullRequestsReferences: []`.
  - `#13772` (blocking prerequisite): `CLOSED`, closed by merged PR `#14016` (`2026-12-11T23:57:13Z`, merge commit `1c9073ccb94efd77499c71df93a9c56e98bcb83a`, *"feat(pqc): pin LUKS2 AES-256-XTS, verify live cipher, and add BYOK SBYK envelope (#13772)"*).
  - `#13780` (parent epic): `OPEN`.
- **Collision pre-check (`collision-precheck.sh 14019`):** Open PR `#14483` is this branch's own draft PR (`headRefName: feat-one-shot-14019-byok-sbyk-default`, `isDraft: true`). Unrelated `test-all.sh` processes on the host belong to worktree `feat-one-shot-14462-ratchet-lane-host-slow-timeout` (leave untouched; run targeted test suites locally).
- **Live soak gate verification (`gh run view` + `git merge-base --is-ancestor`):**
  - First green release carrying `#13772`: `web-platform-release.yml` run `48902342632` (`2026-12-11T23:59:46Z`, `headSha: 1c9073ccb94efd77499c71df93a9c56e98bcb83a`, `git merge-base --is-ancestor` confirmed `YES`) completed `deploy: success`, `live-verify: success`, and `verify-peer-deploy: success` across `web-1` and `web-2`.
  - Most recent non-skipped production deploy: `web-platform-release.yml` run `50688048799` (`2026-12-20T22:22:43Z`, `headSha: e05f31133f43d0334b8e646c4a1d99d4217392db`) completed `deploy: success`, `live-verify: success`, and `verify-peer-deploy: success`. (Note: run `50756682865` on `2026-12-21T08:04:46Z` concluded `success` with `deploy: skipped` and `verify-peer-deploy: skipped` because that commit did not touch `apps/web-platform/`.)
  - Over 9 days of green multi-host releases carrying the unconditional `"SBYK"` reader in `decryptKey()` have soaked on both `web-1` and `web-2`, so sequential `web-1` -> `web-2` deploys and `ci-deploy.sh` rollbacks back to `2026-12-11` (`1c9073ccb9`) can all decrypt `"SBYK"` rows without error.
- **Repo-wide symbol sweep (`git grep`, excluding `**/archive/**`):**
  - `\bBYOK_ENVELOPE_V1\b` appears ONLY in:
    1. `apps/web-platform/server/byok.ts` (3 lines: `// SOLEUR-DEBT:` comment, `isByokEnvelopeWriteEnabled()`, and `encryptKey()` TSDoc). Note: `BYOK_ENVELOPE_V1_ALG1_HEADER` is the immutable constant holding the 8-byte v1/alg1 header and MUST be preserved; verification greps MUST use word-boundary `\bBYOK_ENVELOPE_V1\b`.
    2. `apps/web-platform/test/byok.test.ts` (15 lines matching `\bBYOK_ENVELOPE_V1\b`, plus 2 lines referencing `origByokEnvelopeV1`).
    3. `scripts/encryption-posture-ledger.json` (`byok.encryption_envelope` `at_rest.does_not_defend`).
  - `isByokEnvelopeWriteEnabled` appears ONLY in `apps/web-platform/server/byok.ts` (declaration + single call site in `encryptKey()`).
  - Zero occurrences in `apps/web-platform/.env.example`, `.github/`, `apps/*/infra/`, `plugins/`, `docs/`, or active `knowledge-base/legal/` / `knowledge-base/engineering/`.
- **ADR corpus & prior rulings check:**
  - `ADR-004` (`BYOK Encryption Model`, `active`) and `ADR-343` (`Post-Quantum Cryptography triage, claimability contract, and Layer A ledger governance`, `accepted`) govern this surface.
  - Settled rulings from `#13772` (`knowledge-base/project/specs/archive/20261211-233005-feat-one-shot-13772-pqc-keyward-luks-byok/decision-challenges.md`): CTO `T1` (8-byte `"SBYK"` AAD-bound binary header inside `encrypted: Buffer`), CTO `T1-r` + CPO Condition 1 (two-phase expand/contract rollout, flip writer default-ON after first green `verify-peer-deploy` release carrying `#13772`), CLO `T3-legal` (`byok.encryption_envelope` stays `symmetric-256-grover-safe` / `256` with unchanged `disclosed_as` and zero edits to `docs/legal/**`).
- **Consumer & schema audit (verified across all 6 production importers + 8 non-mock test suites):**
  - Writers (`encryptKey`): `apps/web-platform/app/api/keys/route.ts` (OAuth setup-token + API key save), `apps/web-platform/app/api/services/route.ts` (third-party service tokens; plaintext length cap `> 4_096` checked before encryption), and `apps/web-platform/server/agent-runner.ts` (`getUserApiKey` + `getUserServiceTokens` lazy v1->v2 migration via `migrate_api_key_to_v2`). All store `encrypted.toString("base64")` into Postgres `api_keys.encrypted_key` (unbounded `text` since migration `003_fix_encrypted_key_column_type.sql`, zero `CHECK` length caps in migrations `033` and `096`), absorbing `+8` raw bytes (`+11..12` base64 chars) with zero impact.
  - Readers (`decryptKey` / `decryptKeyLegacy`): `apps/web-platform/server/byok-lease.ts`, `apps/web-platform/server/agent-runner.ts`, `apps/web-platform/server/codex-credential-provider.ts`, `apps/web-platform/server/opencode-credential-provider.ts`. Zero `"use client"` imports and zero `NEXT_PUBLIC_*` exposure.
  - Non-mock test suites importing `apps/web-platform/server/byok`: `byok.test.ts`, `byok-buffer-refactor.test.ts` (asserts `decrypted.length`, never `encrypted.length`), `server/byok-lease.test.ts`, `byok-lease-auth-mode-binding.test.ts`, `byok-lease-credential-type.test.ts`, `codex-credential-provider.test.ts`, `opencode-credential-provider.test.ts`, and opt-in live-DB `byok.integration.test.ts` (`BYOK_INTEGRATION_TEST=1`). All downstream suites round-trip `encryptKey` -> `decryptKey` without asserting unprefixed ciphertext bytes.
  - **Test-fixture catch in `apps/web-platform/test/byok.test.ts`:** The forged-header sub-test (*"Prepending SBYK v1 header onto an unprefixed v2 ciphertext fails GCM AAD verification"*) currently constructs the unprefixed v2 ciphertext by deleting `BYOK_ENVELOPE_V1` and calling `encryptKey()`. Once `encryptKey()` unconditionally writes `"SBYK"`, that sub-test MUST construct the raw unprefixed v2 ciphertext directly via `createCipheriv("aes-256-gcm", derivedKey, unprefixedIv, { authTagLength: 16 })` (fresh `randomBytes(12)`, no `setAAD`, reusing in-scope `derivedKey`, `header`, and `plaintext`), asserting `inspectByokEnvelope(unprefixedEncrypted)` is `null` before prepending `header`.
  - **Layer A Guard 3b anchor catch (`scripts/lib/encryption_posture/guards_pqc.py` `MB-P6`):** `scripts/encryption-posture-ledger.json` pins 8 verbatim anchors in comment-stripped `apps/web-platform/server/byok.ts`, including `cipher.setAAD(header)`. `encryptKey()` MUST keep `const header = BYOK_ENVELOPE_V1_ALG1_HEADER; cipher.setAAD(header);` verbatim so Layer A stays green (`python3 scripts/lint-encryption-posture.py --repo-sweep` measured `5.35s`, `0 failing checks -> PASS`).
- **Stack & framework metadata (`soleur:nextjs-react` / `soleur:typescript-node`):**
  - `apps/web-platform/package.json`: `next` `~16.4.6`, `react` `19.1.0`, `typescript` `^5.7.0`, `vitest` `^4.1.11`, `eslint` `^9.20.0`.
  - Router impact: none (pure server crypto module `apps/web-platform/server/byok.ts`, no Client Component, no new Route Handler, no Server Function, no UI).
  - `detect-ai-chat.mjs`: `AI_CHAT_SCREEN=no reason=no-ai-sdk` (`soleur:ai-elements` not applicable); `detect-mastra.sh`: `stack=none`.

### Mechanism Minimality Gate (Phase 0.6b)

- **Property List:**
  1. Every `encryptKey(plaintext, userId)` call unconditionally prepends the 8-byte `"SBYK"` v1/alg1 binary header and binds it as AES-256-GCM AAD without consulting any environment variable.
  2. Existing unprefixed v2 rows and legacy v1 rows remain transparently decryptable via `decryptKey()` and `decryptKeyLegacy()`, while `"SBYK"` rows continue to fail closed on header tampering, header stripping, invalid IV length, or legacy-v1 invocation.
  3. Zero references to the temporary expand-phase env gate (`\bBYOK_ENVELOPE_V1\b` or `isByokEnvelopeWriteEnabled`) remain in active source, tests, workflows, or `scripts/encryption-posture-ledger.json`, and Layer A (`scripts/lint-encryption-posture.py --repo-sweep`) passes with 0 failing checks.
- **Cut List:** None. Removing `isByokEnvelopeWriteEnabled()` and the unprefixed fallback branch in `encryptKey()` is pure code subtraction with zero new machinery (verified by Code Simplicity Reviewer `### Goal Verification`).

### Phase 2.7 GDPR / Compliance Gate (Advisory)

- Triggered by `brand_survival_threshold: single-user incident` (plan Phase 2.7 trigger (b); `gdpr-gate.sh` returned `gdpr-gate: path scan complete — 3 examined, 0 matched`; NOTICE freshness is 14 days, under the 30-day threshold).
- **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**
- Mandatory v1 checks evaluated against this plan:
  - `GDPR-Art-6` (lawful basis): No schema column added or altered. Pass.
  - `GDPR-Art-5e` (retention): No new PII table or retention change. Pass.
  - `GDPR-Art-17` / `GDPR-Art-17-caller` (erasure): No FK or erasure-path change; `api_keys` rows remain deleted identically regardless of `"SBYK"` prefix. Pass.
  - `GDPR-Chapter-V` (cross-border): No new vendor, SDK, or external API transfer. Pass.
  - `GDPR-Art-9` (special-category): Zero Art. 9 columns touched; zero `Critical` findings. Pass.
  - Art. 32(1)(b) note: Activating authenticated `"SBYK"` envelope headers by default strengthens integrity/crypto-agility of stored API keys without altering `docs/legal/privacy-policy.md` disclosure (*"User API keys are encrypted using AES-256-GCM before storage"*).

### Verify-the-Negative Audit (Deepen-Plan Phase 4.45)

- Confirmed all 7 code/config negative claims with file:line citations (`\bBYOK_ENVELOPE_V1\b` locality, `isByokEnvelopeWriteEnabled` locality, zero remaining env-var downgrade paths, zero client/`NEXT_PUBLIC_` imports, zero legal-doc edits, static-message errors in `byok.ts`, `authTagLength: 16` pinned on all 4 cipher/decipher sites, unbounded `text` schema + zero external decryptors).
- Caught and fixed 1 precision contradiction: `byok-lease.ts` throws `ByokLeaseError(cause="decrypt_failed")` without capturing to Sentry itself (`auth-mode-unresolved-frame.test.ts` pins this); Sentry capture occurs at the outer `agent-runner.ts` catch boundary, while `getUserServiceTokens` logs via `pino` only. Reflected in `## Observability` and `## User-Brand Impact` below.

## Open Code-Review Overlap

- `#3272` (*"review: pin authTagLength: 16 on byok.ts createDecipheriv calls (CWE-310)"*) touches `apps/web-platform/server/byok.ts`. **Disposition: Acknowledge** — all three `createDecipheriv` call sites in `apps/web-platform/server/byok.ts` (`decryptKey` SBYK branch, `decryptKey` unprefixed branch, and `decryptKeyLegacy`) already pass `{ authTagLength: 16 }` on `origin/main`; closing the stale issue belongs to backlog triage rather than widening `#14019`.

## Problem Statement / Motivation

Issue `#13772` (PR `#14016`) shipped the 8-byte `"SBYK"` v1 AAD-authenticated binary envelope header in `apps/web-platform/server/byok.ts` using a two-phase expand/contract rollout so sequential `web-1` -> `web-2` deploys and one-step rollbacks could not cause `ByokLeaseError: decrypt_failed` lockouts. With `decryptKey()`'s `"SBYK"` reader now soaked live across both `web-1` and `web-2` since `2026-12-11` (`web-platform-release.yml` runs `48902342632` through `50688048799`), newly stored BYOK keys are still being written unprefixed until the temporary `BYOK_ENVELOPE_V1` gate is removed.

## Proposed Solution

Remove the temporary `BYOK_ENVELOPE_V1` gate so `encryptKey()` unconditionally writes `"SBYK"` v1 AAD-bound envelopes, update unit tests in `apps/web-platform/test/byok.test.ts` to assert default-ON `"SBYK"` emission while preserving backward-compatible decryption tests, and update `scripts/encryption-posture-ledger.json` (`byok.encryption_envelope` `does_not_defend`) to remove the expand-phase gate clause while recording honestly that pre-existing unprefixed rows (legacy v1 and pre-`#14019` v2) remain unprefixed without SBYK AAD header authentication until re-saved, lazily migrated, or rotated.

## Files to Edit

1. `apps/web-platform/server/byok.ts` (~20 lines removed / 6 lines edited)
   - Delete the `// SOLEUR-DEBT: expand-phase BYOK_ENVELOPE_V1 env gate (#14019)...` comment and private `isByokEnvelopeWriteEnabled()` helper.
   - Simplify `encryptKey()` to unconditionally prepend `header` (`const header = BYOK_ENVELOPE_V1_ALG1_HEADER; cipher.setAAD(header);` kept verbatim for Layer A Guard 3b `MB-P6`) and delete the unprefixed fallback branch.
   - Update **both** `encryptKey()` TSDoc body prose (removing `BYOK_ENVELOPE_V1 === "1"` / expand-phase wording) **and** `@returns` (changing `(optionally prefixed with the 8-byte "SBYK" header)` to `prefixed with the 8-byte "SBYK" header`).
   - Keep `decryptKey()`, `decryptKeyLegacy()`, `inspectByokEnvelope()`, `zeroize()`, `BYOK_ENVELOPE_V1_ALG1_HEADER`, and all exported constants/types unchanged.
2. `apps/web-platform/test/byok.test.ts` (~35 lines edited)
   - Remove `origByokEnvelopeV1` and `process.env.BYOK_ENVELOPE_V1` save/delete/restore hooks in `beforeEach`/`afterEach` (preserve `origByokEncryptionKey` save/restore).
   - Consolidate the expand-phase unprefixed default test and `BYOK_ENVELOPE_V1=1` opt-in test into a single default-ON test asserting `encryptKey()` unconditionally writes the 8-byte `"SBYK"` v1/alg1 header (`magic="SBYK"`, `version=1`, `algId=1`, `reserved=0x0000`), `inspectByokEnvelope(encrypted)` returns `{ version: 1, algorithmId: 1, algorithm: "aes-256-gcm-hkdf-sha256" }`, and `decryptKey()` round-trips. Do **not** add a runtime test setting `process.env.BYOK_ENVELOPE_V1 = "0"` — AC4's static zero-reference grep proves the env var is never read.
   - Remove `process.env.BYOK_ENVELOPE_V1 = "1"` lines from the remaining `"SBYK"` tests (`decryptKeyLegacy` rejection, empty/UTF-8/4 KiB round-trips, base64 DB round-trip + `zeroize` isolation, AAD tampering/stripping).
   - Fix the forged-header sub-test (*"Prepending SBYK v1 header onto an unprefixed v2 ciphertext fails GCM AAD verification"*) to construct the raw unprefixed v2 ciphertext directly via `createCipheriv("aes-256-gcm", derivedKey, unprefixedIv, { authTagLength: 16 })` (fresh `randomBytes(12)`, no `setAAD`, reusing in-scope `derivedKey`, `header`, and `plaintext`), assert `inspectByokEnvelope(unprefixedEncrypted)` is `null`, prepend `header`, and assert `decryptKey()` throws.
   - Preserve all existing pre-envelope v2 raw HKDF decryption tests, legacy v1 `decryptKeyLegacy` tests, wire-contract AAD/IV/tag tests, and malformed/unknown `"SBYK"` header error tests.
3. `scripts/encryption-posture-ledger.json` (1 line edited)
   - Update `byok.encryption_envelope` `at_rest.does_not_defend` to the CLO-drafted string:
     `"a compromised web-platform container holding BYOK_ENCRYPTION_KEY in process memory, V8 string internment after buffer-to-string conversion for SDK calls, or single-master-key rotation without KMS envelope versioning (tracked #2612); pre-existing unprefixed rows (legacy v1 and pre-#14019 v2) remain unprefixed without SBYK AAD header authentication until re-saved, lazily migrated, or rotated"`
   - Preserve `evidence` (all 8 anchors), `defends_against`, `disclosed_as`, `live_verification`, `symmetric_key_bits: 256`, and `pqc_status: "symmetric-256-grover-safe"` unchanged.

### Research Insights

**Implementation Details (`apps/web-platform/server/byok.ts` `encryptKey` target shape):**
```typescript
export function encryptKey(
  plaintext: string,
  userId: string,
): {
  encrypted: Buffer;
  iv: Buffer;
  tag: Buffer;
} {
  const key = deriveUserKey(getEncryptionKey(), userId);
  try {
    const iv = randomBytes(IV_LENGTH);
    // CWE-310: pin authTagLength=16 (128-bit tag). Without it, an
    // attacker who can substitute the auth tag could downgrade to a
    // shorter tag (4..15 bytes) and cut forgery cost. Per #3244 review.
    const cipher = createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 });
    const header = BYOK_ENVELOPE_V1_ALG1_HEADER;
    cipher.setAAD(header);
    const encrypted = Buffer.concat([
      header,
      cipher.update(plaintext, "utf8"),
      cipher.final(),
    ]);
    const tag = cipher.getAuthTag();

    return { encrypted, iv, tag };
  } finally {
    zeroize(key);
  }
}
```

**Edge Cases:**
- `Buffer.concat([header, ...])` copies `BYOK_ENVELOPE_V1_ALG1_HEADER` into a fresh `Buffer`, preventing caller mutation of the module constant.
- Empty plaintext (`""`) produces an exact 8-byte `encrypted` buffer (`BYOK_ENVELOPE_HEADER_LENGTH`) with a valid 16-byte GCM auth tag authenticating the header AAD.

## Files to Create

None.

## Technical Considerations

- **Architecture & NFR impacts (`nfr-register.md` NFR-027):** Executes Phase 2 of `ADR-343` / `#13772` CTO `T1-r` on the existing `ADR-004` application-layer BYOK envelope (`AES-256-GCM` + `HKDF-SHA256`). Zero DB schema migration, zero RPC changes, zero new dependencies, zero API shape changes (`encryptKey` continues returning `{ encrypted, iv, tag }`).
- **Performance:** Prepending a pre-allocated immutable 8-byte `BYOK_ENVELOPE_V1_ALG1_HEADER` buffer and binding 8 bytes of GCM AAD adds negligible (<1 µs) CPU overhead on key-save/v1-migration paths only (never hot-path).
- **Security & Attack Surface Enumeration:**
  - *Write paths calling `encryptKey`:* `apps/web-platform/app/api/keys/route.ts` (OAuth setup-token + API key save), `apps/web-platform/app/api/services/route.ts` (connected third-party tokens), `apps/web-platform/server/agent-runner.ts` (lazy v1 -> v2 migration via `migrate_api_key_to_v2`). All three pass `encrypted.toString("base64")` to `api_keys.encrypted_key` (`text`) and benefit automatically from default-ON `"SBYK"` AAD authentication.
  - *Read paths calling `decryptKey` / `decryptKeyLegacy`:* `apps/web-platform/server/byok-lease.ts`, `apps/web-platform/server/agent-runner.ts`, `apps/web-platform/server/codex-credential-provider.ts`, `apps/web-platform/server/opencode-credential-provider.ts`. All read through `decryptKey()` (which handles both `"SBYK"` and unprefixed v2) or `decryptKeyLegacy()` (which fails closed on `"SBYK"`).
  - *Bypass / downgrade check:* Removing `isByokEnvelopeWriteEnabled()` eliminates any env-var downgrade path back to unprefixed writes. `decryptKey()` remains fail-closed on malformed/unknown `"SBYK"` headers, tampered AAD bytes, stripped headers, and non-12-byte IVs.
  - *Pre-existing rows:* Existing unprefixed rows (legacy v1 and pre-`#14019` v2) are not backfilled and continue decrypting via `decryptKeyLegacy()` / `decryptKey()`'s unprefixed path until re-saved, lazily migrated, or rotated; this residual is stated explicitly in `scripts/encryption-posture-ledger.json` `does_not_defend`.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - **Hosted Claude chat (`byok-lease.ts`):** Saving a new Anthropic API key or OAuth setup token (`app/api/keys/route.ts`) writes ciphertext that fails `decryptKey()`, locking the user out with `"Authentication unavailable; retry shortly"` (`ByokLeaseError: decrypt_failed`); lazy v1->v2 migration (`agent-runner.ts`) returns plaintext on the migrating turn and locks out the user on the *next* turn.
  - **Codex & OpenCode runs (`codex-credential-provider.ts`, `opencode-credential-provider.ts`):** Direct `decryptKey()` failures throw `codex_credentials_invalid` (`"Codex API key could not be decrypted"`) or `opencode_credentials_invalid` (`"OpenCode BYOK credential could not be decrypted"`), blocking agent execution.
  - **Connected third-party integrations (`app/api/services/route.ts` / `agent-runner.ts` `getUserServiceTokens`):** A broken write fails `decryptKey()` and is caught with `log.error` only, silently omitting that integration token from `buildAgentEnv` and causing silent tool auth failures.
- **If this leaks, the user's credentials are exposed via:** Malformed `"SBYK"` header or AAD-verification error paths interpolating raw ciphertext/plaintext or `BYOK_ENCRYPTION_KEY` into server logs or Sentry events, or a regression weakening `authTagLength: 16` / AAD binding on `encryptKey()` / `decryptKey()`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Inherited from Epic `#13780` and `#13772` (`USER_BRAND_CRITICAL=true`) because `apps/web-platform/server/byok.ts` is the sole cryptographic boundary protecting every hosted user's stored third-party API keys; a single broken write or secret leak directly harms an individual user and breaks brand trust.
- **Plan-time & review-time gates:** `requires_cpo_signoff: true` (CPO sign-off obtained below as **`APPROVED`**, confirming `#13772` CPO Condition 1 is discharged); `soleur:engineering:review:user-impact-reviewer` and `soleur:engineering:review:security-sentinel` will run at `soleur:review` time.

## Observability

```yaml
liveness_signal:
  what: "Layer A encryption-posture CI gate verifying byok.encryption_envelope anchors and ledger integrity, plus production web-platform /health and verify-peer-deploy checks on web-1 and web-2"
  cadence: "per-PR (CI required check encryption-posture) and per-release (web-platform-release.yml deploy + verify-peer-deploy)"
  alert_target: "GitHub PR required check failure (encryption-posture) + Sentry web-platform error alerts (agent-runner / api-keys / services) + Better Stack uptime monitor"
  configured_in: "scripts/lint-encryption-posture.py, scripts/encryption-posture-ledger.json (byok.encryption_envelope), and .github/workflows/web-platform-release.yml"

error_reporting:
  destination: "Sentry web-platform (jikigai-eu) via SENTRY_DSN (outer agent-runner catch boundary for ByokLeaseError; feature=api-keys op=store-oauth; feature=services)"
  fail_loud: "byok.ts throws static-message Error on malformed/unsupported SBYK header, invalid IV length, or GCM AAD/tag failure without interpolating secret bytes; byok-lease.ts wraps as ByokLeaseError(cause=decrypt_failed, 'Authentication unavailable; retry shortly') which agent-runner.ts captures to Sentry; codex/opencode providers throw typed *_credentials_invalid errors; getUserServiceTokens logs via pino log.error"

failure_modes:
  - mode: "Malformed, tampered, or AAD-mismatched SBYK envelope fails decryption on web-1 or web-2"
    detection: "apps/web-platform/server/byok.ts inspectByokEnvelope / decipher.setAAD throws synchronously; byok-lease.ts wraps as ByokLeaseError(decrypt_failed) and agent-runner.ts captures to Sentry (codex/opencode throw *_credentials_invalid; getUserServiceTokens emits pino log.error)"
    alert_route: "Sentry web-platform error alert (agent-runner) + Better Stack Logs (source 2457081)"
  - mode: "Refactor drops or comments out a required BYOK encryption/AAD anchor in apps/web-platform/server/byok.ts"
    detection: "Layer A Guard 3b (scripts/lib/encryption_posture/guards_pqc.py MB-P6) fails encryption-posture required check"
    alert_route: "GitHub PR required check failure blocking merge"

logs:
  where: "web-platform container stdout/stderr shipped via Vector to Better Stack Logs (source 2457081); Sentry web-platform error stream"
  retention: "Better Stack Logs 30 days; Sentry events 90 days"

discoverability_test:
  command: "python3 scripts/lint-encryption-posture.py --repo-sweep"
  expected_output: "PASS"
```

## Encryption Posture

```yaml
at_rest:
  - store: byok.encryption_envelope
    mechanism: "app-layer-envelope:aes-256-gcm-hkdf-sha256"
    evidence: "apps/web-platform/server/byok.ts:const ALGORITHM = \"aes-256-gcm\" && hkdfSync(\"sha256\", && createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 }) && BYOK_ENVELOPE_MAGIC && cipher.setAAD(header) && decipher.setAAD(header) && inspectByokEnvelope(encrypted) && hasByokEnvelopeMagic(encrypted)"
    defends_against: "a Supabase database dump or SQL read without the Doppler-held 256-bit BYOK_ENCRYPTION_KEY, plus header tampering or algorithm confusion on SBYK-versioned rows; AES-256-GCM + HKDF-SHA256 provides ~128-bit post-quantum symmetric security under Grover"
    does_not_defend: "a compromised web-platform container holding BYOK_ENCRYPTION_KEY in process memory, V8 string internment after buffer-to-string conversion for SDK calls, or single-master-key rotation without KMS envelope versioning (tracked #2612); pre-existing unprefixed rows (legacy v1 and pre-#14019 v2) remain unprefixed without SBYK AAD header authentication until re-saved, lazily migrated, or rotated"
    disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage"
    live_verification: "unavailable:code-verified app-layer envelope; master-key KMS envelope tracked #2612"
in_transit:
  - connection: "web-platform server -> Supabase Postgres/PostgREST (existing; no new connection introduced)"
    enforced_at: "apps/web-platform/lib/supabase/client.ts, apps/web-platform/lib/supabase/server.ts, apps/web-platform/lib/supabase/service.ts, apps/web-platform/lib/supabase/tenant.ts"
    tls: "https (Supabase REST) / TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a leaked anon/service key; TLS protects the channel, not the credential"
    disclosed_as: "not-publicly-claimed"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR is required. This plan executes Phase 2 of the expand/contract rollout already governed by `ADR-343` (`accepted`) and `ADR-004` (`active`), discharging CTO ruling `T1-r` and CPO Condition 1 recorded in `#13772`.

### C4 views

No C4 model edit is required (verified by reading `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` and running `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13, Failed: 0, ALL TESTS PASSED`):
- **External human actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — no new actor or access-relationship change.
- **External systems / vendors checked:** `anthropic`, `github`, `cloudflare`, `doppler`, `sentry`, `betterstack` — no new external integration or vendor edge.
- **Containers / data stores checked:** `platform.webapp.api`, `platform.infra.supabase`, `platform.engine.claude`, `platform.engine.opencodeEngine` — all already modeled; no new container, store, or network edge.
- **Embedded count parity:** `c4-count-parity.test.sh` passed 13/13 checks, and `#14019` changes none of those counts.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14019] Remove the `isByokEnvelopeWriteEnabled()` (`BYOK_ENVELOPE_V1`) env gate in `apps/web-platform/server/byok.ts` so `encryptKey()` always writes `\"SBYK\"` v1 AAD-bound envelopes." | Files to Edit #1 (`apps/web-platform/server/byok.ts`) / AC1 | mapped |
| 2 | "[issue #14019] Update `apps/web-platform/test/byok.test.ts` to assert `\"SBYK\"` output by default while keeping pre-envelope v2 and legacy v1 decryption regression tests." | Files to Edit #2 (`apps/web-platform/test/byok.test.ts`) / AC2 | mapped |
| 3 | "[issue #14019] Update `scripts/encryption-posture-ledger.json` `byok.encryption_envelope` `does_not_defend` to remove the expand-phase gate note." | Files to Edit #3 (`scripts/encryption-posture-ledger.json`) / AC3 | mapped |
| 4 | "[brief] grep repo-wide for BYOK_ENVELOPE_V1 and isByokEnvelopeWriteEnabled to catch any other references such as .env.example or tests" | Research Insights sweep + AC4 zero-reference verification grep | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/byok.ts` (remove `isByokEnvelopeWriteEnabled` + `BYOK_ENVELOPE_V1` gate; unconditional SBYK write) | ask 1 ("Remove the `isByokEnvelopeWriteEnabled()` (`BYOK_ENVELOPE_V1`) env gate in `apps/web-platform/server/byok.ts` so `encryptKey()` always writes `\"SBYK\"` v1 AAD-bound envelopes.") | asked |
| `apps/web-platform/test/byok.test.ts` (assert SBYK default, fix forged-header unprefixed fixture, preserve v2/v1 regression tests) | ask 2 ("Update `apps/web-platform/test/byok.test.ts` to assert `\"SBYK\"` output by default while keeping pre-envelope v2 and legacy v1 decryption regression tests.") | asked |
| `scripts/encryption-posture-ledger.json` (`byok.encryption_envelope` `does_not_defend` update) | ask 3 ("Update `scripts/encryption-posture-ledger.json` `byok.encryption_envelope` `does_not_defend` to remove the expand-phase gate note.") | asked |
| Repo-wide zero-reference verification grep (`\bBYOK_ENVELOPE_V1\b`, `isByokEnvelopeWriteEnabled`) | ask 4 ("grep repo-wide for BYOK_ENVELOPE_V1 and isByokEnvelopeWriteEnabled to catch any other references such as .env.example or tests") | asked |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `scripts`
- Planned files: 3 | Estimated changed lines: ~55
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (2 subsystem roots < 4, 3 files <= 25, ~55 lines <= 800).

## Acceptance Criteria

- [ ] **AC1 (Unconditional `"SBYK"` writer):** `apps/web-platform/server/byok.ts` removes `isByokEnvelopeWriteEnabled()`, the `// SOLEUR-DEBT:` gate comment, and the unprefixed fallback branch so `encryptKey()` unconditionally prepends `const header = BYOK_ENVELOPE_V1_ALG1_HEADER` and binds `cipher.setAAD(header)` before `cipher.update()`, updates both the `encryptKey()` TSDoc body and `@returns` tag (removing `optionally`), and preserves `{ encrypted, iv, tag }`, `authTagLength: 16`, `zeroize(key)`, and all 8 `byok.encryption_envelope` Layer A Guard 3b anchors (`const ALGORITHM = "aes-256-gcm"`, `hkdfSync("sha256",`, `createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 })`, `BYOK_ENVELOPE_MAGIC`, `cipher.setAAD(header)`, `decipher.setAAD(header)`, `inspectByokEnvelope(encrypted)`, `hasByokEnvelopeMagic(encrypted)`).
- [ ] **AC2 (Default-ON `"SBYK"` unit tests + backward-compat regressions):** `apps/web-platform/test/byok.test.ts` removes all `origByokEnvelopeV1` and `BYOK_ENVELOPE_V1` hooks/toggles (without adding a dead-flag `"0"` runtime test), asserts that `encryptKey()` produces an 8-byte `"SBYK"` v1/alg1 AAD-bound envelope by default, constructs the forged-header test's unprefixed v2 ciphertext directly via `createCipheriv` (verifying `inspectByokEnvelope(unprefixedEncrypted) === null` before prepending `header`), and keeps all pre-envelope v2 HKDF decryption, legacy v1 `decryptKeyLegacy`, AAD tampering/stripping, IV-length, truncated-tag, `zeroize`, and malformed-header static-error tests green.
- [ ] **AC3 (Ledger & legal boundary):** `scripts/encryption-posture-ledger.json` (`byok.encryption_envelope` `at_rest.does_not_defend`) removes the expand-phase gate clause (`BYOK_ENVELOPE_V1=1` / `expand/contract rollout, #13772; default-ON activation tracked #14019`) and records that pre-existing unprefixed rows (`legacy v1` and `pre-#14019 v2`) remain unprefixed without SBYK AAD header authentication until re-saved, lazily migrated, or rotated; keeps `pqc_status: "symmetric-256-grover-safe"`, `symmetric_key_bits: 256`, and `disclosed_as` unchanged; makes ZERO edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/art30-reverification-triggers.yml`; and passes `python3 scripts/lint-encryption-posture.py --repo-sweep` (`PASS`).
- [ ] **AC4 (Zero stale gate references):** `git grep -nE '\bBYOK_ENVELOPE_V1\b|isByokEnvelopeWriteEnabled' -- . ':!**/archive/**' ':!knowledge-base/project/plans/*' ':!knowledge-base/project/specs/*'` returns 0 matches (word boundary preserves `BYOK_ENVELOPE_V1_ALG1_HEADER` in `apps/web-platform/server/byok.ts`; covers `apps/`, `scripts/`, `plugins/`, `docs/`, `.github/`, root files, and active `knowledge-base/legal/` + `knowledge-base/engineering/`).
- [ ] **AC5 (Typecheck, lint & consumer test suites):** `cd apps/web-platform && ./node_modules/.bin/next typegen && ./node_modules/.bin/tsc --noEmit && ./node_modules/.bin/eslint server/byok.ts test/byok.test.ts && ./node_modules/.bin/vitest run test/byok.test.ts test/byok-buffer-refactor.test.ts test/server/byok-lease.test.ts test/byok-lease-auth-mode-binding.test.ts test/byok-lease-credential-type.test.ts test/codex-credential-provider.test.ts test/opencode-credential-provider.test.ts` exits 0 with 100% pass rate (note: `test/byok.integration.test.ts` is opt-in via `BYOK_INTEGRATION_TEST=1` against live dev Supabase and already round-trips without ciphertext-length assertions).

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled by CTO agent, 2026-12-21 (`T1-soak` in `knowledge-base/project/specs/feat-one-shot-14019-byok-sbyk-default/decision-challenges.md`): `#13772` CTO ruling `T1-r` is cleanly discharged by >9 days of green multi-host releases (`48902342632` on `2026-12-11` through `50688048799` on `2026-12-20`, both `deploy: success` and `verify-peer-deploy: success`, ancestry verified). Zero open technical forks; pure code subtraction across 3 files with zero DB/RPC/env-config spillover. Recommended widening AC4 grep scope, removing `"optionally"` in `@returns` TSDoc, and noting the `2026-12-11` rollback horizon — all applied.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Confirmed `CLEAR` — `#13772` CLO ruling `T3-legal`, `ADR-343` C1–C6, PA-8 isolation, and `docs/legal/privacy-policy.md` (`User API keys are encrypted using AES-256-GCM before storage`) remain intact with ZERO edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/art30-reverification-triggers.yml`. Drafted precision wording for `byok.encryption_envelope` `does_not_defend` naming both unprefixed vintages (`legacy v1` and `pre-#14019 v2`) lacking SBYK AAD header authentication until re-saved, lazily migrated, or rotated — applied verbatim.

### Product (CPO)

**Status:** reviewed
**Assessment:** Plan-time CPO sign-off (required per `brand_survival_threshold: single-user incident`): **`APPROVED`** (unconditional; Product/UX Gate Tier: **NONE** — zero UI, component, route, API-shape, or DB-schema changes). Confirmed `#13772` CPO Condition 1 is fully discharged by verified live multi-host soak (`48902342632`..`50688048799`), zero user key re-entry is required, and both implementation traps (forged-header test fixture + Layer A Guard 3b `cipher.setAAD(header)` anchor) are explicitly covered in ACs.

## Test Scenarios

- **`[unit]` Default-ON `"SBYK"` write & round-trip (`apps/web-platform/test/byok.test.ts`):** Given no `BYOK_ENVELOPE_V1` env var is set, when `encryptKey(plaintext, TEST_USER_A)` runs, then `encrypted.subarray(0, 4).toString("ascii") === "SBYK"`, bytes `4..7` equal `0x01 0x01 0x00 0x00`, `inspectByokEnvelope(encrypted)` returns `{ version: 1, algorithmId: 1, algorithm: "aes-256-gcm-hkdf-sha256" }`, and `decryptKey(encrypted, iv, tag, TEST_USER_A)` returns `Buffer` matching `plaintext`.
- **`[unit]` Property round-trip across payload shapes (`apps/web-platform/test/byok.test.ts`):** For `""` (`encrypted.length === 8`), `"x"`, multi-byte UTF-8, and 4 KiB plaintexts across `TEST_USER_A` / `TEST_USER_B`, default `encryptKey()` emits `"SBYK"`, round-trips via `decryptKey()` for the same user, and throws for a different user.
- **`[unit]` Pre-envelope v2 & legacy v1 decryption regression (`apps/web-platform/test/byok.test.ts`):** Given raw unprefixed v2 HKDF ciphertext constructed directly with `createCipheriv` (no `setAAD`), `inspectByokEnvelope` returns `null` and `decryptKey` returns the exact plaintext; given raw legacy v1 master-key ciphertext, `decryptKeyLegacy` returns the exact plaintext; given a default `"SBYK"` envelope, `decryptKeyLegacy` throws `"BYOK versioned envelope cannot be decrypted with legacy v1 key"`.
- **`[unit]` Forged header prepended to raw v2 ciphertext (`apps/web-platform/test/byok.test.ts`):** Given a raw unprefixed v2 ciphertext constructed directly via `createCipheriv` (`inspectByokEnvelope === null`), when the 8-byte `"SBYK"` v1 header is prepended, then `decryptKey` throws due to GCM AAD mismatch.
- **`[unit]` Header AAD tampering, stripping, invalid IV, truncated tag, and static errors (`apps/web-platform/test/byok.test.ts`):** Flipping any bit in bytes `0..7`, stripping the 8-byte header, supplying a 16-byte IV, truncating `tag` to 12 bytes, or supplying malformed/unknown `"SBYK"` headers throws exact static errors without leaking ciphertext or key bytes.
- **`[unit]` Downstream consumer regression (`byok-buffer-refactor`, `byok-lease`, `codex-credential-provider`, `opencode-credential-provider`):** All 6 downstream consumer test suites that call `encryptKey()` -> base64 -> `decryptKey()` pass with zero modification once `encryptKey()` emits `"SBYK"` by default.
- **`[integration]` Layer A encryption-posture sweep (`scripts/lint-encryption-posture.py --repo-sweep`):** Running `python3 scripts/lint-encryption-posture.py --repo-sweep` validates `byok.encryption_envelope` JSON schema, all 8 comment-stripped anchors in `apps/web-platform/server/byok.ts`, and legal anchor parity, outputting `PASS`.

## Dependencies & Risks

| Risk | Likelihood | Mitigation |
|---|---|---|
| Rollback on `web-1` or `web-2` cannot read `"SBYK"` rows written after `#14019` | Negligible | Verified live: `"SBYK"` reader landed in PR `#14016` (`1c9073ccb9`) and deployed green with `verify-peer-deploy` in run `48902342632` (`2026-12-11`) through `50688048799` (`2026-12-20`). Normal `ci-deploy.sh` 1-step rollback and multi-step rollbacks back to `2026-12-11` are all safe; only a manual rollback predating `2026-12-11` lacks the `"SBYK"` reader. |
| Refactoring `encryptKey()` breaks Layer A Guard 3b literal anchor `cipher.setAAD(header)` | Medium if inlined | Keep `const header = BYOK_ENVELOPE_V1_ALG1_HEADER; cipher.setAAD(header);` verbatim and verify via `python3 scripts/lint-encryption-posture.py --repo-sweep`. |
| Forged-header test silently tests double-prefixed `"SBYK"` instead of unprefixed v2 | High if only removing env delete | Construct the unprefixed v2 ciphertext directly via `createCipheriv` (no `setAAD`, reusing in-scope `derivedKey`/`header`/`plaintext` + fresh 12-byte IV) and assert `inspectByokEnvelope(unprefixedEncrypted) === null` before prepending `header`. |
| Unintended legal-doc or ledger overclaim edit | Low | Zero edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/art30-reverification-triggers.yml`; `byok.encryption_envelope` `disclosed_as` and `pqc_status` stay unchanged per CLO `T3-legal` and `ADR-343`. |

## References & Research

- Issue `#14019` (follow-up to `#13772` / PR `#14016`, parent Epic `#13780`)
- `ADR-004`: `knowledge-base/engineering/architecture/decisions/ADR-004-byok-encryption-model.md`
- `ADR-343`: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`
- Prior rulings: `knowledge-base/project/specs/archive/20261211-233005-feat-one-shot-13772-pqc-keyward-luks-byok/decision-challenges.md` (`T1`, `T1-r`, `T3-legal`, `T4`, `P1`)
- Current branch rulings: `knowledge-base/project/specs/feat-one-shot-14019-byok-sbyk-default/decision-challenges.md`
- Prior plan: `knowledge-base/project/plans/archive/20261211-233005-2026-12-11-feat-pqc-keyward-luks-byok-plan.md`
- Code & ledger: `apps/web-platform/server/byok.ts`, `apps/web-platform/test/byok.test.ts`, `scripts/encryption-posture-ledger.json`, `scripts/lib/encryption_posture/guards_pqc.py`
