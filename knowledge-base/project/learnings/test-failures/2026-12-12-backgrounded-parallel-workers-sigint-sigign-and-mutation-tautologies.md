---
title: "Backgrounded Parallel Workers Inherit SIGINT=SIG_IGN and Signal-Drain Mutation Tautologies"
date: 2026-12-12
category: test-failures
issue: "#12728"
epic: "#11556"
pr: "#14034"
tags:
  - bash
  - sigint
  - sigterm
  - parallel-test-runner
  - mutation-testing
  - test-all
---

# Backgrounded Parallel Workers Inherit SIGINT=SIG_IGN and Signal-Drain Mutation Tautologies

## Problem & Root Cause

While resolving `#12728` (attributing `SIGTERM`/`SIGINT` parallel runner drains in `scripts/test-all.sh` and `AFFECTED_GATE_BUDGET_EXPIRED` in `plugins/soleur/scripts/affected-tests.sh`), two subtle POSIX / bash test-harness failure modes surfaced only under parallel-pool execution and empirical mutation testing:

1. **Non-interactive backgrounded workers inherit `SIGINT=SIG_IGN`:** When `scripts/test-all.sh` runs suites in its parallel pool (`_pj_launch` launches `bash -c ... &`), POSIX specifies that asynchronous commands in a non-interactive shell ignore `SIGINT` and `SIGQUIT`. POSIX bash further forbids `trap '...' INT` from overriding a signal that was `SIG_IGN` at shell entry. Consequently, `A11b` (which sends `SIGINT` to the sandboxed runner) passed when `scripts/test-all-parallel-scheduler.test.sh` ran interactively in the foreground, yet failed silently when the suite itself ran inside a parallel worker (`( exec bash scripts/test-all-parallel-scheduler.test.sh ) & wait $!`).
2. **Tautological signal-drain tests pass even when production guards are deleted:**
   - **Simultaneous pending signals:** Sending `kill -TERM` and `kill -INT` back-to-back lets Linux deliver simultaneous pending signals in ascending signal-number order (`SIGINT` 2 before `SIGTERM` 15); spacing them with `sleep 0.05` lets `_pj_drain` snapshot `_pj_sig_name` before the second signal arrives, hiding a deleted `: "${_pj_sig_name:=...}"` first-signal lock.
   - **Wrapper-subshell signal targeting:** `_pj_launch` wraps each suite in `bash -c 'rc=0; "$@" || rc=$?; printf "%s" "$rc" > "$cap/$idx.rc"; exit "$rc"'`. Sending `kill -TERM "${_pj_pid[j]}"` kills the *wrapper* subshell, not its child script, so a `trap ... TERM` inside the child fixture never fires and cannot distinguish whether `_pj_drain` skipped `kill -TERM`.

## Solution

1. **Reset `SIGINT` to `SIG_DFL` before exec'ing signal-testing sandboxes:** In `scripts/test-all-parallel-scheduler.test.sh` (`run_arm_split`), launch the sandbox through:
   ```bash
   python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])' \
     timeout 120 bash "$sb"
   ```
   Verify every `SIGINT`-trapping test suite under `( exec bash <suite>.test.sh ) & wait $!` to reproduce parallel-pool `SIG_IGN` inheritance.
2. **Eliminate signal-drain test tautologies and verify every guard with explicit mutations:**
   - Test first-signal lock (`a11lock`) by delivering `kill -TERM $$; kill -INT $$` synchronously inside `post_calls` *before* `_pj_drain` snapshots `_pj_sig_name`.
   - Test the `.rc` TOCTOU clear (`a11rc`) by polling for `${_pj_cap}/0.rc`, pre-setting `_pj_term_by_runner[0]=SIGTERM`, and verifying `_pj_drain` clears it on reap.
   - Test the pre-written `.rc` `kill -TERM` skip (`a11rc_skip`) by writing sentinel `99` to `${_pj_cap}/0.rc` while the live wrapper runs a `0.4s` fixture exiting `143`: only if `_pj_drain` skips `kill -TERM` does the wrapper survive to overwrite `0.rc` with `143`.
   - Always run mutation scripts under `set -euo pipefail` and require explicit `[FAIL]` line matches (never rely solely on non-zero exit code).

## Session Errors

1. **C5 `join_continuations` flipped `in_sq` on `#` comment apostrophes.**
   **Prevention:** Handle `\\\n` line continuations inside the primary quote/comment-aware tokenizer rather than in a separate pre-pass.
2. **C5 `SIMPLE_WRAPPERS` omitted shell keywords `if`/`while`/`until`, dropping `test-all.sh` signal count below floor.**
   **Prevention:** Include all POSIX command-introducing keywords (`if`, `then`, `do`, `else`, `elif`, `while`, `until`, `!`) in wrapper stripping and keep exact signal-count floors.
3. **C4a grep matched `[contention] siblings:` header instead of the following `-> pid ... in <WT_A> (` line.**
   **Prevention:** Verify multi-line log formats against actual command output and resolve symlinks with `pwd -P` when asserting worktree paths.
4. **C4/C5 edits triggered `fixture-relative-assert` baseline jump (`8 -> 23`) and `fixture-dir-operand-assert` inline drift.**
   **Prevention:** Place `assert_fixture_dir` immediately before every temp-dir write/copy block and copy the canonical helper verbatim from `plugins/soleur/test/test-helpers.sh`.
5. **`A11b` failed under backgrounded parallel-worker `SIGINT=SIG_IGN` inheritance.**
   **Prevention:** Reset `SIGINT` to `SIG_DFL` via `python3` + `os.execvp` in signal-test harnesses and always verify `SIGINT` suites via `( exec bash <suite> ) & wait $!`.
6. **C5 15-file expansion flagged bash array literal `=( "scripts/orphan-process-reaper.sh" )`.**
   **Prevention:** Parse `VAR=( ... )` array literals as data while still extracting nested `$(...)`/backtick command substitutions.
7. **`lint-shell-capture-exit` S4 flagged tail `[[ ... ]] && grep ...` in `c5_assert_red`.**
   **Prevention:** Use explicit `if ...; then return 0; fi; return 1` at function tails in `.test.sh` helpers.
8. **`a11lock`, `a11rc`, and initial `a11rc_skip` were tautological under mutation (async signal timing + wrapper subshell signal target).**
   **Prevention:** Deliver multi-signal lock checks synchronously before drain, observe wrapper survival via sidecar overwrite rather than child `TERM` traps, and empirically kill every target mutation.
9. **Missing `&&` after Python mutation generator hid `AssertionError: m1 did not land` behind missing-file `rc=1`.**
   **Prevention:** Run mutation harnesses under `set -euo pipefail`, assert each mutation changed the file, and grep for the specific expected `[FAIL]` test name.
10. **`plugins/soleur/skills/work/SKILL.md` headroom fell to 11 B (`< 50 B` ship ready-gate floor, `#12821`) and unanchored triage grep tokens false-positived on test assertion lines.**
    **Prevention:** Check `ceiling - wc -c >= 50` after any budgeted `SKILL.md` edit and anchor log-triage regexes on exact emitter line prefixes.
11. **Ad-hoc invocations used guessed plugin script paths and flags (`pipeline-tally.sh`, `prepush-secret-scan.sh`, `review-scan-gate.sh`).**
    **Prevention:** Check exact script paths/usage before chaining multi-command verification blocks.
12. **Untracked stray file `24` appeared in worktree root during review commands.**
    **Prevention:** Run `git status -s` before committing and before entering `soleur:ship`, removing any stray untracked files.
