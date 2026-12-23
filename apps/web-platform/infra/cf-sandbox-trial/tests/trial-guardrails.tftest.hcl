# Offline Terraform guardrail tests for apps/web-platform/infra/cf-sandbox-trial (#9859 Arm D).
# Runs with zero cloud credentials and zero network calls.

run "default_config_within_budget_and_pinned" {
  command = plan

  assert {
    condition     = output.worker_name == "soleur-cf-sandbox-trial"
    error_message = "Default worker_name must be soleur-cf-sandbox-trial."
  }

  assert {
    condition     = output.jurisdiction == "eu"
    error_message = "Default jurisdiction must be eu."
  }

  assert {
    condition     = output.max_instances == 2
    error_message = "Default max_instances must be 2."
  }

  assert {
    condition     = output.worst_case_total_usd <= 50.0
    error_message = "Default worst_case_total_usd must stay <= $50.00."
  }
}

run "reject_non_soleur_account" {
  command = plan

  variables {
    account_id = "00000000000000000000000000000000"
  }

  expect_failures = [
    var.account_id,
  ]
}

run "reject_excess_instances" {
  command = plan

  variables {
    max_instances = 3
  }

  expect_failures = [
    var.max_instances,
  ]
}

run "reject_excess_duration" {
  command = plan

  variables {
    trial_duration_hours = 337
  }

  expect_failures = [
    var.trial_duration_hours,
  ]
}

run "reject_spend_ceiling_breach" {
  command = plan

  variables {
    instance_type        = "standard-1"
    max_instances        = 2
    trial_duration_hours = 336
  }

  expect_failures = [
    terraform_data.trial_worker,
    check.spend_ceiling,
  ]
}

run "reject_live_deploy_without_tokens" {
  command = plan

  variables {
    enable_live_deploy = true
  }

  expect_failures = [
    terraform_data.trial_worker,
  ]
}
