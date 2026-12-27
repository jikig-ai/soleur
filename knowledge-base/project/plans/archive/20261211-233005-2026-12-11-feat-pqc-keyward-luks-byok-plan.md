---
title: "feat(pqc): verify Keyward ML-KEM recovery escrow, pin LUKS2 AES-256-XTS, and add BYOK envelope versioning"
type: feat
date: 2026-12-11
slug: feat-pqc-keyward-luks-byok
branch: feat-one-shot-13772-pqc-keyward-luks-byok
issue: 13772
closes: 13772
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): verify Keyward ML-KEM recovery escrow, pin LUKS2 AES-256-XTS, and add BYOK envelope versioning

## Enhancement Summary

**Deepened on:** 2026-12-11
**Sections enhanced:** Technical Approach (BYOK wire contract, Guard 4 bypass hardening, live LUKS probe ordering & scrubbing), Implementation Phases, Files to Edit, User-Brand Impact, Encryption Posture, Guard Contract (`Guard 4 — ci/luks-verify issue lifecycle`), Acceptance Criteria, Test Scenarios, Risks & Mitigations.
**Review & Audit Lenses Applied:** CTO (`T1`/`T1-r`/`T2`/`T2-r`/`T3`/`T4`), CLO (`T3-legal` + legal-alarm guardrail), CPO (`APPROVED WITH CONDITIONS`), SpecFlow Analyzer, Scoped Advisor Consult, TypeScript & Security Sentinel, Architecture & Simplicity Reviewer, Verify-the-Negative (§4.45) & User-Impact Auditor, Sharp Edges (`plan-sharp-edges.md`).

### Key Improvements from Plan Review & Deepening
1. **Closed Guard 3b `MIN_ANCHOR_LEN = 8` blocker (`constants.py:133`):** Replaced 7-character `"setAAD("` anchor with dual anchors `cipher.setAAD(header)` (21 chars) and `decipher.setAAD(header)` (23 chars) in `byok.encryption_envelope` `at_rest.evidence`, clearing the CI lint floor and proving AAD binding on both encrypt and decrypt paths.
2. **Eliminated P1-masks-P0 ordering hazard in `luks-monitor.sh`:** Capture `cryptsetup status` once and export scrubbed `WL_CIPHER`/`WL_KEYSIZE` at Step 2 (so all earlier failure logs/Sentry events carry cipher tags), but fire `emit_and_die cipher_unreadable` / `cipher_weak` at **Step 6b** (after Steps 3–5b P0 `drift` and Step 6 P0 `workspace_count_shortfall`, immediately before heartbeat push), using EOF-draining `awk` and unscrubbed fail-closed comparison.
3. **Hardened Guard 4 (`luks_cipher.py`) against 3 parser bypasses & fixture double-count:** Added mandatory `f_errs` suppression inside `MB-P7b` (preventing `g4-tricky-weak:3595` double-counting) and closed `--` before `luksFormat`, value-taking `long_arg_opts` masking fake flags, and YAML mapping-key / indented block scalars (`content: >-`).
4. **Hardened `workspaces-luks-verify.yml` + test suite parity:** Added `### Guard 4 — ci/luks-verify issue lifecycle` transition table (`plan-sharp-edges.md`), tightened the positive-control regex (`[^()]* cipher=aes-xts-plain64 keysize=512 [^()]*\)$`), updated both `case "$class"` blocks (`:774` + `:851`) avoiding any literal `"Article 32 claim is FALSE"` substring in `posture`, updated `READYZ_OK`/`READYZ_OK_13702`, enforced Section `(M)` classifier disjointness, protected Guard 3 mutation 11 (`p_ok` 5-key invariant), shared one `cipher_ok` jq helper in `web2-luks-rows.sh`, and added companion suites (`workspaces-luks-freeze.test.sh`, `fresh-boot-parity.test.sh`, `vector-pii-scrub.test.sh`, `web2-luks-live-6931.test.sh`).
5. **Hardened `byok.ts` TypeScript & cryptographic ergonomics:** Exported immutable `BYOK_ENVELOPE_MAGIC = "SBYK" as const` (keeping `Buffer` bytes module-private), zero-initialized `Buffer.alloc(8)`, `Object.hasOwn` type predicate + exhaustive `switch`, `iv.length === 12` v1 check, empty-plaintext 8-byte envelope boundary, and private dynamic `process.env.BYOK_ENVELOPE_V1 === "1"` check.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Overview

Wave 1.5 of Epic `#13780` (`ADR-343`) executes the three at-rest and key-wrapping cryptographic hardening workstreams scoped in `#13772` (and its 2026-12-08 coordination note) without churning already Grover-safe 256-bit symmetric primitives, reformatting live LUKS volumes, breaking existing BYOK encrypted rows, or making premature public PQC claims:

1. **Keyward PQ-hybrid recovery escrow verification (no redundant code churn):** Verify merged PR `#13760` (`age1pq1...` hybrid ML-KEM-768+X25519 recipient enforcement, 4 KiB `maxAgeRBytes` / 8 KiB `maxBodyBytes` limits, and test coverage in `apps/keyward/`) and slice B-1a (`#13884`) against `scripts/encryption-posture-ledger.json`, removing stale `#13772` references from `keyward.age_recovery_escrow` while preserving `#13762` / `#13889` / `#13890` boundaries.
2. **Explicit LUKS2 AES-256-XTS cipher pinning, Layer A Guard 4 enforcement, and live `cryptsetup status` verification:**
   - Pin `--cipher aes-xts-plain64 --key-size 512` immediately after `--type luks2` across all five production `cryptsetup luksFormat` sites (`workspaces-cutover.sh`, `workspaces-luks-provision.sh`, `cloud-init-git-data.yml`, `cloud-init-inngest.yml`, `cloud-init-registry.yml`).
   - Upgrade Layer A Guard 4 (`scripts/lib/encryption_posture/luks_cipher.py:check_luks_cipher_flags`) from weak-flag rejection (`MB-P7`) to unconditional mandatory `--cipher aes-xts-plain64` + `--key-size 512` pinning (`MB-P7b`) per `ADR-343`.
   - Extend `apps/web-platform/infra/luks-monitor.sh`, `apps/web-platform/infra/workspaces-luks-emit.sh`, `.github/workflows/workspaces-luks-verify.yml`, `scripts/lib/web2-luks-rows.sh`, and `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` to verify active cipher (`aes-xts-plain64`) and keysize (`512`) on live `/dev/mapper/workspaces` volumes via `cryptsetup status`, routing parse failures to `unavailable` (`cipher_unreadable`) and cipher-floor regressions to a dedicated non-legal-falsification `posture` class (`cipher_weak`) so published GDPR Art. 32 counsel-trigger (3) escalations never false-fire.
3. **BYOK envelope versioning (crypto-agility, zero breaking changes, rollback-safe expand/contract):** Add a fixed 8-byte AAD-authenticated binary envelope header (`"SBYK"` + version `0x01` + algId `0x01` + reserved `0x0000`) inside `apps/web-platform/server/byok.ts`, shipping the `"SBYK"` reader unconditionally in `decryptKey()` (with fail-closed header validation and fail-closed rejection of `"SBYK"` in `decryptKeyLegacy()`) and gating `"SBYK"` writing in `encryptKey()` behind `process.env.BYOK_ENVELOPE_V1 === "1"` (default OFF for one full `web-1` -> `web-2` release cycle per CTO ruling `T1-r` and CPO Condition 1), with Guard 3b code-anchor pins in `scripts/encryption-posture-ledger.json` and zero DB migration.

## Research Insights

### Premise Validation (Phase 0.6)

- **Blocker `#13767`:** Verified `CLOSED` via `gh issue view 13767` (closed by merged PR `#13766` on `2026-12-09T02:13:35Z`). `ADR-343`, the extended `scripts/encryption-posture-ledger.schema.json`, `scripts/encryption-posture-ledger.json`, and modularized `scripts/lib/encryption_posture/` (`luks_cipher.py`, `guards_pqc.py`, `guards_providers.py`) are live on `origin/main` (`python3 scripts/lint-encryption-posture.py --repo-sweep` passes: `26 stores, 26 connections, 0 unledgered, 0 failing checks -> PASS`).
- **Collision pre-check (`collision-precheck.sh 13772`):** Returned only this branch's own empty WIP draft PR `#14016` (`headRefName: feat-one-shot-13772-pqc-keyward-luks-byok`, `files: []`). Zero foreign PRs or concurrent runs.
- **Keyward PR `#13760` (`MERGED` `2026-12-08T21:44:20Z`) and slice B-1a PR `#13884` (`MERGED`):** Verified directly in the worktree (`apps/keyward/bin/keyward-admin.ts` `AGE_RECIPIENT_RE = /^age1pq1[02-9ac-hj-np-z]{1952}$/`, `KEYGEN_AGE_ARGS = ["-pq"]`; `apps/keyward/worker/src/config.js` `maxBodyBytes: 8192`, `maxAgeRBytes: 4096`; `apps/keyward/worker/src/label-do.js` `age_r` validation/storage/deletion; `apps/keyward/worker/test/{admin-cli,label-do}.test.js`; `apps/keyward/host/recipient.go` `filippo.io/age` v1.4.0). Zero unaddressed act-1 `age1pq1` gaps remain outside open sibling issues `#13762`, `#13889` (B-1b), and `#13890` (B-2).
- **LUKS2 production `luksFormat` sites (5 exact non-test sites under `apps/*/infra/`):** All 5 currently omit `--cipher` and `--key-size` (`cloud-init-git-data.yml`, `cloud-init-inngest.yml`, `cloud-init-registry.yml`, `workspaces-cutover.sh`, `workspaces-luks-provision.sh`). Measured user-data budget headroom: `git-data` 1,700 B (`31068 / 32768 B`), `inngest` 524 B (floor 384 B; ~140 B usable margin — add zero comment lines when editing), `registry` 11,216 B — all easily absorb `--cipher aes-xts-plain64 --key-size 512` (~38 B raw / ~15–20 B gzipped).
- **BYOK (`apps/web-platform/server/byok.ts`):** Verified `AES-256-GCM` + `HKDF-SHA256` + `authTagLength: 16` (`#3272` already fixed at all 3 `createCipheriv`/`createDecipheriv` sites). No envelope header/version contract exists yet. All 5 production callers (`app/api/keys/route.ts`, `app/api/services/route.ts`, `server/agent-runner.ts`, `server/byok-lease.ts`, `server/codex-credential-provider.ts`) treat `encrypted` as an opaque `Buffer` base64-encoded into `api_keys.encrypted_key`; zero production or test files assert `encrypted.length` or inspect raw ciphertext bytes.
- **ADR corpus check:** Verified `ADR-343`, `ADR-004`, `ADR-119`, `ADR-140`, `ADR-141`, `ADR-142`, `ADR-263`, and `ADR-341`. `ADR-343` explicitly schedules unconditional mandatory LUKS flag pinning for `#13772` and rejects certifying unmeasured live volumes or bumping `schema_version` to `2`.
- **Framework versions (`apps/web-platform/package.json`):** `next: ~16.4.6`, `react: ^19.1.0`. Touching `apps/web-platform/server/byok.ts` only (no App Router pages, no Client Components, no Server Functions, no routes modified).

### Property List & Cut List (Phase 0.6b Mechanism Minimality Gate)

**Property List (discrete observable outcomes required by `#13772` + coordination note + ADR-343):**
1. Keyward act-1 `age1pq1...` ML-KEM-768+X25519 recovery escrow coverage is verified against `scripts/encryption-posture-ledger.json` with accurate slice B issue attribution (`#13762`/`#13889`/`#13890`).
2. Every future LUKS2 volume formatted by Soleur's 5 production `cryptsetup luksFormat` sites explicitly pins `--cipher aes-xts-plain64 --key-size 512` (256-bit effective XTS key, Grover-safe), and CI Layer A fails closed if any non-test `apps/*/infra/` `luksFormat` omits either flag.
3. Live `/dev/mapper/workspaces` verification (`luks-monitor.sh` + `workspaces-luks-verify.yml`) inspects active `cipher:` and `keysize:` from `cryptsetup status`, emits non-PII `cipher=`/`keysize=` telemetry, routes parse faults to `unavailable` (`cipher_unreadable`) and cipher-floor regressions to a dedicated non-legal-falsification `posture` class (`cipher_weak`) without breaking `web2_marker` or reformatting live volumes.
4. `apps/web-platform/server/byok.ts` provides an authenticated, self-describing version/algorithm envelope contract (`"SBYK"` binary header bound as AES-GCM AAD) with 100% backward compatibility for existing `key_version = 1` (`decryptKeyLegacy`) and unprefixed `key_version = 2` (`decryptKey`) rows, zero DB migration, and rollback safety across sequential `web-1` -> `web-2` deploys.
5. `scripts/encryption-posture-ledger.json` reflects verified static anchors without prematurely claiming unmeasured live LUKS cipher state or publishing public PQC claims (`disclosed_as: "not-publicly-claimed"` / unchanged legal docs).

**Cut List (mechanisms cut before design/implementation because already covered or rejected):**
- Re-implementing Keyward `AGE_RECIPIENT_RE`, `keygen -pq`, `LIMITS.maxAgeRBytes = 4096`, `maxBodyBytes = 8192`, and worker tests -> Property 1 -> **Already covered on `origin/main` by merged PR `#13760`** (`apps/keyward/bin/keyward-admin.ts`, `apps/keyward/worker/src/{config,label-do}.js`, `apps/keyward/worker/test/{admin-cli,label-do}.test.js`).
- Adding `authTagLength: 16` to `byok.ts` (`#3272`) -> BYOK tag-truncation defense -> **Already covered on `origin/main`** at `apps/web-platform/server/byok.ts` (`encryptKey`, `decryptKey`, `decryptKeyLegacy`).
- Adding a new `encryption_algorithm` DB column / `key_version = 3` Postgres migration or Flagsmith runtime flag for BYOK -> Property 4 -> **Cut per CTO `T1` / `T1-r`**: fixed 8-byte AAD-bound binary header inside `encrypted: Buffer` + synchronous `BYOK_ENVELOPE_V1` env gate achieves authenticated crypto-agility and rollback safety with zero DB/RPC/caller churn.
- Adding a separate `scripts/lint-luks-cipher.py` script or new CI job -> Property 2 -> **Cut per `ADR-343`**: extending existing Guard 4 (`scripts/lib/encryption_posture/luks_cipher.py`) rides the already-armed `encryption-posture` required check with zero parser duplication.

### Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality (`origin/main`) | Plan Response |
|---|---|---|
| Issue `#13772` body: "`keyward-admin.ts` (`AGE_RECIPIENT_RE = ^age1[0-9a-z]{58}$`) actively rejects post-quantum `age1pq1...` recipients" | **Already resolved by PR `#13760` (merged 2026-12-08):** `AGE_RECIPIENT_RE = /^age1pq1[02-9ac-hj-np-z]{1952}$/`, `KEYGEN_AGE_ARGS = ["-pq"]`, `maxAgeRBytes: 4096`, `maxBodyBytes: 8192`, and tests are already live; slice B-1a (`#13884`) also landed `apps/keyward/host/`. | Honor the 2026-12-08 coordination note: verify `#13760` coverage against `scripts/encryption-posture-ledger.json`, clean up stale `#13772` notes on `keyward.age_recovery_escrow`, and keep zero Keyward code churn (slice B stays on `#13762`/`#13889`/`#13890`). |
| Issue `#13772` scope: "Update `scripts/encryption-posture-ledger.json` with verified `symmetric_key_bits: 256`" for LUKS stores | All 7 LUKS volume rows + `web_host.container_writable_layer` are currently `pqc_status: "unverified"` (no `symmetric_key_bits`); `ADR-343` C1/§6 and `encryption-posture-ledger.schema.json` forbid certifying unmeasured live volumes. | Per CTO `T3` + CLO `T3-legal`: update `evidence` on LUKS rows to cite the pinned formatter flags while keeping `pqc_status: "unverified"` (omitting `symmetric_key_bits`) in `#13772`; flip `hcloud_volume.workspaces_luks` to `256` / `symmetric-256-grover-safe` only in a post-merge follow-up PR after live `workspaces-luks-verify.yml` observes `cipher=aes-xts-plain64 keysize=512` on `web-1`. |
| Issue `#13772` scope: "Extend `.github/workflows/workspaces-luks-verify.yml` to verify active cipher & key size (`cryptsetup status`) on live volumes" | `workspaces-luks-verify.yml` runs `luks-monitor.sh` on `web-1` (via CF Tunnel SSH) and grades `web-2` from Better Stack (`web2-luks-rows.sh`). It has no SSH access to `git-data`, `inngest`, or `registry` (tracked `#6897`/`#6923`). Moreover, `is_at_rest_drift()` triggers a GDPR Art. 32 legal-falsification escalation. | Implement `cryptsetup status` cipher/keysize checking in `luks-monitor.sh` (DP-11 DRY), verify `cipher=aes-xts-plain64 keysize=512` in `workspaces-luks-verify.yml` with a dedicated non-legal-falsification `posture` class (`T2-r`), keep `web2-luks-rows.sh` backward-compatible with web-2's older baked monitor while failing closed if weak tokens appear, and cross-link `#6897`/`#6923` for non-web hosts. |
| Guard 4 mutation target naming: ADR-343 mentioned `MB-P8` | `MB-P8`, `MB-P9`, and `MB-P10` were already claimed by Wave 1 `#13768` in `scripts/lib/encryption_posture/guards_providers.py`. | Use non-colliding `MB-P7b` in `scripts/lib/encryption_posture/luks_cipher.py` (CTO `T4`). |

