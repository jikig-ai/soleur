# Variables for Gate G1 Layer 2 disposable Hetzner LUKS rehearsal (Ref #14081).

variable "hcloud_token" {
  description = "Hetzner Cloud API token (passed via TF_VAR_hcloud_token in reviewer-gated rehearse/teardown jobs only)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "betterstack_logs_token" {
  description = "Write-only Better Stack Logs ingest token for off-box rehearsal event emission."
  type        = string
  sensitive   = true
  default     = ""

  validation {
    condition     = var.betterstack_logs_token == "" || can(regex("^[A-Za-z0-9._~+/=-]+$", var.betterstack_logs_token))
    error_message = "betterstack_logs_token must be empty or contain only safe token characters."
  }
}

variable "betterstack_ingest_url" {
  description = "Pinned Better Stack ingest URL matching BETTERSTACK_LOGS_TOKEN (shared source 2457081)."
  type        = string
  default     = "https://s2457081.eu-fsn-3.betterstackdata.com/"

  validation {
    condition     = var.betterstack_ingest_url == "https://s2457081.eu-fsn-3.betterstackdata.com/"
    error_message = "betterstack_ingest_url must equal the pinned shared Better Stack ingest endpoint."
  }
}

variable "rehearsal_run_id" {
  description = "GitHub Actions run ID (digits only) binding all throwaway resource names."
  type        = string
  default     = "1000000001"

  validation {
    condition     = can(regex("^[0-9]{1,20}$", var.rehearsal_run_id))
    error_message = "rehearsal_run_id must be 1 to 20 ASCII digits."
  }
}

variable "rehearsal_phase" {
  description = "Current rehearsal boot phase: seed (format synthetic LUKS2 + sentinel) or adopt (detach/reattach verify)."
  type        = string
  default     = "seed"

  validation {
    condition     = contains(["seed", "adopt"], var.rehearsal_phase)
    error_message = "rehearsal_phase must be either seed or adopt."
  }
}

variable "attach_server" {
  description = "Whether the disposable rehearsal server and volume attachment exist in this apply step (false = Phase F detach mirror)."
  type        = bool
  default     = true
}

variable "server_type" {
  description = "Disposable rehearsal server type in hel1 (closed CFO-modeled set: cpx22 or cpx32)."
  type        = string
  default     = "cpx22"

  validation {
    condition     = contains(["cpx22", "cpx32"], var.server_type)
    error_message = "server_type must be cpx22 or cpx32 (CFO EUR 10.00 NTE schedule)."
  }
}

variable "location" {
  description = "Pinned Hetzner EU location matching production web hosts."
  type        = string
  default     = "hel1"

  validation {
    condition     = var.location == "hel1"
    error_message = "location must be pinned to hel1 (EU residency + prod parity)."
  }
}

variable "volume_size_gb" {
  description = "Synthetic disposable LUKS2 block volume size in GB (10 to 20 GB)."
  type        = number
  default     = 20

  validation {
    condition     = var.volume_size_gb >= 10 && var.volume_size_gb <= 20 && floor(var.volume_size_gb) == var.volume_size_gb
    error_message = "volume_size_gb must be an integer between 10 and 20."
  }
}

variable "max_hours" {
  description = "Upper-bound wall-clock lifetime in hours (hard CFO cap: 1 to 72 hours)."
  type        = number
  default     = 4

  validation {
    condition     = var.max_hours >= 1 && var.max_hours <= 72 && floor(var.max_hours) == var.max_hours
    error_message = "max_hours must be an integer between 1 and 72 (CFO 72h hard cap)."
  }
}

variable "include_snapshot_contingency" {
  description = "Include optional 20 GB synthetic snapshot contingency in worst-case NTE ceiling math."
  type        = bool
  default     = true
}

variable "expected_luks_uuid" {
  description = "Phase A LUKS2 UUID passed into Phase B adopt verification (empty during seed)."
  type        = string
  default     = ""

  validation {
    condition     = var.expected_luks_uuid == "" || can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.expected_luks_uuid))
    error_message = "expected_luks_uuid must be empty or a lowercase UUID."
  }
}

variable "expected_header_sha256" {
  description = "Phase A LUKS2 header SHA-256 passed into Phase B adopt verification (empty during seed)."
  type        = string
  default     = ""

  validation {
    condition     = var.expected_header_sha256 == "" || can(regex("^[0-9a-f]{64}$", var.expected_header_sha256))
    error_message = "expected_header_sha256 must be empty or a 64-character lowercase hex digest."
  }
}

variable "expected_sentinel_sha256" {
  description = "Phase A synthetic sentinel file SHA-256 passed into Phase B adopt verification (empty during seed)."
  type        = string
  default     = ""

  validation {
    condition     = var.expected_sentinel_sha256 == "" || can(regex("^[0-9a-f]{64}$", var.expected_sentinel_sha256))
    error_message = "expected_sentinel_sha256 must be empty or a 64-character lowercase hex digest."
  }
}
