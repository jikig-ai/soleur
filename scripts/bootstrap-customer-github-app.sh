#!/usr/bin/env bash
# ADR-350 — Staged bootstrap, key rotation, binding verification, and audited webhook
# redelivery for the least-privilege Customer GitHub App (CUSTOMER_GITHUB_APP_*).
#
# Preserves the #4115 drift-guard detection invariant (zero online Doppler write callback
# in the web app) and ADR-241 D10 Tier-B key custody (CUSTOMER_GITHUB_APP_PRIVATE_KEY is
# stored ONLY in soleur-github-app/prd and retired copies ONLY in soleur-github-app/prd_retired;
# non-secret CUSTOMER_GITHUB_APP_ID goes to soleur/prd). Strictly customer-only.
#
# Usage:
#   Stage 1 (render org manifest submission form):
#     bash scripts/bootstrap-customer-github-app.sh --stage 1 [--org jikig-ai] [--domain app.soleur.ai] [--out <path.html>]
#   Stage 2 (single-use manifest conversion -> Tier-B PEM -> webhook align -> GET /app verify -> App ID):
#     bash scripts/bootstrap-customer-github-app.sh --stage 2 --code <CODE> [--domain app.soleur.ai] --apply-doppler [--allow-disk-tmp]
#   Webhook alignment:
#     bash scripts/bootstrap-customer-github-app.sh --stage webhook-align [--domain app.soleur.ai] [--dry-run]
#   Resolve installation binding:
#     bash scripts/bootstrap-customer-github-app.sh --stage resolve-binding <installation_id>
#   Verify Gate-A binding:
#     bash scripts/bootstrap-customer-github-app.sh --stage verify-binding --record-id <ID> (--installation-id <ID> | --pre-install) [--supersedes <OLD>] [--require-committed] [--register <path>] [--bindings <path>] [--bindings-json-file <path>]
#   Tier-B private-key rotation (#14426):
#     bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-park [--apply-doppler] [--resume]
#     bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-install (--pem-file <path> [--emergency-replace] | --rollback-from-retired) [--apply-doppler] [--resume]
#     bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-verify [--expect-retired-revoked --expected-retired-fingerprint <fp>] [--prune-retired --apply-doppler]
#   Audited customer webhook redelivery (#14430):
#     bash scripts/bootstrap-customer-github-app.sh --stage redeliver-webhooks --since <ISO-8601-UTC> [--until <ISO-8601-UTC>] [--installation-id <ID>] [--include-2xx] [--event <name>] [--max-redeliveries <1..200>] [--audit-log <non-repo-path>] [--register <path>] [--bindings <path>] [--bindings-json-file <path>] [--apply]
set -euo pipefail

# Refuse shell trace modes that would print secret values to stderr (#7797): must fire BEFORE sourcing libraries.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
case ":${SHELLOPTS:-}:" in
  *:xtrace:*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
# shellcheck source=scripts/lib/bearer-curl.sh
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/bearer-curl.sh" || {
  printf 'ERROR: failed to load %s/lib/bearer-curl.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

readonly CUSTOMER_APP_SLUG="soleur-customer"
readonly CANONICAL_GITHUB_API_BASE="https://api.github.com"
readonly MAX_DELIVERY_PAGES=50
readonly EMPTY_SHA256_B64="47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="

MANIFEST_TEMPLATE="$REPO_ROOT/apps/web-platform/infra/github-app-customer-manifest.json"
GITHUB_API_BASE="${BOOTSTRAP_GITHUB_API_BASE:-$CANONICAL_GITHUB_API_BASE}"
RETRY_SLEEP="${BOOTSTRAP_RETRY_SLEEP:-2}"

STAGE=""
APP_ORG="jikig-ai"
APP_DOMAIN="app.soleur.ai"
OUT_HTML=""
CONVERSION_CODE=""
INSTALLATION_ID=""
VERIFY_RECORD_ID=""
VERIFY_SUPERSEDES=""
VERIFY_PRE_INSTALL=0
VERIFY_REQUIRE_COMMITTED=0
VERIFY_REGISTER="$REPO_ROOT/knowledge-base/legal/customer-dpa-register.md"
VERIFY_BINDINGS="$REPO_ROOT/apps/web-platform/server/github/gate-a-binding-records.json"
VERIFY_BINDINGS_JSON_FILE=""
APPLY_DOPPLER=0
APPLY_ACTION=0
DRY_RUN=0
RESUME_FLAG=0
ROLLBACK_FROM_RETIRED=0
EMERGENCY_REPLACE=0
ROTATE_PEM_FILE=""
EXPECT_RETIRED_REVOKED=0
EXPECTED_RETIRED_FP=""
PRUNE_RETIRED=0
REDELIVER_SINCE=""
REDELIVER_UNTIL=""
REDELIVER_INCLUDE_2XX=0
REDELIVER_EVENTS=()
REDELIVER_MAX=50
REDELIVER_AUDIT_LOG=""
ALLOW_EPHEMERAL=0
ALLOW_DISK_TMP=0
POSITIONAL=()
USED_FLAGS=()

usage() {
  cat <<'EOF'
Usage:
  bootstrap-customer-github-app.sh --stage 1 [--org jikig-ai] [--domain app.soleur.ai] [--out <path.html>]
  bootstrap-customer-github-app.sh --stage 2 --code <conversion-code> [--domain app.soleur.ai] --apply-doppler [--allow-disk-tmp]
  bootstrap-customer-github-app.sh --stage webhook-align [--domain app.soleur.ai] [--dry-run]
  bootstrap-customer-github-app.sh --stage resolve-binding <installation_id>
  bootstrap-customer-github-app.sh --stage verify-binding --record-id <RECORD_ID> (--installation-id <ID> | --pre-install) [--supersedes <OLD_RECORD_ID>] [--require-committed] [--register <path>] [--bindings <path>] [--bindings-json-file <path>]
  bootstrap-customer-github-app.sh --stage rotate-key-park [--apply-doppler] [--resume]
  bootstrap-customer-github-app.sh --stage rotate-key-install (--pem-file <path> [--emergency-replace] | --rollback-from-retired) [--apply-doppler] [--resume]
  bootstrap-customer-github-app.sh --stage rotate-key-verify [--expect-retired-revoked --expected-retired-fingerprint <fp>] [--prune-retired --apply-doppler]
  bootstrap-customer-github-app.sh --stage redeliver-webhooks --since <ISO-8601-UTC> [--until <ISO-8601-UTC>] [--installation-id <ID>] [--include-2xx] [--event <name>] [--max-redeliveries <1..200>] [--audit-log <non-repo-path.jsonl>] [--register <path>] [--bindings <path>] [--bindings-json-file <path>] [--apply]
EOF
}

is_positive_safe_integer() {
  local value="$1"
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || return 1
  if [[ ${#value} -lt 16 ]]; then return 0; fi
  if [[ ${#value} -gt 16 ]]; then return 1; fi
  if [[ "$value" -gt 9007199254740991 ]]; then return 1; fi
  return 0
}

is_valid_record_id() {
  local value="$1"
  [[ "$value" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] || return 1
  [[ "$value" =~ [A-Za-z] ]] || return 1
  case "$value" in
    __proto__|constructor|prototype) return 1 ;;
  esac
  return 0
}

flag_used() {
  local want="$1" f
  for f in "${USED_FLAGS[@]+"${USED_FLAGS[@]}"}"; do
    [[ "$f" == "$want" ]] && return 0
  done
  return 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) [[ $# -ge 2 ]] || { echo "ERROR: --stage requires a value" >&2; exit 2; }; STAGE="$2"; USED_FLAGS+=("--stage"); shift 2 ;;
    --org) [[ $# -ge 2 ]] || { echo "ERROR: --org requires a value" >&2; exit 2; }; APP_ORG="$2"; USED_FLAGS+=("--org"); shift 2 ;;
    --domain) [[ $# -ge 2 ]] || { echo "ERROR: --domain requires a value" >&2; exit 2; }; APP_DOMAIN="$2"; USED_FLAGS+=("--domain"); shift 2 ;;
    --out) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --out requires a non-empty value" >&2; exit 2; }; OUT_HTML="$2"; USED_FLAGS+=("--out"); shift 2 ;;
    --code) [[ $# -ge 2 ]] || { echo "ERROR: --code requires a value" >&2; exit 2; }; CONVERSION_CODE="$2"; USED_FLAGS+=("--code"); shift 2 ;;
    --record-id) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --record-id requires a non-empty value" >&2; exit 2; }; VERIFY_RECORD_ID="$2"; USED_FLAGS+=("--record-id"); shift 2 ;;
    --supersedes) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --supersedes requires a non-empty value" >&2; exit 2; }; VERIFY_SUPERSEDES="$2"; USED_FLAGS+=("--supersedes"); shift 2 ;;
    --installation-id) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --installation-id requires a non-empty value" >&2; exit 2; }; INSTALLATION_ID="$2"; USED_FLAGS+=("--installation-id"); shift 2 ;;
    --pre-install) VERIFY_PRE_INSTALL=1; USED_FLAGS+=("--pre-install"); shift ;;
    --require-committed) VERIFY_REQUIRE_COMMITTED=1; USED_FLAGS+=("--require-committed"); shift ;;
    --register) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --register requires a non-empty value" >&2; exit 2; }; VERIFY_REGISTER="$2"; USED_FLAGS+=("--register"); shift 2 ;;
    --bindings) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --bindings requires a non-empty value" >&2; exit 2; }; VERIFY_BINDINGS="$2"; USED_FLAGS+=("--bindings"); shift 2 ;;
    --bindings-json-file) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --bindings-json-file requires a non-empty value" >&2; exit 2; }; VERIFY_BINDINGS_JSON_FILE="$2"; USED_FLAGS+=("--bindings-json-file"); shift 2 ;;
    --apply-doppler) APPLY_DOPPLER=1; USED_FLAGS+=("--apply-doppler"); shift ;;
    --apply) APPLY_ACTION=1; USED_FLAGS+=("--apply"); shift ;;
    --dry-run) DRY_RUN=1; USED_FLAGS+=("--dry-run"); shift ;;
    --resume) RESUME_FLAG=1; USED_FLAGS+=("--resume"); shift ;;
    --rollback-from-retired) ROLLBACK_FROM_RETIRED=1; USED_FLAGS+=("--rollback-from-retired"); shift ;;
    --emergency-replace) EMERGENCY_REPLACE=1; USED_FLAGS+=("--emergency-replace"); shift ;;
    --pem-file) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --pem-file requires a non-empty value" >&2; exit 2; }; ROTATE_PEM_FILE="$2"; USED_FLAGS+=("--pem-file"); shift 2 ;;
    --expect-retired-revoked) EXPECT_RETIRED_REVOKED=1; USED_FLAGS+=("--expect-retired-revoked"); shift ;;
    --expected-retired-fingerprint) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --expected-retired-fingerprint requires a non-empty value" >&2; exit 2; }; EXPECTED_RETIRED_FP="$2"; USED_FLAGS+=("--expected-retired-fingerprint"); shift 2 ;;
    --prune-retired) PRUNE_RETIRED=1; USED_FLAGS+=("--prune-retired"); shift ;;
    --since) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --since requires a non-empty value" >&2; exit 2; }; REDELIVER_SINCE="$2"; USED_FLAGS+=("--since"); shift 2 ;;
    --until) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --until requires a non-empty value" >&2; exit 2; }; REDELIVER_UNTIL="$2"; USED_FLAGS+=("--until"); shift 2 ;;
    --include-2xx) REDELIVER_INCLUDE_2XX=1; USED_FLAGS+=("--include-2xx"); shift ;;
    --event) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --event requires a non-empty value" >&2; exit 2; }; REDELIVER_EVENTS+=("$2"); USED_FLAGS+=("--event"); shift 2 ;;
    --max-redeliveries) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --max-redeliveries requires a non-empty value" >&2; exit 2; }; REDELIVER_MAX="$2"; USED_FLAGS+=("--max-redeliveries"); shift 2 ;;
    --audit-log) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --audit-log requires a non-empty value" >&2; exit 2; }; REDELIVER_AUDIT_LOG="$2"; USED_FLAGS+=("--audit-log"); shift 2 ;;
    --allow-ephemeral-conversion) ALLOW_EPHEMERAL=1; USED_FLAGS+=("--allow-ephemeral-conversion"); shift ;;
    --allow-disk-tmp) ALLOW_DISK_TMP=1; USED_FLAGS+=("--allow-disk-tmp"); shift ;;
    -h|--help) usage; exit 0 ;;
    --*)
      echo "ERROR: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done

case "$STAGE" in
  1|2|webhook-align|resolve-binding|verify-binding|rotate-key-park|rotate-key-install|rotate-key-verify|redeliver-webhooks) ;;
  *)
    echo "ERROR: --stage must be 1, 2, webhook-align, resolve-binding, verify-binding, rotate-key-park, rotate-key-install, rotate-key-verify, or redeliver-webhooks" >&2
    usage >&2
    exit 2
    ;;
esac

# Cross-stage actionable hints before general per-stage allowlist enforcement.
case "$STAGE" in
  rotate-key-park|rotate-key-install|rotate-key-verify)
    if flag_used "--apply"; then
      echo "ERROR: --apply is not valid for --stage ${STAGE}; use --apply-doppler" >&2
      exit 2
    fi
    ;;
  redeliver-webhooks)
    if flag_used "--apply-doppler"; then
      echo "ERROR: --apply-doppler is not valid for --stage redeliver-webhooks; use --apply" >&2
      exit 2
    fi
    ;;
esac

# Per-stage flag allowlist.
allowed_flags_for_stage() {
  case "$1" in
    1) echo "--stage --org --domain --out" ;;
    2) echo "--stage --code --domain --apply-doppler --allow-ephemeral-conversion --allow-disk-tmp" ;;
    webhook-align) echo "--stage --domain --dry-run --allow-disk-tmp" ;;
    resolve-binding) echo "--stage --allow-disk-tmp" ;;
    verify-binding) echo "--stage --record-id --supersedes --installation-id --pre-install --require-committed --register --bindings --bindings-json-file --allow-disk-tmp" ;;
    rotate-key-park) echo "--stage --apply-doppler --resume --allow-disk-tmp" ;;
    rotate-key-install) echo "--stage --pem-file --rollback-from-retired --emergency-replace --apply-doppler --resume --allow-disk-tmp" ;;
    rotate-key-verify) echo "--stage --expect-retired-revoked --expected-retired-fingerprint --prune-retired --apply-doppler --allow-disk-tmp" ;;
    redeliver-webhooks) echo "--stage --since --until --installation-id --include-2xx --event --max-redeliveries --audit-log --register --bindings --bindings-json-file --apply --allow-disk-tmp" ;;
  esac
}

ALLOWED_STAGE_FLAGS=" $(allowed_flags_for_stage "$STAGE") "
for used_f in "${USED_FLAGS[@]+"${USED_FLAGS[@]}"}"; do
  if [[ "$ALLOWED_STAGE_FLAGS" != *" $used_f "* ]]; then
    echo "ERROR: flag $used_f is not valid with --stage $STAGE" >&2
    usage >&2
    exit 2
  fi
done

if [[ ! "$RETRY_SLEEP" =~ ^(0|[1-9][0-9]*)$ ]]; then
  echo "ERROR: BOOTSTRAP_RETRY_SLEEP must be a non-negative integer without leading zeros" >&2
  exit 2
fi

if [[ ! -f "$MANIFEST_TEMPLATE" ]]; then
  echo "ERROR: missing committed customer manifest: $MANIFEST_TEMPLATE" >&2
  exit 1
fi

MANIFEST_EVENTS_CSV=""
if command -v python3 >/dev/null 2>&1; then
  MANIFEST_EVENTS_CSV="$(python3 -I - "$MANIFEST_TEMPLATE" <<'PY'
import json, sys
try:
    m = json.load(open(sys.argv[1], "r", encoding="utf-8"))
    evs = [e for e in (m.get("default_events") or []) if isinstance(e, str) and e]
except Exception:
    sys.exit(1)
if not evs:
    sys.exit(1)
sys.stdout.write(",".join(sorted(set(evs))))
PY
)" || {
    echo "ERROR: cannot parse default_events from committed customer manifest: $MANIFEST_TEMPLATE" >&2
    exit 1
  }
fi

