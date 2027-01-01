# Cloudflare Tunnel for webhook-based deploys + CI-runner SSH ingress.
# Routes the deploy webhook (#749) and the CI-runner SSH path (#4177)
# through the tunnel so runner egress doesn't need IP allowlisting.
# Operator/admin SSH still uses the direct A record + admin_ips firewall.

resource "random_id" "tunnel_secret" {
  byte_length = 32
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "web" {
  account_id = var.cf_account_id
  name       = "soleur-web-platform"
  config_src = "cloudflare"
  secret     = random_id.tunnel_secret.b64_std

  # The tunnel was created via API before Terraform state existed.
  # secret: original b64 value is irrecoverable.
  # config_src: forces replacement on import; the live tunnel already
  #   uses remote config, so ignoring is safe (#967).
  # The #12931 tunnel phase recreated this tunnel on the Soleur account (PR #12958); its
  # re-dispatches ran -replace=random_id.tunnel_secret, which this ignore made safe. That
  # -replace was deleted with the migrate job in the Phase 5 cleanup (PR #13300). The ignore
  # STAYS: removing it needs its own reviewed PR whose plan read shows no tunnel replace,
  # because a secret that differs from random_id.tunnel_secret would force-replace the live
  # tunnel (deploy, ssh and registry go down).
  lifecycle {
    ignore_changes = [secret, config_src]
  }
}

# (#12867 J-a, F1) The jump role map: every web host's private address plus the bastion's, beside its only Terraform
# reader (the ssh. ingress below). local.bastion_private_ip stays a literal in bastion.tf, so reading it here adds no
# bastion resource to the per-merge -target set (ADR-327 "Roles"); web-hosts-generic.test.sh pins the literal.
#
# local.jump_holder is the ONE value that names the host CI's ssh. ingress lands on: a var.web_hosts key or "bastion".
# A local, not a variable, so a committed edit of this line is the only way to move it: a local has no TF_VAR_ channel
# (Ruled by CTO agent, 2026-12-08, D2). An unknown name fails the plan at the map index below. J-b's flip is a one-line
# edit of it. scripts/lib/jump-holder.sh reads the same line for the bridge, DR-1 and C2: keep exactly one top-level
# `  jump_holder = "<bastion|web-N>"` line in a locals block of this file (the `terraform fmt` shape).
locals {
  jump_holder            = "bastion"
  jump_role_private_ips  = merge({ for k, h in var.web_hosts : k => h.private_ip }, { bastion = local.bastion_private_ip })
  jump_holder_private_ip = local.jump_role_private_ips[local.jump_holder]
}

# (#12867 C-a, F10) The three ingress origins, named: https://<web-1 private_ip>:9443 (the stunnel4 TLS 1.3 terminator
# in front of webhook :9000, #13782 PR 2 / ADR-346; it was plain http://<web-1>:9000 before), ssh://<jump holder>:22 and
# tcp://10.0.1.30:5000. tunnel-origin-relative-ingress.test.sh pins each service to its local and each local to its
# expression. bastion.tf's local.bastion_connector_origins is the bastion connector's uid-bound
# copy of these destinations, except that its ssh. row is web-1's address, never the jump holder's (F15).
locals {
  tunnel_origin_deploy   = "https://${var.web_hosts["web-1"].private_ip}:9443"
  tunnel_origin_ssh      = "ssh://${local.jump_holder_private_ip}:22"
  tunnel_origin_registry = "tcp://${local.registry_endpoint}"
}

# (#12868) One deploy hostname per web host, deploy-<key>.<base>, each on its OWN host's :9443 terminator; deploy. itself
# keeps following local.tunnel_origin_deploy. Static, one pair of names per host, because the Access guard admits new
# gated resources only at listed addresses (destroy-guard-filter-web-platform.jq access_birth_addrs). A host added to
# var.web_hosts needs its own set here: verify-tunnel-ingress-origin.sh reds on a web host with no rule.
# web_host_server_ids is what that script compares each hostname's host_id with; no resource reads it.
locals {
  tunnel_origin_deploy_web_1 = "https://${var.web_hosts["web-1"].private_ip}:9443"
  tunnel_origin_deploy_web_2 = "https://${var.web_hosts["web-2"].private_ip}:9443"
  web_host_server_ids        = { for k, s in hcloud_server.web : k => s.id }
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "web" {
  account_id = var.cf_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.web.id

  config {
    # ADR-114 I2 (#6425, #6594) — origin-RELATIVE, not connector-relative. This is ONE
    # tunnel with MULTIPLE connector replicas and CF load-balances across them, so a
    # `localhost:` service resolves on WHICHEVER replica answers. That made the whole
    # management plane a coin flip: #6594's infra-config POST was a coin-flipped WRITE
    # self-verified against a SEPARATELY coin-flipped READ, and the verify gate's retry
    # loop (fresh curl per attempt = fresh connector selection, break on first pass)
    # laundered the coin flip into a green — #6577's ci-deploy.sh never reached web-1
    # while CI reported success. Pinning the origin makes whichever replica answers proxy
    # to web-1, the only host that can serve these routes. Generalizes the pattern the
    # registry rule below already ships (#6122).
    #
    # This does NOT trade availability away — it restores it. The status quo is not
    # "available", it is "answers, sometimes from a host that cannot serve the route":
    # #6425 measured (2026-07-15) that web-2 has no `inngest-inventory.sh` BAKED — i.e.
    # absent from its image/cloud-init. A coin-flipped push may since have landed one on
    # web-2, which is the point: nobody can say which host holds what. Correct-or-
    # unavailable ≻ silently-wrong.
    #
    # The :9443 / :22 ports stay literals: the terminator binds :9443 in webhook-tls.conf.tmpl
    # and sshd binds :22 in its own config, so deriving them costs more than it buys. A
    # decision, not an oversight. The IP is NEVER hardcoded — var.web_hosts is the canonical source.
    #
    # (#13782, CTO D1) deploy. goes as TLS 1.3 to web-1's stunnel <web-1 private_ip>:9443 -> 127.0.0.1:9000.
    # ca_pool is a path on each connector host; cloudflared adds that certificate to its trust pool
    # (not an exclusive pin), and a connector missing the file rejects the whole config push.
    # No Host/SNI override: the certificate is IP-SAN-only. "1m30s" is the provider's 90s default spelling.
    # Guard 1 (verify-tunnel-ingress-origin.sh) reads it back live; tunnel-origin-request-types.test.sh pins it.
    # Rationale: ADR-346 "PR 2 Cutover".
    ingress_rule {
      hostname = "deploy.${var.app_domain_base}"
      service  = local.tunnel_origin_deploy
      origin_request {
        ca_pool            = "/etc/soleur/webhook-tls-ca.pem"
        no_tls_verify      = false
        connect_timeout    = "5s"
        keep_alive_timeout = "1m30s"
      }
    }
    # SSH ingress for CI runner — `terraform_data.*` provisioner resources
    # in server.tf reach the host through this tunnel after the runner
    # establishes a `cloudflared access tcp` localhost forward.
    # CF Tunnel ingress rules are first-match; this MUST stay above the
    # catch-all `http_status:404` rule below.
    #
    # Pinned for the same reason as `deploy.` above, and NOT optional: the
    # infra_config_handler_bootstrap bridge is the SOLE delivery path for the webhook
    # handler + hooks.json, and it rides this rule. Pinning only `deploy.` would leave
    # the control plane's other half coin-flipped. ADR-114:191's "do NOT repoint the 12
    # `connection { host }` blocks" is about connection.host — NOT the ingress service;
    # #6441 §1 shows the service repoint needs no NAT rework (the runner still dials the
    # public SERVER_IP).
    ingress_rule {
      hostname = "ssh.${var.app_domain_base}"
      # The jump holder's address (#12867 J-a): local.jump_holder through local.jump_role_private_ips, so a web host key
      # or the bastion.
      service = local.tunnel_origin_ssh
    }
    # #6122 (ADR-096) — registry PUSH ingress. A web-host cloudflared connector proxies to
    # the private-net zot host, so the registry host needs NO cloudflared of its own. CI runs
    # `cloudflared access tcp --hostname registry.<base>` → this rule → tcp://10.0.1.30:5000
    # (zot). First-match; MUST stay above the 404.
    #
    # (#6416) "A web-host cloudflared connector", NOT "THE web host's" — this is ONE tunnel with
    # connector replicas CF selects per edge colo, and it load-balances across them. So this
    # rule is correct only while EVERY connector host is a 10.0.1.0/24 member (ADR-114
    # invariant I1). That holds today: the single live connector is web-2
    # (var.tunnel_connector_holders, 10.0.1.11 — moved off the LUKS-pinned, non-replaceable
    # web-1 for the cloudflared >= 2026.10.2 eMudhra fix), web-1 is 10.0.1.10 regardless, and
    # the bastion, the set's optional second member (#12867), is 10.0.1.70.
    # It is nonetheless the RIGHT pattern and the one to generalize — its service is
    # private-net-RELATIVE, so whichever replica answers proxies to the correct origin.
    #
    # #6594 GENERALIZED IT: `deploy.` and `ssh.` above are now origin-relative too, so all three
    # routes satisfy I2 and this rule is no longer the lone compliant one. This comment used to
    # contrast the sibling `ssh://localhost:22` as the connector-relative counterexample; that
    # counterexample no longer exists in this file. The pattern's rationale stands on its own.
    # Failure rates and the topology rationale live in ADR-114 — do not restate them here.
    #
    # `tcp://`, NOT `http://` (#6122 cutover fix): `cloudflared access tcp` bridges a RAW TCP
    # stream over a WebSocket. With an `http://` service the origin cloudflared HTTP-proxies the
    # WS-upgrade to zot, which doesn't speak it → the client dies "websocket: bad handshake"
    # (the exact symptom the first live push runs hit). The sibling SSH bridge works precisely
    # because it uses a raw-TCP service type (the `ssh://` scheme); `tcp://` is the generic
    # form for zot's plain-HTTP registry — crane/docker then speak HTTP over the raw forward
    # (127.0.0.1:5000 is auto-insecure to docker). The CF Access app + service-token policy are
    # unchanged (identical shape to the working ssh app); only the ingress transport was wrong.
    #
    # NOT STALE (#6357): this rule is the LIVE registry-push path — do NOT remove or repoint it.
    # #6288 moved the zot registry REGION nbg1→hel1 and recreated its store volume, but the origin
    # private IP `10.0.1.30:5000` is UNCHANGED (the 10.0.1.0/24 net spans hel1; zot-registry.tf
    # `registry_private_ip = "10.0.1.30"`). Removing this rule breaks CI registry push; repointing
    # is a no-op. A `dial tcp 10.0.1.30:5000: operation was canceled` here means the origin is
    # transiently DOWN (registry stability = #6288), NOT that the config is wrong.
    ingress_rule {
      hostname = "registry.${var.app_domain_base}"
      service  = local.tunnel_origin_registry
      origin_request {
        # Fail-fast so a DOWN registry origin (#6288) doesn't pile up ~30s-held dials that
        # saturate the shared tunnel daemon's HA-stream budget and degrade the sibling
        # deploy-webhook route (the 2026-07-11 502; #6357). Mitigation, not cure — root cause is
        # registry stability (#6288); full deploy-tunnel decoupling + metrics are #6178.
        # Go duration STRING — provider v4's schema is literally `connect_timeout: string` (dump it:
        # `terraform providers schema -json`). A bare `5` coerces to "5", fails Cloudflare's duration
        # parse, and lands as "0s" — so from #6357 until #6511 this mitigation was NEVER in effect:
        # every apply planned `connect_timeout = "0s" -> "5"`, applied it, and read back "0s" forever.
        # The old comment here said `INTEGER seconds (NOT "5s")`, which is exactly backwards for this
        # pin — that is the v5 shape (v5 takes an integer). We are on v4 (`~> 4.0`, main.tf:23-26).
        # Do NOT copy v5/REST-API docs onto this resource without checking the pinned schema.
        connect_timeout   = "5s"
        no_happy_eyeballs = true # origin is a v4 literal → drop the v4/v6 parallel-dial fan-out
      }
    }
    # (#12868) The per-host deploy rules, with deploy.'s own TLS arguments and rationale (above). Each exposes the whole
    # webhook behind Access and the signature; until step 7 of #9421 callers use only deploy and deploy-status here.
    # No path on any rule: both ingress gates (web1-mgmt-failover-gate.sh, verify-tunnel-ingress-origin.sh) refuse one.
    ingress_rule {
      hostname = "deploy-web-1.${var.app_domain_base}"
      service  = local.tunnel_origin_deploy_web_1
      origin_request {
        ca_pool            = "/etc/soleur/webhook-tls-ca.pem"
        no_tls_verify      = false
        connect_timeout    = "5s"
        keep_alive_timeout = "1m30s"
      }
    }
    ingress_rule {
      hostname = "deploy-web-2.${var.app_domain_base}"
      service  = local.tunnel_origin_deploy_web_2
      origin_request {
        ca_pool            = "/etc/soleur/webhook-tls-ca.pem"
        no_tls_verify      = false
        connect_timeout    = "5s"
        keep_alive_timeout = "1m30s"
      }
    }
    # Catch-all rule (required by Cloudflare)
    ingress_rule {
      service = "http_status:404"
    }
  }

  lifecycle {
    # (#12867 C-a, F11) The holder set is exactly one var.web_hosts key plus an optional "bastion". The variable's own
    # validation checks the shape; membership in var.web_hosts reads another variable, so it is a precondition here
    # and on hcloud_server.bastion: a jump move applies this resource under -target, where a validation of a variable
    # the target does not reach would not fire (F15).
    precondition {
      condition     = alltrue([for k in var.tunnel_connector_holders : k == "bastion" || contains(keys(var.web_hosts), k)]) && length([for k in var.tunnel_connector_holders : k if k != "bastion"]) == 1
      error_message = "var.tunnel_connector_holders must be exactly one var.web_hosts key plus optionally bastion (#12867 F11)."
    }
    # (#12867 C-a, F15) While the bastion holds a connector, the jump holder is web-1 or the bastion: the bastion
    # connector's output rows admit only web-1's tcp/22 (and the bastion's own sshd through loopback), so an ssh.
    # dial answered by the bastion's connector reaches no other holder. Move the jump first, or drop bastion from the
    # holder set first.
    precondition {
      condition     = !contains(var.tunnel_connector_holders, "bastion") || contains(["web-1", "bastion"], local.jump_holder)
      error_message = "While var.tunnel_connector_holders holds bastion, local.jump_holder must be web-1 or bastion (#12867 F15): the bastion connector's rows reach only web-1's tcp/22 and its own sshd."
    }
    # (#12867 C-a, F10/F15, #13894 review ruling H) While the bastion holds a connector, the deploy., per-host deploy and registry.
    # origins are rows its nft admits (local.bastion_connector_origins): a PR that moves either drops bastion from the
    # holders first (the revert-and-drain path), never leaves the bastion's share answering 502. Here only, not twinned
    # on hcloud_server.bastion: the per-merge apply plans this resource on every merge against both files, and a
    # bastion reference to local.tunnel_origin_deploy would fail every bastion plan once web-1 leaves var.web_hosts
    # (try() cannot catch another local's evaluation error; measured on jump_locals_follow_a_third_web_host).
    precondition {
      condition     = !contains(var.tunnel_connector_holders, "bastion") || try(alltrue([for o in [local.tunnel_origin_deploy, local.tunnel_origin_deploy_web_1, local.tunnel_origin_deploy_web_2] : contains(local.bastion_connector_origins, trimprefix(o, "https://"))]) && contains(local.bastion_connector_origins, trimprefix(local.tunnel_origin_registry, "tcp://")), false)
      error_message = "While var.tunnel_connector_holders holds bastion, the tunnel's deploy., per-host deploy and registry. origins must be in local.bastion_connector_origins (#12867 F10/F15): drop bastion from the holder set before moving an origin."
    }
  }
}

# Cloudflare Access: protect the deploy endpoint with a service token.
# GitHub Actions sends CF-Access-Client-Id and CF-Access-Client-Secret
# headers alongside the HMAC signature for defense in depth.

resource "cloudflare_zero_trust_access_application" "deploy" {
  zone_id          = var.cf_zone_id
  name             = "Deploy Webhook - soleur-web-platform"
  domain           = "deploy.${var.app_domain_base}"
  type             = "self_hosted"
  session_duration = "24h"
}

# The deploy Access service token is no longer a Terraform resource (#9294 G1, ADR-241 D10).
# Its client_id/client_secret were sensitive attributes of this resource, so they sat in the
# Tier-A-readable state. They now live only in Doppler (Tier B, soleur-infra-privileged/prd); the
# token itself is minted outside Terraform and rotated in place by scripts/cf-access-deploy-token-mint.sh
# --rotate-secret (runbook cloudflare-service-token-rotation.md).
#
# `removed { destroy = false }` FORGETS the resource: the token in Cloudflare is untouched and keeps
# working, only the state entry (and the secret in it) goes. NEVER `-replace` or `destroy` it, and
# NEVER re-declare the resource: that creates a NEW token whose secret is in no Doppler project, so
# this change is forward-fix only (no revert).
#
# The `-target=cloudflare_zero_trust_access_service_token.deploy` line in apply-web-platform-infra.yml
# stays: a `removed` block is only planned when its address is targeted (same reason as github-app.tf).
removed {
  from = cloudflare_zero_trust_access_service_token.deploy

  lifecycle {
    destroy = false
  }
}

# The ids the deploy application's policy admits. Not secret (a service-token id is a UUID, the
# client_secret is the credential), but it is an AUTHORIZATION boundary, so it is a committed CONSTANT
# reviewed in a PR. It is a `locals` value and not a variable on purpose (Ruled by CTO agent, 2026-10-23,
# amending 2026-10-15 Fork 2 on the mechanism only): a root variable can be overridden from the
# environment, and the web-platform plan runs under `doppler run --name-transformer tf-var` against
# prd_terraform, so a planted DEPLOY_SERVICE_TOKEN_IDS key would silently replace a committed default.
# A local cannot be set from outside the repository. Routine rotation is Cloudflare's in-place /rotate,
# which keeps the token id, so this list and the policy do not change. Only a NEW token id takes two PRs:
# add the new id (both tokens admitted), then remove the old one; each carries `[ack-deploy-policy]`
# because the policy changes in place, and the second updates DEPLOY_TOKEN_UUID in the mint script.
#
# The policy's precondition refuses an empty or malformed list, so a plan of this root fails loudly
# rather than locking the deploy webhook out.
locals {
  # The live deploy token on the Soleur account (#12931 tunnel phase, ADR-329); /rotate leaves it
  # unchanged. NOTE for a new-id swap: deploy_policy_gate wants the [ack-deploy-policy] token alone
  # on its own line in a push commit message; inline in the squash title does not satisfy it.
  deploy_service_token_ids = ["1755f023-7f9b-456b-90ca-97ce27d3420e"]
}

resource "cloudflare_zero_trust_access_policy" "deploy_service_token" {
  zone_id        = var.cf_zone_id
  application_id = cloudflare_zero_trust_access_application.deploy.id
  name           = "Allow GitHub Actions deploy"
  decision       = "non_identity"
  precedence     = 1

  include {
    service_token = local.deploy_service_token_ids
  }

  lifecycle {
    precondition {
      condition     = length(local.deploy_service_token_ids) > 0 && alltrue([for id in local.deploy_service_token_ids : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id)) && id != "00000000-0000-0000-0000-000000000000"])
      error_message = "local.deploy_service_token_ids must be a non-empty list of Cloudflare service-token ids (UUIDs), not the nil placeholder (FILL-AT-PHASE-3.1). An empty include would lock the deploy webhook out."
    }
  }
}

