# The deploy watcher's read-only token (P6). It cannot change anything. What
# it reads (apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts):
#   account Workers Scripts Read: keyward's content, settings, subdomain,
#     custom domains and deployments; the account's Durable Object namespaces;
#     every other Worker script's settings (foreign KeywardDO binders);
#   account Pages Read: Pages projects' Functions bindings (foreign binders).
# Both are scoped to the dedicated keyward account; no zone read (the account has
# no zone). None of these returns a secret.
data "cloudflare_account_api_token_permission_groups_list" "workers_scripts_read" {
  account_id = local.cf_account_id
  name       = "Workers%20Scripts%20Read"
}

data "cloudflare_account_api_token_permission_groups_list" "pages_read" {
  account_id = local.cf_account_id
  name       = "Pages%20Read"
  scope      = "com.cloudflare.api.account"
}

resource "cloudflare_account_token" "keyward_watch" {
  provider   = cloudflare.minter
  account_id = local.cf_account_id
  name       = "keyward-deploy-watch (read-only)"
  expires_on = var.watch_token_expires_on

  policies = [
    {
      effect = "allow"
      permission_groups = [
        { id = one(data.cloudflare_account_api_token_permission_groups_list.workers_scripts_read.result).id },
        { id = one(data.cloudflare_account_api_token_permission_groups_list.pages_read.result).id },
      ]
      resources = jsonencode({ "com.cloudflare.api.account.${local.cf_account_id}" = "*" })
    },
  ]

  lifecycle {
    # Read-only by construction: every group the policies grant must be a Read group.
    precondition {
      condition = alltrue([
        for g in concat(
          data.cloudflare_account_api_token_permission_groups_list.workers_scripts_read.result,
          data.cloudflare_account_api_token_permission_groups_list.pages_read.result,
        ) : endswith(g.name, " Read")
      ])
      error_message = "keyward_watch must grant only Read permission groups."
    }
  }
}

resource "doppler_secret" "keyward_watch_cf_token" {
  project = "soleur"
  config  = "prd"
  name    = "KEYWARD_WATCH_CF_TOKEN"
  value   = cloudflare_account_token.keyward_watch.value
}