if [[ "$STAGE" == "resolve-binding" ]]; then
  if [[ ${#POSITIONAL[@]} -ne 1 ]]; then
    echo "ERROR: --stage resolve-binding requires exactly one <installation_id>" >&2
    exit 2
  fi
  INSTALLATION_ID="${POSITIONAL[0]}"
  if ! is_positive_safe_integer "$INSTALLATION_ID"; then
    echo "ERROR: <installation_id> must be one positive safe integer" >&2
    exit 2
  fi
elif [[ "$STAGE" == "verify-binding" ]]; then
  if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    echo "ERROR: --stage verify-binding takes no positional arguments" >&2
    exit 2
  fi
  if [[ -z "$VERIFY_RECORD_ID" ]] || ! is_valid_record_id "$VERIFY_RECORD_ID"; then
    echo "ERROR: --record-id must be a valid opaque DPA register Record ID" >&2
    exit 2
  fi
  if [[ -n "$VERIFY_SUPERSEDES" ]]; then
    if ! is_valid_record_id "$VERIFY_SUPERSEDES"; then
      echo "ERROR: --supersedes must be a valid opaque DPA register Record ID" >&2
      exit 2
    fi
    if [[ "$(printf '%s' "$VERIFY_SUPERSEDES" | tr '[:upper:]' '[:lower:]')" == "$(printf '%s' "$VERIFY_RECORD_ID" | tr '[:upper:]' '[:lower:]')" ]]; then
      echo "ERROR: --supersedes must differ from --record-id" >&2
      exit 2
    fi
  fi
  if [[ "$VERIFY_PRE_INSTALL" -eq 1 && -n "$INSTALLATION_ID" ]]; then
    echo "ERROR: --pre-install and --installation-id are mutually exclusive" >&2
    exit 2
  fi
  if [[ "$VERIFY_PRE_INSTALL" -eq 0 && -z "$INSTALLATION_ID" ]]; then
    echo "ERROR: --stage verify-binding requires either --installation-id <ID> or --pre-install" >&2
    exit 2
  fi
  if [[ -n "$INSTALLATION_ID" ]] && ! is_positive_safe_integer "$INSTALLATION_ID"; then
    echo "ERROR: --installation-id must be one positive safe integer" >&2
    exit 2
  fi
elif [[ "$STAGE" == "rotate-key-install" ]]; then
  if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    echo "ERROR: --stage rotate-key-install takes no positional arguments" >&2
    exit 2
  fi
  if [[ "$ROLLBACK_FROM_RETIRED" -eq 1 && -n "$ROTATE_PEM_FILE" ]]; then
    echo "ERROR: --rollback-from-retired and --pem-file are mutually exclusive" >&2
    exit 2
  fi
  if [[ "$ROLLBACK_FROM_RETIRED" -eq 1 && "$EMERGENCY_REPLACE" -eq 1 ]]; then
    echo "ERROR: --rollback-from-retired and --emergency-replace are mutually exclusive" >&2
    exit 2
  fi
  if [[ "$EMERGENCY_REPLACE" -eq 1 && "$RESUME_FLAG" -eq 1 ]]; then
    echo "ERROR: --emergency-replace and --resume are mutually exclusive" >&2
    exit 2
  fi
  if [[ "$ROLLBACK_FROM_RETIRED" -eq 0 && -z "$ROTATE_PEM_FILE" ]]; then
    echo "ERROR: --stage rotate-key-install requires --pem-file <path> or --rollback-from-retired" >&2
    exit 2
  fi
elif [[ "$STAGE" == "rotate-key-verify" ]]; then
  if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    echo "ERROR: --stage rotate-key-verify takes no positional arguments" >&2
    exit 2
  fi
  if [[ -n "$EXPECTED_RETIRED_FP" && "$EXPECT_RETIRED_REVOKED" -ne 1 ]]; then
    echo "ERROR: --expected-retired-fingerprint requires --expect-retired-revoked" >&2
    exit 2
  fi
  if [[ "$EXPECT_RETIRED_REVOKED" -eq 1 && -z "$EXPECTED_RETIRED_FP" ]]; then
    echo "ERROR: --expect-retired-revoked requires --expected-retired-fingerprint <fp>" >&2
    exit 2
  fi
  if [[ "$PRUNE_RETIRED" -eq 1 ]]; then
    if [[ "$EXPECT_RETIRED_REVOKED" -ne 1 || -z "$EXPECTED_RETIRED_FP" || "$APPLY_DOPPLER" -ne 1 ]]; then
      echo "ERROR: --prune-retired requires --expect-retired-revoked, --expected-retired-fingerprint <fp>, and --apply-doppler" >&2
      exit 2
    fi
  elif [[ "$APPLY_DOPPLER" -eq 1 ]]; then
    echo "ERROR: --apply-doppler on --stage rotate-key-verify requires --prune-retired" >&2
    exit 2
  fi
elif [[ "$STAGE" == "redeliver-webhooks" ]]; then
  if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    echo "ERROR: --stage redeliver-webhooks takes no positional arguments" >&2
    exit 2
  fi
  if [[ -z "$REDELIVER_SINCE" ]]; then
    echo "ERROR: --stage redeliver-webhooks requires --since <ISO-8601-UTC>" >&2
    exit 2
  fi
  if [[ ! "$REDELIVER_MAX" =~ ^[1-9][0-9]{0,2}$ ]] || [[ "$REDELIVER_MAX" -gt 200 ]]; then
    echo "ERROR: --max-redeliveries must be an integer between 1 and 200" >&2
    exit 2
  fi
  if [[ -n "$INSTALLATION_ID" ]] && ! is_positive_safe_integer "$INSTALLATION_ID"; then
    echo "ERROR: --installation-id must be one positive safe integer" >&2
    exit 2
  fi
  if [[ "$REDELIVER_INCLUDE_2XX" -eq 1 ]]; then
    if [[ -z "$INSTALLATION_ID" || -z "$REDELIVER_UNTIL" ]]; then
      echo "ERROR: --include-2xx requires both --installation-id <ID> and --until <ISO-8601-UTC> (<= 72h window)" >&2
      exit 2
    fi
  fi
  for ev in "${REDELIVER_EVENTS[@]+"${REDELIVER_EVENTS[@]}"}"; do
    if [[ "$ev" == *,* ]] || [[ ",${MANIFEST_EVENTS_CSV}," != *",${ev},"* ]]; then
      echo "ERROR: --event must be one of ${MANIFEST_EVENTS_CSV} (got: $ev)" >&2
      exit 2
    fi
  done
elif [[ ${#POSITIONAL[@]} -gt 0 ]]; then
  echo "ERROR: unknown argument: ${POSITIONAL[0]}" >&2
  usage >&2
  exit 2
fi

case "$APP_DOMAIN" in
  app.soleur.ai|app.dev.soleur.ai) ;;
  *) echo "ERROR: --domain must be app.soleur.ai or app.dev.soleur.ai (got: $APP_DOMAIN)" >&2; exit 2 ;;
esac

if [[ -z "$APP_ORG" || "$APP_ORG" =~ [^A-Za-z0-9-] ]]; then
  echo "ERROR: --org must be a valid GitHub organization slug (got: $APP_ORG)" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Stage 1: render local HTML manifest form (zero secrets, zero network)
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "1" ]]; then
  if [[ -z "$OUT_HTML" ]]; then
    OUT_HTML="$(mktemp -t customer-github-app-manifest.XXXXXX.html)"
  fi
  python3 -I - "$MANIFEST_TEMPLATE" "$APP_DOMAIN" "$APP_ORG" "$OUT_HTML" <<'PY'
import html, json, sys
tpl_path, domain, org, out_path = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
raw = open(tpl_path, "r", encoding="utf-8").read().replace("${app_domain}", domain)
manifest = json.loads(raw)
manifest_json = json.dumps(manifest, separators=(",", ":"))
action_url = f"https://github.com/organizations/{org}/settings/apps/new"
doc = f"""<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>Create Soleur Customer GitHub App (ADR-350)</title></head>
<body>
  <h1>Create Soleur Customer GitHub App ({html.escape(org)} / {html.escape(domain)})</h1>
  <p>Click below to open GitHub's pre-filled organization App creation form under <code>{html.escape(org)}</code>, confirm creation, and immediately copy the <code>?code=</code> query parameter from the browser address bar <strong>before</strong> signing in or navigating away (if redirected to <code>/login?code=...</code>, copy <code>?code=</code> first).</p>
  <form action="{html.escape(action_url, quote=True)}" method="post">
    <input type="hidden" name="manifest" value="{html.escape(manifest_json, quote=True)}">
    <button type="submit">Create GitHub App in {html.escape(org)}</button>
  </form>
</body>
</html>
"""
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write(doc)
PY
  echo "Stage 1 ready: $OUT_HTML"
  echo "Next: verify apply-deploy-pipeline-fix.yml is green on main, open $OUT_HTML in your browser, submit the form, then run:"
  echo "  bash scripts/bootstrap-customer-github-app.sh --stage 2 --domain ${APP_DOMAIN} --code <CODE> --apply-doppler"
  exit 0
fi

# ---------------------------------------------------------------------------
# Shared security helpers (origin pinning, RAM tmpfs, bc_curl transport,
# PEM normalization/fingerprinting, Doppler checks, Gate-A bindings parser).
# ---------------------------------------------------------------------------
validate_customer_api_base() {
  if [[ "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
    if [[ "$GITHUB_API_BASE" != "$CANONICAL_GITHUB_API_BASE" ]]; then
      echo "ERROR: non-canonical BOOTSTRAP_GITHUB_API_BASE override refused without test seam" >&2
      exit 2
    fi
  else
    python3 -I - "$GITHUB_API_BASE" "$CANONICAL_GITHUB_API_BASE" <<'PY' || exit 2
import sys, urllib.parse
api_base, canonical = sys.argv[1:3]
if any(ord(c) < 0x20 or ord(c) == 0x7f for c in api_base) or "\\" in api_base:
    sys.stderr.write("ERROR: invalid characters in BOOTSTRAP_GITHUB_API_BASE\n")
    sys.exit(2)
if api_base.rstrip("/") != canonical:
    try:
        p = urllib.parse.urlsplit(api_base)
        port = p.port
    except ValueError:
        sys.stderr.write("ERROR: invalid port in BOOTSTRAP_GITHUB_API_BASE\n")
        sys.exit(2)
    if p.scheme != "http" or p.hostname not in ("127.0.0.1", "localhost") or port is None:
        sys.stderr.write("ERROR: test seam requires loopback http://127.0.0.1:<port> or http://localhost:<port>\n")
        sys.exit(2)
    if p.username is not None or p.password is not None or p.fragment:
        sys.stderr.write("ERROR: userinfo/fragment refused in BOOTSTRAP_GITHUB_API_BASE\n")
        sys.exit(2)
PY
  fi
  GITHUB_API_BASE="${GITHUB_API_BASE%/}"
}

preflight_customer_stage() {
  local bin
  for bin in curl openssl python3; do
    if ! command -v "$bin" >/dev/null 2>&1; then
      echo "ERROR: required command missing: $bin" >&2
      exit 1
    fi
  done
  validate_customer_api_base
  if [[ -n "${BOOTSTRAP_TMPFS_DIR:-}" && "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
    echo "ERROR: BOOTSTRAP_TMPFS_DIR override refused without test seam" >&2
    exit 2
  fi
  if ! command -v doppler >/dev/null 2>&1; then
    echo "ERROR: required command missing: doppler" >&2
    exit 1
  fi
}

customer_shred_file() {
  local f="$1"
  if [[ -f "$f" && ! -L "$f" ]]; then
    if command -v shred >/dev/null 2>&1; then
      shred -u -z -n 1 -- "$f" 2>/dev/null || rm -f -- "$f"
    else
      rm -f -- "$f"
    fi
  fi
}

WORK_DIR=""
customer_cleanup() {
  if [[ -n "${WORK_DIR:-}" && -d "$WORK_DIR" && ! -L "$WORK_DIR" ]]; then
    shopt -s nullglob dotglob
    local f
    for f in "$WORK_DIR"/*; do
      customer_shred_file "$f"
    done
    rmdir -- "$WORK_DIR" 2>/dev/null || true
  fi
  return 0
}

setup_customer_work_dir() {
  umask 077
  trap customer_cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if [[ -n "${BOOTSTRAP_TMPFS_DIR:-}" ]]; then
    if [[ "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
      echo "ERROR: BOOTSTRAP_TMPFS_DIR override refused without test seam" >&2
      exit 2
    fi
    case "$BOOTSTRAP_TMPFS_DIR" in
      /*) ;;
      *) echo "ERROR: BOOTSTRAP_TMPFS_DIR must be an absolute path" >&2; exit 2 ;;
    esac
    case "$BOOTSTRAP_TMPFS_DIR" in
      */../*|*/..|/proc|/proc/*|/sys|/sys/*|/dev/fd|/dev/fd/*)
        echo "ERROR: BOOTSTRAP_TMPFS_DIR points to a forbidden path" >&2; exit 2 ;;
    esac
    if [[ ! -d "$BOOTSTRAP_TMPFS_DIR" || -L "$BOOTSTRAP_TMPFS_DIR" || ! -w "$BOOTSTRAP_TMPFS_DIR" ]]; then
      echo "ERROR: BOOTSTRAP_TMPFS_DIR is missing, unwritable, or a symlink" >&2
      exit 2
    fi
    WORK_DIR="$(mktemp -d "${BOOTSTRAP_TMPFS_DIR%/}/soleur-cust-ghapp.XXXXXX")"
  elif [[ ! -d /dev/shm || -L /dev/shm || ! -w /dev/shm ]]; then
    if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" && ! -L "$XDG_RUNTIME_DIR" && -w "$XDG_RUNTIME_DIR" ]]; then
      case "$XDG_RUNTIME_DIR" in
        /*) ;;
        *) echo "ERROR: XDG_RUNTIME_DIR must be an absolute path" >&2; exit 2 ;;
      esac
      case "$XDG_RUNTIME_DIR" in
        */../*|*/..|/proc|/proc/*|/sys|/sys/*|/dev/fd|/dev/fd/*)
          echo "ERROR: XDG_RUNTIME_DIR points to a forbidden path" >&2; exit 2 ;;
      esac
      WORK_DIR="$(mktemp -d "${XDG_RUNTIME_DIR%/}/soleur-cust-ghapp.XXXXXX")"
    elif [[ "$ALLOW_DISK_TMP" -eq 1 ]]; then
      local disk_tmp="${TMPDIR:-/tmp}"
      case "$disk_tmp" in
        /*) ;;
        *) echo "ERROR: TMPDIR must be an absolute path" >&2; exit 2 ;;
      esac
      case "$disk_tmp" in
        */../*|*/..|/proc|/proc/*|/sys|/sys/*|/dev/fd|/dev/fd/*)
          echo "ERROR: TMPDIR points to a forbidden path" >&2; exit 2 ;;
      esac
      if [[ ! -d "$disk_tmp" || -L "$disk_tmp" || ! -w "$disk_tmp" ]]; then
        echo "ERROR: TMPDIR is missing, unwritable, or a symlink" >&2
        exit 2
      fi
      WORK_DIR="$(mktemp -d "${disk_tmp%/}/soleur-cust-ghapp.XXXXXX")"
    else
      echo "ERROR: no writable RAM tmpfs (/dev/shm or XDG_RUNTIME_DIR) for customer credentials" >&2
      exit 1
    fi
  else
    WORK_DIR="$(mktemp -d /dev/shm/soleur-cust-ghapp.XXXXXX)"
  fi

  chmod 700 "$WORK_DIR"
  if [[ -L "$WORK_DIR" ]]; then
    echo "ERROR: workdir is a symlink" >&2
    exit 1
  fi

  PEM_FILE="$WORK_DIR/customer-app.pem"
  HOOK_FILE="$WORK_DIR/hook-payload.json"
  SECRET_FILE="$WORK_DIR/webhook-secret"
  INSTALL_FILE="$WORK_DIR/installation.json"
  BINDINGS_ENV_FILE="$WORK_DIR/bindings-env.json"
  VERIFY_META_FILE="$WORK_DIR/verify-meta.json"
  REGISTER_STATUSES_FILE="$WORK_DIR/register-statuses.txt"
}

normalize_and_fingerprint_pem() {
  local raw_path="$1" out_path="$2" label="${3:-PEM}"
  python3 -I - "$raw_path" "$out_path" "$label" <<'PY' || return 1
import os, stat, sys
raw_path, out_path, label = sys.argv[1:4]
flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
fd = None
try:
    fd = os.open(raw_path, flags)
    st = os.fstat(fd)
    if not stat.S_ISREG(st.st_mode):
        sys.stderr.write(f"ERROR: {label} is not a regular file\n")
        sys.exit(1)
    with os.fdopen(fd, "rb") as fh:
        fd = None
        raw_bytes = fh.read()
except SystemExit:
    raise
except OSError:
    sys.stderr.write(f"ERROR: {label} cannot be opened as a regular non-symlink file\n")
    sys.exit(1)
finally:
    if fd is not None:
        os.close(fd)

if not raw_bytes:
    sys.stderr.write(f"ERROR: {label} is empty\n")
    sys.exit(1)
try:
    raw = raw_bytes.decode("utf-8")
except UnicodeDecodeError:
    sys.stderr.write(f"ERROR: {label} is not valid UTF-8\n")
    sys.exit(1)
if "EVICTED_SEE_ADR_241" in raw:
    sys.stderr.write(f"ERROR: {label} contains ADR-241 eviction sentinel\n")
    sys.exit(1)
normalized = raw.replace("\\r\\n", "\n").replace("\\n", "\n").replace("\r\n", "\n").replace("\r", "\n").strip() + "\n"
if "-----BEGIN" not in normalized or "PRIVATE KEY-----" not in normalized:
    sys.stderr.write(f"ERROR: {label} does not look like a PEM private key\n")
    sys.exit(1)
out_fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(out_fd, 0o600)
with os.fdopen(out_fd, "w", encoding="utf-8") as fh:
    fh.write(normalized)
PY

  if ! env -u OPENSSL_CONF -u OPENSSL_MODULES -u OPENSSL_ENGINES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH \
    openssl pkey -in "$out_path" -passin pass: -check -noout </dev/null >/dev/null 2>&1; then
    echo "ERROR: ${label} failed openssl pkey validation" >&2
    return 1
  fi
  local fp=""
  fp="$(env -u OPENSSL_CONF -u OPENSSL_MODULES -u OPENSSL_ENGINES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH \
    openssl pkey -in "$out_path" -passin pass: -pubout -outform DER </dev/null 2>/dev/null \
    | env -u OPENSSL_CONF -u OPENSSL_MODULES -u OPENSSL_ENGINES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH openssl dgst -sha256 -binary \
    | base64 | tr -d '\r\n')"
  if [[ -z "$fp" || "$fp" == "$EMPTY_SHA256_B64" ]]; then
    echo "ERROR: failed to compute SPKI DER-SHA-256 fingerprint for ${label}" >&2
    return 1
  fi
  printf '%s' "$fp"
}

read_customer_pem() {
  local raw_pem="$WORK_DIR/customer-raw.pem"
  if ! doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY \
    --project soleur-github-app --config prd --plain > "$raw_pem"; then
    customer_shred_file "$raw_pem"
    echo "ERROR: cannot read CUSTOMER_GITHUB_APP_PRIVATE_KEY from soleur-github-app/prd" >&2
    exit 1
  fi
  chmod 600 "$raw_pem"
  if [[ ! -s "$raw_pem" ]]; then
    customer_shred_file "$raw_pem"
    echo "ERROR: CUSTOMER_GITHUB_APP_PRIVATE_KEY is empty in soleur-github-app/prd" >&2
    exit 1
  fi
  LIVE_PEM_FP="$(normalize_and_fingerprint_pem "$raw_pem" "$PEM_FILE" "CUSTOMER_GITHUB_APP_PRIVATE_KEY")" || {
    customer_shred_file "$raw_pem"
    exit 1
  }
  customer_shred_file "$raw_pem"
}

read_customer_app_id() {
  if ! APP_ID="$(doppler secrets get CUSTOMER_GITHUB_APP_ID --project soleur --config prd --plain)"; then
    echo "ERROR: cannot read CUSTOMER_GITHUB_APP_ID from soleur/prd" >&2
    exit 1
  fi
  APP_ID="$(printf '%s' "$APP_ID" | tr -d '\r\n')"
  if [[ -z "$APP_ID" ]]; then
    echo "ERROR: CUSTOMER_GITHUB_APP_ID is empty in soleur/prd" >&2
    exit 1
  fi
  if ! is_positive_safe_integer "$APP_ID"; then
    echo "ERROR: CUSTOMER_GITHUB_APP_ID in soleur/prd is not a positive safe integer" >&2
    exit 1
  fi
}

read_customer_webhook_secret() {
  if ! doppler secrets get CUSTOMER_GITHUB_APP_WEBHOOK_SECRET \
    --project soleur --config prd --plain > "$SECRET_FILE"; then
    echo "ERROR: cannot read CUSTOMER_GITHUB_APP_WEBHOOK_SECRET from soleur/prd" >&2
    exit 1
  fi
  if [[ ! -s "$SECRET_FILE" ]]; then
    echo "ERROR: CUSTOMER_GITHUB_APP_WEBHOOK_SECRET is empty in soleur/prd" >&2
    exit 1
  fi
  chmod 600 "$SECRET_FILE"
}

write_customer_hook_payload() {
  python3 -I - "$APP_DOMAIN" "$HOOK_FILE" "$SECRET_FILE" <<'PY'
import json, os, sys
domain, hook_path, secret_path = sys.argv[1], sys.argv[2], sys.argv[3]
with open(secret_path, "r", encoding="utf-8") as fh:
    raw = fh.read()
if raw.endswith("\r\n"):
    secret = raw[:-2]
elif raw.endswith("\n"):
    secret = raw[:-1]
else:
    secret = raw
if not secret or not secret.strip():
    sys.stderr.write("ERROR: CUSTOMER_GITHUB_APP_WEBHOOK_SECRET is empty\n")
    sys.exit(1)
if any(ord(c) < 0x20 or ord(c) == 0x7f for c in secret):
    sys.stderr.write("ERROR: CUSTOMER_GITHUB_APP_WEBHOOK_SECRET contains control characters\n")
    sys.exit(1)
payload = {
    "url": f"https://{domain}/api/webhooks/github-customer",
    "content_type": "json",
    "secret": secret,
    "insecure_ssl": "0",
}
fd = os.open(hook_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    json.dump(payload, fh, separators=(",", ":"))
PY
}

mint_customer_jwt() {
  local app_id="$1" pem_path="$2"
  python3 -I - "$app_id" "$pem_path" <<'PY'
import base64, json, subprocess, sys, time
app_id, pem_path = sys.argv[1], sys.argv[2]
def b64u(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode("ascii")
now = int(time.time())
hdr = b64u(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
pay = b64u(json.dumps({"iat": now - 60, "exp": now + 300, "iss": app_id}, separators=(",", ":")).encode())
signing_input = f"{hdr}.{pay}".encode("ascii")
try:
    sig = subprocess.check_output(
        ["env", "-u", "OPENSSL_CONF", "-u", "OPENSSL_MODULES", "-u", "OPENSSL_ENGINES", "-u", "LD_PRELOAD", "-u", "LD_AUDIT", "-u", "LD_LIBRARY_PATH",
         "openssl", "dgst", "-sha256", "-sign", pem_path],
        input=signing_input,
        stderr=subprocess.PIPE,
    )
except subprocess.CalledProcessError:
    sys.stderr.write("ERROR: openssl could not sign the customer App JWT\n")
    sys.exit(1)
sys.stdout.write(f"{hdr}.{pay}.{b64u(sig)}")
PY
}

# Authenticated GitHub API call via bc_curl (ADR-280).
# Sets CUST_HTTP_CODE and CUST_CURL_RC in caller scope.
CUST_HTTP_CODE=""
CUST_CURL_RC=0
customer_gh_api() {
  local method="$1" url="$2" body_name="$3" hdr_name="$4" pem_path="$5"
  local json_body_file="${6:-}" retry_401="${7:-1}" redact_stderr="${8:-0}"

  local out_body="/dev/null"
  if [[ "$body_name" != "/dev/null" ]]; then
    out_body="$WORK_DIR/$body_name"
  fi
  local -a extra_args=()
  if [[ "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
    extra_args+=(--proto '=https')
  fi
  if [[ "$hdr_name" != "/dev/null" ]]; then
    extra_args+=(-D "$WORK_DIR/$hdr_name")
  fi
  if [[ -n "$json_body_file" ]]; then
    extra_args+=(-H "Content-Type: application/json" --data-binary "@${json_body_file}")
  fi

  local attempt=1 code="" rc=0
  while true; do
    if ! _CUST_JWT="$(mint_customer_jwt "$APP_ID" "$pem_path")"; then
      unset _CUST_JWT
      CUST_HTTP_CODE=""
      CUST_CURL_RC=1
      return 0
    fi
    if [[ "$body_name" != "/dev/null" ]]; then
      : > "$WORK_DIR/$body_name"
    fi
    if [[ "$hdr_name" != "/dev/null" ]]; then
      : > "$WORK_DIR/$hdr_name"
    fi
    rc=0
    if [[ "$redact_stderr" == "1" ]]; then
      : > "$WORK_DIR/curl.err"
      code="$(bc_curl bootstrap-customer-github-app 'Authorization:Bearer :_CUST_JWT' -- \
        -sS --globoff --connect-timeout 10 --max-time 30 \
        "${extra_args[@]}" \
        -X "$method" \
        -H "Accept: application/vnd.github+json" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        -H "User-Agent: soleur-bootstrap-customer-app/1.0" \
        -o "$out_body" \
        -w '%{http_code}' \
        "$url" 2>"$WORK_DIR/curl.err")" || rc=$?
      grep -E '^SOLEUR_CREDENTIAL_REFUSED ' "$WORK_DIR/curl.err" >&2 || true
      customer_shred_file "$WORK_DIR/curl.err"
    else
      code="$(bc_curl bootstrap-customer-github-app 'Authorization:Bearer :_CUST_JWT' -- \
        -sS --globoff --connect-timeout 10 --max-time 30 \
        "${extra_args[@]}" \
        -X "$method" \
        -H "Accept: application/vnd.github+json" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        -H "User-Agent: soleur-bootstrap-customer-app/1.0" \
        -o "$out_body" \
        -w '%{http_code}' \
        "$url")" || rc=$?
    fi
    unset _CUST_JWT

    if [[ "$rc" -eq 0 && "$code" == "401" && "$retry_401" == "1" && "$attempt" -lt 3 ]]; then
      sleep $((attempt * RETRY_SLEEP))
      attempt=$((attempt + 1))
      continue
    fi
    CUST_HTTP_CODE="$code"
    CUST_CURL_RC="$rc"
    return 0
  done
}

verify_customer_app_identity() {
  local pem_path="$1" expected_app_id="$2" retry_401="${3:-1}"
  customer_gh_api "GET" "${GITHUB_API_BASE}/app" "app.json" "app.hdr" "$pem_path" "" "$retry_401" 0
  if [[ "$CUST_CURL_RC" -ne 0 ]]; then
    echo "ERROR: GET /app curl failed with exit ${CUST_CURL_RC} (HTTP ${CUST_HTTP_CODE:-unknown})" >&2
    return 1
  fi
  if [[ "$CUST_HTTP_CODE" != "200" ]]; then
    echo "ERROR: GET /app returned HTTP ${CUST_HTTP_CODE:-unknown}" >&2
    return 1
  fi
  python3 -I - "$WORK_DIR/app.json" "$expected_app_id" "$CUSTOMER_APP_SLUG" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except (OSError, ValueError, json.JSONDecodeError):
    sys.stderr.write("ERROR: GET /app returned invalid JSON\n")
    sys.exit(1)
if type(data) is not dict:
    sys.stderr.write("ERROR: GET /app response is not a JSON object\n")
    sys.exit(1)
aid = data.get("id")
if type(aid) is not int or aid != int(sys.argv[2]):
    sys.stderr.write("ERROR: GET /app id mismatch\n")
    sys.exit(1)
if data.get("slug") != sys.argv[3]:
    sys.stderr.write("ERROR: GET /app slug mismatch\n")
    sys.exit(1)
PY
}

check_soleur_prd_no_customer_pem() {
  local names_file="$WORK_DIR/soleur-prd-names.json"
  if ! doppler secrets --only-names --json -p soleur -c prd > "$names_file"; then
    echo "ERROR: failed to list secret names in Doppler soleur/prd" >&2
    return 1
  fi
  python3 -I - "$names_file" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except (OSError, ValueError, json.JSONDecodeError):
    sys.stderr.write("ERROR: soleur/prd --only-names --json returned invalid JSON\n")
    sys.exit(1)
if type(data) is not dict or len(data) == 0:
    sys.stderr.write("ERROR: soleur/prd --only-names --json returned empty or non-object payload\n")
    sys.exit(1)
for forbidden in ("CUSTOMER_GITHUB_APP_PRIVATE_KEY", "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED"):
    if forbidden in data:
        sys.stderr.write(f"ERROR: Tier-B secret {forbidden} leaked into Tier-A soleur/prd\n")
        sys.exit(1)
PY
  customer_shred_file "$names_file"
}

check_prd_retired_membership() {
  local names_file="$WORK_DIR/prd-retired-names.json"
  if ! doppler secrets --only-names --json -p soleur-github-app -c prd_retired > "$names_file"; then
    echo "ERROR: failed to list secret names in Doppler soleur-github-app/prd_retired" >&2
    return 1
  fi
  local status=""
  status="$(python3 -I - "$names_file" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except (OSError, ValueError, json.JSONDecodeError):
    sys.stderr.write("ERROR: soleur-github-app/prd_retired --only-names --json returned invalid JSON\n")
    sys.exit(1)
if type(data) is not dict:
    sys.stderr.write("ERROR: soleur-github-app/prd_retired --only-names --json is not a JSON object\n")
    sys.exit(1)
sys.stdout.write("present" if "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" in data else "absent")
PY
)"
  customer_shred_file "$names_file"
  printf '%s' "$status"
}

# Single shared Gate-A bindings parser owning the canonical column-0 constants
# pinned by apps/web-platform/test/customer-dpa-register-parity.test.ts.
parse_customer_gate_a_bindings() {
  local mode="$1"; shift
  python3 -I - "$mode" "$@" <<'PY'
import json, os, re, stat, sys
from pathlib import Path

mode = sys.argv[1]
MAX_CHARS = 65536
MAX_SAFE_INT = 9007199254740991
# Must match DOGFOOD_ACCOUNT_IDS in apps/web-platform/server/github/customer-bindings.ts.
DOGFOOD_ACCOUNT_IDS = {145963795}
FORBIDDEN_KEYS = {"__proto__", "constructor", "prototype"}
RECORD_ID_RE = re.compile(r"\A(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}\Z")
REVOKED_STATUSES = {"terminated-deletion-pending", "terminated-deleted"}
ADMISSIBLE_STATUSES = {"dpa-signed", "active"}


def fail(msg: str) -> None:
    sys.stderr.write(f"ERROR: {msg}\n")
    sys.exit(1)


def has_symlink_ancestor_under_repo(path: str, repo_root: Path) -> bool:
    abs_path = Path(os.path.abspath(path))
    try:
        rel = abs_path.relative_to(repo_root)
    except ValueError:
        return False
    if ".." in Path(path).parts:
        return True
    if Path(os.path.realpath(path)) != abs_path:
        return True
    cur = repo_root
    for part in rel.parts:
        cur = cur / part
        if cur.is_symlink():
            return True
    return False


def read_regular_bytes(path: str, label: str, repo_root: Path, max_bytes: int | None = None) -> bytes:
    if has_symlink_ancestor_under_repo(path, repo_root):
        fail(f"{label} traverses a symlink under repo root")
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    fd = None
    try:
        fd = os.open(path, flags)
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            fail(f"{label} is not a regular file")
        with os.fdopen(fd, "rb") as fh:
            fd = None
            return fh.read() if max_bytes is None else fh.read(max_bytes)
    except SystemExit:
        raise
    except OSError:
        fail(f"{label} cannot be opened as a regular non-symlink file")
    finally:
        if fd is not None:
            os.close(fd)


def parse_doppler_map_bytes(raw_bytes: bytes):
    if not raw_bytes:
        raise ValueError("empty")
    if len(raw_bytes) > MAX_CHARS:
        raise ValueError("max_chars")
    if b"\n" in raw_bytes or b"\r" in raw_bytes:
        raise ValueError("single_line")
    try:
        raw_text = raw_bytes.decode("utf-8")
    except UnicodeDecodeError:
        raise ValueError("utf8")
    if "\ufeff" in raw_text:
        raise ValueError("bom")
    if len(raw_text) > MAX_CHARS:
        raise ValueError("max_chars")

    def strict_object_pairs(pairs):
        obj = {}
        for k, v in pairs:
            if k in FORBIDDEN_KEYS:
                raise ValueError("forbidden_key")
            if k in obj:
                raise ValueError("duplicate_json_key")
            obj[k] = v
        return obj

    def reject_constant(token):
        raise ValueError("forbidden_constant")

    doppler_map = json.loads(
        raw_text,
        object_pairs_hook=strict_object_pairs,
        parse_constant=reject_constant,
    )
    if type(doppler_map) is not dict:
        raise ValueError("root_not_dict")
    return doppler_map


def read_register_statuses(path: str, repo_root: Path):
    register_statuses = {}
    statuses_raw = read_regular_bytes(path, "register statuses file", repo_root).decode("utf-8")
    for line in statuses_raw.splitlines():
        if not line:
            continue
        rid, sep, st_val = line.partition("=")
        if not sep:
            fail("malformed register statuses output")
        register_statuses[rid] = st_val
    return register_statuses


if mode == "verify-binding":
    (
        bindings_source,
        committed_path,
        target_record_id,
        pre_install_flag,
        target_install_id,
        require_committed_flag,
        meta_out_path,
        register_statuses_path,
        supersedes_record_id,
        repo_root_str,
    ) = sys.argv[2:12]

    REPO_ROOT = Path(repo_root_str).resolve()
    pre_install = pre_install_flag == "1"
    require_committed = require_committed_flag == "1"

    try:
        raw_bytes = read_regular_bytes(bindings_source, "bindings source", REPO_ROOT, MAX_CHARS + 1)
        try:
            doppler_map = parse_doppler_map_bytes(raw_bytes)
        except ValueError as exc:
            code = str(exc)
            if code == "empty":
                fail("CUSTOMER_GITHUB_APP_BINDINGS is empty")
            if code == "max_chars":
                fail("CUSTOMER_GITHUB_APP_BINDINGS exceeds maximum permitted length")
            if code == "single_line":
                fail("CUSTOMER_GITHUB_APP_BINDINGS must be compact single-line JSON with no newline or CR bytes")
            if code == "utf8":
                fail("CUSTOMER_GITHUB_APP_BINDINGS is not valid UTF-8")
            if code == "bom":
                fail("CUSTOMER_GITHUB_APP_BINDINGS must not contain UTF-8 BOM")
            if code == "forbidden_key":
                fail("CUSTOMER_GITHUB_APP_BINDINGS contains a forbidden JSON key")
            if code == "duplicate_json_key":
                fail("CUSTOMER_GITHUB_APP_BINDINGS contains duplicate JSON keys")
            if code == "root_not_dict":
                fail("CUSTOMER_GITHUB_APP_BINDINGS root must be a JSON object")
            fail("CUSTOMER_GITHUB_APP_BINDINGS is malformed JSON")

        committed_raw = read_regular_bytes(committed_path, "committed bindings file", REPO_ROOT)
        committed_ids = json.loads(committed_raw.decode("utf-8"))
        if type(committed_ids) is not list:
            fail("committed gate-a-binding-records.json must be a JSON array")

        register_statuses = read_register_statuses(register_statuses_path, REPO_ROOT)
        register_statuses_lower = {rid.lower(): st for rid, st in register_statuses.items()}

        committed_set = set(committed_ids)
        is_committed = target_record_id in committed_set
        if require_committed and not is_committed:
            fail("target Record ID is not yet committed in gate-a-binding-records.json")

        if supersedes_record_id:
            if register_statuses.get(supersedes_record_id) != "superseded":
                fail("--supersedes Record ID does not have status 'superseded' in customer-dpa-register.md")
            if supersedes_record_id in committed_set:
                fail("--supersedes Record ID must already be removed from gate-a-binding-records.json")

        seen_keys_lower = set()
        parsed_entries = {}

        for key, val in doppler_map.items():
            if type(key) is not str or not RECORD_ID_RE.match(key) or key in FORBIDDEN_KEYS:
                fail("CUSTOMER_GITHUB_APP_BINDINGS contains an invalid Record ID key")
            lower = key.lower()
            if lower in seen_keys_lower:
                fail("CUSTOMER_GITHUB_APP_BINDINGS contains case-insensitive duplicate Record ID keys")
            seen_keys_lower.add(lower)

            reg_status = register_statuses_lower.get(lower)
            if reg_status in REVOKED_STATUSES:
                fail("CUSTOMER_GITHUB_APP_BINDINGS still contains a terminated DPA Record ID; prune before deploy")
            if reg_status == "superseded" and key != supersedes_record_id:
                fail("CUSTOMER_GITHUB_APP_BINDINGS contains an undeclared superseded DPA Record ID; prune or pass --supersedes")

            if type(val) is not dict:
                fail("CUSTOMER_GITHUB_APP_BINDINGS entry must be a JSON object")
            allowed_keys = {"account_id", "installation_id"}
            if "account_id" not in val or any(k not in allowed_keys for k in val):
                fail("CUSTOMER_GITHUB_APP_BINDINGS entry has missing or unexpected keys")

            acc_id = val["account_id"]
            if type(acc_id) is not int or not (1 <= acc_id <= MAX_SAFE_INT):
                fail("CUSTOMER_GITHUB_APP_BINDINGS account_id must be a positive safe integer")
            if acc_id in DOGFOOD_ACCOUNT_IDS:
                fail("CUSTOMER_GITHUB_APP_BINDINGS account_id collides with DOGFOOD_ACCOUNT_IDS")

            inst_id = None
            if "installation_id" in val:
                inst_id = val["installation_id"]
                if type(inst_id) is not int or not (1 <= inst_id <= MAX_SAFE_INT):
                    fail("CUSTOMER_GITHUB_APP_BINDINGS installation_id must be a positive safe integer")

            parsed_entries[key] = {"account_id": acc_id, "installation_id": inst_id}

        for cid in committed_ids:
            if cid not in parsed_entries:
                fail("an already-committed Gate-A Record ID is missing from CUSTOMER_GITHUB_APP_BINDINGS")

        if target_record_id not in parsed_entries:
            fail("target Record ID is missing from CUSTOMER_GITHUB_APP_BINDINGS")

        target_entry = parsed_entries[target_record_id]

        if supersedes_record_id and supersedes_record_id in parsed_entries:
            sup_entry = parsed_entries[supersedes_record_id]
            if sup_entry["account_id"] != target_entry["account_id"]:
                fail("--supersedes Record ID account_id does not match target Record ID account_id")

        seen_accounts = {}
        seen_installs = {}
        for key, entry in parsed_entries.items():
            if key == supersedes_record_id:
                if entry["installation_id"] is not None:
                    t_inst = target_entry["installation_id"]
                    if t_inst is not None and entry["installation_id"] != t_inst:
                        fail("--supersedes Record ID installation_id conflicts with target Record ID")
                continue
            acc_id = entry["account_id"]
            if acc_id in seen_accounts:
                fail("CUSTOMER_GITHUB_APP_BINDINGS contains duplicate account_id across entries")
            seen_accounts[acc_id] = key
            inst_id = entry["installation_id"]
            if inst_id is not None:
                if inst_id in seen_installs:
                    fail("CUSTOMER_GITHUB_APP_BINDINGS contains duplicate installation_id across entries")
                seen_installs[inst_id] = key

        if supersedes_record_id and supersedes_record_id in parsed_entries:
            sup_inst = parsed_entries[supersedes_record_id]["installation_id"]
            if sup_inst is not None and sup_inst in seen_installs and seen_installs[sup_inst] != target_record_id:
                fail("--supersedes Record ID installation_id collides with a sibling entry")

        extra_uncommitted_count = sum(
            1
            for k in parsed_entries
            if k not in committed_set and k != target_record_id and k != supersedes_record_id
        )

        if pre_install:
            if target_entry["installation_id"] is not None:
                fail("target Record ID already pins installation_id; re-run with --installation-id instead of --pre-install")
            install_match = "skipped_pre_install"
        else:
            target_inst_int = int(target_install_id)
            if target_entry["installation_id"] is not None:
                if target_entry["installation_id"] != target_inst_int:
                    fail("supplied --installation-id does not match pinned installation_id in CUSTOMER_GITHUB_APP_BINDINGS")
                install_match = "pinned_ok"
            else:
                if target_inst_int in seen_installs:
                    fail("supplied --installation-id collides with a sibling entry's pinned installation_id")
                install_match = "unpinned_ok"

        meta = {
            "expected_account_id": target_entry["account_id"],
            "committed": "yes" if is_committed else "pending_pr",
            "extra_uncommitted_count": extra_uncommitted_count,
            "installation_match": install_match,
        }
        fd = os.open(meta_out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(meta, fh)
    except SystemExit:
        raise
    except Exception:
        fail("unexpected validation error while checking CUSTOMER_GITHUB_APP_BINDINGS")

elif mode == "active-set":
    (
        bindings_source,
        doppler_present_flag,
        committed_path,
        register_statuses_path,
        active_out_path,
        repo_root_str,
    ) = sys.argv[2:8]

    REPO_ROOT = Path(repo_root_str).resolve()
    doppler_present = doppler_present_flag == "1"

    out = {
        "dogfood_account_ids": sorted(DOGFOOD_ACCOUNT_IDS),
        "active_by_account": {},
        "gate_a_config_degraded": False,
        "dpa_revoked_excluded": 0,
    }

    try:
        committed_raw = read_regular_bytes(committed_path, "committed bindings file", REPO_ROOT)
        committed_ids = json.loads(committed_raw.decode("utf-8"))
        if type(committed_ids) is not list:
            out["gate_a_config_degraded"] = True
            committed_ids = []
        else:
            seen_cids_lower = set()
            for cid in committed_ids:
                if type(cid) is not str or not RECORD_ID_RE.match(cid) or cid in FORBIDDEN_KEYS:
                    out["gate_a_config_degraded"] = True
                    committed_ids = []
                    break
                low = cid.lower()
                if low in seen_cids_lower:
                    out["gate_a_config_degraded"] = True
                    committed_ids = []
                    break
                seen_cids_lower.add(low)
        register_statuses = read_register_statuses(register_statuses_path, REPO_ROOT)
        register_statuses_lower = {rid.lower(): st for rid, st in register_statuses.items()}

        if not out["gate_a_config_degraded"]:
            if len(committed_ids) == 0 and not doppler_present:
                # Healthy empty Gate-A baseline: zero committed records and unset Doppler.
                pass
            elif not doppler_present:
                out["gate_a_config_degraded"] = True
            else:
                raw_bytes = read_regular_bytes(bindings_source, "bindings source", REPO_ROOT, MAX_CHARS + 1)
                if len(committed_ids) == 0 and len(raw_bytes) == 0:
                    pass
                else:
                    try:
                        doppler_map = parse_doppler_map_bytes(raw_bytes)
                    except ValueError:
                        out["gate_a_config_degraded"] = True
                        doppler_map = None

                    if doppler_map is not None:
                        # Mirror apps/web-platform/server/github/customer-bindings.ts parseGateABindings:
                        # ignore uncommitted Doppler keys; validate & check collisions strictly across committed_ids.
                        # Missing or invalid individual committed entries degrade config while preserving valid siblings;
                        # collisions across committed entries fail the entire Gate-A map closed (preserving DOGFOOD_ACCOUNT_IDS).
                        valid_committed = []
                        for cid in committed_ids:
                            if cid not in doppler_map:
                                out["gate_a_config_degraded"] = True
                                continue
                            val = doppler_map[cid]
                            if type(val) is not dict:
                                out["gate_a_config_degraded"] = True
                                continue
                            allowed_keys = {"account_id", "installation_id"}
                            if "account_id" not in val or any(k not in allowed_keys for k in val):
                                out["gate_a_config_degraded"] = True
                                continue
                            acc_id = val["account_id"]
                            if type(acc_id) is not int or not (1 <= acc_id <= MAX_SAFE_INT):
                                out["gate_a_config_degraded"] = True
                                continue
                            inst_id = None
                            if "installation_id" in val:
                                inst_id = val["installation_id"]
                                if type(inst_id) is not int or not (1 <= inst_id <= MAX_SAFE_INT):
                                    out["gate_a_config_degraded"] = True
                                    continue
                            valid_committed.append((cid, acc_id, inst_id))

                        collision = False
                        seen_acc = set()
                        seen_inst = set()
                        for cid, acc_id, inst_id in valid_committed:
                            if acc_id in DOGFOOD_ACCOUNT_IDS:
                                collision = True
                                break
                            if acc_id in seen_acc:
                                collision = True
                                break
                            seen_acc.add(acc_id)
                            if inst_id is not None:
                                if inst_id in seen_inst:
                                    collision = True
                                    break
                                seen_inst.add(inst_id)

                        if collision:
                            out["gate_a_config_degraded"] = True
                            out["active_by_account"] = {}
                        else:
                            for cid, acc_id, inst_id in valid_committed:
                                reg_st = register_statuses_lower.get(cid.lower())
                                if reg_st not in ADMISSIBLE_STATUSES:
                                    out["dpa_revoked_excluded"] += 1
                                    continue
                                out["active_by_account"][str(acc_id)] = {
                                    "record_id": cid,
                                    "installation_id": inst_id,
                                }
    except SystemExit:
        out["gate_a_config_degraded"] = True
        out["active_by_account"] = {}
    except Exception:
        out["gate_a_config_degraded"] = True
        out["active_by_account"] = {}

    fd = os.open(active_out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(out, fh)
else:
    fail(f"unknown parser mode: {mode}")
PY
}

# ---------------------------------------------------------------------------
# webhook-align: read-only Doppler -> 0600 tmpfs -> GET /app identity ->
# bc_curl PATCH with bounded 401-only retry -> shred.
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "webhook-align" ]]; then
  if [[ "$APP_DOMAIN" == "app.dev.soleur.ai" ]]; then
    echo "WARNING: --domain app.dev.soleur.ai targets the single production soleur-customer App from soleur-github-app/prd" >&2
  fi
  preflight_customer_stage
  setup_customer_work_dir
  read_customer_pem
  read_customer_app_id
  read_customer_webhook_secret
  write_customer_hook_payload
  customer_shred_file "$SECRET_FILE"

  if ! verify_customer_app_identity "$PEM_FILE" "$APP_ID" 1; then
    exit 1
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    customer_shred_file "$HOOK_FILE"
    customer_shred_file "$PEM_FILE"
    printf 'webhook_align=dry_run\n'
    printf 'app=%s\n' "$CUSTOMER_APP_SLUG"
    printf 'domain=%s\n' "$APP_DOMAIN"
    printf 'endpoint=/api/webhooks/github-customer\n'
    exit 0
  fi

  customer_gh_api "PATCH" "${GITHUB_API_BASE}/app/hook/config" "/dev/null" "/dev/null" "$PEM_FILE" "$HOOK_FILE" 1 0
  if [[ "$CUST_CURL_RC" -ne 0 ]]; then
    echo "ERROR: PATCH /app/hook/config curl failed with exit ${CUST_CURL_RC} (HTTP ${CUST_HTTP_CODE:-unknown}); not retrying" >&2
    exit 1
  fi
  if [[ "$CUST_HTTP_CODE" == "401" ]]; then
    echo "ERROR: PATCH /app/hook/config returned HTTP 401 after 3 attempts" >&2
    exit 1
  fi
  if [[ ! "$CUST_HTTP_CODE" =~ ^2[0-9][0-9]$ ]]; then
    echo "ERROR: PATCH /app/hook/config returned HTTP ${CUST_HTTP_CODE:-unknown}; not retrying" >&2
    exit 1
  fi

  customer_shred_file "$HOOK_FILE"
  customer_shred_file "$PEM_FILE"
  printf 'webhook_align=ok\n'
  printf 'app=%s\n' "$CUSTOMER_APP_SLUG"
  printf 'domain=%s\n' "$APP_DOMAIN"
  printf 'endpoint=/api/webhooks/github-customer\n'
  exit 0
fi

fetch_customer_installation_json() {
  local installation_id="$1"
  local redact_stderr="${2:-0}"
  customer_gh_api "GET" "${GITHUB_API_BASE}/app/installations/${installation_id}" "installation.json" "installation.hdr" "$PEM_FILE" "" 1 "$redact_stderr"
  if [[ "$redact_stderr" == "1" ]]; then
    if [[ "$CUST_CURL_RC" -ne 0 ]]; then
      echo "ERROR: GET /app/installations/<redacted> curl failed with exit ${CUST_CURL_RC} (HTTP ${CUST_HTTP_CODE:-unknown})" >&2
      return 1
    fi
    if [[ ! "$CUST_HTTP_CODE" =~ ^2[0-9][0-9]$ ]]; then
      echo "ERROR: GET /app/installations/<redacted> returned HTTP ${CUST_HTTP_CODE:-unknown}" >&2
      return 1
    fi
  else
    if [[ "$CUST_CURL_RC" -ne 0 ]]; then
      echo "ERROR: GET /app/installations/${installation_id} curl failed with exit ${CUST_CURL_RC} (HTTP ${CUST_HTTP_CODE:-unknown})" >&2
      return 1
    fi
    if [[ ! "$CUST_HTTP_CODE" =~ ^2[0-9][0-9]$ ]]; then
      echo "ERROR: GET /app/installations/${installation_id} returned HTTP ${CUST_HTTP_CODE:-unknown}" >&2
      return 1
    fi
  fi
  return 0
}

# ---------------------------------------------------------------------------
# resolve-binding: validate one installation id, read customer credentials,
# and print only account.id, account.type, and suspended_at.
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "resolve-binding" ]]; then
  preflight_customer_stage
  setup_customer_work_dir
  read_customer_pem
  read_customer_app_id

  if ! fetch_customer_installation_json "$INSTALLATION_ID" 0; then
    exit 1
  fi

  python3 -I - "$INSTALL_FILE" "$INSTALLATION_ID" <<'PY'
import json, sys
response_path, requested_id = sys.argv[1], sys.argv[2]
def fail(message):
    sys.stderr.write(f"ERROR: {message}\n")
    sys.exit(1)
def has_control_chars(value):
    return any(ord(char) < 32 or ord(char) == 127 for char in value)
try:
    with open(response_path, "r", encoding="utf-8") as fh:
        data = json.load(fh)
except (OSError, UnicodeError, json.JSONDecodeError):
    fail("malformed installation JSON")
if type(data) is not dict:
    fail("malformed installation JSON")
if type(data.get("id")) is not int:
    fail("malformed top-level installation id")
if str(data["id"]) != requested_id:
    fail("top-level installation id mismatch")
account = data.get("account")
if type(account) is not dict:
    fail("malformed installation account")
account_id = account.get("id")
if type(account_id) is not int or not 1 <= account_id <= 9007199254740991:
    fail("malformed account id")
account_type = account.get("type")
if type(account_type) is not str or not account_type or has_control_chars(account_type):
    fail("malformed account type")
if "suspended_at" not in data:
    fail("missing suspended_at")
suspended_at = data["suspended_at"]
if suspended_at is not None and (
    type(suspended_at) is not str or not suspended_at or has_control_chars(suspended_at)
):
    fail("malformed suspended_at")
sys.stdout.write(f"account.id={account_id}\n")
sys.stdout.write(f"account.type={account_type}\n")
sys.stdout.write(f"suspended_at={'null' if suspended_at is None else suspended_at}\n")
PY

  customer_shred_file "$INSTALL_FILE"
  customer_shred_file "$PEM_FILE"
  exit 0
fi

# ---------------------------------------------------------------------------
# verify-binding: pre-activation Gate-A verifier (ADR-350, #14422).
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "verify-binding" ]]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: required command missing: python3" >&2
    exit 1
  fi
  if [[ "$VERIFY_PRE_INSTALL" -eq 0 ]]; then
    for bin in curl openssl; do
      if ! command -v "$bin" >/dev/null 2>&1; then
        echo "ERROR: required command missing: $bin" >&2
        exit 1
      fi
    done
    validate_customer_api_base
  fi
  if [[ -n "${BOOTSTRAP_TMPFS_DIR:-}" && "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
    echo "ERROR: BOOTSTRAP_TMPFS_DIR override refused without test seam" >&2
    exit 2
  fi
  if [[ -z "$VERIFY_BINDINGS_JSON_FILE" || "$VERIFY_PRE_INSTALL" -eq 0 ]]; then
    if ! command -v doppler >/dev/null 2>&1; then
      echo "ERROR: required command missing: doppler" >&2
      exit 1
    fi
  fi

  setup_customer_work_dir

  GUARD_SCRIPT="$REPO_ROOT/scripts/customer-dpa-register-guard.sh"
  if [[ ! -f "$GUARD_SCRIPT" ]]; then
    echo "ERROR: missing customer DPA register guard script" >&2
    exit 1
  fi

  REGISTER_STATUS_LINE=""
  reg_rc=0
  REGISTER_STATUS_LINE="$(bash "$GUARD_SCRIPT" --register "$VERIFY_REGISTER" check-record "$VERIFY_RECORD_ID")" || reg_rc=$?
  if [[ "$reg_rc" -eq 2 ]]; then
    exit 2
  fi
  if [[ "$reg_rc" -ne 0 || "$REGISTER_STATUS_LINE" != record_status=* ]]; then
    echo "ERROR: target Record ID failed customer-dpa-register.md admissible status check" >&2
    exit 1
  fi
  REGISTER_STATUS="${REGISTER_STATUS_LINE#record_status=}"

  parity_rc=0
  bash "$GUARD_SCRIPT" --register "$VERIFY_REGISTER" --bindings "$VERIFY_BINDINGS" assert-parity >/dev/null || parity_rc=$?
  if [[ "$parity_rc" -eq 2 ]]; then
    exit 2
  fi
  if [[ "$parity_rc" -ne 0 ]]; then
    echo "ERROR: committed gate-a-binding-records.json failed customer-dpa-register.md parity check" >&2
    exit 1
  fi

  dump_rc=0
  bash "$GUARD_SCRIPT" --register "$VERIFY_REGISTER" dump-statuses \
    | python3 -I -c '
import os, sys
out_path = sys.argv[1]
raw = sys.stdin.read()
fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    fh.write(raw)
' "$REGISTER_STATUSES_FILE" || dump_rc=$?
  if [[ "$dump_rc" -eq 2 ]]; then
    exit 2
  fi
  if [[ "$dump_rc" -ne 0 ]]; then
    echo "ERROR: failed reading customer-dpa-register.md statuses" >&2
    exit 1
  fi

  BINDINGS_SOURCE=""
  if [[ -n "$VERIFY_BINDINGS_JSON_FILE" ]]; then
    BINDINGS_SOURCE="$VERIFY_BINDINGS_JSON_FILE"
  else
    doppler_rc=0
    doppler secrets get CUSTOMER_GITHUB_APP_BINDINGS --project soleur --config prd --json 2>/dev/null \
      | python3 -I -c '
import json, os, sys
out_path = sys.argv[1]
try:
    raw_stdin = sys.stdin.read()
    if not raw_stdin:
        sys.exit(1)
    envelope = json.loads(raw_stdin)
    if type(envelope) is not dict or "CUSTOMER_GITHUB_APP_BINDINGS" not in envelope:
        sys.stderr.write("ERROR: Doppler JSON envelope missing CUSTOMER_GITHUB_APP_BINDINGS\n")
        sys.exit(1)
    entry = envelope["CUSTOMER_GITHUB_APP_BINDINGS"]
    if type(entry) is not dict or type(entry.get("computed")) is not str:
        sys.stderr.write("ERROR: Doppler JSON envelope missing computed string for CUSTOMER_GITHUB_APP_BINDINGS\n")
        sys.exit(1)
    fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "wb") as fh:
        fh.write(entry["computed"].encode("utf-8"))
except SystemExit:
    raise
except Exception:
    sys.stderr.write("ERROR: failed extracting CUSTOMER_GITHUB_APP_BINDINGS from Doppler JSON\n")
    sys.exit(1)
' "$BINDINGS_ENV_FILE" || doppler_rc=$?
    if [[ "$doppler_rc" -ne 0 ]]; then
      echo "ERROR: cannot read CUSTOMER_GITHUB_APP_BINDINGS from soleur/prd" >&2
      exit 1
    fi
    BINDINGS_SOURCE="$BINDINGS_ENV_FILE"
  fi

  validate_rc=0
  parse_customer_gate_a_bindings "verify-binding" \
    "$BINDINGS_SOURCE" "$VERIFY_BINDINGS" "$VERIFY_RECORD_ID" "$VERIFY_PRE_INSTALL" \
    "$INSTALLATION_ID" "$VERIFY_REQUIRE_COMMITTED" "$VERIFY_META_FILE" \
    "$REGISTER_STATUSES_FILE" "$VERIFY_SUPERSEDES" "$REPO_ROOT" || validate_rc=$?

  customer_shred_file "$BINDINGS_ENV_FILE"
  customer_shred_file "$REGISTER_STATUSES_FILE"
  if [[ "$validate_rc" -ne 0 ]]; then
    exit "$validate_rc"
  fi

  if [[ "$VERIFY_PRE_INSTALL" -eq 1 ]]; then
    python3 -I - "$VERIFY_META_FILE" "$VERIFY_RECORD_ID" "$REGISTER_STATUS" <<'PY'
import json, sys
meta_path, record_id, register_status = sys.argv[1:4]
with open(meta_path, "r", encoding="utf-8") as fh:
    meta = json.load(fh)
sys.stdout.write("verify_binding=ok\n")
sys.stdout.write(f"record_id={record_id}\n")
sys.stdout.write(f"register_status={register_status}\n")
sys.stdout.write(f"committed={meta['committed']}\n")
sys.stdout.write(f"extra_uncommitted_count={meta['extra_uncommitted_count']}\n")
sys.stdout.write("live_installation_check=skipped_pre_install\n")
sys.stdout.write("account_match=skipped_pre_install\n")
sys.stdout.write("installation_match=skipped_pre_install\n")
sys.stdout.write("account_type=skipped_pre_install\n")
sys.stdout.write("repository_selection=skipped_pre_install\n")
sys.stdout.write("suspended=skipped_pre_install\n")
sys.stdout.write(
    "clo_l2_notice=account.type unchecked in --pre-install mode; confirm Organization vs User before writing any personal User account_id to Doppler (non-waivable CLO Ruling L2 Doppler Inc Art. 28(3) DPA + Chapter V + secret-version-history + sub-processors.md/Schedule 2 alignment required first)\n"
)
PY
    customer_shred_file "$VERIFY_META_FILE"
    exit 0
  fi

  read_customer_pem
  read_customer_app_id

  if ! fetch_customer_installation_json "$INSTALLATION_ID" 1; then
    exit 1
  fi

  live_rc=0
  python3 -I - "$INSTALL_FILE" "$VERIFY_META_FILE" "$INSTALLATION_ID" "$VERIFY_RECORD_ID" "$REGISTER_STATUS" <<'PY' || live_rc=$?
import json, sys
response_path, meta_path, requested_id, record_id, register_status = sys.argv[1:6]
def fail(msg: str) -> None:
    sys.stderr.write(f"ERROR: {msg}\n")
    sys.exit(1)
try:
    with open(meta_path, "r", encoding="utf-8") as fh:
        meta = json.load(fh)
    try:
        with open(response_path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, UnicodeError, json.JSONDecodeError):
        fail("malformed installation JSON from GitHub")
    if type(data) is not dict:
        fail("malformed installation JSON from GitHub")
    if type(data.get("id")) is not int or str(data["id"]) != requested_id:
        fail("top-level installation id mismatch from GitHub")
    account = data.get("account")
    if type(account) is not dict:
        fail("malformed installation account from GitHub")
    account_id = account.get("id")
    if type(account_id) is not int or account_id != meta["expected_account_id"]:
        fail("live installation account.id does not match CUSTOMER_GITHUB_APP_BINDINGS")
    if "suspended_at" not in data or data["suspended_at"] is not None:
        fail("installation is suspended or missing suspended_at")
    account_type = account.get("type")
    if account_type not in ("Organization", "User"):
        fail("unsupported installation account.type")
    repo_selection = data.get("repository_selection")
    if repo_selection not in ("selected", "all"):
        repo_selection = "unknown"
    if account_type == "User" and repo_selection != "selected":
        fail("CLO Ruling L2 requires repository_selection=selected for User accounts; scope installation to Selected repositories")
    sys.stdout.write("verify_binding=ok\n")
    sys.stdout.write(f"record_id={record_id}\n")
    sys.stdout.write(f"register_status={register_status}\n")
    sys.stdout.write(f"committed={meta['committed']}\n")
    sys.stdout.write(f"extra_uncommitted_count={meta['extra_uncommitted_count']}\n")
    sys.stdout.write("live_installation_check=ok\n")
    sys.stdout.write("account_match=ok\n")
    sys.stdout.write(f"installation_match={meta['installation_match']}\n")
    sys.stdout.write(f"account_type={account_type}\n")
    sys.stdout.write(f"repository_selection={repo_selection}\n")
    sys.stdout.write("suspended=false\n")
    if account_type == "User":
        sys.stdout.write(
            "clo_l2_warning=account.type=User; CLO Ruling L2 requires verified B2B Order Block, non-waivable Doppler Inc Art. 28(3) DPA + Chapter V + secret-version-history verification and docs/legal/sub-processors.md + Schedule 2 alignment BEFORE writing any User account_id to CUSTOMER_GITHUB_APP_BINDINGS (stop and prune if unmet), Selected-repositories scope, branch-protection/Environment feasibility, and Art. 28(3)(g)/Art. 17 offboarding pruning\n"
        )
except SystemExit:
    raise
except Exception:
    fail("unexpected verification error while checking live installation")
PY

  customer_shred_file "$VERIFY_META_FILE"
  customer_shred_file "$INSTALL_FILE"
  customer_shred_file "$PEM_FILE"
  exit "$live_rc"
fi

# ---------------------------------------------------------------------------
# rotate-key-park (#14426): park live CUSTOMER_GITHUB_APP_PRIVATE_KEY into
# soleur-github-app/prd_retired (CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED).
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "rotate-key-park" ]]; then
  preflight_customer_stage
  setup_customer_work_dir
  check_soleur_prd_no_customer_pem
  read_customer_app_id
  read_customer_pem
  if ! verify_customer_app_identity "$PEM_FILE" "$APP_ID" 1; then
    exit 1
  fi

  RETIRED_MEMBERSHIP="$(check_prd_retired_membership)"
  RETIRED_STATUS=""
  if [[ "$RETIRED_MEMBERSHIP" == "present" ]]; then
    RETIRED_RAW="$WORK_DIR/retired-raw.pem"
    RETIRED_PEM="$WORK_DIR/retired.pem"
    if ! doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
      --project soleur-github-app --config prd_retired --plain > "$RETIRED_RAW"; then
      echo "ERROR: failed reading existing CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED from soleur-github-app/prd_retired" >&2
      exit 1
    fi
    chmod 600 "$RETIRED_RAW"
    EXISTING_RETIRED_FP="$(normalize_and_fingerprint_pem "$RETIRED_RAW" "$RETIRED_PEM" "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED")"
    customer_shred_file "$RETIRED_RAW"
    customer_shred_file "$RETIRED_PEM"
    if [[ "$EXISTING_RETIRED_FP" == "$LIVE_PEM_FP" ]]; then
      if [[ "$RESUME_FLAG" -eq 1 ]]; then
        RETIRED_STATUS="already_parked"
      else
        echo "ERROR: retired_matches_live (CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED already matches live key; pass --resume to acknowledge)" >&2
        exit 1
      fi
    else
      echo "ERROR: stale_retired_key_present (soleur-github-app/prd_retired holds a different key; verify revocation and prune before parking)" >&2
      exit 1
    fi
  else
    if [[ "$APPLY_DOPPLER" -eq 1 ]]; then
      if ! doppler secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
        --project soleur-github-app --config prd_retired --silent --no-interactive < "$PEM_FILE" >/dev/null; then
        echo "ERROR: failed writing CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED to soleur-github-app/prd_retired" >&2
        exit 1
      fi
      rb_ok=0
      for rb_try in 1 2 3 4; do
        RB_RAW="$WORK_DIR/retired-rb-raw.pem"
        RB_PEM="$WORK_DIR/retired-rb.pem"
        if doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
          --project soleur-github-app --config prd_retired --plain > "$RB_RAW" 2>/dev/null; then
          chmod 600 "$RB_RAW"
          RB_FP="$(normalize_and_fingerprint_pem "$RB_RAW" "$RB_PEM" "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" 2>/dev/null || true)"
          customer_shred_file "$RB_RAW"
          customer_shred_file "$RB_PEM"
          if [[ "$RB_FP" == "$LIVE_PEM_FP" ]]; then
            rb_ok=1
            break
          fi
        fi
        customer_shred_file "$RB_RAW"
        customer_shred_file "$RB_PEM"
        [[ "$rb_try" -lt 4 ]] && sleep $((rb_try * RETRY_SLEEP))
      done
      if [[ "$rb_ok" -ne 1 ]]; then
        echo "ERROR: read-back verification of CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED in soleur-github-app/prd_retired failed" >&2
        exit 1
      fi
      RETIRED_STATUS="parked"
    else
      RETIRED_STATUS="would_park"
    fi
  fi

  customer_shred_file "$PEM_FILE"
  if [[ "$APPLY_DOPPLER" -eq 1 || "$RETIRED_STATUS" == "already_parked" ]]; then
    printf 'rotate_key_park=ok\n'
  else
    printf 'rotate_key_park=dry_run\n'
  fi
  printf 'app=%s\n' "$CUSTOMER_APP_SLUG"
  printf 'live_fingerprint=%s\n' "$LIVE_PEM_FP"
  printf 'retired_status=%s\n' "$RETIRED_STATUS"
  printf 'prd_leak_check=clean\n'
  exit 0
fi

# ---------------------------------------------------------------------------
# rotate-key-install (#14426): validate new PEM, require parked rollback key,
# install into soleur-github-app/prd, verify read-back + GET /app 200.
# Never modifies or deletes caller's --pem-file.
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "rotate-key-install" ]]; then
  preflight_customer_stage
  setup_customer_work_dir
  check_soleur_prd_no_customer_pem
  read_customer_app_id
  read_customer_pem

  CANDIDATE_PEM="$WORK_DIR/candidate-app.pem"
  CANDIDATE_FP=""
  RETIRED_FP="none_emergency"
  SKIP_WRITE=0

  if [[ "$ROLLBACK_FROM_RETIRED" -eq 1 ]]; then
    RETIRED_MEMBERSHIP="$(check_prd_retired_membership)"
    if [[ "$RETIRED_MEMBERSHIP" != "present" ]]; then
      echo "ERROR: CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED is absent in soleur-github-app/prd_retired; nothing to roll back to" >&2
      exit 1
    fi
    RETIRED_RAW="$WORK_DIR/retired-raw.pem"
    if ! doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
      --project soleur-github-app --config prd_retired --plain > "$RETIRED_RAW"; then
      echo "ERROR: failed reading CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED from soleur-github-app/prd_retired" >&2
      exit 1
    fi
    chmod 600 "$RETIRED_RAW"
    CANDIDATE_FP="$(normalize_and_fingerprint_pem "$RETIRED_RAW" "$CANDIDATE_PEM" "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED")"
    customer_shred_file "$RETIRED_RAW"
    RETIRED_FP="$CANDIDATE_FP"
    if [[ "$CANDIDATE_FP" == "$LIVE_PEM_FP" ]]; then
      if [[ "$RESUME_FLAG" -eq 1 ]]; then
        SKIP_WRITE=1
      else
        echo "ERROR: rollback_already_live (live key already matches parked retired key; pass --resume to re-verify)" >&2
        exit 1
      fi
    fi
  elif [[ "$EMERGENCY_REPLACE" -eq 1 ]]; then
    CANDIDATE_FP="$(normalize_and_fingerprint_pem "$ROTATE_PEM_FILE" "$CANDIDATE_PEM" "--pem-file")"
    if [[ "$CANDIDATE_FP" == "$LIVE_PEM_FP" ]]; then
      echo "ERROR: candidate_matches_live (--pem-file matches current broken live key)" >&2
      exit 1
    fi
    # Gate --emergency-replace on proving the current live key returns exact HTTP 401 (retry_401=0).
    customer_gh_api "GET" "${GITHUB_API_BASE}/app" "emerg-live.json" "emerg-live.hdr" "$PEM_FILE" "" 0 0
    customer_shred_file "$WORK_DIR/emerg-live.json"
    customer_shred_file "$WORK_DIR/emerg-live.hdr"
    if [[ "$CUST_CURL_RC" -ne 0 || "$CUST_HTTP_CODE" != "401" ]]; then
      echo "ERROR: --emergency-replace refused because current live key did not return HTTP 401 (curl rc=${CUST_CURL_RC}, HTTP ${CUST_HTTP_CODE:-unknown}); use normal --stage rotate-key-park -> rotate-key-install while live key is valid" >&2
      exit 1
    fi
    RETIRED_MEMBERSHIP="$(check_prd_retired_membership)"
    if [[ "$RETIRED_MEMBERSHIP" == "present" ]]; then
      RETIRED_RAW="$WORK_DIR/retired-raw.pem"
      RETIRED_PEM="$WORK_DIR/retired.pem"
      if doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
        --project soleur-github-app --config prd_retired --plain > "$RETIRED_RAW" 2>/dev/null; then
        chmod 600 "$RETIRED_RAW"
        RETIRED_FP="$(normalize_and_fingerprint_pem "$RETIRED_RAW" "$RETIRED_PEM" "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" 2>/dev/null || printf 'present_unreadable')"
      fi
      customer_shred_file "$RETIRED_RAW"
      customer_shred_file "$RETIRED_PEM"
    fi
  else
    CANDIDATE_FP="$(normalize_and_fingerprint_pem "$ROTATE_PEM_FILE" "$CANDIDATE_PEM" "--pem-file")"

    RETIRED_MEMBERSHIP="$(check_prd_retired_membership)"
    if [[ "$RETIRED_MEMBERSHIP" != "present" ]]; then
      echo "ERROR: CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED is absent in soleur-github-app/prd_retired; run --stage rotate-key-park --apply-doppler first" >&2
      exit 1
    fi
    RETIRED_RAW="$WORK_DIR/retired-raw.pem"
    RETIRED_PEM="$WORK_DIR/retired.pem"
    if ! doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
      --project soleur-github-app --config prd_retired --plain > "$RETIRED_RAW"; then
      echo "ERROR: failed reading CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED from soleur-github-app/prd_retired" >&2
      exit 1
    fi
    chmod 600 "$RETIRED_RAW"
    RETIRED_FP="$(normalize_and_fingerprint_pem "$RETIRED_RAW" "$RETIRED_PEM" "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED")"
    customer_shred_file "$RETIRED_RAW"
    customer_shred_file "$RETIRED_PEM"

    if [[ "$CANDIDATE_FP" == "$LIVE_PEM_FP" ]]; then
      if [[ "$RESUME_FLAG" -eq 1 ]]; then
        if [[ "$RETIRED_FP" == "$CANDIDATE_FP" ]]; then
          echo "ERROR: candidate_matches_live and prd_retired does not hold a distinct rollback key" >&2
          exit 1
        fi
        SKIP_WRITE=1
      else
        if [[ "$RETIRED_FP" != "$CANDIDATE_FP" ]]; then
          echo "ERROR: already_installed_run_rotate_key_verify (live key already matches --pem-file; pass --resume to re-verify or run --stage rotate-key-verify)" >&2
        else
          echo "ERROR: candidate_matches_live (--pem-file matches current live key)" >&2
        fi
        exit 1
      fi
    else
      if [[ "$RETIRED_FP" != "$LIVE_PEM_FP" ]]; then
        echo "ERROR: parked CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED does not match current live key; park current key before installing" >&2
        exit 1
      fi
      if [[ "$CANDIDATE_FP" == "$RETIRED_FP" ]]; then
        echo "ERROR: candidate PEM matches parked retired key" >&2
        exit 1
      fi
    fi
  fi

  # Always verify candidate PEM authenticates as soleur-customer BEFORE any Doppler write.
  if ! verify_customer_app_identity "$CANDIDATE_PEM" "$APP_ID" 1; then
    exit 1
  fi

  RESULT_STATUS="dry_run"
  if [[ "$SKIP_WRITE" -eq 1 ]]; then
    if ! verify_customer_app_identity "$PEM_FILE" "$APP_ID" 1; then
      exit 1
    fi
    RESULT_STATUS="resumed_ok"
  elif [[ "$APPLY_DOPPLER" -eq 1 ]]; then
    if ! doppler secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY \
      --project soleur-github-app --config prd --silent --no-interactive < "$CANDIDATE_PEM" >/dev/null; then
      echo "ERROR: failed writing CUSTOMER_GITHUB_APP_PRIVATE_KEY to soleur-github-app/prd" >&2
      exit 1
    fi
    rb_ok=0
    rb_last_err=""
    RB_PEM="$WORK_DIR/live-rb.pem"
    for rb_try in 1 2 3 4 5; do
      RB_RAW="$WORK_DIR/live-rb-raw.pem"
      if doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY \
        --project soleur-github-app --config prd --plain > "$RB_RAW" 2>/dev/null; then
        chmod 600 "$RB_RAW"
        RB_FP="$(normalize_and_fingerprint_pem "$RB_RAW" "$RB_PEM" "CUSTOMER_GITHUB_APP_PRIVATE_KEY" 2>/dev/null || true)"
        customer_shred_file "$RB_RAW"
        if [[ "$RB_FP" == "$CANDIDATE_FP" ]]; then
          : > "$WORK_DIR/rb-verify.err"
          if verify_customer_app_identity "$RB_PEM" "$APP_ID" 1 >/dev/null 2>"$WORK_DIR/rb-verify.err"; then
            customer_shred_file "$WORK_DIR/rb-verify.err"
            rb_ok=1
            break
          fi
          grep -E '^SOLEUR_CREDENTIAL_REFUSED ' "$WORK_DIR/rb-verify.err" >&2 || true
          rb_last_err="$(grep -vE '^SOLEUR_CREDENTIAL_REFUSED ' "$WORK_DIR/rb-verify.err" 2>/dev/null | head -n 3 || true)"
          customer_shred_file "$WORK_DIR/rb-verify.err"
        fi
      fi
      customer_shred_file "$RB_RAW"
      customer_shred_file "$RB_PEM"
      [[ "$rb_try" -lt 5 ]] && sleep $((rb_try * RETRY_SLEEP))
    done
    customer_shred_file "$RB_PEM"
    if [[ "$rb_ok" -ne 1 ]]; then
      if [[ -n "$rb_last_err" ]]; then
        printf '%s\n' "$rb_last_err" >&2
      fi
      if [[ "$EMERGENCY_REPLACE" -eq 1 ]]; then
        echo "ERROR: doppler_write=committed_verify_failed (Doppler write succeeded but post-write read-back/GET /app verification failed; verify live key via --stage rotate-key-verify)" >&2
      else
        echo "ERROR: doppler_write=committed_verify_failed (Doppler write succeeded but post-write read-back/GET /app verification failed; re-run with --resume)" >&2
      fi
      exit 1
    fi
    if [[ "$ROLLBACK_FROM_RETIRED" -eq 1 ]]; then
      RESULT_STATUS="rollback_ok"
    elif [[ "$EMERGENCY_REPLACE" -eq 1 ]]; then
      RESULT_STATUS="emergency_ok"
    else
      RESULT_STATUS="ok"
    fi
  fi

  customer_shred_file "$CANDIDATE_PEM"
  customer_shred_file "$PEM_FILE"
  printf 'rotate_key_install=%s\n' "$RESULT_STATUS"
  printf 'app=%s\n' "$CUSTOMER_APP_SLUG"
  printf 'new_fingerprint=%s\n' "$CANDIDATE_FP"
  printf 'retired_fingerprint=%s\n' "$RETIRED_FP"
  printf 'prd_leak_check=clean\n'
  if [[ "$ROLLBACK_FROM_RETIRED" -eq 1 ]]; then
    printf 'next_gate=redeploy_fleet_and_verify_customer_ok_on_web1_and_web2_plus_drift_guard_after_rollback\n'
  else
    printf 'next_gate=redeploy_fleet_and_verify_customer_ok_on_web1_and_web2_plus_drift_guard_before_github_delete\n'
  fi
  exit 0
fi

# ---------------------------------------------------------------------------
# rotate-key-verify (#14426): verify live key 200, soleur/prd clean, 0 tokens
# on prd_retired, optional exact 401 revocation proof + safe prune.
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "rotate-key-verify" ]]; then
  preflight_customer_stage
  setup_customer_work_dir
  check_soleur_prd_no_customer_pem
  read_customer_app_id
  read_customer_pem

  if ! verify_customer_app_identity "$PEM_FILE" "$APP_ID" 1; then
    exit 1
  fi
  customer_gh_api "GET" "${GITHUB_API_BASE}/app/installations?per_page=1" "inst-check.json" "inst-check.hdr" "$PEM_FILE" "" 1 0
  if [[ "$CUST_CURL_RC" -ne 0 || "$CUST_HTTP_CODE" != "200" ]]; then
    echo "ERROR: GET /app/installations?per_page=1 failed (curl rc=${CUST_CURL_RC}, HTTP ${CUST_HTTP_CODE:-unknown})" >&2
    exit 1
  fi
  customer_shred_file "$WORK_DIR/inst-check.json"

  TOKENS_FILE="$WORK_DIR/prd-retired-tokens.json"
  if ! doppler configs tokens -p soleur-github-app -c prd_retired --json > "$TOKENS_FILE"; then
    echo "ERROR: failed listing service tokens for soleur-github-app/prd_retired" >&2
    exit 1
  fi
  python3 -I - "$TOKENS_FILE" <<'PY'
import json, sys
try:
    toks = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except (OSError, ValueError, json.JSONDecodeError):
    sys.stderr.write("ERROR: prd_retired tokens listing returned invalid JSON\n")
    sys.exit(1)
if type(toks) is not list:
    sys.stderr.write("ERROR: prd_retired tokens listing is not a JSON list\n")
    sys.exit(1)
if len(toks) != 0:
    sys.stderr.write(f"ERROR: soleur-github-app/prd_retired must have 0 service tokens (found {len(toks)})\n")
    sys.exit(1)
PY
  customer_shred_file "$TOKENS_FILE"

  RETIRED_REVOKED="not_checked"
  RETIRED_PRUNED="false"
  if [[ "$EXPECT_RETIRED_REVOKED" -eq 1 ]]; then
    RETIRED_MEMBERSHIP="$(check_prd_retired_membership)"
    if [[ "$RETIRED_MEMBERSHIP" != "present" ]]; then
      echo "ERROR: CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED is absent in soleur-github-app/prd_retired; cannot prove revocation" >&2
      exit 1
    fi
    RETIRED_RAW="$WORK_DIR/retired-raw.pem"
    RETIRED_PEM="$WORK_DIR/retired.pem"
    if ! doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
      --project soleur-github-app --config prd_retired --plain > "$RETIRED_RAW"; then
      echo "ERROR: failed reading CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED from soleur-github-app/prd_retired" >&2
      exit 1
    fi
    chmod 600 "$RETIRED_RAW"
    RETIRED_FP="$(normalize_and_fingerprint_pem "$RETIRED_RAW" "$RETIRED_PEM" "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED")"
    customer_shred_file "$RETIRED_RAW"

    if [[ "$RETIRED_FP" != "$EXPECTED_RETIRED_FP" ]]; then
      echo "ERROR: parked retired key fingerprint does not match --expected-retired-fingerprint" >&2
      exit 1
    fi
    if [[ "$RETIRED_FP" == "$LIVE_PEM_FP" ]]; then
      echo "ERROR: parked retired key fingerprint equals live key fingerprint" >&2
      exit 1
    fi

    # Negative revocation proof: retry_401=0, require exact HTTP 401.
    customer_gh_api "GET" "${GITHUB_API_BASE}/app" "revoked-app.json" "revoked-app.hdr" "$RETIRED_PEM" "" 0 0
    customer_shred_file "$RETIRED_PEM"
    customer_shred_file "$WORK_DIR/revoked-app.json"
    if [[ "$CUST_CURL_RC" -ne 0 || "$CUST_HTTP_CODE" != "401" ]]; then
      echo "ERROR: retired key revocation check expected exact HTTP 401 (got curl rc=${CUST_CURL_RC}, HTTP ${CUST_HTTP_CODE:-unknown})" >&2
      exit 1
    fi
    RETIRED_REVOKED="verified"

    if [[ "$PRUNE_RETIRED" -eq 1 && "$APPLY_DOPPLER" -eq 1 ]]; then
      if ! doppler secrets delete CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED \
        -p soleur-github-app -c prd_retired --yes >/dev/null; then
        echo "ERROR: failed deleting CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED from soleur-github-app/prd_retired" >&2
        exit 1
      fi
      POST_MEMBERSHIP="$(check_prd_retired_membership)"
      if [[ "$POST_MEMBERSHIP" != "absent" ]]; then
        echo "ERROR: post-prune verification failed: CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED still present" >&2
        exit 1
      fi
      RETIRED_PRUNED="true"
    fi
  fi

  customer_shred_file "$PEM_FILE"
  printf 'rotate_key_verify=ok\n'
  printf 'app=%s\n' "$CUSTOMER_APP_SLUG"
  printf 'live_fingerprint=%s\n' "$LIVE_PEM_FP"
  printf 'prd_leak_check=clean\n'
  printf 'prd_retired_tokens=0\n'
  printf 'retired_revoked=%s\n' "$RETIRED_REVOKED"
  printf 'retired_pruned=%s\n' "$RETIRED_PRUNED"
  exit 0
fi

# ---------------------------------------------------------------------------
# redeliver-webhooks (#14430): operator-controlled, binding-verified, audited
# customer webhook delivery replay (dry-run by default; --apply to POST).
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "redeliver-webhooks" ]]; then
  # Optional frozen-clock test seam (strictly gated behind BOOTSTRAP_ALLOW_INSECURE_API_BASE=1).
  NOW_UTC_OVERRIDE="${BOOTSTRAP_NOW_UTC:-}"
  if [[ -n "$NOW_UTC_OVERRIDE" && "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
    echo "ERROR: BOOTSTRAP_NOW_UTC override refused without test seam" >&2
    exit 2
  fi

  preflight_customer_stage

  # Validate timestamps, 72h window, and --audit-log path BEFORE touching Doppler/network.
  GIT_COMMON_DIR="$(git -C "$REPO_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  WINDOW_META="$(python3 -I - "$REDELIVER_SINCE" "$REDELIVER_UNTIL" "$REDELIVER_INCLUDE_2XX" "$REDELIVER_AUDIT_LOG" "$REPO_ROOT" "$GIT_COMMON_DIR" "$NOW_UTC_OVERRIDE" <<'PY' || exit 2
import datetime, os, re, sys
from pathlib import Path

since_str, until_str, inc2xx_flag, audit_log, repo_root_str, git_common_str, now_override = sys.argv[1:8]
ISO_RE = re.compile(r"\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\Z")

def parse_utc(val: str, label: str) -> datetime.datetime:
    if not ISO_RE.match(val):
        sys.stderr.write(f"ERROR: {label} must be strict UTC ISO-8601 (YYYY-MM-DDTHH:MM:SSZ)\n")
        sys.exit(2)
    try:
        return datetime.datetime.strptime(val, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    except ValueError:
        sys.stderr.write(f"ERROR: {label} is not a valid calendar UTC timestamp\n")
        sys.exit(2)

if now_override:
    now = parse_utc(now_override, "BOOTSTRAP_NOW_UTC")
else:
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)

since_dt = parse_utc(since_str, "--since")
if since_dt > now + datetime.timedelta(seconds=60):
    sys.stderr.write("ERROR: --since cannot be in the future\n")
    sys.exit(2)

if until_str:
    until_dt = parse_utc(until_str, "--until")
    until_norm = until_str
else:
    until_dt = now
    until_norm = now.strftime("%Y-%m-%dT%H:%M:%SZ")

if not (since_dt < until_dt):
    sys.stderr.write("ERROR: --since must be strictly earlier than --until\n")
    sys.exit(2)

if inc2xx_flag == "1":
    if (until_dt - since_dt).total_seconds() > 72 * 3600:
        sys.stderr.write("ERROR: --include-2xx window (--until - --since) must not exceed 72 hours\n")
        sys.exit(2)

retention_warn = "since_older_than_72h" if (now - since_dt).total_seconds() > 72 * 3600 else "none"

if audit_log:
    if audit_log.endswith("/"):
        sys.stderr.write("ERROR: --audit-log must name a file, not a directory\n")
        sys.exit(2)
    if os.path.islink(audit_log):
        sys.stderr.write("ERROR: --audit-log refuses symlinks\n")
        sys.exit(2)
    if os.path.exists(audit_log):
        sys.stderr.write("ERROR: --audit-log refuses existing file (O_EXCL)\n")
        sys.exit(2)
    unresolved = Path(os.path.abspath(audit_log))
    parent_real = Path(os.path.realpath(str(unresolved.parent)))
    if not parent_real.is_dir() or not os.access(str(parent_real), os.W_OK | os.X_OK):
        sys.stderr.write("ERROR: --audit-log parent directory does not exist or is not writable\n")
        sys.exit(2)
    resolved_target = parent_real / unresolved.name

    forbidden_roots = [Path(repo_root_str).resolve()]
    if git_common_str:
        gp = Path(git_common_str).resolve()
        forbidden_roots.append(gp)
        forbidden_roots.append(gp.parent)

    for candidate in (unresolved, resolved_target):
        for root in forbidden_roots:
            if candidate == root or root in candidate.parents:
                sys.stderr.write("ERROR: --audit-log must be outside the git repository and worktrees\n")
                sys.exit(2)
        for anc in candidate.parents:
            if os.path.lexists(str(anc / ".git")):
                sys.stderr.write("ERROR: --audit-log must not sit inside any git repository or worktree\n")
                sys.exit(2)

print(f"WINDOW_UNTIL={until_norm}")
print(f"RETENTION_WARN={retention_warn}")
PY
)"
  REDELIVER_UNTIL_RESOLVED="$(printf '%s\n' "$WINDOW_META" | awk -F= '$1=="WINDOW_UNTIL"{print $2}')"
  RETENTION_WARN="$(printf '%s\n' "$WINDOW_META" | awk -F= '$1=="RETENTION_WARN"{print $2}')"

  setup_customer_work_dir
  read_customer_app_id
  read_customer_pem

  if ! verify_customer_app_identity "$PEM_FILE" "$APP_ID" 1; then
    exit 1
  fi

  GUARD_SCRIPT="$REPO_ROOT/scripts/customer-dpa-register-guard.sh"
  if [[ ! -f "$GUARD_SCRIPT" ]]; then
    echo "ERROR: missing customer DPA register guard script" >&2
    exit 1
  fi

  dump_rc=0
  bash "$GUARD_SCRIPT" --register "$VERIFY_REGISTER" dump-statuses \
    | python3 -I -c '
import os, sys
out_path = sys.argv[1]
raw = sys.stdin.read()
fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    fh.write(raw)
' "$REGISTER_STATUSES_FILE" || dump_rc=$?
  if [[ "$dump_rc" -eq 2 ]]; then
    exit 2
  fi
  if [[ "$dump_rc" -ne 0 ]]; then
    echo "ERROR: failed reading customer-dpa-register.md statuses" >&2
    exit 1
  fi

  DOPPLER_BINDINGS_PRESENT=0
  BINDINGS_SOURCE="$BINDINGS_ENV_FILE"
  if [[ -n "$VERIFY_BINDINGS_JSON_FILE" ]]; then
    BINDINGS_SOURCE="$VERIFY_BINDINGS_JSON_FILE"
    DOPPLER_BINDINGS_PRESENT=1
  else
    doppler_rc=0
    doppler secrets get CUSTOMER_GITHUB_APP_BINDINGS --project soleur --config prd --json 2>/dev/null \
      | python3 -I -c '
import json, os, sys
out_path = sys.argv[1]
raw_stdin = sys.stdin.read()
if not raw_stdin:
    sys.exit(1)
envelope = json.loads(raw_stdin)
if type(envelope) is not dict or "CUSTOMER_GITHUB_APP_BINDINGS" not in envelope:
    sys.exit(1)
entry = envelope["CUSTOMER_GITHUB_APP_BINDINGS"]
if type(entry) is not dict or type(entry.get("computed")) is not str:
    sys.exit(1)
fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "wb") as fh:
    fh.write(entry["computed"].encode("utf-8"))
' "$BINDINGS_ENV_FILE" 2>/dev/null || doppler_rc=$?
    if [[ "$doppler_rc" -eq 0 ]]; then
      DOPPLER_BINDINGS_PRESENT=1
    else
      : > "$BINDINGS_ENV_FILE"
      DOPPLER_BINDINGS_PRESENT=0
    fi
  fi

  ACTIVE_BINDINGS_FILE="$WORK_DIR/active-bindings.json"
  parse_customer_gate_a_bindings "active-set" \
    "$BINDINGS_SOURCE" "$DOPPLER_BINDINGS_PRESENT" "$VERIFY_BINDINGS" \
    "$REGISTER_STATUSES_FILE" "$ACTIVE_BINDINGS_FILE" "$REPO_ROOT"
  customer_shred_file "$BINDINGS_ENV_FILE"
  customer_shred_file "$REGISTER_STATUSES_FILE"

  # Helper: live check one installation_id -> sets LIVE_INST_VERDICT ("bound:<scope>", "unbound", "unknown", "abort_auth", or "abort_rate").
  declare -A INST_CACHE=()
  INST_CACHE_FILE="$WORK_DIR/inst-cache.json"
  LIVE_INST_VERDICT=""

  check_live_installation_binding() {
    local iid="$1"
    if [[ -n "${INST_CACHE[$iid]+x}" ]]; then
      LIVE_INST_VERDICT="${INST_CACHE[$iid]}"
      return 0
    fi

    customer_gh_api "GET" "${GITHUB_API_BASE}/app/installations/${iid}" "inst-live.json" "inst-live.hdr" "$PEM_FILE" "" 1 1
    local verdict=""
    if [[ "$CUST_CURL_RC" -ne 0 ]]; then
      verdict="unknown"
    elif [[ "$CUST_HTTP_CODE" == "401" ]]; then
      verdict="abort_auth"
    elif [[ "$CUST_HTTP_CODE" == "429" ]]; then
      verdict="abort_rate"
    elif [[ "$CUST_HTTP_CODE" == "403" ]]; then
      if grep -qiE '^(retry-after:|x-ratelimit-remaining:[[:space:]]*0\b)' "$WORK_DIR/inst-live.hdr" 2>/dev/null; then
        verdict="abort_rate"
      else
        verdict="unknown"
      fi
    elif [[ "$CUST_HTTP_CODE" == "404" ]]; then
      verdict="unbound"
    elif [[ "$CUST_HTTP_CODE" == "200" ]]; then
      verdict="$(python3 -I - "$WORK_DIR/inst-live.json" "$ACTIVE_BINDINGS_FILE" "$iid" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
    active = json.load(open(sys.argv[2], "r", encoding="utf-8"))
except (OSError, ValueError, json.JSONDecodeError):
    sys.stdout.write("unknown")
    sys.exit(0)
req_iid = int(sys.argv[3])
if type(data) is not dict:
    sys.stdout.write("unknown")
    sys.exit(0)
if type(data.get("id")) is not int or data["id"] != req_iid:
    sys.stdout.write("unknown")
    sys.exit(0)
if "suspended_at" not in data or data["suspended_at"] is not None:
    sys.stdout.write("unbound")
    sys.exit(0)
acct = data.get("account")
if type(acct) is not dict:
    sys.stdout.write("unknown")
    sys.exit(0)
aid = acct.get("id")
if type(aid) is not int or aid <= 0:
    sys.stdout.write("unknown")
    sys.exit(0)
if aid in set(active.get("dogfood_account_ids", [])):
    sys.stdout.write("bound:dogfood")
    sys.exit(0)
entry = active.get("active_by_account", {}).get(str(aid))
if entry is None:
    sys.stdout.write("unbound")
    sys.exit(0)
pin = entry.get("installation_id")
if pin is not None and pin != req_iid:
    sys.stdout.write("unbound")
    sys.exit(0)
sys.stdout.write(f"bound:{entry['record_id']}")
PY
)"
    else
      verdict="unknown"
    fi

    customer_shred_file "$WORK_DIR/inst-live.json"
    customer_shred_file "$WORK_DIR/inst-live.hdr"

    INST_CACHE["$iid"]="$verdict"
    LIVE_INST_VERDICT="$verdict"
  }

  # If --installation-id is set, verify target binding BEFORE scanning deliveries.
  if [[ -n "$INSTALLATION_ID" ]]; then
    check_live_installation_binding "$INSTALLATION_ID"
    case "$LIVE_INST_VERDICT" in
      bound:*) ;;
      abort_auth)
        echo "ERROR: installation binding lookup aborted on HTTP 401; verify customer App private key" >&2
        printf 'redelivery_status=auth_aborted\n'
        exit 1
        ;;
      abort_rate)
        echo "ERROR: installation binding lookup hit GitHub rate limit; retry after rate-limit reset" >&2
        printf 'redelivery_status=rate_limited\n'
        exit 1
        ;;
      *)
        echo "ERROR: target --installation-id failed fail-closed binding verification (${LIVE_INST_VERDICT})" >&2
        exit 1
        ;;
    esac
  fi

  # Paginate GET /app/hook/deliveries?per_page=100 with hardened RFC 8288 Link validation.
  ALL_DELIVERIES_FILE="$WORK_DIR/deliveries.jsonl"
  SEEN_URLS_FILE="$WORK_DIR/seen-urls.txt"
  : > "$ALL_DELIVERIES_FILE"
  : > "$SEEN_URLS_FILE"

  next_url="${GITHUB_API_BASE}/app/hook/deliveries?per_page=100"
  page=0
  PAGINATION_CAP_REACHED=0

  while [[ -n "$next_url" ]]; do
    page=$((page + 1))
    if [[ "$page" -gt "$MAX_DELIVERY_PAGES" ]]; then
      PAGINATION_CAP_REACHED=1
      break
    fi
    if grep -Fxq -- "$next_url" "$SEEN_URLS_FILE"; then
      echo "ERROR: pagination cycle detected in /app/hook/deliveries" >&2
      exit 1
    fi
    printf '%s\n' "$next_url" >> "$SEEN_URLS_FILE"

    customer_gh_api "GET" "$next_url" "deliv-page.json" "deliv-page.hdr" "$PEM_FILE" "" 1 0
    if [[ "$CUST_CURL_RC" -ne 0 ]]; then
      echo "ERROR: GET /app/hook/deliveries curl failed (rc=${CUST_CURL_RC})" >&2
      exit 1
    fi
    if [[ "$CUST_HTTP_CODE" == "401" ]]; then
      echo "ERROR: GET /app/hook/deliveries aborted on HTTP 401; verify customer App private key" >&2
      printf 'redelivery_status=auth_aborted\n'
      exit 1
    fi
    if [[ "$CUST_HTTP_CODE" == "429" ]] || { [[ "$CUST_HTTP_CODE" == "403" ]] && grep -qiE '^(retry-after:|x-ratelimit-remaining:[[:space:]]*0\b)' "$WORK_DIR/deliv-page.hdr" 2>/dev/null; }; then
      echo "ERROR: GET /app/hook/deliveries hit GitHub rate limit (HTTP ${CUST_HTTP_CODE}); retry after reset" >&2
      printf 'redelivery_status=rate_limited\n'
      exit 1
    fi
    if [[ "$CUST_HTTP_CODE" != "200" ]]; then
      echo "ERROR: GET /app/hook/deliveries returned HTTP ${CUST_HTTP_CODE:-unknown}" >&2
      exit 1
    fi

    page_res="$(python3 -I - "$WORK_DIR/deliv-page.json" "$WORK_DIR/deliv-page.hdr" \
      "$GITHUB_API_BASE" "$REDELIVER_SINCE" "$ALL_DELIVERIES_FILE" <<'PY'
import datetime, json, re, sys, urllib.parse

body_path, hdr_path, api_base, since_str, out_jsonl = sys.argv[1:6]
ISO_RE = re.compile(r"\A(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d+))?Z\Z")

def parse_ts_key(val):
    if type(val) is not str:
        sys.stderr.write("ERROR: malformed delivered_at timestamp in /app/hook/deliveries\n")
        sys.exit(1)
    m = ISO_RE.match(val)
    if not m:
        sys.stderr.write("ERROR: malformed delivered_at timestamp in /app/hook/deliveries\n")
        sys.exit(1)
    whole_s, frac_s = m.group(1), (m.group(2) or "")
    try:
        dt = datetime.datetime.strptime(whole_s, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
    except ValueError:
        sys.stderr.write("ERROR: invalid calendar delivered_at timestamp\n")
        sys.exit(1)
    frac_ns = int((frac_s[:9]).ljust(9, "0")) if frac_s else 0
    return (int(dt.timestamp()), frac_ns)

since_key = parse_ts_key(since_str)
try:
    items = json.load(open(body_path, "r", encoding="utf-8"))
except (OSError, ValueError, json.JSONDecodeError):
    sys.stderr.write("ERROR: /app/hook/deliveries returned invalid JSON\n")
    sys.exit(1)
if type(items) is not list:
    sys.stderr.write("ERROR: /app/hook/deliveries response is not a list\n")
    sys.exit(1)

if len(items) == 0:
    print("STOP=empty")
    print("NEXT=")
    sys.exit(0)

max_key = None
with open(out_jsonl, "a", encoding="utf-8") as fh:
    for item in items:
        if type(item) is not dict:
            sys.stderr.write("ERROR: malformed delivery entry\n")
            sys.exit(1)
        did = item.get("id")
        if type(did) is not int or did <= 0:
            sys.stderr.write("ERROR: malformed delivery id\n")
            sys.exit(1)
        tk = parse_ts_key(item.get("delivered_at"))
        if max_key is None or tk > max_key:
            max_key = tk
        fh.write(json.dumps(item, separators=(",", ":")) + "\n")

if max_key < since_key:
    print("STOP=before_since")
    print("NEXT=")
    sys.exit(0)

base_parsed = urllib.parse.urlsplit(api_base)
expected_path = base_parsed.path.rstrip("/") + "/app/hook/deliveries"
link_values = []
for line in open(hdr_path, "r", encoding="utf-8", errors="replace"):
    stripped = line.rstrip("\r\n")
    if ":" not in stripped:
        continue
    k, v = stripped.split(":", 1)
    if k.strip().lower() == "link":
        link_values.append(v.strip())

def split_link_segments(header_val: str):
    segs, buf = [], []
    in_quotes = in_angle = escaped = False
    for ch in header_val:
        if escaped:
            buf.append(ch); escaped = False; continue
        if in_quotes:
            buf.append(ch)
            if ch == "\\": escaped = True
            elif ch == '"': in_quotes = False
            continue
        if in_angle:
            buf.append(ch)
            if ch == ">": in_angle = False
            continue
        if ch == '"': in_quotes = True; buf.append(ch)
        elif ch == "<": in_angle = True; buf.append(ch)
        elif ch == ",": segs.append("".join(buf)); buf = []
        else: buf.append(ch)
    if in_quotes or in_angle or escaped:
        sys.stderr.write("ERROR: malformed Link header syntax\n")
        sys.exit(1)
    segs.append("".join(buf))
    return segs

def split_params(params: str):
    parts, buf = [], []
    in_quotes = escaped = False
    for ch in params:
        if escaped:
            buf.append(ch); escaped = False; continue
        if in_quotes:
            buf.append(ch)
            if ch == "\\": escaped = True
            elif ch == '"': in_quotes = False
            continue
        if ch == '"': in_quotes = True; buf.append(ch)
        elif ch == ";": parts.append("".join(buf)); buf = []
        else: buf.append(ch)
    parts.append("".join(buf))
    return parts

def has_rel_next(params: str) -> bool:
    for part in split_params(params):
        p = part.strip()
        if not p or "=" not in p:
            continue
        k, v = p.split("=", 1)
        if k.strip().lower() != "rel":
            continue
        v = v.strip()
        # RFC 8288 §3.3: only the first rel parameter in a link segment is authoritative.
        if len(v) >= 2 and v[0] == '"' and v[-1] == '"':
            inner = v[1:-1]
            tokens = [t.lower() for t in inner.split()]
            return "next" in tokens
        return v.lower() == "next"
    return False

next_target = ""
for header_val in link_values:
    if not header_val:
        continue
    for seg in split_link_segments(header_val):
        m = re.match(r'^\s*<([^>\s]+)>\s*(?:;(.*))?$', seg)
        if not m:
            sys.stderr.write("ERROR: malformed Link header segment\n")
            sys.exit(1)
        raw_u, params = m.group(1), (m.group(2) or "")
        if not has_rel_next(params):
            continue
        if any(ord(c) < 0x20 or ord(c) == 0x7f for c in raw_u) or "\\" in raw_u:
            sys.stderr.write("ERROR: Link next URL contains forbidden bytes\n")
            sys.exit(1)
        try:
            p = urllib.parse.urlsplit(raw_u)
            p_port = p.port
            base_port = base_parsed.port
        except ValueError:
            sys.stderr.write("ERROR: Link next URL unparseable\n")
            sys.exit(1)
        if p.username is not None or p.password is not None or p.fragment:
            sys.stderr.write("ERROR: Link next URL contains userinfo or fragment\n")
            sys.exit(1)
        if (p.scheme, p.hostname, p_port) != (base_parsed.scheme, base_parsed.hostname, base_port):
            sys.stderr.write("ERROR: Link next URL origin mismatch\n")
            sys.exit(1)
        lower_path = p.path.lower()
        if "/./" in lower_path or "/../" in lower_path or lower_path.endswith("/.") or lower_path.endswith("/..") or "%2e" in lower_path:
            sys.stderr.write("ERROR: Link next URL contains dot-segments\n")
            sys.exit(1)
        if p.path != expected_path:
            sys.stderr.write("ERROR: Link next URL path mismatch\n")
            sys.exit(1)
        next_target = raw_u
        break
    if next_target:
        break

print("STOP=none" if next_target else "STOP=no_next")
print(f"NEXT={next_target}")
PY
)"
    customer_shred_file "$WORK_DIR/deliv-page.json"
    customer_shred_file "$WORK_DIR/deliv-page.hdr"
    stop_reason="$(printf '%s\n' "$page_res" | awk -F= '$1=="STOP"{print $2}')"
    next_url="$(printf '%s\n' "$page_res" | sed -n 's/^NEXT=//p')"
    if [[ "$stop_reason" != "none" ]]; then
      break
    fi
  done

  if [[ "$PAGINATION_CAP_REACHED" -eq 1 ]]; then
    echo "ERROR: reached MAX_DELIVERY_PAGES=${MAX_DELIVERY_PAGES} pagination cap; narrow --since/--until window" >&2
    printf 'redelivery_status=pagination_cap_reached\n'
    exit 1
  fi

  # Extract unique candidate installation IDs inside window (skipping already-succeeded GUIDs) and resolve live bindings BEFORE planning/posting.
  EVENTS_CSV="$(IFS=,; printf '%s' "${REDELIVER_EVENTS[*]+"${REDELIVER_EVENTS[*]}"}")"
  CANDIDATE_IIDS="$(python3 -I - "$ALL_DELIVERIES_FILE" "$REDELIVER_SINCE" "$REDELIVER_UNTIL_RESOLVED" "$REDELIVER_INCLUDE_2XX" "$INSTALLATION_ID" "$EVENTS_CSV" "$MANIFEST_EVENTS_CSV" <<'PY'
import datetime, json, re, sys
jsonl_path, since_s, until_s, inc2xx_f, filter_iid, events_csv, manifest_events_csv = sys.argv[1:8]
ALLOWED_EVENTS = set(manifest_events_csv.split(","))
ev_filter = set(events_csv.split(",")) if events_csv else ALLOWED_EVENTS
inc2xx = inc2xx_f == "1"
req_iid = int(filter_iid) if filter_iid else None
ISO_RE = re.compile(r"\A(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d+))?Z\Z")

def ts_key(v):
    m = ISO_RE.match(v)
    dt = datetime.datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
    frac_s = m.group(2) or ""
    return (int(dt.timestamp()), int((frac_s[:9]).ljust(9, "0")) if frac_s else 0)

since_k, until_k = ts_key(since_s), ts_key(until_s)
rows = [json.loads(line) for line in open(jsonl_path, "r", encoding="utf-8") if line.strip()]

max_2xx_key = {}
if not inc2xx:
    for d in rows:
        tk = ts_key(d["delivered_at"])
        if tk < since_k:
            continue
        sc = d.get("status_code")
        if type(sc) is int and 200 <= sc <= 299:
            g = d.get("guid")
            if type(g) is str and g:
                k = (tk, d["id"])
                prev = max_2xx_key.get(g)
                if prev is None or k > prev:
                    max_2xx_key[g] = k

iids = set()
for d in rows:
    tk = ts_key(d["delivered_at"])
    if not (since_k <= tk <= until_k):
        continue
    ev = d.get("event")
    if ev not in ALLOWED_EVENTS or ev not in ev_filter:
        continue
    iid = d.get("installation_id")
    if type(iid) is not int or iid <= 0:
        continue
    if req_iid is not None and iid != req_iid:
        continue
    sc = d.get("status_code")
    is_2xx = type(sc) is int and 200 <= sc <= 299
    if not inc2xx and is_2xx:
        continue
    if not inc2xx:
        g = d.get("guid") if type(d.get("guid")) is str and d.get("guid") else f"id:{d['id']}"
        m2 = max_2xx_key.get(g)
        if m2 is not None and m2 > (tk, d["id"]):
            continue
    iids.add(iid)
for iid in sorted(iids):
    print(iid)
PY
)"

  while IFS= read -r cand_iid; do
    [[ -n "$cand_iid" ]] || continue
    check_live_installation_binding "$cand_iid"
    if [[ "$LIVE_INST_VERDICT" == "abort_auth" ]]; then
      echo "ERROR: installation binding lookup aborted on HTTP 401; verify customer App private key" >&2
      printf 'redelivery_status=auth_aborted\n'
      exit 1
    elif [[ "$LIVE_INST_VERDICT" == "abort_rate" ]]; then
      echo "ERROR: installation binding lookup hit GitHub rate limit; retry after reset" >&2
      printf 'redelivery_status=rate_limited\n'
      exit 1
    fi
  done <<< "$CANDIDATE_IIDS"

  # Persist bash associative INST_CACHE once to JSON for the planner.
  {
    for k in "${!INST_CACHE[@]}"; do
      printf '%s\t%s\n' "$k" "${INST_CACHE[$k]}"
    done
  } | python3 -I -c '
import json, os, sys
out = {}
for line in sys.stdin:
    line = line.rstrip("\n")
    if "\t" in line:
        k, v = line.split("\t", 1)
        out[k] = v
fd = os.open(sys.argv[1], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    json.dump(out, fh)
' "$INST_CACHE_FILE"

  # Build deterministic candidate plan + dry-run/skip audit records in Python.
  PLAN_FILE="$WORK_DIR/redeliver-plan.json"
  python3 -I - "$ALL_DELIVERIES_FILE" "$INST_CACHE_FILE" "$ACTIVE_BINDINGS_FILE" "$PLAN_FILE" \
    "$REDELIVER_SINCE" "$REDELIVER_UNTIL_RESOLVED" "$REDELIVER_INCLUDE_2XX" "$INSTALLATION_ID" \
    "$EVENTS_CSV" "$REDELIVER_MAX" "$MANIFEST_EVENTS_CSV" <<'PY'
import datetime, json, re, sys

(
    jsonl_path,
    inst_cache_path,
    active_path,
    plan_out_path,
    since_s,
    until_s,
    inc2xx_f,
    filter_iid,
    events_csv,
    max_redeliv_s,
    manifest_events_csv,
) = sys.argv[1:12]

ALLOWED_EVENTS = set(manifest_events_csv.split(","))
ev_filter = set(events_csv.split(",")) if events_csv else ALLOWED_EVENTS
inc2xx = inc2xx_f == "1"
req_iid = int(filter_iid) if filter_iid else None
max_redeliv = int(max_redeliv_s)
ISO_RE = re.compile(r"\A(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d+))?Z\Z")

def ts_key(v):
    m = ISO_RE.match(v)
    dt = datetime.datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
    frac_s = m.group(2) or ""
    return (int(dt.timestamp()), int((frac_s[:9]).ljust(9, "0")) if frac_s else 0)

def normalize_whole_utc(v):
    m = ISO_RE.match(v)
    return m.group(1) + "Z"

since_k, until_k = ts_key(since_s), ts_key(until_s)
inst_cache = json.load(open(inst_cache_path, "r", encoding="utf-8"))
active_meta = json.load(open(active_path, "r", encoding="utf-8"))

all_rows = []
for line in open(jsonl_path, "r", encoding="utf-8"):
    if line.strip():
        all_rows.append(json.loads(line))

# Track max (ts_key, id) of ANY 2xx at delivered_at >= --since (including after --until).
max_2xx_key = {}
for d in all_rows:
    tk = ts_key(d["delivered_at"])
    if tk < since_k:
        continue
    sc = d.get("status_code")
    if type(sc) is int and 200 <= sc <= 299:
        g = d.get("guid")
        if type(g) is str and g:
            key = (tk, d["id"])
            prev = max_2xx_key.get(g)
            if prev is None or key > prev:
                max_2xx_key[g] = key

counts = {
    "examined_count": 0,
    "eligible_count": 0,
    "skipped_unbound_count": 0,
    "skipped_unknown_count": 0,
    "skipped_event_count": 0,
    "skipped_installation_filter_count": 0,
    "skipped_status_count": 0,
    "skipped_already_succeeded_count": 0,
    "deduped_guid_count": 0,
}

non_eligible_records = []
# Group eligible-so-far rows by guid for dedup (keep newest (ts_key, id)).
by_guid = {}

for d in all_rows:
    tk = ts_key(d["delivered_at"])
    if not (since_k <= tk <= until_k):
        continue
    counts["examined_count"] += 1

    ev = d.get("event")
    if ev not in ALLOWED_EVENTS or ev not in ev_filter:
        counts["skipped_event_count"] += 1
        non_eligible_records.append({"delivery": d, "decision": "skipped_event", "binding_scope": None})
        continue

    iid = d.get("installation_id")
    if req_iid is not None:
        if type(iid) is not int or iid != req_iid:
            counts["skipped_installation_filter_count"] += 1
            non_eligible_records.append({"delivery": d, "decision": "skipped_installation_filter", "binding_scope": None})
            continue

    sc = d.get("status_code")
    is_2xx = type(sc) is int and 200 <= sc <= 299
    if not inc2xx and is_2xx:
        counts["skipped_status_count"] += 1
        non_eligible_records.append({"delivery": d, "decision": "skipped_status", "binding_scope": None})
        continue

    g = d.get("guid") if type(d.get("guid")) is str and d.get("guid") else f"id:{d['id']}"
    if not inc2xx:
        m2 = max_2xx_key.get(g)
        if m2 is not None and m2 > (tk, d["id"]):
            counts["skipped_already_succeeded_count"] += 1
            non_eligible_records.append({"delivery": d, "decision": "skipped_already_succeeded", "binding_scope": None})
            continue

    if type(iid) is not int or iid <= 0:
        counts["skipped_unbound_count"] += 1
        non_eligible_records.append({"delivery": d, "decision": "skipped_unbound", "binding_scope": None})
        continue

    verdict = inst_cache.get(str(iid), "unknown")
    if verdict == "unbound":
        counts["skipped_unbound_count"] += 1
        non_eligible_records.append({"delivery": d, "decision": "skipped_unbound", "binding_scope": None})
        continue
    if not verdict.startswith("bound:"):
        counts["skipped_unknown_count"] += 1
        non_eligible_records.append({"delivery": d, "decision": "skipped_unknown_lookup", "binding_scope": None})
        continue

    scope = verdict.split(":", 1)[1]
    by_guid.setdefault(g, []).append((d, scope))

eligible_items = []
for g, group in by_guid.items():
    group.sort(key=lambda pair: (ts_key(pair[0]["delivered_at"]), pair[0]["id"]))
    winner, w_scope = group[-1]
    for loser, _ in group[:-1]:
        counts["deduped_guid_count"] += 1
        non_eligible_records.append({"delivery": loser, "decision": "deduped_guid", "binding_scope": None})
    eligible_items.append({"delivery": winner, "binding_scope": w_scope})

# Oldest-first causal ordering.
eligible_items.sort(key=lambda item: (ts_key(item["delivery"]["delivered_at"]), item["delivery"]["id"]))
counts["eligible_count"] = len(eligible_items)

cap_truncated = len(eligible_items) > max_redeliv
queued = eligible_items[:max_redeliv]
overflow = eligible_items[max_redeliv:]
last_queued_at = normalize_whole_utc(queued[-1]["delivery"]["delivered_at"]) if (cap_truncated and queued) else "none"

plan = {
    "counts": counts,
    "queued": queued,
    "overflow": overflow,
    "non_eligible": non_eligible_records,
    "cap_truncated": cap_truncated,
    "remaining_eligible": len(overflow),
    "last_queued_delivered_at": last_queued_at,
    "gate_a_config_degraded": bool(active_meta.get("gate_a_config_degraded", False)),
    "dpa_revoked_excluded": int(active_meta.get("dpa_revoked_excluded", 0)),
}
json.dump(plan, open(plan_out_path, "w", encoding="utf-8"))
PY

  # Execute dry-run or --apply POST attempts and record results.
  RESULTS_FILE="$WORK_DIR/apply-results.jsonl"
  : > "$RESULTS_FILE"
  APPLY_STATUS="dry_run_ok"
  REDELIVERED_COUNT=0
  FAILED_COUNT=0
  NOT_ATTEMPTED_COUNT=0

  if [[ "$APPLY_ACTION" -eq 1 ]]; then
    APPLY_STATUS="ok"
    QUEUED_IDS_FILE="$WORK_DIR/queued-ids.txt"
    python3 -I - "$PLAN_FILE" "$QUEUED_IDS_FILE" <<'PY'
import json, sys
plan = json.load(open(sys.argv[1], "r", encoding="utf-8"))
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    for idx, item in enumerate(plan["queued"]):
        fh.write(f"{idx} {item['delivery']['id']}\n")
PY
    STOP_BATCH=0
    while read -r q_idx q_did; do
      [[ -n "${q_did:-}" ]] || continue
      if [[ "$STOP_BATCH" -eq 1 ]]; then
        NOT_ATTEMPTED_COUNT=$((NOT_ATTEMPTED_COUNT + 1))
        printf '{"idx":%s,"decision":"not_attempted","http_status":null}\n' "$q_idx" >> "$RESULTS_FILE"
        continue
      fi
      customer_gh_api "POST" "${GITHUB_API_BASE}/app/hook/deliveries/${q_did}/attempts" "/dev/null" "post.hdr" "$PEM_FILE" "" 1 0
      if [[ "$CUST_CURL_RC" -ne 0 ]]; then
        FAILED_COUNT=$((FAILED_COUNT + 1))
        [[ "$APPLY_STATUS" == "ok" ]] && APPLY_STATUS="partial_failure"
        printf '{"idx":%s,"decision":"failed","http_status":null}\n' "$q_idx" >> "$RESULTS_FILE"
      elif [[ "$CUST_HTTP_CODE" == "202" ]]; then
        REDELIVERED_COUNT=$((REDELIVERED_COUNT + 1))
        printf '{"idx":%s,"decision":"redelivered","http_status":202}\n' "$q_idx" >> "$RESULTS_FILE"
      elif [[ "$CUST_HTTP_CODE" == "401" ]]; then
        FAILED_COUNT=$((FAILED_COUNT + 1))
        APPLY_STATUS="auth_aborted"
        STOP_BATCH=1
        echo "ERROR: POST /app/hook/deliveries/<id>/attempts aborted batch on HTTP 401; verify customer App private key and resume from last_queued_delivered_at" >&2
        printf '{"idx":%s,"decision":"failed","http_status":401}\n' "$q_idx" >> "$RESULTS_FILE"
      elif [[ "$CUST_HTTP_CODE" == "429" ]] || { [[ "$CUST_HTTP_CODE" == "403" ]] && grep -qiE '^(retry-after:|x-ratelimit-remaining:[[:space:]]*0\b)' "$WORK_DIR/post.hdr" 2>/dev/null; }; then
        FAILED_COUNT=$((FAILED_COUNT + 1))
        APPLY_STATUS="rate_limited"
        STOP_BATCH=1
        echo "ERROR: POST /app/hook/deliveries/<id>/attempts hit GitHub rate limit (HTTP ${CUST_HTTP_CODE}); wait for reset and resume from last_queued_delivered_at" >&2
        printf '{"idx":%s,"decision":"rate_limited","http_status":%s}\n' "$q_idx" "$CUST_HTTP_CODE" >> "$RESULTS_FILE"
      else
        FAILED_COUNT=$((FAILED_COUNT + 1))
        [[ "$APPLY_STATUS" == "ok" ]] && APPLY_STATUS="partial_failure"
        json_http="null"
        if [[ "$CUST_HTTP_CODE" =~ ^[1-5][0-9][0-9]$ ]]; then
          json_http="$CUST_HTTP_CODE"
        fi
        printf '{"idx":%s,"decision":"failed","http_status":%s}\n' "$q_idx" "$json_http" >> "$RESULTS_FILE"
      fi
      customer_shred_file "$WORK_DIR/post.hdr"
    done < "$QUEUED_IDS_FILE"
  fi

  # Write optional closed-schema 0600 O_EXCL O_NOFOLLOW --audit-log & print strictly neutral summary.
  FINAL_RC=0
  python3 -I - "$PLAN_FILE" "$RESULTS_FILE" "$APPLY_ACTION" "$APPLY_STATUS" \
    "$REDELIVERED_COUNT" "$FAILED_COUNT" "$NOT_ATTEMPTED_COUNT" \
    "$REDELIVER_SINCE" "$REDELIVER_UNTIL_RESOLVED" "$RETENTION_WARN" "$REDELIVER_AUDIT_LOG" \
    "$REPO_ROOT" "$GIT_COMMON_DIR" <<'PY' || FINAL_RC=$?
import datetime, json, os, re, sys, uuid
from pathlib import Path

(
    plan_path,
    results_path,
    apply_flag,
    apply_status,
    redeliv_cnt_s,
    failed_cnt_s,
    not_att_cnt_s,
    window_since,
    window_until,
    retention_warn,
    audit_log_path,
    repo_root_str,
    git_common_str,
) = sys.argv[1:14]

apply_mode = apply_flag == "1"
plan = json.load(open(plan_path, "r", encoding="utf-8"))
results_by_idx = {}
for line in open(results_path, "r", encoding="utf-8"):
    if line.strip():
        r = json.loads(line)
        results_by_idx[r["idx"]] = r

final_status = apply_status
if apply_mode and final_status == "ok" and plan["cap_truncated"]:
    final_status = "cap_truncated"

ISO_WHOLE_RE = re.compile(r"\A(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.\d+)?Z\Z")
def normalize_whole_utc(v):
    m = ISO_WHOLE_RE.match(v)
    return (m.group(1) + "Z") if m else "none"

# Compute safe resume watermark: in --apply mode with truncation or partial/aborted execution,
# advance ONLY through the contiguous prefix of actually redelivered items so resuming never skips failures.
if apply_mode:
    if final_status == "ok":
        last_queued_at = "none"
    else:
        last_ok_at = "none"
        for idx, item in enumerate(plan["queued"]):
            res = results_by_idx.get(idx)
            if res and res.get("decision") == "redelivered":
                last_ok_at = normalize_whole_utc(item["delivery"]["delivered_at"])
            else:
                break
        last_queued_at = last_ok_at
else:
    last_queued_at = plan["last_queued_delivered_at"]

def clean_token(val, max_len=128):
    if val is None:
        return None
    s = str(val)
    s = re.sub(r"[\x00-\x1f\x7f-\x9f\u2028\u2029]", "", s)
    s = s.encode("ascii", "ignore").decode("ascii")
    return s[:max_len]

audit_written = False
audit_write_failed = False
if audit_log_path:
    run_id = str(uuid.uuid4())
    recorded_at = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).strftime("%Y-%m-%dT%H:%M:%SZ")
    mode_str = "apply" if apply_mode else "dry_run"

    dir_fd = None
    try:
        unresolved = Path(os.path.abspath(audit_log_path))
        parent_real = Path(os.path.realpath(str(unresolved.parent)))
        resolved_target = parent_real / unresolved.name
        forbidden_roots = [Path(repo_root_str).resolve()]
        if git_common_str:
            gp = Path(git_common_str).resolve()
            forbidden_roots.append(gp)
            forbidden_roots.append(gp.parent)
        for candidate in (unresolved, resolved_target):
            for root in forbidden_roots:
                if candidate == root or root in candidate.parents:
                    raise OSError("audit-log parent moved inside repository or worktree")
            for anc in candidate.parents:
                if os.path.lexists(str(anc / ".git")):
                    raise OSError("audit-log parent moved inside a git directory")

        dir_flags = os.O_RDONLY | getattr(os, "O_DIRECTORY", 0)
        dir_fd = os.open(str(parent_real), dir_flags)
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
        fd = os.open(unresolved.name, flags, 0o600, dir_fd=dir_fd)
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            def emit_row(d, decision, http_status, scope):
                rec = {
                    "schema_version": 1,
                    "run_id": run_id,
                    "recorded_at": recorded_at,
                    "mode": mode_str,
                    "window_since": window_since,
                    "window_until": window_until,
                    "delivery_id": d["id"],
                    "delivery_guid": clean_token(d.get("guid"), 128),
                    "delivered_at": clean_token(d.get("delivered_at"), 64),
                    "event": clean_token(d.get("event"), 64),
                    "action": clean_token(d.get("action"), 64),
                    "original_status_code": d.get("status_code") if type(d.get("status_code")) is int else None,
                    "redelivery": bool(d.get("redelivery", False)),
                    "decision": decision,
                    "redelivery_http_status": http_status,
                    "binding_scope": clean_token(scope, 64) if scope is not None else None,
                }
                fh.write(json.dumps(rec, ensure_ascii=True, separators=(",", ":")) + "\n")

            for item in plan["non_eligible"]:
                emit_row(item["delivery"], item["decision"], None, None)
            for idx, item in enumerate(plan["queued"]):
                if apply_mode:
                    res = results_by_idx.get(idx, {"decision": "not_attempted", "http_status": None})
                    emit_row(item["delivery"], res["decision"], res["http_status"], item["binding_scope"])
                else:
                    emit_row(item["delivery"], "would_redeliver", None, item["binding_scope"])
            for item in plan["overflow"]:
                emit_row(item["delivery"], "cap_truncated", None, item["binding_scope"])

            summary = {
                "schema_version": 1,
                "record_type": "summary",
                "run_id": run_id,
                "recorded_at": recorded_at,
                "mode": mode_str,
                "redelivery_status": final_status,
                "window_since": window_since,
                "window_until": window_until,
                "examined_count": plan["counts"]["examined_count"],
                "eligible_count": plan["counts"]["eligible_count"],
                "redelivered_count": int(redeliv_cnt_s),
                "failed_count": int(failed_cnt_s),
                "not_attempted_count": int(not_att_cnt_s),
                "cap_truncated": plan["cap_truncated"],
                "remaining_eligible": plan["remaining_eligible"],
                "last_queued_delivered_at": last_queued_at,
            }
            fh.write(json.dumps(summary, ensure_ascii=True, separators=(",", ":")) + "\n")
            fh.flush()
        audit_written = True
    except OSError:
        audit_write_failed = True
        sys.stderr.write("ERROR: failed writing --audit-log file safely; summary tokens still emitted below\n")
    finally:
        if dir_fd is not None:
            os.close(dir_fd)

c = plan["counts"]
if retention_warn != "none":
    print(f"retention_warning={retention_warn}")
print(f"redelivery_status={final_status}")
print(f"mode={'apply' if apply_mode else 'dry_run'}")
print(f"window_since={window_since}")
print(f"window_until={window_until}")
print(f"examined_count={c['examined_count']}")
print(f"eligible_count={c['eligible_count']}")
print(f"redelivered_count={int(redeliv_cnt_s)}")
print(f"skipped_unbound_count={c['skipped_unbound_count']}")
print(f"skipped_unknown_count={c['skipped_unknown_count']}")
print(f"skipped_event_count={c['skipped_event_count']}")
print(f"skipped_installation_filter_count={c['skipped_installation_filter_count']}")
print(f"skipped_status_count={c['skipped_status_count']}")
print(f"skipped_already_succeeded_count={c['skipped_already_succeeded_count']}")
print(f"deduped_guid_count={c['deduped_guid_count']}")
print(f"failed_count={int(failed_cnt_s)}")
print(f"not_attempted_count={int(not_att_cnt_s)}")
print(f"cap_truncated={'true' if plan['cap_truncated'] else 'false'}")
print(f"remaining_eligible={plan['remaining_eligible']}")
print(f"last_queued_delivered_at={last_queued_at}")
print(f"gate_a_config_degraded={'true' if plan['gate_a_config_degraded'] else 'false'}")
print(f"dpa_revoked_excluded={plan['dpa_revoked_excluded']}")
print(f"audit_log_written={'true' if audit_written else 'false'}")

if audit_write_failed or (apply_mode and final_status != "ok"):
    sys.exit(1)
PY

  customer_shred_file "$PEM_FILE"
  exit "$FINAL_RC"
fi

# ---------------------------------------------------------------------------
# Stage 2: preflight -> convert ?code -> 0600 tmpfs PEM -> store PEM ->
# webhook align (bc_curl) -> verify GET /app (bc_curl) -> store ID -> shred.
# ---------------------------------------------------------------------------
if [[ -z "$CONVERSION_CODE" || "$CONVERSION_CODE" =~ [^A-Za-z0-9_-] ]]; then
  echo "ERROR: --code must be a non-empty alphanumeric conversion code ([A-Za-z0-9_-]+)" >&2
  exit 2
fi

if [[ "$APPLY_DOPPLER" -ne 1 && "$ALLOW_EPHEMERAL" -ne 1 ]]; then
  echo "ERROR: Stage 2 consumes GitHub's single-use ?code permanently; pass --apply-doppler (or --allow-ephemeral-conversion for test/dry-run)" >&2
  exit 2
fi

preflight_customer_stage
setup_customer_work_dir

# Preflight Doppler webhook secret (streamed to 0600 tmpfs file, never env var) and Tier-B project access BEFORE burning ?code.
read_customer_webhook_secret
write_customer_hook_payload
customer_shred_file "$SECRET_FILE"

if [[ "$APPLY_DOPPLER" -eq 1 ]]; then
  if ! doppler secrets --project soleur-github-app --config prd --only-names >/dev/null 2>&1; then
    echo "ERROR: cannot access Tier-B Doppler project soleur-github-app/prd — authenticate Doppler before burning ?code" >&2
    exit 1
  fi
fi

RESP_FILE="$WORK_DIR/conversion.json"
APP_FILE="$WORK_DIR/app.json"

# 1. Exchange single-use conversion code (unauthenticated POST)
CONV_PROTO_ARGS=()
if [[ "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
  CONV_PROTO_ARGS=(--proto '=https')
fi
env -u SSLKEYLOGFILE -u CURL_CA_BUNDLE -u SSL_CERT_FILE -u SSL_CERT_DIR -u CURL_HOME \
  -u OPENSSL_CONF -u OPENSSL_MODULES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH -u HOSTALIASES -u LOCALDOMAIN -u RES_OPTIONS \
  curl --disable --noproxy '*' --globoff "${CONV_PROTO_ARGS[@]}" -fsS \
  --connect-timeout 10 --max-time 30 --max-redirs 0 -X POST \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  -H "User-Agent: soleur-bootstrap-customer-app/1.0" \
  "${GITHUB_API_BASE}/app-manifests/${CONVERSION_CODE}/conversions" \
  -o "$RESP_FILE"

# 2. Extract non-sensitive metadata and PEM strictly to 0600 tmpfs; immediately shred raw conversion JSON
META_ENV="$(python3 -I - "$RESP_FILE" "$PEM_FILE" <<'PY'
import hashlib, json, os, sys
resp_path, pem_path = sys.argv[1], sys.argv[2]
data = json.load(open(resp_path, "r", encoding="utf-8"))
app_id = str(data.get("id") or "")
slug = str(data.get("slug") or "")
client_id = str(data.get("client_id") or "")
pem = data.get("pem") or ""
if not app_id.isdigit() or not slug or "BEGIN " not in pem or "PRIVATE KEY" not in pem:
    sys.stderr.write("ERROR: conversion response missing valid id, slug, or PEM\n")
    sys.exit(1)
fd = os.open(pem_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    fh.write(pem)
fp = hashlib.sha256(pem.encode("utf-8")).hexdigest()[:16]
print(f"APP_ID={app_id}")
print(f"APP_SLUG={slug}")
print(f"APP_CLIENT_ID={client_id}")
print(f"PEM_BYTES={len(pem.encode('utf-8'))}")
print(f"PEM_SHA256_16={fp}")
PY
)"
customer_shred_file "$RESP_FILE"

APP_ID="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_ID"{print $2}')"
APP_SLUG="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_SLUG"{print $2}')"
APP_CLIENT_ID="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_CLIENT_ID"{print $2}')"
PEM_BYTES="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="PEM_BYTES"{print $2}')"
PEM_SHA256_16="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="PEM_SHA256_16"{print $2}')"

echo "Converted Customer GitHub App: id=${APP_ID} slug=${APP_SLUG} client_id=${APP_CLIENT_ID} pem_bytes=${PEM_BYTES} pem_sha256_16=${PEM_SHA256_16}"

# 3. Persist CUSTOMER_GITHUB_APP_PRIVATE_KEY to Tier-B soleur-github-app/prd FIRST.
if [[ "$APPLY_DOPPLER" -eq 1 ]]; then
  doppler secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd --silent --no-interactive < "$PEM_FILE" >/dev/null
  echo "Stored CUSTOMER_GITHUB_APP_PRIVATE_KEY in soleur-github-app/prd."
fi

# 4. Align webhook secret via bc_curl PATCH /app/hook/config with bounded 401-only retry.
customer_gh_api "PATCH" "${GITHUB_API_BASE}/app/hook/config" "/dev/null" "/dev/null" "$PEM_FILE" "$HOOK_FILE" 1 0
if [[ "$CUST_CURL_RC" -ne 0 || ! "$CUST_HTTP_CODE" =~ ^2[0-9][0-9]$ ]]; then
  echo "ERROR: PATCH /app/hook/config failed (curl rc=${CUST_CURL_RC}, HTTP ${CUST_HTTP_CODE:-unknown}; PEM already safely stored in soleur-github-app/prd if --apply-doppler was set)" >&2
  exit 1
fi
customer_shred_file "$HOOK_FILE"
echo "Aligned GitHub App webhook secret with Terraform CUSTOMER_GITHUB_APP_WEBHOOK_SECRET."

# 5. Verify live GET /app permissions AND events match committed customer manifest exactly (with bounded 401 retry)
customer_gh_api "GET" "${GITHUB_API_BASE}/app" "app.json" "app.hdr" "$PEM_FILE" "" 1 0
if [[ "$CUST_CURL_RC" -ne 0 || "$CUST_HTTP_CODE" != "200" ]]; then
  echo "ERROR: GET /app verification failed (curl rc=${CUST_CURL_RC}, HTTP ${CUST_HTTP_CODE:-unknown})" >&2
  exit 1
fi

python3 -I - "$MANIFEST_TEMPLATE" "$APP_FILE" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], "r", encoding="utf-8"))
live = json.load(open(sys.argv[2], "r", encoding="utf-8"))
want_perms = manifest["default_permissions"]
got_perms = live.get("permissions") or {}
if got_perms != want_perms:
    sys.stderr.write(f"ERROR: live /app permissions {got_perms!r} != manifest {want_perms!r}\n")
    sys.exit(1)
want_events = sorted(manifest.get("default_events") or [])
got_events = sorted(live.get("events") or [])
if got_events != want_events:
    sys.stderr.write(f"ERROR: live /app events {got_events!r} != manifest {want_events!r}\n")
    sys.exit(1)
print("Verified live GET /app permissions and events match github-app-customer-manifest.json.")
PY

# 6. Write non-secret CUSTOMER_GITHUB_APP_ID to soleur/prd LAST (enables host overlay & drift guard).
if [[ "$APPLY_DOPPLER" -eq 1 ]]; then
  doppler secrets set "CUSTOMER_GITHUB_APP_ID=${APP_ID}" --project soleur --config prd --silent --no-interactive >/dev/null
  echo "Stored CUSTOMER_GITHUB_APP_ID in soleur/prd (ensure apply-deploy-pipeline-fix.yml is green before next deploy)."
else
  echo "Ephemeral conversion mode (--allow-ephemeral-conversion): skipped Doppler writes."
fi

echo "Bootstrap Stage 2 complete (tmpfs PEM shredded on exit)."
