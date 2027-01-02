# factory-runner (ADR-352) inputs and stage locals.
#
# Stage gating (CTO ruling T15): `runner_stage` alone gates the staged resources (A1 access,
# A2 host, A3 tunnel_up); `runner_enabled` alone gates the unstaged, host-lifetime resources
# (Doppler project and `stg` environment, LUKS key, state volume), so lowering `runner_stage`
# to `none` never reaches a `prevent_destroy` resource. `-target` is never used.
#
# Every non-secret input below is committed in runner.auto.tfvars (CTO rulings F11, F24), so an
# ad hoc plan of this root never proposes destroying or replacing the live host. The sensitive
# inputs arrive only through TF_VAR_* in process memory (scripts/runner-apply.sh).

locals {
  runner_hostname        = "factory-runner-staging.soleur.ai"
  runner_doppler_project = "soleur-factory-runner"
  runner_doppler_config  = "stg"
  runner_tunnel_name     = "soleur-factory-runner-staging"

  runner_stage_ordinals = {
    none      = 0
    access    = 1
    host      = 2
    tunnel_up = 3
  }
  runner_stage_ordinal = local.runner_stage_ordinals[var.runner_stage]

  runner_access_count    = local.runner_stage_ordinal >= 1 ? 1 : 0
  runner_host_count      = local.runner_stage_ordinal >= 2 ? 1 : 0
  runner_tunnel_up_count = local.runner_stage_ordinal >= 3 ? 1 : 0
  runner_unstaged_count  = var.runner_enabled ? 1 : 0
}

variable "runner_stage" {
  description = "factory-runner bring-up stage (ADR-352 D14): none, access (A1), host (A2) or tunnel_up (A3). Committed in runner.auto.tfvars."
  type        = string
  default     = "none"
  nullable    = false

  validation {
    condition     = contains(["none", "access", "host", "tunnel_up"], var.runner_stage)
    error_message = "runner_stage must be one of none, access, host, tunnel_up."
  }
}

variable "runner_enabled" {
  description = "Gates the unstaged host-lifetime runner resources (Doppler project, stg environment, LUKS key, state volume). Committed in runner.auto.tfvars."
  type        = bool
  default     = false
  nullable    = false
}

variable "runner_location" {
  description = "Hetzner location of the runner host and its state volume. Fixed from A1 on: the volume is prevent_destroy, so a relocation is a decommission."
  type        = string
  default     = "hel1"
  nullable    = false

  validation {
    condition     = contains(["hel1", "fsn1", "nbg1"], var.runner_location)
    error_message = "runner_location must be one of hel1, fsn1, nbg1 (EU only)."
  }
}

variable "runner_server_type" {
  description = "Hetzner server type of the runner host: cx23 or cpx12."
  type        = string
  default     = "cx23"
  nullable    = false

  validation {
    condition     = contains(["cx23", "cpx12"], var.runner_server_type)
    error_message = "runner_server_type must be cx23 or cpx12."
  }
}

variable "hcloud_token_factory" {
  description = "Hetzner Cloud API token for the dedicated factory-runner project (soleur-infra-privileged/prd HCLOUD_TOKEN_FACTORY). Null or empty gets a placeholder provider token; runner_guard requires a real 64-character token when runner_enabled."
  type        = string
  sensitive   = true
  default     = null
}

variable "runner_commit_sha" {
  description = "Pinned 40-hex commit of the public repository the host runs; it must be an ancestor of main (CTO ruling F20). Required from runner_stage = host on."
  type        = string
  default     = null

  validation {
    condition     = var.runner_commit_sha == null || can(regex("^[0-9a-f]{40}$", var.runner_commit_sha))
    error_message = "runner_commit_sha must be null or a lowercase 40-hex commit id."
  }
}

variable "runner_base_image_digest" {
  description = "Digest of mirror.gcr.io/library/node:24-trixie-slim the runner container runs; the default equals apps/web-platform/Dockerfile's digest (main.test.sh parity row)."
  type        = string
  default     = "sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143"
  nullable    = false

  validation {
    condition     = can(regex("^sha256:[0-9a-f]{64}$", var.runner_base_image_digest))
    error_message = "runner_base_image_digest must be sha256:<64 lowercase hex>."
  }
}

variable "runner_doppler_read_token" {
  description = "Runner Doppler read token, minted by scripts/mint-runner-read-token.sh into process memory and templated into user_data only (hash-only in state, ADR-352 D2). UNMINTED is the reviewable-plan sentinel; runner-apply.sh refuses to apply a server create carrying it."
  type        = string
  sensitive   = true
  default     = "UNMINTED"
  nullable    = false

  validation {
    condition     = var.runner_doppler_read_token == "UNMINTED" || can(regex("^dp\\.st\\.[A-Za-z0-9._-]{16,256}$", var.runner_doppler_read_token))
    error_message = "runner_doppler_read_token must be UNMINTED or a Doppler service token (dp.st.*)."
  }
}

variable "runner_betterstack_ingest_host" {
  description = "Better Stack ingest host of the soleur-factory-runner-stg source, printed by scripts/create-betterstack-source.sh. Required from runner_stage = host on."
  type        = string
  default     = null

  validation {
    condition     = var.runner_betterstack_ingest_host == null || can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?\\.eu-central-1a\\.betterstackdata\\.com$", var.runner_betterstack_ingest_host))
    error_message = "runner_betterstack_ingest_host must be null or a bare Better Stack ingest host in eu-central-1a, the log region the privacy documents name (no scheme, path or port)."
  }
}

variable "runner_secret_generation" {
  description = "Non-secret rotation generation (CTO rulings F5, F5r): feeds the keepers of random_password.runner_dispatch_hmac_secret and terraform_data.runner_host_inputs only, so a bump rotates the dispatch secret and replaces the host in one attended host-stage apply."
  type        = number
  default     = 1
  nullable    = false

  validation {
    condition     = var.runner_secret_generation >= 1 && floor(var.runner_secret_generation) == var.runner_secret_generation
    error_message = "runner_secret_generation must be a whole number >= 1."
  }
}

variable "cf_api_token_dns_edit" {
  description = "Zone.DNS:Edit token for soleur.ai only (soleur/prd_terraform CF_API_TOKEN_DNS_EDIT, CTO ruling F7), used only by the cloudflare.dns alias for cloudflare_dns_record.factory_runner. Required from runner_stage = host on."
  type        = string
  sensitive   = true
  default     = null
}
