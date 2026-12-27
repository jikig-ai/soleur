# Tasks: Post-Quantum Cryptography Wave 0 — ADR, Ledger Schema & Layer A Anti-Overclaim Guard (#13767)

> Derived from deepened plan: `knowledge-base/project/plans/2026-12-08-feat-pqc-adr-ledger-schema-anti-overclaim-guard-plan.md`
> Branch: `feat-post-quantum-encryption` | Issue: `#13767` (Wave 0 of Epic `#13780`) | Lane: `cross-domain`
> Hard constraint: **do NOT modify `knowledge-base/legal/art30-reverification-triggers.yml`** (PA-8 log-retention only).

## Phase 1: PQC Architecture ADR & Three-Site Sweep-Surface Cross-Links

- [x] 1.1 Verify next free ADR ordinal against freshly-fetched `origin/main` and all `origin/*` refs via `bash scripts/check-adr-ordinals.sh` (provisional `ADR-343`, skipping `ADR-342` claimed on `origin/feat-one-shot-13602-merge-pr-phase7-line-split`).
- [x] 1.2 Author `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (`status: accepted`, `date: 2026-12-08`, `issue: 13767`, `related: [13780, 13767]`, `amends: [ADR-140, ADR-141]`, `brand_survival_threshold: single-user incident`; **NO `adr:` frontmatter key**):
  - [x] 1.2.1 Codify 3-Class Cryptographic Triage (Class A symmetric ≥256-bit / SHA-256 — verify/pin, do NOT churn; Class B HNDL KEX/encapsulation — hybrid FIPS 203/OpenSSH/age with classical fallback preserved; Class C signatures/PKI — crypto-agility + CLA archival timestamping in `#13779`).
  - [x] 1.2.2 Codify full PQC Claimability Contract (`public-security-claim-ledger.md` C1–C6: C1 merge-base anti-self-certification & weakest-row rule, C2 evidence decay gate, C3 human-principal sign-off beyond agent CLO + open compliance gates, C4 6-file atomic lockstep, C6 non-waiver, plus paren-depth correction-note rule).
  - [x] 1.2.3 Codify Soleur-internal vs. portable user-repo plugin boundary (advisory-first user-repo checks in `#13773`/`#13775`, zero Hetzner/internal-ledger coupling, classical fallback preserved across Waves 1–4).
  - [x] 1.2.4 Codify `< 3,000`-line modularization trigger + name-keyed reader checklist before Wave 1 (`#13768`), expanded sweep surface (disjoint from `bot-pr-with-synthetic-checks` `ALLOWED_PATHS`), Guard 3 bare-basename residual, and Layer A honesty limits (`docs/legal/**/*.md` + legal mirrors only; `ADR-281` C5 whole-surface public PQC guard assigned to `#13776`/`#13779`).
- [x] 1.3 Add `related_adrs:` entries and append-only dated addenda pointing to `ADR-343` in `ADR-140` (documenting widened sweep surface) and `ADR-141`.
- [x] 1.4 Update the two coupled sweep-surface comment blocks (comment-only edits, PR `#13621` precedent, leaving `ALLOWED_PATHS` and check names untouched):
  - [x] 1.4.1 `.github/actions/bot-pr-with-synthetic-checks/action.yml` (comment block lines 225–230)
  - [x] 1.4.2 `scripts/required-checks.txt` (comment block lines 61–68)
- [x] 1.5 Verify with `bash scripts/check-adr-ordinals.sh`, `bun test plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`, `bash plugins/soleur/test/bot-synthetic-unreachability.test.sh`, `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`, and `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`.

## Phase 2: Schema & Ledger Extension (`schema_version: 1`)

- [x] 2.1 Surgically extend `scripts/encryption-posture-ledger.schema.json` (preserving `schema_version: 1` and `additionalProperties: false`):
  - [x] 2.1.1 Add optional top-level `asymmetric_primitives[]` and trimmed Wave-0 `providers[]` (`provider`, `tier`, `compliance_posture_key`, `dpa_status`, `retrieved_on`, optional `expenses_provider`, `tracking_issue`, `notes`).
  - [x] 2.1.2 Add optional `stores[].at_rest` fields: `symmetric_key_bits` (int ≥ 128), `pqc_status` (`symmetric-256-grover-safe | hybrid-pqc | classical-only | unverified | plaintext-exception`).
  - [x] 2.1.3 Add optional `connections[].in_transit` fields: `min_tls_version`, `pqc_kex`, `pqc_evidence`, `pqc_exception` (`$ref: #/definitions/exception`).
