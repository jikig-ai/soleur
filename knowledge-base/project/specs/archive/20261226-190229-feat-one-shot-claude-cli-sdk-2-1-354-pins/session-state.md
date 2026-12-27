# Session State

run_health_dir: .soleur/runs/feat-one-shot-claude-cli-sdk-2-1-354-pins-20261223T101153Z

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-23-feat-claude-cli-sdk-2-1-354-pins-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-claude-cli-sdk-2-1-354-pins-20261223T101153Z

### Errors
None blocking. deepen-plan ran three targeted checks instead of the full agent set.

### Decisions
- Task 1b.1 first, then the stub commit, then groups B to F on the old pins, then one pin commit.
- Fixed test wrapper instead of a dispatcher (J1). Deploy gate ships disarmed until the soak ends (H1).
- Rollback reverts the whole squash commit (J6). One PR, not two (J7).
- cto_spawns=2

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto

## Operator Constraints

- constraint: Ref 14551, do not close it, PR 2 follows. Model ids stay on 5.5 in this PR.
- constraint: Release-age floor waived once on 2026-12-23 for claude-code 2.1.354 and claude-agent-sdk 0.3.354 and their platform packages, lockfile regeneration only.
- constraint: Task 1b.1 settings precedence blocks shipping. Finished 2026-12-24.

## Review Phase

Panel on `938d16e38` (`PANEL_SHA`), tier `single-user incident`: 14 of 15 seats returned. `security-sentinel` did not run; that gap is open and goes to the owner before the merge.

dedup: 47 raw → 38 unique

| Raw finding | Canonical defect | Reporting seats | Fix |
|---|---|---|---|
| TS-1, TS-2, PERF-1 | hook code reads agent-written input without a bound | typescript-reviewer, performance-oracle | round 1 |
| DIG-1, T4 | `adopt` leaves commits on the placeholder branch | data-integrity-guardian, test-design-reviewer | round 1 |
| CQ1, AS-2 | worktree verbs know one parent directory only | code-quality-analyst, architecture-strategist | round 1 |
| CQ2, CQ4 | `cleanup-merged` on worktrees that EnterWorktree owns | code-quality-analyst | round 1 |
| CQ3, DIG-2 | the hand-over reuses a branch or worktree without saying so | code-quality-analyst, data-integrity-guardian | round 1 |
| UI-1 | the hand-over changes the tracked `.gitignore` | user-impact-reviewer | round 1 |
| ANR-1, ANR-2, ANR-4, AS-3, UI-5 | printed steps and skill texts fail inside a worktree or name the old directory | agent-native-reviewer, architecture-strategist, user-impact-reviewer | round 1 |
| ANR-3 | exit 75 on other harnesses tells the agent to stop | agent-native-reviewer | round 1 |
| AS-1 | the suite pins the disarmed gate value | architecture-strategist | round 1 |
| T1, T2, T3, T5, T6 | tests that pass without the property | test-design-reviewer | round 1 |
| SE-1 to SE-4 | census and lockstep guards narrower than their claim | structural-enumeration | round 1 |
| PR1, ANR-6 | connect-repo text still promises minutes | pattern-recognition-specialist, agent-native-reviewer | round 1 |
| PR2, CQ5, PR3, PR4, PR6, PR7, S6, SAST-1 | stale comments, headers, defaults and dates | pattern-recognition-specialist, code-quality-analyst, code-simplicity-reviewer, semgrep-sast | round 1 |
| GHA-1, CQ6 | the propagation probe reports a harness fault as a verdict | git-history-analyzer, code-quality-analyst | round 1 |
| UI-2, UI-3 | missing impact lines and resume evidence | user-impact-reviewer | round 1 |

Class ledger (pin and wiring tests):

- T1: class=several readers round=1 class-fix=landed run-time-binding=yes — the hook refuses a foreign admin directory; the row drives the hook
- T2: class=gate text round=1 class-fix=landed run-time-binding=n/a
- T3: class=sibling shapes round=1 class-fix=landed run-time-binding=yes — the replay runs the recorded calls in a real sandbox
- T4: class=sibling shapes round=1 class-fix=landed run-time-binding=yes — `adopt` itself refuses or moves the commits
- AS-1: class=gate text round=1 class-fix=landed run-time-binding=yes — the rows run the deploy script at 0 and at 1
- SE-1, SE-2: class=hand-written lexer round=1 class-fix=landed run-time-binding=no — a test cannot see a file that never runs; the header lists what the census misses
- SE-3: class=sibling shapes round=1 class-fix=landed run-time-binding=n/a
- SE-4: class=widens or narrows round=1 class-fix=landed run-time-binding=yes — `spawnClaudeEval` throws without a model; feeders=claude-eval-single-flight, cron-claude-eval-mcp-flags, cron-claude-eval-substrate, cron-claude-eval-substrate-exit, cron-spawn-isolation, cron-untrusted-preamble

