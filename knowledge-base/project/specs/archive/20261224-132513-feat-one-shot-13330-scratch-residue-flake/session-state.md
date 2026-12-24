# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-24-fix-scratch-residue-watchdog-trap-flake-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-13330-scratch-residue-flake-20261224T083528Z
- cto_spawns=2 (planning: five rulings, then one confirmation; ship: the red bun leaf)

### Errors
- The first-round leak counter used the broken `[ ]` form and read too low; the plan's table counts by directory survival.
- The full research and reviewer fan-out of plan and deepen-plan was not run; one CTO ruling and one test-design review were used.

### Decisions
- Fix: `bounded_wait` polls instead of forking a watchdog; `cleanup` starts with a `[[ "$BASHPID" == "$$" ]]` guard.
- Rows H5a to H5d; `FULL_CASES` becomes 236.
- Evidence: a temporary workflow on a throwaway branch; the old-against-new stress job is the gate, 50 suite runs support it.
- Two sibling suites are fixed here by changing the watchdog kill from TERM to KILL.
- The issue comments of 2026-12-14 and 2026-12-18 are out of scope.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:engineering:review:test-design-reviewer

## Operator Constraints

- constraint: never git stash in worktrees
- constraint: never pkill with the full command line flag
- constraint: leave the main checkout's .mcp.json untouched
- constraint: run the prepush secret scan (Bash timeout 400000, continue only on 0/43) before every push
- constraint: issues need the meta/machinery label plus User-Impact:/Fix-Size:/Mandated-By: lines, with bodies under .soleur/runs/<run>/
- constraint: dispatch workflows one at a time, each watched with Monitor
- constraint: after it merges, retry #14252 from branch feat-one-shot-14252-pr-b-test-jobs-2; merge main first, then re-measure both arms; do not reuse the old numbers or adopt W=2 prices

## Work Phase
- Status: complete. PR #14627 (draft).
- Affected gate: rc 6, budget-deferred (queued behind another session, then hit the 2400 s budget with no red recorded). This is not a pass: CI's `test` check is the authoritative gate. It killed four suites, and all four pass on their own: `argv-bearer-sweep` (831), `pre-push-ratchet-lane` (385), `worktree-manager-bare-in-dotgit-layout.test.sh` and `fix-round-cap.test.sh`. It never measured another 75 suites.
- Runner evidence: suite 50/50 (run 51552313798). Stress, pooled over runs 51552313798 and 51555129085: old 283 lost of 179,305 calls; new 0 of 6,980 (about 11 expected at the old rate). The first stress run alone was inconclusive.
- The probe branch is deleted, local and remote.

## Review Phase

- Panel: 9 of 9 seats at `ed49d3c81b`, class code, tier none (plan). No P1. Raw findings 35; GH-2 confirmed the new text and needs no action.
- Dissent from a CTO ruling: none.

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| CQ-2, ARCH-1, CS-2 | overstated comment: watchdog "always" signalled early | code-quality-analyst, architecture-strategist, code-simplicity-reviewer | fixed |
| CQ-3, ARCH-4, CS-3, F4 | older comments contradict `kill -0` behaviour | code-quality-analyst, architecture-strategist, code-simplicity-reviewer, pattern-recognition-specialist | fixed |
| CQ-7, ARCH-3, F3 | T14 prints a "Killed" line | code-quality-analyst, architecture-strategist, pattern-recognition-specialist | fixed |
| CQ-9, ARCH-2, TD-2 | "starts nothing that inherits the trap" too wide; timeout path unchecked | code-quality-analyst, architecture-strategist, test-design-reviewer | fixed |
| CQ-1 | session record undercounts what the gate killed | code-quality-analyst | fixed |
| CQ-4, CQ-11 | PR body: closing branch and scope of the stress result | code-quality-analyst | fixed |
| CQ-5, CQ-6, CQ-10, TD-7 | stale or loose plan and task lines | code-quality-analyst, test-design-reviewer | fixed |
| CQ-8 | sibling comments name only the EXIT trap | code-quality-analyst | fixed |
| GH-1 | 232 against 236 not reconciled | git-history-analyzer | fixed |
| CS-4 | FLOORS header repeats the FULL_CASES comment | code-simplicity-reviewer | fixed |
| TD-1 | bound and exit status not checked | test-design-reviewer | fixed |
| TD-3, CS-1 | canary: no positive control, or not needed | test-design-reviewer, code-simplicity-reviewer | fixed by moving the control into H5c; the helper function stays, because an assignment inside `( )` makes shellcheck flag later uses of BASE |
| TD-4, TD-5 | trap read once; one-sided floor | test-design-reviewer, git-history-analyzer | fixed |
| F1, F2 | three unlisted sites of the same shape | pattern-recognition-specialist | census suite fixed; the runner heartbeat and lane sampler recorded in the plan with reasons, no issue filed |
| F5 | `scratch-root.sh` comment claims owner-only deletion; a forked subshell passes too | pattern-recognition-specialist | comment corrected, code unchanged |
| TD-6 | no row for the sibling KILL edits | test-design-reviewer | not changed: the seat did not ask to reopen the "add none" ruling |
| SEC-1, GH-3 | reaped pids stay in BG_PIDS; orphaned watchdog `sleep` | security-sentinel, git-history-analyzer | the new canary no longer enters the list; the rest predates this PR |

