# Ref #9927 item 8. A READ-ONLY Doppler service token for `soleur-inngest/prd`, published as the repo
# secret DOPPLER_TOKEN_INNGEST_FLIP_READ. Its one consumer is the `inngest_host_replace` inherited-done
# preflight in `.github/workflows/apply-web-platform-infra.yml`, which reads INNGEST_CUTOVER_FLIP before a
# host replace (#8252). Until this token existed that read rode on DOPPLER_TOKEN_INNGEST_ARM, a read/write
# token (inngest-arm-write-token.tf), and silently degraded to "SKIPPED" the moment the arm token was gone.
# The preflight now FAILS CLOSED without this token, so the arm token's revoke no longer disables the guard.
#
# NOT the same thing as doppler_service_token.inngest_flip (inngest-host.tf): that one is the ON-HOST
# read/WRITE flip credential, written to /etc/default/inngest-flip and consumed only by
# inngest-cutover-flip.service; it is never published to a github_actions_secret.
#
# What `access = "read"` buys and does not buy. It bounds WRITES. It does not narrow READS: a Doppler token
# is scoped to a config, not to a key, so this token can read every secret in soleur-inngest/prd
# (INNGEST_REDIS_LUKS_KEY, INNGEST_TLS_KEY, INNGEST_SIGNING_KEY, INNGEST_EVENT_KEY and the rest). It is a
# repo-level secret, so it resolves in any workflow on any pushed branch with no reviewer gate. That is the
# repo-wide SECRET-delivery path. It is not the only branch-reachable path: this resource's `.key` (and four
# sibling tokens on the same config) also sits in web-platform/terraform.tfstate, which the Tier-A state
# credentials in soleur/prd_terraform can read from a pull-request job (ADR-241: Tier A is branch-reachable,
# and its residual R2 records that this state is Tier-A readable; ADR-320 is the rule that stops new
# Terraform-minted secrets landing there; eviction tracked in #14331).
#
# Tier-B delivery (#12158, #9927 step D2-3; ADR-241 D2 accepted 2026-12-17). The token moves to a Tier-B
# key of the same name, DOPPLER_TOKEN_INNGEST_FLIP_READ in soleur-infra-privileged/prd, read only by
# main-only jobs bound to the `infra-privileged` environment through .github/actions/infra-credentials.
# The loader withholds every key whose name carries the stem INNGEST_FLIP_READ and delivers the exact name
# only to a job that sets `inngest-flip-read-token: true`. The order is fixed: PR 1 (this output, the
# loader withhold, the relay) merges first; the owner then seeds the Tier-B copy with
# apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh, which refuses to write until main and
# every queued or running Tier-B run carry the withhold; PR 2 opts the consumer in and deletes the repo
# secret below. Until PR 2 the repo secret stays live and the consumer keeps reading it. The Tier-B copy
# is NOT a Terraform doppler_secret: infra-privileged-environment.tf and ADR-241 D3 keep Terraform-held
# values out of the Tier-B carrier, so an owner-gated relay copies it (D3 deviation, accepted until #14331
# closes). No expires_at, like the sibling tokens: an expiry would become a silent fail-closed outage of the
# preflight.
#
# By-reference project/config (not the soleur-inngest / prd string literals), as inngest_arm_write: this
# builds the dependency edge onto doppler_project.inngest and doppler_environment.inngest_prd. Both carry
# prevent_destroy = true, so a teardown of either first needs a reviewed lift of that guard. Once the arm
# token is gone this token is the only per-merge path onto those two parents, so a teardown removes BOTH
# -target lines for this file's resources from the default allow-list first.
#
# Repo-scoped secret, not an environment secret: the Terraform GitHub App cannot write environment secrets
# (the arm token's file records the 403). Residual exposure is the one stated above.
#
# Rotation waits for #14331: a standalone `-replace` writes the new key into the same Tier-A-readable state,
# so it burns nothing (CTO ruling G1); rotate together with the move out of state. The mechanics, when it
# happens: `terraform apply -replace=doppler_service_token.inngest_flip_read
# -target=doppler_service_token.inngest_flip_read -target=github_actions_secret.doppler_token_inngest_flip_read`.
# `-target` selects dependencies, never dependents, so BOTH targets are required for the new key to reach the
# secret in the same apply. Never `-replace` on a PARTIAL apply: that orphans a live key. State holds `.key`
# (Computed + Sensitive) in the R2-backed encrypted tfstate and it cannot be re-read from Doppler; state-loss
# recovery is `-replace` plus revoking the orphan by slug. After the seed, ANY key change (rotation or
# state-loss recovery) leaves the Tier-B copy stale: re-run the relay's write stage, then its verify stage
# (`equal`). Between the seed and PR 2 a stale copy breaks nothing, because the consumer still reads the repo
# secret; PR 2's entry gate re-checks equality (D16). Repair for a dead or missing token is in the runbook
# inngest-server.md, inherited-done section.
#
# autonomy-considered: provider-mint-applied (App auth + doppler_service_token + github repo secret).

resource "doppler_service_token" "inngest_flip_read" {
  project = doppler_project.inngest.name         # by-reference (builds the dep edge; NOT a bare string literal)
  config  = doppler_environment.inngest_prd.slug # by-reference (NOT "prd")
  name    = "inngest-ci-flip-read"               # distinct from inngest-boot, inngest-cutover-arm and the on-host inngest-flip
  access  = "read"
}

# No lifecycle.ignore_changes: a `-replace` rotation of the token must propagate the new key here in the
# same apply (do NOT add ignore_changes = [plaintext_value]).
resource "github_actions_secret" "doppler_token_inngest_flip_read" {
  repository      = "soleur"
  secret_name     = "DOPPLER_TOKEN_INNGEST_FLIP_READ"
  plaintext_value = doppler_service_token.inngest_flip_read.key
}

# Read ONLY by apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh, via
# `terraform output -no-color -raw inngest_flip_read_token` (never `-json`), to copy the key into the
# Tier-B key DOPPLER_TOKEN_INNGEST_FLIP_READ. sensitive = true keeps it out of every plan and apply log
# line. It adds no new state exposure: the value already sits in state as this resource's `.key` (that
# exposure is #14331). Outputs are not `-target`able; the existing
# `-target=doppler_service_token.inngest_flip_read` lets the targeted merge plan record it.
output "inngest_flip_read_token" {
  value     = doppler_service_token.inngest_flip_read.key
  sensitive = true
}
