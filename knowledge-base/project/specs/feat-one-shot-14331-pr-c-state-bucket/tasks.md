# Tasks: #14331 PR C — PR-Readable State Bucket Cutover, ADR-320 Gate, Stateless-Plan Fixes, and F12 Wording

Plan: `knowledge-base/project/plans/2027-01-01-security-14331-pr-c-state-bucket-and-adr-320-gate-plan.md`
Branch: `feat-one-shot-14331-pr-c-state-bucket` | Draft PR: `#15124` | Tracking: `Ref #14331` (never an auto-close keyword)

## Phase 1: Backend Bucket Switches, F12 Wording, Sentry README & `r2-state-move.test.sh`

- [x] 1.1 Switch `backend "s3"` bucket to `"soleur-terraform-state-pr-readable"` and update header comment in `apps/web-platform/infra/sentry/main.tf`
- [x] 1.2 Switch `backend "s3"` bucket to `"soleur-terraform-state-pr-readable"` and update header comment in `infra/rundevoo-run/main.tf`, and update line 12 in `infra/rundevoo-run/README.md`
- [x] 1.3 Switch `data "terraform_remote_state" "sentry"` bucket to `"soleur-terraform-state-pr-readable"` and update adjacent comment in `apps/web-platform/infra/main.tf`
- [x] 1.4 Apply CTO F12 wording update and CQ-1 `output "bastion_identity_dsn"` description rewording (`"via remote state"`) in `apps/web-platform/infra/sentry/connector-identity.tf` (preserving exact whitespace on `slug = "bastion-identity"`, `value`, and `sensitive = true` for `test-bastion-host-replace-gate.sh:1825-1826`)
- [x] 1.5 Apply CTO F12 wording update to header `#` line comments of `apps/web-platform/infra/r2-soleur-account.tf` (never `/* */` block comments per `r2-soleur-account.test.sh` `L1`; leaving all 4 `cloudflare_r2_bucket` resource blocks byte-identical)
- [x] 1.6 Apply CTO F12 wording and PR C state-bucket updates in `scripts/encryption-posture-ledger.json` (`cloudflare_r2_bucket.terraform_state_pr_readable_soleur` and `r2.terraform_state_backend`, keeping valid `retrieved_on`, `pqc_status`, `symmetric_key_bits`, and zero boilerplate phrases), then verify `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/lint-encryption-posture.test.sh`
- [x] 1.7 Update `apps/web-platform/infra/sentry/README.md` (`## Authentication`, `## Local invocation`, and local-plan notes) onto Tier-B `TF_STATE_AWS_*` (`soleur-infra-privileged/prd`), keeping alert/monitor counts and `## Diagnostic rule: agent-auth-failure` untouched and avoiding `-var-file`/`*.tfvars` tokens
- [x] 1.8 Update Guard 3 in `plugins/soleur/test/r2-state-move.test.sh` (`:2459` `BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`, `:2566` `in BUCKETS`, `:2633` `soleur-terraform-state-pr-readable`), keeping `scripts/r2-state-move.sh` `SHARED_COPY_KEYS` untouched (`r2-p4-fence.test.sh` `Q1.count`) and `print_results 2893` exact

## Phase 2: `scripts/pr-stateless-plan.sh` Fixes & Tests (TDD)

- [x] 2.1 Add RED test cases and mutants to `apps/web-platform/infra/pr-stateless-plan.test.sh` (`workspace-sentry` + mutant, `module-outside-dir` head/base + mutant, `module-test-spoof` + mutant, `tftest-module-allowed` must-PASS, `modules-json-missing` dispatch-vacuity mutant, V-2 and V-3 refusal text checks) and remove redundant `root != "infra/rundevoo-run"` at line 371
- [x] 2.2 Implement all fixes in `scripts/pr-stateless-plan.sh`:
  - [x] 2.2.1 Emit `workspace = null` in the `data "terraform_remote_state" "sentry"` override block in `prepare_side()`
  - [x] 2.2.2 Add post-`init` `.terraform/modules/modules.json` check in `plan_side()` using the verified `jq -se` expression (`verdict=module_outside_dir`, root + non-spoofed `test.` exemption when no `Key == "test"` module exists, fail-closed on missing/symlink/invalid JSON; do NOT write `all(. == null)`, `args+=`, `bastion_identity_dsn`, or variable-targeted redirects)
  - [x] 2.2.3 Update `refuse_import` (V-2: `"or put a longer value on one line"`) and `backend_not_local` (V-3: `override.tf.json` and `*_override.tf.json`)
