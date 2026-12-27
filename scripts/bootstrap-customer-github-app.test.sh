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

# Instrument self-test (ADR-193): invoke check() directly in main shell and prove PASS/FAIL/TOTAL move, then reset.
check "self-pass" true >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 0 || "$TOTAL" -ne 1 ]]; then
  printf 'FATAL: test instrument self-test (pass) failed\n' >&2
  exit 1
fi
check "self-fail" false >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 || "$TOTAL" -ne 2 ]]; then
  printf 'FATAL: test instrument self-test (fail) failed\n' >&2
  exit 1
fi
PASS=0
FAIL=0
TOTAL=0

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

echo "=== bootstrap-customer-github-app.test.sh ==="

check "T1: script exists and passes bash -n syntax check" bash -c "test -f '$SUT' && bash -n '$SUT'"

TMP="$(mktemp -d)"
assert_fixture_dir "$TMP"
SERVER_PID=""
cleanup() {
  if [[ -n "${SERVER_PID:-}" ]]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  assert_fixture_dir "$TMP"
  rm -rf -- "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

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

# T2b: Refuses untrusted --domain on Stage 2, path-traversal --code (.), missing --apply-doppler, xtrace (-x & SHELLOPTS=xtrace), and must-PASS SHELLOPTS=braceexpand
check "T2b: Stage 2 refuses untrusted --domain, --code ., missing --apply-doppler, and xtrace (-x & SHELLOPTS=xtrace); SHELLOPTS=braceexpand passes" bash -c "
  ! bash '$SUT' --stage 2 --domain evil.example.com --code valid-code-123 --apply-doppler >/dev/null 2>&1 \
    && ! bash '$SUT' --stage 2 --code .. --apply-doppler >/dev/null 2>&1 \
    && ! bash '$SUT' --stage 2 --code valid-code-123 >/dev/null 2>&1 \
    && { rc1=0; bash -x '$SUT' --stage 1 --domain app.soleur.ai --out '$TMP/xtrace.html' >/dev/null 2>&1 || rc1=\$?; [[ \$rc1 -eq 78 ]]; } \
    && { rc2=0; env SHELLOPTS=xtrace bash '$SUT' --stage 1 --domain app.soleur.ai --out '$TMP/xtrace2.html' >/dev/null 2>&1 || rc2=\$?; [[ \$rc2 -eq 78 ]]; } \
    && env SHELLOPTS=braceexpand bash '$SUT' --stage 1 --domain app.soleur.ai --out '$TMP/brace.html' >/dev/null 2>&1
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
hdr_file=""
cfg_file=""
data_arg=""
write_out=""
prev=""
for a in "\$@"; do
  case "\$prev" in
    -o|--output) out_file="\$a" ;;
    -D|--dump-header) hdr_file="\$a" ;;
    -K|--config) cfg_file="\$a" ;;
    --data-binary) data_arg="\$a" ;;
    -w|--write-out) write_out="\$a" ;;
  esac
  case "\$a" in http*) url="\$a" ;; esac
  prev="\$a"
done
if [[ "\$cfg_file" == "-" ]]; then
  cat >> "$CAPTURED_AUTH"
  work_dir=""
  if [[ -n "\$out_file" && "\$out_file" != "/dev/null" ]]; then
    work_dir="\$(dirname "\$out_file")"
  elif [[ "\$data_arg" == @* && -f "\${data_arg#@}" ]]; then
    work_dir="\$(dirname "\${data_arg#@}")"
  elif [[ -n "\$hdr_file" ]]; then
    work_dir="\$(dirname "\$hdr_file")"
  fi
  if [[ -n "\$work_dir" && -d "\$work_dir" ]]; then
    if [[ -e "\$work_dir/curl-auth.cfg" ]]; then
      echo "ERROR: unexpected curl-auth.cfg present on tmpfs" >&2
      exit 99
    fi
    mode_file=""
    case "\$url" in
      */app/hook/config) mode_file="$TMP/captured-hook-modes.txt" ;;
      */app/installations/*) mode_file="$TMP/captured-installation-modes.txt" ;;
    esac
    if [[ -n "\$mode_file" ]]; then
      stat -c '%a' "\$work_dir" "\$work_dir/customer-app.pem" >> "\$mode_file"
      if [[ "\$data_arg" == @* && -f "\${data_arg#@}" ]]; then
        stat -c '%a' "\${data_arg#@}" >> "\$mode_file"
      fi
    fi
  fi
elif [[ -n "\$cfg_file" && -f "\$cfg_file" ]]; then
  cat "\$cfg_file" >> "$CAPTURED_AUTH"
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
      user) response='{"id":123456789,"account":{"id":770001,"login":"synth-solo-founder","type":"User"},"repository_selection":"selected","suspended_at":null}' ;;
      user_all_repos) response='{"id":123456789,"account":{"id":770001,"login":"synth-solo-founder","type":"User"},"repository_selection":"all","suspended_at":null}' ;;
      org_partner) response='{"id":123456789,"account":{"id":770001,"login":"synth-partner-org","type":"Organization"},"repository_selection":"selected","suspended_at":null}' ;;
      wrong_account) response='{"id":123456789,"account":{"id":779999,"login":"synth-wrong-org","type":"Organization"},"repository_selection":"selected","suspended_at":null}' ;;
      suspended) response='{"id":123456789,"account":{"id":770001,"login":"synth-partner-org","type":"Organization"},"repository_selection":"selected","suspended_at":"2026-12-21T00:00:00Z"}' ;;
      malformed) response='{not-json' ;;
      mismatch) response='{"id":987654321,"account":{"id":770001,"login":"synth-mismatch-login","type":"Organization"},"repository_selection":"selected","suspended_at":null}' ;;
    esac
    ;;
  */app)
    status="\${MOCK_APP_HTTP:-200}"
    app_id="\${MOCK_APP_ID:-987654}"
    app_slug="\${MOCK_APP_SLUG:-soleur-customer}"
    if [[ "\${MOCK_APP_DRIFT:-0}" == "1" ]]; then
      response="{\"id\":\${app_id},\"slug\":\"\${app_slug}\",\"permissions\":{\"administration\":\"write\"},\"events\":[\"push\"]}"
    else
      response="{\"id\":\${app_id},\"slug\":\"\${app_slug}\",\"permissions\":{\"actions\":\"write\",\"administration\":\"read\",\"checks\":\"write\",\"contents\":\"write\",\"issues\":\"write\",\"members\":\"read\",\"metadata\":\"read\",\"pull_requests\":\"write\"},\"events\":[\"issues\",\"pull_request\",\"push\",\"workflow_run\"]}"
    fi
    ;;
esac
if [[ -n "\$hdr_file" ]]; then
  printf 'HTTP/1.1 %s OK\r\nContent-Type: application/json\r\n\r\n' "\$status" > "\$hdr_file"
fi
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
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
check "T3c: Stage 2 aligns webhook secret via PATCH /app/hook/config with --disable --noproxy '*' and bc_curl --config -" bash -c "
  grep -qE \"CURL --disable --noproxy \\\\* .*--data-binary @.*/hook-payload\\.json.*-X PATCH.*app/hook/config --config -\" '$MOCK_LOG' \
    || grep -qE \"CURL --disable --noproxy \\\\* .*-X PATCH.*--data-binary @.*/hook-payload\\.json.*app/hook/config --config -\" '$MOCK_LOG'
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage 2 --code bad-code-999 --allow-ephemeral-conversion >"$TMP/t4.out" 2>"$TMP/t4.err" || T4_RC=$?
check "T4: Stage 2 exits non-zero on bad conversion code and leaves zero tmpfs residue" bash -c "
  [[ '$T4_RC' -ne 0 ]] && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

# T5: Stage 2 fails loud on live GET /app permission mismatch and skips Doppler writes under --allow-ephemeral-conversion
: > "$MOCK_LOG"
T5_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_APP_DRIFT=1 \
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
assert len(lines) == calls * 3, lines
for offset in range(0, len(lines), 3):
    assert lines[offset:offset + 3] == ["700", "600", "600"], lines[offset:offset + 3]
PY
}

assert_installation_modes() {
  python3 -I - "$TMP/captured-installation-modes.txt" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
assert lines == ["700", "600"], lines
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage webhook-align >"$TMP/t6a.out" 2>"$TMP/t6a.err" || T6A_RC=$?
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  bash "$SUT" --stage webhook-align >"$TMP/t6b.out" 2>"$TMP/t6b.err" || T6B_RC=$?
check "T6a: webhook-align succeeds on repeat invocation" bash -c "[[ '$T6A_RC' -eq 0 && '$T6B_RC' -eq 0 ]]"
check "T6b: webhook-align keeps PEM, webhook secret, and JWT off argv/stdout/stderr" assert_no_synth_secrets \
  "$TMP/t6a.out" "$TMP/t6a.err" "$TMP/t6b.out" "$TMP/t6b.err" "$MOCK_LOG"
check "T6c: webhook-align positive controls capture auth and secret only in 0600 files" bash -c "
  grep -q 'Authorization: Bearer eyJ' '$CAPTURED_AUTH' \
    && grep -q 'ghwh-synth-tf-webhook-secret-0123456789abcdef' '$CAPTURED_HOOK'
"
check "T6d: webhook-align mints a valid RS256 JWT for the customer App ID" verify_customer_jwt
check "T6e: webhook-align uses 0700 workdir and 0600 PEM/hook-payload (no curl-auth.cfg)" assert_hook_modes 2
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_HOOK_STATUS=401 \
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_HOOK_STATUS=500 \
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_FAIL_WEBHOOK=1 \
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_FAIL_PEM=1 \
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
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
check "T10e: resolve-binding uses 0700 workdir and 0600 PEM (no curl-auth.cfg)" assert_installation_modes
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_INSTALLATION_FIXTURE=malformed \
  bash "$SUT" --stage resolve-binding 123456789 >"$TMP/t12a.out" 2>"$TMP/t12a.err" || T12A_RC=$?
check "T12a: malformed installation JSON refuses after the GET and shreds without leaking" bash -c "
  [[ '$T12A_RC' -ne 0 ]] && grep -q 'app/installations/123456789' '$MOCK_LOG' \
    && test ! -s '$TMP/t12a.out' && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T12b: malformed installation JSON emits no secret material" assert_no_synth_secrets \
  "$TMP/t12a.out" "$TMP/t12a.err" "$MOCK_LOG"

: > "$MOCK_LOG"
T12C_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_INSTALLATION_FIXTURE=mismatch \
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
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_APP_ID_EMPTY=1 \
  bash "$SUT" --stage resolve-binding 123456789 >"$TMP/t13a.out" 2>"$TMP/t13a.err" || T13A_RC=$?
check "T13a: missing customer App ID refuses before GET and shreds" bash -c "
  [[ '$T13A_RC' -ne 0 ]] \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_ID --project soleur --config prd --plain' '$MOCK_LOG' \
    && ! grep -q 'CURL ' '$MOCK_LOG' && grep -q 'CUSTOMER_GITHUB_APP_ID' '$TMP/t13a.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

: > "$MOCK_LOG"
T13B_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 MOCK_DOPPLER_PEM_EMPTY=1 \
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
| DPA-2025-001 | synth-partner-a | Synth A SAS (FR) | v0 | DPA-A0 | ZDR | 2025-12-21 | 2025-12-21 | P-4 | superseded | renewed by DPA-2026-001 |

## Status Values
EOF

VB_BIND_EMPTY="$TMP/vb-bind-empty.json"
printf '[]\n' > "$VB_BIND_EMPTY"
VB_BIND_ONE="$TMP/vb-bind-one.json"
printf '["DPA-2026-001"]\n' > "$VB_BIND_ONE"
VB_BIND_TWO="$TMP/vb-bind-two.json"
printf '["DPA-2026-001","DPA-2026-002"]\n' > "$VB_BIND_TWO"
VB_BIND_BAD_SIB="$TMP/vb-bind-bad-sib.json"
printf '["DPA-2026-001","DPA-2026-003"]\n' > "$VB_BIND_BAD_SIB"
VB_REG_MALFORMED="$TMP/vb-register-malformed.md"
printf '## Wrong Heading\n' > "$VB_REG_MALFORMED"

write_vb_file() {
  python3 -I - "$1" "$2" <<'PYW'
import sys
with open(sys.argv[1], "wb") as fh:
    fh.write(sys.argv[2].encode("utf-8"))
PYW
}

check_vb_reject() {
  local label="$1"
  local want_rc="$2"
  local want_err="$3"
  shift 3
  local rc=0
  local out_f="$TMP/vb-case.out"
  local err_f="$TMP/vb-case.err"
  : > "$out_f"; : > "$err_f"
  PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
    bash "$SUT" --stage verify-binding "$@" >"$out_f" 2>"$err_f" || rc=$?
  WANT_ERR="$want_err" check "$label" bash -c "
    [[ '$rc' -eq '$want_rc' ]] \
      && test ! -s '$out_f' \
      && grep -qF -- \"\$WANT_ERR\" '$err_f' \
      && ! grep -qE '770001|770002|770003|770099|779999|880001|999999|145963795|123456789|synth-partner-org|synth-solo-founder|synth-mismatch-login|synth-wrong-org|doppler-internal-secret|BEGIN [A-Z ]*PRIVATE KEY' '$out_f' '$err_f' \
      && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
  "
}

# T14: live Organization check via real keyed Doppler --json envelope (unpinned + extra_uncommitted_count)
: > "$MOCK_LOG"
T14A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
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
    && grep -q '^repository_selection=selected$' '$TMP/t14a.out' \
    && grep -qF 'DOPPLER secrets get CUSTOMER_GITHUB_APP_BINDINGS --project soleur --config prd --json' '$MOCK_LOG' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
check "T14b: verify-binding stdout/stderr are strictly neutral (no account_id, installation_id, login, or secrets)" bash -c "
  ! grep -qE 'BEGIN [A-Z ]*PRIVATE KEY|Authorization: Bearer|eyJ[A-Za-z0-9_-]{10,}|ghwh-synth-tf-webhook-secret' '$TMP/t14a.out' '$TMP/t14a.err' '$MOCK_LOG' \
    && ! grep -qE '770001|770099|123456789|synth-partner-org|account_id' '$TMP/t14a.out' '$TMP/t14a.err'
"

# T14c: positive control for --bindings-json-file without Doppler
VB_GOOD_FILE="$TMP/vb-good.json"
write_vb_file "$VB_GOOD_FILE" '{"DPA-2026-001":{"account_id":770001}}'
: > "$MOCK_LOG"
T14C_RC=0
BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install \
  --register "$VB_REG" --bindings "$VB_BIND_ONE" --bindings-json-file "$VB_GOOD_FILE" --require-committed \
  >"$TMP/t14c.out" 2>"$TMP/t14c.err" || T14C_RC=$?
check "T14c: --bindings-json-file positive control passes without Doppler and shreds tmpfs" bash -c "
  [[ '$T14C_RC' -eq 0 ]] && test ! -s '$TMP/t14c.err' \
    && grep -q '^verify_binding=ok$' '$TMP/t14c.out' \
    && grep -q '^committed=yes$' '$TMP/t14c.out' \
    && grep -q '^clo_l2_notice=' '$TMP/t14c.out' \
    && test ! -s '$MOCK_LOG' && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

# T15: live User check emits structured CLO L2 stdout warning and pinned_ok match; User+all repos fails closed
T15_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  MOCK_INSTALLATION_FIXTURE=user \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001,"installation_id":123456789}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --installation-id 123456789 \
    --register "$VB_REG" --bindings "$VB_BIND_ONE" >"$TMP/t15.out" 2>"$TMP/t15.err" || T15_RC=$?
