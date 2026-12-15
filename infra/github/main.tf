# Backend mirrors apps/web-platform/infra/sentry/main.tf -- same R2 bucket,
# distinct state key so this root and the per-app roots never share locks
# (R2 has no S3 conditional writes; use_lockfile = false).
terraform {
  # #13199 P4: Soleur account (ADR-329 amendment)
  backend "s3" {
    bucket                      = "soleur-terraform-state"
    key                         = "github/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
    use_lockfile                = false # R2 does not support S3 conditional writes
  }
}

# Provider auth: App-installation auth via the soleur-ai App (id 3261325,
# org-wide installation 122213433 on jikig-ai). The integrations/github
# provider exchanges App credentials for a short-lived installation token at
# each `terraform plan/apply`. Migrated from PAT auth (the eliminated
# `gh_token` variable) in #4384 per AGENTS.rules.md hr-github-app-auth-not-pat,
# mirroring the apps/web-platform/infra/main.tf:72-79 pattern landed by #4144.
# App credentials live in Doppler `prd_terraform` as GITHUB_APP_ID +
# GITHUB_APP_PRIVATE_KEY; rotation is App-side only. The App MUST have
# Administration:Write permission (required for ruleset writes); verify at
# https://github.com/organizations/jikig-ai/settings/installations/122213433
# if a plan errors with 401 "Resource not accessible by integration".
provider "github" {
  owner = "jikig-ai"
  token = var.github_plan_actions_credential != "" && var.github_infra_app_private_key == "" ? var.github_plan_actions_credential : null

  # (#8209, ADR-241) Three auth modes, selected by which variables are non-empty:
  # INFRA (github_infra_app_private_key set) is the Tier-B `soleur-infra` App and the
  # mode every apply runs in after the operator sequence; TOKEN
  # (github_plan_actions_credential set, no infra key) is the PR plan job's own
  # read-only `github.token`; LEGACY (neither) is the soleur-ai key from prd_terraform,
  # the BEFORE state that keeps this merge safe. The `for_each` is the exact complement
  # of the `token` condition so exactly one always resolves -- integrations/github v6
  # otherwise falls back to an ambient GITHUB_TOKEN/`gh auth token`, authenticating as
  # whoever the runner happens to be instead of failing. Full rationale:
  # apps/web-platform/infra/main.tf, the same block.
  dynamic "app_auth" {
    for_each = var.github_infra_app_private_key != "" || var.github_plan_actions_credential == "" ? [1] : []
    content {
      id = var.github_infra_app_private_key != "" ? var.github_infra_app_id : var.github_app_id
      # 122213433 is the soleur-ai INSTALLATION id on jikig-ai, not the App id
      # (3261325). Literal because it belongs to the legacy mode only.
      installation_id = var.github_infra_app_private_key != "" ? var.github_infra_app_installation_id : "122213433"
      pem_file        = var.github_infra_app_private_key != "" ? var.github_infra_app_private_key : var.github_app_private_key
    }
  }
}
