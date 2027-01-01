# Offline Terraform validation suite for dev-only Supabase staging pin and
# workerd compatibility_flags / compatibility_date pins (Ref #14038).
# Runs credential-free under mock providers with command = plan so prevent_destroy
# resources are never created or destroyed. Note: Validation 1's canonical regex is
# independently mutation-guarded by main.test.sh M46; the URL-shape negative runs
# below provide forward runtime defense if the exact soleur-dev pin is ever widened.

mock_provider "cloudflare" {}
mock_provider "doppler" {}
mock_provider "random" {}

variables {
  cf_factory_api_token              = "dummy"
  doppler_token_tf                  = "dummy"
  worker_origin                     = "https://soleur-factory-orchestrator-staging.soleur.workers.dev"
  factory_supabase_url              = "https://mlwiodleouzwniehynfz.supabase.co"
  factory_supabase_service_role_key = "stub-test-service-role-fixture-00000000"

  # Baseline of every run, whatever stage is committed: a run that needs a stage sets it itself.
  runner_stage                   = "none"
  runner_enabled                 = false
  runner_commit_sha              = null
  runner_betterstack_ingest_host = null
}

run "accept_dev_url_and_sb_secret_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "sb_secret_test_fixture_0000000000000000"
  }

  assert {
    condition = [
      for b in cloudflare_workers_script.factory_orchestrator.bindings : {
        type = b.type
        text = b.text
      }
      if b.name == "FACTORY_SUPABASE_URL"
      ] == [
      {
        type = "plain_text"
        text = "https://mlwiodleouzwniehynfz.supabase.co"
      }
    ]
    error_message = "factory_orchestrator must bind FACTORY_SUPABASE_URL as plain_text pinned to soleur-dev."
  }

  assert {
    condition = [
      for b in cloudflare_workers_script.factory_orchestrator.bindings : {
        type = b.type
        text = b.text
      }
      if b.name == "FACTORY_SUPABASE_SERVICE_ROLE_KEY"
      ] == [
      {
        type = "secret_text"
        text = var.factory_supabase_service_role_key
      }
    ]
    error_message = "factory_orchestrator must bind FACTORY_SUPABASE_SERVICE_ROLE_KEY as secret_text wired to var.factory_supabase_service_role_key."
  }

  assert {
    condition = length([
      for b in cloudflare_workers_script.factory_dispatch_sink.bindings : b.name
      if strcontains(b.name, "SUPABASE")
    ]) == 0
    error_message = "factory_dispatch_sink must not receive any Supabase binding."
  }

  assert {
    condition     = doppler_secret.factory_supabase_url.project == "soleur" && doppler_secret.factory_supabase_url.config == "dev_factory_staging" && doppler_secret.factory_supabase_url.name == "FACTORY_SUPABASE_URL" && doppler_secret.factory_supabase_url.value == "https://mlwiodleouzwniehynfz.supabase.co"
    error_message = "doppler_secret.factory_supabase_url must mirror FACTORY_SUPABASE_URL into soleur/dev_factory_staging."
  }

  assert {
    condition     = doppler_secret.factory_supabase_service_role_key.project == "soleur" && doppler_secret.factory_supabase_service_role_key.config == "dev_factory_staging" && doppler_secret.factory_supabase_service_role_key.name == "FACTORY_SUPABASE_SERVICE_ROLE_KEY" && doppler_secret.factory_supabase_service_role_key.value == var.factory_supabase_service_role_key
    error_message = "doppler_secret.factory_supabase_service_role_key must mirror FACTORY_SUPABASE_SERVICE_ROLE_KEY into soleur/dev_factory_staging."
  }

  assert {
    condition     = cloudflare_workers_script.factory_orchestrator.compatibility_flags == toset(["fetch_redirect_error"])
    error_message = "factory_orchestrator must pin compatibility_flags = [\"fetch_redirect_error\"] so workerd allows outbound fetch({ redirect: \"error\" })."
  }

  assert {
    condition     = cloudflare_workers_script.factory_orchestrator.compatibility_date == "2026-11-01"
    error_message = "factory_orchestrator must keep compatibility_date pinned to 2026-11-01 alongside explicit compatibility_flags."
  }
}

