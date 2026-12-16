# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14131-parallel-test-scripts-shards/knowledge-base/project/plans/2026-12-15-ci-parallel-test-scripts-shards-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14131-parallel-test-scripts-shards-20261215T092608Z

### Errors
None

### Decisions
- Unblock CI opt-in parallel execution + hygiene in scripts/test-all.sh (remove unconditional CI serial fallback, allow _pj_lock_held != 1 under CI unless SOLEUR_DISABLE_SESSION_STATE=1, move want == 1 above bash < 5.1, add export -n TEST_TIMING_LOG at :1485, export GIT_OPTIONAL_LOCKS=0 when parallel engages).
- Run 1-run W=4 pre-flight smoke followed by 3-arm x 5-run interleaved A/B (W=1 vs W=2 vs W=4) on real GitHub ubuntu-24.04 runners via disposable branches ab-14131-w{1,2,4}, strictly 1 full workflow_dispatch run in flight at a time (CTO T1 & T4).
- Minimal lane-classifier scope in scripts/lib/test-suite-lanes.sh: fix _lane_suite_file python3 option-skipping + bare -m pytest fail-closed, tag only empirically flaky suites (verifying workflow-consumer-suites.sh --census-check), defer comment-only lock:test-all cleanup (CTO T2).
- Roll out winning fixed width SOLEUR_TEST_JOBS to ci.yml only if all 4 CTO T1 gates pass; keep main-health-monitor.yml serial control and do not re-price TSVs in #14131 (CTO T3 & T5).

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:spec-templates, soleur:engineering:cto, soleur:product:spec-flow-analyzer, soleur:engineering:review:architecture-strategist, soleur:engineering:review:code-simplicity-reviewer, soleur:engineering:review:performance-oracle

## Operator Constraints

- constraint: Verify git config user.name and git config user.email before committing (Jean Deruelle, jean.deruelle at jikigai.com).
- constraint: Prefer targeted suites plus scripts/pre-push-ratchet-lane.sh when --capacity reports a sibling gate in flight.

## Work Phase (2026-12-15)

- Status: complete (supersedes Plan Phase line 12 coordinates/decisions where empirically amended)
- `export -n TEST_TIMING_LOG` landed in `scripts/test-all.sh` top-level `export -n` block (before `# wd-default-arm-begin`); global `export GIT_OPTIONAL_LOCKS=0` was empirically rejected and removed in `50ec2b92c9` after smoke1 (`49515382807`) triggered `SOLEUR_P5_ENV_REFUSED` in `operator-agent-runnable.test.sh` (0 `.git/index.lock` errors across 180 kept A/B legs / 276 subsequent legs total).
- Parallel-only flake fixes landed: `route-budget-fit.test.sh` `region()` `awk` stdin drain (`e3ae880e1d`) and 5 `*` overrides in `scripts/lib/test-suite-lanes.sh` (`review-seat-guard-hook`, `apply-delivery-gap-follower`, `test-all-parallel-scheduler`, `test-all-parallel-benchmark`, `keyward-enroll-readback`).
- 3-arm × 5-run A/B verdict (CTO T1): NO-ROLLOUT on `.github/workflows/ci.yml` (`W=2` passed Gate 2 0/60 and sped up 11/12 shards `-11.5%` to `-43.0%` p50 but missed Gates 1 & 3 due to Leg 8/12 `#14159`; `W=4` failed Gates 1/2/3). Follow-up filed as `#14252`.
