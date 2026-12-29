# Session State

run_health_dir: .soleur/runs/feat-one-shot-13062-split-ci-deploy-suite-20261229T212436Z

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-29-fix-split-ci-deploy-test-suite-plan.md
- Status: complete
- cto_spawns=1 (planning phase)

### Errors
None open. The gitleaks hook blocked one commit on a synthesized database URL in a row title; the user part was scrubbed.

### Decisions
- Eight registered suites, rows moved verbatim, ci-deploy.test.sh kept as suite 1 and family index; 892 to 893 rows.
- Exact row count per suite, plus an EXIT trap that fails a part which never reaches the shared footer.
- The 900 s bound entry is removed; no bound rises.
- Infra Validation stays over 300 s after this PR (longest leg is workspaces-boot-unlock, #11679).
- PR 14866 goes first; the infra tables are regenerated on main's version.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto

## Operator Constraints

- constraint: NEVER fix a slow test by raising its timeout or bound.
- constraint: Before arming a PR that edits the shard tables, list other open and queued PRs that edit them and agree an order with their sessions. Never merge the tables by hand.
- constraint: tenant-integration - re-run at most once, in a quiet moment, never raise the timeout.
- constraint: Technical forks go to the CTO agent, not to me. Do not use an admin merge.
- constraint: After each merge, comment the before and after numbers on 11556.
- ci-is-the-gate: This machine is often overloaded - heavy suites run in CI, only light guards run here.
