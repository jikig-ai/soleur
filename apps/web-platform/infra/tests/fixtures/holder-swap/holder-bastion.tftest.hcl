# (#12867 C-a, F15) Holder-swap fixture: the jump holder rewritten to "bastion". NOT a test of this root as committed:
# it lives under tests/fixtures/, which `terraform test` never reads. bastion-origins-holder-swap.test.sh copies the
# module to a sandbox, rewrites tunnel.tf's one `jump_holder` line to "bastion" (read back through
# jump_holder_committed), prepends the mock_provider and variables blocks of tests/bastion-jump-locals.tftest.hcl
# (everything before its first run block) and runs this file there, alone.
#
# The property: local.bastion_connector_origins is holder-free. With the jump on the bastion, ssh. lands on
# 10.0.1.70:22, yet the bastion connector's rows stay bastion-connector-origins.lock's (web-1's tcp/22 is the drain
# target; the bastion's own sshd is loopback). A derivation that reads local.jump_holder or
# local.jump_holder_private_ip turns the ssh. row into 10.0.1.70:22 and reds both lock rows below (Guard 3 row 6).

run "holder_is_bastion" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web]
  }
  assert {
    condition     = local.jump_holder == "bastion" && local.jump_holder_private_ip == local.bastion_private_ip
    error_message = "The sandbox's rewritten holder must be bastion, resolving to the bastion's private address."
  }
  assert {
    condition     = local.tunnel_origin_ssh == "ssh://${local.bastion_private_ip}:22"
    error_message = "With the jump on the bastion, the ssh. origin must be the bastion's sshd."
  }
}

run "origins_equal_the_lock" {
  command = plan
  plan_options {
    target = [hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2"]
  }
  assert {
    condition     = jsonencode(local.bastion_connector_origins) == jsonencode([for l in split("\n", file("bastion-connector-origins.lock")) : trimspace(l) if trimspace(l) != "" && !startswith(trimspace(l), "#")])
    error_message = "local.bastion_connector_origins must equal bastion-connector-origins.lock with the jump on the bastion (holder-free, F15)."
  }
}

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
    condition     = jsonencode(local.bastion_connector_origins) == jsonencode([for l in split("\n", file("bastion-connector-origins.lock")) : trimspace(l) if trimspace(l) != "" && !startswith(trimspace(l), "#")])
    error_message = "With the jump and a connector both on the bastion, local.bastion_connector_origins must still equal bastion-connector-origins.lock (F15)."
  }
}
