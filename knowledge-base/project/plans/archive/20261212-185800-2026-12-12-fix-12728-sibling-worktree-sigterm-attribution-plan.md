---
title: "fix: test-all runner signal-drain and budget-expiry SIGTERM attribution plus cross-worktree non-interference guard"
type: fix
date: 2026-12-12
slug: fix-12728-sibling-worktree-sigterm-attribution
branch: feat-one-shot-12728-sibling-worktree-sigterm
issue: 12728
closes: [12728]
priority: p2-medium
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix: test-all runner signal-drain and budget-expiry SIGTERM attribution plus cross-worktree non-interference guard

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-12
**Sections enhanced:** Proposed Solution (§1–§4), Guard Contract (Guard 1 & Guard 2), Acceptance Criteria, Test Scenarios, Implementation Phases, Risks & Mitigations
**Review & Verification Agents Invoked:** Repo & Learnings Researcher (`research`), CTO Technical Ruling Agent (`soleur-cto`), SpecFlow & Bash Reliability Reviewer (`research`), Architecture & Code Simplicity Reviewer (`research`), Deepen-Plan Verification & Precedent-Diff Auditor (`research`)

### Key Improvements Applied from Plan Review & Deepening

1. **Fixed `queued` undercount in `_pj_drain` for the exact #12728 saturated-pool shape:** When `SIGTERM` interrupts `_pj_reap` inside `_pj_submit`, subsequent `run_suite` registrations hit `_pj_submit:2486-2490` and mark remaining suites `_pj_state[idx]=unaccounted` (not `queued`) before `_pj_drain` starts. `RUNNER_SIGNAL_DRAIN` now emits `live=<N> queued=<Q> unaccounted=<U>` so both pre-signal queued/parked jobs and post-signal skipped registrations are measured accurately.
2. **Closed three bash signal-drain edge cases in `scripts/test-all.sh`:** Locked first-signal capture (`[[ -z "$_pj_sig_name" ]] && _pj_sig_name=...`) so a second signal during drain cannot rewrite the signal name; gated `_pj_term_by_runner[j]="$_drain_sig"` on `[[ ! -f "${_pj_cap}/${j}.rc" ]] && kill -TERM "${_pj_pid[j]}" 2>/dev/null` (passing the signal string via `$8` to eliminate global coupling and prevent misattributing already-finished/ESRCH workers); guarded `sleep 0.1 || true` inside `_pj_drain`'s 5 s grace loop under `set -e`.
3. **Closed `affected-tests.sh` `D23c` line-120 trap & ADR-166 `rc=137` wording:** Folded the `AFFECTED_GATE_BUDGET_EXPIRED` header comment into existing lines 48–60 (keeping `getconf sysctl` at `<= line 120` for `D23c`), worded the `failed-before-budget` stdout explanation with `"budget deadline"` (honest for both `rc=124` and `rc=137`), and added split stdout/stderr capture to `affected-tests.test.sh` (and A11 in `test-all-parallel-scheduler.test.sh`) so stream-placement contracts and Guard 2 Mutation #1 are genuinely tested.
4. **Hardened C4 (two-worktree repro) and C5 (static signal-boundary guard):** Specified `setsid` pgroup isolation for C4 (without it, `_tc_scan_procs` skips same-pgrp siblings), live `scripts/test-all.sh` staging (`env -u CI`, `TC_SESSION_STATE`, `ORPHAN_REAPER_*`, ready/release file sync, `assert_fixture_dir`), and a shell-aware Python tokenizer for C5 calibrated to the measured 39-site HEAD census (`test-all.sh` 2 `kill -l` + 15 `kill -0` + 18 signal-sending `kill` + 1 `report` call; `test-contention.sh` 1 `kill -0` + 2 heartbeat `kill`; `orphan-process-reaper.sh` 1 `kill -TERM -- "$pid"` gated by G1–G7; `tmpfs-guard.sh` 0 sites) with 5 mutation/anti-FP self-tests.
5. **Fixed ADR/citation hygiene:** Updated `ADR-242` plan to prepend YAML `amended_by:` + `## Amendment — 2026-12-12 (#12728)` (matching 22/23 entries), fixed two truncated repo paths, and replaced a migrated ADR-gate rule-ID citation with `plugins/soleur/skills/plan/SKILL.md §2.10`.

---

## Overview

Issue #12728 (Ref Epic #11556) reported that during PR #12699's local width-4 full battery (`feat-one-shot-12666-12583-9340-batch`), ~40 minutes into the run, four in-flight suites terminated with `rc=143` (`SIGTERM`), ~40 queued suites drained as `[UNACCOUNTED]`, and the gate exited `reason=failed-before-budget` at the same moment a sibling worktree (`feat-one-shot-11556-epic-ac-chain`) started a new `test-all.sh` run.

Code-level audit and forensic log reconstruction establish two findings:

1. **No cross-worktree kill path exists in `test-all.sh` startup or companion scripts.** `scripts/test-all.sh:4783` invokes `scripts/orphan-process-reaper.sh report` only (zero `kill` calls), `orphan-process-reaper.sh` G2 (`_orphan_is_unlinked`, `stat -Lc '%h' == 0` at `:329-331,474,984,997`, one of 7 gates G1–G7) structurally excludes every live directory even under manual `reap`, both watchdogs (`_ENUM_WD_PID`, `_RUN_WD_PID`) signal only own `$$` or verified descendants of `$$`, `scripts/lib/test-contention.sh` signals only its own heartbeat sleep/subshell (`:1013,:1413`) and uses `kill -0` on lock holders (`:1037`), `scripts/tmpfs-guard.sh` has zero `kill`/`pkill`/`killall` calls across 1255 lines, `plugins/soleur/scripts/lib/session-state.sh` has only `kill -0` probes (`:451,:614`), `plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh` has zero `kill` calls, and all 9 other helper libs sourced by `scripts/test-all.sh` have zero `kill` calls.
2. **The actual SIGTERM source was `plugins/soleur/scripts/affected-tests.sh`'s 2400-second (40-minute) wall-clock budget (`.soleur-test-gate.json:2`) expiring and sending `SIGTERM`, compounded by two attribution blind spots:**
   - `scripts/test-all.sh` `_pj_drain` caught `SIGTERM` (`trap '_pj_sig=1' INT TERM` at `:2288`), silently sent `kill -TERM` to all 4 live workers (`:2556`) with zero marker naming the runner-level signal drain, marked ~40 post-signal suites `[UNACCOUNTED]`, and rendered the 4 killed workers with `"this runner did not measure what terminated it"`.
   - `plugins/soleur/scripts/affected-tests.sh:625-637` received `rc=124` from `timeout -k 10 2400`, found a pre-budget provisional red in `SOLEUR_PJ_PROVISIONAL_FILE`, and exited 1 `reason=failed-before-budget` without printing any marker explaining that its own 2400 s `timeout` sent `SIGTERM` — while PR #12699's immediate exit released the lock and unblocked sibling worktree `11556`'s `battery-refusal-wait.sh`, reversing apparent causality.

This plan closes both attribution blind spots (in `scripts/test-all.sh` and `plugins/soleur/scripts/affected-tests.sh`), adds a live two-worktree behavioural repro (C4) and shell-aware static cross-worktree signal-boundary guard (C5) in `scripts/test-all-parallel-contention.test.sh`, and amends ADR-177, ADR-242, and `affected-gate-contract.md` `## Output`.

## Research Reconciliation — Issue Premise vs. Codebase Reality

