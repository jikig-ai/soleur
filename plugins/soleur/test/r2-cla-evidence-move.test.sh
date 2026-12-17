#!/usr/bin/env bash
# plugins/soleur/test/r2-cla-evidence-move.test.sh — TDD suite for scripts/r2-cla-evidence-move.sh
# (#13199 P6: soleur-cla-evidence R2 move, paginated ListObjectsV2, L6-4c non-signer stop-gate,
# L6-2 Step 3 FreeTSA provenance sealing, 5-target scope probe, WORM probe, live boundary-check,
# secret-first 3-key Doppler overwrite, and two-pass delete-destination).
#
# AP-023 compliant: instrument self-test, call-site PASS/FAIL counters, column-0 anti-vacuity
# floor reporting via printf >&2 + exit 1 (never through fail()).
# Zero network calls, zero sudo, zero real credentials (all fixture keys carry f170...f170f170f170).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$SCRIPT_DIR" in
  /|//|/.|"") echo "FATAL: SCRIPT_DIR resolves to filesystem root; refusing" >&2; exit 2 ;;
  */plugins/soleur/test) ;;
  *) echo "FATAL: unexpected SCRIPT_DIR=$SCRIPT_DIR" >&2; exit 2 ;;
esac
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
case "$REPO_ROOT" in
  /|//|/.|"") echo "FATAL: REPO_ROOT resolves to filesystem root; refusing" >&2; exit 2 ;;
esac

SUT="$REPO_ROOT/scripts/r2-cla-evidence-move.sh"
RUNBOOK="$REPO_ROOT/knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"
FIXTURE_MANIFEST="$REPO_ROOT/apps/cla-evidence/scripts/fixtures/manifest.jsonl"
FIXTURE_TSR="$REPO_ROOT/apps/cla-evidence/scripts/fixtures/response.tsr"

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

SUITE_ROOT="$(mktemp -d)"
assert_fixture_dir "$SUITE_ROOT"
SHM_TEST="$(mktemp -d "/dev/shm/r2cem-suite.XXXXXXXX")"
# shellcheck disable=SC2329
cleanup_suite() {
  rm -rf "${SUITE_ROOT:?}" "${SHM_TEST:?}"
}
trap cleanup_suite EXIT
trap 'cleanup_suite; trap - INT; kill -INT $$' INT
trap 'cleanup_suite; trap - TERM; kill -TERM $$' TERM

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1" >&2; }

assert_eq() {
  local want="$1" got="$2" msg="$3"
  if [[ "$want" == "$got" ]]; then
    pass
  else
    fail "$msg (want=[$want] got=[$got])"
  fi
}

assert_ne() {
  local not_want="$1" got="$2" msg="$3"
  if [[ "$not_want" != "$got" ]]; then
    pass
  else
    fail "$msg (unexpectedly equal to [$not_want])"
  fi
}

assert_has() {
  local text="$1" needle="$2" msg="$3"
  if grep -qF -- "$needle" <<<"$text"; then
    pass
  else
    fail "$msg (missing [$needle] in [$text])"
  fi
}

assert_lack() {
  local text="$1" needle="$2" msg="$3"
  if grep -qF -- "$needle" <<<"$text"; then
    fail "$msg (unexpected [$needle] in [$text])"
  else
    pass
  fi
}

# --- Instrument self-test (AP-023) ---------------------------------------------------------------
# shellcheck disable=SC2030,SC2031
(
  PASS=0; FAIL=0
  assert_eq "a" "a" "self-test pass"
  assert_eq "a" "b" "self-test fail" 2>/dev/null
  if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
    printf 'FATAL: instrument self-test failed (PASS=%s FAIL=%s)\n' "$PASS" "$FAIL" >&2
    exit 2
  fi
) || exit 2

# --- Synthetic fixture credentials (64-bit f170...f170f170f170 sentinel, distinct 8-hex prefixes)
readonly KID_SOL="f1701111aaaaaaaaaaaaf170f170f170"
readonly SEC_SOL="f1701111bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"
readonly KID_LEG_RO="f1702222aaaaaaaaaaaaf170f170f170"
readonly SEC_LEG_RO="f1702222bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"
readonly KID_LEG_OLD="f1703333aaaaaaaaaaaaf170f170f170"
readonly SEC_LEG_OLD="f1703333bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"
readonly KID_LEG_RESTORE="f1704444aaaaaaaaaaaaf170f170f170"
readonly SEC_LEG_RESTORE="f1704444bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"

readonly NONFIX_KID="a1b2c3d4e5f61111aaaaaaaaaaaaaaaa"
readonly NONFIX_SEC="a1b2c3d4e5f61111bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
readonly BAD_ADMIN_KID="bb4a334aaaaaaaaaaaaaaaaaaaaaaaaa"
readonly BAD_ADMIN_SEC="bb4a334abbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
# FR1-PR1: every fixture credential value the suite ever hands the SUT; no run may echo any of them
readonly -a CANARY_CREDS=("$KID_SOL" "$SEC_SOL" "$KID_LEG_RO" "$SEC_LEG_RO" "$KID_LEG_OLD" "$SEC_LEG_OLD"
  "$KID_LEG_RESTORE" "$SEC_LEG_RESTORE" "$NONFIX_KID" "$NONFIX_SEC" "$BAD_ADMIN_KID" "$BAD_ADMIN_SEC")

readonly LEGACY_ENDPOINT="https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com"
readonly SOLEUR_ENDPOINT="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com"

# Synthesized PII canary values (must NEVER appear in stdout, stderr, or provenance.jsonl)
readonly CANARY_LOGIN="canary-ext-user-991"
readonly CANARY_ID="99188277"
readonly CANARY_PR="999999"
readonly CANARY_COMMENT="I have read the CLA Document and I hereby sign the CLA -- CANARY_COMMENT_BODY_XYZ"

# --- Fake tool directory + ephemeral OpenSSL 3.0-compatible Test CA/TSA --------------------------
TOOLDIR="$SUITE_ROOT/bin"
R2_STORE="$SUITE_ROOT/r2"
DOP_STORE="$SUITE_ROOT/doppler"
TSA_DIR="$SUITE_ROOT/tsa"
CLA_DIR="$SUITE_ROOT/cla"
OUT_DIR="$SUITE_ROOT/out"
mkdir -p "$TOOLDIR" "$R2_STORE" "$DOP_STORE" "$TSA_DIR" "$CLA_DIR" "$OUT_DIR"
assert_fixture_dir "$TOOLDIR"
assert_fixture_dir "$R2_STORE"
assert_fixture_dir "$DOP_STORE"
assert_fixture_dir "$TSA_DIR"
assert_fixture_dir "$CLA_DIR"
assert_fixture_dir "$OUT_DIR"

# Generate ephemeral Test CA + TSA cert (OpenSSL 3.0+ & 4.x compatible) for dynamic provenance-seal
cat > "$TSA_DIR/openssl.cnf" <<'CNF'
[ ca ]
default_ca = CA_default

[ CA_default ]
dir = .
database = $dir/index.txt
new_certs_dir = $dir
certificate = $dir/cacert.pem
serial = $dir/serial
private_key = $dir/cakey.pem
default_md = sha256
policy = policy_any
default_days = 30

[ policy_any ]
commonName = supplied

[ req ]
distinguished_name = req_dn
prompt = no

[ req_dn ]
CN = Soleur P6 Test CA

[ req_tsa_dn ]
CN = Soleur P6 Test TSA

[ v3_ca ]
basicConstraints = critical, CA:TRUE
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash

