# Secrets injected via Doppler (nested invocation for R2 backend + TF variables):
#
#   doppler run --project soleur --config prd_terraform -- \
#     doppler run --token "$(doppler configure get token --plain)" \
#       --project soleur --config prd_terraform --name-transformer tf-var -- \
#     terraform plan
#
# Why nested: --name-transformer tf-var replaces ALL key names (AWS_ACCESS_KEY_ID
# becomes TF_VAR_aws_access_key_id). The S3/R2 backend needs plain AWS_ACCESS_KEY_ID.
# The outer call injects plain env vars; the inner call adds TF_VAR_* versions.
# Why --token: The DOPPLER_TOKEN secret (Doppler service token for server injection)
# collides with the CLI's auth token. Passing --token explicitly on the inner call
# ensures the CLI authenticates with the personal token, not the service token.

variable "hcloud_token" {
  description = "Hetzner Cloud API token"
  type        = string
  sensitive   = true
}

variable "admin_ips" {
  description = "IP addresses allowed to SSH into the server (CIDR notation)"
  type        = list(string)
}

variable "ssh_key_path" {
  description = "Path to the public SSH key file"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "server_type" {
  description = "Hetzner server type (cx33 = 4 vCPU, 8GB RAM)"
  type        = string
  default     = "cx33"
}

variable "location" {
  description = "Hetzner datacenter location (web + git-data hosts). NOT the registry — that has its own var.registry_location so the two can diverge (#6122: the registry lives in nbg1, provisioned during a hel1 capacity outage)."
  type        = string
  default     = "hel1"
  # EU residency (#6453). var.web_hosts pins its per-host location (:94-96) but this
  # scalar — which places the git-data host and is overridable by TF_VAR_location —
  # carried no check at all. Hetzner's /v1/datacenters really does return ash-dc1 (US),
  # hil-dc1 (US) and sin-dc1 (Singapore), so an unvalidated var is one typo away from a
  # non-EU prod host. Config-phase only: no resource is created, modified or destroyed.
  validation {
    condition     = contains(["nbg1", "fsn1", "hel1"], var.location)
    error_message = "location must be an EU Hetzner DC (nbg1/fsn1/hel1) — GDPR residency (CLO T-1, GA-blocking). A non-EU host is rejected before it is created, not after it holds data."
  }
}

variable "registry_location" {
  description = "Hetzner datacenter location for the zot registry host + its volume (#6122). Separate from var.location so the registry can move regions independently. Originally nbg1 (provisioned there during a hel1/eu-central cx23-stock outage). MOVED nbg1→**hel1** (#6288): the OOM remediation needs an 8 GB host, and cx33 (8 GB, ~€8.49/mo) is available in hel1 but not nbg1 (nbg1's cheapest 8 GB was cpx32 ~€35/mo). hel1 is the same eu-central network zone (10.0.1.0/24 spans it) + where the web/git-data/inngest hosts live. The location change is ForceNew on hcloud_volume.registry — the nbg1 store volume is destroyed and a fresh hel1 volume is created; the 35 GB store re-fills from the next CI dual-push (zot is a mirror). NOTE: pulls do NOT fall through to GHCR meanwhile — that claim was RETRACTED by #7071 (host->GHCR read PAT revoked 401, minter disabled 403 DENIED), so no host pulls from GHCR at all and the refill window is a deploy-blocking one."
  type        = string
  default     = "hel1"
  # EU residency (#6453) — same rule as var.location above, enforced separately because
  # the two deliberately diverge (the registry moved nbg1 -> hel1 independently, #6288).
  # This var is the TARGET of the registry-region-migrate dispatch, i.e. the one location
  # an operator changes by hand, which makes it the likeliest to receive a non-EU value.
  validation {
    condition     = contains(["nbg1", "fsn1", "hel1"], var.registry_location)
    error_message = "registry_location must be an EU Hetzner DC (nbg1/fsn1/hel1) — GDPR residency (CLO T-1, GA-blocking). The zot store mirrors GHCR artifacts; it is rejected before it lands outside the EU."
  }
}

variable "image_name" {
  description = "Docker image to deploy"
  type        = string
  default     = "ghcr.io/jikig-ai/soleur-web-platform:latest"
}

variable "volume_size" {
  description = "Size of the persistent volume in GB (for /workspaces)"
  type        = number
  default     = 20
}

variable "cf_api_token" {
  description = "Cloudflare API token (Tunnel, Access, DNS, Notifications permissions; PLUS post-#11181 widen 2026-10-30: account-level Load Balancing: Monitors and Pools:Edit + zone-level Load Balancers:Edit — APPENDED to the ops-owned user token, never rebuilt, verified live via cf-token-scope.sh --profile default-token --expect-lb-scopes → exit 0 with both LB probes 403->200 and all four retained probes still authorized. THIS DESCRIPTION IS THE SCOPE LEDGER per ADR-130 — a new LB-family resource needs a matching permission here AND on the live token, or the apply 403s.)"
  type        = string
  sensitive   = true
}

# --- Epic #5274 Phase 3 (ADR-068) — multi-host web cluster -------------------
# Keyed map of web hosts. `web-1` is the PRE-EXISTING host; its config MUST match
# current state (location=hel1, server_type=cx33, private_ip=10.0.1.10) so the
# for_each `moved` migration is 0-destroy — changing web-1's location/server_type
# would force-REPLACE the live prod host (single-user incident). Keys are IMMUTABLE
# post-migration (`moved`-block for_each keys; never rename). EU-location-pinned for
# GDPR residency (CLO T-1, GA-blocking).
variable "web_hosts" {
  description = "Web-host cluster (multi-host /workspaces, ADR-068 Phase 3). web-1 = pre-existing host; keys immutable post-migration; EU-location-pinned (CLO T-1)."
  # (The former `monitored` per-host flag was removed with the #5933 per-host uptime
  # probe/monitor — uptime is now monitored at app.soleur.ai, see uptime-alerts.tf.)
  # Keyed role fields (#9421 Part 2a, ADR-327): every role a host holds is a field here, never a
  # `key == "web-N"` predicate, so a new host is one map entry. lb_weight is the host's declared GA
  # pool weight (a gated drain can only lower it, cloudflare-lb.tf); exactly one host carries
  # luks_monitor_profile = "primary". The tunnel connector is not a field here: var.tunnel_connector_holders below
  # names its holders (#12867 C-a, F11). The ssh. ingress target is not a field either:
  # it is local.jump_holder in tunnel.tf (#12867 J-a), which names a web_hosts key or "bastion", so no key may be "bastion".
  # luks_monitor_profile is not yet wired into a host: cloud-init.yml writes LUKS_MONITOR_PROFILE=standby
  # for every birth, and web-1, the primary, is never re-born. The PR that first births a primary wires it
  # into the render. Today one thing reads it: the GA pool's ungated-host precondition (cloudflare-lb.tf),
  # which lets only the primary serve outside the drain gate.
  type = map(object({
    location             = string
    private_ip           = string
    server_type          = optional(string, "cx33")
    image                = optional(string, "ubuntu-26.04")
    lb_weight            = optional(number, 0)
    luks_monitor_profile = optional(string, "standby")
  }))
  # web-2 RE-ADDED 2026-07-24 as a FRESH cattle out-of-band standby (ADR-143, #6459) — a
  # different host from the fsn1/10.0.1.11 warm standby RETIRED 2026-07-17 (#6538, which cost
  # €8.49/mo standing by for a cutover with no consumer). This web-2 has a CONSUMER: it proves
  # fresh-boot readiness (#6459), is the cattle-host template Phase 4's disposability proof
  # rebuilds, and de-risks the Phase-5 web-1 de-pet. Born in hel1 (inside the location-scoped
  # web_spread placement group, server.tf:134) on **cpx22** (2c/4g x86, ~€19.49/mo net) — SIZED TO
  # MEASURED web-1 usage, not web-1's over-provisioned cx33 shape: 30-day Better Stack host_metrics
  # show web-1 peaks ~1.5 GB RAM / 0.48 load15 (ADR-143 D1), so 4 GB / 2 vCPU is ample.
  #
  # TYPE REPINNED cx23 → cpx22 2026-07-26 (#6966), FORCED BY STOCK, not by sizing. cpx22 matches
  # cx23 on cores and RAM exactly (2c/4g) and doubles local disk (40→80 GB), so the ADR-143 D1
  # sizing rationale above is UNCHANGED — this is a price change (+€14.00/mo net). The prior
  # comment here claimed "cx23 is the cheapest orderable 4g x86 in hel1"; that is now FALSE and is
  # deleted rather than left standing as stale justification. LIVE PROBE 2026-07-26 ~18:05 UTC
  # (/v1/datacenters .server_types.available): the ENTIRE cx line (incl. cx23 AND web-1's cx33) and
  # the ENTIRE cax ARM line are orderable in 0 of 3 EU DCs; the orderable set is identical in
  # nbg1-dc3/hel1-dc2/fsn1-dc14 = cpx12 cpx22 cpx32 cpx42 cpx52 cpx62 ccx13 ccx23 ccx33 ccx43
  # ccx53 ccx63. No `deprecation` block is set on any of them — Hetzner simply stopped selling them
  # in our region. cpx22 was the cheapest ORDERABLE like-for-like (2c/4g) x86 ON THAT 2026-07-26 PROBE (cx23,
  # €5.49, was ✗ that day and ✓ again on 2026-08-06 — cheapest-orderable is a dated reading,
  # not a standing fact); cpx12 (1c/2g,
  # ~€11.49) is the only cheaper orderable option and was rejected on headroom — 1.5 GB measured
  # peak on a 2 GB box is 75% with ~0 headroom, and its 1 vCPU would force a reboot-forcing resize
  # at the GA flip (i.e. a second birth cycle through the gated dispatch). Recorded as an ADR-143
  # addendum (2026-07-26), not a new ADR: ADR-143 already anticipated a shape change here.
  #
  # MEASUREMENT TRAP — read `.server_types.available` (orderable NOW), NEVER `.supported` (what a
  # DC *can* host, 24 per EU DC): a gate built on `.supported` passes this trap silently. The
  # `hcloud` CLI has the SAME trap (`hcloud server-type list -o columns=name,location` reports the
  # SUPPORTED set — on 2026-07-15 it said `cx33 -> fsn1,nbg1,hel1` while cx33 was orderable
  # NOWHERE). Full writeup at the head of tests/scripts/lib/stock-preflight-gate.sh. Stock moves on
  # an HOURS timescale, so re-probe before any apply that CREATES a host.
  #
  # ARCH: cpx22 is x86/amd64, same architecture as cx23 (only the CPU vendor differs, Intel→AMD),
  # so nothing downstream changes — there is no arch derivation for web hosts at all (server.tf
  # passes each.value.server_type straight through, unlike var.registry_server_type,
  # var.inngest_server_type and — since #6570 — var.git_data_server_type, which all three
  # derive arm64/amd64). NOTE the latent constraint that creates: a
  # web host can never be born on the cax ARM line regardless of stock, because cloud-init.yml
  # PINS amd64 in three places (Doppler CLI, the Docker apt `arch=amd64` line, the webhook binary).
  #
  # DISASTER-RECOVERY GAP (feeds #6460) — PARTIALLY RESTATED 2026-08-06 (#7309). One of its
  # three legs was measured false; the other two STAND. Read which is which before relying on it.
  #
  # It used to read: THREE running hosts sit on types that can no longer be ordered —
  # web-1/soleur-web-platform (cx33), soleur-grok-dogfood (cx33) and soleur-registry (cx23).
  #
  # Probed live 2026-08-06, `.server_types.available`, 3 samples, PER DATACENTER. The full
  # series and its per-probe sources are SINGLE-SOURCED at zot-registry.tf, anchor
  # "STOCK REALITY"; only the 2026-08-06 hel1-dc2 row is repeated here, because it is the row
  # that decides the claim in this block and the block is unreadable without it:
  #   hel1-dc2    cx23 ✓   cx33 ✗   cpx22 ✓   cax11 ✗
  #   (cx33 is ✓ in nbg1-dc3 and fsn1-dc14 — see the anchor; it buys the hel1 hosts nothing.)
  #
  # So: the cx23 leg is FALSE — cx23 is orderable in hel1-dc2 again (it was ✗ there on
  # 2026-07-26 and ✗ again on 2026-08-04). The two cx33 legs are TRUE AND UNCHANGED: web-1 and
  # soleur-grok-dogfood both run in hel1, where cx33 is NOT orderable. cx33's ✓ in nbg1-dc3 and
  # fsn1-dc14 buys those two hosts nothing — a host cannot be rebuilt in a datacenter it does
  # not live in without also moving region, which is a different and larger decision.
  #
  # THAT PER-DC SPLIT IS THE POINT, and it is the trap this note previously walked into: a
  # catalog-wide reading is not a datacenter reading. cx33 reads "available" if you look at the
  # fleet and "unavailable" if you look at hel1-dc2, and only the second one answers "can web-1
  # be rebuilt". This is the same class of error as reading `.supported` for `.available`, one
  # level down. Always project the probe onto the DC the host actually runs in.
  #
  # The rebuild-is-a-type-decision consequence stands for ALL THREE hosts, and for two different
  # reasons. For the cx33 pair it is the original reason: the type is not orderable where they
  # run. For soleur-registry it is now the stronger one: the type IS orderable today and was not
  # two days ago, so a green probe is not a guarantee — availability is not a property of a
  # server type, it is a point-in-time reading of vendor supply that moves in both directions,
  # and a dated ✓ is not a capacity reservation. soleur-registry was repinned to cpx22 on that
  # basis (#7309, see var.registry_server_type); cpx22 was ✓ at every recorded probe. The two
  # cx33 hosts are unrepinned. Nothing catches "a declared type left the orderable set" until an
  # apply, and nothing re-checks a type that came BACK; that periodic audit is #6460. Whatever
  # it samples, it must sample REPEATEDLY and PER DATACENTER — a single fleet-wide probe would
  # have certified any of the contradictory answers above.
  #
  # Resize to a serving shape at the GA flip only if web-2's OWN metrics warrant (a
  # server_type change is a reboot-forcing in-place update — reboot_updates guard). It reuses
  # the freed 10.0.1.11 address. web-2 was a weight-0 pool member by 2026-11-01 (ADR-263 2026-12-02 marker; ADR-068 addendum 2026-11-01), served
  # intermittently from the 2026-11-08 serve flip (#12167) until the 2026-11-18T14:08:06Z drain (run 44320672915; windows: ADR-143 2026-12-02 marker), then left the pool when the pool left the configuration (#12931): a
  # Soleur-account GA LB pool holds it at weight 0 since 2026-12-02 (#12983; lb_weight = 1 below is capped by
  # var.web2_lb_weight, default 0 as of 2026-12-02). The dns.tf app record stays web-1-only, and the single tunnel connector is
  # web-2's (var.tunnel_connector_holders below: management-plane ingress only, no app.soleur.ai weight). A request to web-2
  # pre-flip hit the empty /workspaces (the sole copy is web-1's volume) = workspace-gone.
  # Keys are IMMUTABLE (moved-block for_each; never rename web-1 — 29 refs / 6 files, ADR-143 D4).
  default = {
    "web-1" = { location = "hel1", private_ip = "10.0.1.10", image = "ubuntu-24.04", lb_weight = 1, luks_monitor_profile = "primary" }
    "web-2" = { location = "hel1", private_ip = "10.0.1.11", server_type = "cpx22", image = "ubuntu-26.04", lb_weight = 1 }
  }
  validation {
    condition     = alltrue([for h in values(var.web_hosts) : contains(["nbg1", "fsn1", "hel1"], h.location)])
    error_message = "web_hosts location must be an EU Hetzner DC (nbg1/fsn1/hel1) — GDPR residency (CLO T-1, GA-blocking). A non-EU web host or placement group is rejected before it serves."
  }
  validation {
    condition     = alltrue([for h in values(var.web_hosts) : can(regex("^10\\.0\\.1\\.[0-9]{1,3}$", h.private_ip))])
    error_message = "web_hosts private_ip must be a host address in the 10.0.1.0/24 private subnet (network.tf)."
  }
  validation {
    condition     = alltrue([for h in values(var.web_hosts) : tonumber(split(".", h.private_ip)[3]) >= 2 && tonumber(split(".", h.private_ip)[3]) <= 254])
    error_message = "web_hosts private_ip last octet must be 2-254 (.0 is the network, .1 the Hetzner gateway, .255 broadcast)."
  }
  validation {
    condition     = length(distinct([for h in values(var.web_hosts) : h.private_ip])) == length(var.web_hosts)
    error_message = "web_hosts private_ip values must be unique."
  }
  # The next two use == rather than contains(): test-eu-location-allowset-parity.sh reads every
  # contains() allow-set in this file as an EU location set.
  validation {
    condition     = alltrue([for h in values(var.web_hosts) : h.lb_weight == 0 || h.lb_weight == 1])
    error_message = "web_hosts lb_weight must be 0 (drained member) or 1 (serving)."
  }
  validation {
    condition     = alltrue([for h in values(var.web_hosts) : h.luks_monitor_profile == "primary" || h.luks_monitor_profile == "standby"]) && length([for h in values(var.web_hosts) : h if h.luks_monitor_profile == "primary"]) == 1
    error_message = "web_hosts luks_monitor_profile must be primary or standby, with exactly one primary host."
  }
  # (#13777) cloud-init.yml hardcodes ubuntu-26.04 mlkem768x25519-sha256 and resolute Docker APT;
  # uses == rather than contains() (see test-eu-location-allowset-parity.sh above).
  validation {
    condition     = alltrue([for h in values(var.web_hosts) : h.image == "ubuntu-26.04" || (h.luks_monitor_profile == "primary" && h.image == "ubuntu-24.04")])
    error_message = "web_hosts image must be ubuntu-26.04 for all cattle/standby hosts (cloud-init.yml requires OpenSSH 10.x ML-KEM and resolute Docker APT); ubuntu-24.04 is allowed only on the legacy primary host."
  }
  validation {
    condition     = !contains(keys(var.web_hosts), "bastion")
    error_message = "web_hosts may not hold a key named bastion: local.jump_holder reserves that name for the dedicated bastion (#12867 J-a)."
  }
  # (#14081 PR 2a, SS-5) Keys reach SQL unescaped: server.tf local.web_host_name renders each key into a Better Stack
  # host_name that betterstack-logs-alerts.tf quotes into the webhook_tls_probe_silent `host_name IN ('...')` list, so
  # a key is held to the lower-case name shape web-hosts-generic census C8 already reads keys with (no quote,
  # backslash or space can reach the literal). Deliberately not ^web-N$: that would also reject "bastion" and so mask
  # the bastion validation above in tests/jump-holder-role.tftest.hcl (expect_failures cannot name a validation block).
  validation {
    condition     = alltrue([for k in keys(var.web_hosts) : can(regex("^[a-z][a-z0-9-]*$", k))])
    error_message = "web_hosts keys must match ^[a-z][a-z0-9-]*$ (e.g. web-3): each key is rendered unescaped into the webhook_tls_probe_silent host_name IN list (betterstack-logs-alerts.tf)."
  }
}

# (#12867 C-a/C-b, F11) The hosts that run a tunnel connector: exactly one var.web_hosts key, plus "bastion" when the
# bastion holds a second connector (ADR-114 I1 as amended by ADR-327's connector addendum). C-b flips the default from
# ["web-2"] to ["web-2", "bastion"] (active on the bastion after C-b's activation replace). tunnel-connector-holders.lock
# records length() for the connector census (F7), and a tftest row holds the two equal.
#
# The validation is self-contained on purpose: membership in var.web_hosts and the jump-holder rule (F15) are
# preconditions on cloudflare_zero_trust_tunnel_cloudflared_config.web and hcloud_server.bastion, because on Terraform
# 1.10.5 a validation does not fire under a -target that does not reach the variable, and every route that applies
# either resource is a targeted plan. No validation here references another object, so required_version stays >= 1.7.
# A set, so a duplicate element cannot fake a second holder.
variable "tunnel_connector_holders" {
  description = "Tunnel connector holders: exactly one var.web_hosts key, plus optionally \"bastion\" (#12867, ADR-327)."
  type        = set(string)
  default     = ["web-2", "bastion"]
  validation {
    condition     = alltrue([for k in var.tunnel_connector_holders : can(regex("^(bastion|web-[0-9]+)$", k))]) && length([for k in var.tunnel_connector_holders : k if k != "bastion"]) == 1
    error_message = "tunnel_connector_holders must hold only bastion or web-N names, and exactly one element other than bastion (one web host, ADR-114 I1 as amended)."
  }
}

# (#12867 J-a, F5) The committed bastion host-key pin the hcloud_server.bastion precondition compares with the Terraform
# key, relative to this module. A variable only so the tftests can point it at synthesized pins under tests/fixtures/;
# the validation keeps it inside the module. A planted TF_VAR_bastion_pin_path gains nothing: the precondition still
# requires the file to equal the Terraform key, and the bridge reads the committed path, never this variable.
variable "bastion_pin_path" {
  description = "Module-relative path of the bastion SSH host-key pin (default the committed bastion-ssh-host-key.pub)."
  type        = string
  default     = "bastion-ssh-host-key.pub"
  validation {
    condition     = can(regex("^(tests/fixtures/)?[a-z0-9-]+\\.pub$", var.bastion_pin_path))
    error_message = "bastion_pin_path must be a .pub file in this module, or in its tests/fixtures/."
  }
}

# --- Epic #5274 Phase 2 PR B (ADR-068) — git-data host -----------------------
# No no-default operator-mint TF_VAR is added: the transport key is tls-generated
# (tls_private_key.git_transport, git-data.tf) and the betterstack/doppler tokens
# already exist (hr-tf-variable-no-operator-mint-default).

variable "git_data_server_type" {
  description = "Hetzner server type for the git-data host. HOST ARCH IS DERIVED FROM THIS: cax* (Ampere) → arm64, cpx*/cx*/ccx* → amd64 — mirroring var.registry_server_type and var.inngest_server_type. Every arch-coupled download in cloud-init-git-data.yml (today: the Doppler CLI + its checksum) is selected off modules/git-data-userdata/main.tf local.git_data_arch, so both arms boot correctly; that derivation lives in the module because both the production root and the rung-2 rehearsal root render through it, and a per-caller copy was compared by nothing (#7025 R7). git-data.tf declares NO arch of its own: the phantom/wrong-arch precondition reads that same derivation back as module.git_data_userdata.arch, so the arch it validates and the arch the render downloads cannot diverge — there is one ternary, not two held equal by convention. git-data-luks.test.sh A16 pins the derivation's orientation and A16b pins that wire (plus the absence of a second declaration). cpx22 (2 vCPU AMD x86, 4 GB, ~€19.49/mo) is the default, and as of #6982 that is a SIZING decision (ADR-068 D-SIZE), no longer only a purchase of orderability: the entire cax line was orderable in 0 of 3 EU datacenters at all recorded probes — as were cx23 and cx33 on 2026-07-27 — so cpx22 is the only sensible orderable option, which is stronger than #6570's framing. SIZING, stated honestly: a bare-repo git store is neither CPU- nor RAM-bound IN STEADY STATE, but that is an ENFORCED INVARIANT rather than an inherent property. Git's defaults make it BURST-bound — receive.autogc is default-ON so every push can trigger a server-side gc/repack, pack.windowMemory is unlimited on a 4 GB box with no swap, and gc.autoDetach hides the resulting OOM from the pushing client. #6982's git config set (receive.autogc=false, gc.auto=0, gc.autoDetach=false, bounded pack.*) plus the resource-capped git-data-gc.timer remove that regime; the claim holds only while they do. NOT downsized to cpx12 (−$103.68/yr): one vCPU serialises maintenance against git-receive-pack, and the correction path is git-data-host-replace — a DESTROY-then-create of the host holding every connected user's source code, which is what actually carries the decision. No pre-birth measurement is possible; this is sized for the burst with the burst explicitly bounded. Verify current Hetzner pricing before budget decisions — recorded via ops-advisor."
  type        = string
  default     = "cpx22"

  # #6570: arch is DERIVED from this prefix (local.git_data_arch), so an unrecognized
  # prefix has no inferable arch and would silently select the amd64 download on an ARM
  # host. This guard only rejects a typo; it deliberately does NOT encode which types are
  # ORDERABLE today (that rots — stock-preflight-gate.sh re-probes the live Hetzner
  # catalog at dispatch, and data.hcloud_server_type.git_data catches a phantom type at
  # plan). Mirrors var.inngest_server_type's validation.
  validation {
    condition     = can(regex("^(cax|cpx|cx|ccx)", var.git_data_server_type))
    error_message = "git_data_server_type must be a recognized Hetzner type (cax*=arm64, or cpx*/cx*/ccx*=amd64); arch is derived from the prefix."
  }
}

# --- #6122 (ADR-096) — the self-hosted zot registry host ---
variable "registry_server_type" {
  description = "Hetzner server type for the zot registry host. HOST ARCH IS DERIVED FROM THIS (zot-registry.tf local.registry_arch): `cax*` (Ampere) → arm64, anything else (`cx*`/`cpx*`/`ccx*`) → amd64. A store-and-serve registry never RUNS the amd64 platform images it holds, so arch is functionally neutral — but the derivation is NOT: it selects local.zot_image between two DISTINCT OCI repositories, so an arch flip darks the sole pull path (ADR-169). Recorded via ops-advisor. HISTORY: #6288 attempted cx23→cx32 (8 GB) for OOM headroom, but **cx32 does not exist in the Hetzner catalog** (the plan's ~€6.80 figure was for a phantom type) → the registry-host-replace apply DESTROYED the old nbg1 host then failed `server type cx32 not found`. #6288 migrated the registry nbg1→**hel1** and bumped cx23→cx33 for OOM headroom; #6497/#6463 (2026-07-16) reverted to **cx23** (4 GB, ~€5.49/mo) after live telemetry showed the 8 GB was never needed (37 MB steady) and the OOM diagnosis was never confirmed. REPINNED cx23 → **cpx22** 2026-08-06 (#7309) for RECREATE SURVIVABILITY, not sizing or price — see the block comment below; cpx22 matches cx23 exactly on cores and RAM (2c/4g) and doubles local disk (40→80 GB), so nothing derived from this var moves. hel1 is where the rest of the fleet lives. cpx22 is amd64 (does NOT start with `cax`) → local.registry_arch unchanged. The zot store is a disposable GHCR MIRROR on a separate volume — the fresh host re-fills on the next CI dual-push. The window is NOT non-release-blocking: #7071 retracted the host->GHCR fallback (read PAT revoked 401, minter disabled 403 DENIED), so nothing pulls from GHCR while the store is empty — already-running containers keep serving and any restart cannot pull. THE CAP FOLLOWS THIS VAR — do not assume 7168m: zot's ADR-062 cgroup cap is DERIVED as `memory × 1024 − 1024` (zot-registry.tf local.registry_memory_cap_mb, read from the live Hetzner catalog), so it is 7168m on an 8 GB type and 3072m on any 4 GB type. It was formerly a hardcoded 7168m literal with no edge to this variable, which meant changing this var to a 4 GB type left a cap that can never bind on 4096m of RAM — silently the UNCAPPED condition that caused #6288. That is fixed; the host also self-reports zot_memory_capped + zot_memory_cap_mb so a gate can no longer assume the cap either."
  type        = string
  # cpx22 (x86/AMD, 4 GB, 2 vCPU, ~€19.49/mo net, hel1) — SAME SHAPE as the cx23 it replaces, so
  # this is a change of RECREATE SURVIVABILITY, not of sizing. The right-SIZING decision below
  # (4 GB, not 8) is #6497 / #6463's and is unchanged. The DERIVED cgroup cap (zot-registry.tf
  # local.registry_memory_cap_mb) is 3072m on both. amd64 on both (neither starts with `cax`) →
  # local.registry_arch, local.zot_image and the Doppler CLI build are all unchanged. The zot store
  # is on a SEPARATE 60 GB volume, so the host's local disk (OS + docker + the ~100 MB zot image)
  # is irrelevant to store capacity either way.
  #
  # WHY 4 GB, not the prior 8 GB (cx33): the 8 GB floor was never evidence-backed. #6288 bumped
  # cx23→cx33 for "OOM headroom", but that diagnosis was never confirmed. ADR-062:47 — "no safe
  # a-priori cap exists without a live measurement"; :68 — the cap is "a STARTING value, not a
  # measured peak". The retroactive check that would have settled it
  # (2026-07-09-fix-zot-restart-loop-oom-telemetry-plan.md:238) never ran: the cx32 apply destroyed
  # the host before it booted with the reporter. The #6288 remediation was also confounded — it
  # changed RAM (4→8 GB) AND the store (~35 GB → fresh/empty) together, so zot_restarts=0 was
  # measured on a host whose boot scan had nothing to scan. Live telemetry since: zot_anon_mb is
  # 37 MB steady (peak 47 over 3 days / 4 boots), and it moved only 35→47 MB while the store grew
  # ~12 GB — ~1 MB/GB, consistent with zot's dedupe being INLINE over an on-disk BoltDB cache, not
  # an in-memory blob index. Projected at the current ~9.4 GB store: ~50 MB, ~1.6 % of the 3072m cap.
  #
  # RESIDUAL RISK, stated honestly: still UNMEASURED is RSS during a boot scan of a LARGE store
  # (every sampled boot so far scanned a near-empty one). The next registry recreate is that
  # measurement, whenever it happens; the repin below does not change what is measured, only
  # whether the create can be counted on to succeed.
  # It is bounded and reversible: on a 4 GB host the 3072m cap now BINDS (it was a hardcoded 7168m
  # with no edge to this var until #6508 — on 4 GB that could never bind, which is #6288's real
  # uncapped condition; that is fixed). So a wrong call yields a CONTAINED container-OOM
  # (zot_memory_capped=true, zot_oom_kills>0 — both self-reported and gated) with NO GHCR fallback
  # behind it (#7071 revoked the host->GHCR read path),
  # NOT #6288's host-OOM restart-loop. Revert path if 4 GB proves wrong: re-probe first —
  # the 8 GB options are cx33 (~€8.49/mo net) and cpx32 (~€35.49/mo net). DO NOT read either
  # one's availability out of this comment — re-probe hel1-dc2 and choose then. The decision
  # and its cost are recorded in the ADR-096 amendment (2026-08-06, #7309), not here. Then
  # re-dispatch. #6288's exact failure mode (uncapped zot on a 4 GB host)
  # is now structurally impossible.
  #
  # WHY cpx22 AND NOT cx23 (#7309, 2026-08-06) — READ THE MEASUREMENT, NOT THE HEADLINE.
  #
  # It is NOT that cx23 cannot be ordered. Probed live 2026-08-06 from `.server_types.available`,
  # cx23 (id 114) is AVAILABLE in hel1-dc2. Any statement that cx23 is unorderable in hel1 —
  # including #7309's own title — is false as of that probe, and this comment does not repeat it.
  #
  # What is true is that its availability in hel1 has changed direction TWICE across twelve days,
  # once inside twenty-four hours. THE SERIES AND ITS SOURCES ARE SINGLE-SOURCED at
  # zot-registry.tf › hcloud_server.registry, anchor "STOCK REALITY" — that copy is strictly
  # richer (four types, per-DC) and restating it here is how the two drifted inside one PR.
  #
  # The consequence, which is the part that belongs on this variable: a registry_server_type
  # change is a host REPLACE. `user_data` is ForceNew and hcloud_server.registry deliberately
  # carries no `lifecycle.ignore_changes`, so the apply DESTROYS the host and then creates one,
  # with no capacity reservation in front of the create. A failed create is not recoverable by
  # rollback — the revert is a SECOND create against the same supply, with the sole pull path
  # already dark (ADR-169). cpx22 was ✓ at every recorded probe; that is what it buys.
  #
  # PRICE: cpx22 ~€19.49/mo net against cx23's ~€5.49 — +€14.00/mo, +€168/yr, 3.55× on this host.
  # Operator accepted that cost explicitly before this change was authorized. Recorded in
  # knowledge-base/operations/expenses.md as declared-vs-billing: billing does not move until the
  # host-replace, and this change schedules none.
  #
  # Read `.server_types.available`, never `.supported`, and never the `hcloud` CLI's location
  # column — both report the SUPPORTED set, which resolves a type you cannot buy
  # (tests/scripts/lib/stock-preflight-gate.sh, head, is the writeup of record). #6508's
  # plan-time guard shares that blind spot: `data.hcloud_server_type.registry` is a catalog
  # lookup. It catches a NONEXISTENT type (#6288's cx32) before anything is destroyed, and
  # nothing about stock.
  #
  # STILL UNORDERABLE, and this survives the repin: the entire `cax` ARM line (cax11 id 45 probed
  # NOT available 2026-08-06). Do not treat cax11 as a live option anywhere in this tree.
  #
  # registry_location stays hel1. This change edits a default only; it schedules no apply.
  default = "cpx22"

  # PREFIX VALIDATION — ADR-068 D5, back-filled 2026-08-06 (#7309). This was the ONLY one of the
  # four host-type vars in this root without it (git_data, inngest and grok_dogfood all carry it),
  # which is a straight inversion of stated risk: zot-registry.tf's own comment says a wrong arch
  # derivation "DARKS THE SOLE PULL PATH". git-data borrowed its derivation FROM this host and was
  # then hardened with guards this host never received. A typo'd or unrecognised prefix silently
  # derives amd64 here (the ternary's else-branch), which is a wrong-arch boot, not a plan error.
  validation {
    condition     = can(regex("^(cax|cpx|cx|ccx)", var.registry_server_type))
    error_message = "registry_server_type must be a recognized Hetzner type (cax*=arm64, or cpx*/cx*/ccx*=amd64); local.registry_arch is derived from the prefix and selects between two DISTINCT zot OCI repositories."
  }
}

variable "registry_volume_size" {
  description = "Size of the zot storage block volume in GB (Hetzner minimum is 10 GB), mounted at /var/lib/zot. Holds the OCI blobs for both platform images + backfilled release tags + cosign .sig referrers — never tmpfs (reboot-durable; a wiped registry breaks cold-boot pulls). The web-platform image is ~1.5-2 GB/version and dedupe shares little across versions, so 10 GB filled at ~3 retained versions (#6122). GROWN 30→60 GB (#6247, 2026-07-09): the PRIOR storage.retention keep-set (10 v* + 10 commit-sha + latest + UNBOUNDED sigs, per repo × 2 repos) legitimately exceeded 30 GB — SOLEUR_ZOT_DISK showed resize_ok=true + pcent=100 on a fully-grown 30 GB fs (a genuine capacity limit, NOT a resize regression), so #6246's gc/retention tightening could not reclaim below the KEEP set. Even the tightened set (now 5 v* + 5 commit-sha + latest + bounded sigs) wants durable margin, so 60 GB gives headroom above it. A bump resizes the volume in place (data survives); cloud-init-registry.yml resize2fs grows the fs on the next immutable redeploy."
  type        = number
  default     = 60
}

# --- Epic #5274 Phase 3, Sub-PR 3.D (ADR-068) — LUKS-at-rest cutover volume ---
variable "git_data_luks_volume_size" {
  description = "Size of the FRESH LUKS-at-rest git-data volume in GB (Hetzner minimum 10 GB). The cutover target (git-data-luks.tf; the LUKS cutover target, #8211). >= 10 GB (the retired plaintext volume it replaced was 10 GB) so the repo tree rsyncs onto it without ENOSPC. Guest-side LUKS: this is a plain hcloud_volume; cryptsetup runs in the guest."
  type        = number
  default     = 10
}

# --- #6178 (ADR-100) — the dedicated single-host Inngest singleton scheduler ---
variable "inngest_server_type" {
  description = "Hetzner server type for the dedicated Inngest host. Arch is DERIVED from this value (local.inngest_arch): cax* (Ampere) → arm64, cpx*/cx*/ccx* → amd64 — mirroring var.registry_server_type. Inngest is a SINGLETON control-plane SCHEDULER (not throughput-bound), so a small 2 vCPU / 4 GB box is ample. Provisions on whichever arch has Hetzner stock: cax11 (arm64, ~€5.99/mo) is cheapest; cpx22 (amd64, ~€19.49/mo) is the current default because cax* was EU-wide out of stock at Phase-2 provision time (#6178). Verify current Hetzner pricing before budget decisions — recorded via ops-advisor."
  type        = string
  default     = "cpx22"

  # #6178: the cloud-init now DERIVES arch from this type (local.inngest_arch) and selects the
  # matching inngest-CLI / Vector / Doppler-CLI download + checksum off it, so BOTH arm64 (cax*)
  # and amd64 (cpx*/cx*/ccx*) boot correctly — mirrors the zot-registry.tf dual-arch host. This
  # guard only rejects an unrecognized prefix (a typo) whose arch cannot be inferred.
  validation {
    condition     = can(regex("^(cax|cpx|cx|ccx)", var.inngest_server_type))
    error_message = "inngest_server_type must be a recognized Hetzner type (cax*=arm64, or cpx*/cx*/ccx*=amd64); arch is derived from the prefix."
  }
}

variable "inngest_redis_volume_size" {
  description = "Size of the dedicated Inngest host's Redis block volume in GB (Hetzner minimum is 10 GB), mounted at /mnt/data. Holds the queue/run-state AOF — never tmpfs (reboot-durable; a wiped AOF loses in-flight step.sleep/queued jobs). 10 GB is ample for the modest queue/run-state."
  type        = number
  default     = 10
}

variable "kb_drift_operator_founder_id" {
  description = "Operator founder Supabase users.id UUID — KB-drift ingest rows are attributed to this user. Sourced from Doppler prd_terraform (TF_VAR_kb_drift_operator_founder_id). No default: fail closed rather than mint a placeholder identity."
  type        = string
  sensitive   = true
}

variable "cf_api_token_zone_settings" {
  description = "Cloudflare API token narrowed to Zone Settings:Edit on soleur.ai (HSTS / security_header, always_use_https, min_tls_version, tls_1_3, zero_rtt)"
  type        = string
  sensitive   = true
}

variable "cf_api_token_rulesets" {
  description = "Cloudflare API token narrowed to Cache Rules:Edit + Zone WAF:Edit + Single Redirect Rules:Edit + Transform Rules:Edit + Config Rules:Edit on soleur.ai, PLUS (post-#5092 widen) account-level Account Rulesets:Edit + Account Filter Lists:Edit for Bulk Redirects (cloudflare_ruleset/cloudflare_list resources across http_request_cache_settings, http_request_firewall_custom, http_request_dynamic_redirect, http_response_headers_transform, http_config_settings, and account http_request_redirect phases; see cache.tf, bot-allowlist.tf, seo-rulesets.tf, seo-bulk-redirects.tf, and seo-config-rules.tf). THIS DESCRIPTION IS THE SCOPE LEDGER — a new ruleset phase needs a matching permission here AND on the live token, or the apply 403s. Config Rules:Edit was APPENDED 2026-07-20 (#6755) and is live: the http_config_settings entrypoint probe went 403 -> 200 and the three retained-scope controls (dynamic_redirect, cache_settings, account rulesets) stayed 200, so nothing was replaced. The Cloudflare UI spells that permission `Config Rules`, NOT `Configuration Rules`. Verify any re-scope by live probe, never by the permission label — see ADR-130 for the four-probe set and for the widen-vs-mint decision test."
  type        = string
  sensitive   = true
}

variable "cf_api_token_bot_management" {
  description = "Cloudflare API token narrowed to Bot Management:Edit on soleur.ai (cloudflare_bot_management resource; see bot-management.tf)"
  type        = string
  sensitive   = true
}

# No default: Terraform resolves all root vars before -target pruning, so a job that plans this
# root with neither the real value nor the stand-in fails the WHOLE apply. The infra-credentials
# loader reads CF_API_TOKEN_R2 from Doppler soleur-r2-account-tokens/prd, with the read token
# DOPPLER_TOKEN_R2_ACCOUNT_TOKENS (#13623-B); only jobs that set `r2-account-tokens: true` receive
# the real value, and every other loader job gets an inert stand-in (#13199 P3). Until R2-O4 a
# broad copy also sits in soleur-infra-privileged/prd; the loader never exports it. Scope:
# Workers R2 Storage:Edit only (no API Tokens:Edit — no cloudflare_api_token resource is minted;
# the S3 creds are a separately-minted R2 API Token written to prd_workspaces_luks). See
# workspaces-luks-header.tf.
variable "cf_api_token_r2" {
  description = "Cloudflare API token narrowed to Workers R2 Storage:Edit (cloudflare_r2_bucket.workspaces_luks_header; see workspaces-luks-header.tf and main.tf provider alias cloudflare.r2) — #6649/#6604. Tier B: Doppler soleur-r2-account-tokens/prd CF_API_TOKEN_R2 (#13623)."
  type        = string
  sensitive   = true
}

# SCOPE LEDGER (#13199 P2) — read this before rotating, widening, or reusing this token.
#
# PERMISSION: one policy, Workers R2 Storage Write on the Soleur account 66d4f93f… only. In
#   practice that is read, write and delete on EVERY R2 bucket and object of that account: a
#   Cloudflare token carrying an R2 permission can be turned into S3 credentials, so it is not
#   bucket-scoped. After each group's cutover that reach covers the privileged state and the
#   LUKS header escrow. Narrowing to bucket-scoped credentials remains open: the P3 withhold
#   narrowed which jobs receive the token, not what the token can do.
# DELIVERY: like CF_API_TOKEN_R2, the real value reaches only the three jobs that set
#   `r2-account-tokens: true` on the Tier-B loader (.github/actions/infra-credentials):
#   apply-web-platform-infra.yml::apply, apply-deploy-pipeline-fix.yml::apply, and the
#   apps/web-platform/infra leg of scheduled-terraform-drift.yml::drift-check. Every other loader
#   job gets an inert stand-in, and the PR plan gets a placeholder. Census row G8a pins that set.
#   Since #13623-B the loader reads it from Doppler soleur-r2-account-tokens/prd, with the read
#   token DOPPLER_TOKEN_R2_ACCOUNT_TOKENS that only those three jobs name (census row G8e).
# OWNER / EXPIRY: user-owned; expires 2027-03-02. The expiry is watched by
#   scripts/followthroughs/r2-soleur-token-expiry-13505.sh (scheduled-followthrough-sweeper.yml);
#   the drift scanner does not cover it (it reads project soleur unless DOPPLER_PROJECT overrides
#   it, and no workflow points it at soleur-infra-privileged), tracked in #13505. After the token expires,
#   every default push-apply plan refreshes these three buckets and fails. That blocks auto-apply
#   of every infra merge, the manual-rerun recovery and the scheduled drift plan (host replace and
#   birth dispatches exclude these addresses from -target and keep working).
# REACH: delivered to three jobs via census G8e; every other reader (and every other route) is
#   stated once, in ADR-241's amendment "2026-12-08 (#13623-B, #13626)".
# ONE VALUE, TWO NAMES: Doppler soleur-r2-account-tokens/prd CF_API_TOKEN_R2_SOLEUR ->
#   TF_VAR_cf_api_token_r2_soleur.
# NO DEFAULT (hr-tf-variable-no-operator-mint-default): Terraform resolves every root variable
#   before -target pruning, so a missing value fails the whole merge-triggered apply. Minted
#   into Tier B on 2026-12-02 (#13199 comment 7358108628), before this merges (ADR-065).
variable "cf_api_token_r2_soleur" {
  description = "Cloudflare API token for R2 on the Soleur account only (provider alias cloudflare.r2_soleur; r2-soleur-account.tf) — #13199 P2. Tier B: Doppler soleur-r2-account-tokens/prd CF_API_TOKEN_R2_SOLEUR (#13623). No default (hr-tf-variable-no-operator-mint-default)."
  type        = string
  sensitive   = true

  validation {
    condition     = can(regex("^[A-Za-z0-9_-]{40,}$", var.cf_api_token_r2_soleur))
    error_message = "cf_api_token_r2_soleur must be 40 or more characters from [A-Za-z0-9_-]. Its value comes from Doppler soleur-r2-account-tokens/prd CF_API_TOKEN_R2_SOLEUR (#13199, #13623)."
  }
}

# SCOPE LEDGER — read this before rotating, widening, or reusing this token.
#
# PERMISSION: Account -> Cloudflare Pages -> Edit, and nothing else. No zone permission of
#   any kind. Verified at first use by the probe in the ADR-194 plan's Phase 0: the token
#   must return 200 on GET /accounts/<id>/pages/projects and 403 on
#   GET /zones/<id>/rulesets. A 200 on the second means it was minted too broadly and must
#   be re-minted narrower.
# EXPIRY: none, deliberately. event-cf-token-expiry-check covers CF_API_TOKEN only, so a
#   token minted with an expiry and no monitor is a ~90-day time bomb that would red every
#   docs deploy with no advance warning.
# WHY A NEW TOKEN RATHER THAN WIDENING AN EXISTING ONE: ADR-130's decision test. Pages is
#   reached at /accounts/<id>/pages/projects, a different resource class from the zone
#   rulesets cf_api_token_rulesets serves; folding Pages:Edit into that token would attach
#   a site-content replacement primitive to a credential five .tf files and the pre-apply
#   entrypoint gate already consume. The zone->account escalation is stated explicitly per
#   ADR-130's #5092 note: this token is account-scoped because Pages is an account-level
#   product.
# ONE VALUE, FOUR NAMES: Doppler CF_API_TOKEN_PAGES -> TF_VAR_cf_api_token_pages ->
#   GitHub Actions CLOUDFLARE_API_TOKEN_PAGES -> workflow env CLOUDFLARE_API_TOKEN. Only
#   the last is forced (wrangler reads that exact name); the divergence is noted at both
#   sites so a future reader does not mistake it for drift.
# THREE STORAGE LOCATIONS, ONE ROTATION: Doppler prd_terraform, terraform.tfstate on R2,
#   and GitHub Actions secrets. Rotating means replacing the Doppler value and re-applying
#   this root; see the rotation-policy comment in cf-pages.tf.
# CONSUMERS (all present as of PR3): main.tf provider alias cloudflare.pages; cf-pages.tf
#   (cloudflare_pages_project.docs, cloudflare_pages_domain.apex, cloudflare_pages_domain.www,
#   github_actions_secret.cloudflare_api_token_pages); and .github/workflows/deploy-docs.yml,
#   which reads CLOUDFLARE_API_TOKEN_PAGES in the wrangler publish step.
# This block used to carry a NOT-YET-PRESENT list naming deploy-docs.yml and the two
#   pages_domain resources, against a sequence it called "PR1 of four". Both consumers have
#   since landed and the sequence is five PRs, so the block became false in the OPPOSITE
#   direction from the one it warned about — understating the blast radius rather than
#   overstating it. Nothing catches this: no test reads a variable description. Prefer
#   naming the EVENT ("the apex cutover") over a PR ordinal, which is why
#   principles-register.md's AP-019 note survived two resequencings unscathed.
# FORK-PR EXPOSURE: none. deploy-docs.yml has no pull_request trigger (verified 2026-08-20
#   — zero occurrences in the file), so the secret is never exposed to a fork build.
# NO DEFAULT (hr-tf-variable-no-operator-mint-default). Terraform resolves every root
#   variable BEFORE -target pruning, so leaving this unprovisioned fails the whole
#   merge-triggered apply on this root, not merely the Pages resources.
variable "cf_api_token_pages" {
  description = "Cloudflare API token narrowed to Account -> Cloudflare Pages:Edit for the soleur-docs Pages project (ADR-194, #7640). Account-scoped with no zone permission; minted with no expiry. Value from Doppler prd_terraform via TF_VAR_cf_api_token_pages, republished to GitHub Actions as CLOUDFLARE_API_TOKEN_PAGES by cf-pages.tf. Full scope ledger in the comment block above this declaration. No default (hr-tf-variable-no-operator-mint-default)."
  type        = string
  sensitive   = true
}

# No default: an unprovisioned no-default var fails the WHOLE merge-triggered apply
# (Terraform resolves all root vars before -target pruning), so CF_API_TOKEN_DNS_EDIT MUST
# be present in Doppler prd_terraform BEFORE this merges (ADR-065 sequencing — it already is).
# Operator-minted, NOT a cloudflare_api_token resource: var.cf_api_token lacks "User API
# Tokens: Edit" so a mint 403s (CF error 9109). See cf-cert-reissue-token.tf header.
variable "cf_api_token_dns_edit" {
  description = "Cloudflare API token narrowed to Zone.DNS:Edit on soleur.ai ONLY — read by the cron-gh-pages-cert-reissue runtime as CF_API_TOKEN_DNS_EDIT to flip apex+www proxied for GH Pages cert validation (#6657). Operator-minted in the CF dashboard (named 'Edit zone DNS'); value from Doppler prd_terraform via TF_VAR_cf_api_token_dns_edit, republished to prd by doppler_secret.cf_api_token_dns_edit. No default (hr-tf-variable-no-operator-mint-default)."
  type        = string
  sensitive   = true
}

# The OLD ids are refused (#12931, ADR-329). The soleur.ai registration moved to the
# Soleur account on 2026-11-18 and the old zone is in Cloudflare's "moved" state: any plan
# against it would try to write a zone that no longer serves. The shape check comes first
# (32 lowercase hex): a padded or upper-case paste is refused as malformed instead of reaching
# the provider, and the old-id comparison then needs no lower().
variable "cf_zone_id" {
  description = "Cloudflare zone ID for soleur.ai (the Soleur-account zone since #12931)"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_zone_id))
    error_message = "cf_zone_id must be a 32-character lowercase hex Cloudflare zone id (no padding, no upper case)."
  }

  validation {
    condition     = var.cf_zone_id != "5af02a2f394e9ba6e0ea23c381a26b67"
    error_message = "cf_zone_id is the OLD soleur.ai zone (moved 2026-11-18). Set Doppler prd_terraform CF_ZONE_ID to the Soleur-account zone; see #12931 and knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md."
  }
}

