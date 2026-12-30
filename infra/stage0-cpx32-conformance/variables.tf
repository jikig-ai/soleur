# Variables for Stage-0 bundled S2 Phase B + S0 disposable Hetzner cpx32 conformance root (Ref #9844, #9859, #14941).

variable "hcloud_token" {
  description = "Hetzner Cloud API token (passed via TF_VAR_hcloud_token in reviewer-gated run/teardown jobs only)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "betterstack_logs_token" {
  description = "Write-only Better Stack Logs ingest token for off-box Stage-0 checkpoint emission."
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
    error_message = "betterstack_ingest_url must equal the pinned shared Better Stack ingest URL."
  }
}

variable "conformance_run_id" {
  description = "Numeric run identifier (github.run_id in CI) isolating disposable resource names."
  type        = string
  default     = "1000000001"

  validation {
    condition     = can(regex("^[0-9]{1,20}$", var.conformance_run_id))
    error_message = "conformance_run_id must be 1..20 ASCII digits."
  }
}

variable "repo_commit_sha" {
  description = "Exact 40-char lowercase Git commit SHA of public jikig-ai/soleur checked out by cloud-init."
  type        = string
  default     = "0000000000000000000000000000000000000000"

  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.repo_commit_sha))
    error_message = "repo_commit_sha must be a 40-character lowercase hexadecimal Git SHA."
  }
}

variable "server_type" {
  description = "Pinned disposable server type matching Stage-1 production target sizing (cpx32 only: 4 vCPU / 8 GiB)."
  type        = string
  default     = "cpx32"

  validation {
    condition     = var.server_type == "cpx32"
    error_message = "server_type must be cpx32 for Stage-0 S2/S0 hardware parity."
  }
}

variable "location" {
  description = "Pinned EU Hetzner Cloud location (hel1 only)."
  type        = string
  default     = "hel1"

  validation {
    condition     = var.location == "hel1"
    error_message = "location must be hel1 (EU Helsinki) matching Stage-0 S2/S0 parity and rate schedule."
  }
}

variable "max_hours" {
  description = "Upper-bound wall-clock lifetime in hours (hard cap 1..4h inside $5.00 USD NTE)."
  type        = number
  default     = 2

  validation {
    condition     = var.max_hours >= 1 && var.max_hours <= 4 && floor(var.max_hours) == var.max_hours
    error_message = "max_hours must be an integer between 1 and 4 (hard TTL ceiling)."
  }
}
