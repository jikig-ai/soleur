#!/usr/bin/env bash
# ADR-350 (Wave 3B PR 1) — Staged manifest-conversion bootstrap for the least-privilege
# Customer GitHub App (CUSTOMER_GITHUB_APP_*).
#
# Preserves the #4115 drift-guard detection invariant (zero online Doppler write callback
# in the web app) and ADR-241 D10 Tier-B key custody (CUSTOMER_GITHUB_APP_PRIVATE_KEY is
# written ONLY to soleur-github-app/prd; non-secret CUSTOMER_GITHUB_APP_ID goes to soleur/prd).
#
# Usage:
#   Stage 1 (render org manifest submission form for the 1-click GitHub App creation):
#     bash scripts/bootstrap-customer-github-app.sh --stage 1 [--org jikig-ai] [--domain app.soleur.ai] [--out /tmp/create-customer-app.html]
#
#   Stage 2 (preflight -> convert ?code -> 0600 tmpfs PEM -> store PEM in soleur-github-app/prd ->
#            align webhook secret -> verify GET /app permissions+events -> store App ID last -> shred tmpfs):
#     bash scripts/bootstrap-customer-github-app.sh --stage 2 --code <GITHUB_CONVERSION_CODE> [--domain app.soleur.ai] --apply-doppler
#
#   Webhook alignment (read-only Doppler -> customer JWT -> PATCH /app/hook/config -> shred tmpfs):
#     bash scripts/bootstrap-customer-github-app.sh --stage webhook-align [--domain app.soleur.ai]
#
#   Resolve an installation binding (read-only Doppler -> customer JWT -> GET installation -> three non-secret fields):
#     bash scripts/bootstrap-customer-github-app.sh --stage resolve-binding <installation_id>
#
#   Verify a Gate-A partner binding before activation (DPA register + whole-map Doppler JSON + optional live customer-JWT check):
#     bash scripts/bootstrap-customer-github-app.sh --stage verify-binding --record-id <RECORD_ID> (--installation-id <ID> | --pre-install) [--supersedes <OLD_RECORD_ID>] [--require-committed] [--register <path>] [--bindings <path>] [--bindings-json-file <path>]
set -euo pipefail

# Refuse shell trace modes that would print secret values to stderr (#7797).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
if [[ "${SHELLOPTS:-}" == *xtrace* ]]; then
  echo "ERROR: refusing to run with SHELLOPTS=xtrace" >&2
  exit 78
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
MANIFEST_TEMPLATE="$REPO_ROOT/apps/web-platform/infra/github-app-customer-manifest.json"
GITHUB_API_BASE="${BOOTSTRAP_GITHUB_API_BASE:-https://api.github.com}"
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
VERIFY_FLAG_USED=0
APPLY_DOPPLER=0
ALLOW_EPHEMERAL=0
ALLOW_DISK_TMP=0
POSITIONAL=()

