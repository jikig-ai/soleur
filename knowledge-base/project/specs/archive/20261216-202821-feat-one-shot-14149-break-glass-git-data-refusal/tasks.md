# Tasks — `feat-one-shot-14149-break-glass-git-data-refusal`

Plan: [2026-12-16-feat-14149-break-glass-git-data-refusal-plan.md](../../../plans/2026-12-16-feat-14149-break-glass-git-data-refusal-plan.md)
Issue: #14149
Branch: `feat-one-shot-14149-break-glass-git-data-refusal`
Rulings: [decision-challenges.md](./decision-challenges.md) (CTO T1–T4; CPO C1)

## Phase 1 — Failing Test Suite Scaffold (RED)

- [x] **1.1** Create `tests/scripts/test-break-glass-git-data-refusal.sh` (`chmod +x`, `set -uo pipefail`, all helper functions prefixed `_bg_*`, stubs ONLY `terraform`, zero `| grep -q` / `| grep -m`, self-contained anti-vacuity floor `_ran=$((passes + fails))`) covering:
  - [x] **1.1.1** Part A unit tests for `break_glass_git_data_gate` and `break_glass_plan_has_changes` (TS-1, TS-2, TS-3, TS-6 unit arms: all 5 protected resources across replace/create/update/delete/forget/unknown/import/moved/indexed/module/deposed, multi-member ordering, malformed/unaddressed JSON, CPO C1 stderr copy, secret hygiene sentinel).
  - [x] **1.1.2** Part B behavioral tests for `apps/web-platform/infra/scripts/break-glass-apply.sh` with stubbed `terraform` (TS-4, TS-5, TS-6, TS-7: refusal precedes prompt/apply, zero-TOCTOU exact plan file apply, invocation from infra dir / repo root / symlink, confirmation cancellation matrix, zero-changes short-circuit & malformed `output_changes` fail-closed, closed CLI allow-list + `TF_CLI_ARGS*` exit 2, xtrace + `TF_LOG*` exit 78, `tf_redact_random_ids` redaction on plan/show-stderr/apply, temp dir cleanup).
  - [x] **1.1.3** Part C static wiring parity assertions (TS-8: `apply-web-platform-infra.yml` `PINNED-IMAGE CHAIN`, `apply-deploy-pipeline-fix.yml` `ROUTING`, `web-host-birth.md` § 4, T15 line/§ 2 preserved) plus Guard 1 (M1–M5) and Guard 2 (M1–M4) scratch-copy mutation tests.
- [x] **1.2** Run `bash tests/scripts/test-break-glass-git-data-refusal.sh` and confirm RED (fails because gate, wrapper, and wiring edits do not exist yet).

## Phase 2 — Core Implementation (GREEN)

