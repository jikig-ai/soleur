# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-31-docs-broker-switch-steps-agent-texts-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-broker-switch-steps-agent-texts-11637-20261231T201951Z
- cto_spawns=1 (planning; the spawn was resumed for the later rulings)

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
