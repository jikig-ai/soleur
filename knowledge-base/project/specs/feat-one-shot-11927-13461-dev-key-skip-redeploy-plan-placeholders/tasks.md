# Tasks — feat-one-shot-11927-13461-dev-key-skip-redeploy-plan-placeholders

Plan: `knowledge-base/project/plans/2026-12-05-feat-dev-key-skip-redeploy-pr-plan-placeholders-plan.md` (deepened 2026-12-05).
The PR body closes #11927 and #13461. Rulings 1a-1h, 3, 3(i)-(iii), item 2 and F1-F13 are recorded in `decision-challenges.md`
in this directory.

Limits for the work phase:

- No local test batteries: CI is the gate.
- No workflow dispatch, no production apply, no Doppler write, no secret read.

## 1. #11927 suite first (RED)

- [ ] 1.1 Counts:
  - `TOKENS` gains `rotate_ok_no_redeploy`;
  - B22b and C0.1 go to 38, and D6.11 to 24;
  - fix the stale descriptions in B22 ("35") and D6.11 ("23 of the 37").
  Re-derive every count from the suite's own definition.
- [ ] 1.2 Update the existing rows this change breaks:
  - C3.2: per-key expected verdict;
  - C3.6b and C5.2;
  - D1.2d, D1.3a, D1.3b, D1.4a, D1.4b, D3.8b, D3.8c, D3.8k and D1.5a now expect `applied:rotate_ok_no_redeploy`;
  - the B37b label;
  - sweep every dev-key apply row that expects exit 0, and every dev-key `verdict_of` row.
- [ ] 1.3 Pin the `KK_NO_REDEPLOY_KEYS` literal. Add invariant rows:
  - every member is in `KK_KEYS`;
  - every member has at least one copy, and all its copies are `soleur`/`dev`;
  - a sourced 7-key `kk_no_redeploy` row, plus `""` and a `_x` near-miss;
  - a temporary `KK_COPIES` with a prd copy on a listed key: the helper returns 1 and the guard refuses `internal_error`.
- [ ] 1.4 Guard rows:
  - C2.14 dev loop: `run_redeploy=false`;
  - C2.13b and C2.12b: `true`;
  - take the lists from the suite's literals and derive the count 4;
  - C2.1 checks the skip line;
  - one plan-mode C2 row (F10).
- [ ] 1.5 Layer A: move `ROT` to the prd key. Add `ROT_DEV`, deriving `run_redeploy` from the C2.1 guard run:
  - approve and apply run;
  - redeploy and clear are skipped;
  - notify runs;
  - add it to `matrix.expected`.
- [ ] 1.6 Apply rows:
  - in the dev green case, exactly one `verdict=` line;
  - in C5.1 and C5.4, exactly one `verdict=` line (the refusal) and zero green tokens;
  - C4.17 dev and prd twins.
- [ ] 1.7 Notify rows (a)-(h) from plan Phase 2 step 8. Each row asserts the created log, the closed log and the rc.

## 2. #11927 implementation (GREEN)

- [ ] 2.1 `scripts/key-rotate.sh`:
  - the `KK_NO_REDEPLOY_KEYS` array;
  - `kk_no_redeploy`, with the runtime copies check (F1);
  - `kk_no_redeploy_listed`;
  - the token in `KR_VERDICT_TOKENS`.
- [ ] 2.2 `kk_cmd_guard`:
  - `run_redeploy` from `kk_no_redeploy`;
  - an `internal_error` refusal when the dispatched key is listed but fails the check;
  - the summary line in both modes.
- [ ] 2.3 `kk_cmd_apply`: emit `kr_ok rotate_ok_no_redeploy` as its last act, and add the dev all-absent recovery line.
- [ ] 2.4 `kk_degrade`: delete the dev `rotated_redeploy_failed` arm.
- [ ] 2.5 `kr_cmd_notify`:
  - the key-bound close arm;
  - the F2 exclusion;
  - the F4 sentence;
  - the F3 `return 1`;
  - the NOTIFY comment.
- [ ] 2.6 Comments in the file header and usage block of `key-rotate.sh`, and in `key-rotate.yml`. No trio-family spelling and no
  Doppler read text.

## 3. #11927 docs

- [ ] 3.1 Runbook `key-rotation.md`:
  - the intro;
  - the key table (drop "rehearsal of the route's last leg");
  - Dispatch order step 2, plus the F12 override paragraph (cite the PR number, never "this PR");
  - the Refusals/Verdicts row (refer to sibling tokens by role);
  - the Verdicts prose, with the F3 and F4 lines;
  - the `rotated_redeploy_failed` row;
  - the Residuals.
- [ ] 3.2 ADR-317: add the "Amendment (2026-12-05, Closes #11927)" section, including F1-F4, and two inline pointers. Make no
  Consequences edit.

## 4. Probe retirement

- [x] 4.1 `git rm` both `scripts/followthroughs/health-colo-capture-12846*` files.
- [x] 4.2 Delete the `scripts/test-all.sh` `run_suite` line and its 4-line comment. Delete the `scripts/lib/test-affected-paths.sh`
  block and its 2-line comment.
- [x] 4.3 `origin-tls-strict-flip.md` Deadline paragraph: rewrite it in the past tense, citing tracker #13003 (PASS, 2026-12-01)
  and the probe's retirement. Do not use the probe's file name.

## 5. #13461

- [ ] 5.1 `apps/web-platform/infra/.gitignore`: add exactly `!tests/pr-plan-inert.tfvars`.
- [ ] 5.2 Create `apps/web-platform/infra/tests/pr-plan-inert.tfvars`:
  - a header comment, including the F11 sentence;
  - the four values from CTO 3(i);
  - `fmt`-clean;
  - then confirm `git ls-files --error-unmatch` succeeds.
- [ ] 5.3 `infra-validation.yml`:
  - in the plan step, the root-keyed, fail-closed `-var-file`, as the last `VAR_ARGS` element (F5, F13);
  - add `apply-deploy-pipeline-fix.yml`, `bastion-host-create.yml` and `bastion-host-replace.yml` to `pull_request.paths` (F8);
  - no `--preserve-env` change and no trio spelling.
- [ ] 5.4 Create `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`:
  - rows 1-7;
  - the Guard 1 mutations, applied to temporary copies;
  - the harness rows;
  - the tracked-file floor;
  - no literal read shape.
  Add no `AFFECTED_*` block for it (F7).
- [x] 5.5 F6 (#13587): file the neutral tracking issue (a names-only check outside pull_request, current infra milestone). Cite its number
  in the plan's residual and in the PR body. Do not describe any Doppler hypothesis in it.

## 6. Finish

- [ ] 6.1 Sync with `main`, then regenerate the manifests last:
  - `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`
  - `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`
- [ ] 6.2 Run the AC greps:
  - AC-2.1 census is empty;
  - AC-1.7 and AC-3.3 (added lines only) are empty;
  - AC-2.2 `--numstat` shows 0 added, 1 deleted;
  - the AC-1.8 grep counts match.
- [ ] 6.3 PR body:
  - first line states the merge effect (the routine push apply; no `.tf` change);
  - `Closes #11927` and `Closes #13461`;
  - a `## Changelog` section;
  - `semver:patch`;
  - the F6 issue number.
- [ ] 6.4 CI evidence:
  - the `plan (apps/web-platform/infra)` job is green, with no update or replace attributable to the variables (AC-3.2);
  - the trio census, orphan-suite lint, gitleaks, `key-rotate-workflow` and `pr-plan-inert-tfvars` checks are green.