Left as they are: S1 to S5, S7, T7, PR5, PR8, SE-5 to SE-9, DIG-3, ANR-5, NX-1, NX-2, CQ7. Follow-up: PERF-2, AS-4, UI-6, TS-3.

### Targeted round 1 (`938d16e38..5e72726c1`)

10 of 11 seats returned: P1 1, P2 7, P3 24. `security-sentinel` did not run (same gap as in the panel).

| Raw finding | Canonical defect | Reporting seats | Fix |
|---|---|---|---|
| TS-4 | path resolution in the worktree check has no link limit | typescript-reviewer | round 2 |
| DIG-R1, UI-7 | `adopt` counts a push under another name as safe | data-integrity-guardian, user-impact-reviewer | round 2 |
| DIG-R2 | `adopt` replaces an ignored file | data-integrity-guardian | round 2 |
| ANR2-1 | cleanup inside a worktree tells the session to leave | agent-native-reviewer | round 2 |
| SR-1 to SR-7 | guard names and headers wider than the guard | structural-enumeration | round 2 |
| PR9 to PR12, ANR2-2, ANR2-4, AS-5, AS-6, UI-8 | texts that name one directory, old dates, missing impact lines | pattern-recognition-specialist, agent-native-reviewer, architecture-strategist, user-impact-reviewer | round 2 |
| R1, R2, CQ8 | test limit too close, shared fixture, untested default | test-design-reviewer, code-quality-analyst | round 2 |

Class ledger:

- TS-4: class=several readers round=2 class-fix=landed run-time-binding=yes — all four calls use the bounded form; two rows go red without it
- DIG-R1: class=sibling shapes round=2 class-fix=landed run-time-binding=yes — `adopt` counts against the default branch only, so no push name matters
- SR-1: class=hand-written lexer round=2 class-fix=landed run-time-binding=no — as SE-1; the header names the residual
- R1: class=gate text round=2 class-fix=landed run-time-binding=n/a

Left: DIG-R3, DIG-R4, CQ9, UI-9, UI-10, ANR2-3 (needs no change after ANR2-1), R3, the subshell per worktree in `_load_linked_worktrees`. Follow-up: PR13 joins AS-4.

### Targeted round 2 (`5e72726c1..4f706f381`)

6 of 7 seats returned: P1 1, P2 1, P3 14. `security-sentinel` did not run (same gap).

| Raw finding | Canonical defect | Reporting seats | Fix |
|---|---|---|---|
| TS-4 | the worktree check still resolves paths in user space | typescript-reviewer | fixed in `d1c3e95113`: uses `server/kernel-realpath.mjs`, which PR #14726 brought to main |
| ANR3-1 | compound could remove the worktree the session is in | agent-native-reviewer | fixed |
| DIG-S1 to DIG-S3, AS-10 | `adopt` took the placeholder's starting point for the user's commits | data-integrity-guardian, architecture-strategist | fixed, three cases |
| R2, R2-1 to R2-3, AS-7 to AS-9, ANR3-2 | shared fixture, wordings, one date | test-design-reviewer, structural-enumeration, architecture-strategist, agent-native-reviewer | fixed |

Left: ANR3-3.

### Escalated panel (fix commits since `938d16e38`, head `d1c3e95113`)

9 of 11 seats returned: P1 0, P2 2, P3 14. `security-sentinel` did not run (same gap) and `typescript-reviewer` did not finish.

