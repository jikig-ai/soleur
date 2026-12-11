# Tasks: fix Sentry alert trigger-condition group (#13559)

Plan: `knowledge-base/project/plans/2026-12-04-fix-sentry-alert-trigger-condition-group-plan.md`

## Phase 1: RED tests

- [x] 1.1 `tests/scripts/test-sentry-alert-adoption-guards.sh`: add the `_trow` fixture builder (synthesized; real
  element shape: one non-null key per element, lifecycle keys as `{}`, other keys `null`; real create
  `after_unknown` `{"id":true,"monitor_ids":[false],"trigger_conditions":[]}` by default) and rows G5-1..G5-10 and
  G5-P1..G5-P5 of the plan's Guard Contract; RED rows assert the finding-line regex, not a bare key; register each in
  the run list; bump `EXPECTED_TESTS` (70 today).
- [x] 1.2 Run `bash tests/scripts/test-sentry-alert-adoption-guards.sh`: G5-1..8 fail against the unmodified
  tripwire, G5-9, G5-10 and G5-P1..P5 pass. Commit the rows alone; note the failing count for the PR body.
- [x] 1.3 `apps/web-platform/test/sentry-dsar-workspace-source-alert-op-contract.test.ts`: empty-trigger assertion
  that parses `[]` on one or several lines, no `legacy_trigger_conditions`, reference `[]`/`single`; negative
  controls: art17 set, deleted trigger line, legacy `every_event`; must-PASS multi-line `[]`. Confirm RED against the
  current `.tf` (7 passing today).

## Phase 2: GREEN

- [x] 2.1 `scripts/sentry-issue-alert-create-tripwire.sh`: Guard 5 (header rewrite incl. guard map and
  provider-bump note, own `sentry_alert trigger-group guard (Guard 5):` prefix, jq pass in the `|| { ...; exit 1; }`
  shape reading `after_unknown.trigger_conditions` only and `after` only, early-exit PASS test extended with Guard
  5's variable, remedy pointing to the README section, PASS line naming all checks). The jq sketch in the plan's
  Guard 5 Research Insights is the starting point.
- [x] 2.2 `apps/web-platform/infra/sentry/issue-alerts.tf`: dsar block `trigger_conditions = []` + comment rewrite;
  art17 `(2026-12-04, #13559)` pointer paragraph. Nothing else in the file.
- [x] 2.3 `apps/web-platform/infra/sentry/alert-reference.json`: dsar key `triggerConditions: []`,
  `triggerLogicType: "single"`, produced by the projection over a synthesized `planned_values` document.
- [x] 2.4 `apps/web-platform/infra/sentry/README.md`: section "Trigger conditions Sentry accepts (#13559)".
- [x] 2.5 `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`: one sentence (resolve, never
  archive; confirm re-enqueue in `dsar_export_jobs`).
- [x] 2.6 `scripts/sentry-alert-live-fidelity.sh`: Guard 5 exception clause in the final remedy line.
- [x] 2.7 Re-run the adoption-guards suite, `tests/scripts/test-sentry-alert-reference-gate.sh`,
  `test-sentry-alert-live-fidelity.sh`, `test-sentry-alert-drift-workflow.sh`, `bash scripts/test-all.sh --affected`,
  both op-contract vitest files, `terraform fmt -check` and `terraform validate` (`init -backend=false`).
  (2026-12-06: run locally except `test-all.sh --affected`, which the operator delegated to CI; it is owed
  when the PR is marked ready. The PR body's Test plan records the suite counts.)

## Phase 3: PR-time proof and compliance note

- [x] 3.1 Push; `plan_pr` shows one `sentry_alert` create (dsar), zero updates/deletes, tripwire PASS counting
  Guard 5, reference gate PASS. (Run 47580482430; see plan P5.)
- [x] 3.2 `knowledge-base/legal/compliance-posture.md` #13366 row: append the dated gap note linking the #13559
  verification comment.
- [x] 3.3 PR body: `Ref #13559`, `Ref #13563` (no `Closes` for #13559); the RED-first failing count;
  `gh pr view 13561 --json closingIssuesReferences` returns `[]`. (See plan P9.)

## Phase 4: Post-merge (automated)

- [ ] 4.1 Push-triggered apply green; AC17 clean; live-fidelity clean; `apply-web-platform-infra.yml` run of the
  same merge commit green.
- [ ] 4.2 Read-only GET of the live dsar workflow: triggers `[]`, frequency 48, enabled, single `op` filter; note
  `dateCreated`.
- [ ] 4.3 Gap count (window 2026-12-04T14:57Z to `dateCreated`); non-zero opens an operator-assigned
  `action-required` issue with job ids and Art. 12(3) deadlines.
- [ ] 4.4 Post the verification on #13559 (the workflow closes it on the green apply); reopen on a failed check.
- [ ] 4.5 On a refused `[]` create: revert the PR, keep #13559 open, run 4.3 with window end = now after every
  failed apply, re-plan under #13563 with option (A).
