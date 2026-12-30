# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-feat-iron-proxy-repin-v067-plan.md
- Status: complete
- run_health_dir: .soleur/runs/repin-v067
- Technical-ruling gate: pass, 25 rows, cto_spawns=0 after planning

### Errors

- The holds stand in PR 2's own plan, not in this one (CTO ruling Q8).
- The hold record of this clone was written on PR 1's branch by mistake; it is for the pin move. It is lifted there only on the owner's word.

### Decisions

- PR 1 carries the recipe and everything that runs on today's pin; PR 2 carries the pin and the rows of the new binary.
- Memory is measured first on the new binary. If nothing fits, there is no re-pin.
- No publishing go is asked for before 2027-01-02 06:31 UTC.
- The hook gets a stricter reply check; a chain start gets one narrow second attempt.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, soleur:product:cpo and seven reviewers

## Operator Constraints

- constraint: FLAG CREDENTIAL BROKER stays off everywhere until the owner types a go for that exact step.
- constraint: Ask the owner separately before publishing an image; the owner clicks the approve job.
- constraint: Ask separately before any apply that changes the web hosts, before each measurement of step 6, and before deleting old images.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent, product ones to the CPO agent.
- constraint: Use Ref, not Closes, for 11637, 13946 and 14436 until the switch is proven.
- constraint: Post nothing to the iron-proxy project until the owner has seen the exact text and account.
- constraint: This repository is public. For findings still open in the pin, write counts only, never advisory ids or module names.
- constraint: Keep the checklist on 11637 current after each merge.
