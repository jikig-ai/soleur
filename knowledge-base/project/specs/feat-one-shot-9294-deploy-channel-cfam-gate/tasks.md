# Tasks — deploy-channel loads and the account-migration gate

Plan: `knowledge-base/project/plans/2026-12-01-fix-deploy-channel-loader-migration-gate-plan.md`. Ref #9294. lane: cross-domain.

## 1. RED

- [x] 1.1 Condition rows in `apps/web-platform/infra/cf-account-migration-complete.test.sh` (sections B and C)
- [x] 1.2 One classifier (broad, narrow, unclassified is RED); A2 counts broad loads only (`tests/scripts/test-cf-account-migration-scope.sh`)
- [x] 1.3 Check 12 (planned as A9, which the suite already uses): closed secret list, checkout-only before the call, no `workflow_call`, set equality and floors
- [x] 1.4 Check (11): 11 narrow calls through the load and gate steps with their real inputs and env; the other 50 with the source forced; synthetic broad-only and legacy-only calls
- [x] 1.5 Record the failures on the unfixed tree (exactly 10 narrow calls)

## 2. GREEN

- [x] 2.1 Two env bindings on the last step of `.github/actions/infra-credentials/action.yml`
- [x] 2.2 `cfam_narrow_load`, its branch in `cfam_scope`, the `exempt-load` kind
- [x] 2.3 `want_env`

## 3. Close

- [x] 3.1 Mutation and harness rows of the Guard Contract; raise both floors
- [x] 3.2 ADR-329 amendment and runbook clause
- [x] 3.2a Review fixes on `446aa38c8c` (rulings R1 to R8)
- [ ] 3.3 Run the listed suites one at a time; re-pin baselines only where a guard asks
- [ ] 3.4 Merge with the `[skip-web-platform-apply]` line; post-merge read-only checks; comment on #9294, naming the open live proof of the
  broad path: the first non-skipped `apply-web-platform-infra.yml` run after the merge logs `scope=gated` and
  `verdict=cf-account-migration-complete`
