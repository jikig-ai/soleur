# A1 (runner_stage >= access): the runner's Cloudflare Access service token, policy and
# application for factory-runner-staging.soleur.ai, the runner dispatch HMAC secret, and the
# Worker-side copies in soleur/dev_factory_staging (ADR-352 D14).
#
# The policy includes only this service token (never any_valid_service_token or everyone;
# main.test.sh refuses both). The runner dispatch secret is a random_password distinct from the
# sink's FACTORY_DISPATCH_HMAC_SECRET (CTO ruling F10). No FACTORY_RUNNER_* Worker binding is
# added here: the Worker flip is #14327 (Apply B).

# Rotation (#14450). Set no client_secret_version and no previous_client_secret_expires_at until the first rotation: the
# provider requires both or neither, and creates the token at version 1. A rotation sets both as literals in one PR (the
# next integer, and a UTC time "YYYY-MM-DDTHH:MM:SSZ" at which the old secret ends), applied as set token-rotation of
# scripts/runner-apply.sh. After that both stay, and the version only rises. Procedure:
# knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md, section "Factory runner token".
resource "cloudflare_zero_trust_access_service_token" "factory_runner" {
  count = local.runner_access_count

  account_id                        = local.cf_account_id
  name                              = "soleur-factory-runner-staging"
  duration                          = "8760h"
  client_secret_version             = 2
  previous_client_secret_expires_at = "2027-01-01T00:00:00Z"

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_zero_trust_access_policy" "factory_runner" {
  count = local.runner_access_count

  account_id = local.cf_account_id
  name       = "soleur-factory-runner-staging-service-token"
  decision   = "non_identity"

  include = [
    {
      service_token = {
        token_id = cloudflare_zero_trust_access_service_token.factory_runner[0].id
      }
    },
  ]

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_zero_trust_access_application" "factory_runner" {
  count = local.runner_access_count

  account_id                = local.cf_account_id
  name                      = "soleur-factory-runner-staging"
  domain                    = local.runner_hostname
  type                      = "self_hosted"
  session_duration          = "15m"
  service_auth_401_redirect = true

  policies = [
    {
      id         = cloudflare_zero_trust_access_policy.factory_runner[0].id
      precedence = 1
    },
  ]
}

# Rotation is a host replace driven by runner_secret_generation (CTO rulings F5, F5r): one
# attended host-stage apply moves this secret, its Doppler copies and the host together.
resource "random_password" "runner_dispatch_hmac_secret" {
  count = local.runner_access_count

  length  = 48
  special = false

  keepers = {
    generation = tostring(var.runner_secret_generation)
  }
}

resource "doppler_secret" "runner_worker_dispatch_hmac_secret" {
  count = local.runner_access_count

  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_RUNNER_DISPATCH_HMAC_SECRET"
  value   = random_password.runner_dispatch_hmac_secret[0].result
}

resource "doppler_secret" "runner_worker_access_client_id" {
  count = local.runner_access_count

  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_RUNNER_ACCESS_CLIENT_ID"
  value   = cloudflare_zero_trust_access_service_token.factory_runner[0].client_id
}

resource "doppler_secret" "runner_worker_access_client_secret" {
  count = local.runner_access_count

  project = "soleur"
  config  = doppler_config.factory_staging.name
  name    = "FACTORY_RUNNER_ACCESS_CLIENT_SECRET"
  value   = cloudflare_zero_trust_access_service_token.factory_runner[0].client_secret
}
