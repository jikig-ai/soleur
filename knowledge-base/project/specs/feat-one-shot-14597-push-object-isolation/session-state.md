# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-26-fix-push-object-isolation-plan.md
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
