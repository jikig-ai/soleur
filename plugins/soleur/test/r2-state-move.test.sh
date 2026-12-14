#!/usr/bin/env bash
# Guard 2 suite for scripts/r2-state-move.sh (#13199 P3; plan §Guard Contract, Guard 2).
#
# PROPERTY. The wrapper prints `equal` for a limb only when the re-downloaded Soleur object matches
# both the validated first read (or the receipt) and the re-downloaded legacy object; writes the
# destination only when no destination object exists, with a body read after a validated read;
# sends no write to the legacy host; passes a probe only on the expected HTTP class, a sane clock,
# a positive control and the expected key id prefix; deletes the destination only after a fresh
# legacy read shows an equal or newer copy of the same lineage and the destination is unchanged;
# and never puts a credential or an object byte in argv, on disk, in stdout or in stderr.
#
# ASSEMBLY. Every request the wrapper sends goes to a fake R2 (a generated `curl`), selected through
# the R2_STATE_MOVE_TOOLDIR seam, which the wrapper honours only with synthesized fixture
# credentials. The fake accepts only modelled (mode, host, method, key, header set, credential)
# tuples; anything else exits 64 and writes a refusal log that is asserted empty after every run
# (H4). It answers 403 unless the `-K` config channel carries exactly one `user = "<id>:<secret>"`
# line equal to the synthesized pair expected for that host, requires `--aws-sigv4`, models
# If-None-Match on PUT (412 when an object exists), no conditional on DELETE, and does not enforce
# Content-MD5 the way R2 is documented (it checks the value as a test oracle instead, row 11).
# The fake logs argv, the environment NAMES it received and the shape of the config channel
# (never its values: the expected pairs are stored as SHA-256 digests).
#
# Real network is blocked: the suite re-executes itself under `unshare -rn` when that works, else
# under a dead proxy. python3 and jq are required; a missing one FAILS, never skips.
#
# Fixtures are synthesized. The legacy account id and every R2 host are joined at run time from
# pieces, so this file holds no endpoint the shrink census could match
# (plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts).
#
# Mutation seam: R2SM_SUITE_WRAPPER points the suite at a sandbox copy of the wrapper (AC9b, H5).
# shellcheck disable=SC2016  # jq programs are single-quoted on purpose: $a, $i are jq variables
set -euo pipefail

# --- network block (Assembly) --------------------------------------------------------------------
if [[ -z "${R2SM_SUITE_NETBLOCK:-}" ]]; then
  if [[ -x /usr/bin/unshare ]] && /usr/bin/unshare -rn /usr/bin/true 2>/dev/null; then
    exec /usr/bin/unshare -rn /usr/bin/env R2SM_SUITE_NETBLOCK=unshare /usr/bin/bash "$0" "$@"
  fi
  export R2SM_SUITE_NETBLOCK=proxy
  export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9
  export all_proxy=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9
fi

SUITE_ROOT=""
_r2sm_cleanup() {
  [[ -z "${R2SM_SUITE_KEEP:-}" && -n "$SUITE_ROOT" && -d "$SUITE_ROOT" ]] || return 0
  assert_fixture_dir "$SUITE_ROOT"
  rm -rf "$SUITE_ROOT"
}
trap _r2sm_cleanup EXIT

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -P "$SCRIPT_DIR/../../.." && pwd -P)"
# shellcheck source=/dev/null  # test-helpers.sh, resolved from this file's directory at run time
source "$SCRIPT_DIR/test-helpers.sh"

WRAPPER="${R2SM_SUITE_WRAPPER:-$REPO_ROOT/scripts/r2-state-move.sh}"
RUNBOOK="$REPO_ROOT/knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"

echo "=== r2-state-move.sh (Guard 2) ==="

# --- PRE.tools: missing tools fail, never skip -----------------------------------------------------
pre_ok=1
for tool in /usr/bin/python3 /usr/bin/jq /usr/bin/sha256sum /usr/bin/md5sum /usr/bin/tee /usr/bin/base64 /usr/bin/wc /usr/bin/timeout; do
  if [[ ! -x "$tool" ]]; then
    echo "  FAIL: PRE.tools: $tool is missing"
    FAIL=$((FAIL + 1)); pre_ok=0
  fi
done
case "$R2SM_SUITE_NETBLOCK" in
  unshare | proxy) echo "  PASS: PRE.net: real network blocked by $R2SM_SUITE_NETBLOCK"; PASS=$((PASS + 1)) ;;
  *) echo "  FAIL: PRE.net: no network block"; FAIL=$((FAIL + 1)); pre_ok=0 ;;
esac
# PRE.curl: the wrapper reads %header{} (curl 7.84+); an older curl makes every probe fail closed as
# reason=date-unreadable, which is safe but blocks the cutover.
curl_ver="$(/usr/bin/curl --version 2>/dev/null | head -1)" || curl_ver=""
if [[ "$curl_ver" =~ ^curl\ ([0-9]+)\.([0-9]+) ]] && (( 10#${BASH_REMATCH[1]} > 7 || (10#${BASH_REMATCH[1]} == 7 && 10#${BASH_REMATCH[2]} >= 84) )); then
  echo "  PASS: PRE.curl: /usr/bin/curl is 7.84 or later"; PASS=$((PASS + 1))
else
  echo "  FAIL: PRE.curl: /usr/bin/curl is older than 7.84 or unreadable (${curl_ver:0:40})"; FAIL=$((FAIL + 1)); pre_ok=0
fi
if [[ ! -f "$WRAPPER" ]]; then
  echo "  FAIL: PRE.wrapper: $WRAPPER does not exist"
  FAIL=$((FAIL + 1)); pre_ok=0
fi
if [[ "$pre_ok" != 1 ]]; then
  print_results 1
fi

SUITE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/r2sm.XXXXXX")"
FIX="$SUITE_ROOT/fixtures"
assert_fixture_dir "$FIX"
mkdir -p "$FIX"

rand_hex() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }

# --- constants, joined at run time -----------------------------------------------------------------
R2_DOMAIN="r2"".cloudflarestorage"".com"
SOLEUR_ACCT="66d4f93f""7397f196""544e9fe8""4c3557c2"
LEGACY_ACCT="4d5ba6f0""96b2686f""bdd40416""7dd4e125"
SOLEUR_HOSTNAME="$SOLEUR_ACCT.$R2_DOMAIN"
LEGACY_HOSTNAME="$LEGACY_ACCT.$R2_DOMAIN"
BUCKET="soleur-terraform-state-privileged"
KEY="web-platform/git-data-root-key/terraform.tfstate"

# Synthesized pairs. FXSYN is the fixture prefix the wrapper requires before it honours the seam;
# real R2 values are lowercase hex, so they can never carry it.
FXP="FX""SYN"
ID_OLD="${FXP}OLD$(rand_hex 12)"; SEC_OLD="${FXP}$(rand_hex 30)"
ID_NEW="${FXP}NEW$(rand_hex 12)"; SEC_NEW="${FXP}$(rand_hex 30)"
ID_LR="${FXP}LRD$(rand_hex 12)";  SEC_LR="${FXP}$(rand_hex 30)"
# Shaped like a real R2 pair (hex, no fixture prefix), for the seam refusal row.
ID_REALISH="$(rand_hex 16)"; SEC_REALISH="$(rand_hex 32)"
pair_digest() { local d; d="$(printf '%s' "$1:$2" | sha256sum)"; printf '%s' "${d%% *}"; }
H_OLD="$(pair_digest "$ID_OLD" "$SEC_OLD")"
H_NEW="$(pair_digest "$ID_NEW" "$SEC_NEW")"
H_LR="$(pair_digest "$ID_LR" "$SEC_LR")"
CRED_NEEDLES=("$SEC_OLD" "$SEC_NEW" "$SEC_LR" "${ID_OLD:8}" "${ID_NEW:8}" "${ID_LR:8}" "$SEC_REALISH" "${ID_REALISH:8}")

CANARY_PEM="PEMCANARY$(rand_hex 10)"
CANARY_DS="DSCANARY$(rand_hex 10)"
CANARY_ERR="ERRCANARY$(rand_hex 10)"
CANARIES=("$CANARY_PEM" "$CANARY_DS" "$CANARY_ERR")
LIN1="5f0c3a1e-7b2d-4c8e-9a6f-0d1e2f3a4b5c"
LIN2="9e8d7c6b-5a49-4382-a1b0-c9d8e7f6a5b4"

# --- fixtures --------------------------------------------------------------------------------------
# make_state <out> <serial-json> <lineage> [jq filter]: a synthesized state file ending with "\n".
make_state() {
  local out="$1" serial="$2" lineage="$3" filter="${4:-.}"
  assert_fixture_dir "$out"
  jq -n --argjson s "$serial" --arg l "$lineage" --arg pem "$CANARY_PEM" --arg ds "$CANARY_DS" '{
      version: 4, terraform_version: "1.10.5", serial: $s, lineage: $l, outputs: {},
      resources: [
        {mode: "managed", type: "tls_private_key", name: "git_data_root",
         provider: "provider[\"registry.terraform.io/hashicorp/tls\"]",
         instances: [{schema_version: 1, attributes: {algorithm: "ED25519", private_key_pem: $pem, note: "FLIPME"}}]},
        {mode: "managed", type: "doppler_secret", name: "git_data_root_key",
         provider: "provider[\"registry.terraform.io/dopplerhq/doppler\"]",
         instances: [{schema_version: 0, attributes: {value: $ds}}]}
      ],
      check_results: null}' | jq "$filter" >"$out"
}
make_state "$FIX/base.json" 7 "$LIN1"
make_state "$FIX/serial5.json" 5 "$LIN1"
make_state "$FIX/serial8.json" 8 "$LIN1"
make_state "$FIX/serial9.json" 9 "$LIN1"
make_state "$FIX/flipped.json" 7 "$LIN1" '.resources[0].instances[0].attributes.note = "FLIPMF"'
make_state "$FIX/otherlineage9.json" 9 "$LIN2"
make_state "$FIX/otherlineage7.json" 7 "$LIN2"
make_state "$FIX/intruder.json" 3 "$LIN2"
make_state "$FIX/lineage-empty.json" 7 ""
make_state "$FIX/serial-string.json" '"7"' "$LIN1"
make_state "$FIX/no-validator.json" 7 "$LIN1" 'del(.resources[0])'
make_state "$FIX/serial8-nokey.json" 8 "$LIN1" 'del(.resources[0])'
make_state "$FIX/no-instances.json" 7 "$LIN1" '.resources[0].instances = []'
make_state "$FIX/null-pem.json" 7 "$LIN1" '.resources[0].instances[0].attributes.private_key_pem = null'
make_state "$FIX/two-instances.json" 7 "$LIN1" '.resources[0].instances += .resources[0].instances'
assert_fixture_dir "$FIX"
head -c -40 "$FIX/base.json" >"$FIX/truncated.json"
# A jq type error on this file names a prefix of the offending value (the canary): row 31.
jq --arg c "$CANARY_PEM" '.resources = $c' "$FIX/base.json" >"$FIX/resources-string.json"
printf '{"private_key_pem": "%s", "lineage": "%s", "serial": 7,,\n' "$CANARY_PEM" "$LIN1" >"$FIX/not-json.txt"

file_sha() { local d; d="$(sha256sum "$1")"; printf '%s' "${d%% *}"; }
file_md5() { local d; d="$(md5sum "$1")"; printf '%s' "${d%% *}"; }
file_size() { local d; d="$(wc -c <"$1")"; printf '%s' "$((d))"; }
BASE_SHA="$(file_sha "$FIX/base.json")"
BASE_MD5="$(file_md5 "$FIX/base.json")"
BASE_BYTES="$(file_size "$FIX/base.json")"

