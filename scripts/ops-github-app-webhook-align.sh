#!/usr/bin/env bash
# Tier-B ops GitHub App (soleur-ai) webhook-secret alignment tool (#14427, ADR-350).
#
# Reads GITHUB_APP_ID and GITHUB_APP_WEBHOOK_SECRET from Doppler soleur/prd and
# GITHUB_APP_PRIVATE_KEY from Tier-B Doppler soleur-github-app/prd, verifies
# GET /app identity (slug=soleur-ai, id=GITHUB_APP_ID), and idempotently aligns
# PATCH /app/hook/config -> https://<domain>/api/webhooks/github using ADR-280
# bc_curl stdin transport and shredded 0600 RAM tmpfs. Strictly ops-only.
#
# Usage:
#   bash scripts/ops-github-app-webhook-align.sh [--domain app.soleur.ai|app.dev.soleur.ai] [--dry-run]
set -euo pipefail

# Refuse to run under xtrace (#7797): must fire BEFORE sourcing libraries or reading Doppler.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
case ":${SHELLOPTS:-}:" in
  *:xtrace:*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/lib/bearer-curl.sh
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/bearer-curl.sh" || {
  printf 'ERROR: failed to load %s/lib/bearer-curl.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

readonly OPS_APP_SLUG="soleur-ai"
readonly CANONICAL_GITHUB_API_BASE="https://api.github.com"

APP_DOMAIN="app.soleur.ai"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage:
  ops-github-app-webhook-align.sh [--domain app.soleur.ai|app.dev.soleur.ai] [--dry-run]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain)
      [[ $# -ge 2 ]] || { printf 'ERROR: --domain requires a value\n' >&2; exit 2; }
      APP_DOMAIN="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'ERROR: unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$APP_DOMAIN" in
  app.soleur.ai) ;;
  app.dev.soleur.ai)
    printf 'WARNING: --domain app.dev.soleur.ai targets the single production soleur-ai App from soleur-github-app/prd\n' >&2
    ;;
  *)
    printf 'ERROR: --domain must be app.soleur.ai or app.dev.soleur.ai (got: %s)\n' "$APP_DOMAIN" >&2
    exit 2
    ;;
esac

# Strict canonical origin pinning (loopback-only or canonical https://api.github.com under test seam).
GITHUB_API_BASE="${OPS_WEBHOOK_ALIGN_GITHUB_API_BASE:-$CANONICAL_GITHUB_API_BASE}"
RETRY_SLEEP="${OPS_WEBHOOK_ALIGN_RETRY_SLEEP:-2}"
if [[ ! "$RETRY_SLEEP" =~ ^(0|[1-9][0-9]*)$ ]]; then
  printf 'ERROR: OPS_WEBHOOK_ALIGN_RETRY_SLEEP must be a non-negative integer without leading zeros\n' >&2
  exit 2
fi

if [[ "${OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE:-}" != "1" ]]; then
  if [[ "$GITHUB_API_BASE" != "$CANONICAL_GITHUB_API_BASE" ]]; then
    printf 'ERROR: non-canonical API URL override refused without test seam\n' >&2
    exit 2
  fi
else
  python3 -I - "$GITHUB_API_BASE" "$CANONICAL_GITHUB_API_BASE" <<'PY' || exit 2
import sys, urllib.parse

api_base, canonical = sys.argv[1:3]
if any(ord(c) < 0x20 or ord(c) == 0x7f for c in api_base) or "\\" in api_base:
    sys.stderr.write("ERROR: invalid characters in OPS_WEBHOOK_ALIGN_GITHUB_API_BASE\n")
    sys.exit(2)
if api_base.rstrip("/") != canonical:
    try:
        p = urllib.parse.urlsplit(api_base)
        port = p.port
    except ValueError:
        sys.stderr.write("ERROR: invalid port in OPS_WEBHOOK_ALIGN_GITHUB_API_BASE\n")
        sys.exit(2)
    if p.scheme != "http" or p.hostname not in ("127.0.0.1", "localhost") or port is None:
        sys.stderr.write("ERROR: test seam requires loopback http://127.0.0.1:<port> or http://localhost:<port>\n")
        sys.exit(2)
    if p.username is not None or p.password is not None or p.fragment:
        sys.stderr.write("ERROR: userinfo/fragment refused in OPS_WEBHOOK_ALIGN_GITHUB_API_BASE\n")
        sys.exit(2)
PY
fi

GITHUB_API_BASE="${GITHUB_API_BASE%/}"