variable "app_domain" {
  description = "Domain name for the web platform"
  type        = string
  default     = "app.soleur.ai"
}

variable "cf_account_id" {
  description = "Cloudflare account that homes every zone-bound resource (DNS, rulesets, lists, Pages, tunnel, Access, notifications) - the Soleur account since #12931 - and, since #13199 P2, the three target R2 buckets in r2-soleur-account.tf (provider cloudflare.r2_soleur). Every Terraform state backend reads the Soleur host since #13199 P4 (literal endpoints). The remaining live R2 consumers stay on the legacy account until their cutover: the LUKS header escrow and the legacy privileged-state bucket through cf_r2_account_id (until P5/P7), and the apps/cla-evidence root's evidence bucket (its own variables, until P6)."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_account_id))
    error_message = "cf_account_id must be a 32-character lowercase hex Cloudflare account id (no padding, no upper case)."
  }

  validation {
    condition     = var.cf_account_id != "4d5ba6f096b2686fbdd404167dd4e125"
    error_message = "cf_account_id is the LEGACY account, which now homes only R2. Set Doppler prd_terraform CF_ACCOUNT_ID to the Soleur account and keep the legacy id in CF_R2_ACCOUNT_ID; see #12931 and knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md."
  }
}

# Since #13199 P4 (2026-12-14) this variable pins only the LUKS header escrow (until P5), the legacy
# privileged-state bucket resource (forgotten at P7) and cla-evidence (until P6): both Terraform state
# groups moved to the Soleur host (literal backend endpoints, not this variable). The #13199 P2 target
# buckets are on the Soleur account (r2-soleur-account.tf, var.cf_account_id), not on this variable.
# No default (ADR-065 sequencing): Doppler prd_terraform CF_R2_ACCOUNT_ID must exist before
# this lands, or every plan of this root fails at variable resolution.
# PINNED to the legacy account (CTO ruling D8): this id also builds the LUKS header escrow
# endpoint (workspaces-luks-header*.tf), so a copy-paste of the Soleur account id here would
# re-point header escrow at an account with no such bucket. Moving R2 is a reviewed PR that
# edits this literal.
variable "cf_r2_account_id" {
  description = "Cloudflare account that homes R2 (legacy account, ADR-329). Value from Doppler prd_terraform CF_R2_ACCOUNT_ID."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cf_r2_account_id))
    error_message = "cf_r2_account_id must be a 32-character lowercase hex Cloudflare account id."
  }

  validation {
    condition     = lower(var.cf_r2_account_id) == "4d5ba6f096b2686fbdd404167dd4e125"
    error_message = "cf_r2_account_id must be the legacy account 4d5ba6f096b2686fbdd404167dd4e125, where R2 stays (ADR-329). Set Doppler prd_terraform CF_R2_ACCOUNT_ID to it; see #12931."
  }
}

