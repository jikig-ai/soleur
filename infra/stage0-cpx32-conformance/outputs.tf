# Non-sensitive outputs for infra/stage0-cpx32-conformance (Ref #9844, #9859, #14941).

output "conformance_host_name" {
  description = "Disposable conformance host name (prefixed soleur-stage0-cpx32-)."
  value       = local.host_name
}

output "conformance_server_id" {
  description = "Disposable Hetzner server ID."
  value       = hcloud_server.conformance.id
}

output "conformance_firewall_id" {
  description = "Disposable Hetzner firewall ID."
  value       = hcloud_firewall.conformance.id
}

output "conformance_ssh_key_id" {
  description = "Disposable Hetzner SSH key ID."
  value       = hcloud_ssh_key.conformance.id
}

output "nte_cap_usd" {
  description = "Hard USD NTE spend ceiling enforced by this root."
  value       = local.nte_cap_usd
}

output "worst_case_net_eur" {
  description = "Worst-case net EUR spend for max_hours at live hel1 cpx32 + IPv4 catalog rates."
  value       = local.worst_case_net_eur
}

output "worst_case_vat_incl_usd" {
  description = "Worst-case VAT-inclusive USD spend upper bound (1.20x VAT * 1.20x EUR/USD)."
  value       = local.worst_case_vat_incl_usd
}

output "max_hours" {
  description = "Configured upper-bound wall-clock lifetime in hours."
  value       = var.max_hours
}
