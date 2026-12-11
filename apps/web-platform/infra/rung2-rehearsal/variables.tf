# (#7025) Rehearsal-root inputs.
#
# NO `default` ON ANY SECRET-BEARING VARIABLE (hr-tf-variable-no-operator-mint-default). A
# default on a credential is an invitation to apply with a placeholder and discover the
# mistake at boot, which on this route means a rehearsal that proves nothing while costing a
# real host.
#
# THE PINNED-VS-DIVERGING SPLIT is the rung-2 contract and is enforced downstream by
# RUNG2_VAR_DIVERGENCE (see tests/scripts/lib/git-data-birth-readiness-gate.sh). Variables
# here that feed the render MUST carry prod's values, because the evidence hash binds the
# template and payloads but NOT the templatefile arguments.

variable "hcloud_token" {
  description = "Hetzner Cloud API token. The SAME project credential the parent root uses — the state separation isolates the resource lifecycle, not the account (see main.tf)."
  type        = string
  sensitive   = true
}

variable "doppler_token_tf" {
  description = "Doppler personal/service token for the `doppler` provider, used to create the SCRATCH config, write the throwaway LUKS passphrase into it, and mint the read-only boot token. The infra-credentials loader delivers the real value only to jobs that set `doppler-token-tf: true`; every other loader job gets an inert stand-in (#13626, ADR-241 amendment 2026-12-08)."
  type        = string
  sensitive   = true
}

variable "sentry_dsn" {
  description = "MUST be prod's DSN, byte-for-byte. The rehearsal exists to prove the off-host fatal channel works for the template production will boot; against a different DSN it would prove a channel prod does not use. On the rung-2 MUST-MATCH set, not the divergence allowlist."
  type        = string
}

variable "betterstack_ingest_url" {
  description = "MUST be prod's Better Stack ingest URL, byte-for-byte. Same argument as sentry_dsn — this is the stage-marker channel the capture script queries to distinguish a dark boot from a slow one."
  type        = string
  # DEFAULTED to prod's value rather than threaded from the workflow, because prod does not
  # thread it either: since #7772 it is `local.git_data_betterstack_ingest_url` in git-data.tf,
  # a hardcoded literal. (It was zot-registry.tf's `local.betterstack_logs_ingest_url` until
  # git-data got its own source; that local still exists and still serves the four NON-git-data
  # consumers, so the pointer moved rather than the literal being renamed in place.) Threading
  # it here would let a dispatch silently point the rehearsal at a different source and still
  # produce hash-valid evidence.
  #
  # THAT MAKES THIS A SECOND COPY OF A LITERAL, so it is guarded rather than trusted:
  # git-data-rung2-rehearsal.test.sh arm 7 extracts both sides BY SHAPE and fails if they
  # diverge. The arm follows the pointer to git-data.tf; an arm left aimed at zot-registry.tf
  # would stay green while comparing the wrong pair.
  # Not a credential, so hr-tf-variable-no-operator-mint-default does not apply — an ingest
  # URL is a public endpoint; the token that authorizes writing to it is separate.
  default = "https://s2734275.eu-central-1a.betterstackdata.com/"

  # (#5274 review W8) PINNED AT PLAN TIME, not only at boot. seed-dirty-journal.sh refuses any
  # other rendered URL — correctly, since the ingest token must reach git-data's own source only —
  # but a refusal on the seed host emits nothing, so the run learned of it only when the 10-minute
  # power-off poll expired. Validated here, a TF_VAR_betterstack_ingest_url override (the Doppler
  # tf-var transformer would supply one if prd_terraform ever held that name) fails `terraform
  # plan` before a host is spent. The literal is the seed script's BS_URL_PINNED;
  # git-data-rung2-rehearsal.test.sh requires this condition, the default above and that pin to
  # be the same string.
  validation {
    condition     = var.betterstack_ingest_url == "https://s2734275.eu-central-1a.betterstackdata.com/"
    error_message = "betterstack_ingest_url must be git-data's own Better Stack ingest endpoint (https://s2734275.eu-central-1a.betterstackdata.com/): the rehearsal must ship to production's sink, and the seed host refuses any other URL."
  }
}

