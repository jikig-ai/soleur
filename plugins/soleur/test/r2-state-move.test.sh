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
# P4 (plan §Guard 2 G1-G26 and H0-H7, §Guard 3 W2-W10 and WH1-WH2, CTO P4-27): every P3 row runs with
# `--group privileged` (run_w inserts it; H7). The fake also models the shared group: the group is part
# of the closed-set tuple, bodies are read, written and deleted only for copy-set keys, and a tenant
# or native key is never read, written or deleted. Guard 3 scans every .tf and .tf.json under apps/
# and infra/ for s3 backends and remote states on soleur-terraform-state or soleur-terraform-state-pr-readable
# (per-bucket root membership is enforced by G9a in test-infra-privileged-tier-census.sh).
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
# P4, the shared group: the plan's copy set in index order 1-9 (the suite's own literal, the oracle the
# wrapper's SHARED_COPY_KEYS is compared to), the excluded set and the native set (CTO P4-27).
S_BUCKET="soleur-terraform-state"
S_COPY=(
  "web-platform/terraform.tfstate"
  "web-platform/sentry/terraform.tfstate"
  "web-platform/lb-staging/terraform.tfstate"
  "web-platform/rung2-rehearsal/terraform.tfstate"
  "web-platform/inngest-provision-rehearsal/terraform.tfstate"
  "github/terraform.tfstate"
  "rundevoo-run/terraform.tfstate"
  "cla-evidence/terraform.tfstate"
  "keyward/terraform.tfstate"
)
S_EXCL=("telegram-bridge/terraform.tfstate")
S_NATIVE=(
  "factory-orchestrator/terraform.tfstate"
  "stage0-cpx32-conformance/terraform.tfstate"
  "web-platform/cf-sandbox-trial/terraform.tfstate"
  "web1-luks-rehearsal/terraform.tfstate"
)
# The validator pins in index order 1-9, the suite's own literal (the oracle the wrapper's
# SHARED_VALIDATORS is compared to), from the 09:47Z P2 inventory (confirmed 10:17Z after the re-pin):
# indices 3-5 hold no resources. Index 8 re-pinned at P6 (2026-12-21 Tier-A state list of
# apps/cla-evidence/infra): the bucket, since P6 forgot the two cla-evidence API tokens.
# The PII allowlist, the suite's own literal: the operator domains plus exactly the one vendor domain the
# CLO allowed (disposition (a)); any other domain is a widening the ruling did not grant.
S_PII_ALLOW="soleur.ai jikigai.com jikig.ai github.com sentry.io dmarc.postmarkapp.com"
S_VALID=(
  "populated hcloud_network.private"
  "populated sentry_cron_monitor.scheduled_terraform_drift"
  "empty"
  "empty"
  "empty"
  "populated github_repository_ruleset.ci_required"
  "populated cloudflare_zone.rundevoo_run"
  "populated cloudflare_r2_bucket.cla_evidence"
  "populated cloudflare_account_token.keyward_watch"
)
TENANT_CANARY="tncanary$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"
PII_CANARY="piicanary$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')@example.invalid"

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
import base64, hashlib, json, os, re, sys, time, urllib.parse
from email.utils import formatdate

STATE = sys.modules["__main__"].STATE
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
# The group is part of the closed set (P4 Guard 2 Assembly): a shared run that reaches the
# privileged bucket, or a privileged run that reaches the shared one, is refused here.
GROUP = sc.get("group", "privileged")
okey = None
if GROUP == "privileged":
    if bucket != sc["bucket"]:
        refuse("bucket")
    if path is None and query == "?list-type=2" and method == "GET":
        kind = "LIST"
    elif path == "/" + sc["key"] and query is None:
        kind = method
        okey = sc["key"]
    else:
        refuse("url-path")
else:
    SH = sc["shared"]
    if path is None and query == "?list-type=2" and method == "GET":
        if bucket == sc["bucket"]:
            kind = "LIST"
        elif bucket == SH["privileged_bucket"]:
            kind = "LISTP"
        else:
            refuse("bucket")
    elif bucket != sc["bucket"]:
        refuse("bucket")
    elif path and query is None and re.fullmatch(r"/[A-Za-z0-9._/-]{1,1024}", path):
        kind = method
        okey = path[1:]
    else:
        refuse("url-path")

MODEL = {
    "copy-and-prove": {("LIST", "legacy"), ("LIST", "soleur"), ("GET", "legacy"), ("PUT", "soleur"), ("GET", "soleur")},
    "verify": {("LIST", "legacy"), ("LIST", "soleur"), ("GET", "legacy"), ("GET", "soleur")},
    "delete-destination": {("GET", "soleur"), ("GET", "legacy"), ("HEAD", "soleur"), ("DELETE", "soleur"), ("LIST", "soleur")},
    "probe-legacy": {("HEAD", "legacy")} | ({("HEAD", "soleur")} if sc.get("positive_control") else set()),
    "state-meta": {("GET", sc.get("side", "soleur"))},
}
if GROUP != "privileged":
    MODEL["inventory"] = {("LIST", sc.get("side", "legacy")), ("GET", sc.get("side", "legacy"))}
    MODEL["probe-scope"] = {("LISTP", "soleur"), ("LIST", "soleur")}
if (kind, side) not in MODEL.get(sc["mode"], set()):
    refuse("unmodelled:%s:%s:%s" % (sc["mode"], kind, side))

def key_class(k):
    if k.startswith("tenants/"):
        return "tenant"
    for cls, name in (("root", "copy"), ("excluded", "excluded"), ("native", "native")):
        if k in SH[name]:
            return cls
    return "unknown"

# Per-key closed set (P4): bodies are read, written and deleted only for copy-set keys. The one
# exception is inventory's legacy read of the excluded key. A tenant or native key is never read,
# written or deleted (G11, G12, P4-27); the probe HEADs index 1 only.
if GROUP != "privileged" and okey is not None:
    kc = key_class(okey)
    if kind == "HEAD" and sc["mode"] == "probe-legacy":
        if okey != SH["copy"][0]:
            refuse("key:HEAD:%s" % kc)
    else:
        allowed = {"root"}
        if kind == "GET" and sc["mode"] == "inventory" and side == "legacy":
            allowed = {"root", "excluded"}
        if kc not in allowed:
            refuse("key:%s:%s:%s" % (kind, side, kc))

o = opts.get("-o")
if kind in ("HEAD", "PUT", "DELETE", "LISTP"):
    if o != "/dev/null":
        refuse("output:%s:%s" % (kind, o))
elif kind == "LIST":
    if o != "-" and not (sc["mode"] == "probe-scope" and o == "/dev/null"):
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
# Shared runs: a per-key override list ("GET:soleur:<key>") counts that key's requests only and is
# merged over the per-kind one.
if GROUP != "privileged" and okey is not None:
    kpath = os.path.join(cdir, ("%s_%s_" % (kind, side)) + urllib.parse.quote(okey, safe=""))
    kcount = 1
    if os.path.exists(kpath):
        with open(kpath) as fh:
            kcount = int(fh.read()) + 1
    with open(kpath, "w") as fh:
        fh.write(str(kcount))
    kovs = sc.get("overrides", {}).get("%s:%s:%s" % (kind, side, okey), [])
    if kcount - 1 < len(kovs) and isinstance(kovs[kcount - 1], dict):
        ov = dict(ov, **kovs[kcount - 1])

if GROUP == "privileged":
    store = os.path.join(STATE, "store", side + ".obj")
elif okey is not None:
    store = os.path.join(STATE, "store", side, urllib.parse.quote(okey, safe=""))
else:
    store = os.path.join(STATE, "store", side, "-no-object-")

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
    return listing_xml(rows, ov)

def listing_shared(ov):
    if "raw" in ov:
        return ov["raw"].encode()
    d = os.path.join(STATE, "store", side)
    keys = {urllib.parse.unquote(n) for n in os.listdir(d)} if os.path.isdir(d) else set()
    keys |= set(ov.get("extra_keys", []))
    keys -= set(ov.get("drop_keys", []))
    rows = []
    for k in sorted(keys):
        p = os.path.join(d, urllib.parse.quote(k, safe=""))
        if os.path.exists(p):
            with open(p, "rb") as fh:
                b = fh.read()
            size, et = len(b), hashlib.md5(b).hexdigest()
        else:
            size, et = 17, hashlib.md5(k.encode()).hexdigest()
        rows.append((k, ov.get("size_for", {}).get(k, size), ov.get("etag_for", {}).get(k, et)))
    if sc.get("reorder"):
        rows.reverse()
    return listing_xml(rows, ov)

def listing_xml(rows, ov):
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
elif kind == "LISTP":
    # The shared pairs are scoped to the shared bucket: the privileged bucket refuses them.
    status = sc.get("listp_status", 403)
elif not auth_ok:
    status = 403

if status == 200:
    if kind == "LIST":
        body = listing(ov) if GROUP == "privileged" else listing_shared(ov)
        rh.append(("Content-Type", "application/xml"))
    elif kind == "LISTP":
        body = listing_xml([], ov)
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
            os.makedirs(os.path.dirname(store), exist_ok=True)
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
                              "kind": kind, "side": side, "key": okey, "headers": sorted(hdrs), "status": status, "o": o})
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
  # The fake is compiled once per suite run (FAKE_MOD): compiling its source on every request cost more than the request.
  printf '#!/usr/bin/python3 -I\nimport sys\nSTATE = "%s"\nsys.path.insert(0, "%s")\nimport fake_r2\n' "$s" "$FAKE_MOD" >"$t/curl"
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

FAKE_MOD="$SUITE_ROOT/fake-mod"
assert_fixture_dir "$FAKE_MOD"
mkdir -p "$FAKE_MOD"
printf '%s\n' "$FAKE_CURL_SRC" >"$FAKE_MOD/fake_r2.py"
/usr/bin/python3 -I -m py_compile "$FAKE_MOD/fake_r2.py"

RUN_N=0
RUN=""
# new_run <label> <mode> [scenario JSON merged over the defaults]
new_run() {
  RUN_N=$((RUN_N + 1))
  RUN="$SUITE_ROOT/run$RUN_N"
  assert_fixture_dir "$RUN"
  RUN_LABEL="$1"
  SHARED_RUN=0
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
SHARED_RUN=0
# H7: every P3 row runs with `--group privileged`, inserted by run_w right after the mode. A shared
# row sets W_GROUP itself (run_s, run_t); the G1 rows set it empty. W_NAMES picks the variable names
# the main pair is exported under: gd (GIT_DATA_ROOT_STATE_AWS_*, privileged), tf (TF_STATE_AWS_*,
# shared) or aws (AWS_*, Tier-A).
W_GROUP=(--group privileged)
W_NAMES=gd
# run_w <profile> <mode> [wrapper args...]. Profiles: branch | branch-swapped | branch-noread | prd-old |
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
      case "$W_NAMES" in
        tf) export TF_STATE_AWS_ACCESS_KEY_ID="$main_id" TF_STATE_AWS_SECRET_ACCESS_KEY="$main_sec" ;;
        aws) export AWS_ACCESS_KEY_ID="$main_id" AWS_SECRET_ACCESS_KEY="$main_sec" ;;
        *) export GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID="$main_id" GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY="$main_sec" ;;
      esac
    fi
    if [[ "$with_lr" == 1 ]]; then
      export R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID="$lr_id"
      export R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY="$lr_sec"
    fi
    local kv
    for kv in "${W_EXTRA_ENV[@]}"; do export "${kv?}"; done
    exec /usr/bin/env "${W_ENV_PREFIX[@]}" /usr/bin/timeout "$W_TIMEOUT" /usr/bin/bash --noprofile --norc "${W_P_FLAG[@]}" "${W_BASH_FLAGS[@]}" "$WRAPPER" "$1" "${W_GROUP[@]}" "${@:2}"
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
  if [[ "$SHARED_RUN" == 1 ]]; then
    # G12/G13/G25: no key name (root, excluded or native), tenant canary or pii canary in stdout or
    # stderr; keys are printed by index only, and the index is always ^[0-9]{1,3}$.
    hits=""
    for s in "${S_COPY[@]}" "${S_EXCL[@]}" "${S_NATIVE[@]}" "$TENANT_CANARY" "$PII_CANARY"; do
      for f in "$RUN/out" "$RUN/err"; do
        if grep -qF -- "$s" "$f"; then hits+=" ${f##*/}:$s"; fi
      done
    done
    inv "$(tv -z "$hits")" "G12/G13: no key name, tenant canary or pii canary in stdout/stderr" "$hits"
    hits="$(grep -oE 'index=[^ ]*' "$RUN/out" | grep -vE '^index=[0-9]{1,3}$' || true)"
    inv "$(tv -z "$hits")" "G13: every printed index matches ^[0-9]{1,3}$" "$hits"
    rc=0
    grep -rqF -- "$PII_CANARY" "$RUN/tmp" "$RUN/cwd" "$RUN/home" || rc=$?
    inv "$(tv "$rc" != 0)" "G25: the pii canary is in no file under TMPDIR, cwd or HOME"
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

# ==== P4: the shared group (plan §Guard 2 rows G1-G26, H0-H7; CTO P4-27 native rows) =================
echo "=== P4: --group shared (Guard 2) ==="

# ARR_DEF: the one bash-array literal parser. warr_text(text, name) returns the quoted elements of a
# `readonly -a <name>=( ... )` literal ([] when the literal is absent). wrapper_array (Guard 2) and
# WIRE_PY (Guard 3) both prepend it, so the two guards cannot disagree about the copy set (PAT-5).
read -r -d '' ARR_DEF <<'PY' || true
import re
def warr_text(text, name):
    m = re.search(r"(?m)^[ \t]*(?:readonly[ \t]+-a[ \t]+)?" + re.escape(name) + r"=\(([^)]*)\)", text)
    if not m:
        return []
    body = "\n".join(line.split("#", 1)[0] for line in m.group(1).split("\n"))
    return re.findall(r'"([^"]*)"', body)
