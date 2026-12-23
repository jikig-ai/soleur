#!/usr/bin/env bash
# apps/web-platform/infra/cf-sandbox-trial gate (#9859 Arm D, ADR-325):
# Offline validation of Terraform fmt/validate/test, CLO zero-public-route guards,
# negated push-apply exclusion in apply-web-platform-infra.yml, and worker unit tests.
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

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$*"; }

# --- 1. Required files & .pr-plan-skip sentinel ------------------------------
for f in main.tf variables.tf outputs.tf .pr-plan-skip tests/trial-guardrails.tftest.hcl worker/wrangler.jsonc worker/Dockerfile worker/src/index.mjs worker/src/inventory.mjs worker/src/egress-adapter.mjs worker/src/spend-guard.mjs; do
  if [[ -f "$INFRA_DIR/$f" && -s "$INFRA_DIR/$f" ]]; then
    ok "file present and non-empty: $f"
  else
    bad "file missing or empty: $f"
  fi
done

# --- 2. Terraform fmt + validate + test (offline, scrubbed env) --------------
if [[ "$GUARD_ONLY" -eq 0 ]]; then
  if command -v terraform >/dev/null 2>&1; then
    if (unset "${!TF_CLI_ARGS@}" "${!TF_LOG@}"; terraform fmt -check -recursive .) >/dev/null; then
      ok "terraform fmt -check -recursive"
    else
      bad "terraform fmt -check -recursive"
    fi
    if (unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"; terraform init -backend=false -input=false) >/dev/null; then
      ok "terraform init -backend=false"
    else
      bad "terraform init -backend=false"
    fi
    if (unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"; terraform validate -no-color) >/dev/null; then
      ok "terraform validate"
    else
      bad "terraform validate"
    fi
    TF_TEST_RC=0
    TF_TEST_OUT="$(
      (
        unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"
        terraform test -no-color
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
if grep -qF '"!apps/web-platform/infra/cf-sandbox-trial/**"' "$APPLY_WF"; then
  ok "apply-web-platform-infra.yml excludes cf-sandbox-trial/**"
else
  bad "apply-web-platform-infra.yml missing negated glob for cf-sandbox-trial/**"
fi

TRIAL_WF="$REPO_ROOT/.github/workflows/cf-sandbox-trial.yml"
if [[ -f "$TRIAL_WF" ]] \
   && grep -qE '^[[:space:]]*workflow_dispatch:' "$TRIAL_WF" \
   && ! grep -qE '^[[:space:]]*(pull_request|push):' "$TRIAL_WF" \
   && grep -qE '^[[:space:]]*contents:[[:space:]]*read[[:space:]]*$' "$TRIAL_WF" \
   && grep -qF 'RUN-CF-SANDBOX-TRIAL' "$TRIAL_WF"; then
  ok "cf-sandbox-trial.yml is workflow_dispatch-only, contents:read, confirm-gated"
else
  bad "cf-sandbox-trial.yml missing required safety guards"
fi

# --- 4. CLO zero-public-route & zero-PII static guards -----------------------
if grep -qiE 'workers_dev.*true|preview_urls.*true|"routes"[[:space:]]*:|"r2_buckets"[[:space:]]*:|"logpush"[[:space:]]*:' "$INFRA_DIR/worker/wrangler.jsonc"; then
  bad "wrangler.jsonc violates #9859 zero-public-route / no-R2 / no-Logpush guardrail"
else
  ok "wrangler.jsonc zero-public-route / no-R2 / no-Logpush guard"
fi

if grep -qiE '@soleur\.ai|@jikigai\.com|@operai\.sh' "$INFRA_DIR/main.tf" "$INFRA_DIR/variables.tf" "$INFRA_DIR/worker/wrangler.jsonc" "$INFRA_DIR/worker/src/"*.mjs; then
  bad "operator email found in trial Terraform or Worker source"
else
  ok "zero operator emails in trial Terraform and Worker source"
fi

# --- 5. Offline Node unit tests ----------------------------------------------
if node --test "$INFRA_DIR/worker/test/trial.test.mjs"; then
  ok "worker/test/trial.test.mjs"
else
  bad "worker/test/trial.test.mjs failed"
fi

printf '\n=== cf-sandbox-trial: %d passed, %d failed ===\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
