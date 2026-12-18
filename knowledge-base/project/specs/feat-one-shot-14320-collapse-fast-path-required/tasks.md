---
title: "Tasks: collapse the 2-hop fast path into one job (sentry, rundevoo, vendor-pin)"
branch: feat-one-shot-14320-collapse-fast-path-required
plan: knowledge-base/project/plans/2026-12-18-ci-collapse-fast-path-required-checks-plan.md
issue: 14320
lane: cross-domain
---

# Tasks — #14320

Every technical fork is already ruled (`decision-challenges.md`: F1-F9, R1, R2). Do not reopen them.

## Phase 0 — Baseline (done at plan time)

- [x] 0.1 BEFORE measurement saved to `latency-before.md`, `--sample 30`, exit 0.
- [ ] 0.2 Confirm the plan's six target rows match `latency-before.md`.

## Phase 1 — Tests first (RED)

- [ ] 1.1 Add the flag-binding cells (two PASS cells; FAIL for `(success,skipped,true)`,
  `(success,success,false)`, an empty flag, a missing 3rd arg, `(success,cancelled,true)` and
  `(failure,skipped,false)`) to:
  - `tests/scripts/test-sentry-destroy-gate-verdict.sh`
  - `tests/scripts/test-rundevoo-destroy-gate-verdict.sh`
  - `tests/scripts/test-vendor-pin-gate-verdict.sh`

  Update the 2-arg calls and the stdout literals (`plan_pr=` becomes `plan=`). Confirm the new cells
  are RED.
- [ ] 1.2 Re-key the job names:
  - `tests/scripts/test-sentry-alert-adoption-guards.sh`: `plan_pr` becomes `sentry-destroy-required`
    in `_job_region`, the A8/A9 loops, A11 and the decoy fixture. Re-read the region-scoped predicates.
  - `tests/scripts/test-sentry-full-root-apply.sh`: T14.
  - `plugins/soleur/test/changed-path-readers.test.sh`: the job column of `STEP_MANIFEST`
    `sentry-filter` and `vendor-filter`.