PY
# wrapper_array <name> <file>: those elements, one per line (nothing when the literal is absent).
read -r -d '' ARR_PY <<'PY' || true
import sys
sys.stdout.write("".join(v + "\n" for v in warr_text(open(sys.argv[2], encoding="utf-8").read(), sys.argv[1])))
PY
wrapper_array() { /usr/bin/python3 -I -c "$ARR_DEF"$'\n'"$ARR_PY" "$1" "$2"; }
json_arr() { if (($#)); then printf '%s\n' "$@" | jq -R . | jq -sc .; else printf '[]'; fi; }

mapfile -t W_COPY < <(wrapper_array SHARED_COPY_KEYS "$WRAPPER")
mapfile -t W_VALID < <(wrapper_array SHARED_VALIDATORS "$WRAPPER")
mapfile -t W_EXCL < <(wrapper_array SHARED_EXCLUDED_KEYS "$WRAPPER")
mapfile -t W_NATIVE < <(wrapper_array SHARED_NATIVE_KEYS "$WRAPPER")
echo "--- the shared constants block ---"
assert_eq "$(printf '%s\n' "${S_COPY[@]}")" "$(printf '%s\n' "${W_COPY[@]}")" "P4: SHARED_COPY_KEYS is the plan's nine root keys in index order 1-9"
assert_eq "$(printf '%s\n' "${S_EXCL[@]}")" "$(printf '%s\n' "${W_EXCL[@]}")" "P4: SHARED_EXCLUDED_KEYS is exactly telegram-bridge"
assert_eq "$(printf '%s\n' "${S_NATIVE[@]}")" "$(printf '%s\n' "${W_NATIVE[@]}")" "P4-27: SHARED_NATIVE_KEYS is exactly the factory-orchestrator key"
assert_eq 9 "${#W_VALID[@]}" "P4: one validator pin per index (got ${#W_VALID[@]})"
w_pii_lines="$(grep -c '^readonly PII_ALLOW_DOMAINS=' "$WRAPPER" || true)"
assert_eq 1 "$w_pii_lines" "CLO P2-PII: the wrapper defines PII_ALLOW_DOMAINS exactly once"
assert_eq "$S_PII_ALLOW" "$(sed -n 's/^readonly PII_ALLOW_DOMAINS="\([^"]*\)"$/\1/p' "$WRAPPER")" "CLO P2-PII: PII_ALLOW_DOMAINS is exactly the suite's allowlist (a closed set)"
assert_eq "$(printf '%s\n' "${S_VALID[@]}")" "$(printf '%s\n' "${W_VALID[@]}")" "P2 re-pin: SHARED_VALIDATORS is the suite's pin list in index order 1-9 (3-5 empty, 8 the cla-evidence bucket since P6)"
bad_pins=""
for v in "${W_VALID[@]}"; do [[ "$v" =~ ^(populated\ [a-z0-9_]+\.[a-z0-9_]+|empty)$ ]] || bad_pins+=" [$v]"; done
assert_eq "" "$bad_pins" "P4: every pin is 'populated <type>.<name>' or 'empty'"
dup_pins="$(printf '%s\n' "${W_VALID[@]}" | grep -v '^empty$' | LC_ALL=C sort | uniq -d | tr '\n' ' ')" || true
assert_eq "" "$dup_pins" "TD4: no two indices share a populated pin, so a body swap between them cannot validate"
arr_needle='(?:readonly[ \t]+-a[ \t]+)?" + re.esc''ape('  # split so this line is not a match
n_arr_parsers="$(grep -cF "$arr_needle" "${BASH_SOURCE[0]}" || true)"
assert_eq 1 "$n_arr_parsers" "PAT-5: the suite carries one bash-array literal parser (ARR_DEF), shared by Guard 2 and Guard 3"

# --- shared fixtures: one synthesized state per index, built to that index's pin ------------------
SFIX="$FIX/shared"
assert_fixture_dir "$SFIX"
mkdir -p "$SFIX"
s_lin() { printf '5f0c3a1e-7b2d-4c8e-9a6f-0000000000%02d' "$1"; }
# make_sstate <out> <serial> <lineage> <pin> [jq filter]: a state holding the pinned resource (one
# instance, no index_key), a counted resource (two instances) and a data source (one instance), so a
# populated fixture has instances=4. The data source carries allowlisted email-shaped strings (an
# operator address, a Sentry DSN and a git@ URL), so every base fixture has pii count 0.
make_sstate() {
  local out="$1" serial="$2" lineage="$3" pin="$4" filter="${5:-.}" cls addr t="" n=""
  cls="${pin%% *}"; addr=""; [[ "$pin" == *" "* ]] && addr="${pin#* }"
  [[ -n "$addr" ]] && { t="${addr%%.*}"; n="${addr#*.}"; }
  assert_fixture_dir "$out"
  jq -n --argjson s "$serial" --arg l "$lineage" --arg cls "$cls" --arg t "$t" --arg n "$n" --arg pem "$CANARY_PEM" '{
      version: 4, terraform_version: "1.10.5", serial: $s, lineage: $l, outputs: {},
      resources: (if $cls == "empty" then [] else [
        {mode: "managed", type: $t, name: $n, provider: "provider[\"registry.terraform.io/fixture/fixture\"]",
         instances: [{schema_version: 0, attributes: {id: ("fx-" + $l), note: "FLIPME", secret: $pem}}]},
        {mode: "managed", type: "terraform_data", name: "counted", provider: "provider[\"terraform.io/builtin/terraform\"]",
         instances: [{index_key: 0, attributes: {id: "a"}}, {index_key: 1, attributes: {id: "b"}}]},
        {mode: "data", type: "terraform_remote_state", name: "peer", provider: "provider[\"terraform.io/builtin/terraform\"]",
         instances: [{schema_version: 0, attributes: {note: "ops@jikigai.com https://k1@o1.ingest.sentry.io/2 git@github.com:jikig-ai/soleur.git"}}]}
      ] end),
      check_results: null}' | jq "$filter" >"$out"
}
S_PIN=() S_SHA=() S_MD5=() S_BYTES=() S_SER=() S_LINS=() S_INST=()
for i in $(seq 1 9); do
  pin="${W_VALID[$((i - 1))]:-populated terraform_data.fallback}"
  S_PIN[i]="$pin"
  S_SER[i]=$((10 + i))
  S_LINS[i]="$(s_lin "$i")"
  make_sstate "$SFIX/$i.json" "${S_SER[i]}" "${S_LINS[i]}" "$pin"
  S_SHA[i]="$(file_sha "$SFIX/$i.json")"
  S_MD5[i]="$(file_md5 "$SFIX/$i.json")"
  S_BYTES[i]="$(file_size "$SFIX/$i.json")"
  if [[ "${pin%% *}" == empty ]]; then S_INST[i]=0; else S_INST[i]=4; fi
done
make_sstate "$SFIX/excluded.json" 3 "$(s_lin 10)" "populated terraform_data.bridge"
S_EXCL_MD5="$(file_md5 "$SFIX/excluded.json")"
S_EXCL_BYTES="$(file_size "$SFIX/excluded.json")"
assert_fixture_dir "$SFIX"
printf 'native-object-%s\n' "$CANARY_DS" >"$SFIX/native.bin"
printf 'tenant-object\n' >"$SFIX/tenant.bin"
# Variants: index 2 flipped (one byte), index 4 one serial newer, index 9 without its pinned
# resource, index 6 empty (a populated pin), index 3 populated (an empty pin), index 6 carrying the pii
# canary, the allowlisted DMARC rua mailbox, or a lookalike of it.
make_sstate "$SFIX/2-flipped.json" "${S_SER[2]}" "${S_LINS[2]}" "${S_PIN[2]}" '.resources[0].instances[0].attributes.note = "FLIPMF"'
make_sstate "$SFIX/4-newer.json" "$((S_SER[4] + 1))" "${S_LINS[4]}" "${S_PIN[4]}"
make_sstate "$SFIX/9-nopin.json" "${S_SER[9]}" "${S_LINS[9]}" "${S_PIN[9]}" 'del(.resources[0])'
make_sstate "$SFIX/6-empty.json" "${S_SER[6]}" "${S_LINS[6]}" "empty"
make_sstate "$SFIX/3-outputs.json" "${S_SER[3]}" "${S_LINS[3]}" "empty" '.outputs = {"stale": {"value": "x", "type": "string"}, "older": {"value": "y", "type": "string"}}'
make_sstate "$SFIX/3-populated.json" "${S_SER[3]}" "${S_LINS[3]}" "populated terraform_data.stray"
make_sstate "$SFIX/6-dmarc.json" "${S_SER[6]}" "${S_LINS[6]}" "${S_PIN[6]}" '.resources[0].instances[0].attributes.owner = "v=DMARC1; p=quarantine; rua=mailto:re+fx@dmarc.postmarkapp.com"'
make_sstate "$SFIX/6-dmarc-lookalike.json" "${S_SER[6]}" "${S_LINS[6]}" "${S_PIN[6]}" '.resources[0].instances[0].attributes.owner = "rua=mailto:x@dmarc.postmarkapp.com.example"'
make_sstate "$SFIX/6-dmarc-parent.json" "${S_SER[6]}" "${S_LINS[6]}" "${S_PIN[6]}" '.resources[0].instances[0].attributes.owner = "rua=mailto:x@postmarkapp.com"'
make_sstate "$SFIX/6-dmarc-nodot.json" "${S_SER[6]}" "${S_LINS[6]}" "${S_PIN[6]}" '.resources[0].instances[0].attributes.owner = "rua=mailto:x@evildmarc.postmarkapp.com"'
make_sstate "$SFIX/1-data-pin.json" "${S_SER[1]}" "${S_LINS[1]}" "${S_PIN[1]}" '.resources[0].mode = "data"'
# Index 8, hand-written (never from S_PIN, which follows the wrapper's W_VALID): the pre-P6 body (the two
# cla-evidence API tokens, no bucket) and the live 2026-12-21 body (the bucket plus the object-lock resource).
s8_body() {
  jq -n --argjson s "${S_SER[8]}" --arg l "${S_LINS[8]}" --argjson r "$1" \
    '{version: 4, terraform_version: "1.10.5", serial: $s, lineage: $l, outputs: {}, resources: $r, check_results: null}'
}
assert_fixture_dir "$SFIX/8-pre-p6.json"
s8_body '[{"mode":"managed","type":"cloudflare_api_token","name":"cla_evidence_object_write","provider":"provider[\"registry.terraform.io/cloudflare/cloudflare\"]","instances":[{"schema_version":0,"attributes":{"id":"tok-ow"}}]},{"mode":"managed","type":"cloudflare_api_token","name":"cla_evidence_state_write","provider":"provider[\"registry.terraform.io/cloudflare/cloudflare\"]","instances":[{"schema_version":0,"attributes":{"id":"tok-sw"}}]}]' >"$SFIX/8-pre-p6.json"
assert_fixture_dir "$SFIX/8-live.json"
s8_body '[{"mode":"managed","type":"cloudflare_r2_bucket","name":"cla_evidence","provider":"provider[\"registry.terraform.io/cloudflare/cloudflare\"]","instances":[{"schema_version":0,"attributes":{"id":"soleur-cla-evidence"}}]},{"mode":"managed","type":"null_resource","name":"cla_evidence_object_lock","provider":"provider[\"registry.terraform.io/hashicorp/null\"]","instances":[{"schema_version":0,"attributes":{"id":"1"}}]}]' >"$SFIX/8-live.json"
# The live body minus the bucket: the object-lock resource alone must not satisfy the pin (review TD-1).
assert_fixture_dir "$SFIX/8-lock-only.json"
jq '.resources |= map(select(.type != "cloudflare_r2_bucket"))' "$SFIX/8-live.json" >"$SFIX/8-lock-only.json"
assert_eq "null_resource.cla_evidence_object_lock" "$(jq -r '[.resources[] | "\(.type).\(.name)"] | join(",")' "$SFIX/8-lock-only.json")" \
  "P6 re-pin: the lock-only fixture holds exactly the object-lock resource"
make_sstate "$SFIX/6-pii.json" "${S_SER[6]}" "${S_LINS[6]}" "${S_PIN[6]}" ".resources[0].instances[0].attributes.owner = \"$PII_CANARY\""

# The expected manifest: SHA-256 over the LC_ALL=C-sorted lines `<key> <sha256> <serial> <lineage>`,
# each newline-terminated (plan: copy-and-prove output).
s_manifest_lines() { local i; for i in $(seq 1 9); do printf '%s %s %s %s\n' "${S_COPY[$((i - 1))]}" "${S_SHA[i]}" "${S_SER[i]}" "${S_LINS[i]}"; done; }
S_MANIFEST="$(s_manifest_lines | LC_ALL=C sort | sha256sum)"; S_MANIFEST="${S_MANIFEST%% *}"
S_MANIFEST_UNSORTED="$(s_manifest_lines | sha256sum)"; S_MANIFEST_UNSORTED="${S_MANIFEST_UNSORTED%% *}"
assert_eq 0 "$(tv "$S_MANIFEST" != "$S_MANIFEST_UNSORTED")" "G10: the sorted and index-order manifests differ (the sort is observable)"

qkey() { local k="${1//%/%25}"; printf '%s' "${k//\//%2F}"; }
seed_s() {
  assert_fixture_dir "$RUN"
  mkdir -p "$RUN/r2/store/$1"
  cp "$3" "$RUN/r2/store/$1/$(qkey "$2")"
}
seed_copy() { local i; for i in $(seq 1 9); do seed_s "$1" "${S_COPY[$((i - 1))]}" "$SFIX/$i.json"; done; }
seed_legacy_full() { seed_copy legacy; seed_s legacy "${S_EXCL[0]}" "$SFIX/excluded.json"; }
store_has() { [[ -f "$RUN/r2/store/$1/$(qkey "$2")" ]]; }

S_BASE="$(jq -nc --arg b "$S_BUCKET" --arg pb "$BUCKET" --argjson c "$(json_arr "${S_COPY[@]}")" \
  --argjson e "$(json_arr "${S_EXCL[@]}")" --argjson n "$(json_arr "${S_NATIVE[@]}")" \
  '{group: "shared", bucket: $b, shared: {copy: $c, excluded: $e, native: $n, privileged_bucket: $pb}}')"
# new_run_s <label> <mode> [scenario JSON]: a shared-group run.
new_run_s() {
  local extra="${3:-}"
  [[ -n "$extra" ]] || extra='{}'
  new_run "$1" "$2" "$(jq -nc --argjson a "$S_BASE" --argjson b "$extra" '$a * $b')"
  SHARED_RUN=1
}
run_s() { W_GROUP=(--group shared); W_NAMES=tf; run_w "$@"; W_GROUP=(--group privileged); W_NAMES=gd; }
run_t() { W_GROUP=(--group shared --pair tier-a); W_NAMES=aws; run_w "$@"; W_GROUP=(--group privileged); W_NAMES=gd; }
# req_kseq: the recorded requests as kind:side:key, with each copy stream's concurrent GET #2 / PUT
# pair put in a fixed order (GET first).
req_kseq() {
  local f
  f="$(req_file)"
  if [[ ! -s "$f" ]]; then echo ""; return 0; fi
  local -a s
  mapfile -t s < <(jq -r '"\(.kind):\(.side):\(.key // "")"' "$f")
  local j tmp
  for ((j = 0; j + 1 < ${#s[@]}; j++)); do
    if [[ "${s[j]}" == PUT:soleur:* && "${s[j + 1]}" == "GET:legacy:${s[j]#PUT:soleur:}" ]]; then
      tmp="${s[j]}"; s[j]="${s[j + 1]}"; s[j + 1]="$tmp"; j=$((j + 1))
    fi
  done
  printf '%s' "${s[*]}"
}
s_key() { printf '%s' "${S_COPY[$(($1 - 1))]}"; }
S_LOADED_NEW="loaded key_prefix=${ID_NEW:0:8} group=shared"
s_copy_args=(copy-and-prove --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_NEW:0:8}")
s_verify_args=(verify --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_NEW:0:8}" --receipt-manifest "$S_MANIFEST")
s_delete_args=(delete-destination --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_NEW:0:8}")
TIA_EXPECT='"expect": {"legacy": "old", "soleur": "old"}'
PRD_EXPECT='"expect": {"legacy": "old", "soleur": "new"}'

# ---- H0 (shared): the happy path ---------------------------------------------------------------
s_h0_expected() {
  local i
  printf '%s\n' "$S_LOADED_NEW" "listing ok side=legacy count=10" "listing empty side=soleur"
  for i in $(seq 1 9); do
    printf '%s\n' "validated index=$i bytes=${S_BYTES[i]} sha256=${S_SHA[i]} serial=${S_SER[i]} lineage=${S_LINS[i]}" \
      "put index=$i code=200" "sha256 equal index=$i" "lineage equal index=$i" "serial equal index=$i"
  done
  printf '%s\n' "listing unchanged side=legacy" "listing equal side=soleur"
  for i in $(seq 1 9); do
    printf '%s\n' "copied index=$i sha256=${S_SHA[i]} serial=${S_SER[i]} lineage=${S_LINS[i]} etag=${S_MD5[i]} instances=${S_INST[i]}"
  done
  printf '%s\n' "copied count=9 manifest=$S_MANIFEST"
}
s_h0_seq() {
  local i k out="LIST:legacy: LIST:soleur:"
  for i in $(seq 1 9); do
    k="$(s_key "$i")"
    out+=" GET:legacy:$k GET:legacy:$k PUT:soleur:$k GET:soleur:$k GET:legacy:$k"
  done
  printf '%s' "$out LIST:legacy: LIST:soleur:"
}
echo "--- H0s: copy-and-prove --group shared happy path (all nine roots) ---"
new_run_s "H0s" copy-and-prove
seed_legacy_full
run_s branch "${s_copy_args[@]}"
assert_eq 0 "$W_RC" "H0s: rc 0"
assert_eq "$(s_h0_expected)" "$W_OUT" "H0s: exact output lines, one copied line per index, then count and manifest"
assert_eq "$(s_h0_seq)" "$(req_kseq)" "H0s: exact request sequence (listings, then per index GET #1, GET #2|PUT, re-reads, then listings)"
assert_eq "" "$W_ERR" "H0s: stderr is empty"
assert_eq "$(printf '%s\n' "${S_COPY[@]}")" "$(jq -r 'select(.kind == "PUT") | .key' "$(req_file)")" "G11/H0s: the PUT keys are exactly the copy set in index order (no excluded, native or tenant key)"
assert_eq 9 "$(req_count '.kind == "PUT" and .headers == ["content-md5", "content-type", "if-none-match"]')" "G20: every one of the nine PUTs carries Content-MD5, Content-Type and If-None-Match: *"
assert_eq 0 "$(req_count '.cfg.ident != (if .side == "legacy" then "lr" else "new" end)')" "H0s: every request carried the pair expected for its host"
assert_eq 0 "$(req_count '.side == "legacy" and .kind != "GET" and .kind != "LIST"')" "G19: the legacy host saw only GET and LIST"
cmp_bad=""
for i in $(seq 1 9); do
  rc=0; cmp -s "$SFIX/$i.json" "$RUN/r2/store/soleur/$(qkey "$(s_key "$i")")" || rc=$?
  [[ "$rc" == 0 ]] || cmp_bad+=" $i"
done
assert_eq "" "$cmp_bad" "H0s: every destination object is byte-identical to its legacy fixture"
assert_eq 1 "$(tv -e "$RUN/r2/store/soleur/$(qkey "${S_EXCL[0]}")")" "G11: the excluded key was not copied"

echo "--- H1s: other listing order and header order, same manifest ---"
new_run_s "H1s" copy-and-prove '{"reorder": true}'
seed_legacy_full
run_s branch "${s_copy_args[@]}"
assert_eq 0 "$W_RC" "H1s: rc 0 with a reversed listing order and reordered headers"
assert_eq "$(s_h0_expected)" "$W_OUT" "H1s: same output lines and manifest"

echo "--- P4-27: a native key passes the copy precondition and is never touched ---"
new_run_s "N2-native-copy" copy-and-prove
seed_legacy_full
seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"
run_s branch "${s_copy_args[@]}"
assert_eq 0 "$W_RC" "N2: a Soleur listing holding only the native key passes the copy precondition (rc 0)"
assert_eq "$(s_h0_expected)" "$W_OUT" "N2: same output lines as H0s (listing empty side=soleur reads only non-native keys)"
assert_eq 0 "$(req_count ".key == \"${S_NATIVE[0]}\"")" "N2: zero requests name the native key"
rc=0; cmp -s "$SFIX/native.bin" "$RUN/r2/store/soleur/$(qkey "${S_NATIVE[0]}")" || rc=$?
assert_eq 0 "$rc" "N2: the native object is byte-identical after the copy"

# ---- G1: --group is required on every mode --------------------------------------------------------
echo "--- G1: a missing --group refuses on every mode ---"
g1_case() {
  local label="$1" profile="$2" names="$3"; shift 3
  new_run_s "$label" probe-legacy "{$PRD_EXPECT}"
  seed_legacy_full
  W_GROUP=(); W_NAMES="$names"
  run_w "$profile" "$@"
  W_GROUP=(--group privileged); W_NAMES=gd
  assert_eq 2 "$W_RC" "$label: rc 2 without --group ($1)"
  assert_eq "error reason=usage" "$W_OUT" "$label: prints exactly error reason=usage"
  assert_eq 0 "$(req_count 'true')" "$label: zero requests"
  # The twin: the same arguments with the group present are not a usage error, so the refusal above
  # is caused by the missing --group alone.
  local tw_exp='{}'
  case "$profile:$names" in
    *:aws) tw_exp="{$TIA_EXPECT, \"side\": \"legacy\"}" ;;
    prd-*) tw_exp="{$PRD_EXPECT, \"side\": \"soleur\"}" ;;
  esac
  if [[ "$names" == gd ]]; then new_run "$label-twin" "$1"; else new_run_s "$label-twin" "$1" "$tw_exp"; fi
  seed legacy "$FIX/base.json"
  seed_legacy_full
  W_GROUP=("${G1_TWIN[@]}"); W_NAMES="$names"
  run_w "$profile" "$@"
  W_GROUP=(--group privileged); W_NAMES=gd
  assert_not_out "error reason=usage" "$label-twin: with ${G1_TWIN[*]} the same arguments are not a usage error"
}
G1_TWIN=(--group shared)
g1_case "G1-key-prefixes" branch tf key-prefixes
g1_case "G1-copy" branch tf "${s_copy_args[@]}"
g1_case "G1-verify" branch tf "${s_verify_args[@]}"
g1_case "G1-delete" branch tf "${s_delete_args[@]}"
g1_case "G1-probe" prd-old tf probe-legacy --expect open --reject-key-prefix "${ID_NEW:0:8}"
g1_case "G1-state" prd-new tf state-meta --side soleur --object 1 --expect-key-prefix "${ID_NEW:0:8}" --receipt-sha256 "${S_SHA[1]}" --receipt-serial "${S_SER[1]}" --receipt-lineage "${S_LINS[1]}"
g1_case "G1-scope" prd-new tf probe-scope --expect-key-prefix "${ID_NEW:0:8}"
G1_TWIN=(--group shared --pair tier-a)
g1_case "G1-inventory" prd-old aws inventory --side legacy
G1_TWIN=(--group privileged)
g1_case "G1-privileged-copy" branch gd "${copy_args[@]}"
new_run_s "G1-bad-group" copy-and-prove
W_GROUP=(--group everything)
run_w branch "${s_copy_args[@]}"
W_GROUP=(--group privileged)
assert_eq 2 "$W_RC" "G1: an unknown --group value is a usage error"
assert_eq "error reason=usage" "$W_OUT" "G1: unknown group prints exactly error reason=usage"
new_run_s "G1-bad-group-twin" copy-and-prove
seed_legacy_full
run_s branch "${s_copy_args[@]}"
assert_not_out "error reason=usage" "G1: the same copy arguments with --group shared are not a usage error"
new_run_s "G1-shared-mode-privileged" probe-legacy
run_w prd-old inventory --side legacy
assert_eq 2 "$W_RC" "G1: inventory under --group privileged is a usage error"
assert_eq "error reason=usage" "$W_OUT" "G1: inventory under privileged prints exactly error reason=usage"

# ---- G3-G6, G9: the group preconditions -----------------------------------------------------------
s_copy_case() {
  new_run_s "$1" copy-and-prove "$2"
  seed_legacy_full
  [[ -n "${4:-}" ]] && eval "$4"
  run_s branch "${s_copy_args[@]}"
  assert_eq 2 "$W_RC" "$1: rc 2"
  assert_out "$3" "$1: prints '$3'"
  assert_eq 0 "$(req_count '.kind == "PUT"')" "$1: zero PUTs"
  assert_eq 0 "$(req_count '.kind == "GET"')" "$1: zero GETs (the precondition precedes every body read)"
}
echo "--- G3-G6, G9: group preconditions ---"
s_copy_case "G3-copy" '{"overrides": {"LIST:legacy": [{"extra_keys": ["web-platform/extra/terraform.tfstate"]}]}}' "refused reason=legacy-listing"
s_copy_case "G4-copy" '{}' "refused reason=legacy-listing" 'rm -f "$RUN/r2/store/legacy/$(qkey "$(s_key 7)")"'
s_copy_case "G4-excluded-missing" '{}' "refused reason=legacy-listing" 'rm -f "$RUN/r2/store/legacy/$(qkey "${S_EXCL[0]}")"'
s_copy_case "G4-native-on-legacy" "{\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"${S_NATIVE[0]}\"]}]}}" "refused reason=legacy-listing"
s_copy_case "G5-copy" '{"overrides": {"LIST:legacy": [{"truncated": true}]}}' "refused reason=legacy-listing"
s_copy_case "G6-unknown" '{"overrides": {"LIST:soleur": [{"extra_keys": ["web-platform/other/terraform.tfstate"]}]}}' "refused reason=destination-not-empty"
s_copy_case "G6-truncated" '{"overrides": {"LIST:soleur": [{"truncated": true}]}}' "refused reason=destination-not-empty"
s_copy_case "G6-excluded-on-soleur" '{}' "refused reason=destination-not-empty" 'seed_s soleur "${S_EXCL[0]}" "$SFIX/excluded.json"'
# G9: a partial copy is never resumed; a destination holding copied indices refuses before any PUT.
s_copy_case "G9-no-resume" '{}' "refused reason=destination-not-empty" 'seed_s soleur "$(s_key 1)" "$SFIX/1.json"; seed_s soleur "$(s_key 2)" "$SFIX/2.json"'
s_copy_case "G12-copy" "{\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"tenants/$TENANT_CANARY/cloudflare.tfstate\"]}]}}" "refused reason=tenant-present count=1"
s_copy_case "G12-copy-malformed" "{\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"tenants/BAD..${TENANT_CANARY}_X\"]}]}}" "refused reason=tenant-present count=1"
s_copy_case "G12-copy-two" "{\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"tenants/$TENANT_CANARY/a.tfstate\", \"tenants/$TENANT_CANARY/b.tfstate\"]}]}}" "refused reason=tenant-present count=2"
# A tenant key wins over a truncated listing: the count is reported before anything else.
s_copy_case "G12-copy-truncated" "{\"overrides\": {\"LIST:legacy\": [{\"truncated\": true, \"extra_keys\": [\"tenants/$TENANT_CANARY/x\"]}]}}" "refused reason=tenant-present count=1"
assert_eq 0 "$(req_count '.side == "soleur"')" "G12: a tenant refusal precedes even the Soleur listing"
# P4-20 on the Soleur side: a tenant key there stops copy-and-prove by count, before the native check.
s_copy_case "G12-copy-soleur-tenant" "{\"overrides\": {\"LIST:soleur\": [{\"extra_keys\": [\"tenants/$TENANT_CANARY/cloudflare.tfstate\"]}]}}" "refused reason=tenant-present side=soleur count=1"
# TD6: a legacy listing that repeats a copy key (index 1 twice, index 9 missing) has the right count
# and only root and excluded keys, so only legacy_exact's duplicate-key check refuses it.
dup_listing_xml() {
  local i x="" k
  for i in 1 2 3 4 5 6 7 8 1; do
    k="$(s_key "$i")"
    x+="<Contents><Key>$k</Key><LastModified>2026-12-13T00:00:00.000Z</LastModified><ETag>&quot;${S_MD5[i]}&quot;</ETag><Size>${S_BYTES[i]}</Size></Contents>"
  done
  x+="<Contents><Key>${S_EXCL[0]}</Key><LastModified>2026-12-13T00:00:00.000Z</LastModified><ETag>&quot;$S_EXCL_MD5&quot;</ETag><Size>$S_EXCL_BYTES</Size></Contents>"
  printf '%s' "<?xml version=\"1.0\" encoding=\"UTF-8\"?><ListBucketResult xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\"><Name>soleur-terraform-state</Name><KeyCount>10</KeyCount><MaxKeys>1000</MaxKeys><IsTruncated>false</IsTruncated>$x</ListBucketResult>"
}
s_copy_case "TD6-dup-key" "$(jq -cn --arg raw "$(dup_listing_xml)" '{overrides: {"LIST:legacy": [{raw: $raw}]}}')" "refused reason=legacy-listing"

# ---- G7, G8, G15: mid-loop failures; the loop stops at the first and sends no further PUT ---------
echo "--- G7, G8, G15: mid-loop failures ---"
new_run_s "G7" copy-and-prove "{\"overrides\": {\"GET:soleur:$(s_key 2)\": [{\"flip\": true}]}}"
seed_legacy_full
run_s branch "${s_copy_args[@]}"
assert_eq 1 "$W_RC" "G7: index 2's re-download differing by one byte exits 1"
assert_out "sha256 differ index=2" "G7: prints sha256 differ index=2"
assert_out "sha256 equal index=1" "G7: index 1 was proved equal first"
assert_eq "$(printf '%s\n' "$(s_key 1)" "$(s_key 2)")" "$(jq -r 'select(.kind == "PUT") | .key' "$(req_file)")" "G7: exactly the PUTs for index 1 and 2; none for index 3+"
assert_not_out "copied count=9 manifest=$S_MANIFEST" "G7: no manifest line"
new_run_s "G8" copy-and-prove
seed_legacy_full
seed_s legacy "$(s_key 9)" "$SFIX/9-nopin.json"
run_s branch "${s_copy_args[@]}"
assert_eq 2 "$W_RC" "G8: the last member failing validation after 1-8 copied exits 2"
assert_out "refused reason=validator index=9" "G8: prints refused reason=validator index=9"
assert_eq 8 "$(req_count '.kind == "PUT"')" "G8: exactly 8 PUTs recorded"
new_run_s "G15" copy-and-prove
seed_legacy_full
seed_s legacy "$(s_key 6)" "$SFIX/6-empty.json"
run_s branch "${s_copy_args[@]}"
assert_eq 2 "$W_RC" "G15: an empty state where populated is pinned exits 2"
assert_out "refused reason=validator index=6" "G15: prints refused reason=validator index=6"
assert_eq 5 "$(req_count '.kind == "PUT"')" "G15: exactly 5 PUTs (index 1 to 5)"
new_run_s "G15-8-pre-p6" copy-and-prove
seed_legacy_full
seed_s legacy "$(s_key 8)" "$SFIX/8-pre-p6.json"
run_s branch "${s_copy_args[@]}"
assert_eq 2 "$W_RC" "G15-8: the pre-P6 index-8 body (two API tokens, no bucket) exits 2"
assert_out "refused reason=validator index=8" "G15-8: prints refused reason=validator index=8"
assert_eq 7 "$(req_count '.kind == "PUT"')" "G15-8: exactly 7 PUTs (index 1 to 7)"

# ---- P4-4: each conjunct of the generic check and of the pin has a far-side fixture ----------------
# s_val_case <label> <jq filter on index 1's state> <expected line>: index 1 carries the variant; the
# run refuses at index 1 before any PUT.
s_val_case() {
  make_sstate "$SFIX/1-$1.json" "${S_SER[1]}" "${S_LINS[1]}" "${S_PIN[1]}" "$2"
  new_run_s "P4-4-$1" copy-and-prove
  seed_legacy_full
  seed_s legacy "$(s_key 1)" "$SFIX/1-$1.json"
  run_s branch "${s_copy_args[@]}"
  assert_eq 2 "$W_RC" "P4-4 $1: rc 2"
  assert_out "$3" "P4-4 $1: prints '$3'"
  assert_eq 0 "$(req_count '.kind == "PUT"')" "P4-4 $1: zero PUTs"
}
echo "--- P4-4: the generic check and the pin, one conjunct per row ---"
s_val_case "version3" '.version = 3' "refused reason=state index=1"
s_val_case "version-string" '.version = "4"' "refused reason=state index=1"
s_val_case "no-tfversion" 'del(.terraform_version)' "refused reason=state index=1"
s_val_case "tfversion-number" '.terraform_version = 1' "refused reason=state index=1"
s_val_case "no-outputs" 'del(.outputs)' "refused reason=state index=1"
s_val_case "outputs-array" '.outputs = []' "refused reason=state index=1"
s_val_case "vname" '.resources[0].name = "other"' "refused reason=validator index=1"
s_val_case "vmodule" '.resources[0].module = "module.x"' "refused reason=validator index=1"
s_val_case "vmode" '.resources[0].mode = "data"' "refused reason=validator index=1"
s_val_case "vindex" '.resources[0].instances[0].index_key = 0' "refused reason=validator index=1"
s_val_case "vtwo" '.resources[0].instances += [.resources[0].instances[0]]' "refused reason=validator index=1"
# TD-F2: the pin's remaining conjuncts. vtype keeps the pinned name and changes only the type; vdupres
# makes two resources match the pin (`($r | length) == 1`); vinst-obj and vinst-num make instances a
# one-entry object, then an array whose one entry is not an object.
s_val_case "vtype" '.resources[0].type = "hcloud_server"' "refused reason=validator index=1"
s_val_case "vdupres" '.resources += [.resources[0]]' "refused reason=validator index=1"
s_val_case "vinst-obj" '.resources[0].instances = {"x": .resources[0].instances[0]}' "refused reason=validator index=1"
s_val_case "vinst-num" '.resources[0].instances = [1]' "refused reason=validator index=1"
# TD4: a body swap between two populated indices (6 and 7) is refused at index 6, after indices 1-5
# copied. The empty indices (3, 4, 5 since the P2 re-pin) carry no resource that tells them apart.
new_run_s "TD4-swap67" copy-and-prove
seed_legacy_full
seed_s legacy "$(s_key 6)" "$SFIX/7.json"; seed_s legacy "$(s_key 7)" "$SFIX/6.json"
run_s branch "${s_copy_args[@]}"
assert_eq 2 "$W_RC" "TD4: indices 6 and 7 swapped exits 2"
assert_out "refused reason=validator index=6" "TD4: prints refused reason=validator index=6"
assert_eq 5 "$(req_count '.kind == "PUT"')" "TD4: exactly 5 PUTs (index 1-5); the swapped bodies are never copied"

# ---- G10, G24: verify --receipt-manifest ----------------------------------------------------------
s_verify_expected() {
  local i
  printf '%s\n' "$S_LOADED_NEW"
  for i in $(seq 1 9); do printf '%s\n' "sha256 equal index=$i" "lineage equal index=$i" "serial equal index=$i"; done
  printf '%s\n' "manifest equal" "listing unchanged side=legacy" "listing unchanged side=soleur" "verified count=9 manifest=$S_MANIFEST"
}
s_verify_seq() {
  local i k out=""
  for i in $(seq 1 9); do k="$(s_key "$i")"; out+="GET:soleur:$k GET:legacy:$k "; done
  printf '%s' "${out}LIST:legacy: LIST:soleur:"
}
echo "--- verify --group shared ---"
new_run_s "verify-s" verify
seed_legacy_full; seed_copy soleur; seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"
run_s branch "${s_verify_args[@]}"
assert_eq 0 "$W_RC" "verify-s: equal objects and the receipt manifest exit 0"
assert_eq "$(s_verify_expected)" "$W_OUT" "verify-s: exact output (every limb equal, manifest equal, listing unchanged)"
assert_eq "$(s_verify_seq)" "$(req_kseq)" "verify-s: exact request sequence"
assert_eq 0 "$(req_count '.kind != "GET" and .kind != "LIST"')" "verify-s: zero write requests"
assert_eq 0 "$(req_count ".key == \"${S_NATIVE[0]}\"")" "P4-27: verify's listing check reads only copy-set keys (no request names the native key)"
new_run_s "G10" verify
seed_legacy_full; seed_copy soleur
run_s branch verify --reject-key-prefix "${ID_OLD:0:8}" --expect-key-prefix "${ID_NEW:0:8}" --receipt-manifest "$S_MANIFEST_UNSORTED"
assert_eq 1 "$W_RC" "G10: a receipt manifest over unsorted lines exits 1"
assert_out "manifest differ" "G10: prints manifest differ"
assert_not_out "verified count=9 manifest=$S_MANIFEST_UNSORTED" "G10: no verified line"
new_run_s "G24" verify
seed_legacy_full; seed_copy soleur
seed_s legacy "$(s_key 5)" "$SFIX/2-flipped.json"
run_s branch "${s_verify_args[@]}"
assert_eq 1 "$W_RC" "G24: a legacy-side difference at index 5 exits 1"
assert_out "sha256 differ index=5" "G24: prints sha256 differ index=5"
assert_out "manifest differ" "G24: the legacy-side manifest differs from the receipt"
new_run_s "verify-s-soleur-extra" verify '{"overrides": {"LIST:soleur": [{"extra_keys": ["web-platform/other/terraform.tfstate"]}]}}'
seed_legacy_full; seed_copy soleur
run_s branch "${s_verify_args[@]}"
assert_eq 1 "$W_RC" "verify-s: a non-native, non-copy key on the Soleur side exits 1"
assert_out "listing differ side=soleur" "verify-s: prints listing differ side=soleur"
new_run_s "verify-s-tenant" verify "{\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"tenants/$TENANT_CANARY/x\"]}]}}"
seed_legacy_full; seed_copy soleur
run_s branch "${s_verify_args[@]}"
assert_eq 1 "$W_RC" "verify-s: a tenant key appearing on the legacy side exits 1"
assert_out "listing differ side=legacy" "verify-s: prints listing differ side=legacy"
# D3: a tenant key on the Soleur side (written there by the flipped generators) is outside this PR
# (P4-20): counted, never read, and not a listing difference.
new_run_s "verify-s-soleur-tenant" verify "{\"overrides\": {\"LIST:soleur\": [{\"extra_keys\": [\"tenants/$TENANT_CANARY/cloudflare.tfstate\"]}]}}"
seed_legacy_full; seed_copy soleur
run_s branch "${s_verify_args[@]}"
assert_eq 0 "$W_RC" "D3 verify: a tenant key on the Soleur side still verifies (rc 0)"
assert_eq "$(s_verify_expected | sed 's/^listing unchanged side=soleur$/listing ok side=soleur reason=tenant-present count=1\n&/')" "$W_OUT" "D3 verify: exact output, the tenant key reported by count before listing unchanged side=soleur"
assert_eq 0 "$(req_count '.key != null and (.key | startswith("tenants/"))')" "D3 verify: no request names a tenant key"
# D4: a partial copy (index 1-4 on the Soleur side) is a measured difference: every missing index is
# named, the loop reads all nine, and the run exits 1, not 2.
new_run_s "D4-verify-partial" verify
seed_legacy_full
for i in 1 2 3 4; do seed_s soleur "$(s_key "$i")" "$SFIX/$i.json"; done
run_s branch "${s_verify_args[@]}"
assert_eq 1 "$W_RC" "D4: verify on a partial copy exits 1 (measured differ, not the could-not-measure class)"
assert_out "sha256 equal index=4" "D4: index 4 is equal"
for i in 5 6 7 8 9; do
  assert_out "sha256 differ absent side=soleur index=$i" "D4: index $i is reported absent on the Soleur side"
  assert_out "lineage differ index=$i" "D4: index $i lineage differs"
done
assert_out "listing differ side=soleur" "D4: the Soleur listing differs"
assert_eq 9 "$(req_count '.kind == "GET" and .side == "soleur"')" "D4: all nine Soleur objects were read"
assert_eq "" "$(grep -E '^error ' <<<"$W_OUT" || true)" "D4: no error line"
assert_not_out "verified count=9 manifest=$S_MANIFEST" "D4: no verified line"
# D4, far side: a transport failure or any other status on a Soleur read still could not measure.
new_run_s "D4-verify-transport" verify "{\"overrides\": {\"GET:soleur:$(s_key 5)\": [{\"die_mid\": true}]}}"
seed_legacy_full; seed_copy soleur
run_s branch "${s_verify_args[@]}"
assert_eq 2 "$W_RC" "D4: a mid-stream transport failure on a Soleur read exits 2"
assert_out "error code=200 reason=transfer side=soleur index=5" "D4: prints the transfer error for index 5"
assert_not_out "sha256 differ absent side=soleur index=5" "D4: a transport failure is never reported as absent"
new_run_s "D4-verify-500" verify "{\"overrides\": {\"GET:soleur:$(s_key 5)\": [{\"status\": 500}]}}"
seed_legacy_full; seed_copy soleur
run_s branch "${s_verify_args[@]}"
assert_eq 2 "$W_RC" "D4: a 500 on a Soleur read exits 2"
assert_eq 1 "$(grep -cE '^error code=500( reason=transfer)? side=soleur index=5$' <<<"$W_OUT" || true)" "D4: prints one error code=500 line for index 5"
assert_not_out "sha256 differ absent side=soleur index=5" "D4: a 500 is never reported as absent"
# TD-F3: only a 404 is absent. A 403 on the same allow-404 read is a refused read, not a measured
# absence: it exits 2 (could not measure), never 1 with `differ absent`.
new_run_s "D4-verify-403" verify "{\"overrides\": {\"GET:soleur:$(s_key 5)\": [{\"status\": 403}]}}"
seed_legacy_full; seed_copy soleur
run_s branch "${s_verify_args[@]}"
assert_eq 2 "$W_RC" "D4: a 403 on an allow-404 Soleur read exits 2 (could not measure)"
assert_eq 1 "$(grep -cE '^error code=403( reason=transfer)? side=soleur index=5$' <<<"$W_OUT" || true)" "D4: prints one error code=403 line for index 5"
assert_not_out "sha256 differ absent side=soleur index=5" "D4: a 403 is never reported as absent"

# ---- G16: state-meta --object <n> -----------------------------------------------------------------
echo "--- G16: state-meta --object ---"
s_state_args() { printf '%s\n' state-meta --side soleur --object "$1" --expect-key-prefix "${ID_NEW:0:8}" --receipt-sha256 "${S_SHA[$2]}" --receipt-serial "${S_SER[$2]}" --receipt-lineage "${S_LINS[$2]}"; }
new_run_s "G16" state-meta "{$PRD_EXPECT, \"side\": \"soleur\"}"
seed_copy soleur
mapfile -t sargs < <(s_state_args 2 2)
run_s prd-new "${sargs[@]}"
assert_eq 0 "$W_RC" "G16: state-meta --object 2 with index 2's receipt exits 0"
assert_eq "$(printf '%s\n' "$S_LOADED_NEW" "before-boundary index=2 etag=${S_MD5[2]}")" "$W_OUT" "G16: prints before-boundary index=2 with index 2's ETag"
assert_eq "GET:soleur:$(s_key 2)" "$(req_kseq)" "G16: exactly one GET, of index 2's key"
new_run_s "G16-other" state-meta "{$PRD_EXPECT, \"side\": \"soleur\"}"
seed_copy soleur
mapfile -t sargs < <(s_state_args 3 2)
run_s prd-new "${sargs[@]}"
assert_eq 1 "$W_RC" "G16: index 3 read against index 2's receipt exits 1"
assert_eq "$(printf '%s\n' "$S_LOADED_NEW" "unknown index=3")" "$W_OUT" "G16: prints unknown index=3"
new_run_s "G16-after" state-meta "{$PRD_EXPECT, \"side\": \"soleur\"}"
seed_copy soleur
seed_s soleur "$(s_key 4)" "$SFIX/4-newer.json"
mapfile -t sargs < <(s_state_args 4 4)
run_s prd-new "${sargs[@]}"
assert_eq 0 "$W_RC" "G16: a newer serial of the same lineage exits 0"
assert_eq "$(printf '%s\n' "$S_LOADED_NEW" "after-boundary index=4 serial=$((S_SER[4] + 1))")" "$W_OUT" "G16: prints after-boundary index=4"
for obj in 0 10; do
  new_run_s "G16-range-$obj" state-meta "{$PRD_EXPECT, \"side\": \"soleur\"}"
  mapfile -t sargs < <(s_state_args "$obj" 1)
  run_s prd-new "${sargs[@]}"
  assert_eq 2 "$W_RC" "G16: --object $obj is outside 1-9 (usage, rc 2)"
  assert_eq 0 "$(req_count 'true')" "G16: --object $obj sends zero requests"
done

# ---- G17, G18, native: delete-destination ---------------------------------------------------------
echo "--- G17, G18, P4-27: delete-destination --group shared ---"
s_delete_seq() {
  local i k out=""
  for i in "$@"; do k="$(s_key "$i")"; out+="GET:soleur:$k GET:legacy:$k "; done
  for i in "$@"; do k="$(s_key "$i")"; out+="HEAD:soleur:$k DELETE:soleur:$k "; done
  printf '%s' "${out}LIST:soleur:"
}
new_run_s "G18" delete-destination
seed_legacy_full; seed_copy soleur; seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"
run_s branch "${s_delete_args[@]}"
assert_eq 0 "$W_RC" "G18: equal copies of all nine delete (rc 0)"
exp="$S_LOADED_NEW"
for i in $(seq 1 9); do exp+=$'\n'"delete-allowed index=$i reason=equal-sha256"$'\n'"deleted index=$i"; done
exp+=$'\n'"listing empty side=soleur"$'\n'"deleted count=9"
assert_eq "$exp" "$W_OUT" "G18: exact output, ending listing empty side=soleur once only the native key remains"
assert_eq "$(s_delete_seq 1 2 3 4 5 6 7 8 9)" "$(req_kseq)" "G18: every decision read precedes the first DELETE; one HEAD before each DELETE; one listing last"
assert_eq 9 "$(req_count '.kind == "DELETE"')" "G18: nine DELETEs"
assert_eq 0 "$(req_count ".kind == \"DELETE\" and .key == \"${S_NATIVE[0]}\"")" "P4-27: no DELETE for the native key"
assert_eq 0 "$(tv -f "$RUN/r2/store/soleur/$(qkey "${S_NATIVE[0]}")")" "P4-27: the native object remains"
assert_eq 1 "$(find "$RUN/r2/store/soleur" -type f | wc -l | tr -d ' ')" "G18: only the native object remains on the Soleur side"
new_run_s "G17" delete-destination
seed_legacy_full; seed_copy soleur
seed_s soleur "$(s_key 4)" "$SFIX/4-newer.json"
run_s branch "${s_delete_args[@]}"
assert_eq 2 "$W_RC" "G17: index 4 newer on the Soleur side exits 2"
assert_out "refused reason=destination-newer index=4" "G17: prints refused reason=destination-newer index=4"
assert_eq 0 "$(req_count '.kind == "DELETE"')" "G17: zero DELETEs (every index is decided before any DELETE)"
assert_eq 9 "$(find "$RUN/r2/store/soleur" -type f | wc -l | tr -d ' ')" "G17: all nine destination objects remain"
new_run_s "delete-s-partial" delete-destination
seed_legacy_full
seed_s soleur "$(s_key 1)" "$SFIX/1.json"; seed_s soleur "$(s_key 2)" "$SFIX/2.json"
run_s branch "${s_delete_args[@]}"
assert_eq 0 "$W_RC" "delete-s: a partial copy (index 1, 2) deletes those and passes absent ones"
exp="$S_LOADED_NEW"$'\n'"delete-allowed index=1 reason=equal-sha256"$'\n'"deleted index=1"$'\n'"delete-allowed index=2 reason=equal-sha256"$'\n'"deleted index=2"
for i in $(seq 3 9); do exp+=$'\n'"absent index=$i"; done
exp+=$'\n'"listing empty side=soleur"$'\n'"deleted count=2"
assert_eq "$exp" "$W_OUT" "delete-s: exact output for a partial copy"
assert_eq 2 "$(req_count '.kind == "DELETE"')" "delete-s: two DELETEs"
assert_eq 2 "$(req_count '.kind == "GET" and .side == "legacy"')" "delete-s: a legacy read only for the indices that exist on the Soleur side"
new_run_s "delete-s-empty" delete-destination
seed_legacy_full; seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"
run_s branch "${s_delete_args[@]}"
assert_eq 0 "$W_RC" "delete-s: nothing but the native key on the Soleur side exits 0"
exp="$S_LOADED_NEW"
for i in $(seq 1 9); do exp+=$'\n'"absent index=$i"; done
exp+=$'\n'"listing empty side=soleur"$'\n'"deleted count=0"
assert_eq "$exp" "$W_OUT" "delete-s: exact output when every index is absent"
assert_eq 0 "$(req_count '.kind == "DELETE"')" "delete-s: zero DELETEs when every index is absent"
new_run_s "delete-s-unknown" delete-destination '{"overrides": {"LIST:soleur": [{"extra_keys": ["web-platform/other/terraform.tfstate"]}]}}'
seed_legacy_full; seed_s soleur "$(s_key 1)" "$SFIX/1.json"
run_s branch "${s_delete_args[@]}"
assert_eq 2 "$W_RC" "delete-s: an unknown key left on the Soleur side exits 2 after the copy-set deletes"
assert_out "error reason=delete-incomplete side=soleur" "delete-s: prints error reason=delete-incomplete side=soleur"
assert_eq 0 "$(req_count '.kind == "DELETE" and .key == "web-platform/other/terraform.tfstate"')" "delete-s: no DELETE for a key outside the copy set"
# D3: a tenant key on the Soleur side does not turn a finished rollback into delete-incomplete; it is
# reported by count and never read or deleted (P4-20).
new_run_s "D3-delete-tenant" delete-destination "{\"overrides\": {\"LIST:soleur\": [{\"extra_keys\": [\"tenants/$TENANT_CANARY/cloudflare.tfstate\"]}]}}"
seed_legacy_full; seed_copy soleur
run_s branch "${s_delete_args[@]}"
assert_eq 0 "$W_RC" "D3 delete: all nine deleted with a tenant key left on the Soleur side exits 0"
exp="$S_LOADED_NEW"
for i in $(seq 1 9); do exp+=$'\n'"delete-allowed index=$i reason=equal-sha256"$'\n'"deleted index=$i"; done
exp+=$'\n'"listing ok side=soleur reason=tenant-present count=1"$'\n'"listing empty side=soleur"$'\n'"deleted count=9"
assert_eq "$exp" "$W_OUT" "D3 delete: exact output, the tenant key reported by count, no delete-incomplete"
assert_eq 0 "$(req_count '.key != null and (.key | startswith("tenants/"))')" "D3 delete: no request names a tenant key"

# ---- inventory (G3, G4, G5, G12, G15, G22, G25, P4-27) --------------------------------------------
s_inv_line() { printf 'inventory index=%s key_class=root bytes=%s etag=%s serial=%s lineage=%s instances=%s outputs=0' "$1" "${S_BYTES[$1]}" "${S_MD5[$1]}" "${S_SER[$1]}" "${S_LINS[$1]}" "${S_INST[$1]}"; }
s_inv_expected() {
  local i
  printf '%s\n' "loaded key_prefix=${ID_OLD:0:8} group=shared"
  for i in $(seq 1 9); do printf '%s\n' "pii index=$i count=0" "$(s_inv_line "$i")"; done
  printf '%s\n' "pii index=10 count=0" "inventory index=10 key_class=excluded bytes=$S_EXCL_BYTES etag=$S_EXCL_MD5 serial=3 lineage=$(s_lin 10) instances=4 outputs=0"
}
inv_case() {
  new_run_s "$1" inventory "{$TIA_EXPECT, \"side\": \"legacy\"${2:+, $2}}"
  seed_legacy_full
  [[ -n "${5:-}" ]] && eval "$5"
  run_t prd-old inventory --side legacy
  assert_eq "$3" "$W_RC" "$1: rc $3"
  assert_out "$4" "$1: prints '$4'"
  assert_eq 0 "$(req_count '.kind != "GET" and .kind != "LIST"')" "$1/G22: inventory sends only GET and LIST"
}
echo "--- inventory --group shared --pair tier-a ---"
new_run_s "inv-legacy" inventory "{$TIA_EXPECT, \"side\": \"legacy\"}"
seed_legacy_full
run_t prd-old inventory --side legacy
assert_eq 0 "$W_RC" "inv: the legacy inventory under Tier-A exits 0"
assert_eq "$(s_inv_expected)" "$W_OUT" "inv: exact lines, pii then inventory per index, roots and the excluded key by index only"
assert_eq "LIST:legacy: $(for i in $(seq 1 9); do printf 'GET:legacy:%s ' "$(s_key "$i")"; done)GET:legacy:${S_EXCL[0]}" "$(req_kseq)" "inv: one listing then one GET per object"
assert_eq 0 "$(req_count '.cfg.ident != "old"')" "inv: every request carried the Tier-A pair"
inv_case "G3-inv" '"overrides": {"LIST:legacy": [{"extra_keys": ["web-platform/extra/terraform.tfstate"]}]}' 1 "refused reason=unknown-key count=1"
assert_eq 0 "$(req_count '.kind == "GET"')" "G3-inv: zero GETs before the unknown-key refusal"
inv_case "G4-inv" '' 1 "absent index=7" 'rm -f "$RUN/r2/store/legacy/$(qkey "$(s_key 7)")"'
inv_case "G5-inv" '"overrides": {"LIST:legacy": [{"truncated": true}]}' 1 "refused reason=legacy-listing"
assert_eq 0 "$(req_count '.kind == "GET"')" "G5-inv: zero GETs on a truncated listing"
inv_case "G12-inv" "\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"tenants/$TENANT_CANARY/github.tfstate\"]}]}" 1 "refused reason=tenant-present count=1"
assert_eq 0 "$(req_count '.kind == "GET"')" "G12-inv: zero GETs (no tenant body is read)"
inv_case "G12-inv-malformed" "\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"tenants//${TENANT_CANARY}..odd\"]}]}" 1 "refused reason=tenant-present count=1"
assert_eq 0 "$(req_count '.kind == "GET"')" "G12-inv-malformed: zero GETs"
inv_case "G15-inv" '' 1 "refused reason=validator index=6" 'seed_s legacy "$(s_key 6)" "$SFIX/6-empty.json"'
assert_out "inventory index=6 key_class=root bytes=$(file_size "$SFIX/6-empty.json") etag=$(file_md5 "$SFIX/6-empty.json") serial=${S_SER[6]} lineage=${S_LINS[6]} instances=0 outputs=0" "G15-inv: the empty object is still inventoried (instances=0) before the refusal"
inv_case "G15b-inv" '' 1 "refused reason=validator index=3" 'seed_s legacy "$(s_key 3)" "$SFIX/3-populated.json"'
inv_case "G25" '' 1 "pii index=6 count=1" 'seed_s legacy "$(s_key 6)" "$SFIX/6-pii.json"'
assert_eq 9 "$(grep -cE ' pii index=([0-9]|10) count=0$' "$RUN/out" || true)" "G25: every other object counts 0 (operator, DSN and git@ strings are allowlisted)"
inv_case "G25-dmarc" '' 0 "pii index=6 count=0" 'seed_s legacy "$(s_key 6)" "$SFIX/6-dmarc.json"'
inv_case "G25-dmarc-lookalike" '' 1 "pii index=6 count=1" 'seed_s legacy "$(s_key 6)" "$SFIX/6-dmarc-lookalike.json"'
inv_case "G25-dmarc-parent" '' 1 "pii index=6 count=1" 'seed_s legacy "$(s_key 6)" "$SFIX/6-dmarc-parent.json"'
inv_case "G25-dmarc-nodot" '' 1 "pii index=6 count=1" 'seed_s legacy "$(s_key 6)" "$SFIX/6-dmarc-nodot.json"'
inv_case "G15d-inv" '' 0 "inventory index=3 key_class=root bytes=$(file_size "$SFIX/3-outputs.json") etag=$(file_md5 "$SFIX/3-outputs.json") serial=${S_SER[3]} lineage=${S_LINS[3]} instances=0 outputs=2" 'seed_s legacy "$(s_key 3)" "$SFIX/3-outputs.json"'
inv_case "G15c-inv" '' 1 "refused reason=validator index=1" 'seed_s legacy "$(s_key 1)" "$SFIX/1-data-pin.json"'
inv_case "inv-native-on-legacy" "\"overrides\": {\"LIST:legacy\": [{\"extra_keys\": [\"${S_NATIVE[0]}\"]}]}" 1 "refused reason=unknown-key count=1"
inv_case "inv-not-a-state" '' 1 "refused reason=state index=8" 'seed_s legacy "$(s_key 8)" "$FIX/not-json.txt"'
echo "--- inventory --side soleur: native keys by index, never read ---"
new_run_s "N3-inv-soleur" inventory "{$PRD_EXPECT, \"side\": \"soleur\"}"
seed_copy soleur; seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"
run_s prd-new inventory --side soleur
assert_eq 0 "$W_RC" "N3: a Soleur inventory with the copy set and the native key exits 0"
exp="$S_LOADED_NEW"
for i in $(seq 1 9); do exp+=$'\n'"pii index=$i count=0"$'\n'"$(s_inv_line "$i")"; done
exp+=$'\n'"inventory index=11 key_class=native"
assert_eq "$exp" "$W_OUT" "N3: exact lines; the native key is printed as key_class=native with no body fields"
assert_eq 0 "$(req_count ".key == \"${S_NATIVE[0]}\"")" "N3: the native body is never read"
new_run_s "inv-soleur-8-live" inventory "{$PRD_EXPECT, \"side\": \"soleur\"}"
seed_copy soleur; seed_s soleur "$(s_key 8)" "$SFIX/8-live.json"; seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"
run_s prd-new inventory --side soleur
assert_eq 0 "$W_RC" "P6 re-pin: a hand-written live index-8 body (bucket + object lock) inventories with rc 0"
assert_out "inventory index=8 key_class=root bytes=$(file_size "$SFIX/8-live.json") etag=$(file_md5 "$SFIX/8-live.json") serial=${S_SER[8]} lineage=${S_LINS[8]} instances=2 outputs=0" "P6 re-pin: prints the index-8 key_class=root inventory line for the live body (instances=2)"
assert_eq 0 "$(grep -c '^refused ' <<<"$W_OUT" || true)" "P6 re-pin: no refused line for the live index-8 body"
# The same command on the two bodies the pin must refuse (review TD-1, TD-3): the pre-P6 tokens, and the object
# lock without the bucket.
for s8 in 8-pre-p6 8-lock-only; do
  new_run_s "inv-soleur-$s8" inventory "{$PRD_EXPECT, \"side\": \"soleur\"}"
  seed_copy soleur; seed_s soleur "$(s_key 8)" "$SFIX/$s8.json"; seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"
  run_s prd-new inventory --side soleur
  assert_eq 1 "$W_RC" "P6 re-pin: the $s8 index-8 body inventories with rc 1"
  assert_out "refused reason=validator index=8" "P6 re-pin: the $s8 index-8 body prints refused reason=validator index=8"
  assert_eq 1 "$(grep -c '^refused ' <<<"$W_OUT" || true)" "P6 re-pin: the $s8 body yields exactly one refused line"
done
new_run_s "N4-inv-soleur-unknown" inventory "{$PRD_EXPECT, \"side\": \"soleur\"}"
seed_copy soleur; seed_s soleur "${S_NATIVE[0]}" "$SFIX/native.bin"; seed_s soleur "${S_EXCL[0]}" "$SFIX/excluded.json"
run_s prd-new inventory --side soleur
assert_eq 1 "$W_RC" "N4: a non-copy, non-native key on the Soleur side stops the inventory (rc 1)"
assert_out "refused reason=unknown-key count=1" "N4: prints refused reason=unknown-key count=1"
assert_eq 0 "$(req_count '.kind == "GET"')" "N4: zero GETs before the refusal"
new_run_s "inv-soleur-empty" inventory "{$PRD_EXPECT, \"side\": \"soleur\"}"
run_s prd-new inventory --side soleur
assert_eq 0 "$W_RC" "inv: an empty Soleur bucket inventories without failure (absent is informational on the Soleur side)"
assert_out "absent index=9" "inv: prints absent index=9 on an empty Soleur bucket"

# ---- G14: --pair tier-a ---------------------------------------------------------------------------
echo "--- G14: --pair tier-a is accepted only by the read modes ---"
g14_misfit() {
  local label="$1"; shift
  new_run_s "$label" copy-and-prove
  seed_legacy_full
  W_GROUP=(--group shared --pair tier-a); W_NAMES=tf
  run_w branch "$@"
  W_GROUP=(--group privileged); W_NAMES=gd
  assert_eq 2 "$W_RC" "$label: --pair tier-a refused (rc 2)"
  assert_eq "error reason=misfit" "$W_OUT" "$label: prints exactly error reason=misfit"
  assert_eq 0 "$(req_count 'true')" "$label: zero requests"
}
g14_misfit "G14-copy" "${s_copy_args[@]}"
g14_misfit "G14-delete" "${s_delete_args[@]}"
g14_misfit "G14-verify" "${s_verify_args[@]}"
mapfile -t sargs < <(s_state_args 1 1)
g14_misfit "G14-state" "${sargs[@]}"
new_run_s "G14-privileged" probe-legacy "{$PROBE_PRD}"
W_GROUP=(--group privileged --pair tier-a)
run_w prd-old probe-legacy --expect open --reject-key-prefix "${ID_NEW:0:8}"
W_GROUP=(--group privileged)
assert_eq 2 "$W_RC" "G14: --pair tier-a under the privileged group is refused"
assert_eq "error reason=misfit" "$W_OUT" "G14: privileged --pair prints exactly error reason=misfit"
new_run_s "G14-probe" probe-legacy "{$TIA_EXPECT}"
seed_legacy_full
run_t prd-old probe-legacy --expect open --reject-key-prefix "${ID_NEW:0:8}"
assert_eq 0 "$W_RC" "G14: probe-legacy accepts --pair tier-a (control open, rc 0)"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_OLD:0:8} group=shared" "open")" "$W_OUT" "G14: Tier-A control probe prints the Tier-A prefix and open"
assert_eq "HEAD:legacy:$(s_key 1)" "$(req_kseq)" "G14: the shared probe HEADs index 1 only"
new_run_s "G14-probe-revoked" probe-legacy "{$TIA_EXPECT, \"overrides\": {\"HEAD:legacy\": [\"auto\", {\"status\": 403}]}}"
seed_legacy_full
run_t prd-old probe-legacy --expect refused --expect-key-prefix "${ID_OLD:0:8}" --poll 300
assert_eq 0 "$W_RC" "G14: Tier-A revoked probe, 200 then 403, exits 0"
assert_eq "$(printf '%s\n' "loaded key_prefix=${ID_OLD:0:8} group=shared" "refused")" "$W_OUT" "G14: Tier-A revoked probe prints refused"
new_run_s "G14-keyprefixes" copy-and-prove
run_t prd-old key-prefixes
assert_eq 0 "$W_RC" "G14: key-prefixes accepts --pair tier-a"
assert_eq "new_key_prefix=${ID_OLD:0:8}" "$W_OUT" "G14: Tier-A key-prefixes prints the one Tier-A prefix"
assert_eq 0 "$(req_count 'true')" "G14: key-prefixes sends zero requests"
new_run_s "G14-keyprefixes-read" copy-and-prove
W_GROUP=(--group shared --pair tier-a); W_NAMES=aws
run_w branch key-prefixes
W_GROUP=(--group privileged); W_NAMES=gd
assert_eq 2 "$W_RC" "G14: Tier-A key-prefixes with the legacy-read pair present is a misfit"
assert_eq "error reason=misfit" "$W_OUT" "G14: prints exactly error reason=misfit"

