# Tasks — deploy-channel loads and the account-migration gate

Plan: `knowledge-base/project/plans/2026-12-01-fix-deploy-channel-loader-migration-gate-plan.md`. Ref #9294. lane: cross-domain.

## 1. RED

- [ ] 1.1 Condition rows in `apps/web-platform/infra/cf-account-migration-complete.test.sh` (sections B and C)
- [ ] 1.2 A2 counts broad loads only (`tests/scripts/test-cf-account-migration-scope.sh`)
- [ ] 1.3 A9: narrow jobs, closed secret list, from parsed YAML
- [ ] 1.4 Check (11): drive every loader call's real inputs through the load step and the gate step
- [ ] 1.5 Record the failures on the unfixed tree (exactly 10 narrow calls)

## 2. GREEN

- [ ] 2.1 Two env bindings on the last step of `.github/actions/infra-credentials/action.yml`
- [ ] 2.2 `cfam_narrow_load`, its branch in `cfam_scope`, the `exempt-load` kind
- [ ] 2.3 `want_env`

## 3. Close

- [ ] 3.1 Mutation and harness rows of the Guard Contract; raise both floors
- [ ] 3.2 ADR-329 amendment and runbook clause
- [ ] 3.3 Run the listed suites one at a time; re-pin baselines only where a guard asks
- [ ] 3.4 Merge with the `[skip-web-platform-apply]` line; post-merge read-only checks; comment on #9294
