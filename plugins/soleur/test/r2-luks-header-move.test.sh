#!/usr/bin/env bash
# plugins/soleur/test/r2-luks-header-move.test.sh — TDD suite for scripts/r2-luks-header-move.sh
# (#13199 P5: LUKS2 header escrow R2 move, 5-target C4 scope probe, non-root /dev/shm cryptsetup
# restore-proof, Doppler overwrite, and P4-28 rollback wrapper).
#
# AP-023 compliant: instrument self-test, call-site PASS/FAIL counters, column-0 anti-vacuity
# floor reporting via printf >&2 + exit 1 (never through fail()).
# Zero network calls, zero sudo, zero real credentials (all fixture keys start with f170f170f170).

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

SUT="$REPO_ROOT/scripts/r2-luks-header-move.sh"
RUNBOOK="$REPO_ROOT/knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"

CRYPTSETUP_BIN="/usr/sbin/cryptsetup"
if [[ ! -x "$CRYPTSETUP_BIN" && -x "/usr/bin/cryptsetup" ]]; then
  CRYPTSETUP_BIN="/usr/bin/cryptsetup"
fi
if [[ ! -x "$CRYPTSETUP_BIN" ]]; then
  printf 'FATAL: cryptsetup not found at /usr/sbin/cryptsetup or /usr/bin/cryptsetup\n' >&2
  exit 2
fi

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

SUITE_ROOT="$(mktemp -d "${TMPDIR:-/var/tmp}/r2lhm.XXXXXXXX")"
assert_fixture_dir "$SUITE_ROOT"
# Private per-run tmpfs dir under /dev/shm so LH18 residue check is atomic under parallel runs
SHM_TEST="$(mktemp -d "/dev/shm/r2lhm-suite.XXXXXXXX")"
trap 'rm -rf "${SUITE_ROOT:?}" "${SHM_TEST:?}"' EXIT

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
readonly KID_SOL_W1="f1701111aaaaaaaaaaaaf170f170f170"
readonly SEC_SOL_W1="f1701111bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"
readonly KID_LEG_W1="f1702222aaaaaaaaaaaaf170f170f170"
readonly SEC_LEG_W1="f1702222bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"
readonly KID_OLD_W1="f1703333aaaaaaaaaaaaf170f170f170"
readonly SEC_OLD_W1="f1703333bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"

readonly KID_SOL_WEB="f1704444aaaaaaaaaaaaf170f170f170"
readonly SEC_SOL_WEB="f1704444bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"
readonly KID_LEG_WEB="f1705555aaaaaaaaaaaaf170f170f170"
readonly SEC_LEG_WEB="f1705555bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"
readonly KID_OLD_WEB="f1706666aaaaaaaaaaaaf170f170f170"
readonly SEC_OLD_WEB="f1706666bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbf170f170f170"

# Non-fixture key ID (must refuse test seam with exit 78)
readonly NONFIX_KID="a1b2c3d4e5f61111aaaaaaaaaaaaaaaa"
readonly NONFIX_SEC="a1b2c3d4e5f61111bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

readonly BAD_ADMIN_KID="bb4a334aaaaaaaaaaaaaaaaaaaaaaaaa"
readonly BAD_ADMIN_SEC="bb4a334abbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

readonly UUID_W1_LIVE="11111111-2222-4333-8444-555555555555"
readonly UUID_W1_HIST="22222222-3333-4444-8555-666666666666"
readonly UUID_WEB_LIVE="33333333-4444-4555-8666-777777777777"
readonly UUID_WEB_UPPER="33333333-4444-4555-8666-777777777777"

# Synthetic passphrases also carry f170...f170f170f170 sentinel so resolve_tools validates every loaded secret
readonly FAKE_PASS_LIVE="f170SyntheticTestPassphraseLive01f170f170f170"
readonly FAKE_PASS_HIST="f170SyntheticTestPassphraseHist02f170f170f170"
readonly FAKE_PASS_WRONG="f170WrongPassphraseNeitherHeader0f170f170f170"

# --- Fake tool directory (curl + doppler backed by local state in $SUITE_ROOT) -------------------
TOOLDIR="$SUITE_ROOT/bin"
R2_STORE="$SUITE_ROOT/r2"
DOP_STORE="$SUITE_ROOT/doppler"
mkdir -p "$TOOLDIR" "$R2_STORE" "$DOP_STORE"
assert_fixture_dir "$TOOLDIR"
assert_fixture_dir "$R2_STORE"
assert_fixture_dir "$DOP_STORE"

cat > "$TOOLDIR/curl" <<'PYEOF'
#!/usr/bin/env python3
"""Fake S3 SigV4 curl for r2-luks-header-move.test.sh."""
import base64, email.utils, hashlib, json, os, pathlib, re, sys, time

store = pathlib.Path(os.environ["FAKE_R2_STORE"])
policy = json.loads((store / "policy.json").read_text())

args = sys.argv[1:]
method = "GET"
hdr_out = None
body_out = None
write_fmt = None
upload_file = None
cfg_path = None
headers_in = {}
url = None