echo "--- key-prefixes and probes --group shared ---"
new_run_s "keyprefixes-s" copy-and-prove
run_s branch key-prefixes --reject-key-prefix "${ID_OLD:0:8}"
assert_eq 0 "$W_RC" "key-prefixes --group shared exits 0"
assert_eq "new_key_prefix=${ID_NEW:0:8} legacy_read_prefix=${ID_LR:0:8}" "$W_OUT" "key-prefixes --group shared prints both prefixes"
new_run_s "G23-keyprefixes" copy-and-prove
run_s branch key-prefixes --reject-key-prefix "${ID_NEW:0:8}"
assert_eq 2 "$W_RC" "G23: key-prefixes with the new prefix equal to the rejected one exits 2"
assert_eq "error reason=key-prefix" "$W_OUT" "G23: prints exactly error reason=key-prefix"
new_run_s "G23-copy" copy-and-prove
seed_legacy_full
run_s branch copy-and-prove --reject-key-prefix "${ID_NEW:0:8}" --expect-key-prefix "${ID_NEW:0:8}"
assert_eq 2 "$W_RC" "G23: copy-and-prove with equal prefixes exits 2"
assert_out "error reason=key-prefix" "G23: copy prints error reason=key-prefix"
assert_eq 0 "$(req_count 'true')" "G23: copy sends zero requests"
new_run_s "fit-s-noread" copy-and-prove
seed_legacy_full
run_s branch-noread "${s_copy_args[@]}"
assert_eq 2 "$W_RC" "fit: shared copy without the legacy-read pair is a misfit"
assert_out "error reason=misfit" "fit: shared copy without the legacy-read pair prints error reason=misfit"
assert_eq 0 "$(req_count 'true')" "fit: shared misfit sends zero requests"
new_run_s "fit-s-inv-read" inventory "{$TIA_EXPECT, \"side\": \"legacy\"}"
seed_legacy_full
run_s prd-new-with-read inventory --side legacy
assert_eq 2 "$W_RC" "fit: inventory with the legacy-read pair present is a misfit"
assert_out "error reason=misfit" "fit: inventory with the legacy-read pair present prints error reason=misfit"
new_run_s "probe-s-control" probe-legacy "{$PRD_EXPECT, \"positive_control\": true}"
seed_legacy_full; seed_copy soleur
run_s prd-new probe-legacy --expect refused --expect-key-prefix "${ID_NEW:0:8}" --positive-control soleur
assert_eq 0 "$W_RC" "step 6: the shared probe with a Soleur positive control exits 0"
assert_eq "HEAD:legacy:$(s_key 1) HEAD:soleur:$(s_key 1)" "$(req_kseq)" "step 6: one legacy HEAD then one Soleur HEAD, both of index 1"