# (#12868) The per-host deploy hostnames: deploy.'s gate, one static pair per host. Each policy admits the same committed
# token list and repeats the precondition, so no per-host hostname can open wider than deploy. or lose its include.
resource "cloudflare_zero_trust_access_application" "deploy_web_1" {
  zone_id          = var.cf_zone_id
  name             = "Deploy Webhook web-1 - soleur-web-platform"
  domain           = "deploy-web-1.${var.app_domain_base}"
  type             = "self_hosted"
  session_duration = "24h"
}

resource "cloudflare_zero_trust_access_policy" "deploy_web_1" {
  zone_id        = var.cf_zone_id
  application_id = cloudflare_zero_trust_access_application.deploy_web_1.id
  name           = "Allow GitHub Actions deploy (web-1)"
  decision       = "non_identity"
  precedence     = 1

  include {
    service_token = local.deploy_service_token_ids
  }

  lifecycle {
    precondition {
      condition     = length(local.deploy_service_token_ids) > 0 && alltrue([for id in local.deploy_service_token_ids : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id)) && id != "00000000-0000-0000-0000-000000000000"])
      error_message = "local.deploy_service_token_ids must be a non-empty list of Cloudflare service-token ids (UUIDs), not the nil placeholder (FILL-AT-PHASE-3.1). An empty include would lock the deploy webhook out."
    }
  }
}

