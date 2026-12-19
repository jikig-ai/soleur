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

cat > "$TMP/installation-fixture.json" <<'EOF'
{"id":123456789,"account":{"id":112233445,"login":"synth-account-login","type":"Organization"},"suspended_at":null,"synth_extra_field":"must-not-be-printed"}
EOF

cat > "$MOCK_BIN/curl" <<EOF
#!/usr/bin/env bash
printf 'CURL %s\n' "\$*" >> "$MOCK_LOG"
url=""
out_file=""
cfg_file=""
data_arg=""
write_out=""
prev=""
for a in "\$@"; do
  case "\$prev" in
    -o|--output) out_file="\$a" ;;
    -K|--config) cfg_file="\$a" ;;
    --data-binary) data_arg="\$a" ;;
    -w|--write-out) write_out="\$a" ;;
  esac
  case "\$a" in http*) url="\$a" ;; esac
  prev="\$a"
done
if [[ -n "\$cfg_file" && -f "\$cfg_file" ]]; then
  cat "\$cfg_file" >> "$CAPTURED_AUTH"
  work_dir="\$(dirname "\$cfg_file")"
  mode_file=""
  case "\$url" in
    */app/hook/config) mode_file="$TMP/captured-hook-modes.txt" ;;
    */app/installations/*) mode_file="$TMP/captured-installation-modes.txt" ;;
  esac
  if [[ -n "\$mode_file" ]]; then
    stat -c '%a' "\$work_dir" "\$work_dir/customer-app.pem" "\$cfg_file" >> "\$mode_file"
    if [[ "\$data_arg" == @* && -f "\${data_arg#@}" ]]; then
      stat -c '%a' "\${data_arg#@}" >> "\$mode_file"
    fi
  fi
fi
if [[ "\$data_arg" == @* && -f "\${data_arg#@}" ]]; then
  cp "\${data_arg#@}" "$CAPTURED_HOOK"
fi
response='{"message":"Not Found"}'
status=404
case "\$url" in
  */app-manifests/valid-code-123/conversions)
    response="\$(cat "$TMP/conversion-fixture.json")"
    status=200
    ;;
  */app/hook/config)
    hook_attempts=0
    if [[ -f "$TMP/hook-attempts" ]]; then hook_attempts="\$(cat "$TMP/hook-attempts")"; fi
    hook_attempts=\$((hook_attempts + 1))
    printf '%s\n' "\$hook_attempts" > "$TMP/hook-attempts"
    status="\${MOCK_HOOK_STATUS:-200}"
    response='{"url":"https://app.soleur.ai/api/webhooks/github-customer","content_type":"json"}'
    ;;
  */app/installations/*)
    status="\${MOCK_INSTALLATION_STATUS:-200}"
    case "\${MOCK_INSTALLATION_FIXTURE:-valid}" in
      valid) response="\$(cat "$TMP/installation-fixture.json")" ;;
      malformed) response='{not-json' ;;
      mismatch) response='{"id":987654321,"account":{"id":112233445,"login":"synth-mismatch-login","type":"Organization"},"suspended_at":null}' ;;
    esac
    ;;
  */app)
    status=200
    if [[ "\${MOCK_APP_DRIFT:-0}" == "1" ]]; then
      response='{"id":987654,"slug":"soleur-customer","permissions":{"administration":"write"},"events":["push"]}'
    else
      response='{"id":987654,"slug":"soleur-customer","permissions":{"actions":"write","administration":"read","checks":"write","contents":"write","issues":"write","members":"read","metadata":"read","pull_requests":"write"},"events":["issues","pull_request","push","workflow_run"]}'
    fi
    ;;
esac
if [[ -n "\$write_out" ]]; then
  if [[ -n "\$out_file" && "\$out_file" != "/dev/null" ]]; then
    printf '%s\n' "\$response" > "\$out_file"
  fi
  printf '%s' "\$status"
  exit 0
fi
if [[ -n "\$out_file" ]]; then printf '%s\n' "\$response" > "\$out_file"; else printf '%s\n' "\$response"; fi
if [[ "\$status" -ge 400 ]]; then exit 22; fi
EOF
chmod +x "$MOCK_BIN/curl"

