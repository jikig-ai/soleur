# Guard 1 offline twin (ADR-352 D14): one plan per runner stage under mock providers, asserting
# that the planned runner resource instances equal runner-expected-sets.json stage_instances (the
# same committed table scripts/runner-plan-shape.sh reads), that the stage sets only grow on
# every forward step (zero deletes), the runner_guard refusals, the keyless-render property of
# the host replace trigger, and the 32,768-byte base64gzip user_data cap.
#
# mock_provider never runs a provider's configure step, so the null-token behaviour of the real
# hcloud provider and of the cloudflare.dns alias is measured separately by the real-provider
# fixture tests/fixtures/hcloud-null-token (driven by tests/runner-closed-sets.sh, CTO ruling F8).
# Every value below is synthesized.
#
# Runs on the CI pin (Terraform 1.10.5), where a mock value is unknown at plan (override_during arrives
# in 1.11.0). The asserts that need plan-known mock ids (the cloud-init render and its 32,768-byte cap,
# the keyless/real render split, the DNS CNAME to the tunnel) live in tests/tf-1.11/runner-render.tftest.hcl,
# which main.test.sh runs with -test-directory when the local Terraform is 1.11 or newer.

mock_provider "cloudflare" {
  mock_data "cloudflare_zero_trust_organization" {
    defaults = {
      auth_domain = "synthetic-team.cloudflareaccess.com"
    }
  }

  mock_resource "cloudflare_zero_trust_tunnel_cloudflared" {
    defaults = {
      id = "00000000-0000-4000-8000-000000000001"
    }
  }

  mock_resource "cloudflare_zero_trust_access_application" {
    defaults = {
      aud = "synthetic-aud-tag"
    }
  }
}

mock_provider "cloudflare" {
  alias = "dns"
}

mock_provider "doppler" {}
mock_provider "random" {}

mock_provider "hcloud" {
  mock_resource "hcloud_volume" {
    defaults = {
      id = "100000001"
    }
  }
  mock_resource "hcloud_firewall" {
    defaults = {
      id = "100000002"
    }
  }
  mock_resource "hcloud_server" {
    defaults = {
      id = "100000003"
    }
  }
}

variables {
  cf_factory_api_token              = "synthetic-cf-token"
  doppler_token_tf                  = "synthetic-doppler-token"
  worker_origin                     = "https://soleur-factory-orchestrator-staging.soleur.workers.dev"
  factory_supabase_url              = "https://mlwiodleouzwniehynfz.supabase.co"
  factory_supabase_service_role_key = "stub-test-service-role-fixture-00000000"

  # Baseline of every run, whatever stage is committed: a run that needs a stage sets it itself.
  runner_stage                   = "none"
  runner_enabled                 = false
  runner_commit_sha              = null
  runner_betterstack_ingest_host = null
  hcloud_token_factory           = null
  cf_api_token_dns_edit          = null
}

