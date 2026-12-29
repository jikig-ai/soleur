# Mutation matrix and suite timing: guard bound-deadline

Plan: `knowledge-base/project/plans/2026-12-06-fix-guard-deadline-bound-retryable-deny-plan.md` (Guard Contract, tasks 0.1, 2.11, 3.3).

## Suite wall time and load

`bash plugins/soleur/test/destructive-command-guard-hook.test.sh`, full gate (no `DCG_ROWS`), 16-core host shared with other
worktrees' test runs. Load average is `/proc/loadavg` (1, 5, 15 min) read at the start and at the end of the run.

| Run | Hook | Wall | Load at start | Load at end | Result |
|---|---|---|---|---|---|
| Phase 0 baseline | unchanged (`origin/main`) | 942.6 s | 70.51 64.91 56.88 | 26.37 44.37 51.99 | cases=1276 passes=1275 fails=1 (a load-timing fail, see below) |
| Phase 1 RED | unchanged, RED suite | 603 s | 13.55 29.64 44.52 | 82.55 56.04 47.31 | cases=1324 passes=1251 fails=73 (the RED list, the roster row, harness (a) before MIN_CASES was set, one load-timing row) |
| Phase 2 GREEN, first run | changed | 843 s | 38.34 41.23 55.08 | 11.14 27.90 41.76 | cases=1324 passes=1306 fails=18 (see below: hook runs killed at the suite's 30 s timeout during memory pressure) |
| Phase 2 GREEN, rerun | changed | 279 s | 38.48 33.57 40.84 | 14.81 21.35 33.78 | cases=1324 passes=1324 fails=0 |

The one baseline failure is load, not logic: `bound: 2400 nonexistent rm targets under one parent are judged within the deadline
(the parent is resolved once), in under 5 s -- elapsed=5s (limit 5 s)`. The row answered correctly and took 5 s at a load average
near 70; it is a pre-existing row this change does not touch.

Wall time on this host follows the load, not the change: the same unchanged suite took 942.6 s at a load near 70 and the changed
suite 279 s at a load near 38. The change adds 48 checks (1276 -> 1324) and the rows are fast (each new row is one hook call
under 5 s; R1-R4 never wait on the clock), so no growth over 10% can be attributed to it from these runs; a like-for-like comparison
needs an idle machine.

The first GREEN run's 18 failures were 16 `error(rc=124)` (a hook killed by the suite's 30 s `timeout`) and 2 wrong answers
on `rm` rows whose path resolution runs subshells, all while a concurrent `shellcheck` of the 3000-line suite was using memory
(30 GB host, 5 GB available; that shellcheck was killed). A reduced rerun of the failing rows passed (the session record says
17 rows; which row it left out was not recorded), and the full rerun was green with nothing else running, so all 18, the two
`rm` rows included, pass on the unloaded run. (Count reconciled at review, 2026-12-07.) The two `in under 5 s` timing rows that failed in the baseline and RED runs are pre-existing rows
that answered correctly and took 5-6 s at load 70-80.

## shellcheck (task 2.11)

`shellcheck` is clean (rc 0) on `plugins/soleur/hooks/destructive-command-guard.sh` and
`scripts/verify-agent-security-slice1.sh`. On the hook suite it does not finish on this host: alone it hit a 1500 s timeout
(rc 124), and the same check on `origin/main`'s suite was killed by the kernel at 635 s (rc 137, out of memory). So this is not
caused by the change, but task 2.11 stays open until the suite's shellcheck runs where it can finish (CI).

## Mutation matrix (task 3.3)

Script: in-place, sequential; the unmutated control first. Logs were kept under the session scratchpad.