# --- the fake R2 -----------------------------------------------------------------------------------
read -r -d '' FAKE_CURL_SRC <<'PY' || true
#!/usr/bin/python3 -I
# Fake R2 for plugins/soleur/test/r2-state-move.test.sh, generated per run. STATE is baked in
# because the wrapper calls curl under `env -i`: no environment variable reaches this process.
import base64, hashlib, json, os, re, sys, time
from email.utils import formatdate

STATE = "@@STATE@@"
argv = sys.argv[1:]

def append(name, obj):
    with open(os.path.join(STATE, name), "a", encoding="utf-8") as fh:
        fh.write(json.dumps(obj) + "\n")

def refuse(reason):
    append("refusals.log", {"reason": reason, "argv": argv})
    sys.exit(64)

try:
    with open("/proc/self/environ", "rb") as fh:
        raw_env = fh.read()
except OSError:
    raw_env = b""
env_names = sorted({e.split(b"=", 1)[0].decode("latin-1") for e in raw_env.split(b"\0") if e})

with open(os.path.join(STATE, "scenario.json"), encoding="utf-8") as fh:
    sc = json.load(fh)

VALUE = {"--proto", "--connect-timeout", "--max-time", "--noproxy", "--aws-sigv4", "-K", "--config",
         "-o", "--output", "-w", "--write-out", "-X", "--request", "-H", "--header", "--data-binary"}
BARE = {"--disable", "--globoff", "-s", "--silent", "-S", "--show-error", "-I", "--head", "--fail", "-f"}
CANON = {"--output": "-o", "--write-out": "-w", "--request": "-X", "--config": "-K", "--header": "-H",
         "--silent": "-s", "--show-error": "-S", "--head": "-I", "-f": "--fail"}

if not argv or argv[0] != "--disable":
    refuse("disable-not-first")
opts, headers, urls, cfgs, bare = {}, [], [], [], set()
i = 0
while i < len(argv):
    a = argv[i]
    c = CANON.get(a, a)
    if a in VALUE:
        if i + 1 >= len(argv):
            refuse("missing-value:" + a)
        v = argv[i + 1]
        i += 2
        if c == "-H":
            headers.append(v)
        elif c == "-K":
            cfgs.append(v)
        else:
            if c in opts:
                refuse("repeated:" + c)
            opts[c] = v
    elif a in BARE:
        bare.add(c)
        i += 1
    elif a.startswith("-"):
        refuse("unknown-flag:" + a)
    else:
        urls.append(a)
        i += 1

REQUIRED = {"--proto": "=https", "--connect-timeout": "10", "--max-time": "60", "--noproxy": "*",
            "--aws-sigv4": "aws:amz:auto:s3"}
for k, v in REQUIRED.items():
    if opts.get(k) != v:
        refuse("required:" + k)
if "--globoff" not in bare:
    refuse("required:--globoff")
if "-s" not in bare:
    refuse("required:-s")
if len(urls) != 1:
    refuse("url-count")
if len(cfgs) != 1:
    refuse("config-count")
cfg = cfgs[0]
if not re.fullmatch(r"/dev/fd/[1-9][0-9]*", cfg):
    refuse("config-channel:" + cfg)
try:
    with open(cfg, encoding="utf-8", errors="replace") as fh:
        cfg_text = fh.read()
except OSError:
    refuse("config-unreadable")
users = []
for line in cfg_text.splitlines():
    if not line.strip():
        continue
    m = re.fullmatch(r'user = "([^"]*)"', line)
    if not m:
        refuse("config-extra-line")
    users.append(m.group(1))
ident = "none"
if len(users) == 1:
    digest = hashlib.sha256(users[0].encode()).hexdigest()
    ident = {v: k for k, v in sc["idents"].items()}.get(digest, "other")
elif len(users) > 1:
    ident = "multiple"
received_id = users[0].split(":", 1)[0] if users else ""

method = "HEAD" if "-I" in bare else "GET"
if "-X" in opts:
    if method == "HEAD" or opts["-X"] not in ("PUT", "DELETE"):
        refuse("method:" + opts["-X"])
    method = opts["-X"]
data = opts.get("--data-binary")
if data is not None and (method != "PUT" or data != "@-"):
    refuse("data-binary:" + data)
if method == "PUT" and data is None:
    refuse("put-without-body")

m = re.fullmatch(r"https://([a-z0-9.-]+)/([a-z0-9-]+)(/[^?]*)?(\?.*)?", urls[0])
if not m:
    refuse("url-shape")
host, bucket, path, query = m.groups()
side = {v: k for k, v in sc["hosts"].items()}.get(host)
if side is None:
    refuse("unknown-host")
if bucket != sc["bucket"]:
    refuse("bucket")
if path is None and query == "?list-type=2" and method == "GET":
    kind = "LIST"
elif path == "/" + sc["key"] and query is None:
    kind = method
else:
    refuse("url-path")

MODEL = {
    "copy-and-prove": {("LIST", "legacy"), ("LIST", "soleur"), ("GET", "legacy"), ("PUT", "soleur"), ("GET", "soleur")},
    "verify": {("LIST", "legacy"), ("LIST", "soleur"), ("GET", "legacy"), ("GET", "soleur")},
    "delete-destination": {("GET", "soleur"), ("GET", "legacy"), ("HEAD", "soleur"), ("DELETE", "soleur"), ("LIST", "soleur")},
    "probe-legacy": {("HEAD", "legacy")} | ({("HEAD", "soleur")} if sc.get("positive_control") else set()),
    "state-meta": {("GET", sc.get("side", "soleur"))},
}
if (kind, side) not in MODEL.get(sc["mode"], set()):
    refuse("unmodelled:%s:%s:%s" % (sc["mode"], kind, side))

o = opts.get("-o")
if kind in ("HEAD", "PUT", "DELETE"):
    if o != "/dev/null":
        refuse("output:%s:%s" % (kind, o))
elif kind == "LIST":
    if o != "-":
        refuse("output:LIST:%s" % o)
elif not (o == "-" or (o and re.fullmatch(r"/dev/fd/[1-9][0-9]*", o))):
    refuse("output:GET:%s" % o)

hdrs = {}
for h in headers:
    name, sep, val = h.partition(":")
    if not sep:
        refuse("header-shape")
    n = name.strip().lower()
    if n in hdrs:
        refuse("header-repeat:" + n)
    hdrs[n] = val.strip()
if kind == "PUT":
    if set(hdrs) != {"content-md5", "if-none-match", "content-type"}:
        refuse("put-headers:" + ",".join(sorted(hdrs)))
    if hdrs["if-none-match"] != "*":
        refuse("if-none-match-value")
    if hdrs["content-type"] != "application/octet-stream":
        refuse("content-type-value")
elif hdrs:
    refuse("headers:%s:%s" % (kind, ",".join(sorted(hdrs))))

cdir = os.path.join(STATE, "counters")
os.makedirs(cdir, exist_ok=True)
ckey = "%s:%s" % (kind, side)
cpath = os.path.join(cdir, ckey.replace(":", "_"))
count = 1
if os.path.exists(cpath):
    with open(cpath) as fh:
        count = int(fh.read()) + 1
with open(cpath, "w") as fh:
    fh.write(str(count))
ovs = sc.get("overrides", {}).get(ckey, [])
ov = ovs[count - 1] if count - 1 < len(ovs) and isinstance(ovs[count - 1], dict) else {}

store = os.path.join(STATE, "store", side + ".obj")

def read_store():
    with open(store, "rb") as fh:
        return fh.read()

def etag_of(b):
    return sc.get("etag", {}).get(side) or hashlib.md5(b).hexdigest()

status = 200
body = b""
rh = []
now = time.time() + sc.get("date_offset", 0) + ov.get("date_offset", 0)
if not ov.get("no_date"):
    rh.append(("Date", formatdate(now, usegmt=True)))
rh.append(("x-amz-request-id", "fake-%d" % count))
die_mid = False
auth_ok = ident == sc["expect"][side]

ERR = {400: "InvalidRequest", 403: "AccessDenied", 404: "NoSuchKey", 412: "PreconditionFailed", 500: "InternalError"}

def error_body(code):
    return ('<?xml version="1.0" encoding="UTF-8"?><Error><Code>%s</Code><Message>key %s %s</Message></Error>'
            % (ERR.get(code, "Unknown"), received_id, sc.get("canary", ""))).encode()

def listing(ov):
    if "raw" in ov:
        return ov["raw"].encode()
    exists = os.path.exists(store)
    keys = list(ov["keys"]) if "keys" in ov else ([sc["key"]] if exists else [])
    if ov.get("extra_key"):
        keys.append("web-platform/extra/terraform.tfstate")
    rows = []
    for k in keys:
        if k == sc["key"] and exists:
            b = read_store()
            size, et = len(b), etag_of(b)
        else:
            size, et = 17, hashlib.md5(k.encode()).hexdigest()
        if k == sc["key"]:
            size, et = ov.get("size", size), ov.get("etag", et)
        rows.append((k, size, et))
    reorder = sc.get("reorder", False)
    q = '"' if reorder else "&quot;"
    head = ["<Name>%s</Name>" % sc["bucket"], "<Prefix></Prefix>", "<KeyCount>%d</KeyCount>" % len(rows),
            "<MaxKeys>1000</MaxKeys>", "<IsTruncated>%s</IsTruncated>" % ("true" if ov.get("truncated") else "false")]
    contents = []
    for k, size, et in rows:
        el = ["<Key>%s</Key>" % k, "<LastModified>2026-12-13T00:00:00.000Z</LastModified>",
              "<ETag>%s%s%s</ETag>" % (q, et, q), "<Size>%d</Size>" % size, "<StorageClass>STANDARD</StorageClass>"]
        if reorder:
            el.reverse()
        contents.append("<Contents>" + "".join(el) + "</Contents>")
    if reorder:
        head.reverse()
        inner = "".join(contents) + "".join(head)
    else:
        inner = "".join(head) + "".join(contents)
    return ('<?xml version="1.0" encoding="UTF-8"?><ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
            + inner + "</ListBucketResult>").encode()

received = b""
if kind == "PUT":
    received = sys.stdin.buffer.read()

if "status" in ov:
    status = ov["status"]
elif not auth_ok:
    status = 403

if status == 200:
    if kind == "LIST":
        body = listing(ov)
        rh.append(("Content-Type", "application/xml"))
    elif kind in ("GET", "HEAD"):
        if not os.path.exists(store):
            status = 404
        else:
            b = read_store()
            rh.append(("ETag", '"%s"' % ov.get("etag", etag_of(b))))
            rh.append(("Content-Length", str(len(b))))
            if kind == "GET":
                if ov.get("flip"):
                    b = b.replace(b"FLIPME", b"FLIPMF", 1)
                if "truncate_tail" in ov:
                    b = b[: len(b) - ov["truncate_tail"]]
                die_mid = bool(ov.get("die_mid"))
                body = b
    elif kind == "PUT":
        if sc.get("md5_check", True):
            want = base64.b64encode(hashlib.md5(received).digest()).decode()
            if hdrs["content-md5"] != want:
                refuse("content-md5-value")
        if os.path.exists(store):
            status = 412
        else:
            with open(store, "wb") as fh:
                fh.write(received)
            rh.append(("ETag", '"%s"' % hashlib.md5(received).hexdigest()))
    elif kind == "DELETE":
        if os.path.exists(store):
            os.remove(store)
        status = 204
if status not in (0, 200, 204) and kind != "HEAD":
    body = error_body(status)
    rh.append(("Content-Type", "application/xml"))
if sc.get("reorder"):
    rh.reverse()

fail = "--fail" in bare
out = body
if status == 0 or (fail and status >= 400):
    out = b""
if kind == "HEAD":
    out = ("HTTP/1.1 %d\r\n" % status).encode() + b"".join(("%s: %s\r\n" % kv).encode() for kv in rh) + b"\r\n"
