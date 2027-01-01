# Render twin of tests/runner-stages.tftest.hcl (ADR-352 D14) for Terraform >= 1.11: override_during = plan
# makes the mocked volume, tunnel and Access ids known at plan, so the cloud-init render, its 32,768-byte
# base64gzip cap, the keyless/real render split and the DNS CNAME to the tunnel can be asserted. It sits
# in tests/tf-1.11/, one level below the test files `terraform validate` loads, because the CI pin (1.10.5)
# rejects override_during in any of those; apps/factory-orchestrator/infra/main.test.sh runs it with
# -test-directory=tests/tf-1.11.
# Every value below is synthesized.

mock_provider "cloudflare" {
  mock_data "cloudflare_zero_trust_organization" {
    override_during = plan
    defaults = {
      auth_domain = "synthetic-team.cloudflareaccess.com"
    }
  }

  mock_resource "cloudflare_zero_trust_tunnel_cloudflared" {
    override_during = plan
    defaults = {
      id = "00000000-0000-4000-8000-000000000001"
    }
  }

  mock_resource "cloudflare_zero_trust_access_application" {
    override_during = plan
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
    override_during = plan
    defaults = {
      id = "100000001"
    }
  }
  mock_resource "hcloud_firewall" {
    override_during = plan
    defaults = {
      id = "100000002"
    }
  }
  mock_resource "hcloud_server" {
    override_during = plan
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
}

run "stage_host_render" {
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
    condition     = length(base64gzip(local.runner_cloud_init)) <= 32768
    error_message = "runner-cloud-init.yml must stay under Hetzner's 32,768-byte cap as base64gzip (NFR-2)."
  }

  assert {
    condition     = local.runner_cloud_init == local.runner_cloud_init_keyless && startswith(local.runner_cloud_init_keyless, "#cloud-config\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=UNMINTED\n")
    error_message = "the sentinel arm must render the UNMINTED marker on line 2 and equal the keyless render."
  }

  assert {
    condition     = cloudflare_dns_record.factory_runner[0].proxied == true && cloudflare_dns_record.factory_runner[0].type == "CNAME" && cloudflare_dns_record.factory_runner[0].name == "factory-runner-staging.soleur.ai" && endswith(cloudflare_dns_record.factory_runner[0].content, ".cfargotunnel.com")
    error_message = "the runner DNS record must be a proxied CNAME to the tunnel."
  }
}

run "stage_host_synthetic_token_arm" {
  command = plan

  variables {
    runner_stage                   = "host"
    runner_enabled                 = true
    hcloud_token_factory           = "tok0000000000000000000000000000000000000000000000000000000000000"
    runner_commit_sha              = "0123456789abcdef0123456789abcdef01234567"
    runner_betterstack_ingest_host = "s000000.eu-central-1a.betterstackdata.com"
    cf_api_token_dns_edit          = "synthetic-dns-edit-token"
    runner_doppler_read_token      = "dp.st.stg.SYNTHETICfixtureToken000000000000"
  }

  assert {
    condition     = length(base64gzip(local.runner_cloud_init)) <= 32768
    error_message = "the synthetic-token arm must stay under the 32,768-byte base64gzip cap."
  }

  assert {
    condition     = strcontains(local.runner_cloud_init, "\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=dp.st.stg.SYNTHETICfixtureToken000000000000\n") && !strcontains(local.runner_cloud_init_keyless, "SYNTHETICfixtureToken")
    error_message = "the token must reach only the real render, never the keyless render that feeds the replace trigger."
  }

  assert {
    condition     = replace(local.runner_cloud_init, "dp.st.stg.SYNTHETICfixtureToken000000000000", "UNMINTED") == local.runner_cloud_init_keyless
    error_message = "the real render must differ from the keyless render only by the token, so a re-mint never replaces the host."
  }
}
