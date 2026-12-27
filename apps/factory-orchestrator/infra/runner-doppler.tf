# Unstaged (runner_enabled), host-lifetime: the runner's own Doppler project with exactly one
# environment, `stg`, and the LUKS key (ADR-352 D14). All prevent_destroy: a replaced LUKS key
# would rotate the Doppler copy while the volume stays keyed to the old value, and the next boot
# would fail closed on unreadable data. Decommission is two applies of committed diffs (runbook
# section 7.3).
#
# ADR-352 D2: no doppler_service_token resource and no doppler_secret(s) data source exist in
# this root (Guard 3, decided by `terraform graph` in tests/runner-closed-sets.sh). The host's
# read token is minted outside Terraform by scripts/mint-runner-read-token.sh.
#
# The environment and every secret in the project name it by the literal "soleur-factory-runner"
# (= local.runner_doppler_project), not `doppler_project.factory_runner[0].name`: the narrow-D11
# census (tests/scripts/test-infra-privileged-tier-census.sh G7c/G7k) admits a doppler_* resource's
# `project` only as a literal or an unindexed Doppler reference, and these resources are count-gated.
# The environment keeps its order on the project through depends_on; each secret through its
# `config` reference. tests/runner-closed-sets.sh pins the literal to the local.

resource "doppler_project" "factory_runner" {
  count = local.runner_unstaged_count

  name        = local.runner_doppler_project
  description = "factory-runner staging host secrets (ADR-352)"

  lifecycle {
    prevent_destroy = true
  }
}

resource "doppler_environment" "factory_runner_stg" {
  count = local.runner_unstaged_count

  project = "soleur-factory-runner"
  name    = "Staging"
  slug    = local.runner_doppler_config

  depends_on = [doppler_project.factory_runner]

  lifecycle {
    prevent_destroy = true
  }
}

resource "random_password" "runner_luks_key" {
  count = local.runner_unstaged_count

  length  = 64
  special = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "doppler_secret" "runner_luks_key" {
  count = local.runner_unstaged_count

  project = "soleur-factory-runner"
  config  = doppler_environment.factory_runner_stg[0].slug
  name    = "RUNNER_LUKS_KEY"
  value   = random_password.runner_luks_key[0].result

  lifecycle {
    prevent_destroy = true
  }
}
