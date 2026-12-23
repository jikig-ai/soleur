#!/usr/bin/env bash
# Tier-B ops GitHub App (soleur-ai) visibility restriction & verification tool (#14428, ADR-350).
#
# Stages:
#   --stage audit                     Read-only posture summary (6 neutral key=value tokens).
#   --stage prune-external [--apply]  Dry-run by default; with --apply, deletes external
#                                     non-owning-org installations (never owning org 145963795).
#   --stage pre-private-check         Fail-closed gate proving OAuth is decoupled and external
#                                     installations are gone before flipping Make private.
#   --stage verify-private            Fail-closed gate proving visibility=private (HTTP 404)
#                                     plus all pre-private-check invariants.
set -euo pipefail

# Refuse to run under xtrace (#7797): must fire BEFORE sourcing libraries or reading Doppler.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
case ":${SHELLOPTS:-}:" in
  *:xtrace:*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/bearer-curl.sh
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/bearer-curl.sh" || {
  printf 'ERROR: failed to load %s/lib/bearer-curl.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

# Hardcoded owning-org account ID — never env-overridable.
readonly OPS_ALLOWED_ACCOUNT_ID=145963795
readonly OPS_APP_SLUG="soleur-ai"
readonly MAX_INSTALL_PAGES=20
readonly CANONICAL_GITHUB_API_BASE="https://api.github.com"
readonly CANONICAL_AUTH_URL="https://api.soleur.ai/auth/v1/authorize?provider=github"
readonly CANONICAL_OAUTH_AUTHORIZE_BASE="https://github.com/login/oauth/authorize"

STAGE=""
APPLY=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage)
      [[ $# -ge 2 ]] || { printf 'ERROR: --stage requires a value\n' >&2; exit 2; }
      STAGE="$2"
      shift 2
      ;;
    --apply)
      APPLY=true
      shift
      ;;
    *)
      printf 'ERROR: unknown argument: %s\n' "$1" >&2
      exit 2
      ;;
  esac
done

case "$STAGE" in
  audit|prune-external|pre-private-check|verify-private) ;;
  *)
    printf 'ERROR: --stage must be one of audit|prune-external|pre-private-check|verify-private\n' >&2
    exit 2
    ;;
esac

if [[ "$APPLY" == true && "$STAGE" != "prune-external" ]]; then
  printf 'ERROR: --apply is valid only with --stage prune-external\n' >&2
  exit 2
fi

# Strict canonical origin pinning (loopback-only test seam when explicitly enabled).
GITHUB_API_BASE="${RESTRICT_OPS_GITHUB_API_BASE:-$CANONICAL_GITHUB_API_BASE}"
AUTH_URL="${RESTRICT_OPS_AUTH_URL:-$CANONICAL_AUTH_URL}"
OAUTH_AUTHORIZE_BASE="${RESTRICT_OPS_OAUTH_AUTHORIZE_BASE:-$CANONICAL_OAUTH_AUTHORIZE_BASE}"

if [[ "${RESTRICT_OPS_ALLOW_INSECURE_API_BASE:-}" != "1" ]]; then
  if [[ "$GITHUB_API_BASE" != "$CANONICAL_GITHUB_API_BASE" || \
        "$AUTH_URL" != "$CANONICAL_AUTH_URL" || \
        "$OAUTH_AUTHORIZE_BASE" != "$CANONICAL_OAUTH_AUTHORIZE_BASE" ]]; then
    printf 'ERROR: non-canonical API/Auth URL override refused without test seam\n' >&2
    exit 2
  fi
else
  python3 -I - "$GITHUB_API_BASE" "$AUTH_URL" "$OAUTH_AUTHORIZE_BASE" "$CANONICAL_OAUTH_AUTHORIZE_BASE" <<'PY' || exit 2
import sys, urllib.parse

api_base, auth_url, oauth_base, canonical_oauth = sys.argv[1:5]

def check_loopback(u: str, label: str):
    if any(ord(c) < 0x20 or ord(c) == 0x7f for c in u) or "\\" in u:
        sys.stderr.write(f"ERROR: invalid characters in {label}\n")
        sys.exit(2)
    p = urllib.parse.urlsplit(u)
    if p.scheme != "http" or p.hostname not in ("127.0.0.1", "localhost") or p.port is None:
        sys.stderr.write(f"ERROR: test seam requires loopback http://127.0.0.1:<port> or http://localhost:<port> for {label}\n")
        sys.exit(2)
    if p.username is not None or p.password is not None or p.fragment:
        sys.stderr.write(f"ERROR: userinfo/fragment refused in {label}\n")
        sys.exit(2)

