# Tasks: fix(ratchet-lane): window-peak overload sampling, shared selection cache, kb-consumers signal exit, and print-selection watchdog

Plan: `knowledge-base/project/plans/2026-12-21-fix-ratchet-lane-overload-and-selection-cache-plan.md`
Issue: `#14437` | PR: `#14477` | Branch: `feat-one-shot-14437-ratchet-lane-overload-and-selection-cache`

## Phase 1: Signal-Exit Hygiene & `--print-selection` Watchdog

- [x] 1.1 Fix signal-exit traps and Row 1 `SELECTION_CACHE` observability in `scripts/test-affected-kb-consumers.test.sh`
  - [x] 1.1.1 Directly below `assert_fixture_dir "$TESTROOT"` (leaving `assert_fixture_dir "$TESTROOT"` untouched), replace `trap cleanup EXIT INT TERM HUP` with explicit signal-exiting traps (`trap 'exit 129' HUP`, `trap 'exit 130' INT`, `trap 'exit 143' TERM`, `trap cleanup EXIT`)
  - [x] 1.1.2 Capture `--print-selection` stderr into `"$TESTROOT/rows.err"` instead of `2>/dev/null`, extract the `SELECTION_CACHE` `result=` token (when present) into Row 1's `[ok]`/`[FAIL]` output, and surface the first 3 lines of `rows.err` on Row 1 failure
- [x] 1.2 Extend `_ENUM_WD_PID` deadline watchdog to `_PRINT_SELECTION == 1` in `scripts/test-all.sh`
  - [x] 1.2.1 Hoist `_enum_wd_disarm()` and `_wd_descendants()` above `_provisional_scratch_exit()`, reset `_ENUM_WD_PID=""` after `wait`, end `_enum_wd_disarm()` with `return 0`, and kill direct children via `_wd_kid` (`pgrep -P "$_ENUM_WD_PID"`) before `SIGKILL` escalation
  - [x] 1.2.2 Call `_enum_wd_disarm` inside `_provisional_scratch_exit()` while keeping `trap _provisional_scratch_exit EXIT` unchanged (so `scripts/test-all-orphan-log-retention.test.sh` stays green)
  - [x] 1.2.3 Widen the watchdog arm guard above `_ENUM_TOP_PID=$$` from `if (( _ENUMERATE == 1 )); then` to `if (( _ENUMERATE == 1 || _PRINT_SELECTION == 1 )); then`, redirect watchdog `sleep` FDs to `/dev/null`, and use hoisted `_wd_descendants` at fire time for transitive descendant reaping
- [x] 1.3 Verify Phase 1 anchor suites: `bash scripts/test-all-orphan-log-retention.test.sh`, `bash scripts/test-all-weight-drift.test.sh`, and `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`

## Phase 2: Window-Peak Overload Sampling (`scripts/pre-push-ratchet-lane.sh`)

- [x] 2.1 Write failing Arm 27 tests first (`cq-write-failing-tests-before`) in `scripts/pre-push-ratchet-lane.test.sh`
  - [x] 2.1.1 Update Arm 27 U8 fixture so `a-to.sh` lowers `$LOADF` from `32.00` to `2.00` before `b` starts
  - [x] 2.1.2 Add Arm 27 rows U12a (mid-run spike `1.00 -> 32.00 -> 2.00` with `sleep 3` and `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=1`), U12b (start-spike `32.00 -> 2.00`), U12c (clean low window `1.00 -> 14.00 -> 2.00` -> `verdict=RED`), U12d (PID-unique sampler cleanup / no orphan), and U12e (branch-tier mid-run spike), raising `MIN_ASSERTED` in lockstep
- [x] 2.2 Implement window-peak load sampling in `scripts/pre-push-ratchet-lane.sh` (without touching `branch_bound()` or Arm 30 per CTO ruling T1)
  - [x] 2.2.1 Document `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` in the `TEST SEAMS` header (ASCII-digit validated positive integer, default `5`)
  - [x] 2.2.2 Move `lane_load1()` and `lane_cores()` and define `start_load_sampler()`, `stop_load_sampler()`, and updated `timeout_load()` above `cleanup()` (also above `pipe_guard_reason()` and `# __MERGE_BLOCK_BEGIN__`)
  - [x] 2.2.3 In `start_load_sampler()`: call `stop_load_sampler`, set `LOAD_PEAK_FILE="$PARENT/member-load-peak.txt"`, call `assert_fixture_dir "$LOAD_PEAK_FILE"`, truncate-write the start `lane_load1()` sample, and launch a background sampler (`</dev/null >/dev/null 2>&1`) with parent-liveness (`kill -0 && stat != Z*`), wall cap, and 1 s sleep ticks
  - [x] 2.2.4 In `stop_load_sampler()`: send `TERM`, poll up to 10x0.1 s, reap direct children (`pgrep -P`) + sampler on `SIGKILL` escalation, `wait`, and clear `LOAD_SAMPLER_PID=""`
  - [x] 2.2.5 In `timeout_load()`: stop sampler, read final `lane_load1()` and `lane_cores()`, compute numeric max in one `LC_ALL=C awk` pass preserving the exact raw decimal token (`32.00`), and emit the exact 7-field `TL_FIELD="load=$peak/$c overloaded=yes|no"`
  - [x] 2.2.6 Wire `stop_load_sampler` into `cleanup()` and wire `start_load_sampler` / `stop_load_sampler` around `run_bounded` in both dispatch loops (fast/conditional and branch tier) inside `# __DISPATCH_BLOCK_BEGIN__..# __DISPATCH_BLOCK_END__`