resource "cloudflare_zero_trust_access_application" "deploy_web_2" {
  zone_id          = var.cf_zone_id
  name             = "Deploy Webhook web-2 - soleur-web-platform"
  domain           = "deploy-web-2.${var.app_domain_base}"
  type             = "self_hosted"
  session_duration = "24h"
}

resource "cloudflare_zero_trust_access_policy" "deploy_web_2" {
  zone_id        = var.cf_zone_id
  application_id = cloudflare_zero_trust_access_application.deploy_web_2.id
  name           = "Allow GitHub Actions deploy (web-2)"
  decision       = "non_identity"
  precedence     = 1

  include {
    service_token = local.deploy_service_token_ids
  }

  lifecycle {
    precondition {
      condition     = length(local.deploy_service_token_ids) > 0 && alltrue([for id in local.deploy_service_token_ids : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id)) && id != "00000000-0000-0000-0000-000000000000"])
      error_message = "local.deploy_service_token_ids must be a non-empty list of Cloudflare service-token ids (UUIDs), not the nil placeholder (FILL-AT-PHASE-3.1). An empty include would lock the deploy webhook out."
    }
  }
}

# Cloudflare Access: protect the SSH ingress with a service token (#4177).
# GitHub Actions runs `cloudflared access tcp --hostname ssh.${app_domain_base}`
# carrying TUNNEL_SERVICE_TOKEN_ID + TUNNEL_SERVICE_TOKEN_SECRET. CF Access
# validates the headers and bridges the raw TCP forward into the tunnel,
# where the answering cloudflared connector delivers to the jump holder's sshd
# (local.jump_holder) — origin-relative since #6594, so the
# bridge lands on the jump host no matter which connector replica CF selects.

