variable "account_id" {
  type        = string
  description = "Soleur Cloudflare account ID. Hard-pinned so the trial root cannot target another account."
  default     = "66d4f93f7397f196544e9fe84c3557c2"

  validation {
    condition     = var.account_id == "66d4f93f7397f196544e9fe84c3557c2"
    error_message = "account_id must be the main Soleur Cloudflare account (66d4f93f7397f196544e9fe84c3557c2)."
  }
}

variable "worker_name" {
  type        = string
  description = "Isolated Cloudflare Worker name for the #9859 Arm D synthetic trial."
  default     = "soleur-cf-sandbox-trial"

  validation {
    condition     = can(regex("^soleur-cf-sandbox-trial(-[a-z0-9]{1,12})?$", var.worker_name))
    error_message = "worker_name must stay under the soleur-cf-sandbox-trial prefix."
  }
}

variable "instance_type" {
  type        = string
  description = "Pinned Cloudflare Container instance size for worst-case spend bounding."
  default     = "basic"

  validation {
    condition     = contains(["lite", "basic", "standard-1"], var.instance_type)
    error_message = "instance_type must be one of lite, basic, or standard-1."
  }
}

variable "max_instances" {
  type        = number
  description = "Hard cap on concurrent container instances (max 2 for two-tenant isolation probe C5)."
  default     = 2

  validation {
    condition     = var.max_instances >= 1 && var.max_instances <= 2 && floor(var.max_instances) == var.max_instances
    error_message = "max_instances must be an integer between 1 and 2."
  }
}

variable "sleep_after" {
  type        = string
  description = "Aggressive inactivity sleep timeout so idle trial containers stop billing quickly."
  default     = "5m"

  validation {
    condition     = contains(["2m", "5m", "10m"], var.sleep_after)
    error_message = "sleep_after must be 2m, 5m, or 10m."
  }
}

variable "trial_duration_hours" {
  type        = number
  description = "Maximum trial lifetime in hours (hard-capped at 336 hours = 14 days per #9859)."
  default     = 336

  validation {
    condition     = var.trial_duration_hours >= 1 && var.trial_duration_hours <= 336 && floor(var.trial_duration_hours) == var.trial_duration_hours
    error_message = "trial_duration_hours must be an integer between 1 and 336 (14 days)."
  }
}

variable "jurisdiction" {
  type        = string
  description = "Durable Object jurisdiction setting to measure during Arm D."
  default     = "eu"

  validation {
    condition     = contains(["eu", "default"], var.jurisdiction)
    error_message = "jurisdiction must be eu or default."
  }
}

variable "enable_live_deploy" {
  type        = bool
  description = "Fail-safe switch: must be explicitly set true only when running the authorized PR 2 live trial."
  default     = false
}

variable "cf_api_token" {
  type        = string
  description = "Cloudflare API token scoped strictly to Workers + Containers (never zone/Pages/R2)."
  default     = ""
  sensitive   = true
}

variable "trial_control_token" {
  type        = string
  description = "Ephemeral per-run synthetic bearer token authenticating probe dispatch to the trial Worker."
  default     = ""
  sensitive   = true
}
