#!/usr/bin/env bash
# plugins/soleur/test/r2-cla-evidence-move.test.sh — TDD suite for scripts/r2-cla-evidence-move.sh
# (#13199 P6: soleur-cla-evidence R2 move, paginated ListObjectsV2, L6-4c non-signer stop-gate,
# L6-2 Step 3 FreeTSA provenance sealing, 6-target scope probe, WORM probe, live boundary-check,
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
    # "503-commit" / "503-commit-other": the write lands (the uploaded bytes, or other bytes) but the reply is a 503,
    # so the client's retry meets If-None-Match: * on an object that now exists (R18)
    if isinstance(nxt, str) and nxt.startswith("503-commit"):
        cobj = bdir / key_path
        cobj.parent.mkdir(parents=True, exist_ok=True)
        cdata = pathlib.Path(upload_file).read_bytes()
        if nxt == "503-commit-other":
            cdata = cdata + b"\n"
        cobj.write_bytes(cdata)
        meta[key_path] = {"content_type": "application/json", "last_modified": "2026-12-16T15:00:00.000Z"}
        meta_path.write_text(json.dumps(meta))
        emit(503, b"<Error><Code>ServiceUnavailable</Code></Error>")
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
        act_proj = st.get("emit_activity_project", proj)
        st.setdefault("activity", []).insert(0, {
            "id": f"act_{seq}",
            "project": act_proj,
            "text": f"Modified secrets in {act_cfg} of {act_proj} project with 1 updated",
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
  # Every write re-publishes the jikig-ai fixture ledger once it exists (an unchanged tree keeps the tip)
  if [[ -n "${LEDGER_J:-}" && -d "$LEDGER_J" ]]; then
    publish_ledger "$LEDGER_J" "$CLA_DIR/cla.json" >/dev/null || fail "write_cla_json: could not publish the jikig-ai ledger"
  fi
}

reset_r2() {
  assert_fixture_dir "$R2_STORE"
  rm -rf "$R2_STORE/legacy" "$R2_STORE/soleur" "$R2_STORE/requests.jsonl"
  mkdir -p \
    "$R2_STORE/legacy/soleur-cla-evidence" \
    "$R2_STORE/soleur/soleur-cla-evidence" \
    "$R2_STORE/soleur/soleur-terraform-state" \
    "$R2_STORE/soleur/soleur-terraform-state-privileged" \
    "$R2_STORE/soleur/soleur-terraform-state-pr-readable" \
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
    "soleur/prd_cla/R2_CLA_EVIDENCE_BUCKET": "soleur-cla-evidence",
    "soleur-cla-evidence/prd/R2_CLA_EVIDENCE_ACCESS_KEY_ID": "${KID_LEG_OLD}",
    "soleur-cla-evidence/prd/R2_CLA_EVIDENCE_SECRET": "${SEC_LEG_OLD}",
    "soleur-cla-evidence/prd/R2_CLA_EVIDENCE_ENDPOINT": "${LEGACY_ENDPOINT}",
    "soleur-cla-evidence/prd/R2_CLA_EVIDENCE_BUCKET": "soleur-cla-evidence"
  },
  "activity": [
    {
      "id": "act_1",
      "project": "soleur",
      "text": "Modified secrets in prd_cla of soleur project with 1 updated",
      "created_at": "2026-05-18T12:00:00Z"
    },
    {
      "id": "act_0",
      "project": "soleur-cla-evidence",
      "text": "Modified secrets in prd of soleur-cla-evidence project with 1 updated",
      "created_at": "2026-05-18T11:00:00Z"
    }
  ],
  "act_seq": 10,
  "calls": []
}
JSON
}

# --- Fixture ledgers (#14361) ----------------------------------------------------------------------
# The wrapper fetches each organisation's ledger from a fixed HTTPS URL into its own checkout's
# refs/worktree/soleur-ledger/<owner>. Under the fixture seam the two URLs are overridden with local bare
# repos, and the SUT runs from a hermetic copy (HERM_REPO) so no run writes refs into this checkout.
HERM_REPO="$SUITE_ROOT/herm-repo"
LEDGER_J="$SUITE_ROOT/ledger-jikig-ai.git"
LEDGER_S="$SUITE_ROOT/ledger-soleur-ai.git"
assert_fixture_dir "$HERM_REPO"
assert_fixture_dir "$LEDGER_J"
assert_fixture_dir "$LEDGER_S"
mkdir -p "$HERM_REPO/scripts" "$HERM_REPO/apps/cla-evidence/freetsa"
cp "$SUT" "$HERM_REPO/scripts/r2-cla-evidence-move.sh"
cp "$REPO_ROOT/apps/cla-evidence/freetsa/cacert.pem" "$HERM_REPO/apps/cla-evidence/freetsa/cacert.pem"
cp "$REPO_ROOT/apps/cla-evidence/freetsa/tsa.crt" "$HERM_REPO/apps/cla-evidence/freetsa/tsa.crt"
HERM_SUT="$HERM_REPO/scripts/r2-cla-evidence-move.sh"
if ! (
  # shellcheck source=lib/git-fixture-env.sh
  source "$SCRIPT_DIR/lib/git-fixture-env.sh"
  git_fixture_env "$SUITE_ROOT" || exit 2
  git -C "$HERM_REPO" init -q || exit 2
  git init -q --bare "$LEDGER_J" || exit 2
  git init -q --bare "$LEDGER_S" || exit 2
); then
  printf 'FATAL: could not build the fixture ledger repos\n' >&2
  exit 2
fi

# Commits <ledger file> as signatures/cla.json on the bare repo's cla-signatures branch (a child of the
# current tip, so history stays linear) and prints the tip. An unchanged tree keeps the current tip.
publish_ledger() {
  local bare="$1" ledger_f="$2"
  assert_fixture_dir "$bare"
  (
    # shellcheck source=lib/git-fixture-env.sh
    source "$SCRIPT_DIR/lib/git-fixture-env.sh"
    git_fixture_env "$bare" || exit 2
    blob="$(git -C "$bare" hash-object -w "$ledger_f")" || exit 2
    sub="$(printf '100644 blob %s\tcla.json\n' "$blob" | git -C "$bare" mktree)" || exit 2
    root="$(printf '040000 tree %s\tsignatures\n' "$sub" | git -C "$bare" mktree)" || exit 2
    parent="$(git -C "$bare" rev-parse -q --verify refs/heads/cla-signatures || true)"
    if [[ -n "$parent" ]]; then
      if [[ "$(git -C "$bare" rev-parse "${parent}^{tree}")" == "$root" ]]; then
        printf '%s' "$parent"
        exit 0
      fi
      commit="$(git -C "$bare" commit-tree "$root" -p "$parent" -m "fixture ledger")" || exit 2
    else
      commit="$(git -C "$bare" commit-tree "$root" -m "fixture ledger")" || exit 2
    fi
    git -C "$bare" update-ref refs/heads/cla-signatures "$commit" || exit 2
    printf '%s' "$commit"
  )
}

ledger_tip() {
  local bare="$1"
  assert_fixture_dir "$bare"
  (
    # shellcheck source=lib/git-fixture-env.sh
    source "$SCRIPT_DIR/lib/git-fixture-env.sh"
    git_fixture_env "$bare" || exit 2
    git -C "$bare" rev-parse refs/heads/cla-signatures
  )
}

cur_pin() {
  printf 'jikig-ai@%s,soleur-ai@%s' "$(ledger_tip "$LEDGER_J")" "$(ledger_tip "$LEDGER_S")"
}

# Independent oracle for the v1 exclusion manifest: header line, then LC_ALL=C-sorted
# "<sha256(key)> <object sha256>" lines (a signature key's object sha256 is its own filename).
excl_manifest() {
  local k ksha osha lines=""
  for k in "$@"; do
    ksha="$(printf '%s' "$k" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
    osha="${k#signatures/}"
    osha="${osha%.json}"
    lines+="${ksha} ${osha}"$'\n'
  done
  { printf 'soleur-cla-exclusion-manifest v1\n'; printf '%s' "$lines" | LC_ALL=C sort; } \
    | /usr/bin/sha256sum | /usr/bin/awk '{print $1}'
}
EXCL_EMPTY="$(printf 'soleur-cla-exclusion-manifest v1\n' | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"

# git in the hermetic SUT checkout (SS-1 rows plant config and replace refs there, then remove them)
herm_git() {
  (
    # shellcheck source=lib/git-fixture-env.sh
    source "$SCRIPT_DIR/lib/git-fixture-env.sh"
    git_fixture_env "$HERM_REPO" || exit 2
    git -C "$HERM_REPO" "$@"
  )
}

# A fresh, valid test-TSA reply over <data file> (so a tampered provenance.jsonl still passes ts -verify)
tsa_stamp() {
  local data_f="$1" out_tsr="$2" q
  q="$SUITE_ROOT/stamp.tsq"
  /usr/bin/openssl ts -query -data "$data_f" -sha256 -cert -no_nonce -out "$q" >/dev/null 2>&1 || return 1
  (cd "$TSA_DIR" && /usr/bin/openssl ts -reply -queryfile "$q" -out "$out_tsr" -config "$TSA_DIR/openssl.cnf" >/dev/null 2>&1)
}

# soleur-ai/.github ledger: one signer (6660001, sign comment 6650001), disjoint from the jikig-ai ledger
write_sa_cla_json() {
  cat > "$CLA_DIR/sa-cla.json" <<'JSON'
{
  "signedContributors": [
    {
      "name": "sa-signer",
      "id": 6660001,
      "comment_id": 6650001,
      "created_at": "2026-12-01T10:00:00Z",
      "repoId": 1199900001,
      "pullRequestNo": 11
    }
  ]
}
JSON
}
write_sa_cla_json
SA_TIP0="$(publish_ledger "$LEDGER_S" "$CLA_DIR/sa-cla.json")"
write_cla_json
J_TIP0="$(publish_ledger "$LEDGER_J" "$CLA_DIR/cla.json")"
if [[ ! "$SA_TIP0" =~ ^[0-9a-f]{40}$ || ! "$J_TIP0" =~ ^[0-9a-f]{40}$ ]]; then
  printf 'FATAL: fixture ledgers did not publish\n' >&2
  exit 2
fi