check_loopback(api_base, "RESTRICT_OPS_GITHUB_API_BASE")
check_loopback(auth_url, "RESTRICT_OPS_AUTH_URL")
if oauth_base != canonical_oauth:
    check_loopback(oauth_base, "RESTRICT_OPS_OAUTH_AUTHORIZE_BASE")
PY
fi

GITHUB_API_BASE="${GITHUB_API_BASE%/}"

for dep in doppler curl openssl python3; do
  if ! command -v "$dep" >/dev/null 2>&1; then
    printf 'ERROR: required dependency missing: %s\n' "$dep" >&2
    exit 1
  fi
done

# RAM tmpfs workdir (0700, non-symlink) with guaranteed shred cleanup.
WORK_DIR=""
cleanup() {
  if [[ -n "${WORK_DIR:-}" && -d "$WORK_DIR" && ! -L "$WORK_DIR" ]]; then
    shopt -s nullglob dotglob
    local f
    for f in "$WORK_DIR"/*; do
      if [[ -f "$f" && ! -L "$f" ]]; then
        if command -v shred >/dev/null 2>&1; then
          shred -u -z -n 1 -- "$f" 2>/dev/null || rm -f -- "$f"
        else
          rm -f -- "$f"
        fi
      fi
    done
    rmdir -- "$WORK_DIR" 2>/dev/null || true
  fi
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

umask 077
if [[ -n "${RESTRICT_OPS_TMPFS_DIR:-}" ]]; then
  if [[ "${RESTRICT_OPS_ALLOW_INSECURE_API_BASE:-}" != "1" ]]; then
    printf 'ERROR: RESTRICT_OPS_TMPFS_DIR override refused without test seam\n' >&2
    exit 2
  fi
  case "$RESTRICT_OPS_TMPFS_DIR" in
    /*) ;;
    *) printf 'ERROR: tmpfs base directory must be an absolute path\n' >&2; exit 2 ;;
  esac
  if [[ ! -d "$RESTRICT_OPS_TMPFS_DIR" || -L "$RESTRICT_OPS_TMPFS_DIR" || ! -w "$RESTRICT_OPS_TMPFS_DIR" ]]; then
    printf 'ERROR: tmpfs base directory is missing, unwritable, or a symlink\n' >&2
    exit 2
  fi
  WORK_DIR="$(mktemp -d "${RESTRICT_OPS_TMPFS_DIR%/}/restrict-ops-gh-app.XXXXXXXX")"
elif [[ ! -d /dev/shm || -L /dev/shm || ! -w /dev/shm ]]; then
  if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" && ! -L "$XDG_RUNTIME_DIR" && -w "$XDG_RUNTIME_DIR" ]]; then
    case "$XDG_RUNTIME_DIR" in
      /*) ;;
      *) printf 'ERROR: XDG_RUNTIME_DIR must be an absolute path\n' >&2; exit 2 ;;
    esac
    WORK_DIR="$(mktemp -d "${XDG_RUNTIME_DIR%/}/restrict-ops-gh-app.XXXXXXXX")"
  else
    printf 'ERROR: no writable RAM tmpfs (/dev/shm or XDG_RUNTIME_DIR) available\n' >&2
    exit 1
  fi
else
  WORK_DIR="$(mktemp -d /dev/shm/restrict-ops-gh-app.XXXXXXXX)"
fi
chmod 700 "$WORK_DIR"
if [[ -L "$WORK_DIR" ]]; then
  printf 'ERROR: workdir is a symlink\n' >&2
  exit 1
fi

# Separate unauthenticated curl helper — NEVER uses bc_curl or attaches Authorization.
unauth_curl() {
  local -a proto_args=()
  if [[ "${RESTRICT_OPS_ALLOW_INSECURE_API_BASE:-}" != "1" ]]; then
    proto_args=(--proto '=https')
  fi
  env -u SSLKEYLOGFILE -u CURL_CA_BUNDLE -u SSL_CERT_FILE -u SSL_CERT_DIR -u CURL_HOME \
    -u OPENSSL_CONF -u OPENSSL_MODULES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH -u HOSTALIASES -u LOCALDOMAIN -u RES_OPTIONS \
    curl --disable --noproxy '*' --globoff "${proto_args[@]}" --silent --show-error \
    --connect-timeout 10 --max-time 30 --max-redirs 0 "$@"
}

# Fetch ops App ID + stream Tier-B PEM directly to RAM tmpfs 0600 file.
OPS_APP_ID="$(doppler secrets get GITHUB_APP_ID --plain -p soleur -c prd | tr -d '\r\n')"
if [[ ! "$OPS_APP_ID" =~ ^[1-9][0-9]+$ ]]; then
  printf 'ERROR: GITHUB_APP_ID from Doppler soleur/prd is not a valid positive integer\n' >&2
  exit 1
fi

RAW_PEM_FILE="$WORK_DIR/ops-raw.pem"
PEM_FILE="$WORK_DIR/ops-app.pem"
doppler secrets get GITHUB_APP_PRIVATE_KEY --plain -p soleur-github-app -c prd > "$RAW_PEM_FILE"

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
with os.fdopen(fd, "w", encoding="utf-8") as f:
    f.write(normalized)
PY
if command -v shred >/dev/null 2>&1; then
  shred -u -z -n 1 -- "$RAW_PEM_FILE" 2>/dev/null || rm -f -- "$RAW_PEM_FILE"
else
  rm -f -- "$RAW_PEM_FILE"
fi

mint_ops_jwt() {
  python3 -I - "$OPS_APP_ID" "$PEM_FILE" <<'PY'
import base64, json, subprocess, sys, time

app_id, pem_path = sys.argv[1:3]
now = int(time.time())
def b64url(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).decode("ascii").rstrip("=")

header = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode("utf-8"))
payload = b64url(json.dumps({"iss": app_id, "iat": now - 60, "exp": now + 540}, separators=(",", ":")).encode("utf-8"))
signing_input = f"{header}.{payload}".encode("ascii")
proc = subprocess.run(
    ["openssl", "dgst", "-sha256", "-sign", pem_path],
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

# Authenticated GitHub API call via bc_curl (ADR-280) with bounded 401-only retry.
# Sets GH_HTTP_CODE in caller scope.
GH_HTTP_CODE=""
gh_api() {
  local method="$1" url="$2" body_name="$3" hdr_name="$4"
  local out_body="$WORK_DIR/$body_name"
  local out_headers="$WORK_DIR/$hdr_name"
  local attempt=0 code=""
  while true; do
    _GH_JWT="$(mint_ops_jwt)"
    : > "$out_body"
    : > "$out_headers"
    local rc=0
    code="$(bc_curl restrict-ops-github-app 'Authorization:Bearer :_GH_JWT' -- \
      -sS --globoff --connect-timeout 10 --max-time 30 \
      -X "$method" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      -H "User-Agent: soleur-restrict-ops-app/1.0" \
      -D "$out_headers" \
      -o "$out_body" \
      -w '%{http_code}' \
      "$url")" || rc=$?
    unset _GH_JWT
    if [[ "$rc" -ne 0 ]]; then
      printf 'ERROR: authenticated GitHub API request failed (rc=%d)\n' "$rc" >&2
      return 1
    fi
    if [[ "$code" == "401" && "$attempt" -lt 2 ]]; then
      attempt=$((attempt + 1))
      sleep "$attempt"
      continue
    fi
    GH_HTTP_CODE="$code"
    return 0
  done
}

OPS_CLIENT_ID=""
verify_ops_app_identity() {
  gh_api "GET" "${GITHUB_API_BASE}/app" "app.json" "app.hdr"
  if [[ "$GH_HTTP_CODE" != "200" ]]; then
    printf 'ERROR: GET /app returned HTTP %s\n' "$GH_HTTP_CODE" >&2
    exit 1
  fi
  OPS_CLIENT_ID="$(python3 -I - "$WORK_DIR/app.json" "$OPS_APP_ID" "$OPS_APP_SLUG" <<'PY'
import json, re, sys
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
if not isinstance(aid, int) or isinstance(aid, bool) or aid != expected_id:
    sys.stderr.write("ERROR: GET /app id mismatch\n")
    sys.exit(1)
if data.get("slug") != expected_slug:
    sys.stderr.write("ERROR: GET /app slug mismatch\n")
    sys.exit(1)
cid = data.get("client_id")
if not isinstance(cid, str) or not re.fullmatch(r"Iv23[A-Za-z0-9]{16}", cid):
    sys.stderr.write("ERROR: GET /app client_id missing or invalid\n")
    sys.exit(1)
sys.stdout.write(cid)
PY
)"
}

# Paginated GET /app/installations with strict Link origin/path/dot-segment/cycle checks.
OWNING_IDS_FILE="$WORK_DIR/owning_ids.txt"
EXTERNAL_IDS_FILE="$WORK_DIR/external_ids.txt"
OWNING_ORG_INSTALLED="false"
EXTERNAL_INSTALLATIONS_PRESENT="false"

list_ops_installations() {
  : > "$OWNING_IDS_FILE"
  : > "$EXTERNAL_IDS_FILE"
  local seen_file="$WORK_DIR/seen_urls.txt"
  : > "$seen_file"
  local next_url="${GITHUB_API_BASE}/app/installations?per_page=100"
  local page=0

  while [[ -n "$next_url" ]]; do
    page=$((page + 1))
    if [[ "$page" -gt "$MAX_INSTALL_PAGES" ]]; then
      printf 'ERROR: /app/installations exceeded maximum page bound (%d)\n' "$MAX_INSTALL_PAGES" >&2
      exit 1
    fi
    if grep -Fxq -- "$next_url" "$seen_file"; then
      printf 'ERROR: pagination cycle detected in /app/installations\n' >&2
      exit 1
    fi
    printf '%s\n' "$next_url" >> "$seen_file"

    gh_api "GET" "$next_url" "installs_page.json" "installs_page.hdr"
    if [[ "$GH_HTTP_CODE" != "200" ]]; then
      printf 'ERROR: GET /app/installations returned HTTP %s\n' "$GH_HTTP_CODE" >&2
      exit 1
    fi

    next_url="$(python3 -I - "$WORK_DIR/installs_page.json" "$WORK_DIR/installs_page.hdr" \
      "$GITHUB_API_BASE" "$OPS_ALLOWED_ACCOUNT_ID" "$OWNING_IDS_FILE" "$EXTERNAL_IDS_FILE" <<'PY'
import json, re, sys, urllib.parse

body_path, hdr_path, api_base, allowed_acct_str, owning_path, external_path = sys.argv[1:7]
allowed_acct = int(allowed_acct_str)

try:
    items = json.load(open(body_path, "r", encoding="utf-8"))
except (json.JSONDecodeError, ValueError):
    sys.stderr.write("ERROR: /app/installations returned invalid JSON\n")
    sys.exit(1)
if not isinstance(items, list):
    sys.stderr.write("ERROR: /app/installations response is not a list\n")
    sys.exit(1)

owning_ids = []
external_ids = []
for item in items:
    if not isinstance(item, dict):
        sys.stderr.write("ERROR: malformed installation entry\n")
        sys.exit(1)
    iid = item.get("id")
    acct = item.get("account")
    if not isinstance(iid, int) or isinstance(iid, bool) or iid <= 0:
        sys.stderr.write("ERROR: malformed installation id\n")
        sys.exit(1)
    if not isinstance(acct, dict):
        sys.stderr.write("ERROR: malformed installation account\n")
        sys.exit(1)
    aid = acct.get("id")
    if not isinstance(aid, int) or isinstance(aid, bool) or aid <= 0:
        sys.stderr.write("ERROR: malformed installation account.id\n")
        sys.exit(1)
    if aid == allowed_acct:
        owning_ids.append(iid)
    else:
        external_ids.append((iid, aid))

with open(owning_path, "a", encoding="utf-8") as f:
    for iid in owning_ids:
        f.write(f"{iid}\n")
with open(external_path, "a", encoding="utf-8") as f:
    for iid, aid in external_ids:
        f.write(f"{iid} {aid}\n")

# Parse Link header case-insensitively and validate rel="next" target strictly.
base_parsed = urllib.parse.urlsplit(api_base)
expected_path = base_parsed.path.rstrip("/") + "/app/installations"
link_values = []
for line in open(hdr_path, "r", encoding="utf-8", errors="replace"):
    stripped = line.rstrip("\r\n")
    if ":" not in stripped:
        continue
    k, v = stripped.split(":", 1)
    if k.strip().lower() == "link":
        link_values.append(v.strip())

def split_link_segments(header_val: str):
    segs = []
    buf = []
    in_quotes = False
    in_angle = False
    escaped = False
    for ch in header_val:
        if escaped:
            buf.append(ch)
            escaped = False
            continue
        if in_quotes:
            buf.append(ch)
            if ch == "\\":
                escaped = True
            elif ch == '"':
                in_quotes = False
            continue
        if in_angle:
            buf.append(ch)
            if ch == ">":
                in_angle = False
            continue
        if ch == '"':
            in_quotes = True
            buf.append(ch)
        elif ch == "<":
            in_angle = True
            buf.append(ch)
        elif ch == ",":
            segs.append("".join(buf))
            buf = []
        else:
            buf.append(ch)
    if in_quotes or in_angle or escaped:
        sys.stderr.write("ERROR: malformed Link header syntax\n")
        sys.exit(1)
    segs.append("".join(buf))
    return segs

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
        if not re.search(r'(?:^|;)\s*rel\s*=\s*(?:"[^"]*\bnext\b[^"]*"|next(?:\s*;|\s*$))', params, re.IGNORECASE):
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

sys.stdout.write(next_target)
PY
)"
  done

  if [[ -s "$OWNING_IDS_FILE" ]]; then
    OWNING_ORG_INSTALLED="true"
  else
    OWNING_ORG_INSTALLED="false"
  fi
  if [[ -s "$EXTERNAL_IDS_FILE" ]]; then
    EXTERNAL_INSTALLATIONS_PRESENT="true"
  else
    EXTERNAL_INSTALLATIONS_PRESENT="false"
  fi
}

VISIBILITY="unknown"
SOLEUR_REPO_INSTALLED="false"
OAUTH_DECOUPLED_FROM_OPS="false"
DOPPLER_OAUTH_DECOUPLED_FROM_OPS="false"

collect_posture() {
  verify_ops_app_identity

  # 1. Unauthenticated GET /apps/soleur-ai visibility probe (404=private, 200=public).
  local vis_code=""
  vis_code="$(unauth_curl \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    -H "User-Agent: soleur-restrict-ops-app/1.0" \
    -o /dev/null -w '%{http_code}' \
    "${GITHUB_API_BASE}/apps/${OPS_APP_SLUG}")"
  if [[ "$vis_code" == "404" ]]; then
    VISIBILITY="private"
  elif [[ "$vis_code" == "200" ]]; then
    VISIBILITY="public"
  else
    printf 'ERROR: unauthenticated visibility probe returned unexpected HTTP %s\n' "$vis_code" >&2
    exit 1
  fi

  # 2. Paginated installations scan.
  list_ops_installations

  # 3. Verify jikig-ai/soleur repo installation belongs to owning org 145963795 and is not suspended.
  gh_api "GET" "${GITHUB_API_BASE}/repos/jikig-ai/soleur/installation" "repo_inst.json" "repo_inst.hdr"
  if [[ "$GH_HTTP_CODE" == "200" ]]; then
    SOLEUR_REPO_INSTALLED="$(python3 -I - "$WORK_DIR/repo_inst.json" "$OPS_ALLOWED_ACCOUNT_ID" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except (json.JSONDecodeError, ValueError):
    sys.stdout.write("false")
    sys.exit(0)
allowed = int(sys.argv[2])
ok = (
    isinstance(data, dict)
    and isinstance(data.get("account"), dict)
    and isinstance(data["account"].get("id"), int)
    and not isinstance(data["account"].get("id"), bool)
    and data["account"]["id"] == allowed
    and data.get("suspended_at") is None
)
sys.stdout.write("true" if ok else "false")
PY
)"
  else
    SOLEUR_REPO_INSTALLED="false"
  fi

  # 4. Unauthenticated live Supabase /auth/v1/authorize?provider=github 302 Location probe.
  local auth_hdr="$WORK_DIR/auth.hdr"
  : > "$auth_hdr"
  local auth_code=""
  auth_code="$(unauth_curl \
    -H "User-Agent: soleur-restrict-ops-app/1.0" \
    -D "$auth_hdr" \
    -o /dev/null -w '%{http_code}' \
    "$AUTH_URL")"

  local live_oauth_client_id=""
  if [[ "$auth_code" == "302" ]]; then
    live_oauth_client_id="$(python3 -I - "$auth_hdr" "$OAUTH_AUTHORIZE_BASE" "$OPS_CLIENT_ID" <<'PY'
import re, sys, urllib.parse

hdr_path, expected_base, ops_client_id = sys.argv[1:4]
locations = []
for line in open(hdr_path, "r", encoding="utf-8", errors="replace"):
    stripped = line.rstrip("\r\n")
    if ":" not in stripped:
        continue
    k, v = stripped.split(":", 1)
    if k.strip().lower() == "location":
        locations.append(v.strip())

if len(locations) != 1:
    sys.exit(0)

loc = locations[0]
if any(ord(c) < 0x20 or ord(c) == 0x7f for c in loc) or "\\" in loc:
    sys.exit(0)

try:
    p = urllib.parse.urlsplit(loc)
    exp = urllib.parse.urlsplit(expected_base)
    p_port = p.port
    exp_port = exp.port
except ValueError:
    sys.exit(0)

if p.username is not None or p.password is not None or p.fragment:
    sys.exit(0)
if (p.scheme, p.hostname, p_port, p.path) != (exp.scheme, exp.hostname, exp_port, exp.path):
    sys.exit(0)

qs = urllib.parse.parse_qs(p.query, keep_blank_values=True)
cids = qs.get("client_id", [])
if len(cids) != 1:
    sys.exit(0)
cid = cids[0]
if not re.fullmatch(r"Iv23[A-Za-z0-9]{16}", cid):
    sys.exit(0)
if cid == ops_client_id:
    sys.exit(0)
sys.stdout.write(cid)
PY
)"
  fi

  if [[ -n "$live_oauth_client_id" && "$live_oauth_client_id" != "$OPS_CLIENT_ID" ]]; then
    OAUTH_DECOUPLED_FROM_OPS="true"
  else
    OAUTH_DECOUPLED_FROM_OPS="false"
  fi

  # 5. Doppler soleur/prd OAuth client IDs match live decoupled client_id and != ops_client_id.
  local doppler_gh_cid="" doppler_probe_cid=""
  if ! doppler_gh_cid="$(doppler secrets get GITHUB_CLIENT_ID --plain -p soleur -c prd)"; then
    printf 'ERROR: failed to read GITHUB_CLIENT_ID from Doppler soleur/prd\n' >&2
    exit 1
  fi
  if ! doppler_probe_cid="$(doppler secrets get OAUTH_PROBE_GITHUB_CLIENT_ID --plain -p soleur -c prd)"; then
    printf 'ERROR: failed to read OAUTH_PROBE_GITHUB_CLIENT_ID from Doppler soleur/prd\n' >&2
    exit 1
  fi
  doppler_gh_cid="$(printf '%s' "$doppler_gh_cid" | tr -d '\r\n')"
  doppler_probe_cid="$(printf '%s' "$doppler_probe_cid" | tr -d '\r\n')"

  if [[ "$OAUTH_DECOUPLED_FROM_OPS" == "true" && \
        "$doppler_gh_cid" == "$live_oauth_client_id" && \
        "$doppler_probe_cid" == "$live_oauth_client_id" && \
        "$doppler_gh_cid" != "$OPS_CLIENT_ID" ]]; then
    DOPPLER_OAUTH_DECOUPLED_FROM_OPS="true"
  else
    DOPPLER_OAUTH_DECOUPLED_FROM_OPS="false"
  fi
}

print_posture() {
  printf 'visibility=%s\n' "$VISIBILITY"
  printf 'owning_org_installed=%s\n' "$OWNING_ORG_INSTALLED"
  printf 'soleur_repo_installed=%s\n' "$SOLEUR_REPO_INSTALLED"
  printf 'external_installations_present=%s\n' "$EXTERNAL_INSTALLATIONS_PRESENT"
  printf 'oauth_decoupled_from_ops=%s\n' "$OAUTH_DECOUPLED_FROM_OPS"
  printf 'doppler_oauth_decoupled_from_ops=%s\n' "$DOPPLER_OAUTH_DECOUPLED_FROM_OPS"
}

case "$STAGE" in
  audit)
    collect_posture
    print_posture
    ;;

  prune-external)
    collect_posture
    if [[ "$OWNING_ORG_INSTALLED" != "true" ]]; then
      printf 'ERROR: refusing to prune external installations because owning org installation is absent\n' >&2
      exit 1
    fi
    if [[ "$EXTERNAL_INSTALLATIONS_PRESENT" != "true" ]]; then
      print_posture
      printf 'prune_status=noop\n'
      exit 0
    fi
    if [[ "$APPLY" != true ]]; then
      print_posture
      printf 'prune_status=dry_run\n'
      if [[ "$OAUTH_DECOUPLED_FROM_OPS" != "true" ]]; then
        printf 'advisory=oauth_still_coupled_to_ops_decouple_before_make_private\n'
      fi
      exit 0
    fi

    # --apply: double-guard before EVERY DELETE that target is neither in owning_ids nor 145963795.
    # Deduplicate installation IDs across pagination boundaries before deleting.
    DEDUP_EXT_FILE="$WORK_DIR/external_ids_dedup.txt"
    awk '!seen[$1]++' "$EXTERNAL_IDS_FILE" > "$DEDUP_EXT_FILE"
    while read -r ext_iid ext_aid; do
      [[ -n "${ext_iid:-}" ]] || continue
      if [[ ! "$ext_iid" =~ ^[1-9][0-9]*$ || ! "$ext_aid" =~ ^[1-9][0-9]*$ ]]; then
        printf 'ERROR: refusing malformed external installation record\n' >&2
        exit 1
      fi
      if [[ "$ext_aid" -eq "$OPS_ALLOWED_ACCOUNT_ID" ]] || grep -Fxq -- "$ext_iid" "$OWNING_IDS_FILE"; then
        printf 'ERROR: safety guard refused to delete owning-org installation\n' >&2
        exit 1
      fi
      gh_api "DELETE" "${GITHUB_API_BASE}/app/installations/${ext_iid}" "del.json" "del.hdr"
      if [[ "$GH_HTTP_CODE" != "204" ]]; then
        printf 'ERROR: DELETE external installation returned unexpected HTTP %s\n' "$GH_HTTP_CODE" >&2
        exit 1
      fi
    done < "$DEDUP_EXT_FILE"

    # Post-prune readback verification.
    list_ops_installations
    if [[ "$OWNING_ORG_INSTALLED" != "true" || "$EXTERNAL_INSTALLATIONS_PRESENT" != "false" ]]; then
      printf 'ERROR: post-prune verification failed (owning_org_installed=%s external_installations_present=%s)\n' \
        "$OWNING_ORG_INSTALLED" "$EXTERNAL_INSTALLATIONS_PRESENT" >&2
      exit 1
    fi
    print_posture
    printf 'prune_status=applied\n'
    if [[ "$OAUTH_DECOUPLED_FROM_OPS" != "true" ]]; then
      printf 'advisory=oauth_still_coupled_to_ops_decouple_before_make_private\n'
    fi
    ;;

  pre-private-check)
    collect_posture
    print_posture
    if [[ "$OWNING_ORG_INSTALLED" == "true" && \
          "$SOLEUR_REPO_INSTALLED" == "true" && \
          "$EXTERNAL_INSTALLATIONS_PRESENT" == "false" && \
          "$OAUTH_DECOUPLED_FROM_OPS" == "true" && \
          "$DOPPLER_OAUTH_DECOUPLED_FROM_OPS" == "true" ]]; then
      exit 0
    fi
    printf 'ERROR: pre-private-check failed; do NOT switch soleur-ai to Private yet\n' >&2
    exit 1
    ;;

  verify-private)
    collect_posture
    print_posture
    if [[ "$VISIBILITY" == "private" && \
          "$OWNING_ORG_INSTALLED" == "true" && \
          "$SOLEUR_REPO_INSTALLED" == "true" && \
          "$EXTERNAL_INSTALLATIONS_PRESENT" == "false" && \
          "$OAUTH_DECOUPLED_FROM_OPS" == "true" && \
          "$DOPPLER_OAUTH_DECOUPLED_FROM_OPS" == "true" ]]; then
      exit 0
    fi
    printf 'ERROR: verify-private failed\n' >&2
    exit 1
    ;;
esac
