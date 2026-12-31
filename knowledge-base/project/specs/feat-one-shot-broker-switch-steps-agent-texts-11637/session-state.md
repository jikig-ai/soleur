# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-31-docs-broker-switch-steps-agent-texts-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-broker-switch-steps-agent-texts-11637-20261231T201951Z
- cto_spawns=2 (planning, resumed for the later rulings; review of the pull request)

### Errors
- A hook (prod-write-defer-operator-ack-script) refused planning commands that contained the flip write line, and read-only searches of flip.sh by review agents. None was retried.
- deepen-plan ran without the Rails, migration, performance, marketing and design reviewers and without outside research: nothing for them to review.
- Not run because they write: the two list functions of migration 202, the flip, a release dispatch.

### Decisions
- See decision-challenges.md. No release after switch-off; the broker counts as on only with both jobs green and both hosts logging mirror 1; an alert for a lost mirror is owed before the final switch.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:gdpr-gate; CTO, CPO, copywriter agents; review panels of the plan.

## Operator Constraints

- constraint: FLAG_CREDENTIAL_BROKER stays off without the typed go of the owner.
- constraint: No go for publishing the image before 2027-01-02 06:31 UTC.
- constraint: PRs 15033 and 15082 wait until the infrastructure pause is over, then soleur:ship for 15033, and the owner is asked for the go on 15082.
- constraint: Do now what the pause does not block, the switch-on and switch-off steps with commands in the runbook, and the agent texts.
- constraint: Make slow commands finish sooner by running independent parts at the same time, and still run every test and check.

## Review ledger (panel at 01cc7aee2b, 14 seats: 0 P1, 13 raw P2, 11 unique; P3 fixed or listed in decision-challenges.md)

| raw finding | canonical defect key | reporting seat(s) |
|---|---|---|
| S1, UI-2 | read-back cannot show a wrong workspace id | code-simplicity-reviewer, user-impact-reviewer |
| UI-1 | first-session test counts another tool's card | user-impact-reviewer |
| DI-1 | listed repository never compared with the connected one | data-integrity-guardian |
| ARCH-1 | daily check undefined without a deploy, blind to a new host | architecture-strategist |
| ARCH-2 | other holders of the deploy lock not checked | architecture-strategist |
| ARCH-3 | failure table without a last row or a time limit | architecture-strategist |
| AN-1 | Soleur's own refusal reads as GitHub's | agent-native-reviewer |
| AN-2 | no command shows whether `migrate` started | agent-native-reviewer |
| CQ-1 | step 1 stops after an earlier switch-off | code-quality-analyst |
| PR-1 | support text says every workspace is affected | pattern-recognition-specialist |
| TD-1 | value for the notice hook not tested in the false direction | test-design-reviewer |
| GH-1 | change of "New pin" without date | git-history-analyzer (P3 on reading) |
| GH-2 | sentence dropped from `pending` | git-history-analyzer (not true: the sentence is there) |

structural-cause roll-up: S1, UI-1, UI-2, DI-1, ARCH-1, CQ-1 are one gap, a check in the runbook that cannot fail or cannot tell its cases apart; each
check of the two sections was read again for that after the fixes.

## After the panel

- Fix round 1 at c4d0d70bcc: 12 seats, 0 P1, 0 P2; its P3s are fixed in 9e07d3d642. One verification seat at 7524cc979a: 0 P1, 0 P2, 1 P3.
- Open, recorded on #11637: V-1, "then try a later `L0`" in the ground rules of the runbook holds for step 1 only. Not edited here, because an edit after
  the verification pass would need the full panel again (`fix-round-cap: escalate escalations=0 cap=2`).
- QA: the test scenarios are prose without browser or API steps; skipped. Learning: 2027-01-01-a-runbook-check-that-prints-the-good-line-when-the-thing-is-wrong.md
