# The CI write path into the isolated `soleur-inngest/prd` Doppler config: the `inngest-cutover` GitHub
# Environment with its deployment policy, and `doppler_service_token.inngest_cutover_write` with its output.
# The file name is historical: it was written for the arm token.
#
# HISTORY OF THE ARM TOKEN (Closes #6369; ADR-100 Decision 6b; dated, not a description of today).
#   2026-07-12  `inngest_arm_write` was the first CI-consumed read/write token into this config. It was minted
#               for the no-SSH cutover writes of `op=arm` in `.github/workflows/cutover-inngest.yml`, and
#               published as the repo secret DOPPLER_TOKEN_INNGEST_ARM.
#   #9927 item 8  `op=arm`, `op=reflush` and `op=luks-cutover` were retired; the inherited-done preflight moved
#               to a read-only token (inngest-flip-read-token.tf).
#   #14686      Its last reader moved to `inngest_cutover_write` (below).
#   #14722      Both blocks were removed from config. The merge apply of that PR destroys them, because their
#               `-target` lines are still in apply-web-platform-infra.yml; the proof is the record on #12158.
#               Until that apply has logged 2 destroyed, the token is live. A later cleanup PR removes the lines.
# Do not declare `inngest_arm_write` again: inngest-host-replace-preflight.test.sh refuses the name in every .tf file.
#
# Blast radius: `access = "read/write"` on `soleur-inngest/prd` ONLY. This project is ISOLATED: a separate
# Doppler root-config project (`doppler_project.inngest`, inngest-host.tf) with no config-inheritance path to
# `soleur/prd`. The write surface is the dedicated inngest host's boot creds and the cutover-flip FSM state.
# A Doppler token is scoped to a config, not to a key, so a write token here also READS every secret in it,
# the armed prod `INNGEST_POSTGRES_URI` included (a session-pooler DSN with direct read/write on the inngest
# Postgres).
#
# Two read/write service tokens are declared on this config: `inngest_cutover_write` (CI, below) and
# `inngest_flip` (on-host, inngest-host.tf; the flip FSM advances INNGEST_CUTOVER_FLIP with it). They are NOT
# the same thing: `inngest_flip` is written to /etc/default/inngest-flip, consumed as an EnvironmentFile only by
# inngest-cutover-flip.service, and is NEVER published to a github_actions_secret. The host-boot token
# `doppler_service_token.inngest` ("inngest-boot") has been READ-ONLY since the replace of 2026-11-11
# (run 43115757996), and `inngest_flip_read` is the read-only token of the host-replace preflight.
#
# By-reference project/config (NOT the soleur-inngest / prd string literals): this builds
# the Terraform dependency edge onto doppler_project.inngest + doppler_environment.inngest_prd,
# matching the host-boot token's by-reference wiring. Consequence: the
# per-merge `-target` of a token in this file is a STANDING transitive path onto the excluded project/env.
# A teardown/re-provision of doppler_project.inngest must be OPERATOR-applied FIRST — else the
# next per-merge CI apply recreates the isolated project unattended. It now ALSO needs a reviewed
# lift of its prevent_destroy first (runbook "Sole-copy protection and key loss", #9879). (Precedent for the
# transitive-edge concern: doppler_service_token.inngest, by-reference; NOT
# doppler_service_token.write, which is a string-literal token with zero edges.)
#
# State storage: `.key` is Computed + Sensitive per the Doppler provider; the value lands in
# the R2-backed encrypted `terraform.tfstate` on create and CANNOT be re-read from the Doppler
# API (same posture as doppler_service_token.write / .inngest / .registry).
#
# Human ack (D5/C4): a workflow_dispatch alone is only repo `actions:write`. The `inngest-cutover` GitHub
# Environment (below) carries a REQUIRED-REVIEWER protection rule, and the op=rollback / op=resume
# jobs declare `environment: inngest-cutover`, so the run is held in "Waiting" for reviewer
# approval BEFORE any step executes — that approval IS the human ack. The write token reaches those jobs
# as a secret OF that environment, which an owner-gated relay writes (see the token below), so no other
# job can read it from GitHub. There is no interactive pre-write value confirmation, by design
# (AC-NOBODY forbids echoing the values).
#
# autonomy-considered: provider-mint-applied (App auth + doppler_service_token + github environment).

