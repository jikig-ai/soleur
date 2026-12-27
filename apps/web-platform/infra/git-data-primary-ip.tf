# (keyward slice B-2, #13890, ADR-341) The git-data host's stable public IPv4.
#
# WHY. keyward's prd window pins the IPv4 an enrolling host must come from
# (`keyward-admin window --pin-ipv4`). A provider-assigned address changes on every
# replace, so the pin would always name the previous host. A managed primary IP keeps
# one address across replaces: the server takes it through public_net.ipv4 (git-data.tf).
#
# SHAPE (plan §4, Guard 7):
#   - Created by the PER-MERGE apply (`-target=hcloud_primary_ip.git_data_v4` in
#     apply-web-platform-infra.yml). It names no server: no assignee_id, so the merge plan
#     cannot reach hcloud_server.git_data, which stays an operator-applied exclusion.
#     plugins/soleur/test/terraform-target-parity.test.ts pins that (refClosure has no
#     hcloud_server.*).
#   - In hetznercloud/hcloud 1.63.0, assignee_type is deprecated/optional when assignee_id is
#     unset and the provider returns "unassigned" on create (setting assignee_type = "server"
#     without assignee_id triggers an inconsistent-result error; #14198). The assignment happens
#     when the replace's new server references this IP (transitioning assignee_type from
#     "unassigned" to "server"), and ignore_changes = [assignee_id, assignee_type] keeps the
#     per-merge plan a no-op after that.
#   - auto_delete = false: a server replace must never delete the address (the next host
#     takes it). delete_protection + prevent_destroy: removing the IP releases the pin, so it
#     takes a reviewed `removed {}` block, never a plain destroy (plan §Rollback).
#   - location, not the deprecated datacenter (provider 1.63.0, the locked version).
resource "hcloud_primary_ip" "git_data_v4" {
  name              = "soleur-git-data-ipv4"
  type              = "ipv4"
  auto_delete       = false
  delete_protection = true
  location          = var.location

  labels = {
    "soleur-role" = "git-data"
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [assignee_id, assignee_type]
  }
}

# (PR-D2) Printed in the per-merge apply summary; the post-merge agent copies it into the
# tracking issue's O5 row. The replace job's preconditions read the LIVE value from Hetzner
# instead (C1): this output is for reference only.
output "git_data_primary_ipv4" {
  description = "The git-data host's stable public IPv4 (hcloud_primary_ip.git_data_v4), the address keyward's prd window pins."
  value       = hcloud_primary_ip.git_data_v4.ip_address
}
