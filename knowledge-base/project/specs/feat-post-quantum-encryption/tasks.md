# Tasks: Post-Quantum Cryptography Wave 0 — ADR, Ledger Schema & Layer A Anti-Overclaim Guard (#13767)

> Derived from finalized plan: `knowledge-base/project/plans/2026-12-08-feat-pqc-adr-ledger-schema-anti-overclaim-guard-plan.md`
> Branch: `feat-post-quantum-encryption` | Issue: `#13767` (Wave 0 of Epic `#13780`) | Lane: `cross-domain`
> Hard constraint: **do NOT modify `knowledge-base/legal/art30-reverification-triggers.yml`** (PA-8 log-retention only).

## Phase 1: PQC Architecture ADR & ADR-140/141 Cross-Links

- [ ] 1.1 Verify next free ADR ordinal against `origin/main` and all `origin/*` refs via `bash scripts/check-adr-ordinals.sh` (provisional `ADR-343`, skipping `ADR-342` claimed on `origin/feat-one-shot-13602-merge-pr-phase7-line-split`).
- [ ] 1.2 Author `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (`status: accepted`, `related: [13780, 13767]`, `brand_survival_threshold: single-user incident`):
  - [ ] 1.2.1 Codify 3-Class Cryptographic Triage (Class A symmetric ≥256-bit / SHA-256 — verify/pin, do NOT churn; Class B HNDL KEX/encapsulation — hybrid FIPS 203/OpenSSH/age with classical fallback preserved; Class C signatures/PKI — crypto-agility + CLA archival timestamping in `#13779`).
  - [ ] 1.2.2 Codify PQC Claimability Contract aligned with `knowledge-base/legal/public-security-claim-ledger.md` C1–C6 (zero public PQC claims until live-measured on `production-image` and CLO-attested).
  - [ ] 1.2.3 Codify Soleur-internal vs. portable user-repo plugin boundary (advisory-first user-repo checks in `#13773`/`#13775`, zero Hetzner/internal-ledger coupling, classical fallback preserved across Waves 1–4).
  - [ ] 1.2.4 Codify `< 3,000`-line modularization trigger for `scripts/lint-encryption-posture.py` before Wave 1 (`#13768`), expanded sweep surface (disjoint from `bot-pr-with-synthetic-checks` `ALLOWED_PATHS`), and Layer A honesty limits (`docs/legal/` + legal mirrors only; `ADR-281` C5 whole-surface public PQC guard assigned to `#13776`/`#13779`).
- [ ] 1.3 Add `related_adrs:` entries and append-only cross-link addenda pointing to `ADR-343` in `ADR-140-encryption-posture-as-a-design-time-default.md` and `ADR-141-encryption-posture-layer-b-live-reconcile-deferred.md`.
- [ ] 1.4 Verify with `bash scripts/check-adr-ordinals.sh` and `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`.

## Phase 2: Schema & Ledger Extension (`schema_version: 1`)

- [ ] 2.1 Surgically extend `scripts/encryption-posture-ledger.schema.json` (preserving `schema_version: 1` and `additionalProperties: false`):
  - [ ] 2.1.1 Add optional top-level `asymmetric_primitives[]` and trimmed Wave-0 `providers[]` (`provider`, `tier`, `compliance_posture_key`, `dpa_status`, `retrieved_on`, optional `expenses_provider`, `tracking_issue`, `notes`).
  - [ ] 2.1.2 Add optional `stores[].at_rest` fields: `symmetric_key_bits` (int ≥ 128), `pqc_status` (`symmetric-256-grover-safe | hybrid-pqc | classical-only | unverified | plaintext-exception`).
  - [ ] 2.1.3 Add optional `connections[].in_transit` fields: `min_tls_version`, `pqc_kex`, `pqc_evidence`, `pqc_exception` (`$ref: #/definitions/exception`).