- [x] 2.2 Update `scripts/encryption-posture-ledger.json` (zero literal `10.0.1.10` or quoted `"web-1"` anywhere in the file):
  - [x] 2.2.1 Expand `apps/web-platform/lib/supabase/{client,server,service,tenant}.ts` into 4 explicit paths.
  - [x] 2.2.2 Populate `pqc_status` on all 25 existing stores and `symmetric_key_bits: 256` ONLY on the 12 AES-256-attested `provider-managed` stores (8 R2 + `doppler.secrets` + `supabase.inngest` + `supabase.prd` + `keyward.durable_objects` → `symmetric-256-grover-safe`; 8 LUKS + `betterstack.logs` + `cloudflare_pages_project.docs` → `unverified`, omit `symmetric_key_bits`; 3 `plaintext-exception` → `plaintext-exception`, omit `symmetric_key_bits`).
  - [x] 2.2.3 Add store #26 `byok.encryption_envelope` (`app-layer-envelope:aes-256-gcm-hkdf-sha256`, `evidence: "apps/web-platform/server/byok.ts:createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 })"`, `symmetric_key_bits: 256`, `pqc_status: "symmetric-256-grover-safe"`, `disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage"`, tracked `#2612`) and add `"byok.encryption_envelope"` to `non_iac_stores[]` (8 total).
  - [x] 2.2.4 Populate `min_tls_version`, `pqc_kex`, `pqc_evidence` across all 22 existing connections: 8 owned `classical-exception` with `pqc_exception` (`expires_on: "2027-03-06"` — #6 `stunnel4` `#13778`, #7/#8 CF `#13770`, #9/#11/#12/#14/#15 OpenSSH `#13771`), 12 `vendor-blocked` with NO `pqc_exception` (incl. #10 Terraform Go `crypto/ssh` `#13771`), and 2 `n/a-plaintext-exception` (#2/#5 zot `#10136`).
  - [x] 2.2.5 Add connection #23 `deploy.soleur.ai -> web-1 webhook (:9000)` (`cert_verification: "off"`, `min_tls_version: "none"`, `pqc_kex: "n/a-plaintext-exception"`, `disclosed_as: "not-publicly-claimed"`, `exception` tracked by `#13782` with `expires_on: "2027-03-06"`).
  - [x] 2.2.6 Populate 7 distinct `asymmetric_primitives[]` rows (`keyward.age_recovery_escrow` [Class B], `keyward.ed25519_envelopes` [Class C], `github_app.rs256_jwt`, `cosign_sigstore.keyless_signatures`, `freetsa.rfc3161_cla_timestamps`, `web_push.vapid_ecdsa_p256`, `cloudflare.dnssec_soleur_ai` [`disabled` / `#12982`]).
  - [x] 2.2.7 Seed the exact 13 trimmed `providers[]` rows (12 Tier-1: `Hetzner`, `Supabase`, `Stripe`, `Cloudflare`, `Resend`, `Doppler`, `Anthropic`, `GitHub`, `Flagsmith`, `Better Stack`, `Proton AG` [`expenses_provider: "Proton"`], `Sentry` [`not-in-dpa-table`]; plus 1 Tier-2: `Plausible`, guarding all 5 open Art. 28(3) DPAs).

## Phase 3: Layer A Linter Implementation (`scripts/lint-encryption-posture.py`)

- [x] 3.1 Extend `OPTIONAL_TOP`, add `scan_apparatus()` caching (mirroring `scan_mount_evidence()`), and update structural `validate_ledger()` (strictly structural only — preserve `MB-4` single-enforcement boundary, preserve line 12 docstring for `baseline.txt` row `b1`, never embed uncovered `knowledge-base/...` paths in docstrings or `FAIL:` strings):
  - [x] 3.1.1 Enforce `additionalProperties` allowed-key sets on `at_rest`, `in_transit`, `asymmetric_primitives[]`, `providers[]`.
  - [x] 3.1.2 Enforce types (`not isinstance(v, bool)` on `symmetric_key_bits`), enums, duplicate-name checks (`asymmetric_primitives[].primitive`, `providers[].provider`), ISO date syntax, and parameterized shallow `_validate_exception(exc, prefix, key=...)`.
  - [x] 3.1.3 Parameterize `check_exception_block(..., key: str = "exception")` and extract shared `check_retrieved_on_age(label, retrieved_on, today, max_days, fails, warn_days=0)` (with `elif` exclusivity between FAIL and 14-day `::warning::`).
- [x] 3.2 Implement Guard 1 (`check_pqc_overclaim` [`MB-P1`], `check_legal_corpus_unlinked_pqc` [`MB-P1b`], `pqc_exception` polarity [`MB-P2`]):
  - [x] 3.2.1 Fix `resolve_disclosed_as()` window end to `min(len(text), idx + len(anchor) + 300)` and harden `_no_symlink()` against `(OSError, ValueError)` + `"\x00"`.
  - [x] 3.2.2 Preserve `check_disclosed_as_resolves()` 4-arg signature; pre-initialize `regions: list[str] = []` immediately above the 4-space-indented `regions = check_disclosed_as_resolves(` line in `check_at_rest()`, and run `check_pqc_overclaim()` + bidirectional `plaintext-exception` / `symmetric_key_bits` consistency checks BEFORE `if mech == "luks": return` (protecting `G1-7`).
  - [x] 3.2.3 Implement `_normalize_legal_text()` (`html.unescape`, inline HTML/zero-width/Unicode-dash/Markdown `*`/`~`/`` ` ``/boundary-`_` stripping; frontmatter & HTML comments preserved) + widened `PQC_OVERCLAIM_RE` & `PQC_ASYM_OVERCLAIM_RE` (incl. `quantum[\s-]?safe` blocked on `symmetric-256-grover-safe`).
  - [x] 3.2.4 Track exact enclosing `\n`-delimited anchor line spans (`[line_start, line_end)`) into `cited_line_spans`; have `check_legal_corpus_unlinked_pqc()` (`MB-P1b`) walk `docs/legal/` and `plugins/soleur/docs/pages/legal/` via `os.walk(..., followlinks=False)` (failing closed on symlinks) and grade ONLY lines outside `cited_line_spans`.
  - [x] 3.2.5 Implement `MB-P2` in `check_connection()` (never nested around `check_exception_block`): owned `classical-exception` requires `pqc_exception`, `vendor-blocked` forbids `pqc_exception`, `pqc_kex == "n/a-plaintext-exception"` iff `cert_verification == "off"`, `min_tls_version` consistency, and `pqc_evidence` length check.
- [x] 3.3 Implement Guard 2 (`check_providers` [`MB-P3`, `MB-P4`, `MB-P4b`]):
  - [x] 3.3.1 Fail closed if `providers[]` is non-empty and `compliance-posture.md` or `expenses.md` is missing or symlinked.
  - [x] 3.3.2 Implement precedent-aligned markdown table parser (strip `<!-- ... -->` & fences, exact single `## <section>` heading, preamble tolerance, close on `^#{1,6}[ \t]`, strip outer pipes first, backslash-safe escaped-pipe split, full `^:?-+:?$` separator check, fail closed on duplicate headers/second table/0 rows/duplicate `Vendor` rows, unwrap `[label](url)` and strip `**`/`__`/`*`/`` ` ``/`_`, anchor `AUTO` `verification pending` to leading `^AUTO\s*\(([^()\[\]]*)\)` before `[`).
  - [x] 3.3.3 Enforce DPA parity (`MB-P3`) + Vendor-column-only NFKD/alias/collapsed/first-token `not-in-dpa-table` check on both `provider` and `expenses_provider`; aggregate multi-row `set[str]` of statuses per `Provider` in `expenses.md` `## Recurring` (`MB-P4`, excluding `retired`/`deferred`); enforce future-date rejection + 14-day advance `::warning::` + 180d FAIL (`MB-P4b`) with CFO/CLO-friendly `FAIL:` messages.
- [x] 3.4 Implement Guard 3 (`check_enforced_at_paths` [`MB-P5`] + `check_app_layer_envelope` [`MB-P6`]):
  - [x] 3.4.1 Restrict `check_enforced_at_paths` prefixes to `.github/`, `apps/`, `scripts/`, `infra/`, `plugins/` (no `docs/`/`knowledge-base/`), anchor start at ``(?:^|[\s,;(\[\"'`])``, strip trailing ``[:;,.)\]\"'`]``, reject `{`/`}`/`..`/`\x00`, enforce `>= 1` floor and `_resolve_confined_path` on every extracted path for both `connections[]` and `asymmetric_primitives[]`.
  - [x] 3.4.2 Upgrade `app-layer-envelope:` branch to reject empty/whitespace `<scheme>`, split `evidence` via `split(":", 1)`, enforce `len(anchor.strip()) >= MIN_ANCHOR_LEN` & no `\r`/`\n`, resolve via `_resolve_confined_path(..., require_apps=True)` rejecting `*.test.*`/`*.spec.*`/`*.md`/`*.json`/`*.tsx`, and verify anchor verbatim in `_enforcement_view()`.
- [x] 3.5 Implement Guard 4 (`_extract_luksformat_invocations` + `check_luks_cipher_flags` [`MB-P7`]):
  - [x] 3.5.1 Extract shared quote-aware `_extract_luksformat_invocations()` used by BOTH `apparatus_mappers()` and `check_luks_cipher_flags()` (YAML list-item string/array unwrap, quote-aware `#` strip, `shlex.shlex(..., punctuation_chars=";|&<>()")` simple-command splitting, wrapper stripping for `sudo`/`env`/`timeout`/`command`/`exec`/`nice`/`ionice`/`nohup` + `VAR=val`, fail-closed on `ValueError`).
  - [x] 3.5.2 Implement `_parse_cryptsetup_cipher_flags()` handling `--cipher`/`--key-size` (`--flag value` & `--flag=value`), char-by-char short-flag clusters (`-caes-cbc`, `-qs256`), `--` boundary, and dangling flags; run per row's non-test apparatus (fail closed if empty after excluding `*.test.*`) plus belt-and-suspenders sweep across all non-test `infra_files`.
- [x] 3.6 Run `python3 scripts/lint-encryption-posture.py --repo-sweep --report` and confirm `26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS`.

## Phase 4: Mutation Battery, Test Suite, Performance & Affected-Paths Parity

- [x] 4.1 Extend `scripts/lint-encryption-posture.test.sh` (obeying `fixture-relative-assert.test.sh` pin `1` via `write_file "$PQC_FIXTURE/..."` / `assert_fixture_dir`, and never writing literal production code paths even in `#` comments):
  - [x] 4.1.1 Update `conn()` in `$G_ROOT` fixture builder to write `apps/demo/conn.ts` under `$G_ROOT/pm` and set `"enforced_at": "apps/demo/conn.ts"` (preserving all 10 existing `G1-*`/`G2-*` tests and `MB-14/G1-3`).
  - [x] 4.1.2 Update `WC-30` `WC30_TODAY` calculation to `max([max(all_expires) - 90d] + all_store_retrieved_on + all_provider_retrieved_on)`.
  - [x] 4.1.3 Generate all `PQC-*` synthetic fixtures in one batched Python generator naming both bash (`$PQC_FIXTURE`) and Python (`pqc_fixture`) root vars with `fixture`, packing pure-schema errors and non-canonical must-PASS checks into multi-row sweeps while keeping mutation-paired fixtures single-cause (`nfail == 1`), plus real-tree positive controls (all 18 legal files scanned, all 5 production `luksFormat` sites parsed).
  - [x] 4.1.4 Add bidirectional `run_mutation` tests for `MB-P1`, `MB-P1b`, `MB-P2`, `MB-P3`, `MB-P4`, `MB-P4b`, `MB-P5`, `MB-P6`, `MB-P7` (caching compiled mutants by `marker` as `mutated_marker_${marker}.pyc`), verify `G1-7` still passes, and bump `MIN_CASES` to exact `TOTAL` (zero slack).
- [x] 4.2 Update `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`): replace the 4 individual legal entries with `"glob:docs/legal/**.md"` and `"glob:plugins/soleur/docs/pages/legal/**.md"`, and add the 33 exact tracked files (2 KB registers, `byok.ts`, and 30 unique connection/primitive code files).
- [x] 4.3 Run full verification battery (including draft-light-skipped suites locally):
  - [x] 4.3.1 `bash scripts/lint-encryption-posture.test.sh` (0 failed, exact `TOTAL == MIN_CASES`, runtime well under `22,942 ms` `WEIGHT_DRIFT` cap)
  - [x] 4.3.2 `python3 scripts/lint-encryption-posture.py --repo-sweep --report`
  - [x] 4.3.3 `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - [x] 4.3.4 `cd apps/web-platform && ./node_modules/.bin/vitest run test/seo-config-rules.test.ts`
  - [x] 4.3.5 `bash scripts/check-adr-ordinals.sh`
  - [x] 4.3.6 `bun test plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`
  - [x] 4.3.7 `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - [x] 4.3.8 `bash plugins/soleur/test/c4-count-parity.test.sh`
  - [x] 4.3.9 `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`
  - [x] 4.3.10 `bash plugins/soleur/test/bot-synthetic-unreachability.test.sh`
  - [x] 4.3.11 `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`
  - [x] 4.3.12 `bash scripts/lint-orphan-test-suites.sh`
  - [x] 4.3.13 `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - [x] 4.3.14 `bash scripts/test-affected-kb-consumers.test.sh`
  - [x] 4.3.15 `git diff --quiet origin/main...HEAD -- knowledge-base/legal/art30-reverification-triggers.yml && git diff --quiet -- knowledge-base/legal/art30-reverification-triggers.yml`
