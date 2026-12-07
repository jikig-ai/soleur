# #12867 PR B: the bastion's derived jump locals (bastion.tf). bastion_jump_targets is every var.web_hosts private_ip
# plus git-data's, sorted; bastion_ssh_source_ip is the one tunnel_connector holder (the web_hosts validation holds
# that to exactly one, which is what keeps one() from ever seeing two). The hcloud_server.bastion precondition
# refuses a target equal to the bastion's own address. bastion-jump-inputs.lock records the default values;
# bastion.test.sh JUMP holds the lock equal to what bastion-lint.py derives from variables.tf and git-data.tf.
#
# Run: terraform -chdir=apps/web-platform/infra test -filter=tests/bastion-jump-locals.tftest.hcl
# (after `terraform init -backend=false`). infra-validation.yml runs every tests/*.tftest.hcl.
#
# The mock and variable blocks are web-hosts-eu-pin.tftest.hcl's (each test file is self-contained); read the
# reasons for each override there. Lists compare through jsonencode (sort() returns a list, a literal is a tuple).
#
# Each run sets jump_holder = "web-a": var.jump_holder must be a var.web_hosts key or "bastion" (#12867 J-a, T3), and
# these fixtures key their hosts web-a/web-b/web-c, so the web-1 default would fail that validation, not the rows here.

mock_provider "cloudflare" {}
mock_provider "hcloud" {
  # #6570: hcloud_server.git_data carries a lifecycle.precondition asserting
  # `data.hcloud_server_type.git_data.architecture` matches the arch derived from
  # var.git_data_server_type. `mock_provider` synthesizes a RANDOM STRING for every
  # computed attribute it is not told about, so the precondition compares "amd64"
  # against e.g. "qq64nr49" and fails EVERY run block in this file — a failure that
  # has nothing to do with the var.web_hosts validation under test, and whose error
  # text ("Hetzner reports architecture=qq64nr49") actively misdirects, since no
  # Hetzner call happened at all.
  #
  # Pin it to the value the real catalog returns for the cpx22 default. This is the
  # arch the derivation must agree with, so the override keeps the precondition
  # meaningful here rather than disabling it: flip the default to a `cax*` type and
  # this file goes red, which is the correct signal.
  #
  # (STALE AS OF #7309 — corrected below.) This used to read: "zot-registry.tf reads
  # the same data source but consumes only `.memory`, which a synthesized number
  # satisfies harmlessly — git-data is the first assertion in this root on a mocked
  # STRING attribute, which is why no prior test needed this."
  #
  # #7309 back-filled the ADR-068 D7 wrong-arch precondition onto hcloud_server.registry
  # (it was the only host in this root without one, on the sole pull path). That makes
  # zot-registry.tf the SECOND assertion on a mocked STRING attribute, so it needs the
  # same override for the same reason — and CI proved it by failing with
  # "Hetzner reports architecture=5xqx4f82", the misdirecting text this comment warns
  # about, on the very run that introduced the precondition.
  override_data {
    target = data.hcloud_server_type.git_data
    values = {
      architecture = "x86"
    }
  }

  override_data {
    target = data.hcloud_server_type.registry
    values = {
      architecture = "x86"
    }
  }

  # #12866: bastion.tf carries the same x86 precondition, so it is the THIRD mocked STRING
  # assertion. CI failed on it exactly as #7309 predicts ("Hetzner reports architecture=mg989s7r").
  override_data {
    target = data.hcloud_server_type.bastion
    values = {
      architecture = "x86"
    }
  }
}
mock_provider "random" {}
mock_provider "doppler" {}
mock_provider "betteruptime" {}
mock_provider "github" {
  # #8754: web-host-birth-environment.tf adopts the live deployment policy with an
  # unconditional `import` block. That import goes through this MOCKED default provider,
  # and Terraform refuses it ("Invalid import request: Cannot import resources from mock
  # providers", measured on 1.9.8), failing every run block here. The seo_config import
  # below behaves differently only because it names the unmocked `cloudflare.rulesets`
  # alias, which reads the real API. Overriding the import target keeps this file
  # credential-free. Remove with the import (#9060).
  override_resource {
    target = github_repository_environment_deployment_policy.web_platform_infra_apply_main_adopted
  }
}
mock_provider "tls" {}
mock_provider "supabase" {
  # #9168: supabase-project.tf adopts the live prd project with an unconditional
  # `import` block — the same shape as the github adoption above. `mock_provider`
  # does NOT mock `import` blocks, and leaving the provider unmocked would run the
  # import read against the real Management API with the dummy
  # supabase_access_token below, failing every run block on a credential error in
  # a credential-free suite. Overriding the import target keeps the file
  # credential-free. Remove with the import (the #9168 follow-up PR deletes the
  # one-time import block post-apply).
  override_resource {
    target = supabase_project.prd
  }
}

