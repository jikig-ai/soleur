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
      user) response='{"id":123456789,"account":{"id":770001,"login":"synth-solo-founder","type":"User"},"suspended_at":null}' ;;
      org_partner) response='{"id":123456789,"account":{"id":770001,"login":"synth-partner-org","type":"Organization"},"suspended_at":null}' ;;
      suspended) response='{"id":123456789,"account":{"id":770001,"login":"synth-partner-org","type":"Organization"},"suspended_at":"2026-12-21T00:00:00Z"}' ;;
      malformed) response='{not-json' ;;
      mismatch) response='{"id":987654321,"account":{"id":770001,"login":"synth-mismatch-login","type":"Organization"},"suspended_at":null}' ;;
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
if [[ "\${1:-}" == "secrets" && "\${2:-}" == "get" && "\${3:-}" == "CUSTOMER_GITHUB_APP_BINDINGS" ]]; then
  if [[ "\${MOCK_DOPPLER_FAIL_BINDINGS:-0}" == "1" ]]; then
    echo "doppler-internal-secret-770001-must-not-leak" >&2
    exit 1
  fi
  python3 -I - "\${MOCK_DOPPLER_BINDINGS_RAW:-}" <<'PYDOP'
import json, sys
raw = sys.argv[1]
sys.stdout.write(json.dumps({"CUSTOMER_GITHUB_APP_BINDINGS": {"computed": raw}}))
PYDOP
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
bash "$SUT" --stage resolve-binding 9007199254740992 >"$TMP/t11-unsafe.out" 2>"$TMP/t11-unsafe.err" || T11_UNSAFE_RC=$?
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

# ---------------------------------------------------------------------------
# T14–T20: --stage verify-binding (Gate-A pre-activation verifier, #14422)
# ---------------------------------------------------------------------------
VB_REG="$TMP/vb-register.md"
cat > "$VB_REG" <<'EOF'
---
title: "fixture"
---

## Executed Customer DPAs (Append-Only)

| Record ID | Customer Slug (no personal name) | Legal Entity & Jurisdiction | DPA Version / SHA-256 | Principal Agreement Ref | AI Inference Mode | Signed Date | Counter-Signed Date | Art. 30(2) Record | Status | Notes |
|---|---|---|---|---|---|---|---|---|---|---|
| DPA-2026-001 | synth-partner-a | Synth A SAS (FR) | v1 | DPA-A | ZDR | 2026-12-21 | 2026-12-21 | P-4 | dpa-signed | partner 1 |
| DPA-2026-002 | synth-partner-b | Synth B Ltd (UK) | v1 | DPA-B | BYOK | 2026-12-21 | 2026-12-21 | P-4 | active | partner 2 |
| DPA-2026-003 | synth-partner-c | Synth C GmbH (DE) | v1 | DPA-C | ZDR | 2026-12-21 | 2026-12-21 | P-4 | terminated-deletion-pending | offboarding |

## Status Values
EOF

VB_BIND_EMPTY="$TMP/vb-bind-empty.json"
printf '[]\n' > "$VB_BIND_EMPTY"
VB_BIND_ONE="$TMP/vb-bind-one.json"
printf '["DPA-2026-001"]\n' > "$VB_BIND_ONE"
VB_BIND_TWO="$TMP/vb-bind-two.json"
printf '["DPA-2026-001","DPA-2026-002"]\n' > "$VB_BIND_TWO"

assert_vb_neutral() {
  ! grep -qE '770001|770002|770099|145963795|123456789|synth-partner-org|synth-solo-founder|synth-mismatch-login|doppler-internal-secret' "$@"
}

# T14: live Organization check via real keyed Doppler --json envelope (unpinned + pinned + extra_uncommitted_count)
: > "$MOCK_LOG"
T14A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  MOCK_INSTALLATION_FIXTURE=org_partner \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001},"DPA-2026-099":{"account_id":770099}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --installation-id 123456789 \
    --register "$VB_REG" --bindings "$VB_BIND_ONE" --require-committed >"$TMP/t14a.out" 2>"$TMP/t14a.err" || T14A_RC=$?
check "T14a: verify-binding live Organization (unpinned) succeeds via keyed Doppler --json envelope with neutral output" bash -c "
  [[ '$T14A_RC' -eq 0 ]] && test ! -s '$TMP/t14a.err' \
    && grep -q '^verify_binding=ok$' '$TMP/t14a.out' \
    && grep -q '^committed=yes$' '$TMP/t14a.out' \
    && grep -q '^extra_uncommitted_count=1$' '$TMP/t14a.out' \
    && grep -q '^installation_match=unpinned_ok$' '$TMP/t14a.out' \
    && grep -q '^account_type=Organization$' '$TMP/t14a.out' \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_BINDINGS --project soleur --config prd --json' '$MOCK_LOG' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T14b: verify-binding stdout/stderr are strictly neutral (no account_id, installation_id, login, or secrets)" bash -c "
  ! grep -qE 'BEGIN [A-Z ]*PRIVATE KEY|Authorization: Bearer|eyJ[A-Za-z0-9_-]{10,}|ghwh-synth-tf-webhook-secret' '$TMP/t14a.out' '$TMP/t14a.err' '$MOCK_LOG' \
    && ! grep -qE '770001|770099|123456789|synth-partner-org|account_id' '$TMP/t14a.out' '$TMP/t14a.err'
