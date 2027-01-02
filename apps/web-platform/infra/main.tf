terraform {
  # #13199 P4: Soleur account (ADR-329 amendment)
  backend "s3" {
    bucket                      = "soleur-terraform-state"
    key                         = "web-platform/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
    # R2 does not support S3 conditional writes, so there is NO terraform state
    # lock on this backend. The shared GitHub Actions concurrency group
    # `terraform-apply-web-platform-host` (identical literal in BOTH
    # apply-web-platform-infra.yml and apply-deploy-pipeline-fix.yml) is the SOLE
    # serializer preventing concurrent applies from clobbering this state object
    # (#4844). Do NOT drop that group believing R2 locks — it does not.
    use_lockfile = false
  }

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4.0"
    }
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.49"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
    # Phase 0.3-resolved exact versions (see inngest.tf comment). Bump via
    # `terraform init -upgrade` + commit the lockfile diff.
    doppler = {
      source  = "DopplerHQ/doppler"
      version = "~> 1.21"
    }
    betteruptime = {
      source  = "BetterStackHQ/better-uptime"
      version = "~> 0.20"
    }
    # #8097 / ADR-218 — Better Stack's SECOND provider. `better-uptime` covers
    # monitors/heartbeats/policies and has no Logs-alert resource; `logtail`
    # exposes `logtail_exploration` + `logtail_exploration_alert`, the native
    # per-bucket count alert used by betterstack-logs-alerts.tf. Both share
    # var.betterstack_api_token (a global token; Telemetry read authority
    # GET-probed 200 at plan time). Pin `~> 11.2`: v11.0.0 replaced chart-level
    # variables with per-alert `variable_value`, so nothing below it is usable.
    logtail = {
      source  = "BetterStackHQ/logtail"
      version = "~> 11.2"
    }
    # PR-H (#3244) — github_actions_secret resource for the kb-drift cron
    # workflow's DOPPLER_TOKEN_KB_DRIFT publish. Provider write surface is
    # limited to that one resource type in this root.
    github = {
      source  = "integrations/github"
      version = "~> 6.0"
    }
    # CI SSH keypair generation (see ci-ssh-key.tf) — closes the L7 gap
    # left by PR #4181's L3-only CF Tunnel SSH bridge.
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    # #9168 — supabase_project.prd adoption (supabase-project.tf); manages
    # instance_size via the billing/addons PATCH (provider v1.9+). Pinned to
    # the newest release at least 7 days old at pin time (v1.11.0, released
    # 2026-09-02); do NOT float on latest.
    supabase = {
      source  = "supabase/supabase"
      version = "~> 1.11"
    }
  }
  # >= 1.7, not 1.6: seo-config-rules.tf uses `for_each` inside an `import` block,
  # which landed in Terraform 1.7.0 ("import: for_each can now be used to expand the
  # import block", v1.7.0 CHANGELOG). Plain `import` is 1.5. CI pins 1.10.5 so CI
  # never exercised the floor; an operator on 1.6.x hit a parse error the constraint
  # promised would not happen.
  required_version = ">= 1.7"
}

# (#12867 C-a, F8, #13894 review ruling A) The Sentry root's state, read for the bastion connector-identity DSN;
# bastion-identity.tf holds the why and the count rule. Uses the PR-readable bucket (#14331 PR C) on the same
# Soleur-account R2 endpoint as the backend above (#13199 P4), read with the same Tier-B TF_STATE_AWS_* pair.
data "terraform_remote_state" "sentry" {
  count   = contains(var.tunnel_connector_holders, "bastion") ? 1 : 0
  backend = "s3"
  # #13199 P4: Soleur account (ADR-329 amendment); #14331 PR C: PR-readable bucket
  config = {
    bucket                      = "soleur-terraform-state-pr-readable"
    key                         = "web-platform/sentry/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
  }
}

provider "doppler" {
  doppler_token = var.doppler_token_tf
}

provider "betteruptime" {
  api_token = var.betterstack_api_token
}

# Same credential as `betteruptime` above (#8097 / ADR-218): one global token
# serves both the Uptime and the Telemetry (Logs) APIs.
provider "logtail" {
  api_token = var.betterstack_api_token
}

