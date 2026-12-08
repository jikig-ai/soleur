# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-08-fix-live-verify-runner-ubuntu-2604-playwright-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-live-verify-runner-13706-20261208T173514Z
- cto_spawns=2

### Errors

- The brief premise for 10082 (32768 KB is enough) is false: every finite soft stack limit from 8192 to 4194304 KB still segfaults semgrep; only unlimited passes. CTO re-ruled to a soft-only unlimited raise around semgrep.
- preflight-discoverability-test.test.ts fails 111 vs 112 because this plan declares credentials_required; baseline bump is work task 0.1.
- discoverability_test.expected_output first value failed deepen gate 4.7; fixed.
- Plan review found stale probe-floor wording and an enrollment timing contradiction; fixed.

### Decisions

- Pin live-verify to ubuntu-24.04 with an undo trigger and a Playwright-bump tracking issue (CTO Q1).
- Host-Playwright-install guard: runner allowlist ubuntu-22.04 and ubuntu-24.04, lockfile 1.58.2 tripwire, e2e container-tag lockstep, repo-root workflows only (CTO Q2, Q7, Q10).
- Follow-through script closes 13706 on first pinned RESULT: PASS, otherwise not yet; never failed (CTO Q3, Q8, Q9).
- Include 10082 as soft-only unlimited stack raise in one subshell around both semgrep attempts (CTO Q4, Q11).
- Amend ADR-064, no new ADR or C4 change; file a cleanup issue for the retired watch-live-verify-pass.sh (CTO Q5, Q6, Q8).

### Components Invoked

- Skills: soleur:plan, soleur:plan-review, soleur:deepen-plan
- Agents: soleur:engineering:cto, advisor consult, dhh/kieran/simplicity/test-design reviewers, learnings-researcher, general-purpose sweep

## Operator Constraints

- constraint: Ref 11637 never Closes.
- constraint: never spell the registry proxy images product name (write proxy).
- constraint: docs/legal is frozen except in the Gate C-5 PR.
- constraint: keep Your agent never receives your token out of copy.
- constraint: CTO rules technical forks, CLO legal ones.
- constraint: Before adding prose to a lifecycle SKILL.md, check its headroom with lint-skill-body-budget.py --base merge-base.
- ci-is-the-gate: operator typed 2026-12-08, rely on CI instead of the local affected battery