# Plan-tier gates (#12931). The new zone runs on the Free plan; that and the other plan-tier choices
# are operator money decisions recorded in
# knowledge-base/project/specs/archive/20261120-013510-feat-one-shot-12931-cf-account-migration/decision-challenges.md.
# Load Balancing was bought on 2026-11-29 (#12983, ADR-329 addendum), so its gate below is on.
#
# STILL LOCKED OFF (CTO ruling D9): cf_zone_plan_pro and cf_zone_dnssec_enabled. Every root job runs `doppler run --name-transformer tf-var`, so a
# stray Doppler key (CF_LOAD_BALANCING_ENABLED=true, ...) would otherwise override the committed
# default on the next routine apply with no reviewed change. Those two each carry a validation that
# refuses `true`: turning one on is a reviewed PR that deletes its validation. The Load Balancing gate
# carries none (CTO F4, #12983): no unattended path applies an LB address, so an override that planned
# it away would be refused at the dispatch graders. Never revert it to false while an LB address is in
# state: every cf-lb-overlay.yml arm, drain included, refuses while it is off.
variable "cf_load_balancing_enabled" {
  description = "Create the app.soleur.ai load balancer, pool, monitor and health notification (cloudflare-lb.tf). Needs a Load Balancing subscription on cf_account_id (bought 2026-11-29, 2 endpoints, #12983). Applied only by cf-lb-overlay.yml dispatches; until ga-overlay has run, app.soleur.ai serves from the proxied A record."
  type        = bool
  default     = true
}

