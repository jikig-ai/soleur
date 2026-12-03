# apps/web-platform/infra/r2-soleur-account.tf
#
# #13199 P2 (Ref #12931, ADR-329 amendment 2026-12-01): the three TARGET R2 buckets on the Soleur
# account. They are EMPTY until each group's cutover (#13199 P3 onward); nothing reads or writes them
# yet. Every live R2 consumer (the state backends, the LUKS header escrow doppler_secrets,
# local.r2_s3_endpoint, cf_r2_account_id, the apps/cla-evidence root) still points at the legacy
# account until its own cutover PR.
#
# NO doppler_secret AND NO CONSUMER HERE, by design: a consumer lands in its group's own file at
# cutover (r2-soleur-account.test.sh refuses anything but the three buckets in this file).
#
# SAME NAMES AS THE LEGACY BUCKETS, ON PURPOSE. Bucket names are per account, so these do not collide
# with the legacy buckets on the other account, and Terraform keys state on the ADDRESS (the
# `*_soleur` suffix), not on the name. `account_id = var.cf_account_id` is the point of this file,
# not a typo: do NOT "fix" it back to var.cf_r2_account_id.
#
# THE ADDRESSES ARE PERMANENT. `name` and `location` force replacement in cloudflare provider 4.52.7,
# and prevent_destroy turns that into a plan-time error. A later rename or move is a new address plus
# `moved {}` blocks, with the push-apply -target= list, the encryption-posture ledger rows and
# r2-soleur-account.test.sh edited in the same PR.
#
# WEUR is a PLACEMENT HINT, not a jurisdiction (the workspaces-luks-header.tf paragraph, #7624): these
# buckets sit on Cloudflare's `default` (non-EU-tier) jurisdiction, and custody by Cloudflare, Inc. (US)
# is a Chapter V transfer irrespective of where the bytes rest. cloudflare_r2_bucket in provider 4.x has
# no `jurisdiction` argument. Do NOT cite these lines as an EU-residency safeguard.
#
# autonomy-considered: provider-mint-applied (cloudflare.r2_soleur alias; its token CF_API_TOKEN_R2_SOLEUR was minted into Tier B before merge, #13199 comment 7358108628).

resource "cloudflare_r2_bucket" "terraform_state_privileged_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-terraform-state-privileged"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_r2_bucket" "workspaces_luks_header_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-workspaces-luks-header"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_r2_bucket" "workspaces_luks_header_web_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-workspaces-luks-header-web"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}
