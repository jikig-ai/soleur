#!/usr/bin/env bash
# plugins/soleur/test/r2-luks-header-move.test.sh
#
# Deterministic TDD + hardening + real non-root /dev/shm cryptsetup round-trip suite
# for scripts/r2-luks-header-move.sh (#13199 P5, CTO rulings P5-1..P5-7, CLO redaction).
#
# Rows:
#   LH1-LH5   Hardening: xtrace, -p, BASH_XTRACEFD, REDIRECT_ENV, bb4a334a refusal, zero-leak scan
#   LH6-LH14  Fake-R2 inventory, copy, verify, tamper refusal, boundary-check, delete-destination
#   LH15-LH17 4-target C4 probe-scope + per-target over-scope mutation failures
#   LH18-LH24 Real non-root /dev/shm cryptsetup restore-proof (N=1, N=2 historical rc=2, 0/2 fail,
#             corrupt fail, uppercase UUID normalization, non-tmpfs refusal, /dev/shm cleanup)
#   LH25-LH28 overwrite-doppler secret-first order, --config resume, written= sentinel,
#             #14209 real CLI activity string + prd_workspaces_luks vs _web prefix isolation, retry
#   LH29      Runbook ## P5 subcommand parity
#
# Needs only bash >= 5, python3, coreutils, jq, cryptsetup (no network, no sudo, no live Doppler).

set -uo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SUT="$REPO_ROOT/scripts/r2-luks-header-move.sh"
RUNBOOK="$REPO_ROOT/knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

SUITE_ROOT="$(mktemp -d "${TMPDIR:-/var/tmp}/r2lhm.XXXXXXXX")"
assert_fixture_dir "$SUITE_ROOT"
trap 'rm -rf "${SUITE_ROOT:?}"' EXIT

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
(
  PASS=0; FAIL=0
  assert_eq "a" "a" "self-test pass"
  assert_eq "a" "b" "self-test fail" 2>/dev/null
  if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
    printf 'FATAL: instrument self-test failed (PASS=%s FAIL=%s)\n' "$PASS" "$FAIL" >&2
    exit 2
  fi
) || exit 2

# --- Synthetic fixture credentials (prefix f170 enables test seam; never real creds) -------------
readonly KID_SOL_W1="f1701111aaaaaaaaaaaaaaaaaaaaaaaa"
readonly SEC_SOL_W1="f1701111bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
readonly KID_LEG_W1="f1702222aaaaaaaaaaaaaaaaaaaaaaaa"
readonly SEC_LEG_W1="f1702222bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
readonly KID_OLD_W1="f1703333aaaaaaaaaaaaaaaaaaaaaaaa"
readonly SEC_OLD_W1="f1703333bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

readonly KID_SOL_WEB="f1704444aaaaaaaaaaaaaaaaaaaaaaaa"
readonly SEC_SOL_WEB="f1704444bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
readonly KID_LEG_WEB="f1705555aaaaaaaaaaaaaaaaaaaaaaaa"
readonly SEC_LEG_WEB="f1705555bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
readonly KID_OLD_WEB="f1706666aaaaaaaaaaaaaaaaaaaaaaaa"
readonly SEC_OLD_WEB="f1706666bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

readonly BAD_ADMIN_KID="bb4a334aaaaaaaaaaaaaaaaaaaaaaaaa"
readonly BAD_ADMIN_SEC="bb4a334abbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

readonly FAKE_PASS_LIVE="syntheticLivePassphraseForLuksTest000001"
readonly FAKE_PASS_HIST="syntheticOldHistoricalPassphraseTest0002"

# --- Fake tool directory: fake curl (S3 R2 state on disk) + fake doppler -------------------------
TOOLDIR="$SUITE_ROOT/tooldir"
R2_STORE="$SUITE_ROOT/r2store"
DOP_STORE="$SUITE_ROOT/dopstore"
mkdir -p "$TOOLDIR" "$R2_STORE" "$DOP_STORE"
assert_fixture_dir "$TOOLDIR"
assert_fixture_dir "$R2_STORE"
assert_fixture_dir "$DOP_STORE"

# Link real core utilities into TOOLDIR so SUT can use TOOLDIR cleanly under fixture creds
for util in cryptsetup sha256sum md5sum jq stat truncate findmnt df rm shred base64 dd; do
  p="$(command -v "$util" 2>/dev/null || true)"
  if [[ -n "$p" ]]; then ln -sf "$p" "$TOOLDIR/$util"; fi
done