check "T15a: verify-binding live User (pinned, selected repos) prints pinned_ok + structured clo_l2_warning neutrally" bash -c "
  [[ '$T15_RC' -eq 0 ]] && test ! -s '$TMP/t15.err' \
    && grep -q '^installation_match=pinned_ok$' '$TMP/t15.out' \
    && grep -q '^account_type=User$' '$TMP/t15.out' \
    && grep -q '^repository_selection=selected$' '$TMP/t15.out' \
    && grep -q '^clo_l2_warning=.*non-waivable Doppler Inc Art\. 28(3) DPA.*BEFORE writing' '$TMP/t15.out' \
    && ! grep -qE '770001|123456789|synth-solo-founder' '$TMP/t15.out' '$TMP/t15.err'
"
MOCK_INSTALLATION_FIXTURE=user_all_repos \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  check_vb_reject "T15b: verify-binding rejects User installation with repository_selection=all (CLO L2)" 1 \
    "CLO Ruling L2 requires repository_selection=selected for User accounts" \
    --record-id DPA-2026-001 --installation-id 123456789 --register "$VB_REG" --bindings "$VB_BIND_ONE"

# T16: --pre-install skips Tier-B PEM read and curl, emits clo_l2_notice, reports pending_pr, and refuses pinned Doppler entry
: > "$MOCK_LOG"
T16A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install \
    --register "$VB_REG" --bindings "$VB_BIND_EMPTY" >"$TMP/t16a.out" 2>"$TMP/t16a.err" || T16A_RC=$?
check "T16a: --pre-install succeeds without reading Tier-B PEM or calling GitHub and emits clo_l2_notice" bash -c "
  [[ '$T16A_RC' -eq 0 ]] && test ! -s '$TMP/t16a.err' \
    && grep -q '^committed=pending_pr$' '$TMP/t16a.out' \
    && grep -q '^live_installation_check=skipped_pre_install$' '$TMP/t16a.out' \
    && grep -q '^clo_l2_notice=' '$TMP/t16a.out' \
    && ! grep -q 'CUSTOMER_GITHUB_APP_PRIVATE_KEY' '$MOCK_LOG' \
    && ! grep -q 'CURL ' '$MOCK_LOG'
"
MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001,"installation_id":123456789}}' \
  check_vb_reject "T16b: --pre-install fails closed if Doppler entry already pins installation_id" 1 \
    "already pins installation_id" \
    --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY"

# T17: CLI mutual exclusion, empty option values (per-flag stderr), and cross-stage flag refusal (exit 2)
T17_BOTH_RC=0; T17_NEITHER_RC=0; T17_CROSS_RC=0
bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install --installation-id 123 >/dev/null 2>&1 || T17_BOTH_RC=$?
bash "$SUT" --stage verify-binding --record-id DPA-2026-001 >/dev/null 2>&1 || T17_NEITHER_RC=$?
bash "$SUT" --stage resolve-binding --record-id DPA-2026-001 123 >/dev/null 2>&1 || T17_CROSS_RC=$?
check "T17a: verify-binding enforces mutual exclusion and rejects cross-stage flags (rc=2)" bash -c "
  [[ '$T17_BOTH_RC' -eq 2 && '$T17_NEITHER_RC' -eq 2 && '$T17_CROSS_RC' -eq 2 ]]
"
check_vb_reject "T17b: rejects empty --bindings-json-file value (rc=2)" 2 "--bindings-json-file requires a non-empty value" \
  --record-id DPA-2026-001 --pre-install --bindings-json-file ""
check_vb_reject "T17c: rejects empty --installation-id value (rc=2)" 2 "--installation-id requires a non-empty value" \
  --record-id DPA-2026-001 --pre-install --installation-id ""
check_vb_reject "T17d: rejects empty --register value (rc=2)" 2 "--register requires a non-empty value" \
  --record-id DPA-2026-001 --pre-install --register ""
check_vb_reject "T17e: rejects empty --bindings value (rc=2)" 2 "--bindings requires a non-empty value" \
  --record-id DPA-2026-001 --pre-install --bindings ""
check_vb_reject "T17f: rejects empty --record-id value (rc=2)" 2 "--record-id requires a non-empty value" \
  --record-id "" --pre-install
check_vb_reject "T17g: rejects empty --supersedes value (rc=2)" 2 "--supersedes requires a non-empty value" \
  --record-id DPA-2026-001 --pre-install --supersedes ""

# T18: granular whole-map Doppler rejections via --bindings-json-file (exact stderr + neutrality + tmpfs)
VB_NL="$TMP/vb-nl.json"; printf '{"DPA-2026-001":\n{"account_id":770001}}' > "$VB_NL"
VB_CR="$TMP/vb-cr.json"; printf '{"DPA-2026-001":{"account_id":770001}}\r' > "$VB_CR"
VB_BIG="$TMP/vb-big.json"; python3 -I - "$VB_BIG" <<'PYB'
import json, sys
# Valid schema entries exceeding 65536 bytes so ONLY MAX_CHARS causes rejection.
entries = {"DPA-2026-001": {"account_id": 770001}}
for idx in range(1, 2000):
    entries[f"DPA-2026-{idx + 1000:04d}"] = {"account_id": 800000 + idx}
raw = json.dumps(entries, separators=(",", ":"))
assert len(raw) > 65536
with open(sys.argv[1], "wb") as fh:
    fh.write(raw.encode("utf-8"))
PYB
VB_DUP="$TMP/vb-dup.json"; write_vb_file "$VB_DUP" '{"DPA-2026-001":{"account_id":770001},"DPA-2026-001":{"account_id":770002}}'
VB_NAN="$TMP/vb-nan.json"; write_vb_file "$VB_NAN" '{"DPA-2026-001":{"account_id":NaN}}'
VB_BOOL="$TMP/vb-bool.json"; write_vb_file "$VB_BOOL" '{"DPA-2026-001":{"account_id":true}}'
VB_FLOAT="$TMP/vb-float.json"; write_vb_file "$VB_FLOAT" '{"DPA-2026-001":{"account_id":770001.5}}'
VB_UNSAFE="$TMP/vb-unsafe.json"; write_vb_file "$VB_UNSAFE" '{"DPA-2026-001":{"account_id":9007199254740992}}'
VB_DOGFOOD="$TMP/vb-dogfood.json"; write_vb_file "$VB_DOGFOOD" '{"DPA-2026-001":{"account_id":145963795}}'
VB_DUP_ACC="$TMP/vb-dup-acc.json"; write_vb_file "$VB_DUP_ACC" '{"DPA-2026-001":{"account_id":770001},"DPA-2026-002":{"account_id":770001}}'
VB_DUP_INST="$TMP/vb-dup-inst.json"; write_vb_file "$VB_DUP_INST" '{"DPA-2026-001":{"account_id":770001,"installation_id":880001},"DPA-2026-002":{"account_id":770002,"installation_id":880001}}'
VB_FORBIDDEN="$TMP/vb-forbidden.json"; write_vb_file "$VB_FORBIDDEN" '{"DPA-2026-001":{"account_id":770001},"__proto__":{"account_id":770002}}'
VB_EXTRA_KEY="$TMP/vb-extra-key.json"; write_vb_file "$VB_EXTRA_KEY" '{"DPA-2026-001":{"account_id":770001,"unexpected":1}}'
VB_CASE_DUP="$TMP/vb-case-dup.json"; write_vb_file "$VB_CASE_DUP" '{"DPA-2026-001":{"account_id":770001},"dpa-2026-001":{"account_id":770002}}'
VB_ESC_NL="$TMP/vb-esc-nl.json"; write_vb_file "$VB_ESC_NL" '{"DPA-2026-001":{"account_id":770001},"DPA-2026-002\n":{"account_id":770002}}'
VB_SYMLINK="$TMP/vb-symlink.json"; ln -s "$VB_GOOD_FILE" "$VB_SYMLINK"
VB_MISS_SIB="$TMP/vb-miss-sib.json"; write_vb_file "$VB_MISS_SIB" '{"DPA-2026-001":{"account_id":770001}}'
VB_TERM_KEY="$TMP/vb-term-key.json"; write_vb_file "$VB_TERM_KEY" '{"DPA-2026-001":{"account_id":770001},"DPA-2026-003":{"account_id":770003}}'
VB_TERM_KEY_LOWER="$TMP/vb-term-key-lower.json"; write_vb_file "$VB_TERM_KEY_LOWER" '{"DPA-2026-001":{"account_id":770001},"dpa-2026-003":{"account_id":770003}}'
VB_SUP_UNDECLARED="$TMP/vb-sup-undeclared.json"; write_vb_file "$VB_SUP_UNDECLARED" '{"DPA-2026-001":{"account_id":770001},"DPA-2025-001":{"account_id":770001}}'
VB_SUP_SIB_COLLIDE="$TMP/vb-sup-sib-collide.json"; write_vb_file "$VB_SUP_SIB_COLLIDE" '{"DPA-2026-001":{"account_id":770001},"DPA-2025-001":{"account_id":770001,"installation_id":880001},"DPA-2026-002":{"account_id":770002,"installation_id":880001}}'
VB_TERM_TARGET="$TMP/vb-term-target.json"; write_vb_file "$VB_TERM_TARGET" '{"DPA-2026-003":{"account_id":770003}}'

check_vb_reject "T18a: rejects newline in CUSTOMER_GITHUB_APP_BINDINGS" 1 "compact single-line JSON" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_NL"
check_vb_reject "T18b: rejects CR in CUSTOMER_GITHUB_APP_BINDINGS" 1 "compact single-line JSON" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_CR"
check_vb_reject "T18c: rejects oversized valid-schema CUSTOMER_GITHUB_APP_BINDINGS (>65536)" 1 "exceeds maximum permitted length" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_BIG"
check_vb_reject "T18d: rejects duplicate JSON keys" 1 "duplicate JSON keys" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_DUP"
check_vb_reject "T18e: rejects NaN constant" 1 "malformed JSON" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_NAN"
check_vb_reject "T18f: rejects boolean account_id" 1 "account_id must be a positive safe integer" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_BOOL"
check_vb_reject "T18g: rejects float account_id" 1 "account_id must be a positive safe integer" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_FLOAT"
check_vb_reject "T18h: rejects unsafe integer account_id (9007199254740992)" 1 "account_id must be a positive safe integer" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_UNSAFE"
check_vb_reject "T18i: rejects dogfood account_id collision" 1 "collides with DOGFOOD_ACCOUNT_IDS" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_DOGFOOD"
check_vb_reject "T18j: rejects duplicate account_id across entries" 1 "duplicate account_id across entries" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_DUP_ACC"
check_vb_reject "T18k: rejects duplicate installation_id across entries" 1 "duplicate installation_id across entries" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_DUP_INST"
check_vb_reject "T18l: rejects forbidden __proto__ key" 1 "forbidden JSON key" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_FORBIDDEN"
check_vb_reject "T18m: rejects unexpected extra key in entry" 1 "missing or unexpected keys" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_EXTRA_KEY"
check_vb_reject "T18n: rejects case-insensitive duplicate Record ID keys" 1 "case-insensitive duplicate Record ID keys" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_CASE_DUP"
check_vb_reject "T18o: rejects JSON-escaped trailing newline Record ID key (\\Z anchor)" 1 "invalid Record ID key" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_ESC_NL"
check_vb_reject "T18p: rejects symlinked --bindings-json-file via O_NOFOLLOW" 1 "cannot be opened as a regular non-symlink file" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_SYMLINK"
check_vb_reject "T18q: rejects missing already-committed sibling record" 1 "already-committed Gate-A Record ID is missing" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_TWO" --bindings-json-file "$VB_MISS_SIB"
check_vb_reject "T18r: rejects terminated DPA key lingering in Doppler" 1 "still contains a terminated DPA Record ID" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_ONE" --bindings-json-file "$VB_TERM_KEY"
check_vb_reject "T18s: rejects undeclared superseded DPA key in Doppler" 1 "undeclared superseded DPA Record ID" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_ONE" --bindings-json-file "$VB_SUP_UNDECLARED"
check_vb_reject "T18t: rejects case-variant terminated DPA key lingering in Doppler" 1 "still contains a terminated DPA Record ID" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_ONE" --bindings-json-file "$VB_TERM_KEY_LOWER"