run "stage_none" {
  command = plan

  variables {
    runner_stage   = "none"
    runner_enabled = false
  }

  assert {
    condition = join(",", sort(compact([
      length(cloudflare_dns_record.factory_runner) == 1 ? "cloudflare_dns_record.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_application.factory_runner) == 1 ? "cloudflare_zero_trust_access_application.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_policy.factory_runner) == 1 ? "cloudflare_zero_trust_access_policy.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_service_token.factory_runner) == 1 ? "cloudflare_zero_trust_access_service_token.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0]" : "",
      length(doppler_environment.factory_runner_stg) == 1 ? "doppler_environment.factory_runner_stg[0]" : "",
      length(doppler_project.factory_runner) == 1 ? "doppler_project.factory_runner[0]" : "",
      length(doppler_secret.runner_callback_hmac_secret) == 1 ? "doppler_secret.runner_callback_hmac_secret[0]" : "",
      length(doppler_secret.runner_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_dispatch_hmac_secret[0]" : "",
      length(doppler_secret.runner_luks_key) == 1 ? "doppler_secret.runner_luks_key[0]" : "",
      length(doppler_secret.runner_tunnel_token) == 1 ? "doppler_secret.runner_tunnel_token[0]" : "",
      length(doppler_secret.runner_worker_access_client_id) == 1 ? "doppler_secret.runner_worker_access_client_id[0]" : "",
      length(doppler_secret.runner_worker_access_client_secret) == 1 ? "doppler_secret.runner_worker_access_client_secret[0]" : "",
      length(doppler_secret.runner_worker_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_worker_dispatch_hmac_secret[0]" : "",
      length(hcloud_firewall.factory_runner) == 1 ? "hcloud_firewall.factory_runner[0]" : "",
      length(hcloud_server.factory_runner) == 1 ? "hcloud_server.factory_runner[0]" : "",
      length(hcloud_volume.factory_runner_state) == 1 ? "hcloud_volume.factory_runner_state[0]" : "",
      length(hcloud_volume_attachment.factory_runner_state) == 1 ? "hcloud_volume_attachment.factory_runner_state[0]" : "",
      length(random_id.runner_tunnel_secret) == 1 ? "random_id.runner_tunnel_secret[0]" : "",
      length(random_password.runner_dispatch_hmac_secret) == 1 ? "random_password.runner_dispatch_hmac_secret[0]" : "",
      length(random_password.runner_luks_key) == 1 ? "random_password.runner_luks_key[0]" : "",
      length(terraform_data.runner_host_inputs) == 1 ? "terraform_data.runner_host_inputs[0]" : "",
    ]))) == join(",", sort(jsondecode(file("runner-expected-sets.json")).stage_instances.none))
    error_message = "runner resource instances at runner_stage = none differ from runner-expected-sets.json stage_instances.none."
  }

  assert {
    condition     = length(terraform_data.runner_guard) == 1
    error_message = "runner_guard must exist at every stage (count = 1)."
  }

  assert {
    condition     = cloudflare_workflow.runner_purge.jurisdiction == "eu" && cloudflare_workflow.runner_purge.class_name == "RunnerPurgeWorkflowEntrypoint" && cloudflare_workflow.runner_purge.workflow_name == "soleur-factory-runner-purge-staging"
    error_message = "cloudflare_workflow.runner_purge must be EU-pinned with the RunnerPurgeWorkflowEntrypoint class."
  }

  assert {
    condition = [
      for b in cloudflare_workers_script.factory_orchestrator.bindings : { type = b.type, workflow_name = b.workflow_name, class_name = b.class_name }
      if b.name == "RUNNER_PURGE_WORKFLOW"
    ] == [{ type = "workflow", workflow_name = "soleur-factory-runner-purge-staging", class_name = "RunnerPurgeWorkflowEntrypoint" }]
    error_message = "factory_orchestrator must bind RUNNER_PURGE_WORKFLOW to the purge Workflow, ungated by runner_stage."
  }

  assert {
    condition = length([
      for b in cloudflare_workers_script.factory_orchestrator.bindings : b.name
      if startswith(b.name, "FACTORY_RUNNER_") || b.name == "FACTORY_DISPATCH_MODE"
    ]) == 0
    error_message = "no FACTORY_RUNNER_* or FACTORY_DISPATCH_MODE Worker binding in this PR (#14327 owns the flip)."
  }

  assert {
    condition = length(terraform_data.runner_guard) == 1 && alltrue([
      length(setsubtract(jsondecode(file("runner-expected-sets.json")).stage_instances.none, jsondecode(file("runner-expected-sets.json")).stage_instances.access)) == 0,
      length(setsubtract(jsondecode(file("runner-expected-sets.json")).stage_instances.access, jsondecode(file("runner-expected-sets.json")).stage_instances.host)) == 0,
      length(setsubtract(jsondecode(file("runner-expected-sets.json")).stage_instances.host, jsondecode(file("runner-expected-sets.json")).stage_instances.tunnel_up)) == 0,
    ])
    error_message = "every forward stage must keep every instance of the stage below it (zero deletes on a forward step)."
  }

  assert {
    condition = length(terraform_data.runner_guard) == 1 && alltrue(flatten([
      for s in ["access", "host", "tunnel_up"] : [
        for r in jsondecode(file("runner-expected-sets.json")).sets[s] : r.actions == ["create"]
      ]
    ]))
    error_message = "the forward stage sets (access, host, tunnel_up) may only create."
  }

  assert {
    condition     = length(terraform_data.runner_guard) == 1 && toset([for r in jsondecode(file("runner-expected-sets.json")).sets.access : r.address]) == toset(jsondecode(file("runner-expected-sets.json")).stage_instances.access) && toset([for r in jsondecode(file("runner-expected-sets.json")).sets.host : r.address]) == toset(setsubtract(jsondecode(file("runner-expected-sets.json")).stage_instances.host, jsondecode(file("runner-expected-sets.json")).stage_instances.access)) && toset([for r in jsondecode(file("runner-expected-sets.json")).sets.tunnel_up : r.address]) == toset(setsubtract(jsondecode(file("runner-expected-sets.json")).stage_instances.tunnel_up, jsondecode(file("runner-expected-sets.json")).stage_instances.host))
    error_message = "each forward stage set must create exactly the instances its stage adds."
  }
}

