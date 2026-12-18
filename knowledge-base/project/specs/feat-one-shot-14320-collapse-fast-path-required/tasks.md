---
title: "Tasks: collapse the 2-hop fast path into one job (sentry, rundevoo, vendor-pin)"
branch: feat-one-shot-14320-collapse-fast-path-required
plan: knowledge-base/project/plans/2026-12-18-ci-collapse-fast-path-required-checks-plan.md
issue: 14320
lane: cross-domain
---

# Tasks — #14320

Every technical fork is already ruled (`decision-challenges.md`: F1-F9, R1, R2, D1-D8). Do not reopen them.

## Phase 0 — Baseline (done at plan time)

- [x] 0.1 BEFORE measurement saved to `latency-before.md`, `--sample 30`, exit 0.
- [x] 0.2 Confirm the plan's six target rows match `latency-before.md`.

## Phase 1 — Tests first (RED)

- [x] 1.1 Add the flag-binding cells (two PASS cells; FAIL for `(success,skipped,true)`,
  `(success,success,false)`, an empty flag, a missing 3rd arg, `(success,cancelled,true)` and
  `(failure,skipped,false)`) to:
  - `tests/scripts/test-sentry-destroy-gate-verdict.sh`
  - `tests/scripts/test-rundevoo-destroy-gate-verdict.sh`
  - `tests/scripts/test-vendor-pin-gate-verdict.sh`

  Also add:
  - the flag near-misses `True`, `FALSE`, `true ` and `false ` on both PASS arms
  - direct argc-2 and argc-0 calls (not through `_expect`)
  - an assertion that the `::error::` text contains `flag=true`
  - the H1 instrument canary
  - the H1b count: add `EXPECTED_TESTS` to sentry, re-derive rundevoo's (its loop becomes
    5×5×4 flags), and raise vendor's `MIN_ASSERTIONS`
  - the D7 skip-arm notice cell for sentry and rundevoo, with `GITHUB_STEP_SUMMARY` both unset and
    empty

  Relabel sentry T11. Update the 2-arg calls and the stdout literals (`plan_pr=` becomes `plan=`).
  Confirm the new cells are RED.
- [x] 1.2 Re-key the job names:
  - `tests/scripts/test-sentry-alert-adoption-guards.sh`: `plan_pr` becomes `sentry-destroy-required`
    (both A11 tuples).
    - Re-scope A2/A8/A9/A11 to the comment-stripped `run` of the `id: gate` step, or to the guarded
      heavy-step set (D8c).
    - Add the AG1/AG2 mutants.
    - Rename the decoy fixture job to `decoy-not-apply`.
  - `tests/scripts/test-sentry-full-root-apply.sh`: T14.
  - `plugins/soleur/test/changed-path-readers.test.sh`: the job column of `STEP_MANIFEST`
    `sentry-filter` and `vendor-filter`. Add a `rundevoo-filter` row and set `STEP_FLOOR` 15→16 (D8a).
- [x] 1.3 Create `tests/scripts/test-single-job-required-gates.sh` (offline PyYAML). Pin by exact
  equality over closed sets, per plan Phase 1.3:
  - a duplicate-key SafeLoader
  - whole-wrapper-only `if:` normalization
  - assertions (a)-(j)
  - the executed E-row with the `|| true` control
  - an in-suite mutation self-test and a count floor

  Register it with a `run_suite` line, `suite-shard-legs.tsv` and `suite-durations.tsv` rows
  (`regenerate-shard-manifest.py --incremental --write`), and an `AFFECTED_*_PATHS` array in
  `scripts/lib/test-affected-paths.sh`.
- [x] 1.4 Transient check (not committed): snapshot the ordered `run:`/`env:` of the `plan_pr` and
  `verify-upstream-blobs` steps from `git show "$(git merge-base origin/main HEAD)":<file>`, for
  comparison after Phase 3.

## Phase 2 — Verdict scripts (GREEN for 1.1)

