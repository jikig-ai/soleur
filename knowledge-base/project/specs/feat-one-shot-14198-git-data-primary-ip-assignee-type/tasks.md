# Tasks: fix-git-data-primary-ip-assignee-type (#14198)

Plan: `knowledge-base/project/plans/2026-12-14-fix-git-data-primary-ip-assignee-type-plan.md`
Decision challenges: `knowledge-base/project/specs/feat-one-shot-14198-git-data-primary-ip-assignee-type/decision-challenges.md`

## Phase 1: RED — Guard 7 & Untaint Helper Tests

- [ ] 1.1 Update Guard 7 (`gitDataPrimaryIpViolations` and `GD7-2`) in `plugins/soleur/test/terraform-target-parity.test.ts` (lines 14863–14941, keeping `TEST_FLOOR = 578` unchanged)
  - [ ] 1.1.1 Remove `["assignee_type", '"server"']` from the required scalar loop and add explicit absence check `if (/^\s*assignee_type\s*=/m.test(body)) v.push("the primary IP sets assignee_type");`
  - [ ] 1.1.2 Replace the literal `ignore_changes` regex with the single-assignment exact 2-member set parser (`icDecls.length === 1 && icLists.length === 1`, strip at most one trailing comma, exact set `{"assignee_id", "assignee_type"}`)
  - [ ] 1.1.3 Add temporary step-order pin via `parseYaml(applyJob)` asserting `Terraform init` < `Untaint git-data primary IP if tainted (#14198)` < `Terraform plan (allow-list, non-SSH resources only)`, `if === undefined`, `continue-on-error === undefined`, `working-directory === "${{ env.INFRA_DIR }}"`, and non-comment `run` invoking `bash ... untaint-git-data-primary-ip.sh`
  - [ ] 1.1.4 Expand `GD7-2` with RED rows (`assignee_type = "server"`, `[assignee_id]`, `[assignee_type]`, `[assignee_id, assignee_type, location]`, `[assignee_id, assignee_id]`, `[]`, `[assignee_id, , assignee_type]`, duplicate `ignore_changes = all`, untaint step deleted, `movedAfterPlan` via `extractStep` + `sub`) and must-PASS non-canonical assertions (`[assignee_type, assignee_id]` and multi-line trailing-comma array)
  - [ ] 1.1.5 Run `bun test plugins/soleur/test/terraform-target-parity.test.ts` and confirm RED before implementation
- [ ] 1.2 Create `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` (`chmod +x`) covering all 20 behavioral, failure, security, and non-canonical cases under `bash --noprofile --norc -e`
  - [ ] 1.2.1 Include byte-identical `assert_fixture_dir()` (`plugins/soleur/test/test-helpers.sh:399-408`), `STUB_CALLS` stubbing of `terraform`, zero `.github/workflows/` reads, ADR-193 instrument self-test, accounting conservation (`PASS + FAIL == CASES`), and literal `UNTAINT_MIN_CASES=20` immediately above `if`
  - [ ] 1.2.2 Run `bash apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` and confirm RED before `untaint-git-data-primary-ip.sh` exists

## Phase 2: GREEN — HCL Fix, Guarded Untaint Script & Workflow Wiring

- [ ] 2.1 Edit `apps/web-platform/infra/git-data-primary-ip.tf`
  - [ ] 2.1.1 Remove `assignee_type = "server"` (line 24)
  - [ ] 2.1.2 Update `lifecycle.ignore_changes` from `[assignee_id]` to `[assignee_id, assignee_type]`
  - [ ] 2.1.3 Update header comments (lines 14–16) explaining `hetznercloud/hcloud` `1.63.0` behavior (`"unassigned"` until server attachment via `git_data_host_replace`)
- [ ] 2.2 Create `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` (`chmod +x`)
  - [ ] 2.2.1 Start with `#!/usr/bin/env bash`, `set -euo pipefail`, immediate xtrace exit-78 refusal (`PROLOGUE_MAX_CMDS = 0`), and `$# -ne 0` exit-64 refusal
  - [ ] 2.2.2 Allocate atomic `0600` tempfile via `umask 077`, validated absolute `export TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"`, `mktemp -t untaint-git-data-primary-ip.XXXXXXXX`, and `if`-guarded `cleanup()` trap (`EXIT`, `INT` exit 130, `TERM` exit 143)
  - [ ] 2.2.3 Wrap literal `terraform state pull` and `terraform untaint -no-color hcloud_primary_ip.git_data_v4` with `timeout "${TF_CMD_TIMEOUT_S:-15}"`; redirect `jq` stderr to `/dev/null`; enforce root-managed v4 JSON, `\A...\z` numeric `id` & strict `0-255` IPv4 `ip_address`, `soleur-git-data-ipv4`, `ipv4`, `auto_delete == false`, `delete_protection == true`, `labels["soleur-role"] == "git-data"`, non-deposed, non-indexed; log fire-path/outcome lines; clean `./errored.tfstate` on untaint failure under `CI=true`
