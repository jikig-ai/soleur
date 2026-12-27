# #10582 / ADR-241 (G1b) — the ssh-bridge carrier: an unattended main-only `ssh-bridge`
# GitHub environment plus the narrow `soleur-ssh-bridge` Doppler project holding only
# the SSH bridge credential trio consumed by `.github/actions/cf-tunnel-ssh-bridge/action.yml`.
#
# WHY THIS FILE HOLDS NO SECRET, NO TOKEN AND NO DATA SOURCE.
#
# Everything this root creates lands in `web-platform/terraform.tfstate`, and the
# `prd_terraform` backend keys READ that object (ADR-241 D3/D4, ADR-320). A
# `doppler_secret`, a `doppler_service_token`, a `data "doppler_secret(s)"`, or a
# `github_actions_*_secret` on this project would put the values, or a token that reads
# them, straight back into the tier this move exists to evict them from. The project
# and the environment are the CARRIERS; the operator-run seed (Stage O-SSH-1) copies
# the values in hash-equal and mints the read token between PR-A and PR-B.
#
# Same narrow D11 carrier shape as deploy-channel-environment.tf (#9294) and
# infra-app-project.tf; Census Guard 7 (tests/scripts/test-infra-privileged-tier-census.sh)
# enforces it for this project too.
#
# Every resource here is in the `-target=` allow-list of apply-web-platform-infra.yml.
# A bare *.tf file is pruned by that filter and would never apply.

# --- The unattended ssh-bridge environment -------------------------------------
#
# Distinct from `web-platform-infra-apply` and `workspaces-luks-cutover`, which carry
# a required reviewer. This environment has zero reviewers and exists strictly to carry
# the `main`-only branch policy for read-only/probe SSH bridge callers
# (jump-dial-probe, workspaces-luks-verify, workspaces-luks-cutover::preflight, and
# workspaces-luks-cutover::cutover_dry_run) without handing them HCLOUD_TOKEN or R2
# state credentials (ADR-241 D11).
resource "github_repository_environment" "ssh_bridge" {
  repository  = "soleur"
  environment = "ssh-bridge"

  # NO `reviewers` block: unattended read-only/probe callers must auto-approve.
  # LOAD-BEARING: omitting deployment_branch_policy leaves the environment with NO
  # branch restriction, allowing any branch to read its secrets.
  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }

  # Deliberately no `prevent_destroy` here or on the policy below: environment secrets die with the environment.
}

# Paired named branch list for `custom_branch_policies = true` above; both halves
# are required so strictly `main` may deploy to `ssh-bridge`.
resource "github_repository_environment_deployment_policy" "ssh_bridge_main" {
  repository     = "soleur"
  environment    = github_repository_environment.ssh_bridge.environment
  branch_pattern = "main"
}

# --- The narrow ssh-bridge Doppler project -------------------------------------
#
# A dedicated PROJECT (not a `prd_*` branch config of `soleur`) holding ONLY the SSH
# bridge trio, so a leaked read token reaches nothing outside the SSH bridge family.
# CI reads it through DOPPLER_TOKEN_SSH_BRIDGE, a GitHub ENVIRONMENT secret seeded on
# `ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, and
# `workspaces-luks-cutover` via `gh secret set --env` (never Terraform).
resource "doppler_project" "ssh_bridge" {
  name = "soleur-ssh-bridge"
  # Doppler's API caps `description` at 255 bytes; scripts/lint-doppler-description-length.py enforces it.
  description = "#10582 ADR-241: the narrow Tier-B project holding only the SSH bridge credential trio for CI tunnel bridge callers, isolated from whole-project soleur-infra-privileged. Operator-supplied; never in tfstate."

  lifecycle {
    prevent_destroy = true
  }
}

# A TF-created doppler_project is created bare (no default configs), so declaring `prd`
# creates the isolated root config that the `ssh-bridge-read` service token targets.
resource "doppler_environment" "ssh_bridge_prd" {
  project = doppler_project.ssh_bridge.name
  slug    = "prd"
  name    = "Production"

  lifecycle {
    prevent_destroy = true
  }
}