variable "cf_zone_plan_pro" {
  description = "The soleur.ai zone is on the Pro plan. Gates the Pro-only Super Bot Fight Mode fields in bot-management.tf. False since #12931 (new zone on Free)."
  type        = bool
  default     = false

  validation {
    condition     = var.cf_zone_plan_pro == false
    error_message = "cf_zone_plan_pro is locked off (#12931: the zone is on the Free plan). Turning it on is a reviewed PR that deletes this validation; a Doppler TF_VAR cannot."
  }
}

variable "cf_zone_dnssec_enabled" {
  description = "Manage DNSSEC on soleur.ai (dns.tf). Off during the #12931 cutover: enabling it mid-migration adds a whole-domain failure mode. Re-enable tracked in #12982."
  type        = bool
  default     = false

  validation {
    condition     = var.cf_zone_dnssec_enabled == false
    error_message = "cf_zone_dnssec_enabled is locked off (#12931, re-enable tracked in #12982). Turning it on is a reviewed PR that deletes this validation; a Doppler TF_VAR cannot."
  }
}

variable "webhook_deploy_secret" {
  description = "HMAC shared secret for webhook deploy authentication"
  type        = string
  sensitive   = true
}

variable "webhook_deploy_secret_next" {
  description = "Optional next HMAC shared secret accepted during webhook deploy credential rotation; empty outside rotation"
  type        = string
  sensitive   = true
  default     = ""
  # No validation block: variable validation echoes the value even when sensitive
  # (see server.tf's doppler_token_shape_ok note). Empty means single-secret mode;
  # non-empty values are shape-gated in server.tf to 32..128 shell-safe characters.
  # No workflow binding is needed: infra-credentials downloads the whole Tier-B
  # project and exports every name in both plain and TF_VAR_ form.
}

