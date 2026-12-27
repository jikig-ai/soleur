# F8 real-provider fixture (CTO ruling F8, FR-19). NOT a mock: `mock_provider` never runs a
# provider's configure step, so tests/runner-closed-sets.sh plans this root with the REAL locked
# hcloud and cloudflare providers and no credentials:
#   - runner_stage = none, hcloud token null and HCLOUD_TOKEN unset: plans clean (the coalesce
#     placeholder satisfies the provider's 64-character check with zero hcloud resources);
#   - runner_stage = access, runner_enabled = true, token null: fails on the runner_guard
#     precondition, never on the provider;
#   - the cloudflare.dns alias at none with its token null, CLOUDFLARE_API_TOKEN unset and set.
# The two provider blocks below must stay token-for-token equal to ../../../main.tf (a
# runner-closed-sets.sh row compares them), and the guard preconditions copy runner-guards.tf.
# No backend: the test copies this file and the root's .terraform.lock.hcl into a throwaway
# directory, so the providers resolve to exactly the root's locked releases; nothing is applied.

terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.63.0"
    }
  }
}

variable "runner_stage" {
  type    = string
  default = "none"
}

variable "runner_enabled" {
  type    = bool
  default = false
}

variable "hcloud_token_factory" {
  type      = string
  sensitive = true
  default   = null
}

variable "cf_api_token_dns_edit" {
  type      = string
  sensitive = true
  default   = null
}

provider "cloudflare" {
  alias     = "dns"
  api_token = var.cf_api_token_dns_edit

  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

provider "hcloud" {
  token = coalesce(var.hcloud_token_factory, format("%064d", 0))
}

resource "terraform_data" "runner_guard" {
  count = 1

  lifecycle {
    precondition {
      condition     = var.runner_stage == "none" || var.runner_enabled
      error_message = "runner_stage above none requires runner_enabled = true."
    }

    precondition {
      condition     = !var.runner_enabled || length(var.hcloud_token_factory == null ? "" : var.hcloud_token_factory) == 64
      error_message = "runner_enabled requires TF_VAR_hcloud_token_factory."
    }
  }
}

resource "hcloud_firewall" "factory_runner" {
  count = var.runner_enabled ? 1 : 0
  name  = "f8-fixture-never-applied"

  depends_on = [terraform_data.runner_guard]
}

resource "cloudflare_dns_record" "factory_runner" {
  count    = var.runner_stage == "host" ? 1 : 0
  provider = cloudflare.dns

  zone_id = "00000000000000000000000000000000"
  name    = "f8-fixture-never-applied.invalid"
  type    = "CNAME"
  content = "f8-fixture.invalid"
  proxied = true
  ttl     = 1

  depends_on = [terraform_data.runner_guard]
}