# GitHub Environment with a required-reviewer protection rule (D5/C4). The op=rollback and
# op=resume jobs gate on `environment: inngest-cutover`; the reviewer (the operator) must
# approve each dispatch before the environment's secrets resolve. reviewers.users takes
# numeric GitHub user IDs — 54279 = @deruelle (the operator/founder).
resource "github_repository_environment" "inngest_cutover" {
  repository  = "soleur"
  environment = "inngest-cutover"

  reviewers {
    users = [54279]
  }

  # #7695. THE REVIEWER RULE ALONE DOES NOT GATE THE CODE THAT RUNS. `workflow_dispatch` executes
  # the SELECTED REF's workflow and the scripts that workflow sources, and the reviewer prompt
  # shows a branch NAME, not a diff. The destructive `inngest_volume_recut` job added under this
  # environment (later converted into `inngest_backstop_retire` by #8285, which sourced its gate the
  # same way, and deleted by #8285 PR B once the backstop volume was destroyed) sourced BOTH of its
  # guards from `${GITHUB_WORKSPACE}` — so without a branch pin,
  # anyone who can dispatch can point the run at a branch carrying neutered guards and ask the
  # reviewer to approve what reads as a routine recut.
  #
  # Measured 2026-09-03: `gh api repos/jikig-ai/soleur/environments/inngest-cutover` returned
  # `deployment_branch_policy: null`, which the API reads as "every branch may deploy".
  # web-host-birth-environment.tf already carries the full argument for why that is fatal for a
  # gate sourced from the workspace, and already records THIS environment as one of three with a
  # null policy — it was written as a warning about a sibling and is now a defect in the sibling.
  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

# `custom_branch_policies = true` only declares that the environment uses a NAMED LIST; without
# this resource the list is empty, which GitHub treats as "no branch may deploy" — the opposite
# failure from omitting the block, and equally wrong. Both halves are required.
resource "github_repository_environment_deployment_policy" "inngest_cutover_main" {
  repository     = "soleur"
  environment    = github_repository_environment.inngest_cutover.environment
  branch_pattern = "main"
}

# =============================================================================
# #9927 step D2-2 / #12158 — the REPLACEMENT write token for op=rollback and op=resume
# (design arm-token-replacement-design-12158.md; CTO rulings D1, D1b, D1c of 2026-11-06).
# Blast radius and dependency edge: see the header. The name is
# distinct from "inngest-cutover-arm" per D1c. The gain over the arm token was DELIVERY ONLY:
# this key is never published as a github_actions_secret, so it surfaces ONLY as the sensitive
# output below, and the staged relay script
# knowledge-base/project/specs/archive/20261113-090857-feat-one-shot-9927-d2-2-new-write-path/relay-inngest-write-token.sh
# copies it over stdin into the `inngest-cutover` GitHub ENVIRONMENT secret
# DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE — a main-only, required-reviewer-gated environment. The
# rollback and resume ops consume that environment secret (cutover-inngest.yml), narrowing
# delivery from a repo secret resolvable on any pushed branch to a gated environment secret.
#
# THE 403 PRECEDENT. The Terraform GitHub App cannot write ENVIRONMENT secrets: the first apply of the arm token
# failed 403 "Resource not accessible by integration" on `environments/inngest-cutover/secrets/public-key`. It can
# write repo secrets (`github_actions_secret.doppler_token_write` applies cleanly under the same App), and a repo
# secret is readable by a workflow on any pushed branch. Hence the relay here, and repo secrets elsewhere in this root.
#
# This file is never deleted whole — it also defines the
# inngest_cutover environment that still gates op=backup, rollback, resume and archive-stale-apps
# (#12742: gated with no credential step of its own; its write rides the deploy-channel webhook trio).
#
# Rotation / staleness: `terraform apply -replace=doppler_service_token.inngest_cutover_write
# -target=doppler_service_token.inngest_cutover_write` (never without `-target`: that plans the whole
# root and can replace the host) mints a new key and LEAVES THE ENVIRONMENT SECRET STALE. After a
# deliberate -replace, re-run the relay script before re-dispatching op=rollback or op=resume; until then
# the workflow's write-token check refuses, fail closed, with verdict=write_token_stale (empty or rejected
# by Doppler) or verdict=write_token_unverified (the read could not tell). For a refusal nobody caused,
# follow "Recovery order" in the runbook inngest-server.md: replacing the token is its LAST step. Revoke of THIS token: remove this resource,
# the credential step in cutover-inngest.yml and the census name, keep its -target line in
# apply-web-platform-infra.yml until the destroy is proven, then an owner-gated destroy (or `doppler configs tokens revoke`) plus
# `gh secret delete DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE --env inngest-cutover` — record date
# and evidence on #12158. Revisit coverage: follow-through tracker #12738 and
# scripts/followthroughs/inngest-write-token-revisit-12738.sh (the arm-token probe keeps
# watching only the arm token).
resource "doppler_service_token" "inngest_cutover_write" {
  project = doppler_project.inngest.name         # by-reference (builds the dep edge; NOT a bare string literal)
  config  = doppler_environment.inngest_prd.slug # by-reference (NOT "prd")
  name    = "inngest-cutover-write"              # distinct from "inngest-cutover-arm"
  access  = "read/write"
}

# Read ONLY by the staged relay script via `terraform output -raw inngest_cutover_write_token`.
# sensitive = true keeps the key out of every plan/apply log line; the value lands in the
# R2-backed encrypted terraform.tfstate, as the header says (D1c records
# that keeping this key out of state buys nothing while the sibling keys are already there).
output "inngest_cutover_write_token" {
  value     = doppler_service_token.inngest_cutover_write.key
  sensitive = true
}
