# Inert literals for the pull_request plan job ONLY (#13461): infra-validation.yml, job `plan`, step
# "Terraform plan" passes this file for the apps/web-platform/infra root. Nothing ever applies these values:
# no apply workflow reads this file, and pr-plan-inert-tfvars.test.sh fails if one starts to.
#
# Placement ruled by the CTO agent, 2026-12-05 (mechanism 3B): a committed file in the census-exempt test
# class (`tests/` directory segment, no credential read shape), instead of environment names in the workflow,
# which would add new rows to the #9294 deploy-channel census.
#
# Precedence: a var file named on the command line outranks the TF_VAR_* environment the step's Doppler
# wrapper injects, so these values win in that job without any --preserve-env change.
#
# NEVER rename this to terraform.tfvars or *.auto.tfvars (or their .json forms). Plan and apply load those
# names automatically from the root, and would push the placeholder webhook secret to the hosts; under tests/,
# `terraform test` loads them. The .gitignore negation names this exact path, so a renamed copy stays ignored.
#
# A green PR plan does NOT validate the real deploy-trio values against server.tf's preconditions: it checks
# these placeholders, so a PR that tightens a precondition can pass here and still refuse at the merge apply.
#
# A new variable with no default that soleur/prd_terraform does not hold needs an inert line here too (F11),
# or the PR plan goes red with "No value for required variable".
#
# Every value is a low-entropy placeholder (shape-valid for server.tf's preconditions), not a credential.

webhook_deploy_secret      = "0000000000prplaceholder00000000000000000000"
webhook_deploy_secret_next = ""
cf_access_client_id        = "00000000000000000000000000000000.placeholder"
cf_access_client_secret    = "0000000000prplaceholder00000000000000000000"
