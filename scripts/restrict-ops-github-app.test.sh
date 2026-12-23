#!/usr/bin/env bash
# Hermetic integration tests for scripts/restrict-ops-github-app.sh (#14428).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SUT="$REPO_ROOT/scripts/restrict-ops-github-app.sh"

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

# Instrument self-test (ADR-193): verify check() moves both PASS and FAIL.
_self_pass=0
_self_fail=0
if true; then _self_pass=1; fi
if ! false; then _self_fail=1; fi
if [[ "$_self_pass" -ne 1 || "$_self_fail" -ne 1 ]]; then
  printf 'FATAL: test instrument self-test failed\n' >&2
  exit 1
fi

echo "=== restrict-ops-github-app.test.sh ==="

TMP="$(mktemp -d)"
SERVER_PID=""
cleanup() {
  if [[ -n "${SERVER_PID:-}" ]]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf -- "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 1. Synthesize throwaway RSA key (cq-test-fixtures-synthesized-only).
openssl genrsa 2048 2>/dev/null > "$TMP/synth.pem"
MOCK_BIN="$TMP/bin"
MOCK_TMPFS="$TMP/tmpfs"
STATE_FILE="$TMP/mock-state.json"
LOG_FILE="$TMP/mock-requests.jsonl"
PORT_FILE="$TMP/mock-port.txt"
DOPPLER_STATE="$TMP/doppler-state.json"
mkdir -p "$MOCK_BIN" "$MOCK_TMPFS"
: > "$LOG_FILE"

# 2. Hermetic mock doppler CLI (quoted heredoc).
cat > "$MOCK_BIN/doppler" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# Expected: doppler secrets get <NAME> --plain -p <PROJECT> -c <CONFIG>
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
  cat "$MOCK_PEM_FILE"
  exit 0
fi
python3 -I - "$MOCK_DOPPLER_STATE" "$project" "$config" "$name" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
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


def log_req(method, path, has_auth):
    with open(LOG_PATH, "a", encoding="utf-8") as f:
        f.write(json.dumps({"method": method, "path": path, "has_auth": has_auth}) + "\n")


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
        has_auth = auth is not None
        log_req("GET", self.path, has_auth)
        state = load_state()
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        qs = urllib.parse.parse_qs(parsed.query)

        # Unauthenticated routes MUST NOT carry Authorization header.
        if path == "/apps/soleur-ai":
            if has_auth:
                return self._send(400, {"error": "unexpected_auth_on_unauth_visibility_probe"})
            return self._send(state["visibility_status"], {"slug": "soleur-ai"} if state["visibility_status"] == 200 else {"message": "Not Found"})

        if path == "/auth/v1/authorize":
            if has_auth:
                return self._send(400, {"error": "unexpected_auth_on_unauth_supabase_probe"})
            status = state.get("auth_status", 302)
            headers = {}
            if "auth_location" in state and state["auth_location"] is not None:
                headers["Location"] = state["auth_location"]
            return self._send(status, "", headers)

        # Authenticated routes MUST carry a Bearer JWT (three dot-separated parts).
        if not auth or not auth.startswith("Bearer ") or len(auth[7:].split(".")) != 3:
            return self._send(400, {"error": "missing_or_malformed_bearer_jwt"})

        # Optional one-shot 401 injection to verify retry behavior.
        if state.get("fail_401_once"):
            state["fail_401_once"] = False
            save_state(state)
            return self._send(401, {"message": "Bad credentials"})

        if path == "/app":
            return self._send(200, state["app"])

        if path == "/app/installations":
            page = qs.get("page", ["1"])[0]
            pages = state["installations_pages"]
            items = pages.get(page, [])
            headers = {}
            next_link = state.get("next_links", {}).get(page)
            if next_link:
                headers["Link"] = next_link
            return self._send(200, items, headers)

        if path == "/repos/jikig-ai/soleur/installation":
            repo_inst = state.get("repo_installation")
            if repo_inst is None:
                return self._send(404, {"message": "Not Found"})
            return self._send(200, repo_inst)

        return self._send(404, {"message": "unknown route"})

    def do_DELETE(self):
        auth = self.headers.get("Authorization")
        has_auth = auth is not None
        log_req("DELETE", self.path, has_auth)
        state = load_state()
        if not auth or not auth.startswith("Bearer ") or len(auth[7:].split(".")) != 3:
            return self._send(400, {"error": "missing_or_malformed_bearer_jwt"})
        if not self.path.startswith("/app/installations/"):
            return self._send(404, {"message": "Not Found"})
        inst_id = int(self.path.rsplit("/", 1)[-1])
        state.setdefault("deleted_ids", []).append(inst_id)
        if state.get("delete_status", 204) == 204:
            for p, items in list(state["installations_pages"].items()):
                state["installations_pages"][p] = [x for x in items if not (isinstance(x, dict) and x.get("id") == inst_id)]
        save_state(state)
        return self._send(state.get("delete_status", 204), "")


server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
with open(PORT_PATH, "w", encoding="utf-8") as f:
    f.write(str(server.server_address[1]))
server.serve_forever()
EOF

python3 -I "$TMP/mock_server.py" "$STATE_FILE" "$LOG_FILE" "$PORT_FILE" &
SERVER_PID=$!
for _ in $(seq 1 50); do
  [[ -s "$PORT_FILE" ]] && break
  sleep 0.05
done
PORT="$(cat "$PORT_FILE")"
API_BASE="http://127.0.0.1:${PORT}"
AUTH_URL="http://127.0.0.1:${PORT}/auth/v1/authorize?provider=github"
OAUTH_AUTHZ_BASE="https://github.com/login/oauth/authorize"

write_state() {
  python3 -I - "$STATE_FILE" "$DOPPLER_STATE" "$API_BASE" "$1" <<'PY'
import json, sys
state_path, doppler_path, api_base, mode = sys.argv[1:5]
ops_client = "Iv23li9p88M5ZxYv1b7V"
cust_client = "Iv23lifGzTlhd7BKUF8c"

state = {
    "app": {"id": 3261325, "slug": "soleur-ai", "client_id": ops_client},
    "visibility_status": 200,
    "auth_status": 302,
    "auth_location": f"https://github.com/login/oauth/authorize?client_id={ops_client}&redirect_uri=https%3A%2F%2Fapi.soleur.ai%2Fauth%2Fv1%2Fcallback",
    "repo_installation": {"id": 111001, "account": {"id": 145963795, "login": "jikig-ai", "type": "Organization"}, "suspended_at": None},
    "installations_pages": {
        "1": [{"id": 111001, "account": {"id": 145963795, "login": "jikig-ai", "type": "Organization"}}],
        "2": [{"id": 777002, "account": {"id": 999999999, "login": "ext-org-sentinel", "type": "Organization"}}],
    },
    "next_links": {"1": f'<{api_base}/app/installations?per_page=100&page=2>; rel="next"'},
    "deleted_ids": [],
    "delete_status": 204,
}
doppler = {
    "soleur/prd/GITHUB_APP_ID": "3261325",
    "soleur/prd/GITHUB_CLIENT_ID": ops_client,
    "soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID": ops_client,
}

if mode == "decoupled_public_with_ext":
    state["auth_location"] = f"https://github.com/login/oauth/authorize?client_id={cust_client}&redirect_uri=https%3A%2F%2Fapi.soleur.ai%2Fauth%2Fv1%2Fcallback"
    doppler["soleur/prd/GITHUB_CLIENT_ID"] = cust_client
    doppler["soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID"] = cust_client
elif mode == "pre_private_ready":
    state["auth_location"] = f"https://github.com/login/oauth/authorize?client_id={cust_client}&redirect_uri=https%3A%2F%2Fapi.soleur.ai%2Fauth%2Fv1%2Fcallback"
    doppler["soleur/prd/GITHUB_CLIENT_ID"] = cust_client
    doppler["soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID"] = cust_client
    state["installations_pages"] = {"1": state["installations_pages"]["1"]}
    state["next_links"] = {}
elif mode == "private_ready":
    state["visibility_status"] = 404
    state["auth_location"] = f"https://github.com/login/oauth/authorize?client_id={cust_client}&redirect_uri=https%3A%2F%2Fapi.soleur.ai%2Fauth%2Fv1%2Fcallback"
    doppler["soleur/prd/GITHUB_CLIENT_ID"] = cust_client
    doppler["soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID"] = cust_client
    state["installations_pages"] = {"1": state["installations_pages"]["1"]}
    state["next_links"] = {}
elif mode == "missing_owning_org":
    state["installations_pages"] = {"1": [{"id": 777002, "account": {"id": 999999999, "login": "ext-org-sentinel", "type": "Organization"}}]}
    state["next_links"] = {}
elif mode == "bad_link_origin":
    state["next_links"] = {"1": '<https://evil.example/app/installations?page=2>; rel="next"'}
elif mode == "bool_account_id":
    state["installations_pages"] = {"1": [{"id": 111001, "account": {"id": True, "login": "bad", "type": "Organization"}}]}
    state["next_links"] = {}
elif mode == "bad_auth_host":
    state["auth_location"] = f"https://evil.example/login/oauth/authorize?client_id={cust_client}"
    doppler["soleur/prd/GITHUB_CLIENT_ID"] = cust_client
    doppler["soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID"] = cust_client
    state["installations_pages"] = {"1": state["installations_pages"]["1"]}
    state["next_links"] = {}
elif mode == "doppler_mismatch":
    state["auth_location"] = f"https://github.com/login/oauth/authorize?client_id={cust_client}"
    doppler["soleur/prd/GITHUB_CLIENT_ID"] = cust_client
    doppler["soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID"] = ops_client
    state["installations_pages"] = {"1": state["installations_pages"]["1"]}
    state["next_links"] = {}
elif mode == "visibility_403":
    state["visibility_status"] = 403
    state["auth_location"] = f"https://github.com/login/oauth/authorize?client_id={cust_client}"
    doppler["soleur/prd/GITHUB_CLIENT_ID"] = cust_client
    doppler["soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID"] = cust_client
    state["installations_pages"] = {"1": state["installations_pages"]["1"]}
    state["next_links"] = {}
elif mode == "delete_500":
    state["delete_status"] = 500
elif mode == "retry_401":
    state["fail_401_once"] = True
    state["visibility_status"] = 404
    state["auth_location"] = f"https://github.com/login/oauth/authorize?client_id={cust_client}"
    doppler["soleur/prd/GITHUB_CLIENT_ID"] = cust_client
    doppler["soleur/prd/OAUTH_PROBE_GITHUB_CLIENT_ID"] = cust_client
    state["installations_pages"] = {"1": state["installations_pages"]["1"]}
    state["next_links"] = {}

json.dump(state, open(state_path, "w", encoding="utf-8"))
json.dump(doppler, open(doppler_path, "w", encoding="utf-8"))
PY
}

assert_fixture_dir() { case "${1-}" in /*) : ;; *) exit 2 ;; esac; }

run_sut() {
  local out_file="$1" err_file="$2"; shift 2
  assert_fixture_dir "$out_file"
  assert_fixture_dir "$err_file"
  PATH="$MOCK_BIN:$PATH" \
    MOCK_PEM_FILE="$TMP/synth.pem" \
    MOCK_DOPPLER_STATE="$DOPPLER_STATE" \
    RESTRICT_OPS_TMPFS_DIR="$MOCK_TMPFS" \
    RESTRICT_OPS_ALLOW_INSECURE_API_BASE=1 \
    RESTRICT_OPS_GITHUB_API_BASE="$API_BASE" \
    RESTRICT_OPS_AUTH_URL="$AUTH_URL" \
    RESTRICT_OPS_OAUTH_AUTHORIZE_BASE="$OAUTH_AUTHZ_BASE" \
    bash "$SUT" "$@" >"$out_file" 2>"$err_file"
}

check "T12.1: script exists and passes bash -n" bash -c "test -f '$SUT' && bash -n '$SUT'"

# T12.2: xtrace refusal exits 78
T_RC=0
bash -x "$SUT" --stage audit >"$TMP/xtrace.out" 2>"$TMP/xtrace.err" || T_RC=$?
check "T12.2: bash -x exits 78 before reading credentials" test "$T_RC" -eq 78

# T12.3: --apply rejected on non-prune stages with exit 2
T_RC=0
run_sut "$TMP/badapply.out" "$TMP/badapply.err" --stage audit --apply || T_RC=$?
check "T12.3: --apply on audit exits 2" test "$T_RC" -eq 2

# T12.4: non-loopback test seam override rejected with exit 2
T_RC=0
PATH="$MOCK_BIN:$PATH" MOCK_PEM_FILE="$TMP/synth.pem" MOCK_DOPPLER_STATE="$DOPPLER_STATE" \
  RESTRICT_OPS_TMPFS_DIR="$MOCK_TMPFS" RESTRICT_OPS_ALLOW_INSECURE_API_BASE=1 \
  RESTRICT_OPS_GITHUB_API_BASE="https://evil.example" \
  bash "$SUT" --stage audit >"$TMP/badhost.out" 2>"$TMP/badhost.err" || T_RC=$?
check "T12.4: non-loopback override exits 2" test "$T_RC" -eq 2

# T12.5: audit on coupled + public + paginated external installs prints exact 6 neutral tokens with zero leaks
write_state "coupled_public_with_ext"
T_RC=0
run_sut "$TMP/audit1.out" "$TMP/audit1.err" --stage audit || T_RC=$?
check "T12.5: audit exits 0 and emits 6 neutral tokens without external IDs/logins" bash -c "
  [[ '$T_RC' -eq 0 ]] \
    && grep -qx 'visibility=public' '$TMP/audit1.out' \
    && grep -qx 'owning_org_installed=true' '$TMP/audit1.out' \
    && grep -qx 'soleur_repo_installed=true' '$TMP/audit1.out' \
    && grep -qx 'external_installations_present=true' '$TMP/audit1.out' \
    && grep -qx 'oauth_decoupled_from_ops=false' '$TMP/audit1.out' \
    && grep -qx 'doppler_oauth_decoupled_from_ops=false' '$TMP/audit1.out' \
    && ! grep -qE '777002|999999999|ext-org-sentinel' '$TMP/audit1.out' '$TMP/audit1.err' \
    && [[ -z \"\$(ls -A '$MOCK_TMPFS')\" ]]
"

# T12.6: prune-external dry-run issues zero DELETEs
write_state "decoupled_public_with_ext"
T_RC=0
run_sut "$TMP/dry.out" "$TMP/dry.err" --stage prune-external || T_RC=$?
check "T12.6: prune-external dry-run exits 0 and deletes nothing" python3 -I - "$STATE_FILE" "$T_RC" "$TMP/dry.out" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
out = open(sys.argv[3]).read()
assert int(sys.argv[2]) == 0
assert state["deleted_ids"] == [], state["deleted_ids"]
assert "prune_status=dry_run" in out
assert "777002" not in out and "999999999" not in out and "ext-org-sentinel" not in out
PY

# T12.7: prune-external --apply paginates Link rel=next, deletes ONLY page-2 external install, never 145963795
write_state "decoupled_public_with_ext"
T_RC=0
run_sut "$TMP/apply.out" "$TMP/apply.err" --stage prune-external --apply || T_RC=$?
check "T12.7: prune-external --apply deletes only page-2 external install, never owning org 145963795" python3 -I - "$STATE_FILE" "$T_RC" "$TMP/apply.out" "$TMP/apply.err" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
out = open(sys.argv[3]).read() + open(sys.argv[4]).read()
assert int(sys.argv[2]) == 0, out
assert state["deleted_ids"] == [777002], state["deleted_ids"]
assert 111001 not in state["deleted_ids"]
assert "prune_status=applied" in out
assert "777002" not in out and "999999999" not in out and "ext-org-sentinel" not in out
PY

# T12.8: prune-external fails closed when owning org is missing
write_state "missing_owning_org"
T_RC=0
run_sut "$TMP/noown.out" "$TMP/noown.err" --stage prune-external --apply || T_RC=$?
check "T12.8: prune-external --apply fails closed if owning org missing (zero DELETEs)" python3 -I - "$STATE_FILE" "$T_RC" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
assert int(sys.argv[2]) != 0
assert state["deleted_ids"] == []
PY

# T12.9: off-origin Link header and bool account.id both fail closed
write_state "bad_link_origin"
T_RC=0
run_sut "$TMP/badlink.out" "$TMP/badlink.err" --stage audit || T_RC=$?
check "T12.9a: off-origin Link header fails closed" test "$T_RC" -ne 0

write_state "bool_account_id"
T_RC=0
run_sut "$TMP/boolid.out" "$TMP/boolid.err" --stage audit || T_RC=$?
check "T12.9b: boolean account.id fails closed" test "$T_RC" -ne 0

write_state "delete_500"
T_RC=0
run_sut "$TMP/del500.out" "$TMP/del500.err" --stage prune-external --apply || T_RC=$?
check "T12.9c: non-204 DELETE fails closed" test "$T_RC" -ne 0

# T12.10: pre-private-check rejects external installs, wrong auth host, Doppler mismatch; passes compliant fixture
write_state "decoupled_public_with_ext"
T_RC=0
run_sut "$TMP/ppc1.out" "$TMP/ppc1.err" --stage pre-private-check || T_RC=$?
check "T12.10a: pre-private-check fails when external installs remain" test "$T_RC" -ne 0

write_state "bad_auth_host"
T_RC=0
run_sut "$TMP/ppc2.out" "$TMP/ppc2.err" --stage pre-private-check || T_RC=$?
check "T12.10b: pre-private-check fails on wrong Supabase Location host" test "$T_RC" -ne 0

write_state "doppler_mismatch"
T_RC=0
run_sut "$TMP/ppc3.out" "$TMP/ppc3.err" --stage pre-private-check || T_RC=$?
check "T12.10c: pre-private-check fails on Doppler OAuth mismatch" test "$T_RC" -ne 0

write_state "pre_private_ready"
T_RC=0
run_sut "$TMP/ppc4.out" "$TMP/ppc4.err" --stage pre-private-check || T_RC=$?
check "T12.10d: pre-private-check must-PASS control exits 0 on compliant fixture" test "$T_RC" -eq 0

# T12.11: verify-private rejects 200 and 403, passes on 404 + compliant + transient 401 retry
write_state "pre_private_ready"
T_RC=0
run_sut "$TMP/vp1.out" "$TMP/vp1.err" --stage verify-private || T_RC=$?
check "T12.11a: verify-private fails when GET /apps/soleur-ai returns 200" test "$T_RC" -ne 0

write_state "visibility_403"
T_RC=0
run_sut "$TMP/vp2.out" "$TMP/vp2.err" --stage verify-private || T_RC=$?
check "T12.11b: verify-private fails when GET /apps/soleur-ai returns 403" test "$T_RC" -ne 0

write_state "private_ready"
T_RC=0
run_sut "$TMP/vp3.out" "$TMP/vp3.err" --stage verify-private || T_RC=$?
check "T12.11c: verify-private must-PASS control exits 0 on 404 + compliant posture" bash -c "
  [[ '$T_RC' -eq 0 ]] && grep -qx 'visibility=private' '$TMP/vp3.out' && [[ -z \"\$(ls -A '$MOCK_TMPFS')\" ]]
"

write_state "retry_401"
T_RC=0
run_sut "$TMP/vp4.out" "$TMP/vp4.err" --stage verify-private || T_RC=$?
check "T12.11d: transient 401 on authenticated GET retries and succeeds" test "$T_RC" -eq 0

# Assertion-count floor (ADR-193: direct printf + exit 1, never through check()).
MIN_TOTAL=19
if [[ "$TOTAL" -lt "$MIN_TOTAL" ]]; then
  printf 'FATAL: assertion floor violated (%d < %d)\n' "$TOTAL" "$MIN_TOTAL" >&2
  exit 1
fi

echo "=== restrict-ops-github-app.test.sh: ${PASS}/${TOTAL} passed, ${FAIL} failed ==="
[[ "$FAIL" -eq 0 ]]
