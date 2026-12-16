# (#13786, epic #12867 step 3, ADR-327 addendum 2026-12-13) THE CI-SSH PRIVILEGED ROOT — custody of the CI SSH key and
# of its Cloudflare Access service token moves out of the main web-platform root and its Tier-A prd_terraform config.
# This root mints a NEW key and token (it does not take over the main root's), stores them only in the narrow Doppler
# project soleur-ci-ssh (config prd), and admits the new token on the existing ssh. Access application by its own
# policy. M2 rolls the public key onto the hosts, M3 cuts the callers over, M4 retires the main root's copies.
#
#   - Applied ONLY by .github/workflows/apply-ci-ssh-key-root.yml (dispatch-only, environment reviewer, allowlist of
#     creates and no-ops, the C2 rotation gate). The main root's push apply excludes this directory.
#   - No output block, no nonsensitive(), no local_file, no local-exec, no provisioner, no terraform_remote_state, no
#     doppler_service_token, no github or hcloud resource: ci-ssh-key-root.test.sh censuses all of them.
#   - Decommission PR A (2026-12-15, ADR-327 addendum): prevent_destroy removed on the 7 guarded resources here so the
#     precondition-checked teardown arm in apply-ci-ssh-key-root.yml can destroy this superseded root; prevent_destroy
#     remains true on cloudflare_zero_trust_access_application.ssh in apps/web-platform/infra/tunnel.tf.
terraform {
  backend "s3" {
    # PARTIAL BACKEND: the bucket arrives at init as -backend-config=bucket=<the loader's privileged bucket>, checked
    # before and after init by the workflow. The state holds the private key and the token secret, so it lives in
    # soleur-terraform-state-privileged, whose bucket-scoped token is Tier-B only (ADR-241 D7, ADR-320).
    # (#13199 P3) THE ENDPOINT IS THE SOLEUR ACCOUNT: the same host, bucket and GIT_DATA_ROOT_STATE_AWS_* pair as
    # git-data-root-key since #14068 (cloudflare_r2_bucket.terraform_state_privileged_soleur). This object is born
    # there and never moves; ci-ssh-key-root.test.sh pins the host equal to git-data-root-key's.
    # A DISTINCT KEY: the key never enters the web-platform state that dozens of plan/apply jobs read.
    key                         = "web-platform/ci-ssh-key-root/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
    # R2 has no conditional writes, so no state lock: the workflow's ci-ssh-key-state concurrency group serializes.
    use_lockfile = false
  }

  # Same constraints as the main root; the lock pins the main root's exact versions.
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4.0"
    }
    doppler = {
      source  = "DopplerHQ/doppler"
      version = "~> 1.21"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
  required_version = ">= 1.7"
}

provider "doppler" {
  doppler_token = var.doppler_token_tf
}

provider "cloudflare" {
  api_token = var.cf_api_token
}
