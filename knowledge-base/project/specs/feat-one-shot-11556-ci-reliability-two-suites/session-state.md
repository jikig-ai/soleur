# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2027-01-01-fix-ci-reliability-and-two-suites-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-11556-ci-reliability-two-suites-20270101T133950Z
- cto_spawns=1 (one-shot gate; A7a); the planner ran the CTO rulings

### Errors

- Several GitHub network errors during planning, all retried with success.
- One dev query timed out and was replaced by a count over a single run.
- deepen-plan ran the matching review seats only, not the full agent list.

### Decisions

- Five measured causes for 14845; migration 217 restores the main function body and adds two indexes; no timeout raised.
- Comment on PR 9051 goes out before the first push that carries 217.
- 15088 lands as guards with mutation rows; shard tables only through the generator.
- Part B trial is 8 pairs in quiet hours over at most two nights; otherwise the line comes out and Part A ships.
- D1 and D2 (deleting dev test users) wait for the operator.

### Components Invoked

- soleur:plan, soleur:gdpr-gate, soleur:deepen-plan; CTO, CPO and review seats

run_health_dir: .soleur/runs/feat-one-shot-11556-ci-reliability-two-suites-20270101T133950Z

## Operator Constraints

- constraint: Never fix a slow or flaky test by raising a timeout, cap or bound. No extra runners, no spending.
- constraint: Never edit shard tables by hand; use scripts/regenerate-shard-manifest.py.
- constraint: Deleting the leftover dev test users in bulk needs my explicit go: show me the count, the exact filter and a dry run first. Dev project only, never production.
- constraint: This machine is overloaded: heavy suites run in CI, only light guards here.
- ci-is-the-gate: This machine is overloaded: heavy suites run in CI, only light guards here.
- constraint: Technical forks go to the CTO agent. No admin merge. Re-run a flaky tenant-integration check at most once.
- constraint: Open PRs on the same files: 15100, 15091 (drafts), 14987, 7390. Refresh the list and trial-merge before marking ready.
- constraint: Use Closes only for issues that are fully done; otherwise Ref. Ref 11556 and 14345.
- constraint: Do not apply any retro proposal without my approval.
- constraint: If the trial fails or gives no verdict, leave SOLEUR_TEST_JOBS=2 out and ship part A in the same PR. Part A must not wait for a second trial.
- constraint: main-health-monitor.yml stays serial. Never write parallel timings into scripts/suite-durations.tsv.
- constraint: Merge main and freeze the head before the first counted run. Any later push restarts the series. One CI run at a time, in quiet hours.
