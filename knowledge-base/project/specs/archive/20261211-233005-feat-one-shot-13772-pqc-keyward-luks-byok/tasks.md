# Tasks — `feat-one-shot-13772-pqc-keyward-luks-byok`

Derived from deepened plan: `knowledge-base/project/plans/2026-12-11-feat-pqc-keyward-luks-byok-plan.md`
Issue: `#13772` (Epic `#13780` Wave 1.5, `ADR-343`) | Branch: `feat-one-shot-13772-pqc-keyward-luks-byok`
Operator constraint: run fast targeted unit/contract suites locally; rely on CI for heavy full mutation batteries when the host is contended.

## Phase 1: BYOK Envelope Versioning (`apps/web-platform/server/byok.ts`)

- [x] **1.1** Write failing unit tests in `apps/web-platform/test/byok.test.ts` (resetting `process.env.BYOK_ENVELOPE_V1` in `afterEach`):
  - `BYOK_ENVELOPE_V1=1` round-trip (`encryptKey` -> `"SBYK"` 8-byte header -> `inspectByokEnvelope` -> `decryptKey`), including empty plaintext `""` (`encrypted.length === 8`), multi-byte UTF-8, 1-byte, 4 KiB, and cross-user decryption failure;
  - Reader-always-on behavior: `"SBYK"` ciphertext produced under `BYOK_ENVELOPE_V1=1` decrypts cleanly after `BYOK_ENVELOPE_V1` is unset;
  - Expand-phase default (`BYOK_ENVELOPE_V1` unset): `encryptKey` emits unprefixed ciphertext (`inspectByokEnvelope(encrypted) === null`) readable by pre-`#13772` replicas;
  - Backward compatibility: pre-envelope v2 and legacy v1 (`decryptKeyLegacy`) raw ciphertexts decrypt identically;
  - AAD tamper & downgrade resistance: flipping any byte of `encrypted[4..7]`, stripping the 8-byte header, or supplying non-12-byte IV on `"SBYK"` v1 throws fail-closed (no silent fallback to unprefixed);
  - Fail-closed malformed/unknown headers: truncated `"SBYK"` (4..7 bytes), unknown version (`0x02`), unknown algId (`0x02`), non-zero reserved (`0x0001`) all throw static errors without leaking ciphertext/plaintext/key bytes;
  - `decryptKeyLegacy` rejects any `"SBYK"`-prefixed buffer fail-closed.
- [x] **1.2** Implement the 8-byte `"SBYK"` AAD-authenticated binary envelope contract in `apps/web-platform/server/byok.ts`:
  - Migrate to `from "node:crypto"`, preserve `const ALGORITHM = "aes-256-gcm"`, `hkdfSync("sha256",`, `{ authTagLength: 16 }`, and exact `{ encrypted, iv, tag }` return shape;
  - Export `BYOK_ENVELOPE_MAGIC = "SBYK" as const`, `BYOK_ENVELOPE_HEADER_LENGTH = 8`, `BYOK_ENVELOPE_VERSION = 1`, `BYOK_ENVELOPE_ALGORITHMS = { 1: "aes-256-gcm-hkdf-sha256" } as const`, `ByokEnvelopeAlgorithmId`, `ByokEnvelopeAlgorithm`, `ByokEnvelopeMetadata`, and `inspectByokEnvelope(encrypted: Buffer)`;
  - Keep `BYOK_ENVELOPE_MAGIC_BYTES`, `isByokEnvelopeAlgorithmId()` (`Object.hasOwn`), and dynamic `isByokEnvelopeWriteEnabled()` (`process.env.BYOK_ENVELOPE_V1 === "1"`) module-private;
  - In `encryptKey`: allocate zero-initialized `Buffer.alloc(BYOK_ENVELOPE_HEADER_LENGTH)`, call `cipher.setAAD(header)` before `update()` when write flag is enabled;
  - In `decryptKey`: always inspect via `inspectByokEnvelope`, enforce `iv.length === IV_LENGTH` on `"SBYK"` v1, dispatch `metadata.algorithmId` via exhaustive `switch` (`const _exhaustive: never`), call `decipher.setAAD(header)` before `update()`;
  - In `decryptKeyLegacy`: reject `"SBYK"`-prefixed buffers fail-closed;
  - Document the `2^-32` fail-closed prefix collision trade-off in TSDoc.
- [x] **1.3** Verify Phase 1 tests and strict typecheck: `cd apps/web-platform && ./node_modules/.bin/vitest run test/byok.test.ts test/byok-buffer-refactor.test.ts test/codex-credential-provider.test.ts test/server/byok-lease.test.ts && ./node_modules/.bin/next typegen && ./node_modules/.bin/tsc --noEmit`.

## Phase 2: Pin LUKS2 AES-256-XTS Across All 5 Sites & Upgrade Layer A Guard 4 (`MB-P7b`)

