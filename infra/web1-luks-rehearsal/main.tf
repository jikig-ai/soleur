# Gate G1 Layer 2 disposable Hetzner LUKS rehearsal root (Ref #14081).
#
# SEPARATE TERRAFORM ROOT outside apps/web-platform/infra/**:
#   - Disjoint R2 state key (web1-luks-rehearsal/terraform.tfstate) in soleur-terraform-state.
#   - Never edits or triggers .github/workflows/apply-web-platform-infra.yml during HOLD.
#   - Strictly supplemental provider research (CFO 2026-12-27 EUR 10.00 NTE / 72h cap).
#   - Never references, attaches, imports, or mutates the production workspaces LUKS volume
#     or any production server, private network, firewall, or Doppler prd config.

terraform {
  # Soleur account R2 backend (ADR-006 / ADR-329 amendment; registered in SHARED_NATIVE_KEYS).
  backend "s3" {
    bucket                      = "soleur-terraform-state"
    key                         = "web1-luks-rehearsal/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
    use_lockfile                = false # R2 has no S3 conditional writes; single-writer workflow concurrency only.
  }

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.49"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  required_version = ">= 1.10"
}

provider "hcloud" {
  token = var.hcloud_token
}

locals {
  # Trailing hyphen is LOAD-BEARING: never matches production web host or volume names.
  rehearsal_prefix      = "soleur-web1-luks-rehearsal-"
  rehearsal_base_name   = "${local.rehearsal_prefix}${var.rehearsal_run_id}"
  rehearsal_host_name   = "${local.rehearsal_base_name}-${var.rehearsal_phase}"
  rehearsal_volume_name = "${local.rehearsal_base_name}-luks"

  # CFO 2026-12-27 live Hetzner hel1 net catalog rates (knowledge-base/finance/memos/2026-12-27-web1-replacement-financial-approval.md).
  # Worst-case VAT upper bound = 1.20x net; hard NTE cap = EUR 10.00; hard duration cap = 72h.
  server_hourly_net_eur = {
    "cpx22" = 0.0264
    "cpx32" = 0.0481
  }
  volume_monthly_net_eur_per_gb   = 0.0572
  primary_ipv4_monthly_net_eur    = 0.50
  snapshot_monthly_net_eur_per_gb = 0.0143
  hours_per_month                 = 730.0
  vat_upper_multiplier            = 1.20
  nte_cap_eur                     = 10.00

  server_cost_net_eur   = local.server_hourly_net_eur[var.server_type] * var.max_hours
  volume_cost_net_eur   = (var.volume_size_gb * local.volume_monthly_net_eur_per_gb) * (var.max_hours / local.hours_per_month)
  ipv4_cost_net_eur     = local.primary_ipv4_monthly_net_eur * (var.max_hours / local.hours_per_month)
  snapshot_cost_net_eur = var.include_snapshot_contingency ? ((var.volume_size_gb * local.snapshot_monthly_net_eur_per_gb) * (var.max_hours / local.hours_per_month)) : 0.0

  worst_case_net_eur      = local.server_cost_net_eur + local.volume_cost_net_eur + local.ipv4_cost_net_eur + local.snapshot_cost_net_eur
  worst_case_vat_incl_eur = local.worst_case_net_eur * local.vat_upper_multiplier
}

check "spend_ceiling" {
  assert {
    condition     = local.worst_case_vat_incl_eur <= local.nte_cap_eur && var.max_hours <= 72
    error_message = "Disposable rehearsal exceeds CFO EUR 10.00 NTE VAT-inclusive ceiling or 72h hard wall-clock cap."
  }
}