- [x] 2.3 Verify Phase 2 suites: `bash scripts/pre-push-ratchet-lane.test.sh` and `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh`

## Phase 3: Shared Tree-Keyed Selection Cache & Lockstep Updates

- [x] 3.1 Create `scripts/lib/test-selection-cache.test.sh` (RED phase first) with canonical `assert_fixture_dir()` and AP-023 `MIN_CASES` floor covering Guard 2 (cross-worktree hit, dirty/untracked/submodule bypass, `CI`/`VITEST_SHARD`/`SOLEUR_INCIDENT_SKIP`/`staged`/out-of-tree-runner isolation, corrupt/truncated/symlink rejection, key separation, fallback non-caching, kill switches, read-only dir degrade) and Guard 3 (`test-affected-kb-consumers.test.sh` signal-exit hygiene + `--print-selection` watchdog under verified `SigBlk` masked `SIGTERM` and clean capture disarm)
- [x] 3.2 Implement `scripts/lib/test-selection-cache.sh` (Bash 3.2-safe, zero `mktemp`, advisory-only, leaving `scripts/lib/test-affected-derive-cache.sh` untouched)
  - [x] 3.2.1 Implement `_sc_git` (scrubbing 11 `GIT_*` vars including `GIT_COMMON_DIR`), `--git-common-dir` resolution with git `< 2.31` fallback, `SOLEUR_SELECTION_CACHE_DIR` override, per-component `! -L` + `-O` checks, and `chmod 700`/`600`
  - [x] 3.2.2 Implement strict eligibility checks (`_PRINT_SELECTION == 1 && _PRINT_PATHS_REQ == 1`, `TEST_GROUP=all`, `branch` scope, non-`CI`, non-`VITEST_SHARD`, non-`SOLEUR_INCIDENT_SKIP`, non-fallback, canonical runner `-ef` check, clean tree via `--ignore-submodules=none`) and `_sc_key` over `(schema, HEAD^{tree}, paths, envfp)`
  - [x] 3.2.3 Implement `_sc_try_serve` / `_sc_lookup` (strict single-section framing, `schema`/`tree`/`paths` match, `cksum` + `end` validation, stdout-only body emit, stderr-only `SELECTION_CACHE` telemetry) and `_sc_store` (dot-prefixed atomic write `.$_key.tmp.$$` from in-memory `_aff_*` arrays, pre-commit clean-tree + `HEAD^{tree}` TOCTOU re-check, once-per-process `-maxdepth 1` 7-day prune)
- [x] 3.3 Wire selection cache into `scripts/test-all.sh` and protect benchmark contract in `scripts/affected-prepass-bench.sh`
  - [x] 3.3.1 In `scripts/test-all.sh`: `unset -f _sc_try_serve _sc_store 2>/dev/null || true`, opportunistically source `scripts/lib/test-selection-cache.sh`, invoke `_sc_try_serve` inside the affected pre-pass `else` branch strictly after `SOLEUR_TEST_FORCE_ALL`, `_AFF_LIB_OK`, `_diff_detect_ok`, `runner-changed`, and `_MIN_ALWAYS_ON_DECLARED` floor checks, invoke `_sc_store` on clean non-fallback completion, and document `SOLEUR_SELECTION_CACHE=0` / `SOLEUR_SELECTION_CACHE_DIR` in `--help`
  - [x] 3.3.2 In `scripts/affected-prepass-bench.sh › run_timed()`: pass `SOLEUR_SELECTION_CACHE=0` to preserve ADR-242 Decision 16 derive-CPU benchmarks
- [x] 3.4 Apply lockstep registrations and manifest regeneration
  - [x] 3.4.1 Update `scripts/test-all-parallel-contention.test.sh` C5 (`C5_LIVE_ARGS`, `zero_name`, `EXPECTED_FILES=16`, pass message)
  - [x] 3.4.2 Update `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_CONTENTION_PATHS`, `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS`, and new `AFFECTED_SCRIPTS_LIB_TEST_SELECTION_CACHE_TEST_SH_PATHS`)
  - [x] 3.4.3 Update `scripts/test-all-affected.test.sh` `ENV_SCRUB` (`-u SOLEUR_SELECTION_CACHE -u SOLEUR_SELECTION_CACHE_DIR`)
  - [x] 3.4.4 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to update `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`

## Phase 4: ADR-242 Amendment & Verification

- [x] 4.1 Amend `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md` with `amended_by:` frontmatter entry and `## Amendment — 2026-12-21 (#14437)` (referencing `#14462` / PR `#14476` for Comment 4 `branch_bound`)
- [x] 4.2 Run targeted verification suites and static guards:
  - [x] 4.2.1 `bash scripts/pre-push-ratchet-lane.test.sh`
  - [x] 4.2.2 `bash scripts/lib/test-selection-cache.test.sh`
  - [x] 4.2.3 `bash scripts/test-all-parallel-contention.test.sh`
  - [x] 4.2.4 `bash scripts/test-all-orphan-log-retention.test.sh`
  - [x] 4.2.5 `bash scripts/test-all-weight-drift.test.sh`
  - [x] 4.2.6 `bash scripts/test-affected-derive-cache.test.sh`
  - [x] 4.2.7 `bash scripts/test-all-corpus-weight-budget.test.sh`
  - [x] 4.2.8 `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
  - [x] 4.2.9 `bash scripts/lint-orphan-test-suites.sh`, `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, and `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
- [ ] 4.3 Run `bash scripts/pre-push-ratchet-lane.sh` on the final pushed head and confirm CI's required `test` check passes on PR `#14477`