- [x] 2.3 Bump `MIN_CASES` in `apps/web-platform/infra/pr-stateless-plan.test.sh` to the exact measured assertion count and verify `bash apps/web-platform/infra/pr-stateless-plan.test.sh` (full + `--projection-only`) and `bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` pass

## Phase 3: ADR-320 Decision 4 Gate, ADR-320 Status Flip & C4 Sync

- [x] 3.1 Widen `G1h` `state_roots` in `tests/scripts/test-infra-privileged-tier-census.sh` to `STATE_WRITE_BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`
- [x] 3.2 Implement ADR-320 decision 4 gate rows in `tests/scripts/test-infra-privileged-tier-census.sh` (using a strict fail-closed `(unterminated, scrubbed)` HCL scrubber + string-brace scrubbing + indented/hyphenated label regex + `.tf.json` parsing):
  - [x] 3.2.1 `G9a`: exact PR-readable backend root set (`apps/web-platform/infra/sentry`, `infra/rundevoo-run`) and remote-state confinement (`apps/web-platform/infra` reading `web-platform/sentry/terraform.tfstate`)
  - [x] 3.2.2 `G9b`: closed `resource` and `data` allowlists for both PR-readable roots with single-address `sentry_key.bastion_identity` allowance (F12), refusing `module`/`.tf.json`/`*override.tf*`/symlinks/submodules/non-`.terraform` subdirs/unterminated block comments or heredocs (skipping non-symlink `.terraform/` for local dev), with resource floor
  - [x] 3.2.3 `G9c`: no workflow job (parsed YAML `doc`/`j.dump`, never raw text, plus non-loader composite actions `actions/*/action.yml` != `LOADER_REL`, no `reusable_caller_covered` exemption) without a literal main-only Tier-B `environment:` may name any Tier-B state credential (`TF_STATE_AWS*`, `GIT_DATA_ROOT_STATE_AWS*`, `OLD_TF_STATE_AWS*`, `SOLEUR_R2_STATE*`, case-insensitive)
- [x] 3.3 Extend `$FIX` (`:4344-5331`) with minimal compliant `sentry/main.tf`, `rundevoo-run/main.tf` (no `provider "doppler" { doppler_token = var.doppler_token_tf }`), and `data.terraform_remote_state.sentry` in `$FIX/tree/apps/web-platform/infra/main.tf`; add the complete mutation battery, empty-scan dispatch checks (`$T/empty-tf.tsv` / `$T/empty-gh.tsv`), and non-canonical must-PASS controls for `G9a`, `G9b`, `G9c`, and widened `G1h`; update `CENSUS_ROWS` (`68 -> 71`), `MUTANT_FLOOR` (`383 -> exact count`), and `FLOOR` (`973 -> exact count`), and verify `bash tests/scripts/test-infra-privileged-tier-census.sh` passes
- [x] 3.4 Update `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md` (`- Status: adopting`, decision 4 gate details + F12 single-address allowance, dated progress entry)
- [x] 3.5 Update `knowledge-base/engineering/architecture/diagrams/model.c4` line 666 and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh`

## Phase 4: Verification, Boundary Audit & O2-Gated Ship

- [x] 4.1 Run affected verification suites:
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash apps/web-platform/infra/pr-stateless-plan.test.sh` and `--projection-only`
  - `bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`
  - `bash apps/web-platform/infra/r2-soleur-account.test.sh`
  - `bash apps/web-platform/infra/git-data-root-key.test.sh`
  - `bash tests/scripts/test-bastion-host-replace-gate.sh`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/lint-encryption-posture.test.sh`
  - `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash plugins/soleur/test/c4-model-freshness.test.sh`, and `bun test apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts`
  - CI's required `test` check on the pushed head (covers `r2-state-move.test.sh` and all shards)
- [x] 4.2 Verify hard boundaries (`git diff --name-only origin/main...HEAD` has zero edits to `bastion-host.md`, `ADR-327`, `scripts/r2-state-pair.sh`, `scripts/r2-state-move.sh`, `apps/web-platform/infra/variables.tf`; zero auto-close keywords targeting `#14331`)
- [ ] 4.3 Hold merge for **Step O2** (`## Operator Holds` `O2a`/`O2b`): execute O2 under per-command typed goes, re-run `sentry-destroy-required` and `rundevoo-destroy-required` (`0/0/0`), merge PR `#15124` in the same sitting, unpause paused workflows, and verify `0/0/0` push applies on `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `apply-web-platform-infra.yml`
