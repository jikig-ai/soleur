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

# T2: Stage 1 renders org-owned manifest HTML form (jikig-ai) with app.soleur.ai substituted and public:true
T2_HTML="$TMP/stage1.html"
T2_RC=0
bash "$SUT" --stage 1 --domain app.soleur.ai --out "$T2_HTML" >"$TMP/t2.out" 2>"$TMP/t2.err" || T2_RC=$?
check "T2: Stage 1 exits 0 and renders jikig-ai org manifest form with app.soleur.ai and no literal placeholder" bash -c "
  [[ '$T2_RC' -eq 0 ]] && test -f '$T2_HTML' \
    && grep -q 'https://github.com/organizations/jikig-ai/settings/apps/new' '$T2_HTML' \
    && grep -q 'app.soleur.ai/api/webhooks/github-customer' '$T2_HTML' \
    && ! grep -q '\${app_domain}' '$T2_HTML' \
    && grep -q -- '--domain app.soleur.ai' '$TMP/t2.out'
"

# T2b: Refuses untrusted --domain on Stage 2, path-traversal --code (.), missing --apply-doppler, and xtrace
check "T2b: Stage 2 refuses untrusted --domain, --code ., missing --apply-doppler, and xtrace (-x)" bash -c "
  ! bash '$SUT' --stage 2 --domain evil.example.com --code valid-code-123 --apply-doppler >/dev/null 2>&1 \
    && ! bash '$SUT' --stage 2 --code .. --apply-doppler >/dev/null 2>&1 \
    && ! bash '$SUT' --stage 2 --code valid-code-123 >/dev/null 2>&1 \
    && ! bash -x '$SUT' --stage 1 --domain app.soleur.ai --out '$TMP/xtrace.html' >/dev/null 2>&1
"

# T3: Stage 2 preflight -> conversion -> 0600 tmpfs -> PEM-first Doppler -> Rule-E PATCH -> GET /app verify -> App-ID-last -> shred
MOCK_BIN="$TMP/bin"
mkdir -p "$MOCK_BIN"
MOCK_PEM_DIR="$TMP/pem-tmpfs"
mkdir -p "$MOCK_PEM_DIR"
MOCK_LOG="$TMP/calls.log"
CAPTURED_PEM="$TMP/captured-doppler-pem.pem"
CAPTURED_HOOK="$TMP/captured-hook.json"
CAPTURED_AUTH="$TMP/captured-auth.txt"
CAPTURED_MODE="$TMP/captured-pem-mode.txt"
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
cfg_file=""
data_arg=""
prev=""
for a in "\$@"; do
  if [[ "\$prev" == "-o" ]]; then out_file="\$a"; fi
  if [[ "\$prev" == "-K" ]]; then cfg_file="\$a"; fi
  if [[ "\$prev" == "--data-binary" ]]; then data_arg="\$a"; fi
  case "\$a" in http*) url="\$a" ;; esac
  prev="\$a"
done
if [[ -n "\$cfg_file" && -f "\$cfg_file" ]]; then
  cat "\$cfg_file" >> "$CAPTURED_AUTH"
fi
if [[ "\$data_arg" == @* && -f "\${data_arg#@}" ]]; then
  cp "\${data_arg#@}" "$CAPTURED_HOOK"
fi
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
    if [[ "\${MOCK_APP_DRIFT:-0}" == "1" ]]; then
      emit '{"id":987654,"slug":"soleur-customer","permissions":{"administration":"write"},"events":["push"]}'
    else
      emit '{"id":987654,"slug":"soleur-customer","permissions":{"actions":"write","administration":"read","checks":"write","contents":"write","issues":"write","members":"read","metadata":"read","pull_requests":"write"},"events":["issues","pull_request","push","workflow_run"]}'
    fi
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
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "--project" && "\${3:-}" == "soleur-github-app" ]]; then
  exit 0
fi
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "set" ]]; then
  if [[ "\${3:-}" == "CUSTOMER_GITHUB_APP_PRIVATE_KEY" ]]; then
    cat > "$CAPTURED_PEM"
    find "$MOCK_PEM_DIR" -name 'customer-app.pem' -exec stat -c '%a' {} \; > "$CAPTURED_MODE" 2>/dev/null || true
  fi
  exit 0
fi
exit 1
EOF
chmod +x "$MOCK_BIN/doppler"

