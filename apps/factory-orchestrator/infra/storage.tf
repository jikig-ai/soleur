# EU-pinned R2 ArtifactStore + retention-class-first lifecycle TTLs + EU Queues
# for ADR-344 Gate 2 async Compound & Forensics.
#
# Every R2 store in this file is ledgered in scripts/encryption-posture-ledger.json
# per ADR-140 R7 (`scripts/lint-encryption-posture.py`).

resource "cloudflare_r2_bucket" "factory_artifact_store_eu" {
  account_id   = local.cf_account_id
  name         = "soleur-factory-artifacts-staging-eu"
  jurisdiction = "eu"
  location     = "weur"

  lifecycle {
    prevent_destroy = true
  }
}

# R2 lifecycle rules match strictly on leading prefix (no mid-key wildcards),
# matching `buildArtifactKey()` in apps/factory-orchestrator/worker/src/compounding-pipeline.ts.
# Rules are ordered alphabetically by `id` to match Cloudflare R2 API response order
# so `terraform plan` converges to zero drift.
resource "cloudflare_r2_bucket_lifecycle" "factory_artifact_store_eu" {
  account_id   = local.cf_account_id
  bucket_name  = cloudflare_r2_bucket.factory_artifact_store_eu.name
  jurisdiction = "eu"

  rules = [
    {
      id      = "erased-tenants-30d"
      enabled = true
      conditions = {
        prefix = "v1/erased-tenants/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 2592000
          type    = "Age"
        }
      }
    },
    {
      id      = "forensic-transcripts-30d"
      enabled = true
      conditions = {
        prefix = "v1/forensic-transcripts/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 2592000
          type    = "Age"
        }
      }
    },
    {
      id      = "stage-manifests-90d"
      enabled = true
      conditions = {
        prefix = "v1/stage-manifests/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 7776000
          type    = "Age"
        }
      }
    },
    {
      id      = "structured-evidence-90d"
      enabled = true
      conditions = {
        prefix = "v1/structured-evidence/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 7776000
          type    = "Age"
        }
      }
    },
  ]
}

resource "cloudflare_queue" "factory_compounding_eu" {
  account_id   = local.cf_account_id
  queue_name   = "soleur-factory-compounding-staging-eu"
  jurisdiction = "eu"

  settings = {
    delivery_delay           = 0
    message_retention_period = 345600
  }
}

resource "cloudflare_queue" "factory_compounding_dlq_eu" {
  account_id   = local.cf_account_id
  queue_name   = "soleur-factory-compounding-dlq-staging-eu"
  jurisdiction = "eu"

  settings = {
    delivery_delay           = 0
    message_retention_period = 345600
  }
}

resource "cloudflare_queue_consumer" "factory_compounding_eu" {
  account_id        = local.cf_account_id
  queue_id          = cloudflare_queue.factory_compounding_eu.queue_id
  type              = "worker"
  script_name       = cloudflare_workers_script.factory_orchestrator.script_name
  dead_letter_queue = cloudflare_queue.factory_compounding_dlq_eu.queue_name

  settings = {
    batch_size       = 10
    max_retries      = 3
    max_wait_time_ms = 5000
    retry_delay      = 30
  }
}