[ v3_tsa ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, timeStamping
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always

[ tsa ]
default_tsa = tsa_config1

[ tsa_config1 ]
dir = .
serial = $dir/tsaserial
crypto_device = builtin
signer_cert = $dir/tsa.crt
certs = $dir/cacert.pem
signer_key = $dir/tsa.key
signer_digest = sha256
default_policy = 1.2.3.4.1
digests = sha256
accuracy = secs:1
clock_precision_digits = 0
ordering = no
tsa_name = yes
ess_cert_id_chain = no
ess_cert_id_alg = sha256
CNF

(
  cd "$TSA_DIR"
  : > index.txt
  printf '01\n' > serial
  printf '01\n' > tsaserial
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout cakey.pem -out cacert.pem \
    -days 30 -subj '/CN=Soleur P6 Test CA' -config openssl.cnf -extensions v3_ca >/dev/null 2>&1
  /usr/bin/openssl req -new -newkey rsa:2048 -nodes -keyout tsa.key -out tsa.csr \
    -subj '/CN=Soleur P6 Test TSA' -config openssl.cnf >/dev/null 2>&1
  /usr/bin/openssl ca -batch -config openssl.cnf -in tsa.csr -out tsa.crt \
    -extensions v3_tsa >/dev/null 2>&1
)

cat > "$TOOLDIR/curl" <<'PYEOF'
#!/usr/bin/env python3
"""Fake S3 SigV4 + FreeTSA curl for r2-cla-evidence-move.test.sh."""
import base64, email.utils, hashlib, json, os, pathlib, re, subprocess, sys, time
import urllib.parse

store = pathlib.Path(os.environ["FAKE_R2_STORE"])
policy = json.loads((store / "policy.json").read_text())
log_path = store / "requests.jsonl"

args = sys.argv[1:]
method = "GET"
hdr_out = None
body_out = None
write_fmt = None
upload_file = None
data_bin = None
cfg_path = None
headers_in = {}
url = None
seen = {}

def refuse(msg):
    # TD-3: the fake models EXACTLY the wrapper's argv; anything else is a refusal the suite asserts on.
    with (store / "curl-refused.log").open("a") as fh:
        fh.write(msg + "\n")
    sys.stderr.write(f"fake-curl refused: {msg}\n")
    sys.exit(64)

FORBIDDEN = ("--proxy", "-x", "-k", "--insecure", "--proxy-insecure", "--socks5", "--socks5-hostname",
             "--preproxy", "-p", "--proxytunnel", "--resolve", "--connect-to")
for a in args:
    if a in FORBIDDEN or a.startswith("--proxy") or a.startswith("--socks") or a.startswith("-x"):
        refuse(f"forbidden transport flag {a!r}")
if not args or args[0] != "--disable":
    refuse("--disable must be argv[0]")
# Real curl >= 8.x exits 43 on this pair (#13199 P6 H4, 2026-12-17); the stub must refuse it too.
if "--path-as-is" in args and "--aws-sigv4" in args:
    refuse("--path-as-is with --aws-sigv4: curl>=8.x exits 43")

PINNED = {"--proto": "=https", "--proto-redir": "=https", "--noproxy": "*", "--aws-sigv4": "aws:amz:auto:s3",
          "-K": "/dev/fd/3", "-w": "%{http_code}"}
VALUED = ("-X", "-D", "-o", "-w", "-T", "--data-binary", "-K", "-H", "--proto", "--proto-redir",
          "--noproxy", "--max-time", "--connect-timeout", "--aws-sigv4")
BARE = ("--disable", "--globoff", "--silent", "--head")
i = 0
while i < len(args):
    a = args[i]
    if a in VALUED:
        if i + 1 >= len(args):
            refuse(f"{a} missing value")
        v = args[i + 1]
        seen[a] = seen.get(a, 0) + 1
        if a != "-H" and seen[a] > 1:
            refuse(f"{a} given {seen[a]} times")
        if a in PINNED and v != PINNED[a]:
            refuse(f"{a} value {v!r} != {PINNED[a]!r}")
        if a in ("--max-time", "--connect-timeout") and not v.isdigit():
            refuse(f"{a} value {v!r} not integer seconds")
        if a == "-X":
            method = v
            if method == "HEAD":
                refuse("-X HEAD hangs real curl; use --head")
            if method not in ("GET", "PUT", "DELETE", "POST"):
                refuse(f"-X {method!r} not modeled")
        elif a == "-D":
            hdr_out = v
        elif a == "-o":
            body_out = v
        elif a == "-w":
            write_fmt = v
        elif a == "-T":
            upload_file = v
        elif a == "--data-binary":
            data_bin = v
        elif a == "-K":
            cfg_path = v
        elif a == "-H":
            k, _, hv = v.partition(":")
            headers_in[k.strip().lower()] = hv.strip()
        i += 2
    elif a in BARE:
        seen[a] = seen.get(a, 0) + 1
        if seen[a] > 1:
            refuse(f"{a} given {seen[a]} times")
        if a == "--head":
            method = "HEAD"
        i += 1
    elif a.startswith("https://"):
        if url is not None:
            refuse("more than one URL operand")
        url = a; i += 1
    else:
        refuse(f"unmodeled argument {a!r}")

if url is None:
    refuse("no https:// URL operand")
for req in ("--disable", "--globoff", "--proto", "--proto-redir", "--noproxy", "--silent",
            "--connect-timeout", "--max-time", "-D", "-o", "-w"):
    if seen.get(req, 0) != 1:
        refuse(f"{req} must appear exactly once (got {seen.get(req, 0)})")
if url != "https://freetsa.org/tsr":
    for req in ("--aws-sigv4", "-K"):
        if seen.get(req, 0) != 1:
            refuse(f"{req} must appear exactly once on S3 requests (got {seen.get(req, 0)})")
    if seen.get("--data-binary"):
        refuse("--data-binary not modeled on S3 requests")

def log_req(entry):
    with log_path.open("a") as fh:
        fh.write(json.dumps(entry) + "\n")

def emit(code, body=b"", extra_hdrs=None, date_override=None):
    date_hdr = date_override if date_override is not None else policy.get("date_override")
    if date_hdr is None:
        date_hdr = email.utils.formatdate(time.time(), usegmt=True)
    hdrs = [f"HTTP/1.1 {code} TEST"]
    if date_hdr != "__OMIT__":
        hdrs.append(f"Date: {date_hdr}")
    for hk, hv in (extra_hdrs or {}).items():
        hdrs.append(f"{hk}: {hv}")
    hdrs.append("")
    if hdr_out:
        pathlib.Path(hdr_out).write_text("\r\n".join(hdrs) + "\r\n")
    if body_out:
        pathlib.Path(body_out).write_bytes(body)
    if write_fmt == "%{http_code}":
        sys.stdout.write(str(code))
    sys.exit(0)

# FreeTSA RFC 3161 endpoint
if url == "https://freetsa.org/tsr" and method == "POST":
    tsa_dir = pathlib.Path(os.environ["FAKE_FREETSA_DIR"])
    log_req({"kind": "freetsa", "method": method, "argv": args})
    if policy.get("freetsa_status_override") is not None:
        emit(int(policy["freetsa_status_override"]), b"TSA error")
    if not data_bin or not data_bin.startswith("@"):
        emit(400, b"missing @tsq")
    tsq_path = data_bin[1:]
    out_tsr = tsa_dir / "reply.tsr"
    res = subprocess.run(
        ["/usr/bin/openssl", "ts", "-reply", "-queryfile", tsq_path,
         "-out", str(out_tsr), "-config", str(tsa_dir / "openssl.cnf")],
        cwd=str(tsa_dir), capture_output=True
    )
    if res.returncode != 0:
        sys.stderr.write(res.stderr.decode(errors="replace"))
        emit(500, b"openssl ts reply failed")
    tsr_bytes = out_tsr.read_bytes()
    if policy.get("tamper_freetsa_tsr"):
        tsr_bytes = tsr_bytes[:-4] + bytes([b ^ 0xFF for b in tsr_bytes[-4:]])
    emit(200, tsr_bytes, {"Content-Type": "application/timestamp-reply"})

if cfg_path is None:
    sys.stderr.write("missing -K\n")
    sys.exit(2)
cfg_text = pathlib.Path(cfg_path).read_text()
m_user = re.search(r'user\s*=\s*"([^"]+):([^"]+)"', cfg_text)
if not m_user:
    sys.stderr.write("bad -K user\n")
    sys.exit(2)
kid, _sec = m_user.group(1), m_user.group(2)

m_url = re.match(r'^https://([0-9a-f]{32})\.r2\.cloudflarestorage\.com/([^/?]+)(/[^?]*)?(\?.*)?$', url or "")
if not m_url:
    sys.stderr.write(f"bad url {url}\n")
    sys.exit(2)
acct, bucket, key_path, query = m_url.group(1), m_url.group(2), (m_url.group(3) or "").lstrip("/"), (m_url.group(4) or "")

LEGACY = "4d5ba6f096b2686fbdd404167dd4e125"
SOLEUR = "66d4f93f7397f196544e9fe84c3557c2"
side = "legacy" if acct == LEGACY else ("soleur" if acct == SOLEUR else "other")
bdir = store / side / bucket
bdir.mkdir(parents=True, exist_ok=True)
meta_path = store / side / f"{bucket}.meta.json"
meta = json.loads(meta_path.read_text()) if meta_path.is_file() else {}

log_req({"kind": "s3", "side": side, "bucket": bucket, "method": method, "key": key_path, "query": query, "kid8": kid[:8], "argv": args})

# Per-key transient status sequence (for 5xx/429 retry tests)
seq_map = policy.get("put_status_seq", {})
if method == "PUT" and key_path in seq_map and seq_map[key_path]:
    nxt = seq_map[key_path].pop(0)
    (store / "policy.json").write_text(json.dumps(policy))
    if nxt != 200:
        emit(int(nxt), b"<Error><Code>ServiceUnavailable</Code></Error>")

forced_status = policy.get("status_override")
if forced_status is not None:
    emit(int(forced_status), b"<Error><Code>ServiceUnavailable</Code></Error>")

kid_key = kid[:8]
allowed = policy.get("allow", {}).get(kid_key, [])
revoked = set(policy.get("revoked", []))
target_id = f"{side}:{bucket}"
if kid_key in revoked or target_id not in allowed:
    code = int(policy.get("deny_codes", {}).get(target_id, 403))
    emit(code, b"<Error><Code>AccessDenied</Code></Error>")

ro_set = set(policy.get("readonly", []))
if method in ("PUT", "DELETE") and kid_key in ro_set:
    emit(403, b"<Error><Code>AccessDenied</Code></Error>")

def all_keys(root_dir):
    out = []
    for p in root_dir.rglob("*"):
        if p.is_file():
            out.append(p.relative_to(root_dir).as_posix())
    return sorted(out)

def etag_for(side_name, rel_key, data_bytes):
    if side_name == "legacy" and policy.get("legacy_multipart_etags", {}).get(rel_key):
        return policy["legacy_multipart_etags"][rel_key]
    return hashlib.md5(data_bytes).hexdigest()

# ListObjectsV2 with pagination
if method == "GET" and not key_path and "list-type=2" in query:
    if policy.get("malformed_list_xml"):
        emit(200, policy["malformed_list_xml"].encode())
    qs = urllib.parse.parse_qs(query.lstrip("?"), keep_blank_values=True)
    token = qs.get("continuation-token", [""])[0]
    keys = all_keys(bdir)
    page_size = int(policy.get("page_size", 1000))
    if policy.get("pagination_loop"):
        page_keys = []
        next_tok = "tok&loop=1"
        trunc = "true"
    else:
        start = 0
        if token:
            if token.startswith("p&off="):
                start = int(token.split("=", 1)[1])
            else:
                emit(400, b"<Error><Code>InvalidArgument</Code></Error>")
        page_keys = keys[start:start + page_size]
        if start + page_size < len(keys):
            trunc = "true"
            next_tok = f"p&off={start + page_size}"
        else:
            trunc = "false"
            next_tok = ""
    items = []
    for k in page_keys:
        data = (bdir / k).read_bytes()
        et = etag_for(side, k, data)
        lm = meta.get(k, {}).get("last_modified", "2026-12-04T08:48:18.000Z")
        items.append(
            f"<Contents><Key>{k}</Key><LastModified>{lm}</LastModified>"
            f"<ETag>&quot;{et}&quot;</ETag><Size>{len(data)}</Size></Contents>"
        )
    tok_xml = ""
    if next_tok:
        esc = next_tok.replace("&", "&amp;")
        tok_xml = f"<NextContinuationToken>{esc}</NextContinuationToken>"
    xml = (
        f'<?xml version="1.0" encoding="UTF-8"?>'
        f'<ListBucketResult><Name>{bucket}</Name><KeyCount>{len(page_keys)}</KeyCount>'
        f'<IsTruncated>{trunc}</IsTruncated>{tok_xml}{"".join(items)}</ListBucketResult>'
    ).encode()
    emit(200, xml, {"Content-Type": "application/xml"})

# HEAD object
if method == "HEAD" and key_path:
    obj = bdir / key_path
    if not obj.is_file():
        emit(404, b"")
    data = obj.read_bytes()
    et = etag_for(side, key_path, data)
    ct = meta.get(key_path, {}).get("content_type", "application/json")
    emit(200, b"", {"ETag": f'"{et}"', "Content-Length": str(len(data)), "Content-Type": ct})

# GET object
if method == "GET" and key_path:
    obj = bdir / key_path
    if not obj.is_file():
        emit(404, b"<Error><Code>NoSuchKey</Code></Error>")
    data = obj.read_bytes()
    et = etag_for(side, key_path, data)
    ct = meta.get(key_path, {}).get("content_type", "application/json")
    emit(200, data, {"ETag": f'"{et}"', "Content-Type": ct})

# PUT object
if method == "PUT" and key_path:
    if side == "legacy":
        emit(403, b"WRITE TO LEGACY FORBIDDEN")
    obj = bdir / key_path
    worm_mode = policy.get("soleur_worm_mode", "off")  # off | 409 | 403 | 412 | overwrite
    if obj.is_file():
        if worm_mode in ("409", "403"):
            emit(int(worm_mode), b"<Error><Code>ObjectLockedByBucketPolicy</Code></Error>")
        elif worm_mode == "412" and headers_in.get("if-none-match") == "*":
            emit(412, b"<Error><Code>PreconditionFailed</Code></Error>")
        elif worm_mode == "off" and headers_in.get("if-none-match") == "*":
            emit(412, b"<Error><Code>PreconditionFailed</Code></Error>")
    data = pathlib.Path(upload_file).read_bytes()
    md5_b64 = base64.b64encode(hashlib.md5(data).digest()).decode()
    if "content-md5" in headers_in and headers_in["content-md5"] != md5_b64:
        emit(400, b"<Error><Code>BadDigest</Code></Error>")
    sha = hashlib.sha256(data).hexdigest()
    if "x-amz-content-sha256" in headers_in and headers_in["x-amz-content-sha256"] != sha:
        emit(400, b"<Error><Code>XAmzContentSHA256Mismatch</Code></Error>")
    obj.parent.mkdir(parents=True, exist_ok=True)
    obj.write_bytes(data)
    meta[key_path] = {
        "content_type": headers_in.get("content-type", "application/octet-stream"),
        "last_modified": "2026-12-16T15:00:00.000Z",
    }
    meta_path.write_text(json.dumps(meta))
    md5_hex = hashlib.md5(data).hexdigest()
    emit(200, b"", {"ETag": f'"{md5_hex}"'})

# DELETE object
if method == "DELETE" and key_path:
    if side == "legacy":
        emit(403, b"DELETE ON LEGACY FORBIDDEN")
    worm_mode = policy.get("soleur_worm_mode", "off")
    if worm_mode in ("409", "403"):
        emit(int(worm_mode), b"<Error><Code>ObjectLockedByBucketPolicy</Code></Error>")
    obj = bdir / key_path
    if obj.is_file():
        obj.unlink()
    emit(204, b"")

emit(400, b"unsupported")
PYEOF
chmod +x "$TOOLDIR/curl"

cat > "$TOOLDIR/doppler" <<'PYEOF'
#!/usr/bin/env python3
"""Fake Doppler CLI for r2-cla-evidence-move.test.sh."""
import json, os, pathlib, sys

st_path = pathlib.Path(os.environ["FAKE_DOPPLER_STATE"])
st = json.loads(st_path.read_text())
args = sys.argv[1:]
st.setdefault("calls", []).append(args)

def get_flag(flag):
    if flag in args:
        idx = args.index(flag)
        if idx + 1 < len(args):
            return args[idx + 1]
    return None

if len(args) >= 2 and args[0] == "secrets" and args[1] == "get":
    name = args[2]
    proj = get_flag("-p")
    cfg = get_flag("-c")
    val = st.get("secrets", {}).get(f"{proj}/{cfg}/{name}", "")
    st_path.write_text(json.dumps(st))
    sys.stdout.write(val)
    sys.exit(0)

if len(args) >= 2 and args[0] == "secrets" and args[1] == "set":
    name = args[2]
    proj = get_flag("-p")
    cfg = get_flag("-c")
    fail_on = st.get("fail_on")
    if fail_on == f"{cfg}:{name}":
        st_path.write_text(json.dumps(st))
        sys.stderr.write("injected doppler write failure\n")
        sys.exit(1)
    val = sys.stdin.read()
    key = f"{proj}/{cfg}/{name}"
    old = st.get("secrets", {}).get(key)
    st.setdefault("secrets", {})[key] = val
    if old != val:
        seq = st.get("act_seq", 10) + 1
        st["act_seq"] = seq
        act_cfg = st.get("emit_activity_config", cfg)
        st.setdefault("activity", []).insert(0, {
            "id": f"act_{seq}",
            "project": proj,
            "text": f"Modified secrets in {act_cfg} of {proj} project with 1 updated",
            "created_at": "2026-12-16T15:00:00Z",
        })
    st_path.write_text(json.dumps(st))
    sys.exit(0)

if len(args) >= 1 and args[0] == "activity":
    if "-p" in args or "--project" in args:
        st_path.write_text(json.dumps(st))
        sys.stderr.write("Error: unknown shorthand flag: 'p' in -p\n")
        sys.exit(1)
    # CQA-1 knob: fail ONLY the next N activity lookups ("exit" -> CLI error, "garbage" -> non-JSON)
    fail_mode = st.get("activity_fail_mode")
    if fail_mode and st.get("activity_fail_skip", 0) > 0:
        st["activity_fail_skip"] -= 1
    elif fail_mode and st.get("activity_fail_remaining", 0) > 0:
        st["activity_fail_remaining"] -= 1
        st_path.write_text(json.dumps(st))
        if fail_mode == "exit":
            sys.stderr.write("Error: Unable to fetch activity logs (injected)\n")
            sys.exit(1)
        sys.stdout.write("<html>502 Bad Gateway</html>")
        sys.exit(0)
    st_path.write_text(json.dumps(st))
    if st.get("activity_wrapped"):
        sys.stdout.write(json.dumps({"logs": st.get("activity", [])}))
    else:
        sys.stdout.write(json.dumps(st.get("activity", [])))
    sys.exit(0)

st_path.write_text(json.dumps(st))
sys.exit(2)
PYEOF
chmod +x "$TOOLDIR/doppler"

# --- Fixture helpers -----------------------------------------------------------------------------
write_cla_json() {
  cat > "$CLA_DIR/cla.json" <<JSON
{
  "signedContributors": [
    {
      "name": "${CANARY_LOGIN}",
      "id": ${CANARY_ID},
      "comment_id": 5550001,
      "created_at": "2026-12-04T08:48:18Z",
      "repoId": 1143547205,
      "pullRequestNo": ${CANARY_PR}
    },
    {
      "name": "degraded-signer",
      "id": 8880002,
      "comment_id": 5550002,
      "created_at": "2026-11-10T10:00:00Z",
      "repoId": 1143547205,
      "pullRequestNo": 1002
    },
    {
      "name": "backfilled-signer",
      "id": 8880003,
      "comment_id": 5550003,
      "created_at": "2026-05-04T13:13:53Z",
      "repoId": 1143547205,
      "pullRequestNo": 1003
    },
    {
      "name": "preexisted-signer",
      "id": 8880004,
      "comment_id": 5550004,
      "created_at": "2026-02-27T09:53:45Z",
      "repoId": 1143547205,
      "pullRequestNo": 1004
    }
  ]
}
JSON
}

reset_r2() {
  assert_fixture_dir "$R2_STORE"
  rm -rf "$R2_STORE/legacy" "$R2_STORE/soleur" "$R2_STORE/requests.jsonl"
  mkdir -p \
    "$R2_STORE/legacy/soleur-cla-evidence" \
    "$R2_STORE/soleur/soleur-cla-evidence" \
    "$R2_STORE/soleur/soleur-terraform-state" \
    "$R2_STORE/soleur/soleur-terraform-state-privileged" \
    "$R2_STORE/soleur/soleur-workspaces-luks-header" \
    "$R2_STORE/soleur/soleur-workspaces-luks-header-web"
  cat > "$R2_STORE/policy.json" <<'JSON'
{
  "allow": {
    "f1701111": ["soleur:soleur-cla-evidence"],
    "f1702222": ["legacy:soleur-cla-evidence"],
    "f1703333": ["legacy:soleur-cla-evidence"],
    "f1704444": ["legacy:soleur-cla-evidence"]
  },
  "readonly": ["f1702222"],
  "revoked": [],
  "soleur_worm_mode": "off",
  "page_size": 1000
}
JSON
}

seed_obj() {
  local side="$1" key="$2" body="$3" ct="${4:-application/json}" lm="${5:-2026-12-04T08:48:18.000Z}"
  local target="$R2_STORE/$side/soleur-cla-evidence/$key"
  mkdir -p "$(dirname "$target")"
  printf '%s' "$body" > "$target"
  python3 -c '
import json, pathlib, sys
mp = pathlib.Path(sys.argv[1])
meta = json.loads(mp.read_text()) if mp.is_file() else {}
meta[sys.argv[2]] = {"content_type": sys.argv[3], "last_modified": sys.argv[4]}
mp.write_text(json.dumps(meta))
' "$R2_STORE/$side/soleur-cla-evidence.meta.json" "$key" "$ct" "$lm"
}

seed_sig_json() {
  local side="$1" json_payload="$2"
  local sha
  sha="$(printf '%s' "$json_payload" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
  seed_obj "$side" "signatures/${sha}.json" "$json_payload" "application/json"
  printf 'signatures/%s.json' "$sha"
}

seed_canonical_legacy() {
  reset_r2
  write_cla_json
  # 1. Live signer with trailing newline in comment_body (tests jq -j vs jq -r!)
  local cbody_nl="${CANARY_COMMENT}"$'\n'
  local csha_nl
  csha_nl="$(printf '%s' "$cbody_nl" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
  local sig1
  sig1="$(/usr/bin/jq -nc \
    --arg cb "$cbody_nl" --arg csha "$csha_nl" \
    --arg login "$CANARY_LOGIN" --argjson aid "$CANARY_ID" --argjson pr "$CANARY_PR" \
    '{schema_version:"1.0",comment_id:5550001,comment_body:$cb,comment_body_sha256:$csha,actor:{login:$login,id:$aid,type:"User"},pr_of_record:{number:$pr,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-04T08:48:18Z",capture_method:"live",workflow_run_id:1001}')"
  SIG1_KEY="$(seed_sig_json legacy "$sig1")"

  # 2. Live-degraded signer (comment_body: null, comment_body_sha256: null, matching (actor.id, comment_id))
  local sig2
  sig2="$(/usr/bin/jq -nc \
    '{schema_version:"1.0",comment_id:5550002,comment_body:null,comment_body_sha256:null,actor:{login:"degraded-signer",id:8880002,type:"User"},pr_of_record:{number:1002,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-11-10T10:00:00Z",capture_method:"live-degraded",workflow_run_id:1002,comment_body_fetch_failed:true}')"
  seed_sig_json legacy "$sig2" >/dev/null

  # 3. Backfilled & backfilled-pre-existed signers (all 4 capture_method values)
  local cbody3="I have read the CLA Document and I hereby sign the CLA"
  local csha3
  csha3="$(printf '%s' "$cbody3" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
  local sig3
  sig3="$(/usr/bin/jq -nc --arg cb "$cbody3" --arg csha "$csha3" \
    '{schema_version:"1.0",comment_id:9999999,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"backfilled-signer",id:8880003,type:"User"},pr_of_record:{number:1003,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-05-04T13:13:53Z",capture_method:"backfilled",workflow_run_id:1003}')"
  seed_sig_json legacy "$sig3" >/dev/null

  local sig4
  sig4="$(/usr/bin/jq -nc --arg cb "$cbody3" --arg csha "$csha3" \
    '{schema_version:"1.0",comment_id:5550004,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"preexisted-signer",id:8880004,type:"User"},pr_of_record:{number:1004,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-02-27T09:53:45Z",capture_method:"backfilled-pre-existed",workflow_run_id:1004}')"
  seed_sig_json legacy "$sig4" >/dev/null

  # 4. Allowlist bypass record (with [bot] -> -bot principal_safe derivation)
  seed_obj legacy "allowlist/dependabot-bot/2026-q4.json" \
    '{"schema_version":"1.0","principal":"dependabot[bot]","principal_safe":"dependabot-bot","db_id":49699333,"quarter":"2026-q4","first_seen_at":"2026-10-01T00:00:00Z","first_pr":1010,"allowlist_source":"cla.yml#with.allowlist"}' \
    "application/json"

  # 5. Tombstone record
  local dead_sha="1111111111111111111111111111111111111111111111111111111111111111"
  seed_obj legacy "tombstones/${dead_sha}.deleted.json" \
    "{\"schema_version\":\"1.0\",\"deleted_at\":\"2026-06-01T00:00:00Z\",\"admin_actor\":\"ops@soleur.ai\",\"gdpr_request_ref\":\"DSAR-2026-001\",\"prior_object_sha\":\"${dead_sha}\",\"override_reason\":\"verified art 17 erasure\"}" \
    "application/json"

  # 6. Real committed FreeTSA fixture pair (validated offline against bundled freetsa/{cacert.pem,tsa.crt})
  mkdir -p "$R2_STORE/legacy/soleur-cla-evidence/timestamps/2026-05"
  cp "$FIXTURE_MANIFEST" "$R2_STORE/legacy/soleur-cla-evidence/timestamps/2026-05/manifest.jsonl"
  cp "$FIXTURE_TSR" "$R2_STORE/legacy/soleur-cla-evidence/timestamps/2026-05/manifest.tsr"
  python3 -c '
