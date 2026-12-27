---
title: "ci: reduce four over-cap test suites below 600s corpus cap and enroll post-merge verification (#14159)"
type: chore
date: 2026-12-16
slug: feat-14159-split-overcap-suites
branch: feat-one-shot-14159-split-overcap-suites
issue: 14159
closes: []
ref: [14159, 11556, 14042, 14252]
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# ci: reduce four over-cap test suites below 600s corpus cap and enroll post-merge verification (#14159)

## Enhancement Summary

**Deepened on:** 2026-12-16
**Reviewers & Inputs:** CTO Technical Ruler (`soleur:engineering:cto`, rulings `T1`–`T4`), Repo & Learnings Researcher (5-question coverage audit + institutional learnings), Deepen-Plan Adversarial Reviewer (shell/lint/fixture-scan edge-case audit + Phase 4.45 Verify-the-Negative pass), mechanical plan lints (`lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `technical-ruling-gate.sh`).

### Key Hardening Applied During Deepen-Plan
1. **Zero `fixture-relative-assert` baseline churn (`12` rows pinned in `test-all-affected.test.sh`, `3` in `battery-tag-authorship.test.sh`, `0` in `test-all-group-affected.test.sh`):** Copy + patch `scripts/lib/test-affected-derive-cache.sh` *inside* `build_sandbox`'s existing `python3 - "$out" <<'PY'` heredoc (not via shell `cp` or `assert_fixture_dir`, both of which would flip `fixture-relative-assert.test.sh` RED under row-by-row equality); bind `SB_B="$TMP/sb-b"` at top-level in `test-all-group-affected.test.sh`; use `WORK="$(mktemp -d)"` at top-level in `overcap-suites-14159.sh` and `assert_fixture_dir` in `overcap-suites-14159.test.sh`.
2. **Resolved `ROWS_BLOCK_CASES` / `MIN_CASES` contradiction (`rows-range.sh:179`):** Keep `DECLARED_TOTAL=38` unchanged; place the 4 new cache-isolation self-check `cases=$((cases + 1))` assertions inside existing dispatched blocks — Block 32 right after `t17` (`ROWS_BLOCK_CASES[31]` `18 -> 19`) and Block 34 (`ROWS_BLOCK_CASES[33]` `15 -> 18`) — and bump `MIN_CASES` (`:4346`) `253 -> 257`.
3. **Genuine 4-class coverage in `test-all-group-affected.test.sh` Part B:** Live check against `scripts/lib/test-affected-paths.sh:5376-5380` showed `tests/scripts/lint-rule-ids` is `edge:declared` (leaving 0 `edge:derived` suites in the original 7-suite keep-list); added genuine `edge:derived` suite `scripts/lint-workflow-install-sites` (`scripts/test-all.sh:5963`) to make an 8-suite keep-list exercising all 4 classes.
4. **Prevented `lint-followthrough-varq-ban.sh` Rule 3 failure:** Suite labels (`scripts/test-all-affected-c`, etc.) are not tracked files and would fail Rule 3 if placed on `VAR=...` lines; store them in a multi-line bash array `TARGET_SUITES=( ... )` and space `=` in Python heredocs (`SUITES = [...]`), keeping the 3 real tracked paths on `VAR=...` lines so Rule 3 positively verifies them. Added `guard-vacuity-floor.test.sh` and `lint-shell-trace-credential-refusal.test.sh` to AC5.
5. **Cross-platform shell & mutation-harness guardrails:** Empty-batch guards before `xargs -0` (no GNU-only `--no-run-if-empty`), `-e ... --`, `|| true` for `xargs` exit `123` under `set -uo pipefail`, `ENV_SCRUB` extended with `-u SOLEUR_AFFECTED_DERIVE_CACHE -u SANDBOX_EXTRA_KEEP -u SANDBOX_USE_CACHE`, `run_arm` checking `SANDBOX_MUT_OLD || SANDBOX_MUT2_OLD`, `SANDBOX_EXTRA_KEEP` spliced as its own `case` arm (keeping `repo-write-boundary.test.sh` byte-identical for `f2x` and `th7`), updating BOTH `--rows 37-38` occurrences on `test-all-pr-battery-gate.test.sh:611`, and tightening "zero new labels" prose to "zero new `--rows` arm labels (+1 follow-through test label `scripts/overcap-suites-14159`)".

## Overview

After the `#14042` K=12 shard rebalance, four suites exceed `CORPUS_SUITE_CAP_MS=600000` (`600 s`) on the 2026-12-14 5-run `merge_group` median window and carry temporary bounded exemptions in `scripts/suite-weight-exemptions.tsv`:

| Suite | Group / Leg | 2026-12-14 Median (ms) | Temporary Cap (ms) | Run `49736498001` Actual (s) |
|---|---|---:|---:|---:|
| `scripts/test-all-affected-c` | light `8/12`, oracle `2/5` | 1,049,311 | 1,196,214 | 1,923.5 (slow VM) |
| `scripts/test-all-affected-d` | light `3/12`, oracle `1/5` | 866,420 | 987,719 | 561.9 (fast VM) |
| `scripts/test-all-group-affected` | light `1/12`, oracle `4/5` | 633,622 | 722,329 | 676.9 |
| `scripts/battery-tag-authorship-mutations` | heavy `2/3` | 701,940 | 800,212 | 748.3 |

Additionally, `#14252` (`SOLEUR_TEST_JOBS: "2"` rollout in `.github/workflows/ci.yml`) is blocked solely by Leg `8/12` (`scripts/test-all-affected-c`).

Per CTO binding rulings `T1`–`T4` (`knowledge-base/project/specs/feat-one-shot-14159-split-overcap-suites/decision-challenges.md`, 2026-12-16), this PR (PR 1 of 2, `Ref #14159`) drives all four suites decisively below `600,000 ms` via algorithmic/sandbox optimizations plus a minimal 4-arm `--rows` boundary rebalance (`-c` `33-35`, `-d` `36-38`, zero new `--rows` arm labels; +1 follow-through test label `scripts/overcap-suites-14159`), and enrolls an automated follow-through probe (`scripts/followthroughs/overcap-suites-14159.sh`) that verifies 5 post-merge green artifact-bearing `merge_group` runs before PR 2 re-prices `scripts/suite-durations*.tsv`, removes all four temporary exemption rows from `scripts/suite-weight-exemptions.tsv`, updates `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, and closes `#14159`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — untouched by this plan)

## Problem Statement

1. **`scripts/battery-tag-authorship-mutations` (`701,940 ms` median / `748.3 s` in run `49736498001`):** Executes `scripts/battery-tag-authorship.test.sh` 20 times (1 CONTROL + 19 mutation rows; 17 full runs × ~44 s CI / `90.29 s` local). Local profiling shows Stage A (`--enumerate` + `--enumerate-commands`) takes `1.50 s` (`1.7%`), while Stage B (`scripts/battery-tag-authorship.test.sh:401-450`) re-scans every file in `${!CLOSURE[@]}` on every depth iteration (~4,000 per-file `grep|sed` forks) and Stage C (`:618-669`) forks per-file `grep -anE` across ~1,000 closure files.
2. **`scripts/test-all-affected-d` (`866,420 ms` median / `561.9 s` fast VM in run `49736498001`):** Block 37 (`scripts/test-all-affected.test.sh:3498-3877`, `th1..th7`) accounts for `99.8%` of runtime via 62 un-cached sandbox `run_arm` invocations (`th1..th3`=3, `th4`=23, `th4b`=23, `th4c`=13 across 21 tracked top-level roots) × `9.0–13.9 s`. Block 38 (`th6v/th6m/th8/dup1`) takes `0.5 s`. Every `run_arm` call rebuilds the sandbox copy from scratch and omits `scripts/lib/test-affected-derive-cache.sh`, re-deriving all 20 keep-list suites via depth-8 BFS 62 times.
3. **`scripts/test-all-affected-c` (`1,049,311 ms` median / `1,923.5 s` slow VM in run `49736498001`):** `81.7%` (`1,572.3 s` on slow VM) is 7 full real-corpus `--print-selection` walks: `q4` (`410.9 s` cold) + 5 single-suite `edge:declared` probes (`f2b`, `f2w`, `f2y`, `f2z`, `f2d` × ~`194 s` = `970 s` warm) + `tg6` (`191.6 s` warm). Another `16.6%` (`320 s`) is 25 un-cached sandbox `run_arm` calls. Even after moving `f2b`/`f2w`/`f2y`/`f2z`/`f2d` to keep-list sandboxes, keeping both remaining real-corpus walks (`q4` cold + `tg6` warm) in `-c` risks `~603 s` on slow VMs.
4. **`scripts/test-all-group-affected` (`633,622 ms` median / `676.9 s` in run `49736498001`):** `99.0%` (`670.0 s`) is 5 untrimmed real-corpus `--print-selection` calls in Part B (`B1`×2=`355.8 s`, `B2`×2=`213.9 s`, `B3`×1=`100.3 s`), while Part A + B4 + Part C (25 sandbox runs) take `6.7 s`. Per `scripts/test-all-group-affected.test.sh:39-41`, full-corpus selection semantics are `test-all-affected.test.sh`'s subject; this suite exists to pin the `TEST_GROUP=affected` alias contract.

## Proposed Solution

Implement CTO ruling `T1` (Option 1A) + `T2` (Option 2A) + `T3` (Option 3A) + `T4` (Option 4A) in four clean phases:

### Phase 1 — Optimize `scripts/battery-tag-authorship.test.sh` (drives `battery-tag-authorship-mutations` `702 s -> ~60–110 s`)

- **Stage B (`scripts/battery-tag-authorship.test.sh:396-451`):** Maintain a `FRONTIER` array seeded from sorted `${!ROOTS[@]}` so each file is scanned **once** across the fixpoint instead of re-scanned on every depth iteration. Within each depth iteration, collect existing files into `_batch` via `[[ -f "$REPO_ROOT/$f" ]]` (preserving `:404`), guard `if (( ${#_batch[@]} > 0 ))`, and batch-scan via `{ printf '%s\0' "${_batch[@]}" | xargs -0 grep -aoEh -e '<pattern>' -- | sed -E '...' | LC_ALL=C sort -u || true; }` inside `< <( cd "$REPO_ROOT" && ... )` (preserving exact `-a` NUL handling, `-oE` regex, `sed` normalization, `../` collapsing, `*..*` rejection, `-f` check, `DEPTH_BOUND=6`, `depth` counter, and `converged=1` check `(( ${#NEXT_FRONTIER[@]} == 0 ))` at the bottom of the loop).
- **Stage C (`scripts/battery-tag-authorship.test.sh:618-669`):** Collect sorted non-excluded existing closure files into `_scan_files`, guard `if (( ${#_scan_files[@]} > 0 ))`, and batch-scan them inside `< <( cd "$REPO_ROOT" && { printf '%s\0' "${_scan_files[@]}" | xargs -0 grep -anHE -e "$VERB_RE|$ARRAY_RE" -- || true; } )` (relative paths + `-H` guarantee `<file>:<ln>:<code>` even on a 1-file tail batch, without mutating main-shell `$PWD`, collapsing ~1,000 `grep` forks to 1–2 forks). Preserve every inner classification step (`_excluded`, comment filter, `cmd_key`, `-B2` `ctx` at `:642` on the ~40–50 matched hits only, `_split_commands`, `_is_in_class`, `_in_string_literal`, `_suppresses`, `if (( in_ledger )); then`, `$CENSUS` sorting) and leave all 19 mutation anchors in `scripts/battery-tag-authorship-mutations.test.sh:174-302` (`offenders + 1` at `:661,664`, `if (( in_ledger )); then` at `:658`) byte-for-byte intact.
- **Differential check:** Compare sorted `$CENSUS` output, `roots`, `closure`, `occurrences`, `offenders`, `suppressed`, `exempt`, and `depth` before vs after optimization — must be byte-identical.

#### Research Insights (Phase 1)
- **No GNU-only `xargs -r` / `--no-run-if-empty`:** macOS BSD `xargs` rejects `--no-run-if-empty`, while GNU `xargs -0` without `-r` executes `grep` once with 0 args on empty stdin; explicit `if (( ${#_batch[@]} > 0 ))` / `if (( ${#_scan_files[@]} > 0 ))` guards are portable and exact.
- **`set -uo pipefail` (`:109`) + `xargs` exit `123`:** When `grep` finds 0 matches in any `ARG_MAX` batch, `grep` exits `1` and `xargs` exits `123`; wrapping `{ printf ... | xargs -0 grep ... || true; }` inside `< <(...)` prevents aborting Stage B/C on zero-match batches.
- **Filename colon & `fixture-relative-assert` safety:** Live `git ls-files | grep ':'` returns `0` tracked files with `:`; `scripts/battery-tag-authorship.test.sh` is pinned at `3` rows in `plugins/soleur/test/fixture-relative-assert.baseline.txt:522` (`:199,:205,:215`, all `git -C` inside `LEDGER`), and `cd`/`xargs`/`< <(...)` are not scanned verb families so the count stays `3`.

### Phase 2 — Optimize `scripts/test-all-affected.test.sh` and rebalance 4-arm `-c`/`-d` boundary (`-c` `1,049 s -> ~310–350 s`, `-d` `866 s -> ~330–370 s`)

1. **Opt-in isolated sandbox derive-cache & unmodified sandbox reuse (CTO ruling `T4` Option 4A):**
   - Extend `build_sandbox` (`scripts/test-all-affected.test.sh:129-257`) with two opt-in env knobs (default off — safe-by-default for all direct `build_sandbox` callers and all mutated arms):
     - `SANDBOX_EXTRA_KEEP`: optional newline- or `|`-delimited extra label(s), each validated against `^[A-Za-z0-9._/-]+$`, spliced as a **separate** `case` arm right before `    *) return 0 ;;` (only when non-empty). This keeps `    scripts/lib/repo-write-boundary.test.sh) : ;;` **byte-identical always** (protecting `f2x`'s `SANDBOX_MUT_OLD` anchor at `:3151`, `p1`'s default `of=16` at `:2955`, and `th7`'s `sed -n '/SANDBOX corpus trim/,/^  esac/p'` at `:3862`).
     - `SANDBOX_USE_CACHE=1`: copy AND patch `scripts/lib/test-affected-derive-cache.sh` into `$dir/lib/test-affected-derive-cache.sh` **inside the existing `python3 - "$out" <<'PY'` heredoc** in `build_sandbox` (`:150-256`, passing `SANDBOX_USE_CACHE`, `TESTROOT`, `REPO_ROOT` via env — NOT via a shell `cp` or `assert_fixture_dir`, so `fixture-relative-assert.baseline.txt:623` stays pinned at **exactly 12 rows**), patching BOTH:
       - line 117 (`_ADC_DIR="$_r/.soleur/cache/affected-derive/$_ADC_SCHEMA"`) -> `_ADC_DIR="$TESTROOT/adc-cache/$_ADC_SCHEMA"` (preserves schema subdir so `:341`'s `find "${_ADC_DIR%/*}"` stays inside `$TESTROOT/adc-cache`, never `$TESTROOT`), AND
       - line 291 (`chmod 700 "$_ADC_ROOT/.soleur" "$_ADC_ROOT/.soleur/cache" "${_ADC_DIR%/*}" "$_ADC_DIR"`) -> `chmod 700 "${_ADC_DIR%/*}" "$_ADC_DIR"` (so live `$_ADC_ROOT/.soleur` is never touched under `repo-write-boundary`). Assert `count == 1` on both replacements.
   - Extend `ENV_SCRUB` (`:118`) with `-u SOLEUR_AFFECTED_DERIVE_CACHE -u SANDBOX_EXTRA_KEEP -u SANDBOX_USE_CACHE` so ambient shell settings never taint children or break the cache-population self-check.
   - In `run_arm()` (`:261-305`), update `:279` from `if [[ -n "${SANDBOX_MUT_OLD:-}" ]]; then` to `if [[ -n "${SANDBOX_MUT_OLD:-}" || -n "${SANDBOX_MUT2_OLD:-}" ]]; then` (so `SANDBOX_MUT2_OLD`-only arms execute the mutation hook and never silently skip it), and compute `_can_cache=1` **ONLY** when ALL eight preconditions hold (documenting the invariant inline per CTO ruling `T4`):
     1. `${SANDBOX_LIB:-with-lib}` == `with-lib`
     2. `SANDBOX_MUT_OLD` is unset/empty
     3. `SANDBOX_MUT2_OLD` is unset/empty
     4. `SANDBOX_MANIFEST_DIR` is unset/empty
     5. `AFF_LIB` == `"$REPO_ROOT/scripts/lib/test-affected-paths.sh"` (protects unmutated `AFF_LIB`-override rows `t17`, `t13`, `t14`, `t15`, `t15b` at `:2793,2864,2876,2888,2899`!)
     6. `REL_LIB` == `"$REPO_ROOT/scripts/lib/test-relevance-paths.sh"`
     7. `RWB_LIB` == `"$REPO_ROOT/scripts/lib/repo-write-boundary.sh"`
     8. `RUNNER` == `"$REPO_ROOT/scripts/test-all.sh"`
   - When `_can_cache == 1` AND `SANDBOX_EXTRA_KEEP` is unset/empty: build `$TESTROOT/sb-cached-with-lib/test-all.sh` ONCE per process and reuse it across unmodified `run_arm` calls (eliminating 62 redundant `cp` + `python3` rebuilds in Block 37!). When `_can_cache == 1` AND `SANDBOX_EXTRA_KEEP` is set: build a per-call sandbox with `SANDBOX_USE_CACHE=1` (sharing `$TESTROOT/adc-cache/$_ADC_SCHEMA`). Pass `SOLEUR_AFFECTED_DERIVE_CACHE=1` before `${env_pairs[@]}` when `_can_cache == 1`; when `_can_cache == 0`, build fresh with `SANDBOX_USE_CACHE=0` (cache lib omitted) and pass `SOLEUR_AFFECTED_DERIVE_CACHE=0`.
   - **Self-check guard assertions placed inside existing dispatched `in_range` blocks (`rows-range.sh:179`):** Keep `DECLARED_TOTAL=38` unchanged and place all 4 new `cases=$((cases + 1))` assertions inside existing blocks (never outside `in_range`):
     - Inside **Block 32** (`t1-t10/m*`, arm `-b`, immediately after `t17` at `:2804`, bumping `ROWS_BLOCK_CASES[31]` `18 -> 19`): assert the unmutated `AFF_LIB="$_del_lib"` `run_arm` ran with `! -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh"`.
     - Inside **Block 34** (`q1-q4/m6`, arm `-c`, bumping `ROWS_BLOCK_CASES[33]` `15 -> 18`): assert (a) an unmodified `with-lib` + `SANDBOX_EXTRA_KEEP` `run_arm` populates `$TESTROOT/adc-cache/v1/*.rec` without creating/modifying `$REPO_ROOT/.soleur`, (b) a `SANDBOX_MUT_OLD` arm runs with `! -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh"`, and (c) a `SANDBOX_MUT2_OLD`-only arm runs with `! -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh"`.
     - Bump `MIN_CASES` (`:4346`) from `253 -> 257` (verified no external file pins `MIN_CASES=253` or `ROWS_BLOCK_CASES` values).
2. **Move single-suite `edge:declared` probes `f2b`, `f2w`, `f2y`, `f2z`, `f2d` (`:3116-3213`) to `SANDBOX_EXTRA_KEEP` + `run_arm`:**
   - `f2b` (`scripts/test-affected-kb-consumers`, already in base keep-list): `SANDBOX_LIB=with-lib run_arm -- --print-selection --paths=knowledge-base/project/roadmap.md`.
   - `f2w`, `f2y`, `f2z` (`plugins/soleur/test/required-checks-canonical-parity.test.sh`): `SANDBOX_EXTRA_KEEP='plugins/soleur/test/required-checks-canonical-parity.test.sh' SANDBOX_LIB=with-lib run_arm -- --print-selection --paths=<path>` (mirroring `f2x` right beside them, keeping derivation live).
   - `f2d` (`scripts/rename-guard`, registered at `scripts/test-all.sh:6082`): `SANDBOX_EXTRA_KEEP='scripts/rename-guard' SANDBOX_LIB=with-lib run_arm -- --print-selection --paths=apps/web-platform/scripts/rename-guard.sh`.
   - Keep `q4` + `f2` + `f2c` (`:3094-3204`, `README.md`) and `tg6` (`:3488-3495`, `knowledge-base/project/specs/foo.md`) on the **full untrimmed real corpus**.
3. **Raise `tg6` timeout (`:3488`) from `timeout 300` to `timeout 600` (CTO ruling `T1`):** Because moving Block 36 into `-d` makes `tg6` run cold on Leg `3/12` and Oracle leg `1/5`, `timeout 300` would risk spurious kills on slow VMs (`411 s` observed for cold `q4` in `49736498001`). Raising to `timeout 600` eliminates that failure mode while keeping a hard hang cap.
4. **Rebalance existing 4-arm `--rows` boundary (`-c` `33-35`, `-d` `36-38`, zero new `--rows` arm labels):**
   - `scripts/test-all.sh:7931-7932,7940,7942`: `-c` `--rows 33-35`, `-d` `--rows 36-38` (both `run_suite` and `skip_suite`).
   - `scripts/ci-oracle-lane-suites.txt:45-46`: `-c` `--rows 33-35`, `-d` `--rows 36-38`.
   - `scripts/test-all-pr-battery-gate.test.sh:611`: update **BOTH** occurrences of `--rows 37-38` on line 611 (both `old` and `new` strings of `sub_once` carry it!) to `--rows 36-38`.
   - `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md:31`: update the current-topology prose table from `33-36/37-38` to `33-35/36-38` (leave the historical `2026-10-30` Measured history entry at `:497` untouched as historical record).
   - Note: `_th_*` helpers stay defined inside Block 37 (`:3509-3643`) which remains co-located with Block 38 inside `-d` (`36-38`).

#### Research Insights (Phase 2)
- **`fixture-relative-assert.test.sh` exact row-by-row parity:** `plugins/soleur/test/fixture-relative-assert.baseline.txt:623` pins `12 scripts/test-all-affected.test.sh` (`6` of which are `build_sandbox`'s existing `cp` lines `:133-148`). Neither adding a shell `cp` (`12 -> 13`, RED) nor adding `assert_fixture_dir "$dir"` (`12 -> 7`, RED) passes; doing the cache-lib copy+patch inside the existing `python3` heredoc keeps the count at **12**.
- **Verified read-only invariants:** `SANDBOX_PREFIXES` (`:165`) mutates `TEST_RELEVANCE_PREFIXES`, read only by `_diff_names` (`scripts/test-all.sh:2812`), never `_affected_classify`; `ARM_SB` is strictly read-only across all 11 callers; `TEST_GROUP` defaults to `all` (`scripts/test-all.sh:1184`) when scrubbed by `ENV_SCRUB`, so `f2b`/`f2w`/`f2y`/`f2z`/`f2d` reach `run_suite` cleanly.

### Phase 3 — Optimize `scripts/test-all-group-affected.test.sh` Part B (`634 s -> ~20–35 s`)

- In `scripts/test-all-group-affected.test.sh` Part B (`:150-218`), bind `SB_B="$TMP/sb-b"` at top-level (directly from `TMP=$(mktemp -d)` at `:49`, or perform copy+patch inside `python3`, preserving **0 rows** in `fixture-relative-assert.baseline.txt`) and build a trimmed sandbox copy of `"$TARGET"` (`$SB_B/runner.sh`) beside copied `scripts/lib/{repo-write-boundary,test-relevance-paths,test-affected-paths,affected-glob}.sh` (preserving `TESTALL_TARGET_OVERRIDE` from `:46`!):
  - Splice the same `run_suite` keep-list trim used by `test-all-affected.test.sh`, keeping an **8-suite** representative set genuinely spanning all four classification classes (`always_on`, `edge:declared`, `edge:derived`, `edge:consumed`):
    - `scripts/lint-guard-contract` (`always_on` at `test-affected-paths.sh:319`, asserted by B2)
    - `scripts/lint-dual-lockfile` (`always_on` at `:206`)
    - `tests/scripts/lint-rule-ids` (`edge:declared` at `:5376-5380`, asserted by B2)
    - `plugins/soleur` (`edge:declared` at `:1621`, `plugins/soleur/skills/ship/SKILL.md` responder for B1/B3)
    - `scripts/test-affected-kb-consumers` (`edge:declared` at `:1100`)
    - `test/x-community` (`edge:declared` at `:1076`)
    - `scripts/lint-workflow-install-sites` (**`edge:derived`**, registered unconditionally at `scripts/test-all.sh:5963`, absent from `ALWAYS_ON_SUITES`, `AFFECTED_CONSUMED_EDGES`, and `AFFECTED_*_PATHS`)
    - `scripts/test-all-affected-a` (`edge:consumed` at `:431`)
  - Opt in to the isolated derive cache (`$TMP/adc-cache/$_ADC_SCHEMA`, patching both `:117` and `:291` identically to Phase 2) **ONLY** when `TARGET == "$REPO_ROOT/scripts/test-all.sh"` (per CTO ruling `T4`), and disable (`SOLEUR_AFFECTED_DERIVE_CACHE=0` / omit cache lib) whenever `TESTALL_TARGET_OVERRIDE` points elsewhere.
  - Execute Part B's `$SB_B/runner.sh` invocations inside `(cd "$REPO_ROOT" && env -u CI -u SOLEUR_AFFECTED_DERIVE_CACHE ...)` so `_adc_init` (`test-affected-derive-cache.sh:112`, which requires `$PWD -ef $_r`) stays active even when the test script is invoked from a subdirectory.
  - Keep `B3` refusal checks (`:193-204,213-218`) against `"$TARGET"` directly (they exit `rc=2` in `<0.05 s` during arg parse).
  - Run `B1` (`--print-selection --paths="$P1"` vs `TEST_GROUP=affected`), `B2` (`P_IRREL`, `P_SUBJ`), and `B3` (`positional affected`) against `$SB_B/runner.sh` — verifying byte-identical parity across all 4 classification classes, edge decline/select on `tests/scripts/lint-rule-ids`, and always-on floor on `scripts/lint-guard-contract` in `~15–25 s` total.

#### Research Insights (Phase 3)
- **Preserve `test-affected-kb-consumers.baseline.txt:357-360`:** `scripts/test-all-group-affected` has 4 pinned `knowledge-base` paths in `scripts/test-affected-kb-consumers.baseline.txt`; do not introduce or remove `knowledge-base/...` literals in Part B.
- **`C1b` isolation verified:** `C1b` (`scripts/test-all-group-affected.test.sh:522-534`) scans only `"$TARGET"`, `"$REPO_ROOT/scripts/lib/*.sh"`, and `session-state.sh`, so `$SB_B` has zero interaction with Part B4 or Part C.

### Phase 4 — Post-Merge Follow-Through Probe & Enrollment (CTO ruling `T2` Option 2A)

- Create `scripts/followthroughs/overcap-suites-14159.sh` (executable, `chmod +x`) + companion test `scripts/followthroughs/overcap-suites-14159.test.sh`, following `knowledge-base/engineering/operations/runbooks/followthrough-convention.md` and `scripts/followthroughs/ci-leg-balance-9232.sh`:
  - **Prologue:** xtrace refusal (`case "$-" in *x*) ... exit 78`) when `GH_TOKEN` is set (verified by `scripts/lint-shell-trace-credential-refusal.test.sh`); validate `GH_TOKEN`, `gh`, `jq`, `python3`, and canonical ISO-8601 UTC `SOLEUR_FT_EARLIEST` (never `: "${VAR:?msg}"`, compliant with `scripts/lint-followthrough-varq-ban.sh`).
  - **`lint-followthrough-varq-ban.sh` Rule 3 & `fixture-relative-assert` hygiene:** Hold the 4 non-file suite labels inside a multi-line bash array (`TARGET_SUITES=(\n  "scripts/test-all-affected-c"\n  ...\n)`) so no suite label sits on a `VAR=...` line, and put spaces around `=` inside Python heredocs (`SUITES = [...]`). Assign the 3 real tracked paths (`scripts/suite-weight-exemptions.tsv`, `scripts/suite-durations.tsv`, `scripts/suite-durations-heavy.tsv`) via `VAR="${OVERRIDE:-$REPO_ROOT/scripts/...}"` so Rule 3 positively verifies them. Bind `WORK="$(mktemp -d)"` at top-level in `overcap-suites-14159.sh` (`SITES=0`), and define + call `assert_fixture_dir` at the head of every fixture-writing helper in `overcap-suites-14159.test.sh` (`SITES=0`).
  - **`guard-vacuity-floor.test.sh` hygiene in `overcap-suites-14159.test.sh`:** Place each threshold binding (`MIN_CASES=N`, `MIN_MUTANTS=M`) as one simple assignment per line (no `;`) sitting **flush** (zero blank lines or comments between) immediately above its `if (( ... < ... ))` check, exiting directly with `exit 1` (never via `fail()`).
  - **CREDENTIAL POSTURE:** `secrets=GH_TOKEN` (read-only `actions:read` — already granted in `.github/workflows/scheduled-followthrough-sweeper.yml:50` — via `gh api` with query params in URL, never `-f`).
  - **RETIREMENT:** Delete `scripts/followthroughs/overcap-suites-14159.sh`, `scripts/followthroughs/overcap-suites-14159.test.sh`, the explicit `run_suite "scripts/overcap-suites-14159"` line in `scripts/test-all.sh`, and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` in PR 2 when closing `#14159`.
  - **Logic:** Query `repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=merge_group&status=completed&per_page=50`, keep `conclusion == "success"` with `created_at >= SOLEUR_FT_EARLIEST`, list run artifacts via `gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" | jq -s` (never `--paginate --jq`, per `ci-leg-balance-9232.sh:131-135`), filter BOTH `select(.expired != true)` AND `select(.name | test("^suite-timings-(scripts|scripts-heavy)-[0-9]+$"))`, skip docs-only runs (zero usable timing artifacts), and collect newest `5` qualifying runs where all 4 suites (`scripts/test-all-affected-c`, `scripts/test-all-affected-d`, `scripts/test-all-group-affected`, `scripts/battery-tag-authorship-mutations`) have non-`FAIL`/`KILLED`/`TRIPWIRE`/`skip=` timings.
  - **Exit codes:**
    - `2` (`NOT YET`): `< 5` qualifying post-cutoff runs (or missing prereqs/cutoff).
    - `3` (`CANNOT ESTABLISH`): `gh api` / zip / parse error OR any of `suite-weight-exemptions.tsv`, `suite-durations.tsv`, `suite-durations-heavy.tsv` is missing/unreadable.
    - `1` (`FAIL`): 5 qualifying runs collected, and at least one of the 4 suites has 5-run median `> 600000 ms`.
    - `5` (`ACTION REQUIRED`): 5 qualifying runs collected, all 4 medians `<= 600000 ms`, AND at least one of the 4 temporary rows still exists in `scripts/suite-weight-exemptions.tsv` (or committed weight `> 600000 ms`) — prints the 5 run IDs, all 4 medians, and the exact PR 2 commands (`regenerate-shard-manifest.py --runs 5 --write` light+heavy + drop 4 exemption rows + update `pr-battery-gate-saving-9323.test.sh`).
    - `0` (`PASS`): 5 qualifying runs collected, all 4 medians `<= 600000 ms`, AND all 4 temporary rows are absent from `scripts/suite-weight-exemptions.tsv` with committed weights `<= 600000 ms`.
- Register `run_suite "scripts/overcap-suites-14159" bash scripts/followthroughs/overcap-suites-14159.test.sh` explicitly in `scripts/test-all.sh` (beside sibling follow-through test registrations around line 6432; matches `scripts/lint-orphan-test-suites.sh:193` Surface 1 directly, auto-derives `edge:derived` from the `.test.sh` arg, and leaves `f1` `_MIN_ALWAYS_ON_DECLARED=113` and `dup1` untouched).
- Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` so the single new registration `scripts/overcap-suites-14159` gets its `floor` row in `scripts/suite-durations.tsv` and leg assignment in `scripts/suite-shard-legs.tsv` with zero incumbent churn (verified live dry-run: `860 tabled, 860 pinned verbatim, 0 moved`).
- Enroll `#14159` with label `follow-through` and column-0 unfenced directive (`script=scripts/followthroughs/overcap-suites-14159.sh`, `earliest=<PR 1 filing/merge UTC timestamp>`, `secrets=GH_TOKEN`) — observing the worktree caveat (`followthrough-convention.md:106-112`) — and dry-run `gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-14159-split-overcap-suites -f dry_run=true`.

## Research Insights

### Premise Validation (Phase 0.6)
- **Cited issues/PRs verified live (`2026-12-16`):** `#14159` (`OPEN`), `#14042` (`CLOSED`), `#14252` (`OPEN` — blocked on `#14159` splitting Leg `8/12`), `#11556` (`OPEN`).
- **Collision pre-check (`plugins/soleur/scripts/collision-precheck.sh 14159`):** Only open PR is our own draft PR `#14263` (`foreign=none`).
- **ADR corpus verified:** `ADR-240` (shard assignment derived data, `--incremental` vs `--runs 5`), `ADR-242` (affected gate, derive cache, follow-throughs, `src=estimate` precedent), `ADR-276` (`merge_group` full-battery authority + oracle lane), `ADR-313` (`--rows` arm-split convention and checklist in `ci-test-scripts-sharding.md:974-1028`). No planned mechanism sits in any ADR's rejected-alternatives table.
- **Empirical CI baseline (`merge_group` run `49736498001`, 2026-12-16):** Extracted per-row timestamps directly from GitHub Actions job logs for all 4 over-cap suites, `test-all-affected-b` (`582.1 s`), `jump-flip-preflight` (`461.7 s`), and `hook-suite-dep-unresolved` (`293.3 s`).

### Mechanism Minimality Gate (Phase 0.6b)
- **Property List:**
  1. `scripts/test-all-affected-c`, `scripts/test-all-affected-d`, `scripts/test-all-group-affected`, and `scripts/battery-tag-authorship-mutations` each execute with a 5-run `merge_group` median `<= 600,000 ms` with zero lost test coverage or assertion weakening.
  2. Leg `8/12` (`scripts/test-all-affected-c`) drops below `600,000 ms` to unblock `#14252` (`SOLEUR_TEST_JOBS=2` rollout).
  3. All four temporary rows in `scripts/suite-weight-exemptions.tsv` are removed only after 5 post-merge `merge_group` runs empirically confirm `<= 600,000 ms`, enforced by an automated follow-through probe rather than human memory.
  4. All existing shard-totality, manifest, corpus-weight-budget, oracle-lane, pr-battery-gate, vacuity-floor, and repo-write-boundary invariants stay green.
- **Cut List:**
  - `test-scripts-heavy` K=3->K=4 widening + `battery-tag-authorship-mutations` `--rows` split -> property 1 -> already satisfied by 30-line frontier + `xargs -0 grep` optimization in `battery-tag-authorship.test.sh` (cuts `702 s -> ~80 s` with 0 matrix/runner churn).
  - Adding a 5th `scripts/test-all-affected-e` arm -> properties 1, 2 -> already satisfied by `SANDBOX_EXTRA_KEEP` + isolated sandbox derive-cache + 4-arm boundary rebalance (`33-35` / `36-38`, zero new `--rows` arm labels).
  - Splitting `scripts/test-all-group-affected` into `--rows` arms -> property 1 -> counterproductive (doubles cold-cache cost); already satisfied by trimming Part B's sandboxed copy of `$TARGET`.
  - Modifying `scripts/jump-flip-preflight` or `.claude/hooks/hook-suite-dep-unresolved.test.sh` -> not required by properties 1–4 (both already `< 600,000 ms`, no exemption rows; CTO ruling `T3`).

### Value-Proposition Measurement (Phase 0.6c)
- **Measurement commands:**
  - Committed CI 5-run `merge_group` medians: `grep -E '^(scripts/test-all-affected|scripts/test-all-group-affected|scripts/battery-tag-authorship-mutations)' scripts/suite-durations.tsv scripts/suite-durations-heavy.tsv` (`1,049,311 ms`, `866,420 ms`, `633,622 ms`, `701,940 ms`).
  - Per-row CI breakdown: `gh api --allow-escape-sequences /repos/jikig-ai/soleur/actions/jobs/<id>/logs` on green `merge_group` run `49736498001` (`test-all-affected-c` `1,923.5 s` = `1,572.3 s` in 7 `--print-selection` calls + `320 s` in 25 `run_arm` calls; `test-all-affected-d` `561.9 s` = `560.7 s` in 62 `run_arm` calls + `0.5 s` Block 38; `test-all-group-affected` `676.9 s` = `670.0 s` in 5 Part-B `--print-selection` calls + `6.7 s` Part A/B4/C; `battery-tag-authorship-mutations` `748.3 s` = `17 × ~44 s`).
  - Local Stage A vs Stage B+C breakdown: `battery-tag-authorship.test.sh` `90.29 s` total vs `--enumerate all` `0.79 s` + `--enumerate-commands all` `0.71 s` (`98.3%` Stage B+C); `20x _adc_lookup` warm = `0.32 s` (`~16 ms/suite`, projecting 62 warm 20-suite `run_arm` calls to `~65–95 s` CI).
- **Projected CI medians post-PR 1:**
  - `scripts/test-all-affected-c`: `1,049 s -> ~310–350 s` (`-67%` to `-70%`)
  - `scripts/test-all-affected-d`: `866 s -> ~330–370 s` (`-57%` to `-62%`)
  - `scripts/test-all-group-affected`: `634 s -> ~20–35 s` (`-95%`)
  - `scripts/battery-tag-authorship-mutations`: `702 s -> ~60–110 s` (`-84%` to `-91%`)
  - Bonus: `scripts/test-all-affected-b` (`576 s -> ~250 s`), `scripts/battery-tag-authorship` (`34 s -> ~3–5 s`).

### Key Institutional Learnings Incorporated
- `2026-11-07-a-row-resplit-stales-every-literal-range-in-the-corpus.md`: Sweep every `--rows 33-36` / `37-38` literal across `scripts/`, `.github/`, `plugins/`, and runbooks (verified exact 3 code/test sites + 1 live runbook table row; `test-all-pr-battery-gate.test.sh:611` has TWO occurrences on line 611).
- `2026-10-10-a-declared-edge-must-say-what-the-walker-reads-and-a-malformed-one-must-fail-wide.md`: Keep `build_sandbox`'s default keep-list size unchanged (`of=16` for `p1`) by splicing `SANDBOX_EXTRA_KEEP` as a separate `case` arm.
- `2026-12-14-shard-rebalance-overfetch-expired-artifacts-and-awk-pin-coercion.md`: Filter `"expired": true` artifacts and docs-only runs in `overcap-suites-14159.sh`; preserve exact `fixture-relative-assert.baseline.txt` counts (`12` for `test-all-affected.test.sh`, `3` for `battery-tag-authorship.test.sh`, `0` for `test-all-group-affected.test.sh` and `overcap-suites-14159.{sh,test.sh}`).
- `2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`: Drain stdin in failable stubs and test `overcap-suites-14159.test.sh` under ignored SIGPIPE.
- `2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`: Size all four suites with >200 s margin under `600 s` so 1.45x–1.86x slow-VM bimodal variance cannot flip a 5-run median back over the cap.

### Verify-the-Negative Audit (Deepen-Plan Phase 4.45)

| Negative Claim | Verdict | Live Codebase Evidence |
|---|---|---|
| Sandbox cache never touches live `.soleur/` | **Confirmed** | `git grep -n '\.soleur' scripts/lib/test-affected-derive-cache.sh` shows ONLY 2 executable lines (`:117`, `:291`); both are patched inside `build_sandbox`'s `python3` heredoc with `count == 1` assertions. |
| Zero new `--rows` arm labels | **Clarified & Confirmed** | Rebalanced `-c` (`33-35`) / `-d` (`36-38`) adds `0` `--rows` arm labels (no `-e`); Phase 4 registers `+1` follow-through test label (`scripts/overcap-suites-14159`). |
| `0` residual `33-36` / `37-38` range literals under `scripts/ .github/ plugins/` | **Confirmed** | Whole-repo `git grep -n -E '33-36\|37-38'` (excl. archives) hits ONLY `scripts/test-all.sh:7931,7932,7940,7942`, `scripts/ci-oracle-lane-suites.txt:45,46`, `scripts/test-all-pr-battery-gate.test.sh:611` (both occurrences), and `ci-test-scripts-sharding.md:31` (+ historical `:497` log). |
| No C4 model impact | **Confirmed** | `git grep -n -E 'test-all\|shard\|suite-durations\|battery-tag\|overcap' knowledge-base/engineering/architecture/diagrams/` returns `0` hits. |
| Zero incumbent manifest churn in PR 1 | **Confirmed** | Live dry-run `python3 scripts/regenerate-shard-manifest.py --incremental` reports `860 tabled (860 pinned verbatim, 0 moved)`. |

## Open Code-Review Overlap

- `#7942: Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate` (touches `scripts/test-all.sh`) — **Acknowledge:** unrelated naming/registration cleanup for two `plugins/soleur/test/*.mutation.sh` files; this plan only edits two `--rows` range literals and adds one follow-through test registration in `scripts/test-all.sh`.

## Files to Edit

- `scripts/battery-tag-authorship.test.sh` — frontier-only Stage B fixpoint + batched `xargs -0 grep` in Stage B & Stage C (preserving all 20 mutation anchors and byte-identical census output).
- `scripts/test-all-affected.test.sh` — add opt-in `SANDBOX_EXTRA_KEEP` and `SANDBOX_USE_CACHE=1` (isolated `$TESTROOT/adc-cache/$_ADC_SCHEMA` + patched `chmod` at `:291`), unmodified sandbox reuse in `run_arm()` gated on full source-path equality (protecting `AFF_LIB` overrides `t17`, `t13`, `t14`, `t15`, `t15b`), self-check guard assertions for cache isolation, move `f2b`/`f2w`/`f2y`/`f2z`/`f2d` to `SANDBOX_EXTRA_KEEP` + `run_arm`, and raise `tg6` `timeout 300` -> `timeout 600`.
- `scripts/test-all-group-affected.test.sh` — trim Part B's copy of `$TARGET` to a multi-class keep-list with isolated `$TMP/adc-cache/$_ADC_SCHEMA` (disabled whenever `TARGET != "$REPO_ROOT/scripts/test-all.sh"`).
- `scripts/test-all.sh` — update `-c`/`-d` `--rows` ranges (`33-35` / `36-38` on both `run_suite` and `skip_suite` at `:7931-7942`), and register `run_suite "scripts/overcap-suites-14159" bash scripts/followthroughs/overcap-suites-14159.test.sh`.
- `scripts/ci-oracle-lane-suites.txt` — update `-c`/`-d` `--rows` ranges (`33-35` / `36-38` at `:45-46`).
- `scripts/test-all-pr-battery-gate.test.sh` — update `--rows 37-38` mutation anchor to `--rows 36-38` (`:611`).
- `scripts/suite-durations.tsv` — incremental parity delta (`+1` `floor` row for `scripts/overcap-suites-14159` via `regenerate-shard-manifest.py --incremental --write`; incumbent rows byte-identical).
- `scripts/suite-shard-legs.tsv` — incremental parity delta (`+1` leg row for `scripts/overcap-suites-14159` via `regenerate-shard-manifest.py --incremental --write`; incumbent rows byte-identical).
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — update current-topology `--rows` prose (`:31`) from `33-36/37-38` to `33-35/36-38`.

## Files to Create

- `scripts/followthroughs/overcap-suites-14159.sh` — post-merge 5-run `merge_group` median & exemption-removal verification probe (`exit 0/1/2/3/5/78`).
- `scripts/followthroughs/overcap-suites-14159.test.sh` — fixture & mutation suite covering every exit path, expired/docs-only artifact filtering, SIGPIPE-ignored failable stubs, xtrace refusal, and assertion/mutant floors.

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user runtime impact; internal CI required checks (`test-scripts`, `test-scripts-heavy`, `oracle-index-check`) could either fail noisily (blocking internal PR merges) or silently weaken regression detection on affected-test selection or tag-authorship guards.
- **If this leaks, the user's data / workflow / money is exposed via:** No user data, credentials, or production runtime surface is touched; only internal CI test scripts, manifest TSVs, and a read-only `GH_TOKEN` (`actions:read`) follow-through probe run inside GitHub Actions.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Pure internal CI test-machinery optimization and post-merge verification probe touching zero production runtime, auth, data, billing, or user-facing surfaces.

## Observability

```yaml
liveness_signal:
  what: "Daily scheduled-followthrough-sweeper.yml execution of scripts/followthroughs/overcap-suites-14159.sh against post-merge green merge_group ci.yml runs and weekly shard-balance-watch drift report"
  cadence: "daily (scheduled-followthrough-sweeper.yml) and per-merge (ci.yml suite-timings-scripts-* / suite-timings-scripts-heavy-* artifacts)"
  alert_target: "GitHub issue #14159 comments (sweeper posts ACTION REQUIRED / FAIL / CANNOT ESTABLISH) and ci-shard-balance-watch tracker"
  configured_in: ".github/workflows/scheduled-followthrough-sweeper.yml and scripts/followthroughs/overcap-suites-14159.sh"

error_reporting:
  destination: "GitHub Actions workflow step logs and automated comments on GitHub issue #14159"
  fail_loud: "overcap-suites-14159.sh exits 1 (FAIL) if any 5-run merge_group median > 600000 ms, 3 (CANNOT ESTABLISH) on API/parse error, 5 (ACTION REQUIRED) when ready for PR 2 exemption removal; CI test-all-corpus-weight-budget.test.sh exits 1 on any cap or exemption invariant violation"

failure_modes:
  - mode: "One of the 4 suites still measures > 600,000 ms median over 5 post-merge merge_group runs"
    detection: "scripts/followthroughs/overcap-suites-14159.sh computes 5-run medians from suite-timings-* artifacts and exits 1 with per-suite medians and run IDs"
    alert_route: "scheduled-followthrough-sweeper.yml posts FAIL comment on #14159"
  - mode: "Isolated sandbox derive-cache leaks writes into live .soleur/cache or replays stale edges on a mutated / AFF_LIB-overridden arm"
    detection: "In-suite self-check assertions in test-all-affected.test.sh + repo-write-boundary.sh worktree diff check fail the suite immediately"
    alert_route: "CI test-scripts / oracle-index-check fails merge-blocking check"
  - mode: "Range-literal drift between scripts/test-all.sh, scripts/ci-oracle-lane-suites.txt, and scripts/test-all-pr-battery-gate.test.sh"
    detection: "scripts-shard-totality.test.sh, ci-oracle-lane.test.sh (MEMBER-ARGV-DRIFT), and test-all-pr-battery-gate.test.sh fail deterministically"
    alert_route: "CI test-scripts fails merge-blocking check"

logs:
  where: "GitHub Actions run logs and suite-timings-scripts-* / suite-timings-scripts-heavy-* artifacts (ci.yml, scheduled-followthrough-sweeper.yml)"
  retention: "14 days for suite-timings-* artifacts, 90 days for GitHub Actions logs, permanent for #14159 sweeper comments"

discoverability_test:
  command: "python3 -c \"import pathlib; t=pathlib.Path('scripts/suite-weight-exemptions.tsv').read_text(); print('exemptions_rows=' + str(sum(1 for l in t.splitlines() if l and not l.startswith('#'))))\""
  expected_output: "exemptions_rows="
```

## Guard Contract

### Guard 1 — Sandbox derive-cache isolation and mutation non-contamination (`test-all-affected.test.sh` & `test-all-group-affected.test.sh`)

**Property.** No sandboxed `run_arm` or Part-B invocation may consult or populate the derive cache when any runner/lib input is mutated or overridden, nor write/chmod any path under `$REPO_ROOT/.soleur/`.

**Assembly.** Every sandboxed runner build flows through `build_sandbox` + `run_arm` in `scripts/test-all-affected.test.sh` (and the Part-B sandbox builder in `scripts/test-all-group-affected.test.sh`). Cache opt-in (`SANDBOX_USE_CACHE=1`) is evaluated exclusively inside `run_arm`'s eight-condition predicate (checking `SANDBOX_LIB == with-lib`, unset `SANDBOX_MUT_OLD`/`SANDBOX_MUT2_OLD`/`SANDBOX_MANIFEST_DIR`, and exact path equality of `AFF_LIB`, `REL_LIB`, `RWB_LIB`, `RUNNER` against canonical `$REPO_ROOT` paths; in `test-all-group-affected.test.sh`, exact equality `TARGET == "$REPO_ROOT/scripts/test-all.sh"`), and the sandboxed `test-affected-derive-cache.sh` patches both `_ADC_DIR` (`:117`) and `chmod` (`:291`) to `$TESTROOT/adc-cache/$_ADC_SCHEMA` (or `$TMP/adc-cache/$_ADC_SCHEMA`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `AFF_LIB == "$REPO_ROOT/scripts/lib/test-affected-paths.sh"` conjunct from `run_arm`'s cache gate so `t17`/`t13`/`t14`/`t15`/`t15b` consult the cache | RED (mutated-arm cache-absence assertion and/or `t13`–`t17` edge assertions fail) |
| 2 | Remove the `chmod 700` patch (`:291`) or `_ADC_DIR` patch (`:117`) from the sandboxed cache lib copy | RED (`build_sandbox` `sub_once` assert or live `.soleur/` untouched check fails) |
| 3 | Add a second `SANDBOX_MUT2_OLD` mutation with `SANDBOX_MUT_OLD` unset (or second `AFF_LIB` override after a compliant first call) to verify the gate evaluates every call, not only the first | RED (second mutated/overridden call still omits cache lib and passes `SOLEUR_AFFECTED_DERIVE_CACHE=0`) |
| 4 | (Harness row — suite edit) Neuter the cache-isolation self-check assertion helper or drop its `cases=$((cases + 1))` increment | RED (instrument self-test / `PASS+FAIL != cases` conservation / `ROWS_BLOCK_CASES` floor fails) |
| 5 | (Must-PASS non-canonical input) Unmodified `with-lib` `run_arm` with `SANDBOX_EXTRA_KEEP` set to a valid label (e.g., `scripts/rename-guard`) | PASS (builds keyed sandbox, shares `$TESTROOT/adc-cache/v1`, leaves `$REPO_ROOT/.soleur` untouched) |

### Guard 2 — Post-merge 5-run `merge_group` over-cap verification probe (`scripts/followthroughs/overcap-suites-14159.sh`)

**Property.** `overcap-suites-14159.sh` exits `0` iff at least 5 qualifying post-cutoff green `merge_group` runs confirm all 4 target suites have medians `<= 600,000 ms` AND all 4 temporary rows are removed from `scripts/suite-weight-exemptions.tsv` with committed weights `<= 600,000 ms`, never closing on partial, expired, docs-only, or pre-cutoff runs.

**Assembly.** Every run-listing, artifact-filtering, timing-extraction, median-computation, and exemption-table check flows through `scripts/followthroughs/overcap-suites-14159.sh` invoked by `scripts/sweep-followthroughs.sh` under `env -i` with `secrets=GH_TOKEN` and `SOLEUR_FT_EARLIEST`, verified by `scripts/followthroughs/overcap-suites-14159.test.sh` (registered in `scripts/test-all.sh`) under ignored SIGPIPE.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Bypass the `expired == true` artifact filter or `created_at >= SOLEUR_FT_EARLIEST` cutoff check | RED (expired-artifact and pre-cutoff fixture rows fail — probe must return `exit 2` NOT YET, never `0`/`5`) |
| 2 | Bypass the 4-suite median `<= 600000` check on the 2nd, 3rd, or 4th suite (testing stop-at-first bug: suite 1 `<= 600000`, suite 4 `= 650000`) | RED (second-member breach fixture must exit `1` FAIL, not `0`/`5`) |
| 3 | Bypass the `suite-weight-exemptions.tsv` presence check so 5 passing runs exit `0` while exemptions remain committed | RED (exemptions-still-present fixture must exit `5` ACTION REQUIRED, never `0`) |
| 4 | (Dispatch / vacuity) Force `qualifying=0` or remove the xtrace refusal prologue (`exit 78`) | RED (under-sample must exit `2` NOT YET and `bash -x` with `GH_TOKEN` must exit `78`; `overcap-suites-14159.test.sh` pins exact assertion and mutant counts) |
| 5 | (Must-PASS non-canonical input) 5 qualifying post-cutoff runs interspersed with 2 docs-only runs (0 artifacts) and 1 expired-artifact run, all 4 medians `<= 600000`, exemptions already removed and committed weights `<= 600000` | PASS (`exit 0` with all 4 medians and 5 run IDs printed) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14159] Re-split `--rows` arms (following the ADR-313 arm-split checklist in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`) or optimize real-corpus walks in `test-all-affected.test.sh` / `test-all-group-affected` / `battery-tag-authorship-mutations` (~1-2 focused PRs)." | Phases 1, 2, 3 (`scripts/battery-tag-authorship.test.sh`, `scripts/test-all-affected.test.sh`, `scripts/test-all-group-affected.test.sh`, `scripts/test-all.sh`, `scripts/ci-oracle-lane-suites.txt`, `scripts/test-all-pr-battery-gate.test.sh`) | mapped |
| 2 | "[issue #14159] All four suites measure `<= 600,000 ms` on a 5-run `merge_group` median window." | Phases 1–4 + `scripts/followthroughs/overcap-suites-14159.sh` (post-merge 5-run `merge_group` verification gate per CTO ruling `T2`) | mapped |
| 3 | "[issue #14159] All four temporary rows removed from `scripts/suite-weight-exemptions.tsv`." | Phase 4 (`overcap-suites-14159.sh` emits `ACTION REQUIRED` -> PR 2 removes all 4 rows after 5 post-merge `merge_group` runs confirm `<= 600,000 ms`, per CTO ruling `T2` Option 2A; PR 1 uses `Ref #14159` so issue stays open until PR 2 completes) | mapped |
| 4 | "[brief] Splitting `scripts/test-all-affected-c` below the 600 s corpus cap in this issue directly unblocks #14252's 1-line `SOLEUR_TEST_JOBS: \"2\"` rollout in `.github/workflows/ci.yml`." | Phase 2 (`test-all-affected-c` reduced from `1,049 s` median / `1,924 s` slow VM to `~310–350 s` median) | mapped |
| 5 | "[brief] Also triage the two adjacent near-cap suites cited in #14159 (`scripts/jump-flip-preflight` and `.claude/hooks/hook-suite-dep-unresolved.test.sh`) and decide whether any cheap fix belongs in scope or out of scope." | Non-Goals + CTO ruling `T3` (Option 3A) | descoped — justification: both suites sit strictly under `CORPUS_SUITE_CAP_MS=600000` (`509,421 ms` and `255,494 ms`), carry zero exemptions, do not block `#14252`, and altering `hook-suite-dep-unresolved`'s two `arm` guards changes macOS local test portability semantics (CTO ruling `T3`). |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/battery-tag-authorship.test.sh` (Phase 1) | "optimize real-corpus walks in `test-all-affected.test.sh` / `test-all-group-affected` / `battery-tag-authorship-mutations`" (ask 1) | asked |
| `scripts/test-all-affected.test.sh` (Phase 2) | "optimize real-corpus walks in `test-all-affected.test.sh`" + "Re-split `--rows` arms" (asks 1, 4) | asked |
| `scripts/test-all-group-affected.test.sh` (Phase 3) | "optimize real-corpus walks in ... `test-all-group-affected`" (ask 1) | asked |
| `scripts/test-all.sh` (`-c`/`-d` `--rows` rebalance + follow-through registration) | "Re-split `--rows` arms (following the ADR-313 arm-split checklist...)" (asks 1, 2) | asked |
| `scripts/ci-oracle-lane-suites.txt` & `scripts/test-all-pr-battery-gate.test.sh` | — | inferred — justification: mandatory ADR-313 / `ci-oracle-lane.test.sh` (`MEMBER-ARGV-DRIFT`) and `test-all-pr-battery-gate.test.sh:611` (`sub_once` anchor) parity sites required whenever `test-all-affected-{c,d}` `--rows` ranges change. |
| `scripts/followthroughs/overcap-suites-14159.sh` + `.test.sh` + incremental `scripts/suite-{durations,shard-legs}.tsv` delta | "All four suites measure `<= 600,000 ms` on a 5-run `merge_group` median window" + "All four temporary rows removed from `scripts/suite-weight-exemptions.tsv`" (asks 2, 3) | inferred — justification: required by plan Phase 2.9.1 (Soak Follow-Through Enrollment) and CTO ruling `T2` Option 2A so the post-merge 5-run `merge_group` verification and PR 2 exemption removal are automated rather than left to human memory, and `test-all-corpus-weight-budget.test.sh` / `scripts-shard-manifest.test.sh` require `--incremental --write` parity for the new registered test. |
| `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` | — | inferred — justification: line 31 literally restates `33-36/37-38`; updating in lockstep prevents live runbook drift (`2026-11-07-a-row-resplit-stales-every-literal-range-in-the-corpus.md`). |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `knowledge-base`
- Planned files: 11 (9 edited, 2 created) | Estimated changed lines: ~450
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (PR 1 lands all 4 suite reductions + follow-through probe; PR 2 is a small post-merge re-price + exemption-removal PR once 5 real `merge_group` runs complete, per CTO ruling `T2`).

## Domain Review

**Domains relevant:** Engineering

### Engineering (CTO)

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`, Rule interface) issued binding rulings `T1`–`T4` on 2026-12-16 (recorded in `decision-challenges.md`): approved Option 1A (in-place optimizations + 4-arm `-c`/`-d` rebalance, raising `tg6` `timeout 300 -> 600`), Option 2A (two-stage post-merge 5-run `merge_group` measurement + follow-through probe before PR 2 exemption removal), Option 3A (adjacent near-cap suites out of scope), and Option 4A (isolated `$TESTROOT/adc-cache/$_ADC_SCHEMA` gated on 8 source-equality preconditions + patching `test-affected-derive-cache.sh:117,291`). No other domains (Product, Marketing, Operations, Legal, Sales, Finance, Support) are affected.

## Architecture Decision (ADR/C4)

- **ADR:** No new ADR or amendment required. This plan strictly follows existing `ADR-240` (shard assignment derived data + `--incremental`), `ADR-242` (affected gate + derive cache + follow-through enrollment), `ADR-276` (`merge_group` full-battery authority + oracle lane), and `ADR-313` (`--rows` arm-split convention).
- **C4 views:** No C4 impact. All three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read in full; checked external human actors, external systems/vendors, containers/data-stores, and actor↔surface access relationships — none model `scripts/test-all.sh`, CI shard `--rows` splits, or follow-through soak scripts. Verified with green `bash plugins/soleur/test/c4-count-parity.test.sh` (13 passed, 0 failed).

## Acceptance Criteria

- [ ] **AC1 (`battery-tag-authorship` optimization & parity):** `scripts/battery-tag-authorship.test.sh` produces byte-identical sorted census output (`roots`, `closure`, `occurrences`, `offenders`, `suppressed`, `exempt`, `depth`) before vs after optimization, finishes locally in `<= 15 s` (down from `90.29 s`), and `bash scripts/battery-tag-authorship-mutations.test.sh` passes `20/20` assertions locally in `<= 120 s` (projecting `<= 120,000 ms` on CI heavy leg `2/3`).
- [ ] **AC2 (`test-all-affected` optimization, cache isolation & 4-arm rebalance):**
  - `scripts/test-all-affected.test.sh` implements opt-in `SANDBOX_EXTRA_KEEP` (separate `case` arm, keeping `repo-write-boundary.test.sh` byte-identical) and `SANDBOX_USE_CACHE=1` (copy + patch `:117` and `:291` inside `build_sandbox`'s `python3` heredoc, preserving `12` baseline rows in `fixture-relative-assert.baseline.txt`), `ENV_SCRUB` extended with `-u SOLEUR_AFFECTED_DERIVE_CACHE -u SANDBOX_EXTRA_KEEP -u SANDBOX_USE_CACHE`, `run_arm` handling `SANDBOX_MUT_OLD || SANDBOX_MUT2_OLD` + unmodified sandbox reuse + 8-condition cache gate (protecting all `SANDBOX_MUT*`, `SANDBOX_LIB != with-lib`, and `AFF_LIB`-override rows `t17`, `t13`, `t14`, `t15`, `t15b`), 4 self-check guard assertions placed inside Block 32 (`ROWS_BLOCK_CASES[31]` `18 -> 19`) and Block 34 (`ROWS_BLOCK_CASES[33]` `15 -> 18`) with `MIN_CASES` `253 -> 257`, `f2b`/`f2w`/`f2y`/`f2z`/`f2d` migrated to `SANDBOX_EXTRA_KEEP` + `run_arm`, and `tg6` `timeout 300 -> 600`.
  - All 4 arms (`--rows 1-13`, `--rows 14-32`, `--rows 33-35`, `--rows 36-38`) pass locally with `0` failures and updated per-block `ROWS_BLOCK_CASES` / `MIN_CASES` floors.
  - Range literals updated in lockstep across `scripts/test-all.sh:7931-7942`, `scripts/ci-oracle-lane-suites.txt:45-46`, `scripts/test-all-pr-battery-gate.test.sh:611` (both occurrences), and `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md:31`; `git grep -n -E 'rows (33-36|37-38)' -- scripts/ .github/ plugins/` returns `0` matches.
- [ ] **AC3 (`test-all-group-affected` Part B optimization):** `scripts/test-all-group-affected.test.sh` runs Part B against an 8-suite trimmed sandbox copy of `$TARGET` spanning all 4 classification classes (including genuine `edge:derived` `scripts/lint-workflow-install-sites`) with isolated `$TMP/adc-cache/$_ADC_SCHEMA` (disabled when `TARGET != "$REPO_ROOT/scripts/test-all.sh"`), executed under `(cd "$REPO_ROOT" && env -u CI -u SOLEUR_AFFECTED_DERIVE_CACHE ...)`, preserves `0` rows in `fixture-relative-assert.baseline.txt` and pinned paths in `test-affected-kb-consumers.baseline.txt`, passes all `44` assertions with `0` failures, and finishes locally in `<= 60 s` (projecting `<= 40,000 ms` in CI).
- [ ] **AC4 (Post-merge follow-through probe & enrollment):** `scripts/followthroughs/overcap-suites-14159.sh` and `scripts/followthroughs/overcap-suites-14159.test.sh` exist, pass `lint-followthrough-varq-ban.sh`, `guard-vacuity-floor.test.sh`, `lint-shell-trace-credential-refusal.test.sh`, `fixture-scan.py --rule relative` (`SITES=0`), and all unit/mutation/SIGPIPE/xtrace rows, are registered in `scripts/test-all.sh` with incremental manifest parity (`scripts/suite-durations.tsv` + `scripts/suite-shard-legs.tsv` via `regenerate-shard-manifest.py --incremental --write`), and `#14159` is enrolled with label `follow-through` + column-0 unfenced directive (dry-run verified on `scheduled-followthrough-sweeper.yml`).
- [ ] **AC5 (All coupled CI guards & corpus invariants green):** All of the following pass with `0` failures:
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash scripts/ci-oracle-lane.test.sh`
  - `bash scripts/test-all-pr-battery-gate.test.sh`
  - `bash scripts/test-all-infra-coverage-notice.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/lint-followthrough-varq-ban.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash scripts/lint-shell-trace-credential-refusal.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
  - `bash scripts/test-affected-derive-cache.test.sh`
- [ ] **AC6 (PR 1 lifecycle integrity):** PR 1 body uses `Ref #14159` (NOT `Closes #14159`), keeps `scripts/suite-weight-exemptions.tsv` and incumbent `scripts/suite-durations*.tsv` rows byte-identical, and documents the exact PR 2 re-price + exemption-removal closure procedure once `overcap-suites-14159.sh` reports `ACTION REQUIRED` across 5 post-merge `merge_group` runs.

## Test Scenarios

- **TS1 (`unit` / differential — `battery-tag-authorship.test.sh` parity & mutations):**
  - Given the pre-edit and post-edit `scripts/battery-tag-authorship.test.sh`, when both run against HEAD, then their sorted census output and summary counts (`roots`, `closure`, `occurrences`, `offenders`, `unclassified`, `out-of-class`) are byte-identical, and `bash scripts/battery-tag-authorship-mutations.test.sh` passes `20/20` assertions.
- **TS2 (`integration` — `test-all-affected.test.sh` 4-arm tiling, cache isolation & mutation non-contamination):**
  - Given the updated `scripts/test-all-affected.test.sh` with `--rows 1-13`, `14-32`, `33-35`, `36-38`, when each arm runs, then all 4 arms exit `0` with all `ROWS_BLOCK_CASES` floors met, unmodified `with-lib` arms populate `$TESTROOT/adc-cache/v1` without writing `$REPO_ROOT/.soleur`, and `t13`–`t17` (`AFF_LIB` override) + `SANDBOX_MUT_OLD` arms run without any sandbox cache lib.
- **TS3 (`integration` — `test-all-group-affected.test.sh` alias parity & override safety):**
  - Given the updated `scripts/test-all-group-affected.test.sh`, when run normally (`TARGET == $REPO_ROOT/scripts/test-all.sh`) and when driven against a mutated `TESTALL_TARGET_OVERRIDE` copy (e.g., removing `TEST_GROUP=affected` normalization), then normal run passes `44/44` in `<= 60 s` and mutated `TESTALL_TARGET_OVERRIDE` disables the derive cache and fails loudly on Part B.
- **TS4 (`integration` — coupled shard/oracle/pr-gate/corpus-budget guards):**
  - Given the rebalanced `--rows 33-35` / `36-38` registrations and the incrementally registered `scripts/overcap-suites-14159`, when all 13 guards in AC5 execute, then every guard passes `0` failures and `git grep -n -E 'rows (33-36|37-38)' -- scripts/ .github/ plugins/` returns `0` matches.
- **TS5 (`unit` — `overcap-suites-14159.test.sh` exit-code matrix & SIGPIPE):**
  - Given synthetic `gh` fixtures covering `<5` post-cutoff runs (`exit 2`), expired/docs-only runs skipped (`exit 2`), `5` qualifying runs with 1 suite median `> 600000 ms` (`exit 1`, testing both 1st and 4th suite), `5` qualifying runs all `<= 600000 ms` with exemptions present (`exit 5`), `5` qualifying runs all `<= 600000 ms` with exemptions removed and weights `<= 600000 ms` (`exit 0`), API error (`exit 3`), and `bash -x` with `GH_TOKEN` (`exit 78`), when `bash scripts/followthroughs/overcap-suites-14159.test.sh` runs under ignored SIGPIPE, then every fixture and every mutation row passes.

## Non-Goals

- **Removing the 4 temporary rows from `scripts/suite-weight-exemptions.tsv` or re-pricing incumbent `src=measured` weights in PR 1:** Deferred to PR 2 after 5 post-merge green `merge_group` runs confirm `<= 600,000 ms` medians (CTO ruling `T2` Option 2A; enforced automatically by `scripts/followthroughs/overcap-suites-14159.sh`).
- **Modifying `scripts/jump-flip-preflight` (`509,421 ms`) or `.claude/hooks/hook-suite-dep-unresolved.test.sh` (`255,494 ms`):** Both are below `CORPUS_SUITE_CAP_MS=600000`, carry no exemptions, and do not block `#14252` (CTO ruling `T3` Option 3A).
- **Flipping `SOLEUR_TEST_JOBS: "2"` in `.github/workflows/ci.yml`:** Tracked separately in `#14252` once `#14159` lands and serial weights are re-priced.
- **Widening `test-scripts` (`K=12`), `test-scripts-heavy` (`K=3`), or `oracle-index-check` (`K=5`) matrix leg counts, or modifying `scripts/lib/test-affected-derive-cache.sh` production behavior.**

## References

- Issue: `#14159`, Epic `#11556`, `#14042`, `#14252`
- CTO rulings: `knowledge-base/project/specs/feat-one-shot-14159-split-overcap-suites/decision-challenges.md`
- Runbooks: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`
- ADRs: `ADR-240`, `ADR-242`, `ADR-276`, `ADR-313`
