# (#7025, R7) Render-time inputs to the shared git-data user_data render.
#
# THE DIVERGENCE TAXONOMY IS THE POINT OF THIS FILE, so it is stated here rather than left
# to the rehearsal root to remember. The rung-2 evidence hash binds the TEMPLATE plus the
# nine `file()`-bound payloads. It does NOT bind these variables — they are `templatefile`
# arguments, not hashed inputs — so a rehearsal that diverged on the wrong one produces
# hash-valid evidence for a boot that is not the boot production would get.
#
# That gap is closed by declaration, not by hope: the rehearsal writes RUNG2_VAR_DIVERGENCE
# into its evidence file and git_data_rung2_rehearsal_gate refuses any divergence outside
# the allowlist below.
#
#   MAY DIVERGE — but the set is NOT homogeneous (#8043 F6, mirroring the birth gate's
#   own wording). Five members name WHICH host/volume/credential, never WHAT boots:
#     host_name, git_data_volume_id, git_data_luks_volume_id, doppler_token,
#     doppler_config_name
#   The three pubkeys are a CAPABILITY divergence, not an identity one: together they ARE
#   the host's SSH authorization map (one forced command per authority — transport,
#   provision, remove), and the rehearsal collapses them onto one key by design (#8009).
#   The evidence hash binds these 13 files, not the templatefile ARGUMENTS, so a divergence
#   here yields hash-valid evidence for a boot whose authorization map is not production's:
#     git_transport_pubkey, git_provision_pubkey, git_remove_pubkey
#   (#7226, ADR-237) The SSH HOST key pair is back in the IDENTITY class: it names WHICH host
#   identity boots, never WHAT boots, and each root MUST mint its own (a rehearsal holding
#   production's host private key would be a second copy of the key every pinned consumer
#   trusts). What boots — the install path and the boot proof that sshd serves exactly this key
#   — lives in the template, which the evidence hash binds:
#     host_ssh_ed25519_private_key, host_ssh_ed25519_public_key
#
#   MUST MATCH PROD BYTE-FOR-BYTE (they change WHAT the host does):
#     git_data_server_type          — the Doppler download arch AND its checksum are DERIVED
#                                     from this inside this module (#7025 R7), so a divergence
#                                     here rehearses a different boot-brick surface than prod
#                                     has (#6570). git-data-rung2-rehearsal.test.sh pins that
#                                     both roots bind it from their own var, because text
#                                     equality of the two derivations says nothing about
#                                     equality of their inputs.
#     sentry_dsn                    — the fatal channel under test; a rehearsal against a
#                                     different DSN proves a channel prod does not use
#     betterstack_ingest_url        — same, for the stage-marker channel
#     betterstack_logs_token        — the CREDENTIAL half of that same channel (#7460). The
#                                     argument is stronger here than for the URL: the capture
#                                     script's ANCHOR_SQL and HOST_SQL read ONE source, so a
#                                     rehearsal shipping under a different token would have the
#                                     anchor answered by unrelated hosts while this host's rows
#                                     landed somewhere the script never queries.
#
#   NOT INPUTS AT ALL — doppler_arch and doppler_sha256 were module variables until #7025 R7
#   and are now derived internally from git_data_server_type. They are listed here only to
#   say they are gone: a caller cannot pass its own pair, so that divergence is unexpressible
#   rather than merely refused, and it can never appear in RUNG2_VAR_DIVERGENCE. The rung-2
#   suite pins the module's COMPLETE input surface, so re-adding either name (or any other
#   input) is RED until declared here.
#
# NO `default` ON ANY SECRET-BEARING VARIABLE (hr-tf-variable-no-operator-mint-default).
# doppler_config_name carries a default because it is a config NAME, not a credential, and
# defaulting it to the prod value keeps git-data.tf's call byte-equivalent to its pre-#7025
# behaviour.

variable "host_name" {
  description = "Baked into the Better Stack stage markers and the Sentry events, so it is what discriminates this host's rows from its siblings on shared source 2457081. Prod: soleur-git-data. Rehearsal: soleur-git-data-rehearsal-<run-id>."
  type        = string
}

variable "git_data_volume_id" {
  description = "hcloud_volume id for the PLAINTEXT bare-repo store, mounted by-id."
  type        = string
}

variable "git_data_luks_volume_id" {
  description = "hcloud_volume id for the LUKS-at-rest volume the guest cryptsetup luksOpens. A stub id here makes luksOpen fail, which is the rung-2 FAIL arm rather than a shortcut."
  type        = string
  # (#8210) Rendered into /etc/default/git-data-doppler as the by-id device pin, which the
  # bootstrap dot-sources as root at birth: the shape is pinned here so a malformed value is
  # refused at plan time, not executed at boot.
  validation {
    condition     = can(regex("^[0-9]+$", var.git_data_luks_volume_id))
    error_message = "git_data_luks_volume_id must be a bare numeric hcloud volume id: it is rendered into a by-id device path that is dot-sourced as root at birth (#8210)."
  }
}

variable "doppler_token" {
  description = "Read-only Doppler service token scoped to EXACTLY the config named by doppler_config_name. Scoped elsewhere, `doppler run` exits 1 before the LUKS heredoc and the host boots dark (#6982 W0)."
  type        = string
  sensitive   = true
}

