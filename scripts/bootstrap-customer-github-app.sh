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
set -euo pipefail

# Refuse shell trace modes that would print secret values to stderr (#7797).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
if [[ "${SHELLOPTS:-}" == *xtrace* ]]; then
  echo "ERROR: refusing to run with SHELLOPTS=xtrace" >&2
  exit 78
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MANIFEST_TEMPLATE="$REPO_ROOT/apps/web-platform/infra/github-app-customer-manifest.json"
GITHUB_API_BASE="${BOOTSTRAP_GITHUB_API_BASE:-https://api.github.com}"
RETRY_SLEEP="${BOOTSTRAP_RETRY_SLEEP:-2}"

STAGE=""
APP_ORG="jikig-ai"
APP_DOMAIN="app.soleur.ai"
OUT_HTML=""
CONVERSION_CODE=""
INSTALLATION_ID=""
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
EOF
}

is_positive_safe_integer() {
  local value="$1"
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ ${#value} -lt 16 ]] && return 0
  [[ ${#value} -gt 16 ]] && return 1
  [[ "$value" -gt 9007199054740991 ]] && return 1
  return 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) [[ $# -ge 2 ]] || { echo "ERROR: --stage requires a value" >&2; exit 2; }; STAGE="$2"; shift 2 ;;
    --org) [[ $# -ge 2 ]] || { echo "ERROR: --org requires a value" >&2; exit 2; }; APP_ORG="$2"; shift 2 ;;
    --domain) [[ $# -ge 2 ]] || { echo "ERROR: --domain requires a value" >&2; exit 2; }; APP_DOMAIN="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || { echo "ERROR: --out requires a value" >&2; exit 2; }; OUT_HTML="$2"; shift 2 ;;
    --code) [[ $# -ge 2 ]] || { echo "ERROR: --code requires a value" >&2; exit 2; }; CONVERSION_CODE="$2"; shift 2 ;;
    --apply-doppler) APPLY_DOPPLER=1; shift ;;
    --allow-ephemeral-conversion) ALLOW_EPHEMERAL=1; shift ;;
    --allow-disk-tmp) ALLOW_DISK_TMP=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done

case "$STAGE" in
  1|2|webhook-align|resolve-binding) ;;
  *)
    echo "ERROR: --stage must be 1, 2, webhook-align, or resolve-binding" >&2
    usage >&2
    exit 2
    ;;
esac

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

  http_code=""
  curl_rc=0
  http_code="$(curl --disable --noproxy '*' -sS -X GET \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    -K "$CURL_CFG" \
    --output "$INSTALL_FILE" --write-out '%{http_code}' \
    "${GITHUB_API_BASE}/app/installations/${INSTALLATION_ID}")" || curl_rc=$?
  if [[ "$curl_rc" -ne 0 ]]; then
    echo "ERROR: GET /app/installations/${INSTALLATION_ID} curl failed with exit ${curl_rc} (HTTP ${http_code:-unknown})" >&2
    exit 1
  fi
  if [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "ERROR: GET /app/installations/${INSTALLATION_ID} returned HTTP ${http_code:-unknown}" >&2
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
if type(account_id) is not int or not 1 <= account_id <= 9007199054740991:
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