import json, pathlib, sys
mp = pathlib.Path(sys.argv[1])
meta = json.loads(mp.read_text()) if mp.is_file() else {}
meta["timestamps/2026-05/manifest.jsonl"] = {"content_type": "application/x-ndjson", "last_modified": "2026-05-04T06:00:00.000Z"}
meta["timestamps/2026-05/manifest.tsr"] = {"content_type": "application/timestamp-reply", "last_modified": "2026-05-04T06:00:01.000Z"}
mp.write_text(json.dumps(meta))
' "$R2_STORE/legacy/soleur-cla-evidence.meta.json"

  # 7. Throwaway bootstrap-probe object (P6-2: classified probe, excluded from copy)
  seed_obj legacy "bootstrap-probe/20260518T120000Z.json" '{"probe":true}' "application/json"
}

reset_doppler() {
  assert_fixture_dir "$DOP_STORE"
  cat > "$DOP_STORE/state.json" <<JSON
{
  "secrets": {
    "soleur/prd_cla/R2_CLA_EVIDENCE_ACCESS_KEY_ID": "${KID_LEG_OLD}",
    "soleur/prd_cla/R2_CLA_EVIDENCE_SECRET": "${SEC_LEG_OLD}",
    "soleur/prd_cla/R2_CLA_EVIDENCE_ENDPOINT": "${LEGACY_ENDPOINT}",
    "soleur/prd_cla/R2_CLA_EVIDENCE_BUCKET": "soleur-cla-evidence"
  },
  "activity": [
    {
      "id": "act_1",
      "project": "soleur",
      "text": "Modified secrets in prd_cla of soleur project with 1 updated",
      "created_at": "2026-05-18T12:00:00Z"
    }
  ],
  "act_seq": 10,
  "calls": []
}
JSON
}

OUT="" ERR="" RRC=0
SIG1_KEY=""
RUN_SUT_BIN=""
SUT_ARGS=()
run_sut() {
  local out_f="$SUITE_ROOT/sut.out" err_f="$SUITE_ROOT/sut.err"
  RRC=0
  /usr/bin/env -i \
    PATH="/usr/bin:/bin" \
    HOME="$SUITE_ROOT" \
    R2_CLA_MOVE_TOOLDIR="$TOOLDIR" \
    R2_CLA_MOVE_SHM_DIR="$SHM_TEST" \
    FAKE_R2_STORE="$R2_STORE" \
    FAKE_DOPPLER_STATE="$DOP_STORE/state.json" \
    FAKE_FREETSA_DIR="$TSA_DIR" \
    "$@" \
    /usr/bin/bash --noprofile --norc -p "${RUN_SUT_BIN:-$SUT}" "${SUT_ARGS[@]}" \
    >"$out_f" 2>"$err_f" || RRC=$?
  OUT="$(cat "$out_f")"
  ERR="$(cat "$err_f")"
  # FR1-PR1: single choke point, so every credentialed run is leak-checked by construction
  local leaks
  leaks="$(canary_leaks_in "$OUT$ERR")"
  if [[ -n "$leaks" ]]; then
    fail "run_sut(${SUT_ARGS[0]:-none}): canary leak:${leaks}"
  else
    pass
  fi
}

count_s3_puts() {
  python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
if not p.is_file():
    print(0); sys.exit(0)
n = 0
for line in p.read_text().splitlines():
    r = json.loads(line)
    if r.get("kind") == "s3" and r.get("method") == "PUT":
        n += 1
print(n)
' "$R2_STORE/requests.jsonl"
}

count_s3_deletes() {
  python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
if not p.is_file():
    print(0); sys.exit(0)
n = 0
for line in p.read_text().splitlines():
    r = json.loads(line)
    if r.get("kind") == "s3" and r.get("method") == "DELETE":
        n += 1
print(n)
' "$R2_STORE/requests.jsonl"
}

# TD-3: every logged curl argv pins --disable first, --noproxy '*' exactly once, --proto/--proto-redir
# '=https', SigV4 scope 'aws:amz:auto:s3' on S3 calls, and carries no proxy/insecure flag anywhere.
argv_contract() {
  python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
if not p.is_file():
    print("bad: no requests.jsonl"); sys.exit(0)
FORB = {"--proxy", "-x", "-k", "--insecure", "--proxy-insecure", "--preproxy", "--socks5", "--socks5-hostname"}
def vals(argv, flag):
    return [argv[i + 1] for i, a in enumerate(argv) if a == flag and i + 1 < len(argv)]
n, bad = 0, set()
for line in p.read_text().splitlines():
    r = json.loads(line)
    argv = r.get("argv")
    if not argv:
        bad.add("no-argv"); continue
    n += 1
    if argv[0] != "--disable":
        bad.add("disable-not-first")
    for flag, want in (("--noproxy", ["*"]), ("--proto", ["=https"]), ("--proto-redir", ["=https"])):
        if vals(argv, flag) != want:
            bad.add(f"{flag}={vals(argv, flag)}")
    sig = vals(argv, "--aws-sigv4")
    if r.get("kind") == "s3" and sig != ["aws:amz:auto:s3"]:
        bad.add(f"--aws-sigv4={sig}")
    for a in argv:
        if a in FORB or a.startswith("--proxy") or a.startswith("--socks"):
            bad.add(f"forbidden:{a}")
print("ok n>0" if n > 0 and not bad else f"bad n={n} {sorted(bad)}")
' "$R2_STORE/requests.jsonl"
}