### Key Institutional Learnings Applied

- `2026-12-08-pqc-anti-overclaim-guards-pre-shlex-fd-stripping-and-adjacent-wrap.md`: Keep pre-`shlex` fd-prefix stripping intact (`--key-size 512 >/dev/null`), maintain exact `MIN_CASES` adjacency for `guard-vacuity-floor.test.sh`, and update single-flag Guard 4 fail fixtures (`g4-flag-before`, `g4-tricky-weak`, `g4-shell-yaml-hardened`) when mandatory pinning lands.
- `2026-12-07-stacked-findmnt-and-sibling-luks-claude-mounts.md` & `2026-07-24-guest-luks-store-must-gate-consumer-on-mount-and-guard-suite-must-pin-fail-loud-semantics.md`: Preserve `web_host.container_writable_layer` weakest-row parity across both `web-1` (`workspaces_luks`) and `web-2` (`workspaces`) and keep every probe fail-closed.
- `2026-12-08-encryption-posture-bind-mount-luks-and-one-hop-fixture-paths.md`: Keep `scripts/lint-encryption-posture.py` and `scripts/lib/encryption_posture/` lockstep with `scripts/lib/test-affected-paths.sh` (no new Python module files introduced).
- `2026-10-26-posture-sentinel-must-track-the-diff-that-changes-the-posture.md`: Every new `emit_and_die` / `emit_class` reason in `luks-monitor.sh` / `workspaces-luks-verify.yml` MUST register in both the workflow classifier parity gate `(M)` and the runbook parity gate `(N)` (`workspaces-luks-cutover-6604.md`).

### GDPR Gate Check (Phase 2.7 — Advisory)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

Triggered by Phase 2.7 clause (b) (`brand_survival_threshold: single-user incident`, touching `apps/web-platform/server/byok.ts` which protects user API keys/tokens under PA-1 §(c)). Checked all 5 mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`):
- **Critical findings:** None (0 new schema columns, 0 Art. 9 special-category fields).
- **Important findings:** None (0 new tables/FKs, 0 new external processors or Chapter V transfers; `knowledge-base/legal/art30-reverification-triggers.yml` and upstream `goSprinto` files untouched).
- **Advisory Art. 32(1)(b) / Art. 5(1)(c) hygiene notes (addressed in plan):**
  1. Ensure `byok.ts` envelope parse/AAD errors never include plaintext key material, raw ciphertext hex, or `BYOK_ENCRYPTION_KEY` in error messages (`apps/web-platform/test/error-sanitizer.test.ts` boundary).
  2. Two-phase expand/contract rollout (`BYOK_ENVELOPE_V1=1` default OFF until reader is deployed to both `web-1` and `web-2`) preserves Art. 32(1)(b) availability during rolling deploy and rollback.
  3. `luks-monitor.sh` `cipher=` and `keysize=` emissions carry strictly non-PII dm-crypt metadata only (zero keys, zero workspace names, zero user identifiers).

## Open Code-Review Overlap

Checked open `code-review`-labeled GitHub issues against all planned file paths (`gh issue list --label code-review --state open --limit 200`):

- **`#3272` (`review: pin authTagLength: 16 on byok.ts createDecipheriv calls (CWE-310)`) — Acknowledge (already resolved on `origin/main`):** Verified `apps/web-platform/server/byok.ts` (`encryptKey`, `decryptKey`, `decryptKeyLegacy`) already pins `{ authTagLength: 16 }` on all three `createCipheriv`/`createDecipheriv` sites and `scripts/encryption-posture-ledger.json` anchors it. `#13772` preserves `{ authTagLength: 16 }` across all envelope paths; `#3272` can be closed separately as already-fixed (not adding `Closes #3272` unless verified during ship).
- **`#10243` (`review: nft comment correction on PR 8945`, touches `apps/web-platform/infra/cloud-init-inngest.yml`) — Acknowledge:** Unrelated nftables comment wording in a different section of `cloud-init-inngest.yml`; out of scope for `#13772` and left open for its own cleanup pass.

## Problem Statement

Soleur's December 2026 CBOM audit (`ADR-343`, Epic `#13780`) identified three at-rest and key-wrapping cryptographic hygiene gaps:

1. **Unverified Keyward PQ-hybrid recovery escrow coordination:** While PR `#13760` merged `age1pq1...` hybrid ML-KEM-768+X25519 enforcement and PR `#13884` merged slice B-1a (`apps/keyward/host/`), `scripts/encryption-posture-ledger.json` still carries stale `#13772` tracking references on `keyward.age_recovery_escrow`.
2. **Implicit LUKS2 cipher/key-size defaults and absent live cipher verification:** All five production `cryptsetup luksFormat` sites omit `--cipher aes-xts-plain64 --key-size 512`, relying on OS defaults; Layer A Guard 4 (`scripts/lib/encryption_posture/luks_cipher.py`) currently rejects explicit weak flags (`MB-P7`) but passes invocations that omit `--cipher` or `--key-size` altogether; and `luks-monitor.sh` / `workspaces-luks-verify.yml` check `cryptsetup status` only for mapper existence and backing device, never asserting active `cipher=aes-xts-plain64` and `keysize=512` on live volumes.
3. **Unversioned BYOK ciphertext format (`Ref #2612`):** `apps/web-platform/server/byok.ts` already uses Grover-safe `AES-256-GCM` + `HKDF-SHA256` with `authTagLength: 16`, but stores raw unprefixed ciphertext with no authenticated version/algorithm header, blocking clean future AEAD/KDF/envelope upgrades without schema churn or algorithm-confusion risk.

## Proposed Solution

Execute `#13772` in four tightly scoped, zero-downtime, backward-compatible tracks governed by CTO rulings `T1`, `T1-r`, `T2`, `T2-r`, `T3`, `T4`, CLO ruling `T3-legal`, and CPO Conditions 1–4:

1. **Track 1 — Keyward PR `#13760` Ledger Verification (zero Keyward code edits):** Confirm all `apps/keyward/` `age1pq1...` tests stay green and refresh `scripts/encryption-posture-ledger.json` `keyward.age_recovery_escrow` notes/residuals to remove stale `#13772` citations while keeping `#13762` / `#13889` / `#13890` intact (`disclosed_as: "not-publicly-claimed"`).
2. **Track 2 — LUKS2 Explicit AES-256-XTS Pinning & Layer A Guard 4 Mandatory Pinning (`MB-P7b`):**
   - Add `--cipher aes-xts-plain64 --key-size 512` immediately after `--type luks2` at all 5 production `cryptsetup luksFormat` sites and update the 4 hardcoded test assertions/mutations (`git-data-luks.test.sh`, `registry-luks.test.sh`, `inngest-redis-luks.test.sh`, `workspaces-luks-provision.test.sh`).
   - Tighten `check_luks_cipher_flags()` in `scripts/lib/encryption_posture/luks_cipher.py` (`# MUTATION-TARGET: MB-P7b`) to fail closed when ANY non-test `cryptsetup ... luksFormat` under `apps/*/infra/` omits `--cipher`/`-c` or `--key-size`/`-s`, updating synthetic fixtures and adding `MB-P7b` negative/mutation tests in `scripts/lint-encryption-posture.test.sh`.
3. **Track 3 — Live LUKS Cipher & Key-Size Verification (`luks-monitor.sh` + `workspaces-luks-verify.yml` + `web2-luks-rows.sh`):**
   - Capture `cryptsetup status "$MAPPER_NAME"` once in `luks-monitor.sh`, parse `cipher:` (first non-space token) and `keysize:` (leading digits, handling `512 bits` and `512 [bits]`), export `WL_CIPHER` and `WL_KEYSIZE`, and scrub both into `workspaces-luks-emit.sh` Sentry tags.
   - Emit `cipher_unreadable` (classified in `is_probe_integrity()` -> `unavailable`) when `cipher` or `keysize` is empty/unparseable, and `cipher_weak` (classified in a new `is_cipher_posture()` allowlist -> `outcome_class=posture`, `priority/p1-high`, `type/security`, `action-required`, `ci/luks-verify`, `luks/class-posture`, ops-email paged, Sentry Crons error check-in, body explicitly stating NOT plaintext and NOT GDPR Art. 32 counsel-trigger (3)) when `cipher != "aes-xts-plain64"` or `keysize != "512"`.
   - Emit `cipher=$WL_CIPHER keysize=$WL_KEYSIZE` immediately BEFORE `boot_id=$BOOT_ID` on `luks-monitor.sh`'s `OK:` log line, add a positive-control `grep -cE` in `workspaces-luks-verify.yml` (`cipher_verdict_absent` -> `unavailable`), update `scripts/lib/web2-luks-rows.sh` to stay green when `cipher`/`keysize` are absent on web-2's older baked monitor while failing closed (`probe_cipher_weak`) if either is present and not `aes-xts-plain64`/`512`, and document all three new reasons in `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` §5.
4. **Track 4 — BYOK Envelope Versioning (`apps/web-platform/server/byok.ts`) & Ledger Pinning:**
   - Implement a fixed 8-byte binary header `[magic: 4B "SBYK" (0x53,0x42,0x59,0x4b) | version: 1B (0x01) | algId: 1B (0x01 = aes-256-gcm-hkdf-sha256) | reserved: 2B (0x00,0x00)]` authenticated as AES-GCM AAD (`cipher.setAAD(header)` / `decipher.setAAD(header)`).
   - Export `BYOK_ENVELOPE_MAGIC` (`"SBYK" as const`), `BYOK_ENVELOPE_HEADER_LENGTH`, `BYOK_ENVELOPE_VERSION`, `BYOK_ENVELOPE_ALGORITHMS`, `ByokEnvelopeMetadata`, and `inspectByokEnvelope(encrypted: Buffer)` (keeping the temporary `BYOK_ENVELOPE_V1 === "1"` env check module-private so it adds zero temporary public API surface).
   - Ship the `"SBYK"` reader unconditionally in `decryptKey()` (fail closed on truncated/unknown version/unknown algId/non-zero reserved/non-12B IV/AAD mismatch; never fall back to unprefixed decryption when `"SBYK"` magic is present; unprefixed buffers continue decrypting as pre-envelope v2 with zero breakage) and fail closed on `"SBYK"` magic in `decryptKeyLegacy()`.
   - Gate `"SBYK"` writing in `encryptKey()` behind `process.env.BYOK_ENVELOPE_V1 === "1"` (read dynamically at call time, default OFF for one release cycle across `web-1` and `web-2`, preserving exact `{ encrypted, iv, tag }` return shape and one-step rollback safety).
   - Pin `BYOK_ENVELOPE_MAGIC`, `cipher.setAAD(header)`, and `decipher.setAAD(header)` in `scripts/encryption-posture-ledger.json` `byok.encryption_envelope` `evidence` (all >= 8 chars per `constants.py:133` `MIN_ANCHOR_LEN = 8`, verified by Guard 3b `MB-P6`), update the 7 `hcloud_volume.*` LUKS `evidence` strings (preserving existing live-observation audit trails and replacing stale line numbers with content anchors), leave `web_host.container_writable_layer` untouched, and keep all 8 LUKS store rows at `pqc_status: "unverified"` (omitting `symmetric_key_bits`) per CTO `T3` + CLO `T3-legal`.

## Technical Approach

### Architecture

#### 1. BYOK Binary Envelope Wire Contract (`apps/web-platform/server/byok.ts` — CTO `T1` & `T1-r`)

```text
Offset  Len  Field      Value / Meaning
0..3    4 B  magic      ASCII "SBYK" (0x53 0x42 0x59 0x4b)
4       1 B  version    0x01 (envelope header format v1)
5       1 B  algId      0x01 = "aes-256-gcm-hkdf-sha256"
6..7    2 B  reserved   0x00 0x00 (must be zero; fail-closed if non-zero)
8..N    N-8  ciphertext AES-256-GCM ciphertext with header[0..7] bound as AAD
```

- **Constants & Types (named exports, erasable TypeScript syntax, `from "node:crypto"` per `soleur:typescript-node`):**
  - `export const BYOK_ENVELOPE_MAGIC = "SBYK" as const;` (immutable string export — avoids mutable exported `Buffer` singleton while preserving the Guard 3b `BYOK_ENVELOPE_MAGIC` anchor; module-private `const BYOK_ENVELOPE_MAGIC_BYTES = Buffer.from(BYOK_ENVELOPE_MAGIC, "ascii");`)
  - `export const BYOK_ENVELOPE_HEADER_LENGTH = 8;`
  - `export const BYOK_ENVELOPE_VERSION = 1;`
  - `export const BYOK_ENVELOPE_ALGORITHMS = { 1: "aes-256-gcm-hkdf-sha256" } as const;`
  - `export type ByokEnvelopeAlgorithmId = keyof typeof BYOK_ENVELOPE_ALGORITHMS;`
  - `export type ByokEnvelopeAlgorithm = (typeof BYOK_ENVELOPE_ALGORITHMS)[ByokEnvelopeAlgorithmId];`
  - `export interface ByokEnvelopeMetadata { readonly version: number; readonly algorithmId: ByokEnvelopeAlgorithmId; readonly algorithm: ByokEnvelopeAlgorithm; }`
  - Module-private type predicate `function isByokEnvelopeAlgorithmId(id: number): id is ByokEnvelopeAlgorithmId { return Object.hasOwn(BYOK_ENVELOPE_ALGORITHMS, id); }` (narrowing safely under `strict: true` without prototype-chain lookup) and module-private `function isByokEnvelopeWriteEnabled(): boolean { return process.env.BYOK_ENVELOPE_V1 === "1"; }` (read dynamically at call time — never cached at module init).
- **Pure inspection helper:** `export function inspectByokEnvelope(encrypted: Buffer): ByokEnvelopeMetadata | null`
  - Returns `null` if `encrypted.length < 4` or `!encrypted.subarray(0, 4).equals(BYOK_ENVELOPE_MAGIC_BYTES)` (legacy unprefixed ciphertext).
  - Throws static `Error` (never echoing ciphertext bytes, raw hex, or keys) if magic matches `"SBYK"` AND any of: `encrypted.length < BYOK_ENVELOPE_HEADER_LENGTH` (strictly `<`, so empty-string plaintext `""` -> exact 8-byte envelope passes!), `encrypted.readUInt8(4) !== BYOK_ENVELOPE_VERSION`, `!isByokEnvelopeAlgorithmId(encrypted.readUInt8(5))`, or `encrypted.readUInt16BE(6) !== 0`.
  - **Fail-closed prefix collision note (TSDoc):** A legacy unprefixed ciphertext whose first 4 random AES-GCM bytes equal `0x53 0x42 0x59 0x4b` (`"SBYK"`) occurs with probability `2^-32` (~2.3e-10 per row) and is intentionally rejected fail-closed rather than adding an unsafe silent fallback.
- **Write path (`encryptKey(plaintext, userId)`):**
  - Keeps existing signature and exact `{ encrypted: Buffer; iv: Buffer; tag: Buffer }` return shape, and keeps existing `const ALGORITHM = "aes-256-gcm"`, `hkdfSync("sha256",`, and `createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 })` anchors intact for Guard 3b.
  - When `isByokEnvelopeWriteEnabled()` (`process.env.BYOK_ENVELOPE_V1 === "1"`): allocates zero-initialized `const header = Buffer.alloc(BYOK_ENVELOPE_HEADER_LENGTH);` (never `Buffer.allocUnsafe`), writes `BYOK_ENVELOPE_MAGIC_BYTES`, `BYOK_ENVELOPE_VERSION`, `1` (`aes-256-gcm-hkdf-sha256`), leaving reserved bytes `6..7` at `0x0000`, calls `cipher.setAAD(header)` **before** `cipher.update(...)`, and returns `encrypted: Buffer.concat([header, ciphertext])`.
  - When `process.env.BYOK_ENVELOPE_V1 !== "1"` (default during phase 1 of the expand/contract rollout): emits the identical unprefixed `aes-256-gcm` ciphertext (no AAD), guaranteeing 100% readability by older container replicas on `web-2` during sequential deploy and on rollback.
