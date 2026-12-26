# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261225-151144-2026-12-25-feat-bind-workflow-approval-to-commit-plan.md
- Status: complete
- cto_spawns=2

run_health_dir: .soleur/runs/feat-one-shot-14595-workflow-approval-commit-sha-20261225T104732Z

### Errors

- None blocking. Only the deepen-plan reviewers relevant to this plan were run. The outside-registry overlap search was not run. plan-sharp-edges.md was read in part.

### Decisions

- The gate reads the commit the name points to (10 s limit) into the server-derived field headSha. Hash version stays 1, no migration.
- The handler reads again just before the start, refuses on a change or no answer, sends the start once, and reads the run's commit back.
- Requests pending from before the release show no Approve button.
- Rulings T1 to T30 (CTO) and L1 to L4 (CLO) are in decision-challenges.md. Three rows wait for the operator.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, soleur:product:cpo

## Merge Hold (peer session)

- 2026-12-25T11:09Z: the "Admin Server/Bastion Epic" session asked for no merges to main, no auto-merge and no dispatch of apply-web-platform-infra, apply-deploy-pipeline-fix or cutover workflows until it says the hold is over (up to about 5 hours; PR 14397, back-out PR 14398, epic 9421). It reports the owner approved this in that session. Coding, pushes and PR checks are fine. Before any merge: confirm the hold is lifted, in addition to the typed go for this PR.

## Operator Constraints

- constraint: One PR at a time through the normal pipeline.
- constraint: 14595 changes what an approval covers, so stop before its merge for my typed go.
- constraint: No prod apply, workflow dispatch, flag flip or credential change without my typed go. Never read secrets. Never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: Never describe in public text how the check could be got around. No public security claim.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent. After each merge, post a short dated comment on 9601.
- constraint: Do not start 9543 or 10196.
- ci-is-the-gate: CI is the test gate, keep local runs small.

## Review Phase

- Panel at 68c7ccf57a: 16 of 16 seats, fixes in c788571b2c. First fix round at 6f1058ba1c: 16 of 16 seats, no P1, one P2 (two seats), fixed.
- Rulings now T1 to T38, L1 to L7, P5. Follow-up issues: 14689, 14690, 14695.
- Verification pass at 20d687d1f8 (one seat): no P1, no P2, six P3, fixed in ba7183257d. Panel of 11 seats over all review fixes at ba7183257d: no P1, no P2. Its wording points are fixed in the commit after it, because AC13 asks that the ADR match the texts.
- QA: the scenarios have no browser or API steps; the nav-states browser gate passed (43 of 43).

## Ship Phase

- Preflight: pass; the environment-isolation check was skipped because it reads the secret store.
- Completeness consult: complete, no P1 or P2; its four open points were checked against the code and need no change.
- CLO counsel review: DISCHARGED on condition C1 (applied, row L8). CMO: no content.
- Open decisions for the operator: issue 14697. The go for the PR is asked in the session.
