# Tasks — feat-one-shot-ratchet-lane-skip-rows-split-k10

Plan: [2026-12-10-fix-ratchet-lane-skip-rows-split-and-timeout-kill.md](../../../plans/2026-12-10-fix-ratchet-lane-skip-rows-split-and-timeout-kill.md)

## Phase 1 — Failing Tests First (RED)

- [x] **T1.1:** Add Arm 13(vii) to `scripts/pre-push-ratchet-lane.test.sh` testing `--rows`-split skipping (regular + `*/lib/*`), `SOLEUR_TEST_FORCE_ALL=1` enumerate-only scoping, non-matching controls (trailing `--rows`, label `--rows`, `SUITE_COMMAND_DECLINED`), degraded-enumerate fail-to-coverage (`MEMBERSHIP_OK=0`), and live `scripts/test-all.sh --enumerate-commands scripts` producer parity. Guard every new fixture path with `assert_fixture_dir`; use file-operand `grep` only; avoid introducing new `knowledge-base/<subdir>` literals.
- [x] **T1.2:** Add Arm 15(b) to `scripts/pre-push-ratchet-lane.test.sh` testing `run_bounded()` `-k 10` argv contract via a `PATH`-prepended stub `timeout`, mutant kill (splicing `-k 10 ` out of `run_bounded()` with single-file `cp` for `scratch-root.sh` and `affected-glob.sh`), and `rc=137` `TIMEOUT` verdict scoring.
- [x] **T1.3:** Run `bash scripts/pre-push-ratchet-lane.test.sh` and confirm the new arms fail (RED) before editing the SUT.

## Phase 2 — Implement Fixes in `scripts/pre-push-ratchet-lane.sh` (GREEN)

- [x] **T2.1:** Update `run_bounded()` (`scripts/pre-push-ratchet-lane.sh:242-252`) to invoke `"$TO_BIN" -k 10 "$_secs" "$@" || _rc=$?` and document `-k 10` SIGKILL escalation.
- [x] **T2.2:** Update the `--enumerate-commands` loop (`scripts/pre-push-ratchet-lane.sh:639-671`, keeping `for _grp in scripts bun webplat infra scripts-heavy; do` verbatim):
  - Pass `SOLEUR_TEST_FORCE_ALL=1` inline on the enumerate command only (not in `LANE_ENV`); update the line 360 comment accordingly.
  - Declare `ROWS_SPLIT_FILES=()` alongside `NONSCRIPTS_FILES=()` and `SCRIPTS_FILES=()`.
  - On `scripts` `SUITE_COMMAND<TAB>` records, strip `SUITE_COMMAND<TAB><label>` and check `[[ $'\t'"$_eargv" == *$'\t--rows\t'* ]]`; populate `ROWS_SPLIT_FILES["$tok"]=1` when true, `SCRIPTS_FILES["$tok"]=1` otherwise.
- [x] **T2.3:** Update the branch-touched dispatch loop (`scripts/pre-push-ratchet-lane.sh:685-715`) to skip `ROWS_SPLIT_FILES[$bf]` with `reason=rows-split` when `MEMBERSHIP_OK == 1`, checking it before `SCRIPTS_FILES[$bf]` in the `*/lib/*` branch and after `MEMBER_FILES` / `NONSCRIPTS_FILES` in the regular branch; update the branch-tier header comment (lines 615–623).
- [x] **T2.4:** Bump `MIN_ASSERTED` in `scripts/pre-push-ratchet-lane.test.sh` in lockstep with the exact new `ASSERTED` count.

## Phase 3 — Verification

- [x] **T3.1:** Run `bash scripts/pre-push-ratchet-lane.test.sh` and verify 0 failures and `ASSERTED >= MIN_ASSERTED`.
- [x] **T3.2:** Run syntax check (`bash -n`), `shellcheck` (if available), `python3 scripts/lint-shell-capture-exit.py --baseline scripts/lint-shell-capture-exit.baseline.txt`, `bash scripts/lint-shell-trace-credential-refusal.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `bash plugins/soleur/test/fixture-cd-containment.test.sh`, `bash plugins/soleur/test/git-env-list-parity.test.sh`, and `bash plugins/soleur/test/changed-path-readers.test.sh`.
- [x] **T3.3:** Verify Check 10 discoverability probe (`bash scripts/pre-push-ratchet-lane.sh --print-members`) prints `lint-trap-tempfile-ownership` and exits 0.
