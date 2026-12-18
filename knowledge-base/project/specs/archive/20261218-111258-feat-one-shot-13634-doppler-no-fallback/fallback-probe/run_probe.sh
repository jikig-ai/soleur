#!/usr/bin/env bash
# Fake-API probe (#13634, task 4.3b): does Doppler CLI 3.75.3 write its fallback file, with and
# without --no-fallback? Talks ONLY to a local HTTPS stub; HOME and --config-dir are scratch.
set -u
P="${PROBE_DIR:?set PROBE_DIR to a scratch dir holding bin/doppler (3.75.3, sha256-verified) and stub/{c,k}.pem}"
cd "$P" || exit 2
cat > stub/server.py <<'PY'
import http.server, json, ssl, sys
SECRETS = {"PROBE_KEY": "fake-value-1", "OTHER_NAME": "fake-value-2",
           "DOPPLER_PROJECT": "p", "DOPPLER_CONFIG": "c", "DOPPLER_ENVIRONMENT": "e"}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        sys.stderr.write("REQ %s\n" % self.path)
        body = json.dumps(SECRETS).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a):
        pass
srv = http.server.HTTPServer(("127.0.0.1", 0), H)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain("stub/c.pem", "stub/k.pem")
srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
print(srv.server_address[1], flush=True)
srv.serve_forever()
PY
python3 -I stub/server.py > stub/port 2> stub/server.log &
SRV=$!
trap 'kill $SRV 2>/dev/null' EXIT
for _ in $(seq 1 100); do [ -s stub/port ] && break; sleep 0.2; done; [ -s stub/port ] || { echo "STUB DID NOT START"; exit 3; }
PORT="$(cat stub/port)"
echo "stub port=$PORT"

arm() {
  local name="$1"; shift
  local H="$P/arm-$name"
  rm -rf "$H"; mkdir -p "$H/cfg"
  local rc=0
  HOME="$H" DOPPLER_TOKEN=dp.st.fakeprobe "$P/bin/doppler" --config-dir "$H/cfg" \
    --api-host "https://127.0.0.1:$PORT" --no-verify-tls --no-check-version "$@" \
    > "$H/out.txt" 2> "$H/err.txt" || rc=$?
  local files
  files="$(find "$H" -path "$H/out.txt" -prune -o -path "$H/err.txt" -prune -o -type f -print | sed "s|$H/||" | sort | tr '\n' ' ')"
  local fb
  fb="$(find "$H/cfg" -type f -path "$H/cfg/fallback/*" | wc -l)"
  echo "ARM $name rc=$rc fallback_files=$fb files=[${files}] out=$(head -c 80 "$H/out.txt" | tr '\n' ' ')"
  [ "$rc" -eq 0 ] || head -3 "$H/err.txt"
}

arm run-control        run --project p --config c -- printenv PROBE_KEY
arm run-no-fallback    run --project p --config c --no-fallback -- printenv PROBE_KEY
arm run-bounded        run --project p --config c --only-secrets PROBE_KEY --no-fallback -- sh -c 'printenv PROBE_KEY; printenv OTHER_NAME || echo OTHER_NAME-absent'
arm dl-json-control    secrets download --no-file --format json --project p --config c
arm dl-json-nofallback secrets download --no-file --no-fallback --format json --project p --config c
arm dl-docker          secrets download --no-file --format docker --project p --config c
echo "requests seen by the stub: $(grep -c '^REQ' stub/server.log)"
