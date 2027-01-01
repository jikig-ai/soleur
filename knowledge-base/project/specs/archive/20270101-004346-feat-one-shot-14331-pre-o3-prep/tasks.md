# Tasks: #14331 pre-O3 prep (`feat-one-shot-14331-pre-o3-prep`)

Plan: [2026-12-31-chore-14331-pre-o3-prep-plan.md](../../../plans/2026-12-31-chore-14331-pre-o3-prep-plan.md)
Ref: `#14331` (do **NOT** close `#14331`).

## Pre-Work Gate

- [x] **T0.** Resolve pending technical rulings P1–P4 in `decision-challenges.md` via batched CTO spawn (`soleur:engineering:cto`) before editing code/workflows/runbooks. (Ruled 2026-12-31: P1 Option A, P2 Option A, P3 Option A, P4 Option A; CPO plan sign-off APPROVED.)

## Part 1 — Remaining Old Tier-A R2 State Key Pair Readers (Pre-O3)

- [x] **T1.1** Update `scripts/capture-bastion-host-key.sh`: add xtrace refusal (`exit 78`), fetch Tier-B `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY` from `soleur-infra-privileged/prd` via `"$DOPPLER_READ" get`, scrub ambient `AWS_SESSION_TOKEN`/`AWS_PROFILE`/`AWS_DEFAULT_PROFILE`/`TF_WORKSPACE`/`TF_CLI_ARGS*` and inject Tier-B `AWS_*` into both `doppler-read.sh tf` calls, update header & backend-refusal text (preserving `terraform init` mention and emitted pin header lines verbatim).
- [x] **T1.2** Update `scripts/capture-bastion-host-key.test.sh`: extend `DOPPLER_READ` stub for Tier-B `get` calls and env assertions; update `C2` & `X3`; add `C10`, `R15a/b`, `R16a/b`, `R17a/b`; raise `FLOOR` to `38`; verify `bash scripts/capture-bastion-host-key.test.sh` passes (38/38).
- [x] **T1.3** Update `scripts/lib/doppler-read.sh` header doc comment for `tf` mode (leaving `exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"` byte-identical) and add the ambient `AWS_*` preservation row in `scripts/lib/doppler-read.test.sh` (`MIN_ROWS` `19` → `20`); verify `bash scripts/lib/doppler-read.test.sh` (20/20) and `bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` pass.
- [x] **T1.4** Update `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md` (§5c Step 1 `Credentials:` prose + Route B `Credentials.` prose and fenced `state pull` block) to use `soleur-infra-privileged/prd` `TF_STATE_AWS_*` via `--no-fallback --only-secrets`; verify `lint-infra-no-human-steps.py` and `sole-copy-drift-check.test.sh` (286/286) pass.
- [x] **T1.5** Update `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md` (Fresh create Step 3 `state pull` fenced block + quiet-window cross-reference) to use `soleur-infra-privileged/prd` `TF_STATE_AWS_*` via `--no-fallback --only-secrets`; verify `lint-infra-no-human-steps.py` passes.
- [x] **T1.6** Update `knowledge-base/engineering/operations/runbooks/vector-redeliver.md` (Break-glass callout + fenced block → `bash scripts/lib/doppler-read.sh tfapply plan`, preserving the single `admin-ip-refresh` mention); verify `lint-infra-no-human-steps.py` and `invocation-axis.test.ts` pass.
- [x] **T1.7** Update `infra/github/README.md` (all four `#8209/#9360` backend `AWS_*` callout notes, leaving the Merge queue params table untouched); verify `tests/scripts/test-audit-ruleset-bypass.sh` passes.
- [x] **T1.8** Update `plugins/soleur/skills/admin-ip-refresh/SKILL.md` (Sharp Edges bullet 2 only; YAML frontmatter `description:` byte-identical) and `plugins/soleur/skills/admin-ip-refresh/references/admin-ip-refresh-procedure.md` (Step 7 Tier-B / CI note); verify `plugins/soleur/test/components.test.ts`, `invocation-axis.test.ts`, and `devin-cloud-mode.test.ts` pass.

