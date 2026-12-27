# Dedicated staging Cloudflare Access service token, policy, and application for
# `dispatch-staging.soleur.ai`, plus the staging Doppler branch config (`dev_factory_staging`).
#
# Separate from the production web-platform deploy trio (`deploy.soleur.ai`,
# ADR-241 / CTO Ruling T4). Zero edits to `apps/web-platform/infra/tunnel.tf`.

resource "cloudflare_zero_trust_access_service_token" "factory_staging_dispatch" {
  account_id = local.cf_account_id
  name       = "soleur-factory-staging-dispatch"
  duration   = "8760h"

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_zero_trust_access_policy" "factory_staging_dispatch" {
  account_id = local.cf_account_id
  name       = "soleur-factory-staging-dispatch-service-token"
  decision   = "non_identity"

  include = [
    {
      service_token = {
        token_id = cloudflare_zero_trust_access_service_token.factory_staging_dispatch.id
      }
    },
  ]

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_zero_trust_access_application" "factory_staging_dispatch" {
  account_id                = local.cf_account_id
  name                      = "soleur-factory-staging-dispatch"
  domain                    = local.dispatch_hostname
  type                      = "self_hosted"
  session_duration          = "15m"
  service_auth_401_redirect = true

  policies = [
    {
      id         = cloudflare_zero_trust_access_policy.factory_staging_dispatch.id
      precedence = 1
    },
  ]
}

# Staging Doppler branch config under the `dev` environment so staging Factory
# Orchestrator secrets never collide with `prd` or `prd_terraform`. As a branch config it
# inherits every soleur/dev secret (CTO ruling T10). That is acceptable because no machine
# token is minted for it and only Terraform reads it; main.test.sh asserts this root declares no
# doppler_service_token.
# `project = "soleur"` is pinned as a literal (never a variable) so the Tier-B
# D11 census (`test-infra-privileged-tier-census.sh` G7c/G7k) statically proves
# no resource targets the narrow privileged projects.
resource "doppler_config" "factory_staging" {
  project     = "soleur"
  environment = "dev"
  name        = "dev_factory_staging"
}

resource "doppler_secret" "cf_account_id" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "CF_ACCOUNT_ID"
  value   = local.cf_account_id
}

resource "doppler_secret" "worker_origin" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "WORKER_ORIGIN"
  value   = var.worker_origin
}

resource "doppler_secret" "staging_dispatch_url" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_STAGING_DISPATCH_URL"
  value   = local.dispatch_url
}

resource "doppler_secret" "staging_access_client_id" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_STAGING_ACCESS_CLIENT_ID"
  value   = cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_id
}

resource "doppler_secret" "staging_access_client_secret" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_STAGING_ACCESS_CLIENT_SECRET"
  value   = cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_secret
}

resource "doppler_secret" "callback_hmac_secret" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "CALLBACK_HMAC_SECRET"
  value   = random_password.callback_hmac_secret.result
}

resource "doppler_secret" "dispatch_hmac_secret" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_DISPATCH_HMAC_SECRET"
  value   = random_password.dispatch_hmac_secret.result
}

resource "doppler_secret" "main_guard_internal_secret" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "MAIN_GUARD_INTERNAL_SECRET"
  value   = random_password.main_guard_internal_secret.result
}

resource "doppler_secret" "repair_attestation_secret" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "REPAIR_ATTESTATION_SECRET"
  value   = random_password.repair_attestation_secret.result
}

resource "doppler_secret" "privacy_hmac_secret" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "PRIVACY_HMAC_SECRET"
  value   = random_password.privacy_hmac_secret.result
}

resource "doppler_secret" "factory_supabase_url" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_SUPABASE_URL"
  value   = var.factory_supabase_url
}

resource "doppler_secret" "factory_supabase_service_role_key" {
  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"
  value   = var.factory_supabase_service_role_key
}
