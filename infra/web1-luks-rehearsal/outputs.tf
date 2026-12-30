# Non-sensitive metadata outputs for Gate G1 Layer 2 disposable LUKS rehearsal (Ref #14081).
# Passphrases, private keys, and tokens are NEVER exported as outputs.

output "rehearsal_host_name" {
  description = "Disposable rehearsal host label for the active phase."
  value       = local.rehearsal_host_name
}

output "rehearsal_volume_name" {
  description = "Disposable synthetic LUKS volume name."
  value       = hcloud_volume.web1_rehearsal_luks.name
}

output "rehearsal_volume_id" {
  description = "Disposable synthetic LUKS volume ID."
  value       = hcloud_volume.web1_rehearsal_luks.id
}

output "rehearsal_server_id" {
  description = "Disposable rehearsal server ID (null when attach_server = false)."
  value       = var.attach_server ? hcloud_server.rehearsal[0].id : null
}

output "worst_case_net_eur" {
  description = "Worst-case net rehearsal cost in EUR for the configured server_type and max_hours."
  value       = local.worst_case_net_eur
}

output "worst_case_vat_incl_eur" {
  description = "Worst-case VAT-inclusive (20% upper bound) rehearsal cost in EUR."
  value       = local.worst_case_vat_incl_eur
}

output "nte_cap_eur" {
  description = "CFO-approved not-to-exceed rehearsal spend cap in EUR."
  value       = local.nte_cap_eur
}

output "max_hours" {
  description = "Configured wall-clock ceiling in hours."
  value       = var.max_hours
}
