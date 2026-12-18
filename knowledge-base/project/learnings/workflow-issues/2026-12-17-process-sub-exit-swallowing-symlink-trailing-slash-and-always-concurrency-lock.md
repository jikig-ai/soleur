---
title: "Process-substitution exit swallowing, POSIX trailing-slash symlink bypass, and GitHub Actions if: always() concurrency locks"
date: 2026-12-17
category: workflow-issues
module: ci-measurement-and-bash-guards
tags:
  - github-actions
  - concurrency
  - bash
  - process-substitution
  - symlinks
  - anti-vacuity
  - epic-11556
issue: "#14041"
pr: "#14316"
---

# Learning: Process-substitution exit swallowing, POSIX trailing-slash symlink bypass, and GitHub Actions `if: always()` concurrency locks

## Problem

While building the on-demand required-check latency decomposer (`scripts/decompose-check-latency-14041.sh`) and auditing a 30-run live sample for `#14041` (epic `#11556`), we uncovered both a live CI bottleneck class and several subtle Bash guard/testing failure modes during implementation and multi-seat review:

1. **Live CI zombie concurrency lock:** `.github/workflows/pr-quality-guards.yml` uses workflow-level `concurrency: cancel-in-progress: ${{ github.event_name == 'pull_request' }}`, but advisory job `jobs.quality-advisory` declares `if: always() && github.event_name == 'pull_request'` without `!cancelled()`. On superseded PR pushes, `quality-advisory` still starts after `detect` is cancelled, runs ~7.5+ min on the dead commit, and holds the workflow concurrency lock while the new PR head sits frozen (`tail_mean_conc = 363-481s`, filed as `#14319`). Conversely, adding `!cancelled()` to required check `ci.yml` `jobs.test` is prohibited under `ADR-032`/`ADR-276` Decision 4 because a `skipped` required check passes fail-open.
2. **Bash process substitution swallows exit status:** `mapfile -t SHAS < <(python3 ... plan-shas ...)` ignores the non-zero exit code of the inner `python3` process under `set -uo pipefail`, letting a failing planner silently yield an empty array and proceed instead of aborting exit `3`.
3. **POSIX `[[ -L "/path/to/symlink/" ]]` is false:** Appending a trailing slash (standard shell tab-completion output on a directory symlink) forces POSIX `lstat()` dereferencing, bypassing `[[ -L "$DIR" ]]` guards.
4. **Repo guard subtleties:** `fixture-scan.py --rule relative` checks `assert_fixture_dir` within a bounded line window above each write/redirect/cp; `guard-vacuity-floor.test.sh` requires a literal numeric floor and lowercase `anti-vacuity` diagnostic right before `finish`; `test-all.sh --print-selection` column 3 (`0` vs `1`) is the selection boolean.

## Solution

1. **Spool planner stdout to a guarded temp file instead of `<(...)`:** Write `assert_fixture_dir "$WORK"`, run `python3 ... >"$WORK/plan_shas.txt" || exit 3`, then `mapfile -t SHAS <"$WORK/plan_shas.txt" || exit 3`.
2. **Normalize trailing slashes before symlink checks:** Strip trailing `/` (preserving `/` so `///` collapses to `/` and is rejected by `assert_fixture_dir`) via `while [[ "$DIR" == */ && "$DIR" != "/" ]]; do DIR="${DIR%/}"; done` before `assert_fixture_dir` and `[[ -L "$DIR" ]]`.
3. **Separate advisory vs required `!cancelled()` rules in GitHub Actions:** Guard advisory `if: always()` jobs under `cancel-in-progress: true` workflows with `!cancelled()` (`#14319`), while never adding `!cancelled()` to required branch-protection aggregators (`ADR-032`/`ADR-276` Decision 4).
4. **Mutation-kill deduplication fixtures:** When testing first-seen `.id` deduplication across paginated JSON streams, give page 2's duplicate `id` a strictly later `completed_at` and different `details_url` so deleting `seen_ids` deterministically changes the selected check run and fails the golden assertion.

## Key Insight