resource "cloudflare_zero_trust_access_application" "ssh" {
  zone_id = var.cf_zone_id
  name    = "SSH (CI runner) - soleur-web-platform"
  domain  = "ssh.${var.app_domain_base}"
  type    = "self_hosted"
  # 15m is CF's documented minimum; tighter than the deploy app's 24h
  # because SSH grants host shell access (higher blast radius). A typical
  # apply-deploy-pipeline-fix run is ~3-5 min, so 15m leaves headroom
  # without prolonged token reuse if the cloudflared sidecar's in-memory
  # session token is exfiltrated mid-run.
  session_duration = "15m"

  # Protect the ssh.soleur.ai Access application from accidental Terraform destroy/replace
  # (CTO V1, #13786; retained after Track B ci-ssh-key-root decommission, 2026-12-16).
  lifecycle {
    prevent_destroy = true
  }
}

# The CI SSH Access service token is no longer a Terraform resource (#10582 G1b PR-C/PR-D, ADR-241 D10, ADR-320).
# Its client_id/client_secret were sensitive attributes of this resource, so they sat in the
# Tier-A-readable state. They now live only in Doppler (Tier B, soleur-ssh-bridge/prd); the
# token itself is rotated in place by apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh
# --target ci-ssh --rotate-secret (runbook cloudflare-service-token-rotation.md).
#
# The `removed { from = cloudflare_zero_trust_access_service_token.ci_ssh; lifecycle { destroy = false } }`
# block converged in PR-C (run 49559314961) and was cleaned up in PR-D. NEVER re-declare the resource:
# that creates a NEW token whose secret is in no Doppler project, so this change is forward-fix only.

