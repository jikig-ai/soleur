# Tasks — feat-one-shot-13775-pqc-crypto-lint

**Issue:** `#13775` (Wave 2.3 of Epic `#13780`)
**Plan:** `knowledge-base/project/plans/2026-12-16-feat-pqc-crypto-lint-verification-scaffold-plan.md`
**Branch:** `feat-one-shot-13775-pqc-crypto-lint`

## Phase 1: Guard Template, Manifest & Workflow Snippet

- [ ] **1.1** Create `plugins/soleur/skills/verification-scaffold/references/guards/pqc-crypto-lint.py.template` — self-contained Python 3.9+ stdlib scanner (`DEFAULT_MODE = "@MODE@"`, mutually exclusive `--mode`/`--strict`, mutually exclusive `--staged`/`--files-from`, `--repo-root`, `--max-file-bytes`, `--json`, exit codes `0`/`1`/`2`):
  - **1.1.1** Include `.cnf`, `.c`, `.h`, `.cc`, `.cpp`, `.hpp`, `.hcl` in `SCANNABLE_EXTS` and `Caddyfile` / `Dockerfile.*` in `_is_scannable_name()`.
  - **1.1.2** Implement linear `O(n)` quote-aware `_split_code_and_comment(line, is_sql, allow_c_block)` (restricting `--` strictly to `.sql` and `/* ... */` to C-family/HCL/SQL extensions).
  - **1.1.3** Implement all 10 rule IDs / 11 `Rule` entries (`legacy-tls`, `tls13-cap` incl. `PROTOCOL_TLSv1_2` / `TLSv1_2_method` / Ruby `:TLSv1_2` / nginx `ssl_protocols TLSv1.2;`, `classical-tls-kex` incl. Go `CurvePreferences` `}` boundary & Envoy indented/flush YAML `ecdh_curves`, `classical-ssh-kex` positive + `-` strip, `broken-symmetric-cipher`, `weak-symmetric-128` with fixed case-insensitive/quoted `openssl enc`, `crypto-md5` with 2-level `_CALL_ARGS` + paren-depth multi-line `usedforsecurity=False`, `crypto-sha1-auth`, `classical-age-recipient` with ±3 physical-line `AGE_PQ_NEARBY_RE`, `unversioned-key-wrap` with scoped `wrapKey`), `HYBRID_KEX_RE` with `(?<![A-Za-z0-9_!-])`, and complete `PREFILTER_LITERALS`.
  - **1.1.4** Implement fail-closed inline waivers (`pqc-crypto-lint:allow <reason>` / `pqc-crypto-lint:allow[<rule-id>] <reason>`) validated against `KNOWN_RULE_IDS` + `>= 3` chars with `[A-Za-z0-9]`, same-line or immediately preceding standalone comment line only.
  - **1.1.5** Implement hardened `--staged` via `git -C <root> diff --cached --raw -z --no-renames --relative --diff-filter=ACM` filtering `new_mode in ("100644", "100755")`, checking `git cat-file -s <oid>` before `git cat-file blob <oid>`, feeding into shared `scan_bytes()`.
  - **1.1.6** Enforce symlink confinement (`Path.resolve(strict=True)` — never `realpath`), literal `"./"` stripping (never `.lstrip("./")`), and zero Soleur / egress / GNU-only tokens (`manifest.test.sh` Checks #4 & #5).
- [ ] **1.2** Add the 5th `v1` guard row (`pqc-crypto-lint`) to `plugins/soleur/skills/verification-scaffold/references/guards.tsv` (`verdict=generic-after-extraction`, `surfaces=ci`, `templates=references/guards/pqc-crypto-lint.py.template;references/guards/verification-gates.yml.template`, `default_mode=advisory`, `deps=python3`, `source_files=plugins/soleur/skills/preflight/scripts/pqc-posture-check.py`, `emits=scripts/verification/pqc-crypto-lint.py;.github/workflows/verification-gates.yml`, `tier=v1`).
- [ ] **1.3** Add the `# verification-scaffold:begin:pqc-crypto-lint` … `# verification-scaffold:end:pqc-crypto-lint` job block to `plugins/soleur/skills/verification-scaffold/references/guards/verification-gates.yml.template` using `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1`, `continue-on-error: @CI_CONTINUE_ON_ERROR@`, and `run: python3 scripts/verification/pqc-crypto-lint.py --strict`.

## Phase 2: Generator Generalization, Docs, `launch-check`, and C4 Parity

- [ ] **2.1** Update `plugins/soleur/skills/verification-scaffold/scripts/verification-scaffold.sh`:
  - **2.1.1** Widen `--list` column format (`:116`) from `%-14s` to `%-16s`.
  - **2.1.2** Add `pqc-crypto-lint)` to `emit_guard()` calling `emit_tpl "guards/pqc-crypto-lint.py.template" "scripts/verification/pqc-crypto-lint.py" 0755`.
  - **2.1.3** Generalize `render_workflow()` with portable POSIX `awk` (BSD + GNU safe, anchored `^[ \t]*# verification-scaffold:begin:`, inlined `gsub(/@CI_CONTINUE_ON_ERROR@/, cie)`, fail-closed `END { if (skip) exit 1 }`).
  - **2.1.4** Generalize `prove_bite()` executable mirroring (`if [[ -f "$f" ]]; then cp "$f" "$WT/$rel"; if [[ -x "$f" ]]; then chmod +x "$WT/$rel"; fi; fi`).
  - **2.1.5** Add `pqc-crypto-lint) bite_pqc_crypto_lint ;;` and implement hermetic `$BITE_DIR/fx-pqc` `bite_pqc_crypto_lint()` (loud-SKIP if `python3` absent; clean fixture -> `rc=0` + `files=1`; injected `maxVersion: "TLSv1.2"` `--strict` -> `rc=1` naming path+rule and advisory default -> `rc=0` + `verdict=ADVISORY` / enforce default -> `rc=1` + `verdict=FAIL`; reverted -> `rc=0` + `files=1`).
  - **2.1.6** Add `pqc-crypto-lint)` description arm in `emit_doc()`.
  - **2.1.7** Replace `--uninstall` `other_ci` check (`:607-628`) with marker-based inspection (`grep -qE "^[[:space:]]*# verification-scaffold:begin:${og}([[:space:]#]|$)" "$f"`) + matched-`end:${g}` verification before anchored POSIX BRE `sed` stripping so uninstalling a sibling CI guard preserves `verification-gates.yml` when `pqc-crypto-lint` remains, and uninstalling the last CI job deletes `verification-gates.yml` cleanly even when a custom `.gitleaks.toml` exists on disk.
- [ ] **2.2** Update `plugins/soleur/skills/verification-scaffold/references/guardrail-audit.md` provenance note and `## The v1 set (and why)` table for `pqc-crypto-lint` (`source_files: plugins/soleur/skills/preflight/scripts/pqc-posture-check.py`, keeping `scripts/lint-encryption-posture.py` as `soleur-coupled`; zero `${CLAUDE_PLUGIN_ROOT}` or backticked `python3 scripts/...`).
- [ ] **2.3** Update `plugins/soleur/skills/verification-scaffold/SKILL.md` (`## What it emits` row using runner-less markdown link `[scripts/verification/pqc-crypto-lint.py](references/guards/pqc-crypto-lint.py.template)` and `python3` note in `## Requirements` — leave frontmatter `description:` byte-identical; no backticked `python3 scripts/...` per `plugin-root-anchoring.test.ts` `R2`).
- [ ] **2.4** Update `plugins/soleur/skills/verification-scaffold/references/verification-readme.template` to document `python3`, `--staged` local usage, and CI `--strict` + `continue-on-error` promotion.
- [ ] **2.5** Add `pqc-crypto-lint	security	medium` to `plugins/soleur/skills/launch-check/references/baseline-domains.tsv`.
- [ ] **2.6** Update `knowledge-base/engineering/architecture/diagrams/model.c4:384` to include `pqc-crypto-lint` and run `bash scripts/regenerate-c4-model.sh` to update `knowledge-base/engineering/architecture/diagrams/model.likec4.json`.

## Phase 3: Testing, Mutation Proof & Gate Verification

- [ ] **3.1** Update `plugins/soleur/skills/verification-scaffold/test/generator.test.sh` (update `continue-on-error: true` count `2 -> 3` + pass message, assert `scripts/verification/pqc-crypto-lint.py` emitted with `DEFAULT_MODE = "advisory"` / `"enforce"`, test `--guards pqc-crypto-lint` subset without touching `.claude/settings.json`, test installing `--guards pqc-crypto-lint` on a repo with pre-existing committed `maxVersion: "TLSv1.2"` exits `0`, test shared-workflow `--uninstall secret-scan` preserving `pqc-crypto-lint`, and test `--uninstall pqc-crypto-lint` removing `verification-gates.yml` cleanly even when a custom `.gitleaks.toml` exists).
- [ ] **3.2** Update `plugins/soleur/skills/verification-scaffold/test/bite-proof.test.sh` (add `pqc-crypto-lint` to internal-bite loop with `python3`-absent SKIP parity + add consumer pass → fail → pass re-drive covering advisory exit-0 `verdict=ADVISORY`, `--strict` exit-1, one-line `DEFAULT_MODE = "enforce"` flip, reasoned waiver, reasonless waiver refusal, and revert).
- [ ] **3.3** Create `plugins/soleur/test/pqc-crypto-lint.test.ts` (Bun unit, FP/negative, ReDoS microbenchmark, `PREFILTER_LITERALS` completeness, `--staged` blob/unborn-HEAD/symlink/oversized scan, quote-aware comment & fail-closed waiver validation, symlink/dotfile confinement, and Guard 1 mutation matrix suite).
- [ ] **3.4** Run affected verification gates and fix any conditional baseline/census updates:
  - `bash plugins/soleur/skills/verification-scaffold/test/manifest.test.sh`
  - `bash plugins/soleur/skills/verification-scaffold/test/generator.test.sh`
  - `bash plugins/soleur/skills/verification-scaffold/test/bite-proof.test.sh`
  - `bun test plugins/soleur/test/pqc-crypto-lint.test.ts plugins/soleur/test/components.test.ts plugins/soleur/test/harness-parity-tree.test.ts`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts`
  - `bash plugins/soleur/skills/launch-check/test/baseline.test.sh && bash plugins/soleur/skills/launch-check/test/wording.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh` (update `plugins/soleur/test/fixture-relative-assert.baseline.txt` ONLY if `verification-scaffold.sh`'s exact site count shifted)
  - `bash plugins/soleur/test/c4-model-freshness.test.sh && bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash scripts/workflow-consumer-suites.sh --census-check` (add `exclude` row to `scripts/workflow-consumer-census.tsv` ONLY if `pqc-crypto-lint.test.ts` triggers `IDIOM`)
  - CI's required `test` check on the pushed head.
