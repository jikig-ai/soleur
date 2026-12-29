# Offline Terraform guardrail tests for infra/stage0-cpx32-conformance (Ref #9844, #9859, #14941).
# Runs credential-free via mock_provider (zero Hetzner API calls, zero R2 backend access).

mock_provider "hcloud" {
  override_data {
    target = data.hcloud_server_type.conformance
    values = {
      architecture = "x86"
    }
  }
}

mock_provider "tls" {}

run "default_plan_within_5_usd_nte_and_pinned" {
  command = plan

  assert {
    condition     = output.conformance_host_name == "soleur-stage0-cpx32-1000000001"
    error_message = "Default conformance_host_name must carry soleur-stage0-cpx32- prefix."
  }

  assert {
    condition     = output.nte_cap_usd == 5.00
    error_message = "NTE cap must be pinned at $5.00 USD."
  }

  assert {
    condition     = output.worst_case_vat_incl_usd > 0 && output.worst_case_vat_incl_usd <= 5.00
    error_message = "Default 2h cpx32 conformance must stay strictly within $5.00 USD VAT-inclusive cap."
  }

  assert {
    condition     = hcloud_server.conformance.server_type == "cpx32" && hcloud_server.conformance.location == "hel1" && hcloud_server.conformance.image == "ubuntu-26.04"
    error_message = "Conformance host must pin cpx32, hel1, and ubuntu-26.04."
  }

  assert {
    condition     = length(hcloud_firewall.conformance.rule) > 0 && alltrue([for r in hcloud_firewall.conformance.rule : r.direction == "out"])
    error_message = "Conformance firewall must carry non-empty outbound rules only (deny-all inbound)."
  }
}

run "cpx32_4h_worst_case_within_5_usd_nte" {
  command = plan

  variables {
    max_hours = 4
  }

  assert {
    condition     = output.worst_case_net_eur > 0.19 && output.worst_case_net_eur < 0.21
    error_message = "4h cpx32 worst-case net draw must match hel1 catalog schedule (~EUR 0.195)."
  }

  assert {
    condition     = output.worst_case_vat_incl_usd > 0.25 && output.worst_case_vat_incl_usd <= 0.32 && output.worst_case_vat_incl_usd <= 5.00
    error_message = "4h cpx32 VAT-inclusive USD upper bound must be ~$0.28 <= $5.00."
  }
}

run "reject_disallowed_server_type" {
  command = plan

  variables {
    server_type = "cx33"
  }

  expect_failures = [
    var.server_type,
  ]
}

run "reject_non_hel1_location" {
  command = plan

  variables {
    location = "fsn1"
  }

  expect_failures = [
    var.location,
  ]
}

run "reject_excess_max_hours" {
  command = plan

  variables {
    max_hours = 5
  }

  expect_failures = [
    var.max_hours,
  ]
}

run "reject_zero_max_hours" {
  command = plan

  variables {
    max_hours = 0
  }

  expect_failures = [
    var.max_hours,
  ]
}

run "reject_non_digit_run_id" {
  command = plan

  variables {
    conformance_run_id = "prod-host"
  }

  expect_failures = [
    var.conformance_run_id,
  ]
}

run "reject_non_hex_commit_sha" {
  command = plan

  variables {
    repo_commit_sha = "not-a-40-hex-sha"
  }

  expect_failures = [
    var.repo_commit_sha,
  ]
}

run "reject_unpinned_betterstack_url" {
  command = plan

  variables {
    betterstack_ingest_url = "https://example.invalid/"
  }

  expect_failures = [
    var.betterstack_ingest_url,
  ]
}

run "reject_unsafe_betterstack_token_chars" {
  command = plan

  variables {
    betterstack_logs_token = "tok'$(id)"
  }

  expect_failures = [
    var.betterstack_logs_token,
  ]
}

run "reject_fractional_max_hours" {
  command = plan

  variables {
    max_hours = 1.5
  }

  expect_failures = [
    var.max_hours,
  ]
}

run "reject_non_x86_architecture" {
  command = plan

  override_data {
    target = data.hcloud_server_type.conformance
    values = {
      architecture = "arm"
    }
  }

  expect_failures = [
    hcloud_server.conformance,
  ]
}
