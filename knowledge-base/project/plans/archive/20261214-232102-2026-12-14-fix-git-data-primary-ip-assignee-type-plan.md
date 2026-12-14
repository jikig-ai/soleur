---
title: "fix(infra): remove deprecated assignee_type from hcloud_primary_ip.git_data_v4"
type: fix
date: 2026-12-14
slug: fix-git-data-primary-ip-assignee-type
branch: feat-one-shot-14198-git-data-primary-ip-assignee-type
issue: 14198
closes: 14198
priority: p1-high
domain: engineering
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# fix(infra): remove deprecated assignee_type from hcloud_primary_ip.git_data_v4

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** 10 (Overview, Research Insights, Proposed Solution, Implementation Phases, Observability, Encryption Posture, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies & Risks)
**Research & review agents used:** `soleur:engineering:research:repo-research-analyst`, `soleur:engineering:research:learnings-researcher`, `soleur:engineering:discovery:functional-discovery`, `soleur:engineering:research:git-history-analyzer`, `soleur:engineering:cto` (Rule interface T1–T3), `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:architecture-strategist` (Scoped Advisor Consult), `soleur:engineering:review:security-sentinel` (§4.45 Verify-the-Negative), `soleur:engineering:review:typescript-reviewer` / `code-simplicity-reviewer` / `test-design-reviewer`, `soleur:engineering:infra:terraform-architect` / `observability-coverage-reviewer`

### Key Improvements