cat > "$TOOLDIR/curl" <<'PYEOF'
#!/usr/bin/env python3
"""Fake SigV4 R2 curl for r2-luks-header-move.test.sh (state in FAKE_R2_STORE)."""
import base64, hashlib, json, os, re, sys, time
from email.utils import formatdate
from pathlib import Path
from urllib.parse import urlparse, parse_qs

store = Path(os.environ["FAKE_R2_STORE"])
cfg_file = None
method = "GET"
out_file = None
dump_hdr = None
write_out = ""
upload_file = None
headers = {}
url = None

args = sys.argv[1:]
i = 0
while i < len(args):
    a = args[i]
    if a in ("-K", "--config"):
        cfg_file = args[i + 1]; i += 2
    elif a == "-X":
        method = args[i + 1]; i += 2
    elif a == "-I":
        method = "HEAD"; i += 1
    elif a == "-o":
        out_file = args[i + 1]; i += 2
    elif a == "-D":
        dump_hdr = args[i + 1]; i += 2
    elif a == "-w":
        write_out = args[i + 1]; i += 2
    elif a == "-T":
        method = "PUT"; upload_file = args[i + 1]; i += 2
    elif a == "-H":
        k, _, v = args[i + 1].partition(":")
        headers[k.strip().lower()] = v.strip(); i += 2
    elif a in ("--aws-sigv4", "--max-time", "--connect-timeout", "--retry"):
        i += 2
    elif a.startswith("-"):
        i += 1
    else:
        url = a; i += 1

kid = ""
sec = ""
if cfg_file:
    txt = Path(cfg_file).read_text(encoding="utf-8")
    m = re.search(r'user\s*=\s*"([^:"]+):([^"]+)"', txt)
    if m:
        kid, sec = m.group(1), m.group(2)

# Record call (never record secret)
with (store / "calls.log").open("a", encoding="utf-8") as fh:
    fh.write(f"{method} {url} kid_prefix={kid[:8]}\n")

parsed = urlparse(url or "")
host = parsed.netloc
path = parsed.path.lstrip("/")
qs = parse_qs(parsed.query)
parts = path.split("/", 1)
bucket = parts[0] if parts else ""
key = parts[1] if len(parts) > 1 else ""

side = "soleur" if host.startswith("66d4f93f") else ("legacy" if host.startswith("4d5ba6f0") else "other")

policy_path = store / "policy.json"
policy = json.loads(policy_path.read_text()) if policy_path.exists() else {}

def respond(code, body=b"", extra_hdrs=None):
    date_hdr = policy.get("date_override", formatdate(time.time(), usegmt=True))
    hdr_lines = [f"HTTP/1.1 {code} OK", f"Date: {date_hdr}"]
    if extra_hdrs:
        for k, v in extra_hdrs.items():
            hdr_lines.append(f"{k}: {v}")
    hdr_lines.append("")
    if dump_hdr:
        Path(dump_hdr).write_text("\r\n".join(hdr_lines) + "\r\n", encoding="utf-8")
    if out_file:
        if out_file == "/dev/null":
            pass
        else:
            Path(out_file).write_bytes(body)
    else:
        sys.stdout.buffer.write(body)
    if write_out:
        out = write_out.replace("%{http_code}", str(code))
        sys.stdout.write(out)
    sys.exit(0)

# Authorization check via policy.allow map: { "<kid_prefix>": [ "<side>:<bucket>", ... ] }
allow_map = policy.get("allow", {})
allowed = allow_map.get(kid[:8], [])
if f"{side}:{bucket}" not in allowed:
    respond(403, b"<Error><Code>AccessDenied</Code></Error>")

bdir = store / side / bucket
bdir.mkdir(parents=True, exist_ok=True)

if method == "GET" and not key and qs.get("list-type") == ["2"]:
    keys = sorted([p.name for p in bdir.iterdir() if p.is_file()])
    trunc = "true" if policy.get("force_truncated") else "false"
    items = []
    for k in keys:
        data = (bdir / k).read_bytes()
        etag = hashlib.md5(data).hexdigest()
        items.append(
            f"<Contents><Key>{k}</Key><Size>{len(data)}</Size><ETag>\"{etag}\"</ETag></Contents>"
        )
    xml = (
        f'<?xml version="1.0" encoding="UTF-8"?>'
        f'<ListBucketResult><Name>{bucket}</Name><KeyCount>{len(keys)}</KeyCount>'
        f'<IsTruncated>{trunc}</IsTruncated>{"".join(items)}</ListBucketResult>'
    ).encode("utf-8")
    respond(200, xml, {"Content-Type": "application/xml"})

if method == "HEAD" and not key:
    respond(200, b"")