- **Read path (`decryptKey(encrypted, iv, tag, userId)`):**
  - Always inspects `encrypted` via `inspectByokEnvelope(encrypted)` regardless of `BYOK_ENVELOPE_V1`!
  - If `metadata !== null`: validates `iv.length === IV_LENGTH` (12 bytes, defense-in-depth against non-96-bit GCM IV GHASH reduction without affecting legacy rows), dispatches `metadata.algorithmId` via exhaustive `switch` (`case 1: ...; default: { const _exhaustive: never = metadata.algorithmId; throw new Error("Unsupported BYOK envelope algorithm"); }` per `cq-union-widening-grep-three-patterns`), extracts `header = encrypted.subarray(0, BYOK_ENVELOPE_HEADER_LENGTH)` and `ciphertext = encrypted.subarray(BYOK_ENVELOPE_HEADER_LENGTH)`, calls `decipher.setAAD(header)` **before** `decipher.update(...)`, and decrypts `ciphertext`. Any AAD tampering or tag mismatch throws immediately — NEVER silently falls back to unprefixed decryption.
  - If `metadata === null`: decrypts `encrypted` directly as a pre-envelope v2 row (no AAD).
- **Legacy v1 read path (`decryptKeyLegacy(encrypted, iv, tag)`):**
  - Rejects any buffer starting with `BYOK_ENVELOPE_MAGIC_BYTES` (`encrypted.length >= 4 && encrypted.subarray(0, 4).equals(BYOK_ENVELOPE_MAGIC_BYTES)`) fail-closed with `new Error("BYOK versioned envelope cannot be decrypted with legacy v1 key")` so a versioned envelope is never fed to raw master-key decryption.

#### 2. LUKS2 Explicit Cipher Pinning & Layer A Guard 4 (`MB-P7b` — CTO `T4`)

- **5 production `luksFormat` sites** (inserting `--cipher aes-xts-plain64 --key-size 512` immediately after `--type luks2`):
  1. `apps/web-platform/infra/cloud-init-git-data.yml`: `cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"`
  2. `apps/web-platform/infra/cloud-init-inngest.yml`: `cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"`
  3. `apps/web-platform/infra/cloud-init-registry.yml`: `cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"`
  4. `apps/web-platform/infra/workspaces-cutover.sh`: `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$FRESH_DEV"`
  5. `apps/web-platform/infra/workspaces-luks-provision.sh`: `cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --label "$LABEL_FORMATTING" --uuid "$_nu" --key-file - "$DEV"` (placement before `--label` preserves `msub 15/42/60` in `workspaces-luks-provision.test.sh` untouched).
