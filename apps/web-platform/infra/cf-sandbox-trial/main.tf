# (#9859 Arm D, ADR-325) Cloudflare Sandbox 14-day / USD 50 synthetic trial root.
#
# SEPARATE TERRAFORM ROOT (rung2-rehearsal precedent): disjoint R2 state key and a
# negated path glob in .github/workflows/apply-web-platform-infra.yml so merges
# touching this directory can never fire or reach production web-platform state.
#
# Guardrails enforced structurally here and pinned by tests/trial-guardrails.tftest.hcl
# plus main.test.sh:
#   - Account pinned strictly to the main Soleur account (66d4f93f7397f196544e9fe84c3557c2).
#   - No public route, no workers.dev, no preview_urls, no production zone/Pages/R2 bindings,
#     no Logpush or external sinks, no operator emails or IPs.
#   - Pinned instance_type + max_instances <= 2 + trial_duration_hours <= 336 with
#     worst_case_total_usd <= 50.00 enforced by precondition before any deploy runs.
#   - Live wrangler deploy/delete executes ONLY when enable_live_deploy = true.

terraform {
  backend "s3" {
    bucket                      = "soleur-terraform-state"
    key                         = "web-platform/cf-sandbox-trial/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true
    use_lockfile                = false
  }

  required_version = ">= 1.7"
}

locals {
  # Conservative upper-bound hourly compute + memory + disk rates per container instance
  # (USD/instance-hour) used solely to prove worst-case 100%-busy ceiling <= $50 over 336h.
  # Mirror of worker/src/spend-guard.mjs (tested in parity by worker/test/trial.test.mjs).
  instance_hourly_usd = {
    "lite"       = 0.015
    "basic"      = 0.040
    "standard-1" = 0.080
  }

  # Workers Paid request/CPU + Durable Objects requests/duration/storage ceiling for
  # synthetic trial bursts (USD) plus the mandatory $5.00 safety margin from #9859.
  workers_and_do_ceiling_usd = 5.00
  safety_buffer_usd          = 5.00

  worst_case_container_usd = (
    local.instance_hourly_usd[var.instance_type]
    * var.max_instances
    * var.trial_duration_hours
  )
  worst_case_total_usd = (
    local.worst_case_container_usd
    + local.workers_and_do_ceiling_usd
    + local.safety_buffer_usd
  )

  worker_dir       = "${path.module}/worker"
  wrangler_config  = "${local.worker_dir}/wrangler.jsonc"
  inventory_script = "${local.worker_dir}/src/inventory.mjs"
  worker_bundle_sha = sha256(join("\n", [
    filesha256("${local.worker_dir}/src/index.mjs"),
    filesha256("${local.worker_dir}/src/egress-adapter.mjs"),
    filesha256("${local.worker_dir}/src/inventory.mjs"),
    filesha256("${local.worker_dir}/src/probes.mjs"),
    filesha256("${local.worker_dir}/src/spend-guard.mjs"),
  ]))
}

check "spend_ceiling" {
  assert {
    condition     = local.worst_case_total_usd <= 50.0
    error_message = "Worst-case trial spend ($${local.worst_case_total_usd}) exceeds the #9859 $50.00 ceiling. Lower instance_type, max_instances, or trial_duration_hours."
  }
}

