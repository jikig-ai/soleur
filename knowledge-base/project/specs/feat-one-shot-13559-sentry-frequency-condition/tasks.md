# Tasks: fix Sentry alert trigger-condition group (#13559)

Plan: `knowledge-base/project/plans/2026-12-04-fix-sentry-alert-trigger-condition-group-plan.md`

## Phase 1: RED tests

- [ ] 1.1 `tests/scripts/test-sentry-alert-adoption-guards.sh`: add the `_trow` fixture builder (synthesized,
  provider shape: one non-null key per element, other keys `null`) and the G5 rows of the plan's Guard Contract
  (Guard 1 matrix + must-PASS rows); register each in the run list.
- [ ] 1.2 Run `bash tests/scripts/test-sentry-alert-adoption-guards.sh`; record that every G5 RED row fails against
  the unmodified tripwire and every must-PASS row passes.
- [ ] 1.3 `apps/web-platform/test/sentry-dsar-workspace-source-alert-op-contract.test.ts`: empty-trigger assertion
  that parses `[]` on one or several lines, no `legacy_trigger_conditions`, reference `[]`/`single`; negative
  controls per the plan's Guard 2 matrix. Confirm RED against the current `.tf`.

## Phase 2: GREEN

- [ ] 2.1 `scripts/sentry-issue-alert-create-tripwire.sh`: Guard 5 (header rewrite incl. guard map and
  provider-bump note, own `sentry_alert trigger-group guard (Guard 5):` prefix, jq pass in the `|| { ...; exit 1; }`
  shape, remedy pointing to the README section, PASS line naming all checks).
- [ ] 2.2 `apps/web-platform/infra/sentry/issue-alerts.tf`: dsar block `trigger_conditions = []` + comment rewrite;
  art17 `(2026-12-04, #13559)` pointer paragraph. Nothing else in the file.
- [ ] 2.3 `apps/web-platform/infra/sentry/alert-reference.json`: dsar key `triggerConditions: []`,
  `triggerLogicType: "single"`, produced by the projection over a synthesized `planned_values` document.
- [ ] 2.4 `apps/web-platform/infra/sentry/README.md`: section "Trigger conditions Sentry accepts (#13559)".
- [ ] 2.5 `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`: one sentence (resolve, never
  archive; confirm re-enqueue in `dsar_export_jobs`).
- [ ] 2.6 `scripts/sentry-alert-live-fidelity.sh`: Guard 5 exception clause in the final remedy line.
- [ ] 2.7 Re-run the adoption-guards suite, `tests/scripts/test-sentry-alert-reference-gate.sh`, both op-contract
  vitest files, `terraform fmt -check` and `terraform validate` (`init -backend=false`).

## Phase 3: PR-time proof and compliance note

- [ ] 3.1 Push; `plan_pr` shows one `sentry_alert` create (dsar), zero updates/deletes, tripwire PASS counting
  Guard 5, reference gate PASS.
- [ ] 3.2 `knowledge-base/legal/compliance-posture.md` #13366 row: append the dated gap note linking the #13559
  verification comment.
- [ ] 3.3 PR body: `Ref #13559`, `Ref #13563` (no `Closes` for #13559).

## Phase 4: Post-merge (automated)

- [ ] 4.1 Push-triggered apply green; AC17 clean; live-fidelity clean.
- [ ] 4.2 Read-only GET of the live dsar workflow: triggers `[]`, frequency 48, enabled, single `op` filter; note
  `dateCreated`.
- [ ] 4.3 Gap count (window 2026-12-04T14:57Z to `dateCreated`); non-zero opens an operator-assigned
  `action-required` issue with job ids and Art. 12(3) deadlines.
- [ ] 4.4 Post the verification on #13559 (the workflow closes it on the green apply); reopen on a failed check.