T3_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage 2 --code valid-code-123 --apply-doppler >"$TMP/t3.out" 2>"$TMP/t3.err" || T3_RC=$?

check "T3a: Stage 2 exits 0 on mocked preflight + conversion + PEM-first Doppler + webhook align + GET /app verify + App-ID-last" test "$T3_RC" -eq 0
check "T3b: Stage 2 prints zero PEM bytes to stdout/stderr and passes zero secrets (JWT or webhook secret) on argv" bash -c "
  ! grep -qE 'BEGIN [A-Z ]*PRIVATE KEY' '$TMP/t3.out' '$TMP/t3.err' \
    && ! grep -qE 'Authorization: Bearer|eyJ[A-Za-z0-9_-]{10,}|ghwh-synth-tf-webhook-secret' '$MOCK_LOG' \
    && grep -q 'Authorization: Bearer eyJ' '$CAPTURED_AUTH' \
    && grep -q 'ghwh-synth-tf-webhook-secret-0123456789abcdef' '$CAPTURED_HOOK' \
    && grep -q 'id=987654' '$TMP/t3.out' \
    && grep -q 'slug=soleur-customer' '$TMP/t3.out'
"
check "T3c: Stage 2 aligns webhook secret via PATCH /app/hook/config with --disable --noproxy '*' and -K config" bash -c "
  grep -qE \"CURL --disable --noproxy \\\\* .* -X PATCH .*-K .* --data-binary @.*/hook-payload\\.json .*app/hook/config\" '$MOCK_LOG'
"
check "T3d: Stage 2 writes byte-exact PEM ONLY to soleur-github-app/prd (mode 600) BEFORE PATCH, and App ID to soleur/prd LAST" bash -c "
  cmp -s '$TMP/synth.pem' '$CAPTURED_PEM' \
    && [[ \"\$(cat '$CAPTURED_MODE')\" == '600' ]] \
    && grep -qE 'DOPPLER secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd --silent --no-interactive' '$MOCK_LOG' \
    && ! grep -qE 'DOPPLER secrets set CUSTOMER_GITHUB_APP_PRIVATE_KEY.*(--project[= ]soleur([[:space:]]|\$)|-p[= ]soleur([[:space:]]|\$))' '$MOCK_LOG' \
    && grep -qE 'DOPPLER secrets set CUSTOMER_GITHUB_APP_ID=987654 --project soleur --config prd --silent --no-interactive' '$MOCK_LOG' \
    && [[ \$(grep -n 'CUSTOMER_GITHUB_APP_PRIVATE_KEY' '$MOCK_LOG' | head -1 | cut -d: -f1) -lt \$(grep -n 'app/hook/config' '$MOCK_LOG' | head -1 | cut -d: -f1) ]] \
    && [[ \$(grep -n 'app/hook/config' '$MOCK_LOG' | head -1 | cut -d: -f1) -lt \$(grep -n 'CUSTOMER_GITHUB_APP_ID=987654' '$MOCK_LOG' | head -1 | cut -d: -f1) ]]
"
check "T3e: Stage 2 shreds/removes tmpfs PEM and workdir after verification" bash -c "test -z \"\$(ls -A '$MOCK_PEM_DIR')\""

# T4: Stage 2 fails loud on invalid conversion code and leaves zero tmpfs residue
T4_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage 2 --code bad-code-999 --allow-ephemeral-conversion >"$TMP/t4.out" 2>"$TMP/t4.err" || T4_RC=$?
check "T4: Stage 2 exits non-zero on bad conversion code and leaves zero tmpfs residue" bash -c "
  [[ '$T4_RC' -ne 0 ]] && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

# T5: Stage 2 fails loud on live GET /app permission mismatch and skips Doppler writes under --allow-ephemeral-conversion
: > "$MOCK_LOG"
T5_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_APP_DRIFT=1 \
  bash "$SUT" --stage 2 --code valid-code-123 --allow-ephemeral-conversion >"$TMP/t5.out" 2>"$TMP/t5.err" || T5_RC=$?
check "T5: Stage 2 exits non-zero on live GET /app permission mismatch, skips Doppler writes in ephemeral mode, and shreds tmpfs" bash -c "
  [[ '$T5_RC' -ne 0 ]] \
    && ! grep -q 'DOPPLER secrets set' '$MOCK_LOG' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]] && [[ "$TOTAL" -ge 10 ]]