i = 0
while i < len(args):
    a = args[i]
    if a == "-X":
        method = args[i + 1]; i += 2
    elif a == "-D":
        hdr_out = args[i + 1]; i += 2
    elif a == "-o":
        body_out = args[i + 1]; i += 2
    elif a == "-w":
        write_fmt = args[i + 1]; i += 2
    elif a == "-T":
        upload_file = args[i + 1]; i += 2
    elif a == "-K":
        cfg_path = args[i + 1]; i += 2
    elif a == "-H":
        k, _, v = args[i + 1].partition(":")
        headers_in[k.strip().lower()] = v.strip()
        i += 2
    elif a in ("--proto", "--proto-redir", "--noproxy", "--max-time", "--connect-timeout", "--aws-sigv4"):
        i += 2
    elif a in ("--disable", "--silent", "--show-error", "-s", "-S", "-f"):
        i += 1
    elif a.startswith("http"):
        url = a; i += 1
    else:
        i += 1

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

date_hdr = policy.get("date_override")
if date_hdr is None:
    date_hdr = email.utils.formatdate(time.time(), usegmt=True)

def emit(code, body=b"", extra_hdrs=None):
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

# Global forced status override (e.g., 503 transient failure test)
forced_status = policy.get("status_override")
if forced_status is not None:
    emit(int(forced_status), b"<Error><Code>ServiceUnavailable</Code></Error>")

# Authorization check against policy["allow"] (keyed by first 8 hex chars of kid)
kid_key = kid[:8]
allowed = policy.get("allow", {}).get(kid_key, [])
revoked = set(policy.get("revoked", []))
target_id = f"{side}:{bucket}"
if kid_key in revoked or target_id not in allowed:
    emit(403, b"<Error><Code>AccessDenied</Code></Error>")

# Read-only tokens cannot PUT or DELETE
ro_set = set(policy.get("readonly", []))
if method in ("PUT", "DELETE") and kid_key in ro_set:
    emit(403, b"<Error><Code>AccessDenied</Code></Error>")

# ListObjectsV2
if method == "GET" and not key_path and "list-type=2" in query:
    if policy.get("malformed_list_xml"):
        emit(200, policy["malformed_list_xml"].encode())
    keys = sorted(p.name for p in bdir.iterdir() if p.is_file())
    trunc = "true" if policy.get("force_truncated") else "false"
    items = "".join(
        f"<Contents><Key>{k}</Key><Size>{(bdir/k).stat().st_size}</Size></Contents>"
        for k in keys
    )
    xml = (
        f'<?xml version="1.0" encoding="UTF-8"?>'
        f'<ListBucketResult><Name>{bucket}</Name><KeyCount>{len(keys)}</KeyCount>'
        f'<IsTruncated>{trunc}</IsTruncated>{items}</ListBucketResult>'
    ).encode()
    emit(200, xml, {"Content-Type": "application/xml"})

def etag_for(side_name, data_bytes):
    if side_name == "legacy" and policy.get("legacy_multipart_etag"):
        return policy["legacy_multipart_etag"]
    return hashlib.md5(data_bytes).hexdigest()

# HEAD object
if method == "HEAD" and key_path:
    obj = bdir / key_path
    if not obj.is_file():
        emit(404, b"")
    data = obj.read_bytes()
    et = etag_for(side, data)
    emit(200, b"", {"ETag": f'"{et}"', "Content-Length": str(len(data))})

# GET object
if method == "GET" and key_path:
    obj = bdir / key_path
    if not obj.is_file():
        emit(404, b"<Error><Code>NoSuchKey</Code></Error>")
    data = obj.read_bytes()
    et = etag_for(side, data)
    emit(200, data, {"ETag": f'"{et}"'})

# PUT object
if method == "PUT" and key_path:
    if side == "legacy":
        emit(403, b"WRITE TO LEGACY FORBIDDEN")
    data = pathlib.Path(upload_file).read_bytes()
    md5_b64 = base64.b64encode(hashlib.md5(data).digest()).decode()
    if "content-md5" in headers_in and headers_in["content-md5"] != md5_b64:
        emit(400, b"<Error><Code>BadDigest</Code></Error>")
    sha = hashlib.sha256(data).hexdigest()
    if "x-amz-content-sha256" in headers_in and headers_in["x-amz-content-sha256"] != sha:
        emit(400, b"<Error><Code>XAmzContentSHA256Mismatch</Code></Error>")
    (bdir / key_path).write_bytes(data)
    md5_hex = hashlib.md5(data).hexdigest()
    emit(200, b"", {"ETag": f'"{md5_hex}"'})

# DELETE object
if method == "DELETE" and key_path:
    if side == "legacy":
        emit(403, b"DELETE ON LEGACY FORBIDDEN")
    obj = bdir / key_path
    if obj.is_file():
        obj.unlink()
    emit(204, b"")

emit(400, b"unsupported")
PYEOF
chmod +x "$TOOLDIR/curl"

cat > "$TOOLDIR/doppler" <<'PYEOF'
#!/usr/bin/env python3
"""Fake Doppler CLI for r2-luks-header-move.test.sh (strictly mirrors real CLI flags)."""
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
        st.setdefault("activity", []).insert(0, {
            "id": f"act_{seq}",
            "project": proj,
            "text": f"Modified secrets in {cfg} of {proj} project with 1 updated",
            "created_at": "2026-12-15T12:00:00Z",
        })
    st_path.write_text(json.dumps(st))
    sys.exit(0)

if len(args) >= 1 and args[0] == "activity":
    # Real `doppler activity` is workplace-wide and REJECTS -p / --project!
    if "-p" in args or "--project" in args:
        st_path.write_text(json.dumps(st))
        sys.stderr.write("Error: unknown shorthand flag: 'p' in -p\n")
        sys.exit(1)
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