| # | Mutation | Rows that went red | Verdict |
|---|---|---|---|
| control | unmutated hook and suite, union of every selection below (62 rows, 134 checks) | none | green |
| M-a | `clock_tripped` no longer sets `BOUND_CLOCK` | R1, R1b, R2-zero, 8 `deadline_row` rows, and the `deadline_row lexer-empty` row goes red too: its condition also reads BOUND_CLOCK, which M-a stops setting; `slow-none`, `slow-rec-empty`; the census too (a listed line changed) | KILLED |
| M-a2 | `decide_walk` reads `(( SECONDS >= DEADLINE_S ))` directly instead of `clock_tripped` | census; the 7 `deadline_row` landing checks whose anchor moved | KILLED |
| M-a3 | `record_trip` no longer sets `BOUND_CLOCK` | R2-reorder, the 6 TRIP-forced R4 rows | KILLED |
| M-b | the decision drops `&& BOUND_CAP == 0` | R3 | KILLED |
| M-c | the long-word cap assigns `BOUND_SOFT` directly instead of calling `cap_bound` | R3, census | KILLED |
| M-d | the `deny_deadline` test moves outside the `BEST_RANK == 0` arm | R2-ask | KILLED |
| M-e | seam validation replaced by `(( v < 6 ))` arithmetic on the raw value | R4 (`abc`, `-1`, `0x0`, `' 0'` (a leading space), `05`), R4-inject (the payload ran) | KILLED |
| M-f | the seam assigns without the `< DEADLINE_S` clamp | R4-lower-only | KILLED |
| M-g | the `record_trip` term dropped from the per-record read check | R2-reorder (R2 alone stays green); also census and the landing checks of the rows that use that anchor | KILLED |
| M-h | `deny_deadline` emits `ask` | R1, R1b, R1-text, R2-reorder, R2-zero, the 9 R4 rows, R4-five, the 9 `deadline_row` rows, `slow-none`, `slow-rec-empty`, the alarm row | KILLED |
| M-i | the `ask_parse` alarm arm removed | the lexer seam alarm rows (3 checks) | KILLED |
| M-k | `hook_run` no longer strips the seam variables (suite mutant) | R5-strip | KILLED |
| M-l | the read-time extension clamp removed | R7 | KILLED |
| M-m | `ask_bound` gets `$BOUND_WHY` instead of `${CAP_WHY:-$BOUND_WHY}` | R3 | KILLED |
| M-n | `checked_emit` always calls `emit_fixed` (the run-time body check removed) | R6 (output malformed) | KILLED |
| M-c2 | `cap_bound` also clears `BOUND_CLOCK` | census only (its line changed); no behavioural row can red it | equivalent (behaviourally equivalent: `BOUND_CAP=1` alone blocks the deny; the census catch is textual) |

16 mutants: 15 killed by their designed rows, 1 behaviourally equivalent (M-c2, red only through the census's line-content check).
No survivor. Each mutant was applied in place to the worktree file from a pristine copy, landing-checked (the file differs from
the pristine copy, the anchor occurred exactly once, `bash -n` passes), run in reduced `DCG_ROWS` mode on its designed rows, then
restored from the pristine copy and compared byte for byte (`filecmp`, all restored); `git diff HEAD -- plugins/` was empty after.

## Fix-round-1 re-run (2026-12-07, CTO ruling "Fix round 1 F7")

This run used a scratch copy of the hook selected with `GUARD_HOOK`; the live hook was never mutated. Each run was narrowed with `DCG_ROWS`, run under `nice -n 19` with a 900 s timeout, at host load 38 at the start and 81-86 at the end.

| Run | Mutation | Result |
|---|---|---|
| control | none | green: 135 of 135 checks, including the six R8 path-walk rows |
| M-a | `clock_tripped` stops setting BOUND_CLOCK | KILLED, 25 checks red. The `deadline_row lexer-empty` row now goes red as well, because its condition also reads BOUND_CLOCK. |
| M-b | `cap_bound` stops setting BOUND_CAP | KILLED: R3 and the census went red. The run then hit the 900 s timeout under load. |
| M-h | the bound-deadline emit becomes `ask` | At load 80+: inconclusive (no row completed within 900 s). Re-run at load about 20: KILLED, 41 checks red (every deadline_row, R1, R1b, R1-text, R2-reorder, R2-zero, R4, the census). |
| M-o (the F4 mutant, called M-n in the ruling; M-n was already taken) | `phys_walk` drops the literal fallback for a failed walk | At load 80+: inconclusive. Re-run at load about 20: KILLED. R8-walk-home-parent and R8-walk-other went red with `got=none`, which is the original allow reproduced. |

The re-run on 2026-12-07 at load about 20 gave a green control (135 of 135), killed M-h and killed M-o, and the live hook was untouched. The F7 ruling is discharged.
