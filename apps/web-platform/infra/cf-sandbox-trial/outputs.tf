output "worker_name" {
  description = "Trial Worker script name."
  value       = var.worker_name
}

output "jurisdiction" {
  description = "Configured Durable Object jurisdiction for placement measurement."
  value       = var.jurisdiction
}

output "max_instances" {
  description = "Pinned container concurrency cap."
  value       = var.max_instances
}

output "sleep_after" {
  description = "Pinned container inactivity shutdown duration."
  value       = var.sleep_after
}

output "trial_duration_hours" {
  description = "Maximum trial lifetime in hours (<= 336)."
  value       = var.trial_duration_hours
}

output "worst_case_total_usd" {
  description = "Deterministic worst-case 100%-busy trial ceiling (USD), enforced <= 50.00."
  value       = local.worst_case_total_usd
}
