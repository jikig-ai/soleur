#!/usr/bin/env bash
# ADR-350 (Wave 3B PR 1) — Staged manifest-conversion bootstrap for the least-privilege
# Customer GitHub App (CUSTOMER_GITHUB_APP_*).
#
# Preserves the #4115 drift-guard detection invariant (zero online Doppler write callback
# in the web app) and ADR-241 D10 Tier-B key custody (CUSTOMER_GITHUB_APP_PRIVATE_KEY is
# written ONLY to soleur-github-app/prd; non-secret CUSTOMER_GITHUB_APP_ID goes to soleur/prd).
#
# Usage:
#   Stage 1 (render manifest submission form for the 1-click GitHub App creation):
#     bash scripts/bootstrap-customer-github-app.sh --stage 1 [--domain app.soleur.ai] [--out /tmp/create-customer-app.html]
#
#   Stage 2 (atomic: convert single-use ?code -> 0600 tmpfs PEM -> sync webhook secret ->
#            optional --apply-doppler upload -> verify GET /app permissions -> shred tmpfs):
#     bash scripts/bootstrap-customer-github-app.sh --stage 2 --code <GITHUB_CONVERSION_CODE> [--apply-doppler]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MANIFEST_TEMPLATE="$REPO_ROOT/apps/web-platform/infra/github-app-customer-manifest.json"
GITHUB_API_BASE="${BOOTSTRAP_GITHUB_API_BASE:-https://api.github.com}"

STAGE=""
APP_DOMAIN="app.soleur.ai"
OUT_HTML=""
CONVERSION_CODE=""
APPLY_DOPPLER=0

usage() {
  cat <<'EOF'
Usage:
  bootstrap-customer-github-app.sh --stage 1 [--domain app.soleur.ai] [--out <path.html>]
  bootstrap-customer-github-app.sh --stage 2 --code <conversion-code> [--apply-doppler]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) STAGE="${2:-}"; shift 2 ;;
    --domain) APP_DOMAIN="${2:-}"; shift 2 ;;
    --out) OUT_HTML="${2:-}"; shift 2 ;;
    --code) CONVERSION_CODE="${2:-}"; shift 2 ;;
    --apply-doppler) APPLY_DOPPLER=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ "$STAGE" != "1" && "$STAGE" != "2" ]]; then
  echo "ERROR: --stage must be 1 or 2" >&2
  usage >&2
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
  case "$APP_DOMAIN" in
    app.soleur.ai|app.dev.soleur.ai) ;;
    *) echo "ERROR: --domain must be app.soleur.ai or app.dev.soleur.ai (got: $APP_DOMAIN)" >&2; exit 2 ;;
  esac
  if [[ -z "$OUT_HTML" ]]; then
    OUT_HTML="$(mktemp -t customer-github-app-manifest.XXXXXX.html)"
  fi
  python3 - "$MANIFEST_TEMPLATE" "$APP_DOMAIN" "$OUT_HTML" <<'PY'
import html, json, sys
tpl_path, domain, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
raw = open(tpl_path, "r", encoding="utf-8").read().replace("${app_domain}", domain)
manifest = json.loads(raw)
manifest_json = json.dumps(manifest, separators=(",", ":"))
doc = f"""<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>Create Soleur Customer GitHub App (ADR-350)</title></head>
<body>
  <h1>Create Soleur Customer GitHub App ({html.escape(domain)})</h1>
  <p>Click below to open GitHub's pre-filled App creation form, confirm creation, and copy the <code>?code=</code> query parameter from the redirect URL for Stage 2.</p>
  <form action="https://github.com/settings/apps/new" method="post">
    <input type="hidden" name="manifest" value="{html.escape(manifest_json, quote=True)}">
    <button type="submit">Create GitHub App on GitHub</button>
  </form>
</body>
</html>
"""
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write(doc)
PY
  echo "Stage 1 ready: $OUT_HTML"
  echo "Next: open $OUT_HTML in your browser, submit the form, then run:"
  echo "  bash scripts/bootstrap-customer-github-app.sh --stage 2 --code <CODE> --apply-doppler"
  exit 0
fi

# ---------------------------------------------------------------------------
# Stage 2: atomic conversion -> 0600 tmpfs PEM -> webhook align -> Doppler -> verify -> shred
# ---------------------------------------------------------------------------
if [[ -z "$CONVERSION_CODE" || "$CONVERSION_CODE" =~ [^A-Za-z0-9._-] ]]; then
  echo "ERROR: --code must be a non-empty alphanumeric conversion code" >&2
  exit 2
fi

if [[ -n "${BOOTSTRAP_TMPFS_DIR:-}" ]]; then
  TMP_BASE="$BOOTSTRAP_TMPFS_DIR"
elif [[ -d /dev/shm && -w /dev/shm ]]; then
  TMP_BASE="/dev/shm"
elif [[ -n "${XDG_RUNTIME_DIR:-}" && -w "${XDG_RUNTIME_DIR}" ]]; then
  TMP_BASE="$XDG_RUNTIME_DIR"
else
  TMP_BASE="${TMPDIR:-/tmp}"
fi