# Prints one label per leaked canary (never the value itself); empty output means clean. Pure bash, no forks.
canary_leaks_in() {
  local blob="$1" cred
  [[ "$blob" == *"$CANARY_LOGIN"* ]] && printf ' login'
  [[ "$blob" == *"$CANARY_ID"* ]] && printf ' actor.id'
  [[ "$blob" == *"$CANARY_PR"* ]] && printf ' pr'
  [[ "$blob" == *CANARY_COMMENT_BODY_XYZ* ]] && printf ' comment_body'
  [[ -n "$SIG1_KEY" && "$blob" == *"$SIG1_KEY"* ]] && printf ' signature-key'
  for cred in "${CANARY_CREDS[@]}"; do
    [[ "$blob" == *"$cred"* ]] && printf ' cred(prefix=%s,len=%s)' "${cred:0:8}" "${#cred}"
  done
  [[ "$blob" =~ [0-9a-f]{8}(b{20,}|a{12,}f170) ]] && printf ' credential-shaped-fragment'
  return 0
}

assert_zero_canary_leaks() {
  local blob="$1" label="$2"
  assert_lack "$blob" "$CANARY_LOGIN" "$label: zero canary login leak"
  assert_lack "$blob" "$CANARY_ID" "$label: zero canary actor.id leak"
  assert_lack "$blob" "$CANARY_PR" "$label: zero canary PR number leak"
  assert_lack "$blob" "CANARY_COMMENT_BODY_XYZ" "$label: zero canary comment_body leak"
  if [[ -n "$SIG1_KEY" ]]; then
    assert_lack "$blob" "$SIG1_KEY" "$label: zero full signature key leak"
  fi
  # PR1: every fixture credential family (Soleur, legacy-read, legacy-old/live, legacy-restore)
  local cred
  for cred in "${CANARY_CREDS[@]}"; do
    assert_lack "$blob" "$cred" "$label: zero full credential leak (prefix ${cred:0:8}, len ${#cred})"
  done
  # Shape canary: every fixture secret/key id body is 8-hex then a b/a run; no fragment may surface
  if grep -qE '[0-9a-f]{8}(b{20,}|a{12,}f170)' <<<"$blob"; then
    fail "$label: credential-shaped fragment leaked"
  else
    pass
  fi
}

# ==================================================================================================
echo "--- CE1-CE6: Hardening, refusal-bypass guard, redirect-env, forbidden admin, tmpfs, seam ---"
# ==================================================================================================

# CE1: structural checks on SUT (existence, exit 78 + : "${!:?refusal bypassed}" parity, BASH_VERSINFO before <(...) )
if [[ -f "$SUT" ]]; then
  pass
else
  fail "CE1: SUT missing at $SUT"
  exit 1
fi

# shellcheck disable=SC2016
struct_res="$(python3 -c '
import pathlib, re, sys
src = pathlib.Path(sys.argv[1]).read_text()
# Strip comment-only lines
lines = [l for l in src.splitlines() if not re.match(r"^\s*#", l)]
code = "\n".join(lines)
e78 = len(re.findall(r"\bexit\s+78\b", code))
bypass = len(re.findall(r":\s*\"\$\{!:\?refusal bypassed\}\"", code))
# Check every exit 78 is paired with : "${!:?refusal bypassed}"
# Check BASH_VERSINFO[0] appears before any <(...) (or zero <(...) exist)
bv = code.find("BASH_VERSINFO[0]")
psub = code.find("<(")
order_ok = (bv != -1) and (psub == -1 or bv < psub)
print(f"e78={e78} bypass={bypass} order_ok={1 if order_ok else 0}")
' "$SUT")"
e78_cnt="$(awk '{for(i=1;i<=NF;i++) if($i~/^e78=/) print substr($i,5)}' <<<"$struct_res")"
bypass_cnt="$(awk '{for(i=1;i<=NF;i++) if($i~/^bypass=/) print substr($i,8)}' <<<"$struct_res")"
order_ok="$(awk '{for(i=1;i<=NF;i++) if($i~/^order_ok=/) print substr($i,10)}' <<<"$struct_res")"
assert_ne "0" "$e78_cnt" "CE1: SUT has exit 78 refusals"
assert_eq "$e78_cnt" "$bypass_cnt" "CE1: every exit 78 paired with refusal-bypass guard"
assert_eq "1" "$order_ok" "CE1: BASH_VERSINFO[0] check precedes any process substitution"

# CE2: xtrace (-x), BASH_XTRACEFD, and non-privileged (no -p) refusal
rc=0
/usr/bin/env -i PATH="/usr/bin:/bin" /usr/bin/bash --noprofile --norc -px "$SUT" key-prefixes >/dev/null 2>&1 || rc=$?
assert_eq 78 "$rc" "CE2a: refuses -x xtrace with exit 78"

rc=0
/usr/bin/env -i PATH="/usr/bin:/bin" BASH_XTRACEFD=2 /usr/bin/bash --noprofile --norc -p "$SUT" key-prefixes >/dev/null 2>&1 || rc=$?
assert_eq 78 "$rc" "CE2b: refuses BASH_XTRACEFD with exit 78"

rc=0
/usr/bin/env -i PATH="/usr/bin:/bin" /usr/bin/bash --noprofile --norc "$SUT" key-prefixes >/dev/null 2>&1 || rc=$?
assert_eq 78 "$rc" "CE2c: refuses non-privileged (no -p) shell with exit 78"

# CE3: REDIRECT_ENV refusal (DOPPLER_API_HOST, HTTPS_PROXY)
SUT_ARGS=(key-prefixes)
run_sut DOPPLER_API_HOST="https://evil.test" R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_LEG_OLD" R2_CLA_EVIDENCE_SECRET="$SEC_LEG_OLD"
assert_eq 78 "$RRC" "CE3a: refuses DOPPLER_API_HOST with exit 78"
assert_has "$ERR" "reason=redirect-env" "CE3a: reports reason=redirect-env"
assert_zero_canary_leaks "$OUT$ERR" "CE3a"

run_sut HTTPS_PROXY="http://proxy.test:8080" R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_LEG_OLD" R2_CLA_EVIDENCE_SECRET="$SEC_LEG_OLD"
assert_eq 78 "$RRC" "CE3b: refuses HTTPS_PROXY with exit 78"
assert_zero_canary_leaks "$OUT$ERR" "CE3b"

# CE4: FORBIDDEN_ADMIN_PREFIX bb4a334a refusal
SUT_ARGS=(key-prefixes)
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$BAD_ADMIN_KID" R2_CLA_EVIDENCE_SECRET="$BAD_ADMIN_SEC"
assert_eq 2 "$RRC" "CE4: refuses FORBIDDEN_ADMIN_PREFIX bb4a334a with exit 2"
assert_has "$ERR" "reason=forbidden-admin-token" "CE4: reports forbidden-admin-token"

# CE5: non-tmpfs /dev/shm refusal + zero leftover /dev/shm residue
# Use SCRIPT_DIR (ext4 workspace, never written to because init_shm_dir rejects non-tmpfs before mktemp)
seed_canonical_legacy
SUT_ARGS=(inventory --side legacy --staged)
run_sut R2_CLA_MOVE_SHM_DIR="$SCRIPT_DIR" P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 2 "$RRC" "CE5a: refuses non-tmpfs shm dir with exit 2"
assert_has "$ERR" "reason=not-tmpfs" "CE5a: reports reason=not-tmpfs"

# CE6: test seam refused when non-fixture credentials are loaded
SUT_ARGS=(key-prefixes)
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$NONFIX_KID" R2_CLA_EVIDENCE_SECRET="$NONFIX_SEC"
assert_eq 78 "$RRC" "CE6: refuses test seam with real-shaped non-fixture credentials"
assert_has "$ERR" "reason=test-seam-refused" "CE6: reports reason=test-seam-refused"

# ==================================================================================================
echo "--- CE7-CE11: Paginated inventory, key-prefixes, P6-2 probe exclusion, unknown-key fail-closed ---"
# ==================================================================================================

# CE7: key-prefixes (live + staged)
SUT_ARGS=(key-prefixes)
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_LEG_OLD" R2_CLA_EVIDENCE_SECRET="$SEC_LEG_OLD"
assert_eq 0 "$RRC" "CE7a: key-prefixes live exits 0"
assert_has "$OUT" "key-prefixes key_prefix=${KID_LEG_OLD:0:8}" "CE7a: emits live 8-hex key_prefix"

SUT_ARGS=(key-prefixes --staged)
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE7b: key-prefixes --staged exits 0"
assert_has "$OUT" "soleur_prefix=${KID_SOL:0:8}" "CE7b: emits soleur_prefix"
assert_has "$OUT" "legacy_prefix=${KID_LEG_RO:0:8}" "CE7b: emits legacy_prefix"

