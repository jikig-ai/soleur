# (#12867 C-a, F8, #13894 review ruling A) The bastion's connector-identity DSN, read from the Sentry root's
# sensitive output (sentry/bastion-identity.tf holds the why). Read ONLY while the bastion is a connector holder:
# an unconditional read would tie every plan of this root (the per-merge apply, the drift job) to the Sentry
# root's state. Off (C-a), the count is 0, nothing is read and the render is unchanged. On (C-b), an absent or
# malformed output yields "" and hcloud_server.bastion's identity precondition refuses the plan.
# Same bucket and credentials as this root's own backend (main.tf); a different key.
data "terraform_remote_state" "sentry" {
  count   = contains(var.tunnel_connector_holders, "bastion") ? 1 : 0
  backend = "s3"
  config = {
    bucket                      = "soleur-terraform-state"
    key                         = "web-platform/sentry/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
  }
}

locals {
  # Sensitive end to end (never nonsensitive()); rendered only inside bastion-cloud-init.yml's connector block.
  bastion_identity_dsn = try(data.terraform_remote_state.sentry[0].outputs.bastion_identity_dsn, "")
  bastion_identity_dsn_parts = try(
    regex("^https://(?P<key>[A-Za-z0-9]+)@(?P<host>[A-Za-z0-9.-]+)/(?P<project>[0-9]+)$", local.bastion_identity_dsn),
    { key = "", host = "", project = "" }
  )
}