reset_r2() {
  assert_fixture_dir "$R2_STORE"
  rm -rf "$R2_STORE/legacy" "$R2_STORE/soleur"
  mkdir -p "$R2_STORE/legacy/soleur-workspaces-luks-header" \
           "$R2_STORE/legacy/soleur-workspaces-luks-header-web" \
           "$R2_STORE/soleur/soleur-workspaces-luks-header" \
           "$R2_STORE/soleur/soleur-workspaces-luks-header-web" \
           "$R2_STORE/soleur/soleur-terraform-state" \
           "$R2_STORE/soleur/soleur-terraform-state-privileged" \
           "$R2_STORE/soleur/soleur-terraform-state-pr-readable"
  cat > "$R2_STORE/policy.json" <<'JSON'
{
  "allow": {
    "f1701111": ["soleur:soleur-workspaces-luks-header"],
    "f1702222": ["legacy:soleur-workspaces-luks-header"],
    "f1703333": ["legacy:soleur-workspaces-luks-header"],
    "f1704444": ["soleur:soleur-workspaces-luks-header-web"],
    "f1705555": ["legacy:soleur-workspaces-luks-header-web"],
    "f1706666": ["legacy:soleur-workspaces-luks-header-web"]
  },
  "readonly": ["f1702222", "f1705555"],
  "revoked": []
}
JSON
}

reset_doppler() {
  assert_fixture_dir "$DOP_STORE"
  cat > "$DOP_STORE/state.json" <<JSON
{
  "secrets": {
    "soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_ACCESS_KEY_ID": "$KID_OLD_W1",
    "soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY": "$SEC_OLD_W1",
    "soleur/prd_workspaces_luks_web/WORKSPACES_HEADER_R2_ACCESS_KEY_ID": "$KID_OLD_WEB",
    "soleur/prd_workspaces_luks_web/WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY": "$SEC_OLD_WEB"
  },
  "act_seq": 10,
  "activity": [
    {
      "id": "act_seed_web",
      "project": "soleur",
      "text": "Modified secrets in prd_workspaces_luks_web of soleur project with 1 updated",
      "created_at": "2026-12-14T10:00:00Z"
    },
    {
      "id": "act_seed_w1",
      "project": "soleur",
      "text": "Modified secrets in prd_workspaces_luks of soleur project with 1 updated",
      "created_at": "2026-12-14T09:00:00Z"
    }
  ],
  "calls": []
}
JSON
}

# Build real non-root synthetic LUKS2 header backups once in $SUITE_ROOT/headers
HDR_BUILD="$SUITE_ROOT/headers"
mkdir -p "$HDR_BUILD"
make_synth_luks_header() {
  local uuid="$1" pass_str="$2" out_img="$3"
  local tmp_dev="$HDR_BUILD/dev_${uuid}.img"
  truncate -s 32M "$tmp_dev"
  printf '%s' "$pass_str" | "$CRYPTSETUP_BIN" luksFormat --type luks2 --batch-mode --disable-locks \
    --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --cipher aes-xts-plain64 --key-size 512 \
    --uuid "$uuid" --key-file - "$tmp_dev" >/dev/null 2>&1
  "$CRYPTSETUP_BIN" luksHeaderBackup "$tmp_dev" --header-backup-file "$out_img" --disable-locks >/dev/null 2>&1
  rm -f "$tmp_dev"
}

make_synth_luks_header "$UUID_W1_LIVE"  "$FAKE_PASS_LIVE" "$HDR_BUILD/w1-live.img"
make_synth_luks_header "$UUID_W1_HIST"  "$FAKE_PASS_HIST" "$HDR_BUILD/w1-hist.img"
make_synth_luks_header "$UUID_WEB_LIVE" "$FAKE_PASS_LIVE" "$HDR_BUILD/web-live.img"

# Helper to invoke SUT under hardened env -u ... bash --noprofile --norc -p
SUT_ARGS=()
OUT="" ERR="" RRC=0
run_sut() {
  assert_fixture_dir "$SUITE_ROOT"
  local out_f="$SUITE_ROOT/sut.out" err_f="$SUITE_ROOT/sut.err"
  RRC=0
  /usr/bin/env -i \
    PATH="/usr/bin:/bin" \
    FAKE_R2_STORE="$R2_STORE" \
    FAKE_DOPPLER_STATE="$DOP_STORE/state.json" \
    R2_LUKS_MOVE_TOOLDIR="$TOOLDIR" \
    R2_LUKS_MOVE_SHM_DIR="$SHM_TEST" \
    "$@" \
    /usr/bin/bash --noprofile --norc -p "$SUT" "${SUT_ARGS[@]}" \
    >"$out_f" 2>"$err_f" || RRC=$?
  OUT="$(cat "$out_f")"
  ERR="$(cat "$err_f")"
}

# ==================================================================================================
echo "--- LH1-LH5: Hardening, test-seam, flag validation & token safety ---"
# ==================================================================================================

# LH1: BASH_XTRACEFD refused with exit 78
SUT_ARGS=(key-prefixes --bucket-class web1)
run_sut BASH_XTRACEFD=2 \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 78 "$RRC" "LH1: BASH_XTRACEFD refused with exit 78"

