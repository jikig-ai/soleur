# The deploy watcher's read-only token (P6). It can read the script, which
# holds no secret; it cannot change anything.
data "cloudflare_account_api_token_permission_groups_list" "workers_scripts_read" {
  account_id = var.cf_account_id
  name       = "Workers%20Scripts%20Read"
}

resource "cloudflare_account_token" "keyward_watch" {
  provider   = cloudflare.minter
  account_id = var.cf_account_id
  name       = "keyward-deploy-watch (read-only)"
  expires_on = var.watch_token_expires_on

  policies = [
    {
      effect = "allow"
      permission_groups = [
        { id = one(data.cloudflare_account_api_token_permission_groups_list.workers_scripts_read.result).id },
      ]
      resources = jsonencode({ "com.cloudflare.api.account.${var.cf_account_id}" = "*" })
    },
  ]
}

resource "doppler_secret" "keyward_watch_cf_token" {
  project = "soleur"
  config  = "prd"
  name    = "KEYWARD_WATCH_CF_TOKEN"
  value   = cloudflare_account_token.keyward_watch.value
}

# Not a secret; written next to the token so the watcher reads both from one place.
resource "doppler_secret" "keyward_watch_cf_account_id" {
  project = "soleur"
  config  = "prd"
  name    = "KEYWARD_WATCH_CF_ACCOUNT_ID"
  value   = var.cf_account_id
}
