#!/usr/bin/env bash
# Hermetic tests for scripts/bootstrap-customer-github-app.sh (ADR-350, Wave 3B PR 1).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SUT="$REPO_ROOT/scripts/bootstrap-customer-github-app.sh"

PASS=0
FAIL=0
TOTAL=0

check() {
  local name="$1"; shift
  TOTAL=$((TOTAL + 1))
  if "$@"; then
    PASS=$((PASS + 1))
    echo "  PASS: $name"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $name"
  fi
}

echo "=== bootstrap-customer-github-app.test.sh ==="

check "T1: script exists and passes bash -n syntax check" bash -c "test -f '$SUT' && bash -n '$SUT'"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# T2: Stage 1 renders manifest HTML form with app.soleur.ai substituted and least-privilege scopes
T2_HTML="$TMP/stage1.html"
T2_RC=0
bash "$SUT" --stage 1 --domain app.soleur.ai --out "$T2_HTML" >"$TMP/t2.out" 2>"$TMP/t2.err" || T2_RC=$?
check "T2: Stage 1 exits 0 and renders app.soleur.ai manifest form without literal placeholder" bash -c "
  [[ '$T2_RC' -eq 0 ]] && test -f '$T2_HTML' \
    && grep -q 'https://github.com/settings/apps/new' '$T2_HTML' \
    && grep -q 'app.soleur.ai/api/webhooks/github-customer' '$T2_HTML' \
    && ! grep -q '\${app_domain}' '$T2_HTML'
"

# T3: Stage 2 atomic conversion -> webhook secret sync -> Doppler upload -> GET /app verify -> tmpfs shred
MOCK_BIN="$TMP/bin"
mkdir -p "$MOCK_BIN"
MOCK_PEM_DIR="$TMP/pem-tmpfs"
mkdir -p "$MOCK_PEM_DIR"
MOCK_LOG="$TMP/calls.log"
: > "$MOCK_LOG"

# Synthesize a real throwaway RSA key (2048-bit) so JWT signing in Stage 2 executes cleanly
openssl genrsa 2048 2>/dev/null > "$TMP/synth.pem"
python3 - "$TMP/synth.pem" "$TMP/conversion-fixture.json" <<'PYEOF'
import json, sys
pem = open(sys.argv[1]).read()
payload = {
    "id": 987654,
    "slug": "soleur-customer",
    "client_id": "Iv23liSynthTest01",
    "pem": pem,
    "webhook_secret": "gh-generated-temp",
}
with open(sys.argv[2], "w") as f:
    json.dump(payload, f)
PYEOF

cat > "$MOCK_BIN/curl" <<EOF
#!/usr/bin/env bash
printf 'CURL %s\n' "\$*" >> "$MOCK_LOG"
url=""
out_file=""
prev=""
for a in "\$@"; do
  if [[ "\$prev" == "-o" ]]; then out_file="\$a"; fi
  case "\$a" in http*) url="\$a" ;; esac
  prev="\$a"
done
emit() {
  if [[ -n "\$out_file" ]]; then printf '%s\n' "\$1" > "\$out_file"; else printf '%s\n' "\$1"; fi
}
case "\$url" in
  */app-manifests/valid-code-123/conversions)
    if [[ -n "\$out_file" ]]; then cp "$TMP/conversion-fixture.json" "\$out_file"; else cat "$TMP/conversion-fixture.json"; fi
    ;;
  */app/hook/config)
    emit '{"url":"https://app.soleur.ai/api/webhooks/github-customer","content_type":"json"}'
    ;;
  */app)
    emit '{"id":987654,"slug":"soleur-customer","permissions":{"actions":"write","administration":"read","checks":"write","contents":"write","issues":"write","metadata":"read","pull_requests":"write"},"events":["issues","pull_request","push","workflow_run"]}'
    ;;
  *)
    emit '{"message":"Not Found"}'
    exit 22
    ;;
esac
EOF
chmod +x "$MOCK_BIN/curl"

cat > "$MOCK_BIN/doppler" <<EOF
#!/usr/bin/env bash
printf 'DOPPLER %s\n' "\$*" >> "$MOCK_LOG"
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "get" && "\${3:-}" == "CUSTOMER_GITHUB_APP_WEBHOOK_SECRET" ]]; then
  printf 'ghwh-synth-tf-webhook-secret-0123456789abcdef\n'
  exit 0
fi
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "set" ]]; then
  exit 0
fi
exit 1
EOF
chmod +x "$MOCK_BIN/doppler"

T3_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" \
  bash "$SUT" --stage 2 --code valid-code-123 --apply-doppler >"$TMP/t3.out" 2>"$TMP/t3.err" || T3_RC=$?

check "T3a: Stage 2 exits 0 on mocked conversion + webhook align + Doppler upload + GET /app verify" test "$T3_RC" -eq 0
check "T3b: Stage 2 prints zero PEM bytes to stdout or stderr" bash -c "
  ! grep -qE 'BEGIN [A-Z ]*PRIVATE KEY' '$TMP/t3.out' '$TMP/t3.err' \
    && grep -q 'id=987654' '$TMP/t3.out' \
    && grep -q 'slug=soleur-customer' '$TMP/t3.out'
"
check "T3c: Stage 2 aligns webhook secret via PATCH /app/hook/config" grep -q 'PATCH.*app/hook/config' "$MOCK_LOG"
check "T3d: Stage 2 writes CUSTOMER_GITHUB_APP_PRIVATE_KEY ONLY to soleur-github-app/prd and CUSTOMER_GITHUB_APP_ID to soleur/prd" bash -c "
  grep -qE 'DOPPLER secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd' '$MOCK_LOG' \
    && ! grep -qE 'DOPPLER secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY.*--project soleur ' '$MOCK_LOG' \
    && grep -qE 'DOPPLER secrets set CUSTOMER_GITHUB_APP_ID=987654 --project soleur --config prd' '$MOCK_LOG'
"
check "T3e: Stage 2 shreds/removes tmpfs PEM after verification" bash -c "test -z \"\$(ls -A '$MOCK_PEM_DIR')\""

# T4: Stage 2 fails loud on invalid conversion code and leaves zero tmpfs residue
T4_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" \
  bash "$SUT" --stage 2 --code bad-code-999 >"$TMP/t4.out" 2>"$TMP/t4.err" || T4_RC=$?
check "T4: Stage 2 exits non-zero on bad conversion code and leaves zero tmpfs residue" bash -c "
  [[ '$T4_RC' -ne 0 ]] && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]] && [[ "$TOTAL" -ge 8 ]]