### Fix round 1 (`ed49d3c81b..7c33097c4a`, 7 of 7 seats)

No P1. One P2 and 17 raw P3s; earlier findings closed except the plan leftovers below.

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| FR-1 | PR body: the 50 runs no longer match the tightened suite | code-quality-analyst | fixed in the PR body |
| FR-2, FR1-TD-1, FR-ARCH-1 | H5c prints a "Killed" line on a green run | code-quality-analyst, test-design-reviewer, architecture-strategist | fixed |
| FR1-TD-2, FR1-1 | exact-count message hides real failures | test-design-reviewer, code-simplicity-reviewer | fixed: failures are reported first |
| FR1-3 | why 2.5 s is not said | code-simplicity-reviewer | fixed |
| FR-3, FR-ARCH-2, G2, G3 | plan still counts two siblings, and other leftovers | code-quality-analyst, architecture-strategist, pattern-recognition-specialist | fixed |
| FR-4, FR-5, G1, G4 | ledger count and the F5 row | code-quality-analyst, pattern-recognition-specialist | fixed |
| FR1-2 | H5d and the closing check both read the trap | code-simplicity-reviewer | not changed: they read it at different times, and the seat marked it optional |
| history F1, F2 | two removed comment sentences | git-history-analyzer | not changed: removed on purpose, because the panel found them false or overstated |

### Verification pass (`ed49d3c81b..18e0127359`, 1 of 1 seat)

No P1 or P2. The code findings are closed and no new defect was found. Four P3s:

- V-1: the PR body's "60 of 60" predated the last H5c change. Fixed: 36 of 36 is given for the final form.
- V-2, correction 2026-12-24: plan Phase 4 calls the extra log output "the only difference from the PR's suite". That was true of the suite the 50 runs used. The rows were tightened afterwards and have not had 50 runner runs.
- V-3, correction 2026-12-24: the plan says a guard at the head of the runner's EXIT trap "would work". Nobody tested that; read it as "might fit better".
- V-4: `scripts/test-all-orphan-log-retention.test.sh` failed 2 of 77 once, with load around 34, and passed 77 of 77 alone. Load is the likely cause, not a proven one. This PR is ruled out: the only file of its that the suite loads differs in a comment. That arm sends TERM after 15 s even if its suite never started.

### Documentation commit pass (`d1055fce41..d63506789e`, 2 of 2 seats)

No P1. Two P2s and nine raw P3s, all in the new prose. No code changed after `18e0127359`.

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| ANR-1, DOC-8 | skill bullet gives the owner guard without its limits | agent-native-reviewer, code-quality-analyst | fixed: the three exceptions are named |
| DOC-1 | learning symptom names `<no sandbox>` for all 22 rows | code-quality-analyst | fixed |
| ANR-2, ANR-3 | bullet omits the deadline and `wait`; invites a delay as the fix | agent-native-reviewer | fixed |
| DOC-2, DOC-3, DOC-4, DOC-5 | learning claims wider than the evidence | code-quality-analyst | fixed |
| DOC-6, DOC-7 | plan note, and the V-2 and V-3 sentences | code-quality-analyst | fixed in the plan |

### Escalated panel (`18e0127359..cb73399cc1`, 5 of 5 seats)

No P1 or P2. All earlier findings are closed. Nine raw P3s, all in prose.

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| SEC-1 | bullet does not say the guard needs a cleanup function | security-sentinel | fixed |
| ANR-4 | `bounded_wait()` copied into a `set -e` suite | agent-native-reviewer | fixed; the variant was run on bash 5.3.20 and 5.2.21 |
| PR-1 | KILL can leave the watchdog's `sleep` running | pattern-recognition-specialist | fixed |
| PR-2 | plan wording and file list; older records count two siblings | pattern-recognition-specialist | plan fixed; the older records stay as written: there were two at planning time, and review added the census suite |
| PR-3 | learning has no `category:` | pattern-recognition-specialist | fixed |
| DOC-9 | the number beside "the line is rare" does not support it | code-quality-analyst | fixed |
| history 1 | learning dropped the load figure | git-history-analyzer | fixed |
| history 2, 3 | two commit messages omit part of their diff | git-history-analyzer | not changed: pushed history is not rewritten |

### Second escalated panel (`cb73399cc1..f7d1568be6`, 5 of 5 seats)

No P1 or P2; one P3. All earlier findings are closed.

- ANR-5: in a `set -e` suite, the `kill -KILL` line of a copied `bounded_wait()` could also end the suite if the child exits just before it. Shown only with a stand-in `kill`; it would give a false red, never a false pass. Not changed: this suite does not use `set -e`, and the seat judged it not worth a round.

### Affected gate, second run (on `18e0127359` and the documentation commits made while it ran)

rc 1: it hit the 2400 s budget after recording one failure, so it is not a pass. CI's `test` check is the authoritative gate.

- `scripts/lint-guard-contract-live` failed for a real reason. The review amendment sat between the "Mutation matrix" label and its table, so the lint counted 0 rows. The paragraph now follows the Guard Contract's Anchor; no word in it changed.
- Four suites were killed and all pass alone: `argv-bearer-sweep` and `pre-push-ratchet-lane` (checked after the first run), `pr-fanout-ledger.test.sh` and `r2-p4-fence.test.sh` (checked now).
- 158 suites were never measured.