"

# T15: live User check emits CLO L2 stdout warning and pinned_ok match
T15_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  MOCK_INSTALLATION_FIXTURE=user \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001,"installation_id":123456789}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --installation-id 123456789 \
    --register "$VB_REG" --bindings "$VB_BIND_ONE" >"$TMP/t15.out" 2>"$TMP/t15.err" || T15_RC=$?
check "T15: verify-binding live User (pinned) prints pinned_ok + CLO L2 stdout warning and keeps output neutral" bash -c "
  [[ '$T15_RC' -eq 0 ]] && test ! -s '$TMP/t15.err' \
    && grep -q '^installation_match=pinned_ok$' '$TMP/t15.out' \
    && grep -q '^account_type=User$' '$TMP/t15.out' \
    && grep -q 'CLO Ruling L2' '$TMP/t15.out' \
    && ! grep -qE '770001|123456789|synth-solo-founder|account_id' '$TMP/t15.out' '$TMP/t15.err'
"

# T16: --pre-install skips Tier-B PEM read and curl, reports pending_pr, and refuses pinned Doppler entry
: > "$MOCK_LOG"
T16A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install \
    --register "$VB_REG" --bindings "$VB_BIND_EMPTY" >"$TMP/t16a.out" 2>"$TMP/t16a.err" || T16A_RC=$?
check "T16a: --pre-install succeeds without reading Tier-B PEM or calling GitHub" bash -c "
  [[ '$T16A_RC' -eq 0 ]] && test ! -s '$TMP/t16a.err' \
    && grep -q '^committed=pending_pr$' '$TMP/t16a.out' \
    && grep -q '^live_installation_check=skipped_pre_install$' '$TMP/t16a.out' \
    && ! grep -q 'CUSTOMER_GITHUB_APP_PRIVATE_KEY' '$MOCK_LOG' \
    && ! grep -q 'CURL ' '$MOCK_LOG'
"
T16B_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001,"installation_id":123456789}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install \
    --register "$VB_REG" --bindings "$VB_BIND_EMPTY" >"$TMP/t16b.out" 2>"$TMP/t16b.err" || T16B_RC=$?
check "T16b: --pre-install fails closed if Doppler entry already pins installation_id" test "$T16B_RC" -ne 0

# T17: CLI mutual exclusion and cross-stage flag refusal (exit 2)
T17_BOTH_RC=0; T17_NEITHER_RC=0; T17_CROSS_RC=0
bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install --installation-id 123 >/dev/null 2>&1 || T17_BOTH_RC=$?
bash "$SUT" --stage verify-binding --record-id DPA-2026-001 >/dev/null 2>&1 || T17_NEITHER_RC=$?
bash "$SUT" --stage resolve-binding --record-id DPA-2026-001 123 >/dev/null 2>&1 || T17_CROSS_RC=$?
check "T17: verify-binding enforces mutually exclusive --pre-install/--installation-id and rejects cross-stage flags (rc=2)" bash -c "
  [[ '$T17_BOTH_RC' -eq 2 && '$T17_NEITHER_RC' -eq 2 && '$T17_CROSS_RC' -eq 2 ]]
"

# T18: whole-map Doppler rejections via --bindings-json-file (newline, CR, >65536, dup keys, NaN, bool, float, unsafe int, dogfood collision, missing sibling)
write_vb_file() {
  python3 -I - "$1" "$2" <<'PYW'
import sys
with open(sys.argv[1], "wb") as fh:
    fh.write(sys.argv[2].encode("utf-8"))
PYW
}
VB_NL="$TMP/vb-nl.json"; printf '{"DPA-2026-001":\n{"account_id":770001}}' > "$VB_NL"
VB_CR="$TMP/vb-cr.json"; printf '{"DPA-2026-001":{"account_id":770001}}\r' > "$VB_CR"
VB_BIG="$TMP/vb-big.json"; python3 -I - "$VB_BIG" <<'PYB'
import sys
with open(sys.argv[1], "wb") as fh:
    fh.write(('{"DPA-2026-001":{"account_id":770001},"X":"' + "a" * 65540 + '"}').encode("utf-8"))
