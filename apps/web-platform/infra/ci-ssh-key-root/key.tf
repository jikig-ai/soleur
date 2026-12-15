# The CI SSH key. The C2 rotation gate (tests/scripts/lib/jump-holder-gate.sh) matches these two addresses by name in
# every root that declares them (tests/scripts/test-jump-holder-gate.sh KEY_ROOTS, K1 and K2), so a rename here is a
# gate bypass and fails both suites. Superseded by Track A (#10582); teardown-enabled in PR A (2026-12-15).
resource "tls_private_key" "ci_ssh" {
  algorithm = "ED25519"
}

# The private half, in the narrow project only (never prd_terraform). Superseded by Track A (#10582) and scheduled for teardown in PR A.
resource "doppler_secret" "deploy_ssh_private_key" {
  project    = doppler_project.ci_ssh.name
  config     = doppler_environment.ci_ssh_prd.slug
  name       = "DEPLOY_SSH_PRIVATE_KEY"
  value      = tls_private_key.ci_ssh.private_key_openssh
  visibility = "masked"
}
