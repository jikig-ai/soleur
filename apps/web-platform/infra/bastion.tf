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
  # moves them owns a "bastion replace follows" hold.
  # (#12867 C-a, F11) The source is the address of the one web-host member of var.tunnel_connector_holders. The
  # variable's validation holds the set to exactly one element other than "bastion", so one() sees exactly one key
  # and the source stays a single address (10.0.1.11, web-2, unchanged); the bastion's own connector, when the set
  # names it, dials sshd through loopback and needs no input row. try() turns a key that is not in var.web_hosts into
  # null, which the F11 precondition below refuses.
  bastion_jump_targets  = sort(concat([for h in values(var.web_hosts) : h.private_ip], [local.git_data_private_ip]))
  bastion_ssh_source_ip = try(var.web_hosts[one([for k in var.tunnel_connector_holders : k if k != "bastion"])].private_ip, null)

  # (#12867 C-a, F1, F3) The bastion runs a second tunnel connector only when the holder set names it. Off (today),
  # every connector block of bastion-cloud-init.yml renders to nothing and the render is byte-identical to before C-a.
  bastion_tunnel_connector = contains(var.tunnel_connector_holders, "bastion")

  # (#12867 C-a, F10, F15) The private origins the bastion's cloudflared may dial, as "<ip>:<port>", sorted: the uid-bound
  # rows of the bastion's output chain. HOLDER-FREE: it never reads local.jump_holder or local.jump_holder_private_ip,
  # so a jump move never changes the bastion's rows and never needs a bastion replace. The ssh. row is web-1's address
  # (the drain target), not the holder's; with the bastion holding the jump, ssh. reaches its own sshd through loopback,
  # which iif/oif "lo" accept already admit. That row exists only while web-1 is a var.web_hosts key (the filter yields
  # nothing once it leaves; Step 7, #12871, moves deploy. and the drain target off web-1 first). (#12868 PR 1) Every
  # var.web_hosts key's :9443 is a row, so a per-host deploy hostname needs no second bastion replace. The ports are tunnel.tf's literals: deploy. is the stunnel4 TLS 1.3 terminator on :9443 since #13782
  # (D4), never webhook.service's :9000. bastion-connector-origins.lock records the value;
  # tests/bastion-jump-locals.tftest.hcl and bastion-origins-holder-swap.test.sh hold the two equal.
  bastion_connector_origins = sort(concat(
    [for k, ip in local.jump_role_private_ips : "${ip}:22" if k == "web-1"],
    [for h in values(var.web_hosts) : "${h.private_ip}:9443"],
    [local.registry_endpoint],
  ))
  # (#12868 PR 1) The deploy. target the probe's start rule protects. It reads var.web_hosts, not local.tunnel_origin_deploy,
  # because that local fails to evaluate once web-1 leaves the map; "" then, which the probe refuses (why=no_deploy_origin).
  # tests/bastion-jump-locals.tftest.hcl holds it equal to local.tunnel_origin_deploy.
  bastion_deploy_origin = join("", [for k, h in var.web_hosts : "${h.private_ip}:9443" if k == "web-1"])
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
    # (#12867 C-a) "" only when the holder set's web host is not a var.web_hosts key (the local is then null): the F11
    # precondition below refuses that plan, and a null here would fail the render first, before any precondition
    # could name the cause.
    ssh_source_ip       = local.bastion_ssh_source_ip != null ? local.bastion_ssh_source_ip : ""
    jump_authorized_key = local.ci_ssh_pubkey
    # (#12867 C-a, F2, F3, F10) The connector's inputs, read only inside the template's connector blocks. The flag;
    # the tunnel token as a base64 env-file line ("" while off, so no token reaches the off render; the same token
    # the web hosts get, ADR-114: one tunnel); the connector script, raw; and the origin rows as nft
    # concatenated elements ("<ip> . <port>, ...").
    bastion_tunnel_connector       = local.bastion_tunnel_connector
    bastion_tunnel_token_env_b64   = local.bastion_tunnel_connector ? base64encode("TUNNEL_TOKEN=${cloudflare_zero_trust_tunnel_cloudflared.web.tunnel_token}\n") : ""
    bastion_connector_sh           = file("${path.module}/bastion-connector.sh")
    bastion_connector_origin_elems = join(", ", [for o in local.bastion_connector_origins : replace(o, ":", " . ")])
    bastion_deploy_origin          = local.bastion_deploy_origin
    # (#13782 D4/D10) The webhook TLS trust anchor (the leaf certificate, public) for the connector's deploy. origin
    # (ca_pool), base64 so no PEM newline reaches the cloud-config. "" while off: bastion-cloud-init.yml reads it
    # only inside `%{ if bastion_tunnel_connector ~}`, the same convention as the token and DSN variables.
    bastion_webhook_tls_ca_b64 = local.bastion_tunnel_connector ? base64encode(tls_self_signed_cert.webhook_tls.cert_pem) : ""
    # (#13894 ruling A) The identity project's DSN, for the id send only (bastion-identity.tf). "" while off.
    bastion_identity_dsn = local.bastion_tunnel_connector ? local.bastion_identity_dsn : ""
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
  image       = "ubuntu-26.04"
  # git-data's shape: the default key, so Hetzner never mints a root password. Create-time only.
  ssh_keys = [hcloud_ssh_key.default.id]

  # (F8) A public IPv4 for egress only (no NAT gateway exists in this account). No IPv6, so no path
  # bypasses the IPv4 allowlist.
  public_net {
    ipv4_enabled = true
    ipv6_enabled = false
  }

  user_data = local.bastion_user_data

  # (#12867 F17, C-b, #13894 CTO ruling G) Request graceful ACPI shutdown before Hetzner destroys the bastion on
  # replace so soleur-cloudflared.service can drain with its 30s grace period (TimeoutStopSec=45).
  shutdown_before_deletion = true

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
    # (#12867 PR B, C-a F11) The jump reach and the ssh source: every target inside the private subnet and not the
    # bastion itself, and the holder set exactly one var.web_hosts key plus an optional "bastion" (the same rule as the
    # tunnel config's precondition; a bastion replace applies this resource under -target, where the variable's
    # validation alone would not be enough, F15). The web-host holder's address is the ssh source.
    precondition {
      condition = (
        alltrue([for k in var.tunnel_connector_holders : k == "bastion" || contains(keys(var.web_hosts), k)]) &&
        length([for k in var.tunnel_connector_holders : k if k != "bastion"]) == 1 &&
        local.bastion_ssh_source_ip != null &&
        contains([for h in values(var.web_hosts) : h.private_ip], coalesce(local.bastion_ssh_source_ip, "-")) &&
        length(local.bastion_jump_targets) == length(distinct(local.bastion_jump_targets)) &&
        alltrue([for ip in local.bastion_jump_targets : can(cidrhost("${ip}/32", 0)) && cidrhost(hcloud_network_subnet.private.ip_range, tonumber(split(".", ip)[3])) == ip && ip != local.bastion_private_ip])
      )
      error_message = "the bastion's jump targets (${local.bastion_jump_targets_text}) must be distinct private-subnet addresses other than ${local.bastion_private_ip}, and var.tunnel_connector_holders must be exactly one var.web_hosts key plus optionally bastion (#12867 F11; that web host is the ssh source)."
    }
    # (#12867 C-a, F15) The holder rule, twinned on the tunnel config (what a jump move applies): while the bastion
    # holds a connector, the jump holder is web-1 or the bastion, because local.bastion_connector_origins admits
    # only web-1's tcp/22 for ssh. (the bastion's own sshd is loopback).
    precondition {
      condition     = !contains(var.tunnel_connector_holders, "bastion") || contains(["web-1", "bastion"], local.jump_holder)
      error_message = "While var.tunnel_connector_holders holds bastion, local.jump_holder must be web-1 or bastion (#12867 F15): the bastion connector's rows reach only web-1's tcp/22 and its own sshd."
    }
    # (#12867 C-a, F8, #13894 review ruling A) While the bastion holds a connector, its id goes to the infra-only
    # identity project (bastion-identity.tf): the DSN must parse, name a project other than web-platform's (whose DSN
    # is public, so an event there proves nothing), and share web-platform's ingest host (the one Sentry row of the
    # bastion's egress filter). nonsensitive() unmarks only the boolean; the message names no DSN.
    precondition {
      condition = !local.bastion_tunnel_connector || nonsensitive(
        local.bastion_identity_dsn_parts.project != "" &&
        local.bastion_identity_dsn_parts.project != local.sentry_dsn_parts.project &&
        local.bastion_identity_dsn_parts.host == local.sentry_dsn_parts.host
      )
      error_message = "While var.tunnel_connector_holders holds bastion, the Sentry root's bastion_identity_dsn output (web-platform/sentry state, read by bastion-identity.tf) must be a well-formed DSN of a project other than web-platform's, on web-platform's ingest host (#12867 F8, #13894 ruling A). Apply the Sentry root first (apply-sentry-infra.yml)."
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
    # (#12867 C-a) bastion-connector.sh joins the map only while the connector is on; off, the render carries no
    # connector script and the check is the five scripts as before.
    precondition {
      condition = nonsensitive(alltrue([for p, f in merge({
        "/usr/local/sbin/bastion-egress.sh"        = "bastion-egress.sh"
        "/usr/local/sbin/bastion-heartbeat.sh"     = "bastion-heartbeat.sh"
        "/usr/local/sbin/bastion-kernel-marker.sh" = "bastion-kernel-marker.sh"
        "/usr/local/sbin/bastion-jump-log.sh"      = "bastion-jump-log.sh"
        "/usr/local/sbin/bastion-hostkey-proof.sh" = "bastion-hostkey-proof.sh"
        }, local.bastion_tunnel_connector ? {
        "/usr/local/sbin/bastion-connector.sh" = "bastion-connector.sh"
      } : {}) : try(one([for w in yamldecode(local.bastion_user_data_plain).write_files : toset(keys(w)) == toset(["path", "content", "owner", "permissions"]) && w.content == file("${path.module}/${f}") if w.path == p]) == true, false)]))
      error_message = "bastion user_data must install /usr/local/sbin/bastion-egress.sh, bastion-heartbeat.sh, bastion-kernel-marker.sh, bastion-jump-log.sh and bastion-hostkey-proof.sh (and bastion-connector.sh while the connector is on) each as exactly one raw write_files entry (path, content, owner, permissions; no encoding or source) byte-identical to its repo file."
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