variable "cf_access_client_id" {
  description = "CF Access service-token client ID for the deploy webhook endpoint"
  type        = string
  sensitive   = true
}

# #4829 — CI-context private key for the infra_config_handler_bootstrap SSH
# bridge. NULL in the operator-local apply path (which uses agent = true against
# the operator's own ssh-agent); set to Doppler prd_terraform/DEPLOY_SSH_PRIVATE_KEY
# (produced by ci-ssh-key.tf) and passed as TF_VAR_ci_ssh_private_key when the
# bridge is applied from the GitHub Actions runner over the Cloudflare Tunnel.
# No operator mint: the value is the terraform-generated tls_private_key.ci_ssh
# (hr-tf-variable-no-operator-mint-default).
variable "ci_ssh_private_key" {
  description = "CI-context SSH private key for the infra-config handler bootstrap bridge (Doppler DEPLOY_SSH_PRIVATE_KEY). Null in operator-local applies (agent-based); set only in CI."
  type        = string
  default     = null
  sensitive   = true
}

# (#7226, ADR-237) The Terraform CLI version running the apply, mirrored from each workflow's
# TERRAFORM_VERSION (parity-pinned by terraform-target-parity.test.ts) and passed as
# TF_VAR_terraform_version. Its only consumer is terraform_data.web_1_host_key_probe's trigger:
# a Terraform bump can change the Go SSH client's host-key algorithm preference, so it must
# re-prove web-1's pin. An operator-local apply must export the same value, or it re-triggers
# the probe (the default is empty).
variable "terraform_version" {
  description = "Terraform CLI version of the applying workflow (re-triggers web_1_host_key_probe on a bump). Empty locally."
  type        = string
  default     = ""
}