cat > "$MOCK_BIN/doppler" <<EOF
#!/usr/bin/env bash
printf 'DOPPLER %s\n' "\$*" >> "$MOCK_LOG"
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "get" && "\${3:-}" == "CUSTOMER_GITHUB_APP_WEBHOOK_SECRET" ]]; then
  if [[ "\${MOCK_DOPPLER_FAIL_WEBHOOK:-0}" == "1" ]]; then exit 1; fi
  if [[ "\${MOCK_DOPPLER_WEBHOOK_EMPTY:-0}" != "1" ]]; then
    printf 'ghwh-synth-tf-webhook-secret-0123456789abcdef\n'
  fi
  exit 0
fi
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "get" && "\${3:-}" == "CUSTOMER_GITHUB_APP_PRIVATE_KEY" ]]; then
  if [[ "\${MOCK_DOPPLER_FAIL_PEM:-0}" == "1" ]]; then exit 1; fi
  if [[ "\${MOCK_DOPPLER_PEM_EMPTY:-0}" != "1" ]]; then cat "$TMP/synth.pem"; fi
  exit 0
fi
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "get" && "\${3:-}" == "CUSTOMER_GITHUB_APP_ID" ]]; then
  if [[ "\${MOCK_DOPPLER_FAIL_APP_ID:-0}" == "1" ]]; then exit 1; fi
  if [[ "\${MOCK_DOPPLER_APP_ID_EMPTY:-0}" != "1" ]]; then printf '987654\n'; fi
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

assert_no_synth_secrets() {
  ! grep -qE 'BEGIN [A-Z ]*PRIVATE KEY|Authorization: Bearer|eyJ[A-Za-z0-9_-]{10,}|ghwh-synth-tf-webhook-secret' "$@"
}

verify_customer_jwt() {
  python3 -I - "$CAPTURED_AUTH" "$TMP/synth.pem" "$TMP" <<'PY'
import base64, json, os, subprocess, sys
auth_path, pem_path, tmp_dir = sys.argv[1], sys.argv[2], sys.argv[3]
lines = [line.strip() for line in open(auth_path, encoding="utf-8") if line.strip()]
assert lines, "no curl auth config captured"
prefix = 'header = "Authorization: Bearer '
line = lines[-1]
assert line.startswith(prefix) and line.endswith('"'), "malformed captured auth config"
token = line[len(prefix):-1]
parts = token.split(".")
assert len(parts) == 3, "malformed JWT"
def decode(part):
    return base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))
header = json.loads(decode(parts[0]))
payload = json.loads(decode(parts[1]))
assert header == {"alg": "RS256", "typ": "JWT"}, header
assert payload.get("iss") == "987654", payload
assert isinstance(payload.get("iat"), int) and isinstance(payload.get("exp"), int), payload
assert payload["exp"] > payload["iat"], payload
pub_path = os.path.join(tmp_dir, "verify-customer-pub.pem")
sig_path = os.path.join(tmp_dir, "verify-customer-sig.bin")
data_path = os.path.join(tmp_dir, "verify-customer-data.bin")
subprocess.run(["openssl", "pkey", "-in", pem_path, "-pubout", "-out", pub_path], check=True, capture_output=True)
with open(sig_path, "wb") as fh:
    fh.write(decode(parts[2]))
with open(data_path, "wb") as fh:
    fh.write(f"{parts[0]}.{parts[1]}".encode("ascii"))
verified = subprocess.run(
    ["openssl", "dgst", "-sha256", "-verify", pub_path, "-signature", sig_path, data_path],
    capture_output=True,
)
assert verified.returncode == 0, verified.stderr.decode("utf-8", "replace")
PY
}

assert_hook_modes() {
  python3 -I - "$TMP/captured-hook-modes.txt" "$1" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
calls = int(sys.argv[2])
assert len(lines) == calls * 4, lines
for offset in range(0, len(lines), 4):
    assert lines[offset:offset + 4] == ["700", "600", "600", "600"], lines[offset:offset + 4]
PY
}

assert_installation_modes() {
  python3 -I - "$TMP/captured-installation-modes.txt" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
assert lines == ["700", "600", "600"], lines
PY
}

