# factory-orchestrator (staging): ADR-344 Gate 2 Cloudflare Strangler substrate.
#
# Targets ONLY the main `Soleur` Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`).
# Isolated from:
# - `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`, ADR-341 Guard 3)
# - Retiring legacy account (`4d5ba6f096b2686fbdd404167dd4e125`, #13199)
# - Production `apps/web-platform/infra/tunnel.tf` and `deploy.soleur.ai` Access trio (ADR-241)
#
# NOT isolated from the production zone's DNS (ADR-352 D14, CTO ruling F7): the `cloudflare.dns`
# alias below holds a Zone.DNS:Edit token for soleur.ai (`soleur/prd_terraform`
# `CF_API_TOKEN_DNS_EDIT`, read into process memory by scripts/runner-apply.sh) and manages exactly
# one resource, `cloudflare_dns_record.factory_runner` (main.test.sh pins the count). The runner
# host lives in its own Hetzner project (`hcloud_token_factory`, ADR-352).
#
# Applied ONLY with explicit per-command operator go-ahead (`hr-menu-option-ack-not-prod-write-auth`).
# No CI workflow applies this root.
#
# State backend uses the Soleur account's literal R2 endpoint so this new root
# never adds to the frozen legacy R2 census (`r2-legacy-endpoint-shrink.test.ts`).

terraform {
  backend "s3" {
    bucket                      = "soleur-terraform-state"
    key                         = "factory-orchestrator/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
    use_lockfile                = false # R2 has no S3 conditional writes: one operator applies at a time.
  }

  required_providers {
    cloudflare = {
      source = "cloudflare/cloudflare"
      # 5.30.0 is the first release that stops re-sending Durable Object
      # migrations on every apply and supports native EU jurisdiction on R2,
      # Queues, and Workflows (same pin as apps/keyward/infra/main.tf).
      version = "~> 5.30"
    }
    doppler = {
      source  = "DopplerHQ/doppler"
      version = "~> 1.21"
    }
    hcloud = {
      source = "hetznercloud/hcloud"
      # Same release as apps/web-platform/infra. The hash-only `user_data` in state
      # (userDataHashSum) was measured on 1.63.0; raising this pin needs a fresh
      # measurement recorded with the bump (ADR-352, CTO ruling F12).
      version = "~> 1.63.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
  required_version = ">= 1.7"
}

provider "cloudflare" {
  api_token = var.cf_factory_api_token

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s), matching
  # apps/keyward/infra/main.tf and apps/web-platform/infra/main.tf (#10643).
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Zone.DNS:Edit on soleur.ai only (F7). Its one consumer is cloudflare_dns_record.factory_runner;
# runner_guard requires the token from runner_stage = host on. Set rollback-host-to-access needs it below
# that stage too: it deletes the record. For any other set below `host` the token may be null: measured on
# Terraform 1.10.5 with provider 5.30.0, a plan with a null token and a zero-count `cloudflare_dns_record`
# succeeds.
provider "cloudflare" {
  alias     = "dns"
  api_token = var.cf_api_token_dns_edit

  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

provider "doppler" {
  doppler_token = var.doppler_token_tf
}

# The 1.63.0 provider refuses a null token (`Missing Hetzner Cloud API token`) and a token that is
# not 64 characters at configure time, even with zero hcloud resources, so a null or "" token gets
# a 64-zero placeholder that plans `No changes` while no hcloud resource exists (CTO ruling F8).
# runner_guard requires a real 64-character token whenever runner_enabled is true.
provider "hcloud" {
  token = coalesce(var.hcloud_token_factory, format("%064d", 0))
}
