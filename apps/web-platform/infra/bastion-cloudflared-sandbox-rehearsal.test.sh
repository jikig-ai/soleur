#!/usr/bin/env bash
# Real-binary systemd service sandboxing rehearsal for soleur-cloudflared.service (#14931).
#
# Tier A (offline, always runs):
#   - Extracts /etc/systemd/system/soleur-cloudflared.service and the pinned
#     `bastion-connector.sh install <ver> <sha256>` directly from bastion-cloud-init.yml
#     inside `%{ if bastion_tunnel_connector ~}`, asserting zero template interpolations.
#   - Cross-checks version + sha256 against cloudflared.provenance.md.
#   - Verifies all 21 hardened directives are present in [Service] (no SystemCallErrorNumber).
#   - Runs fail-closed unit self-tests for template-token rejection, sha256 mismatch, and
#     bcs_build_verdict.
#
# Tier B (Ubuntu 26.04 systemd PID 1 container + real pinned cloudflared binary):
#   - Live Proof 1: unmodified soleur-cloudflared.service + real /usr/bin/cloudflared
#     (systemd-analyze --man=no verify empty stderr + BogusDirective negative control,
#     :20241/diag/tunnel UUID, /metrics, /proc/<MainPID>/status kernel flags, api.cftunnel.com
#     GET /v1/root-ca hit, /proc/<MainPID>/mountinfo ro + /systemd/inaccessible/, systemctl show).
#   - Live Proof 2: Type=notify AF_UNIX from MainPID + ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id
#     delivering fresh UUID connector_id to Sentry stub with zero TUNNEL_TOKEN leakage.
#   - Live Proof 3: un-sandboxed control vs bcs-neg-probe.service enforcing InaccessiblePaths,
#     ProtectSystem=strict (EROFS), RestrictAddressFamilies (AF_INET6 EAFNOSUPPORT),
#     IPAddressDeny=169.254.169.254/32 (EPERM), and MemoryDenyWriteExecute=yes (EPERM/EACCES).
#
# Accepted residuals:
#   - Live external :7844 QUIC/HTTP2 edge registration and cloudflared's own connectedSignal sd_notify
#     cannot run offline without a real Cloudflare Tunnel token and external edge access.
#   - Extracts ./usr/bin/cloudflared via `dpkg-deb --fsys-tarfile | tar` rather than `dpkg -i` to
#     comply with apt-bounded.test.sh RAW_RE (dpkg -i is exercised on real boot by bastion-connector.sh).
#
# Local opt-out: BCS_TIERB=0 skips Tier B locally (refused under CI / GITHUB_ACTIONS).
# Presence under apps/web-platform/infra/ IS registration (run-registered-suites.sh).
# shellcheck disable=SC1090  # lib/apt-bounded.sh path is computed from script location
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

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

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TPL="${DIR}/bastion-cloud-init.yml"
CONN_SH="${DIR}/bastion-connector.sh"
PROV_MD="${DIR}/cloudflared.provenance.md"
GDR_SH="${DIR}/git-data-runcmd-rehearsal.test.sh"
APT_LIB="${DIR}/lib/apt-bounded.sh"
APT_BUDGET_S=150
TIERB_ROWS=21

passes=0
fails=0
skipped=0
cases=0
FAILURES=()

pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILURES+=("$1"); printf '  FAIL %s\n' "$1"; [[ -z "${2:-}" ]] || printf '       %s\n' "$(head -c 700 <<<"$2")"; }
arm_skip() { skipped=$((skipped + $1)); printf 'SKIP (loud): BCS-TIERB (%s rows): %s\n' "$1" "$2"; }
skip_tierb() { cases=$((cases + TIERB_ROWS)); arm_skip "$TIERB_ROWS" "$1"; }
chk() {
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then
    pass "$1"
  else
    fail "$1" "${3:-}"
  fi
}