- [ ] 2.2 Update `scripts/encryption-posture-ledger.json` (zero literal `10.0.1.10` or quoted `"web-1"` anywhere in the file):
  - [ ] 2.2.1 Expand `apps/web-platform/lib/supabase/{client,server,service,tenant}.ts` into 4 explicit paths.
  - [ ] 2.2.2 Populate `symmetric_key_bits` and `pqc_status` on all 25 existing stores (12 AES-256-attested `provider-managed` → `symmetric-256-grover-safe`; 8 LUKS rows + `betterstack.logs` + `cloudflare_pages_project.docs` → `unverified`; 3 `plaintext-exception` → `plaintext-exception`).
  - [ ] 2.2.3 Add store #26 `byok.encryption_envelope` (`app-layer-envelope:aes-256-gcm-hkdf-sha256`, `evidence: "apps/web-platform/server/byok.ts:createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 })"`, `symmetric_key_bits: 256`, `pqc_status: "symmetric-256-grover-safe"`, `disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage"`, tracked `#2612`) and add `"byok.encryption_envelope"` to `non_iac_stores[]` (8 total).
  - [ ] 2.2.4 Populate `min_tls_version`, `pqc_kex`, `pqc_evidence` across all 22 existing connections (8 owned `classical-exception` with `pqc_exception` expiring `2027-03-06`, 12 `vendor-blocked` with NO `pqc_exception`, 2 `n/a-plaintext-exception`).
  - [ ] 2.2.5 Add connection #23 `deploy.soleur.ai -> web-1 webhook (:9000)` (`cert_verification: "off"`, `min_tls_version: "none"`, `pqc_kex: "n/a-plaintext-exception"`, `disclosed_as: "not-publicly-claimed"`, `exception` tracked by `#13782` with `expires_on: "2027-03-06"`).
  - [ ] 2.2.6 Populate 7 distinct `asymmetric_primitives[]` rows (`keyward.age_recovery_escrow` [Class B], `keyward.ed25519_envelopes` [Class C], `github_app.rs256_jwt`, `cosign_sigstore.keyless_signatures`, `freetsa.rfc3161_cla_timestamps`, `web_push.vapid_ecdsa_p256`, `cloudflare.dnssec_soleur_ai` [`disabled` / `#12982`]).
  - [ ] 2.2.7 Seed 13 trimmed `providers[]` rows (12 Tier-1 + `Plausible` Tier-2, guarding all 5 open Art. 28(3) DPAs; `Proton AG` sets `expenses_provider: "Proton"`; `Sentry` sets `compliance_posture_key: "not-in-dpa-table"`).

## Phase 3: Layer A Linter Implementation (`scripts/lint-encryption-posture.py`)

- [ ] 3.1 Extend `OPTIONAL_TOP` and structural `validate_ledger()` (strictly structural only — preserve `MB-4` single-enforcement boundary):
  - [ ] 3.1.1 Enforce `additionalProperties` allowed-key sets on `at_rest`, `in_transit`, `asymmetric_primitives[]`, `providers[]`.
  - [ ] 3.1.2 Enforce types (`not isinstance(v, bool)` on `symmetric_key_bits`), enums, duplicate-name checks (`asymmetric_primitives[].primitive`, `providers[].provider`), ISO date syntax, and parameterized shallow `_validate_exception(exc, prefix, key=...)`.
  - [ ] 3.1.3 Parameterize `check_exception_block(..., key: str = "exception")` and extract shared `check_retrieved_on_age(label, retrieved_on, today, max_days, fails, warn_days=0)`.
- [ ] 3.2 Implement Guard 1 (`check_pqc_overclaim` + `check_legal_corpus_unlinked_pqc`, `# MUTATION-TARGET: MB-P1` & `MB-P2`):
  - [ ] 3.2.1 Pre-initialize `regions: list[str] = []` immediately above the 4-space-indented `regions = check_disclosed_as_resolves(` line in `check_at_rest()` to protect `G1-7` `sed`-reorder mutation.
  - [ ] 3.2.2 Enforce widened `PQC_OVERCLAIM_RE` across stores, connections, `asymmetric_primitives[]` (plus `does_not_defend_check()`), `PQC_ASYM_OVERCLAIM_RE` on `symmetric-256-grover-safe` stores, and corpus-wide unlinked PQC scan over `docs/legal/*.md` and `plugins/soleur/docs/pages/legal/*.md`.
  - [ ] 3.2.3 Enforce `pqc_kex` ↔ `pqc_exception` polarity (`classical-exception` requires valid ≤90d `pqc_exception`; `vendor-blocked` / verified PQC / plaintext-exception FORBID `pqc_exception`).
- [ ] 3.3 Implement Guard 2 (`check_providers`, `# MUTATION-TARGET: MB-P3` & `MB-P4`):
  - [ ] 3.3.1 Fail closed if `providers[]` is non-empty and `compliance-posture.md` or `expenses.md` is missing or symlinked.
  - [ ] 3.3.2 Parse markdown tables using escaped-pipe splitting (`re.split(r"(?<!\\)\|", line)` + unescape `\|`), header-name column lookup, and leading-token `DPA Status` anchor (`^NOT EXECUTED\b`, `^PENDING\b`, `^SIGNED\b`, `^AUTO\b` + leading parenthetical `verification pending`).
  - [ ] 3.3.3 Enforce DPA parity + corporate-suffix-normalized bidirectional `not-in-dpa-table` anti-dodge check, Tier-1 `expenses.md` parity (defaulting to `provider`, excluding `retired` rows), future-date rejection (`retrieved_on > today`), 14-day advance `::warning::` (`age >= 166d`), 180-day FAIL, and CFO/CLO-friendly `FAIL:` messages.