locals {
  # The live ci_ssh token on the Soleur account (#10582 G1b PR-C); /rotate leaves the UUID unchanged.
  # Single-line literal list parsed by tests/scripts/lib/deploy-policy-gate.sh (same contract as deploy_service_token_ids).
  ci_ssh_service_token_ids = ["72661962-376e-4f77-8b9a-5205d6bab3f4"]
}

resource "cloudflare_zero_trust_access_policy" "ci_ssh_service_token" {
  zone_id        = var.cf_zone_id
  application_id = cloudflare_zero_trust_access_application.ssh.id
  name           = "Allow GitHub Actions CI SSH"
  decision       = "non_identity"
  precedence     = 1

  include {
    service_token = local.ci_ssh_service_token_ids
  }

  lifecycle {
    precondition {
      condition     = length(local.ci_ssh_service_token_ids) >= 1 && length(local.ci_ssh_service_token_ids) <= 2 && length(distinct(local.ci_ssh_service_token_ids)) == length(local.ci_ssh_service_token_ids) && alltrue([for id in local.ci_ssh_service_token_ids : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id)) && id != "00000000-0000-0000-0000-000000000000"])
      error_message = "local.ci_ssh_service_token_ids must be 1 or 2 distinct non-nil Cloudflare service-token UUIDs. An empty or malformed include would lock CI SSH out."
    }
  }
}

