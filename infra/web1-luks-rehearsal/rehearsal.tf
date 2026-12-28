# Disposable Hetzner LUKS rehearsal resources (Ref #14081, Gate G1 Layer 2).
#
# Every address carries the `.rehearsal` or `.rehearsal_*` name required by
# scripts/web1-luks-rehearsal-plan-shape.sh.
#
# Isolation invariants:
#   - ZERO hcloud_server_network attachments (never joins prod 10.0.1.0/24).
#   - ZERO doppler_config resources (never inherits soleur/prd secrets).
#   - ZERO references to the production workspaces LUKS volume or any production server/IP.
#   - Deny-all inbound firewall; zero SSH access path (throwaway key prevents Hetzner password mail).

data "hcloud_server_type" "rehearsal" {
  name = var.server_type
}

# Throwaway SSH key solely to suppress Hetzner emailing a root password. Never used for SSH.
resource "tls_private_key" "rehearsal" {
  algorithm = "ED25519"
}

resource "hcloud_ssh_key" "rehearsal" {
  name       = local.rehearsal_base_name
  public_key = tls_private_key.rehearsal.public_key_openssh

  labels = {
    app        = "soleur-web1-luks-rehearsal"
    managed_by = "terraform"
  }
}

# Synthetic throwaway LUKS2 passphrase scoped strictly to this disposable rehearsal.
resource "random_password" "rehearsal_luks" {
  length  = 48
  special = false
}

# Synthetic non-PII sentinel payload token written in Phase A and verified in Phase B.
resource "random_id" "rehearsal_sentinel" {
  byte_length = 16
}

# Deny-all inbound firewall: zero inbound rules; outbound TCP 443/80 + UDP 53 only for package install and Better Stack Logs.
resource "hcloud_firewall" "rehearsal" {
  name = "${local.rehearsal_base_name}-fw"

  rule {
    direction       = "out"
    protocol        = "tcp"
    port            = "443"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction       = "out"
    protocol        = "tcp"
    port            = "80"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction       = "out"
    protocol        = "udp"
    port            = "53"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction       = "out"
    protocol        = "tcp"
    port            = "53"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  labels = {
    app        = "soleur-web1-luks-rehearsal"
    managed_by = "terraform"
  }
}

# Synthetic disposable LUKS volume (format = null, delete_protection = false).
# Survives across Phase A (seed) -> detach -> Phase B (adopt), then destroyed by teardown.
resource "hcloud_volume" "rehearsal_luks" {
  name              = local.rehearsal_volume_name
  size              = var.volume_size_gb
  location          = var.location
  format            = null
  delete_protection = false

  labels = {
    app        = "soleur-web1-luks-rehearsal"
    managed_by = "terraform"
  }

  lifecycle {
    precondition {
      condition     = startswith(local.rehearsal_volume_name, local.rehearsal_prefix)
      error_message = "Rehearsal volume name must carry the soleur-web1-luks-rehearsal- prefix."
    }
    precondition {
      condition     = local.worst_case_vat_incl_eur <= local.nte_cap_eur && var.max_hours <= 72
      error_message = "Rehearsal volume creation refused: CFO EUR 10.00 NTE or 72h cap exceeded."
    }
  }
}

resource "hcloud_primary_ip" "rehearsal" {
  name              = "${local.rehearsal_base_name}-ipv4"
  type              = "ipv4"
  auto_delete       = true
  location          = var.location
  delete_protection = false

  labels = {
    app        = "soleur-web1-luks-rehearsal"
    managed_by = "terraform"
  }
}

locals {
  rehearsal_user_data = var.rehearsal_phase == "seed" ? templatefile("${path.module}/cloud-init-seed.sh", {
    volume_id              = tostring(hcloud_volume.rehearsal_luks.id)
    host_name              = local.rehearsal_host_name
    betterstack_ingest_url = var.betterstack_ingest_url
    betterstack_logs_token = var.betterstack_logs_token
    luks_passphrase        = random_password.rehearsal_luks.result
    sentinel_hex           = random_id.rehearsal_sentinel.hex
    run_id                 = var.rehearsal_run_id
    }) : templatefile("${path.module}/cloud-init-adopt.sh", {
    volume_id                = tostring(hcloud_volume.rehearsal_luks.id)
    host_name                = local.rehearsal_host_name
    betterstack_ingest_url   = var.betterstack_ingest_url
    betterstack_logs_token   = var.betterstack_logs_token
    luks_passphrase          = random_password.rehearsal_luks.result
    expected_luks_uuid       = var.expected_luks_uuid
    expected_header_sha256   = var.expected_header_sha256
    expected_sentinel_sha256 = var.expected_sentinel_sha256
    run_id                   = var.rehearsal_run_id
  })
}

resource "hcloud_server" "rehearsal" {
  count        = var.attach_server ? 1 : 0
  name         = local.rehearsal_host_name
  server_type  = var.server_type
  image        = "ubuntu-24.04"
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.rehearsal.id]
  firewall_ids = [hcloud_firewall.rehearsal.id]
  user_data    = local.rehearsal_user_data

  public_net {
    ipv4_enabled = true
    ipv4         = hcloud_primary_ip.rehearsal.id
    ipv6_enabled = false
  }

  labels = {
    app        = "soleur-web1-luks-rehearsal"
    phase      = var.rehearsal_phase
    managed_by = "terraform"
  }

  lifecycle {
    precondition {
      condition     = startswith(local.rehearsal_host_name, local.rehearsal_prefix)
      error_message = "Rehearsal server name must carry the soleur-web1-luks-rehearsal- prefix."
    }
    precondition {
      condition     = data.hcloud_server_type.rehearsal.architecture == "x86"
      error_message = "Rehearsal server type must be x86 (matching production web hosts)."
    }
    precondition {
      condition     = local.worst_case_vat_incl_eur <= local.nte_cap_eur && var.max_hours <= 72
      error_message = "Rehearsal server creation refused: CFO EUR 10.00 NTE or 72h cap exceeded."
    }
    precondition {
      condition     = var.rehearsal_phase == "seed" || (var.expected_luks_uuid != "" && var.expected_header_sha256 != "" && var.expected_sentinel_sha256 != "")
      error_message = "Adopt phase requires expected_luks_uuid, expected_header_sha256, and expected_sentinel_sha256 from Phase A."
    }
  }
}

# Attach the synthetic volume with explicit automount = false (mirroring production attachment contract).
resource "hcloud_volume_attachment" "rehearsal_luks" {
  count     = var.attach_server ? 1 : 0
  volume_id = hcloud_volume.rehearsal_luks.id
  server_id = hcloud_server.rehearsal[0].id
  automount = false
}
