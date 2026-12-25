#!/usr/bin/env bash
# Hermetic integration tests for scripts/ops-github-app-webhook-align.sh (#14427).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SUT="$REPO_ROOT/scripts/ops-github-app-webhook-align.sh"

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

echo "=== ops-github-app-webhook-align.test.sh ==="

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

# 1. Synthesize throwaway 2048-bit RSA key (cq-test-fixtures-synthesized-only).
openssl genrsa 2048 2>/dev/null > "$TMP/synth-ops.pem"
MOCK_BIN="$TMP/bin"
MOCK_TMPFS="$TMP/tmpfs"
STATE_FILE="$TMP/mock-state.json"
LOG_FILE="$TMP/mock-requests.jsonl"
DOPPLER_LOG="$TMP/doppler-calls.log"
PORT_FILE="$TMP/mock-port.txt"
DOPPLER_STATE="$TMP/doppler-state.json"
mkdir -p "$MOCK_BIN" "$MOCK_TMPFS"
: > "$LOG_FILE"
: > "$DOPPLER_LOG"

SYNTH_SECRET="ghwh-synth-ops-webhook-secret-9876543210fedcba"

# 2. Hermetic mock doppler CLI (quoted heredoc).
cat > "$MOCK_BIN/doppler" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'DOPPLER %s\n' "$*" >> "$MOCK_DOPPLER_LOG"
if [[ "${1:-}" != "secrets" || "${2:-}" != "get" ]]; then
  echo "unexpected doppler args: $*" >&2
  exit 1
fi
name="${3:-}"
project=""
config=""
shift 3
while [[ $# -gt 0 ]]; do
  case "$1" in
    --plain) shift ;;
    -p|--project) project="${2:-}"; shift 2 ;;
    -c|--config) config="${2:-}"; shift 2 ;;
    *) shift ;;
  esac
done
if [[ "$name" == "GITHUB_APP_PRIVATE_KEY" ]]; then
  if [[ "$project" != "soleur-github-app" || "$config" != "prd" ]]; then
    echo "wrong project/config for PEM: $project/$config" >&2
    exit 1
  fi
  if [[ "${MOCK_FAIL_PEM:-0}" == "1" ]]; then
    exit 1
  fi
  cat "$MOCK_PEM_FILE"
  exit 0
fi
python3 -I - "$MOCK_DOPPLER_STATE" "$project" "$config" "$name" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
key = f"{sys.argv[2]}/{sys.argv[3]}/{sys.argv[4]}"
val = data.get(key)
if val is None:
    sys.exit(1)
sys.stdout.write(val)
PY
EOF
chmod +x "$MOCK_BIN/doppler"

# 3. Hermetic loopback Python HTTP mock server (quoted heredoc).
cat > "$TMP/mock_server.py" <<'EOF'
import http.server
import json
import os
import sys
import urllib.parse

STATE_PATH = sys.argv[1]
LOG_PATH = sys.argv[2]
PORT_PATH = sys.argv[3]


def load_state():
    with open(STATE_PATH, "r", encoding="utf-8") as f:
        return json.load(f)


def save_state(state):
    with open(STATE_PATH, "w", encoding="utf-8") as f:
        json.dump(state, f)


