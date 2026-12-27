# Epic #5274 Phase 3, Sub-PR 3.D / ADR-068 — the FRESH LUKS-at-rest git-data volume.
#
# The LUKS cutover TARGET. The cutover body that copied the bare repos from the Phase-2
# PLAINTEXT volume (hcloud_volume.git_data, mounted /mnt/git-data) onto THIS fresh volume
# (mounted /mnt/git-data-luks) under a write-freeze and then flipped GIT_DATA_STORE_ENABLED
# was removed from git-data-cutover.sh by #8189, because it called host mechanisms that do
# not exist; it is being rebuilt in #8211. Until then git-data-cutover.sh is a read-only
# proof (access gate, the store probes and the fence probe) that moves no data. The design it rebuilds:
# both volumes attached to the SAME git-data host and mounted SIMULTANEOUSLY during the
# cutover (additive, non-destructive — the plaintext source was the rollback backstop until its
# Terraform destroy on 2026-10-27; the retired plaintext resources are no longer declared in HCL,
# ADR-239 Amendments 2026-10-26 and 2026-10-27).
#
# SHARP EDGE — encryption-at-rest is GUEST-SIDE LUKS, NOT an hcloud_volume attribute.
# There is no hcloud "encrypted" flag; the hcloud_volume below is a PLAIN block
# device. cryptsetup luksFormat/luksOpen runs IN THE GUEST at cloud-init
# (cloud-init-git-data.yml), unlocked by the passphrase generated here and delivered
# ONLY as the Doppler-injected env GIT_DATA_LUKS_KEY — never an argv positional,
# never baked into user_data. See cloud-init-git-data.yml's LUKS block.

# --- LUKS passphrase --------------------------------------------------------
# Soleur-generated (no operator-mint TF_VAR — hr-tf-variable-no-operator-mint-default),
# published to Doppler `prd` where the git-data host's boot-time `doppler run` reads
# it as GIT_DATA_LUKS_KEY. special=false keeps it shell/stdin-safe for the
# `printf %s | cryptsetup --key-file -` pipe; length 40 alphanumeric is ~238 bits.
# Mirrors random_password.live_verify_user (live-verify.tf) + doppler_secret shape
# (git-data.tf, doppler_secret.git_transport_ssh_private_key).
#
# Rotation (leak response) is NOT a re-key of an existing LUKS header — it is a full
# volume cutover: `terraform apply -replace=random_password.git_data_luks` mints a
# new passphrase, then a fresh -replace of the git-data host re-luksFormats the (then
# empty) fresh volume and re-runs the real cutover from the plaintext source. That cutover
# is being rebuilt in #8211; git-data-cutover.sh is a read-only proof until then, so no
# rotation can complete before #8211 lands. NO ignore_changes — rotation is
# operator-explicit via -replace.
resource "random_password" "git_data_luks" {
  length  = 40
  special = false
}

# GIT_DATA_LUKS_KEY lands in a DEDICATED `prd_git_data` config (NOT the shared `prd`),
# so the read-only service token handed to the git-data host (below) can read this ONE
# secret and nothing else. Least-privilege (3.D security review MEDIUM / CTO ruling):
# the git-data host runs the client-facing git-shell transport and is a distinct attack
# surface, so it must NOT carry the full-prd token (which would expose
# SUPABASE_SERVICE_ROLE, GIT_REMOVE_SSH_PRIVATE_KEY, and PROXY_TLS_KEY/CERT). Doppler
# tokens are config-scoped, so isolation requires a separate config.
#
# (#6977) The `prd_git_data` branch config, PROVISIONED IN TERRAFORM.
#
# This replaces an OPERATOR NOTE that stood here and was wrong in two ways: it told the
# reader to create the config by hand in the dashboard, and it justified that with "the
# Doppler provider manages environments-and-their-configs as a unit". `doppler_config` is
# a first-class resource in the installed provider (dopplerhq/doppler v1.21.2 — verified
# against `terraform providers schema -json`, which gives it exactly three required
# attributes and two optional inheritance ones this block does not use).
#
# VERIFIED ABSENT 2026-07-27: `GET /v3/configs?project=soleur&environment=prd` returns
# prd, prd_cla, prd_ghcr, prd_kb_drift_walker, prd_scheduled, prd_terraform,
# prd_workspaces_luks — no prd_git_data. Both writes below target it, so without this
# resource the birth apply fails with "Doppler Error: Could not find requested config",
# which is verbatim the failure zot-registry.tf's doppler_environment.registry_prd exists
# to prevent ("REQUIRED for zero-operator provisioning").
#
# SCOPE, PROBED NOT ASSUMED (ADR-130 shape): `var.doppler_token_tf` is the sole
# `provider "doppler"` token and is a PERSONAL token carrying its owner's workplace
# scope. A live `POST /v3/configs` for a throwaway branch config under soleur/prd
# returned 200 with `root:false` — the exact shape this resource needs — and the
# throwaway was deleted. A branch config is a distinct API surface from the
# `doppler_environment` this token already provisions for the registry and inngest, so
# the capability was measured rather than inferred from the sibling.
#
# ALREADY-EXISTS IS AN ERROR, NOT AN ADOPTION — measured the same way: a repeated create
# returns 400 {"messages":["Name is already in use"]}. So if this config is ever created
# by hand first, the birth apply FAILS and the remedy is
# `terraform import doppler_config.git_data_prd soleur.prd_git_data`, NOT a re-dispatch.
# The birth runbook's partial-birth decision tree records this; it is the one failure
# mode the otherwise-additive re-dispatch story does not cover.
#
# NOT in any per-PR `-target` list: this address is an OPERATOR_APPLIED_EXCLUSION, like nearly
# every other git-data resource (ADR-103). Giving it a per-PR target would drag
# hcloud_server.git_data into the per-merge plan through upstream closure and trip
# `host_creates > 0`, wedging every merge to main.
resource "doppler_config" "git_data_prd" {
  project     = "soleur"
  environment = "prd"
  name        = "prd_git_data"
}