# INSTRUMENT SELF-TEST (ADR-193): drive both verdict helpers inside a subshell and refuse to continue
# unless counters and failure ledger all moved. Reported via printf + exit, never via fail().
_st="$( { pass st-a; fail st-b; } >/dev/null 2>&1; printf '%s %s %s' "$passes" "$fails" "${#FAILURES[@]}" )"
if [[ "$_st" != "1 1 1" ]]; then
  printf 'FATAL: INSTRUMENT BROKEN (got "%s", want "1 1 1")\n' "$_st" >&2
  exit 2
fi

harness() { printf 'HARNESS: %s\n' "$1" >&2; exit 2; }
for _f in "$TPL" "$CONN_SH" "$PROV_MD" "$GDR_SH" "$APT_LIB"; do
  [[ -s "$_f" ]] || harness "missing $_f"
done
command -v python3 >/dev/null 2>&1 || harness "python3 is required"
command -v sha256sum >/dev/null 2>&1 || harness "sha256sum is required"
command -v curl >/dev/null 2>&1 || harness "curl is required"
# shellcheck disable=SC1091  # lib/apt-bounded.sh path is checked at runtime above
. "$APT_LIB"

UBUNTU_BASE="$(sed -nE "s/^UBUNTU_BASE='(ubuntu:26\.04@sha256:[0-9a-f]{64})'/\1/p" "$GDR_SH" | head -1)"
[[ -n "$UBUNTU_BASE" ]] || harness "could not read pinned UBUNTU_BASE from $GDR_SH"

WORK="$(mktemp -d "${TMPDIR}/bcs.XXXXXX")" || harness "mktemp failed"
assert_fixture_dir "$WORK"

TIERB_CTR=""
cleanup() {
  if [[ -n "$TIERB_CTR" ]]; then
    docker rm -f "$TIERB_CTR" "$TIERB_CTR-build" >/dev/null 2>&1 || true
  fi
  assert_fixture_dir "$WORK"
  chmod -R u+rwX "$WORK" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Verdict classifier for the Tier B image-build docker run: ok | skip | fail.
bcs_build_verdict() {
  local rc="$1" log="$2"
  if [ "$rc" -eq 0 ]; then
    echo ok
  elif [ "$rc" -eq 100 ] && grep -qx FIXTURE_APT_FAILED "$log"; then
    echo skip
  elif [ "$rc" -eq 125 ]; then
    echo skip
  else
    echo fail
  fi
}

# Verify a local file against an expected 64-hex sha256 digest (fail-closed on any mismatch).
verify_deb_sha256() {
  local file="$1" want="$2" got
  [[ -s "$file" && "$want" =~ ^[0-9a-f]{64}$ ]] || return 1
  got="$(sha256sum "$file" | awk '{print $1}')"
  [[ "$got" == "$want" ]]
}

# Extract soleur-cloudflared.service and the pinned cloudflared install ver+sha from a bastion template.
# Fails closed if either sits outside `if bastion_tunnel_connector` or contains any template token.
extract_from_template() {
  local tpl="$1" out_unit="$2" out_pin="$3"
  assert_fixture_dir "$WORK"
  python3 - "$tpl" "$out_unit" "$out_pin" <<'PY'
import re, sys
tpl_path, out_unit, out_pin = sys.argv[1:]
lines = open(tpl_path, encoding="utf-8").read().splitlines()

# Collect connector-guarded blocks verbatim.
depth = 0
in_conn = False
conn_blocks = []
cur = []
for ln in lines:
    s = ln.strip()
    if re.match(r"^%\{\s*if\s+bastion_tunnel_connector\s*~\}$", s):
        if in_conn:
            sys.exit("nested bastion_tunnel_connector block")
        in_conn = True
        depth = 1
        cur = []
        continue
    if in_conn:
        if re.match(r"^%\{\s*if\b", s):
            depth += 1
        elif re.match(r"^%\{\s*endif\b", s):
            depth -= 1
            if depth == 0:
                conn_blocks.append("\n".join(cur))
                in_conn = False
                continue
        cur.append(ln)

if in_conn or not conn_blocks:
    sys.exit("unbalanced or missing bastion_tunnel_connector blocks")

joined = "\n".join(conn_blocks)

# Extract soleur-cloudflared.service content block.
unit_pat = re.compile(
    r"^  - path: /etc/systemd/system/soleur-cloudflared\.service\n"
    r"    content: \|\n"
    r"((?:      .*\n)+)"
    r"    owner: root:root\n"
    r"    permissions: '0644'",
    re.M,
)
um = unit_pat.findall(joined)
if len(um) != 1:
    sys.exit(f"expected exactly 1 soleur-cloudflared.service block inside connector guard, found {len(um)}")
unit_text = "\n".join(l[6:] for l in um[0].splitlines()) + "\n"

# Extract bastion-connector.sh install <ver> <sha256> pin.
pin_pat = re.compile(r"/usr/local/sbin/bastion-connector\.sh install ([0-9]+\.[0-9]+\.[0-9]+) ([0-9a-f]{64})\b")
pm = pin_pat.findall(joined)
if len(pm) != 1:
    sys.exit(f"expected exactly 1 bastion-connector.sh install pin inside connector guard, found {len(pm)}")
ver, sha = pm[0]

# Zero template tokens permitted inside extracted unit or pin.
for label, payload in (("unit", unit_text), ("pin", f"{ver} {sha}")):
    if "${" in payload or "%{" in payload:
        sys.exit(f"unexpected template interpolation token in extracted {label}")

open(out_unit, "w", encoding="utf-8").write(unit_text)
open(out_pin, "w", encoding="utf-8").write(f"{ver} {sha}\n")
PY
}

# ── Tier A: offline extraction, pin cross-check, and fail-closed self-tests ──────────────
echo "=== Tier A: offline extraction, pin parity, and fail-closed self-tests ==="

tier_a() {
  assert_fixture_dir "$WORK"
  local rc out unit_file="$WORK/soleur-cloudflared.service" pin_file="$WORK/cf-pin.txt"

  out="$(extract_from_template "$TPL" "$unit_file" "$pin_file" 2>&1)"; rc=$?
  chk "Tier A1: extract soleur-cloudflared.service + install pin from bastion-cloud-init.yml (zero template tokens)" "$rc" "$out"
  if [[ "$rc" -ne 0 ]]; then
    cases=$((cases + 7))
    arm_skip 7 "Tier A2-A8 skipped after Tier A1 extraction failure"
    return 1
  fi
  read -r CF_VER CF_SHA < "$pin_file"

  # Negative self-test: synthetic template token inside unit fails closed.
  python3 - "$TPL" "$WORK/bad-interp.yml" <<'PY'
import sys
t = open(sys.argv[1], encoding="utf-8").read()
anchor = "      NoNewPrivileges=yes\n"
assert t.count(anchor) >= 1
# Mutate only the soleur-cloudflared.service occurrence.
head = "  - path: /etc/systemd/system/soleur-cloudflared.service\n"
i = t.index(head)
j = t.index("\n  - path: ", i + len(head)) + 1
u = t[i:j].replace(anchor, anchor + "      Description=${foo}\n", 1)
open(sys.argv[2], "w", encoding="utf-8").write(t[:i] + u + t[j:])
PY
  out="$(extract_from_template "$WORK/bad-interp.yml" "$WORK/bad.service" "$WORK/bad.pin" 2>&1)"; rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"template interpolation token"* ]]; then
    chk "Tier A2: extractor fails closed on synthetic template token" 0
  else
    chk "Tier A2: extractor fails closed on synthetic template token" 1 "rc=$rc out=$out"
  fi

  # Cross-check version + sha256 against cloudflared.provenance.md.
  out="$(python3 - "$PROV_MD" "$CF_VER" "$CF_SHA" <<'PY' 2>&1
import sys
prov = open(sys.argv[1], encoding="utf-8").read()
ver, sha = sys.argv[2], sys.argv[3]
assert f"| Pinned version | **{ver}** |" in prov, f"version {ver} not pinned in provenance doc"
cur_sec = prov.split("## Current pin", 1)[1].split("## Previous", 1)[0]
assert f"| cloudflared-linux-amd64.deb | `{sha}` |" in cur_sec, f"deb sha256 {sha} not pinned in Current pin section"
PY
  )"; rc=$?
  chk "Tier A3: extracted cloudflared pin ($CF_VER) matches cloudflared.provenance.md" "$rc" "$out"

  out="$(bash -n "$CONN_SH" 2>&1)"; rc=$?
  chk "Tier A4: bastion-connector.sh passes bash -n" "$rc" "$out"

  # Verify all 21 hardened directives in [Service] and absence of SystemCallErrorNumber.
  # Sync: mirrors the 21-directive tuple pinned in apps/web-platform/infra/bastion.test.sh Guard 5 tok_ok().
  out="$(python3 - "$unit_file" <<'PY' 2>&1
import sys
sec = ""
kv = []
for raw in open(sys.argv[1], encoding="utf-8").read().splitlines():
    s = raw.strip()
    if s.startswith("[") and s.endswith("]"):
        sec = s
    elif sec == "[Service]" and "=" in s and s[0] not in "#;":
        k, v = s.split("=", 1)
        kv.append((k.strip(), v.strip()))

want = (
    ("NoNewPrivileges", "yes"),
    ("ProtectSystem", "strict"),
    ("ProtectHome", "yes"),
    ("PrivateTmp", "yes"),
    ("PrivateDevices", "yes"),
    ("ProtectKernelTunables", "yes"),
    ("ProtectKernelModules", "yes"),
    ("ProtectKernelLogs", "yes"),
    ("ProtectControlGroups", "yes"),
    ("ProtectClock", "yes"),
    ("RestrictNamespaces", "yes"),
    ("RestrictSUIDSGID", "yes"),
    ("RestrictRealtime", "yes"),
    ("LockPersonality", "yes"),
    ("MemoryDenyWriteExecute", "yes"),
    ("CapabilityBoundingSet", ""),
    ("SystemCallFilter", "@system-service"),
    ("SystemCallArchitectures", "native"),
    ("RestrictAddressFamilies", "AF_INET AF_UNIX AF_NETLINK"),
    ("IPAddressDeny", "169.254.169.254/32"),
    ("InaccessiblePaths", "-/etc/ssh -/var/lib/cloud -/run/cloud-init"),
)
missing = []
for k, v in want:
    got = [b for a, b in kv if a == k]
    if got != [v]:
        missing.append(f"{k}: got={got!r} want=[{v!r}]")
if any(a == "SystemCallErrorNumber" for a, _ in kv):
    missing.append("SystemCallErrorNumber must be absent (fail-loud SIGSYS)")
assert not missing, "; ".join(missing)
PY
  )"; rc=$?
  chk "Tier A5: extracted soleur-cloudflared.service [Service] enforces all 21 hardened directives" "$rc" "$out"

  # SHA256 verification unit self-tests (positive + negative mismatch).
  printf 'bcs-sha-probe-payload\n' > "$WORK/sha-probe.bin"
  local good_sha bad_sha
  good_sha="$(sha256sum "$WORK/sha-probe.bin" | awk '{print $1}')"
  bad_sha="$(printf '%064d' 0)"
  verify_deb_sha256 "$WORK/sha-probe.bin" "$good_sha"; rc=$?
  chk "Tier A6: verify_deb_sha256 accepts matching digest" "$rc"
  if verify_deb_sha256 "$WORK/sha-probe.bin" "$bad_sha"; then
    chk "Tier A7: verify_deb_sha256 fails closed on digest mismatch" 1 "accepted mismatched sha256"
  else
    chk "Tier A7: verify_deb_sha256 fails closed on digest mismatch" 0
  fi

  # bcs_build_verdict full unit matrix (mirrors cloud-init-inngest-provision-unit.test.sh).
  local vm="$WORK/verdict-marker.log" ve="$WORK/verdict-empty.log" vbad=""
  printf 'FIXTURE_APT_CAUSE: x\nFIXTURE_APT_FAILED\n' > "$vm"
  : > "$ve"
  local row c_rc c_log c_want c_got
  for row in "0|$vm|ok" "0|$ve|ok" "100|$vm|skip" "125|$ve|skip" \
             "137|$vm|fail" "97|$vm|fail" "100|$ve|fail" "124|$ve|fail" \
             "98|$ve|fail" "126|$ve|fail" "127|$ve|fail"; do
    IFS='|' read -r c_rc c_log c_want <<<"$row"
    c_got="$(bcs_build_verdict "$c_rc" "$c_log")"
    [[ "$c_got" == "$c_want" ]] || vbad+=" rc=$c_rc($(basename "$c_log"))=$c_got!=$c_want"
  done
  if [[ -z "$vbad" ]]; then
    chk "Tier A8: bcs_build_verdict classifies all 11 exit/marker combinations" 0
  else
    chk "Tier A8: bcs_build_verdict classifies all 11 exit/marker combinations" 1 "$vbad"
  fi
}

