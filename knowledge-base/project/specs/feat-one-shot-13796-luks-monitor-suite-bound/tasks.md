---
title: "Tasks: pin a 720s per-suite bound for luks-monitor-install.test.sh"
plan: knowledge-base/project/plans/2026-12-17-fix-luks-monitor-install-suite-bound-plan.md
branch: feat-one-shot-13796-luks-monitor-suite-bound
issues: [13349, 13796]
pr: 14338
lane: cross-domain
---

# Tasks — luks-monitor-install.test.sh suite bound (#13349, #13796)

Ruling: CTO agent, 2026-12-17, Option A. Add one `_SUITE_BOUNDS` entry at 720 s. Do not split the suite, do not change the TSVs, and leave the perf work to #14339. Re-ruled by the CTO agent on 2026-12-17, after the coordinator brought new evidence of attempt-1 kills on slow runners: Option A stands. No split, no rebalance. The reason comment is rewritten around the slow-runner mechanism, and the ci-deploy evidence went to #13062 as a comment.

## Phase 1 — Setup

- [ ] 1.1 Confirm the pre-edit state. Phase 2 check 1 prints `0`, check 2 prints `0`, and check 3 prints `1`. All three were verified at plan time.

## Phase 2 — Core Implementation

- [ ] 2.1 In `apps/web-platform/infra/run-registered-suites.sh`, append the comment block and `"apps/web-platform/infra/luks-monitor-install.test.sh=720"` as the last element of `_SUITE_BOUNDS`, after `cf-access-deploy-token-rotate.test.sh=600`. Use the comment text from the plan's Proposed Solution. It must keep the anchors AC3 checks for, plus the slow-runner mechanism and the attempt-1 kill run IDs, and it must NOT name the leg's critical-path suite.

## Phase 3 — Testing

- [ ] 3.1 Phase 2 check 1: `grep -Fc '"apps/web-platform/infra/luks-monitor-install.test.sh=720"' apps/web-platform/infra/run-registered-suites.sh` prints `1`.
- [ ] 3.2 Phase 2 check 2: `grep -c 'luks-monitor-install.test.sh=' apps/web-platform/infra/run-registered-suites.sh` prints `1`.
- [ ] 3.3 Phase 2 check 3: `bash apps/web-platform/infra/run-registered-suites.sh --list | grep -Fxc '  apps/web-platform/infra/luks-monitor-install.test.sh'` prints `1`. This runs the derive step only, not the suites.
- [ ] 3.4 AC3 anchor check: run the `for a in …; do grep -cF …; done` loop from the plan. Every anchor must print a non-zero count.
- [ ] 3.5 Commit, then run Phase 2 check 4: `git diff --name-only "$(git merge-base origin/main HEAD)" HEAD -- apps/` prints only `apps/web-platform/infra/run-registered-suites.sh`.
- [ ] 3.6 Do NOT run `scripts/test-all.sh`, a full `run-registered-suites.sh`, or `run-registered-suites.test.sh` locally. The runner edit turns on the nested infra battery, which runs for hours on a local host. The gate is CI's Infra Validation on the pushed head (`deploy-script-tests` legs; this suite ran a median of about 231 s on leg 2/4 when last measured, and was bound-killed at 360 s on slow runners).
- [ ] 3.7 AC5: on the PR head, the leg carrying this suite (2/4 → artifact `suite-timings-infra-1`) has a `luks-monitor-install.test.sh … PASS` row.

## Phase 4 — Ship

- [ ] 4.1 PR body. The first line states that the merge fires `web-platform-release.yml` (a redeploy with no runtime change) and `apply-web-platform-infra.yml` (a targeted apply, expected `No changes`) (AC7). Put `Closes #13349` and `Closes #13796` on their own lines (AC6). Include both CTO ruling lines and links to #14339, #14340 and #13062. State that leg 2/4 can still need an occasional re-run for ci-deploy alone until #13062 is split.
- [ ] 4.2 Post-merge AC8: the apply run for the merge SHA plans `No changes` and succeeds. No `.tf` reads the runner, so any planned change is unrelated drift: attribute it, and do not re-apply on this PR's behalf. The release run succeeds or cleanly skips. The image bytes are identical, because `.dockerignore` excludes `infra/`.
- [ ] 4.3 Post-merge AC9: check the main Infra Validation suite-timings row for this suite, or confirm the run was a `pr_duplicate` skip.