# T19: granular register, commitment, Doppler-failure, supersession, and live-GitHub rejections
check_vb_reject "T19a: rejects non-admissible target DPA status even when Doppler has key" 1 "admissible status check" \
  --record-id DPA-2026-003 --pre-install --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_TERM_TARGET"
check_vb_reject "T19b: rejects uncommitted target when --require-committed is set" 1 "not yet committed" \
  --record-id DPA-2026-001 --pre-install --require-committed --register "$VB_REG" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_GOOD_FILE"
check_vb_reject "T19c: rejects committed sibling failing assert-parity" 1 "parity check" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG" --bindings "$VB_BIND_BAD_SIB" --bindings-json-file "$VB_GOOD_FILE"
check_vb_reject "T19d: propagates guard exit 2 on malformed register" 2 "::error::customer-dpa-register-guard:" \
  --record-id DPA-2026-001 --pre-install --register "$VB_REG_MALFORMED" --bindings "$VB_BIND_EMPTY" --bindings-json-file "$VB_GOOD_FILE"

T19E_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" MOCK_DOPPLER_FAIL_BINDINGS=1 \
  bash "$SUT" --stage verify-binding --record-id DPA-2026-001 --pre-install \
    --register "$VB_REG" --bindings "$VB_BIND_ONE" >"$TMP/t19e-dop.out" 2>"$TMP/t19e-dop.err" || T19E_RC=$?
check "T19e: Doppler failure emits single clean error line without leaking Doppler stderr and shreds tmpfs" bash -c "
  [[ '$T19E_RC' -eq 1 ]] && test ! -s '$TMP/t19e-dop.out' \
    && [[ \$(wc -l < '$TMP/t19e-dop.err') -eq 1 ]] \
    && grep -qF 'cannot read CUSTOMER_GITHUB_APP_BINDINGS from soleur/prd' '$TMP/t19e-dop.err' \
    && ! grep -q 'doppler-internal-secret' '$TMP/t19e-dop.err' \
    && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"

MOCK_INSTALLATION_FIXTURE=org_partner \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001,"installation_id":999999}}' \
  check_vb_reject "T19f: rejects pinned installation_id mismatch" 1 "does not match pinned installation_id" \
    --record-id DPA-2026-001 --installation-id 123456789 --register "$VB_REG" --bindings "$VB_BIND_ONE"
MOCK_INSTALLATION_FIXTURE=org_partner \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001},"DPA-2026-002":{"account_id":770002,"installation_id":123456789}}' \
  check_vb_reject "T19g: rejects unpinned installation_id colliding with sibling pinned installation_id" 1 "collides with a sibling entry" \
    --record-id DPA-2026-001 --installation-id 123456789 --register "$VB_REG" --bindings "$VB_BIND_TWO"
MOCK_INSTALLATION_FIXTURE=wrong_account \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  check_vb_reject "T19h: rejects live GitHub account.id mismatch" 1 "account.id does not match CUSTOMER_GITHUB_APP_BINDINGS" \
    --record-id DPA-2026-001 --installation-id 123456789 --register "$VB_REG" --bindings "$VB_BIND_ONE"
MOCK_INSTALLATION_FIXTURE=suspended \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  check_vb_reject "T19i: rejects suspended installation" 1 "installation is suspended" \
    --record-id DPA-2026-001 --installation-id 123456789 --register "$VB_REG" --bindings "$VB_BIND_ONE"
MOCK_INSTALLATION_FIXTURE=mismatch \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  check_vb_reject "T19j: rejects top-level response id mismatch" 1 "top-level installation id mismatch" \
    --record-id DPA-2026-001 --installation-id 123456789 --register "$VB_REG" --bindings "$VB_BIND_ONE"
MOCK_INSTALLATION_STATUS=404 \
  MOCK_DOPPLER_BINDINGS_RAW='{"DPA-2026-001":{"account_id":770001}}' \
  check_vb_reject "T19k: rejects HTTP 404 with redacted URL stderr" 1 "/app/installations/<redacted>" \
    --record-id DPA-2026-001 --installation-id 123456789 --register "$VB_REG" --bindings "$VB_BIND_ONE"

# T20: DPA supersession (--supersedes) zero-downtime transition positive & negative controls
T20A_RC=0
BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" bash "$SUT" --stage verify-binding \
  --record-id DPA-2026-001 --supersedes DPA-2025-001 --pre-install --require-committed \
  --register "$VB_REG" --bindings "$VB_BIND_ONE" --bindings-json-file "$VB_SUP_UNDECLARED" \
  >"$TMP/t20a.out" 2>"$TMP/t20a.err" || T20A_RC=$?
check "T20a: --supersedes allows overlapping account_id when old record is superseded and removed from git" bash -c "
  [[ '$T20A_RC' -eq 0 ]] && test ! -s '$TMP/t20a.err' \
    && grep -q '^verify_binding=ok$' '$TMP/t20a.out' \
    && grep -q '^extra_uncommitted_count=0$' '$TMP/t20a.out'
"
check_vb_reject "T20b: --supersedes refuses when named old record is not status superseded" 1 "does not have status 'superseded'" \
  --record-id DPA-2026-001 --supersedes DPA-2026-002 --pre-install \
  --register "$VB_REG" --bindings "$VB_BIND_ONE" --bindings-json-file "$VB_GOOD_FILE"
check_vb_reject "T20c: --supersedes refuses pinned installation_id colliding with a sibling active entry" 1 "collides with a sibling entry" \
  --record-id DPA-2026-001 --supersedes DPA-2025-001 --pre-install \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" --bindings-json-file "$VB_SUP_SIB_COLLIDE"

# ---------------------------------------------------------------------------
# T21–T36: Real loopback HTTP server + stateful Doppler for #14426 (PEM
# rotation), hardened webhook-align / S4 / partition scanner, and #14430
# (operator-controlled audited customer webhook redelivery).
# ---------------------------------------------------------------------------
openssl genrsa 2048 2>/dev/null > "$TMP/synth-key-a.pem"
openssl genrsa 2048 2>/dev/null > "$TMP/synth-key-b.pem"
openssl genrsa 2048 2>/dev/null > "$TMP/synth-key-c.pem"

spki_fp() {
  openssl pkey -in "$1" -pubout -outform DER 2>/dev/null | openssl dgst -sha256 -binary | base64 | tr -d '\r\n'
}
FP_A="$(spki_fp "$TMP/synth-key-a.pem")"
FP_B="$(spki_fp "$TMP/synth-key-b.pem")"
FP_C="$(spki_fp "$TMP/synth-key-c.pem")"

LOOP_BIN="$TMP/loop-bin"
mkdir -p "$LOOP_BIN"
LOOP_DOPPLER_STATE="$TMP/loop-doppler.json"
LOOP_SERVER_STATE="$TMP/loop-server.json"
LOOP_SERVER_LOG="$TMP/loop-server.jsonl"
LOOP_PORT_FILE="$TMP/loop-port.txt"
: > "$LOOP_SERVER_LOG"

cat > "$TMP/loop_doppler.py" <<'PY'
import json, sys

state_path = sys.argv[1]
args = sys.argv[2:]
state = json.load(open(state_path, "r", encoding="utf-8"))

def save():
    json.dump(state, open(state_path, "w", encoding="utf-8"))

def parse_pc(argv):
    proj = cfg = ""
    i = 0
    while i < len(argv):
        if argv[i] in ("-p", "--project") and i + 1 < len(argv):
            proj = argv[i + 1]; i += 2
        elif argv[i] in ("-c", "--config") and i + 1 < len(argv):
            cfg = argv[i + 1]; i += 2
        else:
            i += 1
    return proj, cfg

if len(args) >= 2 and args[0] == "configs" and args[1] == "tokens":
    proj, cfg = parse_pc(args[2:])
    key = f"{proj}/{cfg}"
    if state.get("fail_tokens") == key:
        sys.exit(1)
    if key in state.get("tokens_raw", {}):
        sys.stdout.write(state["tokens_raw"][key])
        sys.exit(0)
    toks = state.get("tokens", {}).get(key, [])
    sys.stdout.write(json.dumps(toks))
    sys.exit(0)

if len(args) >= 1 and args[0] == "secrets":
    if "--only-names" in args:
        proj, cfg = parse_pc(args[1:])
        key = f"{proj}/{cfg}"
        if state.get("fail_only_names") == key:
            sys.exit(1)
        if key in state.get("only_names_raw", {}):
            sys.stdout.write(state["only_names_raw"][key])
            sys.exit(0)
        names = state.get("secrets", {}).get(key, {})
        if "--json" in args:
            sys.stdout.write(json.dumps({k: {} for k in names}))
        else:
            sys.stdout.write("\n".join(names.keys()) + "\n")
        sys.exit(0)

    if len(args) >= 3 and args[1] == "get":
        name = args[2]
        proj, cfg = parse_pc(args[3:])
        key = f"{proj}/{cfg}"
        lag = state.get("read_lag", {}).get(f"{key}/{name}", [])
        if lag:
            val = lag.pop(0)
            save()
            if val == "__FAIL__":
                sys.exit(1)
        else:
            if state.get("fail_get") == f"{key}/{name}":
                sys.exit(1)
            val = state.get("secrets", {}).get(key, {}).get(name)
            if val is None:
                sys.exit(1)
        if "--json" in args:
            sys.stdout.write(json.dumps({name: {"computed": val}}))
        else:
            sys.stdout.write(val)
        sys.exit(0)

    if len(args) >= 3 and args[1] == "set":
        target = args[2]
        proj, cfg = parse_pc(args[3:])
        key = f"{proj}/{cfg}"
        if state.get("fail_set") == f"{key}/{target}":
            sys.exit(1)
        if "=" in target:
            name, val = target.split("=", 1)
        else:
            name = target
            val = sys.stdin.read()
        state.setdefault("secrets", {}).setdefault(key, {})[name] = val
        save()
        sys.exit(0)

    if len(args) >= 3 and args[1] == "delete":
        name = args[2]
        proj, cfg = parse_pc(args[3:])
        key = f"{proj}/{cfg}"
        if state.get("fail_delete") == f"{key}/{name}":
            sys.exit(1)
        state.setdefault("secrets", {}).setdefault(key, {}).pop(name, None)
        save()
        sys.exit(0)

sys.stderr.write(f"unexpected mock doppler call: {args}\n")
sys.exit(1)
PY

cat > "$LOOP_BIN/doppler" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
exec python3 -I "$MOCK_LOOP_DOPPLER_PY" "$MOCK_LOOP_DOPPLER_STATE" "$@"
EOF
chmod +x "$LOOP_BIN/doppler"

cat > "$TMP/loop_server.py" <<'EOF'
import base64
import http.server
import json
import os
import subprocess
import sys
import urllib.parse

STATE_PATH = sys.argv[1]
LOG_PATH = sys.argv[2]
PORT_PATH = sys.argv[3]
KEY_A_PATH = sys.argv[4]
KEY_B_PATH = sys.argv[5]
KEY_C_PATH = sys.argv[6]
PUB_DIR = sys.argv[7]
os.makedirs(PUB_DIR, exist_ok=True)

PUB_FILES = {}
for label, path in (("A", KEY_A_PATH), ("B", KEY_B_PATH), ("C", KEY_C_PATH)):
    pub = os.path.join(PUB_DIR, f"{label}.pub")
    subprocess.run(["openssl", "pkey", "-in", path, "-pubout", "-out", pub], check=True, capture_output=True)
    PUB_FILES[label] = pub

def load_state():
    return json.load(open(STATE_PATH, "r", encoding="utf-8"))

def save_state(st):
    json.dump(st, open(STATE_PATH, "w", encoding="utf-8"))

def log_req(entry):
    with open(LOG_PATH, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(entry) + "\n")

