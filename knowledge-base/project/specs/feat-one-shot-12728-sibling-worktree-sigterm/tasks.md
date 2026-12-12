---
branch: feat-one-shot-12728-sibling-worktree-sigterm
issue: 12728
plan: knowledge-base/project/plans/2026-12-12-fix-12728-sibling-worktree-sigterm-attribution-plan.md
updated: 2026-12-12
---

# Tasks — #12728 Runner Signal-Drain & Budget-Expiry SIGTERM Attribution + Cross-Worktree Guard

## Phase 1 — Failing Tests First (RED)

- [ ] **1.1** Add arm `A11` (with split stdout/stderr capture helper `>"$TMP/a11.out" 2>"$TMP/a11.err"`, NOT merged `run_arm`) to `scripts/test-all-parallel-scheduler.test.sh` covering:
  - `A11a` (`TS1`): `SIGTERM` with 2 live workers, 1 parked `*` (`queued=1`), and post-signal registrations (`unaccounted>=1`) — assert BOTH stdout and stderr carry `[parallel] RUNNER_SIGNAL_DRAIN signal=SIGTERM runner_pid=... live=2 queued=1 unaccounted=...`, live workers render the measured drain `[KILLED]` clause, and queued/post-signal workers render `[UNACCOUNTED]`.
  - `A11b` (`TS2`): `SIGINT` sets `signal=SIGINT` on both stdout and stderr and `runner received SIGINT` on drain-killed workers.
  - `A11c` (`TS3`): `selfterm` finishes before `sig_after` (serialized via shared `lane_declare` token and gated on `slowL`'s start-ready file) sends `SIGTERM` to runner — assert `selfterm` keeps `"this runner did not measure what terminated it"` while `slowL` carries `"runner received SIGTERM and _pj_drain issued SIGTERM to this live worker"`.
  - `A11d` (`TS4`): clean parallel run emits zero `RUNNER_SIGNAL_DRAIN` lines on stdout or stderr.
  - Guard every new temp write with `assert_fixture_dir` and avoid `producer | grep -q` under `pipefail`.
- [ ] **1.2** Add `assert_fixture_dir` helper + arms `C4` and `C5` to `scripts/test-all-parallel-contention.test.sh`:
  - `C4` (`TS6`): Create temp repo `$TMP/wt-a` (`env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR git init`) + sibling worktree `$TMP/wt-b` (`git worktree add`). Stage literal `scripts/test-all.sh`, `scripts/orphan-process-reaper.sh`, and `scripts/lib/{test-contention,repo-write-boundary,test-relevance-paths,test-suite-lanes}.sh` keeping `tc_preamble`, `orphan-process-reaper.sh report`, sibling refusal, and `tc_acquire "test-all"` un-neutered (splice after `tc_acquire` to `tc_epilogue`, removing `_gc_durable_logs`). Launch A via `setsid` with `SOLEUR_ALLOW_FULL_GATE=1`, `env -u CI -u SOLEUR_SUBAGENT -u SOLEUR_DISABLE_SESSION_STATE -u TC_SIBLING_RUN_COUNT`, `TC_SESSION_STATE="$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh"`, isolated `SOLEUR_SESSION_STATE_ROOT`/`SOLEUR_SCRATCH_BASE`/`ORPHAN_REAPER_*`, `TERM`-trapping ready/release-synced workers, and `EXIT` trap killing `-$WT_A_PID`. Assert `C4a` (default `--full` refusal: B exits `4`, `[contention] siblings:` names `$WT_A`, `ORPHAN_SCAN` shows `valid=1` `mode=report` `signalled=0`, A receives zero `SIGTERM`) and `C4b` (`SOLEUR_ALLOW_FULL_GATE=1` lock-queued: B logs `ORPHAN_SCAN mode=report signalled=0`, queues behind A, completes `0` after A releases; A completes `0` with zero `[KILLED]` and zero `[UNACCOUNTED]`).
  - `C5` (`TS7`): Inline `python3` shell-aware tokenizer over `scripts/test-all.sh`, `scripts/lib/test-contention.sh`, `scripts/orphan-process-reaper.sh`, `scripts/tmpfs-guard.sh` (stripping non-exec heredocs, joining `\\\n` outside single quotes, skipping `#` comments and inert prose while recursively scanning `trap`/`eval`/`(ba)?sh -c`/`$(...)`/backticks, stripping `command`/`builtin`/`exec`/`timeout` wrappers). Classify `kill -l`/`-L`, `kill -0` probes, and per-file signal-delivering `kill` allowlists; reject `pkill`/`killall`/`kill 0`/negative PGIDs/`orphan-process-reaper.sh reap` in `test-all.sh`; assert floors (`checked_files == 4`, `test-all.sh` signal-delivering kills `>= 18`, `report >= 1`, `test-contention.sh >= 2`, `orphan-process-reaper.sh == 1`, `tmpfs-guard.sh == 0`). Include all 5 mutation/anti-FP self-tests (`reap`, `pkill`, `kill 0`/backslash/`trap`/`command kill -- -123`, empty file list, and anti-FP comment+echo control).
- [ ] **1.3** Add split stdout/stderr capture + arms `F4o`–`F4r` (`TS5`) to `plugins/soleur/scripts/affected-tests.test.sh` (preserving combined `$RSEQ.out` for existing `X1`/`X2` checks):
  - `F4o`: armed 60 s budget + `rc=124` + sidecar red → stdout has `AFFECTED_GATE_BUDGET_EXPIRED budget_s=60 runner_rc=124 signal=SIGTERM` and `budget deadline — deferral does not apply (reason=failed-before-budget)`; `rc=1`, `reason=failed-before-budget`.
  - `F4p`: armed 60 s budget + `rc=124` + empty sidecar → stdout has `AFFECTED_GATE_BUDGET_EXPIRED` and `AFFECTED_GATE_BUDGET_DEFERRED`; `rc=6`.
  - `F4q`: armed 60 s budget + `rc=137` + sidecar red (stdout lacks `AFFECTED_GATE_BUDGET_EXPIRED`, has `budget deadline — deferral does not apply`; stderr has `exited 137` + `deferral suppressed`, lacks `deferral still applies`; `rc=1`) AND `rc=137` + empty sidecar (stderr has `exited 137` + `deferral still applies`; `rc=6`).
  - `F4r`: unarmed budget (no CI) + `rc=124` and `rc=137` (stdout lacks `AFFECTED_GATE_BUDGET_EXPIRED`; on `rc=137` stderr has `budget deferral is not active`, lacks `deferral still applies`; `rc=1`, `reason=failed`).
- [ ] **1.4** Run the three test suites to verify `A11` and `F4o`–`F4r` fail RED against unmodified source while `C4` and `C5` execute cleanly and reject all injected mutants.

## Phase 2 — Implement Runner & Gate Attribution (GREEN)

- [ ] **2.1** Edit `scripts/test-all.sh`:
  - Declare `_pj_sig_name=""` and `declare -a _pj_term_by_runner=()` beside `_pj_sig=0` (`:2177`) / `_pj_rc=()` (`:2184`) above the `tc_acquire "test-all"` splice anchor (`:5621`).
  - Update `_pj_resolve_run_mode` (`:2288`) to lock first-signal capture:
    `_pj_sig_name=""; trap '_pj_sig=1; [[ -z "$_pj_sig_name" ]] && _pj_sig_name=SIGINT' INT; trap '_pj_sig=1; [[ -z "$_pj_sig_name" ]] && _pj_sig_name=SIGTERM' TERM`.
  - At the top of `_pj_drain`'s `if (( _pj_sig == 1 ))` branch (`:2546`), snapshot `local _drain_sig="${_pj_sig_name:-unknown}"`, count `live`, `queued`, and `unaccounted` jobs, emit `[parallel] RUNNER_SIGNAL_DRAIN signal=${_drain_sig} runner_pid=$$ live=${_pj_drain_live} queued=${_pj_drain_queued} unaccounted=${_pj_drain_unacc} — runner interrupted; issuing SIGTERM to live workers and marking queued suites UNACCOUNTED` to **both stdout and stderr**, set `_pj_term_by_runner[$j]="$_drain_sig"` only when `[[ "${_pj_state[j]}" == "live" ]] && [[ ! -f "${_pj_cap}/${j}.rc" ]] && kill -TERM "${_pj_pid[j]}" 2>/dev/null`, and guard `sleep 0.1 || true` inside the 5 s grace loop (`:2559`).
  - Pass `"${_pj_term_by_runner[idx]:-}"` as `$8` from `_pj_render` (`:2527`) into `_run_suite_verdict` (`:2003`); inside `_run_suite_verdict`'s `killed)` branch (`:2094-2098`), when `[[ -n "$_runner_drain_sig" ]]`, print the measured runner-drain `[KILLED]` wording (`...runner received ${_runner_drain_sig} and _pj_drain issued SIGTERM to this live worker (an outer wrapper may also have signalled the process group).${_bnote}${_log_field}`), keeping all non-drain `[KILLED]` lines byte-identical.
  - Ensure zero mention of `_provisional_append` or `SOLEUR_PJ_PROVISIONAL_FILE` in any new comment (A9 static pin).
- [ ] **2.2** Edit `plugins/soleur/scripts/affected-tests.sh` (strictly bash 3.2-safe):
  - Fold `AFFECTED_GATE_BUDGET_EXPIRED` documentation into existing header lines `48–60` with **0 net added lines** so `getconf sysctl` (`:119`) remains `<= line 120` (`D23c` pin).
  - Do NOT alter lines `610–611` (`SOLEUR_TEST_JOBS` delegation pinned by `affected-tests-pool-default.test.sh` C6).
  - In the delegated runner `124|137)` arm (`:625-637`), inside `AFFECTED_BUDGET_ACTIVE == 1 && CI_NAME != none`: emit `AFFECTED_GATE_BUDGET_EXPIRED budget_s=<N> runner_rc=124 signal=SIGTERM — wall-clock budget expired; timeout sent SIGTERM to <RUNNER>` to stdout on `rc=124`; emit `affected-tests: provisional failure recorded before the <N>s budget deadline — deferral does not apply (reason=failed-before-budget).` to stdout on `failed-before-budget`; scope `"deferral still applies"` on stderr strictly to `budget-deferred` (`rc=137`), using `"deferral suppressed by provisional failure before deadline."` on `failed-before-budget` and `"budget deferral is not active."` when unarmed.
- [ ] **2.3** Raise assertion floors flush with the new unconditional assertions:
  - Raise `MIN_PASSES_FLOOR` in `scripts/test-all-parallel-scheduler.test.sh` (`:47`).
  - Raise `AFFECTED_TESTS_MIN_ASSERTIONS` in `plugins/soleur/scripts/affected-tests.test.sh` (`:2676`) by the exact delta of new unconditional F4o–F4r assertions (preserving jq-optional slack).

## Phase 3 — ADRs, Contract Reference & Targeted Verification

- [ ] **3.1** Append `## Addendum — 2026-12-12 (#12728)` to `knowledge-base/engineering/architecture/decisions/ADR-177-test-runner-result-taxonomy-unresolved-is-not-failed.md` (append-only at EOF, explicitly narrowing Decision item 5 only for measured `_pj_drain` kills).
- [ ] **3.2** Prepend YAML `amended_by:` entry + append `## Amendment — 2026-12-12 (#12728)` to `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`.
- [ ] **3.3** Add `AFFECTED_GATE_BUDGET_EXPIRED` bullet under `## Output` (`:103-132`) of `plugins/soleur/skills/ship/references/affected-gate-contract.md` ONLY (leave `## Exit contract` row `| 1 |` link and `### rc 1 runner-signal under contention` untouched for F4n/F4n2).
- [ ] **3.4** Run full targeted verification battery and confirm 100% pass:
  - `bash scripts/test-all-parallel-scheduler.test.sh`
  - `bash scripts/test-all-parallel-contention.test.sh`
  - `bash plugins/soleur/scripts/affected-tests.test.sh`
  - `bash plugins/soleur/test/affected-tests-pool-default.test.sh`
  - `bash scripts/test-all-killed-classification.test.sh`
  - `bash scripts/test-all-orphan-log-retention.test.sh`
  - `bash scripts/orphan-process-reaper.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/markdown-lint.sh` on all modified markdown files.
