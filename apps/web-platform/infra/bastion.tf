# soleur-bastion — the dedicated SSH bastion (#12866, ADR-327 step 2a; CTO rulings F4, F5, F8).
#
# Step 2 built the host with sshd masked. Step 3 PR B (#12867, #12880 ruling) brings sshd up behind the closed
# ruleset: the Hetzner firewall still has zero inbound rules, the host's own nftables admits tcp/22 only from the
# connector holder's private address, and ssh.service starts only through bastion-hostkey-proof.sh's gate (marker,
# closed chain with the exact connector row, the host-key proof). The soleur-jump account it adds reaches tcp/22
# at the web hosts and git-data only; nothing dials it until the jump PR (bastion-cloud-init.yml header).
#
# BIRTH ONLY THROUGH apply_target=bastion-host-create. Every address in this file is listed in
# tests/scripts/lib/bastion-resources.txt (the birth gate's allow-set and the job's -target lines)
# and in OPERATOR_APPLIED_EXCLUSIONS, so the per-merge apply never reaches the bastion. Changing
# anything here is a replace (bastion-host-replace, #12879).

# (F5) Terraform-minted host key, copied from git-data's tls_private_key + ssh_keys pattern. It does
# NOT rotate on a replace: the replacement boots with the same key, so step 3's pin stays valid.
#
# EXPOSURE (the git-data residual, ADR-327): the private half sits in this root's state (here; the
# locked hcloud provider stores hcloud_server.bastion.user_data as a hash, userDataHashSum), in the
# runner-local plan file of a birth run, and the Hetzner metadata endpoint serves user_data to root
# on the host. A leaked copy stays valid until a deliberate rotation (runbook bastion-host.md). The
# heartbeat URL (#13113) sits in the same places; a leaked one is an owner escalation (same runbook).
resource "tls_private_key" "bastion_host_ssh" {
  algorithm = "ED25519"
}