CF_VER=""
CF_SHA=""
tier_a || true

# ── Tier B: real-binary cloudflared under Ubuntu 26.04 systemd PID 1 ─────────────────────
echo "=== Tier B: real-binary cloudflared under Ubuntu 26.04 systemd PID 1 ==="

# Record one Tier B failure and loudly account for the remaining unexecuted Tier B rows so
# passes + fails + skipped == cases and MIN_CASES stays conserved on early Tier B abort.
tierb_abort_fail() {
  local ran="$1" label="$2" detail="$3" rem
  chk "$label" 1 "$detail"
  rem=$((TIERB_ROWS - ran - 1))
  if [[ "$rem" -gt 0 ]]; then
    cases=$((cases + rem))
    arm_skip "$rem" "not reached after Tier B failure: $label"
  fi
}

tierb_write_helpers() {
  assert_fixture_dir "$WORK"
  cat > "$WORK/bcs-https-stub.py" <<'PY'
#!/usr/bin/env python3
import http.server, json, os, signal, socketserver, ssl, sys, threading, time

class ReusableTLSServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    allow_reuse_address = True
    daemon_threads = True

def make_handler(log_path, status_code, resp_body):
    lock = threading.Lock()
    class Handler(http.server.BaseHTTPRequestHandler):
        def _record(self, method):
            length = int(self.headers.get("Content-Length", "0") or "0")
            raw = self.rfile.read(length) if length > 0 else b""
            rec = {
                "ts": round(time.time(), 3),
                "method": method,
                "path": self.path,
                "host": self.headers.get("Host", ""),
                "body": raw.decode("utf-8", errors="replace"),
            }
            line = json.dumps(rec, sort_keys=True, separators=(",", ":")) + "\n"
            with lock:
                with open(log_path, "a", encoding="utf-8") as fh:
                    fh.write(line)
                    fh.flush()
            self.send_response(status_code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(resp_body)))
            self.end_headers()
            self.wfile.write(resp_body)

        def do_GET(self):
            self._record("GET")

        def do_POST(self):
            self._record("POST")

        def log_message(self, fmt, *args):
            pass
    return Handler

def start_srv(ip, cert, key, log_path, status_code, resp_body):
    srv = ReusableTLSServer((ip, 443), make_handler(log_path, status_code, resp_body))
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    ctx.load_cert_chain(certfile=cert, keyfile=key)
    srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    return srv

os.makedirs("/var/lib/bcs", exist_ok=True)
s1 = start_srv("127.0.0.2", "/etc/bcs-pki/cf.crt", "/etc/bcs-pki/cf.key",
               "/var/lib/bcs/stub-cf.jsonl", 503, b'{"error":"rehearsal-backoff"}')
s2 = start_srv("127.0.0.3", "/etc/bcs-pki/sentry.crt", "/etc/bcs-pki/sentry.key",
               "/var/lib/bcs/stub-sentry.jsonl", 200, b'{"id":"ok"}')
open("/var/lib/bcs/stub.ready", "w", encoding="utf-8").write("ready\n")

stop_ev = threading.Event()
def _sig(_n, _f):
    stop_ev.set()
signal.signal(signal.SIGTERM, _sig)
signal.signal(signal.SIGINT, _sig)
stop_ev.wait()
s1.shutdown()
s2.shutdown()
PY

  cat > "$WORK/bcs-notify-launcher.py" <<'PY'
#!/usr/bin/env python3
import os, signal, socket, subprocess, sys, threading, urllib.request

stop_ev = threading.Event()
forwarded_sig = False
child_env = {k: v for k, v in os.environ.items() if k != "NOTIFY_SOCKET"}
proc = subprocess.Popen(
    ["/usr/bin/cloudflared", "--no-autoupdate", "tunnel",
     "--metrics", "127.0.0.1:20241", "--grace-period", "30s", "run"],
    env=child_env,
)

def _fwd(signum, _frame):
    global forwarded_sig
    stop_ev.set()
    if proc.poll() is None:
        forwarded_sig = True
        proc.send_signal(signum)

signal.signal(signal.SIGTERM, _fwd)
signal.signal(signal.SIGINT, _fwd)

sock_path = os.environ.get("NOTIFY_SOCKET", "")
notified = False
while not stop_ev.is_set() and proc.poll() is None:
    if not notified:
        diag_ok = False
        try:
            with urllib.request.urlopen("http://127.0.0.1:20241/diag/tunnel", timeout=1) as resp:
                diag_ok = (resp.status == 200)
        except Exception:
            diag_ok = False
        if diag_ok:
            if sock_path:
                addr = ("\x00" + sock_path[1:]) if sock_path.startswith("@") else sock_path
                with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as s:
                    s.sendto(b"READY=1", addr)
            notified = True
    stop_ev.wait(0.25)

if proc.poll() is None:
    if not forwarded_sig:
        proc.terminate()
    try:
        proc.wait(timeout=35)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait(timeout=5)
sys.exit(proc.returncode or 0)
PY

  cat > "$WORK/bcs-neg-probe.py" <<'PY'
#!/usr/bin/env python3
import errno, json, mmap, os, socket, sys

def err_name(e):
    return errno.errorcode.get(e.errno, f"ERRNO_{e.errno}")

def probe_read(path):
    try:
        with open(path, "r", encoding="utf-8") as fh:
            data = fh.read(64)
        return {"ok": True, "len": len(data)}
    except OSError as e:
        return {"ok": False, "errno": err_name(e)}

def probe_write(path):
    try:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("x")
        return {"ok": True}
    except OSError as e:
        return {"ok": False, "errno": err_name(e)}

def probe_af_inet6():
    try:
        s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        s.close()
        return {"ok": True}
    except OSError as e:
        return {"ok": False, "errno": err_name(e)}

def probe_imds():
    # systemd IPAddressDeny= attaches cgroup_skb/egress BPF; UDP sendto() propagates
    # ip_local_out()'s synchronous -EPERM directly (whereas TCP connect() silently retries
    # dropped SYNs until socket timeout).
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.sendto(b"x", ("169.254.169.254", 80))
        return {"ok": True}
    except OSError as e:
        return {"ok": False, "errno": err_name(e)}
    finally:
        s.close()

def probe_mdwe():
    try:
        m = mmap.mmap(-1, 4096, prot=mmap.PROT_READ | mmap.PROT_WRITE | mmap.PROT_EXEC)
        m.close()
        return {"ok": True}
    except OSError as e:
        return {"ok": False, "errno": err_name(e)}

res = {
    "mode": sys.argv[1] if len(sys.argv) > 1 else "unknown",
    "read_ssh": probe_read("/etc/ssh/ssh_host_ed25519_key"),
    "read_cloud": probe_read("/var/lib/cloud/instance/user-data.txt"),
    "read_run_cloud": probe_read("/run/cloud-init/sentinel"),
    "write_etc": probe_write("/etc/bcs-write-probe"),
    "af_inet6": probe_af_inet6(),
    "imds": probe_imds(),
    "mdwe": probe_mdwe(),
}
print(json.dumps(res, sort_keys=True, separators=(",", ":")), flush=True)
PY
}