run "stage_access" {
  command = plan

  variables {
    runner_stage         = "access"
    runner_enabled       = true
    hcloud_token_factory = "tok0000000000000000000000000000000000000000000000000000000000000"
  }

  assert {
    condition = join(",", sort(compact([
      length(cloudflare_dns_record.factory_runner) == 1 ? "cloudflare_dns_record.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_application.factory_runner) == 1 ? "cloudflare_zero_trust_access_application.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_policy.factory_runner) == 1 ? "cloudflare_zero_trust_access_policy.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_service_token.factory_runner) == 1 ? "cloudflare_zero_trust_access_service_token.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0]" : "",
      length(doppler_environment.factory_runner_stg) == 1 ? "doppler_environment.factory_runner_stg[0]" : "",
      length(doppler_project.factory_runner) == 1 ? "doppler_project.factory_runner[0]" : "",
      length(doppler_secret.runner_callback_hmac_secret) == 1 ? "doppler_secret.runner_callback_hmac_secret[0]" : "",
      length(doppler_secret.runner_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_dispatch_hmac_secret[0]" : "",
      length(doppler_secret.runner_luks_key) == 1 ? "doppler_secret.runner_luks_key[0]" : "",
      length(doppler_secret.runner_tunnel_token) == 1 ? "doppler_secret.runner_tunnel_token[0]" : "",
      length(doppler_secret.runner_worker_access_client_id) == 1 ? "doppler_secret.runner_worker_access_client_id[0]" : "",
      length(doppler_secret.runner_worker_access_client_secret) == 1 ? "doppler_secret.runner_worker_access_client_secret[0]" : "",
      length(doppler_secret.runner_worker_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_worker_dispatch_hmac_secret[0]" : "",
      length(hcloud_firewall.factory_runner) == 1 ? "hcloud_firewall.factory_runner[0]" : "",
      length(hcloud_server.factory_runner) == 1 ? "hcloud_server.factory_runner[0]" : "",
      length(hcloud_volume.factory_runner_state) == 1 ? "hcloud_volume.factory_runner_state[0]" : "",
      length(hcloud_volume_attachment.factory_runner_state) == 1 ? "hcloud_volume_attachment.factory_runner_state[0]" : "",
      length(random_id.runner_tunnel_secret) == 1 ? "random_id.runner_tunnel_secret[0]" : "",
      length(random_password.runner_dispatch_hmac_secret) == 1 ? "random_password.runner_dispatch_hmac_secret[0]" : "",
      length(random_password.runner_luks_key) == 1 ? "random_password.runner_luks_key[0]" : "",
      length(terraform_data.runner_host_inputs) == 1 ? "terraform_data.runner_host_inputs[0]" : "",
    ]))) == join(",", sort(jsondecode(file("runner-expected-sets.json")).stage_instances.access))
    error_message = "runner resource instances at runner_stage = access differ from runner-expected-sets.json stage_instances.access."
  }

  assert {
    condition     = cloudflare_zero_trust_access_application.factory_runner[0].domain == "factory-runner-staging.soleur.ai" && cloudflare_zero_trust_access_application.factory_runner[0].session_duration == "15m" && cloudflare_zero_trust_access_application.factory_runner[0].service_auth_401_redirect == true
    error_message = "the runner Access application must pin its domain, a 15m session and service_auth_401_redirect."
  }

  assert {
    condition     = cloudflare_zero_trust_access_policy.factory_runner[0].decision == "non_identity"
    error_message = "the runner Access policy must be non_identity."
  }

  assert {
    condition     = hcloud_volume.factory_runner_state[0].size == 10 && hcloud_volume.factory_runner_state[0].location == "hel1" && hcloud_volume.factory_runner_state[0].delete_protection == true && hcloud_volume.factory_runner_state[0].format == null
    error_message = "the state volume must be 10 GB at runner_location with delete_protection and no format."
  }

  assert {
    condition     = doppler_environment.factory_runner_stg[0].slug == "stg" && doppler_project.factory_runner[0].name == "soleur-factory-runner" && doppler_environment.factory_runner_stg[0].project == doppler_project.factory_runner[0].name && doppler_secret.runner_luks_key[0].project == doppler_project.factory_runner[0].name && doppler_secret.runner_luks_key[0].config == doppler_environment.factory_runner_stg[0].slug
    error_message = "the runner Doppler project must be soleur-factory-runner with exactly the stg environment, and the environment and the LUKS secret must name that project (their literal) and config."
  }

  assert {
    condition     = random_password.runner_dispatch_hmac_secret[0].length == 48 && random_password.runner_dispatch_hmac_secret[0].special == false && length(random_password.runner_dispatch_hmac_secret[0].keepers) == 1 && random_password.runner_dispatch_hmac_secret[0].keepers["generation"] == "1"
    error_message = "the runner dispatch HMAC secret must be 48 characters, no specials, keyed only on runner_secret_generation."
  }
}