# CE8: Multi-page ListObjectsV2 pagination (page_size=2 across 9 objects -> 5 pages) + P6-2 probe exclusion
seed_canonical_legacy
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["page_size"] = 2
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(inventory --side legacy --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE8: paginated inventory exits 0"
assert_has "$OUT" "count=8" "CE8: counts 8 canonical objects (4 sig + 1 allowlist + 1 tombstone + 2 timestamp)"
assert_has "$OUT" "probe_count=1" "CE8: P6-2 classifies bootstrap-probe as probe_count=1"
assert_has "$OUT" "pages=5" "CE8: traverses all 5 pages via NextContinuationToken (& unescaped + @uri)"
assert_zero_canary_leaks "$OUT$ERR" "CE8"
# Verify zero /dev/shm residue
shm_left="$(find "$SHM_TEST" -mindepth 1 | wc -l | tr -d ' ')"
assert_eq "0" "$shm_left" "CE8: zero leftover files in /dev/shm after normal exit"

# CE9: Pagination loop guard fails closed
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["pagination_loop"] = True
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(inventory --side legacy --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE9: pagination loop guard fails closed"
assert_has "$ERR" "reason=pagination-loop" "CE9: emits reason=pagination-loop"

# CE10: Unknown key arriving on page 2 fails closed (Guard 1 mutation 4 / EC1)
seed_canonical_legacy
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["page_size"] = 2
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
seed_obj legacy "bootstrap-probe/stray.txt" "not-a-timestamp-probe" "text/plain"
SUT_ARGS=(inventory --side legacy --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE10a: stray bootstrap-probe key on page 2 fails closed"
assert_has "$ERR" "reason=unknown-key" "CE10a: emits reason=unknown-key"

seed_canonical_legacy
seed_obj legacy "misc/foo.json" "{}" "application/json"
SUT_ARGS=(inventory --side legacy --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE10b: unknown prefix misc/foo.json fails closed"
assert_has "$ERR" "reason=unknown-key" "CE10b: emits reason=unknown-key"

# CE11: Empty legacy or non-empty Soleur initial copy fails closed
reset_r2
write_cla_json
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE11a: empty legacy refuses copy"
assert_eq "0" "$(count_s3_puts)" "CE11a: 0 PUTs on empty legacy"

seed_canonical_legacy
seed_obj soleur "allowlist/dependabot-bot/2026-q4.json" '{"schema_version":"1.0","principal":"dependabot[bot]","principal_safe":"dependabot-bot","db_id":49699333,"quarter":"2026-q4","first_seen_at":"2026-10-01T00:00:00Z","first_pr":1010,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 2 "$RRC" "CE11b: non-empty Soleur refuses initial copy"
assert_has "$ERR" "reason=destination-not-empty" "CE11b: reports destination-not-empty"
assert_eq "0" "$(count_s3_puts)" "CE11b: 0 PUTs when destination non-empty"

# ==================================================================================================
echo "--- CE12-CE18: L6-4c non-signer stop-gate & per-object validation ---"
# ==================================================================================================

# CE12: Valid 4 capture_methods (incl. live-degraded + trailing newline comment_body) pass classify-signers
seed_canonical_legacy
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE12a: classify-signers passes all 4 capture_method values"
assert_has "$OUT" "signer_count=4" "CE12a: signer_count=4"
assert_has "$OUT" "non_signer_count=0" "CE12a: non_signer_count=0"
assert_has "$OUT" "probe_count=1" "CE12a: probe_count=1"
assert_zero_canary_leaks "$OUT$ERR" "CE12a"

# CE12b: 0 signatures/ passes cleanly AFTER validating cla.json
reset_r2
write_cla_json
seed_obj legacy "allowlist/dependabot-bot/2026-q4.json" \
  '{"schema_version":"1.0","principal":"dependabot[bot]","principal_safe":"dependabot-bot","db_id":49699333,"quarter":"2026-q4","first_seen_at":"2026-10-01T00:00:00Z","first_pr":1010,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE12b: 0 signatures passes cleanly when cla.json is valid"
assert_has "$OUT" "signer_count=0 non_signer_count=0" "CE12b: reports signer_count=0 non_signer_count=0"

# CE13: Guard 1 mutation 2 — empty signedContributors / invalid cla.json fails closed even with 0 signatures
printf '{"signedContributors":[]}\n' > "$CLA_DIR/empty-cla.json"
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/empty-cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE13a: empty signedContributors fails closed"
assert_has "$ERR" "reason=cla-ledger-invalid" "CE13a: reports reason=cla-ledger-invalid"

SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/does-not-exist.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE13b: unreadable cla.json fails closed"
assert_has "$ERR" "reason=cla-ledger-invalid" "CE13b: reports reason=cla-ledger-invalid"

# CE13c (SIM-1): --cla-json is a test-only ledger override; with no fixture seam it is refused at argument
# parse, before any credential load (no creds are supplied, so a regression fails closed on missing-creds).
for ns_sub in classify-signers verify copy; do
  ns_rc=0
  ns_extra=()
  [[ "$ns_sub" == classify-signers ]] && ns_extra=(--staged)
  /usr/bin/env -i PATH="/usr/bin:/bin" HOME="$SUITE_ROOT" \
    /usr/bin/bash --noprofile --norc -p "$SUT" "$ns_sub" "${ns_extra[@]}" --cla-json "$CLA_DIR/cla.json" \
    >"$SUITE_ROOT/noseam.out" 2>"$SUITE_ROOT/noseam.err" || ns_rc=$?
  assert_eq 78 "$ns_rc" "CE13c: $ns_sub --cla-json refused without the fixture seam"
  assert_has "$(cat "$SUITE_ROOT/noseam.err")" "reason=cla-json-seam-refused" "CE13c: $ns_sub reports cla-json-seam-refused"
done

# CE13d (SIM-1): production L6-4c ledger path (no --cla-json) reads origin/cla-signatures:signatures/cla.json
# from the wrapper's REPO_ROOT. Exercised against a hermetic fixture repo holding a synthesized ledger ref.
PROD_REPO="$SUITE_ROOT/prod-repo"
assert_fixture_dir "$PROD_REPO"
mkdir -p "$PROD_REPO/scripts" "$PROD_REPO/apps/cla-evidence/freetsa"
cp "$SUT" "$PROD_REPO/scripts/r2-cla-evidence-move.sh"
cp "$REPO_ROOT/apps/cla-evidence/freetsa/cacert.pem" "$PROD_REPO/apps/cla-evidence/freetsa/cacert.pem"
cp "$REPO_ROOT/apps/cla-evidence/freetsa/tsa.crt" "$PROD_REPO/apps/cla-evidence/freetsa/tsa.crt"
set_prod_ledger_ref() {
  local ledger_f="$1"
  assert_fixture_dir "$PROD_REPO"
  (
    # shellcheck source=lib/git-fixture-env.sh
    source "$SCRIPT_DIR/lib/git-fixture-env.sh"
    git_fixture_env "$PROD_REPO" || exit 2
    [[ -d "$PROD_REPO/.git" ]] || git -C "$PROD_REPO" init -q || exit 2
    blob="$(git -C "$PROD_REPO" hash-object -w "$ledger_f")" || exit 2
    sub="$(printf '100644 blob %s\tcla.json\n' "$blob" | git -C "$PROD_REPO" mktree)" || exit 2
    root="$(printf '040000 tree %s\tsignatures\n' "$sub" | git -C "$PROD_REPO" mktree)" || exit 2
    commit="$(git -C "$PROD_REPO" commit-tree "$root" -m "fixture cla-signatures ledger")" || exit 2
    git -C "$PROD_REPO" update-ref refs/remotes/origin/cla-signatures "$commit" || exit 2
  )
}
seed_canonical_legacy
prod_rc=0
set_prod_ledger_ref "$CLA_DIR/cla.json" || prod_rc=$?
assert_eq 0 "$prod_rc" "CE13d: built fixture repo with origin/cla-signatures ledger ref"
RUN_SUT_BIN="$PROD_REPO/scripts/r2-cla-evidence-move.sh"
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE13d: production ledger path (git show origin/cla-signatures) classifies all signers"
assert_has "$OUT" "signer_count=4 non_signer_count=0" "CE13d: production ledger yields signer_count=4"
assert_zero_canary_leaks "$OUT$ERR" "CE13d"

# Ledger CONTENT on the ref is what gates: drop the canary signer from the ref -> non-signer abort
/usr/bin/jq 'del(.signedContributors[0])' "$CLA_DIR/cla.json" > "$CLA_DIR/cla-minus-one.json"
prod_rc=0
set_prod_ledger_ref "$CLA_DIR/cla-minus-one.json" || prod_rc=$?
assert_eq 0 "$prod_rc" "CE13d: moved origin/cla-signatures to a ledger missing one signer"
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE13d: production ledger missing a signer aborts classify-signers"
assert_has "$OUT" "non_signer_count=1" "CE13d: production ledger reports non_signer_count=1"

# Missing ref fails closed
(
  # shellcheck source=lib/git-fixture-env.sh
  source "$SCRIPT_DIR/lib/git-fixture-env.sh"
  git_fixture_env "$PROD_REPO" || exit 2
  git -C "$PROD_REPO" update-ref -d refs/remotes/origin/cla-signatures
) || fail "CE13d: could not delete fixture ledger ref"
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE13d: missing origin/cla-signatures ref fails closed"
assert_has "$ERR" "reason=cla-ledger-invalid" "CE13d: missing ref reports cla-ledger-invalid"
RUN_SUT_BIN=""

# CE14: Guard 1 mutation 1 — unsigned actor.id, Bot actor, cross-signer comment_id, and discussion comment (#7813)
# 14a: unsigned actor.id (after valid signers) -> copy aborts with non_signer_count=1 and 0 PUTs
seed_canonical_legacy
bad_cbody="I have read the CLA Document and I hereby sign the CLA"
bad_csha="$(printf '%s' "$bad_cbody" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
bad_sig="$(/usr/bin/jq -nc --arg cb "$bad_cbody" --arg csha "$bad_csha" \
  '{schema_version:"1.0",comment_id:7770001,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"unsigned-person",id:7779999,type:"User"},pr_of_record:{number:2001,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2001}')"
seed_sig_json legacy "$bad_sig" >/dev/null
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14a: unsigned actor.id aborts copy"
assert_has "$OUT$ERR" "non_signer_count=1" "CE14a: reports non_signer_count=1"
assert_eq "0" "$(count_s3_puts)" "CE14a: 0 PUTs issued when non-signer found"
assert_lack "$OUT$ERR" "unsigned-person" "CE14a: zero non-signer login leak"

# 14b: Bot actor quoting sign phrase
seed_canonical_legacy
bot_sig="$(/usr/bin/jq -nc --arg cb "$bad_cbody" --arg csha "$bad_csha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550001,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"some-bot[bot]",id:$aid,type:"Bot"},pr_of_record:{number:2002,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2002}')"
seed_sig_json legacy "$bot_sig" >/dev/null
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14b: Bot actor rejected as non-signer"
assert_has "$OUT" "non_signer_count=1" "CE14b: Bot reports non_signer_count=1"

# 14c: Cross-signer (actor.id of signer A, comment_id of signer B, non-phrase comment)
seed_canonical_legacy
disc_body="Looks good to me, thanks!"
disc_sha="$(printf '%s' "$disc_body" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
x_sig="$(/usr/bin/jq -nc --arg cb "$disc_body" --arg csha "$disc_sha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550002,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"x-signer",id:$aid,type:"User"},pr_of_record:{number:2003,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2003}')"
seed_sig_json legacy "$x_sig" >/dev/null
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14c: cross-signer comment_id + non-phrase rejected (#7813)"
assert_has "$OUT" "non_signer_count=1" "CE14c: reports non_signer_count=1"

# 14d: Cross-signer (actor.id of signer A, comment_id of signer B, WITH CLA sign phrase!)
seed_canonical_legacy
xp_body="I have read the CLA Document and I hereby sign the CLA"
xp_sha="$(printf '%s' "$xp_body" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
xp_sig="$(/usr/bin/jq -nc --arg cb "$xp_body" --arg csha "$xp_sha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550002,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"x-signer-phrase",id:$aid,type:"User"},pr_of_record:{number:2004,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2004}')"
seed_sig_json legacy "$xp_sig" >/dev/null
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14d: cross-signer comment_id WITH sign phrase still rejected"
assert_has "$OUT" "non_signer_count=1" "CE14d: reports non_signer_count=1"

# 14e: Concatenated multi-JSON object stream (first non-signer, second valid signer) fails closed
seed_canonical_legacy
ok_body="I have read the CLA Document and I hereby sign the CLA"
ok_sha="$(printf '%s' "$ok_body" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
ok_sig="$(/usr/bin/jq -nc --arg cb "$ok_body" --arg csha "$ok_sha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550001,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"ok-signer",id:$aid,type:"User"},pr_of_record:{number:2005,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2005}')"
multi_json="${x_sig}"$'\n'"${ok_sig}"
seed_sig_json legacy "$multi_json" >/dev/null
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE14e: concatenated multi-JSON stream fails closed before any PUT"
assert_eq "0" "$(count_s3_puts)" "CE14e: 0 PUTs on multi-JSON stream"

# 14f: Stray bootstrap-probe/* on Soleur fails closed as unknown-key
seed_canonical_legacy
seed_obj soleur "bootstrap-probe/20261216T010203Z.json" '{"probe":true}'
SUT_ARGS=(inventory --side soleur --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_ne 0 "$RRC" "CE14f: bootstrap-probe/* on Soleur fails closed as unknown-key"
assert_has "$ERR" "reason=unknown-key" "CE14f: reports reason=unknown-key"

# CE15: Content-addressed SHA mismatch + schema_version != 1.0 across signatures/, allowlist/, tombstones/
seed_canonical_legacy
seed_obj legacy "signatures/0000000000000000000000000000000000000000000000000000000000000000.json" \
  '{"schema_version":"1.0","comment_id":5550001,"comment_body":null,"comment_body_sha256":null,"actor":{"login":"a","id":99188277,"type":"User"},"pr_of_record":{"number":1,"repo":"jikig-ai/soleur"},"cla_doc":{"path":"x","git_sha":"abcdef1","content_sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},"signed_at":"2026-12-04T00:00:00Z","capture_method":"live-degraded","workflow_run_id":1}'
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE15a: content-addressed SHA mismatch fails closed"
assert_has "$ERR" "reason=content-sha-mismatch" "CE15a: reports content-sha-mismatch"

seed_canonical_legacy
seed_obj legacy "allowlist/dependabot-bot/2026-q4.json" \
  '{"schema_version":"2.0","principal":"dependabot[bot]","principal_safe":"dependabot-bot","db_id":49699333,"quarter":"2026-q4","first_seen_at":"2026-10-01T00:00:00Z","first_pr":1010,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE15b: allowlist schema_version != 1.0 fails closed"
assert_eq "0" "$(count_s3_puts)" "CE15b: 0 PUTs on allowlist schema mismatch"

seed_canonical_legacy
seed_obj legacy "tombstones/1111111111111111111111111111111111111111111111111111111111111111.deleted.json" \
  '{"schema_version":"2.0","deleted_at":"2026-06-01T00:00:00Z","admin_actor":"ops","gdpr_request_ref":"DSAR-1","prior_object_sha":"1111111111111111111111111111111111111111111111111111111111111111","override_reason":"x"}'
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE15c: tombstone schema_version != 1.0 fails closed"
assert_eq "0" "$(count_s3_puts)" "CE15c: 0 PUTs on tombstone schema mismatch"

# CE16: comment_body_sha256 mismatch fails closed
seed_canonical_legacy
bad_csha_sig="$(/usr/bin/jq -nc \
  '{schema_version:"1.0",comment_id:5550001,comment_body:"I have read the CLA Document and I hereby sign the CLA",comment_body_sha256:"0000000000000000000000000000000000000000000000000000000000000000",actor:{login:"a",id:99188277,type:"User"},pr_of_record:{number:1,repo:"jikig-ai/soleur"},cla_doc:{path:"x",git_sha:"abcdef1",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-04T00:00:00Z",capture_method:"live",workflow_run_id:1}')"
seed_sig_json legacy "$bad_csha_sig" >/dev/null
SUT_ARGS=(classify-signers --staged --cla-json "$CLA_DIR/cla.json")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE16: comment_body_sha256 mismatch fails closed"
assert_has "$ERR" "reason=comment-sha-mismatch" "CE16: reports comment-sha-mismatch"

# CE17: Orphan .tsr without .jsonl fails closed (EC2)
seed_canonical_legacy
rm -f "$R2_STORE/legacy/soleur-cla-evidence/timestamps/2026-05/manifest.jsonl"
SUT_ARGS=(inventory --side legacy --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE17: orphan .tsr without matching .jsonl fails closed"
assert_has "$ERR" "reason=orphan-tsr" "CE17: reports reason=orphan-tsr"

# CE18: Tampered .tsr fails real offline openssl ts -verify against bundled freetsa/{cacert.pem,tsa.crt}
seed_canonical_legacy
python3 -c '
import pathlib, sys
p = pathlib.Path(sys.argv[1])
b = bytearray(p.read_bytes())
for i in range(len(b) - 16, len(b) - 8):
    b[i] ^= 0xFF
p.write_bytes(bytes(b))
' "$R2_STORE/legacy/soleur-cla-evidence/timestamps/2026-05/manifest.tsr"
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE18: tampered .tsr fails real offline FreeTSA verify"
assert_has "$ERR" "reason=tsr-verify-failed" "CE18: reports reason=tsr-verify-failed"
assert_eq "0" "$(count_s3_puts)" "CE18: 0 PUTs issued on tampered .tsr"

# ==================================================================================================
echo "--- CE19-CE25: Copy, --delta, dual-side verify, boundary-check (+ --live), delete-destination ---"
# ==================================================================================================

# CE19: Initial copy succeeds (excluding bootstrap-probe), dual-side verify --strict-equal passes
seed_canonical_legacy
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE19a: initial copy exits 0"
assert_has "$OUT" "copied mode=initial count=8 copied_count=8 skipped_count=0 probe_count=1" "CE19a: copied 8 canonical keys, excluded 1 probe"
assert_zero_canary_leaks "$OUT$ERR" "CE19a"
assert_eq "ok n>0" "$(argv_contract)" "CE19a: curl argv contract (list/GET/PUT)"
RECEIPT_MANIFEST="$(grep -oE 'manifest=[0-9a-f]{64}' <<<"$OUT" | tail -n 1 | cut -d= -f2 || true)"
assert_ne "" "$RECEIPT_MANIFEST" "CE19a: captured 64-hex receipt manifest"
if [[ ! -f "$R2_STORE/soleur/soleur-cla-evidence/bootstrap-probe/20260518T120000Z.json" ]]; then
  pass
else
  fail "CE19a: bootstrap-probe must NOT be copied to Soleur"
fi

# Verify --strict-equal
SUT_ARGS=(verify --receipt-manifest "$RECEIPT_MANIFEST" --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE19b: verify --strict-equal exits 0"
assert_has "$OUT" "verified mode=strict-equal count=8 extra_count=0 probe_count=1 manifest=$RECEIPT_MANIFEST" "CE19b: manifest matches"
assert_zero_canary_leaks "$OUT$ERR" "CE19b"
assert_has "$OUT" "signer_check=on" "CE19b: verified line reports signer_check=on when the ledger was checked"

# CE19c (DIG-3): verify without a ledger says so instead of looking identical to a signer-checked verify
SUT_ARGS=(verify --receipt-manifest "$RECEIPT_MANIFEST")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE19c: verify without ledger exits 0"
assert_has "$OUT" "verified mode=strict-equal count=8" "CE19c: emits verified line"
assert_has "$OUT" "signer_check=skipped" "CE19c: verified line reports signer_check=skipped"
assert_lack "$OUT" "signer_check=on" "CE19c: never claims signer_check=on without a ledger"

# CE20: 1-byte tamper on Soleur fails verify
# TDF4-2: same if/else setup guard as CE20d/CE20f, so a failed setup copy never fabricates a 1-byte object
if cp "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json" "$SUITE_ROOT/bak_allowlist.json" 2>/dev/null; then
  printf ' ' >> "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json"
  SUT_ARGS=(verify --cla-json "$CLA_DIR/cla.json")
  run_sut \
    P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
    P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
  assert_eq 1 "$RRC" "CE20: 1-byte tamper on Soleur fails verify"
  assert_has "$ERR" "reason=differ" "CE20: reports reason=differ"
  cp "$SUITE_ROOT/bak_allowlist.json" "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json" 2>/dev/null || fail "CE20: teardown - could not restore the Soleur allowlist object"
else
  fail "CE20: setup - Soleur allowlist object missing before the row (upstream copy failed)"
fi

# CE20b (TD-2): legacy object carries a MULTIPART ETag, so the md5-vs-ETag check cannot fire; a same-size
# 1-byte flip on Soleur must still be caught by the SHA-256 compare alone.
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["legacy_multipart_etags"] = {"allowlist/dependabot-bot/2026-q4.json": "0123456789abcdef0123456789abcdef-2"}
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(verify --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE20b: control - multipart legacy ETag with identical bytes verifies"
python3 -c '
import pathlib, sys
p = pathlib.Path(sys.argv[1])
b = p.read_bytes()
i = b.index(b"2026-q4")
p.write_bytes(b[:i] + b"2026-q5" + b[i + 7:])
' "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json"
tamper_sz="$(stat -c '%s' "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json")"
orig_sz="$(stat -c '%s' "$SUITE_ROOT/bak_allowlist.json")"
assert_eq "$orig_sz" "$tamper_sz" "CE20b: tamper is same-size (size compare cannot catch it)"
SUT_ARGS=(verify --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE20b: same-size tamper behind a multipart legacy ETag fails verify (SHA-256 compare)"
assert_has "$ERR" "reason=differ" "CE20b: reports reason=differ"
cp "$SUITE_ROOT/bak_allowlist.json" "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json"
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d.pop("legacy_multipart_etags", None)
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"

# CE20c (TD-1): strict-equal verify refuses a Soleur-only EXTRA canonical key
seed_obj soleur "allowlist/extra-bot/2026-q4.json" \
  '{"schema_version":"1.0","principal":"extra[bot]","principal_safe":"extra-bot","db_id":4242,"quarter":"2026-q4","first_seen_at":"2026-12-16T01:00:00Z","first_pr":4242,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(verify --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE20c: strict-equal verify fails on a Soleur-only extra key"
assert_has "$ERR" "reason=key-set-differ" "CE20c: reports reason=key-set-differ"
assert_lack "$OUT" "verified" "CE20c: never prints verified with an extra Soleur key"
rm -f "$R2_STORE/soleur/soleur-cla-evidence/allowlist/extra-bot/2026-q4.json"

# CE20d (TD-1): strict-equal verify refuses when a Soleur object is MISSING
# TDF-3: a failed setup copy fails this row instead of aborting the suite under set -e
if cp "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json" "$SUITE_ROOT/bak_allowlist.json" 2>/dev/null; then
  rm -f "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json"
  SUT_ARGS=(verify --cla-json "$CLA_DIR/cla.json")
  run_sut \
    P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
    P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
  assert_eq 1 "$RRC" "CE20d: strict-equal verify fails when a Soleur object is missing"
  assert_has "$ERR" "reason=key-set-differ" "CE20d: missing Soleur object reports reason=key-set-differ"
  cp "$SUITE_ROOT/bak_allowlist.json" "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json" 2>/dev/null || fail "CE20d: teardown - could not restore the Soleur allowlist object"
else
  fail "CE20d: setup - Soleur allowlist object missing before the row (upstream copy failed)"
fi

# CE20e (TDF-1): a Soleur-only EXTRA key that sorts AFTER every legacy key. Every legacy index still
# matches, so only the count check can catch it (CE20c's extra key is mid-list and trips both checks).
seed_obj soleur "tombstones/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff.deleted.json" \
  '{"schema_version":"1.0","deleted_at":"2026-12-16T01:00:00Z","admin_actor":"ops@soleur.ai","gdpr_request_ref":"DSAR-2026-999","prior_object_sha":"ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff","override_reason":"synthetic last-sorting extra"}'
SUT_ARGS=(verify --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE20e: strict-equal verify fails on a Soleur-only extra key that sorts last"
assert_has "$ERR" "reason=key-set-differ" "CE20e: last-sorting extra key reports reason=key-set-differ"
assert_lack "$OUT" "verified" "CE20e: never prints verified (extra_count=0) with a last-sorting extra key"
rm -f "$R2_STORE/soleur/soleur-cla-evidence/tombstones/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff.deleted.json"

# CE20f (TDF-1): same-count SWAP (Soleur misses one legacy key and holds a different extra one). The counts
# match, so only the per-index check refuses with rc=1; without it the per-key GET dies rc=2 instead.
if cp "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json" "$SUITE_ROOT/bak_allowlist.json" 2>/dev/null; then
  rm -f "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json"
  seed_obj soleur "allowlist/extra-bot/2026-q4.json" \
    '{"schema_version":"1.0","principal":"extra[bot]","principal_safe":"extra-bot","db_id":4242,"quarter":"2026-q4","first_seen_at":"2026-12-16T01:00:00Z","first_pr":4242,"allowlist_source":"cla.yml#with.allowlist"}'
  SUT_ARGS=(verify --cla-json "$CLA_DIR/cla.json")
  run_sut \
    P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
    P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
  assert_eq 1 "$RRC" "CE20f: strict-equal verify fails on a same-count key swap"
  assert_has "$ERR" "reason=key-set-differ" "CE20f: same-count swap reports reason=key-set-differ"
  assert_lack "$OUT" "verified" "CE20f: never prints verified on a same-count key swap"
  rm -f "$R2_STORE/soleur/soleur-cla-evidence/allowlist/extra-bot/2026-q4.json"
  cp "$SUITE_ROOT/bak_allowlist.json" "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json" 2>/dev/null || fail "CE20f: teardown - could not restore the Soleur allowlist object"
else
  fail "CE20f: setup - Soleur allowlist object missing before the row (upstream copy failed)"
fi

# CE21: copy --delta with active WORM lock on Soleur (skips existing identical keys; enforces L6-4c on new delta key!)
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["soleur_worm_mode"] = "409"
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"

# 21a: Guard 1 mutation 3 — add a non-signer delta key on legacy -> copy --delta MUST abort with 0 PUTs!
rm -f "$R2_STORE/requests.jsonl"
ns_delta="$(/usr/bin/jq -nc \
  '{schema_version:"1.0",comment_id:888999,comment_body:"just commenting",comment_body_sha256:"'"$(printf '%s' 'just commenting' | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"'",actor:{login:"stranger",id:777888,type:"User"},pr_of_record:{number:2099,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-16T01:00:00Z",capture_method:"live",workflow_run_id:2099}')"
ns_delta_key="$(seed_sig_json legacy "$ns_delta")"
SUT_ARGS=(copy --delta --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE21a: copy --delta aborts on non-signer delta key"
assert_eq "0" "$(count_s3_puts)" "CE21a: 0 delta PUTs issued when non-signer delta detected"
rm -f "$R2_STORE/legacy/soleur-cla-evidence/$ns_delta_key"

# 21b: Valid delta allowlist key -> skips 8 existing WORM-locked keys, PUTs only 1 new key
rm -f "$R2_STORE/requests.jsonl"
seed_obj legacy "allowlist/renovate-bot/2026-q4.json" \
  '{"schema_version":"1.0","principal":"renovate[bot]","principal_safe":"renovate-bot","db_id":29139614,"quarter":"2026-q4","first_seen_at":"2026-12-16T01:00:00Z","first_pr":14200,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(copy --delta --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE21b: copy --delta succeeds under active WORM lock"
assert_has "$OUT" "copied mode=delta count=9 copied_count=1 skipped_count=8" "CE21b: skips 8 locked keys and copies 1 delta key"
assert_eq "1" "$(count_s3_puts)" "CE21b: issued exactly 1 PUT"
DELTA_MANIFEST="$(grep -oE 'manifest=[0-9a-f]{64}' <<<"$OUT" | tail -n 1 | cut -d= -f2 || true)"

# CE22: boundary-check (staged + --live) ignoring provenance.{jsonl,tsr} on soleur, detecting extra post-cutover key
# First seed provenance files on Soleur — boundary-check must STILL report before-boundary!
seed_obj soleur "timestamps/migration-13199-p6/provenance.jsonl" '{"index":1}' "application/x-ndjson"
seed_obj soleur "timestamps/migration-13199-p6/provenance.tsr" 'dummy-tsr' "application/timestamp-reply"

SUT_ARGS=(boundary-check --side soleur --staged --receipt-manifest "$DELTA_MANIFEST")
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 0 "$RRC" "CE22a: boundary-check --staged ignores Soleur provenance.{jsonl,tsr}"
assert_has "$OUT" "before-boundary side=soleur" "CE22a: reports before-boundary"

# Live mode: matching endpoint + bucket -> before-boundary
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence"
assert_eq 0 "$RRC" "CE22b: boundary-check --live exits 0 on Soleur"
assert_has "$OUT" "before-boundary side=soleur endpoint_ok=true bucket_ok=true" "CE22b: emits endpoint_ok=true bucket_ok=true"

# Live mode: wrong endpoint -> hard fail rc=2
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$LEGACY_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence"
assert_eq 2 "$RRC" "CE22c: boundary-check --live hard-fails on wrong endpoint"
assert_has "$ERR" "reason=endpoint-mismatch" "CE22c: reports endpoint-mismatch"

# Live mode: wrong bucket -> hard fail rc=2
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="wrong-bucket"
assert_eq 2 "$RRC" "CE22d: boundary-check --live hard-fails on wrong bucket"
assert_has "$ERR" "reason=bucket-mismatch" "CE22d: reports bucket-mismatch"

# CE23: Post-cutover live write on Soleur -> boundary-check emits after-boundary AND verify --frozen-subset passes!
seed_obj soleur "allowlist/postcutover-bot/2026-q4.json" \
  '{"schema_version":"1.0","principal":"postcutover[bot]","principal_safe":"postcutover-bot","db_id":12345,"quarter":"2026-q4","first_seen_at":"2026-12-16T16:00:00Z","first_pr":14284,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence"
assert_eq 1 "$RRC" "CE23a: boundary-check --live detects post-cutover key as after-boundary"
assert_has "$OUT" "after-boundary side=soleur endpoint_ok=true bucket_ok=true" "CE23a: emits after-boundary with endpoint_ok=true"

SUT_ARGS=(verify --frozen-subset --receipt-manifest "$DELTA_MANIFEST" --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE23b: verify --frozen-subset passes when Soleur has post-cutover keys"
assert_has "$OUT" "verified mode=frozen-subset count=9 extra_count=1" "CE23b: reports extra_count=1"

# CE24: delete-destination refuses unexpected Soleur-only key with 0 DELETEs, and refuses WORM-locked deletes (EC3)
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(delete-destination)
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 2 "$RRC" "CE24a: delete-destination refuses unexpected Soleur-only key in Pass 1"
assert_has "$ERR" "reason=legacy-missing" "CE24a: reports legacy-missing"
assert_eq "0" "$(count_s3_deletes)" "CE24a: 0 DELETEs issued when Pass 1 aborts"
assert_zero_canary_leaks "$OUT$ERR" "CE24a"

# Remove extra post-cutover key, keep WORM=409 -> delete-destination must refuse WORM delete (EC3)
rm -f "$R2_STORE/soleur/soleur-cla-evidence/allowlist/postcutover-bot/2026-q4.json"
SUT_ARGS=(delete-destination)
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE24b: delete-destination refuses WORM-locked 409 delete"
assert_has "$ERR" "reason=worm-locked" "CE24b: reports reason=worm-locked"

# CE25: Disable WORM -> two-pass delete-destination exempts provenance.{jsonl,tsr}, deletes all 11 keys, ends listing-empty
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["soleur_worm_mode"] = "off"
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(delete-destination)
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE25: two-pass delete-destination succeeds when unlocked (exempting provenance pair)"
assert_has "$OUT" "deleted count=11" "CE25: deleted 9 canonical + 2 provenance keys"
assert_has "$OUT" "listing-empty side=soleur" "CE25: ends listing-empty side=soleur"
assert_zero_canary_leaks "$OUT$ERR" "CE25"
assert_eq "ok n>0" "$(argv_contract)" "CE25: curl argv contract (list/GET/HEAD/DELETE)"

# ==================================================================================================
echo "--- CE26-CE28: L6-2 Step 3 provenance-seal (real openssl ts, pre-PUT out-dir, retry, --resume-from) ---"
# ==================================================================================================

seed_canonical_legacy
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE26-setup: copy succeeded"
# Add a post-cutover key on Soleur to prove provenance-seal uses --frozen-subset and ignores it!
seed_obj soleur "allowlist/postcutover-bot/2026-q4.json" \
  '{"schema_version":"1.0","principal":"postcutover[bot]","principal_safe":"postcutover-bot","db_id":12345,"quarter":"2026-q4","first_seen_at":"2026-12-16T16:00:00Z","first_pr":14284,"allowlist_source":"cla.yml#with.allowlist"}'

# CE26: Tampered FreeTSA reply fails closed with 0 PUTs
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["tamper_freetsa_tsr"] = True
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
rm -f "$R2_STORE/requests.jsonl"
PROV_OUT_BAD="$OUT_DIR/bad"
mkdir -p "$PROV_OUT_BAD"
SUT_ARGS=(provenance-seal
  --pre-migration-manifest "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  --pre-migration-r2-key "timestamps/2026-12/manifest-12345-1.jsonl"
  --pre-migration-git-sha "deadbeef1234567"
  --out-dir "$PROV_OUT_BAD"
  --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO" \
  R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt"
assert_eq 1 "$RRC" "CE26: tampered FreeTSA .tsr fails provenance-seal"
assert_has "$ERR" "reason=tsr-verify-failed" "CE26: reports reason=tsr-verify-failed"
assert_eq "0" "$(count_s3_puts)" "CE26: 0 PUTs on tampered FreeTSA .tsr"

# CE27: Real provenance-seal with transient 503 retry + pre-PUT out-dir write + zero PII in provenance.jsonl
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["tamper_freetsa_tsr"] = False
d["soleur_worm_mode"] = "409"
d["put_status_seq"] = {"timestamps/migration-13199-p6/provenance.tsr": [503, 200]}
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
PROV_OUT="$OUT_DIR/good"
mkdir -p "$PROV_OUT"
SUT_ARGS=(provenance-seal
  --pre-migration-manifest "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  --pre-migration-r2-key "timestamps/2026-12/manifest-12345-1.jsonl"
  --pre-migration-git-sha "deadbeef1234567"
  --out-dir "$PROV_OUT"
  --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO" \
  R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt"
assert_eq 0 "$RRC" "CE27a: provenance-seal succeeds with 503 retry and real openssl ts"
assert_has "$OUT" "provenance-sealed count=8" "CE27a: sealed exact 8 frozen legacy objects (ignored post-cutover Soleur key)"
assert_has "$OUT" "tsr_verified=ok" "CE27a: tsr_verified=ok"
assert_zero_canary_leaks "$OUT$ERR" "CE27a-stdio"
assert_eq "ok n>0" "$(argv_contract)" "CE27a: curl argv contract (S3 + FreeTSA POST)"
prov_text="$(cat "$PROV_OUT/provenance.jsonl")"
assert_zero_canary_leaks "$prov_text" "CE27a-provenance-jsonl"
prov_lines="$(wc -l < "$PROV_OUT/provenance.jsonl" | tr -d ' ')"
assert_eq "8" "$prov_lines" "CE27a: provenance.jsonl has 8 lines"
# Verify offline openssl ts -verify on the out-dir pair directly
vout="$(/usr/bin/openssl ts -verify -in "$PROV_OUT/provenance.tsr" -data "$PROV_OUT/provenance.jsonl" \
  -CAfile "$TSA_DIR/cacert.pem" -untrusted "$TSA_DIR/tsa.crt" 2>&1 || true)"
assert_has "$vout" "Verification: OK" "CE27a: out-dir provenance.{jsonl,tsr} passes openssl ts -verify"

# CE28: --resume-from against WORM-locked already-uploaded pair succeeds on SHA equality, fails on mismatch
SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt"
assert_eq 0 "$RRC" "CE28a: --resume-from accepts WORM 409 when remote SHA equals local out-dir"
assert_has "$OUT" "provenance-sealed" "CE28a: emits provenance-sealed"

# Corrupt remote provenance.jsonl while WORM=409 -> --resume-from MUST fail closed!
printf '{"corrupted":true}\n' > "$R2_STORE/soleur/soleur-cla-evidence/timestamps/migration-13199-p6/provenance.jsonl"
SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt"
assert_eq 1 "$RRC" "CE28b: --resume-from fails closed when WORM-locked remote SHA differs"
assert_has "$ERR" "reason=provenance-worm-mismatch" "CE28b: reports provenance-worm-mismatch"

# ==================================================================================================
echo "--- CE29-CE36: 5-target probe-scope, probe-worm, probe-legacy, 3-key overwrite-doppler ---"
# ==================================================================================================

# CE29: 5-target probe-scope (mixed 401/403 permitted, own 200 control)
reset_r2
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["deny_codes"] = {"legacy:soleur-cla-evidence": 401, "soleur:soleur-workspaces-luks-header-web": 401}
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-scope --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 0 "$RRC" "CE29a: 5-target probe-scope passes with mixed 401/403 and own 200"
assert_has "$OUT" "scope-ok key_prefix=${KID_SOL:0:8}" "CE29a: emits scope-ok"

# CE30: Guard 2 mutation 3 — 5th target (soleur-luks-web) returning 200 fails probe-scope!
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["allow"]["f1701111"].append("soleur:soleur-workspaces-luks-header-web")
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-scope --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 1 "$RRC" "CE30: probe-scope fails if 5th target soleur-luks-web returns 200"
assert_has "$OUT" "UNEXPECTED-OPEN target=soleur-luks-web code=200" "CE30: names target=soleur-luks-web"

# CE31: probe-worm auto-selects first canonical key internally (rejects --key flag), passes on 409/403 ObjectLockedByBucketPolicy, fails on 412/200
seed_canonical_legacy
SUT_ARGS=(copy --cla-json "$CLA_DIR/cla.json")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"

# Reject unknown --key flag
SUT_ARGS=(probe-worm --staged --key "allowlist/dependabot-bot/2026-q4.json")
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE31a: probe-worm rejects --key CLI flag"

# 409 ObjectLockedByBucketPolicy -> worm=ok
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["soleur_worm_mode"] = "409"
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-worm --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 0 "$RRC" "CE31b: probe-worm passes on 409 ObjectLockedByBucketPolicy"
assert_has "$OUT" "worm=ok" "CE31b: emits worm=ok"
assert_has "$OUT" "code=409" "CE31b: emits code=409"

# 403 ObjectLockedByBucketPolicy -> worm=ok
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["soleur_worm_mode"] = "403"
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-worm --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 0 "$RRC" "CE31c: probe-worm passes on 403 ObjectLockedByBucketPolicy"
assert_has "$OUT" "worm=ok" "CE31c: emits worm=ok"

# 412 PreconditionFailed -> fails (worm-not-enforced)
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["soleur_worm_mode"] = "412"
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-worm --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 1 "$RRC" "CE31d: probe-worm fails on 412 (unlocked bucket)"
assert_has "$ERR" "reason=worm-not-enforced" "CE31d: reports reason=worm-not-enforced"

# 200 overwrite -> fails (worm-overwritten)
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["soleur_worm_mode"] = "overwrite"
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-worm --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 1 "$RRC" "CE31e: probe-worm fails on 200 overwrite"
assert_has "$ERR" "reason=worm-overwritten" "CE31e: reports reason=worm-overwritten"

# CE32: probe-legacy (--expect open & --expect refused)
reset_r2
SUT_ARGS=(probe-legacy --expect open)
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_LEG_OLD" R2_CLA_EVIDENCE_SECRET="$SEC_LEG_OLD"
assert_eq 0 "$RRC" "CE32a: probe-legacy --expect open succeeds when active"
assert_has "$OUT" "open key_prefix=${KID_LEG_OLD:0:8}" "CE32a: emits open"

python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["revoked"] = ["f1703333"]
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-legacy --expect refused)
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_LEG_OLD" R2_CLA_EVIDENCE_SECRET="$SEC_LEG_OLD"
assert_eq 0 "$RRC" "CE32b: probe-legacy --expect refused succeeds after revocation"
assert_has "$OUT" "refused key_prefix=${KID_LEG_OLD:0:8} code=403" "CE32b: emits refused code=403"

# CE33: 3-key secret-first overwrite-doppler (SECRET -> ACCESS_KEY_ID -> ENDPOINT) + #14209-proof activity check
reset_doppler
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 0 "$RRC" "CE33a: overwrite-doppler exits 0"
assert_has "$OUT" "overwritten config=prd_cla source=soleur key_prefix=${KID_SOL:0:8} activity_at=" "CE33a: emits overwritten with activity_at"
order_ok="$(python3 -c '
import json, pathlib, sys
st = json.loads(pathlib.Path(sys.argv[1]).read_text())
sets = [c[2] for c in st["calls"] if len(c) >= 3 and c[0] == "secrets" and c[1] == "set"]
want = ["R2_CLA_EVIDENCE_SECRET", "R2_CLA_EVIDENCE_ACCESS_KEY_ID", "R2_CLA_EVIDENCE_ENDPOINT"]
ep = st["secrets"]["soleur/prd_cla/R2_CLA_EVIDENCE_ENDPOINT"]
print("yes" if (sets == want and ep == sys.argv[2]) else f"no:{sets}:{ep}")
' "$DOP_STORE/state.json" "$SOLEUR_ENDPOINT")"
assert_eq "yes" "$order_ok" "CE33a: 3-key secret-first order and Soleur endpoint verified"
assert_zero_canary_leaks "$OUT$ERR" "CE33a"

# CE33b: Idempotent retry -> activity=unchanged
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 0 "$RRC" "CE33b: idempotent overwrite-doppler exits 0"
assert_has "$OUT" "activity=unchanged" "CE33b: emits activity=unchanged"

# CE33c-e (CQA-1): a FAILED activity lookup is never read as "no prior event"
count_doppler_sets() {
  python3 -c '
import json, pathlib, sys
st = json.loads(pathlib.Path(sys.argv[1]).read_text())
print(sum(1 for c in st["calls"] if len(c) >= 2 and c[0] == "secrets" and c[1] == "set"))
' "$DOP_STORE/state.json"
}
set_activity_fail() {
  python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["activity_fail_mode"] = sys.argv[2]
d["activity_fail_skip"] = int(sys.argv[3])
d["activity_fail_remaining"] = 1
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json" "$1" "$2"
}
for af_mode in exit garbage; do
  reset_doppler
  set_activity_fail "$af_mode" 0
  SUT_ARGS=(overwrite-doppler)
  run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
  assert_eq 2 "$RRC" "CE33c: pre-write activity lookup failure ($af_mode) aborts"
  assert_has "$ERR" "reason=activity-lookup-failed config=prd_cla" "CE33c: reports activity-lookup-failed ($af_mode)"
  assert_eq "0" "$(count_doppler_sets)" "CE33c: zero Doppler writes when the pre-write lookup fails ($af_mode)"
  assert_lack "$OUT" "overwritten" "CE33c: never prints overwritten ($af_mode)"
  assert_lack "$ERR" "keys_written=" "CE33c: pre-write failure never claims keys were written ($af_mode)"
  assert_zero_canary_leaks "$OUT$ERR" "CE33c-$af_mode"
done

# Post-write lookup failure (pre-write succeeds) also fails closed instead of certifying a stale activity_at
reset_doppler
set_activity_fail exit 1
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d: post-write activity lookup failure aborts"
assert_has "$ERR" "error reason=activity-lookup-failed-after-write config=prd_cla keys_written=3 readback=ok" \
  "CE33d: post-write lookup failure says all three keys WERE written and read back"
assert_eq "3" "$(count_doppler_sets)" "CE33d: the three Doppler writes did happen before the lookup failed"
assert_lack "$OUT" "activity_at=" "CE33d: no activity_at certified when the post lookup fails"
assert_lack "$ERR" "SOLEUR_OUTPUT_REFUSED" "CE33d: after-write tokens pass the closed-grammar allowlist"

seed_prd_cla() {
  python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
for k, v in zip(["R2_CLA_EVIDENCE_ACCESS_KEY_ID", "R2_CLA_EVIDENCE_SECRET", "R2_CLA_EVIDENCE_ENDPOINT"], sys.argv[2:5]):
    d["secrets"]["soleur/prd_cla/" + k] = v
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json" "$1" "$2" "$3"
}

# CE33d-ep (TDF4-3): endpoint already on Soleur, so only 2 keys are written. Pins the keys_written arithmetic
# (a constant 3, or a dropped w_ep accumulator, reds this row; CE33d alone only sees the all-changed point).
reset_doppler
seed_prd_cla "$KID_LEG_OLD" "$SEC_LEG_OLD" "$SOLEUR_ENDPOINT"
set_activity_fail exit 1
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d-ep: post-write activity lookup failure aborts (endpoint unchanged)"
assert_has "$ERR" "error reason=activity-lookup-failed-after-write config=prd_cla keys_written=2 readback=ok" \
  "CE33d-ep: reports keys_written=2 when the endpoint was already on Soleur"
assert_eq "2" "$(count_doppler_sets)" "CE33d-ep: exactly the two changed keys were written"
assert_lack "$ERR" "SOLEUR_OUTPUT_REFUSED" "CE33d-ep: keys_written=2 passes the closed-grammar allowlist"

# CE33d-only-ep (TDF5-1): keys already Soleur, only the endpoint is stale (the resume path after a partial
# write). Exactly one key is written, so the post-write failure must report keys_written=1, not the pre-write reason.
reset_doppler
seed_prd_cla "$KID_SOL" "$SEC_SOL" "$LEGACY_ENDPOINT"
set_activity_fail exit 1
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d-only-ep: post-write activity lookup failure aborts (endpoint-only write)"
assert_has "$ERR" "error reason=activity-lookup-failed-after-write config=prd_cla keys_written=1 readback=ok" \
  "CE33d-only-ep: reports keys_written=1 after an endpoint-only write"
assert_eq "1" "$(count_doppler_sets)" "CE33d-only-ep: exactly the endpoint key was written"

# CE33d-none (FR2-CQA-4 / FR2-PR2): all three keys already hold the staged values, so nothing is written. A
# failed lookup after the readback must report the pre-write reason, never "after-write keys_written=0".
reset_doppler
seed_prd_cla "$KID_SOL" "$SEC_SOL" "$SOLEUR_ENDPOINT"
set_activity_fail exit 1
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d-none: no-change post lookup failure aborts"
assert_has "$ERR" "error reason=activity-lookup-failed config=prd_cla" "CE33d-none: reports the pre-write reason"
assert_lack "$ERR" "after-write" "CE33d-none: never claims an after-write failure when nothing was written"
assert_lack "$ERR" "keys_written=" "CE33d-none: never prints keys_written when nothing was written"
assert_eq "0" "$(count_doppler_sets)" "CE33d-none: zero Doppler writes on the no-change path"
assert_lack "$OUT" "overwritten" "CE33d-none: never prints overwritten"
assert_zero_canary_leaks "$OUT$ERR" "CE33d-none"

# CE34: Partial write sentinels (after SECRET, and after SECRET+ACCESS_KEY_ID)
reset_doppler
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["fail_on"] = "prd_cla:R2_CLA_EVIDENCE_ACCESS_KEY_ID"
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json"
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE34a: partial fail on ACCESS_KEY_ID exits 2"
assert_has "$ERR" "written=R2_CLA_EVIDENCE_SECRET" "CE34a: emits written=R2_CLA_EVIDENCE_SECRET"
assert_zero_canary_leaks "$OUT$ERR" "CE34a"

reset_doppler
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["fail_on"] = "prd_cla:R2_CLA_EVIDENCE_ENDPOINT"
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json"
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE34b: partial fail on ENDPOINT exits 2"
assert_has "$ERR" "written=R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ACCESS_KEY_ID" "CE34b: emits 2-key written= sentinel"

# CE35: Cross-config prefix collision (prd_cla_staging must NOT satisfy prd_cla activity check!)
reset_doppler
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["emit_activity_config"] = "prd_cla_staging"
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json"
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE35: rejects cross-config prefix collision (prd_cla_staging)"
assert_has "$ERR" "reason=activity-missing" "CE35: reports reason=activity-missing"
assert_zero_canary_leaks "$OUT$ERR" "CE35"

# CE36: overwrite-doppler --source legacy reads ONLY P6_CLA_LEGACY_RESTORE_* (refuses P6_CLA_LEGACY_READ_*)
reset_doppler
SUT_ARGS=(overwrite-doppler --source legacy)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 2 "$RRC" "CE36a: --source legacy refuses when only P6_CLA_LEGACY_READ_* is set"
assert_has "$ERR" "reason=missing-creds" "CE36a: reports reason=missing-creds"

reset_doppler
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["secrets"]["soleur/prd_cla/R2_CLA_EVIDENCE_ENDPOINT"] = sys.argv[2]
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json" "$SOLEUR_ENDPOINT"
SUT_ARGS=(overwrite-doppler --source legacy)
run_sut \
  P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID="$KID_LEG_RESTORE" \
  P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY="$SEC_LEG_RESTORE"
assert_eq 0 "$RRC" "CE36b: --source legacy succeeds with P6_CLA_LEGACY_RESTORE_*"
assert_has "$OUT" "overwritten config=prd_cla source=legacy key_prefix=${KID_LEG_RESTORE:0:8}" "CE36b: writes restore prefix"
assert_zero_canary_leaks "$OUT$ERR" "CE36b"
restored_ep="$(python3 -c 'import json, pathlib, sys; print(json.loads(pathlib.Path(sys.argv[1]).read_text())["secrets"]["soleur/prd_cla/R2_CLA_EVIDENCE_ENDPOINT"])' "$DOP_STORE/state.json")"
assert_eq "$LEGACY_ENDPOINT" "$restored_ep" "CE36b: restored R2_CLA_EVIDENCE_ENDPOINT to legacy host"

# ==================================================================================================
echo "--- CE37: Runbook ## P6: subcommand parity (scoped to # --- Dispatch case block) ---"
# ==================================================================================================

if grep -q '^## P6:' "$RUNBOOK"; then
  pass
else
  fail "CE37: ## P6: section missing from runbook"
fi
dispatch_block="$(awk '/^# --- Dispatch/{p=1} p{print} p && /^esac$/{exit}' "$SUT")"
p6_cmds="$(awk '/^## P6:/{p=1} p && /^## (P7:|Related)/{p=0} p' "$RUNBOOK" \
  | grep -oE 'r2-cla-evidence-move\.sh [a-z-]+' | awk '{print $2}' | sort -u || true)"
missing_cmds=""
for cmd in $p6_cmds; do
  if ! grep -Eq "^[[:space:]]+${cmd}\)" <<<"$dispatch_block"; then
    missing_cmds="${missing_cmds} ${cmd}"
  fi
done
assert_eq "" "$missing_cmds" "CE37: every P6 runbook subcommand exists in scripts/r2-cla-evidence-move.sh dispatch table"
for cmd in key-prefixes inventory classify-signers copy verify provenance-seal boundary-check probe-legacy probe-scope probe-worm overwrite-doppler delete-destination; do
  if grep -Fxq "$cmd" <<<"$p6_cmds" && grep -Eq "^[[:space:]]+${cmd}\)" <<<"$dispatch_block"; then
    pass
  else
    fail "CE37: mode $cmd missing from ## P6: runbook or dispatch table"
  fi
done

# TDF-2 positive control: drive ONE refused argv into the fake in an isolated store and prove refuse()
# exits 64 AND writes curl-refused.log, so the empty-log assertion below is not vacuous.
REFUSE_CTL="$SUITE_ROOT/refuse-control"
assert_fixture_dir "$REFUSE_CTL"
mkdir -p "$REFUSE_CTL"
cp "$R2_STORE/policy.json" "$REFUSE_CTL/policy.json"
ctl_rc=0
/usr/bin/env -i PATH="/usr/bin:/bin" FAKE_R2_STORE="$REFUSE_CTL" "$TOOLDIR/curl" --disable --noproxy localhost \
  >/dev/null 2>&1 || ctl_rc=$?
assert_eq 64 "$ctl_rc" "TDF-2: fake curl exits 64 on an unmodeled --noproxy value"
ctl_log="$(cat "$REFUSE_CTL/curl-refused.log" 2>/dev/null || true)"
assert_eq "--noproxy value 'localhost' != '*'" "$ctl_log" "TDF-2: fake curl refuse() writes the exact refusal line to curl-refused.log"

# TDF-3: the fake refuses --path-as-is next to --aws-sigv4, as real curl >= 8.x does (exit 43). Drives the
# exact pre-fix argv shape into an isolated store so the guard is shown live, not just present.
SIGV4_CTL="$SUITE_ROOT/sigv4-path-as-is-control"
assert_fixture_dir "$SIGV4_CTL"
mkdir -p "$SIGV4_CTL"
cp "$R2_STORE/policy.json" "$SIGV4_CTL/policy.json"
sig_rc=0
/usr/bin/env -i PATH="/usr/bin:/bin" FAKE_R2_STORE="$SIGV4_CTL" "$TOOLDIR/curl" --disable --globoff --path-as-is \
  --aws-sigv4 'aws:amz:auto:s3' >/dev/null 2>&1 || sig_rc=$?
assert_eq 64 "$sig_rc" "TDF-3: fake curl exits 64 on --path-as-is with --aws-sigv4"
sig_log="$(cat "$SIGV4_CTL/curl-refused.log" 2>/dev/null || true)"
assert_eq "--path-as-is with --aws-sigv4: curl>=8.x exits 43" "$sig_log" "TDF-3: refusal names the sigv4/path-as-is pair"

# TD-3: the fake curl refuses (exit 64 + log) any argv it does not model; no run may have tripped it
if [[ -s "$R2_STORE/curl-refused.log" ]]; then
  fail "TD-3: fake curl refused unmodeled argv: $(head -n 5 "$R2_STORE/curl-refused.log")"
else
  pass
fi

# --- Anti-vacuity floor (AP-023: column-0 if, printf >&2, exit 1) --------------------------------
# shellcheck disable=SC2031
cla_ran=$((PASS + FAIL))
CLA_FLOOR=641
if ((cla_ran < CLA_FLOOR)); then
  printf 'FLOOR TRIPPED: only %s assertions ran, expected at least %s; this is NOT a pass\n' "$cla_ran" "$CLA_FLOOR" >&2
  exit 1
fi

# shellcheck disable=SC2031
printf 'Results: %d passed, %d failed (total %d)\n' "$PASS" "$FAIL" "$cla_ran"
# shellcheck disable=SC2031
if ((FAIL > 0)); then
  exit 1
fi
exit 0