# A synthesized signature record. body "__null__" makes a live-degraded record (null body and sha).
mk_sig() {
  local cid="$1" body="$2" login="$3" aid="$4" repo="$5" atype="${6:-User}" csha
  if [[ "$body" == "__null__" ]]; then
    /usr/bin/jq -nc --argjson cid "$cid" --arg login "$login" --argjson aid "$aid" --arg repo "$repo" --arg at "$atype" \
      '{schema_version:"1.0",comment_id:$cid,comment_body:null,comment_body_sha256:null,actor:{login:$login,id:$aid,type:$at},pr_of_record:{number:4242,repo:$repo},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-10T00:00:00Z",capture_method:"live-degraded",workflow_run_id:4242,comment_body_fetch_failed:true}'
  else
    csha="$(printf '%s' "$body" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
    /usr/bin/jq -nc --argjson cid "$cid" --arg cb "$body" --arg csha "$csha" --arg login "$login" --argjson aid "$aid" --arg repo "$repo" --arg at "$atype" \
      '{schema_version:"1.0",comment_id:$cid,comment_body:$cb,comment_body_sha256:$csha,actor:{login:$login,id:$aid,type:$at},pr_of_record:{number:4242,repo:$repo},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-10T00:00:00Z",capture_method:"live",workflow_run_id:4242}'
  fi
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
    R2_CLA_MOVE_LEDGER_JIKIG_AI="$LEDGER_J" \
    R2_CLA_MOVE_LEDGER_SOLEUR_AI="$LEDGER_S" \
    FAKE_R2_STORE="$R2_STORE" \
    FAKE_DOPPLER_STATE="$DOP_STORE/state.json" \
    FAKE_FREETSA_DIR="$TSA_DIR" \
    "$@" \
    /usr/bin/bash --noprofile --norc -p "${RUN_SUT_BIN:-$HERM_SUT}" "${SUT_ARGS[@]}" \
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
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE11a: empty legacy refuses copy"
assert_eq "0" "$(count_s3_puts)" "CE11a: 0 PUTs on empty legacy"

seed_canonical_legacy
seed_obj soleur "allowlist/dependabot-bot/2026-q4.json" '{"schema_version":"1.0","principal":"dependabot[bot]","principal_safe":"dependabot-bot","db_id":49699333,"quarter":"2026-q4","first_seen_at":"2026-10-01T00:00:00Z","first_pr":1010,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE12a: classify-signers passes all 4 capture_method values"
assert_has "$OUT" "signer_count=4" "CE12a: signer_count=4"
assert_has "$OUT" "excluded_count=0 hard_abort_count=0" "CE12a: zero exclusions and hard-aborts (C1 degraded, C3 re-sign and exact matches are signers)"
assert_has "$OUT" "probe_count=1" "CE12a: probe_count=1"
assert_zero_canary_leaks "$OUT$ERR" "CE12a"

# CE12b: 0 signatures/ passes cleanly AFTER validating both ledgers
reset_r2
write_cla_json
seed_obj legacy "allowlist/dependabot-bot/2026-q4.json" \
  '{"schema_version":"1.0","principal":"dependabot[bot]","principal_safe":"dependabot-bot","db_id":49699333,"quarter":"2026-q4","first_seen_at":"2026-10-01T00:00:00Z","first_pr":1010,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE12b: 0 signatures passes cleanly when both ledgers are valid"
assert_has "$OUT" "signer_count=0 excluded_count=0 hard_abort_count=0" "CE12b: reports zero signers, exclusions and hard-aborts"
assert_has "$OUT" "exclusion_manifest=$EXCL_EMPTY" "CE12b: the empty exclusion set has the defined v1 value"

# CE13: Guard 1 mutation 2 — empty signedContributors on either ledger fails closed even with 0 signatures
printf '{"signedContributors":[]}\n' > "$CLA_DIR/empty-cla.json"
publish_ledger "$LEDGER_J" "$CLA_DIR/empty-cla.json" >/dev/null || fail "CE13a: setup - could not publish the empty ledger"
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE13a: empty jikig-ai signedContributors fails closed"
assert_has "$ERR" "reason=cla-ledger-invalid" "CE13a: reports reason=cla-ledger-invalid"
write_cla_json
publish_ledger "$LEDGER_S" "$CLA_DIR/empty-cla.json" >/dev/null || fail "CE13a: setup - could not publish the empty soleur-ai ledger"
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE13a: empty soleur-ai signedContributors fails closed"
assert_has "$ERR" "reason=cla-ledger-invalid" "CE13a: soleur-ai empty ledger reports reason=cla-ledger-invalid"
publish_ledger "$LEDGER_S" "$CLA_DIR/sa-cla.json" >/dev/null || fail "CE13a: teardown - could not restore the soleur-ai ledger"

# CE13b: a fetch that fails is ledger-fetch-failed (rc 2), never a cached ref or an empty ledger
NOT_A_REPO="$SUITE_ROOT/not-a-repo"
assert_fixture_dir "$NOT_A_REPO"
mkdir -p "$NOT_A_REPO"
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO" \
  R2_CLA_MOVE_LEDGER_SOLEUR_AI="$NOT_A_REPO"
assert_eq 2 "$RRC" "CE13b: an unreachable ledger fails closed with rc 2"
assert_has "$ERR" "reason=ledger-fetch-failed" "CE13b: reports reason=ledger-fetch-failed"
assert_lack "$OUT" "classified" "CE13b: never classifies against a cached ledger"

# CE13c (SIM-1): the ledger URL overrides are test-only; without the fixture seam they are refused before any
# credential load, and the removed --cla-json flag is a usage error.
for ns_sub in classify-signers verify copy; do
  ns_rc=0
  ns_extra=()
  [[ "$ns_sub" == classify-signers ]] && ns_extra=(--staged)
  /usr/bin/env -i PATH="/usr/bin:/bin" HOME="$SUITE_ROOT" R2_CLA_MOVE_LEDGER_JIKIG_AI="$LEDGER_J" \
    /usr/bin/bash --noprofile --norc -p "$SUT" "$ns_sub" "${ns_extra[@]}" \
    >"$SUITE_ROOT/noseam.out" 2>"$SUITE_ROOT/noseam.err" || ns_rc=$?
  assert_eq 78 "$ns_rc" "CE13c: $ns_sub ledger URL override refused without the fixture seam"
  assert_has "$(cat "$SUITE_ROOT/noseam.err")" "reason=ledger-seam-refused" "CE13c: $ns_sub reports ledger-seam-refused"
  ns_rc=0
  /usr/bin/env -i PATH="/usr/bin:/bin" HOME="$SUITE_ROOT" \
    /usr/bin/bash --noprofile --norc -p "$SUT" "$ns_sub" "${ns_extra[@]}" --cla-json "$CLA_DIR/cla.json" \
    >"$SUITE_ROOT/noseam.out" 2>"$SUITE_ROOT/noseam.err" || ns_rc=$?
  assert_eq 2 "$ns_rc" "CE13c: $ns_sub --cla-json is no longer a flag"
done

# CE13d: production ledger path. The wrapper fetches each ledger into its own checkout's
# refs/worktree/soleur-ledger/<owner>, prints the pin it classified at, and re-proves a given pin is on the branch.
seed_canonical_legacy
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE13d: fetched ledgers classify all signers"
assert_has "$OUT" "signer_count=4 excluded_count=0 hard_abort_count=0" "CE13d: fetched ledgers yield signer_count=4"
assert_has "$OUT" "ledger_pin=$(cur_pin)" "CE13d: prints the fetched tips as ledger_pin"
assert_zero_canary_leaks "$OUT$ERR" "CE13d"
herm_refs="$(
  # shellcheck source=lib/git-fixture-env.sh
  source "$SCRIPT_DIR/lib/git-fixture-env.sh"
  git_fixture_env "$HERM_REPO" || exit 2
  git -C "$HERM_REPO" for-each-ref --format='%(refname) %(objectname)' refs/worktree/soleur-ledger/
)"
assert_has "$herm_refs" "refs/worktree/soleur-ledger/jikig-ai $(ledger_tip "$LEDGER_J")" "CE13d: jikig-ai ledger fetched into the wrapper-owned per-worktree ref"
assert_has "$herm_refs" "refs/worktree/soleur-ledger/soleur-ai $(ledger_tip "$LEDGER_S")" "CE13d: soleur-ai ledger fetched into the wrapper-owned per-worktree ref"

# Ledger CONTENT at the pin is what gates: drop the canary signer -> hard-abort, counted, rc 1
CE13D_PIN0="$(cur_pin)"
/usr/bin/jq 'del(.signedContributors[0])' "$CLA_DIR/cla.json" > "$CLA_DIR/cla-minus-one.json"
publish_ledger "$LEDGER_J" "$CLA_DIR/cla-minus-one.json" >/dev/null || fail "CE13d: setup - could not publish the reduced ledger"
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE13d: a ledger missing a signer aborts classify-signers"
assert_has "$OUT" "hard_abort_count=1" "CE13d: reports hard_abort_count=1"
assert_has "$OUT" "hard-abort reason=actor-not-enrolled index=" "CE13d: names the class and index only"
assert_zero_canary_leaks "$OUT$ERR" "CE13d-hard-abort"

# An older pin that is still on the branch classifies at that pin
SUT_ARGS=(classify-signers --staged --ledger-pin "$CE13D_PIN0")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE13d: --ledger-pin classifies at the given pin, not the tip"
assert_has "$OUT" "ledger_pin=$CE13D_PIN0" "CE13d: echoes the given pin"

# A pin that is not on the branch is refused
off_pin="jikig-ai@0123456789abcdef0123456789abcdef01234567,soleur-ai@$(ledger_tip "$LEDGER_S")"
SUT_ARGS=(classify-signers --staged --ledger-pin "$off_pin")
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE13d: a pin that is not on the fetched branch is refused"
assert_has "$ERR" "reason=ledger-pin-not-on-branch" "CE13d: reports ledger-pin-not-on-branch"
# TD-2: a REAL commit that is in the fetched object DB but not on that owner's branch (the other organisation's
# ledger tip, since both are fetched into one object DB), on each owner side. Kills an exists-check standing in
# for --is-ancestor, and a dropped soleur-ai half of the pin check.
for xo_pin in "jikig-ai@$(ledger_tip "$LEDGER_S"),soleur-ai@$(ledger_tip "$LEDGER_S")" \
  "jikig-ai@$(ledger_tip "$LEDGER_J"),soleur-ai@$(ledger_tip "$LEDGER_J")"; do
  SUT_ARGS=(classify-signers --staged --ledger-pin "$xo_pin")
  run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
  assert_eq 1 "$RRC" "CE13d-TD2: a cross-owner ledger commit as pin is refused (${xo_pin:0:20})"
  assert_has "$ERR" "reason=ledger-pin-not-on-branch" "CE13d-TD2: reports ledger-pin-not-on-branch (${xo_pin:0:20})"
done
write_cla_json

# Malformed and wrongly-ordered pins are usage errors
for bad_pin in "jikig-ai@abc,soleur-ai@abc" "soleur-ai@$(ledger_tip "$LEDGER_S"),jikig-ai@$(ledger_tip "$LEDGER_J")" "Jikig-ai@$(ledger_tip "$LEDGER_J"),soleur-ai@$(ledger_tip "$LEDGER_S")"; do
  SUT_ARGS=(classify-signers --staged --ledger-pin "$bad_pin")
  run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
  assert_eq 2 "$RRC" "CE13d: malformed --ledger-pin is a usage error ($bad_pin)"
done

# The production ledger URLs are fixed literals, never origin
if grep -qF 'readonly LEDGER_URL_JIKIG_AI="https://github.com/jikig-ai/soleur"' "$SUT" \
   && grep -qF 'readonly LEDGER_URL_SOLEUR_AI="https://github.com/soleur-ai/.github"' "$SUT"; then
  pass
else
  fail "CE13d: production ledger URLs must be fixed https literals"
fi
if grep -qE 'origin/cla-signatures' "$SUT"; then
  fail "CE13d: the wrapper must not read the ledger from origin/cla-signatures"
else
  pass
fi

# CE14: Guard 1 mutation 1 — unsigned actor.id, Bot actor, cross-signer comment_id, and discussion comment (#7813)
# 14a: unsigned actor.id (after valid signers) -> copy hard-aborts (actor-not-enrolled) with 0 PUTs
seed_canonical_legacy
bad_cbody="I have read the CLA Document and I hereby sign the CLA"
bad_csha="$(printf '%s' "$bad_cbody" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
bad_sig="$(/usr/bin/jq -nc --arg cb "$bad_cbody" --arg csha "$bad_csha" \
  '{schema_version:"1.0",comment_id:7770001,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"unsigned-person",id:7779999,type:"User"},pr_of_record:{number:2001,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2001}')"
seed_sig_json legacy "$bad_sig" >/dev/null
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14a: unsigned actor.id aborts copy"
assert_has "$ERR" "reason=actor-not-enrolled" "CE14a: reports reason=actor-not-enrolled"
assert_eq "0" "$(count_s3_puts)" "CE14a: 0 PUTs issued when non-signer found"
assert_lack "$OUT$ERR" "unsigned-person" "CE14a: zero non-signer login leak"

# 14b: Bot actor quoting sign phrase
seed_canonical_legacy
bot_sig="$(/usr/bin/jq -nc --arg cb "$bad_cbody" --arg csha "$bad_csha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550001,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"some-bot[bot]",id:$aid,type:"Bot"},pr_of_record:{number:2002,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2002}')"
seed_sig_json legacy "$bot_sig" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14b: Bot actor rejected as non-signer"
assert_has "$OUT" "hard_abort_count=1" "CE14b: Bot reports hard_abort_count=1"
assert_has "$OUT" "hard-abort reason=bot-actor index=" "CE14b: Bot is the bot-actor class"

# 14c: Cross-signer (actor.id of signer A, comment_id of signer B, non-phrase comment)
seed_canonical_legacy
disc_body="Looks good to me, thanks!"
disc_sha="$(printf '%s' "$disc_body" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
x_sig="$(/usr/bin/jq -nc --arg cb "$disc_body" --arg csha "$disc_sha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550002,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"x-signer",id:$aid,type:"User"},pr_of_record:{number:2003,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2003}')"
seed_sig_json legacy "$x_sig" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14c: cross-signer comment_id + non-phrase rejected (#7813)"
assert_has "$OUT" "hard_abort_count=1" "CE14c: reports hard_abort_count=1"
assert_has "$OUT" "hard-abort reason=comment-id-other-owner index=" "CE14c: names comment-id-other-owner"

# 14d: Cross-signer (actor.id of signer A, comment_id of signer B, WITH CLA sign phrase!)
seed_canonical_legacy
xp_body="I have read the CLA Document and I hereby sign the CLA"
xp_sha="$(printf '%s' "$xp_body" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
xp_sig="$(/usr/bin/jq -nc --arg cb "$xp_body" --arg csha "$xp_sha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550002,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"x-signer-phrase",id:$aid,type:"User"},pr_of_record:{number:2004,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2004}')"
seed_sig_json legacy "$xp_sig" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 1 "$RRC" "CE14d: cross-signer comment_id WITH sign phrase still rejected"
assert_has "$OUT" "hard_abort_count=1" "CE14d: reports hard_abort_count=1"
assert_has "$OUT" "hard-abort reason=comment-id-other-owner index=" "CE14d: names comment-id-other-owner"