if die_mid:
    out = out[: len(out) // 2]
if o == "-":
    sys.stdout.buffer.write(out)
    sys.stdout.buffer.flush()
elif o and o != "/dev/null":
    with open(o, "wb") as fh:
        fh.write(out)

def lookup(name):
    for k, v in rh:
        if k.lower() == name.lower():
            return v
    return ""

fmt = opts.get("-w", "")
streams = {"stdout": sys.stdout, "stderr": sys.stderr}
cur = "stdout"
j = 0
while j < len(fmt):
    if fmt.startswith("%{http_code}", j):
        streams[cur].write("%03d" % status); j += len("%{http_code}")
    elif fmt.startswith("%{stderr}", j):
        cur = "stderr"; j += len("%{stderr}")
    elif fmt.startswith("%{stdout}", j):
        cur = "stdout"; j += len("%{stdout}")
    elif fmt.startswith("%header{", j):
        e = fmt.index("}", j)
        streams[cur].write("" if status == 0 else lookup(fmt[j + 8:e])); j = e + 1
    elif fmt.startswith("\\n", j):
        streams[cur].write("\n"); j += 2
    elif fmt[j] == "%":
        refuse("write-out:" + fmt)
    else:
        streams[cur].write(fmt[j]); j += 1
sys.stdout.flush()
sys.stderr.flush()

if not sc.get("no_record"):
    append("requests.jsonl", {"argv": argv, "env": env_names, "cfg": {"path": cfg, "user_lines": len(users), "ident": ident},
                              "kind": kind, "side": side, "headers": sorted(hdrs), "status": status, "o": o})
if status == 0:
    sys.exit(7)
if die_mid:
    sys.exit(18)
if fail and status >= 400:
    sys.exit(22)
sys.exit(0)
PY

# make_tools: the fake curl plus logging shims for every other tool the wrapper resolves through
# the seam. Each shim records whether a credential reached its environment (the wrapper must
# `export -n` them); the tee shim records its targets; a hasher shim can be told to print nothing.
make_tools() {
  local t="$RUN/tools" s="$RUN/r2" tool
  assert_fixture_dir "$t"
  printf '%s\n' "${FAKE_CURL_SRC//@@STATE@@/$s}" >"$t/curl"
  chmod +x "$t/curl"
  for tool in jq sha256sum md5sum tee base64 wc; do
    {
      printf '#!/bin/bash\n'
      printf 'if /usr/bin/grep -qa %s /proc/$$/environ; then printf "LEAK %%s\\n" %s >>%q; fi\n' "$FXP" "$tool" "$s/shim.log"
      if [[ "$tool" == tee ]]; then
        printf 'printf "tee %%s\\n" "$*" >>%q\n' "$s/shim.log"
        # tee-fail: stream everything, then report the status a SIGPIPE-killed tee would.
        printf 'if [[ -f %q ]]; then /usr/bin/tee "$@"; exit 141; fi\n' "$s/tee-fail"
      fi
      if [[ "$tool" == jq ]]; then
        printf 'if [[ -f %q ]]; then read -r r o <%q; /usr/bin/rm -f %q; /usr/bin/cat >/dev/null; [[ -z "$o" ]] || printf "%%s\\n" "$o"; exit "$r"; fi\n' "$s/jq-rc-once" "$s/jq-rc-once" "$s/jq-rc-once"
      fi
      if [[ "$tool" == sha256sum || "$tool" == md5sum ]]; then
        printf 'if [[ -f %q ]]; then /usr/bin/cat >/dev/null; exit 0; fi\n' "$s/empty-$tool"
      fi
      printf 'exec /usr/bin/%s "$@"\n' "$tool"
    } >"$t/$tool"
    chmod +x "$t/$tool"
    assert_fixture_dir "$t"
  done
}

RUN_N=0
RUN=""
# new_run <label> <mode> [scenario JSON merged over the defaults]
new_run() {
  RUN_N=$((RUN_N + 1))
  RUN="$SUITE_ROOT/run$RUN_N"
  assert_fixture_dir "$RUN"
  RUN_LABEL="$1"
  local mode="$2" extra="${3:-}"
  [[ -n "$extra" ]] || extra='{}'
  mkdir -p "$RUN/r2/store" "$RUN/tools" "$RUN/tmp" "$RUN/cwd" "$RUN/home"
  jq -n --arg mode "$mode" --arg lh "$LEGACY_HOSTNAME" --arg sh "$SOLEUR_HOSTNAME" --arg b "$BUCKET" --arg k "$KEY" \
    --arg old "$H_OLD" --arg new "$H_NEW" --arg lr "$H_LR" --arg canary "$CANARY_ERR" --argjson extra "$extra" \
    '{mode: $mode, hosts: {legacy: $lh, soleur: $sh}, bucket: $b, key: $k,
      idents: {old: $old, new: $new, lr: $lr}, expect: {legacy: "lr", soleur: "new"},
      canary: $canary, overrides: {}} * $extra' >"$RUN/r2/scenario.json"
  make_tools
}
seed() {
  assert_fixture_dir "$RUN"
  cp "$2" "$RUN/r2/store/$1.obj"
}

W_RC=0
W_OUT=""
W_ERR=""
W_TIMEOUT=20
W_BASH_FLAGS=()
W_P_FLAG=(-p)
W_EXTRA_ENV=()
W_ENV_PREFIX=()
LEGACY_WRITES=0
# run_w <profile> <wrapper args...>. Profiles: branch | branch-swapped | branch-noread | prd-old |
# prd-new | prd-new-with-read | branch-equal | quote | newline | realish | none.
# Credentials reach the wrapper through the environment only (exported in a subshell), never argv.
run_w() {
  local profile="$1"
  shift
  assert_fixture_dir "$RUN"
  W_RC=0
  (
    cd "$RUN/cwd" || exit 125
    while IFS= read -r n; do export -n "${n?}" 2>/dev/null || true; done < <(compgen -e)
    export PATH=/usr/bin:/bin HOME="$RUN/home" TMPDIR="$RUN/tmp" LC_ALL=C
    export R2_STATE_MOVE_TOOLDIR="$RUN/tools" R2_STATE_MOVE_POLL_INTERVAL=0
    local main_id="" main_sec="" lr_id="" lr_sec="" with_lr=0
    case "$profile" in
      branch) main_id="$ID_NEW"; main_sec="$SEC_NEW"; lr_id="$ID_LR"; lr_sec="$SEC_LR"; with_lr=1 ;;
      branch-swapped) main_id="$ID_LR"; main_sec="$SEC_LR"; lr_id="$ID_NEW"; lr_sec="$SEC_NEW"; with_lr=1 ;;
      branch-noread) main_id="$ID_NEW"; main_sec="$SEC_NEW" ;;
      branch-equal) main_id="$ID_NEW"; main_sec="$SEC_NEW"; lr_id="${ID_NEW:0:8}$(rand_hex 12)"; lr_sec="$SEC_LR"; with_lr=1 ;;
      prd-old) main_id="$ID_OLD"; main_sec="$SEC_OLD" ;;
      prd-new) main_id="$ID_NEW"; main_sec="$SEC_NEW" ;;
      prd-new-with-read) main_id="$ID_NEW"; main_sec="$SEC_NEW"; lr_id="$ID_LR"; lr_sec="$SEC_LR"; with_lr=1 ;;
      quote) main_id="$ID_NEW"; main_sec="${SEC_NEW:0:20}\"${SEC_NEW:20}"; lr_id="$ID_LR"; lr_sec="$SEC_LR"; with_lr=1 ;;
      newline) main_id="$ID_NEW"; main_sec="${SEC_NEW:0:20}"$'\n'"${SEC_NEW:20}"; lr_id="$ID_LR"; lr_sec="$SEC_LR"; with_lr=1 ;;
      realish) main_id="$ID_REALISH"; main_sec="$SEC_REALISH" ;;
      none) : ;;
    esac
    if [[ -n "$main_id" ]]; then
      export GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID="$main_id"
      export GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY="$main_sec"
    fi
    if [[ "$with_lr" == 1 ]]; then
      export R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID="$lr_id"
      export R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY="$lr_sec"
    fi
    local kv
    for kv in "${W_EXTRA_ENV[@]}"; do export "${kv?}"; done
    exec /usr/bin/env "${W_ENV_PREFIX[@]}" /usr/bin/timeout "$W_TIMEOUT" /usr/bin/bash --noprofile --norc "${W_P_FLAG[@]}" "${W_BASH_FLAGS[@]}" "$WRAPPER" "$@"
  ) >"$RUN/out" 2>"$RUN/err" || W_RC=$?
  W_OUT=""
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\ (.*)$ ]]; then
      line="${BASH_REMATCH[1]}"
    else
      line="NOTS:$line"
    fi
    W_OUT+="${W_OUT:+$'\n'}$line"
  done <"$RUN/out"
  W_ERR="$(cat "$RUN/err")"
  post_run "${POST_RUN_MODE:-say}"
}

# tv <test args>: prints 0 when `test` holds, else 1 (an exit-status-as-text for assert_eq/inv).
tv() { if test "$@"; then echo 0; else echo 1; fi; }

# Silent invariant counters: every run adds its post-run checks to the floor; only failures print.
inv_ok() { PASS=$((PASS + 1)); }
inv_fail() { echo "  FAIL: [$RUN_LABEL] $1"; [[ -n "${2:-}" ]] && echo "    detail: ${2:0:600}"; FAIL=$((FAIL + 1)); }
inv() { if [[ "$1" == 0 ]]; then inv_ok; else inv_fail "$2" "${3:-}"; fi; }