| Raw finding | Canonical defect | Reporting seats | Fix |
|---|---|---|---|
| AS-11, ANR4-2, PR14, CQ12, C1 | the remedy for a missing main checkout was wrong for `adopt`, `env` and verbs that still run | architecture-strategist, agent-native-reviewer, pattern-recognition-specialist, code-quality-analyst, test-design-reviewer | fixed for every verb, with rows |
| DIG-T1 | a second `adopt` replaced the only backup of an edited environment file | data-integrity-guardian | fixed: a backup is never replaced by something else |
| DIG-T2, AS-12, UI-11 | `adopt` took the oldest reflog entry for the starting point without reading it | data-integrity-guardian, architecture-strategist, user-impact-reviewer | fixed: only an entry that says so counts |
| CQ11, ANR4-1 | compound's exception hung on an exit code the session may not have seen | code-quality-analyst, agent-native-reviewer | fixed: hangs on `EnterWorktree` |
| PR15 | the printed `git switch` could replace an ignored file | pattern-recognition-specialist | fixed |
| AS-14, CQ10, PR16 | ADR-353 and this ledger were behind | architecture-strategist, code-quality-analyst, pattern-recognition-specialist | fixed |

- DIG-T1: class=sibling shapes round=3 class-fix=landed run-time-binding=yes — the row runs `adopt` five times with changing files
- AS-11: class=gate text round=3 class-fix=landed run-time-binding=n/a

Left: AS-13 (a count in a message), K1 (the name census in `kernel-realpath.test.ts` covers it), PERF-2 (follow-up).

### Security read by the CTO agent (head `bf1aa4e605`, confirmed at `7372a2f087`)

The two seats that are missing above did not run again. The owner accepted a read by `soleur:engineering:cto` of the worktree check, the binary's checksum and the lockfiles in their place. It read and ran nothing. Verdict: merge, after three findings were fixed.

| Finding | Fix |
|---|---|
| CTO-1 (P1): the worktree check resolved paths, and the tool got the text | fixed: exact text, nothing is resolved |
| CTO-2 (P2): a name skipped the check, also in another repository | fixed: names follow the same rule, and only from the workspace root |
| CTO-3 (P3): the common directory was not compared | fixed |

- CTO-1: class=several readers round=4 class-fix=landed run-time-binding=yes — the rows run the check on worktrees that git made; the real CLI runs in `worktree-enter-sandbox.test.ts`

Accepted limit: a change between the check and the tool's own use is not seen (ADR-099 addendum).

### Second escalated panel (fix commits since `d1c3e95113`, head `b52ba2e8a7`)

9 of 11 seats returned: P1 0, P2 4, P3 the rest. The same two seats are missing; the CTO read above stands in for them.

| Raw finding | Canonical defect | Reporting seats | Fix |
|---|---|---|---|
| DIG-U1 | `copy_env_files` replaced the user's file although its backup had failed (already on main) | data-integrity-guardian | fixed: a failed copy stops it |
| PERF-4, CQ13, DIG-U2 | git did not ignore the backups | performance-oracle, code-quality-analyst, data-integrity-guardian | fixed: `info/exclude` |
| ANR5-1, AS-15, PR17, UI-12, UI-13 | the script and the refusal sent the agent in a circle for a worktree that cannot be entered | agent-native-reviewer, architecture-strategist, pattern-recognition-specialist, user-impact-reviewer | fixed: both name a way out |
| R1 | the setup of `worktree-tools.test.ts` failed at random | test-design-reviewer | fixed: the symlinks come last |
| ANR5-2, ANR5-3, CQ16 | two refusals did not name the right next step | agent-native-reviewer, code-quality-analyst | fixed |
| AS-16, PR18, CQ17 | ADR-099 and a comment were too broad | architecture-strategist, pattern-recognition-specialist, code-quality-analyst | fixed |
| R2, R3 | conditions without a row | test-design-reviewer | fixed for the three that were worth a row |

- DIG-U1: class=sibling shapes round=5 class-fix=landed run-time-binding=yes — the row runs `adopt` with a `cp` that fails for backups

Left, all P3: PERF-3, CQ14, CQ15, UI-14, R4, PERF-2 (follow-up).

### Verification seat after the cap (head `032f3238e4`)

One seat, P1 0, P2 0, P3 4, by reading. Left:

- V-1: the note names `HEAD` for a detached worktree.
- V-2: an ignored backup no longer keeps a merged worktree from being cleaned up. The edited `.env` beside it never did.
- V-3: `adopt` finishes without the environment file when a copy fails. That is on purpose: the file can be masked in a sandbox, and the user's version stays.
- V-4: the check on the second copy has no row of its own.
