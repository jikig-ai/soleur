# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-23-fix-fr-s2-probe-codeload-token-302-classification-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14599-fr-s2-codeload-classification-20261223T150005Z

run_health_dir: .soleur/runs/feat-one-shot-14599-fr-s2-codeload-classification-20261223T150005Z

### Errors
None blocking. Not measured: the Location GitHub gives an App installation token (an unexpected shape reads inconclusive).

### Decisions
- Follow only a single Location equal to the codeload archive URL for that repo and SHA, once, without the credential, URL on stdin (T1, T4)
- 200 with 1f8b is success, 404 is deny, everything else inconclusive with no new retry (T2)
- http= stays the API code; follow= and grant= are new fields (T3)
- grant=none means codeload cannot show a token delta on the public pair (T5)

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:engineering:cto

## Operator Constraints

- constraint: On a token 302, follow Location once WITHOUT the Authorization header and classify on the final response. Never log the Location, keep the leg-scratch wipe.
- constraint: Failing tests first.
- constraint: Post ONE new 13946 comment. Close 14599 only if the codeload controls pass, so the PR body uses Ref, not Closes.
- constraint: The operator approves the environment run.
- constraint: Make slow commands finish sooner, still run every test and check, split slow suites into independent parts run at the same time, without overloading the machine or making results less reliable. Ask before deleting anything not created here.
