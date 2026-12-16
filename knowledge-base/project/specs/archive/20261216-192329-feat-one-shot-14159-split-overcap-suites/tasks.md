# Tasks — `feat-one-shot-14159-split-overcap-suites`

Plan: `knowledge-base/project/plans/2026-12-16-feat-14159-split-overcap-suites-plan.md`
Issue: `#14159` (`Ref #14159` in PR 1; closed by PR 2 after 5 post-merge `merge_group` runs per CTO ruling `T2`)
Decisions: `knowledge-base/project/specs/feat-one-shot-14159-split-overcap-suites/decision-challenges.md`

## Phase 1 — Optimize `scripts/battery-tag-authorship.test.sh`

- [x] **1.1 Capture pre-edit baseline output** of `bash scripts/battery-tag-authorship.test.sh` (sorted census + summary counters + wall-clock) into scratch for differential comparison.
- [x] **1.2 Optimize Stage B (`scripts/battery-tag-authorship.test.sh:396-451`)**: replace full-`CLOSURE` re-scan with frontier-only traversal (`FRONTIER` seeded from sorted `${!ROOTS[@]}`) and batched `< <( cd "$REPO_ROOT" && { printf '%s\0' "${_batch[@]}" | xargs -0 grep -aoEh -e '...' -- | sed -E ... | LC_ALL=C sort -u || true; } )` guarded by `(( ${#_batch[@]} > 0 ))` (no GNU-only `--no-run-if-empty`), preserving `-a` NUL handling, `../` collapsing, `*..*` rejection, `-f` check, `DEPTH_BOUND=6`, `depth`, and `converged=1`.
- [x] **1.3 Optimize Stage C (`scripts/battery-tag-authorship.test.sh:618-669`)**: batch-scan sorted non-excluded closure files guarded by `(( ${#_scan_files[@]} > 0 ))` via `< <( cd "$REPO_ROOT" && { printf '%s\0' "${_scan_files[@]}" | xargs -0 grep -anHE -e "$VERB_RE|$ARRAY_RE" -- || true; } )` (relative paths + `-H` so `<file>:<ln>:<code>` matches verbatim without mutating main-shell `$PWD`), preserving all inner predicates (`_excluded`, comment skip, `cmd_key`, `-B2` `ctx`, `_split_commands`, `_is_in_class`, `_in_string_literal`, `_suppresses`, `if (( in_ledger )); then`) and all 19 mutation anchors (`:174-302`).
- [x] **1.4 Verify Phase 1**: diff sorted census & summary counters byte-for-byte against 1.1 baseline; run `bash scripts/battery-tag-authorship-mutations.test.sh` (`20/20` pass, local wall `<= 120 s`); verify `bash plugins/soleur/test/fixture-relative-assert.test.sh`.

## Phase 2 — Optimize `scripts/test-all-affected.test.sh` & Rebalance 4-Arm `-c`/`-d` Boundary