tier_b() {
  assert_fixture_dir "$WORK"
  local ctr="bcs-tierb-$$" img_tag rc out
  if [[ -z "$CF_VER" || -z "$CF_SHA" ]]; then
    tierb_abort_fail 0 "Tier B setup: Tier A extraction failed" "CF_VER or CF_SHA empty"
    return
  fi

  if [[ "${BCS_TIERB:-1}" == "0" ]]; then
    if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
      tierb_abort_fail 0 "Tier B gate: BCS_TIERB=0 is refused under CI" "CI=${CI:-} GITHUB_ACTIONS=${GITHUB_ACTIONS:-}"
      return
    fi
    skip_tierb "BCS_TIERB=0 (operator opt-out, local only)"
    return
  fi

  if [[ "$(uname -m)" != "x86_64" ]]; then
    if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
      tierb_abort_fail 0 "Tier B gate: host arch $(uname -m) != x86_64 under CI" "pinned artifact is cloudflared-linux-amd64.deb"
      return
    fi
    skip_tierb "host arch $(uname -m) != x86_64 (local non-amd64 host)"
    return
  fi

  if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
      tierb_abort_fail 0 "Tier B gate: docker is absent under CI" "runner is contracted to supply docker"
      return
    fi
    skip_tierb "docker absent or unreachable (local host)"
    return
  fi

  # Download (or reuse per-UID 0700 non-symlink content-addressed cache) and SHA256-verify pinned cloudflared .deb.
  local uid_num cache_dir
  uid_num="$(id -u)"
  cache_dir="${TMPDIR}/bcs-deb-cache.${uid_num}"
  if [[ -L "$cache_dir" ]] || { [[ -e "$cache_dir" ]] && [[ ! -d "$cache_dir" || ! -O "$cache_dir" ]]; }; then
    cache_dir="$WORK/deb-cache"
  fi
  if ! mkdir -p "$cache_dir" || ! chmod 0700 "$cache_dir"; then
    cache_dir="$WORK/deb-cache"
    mkdir -p "$cache_dir" && chmod 0700 "$cache_dir"
  fi
  local cached_deb="${cache_dir}/${CF_VER}-${CF_SHA}.deb"
  if [[ -L "$cached_deb" ]] || ! verify_deb_sha256 "$cached_deb" "$CF_SHA"; then
    local dl_tmp http_code
    dl_tmp="$(mktemp "$cache_dir/cf-deb.XXXXXX")" || { tierb_abort_fail 0 "Tier B setup: mktemp for deb download failed" ""; return; }
    local deb_url="https://github.com/cloudflare/cloudflared/releases/download/${CF_VER}/cloudflared-linux-amd64.deb"
    http_code="$(curl --proto =https --proto-redir =https -fsSL --connect-timeout 15 --retry 2 -m 60 -o "$dl_tmp" -w '%{http_code}' "$deb_url" 2>"$WORK/curl.err")"; rc=$?
    if [[ "$rc" -ne 0 ]]; then
      rm -f "$dl_tmp"
      # Fail closed on permanent 4xx (except 429 rate-limit) or invocation/write errors (2, 23, 126, 127).
      if [[ "$http_code" =~ ^4[0-9][0-9]$ && "$http_code" != "429" ]] || [[ "$rc" -eq 2 || "$rc" -eq 23 || "$rc" -eq 126 || "$rc" -eq 127 ]]; then
        tierb_abort_fail 0 "Tier B setup: permanent fetch failure for cloudflared ${CF_VER} .deb (rc=${rc} http=${http_code})" "$(head -c 200 "$WORK/curl.err")"
        return
      fi
      skip_tierb "ADR-188 arm_skip: GitHub Releases did not serve cloudflared ${CF_VER} .deb (curl rc=${rc} http=${http_code}: $(head -c 160 "$WORK/curl.err" | tr '\n' ' '))"
      return
    fi
    if ! verify_deb_sha256 "$dl_tmp" "$CF_SHA"; then
      local got_sha
      got_sha="$(sha256sum "$dl_tmp" | awk '{print $1}')"
      rm -f "$dl_tmp"
      tierb_abort_fail 0 "Tier B setup: downloaded cloudflared ${CF_VER} .deb sha256 mismatch" "expected=$CF_SHA got=$got_sha"
      return
    fi
    if ! mv -f "$dl_tmp" "$cached_deb"; then
      rm -f "$dl_tmp"
      tierb_abort_fail 0 "Tier B setup: failed to move verified cloudflared .deb into cache" "$cached_deb"
      return
    fi
  fi

  # Build or reuse the cached Ubuntu 26.04 systemd image (strictly adhering to apt-bounded.test.sh A10/A10b).
  img_tag="soleur-bcs-tierb:$(printf '%s systemd systemd-sysv dbus ca-certificates curl python3 iproute2 mask-getty-v1' "$UBUNTU_BASE" | sha256sum | cut -c1-12)"
  TIERB_CTR="$ctr"
  if ! docker image inspect "$img_tag" >/dev/null 2>&1; then
    docker rm -f "$ctr-build" >/dev/null 2>&1 || true
    gd_apt_state_arm "$WORK/aptstate" "$APT_BUDGET_S" || { echo "FIXTURE-FAIL: the shared apt budget could not be armed" >&2; exit 2; }
    # shellcheck disable=SC2016  # single-quoted on purpose: the script expands inside the container
    docker run --name "$ctr-build" -v "$GD_APT_STATE:/work/apt" "$UBUNTU_BASE" bash -c '
      export DEBIAN_FRONTEND=noninteractive
      . /work/apt/apt-bounded.sh || exit 97
      gd_apt_install_bounded --no-install-recommends systemd systemd-sysv dbus ca-certificates curl python3 iproute2 || exit $?
      mkdir -p /etc/systemd/journald.conf.d
      printf "[Journal]\nReadKMsg=no\n" > /etc/systemd/journald.conf.d/bcs.conf
      systemctl mask getty@.service console-getty.service getty.target systemd-resolved.service \
        systemd-sysctl.service systemd-binfmt.service systemd-modules-load.service \
        systemd-udevd.service systemd-udev-trigger.service || exit 95
      for u in getty@.service console-getty.service getty.target; do
        [ "$(readlink "/etc/systemd/system/$u")" = /dev/null ] || exit 95
      done
    ' > "$WORK/tierb-apt.log" 2>&1
    rc=$?
    gd_apt_state_summary
    if [[ "$rc" -ne 0 ]]; then
      docker rm -f "$ctr-build" >/dev/null 2>&1 || true
      if [[ "$(bcs_build_verdict "$rc" "$WORK/tierb-apt.log")" == "skip" ]]; then
        if [[ "$rc" -eq 125 ]]; then
          skip_tierb "ADR-188 arm_skip: docker could not create image-build container (rc=125: $(gd_apt_out_tail "$WORK/tierb-apt.log" 2 | tr '\n' ' ' | head -c 200))"
        else
          skip_tierb "ADR-188 arm_skip: ubuntu apt archive did not serve packages ($(grep -a FIXTURE_APT_CAUSE "$WORK/tierb-apt.log" | tail -1 | head -c 200))"
        fi
        return
      fi
      tierb_abort_fail 0 "Tier B setup: image build failed rc=$rc" "$(gd_apt_out_tail "$WORK/tierb-apt.log" 2 | tr '\n' ' ' | head -c 300)"
      return
    fi
    if ! docker commit "$ctr-build" "$img_tag" >/dev/null 2>"$WORK/tierb-commit.err"; then
      docker rm -f "$ctr-build" >/dev/null 2>&1 || true
      tierb_abort_fail 0 "Tier B setup: docker commit failed" "$(head -c 200 "$WORK/tierb-commit.err")"
      return
    fi
    docker rm "$ctr-build" >/dev/null 2>&1 || true
  fi

  # Boot one privileged Ubuntu 26.04 systemd PID 1 container.
  docker run -d --name "$ctr" --privileged --cgroupns=private --cgroup-parent=docker.slice -e container=docker \
    --tmpfs /run --tmpfs /run/lock --tmpfs /tmp "$img_tag" /lib/systemd/systemd > /dev/null 2>"$WORK/tierb-run.err" \
    || {
      if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
        tierb_abort_fail 0 "Tier B setup: unbootable systemd container under CI" "$(head -c 200 "$WORK/tierb-run.err")"
      else
        skip_tierb "unbootable systemd container (local): $(head -c 160 "$WORK/tierb-run.err")"
      fi
      return
    }

  local s waited=0
  while [[ "$waited" -lt 60 ]]; do
    s="$(docker exec "$ctr" systemctl is-active multi-user.target 2>/dev/null || true)"
    [[ "$s" == "active" ]] && break
    sleep 1
    waited=$((waited + 1))
  done
  if [[ "$s" != "active" ]]; then
    if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
      tierb_abort_fail 0 "Tier B setup: multi-user.target not active within 60s under CI" "state=$s"
    else
      skip_tierb "multi-user.target not active within 60s (local, state=$s)"
    fi
    return
  fi

  # Write Python helper scripts and stage container fixtures.
  tierb_write_helpers

  local synth_tok
  synth_tok="$(printf '{"a":"00000000000000000000000000000000","t":"11111111-1111-4111-8111-111111111111","s":"c29sZXVyLXJlaGVhcnNhbC1zZWNyZXQ="}' | base64 | tr -d '\n')"
  printf 'TUNNEL_TOKEN=%s\n' "$synth_tok" > "$WORK/bastion-tunnel.env"
  cat > "$WORK/bastion-connector.env" <<'ENV'
SENTRY_DSN=https://aaaaaaaaaaaa@o1.ingest.de.sentry.io/111
SENTRY_ID_DSN=https://bbbbbbbbbbbb@o1.ingest.de.sentry.io/222
DEPLOY_ORIGIN=127.0.0.1:9443
ENV

  if ! docker cp "$cached_deb" "$ctr:/var/tmp/cloudflared.deb" \
    || ! docker cp "$WORK/soleur-cloudflared.service" "$ctr:/etc/systemd/system/soleur-cloudflared.service" \
    || ! docker cp "$CONN_SH" "$ctr:/usr/local/sbin/bastion-connector.sh" \
    || ! docker cp "$WORK/bcs-https-stub.py" "$ctr:/usr/local/lib/bcs-https-stub.py" \
    || ! docker cp "$WORK/bcs-notify-launcher.py" "$ctr:/usr/local/lib/bcs-notify-launcher.py" \
    || ! docker cp "$WORK/bcs-neg-probe.py" "$ctr:/usr/local/lib/bcs-neg-probe.py"; then
    tierb_abort_fail 0 "Tier B setup: docker cp of rehearsal artifacts failed" ""
    return
  fi

  out="$(docker exec -e "CF_SHA=$CF_SHA" "$ctr" bash -c '
    set -euo pipefail
    mkdir -p /etc/soleur /var/lib/cloud/data /var/lib/cloud/instance /run/cloud-init /etc/ssh /etc/bcs-pki /var/lib/bcs
    id -u cloudflared >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin cloudflared
    printf "%s  /var/tmp/cloudflared.deb\n" "$CF_SHA" | sha256sum -c - >/dev/null
    dpkg-deb --fsys-tarfile /var/tmp/cloudflared.deb | tar -xOf - ./usr/bin/cloudflared > /usr/bin/cloudflared
    chmod 0755 /usr/bin/cloudflared /usr/local/sbin/bastion-connector.sh /usr/local/lib/bcs-https-stub.py /usr/local/lib/bcs-notify-launcher.py /usr/local/lib/bcs-neg-probe.py
    chmod 0644 /etc/systemd/system/soleur-cloudflared.service
    rm -f /var/tmp/cloudflared.deb
    ip addr show dev lo | grep -F "169.254.169.254/32" >/dev/null || ip addr add 169.254.169.254/32 dev lo
    printf "i-bcs-rehearsal\n" > /var/lib/cloud/data/instance-id
    printf "sentinel-ssh-key\n" > /etc/ssh/ssh_host_ed25519_key
    printf "sentinel-user-data\n" > /var/lib/cloud/instance/user-data.txt
    printf "sentinel-run-cloud\n" > /run/cloud-init/sentinel
    chmod 0644 /etc/ssh/ssh_host_ed25519_key /var/lib/cloud/instance/user-data.txt /run/cloud-init/sentinel /var/lib/cloud/data/instance-id

    # Synthesize fixture CA (nameConstraints) + leaf SAN certs for api.cftunnel.com & o1.ingest.de.sentry.io.
    cat > /etc/bcs-pki/ca.cnf <<EOF
[req]
distinguished_name = dn
x509_extensions = v3_ca
prompt = no
[dn]
CN = bcs-rehearsal-ca
[v3_ca]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
nameConstraints = critical,permitted;DNS:api.cftunnel.com,permitted;DNS:o1.ingest.de.sentry.io
EOF
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 \
      -keyout /etc/bcs-pki/ca.key -out /etc/bcs-pki/ca.crt -config /etc/bcs-pki/ca.cnf 2>/dev/null
    for pair in "cf:api.cftunnel.com" "sentry:o1.ingest.de.sentry.io"; do
      name="${pair%%:*}"; host="${pair#*:}"
      cat > "/etc/bcs-pki/${name}.ext" <<EOF
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = DNS:${host}
EOF
      openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -subj "/CN=${host}" -keyout "/etc/bcs-pki/${name}.key" -out "/etc/bcs-pki/${name}.csr" 2>/dev/null
      openssl x509 -req -in "/etc/bcs-pki/${name}.csr" -CA /etc/bcs-pki/ca.crt -CAkey /etc/bcs-pki/ca.key \
        -CAcreateserial -out "/etc/bcs-pki/${name}.crt" -days 2 -extfile "/etc/bcs-pki/${name}.ext" 2>/dev/null
    done
    cp /etc/bcs-pki/ca.crt /usr/local/share/ca-certificates/bcs.crt
    update-ca-certificates >/dev/null 2>&1
    printf "127.0.0.2 api.cftunnel.com\n127.0.0.3 o1.ingest.de.sentry.io\n" >> /etc/hosts
    nohup /usr/bin/python3 /usr/local/lib/bcs-https-stub.py >/var/lib/bcs/stub.out 2>&1 &
    for _ in $(seq 1 40); do [ -f /var/lib/bcs/stub.ready ] && break; sleep 0.1; done
    [ -f /var/lib/bcs/stub.ready ]
  ' 2>&1)"; rc=$?
  if [[ "$rc" -ne 0 ]]; then
    tierb_abort_fail 0 "Tier B setup: container staging failed" "$out"
    return
  fi

  if ! docker cp "$WORK/bastion-tunnel.env" "$ctr:/etc/soleur/bastion-tunnel.env" \
    || ! docker cp "$WORK/bastion-connector.env" "$ctr:/etc/soleur/bastion-connector.env" \
    || ! docker exec "$ctr" bash -c 'chown root:cloudflared /etc/soleur/bastion-tunnel.env && chmod 0640 /etc/soleur/bastion-tunnel.env && chown root:root /etc/soleur/bastion-connector.env && chmod 0600 /etc/soleur/bastion-connector.env'; then
    tierb_abort_fail 0 "Tier B setup: staging env files failed" ""
    return
  fi

  # ── Live Proof 1: unmodified soleur-cloudflared.service + real pinned cloudflared ($CF_VER) ──
  local err_txt
  err_txt="$(docker exec "$ctr" systemd-analyze --man=no verify /etc/systemd/system/soleur-cloudflared.service 2>&1 >/dev/null)"; rc=$?
  if [[ "$rc" -eq 0 && -z "$err_txt" ]]; then
    chk "LP1.1: systemd-analyze --man=no verify passes with rc=0 and empty stderr" 0
  else
    chk "LP1.1: systemd-analyze --man=no verify passes with rc=0 and empty stderr" 1 "rc=$rc stderr=$err_txt"
  fi

  # Negative control for systemd-analyze empty-stderr check.
  err_txt="$(docker exec "$ctr" bash -c '
    printf "[Unit]\nDescription=bogus\n[Service]\nExecStart=/bin/true\nBogusDirective=yes\n" > /run/systemd/system/bcs-bogus.service
    err=$(systemd-analyze --man=no verify /run/systemd/system/bcs-bogus.service 2>&1 >/dev/null); rc=$?
    rm -f /run/systemd/system/bcs-bogus.service
    printf "%s\n" "$err"
    exit "$rc"
  ' 2>&1)"; rc=$?
  if [[ -n "$err_txt" ]]; then
    chk "LP1.2: systemd-analyze negative control catches BogusDirective=yes on stderr" 0
  else
    chk "LP1.2: systemd-analyze negative control catches BogusDirective=yes on stderr" 1 "rc=$rc stderr was empty"
  fi

  if ! docker exec "$ctr" systemctl daemon-reload \
    || ! docker exec "$ctr" systemctl start --no-block soleur-cloudflared.service; then
    tierb_abort_fail 2 "LP1.3: systemctl daemon-reload / start --no-block failed" ""
    return
  fi

  local diag_json="" lp1_uuid="" act_st n_rest
  for _ in $(seq 1 40); do
    diag_json="$(docker exec "$ctr" curl -fsS -m 1 http://127.0.0.1:20241/diag/tunnel 2>/dev/null || true)"
    lp1_uuid="$(printf '%s' "$diag_json" | grep -oE '"connectorID": ?"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"' | head -1 | grep -oE '[0-9a-f-]{36}' || true)"
    [[ -n "$lp1_uuid" ]] && break
    act_st="$(docker exec "$ctr" systemctl show -p ActiveState --value soleur-cloudflared.service 2>/dev/null || true)"
    n_rest="$(docker exec "$ctr" systemctl show -p NRestarts --value soleur-cloudflared.service 2>/dev/null || echo 0)"
    if [[ "$act_st" == "failed" ]] || [[ "$n_rest" =~ ^[1-9][0-9]*$ ]]; then
      break
    fi
    sleep 0.5
  done
  if [[ -n "$lp1_uuid" ]]; then
    chk "LP1.3: unmodified soleur-cloudflared.service serves :20241/diag/tunnel UUID ($lp1_uuid)" 0
  else
    out="$(docker exec "$ctr" bash -c 'systemctl show -p ActiveState -p SubState -p Result -p ExecMainStatus soleur-cloudflared.service; journalctl -u soleur-cloudflared.service --no-pager -n 25' 2>&1)"
    chk "LP1.3: unmodified soleur-cloudflared.service serves :20241/diag/tunnel UUID" 1 "$out"
  fi

  out="$(docker exec "$ctr" curl -fsS -m 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:20241/metrics 2>&1)"; rc=$?
  if [[ "$rc" -eq 0 && "$out" == "200" ]]; then
    chk "LP1.4: unmodified soleur-cloudflared.service serves :20241/metrics HTTP 200" 0
  else
    chk "LP1.4: unmodified soleur-cloudflared.service serves :20241/metrics HTTP 200" 1 "rc=$rc code=$out"
  fi

  local main_pid exe_path sub_state main_res main_status
  main_pid="$(docker exec "$ctr" systemctl show -p MainPID --value soleur-cloudflared.service 2>/dev/null || echo 0)"
  sub_state="$(docker exec "$ctr" systemctl show -p SubState --value soleur-cloudflared.service 2>/dev/null || true)"
  main_res="$(docker exec "$ctr" systemctl show -p Result --value soleur-cloudflared.service 2>/dev/null || true)"
  main_status="$(docker exec "$ctr" systemctl show -p ExecMainStatus --value soleur-cloudflared.service 2>/dev/null || true)"
  exe_path="$(docker exec "$ctr" readlink "/proc/${main_pid}/exe" 2>/dev/null || true)"
  if [[ "$main_pid" =~ ^[1-9][0-9]*$ && "$exe_path" == "/usr/bin/cloudflared" && "$sub_state" == "start" && "$main_res" == "success" ]]; then
    chk "LP1.5: MainPID=$main_pid is real /usr/bin/cloudflared in SubState=start (no SIGSYS/200..243)" 0
  else
    chk "LP1.5: MainPID is real /usr/bin/cloudflared in SubState=start" 1 "pid=$main_pid exe=$exe_path sub=$sub_state res=$main_res status=$main_status"
  fi

  docker exec "$ctr" journalctl --sync 2>/dev/null || true
  local j_all j_rc j_bad lp1_restarts
  j_all="$(docker exec "$ctr" journalctl -u soleur-cloudflared.service --no-pager -o cat 2>&1)"; j_rc=$?
  lp1_restarts="$(docker exec "$ctr" systemctl show -p NRestarts --value soleur-cloudflared.service 2>/dev/null || echo err)"
  j_bad="$(printf '%s\n' "$j_all" | grep -iE 'Operation not permitted|Permission denied|Read-only file system|Address family not supported|SIGSYS' || true)"
  if [[ "$j_rc" -eq 0 && -n "$j_all" && "$lp1_restarts" == "0" && -z "$j_bad" ]]; then
    chk "LP1.6: non-empty journal has zero sandbox/seccomp errors and NRestarts=0" 0
  else
    chk "LP1.6: non-empty journal has zero sandbox/seccomp errors and NRestarts=0" 1 "j_rc=$j_rc len=${#j_all} restarts=$lp1_restarts bad=$j_bad"
  fi

  out="$(docker exec -i "$ctr" python3 - "$main_pid" <<'PY' 2>&1
import pwd, sys
pid = sys.argv[1]
st = {}
for ln in open(f"/proc/{pid}/status", encoding="utf-8"):
    if ":" in ln:
        k, v = ln.split(":", 1)
        st[k.strip()] = v.strip()
want_uid = str(pwd.getpwnam("cloudflared").pw_uid)
uids = st.get("Uid", "").split()
errs = []
if st.get("NoNewPrivs") != "1": errs.append(f"NoNewPrivs={st.get('NoNewPrivs')}")
if st.get("CapBnd") != "0000000000000000": errs.append(f"CapBnd={st.get('CapBnd')}")
if st.get("CapEff") != "0000000000000000": errs.append(f"CapEff={st.get('CapEff')}")
if st.get("Seccomp") != "2": errs.append(f"Seccomp={st.get('Seccomp')}")
if uids[:2] != [want_uid, want_uid]: errs.append(f"Uid={uids} want={want_uid}")
assert not errs, "; ".join(errs)
PY
  )"; rc=$?
  chk "LP1.7: /proc/$main_pid/status enforces NoNewPrivs=1, CapBnd=0, CapEff=0, Seccomp=2, Uid=cloudflared" "$rc" "$out"

  # Wait briefly for cloudflared bootstrap request to api.cftunnel.com:443 stub and verify TUNNEL_POST_QUANTUM=true env.
  local cf_hit=1
  for _ in $(seq 1 20); do
    if docker exec -i "$ctr" python3 - "$main_pid" <<'PY' >/dev/null 2>&1