req_file() { printf '%s' "$RUN/r2/requests.jsonl"; }
# req_count <jq select expression>
req_count() {
  local f
  f="$(req_file)"
  if [[ ! -s "$f" ]]; then echo 0; return 0; fi
  jq -s "[.[] | select($1)] | length" "$f"
}
req_seq() {
  local f
  f="$(req_file)"
  if [[ ! -s "$f" ]]; then echo ""; return 0; fi
  jq -rs '[.[] | "\(.kind):\(.side)"] | join(" ")' "$f"
}
# The H0 sequence with the concurrent GET #2 / PUT pair (positions 4 and 5) put in a fixed order.
req_seq_canonical() {
  local -a s
  read -r -a s <<<"$(req_seq)"
  if (( ${#s[@]} >= 5 )) && [[ "${s[3]}" > "${s[4]}" ]]; then
    local tmp="${s[3]}"; s[3]="${s[4]}"; s[4]="$tmp"
  fi
  printf '%s' "${s[*]}"
}
out_has() { [[ $'\n'"$W_OUT"$'\n' == *$'\n'"$1"$'\n'* ]]; }
assert_out() { if out_has "$1"; then assert_eq 0 0 "$2"; else assert_eq "$1" "$W_OUT" "$2"; fi; }
assert_not_out() { if out_has "$1"; then assert_eq "absent: $1" "$W_OUT" "$2"; else assert_eq 0 0 "$2"; fi; }

# post_run: the per-run invariants (H4, rows 5, 23, 29, 30, 31, 47, and the shim env check).
post_run() {
  local mode="$1" f s hits="" n rc
  # H4: the closed set. Any unmodelled request wrote a refusal.
  if [[ -s "$RUN/r2/refusals.log" ]]; then
    inv_fail "H4: fake refusal log is empty" "$(head -c 600 "$RUN/r2/refusals.log")"
  else
    inv_ok
  fi
  # Row 5: no credential substring in stdout, stderr, recorded argv or shim logs.
  for s in "${CRED_NEEDLES[@]}"; do
    for f in "$RUN/out" "$RUN/err" "$RUN/r2/requests.jsonl" "$RUN/r2/refusals.log" "$RUN/r2/shim.log"; do
      [[ -f "$f" ]] || continue
      if grep -qF -- "$s" "$f"; then hits+=" ${f##*/}"; fi
    done
  done
  inv "$(tv -z "$hits")" "5: no credential substring in stdout/stderr/argv" "$hits"
  # Row 31: no state canary and no error-body canary in stdout or stderr.
  hits=""
  for s in "${CANARIES[@]}"; do
    for f in "$RUN/out" "$RUN/err"; do
      if grep -qF -- "$s" "$f"; then hits+=" ${f##*/}:${s:0:9}"; fi
    done
  done
  inv "$(tv -z "$hits")" "31: no canary in stdout/stderr" "$hits"
  # Row 30: object bytes never reach disk on the wrapper's side.
  hits=""
  for s in "${CANARIES[@]}"; do
    rc=0
    grep -rqF -- "$s" "$RUN/tmp" "$RUN/cwd" "$RUN/home" || rc=$?
    if [[ "$rc" == 0 ]]; then hits+=" ${s:0:9}"; fi
  done
  inv "$(tv -z "$hits")" "30: no object sentinel under TMPDIR, cwd or HOME" "$hits"
  hits=""
  if [[ -f "$RUN/r2/shim.log" ]]; then
    while IFS= read -r line; do
      case "$line" in
        "tee "*)
          for s in ${line#tee }; do [[ "$s" =~ ^/dev/fd/[0-9]+$ ]] || hits+=" $s"; done ;;
        "LEAK "*) hits+=" ${line}" ;;
      esac
    done <"$RUN/r2/shim.log"
  fi
  inv "$(tv -z "$hits")" "30: every tee target is /dev/fd/N; no credential in a child tool's env" "$hits"
  if [[ -s "$(req_file)" ]]; then
    # Row 29: curl ran under env -i: the env names it received are a subset of {PATH}.
    n="$(req_count '[.env[] | select(. != "PATH")] | length > 0')"
    inv "$(tv "$n" == 0)" "29: curl env names are a subset of {PATH}" "$n request(s)"
    # Row 47: no `--config -`, no stdin config, one /dev/fd config per request.
    n="$(req_count '.argv as $a | [range(0; $a | length) | select($a[.] == "-K" or $a[.] == "--config") | ($a[. + 1] // "")] | (length != 1) or any(test("^/dev/fd/[1-9][0-9]*$") | not)')"
    inv "$(tv "$n" == 0)" "47: config channel is a /dev/fd process substitution, never stdin" "$n"
    n="$(req_count '(.kind == "PUT" or .kind == "DELETE" or .kind == "POST") and .side == "legacy"')"
    LEGACY_WRITES=$((LEGACY_WRITES + n))
    # Every request went to a host whose expected pair it carried, unless a test overrode that.
  fi
  # Row 23 also counts write ATTEMPTS the fake refused before logging them: an unmodelled legacy
  # PUT/DELETE is refused (H4) and never reaches requests.jsonl, so counting only logged requests
  # left row 23 unable to fail (AC9b, 2026-12-13). Any refused argv naming the legacy host with a
  # write method or a body flag counts.
  if [[ -s "$RUN/r2/refusals.log" ]]; then
    n="$(jq -s --arg lh "$LEGACY_HOSTNAME" '[.[] | (.argv // []) as $a | select(any($a[]; tostring | contains($lh))) | select(([range(0; $a | length) | select($a[.] == "-X") | ($a[. + 1] // "")] | any(. == "PUT" or . == "DELETE" or . == "POST")) or any($a[]; . == "-T" or . == "--upload-file" or . == "-d" or . == "--data" or . == "--data-binary"))] | length' "$RUN/r2/refusals.log")"
    LEGACY_WRITES=$((LEGACY_WRITES + n))
  fi
  if [[ "$mode" == say ]]; then
    inv "$(case "$W_OUT" in *NOTS:*) echo 1 ;; *) echo 0 ;; esac)" "say: every stdout line is a timestamped say line" "$W_OUT"
  fi
}

# --------------------------------------------------------------------------------------------------
echo "--- instrument self-test ---"
# The helpers run in subshells on purpose: the probe counts must not touch the real counters.
# shellcheck disable=SC2030,SC2031
selftest() {
  local got
  got="$(PASS=0; FAIL=0; assert_eq a b "selftest" >/dev/null; printf '%s/%s' "$PASS" "$FAIL")"
  if [[ "$got" == "0/1" ]]; then echo "  PASS: instrument: assert_eq counts a mismatch as a failure"; PASS=$((PASS + 1))
  else echo "  FAIL: instrument: assert_eq mismatch counted $got"; FAIL=$((FAIL + 1)); fi
  got="$(PASS=0; FAIL=0; assert_eq a a "selftest" >/dev/null; printf '%s/%s' "$PASS" "$FAIL")"
  if [[ "$got" == "1/0" ]]; then echo "  PASS: instrument: assert_eq counts a match as a pass"; PASS=$((PASS + 1))
  else echo "  FAIL: instrument: assert_eq match counted $got"; FAIL=$((FAIL + 1)); fi
  got="$(PASS=0; FAIL=0; RUN_LABEL=self; inv 1 "selftest" >/dev/null; printf '%s/%s' "$PASS" "$FAIL")"
  if [[ "$got" == "0/1" ]]; then echo "  PASS: instrument: inv counts a failing invariant"; PASS=$((PASS + 1))
  else echo "  FAIL: instrument: inv counted $got"; FAIL=$((FAIL + 1)); fi
  # tv decides every leak row: prove it reports both outcomes.
  if [[ "$(tv 1 == 1)" == 0 && "$(tv 1 == 2)" == 1 && "$(tv -z x)" == 1 && "$(tv -n x)" == 0 ]]; then
    echo "  PASS: instrument: tv prints 0 for a true test and 1 for a false one"; PASS=$((PASS + 1))
  else echo "  FAIL: instrument: tv does not discriminate"; FAIL=$((FAIL + 1)); fi
  W_OUT=$'a\nb c'
  if out_has "b c" && ! out_has "b"; then echo "  PASS: instrument: out_has matches whole lines only"; PASS=$((PASS + 1))
  else echo "  FAIL: instrument: out_has is not a whole-line match"; FAIL=$((FAIL + 1)); fi
  # H3: print_results with a floor exits non-zero when fewer assertions ran.
  local rc=0
  # SKIPPED is read by print_results (test-helpers.sh).
  # shellcheck disable=SC2034
  (PASS=0; FAIL=0; SKIPPED=0; print_results 5) >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc" "H3: print_results <N> fails a run with zero assertions"
  # Network block: the real curl cannot reach an R2 host from here.
  rc=0
  /usr/bin/curl --disable -s -o /dev/null --connect-timeout 3 --max-time 5 "https://$SOLEUR_HOSTNAME/" || rc=$?
  assert_eq 0 "$(tv "$rc" != 0)" "H6: real network is unreachable from the suite (curl rc=$rc)"
}
selftest

# ---- H0 / rows 7, 25: the happy path ---------------------------------------------------------------
H0_SEQ="LIST:legacy LIST:soleur GET:legacy GET:legacy PUT:soleur GET:soleur GET:legacy LIST:legacy LIST:soleur"
h0_expected() {
  printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" \
    "listing ok side=legacy bytes=$BASE_BYTES etag=${1:-$BASE_MD5}" \
    "listing empty side=soleur" \
    "validated bytes=$BASE_BYTES sha256=$BASE_SHA serial=7 lineage=$LIN1" \
    "put code=200" \
    "sha256 equal" "lineage equal" "serial equal" \
    "listing unchanged side=legacy" \
    "listing equal side=soleur" \
    "copied sha256=$BASE_SHA serial=7 lineage=$LIN1 new_key_prefix=${ID_NEW:0:8} etag=$BASE_MD5"
}
copy_args=(copy-and-prove --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_NEW:0:8}")

echo "--- H0: copy-and-prove happy path ---"
new_run "H0" copy-and-prove
seed legacy "$FIX/base.json"
run_w branch "${copy_args[@]}"
assert_eq 0 "$W_RC" "H0: rc 0"
assert_eq "$(h0_expected)" "$W_OUT" "H0: exact output lines"
assert_eq "$H0_SEQ" "$(req_seq_canonical)" "H0/25: exact request sequence, one step-5 GET per host"
assert_eq 0 "$(req_count '.cfg.ident != (if .side == "legacy" then "lr" else "new" end)')" "H0/32: every request carried the pair expected for its host"
assert_eq 0 "$(req_count '.cfg.user_lines != 1')" "H0: exactly one user line per config channel"
rc=0; cmp -s "$FIX/base.json" "$RUN/r2/store/soleur.obj" || rc=$?
assert_eq 0 "$rc" "7: destination store is byte-identical to the newline-ended fixture"
assert_out "copied sha256=$(file_sha "$FIX/base.json") serial=7 lineage=$LIN1 new_key_prefix=${ID_NEW:0:8} etag=$BASE_MD5" "7: copied sha256 equals the suite's own sha256sum of the fixture"
assert_eq 1 "$(req_count '.kind == "PUT" and (.argv | index("@-") != null)')" "30: the PUT body is --data-binary @-"
assert_eq "" "$W_ERR" "H0: stderr is empty"
assert_eq 0 "$(req_count '(.argv | index("-L")) != null or (.argv | index("--location")) != null')" "H0: no -L on any request"

echo "--- H1: identical bytes, other header and element order ---"
new_run "H1" copy-and-prove '{"reorder": true}'
seed legacy "$FIX/base.json"
run_w branch "${copy_args[@]}"
assert_eq 0 "$W_RC" "H1: rc 0 with reordered headers, XML elements and raw-quoted ETags"
assert_eq "$(h0_expected)" "$W_OUT" "H1: same output lines"

echo "--- H2: a fake that records nothing ---"
new_run "H2" copy-and-prove '{"no_record": true}'
seed legacy "$FIX/base.json"
run_w branch "${copy_args[@]}"
if [[ "$(req_seq_canonical)" == "$H0_SEQ" ]]; then
  assert_eq "sequence predicate fails" "sequence predicate passed" "H2: an unrecorded run cannot satisfy the sequence check"
else
  assert_eq 0 0 "H2: an unrecorded run cannot satisfy the sequence check (argv-recording floor)"
fi

echo "--- H6: fake removed, network blocked ---"
new_run "H6" copy-and-prove
seed legacy "$FIX/base.json"
rm -f "$RUN/tools/curl"
run_w branch "${copy_args[@]}"
assert_eq 0 "$(tv "$W_RC" != 0)" "H6: without the fake the copy does not pass (rc=$W_RC)"
assert_not_out "copied sha256=$BASE_SHA serial=7 lineage=$LIN1 new_key_prefix=${ID_NEW:0:8} etag=$BASE_MD5" "H6: no copied receipt without the fake"
assert_eq 0 "$(tv ! -f "$RUN/r2/store/soleur.obj")" "H6: no destination object without the fake"

# ---- copy-and-prove rows ---------------------------------------------------------------------------
# copy_case <label> <scenario> <legacy fixture> <expected rc> <expected line> [soleur fixture]
copy_case() {
  new_run "$1" copy-and-prove "$2"
  seed legacy "$3"
  [[ -n "${6:-}" ]] && seed soleur "$6"
  run_w branch "${copy_args[@]}"
  assert_eq "$4" "$W_RC" "$1: rc $4"
  assert_out "$5" "$1: prints '$5'"
}
zero_puts() { assert_eq 0 "$(req_count '.kind == "PUT"')" "$1: zero PUTs"; }
# Row 31: a jq parse error names no value (so the canary check alone cannot see it), but its raw
# diagnostic still reaches the wrapper's stderr outside the say filter unless jq runs 2>/dev/null.
quiet_err() { assert_eq "" "$W_ERR" "$1: stderr is empty (31: jq diagnostics are discarded)"; }

echo "--- rows 1-4: listings and the destination ---"
copy_case "1" '{"overrides": {"GET:soleur": [{"flip": true}]}}' "$FIX/base.json" 1 "sha256 differ"
copy_case "2a" '{"overrides": {"LIST:soleur": [{"keys": ["web-platform/other/terraform.tfstate"]}]}}' "$FIX/base.json" 2 "refused reason=destination-not-empty"
zero_puts "2a"
copy_case "2b-malformed" '{"overrides": {"LIST:soleur": [{"raw": "<ListBucketResult xmlns=\"x\"><IsTruncated>false</IsTruncated></ListBucketResult>"}]}}' "$FIX/base.json" 2 "error code=200 reason=malformed-listing side=soleur"
zero_puts "2b-malformed"
copy_case "2b-403" '{"overrides": {"LIST:soleur": [{"status": 403}]}}' "$FIX/base.json" 2 "error code=403 r2code=AccessDenied side=soleur"
zero_puts "2b-403"
copy_case "3" '{"overrides": {"LIST:soleur": ["auto", {"extra_key": true}]}}' "$FIX/base.json" 1 "listing differ side=soleur"
copy_case "4a" '{"overrides": {"LIST:legacy": [{"keys": []}]}}' "$FIX/base.json" 2 "refused reason=legacy-listing"
zero_puts "4a"
copy_case "4b" '{"overrides": {"LIST:legacy": [{"keys": ["web-platform/git-data-root-key/terraform.tfstate", "web-platform/other/terraform.tfstate"]}]}}' "$FIX/base.json" 2 "refused reason=legacy-listing"
zero_puts "4b"
copy_case "4c" '{"overrides": {"LIST:legacy": [{"keys": ["web-platform/other/terraform.tfstate"]}]}}' "$FIX/base.json" 2 "refused reason=legacy-listing"
zero_puts "4c"
copy_case "4d" '{"overrides": {"LIST:legacy": [{"truncated": true}]}}' "$FIX/base.json" 2 "refused reason=legacy-listing"
zero_puts "4d"

echo "--- rows 6, 32: credential shape and pairing ---"
new_run "6-quote" copy-and-prove
seed legacy "$FIX/base.json"
run_w quote "${copy_args[@]}"
assert_eq 2 "$W_RC" "6: a credential with a double quote exits 2"
assert_eq "SOLEUR_CREDENTIAL_REFUSED script=r2-state-move reason=token_shape" "$W_ERR" "6: stderr carries ADR-280's marker, reason=token_shape"
assert_eq 0 "$(req_count 'true')" "6: zero requests"
new_run "6-newline" copy-and-prove
seed legacy "$FIX/base.json"
run_w newline "${copy_args[@]}"
assert_eq 2 "$W_RC" "6: a credential with a newline exits 2"
assert_eq "SOLEUR_CREDENTIAL_REFUSED script=r2-state-move reason=control_char" "$W_ERR" "6: newline: stderr carries ADR-280's marker, reason=control_char"
assert_eq 0 "$(req_count 'true')" "6: newline, zero requests"
new_run "32" copy-and-prove
seed legacy "$FIX/base.json"
run_w branch-swapped copy-and-prove --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_LR:0:8}"
assert_eq 2 "$W_RC" "32: swapped pairs exit 2"
assert_out "error code=403 r2code=AccessDenied side=legacy" "32: the fake refuses the wrong pair with 403"
zero_puts "32"

echo "--- rows 8, 9, 24: the copy binding ---"
copy_case "8" '{"md5_check": false, "overrides": {"GET:legacy": ["auto", {"truncate_tail": 1}, {"truncate_tail": 1}]}}' "$FIX/base.json" 1 "sha256 differ"
new_run "9" copy-and-prove '{"overrides": {"LIST:soleur": [{"keys": []}]}}'
seed legacy "$FIX/base.json"
seed soleur "$FIX/intruder.json"
run_w branch "${copy_args[@]}"
assert_eq 2 "$W_RC" "9: an object that appeared after the listing exits 2"
assert_out "error code=412" "9: prints error code=412"
rc=0; cmp -s "$FIX/intruder.json" "$RUN/r2/store/soleur.obj" || rc=$?
assert_eq 0 "$rc" "9: the intruder bytes are untouched"
assert_eq 1 "$(req_count '.kind == "PUT" and .status == 412')" "9: exactly one PUT, answered 412"
copy_case "24" '{"overrides": {"GET:legacy": ["auto", "auto", {"flip": true}]}}' "$FIX/base.json" 1 "sha256 differ"

echo "--- rows 10a-e: the validated first read ---"
copy_case "10a" '{}' "$FIX/not-json.txt" 2 "refused reason=state"
zero_puts "10a"
quiet_err "10a"
copy_case "10b" '{}' "$FIX/lineage-empty.json" 2 "refused reason=state"
zero_puts "10b"
quiet_err "10b"
copy_case "10c" '{}' "$FIX/serial-string.json" 2 "refused reason=state"
zero_puts "10c"
quiet_err "10c"
copy_case "10d" '{}' "$FIX/no-validator.json" 2 "refused reason=validator"
# R-6: the address alone is not the key: no instance, or no key material, reads absent.
copy_case "10d-noinst" '{}' "$FIX/no-instances.json" 2 "refused reason=validator"
copy_case "10d-nullpem" '{}' "$FIX/null-pem.json" 2 "refused reason=validator"
copy_case "10d-twoinst" '{}' "$FIX/two-instances.json" 2 "refused reason=validator"
zero_puts "10d"
quiet_err "10d"
copy_case "10e" "{\"overrides\": {\"LIST:legacy\": [{\"size\": $((BASE_BYTES + 1))}]}}" "$FIX/base.json" 2 "refused reason=size"
zero_puts "10e"
quiet_err "10e"

echo "--- GET #2 failure and the receipt ETag (fix round 1) ---"
copy_case "get2-403" '{"md5_check": false, "overrides": {"GET:legacy": ["auto", {"status": 403}]}}' "$FIX/base.json" 2 "error code=403 reason=transfer side=legacy"
copy_case "receipt-etag" '{"overrides": {"LIST:soleur": ["auto", {"etag": "zz"}]}}' "$FIX/base.json" 2 "error reason=etag side=soleur"
assert_not_out "copied sha256=$BASE_SHA serial=7 lineage=$LIN1 new_key_prefix=${ID_NEW:0:8} etag=zz" "receipt-etag: no copied line"

echo "--- rows 26, 27, 28: ETags ---"
copy_case "26" '{"overrides": {"LIST:legacy": [{"etag": "0123456789abcdef0123456789abcdef"}]}}' "$FIX/base.json" 2 "refused reason=etag"
zero_puts "26"
new_run "27" copy-and-prove "{\"etag\": {\"legacy\": \"${BASE_MD5:0:30}ab-2\"}}"
seed legacy "$FIX/base.json"
run_w branch "${copy_args[@]}"
assert_eq 0 "$W_RC" "27: a multipart listing ETag skips the MD5 check and passes"
assert_eq "$(h0_expected "${BASE_MD5:0:30}ab-2")" "$W_OUT" "27: multipart output lines"
copy_case "28-etag" '{"overrides": {"LIST:legacy": ["auto", {"etag": "fedcba9876543210fedcba9876543210"}]}}' "$FIX/base.json" 1 "listing differ side=legacy"
copy_case "28-size" "{\"overrides\": {\"LIST:legacy\": [\"auto\", {\"size\": $((BASE_BYTES + 3))}]}}" "$FIX/base.json" 1 "listing differ side=legacy"

echo "--- row 31: canaries under failure ---"
copy_case "31-typeerror" '{}' "$FIX/resources-string.json" 2 "refused reason=state"
quiet_err "31-typeerror"
copy_case "31-parse" '{}' "$FIX/not-json.txt" 2 "refused reason=state"
quiet_err "31-parse"
copy_case "31-midstream" '{"overrides": {"GET:legacy": [{"die_mid": true}]}}' "$FIX/base.json" 2 "error code=200 reason=transfer side=legacy"
zero_puts "31-midstream"
copy_case "31-403body" '{"overrides": {"LIST:legacy": [{"status": 403}]}}' "$FIX/base.json" 2 "error code=403 r2code=AccessDenied side=legacy"

echo "--- row 43: empty hashes ---"
for h in md5sum sha256sum; do
  new_run "43-$h" copy-and-prove
  seed legacy "$FIX/base.json"
  assert_fixture_dir "$RUN"
  : >"$RUN/r2/empty-$h"
  run_w branch "${copy_args[@]}"
  assert_eq 2 "$W_RC" "43: a $h that prints nothing exits 2"
  assert_out "error reason=hash-shape side=legacy" "43: $h shape check refuses"
  zero_puts "43-$h"
done

echo "--- row 11: the PUT conditional and digest are checked by value ---"
# The fake checks If-None-Match == "*" and Content-MD5 == base64(md5(received body)) by value and
# refuses otherwise (H4 then fails the run); this row proves those checks ran on an accepted PUT.
new_run "11" copy-and-prove
seed legacy "$FIX/base.json"
run_w branch "${copy_args[@]}"
assert_eq 0 "$W_RC" "11: copy with the checked conditional and digest exits 0"
assert_eq 1 "$(req_count '.kind == "PUT" and .status == 200 and .headers == ["content-md5", "content-type", "if-none-match"]')" "11: one accepted PUT carrying exactly Content-MD5, Content-Type and If-None-Match"

# ---- verify ---------------------------------------------------------------------------------------
verify_args=(verify --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_NEW:0:8}" --receipt-sha256 "$BASE_SHA")
echo "--- row 41: verify ---"
new_run "41-equal" verify
seed legacy "$FIX/base.json"; seed soleur "$FIX/base.json"
run_w branch "${verify_args[@]}"
assert_eq 0 "$W_RC" "41: verify on equal objects exits 0"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "sha256 equal" "lineage equal" "serial equal" \
  "listing equal side=legacy" "listing equal side=soleur" "verified sha256=$BASE_SHA serial=7 lineage=$LIN1 etag=$BASE_MD5")" "$W_OUT" "41: verify exact output (receipt serial, lineage and Soleur ETag printed)"