# T6: webhook-align is repeatable, uses only Doppler reads, keeps secrets off argv/output, and shreds 0700/0600 tmpfs files.
: > "$MOCK_LOG"
: > "$CAPTURED_AUTH"
: > "$CAPTURED_HOOK"
: > "$TMP/captured-hook-modes.txt"
rm -f "$TMP/hook-attempts"
T6A_RC=0
T6B_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage webhook-align >"$TMP/t6a.out" 2>"$TMP/t6a.err" || T6A_RC=$?
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage webhook-align >"$TMP/t6b.out" 2>"$TMP/t6b.err" || T6B_RC=$?
check "T6a: webhook-align succeeds on repeat invocation" bash -c "[[ '$T6A_RC' -eq 0 && '$T6B_RC' -eq 0 ]]"
check "T6b: webhook-align keeps PEM, webhook secret, and JWT off argv/stdout/stderr" assert_no_synth_secrets \
  "$TMP/t6a.out" "$TMP/t6a.err" "$TMP/t6b.out" "$TMP/t6b.err" "$MOCK_LOG"
check "T6c: webhook-align positive controls capture auth and secret only in 0600 files" bash -c "
  grep -q 'Authorization: Bearer eyJ' '$CAPTURED_AUTH' \
    && grep -q 'ghwh-synth-tf-webhook-secret-0123456789abcdef' '$CAPTURED_HOOK'
"
check "T6d: webhook-align mints a valid RS256 JWT for the customer App ID" verify_customer_jwt
check "T6e: webhook-align uses 0700 workdir and 0600 PEM/curl-config/hook-payload" assert_hook_modes 2
check "T6f: webhook-align reads the exact Doppler projects and never converts or writes Doppler" bash -c "
  grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd --plain' '$MOCK_LOG' \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_WEBHOOK_SECRET --project soleur --config prd --plain' '$MOCK_LOG' \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_ID --project soleur --config prd --plain' '$MOCK_LOG' \
    && ! grep -q 'DOPPLER secrets set' '$MOCK_LOG' \
    && ! grep -q 'app-manifests' '$MOCK_LOG'
"
check "T6g: webhook-align repeats one idempotent PATCH per invocation and shreds tmpfs" bash -c "
  [[ \$(grep -c 'CURL .*app/hook/config' '$MOCK_LOG') -eq 2 ]] \
    && grep -q 'app/hook/config' '$MOCK_LOG' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

# T7/T8: only 401 propagation failures retry, with a hard three-attempt ceiling; every error shreds.
: > "$MOCK_LOG"
: > "$CAPTURED_AUTH"
rm -f "$TMP/hook-attempts"
T7_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_HOOK_STATUS=401 \
  bash "$SUT" --stage webhook-align >"$TMP/t7.out" 2>"$TMP/t7.err" || T7_RC=$?
check "T7a: persistent webhook 401 stops after exactly three attempts and shreds on error" bash -c "
  [[ '$T7_RC' -ne 0 ]] \
    && [[ \$(grep -c 'CURL .*app/hook/config' '$MOCK_LOG') -eq 3 ]] \
    && [[ \$(cat '$TMP/hook-attempts') -eq 3 ]] \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T7b: persistent webhook 401 fails loud without leaking secrets" bash -c "
  grep -q '401' '$TMP/t7.err' && grep -q '3 attempts' '$TMP/t7.err'
"
check "T7c: persistent webhook 401 keeps secrets off argv/stdout/stderr" assert_no_synth_secrets \
  "$TMP/t7.out" "$TMP/t7.err" "$MOCK_LOG"

: > "$MOCK_LOG"
rm -f "$TMP/hook-attempts"
T8_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_HOOK_STATUS=500 \
  bash "$SUT" --stage webhook-align >"$TMP/t8.out" 2>"$TMP/t8.err" || T8_RC=$?
check "T8a: non-401 webhook failure is not retried and shreds tmpfs" bash -c "
  [[ '$T8_RC' -ne 0 ]] \
    && [[ \$(grep -c 'CURL .*app/hook/config' '$MOCK_LOG') -eq 1 ]] \
    && [[ \$(cat '$TMP/hook-attempts') -eq 1 ]] \
    && grep -q '500' '$TMP/t8.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T8b: non-401 webhook failure keeps secrets off argv/stdout/stderr" assert_no_synth_secrets \
  "$TMP/t8.out" "$TMP/t8.err" "$MOCK_LOG"

