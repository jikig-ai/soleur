# #12867 PR B: the bastion's derived jump locals (bastion.tf). bastion_jump_targets is every var.web_hosts private_ip
# plus git-data's, sorted; bastion_ssh_source_ip is the address of the one web-host member of
# var.tunnel_connector_holders (#12867 C-a, F11: the variable's validation holds the set to exactly one element other
# than "bastion", which is what keeps one() from ever seeing two). The hcloud_server.bastion precondition refuses a
# target equal to the bastion's own address. bastion-jump-inputs.lock records the default values; bastion.test.sh
# JUMP holds the lock equal to what bastion-lint.py derives from variables.tf and git-data.tf.
#
# (#12867 C-a, F11, F15) The holder set: the validation rows (reject_bastion_alone, reject_two_web_holders, ...) fail
# on var.tunnel_connector_holders itself; the membership and holder rules are preconditions on BOTH the tunnel config
# and hcloud_server.bastion (a validation does not fire under a -target that misses the variable, F15), so
# reject_unknown_web_key expects both. local.bastion_connector_origins equals bastion-connector-origins.lock for the
# committed jump holder here; bastion-origins-holder-swap.test.sh proves it with the holder rewritten to bastion.
#
# Run: terraform -chdir=apps/web-platform/infra test -filter=tests/bastion-jump-locals.tftest.hcl
# (after `terraform init -backend=false`). infra-validation.yml runs every tests/*.tftest.hcl.
#
# The mock and variable blocks are web-hosts-eu-pin.tftest.hcl's (each test file is self-contained); read the
# reasons for each override there. Lists compare through jsonencode (sort() returns a list, a literal is a tuple).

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
  # (#13894 ruling A) A synthesized web-platform DSN, so the bastion identity precondition has a project and an
  # ingest host to compare against.
  sentry_dsn = "https://fixturewebkey0@o1.ingest.de.sentry.io/111"
}

# (#13894 ruling A) The Sentry root's state, read by bastion-identity.tf only while bastion is a holder. Synthesized:
# a separate project (222) on the web DSN's ingest host. Runs below override it to prove each refusal.
override_data {
  target = data.terraform_remote_state.sentry
  values = {
    outputs = { bastion_identity_dsn = "https://fixtureidkey0@o1.ingest.de.sentry.io/222" }
  }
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
    error_message = "The default ssh source must equal bastion-jump-inputs.lock's ssh_source_ip (the web-host connector holder)."
  }
  assert {
    condition     = local.bastion_tunnel_connector == true
    error_message = "The committed holder set includes bastion (C-b flips the bastion's connector on)."
  }
}

# (F15) The origins for the committed jump holder equal the lock, line for line (comments and blanks dropped).
run "connector_origins_equal_the_lock" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  assert {
    condition     = jsonencode(local.bastion_connector_origins) == jsonencode([for l in split("\n", file("bastion-connector-origins.lock")) : trimspace(l) if trimspace(l) != "" && !startswith(trimspace(l), "#")])
    error_message = "local.bastion_connector_origins must equal bastion-connector-origins.lock (sorted <ip>:<port> lines) for the committed jump holder."
  }
}

# (#12868 PR 1) The probe's start rule protects the origin the tunnel's deploy. route dials, and that origin is a row.
run "deploy_origin_equals_the_tunnel_route" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
  }
  assert {
    condition     = "https://${local.bastion_deploy_origin}" == local.tunnel_origin_deploy && contains(local.bastion_connector_origins, local.bastion_deploy_origin)
    error_message = "local.bastion_deploy_origin must be local.tunnel_origin_deploy without its scheme, and one of local.bastion_connector_origins (#12868)."
  }
}

# (F7) The census's expected count is the committed holder set's size.
# (#13918) Read as strictly as connector_holders_expected reads it: one data line (comments and blanks dropped), n from 1
# to 9999 with no leading zero; a second data line fails one(). bastion.test.sh lifts this left side and runs it on
# malformed locks.
run "holders_count_equals_the_lock" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  assert {
    condition     = tonumber(regex("^tunnel_connector_holders ([1-9][0-9]{0,3})$", one([for l in split("\n", file("tunnel-connector-holders.lock")) : l if can(regex("^\\s*[^#\\s]", l))]))[0]) == length(var.tunnel_connector_holders)
    error_message = "tunnel-connector-holders.lock's tunnel_connector_holders <n> must equal length(var.tunnel_connector_holders)."
  }
}

run "jump_locals_follow_a_third_web_host" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    web_hosts = {
      "web-3" = { location = "hel1", private_ip = "10.0.1.13", lb_weight = 1, luks_monitor_profile = "primary" }
      "web-4" = { location = "hel1", private_ip = "10.0.1.14", server_type = "cpx22", lb_weight = 1 }
      "web-5" = { location = "hel1", private_ip = "10.0.1.15" }
    }
    tunnel_connector_holders = ["web-5"]
  }
  assert {
    condition     = jsonencode(local.bastion_jump_targets) == jsonencode(["10.0.1.13", "10.0.1.14", "10.0.1.15", "10.0.1.20"])
    error_message = "Every web host must join the jump set (sorted, git-data included)."
  }
  assert {
    condition     = local.bastion_ssh_source_ip == "10.0.1.15"
    error_message = "The ssh source must follow the holder set's web-host member."
  }
  assert {
    condition     = jsonencode(local.bastion_connector_origins) == jsonencode(["10.0.1.13:9443", "10.0.1.14:9443", "10.0.1.15:9443", local.registry_endpoint])
    error_message = "Every web host's :9443 must be an origin (#12868); with no web-1 key, web-1's :22 row drops."
  }
  assert {
    condition     = local.bastion_deploy_origin == ""
    error_message = "With no web-1 key the probe's deploy target must be empty (the probe then refuses), never an evaluation error."
  }
}