- [ ] 1.3 Create `tests/scripts/test-single-job-required-gates-14320.sh` (offline PyYAML) with
  assertions (a)-(h) and (c'), and register it in `scripts/test-all.sh` next to the verdict suites.
- [ ] 1.4 Transient check (not committed): snapshot the ordered `run:`/`env:` of the `plan_pr` and
  `verify-upstream-blobs` steps from `git show "$(git merge-base origin/main HEAD)":<file>`, for
  comparison after Phase 3.

## Phase 2 — Verdict scripts (GREEN for 1.1)

- [ ] 2.1 `scripts/sentry-destroy-gate-verdict.sh` and `scripts/rundevoo-destroy-gate-verdict.sh`:
  3-arg allow-list, with messages that name `detect`, `plan` and `flag`.
- [ ] 2.2 `scripts/vendor-pin-gate-verdict.sh`: bind the flag on the success arm. Rewrite the
  eviction diagnostic and the #8919 `skipped_msg` clause.
- [ ] 2.3 Re-run the three verdict suites (GREEN).

## Phase 3 — Workflows

- [ ] 3.1 `.github/workflows/vendor-pin-verify.yml`:
  - one job `vendor-pin-required` with no `if:`, `permissions: {contents: read}` and timeout 10
  - one checkout, with `fetch-depth: ${{ github.event_name == 'pull_request' && '0' || '1' }}`
  - `id: filter`: verbatim, except the push arm drops `main-push-duplicate-skip.sh` and the step env
    drops `GH_TOKEN`/`MERGE_SHA`
  - the verification step: `id: gate`, flag-guarded
  - the verdict step: `if: always()`
  - no `concurrency:` block anywhere, and rewrite the header comment
- [ ] 3.2 `.github/workflows/apply-rundevoo-infra.yml`:
  - the collapsed `rundevoo-destroy-required` job: `if: github.event_name == 'pull_request' ||
    github.event_name == 'merge_group'`, permissions contents/pull-requests read, timeout 15, plan step
    `id: gate`
  - `preflight`: `if:` push/dispatch
  - move `concurrency:` onto `jobs.apply`, byte-identical group
- [ ] 3.3 `.github/workflows/apply-sentry-infra.yml`: the same as 3.2, plus permissions
  contents/actions/pull-requests read and timeout 15. The sweep step `if:` becomes
  `failure() && steps.filter.outputs.sentry == 'true'`. Audit every `always()`/`failure()` step.
- [ ] 3.4 Add a 4-line orientation comment at the head of each collapsed job.
- [ ] 3.5 Parse each file with YAML, and run `actionlint` if available.
- [ ] 3.6 Re-run the Phase 1.2 and 1.3 suites (GREEN). Run the 1.4 transplant comparison (expect
  identical, apart from the named differences).

## Phase 4 — Ledgers, comments, ADRs

- [ ] 4.1 `scripts/pr-fanout-ledger.txt`: job counts 3/3/1; rewrite the text and keep the
  `no cancel:` clause (A5).
- [ ] 4.2 `plugins/soleur/test/pr-fanout-ledger.test.sh`:
  - delete the two `EXEMPT` keys
  - re-derive the B-A8-2 count by running the suite
  - retarget the B-A8-10 mutant to an in-scope workflow
  - update the comments that mention a sixth key, `5 exemption checks`, `all five` and MIN_CASES
- [ ] 4.3 Comment and text sweep: the `scheduled-sentry-alert-drift.yml` printf, the
  `scripts/sentry-alert-live-fidelity.sh` header, and the `cancel-superseded-pr-runs.yml` header.
  Do NOT edit anything under `apps/web-platform/**`.
- [ ] 4.4 Run `soleur:architecture`:
  - append the ADR-032 amendment (2026-12-18, #14320)
  - append one ADR-216 addendum line retiring the two A8 exemptions

## Phase 5 — Follow-through probe

- [ ] 5.1 Create `scripts/followthroughs/required-check-single-hop-14320.sh`:
  - floor from the committer time of the commit that added it
  - 5 runs per (workflow, event) cell
  - asserts P1 only
  - exit codes 0/1/2
- [ ] 5.2 Create `scripts/followthroughs/required-check-single-hop-14320.test.sh` with fixture rows
  for Guard 2 matrix rows 1-5. Register it in `scripts/test-all.sh` and add 2 CODEOWNERS lines.

## Phase 6 — Verification (run each affected gate, not the whole runner)

- [ ] 6.1 `bash scripts/probe-merge-group-coverage.sh` prints `merge-group-coverage=OK`.
- [ ] 6.2 Run:
  - `bash plugins/soleur/test/required-checks-merge-group-coverage.test.sh`
  - `required-checks-canonical-parity.test.sh`
  - `pr-fanout-ledger.test.sh`
  - `changed-path-readers.test.sh`
  - `vendor-bundle-coverage.test.sh`
  - `c4-count-parity.test.sh`
- [ ] 6.3 Run:
  - `bash tests/scripts/test-sentry-alert-adoption-guards.sh`
  - `test-sentry-full-root-apply.sh`
  - `test-sentry-destroy-counts.sh`
  - `test-destroy-guard-counter-sentry.sh`
  - `test-destroy-guard-counter-rundevoo.sh`
  - `test-destroy-guard-regex-parity.sh`
  - the three verdict suites
  - `test-single-job-required-gates-14320.sh`
  - the follow-through `.test.sh`
- [ ] 6.4 `python3 scripts/lint-workflow-local-action-checkout.py` and
  `python3 scripts/lint-workflow-step-env-refs.py`.
- [ ] 6.5 The residual-job grep (Phase 5 of the plan) returns nothing. AC10: the ruleset, required
  checks, canonical JSON and bounds TSV are not in the diff.
- [ ] 6.6 CI's required `test` check on the pushed head. Record the local runtimes of the two new
  suites in the PR body (AC17).

## Phase 7 — Ship-time items

- [ ] 7.1 PR body:
  - the merge-effect first line (the rundevoo apply on merge)
  - `Closes #14320`
  - `## Required-check latency (before / after)` with the six BEFORE rows and the AFTER method
  - the decision-challenges table
- [ ] 7.2 File the follow-through tracker with the directive
  `<!-- soleur:followthrough script=scripts/followthroughs/required-check-single-hop-14320.sh earliest=<merge+1d> secrets=GH_TOKEN -->`,
  the `follow-through` label, and a checklist item carrying the exact
  `decompose-check-latency-14041.sh --sample 30` command for the comparable AFTER rows.
- [ ] 7.3 File the deferral issue: the sentry README, `issue-alerts.tf` and six comment-only files
  still name the retired `plan_pr` / `detect-changes` jobs.
- [ ] 7.4 Post-merge (AC18): the push run of `apply-rundevoo-infra.yml`, where `preflight` runs,
  `apply` succeeds with `No changes.`, and `rundevoo-destroy-required` does not run.
- [ ] 7.5 AC16: in this PR's own `pull_request` runs the slow path is green; in its `merge_group`
  run the fast path is green with one non-skipped job per workflow.