# #6122 (ADR-096) — CF Access for the registry PUSH ingress (CTO ruling). A NEW dedicated
# service token (NOT reused from ci_ssh/deploy) so registry-write access rotates/revokes
# independently of host-shell + webhook access, with its own session duration. Push-time auth
# is BOTH gates: this CF Access service token (network/edge) + the zot-push htpasswd (registry).
# All operator-applied (rides the registry host's full apply), like the rest of the #6122 stack.
resource "cloudflare_zero_trust_access_application" "registry" {
  zone_id = var.cf_zone_id
  name    = "Registry Push (CI) - soleur-web-platform"
  domain  = "registry.${var.app_domain_base}"
  type    = "self_hosted"
  # 15m — same as the ssh app (registry write is a comparable blast radius: it can
  # overwrite platform image tags). A release build's push is well under 15m.
  session_duration = "15m"
}

resource "cloudflare_zero_trust_access_service_token" "registry_push" {
  account_id = var.cf_account_id
  name       = "github-actions-registry-push"

  # See the rationale on `.deploy` above. This one is load-bearing beyond rotation
  # ergonomics: `doppler_secret.registry_push_access_token_{id,secret}` derive from
  # this resource's client_id/client_secret, so Terraform is the ONLY safe way to roll
  # it. Rotating it out-of-band (the Cloudflare `/rotate` endpoint) leaves the old
  # client_secret in state, and the next apply pushes that stale value back into
  # Doppler — breaking registry pushes with no signal saying why. `.deploy` and
  # `.ci_ssh` are exempt from that trap because they are `output`s, not doppler_secrets.
  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_zero_trust_access_policy" "registry_push_service_token" {
  zone_id        = var.cf_zone_id
  application_id = cloudflare_zero_trust_access_application.registry.id
  name           = "Allow GitHub Actions registry push"
  decision       = "non_identity"
  precedence     = 1

  include {
    service_token = [cloudflare_zero_trust_access_service_token.registry_push.id]
  }
}