# (F11) The variable's own validation: every element bastion or web-N, and exactly one element other than bastion.
run "reject_no_holder" {
  command = plan
  variables {
    tunnel_connector_holders = []
  }
  expect_failures = [var.tunnel_connector_holders]
}

run "reject_bastion_alone" {
  command = plan
  variables {
    tunnel_connector_holders = ["bastion"]
  }
  expect_failures = [var.tunnel_connector_holders]
}

run "reject_two_web_holders" {
  command = plan
  variables {
    tunnel_connector_holders = ["web-2", "web-3"]
  }
  expect_failures = [var.tunnel_connector_holders]
}

run "reject_two_web_holders_and_bastion" {
  command = plan
  variables {
    tunnel_connector_holders = ["web-2", "web-3", "bastion"]
  }
  expect_failures = [var.tunnel_connector_holders]
}

run "reject_bad_element" {
  command = plan
  variables {
    tunnel_connector_holders = ["web-2", "git-data"]
  }
  expect_failures = [var.tunnel_connector_holders]
}

# (F11) A syntactically valid web key that is not a var.web_hosts key: the validation passes (it is self-contained),
# and both preconditions refuse, on the tunnel config (what a jump move applies) and on the bastion (what a bastion
# replace applies).
run "reject_unknown_web_key" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-9"]
  }
  expect_failures = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
}

# (F11, F15) web-2 plus the bastion, with the committed jump holder (web-1): both preconditions pass, the flag is on,
# the ssh source stays web-2's address, and the origins stay the lock's (holder-free).
run "accept_web2_and_bastion" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2", "bastion"]
  }
  assert {
    condition     = local.bastion_tunnel_connector == true
    error_message = "A holder set naming bastion must turn the bastion's connector on."
  }
  assert {
    condition     = local.bastion_ssh_source_ip == var.web_hosts["web-2"].private_ip
    error_message = "The ssh source must stay the web-host holder's address when the bastion also holds a connector."
  }
  assert {
    condition     = jsonencode(local.bastion_connector_origins) == jsonencode([for l in split("\n", file("bastion-connector-origins.lock")) : trimspace(l) if trimspace(l) != "" && !startswith(trimspace(l), "#")])
    error_message = "local.bastion_connector_origins must equal bastion-connector-origins.lock with the bastion holding a connector."
  }
}

# A target can only be a web host or git-data, so this also trips the older bastion_private_ip distinctness
# precondition on the same resource: the run proves the plan refuses, not which of the two conditions fired.
run "reject_a_target_equal_to_the_bastion" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    web_hosts = {
      "web-3" = { location = "hel1", private_ip = "10.0.1.13", lb_weight = 1, luks_monitor_profile = "primary" }
      "web-4" = { location = "hel1", private_ip = "10.0.1.14", server_type = "cpx22", lb_weight = 1 }
      "web-5" = { location = "hel1", private_ip = "10.0.1.70" }
    }
    tunnel_connector_holders = ["web-4"]
  }
  expect_failures = [hcloud_server.bastion]
}

# (#12867 C-a, F8, #13894 review ruling A) With the bastion a holder, its id goes to the infra-only identity project:
# the plan refuses an identity DSN that is absent, names web-platform's own project, or sits on another ingest host.
run "reject_identity_dsn_absent" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2", "bastion"]
  }
  override_data {
    target = data.terraform_remote_state.sentry
    values = {
      outputs = {}
    }
  }
  expect_failures = [hcloud_server.bastion]
}

run "reject_identity_dsn_is_web_platform" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2", "bastion"]
  }
  override_data {
    target = data.terraform_remote_state.sentry
    values = {
      outputs = { bastion_identity_dsn = "https://fixtureidkey0@o1.ingest.de.sentry.io/111" }
    }
  }
  expect_failures = [hcloud_server.bastion]
}

run "reject_identity_dsn_on_another_host" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2", "bastion"]
  }
  override_data {
    target = data.terraform_remote_state.sentry
    values = {
      outputs = { bastion_identity_dsn = "https://fixtureidkey0@o2.ingest.us.sentry.io/222" }
    }
  }
  expect_failures = [hcloud_server.bastion]
}

run "identity_dsn_not_read_while_off" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2"]
  }
  assert {
    condition     = length(data.terraform_remote_state.sentry) == 0 && local.bastion_identity_dsn == ""
    error_message = "With the bastion not a holder, the Sentry root's state must not be read (count 0) and the identity DSN must be empty."
  }
}