# web-2's serving weight in the GA LB pool (cloudflare-lb.tf, ADR-068 §(c)). DEFAULT 0 = drained, by the
# rule "the Terraform default follows live" (ADR-068 addendum 2026-11-29, #12983): the pool on the Soleur
# account is created drained, so a plan that does not name this variable (scheduled drift plan, laptop
# plan, pool re-create) holds web-2 at weight 0 and cannot put it in service. Both dispatch feeders still
# pass an explicit value: `ga-overlay` and `ga-pool-update mode=drain` pass `-var=web2_lb_weight=0`, and
# the gated 0-to-1 act is `ga-pool-update mode=serve` (1 solely there, after its fail-closed §(c)
# gate-chain step passed). lb-weight-gate.test.sh C.4 pins the feeder census, the ordering and the default.
# A serve ENDS with a PR that sets this default to 1. Until that PR lands, the drift plan proposes 1 -> 0,
# which fails safe (it drains). After it lands, a drain is durable only once the default is back to 0, and
# an untargeted apply that CREATES or REPLACES hcloud_server.web["web-2"] (or the pool) must pass
# `-var=web2_lb_weight=0`: at default 1 an empty replacement host would enter the pool serving.
# Never set this in Doppler / tfvars: a TF_VAR_ route would bypass the gate chain. Only 0 and 1 are
# admitted.
variable "web2_lb_weight" {
  description = "web-2 origin weight in the GA LB pool (0 = drained, 1 = serving). Default 0 = drained, the shape a fresh create lands (#12983); serving is cf-lb-overlay ga-pool-update mode=serve only, and ends with a PR that sets this default to 1. Do not set via Doppler or tfvars."
  type        = number
  default     = 0

  validation {
    condition     = var.web2_lb_weight == 0 || var.web2_lb_weight == 1
    error_message = "web2_lb_weight must be 0 (drained) or 1 (serving)."
  }
}

variable "cf_access_client_secret" {
  description = "CF Access service-token client secret for the deploy webhook endpoint"
  type        = string
  sensitive   = true
}

variable "app_domain_base" {
  description = "Base domain for the application (e.g., soleur.ai)"
  type        = string
  default     = "soleur.ai"
}

variable "doppler_token" {
  description = "Doppler service token for production secrets injection"
  type        = string
  sensitive   = true

  # #7095 — THE SHAPE GATE DELIBERATELY DOES NOT LIVE HERE. It is a
  # lifecycle { precondition } on terraform_data.deploy_pipeline_fix (server.tf).
  #
  # A `validation` block on a variable ECHOES THE OFFENDING VALUE into the diagnostic even when
  # the variable is `sensitive = true`. Measured on this repo's pinned Terraform, in a public
  # Actions log: `var.doppler_token is "dummy"`. The gate fires exactly when the token is
  # malformed — and a malformed token is still a LIVE credential (a rotated value with a trailing
  # newline, a dp.ct. personal token pasted under incident pressure). Both apply workflows run
  # `terraform plan` under `doppler run --name-transformer tf-var`, which does not ::add-mask::
  # the value, so the credential would be printed unmasked. A guard that discloses the secret it
  # guards is worse than no guard.
  #
  # A `precondition` emits ONLY its error_message, never the value, and still fails at plan time —
  # so the never-attempt property that made this worth having is preserved.
}

# #8609 / ADR-241 D10 — the web host's read token for the isolated `soleur-github-app` project
# (github-app-runtime-project.tf). Rendered as one conditional line into soleur-doppler-token.tmpl.
# autonomy-considered: operator-mint (ADR-241 D3: this root's state is Tier-A readable, so a
# doppler_service_token minted here would be branch-readable; the operator mints it into Tier-B
# `soleur-infra-privileged` instead, runbook step R2). Supplied as a real value ONLY to jobs that
# opt in through the infra-credentials loader's `github-app-runtime-token` input; every other job
# gets "". Default "" keeps every plan working before R2 and renders the credential file
# byte-identical to its pre-#8609 content. NO `validation` block, for the reason on
# `variable "doppler_token"` above: the shape gate is local.github_app_token_shape_ok (server.tf).
variable "github_app_runtime_doppler_token" {
  description = "Read-only Doppler service token for soleur-github-app/prd (#8609). Tier B, operator-minted; empty until runbook step R2."
  type        = string
  sensitive   = true
  default     = ""
}

# #8609 — NOT a secret: "is this the job that delivers the token above?". The infra-credentials
# loader exports TF_VAR_github_app_runtime_token_delivered in EVERY job, "true" only where the job
# opted in (github-app-runtime-token: true), so a prd_terraform plant cannot win under
# --preserve-env. It gates ONE thing: local.github_app_token_shape_ok requires a non-empty token
# only when this is true and local.github_app_key_isolated is true. Census row G6o keeps it out of
# every plan-visible attribute (it differs between contexts by design).
variable "github_app_runtime_token_delivered" {
  description = "True only in the jobs that deliver github_app_runtime_doppler_token to a web host (infra-credentials loader opt-in, #8609). Not a secret."
  type        = bool
  default     = false
}

variable "sentry_dsn" {
  description = "Sentry DSN baked into cloud-init so the fresh-boot fatal emit fires WITHOUT depending on doppler, which may itself be the broken stage. Semi-public (already in the client bundle). Injected via TF_VAR_sentry_dsn from Doppler prd_terraform SENTRY_DSN; empty default keeps bare `terraform validate` working. NOTE: the doppler fallback only applies AFTER the doppler CLI is installed — the pre-extraction fresh-boot stages (pkg_audit/doppler_dl, #6090) depend SOLELY on this baked value, so an empty DSN there silently reverts to a zero-emit abort. ENFORCED as of #6730 (ADR-145): the web-host-create dispatch asserts this non-empty in Doppler prd_terraform BEFORE any create, and fails closed on an unreadable secret as well as an empty one (ADR-128 R1). The web-host-replace dispatch (#6969, ADR-148) carries the same assertion, where it matters MORE: a replace destroys the existing host first, so an empty DSN means the replacement boots dark with nothing to fall back to. Between #6575 (which deleted the web-2-recreate job that used to assert it) and #6730 nothing enforced it; the operator pinned-image chain in the host_creates HALT still carries the check for the break-glass path, where nothing else does."
  type        = string
  default     = ""
  sensitive   = true
}

variable "cf_notification_email" {
  description = "Email address for Cloudflare notification policies"
  type        = string
}

variable "resend_api_key" {
  description = "Resend API key for infrastructure alert emails to ops@jikigai.com"
  type        = string
  sensitive   = true
}

variable "resend_receiving_api_key" {
  description = "Resend receiving/full-access API key for inbound-mail body fetch (RESEND_RECEIVING_API_KEY). Distinct from the send-scoped resend_api_key — least-privilege per #5480. Operator-minted at resend.com/api-keys; value from Doppler prd_terraform via TF_VAR_resend_receiving_api_key. No default (hr-tf-variable-no-operator-mint-default)."
  type        = string
  sensitive   = true
}