# Publish the registry-push CF Access token to Doppler `prd` (the ROOT config) so the Phase-2
# push workflow reads it at runtime via `doppler secrets get` — NOT a github_actions_secret
# (CTO load-bearing condition #2; avoids the #5566 class).
#
# CONFIG = `prd` (root), NOT `prd_terraform` (#6122 cutover fix): the reusable-release.yml zot
# bridge (`secrets.DOPPLER_TOKEN`) is scoped to the `prd` ROOT config — the SAME config the
# bridge's docker-login step reads ZOT_PUSH_* from (zot-registry.tf writes those to `prd`). It
# CANNOT read the `prd_terraform` BRANCH config (which holds the R2/AWS/Cloudflare terraform
# creds CI must not see — least privilege). A Doppler service token reads exactly ONE config and
# ignores DOPPLER_CONFIG, and branch-local values do NOT propagate to the root; so a token
# written into the `prd_terraform` branch was invisible to the release token and the bridge
# failed "REGISTRY_PUSH_ACCESS_TOKEN_ID/_SECRET missing or empty". Writing to the `prd` root
# fixes it because the release token reads `prd` root ITSELF — NOT because branches inherit it:
# that premise is FALSIFIED (#7159 / ADR-164, 2026-08-02 census — `prd_terraform` does NOT carry
# REGISTRY_PUSH_ACCESS_TOKEN_ID/_SECRET, which `prd` root does). The fix above is unaffected; the
# "keeps every branch working" corollary is withdrawn, not re-derived.
# The earlier `like CI_SSH_ACCESS_TOKEN` analogy was the trap — CI_SSH runs under a
# prd_terraform-capable workflow token; the release workflow does not.
#
# FOLLOWS ITS SOURCE (#12937; Ruled by CTO agent, 2026-11-19). These two secrets used to carry
# `ignore_changes = [value]` on the claim that client_secret "reads EMPTY on refresh" (#4492). That
# is true ONLY for an IMPORTED token: provider 4.52.7's Read never touches client_secret, so a
# Terraform-CREATED token keeps its secret in state across every refresh. The write-once lifecycle
# would have broken the account move: the tunnel phase (ADR-329) recreates `.registry_push` on the
# Soleur account, and the old lifecycle would have planned nothing for `value`, leaving the dead
# old-account pair in Doppler `prd` with `verdict=stale` the only clue. So the lifecycle is gone:
# the tunnel-phase apply updates both secrets IN PLACE (no destroy, no `-replace`).
#   - NEVER adopt this token with `import {}`: an imported token's client_secret IS empty in state,
#     and this secret would then write "" over the live Doppler value.
#   - `replace_triggered_by` is not used: it fires on update/replace of the referenced resource,
#     never on its create, so it could not have carried the first value either.
#   - Rotate by bumping `client_secret_version` on `.registry_push` (an in-place update that returns
#     a new client_secret); this secret follows on the same apply.
resource "doppler_secret" "registry_push_access_token_id" {
  project    = "soleur"
  config     = "prd"
  name       = "REGISTRY_PUSH_ACCESS_TOKEN_ID"
  value      = cloudflare_zero_trust_access_service_token.registry_push.client_id
  visibility = "masked"

  # A state value that reads empty must not overwrite prd.
  lifecycle {
    precondition {
      condition     = cloudflare_zero_trust_access_service_token.registry_push.client_id != ""
      error_message = "registry_push.client_id is empty in state; refusing to blank Doppler prd."
    }
  }
}

