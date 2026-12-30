# Stage-0 bundled S2 Phase B + S0 (Arm A vs. Arm B) disposable Hetzner cpx32 conformance root (Ref #9844, #9859, #14941).
#
# SEPARATE TERRAFORM ROOT outside apps/web-platform/infra/**:
#   - Disjoint R2 state key (stage0-cpx32-conformance/terraform.tfstate) in soleur-terraform-state.
#   - Never edits or triggers .github/workflows/apply-web-platform-infra.yml.
#   - Operator-approved in-session ("approve bundled", 2026-12-29T20:06:31Z, hard $5.00 USD NTE / <= 4h cap).
#   - Never references, attaches, imports, or mutates any production server, private network,
#     volume, placement group, firewall, or Doppler prd config.

terraform {
  # Soleur account R2 backend (ADR-006 / ADR-329 amendment; registered in SHARED_NATIVE_KEYS).
  backend "s3" {
    bucket                      = "soleur-terraform-state"
    key                         = "stage0-cpx32-conformance/terraform.tfstate"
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
  # Trailing hyphen is LOAD-BEARING: never matches any production host or resource prefix.
  conformance_prefix = "soleur-stage0-cpx32-"
  host_name          = "${local.conformance_prefix}${var.conformance_run_id}"

  # Live 2026-12-27 Hetzner hel1 net catalog rates (knowledge-base/operations/expenses.md).
  # Worst-case VAT upper bound = 1.20x net; conservative EUR->USD upper bound = 1.20x;
  # hard NTE cap = $5.00 USD; hard wall-clock cap = 4h (worst-case 4h draw ~$0.28 USD).
  cpx32_hourly_net_eur         = 0.0481
  primary_ipv4_monthly_net_eur = 0.50
  hours_per_month              = 730.0
  vat_upper_multiplier         = 1.20
  eur_to_usd_upper             = 1.20
  nte_cap_usd                  = 5.00
  max_hours_cap                = 4

  server_cost_net_eur     = local.cpx32_hourly_net_eur * var.max_hours
  ipv4_cost_net_eur       = local.primary_ipv4_monthly_net_eur * (var.max_hours / local.hours_per_month)
  worst_case_net_eur      = local.server_cost_net_eur + local.ipv4_cost_net_eur
  worst_case_vat_incl_eur = local.worst_case_net_eur * local.vat_upper_multiplier
  worst_case_vat_incl_usd = local.worst_case_vat_incl_eur * local.eur_to_usd_upper
}

check "spend_ceiling" {
  assert {
    condition     = local.worst_case_vat_incl_usd <= local.nte_cap_usd && var.max_hours <= local.max_hours_cap
    error_message = "Disposable Stage-0 cpx32 conformance exceeds $5.00 USD NTE VAT-inclusive ceiling or 4h hard wall-clock cap."
  }
}