usage() {
  cat <<'EOF'
Usage:
  bootstrap-customer-github-app.sh --stage 1 [--org jikig-ai] [--domain app.soleur.ai] [--out <path.html>]
  bootstrap-customer-github-app.sh --stage 2 --code <conversion-code> [--domain app.soleur.ai] --apply-doppler [--allow-disk-tmp]
  bootstrap-customer-github-app.sh --stage webhook-align [--domain app.soleur.ai]
  bootstrap-customer-github-app.sh --stage resolve-binding <installation_id>
  bootstrap-customer-github-app.sh --stage verify-binding --record-id <RECORD_ID> (--installation-id <ID> | --pre-install) [--supersedes <OLD_RECORD_ID>] [--require-committed] [--register <path>] [--bindings <path>] [--bindings-json-file <path>]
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

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) [[ $# -ge 2 ]] || { echo "ERROR: --stage requires a value" >&2; exit 2; }; STAGE="$2"; shift 2 ;;
    --org) [[ $# -ge 2 ]] || { echo "ERROR: --org requires a value" >&2; exit 2; }; APP_ORG="$2"; shift 2 ;;
    --domain) [[ $# -ge 2 ]] || { echo "ERROR: --domain requires a value" >&2; exit 2; }; APP_DOMAIN="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || { echo "ERROR: --out requires a value" >&2; exit 2; }; OUT_HTML="$2"; shift 2 ;;
    --code) [[ $# -ge 2 ]] || { echo "ERROR: --code requires a value" >&2; exit 2; }; CONVERSION_CODE="$2"; shift 2 ;;
    --record-id) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --record-id requires a non-empty value" >&2; exit 2; }; VERIFY_RECORD_ID="$2"; VERIFY_FLAG_USED=1; shift 2 ;;
    --supersedes) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --supersedes requires a non-empty value" >&2; exit 2; }; VERIFY_SUPERSEDES="$2"; VERIFY_FLAG_USED=1; shift 2 ;;
    --installation-id) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --installation-id requires a non-empty value" >&2; exit 2; }; INSTALLATION_ID="$2"; VERIFY_FLAG_USED=1; shift 2 ;;
    --pre-install) VERIFY_PRE_INSTALL=1; VERIFY_FLAG_USED=1; shift ;;
    --require-committed) VERIFY_REQUIRE_COMMITTED=1; VERIFY_FLAG_USED=1; shift ;;
    --register) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --register requires a non-empty value" >&2; exit 2; }; VERIFY_REGISTER="$2"; VERIFY_FLAG_USED=1; shift 2 ;;
    --bindings) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --bindings requires a non-empty value" >&2; exit 2; }; VERIFY_BINDINGS="$2"; VERIFY_FLAG_USED=1; shift 2 ;;
    --bindings-json-file) [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --bindings-json-file requires a non-empty value" >&2; exit 2; }; VERIFY_BINDINGS_JSON_FILE="$2"; VERIFY_FLAG_USED=1; shift 2 ;;
    --apply-doppler) APPLY_DOPPLER=1; shift ;;
    --allow-ephemeral-conversion) ALLOW_EPHEMERAL=1; shift ;;
    --allow-disk-tmp) ALLOW_DISK_TMP=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done

case "$STAGE" in
  1|2|webhook-align|resolve-binding|verify-binding) ;;
  *)
    echo "ERROR: --stage must be 1, 2, webhook-align, resolve-binding, or verify-binding" >&2
    usage >&2
    exit 2
    ;;
esac

