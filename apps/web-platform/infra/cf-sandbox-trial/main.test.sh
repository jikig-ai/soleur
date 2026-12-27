#!/usr/bin/env bash
# apps/web-platform/infra/cf-sandbox-trial gate (#9859 Arm D, ADR-325):
# Offline validation of Terraform fmt/validate/test, CLO zero-public-route guards,
# negated push-apply exclusion in apply-web-platform-infra.yml, workflow safety guards,
# and worker unit tests.
#
# Usage: bash main.test.sh [--guard-only]
set -euo pipefail

GUARD_ONLY=0
case "${1:-}" in
  "") ;;
  --guard-only) GUARD_ONLY=1 ;;
  *) printf 'usage: %s [--guard-only]\n' "$0" >&2; exit 2 ;;
esac

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$INFRA_DIR/../../../.." && pwd)"
cd "$INFRA_DIR"

# Keep Terraform plugin/init state completely outside the git checkout.
TF_TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf -- "$TF_TMP_DIR"; }
trap cleanup EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$*"; }

# --- 1. Required files --------------------------------------------------------
for f in main.tf variables.tf outputs.tf tests/trial-guardrails.tftest.hcl worker/wrangler.jsonc worker/Dockerfile worker/src/index.mjs worker/src/inventory.mjs worker/src/egress-adapter.mjs worker/src/probes.mjs worker/src/run-probes.mjs worker/src/spend-guard.mjs; do
  if [[ -f "$INFRA_DIR/$f" && -s "$INFRA_DIR/$f" ]]; then
    ok "file present and non-empty: $f"
  else
    bad "file missing or empty: $f"
  fi
done

