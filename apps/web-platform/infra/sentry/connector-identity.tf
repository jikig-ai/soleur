# (#12867 C-a, F8, #13894 review ruling A) The bastion's connector-identity channel.
#
# The bastion sends its cloudflared connector id here (stage `tunnel_connector`, detail
# `connector_id=<uuid>`), and the replace guard (tests/scripts/lib/bastion-host-replace-gate.sh,
# _BHRG_ID_PROJECT) reads it from here to tell the bastion's live connector from a web host's.
# It is a SEPARATE project because the web-platform DSN ships in the client bundle: anyone
# holding it could send a forged `tunnel_connector` event there and make the guard pass a
# replace that takes down the sole live connector. This key's DSN is in no bundle, no Doppler
# config and no `NEXT_PUBLIC_*`: the main root reads the sensitive output below through
# `data "terraform_remote_state"`, only while `var.tunnel_connector_holders` contains
# `bastion`, and renders it only inside the bastion's connector block.
#
# The slug is pinned to the guard's literal by bastion-identity-project.test.sh. Boot-stage
# events (warnings included) stay on web-platform; only the id send comes here.
resource "sentry_project" "bastion_identity" {
  organization = var.sentry_org
  teams        = [for t in data.sentry_project.web_platform.teams : t.slug]
  name         = "bastion-identity"
  slug         = "bastion-identity"
  platform     = "other"

  # No default alert rules: this project is read by the guard, never paged on.
  default_rules = false
}

resource "sentry_key" "bastion_identity" {
  organization = var.sentry_org
  project      = sentry_project.bastion_identity.slug
  name         = "bastion-connector-identity"
}

output "bastion_identity_dsn" {
  description = "DSN of the bastion connector-identity key. Read by the main web-platform root via terraform_remote_state, gated on the bastion being a connector holder (#12867 ruling A). Never in Doppler, a client bundle or NEXT_PUBLIC_*."
  value       = sentry_key.bastion_identity.dsn["public"]
  sensitive   = true
}