variable "supabase_access_token" {
  description = "Supabase account-scoped Management-API PAT (sbp_…) used by scheduled-inngest-health.yml to read pg_stat_activity on the dedicated inngest project (ref pigsfuxruiopinouvjwy) for connection-pool monitoring (#5562). Out-of-band-minted at supabase.com/dashboard/account/tokens; value from Doppler prd_terraform via TF_VAR_supabase_access_token. Published to a GH Actions secret via github_actions_secret.supabase_access_token (inngest.tf), NOT operator gh secret set. No default (hr-tf-variable-no-operator-mint-default)."
  type        = string
  sensitive   = true
}

variable "anthropic_api_key_ci" {
  description = "Anthropic API key for CI and manual evals, minted in the spend-limited soleur-ci-eval Console workspace (#8505). Value from Doppler prd_terraform ANTHROPIC_API_KEY_CI via TF_VAR_anthropic_api_key_ci. Written to Doppler ci/ANTHROPIC_API_KEY and the ANTHROPIC_API_KEY repo secret by anthropic-ci-key.tf. Console-minted: the Admin API cannot set a workspace spend limit and no Anthropic provider exists (runbooks/anthropic-console-workspace-key.md). Distinctness from the production key is proven live by scripts/anthropic-key-distinctness.sh, not here (ADR-244). No default (hr-tf-variable-no-operator-mint-default)."
  type        = string
  sensitive   = true

  validation {
    condition     = startswith(var.anthropic_api_key_ci, "sk-ant-")
    error_message = "anthropic_api_key_ci must be an sk-ant- key (#8505)."
  }
}

# --- Inngest IaC (PR-F follow-up, #3960) -------------------------------------
# 3 new variables (down from plan's 7). Inngest signing/event keys are
# TF-generated via random_id (see inngest.tf); no operator mint required.
# CTO two-alias intent met via resource naming + explicit `config = "..."`.

variable "doppler_token_tf" {
  description = "Doppler workplace-scope personal token used by the doppler provider to write to both `prd` and `dev` configs. Operator-minted at dashboard.doppler.com/workplace/<ID>/tokens/personal. The infra-credentials loader delivers the real value only to jobs that set `doppler-token-tf: true`; every other loader job gets an inert stand-in (#13626, ADR-241 amendment 2026-12-08)."
  type        = string
  sensitive   = true
}

variable "betterstack_api_token" {
  description = "Better Stack global API token (Read & write) for the betteruptime provider. Operator-minted at betterstack.com/settings/global-api-tokens."
  type        = string
  sensitive   = true
}

variable "betterstack_paid_tier" {
  description = "When true, provision a betteruptime_policy with escalation steps. Free tier defaults to false (heartbeat + email only)."
  type        = bool
  default     = false
}

variable "betterstack_logs_token" {
  description = "Write-only Better Stack Logs ingest token (source 2457081, soleur-inngest-vector-prd). Provisioned into the ISOLATED soleur-inngest/prd project by inngest-betterstack-token.tf so the dedicated arm64 Inngest host's vector.service can ship journald->Better Stack Logs (#6197). Published to Doppler soleur/prd_terraform as TF_VAR_betterstack_logs_token (--name-transformer tf-var). NO default (hr-tf-variable-no-operator-mint-default) — the token already exists in soleur/prd; the Phase-0 gate is a read-only copy into prd_terraform."
  type        = string
  sensitive   = true
}

variable "git_data_betterstack_logs_token" {
  description = "Write-only Better Stack Logs ingest token for git-data's OWN source (2734275, soleur-git-data-prd, platform http, eu-central-1a, 90d retention) — NOT the shared 2457081 credential its four siblings use. Split out by #7772 item 1: the shared token fans out to the Inngest bake, the zot registry's Doppler secret and the web host's Vector sink, so a git-data metadata leak forced a rotation that darkened two other shippers and cost two host replaces. A dedicated source shrinks forged-row blast radius to git-data's own stream and satisfies leg (3) of ADR-198's capability test, which was the open residual. Published to Doppler soleur/prd_terraform as TF_VAR_git_data_betterstack_logs_token (--name-transformer tf-var). NO default (hr-tf-variable-no-operator-mint-default). Minted 2026-09-03 via POST /api/v2/sources — not Terraform-managed (inngest.tf's IaC gap; ADR-198 addendum 2026-12-02), so this is the same out-of-band provision that source 2457081 took, recorded rather than claimed; ADR-198's 2026-09-03 addendum carries the rotation procedure."
  type        = string
  sensitive   = true
}

variable "bastion_betterstack_logs_token" {
  description = "Write-only Better Stack Logs ingest token for the bastion's OWN source (soleur-bastion-logs-prd, platform http, eu-central-1a, 90d retention; #13157) — NOT the shared 2457081 credential and NOT git-data's 2734275. The bastion ships no Vector, so its SOLEUR_HOST_KERNEL marker is POSTed directly by bastion-kernel-marker.sh; a dedicated source keeps a forged-row blast radius to the bastion's own stream (ADR-198's capability test, leg 3). Baked into the bastion's user_data as a 0600 env file (bastion.tf), so it reaches the host only through a bastion-host-create or -replace run. Published to Doppler soleur/prd_terraform as TF_VAR_bastion_betterstack_logs_token by the mint stage of the #13157 bootstrap.sh (found by git ls-files '*feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh', archived under knowledge-base/project/specs/archive/ at merge; --stage mint). NO default (hr-tf-variable-no-operator-mint-default). Not Terraform-managed (the same out-of-band provision sources 2457081 and 2734275 took; ADR-198 addendum)."
  type        = string
  sensitive   = true
}

variable "host_proxy_tls_enabled" {
  description = "Instantiate the host-to-host session-proxy TLS material in proxy-tls.tf (tls_private_key.proxy_server, tls_self_signed_cert.proxy_server, doppler_secret.proxy_tls_key, doppler_secret.proxy_tls_cert) and the relay hello-signing key pair in proxy-hello-hmac.tf (random_bytes.proxy_hello_hmac, doppler_secret.proxy_hello_hmac_key). Default true since the multi-host flip (#12167, 31c8a232fe / #12203; the count gate itself is the ADR-118 amendment of 2026-09-27): the per-merge saved plan in apply-web-platform-infra.yml targets all six addresses, key and cert together (a cert in prd without its key is unusable), and the SANs derive from every var.web_hosts private IP. SOLEUR_PROXY_BIND is NOT a Doppler prd value: ci-deploy.sh resolve_proxy_bind resolves each host's own private IP at deploy time, and SOLEUR_PROXY_PEER_ALLOWLIST / SOLEUR_HOST_ROSTER are operator-class prd writes; a host with PROXY_TLS_* but no bind fails closed and reports createProxyServer.no-bind. There is deliberately no TF_VAR or workflow-input route to this variable. Set false to retire the material: the four TLS resources then plan as destroys under [ack-destroy], but the hello-key pair's destroys are refused by the non-ackable relay_hello_key_changes HALT on the per-merge path (ADR-118 amendment 2026-11-09), so retiring the relay needs a separately reviewed route (and the PROXY_HELLO_HMAC_KEY entry removed from verify-required-secrets.sh in the same change); setting it true again mints a DIFFERENT hello-signing key."
  type        = bool
  default     = true
}

variable "inngest_config_digest" {
  description = "Promoted digest pointer (INNGEST_CONFIG_DIGEST) for the ADR-135 pull-based config-refresh channel (#6780). The IMMUTABLE @sha256 digest of the currently-promoted, keyless-signed config bundle. Provisioned into the ISOLATED soleur-inngest/prd project by inngest-config-digest.tf; the host timer resolves it, pulls the bundle @sha256 zot-direct (the #8036 amendment deleted the GHCR credential), and cosign-verify-blobs offline before applying. Published to Doppler soleur/prd_terraform as TF_VAR_inngest_config_digest (--name-transformer tf-var) on each `terraform apply`-driven promotion (HARD-6: Terraform is the writer, no standing CI write-token into the isolated project). Unlike the sibling secrets this is NOT rotation-at-source: promotion CHANGES the value, so the resource does NOT ignore_changes=[value]. Default is EMPTY — the honest dark/pre-promotion sentinel (nothing promoted yet). This is NOT a minted-secret default (hr-tf-variable-no-operator-mint-default targets secrets a default would let an operator skip minting): the value is a CI promotion OUTPUT whose absence is a legitimate state, and an empty default keeps every unrelated `terraform plan`/apply between merge and the #6178 cutover from failing var-resolution (the whole root resolves all TF_VARs before -target pruning). The doppler_secret is count-gated on a non-empty value (#8754), so the empty default instantiates nothing; it stays off every -target list until the promotion route lands (#9060)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "inngest_link_tls" {
  description = "Scheme flag for the web -> Inngest scheduler link (#10136, inngest-tls.tf). Empty (the default) means the flag secret INNGEST_LINK_TLS does not exist in Doppler soleur/prd and ci-deploy.sh resolves the legacy http://10.0.1.40:8288. `pending:<epoch>` is a 30-minute lease (https while now <= epoch + 30 min, then http plus an event); `1` is https, fail-closed. Not a secret: a mode switch. Published to Doppler soleur/prd_terraform as TF_VAR_inngest_link_tls (--name-transformer tf-var) ONLY by the Tier-B `inngest_link_flag` job (apply_target=inngest-link-flag), which writes that source key after the plan gate passed and just before the apply, restoring its prior state if the apply fails or is cancelled (re-check prd after a cancel; action=off is the idempotent rollback) (prd_terraform does NOT inherit the Terraform-written prd secret, measured 2026-10-19, so untargeted plans need it or they propose to destroy the live flag), also passes the value to its own plan as an explicit environment variable, and applies doppler_secret.inngest_link_tls; the resource is deliberately outside the per-merge -target list, so a merge never changes it. NO minted-secret default (hr-tf-variable-no-operator-mint-default): the empty default is the legitimate absent state and keeps every unrelated plan resolving."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^(1|pending:[0-9]{1,10})?$", var.inngest_link_tls))
    error_message = "inngest_link_tls must be empty, 1, or pending:<epoch seconds> (up to 10 digits); the ci-deploy.sh resolver rejects anything else and fails the deploy."
  }
}

# --- PR-H (#3244) — GitHub App + KB-drift -----------------------------------
# Post-#4150: client_id / client_secret / github_actions_token /
# doppler_token_kb_drift variables were deleted. See plan
# knowledge-base/project/plans/2026-05-20-fix-apply-web-platform-infra-tf-autonomy-4150-plan.md
# Provider switched to App-installation auth (main.tf); kb-drift Doppler
# token now minted in-band by `doppler_service_token` resource (kb-drift.tf).
# autonomy-considered: provider-mint-applied (App auth + doppler_service_token).

variable "github_app_id" {
  description = "GitHub App ID for Soleur-Concierge. Mirrored from `prd` to `prd_terraform` so the App-auth `provider \"github\"` block can resolve it (see main.tf). LEGACY MODE ONLY since #8209 — `default = \"\"` so a merge before the Tier-B project exists does not fail (ADR-065)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "github_app_private_key" {
  description = "PEM-encoded RSA private key for the GitHub App. Mirrored from `prd` to `prd_terraform` for the App-auth provider. One-shot download at App creation; cannot be re-downloaded. LEGACY MODE ONLY since #8209; after operator step O10 this resolves to the non-PEM `EVICTED_SEE_ADR_241` sentinel."
  type        = string
  sensitive   = true
  default     = ""
}

