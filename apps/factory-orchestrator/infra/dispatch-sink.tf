# Isolated Gate 2 Staging Dispatch Sink Worker and Cloudflare Workers Custom Domain
# for `dispatch-staging.soleur.ai` (CTO Rulings T1 & T2).
#
# - Dedicated stateless Worker (`soleur-factory-dispatch-sink-staging`) with ZERO
#   DO, R2, Queue, Workflow, or unrelated secret bindings
# - `workers.dev` disabled (`enabled = false`, `previews_enabled = false`) so the
#   only reachable ingress is the Access-protected custom domain
# - `depends_on` pins Access application + policy creation before custom domain binding
# - No `prevent_destroy`: disposable Gate 2 harness fixture retired at Gate 3

resource "cloudflare_workers_script" "factory_dispatch_sink" {
  account_id     = local.cf_account_id
  script_name    = local.dispatch_sink_script_name
  main_module    = "dispatch-sink.js"
  content_file   = local.dispatch_sink_dist_file
  content_sha256 = filesha256(local.dispatch_sink_dist_file)
  content_type   = "application/javascript+module"

  compatibility_date = "2026-11-01"

  bindings = [
    {
      type = "plain_text"
      name = "DISPATCH_ORIGIN"
      text = "https://${local.dispatch_hostname}"
    },
    {
      type = "plain_text"
      name = "ACCESS_AUD"
      text = cloudflare_zero_trust_access_application.factory_staging_dispatch.aud
    },
    {
      type = "secret_text"
      name = "FACTORY_DISPATCH_HMAC_SECRET"
      text = random_password.dispatch_hmac_secret.result
    },
  ]

  observability = {
    enabled = true
    logs = {
      enabled         = true
      invocation_logs = false
    }
  }
}

resource "cloudflare_workers_script_subdomain" "factory_dispatch_sink" {
  account_id       = local.cf_account_id
  script_name      = cloudflare_workers_script.factory_dispatch_sink.script_name
  enabled          = false
  previews_enabled = false
}

resource "cloudflare_workers_custom_domain" "factory_dispatch_sink" {
  account_id       = local.cf_account_id
  zone_id          = local.soleur_zone_id
  hostname         = local.dispatch_hostname
  service          = cloudflare_workers_script.factory_dispatch_sink.script_name
  enabled          = true
  previews_enabled = false

  depends_on = [
    cloudflare_zero_trust_access_application.factory_staging_dispatch,
    cloudflare_zero_trust_access_policy.factory_staging_dispatch,
  ]
}
