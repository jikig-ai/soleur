# A3 (runner_stage >= tunnel_up): the three runner-config secrets in soleur-factory-runner/stg.
# The host's secret-fetch unit polls the Doppler download API and picks them up within 60 s
# (CTO ruling T17a). WORKER_ORIGIN is not a secret: it is templated into runner-cloud-init.yml
# inside the keyless-render hash (T17(d), F22).
#
# v5 has no token attribute on the tunnel resource, hence the data source.

data "cloudflare_zero_trust_tunnel_cloudflared_token" "factory_runner" {
  count = local.runner_tunnel_up_count

  account_id = local.cf_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].id
}

resource "doppler_secret" "runner_tunnel_token" {
  count = local.runner_tunnel_up_count

  project = doppler_project.factory_runner[0].name
  config  = doppler_environment.factory_runner_stg[0].slug
  name    = "TUNNEL_TOKEN"
  value   = data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner[0].token
}

resource "doppler_secret" "runner_dispatch_hmac_secret" {
  count = local.runner_tunnel_up_count

  project = doppler_project.factory_runner[0].name
  config  = doppler_environment.factory_runner_stg[0].slug
  name    = "FACTORY_RUNNER_DISPATCH_HMAC_SECRET"
  value   = random_password.runner_dispatch_hmac_secret[0].result
}

# CALLBACK_HMAC_SECRET is the one named shared secret (CTO ruling F10): the Worker, the runner
# and the operator drill hold the same random_password.callback_hmac_secret.
resource "doppler_secret" "runner_callback_hmac_secret" {
  count = local.runner_tunnel_up_count

  project = doppler_project.factory_runner[0].name
  config  = doppler_environment.factory_runner_stg[0].slug
  name    = "CALLBACK_HMAC_SECRET"
  value   = random_password.callback_hmac_secret.result
}
