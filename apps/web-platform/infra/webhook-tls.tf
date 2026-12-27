# TLS for the deploy.soleur.ai final hop on the Hetzner private network (#13782, Epic #13780 Wave 1).
#
# The Cloudflare Tunnel connector (web-2, 10.0.1.11; and optional bastion, 10.0.1.70) proxies
# deploy.soleur.ai to web-1's stunnel :9443, which proxies to webhook on loopback :9000 (ADR-346).
#
# Per CTO Rulings T1-T3 (2026-12-12), R1-R9 (2026-12-17), and ADR-346 (accepted):
#   - A dedicated stunnel4 TLS 1.3 terminator (soleur-webhook-tls.service) listens on
#     <private_ip>:9443 on every web host (web-1, web-2, and fresh cattle web hosts) and
#     forwards to 127.0.0.1:9000.
#   - This file owns the shared multi-IP-SAN ECDSA P-256 leaf-as-trust-anchor keypair and its
#     isolated Doppler project (soleur-webhook-tls/prd). Superseded 2026-12-17 (#14081 PR 1):
#     all web hosts share terminator key custody via revocable read-only doppler_service_token.webhook_tls_web,
#     while the Next.js container (soleur/prd, UID 1001) and bastion never receive WEBHOOK_TLS_KEY.
#   - #13782 PR 1/PR 2 cut tunnel.tf's deploy. route over to https://<web-1 private_ip>:9443 + ca_pool;
#     #14081 PR 1 stages web-2:9443, cross-host verification, and fresh-host activation ahead of PR 2a/2b.
#
# FOUR INVARIANTS (mirroring inngest-tls.tf / ADR-294):
#   1. Isolated doppler_project.webhook_tls + doppler_environment.webhook_tls_prd both carry
#      prevent_destroy = true; Doppler branch configs inherit prd root (#6167 / ADR-220 / ADR-294),
#      so only a separate project provides bidirectional least privilege.
#   2. NO early_renewal_hours on tls_self_signed_cert.webhook_tls. Inside that window Terraform
#      plans a replace, prevent_destroy blocks it, and per-merge applies fail. Expiry is watched
#      by soleur-webhook-tls-health.timer (< 90 days -> SOLEUR_WEBHOOK_TLS_REFUSED).
#   3. prevent_destroy = true on key AND cert: regenerating either changes the pinned CA on
#      connectors and the served cert on web hosts at once, which must be a coordinated rotation.
#   4. NOTHING IN hcloud_server.web user_data MAY REFERENCE tls_*.webhook_tls OR
#      doppler_secret.webhook_tls_* directly: fresh web hosts fetch WEBHOOK_TLS_CA from Doppler
#      soleur/prd at boot (soleur-host-bootstrap.sh) and receive ONLY the revocable read token
#      doppler_service_token.webhook_tls_web.key (#14081 CTO R3) so soleur-webhook-tls-activate
#      fetches key/cert into tmpfs at boot without ever putting key material into user_data.

resource "doppler_project" "webhook_tls" {
  name        = "soleur-webhook-tls"
  description = "Isolated TLS keypair for deploy.soleur.ai private-network webhook terminator (#13782)"

  lifecycle {
    prevent_destroy = true
  }
}

resource "doppler_environment" "webhook_tls_prd" {
  project = doppler_project.webhook_tls.name
  slug    = "prd"
  name    = "Production"

  lifecycle {
    prevent_destroy = true
  }
}

resource "doppler_service_token" "webhook_tls_web" {
  project = doppler_project.webhook_tls.name
  config  = doppler_environment.webhook_tls_prd.slug
  name    = "webhook-tls-web-read"
  access  = "read"

  lifecycle {
    create_before_destroy = true
  }
}

resource "tls_private_key" "webhook_tls" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"

  lifecycle {
    # Never re-issue in place: rotate through ADR-346 "Trust-anchor rotation" (three PRs, a separate _next pair).
    prevent_destroy = true
  }
}