locals {
  # The host's own file owns its private IP, as git-data owns local.git_data_private_ip. Distinct
  # from every var.web_hosts private_ip and the fixed hosts (.20 git-data, .30 registry, .40 inngest,
  # .50 reserved); the precondition below and bastion.test.sh SHAPE both check it.
  bastion_private_ip = "10.0.1.70"
  bastion_host_name  = "soleur-bastion"

  # (#12867 J-a, F5) The committed host-key pin's one key line, or "" (the precondition on hcloud_server.bastion then
  # fails once the key is known). Exactly one non-comment, non-blank line, and it must be an ED25519 key line with no
  # comment. The regex twins .github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh's ssh-ed25519 arm
  # (bastion-ssh-host-key.test.sh compares them). Not try(one(...), ""): one([]) is null, not an error, and null against
  # an unknown key reds every tftest plan; "" against an unknown key defers.
  bastion_pinned_host_key = length(regexall("(?m)^[ \\t]*[^# \\t\\r\\n]", file("${path.module}/${var.bastion_pin_path}"))) == 1 ? try(regexall("(?m)^ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43}$", file("${path.module}/${var.bastion_pin_path}"))[0], "") : ""

  # (#13157) The bastion's OWN Better Stack Logs source (soleur-bastion-logs-prd, team 520508,
  # eu-central-1a, 90 d): the ingest URL copied from the POST /api/v2/sources create response, the
  # git-data.tf precedent (local.git_data_betterstack_ingest_url). Not Terraform-managed (ADR-198
  # addendum). Minted 2026-12-03 (source 2868384, bootstrap.sh mint stage SOLEUR_BKM_PINS line);
  # scripts/betterstack-ingest-parity.test.sh carries the sentinel row that goes red if a
  # placeholder comes back.
  bastion_betterstack_ingest_url  = "https://s2868384.eu-central-1a.betterstackdata.com/"
  bastion_betterstack_ingest_host = regex("^https://([a-z0-9.-]+)/$", local.bastion_betterstack_ingest_url)[0]

  # (#13157) The whole render, stored base64gzip'd (git-data.tf and ADR-080's decode chain: cloud-init
  # detects the gzip magic after Hetzner's base64 transport). The emitter and its env file pushed the
  # plaintext render toward Hetzner's 32,768 B cap; the precondition below fails the plan, before any
  # destroy, if the STORED bytes ever pass it. bastion.test.sh BUDGET measures the same expression.
  # (#13414) The four scripts (three since #13414, the proof script since #12867 PR B) go in as raw file() text: see bastion-cloud-init.yml and bastion.test.sh's BUDGET line.
  # (#12867 PR B) The jump account's reach and the one source sshd admits, derived here and nowhere else.
  # bastion-jump-inputs.lock records the values; bastion.test.sh JUMP reds when they drift, and the PR that
  # moves them owns a "bastion replace follows" hold. one() is today's role shape (exactly one connector):
  # the connector PR that makes tunnel_connector a set of one or two holders rewrites one(), the
  # precondition below and the input row into a set (ADR-327 addendum, PR B).
  bastion_jump_targets  = sort(concat([for h in values(var.web_hosts) : h.private_ip], [local.git_data_private_ip]))
  bastion_ssh_source_ip = one([for h in values(var.web_hosts) : h.private_ip if h.tunnel_connector])
  # Joined here, not inside the precondition message: a quote nested in an interpolation inside an
  # hcloud block is refused by scripts/host-tcp-exposure.test.sh (its quote pairing would drift).
  bastion_jump_targets_text = join(", ", local.bastion_jump_targets)

  bastion_user_data_plain = templatefile("${path.module}/bastion-cloud-init.yml", {
    host_name  = local.bastion_host_name
    sentry_dsn = var.sentry_dsn
    # The egress allowlist's Sentry row. server.tf's one DSN parser; "" for an empty DSN, which the
    # job's DSN assertion refuses before any create.
    sentry_ingest_host           = local.sentry_dsn_parts.host
    private_ip                   = local.bastion_private_ip
    host_ssh_ed25519_private_key = tls_private_key.bastion_host_ssh.private_key_openssh
    host_ssh_ed25519_public_key  = trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)
    bastion_egress_sh            = file("${path.module}/bastion-egress.sh")
    # Base64, never raw: a newline in the vendor-returned URL would become root cloud-config.
    # betteruptime_heartbeat.bastion (uptime-alerts.tf) is created by the per-merge apply, so a
    # bastion plan shows it as no-op.
    bastion_heartbeat_env_b64 = base64encode("HEARTBEAT_URL=${betteruptime_heartbeat.bastion.url}\n")
    bastion_heartbeat_sh      = file("${path.module}/bastion-heartbeat.sh")
    # (#13157) The kernel-marker emitter, its 0600 env file (base64 for the same reason as the
    # heartbeat's) and the Logs ingest host for the egress allowlist's one optional row.
    bastion_kernel_marker_sh        = file("${path.module}/bastion-kernel-marker.sh")
    bastion_kernel_marker_env_b64   = base64encode("LOGS_TOKEN=${var.bastion_betterstack_logs_token}\nLOGS_INGEST_URL=${local.bastion_betterstack_ingest_url}\n")
    bastion_betterstack_ingest_host = local.bastion_betterstack_ingest_host
    # (#12867 J-log) The jump login log emitter, raw; it reads the kernel marker's env file.
    bastion_jump_log_sh = file("${path.module}/bastion-jump-log.sh")
    # (#12867 PR B) sshd behind the gate: the proof script raw (as the three scripts above), the jump
    # account's PermitOpen list and nft destination set, the one source address, and the CI public key the
    # jump account accepts (restrict,port-forwarding, from= that source).
    bastion_hostkey_proof_sh = file("${path.module}/bastion-hostkey-proof.sh")
    bastion_permitopen       = join(" ", [for ip in local.bastion_jump_targets : "${ip}:22"])
    bastion_jump_set         = join(", ", local.bastion_jump_targets)
    ssh_source_ip            = local.bastion_ssh_source_ip
    jump_authorized_key      = local.ci_ssh_pubkey
  })
  bastion_user_data = base64gzip(local.bastion_user_data_plain)
}