# Do NOT rotate this key with `-replace` on the populated volume: the new passphrase would not open it. Runbook
# git-data-luks-cutover-5274.md, "When a rotate is needed after the flip".
resource "doppler_secret" "git_data_luks_key" {
  project    = doppler_config.git_data_prd.project
  config     = doppler_config.git_data_prd.name
  name       = "GIT_DATA_LUKS_KEY"
  value      = random_password.git_data_luks.result
  visibility = "masked"
}

# (#6982, W1/D1) Better Stack Logs INGEST token, in the same isolated config, so the
# post-Doppler emits (boot-completion, gc faults) can ship a queryable copy off-box.
# A MIRROR OF SHAPE, and since #7772 no longer of VALUE. It matches
# doppler_secret.registry_betterstack_logs_token structurally — same
# `ignore_changes = [value]` (rotation is managed at the source of truth), same TF-managed
# project/config references so a `-target` of this secret pulls the config in rather than
# 404-ing at apply.
#
# (#7772) WHAT CHANGED: this comment read "EXACT MIRROR … same source-2457081 token". The
# registry keeps 2457081; git-data now has its own source 2734275 and its own root variable,
# so the two resources no longer carry the same credential. Left as a shape mirror on purpose
# — the ignore_changes rationale is what transfers, and it still does.
#
# WHY THIS IS READABLE AT ALL, and why it was nearly cut: the Phase-0 W0 probe measured
# that `doppler run --config prd` under this project's single-config token exits 1
# ("This token does not have access to requested config 'prd'"). Phase 3 corrects both
# invocations to `--config prd_git_data`, which is the config this secret lives in — so
# the token CAN read it (probe arm B: exit 0, secret present). Before that correction
# this secret would have been dark by construction, which is the ADR-149 item-2 trap.
#
# SCOPE. This copy is read by the POST-DOPPLER emits. Every FATAL emit still uses the
# BAKED Sentry DSN with no Doppler dependency, precisely so it works when Doppler is itself
# the broken stage — routing a fatal through this token would make the fatal channel depend
# on the thing it most often has to report on. That invariant is unchanged by #7460.
#
# SUPERSEDED IN PART BY #7460 (ADR-198). This comment used to read "It is NEVER baked into
# user_data ... the same rationale that keeps the LUKS passphrase out." It IS now baked, so
# that sentence would otherwise stand as a live falsehood next to the resource it describes —
# and "the same rationale as the LUKS passphrase" was the part that did not survive review.
#
# The two are not the same case. The ingest token's capability ceiling is write-only append to
# a telemetry sink (forged rows, quota burn); the passphrase decrypts every user's source at
# rest and defends a control the privacy policy publicly claims. ADR-198 states that as a
# three-part capability test, because the derivability argument the first draft used licenses
# baking the passphrase too.
#
# This Doppler copy REMAINS, and is not redundant: env wins over the baked file, so after a
# Better-Stack-side rotation the post-Doppler stages pick up the fresh value here while only
# the pre-Doppler stages fall back to the stale baked one. That degradation is mirrored to
# Sentry at stage:betterstack_ingest rather than swallowed.
resource "doppler_secret" "git_data_betterstack_logs_token" {
  project    = doppler_config.git_data_prd.project
  config     = doppler_config.git_data_prd.name
  name       = "BETTERSTACK_LOGS_TOKEN"
  value      = var.git_data_betterstack_logs_token
  visibility = "masked"

  lifecycle {
    ignore_changes = [value]
  }
}

