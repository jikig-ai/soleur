# apps/web-platform/infra/r2-soleur-account.tf
#
# #13199 P2 (Ref #12931, ADR-329 amendment 2026-12-01): the R2 buckets on the Soleur
# account, the three TARGET buckets of #13199 P2 and one of #14331. All three Terraform state
# buckets in active use now live on the Soleur host: the privileged git-data-root-key state at
# #13199 P3 (into terraform_state_privileged_soleur below), the shared Tier-B-only state roots at
# P4 into `soleur-terraform-state` (bootstrapped OUTSIDE Terraform; a backend bucket cannot live in
# the state it holds; runbooks/r2-soleur-account-move-13199.md), and the two PR-readable roots
# (Sentry and rundevoo) moved from `soleur-terraform-state` into `terraform_state_pr_readable_soleur`
# in #14331 PR C. LUKS header escrow (P5, #14210) and apps/cla-evidence (P6, #14284) have also moved
# onto the Soleur account; only the remaining legacy R2 pins stay on the legacy account until #13199 P7.
#
# THE FOURTH BUCKET, terraform_state_pr_readable_soleur (#14331), has no legacy bucket of the same name. The progress
# entries of ADR-320 say what uses it. No secret that grants write, root or production access may enter it (ADR-320
# decision 1, enforced by the ADR-320 decision 4 gate in test-infra-privileged-tier-census.sh). CTO ruling F12
# (#14331, 2026-12-31): sentry_key.bastion_identity stays in the Sentry root (already branch-readable via the Sentry
# API, #8681; accepted until 2027-03-13, owner deruelle, while a separate PR hardens the bastion replace gate and
# records the residual in ADR-327); the ADR-320 gate allows sentry_key for that single address only. Its
# encryption-posture ledger row records this ruling.
#
# NO doppler_secret AND NO CONSUMER HERE, by design: a consumer lands in its group's own file at
# cutover (r2-soleur-account.test.sh refuses anything but the four buckets in this file).
#
# SAME NAMES AS THE LEGACY BUCKETS, ON PURPOSE. Bucket names are per account, so these do not collide
# with the legacy buckets on the other account, and Terraform keys state on the ADDRESS (the
# `*_soleur` suffix), not on the name. `account_id = var.cf_account_id` is the point of this file,
# not a typo: do NOT "fix" it back to var.cf_r2_account_id.
#
# THE ADDRESSES ARE PERMANENT. `account_id`, `name` and `location` force replacement in cloudflare
# provider 4.52.7 (stringplanmodifier.RequiresReplace in internal/framework/service/r2_bucket/schema.go
# at tag v4.52.7), and prevent_destroy turns that into a plan-time error. A later rename or move is a new
# address plus `moved {}` blocks, with the push-apply -target= list, the encryption-posture ledger rows
# and r2-soleur-account.test.sh edited in the same PR.
#
# ROLLBACK IS FIX-FORWARD, NEVER `git revert`. Reverting #13199 P2 removes the alias, the variable and
# these blocks while the buckets stay in state bound to cloudflare.r2_soleur, so every plan of
# this root, the targeted push apply included, fails with "Provider configuration not present" (and prevent_destroy no longer applies once the
# block is gone). A revert of #14986 alone is quiet: the push apply skips the bucket, and every full plan lists its delete with
# prevent_destroy gone. To stop managing them: keep the alias and the variable, and replace each resource with
# a multi-line `removed` block with `lifecycle { destroy = false }` (template: doppler-write-token.tf).
# Keep the four -target= lines until that forget has applied (a `removed` block is planned only when
# its address is targeted; census Guard 4), and edit the #13199 P2 row of terraform-target-parity.test.ts,
# the encryption-posture ledger rows and r2-soleur-account.test.sh in the same PR. After the token's
# 2027-03-02 expiry, re-mint it first: the forget rides the push-apply plan, which refreshes all four buckets.
#
# WEUR is a PLACEMENT HINT, not a jurisdiction (the workspaces-luks-header.tf paragraph, #7624): these
# buckets sit on Cloudflare's `default` (non-EU-tier) jurisdiction, and custody by Cloudflare, Inc. (US)
# is a Chapter V transfer irrespective of where the bytes rest. cloudflare_r2_bucket in provider 4.52.7 (the pinned
# version) has no `jurisdiction` argument. Do NOT cite these lines as an EU-residency safeguard.
#
# autonomy-considered: provider-mint-applied (cloudflare.r2_soleur alias; its token CF_API_TOKEN_R2_SOLEUR was minted into Tier B before merge, #13199 comment 7358108628).

resource "cloudflare_r2_bucket" "terraform_state_privileged_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-terraform-state-privileged"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_r2_bucket" "terraform_state_pr_readable_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-terraform-state-pr-readable"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_r2_bucket" "workspaces_luks_header_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-workspaces-luks-header"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_r2_bucket" "workspaces_luks_header_web_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-workspaces-luks-header-web"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}
