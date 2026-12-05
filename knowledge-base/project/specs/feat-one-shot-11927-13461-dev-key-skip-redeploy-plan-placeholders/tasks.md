# Tasks — feat-one-shot-11927-13461-dev-key-skip-redeploy-plan-placeholders

Plan: `knowledge-base/project/plans/2026-12-05-feat-dev-key-skip-redeploy-pr-plan-placeholders-plan.md`.
Closes #11927 and #13461 (PR body). Rulings: `decision-challenges.md` in this directory.
No local test batteries: CI is the gate. No dispatch, apply, Doppler write or secret read.

## 1. #11927 suite first (RED)

- [ ] 1.1 `apps/web-platform/infra/key-rotate-workflow.test.sh`: `TOKENS` gains `rotate_ok_no_redeploy`. Update B22b, C0.1 and D6.11, deriving each count from the suite's own definition.
- [ ] 1.2 Pin the `KK_NO_REDEPLOY_KEYS` literal. Add invariant rows: members are in `KK_KEYS`, members have only `soleur`/`dev` copies, and every other key gets `run_redeploy=true`.
- [ ] 1.3 Layer A: move `ROT` to `inngest_manual_trigger_secret_prd` and add `ROT_DEV` (redeploy and clear skipped, notify runs). Update `matrix.expected`.
- [ ] 1.4 C2.1: dev key gets `run_redeploy=false`, plus a prd twin that gets `true`. Apply rows: the dev green token comes only after the post-state checks. C4.17 dev/prd twins.
- [ ] 1.5 Notify rows: the dev close, the prd plus token case filing `job_cancelled`, and the `rr=failure` case filing.

## 2. #11927 implementation (GREEN)

- [ ] 2.1 `scripts/key-rotate.sh`: add the `KK_NO_REDEPLOY_KEYS` array and `kk_no_redeploy`, and add the token to `KR_VERDICT_TOKENS`.
- [ ] 2.2 `kk_cmd_guard`: compute `run_redeploy` from the column and add the summary skip line.
- [ ] 2.3 `kk_cmd_apply`: emit the `rotate_ok_no_redeploy` `kr_ok` as its last act. Add the dev all-absent recovery line.
- [ ] 2.4 `kk_degrade`: delete the dev `rotated_redeploy_failed` arm.
- [ ] 2.5 `kr_cmd_notify`: add the key-bound close arm after the `rotate_ok` arm.
- [ ] 2.6 Header comments in the `key-rotate.sh` usage block and in `key-rotate.yml`. No trio-family spelling and no Doppler read text.

## 3. #11927 docs

- [ ] 3.1 Runbook `key-rotation.md`:
  - intro;
  - key table;
  - Dispatch order step 2, plus the new prd-class first-run step;
  - a Refusals/Verdicts row for the new token (refer to sibling tokens by role only);
  - the Verdicts prose;
  - the `rotated_redeploy_failed` row;
  - the Residuals.
- [ ] 3.2 ADR-317: add "Amendment (2026-12-05, Closes #11927)" and inline pointers on F3 and on the 2026-12-01 bullet.

## 4. Probe retirement

- [ ] 4.1 `git rm` both `scripts/followthroughs/health-colo-capture-12846*` files.
- [ ] 4.2 `scripts/test-all.sh`: delete the `run_suite` line and its 4-line comment. `scripts/lib/test-affected-paths.sh`: delete the block and its 2-line comment.
- [ ] 4.3 `origin-tls-strict-flip.md` Deadline paragraph: rewrite in the past tense (#13003 PASS 2026-12-01, probe retired). Do not use the probe's file name.

## 5. #13461

- [ ] 5.1 Create `apps/web-platform/infra/tests/pr-plan-inert.tfvars` with a header comment and the four values (CTO 3(i)). It must be `terraform fmt`-clean.
- [ ] 5.2 `infra-validation.yml` plan step: add the conditional `VAR_ARGS+=(-var-file=tests/pr-plan-inert.tfvars)`. Make no `--preserve-env` change and add no trio spelling.
- [ ] 5.3 Create `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` with rows 1-6, the Guard 1 mutation rows and the floor/harness rows. It must have no literal read shape.
- [ ] 5.4 `scripts/lib/test-affected-paths.sh`: add the `AFFECTED_APPS_WEB_PLATFORM_INFRA_*` block for the new suite.

## 6. Finish

- [ ] 6.1 Sync with `main`, then regenerate the manifests last:
  - `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`
  - `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`
- [ ] 6.2 AC-2.1 census: `git grep -n 'health-colo-capture-12846' -- ':!knowledge-base/project/'` is empty. AC-1.7 and AC-3.3 diff greps are empty.
- [ ] 6.3 PR body:
  - first line states the merge effect (routine push apply, no `.tf` change);
  - `Closes #11927` and `Closes #13461`;
  - a `## Changelog` section;
  - `semver:patch`.
- [ ] 6.4 CI evidence:
  - this PR's `plan (apps/web-platform/infra)` job is green with no change attributable to the three variables;
  - the trio census, the orphan-suite lint, gitleaks and `key-rotate-workflow` are green.
