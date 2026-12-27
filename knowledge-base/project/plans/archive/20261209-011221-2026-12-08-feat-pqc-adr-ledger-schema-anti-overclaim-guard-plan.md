---
title: "feat(pqc): author PQC architecture ADR, extend encryption-posture ledger schema, and add Layer A anti-overclaim guard"
type: feat
date: 2026-12-08
slug: feat-pqc-adr-ledger-schema-anti-overclaim-guard
branch: feat-post-quantum-encryption
issue: 13767
closes: 13767
priority: p1-high
domain: cross-domain
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): author PQC architecture ADR, extend encryption-posture ledger schema, and add Layer A anti-overclaim guard

## Enhancement Summary

**Deepened on:** 2026-12-08
**Sections enhanced:** 9 (Premise Validation, Technical Approach & Guards 1–4, Implementation Phases, Files to Edit, User-Brand Impact, Observability, Encryption Posture, Scope Check, Acceptance Criteria & Dependencies)
**Research agents used:** Learnings & Precedent-Diff Analyst, Verify-the-Negative & Attribution Auditor, Security Sentinel & Code Quality Reviewer, Test-Design & Performance Oracle Reviewer, Data-Integrity / Observability / User-Impact Reviewer, Git-History / ADR / Guardrails Specialist

### Key Improvements

1. **Closed critical Guard 1–4 bypasses & equivalent-mutant traps before coding:** Fixed `resolve_disclosed_as()` long-anchor truncation (`idx + len(anchor) + 300`), replaced `±300`-char corpus exemption bleed (`docs/legal/privacy-policy.md` §11 lines 735/736 sit 66 chars apart) with exact-line two-tier exemption (`MB-P1` vs. `MB-P1b`), added `_normalize_legal_text()` to defeat `_PQC_`/HTML/Unicode-dash bypasses, switched Guard 4 from `line_comment_view()` (inverted-polarity false-green on quoted `#`) to a shared quote-aware `_extract_luksformat_invocations()` helper used by both `apparatus_mappers()` and `check_luks_cipher_flags()` (making `MB-P7` killable on flag-before-subcommand forms), restricted Guard 3 prefixes to code roots (`require_apps=True` on `app-layer-envelope` blocking ledger self-certification `#8175`), and added inverse `pqc_kex == "n/a-plaintext-exception"` iff `cert_verification == "off"` checks in `MB-P2`.
2. **Hardened Guard 2 against real-repo markdown & multi-row traps:** Fixed `GitHub`'s multi-row `expenses.md` `retired`-last overwrite by aggregating a `set[str]` of statuses per `Provider`, stripped HTML comments/fences/markdown wrappers, pinned leading-token `AUTO (...)` parsing + NFKD/alias/collapsed `not-in-dpa-table` checks (Vendor column only), enumerated all 13 `providers[]` rows explicitly, and extended `WC30_TODAY` to include `stores[].at_rest.retrieved_on`.
3. **Resolved live citation, observability & repo-guardrail gaps:** Fixed swapped issue trackers (`#13778` for Inngest `stunnel4`, `#13771` for OpenSSH/Terraform SSH, `#6425/#6441` for ADR-114 I2), fixed blocking Phase 4.7 `discoverability_test.expected_output` (`"PASS"`), added 3-site sweep-surface doc coupling (`.github/actions/bot-pr-with-synthetic-checks/action.yml` + `scripts/required-checks.txt` + `ADR-140`), embedded the exact 34-file + 2-glob `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` delta, added `scan_apparatus()` caching (~500–600 ms/sweep win) + batched fixture/mutant compilation (~12.3–12.7s projected CI vs. 22.9s `WEIGHT_DRIFT` cap), and pinned `oracle.py` / `fixture-relative-assert` constraints.

### New Considerations Discovered

- `ADR-343` YAML frontmatter MUST NOT carry an `adr:` key (`scripts/check-adr-ordinals.sh` Layer 4 / `adr-frontmatter-ordinal-guard.test.ts`), and `ADR-343` must codify full `public-security-claim-ledger.md` C1–C6 clauses (including C1 merge-base anti-self-certification, C2 evidence decay, C3 human-principal sign-off beyond agent CLO, C4 6-file atomic lockstep, and C6 non-waiver).
- `scripts/lint-encryption-posture.py` line 12 sustains `scripts/test-affected-kb-consumers.baseline.txt` row `b1` — do not alter it, never add uncovered `knowledge-base/...` paths to Python docstrings/`FAIL:` strings, and never write literal production code paths anywhere in `scripts/lint-encryption-posture.test.sh` (even in `#` comments).

## Overview

Establish the Wave 0 architectural and static-verification foundation for Epic #13780 (Post-Quantum Cryptography program). This work authors a PQC Architecture ADR (provisional `ADR-343`) extending `ADR-140` and `ADR-141`, extends `scripts/encryption-posture-ledger.schema.json` and `scripts/encryption-posture-ledger.json` with structured PQC metadata (including `byok.encryption_envelope`, the `deploy.soleur.ai -> web-1 webhook (:9000)` tunnel hop, 7 `asymmetric_primitives`, and `providers`), and upgrades hermetic Layer A (`scripts/lint-encryption-posture.py` and `scripts/lint-encryption-posture.test.sh`) with a PQC anti-overclaim guard, provider DPA/expense cross-checks, connection `enforced_at` code resolution, and unconditional LUKS weak-cipher rejection while leaving `knowledge-base/legal/art30-reverification-triggers.yml` untouched.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality (Verified 2026-12-08) | Plan Response |
|---|---|---|
| Brainstorm/spec cites `#10136` as an open issue | `#10136` is **CLOSED**; both zot connection rows carry a signed accepted-risk record (`knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`, landed in PR `#12064`) expiring `2027-01-31`. | Cite `#10136` as a closed accepted-risk record expiring `2027-01-31` in ADR-343 and ledger metadata. |
| Issue `#13767` names `deploy.soleur.ai -> http://10.0.1.10:9000` | `apps/web-platform/infra/web-hosts-generic.test.sh` enforces zero-headroom repo-wide ratchets across non-markdown files (including JSON & test scripts): `IP_CEIL=318` for `10\.0\.1\.10([^0-9]\|$)` (live 318) and `KEY_CEIL=419` for `"web-1"` (live 419). Also, the live `cloudflared` connector runs on `web-2` (`10.0.1.11`) and forwards to `web-1:9000` in plain HTTP carrying HMAC-signed `/hooks/infra-config` Doppler payloads. | Name the connection `deploy.soleur.ai -> web-1 webhook (:9000)` (unquoted `web-1`, referencing `var.web_hosts[web-1].private_ip:9000` with zero literal `10.0.1.10` or quoted `"web-1"`), mark `cert_verification: "off"` + `pqc_kex: "n/a-plaintext-exception"`, and attach a 90-day `exception` block (`expires_on: "2027-03-06"`) tracked by dedicated open issue `#13782`. |
| Issue `#13767` lists DNSSEC in `asymmetric_primitives` | `apps/web-platform/infra/variables.tf` locks `cf_zone_dnssec_enabled == false` (`#12931`, re-enable tracked `#12982`); `cloudflare_zone_dnssec.soleur_ai` has `count = 0`. | Record DNSSEC in `asymmetric_primitives[]` accurately as currently disabled (`count = 0`, re-enable tracked `#12982`; ECDSA P-256 Algorithm 13 when enabled) — never assert active signing. |
| Initial assumption that GitHub App RS256 lives in `git-auth.ts` | `apps/web-platform/server/git-auth.ts` owns git-data SSH keys only. GitHub App RS256 lives in `apps/web-platform/server/github-app.ts` (`createAppJwt`, `alg: "RS256"`, `createSign("RSA-SHA256")`) and `apps/web-platform/server/github/app-client.ts`. | Anchor the `github_app_rs256` `asymmetric_primitives[]` row on `apps/web-platform/server/github-app.ts` + `app-client.ts`. |
| Issue `#13767` asks for explicit `--cipher aes-xts-plain64 --key-size 512` LUKS assertions "(once pinned in W1.5)" | All 5 production `cryptsetup luksFormat` sites (`cloud-init-registry.yml`, `cloud-init-inngest.yml`, `workspaces-luks-provision.sh`, `cloud-init-git-data.yml`, `workspaces-cutover.sh`) currently omit `--cipher` and `--key-size` until Wave 1.5 (`#13772`), and `inngest-redis-luks.test.sh` contains unpinned negative fixtures. | Reject any *explicit* weak `--cipher`/`-c` or `--key-size`/`-s` on `cryptsetup ... luksFormat` unconditionally in Wave 0 (excluding `*.test.*` files, binding per-row apparatus, slicing at shell command separators), and keep all 8 LUKS rows `pqc_status: "unverified"` until Wave 1.5 (`#13772`) pins all 5 formatters and enables mandatory `--cipher aes-xts-plain64 --key-size 512` unconditionally (no permanent opt-out boolean). |
| Issue `#13767` asks to enforce `enforced_at` code resolution on connections | Only 1 of 22 existing `connections[].enforced_at` values uses a `{a,b}` brace glob (`apps/web-platform/lib/supabase/{client,server,service,tenant}.ts`), while prose includes `SDK_URL=${sdk_url}`, trailing colons/semicolons, and `https://` URLs; `lint-encryption-posture.test.sh` `conn()` hardcodes `"enforced_at": "fixture"` across 10 existing tests. | Expand that single ledger entry to 4 explicit paths, cut custom brace expansion (reject `{`/`}` in path tokens), extract/confine **every** repo-relative path (`>= 1` floor, ignoring URLs/host paths, stripping trailing `:;,.)]`), update `conn()` in `lint-encryption-posture.test.sh` to cite a synthetic file, and resolve `app-layer-envelope:<scheme>` `evidence` (`split(":", 1)`) against comment-stripped code. |
| `byok.encryption_envelope` public claim status | `docs/legal/privacy-policy.md` §11 explicitly claims `"User API keys are encrypted using AES-256-GCM before storage."` (`data-protection-disclosure.md` marks it `FULFILLED`). | Set `byok.encryption_envelope` `disclosed_as` to `"docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage"` (never `not-publicly-claimed`). |
| Keyward `age_r` PQ readiness | At plan time, `apps/keyward/bin/keyward-admin.ts` enforced `AGE_RECIPIENT_RE = /^age1[0-9a-z]{58}$/` and `LIMITS.maxAgeRBytes = 1024` with PR `#13760` OPEN. PR `#13760` subsequently merged to `origin/main` (`19ba661748`), shipping `age1pq1` hybrid ML-KEM-768+X25519 enforcement and `maxAgeRBytes = 4096`. | Synced `keyward.age_recovery_escrow` to `pqc_status: "hybrid-pqc"` post-merge of PR `#13760` (commit `997154aeff`), cross-referencing `#13762` (slice B PQ TLS & ML-DSA/keygen coupling) and Wave 1.5 `#13772`. |
| `scripts/lib/test-affected-paths.sh` edge set | `WC-30` runs `--repo-sweep` against the real repo, so any newly read repo files must be registered in `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`. | Extend `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in the same PR so CI's affected-paths selector never skips `lint-encryption-posture.test.sh` on edits to newly verified files. |

## Research Insights

### Premise Validation (Phase 0.6)

- **Target & Epic issues:** `#13767` (OPEN, Milestone `Phase 4: Validate + Scale`, no closing PRs) and parent Epic `#13780` (OPEN). Sibling Wave 1 issues `#13768`, `#13770`, `#13772` and related trackers `#6893`, `#6923`, `#8620`, `#2612`, `#13762` are all OPEN; PR `#13760` (Keyward PQ recovery) subsequently merged to `origin/main` (`19ba661748`) and the ledger was synced in `997154aeff`.
- **Collision pre-check:** `collision-precheck.sh 13767` returned exit 10 naming PR `#13766` (`foreign=none`), which is this branch's own draft PR (`feat-post-quantum-encryption`, commit `4673d8710f`) — not a duplicate.
- **Stale premise caught (`#10136`):** Brainstorm/spec cited `#10136` as open; live `gh issue view 10136` shows it is **CLOSED** (accepted-risk record signed until `2027-01-31` in `knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`, landed in PR `#12064`). Plan cites `#10136` as a closed accepted-risk record expiring `2027-01-31`.
- **Ledger & linter baseline:** `scripts/encryption-posture-ledger.json` currently has **25 stores, 22 connections, 7 `non_iac_stores`, `live_coverage_floor: 4`**, and passes `python3 scripts/lint-encryption-posture.py --repo-sweep` in ~3.8s with 0 failures. `scripts/lint-encryption-posture.test.sh` enforces `MIN_CASES=248` and 28 `# MUTATION-TARGET:` blocks (35 `run_mutation*` calls).
- **Zero-headroom ratchets caught (`apps/web-platform/infra/web-hosts-generic.test.sh`):** Tracks `10\.0\.1\.10([^0-9]|$)` (`IP_CEIL=318`, live 318 — 0 headroom) and `"web-1"` (`KEY_CEIL=419`, live 419 — 0 headroom) across all tracked non-markdown files, INCLUDING `scripts/encryption-posture-ledger.json` and `scripts/lint-encryption-posture.test.sh`. All new JSON/test entries MUST avoid literal `10.0.1.10` and quoted `"web-1"`.
- **Legal PQC baseline:** `grep -rniE "post-quantum|quantum-safe|quantum-resistant|ML-KEM|ML-DSA|Kyber|Dilithium|\bPQC\b"` and widened `_normalize_legal_text` + `PQC_OVERCLAIM_RE` across all 18 files in `docs/legal/` and `plugins/soleur/docs/pages/legal/` return **0 hits** today.
- **ADR corpus:** Highest ordinal on `origin/main` is `ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`, and `ADR-342` (`ADR-342-session-hold-record-gates-gh-pr-merge.md`) is already claimed on pushed remote branch `origin/feat-one-shot-13602-merge-pr-phase7-line-split` → provisional ordinal **`ADR-343`** (re-verified against freshly-fetched `origin/main` and all `origin/*` refs at ship time). Neither `ADR-140` nor `ADR-141` rejected PQC schema fields, PQC anti-overclaim guards, or provider PQC tracking; `ADR-140` rejects `AGENTS.md` `hr-*` rules (domain-scoped placement) and declaration-only gates.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. **P1 (Architectural Contract):** One accepted ADR (provisional `ADR-343`, cross-linked from `ADR-140` & `ADR-141`) settles 3-Class PQC triage, PQC claimability (`public-security-claim-ledger.md` C1–C6), and the Soleur-internal vs. portable user-repo plugin boundary.
2. **P2 (PQC Ledger Schema & Seed):** `encryption-posture-ledger.schema.json`, `encryption-posture-ledger.json`, and `validate_ledger()` model PQC posture across all stores (26, adding `byok.encryption_envelope`), all connections (23, adding `deploy.soleur.ai -> web-1 webhook (:9000)`), `asymmetric_primitives[]` (7), and `providers[]` (13-row seed covering all 5 open DPAs aligned with `#13768`), keeping `schema_version: 1` backwards-compatible with existing synthesized fixtures.
3. **P3 (Owned vs. Vendor-Blocked Exception Separation):** Owned `classical-exception` connections require `pqc_exception` with ≤90d `expires_on`; `vendor-blocked` rows are forbidden from carrying a 90d merge-freeze `pqc_exception` clock.
4. **P4 (Layer A PQC Anti-Overclaim Guard):** Hermetic CI fails if any store, connection, or `asymmetric_primitives[]` row without verified PQC posture cites a `disclosed_as` anchor (canonical `docs/legal/` or published mirror `plugins/soleur/docs/pages/legal/`) matching widened `PQC_OVERCLAIM_RE`, OR if any unlinked `PQC_OVERCLAIM_RE` match appears anywhere in `docs/legal/*.md` or `plugins/soleur/docs/pages/legal/*.md`; `symmetric-256-grover-safe` stores never exempt asymmetric/blanket PQC tokens (`ML-KEM|ML-DSA|SLH-DSA|Kyber|Dilithium|X25519MLKEM|mlkem|sntrup761|post[\s-]quantum|PQC`).
5. **P5 (Provider DPA & Expenses Cross-Check):** Hermetic CI validates `providers[]` entries against `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`, escaped-pipe aware + leading-token anchored) and `knowledge-base/operations/expenses.md` (`## Recurring`, defaulting Tier-1 lookup to `provider`), failing closed if KB files are absent/symlinked when `providers[]` is non-empty, plus `retrieved_on` staleness + future-date rejection.
6. **P6 (Connection `enforced_at` & `app-layer-envelope` Code Resolution):** Hermetic CI resolves every repo-relative file path extracted from `connections[].enforced_at` and `asymmetric_primitives[].enforced_at` (explicit paths only — no brace globs, confined to `--repo-root`, no symlinks, `>= 1` floor) and resolves `app-layer-envelope:<scheme>` `evidence` (`split(":", 1)`) against comment-stripped code.
7. **P7 (LUKS Weak Cipher/Key-Size Guard):** Hermetic CI rejects any explicit weak `--cipher`/`-c` (other than `aes-xts-plain64`) or `--key-size`/`-s` (other than `512`) on per-row resolved `cryptsetup ... luksFormat` sites unconditionally in Wave 0 (excluding `*.test.*`), leaving unconditional mandatory-flag enforcement to Wave 1.5 (`#13772`) when all 5 formatters are pinned (no permanent opt-out boolean).
8. **P8 (PA-8 Boundary):** `knowledge-base/legal/art30-reverification-triggers.yml` has zero diff (both committed vs `origin/main...HEAD` and working tree).

