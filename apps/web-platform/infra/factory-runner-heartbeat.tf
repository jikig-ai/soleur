# Factory-runner staging heartbeat (ADR-352 F23, #14504 part 1).
#
# Feeder: factory-runner-heartbeat.timer on the factory-runner host (apps/factory-runner/host), whose
# Terraform root is apps/factory-orchestrator/infra, not this one. The ping URL reaches Doppler
# soleur-factory-runner/stg only through scripts/create-betterstack-source.sh at stage A1, so this file
# declares no doppler_secret.
#
# Born paused and NOT on the per-merge arm list (arm-heartbeats.sh): it is armed only by
# `arm-heartbeats.sh --arm-one soleur-factory-runner-stg --id <id>` after the A3 verification
# (runbook adr-344-factory-runner-tunnel-cutover.md section 3.4). runner-apply.sh pauses it before any
# host remove or replace and prints the re-arm form. runner-scripts.test.sh pins `name` to
# create-betterstack-source.sh NAME= and keeps it off the arm list.
#
# Removal (runbook section 7.3 step 4): in a PR carrying no other destructive change, delete this block,
# its heartbeat-manifest.ts row and the runner-scripts.test.sh name check, but KEEP the -target line in
# apply-web-platform-infra.yml. A bare -target on an address with no configuration plans its destroy;
# without it Terraform plans "No changes" and leaves the heartbeat in state. The destroy guard counts it,
# so the merge commit needs a line containing exactly [ack-destroy] (which acks every delete in that plan,
# hence the isolated PR). Drop the -target only after that apply logs
# `betteruptime_heartbeat.factory_runner_stg: Destruction complete`.
resource "betteruptime_heartbeat" "factory_runner_stg" {
  name      = "soleur-factory-runner-stg"
  period    = 60
  grace     = 180
  call      = false
  sms       = false
  email     = true
  push      = false
  team_wait = 0
  # Literal name of the only team in this Better Stack workplace (case-sensitive provider lookup).
  team_name  = "Your team"
  policy_id  = var.betterstack_paid_tier ? betteruptime_policy.inngest[0].id : null
  paused     = true
  sort_index = 0

  lifecycle {
    # Armed live by `arm-heartbeats.sh --arm-one` after A3; later applies must not re-pause it.
    ignore_changes = [paused]
  }
}