resource "doppler_secret" "registry_push_access_token_secret" {
  project    = "soleur"
  config     = "prd"
  name       = "REGISTRY_PUSH_ACCESS_TOKEN_SECRET"
  value      = cloudflare_zero_trust_access_service_token.registry_push.client_secret
  visibility = "masked"

  # A state value that reads empty must not overwrite prd.
  lifecycle {
    precondition {
      condition     = nonsensitive(cloudflare_zero_trust_access_service_token.registry_push.client_secret != "")
      error_message = "registry_push.client_secret is empty in state; refusing to blank Doppler prd."
    }
  }
}

# Alert one week before any CF Access service token expires.
# Cloudflare sends expiring_service_token_alert 7 days pre-expiry.
# Note: this alert fires for ALL service tokens in the account (no per-token
# filtering). Three tokens exist: `github-actions-deploy` (webhook),
# `github-actions-ci-ssh` (CI runner SSH bridge, #4177), and
# `github-actions-registry-push` (CI registry push, #6122); the alert body
# names the specific token.
resource "cloudflare_notification_policy" "service_token_expiry" {
  account_id  = var.cf_account_id
  name        = "CF Access service token expiring"
  description = "Alert when any CF Access service token (github-actions-deploy, github-actions-ci-ssh, or github-actions-registry-push) approaches expiry"
  alert_type  = "expiring_service_token_alert"
  enabled     = true

  email_integration {
    id = var.cf_notification_email
  }
}

output "tunnel_token" {
  value     = cloudflare_zero_trust_tunnel_cloudflared.web.tunnel_token
  sensitive = true
}

# Read by apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh (Guard 3): the tunnel the
# CNAMEs point at, and its account. The account output reads the RESOURCE attribute, not the bare
# variable: a constant-valued output depends on no targeted resource, so a `-target` apply may never
# write it to state.
output "cf_tunnel_id" {
  value = cloudflare_zero_trust_tunnel_cloudflared.web.id
}

output "cf_tunnel_account_id" {
  value = cloudflare_zero_trust_tunnel_cloudflared.web.account_id
}

# The zone the tunnel CNAMEs live in (read by the tunnel-zone authority drift step).
output "cf_tunnel_zone_id" {
  value = cloudflare_record.deploy.zone_id
}