import json, os, sys
pid = sys.argv[1]
env_items = open(f"/proc/{pid}/environ", "rb").read().split(b"\x00")
assert b"TUNNEL_POST_QUANTUM=true" in env_items, "TUNNEL_POST_QUANTUM=true missing from /proc/pid/environ"
p = "/var/lib/bcs/stub-cf.jsonl"
assert os.path.exists(p)
rows = [json.loads(l) for l in open(p, encoding="utf-8") if l.strip()]
assert any(r.get("method") == "GET" and r.get("path") == "/v1/root-ca" for r in rows)
PY
    then
      cf_hit=0; break
    fi
    sleep 0.5
  done
  chk "LP1.8: real cloudflared dialed api.cftunnel.com:443 GET /v1/root-ca with TUNNEL_POST_QUANTUM=true in /proc/$main_pid/environ" "$cf_hit" "$(docker exec "$ctr" cat /var/lib/bcs/stub-cf.jsonl 2>/dev/null | tail -n 5)"

  out="$(docker exec -i "$ctr" python3 - "$main_pid" <<'PY' 2>&1
import sys
pid = sys.argv[1]
mounts = {}
for ln in open(f"/proc/{pid}/mountinfo", encoding="utf-8"):
    parts = ln.split()
    if len(parts) >= 6:
        root_field, mp, opts = parts[3], parts[4], parts[5].split(",")
        mounts.setdefault(mp, []).append((root_field, opts))
