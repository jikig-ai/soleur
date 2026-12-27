# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261226-215250-2026-12-26-fix-push-object-isolation-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

run_health_dir: .soleur/runs/feat-one-shot-14597-push-object-isolation-20261226T090333Z

cto_spawns=2 (main context, review of PR #14725: T39 to T59, then T60 to T71 on fix round 1; none is left; the planning subagent made its own)

### Errors
- The run started from the belief that the approval-queue flag is off in production; the repository records it as on (ADR-309, addendum 2026-11-09). Production was not queried.
- The memory measurement timed out in the product image; it is Phase 0 of the plan.
- deepen-plan ran a chosen set of agents, not all; no separate performance or data review.

### Decisions
- Private complete copy, import by content hash, completeness check, then the push (T1 to T4).
- End events end an approved push that has not started (T20, T31).
- The merge changes a live path and starts apply-deploy-pipeline-fix.yml: hard stop before the merge.
- Overlap: #14726 edits git-isolated-push-dir.ts, workspace-head.ts and the battery for another purpose; merge main again after it lands.

### Components Invoked
- soleur:plan, soleur:deepen-plan, CTO, CLO, CPO and review agents

## Operator Constraints

- constraint: No prod apply, workflow dispatch, flag flip or credential change without the operator typed go. Ask for a one-line go command.
- constraint: Never read secrets. Never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: CI is the test gate. Keep local runs small.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent.
- constraint: After each merge, post a short dated comment on issue 9601.
- constraint: No public security claim, and never describe in public text how a check could be got around.
- constraint: Main checkout is behind and has files that are not ours. Use the worktree copies of the plugin scripts.
- ci-is-the-gate: CI is the test gate. keep local runs small.

## Review findings ledger (PR #14725)

Panel at `a34941b71d` (17 seats): fixed in `a57ce22685` and `f975c1617c`, rulings T39 to T59 and L5 to L7; the rest is in #14749, #14750 and #14751.

Fix round 1 on `f975c1617c` (14 seats): 0 P1, 2 P2, the rest P3. dedup: 51 raw → 18 unique. Fixed in `c5daa54224` (code, tests, battery) and `ed32c3ad56` (records), except the last row.

| raw finding | canonical defect key | reporting seat(s) | fix commit |
|---|---|---|---|
| OBS-8, PERF-10, CQ-11, TS-4, SEC-3 | removal child keeps only an exit code, the cause is lost | observability-coverage-reviewer, performance-oracle, code-quality-analyst, typescript-reviewer, security-sentinel | `c5daa54224` |
| FR1-S4, PERF-9 | the end and the time limit of the removal child | general-purpose (structural), performance-oracle | `c5daa54224` |
| ARCH-6, PERF-11, DI-5, TD-14, SIMP-16, FR1-S2, SEC-2 | ruled properties of the removal without a red test | architecture-strategist, performance-oracle, data-integrity-guardian, test-design-reviewer, code-simplicity-reviewer, general-purpose (structural), security-sentinel | `c5daa54224` |
| TD-12, TD-13 | a test that proves less than its title | test-design-reviewer | `c5daa54224` |
| OBS-12, SEC-4 | a launcher failure reads as a missing commit | observability-coverage-reviewer, security-sentinel | `c5daa54224` |
| AN-9, SEC-6 | two instructions in one answer | agent-native-reviewer, security-sentinel | `c5daa54224` |
| AN-11, AN-12, SEC-5, UI-7 | one cause named for a GitHub refusal that has several | agent-native-reviewer, security-sentinel, user-impact-reviewer | `c5daa54224` |
| UI-6 | advice that this conversation cannot follow | user-impact-reviewer | `c5daa54224` |
| AN-10 | text for a failed import | agent-native-reviewer | `c5daa54224` |
| DI-4 | the remedy does not work in a partial clone | data-integrity-guardian | `c5daa54224` |
| TS-5 | text choices without an exhaustive type | typescript-reviewer | `c5daa54224` |
| FR1-S1, SIMP-19 | the caller census stops at its own module, and reads each file twice | general-purpose (structural), code-simplicity-reviewer | `c5daa54224` |
| SIMP-14, SIMP-15 | two ways to one result, a copied type | code-simplicity-reviewer | `c5daa54224` |
| SIMP-17, FR1-S5, ARCH-7, CQ-12 | comments that say more than the code | code-simplicity-reviewer, general-purpose (structural), architecture-strategist, code-quality-analyst | `c5daa54224`, `ed32c3ad56` |
| ARCH-5, CQ-9, CQ-10, DI-6, PERF-12, OBS-9, OBS-10, OBS-11, AN-13, UI-8 | records behind the code | architecture-strategist, code-quality-analyst, data-integrity-guardian, performance-oracle, observability-coverage-reviewer, agent-native-reviewer, user-impact-reviewer | `ed32c3ad56` |
| LEG-1, LEG-3 | the register leaves out a failed removal and states an unmeasured time | legal-compliance-auditor | `ed32c3ad56` |
| LEG-2, FR1-S3 | the residual of #14749 names one cause of three | legal-compliance-auditor, general-purpose (structural) | `ed32c3ad56` |
| SIMP-18 | the copy hands out its totals twice | code-simplicity-reviewer | not taken (T71) |

Class ledger: `class=sibling shapes round=1 class-fix=landed run-time-binding=yes - the removal tests run the real child process, and the joined answers come from the real tool` (first two rows and row 3). `class=several readers round=1 class-fix=landed run-time-binding=n/a` (texts: one table test over every reason).

Fix round 2 on `f66ffb45f5` (14 seats): 0 P1, 1 P2, the rest P3. dedup: 34 raw → 18 unique. Fixed in `f32be63f1e` (code, tests) and `ace06bc189` (records), except the last row.

| raw finding | canonical defect key | reporting seat(s) | fix commit |
|---|---|---|---|
| DI-7 | the remedy for missing content can undo upstream work | data-integrity-guardian | `f32be63f1e`, `ace06bc189` |
| AN-15 | the remedy says nothing about a fetch that fails | agent-native-reviewer | `f32be63f1e` |
| SEC-7, TS-6, OBS-13, CQ-13, ARCH-8 | a launcher that ends with 126, 127 or `spawn` | security-sentinel, typescript-reviewer, observability-coverage-reviewer, code-quality-analyst, architecture-strategist | `f32be63f1e`, `ace06bc189` |
| SEC-8 | one removal error holds the path | security-sentinel | `f32be63f1e` |
| AN-14, FR2-S3, ARCH-9, UI-10 | two instructions in one answer: over half of a limit, refused input | agent-native-reviewer, general-purpose (structural), architecture-strategist, user-impact-reviewer | `f32be63f1e`, `ace06bc189` (refused input: pinned and recorded, texts unchanged) |
| FR2-S1 | the exports of `push-branch.ts` are not a closed list | general-purpose (structural) | `f32be63f1e` |
| FR2-S2 | the seal is counted by one spelling | general-purpose (structural) | `f32be63f1e` |
| FR2-S4 | the last look of a removal has no limit | general-purpose (structural) | `f32be63f1e` |
| FR2-S5 | a removal that ended well read as a timeout; the cap without a test | general-purpose (structural) | `f32be63f1e` |
| CQ-15 | one word for two children | code-quality-analyst | `f32be63f1e` |
| CQ-16, ARCH-10 | the advice after a changed repository stands twice | code-quality-analyst, architecture-strategist | `f32be63f1e`, `ace06bc189` |
| TD-15, TD-17 | shutdown and removal properties without a red test | test-design-reviewer | `f32be63f1e` |
| TD-16 | contradictions found by known phrases only | test-design-reviewer | `f32be63f1e` |
| OBS-14, CQ-14, ARCH-11, DI-8 | the ADR says that every failed removal is reported | observability-coverage-reviewer, code-quality-analyst, architecture-strategist, data-integrity-guardian | `ace06bc189` (record corrected; a failure at shutdown stays unreported, T50) |
| PERF-13, ARCH-12 | the bounds leave out the removal | performance-oracle, architecture-strategist | `f32be63f1e`, `ace06bc189` |
| UI-9 | ways to spend an approval that the plan does not name | user-impact-reviewer | `ace06bc189` |
| LEG-4, LEG-5, LEG-6 | the register leaves out a failed cleanup, a server that is down, a removal cut off | legal-compliance-auditor | `ace06bc189`, issue #14749 |
| SIMP-20, SIMP-21 | one mechanism instead of two | code-simplicity-reviewer | not taken: T66 rules the limit and the signal; the second catch keeps the second read of the connection for a check that rejects |

Class ledger: `class=two instructions in one answer round=2 class-fix=landed run-time-binding=yes - the text and its flag come from one function, and the table drives the real tool`. `class=a remedy that was not followed word for word round=2 class-fix=landed run-time-binding=yes - three tests on real git run the steps of the text`. `class=records behind the code round=2 class-fix=not run-time-binding=n/a`.

Verification pass on `99ea7a93f2` (1 seat): 0 P1, 1 P2, 2 P3, all fixed in `753ea461b3`. `fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`, so an escalated panel follows.

| raw finding | canonical defect key | reporting seat(s) | fix commit |
|---|---|---|---|
| VER-1 | the remedy names the commit before the fetch, and git can refuse it | code-quality-analyst (verifier) | `753ea461b3` |
| VER-2 | a test for the end of a wait passes by the time limit | code-quality-analyst (verifier) | `753ea461b3` |
| VER-3 | the ADR excludes too much from the reports | code-quality-analyst (verifier) | `753ea461b3` |

Correction: in round 2 the three tests ran the steps in another order than the text; since `753ea461b3` the order is the same. Class ledger: `class=a remedy that was not followed word for word round=3 class-fix=landed run-time-binding=yes - one test shows the refused commit, then the steps in the order of the text`.

Escalated panel on `12194697a4` (16 of 16 seats, range `a34941b71d..12194697a4`): 0 P1, 1 P2 (reported by three seats), the rest P3. Before the fixes: `fix-round-cap: escalate escalations=1 cap=2 source=tally shas=57c8091ab8 post_cap=0`, so a second escalated panel follows.

| raw finding | canonical defect key | reporting seat(s) | fix commit |
|---|---|---|---|
| AN-16, DI-9, UI-11 (P2) | the remedy names the wrong branch when the pushed branch is already on GitHub | agent-native-reviewer, data-integrity-guardian, user-impact-reviewer | `9cc242221f` |
| AN-17, DI-10, DI-11, UI-12 | the remedy: open edits, a stopped rebase, an edit made only in a merge, a new conversation that repairs nothing | agent-native-reviewer, data-integrity-guardian, user-impact-reviewer | `9cc242221f` |
| CQ-17 | a launcher that fails reads as missing content in the completeness check | code-quality-analyst | `9cc242221f` |
| CQ-18 | a push child killed by a signal has no cause | code-quality-analyst | `9cc242221f` |
| TD-18 to TD-22 | five properties without a red test; the remedy text compared in parts | test-design-reviewer | `9cc242221f` |
| ESC-S1 | `push-branch.ts` is not in the check for a removal in the server process | general-purpose (structural) | `9cc242221f` |
| GH-P3-2 | the "too early" commit may fail for any cause | git-history-analyzer | `9cc242221f` |
| SIMP-23, SIMP-24 (the sentence) | a constant behind a call; a wrong sentence about the time limit | code-simplicity-reviewer | `9cc242221f` |
| OBS-15, OBS-16, ARCH-13, ARCH-14, ARCH-15, PERF-14 | seven sentences of the records | observability-coverage-reviewer, architecture-strategist, performance-oracle | `e242ba813f` |
| GH-P3-3 | `a57ce22685` changed a tool label, the name pattern of set-aside runs and one export without saying so | git-history-analyzer | recorded here |
| GH-P3-1 | four texts say no rule about another approval | git-history-analyzer | not taken: "Trying again will not help. Tell the user to contact support." is their one instruction (T63), and a second sentence would contradict it |
| SIMP-22 | the flag beside the text, not in its row | code-simplicity-reviewer | not taken: the table test already fails when the two differ |
| SIMP-24 | drop the last look of a removal | code-simplicity-reviewer | not taken: T64 rules it |

Each new test was seen to fail with its property removed. Class ledger: `class=a remedy that was not followed word for word round=4 class-fix=landed run-time-binding=yes - the text is compared whole, and four tests on real git run its steps, one of them for a branch that is already on GitHub`.

Second escalated panel on `e242ba813f` (16 of 16 seats, range `a34941b71d..e242ba813f`): 1 P1, 0 P2, the rest P3. Then: `fix-round-cap: capped escalations=2 cap=2 source=tally shas=dd38c6c443,57c8091ab8 post_cap=0`, so the fix of the P1 gets one verification seat, and the P3 that it does not close are filed.

| raw finding | canonical defect key | reporting seat(s) | fix commit |
|---|---|---|---|
| DI-12 (P1) | the remedy removes the last copy of content that GitHub never had | data-integrity-guardian | `f90b1fcf25` |
| DI-13, DI-14, UI-13, UI-14, AN-18, AN-19, SIMP-25, ESC2-S2 | the remedy moves commits: needless rewrites, open edits in conflict, `--abort`, a fetch that repairs nothing | data-integrity-guardian, user-impact-reviewer, agent-native-reviewer, code-simplicity-reviewer, general-purpose (structural) | `f90b1fcf25` (no commit is moved any more, and `git fsck` checks the fetch) |
| TD-23, CQ-21, SIMP-26, GH2-3 | the text is compared as a part of the message; comments claim too much | test-design-reviewer, code-quality-analyst, code-simplicity-reviewer, git-history-analyzer | `f90b1fcf25` |
| ARCH-16, PERF-15, CQ-19 | ADR (f): "more than two" should be "more than three" | architecture-strategist, performance-oracle, code-quality-analyst | #14751 |
| ARCH-17, GH2-2 | a started push at a shutdown: a comment, the plan and one ADR sentence | architecture-strategist, git-history-analyzer | #14751 |
| CQ-20, OBS-17, ESC2-S3 | ADR (h): `setup_failed` for a launcher holds for the two checks only | code-quality-analyst, observability-coverage-reviewer, general-purpose (structural) | #14751 |
| GH2-1, ESC2-S1 | exit 1 of a launcher in the completeness check | git-history-analyzer, general-purpose (structural) | #14751 |

Class ledger: `class=a remedy that was not followed word for word round=5 class-fix=landed run-time-binding=yes - the text no longer changes the workspace: after a fetch that repairs the store the approved commit is complete, and six tests on real git run the two commands`.

Verification of the P1 fix on `eea22343ed` (one seat, data-integrity-guardian, fresh context): 0 P1, 0 P2, 3 P3. DI-12 is closed: in 90 damage cases no file, index, HEAD or ref changed, and in all 27 cases where both commands succeeded the approved commit was pushed unchanged. Then: `fix-round-cap: capped escalations=2 cap=2 source=tally shas=dd38c6c443,57c8091ab8 post_cap=1`; no P1 is left, so the review stops here.

| raw finding | canonical defect key | reporting seat(s) | fix commit |
|---|---|---|---|
| CV-1, CV-2 | `git fsck` checks the whole repository, not the approved commit: rare needless stops, and rare cases that cost one more approval | data-integrity-guardian | #14751 |
| CV-3 | the fetch can start git's own cleanup of old unreachable objects | data-integrity-guardian | #14751 |
| lead | ADR (e) still described the former remedy | lead | this commit |

## Ship phase (2026-12-26)

- Preflight: every check passed or was skipped. Check 4 was skipped because this run reads no secrets.
- Completeness check (advisor tier): no P1 or P2. Its question about the workspace id was checked in the code: path and id come from the same lower-cased id. A repository that is repacked during the copy can count twice against a limit (P3): #14751.
- CLO agent: DISCHARGED, one sentence of the register corrected, audit `knowledge-base/legal/audits/2026-12-counsel-review-14597.md`. The events of a failed removal were added to #14740.
- CMO agent: `disposition=skip`. No vendor cost, no incident, no soak.
- AC17 stays open until the full CI run after ready; AC23 and AC24 are for after the merge.
- Local test battery: only the infra shard; the rest is owed to CI (`ci-is-the-gate`).