WORK_DIR="$(mktemp -d "${TMP_BASE%/}/soleur-cust-ghapp.XXXXXX")"
chmod 700 "$WORK_DIR"
PEM_FILE="$WORK_DIR/customer-app.pem"
RESP_FILE="$WORK_DIR/conversion.json"
APP_FILE="$WORK_DIR/app.json"

cleanup() {
  for f in "$PEM_FILE" "$RESP_FILE" "$APP_FILE"; do
    if [[ -f "$f" ]]; then
      if command -v shred >/dev/null 2>&1; then
        shred -u -z -n 1 "$f" 2>/dev/null || rm -f "$f"
      else
        rm -f "$f"
      fi
    fi
  done
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT INT TERM ERR

# 1. Exchange single-use conversion code
curl -fsS -X POST \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "${GITHUB_API_BASE}/app-manifests/${CONVERSION_CODE}/conversions" \
  -o "$RESP_FILE"

# 2. Extract non-sensitive metadata to stdout vars and PEM strictly to 0600 tmpfs
META_ENV="$(python3 - "$RESP_FILE" "$PEM_FILE" <<'PY'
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
# Parse safe scalar values without eval
APP_ID="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_ID"{print $2}')"
APP_SLUG="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_SLUG"{print $2}')"
APP_CLIENT_ID="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="APP_CLIENT_ID"{print $2}')"
PEM_BYTES="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="PEM_BYTES"{print $2}')"
PEM_SHA256_16="$(printf '%s\n' "$META_ENV" | awk -F= '$1=="PEM_SHA256_16"{print $2}')"

echo "Converted Customer GitHub App: id=${APP_ID} slug=${APP_SLUG} client_id=${APP_CLIENT_ID} pem_bytes=${PEM_BYTES} pem_sha256_16=${PEM_SHA256_16}"

# 3. Mint short-lived RS256 App JWT using openssl (no PEM printed anywhere)
mint_jwt() {
  python3 - "$APP_ID" "$PEM_FILE" <<'PY'
import base64, json, subprocess, sys, time
app_id, pem_path = sys.argv[1], sys.argv[2]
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
print(f"{hdr}.{pay}.{b64u(sig)}")
PY
}

APP_JWT="$(mint_jwt)"

# 4. Align GitHub App webhook secret with Terraform-managed CUSTOMER_GITHUB_APP_WEBHOOK_SECRET
WEBHOOK_SECRET="$(doppler secrets get CUSTOMER_GITHUB_APP_WEBHOOK_SECRET --project soleur --config prd --plain)"
if [[ -z "$WEBHOOK_SECRET" ]]; then
  echo "ERROR: CUSTOMER_GITHUB_APP_WEBHOOK_SECRET is empty in soleur/prd — apply PR 1 Terraform first" >&2
  exit 1
fi
HOOK_PAYLOAD="$(python3 - "$APP_DOMAIN" "$WEBHOOK_SECRET" <<'PY'
import json, sys
print(json.dumps({
    "url": f"https://{sys.argv[1]}/api/webhooks/github-customer",
    "content_type": "json",
    "secret": sys.argv[2],
    "insecure_ssl": "0",
}))
PY
)"
curl -fsS -X PATCH \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  -H "Authorization: Bearer ${APP_JWT}" \
  -H "Content-Type: application/json" \
  -d "$HOOK_PAYLOAD" \
  "${GITHUB_API_BASE}/app/hook/config" >/dev/null
unset WEBHOOK_SECRET HOOK_PAYLOAD
echo "Aligned GitHub App webhook secret with Terraform CUSTOMER_GITHUB_APP_WEBHOOK_SECRET."

# 5. Store credentials in Doppler (only when --apply-doppler is passed; PEM strictly in Tier-B soleur-github-app/prd)
if [[ "$APPLY_DOPPLER" -eq 1 ]]; then
  doppler secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd < "$PEM_FILE" >/dev/null
  doppler secrets set "CUSTOMER_GITHUB_APP_ID=${APP_ID}" --project soleur --config prd >/dev/null
  echo "Stored CUSTOMER_GITHUB_APP_PRIVATE_KEY in soleur-github-app/prd and CUSTOMER_GITHUB_APP_ID in soleur/prd."
else
  echo "Dry-run Doppler mode (--apply-doppler omitted): skipped Doppler writes."
fi

# 6. Verify live GET /app permissions match committed customer manifest exactly
curl -fsS \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  -H "Authorization: Bearer ${APP_JWT}" \
  "${GITHUB_API_BASE}/app" \
  -o "$APP_FILE"
unset APP_JWT

python3 - "$MANIFEST_TEMPLATE" "$APP_FILE" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], "r", encoding="utf-8"))
live = json.load(open(sys.argv[2], "r", encoding="utf-8"))
want_perms = manifest["default_permissions"]
got_perms = live.get("permissions") or {}
if got_perms != want_perms:
    sys.stderr.write(f"ERROR: live /app permissions {got_perms!r} != manifest {want_perms!r}\n")
    sys.exit(1)
print("Verified live GET /app permissions match github-app-customer-manifest.json.")
PY

echo "Bootstrap Stage 2 complete (tmpfs PEM shredded on exit)."