errs = []
if not any("ro" in opts for _, opts in mounts.get("/", [])):
    errs.append("/ is not ro")
if not any("ro" in opts for _, opts in mounts.get("/proc/sys", [])):
    errs.append("/proc/sys is not ro")
for target in ("/etc/ssh", "/var/lib/cloud", "/run/cloud-init"):
    entries = mounts.get(target, [])
    if not any("/systemd/inaccessible/" in rf and "ro" in opts for rf, opts in entries):
        errs.append(f"{target} missing inaccessible ro bind ({entries})")
assert not errs, "; ".join(errs)
PY
  )"; rc=$?
  chk "LP1.9: /proc/$main_pid/mountinfo proves / ro, /proc/sys ro, and 3 InaccessiblePaths mounts" "$rc" "$out"

  out="$(docker exec -i "$ctr" python3 - <<'PY' 2>&1
import subprocess
props = (
    "NoNewPrivileges", "ProtectSystem", "ProtectHome", "PrivateTmp", "PrivateDevices",
    "ProtectKernelTunables", "ProtectKernelModules", "ProtectKernelLogs", "ProtectControlGroups",
    "ProtectClock", "RestrictNamespaces", "RestrictSUIDSGID", "RestrictRealtime", "LockPersonality",
    "MemoryDenyWriteExecute", "CapabilityBoundingSet", "SystemCallFilter", "SystemCallArchitectures",
    "RestrictAddressFamilies", "IPAddressDeny", "InaccessiblePaths",
)
cmd = ["systemctl", "show", "soleur-cloudflared.service"]
for p in props:
    cmd += ["-p", p]