- [ ] 3.4 Implement Guard 3 (`check_enforced_at_paths` + `check_app_layer_envelope`, `# MUTATION-TARGET: MB-P5` & `MB-P6`):
  - [ ] 3.4.1 Extract every explicit repo-relative path from `connections[].enforced_at` and `asymmetric_primitives[].enforced_at` (anchored start ignoring URLs/host paths, strip trailing `:;,.)]`, reject `{`/`}` in path tokens, `>= 1` floor, all paths symlink-confined via `_resolve_confined_path`).
  - [ ] 3.4.2 Upgrade `app-layer-envelope:` branch to reject empty `<scheme>`, split `evidence` via `split(":", 1)`, verify `len(anchor) >= MIN_ANCHOR_LEN`, and verify anchor verbatim in `_enforcement_view()` (`js_comment_view` / `line_comment_view`).
- [ ] 3.5 Implement Guard 4 (`check_luks_cipher_flags`, `# MUTATION-TARGET: MB-P7`):
  - [ ] 3.5.1 Scan each LUKS `device_binding` row's own resolved apparatus files (excluding `*.test.*`) in `_infra_view()`, joining `\\\n` continuations first, matching `cryptsetup` commands containing `luksFormat` (flags before or after subcommand), slicing at first unquoted shell command separator (`;;`, `||`, `&&`, `;`, `|`), stripping `_REDIRECT_RE`, failing closed on `shlex.split` errors, and rejecting any explicit weak `--cipher`/`-c` (`!= aes-xts-plain64`) or `--key-size`/`-s` (`!= 512`).
- [ ] 3.6 Run `python3 scripts/lint-encryption-posture.py --repo-sweep --report` and confirm `26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS`.

## Phase 4: Mutation Battery, Test Suite, Affected-Paths Parity & Full Verification

- [ ] 4.1 Extend `scripts/lint-encryption-posture.test.sh`:
  - [ ] 4.1.1 Update `conn()` in `$G_ROOT` fixture builder to write and cite a synthetic file under `$G_ROOT/pm` (shell-variable path) instead of `"enforced_at": "fixture"` so all 10 existing `G1-*`/`G2-*` tests and `MB-14/G1-3` stay green.
  - [ ] 4.1.2 Update `WC-30` `WC30_TODAY` calculation to `max(max(all_expires) - 90d, max(provider_retrieved_on))` covering `exception.expires_on`, `pqc_exception.expires_on`, and `providers[].retrieved_on`.
  - [ ] 4.1.3 Add grouped `PQC-*` synthesized fixture tests using `$PQC_FIXTURE` / `$PQC_DIR` root variable names (never `*REPO*`/`*PROJECT*`/`*ROOT*`, never literal production paths, never `10.0.1.10` or `"web-1"`) covering Guards 1–4, `Proton AG` (`\|` + `not PENDING`), `Better Stack` (`NOT EXECUTED ... PENDING`), 14-day `::warning::` & 180d/future `retrieved_on`, `SDK_URL=${sdk_url}` / URLs / colon-in-anchor, flag-first `cryptsetup`, `*.test.sh` exclusion, and non-canonical must-PASS + escape rows.
  - [ ] 4.1.4 Add bidirectional `run_mutation` tests for `MB-P1`..`MB-P7`, verify `G1-7` still passes, and bump `MIN_CASES` to exact `TOTAL` (zero slack).
- [ ] 4.2 Derive and add every newly resolved real-tree file (including `glob:docs/legal/**.md`, `glob:plugins/soleur/docs/pages/legal/**.md`, `compliance-posture.md`, `expenses.md`, `byok.ts`, and all connection/primitive paths) to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in `scripts/lib/test-affected-paths.sh`.
- [ ] 4.3 Run full verification battery:
  - [ ] 4.3.1 `bash scripts/lint-encryption-posture.test.sh` (0 failed, exact `TOTAL == MIN_CASES`, runtime well under `WEIGHT_DRIFT` 2× threshold)
  - [ ] 4.3.2 `python3 scripts/lint-encryption-posture.py --repo-sweep --report`
  - [ ] 4.3.3 `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - [ ] 4.3.4 `cd apps/web-platform && ./node_modules/.bin/vitest run test/seo-config-rules.test.ts`
  - [ ] 4.3.5 `bash scripts/check-adr-ordinals.sh`
  - [ ] 4.3.6 `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - [ ] 4.3.7 `bash plugins/soleur/test/c4-count-parity.test.sh`
  - [ ] 4.3.8 `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`
  - [ ] 4.3.9 `bash scripts/test-affected-kb-consumers.test.sh`
  - [ ] 4.3.10 `git diff --quiet origin/main...HEAD -- knowledge-base/legal/art30-reverification-triggers.yml && git diff --quiet -- knowledge-base/legal/art30-reverification-triggers.yml`
