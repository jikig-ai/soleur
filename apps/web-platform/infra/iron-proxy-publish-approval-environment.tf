# The owner's click in front of publishing our own iron-proxy image (#14436). The `approve` job of
# .github/workflows/iron-proxy-image-mirror.yml names this environment, so a `mode=mirror` run waits for
# the reviewer before any job builds, pushes or signs. The click is never delegated.
#
# Same shape and same reasons as key-rotate-approval-environment.tf, which has the full account: a
# dedicated job with no secret, because `infra-privileged` must keep zero reviewers; the main-only branch
# policy, because a dispatch runs the selected ref's workflow; and three defences against an environment
# that GitHub creates unprotected when a job names a missing one: this file, its two -target= lines in
# apply-web-platform-infra.yml, and the approve job's live read of the rules (plus REVIEWERS_RATCHET in
# plugins/soleur/test/terraform-target-parity.test.ts).
#
# One difference: can_admins_bypass = false, so an administrator cannot start the publish without the
# review. No such environment existed on 2026-12-27, so nothing is adopted or imported.
resource "github_repository_environment" "iron_proxy_publish_approval" {
  repository        = "soleur"
  environment       = "iron-proxy-publish-approval"
  can_admins_bypass = false

  reviewers {
    users = [54279]
  }

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

resource "github_repository_environment_deployment_policy" "iron_proxy_publish_approval_main" {
  repository     = "soleur"
  environment    = github_repository_environment.iron_proxy_publish_approval.environment
  branch_pattern = "main"

  lifecycle {
    prevent_destroy = true
  }
}
