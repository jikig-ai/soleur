# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-04-fix-cla-startup-failure-drift-check-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13520-cla-startup-failure-check-20261204T082001Z
- cto_spawns=0 (main context; planning-subagent rulings recorded in decision-challenges.md)

### Errors
- gh issue create blocked twice by hook (same-command body file; $VAR path) — fixed with literal pre-written path.
- iac-plan-write-guard blocked phrase "an operator runs" — reworded.
- First git push rejected without reason; retry succeeded.
- One ruling row mis-shaped; fixed, technical-ruling-gate passes 25 rows.
- actionlint+shellcheck timed out at 120s locally; AC uses -shellcheck= plus separate shellcheck on new step bodies.

### Decisions
- Drift = any startup_failure in last 26h, or newest completed pull_request_target run is startup_failure; no completed run in 7d = no-evidence (fail); unreadable = unverifiable, never clean. Exit 0/1/3/other.
- GH_TOKEN: github.token direct; job permissions exactly contents:read, issues:write, actions:read; drift-check checkout persist-credentials:false.
- One issue title "infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)"; filer/close mirror existing ones; alerts fire on any non-success outcome.
- No runtime 'retired' verdict; an always-run test requires every watched workflow be in the canonical JSON (#13480 coupling).
- Follow-ups filed: #13528, #13537, #13538.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan; CTO; repo-research, learnings, functional-discovery; dhh/kieran/simplicity reviewers; security-sentinel, test-design, pattern-recognition, observability-coverage.

## Operator Constraints

- constraint: The PR body must say Closes 13457. Do not put 13520 in the PR body.
- constraint: After the merge, close 13520 by comment.

## Work Phase
- Implemented and committed ab6c31b2ab; pushed. Operator chose CI over the local gate-or-skip run (stopped mid-run, no failures in its partial log); covering suites + tree-wide ratchets green locally.

## Post-merge obligations (recorded 2026-12-04, fix round 1; user-impact P2)

- Recover the PRs whose current head has only a refused CLA run: #13438, #13428, #12833 (enumerated live with the SHA-match command in infra/github/README.md#cla-startup-failure-recovery step 1). The check will never report them: the newest refused start ages out at 2026-12-04T12:00:17Z. Re-fire per plugins/soleur/skills/ship/references/ready-run-wait.md ("An absent `cla-check` or `cla-evidence` that hit `startup_failure`").
- Dispatch scheduled-terraform-drift.yml on main and verify the CLA step verdict against an independent `gh run list`.
- Close #13520 by comment (operator constraint), linking the run and PR #13526.
