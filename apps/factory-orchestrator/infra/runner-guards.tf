# Cross-variable preconditions for the factory-runner stages (CTO rulings T15, F7, F8).
# count = 1 always, so the guard is part of every plan of this root (Apply 0 creates it).
# Null-safe length checks use a conditional, not coalesce(var.x, ""): coalesce errors when every
# argument is null or empty, which would fail the plan with a function error instead of the message.

resource "terraform_data" "runner_guard" {
  count = 1

  # No input: the guard never changes after Apply 0, so it adds no row to a stage plan.
  # Preconditions are evaluated on every plan whatever the resource's own changes.
  lifecycle {
    precondition {
      condition     = var.runner_stage == "none" || var.runner_enabled
      error_message = "runner_stage above none requires runner_enabled = true (the stages depend on the unstaged Doppler project, LUKS key and volume)."
    }

    precondition {
      condition     = !var.runner_enabled || length(var.hcloud_token_factory == null ? "" : var.hcloud_token_factory) == 64
      error_message = "runner_enabled requires TF_VAR_hcloud_token_factory: a 64-character token for the factory Hetzner project (soleur-infra-privileged/prd HCLOUD_TOKEN_FACTORY)."
    }

    precondition {
      condition     = local.runner_stage_ordinal < 2 || var.runner_commit_sha != null
      error_message = "runner_stage host or tunnel_up requires runner_commit_sha (committed in runner.auto.tfvars)."
    }

    precondition {
      condition     = local.runner_stage_ordinal < 2 || var.runner_betterstack_ingest_host != null
      error_message = "runner_stage host or tunnel_up requires runner_betterstack_ingest_host (committed in runner.auto.tfvars)."
    }

    precondition {
      condition     = local.runner_stage_ordinal < 2 || length(var.cf_api_token_dns_edit == null ? "" : var.cf_api_token_dns_edit) > 0
      error_message = "runner_stage host or tunnel_up requires TF_VAR_cf_api_token_dns_edit (soleur/prd_terraform CF_API_TOKEN_DNS_EDIT) for the cloudflare.dns alias."
    }
  }
}
