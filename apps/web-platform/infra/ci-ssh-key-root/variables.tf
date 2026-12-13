# No defaults (hr-tf-variable-no-operator-mint-default): every value arrives from the workflow, named.

variable "doppler_token_tf" {
  description = "Doppler workplace-scope token for the doppler provider (creates soleur-ci-ssh, its prd environment and the three secrets). The infra-credentials loader delivers the real value only to jobs that set `doppler-token-tf: true` (#13626, ADR-241)."
  type        = string
  sensitive   = true
}

variable "cf_api_token" {
  description = "Cloudflare API token (Access service tokens and policies), read by name (CF_API_TOKEN) by the apply workflow."
  type        = string
  sensitive   = true
}

variable "cf_account_id" {
  description = "Cloudflare account that homes the Access service token (the Soleur account since #12931), read by name (CF_ACCOUNT_ID) by the apply workflow. Same validations as the main root."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_account_id))
    error_message = "cf_account_id must be a 32-character lowercase hex Cloudflare account id (no padding, no upper case)."
  }

  validation {
    condition     = var.cf_account_id != "4d5ba6f096b2686fbdd404167dd4e125"
    error_message = "cf_account_id is the LEGACY account, which now homes only R2. Set the Doppler CF_ACCOUNT_ID the workflow reads to the Soleur account; see #12931."
  }
}

variable "cf_zone_id" {
  description = "Cloudflare zone of the ssh. Access application (soleur.ai, the Soleur-account zone since #12931), read by name (CF_ZONE_ID) by the apply workflow. Same validations as the main root (CTO Z1)."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_zone_id))
    error_message = "cf_zone_id must be a 32-character lowercase hex Cloudflare zone id (no padding, no upper case)."
  }

  validation {
    condition     = var.cf_zone_id != "5af02a2f394e9ba6e0ea23c381a26b67"
    error_message = "cf_zone_id is the OLD soleur.ai zone (moved 2026-11-18). Set the Doppler CF_ZONE_ID the workflow reads to the Soleur-account zone; see #12931."
  }
}