## Part 2 — Add 3rd Terraform State Bucket (`soleur-terraform-state-pr-readable`) to R2 Move Probes

- [x] **T2.1** Update `scripts/r2-luks-header-move.sh`: add `TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"`, `say()` token `target=soleur-tfstate-pr-readable`, `s3_req()` slot `tfstate-pr-readable`, 5th `_neg_one` target in `do_probe_scope()`, and `4-target` → `5-target` comments.
- [x] **T2.2** Update `plugins/soleur/test/r2-luks-header-move.test.sh`: add `soleur-terraform-state-pr-readable` to `reset_r2` and `LH17`, update `4-target` → `5-target` comments, raise `LH_FLOOR` `131` → `133`; verify `bash plugins/soleur/test/r2-luks-header-move.test.sh` passes (133/133).
- [x] **T2.3** Update `scripts/r2-cla-evidence-move.sh`: add `TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"`, `say()` token `target=soleur-tfstate-pr-readable`, `s3_req()` slot `tfstate-pr-readable`, 6th `_neg_one` target in `do_probe_scope()`, and `5-target` → `6-target` comments.
- [x] **T2.4** Update `plugins/soleur/test/r2-cla-evidence-move.test.sh`: add `soleur-terraform-state-pr-readable` to `reset_r2`, add `CE30b` mutation row asserting `UNEXPECTED-OPEN target=soleur-tfstate-pr-readable code=200`, update `5-target` → `6-target` comments, raise `CLA_FLOOR` `1160` → `1163`; verify `bash plugins/soleur/test/r2-cla-evidence-move.test.sh` passes (1163/1163).

## Part 3 — Replace Hardcoded `infra/rundevoo-run` Exclusion with `.pr-plan-skip`

- [x] **T3.1** Create non-empty `infra/rundevoo-run/.pr-plan-skip` explaining `rundevoo-destroy-required` (Ref `#14331`).
- [x] **T3.2** Edit `.github/workflows/infra-validation.yml`: remove `is_planned_elsewhere` definition, filter branch, and `elif` warning branch, updating the adjacent comment (preserving the column-10 `fi` terminator for `root_block()`).
- [x] **T3.3** Edit `infra/rundevoo-run/README.md` (line 28) and `infra/rundevoo-run/bootstrap.sh` (line 7 comment) so both accurately reflect `.pr-plan-skip` + `rundevoo-destroy-required`.
- [x] **T3.4** Edit `plugins/soleur/test/infra-validation-detect.test.sh`: update fixture, `TS11` (+ assert `is_planned_elsewhere` count == 0), `TS11c` (replace `is_planned_elsewhere` mutants with 3 `is_plan_skipped` sentinel mutants), `TS13`, and `TS13b` (add `infra/rundevoo-run/.pr-plan-skip`); verify `bash plugins/soleur/test/infra-validation-detect.test.sh` and `bash plugins/soleur/test/changed-path-readers.test.sh` pass.

## Verification & Hard-Boundary Checks

- [x] **T4.1** Verify zero forbidden paths in `git diff --name-only origin/main...HEAD` (zero `apps/web-platform/infra/**`, zero `bastion-host.md`, zero `ADR-327*`, zero `scripts/r2-state-pair.sh`).
- [x] **T4.2** Run cross-repo guards: `test-cf-account-migration-scope.sh`, `test-infra-privileged-tier-census.sh`, `r2-p4-fence.test.sh`, `test-web1-g2-restore-evidence-gate.sh`, `test-single-job-required-gates.sh`, `guard-vacuity-floor.test.sh`, `fixture-relative-assert.test.sh`, `bastion-ssh-host-key.test.sh`, and `technical-ruling-gate.sh`.
- [ ] **T4.3** Confirm `rundevoo-destroy-required` on the PR plans `0/0/0` and PR uses `Ref #14331` (never `Closes #14331`).