obj = bdir / key
if method == "HEAD":
    if not obj.exists():
        respond(404, b"")
    data = obj.read_bytes()
    etag = hashlib.md5(data).hexdigest()
    respond(200, b"", {"Content-Length": str(len(data)), "ETag": f'"{etag}"'})

if method == "GET":
    if not obj.exists():
        respond(404, b"")
    data = obj.read_bytes()
    etag = hashlib.md5(data).hexdigest()
    respond(200, data, {"Content-Length": str(len(data)), "ETag": f'"{etag}"'})

if method == "PUT":
    if headers.get("if-none-match") == "*" and obj.exists():
        respond(412, b"<Error><Code>PreconditionFailed</Code></Error>")
    if upload_file == "-":
        data = sys.stdin.buffer.read()
    else:
        data = Path(upload_file).read_bytes()
    want_md5 = headers.get("content-md5", "")
    if want_md5:
        got_md5 = base64.b64encode(hashlib.md5(data).digest()).decode("ascii")
        if got_md5 != want_md5:
            respond(400, b"<Error><Code>BadDigest</Code></Error>")
    obj.write_bytes(data)
    etag = hashlib.md5(data).hexdigest()
    respond(200, b"", {"ETag": f'"{etag}"'})

if method == "DELETE":
    if obj.exists():
        obj.unlink()
    respond(204, b"")

respond(405, b"")
PYEOF
chmod +x "$TOOLDIR/curl"

cat > "$TOOLDIR/doppler" <<'PYEOF'
#!/usr/bin/env python3
"""Fake doppler CLI for r2-luks-header-move.test.sh (state in FAKE_DOP_STORE)."""
import json, os, sys
from pathlib import Path

store = Path(os.environ["FAKE_DOP_STORE"])
state_file = store / "state.json"
state = json.loads(state_file.read_text()) if state_file.exists() else {"secrets": {}, "calls": [], "activity": [], "fail_on": ""}

args = sys.argv[1:]
state["calls"].append(args)

def save():
    state_file.write_text(json.dumps(state))

def get_flag(name, default=""):
    for idx, a in enumerate(args):
        if a == name and idx + 1 < len(args):
            return args[idx + 1]
    return default

if len(args) >= 2 and args[0] == "secrets" and args[1] == "set":
    name = args[2]
    proj = get_flag("-p")
    cfg = get_flag("-c")
    val = sys.stdin.read()
    if state.get("fail_on") == f"{cfg}:{name}":
        save()
        sys.stderr.write("simulated doppler set failure\n")
        sys.exit(1)
    k = f"{proj}/{cfg}/{name}"
    prev = state["secrets"].get(k)
    state["secrets"][k] = val
    if prev != val:
        # Exact live Doppler CLI activity text format (#14209)
        state["activity"].insert(0, {
            "id": f"act-{len(state['activity'])+1}",
            "project": proj,
            "created_at": "2026-12-15T14:00:00.000Z",
            "text": f"Modified secrets in {cfg} of {proj} project with 1 updated"
        })
    save()
    sys.exit(0)

if len(args) >= 2 and args[0] == "secrets" and args[1] == "get":
    name = args[2]
    proj = get_flag("-p")
    cfg = get_flag("-c")
    k = f"{proj}/{cfg}/{name}"
    save()
    if k not in state["secrets"]:
        sys.exit(1)
    sys.stdout.write(state["secrets"][k])
    sys.exit(0)

if len(args) >= 1 and args[0] == "activity":
    proj = get_flag("-p")
    save()
    rows = [r for r in state["activity"] if r.get("project") == proj]
    sys.stdout.write(json.dumps(rows))
    sys.exit(0)

save()
sys.exit(2)
PYEOF
chmod +x "$TOOLDIR/doppler"

# --- Build 2 real synthetic LUKS2 header backups in SUITE_ROOT (one live key, one historical) ---
HDR_BUILD="$SUITE_ROOT/hdrs"
mkdir -p "$HDR_BUILD"
assert_fixture_dir "$HDR_BUILD"

make_synth_luks_header() {
  local pass="$1" out_img="$2"
  local backing="$HDR_BUILD/back.$$.$RANDOM.img"
  truncate -s 32M "$backing"
  printf '%s' "$pass" | /usr/bin/cryptsetup luksFormat --type luks2 --pbkdf pbkdf2 \
    --pbkdf-force-iterations 1000 --cipher aes-xts-plain64 --key-size 512 \
    --batch-mode --disable-locks --key-file - "$backing" >/dev/null 2>&1
  local uuid
  uuid="$(/usr/bin/cryptsetup luksUUID "$backing")"
  /usr/bin/cryptsetup luksHeaderBackup "$backing" --header-backup-file "$out_img" >/dev/null 2>&1
  rm -f "$backing"
  printf '%s' "$uuid"
}