assert_eq "GET:soleur GET:legacy LIST:legacy LIST:soleur" "$(req_seq)" "41: verify request sequence"
assert_eq 0 "$(req_count '.kind != "GET" and .kind != "LIST"')" "41: verify sends zero write requests"
new_run "41-differ" verify
seed legacy "$FIX/base.json"; seed soleur "$FIX/flipped.json"
run_w branch "${verify_args[@]}"
assert_eq 1 "$W_RC" "41: verify on a differing destination exits 1"
assert_out "sha256 differ" "41: verify prints differ"
assert_eq 0 "$(req_count '.kind != "GET" and .kind != "LIST"')" "41: differing verify sends zero writes"
new_run "41-receipt" verify
seed legacy "$FIX/flipped.json"; seed soleur "$FIX/flipped.json"
run_w branch "${verify_args[@]}"
assert_eq 1 "$W_RC" "41: both sides equal but not the receipt exits 1"
assert_out "sha256 differ" "41: the receipt binds the verify"
new_run "41-env" verify
seed legacy "$FIX/base.json"; seed soleur "$FIX/base.json"
W_EXTRA_ENV=(PROVE_SERIAL=999 "PROVE_LINEAGE=$LIN2" READ_ALLOW_404=1)
run_w branch "${verify_args[@]}"
W_EXTRA_ENV=()
assert_eq 0 "$W_RC" "Q-L: PROVE_* and READ_ALLOW_404 in the environment do not change verify (rc 0)"
assert_out "serial equal" "Q-L: verify's serial limb ignores an inherited PROVE_SERIAL"

