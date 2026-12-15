# Tasks — `feat-one-shot-14200-remove-untaint-recovery`

Derived from `knowledge-base/project/plans/2026-12-15-chore-remove-untaint-git-data-primary-ip-plan.md` (Issue #14200).

## Phase 1: Remove Temporary Recovery Artifacts & Update Guard 7 / Registry / Runbook

- [ ] 1.1 Delete temporary untaint helper and its unit suite via `git rm`:
  - `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`
  - `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
- [ ] 1.2 Edit `.github/workflows/apply-web-platform-infra.yml` to remove lines `394-400` (`# (#14198)` comment + step `Untaint git-data primary IP if tainted (#14198)` + trailing blank line), keeping `Terraform init` and `Terraform plan (allow-list, non-SSH resources only)` untouched.
- [ ] 1.3 Edit `plugins/soleur/test/terraform-target-parity.test.ts` to remove `isPlainRecord` (`:15188-15190`), `UNTAINT_STEP_CACHE` (`:15191`), `untaintStepViolations` (`:15192-15246`), its call `v.push(...untaintStepViolations(applyJob));` (`:15296`), the 10 `GD7-2` untaint-only scaffolding lines (`:15330-15339`), and the 12 temporary untaint `GD7-2` rows (`:15362-15373`); verify permanent Guard 7 checks (`assignee_type` absence, exact `{assignee_id, assignee_type}` `ignore_changes` set, `stripHclAllComments`, `gitDataIpBody`, `prevent_destroy`, `public_net`, summary output), all 25 permanent `GD7-2` rows + 3 must-PASS controls, and `TEST_FLOOR = 595` remain intact.
- [ ] 1.4 Edit `scripts/guard-vacuity-floor.test.sh` to remove `|apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` from `PROMOTED_FILES` (`:1260`) and annotate `:1250` inline as retired per PR `#10966` / `#10112` precedent (`:575-576`), preserving the single-site pin (`:1261`) and leaving `MIN_FIRING_SUITES=80`, `MAX_DEFERRED=47`, and `MIN_CONSERVING=34` untouched.
- [ ] 1.5 Edit `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` to delete lines `1436-1439` (``### Temporary pre-plan untaint for `hcloud_primary_ip.git_data_v4` (#14198, CTO ruling T1)``).
- [ ] 1.6 Commit Phase 1 removals on branch `feat-one-shot-14200-remove-untaint-recovery` so `HEAD` no longer lists `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` (required because `apps/web-platform/infra/run-registered-suites.sh --enumerate` reads `git ls-tree -r --name-only HEAD`).

## Phase 2: Regenerate Infra Shard Manifests

- [ ] 2.1 Run `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` from the worktree root.
- [ ] 2.2 Verify `git diff apps/web-platform/infra/suite-durations.tsv apps/web-platform/infra/suite-shard-legs.tsv` removes only the single `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` row in each TSV with zero other row or header changes.
- [ ] 2.3 Commit the regenerated `apps/web-platform/infra/suite-durations.tsv` and `apps/web-platform/infra/suite-shard-legs.tsv`.

## Phase 3: Affected Verification & Lint Gates

- [ ] 3.1 Run affected Bun test suites:
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
  - `bun test plugins/soleur/test/workflow-file-size.test.ts`
  - `bun test plugins/soleur/test/web-host-escrow-preflight-census.test.ts`
  - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`
- [ ] 3.2 Run affected infra / workflow / registry shell guards:
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash tests/scripts/test-destroy-guard-counter-web-platform.sh`
  - `bash tests/scripts/test-preapply-entrypoint-gate.sh`
  - `bash tests/scripts/test-git-data-host-replace-gate.sh`
  - `bash tests/scripts/test-jump-holder-gate.sh`
  - `bash .github/scripts/test/test-infra-suite-registration.sh`
  - `bash .github/scripts/test/test-tf-init-retry.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/workflow-consumer-suites.sh --census-check`
- [ ] 3.3 Run static workflow/runbook linters and AC6/AC7 checks:
  - `python3 scripts/lint-workflow-errexit-capture.py --root .`
  - `python3 scripts/lint-workflow-run-body-syntax.py .github/workflows/apply-web-platform-infra.yml`
  - `python3 scripts/lint-workflow-step-env-refs.py .github/workflows/apply-web-platform-infra.yml`
  - `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`
  - AC6 residual check: `git grep -E 'untaint-git-data-primary-ip|Untaint git-data primary IP|untaintStepViolations|UNTAINT_STEP_CACHE' -- ':!knowledge-base/project/plans/' ':!knowledge-base/project/specs/' ':!knowledge-base/project/learnings/' ':!scripts/guard-vacuity-floor.test.sh'` returns 0 matches AND `grep -n 'untaint-git-data-primary-ip' scripts/guard-vacuity-floor.test.sh | grep -vE '^[0-9]+:#'` returns 0 matches.
  - AC7 check: `git diff origin/main -- apps/web-platform/infra/git-data-primary-ip.tf` returns empty.
- [ ] 3.4 Verify CI's required `test` / `guards` / `infra-validation` checks pass on the pushed PR head before merge.
