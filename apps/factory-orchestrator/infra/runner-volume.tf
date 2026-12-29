# Unstaged (runner_enabled), host-lifetime: the runner state volume (ADR-352 D7, D14). The host
# opens it as LUKS2 (apps/factory-runner/host/luks-open.sh, Guard 4) through
# /dev/disk/by-id/scsi-0HC_Volume_<id>, so `format` stays unset and Hetzner never writes a
# filesystem. delete_protection plus prevent_destroy: decommission is two committed diffs
# (runbook section 7.3). No snapshot or backup resource exists for it (main.test.sh pins that).

resource "hcloud_volume" "factory_runner_state" {
  count = local.runner_unstaged_count

  name              = "factory-runner-state-stg"
  size              = 10
  location          = var.runner_location
  delete_protection = true

  labels = {
    app = "factory-runner"
    env = "staging"
  }

  lifecycle {
    prevent_destroy = true
  }
}