run "stage_host" {
  command = plan

  variables {
    runner_stage                   = "host"
    runner_enabled                 = true
    hcloud_token_factory           = "tok0000000000000000000000000000000000000000000000000000000000000"
    runner_commit_sha              = "0123456789abcdef0123456789abcdef01234567"
    runner_betterstack_ingest_host = "s000000.eu-central-1a.betterstackdata.com"
    cf_api_token_dns_edit          = "synthetic-dns-edit-token"
  }

  assert {
    condition = join(",", sort(compact([
      length(cloudflare_dns_record.factory_runner) == 1 ? "cloudflare_dns_record.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_application.factory_runner) == 1 ? "cloudflare_zero_trust_access_application.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_policy.factory_runner) == 1 ? "cloudflare_zero_trust_access_policy.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_service_token.factory_runner) == 1 ? "cloudflare_zero_trust_access_service_token.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0]" : "",
      length(doppler_environment.factory_runner_stg) == 1 ? "doppler_environment.factory_runner_stg[0]" : "",
      length(doppler_project.factory_runner) == 1 ? "doppler_project.factory_runner[0]" : "",
      length(doppler_secret.runner_callback_hmac_secret) == 1 ? "doppler_secret.runner_callback_hmac_secret[0]" : "",
      length(doppler_secret.runner_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_dispatch_hmac_secret[0]" : "",
      length(doppler_secret.runner_luks_key) == 1 ? "doppler_secret.runner_luks_key[0]" : "",
      length(doppler_secret.runner_tunnel_token) == 1 ? "doppler_secret.runner_tunnel_token[0]" : "",
      length(doppler_secret.runner_worker_access_client_id) == 1 ? "doppler_secret.runner_worker_access_client_id[0]" : "",
      length(doppler_secret.runner_worker_access_client_secret) == 1 ? "doppler_secret.runner_worker_access_client_secret[0]" : "",
      length(doppler_secret.runner_worker_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_worker_dispatch_hmac_secret[0]" : "",
      length(hcloud_firewall.factory_runner) == 1 ? "hcloud_firewall.factory_runner[0]" : "",
      length(hcloud_server.factory_runner) == 1 ? "hcloud_server.factory_runner[0]" : "",
      length(hcloud_volume.factory_runner_state) == 1 ? "hcloud_volume.factory_runner_state[0]" : "",
      length(hcloud_volume_attachment.factory_runner_state) == 1 ? "hcloud_volume_attachment.factory_runner_state[0]" : "",
      length(random_id.runner_tunnel_secret) == 1 ? "random_id.runner_tunnel_secret[0]" : "",
      length(random_password.runner_dispatch_hmac_secret) == 1 ? "random_password.runner_dispatch_hmac_secret[0]" : "",
      length(random_password.runner_luks_key) == 1 ? "random_password.runner_luks_key[0]" : "",
      length(terraform_data.runner_host_inputs) == 1 ? "terraform_data.runner_host_inputs[0]" : "",
    ]))) == join(",", sort(jsondecode(file("runner-expected-sets.json")).stage_instances.host))
    error_message = "runner resource instances at runner_stage = host differ from runner-expected-sets.json stage_instances.host."
  }

  assert {
    condition     = hcloud_server.factory_runner[0].backups == false && hcloud_server.factory_runner[0].image == "ubuntu-24.04" && hcloud_server.factory_runner[0].server_type == "cpx12" && hcloud_server.factory_runner[0].location == "hel1" && hcloud_server.factory_runner[0].shutdown_before_deletion == true
    error_message = "the runner server must pin ubuntu-24.04, cpx12, hel1, no backups and shutdown_before_deletion."
  }

  assert {
    condition     = cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0].config.ingress[0].service == "http://127.0.0.1:8787" && cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0].config.ingress[0].origin_request.access.required == true && cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0].config.ingress[0].origin_request.access.team_name == "synthetic-team" && cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0].config.ingress[1].service == "http_status:404" && length(cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0].config.ingress) == 2
    error_message = "the tunnel ingress must route the runner host to 127.0.0.1:8787 with origin Access required, then a 404 catch-all."
  }

  assert {
    condition     = cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].config_src == "cloudflare"
    error_message = "the runner tunnel must be remotely managed (config_src = cloudflare)."
  }
}