# PR-H (#3244) — GitHub provider for Actions-secret publishing (kb-drift).
# #4150 + #4144 — switched from PAT auth (var.github_actions_token, deleted) to
# App-installation auth. The soleur-ai App (id 3261325, org-wide installation
# 122213433 on jikig-ai) declares `secrets:write` in its permissions; the
# integrations/github provider exchanges App-credentials for a short-lived
# installation token at each `terraform plan/apply`. Net narrowing vs.
# long-lived PAT. See AGENTS.rules.md hr-github-app-auth-not-pat.
# autonomy-considered: reuse-applied (App credentials already in prd_terraform).
#
# (#8209, ADR-241) THREE AUTH MODES, selected by which variables are non-empty. The
# selector is the CONFIGURATION, not a `tier` variable: Terraform cannot tell a plan
# from an apply, so a mode is chosen by what credentials the caller supplied.
#
#   infra  — `github_infra_app_private_key` set. The dedicated `soleur-infra` App,
#            delivered only through a Tier-B environment secret. This is the mode every
#            apply runs in after the operator sequence completes.
#   token  — `github_plan_actions_credential` set AND no infra key. The PR plan job,
#            which passes the inert literal `placeholder-not-a-token` (#14331). It holds no
#            credential: a `-refresh=false` plan against an empty state makes no GitHub call.
#   legacy — neither set. The soleur-ai App key from `prd_terraform`. This is the BEFORE
#            state and it keeps every consumer working until the operator finishes; after
#            operator step O10 that key resolves to the non-PEM `EVICTED_SEE_ADR_241`
#            sentinel, so only a run that should have used another mode ever reads it.
#
# The `for_each` is the exact COMPLEMENT of the `token` condition, so exactly one of
# `token`/`app_auth` always resolves. That matters because HCL cannot precondition a
# provider, and integrations/github v6 silently falls back to an ambient `GITHUB_TOKEN`
# or `gh auth token` when neither resolves — which would authenticate as whoever the
# runner happens to be rather than failing.
provider "github" {
  owner = "jikig-ai"
  token = var.github_plan_actions_credential != "" && var.github_infra_app_private_key == "" ? var.github_plan_actions_credential : null

  dynamic "app_auth" {
    for_each = var.github_infra_app_private_key != "" || var.github_plan_actions_credential == "" ? [1] : []
    content {
      id = var.github_infra_app_private_key != "" ? var.github_infra_app_id : var.github_app_id
      # 122213433 is the soleur-ai INSTALLATION id on jikig-ai — NOT the App id
      # (3261325). It is a literal because it belongs to the legacy mode only; the
      # infra App's installation id is supplied as a variable from Tier B.
      installation_id = var.github_infra_app_private_key != "" ? var.github_infra_app_installation_id : "122213433"
      pem_file        = var.github_infra_app_private_key != "" ? var.github_infra_app_private_key : var.github_app_private_key
    }
  }
}

provider "hcloud" {
  token = var.hcloud_token
}