if [[ "$STAGE" != "verify-binding" && "$VERIFY_FLAG_USED" -eq 1 ]]; then
  echo "ERROR: verify-binding flags are only valid with --stage verify-binding" >&2
  usage >&2
  exit 2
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
elif [[ ${#POSITIONAL[@]} -gt 0 ]]; then
  echo "ERROR: unknown argument: ${POSITIONAL[0]}" >&2
  usage >&2
  exit 2
fi

# Validate --domain for BOTH Stage 1 and Stage 2 so PATCH /app/hook/config never redirects to an untrusted host.
case "$APP_DOMAIN" in
  app.soleur.ai|app.dev.soleur.ai) ;;
  *) echo "ERROR: --domain must be app.soleur.ai or app.dev.soleur.ai (got: $APP_DOMAIN)" >&2; exit 2 ;;
esac

if [[ -z "$APP_ORG" || "$APP_ORG" =~ [^A-Za-z0-9-] ]]; then
  echo "ERROR: --org must be a valid GitHub organization slug (got: $APP_ORG)" >&2
  exit 2
fi

if [[ ! -f "$MANIFEST_TEMPLATE" ]]; then
  echo "ERROR: missing committed customer manifest: $MANIFEST_TEMPLATE" >&2
  exit 1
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
# Shared helpers for the read-only customer credential stages. These are
# intentionally separate from Stage 2's single-use conversion path.
# ---------------------------------------------------------------------------
preflight_customer_stage() {
  local bin
  for bin in curl openssl python3 doppler; do
    if ! command -v "$bin" >/dev/null 2>&1; then
      echo "ERROR: required command missing: $bin" >&2
      exit 1
    fi
  done
  if [[ "$GITHUB_API_BASE" != https://* && "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
    echo "ERROR: GITHUB_API_BASE must use https:// (got: $GITHUB_API_BASE)" >&2
    exit 2
  fi
}

customer_shred_file() {
  local f="$1"
  if [[ -f "$f" ]]; then
    if command -v shred >/dev/null 2>&1; then
      shred -u -z -n 1 "$f" 2>/dev/null || rm -f "$f"
    else
      rm -f "$f"
    fi
  fi
}

customer_cleanup() {
  if [[ -n "${WORK_DIR:-}" && -d "$WORK_DIR" ]]; then
    local f
    for f in "$WORK_DIR"/*; do
      customer_shred_file "$f"
    done
    rmdir "$WORK_DIR" 2>/dev/null || true
  fi
}

setup_customer_work_dir() {
  local tmp_base=""
  if [[ -n "${BOOTSTRAP_TMPFS_DIR:-}" ]]; then
    tmp_base="$BOOTSTRAP_TMPFS_DIR"
  elif [[ -d /dev/shm && -w /dev/shm ]]; then
    tmp_base="/dev/shm"
  elif [[ -n "${XDG_RUNTIME_DIR:-}" && -w "${XDG_RUNTIME_DIR}" ]]; then
    tmp_base="$XDG_RUNTIME_DIR"
  else
    echo "ERROR: no writable RAM tmpfs (/dev/shm or XDG_RUNTIME_DIR) for customer credentials" >&2
    exit 1
  fi

  umask 077
  WORK_DIR="$(mktemp -d "${tmp_base%/}/soleur-cust-ghapp.XXXXXX")"
  PEM_FILE="$WORK_DIR/customer-app.pem"
  HOOK_FILE="$WORK_DIR/hook-payload.json"
  CURL_CFG="$WORK_DIR/curl-auth.cfg"
  SECRET_FILE="$WORK_DIR/webhook-secret"
  INSTALL_FILE="$WORK_DIR/installation.json"
  BINDINGS_ENV_FILE="$WORK_DIR/bindings-env.json"
  VERIFY_META_FILE="$WORK_DIR/verify-meta.json"
  REGISTER_STATUSES_FILE="$WORK_DIR/register-statuses.txt"

  # Arm shredding immediately after mktemp and before the first Doppler read.
  trap customer_cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  chmod 700 "$WORK_DIR"
}

read_customer_pem() {
  if ! doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY \
    --project soleur-github-app --config prd --plain > "$PEM_FILE"; then
    echo "ERROR: cannot read CUSTOMER_GITHUB_APP_PRIVATE_KEY from soleur-github-app/prd" >&2
    exit 1
  fi
  if [[ ! -s "$PEM_FILE" ]]; then
    echo "ERROR: CUSTOMER_GITHUB_APP_PRIVATE_KEY is empty in soleur-github-app/prd" >&2
    exit 1
  fi
  chmod 600 "$PEM_FILE"
}

read_customer_app_id() {
  if ! APP_ID="$(doppler secrets get CUSTOMER_GITHUB_APP_ID --project soleur --config prd --plain)"; then
    echo "ERROR: cannot read CUSTOMER_GITHUB_APP_ID from soleur/prd" >&2
    exit 1
  fi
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

write_customer_curl_auth_cfg() {
  python3 -I - "$APP_ID" "$PEM_FILE" "$CURL_CFG" <<'PY'
import base64, json, os, subprocess, sys, time
app_id, pem_path, cfg_path = sys.argv[1], sys.argv[2], sys.argv[3]
def b64u(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode("ascii")
now = int(time.time())
hdr = b64u(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
pay = b64u(json.dumps({"iat": now - 60, "exp": now + 300, "iss": app_id}, separators=(",", ":")).encode())
signing_input = f"{hdr}.{pay}".encode("ascii")
try:
    sig = subprocess.check_output(
        ["openssl", "dgst", "-sha256", "-sign", pem_path],
        input=signing_input,
        stderr=subprocess.PIPE,
    )
except subprocess.CalledProcessError:
    sys.stderr.write("ERROR: openssl could not sign the customer App JWT\n")
    sys.exit(1)
jwt = f"{hdr}.{pay}.{b64u(sig)}"
fd = os.open(cfg_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    fh.write(f'header = "Authorization: Bearer {jwt}"\n')
PY
}

write_customer_hook_payload() {
  python3 -I - "$APP_DOMAIN" "$HOOK_FILE" "$SECRET_FILE" <<'PY'
import json, os, sys
domain, hook_path, secret_path = sys.argv[1], sys.argv[2], sys.argv[3]
with open(secret_path, "r", encoding="utf-8") as fh:
    secret = fh.read().rstrip("\r\n")
if not secret:
    sys.stderr.write("ERROR: CUSTOMER_GITHUB_APP_WEBHOOK_SECRET is empty\n")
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
    json.dump(payload, fh)
PY
}

# ---------------------------------------------------------------------------
# webhook-align: read-only Doppler -> 0600 tmpfs -> customer JWT -> bounded
# 401-only PATCH retry -> shred. No conversion and no Doppler writes.
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "webhook-align" ]]; then
  preflight_customer_stage
  setup_customer_work_dir
  read_customer_pem
  read_customer_app_id
  read_customer_webhook_secret
  write_customer_hook_payload
  customer_shred_file "$SECRET_FILE"

  attempt=1
  while :; do
    write_customer_curl_auth_cfg
    http_code=""
    curl_rc=0
    http_code="$(curl --disable --noproxy '*' -sS -X PATCH \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      -H "Content-Type: application/json" \
      -K "$CURL_CFG" \
      --data-binary "@${HOOK_FILE}" \
      --output /dev/null --write-out '%{http_code}' \
      "${GITHUB_API_BASE}/app/hook/config")" || curl_rc=$?

    if [[ "$curl_rc" -eq 0 && "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      break
    fi
    if [[ "$curl_rc" -eq 0 && "$http_code" == "401" ]]; then
      if [[ "$attempt" -ge 3 ]]; then
        echo "ERROR: PATCH /app/hook/config returned HTTP 401 after 3 attempts" >&2
        exit 1
      fi
      sleep $((attempt * RETRY_SLEEP))
      attempt=$((attempt + 1))
      continue
    fi
    if [[ "$curl_rc" -ne 0 ]]; then
      echo "ERROR: PATCH /app/hook/config curl failed with exit ${curl_rc} (HTTP ${http_code:-unknown}); not retrying" >&2
    else
      echo "ERROR: PATCH /app/hook/config returned HTTP ${http_code:-unknown}; not retrying" >&2
    fi
    exit 1
  done

  customer_shred_file "$HOOK_FILE"
  customer_shred_file "$CURL_CFG"
  customer_shred_file "$PEM_FILE"
  echo "Aligned customer GitHub App webhook for /api/webhooks/github-customer."
  exit 0
fi

fetch_customer_installation_json() {
  local installation_id="$1"
  local redact_stderr="${2:-0}"
  local http_code=""
  local curl_rc=0
  if [[ "$redact_stderr" == "1" ]]; then
    http_code="$(curl --disable --noproxy '*' --connect-timeout 10 --max-time 30 -sS -X GET \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      -K "$CURL_CFG" \
      --output "$INSTALL_FILE" --write-out '%{http_code}' \
      "${GITHUB_API_BASE}/app/installations/${installation_id}" 2>/dev/null)" || curl_rc=$?
    if [[ "$curl_rc" -ne 0 ]]; then
      echo "ERROR: GET /app/installations/<redacted> curl failed with exit ${curl_rc} (HTTP ${http_code:-unknown})" >&2
      return 1
    fi
    if [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      echo "ERROR: GET /app/installations/<redacted> returned HTTP ${http_code:-unknown}" >&2
      return 1
    fi
  else
    http_code="$(curl --disable --noproxy '*' --connect-timeout 10 --max-time 30 -sS -X GET \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      -K "$CURL_CFG" \
      --output "$INSTALL_FILE" --write-out '%{http_code}' \
      "${GITHUB_API_BASE}/app/installations/${installation_id}")" || curl_rc=$?
    if [[ "$curl_rc" -ne 0 ]]; then
      echo "ERROR: GET /app/installations/${installation_id} curl failed with exit ${curl_rc} (HTTP ${http_code:-unknown})" >&2
      return 1
    fi
    if [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      echo "ERROR: GET /app/installations/${installation_id} returned HTTP ${http_code:-unknown}" >&2
      return 1
    fi
  fi
  return 0
}

# ---------------------------------------------------------------------------
# resolve-binding: validate one installation id, read the customer credential
# pair, and print only account.id, account.type, and suspended_at.
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "resolve-binding" ]]; then
  preflight_customer_stage
  setup_customer_work_dir
  read_customer_pem
  read_customer_app_id
  write_customer_curl_auth_cfg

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
  customer_shred_file "$CURL_CFG"
  customer_shred_file "$PEM_FILE"
  exit 0
fi

# ---------------------------------------------------------------------------
# verify-binding: pre-activation Gate-A verifier (ADR-350, #14422).
# Checks customer-dpa-register.md parity, whole-map Doppler single-line JSON
# validity & collisions, and (unless --pre-install) live customer-JWT
# GET /app/installations/<id>. Emits strictly neutral status tokens only.
# ---------------------------------------------------------------------------
if [[ "$STAGE" == "verify-binding" ]]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: required command missing: python3" >&2
    exit 1
  fi
  if [[ -z "$VERIFY_BINDINGS_JSON_FILE" || "$VERIFY_PRE_INSTALL" -eq 0 ]]; then
    if ! command -v doppler >/dev/null 2>&1; then
      echo "ERROR: required command missing: doppler" >&2
      exit 1
    fi
  fi
  if [[ "$VERIFY_PRE_INSTALL" -eq 0 ]]; then
    for bin in curl openssl; do
      if ! command -v "$bin" >/dev/null 2>&1; then
        echo "ERROR: required command missing: $bin" >&2
        exit 1
      fi
    done
    if [[ "$GITHUB_API_BASE" != https://* && "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
      echo "ERROR: GITHUB_API_BASE must use https://" >&2
      exit 2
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
  python3 -I - "$BINDINGS_SOURCE" "$VERIFY_BINDINGS" "$VERIFY_RECORD_ID" "$VERIFY_PRE_INSTALL" "$INSTALLATION_ID" "$VERIFY_REQUIRE_COMMITTED" "$VERIFY_META_FILE" "$REGISTER_STATUSES_FILE" "$VERIFY_SUPERSEDES" "$REPO_ROOT" <<'PY' || validate_rc=$?
import json, os, re, stat, sys
from pathlib import Path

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
) = sys.argv[1:11]

REPO_ROOT = Path(repo_root_str).resolve()
pre_install = pre_install_flag == "1"
require_committed = require_committed_flag == "1"
MAX_CHARS = 65536
MAX_SAFE_INT = 9007199254740991
# Must match DOGFOOD_ACCOUNT_IDS in apps/web-platform/server/github/customer-bindings.ts.
DOGFOOD_ACCOUNT_IDS = {145963795}
FORBIDDEN_KEYS = {"__proto__", "constructor", "prototype"}
RECORD_ID_RE = re.compile(r"\A(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}\Z")
REVOKED_STATUSES = {"terminated-deletion-pending", "terminated-deleted"}


def fail(msg: str) -> None:
    sys.stderr.write(f"ERROR: {msg}\n")
    sys.exit(1)


def has_symlink_ancestor_under_repo(path: str) -> bool:
    abs_path = Path(os.path.abspath(path))
    try:
        rel = abs_path.relative_to(REPO_ROOT)
    except ValueError:
        return False
    if ".." in Path(path).parts:
        return True
    if Path(os.path.realpath(path)) != abs_path:
        return True
    cur = REPO_ROOT
    for part in rel.parts:
        cur = cur / part
        if cur.is_symlink():
            return True
    return False


def read_regular_bytes(path: str, label: str, max_bytes: int | None = None) -> bytes:
    if has_symlink_ancestor_under_repo(path):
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


try:
    raw_bytes = read_regular_bytes(bindings_source, "bindings source", MAX_CHARS + 1)
    if not raw_bytes:
        fail("CUSTOMER_GITHUB_APP_BINDINGS is empty")
    if len(raw_bytes) > MAX_CHARS:
        fail("CUSTOMER_GITHUB_APP_BINDINGS exceeds maximum permitted length")
    if b"\n" in raw_bytes or b"\r" in raw_bytes:
        fail("CUSTOMER_GITHUB_APP_BINDINGS must be compact single-line JSON with no newline or CR bytes")
    try:
        raw_text = raw_bytes.decode("utf-8")
    except UnicodeDecodeError:
        fail("CUSTOMER_GITHUB_APP_BINDINGS is not valid UTF-8")
    if "\ufeff" in raw_text:
        fail("CUSTOMER_GITHUB_APP_BINDINGS must not contain UTF-8 BOM")
    if len(raw_text) > MAX_CHARS:
        fail("CUSTOMER_GITHUB_APP_BINDINGS exceeds maximum permitted length")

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

    try:
        doppler_map = json.loads(
            raw_text,
            object_pairs_hook=strict_object_pairs,
            parse_constant=reject_constant,
        )
    except ValueError as exc:
        code = str(exc)
        if code == "forbidden_key":
            fail("CUSTOMER_GITHUB_APP_BINDINGS contains a forbidden JSON key")
        if code == "duplicate_json_key":
            fail("CUSTOMER_GITHUB_APP_BINDINGS contains duplicate JSON keys")
        fail("CUSTOMER_GITHUB_APP_BINDINGS is malformed JSON")

    if type(doppler_map) is not dict:
        fail("CUSTOMER_GITHUB_APP_BINDINGS root must be a JSON object")

    committed_raw = read_regular_bytes(committed_path, "committed bindings file")
    committed_ids = json.loads(committed_raw.decode("utf-8"))
    if type(committed_ids) is not list:
        fail("committed gate-a-binding-records.json must be a JSON array")

    register_statuses = {}
    statuses_raw = read_regular_bytes(register_statuses_path, "register statuses file").decode("utf-8")
    for line in statuses_raw.splitlines():
        if not line:
            continue
        rid, sep, st_val = line.partition("=")
        if not sep:
            fail("malformed register statuses output")
        register_statuses[rid] = st_val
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
            # Declared superseded record is allowed to overlap strictly with target_record_id
            # (account_id verified equal above) during zero-downtime DPA renewal.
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
PY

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
  write_customer_curl_auth_cfg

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
  customer_shred_file "$CURL_CFG"
  customer_shred_file "$PEM_FILE"
  exit "$live_rc"
fi

# ---------------------------------------------------------------------------
# Stage 2: preflight -> convert ?code -> 0600 tmpfs PEM -> store PEM -> webhook align -> verify -> store ID -> shred
# ---------------------------------------------------------------------------
if [[ -z "$CONVERSION_CODE" || "$CONVERSION_CODE" =~ [^A-Za-z0-9_-] ]]; then
  echo "ERROR: --code must be a non-empty alphanumeric conversion code ([A-Za-z0-9_-]+)" >&2
  exit 2
fi

if [[ "$GITHUB_API_BASE" != https://* && "${BOOTSTRAP_ALLOW_INSECURE_API_BASE:-0}" != "1" ]]; then
  echo "ERROR: GITHUB_API_BASE must use https:// (got: $GITHUB_API_BASE)" >&2
  exit 2
fi

# Refuse to burn a live single-use GitHub ?code without persisting the returned PEM.
if [[ "$APPLY_DOPPLER" -ne 1 && "$ALLOW_EPHEMERAL" -ne 1 ]]; then
  echo "ERROR: Stage 2 consumes GitHub's single-use ?code permanently; pass --apply-doppler (or --allow-ephemeral-conversion for test/dry-run)" >&2
  exit 2
fi

# Preflight tools BEFORE touching the single-use conversion code.
for bin in curl openssl python3 doppler; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "ERROR: required command missing: $bin" >&2
    exit 1
  fi
done

# Preflight Doppler webhook secret and Tier-B project access BEFORE burning ?code.
WEBHOOK_SECRET="$(doppler secrets get CUSTOMER_GITHUB_APP_WEBHOOK_SECRET --project soleur --config prd --plain)"
if [[ -z "$WEBHOOK_SECRET" ]]; then
  echo "ERROR: CUSTOMER_GITHUB_APP_WEBHOOK_SECRET is empty in soleur/prd — apply PR 1 Terraform first" >&2
  exit 1
fi
if [[ "$APPLY_DOPPLER" -eq 1 ]]; then
  if ! doppler secrets --project soleur-github-app --config prd --only-names >/dev/null 2>&1; then
    echo "ERROR: cannot access Tier-B Doppler project soleur-github-app/prd — authenticate Doppler before burning ?code" >&2
    exit 1
  fi
fi

# Choose RAM-backed tmpfs; fail closed rather than silently writing PEMs to disk unless explicitly opted in.
if [[ -n "${BOOTSTRAP_TMPFS_DIR:-}" ]]; then
  TMP_BASE="$BOOTSTRAP_TMPFS_DIR"
elif [[ -d /dev/shm && -w /dev/shm ]]; then
  TMP_BASE="/dev/shm"
elif [[ -n "${XDG_RUNTIME_DIR:-}" && -w "${XDG_RUNTIME_DIR}" ]]; then
  TMP_BASE="$XDG_RUNTIME_DIR"
elif [[ "$ALLOW_DISK_TMP" -eq 1 ]]; then
  TMP_BASE="${TMPDIR:-/tmp}"
else
  echo "ERROR: no writable RAM tmpfs (/dev/shm or XDG_RUNTIME_DIR); pass --allow-disk-tmp only on encrypted disk" >&2
  exit 1
fi

umask 077
WORK_DIR="$(mktemp -d "${TMP_BASE%/}/soleur-cust-ghapp.XXXXXX")"
chmod 700 "$WORK_DIR"
PEM_FILE="$WORK_DIR/customer-app.pem"
RESP_FILE="$WORK_DIR/conversion.json"
APP_FILE="$WORK_DIR/app.json"
HOOK_FILE="$WORK_DIR/hook-payload.json"
CURL_CFG="$WORK_DIR/curl-auth.cfg"

shred_file() {
  local f="$1"
  if [[ -f "$f" ]]; then
    if command -v shred >/dev/null 2>&1; then
      shred -u -z -n 1 "$f" 2>/dev/null || rm -f "$f"
    else
      rm -f "$f"
    fi
  fi
}

cleanup() {
  if [[ -d "$WORK_DIR" ]]; then
    local f
    for f in "$WORK_DIR"/*; do
      shred_file "$f"
    done
    rmdir "$WORK_DIR" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 1. Exchange single-use conversion code
curl --disable --noproxy '*' -fsS -X POST \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "${GITHUB_API_BASE}/app-manifests/${CONVERSION_CODE}/conversions" \
  -o "$RESP_FILE"

# 2. Extract non-sensitive metadata to stdout vars and PEM strictly to 0600 tmpfs; immediately shred raw conversion JSON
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
shred_file "$RESP_FILE"

APP_ID="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_ID"{print $2}')"
APP_SLUG="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_SLUG"{print $2}')"
APP_CLIENT_ID="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_CLIENT_ID"{print $2}')"
PEM_BYTES="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="PEM_BYTES"{print $2}')"
PEM_SHA256_16="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="PEM_SHA256_16"{print $2}')"

echo "Converted Customer GitHub App: id=${APP_ID} slug=${APP_SLUG} client_id=${APP_CLIENT_ID} pem_bytes=${PEM_BYTES} pem_sha256_16=${PEM_SHA256_16}"

# 3. Persist CUSTOMER_GITHUB_APP_PRIVATE_KEY to Tier-B soleur-github-app/prd FIRST (before any post-creation API call that could transiently 401).
# CUSTOMER_GITHUB_APP_ID is written LAST (Step 6) so ci-deploy.sh never enables customer overlay before PEM is safely stored.
if [[ "$APPLY_DOPPLER" -eq 1 ]]; then
  doppler secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd --silent --no-interactive < "$PEM_FILE" >/dev/null
  echo "Stored CUSTOMER_GITHUB_APP_PRIVATE_KEY in soleur-github-app/prd."
fi

# 4. Mint short-lived RS256 App JWT into 0600 curl config (Rule E: zero bearer token or webhook secret on argv)
write_curl_auth_cfg() {
  python3 -I - "$APP_ID" "$PEM_FILE" "$CURL_CFG" <<'PY'
import base64, json, os, subprocess, sys, time
app_id, pem_path, cfg_path = sys.argv[1], sys.argv[2], sys.argv[3]
def b64u(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode("ascii")
now = int(time.time())
hdr = b64u(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
pay = b64u(json.dumps({"iat": now - 60, "exp": now + 300, "iss": app_id}, separators=(",", ":")).encode())
signing_input = f"{hdr}.{pay}".encode("ascii")
sig = subprocess.check_output(
    ["openssl", "dgst", "-sha256", "-sign", pem_path],
    input=signing_input,
)
jwt = f"{hdr}.{pay}.{b64u(sig)}"
fd = os.open(cfg_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    fh.write(f'header = "Authorization: Bearer {jwt}"\n')
PY
}

# Build PATCH /app/hook/config payload via single-command env into 0600 tmpfs file (never argv)
WEBHOOK_SECRET="$WEBHOOK_SECRET" python3 -I - "$APP_DOMAIN" "$HOOK_FILE" <<'PY'
import json, os, sys
domain, hook_path = sys.argv[1], sys.argv[2]
payload = {
    "url": f"https://{domain}/api/webhooks/github-customer",
    "content_type": "json",
    "secret": os.environ["WEBHOOK_SECRET"],
    "insecure_ssl": "0",
}
fd = os.open(hook_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    json.dump(payload, fh)
PY
unset WEBHOOK_SECRET

# Retry PATCH /app/hook/config up to 3 times to absorb post-creation GitHub App JWT propagation lag.
attempt=1
while :; do
  write_curl_auth_cfg
  if curl --disable --noproxy '*' -fsS -X PATCH \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    -H "Content-Type: application/json" \
    -K "$CURL_CFG" \
    --data-binary "@${HOOK_FILE}" \
    "${GITHUB_API_BASE}/app/hook/config" >/dev/null; then
    break
  fi
  if [[ "$attempt" -ge 3 ]]; then
    echo "ERROR: PATCH /app/hook/config failed after 3 attempts (PEM already safely stored in soleur-github-app/prd if --apply-doppler was set)" >&2
    exit 1
  fi
  sleep $((attempt * RETRY_SLEEP))
  attempt=$((attempt + 1))
done
shred_file "$HOOK_FILE"
echo "Aligned GitHub App webhook secret with Terraform CUSTOMER_GITHUB_APP_WEBHOOK_SECRET."

# 5. Verify live GET /app permissions AND events match committed customer manifest exactly (with bounded retry)
attempt=1
while :; do
  write_curl_auth_cfg
  if curl --disable --noproxy '*' -fsS \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    -K "$CURL_CFG" \
    "${GITHUB_API_BASE}/app" \
    -o "$APP_FILE"; then
    break
  fi
  if [[ "$attempt" -ge 3 ]]; then
    echo "ERROR: GET /app verification failed after 3 attempts" >&2
    exit 1
  fi
  sleep $((attempt * RETRY_SLEEP))
  attempt=$((attempt + 1))
done
shred_file "$CURL_CFG"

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