# T9: either credential-read failure refuses before any GitHub write and cleans the early EXIT trap.
: > "$MOCK_LOG"
T9A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_FAIL_WEBHOOK=1 \
  bash "$SUT" --stage webhook-align >"$TMP/t9a.out" 2>"$TMP/t9a.err" || T9A_RC=$?
check "T9a: webhook-secret Doppler read failure refuses before PATCH and shreds" bash -c "
  [[ '$T9A_RC' -ne 0 ]] && ! grep -q 'CURL ' '$MOCK_LOG' \
    && grep -q 'CUSTOMER_GITHUB_APP_WEBHOOK_SECRET' '$TMP/t9a.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T9b: webhook-secret read failure emits no secret material" assert_no_synth_secrets \
  "$TMP/t9a.out" "$TMP/t9a.err" "$MOCK_LOG"

: > "$MOCK_LOG"
T9C_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_FAIL_PEM=1 \
  bash "$SUT" --stage webhook-align >"$TMP/t9c.out" 2>"$TMP/t9c.err" || T9C_RC=$?
check "T9c: private-key Doppler read failure refuses before PATCH and shreds" bash -c "
  [[ '$T9C_RC' -ne 0 ]] && ! grep -q 'CURL ' '$MOCK_LOG' \
    && grep -q 'CUSTOMER_GITHUB_APP_PRIVATE_KEY' '$TMP/t9c.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T9d: private-key read failure emits no secret material" assert_no_synth_secrets \
  "$TMP/t9c.out" "$TMP/t9c.err" "$MOCK_LOG"

# T10: resolve-binding uses the customer JWT and exact installation URL, and prints only three approved fields.
: > "$MOCK_LOG"
: > "$CAPTURED_AUTH"
: > "$TMP/captured-installation-modes.txt"
T10_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage resolve-binding 123456789 >"$TMP/t10.out" 2>"$TMP/t10.err" || T10_RC=$?
check "T10a: resolve-binding succeeds with exact non-secret output and no stderr" bash -c "
  [[ '$T10_RC' -eq 0 ]] && test ! -s '$TMP/t10.err' \
    && printf 'account.id=112233445\naccount.type=Organization\nsuspended_at=null\n' | cmp - '$TMP/t10.out'
"
check "T10b: resolve-binding keeps PEM and JWT off argv/stdout/stderr" assert_no_synth_secrets \
  "$TMP/t10.out" "$TMP/t10.err" "$MOCK_LOG"
check "T10c: resolve-binding omits account login and all unapproved fields" bash -c "
  ! grep -qE 'synth-account-login|synth_extra_field|must-not-be-printed' '$TMP/t10.out' '$TMP/t10.err'
"
check "T10d: resolve-binding mints the correct customer JWT" verify_customer_jwt
check "T10e: resolve-binding uses 0700 workdir and 0600 PEM/curl-config" assert_installation_modes
check "T10f: resolve-binding reads customer credentials and calls the exact installation URL without writes" bash -c "
  grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd --plain' '$MOCK_LOG' \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_ID --project soleur --config prd --plain' '$MOCK_LOG' \
    && grep -q 'CURL .*app/installations/123456789' '$MOCK_LOG' \
    && ! grep -q 'CUSTOMER_GITHUB_APP_WEBHOOK_SECRET' '$MOCK_LOG' \
    && ! grep -q 'DOPPLER secrets set' '$MOCK_LOG' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