# LH2: bash -x refused with exit 78
rc_x=0
/usr/bin/env -i PATH="/usr/bin:/bin" /usr/bin/bash --noprofile --norc -p -x "$SUT" key-prefixes --bucket-class web1 >/dev/null 2>&1 || rc_x=$?
assert_eq 78 "$rc_x" "LH2: bash -x refused with exit 78"

# LH3: non-privileged (no -p) bash refused with exit 78
rc_nop=0
/usr/bin/env -i PATH="/usr/bin:/bin" /usr/bin/bash --noprofile --norc "$SUT" key-prefixes --bucket-class web1 >/dev/null 2>&1 || rc_nop=$?
assert_eq 78 "$rc_nop" "LH3: non-privileged bash (no -p) refused with exit 78"

# LH4: forbidden admin token bb4a334a refused in key-prefixes & probe-legacy
SUT_ARGS=(key-prefixes --bucket-class web1)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$BAD_ADMIN_KID" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$BAD_ADMIN_SEC"
assert_eq 2 "$RRC" "LH4a: bb4a334a refused in key-prefixes (exit 2)"
assert_has "$OUT$ERR" "forbidden-admin-token" "LH4a: names forbidden-admin-token"
assert_lack "$OUT$ERR" "$BAD_ADMIN_SEC" "LH4a: never echoes secret"

SUT_ARGS=(probe-legacy --bucket-class web1 --expect open)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$BAD_ADMIN_KID" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$BAD_ADMIN_SEC"
assert_eq 2 "$RRC" "LH4b: bb4a334a refused in probe-legacy (exit 2)"
assert_has "$OUT$ERR" "forbidden-admin-token" "LH4b: probe-legacy names forbidden-admin-token"

# LH4c: non-fixture key ID refuses R2_LUKS_MOVE_TOOLDIR test seam with exit 78
SUT_ARGS=(key-prefixes --bucket-class web1)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$NONFIX_KID" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$NONFIX_SEC"
assert_eq 78 "$RRC" "LH4c: non-fixture key ID refuses test seam (exit 78)"
assert_has "$OUT$ERR" "test-seam-refused" "LH4c: names test-seam-refused"

# LH5: global REDIRECT_ENV refusal in both overwrite-doppler AND S3 modes (including DOPPLER_NO_VERIFY_TLS & CURL_CA_BUNDLE)
SUT_ARGS=(overwrite-doppler --config prd_workspaces_luks)
run_sut DOPPLER_NO_VERIFY_TLS=1 \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 78 "$RRC" "LH5a: DOPPLER_NO_VERIFY_TLS refused globally (exit 78)"
assert_has "$OUT$ERR" "redirect-env" "LH5a: names redirect-env"

SUT_ARGS=(key-prefixes --bucket-class web1)
run_sut CURL_CA_BUNDLE=/tmp/fake.pem \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 78 "$RRC" "LH5b: CURL_CA_BUNDLE refused in S3 modes (exit 78)"
assert_has "$OUT$ERR" "redirect-env" "LH5b: names redirect-env"

