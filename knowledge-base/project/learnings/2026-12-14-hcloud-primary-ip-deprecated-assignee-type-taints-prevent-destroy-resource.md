---
title: "hcloud_primary_ip Deprecated assignee_type Taints prevent_destroy Resource"
date: 2026-12-14
category: infrastructure
tags: [terraform, hetzner, hcloud_primary_ip, prevent_destroy, tainted-state, apply-web-platform-infra]
symptoms:
  - "Warning: Unused Attribute on hcloud_primary_ip.git_data_v4 assignee_type = server"
  - "Error: Provider produced inconsistent result after apply: .assignee_type: was server, now unassigned"
  - "Error: Instance cannot be destroyed — Resource hcloud_primary_ip.git_data_v4 has lifecycle.prevent_destroy set"
module: Infrastructure
component: apps/web-platform/infra
problem_type: integration_issue
resolution_type: code_fix
root_cause: provider_behavior_mismatch
severity: high
related_issues: [14198, 14129, 14200]
---

# hcloud_primary_ip Deprecated `assignee_type` Taints `prevent_destroy` Resource

## Problem

On `hetznercloud/hcloud` `1.63.0`, creating an unassigned `hcloud_primary_ip` with `assignee_type = "server"` (and no `assignee_id`) succeeds in Hetzner Cloud, which returns `assignee_type = "unassigned"`. Terraform rejects the mismatch with `Provider produced inconsistent result after apply` and records the newly created IP in remote state (`web-platform/terraform.tfstate`) with `"status": "tainted"`.

Because `hcloud_primary_ip.git_data_v4` sets `lifecycle { prevent_destroy = true }` (and `delete_protection = true` in Hetzner), subsequent `terraform plan` runs attempt to destroy-and-replace the tainted instance and fail closed with `Error: Instance cannot be destroyed` — even after `assignee_type = "server"` is removed from HCL.

## Root Cause

1. In `hetznercloud/hcloud` `1.63.0`, `assignee_type` is optional/computed when `assignee_id` is omitted and resolves to `"unassigned"` until a server attaches the IP (transitioning to `"server"`).
2. Terraform taints any newly created resource whose post-create read fails provider consistency checks, and `prevent_destroy = true` prevents a plain HCL edit from converging while the taint flag remains in state. An `import {}` block is also invalid because the resource is already in state.

## Solution

1. Remove `assignee_type = "server"` from `apps/web-platform/infra/git-data-primary-ip.tf` and set `lifecycle.ignore_changes = [assignee_id, assignee_type]` so future server attachment via `git_data_host_replace` produces zero drift.
2. Add a temporary, guarded, idempotent pre-plan recovery helper (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`) invoked from `.github/workflows/apply-web-platform-infra.yml::apply` strictly between `Terraform init` and `Terraform plan`. It pulls state into an atomic `0600` tempfile under `$RUNNER_TEMP`, enforces root-managed v4 JSON and all nine unassigned `soleur-git-data-ipv4` invariants (including `assignee_id` null/0 and `assignee_type` null/`"unassigned"` per CTO ruling T3), and runs `terraform untaint -no-color hcloud_primary_ip.git_data_v4` only when tainted and unassigned.
3. Track removal of all six temporary recovery artifacts in #14200 once `Apply web-platform infra` converges green on `main`.
4. Update Guard 7 in `plugins/soleur/test/terraform-target-parity.test.ts` to forbid `assignee_type =` on `hcloud_primary_ip.git_data_v4` and enforce the exact 2-member `ignore_changes` set `{assignee_id, assignee_type}`.

## Prevention

- Always inspect live remote state directly (read-only R2 SigV4 GET) after a `Provider produced inconsistent result after apply` failure before assuming `import {}` or an HCL-only edit will converge — check `"status": "tainted"` against `lifecycle.prevent_destroy`.
- On `hetznercloud/hcloud` `1.63.0`, omit `assignee_type` on unassigned `hcloud_primary_ip` resources and include both `assignee_id` and `assignee_type` in `lifecycle.ignore_changes`.

## Session Errors

1. **`hcloud` CLI absent and `HCLOUD_TOKEN` absent in `prd_terraform`:** The read-only Hetzner token in Doppler `prd_terraform` is named `HCLOUD_TOKEN_READONLY`.
   **Prevention:** Query `doppler secrets --only-names -p soleur -c prd_terraform` first and use `curl` against `https://api.hetzner.cloud/v1/...` with `HCLOUD_TOKEN_READONLY` when `hcloud` is not installed.
2. **`terraform init` in a scratch backend-only dir downloaded all 9 providers from remote state:** Exceeded quick-probe timeout while fetching providers unused by `state pull`.
   **Prevention:** Read `web-platform/terraform.tfstate` directly from R2 via read-only SigV4 GET (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` from `prd_terraform`) for sub-second state inspection.
3. **Extra `"$1"` on line 404 of canonical `assert_fixture_dir()`:** Failed `shellcheck` SC2182 and `fixture-dir-operand-assert.test.sh` inline-drift check.
   **Prevention:** Copy `assert_fixture_dir()` verbatim from `plugins/soleur/test/test-helpers.sh` and diff against the canonical copy immediately.
4. **Pre-existing GD7-2 comment-out mutation broke YAML parsing and missing `\n` in `movedAfterPlanWf`:** `# ${TARGET}` placed `#` at column 1 inside `run: |`, and `${planStepRaw}${untaintStepRaw}` lacked a newline.
   **Prevention:** Keep YAML comments indented inside literal block scalars (`TARGET.replace("-target=", "# -target=")`) and join `extractStep` chunks with `\n`.
5. **`run-registered-suites.sh` did not list uncommitted `untaint-git-data-primary-ip.test.sh`:** `run-registered-suites.sh` enumerates `git ls-tree HEAD` (committed files only), so `regenerate-shard-manifest.py` and `lint-orphan-test-suites.sh` saw the new suite only after committing it.
   **Prevention:** Commit new `apps/web-platform/infra/**/*.test.sh` files before running `scripts/regenerate-shard-manifest.py --group infra --incremental --write` and `scripts/lint-orphan-test-suites.sh`.
6. **Fix-round 1 `gitDataIpBody` offset desynchronization:** Combining space-padded `hclBlankText` offsets with line-truncating `stripHclComments` shifted `lifecycle` slices whenever an inline `#`/`//` comment preceded `lifecycle {`.
   **Prevention:** Produce comment-stripped and string-blanked views from one length-preserving pass (`stripHclAllComments` -> `hclBlankText(cleanAll)`) and include a must-PASS inline-comment control in the mutation test.
7. **Stray untracked file `24` at worktree root:** Flagged by the verification pass before ship.
   **Prevention:** Check `git status --porcelain` before emitting the final review trailer and before ship.
