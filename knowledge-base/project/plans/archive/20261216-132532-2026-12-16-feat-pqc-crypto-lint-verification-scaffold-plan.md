---
title: "feat(pqc): add portable, advisory-first pqc-crypto-lint guardrail to soleur:verification-scaffold"
type: feat
date: 2026-12-16
slug: feat-pqc-crypto-lint-verification-scaffold
branch: feat-one-shot-13775-pqc-crypto-lint
issue: "#13775"
closes: ["#13775"]
epic: "#13780"
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: aggregate pattern
---

# feat(pqc): add portable, advisory-first pqc-crypto-lint guardrail to soleur:verification-scaffold

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** 6 (Proposed Solution, Technical Approach, Files to Edit, Guard Contract, Acceptance Criteria, Test Scenarios)
**Research & review agents used:** `soleur:engineering:cto` (5 technical rulings), Test & Consumer Impact Analyst, PQC Scanner & Portability Researcher, Deepen Security & Regex Adversarial Reviewer (incl. §4.45 verify-the-negative pass), Deepen Architecture/Portability/Simplicity Reviewer, Deepen Fact-Check/SHA/Attribution Auditor

### Key Improvements
1. **Closed pre-existing-debt install rollback showstopper (`bite_pqc_crypto_lint`):** Moved bite-proof from whole-repo `$WT` (which would exit 71 and roll back installs on any legacy user repo carrying existing PQC debt) to a hermetic `$BITE_DIR/fx-pqc` fixture dir (mirroring `bite_commit_on_main` at `verification-scaffold.sh:494`) with `files=1` anti-vacuity checks.
2. **Closed `--uninstall` empty-`jobs:` workflow bug:** Replaced file-existence `other_ci` check (which false-triggered on leftover `.gitleaks.toml`) with workflow marker inspection (`^[[:space:]]*# verification-scaffold:begin:${og}([[:space:]#]|$)`) plus matched-`end:` verification before `sed` stripping.
3. **Hardened `--staged` git blob scanning against symlinks, submodules, stage-prefix paths, renames, and OOM:** Replaced `--name-only` + `git show :<rel>` with `git -C <root> diff --cached --raw -z --no-renames --relative --diff-filter=ACM` filtering `new_mode in ("100644", "100755")`, checking `git cat-file -s <oid>` before `git cat-file blob <oid>`, and feeding into a single `scan_bytes()` pipeline.
4. **Hardened scanner rules & comment/waiver parsing:** Fixed `openssl enc` double-space bug + case-insensitivity/quotes, restored `HYBRID_KEX_RE` negative lookbehind (`(?<![A-Za-z0-9_!-])`) to block `-mlkem`/`-X25519MLKEM768` negation bypasses, added `.cnf`/C/C++ extensions to `SCANNABLE_EXTS`, added Python `ssl.PROTOCOL_TLSv1_2` / `TLSv1_2_method` / Ruby `:TLSv1_2` to `tls13-cap`, and replaced regex comment stripping with a linear `O(n)` quote-aware `_split_code_and_comment()` parser + `KNOWN_RULE_IDS` waiver validation.
5. **Verified exact tool commands, SHAs, and `plugin-root-anchoring` traps live:** Corrected `plugin-root-anchoring.test.ts` runner to Vitest (`cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts`, 48/48 pass), documented `R2` form-`(d)` ban on backticked `python3 scripts/...` in `SKILL.md`/`guardrail-audit.md`, verified `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (40-char SHA, 109 repo workflows), and confirmed `c4-model-freshness.test.sh` passes 4/4 locally with cached `likec4@1.60.0`.

### New Considerations Discovered
- `manifest.test.sh` Check #4 (`curl|wget|https?://`) and Check #5 (`realpath`, `bc `, `timeout <N>`) apply to `.py.template` files and have no word boundaries (and Check #4a/#5b scan `#` comments too) — identifiers like `curline`, `root_realpath`, or docstrings with `https://` / `timeout 30` would fail CI.
- `verification-scaffold.sh:116` (`--list`) uses `%-14s` while `pqc-crypto-lint` is 15 chars — widen to `%-16s` for alignment.

## Overview

Add a fifth portable, zero-coupling, offline, **advisory-first** guardrail (`pqc-crypto-lint`) to `soleur:verification-scaffold` (`plugins/soleur/skills/verification-scaffold/`). This closes Wave 2.3 (`#13775`) of Post-Quantum Cryptography Epic `#13780` under ADR-343 §4 and ADR-295, giving external Soleur user repositories deterministic CI and local (`--staged`) protection against post-quantum cryptography (PQC) regressions and legacy cryptographic defaults — without coupling to Soleur's internal encryption-posture ledger, without breaking legacy integrations or Node 20/22 LTS runtimes, and without making any public PQC claims (`disclosed_as: "not-publicly-claimed"`).

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Problem Statement

`plugins/soleur/skills/verification-scaffold/` currently scaffolds four generic guards (`secret-scan`, `commit-on-main`, `block-stash`, `orphan-test`) into external user repositories and explicitly classifies Soleur's internal `scripts/lint-encryption-posture.py` as `soleur-coupled` (`references/guardrail-audit.md:115`) because it binds to `scripts/encryption-posture-ledger.json` and Soleur's Hetzner/Cloudflare/Supabase infrastructure.

While Wave 2.1 (`#13773`, PR `#14211`) added portable `pqc-posture-check.py` to `soleur:preflight` Check 12, external Soleur users still lack a scaffoldable CI/pre-commit guardrail inside `soleur:verification-scaffold` that runs automatically on pull requests and staged commits to catch high-signal PQC and legacy-crypto regressions:

1. Hardcoded classical-only TLS curves/groups (`ecdhCurve`, `ssl_ecdh_curve`, `SSL_CTX_set1_groups_list`, `CurvePreferences`, `ecdh_curves`, `ssl-default-bind-curves`, `Groups =`) or TLS protocol downgrades/caps (`maxVersion: "TLSv1.2"`, `ssl_protocols TLSv1.2;`, `PROTOCOL_TLSv1_2`, `TLSv1.0`, `TLSv1.1`).
2. Hardcoded classical-only OpenSSH `KexAlgorithms` excluding hybrid PQ groups (`mlkem768x25519-sha256`, `sntrup761x25519-sha512@openssh.com`) or explicitly stripping them via `-`.
3. Weak symmetric ciphers (`AES-128`, `DES`, `3DES`, `RC4`) or cryptographic `MD5` / `SHA-1` in auth/KDF/signing paths (while sparing Grover-safe Class A `AES-256-GCM`, `ChaCha20-Poly1305`, `SHA-256`, non-security `createHash("sha1")`, and `hashlib.md5(..., usedforsecurity=False)`).
4. Classical-only long-lived asymmetric key wrapping (`age1...` X25519 recipients without co-located `age1pq1...` hybrid PQ recipient, and unversioned RSA-OAEP / X25519 key wrapping without a nearby envelope-version field).

Additionally, inspecting `plugins/soleur/skills/verification-scaffold/scripts/verification-scaffold.sh` revealed four hardcoded 4-guard assumptions that would break when adding a fifth `v1` CI guard: `render_workflow` (`:368-382`), `prove_bite` executable mirroring (`:415`), `emit_doc` (`:567-596`), and `--uninstall` shared-workflow `other_ci` preservation (`:615`, which currently hardcodes only `orphan-test-check.sh` and `secret-scan.sh`).

## Proposed Solution

1. **Emit a single self-contained Python 3.9+ stdlib guard script (`scripts/verification/pqc-crypto-lint.py`)** from `plugins/soleur/skills/verification-scaffold/references/guards/pqc-crypto-lint.py.template`, registered in `references/guards.tsv` as a `tier=v1`, `surfaces=ci`, `default_mode=advisory`, `deps=python3` guard with `source_files=plugins/soleur/skills/preflight/scripts/pqc-posture-check.py`.
2. **Add the `pqc-crypto-lint` CI job block** (`# verification-scaffold:begin:pqc-crypto-lint` … `# verification-scaffold:end:pqc-crypto-lint`) to `references/guards/verification-gates.yml.template`, invoking `python3 scripts/verification/pqc-crypto-lint.py --strict` under `continue-on-error: @CI_CONTINUE_ON_ERROR@` so flipping `continue-on-error: false` remains the single one-line CI promotion switch documented in `VERIFICATION.md`.
3. **Stamp `DEFAULT_MODE = "@MODE@"` into the emitted script** with mutually exclusive `--mode advisory|enforce` / `--strict`, mutually exclusive `--staged` (scanning staged regular-file git blobs via `git diff --cached --raw -z --no-renames --relative --diff-filter=ACM` + `git cat-file -s` / `blob <oid>`) / `--files-from`, `--repo-root`, `--max-file-bytes`, and `--json`:
   - In `advisory` mode (default): prints clear `[ADVISORY]` findings + Node 20/22 LTS-safe hybrid-first remediation guidance and exits `0` so legacy integrations are never blocked.
   - In `enforce` mode (or with `--strict`): prints `[FAIL]` findings + remediation and exits `1`.
   - On operational/usage errors (missing `--repo-root`, unreadable `--files-from`, invalid args, missing `git` or non-repo under `--staged`): fails loudly with exit `2`.
4. **Generalize `scripts/verification-scaffold.sh`** (`emit_guard`, portable POSIX `awk` `render_workflow`, exec-bit preservation in `prove_bite`, hermetic `$BITE_DIR/fx-pqc` `bite_pqc_crypto_lint` with loud-SKIP if `python3` is absent, `emit_doc`, `--list` column width `%-16s`, and marker-based `other_ci` + matched-`end:` check in `--uninstall`).
5. **Co-update documentation, `launch-check`, and C4 model**:
   - Update `plugins/soleur/skills/verification-scaffold/references/guardrail-audit.md` (`## The v1 set (and why)` + top provenance note, keeping `scripts/lint-encryption-posture.py` as `soleur-coupled`, and adding zero `${CLAUDE_PLUGIN_ROOT}` or backticked `python3 scripts/...` tokens).
   - Update `plugins/soleur/skills/verification-scaffold/SKILL.md` body table & requirements (keeping YAML `description:` byte-identical to preserve 100% of `SKILL_DESCRIPTION_WORD_BUDGET` headroom, using runner-less markdown links `[scripts/verification/pqc-crypto-lint.py](../references/guards/pqc-crypto-lint.py.template)` per `components.test.ts:242` and `plugin-root-anchoring.test.ts` `R2` form `(d)`).
   - Update `plugins/soleur/skills/verification-scaffold/references/verification-readme.template` to document `python3` requirement, `--staged` local usage (`python3 scripts/verification/pqc-crypto-lint.py --staged`), and CI `--strict` + `continue-on-error` promotion.
   - Add `pqc-crypto-lint	security	medium` to `plugins/soleur/skills/launch-check/references/baseline-domains.tsv` so `launch-check` classifies derived `BASE-pqc-crypto-lint` under `security` instead of defaulting to `tech-debt`.
   - Update `knowledge-base/engineering/architecture/diagrams/model.c4:384` and regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.
6. **Ship full offline bite-proof, manifest, generator, and Bun unit/mutation/ReDoS test coverage**:
   - Update `generator.test.sh` (`continue-on-error` count `2 -> 3`, artifact assertions, pre-existing legacy crypto debt install pass test, shared-workflow `--uninstall` with `pqc-crypto-lint` present + leftover `.gitleaks.toml` uninstall test) and `bite-proof.test.sh` (add `pqc-crypto-lint` to internal bite check with `python3`-absent SKIP parity + consumer pass → fail → pass re-drive).
   - Add `plugins/soleur/test/pqc-crypto-lint.test.ts` (Bun suite exercising all 10 rule IDs / 11 `Rule` entries across 4 footgun classes, ReDoS microbenchmarks, multi-call masking, 2-level nested parens + paren-depth multi-line `usedforsecurity=False`, `age1` vs `age1pq1` ±3 physical-line exemption, quote-aware comment splitting & fail-closed inline waiver validation, `--staged` blob/symlink/oversized scanning, symlink/traversal confinement, `PREFILTER_LITERALS` completeness, `manifest.test.sh` hygiene invariants, and Guard Contract mutation matrix).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — no files under `apps/web-platform/` are modified by this plan)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified live via `gh`:**
  - `#13775` is `OPEN` (labels: `domain/engineering`, `priority/p2-medium`, `type/feature`, `type/security`, milestone: `Phase 4: Validate + Scale`).
  - Blocker `#13767` (Wave 0 PQC ADR-343 + ledger) is `CLOSED` by merged PR `#13766`.
  - Epic `#13780` is `OPEN`; sibling Wave 2.1 (`#13773`, PR `#14211`) and Wave 2.2 (`#13774`, PR `#14244`) are `MERGED`.
  - Collision pre-check (`bash plugins/soleur/scripts/collision-precheck.sh 13775`): matched only our own draft PR `#14258` (`headRefName: feat-one-shot-13775-pqc-crypto-lint`, `isDraft: true`); zero foreign collisions.