# --- 2. Terraform fmt + validate + test (offline, scrubbed env) --------------
if [[ "$GUARD_ONLY" -eq 0 ]]; then
  if command -v terraform >/dev/null 2>&1; then
    if (unset "${!TF_CLI_ARGS@}" "${!TF_LOG@}"; TF_DATA_DIR="$TF_TMP_DIR" terraform fmt -check -recursive .) >/dev/null; then
      ok "terraform fmt -check -recursive"
    else
      bad "terraform fmt -check -recursive"
    fi
    if (unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"; TF_DATA_DIR="$TF_TMP_DIR" terraform init -backend=false -input=false) >/dev/null; then
      ok "terraform init -backend=false"
    else
      bad "terraform init -backend=false"
    fi
    if (unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"; TF_DATA_DIR="$TF_TMP_DIR" terraform validate -no-color) >/dev/null; then
      ok "terraform validate"
    else
      bad "terraform validate"
    fi
    TF_TEST_RC=0
    TF_TEST_OUT="$(
      (
        unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"
        TF_DATA_DIR="$TF_TMP_DIR" terraform test -no-color
      ) 2>&1
    )" || TF_TEST_RC=$?
    if [[ "$TF_TEST_RC" -eq 0 ]] && grep -qE '^Success![[:space:]]+[1-9][0-9]*[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$' <<<"$TF_TEST_OUT"; then
      ok "terraform test -no-color"
    else
      bad "terraform test -no-color failed (rc=$TF_TEST_RC): $TF_TEST_OUT"
    fi
  else
    bad "terraform binary not found on PATH"
  fi
fi

# --- 3. Disjoint state key & production-apply exclusion ----------------------
if grep -qF 'key                         = "web-platform/cf-sandbox-trial/terraform.tfstate"' "$INFRA_DIR/main.tf"; then
  ok "disjoint R2 state key pinned"
else
  bad "missing disjoint R2 state key in main.tf"
fi

APPLY_WF="$REPO_ROOT/.github/workflows/apply-web-platform-infra.yml"
PUSH_PATHS="$(awk '/^on:$/{o=1;next} o&&/^[a-z]/{exit} o&&/^  push:$/{p=1;next} o&&p&&/^  [a-z_]+:/{exit} p{print}' "$APPLY_WF")"
INC_LINE="$(grep -nFx '      - "apps/web-platform/infra/**"' <<<"$PUSH_PATHS" | head -n1 | cut -d: -f1 || true)"
EXC_LINE="$(grep -nFx '      - "!apps/web-platform/infra/cf-sandbox-trial/**"' <<<"$PUSH_PATHS" | head -n1 | cut -d: -f1 || true)"
if [[ -n "$INC_LINE" && -n "$EXC_LINE" && "$EXC_LINE" -gt "$INC_LINE" ]]; then
  ok "apply-web-platform-infra.yml excludes cf-sandbox-trial/** after apps/web-platform/infra/** in on.push.paths"
else
  bad "apply-web-platform-infra.yml missing ordered negated glob for cf-sandbox-trial/** in on.push.paths"
fi

TRIAL_WF="$REPO_ROOT/.github/workflows/cf-sandbox-trial.yml"
ON_BLOCK="$(awk '/^on:$/{o=1;next} o&&/^[a-z]/{exit} o{print}' "$TRIAL_WF")"
if [[ -f "$TRIAL_WF" ]] \
   && grep -qE '^  workflow_dispatch:$' <<<"$ON_BLOCK" \
   && ! grep -qE '^  (pull_request|pull_request_target|push|schedule|workflow_call|merge_group):' <<<"$ON_BLOCK" \
   && grep -qE '^[[:space:]]*contents:[[:space:]]*read[[:space:]]*$' "$TRIAL_WF" \
   && ! grep -qE '^[[:space:]]*[a-z-]+:[[:space:]]*write[[:space:]]*$' "$TRIAL_WF" \
   && grep -qF 'RUN-CF-SANDBOX-TRIAL' "$TRIAL_WF" \
   && grep -qE '^[[:space:]]*group:[[:space:]]*cf-sandbox-trial-state[[:space:]]*$' "$TRIAL_WF" \
   && grep -qE '^[[:space:]]*cancel-in-progress:[[:space:]]*false[[:space:]]*$' "$TRIAL_WF" \
   && grep -qE '^[[:space:]]*environment:[[:space:]]*web-platform-infra-apply[[:space:]]*$' "$TRIAL_WF" \
   && awk '/^      dry_run:$/{d=1;next} d&&/^      [a-z_]+:$/{exit} d&&/^        default:[[:space:]]*true$/{ok=1} END{exit(ok?0:1)}' "$TRIAL_WF" \
   && awk '/^      run_probes:$/{d=1;next} d&&/^      [a-z_]+:$/{exit} d&&/^        default:[[:space:]]*false$/{ok=1} END{exit(ok?0:1)}' "$TRIAL_WF"; then
  ok "cf-sandbox-trial.yml is workflow_dispatch-only, read-only permissions, dry_run=true default, confirm/env/concurrency gated"
else
  bad "cf-sandbox-trial.yml missing required safety guards"
fi

# --- 4. CLO zero-public-route & zero-PII static guards -----------------------
if grep -qE '"workers_dev"[[:space:]]*:[[:space:]]*false' "$INFRA_DIR/worker/wrangler.jsonc" \
   && grep -qE '"preview_urls"[[:space:]]*:[[:space:]]*false' "$INFRA_DIR/worker/wrangler.jsonc" \
   && ! grep -qiE 'workers_dev.*true|preview_urls.*true|"routes?"[[:space:]]*:|"env"[[:space:]]*:|"r2_buckets"[[:space:]]*:|"kv_namespaces"[[:space:]]*:|"d1_databases"[[:space:]]*:|"queues"[[:space:]]*:|"services"[[:space:]]*:|"logpush"[[:space:]]*:|"tail_consumers"[[:space:]]*:' "$INFRA_DIR/worker/wrangler.jsonc"; then
  ok "wrangler.jsonc zero-public-route / no-prod-bindings / no-Logpush guard"
else
  bad "wrangler.jsonc violates #9859 zero-public-route / no-prod-bindings / no-Logpush guardrail"
fi

if grep -qiE '@soleur\.ai|@jikigai\.com|@operai\.sh' "$INFRA_DIR/main.tf" "$INFRA_DIR/variables.tf" "$INFRA_DIR/worker/wrangler.jsonc" "$INFRA_DIR/worker/src/"*.mjs; then
  bad "operator email found in trial Terraform or Worker source"
else
  ok "zero operator emails in trial Terraform and Worker source"
fi

STRIPPED_DEPLOY="$(sed 's/#.*$//' "$INFRA_DIR/main.tf" "$TRIAL_WF")"
if ! grep -qiE 'wrangler[^[:cntrl:]]*delete' <<<"$STRIPPED_DEPLOY" \
   && grep -qF 'inventory.mjs --teardown' "$TRIAL_WF" \
   && grep -qF "node \"\$INVENTORY_SCRIPT\" --teardown" "$INFRA_DIR/main.tf"; then
  ok "direct REST teardown wired via inventory.mjs --teardown (zero wrangler delete KV probe)"
else
  bad "main.tf or cf-sandbox-trial.yml missing inventory.mjs --teardown wiring or still invokes wrangler delete"
fi

# --- 5. Offline Node unit tests ----------------------------------------------
if node --test "$INFRA_DIR/worker/test/trial.test.mjs"; then
  ok "worker/test/trial.test.mjs"
else
  bad "worker/test/trial.test.mjs failed"
fi

printf '\n=== cf-sandbox-trial: %d passed, %d failed ===\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
