# The narrow Doppler project and the new Access service token (CTO E1, R1).

resource "doppler_project" "ci_ssh" {
  name        = "soleur-ci-ssh"
  description = "Narrow custody of the CI SSH key and its Cloudflare Access service token (#13786, epic #12867). Written only by apps/web-platform/infra/ci-ssh-key-root."

  lifecycle {
    prevent_destroy = true
  }
}

resource "doppler_environment" "ci_ssh_prd" {
  project = doppler_project.ci_ssh.name
  slug    = "prd"
  name    = "Production"

  lifecycle {
    prevent_destroy = true
  }
}

# A NEW token, distinct by name from the main root's github-actions-ci-ssh, so both are admitted side by side until M4
# destroys the old one. duration is set at creation. Whether changing it forces replacement in provider 4.52.7 is
# unverified: `terraform providers schema -json` carries no ForceNew field. M3 settles it before remint, citing the
# provider's v4.52.7 schema source or a recorded plan; until then prevent_destroy makes a replacing change fail at plan.
# No min_days_for_renewal: renewal is M3's reviewed remint, and the account-wide
# cloudflare_notification_policy.service_token_expiry (tunnel.tf) alerts 7 days before expiry.
resource "cloudflare_zero_trust_access_service_token" "ci_ssh" {
  account_id = var.cf_account_id
  name       = "github-actions-ci-ssh-key-root"
  duration   = "8760h"

  lifecycle {
    create_before_destroy = true
    prevent_destroy       = true
  }
}

locals {
  # The existing ssh. Access application, owned by the main root (cloudflare_zero_trust_access_application.ssh in
  # tunnel.tf). A committed literal so this root never reads the main root's state, and so a moved application stops
  # the plan for review instead of silently retargeting the policy; confirmed 2026-12-13 by a read-only
  # GET /zones/<CF_ZONE_ID>/access/apps (domain ssh.soleur.ai), recorded in the M1 PR body.
  ssh_access_application_id = "51557936-6eca-4062-94e3-2ba0f8aec58f"
}

# The live application, read at plan time (var.cf_zone_id is known, so this adds no resource_changes entry; a deferred
# read would be a `read` action, which the allowlist refuses). The precondition below compares it to the literal, so a
# replaced or moved application fails every plan with a named cause instead of planning a create against a dead id.
# What prevents the deletion itself is prevent_destroy on the main root's application in tunnel.tf (CTO V1).
data "cloudflare_zero_trust_access_application" "ssh" {
  zone_id = var.cf_zone_id
  domain  = "ssh.soleur.ai"
}

# This root's own non_identity policy on the ssh application, including its own token by reference, so M3's remint
# updates it in the same apply as the new token. Zone-scoped like the application and the main root's policy (CTO Z1).
# Precedence 2: the main root's "Allow GitHub Actions CI SSH" holds 1 (read 2026-12-13). A clash is not seen at plan time:
# it fails the first apply's policy create, after the token and the Doppler objects exist (runbook recovery section).
resource "cloudflare_zero_trust_access_policy" "ci_ssh_service_token" {
  zone_id        = var.cf_zone_id
  application_id = local.ssh_access_application_id
  name           = "Allow GitHub Actions CI SSH (ci-ssh-key-root)"
  decision       = "non_identity"
  precedence     = 2

  include {
    service_token = [cloudflare_zero_trust_access_service_token.ci_ssh.id]
  }

  lifecycle {
    precondition {
      condition     = data.cloudflare_zero_trust_access_application.ssh.id == local.ssh_access_application_id
      error_message = "The live ssh. Access application's id differs from local.ssh_access_application_id: the application was replaced or moved. Update the literal in a reviewed PR (and the main root's prevent_destroy note in tunnel.tf)."
    }
  }
}

# The bridge sends client_id as CF-Access-Client-Id; .id is the token's UUID, which only the policy above uses. Wiring
# .id here would break every caller at M3.
resource "doppler_secret" "ci_ssh_access_token_id" {
  project    = doppler_project.ci_ssh.name
  config     = doppler_environment.ci_ssh_prd.slug
  name       = "CI_SSH_ACCESS_TOKEN_ID"
  value      = cloudflare_zero_trust_access_service_token.ci_ssh.client_id
  visibility = "masked"

  lifecycle {
    prevent_destroy = true
  }
}

resource "doppler_secret" "ci_ssh_access_token_secret" {
  project    = doppler_project.ci_ssh.name
  config     = doppler_environment.ci_ssh_prd.slug
  name       = "CI_SSH_ACCESS_TOKEN_SECRET"
  value      = cloudflare_zero_trust_access_service_token.ci_ssh.client_secret
  visibility = "masked"

  lifecycle {
    prevent_destroy = true
  }
}