def log_req(entry):
    with open(LOG_PATH, "a", encoding="utf-8") as f:
        f.write(json.dumps(entry) + "\n")


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body=""):
        self.send_response(code)
        if isinstance(body, (dict, list)):
            raw = json.dumps(body).encode("utf-8")
            self.send_header("Content-Type", "application/json")
        else:
            raw = body.encode("utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        if raw:
            self.wfile.write(raw)

    def _check_jwt(self):
        auth = self.headers.get("Authorization")
        if not auth or not auth.startswith("Bearer "):
            return None
        tok = auth[7:]
        if len(tok.split(".")) != 3:
            return None
        return tok

    def do_GET(self):
        tok = self._check_jwt()
        state = load_state()
        parsed = urllib.parse.urlsplit(self.path)
        log_req({"method": "GET", "path": parsed.path, "jwt": tok or ""})
        if tok is None:
            return self._send(400, {"error": "missing_or_malformed_jwt"})
        if parsed.path == "/app":
            q = state.get("app_statuses") or [200]
            status = q.pop(0) if len(q) > 1 else q[0]
            state["app_statuses"] = q
            save_state(state)
            if status != 200:
                return self._send(status, {"message": f"status {status}"})
            return self._send(200, state["app"])
        return self._send(404, {"message": "unknown route"})

    def do_PATCH(self):
        tok = self._check_jwt()
        length = int(self.headers.get("Content-Length") or "0")
        raw_body = self.rfile.read(length).decode("utf-8", errors="replace") if length else ""
        try:
            parsed_body = json.loads(raw_body) if raw_body else None
        except ValueError:
            parsed_body = None
        state = load_state()
        parsed = urllib.parse.urlsplit(self.path)
        log_req({"method": "PATCH", "path": parsed.path, "jwt": tok or "", "body": parsed_body})
        if tok is None:
            return self._send(400, {"error": "missing_or_malformed_jwt"})
        if parsed.path == "/app/hook/config":
            q = state.get("patch_statuses") or [200]
            status = q.pop(0) if len(q) > 1 else q[0]
            state["patch_statuses"] = q
            save_state(state)
            if status == 200:
                return self._send(200, {"url": (parsed_body or {}).get("url", ""), "content_type": "json"})
            return self._send(status, {"message": f"patch status {status}"})
        return self._send(404, {"message": "unknown route"})


server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
tmp_port = PORT_PATH + ".tmp"
with open(tmp_port, "w", encoding="utf-8") as f:
    f.write(str(server.server_address[1]))
os.replace(tmp_port, PORT_PATH)
server.serve_forever()
EOF

python3 -I "$TMP/mock_server.py" "$STATE_FILE" "$LOG_FILE" "$PORT_FILE" &
SERVER_PID=$!
for _ in $(seq 1 50); do
  [[ -s "$PORT_FILE" ]] && break
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    printf 'FATAL: mock server exited prematurely\n' >&2
    exit 1
  fi
  sleep 0.05
done
if [[ ! -s "$PORT_FILE" ]]; then
  printf 'FATAL: mock server failed to write port file\n' >&2
  exit 1
fi
PORT="$(cat "$PORT_FILE")"
API_BASE="http://127.0.0.1:${PORT}"

write_state() {
  python3 -I - "$STATE_FILE" "$DOPPLER_STATE" "$SYNTH_SECRET" "$1" <<'PY'
import json, sys
state_path, doppler_path, synth_secret, mode = sys.argv[1:5]
state = {
    "app": {"id": 3261325, "slug": "soleur-ai"},
    "app_statuses": [200],
    "patch_statuses": [200],
}
doppler = {
    "soleur/prd/GITHUB_APP_ID": "3261325\n",
    "soleur/prd/GITHUB_APP_WEBHOOK_SECRET": synth_secret + "\r\n",
}
if mode == "retry_401_pass":
    state["patch_statuses"] = [401, 401, 200]
elif mode == "retry_401_exhaust":
    state["patch_statuses"] = [401, 401, 401]
elif mode == "patch_403":
    state["patch_statuses"] = [403]
elif mode == "patch_500":
    state["patch_statuses"] = [500]
elif mode == "wrong_slug":
    state["app"] = {"id": 3261325, "slug": "soleur-customer"}
elif mode == "wrong_id":
    state["app"] = {"id": 987654, "slug": "soleur-ai"}
elif mode == "bool_id":
    state["app"] = {"id": True, "slug": "soleur-ai"}
elif mode == "empty_secret":
    doppler["soleur/prd/GITHUB_APP_WEBHOOK_SECRET"] = "\n"
elif mode == "whitespace_secret":
    doppler["soleur/prd/GITHUB_APP_WEBHOOK_SECRET"] = "   \t \n"
elif mode == "ctrl_secret":
    doppler["soleur/prd/GITHUB_APP_WEBHOOK_SECRET"] = "bad\x07secret\n"
elif mode == "inner_newline_secret":
    doppler["soleur/prd/GITHUB_APP_WEBHOOK_SECRET"] = "line1\nline2\n"
elif mode == "missing_secret":
    del doppler["soleur/prd/GITHUB_APP_WEBHOOK_SECRET"]
json.dump(state, open(state_path, "w", encoding="utf-8"))
json.dump(doppler, open(doppler_path, "w", encoding="utf-8"))
PY
}

run_sut() {
  local out_file="$TMP/$1" err_file="$TMP/$2" pem_file="$3"; shift 3
  PATH="$MOCK_BIN:$PATH" \
    MOCK_PEM_FILE="$pem_file" \
    MOCK_DOPPLER_STATE="$DOPPLER_STATE" \
    MOCK_DOPPLER_LOG="$DOPPLER_LOG" \
    OPS_WEBHOOK_ALIGN_TMPFS_DIR="$MOCK_TMPFS" \
    OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE=1 \
    OPS_WEBHOOK_ALIGN_GITHUB_API_BASE="$API_BASE" \
    OPS_WEBHOOK_ALIGN_RETRY_SLEEP=0 \
    bash "$SUT" "$@" >"$out_file" 2>"$err_file"
}

assert_no_secrets() {
  ! grep -qE "BEGIN [A-Z ]*PRIVATE KEY|Authorization: Bearer|eyJ[A-Za-z0-9_-]{10,}|${SYNTH_SECRET}" "$@"
}

# T1: Syntax + shellcheck -x (fail in CI if shellcheck missing)
check "T1a: script exists and passes bash -n" bash -c "test -f '$SUT' && test -x '$SUT' && bash -n '$SUT'"
if command -v shellcheck >/dev/null 2>&1; then
  check "T1b: script passes shellcheck -x" shellcheck -x "$SUT"
elif [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
  check "T1b: shellcheck required in CI" false
else
  check "T1b: shellcheck unavailable local fallback syntax check" bash -n "$SUT"
fi

# T2: Happy path + idempotent repeat + dev domain + neutral stdout + zero tmpfs residue + RS256 JWT verify
write_state "happy"
: > "$LOG_FILE"
: > "$DOPPLER_LOG"
T2A_RC=0
T2B_RC=0
run_sut "t2a.out" "t2a.err" "$TMP/synth-ops.pem" || T2A_RC=$?
run_sut "t2b.out" "t2b.err" "$TMP/synth-ops.pem" || T2B_RC=$?
check "T2a: happy path + idempotent repeat exit 0 with neutral tokens and zero tmpfs residue" bash -c "
  [[ '$T2A_RC' -eq 0 && '$T2B_RC' -eq 0 ]] \
    && test ! -s '$TMP/t2a.err' && test ! -s '$TMP/t2b.err' \
    && grep -qx 'webhook_align=ok' '$TMP/t2a.out' \
    && grep -qx 'app=soleur-ai' '$TMP/t2a.out' \
    && grep -qx 'domain=app.soleur.ai' '$TMP/t2a.out' \
    && grep -qx 'endpoint=/api/webhooks/github' '$TMP/t2a.out' \
    && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"
check "T2b: happy path sends GET /app then identical PATCH /app/hook/config with valid RS256 JWT and stripped secret" \
  python3 -I - "$LOG_FILE" "$TMP/synth-ops.pem" "$SYNTH_SECRET" "$TMP" <<'PY'
import base64, json, os, subprocess, sys
reqs = [json.loads(line) for line in open(sys.argv[1], "r", encoding="utf-8") if line.strip()]
pem_path, secret, tmp_dir = sys.argv[2:5]
assert len(reqs) == 4, reqs
assert [r["method"] for r in reqs] == ["GET", "PATCH", "GET", "PATCH"], reqs
assert [r["path"] for r in reqs] == ["/app", "/app/hook/config", "/app", "/app/hook/config"], reqs
want_body = {
    "url": "https://app.soleur.ai/api/webhooks/github",
    "content_type": "json",
    "secret": secret,
    "insecure_ssl": "0",
}
assert reqs[1]["body"] == want_body, reqs[1]["body"]
assert reqs[3]["body"] == want_body, reqs[3]["body"]
# Verify RS256 signature on PATCH JWT
tok = reqs[1]["jwt"]
parts = tok.split(".")
assert len(parts) == 3
def dec(p):
    return base64.urlsafe_b64decode(p + "=" * (-len(p) % 4))
hdr = json.loads(dec(parts[0]))
pay = json.loads(dec(parts[1]))
assert hdr == {"alg": "RS256", "typ": "JWT"}, hdr
assert pay.get("iss") == "3261325", pay
assert 0 < pay["exp"] - pay["iat"] <= 600, pay
pub = os.path.join(tmp_dir, "ops-pub.pem")
sig = os.path.join(tmp_dir, "ops-sig.bin")
dat = os.path.join(tmp_dir, "ops-dat.bin")
subprocess.run(["openssl", "pkey", "-in", pem_path, "-pubout", "-out", pub], check=True, capture_output=True)
open(sig, "wb").write(dec(parts[2]))
open(dat, "wb").write(f"{parts[0]}.{parts[1]}".encode("ascii"))
res = subprocess.run(["openssl", "dgst", "-sha256", "-verify", pub, "-signature", sig, dat], capture_output=True)
assert res.returncode == 0, res.stderr
PY
check "T2c: zero secrets in stdout, stderr, or Doppler call log" assert_no_secrets "$TMP/t2a.out" "$TMP/t2a.err" "$TMP/t2b.out" "$TMP/t2b.err" "$DOPPLER_LOG"

write_state "happy"
: > "$LOG_FILE"
T2D_RC=0
run_sut "t2d.out" "t2d.err" "$TMP/synth-ops.pem" --domain app.dev.soleur.ai || T2D_RC=$?
check "T2d: --domain app.dev.soleur.ai patches dev webhook URL and emits prod-target warning" python3 -I - "$LOG_FILE" "$T2D_RC" "$TMP/t2d.out" "$TMP/t2d.err" <<'PY'
import json, sys
reqs = [json.loads(line) for line in open(sys.argv[1], "r", encoding="utf-8") if line.strip()]
assert int(sys.argv[2]) == 0
assert reqs[1]["body"]["url"] == "https://app.dev.soleur.ai/api/webhooks/github", reqs[1]["body"]
assert "domain=app.dev.soleur.ai" in open(sys.argv[3]).read()
assert "WARNING:" in open(sys.argv[4]).read()
PY

write_state "happy"
: > "$LOG_FILE"
T2E_RC=0
run_sut "t2e.out" "t2e.err" "$TMP/synth-ops.pem" --dry-run || T2E_RC=$?
check "T2e: --dry-run verifies GET /app without PATCH, prints webhook_align=dry_run, shreds tmpfs" python3 -I - "$LOG_FILE" "$T2E_RC" "$TMP/t2e.out" "$MOCK_TMPFS" <<'PY'
import json, os, sys
reqs = [json.loads(line) for line in open(sys.argv[1], "r", encoding="utf-8") if line.strip()]
assert int(sys.argv[2]) == 0
assert [r["method"] for r in reqs] == ["GET"], reqs
assert "webhook_align=dry_run" in open(sys.argv[3]).read()
assert os.listdir(sys.argv[4]) == []
PY

# T3: Bounded 401-only retry (2x401->200 passes; 3x401 fails; 403/500/transport fail on attempt 1)
write_state "retry_401_pass"
: > "$LOG_FILE"
T3A_RC=0
run_sut "t3a.out" "t3a.err" "$TMP/synth-ops.pem" || T3A_RC=$?
check "T3a: 2x401 then 200 succeeds on attempt 3 with zero tmpfs residue" python3 -I - "$LOG_FILE" "$T3A_RC" "$MOCK_TMPFS" <<'PY'
import json, os, sys
reqs = [json.loads(line) for line in open(sys.argv[1], "r", encoding="utf-8") if line.strip()]
patches = [r for r in reqs if r["method"] == "PATCH"]
assert int(sys.argv[2]) == 0
assert len(patches) == 3, len(patches)
assert os.listdir(sys.argv[3]) == []
PY

write_state "retry_401_exhaust"
: > "$LOG_FILE"
T3B_RC=0
run_sut "t3b.out" "t3b.err" "$TMP/synth-ops.pem" || T3B_RC=$?
check "T3b: 3x401 exhausts retries, fails non-zero, and shreds tmpfs without leaking secrets" bash -c "
  [[ '$T3B_RC' -ne 0 ]] \
    && [[ \$(grep -c '\"PATCH\"' '$LOG_FILE') -eq 3 ]] \
    && grep -q '401' '$TMP/t3b.err' \
    && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"
check "T3b-noleak: 3x401 stderr/stdout contain zero secrets" assert_no_secrets "$TMP/t3b.out" "$TMP/t3b.err"

write_state "patch_403"
: > "$LOG_FILE"
T3C_RC=0
run_sut "t3c.out" "t3c.err" "$TMP/synth-ops.pem" || T3C_RC=$?
check "T3c: HTTP 403 fails on attempt 1 with zero retries and shreds tmpfs" bash -c "
  [[ '$T3C_RC' -ne 0 ]] && [[ \$(grep -c '\"PATCH\"' '$LOG_FILE') -eq 1 ]] && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"

write_state "patch_500"
: > "$LOG_FILE"
T3D_RC=0
run_sut "t3d.out" "t3d.err" "$TMP/synth-ops.pem" || T3D_RC=$?
check "T3d: HTTP 500 fails on attempt 1 with zero retries and shreds tmpfs" bash -c "
  [[ '$T3D_RC' -ne 0 ]] && [[ \$(grep -c '\"PATCH\"' '$LOG_FILE') -eq 1 ]] && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"

# Transport error (closed loopback port) fails immediately with zero retries
T3E_RC=0
PATH="$MOCK_BIN:$PATH" MOCK_PEM_FILE="$TMP/synth-ops.pem" MOCK_DOPPLER_STATE="$DOPPLER_STATE" \
  MOCK_DOPPLER_LOG="$DOPPLER_LOG" OPS_WEBHOOK_ALIGN_TMPFS_DIR="$MOCK_TMPFS" \
  OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE=1 OPS_WEBHOOK_ALIGN_GITHUB_API_BASE="http://127.0.0.1:1" \
  OPS_WEBHOOK_ALIGN_RETRY_SLEEP=0 bash "$SUT" >"$TMP/t3e.out" 2>"$TMP/t3e.err" || T3E_RC=$?
check "T3e: curl transport error fails non-zero and shreds tmpfs" bash -c "
  [[ '$T3E_RC' -ne 0 ]] && grep -q 'curl rc=' '$TMP/t3e.err' && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"

# T3f: GET /app HTTP 500 fails before any PATCH
write_state "happy"
python3 -I - "$STATE_FILE" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["app_statuses"] = [500]
json.dump(s, open(sys.argv[1], "w"))
PY
: > "$LOG_FILE"
T3F_RC=0
run_sut "t3f.out" "t3f.err" "$TMP/synth-ops.pem" || T3F_RC=$?
check "T3f: GET /app HTTP 500 fails before any PATCH and shreds tmpfs" bash -c "
  [[ '$T3F_RC' -ne 0 ]] && [[ \$(grep -c '\"PATCH\"' '$LOG_FILE') -eq 0 ]] && grep -q 'GET /app returned HTTP 500' '$TMP/t3f.err' && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"

# T3g: Doppler PEM fetch failure aborts before any HTTP call
write_state "happy"
: > "$LOG_FILE"
T3G_RC=0
MOCK_FAIL_PEM=1 run_sut "t3g.out" "t3g.err" "$TMP/synth-ops.pem" || T3G_RC=$?
check "T3g: Doppler PEM fetch failure aborts before any HTTP call and shreds tmpfs" bash -c "
  [[ '$T3G_RC' -ne 0 ]] && test ! -s '$LOG_FILE' && grep -q 'GITHUB_APP_PRIVATE_KEY' '$TMP/t3g.err' && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"

# T4: GET /app identity verification refuses wrong slug, wrong id, or bool id BEFORE any PATCH
for bad_mode in wrong_slug wrong_id bool_id; do
  write_state "$bad_mode"
  : > "$LOG_FILE"
  T4_RC=0
  run_sut "t4-${bad_mode}.out" "t4-${bad_mode}.err" "$TMP/synth-ops.pem" || T4_RC=$?
  check "T4 (${bad_mode}): GET /app mismatch refuses before PATCH and shreds tmpfs" bash -c "
    [[ '$T4_RC' -ne 0 ]] && [[ \$(grep -c '\"PATCH\"' '$LOG_FILE') -eq 0 ]] && grep -q 'mismatch' '$TMP/t4-${bad_mode}.err' && test -z \"\$(ls -A '$MOCK_TMPFS')\"
  "
done

# T5: EVICTED_SEE_ADR_241 PEM and empty/whitespace/control-char/inner-newline webhook secrets rejected before PATCH
printf 'EVICTED_SEE_ADR_241\n' > "$TMP/evicted.pem"
write_state "happy"
: > "$LOG_FILE"
T5A_RC=0
run_sut "t5a.out" "t5a.err" "$TMP/evicted.pem" || T5A_RC=$?
check "T5a: EVICTED_SEE_ADR_241 PEM rejected before any HTTP call" bash -c "
  [[ '$T5A_RC' -ne 0 ]] && test ! -s '$LOG_FILE' && grep -q 'eviction sentinel' '$TMP/t5a.err' && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"

for sec_mode in empty_secret whitespace_secret ctrl_secret inner_newline_secret missing_secret; do
  write_state "$sec_mode"
  : > "$LOG_FILE"
  T5_RC=0
  run_sut "t5-${sec_mode}.out" "t5-${sec_mode}.err" "$TMP/synth-ops.pem" || T5_RC=$?
  check "T5 (${sec_mode}): invalid webhook secret refused before PATCH and shreds tmpfs" bash -c "
    [[ '$T5_RC' -ne 0 ]] && [[ \$(grep -c '\"PATCH\"' '$LOG_FILE') -eq 0 ]] && grep -q 'GITHUB_APP_WEBHOOK_SECRET' '$TMP/t5-${sec_mode}.err' && test -z \"\$(ls -A '$MOCK_TMPFS')\"
  "
done

# T5b: verify tmpfs workdir is 0700 and normalized ops-app.pem is 0600 during execution
MODE_PROBE_BIN="$TMP/mode-probe-bin"
mkdir -p "$MODE_PROBE_BIN"
MODE_LOG="$TMP/mode-probe.txt"
cat > "$MODE_PROBE_BIN/doppler" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [[ "\${3:-}" == "GITHUB_APP_WEBHOOK_SECRET" ]]; then
  find "$MOCK_TMPFS" -maxdepth 1 -mindepth 1 -type d -exec stat -c 'dir=%a' {} \; >> "$MODE_LOG" 2>/dev/null || true
  find "$MOCK_TMPFS" -maxdepth 2 -name 'ops-app.pem' -exec stat -c 'pem=%a' {} \; >> "$MODE_LOG" 2>/dev/null || true
fi
exec "$MOCK_BIN/doppler" "\$@"
EOF
chmod +x "$MODE_PROBE_BIN/doppler"
: > "$MODE_LOG"
write_state "happy"
T5B_RC=0
PATH="$MODE_PROBE_BIN:$MOCK_BIN:$PATH" MOCK_PEM_FILE="$TMP/synth-ops.pem" MOCK_DOPPLER_STATE="$DOPPLER_STATE" \
  MOCK_DOPPLER_LOG="$DOPPLER_LOG" OPS_WEBHOOK_ALIGN_TMPFS_DIR="$MOCK_TMPFS" \
  OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE=1 OPS_WEBHOOK_ALIGN_GITHUB_API_BASE="$API_BASE" \
  OPS_WEBHOOK_ALIGN_RETRY_SLEEP=0 bash "$SUT" >"$TMP/t5b.out" 2>"$TMP/t5b.err" || T5B_RC=$?
check "T5b: live RAM tmpfs workdir is 0700 and PEM file is 0600" bash -c "
  [[ '$T5B_RC' -eq 0 ]] && grep -qx 'dir=700' '$MODE_LOG' && grep -qx 'pem=600' '$MODE_LOG' && test -z \"\$(ls -A '$MOCK_TMPFS')\"
"

# T6: CLI args, origin pinning, tmpfs gating, octal RETRY_SLEEP, xtrace (exit 78) + braceexpand (must-PASS)
T6A_RC=0
bash "$SUT" --domain evil.example.com >"$TMP/t6a.out" 2>"$TMP/t6a.err" || T6A_RC=$?
check "T6a: invalid --domain exits 2 with message" bash -c "[[ '$T6A_RC' -eq 2 ]] && grep -q 'ERROR: --domain' '$TMP/t6a.err'"

T6B_RC=0
bash "$SUT" --unknown-flag >"$TMP/t6b.out" 2>"$TMP/t6b.err" || T6B_RC=$?
check "T6b: unknown flag exits 2 with message" bash -c "[[ '$T6B_RC' -eq 2 ]] && grep -q 'unknown argument' '$TMP/t6b.err'"

T6C_RC=0
OPS_WEBHOOK_ALIGN_GITHUB_API_BASE="https://evil.example" \
  bash "$SUT" >"$TMP/t6c.out" 2>"$TMP/t6c.err" || T6C_RC=$?
check "T6c: non-canonical API base without test seam exits 2 with message" bash -c "[[ '$T6C_RC' -eq 2 ]] && grep -q 'non-canonical API URL' '$TMP/t6c.err'"

T6D_RC=0
OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE=1 OPS_WEBHOOK_ALIGN_GITHUB_API_BASE="https://evil.example" \
  bash "$SUT" >"$TMP/t6d.out" 2>"$TMP/t6d.err" || T6D_RC=$?
check "T6d: non-loopback non-canonical API base with test seam exits 2 with message" bash -c "[[ '$T6D_RC' -eq 2 ]] && grep -q 'requires loopback' '$TMP/t6d.err'"

T6E_RC=0
OPS_WEBHOOK_ALIGN_TMPFS_DIR="$MOCK_TMPFS" \
  bash "$SUT" >"$TMP/t6e.out" 2>"$TMP/t6e.err" || T6E_RC=$?
check "T6e: OPS_WEBHOOK_ALIGN_TMPFS_DIR without test seam exits 2 with message" bash -c "[[ '$T6E_RC' -eq 2 ]] && grep -q 'OPS_WEBHOOK_ALIGN_TMPFS_DIR override refused' '$TMP/t6e.err'"

T6F_RC=0
bash -x "$SUT" >"$TMP/t6f.out" 2>"$TMP/t6f.err" || T6F_RC=$?
check "T6f: bash -x exits 78 before reading credentials" bash -c "[[ '$T6F_RC' -eq 78 ]] && grep -q 'refusing to run under xtrace' '$TMP/t6f.err'"

T6G_RC=0
env SHELLOPTS=xtrace bash "$SUT" >"$TMP/t6g.out" 2>"$TMP/t6g.err" || T6G_RC=$?
check "T6g: SHELLOPTS=xtrace exits 78 before reading credentials" bash -c "[[ '$T6G_RC' -eq 78 ]] && grep -q 'refusing to run under xtrace' '$TMP/t6g.err'"

T6I_RC=0
OPS_WEBHOOK_ALIGN_RETRY_SLEEP=08 bash "$SUT" >"$TMP/t6i.out" 2>"$TMP/t6i.err" || T6I_RC=$?
check "T6i: leading-zero OPS_WEBHOOK_ALIGN_RETRY_SLEEP=08 exits 2" bash -c "[[ '$T6I_RC' -eq 2 ]] && grep -q 'leading zeros' '$TMP/t6i.err'"

write_state "happy"
: > "$LOG_FILE"
T6H_RC=0
env SHELLOPTS=braceexpand PATH="$MOCK_BIN:$PATH" \
  MOCK_PEM_FILE="$TMP/synth-ops.pem" MOCK_DOPPLER_STATE="$DOPPLER_STATE" MOCK_DOPPLER_LOG="$DOPPLER_LOG" \
  OPS_WEBHOOK_ALIGN_TMPFS_DIR="$MOCK_TMPFS" OPS_WEBHOOK_ALIGN_ALLOW_INSECURE_API_BASE=1 \
  OPS_WEBHOOK_ALIGN_GITHUB_API_BASE="$API_BASE" OPS_WEBHOOK_ALIGN_RETRY_SLEEP=0 \
  bash "$SUT" >"$TMP/t6h.out" 2>"$TMP/t6h.err" || T6H_RC=$?
check "T6h: SHELLOPTS=braceexpand must-PASS (no false xtrace refusal)" test "$T6H_RC" -eq 0

# T7: S4 bc_curl self-check (verifies lib/bearer-curl.sh sourcing + refused argv flags return 64)
check "T7: S4 bc_curl sourced and refuses Authorization header / --config on argv" bash -c "
  grep -qE '^[[:space:]]*source \"\\\$SCRIPT_DIR/lib/bearer-curl\\.sh\"' '$SUT' \
    && grep -qE '^[[:space:]]*code=\"\\\$\\(bc_curl ops-github-app-webhook-align' '$SUT' \
    && (
      source '$REPO_ROOT/scripts/lib/bearer-curl.sh'
      _T='synth-token-123'
      rc1=0; bc_curl test-s4 'Authorization:Bearer :_T' -- -H 'Authorization: Bearer leak' https://127.0.0.1 >/dev/null 2>&1 || rc1=\$?
      rc2=0; bc_curl test-s4 'Authorization:Bearer :_T' -- --config /etc/hosts https://127.0.0.1 >/dev/null 2>&1 || rc2=\$?
      [[ \$rc1 -eq 64 && \$rc2 -eq 64 ]]
    )
"

# T8: Static credential-partition scanner with positive + negative fixture controls
scan_ops_partition() {
  python3 -I - "$1" <<'PY'
import re, sys
text = open(sys.argv[1], "r", encoding="utf-8").read()
pat = re.compile(r"CUSTOMER_GITHUB_APP_|soleur-customer|github-customer")
hits = [
    f"line {i}: {line.strip()}"
    for i, line in enumerate(text.splitlines(), 1)
    if pat.search(line)
]
if hits:
    sys.stderr.write("PARTITION_VIOLATION:\n" + "\n".join(hits) + "\n")
    sys.exit(1)
PY
}
printf '#!/usr/bin/env bash\necho ok\n' > "$TMP/part-clean.sh"
printf '#!/usr/bin/env bash\nfoo=CUSTOMER_GITHUB_APP_WEBHOOK_SECRET\n' > "$TMP/part-dirty.sh"
check "T8a: static partition scanner positive control passes clean fixture" scan_ops_partition "$TMP/part-clean.sh"
neg_part_rc=0
scan_ops_partition "$TMP/part-dirty.sh" >/dev/null 2>&1 || neg_part_rc=$?
check "T8b: static partition scanner negative control rejects dirty fixture" test "$neg_part_rc" -ne 0
check "T8c: ops-github-app-webhook-align.sh has zero customer credential/endpoint references" scan_ops_partition "$SUT"

# Assertion-count floor (ADR-193: direct printf + exit 1, never through check()).
MIN_TOTAL=38
if [[ "$TOTAL" -lt "$MIN_TOTAL" ]]; then
  printf 'FATAL: assertion floor violated (%d < %d)\n' "$TOTAL" "$MIN_TOTAL" >&2
  exit 1
fi
if (( PASS + FAIL != TOTAL )); then
  printf 'FATAL: accounting conservation violated: PASS(%d) + FAIL(%d) != TOTAL(%d)\n' "$PASS" "$FAIL" "$TOTAL" >&2
  exit 1
fi

echo "=== ops-github-app-webhook-align.test.sh: ${PASS}/${TOTAL} passed, ${FAIL} failed ==="
[[ "$FAIL" -eq 0 ]]
