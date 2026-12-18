# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-17-ci-stop-cancelled-pr-runs-holding-concurrency-locks-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14319-cancelled-run-concurrency-locks-20261217T222852Z

### Errors

- Context7 monthly quota error; GitHub Actions docs read via web-fetch instead.
- CTO T12 precondition rested on a false fact (cla-evidence.yml does use pull_request_target); corrected in decision-challenges.md.
- One technical ruling recorded pending-assumed (build_pristine copies the new shared module; no assertion changes).
- Planning subagent hit 2 context compactions.

### Decisions

- Add top-level !cancelled() to always() jobs in pr-quality-guards.yml, skill-security-scan-corpus.yml, validate-vector-config.yml; ci.yml (required test) and infra-validation.yml untouched.
- Census row A8 in pr-fanout-ledger.test.sh over PR-firing workflows with workflow-level concurrency; five exemptions with staleness check; shared classify() in scripts/lib/gha_if_split.py (splitter moved from probe-merge-group-coverage.sh).
- Lane member bound min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s))); retry sequence: raised-bound retry, then one load-gated run (29 x 60 s wait for load5 < cores), then draft.
- Pre-merge supersession probe decides pass/fail (CTO T13); PR closes #14319, refs #11556.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan; CTO (T1-T14), learnings-researcher, functional-discovery, architecture-strategist, code-simplicity-reviewer, test-design-reviewer.

## Operator Constraints

- constraint: Before launching the ready ratchet lane, check proc loadavg against nproc, 16 cores, and wait until load5 is below cores.
- constraint: After RATCHET_READY settles, always run the verdict block in ready-run-wait.md step 3, never act on raw D out lines.
- constraint: ci-head-verdict.test.sh, 363 s, exceeds the lane 300 s default member bound, so this PR needs the documented retry bounds.
- constraint: Fold all five pending-operator retrospective proposals into this PR, operator decision 2026-12-17.
cto_spawns=2
- supersession probe attempt 2 2026-12-18T00:39:11Z
- supersession probe run B 2026-12-18T00:39:59Z; run A 50194304664 cancelled with detect queued

## Work Phase
- Status: complete (2026-12-18)
- Affected gate (409 of 879 suites, load5 ~31-47 on 16 cores): RC=1, `reason=failed-before-budget`. The 2400 s budget expired. The one red was `tests/scripts/scratch-residue`, whose `sh-ship-unpushed` leaf timed out (rc=124). Re-run alone it gave `OK: 232/232`, rc 0, so it was contention, not a regression. Killed or unaccounted under the budget: ci-head-verdict (495 s, SIGTERM) and 17 suites listed as unaccounted. review's lead gate re-runs the gate; CI `test` stays authoritative.
- Supersession probe: passed. A=50194304664, B=50194419947, B's wait 1 s.