UUID_W1_LIVE="$(make_synth_luks_header "$FAKE_PASS_LIVE" "$HDR_BUILD/w1-live.img")"
UUID_W1_HIST="$(make_synth_luks_header "$FAKE_PASS_HIST" "$HDR_BUILD/w1-hist.img")"
UUID_WEB_LIVE="$(make_synth_luks_header "$FAKE_PASS_LIVE" "$HDR_BUILD/web-live.img")"
# Uppercase version of UUID_WEB_LIVE to verify case-insensitive UUID matching
UUID_WEB_UPPER="$(printf '%s' "$UUID_WEB_LIVE" | tr 'a-f' 'A-F')"

reset_r2() {
  rm -rf "$R2_STORE"
  mkdir -p "$R2_STORE/legacy/soleur-workspaces-luks-header" \
           "$R2_STORE/legacy/soleur-workspaces-luks-header-web" \
           "$R2_STORE/soleur/soleur-workspaces-luks-header" \
           "$R2_STORE/soleur/soleur-workspaces-luks-header-web" \
           "$R2_STORE/soleur/soleur-terraform-state" \
           "$R2_STORE/soleur/soleur-terraform-state-privileged"
  cat > "$R2_STORE/policy.json" <<JSONEOF
{
  "allow": {
    "f1701111": ["soleur:soleur-workspaces-luks-header"],
    "f1702222": ["legacy:soleur-workspaces-luks-header"],
    "f1703333": ["legacy:soleur-workspaces-luks-header"],
    "f1704444": ["soleur:soleur-workspaces-luks-header-web"],
    "f1705555": ["legacy:soleur-workspaces-luks-header-web"],
    "f1706666": ["legacy:soleur-workspaces-luks-header-web"]
  }
}
JSONEOF
}

reset_doppler() {
  rm -rf "$DOP_STORE"
  mkdir -p "$DOP_STORE"
  cat > "$DOP_STORE/state.json" <<JSONEOF
{
  "secrets": {
    "soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_ACCESS_KEY_ID": "$KID_OLD_W1",
    "soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY": "$SEC_OLD_W1",
    "soleur/prd_workspaces_luks_web/WORKSPACES_HEADER_R2_ACCESS_KEY_ID": "$KID_OLD_WEB",
    "soleur/prd_workspaces_luks_web/WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY": "$SEC_OLD_WEB"
  },
  "calls": [],
  "activity": [
    {
      "id": "act-pre-web",
      "project": "soleur",
      "created_at": "2026-12-15T13:55:00.000Z",
      "text": "Modified secrets in prd_workspaces_luks_web of soleur project with 1 updated"
    }
  ],
  "fail_on": ""
}
JSONEOF
}

OUT=""
ERR=""
RRC=0
run_sut() {
  local outf="$SUITE_ROOT/out.txt" errf="$SUITE_ROOT/err.txt"
  : > "$outf"; : > "$errf"
  RRC=0
  /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 \
    R2_LUKS_MOVE_TOOLDIR="$TOOLDIR" \
    FAKE_R2_STORE="$R2_STORE" \
    FAKE_DOP_STORE="$DOP_STORE" \
    "$@" /usr/bin/bash --noprofile --norc -p "$SUT" "${SUT_ARGS[@]}" >"$outf" 2>"$errf" || RRC=$?
  OUT="$(cat "$outf")"
  ERR="$(cat "$errf")"
}

# ==================================================================================================
echo "--- LH1-LH5: Hardening & token safety ---"
# ==================================================================================================

# LH1: xtrace refusal (rc=78)
rc=0
/usr/bin/bash --noprofile --norc -px "$SUT" --help >"$SUITE_ROOT/lh1.out" 2>"$SUITE_ROOT/lh1.err" || rc=$?
assert_eq 78 "$rc" "LH1: xtrace refuses with exit 78"

# LH2: missing -p refusal (rc=78)
rc=0
/usr/bin/bash --noprofile --norc "$SUT" --help >"$SUITE_ROOT/lh2.out" 2>"$SUITE_ROOT/lh2.err" || rc=$?
assert_eq 78 "$rc" "LH2: non-privileged bash (no -p) refuses with exit 78"

# LH3: BASH_XTRACEFD refusal (rc=78)
rc=0
BASH_XTRACEFD=2 /usr/bin/bash --noprofile --norc -p "$SUT" --help >"$SUITE_ROOT/lh3.out" 2>"$SUITE_ROOT/lh3.err" || rc=$?
assert_eq 78 "$rc" "LH3: BASH_XTRACEFD refuses with exit 78"

