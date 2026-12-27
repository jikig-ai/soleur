# A2 (runner_stage >= host): the runner's own Cloudflare Tunnel, its remotely managed ingress
# config with per-ingress origin Access enforcement (CTO ruling T11), and the proxied CNAME.
#
# This root pins cloudflare v5 (5.30.0); apps/web-platform/infra/tunnel.tf is on v4 and is not a
# template. Attribute shapes verified with `terraform providers schema -json` against 5.30.0:
# - the tunnel credential is `tunnel_secret` (the v4 name `secret` fails validate);
# - `config` is a single nested attribute, `ingress` a list of objects, and
#   `origin_request.access` an object {required bool, team_name string, aud_tag list(string)}
#   (the block form `access { }` fails validate).

resource "random_id" "runner_tunnel_secret" {
  count = local.runner_host_count

  # No keepers: the tunnel ignores tunnel_secret, so rotating the credential means replacing
  # the tunnel (new id and CNAME), a separate committed step (CTO ruling F5r).
  byte_length = 32
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "factory_runner" {
  count = local.runner_host_count

  account_id    = local.cf_account_id
  name          = local.runner_tunnel_name
  config_src    = "cloudflare"
  tunnel_secret = random_id.runner_tunnel_secret[0].b64_std

  lifecycle {
    ignore_changes = [tunnel_secret, config_src]
  }
}

data "cloudflare_zero_trust_organization" "factory_runner" {
  count = local.runner_host_count

  account_id = local.cf_account_id
}

locals {
  # The team name is the subdomain prefix of the Zero Trust organization's auth domain
  # (`<team>.cloudflareaccess.com`).
  runner_cf_access_team_name = local.runner_host_count == 1 ? split(".", data.cloudflare_zero_trust_organization.factory_runner[0].auth_domain)[0] : ""
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "factory_runner" {
  count = local.runner_host_count

  account_id = local.cf_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].id

  config = {
    ingress = [
      {
        hostname = local.runner_hostname
        service  = "http://127.0.0.1:8787"
        origin_request = {
          access = {
            required  = true
            team_name = local.runner_cf_access_team_name
            aud_tag   = [cloudflare_zero_trust_access_application.factory_runner[0].aud]
          }
        }
      },
      {
        service = "http_status:404"
      },
    ]
  }
}

# The only resource on the cloudflare.dns alias (Zone.DNS:Edit on soleur.ai, CTO ruling F7);
# main.test.sh pins that exactly one resource names this provider.
resource "cloudflare_dns_record" "factory_runner" {
  count    = local.runner_host_count
  provider = cloudflare.dns

  zone_id = local.soleur_zone_id
  name    = local.runner_hostname
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
  comment = "factory-runner staging tunnel (ADR-352, apps/factory-orchestrator/infra)"
}