variable "doppler_config_name" {
  description = "The Doppler config the boot-time `doppler run` invocations name — the two runcmd stages and, since #8210, the reopen unit pair through /etc/default/git-data-doppler. MUST be the config doppler_token is scoped to. Prod: prd_git_data."
  type        = string
  default     = "prd_git_data"
  # (#8210) Same reason as git_data_luks_volume_id: rendered into a root-sourced env file.
  validation {
    condition     = can(regex("^[a-z0-9_]+$", var.doppler_config_name))
    error_message = "doppler_config_name must match ^[a-z0-9_]+$: it is rendered into /etc/default/git-data-doppler, which is dot-sourced as root at birth (#8210)."
  }
}

variable "git_data_server_type" {
  description = "Hetzner server type. The Doppler CLI arch token and its checksum are DERIVED FROM THIS, inside this module, so the pair exists exactly once for both roots. Callers pass the type, never the derived pair."
  type        = string
}

variable "sentry_dsn" {
  description = "BAKED into user_data deliberately: the one channel that still reports when Doppler is the broken stage. Semi-public (already in the client bundle) and lands in tfstate + metadata-retrievable user_data — accepted."
  type        = string
}

variable "betterstack_ingest_url" {
  description = "Better Stack Logs ingest URL for the boot-stage markers."
  type        = string
}

variable "betterstack_logs_token" {
  description = "Write-only Better Stack Logs INGEST token, baked into user_data at 0600 root:root so the pre-Doppler boot stages can reach the queryable channel (#7460). Capability ceiling is append-to-a-telemetry-sink: forged rows and quota burn, never log READ (that is BETTERSTACK_QUERY_*) and never sink management (BETTERSTACK_API_TOKEN). No default (hr-tf-variable-no-operator-mint-default) — both roots already resolve it from Doppler prd_terraform. See ADR-198 for why this is bakeable where GIT_DATA_LUKS_KEY is not."
  type        = string
  sensitive   = true

  # NON-EMPTY, asserted at the MODULE. "No default" does not exclude the empty string, and empty
  # is the worst reachable value: the file renders as `BETTERSTACK_LOGS_TOKEN=`, the POST's -n
  # guard skips, and eight of the nine stages go dark on a hash-VALID boot. This is the shared
  # chokepoint for both roots AND an evidence-hash input, so the constraint is self-invalidating
  # — removing it moves the digest and re-holds the rung-2 gate.
  validation {
    condition     = length(var.betterstack_logs_token) > 20
    error_message = "betterstack_logs_token must be a real ingest token; an empty or stub value darkens eight of the nine git-data boot stages while still producing hash-valid rung-2 evidence."
  }
}

variable "git_transport_pubkey" {
  description = "PUBLIC half of the transport keypair, trimspace()'d by the caller."
  type        = string
}

variable "git_provision_pubkey" {
  description = "PUBLIC half of the provision keypair, trimspace()'d by the caller."
  type        = string
}

variable "git_remove_pubkey" {
  description = "PUBLIC half of the erasure keypair, trimspace()'d by the caller."
  type        = string
}

# (#7226, ADR-237) The Terraform-minted SSH HOST key, installed by cloud-config `ssh_keys:` and
# proven at boot (the sshd_config stage fails the boot unless sshd serves exactly this key).
# private_key_openssh, NEVER private_key_pem: for ED25519 the PEM form is PKCS#8, which
# OpenSSH and cc_ssh do not load reliably. No default (hr-tf-variable-no-operator-mint-default).
variable "host_ssh_ed25519_private_key" {
  description = "OpenSSH-format ED25519 host PRIVATE key (tls_private_key.*.private_key_openssh) that cloud-init installs as /etc/ssh/ssh_host_ed25519_key. Lands in state and in metadata-retrievable user_data (ADR-237 residual, #8209)."
  type        = string
  sensitive   = true

  validation {
    condition     = startswith(trimspace(var.host_ssh_ed25519_private_key), "-----BEGIN OPENSSH PRIVATE KEY-----")
    error_message = "host_ssh_ed25519_private_key must be private_key_openssh (OpenSSH format), not PEM/PKCS#8."
  }
}

variable "host_ssh_ed25519_public_key" {
  description = "The matching public key, trimspace()'d by the caller. It is the pin: published as GIT_DATA_SSH_HOST_KEY by the production root, and the value the boot proof fingerprints."
  type        = string

  # twin: .github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh (ED25519 arm);
  # apps/web-platform/infra/git-data-flag-precheck.sh (the GIT_DATA_SSH_HOST_KEY read);
  # apps/web-platform/server/git-data-replication.ts (resolveGitDataHostKeyPin)
  validation {
    condition     = can(regex("^ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43}$", var.host_ssh_ed25519_public_key))
    error_message = "host_ssh_ed25519_public_key must be exactly one bare ssh-ed25519 key (no comment, no newline)."
  }
}

# (B-2, #13890) The keyward label this host enrolls and unlocks under. An IDENTITY divergence
# between the two roots (which label, never what boots): production passes "prd", the rung-2
# rehearsal passes "rehearsal", and the rung-2 gate's divergence allowlist names it. Rendered into
# /etc/default/git-data-doppler (KEYWARD_LABEL) for git-data-luks-reopen.service and
# keyward-enroll@.service. No default: a caller that forgets it must not silently enroll as prd.
variable "keyward_label" {
  description = "The keyward label the git-data host enrolls and unlocks under: \"prd\" (production) or \"rehearsal\" (the rung-2 rehearsal root)."
  type        = string

  validation {
    condition     = contains(["prd", "rehearsal"], var.keyward_label)
    error_message = "keyward_label must be \"prd\" or \"rehearsal\": it is rendered into /etc/default/git-data-doppler and passed to keyward-host --label."
  }
}