run "accept_dev_url_and_jwt_shape_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "eyJ0000000000.eyJ0000000000.0000000000000000"
  }

  assert {
    condition = [
      for b in cloudflare_workers_script.factory_orchestrator.bindings : b.type
      if b.name == "FACTORY_SUPABASE_SERVICE_ROLE_KEY"
    ] == ["secret_text"]
    error_message = "Legacy JWT-shaped dev key must be accepted and bound as secret_text."
  }
}

run "accept_dev_url_and_32_char_boundary_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "sb_secret_0000000000000000000000"
  }

  assert {
    condition = [
      for b in cloudflare_workers_script.factory_orchestrator.bindings : b.type
      if b.name == "FACTORY_SUPABASE_SERVICE_ROLE_KEY"
    ] == ["secret_text"]
    error_message = "Exact 32-character boundary key must be accepted and bound as secret_text."
  }
}

run "reject_prod_web_supabase_ref" {
  command = plan

  variables {
    factory_supabase_url = "https://ifsccnjhymdmidffkzhl.supabase.co"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_prod_inngest_supabase_ref" {
  command = plan

  variables {
    factory_supabase_url = "https://pigsfuxruiopinouvjwy.supabase.co"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_prod_api_custom_domain" {
  command = plan

  variables {
    factory_supabase_url = "https://api.soleur.ai"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_other_20char_ref" {
  command = plan

  variables {
    factory_supabase_url = "https://0123456789abcdefghij.supabase.co"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_uppercase_dev_ref" {
  command = plan

  variables {
    factory_supabase_url = "https://MLWIODLEOUZWNIEHYNFZ.supabase.co"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_http_scheme" {
  command = plan

  variables {
    factory_supabase_url = "http://mlwiodleouzwniehynfz.supabase.co"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_trailing_slash" {
  command = plan

  variables {
    factory_supabase_url = "https://mlwiodleouzwniehynfz.supabase.co/"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_path_query_fragment" {
  command = plan

  variables {
    factory_supabase_url = "https://mlwiodleouzwniehynfz.supabase.co/rest/v1?x=1#frag"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_explicit_port_443" {
  command = plan

  variables {
    factory_supabase_url = "https://mlwiodleouzwniehynfz.supabase.co:443"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_embedded_userinfo" {
  command = plan

  variables {
    factory_supabase_url = "https://actor@mlwiodleouzwniehynfz.supabase.co"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_subdomain_suffix_spoof" {
  command = plan

  variables {
    factory_supabase_url = "https://mlwiodleouzwniehynfz.supabase.co.evil.com"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_missing_dot_prefix_bypass" {
  command = plan

  variables {
    factory_supabase_url = "https://mlwiodleouzwniehynfzXsupabase.co"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_trailing_fqdn_dot" {
  command = plan

  variables {
    factory_supabase_url = "https://mlwiodleouzwniehynfz.supabase.co."
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_whitespace_and_newline" {
  command = plan

  variables {
    factory_supabase_url = " https://mlwiodleouzwniehynfz.supabase.co\n"
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_empty_url" {
  command = plan

  variables {
    factory_supabase_url = ""
  }

  expect_failures = [var.factory_supabase_url]
}

run "reject_empty_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = ""
  }

  expect_failures = [var.factory_supabase_service_role_key]
}

run "reject_31_char_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "sb_secret_000000000000000000000"
  }

  expect_failures = [var.factory_supabase_service_role_key]
}

run "reject_embedded_space_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "sb_secret_0000000000 000000000000"
  }

  expect_failures = [var.factory_supabase_service_role_key]
}

run "reject_trailing_newline_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "sb_secret_0000000000000000000000\n"
  }

  expect_failures = [var.factory_supabase_service_role_key]
}

run "reject_embedded_tab_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "sb_secret_0000000000\t000000000000"
  }

  expect_failures = [var.factory_supabase_service_role_key]
}

run "reject_non_ascii_nbsp_key" {
  command = plan

  variables {
    factory_supabase_service_role_key = "sb_secret_0000000000\u00a0000000000000"
  }

  expect_failures = [var.factory_supabase_service_role_key]
}