# Dummy values for the module's required (no-default) variables — terraform test
# requires every required variable be set before it evaluates var.web_hosts's
# validation, even though validation fails before any provider/resource planning.
# None of these are used by the validation under test; they only satisfy the
# required-variable check. web_hosts is overridden per run block below.
variables {
  admin_ips = ["203.0.113.1"]

  # Pinned to the legacy account by variables.tf (CTO ruling D8): any other value fails every run.
  cf_r2_account_id      = "4d5ba6f096b2686fbdd404167dd4e125"
  betterstack_api_token = "dummy"
  # Length-bearing, not "dummy": modules/git-data-userdata/variables.tf validates this is a
  # real ingest token, because an empty or stub value renders `BETTERSTACK_LOGS_TOKEN=` and
  # darkens eight of the nine git-data boot stages on a HASH-VALID boot (#7460).
  betterstack_logs_token = "stub-NOT-A-REAL-TOKEN-000000000000"
  # (#13157) the bastion's own source token: the same every-run-block resolution reason as
  # git-data's directly below (a new no-default variable fails every run block).
  bastion_betterstack_logs_token = "stub-NOT-A-REAL-BASTION-TOKEN-000"
  # (#7772) git-data's own source token. Same length-bearing rationale as the shared sibling
  # directly above — it feeds the SAME module validation. It needs a value here for a reason
  # `terraform validate` cannot surface: a run block resolves EVERY root variable before it
  # evaluates anything, so a new no-default variable fails all three run blocks with
  # "No value for required variable" while validate stays green. Measured on this branch.
  git_data_betterstack_logs_token = "stub-NOT-A-REAL-GIT-DATA-TOKEN-000"
  cf_access_client_id             = "0123456789012345678901234567890123456789.access"
  cf_access_client_secret         = "0123456789012345678901234567890123456789012345678901234567890123"
  cf_account_id                   = "0123456789abcdef0123456789abcdef"
  cf_api_token                    = "0123456789012345678901234567890123456789"
  cf_api_token_bot_management     = "0123456789012345678901234567890123456789"
  cf_api_token_dns_edit           = "0123456789012345678901234567890123456789"
  cf_api_token_r2                 = "0123456789012345678901234567890123456789"
  cf_api_token_r2_soleur          = "0123456789012345678901234567890123456789"
  cf_api_token_pages              = "0123456789012345678901234567890123456789"
  cf_api_token_rulesets           = "0123456789012345678901234567890123456789"
  cf_api_token_zone_settings      = "0123456789012345678901234567890123456789"
  cf_notification_email           = "ops@example.com"
  cf_zone_id                      = "0123456789abcdef0123456789abcdef"
  doppler_token                   = "dp.st.prd.testdummy" # #7095: must satisfy the shape precondition
  doppler_token_tf                = "dummy"
  github_app_id                   = "12345"
  github_app_private_key          = "dummy"
  hcloud_token                    = "dummy"
  kb_drift_operator_founder_id    = "00000000-0000-0000-0000-000000000000"
  resend_api_key                  = "dummy"
  resend_receiving_api_key        = "dummy"
  supabase_access_token           = "dummy"
  anthropic_api_key_ci            = "sk-ant-test-ci-dummy" # #8505: must satisfy the sk-ant- validation
  webhook_deploy_secret           = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
  # command=plan evaluates file(var.ssh_key_path) (hcloud_ssh_key.default). The
  # default ~/.ssh/id_ed25519.pub does not exist in CI, so point at a committed
  # fixture (content is irrelevant — the hcloud provider is mocked). Path is
  # CWD-relative (terraform test runs from the infra dir in CI + locally).
  ssh_key_path = "tests/dummy-id_ed25519.pub"
}

