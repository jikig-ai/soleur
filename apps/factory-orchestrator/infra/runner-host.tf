# A2 (runner_stage >= host): the runner host, its zero-rule firewall and the state volume
# attachment (ADR-352 D14). The host runs the public repository's pinned commit (CTO rulings T2,
# F20) in the digest-pinned node:24 base image; there is no registry and no SSH.
#
# user_data carries the runner Doppler read token (minted by scripts/mint-runner-read-token.sh
# inside the attended `runner-apply.sh host --apply` run, CTO ruling T1). The locked hcloud
# provider stores only a hash of user_data in state (userDataHashSum, measured on 1.63.0, F12), so
# the token never sits in state (ADR-352 D2). ignore_changes = [user_data] keeps a re-mint from
# planning a replace; replace_triggered_by on the keyless-render hash keeps every template, pin,
# origin, volume or generation change a replace.
#
# Never apply this stage outside scripts/runner-apply.sh: it quiesces the host before any replace
# and refuses a server create carrying the UNMINTED sentinel.

locals {
  # Every non-secret template input (the bootstrap.sh INTERFACE names). The read token is the only
  # secret, and it is added only in the real render below; the keyless render always carries the
  # sentinel. secrets-fetch.sh needs no project or config name: a service token is config-scoped.
  runner_cloud_init_inputs = {
    runner_commit_sha        = var.runner_commit_sha == null ? "" : var.runner_commit_sha
    runner_base_image_digest = var.runner_base_image_digest
    worker_origin            = var.worker_origin
    betterstack_ingest_host  = var.runner_betterstack_ingest_host == null ? "" : var.runner_betterstack_ingest_host
    state_volume_id          = local.runner_unstaged_count == 1 ? hcloud_volume.factory_runner_state[0].id : ""
  }

  # Literal maps, not merge(local.runner_cloud_init_inputs, {...}): .github/scripts/validate-infra-templates.sh
  # takes the template's var keys from the call site's literal map, and a merge() hides every inherited key.
  # state_volume_id names the volume directly: the encryption-posture LUKS key-chain lint reads it from this map.
  runner_cloud_init_keyless = templatefile("${path.module}/runner-cloud-init.yml", {
    runner_commit_sha         = local.runner_cloud_init_inputs.runner_commit_sha
    runner_base_image_digest  = local.runner_cloud_init_inputs.runner_base_image_digest
    worker_origin             = local.runner_cloud_init_inputs.worker_origin
    betterstack_ingest_host   = local.runner_cloud_init_inputs.betterstack_ingest_host
    state_volume_id           = local.runner_unstaged_count == 1 ? hcloud_volume.factory_runner_state[0].id : ""
    runner_doppler_read_token = "UNMINTED"
  })

  runner_cloud_init = templatefile("${path.module}/runner-cloud-init.yml", {
    runner_commit_sha         = local.runner_cloud_init_inputs.runner_commit_sha
    runner_base_image_digest  = local.runner_cloud_init_inputs.runner_base_image_digest
    worker_origin             = local.runner_cloud_init_inputs.worker_origin
    betterstack_ingest_host   = local.runner_cloud_init_inputs.betterstack_ingest_host
    state_volume_id           = local.runner_unstaged_count == 1 ? hcloud_volume.factory_runner_state[0].id : ""
    runner_doppler_read_token = var.runner_doppler_read_token
  })
}

# The replace trigger: a hash of the keyless render (which embeds the commit, the digest, the
# Worker origin, the ingest host and the volume id) plus the pins and the rotation generation. No
# secret value is hashed into it (F5).
resource "terraform_data" "runner_host_inputs" {
  count = local.runner_host_count

  input = sha256(join("\n", [
    sha256(local.runner_cloud_init_keyless),
    local.runner_cloud_init_inputs.runner_commit_sha,
    var.runner_base_image_digest,
    tostring(var.runner_secret_generation),
  ]))
}

resource "hcloud_firewall" "factory_runner" {
  count = local.runner_host_count

  # Zero rule blocks: Hetzner drops all inbound. The host reaches the edge through its own
  # outbound cloudflared tunnel only.
  name = "factory-runner-stg"

  labels = {
    app = "factory-runner"
    env = "staging"
  }
}

resource "hcloud_server" "factory_runner" {
  count = local.runner_host_count

  name        = "factory-runner-stg"
  image       = "ubuntu-24.04"
  server_type = var.runner_server_type
  location    = var.runner_location
  backups     = false

  user_data = base64gzip(local.runner_cloud_init)

  # Attached at create time, so the host never boots without its firewall.
  firewall_ids = [hcloud_firewall.factory_runner[0].id]

  shutdown_before_deletion = true

  # Public IPv4 for egress only (Doppler, Better Stack, GitHub, mirror.gcr.io, the tunnel
  # edges); inbound is the zero-rule firewall above. No `network` block.
  public_net {
    ipv4_enabled = true
    ipv6_enabled = true
  }

  labels = {
    app = "factory-runner"
    env = "staging"
  }

  lifecycle {
    ignore_changes       = [user_data]
    replace_triggered_by = [terraform_data.runner_host_inputs[count.index]]

    precondition {
      condition     = length(base64gzip(local.runner_cloud_init)) <= 32768
      error_message = "runner-cloud-init.yml renders above Hetzner's 32,768-byte user_data cap (measured as base64gzip)."
    }

    precondition {
      condition     = var.runner_commit_sha != null && var.runner_betterstack_ingest_host != null
      error_message = "the runner host needs runner_commit_sha and runner_betterstack_ingest_host (runner.auto.tfvars)."
    }
  }

  # A Cloudflare write failure aborts A2 before the billable host exists; on rollback the
  # server is destroyed before the tunnel.
  depends_on = [
    cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner,
    cloudflare_dns_record.factory_runner,
  ]
}

# No prevent_destroy: rollback and host replace must be able to detach the volume. Created
# after the server, so luks-open.sh's attach wait covers the gap.
resource "hcloud_volume_attachment" "factory_runner_state" {
  count = local.runner_host_count

  volume_id = hcloud_volume.factory_runner_state[0].id
  server_id = hcloud_server.factory_runner[0].id
  automount = false
}
