variable "cf_account_id" {
  description = "Cloudflare account that hosts keyward and the soleur.ai zone (the Soleur account since #12931)."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_account_id))
    error_message = "cf_account_id must be a 32-character lowercase hex Cloudflare account id."
  }
}

variable "cf_zone_id" {
  description = "Zone id of soleur.ai, which carries the keyward.soleur.ai custom domain."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_zone_id))
    error_message = "cf_zone_id must be a 32-character lowercase hex Cloudflare zone id."
  }
}

# Operator-minted on purpose (hr-tf-variable-no-operator-mint-default
# exception, CTO D2): this token deploys the code that holds every KEK, so no
# provider or secret store may hold it. keyward-admin reads it from a local
# 0600 file into TF_VAR_keyward_cf_deploy_token for one apply.
variable "keyward_cf_deploy_token" {
  description = "Attended keyward deploy token. Never stored in Doppler or GitHub (D2)."
  type        = string
  sensitive   = true
}

# Operator-minted on purpose (same exception): a token that can mint tokens
# must not outlive the apply that uses it. null on ordinary applies.
variable "keyward_cf_minter_token" {
  description = "Short-lived token with Account API Tokens:Edit, used only to create or rotate keyward_watch, revoked after the apply. null otherwise."
  type        = string
  sensitive   = true
  default     = null
}

variable "doppler_token_tf" {
  description = "Doppler token used to write KEYWARD_WATCH_CF_TOKEN into the prd config (same credential as apps/web-platform/infra)."
  type        = string
  sensitive   = true
}

variable "keyward_hostname" {
  description = "Public hostname of keyward."
  type        = string
  default     = "keyward.soleur.ai"
}

variable "watch_token_expires_on" {
  description = "RFC 3339 expiry of the watcher's read-only token (about 365 days out). Rotate before it: README, Rotation."
  type        = string
  default     = "2027-12-01T00:00:00Z"

  validation {
    condition     = can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$", var.watch_token_expires_on))
    error_message = "watch_token_expires_on must be an RFC 3339 UTC timestamp."
  }
}