- **Guard 4 mandatory pinning (`scripts/lib/encryption_posture/luks_cipher.py:check_luks_cipher_flags`):**
  Inside `for argv in invocations:` (nested inside `MB-P7`; verified safe under `scripts/lint-encryption-posture.test.sh:748` `sed "/# MUTATION-TARGET: ${spec} start/,/# MUTATION-TARGET: ${spec} end/d"` because the trailing space isolates `MB-P7 ` from `MB-P7b `), add mandatory `f_errs` suppression so a dangling/malformed `--cipher` or `--key-size` flag (`g4-tricky-weak:3595`) is not double-counted as also omitted:
  ```python
  # MUTATION-TARGET: MB-P7b start (mandatory explicit --cipher and --key-size pinning on every luksFormat)
  if not ciphers and not any(k in e for e in f_errs for k in ("--cipher", "-c")):
      fails.append(
          f"FAIL: {label} ({rel}) cryptsetup luksFormat omits explicit --cipher "
          "(expected 'aes-xts-plain64') -> pin --cipher aes-xts-plain64"
      )
  if not key_sizes and not any(k in e for e in f_errs for k in ("--key-size", "-s")):
      fails.append(
          f"FAIL: {label} ({rel}) cryptsetup luksFormat omits explicit --key-size "
          "(expected '512' for 256-bit effective XTS) -> pin --key-size 512"
      )
  # MUTATION-TARGET: MB-P7b end
  ```
  - **Fixture alignment:** Add compliant counterpart flags (`--key-size 512` / `--cipher aes-xts-plain64`) to single-flag weak fixtures (`g4-flag-before`, `g4-tricky-weak`, and all 24 invocations in `g4-shell-yaml-hardened` including `split.sh:3622` and `cloud.yml` so `PQC-G4-3b`'s `all_match=True` on `"passes weak"` stays at 24), keeping `MB-P7` (weak value) and `MB-P7b` (missing flag) cleanly orthogonal.
  - **Parser bypass hardening (3 vectors closed in `luks_cipher.py`):**
    1. **`--` before `luksFormat` (`_is_luksformat_argv:500-505`):** When `tok == "--"`, return `True` iff `idx + 1 < len(cmd) and cmd[idx + 1] == "luksFormat"` (closing `cryptsetup -- luksFormat "$DEV"` without false-positiving on `cryptsetup open -- /dev/sdb luksFormat`).
    2. **Value-taking long options (`_parse_cryptsetup_cipher_flags:636-691`):** Track `long_arg_opts` (`--type`, `--label`, `--subsystem`, `--uuid`, `--key-file`, `--header`, `--hash`, `--pbkdf`, `--iter-time`, `--pbkdf-memory`, `--pbkdf-parallel`, `--pbkdf-force-iterations`, `--sector-size`, `--key-slot`, `--keyfile-offset`, `--keyfile-size`, `--offset`, `--skip`, `--align-payload`, `--integrity`, `--master-key-file`, `--luks2-metadata-size`, `--luks2-keyslots-size`, `--timeout`, `--tries`, `--device-size`) and advance `i += 2` when matched as a standalone token (closing `cryptsetup luksFormat --label --cipher=aes-xts-plain64 --subsystem --key-size=512 "$DEV"`).
    3. **YAML block scalars (`_collect_yaml_multiline_commands:478`):** Support optional YAML 1.2 indentation indicators (`[>|](../?:[1-9]?[+-]?|[+-]?[1-9]?)`) and mapping-key folded/literal scalars (`^[A-Za-z0-9_.-]+:\s+[>|]...`, e.g., `content: >-` under `write_files:`) in addition to list-item scalars.

#### 3. Live LUKS Cipher & Key-Size Verification (`luks-monitor.sh`, `workspaces-luks-emit.sh`, `workspaces-luks-verify.yml`, `web2-luks-rows.sh` — CTO `T2` & `T2-r`, CLO Guardrail)

- **`apps/web-platform/infra/luks-monitor.sh`:**
  - Keep `set -uo pipefail` (intentional per `luks-monitor.sh:22,389-403`). Initialize and export `WL_CIPHER=unknown WL_KEYSIZE=unknown` alongside existing discriminating accumulators, include `cipher=$WL_CIPHER keysize=$WL_KEYSIZE` in `emit_and_die`'s FAIL log line, and pass them to `workspaces_luks_emit`.
  - **Step 2 (single `cryptsetup status` capture + unscrubbed validation + scrubbed telemetry export — do NOT emit cipher faults yet so P1 cannot mask P0):**
    ```bash
    if status_out="$(cryptsetup status "$MAPPER_NAME" 2>/dev/null)"; then
      WL_CRYPTSETUP_UNIT_RESULT=active
    else
      WL_CRYPTSETUP_UNIT_RESULT=inactive
      emit_and_die cryptsetup_status_missing
    fi
    # EOF-draining awk (no early exit, no | head -1) prevents SIGPIPE under pipefail.
    real_dev="$(printf '%s\n' "$status_out" | awk '/^[[:space:]]*device:[[:space:]]*/ && !f { sub(/^[[:space:]]*device:[[:space:]]*/, ""); print; f=1 }')"
    [ -n "$real_dev" ] || emit_and_die mapper_device_link_missing

    # Active cipher and keysize extraction (#13772, ADR-343): cryptsetup 2.x prints
    # `cipher:  aes-xts-plain64` and `keysize: 512 bits` or `keysize: 512 [bits]`.
    # Require exact field/unit shape; compute _cipher_fault on unscrubbed values fail-closed,
    # while scrubbing WL_CIPHER/WL_KEYSIZE before logging or exporting to Sentry tags.
    _raw_cipher="$(printf '%s\n' "$status_out" | awk '/^[[:space:]]*cipher:[[:space:]]*/ && !f { if (NF == 2) print $2; f=1 }')"
    _raw_keysize="$(printf '%s\n' "$status_out" | awk '/^[[:space:]]*keysize:[[:space:]]*/ && !f { if (NF == 2 || (NF == 3 && ($3 == "bits" || $3 == "[bits]"))) print $2; f=1 }')"
    WL_CIPHER="$(printf '%s' "$_raw_cipher" | LC_ALL=C tr -cd 'A-Za-z0-9._:-' | head -c 64)"
    WL_KEYSIZE="$(printf '%s' "$_raw_keysize" | LC_ALL=C tr -cd 'A-Za-z0-9._:-' | head -c 64)"
    [ -n "$WL_CIPHER" ] || WL_CIPHER=unknown
    [ -n "$WL_KEYSIZE" ] || WL_KEYSIZE=unknown
    _cipher_fault=""
    if [ -z "$_raw_cipher" ] || [[ ! "$_raw_keysize" =~ ^[0-9]+$ ]]; then
      _cipher_fault=cipher_unreadable
    elif [ "$_raw_cipher" != "aes-xts-plain64" ] || [ "$_raw_keysize" != "512" ]; then
      _cipher_fault=cipher_weak
    fi
    ```
  - **Step 6b (strict severity precedence: AFTER Step 6 `LUKS_MONITOR_ASSERT_READYZ` / `workspace_count_shortfall`, immediately BEFORE heartbeat push):**
    ```bash
    # Deferred until after P0 drift (Steps 3-5b) and P0/P1 readiness (Step 6) so a P1 cipher
    # posture fault or parse fault can never mask a P0 at-rest drift or sole-copy data-loss event,
    # while still blocking the Better Stack heartbeat push on weak or unreadable cipher state.
    if [ -n "$_cipher_fault" ]; then
      emit_and_die "$_cipher_fault"
    fi
    ```
  - Update final `OK:` line (`luks-monitor.sh:483`) placing `cipher=` and `keysize=` **BEFORE** `boot_id=$BOOT_ID`:
    ```bash
    log "OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=$MAPPER escrow=ok header=readable cipher=$WL_CIPHER keysize=$WL_KEYSIZE boot_id=$BOOT_ID)"
    ```
  - **CRITICAL COMMENT HYGIENE:** (1) Never write literal `emit_and_die` followed by a bare lowercase word inside comments in `luks-monitor.sh` (`workspaces-luks-verify-workflow.test.sh` Section `(M)` scans raw text including comments). (2) Never mention `luksFormat`/`isLuks`/`mkfs`/`wipefs` in an inline comment on any code line of `luks-monitor.sh` or `workspaces-luks-emit.sh` (`fresh-boot-parity.test.sh:599-605` `destruct_hits` guard).
- **`apps/web-platform/infra/workspaces-luks-emit.sh`:**
  - Add `"cipher":"%s","keysize":"%s"` to the Sentry JSON `tags` payload (scrubbed via `_wl_scrub "${WL_CIPHER:-unknown}"` and `_wl_scrub "${WL_KEYSIZE:-unknown}"`), preserving all 28 existing tags (`:369`: 2 literal + 26 `%s` -> 30 tags total).
- **`.github/workflows/workspaces-luks-verify.yml`:**
  - Add `cipher_unreadable` to the single-line `case` pattern in `is_probe_integrity()`.
  - Add a new `is_cipher_posture()` single-line `case` function matching `cipher_weak` (strictly disjoint from `is_at_rest_drift()` and `is_probe_integrity()`).
  - In the `probe_rc -ne 0` classifier (`reassert` step, `:592`), add `elif is_cipher_posture "$reason"; then` with its own `::error::` headline and `emit_class posture "$reason"` (distinct from `drift` and `unavailable`).
  - Add tightened positive-control grep right beside `SOLEUR_WORKSPACES_READYZ`:
    ```bash
    if [[ "$(grep -cE '^\[luks-monitor\] OK: /mnt/data is LUKS-backed \([^()]* cipher=aes-xts-plain64 keysize=512 [^()]*\)$' "$probe_log" || true)" -lt 1 ]]; then
      echo "::error::the active LUKS cipher/keysize verdict (cipher=aes-xts-plain64 keysize=512) is ABSENT from the probe output. Treat as FAILED (unavailable), not passed."
      emit_class unavailable cipher_verdict_absent
      exit 1
    fi
    ```
  - In `ops_email` (`:673`), rename step to `Page ops by email (drift, readiness, and posture)` (`by_name("email")` still matches) and add `|| steps.reassert.outputs.outcome_class == 'posture'` to `if:` so weak-cipher posture findings page ops email.
  - In the `File or update the ci/luks-verify alarm issue` step, add `posture)` to **BOTH** `case "$class" in` blocks (`:774` metadata block AND `:851` body-prose block):
    - `title="[ci/luks-verify] active LUKS cipher/keysize below AES-256-XTS floor on /mnt/data"`
    - `bare_labels=("ci/luks-verify" "luks/class-posture" "type/security" "priority/p1-high" "action-required")`
    - `headline="The live LUKS mapper is active, but its cipher or keysize does not match the AES-256-XTS (512-bit) floor"`
    - Body subsection (`:851` `posture)` arm): explicitly states the volume IS still LUKS-encrypted (NOT plaintext at rest and NOT a counsel re-evaluation trigger (3) escalation of published encryption statements) and directs internal symmetric-floor remediation per `ADR-343` — **deliberately omitting** the literal strings `"Legal consequence"` and `"Article 32 claim is FALSE"` (even negated) so negative-assertion guards never self-trip.
- **`scripts/lib/web2-luks-rows.sh`:**
  - Add one shared jq helper in `_W2L_JQ_DEFS`:
    ```jq
    def cipher_ok:
      (((.f | has("cipher")) | not) and ((.f | has("keysize")) | not))
      or ((.f.cipher // "") == "aes-xts-plain64" and (.f.keysize // "") == "512");
    ```
  - Extend `row_green` with `and cipher_ok` and insert `elif ($r | cipher_ok | not) then "RED reason=probe_cipher_weak"` immediately **after** `elif ($r.f.escrow // "") != "ok" then "RED reason=probe_escrow"`, leaving all 3 mutation-pinned lines (`probe_escrow`, `else {kind: "ok", age: $age, f: $f} end`, `select(row_green | not)`) completely untouched (`workspaces-luks-verify-workflow.test.sh:2066-2114`, `web2-luks-live-6931.test.sh:372-381`).
- **Runbooks:**
  - `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` §5: add verdict triage table rows for `cipher_unreadable` (`unavailable`), `cipher_weak` (`posture`), and `cipher_verdict_absent` (`unavailable`) — required by `workspaces-luks-verify-workflow.test.sh` Section `(N)`.
  - `knowledge-base/engineering/operations/runbooks/web-host-replace.md`: add a concise decode entry for `probe_cipher_weak` alongside `probe_not_luks` / `probe_mount_source` / `probe_escrow`.

### Attack Surface Enumeration (Security Hardening)

| Surface / Attack Vector | Entry Point | Protected by `#13772`? | Residual / Tracking |
|---|---|---|---|
| Offline HNDL harvest of Keyward recovery secret `R` | `apps/keyward/worker/src/label-do.js` DO storage / backups | **Verified covered (PR `#13760`)** — `age1pq1` hybrid ML-KEM-768+X25519 enforced (`AGE_RECIPIENT_RE`, `maxAgeRBytes: 4096`) | Release-client PQ TLS (`--curves X25519MLKEM768`) & host enrollment tracked in `#13762` / `#13889` / `#13890` |
| Weak LUKS2 cipher/keysize on newly formatted volumes (OS default drift or accidental weak flag) | All 5 production `cryptsetup luksFormat` sites under `apps/web-platform/infra/` | **Yes** — explicit `--cipher aes-xts-plain64 --key-size 512` pinned at all 5 sites + Layer A Guard 4 `MB-P7b` fails CI closed on any unpinned or weak `luksFormat` | Already-formatted live volumes are not reformatted; `git-data`, `inngest`, `registry` live cipher probes tracked under `#6897` / `#6923` |
| Live active LUKS cipher/keysize drift on `web-1` / `web-2` `/mnt/data` | `luks-monitor.sh` + `workspaces-luks-verify.yml` + `web2-luks-rows.sh` | **Yes** — `cryptsetup status` cipher/keysize checked on every daily/dispatched run; `web2-luks-rows.sh` rejects weak tokens once present | `web-2` host-side `/usr/local/bin/luks-monitor` emits `cipher=`/`keysize=` only after next `web-2` replace/install |
| BYOK algorithm-confusion / version-header tampering in `api_keys.encrypted_key` | `apps/web-platform/server/byok.ts` (`encryptKey`, `decryptKey`, `decryptKeyLegacy`) | **Yes** — 8-byte `"SBYK"` header authenticated via AES-GCM `setAAD(header)`; fail-closed rejection on malformed/unknown version/algId/reserved or `"SBYK"` fed to `decryptKeyLegacy` | Single-master-key KMS envelope rotation tracked `#2612`; V8 string internment documented in `byok.ts`; `"SBYK"` writer activates via follow-up flip PR after 1-release reader soak (`T1-r`) |
| Unverified PQC claims in legal docs or ledger | `scripts/encryption-posture-ledger.json`, `docs/legal/**`, `plugins/soleur/docs/pages/legal/**` | **Yes** — Guard 1 (`MB-P1`/`MB-P1b`) + CTO `T3` + CLO `T3-legal` keep all 8 LUKS rows `unverified` and make zero edits to legal docs | Whole-surface public marketing/UI claim guard tracked `#13776` / `#13779` |

### NFR Impact Assessment (`knowledge-base/engineering/architecture/nfr-register.md`)

- **Observability (NFR-001 / NFR-002 / NFR-003):** Improved — `luks-monitor.sh` adds non-PII `cipher=` and `keysize=` tokens to journald/Better Stack logs and `WL_CIPHER`/`WL_KEYSIZE` tags to Sentry envelopes; `workspaces-luks-verify.yml` adds `outcome_class=posture` alerting (ops email + GitHub issue + Sentry Crons error check-in).
- **Security & Data Protection:** Improved — explicit AES-256-XTS (512-bit) pinning + Layer A mandatory check + authenticated BYOK envelope header (`setAAD`) with zero plaintext/key leakage into logs or error strings.
- **Availability / Zero-Downtime:** Preserved — zero live LUKS reformatting, zero DB migration, zero `web2_marker` soak reset, and two-phase expand/contract BYOK rollout (`BYOK_ENVELOPE_V1`) preserving one-step rollback across `web-1` and `web-2`.

### Implementation Phases

#### Phase 1: BYOK Envelope Versioning (`apps/web-platform/server/byok.ts`) — TDD RED -> GREEN
- Write failing unit tests in `apps/web-platform/test/byok.test.ts` (resetting/deleting `process.env.BYOK_ENVELOPE_V1` in `afterEach`) covering:
  - `BYOK_ENVELOPE_V1=1` round-trip (`encryptKey` -> `"SBYK"` 8-byte header -> `inspectByokEnvelope` -> `decryptKey`), including empty plaintext `""` (asserting `encrypted.length === 8`),
  - Default mode (`BYOK_ENVELOPE_V1` unset) emits unprefixed ciphertext (`inspectByokEnvelope` returns `null`) AND `decryptKey` still decrypts `"SBYK"` envelopes unconditionally (reader always-on),
  - Backward compatibility: existing unprefixed v2 ciphertexts and legacy v1 (`decryptKeyLegacy`) ciphertexts decrypt cleanly,
  - Tamper/downgrade resistance: flipping any byte of the 8-byte `"SBYK"` header (version, algId, reserved), stripping the header, or supplying a non-12-byte IV on `"SBYK"` v1 fails verification (AAD bound, no silent fallback to unprefixed),
  - Fail-closed malformed/unknown headers: truncated `"SBYK"` (4..7 bytes), unknown version (`0x02`), unknown algId (`0x02`), non-zero reserved (`0x0001`) all throw static errors without leaking secrets,
  - `decryptKeyLegacy` rejects any `"SBYK"`-prefixed buffer fail-closed.
- Implement the versioned envelope contract in `apps/web-platform/server/byok.ts` (strictly following `soleur:typescript-node`: named exports, `import type`, `from "node:crypto"`, `BYOK_ENVELOPE_MAGIC = "SBYK" as const`, `Buffer.alloc(8)`, `Object.hasOwn` type predicate, exhaustive `switch`, TSDoc on all exported symbols, zero `any`).
- Run `cd apps/web-platform && ./node_modules/.bin/vitest run test/byok.test.ts test/byok-buffer-refactor.test.ts test/codex-credential-provider.test.ts test/server/byok-lease.test.ts && ./node_modules/.bin/next typegen && ./node_modules/.bin/tsc --noEmit`.

#### Phase 2: Pin LUKS2 `--cipher aes-xts-plain64 --key-size 512` Across All 5 Sites & Upgrade Layer A Guard 4 (`MB-P7b`)
- Update all 5 production `cryptsetup luksFormat` sites (`cloud-init-git-data.yml`, `cloud-init-inngest.yml`, `cloud-init-registry.yml`, `workspaces-cutover.sh`, `workspaces-luks-provision.sh`) placing `--cipher aes-xts-plain64 --key-size 512` right after `--type luks2` (zero extra comment lines in `cloud-init-inngest.yml`).
- Verify all 3 user-data budget scripts stay above their floors (`git-data-userdata-budget.sh`, `inngest-userdata-budget.sh`, `registry-userdata-budget.sh`).
- Update the 4 hardcoded `luksFormat` test anchors/mutations (`git-data-luks.test.sh`, `registry-luks.test.sh`, `inngest-redis-luks.test.sh`, `workspaces-luks-provision.test.sh`).
- Upgrade `check_luks_cipher_flags()` in `scripts/lib/encryption_posture/luks_cipher.py` with `# MUTATION-TARGET: MB-P7b` mandatory `--cipher` and `--key-size` presence checks (with mandatory `f_errs` suppression) and close the 3 parser bypasses (`--` before `luksFormat`, `long_arg_opts` value skipping, YAML indentation indicators & mapping-key block scalars).
- Update the 5 passing synthetic LUKS fixtures (`:138,:224,:572,:1369,:1383`) and single-flag weak fixtures (`g4-flag-before`, `g4-tricky-weak`, `g4-shell-yaml-hardened` including `split.sh` and `cloud.yml`) in `scripts/lint-encryption-posture.test.sh`, add negative + bypass + `MB-P7b` mutation tests (missing `--cipher`, missing `--key-size`, second unpinned invocation after a compliant first, `-- luksFormat`, `--label --cipher=aes-xts-plain64`, mapping-key `content: >-`, dispatch vacuity), and update `MIN_CASES` to the measured green count.

#### Phase 3: Live LUKS Cipher & Key-Size Verification (`luks-monitor.sh`, `workspaces-luks-emit.sh`, `workspaces-luks-verify.yml`, `web2-luks-rows.sh`, Runbooks)
- Update `apps/web-platform/infra/luks-monitor.sh` to capture `cryptsetup status "$MAPPER_NAME"` once at Step 2 (`if status_out=...`), parse `real_dev`/`cipher:`/`keysize:` via EOF-draining `awk` (validating `512 bits` / `512 [bits]` unit shape), export scrubbed `WL_CIPHER`/`WL_KEYSIZE`, defer `emit_and_die cipher_unreadable`/`cipher_weak` to **Step 6b** (after Step 6 readiness, before heartbeat push so P1 never masks P0 `drift` or P0 `workspace_count_shortfall`), and insert `cipher=$WL_CIPHER keysize=$WL_KEYSIZE` immediately BEFORE `boot_id=$BOOT_ID` on the `OK:` line (zero `luksFormat`/`isLuks` tokens on inline code comments).
- Update `apps/web-platform/infra/workspaces-luks-emit.sh` to scrub and include `cipher` and `keysize` tags in the Sentry envelope (28 -> 30 tags).
- Update `.github/workflows/workspaces-luks-verify.yml`: add `cipher_unreadable` to `is_probe_integrity()`, add `is_cipher_posture()` (`cipher_weak`) -> `outcome_class=posture`, add tightened positive-control grep (`cipher_verdict_absent` -> `unavailable`), update `ops_email` step name + `if:` to include `posture`, and add `posture)` to BOTH `case "$class"` blocks (`:774` + `:851`) in the alarm step (non-legal-falsification body omitting `"Legal consequence"` / `"Article 32 claim is FALSE"`, `priority/p1-high`, `type/security`, `action-required`, `ci/luks-verify`, `luks/class-posture`).
- Update `scripts/lib/web2-luks-rows.sh` with one shared `def cipher_ok:` in `_W2L_JQ_DEFS` used by both `row_green` and `w2l_probe_verdict` (`RED reason=probe_cipher_weak` after `probe_escrow`, preserving all 3 mutation-pinned lines).
- Update `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` §5 with triage rows for `cipher_unreadable`, `cipher_weak`, and `cipher_verdict_absent`, and add a `probe_cipher_weak` decode note in `knowledge-base/engineering/operations/runbooks/web-host-replace.md`.
- Update `apps/web-platform/infra/workspaces-luks-harness.sh` (`mon_prepare` `:768` stub only, using unset-only `${MON_CIPHER-aes-xts-plain64}`, `${MON_KEYSIZE-512 bits}`, and `MON_STATUS_RC`), `apps/web-platform/infra/luks-monitor.test.sh` (cipher pass/`bits`/`[bits]`/`cipher_unreadable`/`cipher_weak`/non-zero `MON_STATUS_RC`/P0-precedence-over-cipher/Sentry tags + sibling `(y)` OK-line regex parity + updated `EXPECTED_PASSES` / `LUKS_MONITOR_MIN_PASS` preserving `-2` delta), and `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (update `READYZ_OK` & `READYZ_OK_13702` to multi-line with `OK: ... cipher=aes-xts-plain64 keysize=512`, `CLASSES`, `ops_email` grid, `(M)` parity + disjointness, `(N)` runbook parity, 6-class floor, `p_title` `distinct -ge 5` + `posture` negative body assertion, dedicated `p_cipher_*` Guard 3 fixtures leaving `p_ok` at 5 keys + updating `G3_EXPECTED_IDS` & count, updated `WF_MIN_ASSERTIONS`).
- Verify companion suites: `workspaces-luks-freeze.test.sh`, `fresh-boot-parity.test.sh`, `apps/web-platform/test/infra/vector-pii-scrub.test.sh`, and `scripts/followthroughs/web2-luks-live-6931.test.sh`.

#### Phase 4: Ledger Updates, Keyward Verification & Post-Merge Follow-Up Tracking
- Update `scripts/encryption-posture-ledger.json`:
  - `byok.encryption_envelope`: add `BYOK_ENVELOPE_MAGIC`, `cipher.setAAD(header)`, and `decipher.setAAD(header)` to `at_rest.evidence` (all >= 8 chars per `MIN_ANCHOR_LEN = 8`, Guard 3b verified), note two-phase `"SBYK"` reader live / writer gated by `BYOK_ENVELOPE_V1` in `does_not_defend` while keeping `symmetric_key_bits: 256`, `pqc_status: "symmetric-256-grover-safe"`, and `disclosed_as` unchanged.
  - `keyward.age_recovery_escrow`: refresh `does_not_defend` and `notes` to record `#13772` verification of merged PR `#13760` + B-1a `#13884` and remove stale `#13772` tracking citations while keeping `#13762` / `#13889` / `#13890` and `disclosed_as: "not-publicly-claimed"`.
  - All 7 IaC LUKS volume rows (`git_data_luks`, `inngest_redis_luks`, `registry`, `rehearsal_luks`, `rehearsal_inngest_luks`, `workspaces`, `workspaces_luks`): update `evidence` in-place to anchor `--cipher aes-xts-plain64 --key-size 512` while preserving all existing historical live-observation audit trails (`OBSERVED 2026-09-20 (#8296)`, `HONESTY NOTE`, `#13365`, `SUPERSEDED`), replace stale line-number coordinate `workspaces-cutover.sh:2030,2041` with a content anchor (`cq-cite-content-anchor-not-line-number`), leave `web_host.container_writable_layer` untouched (zero churn), keep all 8 LUKS rows at `pqc_status: "unverified"` (omitting `symmetric_key_bits`), and leave `disclosed_as` verbatim unchanged (CTO `T3` + CLO `T3-legal`).
- Run `python3 scripts/lint-encryption-posture.py --repo-sweep` and verify `0 failing checks -> PASS`.
- Run `bun test apps/keyward/worker/test/` to confirm Keyward act-1 PQ-hybrid coverage remains 100% green with zero regressions.
- Create the two tracked follow-up GitHub issues (per `wg-when-deferring-a-capability-create-a` and CTO `T1-r` / `T3` / CLO `T3-legal`, milestone `Phase 4: Validate + Scale`, verified labels `domain/engineering`, `type/security`, `priority/p2-medium`):
  1. **BYOK `"SBYK"` writer activation flip:** flip `BYOK_ENVELOPE_V1` ON by default (and remove the env gate) after the first green `verify-peer-deploy` release carrying `#13772` lands on both `web-1` and `web-2`.
  2. **Post-merge `workspaces_luks` live-measurement ledger flip:** after `#13772` merges and a live `workspaces-luks-verify.yml` run on `web-1` records `cipher=aes-xts-plain64 keysize=512`, promote `hcloud_volume.workspaces_luks` to `symmetric_key_bits: 256` + `pqc_status: "symmetric-256-grover-safe"` in a separate PR (keeping `web_host.container_writable_layer` at `unverified` until `web-2`'s `hcloud_volume.workspaces` is also live-measured).

### Files to Edit

1. `apps/web-platform/server/byok.ts` — Add 8-byte `"SBYK"` AAD-bound binary envelope header, `inspectByokEnvelope`, unconditional reader in `decryptKey`, fail-closed `"SBYK"` guard in `decryptKeyLegacy`, and `BYOK_ENVELOPE_V1` writer gate in `encryptKey`.
2. `apps/web-platform/test/byok.test.ts` — Add unit tests for `"SBYK"` round-trip, default unprefixed write + unconditional `"SBYK"` read, AAD tamper rejection, malformed/unknown header rejection, and `decryptKeyLegacy` `"SBYK"` refusal.
3. `apps/web-platform/infra/cloud-init-git-data.yml` — Pin `--cipher aes-xts-plain64 --key-size 512` on `cryptsetup luksFormat`.
4. `apps/web-platform/infra/cloud-init-inngest.yml` — Pin `--cipher aes-xts-plain64 --key-size 512` on `cryptsetup luksFormat`.
5. `apps/web-platform/infra/cloud-init-registry.yml` — Pin `--cipher aes-xts-plain64 --key-size 512` on `cryptsetup luksFormat`.
6. `apps/web-platform/infra/workspaces-cutover.sh` — Pin `--cipher aes-xts-plain64 --key-size 512` on `cryptsetup luksFormat`.
7. `apps/web-platform/infra/workspaces-luks-provision.sh` — Pin `--cipher aes-xts-plain64 --key-size 512` right after `--type luks2` on `cryptsetup luksFormat`.
8. `apps/web-platform/infra/git-data-luks.test.sh` — Update `A2 key-file-stdin` `sed` mutation string to match pinned `luksFormat`.
9. `apps/web-platform/infra/registry-luks.test.sh` — Update `A2 key-file-stdin` `sed` mutation string to match pinned `luksFormat`.
10. `apps/web-platform/infra/inngest-redis-luks.test.sh` — Update `T1.17f` `_exp_ops` line to match pinned `luksFormat`.
11. `apps/web-platform/infra/workspaces-luks-provision.test.sh` — Update `raw:` regex and `F_FORMAT` static pin to match pinned `luksFormat`.
12. `apps/web-platform/infra/luks-monitor.sh` — Single `cryptsetup status` capture, active `cipher`/`keysize` verification (`cipher_unreadable`, `cipher_weak`), `WL_CIPHER`/`WL_KEYSIZE` export, `cipher=... keysize=...` on `OK:` line before `boot_id=`.
13. `apps/web-platform/infra/workspaces-luks-emit.sh` — Add scrubbed `cipher` and `keysize` Sentry envelope tags.
14. `.github/workflows/workspaces-luks-verify.yml` — Classify `cipher_unreadable` (`unavailable`), `cipher_weak` (`posture`), add positive-control `cipher_verdict_absent` grep, page ops email on `posture`, add non-legal-falsification `posture` alarm arm.
15. `scripts/lib/web2-luks-rows.sh` — Preserve backward compatibility when `cipher`/`keysize` are absent while failing closed (`probe_cipher_weak`) when present and weak/asymmetric.
16. `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` — Add §5 triage rows for `cipher_unreadable`, `cipher_weak`, and `cipher_verdict_absent`.
17. `knowledge-base/engineering/operations/runbooks/web-host-replace.md` — Add `probe_cipher_weak` decode bullet alongside `probe_not_luks`/`probe_mount_source`/`probe_escrow`.
18. `apps/web-platform/infra/workspaces-luks-harness.sh` — Update `mon_prepare` (`:768`) `cryptsetup status` stub only, using unset-only `${MON_CIPHER-aes-xts-plain64}`, `${MON_KEYSIZE-512 bits}`, and `MON_STATUS_RC`.
19. `apps/web-platform/infra/luks-monitor.test.sh` — Add cipher/keysize (`bits` and `[bits]`), `cipher_unreadable`, `cipher_weak`, `MON_STATUS_RC` non-zero, P0-over-cipher precedence, sibling `(y)` OK-line regex parity, and Sentry tag assertions; update `EXPECTED_PASSES` / `LUKS_MONITOR_MIN_PASS` (preserving `-2` delta).
20. `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` — Update `READYZ_OK` / `READYZ_OK_13702` to multi-line logs with `OK: ... cipher=aes-xts-plain64 keysize=512`, `CLASSES`, `ops_email` grid, `(M)` parity + disjointness (`is_cipher_posture`), 6-class non-vacuity floor, `p_title` (`distinct -ge 5`) + `posture` non-legal-falsification test, dedicated `p_cipher_*` Guard 3 fixtures (preserving `p_ok` 5-key invariant) + `G3_EXPECTED_IDS` / count, and `WF_MIN_ASSERTIONS`.
21. `scripts/lib/encryption_posture/luks_cipher.py` — Upgrade Guard 4 (`MB-P7b`) with mandatory `f_errs` suppression to require explicit `--cipher aes-xts-plain64` and `--key-size 512`, and close `--` before `luksFormat`, `long_arg_opts` value skipping, and YAML block-scalar bypasses.
22. `scripts/lint-encryption-posture.test.sh` — Update passing and single-flag weak fixtures, add `MB-P7b` missing-flag, multi-invocation, and 3 bypass negative tests, update `MIN_CASES`.
23. `scripts/encryption-posture-ledger.json` — Anchor `BYOK_ENVELOPE_MAGIC` + `cipher.setAAD(header)` + `decipher.setAAD(header)` in `byok.encryption_envelope`, update the 7 IaC LUKS `evidence` strings (preserving audit trails, replacing stale line numbers with content anchors, leaving `web_host.container_writable_layer` untouched, keeping all 8 LUKS rows `unverified` per `T3`/`T3-legal`), and refresh `keyward.age_recovery_escrow` notes.

### Files to Create

None. (All deliverables extend existing modules, workflows, tests, and runbooks.)

## Alternative Approaches Considered

| Approach | Why Rejected |
|---|---|
| Re-implement Keyward `age1pq1` enforcement in `#13772` | Already merged in PR `#13760`; re-editing Keyward risks colliding with open slice B issues `#13762`, `#13889`, and `#13890`. |
| Enable `"SBYK"` BYOK envelope writing immediately on deploy without expand/contract gate | Disqualified by CTO `T1-r` and CPO Condition 1: sequential `web-1` -> `web-2` deploys and `ci-deploy.sh` rollback would cause `ByokLeaseError: decrypt_failed` user lockout on any newly written key. |
| Store BYOK envelope metadata in a new Postgres `encryption_algorithm` column (`key_version = 3`) | Unnecessary migration/RLS/RPC blast radius across 6 callers and 2 `SECURITY DEFINER` RPCs; overlaps with open `#2612` KMS envelope work (CTO `T1`). |
| Route `cipher_weak` into `is_at_rest_drift()` (`outcome_class=drift`) | Disqualified by CLO legal-alarm guardrail and CTO `T2-r`: `drift` files a P0 issue asserting published GDPR Art. 32 LUKS claims are FALSE, whereas published docs claim LUKS encryption (not AES-256-XTS specifically). |
| Flip all LUKS rows in `scripts/encryption-posture-ledger.json` to `symmetric-256-grover-safe` + `symmetric_key_bits: 256` inside `#13772` | Disqualified by CTO `T3`, CLO `T3-legal`, and `ADR-343` C1/§6: live pre-existing volumes are not reformatted and must be live-measured before flipping; flipping also weakens Guard 1 on four publicly-disclosed LUKS stores. |
| Build a separate `scripts/lint-luks-cipher.py` script instead of upgrading Guard 4 | Duplicates shell/YAML argv parsing already hardened in `scripts/lib/encryption_posture/luks_cipher.py` and contradicts `ADR-343`. |

**Deferred follow-ups (tracked explicitly via GitHub issues created in Phase 4, milestone `Phase 4: Validate + Scale`):**
1. **BYOK `"SBYK"` writer flip (`BYOK_ENVELOPE_V1` default ON + gate removal):** Re-evaluate immediately after the first green `verify-peer-deploy` release carrying `#13772` lands on both `web-1` and `web-2` (blocked by `#13772`).
2. **Post-merge `hcloud_volume.workspaces_luks` ledger flip (`symmetric_key_bits: 256`, `pqc_status: "symmetric-256-grover-safe"`):** Re-evaluate immediately after the first green post-merge `workspaces-luks-verify.yml` run on `web-1` records `cipher=aes-xts-plain64 keysize=512` (blocked by `#13772`).
3. **Already-tracked sibling work (cross-linked, not duplicated):** `#13762`/`#13889`/`#13890` (Keyward slice B host client & `ack-recovery` expected-hash flags), `#2612` (BYOK master-key KMS envelope), `#6897`/`#6923` (live posture probes on `git-data`, `inngest`, `registry`).

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - **BYOK decryption regression (`apps/web-platform/server/byok.ts`):** Hosted chat sessions (`agent-runner.ts` / `byok-lease.ts`), Codex runs (`codex-credential-provider.ts`), and connected third-party integrations (`app/api/services/route.ts`) fail with `"Authentication unavailable; retry shortly"`, locking a Soleur user out of their own AI workspace.
  - **False `workspaces-luks-verify` Article 32 alarm or `web2_marker` soak reset (`luks-monitor.sh` / `workspaces-luks-verify.yml` / `web2-luks-rows.sh`):** A `cryptsetup status` parsing regression triggers false P0 legal-claim-invalidation pages or deletes `web-2`'s `WORKSPACES_LUKS_CUTOVER_AT` soak marker, stalling multi-host resilience.
  - **Live LUKS format regression (`workspaces-cutover.sh` / `workspaces-luks-provision.sh` / `cloud-init-*.yml`):** A broken `cryptsetup luksFormat` flag syntax blocks fresh-boot provisioning of replacement hosts.
- **If this leaks, the user's data / credentials are exposed via:**
  - **BYOK envelope error leakage (`apps/web-platform/server/byok.ts`):** Malformed-header or AAD-verification error paths interpolating raw ciphertext/plaintext or `BYOK_ENCRYPTION_KEY` into logs or Sentry events.
  - **Unpinned / weak LUKS cipher on future volumes:** Relying on OS defaults without CI Guard 4 enforcement could allow a future formatter or OS upgrade to create an under-strength (<256-bit effective) LUKS volume holding customer workspaces, git repos, or Inngest job AOFs.
  - **Premature PQC over-claim:** Flipping unmeasured live LUKS rows in `scripts/encryption-posture-ledger.json` or editing `docs/legal/**` reproduces the `#6588`/`#10136` claim-vs-reality breach under GDPR Art. 5(1)(a)/5(2) and FTC §5.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Inherited unconditionally from Epic `#13780` brainstorm/spec (`USER_BRAND_CRITICAL=true`) because `apps/web-platform/server/byok.ts` sits directly on every user's stored API keys and `workspaces-luks-verify.yml` guards published GDPR Art. 32 encryption claims across sole-copy workspaces.
- **Plan-time & review-time gates:** `requires_cpo_signoff: true` (CPO sign-off obtained below as `APPROVED WITH CONDITIONS`, with all 4 conditions satisfied in this plan); `soleur:engineering:review:user-impact-reviewer` and `soleur:engineering:review:security-sentinel` will run at `soleur:review` time.

## Observability

```yaml
liveness_signal:
  what: "Daily workspaces-luks-verify scheduled check (including live cryptsetup status cipher=aes-xts-plain64 keysize=512 assertion on web-1) and Better Stack luks-monitor heartbeat"
  cadence: "daily (04:41 UTC GHA schedule + daily systemd luks-monitor.timer on web-1/web-2)"
  alert_target: "Sentry Crons monitor workspaces-luks-verify + Better Stack heartbeat + GitHub ci/luks-verify issue + ops email via notify-ops-email"
  configured_in: ".github/workflows/workspaces-luks-verify.yml (verify job + Sentry Crons check-in) and apps/web-platform/infra/luks-monitor.sh"

error_reporting:
  destination: "Sentry web-platform (jikigai-eu) via baked SOLEUR_SENTRY_DSN in /etc/default/luks-monitor (feature=workspaces-luks, op=workspaces-luks-drift with WL_CIPHER/WL_KEYSIZE tags) and Next.js server Sentry (byok-lease / api-keys)"
  fail_loud: "luks-monitor.sh logs 'FAIL (cipher_weak): ... cipher=<c> keysize=<k>' or 'FAIL (cipher_unreadable): ...' and emits fatal Sentry event; workspaces-luks-verify.yml emits outcome_class=posture|unavailable and files a labeled ci/luks-verify GitHub issue; byok.ts throws typed Error on malformed/unknown SBYK header or AAD mismatch (caught as ByokLeaseError cause=decrypt_failed)"

failure_modes:
  - mode: "Active LUKS mapper on web-1 uses cipher != aes-xts-plain64 or keysize != 512"
    detection: "In-host luks-monitor.sh parses cryptsetup status output and emits FAIL (cipher_weak) with WL_CIPHER and WL_KEYSIZE discriminating tags; workspaces-luks-verify.yml classifies outcome_class=posture"
    alert_route: "Sentry issue alert (feature=workspaces-luks, op=workspaces-luks-drift) + ops email + GitHub issue [ci/luks-verify] active LUKS cipher/keysize below AES-256-XTS floor on /mnt/data (priority/p1-high, type/security, luks/class-posture) + Sentry Crons error check-in"
  - mode: "cryptsetup status output missing or unparseable for cipher/keysize"
    detection: "In-host luks-monitor.sh emits FAIL (cipher_unreadable) with WL_CIPHER and WL_KEYSIZE discriminating tags; workspaces-luks-verify.yml classifies outcome_class=unavailable"
    alert_route: "Sentry issue alert (workspaces-luks-drift) + GitHub issue [ci/luks-verify] could not verify — nothing proven (luks/class-unavailable) + Sentry Crons error check-in"
  - mode: "Positive-control cipher=aes-xts-plain64 keysize=512 token absent from probe OK output"
    detection: "workspaces-luks-verify.yml grep -cE positive-control check fails closed with outcome_class=unavailable reason=cipher_verdict_absent"
    alert_route: "GitHub issue [ci/luks-verify] could not verify — nothing proven (luks/class-unavailable) + Sentry Crons error check-in"
  - mode: "Malformed or tampered SBYK BYOK envelope header or unsupported version/algorithm"
    detection: "apps/web-platform/server/byok.ts inspectByokEnvelope / decipher.setAAD throws synchronously; byok-lease.ts maps to ByokLeaseError(decrypt_failed) and reports to Sentry without logging secret bytes"
    alert_route: "Sentry web-platform error alert (byok-lease / agent-runner)"
  - mode: "Future PR adds an unpinned or weak cryptsetup luksFormat under apps/*/infra/"
    detection: "CI Layer A Guard 4 (scripts/lib/encryption_posture/luks_cipher.py MB-P7/MB-P7b) fails encryption-posture required check"
    alert_route: "GitHub PR required check failure blocking merge"

logs:
  where: "Host journald unit luks-monitor.service shipped by Vector to Better Stack Logs (source 2457081); GitHub Actions run logs for workspaces-luks-verify.yml; web-platform container stdout/stderr shipped to Better Stack"
  retention: "Better Stack Logs 30 days (hot + S3 archive); GitHub Actions run logs 90 days; Sentry events 90 days"

discoverability_test:
  command: "python3 scripts/lint-encryption-posture.py --repo-sweep"
  expected_output: "0 failing checks -> PASS"
```

## Encryption Posture

```yaml
at_rest:
  - store: hcloud_volume.git_data_luks
    mechanism: luks
    evidence: "apps/web-platform/infra/cloud-init-git-data.yml: cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - \"$DEV\" and cryptsetup luksOpen --key-file - \"$DEV\" git-data; key: random_password.git_data_luks + doppler_secret.git_data_luks_key (git-data-luks.tf). Live volume pre-dates pin; pqc_status stays unverified until live cipher probe (#6897)."
    defends_against: "a seized/RMA'd or snapshot-imaged git-data block volume; future formats pin AES-256-XTS (512-bit XTS key, Grover-safe)"
    does_not_defend: "a leaked credential, an app-layer read on the unlocked host, or joint seizure of root disk + volume while Doppler boot token remains baked (#8620/#13620)"
    disclosed_as: "docs/legal/privacy-policy.md:the passphrase is reachable through a credential held on the server that uses it, so the at-rest encryption does not by itself resist a compromise of that server"
    live_verification: "unavailable:no per-volume live cipher probe on git-data yet; tracked #6897"
  - store: hcloud_volume.inngest_redis_luks
    mechanism: luks
    evidence: "apps/web-platform/infra/cloud-init-inngest.yml: cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - \"$DEV\" and cryptsetup luksOpen --key-file - \"$DEV\" inngest-redis; key: random_password.inngest_redis_luks + doppler_secret.inngest_redis_luks_key (inngest-redis-luks.tf). Live volume pre-dates pin; pqc_status stays unverified until live cipher probe (#6923)."
    defends_against: "a seized, RMA'd, or snapshot-imaged Inngest Redis AOF volume; future formats pin AES-256-XTS (512-bit XTS key, Grover-safe)"
    does_not_defend: "a leaked credential, an app-layer read on the unlocked host, or sole-copy volume/passphrase loss (ADR-142/ADR-282)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:hourly SOLEUR_INNGEST_SERVER_PROBE verifies device id only, not crypto_LUKS cipher/keysize; tracked #6923"
  - store: hcloud_volume.registry
    mechanism: luks
    evidence: "apps/web-platform/infra/cloud-init-registry.yml: cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - \"$DEV\" and cryptsetup luksOpen --key-file - \"$DEV\" registry; key: random_password.registry_luks + doppler_secret.registry_luks_key (zot-registry.tf). Live volume pre-dates pin; pqc_status stays unverified until live cipher probe (#6923)."
    defends_against: "a seized/RMA'd or snapshot-imaged Zot OCI registry volume; future formats pin AES-256-XTS (512-bit XTS key, Grover-safe)"
    does_not_defend: "a leaked credential, an app-layer read on the unlocked live registry host, or exfiltration via a compromised zot process"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available"
  - store: hcloud_volume.workspaces
    mechanism: luks
    evidence: "apps/web-platform/infra/workspaces-luks-provision.sh: cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --label \"$LABEL_FORMATTING\" --uuid \"$_nu\" --key-file - \"$DEV\" and cryptsetup luksOpen; key: workspaces_luks_web (server.tf). Live web-2 volume pre-dates pin and runs older baked luks-monitor; pqc_status stays unverified until live cipher observation."
    defends_against: "a seized/RMA'd or snapshot-imaged web-2 workspace/worktree/transcript volume; future formats pin AES-256-XTS (512-bit XTS key, Grover-safe)"
    does_not_defend: "compromise of the serving host (#8624), weight-0 failover exposure (#12983), or historical pre-2026-12-07 root-disk residuals until next replace"
    disclosed_as: "docs/legal/privacy-policy.md:Encrypted workspace storage"
    live_verification: "available"
  - store: hcloud_volume.workspaces_luks
    mechanism: luks
    evidence: "apps/web-platform/infra/workspaces-cutover.sh: cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - \"$FRESH_DEV\" and cryptsetup luksOpen (mapper workspaces); live cryptsetup status cipher/keysize probe added in luks-monitor.sh + workspaces-luks-verify.yml (#13772). pqc_status stays unverified in #13772 until post-merge live workspaces-luks-verify.yml run confirms cipher=aes-xts-plain64 keysize=512 on web-1."
    defends_against: "a seized/RMA'd or snapshot-imaged web-1 workspace/worktree/transcript volume; future formats pin AES-256-XTS (512-bit XTS key, Grover-safe)"
    does_not_defend: "a leaked service-role credential, an RLS bypass, compromise of the serving host (#8624), or pre-2026-12-07 root-disk residuals until next replace"
    disclosed_as: "docs/legal/privacy-policy.md:Encrypted workspace storage"
    live_verification: "available"
  - store: byok.encryption_envelope
    mechanism: "app-layer-envelope:aes-256-gcm-hkdf-sha256"
    evidence: "apps/web-platform/server/byok.ts:const ALGORITHM = \"aes-256-gcm\" && hkdfSync(\"sha256\", && createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 }) && BYOK_ENVELOPE_MAGIC && cipher.setAAD(header) && decipher.setAAD(header)"
    defends_against: "a Supabase database dump or SQL read without Doppler-held 256-bit BYOK_ENCRYPTION_KEY, plus header tampering/algorithm confusion on SBYK-versioned rows; AES-256-GCM + HKDF-SHA256 provides ~128-bit post-quantum symmetric security under Grover"
    does_not_defend: "a compromised web-platform container holding BYOK_ENCRYPTION_KEY in process memory, V8 string internment after buffer-to-string conversion for SDK calls, or single-master-key KMS envelope rotation (tracked #2612); SBYK writer stays gated behind BYOK_ENVELOPE_V1=1 for one release cycle (expand/contract)"
    disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage"
    live_verification: "unavailable:code-verified app-layer envelope; master-key KMS envelope tracked #2612"
in_transit:
  - connection: "GitHub Actions runner -> web-1 (workspaces-luks-verify.yml over CF Tunnel SSH bridge)"
    enforced_at: ".github/workflows/workspaces-luks-verify.yml (.github/actions/cf-tunnel-ssh-bridge + apps/web-platform/infra/web-1-ssh-host-key.pub)"
    tls: "TLS 1.3 via Cloudflare Access tunnel (ssh.soleur.ai) + SSH-2 with pinned ECDSA-P256 host key (StrictHostKeyChecking yes)"
    cert_verification: "on"
    does_not_defend: "compromise of web-1 root or CI SSH private key; no new network connection introduced by #13772"
    disclosed_as: "not-publicly-claimed"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR is required. Every architectural boundary in `#13772` executes an already-accepted ADR:
- **`ADR-343` (Wave 0, `accepted`):** Explicitly mandates Wave 1.5 (`#13772`) pinning of all 5 `cryptsetup luksFormat` sites to `--cipher aes-xts-plain64 --key-size 512`, upgrading Layer A Guard 4 to mandatory pinning, keeping live volumes `unverified` until measured, and zero public PQC claims.
- **`ADR-004` (BYOK Encryption Model, `active`):** The 8-byte `"SBYK"` AAD-bound binary header extends the application-layer `AES-256-GCM` + `HKDF-SHA256` envelope without changing key derivation, master-key custody, or DB schema (an implementation addendum note in `ADR-004` is optional and not required for correctness; `byok.ts` TSDoc and `scripts/encryption-posture-ledger.json` record the wire format).
- **`ADR-119` / `ADR-263` / `ADR-341`:** Unchanged; `#13772` verifies `#13760`'s `ADR-341` 2026-12-08 amendment and adds read-only `cryptsetup status` cipher verification to the existing `ADR-119` daily probe.

### C4 views

No C4 model edit is required (verified by reading all three model files `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` and running `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13, Failed: 0, ALL TESTS PASSED`):
- **External human actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — no new human actor and no access-relationship change.
- **External systems / vendors checked:** `github`, `cloudflare`, `doppler`, `betterstack`, `sentry`, `resend`, `anthropic` — `#13772` rides existing `workspaces-luks-verify.yml` (no new workflow, no new Sentry cron monitor, no new Resend emitter, no new Better Stack source).
- **Containers / data stores checked:** `platform.webapp.api`, `platform.infra.supabase`, `platform.infra.hetzner`, `platform.infra.workspacesVolume`, `platform.infra.gitDataStore`, `platform.infra.inngestRedis`, `zotRegistry` — all already modeled; no new container, store, or network edge is introduced.
- **Embedded count parity:** `c4-count-parity.test.sh` verified 13/13 checks PASS (`20 workflows`, `14 GHA-schedule`, `29 cron monitors`, `14 Resend emitters`, `70 domain agents`), and `#13772` alters none of those counts.

## Guard Contract

### Guard 1 — Layer A Guard 4 Mandatory LUKS2 AES-256-XTS Pinning (`MB-P7b`)

**Property.** Every non-test `cryptsetup ... luksFormat` invocation under `apps/*/infra/` MUST explicitly pass `--cipher aes-xts-plain64` (or `-c aes-xts-plain64`) AND `--key-size 512` (or `-s 512`), failing Layer A closed if either flag is omitted or weak.

**Assembly.** `scripts/lib/encryption_posture/sweep.py` walks every IaC `mechanism: "luks"` row via `luks.py:check_luks_row()` AND performs a belt-and-suspenders sweep across every remaining file returned by `infra.py:find_infra_files()` (`apps/*/infra/**`), funneling every non-test file through the single chokepoint `scripts/lib/encryption_posture/luks_cipher.py:check_luks_cipher_flags()` -> `_extract_luksformat_invocations()` -> `_parse_cryptsetup_cipher_flags()` (covering shell scripts, wrapped commands `sudo`/`env`/`timeout`/`doppler run --`/`sh -c`, backslash continuations, and YAML runcmd strings/flow arrays/multiline blocks).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Omit `--cipher aes-xts-plain64` from a non-test `cryptsetup luksFormat --type luks2 --key-size 512 "$DEV"` invocation (keeping `--key-size 512`) | RED |
| 2 | Omit `--key-size 512` from a non-test `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 "$DEV"` invocation (keeping `--cipher`) | RED |
| 3 | Append a SECOND `cryptsetup luksFormat --type luks2 --key-file - "$DEV"` invocation (missing both flags) after a compliant first invocation in the same file | RED |
| 4 | Delete the `# MUTATION-TARGET: MB-P7b` block in `scripts/lib/encryption_posture/luks_cipher.py` (dispatch vacuity check: missing-flag fixture must flip from FAIL to PASS under mutation) | RED |
| 5 | Bypass attempt via `cryptsetup -- luksFormat "$DEV"`, `cryptsetup luksFormat --label --cipher=aes-xts-plain64 --subsystem --key-size=512 "$DEV"`, or folded YAML `content: >-` unpinned `luksFormat` | RED |

### Guard 2 — Live LUKS Active Cipher/Keysize Probe & Workflow Classification Parity

**Property.** Every live `luks-monitor.sh` run on `/dev/mapper/workspaces` MUST verify active `cipher == aes-xts-plain64` and `keysize == 512` from `cryptsetup status`, classify parse faults as `unavailable` (`cipher_unreadable`) and cipher-floor regressions as non-legal-falsification `posture` (`cipher_weak`), and fail closed in `workspaces-luks-verify.yml` if the `OK:` line omits the verified cipher/keysize tokens.

**Assembly.** Host-side probe `apps/web-platform/infra/luks-monitor.sh` (single `cryptsetup status "$MAPPER_NAME"` chokepoint -> `emit_and_die` -> `workspaces-luks-emit.sh` Sentry tags + `OK:` log line) paired with `.github/workflows/workspaces-luks-verify.yml` (`is_probe_integrity()` / `is_cipher_posture()` / `is_at_rest_drift()` classifier + positive-control `grep -cE` on `$probe_log` + `ops_email` / alarm step), `scripts/lib/web2-luks-rows.sh` (`w2l_probe_verdict` / `row_green`), and mechanical parity suites `apps/web-platform/infra/luks-monitor.test.sh` + `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` Sections `(M)` and `(N)`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Stub `cryptsetup status` to report `cipher: aes-cbc-essiv:sha256` or `keysize: 256 bits` -> `luks-monitor.sh` exits 1 (`cipher_weak`) and `workspaces-luks-verify.yml` emits `outcome_class=posture` (NOT `pass`, NOT `drift`) | RED |
| 2 | Stub `cryptsetup status` to omit `cipher:` or `keysize:` (or emit `keysize: unknown`) -> `luks-monitor.sh` exits 1 (`cipher_unreadable`) and `workspaces-luks-verify.yml` emits `outcome_class=unavailable` | RED |
| 3 | Strip `cipher=aes-xts-plain64 keysize=512` from `$probe_log` while `luks-monitor.sh` exits 0 with valid `SOLEUR_WORKSPACES_READYZ` -> `workspaces-luks-verify.yml` positive-control grep fails closed (`outcome_class=unavailable`, `reason=cipher_verdict_absent`) | RED |
| 4 | Add a SECOND `emit_and_die` reason in `luks-monitor.sh` (or remove `cipher_weak` from `is_cipher_posture()` / remove its row from `workspaces-luks-cutover-6604.md`) -> `workspaces-luks-verify-workflow.test.sh` parity gate `(M)` / `(N)` fails closed | RED |
| 5 | Feed `web2-luks-rows.sh` a newer `OK:` probe row carrying `cipher=aes-cbc-essiv` (after an older compliant row) -> `w2l_probe_verdict` returns `RED reason=probe_cipher_weak` | RED |

### Guard 3 — BYOK `"SBYK"` Envelope Integrity & Layer A Guard 3b Anchor Pin

**Property.** Every `"SBYK"`-prefixed BYOK ciphertext MUST authenticate its 8-byte version/algorithm header via AES-GCM AAD (`setAAD(header)`), fail closed on malformed/unknown headers or legacy-v1 invocation without falling back to unprefixed decryption, and remain anchored in `scripts/encryption-posture-ledger.json` via Layer A Guard 3b.

**Assembly.** Single cryptographic chokepoint `apps/web-platform/server/byok.ts` (`inspectByokEnvelope`, `encryptKey`, `decryptKey`, `decryptKeyLegacy`), tested by `apps/web-platform/test/byok.test.ts` and statically anchored in `scripts/encryption-posture-ledger.json` (`byok.encryption_envelope` `at_rest.evidence`) -> `scripts/lib/encryption_posture/guards_pqc.py:check_app_layer_envelope()` (`MB-P6`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip 1 bit in header bytes `4..7` (version, algId, or reserved) of a `"SBYK"` ciphertext or strip the 8-byte header -> `decryptKey` throws (GCM AAD / header check; zero silent fallback to unprefixed v2) | RED |
| 2 | Pass a `"SBYK"`-prefixed ciphertext to `decryptKeyLegacy` -> throws fail-closed before `createDecipheriv` | RED |
| 3 | Remove `BYOK_ENVELOPE_MAGIC`, `cipher.setAAD(header)`, or `decipher.setAAD(header)` from `apps/web-platform/server/byok.ts` (or comment them out) -> `scripts/lint-encryption-posture.py --repo-sweep` Guard 3b (`MB-P6`) fails closed | RED |
| 4 | Supply a SECOND `"SBYK"` envelope with an unknown `version=0x02` or unknown `algId=0x02` after a valid `v1/alg1` envelope -> `inspectByokEnvelope` and `decryptKey` both throw fail-closed | RED |

### Guard 4 — `ci/luks-verify` issue lifecycle

**Property.** No `ci/luks-verify` issue is filed without a real non-pass verdict (or producer crash/skip/cancel failing closed to `unavailable`), every class uses a distinct title dedupe key and `luks/class-*` label so severity and legal-consequence semantics never bleed across classes, green runs neither file nor auto-close issues (operator closes after remediation per runbook §5), and `posture` never triggers GDPR Art. 32 falsification language.

**Assembly.**

| step | verdict | `if:` (verbatim) | reachable when the producer is skipped, crashed or cancelled | title predicate | test that runs it |
|---|---|---|---|---|---|
| `File or update the ci/luks-verify alarm issue` (`verify` job) | `drift` | `${{ always() && (github.event_name == 'schedule' \|\| inputs.alarm_selftest) && (steps.reassert.outcome != 'success' \|\| steps.reassert.outputs.outcome_class != 'pass') }}` | Yes (fails closed to `unavailable` when `OUTCOME_CLASS` is empty) | `[ci/luks-verify] at-rest drift on /mnt/data` (exact title dedupe via `jq` `select(.title == $t)`) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`alarm_drive` + distinct-title + dedupe + label re-assert) |
| `File or update the ci/luks-verify alarm issue` (`verify` job) | `readiness` (`workspace_count_shortfall`) | `${{ always() && (github.event_name == 'schedule' \|\| inputs.alarm_selftest) && (steps.reassert.outcome != 'success' \|\| steps.reassert.outputs.outcome_class != 'pass') }}` | Yes (fails closed to `unavailable` when empty) | `[ci/luks-verify] workspace count shortfall on /mnt/data` (exact title dedupe) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`alarm_drive` p0 shortfall + distinct-title) |
| `File or update the ci/luks-verify alarm issue` (`verify` job) | `readiness` (other) | `${{ always() && (github.event_name == 'schedule' \|\| inputs.alarm_selftest) && (steps.reassert.outcome != 'success' \|\| steps.reassert.outputs.outcome_class != 'pass') }}` | Yes (fails closed to `unavailable` when empty) | `[ci/luks-verify] readiness fault on /mnt/data` (exact title dedupe) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`alarm_drive` p1 readiness + distinct-title) |
| `File or update the ci/luks-verify alarm issue` (`verify` job) | `posture` (`cipher_weak`) | `${{ always() && (github.event_name == 'schedule' \|\| inputs.alarm_selftest) && (steps.reassert.outcome != 'success' \|\| steps.reassert.outputs.outcome_class != 'pass') }}` | Yes (fails closed to `unavailable` when empty) | `[ci/luks-verify] active LUKS cipher/keysize below AES-256-XTS floor on /mnt/data` (exact title dedupe) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`alarm_drive` `posture` + distinct-title `>= 5` + non-legal-falsification body check) |
| `File or update the ci/luks-verify alarm issue` (`verify` job) | `selftest` | `${{ always() && (github.event_name == 'schedule' \|\| inputs.alarm_selftest) && (steps.reassert.outcome != 'success' \|\| steps.reassert.outputs.outcome_class != 'pass') }}` | Yes (fails closed to `unavailable` when empty) | `[ci/luks-verify] SELF-TEST — ignore` (exact title dedupe) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`alarm_drive` `selftest`) |
| `File or update the ci/luks-verify alarm issue` (`verify` job) | `unavailable` (or empty/`*`) | `${{ always() && (github.event_name == 'schedule' \|\| inputs.alarm_selftest) && (steps.reassert.outcome != 'success' \|\| steps.reassert.outputs.outcome_class != 'pass') }}` | Yes (`always()` + empty-class fallback to `unavailable`) | `[ci/luks-verify] could not verify — nothing proven` (exact title dedupe) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`alarm_drive` `unavailable` + empty-class fail-closed) |
| `File or update the web-2 marker issue` (`web2_marker` job) | `red` / `red_delete_failed` | `${{ always() && github.event_name == 'schedule' && (steps.marker.outcome != 'success' \|\| (steps.marker.outputs.outcome != 'green' && steps.marker.outputs.outcome != 'not_live')) }}` | Yes (fails closed to `unavailable` when empty) | `[ci/luks-verify-web2] web-2 LUKS evidence is RED` (exact title dedupe) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`web2` marker alarm tests) |
| `File or update the web-2 marker issue` (`web2_marker` job) | `unavailable` (or empty/`*`) | `${{ always() && github.event_name == 'schedule' && (steps.marker.outcome != 'success' \|\| (steps.marker.outputs.outcome != 'green' && steps.marker.outputs.outcome != 'not_live')) }}` | Yes (`always()` + empty-class fallback to `unavailable`) | `[ci/luks-verify-web2] could not judge web-2 - nothing proven` (exact title dedupe) | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (`web2` marker alarm tests) |
| Close path (all `ci/luks-verify` classes) | Manual operator close after remediation (`runbook §5`; zero auto-close steps by design) | N/A (deliberately no auto-close step; anti-spam bound comments only when `reason=<x>` changes) | N/A | N/A | `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (anti-spam dedupe + green-pass silence assertions) |

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `always()` from `File or update the ci/luks-verify alarm issue` `if:` -> step becomes unreachable when `reassert` fails/crashes/cancels; `workspaces-luks-verify-workflow.test.sh` reachability check fails | RED |
| 2 | Share `[ci/luks-verify] at-rest drift on /mnt/data` as the `posture` title (dropping distinct title predicate) -> `distinct -ge 5` title check and non-legal-falsification body assertion fail | RED |
| 3 | Route `cipher_weak` into `is_at_rest_drift()` (or omit `posture)` from the `:851` body `case` block / `ops_email` `if:`) -> Section `(M)` disjointness check, `ops_email` truth table, and `posture` alarm assertions fail | RED |
| 4 | Make `File or update the ci/luks-verify alarm issue` fire when `steps.reassert.outcome == 'success' && steps.reassert.outputs.outcome_class == 'pass'` -> green-pass silence check fails | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13772] Upgrade `apps/keyward/bin/keyward-admin.ts` (`AGE_RECIPIENT_RE`, `keygen`, `ackRecovery`) and `apps/keyward/worker/src/label-do.js` to support and default to PQ-hybrid `age` recipients (`mlkem768x25519` / `age1pq1...`, `age` v1.3+), updating unit tests in `apps/keyward/worker/test/`." | Phase 4 (Keyward PR `#13760` verification & ledger hygiene) | descoped — justification: already merged on `origin/main` in PR `#13760` (`2026-12-08T21:44:20Z`) and explicitly superseded by the 2026-12-08 coordination note on `#13772` ("Once `#13760` merges, `#13772` should verify its Keyward act-1 coverage against the ledger and focus execution on LUKS2 explicit `--cipher aes-xts-plain64 --key-size 512` pinning, live cipher verification in `workspaces-luks-verify.yml`, and BYOK envelope versioning"); remaining slice B work lives in `#13762`, `#13889`, and `#13890`. |
| 2 | "[issue #13772 coordination note] Once `#13760` merges, `#13772` should verify its Keyward act-1 coverage against the ledger" | Phase 4 / `scripts/encryption-posture-ledger.json` (`keyward.age_recovery_escrow`) + `bun test apps/keyward/worker/test/` | mapped |
| 3 | "[issue #13772] Pin `--cipher aes-xts-plain64 --key-size 512` in `workspaces-cutover.sh`, `workspaces-luks-provision.sh`, `cloud-init-git-data.yml`, `cloud-init-inngest.yml`, and `cloud-init-registry.yml`." | Phase 2 / Files to Edit #3–#7 (+ companion test pins #8–#11) | mapped |
| 4 | "[issue #13772] Extend `.github/workflows/workspaces-luks-verify.yml` to verify active cipher & key size (`cryptsetup status`) on live volumes." | Phase 3 / Files to Edit #12–#19 (`luks-monitor.sh`, `workspaces-luks-emit.sh`, `workspaces-luks-verify.yml`, `web2-luks-rows.sh`, runbook, tests) | mapped |
| 5 | "[issue #13772] Add an explicit version/algorithm prefix contract in `apps/web-platform/server/byok.ts` preserving full backward compatibility with existing stored rows (`decryptKey` + `decryptKeyLegacy`)." | Phase 1 / Files to Edit #1–#2 (`byok.ts`, `byok.test.ts`) + Phase 4 follow-up writer-flip issue (`T1-r`) | mapped |
| 6 | "[issue #13772] Update `scripts/encryption-posture-ledger.json` with verified `symmetric_key_bits: 256` and Keyward PQ-hybrid `age_r` evidence." | Phase 4 / Files to Edit #22 (`scripts/encryption-posture-ledger.json`) + post-merge `workspaces_luks` live-measurement flip issue | mapped (constrained by CTO `T3` + CLO `T3-legal` + `ADR-343` C1: LUKS rows update `evidence` and stay `unverified` until live `cryptsetup status` measurement lands post-merge; `byok.encryption_envelope` retains `256` with new anchors; `keyward.age_recovery_escrow` verified `hybrid-pqc`) |
| 7 | "[ADR-343 / Epic #13780] Ship unconditional weak-flag rejection (`MB-P7`) now and unconditional mandatory-flag pinning in `#13772`." | Phase 2 / Files to Edit #20–#21 (`scripts/lib/encryption_posture/luks_cipher.py` `MB-P7b`, `scripts/lint-encryption-posture.test.sh`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1: `apps/web-platform/server/byok.ts`, `apps/web-platform/test/byok.test.ts` | asks 5 ("Add an explicit version/algorithm prefix contract in `apps/web-platform/server/byok.ts` preserving full backward compatibility with existing stored rows (`decryptKey` + `decryptKeyLegacy`)") | asked |
| Phase 1: `BYOK_ENVELOPE_V1` two-phase expand/contract gate + follow-up flip issue | — | inferred — justification: CTO ruling `T1-r` and CPO Condition 1 require zero `decrypt_failed` lockout across sequential `web-1` -> `web-2` deploys (`web-platform-release.yml`) and one-step `ci-deploy.sh` rollback under `single-user incident` threshold. |
| Phase 2: 5 `cryptsetup luksFormat` production files (`cloud-init-{git-data,inngest,registry}.yml`, `workspaces-cutover.sh`, `workspaces-luks-provision.sh`) | asks 3 ("Pin `--cipher aes-xts-plain64 --key-size 512` in `workspaces-cutover.sh`, `workspaces-luks-provision.sh`, `cloud-init-git-data.yml`, `cloud-init-inngest.yml`, and `cloud-init-registry.yml`") | asked |
| Phase 2: 4 companion LUKS test files (`git-data-luks.test.sh`, `registry-luks.test.sh`, `inngest-redis-luks.test.sh`, `workspaces-luks-provision.test.sh`) | — | inferred — justification: existing exact-string `sed` mutations and closed-world snapshots pin the old unpinned `luksFormat` argv and will fail CI unless updated in lockstep. |
| Phase 2: `scripts/lib/encryption_posture/luks_cipher.py` (`MB-P7b`) + `scripts/lint-encryption-posture.test.sh` | asks 7 ("unconditional mandatory-flag pinning in `#13772`" in `ADR-343`) | asked |
| Phase 3: `apps/web-platform/infra/luks-monitor.sh`, `workspaces-luks-emit.sh`, `.github/workflows/workspaces-luks-verify.yml` | asks 4 ("Extend `.github/workflows/workspaces-luks-verify.yml` to verify active cipher & key size (`cryptsetup status`) on live volumes") | asked |
| Phase 3: `posture` outcome class (`is_cipher_posture`), `scripts/lib/web2-luks-rows.sh`, `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md`, harness/workflow tests | — | inferred — justification: CLO legal-alarm guardrail + CTO `T2-r` forbid routing `cipher_weak` to `drift` (false GDPR Art. 32 escalation); `workspaces-luks-verify-workflow.test.sh` Sections `(M)` and `(N)` mechanically enforce classifier + runbook parity; `web2-luks-rows.sh` prevents `web2_marker` soak reset on web-2's older baked monitor. |
| Phase 4: `scripts/encryption-posture-ledger.json` + Keyward test verification + post-merge `workspaces_luks` flip issue | asks 2 & 6 ("verify its Keyward act-1 coverage against the ledger" / "Update `scripts/encryption-posture-ledger.json`") | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `.github`, `scripts` (plus 2 runbook docs under `knowledge-base`)
- Planned files: 23 | Estimated changed lines: ~540
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (all three tracks share `scripts/encryption-posture-ledger.json` and Wave 1.5 `#13772` closure, staying under every split threshold: 3 subsystem roots < 4, 23 files <= 25, ~540 lines <= 800).

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (Keyward PQ-hybrid verification):** `bun test apps/keyward/worker/test/` passes 100%, verifying `AGE_RECIPIENT_RE` (`age1pq1` + 1952 bech32), `keygen -pq`, `LIMITS.maxAgeRBytes = 4096`, `maxBodyBytes = 8192`, and `ackRecoveryCore`; `scripts/encryption-posture-ledger.json` `keyward.age_recovery_escrow` accurately cites PR `#13760`, `#13762`, `#13889`, `#13890` with `pqc_status: "hybrid-pqc"` and `disclosed_as: "not-publicly-claimed"`.
- [ ] **AC2 (LUKS2 explicit AES-256-XTS pinning):** All 5 production `cryptsetup luksFormat` sites (`apps/web-platform/infra/workspaces-cutover.sh`, `workspaces-luks-provision.sh`, `cloud-init-git-data.yml`, `cloud-init-inngest.yml`, `cloud-init-registry.yml`) explicitly pass `--cipher aes-xts-plain64 --key-size 512` immediately after `--type luks2`; all 3 user-data budget scripts (`git-data-userdata-budget.sh`, `inngest-userdata-budget.sh`, `registry-userdata-budget.sh`) pass above their headroom floors; zero live volumes are reformatted.
- [ ] **AC3 (Layer A Guard 4 mandatory pinning `MB-P7b`):** `scripts/lib/encryption_posture/luks_cipher.py:check_luks_cipher_flags()` fails closed when any non-test `cryptsetup ... luksFormat` under `apps/*/infra/` omits `--cipher` or `--key-size` (or passes weak values), with `# MUTATION-TARGET: MB-P7b` mutation proof and updated `MIN_CASES` passing in `scripts/lint-encryption-posture.test.sh`, and `python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0 (`0 failing checks -> PASS`).
- [ ] **AC4 (Live LUKS active cipher/keysize verification):** `apps/web-platform/infra/luks-monitor.sh` captures `cryptsetup status "$MAPPER_NAME"` once at Step 2 (`if status_out=...`), parses `cipher:` and `keysize:` via EOF-draining `awk` (supporting `512 bits` and `512 [bits]`), exports scrubbed `WL_CIPHER`/`WL_KEYSIZE` tags to `workspaces-luks-emit.sh` (30 total tags), defers `emit_and_die cipher_unreadable` (`unavailable`) and `emit_and_die cipher_weak` (`posture`) to Step 6b (after P0 `drift` and P0/P1 readiness, before heartbeat push), and prints `cipher=aes-xts-plain64 keysize=512` before `boot_id=` on the `OK:` line.
- [ ] **AC5 (Workflow non-legal-falsification `posture` class & `web2_marker` compat):** `.github/workflows/workspaces-luks-verify.yml` classifies `cipher_weak` via `is_cipher_posture()` (disjoint from `is_at_rest_drift()` and `is_probe_integrity()`) into `outcome_class=posture` (`priority/p1-high`, `type/security`, `action-required`, `ci/luks-verify`, `luks/class-posture`, ops-email paged, Sentry Crons error check-in, body omitting `"Legal consequence"` and `"Article 32 claim is FALSE"`), asserts `cipher=aes-xts-plain64 keysize=512` via tightened positive-control grep (`cipher_verdict_absent` -> `unavailable`), `scripts/lib/web2-luks-rows.sh` shares one `cipher_ok` jq predicate tolerating absent `cipher`/`keysize` while failing closed (`probe_cipher_weak`) if present and weak/asymmetric, and `workspaces-luks-cutover-6604.md` §5 documents all 3 new reasons (`workspaces-luks-verify-workflow.test.sh` Sections `(M)` and `(N)` green).
- [ ] **AC6 (BYOK envelope versioning & rollback-safe rollout):** `apps/web-platform/server/byok.ts` exports `BYOK_ENVELOPE_MAGIC` (`"SBYK" as const`), `BYOK_ENVELOPE_HEADER_LENGTH`, `BYOK_ENVELOPE_VERSION`, `BYOK_ENVELOPE_ALGORITHMS`, and `inspectByokEnvelope`; `decryptKey()` unconditionally reads and AAD-verifies `"SBYK"` envelopes (`decipher.setAAD(header)` before `update()`, 12-byte IV check, exhaustive algorithm dispatch) while transparently decrypting unprefixed v2 rows; `decryptKeyLegacy()` rejects `"SBYK"` envelopes fail-closed while preserving v1 raw decryption; `encryptKey()` preserves `{ encrypted, iv, tag }` return shape and emits `"SBYK"` AAD-bound envelopes (`cipher.setAAD(header)` before `update()`, zero-initialized `Buffer.alloc(8)`) when `process.env.BYOK_ENVELOPE_V1 === "1"` (read dynamically at call time, default OFF in `#13772` per CTO `T1-r`).
- [ ] **AC7 (Ledger & legal standing conditions):** `scripts/encryption-posture-ledger.json` anchors `BYOK_ENVELOPE_MAGIC`, `cipher.setAAD(header)`, and `decipher.setAAD(header)` in `byok.encryption_envelope`, updates the 7 IaC LUKS `evidence` strings (preserving live-observation audit trails, replacing stale line numbers with content anchors, leaving `web_host.container_writable_layer` untouched), keeps all 8 LUKS rows at `pqc_status: "unverified"` (omitting `symmetric_key_bits`), and makes ZERO edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `knowledge-base/legal/art30-reverification-triggers.yml`, `AGENTS.md`, `plugins/soleur/skills/`, or upstream `goSprinto` files in `gdpr-gate`.
- [ ] **AC8 (Deferred follow-up tracking):** Two follow-up GitHub issues created in milestone `Phase 4: Validate + Scale` (labels `domain/engineering`, `type/security`, `priority/p2-medium`, blocked by `#13772`): (1) activate `"SBYK"` BYOK writer by default after first green `verify-peer-deploy` release carrying `#13772`, and (2) promote `hcloud_volume.workspaces_luks` to `symmetric_key_bits: 256` / `symmetric-256-grover-safe` after live post-merge `workspaces-luks-verify.yml` confirms `cipher=aes-xts-plain64 keysize=512` on `web-1`.