- [x] 2.1 `scripts/sentry-destroy-gate-verdict.sh` and `scripts/rundevoo-destroy-gate-verdict.sh`:
  3-arg allow-list, with messages that name `detect`, `plan` and `flag`. Add the skip-arm `::notice::`
  plus a step-summary line, skipped when `GITHUB_STEP_SUMMARY` is unset or empty (D7).
- [x] 2.2 `scripts/vendor-pin-gate-verdict.sh`: bind the flag on the success arm. Rewrite the
  eviction diagnostic and the #8919 `skipped_msg` clause.
- [x] 2.3 Re-run the three verdict suites (GREEN).

## Phase 3 — Workflows

- [x] 3.1 `.github/workflows/vendor-pin-verify.yml`:
  - one job `vendor-pin-required` with no `if:`, `permissions: {contents: read}` and timeout 10
  - one checkout with **no `if:`**, `fetch-depth: ${{ github.event_name == 'pull_request' && '0' || '1' }}`
    and `persist-credentials: false`
  - `id: filter`: verbatim, except the push arm drops `main-push-duplicate-skip.sh` and the step env
    drops `GH_TOKEN`/`MERGE_SHA`
  - the verification step: `id: gate`, flag-guarded
  - the verdict step: `if: always()`, env values `${{ steps.… }}`, and the exact
    `env -i PATH="$PATH" HOME="$HOME" GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}" bash scripts/vendor-pin-gate-verdict.sh …`
    run line
  - no `concurrency:` block anywhere, and rewrite the header comment
- [x] 3.2 `.github/workflows/apply-rundevoo-infra.yml`:
  - the collapsed `rundevoo-destroy-required` job: `if: github.event_name == 'pull_request' ||
    github.event_name == 'merge_group'`, permissions contents/pull-requests read, timeout 15, plan step
    `id: gate`
  - every heavy step guarded
    `github.event_name == 'pull_request' && steps.filter.outputs.rundevoo == 'true'` (D2)
  - checkout `persist-credentials: false` (D3); verdict under `env -i` (D1)
  - transplanted step text and indentation byte-identical; in-`run:` comments untouched (AC5)
  - `preflight`: `if:` push/dispatch
  - move `concurrency:` onto `jobs.apply`, byte-identical group