- [ ] 2.3 Edit `.github/workflows/apply-web-platform-infra.yml` to add step `Untaint git-data primary IP if tainted (#14198)` (`working-directory: ${{ env.INFRA_DIR }}`, `timeout-minutes: 1`, `run: bash "${GITHUB_WORKSPACE}/apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh"`) strictly between `Terraform init` and `Terraform plan (allow-list, non-SSH resources only)`
- [ ] 2.4 Add `###` rationale subsection under `## apply` in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` (with NO `# Rationale:` pointer in `.github/workflows/apply-web-platform-infra.yml`)

## Phase 3: Guard Registration, Manifests & Verification

- [ ] 3.1 Promote `apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` in the single canonical `PROMOTED_FILES=` assignment at `scripts/guard-vacuity-floor.test.sh:1255` with a grounds comment above it
- [ ] 3.2 Regenerate infra shard manifests via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (updates `apps/web-platform/infra/suite-durations.tsv` and `apps/web-platform/infra/suite-shard-legs.tsv`)
- [ ] 3.3 Stage new tracked scripts (`git add apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`) and run all affected local verification gates:
  - [ ] 3.3.1 `bun test plugins/soleur/test/terraform-target-parity.test.ts`
  - [ ] 3.3.2 `bun test plugins/soleur/test/workflow-file-size.test.ts`
  - [ ] 3.3.3 `bun test plugins/soleur/test/web-host-escrow-preflight-census.test.ts`
  - [ ] 3.3.4 `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`
  - [ ] 3.3.5 `bash plugins/soleur/test/fixture-relative-assert.test.sh && bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
  - [ ] 3.3.6 `bash apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
  - [ ] 3.3.7 `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - [ ] 3.3.8 `bash tests/scripts/test-destroy-guard-counter-web-platform.sh && bash tests/scripts/test-preapply-entrypoint-gate.sh && bash tests/scripts/test-git-data-host-replace-gate.sh && bash tests/scripts/test-jump-holder-gate.sh`
  - [ ] 3.3.9 `bash scripts/guard-vacuity-floor.test.sh && bash scripts/workflow-consumer-suites.sh --census-check && bash scripts/lint-orphan-test-suites.sh`
  - [ ] 3.3.10 `shellcheck apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
  - [ ] 3.3.11 `python3 scripts/lint-workflow-errexit-capture.py .github/workflows/apply-web-platform-infra.yml && python3 scripts/lint-workflow-run-body-syntax.py .github/workflows/apply-web-platform-infra.yml && python3 scripts/lint-workflow-step-env-refs.py .github/workflows/apply-web-platform-infra.yml`
  - [ ] 3.3.12 `python3 scripts/lint-shell-capture-exit.py apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh && python3 scripts/lint-shell-trace-credential-refusal.py apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh && python3 scripts/lint-trap-tempfile-ownership.py apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
  - [ ] 3.3.13 `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md && python3 scripts/lint-encryption-posture.py && terraform -chdir=apps/web-platform/infra fmt -check git-data-primary-ip.tf`
  - [ ] 3.3.14 Verify CI's required checks are green on the pushed PR head

## Phase 4: Follow-Up Issue & Post-Merge Convergence

- [ ] 4.1 File tracked follow-up issue (`domain/engineering`, `chore`, `priority/p2-medium`, milestone `Post-MVP / Later`) to delete all 6 temporary recovery artifacts (`untaint-git-data-primary-ip.sh`, `untaint-git-data-primary-ip.test.sh`, pre-plan step in `apply-web-platform-infra.yml`, temporary Guard 7 step pin + mutation rows in `terraform-target-parity.test.ts`, `PROMOTED_FILES` + shard manifest entries, and temporary `###` runbook subsection) once `Apply web-platform infra` converges green on `main`
- [ ] 4.2 Verify post-merge `Apply web-platform infra` run on `main` reaches `conclusion == "success"` and prints `**git-data primary IPv4:** 5.222.97.125` in the step summary