- [x] **2.1** Pin `--cipher aes-xts-plain64 --key-size 512` immediately after `--type luks2` at all 5 production `cryptsetup luksFormat` sites (adding zero comment lines in `cloud-init-inngest.yml`):
  - `apps/web-platform/infra/cloud-init-git-data.yml`
  - `apps/web-platform/infra/cloud-init-inngest.yml`
  - `apps/web-platform/infra/cloud-init-registry.yml`
  - `apps/web-platform/infra/workspaces-cutover.sh`
  - `apps/web-platform/infra/workspaces-luks-provision.sh` (before `--label`, preserving `msub 15/42/60`)
- [x] **2.2** Run all 3 user-data budget checks (`git-data-userdata-budget.sh`, `inngest-userdata-budget.sh`, `registry-userdata-budget.sh`) and confirm all pass above their floors.
- [x] **2.3** Update hardcoded `luksFormat` test anchors/mutations and verify each suite passes:
  - `apps/web-platform/infra/git-data-luks.test.sh` (`A2 key-file-stdin`)
  - `apps/web-platform/infra/registry-luks.test.sh` (`A2 key-file-stdin`)
  - `apps/web-platform/infra/inngest-redis-luks.test.sh` (`T1.17f` `_exp_ops`)
  - `apps/web-platform/infra/workspaces-luks-provision.test.sh` (`raw:` regex and `F_FORMAT`)
- [x] **2.4** Upgrade `scripts/lib/encryption_posture/luks_cipher.py`:
  - Add `# MUTATION-TARGET: MB-P7b start..end` inside `check_luks_cipher_flags()` with mandatory `f_errs` suppression (`not any(k in e for e in f_errs for k in ("--cipher", "-c"))` and `not any(k in e for e in f_errs for k in ("--key-size", "-s"))`);
  - Close the 3 parser bypass vectors: `--` before `luksFormat` in `_is_luksformat_argv`, value-taking `long_arg_opts` skipping in `_parse_cryptsetup_cipher_flags`, and YAML indentation indicators + mapping-key block scalars (`content: >-`) in `_collect_yaml_multiline_commands`.
- [x] **2.5** Update `scripts/lint-encryption-posture.test.sh`:
  - Update the 5 passing synthetic LUKS fixtures (`:138,:224,:572,:1369,:1383`) with `--cipher aes-xts-plain64 --key-size 512`;
  - Add compliant counterpart flags to single-flag weak fixtures (`g4-flag-before`, `g4-tricky-weak`, and all 24 invocations in `g4-shell-yaml-hardened` including `split.sh` and `cloud.yml`);
  - Add `MB-P7b` negative, multi-invocation, 3 parser-bypass, and mutation dispatch-vacuity tests;
  - Update `MIN_CASES` to the measured green count and verify `lint-encryption-posture.test.sh` and `guard-vacuity-floor.test.sh`.

## Phase 3: Live LUKS Cipher & Key-Size Verification

- [x] **3.1** Update `apps/web-platform/infra/luks-monitor.sh` (preserving `set -uo pipefail`, zero `emit_and_die <word>` in comments, zero `luksFormat`/`isLuks` on inline code comments):
  - Initialize/export `WL_CIPHER=unknown WL_KEYSIZE=unknown` and include `cipher=$WL_CIPHER keysize=$WL_KEYSIZE` on `emit_and_die` FAIL lines;
  - At Step 2: capture `cryptsetup status "$MAPPER_NAME"` once via `if status_out="$(...)"; then ... else ... emit_and_die cryptsetup_status_missing; fi`, parse `real_dev`, `_raw_cipher`, and `_raw_keysize` via EOF-draining `awk` (validating `NF == 2` on `cipher:` and `512` / `512 bits` / `512 [bits]` on `keysize:`), scrub `WL_CIPHER`/`WL_KEYSIZE` via `LC_ALL=C tr -cd 'A-Za-z0-9._:-' | head -c 64` (default `unknown`), and compute `_cipher_fault` (`cipher_unreadable` / `cipher_weak` / `""`) on unscrubbed values;
  - At Step 6b (after Step 6 readiness, before heartbeat push): `if [ -n "$_cipher_fault" ]; then emit_and_die "$_cipher_fault"; fi`;
  - Update final `OK:` line placing `cipher=$WL_CIPHER keysize=$WL_KEYSIZE` immediately before `boot_id=$BOOT_ID`.
- [x] **3.2** Update `apps/web-platform/infra/workspaces-luks-emit.sh` to scrub and include `"cipher":"%s","keysize":"%s"` in the Sentry JSON `tags` payload (28 -> 30 tags).
- [x] **3.3** Update `.github/workflows/workspaces-luks-verify.yml`:
  - Add `cipher_unreadable` to `is_probe_integrity()`, add disjoint `is_cipher_posture()` matching `cipher_weak`, and route `is_cipher_posture "$reason"` -> `emit_class posture "$reason"` with its own `::error::` headline in `reassert`;
  - Add tightened positive-control grep (`^\[luks-monitor\] OK: /mnt/data is LUKS-backed \([^()]* cipher=aes-xts-plain64 keysize=512 [^()]*\)$`) failing closed to `unavailable` / `cipher_verdict_absent`;
  - Update `ops_email` step name (`(drift, readiness, and posture)`) and `if:` (`|| steps.reassert.outputs.outcome_class == 'posture'`);
  - Add `posture)` arm to BOTH `case "$class"` blocks (`:774` metadata + `:851` body prose) with title `[ci/luks-verify] active LUKS cipher/keysize below AES-256-XTS floor on /mnt/data`, labels `ci/luks-verify`, `luks/class-posture`, `type/security`, `priority/p1-high`, `action-required`, and non-legal-falsification prose omitting `"Legal consequence"` and `"Article 32 claim is FALSE"`.
