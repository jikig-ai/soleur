# #12867 J-a: the jump holder is one value, local.jump_holder (F1; a local since the CTO's 2026-12-08 D2 ruling, so
# it has no TF_VAR_ override channel to test), and no plan that includes hcloud_server.bastion passes unless the committed pin equals the Terraform host key (F5, Guard 3).
#
# Run: terraform -chdir=apps/web-platform/infra test -filter=tests/jump-holder-role.tftest.hcl
# (after `terraform init -backend=false`). infra-validation.yml runs every tests/*.tftest.hcl.
#
# The mock and variable blocks are bastion-jump-locals.tftest.hcl's (each test file is self-contained); read the
# reasons for each override there. This file adds:
#   * mock_resource id defaults of "1" for the hcloud resources the bastion apply creates: a mocked id is otherwise a
#     random string, and hcloud_network_subnet.private reads hcloud_network.private.id as a number;
#   * an override of tls_private_key.bastion_host_ssh whose public half is the synthesized key in
#     tests/fixtures/bastion-pin-match.pub (generated with ssh-keygen when this file was written; it belongs to no host).
#     The private half is a placeholder, never a key.
#
# Constants: the web-1 address is read from var.web_hosts, never written here, and the web-1 key is written once
# (web-hosts-generic.test.sh ratchets both literals); every other address an assert names is also compared with the
# value its defining file holds.
#
# Guard 3 runs on Terraform 1.10.5 (the CI pin): an override_resource value is unknown at plan and override_during
# arrives only in 1.11.0, so a plan cannot fire the pin precondition until tls_private_key.bastion_host_ssh is in state.
# Applying hcloud_server.bastion itself would also pull tls_self_signed_cert.webhook_tls / tls_private_key.webhook_tls
# (referenced by bastion.tf's bastion_webhook_tls_ca_b64), both of which carry lifecycle.prevent_destroy = true and
# fail Terraform 1.10.5 teardown (CTO CI-1, #13782). So `seed_bastion_host_key` applies ONLY tls_private_key.bastion_host_ssh
# first, and every pin run (mismatch, match, and all mutations) runs as `command = plan` against hcloud_server.bastion.

mock_provider "cloudflare" {}
mock_provider "hcloud" {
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
  override_data {
    target = data.hcloud_server_type.bastion
    values = {
      architecture = "x86"
    }
  }
  mock_resource "hcloud_network" {
    defaults = {
      id = "1"
    }
  }
  mock_resource "hcloud_server" {
    defaults = {
      id = "1"
    }
  }
  mock_resource "hcloud_firewall" {
    defaults = {
      id = "1"
    }
  }
  mock_resource "hcloud_ssh_key" {
    defaults = {
      id = "1"
    }
  }
  mock_resource "hcloud_placement_group" {
    defaults = {
      id = "1"
    }
  }
  mock_resource "hcloud_volume" {
    defaults = {
      id = "1"
    }
  }
}
mock_provider "random" {}
mock_provider "doppler" {}
mock_provider "betteruptime" {}
mock_provider "github" {
  override_resource {
    target = github_repository_environment_deployment_policy.web_platform_infra_apply_main_adopted
  }
}
mock_provider "tls" {
  override_resource {
    target = tls_private_key.bastion_host_ssh
    values = {
      public_key_openssh            = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINFPnQ61ye33RLtORE3JOuEdqGIIhegSdoR073s4CwNG\n"
      private_key_openssh           = "synthesized-placeholder-not-a-key"
      public_key_fingerprint_sha256 = "SHA256:synthesized-placeholder"
    }
  }
}
mock_provider "supabase" {
  override_resource {
    target = supabase_project.prd
  }
}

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
  # (#12867 C-b) Keep bastion out of the connector set in this jump-role suite so bastion pin runs stay
  # offline without instantiating data.terraform_remote_state.sentry (tested in bastion-jump-locals.tftest.hcl).
  tunnel_connector_holders = ["web-2"]
}

# ── F1: the role map ─────────────────────────────────────────────────────────────────────────────────────────────
run "default_holder_is_web_1" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web]
  }
  # J-c (#12867): drains local.jump_holder back to web-1 (the one web-1 literal of this file).
  assert {
    condition     = local.jump_holder == "web-1"
    error_message = "J-c drains the value back: local.jump_holder is web-1."
  }
  assert {
    condition     = local.jump_holder_private_ip == var.web_hosts[local.jump_holder].private_ip
    error_message = "The web-1 holder resolves to web-1's private address."
  }
  assert {
    condition     = one([for r in cloudflare_zero_trust_tunnel_cloudflared_config.web.config[0].ingress_rule : r.service if startswith(coalesce(r.hostname, "-"), "ssh.")]) == "ssh://${var.web_hosts[local.jump_holder].private_ip}:22"
    error_message = "The ssh. ingress renders ssh://<web-1 private ip>:22."
  }
  assert {
    condition     = local.jump_role_private_ips["bastion"] == "10.0.1.70" && local.jump_role_private_ips["bastion"] == local.bastion_private_ip
    error_message = "The role map's bastion entry is 10.0.1.70, bastion.tf's local.bastion_private_ip (the address the J-b flip indexes)."
  }
  assert {
    condition     = local.jump_role_private_ips["web-2"] == "10.0.1.11" && local.jump_role_private_ips["web-2"] == var.web_hosts["web-2"].private_ip
    error_message = "The role map's web-2 entry is 10.0.1.11, var.web_hosts' web-2 private_ip."
  }
  assert {
    condition     = jsonencode(sort(keys(local.jump_role_private_ips))) == jsonencode(sort(concat(keys(var.web_hosts), ["bastion"])))
    error_message = "The role map holds every web host plus bastion, and nothing else."
  }
}

