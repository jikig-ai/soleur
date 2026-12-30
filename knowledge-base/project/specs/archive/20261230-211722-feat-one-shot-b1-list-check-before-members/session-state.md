# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261230-211722-2026-12-30-feat-b1-list-check-before-members-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

### Errors
None blocking. The deepen-plan panel was kept small on purpose (brief: loaded machine, one function).

### Decisions
- 216 is 203's function plus one early "not on the list" return; it must stay STABLE (CTO).
- Proof by scan counters with two controls; the production check is a read-only read, because verify-migrations is skipped (CTO).
- Order for users: 216 live, public texts live, then the flip (CPO).
- Departure from the plan: the brief asks for the part (b) pull request now, as a draft that must not merge before 216 is live; and the brief keeps #13946 and the checklist on #11637 for the requester, so steps that write there are handed over, not done.

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:gdpr-gate; CTO, CPO, data-integrity-guardian, code-simplicity-reviewer

### Measurements before the work phase (local scratch database, Postgres 17.6)
- 203, unlisted workspace with 3 members: 1 scan and 3 rows on workspace_members, 3 scans each on personnel and notices. Draft of 216: 0 on all three.
- 203 against the draft of 216 over 600 inputs that hit all six answers: 0 differences.

## Operator Constraints

- constraint: Do not merge, do not arm auto-merge, and do not change any flag, Flagsmith or Doppler value. FLAG_CREDENTIAL_BROKER stays off everywhere. Do not write to any production database.
- constraint: Use "Ref", never "Closes", for #11637, #13946 and #14436.
- constraint: Do not edit the internal notice (b11), the checklist comment on #11637, or issue #13946; I do that.
- constraint: Avoid the files of PR #14988 where you can and say so where you cannot.
- ci-is-the-gate: leave full suites and tsc to CI