| Issue / Brief Claim (#12728) | Codebase Reality (Verified on HEAD) | Plan Response |
|---|---|---|
| "sibling worktree full-run start SIGTERM-kills in-flight suites in another worktree" / "Candidates: the sibling run's startup reaper treating foreign-worktree suite pids as orphans" | `scripts/test-all.sh:4783` invokes `scripts/orphan-process-reaper.sh report` only (zero `kill` syscalls, pinned by `scripts/orphan-process-reaper.test.sh`). Even under manual `reap`, G2 (`_orphan_is_unlinked`: `stat -Lc '%h' == 0`) structurally skips every live directory (`st_nlink >= 2`). Watchdogs (`_ENUM_WD_PID`, `_RUN_WD_PID`), `test-contention.sh`, `session-state.sh`, `tmpfs-guard.sh`, `battery-refusal-wait.sh`, and `_pj_drain` never signal foreign worktrees. | Do NOT add redundant foreign-worktree filtering to `orphan-process-reaper.sh` (duplicates G2 for live worktrees and breaks ADR-195 for deleted worktrees — CTO ruling T1). Prove and statically guard cross-worktree non-interference in `scripts/test-all-parallel-contention.test.sh` (C4 + C5). |
| "~40 min into a width-4 full battery when 4 in-flight suites were killed with rc=143 ... and ~40 more suites drained as UNACCOUNTED, ending the run failed-before-budget" | `.soleur-test-gate.json:2` pins `budget_seconds: 2400` (exact 40 min). `affected-tests.sh:611` runs `timeout -k 10 2400 bash scripts/test-all.sh --affected` (`SOLEUR_TEST_JOBS=4`, degraded to full via `runner-changed`). At t=2400 s, `timeout` sent `SIGTERM`; `_pj_drain` caught `TERM`, issued `kill -TERM` to the 4 live workers with no signal marker, marked ~40 post-signal suites `[UNACCOUNTED]`, and printed `"did not measure what terminated it"`; `affected-tests.sh:625-637` printed no budget-expired line on `failed-before-budget`. Releasing the lock then unblocked `11556`'s `battery-refusal-wait.sh` (`knowledge-base/project/specs/archive/20261113-035851-feat-one-shot-11556-epic-ac-chain/session-state.md`). | Fix both attribution blind spots: emit `[parallel] RUNNER_SIGNAL_DRAIN` (stdout+stderr) + measured runner-drain `[KILLED]` wording in `scripts/test-all.sh` (CTO ruling T2), and emit `AFFECTED_GATE_BUDGET_EXPIRED` + `failed-before-budget` explanation (and scope `rc=137` `"deferral still applies"` to deferral only) in `plugins/soleur/scripts/affected-tests.sh` (CTO ruling T3). |
| "foreign-worktree pids should be skipped unconditionally, like skipped_foreign_uid" | Live foreign-worktree PIDs are already skipped unconditionally by G2 (`st_nlink == 0`) in `orphan-process-reaper.sh`; deleted foreign-worktree orphans are the exact target class ADR-195 defines. | Cut the `orphan-process-reaper.sh` `skipped_foreign_worktree` mechanism at Phase 0.6b (CTO ruling T1); retain ADR-195 unchanged and prove live sibling safety behaviourally + statically. |

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified live:** `#12728` is `OPEN` (`priority/p2-medium`, `type/bug`, `domain/engineering`, `meta/machinery`); parent epic `#11556` is `OPEN`; originating PR `#12699` is `MERGED` (2026-11-16).
- **Collision pre-check:** `collision-precheck.sh 12728` reported PR `#14034` (`headRefName: feat-one-shot-12728-sibling-worktree-sigterm`, draft) — verified via `gh pr view 14034` to be this branch's own pipeline draft PR; zero foreign PRs and `foreign=none` running processes.
- **ADR corpus verified:** ADR-133 (advisory lock, never signals holder), ADR-166 (messages name only measured causes), ADR-177 (`[KILLED]` unresolved taxonomy), ADR-195 (`st_nlink == 0` deleted-cwd orphan boundary, report-only trigger), ADR-196 (measured sibling refusal), ADR-242 (affected gate + 2026-11-05 sidecar / `failed-before-budget` amendment).
- **Full signal-site census verified on HEAD (39 total `kill` sites across 4 scripts; 0 `pkill`/`killall`):**
  - `scripts/test-all.sh`: 2 `kill -l` decoders (`:1588,:2098`), 15 `kill -0` liveness probes (`:903,:912,:2561,:5149,:5168,:5388,:5435,:5441,:5451,:5481,:5500,:5526,:5554,:5563,:5572`), 18 signal-delivering `kill` calls (`:894,:934,:936,:941,:944,:2556,:2581,:5141,:5153,:5165,:5172,:5364,:5409,:5415,:5593,:5602,:5604,:5608` — all own `$$` or tracked/verified children), and 1 `orphan-process-reaper.sh report` call (`:4783`; zero `reap`).
  - `scripts/lib/test-contention.sh`: 1 `kill -0` probe (`:1037` on `$_hpid`), 2 signal-delivering `kill` calls (`:1013` on `$_hb_sleep`, `:1413` on `$_hb_pid`).
  - `scripts/orphan-process-reaper.sh`: 1 signal-delivering `kill` call (`:1033`, `kill -TERM -- "$pid"` in `signal_one`, gated by G1–G7; zero `kill -KILL`).
  - `scripts/tmpfs-guard.sh`: 0 sites across 1255 lines.
  - All 9 other sourced helpers under `scripts/lib/` have 0 `kill` sites; `plugins/soleur/scripts/lib/session-state.sh` has only 2 `kill -0` probes (`:451,:614`). (Note: `plugins/soleur/scripts/lib/affected-tests/common.sh:175,180` macOS no-`timeout` fallback signals only the bounded child's own PGID with `pgid != ownpg`.)

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (discrete observable outcomes required by #12728):**

1. **P1 (Cross-worktree non-interference):** Starting `scripts/test-all.sh` (in default `--full` refusal or `SOLEUR_ALLOW_FULL_GATE=1` lock-queued mode) in worktree B never delivers `SIGTERM` or any other signal to live suite processes running in sibling worktree A.
2. **P2 (Runner signal-drain attribution):** When `scripts/test-all.sh` in parallel mode receives `SIGINT` or `SIGTERM` and `_pj_drain` issues `kill -TERM` to its live workers, the log carries an explicit named marker (`RUNNER_SIGNAL_DRAIN`) on both stdout and stderr recording the measured signal, runner PID, live count, queued count, and post-signal unaccounted count, and each live worker signalled by `_pj_drain` reports that measured drain termination rather than falsely stating `"this runner did not measure what terminated it"`.
3. **P3 (Gate budget-expiry attribution):** When `plugins/soleur/scripts/affected-tests.sh` enforces an armed wall-clock budget and `timeout` terminates the delegated runner (`rc=124`), stdout carries an explicit named marker (`AFFECTED_GATE_BUDGET_EXPIRED`) stating that the gate's own budget expired and sent `SIGTERM` — including on the `failed-before-budget` path — and `rc=137` does not falsely state `"deferral still applies"` when `failed-before-budget` suppresses deferral or when the budget is unarmed.
4. **P4 (Regression defense):** Both P1 (live two-worktree reproduction + shell-aware static signal-site boundary with mutation self-tests) and P2/P3 (split-stream attribution markers and negative controls) are pinned by deterministic tests and a mutation-tested guard contract.

**Cut List (mechanisms cut before design):**

- `skipped_foreign_worktree` counter + `git worktree list` scan in `scripts/orphan-process-reaper.sh` → Property P1 → **already covered** by G2 (`_orphan_is_unlinked` in `scripts/orphan-process-reaper.sh`, `st_nlink == 0`, which rejects every live directory) AND `scripts/test-all.sh:4783`'s `report`-only invocation; adding it would add a `git` fork to every preamble, churn `ORPHAN_SCAN` schema, and break ADR-195 if extended to removed worktrees (CTO ruling T1).
- `TERM` trap in `scripts/test-all.sh` serial mode (`_pj_mode == 0`) → Property P2 → **cut** because serial mode intentionally has no `TERM` trap so `kill -TERM <runner>` terminates immediately and fires the `EXIT` trap (`scripts/test-all-orphan-log-retention.test.sh` pins this behavior; a `TERM` trap defers delivery during foreground commands in bash).
- Patching sibling `124|137)` arms (`plugins/soleur/scripts/affected-tests.sh:550-555` custom-command and `:960-966` stack-adapter) → **cut (taste/YAGNI)** because neither arm uses `SOLEUR_PJ_PROVISIONAL_FILE` / `failed-before-budget` (recorded in `decision-challenges.md`).

### Key Codebase Contracts & Institutional Learnings

- **Splice-window invariant (`scripts/test-all.sh`, learning `knowledge-base/project/learnings/2026-10-11-a-runner-arm-above-the-splice-window-fires-inside-every-sibling-sandbox.md`):** Every new parallel-scheduler global (`_pj_sig_name=""`, `declare -a _pj_term_by_runner=()`) MUST be declared alongside `_pj_sig=0` (`:2177`) above the `tc_acquire "test-all"` splice anchor (`:5621`) so sandbox-splicing suites do not abort under `set -u`.
- **Existing `[KILLED]` consumer anchors:**
  - `.github/workflows/main-health-monitor.yml:1207,1216` and `scripts/test-all-killed-classification.test.sh:397` (A1c parity) anchor on `^\[KILLED\] .+ \(exit=[0-9]+, signal-shaped 128\+[0-9]+ = SIG[A-Z0-9+-]+, [0-9]+ms\)` and `UNRESOLVED, not a failure`.
  - `scripts/test-all-killed-classification.test.sh:375-376` asserts `did not measure what terminated it` on serial `selfterm` (non-drain) kills, `:280` regex-matches `_run_suite_verdict`'s `*)` arm, and AC8 (`:488-505`) diffs the clean-run tail from `^=== [0-9]+/[0-9]+ suites passed ===$` byte-for-byte against `origin/main`.
  - `_run_suite_verdict` (`scripts/test-all.sh:2036,2095-2098`): both `${_bnote}` and `${_log_field}` carry leading spaces and follow a period with no trailing space (`...the process group).${_bnote}${_log_field}`).
- **Static pin counts in `scripts/test-all-parallel-scheduler.test.sh`:**
  - A8 (`:592-605`) pins `_pj_fmt_done` (1 def, 3 call sites, 0 raw prints) and `export -n SOLEUR_TEST_JOBS` (1).
  - A9 (`:705-715`) pins `_provisional_append` (1 def, 3 non-comment mentions) and `SOLEUR_PJ_PROVISIONAL_FILE` (1 demotion, 2 non-comment mentions). **Caution:** A9 strips only full-line `^[[:space:]]*#` comments, so never mention `_provisional_append` or `SOLEUR_PJ_PROVISIONAL_FILE` even in trailing inline `#` comments in `scripts/test-all.sh`.
  - A10 (`:982-983`) pins `export -n SOLEUR_PJ_FIFO` (1).
  - `MIN_PASSES_FLOOR=85` (`:47`, enforced `:1135`) and `AFFECTED_TESTS_MIN_ASSERTIONS:-553` (`plugins/soleur/scripts/affected-tests.test.sh:2676`, preserving jq-optional slack).
- **`affected-tests.sh` line-120 & sibling pins:**
  - **`D23c` (`plugins/soleur/scripts/affected-tests.test.sh:1903-1908`):** scans ONLY `sed -n '1,120p'` of `affected-tests.sh` for `git`, `getconf|sysctl`, and `timeout|gtimeout`. Right now `getconf sysctl` is on **line 119**! Any header comment edit MUST fold into existing lines 48–60 with net `<= +1` line (prefer `0` net added lines) so line 119 stays `<= 120`.
  - **C6 (`plugins/soleur/test/affected-tests-pool-default.test.sh:165-173`):** pins exact 2 non-comment mentions of `SOLEUR_TEST_JOBS` (`affected-tests.sh:610-611`); do not alter lines 610–611.
  - **`want_field` (`affected-tests.test.sh:755-759`) & X1 (`:2644`):** match `AFFECTED_GATE ` (trailing space), so `AFFECTED_GATE_BUDGET_EXPIRED` never collides.
  - **F4n/F4n2 (`affected-tests.test.sh:2590-2635`):** verbatim-pin 25 sentence fragments in `affected-gate-contract.md` `### rc 1 runner-signal under contention` and the Exit contract `| 1 |` link; edit ONLY `## Output` (`:103-132`).
- **Zero new `.test.sh` files & `fixture-relative-assert` strict equality (learning `knowledge-base/project/learnings/workflow-issues/2026-12-09-a-runner-edit-makes-the-local-battery-a-four-hour-gate-and-the-new-file-ratchets-fire-only-in-ci.md`):**
  - Extending the 3 already-registered suites avoids new shard-duration/orphan-census/baseline rows.
  - `plugins/soleur/test/fixture-relative-assert.test.sh` enforces **row-by-row EQUALITY** against `plugins/soleur/test/fixture-relative-assert.baseline.txt` (`scripts/test-all-parallel-contention.test.sh` is pinned at `8` and does NOT currently define `assert_fixture_dir`). Define `assert_fixture_dir` in `test-all-parallel-contention.test.sh`, guard every new `rm -rf`/`git -C`/`mv`/`>` temp write with it, and do not alter existing baseline sites (or re-run `--write-baseline` if an existing count genuinely decreases). Always use here-strings (`grep -q ... <<<"$var"`) instead of `producer | grep -q` under `set -o pipefail`.

## Stack Skills

- `soleur:typescript-node` (detected via repo `tsconfig.json` / `package.json`; outside this diff's bash/markdown scope)
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform`; outside this diff's bash/markdown scope)

## Open Code-Review Overlap

- `#7942`: `Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate` (mentions `scripts/test-all.sh`) — **Acknowledge**: unrelated suite-glob/filename-convention issue for two `*.mutation.sh` files; separate lifecycle and out of scope for #12728.

## Proposed Solution

### 1. Runner Signal-Drain Attribution (`scripts/test-all.sh`, CTO Ruling T2)

1. **Declare globals above the `tc_acquire` splice anchor** (beside `_pj_sig=0` at `:2177` and `_pj_rc=()` at `:2184`; bash 3.2 + 5.1 safe):
   ```bash
   _pj_sig_name=""                 # first signal name caught by the parallel INT/TERM trap (empty on torn wait -n)
   declare -a _pj_term_by_runner=() # per-job drain signal name when _pj_drain issued kill -TERM to a live worker
   ```
2. **Lock first-signal capture in `_pj_resolve_run_mode` (`:2288`):**
   ```bash
   _pj_sig_name=""
   trap '_pj_sig=1; [[ -z "$_pj_sig_name" ]] && _pj_sig_name=SIGINT' INT
   trap '_pj_sig=1; [[ -z "$_pj_sig_name" ]] && _pj_sig_name=SIGTERM' TERM
   ```
   Locking `[[ -z "$_pj_sig_name" ]]` guarantees a second signal arriving mid-drain cannot overwrite the reported signal name between `RUNNER_SIGNAL_DRAIN` and `_pj_render`.
3. **Emit `[parallel] RUNNER_SIGNAL_DRAIN` on both stdout and stderr at the top of `_pj_drain`'s `if (( _pj_sig == 1 ))` branch (`:2546`), and mark only workers actually signalled:**
   ```bash
   if (( _pj_sig == 1 )); then
     local _drain_sig="${_pj_sig_name:-unknown}"
     local _pj_drain_live=0 _pj_drain_queued=0 _pj_drain_unacc=0 _pj_drain_msg=""
     for (( j=0; j<_pj_submitted; j++ )); do
       case "${_pj_state[j]}" in
         live)        _pj_drain_live=$(( _pj_drain_live + 1 )) ;;
         queued)      _pj_drain_queued=$(( _pj_drain_queued + 1 )) ;;
         unaccounted) _pj_drain_unacc=$(( _pj_drain_unacc + 1 )) ;;
       esac
     done
     _pj_drain_msg="[parallel] RUNNER_SIGNAL_DRAIN signal=${_drain_sig} runner_pid=$$ live=${_pj_drain_live} queued=${_pj_drain_queued} unaccounted=${_pj_drain_unacc} — runner interrupted; issuing SIGTERM to live workers and marking queued suites UNACCOUNTED"
     printf '%s\n' "$_pj_drain_msg"
     printf '%s\n' "$_pj_drain_msg" >&2
     for (( j=0; j<_pj_submitted; j++ )); do
       if [[ "${_pj_state[j]}" == "live" ]] && [[ ! -f "${_pj_cap}/${j}.rc" ]]; then
         if kill -TERM "${_pj_pid[j]}" 2>/dev/null; then
           _pj_term_by_runner[$j]="$_drain_sig"
         fi
       fi
     done
     # Guard sleep inside the 5s grace loop under set -e so a second signal cannot abort drain before kill -KILL / render:
     # sleep 0.1 || true
   ```
   *Why both `queued=` and `unaccounted=`?* When `SIGTERM` interrupts `_pj_reap` inside `_pj_submit` (the exact #12728 saturated-pool shape), subsequent `run_suite` registrations hit `_pj_submit:2486-2490` and are recorded `unaccounted` before `_pj_drain` starts, while parked `*` / in-queue suites remain `queued`. Reporting both makes the marker truthful for both shapes under ADR-166.
   *Why `[[ ! -f "${_pj_cap}/${j}.rc" ]] && kill -TERM ...`?* Prevents attributing a worker that already wrote its exit code or already vanished (`ESRCH`) right before `_pj_drain` ran.
   *Why `sleep 0.1 || true` at `:2559`?* Under `set -e` (`:2`), a process-group signal interrupting `sleep 0.1` exits non-zero and would abort `_pj_drain` before `kill -KILL` escalation and verdict rendering.
4. **Thread `"${_pj_term_by_runner[idx]:-}"` from `_pj_render` (`:2527`) into `_run_suite_verdict` (`:2003`, `$8`, default `""`):**
   - `_pj_render` calls:
     ```bash
     _run_suite_verdict "$label" "${_pj_rc[idx]:-1}" "${_pj_start[idx]:-}" "" "$_suite_log" "$_tov" "${_pj_end[idx]:-}" "${_pj_term_by_runner[idx]:-}"
     ```
   - Serial `run_suite` (`:1966`) passes 5 args unchanged, so `local _runner_drain_sig="${8:-}"` in `_run_suite_verdict` is always empty in serial mode (bash 3.2-safe, zero array access in serial mode, zero hidden global coupling to `_pj_sig_name`).
   - Inside `_run_suite_verdict`'s `killed)` branch (`:2094-2098`):
     - When `[[ -n "$_runner_drain_sig" ]]`:
       ```bash
       echo "[KILLED] $label (exit=$rc, signal-shaped 128+$(( rc - 128 )) = SIG${_sig_name}, ${elapsed_ms}ms) — UNRESOLVED, not a failure: runner received ${_runner_drain_sig} and _pj_drain issued SIGTERM to this live worker (an outer wrapper may also have signalled the process group).${_bnote}${_log_field}"
       ```
     - Otherwise (serial mode, standalone `selfterm`, or any worker that exited signal-shaped before `_pj_drain` signalled it): keep the exact existing `echo "[KILLED] ... this runner did not measure what terminated it, and exit $rc is also what a suite calling exit($rc) reports.${_bnote}${_log_field}"` **byte-for-byte**.

### 2. Budget-Expiry Attribution (`plugins/soleur/scripts/affected-tests.sh`, CTO Ruling T3)

In the delegated runner arm's `124|137)` case (`plugins/soleur/scripts/affected-tests.sh:625-637`), keeping all syntax strictly bash 3.2-safe:

```bash
124|137)
  if [[ "$AFFECTED_BUDGET_ACTIVE" == 1 && "$CI_NAME" != none ]]; then
    if [[ "$rc" -eq 124 ]]; then
      printf 'AFFECTED_GATE_BUDGET_EXPIRED budget_s=%s runner_rc=124 signal=SIGTERM — wall-clock budget expired; timeout sent SIGTERM to %s\n' \
        "$CFG_BUDGET_SECONDS" "$RUNNER"
    fi
    if affected_sidecar_red "$PROVISIONAL_FILE" "$AFFECTED_DEADLINE"; then
      if [[ "$rc" -eq 137 ]]; then
        echo "affected-tests: the runner exited 137 (SIGKILL — OOM or kill escalation), not necessarily budget expiry; deferral suppressed by provisional failure before deadline." >&2
      fi
      printf 'affected-tests: provisional failure recorded before the %ss budget deadline — deferral does not apply (reason=failed-before-budget).\n' \
        "$CFG_BUDGET_SECONDS"
      finish 1 "$_dmode" failed-before-budget runner "$CI_NAME" - - -
    fi
    if [[ "$rc" -eq 137 ]]; then
      echo "affected-tests: the runner exited 137 (SIGKILL — OOM or kill escalation), not necessarily budget expiry; deferral still applies." >&2
    fi
    finish 6 "$_dmode" budget-deferred runner "$CI_NAME" - - -
  fi
  if [[ "$rc" -eq 137 ]]; then
    echo "affected-tests: the runner exited 137 (SIGKILL — OOM or kill escalation); budget deferral is not active." >&2
  fi
  finish 1 "$_dmode" failed runner "$CI_NAME" - - -
  ;;
```

- **Header comment (`D23c` line-120 constraint):** Fold `AFFECTED_GATE_BUDGET_EXPIRED` into the existing marker list inside lines 48–60 with **0 net added lines** so `getconf sysctl` (`:119`) remains `<= line 120` and `D23c` (`sed -n '1,120p'`) stays green.
- **Sibling `124|137)` arms (`:550-555` custom-command and `:960-966` stack-adapter):** Explicitly left untouched (out of scope — neither has a provisional-red sidecar).

### 3. Cross-Worktree Non-Interference Proof & Attribution Tests (`scripts/test-all-parallel-contention.test.sh`, `scripts/test-all-parallel-scheduler.test.sh`, `plugins/soleur/scripts/affected-tests.test.sh`, CTO Ruling T1)

1. **`scripts/test-all-parallel-contention.test.sh` (new arms C4 + C5):**
   - Define `assert_fixture_dir` at top of file (same pattern as `test-all-parallel-scheduler.test.sh:107`) and guard every new temp write/cleanup so `fixture-relative-assert.baseline.txt` (`8`) stays exact.
   - **C4 (Live two-worktree behavioural repro of #12728):**
     - Create an isolated temp repo `$TMP/wt-a` (`env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR git init`) and sibling worktree `$TMP/wt-b` (`git -C "$TMP/wt-a" worktree add "$TMP/wt-b" -b sibling`).
     - Stage a dedicated C4 sandbox inside BOTH `$WT_A` and `$WT_B` where the runner path ends in literal `scripts/test-all.sh` (required by `_tc_is_run_proc`), copying `scripts/lib/{test-contention,repo-write-boundary,test-relevance-paths,test-suite-lanes}.sh` and `scripts/orphan-process-reaper.sh`, keeping `tc_preamble`, `orphan-process-reaper.sh report`, sibling refusal, and `tc_acquire "test-all"` **un-neutered**, and splicing only AFTER `tc_acquire "test-all"` to `tc_epilogue` (preserving `_pj_lock_held`, `_pj_resolve_run_mode`, fixture `run_suite`, and `_pj_drain`; removing `_gc_durable_logs`).
     - Env isolation for both A and B: `env -u CI -u SOLEUR_SUBAGENT -u SOLEUR_DISABLE_SESSION_STATE -u TC_SIBLING_RUN_COUNT`, `TC_SESSION_STATE="$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh"`, `SOLEUR_SESSION_STATE_ROOT="$TMP/c4-state"`, `SOLEUR_SCRATCH_BASE="$TMP/c4-scratch"`, `ORPHAN_REAPER_EVIDENCE_FILE="$TMP/c4-orphan.ev"`, `ORPHAN_REAPER_LOCKFILE="$TMP/c4-orphan.lock"`, `TC_QUEUE_POLL_S=1`, `TC_WAIT_HEARTBEAT_S=0`, `TC_LOCK_TIMEOUT=30`, `TC_QUEUE_TIMEOUT=30`.
     - **Process-group isolation (`setsid`):** Start worktree A in its own session/pgroup via `setsid bash "$WT_A/scripts/test-all.sh" --full` with `SOLEUR_ALLOW_FULL_GATE=1` (so any real host `test-all.sh` cannot refuse A) and two live workers that touch ready-files (`ready.A1`, `ready.A2`), trap `TERM` to write a `got_term` marker file if ever signalled, and wait on a bounded-timeout `release` file (no fixed sleeps; keeps suite near its 4.2 s weight in `suite-durations.tsv`). Register `kill -TERM -- "-$WT_A_PID"` in the script's `EXIT` cleanup trap so workers can never leak.
     - **C4a (default `--full` refusal):** After both `ready.A1` and `ready.A2` exist, run worktree B (`bash "$WT_B/scripts/test-all.sh" --full`, WITHOUT `SOLEUR_ALLOW_FULL_GATE`). Assert B exits `4`, B's `[contention] siblings:` names `$WT_A`, B's `ORPHAN_SCAN` reports `valid=1` + `mode=report` + `signalled=0`, and neither worker in A wrote `got_term`.
     - **C4b (`SOLEUR_ALLOW_FULL_GATE=1` lock-queued):** While A is still live, start worktree B in the background with `SOLEUR_ALLOW_FULL_GATE=1 bash "$WT_B/scripts/test-all.sh" --full`. Wait until B emits `ORPHAN_SCAN` (`mode=report`, `signalled=0`) and queues on the shared lock (`LOCK_WAITING` / lock wait), then touch `release` so A completes. Assert A exits `0` with zero `got_term`, zero `[KILLED]`, zero `[UNACCOUNTED]`, and B completes `0` after A.
   - **C5 (Shell-aware static cross-worktree signal-boundary guard — Guard 1):**
     - Implement via an inline `python3` shell-aware tokenizer invoked from C5 that:
       1. Strips heredoc bodies (except heredocs fed to `sh`/`bash`/`eval`), joins `\\\n` line continuations outside single quotes, strips `#` comments at unquoted token boundaries, skips inert quoted strings while recursively scanning `trap <action>`, `eval`, `(ba)?sh -c`, and `$(...)`/backtick substitutions, and strips command wrappers (`command`, `builtin`, `exec`, `timeout ...`).
       2. Classifies every `kill`, `pkill`, `killall`, and `orphan-process-reaper.sh` invocation across the 4 target scripts (`scripts/test-all.sh`, `scripts/lib/test-contention.sh`, `scripts/orphan-process-reaper.sh`, `scripts/tmpfs-guard.sh`):
          - Rejects any `pkill` or `killall`, any `kill 0` or negative PGID (`-N` / `-$var`), and any `orphan-process-reaper.sh reap` invocation in `scripts/test-all.sh`.
          - Allows `kill -l`/`-L` in `scripts/test-all.sh` only; allows `kill -0` liveness probes on the allowlisted PID variables (`_ENUM_TOP_PID`, `_ENUM_WD_PID`, `_RUN_WD_PID`, `_RUN_WD_TOP_PID`, `_RUN_WD_PARENT_PID`, `_wd_kp`, `_pj_pid[j]` in `test-all.sh`; `_hpid` in `test-contention.sh`); restricts signal-delivering `kill` (handling `-SIG`, `-s SIG`, and `--`) to the per-file allowlist (`test-all.sh`: `_wd_sleep`, `_wd_kid`, `_ENUM_TOP_PID`, `_ENUM_WD_PID`, `_RUN_WD_TOP_PID`, `_RUN_WD_PID`, `_pj_pid[j]`; `test-contention.sh`: `_hb_sleep`, `_hb_pid`; `orphan-process-reaper.sh`: only `kill -TERM -- "$pid"` inside `signal_one`, count `== 1`, zero `kill -KILL`; `tmpfs-guard.sh`: empty set).
          - Enforces non-vacuity floors: `checked_files == 4`, `test-all.sh` signal-delivering `kill` sites `>= 18`, `test-all.sh` `orphan-process-reaper.sh report` `>= 1`, `test-contention.sh` signal-delivering `kill` sites `>= 2`, `orphan-process-reaper.sh` signal-delivering `kill` sites `== 1`.
       3. Runs 5 self-test mutations against temp copies in `$TMP`:
          - M1: `orphan-process-reaper.sh report` → `reap` in temp `test-all.sh` → RED.
          - M2: append `pkill -TERM sleep` in temp `test-all.sh` and `tmpfs-guard.sh` → RED.
          - M3: inject `kill -TERM 0`, backslash-continued `kill \` + `\n  -TERM 0`, `trap 'kill -TERM 0' EXIT`, and `command kill -TERM -- -123` → RED.
          - M4: empty file list / zero matched sites → RED (floor assertion).
          - M5 (anti-FP negative control): add `# kill -TERM 0` comment + `echo "do not pkill"` prose to temp copy → GREEN.

2. **`scripts/test-all-parallel-scheduler.test.sh` (new arm A11):**
   - Add a split-stream capture helper (`>"$TMP/a11.out" 2>"$TMP/a11.err"`, unlike merged `run_arm`) so Guard 2 Mutation #1 (dropping stdout `printf` while keeping stderr) goes RED.
   - **A11a (`SIGTERM` with live + parked-star + post-signal registrations):** Assert BOTH `a11.out` and `a11.err` contain `[parallel] RUNNER_SIGNAL_DRAIN signal=SIGTERM runner_pid=... live=2 queued=1 unaccounted=...`; assert live workers render `[KILLED] <label> (exit=143, signal-shaped 128+15 = SIGTERM, ...ms) — UNRESOLVED, not a failure: runner received SIGTERM and _pj_drain issued SIGTERM to this live worker (an outer wrapper may also have signalled the process group).`; assert queued/post-signal workers render `[UNACCOUNTED]`.
   - **A11b (`SIGINT`):** Assert `RUNNER_SIGNAL_DRAIN` carries `signal=SIGINT` on both stdout and stderr and drain-killed workers carry `runner received SIGINT`.
   - **A11c (Mixed `selfterm` + later runner `SIGTERM`):** Serialize `selfterm` → `sig_after` on a shared `lane_declare` token and gate `sig_after` on `slowL`'s start-ready file; assert `selfterm` keeps `"this runner did not measure what terminated it"` while `slowL` carries `"runner received SIGTERM and _pj_drain issued SIGTERM to this live worker"`.
   - **A11d (Clean parallel run):** Assert zero `RUNNER_SIGNAL_DRAIN` lines on stdout or stderr.
   - Raise `MIN_PASSES_FLOOR` flush with the new assertion count.

3. **`plugins/soleur/scripts/affected-tests.test.sh` (new F4o–F4r assertions):**
   - Extend `_run_gate` (or add a split-stream helper for F4o–F4r) to capture `.stdout` and `.stderr` separately while preserving combined `$RSEQ.out` for existing `X1`/`X2` checks.
   - **F4o (`rc=124` + sidecar red, armed budget):** stdout contains `AFFECTED_GATE_BUDGET_EXPIRED budget_s=60 runner_rc=124 signal=SIGTERM` and `deferral does not apply (reason=failed-before-budget)`; final `AFFECTED_GATE` has `reason=failed-before-budget`, `rc=1`.
   - **F4p (`rc=124` + empty sidecar, armed budget):** stdout contains `AFFECTED_GATE_BUDGET_EXPIRED budget_s=60 runner_rc=124 signal=SIGTERM` AND `AFFECTED_GATE_BUDGET_DEFERRED`; `rc=6`.
   - **F4q (`rc=137` + sidecar red & `rc=137` + empty sidecar, armed budget):** on sidecar red, stdout does NOT contain `AFFECTED_GATE_BUDGET_EXPIRED` and contains `budget deadline — deferral does not apply`, stderr contains `exited 137` + `deferral suppressed` and does NOT contain `deferral still applies`, `rc=1`; on empty sidecar, stderr contains `exited 137` + `deferral still applies`, `rc=6`.
   - **F4r (unarmed budget — no CI, `rc=124` and `rc=137`):** stdout does NOT contain `AFFECTED_GATE_BUDGET_EXPIRED`; on `rc=137` stderr contains `budget deferral is not active` and does NOT contain `deferral still applies`; `rc=1` with `reason=failed`.
   - Raise `AFFECTED_TESTS_MIN_ASSERTIONS` by the exact count of new unconditional F4o–F4r assertions (preserving existing jq-optional slack).

### 4. ADR Addenda & Contract Reference (`ADR-177`, `ADR-242`, `affected-gate-contract.md`, CTO Ruling T4)

1. **`knowledge-base/engineering/architecture/decisions/ADR-177-test-runner-result-taxonomy-unresolved-is-not-failed.md`:** Append `## Addendum — 2026-12-12 (#12728)` at EOF (strictly append-only; ADR-177 has no YAML frontmatter), noting that Decision item 5 (`:71-73`) is narrowed *only* for the measured `_pj_drain` signal-drain case (`[parallel] RUNNER_SIGNAL_DRAIN` stdout+stderr + measured runner-drain `[KILLED]` clause while preserving the `[KILLED] <label> (exit=..., signal-shaped ..., ...ms) — UNRESOLVED, not a failure:` contract and leaving all non-drain `[KILLED]` lines byte-identical).
2. **`knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`:** Prepend a newest-first entry in YAML frontmatter `amended_by:` pointing to `see ## Amendment — 2026-12-12 (#12728)` AND append `## Amendment — 2026-12-12 (#12728)` at EOF (matching 22/23 existing entries) documenting `AFFECTED_GATE_BUDGET_EXPIRED` on armed `rc=124`, the `failed-before-budget` stdout explanation, and scoping `rc=137`'s `"deferral still applies"` notice strictly to `budget-deferred`.
3. **`plugins/soleur/skills/ship/references/affected-gate-contract.md`:** Document `AFFECTED_GATE_BUDGET_EXPIRED` under `## Output` (`:103-132`) ONLY (leaving `## Exit contract` row `| 1 |` link and the entire `### rc 1 runner-signal under contention` section completely untouched so F4n/F4n2 verbatim pins stay 100% intact).

## Technical Considerations

- **Architecture impacts:** Narrow, additive observability improvements within ADR-166, ADR-177, ADR-195, and ADR-242; zero exit-code changes, zero lock/queue semantics changes, zero reaper behavior changes.
- **Portability (bash 3.2 vs 5.1):** All edits in `plugins/soleur/scripts/affected-tests.sh` and top-level/`_run_suite_verdict` code in `scripts/test-all.sh` are strictly bash 3.2-safe (`printf`, `declare -a`, positional `$8`, `[[ ... ]]`); `_pj_drain`/`_pj_render` remain inside the bash >= 5.1 parallel-mode gate (`scripts/test-all.sh:2242`).
- **Performance implications:** Zero hot-path overhead on healthy runs (`RUNNER_SIGNAL_DRAIN` runs only on `_pj_sig=1`; `AFFECTED_GATE_BUDGET_EXPIRED` runs only on `rc=124`; `orphan-process-reaper.sh` unchanged).
- **Security considerations:** `RUNNER_SIGNAL_DRAIN` prints only fixed tokens and integers (`signal`, `runner_pid`, `live`, `queued`, `unaccounted`) — no attacker-controlled strings. `AFFECTED_GATE_BUDGET_EXPIRED` prints validated integer `CFG_BUDGET_SECONDS` and fixed `RUNNER`.
- **NFR impacts (`knowledge-base/engineering/architecture/nfr-register.md`):** Improves local/CI test-runner Observability (NFR-001 Logging — structured, attributable termination markers on stdout+stderr); no runtime platform container (`dashboard`, `api`, `auth`, `supabase`, `hetzner`) is affected.

## User-Brand Impact

- **If this lands broken, the user experiences:** A broken `scripts/test-all.sh` parallel drain or `plugins/soleur/scripts/affected-tests.sh` budget arm would misreport or abort local affected-suite test gates in Soleur-guided developer repositories (especially customer repos invoking `affected-tests.sh`), delaying PR verification without exposing or mutating any user data.
- **If this leaks, the user's workflow is exposed via:** None — no credentials, secrets, PII, or network egress exist in `scripts/test-all.sh` or `plugins/soleur/scripts/affected-tests.sh`; emitted markers contain only local signal names, PIDs, counts, and budget seconds.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Local/CI test-runner diagnostic markers and test assertions are internal verification machinery (`meta/machinery`) with no production runtime, credential, auth, billing, or user-data exposure; a defect is caught by CI (`test-scripts`) before merge and cannot cause a single-user or aggregate customer incident.

## Observability

```yaml
liveness_signal:
  what: "Named termination-attribution markers emitted on signal-interrupted parallel drains (RUNNER_SIGNAL_DRAIN) and armed wall-clock budget expiry (AFFECTED_GATE_BUDGET_EXPIRED), verified per-PR by CI test-scripts"
  cadence: "Per interrupted test-all.sh parallel run / per affected-tests.sh budget expiry; continuous regression check on every PR via ci.yml test-scripts"
  alert_target: "PR author / CI required test check (ci.yml test-scripts)"
  configured_in: "scripts/test-all.sh (_pj_drain) and plugins/soleur/scripts/affected-tests.sh (delegated runner 124|137 arm)"

error_reporting:
  destination: "Local gate stdout + stderr and GitHub Actions job logs (no Sentry DSN; local/CI shell tooling)"
  fail_loud: "[parallel] RUNNER_SIGNAL_DRAIN signal=<SIG> runner_pid=<pid> live=<N> queued=<Q> unaccounted=<U> on stdout+stderr; AFFECTED_GATE_BUDGET_EXPIRED budget_s=<N> runner_rc=124 signal=SIGTERM on stdout"

failure_modes:
  - mode: "Parallel test-all.sh run terminated by SIGTERM/SIGINT without naming the runner-level signal drain"
    detection: "scripts/test-all-parallel-scheduler.test.sh A11 asserts RUNNER_SIGNAL_DRAIN on both stdout and stderr plus measured drain [KILLED] wording"
    alert_route: "CI test-scripts required check fails on PR"
  - mode: "affected-tests.sh budget timeout (rc=124) ends failed-before-budget without disclosing budget expiry, or rc=137 falsely prints 'deferral still applies'"
    detection: "plugins/soleur/scripts/affected-tests.test.sh F4o-F4r assert AFFECTED_GATE_BUDGET_EXPIRED on stdout for rc=124 and suppression of misleading rc=137 deferral prose on stderr"
    alert_route: "CI test-scripts required check fails on PR"
  - mode: "Future edit introduces a cross-worktree signal call in test-all.sh startup, orphan-process-reaper.sh integration, test-contention.sh, or tmpfs-guard.sh"
    detection: "scripts/test-all-parallel-contention.test.sh C4 (live two-worktree repro) + C5 (shell-aware static signal-site guard with 5 mutation/anti-FP self-tests)"
    alert_route: "CI test-scripts required check fails on PR"

logs:
  where: "Per-run durable logs under ${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs/ and caller stdout/stderr capture; CI shard logs in GitHub Actions"
  retention: "14 days local (_gc_durable_logs in scripts/test-all.sh); 90 days GitHub Actions"

discoverability_test:
  command: grep -oF AFFECTED_GATE_BUDGET_EXPIRED plugins/soleur/scripts/affected-tests.sh
  expected_output: AFFECTED_GATE_BUDGET_EXPIRED
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR ordinal is minted (CTO ruling T4). Amend two existing ADRs in-PR via `soleur:architecture` conventions:

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-177-test-runner-result-taxonomy-unresolved-is-not-failed.md`:** Append `## Addendum — 2026-12-12 (#12728)` documenting the measured `_pj_drain` runner-signal-drain attribution (`[parallel] RUNNER_SIGNAL_DRAIN` + runner-drain `[KILLED]` clause while keeping non-drain `[KILLED]` lines byte-identical and preserving the `[KILLED] <label> (exit=N, signal-shaped 128+n = SIGNAME, Nms) — UNRESOLVED, not a failure:` contract).
- **Amend `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`:** Prepend `amended_by:` YAML entry + append `## Amendment — 2026-12-12 (#12728)` documenting `AFFECTED_GATE_BUDGET_EXPIRED` stdout emission on armed-budget `rc=124`, the `failed-before-budget` stdout explanation, and scoping the `rc=137` `"deferral still applies"` notice strictly to the deferral branch.

### C4 views

**No C4 impact** — verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (13 passed, 0 failed):

- **(a) External human actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — none added, removed, or given new access; local developer test-runner output stays on the developer/CI machine (`founder` / CI).
- **(b) External systems / vendors checked:** `codex`, `devin`, `cursorCli`, `anthropic`, `github`, `cloudflare`, `doppler`, `discord`, `stripe`, `plausible`, `resend`, `pushService`, `ghcr`, `projectZot`, `dockerHub`, `inngestReleases`, `anchoreGrype`, `zotRegistry`, `betterstack`, `sentry`, `flagsmith`, `sigstore`, `letsencrypt`, `publicResolvers`, `systemdUser`, `slack`, `playwrightMcp`, `npmRegistry`, `soleurMarketplace` — zero new external systems or outbound network calls.
- **(c) Containers / data stores checked:** `platform.webapp`, `platform.engine`, `platform.plugin` (`skills`, `agents`, `kb`), `platform.infra` — zero new containers, stores, write surfaces, skills, agents, or cron monitors (so zero `model.c4` embedded-count cardinalities change; `c4-count-parity.test.sh` 13/13 green).
- **(d) Actor-to-surface access relationships checked:** Unchanged; `scripts/test-all.sh` and `plugins/soleur/scripts/affected-tests.sh` already execute locally and in CI with no new credential or trust boundary.

### Sequencing

True the moment the PR merges — no soak window, no feature flag, no migration.

## Guard Contract

### Guard 1 — Cross-worktree signal non-interference boundary (C4 + C5 in `scripts/test-all-parallel-contention.test.sh`)

**Property.** No startup, contention, reaper-preamble, or watchdog path across `scripts/test-all.sh`, `scripts/lib/test-contention.sh`, `scripts/orphan-process-reaper.sh`, or `scripts/tmpfs-guard.sh` may deliver a signal to a process executing in a live sibling worktree.

**Assembly.** Every signal-sending chokepoint across the four runner/contention/reaper scripts — specifically: (1) a shell-aware Python tokenizer scanning all executable `kill` / `pkill` / `killall` call sites (including inside `trap`, `eval`, `(ba)?sh -c`, `$(...)`, backslash continuations, and `command`/`builtin`/`exec`/`timeout` wrappers, while skipping comments/heredocs/inert prose) across `scripts/test-all.sh`, `scripts/lib/test-contention.sh`, `scripts/orphan-process-reaper.sh`, and `scripts/tmpfs-guard.sh`, classifying non-signalling `kill -l`/`-L` and `kill -0` probes (`_ENUM_TOP_PID`, `_ENUM_WD_PID`, `_RUN_WD_PID`, `_RUN_WD_TOP_PID`, `_RUN_WD_PARENT_PID`, `_wd_kp`, `_pj_pid[j]`, `_hpid`) separately from signal-delivering `kill` calls (strictly allowlisted per file: `test-all.sh` own/child PIDs `_wd_sleep`/`_wd_kid`/`_ENUM_TOP_PID`/`_ENUM_WD_PID`/`_RUN_WD_TOP_PID`/`_RUN_WD_PID`/`_pj_pid[j]`, `test-contention.sh` `_hb_sleep`/`_hb_pid`, `orphan-process-reaper.sh` single `kill -TERM -- "$pid"` gated by G1–G7, `tmpfs-guard.sh` empty set — rejecting any `kill 0`, negative PGID, `pkill`, `killall`, or unclassified site, with floors `checked_files == 4`, `test-all.sh` signal-delivering kills `>= 18`, `test-contention.sh >= 2`, `orphan-process-reaper.sh == 1`); (2) every invocation of `scripts/orphan-process-reaper.sh` inside `scripts/test-all.sh` (must be `report` only, count `>= 1`, zero `reap`); and (3) end-to-end execution of `scripts/test-all.sh` in live worktree B against `setsid`-isolated width-2 parallel suite workers in sibling worktree A across both default `--full` (refusal) and `SOLEUR_ALLOW_FULL_GATE=1` (lock-queued) paths.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `scripts/test-all.sh` preamble call from `scripts/orphan-process-reaper.sh report` to `scripts/orphan-process-reaper.sh reap` | RED |
| 2 | Add a second signal site in `scripts/test-all.sh` (or `scripts/tmpfs-guard.sh`) after an already-compliant `kill` site using `pkill -TERM`, `kill -TERM 0`, backslash-continued `kill \` + `\n -TERM 0`, `trap 'kill -TERM 0' EXIT`, or `command kill -TERM -- -123` | RED |
| 3 | Target the guard's own dispatch by running C5 against an empty file list or zero matched signal sites (floor assertion `checked_files == 4` and per-file signal-site floors) | RED |
| 4 | Inject a synthetic `kill -TERM <worktree-A-worker-pid>` inside worktree B's startup path during C4 live two-worktree run | RED |

### Guard 2 — Runner signal-drain & budget-expiry attribution (A11 in `scripts/test-all-parallel-scheduler.test.sh` + F4o–F4r in `plugins/soleur/scripts/affected-tests.test.sh`)

**Property.** Whenever `scripts/test-all.sh` parallel mode catches `SIGINT`/`SIGTERM` and drains live workers, or `plugins/soleur/scripts/affected-tests.sh` terminates a delegated runner on an armed wall-clock budget (`rc=124`), the emitted log carries an explicit named attribution marker on the specified stream naming the measured signal/budget cause and never attributes that termination to `"did not measure what terminated it"` or falsely prints `"deferral still applies"` on `failed-before-budget` or unarmed runs.

**Assembly.** Both termination-attribution chokepoints verified with split stdout/stderr capture: (1) `scripts/test-all.sh` (`_pj_resolve_run_mode` first-signal-locked `INT`/`TERM` traps → `_pj_drain` `_pj_sig == 1` block emitting `[parallel] RUNNER_SIGNAL_DRAIN` on both stdout and stderr and setting `_pj_term_by_runner[j]="$_drain_sig"` only when `[[ ! -f "${_pj_cap}/${j}.rc" ]] && kill -TERM` succeeds → `_pj_render` passing `$8` → `_run_suite_verdict` `killed` branch); and (2) `plugins/soleur/scripts/affected-tests.sh` delegated runner `124|137)` arm emitting `AFFECTED_GATE_BUDGET_EXPIRED` on stdout for armed `rc=124`, explaining `failed-before-budget` on stdout, and gating `"deferral still applies"` on stderr exclusively to the `budget-deferred` branch.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the `printf '%s\n' "$_pj_drain_msg"` stdout line (leaving stderr-only) or drop `RUNNER_SIGNAL_DRAIN` emission in `_pj_drain` (caught by split stdout/stderr capture in A11) | RED |
| 2 | Drop `_pj_term_by_runner[j]="$_drain_sig"` propagation to `_run_suite_verdict` so drain-killed workers revert to `"this runner did not measure what terminated it"` (or set it unconditionally so a pre-signal `selfterm` worker loses `"did not measure what terminated it"`) | RED |
| 3 | Drop `AFFECTED_GATE_BUDGET_EXPIRED` on stdout for `rc=124` + `failed-before-budget`, OR leave `"deferral still applies"` firing on stderr for `rc=137` + `failed-before-budget` / unarmed `rc=137` (caught by split stdout/stderr capture in F4o–F4r) | RED |
| 4 | Target the test suites' own dispatch by short-circuiting the runner/gate arms so zero attribution assertions execute (caught by raised `MIN_PASSES_FLOOR` and `AFFECTED_TESTS_MIN_ASSERTIONS` flush floors) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "make the cross-worktree kill boundary explicit — a run in worktree A must never signal suite processes in worktree B (foreign-worktree pids should be skipped unconditionally, like skipped_foreign_uid)" | Guard 1 (C4 live two-worktree repro + C5 shell-aware static signal-boundary guard in `scripts/test-all-parallel-contention.test.sh`); `skipped_foreign_worktree` in `orphan-process-reaper.sh` cut per Phase 0.6b / CTO ruling T1 (live foreign worktrees already unconditionally skipped by G2 `st_nlink == 0`, `test-all.sh` invokes `report`-only, and skipping deleted worktrees would break ADR-195) | mapped |
| 2 | "or at minimum emit a named marker when it does so the killed run can attribute the SIGTERM instead of recording 'did not measure what terminated it'" | Phase 2 (`scripts/test-all.sh`: `[parallel] RUNNER_SIGNAL_DRAIN` stdout+stderr + measured runner-drain `[KILLED]` wording, CTO ruling T2; `plugins/soleur/scripts/affected-tests.sh`: `AFFECTED_GATE_BUDGET_EXPIRED` stdout + `failed-before-budget` / `rc=137` fix, CTO ruling T3) | mapped |
| 3 | "Reproduce: run `bash scripts/test-all.sh --full` in worktree A; mid-run, start `bash scripts/test-all.sh --full` in worktree B; watch A's suites for rc=143." | Phase 1/2 C4 live two-worktree behavioural test in `scripts/test-all-parallel-contention.test.sh` (both default `--full` refusal and `SOLEUR_ALLOW_FULL_GATE=1` lock-queued arms) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/test-all.sh` (`_pj_sig_name`, `_pj_term_by_runner`, `RUNNER_SIGNAL_DRAIN`, drain `[KILLED]` wording) | "emit a named marker when it does so the killed run can attribute the SIGTERM instead of recording 'did not measure what terminated it'" (ask 2) | asked |
| `plugins/soleur/scripts/affected-tests.sh` (`AFFECTED_GATE_BUDGET_EXPIRED`, `failed-before-budget` + `rc=137` attribution) | "our local run was ~40 min into a width-4 full battery when 4 in-flight suites were killed with rc=143 ... ending the run failed-before-budget" + "emit a named marker ... so the killed run can attribute the SIGTERM" (ask 2) | asked |
| `scripts/test-all-parallel-contention.test.sh` (C4 live two-worktree repro + C5 static signal-boundary guard) | "make the cross-worktree kill boundary explicit — a run in worktree A must never signal suite processes in worktree B" + "Reproduce: run `bash scripts/test-all.sh --full` in worktree A; mid-run, start `bash scripts/test-all.sh --full` in worktree B; watch A's suites for rc=143." (asks 1, 3) | asked |
| `scripts/test-all-parallel-scheduler.test.sh` (A11 signal-drain attribution tests + floor raise) | "emit a named marker ... so the killed run can attribute the SIGTERM instead of recording 'did not measure what terminated it'" (ask 2) | asked |
| `plugins/soleur/scripts/affected-tests.test.sh` (F4o–F4r budget-expiry attribution tests + floor raise) | "emit a named marker ... so the killed run can attribute the SIGTERM" (ask 2) | asked |
| `ADR-177` addendum, `ADR-242` amendment, and `plugins/soleur/skills/ship/references/affected-gate-contract.md` Output note | — | inferred — justification: required by `plugins/soleur/skills/plan/SKILL.md` §2.10 (Architecture Decision Gate) and CTO ruling T4 so recorded ADR-177 ("never names what terminated it") and ADR-242 (`failed-before-budget` markers) do not contradict the shipped runner/gate output contracts. |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 8 | Estimated changed lines: ~440
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (`scripts/test-all.sh` signal-drain marker):** When `scripts/test-all.sh` in parallel mode receives `SIGTERM` or `SIGINT` (first-signal locked), `_pj_drain` emits `[parallel] RUNNER_SIGNAL_DRAIN signal=<SIGINT|SIGTERM|unknown> runner_pid=<pid> live=<N> queued=<Q> unaccounted=<U> — runner interrupted; issuing SIGTERM to live workers and marking queued suites UNACCOUNTED` to **both stdout and stderr** before signalling live workers, and guards `sleep 0.1 || true` inside the 5 s grace loop (`scripts/test-all.sh`, `_pj_resolve_run_mode` + `_pj_drain`).
- [ ] **AC2 (`scripts/test-all.sh` drain-killed `[KILLED]` wording + non-drain parity):** Workers that were `live`, lacked `${_pj_cap}/${j}.rc`, and succeeded `kill -TERM "${_pj_pid[j]}"` inside `_pj_drain` render `[KILLED] <label> (exit=<rc>, signal-shaped 128+<n> = SIG<NAME>, <ms>ms) — UNRESOLVED, not a failure: runner received <SIGINT|SIGTERM|unknown> and _pj_drain issued SIGTERM to this live worker (an outer wrapper may also have signalled the process group).`; workers killed outside `_pj_drain` (serial mode, standalone `selfterm`, or a `selfterm` that completed before a later runner signal) keep `"this runner did not measure what terminated it, and exit <rc> is also what a suite calling exit(<rc>) reports."` byte-for-byte (`scripts/test-all.sh`, `_pj_drain` + `_pj_render` + `_run_suite_verdict`).
- [ ] **AC3 (`scripts/test-all.sh` clean-run & splice-window preservation):** `_pj_sig_name=""` and `declare -a _pj_term_by_runner=()` are declared above the `tc_acquire "test-all"` splice anchor; clean parallel and serial runs emit zero `RUNNER_SIGNAL_DRAIN` lines; `scripts/test-all-killed-classification.test.sh` (including AC8 clean-tail byte-identity and A1c `main-health-monitor.yml` parity) and `scripts/test-all-orphan-log-retention.test.sh` remain 100% green.
- [ ] **AC4 (`plugins/soleur/scripts/affected-tests.sh` budget-expiry marker, `rc=137` scoping & `D23c` preservation):** Under `AFFECTED_BUDGET_ACTIVE=1` and `CI_NAME != none`, `rc=124` emits `AFFECTED_GATE_BUDGET_EXPIRED budget_s=<N> runner_rc=124 signal=SIGTERM — wall-clock budget expired; timeout sent SIGTERM to <RUNNER>` to **stdout** on both `failed-before-budget` and `budget-deferred` arms; `failed-before-budget` emits a stdout explanation referencing the budget deadline and `reason=failed-before-budget`; `rc=137` prints `"deferral still applies"` on stderr ONLY on the `budget-deferred` arm (printing `"deferral suppressed"` on `failed-before-budget` and `"budget deferral is not active"` when unarmed); header doc update adds 0 net lines above line 120 so `D23c` stays green; zero emissions of `AFFECTED_GATE_BUDGET_EXPIRED` when budget is unarmed or `rc=137`.
- [ ] **AC5 (Cross-worktree non-interference behavioural repro — C4):** `scripts/test-all-parallel-contention.test.sh` reproduces the #12728 two-worktree scenario using `setsid`-isolated worktree A (live parallel suite workers with `TERM` traps and ready/release sync) and worktree B running live `tc_preamble` + `scripts/orphan-process-reaper.sh report` in both default `--full` refusal (`rc=4`, `[contention] siblings:` naming `$WT_A`) and `SOLEUR_ALLOW_FULL_GATE=1` lock-queued modes, proving worktree A completes `rc=0` with zero `SIGTERM`, zero `[KILLED]`, zero `[UNACCOUNTED]`, and worktree B's `ORPHAN_SCAN` reports `valid=1`, `mode=report`, and `signalled=0`.
- [ ] **AC6 (Cross-worktree signal-boundary static guard — C5):** `scripts/test-all-parallel-contention.test.sh` runs a shell-aware Python tokenizer guarding all `kill`/`pkill`/`killall` sites across `scripts/test-all.sh`, `scripts/lib/test-contention.sh`, `scripts/orphan-process-reaper.sh`, and `scripts/tmpfs-guard.sh` plus zero `orphan-process-reaper.sh reap` invocations in `scripts/test-all.sh`, calibrated to the measured HEAD census with floors (`checked_files == 4`, `test-all.sh` signal-delivering kills `>= 18`, `test-contention.sh >= 2`, `orphan-process-reaper.sh == 1`, `report >= 1`), and passes all 5 mutation/anti-FP self-tests.
- [ ] **AC7 (Test suites, floors, static pins, fixture-relative-assert & ADRs):** `scripts/test-all-parallel-scheduler.test.sh` (A11 split-stream + raised `MIN_PASSES_FLOOR`), `scripts/test-all-parallel-contention.test.sh` (C4 + C5 + `assert_fixture_dir`), `plugins/soleur/scripts/affected-tests.test.sh` (F4o–F4r split-stream + raised `AFFECTED_TESTS_MIN_ASSERTIONS`), `plugins/soleur/test/affected-tests-pool-default.test.sh`, `scripts/orphan-process-reaper.test.sh`, `scripts/test-all-killed-classification.test.sh`, `scripts/test-all-orphan-log-retention.test.sh`, `scripts/lint-orphan-test-suites.sh`, and `plugins/soleur/test/fixture-relative-assert.test.sh` all pass; ADR-177 addendum, ADR-242 YAML `amended_by:` + amendment, and `affected-gate-contract.md` `## Output` are updated without disturbing any F4n/F4n2 verbatim pin.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) issued binding technical rulings on all four architecture/design forks (T1–T4, recorded in `knowledge-base/project/specs/feat-one-shot-12728-sibling-worktree-sigterm/decision-challenges.md`), and three parallel review/verification subagents audited SpecFlow/bash reliability, architecture/simplicity, and precedent-diff/signal-site census:
- **T1:** Keep `scripts/orphan-process-reaper.sh` untouched (G2 `st_nlink == 0` + `report`-only call already enforce live-worktree exclusion and preserve ADR-195); prove and guard the boundary in `scripts/test-all-parallel-contention.test.sh` (C4 + C5).
- **T2:** Emit `[parallel] RUNNER_SIGNAL_DRAIN` on both stdout and stderr in `_pj_drain` (measuring `live=`, `queued=`, and `unaccounted=`) and thread `_pj_term_by_runner[j]` (`$_drain_sig`) into `_run_suite_verdict` (`$8`) for measured drain attribution while preserving non-drain `[KILLED]` byte-identity and `main-health-monitor.yml` parity.
- **T3:** Emit `AFFECTED_GATE_BUDGET_EXPIRED` on stdout for armed `rc=124` in `plugins/soleur/scripts/affected-tests.sh`, explain `failed-before-budget` on stdout, and scope `rc=137`'s `"deferral still applies"` stderr notice strictly to the deferral branch.
- **T4:** No new ADR ordinal and no C4 edit (verified against `{model.c4,views.c4,spec.c4}` + `c4-count-parity.test.sh`); add concise dated addendum to ADR-177 and YAML `amended_by:` + dated amendment to ADR-242.

### Product/UX Gate

Not applicable — mechanical UI-surface scan against `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md` matched zero files in `## Files to Edit` (`scripts/*.sh`, `plugins/soleur/scripts/*.sh`, `knowledge-base/**/*.md`). Tier: `NONE`.

## Test Scenarios

- **TS1 (`integration`, `scripts/test-all-parallel-scheduler.test.sh` A11a):** Given a sandboxed width-2/4 parallel `test-all.sh` run with 2 live workers, 1 parked `*` (`queued=1`), and post-signal registrations (`unaccounted>=1`), when `SIGTERM` is sent to the runner PID `$$`, then BOTH split-captured stdout and stderr contain `[parallel] RUNNER_SIGNAL_DRAIN signal=SIGTERM runner_pid=<pid> live=2 queued=1 unaccounted=<U>`, live workers render `[KILLED] <label> (exit=143, signal-shaped 128+15 = SIGTERM, ...ms) — UNRESOLVED, not a failure: runner received SIGTERM and _pj_drain issued SIGTERM to this live worker (an outer wrapper may also have signalled the process group).`, and queued/post-signal workers render `[UNACCOUNTED]`.
- **TS2 (`integration`, `scripts/test-all-parallel-scheduler.test.sh` A11b):** Given the same setup interrupted by `SIGINT`, when `_pj_drain` runs, then both stdout and stderr `RUNNER_SIGNAL_DRAIN` report `signal=SIGINT` and drain-killed workers name `runner received SIGINT`.
- **TS3 (`integration`, `scripts/test-all-parallel-scheduler.test.sh` A11c):** Given a parallel run where `selfterm` kills itself (`rc=143`) and finishes BEFORE `sig_after` (serialized via `lane_declare` and gated on `slowL`'s start-ready file) sends `SIGTERM` to the runner while `slowL` is live, when `_pj_drain` renders verdicts, then `selfterm` keeps `"this runner did not measure what terminated it"` while `slowL` carries `"runner received SIGTERM and _pj_drain issued SIGTERM to this live worker"`.
- **TS4 (`unit`, `scripts/test-all-parallel-scheduler.test.sh` A11d):** Given a clean parallel run (all `rc=0`), when the run completes, then zero `RUNNER_SIGNAL_DRAIN` lines appear on stdout or stderr.
- **TS5 (`integration`, `plugins/soleur/scripts/affected-tests.test.sh` F4o–F4r, split stdout/stderr capture):**
  - Armed 60 s budget (`CI` detected) + `rc=124` + timely red in `SOLEUR_PJ_PROVISIONAL_FILE`: stdout contains `AFFECTED_GATE_BUDGET_EXPIRED budget_s=60 runner_rc=124 signal=SIGTERM` and `budget deadline — deferral does not apply (reason=failed-before-budget)`; `rc=1`, `reason=failed-before-budget`.
  - Armed 60 s budget + `rc=124` + empty sidecar: stdout contains `AFFECTED_GATE_BUDGET_EXPIRED` AND `AFFECTED_GATE_BUDGET_DEFERRED`; `rc=6`, `reason=budget-deferred`.
  - Armed 60 s budget + `rc=137` + timely red: stdout does NOT contain `AFFECTED_GATE_BUDGET_EXPIRED` and contains `budget deadline — deferral does not apply`; stderr contains `exited 137` + `deferral suppressed` and does NOT contain `deferral still applies`; `rc=1`, `reason=failed-before-budget`.
  - Armed 60 s budget + `rc=137` + empty sidecar: stderr contains `exited 137` and `deferral still applies`; `rc=6`.
  - Unarmed budget (no CI) + `rc=124` or `rc=137`: stdout does NOT contain `AFFECTED_GATE_BUDGET_EXPIRED`; on `rc=137` stderr contains `budget deferral is not active` and does NOT contain `deferral still applies`; `rc=1`, `reason=failed`.
- **TS6 (`integration`, `scripts/test-all-parallel-contention.test.sh` C4):** Given two isolated sibling worktrees A and B sharing a git-common-dir inside `$TMP`, when `setsid`-isolated worktree A runs a width-2 parallel `scripts/test-all.sh --full` (`SOLEUR_ALLOW_FULL_GATE=1`) with live `TERM`-trapping workers synchronized via ready/release files, and mid-run worktree B starts `scripts/test-all.sh --full` with live `tc_preamble` and `orphan-process-reaper.sh report` (C4a default refusal; C4b `SOLEUR_ALLOW_FULL_GATE=1` lock-queued), then C4a exits `4` naming `$WT_A` in `[contention] siblings:` and `ORPHAN_SCAN` reports `valid=1` `mode=report` `signalled=0`, C4b queues behind A and exits `0` after A finishes, and A exits `0` with zero `SIGTERM`, zero `[KILLED]`, and zero `[UNACCOUNTED]`.
- **TS7 (`unit`, `scripts/test-all-parallel-contention.test.sh` C5):** Given the 4 repo scripts (`scripts/test-all.sh`, `scripts/lib/test-contention.sh`, `scripts/orphan-process-reaper.sh`, `scripts/tmpfs-guard.sh`), the shell-aware Python guard passes with `checked_files == 4` and measured per-file floors (`test-all.sh` signal-delivering kills `>= 18`, `report >= 1`; `test-contention.sh >= 2`; `orphan-process-reaper.sh == 1`; `tmpfs-guard.sh == 0`), rejects every mutation self-test (M1 `reap`, M2 `pkill`, M3 `kill 0`/backslash-continuation/`trap`/`command kill -- -123`, M4 empty file list), and passes anti-FP control M5 (`# kill -TERM 0` + `echo "do not pkill"`).

## Files to Edit

1. `scripts/test-all.sh` — declare `_pj_sig_name=""` and `declare -a _pj_term_by_runner=()` above `tc_acquire`; lock first-signal capture in `_pj_resolve_run_mode` traps; emit `[parallel] RUNNER_SIGNAL_DRAIN` (`live=` `queued=` `unaccounted=`) on stdout + stderr in `_pj_drain`; set `_pj_term_by_runner[j]="$_drain_sig"` only when `[[ ! -f "${_pj_cap}/${j}.rc" ]] && kill -TERM` succeeds; guard `sleep 0.1 || true`; pass `"${_pj_term_by_runner[idx]:-}"` as `$8` from `_pj_render` to `_run_suite_verdict`.
2. `plugins/soleur/scripts/affected-tests.sh` — emit `AFFECTED_GATE_BUDGET_EXPIRED` on stdout for armed `rc=124`, emit stdout `budget deadline — deferral does not apply` explanation on `failed-before-budget`, and scope the `rc=137` `"deferral still applies"` stderr notice exclusively to `budget-deferred`; fold marker note into header lines 48–60 with 0 net added lines (`D23c` line-120 pin).
3. `scripts/test-all-parallel-scheduler.test.sh` — add A11 (TS1–TS4 with split stdout/stderr capture, parked-star + post-signal `unaccounted`, `SIGINT`, lane-serialized `selfterm` + later runner `SIGTERM`, clean-run check) and raise `MIN_PASSES_FLOOR`.
4. `scripts/test-all-parallel-contention.test.sh` — define `assert_fixture_dir`, add C4 (TS6: `setsid`-isolated live two-worktree #12728 repro for default refusal + `SOLEUR_ALLOW_FULL_GATE=1` lock-queued arms) and C5 (TS7: shell-aware Python signal-boundary guard + 5 mutation/anti-FP self-tests).
5. `plugins/soleur/scripts/affected-tests.test.sh` — add split stdout/stderr capture and F4o–F4r (TS5: `rc=124`/`rc=137` × sidecar/no-sidecar/no-CI assertions) and raise `AFFECTED_TESTS_MIN_ASSERTIONS` by the exact unconditional delta.
6. `knowledge-base/engineering/architecture/decisions/ADR-177-test-runner-result-taxonomy-unresolved-is-not-failed.md` — append `## Addendum — 2026-12-12 (#12728)` documenting runner-signal-drain attribution.
7. `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md` — prepend YAML `amended_by:` entry + append `## Amendment — 2026-12-12 (#12728)` documenting `AFFECTED_GATE_BUDGET_EXPIRED` and `failed-before-budget` / `rc=137` attribution.
8. `plugins/soleur/skills/ship/references/affected-gate-contract.md` — document `AFFECTED_GATE_BUDGET_EXPIRED` under `## Output` only (leaving `## Exit contract` row `| 1 |` link and `### rc 1 runner-signal under contention` untouched).

*(No new code/test files created. Pipeline-managed artifacts on this branch: this plan, `specs/<branch>/{tasks.md,decision-challenges.md,session-state.md}`, and `knowledge-base/INDEX.md` if regenerated.)*

## Implementation Phases

### Phase 1 — Write failing tests first (RED)
- Add A11 (split stdout/stderr) to `scripts/test-all-parallel-scheduler.test.sh` (TS1–TS4), `assert_fixture_dir` + C4 + C5 to `scripts/test-all-parallel-contention.test.sh` (TS6–TS7), and split stdout/stderr + F4o–F4r to `plugins/soleur/scripts/affected-tests.test.sh` (TS5).
- Verify A11 and F4o–F4r fail against unmodified `scripts/test-all.sh` and `plugins/soleur/scripts/affected-tests.sh`, and C4/C5 run cleanly and catch every injected mutant.

### Phase 2 — Implement attribution markers (GREEN)
- Update `scripts/test-all.sh` per CTO ruling T2 + deepened fixes (globals above `tc_acquire`, first-signal-locked `INT`/`TERM` traps, dual-stream `RUNNER_SIGNAL_DRAIN` with `live=`/`queued=`/`unaccounted=`, gated `_pj_term_by_runner[j]="$_drain_sig"`, `sleep 0.1 || true`, `$8` threading into `_run_suite_verdict`; zero mention of `_provisional_append` or `SOLEUR_PJ_PROVISIONAL_FILE` in new comments).
- Update `plugins/soleur/scripts/affected-tests.sh` per CTO ruling T3 + deepened fixes (`AFFECTED_GATE_BUDGET_EXPIRED` on stdout for armed `rc=124`, `failed-before-budget` stdout `budget deadline` explanation, scoped `rc=137` stderr notices, 0-net-line header comment update keeping `getconf sysctl <= line 120`).
- Raise `MIN_PASSES_FLOOR` in `scripts/test-all-parallel-scheduler.test.sh` and `AFFECTED_TESTS_MIN_ASSERTIONS` in `plugins/soleur/scripts/affected-tests.test.sh` (preserving jq-optional slack).

### Phase 3 — ADR addenda, contract note & full targeted verification
- Append `## Addendum — 2026-12-12 (#12728)` to ADR-177; prepend YAML `amended_by:` + append `## Amendment — 2026-12-12 (#12728)` to ADR-242; add `AFFECTED_GATE_BUDGET_EXPIRED` bullet to `plugins/soleur/skills/ship/references/affected-gate-contract.md` `## Output`.
- Run all touched and neighbor suites:
  - `bash scripts/test-all-parallel-scheduler.test.sh`
  - `bash scripts/test-all-parallel-contention.test.sh`
  - `bash plugins/soleur/scripts/affected-tests.test.sh`
  - `bash plugins/soleur/test/affected-tests-pool-default.test.sh`
  - `bash scripts/test-all-killed-classification.test.sh`
  - `bash scripts/test-all-orphan-log-retention.test.sh`
  - `bash scripts/orphan-process-reaper.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/markdown-lint.sh` on modified markdown files.

## Risks & Mitigations

- **Precedent-diff notes (deepen-plan §4.4):**
  - *Dual-stream `[parallel] RUNNER_SIGNAL_DRAIN`:* Existing `[parallel]` informational lines (`test-all.sh:2215,2265,2289`) are stderr-only, whereas fatal/deadline markers (`_wt_missing_die` `:832-833`, `_ENUM_WD_PID` `:937-938`, `_shard_selects` `:1723-1724`, `WEIGHT_DRIFT*` `test-weight-drift.sh:72-87`) emit to **both stdout and stderr** per `constitution.md:28`. `RUNNER_SIGNAL_DRAIN` follows the fatal/deadline dual-stream precedent so both stdout-capturing callers (`affected-tests.sh`) and stderr-only readers observe it.
  - *Single-line `AFFECTED_GATE_BUDGET_EXPIRED ... — <prose>`:* Earlier `AFFECTED_GATE_*` markers (`common.sh:383,387,399`) emit a bare machine line followed by a separate human line; CTO ruling T3 intentionally puts the short `— wall-clock budget expired; timeout sent SIGTERM to <RUNNER>` suffix on the `AFFECTED_GATE_BUDGET_EXPIRED` line so a single `grep` hit carries full operator context, while `want_field` / `X1` (`AFFECTED_GATE ` with trailing space) never parse underscore-suffixed tokens.
- **Splice-window unbound variable under `set -u`:** Declaring `_pj_sig_name=""` and `declare -a _pj_term_by_runner=()` beside `_pj_sig=0` above `tc_acquire "test-all"` prevents unbound-variable aborts in every sandbox-splicing test suite.
- **`D23c` line-120 header pin (`affected-tests.sh`):** Folding the `AFFECTED_GATE_BUDGET_EXPIRED` doc note into existing header lines 48–60 with 0 net added lines preserves `getconf sysctl` at line 119 (`<= 120`).
- **Breaking `main-health-monitor.yml`, `test-all-killed-classification.test.sh`, `affected-tests.test.sh` F4n/F4n2, or `affected-tests-pool-default.test.sh` C6:** Preserving the exact `[KILLED]` prefix + non-drain byte-identity, leaving `affected-tests.sh:610-611` untouched, and editing only `## Output` in `affected-gate-contract.md` keeps every pin green.
- **Fixture-relative-assert strict equality & pipefail:** Defining `assert_fixture_dir` in `scripts/test-all-parallel-contention.test.sh`, guarding every new temp write, leaving existing baseline sites unchanged, and using here-strings instead of `producer | grep -q` keeps `fixture-relative-assert.test.sh` green.
- **Two-worktree C4 isolation & teardown:** Launching A via `setsid`, passing `env -u CI ...`, isolating `SOLEUR_SESSION_STATE_ROOT` / `SOLEUR_SCRATCH_BASE` / `ORPHAN_REAPER_*`, syncing via ready/release files, and killing `-$WT_A_PID` in the `EXIT` trap ensures deterministic ~2–4 s execution with zero host interference or leaked workers.

## References

- Issue: #12728 (Ref Epic #11556)
- Originating PR & session records: PR #12699, `knowledge-base/project/learnings/2026-11-13-merge-bypass-audit-and-battery-gate-followups-12699.md`, `knowledge-base/project/specs/archive/20261113-035851-feat-one-shot-11556-epic-ac-chain/session-state.md`
- Governing ADRs: ADR-133, ADR-166, ADR-177, ADR-195, ADR-196, ADR-242
- CTO rulings & decision record: `knowledge-base/project/specs/feat-one-shot-12728-sibling-worktree-sigterm/decision-challenges.md`