# --- #8209 / ADR-241: the Tier-A and Tier-B GitHub identities -----------------
#
# Every variable below defaults to "" so this file can merge BEFORE the operator has
# provisioned anything (ADR-065). The provider's mode selector in main.tf reads the
# empty string as "not supplied", which is what makes the PR merge-safe in both the
# before and the after state.
#
# NAMING: these are DOPPLER names, never Actions-secret names. GitHub reserves the
# `GITHUB_*` prefix for Actions secrets and secret names are case-insensitive, so
# `GITHUB_INFRA_APP_*` could not be an Actions secret even if we wanted it to be.

variable "github_plan_actions_credential" {
  description = "The PR plan job's own Actions credential (`github.token`), used in TOKEN mode for a read-only `terraform plan -refresh=false`. Tier A: a branch workflow can reach it, and that is fine — it is job-scoped, expires with the run, and cannot write. Deliberately NOT named `*_token`: the name is the only thing distinguishing it from the privileged Doppler token in a grep, and #8209 exists because those two were confusable."
  type        = string
  sensitive   = true
  default     = ""
}

variable "github_infra_app_id" {
  description = "App ID of the dedicated `soleur-infra` App (Tier B, operator-created from github-infra-app-manifest.json at operator step O1). Not sensitive in itself, but marked so for symmetry with the pair it is useless without."
  type        = string
  sensitive   = true
  default     = ""
}

variable "github_infra_app_installation_id" {
  description = "Installation ID of `soleur-infra` on the jikig-ai org (Tier B). A variable rather than a literal because, unlike the legacy soleur-ai installation, this one does not exist until the operator creates it."
  type        = string
  sensitive   = true
  default     = ""
}

variable "github_infra_app_private_key" {
  description = "PEM-encoded private key for the `soleur-infra` App (Tier B, delivered only as a `DOPPLER_TOKEN_INFRA_PRIVILEGED`-gated environment secret on a main-only environment). Its non-emptiness is the selector for INFRA mode in main.tf."
  type        = string
  sensitive   = true
  default     = ""
}

# #6178 — post-cutover web-host scheduling toggle. When true, a freshly-CREATED web
# host bootstraps + enables the co-located inngest-server.service (pre-cutover
# behavior). Default false: scheduling lives on the dedicated soleur-inngest host
# (10.0.1.40, ADR-100). Recreate-onto-false-config is the quiesce mechanism
# (hr-prod-host-config-change-immutable-redeploy); rollback = set true + recreate.
# `type = bool` is LOAD-BEARING: Terraform's `%{ if }` directive HCL-bool-converts its
# operand — the string "false" coerces to boolean false, so the rollback route
# `TF_VAR_web_colocate_inngest="false"` gates OFF correctly (and a non-bool string fails
# closed at plan time). Pinning `type = bool` keeps the variable-boundary contract explicit.
#
# SOLEUR-DEBT: turning this back on RE-ARMS AN UNPINNED, ROOT-EXECUTED OCI PULL.
#   what: cloud-init.yml's inngest runcmd execs the pulled payload as root, and its zot arm
#         fetches over plain HTTP. Unlike the dedicated host (cloud-init-inngest.yml:390) its
#         $IREF is TAG-pinned only — no @sha256 digest — so a mutated tag is a root RCE on the
#         sole live web origin. This was found by the #6617 security review and DECLINED, not
#         missed.
#   why:  no user_data budget. Re-measured 2026-07-19 at branch HEAD with the model in
#         plugins/soleur/test/cloud-init-user-data-size.test.ts (gzip -9 + base64 of the
#         rendered template — the test's own model, explicitly NOT byte-exact vs terraform's
#         Go zlib; #5887's terraform plan is the byte-exact truth):
#           origin/main, as-is .......................... 22,372 B (78 B under the 22,450 cap)
#           + 2 @sha256 digest pins, no added comment ... 22,456 B (6 B OVER — FAILS)
#         So the pin does not fit, but by 6 B, not the 14 B recorded in 761243954, and main's
#         headroom is 78 B, not the ~11 B that commit reported. Do not re-cite 761243954's
#         absolute figures; its baseline no longer reproduces. Its VERDICT (pin does not fit)
#         is confirmed. Entropy is the dominant term and the reason this is so tight: the same
#         two pins with a low-entropy placeholder digest measure 22,404 B (PASSES) — a 52 B
#         swing from digest randomness alone, so any budget experiment MUST use a real-entropy
#         sha256 or it will falsely conclude the pin fits.
#         The trade was: the arm is DORMANT (this variable defaults false post-ADR-100), so it
#         is a non-exposure today, while user_data is a hard 32 KB Hetzner cap on the live web
#         host's boot path. Spending a scarce hard resource to pin dead code is the wrong side
#         of that trade — but ONLY while it stays dead.
#   trigger: flipping this to true. Do NOT do so without first digest-pinning cloud-init.yml's
#         $IREF, which means first freeing user_data budget (bake the logic into the OCI image
#         per the #5921 pattern rather than raising the cap — see
#         plugins/soleur/test/cloud-init-user-data-size.test.ts).
#   rationale: git show 761243954 (original measurement table; absolutes superseded above).
#
variable "web_colocate_inngest" {
  description = "When true, a freshly-created web host bootstraps + enables the co-located inngest-server.service (pre-cutover). Default false: scheduling lives on the dedicated soleur-inngest host (10.0.1.40, ADR-100, #6178). Recreate is the quiesce mechanism (hr-prod-host-config-change-immutable-redeploy). SOLEUR-DEBT: enabling this re-arms an unpinned root-executed OCI pull — see the comment above."
  type        = bool
  default     = false
}

# --- #6545 — operator dogfood: headless Grok Build host (Grok 4.5 API Phase 1) ---
variable "enable_grok_dogfood" {
  description = "When true, provision the dedicated soleur-grok-dogfood host (CX33-class, EU). Default false so merge never births a host on the per-PR apply path (#6416 host_creates tripwire). Enable via TF_VAR + dispatch apply_target=grok-dogfood (or operator-local -target) after free server slot is confirmed (#6545 Phase 0)."
  type        = bool
  default     = false
}

variable "grok_dogfood_server_type" {
  description = "Hetzner server type for the Grok Build dogfood host. Prefer cx33 (4 vCPU / 8 GB) for monorepo + tooling. Must be cax*/cpx*/cx*/ccx* prefix for validation parity with sibling hosts."
  type        = string
  default     = "cx33"

  validation {
    condition     = can(regex("^(cax|cpx|cx|ccx)", var.grok_dogfood_server_type))
    error_message = "grok_dogfood_server_type must be a recognized Hetzner type (cax*/cpx*/cx*/ccx*)."
  }
}

variable "grok_dogfood_location" {
  description = "Hetzner location for the Grok dogfood host. Prefer hel1 (fleet affinity). Must be EU for residency posture."
  type        = string
  default     = "hel1"
}

# Reserved for a future opt-in private-net attach (default off / not used in Phase 1).
# Agent hosts must not join 10.0.1.0/24 trust plane without an explicit security review.
variable "grok_dogfood_private_ip" {
  description = "Reserved private IP if private-net attach is re-enabled later. Unused in Phase 1 (no hcloud_server_network). Default 10.0.1.50."
  type        = string
  default     = "10.0.1.50"
}

# #6894 / ADR-142 — arms the "store is not on the encrypted volume" Better Stack alert
# (betterstack-logs-alerts.tf, logtail_exploration_alert.inngest_luks_wrong_volume).
#
# TRUE since #8296. The inverting event is the 2026-09-20 additive cutover (ADR-142), measured
# rather than inferred: the on-host FSM's terminal `cutover-complete` row and the first
# post-cutover probe row reporting /mnt/data on the encrypted volume. The evidence is recorded
# ONCE, content-anchored, in the encryption-posture ledger row for hcloud_volume.inngest_redis_luks
# (scripts/encryption-posture-ledger.json, flipped in the follow-up to #8296) — not restated here,
# where two literal volume ids would rot on the next re-create. Before the swap /mnt/data was
# legitimately on the plaintext volume, so an armed rule would have paged continuously and been
# muted; after it, a probe row still pinning the plaintext alias means the store came back.
#
# HAZARD: this default governs only while no Doppler override exists. The apply reads
# TF_VAR_inngest_luks_cutover_complete from soleur/prd_terraform (`--name-transformer tf-var`), so
# a secret named INNGEST_LUKS_CUTOVER_COMPLETE there SILENTLY WINS over this line and no plan diff
# would explain why the alert stayed paused. Re-read it before concluding from a plan that this
# default is or is not in effect:
#   doppler secrets get INNGEST_LUKS_CUTOVER_COMPLETE -p soleur -c prd_terraform --plain
# Since #8296 the reconciler resolves THIS default, so an override that pauses the alert is
# reported twice daily as `logs-alert-paused` — by design; it is the only detector a forgotten
# override has.
#
# Arms on the APPLY, not at merge — see the resource comment in betterstack-logs-alerts.tf.
variable "inngest_luks_cutover_complete" {
  description = "True once the Inngest Redis store has been cut over to the LUKS volume; arms the wrong-volume alert."
  type        = bool
  default     = true
}

# --- #11920 — egress_audit_ingest_token PREVIOUS grace secret --------------------
# NAMING: ends `_previous`, never `_token`/`_pat` — the name is the only thing
# distinguishing the grace-window feed from a credential an operator might think they
# are expected to mint by hand (the `github_plan_actions_credential` precedent). The
# value is never operator-minted: scripts/key-rotate.sh reads the OLD current token
# value-silently out of Doppler and exports it as
# TF_VAR_egress_audit_ingest_token_previous for the rotate apply only
# (hr-tf-variable-no-operator-mint-default).
#
# The `""` DEFAULT IS LOAD-BEARING, not convenience: the whole root resolves every
# TF_VAR before -target pruning, so a no-default dark variable would fail every
# unrelated `terraform plan`/apply between merge and the first rotate — the #6780 P2
# lesson var.inngest_config_digest records above. Empty is also the honest cleared
# sentinel the clear apply `-replace`s back to, and the resource's
# `ignore_changes = [value]` keeps routine applies diff-free on it in every state.
variable "egress_audit_ingest_token_previous" {
  description = "Grace-window PREVIOUS egress-audit ingest token (soleur/prd EGRESS_AUDIT_INGEST_TOKEN_PREVIOUS). Fed ONLY by scripts/key-rotate.sh at rotate apply time (value-silent read of the old CURRENT) and cleared by the clear apply; default empty, written via -replace under ignore_changes=[value]. Same-host-hop credential, ADR-288."
  type        = string
  sensitive   = true
  default     = ""
}
