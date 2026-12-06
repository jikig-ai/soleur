# No output carries a secret, the KEK or a passphrase (Guard 3).
output "keyward_url" {
  description = "Public base URL of keyward."
  value       = "https://${cloudflare_workers_custom_domain.keyward.hostname}"
}

output "keyward_script_name" {
  description = "Worker script name, read by the deploy watcher."
  value       = cloudflare_workers_script.keyward.script_name
}