# LH4: bb4a334a (CF_API_TOKEN_R2) hard refusal on key-prefixes and probe-legacy
reset_r2
SUT_ARGS=(key-prefixes --bucket-class web1)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$BAD_ADMIN_KID" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$BAD_ADMIN_SEC"
assert_eq 2 "$RRC" "LH4a: key-prefixes refuses bb4a334a with exit 2"
assert_has "$OUT$ERR" "forbidden-admin-token" "LH4a: names forbidden-admin-token"

SUT_ARGS=(probe-legacy --bucket-class web1 --expect open)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$BAD_ADMIN_KID" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$BAD_ADMIN_SEC"
assert_eq 2 "$RRC" "LH4b: probe-legacy refuses bb4a334a with exit 2"

# LH5: REDIRECT_ENV refusal on overwrite-doppler
reset_doppler
SUT_ARGS=(overwrite-doppler --config prd_workspaces_luks)
run_sut \
  DOPPLER_API_HOST="https://evil.example" \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 2 "$RRC" "LH5: overwrite-doppler refuses DOPPLER_API_HOST with exit 2"

# ==================================================================================================
echo "--- LH6-LH14: Inventory, copy, verify, tamper, boundary-check, delete-destination ---"
# ==================================================================================================

reset_r2
cp "$HDR_BUILD/w1-live.img" "$R2_STORE/legacy/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img"
cp "$HDR_BUILD/w1-hist.img" "$R2_STORE/legacy/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"

# LH6: key-prefixes prints 8-hex prefix and never leaks full ID or secret
SUT_ARGS=(key-prefixes --bucket-class web1)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 0 "$RRC" "LH6: key-prefixes exits 0"
assert_has "$OUT" "key_prefix=f1703333" "LH6: emits 8-hex key_prefix"
assert_lack "$OUT$ERR" "$KID_OLD_W1" "LH6: never prints full key ID"
assert_lack "$OUT$ERR" "$SEC_OLD_W1" "LH6: never prints secret"