- **ADR corpus checked:**
  - `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md:60-64`) explicitly mandates that `verification-scaffold`'s `pqc-crypto-lint` inspect generic cryptographic/config signals only, never couple to Soleur's internal ledger, preserve classical fallback, and ship advisory-first.
  - `ADR-295` (`knowledge-base/engineering/architecture/decisions/ADR-295-ship-generic-guardrail-corpus-via-template-emission.md:23-33`) defines `guards.tsv` + template emission + `guardrail-audit.md` + TMPDIR bite-proof contract.
  - `ADR-314` (`knowledge-base/engineering/architecture/decisions/ADR-314-launch-check-baseline-manifest-and-finding-contract.md:21`) establishes that `launch-check` dynamically derives `BASE-<name>` baseline checks from `verification-scaffold/references/guards.tsv` (`tier=v1`).
- **Budget & tool baselines measured live:**
  - `SKILL_DESCRIPTION_WORD_BUDGET = 2605` (`plugins/soleur/test/components.test.ts:22`); current model-visible total = `2583` words across `106` model-visible skills (`22` words headroom, `2` words effective headroom above `compound-promote`'s 20-word dry-render offer). Leaving `verification-scaffold/SKILL.md:3` `description:` byte-identical keeps delta = `0`.
  - `plugins/soleur/skills/verification-scaffold/SKILL.md` is `4,562` bytes and is not in `plugins/soleur/test/skill-body-budget.json`'s 10 lifecycle skills; we still keep the body concise.
  - `plugins/soleur/test/fixture-relative-assert.baseline.txt:455` pins `verification-scaffold.sh` at `29` sites (exact equality).
  - Local toolchain verified: `python3 3.15.3` (enforce Python 3.9+ syntax manually), `bun 1.4.5`, `actionlint 1.7.7`, `gitleaks 8.30.1`, `node v26.15.0`, `jq 1.8.2`, `vitest 4.1.12`, and cached `likec4@1.60.0` (`c4-model-freshness.test.sh` passed 4/4 live).
  - SHA pin verified: `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1` is an exact 40-char lowercase hex SHA at `verification-gates.yml.template:25,46` and active across 109 `.github/workflows/` files (237 occurrences).

### Mechanism Minimality Gate (Phase 0.6b)

- **Property List:**
  - **P1:** External Soleur users can install (`--all` or `--guards pqc-crypto-lint`), inspect (`--list`, `--dry-run`), and cleanly uninstall (`--uninstall pqc-crypto-lint`) a portable, zero-coupling, offline, advisory-first `pqc-crypto-lint` guard via `soleur:verification-scaffold` without disturbing sibling guards, pre-existing legacy crypto debt, or shared workflows.
  - **P2:** The emitted scanner deterministically detects all 4 high-signal PQC footgun classes (classical TLS curves/groups & TLS 1.2 cap / 1.0–1.1; classical SSH `KexAlgorithms` & `-` PQ strip; weak symmetric AES-128/DES/3DES/RC4 & crypto MD5/SHA-1 auth/KDF/signing; classical `age1...` recipients without PQ hybrid & unversioned RSA-OAEP/X25519 key wrapping) in linear time (ReDoS-safe) with zero network egress, zero Soleur couplings, and zero false positives on hybrid/compatible fallbacks.
  - **P3:** Advisory-first posture emits clear, Node 20/22 LTS-safe hybrid-first remediation guidance without breaking legacy integrations, supports fail-closed inline waivers (`pqc-crypto-lint:allow <reason>`), and promotes to enforcement via a one-line flip (`continue-on-error: false` in CI; `DEFAULT_MODE = "enforce"` or `--strict` locally).
  - **P4:** Detached-worktree TMPDIR bite-proof (`pass -> fail -> pass`) proves the emitted guard detects injected PQC footguns and returns green on clean/reverted trees, while `manifest.test.sh`, `generator.test.sh`, `bite-proof.test.sh`, `launch-check/test/baseline.test.sh`, `components.test.ts`, `plugin-root-anchoring.test.ts`, `harness-parity-tree.test.ts`, `fixture-relative-assert.test.sh`, and `c4-model-freshness.test.sh` all pass.
- **Cut List (mechanisms rejected before design):**
  - *New `AGENTS.md` rule* → P1/P2 → already covered by domain-scoped ADR-140 / ADR-343 (`cq-agents-md-tier-gate`).
  - *New model-visible skill or `SKILL.md` description edit* → P1 → `verification-scaffold` already owns generic guardrails; `SKILL_DESCRIPTION_WORD_BUDGET` headroom is tight.
  - *PreToolUse `.claude/hooks/pqc-crypto-lint.sh` hook* → P1/P3 → ruled out by CTO (Item 1): `surfaces=ci` + `--staged` CLI support covers CI + pre-commit without adding hook latency, `.claude/settings.json` `node`/`jq` dependency, or single-call `git commit -a` blind spots.
  - *`cert-verification-defeated` (`curl -k`, `wget --no-check-certificate`, `sslmode=`)* → P2 → outside `#13775`'s 4 PQC footgun classes and violates `manifest.test.sh:92` Check #4 (`curl|wget|https?://` ban).

### Institutional Learnings Applied (W2.1 & W2.2)

- **From `2026-12-15-pqc-static-scanner-regex-redos-and-portability-traps.md`:**
  1. **Bounded disjoint character classes eliminate ReDoS:** Never nest overlapping `\s+` and `[^\n]{0,200}` or overlapping character classes. Use single `[ \t]` separators, disjoint `[^{}\n]` / `(?:[A-Za-z0-9_-]{1,48}[: \t]){0,6}`, `(?:[ \t]+[^ \t\n;&|]{1,64}){0,12}` for `openssl enc`, and bounded 2-level balanced-paren `_CALL_ARGS`.
  2. **C-level literal prefilter instead of multi-branch `(?i)` regex alternation:** `lower = text.lower(); any(tok in lower for tok in PREFILTER_LITERALS)` is ~15.3x faster on clean files in CPython with 100% arm recall.
  3. **Balanced-paren call matching + `finditer` + per-line `emitted_rule_ids`:** Prevents nested-paren truncation (`hashlib.md5(foo(bar(x)), usedforsecurity=False)`) and prevents an excluded first call on a line from masking a vulnerable second call (`a = hashlib.md5(b"ok", usedforsecurity=False); b = hashlib.md5(b"bad")`).
  4. **Split OpenSSH `KexAlgorithms -...` removal into its own `Rule` without `exclude_match`:** Prevents `KexAlgorithms -mlkem768x25519-sha256,sntrup761x25519-sha512` from matching `HYBRID_KEX_RE` on `,sntrup` and suppressing the finding.
  5. **Never use `.lstrip("./")` on repo-relative paths:** Strip only literal `"./"` prefixes (`while rel.startswith("./"): rel = rel[2:]`), reject empty `Path(rel).parts` (`.` / `./.`) and `".."`, and enforce `Path.resolve(strict=True).relative_to(root_real)` + `is_file()` (never `os.path.realpath`, which trips `manifest.test.sh:104` Check #5!).
  6. **Hybrid PQC compatibility guardrails:** Never tell Node 20/22 LTS users to hardcode `ecdhCurve: "X25519MLKEM768"` without OpenSSL 3.5+ runtime gating; scope `wrapKey` to `RSA-OAEP`/`X25519` so KMS wrappers and symmetric `AES-KW` stay warning-free.
  7. **Test fixture hygiene (`cq-test-fixtures-synthesized-only`):** Synthesize any `AGE-SECRET-KEY-1...` or PEM markers via runtime string concatenation in tests so Gitleaks pre-commit never blocks test commits.
- **From `2026-12-15-pqc-agent-contracts-codeql-comment-stripping-and-fips-ig-ds.md`:**
  1. Never use single-pass regex `.replace(/<!--[\s\S]*?-->/g, "")` in TypeScript test helpers (triggers CodeQL `js/incomplete-multi-character-sanitization`).
  2. Cite `FIPS 140-3 IG D.S` (not `IG C.G`) and distinguish pre-FIPS-203 `sntrup761x25519-sha512@openssh.com` (OpenSSH 9.0–9.8) from NIST FIPS 203 `mlkem768x25519-sha256` (OpenSSH 9.9+/10.0+).
  3. Keep `SKILL.md` frontmatter `description:` byte-identical so harness adapters (`plugins/soleur/cursor/skills/soleur-verification-scaffold/SKILL.md`, etc.) remain zero-drift.

### CTO Technical Rulings (2026-12-16)

All 5 technical forks were ruled by `soleur:engineering:cto` (persisted verbatim in `knowledge-base/project/specs/feat-one-shot-13775-pqc-crypto-lint/decision-challenges.md`):

1. **Surfaces (`surfaces=ci`):** Emit `scripts/verification/pqc-crypto-lint.py` (with `--staged` for local `pre-commit`/`lefthook`) + `pqc-crypto-lint` job in `.github/workflows/verification-gates.yml`; no `.claude/hooks/pqc-crypto-lint.sh`.
2. **Runtime language (Python 3.9+ stdlib):** Emit `scripts/verification/pqc-crypto-lint.py` from `references/guards/pqc-crypto-lint.py.template`, declare `deps: python3` in `guards.tsv`, loud-SKIP in `bite_pqc_crypto_lint` when `python3` is absent on `PATH`, and preserve `+x` for any executable in `prove_bite`.
3. **Mode & exit-code contract:** Stamp `DEFAULT_MODE = "@MODE@"` in the emitted script (exits `0` with `[ADVISORY]` findings in `advisory`, exits `1` in `enforce` or with `--strict`/`--mode enforce`, exits `2` on operational/usage errors); CI invokes `python3 scripts/verification/pqc-crypto-lint.py --strict` under `continue-on-error: @CI_CONTINUE_ON_ERROR@`; `bite_pqc_crypto_lint` proves both `--strict` exit-1 and advisory exit-0 `[ADVISORY]` output.
4. **Rule scope & inline waivers:** Strictly cover Issue `#13775`'s 4 PQC/crypto footgun classes (zero `curl`/`wget`/`https?://` tokens so `manifest.test.sh` Check #4 stays untouched); support same-line and preceding-line comment waivers (`pqc-crypto-lint:allow <reason>` / `pqc-crypto-lint:allow[<rule-id>] <reason>`) requiring `>= 3` non-whitespace chars containing `[A-Za-z0-9]` (fail-closed on reasonless or unknown-rule waivers).
5. **Co-updates:** Update `guardrail-audit.md` provenance + `## The v1 set (and why)` (`source_files: plugins/soleur/skills/preflight/scripts/pqc-posture-check.py`, keeping `scripts/lint-encryption-posture.py` as `soleur-coupled`), add `pqc-crypto-lint	security	medium` to `plugins/soleur/skills/launch-check/references/baseline-domains.tsv`, and update `model.c4:384` + regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.

## Technical Approach

### Architecture

`pqc-crypto-lint` follows ADR-295's template-emission architecture cleanly:

```text
plugins/soleur/skills/verification-scaffold/
├── SKILL.md                                     # +pqc-crypto-lint row in What it emits + python3 note (description unchanged)
├── references/
│   ├── guards.tsv                               # +5th v1 row: pqc-crypto-lint (surfaces=ci, deps=python3)
│   ├── guardrail-audit.md                       # +provenance note & v1 table row (lint-encryption-posture.py stays soleur-coupled)
│   ├── verification-readme.template             # +python3 note, --staged local usage, CI --strict + continue-on-error clarity
│   └── guards/
│       ├── pqc-crypto-lint.py.template          # NEW: self-contained Python 3.9+ stdlib PQC linter (zero Soleur/egress/GNU tokens)
│       └── verification-gates.yml.template      # +verification-scaffold:begin:pqc-crypto-lint ... end:pqc-crypto-lint job
├── scripts/
│   └── verification-scaffold.sh                 # +pqc-crypto-lint emitter/bite/doc + POSIX awk render_workflow & marker-based --uninstall
└── test/
    ├── manifest.test.sh                         # unchanged Checks #1-#7 dynamically validate new template & actionlint workflow
    ├── generator.test.sh                        # continue-on-error count 2->3 + pqc-crypto-lint emit/subset/legacy-debt/uninstall coverage
    └── bite-proof.test.sh                       # +pqc-crypto-lint internal bite assertion + consumer re-drive pass->fail->pass

plugins/soleur/skills/launch-check/references/
└── baseline-domains.tsv                         # +pqc-crypto-lint\tsecurity\tmedium

plugins/soleur/test/
└── pqc-crypto-lint.test.ts                      # NEW: Bun unit + ReDoS + waiver + --staged + mutation suite

knowledge-base/engineering/architecture/diagrams/
├── model.c4                                     # :384 add pqc-crypto-lint to verificationscaffold description
└── model.likec4.json                            # regenerated via bash scripts/regenerate-c4-model.sh
```

### Scannable Files & Quote-Aware Comment Splitting

- **`SCANNABLE_EXTS`:** `.ts`, `.tsx`, `.js`, `.jsx`, `.mjs`, `.cjs`, `.py`, `.rb`, `.go`, `.sh`, `.bash`, `.zsh`, `.tf`, `.tfvars`, `.hcl`, `.sql`, `.yml`, `.yaml`, `.json`, `.toml`, `.conf`, `.cfg`, `.ini`, `.cnf`, `.c`, `.h`, `.cc`, `.cpp`, `.hpp`.
- **`SCANNABLE_NAMES`:** `sshd_config`, `ssh_config`, `Dockerfile`, `Caddyfile`, `.env` (plus `name.startswith(".env.")` and `name.startswith("Dockerfile.")`).
- **`SKIP_DIRS`:** `.cache`, `.git`, `.next`, `.nuxt`, `.pnpm-store`, `.svelte-kit`, `.terraform`, `.tox`, `.turbo`, `.venv`, `.worktrees`, `.yarn`, `__fixtures__`, `__mocks__`, `__pycache__`, `__tests__`, `_site`, `build`, `coverage`, `dist`, `fixtures`, `node_modules`, `out`, `spec`, `target`, `test`, `testdata`, `tests`, `vendor`, `venv`.
- **`SKIP_FILES` & `TEST_FILE_RE`:** Lockfiles + `*.min.(js|mjs|cjs)` + `(?:^|/)(?:[^/]+\.(?:test|spec)\.[^/]+|test_[^/]+\.py|[^/]+_test\.(?:go|rb|py|sh|ts|js)|[^/]+_spec\.rb)$`.
- **Linear `O(n)` quote-aware `_split_code_and_comment(line, is_sql, allow_c_block) -> tuple[str, list[str]]`:**
  - Single-pass character scan tracking `'`, `"`, `` ` `` and `\` escapes.
  - Outside quotes: recognizes `//` (when `i == 0 or line[i-1] != ":"`, preserving unquoted YAML URLs), `#` (when `i == 0 or line[i-1] not in (".", "$")`, preserving JS `this.#priv` and bash `$#`), `/* ... */` (ONLY when `allow_c_block` is true — C-family/JS/TS/Go/HCL/SQL extensions, avoiding globs like `location /*` in nginx/shell/YAML), and `--` (ONLY when `is_sql` is true, avoiding shell `--flag` and JS `i--`).
  - Rule matching, multi-line lookahead, and `require_absent_nearby` windows run strictly over `code_part` (eliminating `/* header */ code` full-line skip bypasses, no-whitespace `//envelopeVersion` / `#age1pq1...` bypasses, and string-literal truncation FPs).
  - Waiver parsing runs strictly over `comments` (preventing string literals `"pqc-crypto-lint:allow fake"` from suppressing findings). A line is a standalone comment iff `code_part.strip() == "" and bool(comments)`.

### Exact Detection Rules (`pqc-crypto-lint.py.template`)

All 10 `rule_id`s (11 `Rule` entries — `classical-ssh-kex` has 2 arms) use bounded disjoint character classes (empirically linear `< 65 ms` on 36–50 KB adversarial inputs in CPython `re`), iterate with `rule.pattern.finditer(code_line)` + per-line `emitted_rule_ids` deduplication, and contain **zero** `SOLEUR_`, `knowledge-base/`, `plugins/soleur`, `curl`, `wget`, `http://`, `https://`, `realpath`, `bc `, `sed -i`, `readlink -f`, `stat -c`, `date -d`, `/usr/bin/time`, `mapfile`, or unguarded `timeout <N>` tokens (`manifest.test.sh` Checks #4 & #5):

```python
_CALL_ARGS = r"(?:[^()\n]|\((?:[^()\n]|\([^()\n]{0,80}\)){0,40}\)){0,200}"
HYBRID_KEX_RE = re.compile(
    r"(?i)(?:(?<![A-Za-z0-9_!-])[A-Za-z0-9_]{0,16}(?:ml-?kem|kyber|sntrup)"
    r"|(?<![A-Za-z0-9_!-])(?:x25519|p-?256|p-?384|secp256r1|secp384r1)-ml-?kem"
    r"|\$\{|\$[A-Z_][A-Z0-9_]*"
    r"|(?<![A-Za-z0-9_-])(?:auto|default)(?![A-Za-z0-9_-]))"
)
```
*(Notice the `(?<![A-Za-z0-9_!-])` negative lookbehind on hybrid tokens: `KexAlgorithms curve25519-sha256,-mlkem768x25519-sha256` and `ecdhCurve: "X25519:-X25519MLKEM768"` do NOT match `HYBRID_KEX_RE` and remain flagged!)*

| # | `rule_id` | Severity | Footgun Class | Target Surfaces & Patterns | Exclusions / Nearby Guards |
|---|---|---|---|---|---|
| 1 | `legacy-tls` | `HIGH` | Class 1 (TLS) | `minVersion\|maxVersion\|min_version\|max_version\|MinProtocol\|MaxProtocol\|secureProtocol\|ssl_protocols\|ssl-min-ver\|ssl-max-ver\|TLSVersion\|tls_(?:min\|max)imum_protocol_version` + `TLSv1(?:\.0\|\.1)?(?![.\\0-9_])\|TLSv1_[01]\b\|TLSv1(?:_1)?(?:_(?:client\|server))?_method\b`, standalone `\bPROTOCOL_TLSv1(?:_[01])?\b`, `\btls\.VersionTLS1[01]\b`, standalone `\bTLS1(?:_1)?_VERSION\b` | None (TLS 1.0/1.1 is unconditionally legacy) |
| 2 | `tls13-cap` | `MEDIUM` | Class 1 (TLS) | Arm A: `maxVersion: "TLSv1.2"`, `MaxVersion: tls.VersionTLS12`, `maximum_version = (ssl.)?TLSVersion.TLSv1_2`, `MaxProtocol = TLSv1.2`, `ssl-max-ver TLSv1.2`, `\bno-tlsv13\b`, `tls_maximum_protocol_version: TLSv1_2`, `SSL_(CTX_)?set_max_proto_version(...TLS1_2_VERSION)`, `max_version = (OpenSSL::SSL::)?TLS1_2_VERSION`, `\bPROTOCOL_TLSv1_2\b`, `\bTLSv1_2(?:_(?:client\|server))?_method\b`, `\bssl_version\s*=\s*(?::TLSv1_2\b\|['"]TLSv1_2['"])`. Arm B: nginx `\bssl_protocols[ \t](../?:[^\n;#]{0,60}[ \t])?TLSv1\.2\b[^\n;#]{0,60}` | Arm B `exclude_match=r"TLSv1\.3\b"`. `minVersion: "TLSv1.2"` / `minimum_version = TLSVersion.TLSv1_2` never match. |
| 3 | `classical-tls-kex` | `MEDIUM` | Class 1 (TLS) | Node `ecdhCurve`, nginx `ssl_ecdh_curve`, OpenSSL `SSL_(CTX_)?set1_(groups\|curves)_list`, `openssl.cnf` `Groups = <classical-curve>`, Python `set_ecdh_curve`, Ruby `ecdh_curves=`, Envoy `ecdh_curves` (inline + YAML block list up to 8 lines, terminating immediately on `cur_indent < base_indent` or sibling key `cur_indent == base_indent and not stripped.startswith("-")`, supporting both indented and flush `- ` items), Go `CurvePreferences` (single-line non-empty + multi-line block up to 8 lines stopping at first `}` with >=1 non-empty item), HAProxy `ssl-default-(bind\|server)-curves` and inline `curves <classical-curve>` (explicit classical curve token anchor prevents FPs on IAM/charting `groups`/`curves`) | `exclude_match=HYBRID_KEX_RE`. Empty `[]tls.CurveID{}` / `ecdh_curves: []` spared. Comments stripped before block evaluation. |
| 4 | `classical-ssh-kex` | `MEDIUM` | Class 2 (SSH) | Arm A (positive list, `(?i)`): `(?i:\bKexAlgorithms)[ \t=]{1,8}['"]?(?:curve25519-sha256[a-zA-Z0-9@.,_${}-]{0,256}\|(?:ecdh-sha2-\|diffie-hellman-)[a-zA-Z0-9@.,_${}-]{1,256})`. Arm B (explicit PQ strip, separate `Rule`, NO `exclude_match`): `(?i:\bKexAlgorithms[ \t=]{1,8}['"]?-[a-zA-Z0-9@.,_*-]{0,256}(?:ml-?kem\|kyber\|sntrup))` | Arm A `exclude_match=HYBRID_KEX_RE`. `+` (append) and `^` (prepend) do not match either arm. |
| 5 | `broken-symmetric-cipher` | `HIGH` | Class 3 (Sym) | Node `create(Cipher\|Decipher)iv` (`des\|des3\|3des\|rc4`), Go `(des\|rc4).NewCipher(`, PyCryptodome `(DES\|DES3\|ARC4).new(`, Python `algorithms.(TripleDES\|ARC4)(`, Ruby `OpenSSL::Cipher` (`des3?\|3des\|rc4` / `::DES\|::RC4`), `(?i:\bopenssl[ \t]+enc\b(?:[ \t]+[^ \t\n;&\|]{1,64}){0,12}[ \t]+['"]?-(?:des(?:3\|-[a-z0-9-]+)?\|rc4(?:-[a-z0-9-]+)?)\b)` | None (broken ciphers; remedy notes preserving legacy decrypt paths during migration) |
| 6 | `weak-symmetric-128` | `MEDIUM` | Class 3 (Sym) | Node `create(Cipher\|Decipher)iv` (`aes-?128(?:-[a-z0-9-]+)?`), `(?i:\bopenssl[ \t]+enc\b(?:[ \t]+[^ \t\n;&\|]{1,64}){0,12}[ \t]+['"]?-(?:aes-128-[a-z0-9-]+\|aes128)\b)`, Python `algorithms.AES128(`, Ruby `OpenSSL::Cipher` (`aes-128-*` / `::AES128`), WebCrypto `{...name: 'AES-(GCM\|CBC\|CTR\|KW)' ... length: 128}` (both key orders using `[^{}\n]`) | Never matches `AES-256-*` or `ChaCha20-Poly1305` (Class A anti-churn) |
| 7 | `crypto-md5` | `HIGH` | Class 3 (Hash) | Node `create(Hash\|Hmac)('md5')`, `(?:pbkdf2(?:Sync\|_hmac)?\|hkdf(?:Sync)?)` + `_CALL_ARGS` + `'md5'`, `createSign('(RSA-)?md5')`, Python `hashlib.md5(` / `hashlib.new('md5'` + `_CALL_ARGS`, `hmac.new(` + `_CALL_ARGS` + `md5`, Go `'crypto/md5'`, Ruby `Digest::MD5` | `exclude_match=r"usedforsecurity\s*=\s*False"` with 2-level balanced `_CALL_ARGS` + paren-depth-bounded 4-line forward slice (stops at exact matching `)` where paren depth returns to `0`, over `code_lines` only) when `hashlib.md5(`/`hashlib.new('md5'` has unclosed `(` at EOL |
| 8 | `crypto-sha1-auth` | `MEDIUM` | Class 3 (Hash) | `createHmac('sha-?1')`, `(?:pbkdf2(?:Sync\|_hmac)?\|hkdf(?:Sync)?)` + `_CALL_ARGS` + `'sha-?1'`, `createSign('(RSA-)?sha-?1')`, `hmac.new(` + `_CALL_ARGS` + `sha1`, `OpenSSL::HMAC.(digest\|hexdigest)` with `sha-?1`, WebCrypto `HMAC\|PBKDF2\|HKDF\|RSASSA-PKCS1-v1_5\|RSA-PSS\|ECDSA` + `hash: 'SHA-1'` | Intentionally spares non-security `createHash("sha1")`, `hashlib.sha1(...)`, and `subtle.digest("SHA-1", ...)` |
| 9 | `classical-age-recipient` | `MEDIUM` | Class 4 (Asym) | `(?<![A-Za-z0-9_-])(?:age1[02-9ac-hj-np-z]{58}\|AGE1[02-9AC-HJ-NP-Z]{58})(?![A-Za-z0-9_-])` (exact 62-char Bech32 classical X25519 recipient; mathematically disjoint from 1959-char `age1pq1...`) | `require_absent_nearby=AGE_PQ_NEARBY_RE` (`(?i)(?<![A-Za-z0-9_-])age1pq1[02-9ac-hj-np-z]{16,}`) over `code_lines[max(0, idx-3):min(n, idx+4)]` (±3 physical lines, comments stripped) |
| 10 | `unversioned-key-wrap` | `MEDIUM` | Class 4 (Asym) | `\bpublicEncrypt\s*\(`, `\bwrapKey\s*\(` + `_CALL_ARGS` + `['"](../?:RSA-OAEP\|X25519)['"]`, `\bRSA-OAEP\b`, `\bpadding\.OAEP\s*\(`, `\brsa\.EncryptOAEP\s*\(`, `\bdiffieHellman\s*\(`, `\bderive(?:Bits\|Key)\s*\(` + `_CALL_ARGS` + `X25519` | `require_absent_nearby=ENVELOPE_VERSION_RE` (`envelope\|envelope_version\|envelopeVersion\|algid\|alg_id\|key_version\|wrap_version\|format_version`) over `code_lines[max(0, idx-3):min(n, idx+4)]` (±3 physical lines, comments stripped); spares `kmsClient.wrapKey(dek)` and symmetric `AES-KW` |

**`PREFILTER_LITERALS` Completeness:** Include every lowercase literal required by all 11 rule arms (`tlsv1`, `versiontls1`, `tls1_version`, `tls1_1_version`, `tls1_2_version`, `no-tlsv13`, `ecdhcurve`, `ssl_ecdh_curve`, `set1_groups_list`, `set1_curves_list`, `set_ecdh_curve`, `ecdh_curves`, `curvepreferences`, `ssl-default-bind-curves`, `ssl-default-server-curves`, `x25519`, `x448`, `p-256`, `p-384`, `p-521`, `prime256v1`, `secp256r1`, `secp384r1`, `secp521r1`, `kexalgorithms`, `createcipheriv`, `createdecipheriv`, `newcipher`, `des.new`, `des3.new`, `arc4.new`, `algorithms.tripledes`, `algorithms.arc4`, `algorithms.aes128`, `openssl::cipher`, `openssl::hmac`, `openssl `, `openssl\t`, `aes-gcm`, `aes-cbc`, `aes-ctr`, `aes-kw`, `createhash`, `createhmac`, `pbkdf2`, `hkdf`, `createsign`, `hashlib.md5`, `hashlib.new`, `hmac.new`, `crypto/md5`, `digest::md5`, `sha-1`, `age1`, `publicencrypt`, `wrapkey`, `rsa-oaep`, `diffiehellman`, `derivebits`, `derivekey`, `padding.oaep`, `encryptoaep`, plus compound `("hash" in lower and "sha1" in lower)`). Verify 100% arm recall in `pqc-crypto-lint.test.ts`.

**Hybrid-First Remediation Strings (zero URLs / zero unguarded `X25519MLKEM768`):**
- `classical-tls-kex`: *"Omit ecdhCurve/groups or use 'auto' so OpenSSL 3.5+/Node 24+ negotiates X25519MLKEM768 without crashing Node 20/22 LTS (hardcoding X25519MLKEM768 requires OpenSSL 3.5+ runtime gating and preserving classical fallback)."*
- `classical-ssh-kex`: *"Prefer hybrid OpenSSH KEX (mlkem768x25519-sha256 on OpenSSH 9.9+, or sntrup761x25519-sha512@openssh.com on OpenSSH 9.0-9.8) while keeping classical curve25519-sha256 fallback; do not strip PQ algorithms with '-'."*
- `classical-age-recipient`: *"Migrate long-lived age encryption recipients to hybrid PQ age1pq1... (age v1.3+ ML-KEM-768+X25519); remove classical age1... recipients once all decryptors support age1pq1 so HNDL exposure closes."*
- `unversioned-key-wrap`: *"Wrap asymmetric key-encapsulation output in a versioned envelope (magic + version + algorithm ID) so ML-KEM hybrid migration is non-breaking."*

### Inline Waiver Contract (Fail-Closed)

- Parsed strictly from comments extracted by `_split_code_and_comment()` using:
  `(?<![A-Za-z0-9_-])pqc-crypto-lint:allow(?:\[([^\]]*)\])?(?:[ \t]+(.*))?$`
- Validation:
  1. If brackets are present, `<rule_id>` must be non-empty and in `KNOWN_RULE_IDS = frozenset(r.rule_id for r in RULES)`; unknown or empty brackets emit stderr `WARN: unknown rule_id in pqc-crypto-lint:allow at <path>:<line>` and waive nothing.
  2. Strip trailing `*/` and whitespace from `<reason>`; valid ONLY if `len(reason) >= 3` and it contains at least one `[A-Za-z0-9]` character. Bare/reasonless waivers emit stderr `WARN: ignoring reasonless pqc-crypto-lint:allow at <path>:<line>` and waive nothing.
- Scope: applies to the same line (inline/trailing comment) OR the immediately preceding standalone comment line (`idx - 1` when `code_lines[idx - 1].strip() == "" and bool(comment_lists[idx - 1])`). A blank line or code+comment line at `idx - 1` cleanly terminates scope.

### CLI, `--staged` Blob Scanning, and Exit Codes

- `DEFAULT_MODE = "@MODE@"` (stamped by `emit_tpl` to `"advisory"` or `"enforce"` — keep `@MODE@` strictly to this single assignment line, never in docstrings/comments).
- CLI flags:
  - `--repo-root <dir>` (default `.`)
  - Mutually exclusive target source: `--staged` OR `--files-from <path>` (default: full-tree `os.walk` with `followlinks=False`)
  - Mutually exclusive mode override: `--mode advisory|enforce` OR `--strict` (alias for `--mode enforce`)
  - `--max-file-bytes <int>` (default 1 MiB)
  - `--json`
- **Hardened `--staged` implementation:**
  1. Verify inside git work tree via `git -C <root_real> rev-parse --is-inside-work-tree` (missing `git` or non-zero -> exit `2`).
  2. Enumerate staged entries via `git -C <root_real> diff --cached --raw -z --no-renames --relative --diff-filter=ACM` (works cleanly on unborn HEAD, prevents 2-path rename records, confines to `--repo-root` when subdir).
  3. Parse NUL-delimited pairs (`:<old_mode> <new_mode> <old_sha> <new_sha> <status>\0<path>\0`). Keep ONLY regular file modes `new_mode in ("100644", "100755")` (automatically skipping `120000` symlinks, `160000` submodules, and `000000` unmerged entries).
  4. Do NOT `.strip()` `-z` paths (preserves filenames with leading/trailing spaces). Filter with `_is_scannable_rel(rel)` BEFORE spawning `git cat-file`. Enforce `DEFAULT_MAX_FILES` and `DEFAULT_MAX_TOTAL_BYTES`.
  5. Check blob size via `git -C <root_real> cat-file -s <new_sha>` first: skip `size == 0`; if `size > max_file_bytes`, increment `skipped_oversized` and skip without loading bytes into RAM. Otherwise read `git -C <root_real> cat-file blob <new_sha>` and pass `(rel, raw)` into the shared `scan_bytes()` helper (which checks `b"\x00" in raw[:4096]` for binary skip, decodes UTF-8 with `errors="replace"`, and runs `scan_text()`).
- Exit codes: `0` (`PASS` or `ADVISORY`), `1` (`FAIL` in `enforce`/`--strict`), `2` (operational/usage error).
- Stdout summary line:
  `PQC_CRYPTO_LINT mode=<advisory|enforce> verdict=<PASS|ADVISORY|FAIL> files=<N> high=<H> medium=<M> skipped_oversized=<S> truncated=<true|false>`
  followed by one line per finding: `<path>:<line> [<SEVERITY>] <rule_id>: <remedy>`.

### `verification-scaffold.sh` Generalizations

1. **`--list` alignment (`scripts/verification-scaffold.sh:116`):** Widen `%-14s` → `%-16s` so 15-char `pqc-crypto-lint` aligns cleanly.
2. **`emit_guard()` (`scripts/verification-scaffold.sh:243-267`):** Add `pqc-crypto-lint)` calling `emit_tpl "guards/pqc-crypto-lint.py.template" "scripts/verification/pqc-crypto-lint.py" 0755`.
3. **`render_workflow()` (`scripts/verification-scaffold.sh:368-382`):** Portable POSIX `awk` (BSD One True Awk + GNU `gawk` safe, anchored to `^[ \t]*# verification-scaffold:begin:` so header line 7 never triggers, inlined `gsub(/@CI_CONTINUE_ON_ERROR@/, cie)`, fail-closed `END { if (skip) exit 1 }`):
   ```bash
   render_workflow() {
     local tpl="$REF_DIR/guards/verification-gates.yml.template" out="$1"
     awk -v selected=" $GUARDS " -v cie="$CI_CONTINUE_ON_ERROR" '
       /^[ \t]*# verification-scaffold:begin:/ {
         if (skip) next
         name = $0
         sub(/^[ \t]*# verification-scaffold:begin:/, "", name)
         sub(/[ \t#].*$/, "", name)
         if (name == "" || index(selected, " " name " ") == 0) {
           skip = 1; skip_guard = name; next
         }
       }
       /^[ \t]*# verification-scaffold:end:/ {
         name = $0
         sub(/^[ \t]*# verification-scaffold:end:/, "", name)
         sub(/[ \t#].*$/, "", name)
         if (skip) {
           if (name == skip_guard) { skip = 0; skip_guard = "" }
           next
         }
       }
       !skip { gsub(/@CI_CONTINUE_ON_ERROR@/, cie); print }
       END { if (skip) exit 1 }
     ' "$tpl" > "$out"
     record_emit "$out"
   }
   ```
4. **`prove_bite()` exec-bit mirroring (`scripts/verification-scaffold.sh:412-416`):** Replace `[[ "$f" == *.sh ]] && chmod +x "$WT/$rel"` with `if [[ -f "$f" ]]; then cp "$f" "$WT/$rel"; if [[ -x "$f" ]]; then chmod +x "$WT/$rel"; fi; fi`.
5. **`bite_pqc_crypto_lint()` (`scripts/verification-scaffold.sh:418-425` + new function):**
   - Loud-SKIP if `! command -v python3 >/dev/null 2>&1` (matching `bite_secret_scan`'s `gitleaks` pattern).
   - Run the actually emitted `$WT/scripts/verification/pqc-crypto-lint.py` against a **hermetic scratch dir `local fx="$BITE_DIR/fx-pqc"`** (exact precedent: `bite_commit_on_main` at `verification-scaffold.sh:494`) so pre-existing legacy crypto in a user's repo NEVER triggers exit 71 rollback:
     - **Pass arm (exit 71):** create `$fx/app.js` with `const tlsOpts = { minVersion: "TLSv1.2", ecdhCurve: "auto" };`, run `python3 -I "$check" --repo-root "$fx" --strict`, assert `rc=0` AND `files=1` (anti-vacuity).
     - **Fail arm (exit 72):** create `$fx/scratch-pqc-bite.js` with `const tlsOpts = { maxVersion: "TLSv1.2" };`, run `--strict` -> assert `rc=1`, `scratch-pqc-bite.js`, `tls13-cap`; run default stamped mode -> assert `rc=0` + `verdict=ADVISORY` + `scratch-pqc-bite.js` in `advisory` mode (or `rc=1` + `verdict=FAIL` in `enforce` mode).
     - **Revert pass arm (exit 73):** `rm -f -- "$fx/scratch-pqc-bite.js"`, re-run `--strict`, assert `rc=0` AND `files=1`.
     - Print `say "bite-proof pqc-crypto-lint: pass -> fail($MODE) -> pass"`.
   - Re-run `bash plugins/soleur/test/fixture-relative-assert.test.sh` after editing `verification-scaffold.sh` and update `plugins/soleur/test/fixture-relative-assert.baseline.txt` ONLY if `verification-scaffold.sh`'s P1b site count shifts from `29`.
6. **`emit_doc()` (`scripts/verification-scaffold.sh:567-596`):** Add `pqc-crypto-lint) decides="classical-only TLS/SSH KEX, TLS <=1.2 caps, weak symmetric/MD5/SHA-1 auth, and classical age1/unversioned key wraps" ;;`.
7. **`--uninstall` shared workflow `other_ci` check (`scripts/verification-scaffold.sh:607-628`):** Replace the hardcoded `orphan-test-check.sh`/`secret-scan.sh` file-existence check at line 615 with **marker-based inspection** directly on `$f`:
   - Outer guard: `if [[ -f "$f" ]] && grep -qE "^[[:space:]]*# verification-scaffold:begin:${g}([[:space:]#]|$)" "$f"; then`
   - Check `other_ci=0` by looping `og in $(v1_guards)` (`og != g`) for `grep -qE "^[[:space:]]*# verification-scaffold:begin:${og}([[:space:]#]|$)" "$f"`.
   - If `other_ci == 0`: `rm -f -- "$f"` (deletes workflow cleanly even when leftover `.gitleaks.toml` exists on disk — never leaves an empty `jobs:` block!).
   - Else if `grep -qE "^[[:space:]]*# verification-scaffold:end:${g}([[:space:]#]|$)" "$f"`: strip with anchored POSIX BRE `sed "/^[[:space:]]*# verification-scaffold:begin:${g}\$/,/^[[:space:]]*# verification-scaffold:end:${g}\$/d"`.
   - Else warn and refuse to truncate to EOF.

### Implementation Phases

#### Phase 1: Guard Template, Manifest & Workflow Snippet
1. Create `plugins/soleur/skills/verification-scaffold/references/guards/pqc-crypto-lint.py.template` with all 10 rule IDs (11 `Rule` entries), quote-aware `_split_code_and_comment()`, `PREFILTER_LITERALS`, fail-closed inline waivers (`KNOWN_RULE_IDS` + reason check), hardened `--staged` (`git diff --cached --raw -z --no-renames --relative --diff-filter=ACM` + `cat-file -s`/`blob`), `DEFAULT_MODE = "@MODE@"`, and Python 3.9+ stdlib compatibility.
2. Add the `pqc-crypto-lint` `v1` row to `plugins/soleur/skills/verification-scaffold/references/guards.tsv`.
3. Add `# verification-scaffold:begin:pqc-crypto-lint` … `# verification-scaffold:end:pqc-crypto-lint` CI job to `plugins/soleur/skills/verification-scaffold/references/guards/verification-gates.yml.template` using `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1` (verified 40-char SHA, active in 109 repo workflows) and `run: python3 scripts/verification/pqc-crypto-lint.py --strict`.

#### Phase 2: Generator Generalization & Co-Updated Docs / Metadata
1. Update `plugins/soleur/skills/verification-scaffold/scripts/verification-scaffold.sh` (`--list` `%-16s`, `emit_guard`, portable POSIX `awk` `render_workflow`, exec-bit mirror in `prove_bite`, hermetic `$BITE_DIR/fx-pqc` `bite_pqc_crypto_lint`, `emit_doc`, marker-based `--uninstall` workflow handler).
2. Update `plugins/soleur/skills/verification-scaffold/references/guardrail-audit.md` (provenance note + `## The v1 set (and why)` row; `lint-encryption-posture.py` stays `soleur-coupled`; zero `${CLAUDE_PLUGIN_ROOT}` or backticked `python3 scripts/...`).
3. Update `plugins/soleur/skills/verification-scaffold/SKILL.md` body table + requirements (keeping frontmatter `description:` byte-identical; runner-less markdown links only for `scripts/`/`references/` per `components.test.ts:242` and `plugin-root-anchoring.test.ts` `R2`).
4. Update `plugins/soleur/skills/verification-scaffold/references/verification-readme.template` (`python3`, `--staged` local usage, CI `--strict` + `continue-on-error` promotion).
5. Add `pqc-crypto-lint	security	medium` to `plugins/soleur/skills/launch-check/references/baseline-domains.tsv`.
6. Update `knowledge-base/engineering/architecture/diagrams/model.c4:384` and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.

#### Phase 3: Tests, Mutations & Full Verification Gates
1. Update `plugins/soleur/skills/verification-scaffold/test/generator.test.sh` (update `continue-on-error: true` count `2 -> 3` + pass text, assert `scripts/verification/pqc-crypto-lint.py` emitted with `DEFAULT_MODE = "advisory"` / `"enforce"`, test `--guards pqc-crypto-lint` subset without touching `.claude/settings.json`, test installing `--guards pqc-crypto-lint` on a repo with pre-existing committed `maxVersion: "TLSv1.2"` exits `0`, test shared-workflow `--uninstall secret-scan` preserving `pqc-crypto-lint` job, and test `--uninstall pqc-crypto-lint` deleting `verification-gates.yml` cleanly even when a custom `.gitleaks.toml` exists on disk).
2. Update `plugins/soleur/skills/verification-scaffold/test/bite-proof.test.sh` (add `pqc-crypto-lint` to the internal-bite loop at line 59 with `python3`-absent SKIP parity + add consumer re-drive arm for `pqc-crypto-lint`: clean → `0`, injected footgun default advisory → `0` with `verdict=ADVISORY`, `--strict` → `1`, waived with reason → `0`, reasonless waiver → `1` under `--strict`, enforce one-line flip `DEFAULT_MODE = "enforce"` → `1`, reverted → `0`).
3. Create `plugins/soleur/test/pqc-crypto-lint.test.ts` (Bun suite covering all 10 rule IDs / 11 `Rule` entries, 37+ negative/FP fixtures, 2-level nested parens & paren-depth multi-line `usedforsecurity=False`, multi-call lines, `HYBRID_KEX_RE` negation bypasses, Go `CurvePreferences` `}` & Envoy YAML sibling-key boundaries, `age1` vs `age1pq1` ±3 physical-line exemption, quote-aware comment splitting & fail-closed inline waivers including unknown rule IDs, `--staged` index blob / unborn-HEAD / symlink `120000` / oversized skip isolation, symlink escape & `.lstrip("./")` regression, `PREFILTER_LITERALS` completeness across all positive vectors, ReDoS microbenchmarks `< 250 ms` on 36–50 KB adversarial inputs, `manifest.test.sh` hygiene/portability regex parity, and Guard 1 mutation matrix).
4. Check `plugins/soleur/test/fixture-relative-assert.test.sh` and update `plugins/soleur/test/fixture-relative-assert.baseline.txt` ONLY if `verification-scaffold.sh`'s P1b site count shifts from `29`.
5. Run all affected verification gates:
   - `bash plugins/soleur/skills/verification-scaffold/test/manifest.test.sh`
   - `bash plugins/soleur/skills/verification-scaffold/test/generator.test.sh`
   - `bash plugins/soleur/skills/verification-scaffold/test/bite-proof.test.sh`
   - `bun test plugins/soleur/test/pqc-crypto-lint.test.ts plugins/soleur/test/components.test.ts plugins/soleur/test/harness-parity-tree.test.ts`
   - `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts`
   - `bash plugins/soleur/skills/launch-check/test/baseline.test.sh && bash plugins/soleur/skills/launch-check/test/wording.test.sh`
   - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
   - `bash plugins/soleur/test/c4-model-freshness.test.sh && bash plugins/soleur/test/c4-count-parity.test.sh`
   - `bash scripts/workflow-consumer-suites.sh --census-check` (adding an `exclude` row to `scripts/workflow-consumer-census.tsv` ONLY if `pqc-crypto-lint.test.ts` triggers `IDIOM`)

## Files to Create

- `plugins/soleur/skills/verification-scaffold/references/guards/pqc-crypto-lint.py.template` — self-contained Python 3.9+ stdlib portable PQC/crypto linter template
- `plugins/soleur/test/pqc-crypto-lint.test.ts` — Bun unit, edge-case, ReDoS, `--staged`, inline-waiver, and mutation test suite

## Files to Edit

- `plugins/soleur/skills/verification-scaffold/references/guards.tsv` — add 5th `v1` guard row `pqc-crypto-lint`
- `plugins/soleur/skills/verification-scaffold/references/guards/verification-gates.yml.template` — add `# verification-scaffold:begin:pqc-crypto-lint` … `end:pqc-crypto-lint` CI job
- `plugins/soleur/skills/verification-scaffold/scripts/verification-scaffold.sh` — add `pqc-crypto-lint` emitter, hermetic `$BITE_DIR/fx-pqc` `bite_pqc_crypto_lint`, `emit_doc` arm, `--list` `%-16s`; generalize `render_workflow` (POSIX `awk`), `prove_bite` exec-bit copy, and marker-based `--uninstall` workflow handler
- `plugins/soleur/skills/verification-scaffold/references/guardrail-audit.md` — add `pqc-crypto-lint` provenance note and `## The v1 set (and why)` row
- `plugins/soleur/skills/verification-scaffold/SKILL.md` — add `pqc-crypto-lint` row to `## What it emits` (runner-less markdown link) and note `python3` in `## Requirements` (frontmatter `description:` unchanged)
- `plugins/soleur/skills/verification-scaffold/references/verification-readme.template` — document `python3` requirement, `--staged` usage, and CI `--strict` + `continue-on-error` promotion
- `plugins/soleur/skills/verification-scaffold/test/generator.test.sh` — update `continue-on-error: true` count `2 -> 3`, add `pqc-crypto-lint` full/subset/legacy-debt/shared-uninstall/leftover-`.gitleaks.toml` coverage
- `plugins/soleur/skills/verification-scaffold/test/bite-proof.test.sh` — add `pqc-crypto-lint` to internal-bite assertions (with `python3`-absent SKIP parity) and consumer pass → fail → pass re-drive
- `plugins/soleur/skills/launch-check/references/baseline-domains.tsv` — add `pqc-crypto-lint	security	medium`
- `knowledge-base/engineering/architecture/diagrams/model.c4` — update `verificationscaffold` description at `:384` to include `pqc-crypto-lint`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerated output of `bash scripts/regenerate-c4-model.sh`
- `plugins/soleur/test/fixture-relative-assert.baseline.txt` — conditional update only if `verification-scaffold.sh` P1b site count shifts from `29`
- `scripts/workflow-consumer-census.tsv` — conditional `exclude` row only if `pqc-crypto-lint.test.ts` triggers `workflow-consumer-suites.sh --census-check`

## Open Code-Review Overlap

None — verified via `gh issue list --label code-review --state open --json number,title,body --limit 200` filtered with `jq` against `verification-scaffold|guards\.tsv|guardrail-audit|pqc-crypto-lint` (0 matches).

## Alternative Approaches Considered

| Option | Decision | Rationale |
|---|---|---|
| Ship `pqc-crypto-lint` as `surfaces=hook+ci` (emitting `.claude/hooks/pqc-crypto-lint.sh`) | Rejected (CTO Item 1) | Adds hook latency on every `git commit`, forces `node`/`jq` precondition on `--guards pqc-crypto-lint`, and inherits single-call `git commit -a` blind spots without closing non-Claude commits; `--staged` + CI job gives stronger coverage cleanly. |
| Implement `pqc-crypto-lint` in pure POSIX `bash` + `awk` | Rejected (CTO Item 2) | Stock macOS bash 3.2 / BSD `awk` lack lookbehinds, bounded intervals, and safe symlink/binary handling; high false-positive risk on multi-language crypto syntax and drifts from `pqc-posture-check.py`. |
| Always exit `1` on findings (like `orphan-test-check.sh`) without `DEFAULT_MODE` | Rejected (CTO Item 3) | Would block local `--staged` / pre-commit runs immediately after an advisory install, violating ADR-343 §4 advisory-first guarantee. |
| Port `cert-verification-defeated` (`curl -k`, `wget --no-check-certificate`, `sslmode=`) | Rejected (CTO Item 4) | Outside `#13775`'s 4 PQC footgun classes, introduces high-noise non-PQC findings (`verify=False`, `sslmode=require`), and violates `manifest.test.sh:92` Check #4 (`curl|wget|https?://` ban). |
| Run `bite_pqc_crypto_lint` directly on `$WT` | Rejected (Deepen Review) | Breaks advisory-first install with exit 71 rollback on any real user repo carrying pre-existing PQC/legacy-crypto debt; isolated `$BITE_DIR/fx-pqc` matches `bite_commit_on_main` and proves the emitted binary in ~30 ms. |
| Defer `baseline-domains.tsv` or `model.c4` updates | Rejected (CTO Item 5) | Leaving `baseline-domains.tsv` un-updated silently misclassifies `BASE-pqc-crypto-lint` as `tech-debt` in `launch-check`; leaving `model.c4:384` stale causes immediate C4 drift. |

## User-Brand Impact

- **If this lands broken, the user experiences:** External Soleur users running `soleur:verification-scaffold` hit failed/rolled-back installs (exit 71–73 during bite-proof), broken Node 20/22 LTS apps if remediation prescribes unguarded `ecdhCurve: "X25519MLKEM768"`, or blocked CI/pre-commit pipelines if advisory-first exits non-zero unexpectedly.
- **If this leaks, the user's workflow is exposed via:** False-negative silent passes (vacuous scanner, missing rule arm, or negation/comment bypass) allow external user repositories to merge classical-only TLS/SSH KEX pins, TLS 1.2 caps, DES/RC4/MD5/AES-128 regressions, or classical-only `age1...` key wrapping unnoticed; conversely, a ReDoS regex stalls user CI runners.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** This PR ships a portable, offline, advisory-first static lint template inside `plugins/soleur/skills/verification-scaffold/` and touches zero hosted production surfaces, credentials, databases, or public legal claims; failures degrade developer trust and CI ergonomics across external Soleur users (aggregate pattern) rather than exposing a single user's private data or taking `app.soleur.ai` offline.

## Target-User Impact

- **External Soleur users (founders & developers):** Gain one-command, offline, advisory-first PQC and legacy-crypto regression protection in GitHub Actions CI (`verification-gates.yml`) and optional local git hooks (`--staged`), with clear, copy-paste-safe remediation that preserves classical fallback, installs cleanly even on repos with pre-existing legacy crypto debt, and never crashes Node 20/22 LTS runtimes.
- **`soleur:launch-check` customers:** Automatically receive `BASE-pqc-crypto-lint` under the `security` domain (`medium` severity) pointing to `soleur:verification-scaffold --guards pqc-crypto-lint`.
- **Zero compatibility breakage:** Default install runs advisory (`DEFAULT_MODE = "advisory"` locally, `continue-on-error: true` in CI); existing `secret-scan`, `commit-on-main`, `block-stash`, and `orphan-test` workflows and uninstall flows remain intact.

## Observability

```yaml
liveness_signal:
  what: "verification-scaffold guard manifest registration, CI verification-gates.yml actionlint check, and detached-worktree bite-proof pass->fail->pass on every install"
  cadence: "per-PR in CI (scripts + bun shards) and per-install in target user repositories"
  alert_target: "GitHub Actions PR check failure (test / scripts / bun) and stdout bite-proof status line in user repos"
  configured_in: "plugins/soleur/skills/verification-scaffold/test/manifest.test.sh, generator.test.sh, bite-proof.test.sh, and plugins/soleur/test/pqc-crypto-lint.test.ts"

error_reporting:
  destination: "CI workflow step logs (GitHub Actions) and stdout/stderr of verification-scaffold.sh + pqc-crypto-lint.py (no telemetry or external sink — offline by design)"
  fail_loud: "verification-scaffold.sh prints 'verification-scaffold: FAILED (<code>): ...' on stdout and exits 64/65/66/69/71/72/73 with atomic rollback; pqc-crypto-lint.py prints 'PQC_CRYPTO_LINT mode=... verdict=...' on stdout and exits 2 on operational/usage errors"

failure_modes:
  - mode: "pqc-crypto-lint template introduces Soleur coupling, egress token, or GNU-only token"
    detection: "plugins/soleur/skills/verification-scaffold/test/manifest.test.sh Checks #4 and #5 fail in CI"
    alert_route: "GitHub Actions scripts shard PR check"
  - mode: "Bite-proof fails on clean fixture (exit 71), fails to detect injected PQC footgun (exit 72), or fails to return green (exit 73)"
    detection: "verification-scaffold.sh prove_bite atomic rollback + plugins/soleur/skills/verification-scaffold/test/bite-proof.test.sh + launch-check/test/baseline.test.sh"
    alert_route: "GitHub Actions scripts shard PR check and immediate stdout FAILED line on user install"
  - mode: "Uninstall of sibling CI guard deletes shared verification-gates.yml while pqc-crypto-lint remains installed, or leaves empty jobs: when custom .gitleaks.toml exists"
    detection: "plugins/soleur/skills/verification-scaffold/test/generator.test.sh shared-workflow uninstall arms"
    alert_route: "GitHub Actions scripts shard PR check"
  - mode: "python3 absent on target host during local install"
    detection: "Loud stdout SKIP message in bite_pqc_crypto_lint naming python3 dependency (CI ubuntu-latest job still executes)"
    alert_route: "User terminal stdout on verification-scaffold.sh run"

logs:
  where: "GitHub Actions job logs (verification-gates.yml pqc-crypto-lint job) and user terminal stdout/stderr (no persistent log file or disk sink)"
  retention: "GitHub Actions default 90-day workflow log retention; ephemeral stdout locally"

discoverability_test:
  command: "bash plugins/soleur/skills/verification-scaffold/scripts/verification-scaffold.sh --list"
  expected_output: "pqc-crypto-lint"
```

## Encryption Posture

```yaml
at_rest:
  - store: "target-repo-git-files (static source/config files scanned offline by scripts/verification/pqc-crypto-lint.py)"
    mechanism: "app-layer-envelope:static-read-only-scanner-no-store"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "plugins/soleur/skills/verification-scaffold/references/guards/pqc-crypto-lint.py.template:RULES"
    defends_against: "Accidental commits or PR regressions introducing classical-only TLS/SSH KEX pins, TLS <=1.2 caps, AES-128/DES/3DES/RC4, cryptographic MD5/SHA-1 auth/KDF/signing, classical-only age1 recipients, or unversioned asymmetric key wrapping"
    does_not_defend: "Live runtime TLS/SSH handshake negotiation, remote third-party vendor PQC posture, already-encrypted legacy ciphertexts at rest, or host/disk physical compromise"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:offline-static-template-no-live-service"
in_transit:
  - connection: "offline-scanner -> local-filesystem-only (zero network egress; CI runs locally inside GitHub Actions runner)"
    enforced_at: "plugins/soleur/skills/verification-scaffold/test/manifest.test.sh:Check-4-zero-egress"
    tls: "offline-local-io-no-network-egress (emits guidance defaulting target repos to TLS 1.3 + X25519MLKEM768 with TLS 1.2+ classical fallback preserved)"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "offline static analyzer with zero network egress pinned by manifest.test.sh Check 4; recommends hybrid TLS 1.3 X25519MLKEM768 with classical fallback"
    does_not_defend: "Live wire-level middlebox ClientHello resets or third-party endpoint negotiation downgrades (must be measured with live probes)"
    disclosed_as: "not-publicly-claimed"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR is required. This feature directly implements **ADR-343 §4** (*Soleur-Internal vs. Portable User-Repo Plugin Boundary*, `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md:60-64`) using the template-emission pattern already established by **ADR-295** (`knowledge-base/engineering/architecture/decisions/ADR-295-ship-generic-guardrail-corpus-via-template-emission.md:23-33`) and consumed by **ADR-314** (`launch-check`).

### C4 views

All three C4 source files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read in full and `bash plugins/soleur/test/c4-count-parity.test.sh` passed (`13/13`) alongside `bash plugins/soleur/test/c4-model-freshness.test.sh` (`4/4`):

- **External human actors:** Soleur plugin user / founder — already modeled.
- **External systems / vendors:** GitHub Actions (executes emitted `verification-gates.yml`) — already modeled.
- **Containers / components:** `platform.plugin.verificationscaffold` (`model.c4:382-385`, included in `views.c4:140`), `platform.plugin.launchcheck` (`model.c4:386-389`), edge `verificationscaffold -> webapp` (`model.c4:1299`) — all already modeled.
- **Stale description corrected in scope:** `model.c4:384` currently hardcodes the 4-guard list `(secret-scan, commit-on-main, block-stash, orphan-test)`. Phase 2 updates `model.c4:384` to `(secret-scan, commit-on-main, block-stash, orphan-test, pqc-crypto-lint)` and regenerates `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh` (verified ready with cached `likec4@1.60.0`) so `plugins/soleur/test/c4-model-freshness.test.sh` stays green.

### Sequencing

All changes (code, manifest, tests, and C4 description + regenerated `model.likec4.json`) ship atomically in this single PR.

## Guard Contract

### Guard 1 — pqc-crypto-lint static scanner

**Property.** Every scannable non-test source/config file in a target repository (or regular-file staged blob under `--staged`) is evaluated in linear time across all 10 PQC/crypto rule IDs (11 `Rule` entries) without masking a vulnerable second call on the same line, without comment/negation bypasses, without waiving findings on reasonless or unknown-rule waivers, and without escaping `--repo-root`.

**Assembly.** Every target flows through one of two deterministic collectors in `scripts/verification/pqc-crypto-lint.py` (`collect_files` for full-tree / `--files-from` with `_resolve_within_root` symlink confinement, or `collect_staged_blobs` via `git diff --cached --raw -z --no-renames --relative --diff-filter=ACM` filtered to `new_mode in ("100644", "100755")` + `git cat-file -s` / `blob <oid>`), then through `scan_bytes()` (binary NUL-byte skip, `max_file_bytes` cap, UTF-8 decode) → `scan_text()` (C-level `PREFILTER_LITERALS` gate → quote-aware `_split_code_and_comment()` → `for rule in RULES` + `rule.pattern.finditer(code_line)` + per-match `exclude_match` + multi-line block/paren-depth checks + `require_absent_nearby` over comment-stripped `code_lines` + fail-closed inline waiver validation against `KNOWN_RULE_IDS` → `emitted_rule_ids` per-line dedupe) and `main()` exit-code dispatch (`advisory` -> `0`, `enforce`/`--strict` -> `1`, operational error -> `2`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `"age1"` (or `"kexalgorithms"`) from `PREFILTER_LITERALS` so a rule arm is bypassed by the prefilter | RED (`pqc-crypto-lint.test.ts` prefilter-completeness & rule-arm suite) |
| 2 | Replace `for match in rule.pattern.finditer(code_line):` with `rule.pattern.search(code_line)` so an excluded first call (`hashlib.md5(b"ok", usedforsecurity=False)`) masks a vulnerable second call on the same line | RED (`pqc-crypto-lint.test.ts` multi-call second-member case) |
| 3 | Make `collect_files` / `scan_text` return empty findings (0 checked / vacuous exit 0) or skip dispatching `RULES` | RED (`bite-proof.test.sh` exit 72 + `pqc-crypto-lint.test.ts` anti-vacuity & `files_scanned > 0` assertion) |
| 4 | Relax inline waiver validation to accept bare `# pqc-crypto-lint:allow` or unknown `[nonexistent-rule]` | RED (`pqc-crypto-lint.test.ts` & `bite-proof.test.sh` fail-closed waiver assertions) |
| 5 | Merge OpenSSH `-` removal back into the positive `KexAlgorithms` rule with `exclude_match=HYBRID_KEX_RE` (or drop `(?<![A-Za-z0-9_!-])` from `HYBRID_KEX_RE`) so `-mlkem768x25519-sha256,sntrup761x25519-sha512` or `X25519:-X25519MLKEM768` is silently suppressed | RED (`pqc-crypto-lint.test.ts` SSH/TLS negation-bypass regression tests) |
| 6 | Suite harness mutation: invert `expect(report.findings.length).toBeGreaterThan(0)` or drop `--strict` exit-1 check in `pqc-crypto-lint.test.ts` while asserting clean non-canonical must-PASS inputs (`ecdhCurve: "auto"`, `minVersion: "TLSv1.2"`, `age1pq1...`, `hashlib.md5(f(g(x)), usedforsecurity=False)`, `kmsClient.wrapKey(dek)`, valid `# pqc-crypto-lint:allow legacy-partner-hmac`) | RED on harness neuter; GREEN on all non-canonical must-PASS inputs |

### Guard 2 — verification-scaffold manifest, emission, and uninstall integrity

**Property.** Installing, listing, bite-proving, and uninstalling any subset of `v1` guards in `guards.tsv` emits only selected templates/workflow jobs, proves `pass -> fail -> pass` offline with zero Soleur couplings or egress tokens even on repos carrying pre-existing legacy crypto debt, and preserves or removes shared `.github/workflows/verification-gates.yml` strictly according to remaining `# verification-scaffold:begin:<guard>` workflow job blocks.

**Assembly.** All guard metadata flows through `plugins/soleur/skills/verification-scaffold/references/guards.tsv` (`tier=v1` rows) into four consumers: `scripts/verification-scaffold.sh` (`emit_guard`, portable POSIX `awk` `render_workflow`, hermetic `$BITE_DIR/fx-pqc` `bite_pqc_crypto_lint`, `emit_doc`, and marker-based `--uninstall` workflow handler), `test/manifest.test.sh` (Checks #1–#7 over all `references/**/*.template`), `test/generator.test.sh` / `test/bite-proof.test.sh`, and `plugins/soleur/skills/launch-check/scripts/lib/baseline.sh` + `references/baseline-domains.tsv`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a Soleur reference (`SOLEUR_`), egress token (`curl`/`https://`), or GNU-only token (`realpath`) into `pqc-crypto-lint.py.template` | RED (`manifest.test.sh` Checks #4 and #5) |
| 2 | Revert `verification-scaffold.sh` `--uninstall` `other_ci` check to hardcode only `orphan-test-check.sh` and `secret-scan.sh` (or check `.gitleaks.toml` existence), then uninstall sibling CI guards | RED (`generator.test.sh` shared-workflow uninstall + leftover-`.gitleaks.toml` arms) |
| 3 | Revert `render_workflow` to emit `pqc-crypto-lint` unconditionally even when `--guards secret-scan` is selected (second-member leak) | RED (`generator.test.sh` subset workflow isolation assertion) |
| 4 | Make `bite_pqc_crypto_lint` exit 0 unconditionally without invoking `pqc-crypto-lint.py` (vacuous dispatch) or scan whole-repo `$WT` directly | RED (`bite-proof.test.sh` consumer re-drive arm + `generator.test.sh` pre-existing legacy crypto install arm) |
| 5 | Suite harness mutation: remove `pqc-crypto-lint` from `bite-proof.test.sh` loop / `generator.test.sh` artifact list, and verify non-canonical must-PASS (`--guards pqc-crypto-lint` alone on a repo without `node`/`jq` and with pre-existing `TLSv1.2` cap succeeds cleanly) | RED on harness drop; GREEN on minimal `--guards pqc-crypto-lint` must-PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13775] Add a 5th portable, zero-coupling, offline, **advisory-first** guard pqc-crypto-lint to plugins/soleur/skills/verification-scaffold/ (guards.tsv, guard script template, workflow snippet, and references/guardrail-audit.md per manifest.test.sh)." | Phase 1–2 (`guards.tsv`, `pqc-crypto-lint.py.template`, `verification-gates.yml.template`, `verification-scaffold.sh`, `guardrail-audit.md`, `SKILL.md`, `verification-readme.template`) | mapped |
| 2 | "[issue #13775] Scan user repos deterministically (no network, zero Soleur couplings) for high-signal PQC footguns: Hardcoded classical-only TLS ecdhCurve/groups or maxVersion: \"TLSv1.2\" / TLSv1.0 / TLSv1.1" | Technical Approach Rules #1–#3 (`legacy-tls`, `tls13-cap`, `classical-tls-kex`) | mapped |
| 3 | "[issue #13775] Hardcoded classical-only SSH KexAlgorithms excluding hybrid PQ groups" | Technical Approach Rule #4 (`classical-ssh-kex` positive + `-` strip arms) | mapped |
| 4 | "[issue #13775] Weak symmetric ciphers (AES-128, DES, 3DES, RC4) or cryptographic MD5/SHA1" | Technical Approach Rules #5–#8 (`broken-symmetric-cipher`, `weak-symmetric-128`, `crypto-md5`, `crypto-sha1-auth`) | mapped |
| 5 | "[issue #13775] Classical-only long-lived asymmetric key wrapping (age1... without PQ hybrid, unversioned RSA-OAEP/X25519)" | Technical Approach Rules #9–#10 (`classical-age-recipient`, `unversioned-key-wrap`) | mapped |
| 6 | "[issue #13775] Bite-proof (pass -> fail -> pass) in an isolated TMPDIR git repo test suite, matching verification-scaffold's existing contract." | Phase 2 (hermetic `$BITE_DIR/fx-pqc` `bite_pqc_crypto_lint` in `verification-scaffold.sh`) + Phase 3 (`bite-proof.test.sh`, `generator.test.sh`, `pqc-crypto-lint.test.ts`) | mapped |
| 7 | "[issue #13775] Advisory-first posture emits clear remediation guidance without breaking legacy user integrations." | Technical Approach (`DEFAULT_MODE = "@MODE@"`, `continue-on-error: @CI_CONTINUE_ON_ERROR@`, Node 20/22 LTS-safe hybrid-first remedies, fail-closed inline waivers, pre-existing-debt-safe bite-proof) | mapped |
| 8 | "[brief] Zero public PQC claims before live production-image measurement + CLO attestation (#13779); keep disclosed_as: \"not-publicly-claimed\"." | Encryption Posture (`disclosed_as: "not-publicly-claimed"`), zero public doc edits | mapped |
| 9 | "[brief] Hybrid-first, zero compatibility breakage (do not drop classical TLS 1.2+ / SSH fallback; do not instruct Node 20/22 LTS users to hardcode ecdhCurve: \"X25519MLKEM768\" without OpenSSL 3.5+ gating)." | Technical Approach remediation strings + `pqc-crypto-lint.test.ts` negative assertions | mapped |
| 10 | "[brief] No new AGENTS.md rule and no new model-visible skill (SKILL_DESCRIPTION_WORD_BUDGET headroom is tight)" | Cut List + `SKILL.md` description kept byte-identical | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `references/guards/pqc-crypto-lint.py.template` | Asks 1–5, 7, 9 | asked |
| `references/guards.tsv` | Ask 1 ("guards.tsv") | asked |
| `references/guards/verification-gates.yml.template` | Ask 1 ("workflow snippet") | asked |
| `references/guardrail-audit.md` | Ask 1 ("references/guardrail-audit.md per manifest.test.sh") | asked |
| `scripts/verification-scaffold.sh` (emitter, hermetic `bite_pqc_crypto_lint`, `render_workflow`, marker-based `--uninstall`, `emit_doc`, `prove_bite` `+x`) | Asks 1, 6, 7 ("Add a 5th ... guard pqc-crypto-lint to plugins/soleur/skills/verification-scaffold/", "Bite-proof (pass -> fail -> pass)") | asked |
| `SKILL.md` body table & `verification-readme.template` | Asks 1, 7, 10 | asked |
| `test/generator.test.sh` & `test/bite-proof.test.sh` | Ask 6 ("Bite-proof (pass -> fail -> pass) in an isolated TMPDIR git repo test suite, matching verification-scaffold's existing contract.") | asked |
| `plugins/soleur/test/pqc-crypto-lint.test.ts` | Asks 2–6 | asked |
| `plugins/soleur/skills/launch-check/references/baseline-domains.tsv` | — | inferred — justification: `launch-check/scripts/lib/baseline.sh:20,30-33` derives `BASE-pqc-crypto-lint` automatically from `guards.tsv` (`tier=v1`) and silently misclassifies unlisted guards under `tech-debt` instead of `security` (CTO Ruling Item 5). |
| `knowledge-base/engineering/architecture/diagrams/model.c4` + `model.likec4.json` | — | inferred — justification: `model.c4:384` hardcodes the 4-guard list in `verificationscaffold`'s description; plan Phase 2.10 C4 completeness mandate requires fixing descriptions falsified by the change and regenerating `model.likec4.json` so `c4-model-freshness.test.sh` stays green (CTO Ruling Item 5). |
| `plugins/soleur/test/fixture-relative-assert.baseline.txt` (conditional) | — | inferred — justification: `fixture-relative-assert.test.sh` enforces exact row-by-row equality on `verification-scaffold.sh` (currently 29 sites); updating if and only if `bite_pqc_crypto_lint` changes the count is required to keep CI green. |
| `scripts/workflow-consumer-census.tsv` (conditional) | "[brief] classify any new test file naming .github/workflows/ in scripts/workflow-consumer-census.tsv" | asked |

### Split Assessment

- Subsystems touched: 2 — `plugins/soleur`, `knowledge-base` (plus conditional 1-line registry row in `scripts/workflow-consumer-census.tsv` only if triggered)
- Planned files: 12 (up to 14 if conditional baseline/census rows are needed) | Estimated changed lines: ~720
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — all files belong to one cohesive guardrail addition (`pqc-crypto-lint`) and its co-versioned tests/manifests/C4 description.

## Acceptance Criteria

### Functional Requirements

- [ ] **FR-1 (`guards.tsv` & `guardrail-audit.md` registration):** `pqc-crypto-lint` is registered as a `tier=v1`, `surfaces=ci`, `default_mode=advisory`, `deps=python3` row in `plugins/soleur/skills/verification-scaffold/references/guards.tsv` with `source_files=plugins/soleur/skills/preflight/scripts/pqc-posture-check.py`, documented in `references/guardrail-audit.md` (`## The v1 set (and why)` + provenance note, keeping `scripts/lint-encryption-posture.py` as `soleur-coupled`), and `bash plugins/soleur/skills/verification-scaffold/test/manifest.test.sh` passes 100%.
- [ ] **FR-2 (All 4 PQC footgun classes detected offline):** Emitted `scripts/verification/pqc-crypto-lint.py` deterministically detects all 10 rule IDs (11 `Rule` entries) across the 4 footgun classes (`legacy-tls`, `tls13-cap`, `classical-tls-kex`, `classical-ssh-kex` positive + `-` strip, `broken-symmetric-cipher`, `weak-symmetric-128`, `crypto-md5`, `crypto-sha1-auth`, `classical-age-recipient`, `unversioned-key-wrap`) across all supported extensions (including `.cnf`, C/C++, `.sops.yaml`, `Dockerfile.*`, `Caddyfile`) with zero network calls and zero Soleur-monorepo references.
- [ ] **FR-3 (Hybrid-first, zero compatibility breakage & low false positives):** Scanner produces 0 findings on `ecdhCurve: "auto"` / `"default"` / `${VAR}` / `X25519MLKEM768:X25519`, `ssl_ecdh_curve auto;`, `minVersion: "TLSv1.2"`, `ssl_protocols TLSv1.2 TLSv1.3;`, empty Go `CurvePreferences: []tls.CurveID{}`, `KexAlgorithms mlkem768x25519-sha256,curve25519-sha256`, `KexAlgorithms +...` / `^...`, `AES-256-GCM`, `ChaCha20-Poly1305`, `SHA-256`, `createHash("sha1")`, `hashlib.md5(foo(bar(x)), usedforsecurity=False)` (1-line and multi-line), `age1pq1...`, `age1...` co-located with `age1pq1...` within ±3 physical lines, `kmsClient.wrapKey(dek)`, `AES-KW`, versioned envelopes, comments, lockfiles, minified JS, binaries, and test files. Negated hybrid tokens (`-mlkem`, `-X25519MLKEM768`) and trailing/inline comments (`/* header */ code`, `//envelopeVersion`) cannot bypass findings. Remediation messages never instruct Node 20/22 LTS users to hardcode `ecdhCurve: "X25519MLKEM768"` without OpenSSL 3.5+ gating.
- [ ] **FR-4 (Advisory-first, `--staged`, & promotion contract):** Default install stamps `DEFAULT_MODE = "advisory"` in `scripts/verification/pqc-crypto-lint.py` (exits `0` with `verdict=ADVISORY` + remediation locally) and `continue-on-error: true` in `.github/workflows/verification-gates.yml` (invoking `python3 scripts/verification/pqc-crypto-lint.py --strict`); `--mode enforce` stamps `DEFAULT_MODE = "enforce"` (exits `1`) and `continue-on-error: false`. `--staged` scans regular-file staged git index blobs only (skipping symlinks/submodules/oversized blobs, working on unborn HEAD). Fail-closed inline waivers (`pqc-crypto-lint:allow <reason>` / `pqc-crypto-lint:allow[<rule-id>] <reason>`) validate `<rule-id>` against `KNOWN_RULE_IDS`, require `>= 3` chars containing `[A-Za-z0-9]`, and refuse bare/reasonless/unknown-rule waivers.
- [ ] **FR-5 (Generator, subset install, bite-proof, and shared-workflow uninstall):** `verification-scaffold.sh` installs `--all` and `--guards pqc-crypto-lint` cleanly (even on repos with pre-existing legacy crypto debt), executes hermetic `$BITE_DIR/fx-pqc` `bite_pqc_crypto_lint` (`pass -> fail -> pass`, loud-SKIP if `python3` is absent), preserves `.github/workflows/verification-gates.yml` when uninstalling `secret-scan`/`orphan-test` while `pqc-crypto-lint` remains installed, removes `verification-gates.yml` cleanly when `pqc-crypto-lint` is the last CI job (even if a custom `.gitleaks.toml` exists), and keeps `generator.test.sh` + `bite-proof.test.sh` green.
- [ ] **FR-6 (`launch-check` & C4 parity):** `plugins/soleur/skills/launch-check/references/baseline-domains.tsv` classifies `pqc-crypto-lint` as `security` / `medium`, `launch-check/test/baseline.test.sh` and `wording.test.sh` pass, and `model.c4:384` + regenerated `model.likec4.json` pass `c4-model-freshness.test.sh` and `c4-count-parity.test.sh`.

### Non-Functional Requirements

- [ ] **NFR-1 (ReDoS safety & performance):** Every rule regex runs in `< 250 ms` on 36–50 KB adversarial inputs (repeated prefixes, unbalanced parens, 50,000 spaces, dual 1959-char `age1pq1...` lines), verified by microbenchmarks in `plugins/soleur/test/pqc-crypto-lint.test.ts`.
- [ ] **NFR-2 (Cross-platform portability & hygiene):** `pqc-crypto-lint.py.template` uses Python 3.9+ stdlib only (no `slots=True`, no `match/case`, no `tomllib`, no `os.path.realpath`), passes `manifest.test.sh` Check #4 (zero Soleur/egress tokens) and Check #5 (zero GNU-only tokens), confines symlinks inside `--repo-root`, and strips only literal `"./"` prefixes (no `.lstrip("./")`). `render_workflow` and `--uninstall` use portable POSIX `awk` / BRE `sed` (macOS BSD + GNU).
- [ ] **NFR-3 (Budget & standing constraints):** Zero new `AGENTS.md` rules, zero new model-visible skills, `verification-scaffold/SKILL.md:3` `description:` byte-identical (`components.test.ts`, Vitest `plugin-root-anchoring.test.ts`, `harness-parity-tree.test.ts` all pass), zero mutations to `knowledge-base/legal/art30-reverification-triggers.yml` or `plugins/soleur/skills/gdpr-gate/`, and `disclosed_as: "not-publicly-claimed"`.

### Quality Gates

- [ ] `bash plugins/soleur/skills/verification-scaffold/test/manifest.test.sh` passes (`0 fail(s)`).
- [ ] `bash plugins/soleur/skills/verification-scaffold/test/generator.test.sh` passes (`0 fail(s)`).
- [ ] `bash plugins/soleur/skills/verification-scaffold/test/bite-proof.test.sh` passes (`0 fail(s)`).
- [ ] `bun test plugins/soleur/test/pqc-crypto-lint.test.ts plugins/soleur/test/components.test.ts plugins/soleur/test/harness-parity-tree.test.ts` passes.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts` passes.
- [ ] `bash plugins/soleur/skills/launch-check/test/baseline.test.sh && bash plugins/soleur/skills/launch-check/test/wording.test.sh` passes.
- [ ] `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/c4-model-freshness.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, and `bash scripts/workflow-consumer-suites.sh --census-check` all pass.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (carried forward from Epic `#13780` brainstorm `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md` + fresh CTO technical rulings on 2026-12-16)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled on all 5 technical forks (2026-12-16): `surfaces=ci` with `--staged` CLI support; Python 3.9+ stdlib `pqc-crypto-lint.py` (`deps: python3`, loud-SKIP on missing `python3`); `DEFAULT_MODE = "@MODE@"` locally + `--strict` under `continue-on-error: @CI_CONTINUE_ON_ERROR@` in CI; strict 4-footgun-class rule scope with fail-closed inline waivers (preserving `manifest.test.sh` Check #4); and co-updating `guardrail-audit.md`, `launch-check/references/baseline-domains.tsv`, and `model.c4` + `model.likec4.json`.

### Legal (CLO)

**Status:** reviewed (brainstorm carry-forward)
**Assessment:** Zero public PQC claims (`disclosed_as: "not-publicly-claimed"`), zero edits to `docs/legal/`, `knowledge-base/legal/art30-reverification-triggers.yml`, or upstream `goSprinto` files in `gdpr-gate`. Offline static linter performs zero personal-data processing or network transmission.

### Product/UX Gate

**Tier:** none (no UI files in `## Files to Create` or `## Files to Edit`; mechanical UI-surface override verified false; CPO brainstorm carry-forward confirms advisory-first, zero-breakage posture for non-technical founders).

## Test Scenarios

### Unit Tests (`plugins/soleur/test/pqc-crypto-lint.test.ts` — pyramid layer: `unit`)

1. **Clean hybrid/compatible user repo (must-PASS):** Given a synthetic user repo containing `ecdhCurve: "auto"`, `ecdhCurve: "X25519MLKEM768:X25519"`, `ssl_ecdh_curve auto;`, `minVersion: "TLSv1.2"`, `ssl_protocols TLSv1.2 TLSv1.3;`, empty Go `CurvePreferences: []tls.CurveID{}`, multi-line Go `CurvePreferences` with `tls.X25519MLKEM768`, Envoy `ecdh_curves: []`, `KexAlgorithms mlkem768x25519-sha256,curve25519-sha256`, `KexAlgorithms +diffie-hellman-group14-sha256`, `AES-256-GCM`, `ChaCha20-Poly1305`, `SHA-256`, `createHash("sha1")`, `hashlib.md5(foo(bar(x)), usedforsecurity=False)` (single-line and multi-line), `age1pq1...`, `age1...` co-located with `age1pq1...` within ±3 physical lines, `kmsClient.wrapKey(dek)`, WebCrypto `AES-KW`, and `publicEncrypt` with nearby `envelopeVersion`, when `pqc-crypto-lint.py --strict --json` runs, then exit code is `0`, `verdict == "PASS"`, `findings == []`, and `files_scanned > 0`.
2. **All 10 rule IDs (11 `Rule` entries) positive detection & `PREFILTER_LITERALS` completeness:** Given fixtures triggering `legacy-tls` (incl. standalone `TLS1_1_VERSION` in `.c`), `tls13-cap` (Node/Go/Python `PROTOCOL_TLSv1_2` & `maximum_version`/nginx `ssl_protocols TLSv1.2;`/`no-tlsv13`/Ruby `:TLSv1_2`), `classical-tls-kex` (Node `ecdhCurve`, nginx `ssl_ecdh_curve`, OpenSSL `SSL_CTX_set1_groups_list` in `.c` & `Groups =` in `openssl.cnf`, Go single-line & multi-line `CurvePreferences`, Envoy indented & flush YAML `ecdh_curves`, HAProxy `ssl-default-bind-curves` & `curves`), `classical-ssh-kex` (positive lowercase `kexalgorithms` & `-mlkem768x25519-sha256,sntrup761x25519-sha512`), `broken-symmetric-cipher` (DES/3DES/`-des3`/`-DES-CBC`/RC4), `weak-symmetric-128` (Node `aes-128-gcm` & `aes128`, OpenSSL `-aes-128-cbc` & `-AES128` & quoted `"-aes-128-cbc"`, WebCrypto `length: 128`, Python `AES128`, Ruby), `crypto-md5` (`hashlib.md5`, `hashlib.new("md5")`, `hkdfSync`), `crypto-sha1-auth` (`createHmac("sha-1")`, `hkdf`, WebCrypto `HMAC`+`SHA-1`), `classical-age-recipient` (62-char `age1...` in `.sops.yaml` and `.sh`), and `unversioned-key-wrap` (`publicEncrypt`, `wrapKey(...,"RSA-OAEP")`, `padding.OAEP`, `rsa.EncryptOAEP`), when `--strict --json` runs, then exit code is `1`, every rule ID fires on exact line numbers, every positive fixture passes `PREFILTER_LITERALS`, and zero remedies tell users to hardcode unguarded `X25519MLKEM768`.
3. **Advisory vs enforce, mutually exclusive flags, & exit-2 error paths:** Given a repo with 1 finding, default `advisory` mode exits `0` with `verdict == "ADVISORY"`; `--strict` or `--mode enforce` exits `1` with `verdict == "FAIL"`; `--mode advisory --strict`, `--staged --files-from x`, missing `--repo-root`, or `--max-file-bytes 0` exits `2`.
4. **Multi-call masking, negation bypasses, & quote-aware comment hardening:** Given `a = hashlib.md5(b"ok", usedforsecurity=False); b = hashlib.md5(b"bad")`, `/* header */ const tlsOpts = { maxVersion: "TLSv1.2" };`, `ecdhCurve: "prime256v1" // TODO: mlkem`, `ecdhCurve: "X25519:-X25519MLKEM768"`, `KexAlgorithms curve25519-sha256,-mlkem768x25519-sha256`, `publicEncrypt(pub, dek)//envelopeVersion`, `publicEncrypt(pub, dek)/*envelopeVersion*/`, and multi-line `bad = hashlib.md5(\n  secret\n)\nok = hashlib.md5(x, usedforsecurity=False)`, when scanned with `--strict`, every one emits its expected finding. Conversely, `const s = "a // b"; const envelopeVersion = 1; publicEncrypt(pub, dek)` stays clean.
5. **Inline waiver fail-closed semantics:** Given `# pqc-crypto-lint:allow legacy-partner-webhook` (same-line or immediately preceding standalone comment line), `/* pqc-crypto-lint:allow legacy-c-api */`, and `# pqc-crypto-lint:allow[tls13-cap] vendor-tls12-gateway`, only the targeted finding is waived; given bare `# pqc-crypto-lint:allow`, `# pqc-crypto-lint:allow[tls13-cap]` (reasonless), `# pqc-crypto-lint:allow[unknown-rule] reason`, a blank line separating waiver from code, or `"pqc-crypto-lint:allow fake"` string literal, the finding is NOT waived and `--strict` exits `1`.
6. **Staged-only `--staged` blob scanning (`integration`):** Given an isolated git repo (tested on BOTH unborn HEAD and committed HEAD) where (a) a vulnerable line is staged (`git add`) and reverted ONLY in the working tree, (b) an unstaged file carries a footgun, (c) a staged symlink (`120000`) points at a string containing `age1...`, and (d) a staged blob exceeds `--max-file-bytes`, when `pqc-crypto-lint.py --staged --strict --json` runs, then it flags ONLY the regular staged blob (a), ignores unstaged file (b) and symlink (c), and records `skipped_oversized == 1` for (d) without OOM.
7. **Symlink escape, dotfile `.lstrip("./")` regression, and ReDoS bounds:** Given an external symlink outside `--repo-root`, `.env` / `.sops.yaml` / `.` / `./.` / `../escape.ts` in `--files-from`, and 36–50 KB adversarial inputs (repeated prefixes, nested/unbalanced parens, 50,000 spaces, dual 1959-char `age1pq1...`), then external symlinks and `..` are skipped, dotfiles scan cleanly, and every adversarial input completes in `< 250 ms`.
8. **Mutation matrix checks (Guard 1):** Running `pqc-crypto-lint.py` via in-temp-copy mutated scripts (removing `"age1"` from `PREFILTER_LITERALS`, swapping `finditer` → `search`, accepting reasonless/unknown waivers, dropping `HYBRID_KEX_RE` negative lookbehind / collapsing SSH `-` arm) drives the corresponding assertions RED.

### Integration Tests (`manifest.test.sh`, `generator.test.sh`, `bite-proof.test.sh`, `launch-check/test/baseline.test.sh` — pyramid layer: `integration`)

1. **Manifest hygiene & actionlint (`manifest.test.sh`):** Given the updated `guards.tsv`, `guardrail-audit.md`, `pqc-crypto-lint.py.template`, and `verification-gates.yml.template`, when `manifest.test.sh` runs, then Checks #1–#7 all pass (zero Soleur tokens, zero `curl`/`wget`/`https?://`, zero GNU-only tokens, actionlint-clean rendered workflow).
2. **Generator full, subset, legacy-debt install, enforce, and shared-workflow uninstall (`generator.test.sh`):** Given fresh hermetic git repos in `TMPDIR`, when `verification-scaffold.sh` runs with `--all` (advisory & enforce), `--guards pqc-crypto-lint`, `--guards pqc-crypto-lint` on a repo with pre-existing committed `maxVersion: "TLSv1.2"`, and `--guards secret-scan,pqc-crypto-lint` followed by `--uninstall secret-scan` then `--uninstall pqc-crypto-lint` (plus an arm where a custom `.gitleaks.toml` exists on disk), then `continue-on-error: true` count is `3` on `--all`, pre-existing legacy crypto install exits `0`, `--guards pqc-crypto-lint` emits only `scripts/verification/pqc-crypto-lint.py` + single-job `verification-gates.yml` (without touching `.claude/settings.json`), `--uninstall secret-scan` strips only `secret-scan` and keeps `verification-gates.yml` with `pqc-crypto-lint`, and `--uninstall pqc-crypto-lint` deletes `verification-gates.yml` (even with `.gitleaks.toml` present) and prunes `VERIFICATION.md`.
3. **Bite-proof pass → fail → pass (`bite-proof.test.sh`):** Given a freshly scaffolded repo in `TMPDIR`, when `bite-proof.test.sh` runs, then internal bite-proof reports `bite-proof pqc-crypto-lint: pass -> fail(advisory) -> pass`, and consumer re-drive proves clean → `0`, injected classical TLS/age1 footgun advisory → `0` (`verdict=ADVISORY`), `--strict` → `1`, one-line `DEFAULT_MODE = "enforce"` flip → `1`, reasoned waiver → `0`, reasonless waiver → `1`, and reverted tree → `0`.
4. **`launch-check` baseline parity (`launch-check/test/baseline.test.sh` + `wording.test.sh`):** Given `guards.tsv` with 5 `v1` rows and `baseline-domains.tsv` carrying `pqc-crypto-lint	security	medium`, when `baseline.test.sh` scaffolds `fx_healthy` and scans, then `BASE-pqc-crypto-lint` is emitted under `security`/`medium`, transitions `gap -> ok (advisory/unverified)` after scaffolding, and passes banned-words checks.

## Dependencies & Risks

- **Dependency — `python3` on target host:** Declared explicitly in `guards.tsv` `deps` column. GitHub Actions `ubuntu-latest` always provides `python3`; local hosts without `python3` receive a loud SKIP in `bite_pqc_crypto_lint` (matching `secret-scan`'s `gitleaks` precedent) rather than a silent pass.
- **Risk — `fixture-relative-assert.baseline.txt` exact-equality failure:** Adding `$fx` writes inside `bite_pqc_crypto_lint()` in `verification-scaffold.sh` may bump its P1b count above `29`. Mitigation: run `bash plugins/soleur/test/fixture-relative-assert.test.sh` immediately during Phase 3 and update the baseline if (and only if) `verification-scaffold.sh`'s row moves.
- **Risk — `manifest.test.sh` Check #4/#5 substring matches in Python code/docstrings:** `curl`, `wget`, `http://`, `https://`, `realpath`, standalone `bc `, and `timeout <N>` have no word boundaries in `manifest.test.sh` (and Check #4a/#5b scan `#` comments too). Mitigation: avoid all of those substrings everywhere in `pqc-crypto-lint.py.template` and run `manifest.test.sh` immediately after creating it.
- **Risk — `plugin-root-anchoring.test.ts` `R2` form-`(d)` on `SKILL.md` / `guardrail-audit.md`:** Never place `` `python3 scripts/verification/pqc-crypto-lint.py` `` inside inline backticks or code fences in `SKILL.md` or `guardrail-audit.md` (keep CLI examples in `references/verification-readme.template` only; verify via `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts`).

## References

- Issue `#13775`: `feat(pqc): add portable, advisory-first pqc-crypto-lint guardrail to soleur:verification-scaffold for Soleur users`
- Epic `#13780`: `epic: post-quantum cryptography (PQC) migration, PQC-by-default workflows, and provider compliance tracking`
- `ADR-343`: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`
- `ADR-295`: `knowledge-base/engineering/architecture/decisions/ADR-295-ship-generic-guardrail-corpus-via-template-emission.md`
- `ADR-314`: `knowledge-base/engineering/architecture/decisions/ADR-314-launch-check-baseline-manifest-and-finding-contract.md`
- W2.1 Portable Scanner Precedent: `plugins/soleur/skills/preflight/scripts/pqc-posture-check.py` (PR `#14211`)
- W2.1 Learning: `knowledge-base/project/learnings/security-issues/2026-12-15-pqc-static-scanner-regex-redos-and-portability-traps.md`
- W2.2 Learning: `knowledge-base/project/learnings/security-issues/2026-12-15-pqc-agent-contracts-codeql-comment-stripping-and-fips-ig-ds.md`
- CTO Technical Rulings: `knowledge-base/project/specs/feat-one-shot-13775-pqc-crypto-lint/decision-challenges.md`