resource "tls_self_signed_cert" "webhook_tls" {
  private_key_pem = tls_private_key.webhook_tls.private_key_pem

  subject {
    common_name  = "soleur-webhook-tls"
    organization = "Soleur"
  }

  # Multi-host private IP SANs (mirroring proxy-tls.tf) so future web-1 retirement needs no re-issue.
  ip_addresses = [for h in values(var.web_hosts) : h.private_ip]

  # 10 years: long-lived by design; soleur-webhook-tls-health.timer pages < 90 days before expiry.
  validity_period_hours = 87600

  # Explicit: leaf-as-trust-anchor (CA:FALSE) cannot issue certs for other endpoints.
  is_ca_certificate = false

  allowed_uses = [
    "digital_signature",
    "key_encipherment",
    "server_auth",
  ]

  lifecycle {
    # Never re-issue in place: rotate through ADR-346 "Trust-anchor rotation" (three PRs, a separate _next pair).
    prevent_destroy = true
    # (#6964 / #13782) Prevent ForceNew plan failures when var.web_hosts evolves; re-issuing SANs is a
    # deliberate coordinated rotation, never an apply error. Since #14081 PR 2a (CTO C6) the postcondition
    # below makes the two directions differ: retiring web-1 still plans cleanly (the stored SANs stay a
    # superset of the roster), but adding web-3 is refused at plan time until the ADR-346 rotation.
    ignore_changes = [ip_addresses]
    # (#14081 PR 2a, CTO C6) ignore_changes hides SAN drift, so a roster host missing from the stored cert would
    # only surface as every peer dial to it failing verification. self is the planned value, which under
    # ignore_changes is the prior state's ip_addresses: measured with a scratch terraform_data and
    # tls_self_signed_cert repro (Terraform 1.10.5 as in CI and 1.17.3, tls 4.4.2), it is evaluated on a no-op plan and
    # refuses an added host, passes a retired one, and is skipped only when a -target excludes this resource.
    # A precondition cannot reference self, hence a postcondition.
    postcondition {
      condition     = alltrue([for h in values(var.web_hosts) : contains(self.ip_addresses, h.private_ip)])
      error_message = "A var.web_hosts private_ip is missing from the webhook TLS cert's IP SANs (ignore_changes = [ip_addresses] hides the drift). Every peer dial to that host would fail verification (curl rc 60, tls_error). Add a host per ADR-346 \"Trust-anchor rotation\" > \"Adding a web host\": mint _next with the roster IPs plus the new host's IP supplied explicitly, complete the swap and retire the old cert, and only then add the host to var.web_hosts."
    }
  }
}

# Private key -> isolated Doppler project (read only by soleur-webhook-tls.service ExecStartPre on web hosts).
resource "doppler_secret" "webhook_tls_key" {
  project    = doppler_project.webhook_tls.name
  config     = doppler_environment.webhook_tls_prd.slug
  name       = "WEBHOOK_TLS_KEY"
  value      = tls_private_key.webhook_tls.private_key_pem
  visibility = "masked"
}

# Leaf certificate -> isolated Doppler project (served by stunnel4 on web hosts :9443).
resource "doppler_secret" "webhook_tls_cert" {
  project    = doppler_project.webhook_tls.name
  config     = doppler_environment.webhook_tls_prd.slug
  name       = "WEBHOOK_TLS_CERT"
  value      = tls_self_signed_cert.webhook_tls.cert_pem
  visibility = "masked"
}

# Public certificate (base64 PEM) -> soleur/prd so fresh web hosts install /etc/soleur/webhook-tls-ca.pem
# before cloudflared starts without coupling hcloud_server.web user_data to tls_self_signed_cert.webhook_tls.
resource "doppler_secret" "webhook_tls_ca" {
  project    = "soleur"
  config     = "prd"
  name       = "WEBHOOK_TLS_CA"
  value      = base64encode(tls_self_signed_cert.webhook_tls.cert_pem)
  visibility = "masked"
}