run "stage_tunnel_up" {
  command = plan

  variables {
    runner_stage                   = "tunnel_up"
    runner_enabled                 = true
    hcloud_token_factory           = "tok0000000000000000000000000000000000000000000000000000000000000"
    runner_commit_sha              = "0123456789abcdef0123456789abcdef01234567"
    runner_betterstack_ingest_host = "s000000.eu-central-1a.betterstackdata.com"
    cf_api_token_dns_edit          = "synthetic-dns-edit-token"
  }

  assert {
    condition = join(",", sort(compact([
      length(cloudflare_dns_record.factory_runner) == 1 ? "cloudflare_dns_record.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_application.factory_runner) == 1 ? "cloudflare_zero_trust_access_application.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_policy.factory_runner) == 1 ? "cloudflare_zero_trust_access_policy.factory_runner[0]" : "",
      length(cloudflare_zero_trust_access_service_token.factory_runner) == 1 ? "cloudflare_zero_trust_access_service_token.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0]" : "",
      length(cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner) == 1 ? "cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0]" : "",
      length(doppler_environment.factory_runner_stg) == 1 ? "doppler_environment.factory_runner_stg[0]" : "",
      length(doppler_project.factory_runner) == 1 ? "doppler_project.factory_runner[0]" : "",
      length(doppler_secret.runner_callback_hmac_secret) == 1 ? "doppler_secret.runner_callback_hmac_secret[0]" : "",
      length(doppler_secret.runner_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_dispatch_hmac_secret[0]" : "",
      length(doppler_secret.runner_luks_key) == 1 ? "doppler_secret.runner_luks_key[0]" : "",
      length(doppler_secret.runner_tunnel_token) == 1 ? "doppler_secret.runner_tunnel_token[0]" : "",
      length(doppler_secret.runner_worker_access_client_id) == 1 ? "doppler_secret.runner_worker_access_client_id[0]" : "",
      length(doppler_secret.runner_worker_access_client_secret) == 1 ? "doppler_secret.runner_worker_access_client_secret[0]" : "",
      length(doppler_secret.runner_worker_dispatch_hmac_secret) == 1 ? "doppler_secret.runner_worker_dispatch_hmac_secret[0]" : "",
      length(hcloud_firewall.factory_runner) == 1 ? "hcloud_firewall.factory_runner[0]" : "",
      length(hcloud_server.factory_runner) == 1 ? "hcloud_server.factory_runner[0]" : "",
      length(hcloud_volume.factory_runner_state) == 1 ? "hcloud_volume.factory_runner_state[0]" : "",
      length(hcloud_volume_attachment.factory_runner_state) == 1 ? "hcloud_volume_attachment.factory_runner_state[0]" : "",
      length(random_id.runner_tunnel_secret) == 1 ? "random_id.runner_tunnel_secret[0]" : "",
      length(random_password.runner_dispatch_hmac_secret) == 1 ? "random_password.runner_dispatch_hmac_secret[0]" : "",
      length(random_password.runner_luks_key) == 1 ? "random_password.runner_luks_key[0]" : "",
      length(terraform_data.runner_host_inputs) == 1 ? "terraform_data.runner_host_inputs[0]" : "",
    ]))) == join(",", sort(jsondecode(file("runner-expected-sets.json")).stage_instances.tunnel_up))
    error_message = "runner resource instances at runner_stage = tunnel_up differ from runner-expected-sets.json stage_instances.tunnel_up."
  }

  assert {
    condition     = toset([doppler_secret.runner_tunnel_token[0].name, doppler_secret.runner_dispatch_hmac_secret[0].name, doppler_secret.runner_callback_hmac_secret[0].name]) == toset(["TUNNEL_TOKEN", "FACTORY_RUNNER_DISPATCH_HMAC_SECRET", "CALLBACK_HMAC_SECRET"])
    error_message = "A3 writes exactly the three runner-config secrets."
  }

  assert {
    condition     = alltrue([for s in [doppler_secret.runner_tunnel_token[0], doppler_secret.runner_dispatch_hmac_secret[0], doppler_secret.runner_callback_hmac_secret[0], doppler_secret.runner_luks_key[0]] : s.project == "soleur-factory-runner" && s.config == "stg"])
    error_message = "every runner-config secret must land in soleur-factory-runner/stg."
  }
}

