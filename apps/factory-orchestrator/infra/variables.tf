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

variable "cf_factory_api_token" {
  description = "Cloudflare API token scoped to the main Soleur account (Workers, Durable Objects, Workflows, Queues, R2, Zero Trust Access)."
  type        = string
  sensitive   = true
}

variable "doppler_token_tf" {
  description = "Doppler token used to manage the isolated dev_factory_staging config and secrets."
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

# Provider-side HMAC secret minting (hr-tf-variable-no-operator-mint-default):
# eliminates manual operator secret generation while keeping every staging secret
# isolated from production credentials.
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
