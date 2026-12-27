# (#12867 C-a, F8, #13894 review ruling A) The bastion's connector-identity DSN, read from the Sentry root's
# sensitive output (sentry/connector-identity.tf holds the why). Read ONLY while the bastion is a connector holder:
# an unconditional read would tie every plan of this root (the per-merge apply, the drift job) to the Sentry
# root's state. Off (C-a), the count is 0, nothing is read and the render is unchanged. On (C-b), an absent or
# malformed output yields "" and hcloud_server.bastion's identity precondition refuses the plan.
# The data.terraform_remote_state.sentry block itself lives in main.tf, beside this root's backend: it names the
# same legacy R2 endpoint, so it stays inside the file #13199's shrink list already holds and moves with it at P4.

locals {
  # Sensitive end to end (never nonsensitive()); rendered only inside bastion-cloud-init.yml's connector block.
  bastion_identity_dsn = try(data.terraform_remote_state.sentry[0].outputs.bastion_identity_dsn, "")
  bastion_identity_dsn_parts = try(
    regex("^https://(?P<key>[A-Za-z0-9]+)@(?P<host>[A-Za-z0-9.-]+)/(?P<project>[0-9]+)$", local.bastion_identity_dsn),
    { key = "", host = "", project = "" }
  )
}
