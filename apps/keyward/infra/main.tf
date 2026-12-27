# keyward: off-provider authenticated key release for git-data LUKS (ADR-341).
#
# Applied ONLY from the operator's machine, attended, through
# `apps/keyward/bin/keyward-admin.ts deploy` (CTO D2, C6). No CI workflow
# applies this root: whoever can deploy the Worker can read every KEK, so
# deploy custody equals KEK custody. The deploy token is never stored in
# Doppler or GitHub. The KEK is never a Terraform input, output or state
# attribute (Guard 3, main.test.sh).

# State stays on the legacy R2 endpoint below, outside both the main and the
# keyward Cloudflare accounts, until #13199 P4 moves it without an apply (T3).
terraform {
  # #13199 P4: Soleur account (ADR-329 amendment)
  backend "s3" {
    bucket                      = "soleur-terraform-state"
    key                         = "keyward/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
    use_lockfile                = false # R2 has no S3 conditional writes: one operator applies at a time (README).
  }

  required_providers {
    cloudflare = {
      source = "cloudflare/cloudflare"
      # 5.30.0 is the first release that stops re-sending Durable Object
      # migrations on every apply. Dependency-age exception: PR #13622 body.
      version = "~> 5.30"
    }
    doppler = {
      source  = "DopplerHQ/doppler"
      version = "~> 1.21"
    }
  }
  required_version = ">= 1.7"
}

# The attended per-deploy token, owned by the dedicated keyward account only
# (keyward-mint.js grants Workers Scripts Write, Account API Tokens Read and
# Account Settings Read; no zone grant; expires after one day). keyward-admin
# reads it from $XDG_RUNTIME_DIR/keyward/deploy-token via
# KEYWARD_DEPLOY_TOKEN_FILE (runtime tmpfs); never from Doppler.
provider "cloudflare" {
  api_token = var.keyward_cf_deploy_token

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s), carried over
  # from apps/web-platform/infra/main.tf (#10643). v5 kept these names.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Creates or rotates the watcher's read-only token only. A short-lived token
# with Account API Tokens Write is minted for that apply and revoked after it,
# so the long-lived deploy token is not a token minter (D1). On every other
# apply the deploy token stands in here; its API Tokens:Read is enough to
# refresh the watcher token, and an accidental rotation fails 403.
provider "cloudflare" {
  alias     = "minter"
  api_token = coalesce(var.keyward_cf_minter_token, var.keyward_cf_deploy_token)

  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

provider "doppler" {
  doppler_token = var.doppler_token_tf
}