raw = subprocess.check_output(cmd, text=True)
got = dict(ln.split("=", 1) for ln in raw.splitlines() if "=" in ln)
errs = []
exact = {
    "NoNewPrivileges": "yes",
    "ProtectSystem": "strict",
    "ProtectHome": "yes",
    "PrivateTmp": "yes",
    "PrivateDevices": "yes",
    "ProtectKernelTunables": "yes",
    "ProtectKernelModules": "yes",
    "ProtectKernelLogs": "yes",
    "ProtectControlGroups": "yes",
    "ProtectClock": "yes",
    "RestrictNamespaces": "yes",
    "RestrictSUIDSGID": "yes",
    "RestrictRealtime": "yes",
    "LockPersonality": "yes",
    "MemoryDenyWriteExecute": "yes",
    "CapabilityBoundingSet": "",
    "SystemCallArchitectures": "native",
    "IPAddressDeny": "169.254.169.254/32",
}
for k, want in exact.items():
    if got.get(k) != want:
        errs.append(f"{k}={got.get(k)!r} want={want!r}")
if set(got.get("RestrictAddressFamilies", "").split()) != {"AF_INET", "AF_UNIX", "AF_NETLINK"}:
    errs.append(f"RestrictAddressFamilies={got.get('RestrictAddressFamilies')}")
for pth in ("-/etc/ssh", "-/var/lib/cloud", "-/run/cloud-init"):
    if pth not in got.get("InaccessiblePaths", "").split():
        errs.append(f"InaccessiblePaths missing {pth}: {got.get('InaccessiblePaths')}")
scf_raw = got.get("SystemCallFilter", "")
scf = set(scf_raw.split())
if not scf or scf_raw.startswith("~") or not {"accept4", "connect"}.issubset(scf) or {"mount", "kexec_load", "reboot"} & scf:
    errs.append(f"SystemCallFilter unexpected: {scf_raw[:120]}")
assert not errs, "; ".join(errs)
PY
  )"; rc=$?
  chk "LP1.10: systemctl show confirms all 21 effective systemd sandboxing directives" "$rc" "$out"

  # ── Live Proof 2: Type=notify AF_UNIX from MainPID + ExecStartPost=-+ bastion-connector.sh id ──
  out="$(docker exec "$ctr" timeout 45 systemctl stop soleur-cloudflared.service 2>&1)"; rc=$?
  chk "LP2.1: soleur-cloudflared.service stops cleanly under TimeoutStopSec=45" "$rc" "$out"

  if ! docker exec "$ctr" bash -c '
    set -euo pipefail
    mkdir -p /run/systemd/system/soleur-cloudflared.service.d
    cat > /run/systemd/system/soleur-cloudflared.service.d/99-bcs-notify.conf <<EOF
[Service]
ExecStart=
ExecStart=/usr/bin/python3 /usr/local/lib/bcs-notify-launcher.py
EOF
    rm -f /var/lib/bcs/stub-sentry.jsonl
    systemctl daemon-reload
  '; then
    tierb_abort_fail 11 "LP2.2: failed to stage LP2 notify drop-in" ""
    return
  fi

  out="$(docker exec "$ctr" timeout 60 systemctl start soleur-cloudflared.service 2>&1)"; rc=$?
  s="$(docker exec "$ctr" systemctl is-active soleur-cloudflared.service 2>/dev/null || true)"
  if [[ "$rc" -eq 0 && "$s" == "active" ]]; then
    chk "LP2.2: blocking start reaches active via MainPID AF_UNIX READY=1 under all 21 directives" 0
  else
    chk "LP2.2: blocking start reaches active via MainPID AF_UNIX READY=1 under all 21 directives" 1 "rc=$rc active=$s out=$out"
  fi

  out="$(docker exec "$ctr" systemctl show -p ExecStartPost soleur-cloudflared.service 2>&1)"
  if [[ "$out" == *"code=exited ; status=0"* ]]; then
    chk "LP2.3: ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id exited 0" 0
  else
    chk "LP2.3: ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id exited 0" 1 "$out"
  fi

  local lp2_diag lp2_uuid
  lp2_diag="$(docker exec "$ctr" curl -fsS -m 2 http://127.0.0.1:20241/diag/tunnel 2>/dev/null || true)"
  lp2_uuid="$(printf '%s' "$lp2_diag" | grep -oE '"connectorID": ?"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"' | head -1 | grep -oE '[0-9a-f-]{36}' || true)"
  out="$(docker exec -i "$ctr" python3 - "$lp2_uuid" <<'PY' 2>&1
import json, os, sys
want_uuid = sys.argv[1]
assert want_uuid, "LP2 fresh UUID was empty"
p = "/var/lib/bcs/stub-sentry.jsonl"
assert os.path.exists(p), "stub-sentry.jsonl missing"
rows = [json.loads(l) for l in open(p, encoding="utf-8") if l.strip()]
matched = False
for r in rows:
    if r.get("method") == "POST" and r.get("path") == "/api/222/store/":
        payload = json.loads(r["body"])
        tags = payload.get("tags", {})
        if (payload.get("level") == "info"
            and tags.get("stage") == "tunnel_connector"
            and tags.get("host_id") == "i-bcs-rehearsal"
            and tags.get("detail") == f"connector_id={want_uuid}"):
            matched = True