# Read-only service token scoped to `prd_git_data`. Handed to the git-data host in place
# of the full-prd `var.doppler_token` so a git-data-host compromise reads only this
# config — restoring the "separate blast radii" property git-data.tf already advertises.
#
# CARDINALITY (#6982, #9438): this config now holds THREE secrets — GIT_DATA_LUKS_KEY,
# BETTERSTACK_LOGS_TOKEN (the ingest token added above) and GIT_DATA_HOST_HEARTBEAT_URL (the host's
# own liveness heartbeat, doppler_secret.git_data_host_heartbeat_url_prd in git-data.tf). It was
# one until #6982. The blast-radius argument is unchanged in kind: an ingest token is write-only
# against a log source (git-data's OWN since #7772, not the shared one) and cannot read anything
# back, and the heartbeat URL can only forge an "alive" ping for one monitor, so a compromise still
# yields no service-role, GIT_REMOVE or PROXY_TLS material. `.key` is Computed/write-once (same handling as
# doppler_service_token.write / .kb_drift); rotate via
# `terraform apply -replace=doppler_service_token.git_data`.
resource "doppler_service_token" "git_data" {
  project = doppler_config.git_data_prd.project
  config  = doppler_config.git_data_prd.name
  name    = "git-data-luks-boot"
  access  = "read"
}

# --- The fresh (LUKS-target) block volume -----------------------------------
# A PLAIN ext4 hcloud_volume — cryptsetup reformats it luks2 in the guest on first
# boot (cloud-init isLuks-guards so a 2nd run is a no-op). `format = "ext4"` here is
# only the hcloud-side initial FS; the guest's luksFormat overwrites the LUKS header
# region and mkfs.ext4 lays the real FS INSIDE the mapper. Shape: a separate volume + attachment
# resource pair, attached to hcloud_server.git_data (the retired plaintext pair that this mirrored
# is no longer declared; its Hetzner device was deleted by a Terraform destroy on 2026-10-27).
#
# TREAT AS THE ONLY COPY (#14762, ADR-282): written since the flip of 2026-11-05, and there is no backup (#14799).
#   - delete_protection = true: Hetzner refuses to delete the volume until a write token lifts the lock.
#     It does NOT stop a detach. Setting it is an in-place update.
#   - prevent_destroy = true: a destroy or replace fails at plan time while this block exists. Removing the
#     block removes the guard; GDV-1 and the per-merge halt (git_data_volume_changes) catch that.
#
# DELIVERY: the per-merge apply targets this address, for updates only. The block must reference no host, and
# must never set server_id or automount (GDV-1). An undelivered change makes git-data-host-replace refuse
# (out_of_scope), because the attachment below pulls this volume into its plan.
#
# ORDERING TRAP: lift delete_protection FIRST, in its own apply, confirm it on the live volume, and only then
# remove prevent_destroy. In the other order a destroy detaches the mounted volume and THEN fails the delete
# (provider v1.63.0, internal/volume/resource.go resourceVolumeDelete). Constraints: runbook git-data-luks-cutover-5274.md,
# "When a rotate is needed after the flip". A tainted volume also fails every plan here: untaint it, never replace it.
resource "hcloud_volume" "git_data_luks" {
  name              = "soleur-git-data-luks-store"
  size              = var.git_data_luks_volume_size
  location          = var.location
  format            = "ext4"
  delete_protection = true

  labels = {
    app = "soleur-web-platform"
  }

  lifecycle {
    prevent_destroy = true
  }
}

# NO `prevent_destroy` HERE, DELIBERATELY: the sanctioned `git-data-host-replace` re-creates this attachment (server_id
# is ForceNew). Its protection is git_data_host_replace_gate, which requires the re-create. GDV-1 pins the absence.
resource "hcloud_volume_attachment" "git_data_luks" {
  volume_id = hcloud_volume.git_data_luks.id
  server_id = hcloud_server.git_data.id
}
