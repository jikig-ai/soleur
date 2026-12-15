# Tasks — feat(pqc): Upgrade Soleur Skills to Hybrid PQC-by-Default (`#13773`)

Plan: `knowledge-base/project/plans/2026-12-15-feat-pqc-skills-by-default.md`
Branch: `feat-one-shot-13773-pqc-skills`
Issue: `#13773` (Epic `#13780`, Wave 2 item W2.1)

## Phase 1: Design Gate (`plan`, `plan-issue-templates.md`, `deepen-plan`)

- [x] 1.1 Create `plugins/soleur/skills/plan/references/pqc-posture-defaults.md` with ADR-343 3-class PQC triage (Class A >=256-bit symmetric / SHA-256 anti-churn; Class B hybrid PQC KEX `TLS 1.3 + X25519MLKEM768` + OpenSSH `mlkem768x25519-sha256`/`sntrup761x25519-sha512@openssh.com` + `age1pq1...` preserving classical fallback; Class C crypto-agility & archival exception), HNDL horizon check, owned vs. vendor-blocked exception polarity, `disclosed_as: "not-publicly-claimed"` claimability rule, and §2.11 / §4.10 reject conditions.
- [x] 1.2 Extend both `## Encryption Posture` YAML blocks (MORE ~L124, A LOT ~L379) in `plugins/soleur/skills/plan/references/plan-issue-templates.md` with additive ADR-343 fields (`symmetric_key_bits`, `pqc_status`, `min_tls_version`, `pqc_kex`, `pqc_evidence`, `pqc_exception`), preserving top-level keys `at_rest:`, `in_transit:`, `exception:`. Verify with `python3 scripts/lint-encryption-posture.py --check-templates`.
- [x] 1.3 Update `plugins/soleur/skills/plan/SKILL.md` §2.11: broaden detection regex to cover app-layer crypto/TLS/SSH/ledger files; replace verbose inline rubric with markdown links to `[pqc-posture-defaults.md](./references/pqc-posture-defaults.md)` and `[plan-issue-templates.md](./references/plan-issue-templates.md)`; keep file <= 119,500 B (>= 500 B under 120,000 B ceiling) and zero `description:` edits.
- [x] 1.4 Update `plugins/soleur/skills/deepen-plan/SKILL.md` §4.10: sync Step 1 broadened trigger regex with `plan` §2.11; add PQC reject criteria via markdown link to `[pqc-posture-defaults.md](../../plan/references/pqc-posture-defaults.md)`; preserve Steps 1–5 + telemetry line; keep file <= 79,500 B (>= 500 B under 80,000 B ceiling) and zero `description:` edits.

## Phase 2: Portable `preflight` Check 12

- [x] 2.1 Write failing Bun tests in `plugins/soleur/test/preflight-pqc-posture.test.ts` covering clean synthetic external user repo (`PASS`, exit 0), positive findings for every `HIGH`/`MEDIUM` rule (`ADVISORY`, exit 0; `--strict` exit 1 on `HIGH`; `--strict-all` exit 1 on `MEDIUM`), negative fixtures (`minVersion: "TLSv1.2"`, `X25519MLKEM768`, `AES-256-GCM`, Git blob & UUIDv5 `createHash("sha1")`, dynamic `KexAlgorithms=${...}`), exit 2 on invalid args/missing root, symlink escape refusal, and Soleur monorepo branch (`scripts/lint-encryption-posture.py --repo-sweep` exits 0).
- [x] 2.2 Implement `plugins/soleur/skills/preflight/scripts/pqc-posture-check.py` (Python 3 stdlib-only, zero coupling to Soleur ledger/Hetzner, advisory-first default exit 0, `--strict`, `--strict-all`, `--repo-root`, `--files-from`, `--json`).
- [x] 2.3 Update `plugins/soleur/skills/preflight/SKILL.md` Check 12: broaden Step 12.1 diff-scope regex to cover app-layer crypto/TLS/SSH files and `encryption-posture-ledger.json`; branch Step 12.2 on `if [[ -f scripts/lint-encryption-posture.py ]]` (keeping the exact single existing `python3 scripts/lint-encryption-posture.py --repo-sweep` invocation for `plugin-root-skills-ratchet.tsv`) vs `else` running `python3 "${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/pqc-posture-check.py"`; document `ADVISORY` outcome.
- [x] 2.4 Run `bun test plugins/soleur/test/preflight-pqc-posture.test.ts` and `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts`.