# The default run reads bastion-jump-inputs.lock rather than restating its addresses, so the lock stays the one
# recorded copy of the default set (web-hosts-generic.test.sh ratchets web-1's literals). The other runs use their own
# keys and addresses: only the derivation is under test there, and a bastion-targeted plan reads no web host by key.

run "jump_locals_default" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  assert {
    condition     = join(" ", local.bastion_jump_targets) == trimspace(regex("(?m)^jump_targets (.+)$", file("bastion-jump-inputs.lock"))[0])
    error_message = "The default jump set must equal bastion-jump-inputs.lock's jump_targets (every web host plus git-data, sorted)."
  }
  assert {
    condition     = local.bastion_ssh_source_ip == trimspace(regex("(?m)^ssh_source_ip (.+)$", file("bastion-jump-inputs.lock"))[0])
    error_message = "The default ssh source must equal bastion-jump-inputs.lock's ssh_source_ip (the tunnel_connector holder)."
  }
}

run "jump_locals_follow_a_third_web_host" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    jump_holder = "web-a"
    web_hosts = {
      "web-a" = { location = "hel1", private_ip = "10.0.1.13", lb_weight = 1, luks_monitor_profile = "primary" }
      "web-b" = { location = "hel1", private_ip = "10.0.1.14", server_type = "cpx22", lb_weight = 1 }
      "web-c" = { location = "hel1", private_ip = "10.0.1.15", tunnel_connector = true }
    }
  }
  assert {
    condition     = jsonencode(local.bastion_jump_targets) == jsonencode(["10.0.1.13", "10.0.1.14", "10.0.1.15", "10.0.1.20"])
    error_message = "Every web host must join the jump set (sorted, git-data included)."
  }
  assert {
    condition     = local.bastion_ssh_source_ip == "10.0.1.15"
    error_message = "The ssh source must follow the tunnel_connector flag."
  }
}

run "reject_zero_connectors" {
  command = plan
  variables {
    jump_holder = "web-a"
    web_hosts = {
      "web-a" = { location = "hel1", private_ip = "10.0.1.13", lb_weight = 1, luks_monitor_profile = "primary" }
      "web-b" = { location = "hel1", private_ip = "10.0.1.14", server_type = "cpx22", lb_weight = 1 }
    }
  }
  expect_failures = [var.web_hosts]
}

run "reject_two_connectors" {
  command = plan
  variables {
    jump_holder = "web-a"
    web_hosts = {
      "web-a" = { location = "hel1", private_ip = "10.0.1.13", lb_weight = 1, luks_monitor_profile = "primary", tunnel_connector = true }
      "web-b" = { location = "hel1", private_ip = "10.0.1.14", server_type = "cpx22", lb_weight = 1, tunnel_connector = true }
    }
  }
  expect_failures = [var.web_hosts]
}

# A target can only be a web host or git-data, so this also trips the older bastion_private_ip distinctness
# precondition on the same resource: the run proves the plan refuses, not which of the two conditions fired.
run "reject_a_target_equal_to_the_bastion" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    jump_holder = "web-a"
    web_hosts = {
      "web-a" = { location = "hel1", private_ip = "10.0.1.13", lb_weight = 1, luks_monitor_profile = "primary" }
      "web-b" = { location = "hel1", private_ip = "10.0.1.14", server_type = "cpx22", lb_weight = 1, tunnel_connector = true }
      "web-c" = { location = "hel1", private_ip = "10.0.1.70" }
    }
  }
  expect_failures = [hcloud_server.bastion]
}
