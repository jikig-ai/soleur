# Inert literals for the pull_request plan job ONLY (#13461, widened by #14331): scripts/pr-stateless-plan.sh, called by the
# `plan` job of infra-validation.yml, passes this file to both sides of its comparison. Nothing ever applies these values:
# no apply workflow reads this file, and pr-plan-inert-tfvars.test.sh fails if one starts to.
#
# WHAT BELONGS HERE. Every variable of this root without a default, except the ones that the plan job's credentials step
# exports as TF_VAR_*, plus three names with a default: webhook_deploy_secret_next, sentry_dsn (the bastion's preconditions
# want a DSN; its host must equal the one the script gives the Sentry output) and ssh_key_path (the key pair the job makes).
# A new variable without a default needs a line here, or the PR plan goes red with "No value for required variable".
# Never add hcloud_token: a var file outranks TF_VAR_*, so it would replace the job's read-only token.
#
# Placement ruled by the CTO agent, 2026-12-05 (mechanism 3B): a committed file in the census-exempt test
# class (`tests/` directory segment, no credential read shape), instead of environment names in the workflow,
# which would add new rows to the #9294 deploy-channel census.
#
# NEVER rename this to terraform.tfvars or *.auto.tfvars (or their .json forms). Plan and apply load those
# names automatically from the root, and would push the placeholder webhook secret to the hosts; under tests/,
# `terraform test` loads them. The .gitignore negation names this exact path, so a renamed copy stays ignored.
#
# A green PR plan does NOT validate the real values against the root's preconditions: it checks these
# placeholders, so a PR that tightens a precondition can pass here and still refuse at the merge apply.
#
# Every value is a low-entropy placeholder (shape-valid for the root's validations and preconditions), not a credential.
# cf_r2_account_id is the public id of the legacy R2 account, which its validation requires.

admin_ips                       = ["192.0.2.1/32"]
anthropic_api_key_ci            = "sk-ant-placeholder"
bastion_betterstack_logs_token  = "0000000000placeholder0000000000"
betterstack_api_token           = "0000placeholder0000"
betterstack_logs_token          = "0000000000placeholder0000000000"
cf_access_client_id             = "00000000000000000000000000000000.placeholder"
cf_access_client_secret         = "0000000000prplaceholder00000000000000000000"
cf_account_id                   = "00000000000000000000000000000000"
cf_api_token                    = "0000000000prplaceholder00000000000000000"
cf_api_token_bot_management     = "0000000000prplaceholder00000000000000000"
cf_api_token_dns_edit           = "0000000000prplaceholder00000000000000000"
cf_api_token_pages              = "0000000000prplaceholder00000000000000000"
cf_api_token_rulesets           = "0000000000prplaceholder00000000000000000"
cf_api_token_zone_settings      = "0000000000prplaceholder00000000000000000"
cf_notification_email           = "placeholder@placeholder.invalid"
cf_r2_account_id                = "4d5ba6f096b2686fbdd404167dd4e125"
cf_zone_id                      = "00000000000000000000000000000000"
doppler_token                   = "dp.st.0000placeholder0000"
git_data_betterstack_logs_token = "0000000000placeholder0000000000"
kb_drift_operator_founder_id    = "00000000-0000-0000-0000-000000000000"
resend_api_key                  = "0000placeholder0000"
resend_receiving_api_key        = "0000placeholder0000"
sentry_dsn                      = "https://0000placeholder0000@placeholder.invalid/1"
ssh_key_path                    = "/tmp/ci_ssh_key.pub"
supabase_access_token           = "sbp_0000placeholder0000"
webhook_deploy_secret           = "0000000000prplaceholder00000000000000000000"
webhook_deploy_secret_next      = ""
