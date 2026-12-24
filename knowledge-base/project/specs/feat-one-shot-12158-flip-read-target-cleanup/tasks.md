---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-24-chore-drop-flip-read-leftover-target-plan.md
issue: 12158
---

# Tasks: #12158, drop the leftover flip-read target

Ref #12158, never `Closes`. The plan holds the detail and the holds. Export `PU_TIERB=0` for every local test run.

## 1. Edits

- [x] 1.1 `.github/workflows/apply-web-platform-infra.yml`: delete the two-line flip-read note above `run:` and the `-target=github_actions_secret.doppler_token_inngest_flip_read \` line. Keep the `# Rationale:` line and `-target=doppler_service_token.inngest_flip_read \`.
- [x] 1.2 `tests/scripts/test-infra-privileged-tier-census.sh`: delete the flip-read entry of `INTENDED_DESTROYS`. Keep `REPO_SCOPED_PRIV`.
- [x] 1.3 `infra-credential-tiers-8209.md`: replace the paragraph "If PR 2's merge apply did not delete the repo secret" with the text in the plan (ruling D3).
- [x] 1.4 Write the learning file named in the plan, with its two lessons.

## 2. Verification

- [ ] 2.1 Census suite, then the affected gate.
- [ ] 2.2 Run every command in the plan's pre-merge acceptance criteria.
- [ ] 2.3 CI's required `test` check is green on the pushed head.

## 3. Ship

- [ ] 3.1 PR body: `Ref #12158`, the "true as written" list and the D5 residual. No test defect needs filing.
- [ ] 3.2 Check the five merge conditions in the plan (ruling D6). If one fails, stop: the merge then needs the owner's go. Also check that the apply concurrency group is idle (plan phase 3).
- [ ] 3.3 Merge pinned with `--match-head-commit`, then watch the push apply: 0 added, 0 changed, 0 destroyed in both stages. If it is evicted, follow plan phase 4.