if [[ -n "${OPS_WEBHOOK_ALIGN_TMPFS_DIR:-}" && "${OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE:-}" != "1" ]]; then
  printf 'ERROR: OPS_WEBHOOK_ALIGN_TMPFS_DIR override refused without test seam\n' >&2
  exit 2
fi

for dep in doppler curl openssl python3; do
  if ! command -v "$dep" >/dev/null 2>&1; then
    printf 'ERROR: required dependency missing: %s\n' "$dep" >&2
    exit 1
  fi
done

shred_file() {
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
cleanup() {
  if [[ -n "${WORK_DIR:-}" && -d "$WORK_DIR" && ! -L "$WORK_DIR" ]]; then
    shopt -s nullglob dotglob
    local f
    for f in "$WORK_DIR"/*; do
      shred_file "$f"
    done
    rmdir -- "$WORK_DIR" 2>/dev/null || true
  fi
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# RAM tmpfs workdir (0700, non-symlink) mirroring scripts/restrict-ops-github-app.sh.
umask 077
if [[ -n "${OPS_WEBHOOK_ALIGN_TMPFS_DIR:-}" ]]; then
  if [[ "${OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE:-}" != "1" ]]; then
    printf 'ERROR: OPS_WEBHOOK_ALIGN_TMPFS_DIR override refused without test seam\n' >&2
    exit 2
  fi
  case "$OPS_WEBHOOK_ALIGN_TMPFS_DIR" in
    /*) ;;
    *) printf 'ERROR: OPS_WEBHOOK_ALIGN_TMPFS_DIR must be an absolute path\n' >&2; exit 2 ;;
  esac
  case "$OPS_WEBHOOK_ALIGN_TMPFS_DIR" in
    */../*|*/..|/proc|/proc/*|/sys|/sys/*|/dev/fd|/dev/fd/*)
      printf 'ERROR: OPS_WEBHOOK_ALIGN_TMPFS_DIR points to a forbidden path\n' >&2; exit 2 ;;
  esac
  if [[ ! -d "$OPS_WEBHOOK_ALIGN_TMPFS_DIR" || -L "$OPS_WEBHOOK_ALIGN_TMPFS_DIR" || ! -w "$OPS_WEBHOOK_ALIGN_TMPFS_DIR" ]]; then
    printf 'ERROR: OPS_WEBHOOK_ALIGN_TMPFS_DIR is missing, unwritable, or a symlink\n' >&2
    exit 2
  fi
  WORK_DIR="$(mktemp -d "${OPS_WEBHOOK_ALIGN_TMPFS_DIR%/}/ops-webhook-align.XXXXXXXX")"
elif [[ ! -d /dev/shm || -L /dev/shm || ! -w /dev/shm ]]; then
  if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" && ! -L "$XDG_RUNTIME_DIR" && -w "$XDG_RUNTIME_DIR" ]]; then
    case "$XDG_RUNTIME_DIR" in
      /*) ;;
      *) printf 'ERROR: XDG_RUNTIME_DIR must be an absolute path\n' >&2; exit 2 ;;
    esac
    case "$XDG_RUNTIME_DIR" in
      */../*|*/..|/proc|/proc/*|/sys|/sys/*|/dev/fd|/dev/fd/*)
        printf 'ERROR: XDG_RUNTIME_DIR points to a forbidden path\n' >&2; exit 2 ;;
    esac
    WORK_DIR="$(mktemp -d "${XDG_RUNTIME_DIR%/}/ops-webhook-align.XXXXXXXX")"
  else
    printf 'ERROR: no writable RAM tmpfs (/dev/shm or XDG_RUNTIME_DIR) available\n' >&2
    exit 1
  fi
else
  WORK_DIR="$(mktemp -d /dev/shm/ops-webhook-align.XXXXXXXX)"
fi
chmod 700 "$WORK_DIR"
if [[ -L "$WORK_DIR" ]]; then
  printf 'ERROR: workdir is a symlink\n' >&2
  exit 1
fi

is_positive_safe_integer() {
  local value="$1"
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || return 1
  if [[ ${#value} -lt 16 ]]; then return 0; fi
  if [[ ${#value} -gt 16 ]]; then return 1; fi
  if [[ "$value" -gt 9007199254740991 ]]; then return 1; fi
  return 0
}

# Read ops App ID, Tier-B PEM, and webhook secret from Doppler.
if ! OPS_APP_ID="$(doppler secrets get GITHUB_APP_ID --plain -p soleur -c prd)"; then
  printf 'ERROR: failed to read GITHUB_APP_ID from Doppler soleur/prd\n' >&2
  exit 1
fi
OPS_APP_ID="$(printf '%s' "$OPS_APP_ID" | tr -d '\r\n')"
if ! is_positive_safe_integer "$OPS_APP_ID"; then
  printf 'ERROR: GITHUB_APP_ID from Doppler soleur/prd is not a valid positive safe integer\n' >&2
  exit 1
fi

RAW_PEM_FILE="$WORK_DIR/ops-raw.pem"
PEM_FILE="$WORK_DIR/ops-app.pem"
if ! doppler secrets get GITHUB_APP_PRIVATE_KEY --plain -p soleur-github-app -c prd > "$RAW_PEM_FILE"; then
  printf 'ERROR: failed to read GITHUB_APP_PRIVATE_KEY from Doppler soleur-github-app/prd\n' >&2
  exit 1
fi
chmod 600 "$RAW_PEM_FILE"

python3 -I - "$RAW_PEM_FILE" "$PEM_FILE" <<'PY'
import os, sys
raw_path, out_path = sys.argv[1:3]
raw = open(raw_path, "r", encoding="utf-8").read()
if "EVICTED_SEE_ADR_241" in raw:
    sys.stderr.write("ERROR: GITHUB_APP_PRIVATE_KEY contains ADR-241 eviction sentinel\n")
    sys.exit(1)
normalized = raw.replace("\\r\\n", "\n").replace("\\n", "\n").replace("\r\n", "\n").replace("\r", "\n").strip() + "\n"
if "-----BEGIN" not in normalized or "PRIVATE KEY-----" not in normalized:
    sys.stderr.write("ERROR: GITHUB_APP_PRIVATE_KEY does not look like a PEM private key\n")
    sys.exit(1)
fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    f.write(normalized)
PY
shred_file "$RAW_PEM_FILE"

if ! env -u OPENSSL_CONF -u OPENSSL_MODULES -u OPENSSL_ENGINES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH \
  openssl pkey -in "$PEM_FILE" -passin pass: -check -noout </dev/null >/dev/null 2>&1; then
  printf 'ERROR: GITHUB_APP_PRIVATE_KEY failed openssl pkey validation\n' >&2
  exit 1
fi

SECRET_FILE="$WORK_DIR/webhook-secret"
HOOK_FILE="$WORK_DIR/hook-payload.json"
if ! doppler secrets get GITHUB_APP_WEBHOOK_SECRET --plain -p soleur -c prd > "$SECRET_FILE"; then
  printf 'ERROR: failed to read GITHUB_APP_WEBHOOK_SECRET from Doppler soleur/prd\n' >&2
  exit 1
fi
chmod 600 "$SECRET_FILE"

python3 -I - "$APP_DOMAIN" "$SECRET_FILE" "$HOOK_FILE" <<'PY'
import json, os, sys

domain, secret_path, hook_path = sys.argv[1:4]
raw = open(secret_path, "r", encoding="utf-8").read()
if raw.endswith("\r\n"):
    secret = raw[:-2]
elif raw.endswith("\n"):
    secret = raw[:-1]
else:
    secret = raw

if not secret or not secret.strip():
    sys.stderr.write("ERROR: GITHUB_APP_WEBHOOK_SECRET is empty or whitespace-only\n")
    sys.exit(1)
if any(ord(c) < 0x20 or ord(c) == 0x7f for c in secret):
    sys.stderr.write("ERROR: GITHUB_APP_WEBHOOK_SECRET contains control characters\n")
    sys.exit(1)

payload = {
    "url": f"https://{domain}/api/webhooks/github",
    "content_type": "json",
    "secret": secret,
    "insecure_ssl": "0",
}
fd = os.open(hook_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.fchmod(fd, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    json.dump(payload, f, separators=(",", ":"))
PY
shred_file "$SECRET_FILE"

mint_ops_jwt() {
  python3 -I - "$OPS_APP_ID" "$PEM_FILE" <<'PY'
import base64, json, subprocess, sys, time

app_id, pem_path = sys.argv[1:3]
now = int(time.time())
def b64url(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).decode("ascii").rstrip("=")

header = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode("utf-8"))
payload = b64url(json.dumps({"iss": app_id, "iat": now - 60, "exp": now + 300}, separators=(",", ":")).encode("utf-8"))
signing_input = f"{header}.{payload}".encode("ascii")
proc = subprocess.run(
    ["env", "-u", "OPENSSL_CONF", "-u", "OPENSSL_MODULES", "-u", "OPENSSL_ENGINES", "-u", "LD_PRELOAD", "-u", "LD_AUDIT", "-u", "LD_LIBRARY_PATH",
     "openssl", "dgst", "-sha256", "-sign", pem_path],
    input=signing_input,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    check=False,
)
if proc.returncode != 0 or not proc.stdout:
    sys.stderr.write("ERROR: failed to sign ops App JWT\n")
    sys.exit(1)
sys.stdout.write(f"{header}.{payload}.{b64url(proc.stdout)}")
PY
}

GH_HTTP_CODE=""
ops_gh_api() {
  local method="$1" url="$2" body_name="$3" data_file="${4:-}"
  local out_body="/dev/null"
  if [[ "$body_name" != "/dev/null" ]]; then
    out_body="$WORK_DIR/$body_name"
  fi
  local -a extra_args=()
  if [[ "${OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE:-}" != "1" ]]; then
    extra_args+=(--proto '=https')
  fi
  if [[ -n "$data_file" ]]; then
    extra_args+=(-H "Content-Type: application/json" --data-binary "@${data_file}")
  fi

  local attempt=1 code="" rc=0
  while true; do
    _GH_JWT="$(mint_ops_jwt)" || return 1
    if [[ "$body_name" != "/dev/null" ]]; then
      : > "$WORK_DIR/$body_name"
    fi
    rc=0
    code="$(bc_curl ops-github-app-webhook-align 'Authorization:Bearer :_GH_JWT' -- \
      -sS --globoff --connect-timeout 10 --max-time 30 \
      "${extra_args[@]}" \
      -X "$method" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      -H "User-Agent: soleur-ops-webhook-align/1.0" \
      -o "$out_body" \
      -w '%{http_code}' \
      "$url")" || rc=$?
    unset _GH_JWT

    if [[ "$rc" -ne 0 ]]; then
      printf 'ERROR: %s failed (curl rc=%d, HTTP %s); not retrying\n' "$method" "$rc" "${code:-unknown}" >&2
      return 1
    fi
    if [[ "$code" == "401" ]]; then
      if [[ "$attempt" -ge 3 ]]; then
        printf 'ERROR: %s returned HTTP 401 after 3 attempts\n' "$method" >&2
        return 1
      fi
      sleep $((attempt * RETRY_SLEEP))
      attempt=$((attempt + 1))
      continue
    fi
    GH_HTTP_CODE="$code"
    return 0
  done
}

verify_ops_app_identity() {
  local app_json="$WORK_DIR/app.json"
  if ! ops_gh_api "GET" "${GITHUB_API_BASE}/app" "app.json"; then
    exit 1
  fi
  if [[ "$GH_HTTP_CODE" != "200" ]]; then
    printf 'ERROR: GET /app returned HTTP %s\n' "$GH_HTTP_CODE" >&2
    exit 1
  fi
  python3 -I - "$app_json" "$OPS_APP_ID" "$OPS_APP_SLUG" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except (json.JSONDecodeError, ValueError):
    sys.stderr.write("ERROR: GET /app returned invalid JSON\n")
    sys.exit(1)
expected_id = int(sys.argv[2])
expected_slug = sys.argv[3]
if not isinstance(data, dict):
    sys.stderr.write("ERROR: GET /app response is not a JSON object\n")
    sys.exit(1)
aid = data.get("id")
if type(aid) is not int or aid != expected_id:
    sys.stderr.write("ERROR: GET /app id mismatch\n")
    sys.exit(1)
if data.get("slug") != expected_slug:
    sys.stderr.write("ERROR: GET /app slug mismatch\n")
    sys.exit(1)
PY
  shred_file "$app_json"
}

verify_ops_app_identity

if [[ "$DRY_RUN" -eq 1 ]]; then
  shred_file "$HOOK_FILE"
  shred_file "$PEM_FILE"
  printf 'webhook_align=dry_run\n'
  printf 'app=%s\n' "$OPS_APP_SLUG"
  printf 'domain=%s\n' "$APP_DOMAIN"
  printf 'endpoint=/api/webhooks/github\n'
  exit 0
fi

if ! ops_gh_api "PATCH" "${GITHUB_API_BASE}/app/hook/config" "/dev/null" "$HOOK_FILE"; then
  exit 1
fi
if [[ ! "$GH_HTTP_CODE" =~ ^2[0-9][0-9]$ ]]; then
  printf 'ERROR: PATCH /app/hook/config returned HTTP %s; not retrying\n' "${GH_HTTP_CODE:-unknown}" >&2
  exit 1
fi

shred_file "$HOOK_FILE"
shred_file "$PEM_FILE"

printf 'webhook_align=ok\n'
printf 'app=%s\n' "$OPS_APP_SLUG"
printf 'domain=%s\n' "$APP_DOMAIN"
printf 'endpoint=/api/webhooks/github\n'
