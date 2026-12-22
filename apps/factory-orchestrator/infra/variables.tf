# Pinned staging identity locals. `cf_account_id` is a local (not a variable),
# mirroring apps/keyward/infra/variables.tf so no caller can accidentally target
# `Soleur Keyward` or the retiring legacy Cloudflare account.
locals {
  cf_account_id             = "66d4f93f7397f196544e9fe84c3557c2"
  soleur_zone_id            = "951ce525552201ec6c696b24251abed7"
  environment               = "staging"
  script_name               = "soleur-factory-orchestrator-staging"
  dispatch_sink_script_name = "soleur-factory-dispatch-sink-staging"
  workflow_name             = "soleur-factory-run-staging"
  dispatch_hostname         = "dispatch-staging.soleur.ai"
  dispatch_url              = "https://${local.dispatch_hostname}/v1/dispatch"
  worker_dist_file          = "${path.module}/../worker/dist/index.js"
  dispatch_sink_dist_file   = "${path.module}/../worker/dist/dispatch-sink.js"
}

# The runner purge Workflow (ADR-352, CTO ruling T7). Its own block so the pinned block above
# keeps its alignment.
locals {
  runner_purge_workflow_name = "soleur-factory-runner-purge-staging"
}

variable "cf_factory_api_token" {
  description = "Cloudflare API token scoped to the main Soleur account (Workers, Durable Objects, Workflows, Queues, R2, Zero Trust Access)."
  type        = string
  sensitive   = true
}

variable "doppler_token_tf" {
  description = "Doppler token used to manage the dev_factory_staging branch config (inherits soleur/dev; no machine token is minted for it) and the soleur-factory-runner project."
  type        = string
  sensitive   = true
}

variable "worker_origin" {
  description = "Pinned HTTPS origin accepted by FactoryOrchestratorWorker.fetch()."
  type        = string
  default     = "https://soleur-factory-orchestrator-staging.soleur.workers.dev"

  validation {
    condition     = can(regex("^https://[a-z0-9-]+\\.soleur\\.workers\\.dev$", var.worker_origin))
    error_message = "worker_origin must be an HTTPS *.soleur.workers.dev origin with no trailing slash."
  }
}

variable "factory_supabase_url" {
  description = "Dev Supabase project URL for staging Factory Orchestrator RunState persistence (reuses existing soleur/dev NEXT_PUBLIC_SUPABASE_URL; strictly pinned to soleur-dev)."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^https://[a-z0-9]{20}\\.supabase\\.co$", var.factory_supabase_url))
    error_message = "factory_supabase_url must be a canonical https://<20-char-ref>.supabase.co origin with no path, port, or trailing slash."
  }

  validation {
    condition     = var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"
    error_message = "factory_supabase_url must be pinned strictly to the soleur-dev Supabase project (mlwiodleouzwniehynfz)."
  }
}

variable "factory_supabase_service_role_key" {
  description = "Dev Supabase service_role key for staging Factory Orchestrator PostgREST RPCs (reuses existing soleur/dev SUPABASE_SERVICE_ROLE_KEY; never pass a production key)."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = length(var.factory_supabase_service_role_key) >= 32 && can(regex("^[!-~]+$", var.factory_supabase_service_role_key))
    error_message = "factory_supabase_service_role_key must be at least 32 printable non-whitespace ASCII characters."
  }
}

# Provider-side HMAC secret minting (hr-tf-variable-no-operator-mint-default):
# eliminates manual operator secret generation while keeping every staging secret
# distinct from production credentials. dev_factory_staging is a branch config of soleur/dev and
# inherits its secrets (CTO ruling T10): acceptable because no machine token is minted for it and
# only Terraform reads it (main.test.sh asserts no doppler_service_token in this root).
resource "random_password" "callback_hmac_secret" {
  length  = 48
  special = false
}

resource "random_password" "dispatch_hmac_secret" {
  length  = 48
  special = false
}

resource "random_password" "main_guard_internal_secret" {
  length  = 48
  special = false
}

resource "random_password" "repair_attestation_secret" {
  length  = 48
  special = false
}

resource "random_password" "privacy_hmac_secret" {
  length  = 48
  special = false
}