# 14e: Concatenated multi-JSON object stream (first non-signer, second valid signer) fails closed
seed_canonical_legacy
ok_body="I have read the CLA Document and I hereby sign the CLA"
ok_sha="$(printf '%s' "$ok_body" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')"
ok_sig="$(/usr/bin/jq -nc --arg cb "$ok_body" --arg csha "$ok_sha" --argjson aid "$CANARY_ID" \
  '{schema_version:"1.0",comment_id:5550001,comment_body:$cb,comment_body_sha256:$csha,actor:{login:"ok-signer",id:$aid,type:"User"},pr_of_record:{number:2005,repo:"jikig-ai/soleur"},cla_doc:{path:"docs/legal/individual-cla.md",git_sha:"abcdef1234567",content_sha256:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},signed_at:"2026-12-05T00:00:00Z",capture_method:"live",workflow_run_id:2005}')"
multi_json="${x_sig}"$'\n'"${ok_sig}"
seed_sig_json legacy "$multi_json" >/dev/null
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(classify-signers --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE15a: content-addressed SHA mismatch fails closed"
assert_has "$ERR" "reason=content-sha-mismatch" "CE15a: reports content-sha-mismatch"

seed_canonical_legacy
seed_obj legacy "allowlist/dependabot-bot/2026-q4.json" \
  '{"schema_version":"2.0","principal":"dependabot[bot]","principal_safe":"dependabot-bot","db_id":49699333,"quarter":"2026-q4","first_seen_at":"2026-10-01T00:00:00Z","first_pr":1010,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE15b: allowlist schema_version != 1.0 fails closed"
assert_eq "0" "$(count_s3_puts)" "CE15b: 0 PUTs on allowlist schema mismatch"

seed_canonical_legacy
seed_obj legacy "tombstones/1111111111111111111111111111111111111111111111111111111111111111.deleted.json" \
  '{"schema_version":"2.0","deleted_at":"2026-06-01T00:00:00Z","admin_actor":"ops","gdpr_request_ref":"DSAR-1","prior_object_sha":"1111111111111111111111111111111111111111111111111111111111111111","override_reason":"x"}'
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(classify-signers --staged)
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
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE18: tampered .tsr fails real offline FreeTSA verify"
assert_has "$ERR" "reason=tsr-verify-failed" "CE18: reports reason=tsr-verify-failed"
assert_eq "0" "$(count_s3_puts)" "CE18: 0 PUTs issued on tampered .tsr"

# CE18b (#13779): valid sibling SHA-512 chain-anchor JSON produced directly by
# apps/cla-evidence/scripts/cla-archival-anchor.sh build (true producer->consumer parity
# for both GENESIS and chained months) is accepted by BOTH inventory and full copy,
# while extra-key, duplicate-key PII smuggling, and tampered chain_sha512 anchors fail closed
# before any PUT.
seed_canonical_legacy
ce18b_ts="$SUITE_ROOT/ce18b-timestamps"
assert_fixture_dir "$ce18b_ts"
rm -rf "$ce18b_ts"
mkdir -p "$ce18b_ts/2027-01" "$ce18b_ts/2027-02"
printf '{"manifest_yyyy_mm":"2027-01","schema_version":"1.0"}\n' > "$ce18b_ts/2027-01/manifest.jsonl"
printf '{"manifest_yyyy_mm":"2027-02","schema_version":"1.0"}\n' > "$ce18b_ts/2027-02/manifest.jsonl"
bash "$REPO_ROOT/apps/cla-evidence/scripts/cla-archival-anchor.sh" build \
  --yyyy-mm 2027-01 --manifest "$ce18b_ts/2027-01/manifest.jsonl" --tsr "$FIXTURE_TSR" \
  --timestamps-dir "$ce18b_ts" --out "$ce18b_ts/2027-01/chain-anchor.json" >/dev/null
bash "$REPO_ROOT/apps/cla-evidence/scripts/cla-archival-anchor.sh" build \
  --yyyy-mm 2027-02 --manifest "$ce18b_ts/2027-02/manifest.jsonl" --tsr "$FIXTURE_TSR" \
  --timestamps-dir "$ce18b_ts" --out "$ce18b_ts/2027-02/chain-anchor.json" >/dev/null
good_anchor="$(< "$ce18b_ts/2027-01/chain-anchor.json")"
chained_anchor="$(< "$ce18b_ts/2027-02/chain-anchor.json")"
seed_obj legacy "timestamps/2027-01/chain-anchor-1-1.json" "$good_anchor" "application/json"
seed_obj legacy "timestamps/2027-02/chain-anchor-2-1.json" "$chained_anchor" "application/json"
SUT_ARGS=(inventory --side legacy --staged)
run_sut P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE18b: inventory accepts valid GENESIS and chained chain-anchor JSON"
assert_has "$OUT" "timestamp_count=4" "CE18b: both chain-anchors counted under timestamp class"

SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE18b-copy: positive copy control accepts valid GENESIS + chained chain-anchor JSON"
assert_has "$OUT" "copied_count=10" "CE18b-copy: copied all 10 canonical objects including both chain-anchors"

seed_canonical_legacy
bad_anchor="$(/usr/bin/jq -c '. + {extra_pii:"forbidden"}' "$ce18b_ts/2027-01/chain-anchor.json")"
seed_obj legacy "timestamps/2027-01/chain-anchor-1-1.json" "$bad_anchor" "application/json"
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE18c: corrupt extra-key chain-anchor JSON fails closed"
assert_has "$ERR" "reason=schema-version-mismatch" "CE18c: reports reason=schema-version-mismatch"
assert_eq "0" "$(count_s3_puts)" "CE18c: 0 PUTs issued on corrupt chain-anchor JSON"

# CE18d: duplicate-key JSON PII smuggling (jq last-key-wins bypass) fails closed before any PUT
seed_canonical_legacy
dup_anchor="$(sed 's/"anchor_yyyy_mm": "2027-01"/"anchor_yyyy_mm": "alice@example.com-PII", "anchor_yyyy_mm": "2027-01"/' "$ce18b_ts/2027-01/chain-anchor.json")"
seed_obj legacy "timestamps/2027-01/chain-anchor-1-1.json" "$dup_anchor" "application/json"
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE18d: duplicate-key JSON PII smuggling fails closed"
assert_has "$ERR" "reason=schema-version-mismatch" "CE18d: reports reason=schema-version-mismatch"
assert_eq "0" "$(count_s3_puts)" "CE18d: 0 PUTs issued on duplicate-key anchor"

# CE18e: tampered chain_sha512 (valid hex but wrong digest) fails closed before any PUT
seed_canonical_legacy
bad_digest_anchor="$(/usr/bin/jq -c '.chain_sha512 = ("0" * 128)' "$ce18b_ts/2027-01/chain-anchor.json")"
seed_obj legacy "timestamps/2027-01/chain-anchor-1-1.json" "$bad_digest_anchor" "application/json"
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_ne 0 "$RRC" "CE18e: tampered chain_sha512 fails closed"
assert_has "$ERR" "reason=schema-version-mismatch" "CE18e: reports reason=schema-version-mismatch"
assert_eq "0" "$(count_s3_puts)" "CE18e: 0 PUTs issued on tampered chain_sha512"

# ==================================================================================================
echo "--- CE19-CE25: Copy, --delta, dual-side verify, boundary-check (+ --live), delete-destination ---"
# ==================================================================================================

# CE19: Initial copy succeeds (excluding bootstrap-probe), dual-side verify --strict-equal passes
seed_canonical_legacy
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE19a: initial copy exits 0"
assert_has "$OUT" "copied mode=initial count=8 excluded_count=0 copied_count=8 skipped_count=0 probe_count=1" "CE19a: copied 8 canonical keys, excluded 1 probe"
assert_has "$OUT" "exclusion_manifest=$EXCL_EMPTY" "CE19a: echoes the empty exclusion manifest"
assert_zero_canary_leaks "$OUT$ERR" "CE19a"
assert_eq "ok n>0" "$(argv_contract)" "CE19a: curl argv contract (list/GET/PUT)"
RECEIPT_MANIFEST="$(grep -oE ' manifest=[0-9a-f]{64}' <<<"$OUT" | tail -n 1 | cut -d= -f2 || true)"
assert_ne "" "$RECEIPT_MANIFEST" "CE19a: captured 64-hex receipt manifest"
if [[ ! -f "$R2_STORE/soleur/soleur-cla-evidence/bootstrap-probe/20260518T120000Z.json" ]]; then
  pass
else
  fail "CE19a: bootstrap-probe must NOT be copied to Soleur"
fi

# Verify --strict-equal
SUT_ARGS=(verify --receipt-manifest "$RECEIPT_MANIFEST" --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE19b: verify --strict-equal exits 0"
assert_has "$OUT" "verified mode=strict-equal count=8 excluded_count=0 extra_count=0 probe_count=1 manifest=$RECEIPT_MANIFEST" "CE19b: manifest matches"
assert_zero_canary_leaks "$OUT$ERR" "CE19b"
assert_has "$OUT" "signer_check=on" "CE19b: verified line reports signer_check=on when the ledger was checked"

# CE19c (DIG-3, #14361 R3): verify always classifies, so a verify with no pin or no exclusion manifest is a usage error
for v_args in "--receipt-manifest $RECEIPT_MANIFEST" "--ledger-pin $(cur_pin)" "--exclusion-manifest $EXCL_EMPTY" "--frozen-subset --ledger-pin $(cur_pin)"; do
  # shellcheck disable=SC2206
  SUT_ARGS=(verify $v_args)
  run_sut \
    P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
    P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
  assert_eq 2 "$RRC" "CE19c: verify without both --ledger-pin and --exclusion-manifest is a usage error ($v_args)"
  assert_lack "$OUT" "verified" "CE19c: never prints verified without the ledger inputs ($v_args)"
done

# CE20: 1-byte tamper on Soleur fails verify
# TDF4-2: same if/else setup guard as CE20d/CE20f, so a failed setup copy never fabricates a 1-byte object
if cp "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json" "$SUITE_ROOT/bak_allowlist.json" 2>/dev/null; then
  printf ' ' >> "$R2_STORE/soleur/soleur-cla-evidence/allowlist/dependabot-bot/2026-q4.json"
  SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
  SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
  SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(copy --delta --ledger-pin "$(cur_pin)" --prior-ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
SUT_ARGS=(copy --delta --ledger-pin "$(cur_pin)" --prior-ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE21b: copy --delta succeeds under active WORM lock"
assert_has "$OUT" "copied mode=delta count=9 excluded_count=0 copied_count=1 skipped_count=8" "CE21b: skips 8 locked keys and copies 1 delta key"
assert_eq "1" "$(count_s3_puts)" "CE21b: issued exactly 1 PUT"
DELTA_MANIFEST="$(grep -oE ' manifest=[0-9a-f]{64}' <<<"$OUT" | tail -n 1 | cut -d= -f2 || true)"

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
  R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence" DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_cla
assert_eq 0 "$RRC" "CE22b: boundary-check --live exits 0 on Soleur"
assert_has "$OUT" "before-boundary side=soleur config=prd_cla endpoint_ok=true bucket_ok=true" "CE22b: emits the config label, endpoint_ok=true bucket_ok=true"

# CE22b2 (#14361 R4): the second writer's config is labelled from the injected DOPPLER_PROJECT/DOPPLER_CONFIG
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence" DOPPLER_PROJECT=soleur-cla-evidence DOPPLER_CONFIG=prd
assert_eq 0 "$RRC" "CE22b2: boundary-check --live passes under soleur-cla-evidence/prd"
assert_has "$OUT" "before-boundary side=soleur config=soleur-cla-evidence-prd endpoint_ok=true bucket_ok=true" "CE22b2: labels soleur-cla-evidence-prd"
for bad_label in "DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd" "DOPPLER_PROJECT=soleur-cla-evidence DOPPLER_CONFIG=prd_cla" "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_cla" "DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_cla_staging"; do
  # shellcheck disable=SC2086
  run_sut \
    R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
    R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence" $bad_label
  assert_eq 2 "$RRC" "CE22b2: an unidentified config is refused ($bad_label)"
  assert_has "$ERR" "reason=config-unidentified" "CE22b2: reports config-unidentified ($bad_label)"
  assert_lack "$OUT" "boundary" "CE22b2: never reports a boundary for an unidentified config ($bad_label)"
done

# Live mode: wrong endpoint -> hard fail rc=2
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$LEGACY_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence" DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_cla
assert_eq 2 "$RRC" "CE22c: boundary-check --live hard-fails on wrong endpoint"
assert_has "$ERR" "reason=endpoint-mismatch" "CE22c: reports endpoint-mismatch"

# Live mode: wrong bucket -> hard fail rc=2
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="wrong-bucket" DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_cla
assert_eq 2 "$RRC" "CE22d: boundary-check --live hard-fails on wrong bucket"
assert_has "$ERR" "reason=bucket-mismatch" "CE22d: reports bucket-mismatch"

# CE23: Post-cutover live write on Soleur -> boundary-check emits after-boundary AND verify --frozen-subset passes!
seed_obj soleur "allowlist/postcutover-bot/2026-q4.json" \
  '{"schema_version":"1.0","principal":"postcutover[bot]","principal_safe":"postcutover-bot","db_id":12345,"quarter":"2026-q4","first_seen_at":"2026-12-16T16:00:00Z","first_pr":14284,"allowlist_source":"cla.yml#with.allowlist"}'
SUT_ARGS=(boundary-check --side soleur --live --receipt-manifest "$DELTA_MANIFEST")
run_sut \
  R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" \
  R2_CLA_EVIDENCE_ENDPOINT="$SOLEUR_ENDPOINT" R2_CLA_EVIDENCE_BUCKET="soleur-cla-evidence" DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_cla
assert_eq 1 "$RRC" "CE23a: boundary-check --live detects post-cutover key as after-boundary"
assert_has "$OUT" "after-boundary side=soleur config=prd_cla endpoint_ok=true bucket_ok=true" "CE23a: emits after-boundary with endpoint_ok=true"

SUT_ARGS=(verify --frozen-subset --receipt-manifest "$DELTA_MANIFEST" --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO"
assert_eq 0 "$RRC" "CE23b: verify --frozen-subset passes when Soleur has post-cutover keys"
assert_has "$OUT" "verified mode=frozen-subset count=9 excluded_count=0 extra_count=1" "CE23b: reports extra_count=1"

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
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
  --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
  --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut \
  P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL" \
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO" \
  R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt"
assert_eq 0 "$RRC" "CE27a: provenance-seal succeeds with 503 retry and real openssl ts"
assert_has "$OUT" "provenance-sealed count=8 excluded_count=0" "CE27a: sealed exact 8 frozen legacy objects (ignored post-cutover Soleur key)"
assert_has "$OUT" "tsr_verified=ok" "CE27a: tsr_verified=ok"
assert_zero_canary_leaks "$OUT$ERR" "CE27a-stdio"
assert_eq "ok n>0" "$(argv_contract)" "CE27a: curl argv contract (S3 + FreeTSA POST)"
prov_text="$(cat "$PROV_OUT/provenance.jsonl")"
assert_zero_canary_leaks "$prov_text" "CE27a-provenance-jsonl"
prov_lines="$(wc -l < "$PROV_OUT/provenance.jsonl" | tr -d ' ')"
assert_eq "9" "$prov_lines" "CE27a: provenance.jsonl has 9 lines (the ledger_pin row and 8 copied rows)"
# R8: the pin is sealed once, as the first line, outside the indexed copied rows
assert_eq "{\"disposition\":\"ledger_pin\",\"ledger_pin\":\"$(cur_pin)\"}" "$(head -n 1 "$PROV_OUT/provenance.jsonl")" "CE27a: line 1 is the ledger_pin row naming the receipt's pin"
assert_eq "1" "$(grep -c '"disposition":"ledger_pin"' "$PROV_OUT/provenance.jsonl")" "CE27a: exactly one ledger_pin row"
assert_eq "1 8" "$(/usr/bin/jq -s '[.[] | select(.disposition == "copied") | .index] | "\(min) \(length)"' -r "$PROV_OUT/provenance.jsonl")" "CE27a: copied rows are indexed 1..8, the pin row is not indexed"
# Verify offline openssl ts -verify on the out-dir pair directly
vout="$(/usr/bin/openssl ts -verify -in "$PROV_OUT/provenance.tsr" -data "$PROV_OUT/provenance.jsonl" \
  -CAfile "$TSA_DIR/cacert.pem" -untrusted "$TSA_DIR/tsa.crt" 2>&1 || true)"
assert_has "$vout" "Verification: OK" "CE27a: out-dir provenance.{jsonl,tsr} passes openssl ts -verify"

# The pin the CE27 seal recorded (its first JSONL row); resume rows pass it, as the runbook does.
SEALED_PIN="$(head -n 1 "$PROV_OUT/provenance.jsonl" | /usr/bin/jq -r .ledger_pin)"
# CE28: --resume-from against WORM-locked already-uploaded pair succeeds on SHA equality, fails on mismatch.
# SE-1: a resume runs the first seal's gates (pin, dual walk, hard-abort, exclusion manifest) and byte-compares
# the resumed JSONL with the one that walk rebuilds, all before either PUT.
tsa_env=(R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt")
creds_seal=(P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO")
SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT" --ledger-pin "$SEALED_PIN" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_seal[@]}" "${tsa_env[@]}"
assert_eq 0 "$RRC" "CE28a: --resume-from accepts WORM 409 when remote SHA equals local out-dir"
assert_has "$OUT" "provenance-sealed count=8 excluded_count=0" "CE28a: emits provenance-sealed with the walk's counts"

# 28c: resume needs both acknowledgements and refuses --out-dir (usage, 0 PUTs)
for r_args in "--ledger-pin $(cur_pin)" "--exclusion-manifest $EXCL_EMPTY" "--ledger-pin $(cur_pin) --exclusion-manifest $EXCL_EMPTY --out-dir $OUT_DIR/x"; do
  rm -f "$R2_STORE/requests.jsonl"
  # shellcheck disable=SC2206
  SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT" $r_args)
  run_sut "${creds_seal[@]}" "${tsa_env[@]}"
  assert_eq 2 "$RRC" "CE28c: resume usage error ($r_args)"
  assert_eq "0" "$(count_s3_puts)" "CE28c: 0 PUTs on a resume usage error ($r_args)"
done

# 28d: resume with an exclusion manifest the walk does not reproduce
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT" --ledger-pin "$SEALED_PIN" --exclusion-manifest "$(excl_manifest "$SIG1_KEY")")
run_sut "${creds_seal[@]}" "${tsa_env[@]}"
assert_eq 1 "$RRC" "CE28d: resume refuses an exclusion manifest the walk does not reproduce"
assert_has "$ERR" "reason=exclusion-manifest-differ" "CE28d: reports exclusion-manifest-differ"
assert_eq "0" "$(count_s3_puts)" "CE28d: 0 PUTs"

# 28e: resume with a pin off the branch (a real commit: the other organisation's tip), each owner side
for xo_pin in "jikig-ai@$(ledger_tip "$LEDGER_S"),soleur-ai@$(ledger_tip "$LEDGER_S")" \
  "jikig-ai@$(ledger_tip "$LEDGER_J"),soleur-ai@$(ledger_tip "$LEDGER_J")"; do
  rm -f "$R2_STORE/requests.jsonl"
  SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT" --ledger-pin "$xo_pin" --exclusion-manifest "$EXCL_EMPTY")
  run_sut "${creds_seal[@]}" "${tsa_env[@]}"
  assert_eq 1 "$RRC" "CE28e: resume refuses an off-branch pin (${xo_pin:0:20})"
  assert_has "$ERR" "reason=ledger-pin-not-on-branch" "CE28e: reports ledger-pin-not-on-branch (${xo_pin:0:20})"
  assert_eq "0" "$(count_s3_puts)" "CE28e: 0 PUTs (${xo_pin:0:20})"
done

# 28f: a resumed JSONL that differs from the rebuilt one, re-timestamped so ts -verify passes -> 0 PUTs
TAMPER_DIR="$OUT_DIR/tamper"
assert_fixture_dir "$TAMPER_DIR"
mkdir -p "$TAMPER_DIR"
tamper_case() {
  local label="$1" want_reason="$2"
  if ! tsa_stamp "$TAMPER_DIR/provenance.jsonl" "$TAMPER_DIR/provenance.tsr"; then
    fail "CE28f: setup - could not stamp the tampered JSONL ($label)"
    return 0
  fi
  rm -f "$R2_STORE/requests.jsonl"
  SUT_ARGS=(provenance-seal --resume-from "$TAMPER_DIR" --ledger-pin "$SEALED_PIN" --exclusion-manifest "$EXCL_EMPTY" "${@:3}")
  run_sut "${creds_seal[@]}" "${tsa_env[@]}"
  assert_eq 1 "$RRC" "CE28f: resume refuses a $label"
  assert_has "$ERR" "reason=$want_reason" "CE28f: reports $want_reason ($label)"
  assert_eq "0" "$(count_s3_puts)" "CE28f: 0 PUTs ($label)"
}
head -n 8 "$PROV_OUT/provenance.jsonl" > "$TAMPER_DIR/provenance.jsonl"
tamper_case "JSONL missing a copied row" resume-provenance-differ
{ cat "$PROV_OUT/provenance.jsonl"; printf '{"disposition":"excluded","key_sha256":"%s","sha256":"%s"}\n' "$(printf 'x%.0s' {1..64} | tr x a)" "$(printf 'x%.0s' {1..64} | tr x b)"; } > "$TAMPER_DIR/provenance.jsonl"
tamper_case "JSONL with a fabricated excluded row" resume-provenance-differ
cp "$PROV_OUT/provenance.jsonl" "$TAMPER_DIR/provenance.jsonl"
tamper_case "pre-migration git sha that differs from the sealed rows" resume-provenance-differ --pre-migration-git-sha "cafebabe1234567"
/usr/bin/jq -c 'if .index == 1 then .migrated_at_utc = "2026-01-01T00:00:00Z" else . end' "$PROV_OUT/provenance.jsonl" > "$TAMPER_DIR/provenance.jsonl"
tamper_case "JSONL whose copied rows disagree on migrated_at_utc" resume-files-invalid
# SV-3: the pointers read back from the file get the fresh seal's shape checks
/usr/bin/jq -c 'if .disposition == "copied" then .pre_migration_git_sha = "not a git sha" else . end' "$PROV_OUT/provenance.jsonl" > "$TAMPER_DIR/provenance.jsonl"
tamper_case "JSONL whose pre_migration_git_sha is not a git sha" resume-files-invalid
/usr/bin/jq -c 'if .disposition == "copied" then .pre_migration_r2_key = "signatures/elsewhere.json" else . end' "$PROV_OUT/provenance.jsonl" > "$TAMPER_DIR/provenance.jsonl"
tamper_case "JSONL whose pre_migration_r2_key is not a manifest key" resume-files-invalid
/usr/bin/jq -c 'if .disposition == "copied" then .pre_migration_manifest_sha256 = "abc" else . end' "$PROV_OUT/provenance.jsonl" > "$TAMPER_DIR/provenance.jsonl"
tamper_case "JSONL whose pre_migration_manifest_sha256 is not a sha256" resume-files-invalid
# R8: the sealed pin row must name exactly the --ledger-pin given
tail -n +2 "$PROV_OUT/provenance.jsonl" > "$TAMPER_DIR/provenance.jsonl"
tamper_case "JSONL with no ledger_pin row" ledger-pin-mismatch
{ printf '{"disposition":"ledger_pin","ledger_pin":"%s"}\n' "$CE13D_PIN0"; tail -n +2 "$PROV_OUT/provenance.jsonl"; } > "$TAMPER_DIR/provenance.jsonl"
tamper_case "ledger_pin row that names another pin" ledger-pin-mismatch
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT" --ledger-pin "$CE13D_PIN0" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_seal[@]}" "${tsa_env[@]}"
assert_eq 1 "$RRC" "CE28f: resume refuses a --ledger-pin other than the sealed one (still on the branch)"
assert_has "$ERR" "reason=ledger-pin-mismatch" "CE28f: reports ledger-pin-mismatch for another --ledger-pin"
assert_eq "0" "$(count_s3_puts)" "CE28f: 0 PUTs on a pin mismatch"

# 28g (TD-1): a ledger that drops a copied signer -> resume and a fresh seal both die on the first hard-abort
publish_ledger "$LEDGER_J" "$CLA_DIR/cla-minus-one.json" >/dev/null || fail "CE28g: setup - could not publish the reduced ledger"
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT" --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_seal[@]}" "${tsa_env[@]}"
assert_eq 1 "$RRC" "CE28g: resume dies on a hard-abort at the new pin"
assert_has "$ERR" "reason=actor-not-enrolled index=" "CE28g: resume reports actor-not-enrolled"
assert_lack "$OUT" "provenance-sealed" "CE28g: resume prints no provenance-sealed line"
assert_eq "0" "$(count_s3_puts)" "CE28g: resume 0 PUTs on a hard-abort"
PROV_OUT_HA="$OUT_DIR/hard-abort"
mkdir -p "$PROV_OUT_HA"
SUT_ARGS=(provenance-seal
  --pre-migration-manifest "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  --pre-migration-r2-key "timestamps/2026-12/manifest-12345-1.jsonl"
  --pre-migration-git-sha "deadbeef1234567"
  --out-dir "$PROV_OUT_HA"
  --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_seal[@]}" "${tsa_env[@]}"
assert_eq 1 "$RRC" "CE28g: a fresh seal dies on a hard-abort at the new pin"
assert_has "$ERR" "reason=actor-not-enrolled index=" "CE28g: fresh seal reports actor-not-enrolled"
assert_lack "$OUT" "provenance-sealed" "CE28g: fresh seal prints no provenance-sealed line"
assert_eq "0" "$(count_s3_puts)" "CE28g: fresh seal 0 PUTs on a hard-abort"
for v_args in "" "--frozen-subset"; do
  # shellcheck disable=SC2206
  SUT_ARGS=(verify $v_args --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
  run_sut "${creds_seal[@]}"
  assert_eq 1 "$RRC" "CE28g: verify ${v_args:-strict} dies on a hard-abort"
  assert_has "$ERR" "reason=actor-not-enrolled index=" "CE28g: verify ${v_args:-strict} reports actor-not-enrolled"
  assert_lack "$OUT" "verified" "CE28g: verify ${v_args:-strict} prints no verified line"
done
write_cla_json
publish_ledger "$LEDGER_J" "$CLA_DIR/cla.json" >/dev/null || fail "CE28g: teardown - could not restore the ledger"

# Corrupt remote provenance.jsonl while WORM=409 -> --resume-from MUST fail closed!
printf '{"corrupted":true}\n' > "$R2_STORE/soleur/soleur-cla-evidence/timestamps/migration-13199-p6/provenance.jsonl"
SUT_ARGS=(provenance-seal --resume-from "$PROV_OUT" --ledger-pin "$SEALED_PIN" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_seal[@]}" "${tsa_env[@]}"
assert_eq 1 "$RRC" "CE28b: --resume-from fails closed when WORM-locked remote SHA differs"
assert_has "$ERR" "reason=provenance-worm-mismatch" "CE28b: reports provenance-worm-mismatch"

# ==================================================================================================
echo "--- CE29-CE36: 6-target probe-scope, probe-worm, probe-legacy, 3-key overwrite-doppler ---"
# ==================================================================================================

# CE29: 6-target probe-scope (mixed 401/403 permitted, own 200 control)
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
assert_eq 0 "$RRC" "CE29a: 6-target probe-scope passes with mixed 401/403 and own 200"
assert_has "$OUT" "scope-ok key_prefix=${KID_SOL:0:8}" "CE29a: emits scope-ok"

# CE30: Guard 2 mutation 3 — negative target (soleur-luks-web) returning 200 fails probe-scope!
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["allow"]["f1701111"].append("soleur:soleur-workspaces-luks-header-web")
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-scope --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 1 "$RRC" "CE30: probe-scope fails if negative target soleur-luks-web returns 200"
assert_has "$OUT" "UNEXPECTED-OPEN target=soleur-luks-web code=200" "CE30: names target=soleur-luks-web"

# CE30b: #14331 3rd state bucket — negative target (soleur-tfstate-pr-readable) returning 200 fails probe-scope!
reset_r2
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["allow"]["f1701111"].append("soleur:soleur-terraform-state-pr-readable")
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json"
SUT_ARGS=(probe-scope --staged)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 1 "$RRC" "CE30b: probe-scope fails if negative target soleur-tfstate-pr-readable returns 200"
assert_has "$OUT" "UNEXPECTED-OPEN target=soleur-tfstate-pr-readable code=200" "CE30b: names target=soleur-tfstate-pr-readable"

# CE31: probe-worm auto-selects first canonical key internally (rejects --key flag), passes on 409/403 ObjectLockedByBucketPolicy, fails on 412/200
seed_canonical_legacy
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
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
assert_has "$OUT" "overwritten config=soleur-cla-evidence-prd source=soleur key_prefix=${KID_SOL:0:8} activity_at=" "CE33a: emits overwritten for soleur-cla-evidence/prd with activity_at"
assert_has "$OUT" "overwritten config=prd_cla source=soleur key_prefix=${KID_SOL:0:8} activity_at=" "CE33a: emits overwritten for soleur/prd_cla with activity_at"
order_ok="$(python3 -c '
import json, pathlib, sys
st = json.loads(pathlib.Path(sys.argv[1]).read_text())
def flag(c, f):
    return c[c.index(f) + 1] if f in c and c.index(f) + 1 < len(c) else None
sets = [(flag(c, "-p"), flag(c, "-c"), c[2]) for c in st["calls"] if len(c) >= 3 and c[0] == "secrets" and c[1] == "set"]
keys = ["R2_CLA_EVIDENCE_SECRET", "R2_CLA_EVIDENCE_ACCESS_KEY_ID", "R2_CLA_EVIDENCE_ENDPOINT"]
want = [("soleur-cla-evidence", "prd", k) for k in keys] + [("soleur", "prd_cla", k) for k in keys]
eps = [st["secrets"][f"{pc}/R2_CLA_EVIDENCE_ENDPOINT"] for pc in ("soleur/prd_cla", "soleur-cla-evidence/prd")]
print("yes" if (sets == want and eps == [sys.argv[2]] * 2) else f"no:{sets}:{eps}")
' "$DOP_STORE/state.json" "$SOLEUR_ENDPOINT")"
assert_eq "yes" "$order_ok" "CE33a: soleur-cla-evidence/prd first, then soleur/prd_cla, each 3-key secret-first, both on the Soleur endpoint"
assert_zero_canary_leaks "$OUT$ERR" "CE33a"

# CE33b: Idempotent retry -> activity=unchanged
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 0 "$RRC" "CE33b: idempotent overwrite-doppler exits 0"
assert_has "$OUT" "overwritten config=soleur-cla-evidence-prd source=soleur key_prefix=${KID_SOL:0:8} activity=unchanged" "CE33b: soleur-cla-evidence/prd unchanged"
assert_has "$OUT" "overwritten config=prd_cla source=soleur key_prefix=${KID_SOL:0:8} activity=unchanged" "CE33b: soleur/prd_cla unchanged"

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
for af_case in "exit 0 soleur-cla-evidence-prd" "garbage 0 soleur-cla-evidence-prd" "exit 1 prd_cla" "garbage 1 prd_cla"; do
  read -r af_mode af_skip af_label <<<"$af_case"
  reset_doppler
  set_activity_fail "$af_mode" "$af_skip"
  SUT_ARGS=(overwrite-doppler)
  run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
  assert_eq 2 "$RRC" "CE33c: pre-write activity lookup failure ($af_mode, $af_label) aborts"
  assert_has "$ERR" "reason=activity-lookup-failed config=$af_label" "CE33c: reports activity-lookup-failed for the config whose preflight failed ($af_mode, $af_label)"
  assert_eq "0" "$(count_doppler_sets)" "CE33c: zero Doppler writes to EITHER config when a preflight lookup fails ($af_mode, $af_label)"
  assert_lack "$OUT" "overwritten" "CE33c: never prints overwritten ($af_mode, $af_label)"
  assert_lack "$ERR" "keys_written=" "CE33c: pre-write failure never claims keys were written ($af_mode, $af_label)"
  assert_zero_canary_leaks "$OUT$ERR" "CE33c-$af_mode-$af_label"
done

# Post-write lookup failure (pre-write succeeds) also fails closed instead of certifying a stale activity_at
# Lookup order: preflight soleur-cla-evidence/prd, preflight soleur/prd_cla, then each config's post-write lookup.
reset_doppler
set_activity_fail exit 2
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d: post-write activity lookup failure aborts"
assert_has "$ERR" "error reason=activity-lookup-failed-after-write config=soleur-cla-evidence-prd keys_written=3 readback=ok live_config=soleur-cla-evidence-prd" \
  "CE33d: post-write lookup failure says all three keys WERE written, read back, and which config is live"
assert_eq "3" "$(count_doppler_sets)" "CE33d: the three Doppler writes did happen before the lookup failed, and prd_cla was not touched"
assert_lack "$OUT" "activity_at=" "CE33d: no activity_at certified when the post lookup fails"
assert_lack "$ERR" "SOLEUR_OUTPUT_REFUSED" "CE33d: after-write tokens pass the closed-grammar allowlist"

# Seeds the three keys of one allowlisted config: seed_cfg <project/config> <key-id> <secret> <endpoint>
seed_cfg() {
  python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
for k, v in zip(["R2_CLA_EVIDENCE_ACCESS_KEY_ID", "R2_CLA_EVIDENCE_SECRET", "R2_CLA_EVIDENCE_ENDPOINT"], sys.argv[3:6]):
    d["secrets"][sys.argv[2] + "/" + k] = v
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json" "$1" "$2" "$3" "$4"
}

# CE33d-ep (TDF4-3): endpoint already on Soleur, so only 2 keys are written. Pins the keys_written arithmetic
# (a constant 3, or a dropped w_ep accumulator, reds this row; CE33d alone only sees the all-changed point).
reset_doppler
seed_cfg soleur-cla-evidence/prd "$KID_LEG_OLD" "$SEC_LEG_OLD" "$SOLEUR_ENDPOINT"
set_activity_fail exit 2
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d-ep: post-write activity lookup failure aborts (endpoint unchanged)"
assert_has "$ERR" "error reason=activity-lookup-failed-after-write config=soleur-cla-evidence-prd keys_written=2 readback=ok live_config=soleur-cla-evidence-prd" \
  "CE33d-ep: reports keys_written=2 when the endpoint was already on Soleur"
assert_eq "2" "$(count_doppler_sets)" "CE33d-ep: exactly the two changed keys were written"
assert_lack "$ERR" "SOLEUR_OUTPUT_REFUSED" "CE33d-ep: keys_written=2 passes the closed-grammar allowlist"

# CE33d-only-ep (TDF5-1): keys already Soleur, only the endpoint is stale (the resume path after a partial
# write). Exactly one key is written, so the post-write failure must report keys_written=1, not the pre-write reason.
reset_doppler
seed_cfg soleur-cla-evidence/prd "$KID_SOL" "$SEC_SOL" "$LEGACY_ENDPOINT"
set_activity_fail exit 2
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d-only-ep: post-write activity lookup failure aborts (endpoint-only write)"
assert_has "$ERR" "error reason=activity-lookup-failed-after-write config=soleur-cla-evidence-prd keys_written=1 readback=ok live_config=soleur-cla-evidence-prd" \
  "CE33d-only-ep: reports keys_written=1 after an endpoint-only write"
assert_eq "1" "$(count_doppler_sets)" "CE33d-only-ep: exactly the endpoint key was written"

# CE33d-none (FR2-CQA-4 / FR2-PR2): all three keys already hold the staged values, so nothing is written. A
# failed lookup after the readback must report the pre-write reason, never "after-write keys_written=0".
reset_doppler
seed_cfg soleur-cla-evidence/prd "$KID_SOL" "$SEC_SOL" "$SOLEUR_ENDPOINT"
set_activity_fail exit 2
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE33d-none: no-change post lookup failure aborts"
assert_has "$ERR" "error reason=activity-lookup-failed config=soleur-cla-evidence-prd" "CE33d-none: reports the pre-write reason"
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
assert_has "$ERR" "config=prd_cla written=R2_CLA_EVIDENCE_SECRET live_config=soleur-cla-evidence-prd" "CE34a: names the partial config, its written key, and the config already live"
assert_has "$OUT" "overwritten config=soleur-cla-evidence-prd" "CE34a: the first config finished before the second failed"
assert_zero_canary_leaks "$OUT$ERR" "CE34a"

# CE34c: a failure inside the FIRST config leaves soleur/prd_cla untouched and claims no live config
reset_doppler
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["fail_on"] = "prd:R2_CLA_EVIDENCE_ACCESS_KEY_ID"
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json"
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE34c: partial fail inside soleur-cla-evidence/prd exits 2"
assert_has "$ERR" "reason=write-key-id-failed config=soleur-cla-evidence-prd written=R2_CLA_EVIDENCE_SECRET" "CE34c: names the first config"
assert_lack "$ERR" "live_config=" "CE34c: no config is claimed live"
assert_lack "$OUT" "overwritten" "CE34c: never prints overwritten"
prd_cla_kid="$(python3 -c 'import json, pathlib, sys; print(json.loads(pathlib.Path(sys.argv[1]).read_text())["secrets"]["soleur/prd_cla/R2_CLA_EVIDENCE_ACCESS_KEY_ID"])' "$DOP_STORE/state.json")"
assert_eq "$KID_LEG_OLD" "$prd_cla_kid" "CE34c: soleur/prd_cla still holds the legacy pair"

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
assert_has "$ERR" "written=R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ACCESS_KEY_ID live_config=soleur-cla-evidence-prd" "CE34b: emits 2-key written= sentinel and the live config"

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

# CE35b: cross-PROJECT collision: a soleur-project event must not satisfy the soleur-cla-evidence/prd check
reset_doppler
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["emit_activity_project"] = "soleur"
p.write_text(json.dumps(d))
' "$DOP_STORE/state.json"
SUT_ARGS=(overwrite-doppler)
run_sut P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
assert_eq 2 "$RRC" "CE35b: rejects an event logged under another project"
assert_has "$ERR" "reason=activity-missing config=soleur-cla-evidence-prd" "CE35b: reports activity-missing for soleur-cla-evidence/prd"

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
assert_has "$OUT" "overwritten config=soleur-cla-evidence-prd source=legacy key_prefix=${KID_LEG_RESTORE:0:8}" "CE36b: restores the second writer's config too"
assert_zero_canary_leaks "$OUT$ERR" "CE36b"
restored_ep="$(python3 -c 'import json, pathlib, sys; print(json.loads(pathlib.Path(sys.argv[1]).read_text())["secrets"]["soleur/prd_cla/R2_CLA_EVIDENCE_ENDPOINT"])' "$DOP_STORE/state.json")"
assert_eq "$LEGACY_ENDPOINT" "$restored_ep" "CE36b: restored R2_CLA_EVIDENCE_ENDPOINT to legacy host"

# ==================================================================================================
echo "--- CE38-CE44: #14361 per-organisation ledger, excluded class, pins, second-writer labels ---"
# ==================================================================================================

SA_PHRASE="I have read the CLA Document and I hereby sign the CLA"
creds_ro=(P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO")
creds_rw=(P6_CLA_SOLEUR_ACCESS_KEY_ID="$KID_SOL" P6_CLA_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL"
  P6_CLA_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_RO" P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_RO")

# CE38: each record's ledger is chosen by the owner of pr_of_record.repo, case-insensitively
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 6650001 "$SA_PHRASE" sa-signer 6660001 "Soleur-ai/soleur-benchmark")" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 0 "$RRC" "CE38a: a Soleur-ai record (mixed case) classifies against the soleur-ai ledger"
assert_has "$OUT" "signer_count=5 excluded_count=0 hard_abort_count=0" "CE38a: 4 jikig-ai signers plus 1 soleur-ai signer"
assert_lack "$OUT$ERR" "6660001" "CE38a: zero soleur-ai actor id leak"

# 38b: an actor enrolled only in the OTHER organisation's ledger hard-aborts
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 5550001 "$SA_PHRASE" "$CANARY_LOGIN" "$CANARY_ID" "soleur-ai/soleur-benchmark")" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 1 "$RRC" "CE38b: an actor enrolled only in the jikig-ai ledger hard-aborts on a soleur-ai record"
assert_has "$OUT" "hard_abort_count=1" "CE38b: hard_abort_count=1"
assert_has "$OUT" "hard-abort reason=actor-not-enrolled index=" "CE38b: names actor-not-enrolled"
assert_zero_canary_leaks "$OUT$ERR" "CE38b"

# 38c/d: an owner outside the two organisations, or a repo string that is not owner/name, hard-aborts
for bad_repo in "evil-org/soleur" "soleur-ai" "soleur-ai/" "/soleur" "soleur-ai/a/b" "jikig-ai evil/x"; do
  seed_canonical_legacy
  seed_sig_json legacy "$(mk_sig 6650001 "$SA_PHRASE" sa-signer 6660001 "$bad_repo")" >/dev/null
  SUT_ARGS=(classify-signers --staged)
  run_sut "${creds_ro[@]}"
  assert_eq 1 "$RRC" "CE38c: pr_of_record.repo '$bad_repo' hard-aborts"
  assert_has "$OUT" "hard-abort reason=unknown-ledger-owner index=" "CE38c: '$bad_repo' is unknown-ledger-owner"
done

# 38e: copy hard-aborts on the first hard-abort record, before any PUT
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 6650001 "$SA_PHRASE" sa-signer 6660001 "evil-org/soleur")" >/dev/null
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE38e: copy hard-aborts on an unknown ledger owner"
assert_has "$ERR" "reason=unknown-ledger-owner" "CE38e: copy names unknown-ledger-owner"
assert_eq "0" "$(count_s3_puts)" "CE38e: 0 PUTs on a hard-abort"

# CE39: the excluded class (CLO C4): enrolled actor, comment not in the ledger, no sign phrase
seed_canonical_legacy
EX_KEY="$(seed_sig_json legacy "$(mk_sig 6659999 "Thanks, LGTM" sa-signer 6660001 "Soleur-ai/soleur-benchmark")")"
EX_MANIFEST="$(excl_manifest "$EX_KEY")"
assert_ne "$EXCL_EMPTY" "$EX_MANIFEST" "CE39: setup - the one-record exclusion manifest differs from the empty one"
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 0 "$RRC" "CE39a: an excluded record alone does not fail classify-signers"
assert_has "$OUT" "signer_count=4 excluded_count=1 hard_abort_count=0" "CE39a: counts the record as excluded"
assert_has "$OUT" "exclusion_manifest=$EX_MANIFEST" "CE39a: prints the v1 exclusion manifest of the excluded set"
assert_lack "$OUT$ERR" "${EX_KEY#signatures/}" "CE39a: the excluded record's key is never printed"

# 39b: copy refuses a stale acknowledgement before any PUT
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE39b: copy refuses an exclusion manifest that does not match"
assert_has "$ERR" "reason=exclusion-manifest-differ" "CE39b: reports exclusion-manifest-differ"
assert_eq "0" "$(count_s3_puts)" "CE39b: 0 PUTs on a manifest mismatch"

# 39c: copy with the matching acknowledgement copies every other key and never the excluded one
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EX_MANIFEST")
run_sut "${creds_rw[@]}"
assert_eq 0 "$RRC" "CE39c: copy succeeds with the matching exclusion manifest"
assert_has "$OUT" "copied mode=initial count=8 excluded_count=1 copied_count=8 skipped_count=0 probe_count=1" "CE39c: 8 copied, 1 excluded"
assert_eq "8" "$(count_s3_puts)" "CE39c: exactly 8 PUTs"
if [[ -e "$R2_STORE/soleur/soleur-cla-evidence/$EX_KEY" ]]; then
  fail "CE39c: the excluded record must never reach the Soleur bucket"
else
  pass
fi
EX_RECEIPT="$(grep -oE ' manifest=[0-9a-f]{64}' <<<"$OUT" | tail -n 1 | cut -d= -f2 || true)"
assert_ne "" "$EX_RECEIPT" "CE39c: captured the copied-set manifest"

# 39d: strict-equal verify accepts legacy minus the exclusion set, and checks the manifest
SUT_ARGS=(verify --receipt-manifest "$EX_RECEIPT" --ledger-pin "$(cur_pin)" --exclusion-manifest "$EX_MANIFEST")
run_sut "${creds_rw[@]}"
assert_eq 0 "$RRC" "CE39d: verify --strict-equal passes on legacy minus the exclusion set"
assert_has "$OUT" "verified mode=strict-equal count=8 excluded_count=1 extra_count=0 probe_count=1 manifest=$EX_RECEIPT exclusion_manifest=$EX_MANIFEST signer_check=on" "CE39d: copy's manifest= equals verify's"
SUT_ARGS=(verify --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE39d: verify refuses a mismatched exclusion manifest"
assert_has "$ERR" "reason=exclusion-manifest-differ" "CE39d: reports exclusion-manifest-differ"
for v_mode in "" "--frozen-subset"; do
  # 39e: an excluded key found on Soleur is refused in both modes
  cp "$R2_STORE/legacy/soleur-cla-evidence/$EX_KEY" "$R2_STORE/soleur/soleur-cla-evidence/$EX_KEY"
  # shellcheck disable=SC2206
  SUT_ARGS=(verify $v_mode --ledger-pin "$(cur_pin)" --exclusion-manifest "$EX_MANIFEST")
  run_sut "${creds_rw[@]}"
  assert_eq 1 "$RRC" "CE39e: verify ${v_mode:-strict-equal} refuses an excluded key on Soleur"
  assert_has "$ERR" "reason=excluded-key-present" "CE39e: ${v_mode:-strict-equal} reports excluded-key-present"
  rm -f "$R2_STORE/soleur/soleur-cla-evidence/$EX_KEY"
done

# 39f: provenance carries a hash-only row for the excluded record (CLO R7)
PROV_EX="$OUT_DIR/excluded"
mkdir -p "$PROV_EX"
SUT_ARGS=(provenance-seal
  --pre-migration-manifest "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  --pre-migration-r2-key "timestamps/2026-12/manifest-12345-1.jsonl"
  --pre-migration-git-sha "deadbeef1234567"
  --out-dir "$PROV_EX"
  --ledger-pin "$(cur_pin)" --exclusion-manifest "$EX_MANIFEST")
run_sut "${creds_rw[@]}" R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt"
assert_eq 0 "$RRC" "CE39f: provenance-seal succeeds with an exclusion"
assert_has "$OUT" "provenance-sealed count=8 excluded_count=1" "CE39f: seals 8 copied and 1 excluded"
prov_shape="$(python3 -c '
import json, pathlib, sys
rows = [json.loads(l) for l in pathlib.Path(sys.argv[1]).read_text().splitlines()]
cop = [r for r in rows if r.get("disposition") == "copied"]
exc = [r for r in rows if r.get("disposition") == "excluded"]
ok = (len(rows) == 10 and len(cop) == 8 and len(exc) == 1
      and rows[0] == {"disposition": "ledger_pin", "ledger_pin": sys.argv[4]}
      and all(sorted(r) == ["disposition", "key_sha256", "sha256"] for r in exc)
      and exc[0]["key_sha256"] == sys.argv[2] and exc[0]["sha256"] == sys.argv[3]
      and [r["index"] for r in cop] == list(range(1, 9))
      and rows[-1]["disposition"] == "excluded")
print("ok" if ok else "bad:" + json.dumps(exc))
' "$PROV_EX/provenance.jsonl" "$(printf '%s' "$EX_KEY" | /usr/bin/sha256sum | /usr/bin/awk '{print $1}')" "$(basename "$EX_KEY" .json)" "$(cur_pin)")"
assert_eq "ok" "$prov_shape" "CE39f: ledger_pin row first, excluded row is disposition+key_sha256+sha256 only, after 8 indexed copied rows"
assert_zero_canary_leaks "$(cat "$PROV_EX/provenance.jsonl")" "CE39f-provenance"

# CE40: CLO C2: an exact ledger match whose body lacks the phrase is a signer only with a phrase-bearing sibling
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 5550004 "edited: see above" preexisted-signer 8880004 "jikig-ai/soleur")" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 0 "$RRC" "CE40a: exact match without the phrase but with a phrase-bearing sibling is a signer"
assert_has "$OUT" "signer_count=5 excluded_count=0 hard_abort_count=0" "CE40a: counted as a signer"
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 5550002 "edited: see above" degraded-signer 8880002 "jikig-ai/soleur")" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 1 "$RRC" "CE40b: exact match without the phrase and no phrase-bearing sibling hard-aborts"
assert_has "$OUT" "hard-abort reason=signer-hard-abort index=" "CE40b: names signer-hard-abort"
# 40c: C3, an enrolled actor's re-sign comment (not in the ledger, phrase present) is a signer
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 6651234 "$SA_PHRASE" sa-signer 6660001 "soleur-ai/soleur-benchmark")" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 0 "$RRC" "CE40c: a re-sign comment of an enrolled actor is a signer"
assert_has "$OUT" "signer_count=5 excluded_count=0 hard_abort_count=0" "CE40c: counted as a signer"
# 40d: C1, an exact match with a null body (live-degraded) on the soleur-ai ledger is a signer
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 6650001 __null__ sa-signer 6660001 "soleur-ai/soleur-benchmark")" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 0 "$RRC" "CE40d: an exact soleur-ai match with a null body is a signer"
assert_has "$OUT" "signer_count=5 excluded_count=0 hard_abort_count=0" "CE40d: counted as a signer"

# 40e (R13, CLO C5): an enrolled actor, comment not in the ledger, null body -> hard-abort phrase-unknown,
# counted by classify-signers, and copy dies on it before any PUT
seed_canonical_legacy
seed_sig_json legacy "$(mk_sig 6651235 __null__ sa-signer 6660001 "soleur-ai/soleur-benchmark")" >/dev/null
SUT_ARGS=(classify-signers --staged)
run_sut "${creds_ro[@]}"
assert_eq 1 "$RRC" "CE40e: a null body with a comment not in the ledger fails classify-signers"
assert_has "$OUT" "signer_count=4 excluded_count=0 hard_abort_count=1" "CE40e: counted as a hard-abort, not excluded"
assert_has "$OUT" "hard-abort reason=phrase-unknown index=" "CE40e: names phrase-unknown"
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE40e: copy dies on phrase-unknown"
assert_has "$ERR" "reason=phrase-unknown index=" "CE40e: copy reports phrase-unknown"
assert_eq "0" "$(count_s3_puts)" "CE40e: 0 PUTs on phrase-unknown"

# CE41: the classifier fails closed. No data path can make the validated jq fail, so the fallback that turned a
# jq error into a verdict is pinned absent and the closed verdict mapping is pinned present.
if grep -qE 'echo "non-signer"|non-signer' "$SUT"; then
  fail "CE41: the non-signer fallback verdict must be gone"
else
  pass
fi
assert_has "$(cat "$SUT")" "reason=classifier-error" "CE41: classifier errors die with reason=classifier-error"

# CE42: copy requires both acknowledgements, and refuses a pin that is off the branch before any PUT
seed_canonical_legacy
for c_args in "--exclusion-manifest $EXCL_EMPTY" "--ledger-pin $(cur_pin)" "--ledger-pin $(cur_pin) --exclusion-manifest $EXCL_EMPTY --prior-ledger-pin $(cur_pin)" "--ledger-pin $(cur_pin) --exclusion-manifest nothex"; do
  # shellcheck disable=SC2206
  SUT_ARGS=(copy $c_args)
  run_sut "${creds_rw[@]}"
  assert_eq 2 "$RRC" "CE42a: copy usage error ($c_args)"
  assert_eq "0" "$(count_s3_puts)" "CE42a: 0 PUTs on a usage error ($c_args)"
done
SUT_ARGS=(copy --ledger-pin "jikig-ai@0123456789abcdef0123456789abcdef01234567,soleur-ai@$(ledger_tip "$LEDGER_S")" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE42b: copy refuses a pin that is not on the branch"
assert_has "$ERR" "reason=ledger-pin-not-on-branch" "CE42b: reports ledger-pin-not-on-branch"
assert_eq "0" "$(count_s3_puts)" "CE42b: 0 PUTs on an off-branch pin"
# TD-2: real off-branch commits (the other organisation's ledger tip), each owner side, on copy, verify and a
# fresh provenance-seal
mkdir -p "$OUT_DIR/xo-seal"
for xo_pin in "jikig-ai@$(ledger_tip "$LEDGER_S"),soleur-ai@$(ledger_tip "$LEDGER_S")" \
  "jikig-ai@$(ledger_tip "$LEDGER_J"),soleur-ai@$(ledger_tip "$LEDGER_J")"; do
  for xo_mode in copy verify seal; do
    case "$xo_mode" in
      copy) SUT_ARGS=(copy --ledger-pin "$xo_pin" --exclusion-manifest "$EXCL_EMPTY") ;;
      verify) SUT_ARGS=(verify --frozen-subset --ledger-pin "$xo_pin" --exclusion-manifest "$EXCL_EMPTY") ;;
      seal) SUT_ARGS=(provenance-seal --pre-migration-manifest "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        --pre-migration-r2-key "timestamps/2026-12/manifest-12345-1.jsonl" --pre-migration-git-sha "deadbeef1234567"
        --out-dir "$OUT_DIR/xo-seal" --ledger-pin "$xo_pin" --exclusion-manifest "$EXCL_EMPTY") ;;
    esac
    rm -f "$R2_STORE/requests.jsonl"
    run_sut "${creds_rw[@]}" R2_CLA_MOVE_FREETSA_CA="$TSA_DIR/cacert.pem" R2_CLA_MOVE_FREETSA_TSA="$TSA_DIR/tsa.crt"
    assert_eq 1 "$RRC" "CE42b-TD2: $xo_mode refuses a cross-owner pin (${xo_pin:0:20})"
    assert_has "$ERR" "reason=ledger-pin-not-on-branch" "CE42b-TD2: $xo_mode reports ledger-pin-not-on-branch (${xo_pin:0:20})"
    assert_eq "0" "$(count_s3_puts)" "CE42b-TD2: $xo_mode 0 PUTs (${xo_pin:0:20})"
  done
done

# CE43: copy --delta pin monotonicity, classification regression and exclusion flips (CTO R2)
seed_canonical_legacy
# R13: the excluded record has a body without the phrase (C4); a null body here would be phrase-unknown. Its
# phrase-bearing sibling (same actor:comment, a C3 signer at P1) is what lets the record flip to a signer (C2)
# once 43c enrols the comment.
EXD_KEY="$(seed_sig_json legacy "$(mk_sig 6659999 "Thanks, LGTM" sa-signer 6660001 "Soleur-ai/soleur-benchmark")")"
seed_sig_json legacy "$(mk_sig 6659999 "$SA_PHRASE" sa-signer 6660001 "Soleur-ai/soleur-benchmark")" >/dev/null
EXD_MANIFEST="$(excl_manifest "$EXD_KEY")"
P1="$(cur_pin)"
SUT_ARGS=(copy --ledger-pin "$P1" --exclusion-manifest "$EXD_MANIFEST")
run_sut "${creds_rw[@]}"
assert_eq 0 "$RRC" "CE43-setup: initial copy at P1 with one excluded (C4) record"
assert_has "$OUT" "ledger_pin=$P1" "CE43-setup: copy echoes the pin it classified at"

# 43a: the jikig-ai ledger drops a signer whose record is already on Soleur -> classification-regressed
/usr/bin/jq 'del(.signedContributors[1])' "$CLA_DIR/cla.json" > "$CLA_DIR/cla-minus-degraded.json"
publish_ledger "$LEDGER_J" "$CLA_DIR/cla-minus-degraded.json" >/dev/null || fail "CE43a: setup - could not publish the reduced ledger"
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(copy --delta --ledger-pin "$(cur_pin)" --prior-ledger-pin "$P1" --exclusion-manifest "$EXD_MANIFEST")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE43a: delta refuses a record on Soleur that is no longer a signer"
assert_has "$ERR" "reason=classification-regressed" "CE43a: reports classification-regressed"
assert_eq "0" "$(count_s3_puts)" "CE43a: 0 PUTs on a classification regression"
write_cla_json

# 43b: a newer pin with the same content is a no-op delta
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(copy --delta --ledger-pin "$(cur_pin)" --prior-ledger-pin "$P1" --exclusion-manifest "$EXD_MANIFEST")
run_sut "${creds_rw[@]}"
assert_eq 0 "$RRC" "CE43b: delta at a newer, content-equal pin succeeds"
assert_has "$OUT" "copied mode=delta count=9 excluded_count=1 copied_count=0 skipped_count=9" "CE43b: skips all 9, copies nothing"
assert_eq "0" "$(count_s3_puts)" "CE43b: 0 PUTs"

# 43c: the soleur-ai ledger enrols the excluded comment -> excluded at P1, signer now -> exclusion-flipped
/usr/bin/jq '.signedContributors += [{"name":"sa-signer","id":6660001,"comment_id":6659999,"created_at":"2026-12-12T00:00:00Z","repoId":1199900001,"pullRequestNo":12}]' \
  "$CLA_DIR/sa-cla.json" > "$CLA_DIR/sa-cla-plus.json"
publish_ledger "$LEDGER_S" "$CLA_DIR/sa-cla-plus.json" >/dev/null || fail "CE43c: setup - could not publish the extended soleur-ai ledger"
P2="$(cur_pin)"
rm -f "$R2_STORE/requests.jsonl"
SUT_ARGS=(copy --delta --ledger-pin "$P2" --prior-ledger-pin "$P1" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE43c: delta refuses an excluded record that became a signer"
assert_has "$ERR" "reason=exclusion-flipped" "CE43c: reports exclusion-flipped"
assert_eq "0" "$(count_s3_puts)" "CE43c: 0 PUTs on an exclusion flip"

# 43d: a prior pin that is not an ancestor of the new pin -> ledger-pin-regressed
SUT_ARGS=(copy --delta --ledger-pin "$P1" --prior-ledger-pin "$P2" --exclusion-manifest "$EXD_MANIFEST")
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE43d: delta refuses a new pin older than the prior pin"
assert_has "$ERR" "reason=ledger-pin-regressed" "CE43d: reports ledger-pin-regressed"
assert_eq "0" "$(count_s3_puts)" "CE43d: 0 PUTs on a regressed pin"
SUT_ARGS=(copy --delta --ledger-pin "$P1" --exclusion-manifest "$EXD_MANIFEST")
run_sut "${creds_rw[@]}"
assert_eq 2 "$RRC" "CE43d: --delta without --prior-ledger-pin is a usage error"
publish_ledger "$LEDGER_S" "$CLA_DIR/sa-cla.json" >/dev/null || fail "CE43: teardown - could not restore the soleur-ai ledger"

# CE44: live probe-scope names the config it ran under, and refuses an unidentified one
reset_r2
SUT_ARGS=(probe-scope)
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" DOPPLER_PROJECT=soleur-cla-evidence DOPPLER_CONFIG=prd
assert_eq 0 "$RRC" "CE44a: live probe-scope passes under soleur-cla-evidence/prd"
assert_has "$OUT" "scope-ok key_prefix=${KID_SOL:0:8} config=soleur-cla-evidence-prd" "CE44a: labels soleur-cla-evidence-prd"
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL" DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_cla
assert_eq 0 "$RRC" "CE44b: live probe-scope passes under soleur/prd_cla"
assert_has "$OUT" "scope-ok key_prefix=${KID_SOL:0:8} config=prd_cla" "CE44b: labels prd_cla"
run_sut R2_CLA_EVIDENCE_ACCESS_KEY_ID="$KID_SOL" R2_CLA_EVIDENCE_SECRET="$SEC_SOL"
assert_eq 2 "$RRC" "CE44c: live probe-scope with no injected config is refused"
assert_has "$ERR" "reason=config-unidentified" "CE44c: reports config-unidentified"

# ==================================================================================================
echo "--- CE45-CE47: ledger git hardening (SS-1), subshell die (GHA-1/2), PUT call-site sentinel (SE-3) ---"
# ==================================================================================================

# CE45 (SS-1): ledger git calls read no global/system config, honour no replace ref, and refuse a repo-local
# config that could redirect the ledger. A rewrite that touches neither ledger source (this repo's own
# git@github.com: -> https://github.com/) is not a redirect and passes.
seed_canonical_legacy
publish_ledger "$LEDGER_J" "$CLA_DIR/cla.json" >/dev/null || fail "CE45: setup - could not publish the ledger"
ss1_run() {
  SUT_ARGS=(classify-signers --staged)
  run_sut "${creds_ro[@]}"
}
ss1_unsafe() {
  local label="$1"
  ss1_run
  assert_eq 2 "$RRC" "CE45: refuses $label"
  assert_has "$ERR" "reason=ledger-git-config-unsafe" "CE45: reports ledger-git-config-unsafe ($label)"
  assert_lack "$OUT" "classified" "CE45: classifies nothing ($label)"
}
# (first, so both ledger tips are in the hermetic object DB for the replace-ref row below)
herm_git config url.https://github.com/.insteadOf git@github.com: || fail "CE45: setup - benign insteadOf"
ss1_run
assert_eq 0 "$RRC" "CE45: a rewrite that touches neither ledger source is not refused"
assert_has "$OUT" "signer_count=4 excluded_count=0 hard_abort_count=0" "CE45: and classifies normally"
herm_git config --remove-section url.https://github.com/ || fail "CE45: teardown - benign insteadOf"
herm_git config "url.${LEDGER_S}.insteadOf" "$LEDGER_J" || fail "CE45: setup - insteadOf"
ss1_unsafe "an insteadOf that rewrites the jikig-ai ledger source"
herm_git config --unset-all "url.${LEDGER_S}.insteadOf" || fail "CE45: teardown - insteadOf"
herm_git config "url.${LEDGER_J}.pushInsteadOf" "$LEDGER_S" || fail "CE45: setup - pushInsteadOf"
herm_git config "url.${LEDGER_J}.insteadOf" "$LEDGER_S" || fail "CE45: setup - insteadOf soleur-ai"
ss1_unsafe "an insteadOf that rewrites the soleur-ai ledger source"
herm_git config --remove-section "url.${LEDGER_J}" || fail "CE45: teardown - url section"
herm_git config http.sslCAInfo "$SUITE_ROOT/no-such-ca.pem" || fail "CE45: setup - http key"
ss1_unsafe "a repo-local http.* key"
herm_git config --unset http.sslCAInfo || fail "CE45: teardown - http key"
herm_git update-ref "refs/replace/$(ledger_tip "$LEDGER_J")" "$(ledger_tip "$LEDGER_S")" || fail "CE45: setup - replace ref"
ss1_unsafe "a refs/replace ref"
herm_git update-ref -d "refs/replace/$(ledger_tip "$LEDGER_J")" || fail "CE45: teardown - replace ref"
# SV-1: a remote's proxy (any remote) and any key of a remote named as a ledger source; http.<url>.* keys
herm_git config remote.origin.proxy "http://127.0.0.1:9" || fail "CE45: setup - remote proxy"
ss1_unsafe "a remote.<name>.proxy key"
herm_git config --remove-section remote.origin || fail "CE45: teardown - remote proxy"
herm_git config "remote.${LEDGER_J}.fetch" "+refs/heads/*:refs/remotes/x/*" || fail "CE45: setup - ledger-named remote"
ss1_unsafe "a remote section named as a ledger source"
herm_git config --remove-section "remote.${LEDGER_J}" || fail "CE45: teardown - ledger-named remote"
herm_git config "http.https://github.com/.sslVerify" false || fail "CE45: setup - http.<url> key"
ss1_unsafe "an http.<url>.* key"
herm_git config --remove-section "http.https://github.com/" || fail "CE45: teardown - http.<url> key"
# SV-2: a legacy grafts file in the checkout's git dir
HERM_GRAFTS="$HERM_REPO/.git/info/grafts"
assert_fixture_dir "$HERM_REPO/.git"
mkdir -p "$HERM_REPO/.git/info"
printf '%s %s\n' "$(ledger_tip "$LEDGER_J")" "$(ledger_tip "$LEDGER_S")" > "$HERM_GRAFTS"
ss1_unsafe "an info/grafts file"
rm -f "$HERM_GRAFTS"
# A global (HOME) config redirect is not read at all
assert_fixture_dir "$SUITE_ROOT"
if [[ -e "$SUITE_ROOT/.gitconfig" ]]; then
  fail "CE45: setup - $SUITE_ROOT/.gitconfig already exists"
else
  printf '[url "%s"]\n\tinsteadOf = %s\n' "$LEDGER_S" "$LEDGER_J" > "$SUITE_ROOT/.gitconfig"
  ss1_run
  assert_eq 0 "$RRC" "CE45: a HOME .gitconfig redirect is not read by the ledger fetch"
  assert_has "$OUT" "signer_count=4 excluded_count=0 hard_abort_count=0" "CE45: classifies against the real ledger"
  rm -f "$SUITE_ROOT/.gitconfig"
fi
herm_has_replace="$(herm_git for-each-ref refs/replace)"
assert_eq "" "$herm_has_replace" "CE45: teardown left no replace ref"

# CE45-DIG2: a ledger entry whose comment_id is not a non-negative integer is an invalid ledger (it would
# otherwise never exact-match and silently demote a C1 signer to excluded)
/usr/bin/jq '.signedContributors[1].comment_id |= tostring' "$CLA_DIR/cla.json" > "$CLA_DIR/cla-strcid.json"
publish_ledger "$LEDGER_J" "$CLA_DIR/cla-strcid.json" >/dev/null || fail "CE45-DIG2: setup - could not publish"
ss1_run
assert_eq 1 "$RRC" "CE45-DIG2: a string comment_id in the ledger is refused"
assert_has "$ERR" "reason=cla-ledger-invalid" "CE45-DIG2: reports cla-ledger-invalid"
publish_ledger "$LEDGER_J" "$CLA_DIR/cla.json" >/dev/null || fail "CE45-DIG2: teardown - could not restore"

# CE46 (GHA-1/2): s3_req's dot-segment refusal stops the RUN, even from a caller whose errexit is suppressed,
# and no request is sent. A probe copy of the SUT calls s3_req inside `if` and reports if the parent went on.
DOTSEG_SUT="$HERM_REPO/scripts/r2-dotseg-probe.sh"
# shellcheck disable=SC2016
python3 -c '
import pathlib, sys
src = pathlib.Path(sys.argv[1]).read_text()
anchor = "# --- Dispatch ---"
assert src.count(anchor) == 1
probe = """if [[ "$MODE" == dotseg-probe ]]; then
  init_shm_dir
  SOLEUR_KID="k"; SOLEUR_SEC="s"
  if dotseg_code="$(s3_req "soleur" "soleur" "own" GET "${DOTSEG_PATH}" "$SHM_WORK/d.hdr" "$SHM_WORK/d.out")"; then :; fi
  printf "parent-continued code=%s\\n" "${dotseg_code:-empty}"
  exit 0
fi
"""
pathlib.Path(sys.argv[2]).write_text(src.replace(anchor, probe + anchor))
' "$HERM_SUT" "$DOTSEG_SUT" || fail "CE46: setup - could not build the probe copy"
for dpath in "/signatures/../x.json" "/signatures/./x.json" "/a/.."; do
  rm -f "$R2_STORE/requests.jsonl"
  RUN_SUT_BIN="$DOTSEG_SUT"
  SUT_ARGS=(dotseg-probe)
  run_sut DOTSEG_PATH="$dpath"
  RUN_SUT_BIN=""
  assert_eq 2 "$RRC" "CE46: dot-segment path stops the run ($dpath)"
  assert_has "$ERR" "reason=dot-segment-path" "CE46: reports dot-segment-path ($dpath)"
  assert_lack "$OUT" "parent-continued" "CE46: the parent does not carry on ($dpath)"
  if [[ -s "$R2_STORE/requests.jsonl" ]]; then
    fail "CE46: a request was sent for a dot-segment path ($dpath)"
  else
    pass
  fi
done
rm -f "$DOTSEG_SUT"

# CE47 (SE-3): every Soleur PUT call site sits in an allowlisted function, by function scope (comments stripped).
# put_soleur_with_retry may be called only from do_copy and do_provenance_seal; a literal-PUT s3_req only from
# put_soleur_with_retry and do_probe_worm; and every s3_req call names its method as a literal.
put_site_violations() {
  python3 - "$1" <<'PYS'
import re, sys
allow_helper = {"do_copy", "do_provenance_seal"}
allow_put = {"put_soleur_with_retry", "do_probe_worm"}
fn = None
viol, n_helper, n_put = [], 0, 0
for no, line in enumerate(open(sys.argv[1], encoding="utf-8"), 1):
    if line.lstrip().startswith("#"):
        continue
    m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{", line)
    if m:
        fn = m.group(1)
        continue
    if line.startswith("}"):
        fn = None
        continue
    code = line.split(" # ", 1)[0]
    if re.search(r"(^|[^A-Za-z0-9_])put_soleur_with_retry([^A-Za-z0-9_(]|$)", code):
        n_helper += 1
        if fn not in allow_helper:
            viol.append(f"put_soleur_with_retry@{fn}:{no}")
    for sm in re.finditer(r"(^|[^A-Za-z0-9_])s3_req\s+(.*)", code):
        toks = re.findall(r'"[^"]*"|\S+', sm.group(2))
        meth = toks[3].strip('"') if len(toks) >= 4 else ""
        if meth not in ("GET", "HEAD", "DELETE", "PUT"):
            viol.append(f"s3_req-nonliteral-method@{fn}:{no}")
        elif meth == "PUT":
            n_put += 1
            if fn not in allow_put:
                viol.append(f"s3_req-PUT@{fn}:{no}")
print(f"helper_calls={n_helper} put_sites={n_put}")
for v in viol:
    print(v)
PYS
}
ps_out="$(put_site_violations "$SUT")"
assert_eq "helper_calls=3 put_sites=2" "$ps_out" "CE47: PUT call sites all allowlisted (3 helper calls, 2 PUT sites)"
# Anti-vacuity: an unlisted call site, a PUT outside the helper and a variable method must each red
PS_MUT="$SUITE_ROOT/put-sites-mutant.sh"
assert_fixture_dir "$SUITE_ROOT"
{ cat "$SUT"; printf 'rogue_writer() {\n  put_soleur_with_retry "k" "f" "application/json" "no"\n}\n'; } > "$PS_MUT"
assert_has "$(put_site_violations "$PS_MUT")" "put_soleur_with_retry@rogue_writer:" "CE47: a new unlisted helper call site reds"
# shellcheck disable=SC2016
{ cat "$SUT"; printf 'walk_and_verify_dual_extra() {\n  code="$(s3_req "soleur" "soleur" "own" PUT "/x" "h" "o")"\n}\n'; } > "$PS_MUT"
assert_has "$(put_site_violations "$PS_MUT")" "s3_req-PUT@walk_and_verify_dual_extra:" "CE47: a new unlisted PUT site reds"
# shellcheck disable=SC2016
{ cat "$SUT"; printf 'sneaky() {\n  code="$(s3_req "soleur" "soleur" "own" "$m" "/x" "h" "o")"\n}\n'; } > "$PS_MUT"
assert_has "$(put_site_violations "$PS_MUT")" "s3_req-nonliteral-method@sneaky:" "CE47: a variable method reds"
rm -f "$PS_MUT"

# CE48 (R18): a 412 on a RETRY (the 503 attempt did commit) is resolved by GET + SHA-256: equal bytes count as
# written, other bytes die; a 412 on the first attempt still dies.
set_put_seq() {
  python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["put_status_seq"] = {sys.argv[2]: json.loads(sys.argv[3])}
p.write_text(json.dumps(d))
' "$R2_STORE/policy.json" "$1" "$2"
}
seed_canonical_legacy
set_put_seq "$SIG1_KEY" '["503-commit"]'
SUT_ARGS=(copy --ledger-pin "$(cur_pin)" --exclusion-manifest "$EXCL_EMPTY")
run_sut "${creds_rw[@]}"
assert_eq 0 "$RRC" "CE48a: a retry 412 over the committed equal bytes counts as written"
assert_has "$OUT" "copied mode=initial count=8 excluded_count=0 copied_count=8" "CE48a: all 8 copied"
assert_eq "$(cat "$R2_STORE/legacy/soleur-cla-evidence/$SIG1_KEY" | /usr/bin/sha256sum)" \
  "$(cat "$R2_STORE/soleur/soleur-cla-evidence/$SIG1_KEY" | /usr/bin/sha256sum)" "CE48a: the Soleur object equals the legacy bytes"
seed_canonical_legacy
set_put_seq "$SIG1_KEY" '["503-commit-other"]'
run_sut "${creds_rw[@]}"
assert_eq 1 "$RRC" "CE48b: a retry 412 over different bytes dies"
assert_has "$ERR" "reason=put-retry-precondition-mismatch" "CE48b: reports put-retry-precondition-mismatch"
assert_lack "$OUT" "copied mode=" "CE48b: no copied receipt"
seed_canonical_legacy
set_put_seq "$SIG1_KEY" '[412]'
run_sut "${creds_rw[@]}"
assert_eq 2 "$RRC" "CE48c: a 412 on the first attempt still dies"
assert_has "$ERR" "code=412 reason=put-soleur-failed" "CE48c: reports put-soleur-failed code=412"
reset_r2

# CE49 (SV-4): every reason added by the #14284 review rounds is emitted by the script and routed by name in the
# runbook; the pin-shape refusal has its own reason, not the transport reason ledger-fetch-failed
for rr in ledger-git-config-unsafe hash-invalid ledger-pin-malformed ledger-pin-mismatch put-retry-precondition-mismatch \
  resume-provenance-differ resume-files-invalid phrase-unknown; do
  if grep -qE "reason=(\\\$\\{2:-)?${rr}|hard-abort:${rr}" "$SUT"; then
    pass
  else
    fail "CE49: the script does not emit reason ${rr}"
  fi
  assert_has "$(cat "$RUNBOOK")" "\`${rr}\`" "CE49: the runbook routes ${rr} by name"
done
# shellcheck disable=SC2016
assert_has "$(cat "$SUT")" '[[ "$LEDGER_PIN" =~ $LEDGER_PIN_RE ]] || die 1 "reason=ledger-pin-malformed"' "CE49: the provenance pin-shape refusal has its own reason"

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
# CLA_FLOOR is the measured count, raised in the same edit that added CE30b (#14331 3rd state bucket).
# shellcheck disable=SC2031
cla_ran=$((PASS + FAIL))
CLA_FLOOR=1163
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