- [x] **3.4** Update `scripts/lib/web2-luks-rows.sh`:
  - Add shared `def cipher_ok:` to `_W2L_JQ_DEFS` (green if both absent OR both compliant `aes-xts-plain64`/`512`, fail closed on weak or asymmetric presence);
  - Extend `row_green` with `and cipher_ok` and insert `elif ($r | cipher_ok | not) then "RED reason=probe_cipher_weak"` after `probe_escrow` (leaving all 3 mutation-pinned lines intact).
- [x] **3.5** Update runbooks:
  - `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` §5: add rows for `cipher_unreadable`, `cipher_weak`, and `cipher_verdict_absent`;
  - `knowledge-base/engineering/operations/runbooks/web-host-replace.md`: add `probe_cipher_weak` decode note.
- [x] **3.6** Update harness & workflow test suites and run companion guards:
  - `apps/web-platform/infra/workspaces-luks-harness.sh` (`mon_prepare` `:768` stub only: `${MON_CIPHER-aes-xts-plain64}`, `${MON_KEYSIZE-512 bits}`, `MON_STATUS_RC`);
  - `apps/web-platform/infra/luks-monitor.test.sh` (pass/`bits`/`[bits]`/wrong-unit/`cipher_unreadable`/`cipher_weak`/non-zero `MON_STATUS_RC`/P0-over-cipher precedence/Sentry tags + sibling `(y)` OK-line regex parity + updated `EXPECTED_PASSES` / `LUKS_MONITOR_MIN_PASS` keeping `-2` delta);
  - `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh` (multi-line `READYZ_OK`/`READYZ_OK_13702`, `CLASSES`, `ops_email` grid, `(M)` parity + disjointness, `(N)` runbook parity, 6-class floor, `p_title` `distinct -ge 5` + `posture` body checks, dedicated `p_cipher_*` Guard 3 fixtures preserving 5-key `p_ok` + `G3_EXPECTED_IDS` & count, updated `WF_MIN_ASSERTIONS`);
  - Run `luks-monitor.test.sh`, `workspaces-luks-verify-workflow.test.sh`, `workspaces-luks-freeze.test.sh`, `fresh-boot-parity.test.sh`, `apps/web-platform/test/infra/vector-pii-scrub.test.sh`, and `scripts/followthroughs/web2-luks-live-6931.test.sh`.

## Phase 4: Ledger Updates, Keyward Verification & Post-Merge Follow-Up Tracking

- [x] **4.1** Update `scripts/encryption-posture-ledger.json` (ZERO edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `knowledge-base/legal/art30-reverification-triggers.yml`, `AGENTS.md`, `plugins/soleur/skills/`, or upstream `goSprinto` files):
  - `byok.encryption_envelope`: add `BYOK_ENVELOPE_MAGIC && cipher.setAAD(header) && decipher.setAAD(header)` to `at_rest.evidence`, note two-phase `"SBYK"` rollout in `does_not_defend`;
  - `keyward.age_recovery_escrow`: refresh `does_not_defend` and `notes` to record `#13772` verification of `#13760` + `#13884` and remove stale `#13772` references while preserving `#13762` / `#13889` / `#13890` and `disclosed_as: "not-publicly-claimed"`;
  - 7 IaC `hcloud_volume.*` LUKS rows: update `evidence` in-place with `--cipher aes-xts-plain64 --key-size 512` while preserving all historical live-observation audit trails, replace stale `workspaces-cutover.sh:2030,2041` line-number citation with content anchor, leave `web_host.container_writable_layer` untouched, keep all 8 LUKS rows at `pqc_status: "unverified"` (omitting `symmetric_key_bits`), and leave `disclosed_as` unchanged.
- [x] **4.2** Run `python3 scripts/lint-encryption-posture.py --repo-sweep` (`0 failing checks -> PASS`) and `(cd apps/keyward/worker && bun test)` (`0 failures`) and `bash scripts/guard-vacuity-floor.test.sh`.
- [x] **4.3** Create the two tracked deferred follow-up GitHub issues (milestone `Phase 4: Validate + Scale`, labels `domain/engineering`, `type/security`, `priority/p2-medium`, blocked by `#13772`):
  - Follow-up 1 (`#14019`): Flip BYOK `"SBYK"` writer ON by default (`BYOK_ENVELOPE_V1` gate removal) after the first green `verify-peer-deploy` release carrying `#13772` lands on both `web-1` and `web-2`.
  - Follow-up 2 (`#14020`): Promote `hcloud_volume.workspaces_luks` to `symmetric_key_bits: 256` / `pqc_status: "symmetric-256-grover-safe"` after live post-merge `workspaces-luks-verify.yml` confirms `cipher=aes-xts-plain64 keysize=512` on `web-1`.