# LH7: inventory discovers 2 valid headers, opaque indices, never prints full UUID
SUT_ARGS=(inventory --bucket-class web1 --side legacy --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH7: inventory exits 0"
assert_has "$OUT" "count=2" "LH7: reports count=2"
assert_has "$OUT" "index=1" "LH7: reports index=1"
assert_has "$OUT" "index=2" "LH7: reports index=2"
assert_lack "$OUT$ERR" "$UUID_W1_LIVE" "LH7: never prints full UUID"
assert_lack "$OUT$ERR" "workspaces-luks-header-${UUID_W1_LIVE}.img" "LH7: never prints full object key"

# LH8: inventory fails closed on unexpected key (.probe/123)
printf 'probe' > "$R2_STORE/legacy/soleur-workspaces-luks-header/.probe-123"
SUT_ARGS=(inventory --bucket-class web1 --side legacy --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 1 "$RRC" "LH8: unexpected key fails closed (exit 1)"
assert_has "$OUT$ERR" "unexpected-key" "LH8: names unexpected-key"
rm -f "$R2_STORE/legacy/soleur-workspaces-luks-header/.probe-123"

# LH9: inventory fails closed on IsTruncated=true
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d["force_truncated"] = True; p.write_text(json.dumps(d))
'
SUT_ARGS=(inventory --bucket-class web1 --side legacy --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 1 "$RRC" "LH9: truncated listing fails closed (exit 1)"
assert_has "$OUT$ERR" "truncated" "LH9: names truncated"
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d["force_truncated"] = False; p.write_text(json.dumps(d))
'

# LH10: copy streams both objects to Soleur and emits deterministic manifest
SUT_ARGS=(copy --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH10: copy exits 0"
assert_has "$OUT" "copied bucket_class=web1 count=2" "LH10: emits copied summary"
MANIFEST_W1="$(printf '%s\n' "$OUT" | sed -nE 's/.*manifest=([0-9a-f]{64}).*/\1/p' | tail -n 1)"
assert_eq 64 "${#MANIFEST_W1}" "LH10: manifest is 64-hex"
assert_lack "$OUT$ERR" "$UUID_W1_LIVE" "LH10: copy never leaks full UUID"

# LH11: second copy fails closed (non-empty Soleur destination)
SUT_ARGS=(copy --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 2 "$RRC" "LH11: copy refuses non-empty Soleur destination (exit 2)"

# LH12: verify confirms exact bytes/sha256/etag/manifest parity; tamper fails closed
SUT_ARGS=(verify --bucket-class web1 --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH12a: verify exits 0 on matching copies"
assert_has "$OUT" "verified bucket_class=web1 count=2 manifest=$MANIFEST_W1" "LH12a: emits verified receipt"

# Tamper 1 byte in Soleur copy -> verify MUST exit 1
cp "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img" "$SUITE_ROOT/save.img"
printf 'X' | dd of="$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img" bs=1 seek=4096 conv=notrunc 2>/dev/null
SUT_ARGS=(verify --bucket-class web1 --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 1 "$RRC" "LH12b: 1-byte tamper fails verify (exit 1)"
assert_has "$OUT$ERR" "differ" "LH12b: reports differ"
mv "$SUITE_ROOT/save.img" "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img"

# LH13: boundary-check prints before-boundary when equal, after-boundary when new object added
SUT_ARGS=(boundary-check --bucket-class web1 --side soleur --staged --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 0 "$RRC" "LH13a: boundary-check exits 0 when unchanged"
assert_has "$OUT" "before-boundary bucket_class=web1 side=soleur" "LH13a: emits before-boundary"

cp "$HDR_BUILD/web-live.img" "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_WEB_LIVE}.img"
SUT_ARGS=(boundary-check --bucket-class web1 --side soleur --staged --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 1 "$RRC" "LH13b: boundary-check exits 1 on added object"
assert_has "$OUT" "after-boundary bucket_class=web1 side=soleur" "LH13b: emits after-boundary"
rm -f "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_WEB_LIVE}.img"

# LH14: delete-destination requires legacy sha256 equality and leaves KeyCount=0
SUT_ARGS=(delete-destination --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH14: delete-destination exits 0"
assert_has "$OUT" "deleted bucket_class=web1 count=2" "LH14: reports deleted count=2"
assert_has "$OUT" "listing-empty side=soleur" "LH14: confirms KeyCount=0"

# ==================================================================================================
echo "--- LH15-LH17: 4-target C4 probe-scope + over-scope mutations ---"
# ==================================================================================================

# LH15: properly scoped Soleur web1 pair passes all 4 negative targets + 200 own bucket
SUT_ARGS=(probe-scope --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 0 "$RRC" "LH15: probe-scope exits 0 when isolated"
assert_has "$OUT" "scope-ok bucket_class=web1" "LH15: prints scope-ok"

# LH16: over-scoped mutation on sibling header bucket fails probe-scope (closes #9377 C1)
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text())
d["allow"]["f1701111"].append("soleur:soleur-workspaces-luks-header-web")
p.write_text(json.dumps(d))
'
SUT_ARGS=(probe-scope --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 1 "$RRC" "LH16: over-scoped sibling header bucket fails probe-scope (exit 1)"
assert_has "$OUT$ERR" "UNEXPECTED-OPEN" "LH16: reports UNEXPECTED-OPEN"

# LH17: over-scoped mutation on soleur-terraform-state fails probe-scope (ADR-119 C4)
reset_r2
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text())
d["allow"]["f1704444"].append("soleur:soleur-terraform-state")
p.write_text(json.dumps(d))
'
SUT_ARGS=(probe-scope --bucket-class web --staged)
run_sut \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB"
assert_eq 1 "$RRC" "LH17: over-scoped tfstate bucket fails probe-scope (exit 1)"
assert_has "$OUT$ERR" "UNEXPECTED-OPEN" "LH17: reports UNEXPECTED-OPEN"

# ==================================================================================================
echo "--- LH18-LH24: Real non-root /dev/shm cryptsetup restore-proof ---"
# ==================================================================================================

reset_r2
cp "$HDR_BUILD/w1-live.img" "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img"
cp "$HDR_BUILD/w1-hist.img" "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"
cp "$HDR_BUILD/web-live.img" "$R2_STORE/soleur/soleur-workspaces-luks-header-web/workspaces-luks-header-${UUID_WEB_UPPER}.img"

# LH18: N=2 (1 live match + 1 historical rc=2 mismatch) passes P5-6 bar, zero /dev/shm residue
before_shm="$(find /dev/shm -maxdepth 1 -name 'r2lhm-*' 2>/dev/null | wc -l)"
SUT_ARGS=(restore-proof --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
after_shm="$(find /dev/shm -maxdepth 1 -name 'r2lhm-*' 2>/dev/null | wc -l)"
assert_eq 0 "$RRC" "LH18: N=2 restore-proof (1 match + 1 historical rc=2) exits 0"
assert_has "$OUT" "restore_proof=ok bucket_class=web1 count=2 matched_count=1" "LH18: emits restore_proof=ok matched_count=1"
assert_has "$OUT" "header_restore=ok" "LH18: emits header_restore=ok"
assert_has "$OUT" "uuid_match=equal" "LH18: emits uuid_match=equal"
assert_has "$OUT" "passphrase_test=ok" "LH18: emits passphrase_test=ok"
assert_has "$OUT" "passphrase_test=mismatch" "LH18: records historical rc=2 as mismatch"
assert_has "$OUT" "neg_control=refused" "LH18: emits neg_control=refused"
assert_eq "$before_shm" "$after_shm" "LH18: zero leftover scratch dirs under /dev/shm"
assert_lack "$OUT$ERR" "$FAKE_PASS_LIVE" "LH18: never leaks passphrase"
assert_lack "$OUT$ERR" "$UUID_W1_LIVE" "LH18: never leaks full UUID"

# LH19: N=1 with uppercase UUID key + live env + Soleur WORKSPACES_HEADER_R2_ENDPOINT passes
SUT_ARGS=(restore-proof --bucket-class web)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_SOL_WEB" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_HEADER_R2_ENDPOINT="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
assert_eq 0 "$RRC" "LH19: N=1 live env restore-proof (uppercase UUID) exits 0"
assert_has "$OUT" "restore_proof=ok bucket_class=web count=1 matched_count=1" "LH19: emits matched_count=1"

# LH20: live env with legacy WORKSPACES_HEADER_R2_ENDPOINT fails closed
SUT_ARGS=(restore-proof --bucket-class web)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_SOL_WEB" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_HEADER_R2_ENDPOINT="https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
assert_eq 2 "$RRC" "LH20: live restore-proof refuses legacy endpoint (exit 2)"
assert_has "$OUT$ERR" "endpoint-mismatch" "LH20: names endpoint-mismatch"

# LH21: N=2 with matched_count=0 (wrong passphrase for both) fails closed
SUT_ARGS=(restore-proof --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  WORKSPACES_LUKS_KEY="wrongPassphraseMatchingNeitherHeader0000"
assert_eq 1 "$RRC" "LH21: N=2 with matched_count=0 fails closed (exit 1)"
assert_has "$OUT$ERR" "zero-passphrase-matches" "LH21: names zero-passphrase-matches"

# LH22: N=1 mismatch fails closed
SUT_ARGS=(restore-proof --bucket-class web --staged)
run_sut \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_HIST"
assert_eq 1 "$RRC" "LH22: N=1 mismatch fails closed (exit 1)"

# LH23: corrupt header fails closed (not masked as historical rc=2)
rm -f "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"
printf 'NOT_A_LUKS_HEADER_CORRUPT_DATA_1234567890' > "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"
SUT_ARGS=(restore-proof --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
assert_eq 1 "$RRC" "LH23: corrupt header fails closed even when other header matches (exit 1)"
assert_has "$OUT$ERR" "header_restore=fail" "LH23: reports header_restore=fail"

# LH24: non-tmpfs scratch dir refused
SUT_ARGS=(restore-proof --bucket-class web --staged)
run_sut \
  R2_LUKS_MOVE_SHM_DIR="$SUITE_ROOT" \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
assert_eq 2 "$RRC" "LH24: non-tmpfs scratch dir refused (exit 2)"
assert_has "$OUT$ERR" "not-tmpfs" "LH24: names not-tmpfs"

# ==================================================================================================
echo "--- LH25-LH28: overwrite-doppler secret-first, resume, sentinel, #14209 regex ---"
# ==================================================================================================

# LH25: happy path writes secret FIRST then key ID SECOND into both configs, verifies real CLI activity text
reset_doppler
SUT_ARGS=(overwrite-doppler)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB"
assert_eq 0 "$RRC" "LH25: overwrite-doppler exits 0"
assert_has "$OUT" "overwritten config=prd_workspaces_luks key_prefix=f1701111" "LH25: web1 overwritten"
assert_has "$OUT" "overwritten config=prd_workspaces_luks_web key_prefix=f1704444" "LH25: web overwritten"
assert_lack "$OUT$ERR" "$SEC_SOL_W1" "LH25: never echoes secret"

order_ok="$(python3 -c '
import json, pathlib
st = json.loads(pathlib.Path("'"$DOP_STORE"'/state.json").read_text())
sets = [(c[2], c[c.index("-c")+1]) for c in st["calls"] if len(c) >= 3 and c[0] == "secrets" and c[1] == "set"]
want = [
  ("WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY", "prd_workspaces_luks"),
  ("WORKSPACES_HEADER_R2_ACCESS_KEY_ID", "prd_workspaces_luks"),
  ("WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY", "prd_workspaces_luks_web"),
  ("WORKSPACES_HEADER_R2_ACCESS_KEY_ID", "prd_workspaces_luks_web"),
]
print("yes" if sets == want else f"no:{sets}")
')"
assert_eq "yes" "$order_ok" "LH25: secret-first write order verified across both configs"

# LH26: #14209 prefix-isolation negative fixture: prd_workspaces_luks_web activity MUST NOT satisfy prd_workspaces_luks
reset_doppler
python3 -c '
import json, pathlib
p = pathlib.Path("'"$DOP_STORE"'/state.json")
d = json.loads(p.read_text())
# Set secrets already equal so no new activity is appended for prd_workspaces_luks, while prd_workspaces_luks_web has an activity row
d["secrets"]["soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_ACCESS_KEY_ID"] = "'"$KID_SOL_W1"'"
d["secrets"]["soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY"] = "'"$SEC_SOL_W1"'"
p.write_text(json.dumps(d))
'
SUT_ARGS=(overwrite-doppler --config prd_workspaces_luks)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 0 "$RRC" "LH26: idempotent retry on already-equal secret exits 0"
assert_has "$OUT" "activity=unchanged" "LH26: prd_workspaces_luks does not falsely match prd_workspaces_luks_web activity row"

# LH27: partial failure (secret written, key-ID fails) emits written=WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY sentinel
reset_doppler
python3 -c '
import json, pathlib
p = pathlib.Path("'"$DOP_STORE"'/state.json")
d = json.loads(p.read_text())
d["fail_on"] = "prd_workspaces_luks:WORKSPACES_HEADER_R2_ACCESS_KEY_ID"
p.write_text(json.dumps(d))
'
SUT_ARGS=(overwrite-doppler --config prd_workspaces_luks)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 2 "$RRC" "LH27: partial write failure exits 2"
assert_has "$OUT$ERR" "written=WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY" "LH27: emits partial written= sentinel"

# LH28: --config prd_workspaces_luks_web touches only web config (single-config resume)
reset_doppler
SUT_ARGS=(overwrite-doppler --config prd_workspaces_luks_web)
run_sut \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB"
assert_eq 0 "$RRC" "LH28: --config prd_workspaces_luks_web exits 0"
assert_has "$OUT" "overwritten config=prd_workspaces_luks_web" "LH28: overwrites web config"
assert_lack "$OUT" "overwritten config=prd_workspaces_luks " "LH28: does not touch web1 config"

# ==================================================================================================
echo "--- LH29: Runbook ## P5 subcommand parity ---"
# ==================================================================================================

if grep -q '^## P5:' "$RUNBOOK"; then
  pass
else
  fail "LH29: ## P5: section missing from runbook"
fi
p5_cmds="$(awk '/^## P5:/{p=1} p && /^## (P[67]:|Related)/{p=0} p' "$RUNBOOK" \
  | grep -oE 'r2-luks-header-move\.sh [a-z-]+' | awk '{print $2}' | sort -u)"
missing_cmds=""
for cmd in $p5_cmds; do
  if ! grep -Eq "(^|[[:space:]|])${cmd}([[:space:]|)])" "$SUT"; then
    missing_cmds="${missing_cmds} ${cmd}"
  fi
done
assert_eq "" "$missing_cmds" "LH29: every P5 runbook subcommand exists in scripts/r2-luks-header-move.sh"
for cmd in key-prefixes inventory copy verify boundary-check probe-legacy probe-scope restore-proof overwrite-doppler delete-destination; do
  if printf '%s\n' "$p5_cmds" | grep -Fxq "$cmd" && grep -Eq "(^|[[:space:]|])${cmd}([[:space:]|)])" "$SUT"; then
    pass
  else
    fail "LH29: mode $cmd missing from ## P5: runbook or SUT"
  fi
done

# --- Anti-vacuity floor (AP-023: column-0 if, printf >&2, exit 1) --------------------------------
lh_ran=$((PASS + FAIL))
LH_FLOOR=88
if ((lh_ran < LH_FLOOR)); then
  printf 'FLOOR TRIPPED: only %s assertions ran, expected at least %s; this is NOT a pass\n' "$lh_ran" "$LH_FLOOR" >&2
  exit 1
fi

printf 'Results: %d passed, %d failed (total %d)\n' "$PASS" "$FAIL" "$lh_ran"
if ((FAIL > 0)); then
  exit 1
fi
exit 0