**Cut List (mechanisms rejected before/during review):**

- **`schema_version: 2` bump** → P2 → `OPTIONAL_TOP` additive keys on `schema_version: 1` (ADR-141 `live_coverage_floor` precedent) cover P2 without breaking existing synthesized fixtures.
- **External `jsonschema` Python dependency** → P2 → existing hand-rolled stdlib `validate_ledger()` in `scripts/lint-encryption-posture.py` covers P2 hermetically with zero new dependencies.
- **Separate `scripts/lint-pqc-posture.py` script / new CI job** → P4–P7 → extending `scripts/lint-encryption-posture.py` rides the already-armed `encryption-posture` required check in `ci.yml` `test` aggregator (ADR-140 Addendum 2026-09-23) without touching `ci.yml` or `ci-test-aggregator-diagnosis.test.sh` W3.
- **Duplicate date-arithmetic / legal-mirror readers** → P3/P4 → reuse parameterized `check_exception_block(..., key="exception")`, shared `check_retrieved_on_age()`, and `check_disclosed_as_resolves()` in `scripts/lint-encryption-posture.py`.
- **`at_rest.luks_cipher_pinned` opt-in boolean (`MB-P8`)** → P7 → Ask 8 defers mandatory flags to W1.5 (`#13772`), zero prod rows use it in Wave 0, and a permanent boolean defaulting to `false` creates a future opt-out footgun + `bind_mounted_onto` silent no-op. Ship unconditional weak-flag rejection (`MB-P7`) now; flip mandatory flags on unconditionally in `#13772`.
- **Custom `{a,b}` brace-glob parser in Guard 3** → P6 → only 1 of 22 ledger connections uses braces; expanding that 1 row into 4 explicit paths and rejecting `{`/`}` in path tokens cuts ~40 LOC and avoids `SDK_URL=${sdk_url}` collisions.
- **`providers[].verify_by` & unconsumed Wave 1 probe fields in Wave 0** → P5 → trimmed to only the 5 required + 3 optional fields Guard 2 reads today; Wave 1 (`#13768`) adds probe fields (`tls_endpoints`, `expected_kex_group`, `roadmap_url`, `target_date`, `verify_by`, etc.) additively when the weekly probe ships.

### Relevant File Paths & Codebase Facts

- `scripts/encryption-posture-ledger.schema.json` — Draft-07 schema (`additionalProperties: false` on root/store/at_rest/connection/in_transit/exception).
- `scripts/encryption-posture-ledger.json` — 25 stores, 22 connections, 7 `non_iac_stores`, `live_coverage_floor: 4`.
- `scripts/lint-encryption-posture.py` — 2,511 lines, Python stdlib only; `REQUIRED_TOP`, `OPTIONAL_TOP`, `check_at_rest`, `check_connection`, `check_luks_row`, `check_exception_block`, `check_disclosed_as_resolves`, `_enforcement_view`, `hcl_views`, `line_comment_view`, `_luksopen_positionals`, `js_comment_view`.
- `scripts/lint-encryption-posture.test.sh` — 2,836 lines, `MIN_CASES=248`, `WC-30` real-repo sweep (`WC30_TODAY = max(expires_on) - 90d`), `run_mutation`, `run_mutation_inverse`, `run_mutation_sed`.
- `scripts/lib/test-affected-paths.sh` — `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` (consumed dynamically by `scripts/test-all.sh` via `run_suite "scripts/lint-encryption-posture"` + `_aff_label_map`) must include every real-tree file the extended linter reads.
- `apps/web-platform/server/byok.ts` — `ALGORITHM = "aes-256-gcm"`, `hkdfSync("sha256", ...)`, `authTagLength: 16` (`encryptKey`, `decryptKey`, `decryptKeyLegacy`, `zeroize`).
- `apps/web-platform/infra/tunnel.tf` + `webhook.service` + `hooks.json.tmpl` — `deploy.${var.app_domain_base}` → `http://${var.web_hosts["web-1"].private_ip}:9000` (plain HTTP private-net hop from `web-2` connector to `web-1`, authenticated via HMAC-SHA256 `X-Signature-256`; `/hooks/infra-config` carries base64 Doppler tokens).
- `apps/keyward/bin/keyward-admin.ts` (`AGE_RECIPIENT_RE = /^age1[0-9a-z]{58}$/`, `ackRecovery`, Ed25519) & `apps/keyward/worker/src/label-do.js` (`age_r`, `LIMITS.maxAgeRBytes = 1024`, Ed25519 `verifySignature`).
- `apps/web-platform/server/github-app.ts` (`createAppJwt`, `alg: "RS256"`, `createSign("RSA-SHA256")`) + `apps/web-platform/server/github/app-client.ts`.
- `.github/workflows/{reusable-release,build-inngest-bootstrap-image,build-inngest-config-bundle}.yml` + `apps/web-platform/infra/{ci-deploy.sh,cloud-init-inngest.yml,cosign-trusted-root.json}` (Cosign v3.1.1 keyless Fulcio/Rekor ECDSA P-256/P-384 + Ed25519).
- `.github/workflows/cla-evidence-timestamp.yml` + `apps/cla-evidence/freetsa/{cacert.pem,tsa.crt}` (FreeTSA RFC 3161: RSA-4096 CA + ECDSA P-384 TSA).
- `apps/web-platform/server/notifications.ts` + `apps/web-platform/lib/push-subscription.ts` (Web Push VAPID RFC 8292 ECDSA P-256 / RFC 8291 ECDH P-256).
- `apps/web-platform/infra/dns.tf` + `variables.tf` (`cloudflare_zone_dnssec.soleur_ai`, `cf_zone_dnssec_enabled` currently locked `false` under `#12931` / `#12982`).
- `apps/web-platform/test/seo-config-rules.test.ts` — asserts `connections` with `disclosed_as === "docs/legal/privacy-policy.md:Encryption in transit"` has length 1.
- `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`: 13 rows, 5 open/pending/not-executed) & `knowledge-base/operations/expenses.md` (`## Recurring`: 21 distinct providers).

### Applicable Institutional Learnings

- `2026-12-08-encryption-posture-bind-mount-luks-and-one-hop-fixture-paths.md` — compose synthetic fixture paths via shell variables (e.g. `$INFRA/...`), never literal production paths, so `test-affected-kb-consumers.test.sh` does not crawl unrelated production files; preserve lexical comment/boundary handling.
- `2026-10-11-a-linter-arm-and-its-router-read-different-views-so-a-decoy-chose-the-arm.md` — router and arm must read the exact same comment-stripped view; pair every load-bearing check with `# MUTATION-TARGET: MB-*` tested in both directions; document what a PASS does NOT grade in the ADR.
- `2026-07-24-a-security-gate-detector-nearly-shipped-the-false-green-it-was-built-to-prevent.md` — audit every `return None`/`continue`/`except` for fail-open shortcuts; calibrate against real repo scripts (line continuations, redirections like `2>>"$LOG"`).
- `2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md` (`#7493`) — include non-canonical must-PASS fixtures; assert mutations actually changed the file (`cmp`); keep per-layer anti-vacuity floors (`MIN_CASES`).
- `2026-09-18-every-mechanism-was-validated-against-the-tree-before-its-own-backfill.md` (`#8299`) — every Guard Contract needs an implication row (precondition holds while target property fails) and post-backfill validation against the tree after remediation lands.
- `2026-09-14-a-registry-that-carries-its-own-hash-certifies-itself.md` (`#8175`) — name the external anchor (what outside the commit must move for a weakening to pass) for every guard.
- `2026-07-05-adr-ordinal-collision-on-rebase-renumber-mine-not-mains.md` — check `scripts/check-adr-ordinals.sh` and sweep all planning artifacts on any ADR renumber.

### External Standards Verified (Phase 1.6)

- **NIST FIPS 203 (ML-KEM) & TLS 1.3 `X25519MLKEM768`:** IANA TLS Supported Groups codepoint `4588` (`0x11ec`), standardized in RFC 10024 combining classical X25519 + ML-KEM-768.
- **OpenSSH hybrid PQC KEX:** `sntrup761x25519-sha512@openssh.com` (OpenSSH 9.0+); `mlkem768x25519-sha256` added in OpenSSH 9.9 and default in OpenSSH 10.0+ (`WarnWeakCrypto` in 10.1+).
- **`age` hybrid PQC recipients:** `age1pq1...` Bech32 recipients (~2,000 chars; ML-KEM-768 1,184-byte public key + X25519 via HPKE, identity `AGE-SECRET-KEY-PQ-1...`, stanza `mlkem768x25519`, introduced in `age` v1.3.0; prohibits mixing PQ and classical recipients on one ciphertext).

### Functional Overlap & Stack Skills

- **Functional overlap (Phase 1.5b):** Zero existing scripts in `scripts/` or `plugins/soleur/scripts/` cross-check `compliance-posture.md` `## Vendor DPA Status`, cross-check `expenses.md` providers, resolve connection `enforced_at` paths, or parse `cryptsetup luksFormat` `--cipher`/`--key-size` flags. (`scripts/tenant-dpa-register-guard.sh` provides a clean header-name-resolved markdown table parsing precedent.)
- **Stack skills (Phase 1.5):** Wave 0 edits only Markdown (ADRs), JSON (ledger/schema), Python stdlib (`scripts/lint-encryption-posture.py`), and Bash (`scripts/lint-encryption-posture.test.sh`, `scripts/lib/test-affected-paths.sh`). No TypeScript, Next.js/React, Mastra, or UI surfaces are edited.

### CLAUDE.md & Constitution Conventions Applied

- Hermetic Layer A (offline, stdlib Python only, no network/credentials, symlink-confined reads).
- Content anchors only, never line numbers (`cq-cite-content-anchor-not-line-number`).
- Operator-protection signals printed to stdout; FAIL diagnostics clearly formatted (`FAIL: <what> -> <fix>`).
- Shell scripts use `#!/usr/bin/env bash` and `set -euo pipefail`; synthesized fixtures only (`cq-test-fixtures-synthesized-only`).
- `scripts/lint-infra-no-human-steps.py` scans both `knowledge-base/project/plans/` and `knowledge-base/engineering/architecture/decisions/`; avoid pairing human-actor words with infra imperatives on same/adjacent lines.

## Open Code-Review Overlap

None — queried 200 open `code-review` issues against all 7 planned edited files (`encryption-posture-ledger.schema.json`, `encryption-posture-ledger.json`, `lint-encryption-posture.py`, `lint-encryption-posture.test.sh`, `test-affected-paths.sh`, `ADR-140`, `ADR-141`); zero matches returned.

## Problem Statement

Following the December 2, 2026 NSA/ONCD/CISA advisory (*"Immediate Actions to Push Toward Post-Quantum"*) and major hyperscaler announcements accelerating PQC deadlines to 2027, Soleur scoped Epic `#13780` across 13 sub-issues (`#13767`–`#13779`). Before Wave 1–4 component migrations and weekly provider probes can land, Wave 0 (`#13767`) must close three structural gaps in the existing ADR-140/ADR-141 control plane:

1. **No unified PQC architectural contract:** Nothing in `knowledge-base/engineering/architecture/decisions/` distinguishes Grover-safe 256-bit symmetric primitives (no churn), urgent Harvest-Now-Decrypt-Later (HNDL) asymmetric key exchange/encapsulation (hybrid PQC with classical fallback preserved), and non-HNDL asymmetric signatures/PKI (crypto-agility + archival timestamp planning), nor defines the claimability contract (`public-security-claim-ledger.md` C1–C6) or the Soleur-internal vs. portable user-repo plugin boundary.
2. **Binary encryption-posture schema:** `scripts/encryption-posture-ledger.json` (25 stores, 22 connections) and `scripts/encryption-posture-ledger.schema.json` verify only `luks`/`tls` presence and `cert_verification: on`. They cannot represent `pqc_kex`, `min_tls_version`, `symmetric_key_bits`, `pqc_status`, `asymmetric_primitives`, or `providers` (including DPA parity against `compliance-posture.md`), and omit both `byok.encryption_envelope` (`apps/web-platform/server/byok.ts`) and the `deploy.soleur.ai -> web-1 webhook (:9000)` plain-HTTP private-network tunnel hop.
3. **No Layer A PQC anti-overclaim guard or connection/cipher static resolution:** `scripts/lint-encryption-posture.py` checks only `LUKS|encrypt|TLS|verifi` on plaintext/`cert_verification: off` rows, never verifies that `connections[].enforced_at` or `app-layer-envelope` `evidence` resolves to real code, never cross-checks `providers[]` against `compliance-posture.md` / `expenses.md`, and never inspects `cryptsetup luksFormat` `--cipher` / `--key-size` flags.

## Proposed Solution

Extend the existing ADR-140/ADR-141 Layer A machinery in place — staying 100% hermetic, offline, Python stdlib-only, and backwards-compatible with `schema_version: 1` and all 248 existing test cases — across four sequential implementation phases:

1. **Author provisional `ADR-343` and cross-link `ADR-140` / `ADR-141`:** Codify the 3-Class Cryptographic Triage, PQC Claimability Contract (C1–C6), Soleur-internal vs. portable user-repo boundary, and what a Layer A PASS does and does not grade.
2. **Extend `encryption-posture-ledger.schema.json` and `encryption-posture-ledger.json`:** Add additive optional PQC fields on `stores[].at_rest` and `connections[].in_transit`, add optional top-level `asymmetric_primitives[]` and `providers[]` arrays, seed `byok.encryption_envelope` (store #26, `non_iac_stores` #8) and `deploy.soleur.ai -> web-1 webhook (:9000)` (connection #23), classify every real row honestly (zero unmeasured `hybrid-mlkem` / `hybrid-sntrup` claims in Wave 0), and seed initial Tier-1 `providers[]` rows aligned with `#13768`.
3. **Extend `scripts/lint-encryption-posture.py`:** Add schema validation + 4 fail-closed Layer A guards with explicit `# MUTATION-TARGET: MB-P*` blocks, reusing `check_exception_block()`, `check_disclosed_as_resolves()`, `_resolve_confined_path()`, and `_infra_view()` / `_enforcement_view()`.
4. **Extend `scripts/lint-encryption-posture.test.sh` and `scripts/lib/test-affected-paths.sh`:** Add synthesized fixture suites (`PQC-*`), bidirectional mutation-battery entries (`MB-P1`–`MB-P7`), non-canonical must-PASS rows, escape rows, raise `MIN_CASES` to exact `TOTAL`, extend `WC-30` `WC30_TODAY` extraction to cover `pqc_exception.expires_on` and `providers[].retrieved_on`, and register newly read real-tree paths in `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`.

## Technical Approach

### Architecture & Schema Design

#### 1. Provisional ADR-343 (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`)

- **Status & Frontmatter:** `status: accepted`, `date: 2026-12-08`, `issue: 13767`, `related: [13780, 13767]`, `amends: [ADR-140, ADR-141]`, `supersedes: none`, `related_adrs: [ADR-140-encryption-posture-as-a-design-time-default, ADR-141-encryption-posture-layer-b-live-reconcile-deferred, ADR-341-off-provider-authenticated-key-release-for-git-data-luks]`, `brand_survival_threshold: single-user incident`. **MUST NOT include an `adr:` YAML frontmatter key** (`scripts/check-adr-ordinals.sh` Layer 4 / `adr-frontmatter-ordinal-guard.test.ts`).
- **3-Class Cryptographic Triage:**
  - **Class A (Symmetric ≥256-bit & SHA-256/HKDF/HMAC-SHA256):** Already Grover-resistant (~128-bit PQ security). Verify and explicitly pin (`AES-256-GCM`, LUKS2 `aes-xts-plain64` 512-bit XTS key, `SHA-256`/`HKDF-SHA256`/`HMAC-SHA256`); **do NOT churn**.
  - **Class B (Asymmetric Key Exchange & Encapsulation — TLS KEX, SSH KEX, offline escrow):** Active HNDL priority. Migrate to NIST FIPS 203 hybrid modes (`X25519MLKEM768` IANA `0x11ec` / RFC 10024 for TLS 1.3; `mlkem768x25519-sha256` OpenSSH 9.9+/10.0 default with `sntrup761x25519-sha512@openssh.com` + classical fallback; `age1pq1...` ML-KEM-768+X25519 HPKE via `age` v1.3+). Never strip classical fallback while webhooks, browsers, or Terraform Go `crypto/ssh` still require it.
  - **Class C (Asymmetric Digital Signatures & PKI):** Non-HNDL for short-lived authentication tokens/sessions (GitHub App RS256, Cosign/Sigstore Fulcio/Rekor ECDSA/Ed25519, Keyward Ed25519, Web Push VAPID ECDSA P-256, DNSSEC ECDSA P-256). Exception: 10+ year CLA RFC 3161 archival timestamps (FreeTSA RSA-4096/ECDSA-P384) require archival PQ re-timestamping/anchoring (Wave 4 `#13779`). Enforce crypto-agility and track vendor timelines.
- **PQC Claimability Contract (`public-security-claim-ledger.md` C1–C6):** Zero public PQC claims in `docs/legal/`, Eleventy mirrors, marketing, or in-app copy until every hop of the claimed path satisfies all six publication criteria:
  - **C1 (Merge-base anti-self-certification & weakest-row rule):** A PR modifying a ledger row's status/evidence cannot also publish a claim relying on that row (evaluated at merge base); every `[residual]` is stated in the sentence; weakest mapped row governs; Wave 4 `#13779` extends `public-security-claim-ledger.md`'s topic scope (`I`/`E`/`A`) or adds a sibling PQC topic prefix under identical C1–C6 rules.
  - **C2 (Evidence decay gate):** `git diff <measured-commit>..origin/main` across instrumented paths, instruments, decision record, and lockfiles is empty, with every `gh:run` resolvable and re-run at base with `0 skipped`.
  - **C3 (Human-principal sign-off & compliance gates):** An agent-authored CLO record alone does not satisfy C3 — the human principal signs the exact wording after a committed CLO review file, and open `compliance-posture.md` rows gating that wording (including the 5 open Art. 28(3) vendor DPAs) must be resolved or explicitly disclosed.
  - **C4 (6-file atomic lockstep) & C6 (Non-waiver):** Canonical legal docs, Eleventy mirrors, `article-30-register.md`, and `legal-doc-shas.ts` ship together; a `published-measured` disclosure never clears an assurance.
  - **Correction-note contract (learning `2026-10-27`):** If a future `*(Corrected ...)*` or `**Last Updated:**` legal amendment note quotes a retired PQC phrase verbatim, Guard 1 MUST NOT be weakened with naive prefix/`sed` stripping — use paren-depth-aware italic/amendment span tracking with a counted occurrence cap.
- **Soleur-Internal vs. Soleur-User Plugin Boundary & Product Guardrails:** Soleur's Hetzner/Cloudflare/Supabase ledger (`scripts/encryption-posture-ledger.json`) and internal Layer A linter stay repo-internal; portable user-repo checks (`preflight` Check 12 in `#13773`, `verification-scaffold` `pqc-crypto-lint` in `#13775`) read only generic crypto/config signals, never couple to Soleur's internal ledger or Hetzner topology, and **ship advisory-first** so customer repos are never blocked by vendor-blocked PQC dependencies. Classical fallback MUST remain preserved across downstream Waves 1–4 while BYOK flows, user webhooks, browsers, or Terraform Go `crypto/ssh` still depend on it.
- **Modularization Trigger & Reader Checklist:** Record an explicit engineering hygiene trigger to split `scripts/lint-encryption-posture.py` helpers into `scripts/lib/encryption_posture/` before Wave 1 (`#13768`) pushes the single-file linter past 3,000 lines, listing every name-keyed reader to audit before moving files (`scripts/lib/test-affected-paths.sh`, `plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`, `plugins/soleur/test/fixture-relative-assert.baseline.txt`, `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv`, `scripts/test-affected-kb-consumers.test.sh` + `scripts/test-affected-kb-consumers.baseline.txt`, and `scripts/lint-encryption-posture.test.sh`'s `SUT_EXEC` compile and `run_mutation*` harness).
- **What a Layer A PASS does NOT grade (honesty gate):** Static schema/code resolution cannot prove live runtime cipher/KEX negotiation on remote endpoints (covered by Wave 1 `#13768` weekly probe) or live guest-LUKS active cipher on running volumes (covered by Wave 1.5 `#13772` `workspaces-luks-verify.yml`). Guard 1 inspects `docs/legal/**/*.md` and `plugins/soleur/docs/pages/legal/**/*.md` ONLY — it does NOT scan marketing pages, blog posts, `README.md`, `llms.txt`, JSON-LD, or in-app UI copy; the broader `ADR-281` / `public-security-claim-ledger.md` C5 whole-surface public PQC claim guard is explicitly assigned to `#13776` / `#13779`. Guard 3 resolves repo-prefixed code paths only (secondary bare basenames in existing prose like `bastion-egress.sh`, `ci-ssh-key.tf`, `model.c4` are not resolved). Also record the expanded `encryption-posture` sweep surface across all three coupled sites (`ADR-140` addendum, `.github/actions/bot-pr-with-synthetic-checks/action.yml` comment lines 225–230, and `scripts/required-checks.txt` comment lines 61–68, keeping `ALLOWED_PATHS = {knowledge-base/project/weakness-digest.md}` disjoint).

#### 2. Additive `schema_version: 1` Extensions (`scripts/encryption-posture-ledger.schema.json` + `scripts/lint-encryption-posture.py`)

All new top-level keys and row-level properties are **optional in the schema** (validated strictly whenever present) so existing synthesized test fixtures remain valid while every row in the committed `scripts/encryption-posture-ledger.json` populates them completely. **Single-enforcement boundary (`MB-4` invariant):** `validate_ledger()` enforces strictly structural checks only — types (`not isinstance(v, bool)` on integers), enums, `additionalProperties` allowed-key sets on `at_rest`/`in_transit`/`asymmetric_primitives[]`/`providers[]`, duplicate-name checks on `asymmetric_primitives[].primitive` and `providers[].provider`, ISO date syntax, and shallow `_validate_exception(exc, prefix, key=...)` (`isinstance(exc, dict)`). All cross-field polarity, consistency, staleness, and parity rules live solely inside their sweep-time `# MUTATION-TARGET: MB-P*` blocks so every mutant is independently killable.

- **Top-level optional keys** (`OPTIONAL_TOP = ("live_coverage_floor", "asymmetric_primitives", "providers")`):
  - `asymmetric_primitives`: array of objects (`additionalProperties: false`, required: `primitive`, `class` (`"class-b-kex-escrow"` | `"class-c-signature-pki"`), `algorithm`, `pqc_status` (`"hybrid-pqc"` | `"pqc-only"` | `"classical-only"` | `"vendor-blocked"` | `"disabled"`), `enforced_at`, `does_not_defend`, `disclosed_as`; optional: `tracking_issue`, `notes`).
  - `providers`: array of objects (`additionalProperties: false`, **trimmed to Wave 0's verified fields only** — required: `provider`, `tier` (`"tier-1"` | `"tier-2"`), `compliance_posture_key` (string vendor name in `compliance-posture.md` `## Vendor DPA Status`, or literal `"not-in-dpa-table"`), `dpa_status` (`"signed"` | `"auto"` | `"auto-verification-pending"` | `"pending"` | `"not-executed"` | `"not-in-dpa-table"`), `retrieved_on` (`YYYY-MM-DD`); optional: `expenses_provider` (string overriding `provider` in `expenses.md` `## Recurring`, or literal `"not-in-expenses"`), `tracking_issue` (`^#[0-9]+$`), `notes`). Wave 1 (`#13768`) adds probe-consumed fields (`tls_endpoints`, `expected_kex_group`, `at_rest_pqc_status`, `signing_pqc_status`, `roadmap_url`, `target_date`, `verify_by`) additively when the weekly probe ships.
- **`stores[].at_rest` optional keys:**
  - `symmetric_key_bits`: integer (`not isinstance(v, bool)`, `>= 128`; set to `256` ONLY on `symmetric-256-grover-safe` stores, omitted on `unverified` and `plaintext-exception` stores).
  - `pqc_status`: enum `["symmetric-256-grover-safe", "hybrid-pqc", "classical-only", "unverified", "plaintext-exception"]`. Bidirectional sweep-time consistency rules: `mechanism == "plaintext-exception"` **iff** `pqc_status == "plaintext-exception"` (when `pqc_status` is present) and `plaintext-exception` MUST NOT carry `symmetric_key_bits`; `symmetric-256-grover-safe` requires `symmetric_key_bits >= 256`.
- **`connections[].in_transit` optional keys:**
  - `min_tls_version`: enum `["1.2", "1.3", "ssh-2", "none"]`.
  - `pqc_kex`: enum `["hybrid-mlkem", "hybrid-sntrup", "classical-exception", "vendor-blocked", "n/a-plaintext-exception"]`.
  - `pqc_evidence`: string (`minLength: 8`).
  - `pqc_exception`: `$ref: #/definitions/exception`. **Strict separation & inverse-consistency rules (enforced at sweep time inside `MB-P2`, NEVER nested around `check_exception_block`, via parameterized `check_exception_block(..., key="pqc_exception")`):**
    - `pqc_kex == "classical-exception"` REQUIRES `pqc_exception` (enforcing ≤90d `expires_on` + `tracking_issue`).
    - `pqc_kex == "vendor-blocked"` MUST NOT carry `pqc_exception` (prevents third-party vendor timelines from imposing 90-day repo-wide merge-freeze clocks; requires `pqc_evidence` with `len(strip()) >= 8`).
    - `pqc_kex in ("hybrid-mlkem", "hybrid-sntrup", "n/a-plaintext-exception")` MUST NOT carry `pqc_exception`.
    - `pqc_kex == "n/a-plaintext-exception"` **iff** `cert_verification == "off"` (whenever `pqc_kex` is present — closes the inverse bypass where `cert_verification: "on"` + `n/a-plaintext-exception` dodges both `exception` and `pqc_exception`).
    - `min_tls_version == "none"` requires `cert_verification == "off"`; `pqc_kex == "hybrid-mlkem"` requires `min_tls_version == "1.3"`; `pqc_kex == "hybrid-sntrup"` requires `min_tls_version == "ssh-2"`; `pqc_kex in {"vendor-blocked", "hybrid-mlkem", "hybrid-sntrup"}` requires `pqc_evidence` (`len(strip()) >= 8`).

#### 3. Four Layer A Guards in `scripts/lint-encryption-posture.py`

1. **Guard 1 — Layer A PQC Anti-Overclaim Guard (`check_pqc_overclaim` [`MB-P1`] + `check_legal_corpus_unlinked_pqc` [`MB-P1b`] + `pqc_exception` polarity [`MB-P2`]):**
   - **Legal text normalizer (`_normalize_legal_text`):** Runs `html.unescape()`, strips inline HTML tags (`span|strong|em|b|i|code|a|u|mark|small|sub|sup|wbr`), replaces block HTML tags with a space, removes zero-width/soft-hyphen chars (`\u00ad\u200b-\u200d\ufeff`), normalizes Unicode dashes (`\u2010-\u2015\u2212\ufe58\ufe63\uff0d` → `-`), strips `*`/`~`/`` ` `` and boundary `_` (defeating `_PQC_` `\b` and `**post**-quantum` bypasses while keeping YAML frontmatter `description:` and HTML comments scanned).
   - **Compiled regexes (verified 0 false positives across all 18 live legal files):**
     - `PQC_OVERCLAIM_RE`: `(?<![A-Za-z0-9])(?:post[\s-]?quantum|quantum[\s-]?(?:safe|resistant|proof|resilient|secure)|ML[\s_-]?KEM|ML[\s_-]?DSA|SLH[\s_-]?DSA|FN[\s_-]?DSA|Kyber|Dilithium|SPHINCS\+?|PQC|X25519MLKEM\d*|mlkem\d+\w*|sntrup761\w*|age1pq1|FIPS[\s-]?(?:203|204|205)|CNSA[\s-]?2\.0)(?![A-Za-z0-9])` (`re.IGNORECASE`)
     - `PQC_ASYM_OVERCLAIM_RE`: same pattern **excluding** `quantum[\s-]?resistant` (so `symmetric-256-grover-safe` stores NEVER authorize asymmetric algorithm tokens OR blanket `"post-quantum"`/`"quantum-safe"`/`"PQC"` claims).
   - **`resolve_disclosed_as()` & `G1-7` preservation:** Fix `resolve_disclosed_as()` window end from `idx + 300` to `min(len(text), idx + len(anchor) + 300)` (preventing long-anchor truncation), and catch `(OSError, ValueError)` + reject `"\x00"` in `_no_symlink()`. Preserve `check_disclosed_as_resolves(label, disclosed, repo_root, fails) -> list[str]` exact 4-arg signature; in `check_at_rest()`, pre-initialize `regions: list[str] = []` immediately above the 4-space-indented `regions = check_disclosed_as_resolves(...)` line and invoke `check_pqc_overclaim()` + store PQC consistency checks **before** `if mech == "luks": return` so LUKS rows are guarded and `G1-7` `sed`-reorder never hits `UnboundLocalError`.
   - **Split-responsibility anti-overclaim (no `MB-P1` equivalent mutant & no `±300`-char cross-bullet bleed):**
     - Per-row `check_pqc_overclaim()` (`# MUTATION-TARGET: MB-P1`) grades every `stores[]`, `connections[]`, and `asymmetric_primitives[]` row's resolved `disclosed_as` regions (also calling `does_not_defend_check()` on `asymmetric_primitives[]`).
     - Record every resolved `disclosed_as` anchor's **exact enclosing `\n`-delimited line `[line_start, line_end)`** (never `±300` chars, because `docs/legal/privacy-policy.md` §11 lines 735 and 736 sit only 66 chars apart!) into `cited_line_spans` (two-tier: `full_pqc_lines` vs. `grover_only_lines` vs. `unverified_cited_lines`).
     - Corpus-wide `check_legal_corpus_unlinked_pqc()` (`# MUTATION-TARGET: MB-P1b`) walks `docs/legal/` and `plugins/soleur/docs/pages/legal/` recursively via `os.walk(..., followlinks=False)` (failing closed on any symlink file or directory), normalizes each line, and fails on any `PQC_OVERCLAIM_RE` match on a line **outside** `cited_line_spans` (preventing double-reporting with `MB-P1` so both `MB-P1` and `MB-P1b` are independently killable with exact `nfail == 1`).
   - Enforces `pqc_kex` ↔ `pqc_exception` polarity & inverse consistency (`# MUTATION-TARGET: MB-P2`) in `check_connection()` (never nested around `check_exception_block`).

2. **Guard 2 — Provider DPA & Expenses Cross-Check (`check_providers`, `# MUTATION-TARGET: MB-P3`, `MB-P4`, `MB-P4b`):**
   - Runs whenever `bool(ledger.get("providers"))` is true (absent/empty = no-op for legacy fixtures).
   - Reuses a shared helper `check_retrieved_on_age(label, retrieved_on, today, max_days, fails, warn_days=0)` (shared with `check_provider_managed(365)`): rejects `retrieved_on > today` (blocks `2099-01-01`), fails when `age > max_days` (`PROVIDER_STALE_DAYS = 180`), and in an `elif warn_days and (max_days - age) <= warn_days:` branch emits a 14-day advance `::warning::` (`age >= 166d`) (`# MUTATION-TARGET: MB-P4b`).
   - **Non-engineering-friendly diagnostics:** Every Guard 2 `FAIL:` line names the exact provider row, source KB file (`compliance-posture.md` or `expenses.md`), and concrete one-line remediation (using short filenames only — never uncovered `knowledge-base/...` literal paths in docstrings/`FAIL:` strings per `oracle.py` discipline).
   - **Fail-closed KB file resolution:** When `providers[]` is non-empty, `knowledge-base/legal/compliance-posture.md` and `knowledge-base/operations/expenses.md` MUST exist under `--repo-root` and pass `_resolve_confined_path()` (missing file or symlink escape FAILS closed).
   - **Precedent-aligned markdown table parser (aligned with `scripts/tenant-dpa-register-guard.sh`):**
     - Strips HTML comments (`<!-- ... -->`) and fenced code blocks before section extraction; requires exact trimmed `^##[ \t]+<section>$` occurring **exactly once**; skips non-pipe preamble lines (`Source: ...`); terminates on ANY `^#{1,6}[ \t]` heading (preventing `## One-Time` bleed in `expenses.md`); fails closed on missing `^:?-+:?$` separator row, duplicate required header columns, second table under same heading, or 0 parsed data rows.
     - Strips leading/trailing outer pipes FIRST, splits on unescaped pipes (`re.split(r"(?<!\\)(?:\\\\)*\|", line)` or char-scanner), unescapes `\| → |` and `\\ → \`, unwraps `[label](../url) -> label`, and strips `**`/`__`/`*`/`` ` ``/`_` wrappers before matching cells (handling `Proton AG`, `Sentry Team`, and bold/backticked statuses).
     - Fails closed on duplicate normalized `Vendor` rows in `compliance-posture.md`.
     - Classifies `DPA Status` strictly by **leading token anchored at cell start** (`head = cell.split("[", 1)[0]`): `^NOT EXECUTED\b` → `"not-executed"`, `^PENDING\b` → `"pending"`, `^SIGNED\b` → `"signed"`, `^AUTO\s*\(([^()\[\]]*)\)` containing `verification pending` → `"auto-verification-pending"`, else `^AUTO\b` → `"auto"`; unrecognized leading tokens FAIL closed.
     - If `compliance_posture_key != "not-in-dpa-table"`: key MUST exist in the parsed `Vendor` column AND `dpa_status` MUST equal the mapped status (`# MUTATION-TARGET: MB-P3`).
     - If `compliance_posture_key == "not-in-dpa-table"`: `dpa_status` MUST be `"not-in-dpa-table"` AND neither `provider` nor `expenses_provider` may match any `Vendor` column cell (Vendor column ONLY — `Notes` mentions `Sentry`!) after NFKD diacritic folding, parenthetical alias extraction, punctuation/corporate-suffix stripping (`inc/llc/gmbh/pbc/ag/sro/limited/ltd/ou/corp/corporation/sas/sa/sarl/bv/plc/co`), checking word-boundary containment, space-collapsed containment (`len >= 4`, catching `BetterStack`/`ProtonMail`), and equal non-generic first token (`len >= 5`, catching `Hetzner Cloud` vs. `Hetzner Online`).
   - **Multi-row expenses parity (`# MUTATION-TARGET: MB-P4`):** Aggregates a **`set[str]`** of lowercased normalized `Status` values per `Provider` in `expenses.md` `## Recurring` (preventing `GitHub`'s trailing `retired` row from overwriting its `active` row!). For every `tier == "tier-1"` row, resolves `exp_key = row.get("expenses_provider") or row["provider"]`; unless `exp_key == "not-in-expenses"`, `exp_key` MUST exist with `any(s not in {"retired", "deferred"} for s in statuses)`.

3. **Guard 3 — Connection `enforced_at` & `app-layer-envelope` Evidence Code Resolution (`check_enforced_at_paths`, `check_app_layer_envelope`, `# MUTATION-TARGET: MB-P5` & `MB-P6`):**
   - `check_enforced_at_paths(label, enforced_at, repo_root, fails)` runs on every `connections[]` row AND every `asymmetric_primitives[]` row:
     - Restricts code-enforcement prefixes strictly to `.github/`, `apps/`, `scripts/`, `infra/`, `plugins/` (excluding `docs/` and `knowledge-base/` so prose docs cannot satisfy code resolution).
     - Anchors token start at ``(?:^|[\s,;(\[\"'`])`` (never `://` or `/`) and strips trailing ``[:;,.)\]\"'`]``, closing quoted broken-path evasion while ignoring URLs/host paths.
     - Rejects `{`, `}`, `..`, or `\x00` inside any extracted path token (`"list explicit repo-relative paths, no brace globs"` — never trips on prose like `SDK_URL=${sdk_url}`).
     - Fails closed if **zero** repo-relative paths are extracted (`# MUTATION-TARGET: MB-P5`), OR if **any** extracted path fails `_resolve_confined_path(p, repo_root)` (non-existent file, directory instead of file, `..`, symlink escape).
   - `check_app_layer_envelope(store, ar, repo_root, cache, fails)` upgrades the existing `app-layer-envelope:` branch in `check_at_rest()`:
     - Rejects bare/whitespace-only `app-layer-envelope:` scheme.
     - Splits `evidence` on the **first colon only** (`evidence.split(":", 1)`, preserving colons inside `{ authTagLength: 16 }`), requiring `len(anchor.strip()) >= MIN_ANCHOR_LEN` (8) and no `\r`/`\n`.
     - Resolves `<repo-relative-path>` via `_resolve_confined_path(path_str, repo_root, require_apps=True)` AND rejects `*.test.*`, `*.spec.*`, `*.md`, `*.json`, `*.tsx` (blocking ledger self-certification `#8175` and `.tsx` JSX comment-stripper edge cases), then verifies `<anchor>` appears verbatim in `_enforcement_view(target, cache)` (`# MUTATION-TARGET: MB-P6`).

4. **Guard 4 — LUKS Unconditional Weak Cipher/Key-Size Guard (`_extract_luksformat_invocations` + `check_luks_cipher_flags`, `# MUTATION-TARGET: MB-P7`):**
   - **Shared quote-aware command extractor (`_extract_luksformat_invocations(raw_text, is_yaml)`):** Used by **BOTH** `apparatus_mappers()` (router) and `check_luks_cipher_flags()` (arm) — eliminating router-vs-arm desync so `MB-P7` is killable even on flag-before-subcommand fixtures!
     - **Quote-aware comment stripping (fixes inverted polarity of `line_comment_view()`):** Joins `\\\r?\n` continuations, unwraps YAML list-item strings (`- "cryptsetup ..."`) and inline execve arrays (`- [cryptsetup, ...]`) for `.yml`/`.yaml`, strips `#` comments ONLY **outside** quotes, tokenizes with `shlex.shlex(..., posix=True, punctuation_chars=";|&<>()")` (failing closed on `ValueError` whenever `cryptsetup` and `luksFormat` both appear on the logical line), splits into simple commands on `{";", ";;", "|", "||", "&&", "&", "(", ")"}` (preventing live `workspaces-luks-provision.sh` `luksOpen ... || fatal "... luksFormat ..."` false hits!), strips leading `VAR=val` env assignments and wrapper prefixes (`sudo`, `env`, `timeout`, `command`, `exec`, `nice`, `ionice`, `nohup` + flags/duration), and matches `posixpath.basename(cmd) == "cryptsetup"` with `"luksFormat"` before `--`.
   - **Complete GNU `popt` flag parser (`_parse_cryptsetup_cipher_flags`):** Parses `--cipher`/`--key-size` (`--flag value` and `--flag=value`) AND char-by-char short-flag clusters (`-c aes-cbc`, `-caes-cbc`, `-c=aes-cbc`, `-qs256`, `-s 256`), stops at `--`, and fails closed on dangling flags with no value. If any `--cipher`/`-c` is present and not `aes-xts-plain64`, OR any `--key-size`/`-s` is present and not `512`, FAIL immediately (`# MUTATION-TARGET: MB-P7`).
   - **Coverage & performance:** Runs per LUKS `device_binding` row against that row's own non-test resolved apparatus files (failing closed if excluding `*.test.*` empties the set) PLUS a belt-and-suspenders sweep across all non-test `infra_files` (catching any weak `luksFormat` factored into a helper script without `luksOpen`). Cache `scan_apparatus()` in `cache` (4 lines, mirroring `scan_mount_evidence()`), saving ~500–600 ms per real-tree sweep.
   - Unconditional mandatory-flag enforcement (`--cipher aes-xts-plain64 --key-size 512` required on every formatter) lands directly in Wave 1.5 (`#13772`) in the same PR that pins the 5 production formatters — no permanent `luks_cipher_pinned` opt-out boolean.

### Implementation Phases

#### Phase 1: PQC Architecture ADR & Three-Site Sweep-Surface Cross-Links

- Verify next free ADR ordinal against freshly-fetched `origin/main` and `origin/*` refs via `scripts/check-adr-ordinals.sh` (provisional `ADR-343`, skipping `ADR-342` already claimed on `origin/feat-one-shot-13602-merge-pr-phase7-line-split`).
- Author `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (with NO `adr:` frontmatter key) covering 3-Class triage, full `public-security-claim-ledger.md` C1–C6 claimability contract + correction-note rule, Soleur-internal vs. advisory-first user-repo plugin boundary, `< 3,000`-line modularization trigger + reader checklist, Layer A static guarantees & honesty limits, and Wave 0–4 roadmap pointers.
- Add `related_adrs:` entries and append-only dated addenda to `ADR-140` (documenting the widened sweep surface) and `ADR-141`.
- Update the two coupled sweep-surface comment blocks (comment-only edits, matching PR `#13621` precedent, leaving `ALLOWED_PATHS` and check names untouched):
  - `.github/actions/bot-pr-with-synthetic-checks/action.yml` (comment lines 225–230 above `ALLOWED_PATHS=`)
  - `scripts/required-checks.txt` (comment lines 61–68 above `test`)
- Verify with `bash scripts/check-adr-ordinals.sh`, `bun test plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`, `bash plugins/soleur/test/bot-synthetic-unreachability.test.sh`, `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`, and `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`.

#### Phase 2: Schema & Ledger Extension

- Surgically extend `scripts/encryption-posture-ledger.schema.json` (preserving `schema_version: 1` and existing formatting).
- Update `scripts/encryption-posture-ledger.json`:
  - Expand the 1 brace-glob `enforced_at` (`apps/web-platform/lib/supabase/{client,server,service,tenant}.ts`) to 4 explicit paths.
  - Populate `pqc_status` on all 25 existing stores and `symmetric_key_bits: 256` ONLY on the 12 AES-256-attested `provider-managed` stores (8 Cloudflare R2 buckets, `doppler.secrets`, `supabase.inngest`, `supabase.prd`, `keyward.durable_objects` → `symmetric_key_bits: 256`, `pqc_status: "symmetric-256-grover-safe"`; 10 unverified stores — all 8 LUKS rows [7 `device_binding` + 1 `bind_mounted_onto`] until `#13772` pins ciphers plus `betterstack.logs` & `cloudflare_pages_project.docs` → `pqc_status: "unverified"`, omit `symmetric_key_bits`; 3 `plaintext-exception` stores → `pqc_status: "plaintext-exception"`, omit `symmetric_key_bits`).
  - Add store #26 `byok.encryption_envelope` (`kind: "secret-store"`, `mechanism: "app-layer-envelope:aes-256-gcm-hkdf-sha256"`, `evidence: "apps/web-platform/server/byok.ts:createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 })"`, `symmetric_key_bits: 256`, `pqc_status: "symmetric-256-grover-safe"`, `disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage"`, `live_verification: "unavailable:code-verified envelope encryption; master-key KMS envelope tracked #2612"`, plus `"byok.encryption_envelope"` added to `non_iac_stores[]` → 8 total).
  - Add `min_tls_version`, `pqc_kex`, `pqc_evidence` to all 22 existing connections using the live-verified issue partition (zero unmeasured `hybrid-mlkem`/`hybrid-sntrup` claims in Wave 0):
    - **8 owned `classical-exception` rows** (`pqc_exception` with `expires_on: "2027-03-06"`): #6 (`web -> inngest :8443` `stunnel4`, `#13778`), #7 (`inngest -> app.soleur.ai`, `#13770`), #8 (`CF edge -> web origin`, `#13770`), #9/#11/#12/#14/#15 (5 OpenSSH hops, `#13771`).
    - **12 `vendor-blocked` rows** (NO `pqc_exception`): #1 Supabase, #3/#4/#17/#18 Better Stack, #10 Terraform Go `crypto/ssh` (`#13771`), #13/#20 Sentry, #16 Ubuntu apt, #19 `keyward.soleur.ai` (pending `#13768` live probe), #21 `api.cloudflare.com`, #22 `api.github.com`.
    - **2 existing + 1 new `n/a-plaintext-exception` rows**: #2/#5 zot (`#10136`) and #23 webhook (`#13782`).
  - Add connection #23 `deploy.soleur.ai -> web-1 webhook (:9000)` (`enforced_at: "apps/web-platform/infra/tunnel.tf (deploy ingress_rule); apps/web-platform/infra/webhook.service; apps/web-platform/infra/hooks.json.tmpl (payload-hmac-sha256 X-Signature-256)"`, `cert_verification: "off"`, `min_tls_version: "none"`, `pqc_kex: "n/a-plaintext-exception"`, `disclosed_as: "not-publicly-claimed"`, `exception` with `tracking_issue: "#13782"` and `expires_on: "2027-03-06"`; zero literal `10.0.1.10` or quoted `"web-1"`).
  - Populate `asymmetric_primitives[]` (7 distinct entries: `keyward.age_recovery_escrow` [Class B], `keyward.ed25519_envelopes` [Class C], `github_app.rs256_jwt` [Class C], `cosign_sigstore.keyless_signatures` [Class C], `freetsa.rfc3161_cla_timestamps` [Class C], `web_push.vapid_ecdsa_p256` [Class C], `cloudflare.dnssec_soleur_ai` [Class C, `pqc_status: "disabled"`, `#12982`]).
  - Seed `providers[]` with the exact **13 trimmed rows** verified against `compliance-posture.md` and `expenses.md` (fields: `provider`, `tier`, `compliance_posture_key`, `dpa_status`, `retrieved_on`, optional `expenses_provider`/`tracking_issue`/`notes`; `Google LLC (osv.dev)` is deferred to Wave 1 `#13768` as `tier-2` since it is `AUTO` and not billed in `expenses.md`):
    1. `Hetzner` (`tier-1`, `Hetzner Online GmbH`, `signed`)
    2. `Supabase` (`tier-1`, `Supabase Inc`, `signed`)
    3. `Stripe` (`tier-1`, `Stripe Inc`, `auto` — `expenses.md` `test-mode`)
    4. `Cloudflare` (`tier-1`, `Cloudflare Inc`, `auto`)
    5. `Resend` (`tier-1`, `Resend Inc`, `auto`)
    6. `Doppler` (`tier-1`, `Doppler Inc`, `auto-verification-pending` — `expenses.md` `free-tier`; open DPA #1/5)
    7. `Anthropic` (`tier-1`, `Anthropic PBC`, `auto`)
    8. `GitHub` (`tier-1`, `GitHub Inc`, `pending` — `expenses.md` has both `active` & `retired` rows; open DPA #2/5)
    9. `Flagsmith` (`tier-1`, `Bullet Train Limited (Flagsmith)`, `auto`)
    10. `Better Stack` (`tier-1`, `Better Stack s.r.o.`, `not-executed`; open DPA #3/5)
    11. `Proton AG` (`tier-1`, `Proton AG`, `not-executed`, `expenses_provider: "Proton"`; open DPA #4/5)
    12. `Sentry` (`tier-1`, `not-in-dpa-table`, `not-in-dpa-table`)
    13. `Plausible` (`tier-2`, `Plausible Analytics (Plausible Insights OÜ)`, `pending`; open DPA #5/5)

#### Phase 3: Layer A Linter Implementation

- Implement structural `validate_ledger()` extensions (strictly structural — types, `not isinstance(v, bool)` on `symmetric_key_bits`, `additionalProperties` allowed-key sets verified against all 248 existing fixtures, duplicate-name checks, shallow `_validate_exception`), `scan_apparatus()` caching, and Guards 1–4 in `scripts/lint-encryption-posture.py` (`# MUTATION-TARGET: MB-P1`, `MB-P1b`, `MB-P2`, `MB-P3`, `MB-P4`, `MB-P4b`, `MB-P5`, `MB-P6`, `MB-P7`). Preserve line 12 of `scripts/lint-encryption-posture.py` (sustains `test-affected-kb-consumers.baseline.txt` row `b1`) and never embed uncovered `knowledge-base/...` literal paths in docstrings or `FAIL:` messages.
- Run `python3 scripts/lint-encryption-posture.py --repo-sweep --report` and confirm 26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS.
- Verify `git diff --quiet origin/main...HEAD -- knowledge-base/legal/art30-reverification-triggers.yml` AND `git diff --quiet -- knowledge-base/legal/art30-reverification-triggers.yml` both exit `0`.

#### Phase 4: Mutation Battery, Test Suite, Performance & Affected-Paths Parity

- Extend `scripts/lint-encryption-posture.test.sh` (using `write_file "$PQC_FIXTURE/..."` rooted under `$TMPDIR_TEST` or `assert_fixture_dir` so `fixture-relative-assert.test.sh` stays pinned at `1`; NEVER writing literal production code paths even in `#` comments):
  - Update `conn()` in `$G_ROOT` fixture builder to write `apps/demo/conn.ts` under `$G_ROOT/pm` and set `"enforced_at": "apps/demo/conn.ts"`, preserving all 10 existing `G1-*`/`G2-*` cases and `MB-14/G1-3`.
  - Update `WC-30` `WC30_TODAY` extractor to `max([max(all_expires) - 90d] + all_store_retrieved_on + all_provider_retrieved_on)` covering `exception.expires_on`, `pqc_exception.expires_on`, `stores[].at_rest.retrieved_on`, and `providers[].retrieved_on`.
  - Build all `PQC-*` synthetic repos & ledgers in **one batched Python generator** naming BOTH bash (`$PQC_FIXTURE`) and Python (`pqc_fixture`) root vars with `fixture` (never `pqc_dir`, `*REPO*`, `*PROJECT*`, or `*ROOT*`; never literal `10.0.1.10` or `"web-1"`), packing pure-schema error assertions and non-canonical must-PASS checks into multi-row sweeps while keeping every mutation-paired fixture single-cause (`nfail == 1`):
    - Guard 1 (`MB-P1`, `MB-P1b`, `MB-P2`): canonical, mirror, unlinked-corpus (recursive subdir + symlink refusal), `_PQC_` / `**post**-quantum` / Unicode-dash / HTML-entity normalization, adjacent-line bleed (`byok` line vs. next line), `symmetric-256-grover-safe` rejecting `ML-KEM`/`quantum-safe`/`post-quantum`, `plaintext-exception` + `symmetric-256-grover-safe` contradiction, `symmetric_key_bits: 128`/`true`/missing, owned vs. `vendor-blocked` `pqc_exception`, inverse `cert_verification: "on"` + `n/a-plaintext-exception` FAIL, `min_tls_version` consistency, and real-tree positive control verifying all 18 legal files are scanned.
    - Guard 2 (`MB-P3`, `MB-P4`, `MB-P4b`): escaped-pipe `Proton AG` (`\|` + `not PENDING`), `Better Stack` (`NOT EXECUTED ... previously read "PENDING"`), bold/backtick `**PENDING**` / `` `retired` ``, HTML comment spoofing, duplicate `Vendor` row FAIL, `GitHub` multi-row `active`+`retired` PASS vs. `retired`-only FAIL, missing/symlinked KB file FAIL, `Hetzner Cloud`/`BetterStack`/`ProtonMail`/`expenses_provider` `not-in-dpa-table` dodge FAIL, `Sentry` in `Notes` PASS, future `retrieved_on` (`2099-01-01`) FAIL, and 14-day warning boundaries (`165` silent, `166`/`180` warn+PASS, `181` FAIL).
    - Guard 3 (`MB-P5`, `MB-P6`): `enforced_at` zero-path, missing second file, quoted broken path, `docs/` doc-as-code rejection, `{a,b}` brace-glob rejection, `SDK_URL=${sdk_url}` prose + URL PASS, `asymmetric_primitives[].enforced_at` missing file FAIL, symlink/`..` escape FAIL; `app-layer-envelope` commented-anchor FAIL, ledger self-certification (`scripts/encryption-posture-ledger.json:...`) FAIL, anchor `< 8` chars / missing colon / bare `app-layer-envelope:` FAIL, colon-in-anchor live PASS.
    - Guard 4 (`MB-P7`): weak `--cipher`/`--key-size` (flag-after, flag-before `luksFormat`, `-caes-cbc`/`-qs256` short clusters, dangling `--cipher`, `sudo /sbin/cryptsetup`, YAML list-item string/array, quoted `#` before weak `luksFormat`!), `echo "do not run cryptsetup luksFormat --cipher des"` prose PASS, `*.test.sh` exclusion PASS + empty-after-exclusion FAIL, multiline `\`-wrapped compliant `cryptsetup` + `|| fatal` PASS, and real-tree positive control verifying all 5 production `luksFormat` sites are parsed.
  - Add bidirectional `run_mutation` tests for `MB-P1`, `MB-P1b`, `MB-P2`, `MB-P3`, `MB-P4`, `MB-P4b`, `MB-P5`, `MB-P6`, `MB-P7` (caching compiled mutants by `marker` as `mutated_marker_${marker}.pyc` so total CI runtime projects to ~12.3–12.7s, >10s below `22,942 ms` `WEIGHT_DRIFT` threshold), and verify `G1-7` still passes.
  - Bump `MIN_CASES` to exact `TOTAL` (zero slack).
- Update `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`): replace the 4 individual legal file entries with `"glob:docs/legal/**.md"` and `"glob:plugins/soleur/docs/pages/legal/**.md"`, and add the verified 34 tracked files (`knowledge-base/legal/compliance-posture.md`, `knowledge-base/operations/expenses.md`, `apps/web-platform/server/byok.ts`, the 18 connection files outside `apps/*/infra/`, and the 13 `asymmetric_primitives[]` files outside `apps/*/infra/` — keeping `"scripts/lib/test-affected-paths.sh"` and never adding `knowledge-base/` or `weakness-digest.md`).
- Run full verification battery (including draft-light-skipped suites locally):
  - `bash scripts/lint-encryption-posture.test.sh`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep --report`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/seo-config-rules.test.ts` (never `bun test`, ignored by `apps/web-platform/bunfig.toml`)
  - `bash scripts/check-adr-ordinals.sh`
  - `bun test plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`
  - `bash plugins/soleur/test/bot-synthetic-unreachability.test.sh`
  - `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`

## Files to Create

- `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (provisional ordinal `ADR-343`)

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-140-encryption-posture-as-a-design-time-default.md`
- `knowledge-base/engineering/architecture/decisions/ADR-141-encryption-posture-layer-b-live-reconcile-deferred.md`
- `.github/actions/bot-pr-with-synthetic-checks/action.yml` *(comment-only sweep-surface update, lines 225–230)*
- `scripts/required-checks.txt` *(comment-only sweep-surface update, lines 61–68)*
- `scripts/encryption-posture-ledger.schema.json`
- `scripts/encryption-posture-ledger.json`
- `scripts/lint-encryption-posture.py`
- `scripts/lint-encryption-posture.test.sh`
- `scripts/lib/test-affected-paths.sh`

## Alternative Approaches Considered

| Approach | Why Rejected |
|---|---|
| Bump `schema_version` to `2` | Breaks ~248 existing synthesized fixture ledgers in `lint-encryption-posture.test.sh` for zero safety gain; `ADR-141` (`live_coverage_floor`) already proved additive optional fields on `schema_version: 1` keep full strictness while staying backwards-compatible. |
| Separate `scripts/lint-pqc-posture.py` + new CI job | Duplicates ledger parsing, `disclosed_as` canonical+mirror resolution, and exception date logic, and requires touching `ci.yml` + `ci-test-aggregator-diagnosis.test.sh` W3. Extending `lint-encryption-posture.py` rides the already-armed required check in `test`. |
| Apply 90-day `pqc_exception` merge-freeze clocks to `vendor-blocked` SaaS rows | Third-party vendor roadmaps (`api.github.com`, `api.stripe.com`, `freetsa.org`) are outside Soleur's deployment control; a 90-day merge freeze on unfixable vendor rows creates chronic rubber-stamp renewals. Tracked via `providers[]` `retrieved_on` (Wave 0) + `verify_by` & weekly probe ratchet (added in Wave 1 `#13768`) instead. |
| Add a permanent `luks_cipher_pinned` opt-in boolean (`MB-P8`) in Wave 0 | All 5 production `cryptsetup luksFormat` sites omit `--cipher`/`--key-size` until Wave 1.5 (`#13772`), so a per-row boolean defaulting to `false` is dead in Wave 0, introduces a permanent opt-out footgun, and silently no-ops on `bind_mounted_onto` rows. Ship unconditional weak-flag rejection (`MB-P7`) now and enable mandatory `--cipher aes-xts-plain64 --key-size 512` unconditionally in `#13772`. |
| Add a new `AGENTS.md` `hr-*` rule or a new model-visible PQC skill | Violates `cq-agents-md-tier-gate` (domain-scoped per `ADR-140`) and exhausts `SKILL_DESCRIPTION_WORD_BUDGET` (1 word effective headroom). |

## User-Brand Impact

- **If this lands broken, the user experiences:** Either a false-green Layer A encryption gate that lets unmeasured "post-quantum encrypted" legal claims ship while classical/plaintext hops remain (`docs/legal/*` and published Eleventy mirrors on `soleur.ai`), OR a broken CI required check blocking security/product releases across `app.soleur.ai`, `soleur.ai`, and `keyward.soleur.ai`.
- **If this leaks, the user's data / workflow is exposed via:** Two asymmetric brand-survival failure modes carried forward from the brainstorm: (1) botched PQC rollout assumptions (stripping classical fallback or misclassifying plaintext private-net hops like `deploy.soleur.ai -> web-1 webhook (:9000)` carrying Doppler tokens) causing outages or silent exposure; (2) Harvest-Now-Decrypt-Later (HNDL) capture of classical key-exchange traffic / Keyward recovery escrow OR publishing unmeasured "post-quantum encrypted" claims while classical/plaintext legs remain (reproducing `#6588`/`#10136`).
- **Active Wave 0–3 residuals named explicitly:**
  - *Non-legal public-surface blind spot:* Guard 1 covers `docs/legal/**/*.md` and `plugins/soleur/docs/pages/legal/**/*.md` only; marketing pages, blog posts, `README.md`, `llms.txt`, and in-app UI copy remain unguarded against premature PQC claims until `#13776`/`#13779` land the `ADR-281` / C5 whole-surface claim guard.
  - *Public-repo indexing of `#13782`:* Because `jikig-ai/soleur` is public, ledgering connection #23 makes the pre-existing plain-HTTP `/hooks/infra-config` Doppler-token hop on `10.0.1.0/24` explicitly searchable; `#13782` must be remediated rather than rolling-renewed past `2027-03-06`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Carried forward unconditionally from `2026-12-08-post-quantum-cryptography-brainstorm.md` (`USER_BRAND_CRITICAL=true`); a single false public PQC claim or misclassified plaintext credential hop is a brand-survival and GDPR Art. 5(1)(a)/Art. 32 incident.
- **Sign-off & review gates:** `requires_cpo_signoff: true` is declared in frontmatter (CPO granted conditional sign-off in Plan Review once `byok.encryption_envelope` `disclosed_as` and Guard 1's `symmetric-256-grover-safe` loophole were fixed — both resolved). `soleur:engineering:review:user-impact-reviewer` will be invoked at review time per `plugins/soleur/skills/review/SKILL.md`.

> **Sharp Edge:** A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6. Every field above is populated from the verified brainstorm framing.

## Observability

```yaml
liveness_signal:
  what: "Layer A encryption-posture CI required check (`encryption-posture` job feeding `test` aggregator) and mutation suite (`scripts/lint-encryption-posture.test.sh`)"
  cadence: "Every pull request and push to main via `.github/workflows/ci.yml`"
  alert_target: "PR required-check block (`test` aggregator) and `main-health-monitor.yml` GitHub issue + Sentry cron check-in on main regression"
  configured_in: ".github/workflows/ci.yml (job `encryption-posture` + `needs:` of `test`) and `scripts/test-all.sh`"

error_reporting:
  destination: "CI job log + PR check summary (`FAIL: <what> -> <fix>` on stderr; summary line + `::warning::` expiry alerts on stdout)"
  fail_loud: "Non-zero exit code (1 = posture/schema/guard FAIL, 2 = argument/IO error) with per-violation `FAIL:` line naming exact row, check, and remediation"

failure_modes:
  - mode: "Unverified store, connection, or asymmetric primitive cites a legal passage claiming PQC, or unlinked legal prose under `docs/legal/` / legal mirror matches `PQC_OVERCLAIM_RE`"
    detection: "Guard 1 (`check_pqc_overclaim` / `check_legal_corpus_unlinked_pqc`) fails `python3 scripts/lint-encryption-posture.py --repo-sweep` on PR CI"
    alert_route: "Blocks PR merge via required `test` check"
  - mode: "Owned `classical-exception` connection lacks a valid <=90d `pqc_exception`, or `vendor-blocked` / `n/a-plaintext-exception` polarity is violated"
    detection: "Guard 1 (`MB-P2` in `check_connection`) fails `--repo-sweep` on PR CI"
    alert_route: "Blocks PR merge via required `test` check"
  - mode: "Provider DPA status in ledger drifts from `compliance-posture.md`, Tier-1 provider is missing/retired in `expenses.md`, or `retrieved_on` is >180d stale or future-dated"
    detection: "Guard 2 (`check_providers`) fails `--repo-sweep` on PR CI (with 14-day advance `::warning::` at 166d)"
    alert_route: "Blocks PR merge via required `test` check"
  - mode: "Connection/primitive `enforced_at` or `app-layer-envelope` `evidence` cites a deleted, commented, non-code, self-certifying, or escaped path"
    detection: "Guard 3 (`check_enforced_at_paths` / `check_app_layer_envelope`) fails `--repo-sweep` on PR CI"
    alert_route: "Blocks PR merge via required `test` check"
  - mode: "LUKS formatter passes an explicit weak `--cipher`/`-c` (other than `aes-xts-plain64`) or `--key-size`/`-s` (other than `512`) on any resolved `cryptsetup luksFormat` site"
    detection: "Guard 4 (`check_luks_cipher_flags`) fails `--repo-sweep` on PR CI"
    alert_route: "Blocks PR merge via required `test` check"

logs:
  where: "GitHub Actions `CI` workflow `encryption-posture` job logs"
  retention: "GitHub Actions default 90-day log retention"

discoverability_test:
  command: "python3 scripts/lint-encryption-posture.py --repo-sweep"
  expected_output: "PASS"
```

## Encryption Posture

Wave 0 introduces no new runtime persistent store or network connection; it retroactively ledgers two pre-existing surfaces discovered during the CBOM audit (`byok.encryption_envelope` and `deploy.soleur.ai -> web-1 webhook (:9000)`):

```yaml
at_rest:
  - store: byok.encryption_envelope
    mechanism: app-layer-envelope:aes-256-gcm-hkdf-sha256
    evidence: "apps/web-platform/server/byok.ts:createCipheriv(ALGORITHM, key, iv, { authTagLength: 16 })"
    defends_against: "a Supabase database dump or SQL read without the Doppler-held 256-bit BYOK_ENCRYPTION_KEY; AES-256-GCM + HKDF-SHA-256 provides ~128-bit post-quantum symmetric security under Grover"
    does_not_defend: "a compromised web-platform container holding BYOK_ENCRYPTION_KEY in process memory, V8 string internment after buffer-to-string conversion for SDK calls, or single-master-key rotation without KMS envelope versioning (tracked #2612)"
    disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage"
    live_verification: "unavailable:code-verified app-layer envelope; live KMS master-key envelope migration tracked #2612"
in_transit:
  - connection: "deploy.soleur.ai -> web-1 webhook (:9000)"
    enforced_at: "apps/web-platform/infra/tunnel.tf; apps/web-platform/infra/webhook.service; apps/web-platform/infra/hooks.json.tmpl"
    tls: "runner<->CF edge and CF edge<->web-2 connector: TLS 1.2+; web-2 connector<->web-1:9000 final hop: plain HTTP on Hetzner private network 10.0.1.0/24 authenticated by HMAC-SHA256 (X-Signature-256)"
    cert_verification: "off"
    does_not_defend: "a passive on-net observer on 10.0.1.0/24 reading webhook payloads on the final hop (including /hooks/infra-config base64 Doppler tokens); HMAC-SHA256 defends integrity/authenticity only, not confidentiality"
    disclosed_as: not-publicly-claimed
exception:
  justification: "Pre-existing origin-relative Cloudflare Tunnel ingress (ADR-114 I2, #6425 / #6441) terminates on webhook.service:9000 over the 5-host Jikigai-only Hetzner private segment with public port 9000 firewalled deny-all and HMAC-SHA256 X-Signature-256 authentication on every hook; Wave 0 ledgers this gap honestly rather than leaving it unrecorded."
  tracking_issue: "#13782"
  reevaluate_when: "a dedicated TLS terminator fronts webhook.service:9000 (#13782), a non-Jikigai host joins 10.0.1.0/24, or expires_on is reached"
  expires_on: "2027-03-06"
```

## Architecture Decision (ADR/C4)

### ADR

- **Create** `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (provisional ordinal `ADR-343`, verified against `origin/main` and `origin/*` refs via `scripts/check-adr-ordinals.sh` and re-verified at ship time per `soleur:ship` ADR-Ordinal Collision Gate): establishes the 3-Class PQC triage, PQC claimability contract (C1–C6), Soleur-internal vs. portable user-repo plugin boundary, and Layer A PQC schema/guard contract.
- **Amend** `ADR-140-encryption-posture-as-a-design-time-default.md` and `ADR-141-encryption-posture-layer-b-live-reconcile-deferred.md` with cross-links in `related_adrs:` and brief append-only addenda pointing to `ADR-343`.

### C4 views

**No C4 model edit required for Wave 0.** All three LikeC4 files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read in full and verified against Wave 0's actors, systems, containers, and relationships:

- **External human actors checked:** `founder`, `contributor`, `publicReader`, `emailSender`, `supportUser`, `betaContact` — all already modeled in `model.c4`; Wave 0 adds no new human actor or access relationship.
- **External systems / vendors checked:** `cloudflare`, `github`, `doppler`, `anthropic`, `stripe`, `plausible`, `resend`, `pushService`, `sigstore`, `betterstack`, `sentry`, `flagsmith`, `zotRegistry`, `ghcr` — all already modeled in `model.c4` and included in `views.c4`; Wave 0 adds zero runtime calls or new vendor integrations (live weekly provider probing lands in Wave 1 `#13768`, which will evaluate C4 impact when adding the probe job).
- **Containers / data stores checked:** `platform.plugin.kb` (holds ADRs), `platform.infra.supabase` (BYOK `api_keys` already modeled on `api -> supabase` / `claude -> supabase`), `platform.infra.tunnel -> platform.infra.hetzner` (already models `deploy. -> http://10.0.1.10:9000` at `model.c4`), `platform.infra.workspacesVolume`, `platform.infra.gitDataStore`, `platform.infra.inngestRedis`, `platform.infra.bastion` — all already modeled; `scripts/encryption-posture-ledger.json` is a committed repo file, not a C4 container (ADR-141 C4 precedent).
- **Derived cardinality check:** Ran `bash plugins/soleur/test/c4-count-parity.test.sh` — **13/13 passed, 0 failed**. Wave 0 adds zero workflows, zero cron monitors, zero Resend emitters, and zero agents, so all embedded counts remain invariant.

### Sequencing

`ADR-343` ships with `status: accepted` in Wave 0 because the 3-Class triage, claimability contract, ledger schema, and Layer A anti-overclaim guard are fully realized when `#13767` merges. Component migrations (`#13768`–`#13779`) are referenced as sequenced Epic `#13780` waves, never asserted as live before measurement.

## Guard Contract

### Guard 1 — Layer A PQC Anti-Overclaim & Owned-vs-Vendor Exception Guard

**Property.** No store, connection, or asymmetric primitive lacking verified PQC posture may cite a canonical (`docs/legal/`) or mirror (`plugins/soleur/docs/pages/legal/`) legal passage asserting post-quantum security, no unlinked legal document passage under `docs/legal/` or its mirror may match `PQC_OVERCLAIM_RE`, `symmetric-256-grover-safe` stores may never authorize asymmetric/blanket PQC claims, and no `vendor-blocked` connection may carry a 90-day merge-freeze `pqc_exception` while every owned `classical-exception` connection must carry one.

**Assembly.** Single chokepoint `scripts/lint-encryption-posture.py` (`run_sweep()` → `check_at_rest()`, `check_connection()`, `check_asymmetric_primitives()`, `check_legal_corpus_unlinked_pqc()` → shared `check_disclosed_as_resolves()` + `check_pqc_overclaim()` + parameterized `check_exception_block(..., key="pqc_exception")`), executed hermetically on every PR by `.github/workflows/ci.yml` (`encryption-posture` job inside required `test` aggregator, pinned by `ci-test-aggregator-diagnosis.test.sh` W3/W4). **Anchor:** Legal wording sits in `docs/legal/` and `plugins/soleur/docs/pages/legal/` (independently gated by `check-tc-document-sha.sh`, `legal-doc-consistency.test.ts`, and `lint-legal-mirror-drift-baseline.sh`), and `MB-P1`/`MB-P2` mutation tests run independently against the SUT in `lint-encryption-posture.test.sh`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | **Implication row (canonical overclaim & symmetric asymmetric-token block):** Keep valid `disclosed_as` anchor resolving in canonical+mirror docs (precondition holds), add `"X25519MLKEM768"` or `"post-quantum ML-KEM"` inside the anchor window on a `classical-exception` connection, `unverified`/`classical-only` store/primitive, OR `"ML-KEM"` on a `symmetric-256-grover-safe` store. | RED |
| 2 | **Mirror-only & unlinked legal-doc overclaim (second-member check):** First row is compliant (`not-publicly-claimed`); second row cites a canonical doc with clean wording while its published mirror under `plugins/soleur/docs/pages/legal/` contains `"quantum resistant"`, OR an uncited paragraph in `docs/legal/gdpr-policy.md` contains `"post-quantum"`. | RED |
| 3 | **Dispatch / branch vacuity (`MB-P1` & `MB-P2`):** Delete `# MUTATION-TARGET: MB-P1` (`check_pqc_overclaim` / unlinked corpus scan) or `# MUTATION-TARGET: MB-P2` (`pqc_exception` owned-vs-vendor polarity) from `lint-encryption-posture.py` and re-run the same failing fixtures. | RED (mutant flips FAIL→PASS, proving branch is load-bearing and not shadowed by `validate_ledger()`) |
| 4 | **Vendor-blocked merge-freeze guard:** Attach a `pqc_exception` block to a `pqc_kex: "vendor-blocked"` connection (or omit `pqc_exception` on a `pqc_kex: "classical-exception"` connection). | RED |
| 5 | **Harness / non-canonical must-PASS & post-backfill check:** (a) Non-canonical compliant fixture where a `pqc_kex: "hybrid-mlkem"` connection cites a legal passage mentioning `"X25519MLKEM768 quantum-resistant"` AND a `pqc_status: "symmetric-256-grover-safe"` (`symmetric_key_bits: 256`) store cites Grover-scoped `"quantum-resistant"` wording without asymmetric tokens, AND (b) live `--repo-sweep` on the post-backfill repo tree (26 stores, 23 connections, 7 primitives) must PASS while zero existing `docs/legal/` prose matches `PQC_OVERCLAIM_RE`. | GREEN (must-PASS) |

### Guard 2 — Provider DPA & Expenses Cross-Check Guard

**Property.** Every `providers[]` row in the ledger accurately reflects its Art. 28(3) DPA status from `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`), ties every Tier-1 `expenses_provider` to `knowledge-base/operations/expenses.md` (`## Recurring`), and carries a non-stale `retrieved_on` date (≤180 days).

**Assembly.** `scripts/lint-encryption-posture.py` (`run_sweep()` → `check_providers()`), reading `knowledge-base/legal/compliance-posture.md` and `knowledge-base/operations/expenses.md` under `--repo-root` via symlink-confined `_resolve_confined_path()` with header-name-resolved markdown table parsing (fail-closed if a present file lacks its expected section heading/table). **Anchor:** `compliance-posture.md` (CLO-owned legal posture record) and `expenses.md` (CFO-owned expense ledger) are independently audited documents outside `scripts/` (verified by `lint-legal-registers.sh` and `expenses-verify-by-check.sh`).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | **Implication row (DPA laundering & escaped-pipe fidelity):** `compliance-posture.md` lists `Better Stack s.r.o.` as `NOT EXECUTED` (with `"previously read PENDING"` inside the same cell) and `Proton AG` as `NOT EXECUTED` (with escaped `\|` pipes and `"not PENDING"`), while ledger row sets `dpa_status: "signed"` or `"pending"`. | RED |
| 2 | **Second-member & dodge-via-sentinel check:** First provider row is compliant (`Hetzner Online GmbH` = `signed`); second provider row is `GitHub Actions` (`GitHub Inc` is `PENDING` in `compliance-posture.md`) setting `compliance_posture_key: "not-in-dpa-table"`, OR `compliance-posture.md` is missing/symlinked while `providers[]` is non-empty. | RED |
| 3 | **Dispatch / branch vacuity (`MB-P3` & `MB-P4`):** Delete `# MUTATION-TARGET: MB-P3` (DPA parity check) or `# MUTATION-TARGET: MB-P4` (Tier-1 `expenses.md` check + staleness/future-date check) from `lint-encryption-posture.py`. | RED (mutant flips FAIL→PASS) |
| 4 | **Tier-1 expenses drift, staleness & future-date bypass:** Tier-1 row omits `expenses_provider` with `provider: "PhantomVendor"` absent from `expenses.md`, OR `retrieved_on` is 181 days before `--today` or future-dated (`2099-01-01`). | RED |
| 5 | **Non-canonical must-PASS & post-backfill check:** Synthesized repo with escaped `\|` in `Proton AG` (`NOT EXECUTED`) + `Better Stack` (`NOT EXECUTED ... previously read "PENDING"`) + Tier-2 provider genuinely absent from DPA table (`not-in-dpa-table`) + Tier-1 provider with `auto-verification-pending` + post-backfill live repo sweep (13 providers). | GREEN (must-PASS) |

### Guard 3 — Connection `enforced_at` & `app-layer-envelope` Evidence Code-Resolution Guard

**Property.** Every `connections[].enforced_at` and `asymmetric_primitives[].enforced_at` resolves every extracted explicit repo-relative file path (`>= 1` floor, symlink-confined, no brace globs), and every `app-layer-envelope:<scheme>` store's `evidence` (`file:anchor`) resolves verbatim in the comment-stripped view of that file.

**Assembly.** `scripts/lint-encryption-posture.py` (`check_connection()`, `check_asymmetric_primitives()` → `check_enforced_at_paths()`; `check_at_rest()` → `check_app_layer_envelope()`), reusing `_resolve_confined_path()` and `_enforcement_view()` (JS/TS `js_comment_view` and shell/YAML `line_comment_view`). **Anchor:** Target source files live in `apps/` and `.github/` (tracked by `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in `scripts/lib/test-affected-paths.sh`).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | **Implication row (dead path / commented anchor):** Connection has valid `tls` & `cert_verification: "on"` (precondition holds) but `enforced_at` cites a nonexistent file `apps/web-platform/server/ghost.ts` (or prose-only text with zero repo paths); or `app-layer-envelope` `evidence` anchor exists ONLY inside a `//` JS comment in `byok.ts` (or `mechanism` is bare `app-layer-envelope:`). | RED |
| 2 | **Second-member & brace-glob rejection check:** First connection resolves cleanly; second connection lists one real file and one missing file (`apps/demo/a.ts, apps/demo/ghost.ts`) OR uses a brace glob `apps/demo/{a,b}.ts`. | RED |
| 3 | **Dispatch / branch vacuity (`MB-P5` & `MB-P6`):** Delete `# MUTATION-TARGET: MB-P5` (`check_enforced_at_paths`) or `# MUTATION-TARGET: MB-P6` (`check_app_layer_envelope` comment-stripped anchor resolution) from `lint-encryption-posture.py`. | RED (mutant flips FAIL→PASS) |
| 4 | **Escape row (symlink / traversal):** `enforced_at` or `evidence` contains `apps/../etc/hosts` or points through a symlink inside `--repo-root`. | RED |
| 5 | **Non-canonical must-PASS & post-backfill check:** Synthesized connection with explicit multi-file paths + trailing colon/semicolon + `SDK_URL=${sdk_url}` prose + `https://example.com/docs/x` URL, and `app-layer-envelope` with live uncommented `createCipheriv(ALG, k, iv, { authTagLength: 16 })` colon-bearing anchor, plus post-backfill live sweep across all 23 real connections + 7 primitives + `byok.encryption_envelope`. | GREEN (must-PASS) |

### Guard 4 — LUKS Unconditional Weak Cipher & Key-Size Guard

**Property.** No per-row resolved `cryptsetup ... luksFormat` apparatus (excluding `*.test.*` files) may pass an explicit weak `--cipher`/`-c` (other than `aes-xts-plain64`) or weak `--key-size`/`-s` (other than `512`).

**Assembly.** `scripts/lint-encryption-posture.py` (`check_luks_row()` → `check_luks_cipher_flags()`), reading the exact same per-row comment-stripped `_infra_view()` used by `scan_apparatus()` / `scan_pinned_apparatus()` (shared view invariant per learning `2026-10-11-a-linter-arm-and-its-router-read-different-views-so-a-decoy-chose-the-arm.md`), joining trailing `\\\n` line continuations first, slicing at unquoted shell command separators (`;;`, `||`, `&&`, `;`, `|`), stripping `_REDIRECT_RE`, and failing closed on `shlex.split` errors. **Anchor:** Infrastructure scripts under `apps/*/infra/` are independently tested by their host/rehearsal suites and gated in `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | **Implication row (weak cipher/key-size & flag-first form):** Valid LUKS `device_binding` + `luksOpen` + fstab mount (precondition holds), `cryptsetup luksFormat` passes `--cipher aes-xts-plain64 --key-size 256` (128-bit effective XTS) OR `cryptsetup --cipher aes-cbc-essiv:sha256 luksFormat "$DEV"` (flag before subcommand). | RED |
| 2 | **Second-member & conflicting-flag escape row:** Apparatus has a first compliant `cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 512` and a second branch calling `cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 256`, OR passes duplicate conflicting `--key-size 512 --key-size 256`. | RED |
| 3 | **Dispatch / branch vacuity (`MB-P7`):** Delete `# MUTATION-TARGET: MB-P7` (unconditional weak cipher/key-size check) from `lint-encryption-posture.py`. | RED (mutant flips FAIL→PASS) |
| 4 | **Non-canonical must-PASS & post-backfill check:** (a) Multiline `\`-wrapped `cryptsetup luksFormat --batch-mode --type luks2 --cipher=aes-xts-plain64 --key-size=512 --key-file - "$DEV" 2>>"$LOG" \|\| fatal "luks"`, AND (b) sibling `*.test.sh` negative fixture ignored, AND (c) live post-backfill repo sweep with existing 5 unpinned production LUKS formatters (mandatory flag pinning lands unconditionally in Wave 1.5 `#13772`). | GREEN (must-PASS) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13767] Author PQC Architecture ADR (extending ADR-140 / ADR-141) codifying: 3-Class Cryptographic Triage ... PQC Claimability Contract ... Soleur-Internal vs. Soleur-User Plugin Boundary" | Phase 1 / `ADR-343` + `ADR-140` + `ADR-141` | mapped |
| 2 | "[issue #13767] Extend `scripts/encryption-posture-ledger.schema.json` and `scripts/encryption-posture-ledger.json`: Add structured fields on `connections[].in_transit`: `min_tls_version`, `pqc_kex`, `pqc_evidence`, `pqc_exception` (<=90d `expires_on` for owned `classical-exception` only — never 90d merge-freeze clocks on `vendor-blocked` SaaS)" | Phase 2 / `encryption-posture-ledger.schema.json` + `encryption-posture-ledger.json` + Guard 1 (`MB-P2`) | mapped |
| 3 | "[issue #13767] Add structured fields on `stores[].at_rest`: `symmetric_key_bits` / `pqc_status`" | Phase 2 / `encryption-posture-ledger.schema.json` + `encryption-posture-ledger.json` | mapped |
| 4 | "[issue #13767] Add top-level `asymmetric_primitives` (Keyward `age_r`, GitHub App RS256, Cosign/Sigstore, FreeTSA, Web Push VAPID, DNSSEC) and `providers` arrays" | Phase 2 / `encryption-posture-ledger.schema.json` + `encryption-posture-ledger.json` | mapped |
| 5 | "[issue #13767] Seed `apps/web-platform/server/byok.ts` as an `app-layer-envelope` row (`Ref #2612`) and itemize the `deploy.soleur.ai -> http://10.0.1.10:9000` private-net tunnel hop" | Phase 2 / `byok.encryption_envelope` + `deploy.soleur.ai -> web-1 webhook (:9000)` (named without literal `10.0.1.10` per `web-hosts-generic.test.sh` ratchet) | mapped |
| 6 | "[issue #13767] PQC Anti-Overclaim Guard: fail CI if any row whose `pqc_status` is not verified hybrid/PQC (or `symmetric-256-grover-safe` for symmetric at-rest only) cites a `disclosed_as` anchor (canonical or mirror) matching `post-quantum\|quantum-safe\|quantum-resistant\|ML-KEM\|ML-DSA\|Kyber\|Dilithium\|PQC`" | Phase 3 / Guard 1 (`check_pqc_overclaim`, `MB-P1`) | mapped |
| 7 | "[issue #13767] Cross-check `providers[]` against `knowledge-base/legal/compliance-posture.md` Vendor DPA Status and Tier-1 providers in `knowledge-base/operations/expenses.md`" | Phase 3 / Guard 2 (`check_providers`, `MB-P3`, `MB-P4`) | mapped |
| 8 | "[issue #13767] Enforce `enforced_at` code resolution on connections and explicit `--cipher aes-xts-plain64 --key-size 512` assertions on LUKS formatters (once pinned in W1.5)" | Phase 3 / Guard 3 (`check_enforced_at_paths`, `MB-P5`) + Guard 4 (`check_luks_cipher_flags` unconditional weak-flag rejection `MB-P7`; mandatory pin lands unconditionally in W1.5 `#13772`) | mapped |
| 9 | "[issue #13767] Hard constraint: do NOT modify `knowledge-base/legal/art30-reverification-triggers.yml` (PA-8 log-retention only)" | Phase 3 / AC-NF4 (`git diff` zero check) | mapped |
| 10 | "[issue #13767] `scripts/lint-encryption-posture.py --repo-sweep` and mutation tests in `scripts/lint-encryption-posture.test.sh` pass, including negative mutation tests for the PQC anti-overclaim guard" | Phase 4 / `lint-encryption-posture.test.sh` (`PQC-*`, `MB-P1`..`MB-P7`, `MIN_CASES == TOTAL`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` | Ask 1 ("Author PQC Architecture ADR (extending ADR-140 / ADR-141)") | asked |
| `ADR-140` & `ADR-141` cross-link addenda | Ask 1 + AC ("PQC ADR accepted and cross-linked from ADR-140 / ADR-141") | asked |
| `scripts/encryption-posture-ledger.schema.json` | Asks 2–4 ("Extend `scripts/encryption-posture-ledger.schema.json`") | asked |
| `scripts/encryption-posture-ledger.json` (incl. `byok.encryption_envelope` & `deploy.soleur.ai` webhook row) | Asks 2–5 ("Extend ... `scripts/encryption-posture-ledger.json`", "Seed `apps/web-platform/server/byok.ts`", "itemize the `deploy.soleur.ai ...` private-net tunnel hop") | asked |
| `scripts/lint-encryption-posture.py` (Guards 1, 2, 3a, 4) | Asks 6–8 ("Extend `scripts/lint-encryption-posture.py` (Layer A, hermetic/offline)") | asked |
| `scripts/lint-encryption-posture.py` Guard 3b (`check_app_layer_envelope`, `MB-P6`) | — | inferred — justification: closes declaration-only stub on `byok.encryption_envelope` (Ask 5) using existing `_resolve_confined_path()` + `_enforcement_view()` (~15 LOC). |
| `scripts/lint-encryption-posture.test.sh` | Ask 10 ("mutation tests in `scripts/lint-encryption-posture.test.sh` pass") | asked |
| `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`) | — | inferred — justification: CI's affected-paths selector skips `lint-encryption-posture.test.sh` unless every newly read real-tree file (`byok.ts`, `compliance-posture.md`, `expenses.md`, legal globs, 31 connection/primitive sources) is declared in the edge set (same enforcement contract as `#13365` adding `readiness.ts`). |
| `.github/actions/bot-pr-with-synthetic-checks/action.yml` & `scripts/required-checks.txt` *(comment-only)* | — | inferred — justification: three-site sweep-surface documentation coupling (`ADR-140` + `action.yml` + `required-checks.txt`, established by PR `#13621` / `#8620`) proving `ALLOWED_PATHS ∩ SWEEP_SURFACE == ∅`. |

### Split Assessment

- Subsystems touched: 3 — `knowledge-base`, `scripts`, `.github` (comment-only)
- Planned files: 10 (1 created, 9 edited — 2 comment-only) | Estimated changed lines: ~800 (ADR ~200, schema ~95, ledger ~160, linter ~175, tests ~130, affected-paths ~32, comments ~10)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — all 10 files form one cohesive atomic contract (ADR + 3-site sweep-surface docs + schema + ledger + Layer A guards + mutation tests + CI edge set) under every threshold.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

### Functional Requirements

- [ ] **AC-F1:** Provisional `ADR-343` exists under `knowledge-base/engineering/architecture/decisions/`, codifies the 3-Class Cryptographic Triage, PQC Claimability Contract (C1–C6), Soleur-internal vs. portable user-repo plugin boundary (advisory-first user checks, classical fallback preserved), `< 3,000`-line modularization trigger before `#13768`, expanded sweep surface, and Layer A honesty limits (`docs/legal/` + legal mirrors only; `ADR-281` C5 whole-surface public PQC guard assigned to `#13776`/`#13779`), and is cross-linked from both `ADR-140` and `ADR-141` (`scripts/check-adr-ordinals.sh` passes).
- [ ] **AC-F2:** `scripts/encryption-posture-ledger.schema.json` and `scripts/encryption-posture-ledger.json` remain on `schema_version: 1` and validate cleanly with exact counts: **26 stores** (25 existing + `byok.encryption_envelope` citing `docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage`; **8 `non_iac_stores`**; 13 `symmetric-256-grover-safe`, 10 `unverified`, 3 `plaintext-exception`), **23 connections** (8 owned `classical-exception` with `pqc_exception`, 12 `vendor-blocked` without `pqc_exception`, 3 `n/a-plaintext-exception` incl. `deploy.soleur.ai -> web-1 webhook (:9000)` tracked by `#13782`), **7 `asymmetric_primitives[]`** (with DNSSEC accurately recorded as `disabled` / `#12982`), and **13 `providers[]`** covering all 5 open Art. 28(3) DPAs (`Doppler`, `GitHub`, `Plausible`, `Better Stack`, `Proton`).
- [ ] **AC-F3:** Guard 1 (`check_pqc_overclaim` + `check_legal_corpus_unlinked_pqc` + `pqc_exception` polarity) fails CI if any store, connection, or asymmetric primitive lacking verified PQC posture cites a canonical or mirror legal passage matching widened `PQC_OVERCLAIM_RE`, if any `symmetric-256-grover-safe` store cites `PQC_ASYM_OVERCLAIM_RE`, if any unlinked legal doc under `docs/legal/*.md` or `plugins/soleur/docs/pages/legal/*.md` matches `PQC_OVERCLAIM_RE`, if an owned `classical-exception` connection lacks a valid ≤90d `pqc_exception`, or if a `vendor-blocked` connection carries a `pqc_exception`.
- [ ] **AC-F4:** Guard 2 (`check_providers`) parses escaped pipes (`\|`) and leading-token `DPA Status` cells, fails closed if KB files are missing/symlinked when `providers[]` is non-empty, emits self-explanatory CFO/CLO `FAIL:` diagnostics if any `providers[]` row disagrees with `compliance-posture.md` `## Vendor DPA Status`, uses `not-in-dpa-table` for a vendor matching that table (corporate-suffix normalized), fails Tier-1 `expenses.md` `## Recurring` parity (defaulting to `provider`), or carries `retrieved_on` future-dated (`> today`) or older than 180 days (with 14-day advance `::warning::` starting at 166 days).
- [ ] **AC-F5:** Guard 3 (`check_enforced_at_paths` + `check_app_layer_envelope`) resolves every explicit repo-relative file path (`>= 1` floor, symlink-confined, no brace globs, ignoring URLs/host paths) per connection & asymmetric primitive, and verifies `app-layer-envelope:<scheme>` `evidence` (`split(":", 1)`) in comment-stripped code.
- [ ] **AC-F6:** Guard 4 (`check_luks_cipher_flags`) unconditionally rejects explicit weak `--cipher`/`-c` (other than `aes-xts-plain64`) or `--key-size`/`-s` (other than `512`) on per-row resolved `cryptsetup ... luksFormat` sites (including flag-before-subcommand and `\` continuations into shell command separators; excluding `*.test.*` files).

### Non-Functional Requirements

- [ ] **AC-NF1 (Hermeticity & Stdlib-Only):** `python3 scripts/lint-encryption-posture.py --repo-sweep` makes zero network calls, requires zero credentials, imports Python stdlib modules only, and performs a single bounded repo pass (uncontended baseline ~3.8s vs. Check 10's 15s cap).
- [ ] **AC-NF2 (Ratchet & Parity Safety):** `bash apps/web-platform/infra/web-hosts-generic.test.sh` (0 new `10.0.1.10` or `"web-1"` occurrences), `cd apps/web-platform && ./node_modules/.bin/vitest run test/seo-config-rules.test.ts`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`, `bash scripts/test-affected-kb-consumers.test.sh`, and `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` all pass.
- [ ] **AC-NF3 (NFR Register Assessment):** Assessed against `knowledge-base/engineering/architecture/nfr-register.md` — impacts **NFR-026 (Encryption In-Transit)**, **NFR-027 (Encryption At-Rest)**, **NFR-011 (Automated Functional Testability)**, and **NFR-015 (Documentation of Internal Services)** positively by adding machine-verified PQC metadata, code resolution, and anti-overclaim enforcement; introduces no runtime latency, storage, or availability regression (NFR-008/009/010/017 unaffected).
- [ ] **AC-NF4 (PA-8 Boundary):** Both `git diff --quiet origin/main...HEAD -- knowledge-base/legal/art30-reverification-triggers.yml` and `git diff --quiet -- knowledge-base/legal/art30-reverification-triggers.yml` exit `0` (zero changes committed or uncommitted).

### Quality Gates

- [ ] **AC-Q1:** `bash scripts/lint-encryption-posture.test.sh` passes with 0 failures (including `G1-7` reorder safety, updated `conn()` fixture, `PQC-*` cases, bidirectional `MB-P1`..`MB-P7` mutations, non-canonical must-PASS rows, escape rows, and exact `MIN_CASES == TOTAL` zero-slack floor).
- [ ] **AC-Q2:** `scripts/lib/test-affected-paths.sh` `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` includes every real-tree file read by `--repo-sweep`.
- [ ] **AC-Q3:** Zero `docs/legal/` edits in Wave 0; public PQC claims remain blocked until Wave 4 (`#13779`) satisfies `public-security-claim-ledger.md` C1–C6.

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO), Operations (COO), Marketing (CMO) *(carried forward from `2026-12-08-post-quantum-cryptography-brainstorm.md` `## Domain Assessments`; no named specialists recommended beyond the domain leaders)*

### Engineering (CTO)

**Status:** reviewed (brainstorm carry-forward)
**Assessment:** Split PQC into 3 classes (do not churn AES-256/SHA-256; prioritize HNDL KEX/encapsulation with hybrid fallback preserved; enforce signature crypto-agility). Extend ADR-140's Layer A ledger and linter hermetically; keep `vendor-blocked` rows off 90-day merge-freeze clocks.

### Legal (CLO)

**Status:** reviewed (brainstorm carry-forward)
**Assessment:** Require a Layer A PQC anti-overclaim guard across canonical `docs/legal/` and published mirrors, surface the 5 open Art. 28(3) vendor DPA gaps (`compliance-posture.md` `## Vendor DPA Status`) alongside PQC status so green PQC never masks an unsigned DPA, bind future PQC claims to `public-security-claim-ledger.md` C1–C6, and leave `knowledge-base/legal/art30-reverification-triggers.yml` untouched.

### Product (CPO)

**Status:** reviewed (brainstorm carry-forward)
**Assessment:** Keep PQC governance backward-compatible and non-disruptive during Phase 4 validation; never mandate pure-PQ breaking changes; keep Soleur-internal infrastructure ledgers decoupled from portable Soleur-user plugin scaffolds.

### Operations (COO)

**Status:** reviewed (brainstorm carry-forward)
**Assessment:** Key `providers[]` directly to `expenses.md` and `compliance-posture.md` with `retrieved_on` staleness (Wave 0) and `verify_by` renewal anchors (added in Wave 1 `#13768`) so the provider register never rots into a write-only spreadsheet.

### Marketing (CMO)

**Status:** reviewed (brainstorm carry-forward)
**Assessment:** Zero public PQC claims or Trust page copy in Wave 0; anti-overclaim guard ensures public wording stays locked to live-measured proofs.

### Product/UX Gate

**Tier:** none (0 files match `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md` — Wave 0 edits only ADRs, JSON ledger/schema, and CI lint scripts; no UI surface touched).

### GDPR / Compliance Gate (Phase 2.7 — Advisory)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **Trigger:** Plan declares `brand_survival_threshold: single-user incident` (Phase 2.7 trigger (b)); touches zero regulated-data schema/migration/auth/API routes (0 matches against `gdpr-gate` canonical regex).
- **Assessment:**
  - `GDPR-Art-9`: Clear (no database schema or special-category data added).
  - `GDPR-Art-6` / `GDPR-Art-5e` / `GDPR-Art-17`: Clear (no new personal-data processing activity, retention, or table).
  - `GDPR-Chapter-V` / Art. 28(3) (`Suggestion`): Wave 0's `providers[]` DPA cross-check actively strengthens Art. 28(3) visibility by preventing the 5 open/not-executed DPAs (`Doppler`, `GitHub`, `Plausible`, `Better Stack`, `Proton`) from being misstated in the ledger. No edits to `docs/legal/` or `art30-reverification-triggers.yml` occur in Wave 0.
  - **Advisory note on `deploy.soleur.ai -> web-1 webhook (:9000)`:** Ledgering this pre-existing plain-HTTP private-network hop surfaces that `/hooks/infra-config` payloads traverse `10.0.1.11 -> 10.0.1.10:9000` unencrypted on the Jikigai-only 5-host private segment; dedicated open tracking issue `#13782` now tracks TLS termination for `webhook.service:9000` and is referenced in the exception's `tracking_issue` and `reevaluate_when`.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit] Guard 1 — PQC anti-overclaim (canonical, mirror, unlinked corpus & symmetric asymmetric-token block):** Given a synthesized repo with a `pqc_kex: "classical-exception"` connection (or `pqc_status: "unverified"`/`"classical-only"` store/primitive) citing `docs/legal/privacy-policy.md:Encryption in transit`, when either the canonical file or its mirror under `plugins/soleur/docs/pages/legal/` contains `"post-quantum"`, `"post quantum"`, `"X25519MLKEM768"`, or `"ML-KEM"` within the anchor window — OR when a `symmetric-256-grover-safe` store cites `"ML-KEM"` — OR when an uncited paragraph in `docs/legal/gdpr-policy.md` contains `"post-quantum"` — then `lint-encryption-posture.py --repo-sweep` exits `1` with `FAIL: ... asserts PQC` (and deleting `MB-P1` flips exit `1` → `0`).
- **[unit] Guard 1 — Non-canonical must-PASS:** Given a synthesized repo where a `pqc_kex: "hybrid-mlkem"` connection cites `"X25519MLKEM768 quantum-resistant"` and a `pqc_status: "symmetric-256-grover-safe"` (`symmetric_key_bits: 256`) store cites Grover-scoped `"quantum-resistant"` wording without asymmetric tokens, when `--repo-sweep` runs, then it exits `0` (`0 failing checks -> PASS`).
- **[unit] Guard 1 — Owned vs. vendor-blocked `pqc_exception`:** Given a `pqc_kex: "classical-exception"` connection missing `pqc_exception` (or with expired/>90d `expires_on`), `--repo-sweep` exits `1`; given a `pqc_kex: "vendor-blocked"` connection carrying a `pqc_exception`, `--repo-sweep` exits `1` (and deleting `MB-P2` flips exit `1` → `0`).
- **[unit] Guard 2 — Provider DPA & expenses parity:** Given a synthesized repo whose `compliance-posture.md` mirrors `Better Stack s.r.o.` (`NOT EXECUTED ... previously read "PENDING"`) and `Proton AG` (`NOT EXECUTED` with escaped `\|` and `not PENDING`) plus `GitHub Inc` (`PENDING`), when a ledger row claims `dpa_status: "signed"` or `"pending"`, OR sets `compliance_posture_key: "not-in-dpa-table"` for `GitHub Actions`, OR deletes/symlinks `compliance-posture.md`, OR omits/mismatches a Tier-1 `expenses.md` entry, OR carries `retrieved_on` 181 days before `--today` or future-dated (`2099-01-01`), then `--repo-sweep` exits `1` (and deleting `MB-P3`/`MB-P4` flips exit `1` → `0`).
- **[unit] Guard 3 — `enforced_at` & `app-layer-envelope` resolution:** Given a connection whose `enforced_at` has zero repo paths, a missing second file, a `{a,b}` brace glob, or a symlink escape — OR an `app-layer-envelope` store whose anchor appears only inside a `//` JS comment or uses bare `app-layer-envelope:` — `--repo-sweep` exits `1` (and deleting `MB-P5`/`MB-P6` flips exit `1` → `0`). Given a connection with explicit paths + `SDK_URL=${sdk_url}` + `https://example.com/docs/x` + trailing punctuation and an `app-layer-envelope` store with a live colon-bearing anchor, `--repo-sweep` exits `0`.
- **[unit] Guard 4 — LUKS unconditional weak cipher/key-size guard:** Given a LUKS apparatus calling `cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 256` OR `cryptsetup --cipher aes-cbc-essiv:sha256 luksFormat "$DEV"` (flag before subcommand) OR conflicting `--key-size 512 --key-size 256`, `--repo-sweep` exits `1`; given a multiline `\`-wrapped `cryptsetup luksFormat --type luks2 --cipher=aes-xts-plain64 --key-size=512 ... 2>>"$LOG" || fatal` plus a sibling `*.test.sh` negative fixture, `--repo-sweep` exits `0` (and deleting `MB-P7` flips exit `1` → `0`).
- **[integration] Live repo sweep & regression battery:** Run:
  - `python3 scripts/lint-encryption-posture.py --repo-sweep --report` → expects `26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS`
  - `bash scripts/lint-encryption-posture.test.sh` → expects `0 failed` and exact `TOTAL == MIN_CASES`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh` → expects `PASS` (no ratchet breach)
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/seo-config-rules.test.ts` → expects `0 fail`
  - `bash scripts/check-adr-ordinals.sh` → expects exit `0`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` → expects exit `0`
  - `bash plugins/soleur/test/c4-count-parity.test.sh` → expects `13 passed, 0 failed`
  - `git diff --quiet origin/main...HEAD -- knowledge-base/legal/art30-reverification-triggers.yml && git diff --quiet -- knowledge-base/legal/art30-reverification-triggers.yml` → expects exit `0`

## Dependencies & Risks

- **ADR ordinal race:** A concurrent PR merging to `main` could claim `ADR-343` before `#13766` merges (`ADR-342` is already claimed on pushed remote branch `origin/feat-one-shot-13602-merge-pr-phase7-line-split`). Mitigated by `soleur:ship`'s ADR-Ordinal Collision Gate and sweeping all planning artifacts on any renumber.
- **`scripts/test-all.sh` runner-edit classification:** Extending the existing `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` array in `scripts/lib/test-affected-paths.sh` (consumed dynamically by `scripts/test-all.sh` `run_suite "scripts/lint-encryption-posture"` + `_aff_label_map`) classifies the PR as a `semantic` runner edit, causing `scripts/test-all.sh` to run the full battery rather than affected-only mode. Budget CI/local verification time accordingly.
- **`web-hosts-generic.test.sh` zero-headroom ratchets:** Any accidental literal `10.0.1.10` or quoted `"web-1"` in `encryption-posture-ledger.json` or `lint-encryption-posture.test.sh` reds CI. Mitigated by naming the connection `deploy.soleur.ai -> web-1 webhook (:9000)` and using `10.0.1.12`/`web-3` in synthetic fixtures, verified directly by running `web-hosts-generic.test.sh`.
- **`test-affected-kb-consumers.test.sh` one-hop path crawler (`ROOTVAR` & Python heredoc `FIXTURE` traps):** Literal production paths (even in `#` comments of `lint-encryption-posture.test.sh`) OR fixture root variables lacking `fixture` in Python heredocs (`pqc_dir`) OR matching `REPO|PROJECT|GIT_ROOT|ROOT_DIR|^ROOT$` trip the KB consumer oracle; uncovered `knowledge-base/...` paths inside Python docstrings/`FAIL:` strings also trip `oracle.py`, and altering line 12 of `lint-encryption-posture.py` breaks baseline row `b1`. Mitigated by naming both bash (`$PQC_FIXTURE`) and Python (`pqc_fixture`) roots with `fixture`, writing via `write_file "$PQC_FIXTURE/..."` (also preserving `fixture-relative-assert.test.sh` pin `1`), and verifying both suites locally.
- **Exception expiry & `retrieved_on` coordination (`WC-30`):** New `exception` / `pqc_exception` rows must set `expires_on <= 2027-03-06` and `WC30_TODAY` is computed as `max([max(all_expires) - 90d] + all_store_retrieved_on + all_provider_retrieved_on)` (`2026-12-08`), which stays `<= 2027-01-31` (zot expiry), within 90d of `2027-03-06`, and `>=` every `stores[].at_rest.retrieved_on` and `providers[].retrieved_on`.
- **Oracle-review trigger (`scripts/ci-oracle-surface.txt`):** Editing `scripts/lib/test-affected-paths.sh` triggers `oracle-review-required` in CI (auto-passes for `@deruelle` or after `@deruelle` approval on head SHA).

## References

- Issue: `#13767` (Wave 0 of Epic `#13780`)
- Draft PR: `#13766` (branch `feat-post-quantum-encryption`)
- Brainstorm: `knowledge-base/project/brainstorms/2026-12-08-post-quantum-cryptography-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-post-quantum-encryption/spec.md`
- Related ADRs: `ADR-140`, `ADR-141`, `ADR-341`
- Related issues & PRs: `#13768`, `#13769`, `#13770`, `#13771`, `#13772`, `#13773`, `#13775`, `#13776`, `#13778`, `#13779`, `#13782`, `#6425`, `#6441`, `#6893`, `#6923`, `#8620`, `#10136` (closed; zot accepted-risk record landed in PR `#12064`), `#2612`, `#12982`, `#13621`, `#13762`, PR `#13760` (merged `19ba661748`)
- Standards: [NIST FIPS 203 (ML-KEM)](https://csrc.nist.gov/pubs/fips/203/final), [RFC 10024 (X25519MLKEM768 in TLS 1.3)](https://datatracker.ietf.org/doc/rfc10024/), [OpenSSH Release Notes](https://www.openssh.com/releasenotes.html), [C2SP age PQ spec](https://c2sp.org/age)