- [x] **2.1** Create `tests/scripts/lib/break-glass-git-data-gate.sh` (sourced-only, mode `0644`, line 1 `# shellcheck shell=bash`, no `#!` shebang):
  - [x] **2.1.1** Idempotently source `plan-gate-preamble.sh`; declare `local plan_json="${1:-}"` in `break_glass_git_data_gate` and invoke `plan_gate_assert_readable`, `plan_gate_assert_classifiable`, and `plan_gate_assert_numeric` redirected to stderr.
  - [x] **2.1.2** Implement the non-empty string `.address` check, dual `(.type+.name)` + exact/indexed/module `.address`/`.previous_address` matcher across the 5 protected resources (`hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, `doppler_secret.git_data_luks_key`), negative-action + `import`/`moved` predicate (`is_non_mutating`), address/action/count-only diagnostics, and CPO C1 stderr ABORT copy forbidding raw `terraform apply` bypass with differentiated recovery routes.
  - [x] **2.1.3** Implement standalone-safe `break_glass_plan_has_changes` returning `0` (`changes`), `1` (`none`), or `2` (`malformed`) with explicit `changes|none|malformed` token dispatch and ordered `.output_changes` type checks.
- [x] **2.2** Create `apps/web-platform/infra/scripts/break-glass-apply.sh` (`chmod +x`, `#!/usr/bin/env bash`, `set -uo pipefail`):
  - [x] **2.2.1** Place `case "$-" in *x*) ... exit 78 ;; esac` immediately after `set -uo pipefail` (0 preceding commands), followed by `SHELLOPTS=*xtrace*` / `TF_LOG*` (exit `78`) and `TF_CLI_ARGS*` (exit `2`) refusals.
  - [x] **2.2.2** Implement the closed positive CLI flag allow-list (`-h`/`-help`/`--help` -> exit 0; value-taking `-var`, `-var-file`, `-target`, `-replace`, `-lock-timeout`, `-parallelism`; boolean `-no-color`, `-compact-warnings`, `-concise`, `-lock=true|false`, `-refresh=true|false`; everything else -> exit `2` without echoing `-var` values).
  - [x] **2.2.3** Resolve symlinks on `BASH_SOURCE[0]` to derive pinned `INFRA_DIR` and `REPO_ROOT`, check `git-data.tf`, `terraform`, `jq`, source `break-glass-git-data-gate.sh` and `tf-redact-random-ids.sh` with explicit `declare -F` checks.
  - [x] **2.2.4** Set `umask 077`, create private `mktemp -d "${TMPDIR:-/tmp}/soleur-break-glass-apply.XXXXXXXX"` (`chmod 700`) with signal-exiting cleanup traps (`EXIT`/`INT`/`TERM`/`HUP`), run `terraform plan -no-color -input=false -out="$PLAN_BIN" "$@" </dev/null 2>&1 | tf_redact_random_ids` with single-snapshot `pipe_rc=("${PIPESTATUS[@]}")`, run `terraform show -json -no-color "$PLAN_BIN" </dev/null` with stderr redaction, invoke `break_glass_git_data_gate`, short-circuit on validated `break_glass_plan_has_changes` == `1` (fail closed on `2`), prompt for exact stdin `yes`, and apply `terraform apply -no-color -input=false "$PLAN_BIN" </dev/null 2>&1 | tf_redact_random_ids` with single-snapshot `PIPESTATUS`.

## Phase 3 — Printed Break-Glass Text Wiring & ADR-341 Amendment

- [x] **3.1** Edit `.github/workflows/apply-web-platform-infra.yml` (`PINNED-IMAGE CHAIN`, ~line 836 ONLY — keep line 834 `host-image-coherence-preflight.sh` verbatim for T15) to invoke `bash scripts/break-glass-apply.sh -var image_name="\$PINNED"` and note the mechanical refusal for the 5 protected git-data resources (`apply_target=git-data-host-replace` only, ADR-341).
- [x] **3.2** Edit `.github/workflows/apply-deploy-pipeline-fix.yml` (`ROUTING — do NOT re-run`, ~line 413) to reference `apps/web-platform/infra/scripts/break-glass-apply.sh -var image_name=<pinned digest>` and its mechanical git-data refusal (ADR-341).
- [x] **3.3** Edit `knowledge-base/engineering/operations/runbooks/web-host-birth.md` (§ `### 4. Apply with the pin` ONLY — keep § 2 verbatim for T15) to invoke `bash scripts/break-glass-apply.sh -var image_name="$PINNED"` in the fenced command block with mechanism-voiced prose clean under `lint-infra-no-human-steps.py`.
- [x] **3.4** Amend `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` additively: add `#14149 (2026-12-16)` to YAML frontmatter `amended_by:` and append `## Amendment 2026-12-16: break-glass full-apply mechanical refusal (D-9(ii), #14149)` at EOF documenting the wrapper/gate, rejected HCL options, and both residuals (direct raw apply / `doppler-read.sh tfapply`, plus standalone `hcloud_volume_attachment.git_data_luks`).

## Phase 4 — CI Registration & Verification

- [x] **4.1** Register `run_suite "tests/scripts/break-glass-git-data-refusal" bash tests/scripts/test-break-glass-git-data-refusal.sh` in `scripts/test-all.sh`.
- [x] **4.2** Add `AFFECTED_TESTS_SCRIPTS_BREAK_GLASS_GIT_DATA_REFUSAL_PATHS` to `scripts/lib/test-affected-paths.sh` listing all 9 files (`.github/workflows/apply-deploy-pipeline-fix.yml`, `.github/workflows/apply-web-platform-infra.yml`, `apps/web-platform/infra/scripts/break-glass-apply.sh`, `knowledge-base/engineering/operations/runbooks/web-host-birth.md`, `scripts/lib/test-affected-paths.sh`, `tests/scripts/lib/break-glass-git-data-gate.sh`, `tests/scripts/lib/plan-gate-preamble.sh`, `tests/scripts/lib/tf-redact-random-ids.sh`, `tests/scripts/test-break-glass-git-data-refusal.sh`).
- [x] **4.3** Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to register the new suite in `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
- [x] **4.4** Run targeted verification suites and lints locally:
  - `bash tests/scripts/test-break-glass-git-data-refusal.sh`
  - `bash tests/scripts/test-plan-gate-preamble.sh`
  - `bash tests/scripts/test-host-image-coherence-preflight.sh`
  - `shellcheck apps/web-platform/infra/scripts/break-glass-apply.sh tests/scripts/lib/break-glass-git-data-gate.sh tests/scripts/test-break-glass-git-data-refusal.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bun test plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/terraform-target-parity.test.ts`
- [x] **4.5** Run the affected gate (`bash scripts/test-all.sh --affected`) and verify CI's required `test` check is green on the pushed head.