### Non-Functional Requirements

- [ ] Zero plaintext API keys, raw ciphertext bytes, `BYOK_ENCRYPTION_KEY`, LUKS passphrases, or workspace directory names appear in any error message, log line, or Sentry event.
- [ ] `apps/web-platform` type-checks cleanly (`cd apps/web-platform && ./node_modules/.bin/next typegen && ./node_modules/.bin/tsc --noEmit`) with strict TypeScript compliance (`soleur:typescript-node`).
- [ ] Zero downtime, zero DB schema migration, zero live LUKS volume reformatting, and one-step rollback safety preserved across `web-1` and `web-2`.

### Quality Gates

- [ ] Targeted unit and integration suites pass locally (`byok.test.ts`, `byok-buffer-refactor.test.ts`, `byok-lease.test.ts`, `codex-credential-provider.test.ts`, `apps/keyward/worker/test/`, `luks-monitor.test.sh`, `workspaces-luks-verify-workflow.test.sh`, `workspaces-luks-freeze.test.sh`, `fresh-boot-parity.test.sh`, `vector-pii-scrub.test.sh`, `web2-luks-live-6931.test.sh`, `git-data-luks.test.sh`, `registry-luks.test.sh`, `inngest-redis-luks.test.sh`, `workspaces-luks-provision.test.sh`, `lint-encryption-posture.py --repo-sweep`, and `lint-encryption-posture.test.sh` — relying on CI for heavy full mutation batteries if host is contended per operator constraint).
- [ ] `guard-vacuity-floor.test.sh` passes on all modified test scripts (`luks-monitor.test.sh`, `workspaces-luks-verify-workflow.test.sh`, `lint-encryption-posture.test.sh`).
- [ ] Code review panel (including `user-impact-reviewer`, `security-sentinel`, `typescript-reviewer`) approves with zero unresolved P0/P1 findings.

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled on all technical forks (`T1`, `T1-r`, `T2`, `T2-r`, `T3`, `T4`, persisted in `knowledge-base/project/specs/feat-one-shot-13772-pqc-keyward-luks-byok/decision-challenges.md`):
- `T1` + `T1-r`: 8-byte `"SBYK"` AAD-bound binary header inside `encrypted: Buffer` with unconditional reader in `decryptKey()`, fail-closed `"SBYK"` rejection in `decryptKeyLegacy()`, and synchronous `BYOK_ENVELOPE_V1 === "1"` writer gate (default OFF for one release cycle) to eliminate split-version deploy skew and rollback lockout.
- `T2` + `T2-r`: Single `cryptsetup status` capture in `luks-monitor.sh` enforcing exact `aes-xts-plain64` + `512`, `cipher_unreadable` -> `unavailable`, `cipher_weak` -> dedicated non-legal-falsification `posture` class (`is_cipher_posture()`, ops-email paged, `priority/p1-high`, `type/security`, `luks/class-posture`), `cipher=`/`keysize=` placed before `boot_id=` on `OK:` line, and backward-compatible `web2-luks-rows.sh` parser.
- `T3`: Keep all 7 LUKS volume rows + `web_host.container_writable_layer` at `pqc_status: "unverified"` (omitting `symmetric_key_bits`) until live `cryptsetup status` observation lands post-merge.
- `T4`: Upgrade Layer A Guard 4 (`luks_cipher.py`) to mandatory explicit `--cipher` + `--key-size` pinning under non-colliding `MB-P7b`, and anchor `BYOK_ENVELOPE_MAGIC` + `cipher.setAAD(header)` + `decipher.setAAD(header)` in `byok.encryption_envelope` via existing Guard 3b (`MB-P6`).