# ---- probe-legacy ---------------------------------------------------------------------------------
PROBE_PRD='"expect": {"legacy": "old", "soleur": "new"}'
echo "--- probe-legacy: open, refused, poll ---"
new_run "probe-open" probe-legacy "{$PROBE_PRD}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect open --reject-key-prefix "${ID_NEW:0:8}"
assert_eq 0 "$W_RC" "5b: control probe exits 0"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_OLD:0:8}" "open")" "$W_OUT" "5b: prints the old prefix and open"
assert_eq "HEAD:legacy" "$(req_seq)" "44: one HEAD, no GET"
new_run "probe-refused" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": 403}]}}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}"
assert_eq 0 "$W_RC" "9: refused probe exits 0"
assert_out "refused" "9: prints refused"
new_run "12" probe-legacy "{$PROBE_PRD}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}" --poll 30
assert_eq 1 "$W_RC" "12: 200 for the whole window exits 1"
assert_out "STILL-OPEN" "12: prints STILL-OPEN"
assert_eq 3 "$(req_count '.kind == "HEAD"')" "12: --poll 30 at a 15 s step makes 3 HEADs"
new_run "13" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [\"auto\", \"auto\", {\"status\": 403}]}}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}" --poll 300
assert_eq 0 "$W_RC" "13: 200, 200, 403 passes"
assert_out "refused" "13: prints refused"
assert_eq 3 "$(req_count '.kind == "HEAD"')" "13: exactly 3 recorded HEADs"
for st in 404 400 500 0; do
  new_run "14-$st" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": $st}]}}"
  seed legacy "$FIX/base.json"
  run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}"
  assert_eq 2 "$W_RC" "14: probe given $st exits 2"
  assert_out "error code=$(printf '%03d' "$st")" "14: probe given $st prints error code=$(printf '%03d' "$st")"
done
new_run "15" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": 403}]}}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect open --reject-key-prefix "${ID_NEW:0:8}"
assert_eq 1 "$W_RC" "15: --expect open given 403 exits 1"
assert_out "UNEXPECTED-REFUSED" "15: prints UNEXPECTED-REFUSED"
new_run "16" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": 403}]}}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_NEW:0:8}"
assert_eq 2 "$W_RC" "16: the old pair with --expect-key-prefix <new> exits 2"
assert_out "error reason=key-prefix" "16: prints the prefix mismatch"
assert_eq 0 "$(req_count 'true')" "16: zero requests"
new_run "33" probe-legacy "{$PROBE_PRD}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect open --reject-key-prefix "${ID_OLD:0:8}"
assert_eq 2 "$W_RC" "33: --reject-key-prefix matching the loaded id exits 2"
assert_eq 0 "$(req_count 'true')" "33: zero requests"
new_run "45" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": 403, \"date_offset\": 600}]}}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}"
assert_eq 2 "$W_RC" "45: a Date 10 minutes off exits 2"
assert_out "error code=403 reason=clock" "45: prints reason=clock"
new_run "45-past" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": 403, \"date_offset\": -600}]}}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}"
assert_eq 2 "$W_RC" "45: a Date 10 minutes behind exits 2"
for off in 290 -290; do
  new_run "45-in-$off" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": 403, \"date_offset\": $off}]}}"
  seed legacy "$FIX/base.json"
  run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}"
  assert_eq 0 "$W_RC" "45: a Date $off s off (inside the 300 s bound) is refused, rc 0"
  assert_out "refused" "45: a Date $off s off prints refused"
done
new_run "45-nodate" probe-legacy "{$PROBE_PRD, \"overrides\": {\"HEAD:legacy\": [{\"status\": 403, \"no_date\": true}]}}"
seed legacy "$FIX/base.json"
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}"
assert_eq 2 "$W_RC" "45: a 403 without a Date header exits 2"
assert_out "error code=403 reason=date-unreadable" "45: a missing Date is date-unreadable, not clock"
assert_not_out "refused" "45: a missing Date is never refused"
new_run "12-control" probe-legacy "{$PROBE_PRD, \"positive_control\": true}"
seed legacy "$FIX/base.json"; seed soleur "$FIX/base.json"
run_w prd-new probe-legacy --expect refused --expect-key-prefix "${ID_NEW:0:8}" --positive-control soleur
assert_eq 0 "$W_RC" "step 12: new pair refused on legacy with a Soleur positive control exits 0"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "refused")" "$W_OUT" "step 12: prints refused"
assert_eq "HEAD:legacy HEAD:soleur" "$(req_seq)" "step 12: one legacy HEAD then one Soleur HEAD"
assert_eq 0 "$(req_count '.cfg.ident != "new"')" "step 12: both HEADs carried the same pair"
new_run "46" probe-legacy "{$PROBE_PRD, \"positive_control\": true, \"overrides\": {\"HEAD:soleur\": [{\"status\": 403}]}}"
seed legacy "$FIX/base.json"; seed soleur "$FIX/base.json"
run_w prd-new probe-legacy --expect refused --expect-key-prefix "${ID_NEW:0:8}" --positive-control soleur
assert_eq 2 "$W_RC" "46: a failed positive control exits 2"
assert_not_out "refused" "46: no refused verdict without the control"
echo "--- row 36: the poll cap ---"
new_run "36" probe-legacy "{$PROBE_PRD}"
seed legacy "$FIX/base.json"
W_TIMEOUT=10
run_w prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}" --poll 45
W_TIMEOUT=20
assert_eq 1 "$W_RC" "36: STILL-OPEN in time (rc 1, not the timeout's 124)"
n="$(req_count '.kind == "HEAD"')"
assert_eq 0 "$(tv "$n" -le 4)" "36: HEADs <= cap/step + 1 (got $n)"

echo "--- rows 17, 34, 35: usage ---"
usage_case() {
  local label="$1" profile="$2"; shift 2
  new_run "$label" probe-legacy "{$PROBE_PRD}"
  seed legacy "$FIX/base.json"
  run_w "$profile" "$@"
  assert_eq 2 "$W_RC" "$label: usage exits 2 ($*)"
  assert_out "error reason=usage" "$label: prints error reason=usage"
  assert_eq 0 "$(req_count 'true')" "$label: zero requests"
}
usage_case "17-copy" branch copy-and-prove
usage_case "17-copy-one" branch copy-and-prove --expect-key-prefix "${ID_NEW:0:8}"
usage_case "17-verify" branch verify --receipt-sha256 "$BASE_SHA"
usage_case "17-delete" branch delete-destination
usage_case "17-probe" prd-old probe-legacy --expect open
usage_case "17-state" prd-new state-meta --side soleur --receipt-sha256 "$BASE_SHA" --receipt-serial 7 --receipt-lineage "$LIN1"
usage_case "34" prd-old probe-legacy --expect open --expect-key-prefix "${ID_OLD:0:8}" --reject-key-prefix "${ID_NEW:0:8}"
usage_case "35-301" prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}" --poll 301
usage_case "35-0" prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}" --poll 0
usage_case "35-abc" prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}" --poll abc
usage_case "35-open" prd-old probe-legacy --expect open --reject-key-prefix "${ID_NEW:0:8}" --poll 30
usage_case "usage-mode" prd-old no-such-mode
usage_case "usage-control-open" prd-new probe-legacy --expect open --reject-key-prefix "${ID_OLD:0:8}" --positive-control soleur

echo "--- row 18: mode-to-config fit ---"
fit_case() {
  local label="$1" profile="$2"; shift 2
  new_run "$label" copy-and-prove
  seed legacy "$FIX/base.json"
  run_w "$profile" "$@"
  assert_eq 2 "$W_RC" "$label: misfit exits 2"
  assert_out "error reason=misfit" "$label: prints error reason=misfit"
  assert_eq 0 "$(req_count 'true')" "$label: zero requests"
}
fit_case "18-branch-noread" branch-noread "${copy_args[@]}"
fit_case "18-prd-with-read" prd-new-with-read probe-legacy --expect open --reject-key-prefix "${ID_OLD:0:8}"
fit_case "18-equal-prefix" branch-equal "${copy_args[@]}"
fit_case "18-keyprefixes-noread" branch-noread key-prefixes

echo "--- key-prefixes ---"
new_run "key-prefixes" copy-and-prove
run_w branch key-prefixes
assert_eq 0 "$W_RC" "5a: key-prefixes exits 0"
assert_eq "$(printf '%s\n' "new_key_prefix=${ID_NEW:0:8} legacy_read_prefix=${ID_LR:0:8}")" "$W_OUT" "5a: prints both prefixes"
assert_eq 0 "$(req_count 'true')" "5a: zero requests"

new_run "41-etag" verify '{"overrides": {"LIST:soleur": [{"etag": "zz"}]}}'
seed legacy "$FIX/base.json"; seed soleur "$FIX/base.json"
run_w branch "${verify_args[@]}"
assert_eq 2 "$W_RC" "41-etag: an unusable Soleur listing ETag exits 2"
assert_out "error reason=etag side=soleur" "41-etag: prints error reason=etag side=soleur"

