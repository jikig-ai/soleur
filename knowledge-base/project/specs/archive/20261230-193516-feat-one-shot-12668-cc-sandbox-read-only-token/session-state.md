# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261230-193516-2026-12-30-fix-cc-sandbox-read-only-github-token-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-12668-cc-sandbox-read-only-token-20261230T094225Z

### Errors

None blocking. The typed refusal, Phase 3 part B and Phases 4 and 5 are not prototyped. The cause of one red test in the prototype is unknown.

### Decisions

- Shell token: six read permissions, connected repository only. A wider reply is revoked and the session gets none.
- The user's stored GitHub token no longer reaches either runner. Server git reads with a read token, except push.
- The approved push sends the named branch's commit.
- Offering the push tool to more sessions (row P3) is a separate commit that needs the owner's written acceptance.
- Phase 0 measures the production installations before coding. A gap goes back to the CTO.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, soleur:product:cpo, plan and deepening reviewers

## Operator Constraints

- constraint: the credential broker stays off; do not change its flag or enrolment.
- constraint: Phases 2 to 8 of issue 14893 wait for 12668.
- constraint: technical forks go to the CTO agent and legal text to the CLO agent, not to the owner.
- constraint: the pull request body uses "Closes #12668".
- cto_spawns=2 (T21 to T24, Phase 0 finding; review rulings D1 to D7)