variable "git_data_betterstack_logs_token" {
  description = "Better Stack Logs INGEST token for git-data's OWN source (2734275), written into the scratch Doppler config so the post-Doppler stage markers ship off-box. Write-only: it cannot read anything back. RENAMED from betterstack_logs_token by #7772 item 1, and the rename is load-bearing rather than cosmetic — this root resolves its inputs by Doppler NAME TRANSFORMATION (TF_VAR_ prefix + lowercase), so re-pointing prod alone would have left the rehearsal silently resolving the SHARED credential and shipping to the shared sink while attesting a template that ships to git-data's. That is the exact divergence the rung-2 evidence exists to make unexpressible."
  type        = string
  sensitive   = true
}

variable "location" {
  description = "Hetzner location. MUST match prod's — the Doppler CLI download and the volume shapes are the same everywhere, but a rehearsal in another DC is not rehearsing prod's capacity reality (#6570 made a host unbornable on exactly that axis)."
  type        = string
  # hel1, matching production's `variable "location"` default. This shipped as "fsn1"
  # while the description above said "MUST match prod's" — caught in review. Nothing
  # compared them, so the rehearsal would have booted in the wrong datacenter and the
  # evidence would have been silent about it. git-data-rung2-rehearsal.test.sh now pins
  # the two defaults against each other by shape.
  default = "hel1"
}

variable "git_data_server_type" {
  description = "MUST match prod's. doppler_arch and doppler_sha256 are DERIVED from it, and they select which binary is downloaded and which checksum verifies it — so a divergence here rehearses a different boot-brick surface than production has (#6570)."
  type        = string
  default     = "cpx22"
}

variable "git_data_volume_size" {
  description = "Plaintext store volume size, GB. Smaller than prod is fine and cheaper: size is not a render var and does not enter the evidence hash."
  type        = number
  default     = 10
}

variable "git_data_luks_volume_size" {
  description = "LUKS volume size, GB. As above — the rehearsal proves cryptsetup luksOpen SUCCEEDS, which is a property of the mechanism and not of the capacity."
  type        = number
  default     = 10
}

variable "rehearsal_run_id" {
  description = "The dispatching GitHub Actions run id. Makes every rehearsal resource name unique, so a leaked host from a previous run cannot be silently adopted by the next one — and gives the capture script a host_name it can isolate on Better Stack's shared source 2457081."
  type        = string

  validation {
    # A run id, not free text. The name reaches Hetzner resource names AND the Better Stack
    # SQL the capture script builds, so anything that is not `[0-9]+` is either a mistake or
    # an injection surface. Fail at plan time rather than at query time.
    condition     = can(regex("^[0-9]+$", var.rehearsal_run_id))
    error_message = "rehearsal_run_id must be the numeric GitHub Actions run id (it names Hetzner resources and is interpolated into the Better Stack query the capture script runs)."
  }
}

variable "rehearsal_phase" {
  description = "(#5274) `seed` boots seed-dirty-journal.sh (dirty the plaintext journal, power off without unmounting); `payload` replaces the host with the real module render. NO DEFAULT on purpose: a run that forgot the seed must fail at plan time, not silently rehearse a clean journal."
  type        = string

  validation {
    condition     = contains(["seed", "payload"], var.rehearsal_phase)
    error_message = "rehearsal_phase must be `seed` or `payload`."
  }
}

variable "rehearsal_attach_delay_s" {
  description = "(#10138) Seconds the PAYLOAD-phase plaintext attachment is held back after server create (LUKS waits half, rounded down), so the paid rehearsal exercises the bootstrap's bounded attach wait. 0 (default) is the old behaviour; the seed phase sleeps 0. Capped at 240 so a typo cannot burn a paid rehearsal."
  type        = number
  default     = 0

  validation {
    condition     = var.rehearsal_attach_delay_s >= 0 && var.rehearsal_attach_delay_s <= 240
    error_message = "rehearsal_attach_delay_s must be between 0 and 240 seconds."
  }
}