# LH5c: per-mode only_flags rejects illegal flag combinations (overwrite-doppler --bucket-class, probe-legacy --expect open --poll)
SUT_ARGS=(overwrite-doppler --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 2 "$RRC" "LH5c: overwrite-doppler rejects illegal --bucket-class (exit 2)"

SUT_ARGS=(probe-legacy --bucket-class web1 --expect open --poll 10)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 2 "$RRC" "LH5d: probe-legacy --expect open rejects --poll (exit 2)"

# ==================================================================================================
echo "--- LH6-LH14: Inventory, copy, verify (incl. multipart ETag), tamper, boundary, delete ---"
# ==================================================================================================

reset_r2
cp "$HDR_BUILD/w1-live.img" "$R2_STORE/legacy/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img"
cp "$HDR_BUILD/w1-hist.img" "$R2_STORE/legacy/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"

# LH6: inventory on legacy prints opaque index + 8-hex uuid_prefix only, never full UUID
SUT_ARGS=(inventory --bucket-class web1 --side legacy --staged)
run_sut \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH6: inventory exits 0"
assert_has "$OUT" "count=2" "LH6: reports count=2"
assert_has "$OUT" "uuid_prefix=11111111" "LH6: emits 8-hex uuid_prefix"
assert_lack "$OUT$ERR" "$UUID_W1_LIVE" "LH6: never emits full UUID"
assert_lack "$OUT$ERR" "workspaces-luks-header-" "LH6: never emits full object key"

# LH7: unknown key outside strict allowlist fails closed
printf 'junk' > "$R2_STORE/legacy/soleur-workspaces-luks-header/other-file.txt"
SUT_ARGS=(inventory --bucket-class web1 --side legacy --staged)
run_sut \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 1 "$RRC" "LH7: unknown key fails closed (exit 1)"
assert_has "$OUT$ERR" "unknown-key" "LH7: names unknown-key"
rm -f "$R2_STORE/legacy/soleur-workspaces-luks-header/other-file.txt"

# LH8: IsTruncated=true fails closed
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d["force_truncated"] = True; p.write_text(json.dumps(d))
'
SUT_ARGS=(inventory --bucket-class web1 --side legacy --staged)
run_sut \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 1 "$RRC" "LH8a: truncated listing fails closed (exit 1)"
assert_has "$OUT$ERR" "truncated" "LH8a: names truncated"

# LH8b: malformed HTTP 200 XML fails closed even when allow_empty=yes (soleur inventory / copy precondition)
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text())
d.pop("force_truncated", None)
d["malformed_list_xml"] = "<Error><Code>InternalError</Code></Error>"
p.write_text(json.dumps(d))
'
SUT_ARGS=(inventory --bucket-class web1 --side soleur --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 2 "$RRC" "LH8b: malformed 200 XML fails closed under allow_empty=yes (exit 2)"
assert_has "$OUT$ERR" "malformed-listing" "LH8b: names malformed-listing"

python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d.pop("malformed_list_xml", None); p.write_text(json.dumps(d))
'

# LH9: copy succeeds on empty Soleur destination, verifies ETag == MD5, emits manifest
SUT_ARGS=(copy --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH9: copy exits 0"
assert_has "$OUT" "copied bucket_class=web1 count=2 manifest=" "LH9: emits manifest"
assert_lack "$OUT$ERR" "$SEC_SOL_W1" "LH9: never echoes Soleur secret"
assert_lack "$OUT$ERR" "$UUID_W1_LIVE" "LH9: never echoes full UUID"
MANIFEST_W1="$(printf '%s\n' "$OUT" | awk '/^copied bucket_class=web1 count=2/{for(i=1;i<=NF;i++) if($i~/^manifest=/){sub(/^manifest=/,"",$i); print $i}}')"

# LH10: verify passes against receipt manifest
SUT_ARGS=(verify --bucket-class web1 --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH10: verify exits 0"
assert_has "$OUT" "verified bucket_class=web1 count=2 manifest=$MANIFEST_W1" "LH10: manifest matches"

# LH10b: verify passes when legacy returns a multipart ETag (<32hex>-2 from aws s3 cp on 16 MiB header)
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text())
d["legacy_multipart_etag"] = "0123456789abcdef0123456789abcdef-2"
p.write_text(json.dumps(d))
'
SUT_ARGS=(verify --bucket-class web1 --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH10b: verify passes on multipart legacy ETag (<32hex>-2)"
assert_has "$OUT" "legacy_etag=0123456789abcdef0123456789abcdef-2" "LH10b: records multipart legacy_etag"
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d.pop("legacy_multipart_etag", None); p.write_text(json.dumps(d))
'

# LH11: copy refuses non-empty Soleur destination
SUT_ARGS=(copy --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 2 "$RRC" "LH11: copy refuses non-empty Soleur destination (exit 2)"
assert_has "$OUT$ERR" "destination-not-empty" "LH11: names destination-not-empty"

# LH12: 1-byte tamper on Soleur fails verify
python3 -c '
import pathlib
p = pathlib.Path("'"$R2_STORE"'/soleur/soleur-workspaces-luks-header/workspaces-luks-header-'"$UUID_W1_LIVE"'.img")
b = bytearray(p.read_bytes()); b[0] ^= 0xFF; p.write_bytes(bytes(b))
'
SUT_ARGS=(verify --bucket-class web1 --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 1 "$RRC" "LH12: 1-byte tamper fails verify (exit 1)"
assert_has "$OUT$ERR" "reason=differ" "LH12: names reason=differ"

# LH14a: two-pass delete-destination refuses tampered index 1/2 WITHOUT deleting the other object!
# Swap tamper to index 2 (UUID_W1_HIST) and restore index 1 (UUID_W1_LIVE) so index 1 matches while index 2 differs!
rm -f "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img"
cp "$R2_STORE/legacy/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img" \
   "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img"
python3 -c '
import pathlib
p = pathlib.Path("'"$R2_STORE"'/soleur/soleur-workspaces-luks-header/workspaces-luks-header-'"$UUID_W1_HIST"'.img")
b = bytearray(p.read_bytes()); b[0] ^= 0xFF; p.write_bytes(bytes(b))
'
SUT_ARGS=(delete-destination --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 2 "$RRC" "LH14a: two-pass delete-destination refuses when index 2 differs (exit 2)"
assert_has "$OUT$ERR" "destination-differs-from-legacy" "LH14a: names destination-differs-from-legacy"
idx1_survives="no"
[[ -f "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img" ]] && idx1_survives="yes"
assert_eq "yes" "$idx1_survives" "LH14a: index 1 was NOT deleted before index 2 failed verification"

# Restore clean Soleur copy for boundary-check & delete-destination tests
rm -f "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"
cp "$R2_STORE/legacy/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img" \
   "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"

# LH13a: boundary-check reports before-boundary when unchanged
SUT_ARGS=(boundary-check --bucket-class web1 --side soleur --staged --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 0 "$RRC" "LH13a: boundary-check exits 0 when unchanged"
assert_has "$OUT" "before-boundary bucket_class=web1 side=soleur" "LH13a: emits before-boundary"

# LH13b: boundary-check reports after-boundary when a key is added
cp "$HDR_BUILD/web-live.img" "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_WEB_LIVE}.img"
SUT_ARGS=(boundary-check --bucket-class web1 --side soleur --staged --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 1 "$RRC" "LH13b: boundary-check exits 1 on added object"
assert_has "$OUT" "after-boundary bucket_class=web1 side=soleur" "LH13b: emits after-boundary"

# LH14b: delete-destination refuses legacy-missing WITHOUT deleting earlier matching objects
SUT_ARGS=(delete-destination --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 2 "$RRC" "LH14b: delete-destination refuses legacy-missing (exit 2)"
assert_has "$OUT$ERR" "legacy-missing" "LH14b: names legacy-missing"
idx1_survives2="no"
[[ -f "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img" ]] && idx1_survives2="yes"
assert_eq "yes" "$idx1_survives2" "LH14b: earlier object survives legacy-missing refusal"
rm -f "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_WEB_LIVE}.img"

# LH14c: delete-destination --live-soleur succeeds (Branch B2/C rollback path) and leaves KeyCount=0
SUT_ARGS=(delete-destination --bucket-class web1 --live-soleur)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_SOL_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH14c: delete-destination --live-soleur exits 0"
assert_has "$OUT" "deleted bucket_class=web1 count=2" "LH14c: reports deleted count=2"
assert_has "$OUT" "listing-empty side=soleur" "LH14c: confirms KeyCount=0"

# LH14d: delete-destination on already-empty Soleur bucket is idempotent (exit 0)
SUT_ARGS=(delete-destination --bucket-class web1)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1"
assert_eq 0 "$RRC" "LH14d: delete-destination on empty bucket exits 0"
assert_has "$OUT" "listing-empty side=soleur" "LH14d: prints listing-empty"

# ==================================================================================================
echo "--- LH15-LH17: probe-legacy matrix + 5-target C4 probe-scope mutations ---"
# ==================================================================================================

reset_r2

# LH15a: probe-legacy --expect open (200 pass) & --expect refused (STILL-OPEN on 200)
SUT_ARGS=(probe-legacy --bucket-class web1 --expect open --expect-key-prefix "${KID_OLD_W1:0:8}")
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 0 "$RRC" "LH15a: probe-legacy --expect open passes on 200"
assert_has "$OUT" "open bucket_class=web1" "LH15a: prints open"

SUT_ARGS=(probe-legacy --bucket-class web1 --expect refused)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 1 "$RRC" "LH15b: probe-legacy --expect refused emits STILL-OPEN on 200 (exit 1)"
assert_has "$OUT" "STILL-OPEN" "LH15b: prints STILL-OPEN"

# LH15c: revoked legacy token -> open emits UNEXPECTED-REFUSED, refused exits 0; skewed Date -> reason=clock
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d["revoked"] = ["f1703333"]; p.write_text(json.dumps(d))
'
SUT_ARGS=(probe-legacy --bucket-class web1 --expect open)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 1 "$RRC" "LH15c: probe-legacy --expect open on revoked emits UNEXPECTED-REFUSED"
assert_has "$OUT" "UNEXPECTED-REFUSED" "LH15c: prints UNEXPECTED-REFUSED"

SUT_ARGS=(probe-legacy --bucket-class web1 --expect refused)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 0 "$RRC" "LH15d: probe-legacy --expect refused exits 0 on revoked 403"
assert_has "$OUT" "refused bucket_class=web1" "LH15d: prints refused"

python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d["date_override"] = "Mon, 01 Jan 2020 00:00:00 GMT"; p.write_text(json.dumps(d))
'
SUT_ARGS=(probe-legacy --bucket-class web1 --expect refused)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 2 "$RRC" "LH15e: skewed Date header fails closed with reason=clock (exit 2)"
assert_has "$OUT$ERR" "reason=clock" "LH15e: names reason=clock"

# LH15f: transient 503 fails closed with reason=probe-failed (NOT STILL-OPEN)
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d.pop("date_override", None); d["status_override"] = 503; p.write_text(json.dumps(d))
'
SUT_ARGS=(probe-legacy --bucket-class web1 --expect refused)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_OLD_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_OLD_W1"
assert_eq 2 "$RRC" "LH15f: transient 503 exits 2 probe-failed (not STILL-OPEN)"
assert_has "$OUT$ERR" "probe-failed" "LH15f: names probe-failed"

# LH16: properly scoped Soleur web1 pair passes all 5 negative targets (both --staged and live mode)
reset_r2
SUT_ARGS=(probe-scope --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 0 "$RRC" "LH16a: probe-scope --staged exits 0 when isolated"
assert_has "$OUT" "scope-ok bucket_class=web1" "LH16a: prints scope-ok"

SUT_ARGS=(probe-scope --bucket-class web1)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_SOL_W1" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 0 "$RRC" "LH16b: probe-scope live mode exits 0 when isolated"
assert_has "$OUT" "scope-ok bucket_class=web1" "LH16b: live mode prints scope-ok"

# LH16c: own-bucket positive control failure -> exit 2 reason=control
python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text()); d["allow"]["f1701111"] = []; p.write_text(json.dumps(d))
'
SUT_ARGS=(probe-scope --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 2 "$RRC" "LH16c: own-bucket 403 fails positive control (exit 2)"
assert_has "$OUT$ERR" "reason=control" "LH16c: names reason=control"

# LH17: ALL 5 negative scope targets individually mutated -> each MUST exit 1 UNEXPECTED-OPEN
for target_spec in \
  "legacy:soleur-workspaces-luks-header|legacy-own" \
  "soleur:soleur-workspaces-luks-header-web|soleur-sibling" \
  "soleur:soleur-terraform-state|soleur-tfstate" \
  "soleur:soleur-terraform-state-privileged|soleur-tfstate-priv" \
  "soleur:soleur-terraform-state-pr-readable|soleur-tfstate-pr-readable"; do
  t_bucket="${target_spec%%|*}"
  t_name="${target_spec#*|}"
  reset_r2
  python3 -c '
import json, pathlib
p = pathlib.Path("'"$R2_STORE"'/policy.json")
d = json.loads(p.read_text())
d["allow"]["f1701111"].append("'"$t_bucket"'")
p.write_text(json.dumps(d))
'
  SUT_ARGS=(probe-scope --bucket-class web1 --staged)
  run_sut \
    P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
    P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
  assert_eq 1 "$RRC" "LH17 ($t_name): over-scoped target fails probe-scope (exit 1)"
  assert_has "$OUT$ERR" "target=$t_name" "LH17 ($t_name): names target=$t_name"
done

# ==================================================================================================
echo "--- LH18-LH24: Real non-root /dev/shm cryptsetup restore-proof ---"
# ==================================================================================================

reset_r2
cp "$HDR_BUILD/w1-live.img" "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_LIVE}.img"
cp "$HDR_BUILD/w1-hist.img" "$R2_STORE/soleur/soleur-workspaces-luks-header/workspaces-luks-header-${UUID_W1_HIST}.img"
cp "$HDR_BUILD/web-live.img" "$R2_STORE/soleur/soleur-workspaces-luks-header-web/workspaces-luks-header-${UUID_WEB_UPPER}.img"

# LH18: N=2 (1 live match + 1 historical rc=2 mismatch) passes P5-6 bar, zero residue in private $SHM_TEST
SUT_ARGS=(restore-proof --bucket-class web1 --staged --receipt-manifest "$MANIFEST_W1")
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
leftover_shm="$(find "$SHM_TEST" -mindepth 1 2>/dev/null | wc -l)"
assert_eq 0 "$RRC" "LH18: N=2 restore-proof (1 match + 1 historical rc=2 + receipt-manifest) exits 0"
assert_has "$OUT" "restore_proof=ok bucket_class=web1 count=2 matched_count=1" "LH18: emits restore_proof=ok matched_count=1"
assert_has "$OUT" "header_restore=ok" "LH18: emits header_restore=ok"
assert_has "$OUT" "uuid_match=equal" "LH18: emits uuid_match=equal"
assert_has "$OUT" "passphrase_test=ok" "LH18: emits passphrase_test=ok"
assert_has "$OUT" "passphrase_test=mismatch" "LH18: records historical rc=2 as mismatch"
assert_has "$OUT" "neg_control=refused" "LH18: emits neg_control=refused"
assert_eq "0" "$leftover_shm" "LH18: zero leftover scratch dirs under private SHM_TEST"
assert_lack "$OUT$ERR" "$FAKE_PASS_LIVE" "LH18: never leaks passphrase"
assert_lack "$OUT$ERR" "$UUID_W1_LIVE" "LH18: never leaks full UUID"

# LH19: N=1 live env + Soleur WORKSPACES_HEADER_R2_ENDPOINT passes
SUT_ARGS=(restore-proof --bucket-class web)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_SOL_WEB" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_HEADER_R2_ENDPOINT="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
assert_eq 0 "$RRC" "LH19: N=1 live env restore-proof exits 0"
assert_has "$OUT" "restore_proof=ok bucket_class=web count=1 matched_count=1" "LH19: emits matched_count=1"

# LH20a: live env with legacy WORKSPACES_HEADER_R2_ENDPOINT fails closed
SUT_ARGS=(restore-proof --bucket-class web)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_SOL_WEB" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_HEADER_R2_ENDPOINT="https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
assert_eq 2 "$RRC" "LH20a: live restore-proof refuses legacy endpoint (exit 2)"
assert_has "$OUT$ERR" "endpoint-mismatch" "LH20a: names endpoint-mismatch"

# LH20b: live env with UNSET WORKSPACES_HEADER_R2_ENDPOINT fails closed (never vacuous!)
SUT_ARGS=(restore-proof --bucket-class web)
run_sut \
  WORKSPACES_HEADER_R2_ACCESS_KEY_ID="$KID_SOL_WEB" \
  WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_LIVE"
assert_eq 2 "$RRC" "LH20b: live restore-proof refuses unset WORKSPACES_HEADER_R2_ENDPOINT (exit 2)"
assert_has "$OUT$ERR" "endpoint-mismatch" "LH20b: names endpoint-mismatch"

# LH21: N=2 with matched_count=0 fails closed
SUT_ARGS=(restore-proof --bucket-class web1 --staged)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_WRONG"
assert_eq 1 "$RRC" "LH21: N=2 with matched_count=0 fails closed (exit 1)"
assert_has "$OUT$ERR" "zero-passphrase-matches" "LH21: names zero-passphrase-matches"

# LH22: N=1 mismatch fails closed with zero-passphrase-matches
SUT_ARGS=(restore-proof --bucket-class web --staged)
run_sut \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB" \
  WORKSPACES_LUKS_KEY="$FAKE_PASS_HIST"
assert_eq 1 "$RRC" "LH22: N=1 mismatch fails closed (exit 1)"
assert_has "$OUT$ERR" "zero-passphrase-matches" "LH22: names zero-passphrase-matches"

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
echo "--- LH25-LH28: overwrite-doppler secret-first, --source legacy, baseline ID, #14209 regex ---"
# ==================================================================================================

# LH25: happy path writes secret FIRST then key ID SECOND into both configs, verifies activity without -p
reset_doppler
SUT_ARGS=(overwrite-doppler)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1" \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB"
assert_eq 0 "$RRC" "LH25: overwrite-doppler exits 0"
assert_has "$OUT" "overwritten config=prd_workspaces_luks source=soleur key_prefix=${KID_SOL_W1:0:8} activity_at=" "LH25: web1 overwritten with new activity_at"
assert_has "$OUT" "overwritten config=prd_workspaces_luks_web source=soleur key_prefix=${KID_SOL_WEB:0:8} activity_at=" "LH25: web overwritten with new activity_at"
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

# LH26: idempotent retry on already-equal secret emits activity=unchanged EVEN WITH historical activity rows present!
reset_doppler
python3 -c '
import json, pathlib
p = pathlib.Path("'"$DOP_STORE"'/state.json")
d = json.loads(p.read_text())
d["secrets"]["soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_ACCESS_KEY_ID"] = "'"$KID_SOL_W1"'"
d["secrets"]["soleur/prd_workspaces_luks/WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY"] = "'"$SEC_SOL_W1"'"
p.write_text(json.dumps(d))
'
SUT_ARGS=(overwrite-doppler --config prd_workspaces_luks)
run_sut \
  P5_WEB1_SOLEUR_ACCESS_KEY_ID="$KID_SOL_W1" \
  P5_WEB1_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_W1"
assert_eq 0 "$RRC" "LH26: idempotent retry on already-equal secret exits 0"
assert_has "$OUT" "activity=unchanged" "LH26: pre-write baseline ID yields activity=unchanged despite historical rows"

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

# LH28a: --config prd_workspaces_luks_web touches only web config (single-config resume)
reset_doppler
SUT_ARGS=(overwrite-doppler --config prd_workspaces_luks_web)
run_sut \
  P5_WEB_SOLEUR_ACCESS_KEY_ID="$KID_SOL_WEB" \
  P5_WEB_SOLEUR_SECRET_ACCESS_KEY="$SEC_SOL_WEB"
assert_eq 0 "$RRC" "LH28a: --config prd_workspaces_luks_web exits 0"
assert_has "$OUT" "overwritten config=prd_workspaces_luks_web" "LH28a: overwrites web config"
assert_lack "$OUT" "overwritten config=prd_workspaces_luks " "LH28a: does not touch web1 config"

# LH28b: --source legacy (Branch B/C rollback overwrite using P5_*_LEGACY_READ_* staged pairs)
reset_doppler
SUT_ARGS=(overwrite-doppler --source legacy)
run_sut \
  P5_WEB1_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_W1" \
  P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_W1" \
  P5_WEB_LEGACY_READ_ACCESS_KEY_ID="$KID_LEG_WEB" \
  P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY="$SEC_LEG_WEB"
assert_eq 0 "$RRC" "LH28b: overwrite-doppler --source legacy exits 0"
assert_has "$OUT" "overwritten config=prd_workspaces_luks source=legacy key_prefix=${KID_LEG_W1:0:8}" "LH28b: writes legacy web1 pair"
assert_has "$OUT" "overwritten config=prd_workspaces_luks_web source=legacy key_prefix=${KID_LEG_WEB:0:8}" "LH28b: writes legacy web pair"

# ==================================================================================================
echo "--- LH29: Runbook ## P5 subcommand parity (scoped to # --- Dispatch case block) ---"
# ==================================================================================================

if grep -q '^## P5:' "$RUNBOOK"; then
  pass
else
  fail "LH29: ## P5: section missing from runbook"
fi
dispatch_block="$(awk '/^# --- Dispatch/{p=1} p{print} p && /^esac$/{exit}' "$SUT")"
p5_cmds="$(awk '/^## P5:/{p=1} p && /^## (P[67]:|Related)/{p=0} p' "$RUNBOOK" \
  | grep -oE 'r2-luks-header-move\.sh [a-z-]+' | awk '{print $2}' | sort -u || true)"
missing_cmds=""
for cmd in $p5_cmds; do
  if ! grep -Eq "^[[:space:]]+${cmd}\)" <<<"$dispatch_block"; then
    missing_cmds="${missing_cmds} ${cmd}"
  fi
done
assert_eq "" "$missing_cmds" "LH29: every P5 runbook subcommand exists in scripts/r2-luks-header-move.sh dispatch table"
for cmd in key-prefixes inventory copy verify boundary-check probe-legacy probe-scope restore-proof overwrite-doppler delete-destination; do
  if grep -Fxq "$cmd" <<<"$p5_cmds" && grep -Eq "^[[:space:]]+${cmd}\)" <<<"$dispatch_block"; then
    pass
  else
    fail "LH29: mode $cmd missing from ## P5: runbook or dispatch table"
  fi
done

# --- Anti-vacuity floor (AP-023: column-0 if, printf >&2, exit 1) --------------------------------
# shellcheck disable=SC2031
lh_ran=$((PASS + FAIL))
LH_FLOOR=133
if ((lh_ran < LH_FLOOR)); then
  printf 'FLOOR TRIPPED: only %s assertions ran, expected at least %s; this is NOT a pass\n' "$lh_ran" "$LH_FLOOR" >&2
  exit 1
fi

# shellcheck disable=SC2031
printf 'Results: %d passed, %d failed (total %d)\n' "$PASS" "$FAIL" "$lh_ran"
# shellcheck disable=SC2031
if ((FAIL > 0)); then
  exit 1
fi
exit 0