1. **Check 10 & `preflight-discoverability-test.test.ts` G1 fix (P1):** Replaced the `credentials_required`-gated piped `curl | jq` probe (which failed `preflight-discoverability-test.test.ts` G1 baseline and Check 10's `SUBST_REJECT_RE` on `&`/`|`) with an unauthenticated, single-statement `curl -fsS --max-time 10` probe against the public GitHub Actions runs endpoint returning `"workflow_runs"`, and added explicit Layer 6 (`workflow run log` / `::error::`) citations to all `failure_modes`.
2. **CI-red tempfile ratchet & secret-leak hardening (P1):** Replaced `(umask 077 && mktemp "${tmp_base}/...")` (which would have failed `fixture-relative-assert.test.sh` Arm A across all tracked `*.sh` files) with `umask 077; export TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"; state_file="$(mktemp -t untaint-git-data-primary-ip.XXXXXXXX)"`; added `2>/dev/null` on `jq` to prevent cleartext state fragments leaking via jq stderr; hardened jq selectors to root-managed v4 state (`mode == "managed"`, `(.module // "") == ""`, `labels["soleur-role"] == "git-data"`, `\A...\z` anchors); added `errored.tfstate` cleanup on CI untaint failure and `PROLOGUE_MAX_CMDS = 0` xtrace placement.
3. **Timeout-ladder safety & Guard 7 exactness (P1):** Tightened the workflow step cap from `timeout-minutes: 2` to `timeout-minutes: 1` and wrapped `terraform state pull`/`untaint` with `timeout "${TF_CMD_TIMEOUT_S:-15}"` to stay inside the `apply` job's 39 s timeout-ladder slack; upgraded Guard 7's `ignore_changes` parser (`icDecls === 1 && icLists === 1`, trailing-comma handling, rejecting `ignore_changes = all` and empty slots) and `parseYaml(applyJob)` step-order assertions with a `movedAfterPlan` mutation row.

### New Considerations Discovered

- `scheduled-terraform-drift.yml` currently fails with `EXIT_CODE=1` (plan error) because of the tainted `hcloud_primary_ip.git_data_v4`. After this PR converges on `main` (before B-2 O5 `git-data-host-replace` runs), `scheduled-terraform-drift.yml` clears `EXIT_CODE=1` and emits expected `EXIT_CODE=2` drift solely on `hcloud_server.git_data.public_net.ipv4` until O5 completes.
- `scripts/guard-vacuity-floor.test.sh` requires promoting `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` in the single canonical `PROMOTED_FILES=` line (`:1255`), and the Phase 4.1 follow-up cleanup issue must also delete the temporary Guard 7 untaint-step pin, its `GD7-2` mutation rows, and the temporary `###` runbook subsection.

## Overview

Fix the post-merge `Apply web-platform infra` failure tracked by #14198 following PR #14129 (`ba1c3140553bb1ca88a44f7416ca2e534f7fddb6`). Remove the deprecated `assignee_type = "server"` attribute from `hcloud_primary_ip.git_data_v4` in `apps/web-platform/infra/git-data-primary-ip.tf`, update `lifecycle.ignore_changes` to `[assignee_id, assignee_type]`, update Guard 7 in `plugins/soleur/test/terraform-target-parity.test.ts` to enforce the corrected contract, and add a temporary, guarded, idempotent pre-plan untaint script (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`) invoked from `.github/workflows/apply-web-platform-infra.yml::apply` so the tainted `hcloud_primary_ip.git_data_v4` state entry from run `49387383838` converges cleanly on merge and prints `git_data_primary_ipv4` (`5.222.97.125`) for keyward B-2 O5.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform — repo detection only; no Next.js/React application files are modified)

## Problem Statement / Motivation

Post-merge `Apply web-platform infra` run `49387383838` on PR #14129 (`ba1c3140553bb1ca88a44f7416ca2e534f7fddb6`) failed during `terraform apply` on `hcloud_primary_ip.git_data_v4`:

```text
Warning: Unused Attribute
  with hcloud_primary_ip.git_data_v4,
  on git-data-primary-ip.tf line 24, in resource "hcloud_primary_ip" "git_data_v4":
  24:   assignee_type     = "server"
This attribute is now optional and is only required together with the
assignee_id attribute. Please remove it from your configuration.

Error: Provider produced inconsistent result after apply
When applying changes to hcloud_primary_ip.git_data_v4, provider
"provider[\"registry.terraform.io/hetznercloud/hcloud\"]" produced an
unexpected new value: .assignee_type: was cty.StringVal("server"), but now
cty.StringVal("unassigned").
```

In `hetznercloud/hcloud` `1.63.0` (`apps/web-platform/infra/.terraform.lock.hcl:137-139`), `assignee_type` is Optional+Computed and returns `"unassigned"` when `assignee_id` is unset. Hetzner Cloud successfully created `soleur-git-data-ipv4` (`id=170018211`, `ip="5.222.97.125"`, `auto_delete=false`, `delete_protection=true`, `location="hel1"`, `labels={"soleur-role":"git-data"}`), and Terraform recorded `hcloud_primary_ip.git_data_v4` into R2 remote state (`soleur-terraform-state/web-platform/terraform.tfstate`, serial `2978`) with **`"status": "tainted"`** and `outputs.git_data_primary_ipv4 = null`.

Because `hcloud_primary_ip.git_data_v4` sets `lifecycle { prevent_destroy = true }` (and `delete_protection = true` in Hetzner), a tainted instance forces a destroy-and-recreate replacement on the next `terraform plan`, failing closed with `Error: Instance cannot be destroyed`. Until both the HCL mismatch and the tainted state flag are resolved, `Apply web-platform infra` remains red on `main`, `scheduled-terraform-drift.yml` errors with `EXIT_CODE=1`, and `git_data_primary_ipv4` needed for keyward B-2 O5 (#14171) is withheld.

## Research Reconciliation — Spec vs. Codebase

| Issue #14198 Claim | Verified Live / Codebase Reality | Plan Response |
|---|---|---|
| Item 3: "if Terraform saved the created IP into state on the inconsistent-result error, plan will be a clean no-op / output refresh; if Hetzner created `soleur-git-data-ipv4` outside state, add a temporary `import {}` block" | Remote state (`soleur-terraform-state/web-platform/terraform.tfstate`, serial `2978`) ALREADY holds `hcloud_primary_ip.git_data_v4` (`id="170018211"`, `ip_address="5.222.97.125"`, `assignee_type="unassigned"`, `auto_delete=false`, `delete_protection=true`, `labels={"soleur-role":"git-data"}`), WITH **`"status": "tainted"`** and `outputs.git_data_primary_ipv4 = null`. Neither a plain HCL edit (blocked by `prevent_destroy = true` on tainted destroy+recreate) nor an `import {}` block (errors on already-present state) converges. | Cut `import {}`. Add a temporary, guarded, idempotent pre-plan recovery script (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`) invoked from a thin step in `apply-web-platform-infra.yml::apply` between `Terraform init` and `Terraform plan`, plus a tracked follow-up issue to delete both after convergence (CTO ruling T1). |
| Issue #14198 describes `~5 lines` in `git-data-primary-ip.tf` | `plugins/soleur/test/terraform-target-parity.test.ts` Guard 7 (`gitDataPrimaryIpViolations` + `GD7-2`, lines 14844–14941) explicitly pins `["assignee_type", '"server"']` and `ignore_changes = [assignee_id]`. Adding a new `.test.sh` under `apps/web-platform/infra/` also requires `PROMOTED_FILES` registration in `scripts/guard-vacuity-floor.test.sh` and shard manifest regeneration (`apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv`). | Update Guard 7 in `terraform-target-parity.test.ts` (CTO ruling T2), promote `untaint-git-data-primary-ip.test.sh` in `scripts/guard-vacuity-floor.test.sh`, and regenerate infra shard manifests via `scripts/regenerate-shard-manifest.py`. |

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue #14198:** Verified `OPEN`, zero closing PRs, title `"fix(infra): remove deprecated assignee_type from hcloud_primary_ip.git_data_v4 (post-merge apply failure #14129)"`.
- **Parent PR #14129:** Verified `MERGED` (`2026-12-14T20:39:19Z`, merge commit `ba1c3140553bb1ca88a44f7416ca2e534f7fddb6`).
- **Collision pre-check:** `collision-precheck.sh 14198` reported PR #14199 (`headRefName: feat-one-shot-14198-git-data-primary-ip-assignee-type`, `isDraft: true`) — this branch's own draft PR, not a foreign duplicate.
- **Cited files on `origin/main`:** `apps/web-platform/infra/git-data-primary-ip.tf` exists with `assignee_type = "server"` (line 24) and `ignore_changes = [assignee_id]` (line 35). `.github/workflows/apply-web-platform-infra.yml` targets `-target=hcloud_primary_ip.git_data_v4` (line 619) and reads `terraform -chdir="$INFRA_DIR" output -raw git_data_primary_ipv4` in `Post-apply summary` (line 1364). `plugins/soleur/test/terraform-target-parity.test.ts` Guard 7 (lines 14844–14941) pins both `assignee_type = "server"` and `ignore_changes = [assignee_id]`.
- **Live read-only verification:** Hetzner Cloud `soleur-git-data-ipv4` (`id=170018211`, `ip="5.222.97.125"`, `assignee_type="unassigned"`, `auto_delete=false`, `labels={"soleur-role":"git-data"}`) exists and is already tracked in R2 remote state (serial `2978`) with `"status": "tainted"` and `outputs.git_data_primary_ipv4 = null`.

### Mechanism Minimality (Phase 0.6b)

**Property List:**

1. P1: `hcloud_primary_ip.git_data_v4` in `apps/web-platform/infra/git-data-primary-ip.tf` omits deprecated `assignee_type` and sets `lifecycle.ignore_changes = [assignee_id, assignee_type]` so `hetznercloud/hcloud` `1.63.0` converges cleanly when unassigned and produces zero drift when `git_data_host_replace` later attaches a server.
2. P2: Guard 7 in `plugins/soleur/test/terraform-target-parity.test.ts` enforces the corrected contract (forbids `assignee_type =` on the unassigned primary IP, asserts exact 2-member `ignore_changes` set `{assignee_id, assignee_type}`, preserves no-host `refClosure`, pins the pre-plan untaint step placement via `parseYaml`) and passes CI.
3. P3: Merging this PR to `main` triggers `Apply web-platform infra`, which automatically clears `"status": "tainted"` on `hcloud_primary_ip.git_data_v4` (strictly after verifying its root-managed v4 state attributes match `soleur-git-data-ipv4` with a valid numeric ID, canonical IPv4, `auto_delete=false`, `delete_protection=true`, `labels["soleur-role"] == "git-data"`, non-deposed, non-indexed), converges `terraform plan` + `terraform apply` to green (0 resource changes, `+ git_data_primary_ipv4 = "5.222.97.125"` output change), prints `5.222.97.125` in the step summary, and is a clean no-op on subsequent runs until removed by the tracked follow-up issue.
4. P4: All workflow, infra, shell, vacuity, discoverability, and byte-budget guards pass with `.github/workflows/apply-web-platform-infra.yml` strictly `< 485,000` bytes (ADR-231 re-arm point).

**Cut List:**

- Temporary `import {}` block for `hcloud_primary_ip.git_data_v4` → buys state adoption when absent from state → **CUT**: resource `id=170018211` is already present in remote state (serial `2978`).
- Dedicated `workflow_dispatch` untaint job → buys separate untaint trigger → **CUT**: adds a new dispatch target, consumes workflow byte budget, and leaves the merge-triggered `Apply web-platform infra` red until a separate dispatch is invoked.
- Permanent retention of the pre-plan untaint step → buys avoiding a cleanup PR → **CUT** (CTO ruling T1): leaves permanent unattended `terraform untaint` surface on `apply` and taxes the 39 s timeout-ladder slack on every future merge; a tracked follow-up issue removes the step, script, test, Guard 7 temporary pin, and runbook subsection after convergence.

### Codebase, SpecFlow, Security, and Guard Findings

- **Locked provider:** `hetznercloud/hcloud` `1.63.0` (`apps/web-platform/infra/.terraform.lock.hcl:137-139`, constraint `~> 1.49` in `apps/web-platform/infra/main.tf:27-30`, pinned by `G6_HCLOUD_PIN = "1.63.0"` in `tests/scripts/test-infra-privileged-tier-census.sh:1981`).
- **Mandatory separate pre-plan step placement:**
  - Inserting lines inside `Terraform plan (allow-list, non-SSH resources only)` breaks BOTH `destroyGuardPrefixViolations` (`plugins/soleur/test/terraform-target-parity.test.ts:10164-10253`, closed statement sequence through the LUKS HALT `fi`) and `_run_apply_halt_span` (`tests/scripts/test-destroy-guard-counter-web-platform.sh:1797-1822`, stubbed `terraform` exits `97` on anything except `plan`/`show`).
  - Inserting lines inside `Terraform apply` breaks `MAIN_APPLY_ARGS`/`STEP_HEAD`/`MAIN_GATE_TAIL` (`plugins/soleur/test/terraform-target-parity.test.ts:13299-13310`, with `APPLY_CALL` via `STEP_HEAD` at `:12860-12865`).
  - Placing a separate step **between `Terraform init` (`:379-386`) and `Terraform plan (allow-list, non-SSH resources only)` (`:399`)** satisfies J-b2 Guard 2 (`terraform-target-parity.test.ts:14977-15022`), W4 (`tests/scripts/test-preapply-entrypoint-gate.sh:630-644`), `bridgeApplyViolations` (`:13202-13412` — omit `continue-on-error` and omit non-bash `shell:`), `test-jump-holder-gate.sh` Ruling 4 (`:172-181` — use `working-directory: ${{ env.INFRA_DIR }}`, no `cd`/`pushd`), and `notify-apply-failure` (`apply-web-platform-infra.yml:1460` step-name filter `A-Za-z0-9 ._:()/,#-`, <= 80 chars).
- **Timeout-ladder safety (`apply-web-platform-infra.yml:274-283`):** `apply` job (`timeout-minutes: 59`) has only 39 s slack above `max_pre_gate (111 s) + bridge_cap (360 s) + post_gate (210 s)`, of which 13–31 s absorbs GitHub step-kill overshoot. Bounding the step with `timeout-minutes: 1` AND wrapping both `terraform state pull` and `terraform untaint` in `timeout "${TF_CMD_TIMEOUT_S:-15}"` prevents a hung R2 call from pushing `apply` past 59 min.
- **Tier-B R2 write credentials & census compliance:** `.github/actions/infra-credentials/action.yml:1084-1116` exports Tier-B read/write `TF_STATE_AWS_*` into `GITHUB_ENV` as `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`, and `Extract backend credentials` (`apply-web-platform-infra.yml:362,366`) preserves them via `${AWS_ACCESS_KEY_ID:-...}`. Thus `untaint-git-data-primary-ip.sh` needs NO `doppler` invocation. In `tests/scripts/test-infra-privileged-tier-census.sh`: `G1k` (`:1308,1417-1419`) skips Doppler-free caller-env scripts; `G2b` (`:1445-1512`) requires `bash "${GITHUB_WORKSPACE}/..."` with NO flags (`(?!-)`) before the script path; `G8d` (`:2967-3041`) requires literal `terraform state` and `terraform untaint` verbs (never `terraform "$subcmd"`). In `plugins/soleur/test/terraform-target-parity.test.ts:3758-3770` (`isScriptPlanner`), error strings in workflow-called `.sh` scripts must not contain literal `terraform plan` / `terraform apply`.
- **Tempfile, xtrace, and secret-redaction constraints (SpecFlow + Security Sentinel + TS Reviewer):**
  - `plugins/soleur/test/fixture-relative-assert.test.sh` scans **all tracked `*.sh`** (`fixture-scan.py:151-177`). Use `umask 077`, validate `TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"` is an absolute existing dir, `export TMPDIR`, and allocate via `state_file="$(mktemp -t untaint-git-data-primary-ip.XXXXXXXX)"` (`_mktemp_class` → `mktemp-abs`, passes `fixture-relative-assert.test.sh` AND `lint-trap-tempfile-ownership.py` Rules (c) & (e)).
  - Place `case "$-" in *x*) printf '...\n' >&2; exit 78 ;; esac` **immediately** after `set -euo pipefail` (`scripts/lint-shell-trace-credential-refusal.py:151-152`, `PROLOGUE_MAX_CMDS = 0`).
  - Redirect `jq` stderr via `2>/dev/null` (`tests/scripts/lib/stock-preflight-gate.sh:622`) so malformed/unexpected state types never print cleartext Terraform state fragments to GHA logs.
  - Use `cleanup()` with `if [[ -n "${state_file:-}" && "${state_file}" == /* ]]; then rm -f -- "$state_file"; fi` + `trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM` (clean under `scripts/lint-shell-capture-exit.py` Rule S4), and use `if ...; then rc=0; else rc=$?; fi` when capturing `terraform untaint` exit status (clean under Rule S3).
  - If `terraform untaint` fails under `CI=true`, remove `./errored.tfstate` (`if [[ "${CI:-}" == "true" && -f errored.tfstate && ! -L errored.tfstate ]]; then rm -f -- errored.tfstate; fi`) so cleartext state never lingers across `if: always()` steps.
  - Because tempfiles live under `$TMPDIR` (never `$INFRA_DIR`) and S3 backend `terraform untaint` writes no local `.backup` file, `tests/scripts/lib/apply-refusals.sh:26` stays clean.
- **Terraform state v4 JSON invariants:**
  - Require `.version == 4`, `type == "object"`, `(.resources | type) == "array"`, root-managed filter `(type == "object") and .mode == "managed" and ((.module // "") == "") and .type == "hcloud_primary_ip" and .name == "git_data_v4"`, every matching resource block has `(.instances | type) == "array"`, reject `deposed` / `index_key`, discriminate absent/`null` status from non-string/boolean `status: false`, require `(.attributes | type) == "object"`, `(.attributes.labels | type) == "object" and .attributes.labels["soleur-role"] == "git-data"`, and validate `.attributes.id` (string or integer matching `\A[1-9][0-9]*\z`) and `.attributes.ip_address` (string matching `\A(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\.(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}\z` using Oniguruma `\A...\z` so trailing newlines cannot bypass).
- **Post-untaint plan/apply, `git_data_host_replace`, & `scheduled-terraform-drift.yml`:**
  - `tests/scripts/lib/destroy-guard-filter-web-platform.jq:370` (`plan_ok: (.resource_changes | type == "array")`) returns `plan_ok: true` and all 9 counters `0` on a 0-resource-change + 1-output-change targeted plan. `terraform apply -auto-approve -input=false tfplan` executes output-only plans (`applyable: true`), writing `outputs.git_data_primary_ipv4 = "5.222.97.125"` to state for `Post-apply summary` (`apply-web-platform-infra.yml:1364-1365`).
  - `git_data_host_replace_gate` (`tests/scripts/test-git-data-host-replace-gate.sh:229-247`) requires `hcloud_primary_ip.git_data_v4` to stay `["no-op"]` during replace; omitting `assignee_type` and ignoring `[assignee_id, assignee_type]` guarantees `["no-op"]` both before and after attachment.
  - `scheduled-terraform-drift.yml` (`:236-245`, `:2072`) currently fails with `EXIT_CODE=1` on the tainted IP; after convergence (before O5 runs `git-data-host-replace`), it clears `EXIT_CODE=1` and emits expected `EXIT_CODE=2` drift solely on `hcloud_server.git_data.public_net.ipv4` until O5 completes (Sentry treats exit 2 as `'ok'`).
- **Workflow byte budget & runbook bijection:**
  - `.github/workflows/apply-web-platform-infra.yml` is `477,069` bytes against `APPLY_WEB_PLATFORM_INFRA_REARM_BYTES = 485,000` (`plugins/soleur/test/workflow-file-size.test.ts:58`, `7,931` B headroom). The new thin step adds ~260 bytes (final size ~477,330 B).
  - Add rationale as a `###` subsection under `## apply` in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` and do **NOT** add a new `# Rationale: ... §...` pointer in `apply-web-platform-infra.yml` (`workflow-file-size.test.ts:212-224` bijection).
- **Vacuity floor & shard manifests:**
  - Promote `apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` in `scripts/guard-vacuity-floor.test.sh:1255` (`PROMOTED_FILES=`), include canonical byte-identical `assert_fixture_dir()` (`plugins/soleur/test/test-helpers.sh:399-408`), ADR-193 instrument self-test, accounting conservation check, and literal `UNTAINT_MIN_CASES=20` immediately above `if [[ "$CASES" -lt "$UNTAINT_MIN_CASES" ]]; then`.
  - Keep `untaint-git-data-primary-ip.test.sh` free of `.github/workflows/` reads (`scripts/workflow-consumer-census.tsv` unchanged; workflow pin lives in `plugins/soleur/test/terraform-target-parity.test.ts` already listed at `workflow-consumer-census.tsv:43`).
  - Run `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
- **C4 diagrams:** Checked `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` (`model.c4:936` names `hcloud_primary_ip.git_data_v4` with no `assignee_type` claim) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS). No C4 update needed.

## Proposed Solution

### 1. Fix `apps/web-platform/infra/git-data-primary-ip.tf`

- Remove `assignee_type = "server"` (line 24).
- Change `lifecycle.ignore_changes` (line 35) from `[assignee_id]` to `[assignee_id, assignee_type]`.
- Update lines 14–16 comment explaining `hetznercloud/hcloud` `1.63.0` omits `assignee_type` on unassigned primary IPs (provider returns `"unassigned"` until `git_data_host_replace` attaches the server, then `"server"`).

```hcl
resource "hcloud_primary_ip" "git_data_v4" {
  name              = "soleur-git-data-ipv4"
  type              = "ipv4"
  auto_delete       = false
  delete_protection = true
  location          = var.location

  labels = {
    "soleur-role" = "git-data"
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [assignee_id, assignee_type]
  }
}
```

### 2. Add Guarded, Idempotent Pre-Plan Recovery Script `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`

Temporary one-time recovery script (removed via tracked follow-up issue after green convergence on `main`, CTO ruling T1).

Implementation details:

```bash
#!/usr/bin/env bash
set -euo pipefail
case "$-" in *x*) printf '::error::untaint-git-data-primary-ip: xtrace refused\n' >&2; exit 78 ;; esac

if [[ $# -ne 0 ]]; then
  printf '::error::untaint-git-data-primary-ip: unexpected arguments (expected none)\n' >&2
  exit 64
fi

umask 077
TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
if [[ "$TMPDIR" != /* || ! -d "$TMPDIR" ]]; then
  printf '::error::untaint-git-data-primary-ip: TMPDIR is not an existing absolute directory\n' >&2
  exit 1
fi
export TMPDIR

state_file=""
cleanup() {
  if [[ -n "${state_file:-}" && "${state_file}" == /* ]]; then
    rm -f -- "$state_file"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

state_file="$(mktemp -t untaint-git-data-primary-ip.XXXXXXXX)"
tf_timeout="${TF_CMD_TIMEOUT_S:-15}"
if [[ ! "$tf_timeout" =~ ^[1-9][0-9]*$ ]]; then
  printf '::error::untaint-git-data-primary-ip: invalid TF_CMD_TIMEOUT_S\n' >&2
  exit 1
fi

if ! timeout "$tf_timeout" terraform state pull > "$state_file"; then
  printf '::error::untaint-git-data-primary-ip: terraform state pull failed\n' >&2
  exit 1
fi
if [[ ! -s "$state_file" ]]; then
  printf '::error::untaint-git-data-primary-ip: terraform state pull returned empty output\n' >&2
  exit 1
fi

if ! verdict="$(jq -r '
  if (type != "object") or (.version != 4) or (has("resources") | not) or ((.resources | type) != "array") then
    "invalid_state"
  else
    [ .resources[] | select((type == "object") and .mode == "managed" and ((.module // "") == "") and .type == "hcloud_primary_ip" and .name == "git_data_v4") ] as $res
    | if ($res | any((.instances | type) != "array")) then
        "bad_instances_type"
      else
        [ $res[] | .instances[] ] as $insts
        | if ($insts | length) == 0 then
            "absent"
          elif ($insts | length) > 1 then
            "multi_instance"
          else
            $insts[0] as $i
            | if ($i | type) != "object" then
                "bad_instance_type"
              elif ($i | has("deposed")) and (($i.deposed // "") != "") then
                "deposed"
              elif ($i | has("index_key")) then
                "indexed"
              else
                (if ($i | has("status")) and ($i.status != null) then
                  (if ($i.status | type) == "string" then $i.status else "__invalid__" end)
                 else "" end) as $st
                | if $st == "" then
                    "clean"
                  elif $st == "tainted" then
                    ($i.attributes) as $a
                    | if ($a | type) != "object" then
                        "tainted_invalid_attrs"
                      elif ($a.name == "soleur-git-data-ipv4")
                        and ($a.type == "ipv4")
                        and ((($a.id | type) == "string") or (($a.id | type) == "number"))
                        and (($a.id | tostring) | test("\\A[1-9][0-9]*\\z"))
                        and (($a.ip_address | type) == "string")
                        and ($a.ip_address | test("\\A(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\\.(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}\\z"))
                        and ($a.auto_delete == false)
                        and ($a.delete_protection == true)
                        and (($a.labels | type) == "object")
                        and ($a.labels["soleur-role"] == "git-data")
                      then
                        "tainted_valid\t\($a.id | tostring)\t\($a.ip_address)"
                      else
                        "tainted_invalid_attrs"
                      end
                  else
                    "bad_status"
                  end
              end
          end
      end
  end
' "$state_file" 2>/dev/null)"; then
  printf '::error::untaint-git-data-primary-ip: failed to parse state JSON\n' >&2
  exit 1
fi

case "$verdict" in
  absent|clean)
    printf 'untaint-git-data-primary-ip: state=%s action=noop\n' "$verdict"
    ;;
  tainted_valid$'\t'*)
    IFS=$'\t' read -r _ ip_id ip_addr <<< "$verdict"
    printf 'untaint-git-data-primary-ip: state=tainted_valid id=%s ip=%s action=untaint\n' "$ip_id" "$ip_addr"
    if timeout "$tf_timeout" terraform untaint -no-color hcloud_primary_ip.git_data_v4; then
      rc=0
    else
      rc=$?
    fi
    if [[ "$rc" -ne 0 ]]; then
      if [[ "${CI:-}" == "true" && -f errored.tfstate && ! -L errored.tfstate ]]; then
        rm -f -- errored.tfstate
      fi
      printf '::error::untaint-git-data-primary-ip: terraform untaint failed (exit %d)\n' "$rc" >&2
      exit 1
    fi
    printf 'untaint-git-data-primary-ip: state=tainted_valid id=%s ip=%s outcome=ok\n' "$ip_id" "$ip_addr"
    ;;
  *)
    printf '::error::untaint-git-data-primary-ip: refusing untaint (verdict=%s)\n' "$verdict" >&2
    exit 1
    ;;
esac
```

### 3. Wire Thin Pre-Plan Step in `.github/workflows/apply-web-platform-infra.yml`

Insert immediately after `Terraform init` (`:386`) and before `Terraform plan (allow-list, non-SSH resources only)` (`:399`):

```yaml
      # (#14198) One-time guarded recovery for hcloud_primary_ip.git_data_v4 tainted in run 49387383838;
      # removed by tracked follow-up issue once Apply web-platform infra converges on main.
      - name: Untaint git-data primary IP if tainted (#14198)
        working-directory: ${{ env.INFRA_DIR }}
        timeout-minutes: 1
        run: bash "${GITHUB_WORKSPACE}/apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh"
```

- Uses ~260 bytes (workflow stays ~477,330 B, strictly `< 485,000` B re-arm point).
- No `continue-on-error`, no `shell:`, no `if:`, no `cd`/`pushd`, no flags on `bash`, no `$?` capture, no `doppler run`, no `# Rationale:` bijection pointer.
- Document rationale in a `###` subsection under `## apply` in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`.

### 4. Update Guard 7 (`plugins/soleur/test/terraform-target-parity.test.ts`) & Add Unit Suite (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`)

- **Guard 7 (`plugins/soleur/test/terraform-target-parity.test.ts:14863-14941`, CTO ruling T2):**
  - Remove `["assignee_type", '"server"']` from the scalar attribute loop (`:14879`) and add absence check `if (/^\s*assignee_type\s*=/m.test(body)) v.push("the primary IP sets assignee_type");`.
  - Replace the literal `ignore_changes` regex (`:14884`) with the exact single-assignment set parser (`icDecls` + `icLists` both length `1`, stripping at most one trailing comma, rejecting empty slots, duplicates, extra entries, and non-list `ignore_changes = all`):

```ts
    const icDecls = [...body.matchAll(/^[ \t]*ignore_changes[ \t]*=/gm)];
    const icLists = [...body.matchAll(/^[ \t]*ignore_changes[ \t]*=[ \t]*\[([^\]]*)\][ \t]*$/gm)];
    if (icDecls.length !== 1 || icLists.length !== 1) {
      v.push(`ignore_changes must be a single list assignment (found ${icDecls.length} decl(s), ${icLists.length} list(s))`);
    } else {
      const inner = icLists[0][1].trim();
      const tokens = inner === "" ? [] : inner.replace(/,\s*$/, "").split(",").map((s) => s.trim());
      const want = new Set(["assignee_id", "assignee_type"]);
      const got = new Set(tokens);
      if (tokens.length !== want.size || got.size !== want.size || [...want].some((k) => !got.has(k))) {
        v.push(`ignore_changes reads ${JSON.stringify(tokens)} (want exact set ["assignee_id","assignee_type"])`);
      }
    }
```

  - Add temporary step-order pin in `gitDataPrimaryIpViolations` using `parseYaml(applyJob)` (already imported at `:62`): assert `initIdx >= 0`, `planIdx >= 0`, exactly 1 step named `"Untaint git-data primary IP if tainted (#14198)"`, `initIdx < untaintIdx < planIdx`, `untaint.if === undefined`, `untaint["continue-on-error"] === undefined`, `untaint["working-directory"] === "${{ env.INFRA_DIR }}"`, and non-comment `run` invokes `bash ... untaint-git-data-primary-ip.sh`.
  - Expand `GD7-2` (`:14917-14940`, keeping `TEST_FLOOR = 578` unchanged):
    - RED rows: re-add `assignee_type = "server"`, `[assignee_id]`, `[assignee_type]`, `[assignee_id, assignee_type, location]`, `[assignee_id, assignee_id]`, `[]`, `[assignee_id, , assignee_type]`, duplicate `ignore_changes = all`, untaint step deleted, untaint step moved after `Terraform plan` (via `extractStep` + `sub`).
    - Must-PASS non-canonical assertions inside `GD7-2`: `[assignee_type, assignee_id]` and multi-line trailing-comma `[\n      assignee_id,\n      assignee_type,\n    ]` both produce `[]` violations.
- **Unit suite (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`):**
  - 20 exact `run_case` rows exercising every predicate under `bash --noprofile --norc -e` with stubbed `terraform` + `STUB_CALLS`, byte-identical `assert_fixture_dir()` (`plugins/soleur/test/test-helpers.sh:399-408`), ADR-193 instrument self-test + accounting conservation + `UNTAINT_MIN_CASES=20` immediately above `if`, and zero `.github/workflows/` reads.
  - Promoted in `scripts/guard-vacuity-floor.test.sh:1255` (`PROMOTED_FILES=`) with a grounds comment above it; shard manifests regenerated via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.

### 5. Follow-up Removal Issue (CTO Ruling T1)

- File a tracked GitHub issue (`gh issue create --label domain/engineering --label chore --label priority/p2-medium --milestone "Post-MVP / Later"`) to remove ALL temporary recovery pieces once `Apply web-platform infra` converges green on `main`:
  1. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`
  2. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
  3. The `Untaint git-data primary IP if tainted (#14198)` step in `.github/workflows/apply-web-platform-infra.yml`
  4. The temporary untaint-step pin and its `GD7-2` mutation rows in `plugins/soleur/test/terraform-target-parity.test.ts`
  5. The `PROMOTED_FILES` entry in `scripts/guard-vacuity-floor.test.sh` and regenerated shard entries in `apps/web-platform/infra/suite-durations.tsv` & `apps/web-platform/infra/suite-shard-legs.tsv`
  6. The temporary `###` subsection in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`

## Files to Edit

1. `apps/web-platform/infra/git-data-primary-ip.tf` — remove `assignee_type = "server"`, set `ignore_changes = [assignee_id, assignee_type]`, update header comment.
2. `.github/workflows/apply-web-platform-infra.yml` — add thin pre-plan step `Untaint git-data primary IP if tainted (#14198)` (`timeout-minutes: 1`) between `Terraform init` and `Terraform plan (allow-list, non-SSH resources only)`.
3. `plugins/soleur/test/terraform-target-parity.test.ts` — update Guard 7 (`gitDataPrimaryIpViolations` + `GD7-2`) for `assignee_type` absence, order-insensitive exact `{assignee_id, assignee_type}` `ignore_changes` set (`icDecls`/`icLists`), non-canonical must-PASS checks, and `parseYaml` pre-plan untaint step ordering + `movedAfterPlan` mutant.
4. `scripts/guard-vacuity-floor.test.sh` — add `apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` to the single canonical `PROMOTED_FILES=` line (`:1255`) with grounds comment.
5. `apps/web-platform/infra/suite-durations.tsv` — regenerated via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
6. `apps/web-platform/infra/suite-shard-legs.tsv` — regenerated via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
7. `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` — add `###` subsection under `## apply` documenting the temporary #14198 pre-plan untaint step and its follow-up removal.

## Files to Create

1. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` — guarded, idempotent pre-plan state untaint helper for `hcloud_primary_ip.git_data_v4`.
2. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` — 20-case unit/mutation test suite exercising every branch under `bash --noprofile --norc -e` with stubbed `terraform`.

## Open Code-Review Overlap

1 open `code-review` issue mentions a planned file:

- `#13854` (`plugins/soleur/test/terraform-target-parity.test.ts` — *"Pin every graded apply line and workflow-level keys for host-creating jobs in other workflows (#13826 verification P3s)"*) → **Acknowledge**: unrelated concern targeting host-creating jobs in other workflows; does not intersect Guard 7 (`git-data-primary-ip.tf`) or the temporary #14198 pre-plan untaint step, so `#13854` remains open for its own cycle.

## Implementation Phases

### Phase 1: RED — Guard 7 & Untaint Helper Test Suite

1. Update Guard 7 (`gitDataPrimaryIpViolations` and `GD7-2`) in `plugins/soleur/test/terraform-target-parity.test.ts` (`lines 14863–14941`) with `assignee_type` absence, `icDecls`/`icLists` exact `{assignee_id, assignee_type}` set check, non-canonical must-PASS assertions, and `parseYaml(applyJob)` untaint-step ordering + `movedAfterPlan` mutant. Run `bun test plugins/soleur/test/terraform-target-parity.test.ts` and confirm RED against current `git-data-primary-ip.tf` and `apply-web-platform-infra.yml`.
2. Create `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` covering all 20 behavioral, failure, security, and non-canonical cases (with `assert_fixture_dir()`, instrument self-test, accounting conservation, literal `UNTAINT_MIN_CASES=20`, and `bash --noprofile --norc -e` invocation). Confirm RED before `untaint-git-data-primary-ip.sh` exists.

### Phase 2: GREEN — HCL Fix, Guarded Untaint Script & Workflow Step

1. Edit `apps/web-platform/infra/git-data-primary-ip.tf` (remove `assignee_type = "server"`, set `ignore_changes = [assignee_id, assignee_type]`, update comment).
2. Create `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` (`chmod +x`) implementing the exact hardened script in §Proposed Solution #2 (xtrace prologue at cmd 0, `$# -ne 0` exit 64, `umask 077`, `export TMPDIR`, `mktemp -t`, `if` cleanup trap, `timeout 15`, `jq ... 2>/dev/null`, root-managed v4 selector, `\A...\z` anchors, `labels["soleur-role"] == "git-data"`, fire-path/outcome log lines, S3-compliant `rc` capture, CI `errored.tfstate` cleanup).
3. Edit `.github/workflows/apply-web-platform-infra.yml` to add the thin pre-plan step `Untaint git-data primary IP if tainted (#14198)` (`timeout-minutes: 1`) between `Terraform init` and `Terraform plan (allow-list, non-SSH resources only)`.
4. Add the `###` rationale subsection under `## apply` in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` (no `# Rationale:` pointer in the workflow).

### Phase 3: Guard Registration, Manifests & Local Verification

1. Promote `apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` in `scripts/guard-vacuity-floor.test.sh:1255` (`PROMOTED_FILES=`) with a grounds comment above it.
2. Run `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` to update `apps/web-platform/infra/suite-durations.tsv` and `apps/web-platform/infra/suite-shard-legs.tsv`.
3. Stage new tracked scripts (`git add apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` — required so `fixture-relative-assert.test.sh` `git ls-files` scans them) and run all affected local verification gates:
   - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
   - `bun test plugins/soleur/test/workflow-file-size.test.ts`
   - `bun test plugins/soleur/test/web-host-escrow-preflight-census.test.ts`
   - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`
   - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
   - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
   - `bash apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
   - `bash tests/scripts/test-infra-privileged-tier-census.sh`
   - `bash tests/scripts/test-destroy-guard-counter-web-platform.sh`
   - `bash tests/scripts/test-preapply-entrypoint-gate.sh`
   - `bash tests/scripts/test-git-data-host-replace-gate.sh`
   - `bash tests/scripts/test-jump-holder-gate.sh`
   - `bash scripts/guard-vacuity-floor.test.sh`
   - `bash scripts/workflow-consumer-suites.sh --census-check`
   - `bash scripts/lint-orphan-test-suites.sh`
   - `shellcheck apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
   - `python3 scripts/lint-workflow-errexit-capture.py .github/workflows/apply-web-platform-infra.yml`
   - `python3 scripts/lint-workflow-run-body-syntax.py .github/workflows/apply-web-platform-infra.yml`
   - `python3 scripts/lint-workflow-step-env-refs.py .github/workflows/apply-web-platform-infra.yml`
   - `python3 scripts/lint-shell-capture-exit.py apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
   - `python3 scripts/lint-shell-trace-credential-refusal.py apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
   - `python3 scripts/lint-trap-tempfile-ownership.py apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
   - `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`
   - `python3 scripts/lint-encryption-posture.py`
   - `terraform -chdir=apps/web-platform/infra fmt -check git-data-primary-ip.tf`

### Phase 4: Follow-Up Issue & Post-Merge Convergence Verification

1. Create the tracked cleanup issue (`domain/engineering`, `chore`, `priority/p2-medium`, milestone `Post-MVP / Later`) listing all 6 temporary files/sections from §Proposed Solution #5 to remove immediately after `Apply web-platform infra` converges green on `main` (CTO ruling T1).
2. After merge, verify `Apply web-platform infra` on `main` reaches `conclusion == "success"` and emits `**git-data primary IPv4:** 5.222.97.125` in the run summary, unblocking keyward B-2 O5 (#14171). (Note: `scheduled-terraform-drift.yml` will simultaneously clear its `EXIT_CODE=1` plan error and report only expected pre-O5 `EXIT_CODE=2` drift on `hcloud_server.git_data.public_net.ipv4` until O5 completes.)

## Alternative Approaches Considered

| Decision | Chosen Option | Rejected Alternatives | Ruling |
|---|---|---|---|
| T1: Tainted state recovery mechanism & lifetime | Thin pre-plan step in `apply-web-platform-infra.yml::apply` (`timeout-minutes: 1`) calling `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` + tracked follow-up issue to remove all temporary pieces post-convergence | (B) Keep untaint step permanently (risks silently clearing future genuine failed creates and permanently taxes 39 s timeout-ladder slack); (C) Inline untaint in YAML (consumes ~700–1,000 B of 7,931 B re-arm headroom and forces YAML-extraction test harness); (D) Temporary `import {}` block (errors because `id=170018211` is already in remote state serial 2978) | Ruled by CTO agent, 2026-12-14: Option A — thin pre-plan step calling `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` + tracked removal issue. Dissent: script must fail closed on unexpected state shapes and removal issue must be prioritized immediately after convergence. |
| T2: Guard 7 `ignore_changes` & `assignee_type` assertion shape | Forbid `assignee_type =` in resource body; assert single `ignore_changes` assignment parsing to exact 2-member order-insensitive set `{assignee_id, assignee_type}`; add GD7-2 mutation rows + non-canonical must-PASS checks | Ordered literal regex `/^\s*ignore_changes\s*=\s*\[\s*assignee_id\s*,\s*assignee_type\s*\]\s*$/m` (rejects valid `[assignee_type, assignee_id]` and leaves single-member omission / extra-attribute injection untested) | Ruled by CTO agent, 2026-12-14: Option A — exact 2-member set with absence check and 4+ new mutants. Dissent: reject multiple `ignore_changes` lines and duplicate tokens (`icDecls.length === 1`, `icLists.length === 1`, raw token count `=== 2`). |
| T3: Brand-survival threshold | `aggregate pattern` | `none` with scope-out (under-classifies adding `terraform untaint` to Tier-B `infra-privileged` workflow); `single-user incident` (disproportionate: unassigned IPv4, zero user PII/credentials/serving traffic) | Ruled by CTO agent, 2026-12-14: `aggregate pattern`. Dissent: escalate to `single-user incident` if untaint scope ever widens to an attached IP or live serving host. |

## Infrastructure (IaC)

### Terraform changes

- **Existing TF root:** `apps/web-platform/infra` (R2 backend `soleur-terraform-state/web-platform/terraform.tfstate`).
- **Modified file:** `apps/web-platform/infra/git-data-primary-ip.tf` (`resource "hcloud_primary_ip" "git_data_v4"` — remove `assignee_type = "server"`, set `lifecycle.ignore_changes = [assignee_id, assignee_type]`).
- **Provider pin:** `hetznercloud/hcloud` `1.63.0` (`apps/web-platform/infra/.terraform.lock.hcl:137-139`, constraint `~> 1.49` in `apps/web-platform/infra/main.tf:27-30`).
- **Sensitive variables:** None added or modified; `untaint-git-data-primary-ip.sh` consumes existing Tier-B `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` already exported to `GITHUB_ENV` by `.github/actions/infra-credentials` (`soleur-infra-privileged/prd` `TF_STATE_AWS_*`).

### Apply path

- Automated push-triggered execution via `.github/workflows/apply-web-platform-infra.yml::apply` upon merge to `main`:
  1. `Terraform init` initializes the R2 backend.
  2. `Untaint git-data primary IP if tainted (#14198)` (`timeout-minutes: 1`) inspects root-managed `hcloud_primary_ip.git_data_v4` in state, verifies all 7 safety invariants (`soleur-git-data-ipv4`, `ipv4`, numeric `id`, strict IPv4 `ip_address`, `auto_delete=false`, `delete_protection=true`, `labels["soleur-role"] == "git-data"`), and runs `timeout 15 terraform untaint -no-color hcloud_primary_ip.git_data_v4`.
  3. `Terraform plan (allow-list, non-SSH resources only)` plans `-target=hcloud_primary_ip.git_data_v4` as `["no-op"]` with output change `+ git_data_primary_ipv4 = "5.222.97.125"`.
  4. `Terraform apply` writes the root output to R2 state; `Post-apply summary` prints `**git-data primary IPv4:** 5.222.97.125`.
- **Downtime / blast radius:** Zero downtime. `hcloud_primary_ip.git_data_v4` is currently unassigned (`assignee_id = null`); `hcloud_server.git_data` stays in `OPERATOR_APPLIED_EXCLUSIONS` and is not touched.

### Host fan-out

- Not applicable — no `terraform_data` SSH provisioner is added or modified.

### Distinctness / drift safeguards

- `lifecycle.prevent_destroy = true` and Hetzner `delete_protection = true` remain intact on `hcloud_primary_ip.git_data_v4`.
- `lifecycle.ignore_changes = [assignee_id, assignee_type]` ensures subsequent server attachment via `apply_target=git-data-host-replace` (`assignee_type: "unassigned" -> "server"`, `assignee_id: null -> <server_id>`) produces zero drift on future per-merge plans and keeps `hcloud_primary_ip.git_data_v4` as `["no-op"]` inside `git_data_host_replace_gate`.
- `untaint-git-data-primary-ip.sh` never writes raw state JSON to stdout/logs (`umask 077` `mktemp -t` under `$RUNNER_TEMP`, `jq ... 2>/dev/null`, trap cleanup, xtrace exit 78, CI `errored.tfstate` cleanup).

### Vendor-tier reality check

- Hetzner Cloud Primary IPv4 (`soleur-git-data-ipv4`) is already provisioned and accounted for in `knowledge-base/operations/expenses.md` (~EUR 0.50/mo, within the 20-IP quota). No new vendor tier or spend is introduced.

## User-Brand Impact

- **If this lands broken, the user experiences:** `Apply web-platform infra` remains red on `main`, halting all automated web-platform infrastructure updates (monitoring alerts, Cloudflare rulesets, Doppler syncs) and blocking keyward B-2 O5 enrollment (#14171) that protects the git-data LUKS store with off-provider key release; if an untaint defect corrupted state or dropped `prevent_destroy`, future git-data replaces would lose the pinned public IPv4.
- **If this leaks, the user's workflow/infrastructure metadata or root Terraform state tokens are exposed via:** GitHub Actions logs if `terraform state pull` output or `jq` stderr were echoed or traced under `bash -x` (mitigated by `umask 077` `mktemp -t` under `$RUNNER_TEMP`, `jq ... 2>/dev/null`, xtrace exit-78 refusal at cmd 0, zero stdout echoing of state JSON, CI `errored.tfstate` removal, and trap cleanup).
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Ruled by CTO agent, 2026-12-14 (Item T3): `aggregate pattern` — both `apps/web-platform/infra/*` and `.github/workflows/apply-web-platform-infra.yml` match `SENSITIVE_PATH_RE` and this PR adds a Tier-B `terraform untaint` step that affects platform-wide infra convergence without placing user PII, customer credentials, or a live serving host in single-user breach blast radius.

## Observability

```yaml
liveness_signal:
  what: "Apply web-platform infra push-run status on main and Post-apply summary git-data primary IPv4 line"
  cadence: "per-merge to main touching apps/web-platform/infra/** or .github/workflows/apply-web-platform-infra.yml"
  alert_target: "ops email + GitHub Actions workflow failure channel (notify-apply-failure job)"
  configured_in: ".github/workflows/apply-web-platform-infra.yml (jobs.apply Post-apply summary & jobs.notify-apply-failure)"

error_reporting:
  destination: "GitHub Actions job annotations (::error::) and notify-apply-failure email/alert job"
  fail_loud: "untaint-git-data-primary-ip.sh logs explicit fire-path/outcome markers (state=tainted_valid id=<id> ip=<ip> action=untaint / outcome=ok) and exits non-zero with ::error:: naming the exact failure mode (empty pull, parse error, multi-instance, deposed, indexed, bad status, invalid attributes, or untaint exit code) before terraform plan runs"

failure_modes:
  - mode: "hcloud_primary_ip.git_data_v4 remains tainted or fails attribute safety checks"
    detection: "layer 6: workflow run log — untaint-git-data-primary-ip.sh emits ::error:: and exits 1 before Terraform plan"
    alert_route: "notify-apply-failure job in .github/workflows/apply-web-platform-infra.yml"
  - mode: "R2 backend state read/write failure or timeout during state pull or untaint"
    detection: "layer 6: workflow run log — untaint-git-data-primary-ip.sh emits ::error:: (terraform state pull failed / terraform untaint failed) and exits 1 with no || true swallow"
    alert_route: "notify-apply-failure job in .github/workflows/apply-web-platform-infra.yml"
  - mode: "git_data_primary_ipv4 output still null/unreadable after apply"
    detection: "layer 6: workflow run log — Post-apply summary prints '**git-data primary IPv4:** unreadable' instead of 5.222.97.125"
    alert_route: "post-merge verification check on Apply web-platform infra step summary and keyward preconditions pin_unreadable ::error:: refusal"

logs:
  where: "GitHub Actions workflow run log and $GITHUB_STEP_SUMMARY for Apply web-platform infra (raw state JSON never logged)"
  retention: "GitHub Actions default 90 days"

discoverability_test:
  command: "curl -fsS --max-time 10 -H 'Accept: application/vnd.github+json' 'https://api.github.com/repos/jikig-ai/soleur/actions/workflows/apply-web-platform-infra.yml/runs?per_page=1'"
  expected_output: "workflow_runs"
```

*Post-merge AC7 check:* after merging to `main`, verify `.workflow_runs[0].conclusion == "success"` on `main` and that the run's step summary prints `**git-data primary IPv4:** 5.222.97.125`.

## Encryption Posture

No new persistent data store or cross-component network connection is introduced (`hcloud_primary_ip` is already classified under `non_store_types` at `scripts/encryption-posture-ledger.json:66`). Existing Terraform state store and control-plane transport touched by `untaint-git-data-primary-ip.sh` and `git-data-primary-ip.tf`:

```yaml
at_rest:
  - store: "r2.terraform_state_backend"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II"
    evidence: "scripts/encryption-posture-ledger.json (r2.terraform_state_backend): Cloudflare R2 AES-256-GCM at rest; AICPA SOC 2 Type II attestation at https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/ retrieved_on 2026-07-24; bucket soleur-terraform-state declared in apps/web-platform/infra/main.tf"
    defends_against: "physical-media compromise of the Terraform remote state store"
    does_not_defend: "a leaked Tier-B TF_STATE_AWS_* R2 credential or a runner process with access to GITHUB_ENV; this root's Terraform state holds live tokens and private keys in cleartext (apply-web-platform-infra.yml:1269-1272, apps/web-platform/infra/git-data.tf:85-87), which is why 0600 tempfile, jq 2>/dev/null, trap deletion, CI errored.tfstate cleanup, and xtrace exit 78 are load-bearing"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest; SOC 2 Type II report is NDA-gated — public attestation cited in scripts/encryption-posture-ledger.json"

in_transit:
  - connection: "GitHub Actions apply job -> Cloudflare R2 S3 backend and Hetzner Cloud API"
    enforced_at: "apps/web-platform/infra/main.tf (S3 backend HTTPS endpoint) and apps/web-platform/infra/.terraform.lock.hcl (hetznercloud/hcloud 1.63.0 HTTPS client)"
    tls: "HTTPS TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "compromised runner host, leaked Tier-B AWS_* / HCLOUD_TOKEN credentials, or compromised upstream CA"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Git-Data Primary IPv4 HCL & Pre-Plan Step Parity (`plugins/soleur/test/terraform-target-parity.test.ts` Guard 7)

**Property.** `hcloud_primary_ip.git_data_v4` is declared without `assignee_id` or `assignee_type`, carries `prevent_destroy = true` and a single `ignore_changes` list assignment equal to the exact 2-member set `{assignee_id, assignee_type}`, reaches zero `hcloud_server.*` resources in its reference closure, and is targeted by the per-merge apply with the temporary untaint step positioned strictly after `Terraform init` and strictly before `Terraform plan (allow-list, non-SSH resources only)`.

**Assembly.** Structural chokepoint is `gitDataPrimaryIpViolations(tree)` in `plugins/soleur/test/terraform-target-parity.test.ts`, which parses the comment-stripped HCL block of `resource "hcloud_primary_ip" "git_data_v4"` in `apps/web-platform/infra/git-data-primary-ip.tf`, the `public_net` block of `hcloud_server.git_data` in `apps/web-platform/infra/git-data.tf`, the parsed `apply` job step list (`parseYaml(applyJob)`) and `-target=` list in `.github/workflows/apply-web-platform-infra.yml`, and `refClosure([GIT_DATA_IP])` over all `.tf` files under `apps/web-platform/infra/`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-introduce `assignee_type = "server"` inside `resource "hcloud_primary_ip" "git_data_v4"` | RED |
| 2 | Drop `assignee_type` from `ignore_changes` (`[assignee_id]`), drop `assignee_id` (`[assignee_type]`), or pass empty `[]` / empty slot `[assignee_id, , assignee_type]` | RED |
| 3 | Add a third member (`[assignee_id, assignee_type, location]`), duplicate member (`[assignee_id, assignee_id]`), or second `ignore_changes = all` declaration after a compliant first | RED |
| 4 | Dispatch / vacuity check: rename `resource "hcloud_primary_ip" "git_data_v4"` to `"git_data_v6"` or drop `-target=hcloud_primary_ip.git_data_v4` (guard must report violation, never "0 checked" PASS) | RED |
| 5 | Order/window check: move the untaint step AFTER `Terraform plan (allow-list, non-SSH resources only)` or delete it from the `apply` job | RED |
| 6 | Harness must-PASS non-canonical inputs: reorder `ignore_changes` to `[assignee_type, assignee_id]` and multi-line trailing-comma `[\n  assignee_id,\n  assignee_type,\n]` | PASS |

### Guard 2 — Fail-Closed State Classification in `untaint-git-data-primary-ip.sh` (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`)

**Property.** `untaint-git-data-primary-ip.sh` invokes `terraform untaint -no-color hcloud_primary_ip.git_data_v4` if and only if remote state parses as valid Terraform v4 JSON whose single, root-managed, non-deposed, non-indexed `hcloud_primary_ip.git_data_v4` instance has `"status": "tainted"` and valid `soleur-git-data-ipv4` attributes (`ipv4`, numeric `id` with `\A...\z` anchor, strict `0-255` IPv4 `ip_address` with `\A...\z` anchor, `auto_delete=false`, `delete_protection=true`, `labels["soleur-role"] == "git-data"`), and never invokes `terraform untaint` on any other state, argument, or error path.

**Assembly.** Structural chokepoint is the single `jq -r` state-classifier and `case "$verdict"` dispatch inside `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`, invoked exclusively through the thin `apply` step in `.github/workflows/apply-web-platform-infra.yml` and exercised end-to-end under `bash --noprofile --norc -e` by `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` (promoted in `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES=` with an ADR-193 `UNTAINT_MIN_CASES=20` floor, accounting conservation, and instrument self-test).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Tainted instance with invalid `ip_address` (`"999.999.999.999"`, `""`, or `"5.222.97.125\n"`), invalid `id` (`"0"`, `""`, or `"170018211\n"`), wrong `name`, wrong `labels["soleur-role"]`, `auto_delete: true`, or `delete_protection: false` — script must exit 1 with zero `terraform untaint` calls | RED |
| 2 | Corrupt/empty state (`terraform state pull` exits 0 with 0 bytes, malformed JSON, non-v4 version, `status: false`, deposed instance, indexed instance, or 2 instances where a second member follows a compliant first) — script must exit 1 with zero `terraform untaint` calls | RED |
| 3 | Suite/harness vacuity check: ADR-193 instrument self-test drives `ok()` and `bad()` once each, `PASS+FAIL != CASES` exits 1, and `CASES -lt UNTAINT_MIN_CASES` fails stderr + exit 1 if cases are silently dropped | RED |
| 4 | Must-PASS non-canonical inputs: valid tainted state where `.attributes.id` is JSON integer `170018211` (alongside canonical SDKv2 string `"170018211"`), untainted state where `"status"` is omitted, and state containing a sibling `data "hcloud_primary_ip" "git_data_v4"` or child-module `module.other` instance alongside a clean/absent root resource — script exits 0 | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14198] Remove `assignee_type = \"server\"` from `apps/web-platform/infra/git-data-primary-ip.tf` line 24." | Phase 2.1 / `apps/web-platform/infra/git-data-primary-ip.tf` | mapped |
| 2 | "[issue #14198] Add `assignee_type` alongside `assignee_id` in `lifecycle.ignore_changes = [assignee_id, assignee_type]` so subsequent server attachment via `git_data_host_replace` does not produce drift on per-merge plans." | Phase 2.1 / `apps/web-platform/infra/git-data-primary-ip.tf` | mapped |
| 3 | "[brief] verify terraform-target-parity and whether `soleur-git-data-ipv4` needs an `import {}` block or is already in state after run 49387383838" | Phase 1.1 (`plugins/soleur/test/terraform-target-parity.test.ts` Guard 7) + Research Reconciliation (`import {}` cut because `id=170018211` is already in state serial 2978) | mapped |
| 4 | "[brief] design the cleanest, safest, fully automated, zero-manual-step recovery so `Apply web-platform infra` on main untaints (or recovers) `hcloud_primary_ip.git_data_v4` cleanly without violating any workflow/infra guards" | Phase 2.2–2.3 (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` + thin pre-plan step in `.github/workflows/apply-web-platform-infra.yml`) + Phase 4.1 (follow-up removal issue) | mapped |
| 5 | "[brief] ship so `Apply web-platform infra` turns green and prints `git_data_primary_ipv4` for B-2 O5" | Phase 3 & Phase 4 (all local gates green, post-merge `Apply web-platform infra` convergence printing `5.222.97.125`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/git-data-primary-ip.tf` | Asks 1–2 ("Remove `assignee_type = \"server\"` from `apps/web-platform/infra/git-data-primary-ip.tf` line 24"; "Add `assignee_type` alongside `assignee_id` in `lifecycle.ignore_changes = [assignee_id, assignee_type]`") | asked |
| `plugins/soleur/test/terraform-target-parity.test.ts` | Ask 3 ("verify terraform-target-parity") | asked |
| `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` | Ask 4 ("fully automated, zero-manual-step recovery so `Apply web-platform infra` on main untaints (or recovers) `hcloud_primary_ip.git_data_v4` cleanly without violating any workflow/infra guards") | asked |
| `.github/workflows/apply-web-platform-infra.yml` | Ask 4 ("so `Apply web-platform infra` on main untaints (or recovers) `hcloud_primary_ip.git_data_v4` cleanly") | asked |
| `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` | — | inferred — justification: repo TDD rule (`cq-write-failing-tests-before`) and step-execution learning (`2026-10-04-a-create-only-workflow-...md`) require executing every branch of the new mutating script under `bash -e` before shipping |
| `scripts/guard-vacuity-floor.test.sh` (`PROMOTED_FILES`) | — | inferred — justification: `apps/web-platform/infra/` is a shrink-only `DEFERRED_DIRS` directory; without promoting the new floor-bearing `.test.sh`, CI ARM 5c fails (`47 -> 48`) |
| `apps/web-platform/infra/suite-durations.tsv` & `apps/web-platform/infra/suite-shard-legs.tsv` | — | inferred — justification: CI infra shard manifest gate requires every `.test.sh` under `apps/web-platform/infra/` to be registered via `scripts/regenerate-shard-manifest.py` |
| `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` | — | inferred — justification: ADR-231 relocates workflow rationale prose to this runbook so `.github/workflows/apply-web-platform-infra.yml` stays below the 485,000 B re-arm gate |
| Follow-up removal GitHub issue (Phase 4.1) | — | inferred — justification: CTO ruling T1 requires removing the one-time `terraform untaint` step, script, test, Guard 7 pin, and runbook subsection after convergence so unattended per-merge `apply` does not keep permanent untaint surface or `state pull` latency inside its 39 s slack |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `plugins/soleur`, `.github` (plus `scripts` vacuity-floor single-line promotion and `knowledge-base` runbook note)
- Planned files: 9 (7 edited, 2 created) | Estimated changed lines: ~340
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (`apps/web-platform/infra/git-data-primary-ip.tf`):** `resource "hcloud_primary_ip" "git_data_v4"` omits `assignee_type` completely and declares `lifecycle { prevent_destroy = true; ignore_changes = [assignee_id, assignee_type] }`; `terraform -chdir=apps/web-platform/infra fmt -check git-data-primary-ip.tf` exits 0.
- [ ] **AC2 (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`):** Script is executable, uses `set -euo pipefail`, refuses `bash -x` (exit 78) immediately at cmd 0, rejects CLI args (exit 64), allocates an atomic `0600` tempfile via `umask 077` + `export TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"` + `mktemp -t` with `if`-guarded trap cleanup, bounds `terraform` calls with `timeout "${TF_CMD_TIMEOUT_S:-15}"`, redirects `jq` stderr to `/dev/null`, never prints raw state JSON, no-ops cleanly (exit 0, zero `untaint` calls) when root-managed `hcloud_primary_ip.git_data_v4` is absent or untainted, logs explicit fire-path/outcome markers and runs `terraform untaint -no-color hcloud_primary_ip.git_data_v4` only when tainted with all 7 verified attributes (`soleur-git-data-ipv4`, `ipv4`, numeric `id`, strict `0-255` IPv4 `ip_address` with `\A...\z` anchors, `auto_delete=false`, `delete_protection=true`, `labels["soleur-role"] == "git-data"`, non-deposed, non-indexed), cleans `./errored.tfstate` on untaint failure under `CI=true`, and fails closed (exit 1, zero `untaint` calls) on any error or malformed/unexpected state.
- [ ] **AC3 (`.github/workflows/apply-web-platform-infra.yml`):** `apply` job invokes `bash "${GITHUB_WORKSPACE}/apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh"` (no flags on `bash`) in a dedicated step `Untaint git-data primary IP if tainted (#14198)` with `working-directory: ${{ env.INFRA_DIR }}` and `timeout-minutes: 1`, placed strictly after `Terraform init` and strictly before `Terraform plan (allow-list, non-SSH resources only)`, with no `if:`, no `continue-on-error`, no non-bash `shell:`, and no modification to `Terraform plan`'s or `Terraform apply`'s pinned statements.
- [ ] **AC4 (`plugins/soleur/test/terraform-target-parity.test.ts`):** Guard 7 (`gitDataPrimaryIpViolations` and `GD7-2`) forbids `assignee_type =` on `hcloud_primary_ip.git_data_v4`, enforces a single `ignore_changes` list assignment equal to `{assignee_id, assignee_type}` (`icDecls`/`icLists`), passes non-canonical `[assignee_type, assignee_id]` and multi-line trailing-comma forms, pins pre-plan untaint step ordering via `parseYaml(applyJob)` with a `movedAfterPlan` mutation row, and passes `bun test plugins/soleur/test/terraform-target-parity.test.ts` with `TEST_FLOOR = 578` intact.
- [ ] **AC5 (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` & registrations):** New test suite exercises all 20 behavioral/failure/security/non-canonical paths under `bash --noprofile --norc -e`, includes byte-identical `assert_fixture_dir()` + instrument self-test + accounting conservation + literal `UNTAINT_MIN_CASES=20`, is promoted in `scripts/guard-vacuity-floor.test.sh:1255` (`PROMOTED_FILES=`), and is registered in `apps/web-platform/infra/suite-durations.tsv` and `apps/web-platform/infra/suite-shard-legs.tsv` via `scripts/regenerate-shard-manifest.py`.
- [ ] **AC6 (Runbook & follow-up):** `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` carries a `###` subsection under `## apply` documenting the temporary recovery step (preserving `workflow-file-size.test.ts` bijection), and a tracked GitHub issue (`domain/engineering`, `chore`, `priority/p2-medium`, milestone `Post-MVP / Later`) is filed covering all 6 temporary items to delete after convergence.
- [ ] **AC7 (Post-merge convergence):** After merging to `main`, `Apply web-platform infra` completes green (`conclusion == "success"`) and its step summary prints `**git-data primary IPv4:** 5.222.97.125`.

### Non-Functional Requirements

- [ ] **Workflow byte budget (ADR-231):** `.github/workflows/apply-web-platform-infra.yml` remains strictly `< 485,000` bytes (`bun test plugins/soleur/test/workflow-file-size.test.ts` passes).
- [ ] **Security / credential tiering (ADR-241):** `bash tests/scripts/test-infra-privileged-tier-census.sh` passes (no Doppler leg in `untaint-git-data-primary-ip.sh`, literal `terraform state`/`untaint` verbs, no raw state logged, xtrace exit 78).
- [ ] **Shell, workflow, discoverability, and encryption lints:** `shellcheck`, `lint-workflow-errexit-capture.py`, `lint-workflow-run-body-syntax.py`, `lint-workflow-step-env-refs.py`, `lint-shell-capture-exit.py`, `lint-shell-trace-credential-refusal.py`, `lint-trap-tempfile-ownership.py`, `lint-infra-no-human-steps.py`, `lint-encryption-posture.py`, `fixture-relative-assert.test.sh`, `fixture-dir-operand-assert.test.sh`, and `preflight-discoverability-test.test.ts` all exit 0.

### Quality Gates

- [ ] All affected local test suites listed in Phase 3.3 pass.
- [ ] CI required checks on the PR head are green before merge.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled on all three technical decisions (T1: thin pre-plan step calling `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` + tracked follow-up removal issue; T2: Guard 7 `assignee_type` absence + exact 2-member order-insensitive `{assignee_id, assignee_type}` `ignore_changes` set + mutation rows; T3: `brand_survival_threshold = aggregate pattern`). Persisted in `knowledge-base/project/specs/feat-one-shot-14198-git-data-primary-ip-assignee-type/decision-challenges.md`.

### Other Domains Assessed

- **Product / UX:** NONE — backend Terraform/CI workflow fix; zero UI-surface files touched (`ui-surface-terms.md`).
- **Operations / Finance / Legal / Marketing / Sales / Support:** Not implicated — no new vendor, no new spend (`hcloud_primary_ip.git_data_v4` already accounted for in `expenses.md`), no legal/privacy/PII surface, no external messaging.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit] Guard 7 rejects `assignee_type = "server"` (`plugins/soleur/test/terraform-target-parity.test.ts`):** Given `git-data-primary-ip.tf` with `assignee_type = "server"` re-introduced, when `gitDataPrimaryIpViolations` runs, then it returns a violation matching `/the primary IP sets assignee_type/`.
- **[unit] Guard 7 enforces exact 2-member `ignore_changes` set (`plugins/soleur/test/terraform-target-parity.test.ts`):** Given `[assignee_id]`, `[assignee_type]`, `[assignee_id, assignee_type, location]`, `[assignee_id, assignee_id]`, `[]`, `[assignee_id, , assignee_type]`, or a second `ignore_changes = all` line, `gitDataPrimaryIpViolations` returns a violation; given `[assignee_type, assignee_id]` or multi-line trailing-comma `[\n  assignee_id,\n  assignee_type,\n]`, it returns 0 violations.
- **[unit] Guard 7 pins pre-plan untaint step ordering (`plugins/soleur/test/terraform-target-parity.test.ts`):** Given the untaint step deleted or moved after `Terraform plan` (`movedAfterPlan`), `gitDataPrimaryIpViolations` returns a violation.
- **[unit] Untaint helper clears valid tainted instance (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`, Case 1):** Given stubbed `terraform state pull` returning v4 JSON with root-managed `hcloud_primary_ip.git_data_v4` (`status: "tainted"`, `name: "soleur-git-data-ipv4"`, `type: "ipv4"`, `id: "170018211"`, `ip_address: "5.222.97.125"`, `auto_delete: false`, `delete_protection: true`, `labels: {"soleur-role": "git-data"}`), script exits 0, calls `terraform untaint -no-color hcloud_primary_ip.git_data_v4` once, prints `action=untaint` + `outcome=ok`, leaves no tempfile in `$TMPDIR`, and prints zero raw state JSON.
- **[unit] Untaint helper no-ops on clean or absent state (Cases 2–3):** Omitted `"status"` (clean) or absent from `.resources` → exits 0, zero `untaint` calls.

### Regression & Edge-Case Tests (`untaint-git-data-primary-ip.test.sh` Cases 4–20)

- **[unit] Case 4 — Non-canonical integer `id: 170018211`:** Exits 0, calls `terraform untaint` once.
- **[unit] Case 5 — Non-root `module: "module.other"` & `mode: "data"` sibling ignored:** When only a child-module or data-source `hcloud_primary_ip.git_data_v4` is present alongside absent root, exits 0 with zero `untaint` calls.
- **[unit] Cases 6–11 — Attribute safety rejections (exit 1, zero `untaint` calls):** `ip_address: "999.999.999.999"` (Case 6), `ip_address: "5.222.97.125\n"` (trailing newline, Case 7), `id: "0"` or `"170018211\n"` (Case 8), `name: "wrong-ip"` (Case 9), `auto_delete: true` or `delete_protection: false` (Case 10), wrong `labels["soleur-role"]` (Case 11).
- **[unit] Cases 12–16 — Corrupt/unexpected state shape rejections (exit 1, zero `untaint` calls):** 0-byte pull (Case 12), malformed JSON (Case 13, verifying zero state fragment on stderr), `status: false` (Case 14), deposed or indexed instance (Case 15), 2 instances where second follows compliant first (Case 16).
- **[unit] Cases 17–18 — Backend command failures (exit 1):** `terraform state pull` exits 1 (Case 17, zero `untaint` calls); `terraform untaint` exits 1 while writing `./errored.tfstate` under `CI=true` (Case 18, exits 1 AND removes `./errored.tfstate`).
- **[unit] Cases 19–20 — CLI & xtrace hardening:** Unexpected positional arg `foo` exits 64 with zero `terraform` calls (Case 19); `bash -x` invocation exits 78 with zero `terraform` calls (Case 20).
- **[integration] Workflow, census, and discoverability parity:** `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bash tests/scripts/test-destroy-guard-counter-web-platform.sh`, `bash tests/scripts/test-preapply-entrypoint-gate.sh`, `bash tests/scripts/test-jump-holder-gate.sh`, `bun test plugins/soleur/test/workflow-file-size.test.ts`, and `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` all exit 0.

## Dependencies & Risks

### Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Inserting recovery logic inside `Terraform plan` breaks `destroyGuardPrefixViolations` and `_run_apply_halt_span` | High if mis-placed | CI red | Dedicated step strictly between `Terraform init` and `Terraform plan` (Guard 7 `parseYaml` pins placement). |
| Slow R2 state call eats into `apply`'s 39 s timeout-ladder slack | Low | Prod monitor alert (#7587 class) | Step `timeout-minutes: 1` + internal `timeout "${TF_CMD_TIMEOUT_S:-15}"` on both `terraform` calls. |
| `untaint` script leaks raw state or `AWS_*` env vars to GHA logs | Low | High | `umask 077` `mktemp -t` under `$RUNNER_TEMP`, `jq ... 2>/dev/null`, `if`-guarded trap cleanup, CI `errored.tfstate` deletion, xtrace exit 78 at cmd 0. |
| One-time untaint step forgotten and left permanently on `apply` | Medium | Medium | Tracked follow-up removal issue filed in Phase 4 covering all 6 temporary items (CTO ruling T1 dissent); script acts only on exact root-managed `hcloud_primary_ip.git_data_v4` tainted attributes. |
| `PROMOTED_FILES`, `fixture-relative-assert`, or shard manifests fail CI | High if overlooked | CI red | Explicit Phase 3 tasks (`mktemp -t`, `git add` before `fixture-relative-assert.test.sh`, `guard-vacuity-floor.test.sh`, `regenerate-shard-manifest.py`). |

### Precedent-Diff (Deepen-Plan §4.4)

| Behavior | Repo Precedent | This Plan | Intentional Delta |
|---|---|---|---|
| Atomic `0600` state tempfile under `$RUNNER_TEMP` + `jq 2>/dev/null` + trap cleanup | `tests/scripts/lib/stock-preflight-gate.sh:580-622` (`umask 077`, `mktemp -t`, `jq ... 2>/dev/null`) | Same `umask 077`, `export TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"`, `mktemp -t untaint-git-data-primary-ip.XXXXXXXX`, `jq ... 2>/dev/null`, plus `if`-guarded `cleanup()` trap | Standalone script (owns process `EXIT`/`INT`/`TERM` traps cleanly instead of sourced helper preserving caller trap) + CI `errored.tfstate` cleanup on untaint failure. |
| Script test harness with `assert_fixture_dir()`, `STUB_CALLS`, xtrace exit 78, ADR-193 floor | `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.test.sh:1-99` + `scripts/guard-vacuity-floor.test.sh:1255` | Mirrors byte-identical `assert_fixture_dir()`, `STUB_CALLS` stubbing, xtrace exit 78 test, instrument self-test, accounting conservation, literal `UNTAINT_MIN_CASES=20`, and `PROMOTED_FILES` promotion | Stubs `terraform` only (no `doppler` binary needed because script has no Doppler leg). |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do NOT add a `# Rationale: knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md §...` comment to `.github/workflows/apply-web-platform-infra.yml` for the new `###` runbook subsection — `workflow-file-size.test.ts:212-224` enforces a strict bijection between `# Rationale:` pointers and `##` headings.
- Do NOT add `[skip-web-platform-apply]` to any commit message on this PR — the post-merge push-triggered `Apply web-platform infra` run IS the convergence execution.
- Do NOT pass flags like `bash -e` in the workflow step's `run:` line — `test-infra-privileged-tier-census.sh` `G2b` uses `(?!-)` after `bash\s+`.
- In `plugins/soleur/test/terraform-target-parity.test.ts`, keep new mutation rows inside existing `GD7-2` so `TEST_FLOOR = 578` stays exact.

## References & Research

- Tracking issue: #14198
- Parent PR: #14129 (`ba1c3140553bb1ca88a44f7416ca2e534f7fddb6`)
- Blocked B-2 O5 tracker: #14171
- ADRs: ADR-341 (`knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`), ADR-231, ADR-241
- Learnings: `knowledge-base/project/learnings/2026-05-17-sentry-issue-alert-create-dedup-on-action-match-not-conditions.md`, `knowledge-base/project/learnings/2026-10-04-a-create-only-workflow-whose-writing-step-my-suite-never-executed.md`
- Decision challenges: `knowledge-base/project/specs/feat-one-shot-14198-git-data-primary-ip-assignee-type/decision-challenges.md`
