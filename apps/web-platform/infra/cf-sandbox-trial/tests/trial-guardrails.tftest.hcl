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
    condition     = output.worst_case_total_usd > 36.87 && output.worst_case_total_usd < 36.89 && output.worst_case_total_usd <= 50.0
    error_message = "Default worst_case_total_usd must equal $36.88 (0.04 * 2 * 336 + 5 + 5) and stay <= $50.00."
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

run "reject_invalid_worker_name" {
  command = plan

  variables {
    worker_name = "other-worker-name"
  }

  expect_failures = [
    var.worker_name,
  ]
}

run "reject_invalid_instance_type" {
  command = plan

  variables {
    instance_type = "standard-4"
  }

  expect_failures = [
    var.instance_type,
  ]
}

run "reject_zero_instances" {
  command = plan

  variables {
    max_instances = 0
  }

  expect_failures = [
    var.max_instances,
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

run "reject_invalid_sleep_after" {
  command = plan

  variables {
    sleep_after = "60m"
  }

  expect_failures = [
    var.sleep_after,
  ]
}

run "reject_invalid_jurisdiction" {
  command = plan

  variables {
    jurisdiction = "fedramp"
  }

  expect_failures = [
    var.jurisdiction,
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

run "reject_live_deploy_missing_control_token" {
  command = plan

  variables {
    enable_live_deploy = true
    cf_api_token       = "synthetic-cf-token"
  }

  expect_failures = [
    terraform_data.trial_worker,
  ]
}

run "reject_live_deploy_missing_cf_token" {
  command = plan

  variables {
    enable_live_deploy  = true
    trial_control_token = "synthetic-control-token"
  }

  expect_failures = [
    terraform_data.trial_worker,
  ]
}