def identify_jwt_signer(auth):
    if not auth or not auth.startswith("Bearer "):
        return None
    tok = auth[7:].strip()
    parts = tok.split(".")
    if len(parts) != 3:
        return None
    def dec(p):
        return base64.urlsafe_b64decode(p + "=" * (-len(p) % 4))
    try:
        sig = dec(parts[2])
    except Exception:
        return None
    signing_input = f"{parts[0]}.{parts[1]}".encode("ascii")
    for label, pub in PUB_FILES.items():
        sig_f = os.path.join(PUB_DIR, "sig.bin")
        dat_f = os.path.join(PUB_DIR, "dat.bin")
        open(sig_f, "wb").write(sig)
        open(dat_f, "wb").write(signing_input)
        r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", pub, "-signature", sig_f, dat_f], capture_output=True)
        if r.returncode == 0:
            return label
    return "UNKNOWN"

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body="", headers=None):
        self.send_response(code)
        if headers:
            for k, v in headers.items():
                self.send_header(k, v)
        if isinstance(body, (dict, list)):
            raw = json.dumps(body).encode("utf-8")
            self.send_header("Content-Type", "application/json")
        else:
            raw = body.encode("utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        if raw:
            self.wfile.write(raw)

    def do_GET(self):
        auth = self.headers.get("Authorization")
        signer = identify_jwt_signer(auth)
        st = load_state()
        parsed = urllib.parse.urlsplit(self.path)
        qs = urllib.parse.parse_qs(parsed.query)
        log_req({"method": "GET", "path": parsed.path, "query": parsed.query, "signer": signer})
        if signer is None:
            return self._send(400, {"error": "missing_jwt"})

        if parsed.path == "/app":
            q = st.get("app_status_queue", {}).get(signer)
            if q:
                code = q.pop(0) if len(q) > 1 else q[0]
                st["app_status_queue"][signer] = q
                save_state(st)
                if code != 200:
                    return self._send(code, {"message": f"status {code}"})
                return self._send(200, st["app"])
            if signer in st.get("revoked_keys", []):
                return self._send(401, {"message": "Bad credentials"})
            if signer not in st.get("accepted_keys", ["A", "B"]):
                return self._send(401, {"message": "Bad credentials"})
            return self._send(200, st["app"])

        if parsed.path == "/app/installations":
            if signer in st.get("revoked_keys", []):
                return self._send(401, {"message": "Bad credentials"})
            inst_list_status = st.get("installations_list_status", 200)
            if inst_list_status != 200:
                return self._send(inst_list_status, {"message": f"status {inst_list_status}"})
            return self._send(200, st.get("installations_list", []))

        if parsed.path.startswith("/app/installations/"):
            iid = parsed.path.rsplit("/", 1)[-1]
            if st.get("inst_global_status"):
                code = st["inst_global_status"]
                hdrs = st.get("inst_global_headers", {})
                return self._send(code, {"message": f"global {code}"}, hdrs)
            resp = st.get("installations", {}).get(iid)
            if resp is None:
                return self._send(404, {"message": "Not Found"})
            return self._send(resp.get("status", 200), resp.get("body", {}), resp.get("headers"))

        if parsed.path == "/app/hook/deliveries":
            cursor = qs.get("cursor", ["1"])[0]
            if st.get("delivery_global_status"):
                return self._send(st["delivery_global_status"], {"message": "delivery status"}, st.get("delivery_global_headers"))
            if st.get("infinite_pages"):
                n = int(cursor)
                nxt = f'<{st["api_base"]}/app/hook/deliveries?per_page=100&cursor={n + 1}>; rel="next"'
                item = {"id": 10000 + n, "guid": f"g-{n}", "delivered_at": "2026-12-24T03:30:00Z", "redelivery": False, "status": "500", "status_code": 500, "event": "push", "action": None, "installation_id": 5001, "repository_id": 8801}
                return self._send(200, [item], {"Link": nxt})
            pages = st.get("delivery_pages", {})
            items = pages.get(cursor, [])
            headers = {}
            nxt = st.get("delivery_next_links", {}).get(cursor)
            if nxt:
                headers["Link"] = nxt
            return self._send(200, items, headers)

        return self._send(404, {"message": "unknown"})

    def do_POST(self):
        auth = self.headers.get("Authorization")
        signer = identify_jwt_signer(auth)
        st = load_state()
        parsed = urllib.parse.urlsplit(self.path)
        log_req({"method": "POST", "path": parsed.path, "signer": signer})
        if signer is None:
            return self._send(400, {"error": "missing_jwt"})
        if parsed.path.startswith("/app/hook/deliveries/") and parsed.path.endswith("/attempts"):
            did = parsed.path.split("/")[-2]
            st.setdefault("redelivered_ids", []).append(did)
            q = st.get("post_status_by_id", {}).get(did)
            if q:
                code = q.pop(0) if len(q) > 1 else q[0]
                st["post_status_by_id"][did] = q
            else:
                code = st.get("post_default_status", 202)
            save_state(st)
            hdrs = {"Retry-After": "30"} if code == 429 else None
            return self._send(code, "" if code == 202 else {"message": f"code {code}"}, hdrs)
        return self._send(404, {"message": "unknown"})

    def do_PATCH(self):
        auth = self.headers.get("Authorization")
        signer = identify_jwt_signer(auth)
        st = load_state()
        parsed = urllib.parse.urlsplit(self.path)
        log_req({"method": "PATCH", "path": parsed.path, "signer": signer})
        if signer is None:
            return self._send(400, {"error": "missing_jwt"})
        return self._send(st.get("patch_status", 200), {"url": "https://app.soleur.ai/api/webhooks/github-customer"})

server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
tmp_p = PORT_PATH + ".tmp"
open(tmp_p, "w", encoding="utf-8").write(str(server.server_address[1]))
os.replace(tmp_p, PORT_PATH)
server.serve_forever()
EOF

python3 -I "$TMP/loop_server.py" "$LOOP_SERVER_STATE" "$LOOP_SERVER_LOG" "$LOOP_PORT_FILE" \
  "$TMP/synth-key-a.pem" "$TMP/synth-key-b.pem" "$TMP/synth-key-c.pem" "$TMP/loop-pubs" &
SERVER_PID=$!
for _ in $(seq 1 50); do
  [[ -s "$LOOP_PORT_FILE" ]] && break
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    printf 'FATAL: loop mock server exited prematurely\n' >&2
    exit 1
  fi
  sleep 0.05
done
LOOP_PORT="$(cat "$LOOP_PORT_FILE")"
LOOP_API_BASE="http://127.0.0.1:${LOOP_PORT}"

init_loop_state() {
  python3 -I - "$LOOP_DOPPLER_STATE" "$LOOP_SERVER_STATE" "$TMP/synth-key-a.pem" "$LOOP_API_BASE" "$1" <<'PY'
import json, sys
dop_path, srv_path, key_a_path, api_base, mode = sys.argv[1:6]
key_a = open(key_a_path, "r", encoding="utf-8").read()
dop = {
    "secrets": {
        "soleur/prd": {
            "CUSTOMER_GITHUB_APP_ID": "987654",
            "CUSTOMER_GITHUB_APP_WEBHOOK_SECRET": "ghwh-synth-tf-webhook-secret-0123456789abcdef",
            "CUSTOMER_GITHUB_APP_BINDINGS": '{"DPA-2026-001":{"account_id":770001,"installation_id":5001},"DPA-2026-002":{"account_id":770002}}',
        },
        "soleur-github-app/prd": {
            "CUSTOMER_GITHUB_APP_PRIVATE_KEY": key_a,
        },
        "soleur-github-app/prd_retired": {},
    },
    "tokens": {
        "soleur-github-app/prd_retired": [],
    },
}
srv = {
    "api_base": api_base,
    "app": {"id": 987654, "slug": "soleur-customer"},
    "accepted_keys": ["A", "B"],
    "revoked_keys": [],
    "installations_list": [{"id": 5001}],
    "installations": {
        "5001": {"status": 200, "body": {"id": 5001, "account": {"id": 770001, "login": "synth-partner-a", "type": "Organization"}, "suspended_at": None}},
        "5002": {"status": 200, "body": {"id": 5002, "account": {"id": 770002, "login": "synth-partner-b", "type": "Organization"}, "suspended_at": None}},
        "5003": {"status": 200, "body": {"id": 5003, "account": {"id": 145963795, "login": "jikig-ai", "type": "Organization"}, "suspended_at": None}},
        "5004": {"status": 200, "body": {"id": 5004, "account": {"id": 779999, "login": "synth-unbound", "type": "Organization"}, "suspended_at": None}},
        "5005": {"status": 200, "body": {"id": 5005, "account": {"id": 770001, "login": "synth-wrong-pin", "type": "Organization"}, "suspended_at": None}},
        "5006": {"status": 200, "body": {"id": 5006, "account": {"id": 770002, "login": "synth-suspended", "type": "Organization"}, "suspended_at": "2026-12-20T00:00:00Z"}},
        "5007": {"status": 503, "body": {"message": "Service Unavailable"}},
        "5008": {"status": 200, "body": {"id": 5008, "account": {"id": 770003, "login": "synth-revoked-dpa", "type": "Organization"}, "suspended_at": None}},
    },
    "delivery_pages": {"1": []},
    "delivery_next_links": {},
    "redelivered_ids": [],
}

if mode == "redeliver_multi":
    # Page 1 (newer) -> Page 2 (older) -> Page 3 (before --since)
    srv["delivery_pages"] = {
        "1": [
            # Post-until 2xx recovery for guid-recovered (suppresses earlier failed in window!)
            {"id": 910, "guid": "guid-recovered", "delivered_at": "2026-12-24T04:10:00Z", "redelivery": True, "status": "OK", "status_code": 200, "event": "pull_request", "action": "opened", "installation_id": 5001, "repository_id": 8801},
            # Failed AFTER an earlier 2xx for guid-fail-after-ok (MUST NOT be suppressed!)
            {"id": 909, "guid": "guid-fail-after-ok", "delivered_at": "2026-12-24T03:50:00Z", "redelivery": True, "status": "Invalid HTTP Response: 500", "status_code": 500, "event": "issues", "action": "opened", "installation_id": 5001, "repository_id": 8801},
            {"id": 908, "guid": "guid-fail-after-ok", "delivered_at": "2026-12-24T03:45:00Z", "redelivery": False, "status": "OK", "status_code": 200, "event": "issues", "action": "opened", "installation_id": 5001, "repository_id": 8801},
            # Newer failed attempt for guid-dup (only 907 should replay, NOT 902)
            {"id": 907, "guid": "guid-dup", "delivered_at": "2026-12-24T03:40:00Z", "redelivery": True, "status": "Invalid HTTP Response: 401", "status_code": 401, "event": "push", "action": None, "installation_id": 5002, "repository_id": 8802},
            # status_code null (connection timeout) on dogfood 5003
            {"id": 906, "guid": "guid-null-code", "delivered_at": "2026-12-24T03:30:00Z", "redelivery": False, "status": "failed to connect", "status_code": None, "event": "workflow_run", "action": "completed", "installation_id": 5003, "repository_id": 8803},
            # status_code 0 on bound 5001
            {"id": 905, "guid": "guid-zero-code", "delivered_at": "2026-12-24T03:20:00Z", "redelivery": False, "status": "timeout", "status_code": 0, "event": "pull_request", "action": "synchronize", "installation_id": 5001, "repository_id": 8801},
        ],
        "2": [
            # Unsupported event (ping) -> skipped_event
            {"id": 904, "guid": "guid-ping", "delivered_at": "2026-12-24T03:15:00Z", "redelivery": False, "status": "Invalid HTTP Response: 500", "status_code": 500, "event": "ping", "action": None, "installation_id": 5001, "repository_id": 8801},
            # Older failed attempt for guid-recovered (suppressed by id=910 2xx after --until)
            {"id": 903, "guid": "guid-recovered", "delivered_at": "2026-12-24T03:10:00Z", "redelivery": False, "status": "Invalid HTTP Response: 401", "status_code": 401, "event": "pull_request", "action": "opened", "installation_id": 5001, "repository_id": 8801},
            # Older failed attempt for guid-dup (deduped in favor of id=907)
            {"id": 902, "guid": "guid-dup", "delivered_at": "2026-12-24T03:05:00Z", "redelivery": False, "status": "Invalid HTTP Response: 401", "status_code": 401, "event": "push", "action": None, "installation_id": 5002, "repository_id": 8802},
            # Various unbound / unknown / revoked / null installation_id (ALL MUST BE SKIPPED, NEVER BLOCKING BOUND)
            {"id": 901, "guid": "guid-null-inst", "delivered_at": "2026-12-24T03:04:00Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": None, "repository_id": 8809},
            {"id": 900, "guid": "guid-unbound", "delivered_at": "2026-12-24T03:03:00Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": 5004, "repository_id": 8809},
            {"id": 899, "guid": "guid-wrong-pin", "delivered_at": "2026-12-24T03:02:00Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": 5005, "repository_id": 8809},
            {"id": 898, "guid": "guid-susp", "delivered_at": "2026-12-24T03:01:30Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": 5006, "repository_id": 8809},
            {"id": 897, "guid": "guid-404", "delivered_at": "2026-12-24T03:01:20Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": 5999, "repository_id": 8809},
            {"id": 896, "guid": "guid-503", "delivered_at": "2026-12-24T03:01:10Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": 5007, "repository_id": 8809},
            {"id": 895, "guid": "guid-revoked", "delivered_at": "2026-12-24T03:01:00Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": 5008, "repository_id": 8809},
        ],
        "3": [
            # Before --since -> stops pagination cleanly!
            {"id": 850, "guid": "guid-old", "delivered_at": "2026-12-24T01:00:00Z", "redelivery": False, "status": "401", "status_code": 401, "event": "push", "action": None, "installation_id": 5001, "repository_id": 8801},
        ],
    }
    srv["delivery_next_links"] = {
        "1": f'<{api_base}/app/hook/deliveries?per_page=100&cursor=2>; rel="next"',
        "2": f'<{api_base}/app/hook/deliveries?per_page=100&cursor=3>; rel="next"',
    }

json.dump(dop, open(dop_path, "w", encoding="utf-8"))
json.dump(srv, open(srv_path, "w", encoding="utf-8"))
PY
}

run_loop_sut() {
  local out_file="$TMP/$1" err_file="$TMP/$2"; shift 2
  PATH="$LOOP_BIN:$PATH" \
    MOCK_LOOP_DOPPLER_PY="$TMP/loop_doppler.py" \
    MOCK_LOOP_DOPPLER_STATE="$LOOP_DOPPLER_STATE" \
    BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" \
    BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 \
    BOOTSTRAP_GITHUB_API_BASE="$LOOP_API_BASE" \
    BOOTSTRAP_NOW_UTC="${MOCK_NOW_UTC:-2026-12-24T05:00:00Z}" \
    BOOTSTRAP_RETRY_SLEEP=0 \
    bash "$SUT" "$@" >"$out_file" 2>"$err_file"
}

# T21: S4 bc_curl check + static ops-credential partition scanner (positive + negative controls)
check "T21a: S4 bc_curl sourced in bootstrap-customer-github-app.sh and refuses Authorization/-K on argv" bash -c "
  grep -qE '^[[:space:]]*source \"\\\$SCRIPT_DIR/lib/bearer-curl\\.sh\"' '$SUT' \
    && grep -qE '^[[:space:]]*code=\"\\\$\\(bc_curl bootstrap-customer-github-app' '$SUT' \
    && ! grep -q 'curl-auth\.cfg' '$SUT' \
    && (
      source '$REPO_ROOT/scripts/lib/bearer-curl.sh'
      _T='synth-token-123'
      rc1=0; bc_curl test-s4 'Authorization:Bearer :_T' -- -H 'Authorization: Bearer leak' https://127.0.0.1 >/dev/null 2>&1 || rc1=\$?
      rc2=0; bc_curl test-s4 'Authorization:Bearer :_T' -- -K /etc/hosts https://127.0.0.1 >/dev/null 2>&1 || rc2=\$?
      [[ \$rc1 -eq 64 && \$rc2 -eq 64 ]]
    )
"

scan_customer_partition() {
  python3 -I - "$1" <<'PY'
import re, sys
text = open(sys.argv[1], "r", encoding="utf-8").read()
pat = re.compile(r"(?<![A-Z0-9_])GITHUB_APP_(?:PRIVATE_KEY|WEBHOOK_SECRET|ID)\b|\bsoleur-ai\b|/api/webhooks/github(?![-A-Za-z0-9_])")
hits = [f"line {i}: {line.strip()}" for i, line in enumerate(text.splitlines(), 1) if pat.search(line)]
if hits:
    sys.stderr.write("PARTITION_VIOLATION:\n" + "\n".join(hits) + "\n")
    sys.exit(1)
PY
}
printf '#!/usr/bin/env bash\nCUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED=ok\nurl=/api/webhooks/github-customer\n' > "$TMP/cpart-clean.sh"
printf '#!/usr/bin/env bash\nfoo=GITHUB_APP_PRIVATE_KEY\n' > "$TMP/cpart-dirty.sh"
printf '#!/usr/bin/env bash\nslug=soleur-ai\n' > "$TMP/cpart-dirty-slug.sh"
printf '#!/usr/bin/env bash\nurl=https://app.soleur.ai/api/webhooks/github\n' > "$TMP/cpart-dirty-ep.sh"
check "T21b: customer static partition scanner positive control allows customer tokens & endpoint" scan_customer_partition "$TMP/cpart-clean.sh"
cpart_neg1=0; scan_customer_partition "$TMP/cpart-dirty.sh" >/dev/null 2>&1 || cpart_neg1=$?
cpart_neg2=0; scan_customer_partition "$TMP/cpart-dirty-slug.sh" >/dev/null 2>&1 || cpart_neg2=$?
cpart_neg3=0; scan_customer_partition "$TMP/cpart-dirty-ep.sh" >/dev/null 2>&1 || cpart_neg3=$?
check "T21c: customer static partition scanner negative controls reject ops key, slug, and endpoint" bash -c "[[ '$cpart_neg1' -ne 0 && '$cpart_neg2' -ne 0 && '$cpart_neg3' -ne 0 ]]"
check "T21d: bootstrap-customer-github-app.sh contains zero ops key, slug, or endpoint references" scan_customer_partition "$SUT"

# T22: Hardened webhook-align rejects wrong App slug, non-canonical API base, ungated BOOTSTRAP_TMPFS_DIR, and supports --dry-run + structured tokens
T22A_RC=0
PATH="$MOCK_BIN:$PATH" BOOTSTRAP_ALLOW_INSECURE_API_BASE=1 BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" BOOTSTRAP_RETRY_SLEEP=0 \
  MOCK_APP_SLUG=soleur-ai bash "$SUT" --stage webhook-align >"$TMP/t22a.out" 2>"$TMP/t22a.err" || T22A_RC=$?
check "T22a: webhook-align refuses wrong GET /app slug (soleur-ai) before PATCH" bash -c "
  [[ '$T22A_RC' -ne 0 ]] && grep -q 'slug mismatch' '$TMP/t22a.err' && test -z \"\$(ls -A '$MOCK_PEM_DIR')\"
"
T22B_RC=0
BOOTSTRAP_GITHUB_API_BASE="https://evil.example" bash "$SUT" --stage webhook-align >"$TMP/t22b.out" 2>"$TMP/t22b.err" || T22B_RC=$?
check "T22b: non-canonical BOOTSTRAP_GITHUB_API_BASE without test seam exits 2" bash -c "[[ '$T22B_RC' -eq 2 ]] && grep -q 'non-canonical' '$TMP/t22b.err'"
T22C_RC=0
BOOTSTRAP_TMPFS_DIR="$MOCK_PEM_DIR" bash "$SUT" --stage webhook-align >"$TMP/t22c.out" 2>"$TMP/t22c.err" || T22C_RC=$?
check "T22c: BOOTSTRAP_TMPFS_DIR without test seam exits 2" bash -c "[[ '$T22C_RC' -eq 2 ]] && grep -q 'BOOTSTRAP_TMPFS_DIR override refused' '$TMP/t22c.err'"

init_loop_state "base"
: > "$LOOP_SERVER_LOG"
T22D1_RC=0; run_loop_sut "t22d1.out" "t22d1.err" --stage webhook-align --dry-run || T22D1_RC=$?
T22D2_RC=0; run_loop_sut "t22d2.out" "t22d2.err" --stage webhook-align || T22D2_RC=$?
check "T22d: webhook-align --dry-run skips PATCH and emits structured tokens; apply emits webhook_align=ok" python3 -I - "$T22D1_RC" "$T22D2_RC" "$TMP/t22d1.out" "$TMP/t22d2.out" "$LOOP_SERVER_LOG" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0 and int(sys.argv[2]) == 0
o1, o2 = open(sys.argv[3]).read(), open(sys.argv[4]).read()
assert "webhook_align=dry_run" in o1 and "app=soleur-customer" in o1 and "endpoint=/api/webhooks/github-customer" in o1, o1
assert "webhook_align=ok" in o2 and "app=soleur-customer" in o2, o2
reqs = [json.loads(l) for l in open(sys.argv[5]) if l.strip()]
assert [r["method"] for r in reqs] == ["GET", "GET", "PATCH"], reqs
PY

# T23: #14426 full happy path: park (dry-run + apply) -> install (dry-run + lag read-back + apply) -> verify + revoke 401 + prune
init_loop_state "base"
T23A_RC=0; run_loop_sut "t23a.out" "t23a.err" --stage rotate-key-park || T23A_RC=$?
check "T23a: rotate-key-park dry-run exits 0, reports would_park + FP_A, writes nothing to prd_retired" python3 -I - "$LOOP_DOPPLER_STATE" "$T23A_RC" "$TMP/t23a.out" "$FP_A" <<'PY'
import json, sys
dop = json.load(open(sys.argv[1]))
out = open(sys.argv[3]).read()
assert int(sys.argv[2]) == 0, out
assert "rotate_key_park=dry_run" in out
assert f"live_fingerprint={sys.argv[4]}" in out
assert "retired_status=would_park" in out
assert "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" not in dop["secrets"]["soleur-github-app/prd_retired"]
PY

T23B_RC=0; run_loop_sut "t23b.out" "t23b.err" --stage rotate-key-park --apply-doppler || T23B_RC=$?
check "T23b: rotate-key-park --apply-doppler parks Key A in prd_retired and verifies read-back fingerprint" python3 -I - "$LOOP_DOPPLER_STATE" "$T23B_RC" "$TMP/t23b.out" "$FP_A" <<'PY'
import json, sys
dop = json.load(open(sys.argv[1]))
out = open(sys.argv[3]).read()
assert int(sys.argv[2]) == 0, out
assert "rotate_key_park=ok" in out
assert "retired_status=parked" in out
assert f"live_fingerprint={sys.argv[4]}" in out
assert "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" in dop["secrets"]["soleur-github-app/prd_retired"]
PY

# T23c: rotate-key-park --resume is idempotent when retired == live, while bare park refuses retired_matches_live
T23C1_RC=0; run_loop_sut "t23c1.out" "t23c1.err" --stage rotate-key-park || T23C1_RC=$?
T23C2_RC=0; run_loop_sut "t23c2.out" "t23c2.err" --stage rotate-key-park --resume || T23C2_RC=$?
check "T23c: rotate-key-park refuses retired_matches_live without --resume, succeeds idempotently with --resume" bash -c "
  [[ '$T23C1_RC' -ne 0 ]] && grep -q 'retired_matches_live' '$TMP/t23c1.err' \
    && [[ '$T23C2_RC' -eq 0 ]] && grep -q 'retired_status=already_parked' '$TMP/t23c2.out'
"

# T23d0: rotate-key-install dry-run writes nothing, refuses unaccepted candidate (401), refuses retired != live
T23D0A_RC=0; run_loop_sut "t23d0a.out" "t23d0a.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" || T23D0A_RC=$?
T23D0B_RC=0; run_loop_sut "t23d0b.out" "t23d0b.err" --stage rotate-key-install --pem-file "$TMP/synth-key-c.pem" --apply-doppler || T23D0B_RC=$?
python3 -I - "$LOOP_DOPPLER_STATE" "$TMP/synth-key-c.pem" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["secrets"]["soleur-github-app/prd_retired"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED"] = open(sys.argv[2]).read()
json.dump(d, open(sys.argv[1], "w"))
PY
T23D0C_RC=0; run_loop_sut "t23d0c.out" "t23d0c.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" --apply-doppler || T23D0C_RC=$?
python3 -I - "$LOOP_DOPPLER_STATE" "$TMP/synth-key-a.pem" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["secrets"]["soleur-github-app/prd_retired"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED"] = open(sys.argv[2]).read()
json.dump(d, open(sys.argv[1], "w"))
PY
check "T23d0: rotate-key-install dry-run leaves live key untouched; candidate 401 and retired != live refused before Doppler write" python3 -I - "$T23D0A_RC" "$T23D0B_RC" "$T23D0C_RC" "$TMP/t23d0a.out" "$TMP/t23d0b.err" "$TMP/t23d0c.err" "$LOOP_DOPPLER_STATE" "$TMP/synth-key-a.pem" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0 and int(sys.argv[2]) != 0 and int(sys.argv[3]) != 0
assert "rotate_key_install=dry_run" in open(sys.argv[4]).read()
assert "GET /app returned HTTP 401" in open(sys.argv[5]).read()
assert "does not match current live key" in open(sys.argv[6]).read()
dop = json.load(open(sys.argv[7]))
assert dop["secrets"]["soleur-github-app/prd"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY"] == open(sys.argv[8]).read()
PY

# T23d: rotate-key-install with 1 simulated read-back lag succeeds, updates prd to Key B, preserves caller --pem-file
python3 -I - "$LOOP_DOPPLER_STATE" "$TMP/synth-key-a.pem" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
# First read-back after set still returns old key A, second returns new key B (handled after set).
d["read_lag"] = {"soleur-github-app/prd/CUSTOMER_GITHUB_APP_PRIVATE_KEY": [open(sys.argv[2]).read(), open(sys.argv[2]).read()]}
json.dump(d, open(sys.argv[1], "w"))
PY
T23D_RC=0; run_loop_sut "t23d.out" "t23d.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" --apply-doppler || T23D_RC=$?
check "T23d: rotate-key-install absorbs read-back lag, installs Key B, verifies FP_B, keeps caller --pem-file intact, shreds tmpfs" python3 -I - "$T23D_RC" "$TMP/t23d.out" "$TMP/t23d.err" "$FP_B" "$FP_A" "$TMP/synth-key-b.pem" "$MOCK_PEM_DIR" <<'PY'
import os, sys
out = open(sys.argv[2]).read()
err = open(sys.argv[3]).read()
assert int(sys.argv[1]) == 0, err
assert "rotate_key_install=ok" in out, out
assert f"new_fingerprint={sys.argv[4]}" in out, out
assert f"retired_fingerprint={sys.argv[5]}" in out, out
assert os.path.isfile(sys.argv[6])
assert os.listdir(sys.argv[7]) == []
assert "PRIVATE KEY" not in out and "PRIVATE KEY" not in err
PY

# T23e: rotate-key-install --resume recovers after a committed Doppler write whose post-write verify failed
python3 -I - "$LOOP_DOPPLER_STATE" "$TMP/synth-key-a.pem" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
# Reset live to A, then make read-back fail 5 times after set
d["secrets"]["soleur-github-app/prd"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY"] = open(sys.argv[2]).read()
d["read_lag"] = {"soleur-github-app/prd/CUSTOMER_GITHUB_APP_PRIVATE_KEY": [open(sys.argv[2]).read(), "__FAIL__", "__FAIL__", "__FAIL__", "__FAIL__", "__FAIL__"]}
json.dump(d, open(sys.argv[1], "w"))
PY
T23E1_RC=0; run_loop_sut "t23e1.out" "t23e1.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" --apply-doppler || T23E1_RC=$?
# Clear lag; live now has Key B, retired has Key A. Bare install refuses already_installed_run_rotate_key_verify; --resume succeeds!
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["read_lag"] = {}
json.dump(d, open(sys.argv[1], "w"))
PY
T23E2_RC=0; run_loop_sut "t23e2.out" "t23e2.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" || T23E2_RC=$?
T23E3_RC=0; run_loop_sut "t23e3.out" "t23e3.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" --resume || T23E3_RC=$?
check "T23e: post-write verify failure emits doppler_write=committed_verify_failed, bare retry refuses, --resume succeeds" bash -c "
  [[ '$T23E1_RC' -ne 0 ]] && grep -q 'doppler_write=committed_verify_failed' '$TMP/t23e1.err' \
    && [[ '$T23E2_RC' -ne 0 ]] && grep -q 'already_installed_run_rotate_key_verify' '$TMP/t23e2.err' \
    && [[ '$T23E3_RC' -eq 0 ]] && grep -q 'rotate_key_install=resumed_ok' '$TMP/t23e3.out'
"

# T23f0: non-401 (500 and 403) on retired key MUST fail closed and MUST NOT prune prd_retired (P1)
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["app_status_queue"] = {"A": [500]}
json.dump(s, open(sys.argv[1], "w"))
PY
T23F0A_RC=0; run_loop_sut "t23f0a.out" "t23f0a.err" --stage rotate-key-verify --expect-retired-revoked --expected-retired-fingerprint "$FP_A" --prune-retired --apply-doppler || T23F0A_RC=$?
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["app_status_queue"] = {"A": [403]}
json.dump(s, open(sys.argv[1], "w"))
PY
T23F0B_RC=0; run_loop_sut "t23f0b.out" "t23f0b.err" --stage rotate-key-verify --expect-retired-revoked --expected-retired-fingerprint "$FP_A" --prune-retired --apply-doppler || T23F0B_RC=$?
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s.pop("app_status_queue", None)
json.dump(s, open(sys.argv[1], "w"))
PY
check "T23f0: rotate-key-verify refuses non-401 (500/403) on retired key and does NOT prune prd_retired" python3 -I - "$T23F0A_RC" "$T23F0B_RC" "$TMP/t23f0a.err" "$TMP/t23f0b.err" "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) != 0 and int(sys.argv[2]) != 0
e500, e403 = open(sys.argv[3]).read(), open(sys.argv[4]).read()
assert "expected exact HTTP 401" in e500 and "HTTP 500" in e500, e500
assert "expected exact HTTP 401" in e403 and "HTTP 403" in e403, e403
dop = json.load(open(sys.argv[5]))
assert "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" in dop["secrets"]["soleur-github-app/prd_retired"]
PY

# T23g: --rollback-from-retired restores parked Key A into prd before Step 5 (P1)
T23G1_RC=0; run_loop_sut "t23g1.out" "t23g1.err" --stage rotate-key-install --rollback-from-retired || T23G1_RC=$?
T23G2_RC=0; run_loop_sut "t23g2.out" "t23g2.err" --stage rotate-key-install --rollback-from-retired --apply-doppler || T23G2_RC=$?
check "T23g: --rollback-from-retired dry-run and --apply-doppler restore parked Key A into prd" python3 -I - "$T23G1_RC" "$T23G2_RC" "$TMP/t23g1.out" "$TMP/t23g2.out" "$LOOP_DOPPLER_STATE" "$TMP/synth-key-a.pem" "$FP_A" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0 and int(sys.argv[2]) == 0
assert "rotate_key_install=dry_run" in open(sys.argv[3]).read()
o2 = open(sys.argv[4]).read()
assert "rotate_key_install=rollback_ok" in o2 and f"new_fingerprint={sys.argv[7]}" in o2, o2
dop = json.load(open(sys.argv[5]))
assert dop["secrets"]["soleur-github-app/prd"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY"] == open(sys.argv[6]).read()
PY
# Re-install Key B so T23f revocation proof runs cleanly from Key B live + Key A retired
run_loop_sut "t23g-reinstall.out" "t23g-reinstall.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" --apply-doppler

# T23f: rotate-key-verify rejects unrevoked retired key (200) and mismatched fingerprint, then passes after Key A returns 401 and prunes
T23F1_RC=0; run_loop_sut "t23f1.out" "t23f1.err" --stage rotate-key-verify --expect-retired-revoked --expected-retired-fingerprint "$FP_A" --prune-retired --apply-doppler || T23F1_RC=$?
T23F2_RC=0; run_loop_sut "t23f2.out" "t23f2.err" --stage rotate-key-verify --expect-retired-revoked --expected-retired-fingerprint "$FP_C" || T23F2_RC=$?
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["revoked_keys"] = ["A"]
json.dump(s, open(sys.argv[1], "w"))
PY
: > "$LOOP_SERVER_LOG"
T23F3_RC=0; run_loop_sut "t23f3.out" "t23f3.err" --stage rotate-key-verify --expect-retired-revoked --expected-retired-fingerprint "$FP_A" --prune-retired --apply-doppler || T23F3_RC=$?
check "T23f: rotate-key-verify refuses 200 retired key & fp mismatch without pruning, then proves exact 401 (1 attempt) and prunes prd_retired" python3 -I - "$T23F1_RC" "$T23F2_RC" "$T23F3_RC" "$TMP/t23f3.out" "$LOOP_DOPPLER_STATE" "$LOOP_SERVER_LOG" <<'PY'
import json, sys
assert int(sys.argv[1]) != 0
assert int(sys.argv[2]) != 0
assert int(sys.argv[3]) == 0
out = open(sys.argv[4]).read()
assert "rotate_key_verify=ok" in out
assert "retired_revoked=verified" in out
assert "retired_pruned=true" in out
assert "prd_retired_tokens=0" in out
dop = json.load(open(sys.argv[5]))
assert "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" not in dop["secrets"]["soleur-github-app/prd_retired"]
reqs = [json.loads(l) for l in open(sys.argv[6]) if l.strip()]
a_reqs = [r for r in reqs if r["signer"] == "A"]
assert len(a_reqs) == 1, a_reqs
PY

# T23h: --emergency-replace refuses while live key returns 200, then recovers when live key is 401 even with empty prd_retired (P1)
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["accepted_keys"] = ["B", "C"]
json.dump(s, open(sys.argv[1], "w"))
PY
T23H1_RC=0; run_loop_sut "t23h1.out" "t23h1.err" --stage rotate-key-install --pem-file "$TMP/synth-key-c.pem" --emergency-replace --apply-doppler || T23H1_RC=$?
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["accepted_keys"] = ["C"]
s["revoked_keys"] = ["A", "B"]
json.dump(s, open(sys.argv[1], "w"))
PY
T23H2_RC=0; run_loop_sut "t23h2.out" "t23h2.err" --stage rotate-key-install --pem-file "$TMP/synth-key-c.pem" --emergency-replace || T23H2_RC=$?
T23H3_RC=0; run_loop_sut "t23h3.out" "t23h3.err" --stage rotate-key-install --pem-file "$TMP/synth-key-c.pem" --emergency-replace --apply-doppler || T23H3_RC=$?
check "T23h: --emergency-replace refuses while live key is 200, succeeds when live key is 401 with empty prd_retired" python3 -I - "$T23H1_RC" "$T23H2_RC" "$T23H3_RC" "$TMP/t23h1.err" "$TMP/t23h2.out" "$TMP/t23h3.out" "$LOOP_DOPPLER_STATE" "$TMP/synth-key-c.pem" "$FP_C" <<'PY'
import json, sys
assert int(sys.argv[1]) != 0 and "did not return HTTP 401" in open(sys.argv[4]).read()
assert int(sys.argv[2]) == 0 and "rotate_key_install=dry_run" in open(sys.argv[5]).read()
assert int(sys.argv[3]) == 0 and "rotate_key_install=emergency_ok" in open(sys.argv[6]).read()
assert f"new_fingerprint={sys.argv[9]}" in open(sys.argv[6]).read()
dop = json.load(open(sys.argv[7]))
assert dop["secrets"]["soleur-github-app/prd"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY"] == open(sys.argv[8]).read()
PY

# T23i: rotate-key-verify fails closed on non-200 GET /app/installations?per_page=1
init_loop_state "base"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["installations_list_status"] = 500
json.dump(s, open(sys.argv[1], "w"))
PY
T23I_RC=0; run_loop_sut "t23i.out" "t23i.err" --stage rotate-key-verify || T23I_RC=$?
check "T23i: rotate-key-verify fails closed when GET /app/installations?per_page=1 returns 500" bash -c "
  [[ '$T23I_RC' -ne 0 ]] && grep -q 'GET /app/installations?per_page=1 failed' '$TMP/t23i.err'
"

# T24: #14426 fail-closed edge cases (soleur/prd leaks, empty --only-names, prd_retired error/stale, symlink/EVICTED pem, prd_retired tokens, flag cross-hints)
init_loop_state "base"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["secrets"]["soleur/prd"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY"] = "leak"
json.dump(d, open(sys.argv[1], "w"))
PY
T24A_RC=0; run_loop_sut "t24a.out" "t24a.err" --stage rotate-key-park || T24A_RC=$?
check "T24a: refuses when CUSTOMER_GITHUB_APP_PRIVATE_KEY exists in soleur/prd" bash -c "[[ '$T24A_RC' -ne 0 ]] && grep -q 'leaked into Tier-A soleur/prd' '$TMP/t24a.err'"

init_loop_state "base"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["secrets"]["soleur/prd"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED"] = "leak"
json.dump(d, open(sys.argv[1], "w"))
PY
T24B_RC=0; run_loop_sut "t24b.out" "t24b.err" --stage rotate-key-verify || T24B_RC=$?
check "T24b: refuses when CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED exists in soleur/prd" bash -c "[[ '$T24B_RC' -ne 0 ]] && grep -q 'leaked into Tier-A soleur/prd' '$TMP/t24b.err'"

init_loop_state "base"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["only_names_raw"] = {"soleur/prd": "{}"}
json.dump(d, open(sys.argv[1], "w"))
PY
T24C_RC=0; run_loop_sut "t24c.out" "t24c.err" --stage rotate-key-park || T24C_RC=$?
check "T24c: refuses when soleur/prd --only-names --json returns empty dict {}" bash -c "[[ '$T24C_RC' -ne 0 ]] && grep -q 'empty or non-object payload' '$TMP/t24c.err'"

init_loop_state "base"
python3 -I - "$LOOP_DOPPLER_STATE" "$TMP/synth-key-c.pem" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["secrets"]["soleur-github-app/prd_retired"]["CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED"] = open(sys.argv[2]).read()
json.dump(d, open(sys.argv[1], "w"))
PY
T24D_RC=0; run_loop_sut "t24d.out" "t24d.err" --stage rotate-key-park --apply-doppler || T24D_RC=$?
check "T24d: rotate-key-park refuses stale_retired_key_present without overwriting" bash -c "[[ '$T24D_RC' -ne 0 ]] && grep -q 'stale_retired_key_present' '$TMP/t24d.err'"

init_loop_state "base"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["fail_only_names"] = "soleur-github-app/prd_retired"
json.dump(d, open(sys.argv[1], "w"))
PY
T24E_RC=0; run_loop_sut "t24e.out" "t24e.err" --stage rotate-key-park || T24E_RC=$?
check "T24e: rotate-key-park refuses transient prd_retired --only-names error" bash -c "[[ '$T24E_RC' -ne 0 ]] && grep -q 'failed to list secret names in Doppler soleur-github-app/prd_retired' '$TMP/t24e.err'"

# T24f: split non-vacuous checks: park Key A first so symlink/EVICTED cannot fail on unparked state!
init_loop_state "base"
ln -sf "$TMP/synth-key-b.pem" "$TMP/symlink-key.pem"
printf 'EVICTED_SEE_ADR_241\n' > "$TMP/evicted-cust.pem"
T24F3_RC=0; run_loop_sut "t24f3.out" "t24f3.err" --stage rotate-key-install --pem-file "$TMP/synth-key-b.pem" || T24F3_RC=$?
check "T24f3: rotate-key-install refuses unparked state with explicit message" bash -c "
  [[ '$T24F3_RC' -ne 0 ]] && grep -q 'CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED is absent' '$TMP/t24f3.err'
"
run_loop_sut "t24f-park.out" "t24f-park.err" --stage rotate-key-park --apply-doppler
T24F1_RC=0; run_loop_sut "t24f1.out" "t24f1.err" --stage rotate-key-install --pem-file "$TMP/symlink-key.pem" || T24F1_RC=$?
check "T24f1: rotate-key-install refuses symlink --pem-file (O_NOFOLLOW) on parked state" bash -c "
  [[ '$T24F1_RC' -ne 0 ]] && grep -q 'regular non-symlink file' '$TMP/t24f1.err'
"
T24F2_RC=0; run_loop_sut "t24f2.out" "t24f2.err" --stage rotate-key-install --pem-file "$TMP/evicted-cust.pem" || T24F2_RC=$?
check "T24f2: rotate-key-install refuses EVICTED_SEE_ADR_241 --pem-file on parked state" bash -c "
  [[ '$T24F2_RC' -ne 0 ]] && grep -q 'eviction sentinel' '$TMP/t24f2.err'
"

init_loop_state "base"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["tokens"]["soleur-github-app/prd_retired"] = [{"slug": "tok-1"}]
json.dump(d, open(sys.argv[1], "w"))
PY
T24G_RC=0; run_loop_sut "t24g.out" "t24g.err" --stage rotate-key-verify || T24G_RC=$?
check "T24g: rotate-key-verify refuses non-zero prd_retired service tokens" bash -c "[[ '$T24G_RC' -ne 0 ]] && grep -q 'must have 0 service tokens' '$TMP/t24g.err'"

T24H1_RC=0; bash "$SUT" --stage rotate-key-park --apply >"$TMP/t24h1.out" 2>"$TMP/t24h1.err" || T24H1_RC=$?
T24H2_RC=0; bash "$SUT" --stage redeliver-webhooks --since 2026-12-24T00:00:00Z --apply-doppler >"$TMP/t24h2.out" 2>"$TMP/t24h2.err" || T24H2_RC=$?
T24H3_RC=0; bash "$SUT" --stage rotate-key-verify --expected-retired-fingerprint "$FP_A" >"$TMP/t24h3.out" 2>"$TMP/t24h3.err" || T24H3_RC=$?
T24H4_RC=0; bash "$SUT" --stage rotate-key-verify --prune-retired --expect-retired-revoked --expected-retired-fingerprint "$FP_A" >"$TMP/t24h4.out" 2>"$TMP/t24h4.err" || T24H4_RC=$?
T24H5_RC=0; bash "$SUT" --stage rotate-key-verify --apply-doppler >"$TMP/t24h5.out" 2>"$TMP/t24h5.err" || T24H5_RC=$?
T24H6_RC=0; bash "$SUT" --stage rotate-key-park --status failed >"$TMP/t24h6.out" 2>"$TMP/t24h6.err" || T24H6_RC=$?
check "T24h: cross-stage hints, rotate-key-verify --prune-retired without --apply-doppler, and unknown --status flag exit 2" bash -c "
  [[ '$T24H1_RC' -eq 2 ]] && grep -qF -- '--apply-doppler' '$TMP/t24h1.err' \
    && [[ '$T24H2_RC' -eq 2 ]] && grep -qF -- '--apply' '$TMP/t24h2.err' \
    && [[ '$T24H3_RC' -eq 2 && '$T24H4_RC' -eq 2 && '$T24H5_RC' -eq 2 && '$T24H6_RC' -eq 2 ]]
"

# T25: #14430 redeliver-webhooks dry-run default + --apply multi-page oldest-first + dedup + fail-closed binding + audit-log + neutrality
init_loop_state "redeliver_multi"
AUDIT_DRY="$TMP/audit-dry.jsonl"
T25A_RC=0
run_loop_sut "t25a.out" "t25a.err" --stage redeliver-webhooks \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" --audit-log "$AUDIT_DRY" || T25A_RC=$?
check "T25a: redeliver-webhooks dry-run issues 0 POSTs, computes exact counters, writes 0600 closed-schema audit log neutrally" \
  python3 -I - "$T25A_RC" "$TMP/t25a.out" "$TMP/t25a.err" "$LOOP_SERVER_STATE" "$AUDIT_DRY" <<'PY'
import json, os, stat, sys
rc = int(sys.argv[1])
out = open(sys.argv[2]).read()
err = open(sys.argv[3]).read()
srv = json.load(open(sys.argv[4]))
audit_path = sys.argv[5]
assert rc == 0, err
assert srv["redelivered_ids"] == [], srv["redelivered_ids"]
assert "mode=dry_run" in out, out
assert "redelivery_status=dry_run_ok" in out, out
assert "eligible_count=4" in out, out          # 905 (zero), 906 (null/dogfood), 907 (dup newest), 909 (fail after 2xx)
assert "redelivered_count=0" in out, out
assert "skipped_unbound_count=6" in out, out   # 901 null, 900 unbound, 899 wrong pin, 898 susp, 897 404, 895 revoked
assert "skipped_unknown_count=1" in out, out   # 896 503
assert "skipped_event_count=1" in out, out     # 904 ping
assert "skipped_already_succeeded_count=1" in out, out  # 903 suppressed by post-until 910
assert "deduped_guid_count=1" in out, out      # 902 deduped by 907
assert "audit_log_written=true" in out, out
# Strict neutrality on stdout/stderr AND audit log
forbidden = ["770001", "770002", "770003", "779999", "145963795", "5001", "5002", "5003", "5004", "8801", "8802", "synth-partner", "jikig-ai", "PRIVATE KEY"]
for tok in forbidden:
    assert tok not in out and tok not in err, (tok, out, err)
st = os.stat(audit_path)
assert stat.S_IMODE(st.st_mode) == 0o600, oct(st.st_mode)
allowed_keys = {
    "schema_version", "run_id", "recorded_at", "mode", "window_since", "window_until",
    "delivery_id", "delivery_guid", "delivered_at", "event", "action",
    "original_status_code", "redelivery", "decision", "redelivery_http_status", "binding_scope"
}
lines = [json.loads(l) for l in open(audit_path, "r", encoding="utf-8") if l.strip()]
records = [r for r in lines if "delivery_id" in r]
assert len(records) >= 13, len(records)
raw_audit = open(audit_path, "r", encoding="utf-8").read()
for tok in forbidden:
    assert tok not in raw_audit, tok
for r in records:
    assert set(r.keys()) == allowed_keys, set(r.keys()) ^ allowed_keys
    if r["decision"] in ("skipped_unbound", "skipped_unknown_lookup"):
        assert r["binding_scope"] is None, r
PY

init_loop_state "redeliver_multi"
AUDIT_APPLY="$TMP/audit-apply.jsonl"
T25B_RC=0
run_loop_sut "t25b.out" "t25b.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" --audit-log "$AUDIT_APPLY" || T25B_RC=$?
check "T25b: redeliver-webhooks --apply replays exactly the 4 bound candidates oldest-first (905,906,907,909) and writes 0600 apply audit log" \
  python3 -I - "$T25B_RC" "$TMP/t25b.out" "$TMP/t25b.err" "$LOOP_SERVER_STATE" "$AUDIT_APPLY" <<'PY'
import json, os, stat, sys
assert int(sys.argv[1]) == 0, open(sys.argv[3]).read()
out = open(sys.argv[2]).read()
srv = json.load(open(sys.argv[4]))
audit_path = sys.argv[5]
assert srv["redelivered_ids"] == ["905", "906", "907", "909"], srv["redelivered_ids"]
assert "redelivery_status=ok" in out, out
assert "redelivered_count=4" in out, out
assert "retention_warning=" not in out, out
assert stat.S_IMODE(os.stat(audit_path).st_mode) == 0o600
rows = [json.loads(l) for l in open(audit_path, "r", encoding="utf-8") if l.strip()]
redeliv = [r for r in rows if r.get("decision") == "redelivered"]
assert [r["delivery_id"] for r in redeliv] == [905, 906, 907, 909], redeliv
assert all(r["redelivery_http_status"] == 202 and r["mode"] == "apply" for r in redeliv)
summary = rows[-1]
assert summary.get("record_type") == "summary" and summary.get("redelivered_count") == 4
PY

# T26: Optional --installation-id filter in failed-only mode + --include-2xx gating & bound 2xx replay + --event filter
init_loop_state "redeliver_multi"
T26A_RC=0
run_loop_sut "t26a.out" "t26a.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z --installation-id 5001 \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T26A_RC=$?
check "T26a: optional --installation-id in failed-only mode filters strictly to bound 5001 (905, 909) with separate filter counter" \
  python3 -I - "$T26A_RC" "$LOOP_SERVER_STATE" "$TMP/t26a.out" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0
srv = json.load(open(sys.argv[2]))
out = open(sys.argv[3]).read()
assert srv["redelivered_ids"] == ["905", "909"], srv["redelivered_ids"]
assert "skipped_installation_filter_count=" in out and "skipped_installation_filter_count=0" not in out, out
PY

T26B1_RC=0; run_loop_sut "t26b1.out" "t26b1.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z --include-2xx --register "$VB_REG" --bindings "$VB_BIND_TWO" || T26B1_RC=$?
T26B2_RC=0; run_loop_sut "t26b2.out" "t26b2.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --include-2xx --installation-id 5001 --register "$VB_REG" --bindings "$VB_BIND_TWO" || T26B2_RC=$?
T26B3_RC=0; run_loop_sut "t26b3.out" "t26b3.err" --stage redeliver-webhooks --since 2026-12-20T00:00:00Z --until 2026-12-24T00:00:00Z --include-2xx --installation-id 5001 --register "$VB_REG" --bindings "$VB_BIND_TWO" || T26B3_RC=$?
init_loop_state "redeliver_multi"
: > "$LOOP_SERVER_LOG"
T26B4_RC=0; run_loop_sut "t26b4.out" "t26b4.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z --include-2xx --installation-id 5004 --apply --register "$VB_REG" --bindings "$VB_BIND_TWO" || T26B4_RC=$?
check "T26b: --include-2xx enforces --installation-id + --until <= 72h and aborts on unbound target before any /app/hook/deliveries fetch" bash -c "
  [[ '$T26B1_RC' -eq 2 && '$T26B2_RC' -eq 2 && '$T26B3_RC' -eq 2 && '$T26B4_RC' -ne 0 ]] \
    && ! grep -q '/app/hook/deliveries' '$LOOP_SERVER_LOG'
"

init_loop_state "redeliver_multi"
T26C_RC=0
run_loop_sut "t26c.out" "t26c.err" --stage redeliver-webhooks --apply --include-2xx --installation-id 5001 \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T26C_RC=$?
check "T26c: --include-2xx replays bound 5001 deliveries including 2xx deduped by guid (903, 905, 909)" \
  python3 -I - "$T26C_RC" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0
srv = json.load(open(sys.argv[2]))
assert srv["redelivered_ids"] == ["903", "905", "909"], srv["redelivered_ids"]
PY

init_loop_state "redeliver_multi"
T26D_RC=0
run_loop_sut "t26d.out" "t26d.err" --stage redeliver-webhooks --apply --event push \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T26D_RC=$?
check "T26d: --event push filters strictly to push deliveries (907 only)" \
  python3 -I - "$T26D_RC" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0
srv = json.load(open(sys.argv[2]))
assert srv["redelivered_ids"] == ["907"], srv["redelivered_ids"]
PY

# T27: Healthy empty committed_ids baseline + corrupted Doppler preserving DOGFOOD_ACCOUNT_IDS + installation lookup 429 abort
init_loop_state "redeliver_multi"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
del d["secrets"]["soleur/prd"]["CUSTOMER_GITHUB_APP_BINDINGS"]
json.dump(d, open(sys.argv[1], "w"))
PY
T27A_RC=0
run_loop_sut "t27a.out" "t27a.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T27A_RC=$?
check "T27a: healthy empty committed_ids=[] with unset Doppler keeps gate_a_config_degraded=false and replays dogfood 906 only" \
  python3 -I - "$T27A_RC" "$TMP/t27a.out" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0
out = open(sys.argv[2]).read()
srv = json.load(open(sys.argv[3]))
assert "gate_a_config_degraded=false" in out, out
assert srv["redelivered_ids"] == ["906"], srv["redelivered_ids"]
PY

init_loop_state "redeliver_multi"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["secrets"]["soleur/prd"]["CUSTOMER_GITHUB_APP_BINDINGS"] = "{corrupt-json"
json.dump(d, open(sys.argv[1], "w"))
PY
T27B_RC=0
run_loop_sut "t27b.out" "t27b.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T27B_RC=$?
check "T27b: corrupted Doppler sets gate_a_config_degraded=true, fails Gate-A closed, preserves dogfood 906" \
  python3 -I - "$T27B_RC" "$TMP/t27b.out" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0
out = open(sys.argv[2]).read()
srv = json.load(open(sys.argv[3]))
assert "gate_a_config_degraded=true" in out, out
assert srv["redelivered_ids"] == ["906"], srv["redelivered_ids"]
PY

init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["inst_global_status"] = 429
json.dump(s, open(sys.argv[1], "w"))
PY
T27C_RC=0
run_loop_sut "t27c.out" "t27c.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T27C_RC=$?
check "T27c: 429 during installation lookup aborts fail-closed with zero POSTs" \
  python3 -I - "$T27C_RC" "$TMP/t27c.out" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) != 0
assert "redelivery_status=rate_limited" in open(sys.argv[2]).read()
assert json.load(open(sys.argv[3]))["redelivered_ids"] == []
PY

# T27d: Gate-A active-set parity (P1): uncommitted --supersedes staging key sharing account_id does NOT degrade active committed records;
# and one missing committed record degrades config while preserving valid sibling committed record!
init_loop_state "redeliver_multi"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
# Add uncommitted DPA-2026-SUPER sharing account_id 770001 (supersession staging!)
d["secrets"]["soleur/prd"]["CUSTOMER_GITHUB_APP_BINDINGS"] = json.dumps({
    "DPA-2026-001": {"account_id": 770001, "installation_id": 5001},
    "DPA-2026-002": {"account_id": 770002},
    "DPA-2026-SUPER": {"account_id": 770001, "installation_id": 5001},
}, separators=(",", ":"))
json.dump(d, open(sys.argv[1], "w"))
PY
T27D1_RC=0
run_loop_sut "t27d1.out" "t27d1.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T27D1_RC=$?
check "T27d1: uncommitted supersession staging key sharing account_id does NOT degrade Gate-A redelivery" \
  python3 -I - "$T27D1_RC" "$TMP/t27d1.out" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0
out = open(sys.argv[2]).read()
assert "gate_a_config_degraded=false" in out, out
assert json.load(open(sys.argv[3]))["redelivered_ids"] == ["905", "906", "907", "909"]
PY

init_loop_state "redeliver_multi"
python3 -I - "$LOOP_DOPPLER_STATE" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
# DPA-2026-002 missing from Doppler while DPA-2026-001 is valid
d["secrets"]["soleur/prd"]["CUSTOMER_GITHUB_APP_BINDINGS"] = json.dumps({
    "DPA-2026-001": {"account_id": 770001, "installation_id": 5001},
}, separators=(",", ":"))
json.dump(d, open(sys.argv[1], "w"))
PY
T27D2_RC=0
run_loop_sut "t27d2.out" "t27d2.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T27D2_RC=$?
check "T27d2: missing committed record degrades config while preserving valid sibling committed record (905,906,909)" \
  python3 -I - "$T27D2_RC" "$TMP/t27d2.out" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) == 0
out = open(sys.argv[2]).read()
assert "gate_a_config_degraded=true" in out, out
assert json.load(open(sys.argv[3]))["redelivered_ids"] == ["905", "906", "909"]
PY

# T28: Mid-batch 401/429/500, --max-redeliveries cap + last_queued_delivered_at, 72h warning, malicious Link, --audit-log containment
init_loop_state "redeliver_multi"
T28A_RC=0
run_loop_sut "t28a.out" "t28a.err" --stage redeliver-webhooks --apply --max-redeliveries 2 \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28A_RC=$?
check "T28a: --max-redeliveries 2 truncates, emits last_queued_delivered_at watermark, exits non-zero" \
  python3 -I - "$T28A_RC" "$TMP/t28a.out" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) != 0
out = open(sys.argv[2]).read()
assert "redelivery_status=cap_truncated" in out, out
assert "cap_truncated=true" in out, out
assert "remaining_eligible=2" in out, out
assert "last_queued_delivered_at=2026-12-24T03:30:00Z" in out, out
assert json.load(open(sys.argv[3]))["redelivered_ids"] == ["905", "906"]
PY

init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["post_status_by_id"] = {"906": [429]}
json.dump(s, open(sys.argv[1], "w"))
PY
T28B_RC=0
run_loop_sut "t28b.out" "t28b.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28B_RC=$?
check "T28b: mid-batch 429 stops immediately with not_attempted_count=2 and non-zero exit" bash -c "
  [[ '$T28B_RC' -ne 0 ]] && grep -q 'redelivery_status=rate_limited' '$TMP/t28b.out' && grep -q 'not_attempted_count=2' '$TMP/t28b.out'
"

init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["post_status_by_id"] = {"906": [500]}
json.dump(s, open(sys.argv[1], "w"))
PY
T28C_RC=0
run_loop_sut "t28c.out" "t28c.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28C_RC=$?
check "T28c: mid-batch 500 continues remaining items and exits non-zero partial_failure" bash -c "
  [[ '$T28C_RC' -ne 0 ]] && grep -q 'redelivery_status=partial_failure' '$TMP/t28c.out' && grep -q 'redelivered_count=3' '$TMP/t28c.out' && grep -q 'failed_count=1' '$TMP/t28c.out'
"

init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["delivery_next_links"] = {"1": '<https://evil.example/app/hook/deliveries?cursor=2>; rel="next"'}
json.dump(s, open(sys.argv[1], "w"))
PY
T28D_RC=0
run_loop_sut "t28d.out" "t28d.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28D_RC=$?
check "T28d: malicious off-origin Link header fails closed with zero POSTs" \
  python3 -I - "$T28D_RC" "$LOOP_SERVER_STATE" <<'PY'
import json, sys
assert int(sys.argv[1]) != 0
assert json.load(open(sys.argv[2]))["redelivered_ids"] == []
PY

# T28e: --audit-log refuses existing file (O_EXCL), symlink, repo path, and fake worktree .git file
touch "$TMP/existing-audit.jsonl"
ln -sf "$TMP/audit-sym-target.jsonl" "$TMP/sym-audit.jsonl"
mkdir -p "$TMP/fake-wt/sub"
printf 'gitdir: /tmp/somewhere\n' > "$TMP/fake-wt/.git"
T28E1_RC=0; run_loop_sut "t28e1.out" "t28e1.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --audit-log "$TMP/existing-audit.jsonl" --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28E1_RC=$?
T28E2_RC=0; run_loop_sut "t28e2.out" "t28e2.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --audit-log "$TMP/sym-audit.jsonl" --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28E2_RC=$?
T28E3_RC=0; run_loop_sut "t28e3.out" "t28e3.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --audit-log "$REPO_ROOT/audit-should-refuse.jsonl" --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28E3_RC=$?
T28E4_RC=0; run_loop_sut "t28e4.out" "t28e4.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --audit-log "$TMP/fake-wt/sub/audit.jsonl" --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28E4_RC=$?
check "T28e: --audit-log refuses existing file (O_EXCL), symlink, REPO_ROOT, and worktree .git (rc=2)" bash -c "
  [[ '$T28E1_RC' -eq 2 ]] && grep -q 'O_EXCL' '$TMP/t28e1.err' \
    && [[ '$T28E2_RC' -eq 2 ]] && grep -q 'refuses symlinks' '$TMP/t28e2.err' \
    && [[ '$T28E3_RC' -eq 2 ]] && grep -q 'outside the git repository' '$TMP/t28e3.err' \
    && [[ '$T28E4_RC' -eq 2 ]] && grep -q 'inside any git repository' '$TMP/t28e4.err'
"
: > "$LOOP_SERVER_LOG"
T28E5_RC=0; run_loop_sut "t28e5.out" "t28e5.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --audit-log "$TMP/no-such-parent/audit.jsonl" --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28E5_RC=$?
T28E6_RC=0; run_loop_sut "t28e6.out" "t28e6.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --audit-log "$TMP/trailing/" --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28E6_RC=$?
check "T28e2: --audit-log preflight rejects missing parent dir and trailing slash before any HTTP call (rc=2)" bash -c "
  [[ '$T28E5_RC' -eq 2 ]] && grep -q 'parent directory does not exist' '$TMP/t28e5.err' \
    && [[ '$T28E6_RC' -eq 2 ]] && grep -q 'not a directory' '$TMP/t28e6.err' \
    && test ! -s '$LOOP_SERVER_LOG'
"

init_loop_state "base"
T28F_RC=0
run_loop_sut "t28f.out" "t28f.err" --stage redeliver-webhooks \
  --since 2026-12-10T00:00:00Z --until 2026-12-10T01:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28F_RC=$?
check "T28f: --since older than 72h emits retention_warning=since_older_than_72h (frozen clock)" bash -c "
  [[ '$T28F_RC' -eq 0 ]] && grep -q '^retention_warning=since_older_than_72h$' '$TMP/t28f.out'
"

# T28g: mid-batch 401 retry recovery ([401, 202]) and 3x401 auth_aborted with safe contiguous watermark (P1)
init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["post_status_by_id"] = {"906": [401, 202]}
json.dump(s, open(sys.argv[1], "w"))
PY
T28G1_RC=0
run_loop_sut "t28g1.out" "t28g1.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28G1_RC=$?
check "T28g1: mid-batch [401, 202] recovers via fresh-JWT retry and delivers all 4 items" bash -c "
  [[ '$T28G1_RC' -eq 0 ]] && grep -q '^redelivery_status=ok$' '$TMP/t28g1.out' && grep -q '^redelivered_count=4$' '$TMP/t28g1.out'
"

init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["post_status_by_id"] = {"906": [401, 401, 401]}
json.dump(s, open(sys.argv[1], "w"))
PY
T28G2_RC=0
run_loop_sut "t28g2.out" "t28g2.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28G2_RC=$?
check "T28g2: mid-batch 3x401 aborts batch (auth_aborted, not_attempted_count=2, watermark stops at 905)" bash -c "
  [[ '$T28G2_RC' -ne 0 ]] \
    && grep -q '^redelivery_status=auth_aborted$' '$TMP/t28g2.out' \
    && grep -q '^not_attempted_count=2$' '$TMP/t28g2.out' \
    && grep -q '^last_queued_delivered_at=2026-12-24T03:20:00Z$' '$TMP/t28g2.out'
"

# T28h: mid-batch 404 continues remaining items (partial_failure) and stops watermark before failed 906
init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["post_status_by_id"] = {"906": [404]}
json.dump(s, open(sys.argv[1], "w"))
PY
T28H_RC=0
run_loop_sut "t28h.out" "t28h.err" --stage redeliver-webhooks --apply \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28H_RC=$?
check "T28h: mid-batch 404 continues remaining items (partial_failure) and stops watermark at 905" bash -c "
  [[ '$T28H_RC' -ne 0 ]] \
    && grep -q '^redelivery_status=partial_failure$' '$TMP/t28h.out' \
    && grep -q '^redelivered_count=3$' '$TMP/t28h.out' \
    && grep -q '^last_queued_delivered_at=2026-12-24T03:20:00Z$' '$TMP/t28h.out'
"

# T28i: GET /app/hook/deliveries HTTP 403 rate-limit vs non-rate-limit
init_loop_state "base"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["delivery_global_status"] = 403
s["delivery_global_headers"] = {"X-RateLimit-Remaining": "0"}
json.dump(s, open(sys.argv[1], "w"))
PY
T28I1_RC=0; run_loop_sut "t28i1.out" "t28i1.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28I1_RC=$?
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["delivery_global_status"] = 403
s["delivery_global_headers"] = {}
json.dump(s, open(sys.argv[1], "w"))
PY
T28I2_RC=0; run_loop_sut "t28i2.out" "t28i2.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28I2_RC=$?
check "T28i: GET /app/hook/deliveries 403+X-RateLimit-Remaining:0 emits rate_limited; plain 403 emits HTTP 403 error" bash -c "
  [[ '$T28I1_RC' -ne 0 ]] && grep -q '^redelivery_status=rate_limited$' '$TMP/t28i1.out' \
    && [[ '$T28I2_RC' -ne 0 ]] && ! grep -q 'rate_limited' '$TMP/t28i2.out' && grep -q 'returned HTTP 403' '$TMP/t28i2.err'
"

# T28j: MAX_DELIVERY_PAGES cap and pagination cycle fail closed
init_loop_state "base"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["infinite_pages"] = True
json.dump(s, open(sys.argv[1], "w"))
PY
T28J1_RC=0; run_loop_sut "t28j1.out" "t28j1.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28J1_RC=$?
init_loop_state "redeliver_multi"
python3 -I - "$LOOP_SERVER_STATE" "$LOOP_API_BASE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["delivery_next_links"] = {"1": f'<{sys.argv[2]}/app/hook/deliveries?per_page=100>; rel="next"'}
json.dump(s, open(sys.argv[1], "w"))
PY
T28J2_RC=0; run_loop_sut "t28j2.out" "t28j2.err" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28J2_RC=$?
check "T28j: MAX_DELIVERY_PAGES emits pagination_cap_reached with hint; Link cycle aborts" bash -c "
  [[ '$T28J1_RC' -ne 0 ]] && grep -q '^redelivery_status=pagination_cap_reached$' '$TMP/t28j1.out' && grep -q 'narrow --since/--until' '$TMP/t28j1.err' \
    && [[ '$T28J2_RC' -ne 0 ]] && grep -q 'pagination cycle' '$TMP/t28j2.err'
"

# T28k: fractional-second delivered_at ordering, --until exclusion of .500Z, whole-second normalized watermark,
# future --since, ungated BOOTSTRAP_NOW_UTC, and 64-bit integer wraparound on --max-redeliveries
init_loop_state "base"
python3 -I - "$LOOP_SERVER_STATE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["delivery_pages"] = {
    "1": [
        # .500Z after --until 04:00:00Z MUST be excluded by --until!
        {"id": 953, "guid": "g-after-until", "delivered_at": "2026-12-24T04:00:00.500Z", "redelivery": False, "status": "500", "status_code": 500, "event": "push", "action": None, "installation_id": 5001, "repository_id": 8801},
        # .500Z 2xx recovery AFTER 03:10:00Z failure MUST suppress the failure!
        {"id": 952, "guid": "g-subsec-ok", "delivered_at": "2026-12-24T03:10:00.500Z", "redelivery": True, "status": "OK", "status_code": 200, "event": "push", "action": None, "installation_id": 5001, "repository_id": 8801},
        {"id": 951, "guid": "g-subsec-ok", "delivered_at": "2026-12-24T03:10:00Z", "redelivery": False, "status": "500", "status_code": 500, "event": "push", "action": None, "installation_id": 5001, "repository_id": 8801},
        # Two fractional failures -> cap 1 emits normalized whole-second last_queued_delivered_at
        {"id": 950, "guid": "g-f2", "delivered_at": "2026-12-24T03:20:00.750Z", "redelivery": False, "status": "500", "status_code": 500, "event": "push", "action": None, "installation_id": 5001, "repository_id": 8801},
        {"id": 949, "guid": "g-f1", "delivered_at": "2026-12-24T03:15:00.250Z", "redelivery": False, "status": "500", "status_code": 500, "event": "push", "action": None, "installation_id": 5001, "repository_id": 8801},
    ]
}
json.dump(s, open(sys.argv[1], "w"))
PY
T28K1_RC=0; run_loop_sut "t28k1.out" "t28k1.err" --stage redeliver-webhooks --max-redeliveries 1 \
  --since 2026-12-24T03:00:00Z --until 2026-12-24T04:00:00Z \
  --register "$VB_REG" --bindings "$VB_BIND_TWO" || T28K1_RC=$?
T28K2_RC=0; run_loop_sut "t28k2.out" "t28k2.err" --stage redeliver-webhooks --since 2026-12-25T00:00:00Z --register "$VB_REG" --bindings "$VB_BIND_EMPTY" || T28K2_RC=$?
T28K3_RC=0; BOOTSTRAP_NOW_UTC=2026-12-24T05:00:00Z bash "$SUT" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z >"$TMP/t28k3.out" 2>"$TMP/t28k3.err" || T28K3_RC=$?
T28K4_RC=0; bash "$SUT" --stage redeliver-webhooks --since 2026-12-24T03:00:00Z --max-redeliveries 18446744073709551617 >"$TMP/t28k4.out" 2>"$TMP/t28k4.err" || T28K4_RC=$?
check "T28k: sub-second timestamps exact, watermark normalized, future --since/ungated clock/2^64+1 cap rejected (rc=2)" bash -c "
  [[ '$T28K1_RC' -eq 0 ]] \
    && grep -q '^eligible_count=2$' '$TMP/t28k1.out' \
    && grep -q '^skipped_already_succeeded_count=1$' '$TMP/t28k1.out' \
    && grep -q '^last_queued_delivered_at=2026-12-24T03:15:00Z$' '$TMP/t28k1.out' \
    && [[ '$T28K2_RC' -eq 2 ]] && grep -q 'cannot be in the future' '$TMP/t28k2.err' \
    && [[ '$T28K3_RC' -eq 2 ]] && grep -q 'BOOTSTRAP_NOW_UTC override refused' '$TMP/t28k3.err' \
    && [[ '$T28K4_RC' -eq 2 ]] && grep -q 'between 1 and 200' '$TMP/t28k4.err'
"

echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
MIN_TOTAL=141
if [[ "$TOTAL" -lt "$MIN_TOTAL" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d/%d checks ran\n' "$TOTAL" "$MIN_TOTAL" >&2
  exit 1
fi
if (( PASS + FAIL != TOTAL )); then
  printf '[FATAL] accounting conservation violated: PASS(%d) + FAIL(%d) != TOTAL(%d)\n' "$PASS" "$FAIL" "$TOTAL" >&2
  exit 1
fi
if [[ "$FAIL" -ne 0 ]]; then
  exit 1
fi