data "hcloud_server_type" "bastion" {
  name = "cpx12"
}

resource "hcloud_server" "bastion" {
  name = local.bastion_host_name
  # A literal, not a variable (F4): a type change is the owner's money decision, and a variable
  # invites a silent -var. If cpx12 is out of stock the stock gate refuses; do not switch type here.
  # Was cx23 until 2026-12-02: cx23 sold out in every EU location, and the owner chose cpx12 (1 vCPU AMD x86,
  # 2 GB, 40 GB, EUR 9.49) over waiting (#13113).
  server_type = "cpx12"
  location    = var.location
  image       = "ubuntu-24.04"
  # git-data's shape: the default key, so Hetzner never mints a root password. Create-time only.
  ssh_keys = [hcloud_ssh_key.default.id]

  # (F8) A public IPv4 for egress only (no NAT gateway exists in this account). No IPv6, so no path
  # bypasses the IPv4 allowlist.
  public_net {
    ipv4_enabled = true
    ipv6_enabled = false
  }

  user_data = local.bastion_user_data

  lifecycle {
    # (#12867 J-a, F5, Guard 3) No plan of the bastion passes unless the committed pin equals the Terraform key. A plan
    # whose key is unknown (a birth) defers this to the apply, after the key is created and before the server is. The
    # message names the capture script and never a key. Before capture this is red on every plan that includes the
    # bastion: that red is the T2 hold (R11).
    precondition {
      condition     = local.bastion_pinned_host_key == trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)
      error_message = "bastion-ssh-host-key.pub does not equal the Terraform host key: run `bash scripts/capture-bastion-host-key.sh --expect-fingerprint <published fingerprint>` (T2 hold)"
    }
    # Also the referencing edge that keeps data.hcloud_server_type.bastion alive under -target.
    precondition {
      condition     = data.hcloud_server_type.bastion.architecture == "x86"
      error_message = "cpx12 must be x86 (Hetzner reports architecture=${data.hcloud_server_type.bastion.architecture}); the bastion's cloud-init assumes amd64 packages."
    }
    # Same shape check as inngest-host.tf: the DSN is interpolated raw into the cloud-config, so a
    # trailing newline makes the whole document unparseable. Empty stays legal here so bare
    # validate/test plans resolve; the bastion-host-create job asserts it non-empty before it plans.
    precondition {
      condition     = nonsensitive(var.sentry_dsn == "" || can(regex("^https://[A-Za-z0-9]+@[A-Za-z0-9.-]+/[0-9]+$", var.sentry_dsn)))
      error_message = "var.sentry_dsn (TF_VAR_sentry_dsn from Doppler prd_terraform SENTRY_DSN) is not a well-formed Sentry DSN (https://<key>@<host>/<project>, no whitespace or trailing newline). The bastion's readiness event would never be sent."
    }
    precondition {
      condition = (
        cidrhost(hcloud_network_subnet.private.ip_range, 70) == local.bastion_private_ip &&
        !contains([for h in values(var.web_hosts) : h.private_ip], local.bastion_private_ip) &&
        !contains([local.git_data_private_ip, local.registry_private_ip, local.inngest_private_ip, var.grok_dogfood_private_ip], local.bastion_private_ip)
      )
      error_message = "local.bastion_private_ip=${local.bastion_private_ip} must be inside ${hcloud_network_subnet.private.ip_range} and distinct from every web host and fixed host private IP."
    }
    # (#12867 PR B) The jump reach and the ssh source: every target inside the private subnet and not the
    # bastion itself, and exactly one connector holder, which is a web host (one() returns null for none and
    # fails the plan for two).
    precondition {
      condition = (
        local.bastion_ssh_source_ip != null &&
        contains([for h in values(var.web_hosts) : h.private_ip], coalesce(local.bastion_ssh_source_ip, "-")) &&
        length(local.bastion_jump_targets) == length(distinct(local.bastion_jump_targets)) &&
        alltrue([for ip in local.bastion_jump_targets : can(cidrhost("${ip}/32", 0)) && cidrhost(hcloud_network_subnet.private.ip_range, tonumber(split(".", ip)[3])) == ip && ip != local.bastion_private_ip])
      )
      error_message = "the bastion's jump targets (${local.bastion_jump_targets_text}) must be distinct private-subnet addresses other than ${local.bastion_private_ip}, and exactly one web host must hold tunnel_connector (the ssh source)."
    }
    # (#13157, Guard 5) The STORED bytes against Hetzner's cap, and the header cloud-init needs. Both
    # nonsensitive() calls unmark only a boolean and a byte count, never the token; without the one in
    # error_message a failing check prints no message at all (inngest-host.tf:504/:589 shape).
    precondition {
      condition     = nonsensitive(length(local.bastion_user_data) <= 32768 && startswith(local.bastion_user_data_plain, "#cloud-config\n"))
      error_message = "bastion user_data is ${nonsensitive(length(local.bastion_user_data))} B base64gzip'd against Hetzner's 32,768 B cap, or has lost its #cloud-config header. Refusing to plan: a -replace would destroy the host and then fail the create."
    }
    # (#13414) Each script is exactly one write_files entry of the REAL render, keys {path, content, owner,
    # permissions}, content byte-identical to its repo file (bastion.test.sh header, layer 2). nonsensitive()
    # unmarks only the boolean; the message names paths only, never the render (host private key, heartbeat
    # URL, Logs token). An unknown render (a birth plan's new host key) defers the check to the create.
    precondition {
      condition = nonsensitive(alltrue([for p, f in {
        "/usr/local/sbin/bastion-egress.sh"        = "bastion-egress.sh"
        "/usr/local/sbin/bastion-heartbeat.sh"     = "bastion-heartbeat.sh"
        "/usr/local/sbin/bastion-kernel-marker.sh" = "bastion-kernel-marker.sh"
        "/usr/local/sbin/bastion-jump-log.sh"      = "bastion-jump-log.sh"
        "/usr/local/sbin/bastion-hostkey-proof.sh" = "bastion-hostkey-proof.sh"
      } : try(one([for w in yamldecode(local.bastion_user_data_plain).write_files : toset(keys(w)) == toset(["path", "content", "owner", "permissions"]) && w.content == file("${path.module}/${f}") if w.path == p]) == true, false)]))
      error_message = "bastion user_data must install /usr/local/sbin/bastion-egress.sh, bastion-heartbeat.sh, bastion-kernel-marker.sh, bastion-jump-log.sh and bastion-hostkey-proof.sh each as exactly one raw write_files entry (path, content, owner, permissions; no encoding or source) byte-identical to its repo file."
    }
    ignore_changes = [ssh_keys]
  }

  labels = {
    app  = "soleur-web-platform"
    role = "bastion"
  }
}

resource "hcloud_server_network" "bastion" {
  server_id = hcloud_server.bastion.id
  subnet_id = hcloud_network_subnet.private.id
  ip        = local.bastion_private_ip
}

# (F8) Zero inbound rules = deny-all on the public interface. Bound by the separate attachment
# below (git-data's form), never inline firewall_ids: the birth gate reads that binding.
resource "hcloud_firewall" "bastion" {
  name = "soleur-bastion"

  labels = {
    app  = "soleur-web-platform"
    role = "bastion"
  }
}

resource "hcloud_firewall_attachment" "bastion" {
  firewall_id = hcloud_firewall.bastion.id
  server_ids  = [hcloud_server.bastion.id]
}

output "bastion_ssh_host_key_fingerprint" {
  description = "SHA256 fingerprint of the bastion SSH host key (tls_private_key.bastion_host_ssh); step 3 pins it."
  value       = tls_private_key.bastion_host_ssh.public_key_fingerprint_sha256
}

output "bastion_private_ip" {
  description = "The bastion's private-network address, as the NIC attachment holds it."
  # From the attachment, not the local: under -target a root output is written only when it depends
  # on a targeted resource, so a local-only output is never in state and `terraform output` fails.
  value = hcloud_server_network.bastion.ip
}