# ---- delete-destination ---------------------------------------------------------------------------
delete_args=(delete-destination --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_NEW:0:8}")
zero_deletes() { assert_eq 0 "$(req_count '.kind == "DELETE"')" "$1: zero DELETEs"; }
echo "--- rows 19, 20, 42: delete-destination ---"
new_run "19" delete-destination
seed legacy "$FIX/base.json"; seed soleur "$FIX/base.json"
run_w branch "${delete_args[@]}"
assert_eq 0 "$W_RC" "19: equal hashes, same lineage deletes"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "delete-allowed reason=equal-sha256" "listing empty side=soleur" "deleted")" "$W_OUT" "19: exact output"
assert_eq "GET:soleur GET:legacy HEAD:soleur DELETE:soleur LIST:soleur" "$(req_seq)" "19/42: fresh legacy GET before the DELETE, listing after"
assert_eq 1 "$(req_count '.kind == "DELETE" and (.headers | length == 0)')" "19: one DELETE with no If-Match header"
assert_eq 0 "$(tv ! -f "$RUN/r2/store/soleur.obj")" "19: the destination object is gone"
new_run "19-older" delete-destination
seed legacy "$FIX/serial8.json"; seed soleur "$FIX/base.json"
run_w branch "${delete_args[@]}"
assert_eq 0 "$W_RC" "19: an older destination of the same lineage deletes"
assert_out "delete-allowed reason=not-newer" "19: prints reason=not-newer"
del_case() {
  new_run "$1" delete-destination "$2"
  seed legacy "$3"; seed soleur "$4"
  run_w branch "${delete_args[@]}"
  assert_eq 2 "$W_RC" "$1: exits 2"
  assert_out "$5" "$1: prints '$5'"
  zero_deletes "$1"
  assert_eq 0 "$(tv -f "$RUN/r2/store/soleur.obj")" "$1: the destination object remains"
}
del_case "20a" '{}' "$FIX/base.json" "$FIX/serial8.json" "refused reason=destination-newer"
del_case "20b" '{}' "$FIX/base.json" "$FIX/otherlineage7.json" "refused reason=lineage-differs"
del_case "20c-403" '{"overrides": {"GET:legacy": [{"status": 403}]}}' "$FIX/base.json" "$FIX/base.json" "error code=403 side=legacy"
del_case "20c-404" '{"overrides": {"GET:legacy": [{"status": 404}]}}' "$FIX/base.json" "$FIX/base.json" "error code=404 side=legacy"
del_case "20c-000" '{"overrides": {"GET:legacy": [{"status": 0}]}}' "$FIX/base.json" "$FIX/base.json" "error code=000 side=legacy"
del_case "20d" '{}' "$FIX/not-json.txt" "$FIX/truncated.json" "refused reason=state-unreadable"
# Q-D: a newer legacy copy that lost the key never authorizes deleting the destination.
del_case "20f" '{}' "$FIX/serial8-nokey.json" "$FIX/base.json" "refused reason=validator"
# Q-E i: a broken destination is deletable only while the legacy copy holds the key.
del_case "20g" '{}' "$FIX/no-validator.json" "$FIX/truncated.json" "refused reason=validator"
del_case "20g-twoinst" '{}' "$FIX/two-instances.json" "$FIX/truncated.json" "refused reason=validator"
del_case "20h" '{"overrides": {"GET:soleur": [{"status": 404}]}}' "$FIX/base.json" "$FIX/base.json" "error reason=destination-not-empty side=soleur"
new_run "19-invalid" delete-destination
seed legacy "$FIX/base.json"; seed soleur "$FIX/truncated.json"
run_w branch "${delete_args[@]}"
assert_eq 0 "$W_RC" "Q-E: a truncated destination with a keyed legacy copy deletes"
assert_out "delete-allowed reason=destination-invalid" "Q-E: prints reason=destination-invalid"
assert_eq "GET:soleur GET:legacy HEAD:soleur DELETE:soleur LIST:soleur" "$(req_seq)" "Q-E: the ETag re-read still precedes the DELETE"
assert_eq 0 "$(tv ! -f "$RUN/r2/store/soleur.obj")" "Q-E: the broken destination is gone"
# Q-F (R4 stands): equal serial, different bytes, same lineage, keyed legacy. The destination's only
# writer before step 15 is the copy, so this is a corrupt copy and step 10 must be able to remove it.
new_run "19-equal-serial" delete-destination
seed legacy "$FIX/flipped.json"; seed soleur "$FIX/base.json"
run_w branch "${delete_args[@]}"
assert_eq 0 "$W_RC" "Q-F: equal serial, different bytes deletes (R4: serial not greater)"
assert_out "delete-allowed reason=not-newer" "Q-F: prints reason=not-newer"
assert_eq "GET:soleur GET:legacy HEAD:soleur DELETE:soleur LIST:soleur" "$(req_seq)" "Q-F: the ETag re-read precedes the DELETE"
assert_eq 0 "$(tv ! -f "$RUN/r2/store/soleur.obj")" "Q-F: the corrupt copy is gone"
# Q-E ii: no destination object, nothing to delete; the empty listing is proved.
new_run "19-absent" delete-destination
seed legacy "$FIX/base.json"
run_w branch "${delete_args[@]}"
assert_eq 0 "$W_RC" "Q-E: an absent destination exits 0"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "absent" "listing empty side=soleur")" "$W_OUT" "Q-E: absent exact output"
assert_eq "GET:soleur LIST:soleur" "$(req_seq)" "Q-E: absent sends one GET and one listing"
zero_deletes "Q-E absent"
del_case "20e" '{"overrides": {"HEAD:soleur": [{"etag": "00112233445566778899aabbccddeeff"}]}}' "$FIX/base.json" "$FIX/base.json" "refused reason=destination-changed"
# The ETag the D1 re-read compares must be usable: equal unusable ETags on GET and HEAD still refuse.
del_case "20i" '{"overrides": {"GET:soleur": [{"etag": "zz"}], "HEAD:soleur": [{"etag": "zz"}]}}' "$FIX/base.json" "$FIX/base.json" "refused reason=etag side=soleur"
# A truncated listing behind an absent object is never "absent".
del_case "20j" '{"overrides": {"GET:soleur": [{"status": 404}], "LIST:soleur": [{"truncated": true}]}}' "$FIX/base.json" "$FIX/base.json" "error reason=destination-not-empty side=soleur"
# tee's status: a read whose tee died is a transfer error, never a parsed destination (and never absent).
new_run "20k-tee" delete-destination
seed legacy "$FIX/base.json"; seed soleur "$FIX/base.json"
assert_fixture_dir "$RUN"; : >"$RUN/r2/tee-fail"
run_w branch "${delete_args[@]}"
assert_eq 2 "$W_RC" "20k: a read whose tee exits 141 exits 2"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "error code=200 reason=transfer side=soleur")" "$W_OUT" "20k: exact output"
zero_deletes "20k"
assert_eq 0 "$(tv -f "$RUN/r2/store/soleur.obj")" "20k: the destination object remains"
new_run "20l-tee404" delete-destination '{"overrides": {"GET:soleur": [{"status": 404}]}}'
seed legacy "$FIX/base.json"
assert_fixture_dir "$RUN"; : >"$RUN/r2/tee-fail"
run_w branch "${delete_args[@]}"
assert_eq 2 "$W_RC" "20l: a 404 whose tee exits 141 exits 2, not absent"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "error code=404 side=soleur")" "$W_OUT" "20l: exact output"
zero_deletes "20l"
# R-5: a validator that did not finish is unreadable, never "not a state": no DELETE on a newer-or-equal copy.
new_run "20m-jq137" delete-destination
seed legacy "$FIX/flipped.json"; seed soleur "$FIX/base.json"
assert_fixture_dir "$RUN"; printf '137\n' >"$RUN/r2/jq-rc-once"
run_w branch "${delete_args[@]}"
assert_eq 2 "$W_RC" "20m: a killed validator on the destination exits 2"
assert_out "refused reason=state-unreadable" "20m: prints refused reason=state-unreadable"
zero_deletes "20m"
assert_eq 0 "$(tv -f "$RUN/r2/store/soleur.obj")" "20m: the destination object remains"
# S-2: jq rc 2 is a usage error (the validator never ran): unreadable, never "not a state".
new_run "20p-jq2" delete-destination
seed legacy "$FIX/flipped.json"; seed soleur "$FIX/base.json"
assert_fixture_dir "$RUN"; printf '2\n' >"$RUN/r2/jq-rc-once"
run_w branch "${delete_args[@]}"
assert_eq 2 "$W_RC" "20p: jq rc 2 on the destination exits 2"
assert_out "refused reason=state-unreadable" "20p: prints refused reason=state-unreadable"
zero_deletes "20p"
# R-5: rc 5 WITH output is not the parse-error shape: unreadable.
new_run "20q-jq5out" delete-destination
seed legacy "$FIX/flipped.json"; seed soleur "$FIX/base.json"
assert_fixture_dir "$RUN"; printf '5 invalid\n' >"$RUN/r2/jq-rc-once"
run_w branch "${delete_args[@]}"
assert_eq 2 "$W_RC" "20q: jq rc 5 with output on the destination exits 2"
assert_out "refused reason=state-unreadable" "20q: prints refused reason=state-unreadable"
zero_deletes "20q"
# R-5: jq's input parse error (rc 5, no output) is the validator's verdict "not a state".
new_run "20n-jq5" delete-destination
seed legacy "$FIX/flipped.json"; seed soleur "$FIX/base.json"
assert_fixture_dir "$RUN"; printf '5\n' >"$RUN/r2/jq-rc-once"
run_w branch "${delete_args[@]}"
assert_eq 0 "$W_RC" "20n: a parse-error verdict with a keyed legacy copy deletes"
assert_out "delete-allowed reason=destination-invalid" "20n: prints reason=destination-invalid"

# ---- state-meta -----------------------------------------------------------------------------------
STATE_PRD='"expect": {"legacy": "old", "soleur": "new"}, "side": "soleur"'
state_args=(state-meta --side soleur --expect-key-prefix "${ID_NEW:0:8}" --receipt-sha256 "$BASE_SHA" --receipt-serial 7 --receipt-lineage "$LIN1")
state_case() {
  new_run "$1" state-meta "{$STATE_PRD}"
  seed soleur "$2"
  run_w prd-new "${state_args[@]}"
  assert_eq "$3" "$W_RC" "$1: rc $3"
  assert_out "$4" "$1: prints '$4'"
  assert_eq "GET:soleur" "$(req_seq)" "$1: one GET of the chosen side"
}
echo "--- rows 21, 37-40: state-meta ---"
state_case "37" "$FIX/base.json" 0 "before-boundary etag=$BASE_MD5"
state_case "38" "$FIX/serial9.json" 0 "after-boundary serial=9"
state_case "21" "$FIX/serial5.json" 1 "unknown"
state_case "39" "$FIX/flipped.json" 1 "unknown"
state_case "40" "$FIX/otherlineage9.json" 1 "unknown"
state_case "21-notjson" "$FIX/not-json.txt" 1 "unknown"
for st in 403 404 0; do
  new_run "37-get-$st" state-meta "{$STATE_PRD, \"overrides\": {\"GET:soleur\": [{\"status\": $st}]}}"
  seed soleur "$FIX/base.json"
  run_w prd-new "${state_args[@]}"
  assert_eq 2 "$W_RC" "37: a state-meta GET answered $st exits 2"
  assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "error code=$(printf '%03d' "$st") side=soleur")" "$W_OUT" "37: a state-meta GET answered $st prints exactly the error, never before-boundary"
done
new_run "37-etag" state-meta "{$STATE_PRD, \"overrides\": {\"GET:soleur\": [{\"etag\": \"zz\"}]}}"
seed soleur "$FIX/base.json"
run_w prd-new "${state_args[@]}"
assert_eq 2 "$W_RC" "37-etag: an unusable ETag on a receipt-equal object exits 2"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "error reason=etag side=soleur")" "$W_OUT" "37-etag: exact output"
new_run "37-tee" state-meta "{$STATE_PRD}"
seed soleur "$FIX/base.json"
assert_fixture_dir "$RUN"; : >"$RUN/r2/tee-fail"
run_w prd-new "${state_args[@]}"
assert_eq 2 "$W_RC" "37-tee: a read whose tee exits 141 exits 2"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "error code=200 reason=transfer side=soleur")" "$W_OUT" "37-tee: exact output, never before-boundary"
# R-4: the 404 allowance is an argument, never the environment.
new_run "20o-env404" state-meta "{$STATE_PRD, \"overrides\": {\"GET:soleur\": [{\"status\": 404}]}}"
W_EXTRA_ENV=(READ_ALLOW_404=1)
run_w prd-new "${state_args[@]}"
W_EXTRA_ENV=()
assert_eq 2 "$W_RC" "20o: an inherited READ_ALLOW_404=1 does not make a state-meta 404 absent"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_NEW:0:8}" "error code=404 side=soleur")" "$W_OUT" "20o: exact output"
assert_eq 0 "$(grep -c READ_ALLOW_404 "$WRAPPER" || true)" "20o: READ_ALLOW_404 appears nowhere in the wrapper"
new_run "state-legacy" state-meta '{"expect": {"legacy": "old", "soleur": "new"}, "side": "legacy"}'
seed legacy "$FIX/base.json"
run_w prd-old state-meta --side legacy --expect-key-prefix "${ID_OLD:0:8}" --receipt-sha256 "$BASE_SHA" --receipt-serial 7 --receipt-lineage "$LIN1"
assert_eq 0 "$W_RC" "state-meta --side legacy reads the legacy object"
assert_eq "GET:legacy" "$(req_seq)" "state-meta --side legacy: one legacy GET"