run "refuse_stage_without_enabled" {
  command = plan

  variables {
    runner_stage   = "access"
    runner_enabled = false
  }

  expect_failures = [terraform_data.runner_guard]
}

run "refuse_enabled_without_hcloud_token" {
  command = plan

  variables {
    runner_stage   = "none"
    runner_enabled = true
  }

  expect_failures = [terraform_data.runner_guard]
}

run "refuse_enabled_with_short_hcloud_token" {
  command = plan

  variables {
    runner_stage         = "none"
    runner_enabled       = true
    hcloud_token_factory = "tok000000000000000000000000000000000000000000000000000000000000"
  }

  expect_failures = [terraform_data.runner_guard]
}

run "refuse_host_without_commit_sha" {
  command = plan

  variables {
    runner_stage                   = "host"
    runner_enabled                 = true
    hcloud_token_factory           = "tok0000000000000000000000000000000000000000000000000000000000000"
    runner_betterstack_ingest_host = "s000000.eu-central-1a.betterstackdata.com"
    cf_api_token_dns_edit          = "synthetic-dns-edit-token"
  }

  expect_failures = [terraform_data.runner_guard, hcloud_server.factory_runner]
}

run "refuse_host_without_ingest_host" {
  command = plan

  variables {
    runner_stage          = "host"
    runner_enabled        = true
    hcloud_token_factory  = "tok0000000000000000000000000000000000000000000000000000000000000"
    runner_commit_sha     = "0123456789abcdef0123456789abcdef01234567"
    cf_api_token_dns_edit = "synthetic-dns-edit-token"
  }

  expect_failures = [terraform_data.runner_guard, hcloud_server.factory_runner]
}

run "refuse_host_without_dns_edit_token" {
  command = plan

  variables {
    runner_stage                   = "host"
    runner_enabled                 = true
    hcloud_token_factory           = "tok0000000000000000000000000000000000000000000000000000000000000"
    runner_commit_sha              = "0123456789abcdef0123456789abcdef01234567"
    runner_betterstack_ingest_host = "s000000.eu-central-1a.betterstackdata.com"
  }

  expect_failures = [terraform_data.runner_guard]
}

run "reject_bad_stage_value" {
  command = plan

  variables {
    runner_stage = "tunnel"
  }

  expect_failures = [var.runner_stage]
}

run "reject_non_eu_location" {
  command = plan

  variables {
    runner_location = "ash"
  }

  expect_failures = [var.runner_location]
}

run "reject_ingest_host_outside_log_region" {
  command = plan

  variables {
    runner_betterstack_ingest_host = "s000000.us-west-2a.betterstackdata.com"
  }

  expect_failures = [var.runner_betterstack_ingest_host]
}

run "reject_ingest_host_with_leading_label" {
  command = plan

  variables {
    runner_betterstack_ingest_host = "evil.s000000.eu-central-1a.betterstackdata.com"
  }

  expect_failures = [var.runner_betterstack_ingest_host]
}

run "reject_ingest_host_with_trailing_label" {
  command = plan

  variables {
    runner_betterstack_ingest_host = "s000000.eu-central-1a.betterstackdata.com.evil.invalid"
  }

  expect_failures = [var.runner_betterstack_ingest_host]
}

run "reject_short_commit_sha" {
  command = plan

  variables {
    runner_commit_sha = "0123456789abcdef"
  }

  expect_failures = [var.runner_commit_sha]
}

run "reject_non_doppler_read_token" {
  command = plan

  variables {
    runner_doppler_read_token = "not-a-service-token"
  }

  expect_failures = [var.runner_doppler_read_token]
}
