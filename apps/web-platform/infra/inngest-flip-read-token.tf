# Ref #9927 item 8. A READ-ONLY Doppler service token for `soleur-inngest/prd`. Its one consumer is job
# `inngest_host_replace` in `.github/workflows/apply-web-platform-infra.yml`: the inherited-done preflight
# reads INNGEST_CUTOVER_FLIP with it before a host replace (#8252), and the pre-destroy interlocks list the
# config's names (#13663). The job reads the Tier-B copy (see "Tier-B delivery" below), never a GitHub
# secret. Until this token existed that read rode on DOPPLER_TOKEN_INNGEST_ARM, a read/write token
# (inngest-arm-write-token.tf), and silently degraded to "SKIPPED" the moment the arm token was gone. The
# preflight now FAILS CLOSED without this token, so the arm token's revoke no longer disables the guard.
#
# NOT the same thing as doppler_service_token.inngest_flip (inngest-host.tf): that one is the ON-HOST
# read/WRITE flip credential, written to /etc/default/inngest-flip and consumed only by
# inngest-cutover-flip.service; it is never published to a github_actions_secret.
#
# What `access = "read"` buys and does not buy. It bounds WRITES. It does not narrow READS: a Doppler token
# is scoped to a config, not to a key, so this token can read every secret in soleur-inngest/prd
# (INNGEST_REDIS_LUKS_KEY, INNGEST_TLS_KEY, INNGEST_SIGNING_KEY, INNGEST_EVENT_KEY and the rest). Since the
# merge apply of PR 2 of #12158 destroyed the repo secret (run 51562837430, 2026-12-24), a workflow on a
# pushed branch can no longer resolve it by name. One branch-reachable path to it remains: this resource's `.key` (and the three
# sibling tokens this root declares on the same config) sits in web-platform/terraform.tfstate, which the Tier-A state credentials in soleur/prd_terraform can read from a
# pull-request job (ADR-241: Tier A is branch-reachable, and its residual R2 records that this state is
# Tier-A readable; ADR-320 is the rule that stops new Terraform-minted secrets landing there; eviction
# tracked in #14331).
#
# Tier-B delivery (#12158, #9927 step D2-3; ADR-241 D2 accepted 2026-12-17). The delivered copy is the
# Tier-B key DOPPLER_TOKEN_INNGEST_FLIP_READ in soleur-infra-privileged/prd. Who can read that config is in
# the runbook infra-credential-tiers-8209.md (finding A6). The loader, .github/actions/infra-credentials,
# withholds every key whose name carries the stem INNGEST_FLIP_READ and delivers the exact name only to a
# job that sets `inngest-flip-read-token: true`, which is inngest_host_replace. PR 2 of #12158 opted that
# job in and removed the repo secret that used to be declared in this file. The Tier-B copy is NOT a
# Terraform doppler_secret: infra-privileged-environment.tf and ADR-241 D3 keep Terraform-held values out of
# the Tier-B carrier, so an owner-gated relay,
# apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh, copies the output below (D3 deviation,
# accepted until #14331 closes). No expires_at, like the sibling tokens: an expiry would become a silent
# fail-closed outage of the preflight.
#
# By-reference project/config (not the soleur-inngest / prd string literals), as `inngest_cutover_write`: this
# builds the dependency edge onto doppler_project.inngest and doppler_environment.inngest_prd. Both carry
# prevent_destroy = true, so a teardown of either first needs a reviewed lift of that guard. Several other
# per-merge targets name the same two parents (`grep -n 'doppler_project.inngest' *.tf`), so a teardown first
# removes the `-target=` lines of all of them.
#
# Rotation waits for #14331: a standalone `-replace` writes the new key into the same Tier-A-readable state,
# so it burns nothing (CTO ruling G1); rotate together with the move out of state. The command for a dead or leaked
# token, and how to tell one from a stale copy, are in the runbook inngest-server.md, inherited-done section
# (repair 2). Terraform does not carry a new key to Tier B. After ANY apply that creates or replaces this
# token (a rotation, a state-loss recovery, or a merge apply that re-creates it), run the relay's write
# stage, then its verify stage (`equal`), and only then revoke an orphaned old key by slug. Never `-replace`
# on a PARTIAL apply: that orphans a live key. State holds `.key` and it cannot be re-read from Doppler.
#
# autonomy-considered: provider-mint-applied (doppler_service_token); the Tier-B copy is owner-gated
# (relay).

resource "doppler_service_token" "inngest_flip_read" {
  project = doppler_project.inngest.name         # by-reference (builds the dep edge; NOT a bare string literal)
  config  = doppler_environment.inngest_prd.slug # by-reference (NOT "prd")
  name    = "inngest-ci-flip-read"               # distinct from inngest-boot, inngest-cutover-write and the on-host inngest-flip
  access  = "read"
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