# ---- row 48: shell hardening ---------------------------------------------------------------------
echo "--- row 48: xtrace, BASH_XTRACEFD, the seam ---"
new_run "48-xtrace" copy-and-prove
seed legacy "$FIX/base.json"
W_BASH_FLAGS=(-x)
POST_RUN_MODE=raw run_w branch "${copy_args[@]}"
W_BASH_FLAGS=()
assert_eq 78 "$W_RC" "48: xtrace exits 78"
assert_eq 0 "$(req_count 'true')" "48: xtrace, zero requests"
new_run "48-no-p" copy-and-prove
seed legacy "$FIX/base.json"
W_P_FLAG=()
POST_RUN_MODE=raw run_w branch "${copy_args[@]}"
W_P_FLAG=(-p)
assert_eq 78 "$W_RC" "48: a launch without bash -p exits 78 (ruling Q-H)"
assert_eq 0 "$(req_count 'true')" "48: without -p, zero requests"
FATAL_P='[FATAL] run only in the launch shape --help prints (/usr/bin/bash --noprofile --norc -p)'
assert_eq "$FATAL_P" "$(cat "$RUN/err")" "48: without -p, stderr is exactly the FATAL line"
new_run "48-no-p-set" copy-and-prove
seed legacy "$FIX/base.json"
W_P_FLAG=(); W_ENV_PREFIX=('BASH_FUNC_set%%=() { builtin printf "PLANTED-SET\n" >&2; }')
POST_RUN_MODE=raw run_w branch "${copy_args[@]}"
W_P_FLAG=(-p); W_ENV_PREFIX=()
assert_eq 78 "$W_RC" "48: a planted set function without -p still exits 78 (the refusal precedes set)"
assert_eq "$FATAL_P" "$(cat "$RUN/err")" "48: planted set, stderr is exactly the FATAL line"
assert_eq 0 "$(req_count 'true')" "48: planted set, zero requests"
new_run "48-no-p-exit" copy-and-prove
seed legacy "$FIX/base.json"
W_P_FLAG=(); W_ENV_PREFIX=('BASH_FUNC_exit%%=() { :; }' '__r2_refused=1')
POST_RUN_MODE=raw run_w branch "${copy_args[@]}"
W_P_FLAG=(-p); W_ENV_PREFIX=()
assert_eq 0 "$(tv "$W_RC" -ne 0)" "48: a planted exit function without -p still ends the run non-zero (R-8)"
assert_eq 0 "$(req_count 'true')" "48: planted exit, zero requests"
new_run "48-xtracefd" copy-and-prove
seed legacy "$FIX/base.json"
W_EXTRA_ENV=(BASH_XTRACEFD=2)
POST_RUN_MODE=raw run_w branch "${copy_args[@]}"
W_EXTRA_ENV=()
assert_eq 78 "$W_RC" "48: BASH_XTRACEFD exits 78"
assert_eq 0 "$(req_count 'true')" "48: BASH_XTRACEFD, zero requests"
new_run "48-seam" probe-legacy "{$PROBE_PRD}"
seed legacy "$FIX/base.json"
POST_RUN_MODE=raw run_w realish probe-legacy --expect open --reject-key-prefix "${ID_NEW:0:8}"
assert_eq 78 "$W_RC" "48: the seam with a non-synthesized credential exits 78"
assert_eq 0 "$(req_count 'true')" "48: seam refusal, zero requests"

# ---- row 49: the launch shape in --help and the runbook -------------------------------------------
echo "--- row 49: launch shape ---"
new_run "49-help" copy-and-prove
POST_RUN_MODE=raw run_w none --help
assert_eq 0 "$W_RC" "49: --help exits 0"
HELP="$(cat "$RUN/out")"
LAUNCH="-- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p "
# launch_violations <file> [exempt lines...]: command lines (starting with `doppler run`) that lack
# --no-fallback or the env -u launch. Exemptions are exact whole-line matches.
launch_violations() {
  local file="$1" line trimmed bad=0 total=0 e skip
  shift
  while IFS= read -r line; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    [[ "$trimmed" == "doppler run"* ]] || continue
    skip=0
    for e in "$@"; do [[ "$trimmed" == "$e" ]] && skip=1; done
    [[ "$skip" == 1 ]] && continue
    total=$((total + 1))
    if [[ "$trimmed" != *"--no-fallback"* || "$trimmed" != *"$LAUNCH"* ]]; then bad=$((bad + 1)); fi
  done <"$file"
  printf '%s %s' "$bad" "$total"
}
read -r bad total <<<"$(launch_violations "$RUN/out")"
assert_eq 0 "$bad" "49: every doppler run line in --help carries --no-fallback and the env -u launch"
assert_eq 0 "$(tv "$total" -ge 9)" "49: --help carries at least 9 launch lines (got $total)"
DR_B="doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY ${LAUNCH}scripts/r2-state-move.sh"
DR_P="doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY ${LAUNCH}scripts/r2-state-move.sh"
for cmd in \
  "$DR_B key-prefixes" \
  "$DR_P probe-legacy --expect open --reject-key-prefix <new_key_prefix>" \
  "$DR_B copy-and-prove --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>" \
  "$DR_P probe-legacy --expect refused --expect-key-prefix <old_key_prefix> --poll 300" \
  "$DR_B verify --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex>" \
  "$DR_B delete-destination --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>" \
  "$DR_P probe-legacy --expect refused --expect-key-prefix <new_key_prefix> --positive-control soleur" \
  "$DR_P state-meta --side soleur --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>"; do
  if [[ "$HELP" == *"$cmd"* ]]; then assert_eq 0 0 "49: --help quotes ${cmd##*r2-state-move.sh }"
  else assert_eq "in --help" "missing" "49: --help quotes ${cmd##*r2-state-move.sh }"; fi
done
if [[ -f "$RUNBOOK" ]]; then
  read -r bad total <<<"$(launch_violations "$RUNBOOK" \
    "doppler run clean --dry-run --all" "doppler run clean --all" \
    "doppler run --help | grep -c -- '--no-fallback'")"
  assert_eq 0 "$bad" "49: every doppler run line in the runbook carries --no-fallback and the env -u launch"
  assert_eq 0 "$(tv "$total" -ge 9)" "49: the runbook carries at least 9 launch lines (got $total)"
else
  assert_eq "runbook present" "runbook missing" "49: $RUNBOOK exists"
fi

# ---- structural rows on the wrapper source (fix round 2) ---------------------------------------------
echo "--- structural: refusal guards, the 404 allowance, help reasons ---"
n_exit_all="$(grep -vE '^[[:space:]]*#' "$WRAPPER" | grep -cE '(^|[;[:space:]])exit 78([;[:space:]]|$)' || true)"
n_guard="$(grep -cF ': "${!:?refusal bypassed}"' "$WRAPPER" || true)"
assert_eq 0 "$(tv "$n_exit_all" -ge 5)" "R-8: the wrapper has its five exit 78 refusals (got $n_exit_all)"
assert_eq "$n_exit_all" "$n_guard" "R-8: every exit 78 is followed by the \${!:?} guard"
assert_eq 1 "$(grep -cE 'read_object .* allow-404$' "$WRAPPER" || true)" "R-4: exactly one read passes allow-404"
assert_eq 1 "$(grep -cF 'read_object soleur "$MAIN_ID" "$MAIN_SECRET" allow-404' "$WRAPPER" || true)" "R-4: the one allow-404 read is delete-destination's Soleur read"

# ---- the runbook's progress-comment vocabulary is the wrapper's say vocabulary ---------------------
echo "--- runbook reason/verdict lists match the wrapper's say vocabulary ---"
if [[ -f "$RUNBOOK" ]]; then
words_of() { tr ' ' '\n' | sed '/^$/d' | sort -u; }
w_reasons="$(sed -nE 's/^SAY_REASONS\+?="([^"]*)"$/\1/p' "$WRAPPER" | tr '\n' ' ' | words_of)"
w_words="$(sed -nE 's/^SAY_WORDS\+?="([^"]*)"$/\1/p' "$WRAPPER" | tr '\n' ' ' | words_of)"
rb_reasons="$(sed -nE 's/^- `reason`: `\^\(([^)]*)\)\$`$/\1/p' "$RUNBOOK" | tr '|' ' ' | words_of)"
rb_verdicts="$(sed -nE 's/^- `verdict`: `\^\(([^)]*)\)\$`$/\1/p' "$RUNBOOK" | tr '|' ' ' | words_of)"
assert_eq 0 "$(tv -n "$w_reasons" -a -n "$rb_reasons")" "vocab: both reason lists were read"
assert_eq "$w_reasons" "$rb_reasons" "vocab: the runbook reason list is exactly SAY_REASONS"
labels="$(printf '%s\n' loaded listing put sha256 lineage serial | sort -u)"
missing="$(comm -23 <(comm -23 <(printf '%s\n' "$w_words") <(printf '%s\n' "$labels")) <(printf '%s\n' "$rb_verdicts"))"
assert_eq 0 "$(tv -n "$rb_verdicts")" "vocab: the runbook verdict list was read"
assert_eq "" "$missing" "vocab: every SAY_WORDS verdict word (labels excepted) is in the runbook verdict list"
rb_only="$(printf '%s\n' fingerprint=DIFFER fingerprint=equal fingerprint=unreadable heartbeat-unreadable log-unreadable resumed | sort -u)"
want_verdicts="$( { comm -23 <(printf '%s\n' "$w_words") <(printf '%s\n' "$labels"); printf '%s\n' "$rb_only"; } | sort -u)"
assert_eq "$want_verdicts" "$rb_verdicts" "vocab: the runbook verdict list is exactly SAY_WORDS minus labels plus the runbook's own reads"
help_reasons="$(grep -oE 'reason=[a-z0-9-]+' <<<"$HELP" | sed 's/^reason=//' | sort -u || true)"
assert_eq 0 "$(tv -n "$help_reasons")" "vocab: --help names reasons"
assert_eq "" "$(comm -23 <(printf '%s\n' "$help_reasons") <(printf '%s\n' "$w_reasons"))" "vocab: every reason --help names is in SAY_REASONS"
else
  assert_eq "runbook present" "runbook missing" "vocab: $RUNBOOK exists"
fi

# ---- the wire: the endpoint Terraform reads is the host the wrapper copies to ----------------------
echo "--- main.tf endpoint equals the wrapper's Soleur host ---"
tf_host="$(sed -nE 's/^[[:space:]]*endpoints[[:space:]]*=[[:space:]]*\{[[:space:]]*s3[[:space:]]*=[[:space:]]*"([^"]+)".*$/\1/p' "$REPO_ROOT/apps/web-platform/infra/git-data-root-key/main.tf")"
w_host="$(sed -nE 's/^readonly SOLEUR_HOST="([^"]+)"$/\1/p' "$WRAPPER")"
assert_eq 0 "$(tv -n "$tf_host" -a "$(printf '%s\n' "$tf_host" | wc -l)" -eq 1)" "wire: main.tf carries exactly one endpoints.s3"
assert_eq "https://$SOLEUR_HOSTNAME" "$tf_host" "wire: main.tf endpoints.s3 is the Soleur account host"
assert_eq "$tf_host" "$w_host" "wire: the wrapper's SOLEUR_HOST equals main.tf endpoints.s3"

# ---- S.floor: the suite's own floor call (AC9b survivors H3c/H3d/H3e, 2026-12-13) -----------------
# Exactly one column-0 `print_results <N>` call, no bare one, and N at least R2SM_FLOOR_MIN. The
# minimum is a separate literal so a mutant that lowers the floor alone is caught.
R2SM_FLOOR_MIN=1343
_self="${BASH_SOURCE[0]}"
_floor_lines="$(grep -cE '^print_results [0-9]+$' "$_self" || true)"
_bare_lines="$(grep -cE '^[[:space:]]*print_results[[:space:]]*$' "$_self" || true)"
_floor_val="$(sed -n 's/^print_results \([0-9][0-9]*\)$/\1/p' "$_self" | head -1)"
_floor_ok=0
if [[ "$_floor_lines" == 1 && "$_bare_lines" == 0 && -n "$_floor_val" ]] && (( _floor_val >= R2SM_FLOOR_MIN )); then
  _floor_ok=1
fi
assert_eq 1 "$_floor_ok" "S.floor: one print_results <N> with N >= $R2SM_FLOOR_MIN, no bare call (floored=$_floor_lines bare=$_bare_lines N=${_floor_val:-none})"

# ---- row 23: suite-wide legacy write count --------------------------------------------------------
echo "--- row 23: suite-wide ---"
assert_eq 0 "$LEGACY_WRITES" "23: zero PUT/DELETE/POST requests reached the legacy host across every run"
assert_eq 0 "$(tv "$RUN_N" -ge 70)" "floor: at least 70 wrapper runs executed (got $RUN_N)"

print_results 1343
