# Cloudflare R2 native Lock Rules — 10-year (315360000 second) age-based
# retention floor on the cla-evidence bucket.
#
# Cloudflare R2's S3-compatible API does NOT implement the
# PutObjectLockConfiguration surface — verified empirically during the
# 2026-05-16 post-merge bootstrap of PR #3201. The functional equivalent
# is R2's native Lock Rules endpoint:
#   PUT /accounts/{id}/r2/buckets/{name}/lock
# with body `{"rules":[{...}]}`. Age-based rules pin a `maxAgeSeconds`
# floor; combined with `prefix:""` the rule applies bucket-wide and
# delivers the WORM property the GDPR §3.4 balancing test rests on.
#
# The cloudflare/cloudflare provider v4.52.x ships `cloudflare_r2_bucket_lock`
# only for object-key-level rule-based age/date conditions (a different
# feature surface), so the bucket-default Lock Rules PUT remains the
# `null_resource` + `curl` shim below. FW1 in the plan tracks swapping
# when CF ships a native TF resource for this endpoint.
#
# Single source of truth: `local.lock_rule_json` is the only place the
# rule body is constructed. Both the `triggers.config_hash` (which decides
# re-fire) and the `--data` payload (what hits the wire) consume it, so a
# future maintainer editing one cannot silently desync from the other.

locals {
  lock_rule = {
    rules = [{
      id      = "cla-evidence-10yr-retention"
      enabled = true
      prefix  = ""
      condition = {
        type          = "Age"
        maxAgeSeconds = 315360000
      }
    }]
  }
  lock_rule_json = jsonencode(local.lock_rule)
}

resource "null_resource" "cla_evidence_object_lock" {
  depends_on = [cloudflare_r2_bucket.cla_evidence]

  lifecycle {
    precondition {
      condition     = length(trimspace(var.cf_admin_token)) > 0
      error_message = "cf_admin_token must be non-empty when applying Lock Rules."
    }
  }

  triggers = {
    bucket_name = cloudflare_r2_bucket.cla_evidence.name
    account_id  = var.cf_account_id
    config_hash = sha256(local.lock_rule_json)
    token_hash  = sha256(var.cf_admin_token)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    # Pass the admin token via environment and pipe it to curl via --config -
    # so it never appears in `/proc/<pid>/cmdline` or rendered command logs.
    environment = {
      CF_ACCOUNT_ID    = var.cf_account_id
      CF_BUCKET        = cloudflare_r2_bucket.cla_evidence.name
      CF_ADMIN_TOKEN   = var.cf_admin_token
      CF_LOCK_RULE     = local.lock_rule_json
      CF_MAX_AGE_FLOOR = "315360000"
    }
    command = <<-EOT
      set -euo pipefail
      if ! [[ "$CF_ADMIN_TOKEN" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then
        echo "CF Lock Rules PUT refused: CF_ADMIN_TOKEN contains invalid header characters" >&2
        exit 1
      fi
      response=$(printf 'header = "Authorization: Bearer %s"\n' "$CF_ADMIN_TOKEN" | curl --disable --noproxy '*' --max-time 30 -fsS --config - -X PUT \
        "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT_ID/r2/buckets/$CF_BUCKET/lock" \
        -H "Content-Type: application/json" \
        --data "$CF_LOCK_RULE")
      if ! printf '%s' "$response" | jq -e '.success == true' >/dev/null; then
        err_msg=$(printf '%s' "$response" | jq -r '.errors // [] | map("\(.code // "?"): \(.message // "?")") | join("; ")' 2>/dev/null || echo "unparseable-response")
        echo "CF Lock Rules PUT failed: $err_msg" >&2
        exit 1
      fi
      # The PUT reply does not echo the rules (measured 2026-12-20, #13199 P6
      # Step 5: success with no .result.rules while the rule was live), so the
      # shape is asserted on a GET read-back of the live rules instead.
      response=$(printf 'header = "Authorization: Bearer %s"\n' "$CF_ADMIN_TOKEN" | curl --disable --noproxy '*' --max-time 30 -fsS --config - \
        "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT_ID/r2/buckets/$CF_BUCKET/lock")
      # Stricter than `success == true`: assert an active bucket-wide Age rule
      # satisfying the 10-year floor is live. Project only .errors on failure.
      if ! printf '%s' "$response" | jq -e --argjson floor "$CF_MAX_AGE_FLOOR" '
        .success == true
        and (.result.rules | length >= 1)
        and ([.result.rules[]? | select(.enabled == true and (.prefix == null or .prefix == "") and .condition.type == "Age" and (.condition.maxAgeSeconds | type == "number")) | .condition.maxAgeSeconds] | max // 0) >= $floor
      ' >/dev/null; then
        err_msg=$(printf '%s' "$response" | jq -r '.errors // [] | map("\(.code // "?"): \(.message // "?")") | join("; ")' 2>/dev/null || echo "unparseable-response")
        echo "CF Lock Rules read-back failed or rule shape regressed: $err_msg" >&2
        exit 1
      fi
    EOT
  }
}

# Tombstones prefix: the GDPR Art. 17 admin-override flow writes
# `tombstones/<sha>.deleted.json` records. R2 Lock Rules apply bucket-wide
# when `prefix:""`, so the same 10-year `maxAgeSeconds` floor covers the
# tombstones/ prefix automatically. Documented here for inspection clarity
# rather than configured separately.
