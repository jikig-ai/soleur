# Tasks: harden five web-host infra suites (Ref #12659, Ref #9421)

Plan: `knowledge-base/project/plans/2026-11-30-test-harden-web-host-infra-suites-plan.md`. PR 13208 stays a draft (Operator Holds).

## 1. Setup

- [x] 1.1 Build the mutation copy (plan, Work-phase traps) and run the five unmodified suites in it once as the control.
- [x] 1.2 Confirm no open PR other than 13169 and 13006 edits a suite of the five, and neither edits the target lines.

## 2. Core implementation (each assertion red first)

- [x] 2.1 `lb-weight-gate.test.sh`: accounting identity (Guard 4).
- [x] 2.2 `fresh-boot-ready.test.sh`: self-test, printf floors, keep `-ne`, 75 and 26 (Guard 3).
- [x] 2.3 `test-eu-location-allowset-parity.sh`: anchored match, second argument, multiset, unlisted row, fixtures (Guard 6).
- [x] 2.4 `web-hosts-generic.test.sh`: `origins_shape`, five in-suite rows, `MIN_CASES` re-measured (Guard 5).
- [x] 2.5 `kernel-currency.test.sh`: K4, directive rows, bounded `render`, true/true comparison, pins, reboot regex, two mutants, `MIN_CASES` re-measured (Guards 1 and 2).

## 3. Testing

- [x] 3.1 Run every Guard Contract row; record landed mutation and result for the PR body.
- [x] 3.2 Run the five suites, `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/scripts/scan-ancestor-signal-helpers.test.sh`. Nothing wider.
- [x] 3.3 Check `git diff --name-only origin/main...HEAD` against AC1.

## 4. Close-out (no ready, no merge)

- [x] 4.1 PR body: Ref #12659, Ref #9421, evidence tables; stays draft.
- [x] 4.2 Comment on #12659: fixed items, and K5, K6, K7, L2, W1, W3, W4 plus the stale `variables.tf` comment as still open.
- [x] 4.2b Residue items 1-4 of #12659 comment 7289692736, one reviewed round (2026-12-01).
- [x] 4.3 When the hold lifts: merge `origin/main` (done 2026-12-01, again if main moves), re-run CI, re-check Terraform triggers, read the plan, stop if it differs from list (a).
