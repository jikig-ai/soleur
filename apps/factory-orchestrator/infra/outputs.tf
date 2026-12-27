# Non-sensitive staging identifiers only. Secrets are persisted exclusively to
# Cloudflare Worker secret_text bindings and Doppler `dev_factory_staging`.

output "account_id" {
  description = "Pinned Soleur Cloudflare account ID targeted by this staging root."
  value       = local.cf_account_id
}

output "worker_script_name" {
  description = "Staging Cloudflare Worker script name."
  value       = cloudflare_workers_script.factory_orchestrator.script_name
}

output "dispatch_sink_script_name" {
  description = "Staging Cloudflare Worker dispatch sink script name."
  value       = cloudflare_workers_script.factory_dispatch_sink.script_name
}

output "dispatch_custom_domain_hostname" {
  description = "Custom domain hostname bound to the staging dispatch sink Worker."
  value       = cloudflare_workers_custom_domain.factory_dispatch_sink.hostname
}

output "workflow_name" {
  description = "EU-pinned staging Cloudflare Workflow name."
  value       = cloudflare_workflow.factory_run.workflow_name
}

output "r2_bucket_name" {
  description = "EU-pinned staging R2 ArtifactStore bucket name."
  value       = cloudflare_r2_bucket.factory_artifact_store_eu.name
}

output "compounding_queue_name" {
  description = "EU-pinned staging Cloudflare Queue name."
  value       = cloudflare_queue.factory_compounding_eu.queue_name
}

output "compounding_dlq_name" {
  description = "EU-pinned staging Cloudflare Queue DLQ name."
  value       = cloudflare_queue.factory_compounding_dlq_eu.queue_name
}

output "access_application_domain" {
  description = "Dedicated staging dispatch Access application hostname."
  value       = cloudflare_zero_trust_access_application.factory_staging_dispatch.domain
}

output "doppler_config" {
  description = "Staging Doppler branch config (inherits soleur/dev) holding staging Factory Orchestrator secrets."
  value       = doppler_config.factory_staging.name
}

# factory-runner (ADR-352) identifiers: non-secret, null below the stage that creates them.

output "runner_tunnel_id" {
  description = "factory-runner Cloudflare Tunnel id (null below runner_stage = host)."
  value       = one(cloudflare_zero_trust_tunnel_cloudflared.factory_runner[*].id)
}

output "runner_access_aud" {
  description = "factory-runner Access application AUD tag (null below runner_stage = access)."
  value       = one(cloudflare_zero_trust_access_application.factory_runner[*].aud)
}

output "runner_server_id" {
  description = "factory-runner Hetzner server id (null below runner_stage = host)."
  value       = one(hcloud_server.factory_runner[*].id)
}
