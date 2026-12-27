variable "cf_account_id" {
  type        = string
  description = "Cloudflare account ID (Soleur)."

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_account_id)) && var.cf_account_id != "4d5ba6f096b2686fbdd404167dd4e125"
    error_message = "cf_account_id must be a 32-lowercase-hex Soleur Cloudflare account ID and must not be the retired legacy account ID."
  }
}

variable "cf_api_token" {
  type        = string
  sensitive   = true
  description = "Cloudflare API token with R2 storage write permission on the Soleur account. Used by Terraform; not passed to workflows."
}

variable "cf_admin_token" {
  type        = string
  sensitive   = true
  description = "Cloudflare API token with R2 Lock Rules write permission on the Soleur account. Used by the null_resource provisioner to PUT the bucket lock rule via the CF native REST API. triggers.token_hash guarantees a re-fire on token rotation; the CF Lock Rules PUT is idempotent so re-fires are no-ops state-wise."

  # Empty default preserved for credential-less validation; object_lock.tf enforces
  # length(trimspace(var.cf_admin_token)) > 0 via lifecycle.precondition at plan/apply time.
  default = ""
}

variable "r2_s3_endpoint" {
  type        = string
  description = "R2 S3-compatible endpoint (https://<account>.r2.cloudflarestorage.com)."
  default     = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com"

  validation {
    condition     = can(regex("^https://[0-9a-f]{32}\\.r2\\.cloudflarestorage\\.com$", var.r2_s3_endpoint)) && var.r2_s3_endpoint != "https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com"
    error_message = "r2_s3_endpoint must be a canonical Soleur https://<32-hex>.r2.cloudflarestorage.com URL and must not target the retired legacy account."
  }
}
