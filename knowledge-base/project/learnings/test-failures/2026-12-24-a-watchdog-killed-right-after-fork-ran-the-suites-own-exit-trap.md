---
title: A watchdog killed right after its fork ran the suite's own EXIT trap
date: 2026-12-24
category: test-failures
module: tests/scripts/test-scratch-residue.sh
problem_type: test_failure
component: testing_framework
symptoms:
  - "wait_for: No record of process N, reported from a line inside cleanup()"
  - "22 of 224 rows fail in CI; the same suite is green on the dev host"
root_cause: async_timing
resolution_type: test_fix
severity: medium
tags: [bash, trap, subshell, watchdog, flake, ci, bash-5.2]
issue: 13330
pr: 14627
---

# Learning: a watchdog killed right after its fork ran the suite's own EXIT trap

## Problem

`tests/scripts/test-scratch-residue.sh` sometimes lost 22 rows in CI. `bounded_wait()` forked a watchdog subshell and
sent it TERM as soon as `wait` returned. For a SIGKILLed child that is at once.

A forked bash child starts with a copy of the parent's traps and drops them a moment later. On bash 5.2.21
(ubuntu-24.04 runners), a TERM that lands before that runs the parent's EXIT trap in the child. Here the trap was
`cleanup()`, so the child deleted `$BASE` and every later probe found nothing. Bash 5.3.20 on the dev host lost nothing in
23,729 calls, so local runs did not show it.

## Solution

- `bounded_wait()` polls with `kill -0` against a deadline and starts no watchdog, so it never signals a helper
  that carries the trap.
- `cleanup()` starts with `[[ "$BASHPID" == "$$" ]] || return 0`. This is right for an EXIT-only cleanup set by the
  top-level shell, and wrong for the cases listed below.
- Three sibling suites stop their watchdog with KILL, which cannot run a trap.
- Rows H5a to H5d fail on the old code on any bash version, except H5c, which is the control.

On GitHub runners the old functions lost the directory 283 times in 179,305 calls. The new ones lost it 0 times in 6,980,
where about 11 were expected at the old rate.

## Key Insight

The numbers here were measured on bash 5.2.21, not on a GitHub runner.

- **Do not TERM a child you have just forked while the parent has a destructive trap.** Poll without a
  watchdog, or use KILL, which can leave the watchdog's own `sleep` running until it ends.
- **Write the owner guard with `[[ ]]`, not `[ ]`.** Inside the leaked trap a false `[ ]` sometimes returned 0, and that
  form still lost the directory 887 times in 5,380 calls. This is measured behaviour; the bash source was not checked.
- **The guard alone is not enough.** It protects the directory, but the child still enters the trap and sometimes prints the
  same error line (206 times in 21,583 calls). The line is no measure of damage: without the guard, 2,073
  directories were lost in 17,713 calls and the line never appeared.
- **A plain background command is exposed too.** `sleep 60 & kill $!` lost the directory 185 times in 194.
- **Work between the fork and the TERM narrows the window but does not close it.** With one external command in between, a
  loaded container still lost it 529 times in 20,946.
- **The owner guard is wrong in three places.** In a shared helper that a subshell calls on purpose: the watchdog in
  `scripts/test-all.sh` deletes the run root that way, so `_soleur_scratch_cleanup` must not refuse subshells. In a trap
  set inside `( )`: `$$` is still the outer shell, so the cleanup never runs. In a handler that also traps TERM: the child
  returns from it and keeps running.

Sites with the same shape that were left alone, with reasons, are in the plan's sibling table:
`knowledge-base/project/plans/archive/20261224-132513-2026-12-24-fix-scratch-residue-watchdog-trap-flake-plan.md`.

## Session Errors

1. **The first leak counter used the broken `[ ]` form and read too low.** Recovery: count by checking the directory.
   **Prevention:** measure the damage itself, not a flag set inside the code under suspicion.
2. **The session record said the affected gate killed two suites; it killed four and never measured 75 more.** Recovery:
   corrected during review. **Prevention:** copy killed and unmeasured counts from the gate's own output.
3. **A review fix added the same "Killed" line it removed from another suite.** Recovery: the wait and the command that
   kills now share one redirected group. **Prevention:** after a noise fix, search the new green log for that same noise.
4. **The PR body kept saying the 50 runner runs differed only in log output after the rows had been tightened.** Recovery:
   the body now says which version those runs covered. **Prevention:** when a commit changes measured code, re-read every
   sentence that cites the measurement.
5. **Nine checks run together gave one red** (`scripts/test-all-orphan-log-retention.test.sh`, 2 of 77, load about 34),
   most likely from load; not proven. Recovery: 77 of 77 alone. **Prevention:** run signal and timing suites alone. Its mid-suite
   termination arm sends TERM after 15 s even if the suite never started, so load could fail it; not changed here.
6. **Hook refusals:** commit text mixed with a heredoc or a pipe in one call, and a PR command run with unpushed commits.
   Recovery: separate calls, and scan and push first. **Prevention:** already hook-enforced.
7. **Wrong flags read as empty results:** the seat-guard preflight without `--loaded-root`, and `gh api` job logs without
   `--allow-escape-sequences`. Recovery: added the flags. **Prevention:** treat an empty result from a new command as
   "unknown shape", not as "nothing there".
8. **The review completion floor failed once with no matching issue, and passed on the retry.** The cause was not found.
   **Prevention:** run the floor's own query before acting on its verdict.

9. **The first version of the skill bullet for this lesson gave the owner guard without its limits.** Recovery: review
   caught it and the bullet now names them. **Prevention:** when a rule goes into a skill, carry its exceptions with it.

## Tags

category: test-failures
module: tests/scripts/test-scratch-residue.sh
