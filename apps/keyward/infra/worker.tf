locals {
  worker_src = "${path.module}/../worker/src"
  # Every module except the entry point. index.js goes in content_file.
  # Guard 3 (main.test.sh) pins both locals token-for-token and refuses any file
  # in worker/src other than a top-level *.js, so the deploy set is its scan set.
  worker_modules = toset([for f in fileset(local.worker_src, "*.js") : f if f != "index.js"])
}

resource "cloudflare_workers_script" "keyward" {
  account_id     = var.cf_account_id
  script_name    = "keyward"
  main_module    = "index.js"
  content_file   = "${local.worker_src}/index.js"
  content_sha256 = filesha256("${local.worker_src}/index.js")
  content_type   = "application/javascript+module"

  files = {
    for f in local.worker_modules : f => {
      content_file = "${local.worker_src}/${f}"
      content_type = "application/javascript+module"
    }
  }

  compatibility_date = "2026-11-01"

  # The ONLY binding (CTO C2). The deploy watcher refuses any other.
  bindings = [
    {
      type       = "durable_object_namespace"
      name       = "KEYWARD"
      class_name = "KeywardDO"
    },
  ]

  migrations = {
    new_tag            = "v1"
    new_sqlite_classes = ["KeywardDO"]
  }

  # Workers Logs on; invocation logs off, so request bodies are never logged.
  observability = {
    enabled = true
    logs = {
      enabled         = true
      invocation_logs = false
    }
  }

  # Destroying or replacing this script deletes the KeywardDO namespace and
  # with it every label's KEK and unacknowledged age_r: there is no other copy.
  # Guard 3 (main.test.sh) requires this block, allows nothing in it but
  # prevent_destroy (no ignore_changes, no replace_triggered_by), and pins
  # `migrations` plus main_module/content_file/content_sha256/files.
  lifecycle {
    prevent_destroy = true
  }
}

# workers.dev and preview URLs off: the custom domain is the only way in.
resource "cloudflare_workers_script_subdomain" "keyward" {
  account_id       = var.cf_account_id
  script_name      = cloudflare_workers_script.keyward.script_name
  enabled          = false
  previews_enabled = false
}

resource "cloudflare_workers_custom_domain" "keyward" {
  account_id       = var.cf_account_id
  zone_id          = var.cf_zone_id
  hostname         = "keyward.soleur.ai"
  service          = cloudflare_workers_script.keyward.script_name
  previews_enabled = false
}
