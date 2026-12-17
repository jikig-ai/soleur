# (#12867 C-a, #13894 review ruling H) Run by bastion-origins-holder-swap.test.sh with the sandbox's deploy. origin
# rewritten to port 9001 (the committed holder, web-1). While the bastion holds a connector, the tunnel config's
# precondition refuses an origin the bastion's nft rows do not admit; without it, the moved origin plans.

run "reject_moved_deploy_origin_with_bastion" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2", "bastion"]
  }
  expect_failures = [cloudflare_zero_trust_tunnel_cloudflared_config.web]
}

run "accept_moved_deploy_origin_without_bastion" {
  command = plan
  plan_options {
    target = [cloudflare_zero_trust_tunnel_cloudflared_config.web, hcloud_server.bastion]
  }
  variables {
    tunnel_connector_holders = ["web-2"]
  }
  assert {
    condition     = endswith(local.tunnel_origin_deploy, ":9001") && !contains(local.bastion_connector_origins, trimprefix(local.tunnel_origin_deploy, "https://"))
    error_message = "The sandbox's deploy. origin must be the rewritten :9001, outside the bastion's origins."
  }
}
