# (#12867 C-a, F15) Holder-swap fixture: the jump holder rewritten to "web-2". NOT a test of this root as committed:
# it lives under tests/fixtures/, which `terraform test` never reads. bastion-origins-holder-swap.test.sh copies the
# module to a sandbox, rewrites tunnel.tf's one `jump_holder` line to "web-2" (read back through
# jump_holder_committed), prepends the mock_provider and variables blocks of tests/bastion-jump-locals.tftest.hcl
# (everything before its first run block) and runs this file there, alone.
#
# The property: while the jump is on a web host other than web-1, the bastion may not hold a connector. Its rows admit
# only web-1's tcp/22, so an ssh. dial its connector answered would reach no sshd. Both routes that could reach that
# state are targeted plans, so the rule is a precondition on each resource they apply: the tunnel config (a jump
# move) and hcloud_server.bastion (a bastion replace).

run "holder_is_web2" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web]
  }
  variables {
    tunnel_connector_holders = ["web-2"]
  }
  assert {
    condition     = local.jump_holder == "web-2" && local.jump_holder_private_ip == var.web_hosts["web-2"].private_ip
    error_message = "The sandbox's rewritten holder must be web-2, resolving to web-2's private address."
  }
}

run "reject_web2_and_bastion_while_jump_on_web2" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2", "bastion"]
  }
  expect_failures = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
}

run "accept_web2_alone" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2"]
  }
  assert {
    condition     = local.bastion_tunnel_connector == false
    error_message = "Without bastion in the holder set, the bastion's connector stays off."
  }
  assert {
    condition     = jsonencode(local.bastion_connector_origins) == jsonencode([for l in split("\n", file("bastion-connector-origins.lock")) : trimspace(l) if trimspace(l) != "" && !startswith(trimspace(l), "#")])
    error_message = "local.bastion_connector_origins must equal bastion-connector-origins.lock with the jump on web-2 (holder-free, F15)."
  }
}