- [x] 3.3 `.github/workflows/apply-sentry-infra.yml`: the same as 3.2, plus permissions
  contents/actions/pull-requests read and timeout 15. The sweep step `if:` becomes
  `failure() && github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'`. Audit
  every `always()`/`failure()` step. Also rewrite the push-`paths:` comment ("via the detect-changes
  regex below").
- [x] 3.4 Add a 4-line orientation comment at the head of each collapsed job, plus a #8020-style
  timeout headroom comment.
- [x] 3.5 Parse each file with YAML, and run `actionlint` if available.
- [x] 3.6 Re-run the Phase 1.2 and 1.3 suites (GREEN). Run the 1.4 transplant comparison (expect
  identical, apart from the named differences).

## Phase 4 — Ledgers, comments, ADRs

- [ ] 4.1 `scripts/pr-fanout-ledger.txt`: job counts 3/3/1; rewrite the text and keep the
  `no cancel:` clause (A5).
- [ ] 4.2 `plugins/soleur/test/pr-fanout-ledger.test.sh`:
  - delete the two `EXEMPT` keys
  - re-derive the B-A8-2 count by running the suite
  - retarget the B-A8-10 mutant to an in-scope workflow
  - update the full literal census in plan Per-workflow edits: the sixth key; `5 exemption checks`;
    `all five` / `exactly five times`; `exactly 5 stale-exemption lines` and its `"5"`; the
    `exact-five count`; the `214`/`134` MIN_CASES defaults
- [ ] 4.3 Comment and text sweep:
  - `scheduled-sentry-alert-drift.yml`: the header comment and both printfs
  - the `scripts/sentry-alert-live-fidelity.sh` header
  - the `cancel-superseded-pr-runs.yml` header

  Do NOT edit anything under `apps/web-platform/**`.
- [ ] 4.4 Run `soleur:architecture`:
  - append the ADR-032 amendment (2026-12-18, #14320). It covers:
    - the `== 'true'` polarity inversion, correcting the stale #8450 sentence
    - the event-literal job `if:`
    - `env -i` on the verdict
    - the no-same-group deadlock note
    - "not an ADR-276 stage"
  - append one prose-only ADR-216 addendum line retiring the two A8 exemption keys

## Phase 5 — Follow-through probe

- [ ] 5.1 Create `scripts/followthroughs/required-check-single-hop-14320.sh`:
  - floor from the committer time of the commit that added it (refuse shallow and non-repo
    checkouts)
  - 5 runs per (workflow, event) cell
  - asserts P1 only
  - exit codes 0/1/2/3/78 with `DEADLINE_DAYS=14` (D6)
  - follows the `ci-push-dedupe-soak-9512.sh` template
- [ ] 5.2 Create `scripts/followthroughs/required-check-single-hop-14320.test.sh`:
  - fake `gh` on PATH, an injected clock and floor
  - fixture rows for Guard 2 rows 1-5 and 2b-2e
  - an `env -i` run row

  Register it with a `run_suite` line plus the two TSV rows and an `AFFECTED_*` array, and add 2
  CODEOWNERS lines.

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
  - `test-sentry-ac17-derived-counts.sh`
  - `test-sentry-alert-drift-workflow.sh`
  - `test-destroy-guard-sentry-scope-guard.sh`
  - `test-main-duplicate-skip.sh`
  - `plugins/soleur/test/r2-p4-fence.test.sh`
  - `plugins/soleur/test/terraform-drift-sentry-leg.test.sh`
  - `scripts/test-all-affected.test.sh` and `scripts/lint-orphan-test-suites.sh`
  - the three verdict suites
  - `test-single-job-required-gates.sh`
  - the follow-through `.test.sh`
- [ ] 6.4 `python3 scripts/lint-workflow-local-action-checkout.py` and
  `python3 scripts/lint-workflow-step-env-refs.py`.
- [ ] 6.5 The residual-job grep (Phase 5 of the plan) returns nothing. AC10: the ruleset, required
  checks, canonical JSON and bounds TSV are not in the diff.
- [ ] 6.6 CI's required `test` check on the pushed head. Record the local runtimes of the two new
  suites in the PR body (AC17).

## Phase 7 — Ship-time items

- [ ] 7.1 PR body:
  - the merge-effect first line: the rundevoo apply, the routine plugin release from
    `version-bump-and-release.yml`, and vendor-pin's push run
  - `Closes #14320`
  - `## Required-check latency (before / after)` with the six BEFORE rows and the AFTER method
  - the decision-challenges table
- [ ] 7.2 File the follow-through tracker with the directive
  `<!-- soleur:followthrough script=scripts/followthroughs/required-check-single-hop-14320.sh earliest=<merge+1d> secrets=GH_TOKEN -->`,
  the `follow-through` label, and a checklist item carrying the exact
  `decompose-check-latency-14041.sh --sample 30` command for the comparable AFTER rows.
- [ ] 7.3 File the deferral issue listing every comment-only stale mention in the plan's
  "Deliberately not edited" list:
  - the sentry README and `issue-alerts.tf`
  - the `apps/web-platform/**` comments
  - the in-`run:` detect comments
  - the other script and test comments
- [ ] 7.4 Post-merge (AC18): the push run of `apply-rundevoo-infra.yml`, where `preflight` runs,
  `apply` succeeds with `No changes.`, and `rundevoo-destroy-required` does not run.
- [ ] 7.5 AC16: in this PR's own `pull_request` runs the slow path is green; in its `merge_group`
  run the fast path is green with one non-skipped job per workflow.