provider "cloudflare" {
  api_token = var.cf_api_token

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s vs ~7s v4
  # default) — rides out multi-minute Cloudflare API blips at plan (#10643).
  # v5 renames this trio `max_retries`; carry the budget across a migration.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Separate provider for zone-settings APIs (HSTS / security_header).
# The default cf_api_token lacks Zone Settings:Edit; rather than expanding
# its scope, this alias uses a narrow token that only grants Zone Settings
# on soleur.ai. See cloudflare-settings.tf and #2527.
provider "cloudflare" {
  alias     = "zone_settings"
  api_token = var.cf_api_token_zone_settings

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s vs ~7s v4
  # default) — rides out multi-minute Cloudflare API blips at plan (#10643).
  # v5 renames this trio `max_retries`; carry the budget across a migration.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Separate provider for Cloudflare Rulesets APIs. The default cf_api_token
# holds none of the ruleset permissions; this alias uses a token scoped to
# them on soleur.ai.
#
# The AUTHORITATIVE permission set is the `cf_api_token_rulesets` description
# in variables.tf (the scope ledger) — do not maintain a second enumeration
# here; this list had already drifted two phases behind it. What follows is
# only the phase-to-file consumer mapping. Current consumers:
#   - cache.tf                    (http_request_cache_settings)  — #2542
#   - bot-allowlist.tf            (http_request_firewall_custom) — #2662
#   - seo-rulesets.tf             (http_request_dynamic_redirect; absorbed the
#     2026-05-18 acme-challenge ruleset as Rule 10) — #3296
#   - seo-bulk-redirects.tf       (ACCOUNT-level http_request_redirect +
#     redirect list — needs Account Rulesets:Edit + Account Filter Lists:Edit,
#     the widen tracked in #5092) — #3367
#   - seo-config-rules.tf         (http_config_settings — Email Obfuscation off
#     on the marketing hosts; needed a Config Rules:Edit widen, 2026-07-20 GSC
#     "Not found (404)" on /cdn-cgi/l/email-protection)
#
# Decision rule for the next phase added here: ADR-130. Summary — a permission
# in the SAME API family (the zone/account rulesets endpoints) widens THIS
# token; a distinct API surface (R2 object storage, zone settings) mints a
# narrow alias. The ADR weighs both axes (least-privilege AND the Terraform
# root-var hazard) and records #5092 honestly as a scope ESCALATION to
# account-level rather than as clean supporting precedent. Read it before
# minting or widening — the rule is not "always widen".
provider "cloudflare" {
  alias     = "rulesets"
  api_token = var.cf_api_token_rulesets

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s vs ~7s v4
  # default) — rides out multi-minute Cloudflare API blips at plan (#10643).
  # v5 renames this trio `max_retries`; carry the budget across a migration.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Separate provider for Bot Management APIs. Cloudflare's "Block AI bots"
# feature (which blocks GPTBot/ClaudeBot/CCBot/etc. at the zone edge)
# operates outside the standard WAF phase pipeline — a
# `cloudflare_ruleset` `skip` action in http_request_firewall_custom or
# http_request_firewall_managed does NOT bypass it. The feature is
# controlled by the `ai_bots_protection` field on the bot_management
# endpoint. See cloudflare_bot_management.soleur_ai and #2662.
provider "cloudflare" {
  alias     = "bot_management"
  api_token = var.cf_api_token_bot_management

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s vs ~7s v4
  # default) — rides out multi-minute Cloudflare API blips at plan (#10643).
  # v5 renames this trio `max_retries`; carry the budget across a migration.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Separate provider for Cloudflare R2 (object storage). The default cf_api_token is scoped
# "Tunnel, Access, DNS, Notifications" and lacks Workers R2 Storage:Edit (verified 2026-07-18
# by a live 403 on GET /accounts/<id>/r2/buckets). This alias uses a narrow token scoped to
# Workers R2 Storage:Edit only. Current consumers (all on the legacy account, var.cf_r2_account_id):
#   - workspaces-luks-header.tf (cloudflare_r2_bucket.workspaces_luks_header) — #6649 / #6604
#   - workspaces-luks-header-web.tf (cloudflare_r2_bucket.workspaces_luks_header_web)
#   - infra-privileged-environment.tf (cloudflare_r2_bucket.terraform_state_privileged)
provider "cloudflare" {
  alias     = "r2"
  api_token = var.cf_api_token_r2

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s vs ~7s v4
  # default) — rides out multi-minute Cloudflare API blips at plan (#10643).
  # v5 renames this trio `max_retries`; carry the budget across a migration.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Separate provider for Cloudflare R2 on the SOLEUR account (#13199 P2, ADR-329 amendment
# 2026-12-01). The token var.cf_api_token_r2_soleur carries one policy, Workers R2 Storage
# Write on the Soleur account only (a request for the legacy account is refused, measured
# at mint); the legacy cloudflare.r2 alias above stays on the legacy account for every live
# consumer until its cutover. The state backends are NOT consumers of either alias: each backend
# host is a literal endpoint (Soleur host since #13199 P3/P4). Scope ledger on
# var.cf_api_token_r2_soleur. Current consumer:
#   - r2-soleur-account.tf (the four *_soleur buckets) — #13199 P2, #14331
provider "cloudflare" {
  alias     = "r2_soleur"
  api_token = var.cf_api_token_r2_soleur

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s vs ~7s v4
  # default) — rides out multi-minute Cloudflare API blips at plan (#10643).
  # v5 renames this trio `max_retries`; carry the budget across a migration.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# Separate provider for Cloudflare Pages (ADR-194, #7640). Pages is an ACCOUNT-level
# product reached at /accounts/<id>/pages/projects — a different resource class from the
# zone-scoped rulesets the other aliases use, which is the case ADR-130's decision test
# names as "mint the narrow alias instead" rather than widening an existing token. This
# token carries Account -> Cloudflare Pages -> Edit and no zone permission of any kind.
# Consumers: cf-pages.tf. Full scope ledger lives on var.cf_api_token_pages.
provider "cloudflare" {
  alias     = "pages"
  api_token = var.cf_api_token_pages

  # 5xx retry budget ~7.75min/request (15+30+60+120+120+120s vs ~7s v4
  # default) — rides out multi-minute Cloudflare API blips at plan (#10643).
  # v5 renames this trio `max_retries`; carry the budget across a migration.
  retries     = 6
  min_backoff = 15
  max_backoff = 120
}

# #9168 — Supabase Management API provider, declared for the supabase_project.prd
# adoption (supabase-project.tf). Auth MUST come from the variable, not the
# provider's SUPABASE_ACCESS_TOKEN env fallback: CI injects only TF_VAR_* via
# `doppler run --name-transformer tf-var`, so an env-var-only configuration is
# unauthenticated in the apply job. The variable already exists
# (variables.tf, sourced from Doppler prd_terraform) — no new sensitive var.
#
# `endpoint` is pinned explicitly even though it equals the provider default:
# SUPABASE_API_ENDPOINT is env-overridable, and the access token is an
# ACCOUNT-level PAT — a redirected endpoint is credential exfil (the property
# scripts/lint-supabase-deprecated-endpoints.sh's ARM 2 pins repo-wide).
provider "supabase" {
  access_token = var.supabase_access_token
  endpoint     = "https://api.supabase.com"
}