# ---- G26: the privileged-bucket scope probe -------------------------------------------------------
echo "--- G26: probe-scope ---"
new_run_s "G26-refused" probe-scope "{$PRD_EXPECT}"
run_s prd-new probe-scope --expect-key-prefix "${ID_NEW:0:8}"
assert_eq 0 "$W_RC" "G26: the privileged listing refused and the shared listing answering exits 0"
assert_eq "$(printf '%s\n' "$S_LOADED_NEW" "refused")" "$W_OUT" "G26: prints refused"
assert_eq "LISTP:soleur: LIST:soleur:" "$(req_kseq)" "G26: one privileged listing then one positive-control listing"
new_run_s "G26-open" probe-scope "{$PRD_EXPECT, \"listp_status\": 200}"
run_s prd-new probe-scope --expect-key-prefix "${ID_NEW:0:8}"
assert_eq 1 "$W_RC" "G26: a 200 listing of the privileged bucket exits 1"
assert_eq "$(printf '%s\n' "$S_LOADED_NEW" "UNEXPECTED-OPEN")" "$W_OUT" "G26: prints UNEXPECTED-OPEN"
new_run_s "G26-control" probe-scope "{$PRD_EXPECT, \"overrides\": {\"LIST:soleur\": [{\"status\": 403}]}}"
run_s prd-new probe-scope --expect-key-prefix "${ID_NEW:0:8}"
assert_eq 2 "$W_RC" "G26: a failed positive control exits 2"
assert_eq "$(printf '%s\n' "$S_LOADED_NEW" "error code=403 reason=control side=soleur")" "$W_OUT" "G26: prints the control error, never refused"
new_run_s "G26-nodate" probe-scope "{$PRD_EXPECT, \"overrides\": {\"LISTP:soleur\": [{\"status\": 403, \"no_date\": true}]}}"
run_s prd-new probe-scope --expect-key-prefix "${ID_NEW:0:8}"
assert_eq 2 "$W_RC" "G26: a refusal without a Date header exits 2"
assert_out "error code=403 reason=date-unreadable" "G26: prints reason=date-unreadable"
assert_eq "LISTP:soleur:" "$(req_kseq)" "G26: no positive control after an unreadable Date"
new_run_s "G26-tier-a" probe-scope "{$TIA_EXPECT}"
run_t prd-old probe-scope --expect-key-prefix "${ID_OLD:0:8}"
assert_eq 0 "$W_RC" "G26: probe-scope accepts --pair tier-a"
assert_out "refused" "G26: Tier-A probe-scope prints refused"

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
assert_eq 0 "$(tv "$total" -ge 23)" "49: --help carries at least 23 launch lines, 8 privileged and 15 shared (got $total)"
DR_B="doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY ${LAUNCH}scripts/r2-state-move.sh"
DR_P="doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY ${LAUNCH}scripts/r2-state-move.sh"
DR_SB="doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY ${LAUNCH}scripts/r2-state-move.sh"
DR_SP="doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY ${LAUNCH}scripts/r2-state-move.sh"
DR_ST="doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY ${LAUNCH}scripts/r2-state-move.sh"
for cmd in \
  "$DR_B key-prefixes --group privileged" \
  "$DR_P probe-legacy --group privileged --expect open --reject-key-prefix <new_key_prefix>" \
  "$DR_B copy-and-prove --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>" \
  "$DR_P probe-legacy --group privileged --expect refused --expect-key-prefix <old_key_prefix> --poll 300" \
  "$DR_B verify --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex>" \
  "$DR_B delete-destination --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>" \
  "$DR_P probe-legacy --group privileged --expect refused --expect-key-prefix <new_key_prefix> --positive-control soleur" \
  "$DR_P state-meta --group privileged --side soleur --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>" \
  "$DR_ST inventory --group shared --pair tier-a --side legacy" \
  "$DR_SP probe-legacy --group shared --expect open --reject-key-prefix <new_tfs_prefix>" \
  "$DR_ST probe-legacy --group shared --pair tier-a --expect open --reject-key-prefix <new_tfs_prefix>" \
  "$DR_SB key-prefixes --group shared --reject-key-prefix <old_tfs_prefix>" \
  "$DR_SB copy-and-prove --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix>" \
  "$DR_SP probe-legacy --group shared --expect refused --expect-key-prefix <old_tfs_prefix> --poll 300" \
  "$DR_ST probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix <old_tia_prefix> --poll 300" \
  "$DR_SB verify --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix> --receipt-manifest <hex>" \
  "$DR_SB delete-destination --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix>" \
  "$DR_ST key-prefixes --group shared --pair tier-a --reject-key-prefix <old_tia_prefix>" \
  "$DR_SP probe-legacy --group shared --expect refused --expect-key-prefix <new_tfs_prefix> --positive-control soleur" \
  "$DR_ST probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix <new_tia_prefix> --positive-control soleur" \
  "$DR_SP state-meta --group shared --side soleur --object <n> --expect-key-prefix <new_tfs_prefix> --receipt-sha256 <hex> --receipt-serial <s> --receipt-lineage <l>" \
  "$DR_SP probe-scope --group shared --expect-key-prefix <new_tfs_prefix>" \
  "$DR_ST probe-scope --group shared --pair tier-a --expect-key-prefix <new_tia_prefix>"; do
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
assert_eq 2 "$(grep -cE 'read_object .* allow-404$' "$WRAPPER" || true)" "R-4: exactly two reads pass allow-404"
assert_eq 2 "$(grep -cF 'read_object soleur "$MAIN_ID" "$MAIN_SECRET" allow-404' "$WRAPPER" || true)" "R-4: both allow-404 reads are Soleur-side reads"
a404_fns="$(awk '/^[a-z_]+\(\) \{/ { fn = $1; sub(/\(\)/, "", fn) } /read_object .* allow-404$/ { print fn }' "$WRAPPER" | LC_ALL=C sort | tr '\n' ' ')"
assert_eq "delete_decide mode_verify_shared " "$a404_fns" "R-4/D4: the allow-404 reads are delete-destination's decision read and shared verify's Soleur read"
# Q5: the bash floor refuses by name before any bash-5 construct runs.
floor_line="$(grep -nF 'if ((BASH_VERSINFO[0] < 5)); then' "$WRAPPER" | cut -d: -f1)" || true
first_ps="$(grep -nE '(<|>)\(' "$WRAPPER" | grep -vE '^[0-9]+:[[:space:]]*#' | head -1 | cut -d: -f1)" || true
assert_eq 0 "$(tv -n "$floor_line" -a "$(printf '%s\n' "$floor_line" | wc -l)" -eq 1)" "Q5: the wrapper carries one bash >= 5 floor check"
assert_eq 0 "$(tv "${floor_line:-99999}" -lt "${first_ps:-0}")" "Q5: the floor check precedes the first process substitution (floor=$floor_line first=$first_ps)"
new_run "Q5-floor" copy-and-prove
assert_fixture_dir "$RUN"
sed 's/^if ((BASH_VERSINFO\[0\] < 5)); then$/if ((BASH_VERSINFO[0] < 99)); then/' "$WRAPPER" >"$RUN/floor99.sh"
assert_eq 1 "$(grep -cF 'if ((BASH_VERSINFO[0] < 99)); then' "$RUN/floor99.sh" || true)" "Q5: the raised-floor copy was built"
W_SAVED_WRAPPER="$WRAPPER"; WRAPPER="$RUN/floor99.sh"
POST_RUN_MODE=raw run_w branch "${copy_args[@]}"
WRAPPER="$W_SAVED_WRAPPER"
assert_eq 78 "$W_RC" "Q5: a bash below the floor exits 78"
assert_eq 1 "$(grep -cE '^\[FATAL\] refusing to run under bash [^ ]+: this script needs bash >= 5\.0 ' <<<"$W_ERR" || true)" "Q5: the refusal names the bash floor"
assert_eq 0 "$(req_count 'true')" "Q5: a bash below the floor sends zero requests"
# PAT-6: the fence and the wrapper validate --key-prefix with one PREFIX_RE.
fence_pre="$(grep -E '^readonly PREFIX_RE=' "$REPO_ROOT/scripts/r2-p4-fence.sh" || true)"
wrap_pre="$(grep -E '^readonly PREFIX_RE=' "$WRAPPER" || true)"
assert_eq 0 "$(tv -n "$fence_pre" -a "$(printf '%s\n' "$fence_pre" | wc -l)" -eq 1 -a "$(printf '%s\n' "$wrap_pre" | wc -l)" -eq 1)" "PAT-6: each script defines PREFIX_RE once"
assert_eq "$wrap_pre" "$fence_pre" "PAT-6: the fence's PREFIX_RE is byte-equal to the wrapper's"

