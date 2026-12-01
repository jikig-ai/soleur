# Tasks - bounded retry for GitHub release downloads (inngest-host-replace path)

Plan: `knowledge-base/project/plans/2026-12-01-fix-release-download-retry-plan.md`. Ref #12742, Ref #12931, Ref #12440.

## 1. RED

- [x] 1.1 Write `.github/scripts/test/test-tf-init-retry.sh`, rows T1 to T9, stubs on PATH, every helper run under the real `timeout`.
- [x] 1.2 Raise `MIN_SUITES` in `.github/scripts/test/run-all.sh` to 19 (and its comment).
- [x] 1.3 Add rows D1 to D5 to `.github/actions/infra-credentials/infra-credentials.test.sh`; EXIT trap with `|| true`; raise `MIN_ASSERTIONS` and its comment.
- [x] 1.4 Run both suites and record the RED.

## 2. GREEN

- [x] 2.1 Add `.github/scripts/tf-init-retry.sh` exactly as in the plan.
- [x] 2.2 Replace the two `Terraform init` steps (jobs `inngest_host`, `inngest_host_replace`): drop `working-directory:`, `run: exec bash .github/scripts/tf-init-retry.sh` (exec added at review, T8 as amended).
- [x] 2.3 Replace the curl line in `.github/actions/infra-credentials/action.yml`. Touch nothing else there (the cf-account-migration gate belongs to #13239).

## 3. Verify

- [x] 3.1 AC1 to AC4: run every listed suite; use generous time limits, the machine is shared.
- [x] 3.2 AC5: apply each mutation row once to a copy; confirm the named row reds and the P rows stay green.
- [x] 3.3 AC6 to AC9: diff scope, byte size at most 487,299, actionlint against `origin/main`, references only.

## 4. Post-merge (parent session)

- [ ] 4.1 PM1 read the runs in Merge Behaviour.
- [ ] 4.2 PM2 notes on #9294 and #12440.
- [ ] 4.3 PM3 read-and-judge preflight from main. PM4 fresh typed go, naming the host-boot residual. PM5 read the replace run's annotations.
