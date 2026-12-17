# GitHub Environment with a required-reviewer protection rule for the Credential Broker
# FR-S2 workflow_dispatch probe (#11637 PR-3d3b Part 1, #13946, TR4). Mirrors
# github_repository_environment.key_rotate_approval (key-rotate-approval-environment.tf).
#
# TWO-PR ORDERING (#6780 vacuous-gate learning, TR4): a GitHub environment REFERENCED by a
# workflow before Terraform creates it auto-creates UNPROTECTED on first use — zero reviewers,
# any branch, and no diff reports the downgrade. PR 1 declares this environment in Terraform
# and adds both addresses to apply-web-platform-infra.yml's per-merge `-target=` allow-list
# with ZERO workflows referencing `environment: fr-s2-probe`. PR 2 lands the workflow_dispatch
# FR-S2 probe only after PR 1 merges and apply-web-platform-infra.yml creates the protected
# environment on `main`.
#
# reviewers.users takes numeric GitHub user IDs — 54279 = @deruelle (the operator/founder),
# matching every reviewer-gated environment in this root and pinned by REVIEWERS_RATCHET in
# plugins/soleur/test/terraform-target-parity.test.ts.
#
# CREATION, NOT ADOPTION. Confirmed absent via `gh api repos/jikig-ai/soleur/environments`
# (2026-12-17), so no import block is needed.
resource "github_repository_environment" "fr_s2_probe" {
  repository  = "soleur"
  environment = "fr-s2-probe"

  reviewers {
    users = [54279]
  }

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

# Main-only deployment policy enabled by `custom_branch_policies = true` above.
# `prevent_destroy` makes a replace or destroy of the main-only pin a hard plan error.
resource "github_repository_environment_deployment_policy" "fr_s2_probe_main" {
  repository     = "soleur"
  environment    = github_repository_environment.fr_s2_probe.environment
  branch_pattern = "main"

  lifecycle {
    prevent_destroy = true
  }
}