PYB
VB_DUP="$TMP/vb-dup.json"; write_vb_file "$VB_DUP" '{"DPA-2026-001":{"account_id":770001},"DPA-2026-001":{"account_id":770002}}'
VB_NAN="$TMP/vb-nan.json"; write_vb_file "$VB_NAN" '{"DPA-2026-001":{"account_id":NaN}}'
VB_BOOL="$TMP/vb-bool.json"; write_vb_file "$VB_BOOL" '{"DPA-2026-001":{"account_id":true}}'
VB_FLOAT="$TMP/vb-float.json"; write_vb_file "$VB_FLOAT" '{"DPA-2026-001":{"account_id":770001.5}}'
VB_UNSAFE="$TMP/vb-unsafe.json"; write_vb_file "$VB_UNSAFE" '{"DPA-2026-001":{"account_id":9007199254740992}}'
VB_DOGFOOD="$TMP/vb-dogfood.json"; write_vb_file "$VB_DOGFOOD" '{"DPA-2026-001":{"account_id":145963795}}'
VB_DUP_ACC="$TMP/vb-dup-acc.json"; write_vb_file "$VB_DUP_ACC" '{"DPA-2026-001":{"account_id":770001},"DPA-2026-002":{"account_id":770001}}'
VB_MISS_SIB="$TMP/vb-miss-sib.json"; write_vb_file "$VB_MISS_SIB" '{"DPA-2026-001":{"account_id":770001}}'

T18_OK=1
for bad_file in "$VB_NL" "$VB_CR" "$VB_BIG" "$VB_DUP" "$VB_NAN" "$VB_BOOL" "$VB_FLOAT" "$VB_UNSAFE" "$VB_DOGFOOD" "$VB_DUP_ACC"; do
  rc=0
  BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install \
    --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$bad_file" >"$TMP/t18.out" 2>"$TMP/t18.err" || rc=$?
  if [[ "$rc" -eq 0 ]] || ! assert_vb_neutral "$TMP/t18.out" "$TMP/t18.err"; then
    T18_OK=0
  fi
done
rc=0
BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" --bindings-json-file "$VB_MISS_SIB" >"$TMP/t18s.out" 2>"$TMP/t18s.err" || rc=$?
if [[ "$rc" -eq 0 ]]; then T18_OK=0; fi
check "T18: verify-binding rejects newline/CR/oversized/dup-key/NaN/bool/float/unsafe-int/dogfood/dup-account/missing-sibling neutrally" test "$T18_OK" -eq 1

# T19: verify-binding rejects non-admissible DPA status, pinned mismatch, suspended install, response id mismatch, and HTTP 404 neutrally
T19_TERM_RC=0; T19_PIN_RC=0; T19_SUSP_RC=0; T19_IDMIS_RC=0; T19_404_RC=0
BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" bash "$SUT" --stage verify-binding --record-id DPA-2026-003 --pre-install \
  --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_MISS_SIB" >"$TMP/t19a.out" 2>"$TMP/t19a.err" || T19_TERM_RC=$?
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" MOCK_INSTALLATION_FIXTURE=org_partner \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001,"installation_id":999999}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --installation-id 123456789 \
  --register "$VB_REG" --bindings "$VB_BIND_ONE" >"$TMP/t19b.out" 2>"$TMP/t19b.err" || T19_PIN_RC=$?
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" MOCK_INSTALLATION_FIXTURE=suspended \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --installation-id 123456789 \
  --register "$VB_REG" --bindings "$VB_BIND_ONE" >"$TMP/t19c.out" 2>"$TMP/t19c.err" || T19_SUSP_RC=$?
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" MOCK_INSTALLATION_FIXTURE=mismatch \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --installation-id 123456789 \
  --register "$VB_REG" --bindings "$VB_BIND_ONE" >"$TMP/t19d.out" 2>"$TMP/t19d.err" || T19_IDMIS_RC=$?
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" MOCK_INSTALLATION_STATUS=404 \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --installation-id 123456789 \
  --register "$VB_REG" --bindings "$VB_BIND_ONE" >"$TMP/t19e.out" 2>"$TMP/t19e.err" || T19_404_RC=$?

check "T19: verify-binding rejects terminated DPA, pinned mismatch, suspended install, id mismatch, and HTTP 404 with neutral stderr and shredded tmpfs" bash -c "
  [[ '$T19_TERM_RC' -ne 0 && '$T19_PIN_RC' -ne 0 && '$T19_SUSP_RC' -ne 0 && '$T19_IDMIS_RC' -ne 0 && '$T19_404_RC' -ne 0 ]] \
    && grep -q '/app/installations/<redacted>' '$TMP/t19e.err' \
    && ! grep -qE '770001|123456789|synth-partner-org|synth-mismatch-login' '$TMP/t19a.out' '$TMP/t19a.err' '$TMP/t19b.out' '$TMP/t19b.err' '$TMP/t19c.out' '$TMP/t19c.err' '$TMP/t19d.out' '$TMP/t19d.err' '$TMP/t19e.out' '$TMP/t19e.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]] && [[ "$TOTAL" -ge 48 ]]
