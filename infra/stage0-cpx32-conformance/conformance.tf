# Disposable Stage-0 bundled S2 Phase B + S0 Hetzner cpx32 resources (Ref #9844, #9859, #14941).
#
# CLOSED 4-MANAGED + 1-DATA RESOURCE SET:
#   - data.hcloud_server_type.conformance
#   - tls_private_key.conformance
#   - hcloud_ssh_key.conformance
#   - hcloud_firewall.conformance
#   - hcloud_server.conformance
#
# Zero volumes, zero private network attachments, zero placement groups, zero Doppler/Cloudflare resources,
# zero inbound firewall rules, zero SSH access.

data "hcloud_server_type" "conformance" {
  name = var.server_type
}

# Throwaway ED25519 key prevents Hetzner from emailing a root password to the account owner.
# Nothing ever SSHes into the conformance host; the key is destroyed unconditionally on teardown.
resource "tls_private_key" "conformance" {
  algorithm = "ED25519"
}

resource "hcloud_ssh_key" "conformance" {
  name       = "${local.host_name}-ssh"
  public_key = tls_private_key.conformance.public_key_openssh

  labels = {
    app        = "soleur-stage0-cpx32-conformance"
    managed_by = "terraform"
  }
}

# Deny-all inbound firewall: zero inbound rules; outbound TCP 443/80 + UDP/TCP 53 only
# for OS packages, pinned upstream release downloads (gVisor/k3s/agent-sandbox), and Better Stack Logs.
resource "hcloud_firewall" "conformance" {
  name = "${local.host_name}-fw"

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
    app        = "soleur-stage0-cpx32-conformance"
    managed_by = "terraform"
  }
}

locals {
  conformance_user_data = templatefile("${path.module}/cloud-init.sh", {
    host_name              = local.host_name
    run_id                 = var.conformance_run_id
    repo_commit_sha        = var.repo_commit_sha
    betterstack_ingest_url = var.betterstack_ingest_url
    betterstack_logs_token = var.betterstack_logs_token
  })
}

resource "hcloud_server" "conformance" {
  name         = local.host_name
  server_type  = var.server_type
  image        = "ubuntu-26.04"
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.conformance.id]
  firewall_ids = [hcloud_firewall.conformance.id]
  user_data    = local.conformance_user_data

  public_net {
    ipv4_enabled = true
    ipv6_enabled = false
  }

  labels = {
    app        = "soleur-stage0-cpx32-conformance"
    stage      = "stage0-s2-s0-bundled"
    managed_by = "terraform"
  }

  lifecycle {
    precondition {
      condition     = startswith(local.host_name, local.conformance_prefix)
      error_message = "Conformance server name must carry the soleur-stage0-cpx32- prefix."
    }
    precondition {
      condition     = data.hcloud_server_type.conformance.architecture == "x86"
      error_message = "Conformance server type must be x86 (matching production web hosts)."
    }
    precondition {
      condition     = local.worst_case_vat_incl_usd <= local.nte_cap_usd && var.max_hours <= local.max_hours_cap
      error_message = "Conformance server creation refused: $5.00 USD NTE or 4h cap exceeded."
    }
  }
}