- Never feed a fail-closed planner into `mapfile < <(...)` in Bash; spool through a guarded scratch file with explicit `|| exit 3` on both the producer and `mapfile`.
- Any shell symlink refusal (`[[ -L "$path" ]]`) must strip trailing slashes first; otherwise tab-completed directory symlinks bypass the guard deterministically.
- In GitHub Actions workflows with `cancel-in-progress: true`, every `if: always()` job without `!cancelled()` becomes a zombie concurrency lock on superseded pushes; check whether each job is advisory (safe to add `!cancelled()`) vs a required branch-protection check (bound by `ADR-032`).
- Step-level `!cancelled()` does not protect a job started through job-level `always()`: once the job starts after the cancel, its `if: ${{ !cancelled() }}` steps run anyway. Measured (#14319): cancelled run `50152518640` ran all 27 `quality-advisory` steps after `detect` was cancelled, freezing successor `50152575386` for 585 s; pair `50150781264` -> `50151171211` froze for 618 s. Put the guard on the job.

## Session Errors

1. **Guessed env var name `OVERCAP_14159_EARLIEST` for `scripts/followthroughs/overcap-suites-14159.sh`** — Recovery: read the script header and re-ran with `SOLEUR_FT_EARLIEST="2026-12-17T09:49:17Z"` — **Prevention:** Always read the top 30 lines of a follow-through script to verify exact `SOLEUR_FT_*` env var names before invoking it.
2. **`worktree-manager.sh cleanup-merged` hung >3 min on ~100 legacy `.claude/worktrees/agent-*` dirs** — Recovery: cancelled the stalled cleanup task per `go.md` non-blocking hygiene guidance and proceeded directly to worktree creation — **Prevention:** Set an explicit short timeout on session-start `cleanup-merged` calls so legacy worktree accumulation never blocks pipeline routing.
3. **`fixture-relative-assert.test.sh` flagged 4 write/redirect/cp sites in `scripts/decompose-check-latency-14041.sh` (`cp -P` and 3 `>$WORK/plan_*.txt` redirects)** — Recovery: added `assert_fixture_dir "$dst"` and `assert_fixture_dir "$WORK"` immediately before each site and re-verified `SITES=0` via `plugins/soleur/test/lib/fixture-scan.py --rule relative --file ...` — **Prevention:** Run `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative --file <changed.sh>` immediately after every shell edit that adds writes, redirects, `mv`, or `cp`.
4. **`fixture-dir-operand-assert.test.sh` flagged 1-line drift in inline `assert_fixture_dir()` copy** — Recovery: copied `assert_fixture_dir()` byte-for-byte from `plugins/soleur/test/test-helpers.sh` — **Prevention:** Copy `assert_fixture_dir()` verbatim from `plugins/soleur/test/test-helpers.sh` without editing diagnostic wording or arguments.
5. **`guard-vacuity-floor.test.sh` marked `decompose-check-latency-14041.test.sh` unconstructible twice (variable floor + uppercase `ANTI-VACUITY`)** — Recovery: placed an inline literal check `if [[ "$((PASS + FAIL))" -lt 204 ]]; then printf '[FATAL] anti-vacuity ...' >&2; exit 2; fi` directly above `finish || exit 1` — **Prevention:** Always use a literal integer floor and lowercase `anti-vacuity` token inline before `finish`, and run `scripts/guard-vacuity-floor.test.sh` after changing test counts.
6. **Initially misread `AFFECTED_SELECTED` column 3 (`0` means NOT selected)** — Recovery: added `AFFECTED_SCRIPTS_DECOMPOSE_CHECK_LATENCY_14041_PATHS` to `scripts/lib/test-affected-paths.sh` and confirmed `AFFECTED_SELECTED ... 1 edge:declared` via `--print-selection --paths=scripts/required-checks.txt,scripts/required-check-wallclock-bounds.tsv` — **Prevention:** Verify column 3 of `AFFECTED_SELECTED` equals `1` (not merely that the suite name appears in stdout) whenever registering a suite that reads repo SSOT files.
7. **`mapfile -t ... < <(...)` swallowed Python planner exit 3** — Recovery: replaced all three process substitutions with scratch-file spools (`>"$WORK/plan_*.txt" || exit 3` followed by `mapfile -t ... <"$WORK/plan_*.txt" || exit 3`) and added regression test `T11f` — **Prevention:** Avoid `mapfile < <(...)` whenever the producer's non-zero exit code is load-bearing; spool to a temp file and check `|| exit 3` explicitly.
8. **POSIX trailing-slash bypass on `[[ -L "$SAVE_FETCH_DIR" ]]`** — Recovery: stripped trailing slashes (preserving `/`) before `assert_fixture_dir` and `[[ -L "$SAVE_FETCH_DIR" ]]` in both startup and `save_fetch_snapshot()`, and added trailing-slash symlink regression test in `T11g` — **Prevention:** Whenever guarding a directory path with `[[ -L ]]`, normalize trailing slashes first and test both `/path/sym` and `/path/sym/`.
9. **`T11a` page-2 duplicate `id=1` fixture carried identical timestamps, leaving `seen_ids` dedup unkilled under mutation** — Recovery: updated page 2's duplicate `id=1` to `completed_at=iso(60)` and `details_url=None` so deleting `seen_ids` flips `p90_lat_s` from `40` to `60` — **Prevention:** In pagination-dedup tests, always make the later duplicate carry a strictly winning sort key so removing deduplication visibly alters the output.
