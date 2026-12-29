# Tasks: #14911, bound a stalled checkout fetch

Plan: `knowledge-base/project/plans/2026-12-29-fix-bound-stalled-checkout-fetch-plan.md`

## 1. Follow-up issue

- [x] 1.1 File one issue for `tenant-integration.yml`, `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml`, naming the
  authorization it needs. Its number goes into the exemption reasons, the ADR addendum and the PR body.

## 2. Test first (RED)

- [x] 2.1 Guard 1 in `scripts/probe-merge-group-coverage.sh`: exact values at workflow level, no job or step override, four named
  exemptions with reasons, stale-exemption check, `ci.yml` must have been examined. OK line unchanged.
- [x] 2.2 Five rows in `plugins/soleur/test/required-checks-merge-group-coverage.test.sh`; raise `EXPECTED_PASSES`.
- [x] 2.3 Run that suite once: red, naming ci, pr-quality-guards, secret-scan and vendor-pin-verify.

## 3. Fix (GREEN)

- [x] 3.1 `env:` block in `ci.yml` and `pr-quality-guards.yml` above `concurrency:`, in `vendor-pin-verify.yml` above `jobs:`; two
  lines in the `env:` of `secret-scan.yml`. Quote the values. The `ci.yml` comment says why the position matters.
- [x] 3.2 Guard 2 in `scripts/ci-push-dedupe.test.sh`: `P-TOPENV` allows exactly the two keys and values; `y-top-env` moves into
  the real block; one new mutant for a changed value; update the comment above the pin.
- [x] 3.3 Run Guard 1's suite and `scripts/ci-parked-hold.test.sh` (2 cores, 4 GB): both green.

## 4. Record and verify

- [x] 4.1 ADR-270 addendum, with the revert step.
- [ ] 4.2 CI's required `test` check on the pushed head.
- [ ] 4.3 AC1, AC4 and AC5 from the PR's own run (`gh api --allow-escape-sequences`).
- [ ] 4.4 PR body: `Closes #14911`, partial-fix statement, cause unknown.
- [ ] 4.5 After the merge: AC7.