### Legal (CLO)

**Status:** reviewed
**Assessment:** Issued binding legal-posture ruling `T3-legal` and Phase 2.5 assessment:
- Confirmed zero Art. 30 amendment, zero Art. 9 special-category concern, zero Chapter V transfer, and zero legal-doc edits required OR permitted (`docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, and `knowledge-base/legal/art30-reverification-triggers.yml` strictly untouched).
- Required all 8 LUKS store rows (6 live + 2 rehearsal) to stay `pqc_status: "unverified"` with `symmetric_key_bits` omitted and `disclosed_as` unchanged in `#13772` (avoiding premature Guard 1 tier relaxation and enforcing `ADR-343` C1 weakest-row parity on `web_host.container_writable_layer`).
- Raised P1 legal-alarm guardrail forbidding `cipher_weak` from routing to `is_at_rest_drift()` (false GDPR Art. 32 counsel-trigger (3) escalation) — resolved via CTO ruling `T2-r` (`outcome_class=posture`).
- Confirmed no legal specialist delegation (`legal-compliance-auditor` / `legal-document-generator`) is needed.

### Product (CPO)

**Status:** reviewed
**Assessment:** Plan-time CPO sign-off (required per `brand_survival_threshold: single-user incident`): **`APPROVED WITH CONDITIONS`** — all four CPO conditions are satisfied in this plan:
1. BYOK backward compatibility & rollback safety -> satisfied by CTO `T1` + `T1-r` (two-phase expand/contract `BYOK_ENVELOPE_V1` gate, zero DB/UI migration).
2. `luks-monitor.sh` / `workspaces-luks-verify.yml` false-page & `web2_marker` isolation -> satisfied by CTO `T2` + `T2-r` (`cipher_unreadable` -> `unavailable`, `cipher_weak` -> `posture`, additive `OK:` tokens before `boot_id=`, tolerant `web2-luks-rows.sh`).
3. Keyward scope boundary & ledger hygiene -> satisfied by Phase 4 (zero Keyward code edits; stale `#13772` notes cleaned from `keyward.age_recovery_escrow`).
4. Zero live reformatting & zero public claims -> satisfied by Phase 2 (`luksFormat` future-only) and CLO `T3-legal` (`disclosed_as` unchanged / `not-publicly-claimed`).

*(Product/UX Gate Tier: **NONE** — mechanical UI-surface override checked against all 23 planned files in `Files to Edit`; zero UI/component/page files touched.)*

## Test Scenarios

*(Operator constraint: run fast targeted unit/contract suites locally; rely on CI for heavy full mutation batteries when the host is contended.)*

### Acceptance Tests (RED phase targets)

- **`[unit]` BYOK `"SBYK"` versioned envelope round-trip (`apps/web-platform/test/byok.test.ts`):** Given `BYOK_ENVELOPE_V1=1`, when `encryptKey(plaintext, userId)` runs, then `encrypted.subarray(0, 4)` equals `"SBYK"`, `inspectByokEnvelope(encrypted)` returns `{ version: 1, algorithmId: 1, algorithm: "aes-256-gcm-hkdf-sha256" }`, and `decryptKey(encrypted, iv, tag, userId)` returns `Buffer.from(plaintext, "utf8")` even after `BYOK_ENVELOPE_V1` is unset.
- **`[unit]` BYOK default expand-phase write compatibility (`apps/web-platform/test/byok.test.ts`):** Given `BYOK_ENVELOPE_V1` is unset, when `encryptKey(plaintext, userId)` runs, then `inspectByokEnvelope(encrypted)` returns `null` (unprefixed ciphertext readable by pre-`#13772` replicas) and `decryptKey(encrypted, iv, tag, userId)` returns the plaintext.
- **`[unit]` BYOK backward compatibility for pre-envelope v2 and legacy v1 (`apps/web-platform/test/byok.test.ts`):** Given raw `createCipheriv("aes-256-gcm", ...)` ciphertexts without `"SBYK"` header (both HKDF v2 and raw master-key v1), when `decryptKey` / `decryptKeyLegacy` run, then both decrypt identically to pre-`#13772` behavior.
- **`[unit]` Guard 4 mandatory explicit LUKS cipher/keysize pinning (`scripts/lint-encryption-posture.test.sh`):** Given a non-test `apps/*/infra/` file containing `cryptsetup luksFormat --type luks2 --key-file - "$DEV"` (missing `--cipher`, missing `--key-size`, or both, including as a second invocation after a compliant first), when `lint-encryption-posture.py --repo-sweep` runs, then it exits 1 with an explicit `omits explicit --cipher` / `omits explicit --key-size` FAIL line, and deleting `# MUTATION-TARGET: MB-P7b` flips that fixture from FAIL to PASS.
- **`[unit]` Live `luks-monitor.sh` active cipher/keysize pass (`apps/web-platform/infra/luks-monitor.test.sh`):** Given `cryptsetup status workspaces` outputs `cipher:  aes-xts-plain64` and `keysize: 512 bits` (and in a second case `keysize: 512 [bits]`), when `luks-monitor.sh` runs, then it exits 0 and emits `OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable cipher=aes-xts-plain64 keysize=512 boot_id=<id>)`.
- **`[unit]` Live `luks-monitor.sh` weak cipher / keysize rejection (`apps/web-platform/infra/luks-monitor.test.sh`):** Given `cryptsetup status workspaces` outputs `cipher:  aes-cbc-essiv:sha256` (or `keysize: 256 bits`, or `keysize: 5120 bits`), when `luks-monitor.sh` runs, then it exits 1 with `FAIL (cipher_weak): ... cipher=... keysize=...` and emits a Sentry envelope carrying `"cipher"` and `"keysize"` tags.
- **`[unit]` Workflow `posture` classification & non-legal-falsification alarm (`apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh`):** Given `luks-monitor.sh` exits 1 with `FAIL (cipher_weak)`, when `reassert` and `alarm` steps execute, then `outcome_class=posture`, `ops_email` fires on schedule, the filed issue carries `luks/class-posture`, `type/security`, `priority/p1-high`, `action-required`, and the issue body does NOT contain `"Article 32 claim is FALSE"`.

### Regression Tests

- **`[unit]` BYOK AAD header tampering & no silent downgrade (`apps/web-platform/test/byok.test.ts`):** Given a valid `"SBYK"` envelope, when any byte of `encrypted[4..7]` is flipped OR the 8-byte header is stripped, then `decryptKey` throws (never silently falls back to unprefixed decryption).
- **`[unit]` BYOK malformed/unknown header & legacy cross-path refusal (`apps/web-platform/test/byok.test.ts`):** Given a truncated `"SBYK"` buffer (`length < 8`), unknown version (`0x02`), unknown algId (`0x02`), or non-zero reserved (`0x0001`), then both `inspectByokEnvelope` and `decryptKey` throw without echoing ciphertext/key bytes; given a valid `"SBYK"` envelope passed to `decryptKeyLegacy`, then `decryptKeyLegacy` throws fail-closed.
- **`[unit]` `luks-monitor.sh` unparseable `cryptsetup status` (`apps/web-platform/infra/luks-monitor.test.sh` & `workspaces-luks-verify-workflow.test.sh`):** Given `cryptsetup status` omits `cipher:` or `keysize:` (or emits non-numeric keysize), when `luks-monitor.sh` runs, then it exits 1 with `FAIL (cipher_unreadable)` and `workspaces-luks-verify.yml` emits `outcome_class=unavailable` (NOT `drift`, NOT `posture`).
- **`[unit]` Positive-control `cipher_verdict_absent` (`apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh`):** Given `luks-monitor.sh` exits 0 with valid `SOLEUR_WORKSPACES_READYZ` but omits `cipher=aes-xts-plain64 keysize=512` from its `OK:` line, then `reassert` fails closed with `outcome_class=unavailable` and `outcome_reason=cipher_verdict_absent`.
- **`[unit]` `web2-luks-rows.sh` backward compatibility & fail-closed weak rejection (`apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh`):** Given a `web-2` `OK:` probe row without `cipher=`/`keysize=` (older baked binary), `w2l_probe_verdict` returns `GREEN`; given a `web-2` `OK:` row with `cipher=aes-xts-plain64 keysize=512`, `w2l_probe_verdict` returns `GREEN`; given a `web-2` `OK:` row with `cipher=aes-cbc-essiv keysize=512` or `cipher=aes-xts-plain64 keysize=256` or only `cipher=aes-xts-plain64` without `keysize=`, `w2l_probe_verdict` returns `RED reason=probe_cipher_weak`.
- **`[unit]` `luks-monitor.sh` P0-over-P1 precedence & non-zero `cryptsetup status` exit (`apps/web-platform/infra/luks-monitor.test.sh`):** Given `cryptsetup status` returns weak cipher AND Step 3 (`device_not_luks`) fails simultaneously, `luks-monitor.sh` emits `FAIL (device_not_luks)` (P0 `drift` never masked by P1 `cipher_weak`) while still carrying `WL_CIPHER`/`WL_KEYSIZE` tags; given `MON_STATUS_RC=4` with non-empty stdout (`workspaces is inactive.`), `luks-monitor.sh` exits with `FAIL (cryptsetup_status_missing)`.
- **`[unit]` Guard 4 parser bypass resistance (`scripts/lint-encryption-posture.test.sh`):** Given `cryptsetup -- luksFormat "$DEV"`, `cryptsetup luksFormat --label --cipher=aes-xts-plain64 --subsystem --key-size=512 "$DEV"`, or folded YAML `content: >-` unpinned `luksFormat`, `lint-encryption-posture.py` fails closed on each.
- **`[unit]` All 5 production LUKS suites, companion guards, & user-data budgets:** `git-data-luks.test.sh`, `registry-luks.test.sh`, `inngest-redis-luks.test.sh`, `workspaces-luks-provision.test.sh`, `workspaces-luks-freeze.test.sh`, `fresh-boot-parity.test.sh`, `vector-pii-scrub.test.sh`, `web2-luks-live-6931.test.sh`, and all 3 `*-userdata-budget.sh` scripts pass.

### Edge Cases

- **`[unit]` Property check over BYOK round-trip (`apps/web-platform/test/byok.test.ts`):** For empty string `""` (asserting exact 8-byte `encrypted.length === 8`), multi-byte UTF-8 keys, 1-byte keys, and 4 KiB keys across distinct `userId`s with `BYOK_ENVELOPE_V1=1`, `decryptKey(encryptKey(pt, uid), uid)` equals `pt` and cross-user decryption always throws.
- **`[unit]` `cryptsetup status` spacing, units & bracket variants (`apps/web-platform/infra/luks-monitor.test.sh`):** Handles tabs/multiple spaces after `cipher:`/`keysize:`, `keysize: 512 [bits]` (cryptsetup 2.7+), `keysize: 512 bits` (older cryptsetup), rejects wrong unit `keysize: 512 bytes` (`cipher_unreadable`), and scrubs control/metacharacters from `WL_CIPHER`/`WL_KEYSIZE` without weakening fail-closed validation.

### Integration Verification (for `soleur:qa`)

- **Ledger & Guard 4 sweep:** `python3 scripts/lint-encryption-posture.py --repo-sweep` expects `0 failing checks -> PASS`.
- **Keyward PQ-hybrid suite:** `(cd apps/keyward/worker && bun test)` expects 0 failures.
- **BYOK TypeScript & unit suite:** `cd apps/web-platform && ./node_modules/.bin/vitest run test/byok.test.ts test/byok-buffer-refactor.test.ts test/codex-credential-provider.test.ts test/server/byok-lease.test.ts && ./node_modules/.bin/next typegen && ./node_modules/.bin/tsc --noEmit` expects 0 errors.
- **Companion LUKS & PII guards:** `bash apps/web-platform/infra/workspaces-luks-freeze.test.sh && bash apps/web-platform/infra/fresh-boot-parity.test.sh && bash apps/web-platform/test/infra/vector-pii-scrub.test.sh && bash scripts/followthroughs/web2-luks-live-6931.test.sh` expects exit 0 on all four.
- **User-data budgets:** `bash apps/web-platform/infra/git-data-userdata-budget.sh && bash apps/web-platform/infra/inngest-userdata-budget.sh && bash apps/web-platform/infra/registry-userdata-budget.sh` expects exit 0 on all three.
- **Guard vacuity floor:** `bash scripts/guard-vacuity-floor.test.sh` expects 0 failures.
- **Post-merge live verification (non-destructive, read-only on `web-1`):** `gh workflow run workspaces-luks-verify.yml` (after merge) verifies `cipher=aes-xts-plain64 keysize=512` on live `web-1` and unlocks the follow-up `hcloud_volume.workspaces_luks` ledger-flip issue.

## Risks & Mitigations

| Risk | Severity | Mitigation |
|---|---|---|
| Rolling deploy (`web-1` -> `web-2`) or image rollback fails BYOK decryption on newly written `"SBYK"` keys | High | CTO `T1-r` + CPO Condition 1: ship `"SBYK"` reader unconditionally in `#13772` while gating `"SBYK"` writer behind `BYOK_ENVELOPE_V1=1` (default OFF for 1 release cycle); tracked follow-up issue flips writer ON once reader is live on both hosts. |
| `luks-monitor.sh` `cryptsetup status` format variation (`512 bits` vs `512 [bits]`) causes false P0 alarm | High | Parse leading digits with `awk` (reading to EOF, no SIGPIPE), route unparseable values to `cipher_unreadable` (`unavailable`), and route weak values to dedicated non-legal-falsification `posture` class (`T2-r`). |
| `luks-monitor.sh` `OK:` line edit breaks `luks-monitor.test.sh` (`boot_id=<val>)`) or `web2-luks-rows.sh` (`kvs()` map parser) | Medium | Place `cipher=$WL_CIPHER keysize=$WL_KEYSIZE` immediately BEFORE `boot_id=$BOOT_ID`, strip ` bits`/`[bits]` so values contain zero spaces/parens, and keep `web2-luks-rows.sh` tolerant when `cipher`/`keysize` are absent. |
| Guard 4 mandatory pinning (`MB-P7b`) breaks existing passing or single-flag failing synthetic fixtures in `scripts/lint-encryption-posture.test.sh` | Medium | Pre-audited all 5 passing fixtures (`:138,:224,:572,:1369,:1383`) and 3 single-flag failing fixture blocks (`:3592,:3593-3601,:3602-3650`) in Phase 2; update them cleanly and pin `MIN_CASES`. |
| Precedent-diff check (deepen-plan §4.4): pattern-bound behaviors | Low | `luks-monitor.sh` mirrors existing single-pass capture + `emit_and_die` + `workspaces-luks-emit.sh` additive tag precedent (`#13702` 4 `readyz_*` tags); `byok.ts` preserves existing `createCipheriv(..., { authTagLength: 16 })` and `zeroize()` Buffer contract; `luks_cipher.py` mirrors `# MUTATION-TARGET: MB-P*` sub-target convention (`MB-P1b`/`MB-P3b`/`MB-P4b`). No SQL `SECURITY DEFINER`, atomic file write, or mutex patterns added. |

## References & Research

- Umbrella Epic: `#13780` | Target Issue: `#13772` | Blocker (closed): `#13767` (PR `#13766`)
- Keyward prior art & sibling issues: PR `#13760` (merged), PR `#13884` (merged), `#13762`, `#13889`, `#13890`
- Related issues: `#2612` (BYOK KMS envelope), `#3272` (`byok.ts` `authTagLength: 16`, already fixed), `#6897` / `#6923` (non-web live LUKS probes), `#8620`, `#13620`
- ADRs: `ADR-343` (PQC triage & ledger contract), `ADR-004` (BYOK encryption model), `ADR-119` (workspaces LUKS), `ADR-140` / `ADR-141` (encryption posture), `ADR-263` (web-2 fresh-boot LUKS), `ADR-341` (Keyward)
- Brainstorm & Spec: `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md`, `knowledge-base/project/specs/archive/20261209-011221-feat-post-quantum-encryption/spec.md`
- Decision Rulings: `knowledge-base/project/specs/feat-one-shot-13772-pqc-keyward-luks-byok/decision-challenges.md`