resource "terraform_data" "trial_worker" {
  input = {
    account_id           = var.account_id
    worker_name          = var.worker_name
    instance_type        = var.instance_type
    max_instances        = var.max_instances
    sleep_after          = var.sleep_after
    trial_duration_hours = var.trial_duration_hours
    jurisdiction         = var.jurisdiction
    worst_case_total_usd = local.worst_case_total_usd
    enable_live_deploy   = var.enable_live_deploy
    wrangler_config      = local.wrangler_config
    inventory_script     = local.inventory_script
  }

  triggers_replace = [
    tostring(var.enable_live_deploy),
    var.worker_name,
    var.instance_type,
    tostring(var.max_instances),
    tostring(var.trial_duration_hours),
    var.sleep_after,
    var.jurisdiction,
    local.worker_bundle_sha,
    filesha256(local.wrangler_config),
    filesha256("${local.worker_dir}/Dockerfile"),
  ]

  lifecycle {
    precondition {
      condition     = local.worst_case_total_usd <= 50.0
      error_message = "Refusing plan/apply: worst-case trial spend ($${local.worst_case_total_usd}) exceeds the #9859 USD 50.00 ceiling."
    }
    precondition {
      condition     = !var.enable_live_deploy || (var.cf_api_token != "" && var.trial_control_token != "")
      error_message = "Live deploy requires non-empty cf_api_token (Workers + Containers scoped) and trial_control_token."
    }
  }

  provisioner "local-exec" {
    when        = create
    interpreter = ["bash", "-euo", "pipefail", "-c"]
    environment = {
      CLOUDFLARE_ACCOUNT_ID = var.account_id
      CLOUDFLARE_API_TOKEN  = var.cf_api_token
      TRIAL_CONTROL_TOKEN   = var.trial_control_token
      ENABLE_LIVE_DEPLOY    = tostring(var.enable_live_deploy)
      WRANGLER_CONFIG       = local.wrangler_config
      INVENTORY_SCRIPT      = local.inventory_script
      TRIAL_WORKER_NAME     = var.worker_name
      TRIAL_INSTANCE_TYPE   = var.instance_type
      TRIAL_MAX_INSTANCES   = tostring(var.max_instances)
      TRIAL_DURATION_HOURS  = tostring(var.trial_duration_hours)
      TRIAL_JURISDICTION    = var.jurisdiction
      TRIAL_SLEEP_AFTER     = var.sleep_after
    }
    command = <<-EOT
      if [[ "$ENABLE_LIVE_DEPLOY" != "true" ]]; then
        echo "cf-sandbox-trial: enable_live_deploy=false (dry/offline mode; zero cloud resources created)"
        exit 0
      fi
      # Clear any orphaned Worker script or Container application from an earlier interrupted
      # trial run before creating fresh Durable Object + Container bindings.
      node "$INVENTORY_SCRIPT" --teardown \
        --wait-seconds 60 \
        --account "$CLOUDFLARE_ACCOUNT_ID" \
        --prefix "$TRIAL_WORKER_NAME"
      WRANGLER_PREFIX=""
      RENDERED_CFG=""
      DEPLOY_LOG=""
      cleanup() { rm -rf -- "$WRANGLER_PREFIX" "$RENDERED_CFG" "$DEPLOY_LOG"; }
      trap cleanup EXIT
      WRANGLER_PREFIX="$(mktemp -d)"
      RENDERED_CFG="$(dirname "$WRANGLER_CONFIG")/.wrangler.rendered.$$.json"
      DEPLOY_LOG="$(mktemp)"
      npm install --no-save --ignore-scripts --no-audit --no-fund --prefix "$WRANGLER_PREFIX" wrangler@4.141.0 >/dev/null
      WRANGLER_BIN="$WRANGLER_PREFIX/node_modules/.bin/wrangler"
      TRIAL_EXPIRES_AT="$(node -e 'const h = Number(process.env.TRIAL_DURATION_HOURS); console.log(Date.now() + h * 3600 * 1000);')"
      node -e '
        const fs = require("node:fs");
        const raw = fs.readFileSync(process.env.WRANGLER_CONFIG, "utf8").replace(/^\s*\/\/.*$/gm, "");
        const cfg = JSON.parse(raw);
        cfg.name = process.env.TRIAL_WORKER_NAME;
        fs.writeFileSync(process.argv[1], JSON.stringify(cfg, null, 2));
      ' "$RENDERED_CFG"
      # Wrangler 4.141.0 has a short (~2s) post-upload propagation window when applying
      # Durable Object-managed Container application settings on a fresh DO class; retry up
      # to 3 attempts strictly on that transient message before failing closed.
      DEPLOY_OK=0
      DEPLOY_RC=1
      for attempt in 1 2 3; do
        : > "$DEPLOY_LOG"
        DEPLOY_RC=0
        NO_COLOR=1 FORCE_COLOR=0 "$WRANGLER_BIN" deploy \
          --config "$RENDERED_CFG" \
          --name "$TRIAL_WORKER_NAME" \
          --var "TRIAL_WORKER_NAME:$TRIAL_WORKER_NAME" \
          --var "TRIAL_INSTANCE_TYPE:$TRIAL_INSTANCE_TYPE" \
          --var "TRIAL_MAX_INSTANCES:$TRIAL_MAX_INSTANCES" \
          --var "TRIAL_EXPIRES_AT:$TRIAL_EXPIRES_AT" \
          --var "TRIAL_JURISDICTION:$TRIAL_JURISDICTION" \
          --var "TRIAL_SLEEP_AFTER:$TRIAL_SLEEP_AFTER" >"$DEPLOY_LOG" 2>&1 || DEPLOY_RC=$?
        if [[ "$DEPLOY_RC" -eq 0 ]]; then
          cat "$DEPLOY_LOG"
          DEPLOY_OK=1
          break
        fi
        cat "$DEPLOY_LOG" >&2
        if [[ "$attempt" -lt 3 ]] && node -e '
          const fs = require("node:fs");
          const text = fs.readFileSync(process.argv[1], "utf8")
            .replace(/\x1b\[[0-9;]*m/g, "")
            .replace(/\s+/g, " ")
            .toLowerCase();
          process.exit(text.includes("could not finish applying its durable object-managed container application settings") ? 0 : 1);
        ' "$DEPLOY_LOG"; then
          echo "cf-sandbox-trial: wrangler container settings propagation retry $attempt/2 after 6s..." >&2
          sleep 6
          continue
        fi
        exit "$DEPLOY_RC"
      done
      if [[ "$DEPLOY_OK" -ne 1 ]]; then
        exit "$DEPLOY_RC"
      fi
      printf '%s' "$TRIAL_CONTROL_TOKEN" | "$WRANGLER_BIN" secret put TRIAL_CONTROL_TOKEN \
        --config "$RENDERED_CFG" \
        --name "$TRIAL_WORKER_NAME"
    EOT
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-euo", "pipefail", "-c"]
    environment = {
      CLOUDFLARE_ACCOUNT_ID = self.input.account_id
      ENABLE_LIVE_DEPLOY    = tostring(self.input.enable_live_deploy)
      TRIAL_WORKER_NAME     = self.input.worker_name
      INVENTORY_SCRIPT      = self.input.inventory_script
    }
    command = <<-EOT
      if [[ "$ENABLE_LIVE_DEPLOY" != "true" ]]; then
        echo "cf-sandbox-trial: enable_live_deploy=false (nothing to destroy)"
        exit 0
      fi
      if [[ -z "$${CLOUDFLARE_API_TOKEN:-}" ]]; then
        echo "cf-sandbox-trial: CLOUDFLARE_API_TOKEN is required in the environment for destroy" >&2
        exit 1
      fi
      # Delete Worker script (?force=true) + trial Container applications directly via Cloudflare
      # REST API (avoids wrangler delete's trailing /storage/kv/namespaces probe on no-KV tokens
      # and cleans up orphaned Container apps), then verify zero active instances remain.
      node "$INVENTORY_SCRIPT" --teardown \
        --wait-seconds 60 \
        --account "$CLOUDFLARE_ACCOUNT_ID" \
        --prefix "$TRIAL_WORKER_NAME"
    EOT
  }
}
