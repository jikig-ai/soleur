# Staging Factory Orchestrator Worker, SQLite Durable Objects (`MainGuardDOEntrypoint`,
# `CallbackInboxDOEntrypoint`), and EU-pinned Cloudflare Workflows (`FactoryRunWorkflowEntrypoint`,
# `RunnerPurgeWorkflowEntrypoint`).
#
# Modeled on apps/keyward/infra/worker.tf:
# - Compiled ESM bundle (`worker/dist/index.js`) pinned by content_sha256 and checked by main.test.sh
# - invocation_logs = false so request bodies/headers are never logged
# - previews_enabled = false so undeployed preview URLs cannot bind MainGuardDO
# - lifecycle { prevent_destroy = true } protects DO namespaces from accidental destruction

resource "cloudflare_workers_script" "factory_orchestrator" {
  account_id     = local.cf_account_id
  script_name    = local.script_name
  main_module    = "index.js"
  content_file   = local.worker_dist_file
  content_sha256 = filesha256(local.worker_dist_file)
  content_type   = "application/javascript+module"

  # Keep compatibility_date pinned to 2026-11-01 while explicitly opting into
  # WHATWG fetch({ redirect: "error" }) (default only at >= 2026-12-22 in workerd),
  # preserving SSRF/credential-forwarding protection across Supabase PostgREST,
  # tunnel dispatch, and GitHub App calls (ADR-344 Gate 3 DR-5/DR-7).
  compatibility_date  = "2026-11-01"
  compatibility_flags = ["fetch_redirect_error"]

  bindings = [
    {
      type       = "durable_object_namespace"
      name       = "MAIN_GUARD_DO"
      class_name = "MainGuardDOEntrypoint"
    },
    {
      type       = "durable_object_namespace"
      name       = "CALLBACK_INBOX_DO"
      class_name = "CallbackInboxDOEntrypoint"
    },
    {
      type          = "workflow"
      name          = "FACTORY_WORKFLOW"
      workflow_name = local.workflow_name
      class_name    = "FactoryRunWorkflowEntrypoint"
    },
    {
      type          = "workflow"
      name          = "RUNNER_PURGE_WORKFLOW"
      workflow_name = local.runner_purge_workflow_name
      class_name    = "RunnerPurgeWorkflowEntrypoint"
    },
    {
      type         = "r2_bucket"
      name         = "ARTIFACT_BUCKET"
      bucket_name  = cloudflare_r2_bucket.factory_artifact_store_eu.name
      jurisdiction = "eu"
    },
    {
      type       = "queue"
      name       = "COMPOUNDING_QUEUE"
      queue_name = cloudflare_queue.factory_compounding_eu.queue_name
    },
    {
      type = "plain_text"
      name = "WORKER_ORIGIN"
      text = var.worker_origin
    },
    {
      type = "plain_text"
      name = "FACTORY_STAGING_DISPATCH_URL"
      text = local.dispatch_url
    },
    {
      type = "secret_text"
      name = "CALLBACK_HMAC_SECRET"
      text = random_password.callback_hmac_secret.result
    },
    {
      type = "secret_text"
      name = "FACTORY_DISPATCH_HMAC_SECRET"
      text = random_password.dispatch_hmac_secret.result
    },
    {
      type = "secret_text"
      name = "MAIN_GUARD_INTERNAL_SECRET"
      text = random_password.main_guard_internal_secret.result
    },
    {
      type = "secret_text"
      name = "REPAIR_ATTESTATION_SECRET"
      text = random_password.repair_attestation_secret.result
    },
    {
      type = "secret_text"
      name = "PRIVACY_HMAC_SECRET"
      text = random_password.privacy_hmac_secret.result
    },
    {
      type = "secret_text"
      name = "FACTORY_STAGING_ACCESS_CLIENT_ID"
      text = cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_id
    },
    {
      type = "secret_text"
      name = "FACTORY_STAGING_ACCESS_CLIENT_SECRET"
      text = cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_secret
    },
    {
      type = "plain_text"
      name = "FACTORY_SUPABASE_URL"
      text = var.factory_supabase_url
    },
    {
      type = "secret_text"
      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"
      text = var.factory_supabase_service_role_key
    },
  ]

  migrations = {
    new_tag = "v1"
    new_sqlite_classes = [
      "MainGuardDOEntrypoint",
      "CallbackInboxDOEntrypoint",
    ]
  }

  # Workers Logs enabled for structured allowlisted telemetry; invocation_logs
  # stays false so request bodies and headers are never captured.
  observability = {
    enabled = true
    logs = {
      enabled         = true
      invocation_logs = false
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_workflow" "factory_run" {
  account_id    = local.cf_account_id
  workflow_name = local.workflow_name
  script_name   = cloudflare_workers_script.factory_orchestrator.script_name
  class_name    = "FactoryRunWorkflowEntrypoint"
  jurisdiction  = "eu"
}

# Durable Art. 17 runner purge (CTO rulings T7, F6, F19): one instance per erased tenant hash,
# created whenever a runner purge config resolves, whatever the dispatch mode. Ungated by
# runner_stage: Apply 0 creates it. Params are the tenant hash and deadline only.
resource "cloudflare_workflow" "runner_purge" {
  account_id    = local.cf_account_id
  workflow_name = local.runner_purge_workflow_name
  script_name   = cloudflare_workers_script.factory_orchestrator.script_name
  class_name    = "RunnerPurgeWorkflowEntrypoint"
  jurisdiction  = "eu"
}

resource "cloudflare_workers_script_subdomain" "factory_orchestrator" {
  account_id       = local.cf_account_id
  script_name      = cloudflare_workers_script.factory_orchestrator.script_name
  enabled          = true
  previews_enabled = false
}
