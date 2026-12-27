# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-27-feat-untrusted-content-attachment-read-framing-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-11076-attachment-read-framing-20261227T203919Z
- cto_spawns=0 in the parent run (planning used one CTO batch in two rounds)

### Errors
None blocking. Review panel at deepen was six seats; registry overlap agents were not run; delivery was probed locally on the pinned SDK, not in a hosted session.

### Decisions
- Static note, no scoring; registered under web egress and the classify flag
- KB reads out; inlined document text unchanged; document-text sites handed to #10194
- ADR-287 addendum; Closes #11076 only after the hand-over comments are posted
- Threshold single-user incident, CPO signed off

### Components Invoked
soleur:plan, soleur:deepen-plan, CTO, CPO, simplicity, typescript, security, test-design, learnings-researcher

## Operator Constraints

- constraint: dark or flag-gated, annotate-only, per ADR-287. Do not start #9543 or #10196.
- constraint: no prod apply, workflow dispatch, flag flip or credential change without my typed go, never read secrets, never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: After each merge, post a short dated comment on #9601. No public security claim, and never describe in public text how a check could be got around.
- ci-is-the-gate: CI is the test gate, keep local runs small.
