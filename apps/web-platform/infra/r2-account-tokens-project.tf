# #13623 / ADR-241 D11 - the isolated home of the two account-scoped Cloudflare R2 tokens
# (CF_API_TOKEN_R2_SOLEUR, CF_API_TOKEN_R2) the infra-credentials loader hands to the jobs that
# opt in with `r2-account-tokens: true`.
#
# WHY A PROJECT. Per ADR-241 D3, a separate Doppler project is the only boundary a service token
# cannot cross. A branch config does not isolate (it inherits its root's values; learning
# 2026-07-07); only a separate project does. A token scoped to this project's `prd` root config
# reads these two values and nothing else in Tier B.
#
# WHY THIS FILE HOLDS NO SECRET, NO TOKEN AND NO DATA SOURCE. This root's state is readable by
# the Tier-A backend keys (ADR-241 D3/D4), so a `doppler_secret`, a `doppler_service_token` or a
# `data "doppler_secret(s)"` on this project would put the R2 tokens, or a token that reads them,
# straight back where this project removes them from. The values are operator-supplied and never
# in tfstate: owner step R2-O3 copies them in (runbook infra-credential-tiers-8209.md, "R2 account-
# token project owner steps"), and a follow-up change (PR-B) repoints the loader at
# this project. Census Guard 7 (tests/scripts/test-infra-privileged-tier-census.sh) enforces all
# of this. Same carrier shape as infra-app-project.tf.
#
# Every resource here is in the push apply's `-target=` list (apply-web-platform-infra.yml).
# Nothing reads the project until R2-O3 has populated it and PR-B has merged.

resource "doppler_project" "r2_account_tokens" {
  name = "soleur-r2-account-tokens"
  # Doppler caps `description` at 255 (scripts/lint-doppler-description-length.py).
  description = "#13623 ADR-241 D11: the two account-scoped Cloudflare R2 tokens the infra-credentials loader hands to opted-in jobs, isolated from the rest of Tier B. Operator-supplied; never in tfstate."

  lifecycle {
    # Will hold live copies of the R2 account tokens once R2-O3 populates it.
    prevent_destroy = true
  }
}

# A TF-created project is born bare (no configs); the environment creates the `prd` root
# config the loader's read token will be scoped to.
resource "doppler_environment" "r2_account_tokens_prd" {
  project = doppler_project.r2_account_tokens.name
  slug    = "prd"
  name    = "Production"

  lifecycle {
    prevent_destroy = true
  }
}