# ---- the runbook's progress-comment vocabulary is the wrapper's say vocabulary ---------------------
echo "--- runbook reason/verdict lists match the wrapper's say vocabulary ---"
if [[ -f "$RUNBOOK" ]]; then
words_of() { tr ' ' '\n' | sed '/^$/d' | LC_ALL=C sort -u; }
w_reasons="$(sed -nE 's/^SAY_REASONS\+?="([^"]*)"$/\1/p' "$WRAPPER" | tr '\n' ' ' | words_of)"
w_words="$(sed -nE 's/^SAY_WORDS\+?="([^"]*)"$/\1/p' "$WRAPPER" | tr '\n' ' ' | words_of)"
rb_reasons="$(sed -nE 's/^- `reason`: `\^\(([^)]*)\)\$`$/\1/p' "$RUNBOOK" | tr '|' ' ' | words_of)"
rb_verdicts="$(sed -nE 's/^- `verdict`: `\^\(([^)]*)\)\$`$/\1/p' "$RUNBOOK" | tr '|' ' ' | words_of)"
assert_eq 0 "$(tv -n "$w_reasons" -a -n "$rb_reasons")" "vocab: both reason lists were read"
assert_eq "$w_reasons" "$rb_reasons" "vocab: the runbook reason list is exactly SAY_REASONS"
labels="$(printf '%s\n' loaded listing put sha256 lineage serial inventory pii manifest | LC_ALL=C sort -u)"
missing="$(LC_ALL=C comm -23 <(LC_ALL=C comm -23 <(printf '%s\n' "$w_words") <(printf '%s\n' "$labels")) <(printf '%s\n' "$rb_verdicts"))"
assert_eq 0 "$(tv -n "$rb_verdicts")" "vocab: the runbook verdict list was read"
assert_eq "" "$missing" "vocab: every SAY_WORDS verdict word (labels excepted) is in the runbook verdict list"
rb_only="$(printf '%s\n' fingerprint=DIFFER fingerprint=equal fingerprint=unreadable heartbeat-unreadable log-unreadable resumed | LC_ALL=C sort -u)"
want_verdicts="$( { LC_ALL=C comm -23 <(printf '%s\n' "$w_words") <(printf '%s\n' "$labels"); printf '%s\n' "$rb_only"; } | LC_ALL=C sort -u)"
assert_eq "$want_verdicts" "$rb_verdicts" "vocab: the runbook verdict list is exactly SAY_WORDS minus labels plus the runbook's own reads"
help_reasons="$(grep -oE 'reason=[a-z0-9-]+' <<<"$HELP" | sed 's/^reason=//' | LC_ALL=C sort -u || true)"
assert_eq 0 "$(tv -n "$help_reasons")" "vocab: --help names reasons"
assert_eq "" "$(LC_ALL=C comm -23 <(printf '%s\n' "$help_reasons") <(printf '%s\n' "$w_reasons"))" "vocab: every reason --help names is in SAY_REASONS"
for fld in index count manifest instances outputs group key_class; do
  n="$(grep -cE "^- \`$fld\`: \`\^" "$RUNBOOK" || true)"
  assert_eq 1 "$n" "vocab: the runbook lists the P4 say field \`$fld\` with its regex"
done
for w in inventory pii manifest; do
  if grep -qE "label words .*\`$w\`" "$RUNBOOK"; then assert_eq 0 0 "vocab: the runbook names \`$w\` as a label word"
  else assert_eq "label word $w" "missing" "vocab: the runbook names \`$w\` as a label word"; fi
done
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

# ==== Guard 3: the wire -- backends, generators and the copy set agree (plan §Guard 3) ===============
echo "=== Guard 3: backends on soleur-terraform-state / soleur-terraform-state-pr-readable equal the copy set plus the native set ==="
# The chokepoint is every .tf and .tf.json file under apps/ and infra/ (git ls-files, the set Terraform
# would load), enumerated at test time, plus the wrapper's shared constants block. The scanner prints
# `found <n>` (backends on the shared bucket), one `backend|remote <file> <bucket> <key> <endpoint>` row
# each, then one `violation <TAG> <detail>` line per failed property. TAGs: FLOOR (fewer than ten
# backends), HOST (an endpoint other than the wrapper's SOLEUR_HOST), EXTRA (a backend key outside
# copy+native), MISSING (a copy or native key with no backend), DUP (a key with two backends), REMOTE (a
# terraform_remote_state key outside the copy set), NATIVE-COPY / NATIVE-EXCLUDED (the native set
# overlaps the copy or excluded set), WRAPPER (the wrapper's copy set is not the plan's nine).
read -r -d '' WIRE_PY <<'PY' || true
import json, os, re, sys

root, wrapper, listfile = sys.argv[1], sys.argv[2], sys.argv[3]
expected_copy = sys.argv[4].split("\n") if sys.argv[4] else []
BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}
FLOOR = 13

wtext = open(wrapper, encoding="utf-8").read()
def warr(name):
    return warr_text(wtext, name)  # ARR_DEF, prepended by wire_scan
hm = re.search(r'(?m)^readonly SOLEUR_HOST="([^"]+)"$', wtext)
host = hm.group(1) if hm else "<none>"
copy, excluded, native = warr("SHARED_COPY_KEYS"), warr("SHARED_EXCLUDED_KEYS"), warr("SHARED_NATIVE_KEYS")

def strip_comments(t):
    out, i, n, q = [], 0, len(t), False
    while i < n:
        c = t[i]
        if q:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(t[i + 1]); i += 2; continue
            if c == '"':
                q = False
            i += 1
        elif c == '"':
            q = True; out.append(c); i += 1
        elif t.startswith("<<", i) and re.match(r"<<-?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\n", t[i:]):
            # A heredoc is blanked (its quotes and #s are text, not syntax).
            hm = re.match(r"<<-?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\n", t[i:])
            em = re.compile(r"(?m)^[ \t]*" + re.escape(hm.group(1)) + r"[ \t]*$").search(t, i + hm.end())
            e = n if em is None else em.end()
            out.append("\n" * t.count("\n", i, e)); i = e
        elif c == "#" or t.startswith("//", i):
            while i < n and t[i] != "\n":
                i += 1
        elif t.startswith("/*", i):
            e = t.find("*/", i + 2)
            e = n if e < 0 else e + 2
            out.append("\n" * t.count("\n", i, e)); i = e
        else:
            out.append(c); i += 1
    return "".join(out)

def block_at(t, start):
    depth, i, q = 0, start, False
    while i < len(t):
        c = t[i]
        if q:
            if c == "\\":
                i += 2; continue
            if c == '"':
                q = False
        elif c == '"':
            q = True
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return t[start + 1:i]
        i += 1
    return t[start + 1:]

def attrs(body):
    def one(name):
        m = re.search(r'(?<![A-Za-z0-9_])' + name + r'\s*=\s*"([^"]*)"', body)
        return m.group(1) if m else "-"
    ep = "-"
    m = re.search(r'(?<![A-Za-z0-9_])endpoints\s*=\s*\{', body)
    if m:
        em = re.search(r'(?<![A-Za-z0-9_])s3\s*=\s*"([^"]*)"', block_at(body, m.end() - 1))
        ep = em.group(1) if em else "-"
    elif re.search(r'(?<![A-Za-z0-9_])endpoint\s*=', body):
        ep = one("endpoint")
    return one("bucket"), one("key"), ep

def as_list(x):
    return x if isinstance(x, list) else [x]

rows = []
for rel in open(listfile, encoding="utf-8").read().split("\n"):
    if not rel:
        continue
    path = os.path.join(root, rel)
    if rel.endswith(".tf.json"):
        doc = json.load(open(path, encoding="utf-8"))
        for tf in as_list(doc.get("terraform", [])):
            for be in as_list(tf.get("backend", [])):
                for s3 in as_list(be.get("s3", [])) if isinstance(be, dict) else []:
                    eps = s3.get("endpoints", {})
                    ep = (as_list(eps)[0] or {}).get("s3", "-") if eps else s3.get("endpoint", "-")
                    rows.append(("backend", rel, s3.get("bucket", "-"), s3.get("key", "-"), ep))
        for data in as_list(doc.get("data", [])):
            for rs in as_list(data.get("terraform_remote_state", [])):
                for name, cfgs in rs.items():
                    for c in as_list(cfgs):
                        if c.get("backend") != "s3":
                            continue
                        cfg = c.get("config", {})
                        eps = cfg.get("endpoints", {})
                        ep = (as_list(eps)[0] or {}).get("s3", "-") if eps else cfg.get("endpoint", "-")
                        rows.append(("remote", rel, cfg.get("bucket", "-"), cfg.get("key", "-"), ep))
        continue
    t = strip_comments(open(path, encoding="utf-8").read())
    for m in re.finditer(r'(?<![A-Za-z0-9_])backend\s+"s3"\s*\{', t):
        rows.append(("backend", rel) + attrs(block_at(t, m.end() - 1)))
    for m in re.finditer(r'(?<![A-Za-z0-9_])data\s+"terraform_remote_state"\s+"[^"]+"\s*\{', t):
        body = block_at(t, m.end() - 1)
        if not re.search(r'(?<![A-Za-z0-9_])backend\s*=\s*"s3"', body):
            continue
        cm = re.search(r'(?<![A-Za-z0-9_])config\s*=\s*\{', body)
        if cm:
            rows.append(("remote", rel) + attrs(block_at(body, cm.end() - 1)))

shared = [r for r in rows if r[2] in BUCKETS]
backends = [r for r in shared if r[0] == "backend"]
print("found %d" % len(backends))
for r in rows:
    print(" ".join(r))
v = []
if len(backends) < FLOOR:
    v.append(("FLOOR", "%d<%d" % (len(backends), FLOOR)))
for r in shared:
    if r[4] != host:
        v.append(("HOST", r[1]))
keys = [r[3] for r in backends]
want = set(copy) | set(native)
for k in sorted(set(keys) - want):
    v.append(("EXTRA", k))
for k in sorted(want - set(keys)):
    v.append(("MISSING", k))
for k in sorted({k for k in keys if keys.count(k) > 1}):
    v.append(("DUP", k))
for r in shared:
    if r[0] == "remote" and r[3] not in copy:
        v.append(("REMOTE", r[3]))
if set(native) & set(copy):
    v.append(("NATIVE-COPY", ",".join(sorted(set(native) & set(copy)))))
if set(native) & set(excluded):
    v.append(("NATIVE-EXCLUDED", ",".join(sorted(set(native) & set(excluded)))))
if copy != expected_copy or not native:
    v.append(("WRAPPER", "copy=%d native=%d" % (len(copy), len(native))))
for tag, detail in v:
    print("violation %s %s" % (tag, detail))
PY

WIRE_ROOT="$SUITE_ROOT/wire"
assert_fixture_dir "$WIRE_ROOT"
mkdir -p "$WIRE_ROOT"
# wire_enum_git <out> <dir>...: the real repo's .tf and .tf.json files under the named top-level dirs.
# git gets a constructed environment (plugins/soleur/AGENTS.md): no inherited GIT_DIR/GIT_INDEX_FILE.
wire_enum_git() {
  local out="$1" d; shift
  local -a specs=()
  for d in "$@"; do specs+=("$d/*.tf" "$d/*.tf.json"); done
  assert_fixture_dir "$out"
  /usr/bin/env -i PATH=/usr/bin:/bin HOME="$SUITE_ROOT" LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    git -C "$REPO_ROOT" ls-files -- "${specs[@]}" >"$out" || true
}
# wire_enum_find <out> <root>: every .tf and .tf.json file in a fixture tree.
wire_enum_find() {
  assert_fixture_dir "$1"
  (cd "$2" && find apps infra -type f \( -name '*.tf' -o -name '*.tf.json' \) 2>/dev/null | LC_ALL=C sort) >"$1" || true
}
# wire_scan <root> <wrapper> <listfile>: prints the scanner output; WIRE_TAGS gets the sorted unique tags.
wire_scan() {
  WIRE_OUT="$(/usr/bin/python3 -I -c "$ARR_DEF"$'\n'"$WIRE_PY" "$1" "$2" "$3" "$(printf '%s\n' "${S_COPY[@]}")" 2>&1)" || WIRE_OUT+=$'\n'"violation SCANNER-ERROR"
  WIRE_TAGS="$( { grep -E '^violation ' <<<"$WIRE_OUT" || true; } | awk '{print $2}' | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')"
  WIRE_FOUND="$(sed -nE 's/^found ([0-9]+)$/\1/p' <<<"$WIRE_OUT")"
}

echo "--- the real repo ---"
wire_enum_git "$WIRE_ROOT/real.list" apps infra
wire_scan "$REPO_ROOT" "$WRAPPER" "$WIRE_ROOT/real.list"
assert_eq "" "$WIRE_TAGS" "Guard 3: no violation on the repo (backend keys == copy + native, every endpoint == SOLEUR_HOST)"
[[ -z "$WIRE_TAGS" ]] || echo "    detail: $( { grep -E '^violation ' <<<"$WIRE_OUT" || true; } | head -20 | tr '\n' ';')"
assert_eq 0 "$(tv "${WIRE_FOUND:-0}" -ge 13)" "Guard 3: the floor holds (at least thirteen backends on the shared/PR-readable state buckets; got ${WIRE_FOUND:-0})"
assert_eq 1 "$(grep -cE '^remote apps/web-platform/infra/main\.tf soleur-terraform-state-pr-readable web-platform/sentry/terraform\.tfstate ' <<<"$WIRE_OUT" || true)" "Guard 3: the terraform_remote_state.sentry config is in the chokepoint"
assert_eq 1 "$(grep -cE "^backend apps/factory-orchestrator/infra/main\.tf soleur-terraform-state ${S_NATIVE[0]//./\\.} " <<<"$WIRE_OUT" || true)" "P4-27: the native key is the factory-orchestrator backend"

# The fixture tree: every enumerated file that holds a backend or a remote state, plus the wrapper.
WIRE_BASE="$WIRE_ROOT/base"
assert_fixture_dir "$WIRE_BASE"
while IFS= read -r rel; do
  [[ -n "$rel" ]] || continue
  if grep -qE 'backend|terraform_remote_state' "$REPO_ROOT/$rel"; then
    mkdir -p "$WIRE_BASE/$(dirname "$rel")"
    cp "$REPO_ROOT/$rel" "$WIRE_BASE/$rel"
  fi
done <"$WIRE_ROOT/real.list"
mkdir -p "$WIRE_BASE/scripts"
cp "$WRAPPER" "$WIRE_BASE/scripts/r2-state-move.sh"
WIRE_N=0
# wire_case <label> <expected tags> <mutation shell snippet, run inside the case root>
wire_case() {
  WIRE_N=$((WIRE_N + 1))
  local d="$WIRE_ROOT/case$WIRE_N"
  assert_fixture_dir "$d"
  cp -a "$WIRE_BASE" "$d"
  local mrc=0
  (cd "$d" && eval "$3") 2>/dev/null || mrc=$?
  wire_enum_find "$d.list" "$d"
  wire_scan "$d" "$d/scripts/r2-state-move.sh" "$d.list"
  # A mutation that did not apply (its pattern matched nothing) can never count as caught.
  if [[ "$mrc" != 0 ]]; then WIRE_TAGS="MUTATION-NOT-APPLIED${WIRE_TAGS:+ $WIRE_TAGS}"; fi
  assert_eq "$2" "$WIRE_TAGS" "$1: the scan reports exactly [$2]"
}
# tf_sub <file> <python re.sub pattern> <replacement> [count]: an in-place edit of a fixture file.
tf_sub() { /usr/bin/python3 -I -c 'import re,sys; p=sys.argv[1]; t=open(p).read(); u=re.sub(sys.argv[2], sys.argv[3], t, count=int(sys.argv[4])); assert u != t, "no change"; open(p,"w").write(u)' "$1" "$2" "$3" "${4:-1}"; }
SH_HOST_RE="https://${SOLEUR_ACCT}\\.r2\\.cloudflarestorage\\.com"
LEGACY_HOST_LIT="https://$LEGACY_HOSTNAME"

echo "--- WH1, W2-W10, WH2: mutations of the wire ---"
wire_case "WH1-baseline" "" ":"
# shellcheck disable=SC2034  # read by the wire_case mutation string, evaluated in this shell
read -r -d '' WH1_TF <<'HCL' || true
terraform {
	backend   "s3"   {
		use_path_style = true
		endpoints = {
			s3 = "@@HOST@@"
		}
		key    = "keyward/terraform.tfstate"
		# bucket = "some-other-bucket"
		bucket = "soleur-terraform-state"
		region = "auto"
	}
}
HCL
wire_case "WH1" "" "printf '%s\n' \"\${WH1_TF//@@HOST@@/https://$SOLEUR_HOSTNAME}\" >apps/keyward/infra/main.tf"
wire_case "W2" "EXTRA" "mkdir -p apps/zz-new/infra && printf 'terraform {\n  backend \"s3\" {\n    bucket    = \"soleur-terraform-state\"\n    key       = \"zz-new/terraform.tfstate\"\n    endpoints = { s3 = \"https://$SOLEUR_HOSTNAME\" }\n  }\n}\n' >apps/zz-new/infra/main.tf"
wire_case "W3" "EXTRA WRAPPER" "tf_sub scripts/r2-state-move.sh '\\n[ \\t]*\"keyward/terraform\\.tfstate\"' ''"
wire_case "W6" "HOST" "tf_sub infra/rundevoo-run/main.tf '${SOLEUR_ACCT}' '${SOLEUR_ACCT:0:31}3'"
wire_case "W7" "HOST" "tf_sub apps/web-platform/infra/main.tf '(?s)(data \"terraform_remote_state\" \"sentry\".*?)$SH_HOST_RE' '\\g<1>$LEGACY_HOST_LIT'"
wire_case "W8" "HOST" "tf_sub apps/cla-evidence/infra/main.tf '${SOLEUR_ACCT}\\.r2' '${SOLEUR_ACCT}.eu.r2'"
wire_case "W9" "EXTRA" "mkdir -p apps/zz-json/infra && printf '{\"terraform\": [{\"backend\": [{\"s3\": [{\"bucket\": \"soleur-terraform-state\", \"key\": \"zz-json/terraform.tfstate\", \"endpoints\": {\"s3\": \"https://$SOLEUR_HOSTNAME\"}}]}]}]}\n' >apps/zz-json/infra/backend.tf.json"
wire_case "W10" "NATIVE-COPY WRAPPER" "tf_sub scripts/r2-state-move.sh '(SHARED_COPY_KEYS=\\()' '\\g<1>\\n  \"${S_NATIVE[0]}\"'"
wire_case "W10-excluded" "NATIVE-EXCLUDED" "tf_sub scripts/r2-state-move.sh '(SHARED_EXCLUDED_KEYS=\\()' '\\g<1>\\n  \"${S_NATIVE[0]}\"'"
wire_case "W-dup" "DUP" "mkdir -p apps/zz-dup/infra && cp apps/keyward/infra/main.tf apps/zz-dup/infra/main.tf"
wire_case "W-remote" "REMOTE" "tf_sub apps/web-platform/infra/main.tf '(?s)(data \"terraform_remote_state\" \"sentry\".*?key\\s*=\\s*\")web-platform/sentry/terraform\\.tfstate' '\\g<1>web-platform/elsewhere/terraform.tfstate'"
wire_case "W-commented" "FLOOR MISSING" "tf_sub infra/github/main.tf '(?m)^(\\s*)backend \"s3\"' '\\g<1># backend \"s3\"'"
# W5 and WH2 mutate the suite's own enumeration of the real repo.
wire_enum_git "$WIRE_ROOT/w5.list" no-such-dir
wire_scan "$REPO_ROOT" "$WRAPPER" "$WIRE_ROOT/w5.list"
assert_eq "FLOOR MISSING" "$WIRE_TAGS" "W5: an enumeration returning zero files reports exactly [FLOOR MISSING]"
wire_enum_git "$WIRE_ROOT/wh2.list" apps
wire_scan "$REPO_ROOT" "$WRAPPER" "$WIRE_ROOT/wh2.list"
assert_eq "FLOOR MISSING" "$WIRE_TAGS" "WH2: an enumeration that skips infra/ reports exactly [FLOOR MISSING]"

echo "--- generators and the account anchor ---"
w_host="$(sed -nE 's/^readonly SOLEUR_HOST="([^"]+)"$/\1/p' "$WRAPPER")"
w_bucket="$(sed -nE 's/^readonly SHARED_BUCKET="([^"]+)"$/\1/p' "$WRAPPER")"
w_tprefix="$(sed -nE 's/^readonly SHARED_TENANT_PREFIX="([^"]+)"$/\1/p' "$WRAPPER")"
assert_eq 0 "$(tv -n "$w_bucket" -a -n "$w_tprefix")" "PAT-4: the wrapper's SHARED_BUCKET and SHARED_TENANT_PREFIX were read"
for gen in cloudflare doppler github; do
  gfile="$REPO_ROOT/plugins/soleur/skills/provision-$gen/scripts/provision-$gen.sh"
  ghost="$(sed -nE 's/^[[:space:]]*endpoints[[:space:]]*=[[:space:]]*\{[[:space:]]*s3[[:space:]]*=[[:space:]]*"([^"]+)".*$/\1/p' "$gfile")"
  assert_eq "$w_host" "$ghost" "Guard 3: the provision-$gen generator heredoc's endpoints.s3 is the wrapper's SOLEUR_HOST"
  # PAT-4: the bucket and the tenants/ key prefix the wrapper's tenant refusal matches.
  gbucket="$(sed -nE 's/^[[:space:]]*bucket[[:space:]]*=[[:space:]]*"([^"]+)"[[:space:]]*$/\1/p' "$gfile")"
  gkey="$(sed -nE 's/^[[:space:]]*key[[:space:]]*=[[:space:]]*"([^"]+)"[[:space:]]*$/\1/p' "$gfile")"
  assert_eq "$w_bucket" "$gbucket" "PAT-4: the provision-$gen generator heredoc's bucket is the wrapper's SHARED_BUCKET"
  assert_eq "${w_tprefix}\${SLUG}/$gen.tfstate" "$gkey" "PAT-4: the provision-$gen generator heredoc's key starts with the wrapper's SHARED_TENANT_PREFIX"
done
census_acct="$(sed -nE 's/^const MAIN_ACCOUNT = "([0-9a-f]{32})";$/\1/p' "$REPO_ROOT/apps/keyward/worker/test/account-census.test.js")"
assert_eq "https://$census_acct.$R2_DOMAIN" "$w_host" "Guard 3 anchor: SOLEUR_HOST names account-census.test.js MAIN_ACCOUNT"
# PAT-3: the code form, in comment-stripped text, so a comment quoting the expression cannot satisfy it.
assert_eq 1 "$(sed -E -e 's@(^|[[:space:]])(#|//).*$@@' "$REPO_ROOT/apps/web-platform/infra/variables.tf" | grep -cE "^[[:space:]]*condition[[:space:]]*=[[:space:]]*var\\.cf_account_id != \"$LEGACY_ACCT\"[[:space:]]*$" || true)" "Guard 3 anchor: variables.tf still rejects the legacy account as cf_account_id (code form)"
assert_eq 0 "$(printf '  # condition = var.cf_account_id != "%s"\n' "$LEGACY_ACCT" | sed -E -e 's@(^|[[:space:]])(#|//).*$@@' | grep -cE "^[[:space:]]*condition[[:space:]]*=[[:space:]]*var\\.cf_account_id != \"$LEGACY_ACCT\"[[:space:]]*$" || true)" "PAT-3: a comment quoting the condition does not satisfy the anchor"

# ---- S.floor: the suite's own floor call (AC9b survivors H3c/H3d/H3e, 2026-12-13) -----------------
# Exactly one column-0 `print_results <N>` call, no bare one, and N at least R2SM_FLOOR_MIN. The
# minimum is a separate literal so a mutant that lowers the floor alone is caught.
R2SM_FLOOR_MIN=2893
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
assert_eq 0 "$(tv "$RUN_N" -ge 214)" "floor: at least 214 wrapper runs executed (got $RUN_N)"

print_results 2893