# A web_hosts key "bastion" would shadow the bastion's role-map entry. Targeted at the bastion, so the role map (whose
# web-1 index this map lacks) is not in the plan and only the web_hosts validation can be what fails.
run "reject_a_web_host_keyed_bastion" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    web_hosts = {
      "web-3"   = { location = "hel1", private_ip = "10.0.1.13", lb_weight = 1, luks_monitor_profile = "primary" }
      "web-4"   = { location = "hel1", private_ip = "10.0.1.14", server_type = "cpx22" }
      "bastion" = { location = "hel1", private_ip = "10.0.1.15" }
    }
    tunnel_connector_holders = ["web-4"]
  }
  expect_failures = [var.web_hosts]
}

# The pin path stays inside the module (the committed pin, or a fixture). The refused path names the committed pin
# through `..`, so the file exists and only the validation can be what fails. Targeted at the bastion, the pin's reader.
run "reject_a_pin_path_outside_the_module" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    bastion_pin_path = "../infra/bastion-ssh-host-key.pub"
  }
  expect_failures = [var.bastion_pin_path]
}

# ── Guard 3: the bastion pin precondition (seed key first, then plan-time pin checks) ───────────────────────────
# Seed tls_private_key.bastion_host_ssh (for the pin runs) and tls_private_key.ci_ssh (for c2_ci_ssh_key_address_pin)
# into test state without instantiating hcloud_server.bastion (or its prevent_destroy = true webhook_tls dependencies,
# which fail Terraform 1.10.5 teardown).
run "seed_bastion_host_key" {
  command = apply
  plan_options {
    target = [
      tls_private_key.bastion_host_ssh,
      tls_private_key.ci_ssh,
    ]
  }
}

# Mutation 1: the pin holds a different valid ED25519 key. Mutation 4 (the condition replaced by true) turns this
# run red, because nothing fails.
run "pin_mismatch_fails_the_bastion" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    bastion_pin_path = "tests/fixtures/bastion-pin-other.pub"
  }
  expect_failures = [hcloud_server.bastion]
}

# Must-PASS: the matching key, with an extra header line.
run "pin_match_passes" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    bastion_pin_path = "tests/fixtures/bastion-pin-match.pub"
  }
  assert {
    condition     = local.bastion_pinned_host_key == trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)
    error_message = "The matching pin's one key line equals the Terraform key."
  }
}

# Mutation 2: a compliant key line, then a second key line.
run "pin_with_two_key_lines_fails" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    bastion_pin_path = "tests/fixtures/bastion-pin-two-keys.pub"
  }
  expect_failures = [hcloud_server.bastion]
}

# Mutation 3: the key line carries a trailing comment.
run "pin_with_a_trailing_comment_fails" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    bastion_pin_path = "tests/fixtures/bastion-pin-trailing-comment.pub"
  }
  expect_failures = [hcloud_server.bastion]
}

# R11: the header-only pin (the committed draft's shape before capture) fails every plan whose key is known.
run "header_only_pin_fails_once_the_key_is_known" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    bastion_pin_path = "tests/fixtures/bastion-pin-header-only.pub"
  }
  expect_failures = [hcloud_server.bastion]
}

run "pin_match_still_passes_as_a_plan" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    bastion_pin_path = "tests/fixtures/bastion-pin-match.pub"
  }
}

# ── C2: pin the root CI SSH key resource addresses (#13764, #10582 G1b PR-C) ──────────────────────────────────────
# ci_key_rotation_gate (tests/scripts/lib/jump-holder-gate.sh) matches terraform_data.root_authorized_keys and
# terraform_data.root_authorized_keys_web2 by root address (plus legacy tls_private_key.ci_ssh and
# doppler_secret.deploy_ssh_private_key as defense-in-depth). Renaming or moving either reconciler into a module
# fails this plan immediately.
run "c2_ci_ssh_key_address_pin" {
  command = plan
  plan_options {
    target = [
      terraform_data.root_authorized_keys,
      terraform_data.root_authorized_keys_web2,
    ]
  }
  assert {
    condition     = length(local.ci_ssh_public_keys) >= 1 && alltrue([for k in local.ci_ssh_public_keys : startswith(trimspace(k), "ssh-ed25519 ")])
    error_message = "C2 address pin: local.ci_ssh_public_keys must carry at least one ssh-ed25519 public key."
  }
  assert {
    condition     = terraform_data.root_authorized_keys.triggers_replace.keys_sha == sha256(join("\n", [for k in local.ci_ssh_public_keys : trimspace(k)]))
    error_message = "C2 address pin: terraform_data.root_authorized_keys must remain at the root address keyed on local.ci_ssh_public_keys."
  }
  assert {
    condition     = terraform_data.root_authorized_keys_web2.triggers_replace.keys_sha == sha256(join("\n", [for k in local.ci_ssh_public_keys : trimspace(k)]))
    error_message = "C2 address pin: terraform_data.root_authorized_keys_web2 must remain at the root address keyed on local.ci_ssh_public_keys."
  }
}
