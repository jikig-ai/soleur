# Offline Terraform guardrail tests for infra/web1-luks-rehearsal (Ref #14081, Gate G1 Layer 2).
# Runs credential-free via mock_provider (zero Hetzner API calls, zero R2 backend access).

mock_provider "hcloud" {
  override_data {
    target = data.hcloud_server_type.rehearsal
    values = {
      architecture = "x86"
    }
  }
}

mock_provider "random" {}
mock_provider "tls" {}

run "default_seed_within_cfo_nte_and_pinned" {
  command = plan

  assert {
    condition     = output.rehearsal_host_name == "soleur-web1-luks-rehearsal-1000000001-seed"
    error_message = "Default rehearsal_host_name must carry soleur-web1-luks-rehearsal- prefix and seed suffix."
  }

  assert {
    condition     = output.rehearsal_volume_name == "soleur-web1-luks-rehearsal-1000000001-luks"
    error_message = "Default rehearsal_volume_name must carry soleur-web1-luks-rehearsal- prefix."
  }

  assert {
    condition     = output.nte_cap_eur == 10.00
    error_message = "NTE cap must be pinned at EUR 10.00."
  }

  assert {
    condition     = output.worst_case_vat_incl_eur > 0 && output.worst_case_vat_incl_eur <= 10.00
    error_message = "Default cpx22 4h rehearsal must stay strictly within EUR 10.00 VAT-inclusive cap."
  }

  assert {
    condition     = hcloud_volume.web1_rehearsal_luks.format == null && hcloud_volume.web1_rehearsal_luks.delete_protection == false
    error_message = "Rehearsal volume must pin format=null and delete_protection=false."
  }

  assert {
    condition     = hcloud_volume_attachment.web1_rehearsal_luks[0].automount == false
    error_message = "Rehearsal volume attachment must pin automount=false."
  }

  assert {
    condition     = alltrue([for r in hcloud_firewall.rehearsal.rule : r.direction == "out"])
    error_message = "Rehearsal firewall must carry outbound rules only (deny-all inbound)."
  }
}

run "cpx32_72h_worst_case_within_cfo_nte" {
  command = plan

  variables {
    server_type = "cpx32"
    max_hours   = 72
  }

  assert {
    condition     = output.worst_case_net_eur > 3.60 && output.worst_case_net_eur < 3.70
    error_message = "72h cpx32 worst-case net draw must match CFO memo schedule (~EUR 3.65)."
  }

  assert {
    condition     = output.worst_case_vat_incl_eur > 4.30 && output.worst_case_vat_incl_eur < 4.50 && output.worst_case_vat_incl_eur <= 10.00
    error_message = "72h cpx32 VAT-inclusive draw must match CFO memo schedule (~EUR 4.39 <= EUR 10.00)."
  }
}

run "detach_step_drops_server_and_keeps_volume" {
  command = plan

  variables {
    attach_server = false
  }

  assert {
    condition     = output.rehearsal_server_id == null
    error_message = "attach_server=false must plan zero rehearsal servers while keeping web1_rehearsal_luks."
  }
}

run "adopt_phase_with_phase_a_digests_passes" {
  command = plan

  variables {
    rehearsal_phase          = "adopt"
    expected_luks_uuid       = "11111111-2222-3333-4444-555555555555"
    expected_header_sha256   = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    expected_sentinel_sha256 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  }

  assert {
    condition     = output.rehearsal_host_name == "soleur-web1-luks-rehearsal-1000000001-adopt"
    error_message = "Adopt phase host name must end with -adopt."
  }
}

run "reject_adopt_phase_without_phase_a_digests" {
  command = plan

  variables {
    rehearsal_phase = "adopt"
  }

  expect_failures = [
    hcloud_server.rehearsal,
  ]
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
    max_hours = 73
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
    rehearsal_run_id = "prod-web1"
  }

  expect_failures = [
    var.rehearsal_run_id,
  ]
}

run "reject_invalid_phase" {
  command = plan

  variables {
    rehearsal_phase = "destroy"
  }

  expect_failures = [
    var.rehearsal_phase,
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

run "reject_excess_volume_size" {
  command = plan

  variables {
    volume_size_gb = 25
  }

  expect_failures = [
    var.volume_size_gb,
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

run "reject_malformed_expected_header_sha256" {
  command = plan

  variables {
    expected_header_sha256 = "not-a-sha256"
  }

  expect_failures = [
    var.expected_header_sha256,
  ]
}
