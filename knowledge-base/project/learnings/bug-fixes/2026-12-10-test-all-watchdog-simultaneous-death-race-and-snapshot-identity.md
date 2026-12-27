---
module: scripts/test-all.sh + scripts/test-all-orphan-log-retention.test.sh
date: 2026-12-10
problem_type: race_condition
component: shell_process_hygiene
symptoms:
  - "C.9 timed out after 90s+30s (~169s total) with no 'runner died untrappably' line and a surviving sleep child on loaded CI merge_group shards"
  - "Previous budget-widening mitigation (#10787, 20s -> 90s) did not stop recurrences because the failure was a race, not scheduler starvation"
  - "Private fixture log out-c9.log was deleted on EXIT before failure diagnostics were emitted"
root_cause: simultaneous_runner_and_parent_death_race
resolution_type: code_fix
severity: medium
status: closed
tags: [bash, watchdog, race-condition, signals, pgrep, lstart, test-harness, diagnostics]
issue: 9791
pr: 13902
---

# Simultaneous runner+parent death race in `_RUN_WD` and snapshot-before-identity hygiene

## Problem

Issue `#9791` recurred across multiple `merge_group` CI runs (`37840920141`, `38132432806`, `38321608189`, `48119466114`, `48410022474`, `48529642468`) on shard `test-scripts (3/12)` with `scripts/test-all-orphan-log-retention.test.sh` arm C.9 timing out after the full 90s + 30s poll budget (`~169s`) and leaving its `sleep` suite child alive, while deleting `out-c9.log` on `EXIT`.

## Root Cause

Three defects interacted:

1. **Production watchdog race in `scripts/test-all.sh` (`_RUN_WD`):** When `test-all.sh` died untrappably (`SIGKILL`/OOM) and its synchronous parent exited in the window between the runner-liveness check and the parent-liveness check, the parent-liveness debounce leg won `3/3` vs `2/3` and executed `break` into the post-loop parent-death reap block. That block unconditionally overwrote `_wd_kids` with `_wd_descendants "$_wd_self" "$_RUN_WD_TOP_PID"` (empty for a dead runner whose children reparented to init), printed `ERROR: parent process gone`, and left in-flight suite children alive holding the advisory flock fd.
2. **Test fixture bug in C.9 (`scripts/test-all-orphan-log-retention.test.sh`):** C.9 intended to kill the runner while keeping the parent alive, but `( env ... bash "$SBX_C9/test-all.sh" >"$out" 2>&1; wait ) &` exited immediately when `RUNNER_PID` died (`wait` had no background jobs), turning C.9 into a simultaneous runner+parent death race.
3. **Discarded diagnostics and stale timeout text:** `trap 'rm -rf "$TMP"' EXIT` removed `out-c9.log` without emitting failure diagnostics, and the failure string still hardcoded `within 20s` after `#10787` widened the poll budget to 90s.

## Solution

1. **Shared `_wd_reap_retained_kids` chokepoint + post-`break` dead/zombie runner guard (`scripts/test-all.sh`):**
   - Check `! kill -0 "$_RUN_WD_TOP_PID"` and `ps -o stat=` (`== Z*`) plus empty-`lstart` `! kill -0` re-checks in both the in-loop runner-liveness leg and the post-`break` parent-death block, plus a pre-announce empty-`_wd_live_kids` dead/zombie check so a mid-check runner death never clobbers retained child snapshots.
   - Move `_wd_kids_new` / `_wd_kids_meta` snapshot refresh into the verified-healthy runner `else` branch (`_wd_top_fails=0`), recording per-child `lstart` metadata and verifying each child's `lstart` and positive PID (`>1`, `!= self`, `!= runner`) before walking descendants or signaling.
2. **Keep-alive C.9 wrapper, barrier-synchronized C.10 race arm, and bounded guttered diagnostics (`scripts/test-all-orphan-log-retention.test.sh`):**
   - Keep C.9's wrapper genuinely alive (`C9_KEEPALIVE_S=150s`) with an early `TERM` trap and detached stdio, and parameterize all wait budgets (`C9_*_BUDGET_S`, `C10_HIT_BUDGET_S`, `C9_WD_EXIT_BUDGET_S`).
   - Add deterministic regression arm C.10 using a `SHIMBIN/ps` `runner-lstart-delay` mode synchronized via `$dir/hit` and `$dir/release` (released only after `kill -KILL "$RUNNER_PID"` and `wait "$WRAP_PID"`), proving parent-liveness reaches `N/N` and the post-`break` guard still reaps suite children and emits `ERROR: runner died untrappably` exactly once.
   - Add `dump_arm_diag` prefixing every line with non-whitespace `    | ` (neutralizing both `main-health-monitor.yml`'s `^ERROR:` and `watchdog-debounce-soak-9686.sh`'s `^<ts>[[:space:]]+ERROR:`), verified by C.11 across 120-line truncation, 16 KiB byte cap, `ps`/`shim` sections, no-newline pidfile reads, and symlink refusal.

## Prevention

- In process-supervision watchdogs, never refresh a retained child snapshot before verifying the watched parent/runner's identity (`lstart`) — otherwise a recycled PID poisons the snapshot.
- In timing-sensitive shell regression tests, use explicit marker-file barriers (`$dir/hit` + `$dir/release`) rather than fixed `sleep` delays so CI shard starvation cannot invert the intended interleaving.
- Order exact-once log count and negative-string assertions *after* the supervised process exits so double-fire or post-reap fall-through bugs cannot race past the check.

## Session Errors

1. **`read -r` EOF clobber on no-newline pidfile (`dump_arm_diag`):** `IFS= read -r val < "$f" || val=""` overwrote `val` with `""` when `runner.pid` lacked a trailing newline (`read` sets `val` and exits 1 on EOF).
   **Prevention:** Initialize `val=""` on the line before `IFS= read -r val < "$f" 2>/dev/null || true`, and pin a no-newline fixture file in the diagnostic contract test (C.11).
2. **Redundant stdin redirect on `sleep` (`shellcheck SC2217`):** `sleep "$C9_KEEPALIVE_S" </dev/null >/dev/null 2>&1 &` triggered `SC2217` because `sleep` does not read stdin and the enclosing subshell already redirected `</dev/null`.
   **Prevention:** Run `shellcheck -S warning` on edited shell scripts before committing; keep stdin detachment at the enclosing subshell boundary.
3. **Untracked `session-state.md` tripped `completion-floor --phase work` (`missing=clean-tree`):** `session-state.md` was written in the worktree but left unstaged when checking the `work` completion floor.
   **Prevention:** Stage and commit `knowledge-base/project/specs/<branch>/session-state.md` before running `completion-floor.sh --phase work`.
4. **Initial review-round findings in `_RUN_WD` and C.10 (`_wd_kids` snapshot ordering, fixed `sleep 1.5`, un-cleared reaped `C10_WRAP_PID`, `SC2015`/`SC2086`, assertion ordering):** Multi-agent review and fix round 1 surfaced all five before merge.
   **Prevention:** Check snapshot-after-identity ordering, clear tracked PIDs immediately after `wait`, prefer file-barrier handshakes over fixed sleeps in shim tests, and place log-count assertions after supervised-process exit.
5. **Stray untracked file `24` in worktree root during review:** Discovered by the verification pass (`git status --short`) and removed before review attestation.
   **Prevention:** Always verify `git status --short` is empty before posting `Review-Evidence:` and advancing past review.