## Phase 3: SAST & Review (`semgrep-custom-rules.yaml`, `review/SKILL.md`)

- [x] 3.1 Add 5 PQC/weak-crypto Semgrep rules (`soleur.pqc-legacy-tls-or-tls13-cap`, `soleur.pqc-weak-symmetric-cipher`, `soleur.pqc-weak-crypto-hash`, `soleur.pqc-classical-only-kex`, `soleur.pqc-unversioned-key-wrapping`) to `plugins/soleur/skills/review/references/semgrep-custom-rules.yaml` following `#13241` language/regex policy and CTO ruling Item 3.
- [x] 3.2 Update `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh`: add `"ruby", "rb"` to `ALLOWED_LANGS` and add positive + negative Part 2 fixture tests for all 5 PQC rules, updating `EXPECTED`. Run `SEMGREP_REQUIRED=1 bash plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` and verify 0 false positives on `apps/web-platform/server/` + `plugins/soleur/lib/`.
- [x] 3.3 Create `plugins/soleur/skills/review/references/pqc-review-rubric.md` and tighten `plugins/soleur/skills/review/SKILL.md` line 1240 to link `[pqc-review-rubric.md](./references/pqc-review-rubric.md)` while keeping `review/SKILL.md` <= 475,500 B (>= 421 B under 475,921 B ceiling).

## Phase 4: User-Facing Skills (`launch-check`, `deploy`, `dspy-ruby`, `incident`)

- [x] 4.1 Add `SEC-05` (`security`, `readiness`, `presence`, `low`, `any`, `present`) to `plugins/soleur/skills/launch-check/references/checks.tsv`; update `fx_healthy` in `plugins/soleur/skills/launch-check/test/lib.sh` and add positive/negative `SEC-05` assertions in `plugins/soleur/skills/launch-check/test/scan.test.sh` (ratcheting `finish` floor UP). Run all 7 `launch-check/test/*.test.sh` suites (`identity`, `scan`, `wording`, `render`, `baseline`, `redact-gate`, `safe-walk-parity`).
- [x] 4.2 Update `plugins/soleur/skills/deploy/references/hetzner-setup.md` (and `plugins/soleur/skills/deploy/SKILL.md:24`) to use `https://` (or loopback `http://127.0.0.1:<port>/health`) health-check URLs and document OpenSSH hybrid PQ KEX defaults with classical fallback and `ssh -G` verification.
- [x] 4.3 Replace `Digest::MD5.hexdigest` with `Digest::SHA256.hexdigest` in `plugins/soleur/skills/dspy-ruby/assets/module-template.rb:283`.
- [x] 4.4 Broaden `pem_private_key` regex to `[A-Z0-9 -]*` in `plugins/soleur/skills/incident/scripts/redact-engine.py:104` and `plugins/soleur/skills/operator-digest/scripts/digest-scrub.sh:55`; handle short trailing base64 lines in `redact-engine.py` `_scan_encoded()`; add synthesized ML-KEM-768/1024 and ML-DSA-65/87 positive (PEM, hyphenated PQ header, wrapped headerless DER) + negative (SPKI public key) tests to `plugins/soleur/skills/incident/test/redact-sentinel.test.sh` (ratcheting `EXPECTED_MIN` UP). Run `redact-sentinel.test.sh` and `redact-class-parity.test.sh`.

## Phase 5: Verification & Budgets

- [x] 5.1 Run full affected gate suite:
  - `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/preflight-pqc-posture.test.ts plugins/soleur/test/workflow-fidelity.test.ts`
  - `python3 scripts/lint-skill-body-budget.py --base origin/main`
  - `python3 scripts/lint-encryption-posture.py --check-templates && python3 scripts/lint-encryption-posture.py --repo-sweep`
  - `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts`
  - `SEMGREP_REQUIRED=1 bash plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh`
  - `bash plugins/soleur/skills/incident/test/redact-sentinel.test.sh && bash plugins/soleur/test/redact-class-parity.test.sh`
  - `for t in identity scan wording render baseline redact-gate safe-walk-parity; do bash plugins/soleur/skills/launch-check/test/${t}.test.sh; done`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
- [x] 5.2 Confirm `git diff --name-only origin/main` touches zero forbidden files (`AGENTS.md`, `AGENTS.rules.md`, `knowledge-base/legal/art30-reverification-triggers.yml`, `gdpr-gate` vendored files) and CI required `test` + `guards-ruleset` checks pass on the pushed head.