# T11: exactly one canonical positive safe-integer installation id is required before any Doppler/network access.
: > "$MOCK_LOG"
T11_MISSING_RC=0
T11_EXTRA_RC=0
T11_ZERO_RC=0
T11_NEGATIVE_RC=0
T11_UNSAFE_RC=0
T11_MALFORMED_RC=0
bash "$SUT" --stage resolve-binding >"$TMP/t11-missing.out" 2>"$TMP/t11-missing.err" || T11_MISSING_RC=$?
bash "$SUT" --stage resolve-binding 123456789 987654321 >"$TMP/t11-extra.out" 2>"$TMP/t11-extra.err" || T11_EXTRA_RC=$?
bash "$SUT" --stage resolve-binding 0 >"$TMP/t11-zero.out" 2>"$TMP/t11-zero.err" || T11_ZERO_RC=$?
bash "$SUT" --stage resolve-binding -1 >"$TMP/t11-negative.out" 2>"$TMP/t11-negative.err" || T11_NEGATIVE_RC=$?
bash "$SUT" --stage resolve-binding 9007199054740992 >"$TMP/t11-unsafe.out" 2>"$TMP/t11-unsafe.err" || T11_UNSAFE_RC=$?
bash "$SUT" --stage resolve-binding 12x >"$TMP/t11-malformed.out" 2>"$TMP/t11-malformed.err" || T11_MALFORMED_RC=$?
check "T11: resolve-binding rejects missing/extra/zero/negative/unsafe/malformed ids before Doppler or curl" bash -c "
  [[ '$T11_MISSING_RC' -ne 0 && '$T11_EXTRA_RC' -ne 0 && '$T11_ZERO_RC' -ne 0 ]] \
    && [[ '$T11_NEGATIVE_RC' -ne 0 && '$T11_UNSAFE_RC' -ne 0 && '$T11_MALFORMED_RC' -ne 0 ]] \
    && test ! -s '$MOCK_LOG' && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

# T12: malformed JSON and a top-level installation id mismatch fail closed and shred.
: > "$MOCK_LOG"
T12A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_INSTALLATION_FIXTURE=malformed \
  bash "$SUT" --stage resolve-binding 123456789 >"$TMP/t12a.out" 2>"$TMP/t12a.err" || T12A_RC=$?
check "T12a: malformed installation JSON refuses after the GET and shreds without leaking" bash -c "
  [[ '$T12A_RC' -ne 0 ]] && grep -q 'app/installations/123456789' '$MOCK_LOG' \
    && test ! -s '$TMP/t12a.out' && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T12b: malformed installation JSON emits no secret material" assert_no_synth_secrets \
  "$TMP/t12a.out" "$TMP/t12a.err" "$MOCK_LOG"

: > "$MOCK_LOG"
T12C_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_INSTALLATION_FIXTURE=mismatch \
  bash "$SUT" --stage resolve-binding 123456789 >"$TMP/t12c.out" 2>"$TMP/t12c.err" || T12C_RC=$?
check "T12c: mismatched top-level installation id refuses and shreds without printing account data" bash -c "
  [[ '$T12C_RC' -ne 0 ]] && grep -q 'app/installations/123456789' '$MOCK_LOG' \
    && test ! -s '$TMP/t12c.out' \
    && ! grep -qE 'synth-mismatch-login|112233445' '$TMP/t12c.out' '$TMP/t12c.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T12d: mismatched installation JSON emits no secret material" assert_no_synth_secrets \
  "$TMP/t12c.out" "$TMP/t12c.err" "$MOCK_LOG"

# T13: missing App ID or PEM is refused before curl, with cleanup on every path.
: > "$MOCK_LOG"
T13A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_APP_ID_EMPTY=1 \
  bash "$SUT" --stage resolve-binding 123456789 >"$TMP/t13a.out" 2>"$TMP/t13a.err" || T13A_RC=$?
check "T13a: missing customer App ID refuses before GET and shreds" bash -c "
  [[ '$T13A_RC' -ne 0 ]] \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_ID --project soleur --config prd --plain' '$MOCK_LOG' \
    && ! grep -q 'CURL ' '$MOCK_LOG' && grep -q 'CUSTOMER_GITHUB_APP_ID' '$TMP/t13a.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

: > "$MOCK_LOG"
T13B_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_PEM_EMPTY=1 \
  bash "$SUT" --stage resolve-binding 123456789 >"$TMP/t13b.out" 2>"$TMP/t13b.err" || T13B_RC=$?
check "T13b: missing customer PEM refuses before GET and shreds" bash -c "
  [[ '$T13B_RC' -ne 0 ]] \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd --plain' '$MOCK_LOG' \
    && ! grep -q 'CURL ' '$MOCK_LOG' && grep -q 'CUSTOMER_GITHUB_APP_PRIVATE_KEY' '$TMP/t13b.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T13c: missing Doppler material emits no secret material" assert_no_synth_secrets \
  "$TMP/t13a.out" "$TMP/t13a.err" "$TMP/t13b.out" "$TMP/t13b.err" "$MOCK_LOG"

echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]] && [[ "$TOTAL" -ge 10 ]]
