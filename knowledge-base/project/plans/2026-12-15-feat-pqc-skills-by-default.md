---
title: "feat(pqc): upgrade plan, deepen-plan, preflight, review, launch-check, and deploy skills to hybrid PQC-by-default"
date: 2026-12-15
slug: feat-pqc-skills-by-default
branch: feat-one-shot-13773-pqc-skills
issue: 13773
closes: [13773]
epic: 13780
type: enhancement
priority: p1-high
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): Upgrade Soleur Skills to Hybrid PQC-by-Default (`#13773`)

## Enhancement Summary

**Deepened on:** 2026-12-15
**Verification performed:**
- **Empirical Semgrep live verification:** Executed all 5 candidate PQC Semgrep rules against synthesized positive/negative TS & Ruby fixtures AND against Soleur's entire `apps/web-platform/server/` + `plugins/soleur/lib/` tree (`/home/jean/.local/bin/semgrep`): `0` rule errors, `7/7` positive TS hits, `1/1` positive Ruby hit, `0` negative fixture hits, and `0` false-positive hits across Soleur production code (including `origin-tls.ts` `minVersion: "TLSv1.2"`, `git-auth.ts` dynamic `KexAlgorithms=${resolveSshKexAlgorithms()}`, `c4-stage-sources.ts` / `git-isolated-local.ts` Git SHA-1, and `agent-on-spawn-requested.ts` RFC 4122 UUIDv5 SHA-1). Also confirmed `soleur.pqc-unversioned-key-wrapping` should include both RSA-OAEP (`publicEncrypt`, `wrapKey`, `encrypt({ name: "RSA-OAEP", ... })`) and X25519 (`diffieHellman`, `deriveBits`/`deriveKey` with `{ name: "X25519", ... }`) arms.
- **Mechanical gate verification:** Verified `lint-infra-no-human-steps.py` (OK), `deepen-plan` §4.8 PAT-shaped variable check (CLEAN), §4.12 unfenced `## Scope Check` count (`1`), §4.7 `probe-verb-gate.sh` + live `discoverability_test.command` (`lint-skill-body-budget: OK`), `SEC-05` 12-column/banned-word/autolink validation (`OK`), and `lint-guard-contract.py` exact field syntax (`**Property.**`, `**Assembly.**`, `**Mutation matrix.**`).
- **CTO binding rulings:** Recorded 3 binding rulings in `knowledge-base/project/specs/feat-one-shot-13773-pqc-skills/decision-challenges.md` covering portable Check 12 exit semantics, `launch-check` `SEC-05` kind/severity, and Semgrep `SHA1` context-anchoring.
- **Exact byte & word baselines verified:** `plan/SKILL.md` = `119,949/120,000 B` (51 B headroom), `deepen-plan/SKILL.md` = `79,945/80,000 B` (55 B headroom), `review/SKILL.md` = `475,811/475,921 B` (110 B headroom), `SKILL_DESCRIPTION_WORD_BUDGET` = `2584/2605` (1 word effective headroom after 20-word reserve). Confirmed `plan/SKILL.md` §2.11 (2,520 B), `deepen-plan/SKILL.md` §4.10 (3,736 B), and `review/SKILL.md:1240` (1,820 B) each yield 300–1,000 B of clean extraction headroom into linked `references/*.md` files.

## Overview

Wave 2 item **W2.1** of Umbrella Epic `#13780` (Post-Quantum Cryptography migration, PQC-by-default workflows, and provider compliance tracking; blocked by Wave 0 `#13767`, now **CLOSED** via `ADR-343`).

This plan upgrades Soleur's plugin skills (`plan`, `deepen-plan`, `preflight`, `review`, `launch-check`, `deploy`, `dspy-ruby`, and `incident`) from classical-only (`TLS 1.2+` free-text) defaults to **hybrid PQC-by-default** for both `jikig-ai/soleur` and external Soleur user repositories, while strictly honoring four standing constraints from Epic `#13780` and `ADR-343`:

1. **Zero public PQC claims before live `production-image` measurement + CLO attestation (`#13779`):** keep `disclosed_as: "not-publicly-claimed"` everywhere.
2. **Hybrid-first, zero compatibility breakage:** never drop classical TLS/SSH fallback (`TLS 1.2+` / `X25519` / `curve25519-sha256` remain permitted alongside hybrid PQ KEX).
3. **Budget discipline:** zero new `AGENTS.md` `hr-*` rules (`cq-agents-md-tier-gate`), zero new model-visible skills (`SKILL_DESCRIPTION_WORD_BUDGET` at 2584/2605 = 1 word effective headroom after `compound-promote`'s 20-word reserve; zero `description:` edits), and keep all lifecycle `SKILL.md` byte counts **>= 50 B under ceiling** in `plugins/soleur/test/skill-body-budget.json` by extracting detailed rubrics into linked `references/*.md` files (markdown links only, never backticks).
4. **Do not mutate** `knowledge-base/legal/art30-reverification-triggers.yml` or upstream SHA-pinned `goSprinto` files in `gdpr-gate`.

---

## User-Brand Impact

Carried forward from `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md` (Epic `#13780`, reviewed by CPO/CLO/CTO):

- **If this lands broken, the user experiences:** (1) External Soleur user repositories hit broken `soleur:preflight` Check 12 invocations (missing `scripts/lint-encryption-posture.py`) or spurious ship blocks from vendor-blocked PQC dependencies; (2) `soleur:review` SAST fails on compliant classical-fallback (`minVersion: "TLSv1.2"`) or protocol-mandated SHA-1 code (Git blobs, RFC 4122 UUIDv5) or fails to parse Semgrep rules across languages (`#13241`); (3) `soleur:incident` fails to redact leaked ML-KEM/ML-DSA PKCS#8 PEM private keys in post-incident reports.
- **If this leaks, the user's data / workflow is exposed via:** Unredacted ML-KEM/ML-DSA private keys written into PIRs/PRDs/legal drafts via `redact-engine.py`, unencrypted `http://` deploy health checks leaking endpoints/tokens over cleartext in `deploy`, or premature unmeasured PQC security claims creating GDPR Art. 5 / FTC §5 exposure.
- **Brand-survival threshold:** `single-user incident` (`requires_cpo_signoff: true` — CPO brainstorm assessment carried forward from `2026-12-08-post-quantum-cryptography-brainstorm.md`; `soleur:engineering:review:user-impact-reviewer` will run at `soleur:review` time).
- **Explicit scope-out (`age_secret_key` redaction):** `plan` recommends `age1pq1...` for offline escrow while `redact-engine.py` currently targets PKCS#8 PEM/DER private keys (ML-KEM/ML-DSA) per `#13773`; `AGE-SECRET-KEY-*` redaction across `redact-engine.py` and `digest-scrub.sh` is tracked separately under Epic `#13780` (`#13776` / `#13779`) rather than bundled into W2.1.

---

## Stack Skills

- `soleur:typescript-node` (applies to Bun TypeScript tests in `plugins/soleur/test/`)
- `soleur:nextjs-react` (`stack=nextjs; dirs=apps/web-platform` — detected in repo root; no `apps/web-platform/` files are modified by this plugin-only PR)

---

## Research Insights

### Premise Validation (Phase 0.6)

- **Blocker `#13767` (W0.1 PQC ADR & ledger contract):** Verified **CLOSED** (merged via PR `#13766`). `ADR-343` exists at `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (`status: accepted`). All Wave 1 issues (`#13768`–`#13772`, `#13782`) are also **CLOSED**.
- **Collision pre-check (`collision-precheck.sh 13773`):** Returned `prs=14211 foreign=none`. Verified `gh pr view 14211` is our own draft PR (`headRefName: feat-one-shot-13773-pqc-skills`, `isDraft: true`, `title: WIP: feat-one-shot-13773-pqc-skills`). Zero foreign collisions.
- **Target files & test harnesses verified on `origin/main`:**
  - `plugins/soleur/skills/plan/SKILL.md` §2.11 (2,520 B) — currently **119,949 / 120,000 B** (**51 B headroom**!).
  - `plugins/soleur/skills/deepen-plan/SKILL.md` §4.10 (3,736 B) — currently **79,945 / 80,000 B** (**55 B headroom**!).
  - `plugins/soleur/skills/review/SKILL.md` line 1240 (1,820 B) — currently **475,811 / 475,921 B** (**110 B headroom**!).
  - `plugins/soleur/skills/preflight/SKILL.md` Check 12 (lines 1437–1476) — 120,531 B (not in `skill-body-budget.json`). **Critical ratchet pin:** `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv` pins `1	plugins/soleur/skills/preflight/SKILL.md	python3 scripts/lint-encryption-posture.py`. Keep that exact single occurrence and anchor the new portable validator via `${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/pqc-posture-check.py` so zero new ratchet rows are introduced.
  - `plugins/soleur/test/components.test.ts` — `SKILL_DESCRIPTION_WORD_BUDGET = 2605` (current model-visible total = 2584; 21 raw headroom = **1 word effective headroom** after `compound-promote`'s 20-word reserve). Also enforces:
    1. `No backtick file references in skills` (`/`\`(?:references|assets|scripts)\/[^\`]+\`/g` MUST be null -> always use markdown links).
    2. `references/ files are reachable from their skill` (every `skills/<skill>/references/*.md` MUST be named by basename from another file in its skill dir).
  - `scripts/lib/encryption_posture/sweep.py` (`--check-templates`, lines 515–553) — parses every `## Encryption Posture ... ```yaml ... ``` ` block in `plugins/soleur/skills/plan/references/plan-issue-templates.md` and requires `EXPECTED_TEMPLATE_SECTIONS = {"at_rest", "in_transit", "exception"}` as top-level YAML keys (`constants.py:245`). Both MORE (lines 124–150) and A LOT (lines 379–405) blocks MUST preserve all three top-level keys.
  - `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` — Part 1 (hermetic Python/PyYAML) enforces: (a) every rule `id` starts with `soleur.`, (b) `ALLOWED_LANGS = {javascript, typescript, js, ts, bash, sh, python, py, go, golang, generic, regex}`, (c) any AST `pattern:` rule may ONLY list JS/TS languages (`ast-non-js` policy from `#13241`), (d) regexes must compile under Python `re` with only PCRE2-safe flags (`imsx-`) and no `\N{`. Part 2 runs real `semgrep` (`/home/jean/.local/bin/semgrep` is installed) and checks exact `errors=0 hits=...` per fixture.
  - `plugins/soleur/skills/launch-check/test/identity.test.sh` (lines 19–29) — asserts EVERY non-judged row in `checks.tsv` produces BOTH `ok` AND `gap` across the 6 fixtures (`fx_healthy`, `fx_secret`, `fx_envfile`, `fx_markers`, `fx_next_nogate`, `fx_minimal`). `wording.test.sh` bans assurance words (`certified`, `certification`, `compliant`, `production-ready`, `passed`, `production ready`) and autolink shapes (`@user`, `#N`, `GH-N`, 7–40 hex runs) in `checks.tsv` titles/remedies. `baseline.sh:42-53` requires exactly 12 non-empty tab-separated columns.
  - `plugins/soleur/skills/incident/scripts/redact-engine.py` — `pem_private_key` regex is `-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----` (line 104), which **misses hyphenated algorithm-labeled PQ headers** like `-----BEGIN ML-KEM-768 PRIVATE KEY-----` and `-----BEGIN ML-DSA-65 PRIVATE KEY-----`! Line 304 (`[A-Za-z0-9+/_-]{16,}={0,2}`) drops trailing wrapped PEM lines shorter than 16 chars (safe for prefix decode on multi-line blocks, worth handling trailing short line cleanly so full block decodes). `plugins/soleur/test/redact-class-parity.test.sh` asserts exact class-name parity between `redact-engine.py` `PATTERNS` and `plugins/soleur/skills/operator-digest/scripts/digest-scrub.sh` `SECRET` map — keeping the existing `pem_private_key` class name and syncing the 1-character `[A-Z0-9 -]*` fix into `digest-scrub.sh:55` preserves 100% parity! `redact-sentinel.test.sh` enforces `EXPECTED_MIN=103` (must ratchet UP as tests are added).
  - `plugins/soleur/skills/deploy/references/hetzner-setup.md:66` uses `export DEPLOY_HEALTH_URL="http://<server-ip>:<app-port>/health"` and `deploy/SKILL.md:24` uses `http://203.0.113.10:3000/health`. Local CLI check verified `ssh -G localhost | grep -i "^kexalgorithms "` outputs `kexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512,...`.
  - `plugins/soleur/skills/dspy-ruby/assets/module-template.rb:283` uses `Digest::MD5.hexdigest(input.to_s)`.
  - `plugins/soleur/test/*.test.ts` files are auto-discovered by `bun test plugins/soleur/test/` (e.g., `preflight-founder-check.test.ts`), avoiding `suite-shard-legs.tsv` / `lint-orphan-test-suites.sh` registration churn.

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

**Property List (discrete observable outcomes):**
1. **P1 (Design-time PQC defaults):** Planning a feature touching infra, migrations, or app-layer crypto/TLS/SSH triggers `plan` §2.11 and `deepen-plan` §4.10 with ADR-343 3-class hybrid PQC defaults, HNDL horizon check, no AES-256 churn, classical fallback preservation, and `disclosed_as: not-publicly-claimed`, while keeping `plan/SKILL.md` and `deepen-plan/SKILL.md` >= 50 B under their `skill-body-budget.json` ceilings.
2. **P2 (Portable preflight Check 12):** `preflight` Check 12 triggers on app-layer crypto/TLS/SSH files as well as infra/migrations, runs `scripts/lint-encryption-posture.py --repo-sweep` (blocking) inside Soleur's monorepo, and runs a zero-dependency, advisory-first portable validator shipped in `${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/pqc-posture-check.py` inside external user repos without coupling to Soleur's internal ledger.
3. **P3 (SAST & review PQC coverage):** `semgrep-custom-rules.yaml` catches legacy TLS / TLS 1.3 caps, weak symmetric ciphers, crypto MD5/SHA1 (without false positives on protocol SHA-1), hardcoded classical-only `ecdhCurve`/`KexAlgorithms`, and unversioned RSA-OAEP/X25519 key-wrapping; `review/SKILL.md` directs `security-sentinel` to `[pqc-review-rubric.md](./references/pqc-review-rubric.md)` while staying >= 50 B under ceiling.
4. **P4 (User-facing skill hygiene):** `launch-check` surfaces advisory-first `SEC-05` TLS 1.3/PQC posture check; `deploy` defaults to `https://` health checks and documents OpenSSH hybrid PQ KEX; `dspy-ruby` uses `Digest::SHA256`; `incident/scripts/redact-engine.py` reliably redacts ML-KEM-768/1024 and ML-DSA-65/87 PKCS#8 PEM and headerless DER private keys without false-positiving on public SPKI keys.
5. **P5 (Budget & repo-guard invariants):** `components.test.ts`, `lint-skill-body-budget.py --base origin/main`, `lint-encryption-posture.py --check-templates`, `plugin-root-anchoring.test.ts`, `redact-class-parity.test.sh`, `semgrep-custom-rules.test.sh`, and `launch-check/test/*.test.sh` all pass.

**Cut List (mechanisms cut before implementation):**
- Custom `lc_detect_SEC_05` bash crypto scanner in `launch-check/scripts/lib/checks.sh` -> buys weak-crypto scanning -> **already covered** by `pqc-posture-check.py` (P2) and `#13775` `pqc-crypto-lint` (auto-derived via `baseline.sh`). Cut per CTO ruling Item 2.
- Separate new model-visible PQC skill or `AGENTS.md` `hr-*` rule -> buys PQC reminders -> **forbidden** by `ADR-343` §4, `cq-agents-md-tier-gate`, and 1-word `SKILL_DESCRIPTION_WORD_BUDGET` headroom. Covered by linked `references/*.md` in existing skills.
- New `age_secret_key` pattern class in `redact-engine.py` -> not requested in `#13773` (which scopes to ML-KEM/ML-DSA PKCS#8 PEM key sizes) and would expand cross-redactor surface beyond `#13773`. Cut to keep scope tight.
- Standalone `.test.sh` file in `plugins/soleur/test/` for `pqc-posture-check.py` -> would require 4-file shard/duration/affected-paths registration -> **already covered** by Bun auto-discovery in `plugins/soleur/test/preflight-pqc-posture.test.ts`.

---

## Architecture Decision (ADR/C4)

- **ADR:** Governed by accepted `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`, §1–§4) and `ADR-140`. This PR implements W2.1 under ADR-343 without diverging from or superseding any ADR decision — no new ADR is required.
- **C4 views:** **No C4 model edit required.** Read all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`):
  - External human actors checked: `founder`, `contributor` — already modeled.
  - External systems checked: `github` — already modeled.
  - Containers/components checked: `platform.plugin.skills`, `platform.plugin.plan`, `platform.plugin.review`, `platform.plugin.launchcheck`, `platform.plugin.kb` — already modeled; no new external system, container, skill, or access relationship is introduced.
  - Derived cardinalities verified via `bash plugins/soleur/test/c4-count-parity.test.sh`: `Passed: 13, Failed: 0`.

---

## Open Code-Review Overlap

Queried 200 open `code-review` issues against all planned file paths (Phase 1.7.5):

- `#8881` (`review: #8854 test-scripts K=6→K=7 rebalance`): **Acknowledge** — mentions `plugins/soleur/skills/review/` in unrelated shard-rebalance review notes; different concern, remains open.
- `#4133` (`follow-through(#4116): Schema parity test for ## Observability block`): **Acknowledge** — touches `plan-issue-templates.md` §Observability, not §Encryption Posture; different concern, remains open.

---

## Files to Create

1. `plugins/soleur/skills/plan/references/pqc-posture-defaults.md` — Linked PQC design-time rubric referenced by `plan/SKILL.md` §2.11 and `deepen-plan/SKILL.md` §4.10 (ADR-343 3-class triage, hybrid KEX defaults, 256-bit symmetric floor / anti-churn, HNDL horizon check, crypto-agility, owned vs vendor-blocked exception polarity, zero premature public PQC claims, reject conditions).
2. `plugins/soleur/skills/preflight/scripts/pqc-posture-check.py` — Self-contained Python 3 stdlib-only portable PQC/TLS/crypto validator for external user repos (advisory-first default exit `0`, `--strict` exit `1` on `HIGH`, `--strict-all` exit `1` on any finding, exit `2` on usage/IO error, `--repo-root`, `--files-from`, `--json`).
3. `plugins/soleur/skills/review/references/pqc-review-rubric.md` — Linked PQC review rubric referenced by `review/SKILL.md` (`security-sentinel` hybrid PQC verification, anti-symmetric-256-churn, classical fallback preservation, unversioned key-wrap agility, C1–C6 anti-overclaim check).
4. `plugins/soleur/test/preflight-pqc-posture.test.ts` — Bun unit + mutation test suite for `pqc-posture-check.py` (Soleur-monorepo vs synthetic external user repo without `scripts/lint-encryption-posture.py`, positive/negative fixtures for every rule class, advisory-first vs `--strict`/`--strict-all` exit codes, symlink/binary/test-fixture hygiene, mutation checks).

## Files to Edit

1. `plugins/soleur/skills/plan/SKILL.md` — Update §2.11: broaden trigger regex to include app-layer crypto/TLS/SSH/ledger files; link `[pqc-posture-defaults.md](./references/pqc-posture-defaults.md)` and `[plan-issue-templates.md](./references/plan-issue-templates.md)`; extract verbose schema/reject/rationale prose into `pqc-posture-defaults.md` so file shrinks by ~700–1,000 B (target <= 119,200 B; >= 800 B headroom under 120,000 B ceiling). Do NOT edit frontmatter `description:`.
2. `plugins/soleur/skills/plan/references/plan-issue-templates.md` — Extend BOTH `## Encryption Posture` YAML blocks (MORE ~L124, A LOT ~L379) with additive ADR-343 PQC fields (`symmetric_key_bits`, `pqc_status`, `min_tls_version`, `pqc_kex`, `pqc_evidence`, `pqc_exception`), preserving top-level keys `at_rest:`, `in_transit:`, `exception:` required by `lint-encryption-posture.py --check-templates`.
3. `plugins/soleur/skills/deepen-plan/SKILL.md` — Update §4.10: broaden trigger regex to match `plan` §2.11; link `[pqc-posture-defaults.md](../plan/references/pqc-posture-defaults.md)`; add PQC reject criteria (HNDL/hybrid KEX, classical fallback, no symmetric-256 churn, `disclosed_as: not-publicly-claimed`); tighten verbose prose so file shrinks by ~600–900 B (target <= 79,300 B; >= 700 B headroom under 80,000 B ceiling). Do NOT edit frontmatter `description:`.
4. `plugins/soleur/skills/preflight/SKILL.md` — Update Check 12 (lines 1437–1476): broaden Step 12.1 diff-scope regex to cover app-layer crypto/TLS/SSH files and `encryption-posture-ledger.json`; branch Step 12.2 on `if [[ -f scripts/lint-encryption-posture.py ]]` (keeping the exact single existing `python3 scripts/lint-encryption-posture.py --repo-sweep` line so `plugin-root-skills-ratchet.tsv` count stays 1) vs `else` running `python3 "${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/pqc-posture-check.py"`; document `ADVISORY` result alongside `PASS`/`FAIL`/`SKIP`.
5. `plugins/soleur/skills/review/references/semgrep-custom-rules.yaml` — Add 5 PQC/weak-crypto Semgrep rules (`soleur.pqc-legacy-tls-or-tls13-cap`, `soleur.pqc-weak-symmetric-cipher`, `soleur.pqc-weak-crypto-hash`, `soleur.pqc-classical-only-kex`, `soleur.pqc-unversioned-key-wrapping`) strictly adhering to `semgrep-custom-rules.test.sh` language/regex policy.
6. `plugins/soleur/skills/review/SKILL.md` — Tighten line 1240 encryption-posture review bullet to cite ADR-343 hybrid PQC defaults + link `[pqc-review-rubric.md](./references/pqc-review-rubric.md)` while shrinking byte count (target <= 475,500 B; >= 421 B headroom under 475,921 B ceiling). Do NOT edit frontmatter `description:`.
7. `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` — Add `ruby` to `ALLOWED_LANGS` (if `Digest::MD5` Ruby arm is included in `soleur.pqc-weak-crypto-hash`) and add positive + negative fixture assertions in Part 2 for all 5 new PQC Semgrep rules (including verifying `minVersion: "TLSv1.2"`, `createHash("sha1")` Git/UUIDv5, `KexAlgorithms=${resolveSshKexAlgorithms()}`, and `X25519MLKEM768` produce zero hits!), updating `EXPECTED` accordingly.
8. `plugins/soleur/skills/launch-check/references/checks.tsv` — Add `SEC-05` (`security`, `readiness`, `presence`, `low`, `any`, `present`, zero banned words, zero autolink shapes) for advisory-first TLS 1.3 / PQC & crypto-inventory posture visibility.
9. `plugins/soleur/skills/launch-check/test/lib.sh` and `plugins/soleur/skills/launch-check/test/scan.test.sh` — Add TLS 1.3 / encryption posture line to `fx_healthy` (so `identity.test.sh` exercises both `ok` and `gap` for `SEC-05`) and add explicit positive/negative `SEC-05` assertions in `scan.test.sh` (ratcheting `finish` floor UP).
10. `plugins/soleur/skills/deploy/references/hetzner-setup.md` (and `plugins/soleur/skills/deploy/SKILL.md:24`) — Upgrade `DEPLOY_HEALTH_URL` example from `http://<server-ip>:<app-port>/health` to `https://<app-domain>/health` (plus loopback `http://127.0.0.1:<app-port>/health` note for local/tunneled probes) and document OpenSSH hybrid PQ KEX defaults (`mlkem768x25519-sha256` / `sntrup761x25519-sha512@openssh.com` + classical `curve25519-sha256` fallback + verified `ssh -G` check).
11. `plugins/soleur/skills/dspy-ruby/assets/module-template.rb` — Replace `Digest::MD5.hexdigest(input.to_s)` (line 283) with `Digest::SHA256.hexdigest(input.to_s)`.
12. `plugins/soleur/skills/incident/scripts/redact-engine.py`, `plugins/soleur/skills/operator-digest/scripts/digest-scrub.sh`, and `plugins/soleur/skills/incident/test/redact-sentinel.test.sh` — Broaden `pem_private_key` header regex from `[A-Z0-9 ]*` to `[A-Z0-9 -]*` (catching `-----BEGIN ML-KEM-768 PRIVATE KEY-----`, `-----BEGIN ML-DSA-65 PRIVATE KEY-----`, etc.) in both `redact-engine.py:104` and `digest-scrub.sh:55`; handle short trailing base64 lines (`< 16` chars) in `redact-engine.py` `_scan_encoded()` block assembly; add synthesized positive tests (ML-KEM-768 ~2.4 KB, ML-KEM-1024 ~3.2 KB, ML-DSA-65 ~4.0 KB, ML-DSA-87 ~4.9 KB PKCS#8 PEM + wrapped headerless DER + hyphenated PQ PEM headers) and negative tests (synthesized ML-KEM-768 / ML-DSA-65 SPKI public keys MUST return exit `0`), ratcheting `EXPECTED_MIN` UP.

---

## Implementation Plan

### Phase 1 — Design Gate (`plan`, `plan-issue-templates.md`, `deepen-plan`)

1. **Create `plugins/soleur/skills/plan/references/pqc-posture-defaults.md`** covering:
   - ADR-343 3-Class Cryptographic Triage table (Class A symmetric >=256-bit / SHA-256 — verify & pin, **do NOT churn**; Class B asymmetric KEX/encapsulation — hybrid PQC defaults `TLS 1.3 + X25519MLKEM768` and OpenSSH `mlkem768x25519-sha256` / `sntrup761x25519-sha512@openssh.com` + `age1pq1...`, preserving classical fallback unless closed-loop ADR mandates PQ-only; Class C signatures/PKI — crypto-agility & vendor tracking, 10+ yr archival exception).
   - HNDL Horizon Check (`data_sensitivity_lifetime + migration_time > CRQC_horizon` -> Class B hybrid PQC required).
   - Owned vs. vendor-blocked exception polarity (`classical-exception` <=90-day `pqc_exception` + `tracking_issue`; `vendor-blocked` forbidden `pqc_exception`, requires `pqc_evidence` >= 8 chars; `n/a-plaintext-exception` paired with `cert_verification: off`).
   - Claimability contract (`disclosed_as: "not-publicly-claimed"` default; zero public PQC claims before `production-image` live measurement + CLO attestation per `ADR-343` C1–C6).
   - Full §2.11 / §4.10 reject conditions (boilerplate ban-list, empty `does_not_defend`, missing `exception`/`pqc_exception` fields, classical-only KEX without exception, unnecessary symmetric-256 churn, unmeasured public PQC claim).
2. **Update `plugins/soleur/skills/plan/references/plan-issue-templates.md`** (both MORE and A LOT `## Encryption Posture` YAML blocks):
   - Add additive PQC keys under `at_rest` (`symmetric_key_bits`, `pqc_status`) and `in_transit` (`min_tls_version`, `pqc_kex`, `pqc_evidence`, optional `pqc_exception`) while keeping `at_rest:`, `in_transit:`, `exception:` as top-level YAML keys.
   - Verify with `python3 scripts/lint-encryption-posture.py --check-templates`.
3. **Update `plugins/soleur/skills/plan/SKILL.md` §2.11** (compact, byte-reducing edit):
   - Broaden detection regex to cover app-layer crypto/TLS/SSH files:
     `\.tf$|supabase/migrations/.*\.sql$|cloud-init.*\.ya?ml$|docker-compose.*\.ya?ml$|(^|/)[^/]*(tls|ssl|crypto|cipher|byok|ssh|kex|keyward|stunnel)[^/]*\.(ts|tsx|js|mjs|cjs|py|rb|go|sh|conf|cfg|ya?ml|json)$|(^|/)sshd?_config$|scripts/encryption-posture-ledger\.json$`
   - Replace verbose inline schema/reject/rationale prose with a crisp pointer to `[plan-issue-templates.md](./references/plan-issue-templates.md)` and `[pqc-posture-defaults.md](./references/pqc-posture-defaults.md)` (markdown links only, zero backticks around `references/`).
   - Verify `plan/SKILL.md` size <= **119,500 B** (>= 500 B headroom under 120,000 B ceiling).
4. **Update `plugins/soleur/skills/deepen-plan/SKILL.md` §4.10** (compact, byte-reducing edit):
   - Sync Step 1 broadened trigger regex with `plan` §2.11.
   - Add Step 3 PQC reject checks via link to `[pqc-posture-defaults.md](../plan/references/pqc-posture-defaults.md)` while preserving Steps 1–5 + telemetry line verbatim.
   - Verify `deepen-plan/SKILL.md` size <= **79,500 B** (>= 500 B headroom under 80,000 B ceiling).

### Phase 2 — Portable `preflight` Check 12

1. **Create `plugins/soleur/skills/preflight/scripts/pqc-posture-check.py`** (executable Python 3, stdlib-only, zero coupling to Soleur ledger/Hetzner):
   - CLI interface: `--repo-root <dir>` (default `.`), `--files-from <path>` (optional newline-delimited repo-relative file list; when omitted or empty, walks tracked/non-ignored source & config files excluding `.git/`, `node_modules/`, `dist/`, `build/`, `vendor/`, `fixtures/`, `*.test.*`, `*.spec.*`, `test/`, `tests/`, binary files, and symlinks escaping `--repo-root`), `--strict` (exit `1` on `HIGH`), `--strict-all` (exit `1` on `HIGH` or `MEDIUM`), `--json` (machine-readable output).
   - Generic checks (comment/line-aware where practical, zero false positives on `minVersion: "TLSv1.2"` or protocol SHA-1):
     - `HIGH` (`cert-verification-defeated`): `rejectUnauthorized\s*:\s*false`, `NODE_TLS_REJECT_UNAUTHORIZED\s*=\s*['"]?0`, `InsecureSkipVerify\s*:\s*true`, `verify\s*=\s*False\b`, `curl\s[^\n]*(-k\b|--insecure\b)`, `--no-check-certificate\b`, `sslmode=(disable|allow|prefer|require)\b`.
     - `HIGH` (`legacy-tls`): `TLSv1(?:\.0|\.1)?\b` in TLS config/version constants (`minVersion`/`maxVersion`/`ssl_protocols`/`TLSVersion.TLSv1(_1)?`/`PROTOCOL_TLSv1(_1)?`/`tls.VersionTLS1[01]`).
     - `HIGH` (`broken-symmetric-cipher`): `des-ede3`, `des-cbc`, `des-ecb`, `rc4`, `arcfour`, `des.NewCipher`, `rc4.NewCipher`, `createCipheriv\([^)]*['"](des|rc4)`.
     - `HIGH` (`crypto-md5`): `createHash\(['"]md5['"]`, `createHmac\(['"]md5['"]`, `hashlib\.md5\(`, `Digest::MD5`, `crypto/md5`.
     - `MEDIUM` (`tls13-cap`): `maxVersion\s*[:=]\s*['"]TLSv1\.2['"]`, `MaxVersion\s*:\s*tls\.VersionTLS12\b`, `maximum_version\s*=\s*ssl\.TLSVersion\.TLSv1_2\b` (blocks TLS 1.3 + X25519MLKEM768).
     - `MEDIUM` (`weak-symmetric-128`): `aes-128-`, `AES-128`, `aes128` in cipher calls (64-bit Grover PQ floor; prefer AES-256-GCM / ChaCha20-Poly1305).
     - `MEDIUM` (`classical-only-kex`): hardcoded `ecdhCurve` without `mlkem`/`x25519mlkem768`/`kyber`/`sntrup`, or hardcoded `KexAlgorithms` listing classical algos without `mlkem`/`sntrup`/`${`.
     - `MEDIUM` (`crypto-sha1-auth`): `createHmac\(['"]sha1['"]`, `pbkdf2(?:Sync)?\([^)]*['"]sha1['"]`, `createSign\(['"](?:RSA-)?SHA1['"]`, `hmac\.new\([^)]*(?:hashlib\.)?sha1`.
     - `MEDIUM` (`unversioned-key-wrap`): `publicEncrypt\(` / `subtle\.wrapKey\(` / `RSA-OAEP` without a nearby version/envelope marker (`version`, `algId`, `envelope`, `SBYK`, `v1`/`v2`).
   - Exit codes (per CTO ruling Item 1):
     - Default (advisory-first): exit `0` on `PASS` (0 findings) and `ADVISORY` (>0 findings); prints clear one-line summary `PQC_POSTURE_CHECK verdict=PASS|ADVISORY files=<n> high=<h> medium=<m>` plus per-finding `path:line [SEVERITY] rule_id: remedy`.
     - `--strict`: exit `1` if `high > 0`, else `0`.
     - `--strict-all`: exit `1` if `high + medium > 0`, else `0`.
     - Usage / missing `--repo-root` / unreadable `--files-from`: exit `2` with diagnostic on stderr.
2. **Update `plugins/soleur/skills/preflight/SKILL.md` Check 12 (lines 1437–1476):**
   - Broaden Step 12.1 `grep -qE` regex to match `.tf`, `supabase/migrations/.*\.sql$`, `cloud-init.*\.ya?ml$`, `docker-compose.*\.ya?ml$`, app-layer crypto/TLS/SSH files (`origin-tls.ts`, `byok.ts`, `crypto.js`, `ssh`, `kex`, `keyward`, `stunnel`, `sshd_config`), and `encryption-posture-ledger\.json$`.
   - Branch Step 12.2 cleanly:
     ```bash
     if [[ -f scripts/lint-encryption-posture.py ]]; then
       python3 scripts/lint-encryption-posture.py --repo-sweep > "$PREFLIGHT_TMP/encryption-posture.txt" 2>&1; rc=$?
     else
       python3 "${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/pqc-posture-check.py" --repo-root . ${DIFF:+--files-from "$DIFF"} > "$PREFLIGHT_TMP/encryption-posture.txt" 2>&1; rc=$?
     fi
     ```
     *(Preserves the exact 1 occurrence of `python3 scripts/lint-encryption-posture.py` in `plugin-root-skills-ratchet.tsv` and anchors the portable script via `${CLAUDE_PLUGIN_ROOT}`.)*
   - Document Result semantics: `PASS`, `ADVISORY` (portable user-repo mode with findings, non-blocking exit `0`), `FAIL` (Soleur repo-sweep `rc != 0` or portable error `rc != 0`), `SKIP`.
3. **Create `plugins/soleur/test/preflight-pqc-posture.test.ts`**:
   - Tests portable script against synthesized external repos (no `scripts/lint-encryption-posture.py`): clean repo (`PASS`, exit `0`), positive fixtures for every rule class (`ADVISORY`, exit `0`; `--strict` exit `1` on `HIGH`; `--strict-all` exit `1` on `MEDIUM`), negative fixtures (`minVersion: "TLSv1.2"`, `TLSv1.3` + `X25519MLKEM768`, `AES-256-GCM`, Git blob `createHash("sha1")`, RFC 4122 UUIDv5 `createHash("sha1")`, dynamic `KexAlgorithms=${resolveSshKexAlgorithms()}`), missing `--repo-root` (exit `2`), symlink escape refusal, and verifies Soleur monorepo branch (`scripts/lint-encryption-posture.py` exists and exits `0`).

### Phase 3 — SAST & Review (`semgrep-custom-rules.yaml`, `review/SKILL.md`, `pqc-review-rubric.md`)

1. **Add 5 PQC/weak-crypto rules to `plugins/soleur/skills/review/references/semgrep-custom-rules.yaml`** (all `severity: WARNING`, `soleur.*` prefix, PCRE2-safe regexes, regex-only for multi-language rules per `#13241`):
   - `soleur.pqc-legacy-tls-or-tls13-cap` (`languages: [typescript, javascript, python, go, bash]`): flags `TLSv1`/`TLSv1.0`/`TLSv1.1` in TLS version settings AND `maxVersion: "TLSv1.2"` / `MaxVersion: tls.VersionTLS12` / `maximum_version = ssl.TLSVersion.TLSv1_2` caps. Does NOT flag `minVersion: "TLSv1.2"`.
   - `soleur.pqc-weak-symmetric-cipher` (`languages: [typescript, javascript, python, go, bash]`): flags `aes-128-*`/`AES-128`, `des-ede3`/`des-cbc`/`des-ecb`, `rc4`/`arcfour`, `des.NewCipher`, `rc4.NewCipher` in cipher APIs.
   - `soleur.pqc-weak-crypto-hash` (`languages: [typescript, javascript, python, go, bash, ruby]`): flags unconditional `MD5` (`createHash('md5')`, `createHmac('md5')`, `hashlib.md5(`, `crypto/md5`, `Digest::MD5`) AND context-anchored `SHA1` (`createHmac('sha1')`, `pbkdf2(..., 'sha1')`, `createSign('RSA-SHA1')`, `hmac.new(..., hashlib.sha1)`), per CTO ruling Item 3.
   - `soleur.pqc-classical-only-kex` (`languages: [typescript, javascript, python, go, bash]`): flags hardcoded classical-only `ecdhCurve` (regex + `pattern-not-regex: '(?i)(mlkem|x25519mlkem768|kyber|sntrup)'`) and hardcoded classical-only `KexAlgorithms` (regex + `pattern-not-regex: '(?i)(mlkem|sntrup|\$\{)'`).
   - `soleur.pqc-unversioned-key-wrapping` (`languages: [typescript, javascript]`): flags `crypto.publicEncrypt(...)`, `publicEncrypt(...)`, `crypto.subtle.wrapKey(...)`, `subtle.wrapKey(...)`, `$S.encrypt({ name: "RSA-OAEP", ... }, ...)`, `crypto.diffieHellman(...)`, `diffieHellman(...)`, and `$S.deriveBits({ name: "X25519", ... }, ...)` / `$S.deriveKey({ name: "X25519", ... }, ...)` as crypto-agility advisory reminders to wrap asymmetric key-encapsulation outputs in a versioned envelope (e.g., `SBYK`-style version/algId header) so ML-KEM hybrid migration is non-breaking.
   - **Verified exact PCRE2-safe regexes & AST arms (deepen-plan empirical check):**
     - `soleur.pqc-legacy-tls-or-tls13-cap`: `(?:minVersion|maxVersion|secureProtocol|ssl_protocols|TLSVersion|PROTOCOL_TLS)[^\n]{0,60}(?:TLSv1(?:\.0|\.1)?(?![.0-9])|TLSv1_1\b|TLSv1_0\b|TLSv1_method)`, `\btls\.VersionTLS1[01]\b`, `maxVersion\s*[:=]\s*['"]TLSv1\.2['"]`, `MaxVersion\s*:\s*tls\.VersionTLS12\b`, `maximum_version\s*=\s*ssl\.TLSVersion\.TLSv1_2\b`.
     - `soleur.pqc-weak-symmetric-cipher`: `create(?:Cipher|Decipher)iv\s*\(\s*['"](?:aes-128-[a-z0-9-]+|des(?:-[a-z0-9-]+)?|rc4(?:-[a-z0-9-]+)?)['"]`, `\b(?:des|rc4)\.NewCipher\s*\(`, `\b(?:DES|DES3|ARC4)\.new\s*\(`, `openssl\s+enc\b[^\n]*-(?:aes-128-[a-z0-9-]+|des(?:-ede3)?|rc4)\b`.
     - `soleur.pqc-weak-crypto-hash`: `create(?:Hash|Hmac)\s*\(\s*['"]md5['"]`, `createHmac\s*\(\s*['"]sha1['"]`, `pbkdf2(?:Sync)?\s*\([^\n]*['"](?:md5|sha1)['"]`, `createSign\s*\(\s*['"](?:RSA-)?(?:MD5|SHA1|md5|sha1)['"]`, `hashlib\.md5\s*\(`, `hmac\.new\s*\([^\n]*(?:hashlib\.)?(?:md5|sha1)\b`, `["']crypto/md5["']`, `\bDigest::MD5\b` (with `pattern-not-regex: 'usedforsecurity\s*=\s*False'`).
     - `soleur.pqc-classical-only-kex`: `ecdhCurve\s*[:=]\s*['"][^'"]+['"]`, `KexAlgorithms[\s=]+['"]?(?:curve25519-sha256|ecdh-sha2-|diffie-hellman-)[a-z0-9@.,-]+` (with `pattern-not-regex: '(?i)(?:mlkem|x25519mlkem768|kyber|sntrup|\$\{)'`).
2. **Update `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh`**:
   - Add `"ruby", "rb"` to `ALLOWED_LANGS` (matching `review-scan-gate.sh:104` which already passes `*.rb` to Semgrep).
   - Add dedicated positive fixture (`pqc-pos.{ts,py,go,sh,rb}`) AND dedicated negative fixture (`pqc-neg.{ts,py,go,sh,rb}` containing `minVersion: "TLSv1.2"`, `TLSv1.3` + `X25519MLKEM768`, `aes-256-gcm`, Git blob `createHash("sha1")`, UUIDv5 `createHash("sha1")`, dynamic `KexAlgorithms=${resolveSshKexAlgorithms()}`, `Digest::SHA256`) asserting exact hit counts (`errors=0 hits=...` for positives and `errors=0 hits=-` for negatives!).
   - Run real Semgrep against `apps/web-platform/server/` and `plugins/soleur/lib/` during verification to confirm **zero false positives** on Soleur's existing production code.
3. **Create `plugins/soleur/skills/review/references/pqc-review-rubric.md`** and **update `plugins/soleur/skills/review/SKILL.md` line 1240**:
   - Move detailed `security-sentinel` encryption + hybrid PQC review instructions into `pqc-review-rubric.md` (covering ADR-140 device_binding / `sslmode=require`, ADR-343 3-class triage, HNDL hybrid KEX verification, anti-symmetric-256-churn, classical fallback check, unversioned key-wrap agility, and C1–C6 anti-overclaim check).
   - Tighten line 1240 in `review/SKILL.md` to cite ADR-140 + ADR-343 and link `[pqc-review-rubric.md](./references/pqc-review-rubric.md)`, reducing `review/SKILL.md` size by >= 300 B (target <= 475,500 B; >= 421 B headroom under 475,921 B ceiling).

### Phase 4 — User-Facing Skills (`launch-check`, `deploy`, `dspy-ruby`, `incident`)

1. **`plugins/soleur/skills/launch-check/references/checks.tsv` + tests:**
   - Append `SEC-05` (exact 12 tab-separated columns, zero banned words, zero autolink shapes, per CTO ruling Item 2):
     ```tsv
     SEC-05	security	readiness	presence	TLS 1.3 and cryptographic posture documented	low	any	*.md|*.tf|*.yml|*.yaml|*.json|*.ts|*.js|*.py|*.go|*.conf	TLSv1\.3|TLS 1\.3|X25519MLKEM768|mlkem768|encryption-posture|crypto-inventory|cbom	present	-	Document TLS 1.3 transport defaults, hybrid post-quantum key exchange plans, and an inventory of cryptographic algorithms before launch.
     ```
   - Update `fx_healthy` in `plugins/soleur/skills/launch-check/test/lib.sh` to include a TLS 1.3 / encryption-posture line in `docs/adr/0001-record.md` (keeping existing lines intact so `REL-02` `src/server.ts:1` and all other tests stay unchanged).
   - Add `SEC-05` to `fx_healthy` loop + explicit negative (`fx_minimal` -> `gap`) and positive (`fx_healthy` -> `ok`, plus a synthetic `X25519MLKEM768` fixture -> `ok`) checks in `plugins/soleur/skills/launch-check/test/scan.test.sh` (ratchet `finish` floor UP from `76` to `79`).
   - Run full `launch-check` suite (`identity.test.sh`, `scan.test.sh`, `wording.test.sh`, `render.test.sh`, `baseline.test.sh`, `redact-gate.test.sh`, `safe-walk-parity.test.sh`).
2. **`plugins/soleur/skills/deploy/references/hetzner-setup.md` + `plugins/soleur/skills/deploy/SKILL.md`:**
   - Upgrade `DEPLOY_HEALTH_URL` example in `hetzner-setup.md:66` to `export DEPLOY_HEALTH_URL="https://<app-domain>/health"` with a loopback note (`http://127.0.0.1:<app-port>/health` for local/tunneled checks; avoid unencrypted public IP HTTP).
   - Upgrade `deploy/SKILL.md:24` example from `http://203.0.113.10:3000/health` to `https://app.example.com/health`.
   - Add OpenSSH hybrid PQ KEX guidance in `hetzner-setup.md` under `### SSH Key Setup` (preferring `mlkem768x25519-sha256` on OpenSSH 9.9+/10.0+ and `sntrup761x25519-sha512@openssh.com` on OpenSSH 9.0+, preserving classical `curve25519-sha256` fallback for legacy/Terraform Go SSH clients; include verified `ssh -G <host> | grep -i kexalgorithms` inspection snippet).
3. **`plugins/soleur/skills/dspy-ruby/assets/module-template.rb`:**
   - Line 283: replace `Digest::MD5.hexdigest(input.to_s)` with `Digest::SHA256.hexdigest(input.to_s)`.
4. **`plugins/soleur/skills/incident/scripts/redact-engine.py`, `plugins/soleur/skills/operator-digest/scripts/digest-scrub.sh`, and `plugins/soleur/skills/incident/test/redact-sentinel.test.sh`:**
   - Line 104 of `redact-engine.py` and line 55 of `digest-scrub.sh`: change `-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----` to `-----BEGIN [A-Z0-9 -]*PRIVATE KEY-----` so hyphenated algorithm-labeled PQ PEM headers (`-----BEGIN ML-KEM-768 PRIVATE KEY-----`, `-----BEGIN ML-DSA-65 PRIVATE KEY-----`, `-----BEGIN ML-DSA-87 PRIVATE KEY-----`) are redacted alongside standard PKCS#8 `-----BEGIN PRIVATE KEY-----`.
   - Lines 302–315 of `redact-engine.py` (`_scan_encoded()`): when `block_lines` is non-empty (already accumulating >= 1 base64 line of 16+ chars), also accept a short final wrapped base64 line (`re.fullmatch(r"[A-Za-z0-9+/_-]{1,15}={0,2}", stripped)`) and flush the block immediately after it, so 64-char-wrapped PKCS#8 DER bodies whose last line is 4/8/12 chars assemble losslessly.
   - Add synthesized PQC key tests to `plugins/soleur/skills/incident/test/redact-sentinel.test.sh` (using synthesized ASN.1 DER bytes only, per `cq-test-fixtures-synthesized-only`):
     - Positive: synthesized PKCS#8 PEM (`-----BEGIN PRIVATE KEY-----`) with ML-KEM-768 (~2,420 B DER), ML-KEM-1024 (~3,190 B DER), ML-DSA-65 (~4,050 B DER), ML-DSA-87 (~4,910 B DER) bodies -> exit `1`, `matched pattern pem_private_key`.
     - Positive: synthesized hyphenated PQ PEM headers (`-----BEGIN ML-KEM-768 PRIVATE KEY-----`, `-----BEGIN ML-DSA-87 PRIVATE KEY-----`) -> exit `1`, `matched pattern pem_private_key`.
     - Positive: synthesized 64-char-wrapped **headerless** PKCS#8 DER bodies (including a short 8-char final line!) for ML-KEM-768 (2,420 B) and ML-DSA-87 (4,910 B) -> exit `1`, `matched pattern pem_key_body`.
     - Negative: synthesized 64-char-wrapped ML-KEM-768 (~1,210 B) and ML-DSA-87 (~2,620 B) **SPKI public key** DER (`0x30 0x82 <len> 0x30 ...`) -> exit `0` (zero false positives on public PQ keys).
     - Ratchet `EXPECTED_MIN` UP to match the new green assertion count.

---

## Guard Contract

### Guard 1 — Portable Preflight Check 12 Validator (`pqc-posture-check.py`)

**Property.** In any repository lacking `scripts/lint-encryption-posture.py`, `pqc-posture-check.py` reports every weak-TLS, cert-verification-defeat, weak-symmetric, crypto-MD5/SHA1-auth, classical-only-KEX, and unversioned-key-wrap finding with advisory-first exit `0` by default (exit `1` under `--strict`/`--strict-all`, exit `2` on invalid input) and zero coupling to Soleur's internal ledger.

**Assembly.** `plugins/soleur/skills/preflight/SKILL.md` Check 12 Step 12.2 (`else` branch) -> `plugins/soleur/skills/preflight/scripts/pqc-posture-check.py` (`main()` -> `collect_files()` -> `scan_file()` -> `RULES` table -> verdict/exit formatter) -> verified by `plugins/soleur/test/preflight-pqc-posture.test.ts`.

**Mutation matrix.**

| # | Mutation | Expected Result | Verified By |
|---|----------|-----------------|-------------|
| 1 | Return `0` unconditionally at top of `scan_file()` (dispatch vacuity) | RED (`HIGH`/`MEDIUM` counts drop to 0; `--strict` exits 0 instead of 1) | `preflight-pqc-posture.test.ts` |
| 2 | Break out of file loop after the first clean file (stop-at-first-member) | RED (second file carrying `maxVersion: "TLSv1.2"` is missed) | `preflight-pqc-posture.test.ts` |
| 3 | Make `pqc-posture-check.py` require `scripts/encryption-posture-ledger.json` | RED (synthetic external repo without ledger exits non-zero / errors) | `preflight-pqc-posture.test.ts` |
| 4 | Flag `minVersion: "TLSv1.2"` as `legacy-tls` | RED (hybrid compatibility negative fixture produces false-positive finding) | `preflight-pqc-posture.test.ts` |

### Guard 2 — Semgrep PQC Custom Rules (`semgrep-custom-rules.yaml`)

**Property.** All 5 PQC/weak-crypto Semgrep rules load cleanly for every declared language, catch every targeted PQC/weak-crypto pattern, and produce zero hits on compliant hybrid TLS 1.2+ fallback, dynamic hybrid SSH KEX, AES-256-GCM, and protocol-mandated SHA-1.

**Assembly.** `plugins/soleur/skills/review/references/semgrep-custom-rules.yaml` -> loaded by `plugins/soleur/skills/review/scripts/review-scan-gate.sh:12` -> validated hermetically (Part 1 policy) and live via `semgrep` (Part 2) by `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh`.

**Mutation matrix.**

| # | Mutation | Expected Result | Verified By |
|---|----------|-----------------|-------------|
| 1 | Delete all 5 new rules (dispatch/coverage vacuity) | RED (Part 2 `pqc-pos.*` fixtures report `hits=-` instead of expected rule counts; `EXPECTED` guard fails) | `semgrep-custom-rules.test.sh` |
| 2 | Add an AST `pattern:` arm to a multi-language rule (`[typescript, python]`) | RED (Part 1 prints `ast-non-js` and fails) | `semgrep-custom-rules.test.sh` |
| 3 | Place a second PQC violation after a compliant `TLSv1.3` + `X25519MLKEM768` declaration in `pqc-pos.ts` | RED if rule stops at first/clean match (hit count drops below expected) | `semgrep-custom-rules.test.sh` |
| 4 | Flag `minVersion: "TLSv1.2"` or Git `createHash("sha1")` | RED (`pqc-neg.ts` reports non-zero hits instead of `hits=-`) | `semgrep-custom-rules.test.sh` |

### Guard 3 — `launch-check` `SEC-05` Catalog Row (`checks.tsv`)

**Property.** `SEC-05` evaluates deterministically across every target repository as a valid 12-column `presence` check with zero banned assurance words or autolink shapes, returning `ok` when TLS 1.3 / PQC / crypto-inventory posture is declared and `gap` when absent.

**Assembly.** `plugins/soleur/skills/launch-check/references/checks.tsv` -> parsed by `scripts/lib/baseline.sh` (`lc_build_catalog`) -> executed by `scripts/lib/checks.sh` (`lc_check_presence`) -> tested by `identity.test.sh`, `scan.test.sh`, `wording.test.sh`.

**Mutation matrix.**

| # | Mutation | Expected Result | Verified By |
|---|----------|-----------------|-------------|
| 1 | Drop `SEC-05` row or break its 12-column tab layout | RED (`baseline.sh` `catalog-malformed` or `scan.test.sh` `SEC-05` assertion fails) | `scan.test.sh` / `identity.test.sh` |
| 2 | Invert `expect` from `present` to `absent` or remove TLS 1.3 line from `fx_healthy` | RED (`identity.test.sh` fails `ok=0` or `scan.test.sh` healthy/minimal assertions fail) | `identity.test.sh` / `scan.test.sh` |
| 3 | Add a banned assurance word (`compliant`) or `#13773` autolink into `SEC-05` remedy | RED (`wording.test.sh` banned-word or autolink lint fails) | `wording.test.sh` |

### Guard 4 — `incident` PQC Private-Key Redaction (`redact-engine.py`)

**Property.** `redact-engine.py` exits `1` on ML-KEM-768/1024 and ML-DSA-65/87 PKCS#8 private keys (standard PEM, hyphenated PQ PEM headers, and 64-char-wrapped headerless DER including short final lines), stays class-parity-synced with `digest-scrub.sh`, and exits `0` on ML-KEM/ML-DSA public SPKI keys.

**Assembly.** `plugins/soleur/skills/incident/scripts/redact-sentinel.sh` -> `plugins/soleur/skills/incident/scripts/redact-engine.py` (`PATTERNS`, `_scan_encoded`, `_is_der_private_key`) + parity peer `plugins/soleur/skills/operator-digest/scripts/digest-scrub.sh` -> verified by `redact-sentinel.test.sh` and `redact-class-parity.test.sh`.

**Mutation matrix.**

| # | Mutation | Expected Result | Verified By |
|---|----------|-----------------|-------------|
| 1 | Delete assertion calls in `redact-sentinel.test.sh` (dispatch vacuity) | RED (`EXPECTED_MIN` assertion floor fails) | `redact-sentinel.test.sh` |
| 2 | Revert `pem_private_key` regex from `[A-Z0-9 -]*` back to `[A-Z0-9 ]*` | RED (hyphenated `-----BEGIN ML-KEM-768 PRIVATE KEY-----` test returns exit 0 instead of 1) | `redact-sentinel.test.sh` |
| 3 | Put a second ML-DSA-87 headerless DER key after a clean SPKI public key block | RED if `_scan_encoded()` stops after first non-private DER block | `redact-sentinel.test.sh` |
| 4 | Match inner SEQUENCE `0x30` in `_is_der_private_key()` | RED (negative ML-KEM/ML-DSA SPKI public-key fixture exits 1 instead of 0) | `redact-sentinel.test.sh` |

---

## Observability

```yaml
liveness_signal:
  what: "Skill body budget, description word budget, template schema parity, Semgrep custom rule loadability, and PQC redaction sentinel pass on every CI run"
  cadence: "Every pull request via GitHub Actions required `test` and `guards-ruleset` checks"
  alert_target: "PR merge block (required status check failure) and local `soleur:preflight` / `soleur:review` gate output"
  configured_in: ".github/workflows/ci.yml (`lint-skill-body-budget`, `test`, `encryption-posture`) and `plugins/soleur/skills/preflight/SKILL.md` Check 12"
error_reporting:
  destination: "stderr + deterministic non-zero exit codes (exit 1 on failing checks / `--strict` findings; exit 2 on operational/usage errors in `pqc-posture-check.py` and `redact-engine.py`)"
  fail_loud: "Both `pqc-posture-check.py` and `redact-engine.py` fail closed with exit 2 on unreadable inputs, invalid arguments, or unexpected exceptions; `review-scan-gate.sh` refuses on Semgrep rule parse errors"
failure_modes:
  - mode: "Lifecycle SKILL.md exceeds `skill-body-budget.json` ceiling or introduces backtick/orphan reference"
    detection: "python3 scripts/lint-skill-body-budget.py --base origin/main && bun test plugins/soleur/test/components.test.ts"
    alert_route: "CI required check failure (`guards-ruleset` / `test`)"
  - mode: "Semgrep PQC rule breaks language policy or triggers false positives on Soleur code"
    detection: "bash plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh"
    alert_route: "CI `test` suite failure + `review-scan-gate.sh` refusal"
  - mode: "Portable `pqc-posture-check.py` couples to Soleur-only files or blocks user repos by default"
    detection: "bun test plugins/soleur/test/preflight-pqc-posture.test.ts"
    alert_route: "CI `test` suite failure"
  - mode: "ML-KEM/ML-DSA PKCS#8 private key escapes `redact-engine.py` or breaks `digest-scrub.sh` parity"
    detection: "bash plugins/soleur/skills/incident/test/redact-sentinel.test.sh && bash plugins/soleur/test/redact-class-parity.test.sh"
    alert_route: "CI `test` suite failure"
logs:
  where: "Local preflight temp file (`$PREFLIGHT_TMP/encryption-posture.txt`), GitHub Actions job logs, and `launch-check` report (`knowledge-base/engineering/readiness/launch-check.md`)"
  retention: "Ephemeral per-run tmpfs locally; 90 days in GitHub Actions logs"
discoverability_test:
  command: "python3 scripts/lint-skill-body-budget.py --base origin/main"
  expected_output: "lint-skill-body-budget: OK"
```

---

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Add a linked `plan/references/pqc-posture-defaults.md` covering hybrid PQC KEX defaults (`TLS 1.3 + X25519MLKEM768`, hybrid SSH KEX), 256-bit symmetric floor (no AES-256 churn), HNDL horizon check, and crypto-agility." [issue #13773] | Phase 1 step 1 (`plugins/soleur/skills/plan/references/pqc-posture-defaults.md`), Phase 1 steps 2–4 (`plan/SKILL.md` §2.11, `plan-issue-templates.md`, `deepen-plan/SKILL.md` §4.10) | mapped |
| 2 | "Broaden trigger regex to cover app-layer crypto/TLS/SSH files in addition to `.tf`/migrations/`cloud-init`/`docker-compose`." [issue #13773] | Phase 1 steps 3–4 (`plan/SKILL.md` §2.11, `deepen-plan/SKILL.md` §4.10), Phase 2 step 2 (`preflight/SKILL.md` Check 12 Step 12.1) | mapped |
| 3 | "Branch cleanly: run Soleur's `scripts/lint-encryption-posture.py --repo-sweep` inside Soleur's monorepo, and run a self-contained portable PQC/TLS/crypto validator shipped inside `${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/` in external Soleur user repos." [issue #13773] | Phase 2 steps 1–3 (`pqc-posture-check.py`, `preflight/SKILL.md` Check 12, `preflight-pqc-posture.test.ts`) | mapped |
| 4 | "Add Semgrep rules catching: legacy TLS (`TLSv1`, `TLSv1.1`, `maxVersion: \"TLSv1.2\"`), weak symmetric ciphers (`AES-128`, `DES`, `3DES`, `RC4`), crypto `MD5`/`SHA1`, hardcoded classical-only `ecdhCurve`/`KexAlgorithms`, and unversioned RSA-OAEP/X25519 key-wrapping." [issue #13773] | Phase 3 steps 1–3 (`semgrep-custom-rules.yaml`, `semgrep-custom-rules.test.sh`, `review/SKILL.md`, `pqc-review-rubric.md`) | mapped |
| 5 | "`launch-check/references/checks.tsv`: add advisory-first PQC/TLS 1.3 & crypto-inventory check (`SEC-05`)." [issue #13773] | Phase 4 step 1 (`checks.tsv`, `launch-check/test/lib.sh`, `scan.test.sh`) | mapped |
| 6 | "`deploy/references/hetzner-setup.md`: upgrade health-check example from `http://` to `https://` (or loopback) and document OpenSSH hybrid PQ KEX defaults." [issue #13773] | Phase 4 step 2 (`hetzner-setup.md`, `deploy/SKILL.md:24`) | mapped |
| 7 | "`dspy-ruby/assets/module-template.rb`: replace `Digest::MD5` with `Digest::SHA256`." [issue #13773] | Phase 4 step 3 (`module-template.rb`) | mapped |
| 8 | "`incident/scripts/redact-engine.py`: verify/extend PKCS#8 PEM redaction for ML-KEM-768/1024 and ML-DSA-65/87 private key lengths + tests." [issue #13773] | Phase 4 step 4 (`redact-engine.py`, `digest-scrub.sh`, `redact-sentinel.test.sh`) | mapped |
| 9 | "`components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET`), `lint-skill-body-budget.py`, and orphan-reference checks all pass." [issue #13773] | Phase 1–4 byte/word budget controls & AC1 | mapped |
| 10 | "`preflight` Check 12 succeeds both in Soleur's monorepo and in a synthetic external user repo without `scripts/lint-encryption-posture.py`." [issue #13773] | Phase 2 step 3 (`preflight-pqc-posture.test.ts`) & AC2 | mapped |
| 11 | "New Semgrep PQC rules have positive + negative fixture tests." [issue #13773] | Phase 3 step 2 (`semgrep-custom-rules.test.sh`) & AC3 | mapped |
| 12 | "`redact-engine.py` redacts synthetic ML-KEM and ML-DSA PKCS#8 private keys in unit tests." [issue #13773] | Phase 4 step 4 (`redact-sentinel.test.sh`) & AC4 | mapped |
| 13 | "Zero public PQC claims before live production-image measurement + CLO attestation (#13779); keep `disclosed_as: \"not-publicly-claimed\"`." [brief / Epic #13780] | Phase 1 steps 1–2 (`pqc-posture-defaults.md`, `plan-issue-templates.md`), Phase 3 step 3 (`pqc-review-rubric.md`), AC5 | mapped |
| 14 | "Hybrid-first, zero compatibility breakage (do not drop classical TLS/SSH fallback)." [brief / Epic #13780] | Phase 1–4 across all rubrics, Semgrep rules, and deploy docs, AC5 | mapped |
| 15 | "No new AGENTS.md rule and no new model-visible skill (`SKILL_DESCRIPTION_WORD_BUDGET` headroom is tight; keep skill body budgets >= 50 B under ceiling; put detailed PQC rubrics in linked `references/*.md` files using markdown links, never backticks)." [brief / Epic #13780] | Phase 1 steps 1, 3, 4 and Phase 3 step 3; AC1 | mapped |
| 16 | "Do not mutate `knowledge-base/legal/art30-reverification-triggers.yml` or upstream SHA-pinned `goSprinto` files in `gdpr-gate`." [brief / Epic #13780] | Scope boundary; AC5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `plugins/soleur/skills/plan/references/pqc-posture-defaults.md` | asks 1, 13–15 | asked |
| `plugins/soleur/skills/plan/SKILL.md` §2.11 | asks 1, 2, 15 | asked |
| `plugins/soleur/skills/plan/references/plan-issue-templates.md` | asks 1, 13 | asked |
| `plugins/soleur/skills/deepen-plan/SKILL.md` §4.10 | asks 1, 2, 15 | asked |
| `plugins/soleur/skills/preflight/scripts/pqc-posture-check.py` | asks 3, 10 | asked |
| `plugins/soleur/skills/preflight/SKILL.md` Check 12 | asks 2, 3, 10 | asked |
| `plugins/soleur/test/preflight-pqc-posture.test.ts` | asks 3, 10 | asked |
| `plugins/soleur/skills/review/references/semgrep-custom-rules.yaml` | asks 4, 11 | asked |
| `plugins/soleur/skills/review/SKILL.md` & `review/references/pqc-review-rubric.md` | asks 4, 15 | asked |
| `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` | asks 4, 11 | asked |
| `plugins/soleur/skills/launch-check/references/checks.tsv` | ask 5 | asked |
| `plugins/soleur/skills/launch-check/test/{lib.sh,scan.test.sh}` | — | inferred — justification: `launch-check/test/identity.test.sh:19-29` enforces that every non-judged check in `checks.tsv` has both an `ok` and a `gap` across the 6 standard fixtures (`fx_healthy`..`fx_minimal`), so adding `SEC-05` without updating `fx_healthy` and `scan.test.sh` breaks existing CI tests. |
| `plugins/soleur/skills/deploy/references/hetzner-setup.md` | ask 6 | asked |
| `plugins/soleur/skills/deploy/SKILL.md:24` | — | inferred — justification: line 24 carries the sibling `http://203.0.113.10:3000/health` example paired directly with `hetzner-setup.md:66`; keeping both aligned avoids conflicting `http://` vs `https://` health-check docs in the same skill. |
| `plugins/soleur/skills/dspy-ruby/assets/module-template.rb` | ask 7 | asked |
| `plugins/soleur/skills/incident/scripts/redact-engine.py` & `redact-sentinel.test.sh` | asks 8, 12 | asked |
| `plugins/soleur/skills/operator-digest/scripts/digest-scrub.sh:55` | — | inferred — justification: `digest-scrub.sh:55` is the documented cross-redactor peer of `redact-engine.py:104` (`redact-class-parity.test.sh`); syncing the 1-char `[A-Z0-9 -]*` PEM header widening prevents hyphenated ML-KEM/ML-DSA PEM headers from leaking through the digest egress path. |

### Split Assessment

- Subsystems touched: **1** — `plugins/soleur`
- Planned files: **17** (4 created, 13 edited — including 4 existing test files) | Estimated changed lines: **~620**
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: **single PR** — all changes live under `plugins/soleur` and directly implement `#13773` W2.1 within every split threshold.

---

## Acceptance Criteria

- [ ] **AC1 (Budgets, links & reachability):** `bun test plugins/soleur/test/components.test.ts` (including `SKILL_DESCRIPTION_WORD_BUDGET` unchanged at 2584/2605, zero backtick `references/`/`assets/`/`scripts/` refs, zero orphan `references/*.md`), `python3 scripts/lint-skill-body-budget.py --base origin/main` (with `plan/SKILL.md`, `deepen-plan/SKILL.md`, and `review/SKILL.md` each **>= 50 B under ceiling**), `python3 scripts/lint-encryption-posture.py --check-templates`, and `plugin-root-anchoring.test.ts` all pass.
- [ ] **AC2 (Portable preflight Check 12):** `bun test plugins/soleur/test/preflight-pqc-posture.test.ts` passes, verifying `preflight` Check 12 succeeds both in Soleur's monorepo (`python3 scripts/lint-encryption-posture.py --repo-sweep` exits `0`) and in a synthetic external user repo without `scripts/lint-encryption-posture.py` (`pqc-posture-check.py` exits `0` advisory-first on findings, exits `1` under `--strict`/`--strict-all`, exits `2` on invalid input, and does not flag `minVersion: "TLSv1.2"` or protocol SHA-1).
- [ ] **AC3 (Semgrep PQC rules + zero Soleur FPs):** `SEMGREP_REQUIRED=1 bash plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` passes with positive + negative fixture assertions for all 5 new PQC rules, and scanning `apps/web-platform/server/` + `plugins/soleur/lib/` with `semgrep-custom-rules.yaml` produces **0 false-positive findings** from the 5 new PQC rules.
- [ ] **AC4 (ML-KEM / ML-DSA PKCS#8 redaction):** `bash plugins/soleur/skills/incident/test/redact-sentinel.test.sh` and `bash plugins/soleur/test/redact-class-parity.test.sh` pass, proving synthesized ML-KEM-768/1024 and ML-DSA-65/87 PKCS#8 PEM, hyphenated PQ PEM headers, and wrapped headerless DER private keys exit `1`, while synthesized ML-KEM/ML-DSA public SPKI keys exit `0`.
- [ ] **AC5 (User-facing skills & Epic #13780 guardrails):** All `plugins/soleur/skills/launch-check/test/*.test.sh` suites pass with `SEC-05` present and tested; `deploy/references/hetzner-setup.md` uses `https://` (or loopback) health-check URLs and documents hybrid PQ SSH KEX with classical fallback; `dspy-ruby/assets/module-template.rb` uses `Digest::SHA256`; zero changes to `AGENTS.md`, `AGENTS.rules.md`, `knowledge-base/legal/art30-reverification-triggers.yml`, or `gdpr-gate` vendored files; `disclosed_as: "not-publicly-claimed"` preserved everywhere.

---

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Operations, Marketing (carried forward from `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md` `## Domain Assessments` — all 8 domains assessed for Epic `#13780`).

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm + fresh binding rulings (2026-12-15) recorded in `decision-challenges.md`: enforce 3-class PQC triage (no AES-256 churn, hybrid Class B KEX with classical fallback, crypto-agility on Class C); keep portable `preflight` Check 12 advisory-first (`exit 0` default, `--strict` opt-in); implement `launch-check` `SEC-05` as declarative `presence` (`low` severity); anchor Semgrep `SHA1` to cryptographic auth/KDF/signing contexts to avoid false positives on protocol SHA-1.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm: zero public PQC claims before live `production-image` measurement + CLO attestation (`#13779`); `disclosed_as: "not-publicly-claimed"` enforced across all templates and rubrics; `knowledge-base/legal/art30-reverification-triggers.yml` and vendored `goSprinto` files remain untouched.

### Product / Operations / Marketing (CPO / COO / CMO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm: advisory-first portable checks and preserved classical TLS/SSH fallback prevent breaking external Soleur users' apps or legacy webhooks; zero public trust-page or marketing claims in this PR.

### Product/UX Gate

**Tier:** none (zero UI-surface files in `## Files to Create` / `## Files to Edit`; mechanical UI-surface override verified: 0 matches).

---

## Test Scenarios

| # | Scenario | Command | Expected Outcome |
|---|----------|---------|------------------|
| T1 | Skill description budget, backtick ban, reference reachability | `bun test plugins/soleur/test/components.test.ts` | PASS (`totalWords == 2584 <= 2605`, 0 backtick refs, 0 new orphan refs) |
| T2 | Skill body byte ceilings (merge-base anchored) | `python3 scripts/lint-skill-body-budget.py --base origin/main` | PASS (`plan`, `deepen-plan`, `review` each >= 50 B under ceiling) |
| T3 | Encryption posture template schema + Soleur repo sweep | `python3 scripts/lint-encryption-posture.py --check-templates && python3 scripts/lint-encryption-posture.py --repo-sweep` | PASS (2 template blocks OK; repo sweep OK) |
| T4 | Plugin-root CWD anchoring ratchet | `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts` | PASS (zero new ratchet rows) |
| T5 | Portable `preflight` Check 12 validator (unit + mutation + synthetic external repo) | `bun test plugins/soleur/test/preflight-pqc-posture.test.ts` | PASS (clean repo `PASS`, findings `ADVISORY` exit 0, `--strict` exit 1, hybrid TLS 1.2+ fallback clean, mutations red) |
| T6 | Semgrep custom PQC rules (Part 1 policy + Part 2 live Semgrep pos/neg fixtures) | `SEMGREP_REQUIRED=1 bash plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` | PASS (`0 failed, 0 skipped`) |
| T7 | Semgrep PQC zero-FP smoke scan on Soleur production code | `semgrep --config plugins/soleur/skills/review/references/semgrep-custom-rules.yaml --metrics=off --json --disable-version-check apps/web-platform/server plugins/soleur/lib` | 0 hits from `soleur.pqc-*` rules |
| T8 | `launch-check` catalog, identity, scan, wording, render, baseline suites | `for t in identity scan wording render baseline redact-gate safe-walk-parity; do bash plugins/soleur/skills/launch-check/test/${t}.test.sh; done` | All 7 suites PASS with `SEC-05` positive + negative coverage |
| T9 | `incident` redaction engine (ML-KEM-768/1024 + ML-DSA-65/87 PEM/DER pos + SPKI neg) & parity | `bash plugins/soleur/skills/incident/test/redact-sentinel.test.sh && bash plugins/soleur/test/redact-class-parity.test.sh` | PASS (`EXPECTED_MIN` ratcheted up; parity clean) |
| T10 | Workflow fidelity & C4 count parity regression check | `bun test plugins/soleur/test/workflow-fidelity.test.ts && bash plugins/soleur/test/c4-count-parity.test.sh` | PASS |
| T11 | Full CI verification | CI required `test` and `guards-ruleset` checks on pushed head | All green |

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
|------|------------|--------|------------|
| `plan/SKILL.md` (51 B headroom), `deepen-plan/SKILL.md` (55 B headroom), or `review/SKILL.md` (110 B headroom) busts byte ceiling | High without extraction | Blocks CI | Extract detailed rubrics into linked `references/*.md` and actively shrink inline sections so each finishes with >= 400 B headroom (well above the 50 B floor). |
| New `pqc-posture-check.py` invocation in `preflight/SKILL.md` trips `plugin-root-anchoring.test.ts` | Medium | Blocks CI | Keep exact 1 existing `python3 scripts/lint-encryption-posture.py` line (ratchet count=1) and invoke `pqc-posture-check.py` strictly via `"${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/pqc-posture-check.py"`. |
| New Semgrep rules break `#13241` language policy or false-positive on Soleur's `minVersion: "TLSv1.2"`, Git SHA-1, or UUIDv5 SHA-1 | Medium | Breaks `review-scan-gate.sh` | Use regex-only matchers on multi-language rules, keep AST patterns JS/TS-only, context-anchor `SHA1` (CTO ruling Item 3), exclude `\$\{` on `KexAlgorithms`, and verify live on `apps/web-platform/server/` + `plugins/soleur/lib/`. |
| Adding `SEC-05` to `checks.tsv` breaks `identity.test.sh` fixture coverage or `wording.test.sh` banned-word/autolink checks | Medium | Blocks CI | Update `fx_healthy` in `launch-check/test/lib.sh` so `SEC-05` produces both `ok` and `gap`, and verify zero banned words / autolink shapes via `wording.test.sh`. |
| Adding a new pattern class to `redact-engine.py` breaks `redact-class-parity.test.sh` | Low | Blocks CI | Keep existing `pem_private_key` class name, widen header char class to `[A-Z0-9 -]*` in both `redact-engine.py:104` and `digest-scrub.sh:55`, and verify `redact-class-parity.test.sh`. |
| Precedent check (Phase 4.4) | — | — | Checked sibling scripts: `preflight/scripts/founder-check.py` (Python 3 stdlib CLI, exit 0/1/2), `semgrep-custom-rules.yaml` (`soleur.*` regex/AST split), `checks.tsv` (12-column presence rows), `redact-engine.py` (DER `0x30` + `0x02` discriminator). All designs follow existing repo precedents directly. |

---

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. (Verified populated above.)
- Never wrap `references/...`, `assets/...`, or `scripts/...` paths inside backticks in any `SKILL.md` file — `components.test.ts` fails on backtick file references (`/`\`(?:references|assets|scripts)\/[^\`]+\`/g`). Always use markdown links.
- Never modify `description:` frontmatter in any `SKILL.md` file — `SKILL_DESCRIPTION_WORD_BUDGET` has 1 word effective headroom.
- Never paste real PEM private keys in tests — synthesize ASN.1 DER structures programmatically in `redact-sentinel.test.sh` (`cq-test-fixtures-synthesized-only`).