assert matched, f"expected connector_id={want_uuid} in Sentry stub; got {rows}"
PY
  )"; rc=$?
  chk "LP2.4: Sentry stub received stage=tunnel_connector, host_id=i-bcs-rehearsal, fresh LP2 connector_id ($lp2_uuid)" "$rc" "$out"

  docker exec "$ctr" journalctl --sync 2>/dev/null || true
  out="$(docker exec -i "$ctr" python3 - "$synth_tok" <<'PY' 2>&1
import os, subprocess, sys
tok = sys.argv[1]
secrets = (tok, "c29sZXVyLXJlaGVhcnNhbC1zZWNyZXQ=", "soleur-rehearsal-secret")
for path in ("/var/lib/bcs/stub-cf.jsonl", "/var/lib/bcs/stub-sentry.jsonl"):
    assert os.path.exists(path), f"expected non-empty capture {path}"
    body = open(path, encoding="utf-8").read()
    assert body.strip(), f"capture {path} is empty (vacuous leak check)"
    for sec in secrets:
        assert sec not in body, f"TUNNEL_TOKEN secret leaked into {path}"
j = subprocess.check_output(["journalctl", "-u", "soleur-cloudflared.service", "--no-pager", "-o", "cat"], text=True)
assert j.strip(), "soleur-cloudflared.service journal is empty (vacuous leak check)"
for sec in secrets:
    assert sec not in j, "TUNNEL_TOKEN secret leaked into soleur-cloudflared.service journal"
PY
  )"; rc=$?
  chk "LP2.5: non-empty stub captures and synced journal contain zero TUNNEL_TOKEN or inner secret leaks" "$rc" "$out"

  docker exec "$ctr" bash -c '
    systemctl stop soleur-cloudflared.service >/dev/null 2>&1 || true
    rm -rf /run/systemd/system/soleur-cloudflared.service.d
    systemctl daemon-reload
  '

  # ── Live Proof 3: un-sandboxed controls + negative enforcement under bcs-neg-probe.service ──
  local ctrl_json
  ctrl_json="$(docker exec "$ctr" setpriv --reuid=cloudflared --regid=cloudflared --clear-groups /usr/bin/python3 /usr/local/lib/bcs-neg-probe.py control 2>&1)"
  out="$(python3 - "$ctrl_json" <<'PY' 2>&1
import json, sys
d = json.loads(sys.argv[1])
errs = []
for k in ("read_ssh", "read_cloud", "read_run_cloud", "af_inet6", "imds", "mdwe"):
    if not d[k].get("ok"):
        errs.append(f"control {k} failed unexpectedly: {d[k]}")
if d["write_etc"].get("ok") or d["write_etc"].get("errno") != "EACCES":
    errs.append(f"control write_etc want EACCES, got {d['write_etc']}")
assert not errs, "; ".join(errs)
PY
  )"; rc=$?
  chk "LP3.1: un-sandboxed control as cloudflared confirms reads/AF_INET6/IMDS/MDWE succeed and /etc write=EACCES" "$rc" "$out"

  # Synthesize bcs-neg-probe.service from extracted [Service] with Type/ExecStart/ExecStartPost/Restart*/Timeout*/Environment* stripped.
  docker exec -i "$ctr" python3 - <<'PY'
unit = open("/etc/systemd/system/soleur-cloudflared.service", encoding="utf-8").read().splitlines()
sec = ""
kept = []
strip_prefixes = ("Type=", "ExecStart=", "ExecStartPost=", "Restart", "Timeout", "Environment")
for raw in unit:
    s = raw.strip()
    if s.startswith("[") and s.endswith("]"):
        sec = s
        continue
    if sec == "[Service]" and s and s[0] not in "#;":
        if any(s.startswith(p) for p in strip_prefixes):
            continue
        kept.append(s)
out = [
    "[Unit]",
    "Description=bcs negative enforcement probe",
    "[Service]",
    "Type=oneshot",
    *kept,
    "ExecStart=/usr/bin/python3 /usr/local/lib/bcs-neg-probe.py sandbox",
]
open("/run/systemd/system/bcs-neg-probe.service", "w", encoding="utf-8").write("\n".join(out) + "\n")
PY
  if ! docker exec "$ctr" bash -c 'systemctl daemon-reload && systemctl start bcs-neg-probe.service'; then
    tierb_abort_fail 16 "LP3.2: bcs-neg-probe.service failed to start" "$(docker exec "$ctr" journalctl -u bcs-neg-probe.service --no-pager -n 15 2>&1)"
    return
  fi
  docker exec "$ctr" journalctl --sync 2>/dev/null || true
  local probe_json
  probe_json="$(docker exec "$ctr" journalctl -u bcs-neg-probe.service -o cat --no-pager 2>/dev/null | grep -E '^\{.*\}$' | tail -1 || true)"

  out="$(python3 - "$probe_json" <<'PY' 2>&1
import json, sys
d = json.loads(sys.argv[1])
errs = []
for k in ("read_ssh", "read_cloud", "read_run_cloud"):
    if d[k].get("ok") or d[k].get("errno") not in ("EACCES", "ENOENT"):
        errs.append(f"{k}={d[k]}")
assert not errs, "; ".join(errs)
PY
  )"; rc=$?
  chk "LP3.2: bcs-neg-probe.service blocks all 3 InaccessiblePaths sentinels (EACCES/ENOENT)" "$rc" "$out"

  out="$(python3 - "$probe_json" <<'PY' 2>&1
import json, sys
d = json.loads(sys.argv[1])
assert not d["write_etc"].get("ok") and d["write_etc"].get("errno") == "EROFS", f"want EROFS, got {d['write_etc']}"
PY
  )"; rc=$?
  chk "LP3.3: bcs-neg-probe.service enforces ProtectSystem=strict on /etc write with exact EROFS" "$rc" "$out"

  out="$(python3 - "$probe_json" <<'PY' 2>&1
import json, sys
d = json.loads(sys.argv[1])
assert not d["af_inet6"].get("ok") and d["af_inet6"].get("errno") == "EAFNOSUPPORT", f"want EAFNOSUPPORT, got {d['af_inet6']}"
PY
  )"; rc=$?
  chk "LP3.4: bcs-neg-probe.service enforces RestrictAddressFamilies on AF_INET6 with exact EAFNOSUPPORT" "$rc" "$out"

  out="$(python3 - "$probe_json" <<'PY' 2>&1
import json, sys
d = json.loads(sys.argv[1])
assert not d["imds"].get("ok") and d["imds"].get("errno") == "EPERM", f"want EPERM, got {d['imds']}"
PY
  )"; rc=$?
  chk "LP3.5: bcs-neg-probe.service enforces IPAddressDeny=169.254.169.254/32 with exact EPERM" "$rc" "$out"

  out="$(python3 - "$probe_json" <<'PY' 2>&1
import json, sys
d = json.loads(sys.argv[1])
assert not d["mdwe"].get("ok") and d["mdwe"].get("errno") in ("EPERM", "EACCES"), f"want EPERM/EACCES, got {d['mdwe']}"
PY
  )"; rc=$?
  chk "LP3.6: bcs-neg-probe.service enforces MemoryDenyWriteExecute=yes on mmap(RWX) with EPERM/EACCES" "$rc" "$out"
}

tier_b

echo
MIN_CASES=29
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity assertion floor: only %d assertions ran/declared, expected >= %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails + skipped)) -ne "$cases" ]]; then
  printf '[FATAL] accounting: passes(%d) + fails(%d) + skipped(%d) != cases(%d)\n' "$passes" "$fails" "$skipped" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'bastion-cloudflared-sandbox-rehearsal: FAIL (%d failed, %d passed, %d skipped of %d)\n' "$fails" "$passes" "$skipped" "$cases" >&2
  exit 1
fi
printf 'bastion-cloudflared-sandbox-rehearsal: PASS (%d passed, %d skipped, 0 failed of %d)\n' "$passes" "$skipped" "$cases"