- [x] **2.1 Harden `build_sandbox` & `run_arm` (`scripts/test-all-affected.test.sh:118-305`)**:
  - Extend `ENV_SCRUB` (`:118`) with `-u SOLEUR_AFFECTED_DERIVE_CACHE -u SANDBOX_EXTRA_KEEP -u SANDBOX_USE_CACHE`.
  - Support opt-in `SANDBOX_EXTRA_KEEP` in `build_sandbox` validated against `^[A-Za-z0-9._/-]+$` and spliced as a **separate** `case` arm right before `    *) return 0 ;;` (keeping `repo-write-boundary.test.sh` byte-identical for `f2x`, default `of=16` for `p1`, and `th7`'s `sed` anchor intact).
  - Support opt-in `SANDBOX_USE_CACHE=1` **inside `build_sandbox`'s existing `python3 - "$out" <<'PY'` heredoc** (`:150-256`, never via shell `cp` or `assert_fixture_dir`, preserving `12` pinned rows in `fixture-relative-assert.baseline.txt`): copy `scripts/lib/test-affected-derive-cache.sh` into `$dir/lib/` and patch BOTH `:117` (`_ADC_DIR="$TESTROOT/adc-cache/$_ADC_SCHEMA"`) and `:291` (`chmod 700 "${_ADC_DIR%/*}" "$_ADC_DIR"`), asserting `count == 1` on both replacements.
  - Update `run_arm()` (`:279`) to check `[[ -n "${SANDBOX_MUT_OLD:-}" || -n "${SANDBOX_MUT2_OLD:-}" ]]`, and gate cache opt-in on all 8 CTO-T4 preconditions (`SANDBOX_LIB == with-lib`, `SANDBOX_MUT_OLD` unset, `SANDBOX_MUT2_OLD` unset, `SANDBOX_MANIFEST_DIR` unset, and exact equality of `AFF_LIB`, `REL_LIB`, `RWB_LIB`, `RUNNER` against canonical `$REPO_ROOT` paths), documenting the invariant inline.
  - Cache unmodified `with-lib` sandbox script at `$TESTROOT/sb-cached-with-lib/test-all.sh` ONLY when `_can_cache == 1` and `SANDBOX_EXTRA_KEEP` is unset; pass `SOLEUR_AFFECTED_DERIVE_CACHE=1` before `${env_pairs[@]}` when `_can_cache == 1` and `SOLEUR_AFFECTED_DERIVE_CACHE=0` when `_can_cache == 0`.
  - Place 4 cache-isolation self-check `cases=$((cases + 1))` assertions inside existing dispatched blocks (keeping `DECLARED_TOTAL=38`): Block 32 right after `t17` (`ROWS_BLOCK_CASES[31]` `18 -> 19`, asserting `AFF_LIB`-overridden arm omits cache lib) and Block 34 (`ROWS_BLOCK_CASES[33]` `15 -> 18`, asserting unmodified `with-lib` + `SANDBOX_EXTRA_KEEP` populates `$TESTROOT/adc-cache/v1/*.rec` without modifying `$REPO_ROOT/.soleur`, and both `SANDBOX_MUT_OLD` and `SANDBOX_MUT2_OLD`-only arms omit cache lib); bump `MIN_CASES` (`:4346`) `253 -> 257`.
- [x] **2.2 Migrate `f2b`, `f2w`, `f2y`, `f2z`, `f2d` (`scripts/test-all-affected.test.sh:3116-3213`)** to `SANDBOX_EXTRA_KEEP` + `run_arm` (keeping `q4` + `f2` + `f2c` and `tg6` on the full untrimmed real corpus).
- [x] **2.3 Raise `tg6` timeout (`scripts/test-all-affected.test.sh:3488`)** from `timeout 300` to `timeout 600` (CTO ruling `T1`).
- [x] **2.4 Rebalance 4-arm `-c`/`-d` `--rows` boundary (`33-35` / `36-38`)** in lockstep across:
  - `scripts/test-all.sh:7931-7932,7940,7942`
  - `scripts/ci-oracle-lane-suites.txt:45-46`
  - `scripts/test-all-pr-battery-gate.test.sh:611` (**both** `--rows 37-38` occurrences on line 611!)
  - `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md:31`
- [x] **2.5 Verify Phase 2**: run all 4 arms (`--rows 1-13`, `14-32`, `33-35`, `36-38`) and verify `0` failures + `git grep -n -E 'rows (33-36|37-38)' -- scripts/ .github/ plugins/` returns `0` matches.

## Phase 3 — Optimize `scripts/test-all-group-affected.test.sh` Part B

- [x] **3.1 Trim Part B (`scripts/test-all-group-affected.test.sh:150-218`)**: bind `SB_B="$TMP/sb-b"` at top-level (preserving `0` rows in `fixture-relative-assert.baseline.txt` and pinned paths in `test-affected-kb-consumers.baseline.txt:357-360`) and build a trimmed sandbox copy of `"$TARGET"` (`$SB_B/runner.sh`) with an 8-suite keep-list spanning all 4 classes (`scripts/lint-guard-contract` + `scripts/lint-dual-lockfile` `always_on`; `tests/scripts/lint-rule-ids` + `plugins/soleur` + `scripts/test-affected-kb-consumers` + `test/x-community` `edge:declared`; `scripts/lint-workflow-install-sites` `edge:derived`; `scripts/test-all-affected-a` `edge:consumed`), opting into isolated `$TMP/adc-cache/$_ADC_SCHEMA` (patching `:117` and `:291`) ONLY when `TARGET == "$REPO_ROOT/scripts/test-all.sh"`, and invoking `$SB_B/runner.sh` inside `(cd "$REPO_ROOT" && env -u CI -u SOLEUR_AFFECTED_DERIVE_CACHE ...)`. Keep `B3` refusal checks against `"$TARGET"` directly.
- [x] **3.2 Verify Phase 3**: run `bash scripts/test-all-group-affected.test.sh` (`44/44` pass, local wall `<= 60 s`) and test a mutated `TESTALL_TARGET_OVERRIDE` copy to prove Part B disables the cache and reds on an alias defect.

## Phase 4 — Post-Merge Follow-Through Probe, Registration & Full Guard Verification

- [x] **4.1 Write `scripts/followthroughs/overcap-suites-14159.sh`** (`chmod +x`) per `followthrough-convention.md`: xtrace refusal (`78`), `CREDENTIAL POSTURE` + `RETIREMENT` header, `SOLEUR_FT_EARLIEST` ISO-8601 UTC validation, `WORK="$(mktemp -d)"` at top-level (`SITES=0`), 4 suite labels in multi-line bash array `TARGET_SUITES=( ... )` (never on `VAR=` lines, compliant with `lint-followthrough-varq-ban.sh` Rule 3; space `=` in Python heredocs), real tracked TSV paths on `VAR=` lines, `per_page=50` URL-embedded `gh api` query, `gh api --paginate .../artifacts?per_page=100 | jq -s` with `expired != true` + timing-name regex filter, docs-only run skipping, 5-run median check for all 4 suites, missing-TSV `exit 3`, and exemption-table + durations-table check (`0` PASS / `1` FAIL / `2` NOT YET / `3` CANNOT ESTABLISH / `5` ACTION REQUIRED).
- [x] **4.2 Write `scripts/followthroughs/overcap-suites-14159.test.sh`** (`chmod +x`): define + call `assert_fixture_dir` in every fixture helper (`SITES=0`), full exit-code matrix (`0/1/2/3/5/78`), expired/docs-only skip fixtures, second-member breach (`suite 4 > 600000`), stdin-draining failable stubs under ignored SIGPIPE, mutation controls, and `guard-vacuity-floor.test.sh`-compliant flush `MIN_CASES`/`MIN_MUTANTS` bindings with direct `exit 1`.
- [x] **4.3 Register `scripts/overcap-suites-14159`** explicitly in `scripts/test-all.sh` and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (confirm diff is ONLY `+1` floor row in `scripts/suite-durations.tsv` and `+1` leg row in `scripts/suite-shard-legs.tsv`).
- [x] **4.4 Run all coupled verification suites (AC5)**:
  - `bash scripts/followthroughs/overcap-suites-14159.test.sh`
  - `bash scripts/lint-followthrough-varq-ban.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash scripts/lint-shell-trace-credential-refusal.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash scripts/ci-oracle-lane.test.sh`
  - `bash scripts/test-all-pr-battery-gate.test.sh`
  - `bash scripts/test-all-infra-coverage-notice.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
  - `bash scripts/test-affected-derive-cache.test.sh`
- [ ] **4.5 Enroll follow-through on `#14159` & dry-run sweeper** (copy probe to main checkout per worktree caveat before editing `#14159` / adding `follow-through` label + column-0 unfenced directive; run `gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-14159-split-overcap-suites -f dry_run=true`).
