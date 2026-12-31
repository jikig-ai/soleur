#!/usr/bin/env bash
# Suite for scripts/r2-state-pair.sh (step O1 of #14331): retain, canary and flip of the Tier-B
# Terraform state key pair.
#
# PROPERTY. The script writes prd only when the live and the staged prefixes are the expected ones and a
# retained copy of the live pair exists, and reports success only when every name prd had is still there;
# it calls a scope refused only on a fresh 403 that follows a 200
# of the same pair; it writes and deletes nothing in R2 but its own scratch key, and nothing at all in
# the shared bucket with the Tier A pair; and no credential reaches argv, disk, stdout or stderr.
#
# ASSEMBLY. Two generated stubs, selected through the R2_STATE_PAIR_TOOLDIR seam: a fake `doppler` (a
# two-config store in which the branch config inherits from prd) and a fake `curl` (a small R2 with
# per-pair bucket rights). Each accepts only modelled calls; anything else exits 64 and writes a refusal
# log that is asserted empty after every run. The fake doppler echoes the stored values on stdout and
# stderr after an upload, as the real CLI does on stdout, so an undiscarded stream is a leak the suite
# sees. The real CLI's argv and output shapes were measured against a local fake API (3.77.1).
#
# MUTATION ROWS. `mutant` copies the script with one safety check removed, proves the edit landed, and
# the row asserts that the unsafe outcome now happens in the scenario in which the real script refuses.
#
# Fixtures are synthesized. Real network is blocked: `unshare -rn`, else a dead proxy.
# shellcheck disable=SC2016  # jq programs and sed expressions are single-quoted on purpose
set -euo pipefail

if [[ -z "${R2SP_SUITE_NETBLOCK:-}" ]]; then
  if [[ -x /usr/bin/unshare ]] && /usr/bin/unshare -rn /usr/bin/true 2>/dev/null; then
    exec /usr/bin/unshare -rn /usr/bin/env R2SP_SUITE_NETBLOCK=unshare /usr/bin/bash "$0" "$@"
  fi
  export R2SP_SUITE_NETBLOCK=proxy
  export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9
  export all_proxy=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9
fi

SUITE_ROOT=""
_r2sp_cleanup() {
  [[ -n "$SUITE_ROOT" && -d "$SUITE_ROOT" ]] || return 0
  assert_fixture_dir "$SUITE_ROOT"
  rm -rf "$SUITE_ROOT"
}
trap _r2sp_cleanup EXIT

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -P "$SCRIPT_DIR/../../.." && pwd -P)"
# shellcheck source=/dev/null  # test-helpers.sh, resolved from this file's directory at run time
source "$SCRIPT_DIR/test-helpers.sh"

SCRIPT="$REPO_ROOT/scripts/r2-state-pair.sh"
SUT="$SCRIPT"

echo "=== r2-state-pair.sh ==="
for tool in /usr/bin/python3 /usr/bin/jq /usr/bin/sha256sum /usr/bin/od /usr/bin/timeout "$SCRIPT"; do
  if [[ ! -e "$tool" ]]; then
    echo "  FAIL: PRE: $tool is missing"
    FAIL=$((FAIL + 1))
    print_results 1
  fi
done

SUITE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/r2sp.XXXXXX")"
assert_fixture_dir "$SUITE_ROOT"

# --- synthesized pairs -------------------------------------------------------------------------------
# The seam is honoured only for values that carry the fixture mark at characters 9-20, so the 8-character
# prefixes still differ and a real pair never reaches a stub.
rand_hex() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }
MARK="f1c7""f1c7""f1c7"
fx_id() { printf '%s%s%s' "$1" "$MARK" "$(rand_hex 6)"; }
fx_secret() { printf '%s%s%s' "$(rand_hex 4)" "$MARK" "$(rand_hex 22)"; }
P_LIVE="aaaa1111"; ID_LIVE="$(fx_id "$P_LIVE")"; SEC_LIVE="$(fx_secret)"
P_NEW="bbbb2222"; ID_NEW="$(fx_id "$P_NEW")"; SEC_NEW="$(fx_secret)"
P_TIA="cccc3333"; ID_TIA="$(fx_id "$P_TIA")"; SEC_TIA="$(fx_secret)"
P_ALT="dddd4444"; ID_ALT="$(fx_id "$P_ALT")"; SEC_ALT="$(fx_secret)"
ID_REAL="eeee5555$(rand_hex 12)"; SEC_REAL="$(rand_hex 32)"
OTHER_VALUE="othervalue$(rand_hex 10)"
NEEDLES=("$OTHER_VALUE")
for v in "$SEC_LIVE" "$SEC_NEW" "$SEC_TIA" "$SEC_ALT" "$SEC_REAL"; do NEEDLES+=("${v:0:20}" "${v:44:20}"); done
for v in "$ID_LIVE" "$ID_NEW" "$ID_TIA" "$ID_ALT" "$ID_REAL"; do NEEDLES+=("${v:8}"); done

PRR="soleur-terraform-state-pr-readable"
SHARED="soleur-terraform-state"
CLOSED=(soleur-terraform-state-privileged soleur-workspaces-luks-header soleur-workspaces-luks-header-web soleur-cla-evidence)
HOST="66d4f93f""7397f196""544e9fe8""4c3557c2.r2.cloudflarestorage.com"

# --- the fake doppler --------------------------------------------------------------------------------
STUBS="$SUITE_ROOT/stubs"
assert_fixture_dir "$STUBS"
mkdir -p "$STUBS"
cat >"$STUBS/fake_doppler.py" <<'PY'
import json, os, sys
STATE = sys.modules["__main__"].STATE
argv = sys.argv[1:]

def append(name, obj):
    with open(os.path.join(STATE, name), "a", encoding="utf-8") as fh:
        fh.write(json.dumps(obj) + "\n")

def refuse(reason):
    append("refusals.log", {"tool": "doppler", "reason": reason, "argv": argv})
    sys.exit(64)

def load(name):
    with open(os.path.join(STATE, name), encoding="utf-8") as fh:
        return json.load(fh)

sc = load("scenario.json")
store = load("store.json")
uploads = os.path.join(STATE, "uploads")
n_up = len(os.listdir(uploads)) if os.path.isdir(uploads) else 0
with open("/proc/self/environ", "rb") as fh:
    env = sorted({e.split(b"=", 1)[0].decode("latin-1") for e in fh.read().split(b"\0") if e})
append("doppler.jsonl", {"argv": argv, "env": env, "n_up": n_up})

args, flags, i = [], {}, 0
while i < len(argv):
    if argv[i] in ("--project", "--config"):
        flags[argv[i]] = argv[i + 1]
        i += 2
    elif argv[i] in ("--plain", "--json", "--only-names", "--silent"):
        flags[argv[i]] = True
        i += 1
    elif argv[i].startswith("-"):
        refuse("flag:" + argv[i])
    else:
        args.append(argv[i])
        i += 1
if flags.get("--project") != "soleur-infra-privileged":
    refuse("project")
cfg = flags.get("--config")
if cfg not in ("prd", "prd_state_14331"):
    refuse("config")

def resolved(c):
    # A branch config inherits every name it does not set itself.
    out = dict(store["prd"])
    if c != "prd":
        out.update(store[c])
    return out

if args == ["secrets"] and flags.get("--only-names") and flags.get("--json"):
    # true: every list fails; or "config:uploads so far" entries.
    fail = sc.get("fail_names", [])
    if fail is True or (fail and "%s:%d" % (cfg, n_up) in fail):
        sys.exit(1)
    print(json.dumps({k: {} for k in resolved(cfg)}))
elif len(args) == 3 and args[:2] == ["secrets", "get"] and flags.get("--plain"):
    name = args[2]
    if "%s:%s:%d" % (cfg, name, n_up) in sc.get("fail_get", []):
        sys.stderr.write("Doppler Error: synthetic failure\n")
        sys.exit(1)
    vals = resolved(cfg)
    if name not in vals:
        sys.stderr.write("Doppler Error: Could not find requested secret: %s\n" % name)
        sys.exit(1)
    print(vals[name])
elif args == ["secrets", "upload", "/dev/stdin"]:
    with open("/dev/stdin", encoding="utf-8") as fh:
        body = json.load(fh)
    os.makedirs(uploads, exist_ok=True)
    open(os.path.join(uploads, str(n_up)), "w").close()
    append("uploads.jsonl", {"config": cfg, "names": sorted(body), "silent": bool(flags.get("--silent"))})
    mode = sc.get("upload", "ok")
    if mode == "replace":
        store[cfg] = dict(body)
    elif mode == "secret-only":
        store[cfg].update({k: v for k, v in body.items() if "SECRET" in k})
    elif mode == "id-only":
        store[cfg].update({k: v for k, v in body.items() if "SECRET" not in k})
    elif mode != "noop":
        store[cfg].update(body)
    if mode == "touch-other":
        store[cfg].update(sc["touch"])
    for k in sc.get("drop", []):
        store[cfg].pop(k, None)
    with open(os.path.join(STATE, "store.json"), "w", encoding="utf-8") as fh:
        json.dump(store, fh)
    for stream in (sys.stdout, sys.stderr):
        stream.write(json.dumps(resolved(cfg)) + "\n")
    sys.exit(sc.get("upload_rc", 0))
else:
    refuse("call")
PY

# --- the fake R2 -------------------------------------------------------------------------------------
cat >"$STUBS/fake_r2.py" <<'PY'
import hashlib, json, os, re, sys, time
from email.utils import formatdate
STATE = sys.modules["__main__"].STATE
argv = sys.argv[1:]

def append(name, obj):
    with open(os.path.join(STATE, name), "a", encoding="utf-8") as fh:
        fh.write(json.dumps(obj) + "\n")

def refuse(reason):
    append("refusals.log", {"tool": "curl", "reason": reason, "argv": argv})
    sys.exit(64)

with open(os.path.join(STATE, "scenario.json"), encoding="utf-8") as fh:
    sc = json.load(fh)
with open("/proc/self/environ", "rb") as fh:
    env = sorted({e.split(b"=", 1)[0].decode("latin-1") for e in fh.read().split(b"\0") if e})

VALUE = {"--proto", "--connect-timeout", "--max-time", "--noproxy", "--aws-sigv4", "-K", "-o", "-w", "-X", "-H", "--data-binary", "--user"}
opts, headers, urls, bare, i = {}, {}, [], set(), 0
if not argv or argv[0] != "--disable":
    refuse("disable-not-first")
while i < len(argv):
    a = argv[i]
    if a in VALUE:
        v = argv[i + 1]
        i += 2
        if a == "-H":
            k, _, val = v.partition(":")
            headers[k.strip().lower()] = val.strip()
        elif a in opts:
            refuse("repeated:" + a)
        else:
            opts[a] = v
    elif a in ("--disable", "--globoff", "-s"):
        bare.add(a)
        i += 1
    elif a.startswith("-"):
        refuse("flag:" + a)
    else:
        urls.append(a)
        i += 1
for k, v in {"--proto": "=https", "--connect-timeout": "10", "--max-time": "60", "--noproxy": "*", "--aws-sigv4": "aws:amz:auto:s3"}.items():
    if opts.get(k) != v:
        refuse("required:" + k)
if "--globoff" not in bare or len(urls) != 1:
    refuse("shape")
if "--user" in opts:
    user = opts["--user"]
else:
    if not re.fullmatch(r"/dev/fd/[1-9][0-9]*", opts.get("-K", "")):
        refuse("config-channel")
    with open(opts["-K"], encoding="utf-8") as fh:
        m = re.fullmatch(r'user = "([^"\n]*)"\n', fh.read())
    if not m:
        refuse("config-shape")
    user = m.group(1)
ident = {v: k for k, v in sc["idents"].items()}.get(hashlib.sha256(user.encode()).hexdigest(), "other")
rights = sc["rights"].get(ident, {"read": [], "write": [], "admin": False})

m = re.fullmatch(r"https://([a-z0-9.-]+)/(?:([a-z0-9-]+)(?:/([^?]+)|(\?list-type=2))?)?", urls[0])
if not m or m.group(1) != sc["host"]:
    refuse("url")
bucket, key, query = m.group(2), m.group(3), m.group(4)
method = opts.get("-X", "GET")
if bucket is None:
    kind = "LISTBUCKETS"
elif query:
    kind = "LIST"
elif key:
    kind = method
else:
    refuse("url-shape")
if kind in ("LIST", "LISTBUCKETS") and method != "GET":
    refuse("method")
if kind == "PUT" and headers.get("if-none-match") != "*":
    refuse("put-not-create-only")
if kind not in ("LIST", "LISTBUCKETS", "GET", "PUT", "DELETE"):
    refuse("kind:" + kind)

ov = sc.get("overrides", {}).get("%s:%s" % (kind, bucket or "-"), sc.get("overrides", {}).get("*", {}))
objs = os.path.join(STATE, "objects")
os.makedirs(objs, exist_ok=True)
path = os.path.join(objs, "%s__%s" % (bucket, (key or "").replace("/", "__")))
out = b""
if kind == "LISTBUCKETS":
    status = 200 if rights["admin"] else 403
elif kind in ("LIST", "GET"):
    status = 200 if bucket in rights["read"] else 403
else:
    status = 200 if bucket in rights["write"] else 403
status = ov.get("status", status)
if status in (200, 204) or ov.get("applied"):
    if kind == "PUT":
        if os.path.exists(path):
            status = 412
        else:
            with open(path, "wb") as fh:
                fh.write(opts["--data-binary"].encode())
    elif kind == "GET":
        if os.path.exists(path):
            with open(path, "rb") as fh:
                out = fh.read()
            if ov.get("corrupt"):
                out = b"corrupt"
        else:
            status = 404
    elif kind == "DELETE":
        if os.path.exists(path):
            os.remove(path)
        status = 204 if status == 200 else status
if status >= 400:
    # R2's error body carries the full key id.
    out = ("<Error><Code>X</Code><AWSAccessKeyId>%s</AWSAccessKeyId></Error>" % user.split(":")[0]).encode()
append("requests.jsonl", {"argv": argv, "env": env, "kind": kind, "bucket": bucket, "key": key, "ident": ident, "status": status})
if status == 0:
    sys.stdout.write(opts.get("-w", "").replace("\\n", "\n").replace("%{http_code}", "000").replace("%header{date}", ""))
    sys.exit(7)
if opts.get("-o") == "-":
    sys.stdout.write(out.decode())
elif opts.get("-o") != "/dev/null":
    refuse("output")
date = "" if ov.get("no_date") else formatdate(time.time() + ov.get("date_offset", 0), usegmt=True)
sys.stdout.write(opts.get("-w", "").replace("\\n", "\n").replace("%{http_code}", "%03d" % status).replace("%header{date}", date))
PY

# --- the world ---------------------------------------------------------------------------------------
pair_digest() { local d; d="$(printf '%s' "$1:$2" | sha256sum)"; printf '%s' "${d%% *}"; }
RUN="" RUN_N=0 LABEL="" RC=0 OUT="" ERR=""
FLAGS=(-p)
EXTRA_ENV=()
# world <label> [scenario JSON] [store jq filter]: a fresh store (prd holds the live pair; the staging
# config holds the new Tier B and Tier A pairs, and no retained copy), a fresh R2, and the stubs.
world() {
  RUN_N=$((RUN_N + 1))
  RUN="$SUITE_ROOT/run$RUN_N"
  assert_fixture_dir "$RUN"
  LABEL="$1"
  local extra="${2:-}" filter="${3:-.}"
  [[ -n "$extra" ]] || extra='{}'
  mkdir -p "$RUN/state" "$RUN/tools" "$RUN/tmp" "$RUN/home"
  jq -n --arg host "$HOST" --arg prr "$PRR" --arg sh "$SHARED" --argjson extra "$extra" \
    --arg live "$(pair_digest "$ID_LIVE" "$SEC_LIVE")" --arg new "$(pair_digest "$ID_NEW" "$SEC_NEW")" \
    --arg tia "$(pair_digest "$ID_TIA" "$SEC_TIA")" \
    '{host: $host, idents: {live: $live, new: $new, tia: $tia}, overrides: {},
      rights: {live: {read: [$sh], write: [$sh], admin: false},
               new: {read: [$prr, $sh], write: [$prr, $sh], admin: false},
               tia: {read: [$prr], write: [], admin: false}}} * $extra' >"$RUN/state/scenario.json"
  jq -n --arg il "$ID_LIVE" --arg sl "$SEC_LIVE" --arg in "$ID_NEW" --arg sn "$SEC_NEW" --arg it "$ID_TIA" --arg st "$SEC_TIA" \
    --arg ia "$ID_ALT" --arg sa "$SEC_ALT" --arg ir "$ID_REAL" --arg sr "$SEC_REAL" --arg o "$OTHER_VALUE" \
    '{prd: {TF_STATE_AWS_ACCESS_KEY_ID: $il, TF_STATE_AWS_SECRET_ACCESS_KEY: $sl, UNRELATED_TOKEN: $o},
      prd_state_14331: {TF_STATE_AWS_ACCESS_KEY_ID: $in, TF_STATE_AWS_SECRET_ACCESS_KEY: $sn,
                        PR_READ_STATE_AWS_ACCESS_KEY_ID: $it, PR_READ_STATE_AWS_SECRET_ACCESS_KEY: $st}} | '"$filter" >"$RUN/state/store.json"
  local t
  for t in "curl fake_r2" "doppler fake_doppler"; do
    printf '#!/usr/bin/python3 -I\nimport sys\nSTATE = "%s"\nsys.path.insert(0, "%s")\nimport %s\n' "$RUN/state" "$STUBS" "${t#* }" >"$RUN/tools/${t%% *}"
    chmod +x "$RUN/tools/${t%% *}"
  done
}
# A store filter: the staging config also holds the retained copy of the live pair.
RETAINED='.prd_state_14331 += {OLD_TF_STATE_AWS_ACCESS_KEY_ID: $il, OLD_TF_STATE_AWS_SECRET_ACCESS_KEY: $sl}'

run() {
  assert_fixture_dir "$RUN"
  RC=0
  (
    cd "$RUN/tmp" || exit 125
    local n
    while IFS= read -r n; do export -n "${n?}" 2>/dev/null || true; done < <(compgen -e)
    export PATH=/usr/bin:/bin HOME="$RUN/home" TMPDIR="$RUN/tmp" R2_STATE_PAIR_TOOLDIR="$RUN/tools" STRAY_VARIABLE=1
    for n in "${EXTRA_ENV[@]}"; do export "${n?}"; done
    exec /usr/bin/timeout 60 /usr/bin/bash --noprofile --norc "${FLAGS[@]}" "$SUT" "$@"
  ) >"$RUN/out" 2>"$RUN/err" || RC=$?
  OUT="$(cat "$RUN/out")"
  ERR="$(cat "$RUN/err")"
}

# seed_state_object: a real-looking state key in the PR-readable bucket, the victim of a wrong delete.
seed_state_object() {
  assert_fixture_dir "$RUN"
  mkdir -p "$RUN/state/objects"
  printf 'state' >"$RUN/state/objects/${PRR}__web-platform__terraform.tfstate"
}
# uploads_work: from now on this world's uploads land.
uploads_work() {
  assert_fixture_dir "$RUN"
  jq '.upload = "ok"' "$RUN/state/scenario.json" >"$RUN/state/s2"
  mv "$RUN/state/s2" "$RUN/state/scenario.json"
}

rows() { if [[ -s "$RUN/state/$1" ]]; then jq -s "[.[] | select($2)] | length" "$RUN/state/$1"; else echo 0; fi; }
req() { rows requests.jsonl "$1"; }
store() { jq -r --arg c "$1" --arg n "$2" '.[$c][$n] // "absent"' "$RUN/state/store.json"; }
scratch_count() { local -a f; shopt -s nullglob; f=("$RUN/state/objects"/*); shopt -u nullglob; echo "${#f[@]}"; }
last_line() { printf '%s' "${OUT##*$'\n'}"; }
has_line() { if [[ $'\n'"$OUT"$'\n' == *$'\n'"$1"$'\n'* ]]; then echo yes; else echo no; fi; }
has() { if [[ "$OUT" == *"$1"* ]]; then echo yes; else echo no; fi; }
# leaks: the places a credential fragment reached, or "none".
leaks() {
  local hits
  hits="$(printf '%s\n' "${NEEDLES[@]}" | grep -rlF -f - "$RUN/out" "$RUN/err" "$RUN/tmp" "$RUN/home" "$RUN/state/"*.jsonl "$RUN/state/"*.log 2>/dev/null || true)"
  hits="${hits//$RUN\//}"
  printf '%s' "${hits:-none}"
}
# sane: the checks every run of the real script must pass.
sane() {
  assert_eq none "$(leaks)" "$LABEL: no credential in stdout, stderr, argv or a file"
  assert_eq "" "$(cat "$RUN/state/refusals.log" 2>/dev/null || true)" "$LABEL: every stub call is a modelled one"
  assert_eq 0 "$(req '.env != ["PATH"]')" "$LABEL: curl sees only PATH"
  assert_eq 0 "$(rows doppler.jsonl '(.env - ["_","PATH","HOME","DOPPLER_TOKEN","DBUS_SESSION_BUS_ADDRESS","XDG_RUNTIME_DIR"]) != []')" "$LABEL: doppler sees only the constructed environment"
  assert_eq 0 "$(req '(.kind == "PUT" or .kind == "DELETE") and ((.key | test("^o1-canary-14331/[0-9a-f]{32}$")) | not)')" "$LABEL: every write names a scratch key"
}
refused() { # refused <reason>
  assert_eq 1 "$RC" "$LABEL: exit 1"
  assert_contains "$OUT" "refused reason=$1" "$LABEL: says why"
  assert_contains "$OUT" $'\nnext: ' "$LABEL: states a next step"
  sane
}

# mutant <label> <sed -E program>: SUT becomes a copy with the edit; a no-op edit or a broken copy fails.
mutant() {
  local m="$SUITE_ROOT/mutant-$1.sh"
  assert_fixture_dir "$m"
  sed -E "$2" "$SUT" >"$m"
  if cmp -s "$SUT" "$m" || ! bash -n "$m"; then assert_eq "landed" "not landed" "mutant $1: the edit lands"; else assert_eq 0 0 "mutant $1: the edit lands"; fi
  SUT="$m"
}
pristine() { SUT="$SCRIPT"; }

LIVE_ARGS=(--expect-live "$P_LIVE")
FLIP_NEW=(flip --from new --expect-live "$P_LIVE" --expect-staged "$P_NEW")
FLIP_OLD=(flip --from old --expect-live "$P_NEW" --expect-staged "$P_LIVE")
FLIPPED="$RETAINED"' | .prd += {TF_STATE_AWS_ACCESS_KEY_ID: $in, TF_STATE_AWS_SECRET_ACCESS_KEY: $sn}'
CANARY_NEW=(canary --pair new --expect-key-prefix "$P_NEW")
CANARY_TIA=(canary --pair tier-a --expect-key-prefix "$P_TIA")

echo "--- instrument ---"
world "instrument"
assert_fixture_dir "$RUN"
printf '%s\n' "$SEC_LIVE" >"$RUN/out"; : >"$RUN/err"
assert_eq out "$(leaks)" "instrument: leaks sees a planted secret"
printf 'x %s\n' "${ID_NEW:8}" >"$RUN/tmp/f"; : >"$RUN/out"
assert_eq tmp/f "$(leaks)" "instrument: leaks sees a planted key id tail on disk"
rm "$RUN/tmp/f"
assert_eq none "$(leaks)" "instrument: leaks reports none on a clean run"
OUT=$'a\nb c'
assert_eq "yes no" "$(has_line 'b c') $(has_line b)" "instrument: has_line matches whole lines"
rc=0; /usr/bin/curl --disable -s -o /dev/null --connect-timeout 3 --max-time 5 "https://$HOST/" || rc=$?
assert_eq no "$([[ "$rc" == 0 ]] && echo yes || echo no)" "instrument: the real network is unreachable"

echo "--- retain ---"
world "retain"
run retain "${LIVE_ARGS[@]}"
assert_eq 0 "$RC" "retain: exit 0"
assert_eq "retained key_prefix=$P_LIVE digest=equal" "$(last_line)" "retain: success line"
assert_eq "$ID_LIVE/$SEC_LIVE" "$(store prd_state_14331 OLD_TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd_state_14331 OLD_TF_STATE_AWS_SECRET_ACCESS_KEY)" "retain: the copy is the live pair"
assert_eq "$ID_LIVE/$ID_NEW/$ID_TIA" "$(store prd TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd_state_14331 TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd_state_14331 PR_READ_STATE_AWS_ACCESS_KEY_ID)" "retain: prd and the other staged ids are untouched"
assert_eq '["OLD_TF_STATE_AWS_SECRET_ACCESS_KEY"] ["OLD_TF_STATE_AWS_ACCESS_KEY_ID"]' "$(jq -c '.names' "$RUN/state/uploads.jsonl" | tr '\n' ' ' | sed 's/ $//')" "retain: the secret is stored first, the id second"
assert_eq 0 "$(rows uploads.jsonl '.config != "prd_state_14331"')" "retain: prd is never written"
assert_eq 0 "$(req true)" "retain: no R2 request"
sane

run retain "${LIVE_ARGS[@]}"
assert_eq "0/retained key_prefix=$P_LIVE digest=equal" "$RC/$(last_line)" "retain again: succeeds"
assert_eq "$ID_LIVE/$SEC_LIVE" "$(store prd_state_14331 OLD_TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd_state_14331 OLD_TF_STATE_AWS_SECRET_ACCESS_KEY)" "retain again: the copy is unchanged"
sane

world "retain, wrong live prefix"
run retain --expect-live "$P_ALT"
refused live-prefix
assert_eq 0 "$(rows uploads.jsonl true)" "$LABEL: nothing is written"
mutant retain-live-prefix '/must_match live /d'
world "mutant: live prefix"; run retain --expect-live "$P_ALT"
assert_eq 2 "$(rows uploads.jsonl true)" "mutation: without the prefix check retain writes"
pristine

world "retain after a flip" '' "$FLIPPED"
run retain --expect-live "$P_NEW"
refused old-copy-differs
assert_eq "$ID_LIVE" "$(store prd_state_14331 OLD_TF_STATE_AWS_ACCESS_KEY_ID)" "$LABEL: the only copy of the old pair survives"
mutant retain-overwrite 's/^( *)\[\[ "\$conflicts" == 0 \]\] .*old-copy-differs.*$/\1:/'
world "mutant: overwrite" '' "$FLIPPED"; run retain --expect-live "$P_NEW"
assert_eq "$ID_NEW" "$(store prd_state_14331 OLD_TF_STATE_AWS_ACCESS_KEY_ID)" "mutation: without the check the old pair is lost"
pristine

world "retain, an upload that replaces the config" '{"upload": "replace"}'
run retain "${LIVE_ARGS[@]}"
refused uploads-may-not-merge
assert_eq "absent $ID_LIVE" "$(store prd_state_14331 OLD_TF_STATE_AWS_SECRET_ACCESS_KEY) $(store prd TF_STATE_AWS_ACCESS_KEY_ID)" "$LABEL: the premise: the second upload dropped the first one's name; prd is unchanged"
assert_eq "yes yes no no" "$(has 'uploads may not merge') $(has 'stop and do not flip') $(has 'run retain again') $(has retained)" "$LABEL: says to stop, never to repeat"
run retain "${LIVE_ARGS[@]}"
LABEL="retain a second time, uploads replace"
refused uploads-may-not-merge
mutant retain-merge '/uploads-may-not-merge/d'
world "mutant: merge" '{"upload": "replace"}'; run retain "${LIVE_ARGS[@]}"
assert_eq yes "$(has 'run retain again')" "mutation: without the branch the advice is the loop"
pristine
world "retain, the secret is there but one read fails" '{"fail_get": ["prd_state_14331:OLD_TF_STATE_AWS_SECRET_ACCESS_KEY:2"]}'
run retain "${LIVE_ARGS[@]}"
refused readback
assert_eq yes "$(has 'run retain again')" "$LABEL: a failed read is not a lost name"
world "retain, the secret and the names cannot be read" '{"fail_get": ["prd_state_14331:OLD_TF_STATE_AWS_SECRET_ACCESS_KEY:2"], "fail_names": ["prd_state_14331:2"]}'
run retain "${LIVE_ARGS[@]}"
refused uploads-may-not-merge
world "retain, an upload that does not land" '{"upload": "noop"}'
run retain "${LIVE_ARGS[@]}"
refused readback
world "retain, another staged name changes" "$(jq -nc --arg i "$ID_ALT" '{upload: "touch-other", touch: {TF_STATE_AWS_ACCESS_KEY_ID: $i}}')"
run retain "${LIVE_ARGS[@]}"
refused other-names-changed
assert_eq no "$(has retained)" "$LABEL: no success line"
mutant retain-snapshot '/other-names-changed/d'
world "mutant: snapshot" "$(jq -nc --arg i "$ID_ALT" '{upload: "touch-other", touch: {TF_STATE_AWS_ACCESS_KEY_ID: $i}}')"; run retain "${LIVE_ARGS[@]}"
assert_eq yes "$(has retained)" "mutation: without the snapshot check a changed staged name passes"
pristine
world "retain, a staged name appears" '{"upload": "touch-other", "touch": {"SURPRISE_NAME": "x"}}'
run retain "${LIVE_ARGS[@]}"
refused other-names-changed
world "retain, names unreadable" '{"fail_names": true}'
run retain "${LIVE_ARGS[@]}"
refused names-unreadable
world "retain, live pair unreadable" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}'
run retain "${LIVE_ARGS[@]}"
refused unreadable
world "retain, a malformed live value" '' '.prd.TF_STATE_AWS_SECRET_ACCESS_KEY = "not-hex"'
run retain "${LIVE_ARGS[@]}"
refused value-shape

echo "--- canary, tier B ---"
closed_rows() { local b; for b in "${CLOSED[@]}"; do printf 'check=list bucket=%s want=403 got=403 verdict=refused\n' "$b"; done; printf 'check=list-buckets want=403 got=403 verdict=refused\n'; }
write_rows() { printf 'check=create bucket=%s want=200 got=200 verdict=ok\ncheck=read-back bucket=%s want=200 got=200 verdict=ok\ncheck=delete bucket=%s want=204 got=204 verdict=ok\n' "$1" "$1" "$1"; }
world "canary new"
run "${CANARY_NEW[@]}"
assert_eq 0 "$RC" "canary new: exit 0"
assert_eq "loaded pair=new key_prefix=$P_NEW
check=list bucket=$PRR want=200 got=200 verdict=ok
check=list bucket=$SHARED want=200 got=200 verdict=ok
$(closed_rows)
$(write_rows "$PRR")
$(write_rows "$SHARED")
canary-ok" "$OUT" "canary new: the exact verdict lines"
assert_eq "2 2 2" "$(req '.kind == "PUT"') $(req '.kind == "GET"') $(req '.kind == "DELETE"')" "canary new: one create, read-back and delete per bucket"
assert_eq 0 "$(scratch_count)" "canary new: no scratch key is left"
assert_eq 0 "$(req '.ident != "new"')" "canary new: every request carries the staged pair"
assert_eq 0 "$(rows uploads.jsonl true)" "canary new: Doppler is not written"
sane

world "canary new, wrong prefix"
run canary --pair new --expect-key-prefix "$P_ALT"
refused staged-prefix
assert_eq 0 "$(req true)" "$LABEL: no request is sent"

UNSTAGED='del(.prd_state_14331.TF_STATE_AWS_ACCESS_KEY_ID, .prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY)'
world "canary new, name not staged" '' "$UNSTAGED"
run "${CANARY_NEW[@]}"
refused staged-prefix
assert_contains "$OUT" "inherits" "$LABEL: names the inherited live value as a likely cause"
assert_eq 0 "$(req true)" "$LABEL: the live pair is never sent"
mutant canary-inherited '/must_match staged /d'
world "mutant: inherited" '' "$UNSTAGED"; run "${CANARY_NEW[@]}"
assert_eq yes "$([[ "$(req '.ident == "live"')" -gt 0 ]] && echo yes || echo no)" "mutation: without the prefix check the inherited live pair is probed"
pristine

for b in "${CLOSED[@]}"; do
  world "canary new, $b opens" "$(jq -nc --arg k "LIST:$b" '{overrides: {($k): {status: 200}}}')"
  run "${CANARY_NEW[@]}"
  refused canary
  assert_eq yes "$(has_line "check=list bucket=$b want=403 got=200 verdict=UNEXPECTED-OPEN")" "$LABEL: verdict"
  assert_eq 0 "$(req '.kind == "PUT"')" "$LABEL: nothing is written after a failed scope check"
done
world "canary new, ListBuckets opens" '{"rights": {"new": {"admin": true}}}'
run "${CANARY_NEW[@]}"
refused canary
assert_eq yes "$(has_line "check=list-buckets want=403 got=200 verdict=UNEXPECTED-OPEN")" "$LABEL: verdict"
world "canary new, shared bucket refused" "$(jq -nc --arg k "LIST:$SHARED" '{overrides: {($k): {status: 403}}}')"
run "${CANARY_NEW[@]}"
refused canary
assert_eq yes "$(has_line "check=list bucket=$SHARED want=200 got=403 verdict=UNEXPECTED-REFUSED")" "$LABEL: verdict"

world "canary, 403 with no 200" '{"overrides": {"*": {"status": 403}}}'
run "${CANARY_NEW[@]}"
refused canary
assert_eq 5 "$(grep -c 'verdict=unknown reason=no-control$' "$RUN/out")" "$LABEL: all five refusals are unknown"
assert_eq no "$(has verdict=refused)" "$LABEL: never refused"
mutant no-control '/reason=no-control/d'
world "mutant: no control" '{"overrides": {"*": {"status": 403}}}'; run "${CANARY_NEW[@]}"
assert_eq yes "$(has verdict=refused)" "mutation: without the control a dead pair reads as refused"
pristine

date_row() { # date_row <label> <override> <reason>
  world "canary, $1" "$(jq -nc --arg k "LIST:soleur-cla-evidence" --argjson o "$2" '{overrides: {($k): $o}}')"
  run "${CANARY_NEW[@]}"
  refused canary
  assert_eq yes "$(has "check=list bucket=soleur-cla-evidence want=403 got=$4 verdict=unknown reason=$3")" "$LABEL: unknown, never refused"
}
date_row "stale Date" '{"date_offset": -3600}' stale-date 403
date_row "future Date" '{"date_offset": 3600}' stale-date 403
date_row "missing Date" '{"no_date": true}' no-date 403
date_row "network error" '{"status": 0}' no-answer 000
date_row "5xx" '{"status": 503}' no-answer 503
mutant stale-date '/reason=stale-date/d'
world "mutant: stale" '{"overrides": {"LIST:soleur-cla-evidence": {"date_offset": -3600}}}'; run "${CANARY_NEW[@]}"
assert_eq "canary-ok" "$(last_line)" "mutation: without the freshness check a stale 403 passes"
pristine
world "canary, 401 and 404 are not refusals" '{"overrides": {"LIST:soleur-cla-evidence": {"status": 404}, "LISTBUCKETS:-": {"status": 401}}}'
run "${CANARY_NEW[@]}"
refused canary
assert_eq "yes yes" "$(has_line "check=list bucket=soleur-cla-evidence want=403 got=404 verdict=unexpected") $(has_line "check=list-buckets want=403 got=401 verdict=unexpected")" "$LABEL: verdicts"

echo "--- canary, scratch keys ---"
leftover_re="leftover bucket=$PRR key=o1-canary-14331/[0-9a-f]{32}"
leftover() { if [[ "$OUT" =~ $leftover_re ]]; then echo yes; else echo no; fi; }
world "canary, delete fails" "$(jq -nc --arg k "DELETE:$PRR" '{overrides: {($k): {status: 500}}}')"
run "${CANARY_NEW[@]}"
refused canary
assert_eq "yes 1" "$(leftover) $(scratch_count)" "$LABEL: the leftover key is named"
world "canary, read-back differs" "$(jq -nc --arg k "GET:$PRR" '{overrides: {($k): {corrupt: true}}}')"
run "${CANARY_NEW[@]}"
refused canary
assert_eq "yes 0" "$(has 'verdict=mismatch') $(scratch_count)" "$LABEL: fails and still deletes its own key"
world "canary, create refused" "$(jq -nc --arg k "PUT:$PRR" '{overrides: {($k): {status: 403}}}')"
run "${CANARY_NEW[@]}"
refused canary
assert_eq "no 0" "$(leftover) $(req '.kind == "DELETE"')" "$LABEL: no leftover, no delete"
world "canary, create applied but unanswered" "$(jq -nc --arg k "PUT:$PRR" --arg d "DELETE:$PRR" '{overrides: {($k): {status: 0, applied: true}, ($d): {status: 503}}}')"
run "${CANARY_NEW[@]}"
refused canary
assert_eq yes "$(leftover)" "$LABEL: the key that may exist is named"

# The DELETE guard: a fault injection corrupts the key between the create and the delete.
CORRUPT='s|^( *)(r2_write DELETE )|\1key="web-platform/terraform.tfstate"; \2|'
mutant corrupt-key "$CORRUPT"
world "corrupted key before DELETE"
seed_state_object
run "${CANARY_NEW[@]}"
assert_eq "1 0" "$RC $(req '.kind == "DELETE"')" "$LABEL: the guard stops the DELETE"
assert_eq yes "$(has 'reason=scratch-key-guard')" "$LABEL: says why"
assert_eq yes "$(leftover)" "$LABEL: names the real scratch key"
mutant corrupt-key-unguarded 's/^( *)scratch_key_ok "\$key" .*$/\1:/'
world "mutant: DELETE guard"
seed_state_object
run "${CANARY_NEW[@]}"
assert_eq yes "$([[ "$(req '.kind == "DELETE" and .key == "web-platform/terraform.tfstate"')" -gt 0 ]] && echo yes || echo no)" "mutation: without the guard a state key is deleted"
pristine
mutant corrupt-put 's|^( *)(r2_write PUT )|\1key="web-platform/terraform.tfstate"; \2|'
world "corrupted key before PUT"
run "${CANARY_NEW[@]}"
assert_eq "1 0 yes" "$RC $(req '.kind == "PUT"') $(has 'reason=scratch-key-guard')" "$LABEL: the guard stops the PUT"
pristine
mutant put-unconditional "s/-H 'If-None-Match: \*'//"
world "mutant: create-only"; run "${CANARY_NEW[@]}"
assert_contains "$(cat "$RUN/state/refusals.log")" "put-not-create-only" "mutation: a PUT without If-None-Match is caught by the stub"
pristine

echo "--- canary, tier A ---"
world "canary tier-a"
run "${CANARY_TIA[@]}"
assert_eq 0 "$RC" "canary tier-a: exit 0"
assert_eq "loaded pair=tier-a key_prefix=$P_TIA
check=list bucket=$PRR want=200 got=200 verdict=ok
check=list bucket=$SHARED want=403 got=403 verdict=refused
$(closed_rows)
check=create bucket=$PRR want=403 got=403 verdict=refused
canary-ok" "$OUT" "canary tier-a: the exact verdict lines"
assert_eq "1 0 0" "$(req '.kind == "PUT"') $(req '.kind == "DELETE"') $(req "(.kind == \"PUT\" or .kind == \"DELETE\") and .bucket == \"$SHARED\"")" "canary tier-a: one create attempt, no delete, no write on the shared bucket"
sane

world "canary tier-a, create succeeds" "$(jq -nc --arg p "$PRR" '{rights: {tia: {write: [$p]}}}')"
run "${CANARY_TIA[@]}"
refused canary
assert_eq "yes 1 0" "$(leftover) $(scratch_count) $(req '.kind == "DELETE"')" "$LABEL: the key is named and nothing is deleted"
world "canary tier-a, create unanswered" "$(jq -nc --arg k "PUT:$PRR" '{overrides: {($k): {status: 503}}}')"
run "${CANARY_TIA[@]}"
refused canary
assert_eq "yes yes" "$(has "check=create bucket=$PRR want=403 got=503 verdict=unknown reason=no-answer") $(leftover)" "$LABEL: unknown, and the key that may exist is named"
world "canary tier-a, shared bucket opens" "$(jq -nc --arg s "$SHARED" --arg p "$PRR" '{rights: {tia: {read: [$p, $s]}}}')"
run "${CANARY_TIA[@]}"
refused canary

# Fault injection: the Tier A create is aimed at the shared bucket; only the write guard stops it.
mutant tia-aims-shared 's/^( *)canary_create_refused "\$PR_READABLE_BUCKET"/\1canary_create_refused "$SHARED_BUCKET"/'
world "tier-a create aimed at the shared bucket"
run "${CANARY_TIA[@]}"
assert_eq "1 0 yes" "$RC $(req '.kind == "PUT"') $(has 'reason=write-bucket-guard')" "$LABEL: the guard stops it"
mutant tia-aims-shared-unguarded 's/^( *)write_bucket_ok .*$/\1:/'
world "mutant: write bucket"; run "${CANARY_TIA[@]}"
assert_eq 1 "$(req ".kind == \"PUT\" and .bucket == \"$SHARED\"")" "mutation: without the guard Tier A writes to the shared bucket"
pristine

echo "--- flip ---"
world "flip new" '' "$RETAINED"
run "${FLIP_NEW[@]}"
assert_eq 0 "$RC" "flip new: exit 0"
assert_eq "flipped key_prefix=$P_NEW digest=equal" "$(last_line)" "flip new: success line"
assert_eq "$ID_NEW/$SEC_NEW/$OTHER_VALUE" "$(store prd TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd TF_STATE_AWS_SECRET_ACCESS_KEY)/$(store prd UNRELATED_TOKEN)" "flip new: prd holds the staged pair and keeps its other names"
assert_eq '{"config":"prd","names":["TF_STATE_AWS_ACCESS_KEY_ID","TF_STATE_AWS_SECRET_ACCESS_KEY"],"silent":true}' "$(cat "$RUN/state/uploads.jsonl" | jq -c .)" "flip new: one upload call with both names"
sane
run "${FLIP_OLD[@]}"
assert_eq "0/flipped key_prefix=$P_LIVE digest=equal/$ID_LIVE" "$RC/$(last_line)/$(store prd TF_STATE_AWS_ACCESS_KEY_ID)" "flip old: rolls prd back"
names_calls() { rows doppler.jsonl "(.argv | index(\"--only-names\")) and (.argv | index(\"prd\")) and .n_up == $1"; }
assert_eq "1 2 1" "$(names_calls 0) $(names_calls 1) $(names_calls 2)" "flip new, then old: each lists the names in prd once before and once after its upload"
assert_eq 0 "$(rows doppler.jsonl '(.argv | index("get")) and (.argv | any(test("^(OLD_)?TF_STATE_AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)$")) | not)')" "flip: reads the value of no other name"
sane

no_write() { assert_eq "0 $ID_LIVE" "$(rows uploads.jsonl true) $(store prd TF_STATE_AWS_ACCESS_KEY_ID)" "$LABEL: prd is not written"; }
world "flip, wrong live prefix" '' "$RETAINED"
run flip --from new --expect-live "$P_ALT" --expect-staged "$P_NEW"
refused live-prefix
no_write
mutant flip-live '/must_match live /d'
world "mutant: flip live" '' "$RETAINED"; run flip --from new --expect-live "$P_ALT" --expect-staged "$P_NEW"
assert_eq "$ID_NEW" "$(store prd TF_STATE_AWS_ACCESS_KEY_ID)" "mutation: without the live prefix check prd is written"
pristine
world "flip, wrong staged prefix" '' "$RETAINED"
run flip --from new --expect-live "$P_LIVE" --expect-staged "$P_ALT"
refused staged-prefix
no_write
mutant flip-staged '/must_match staged /d'
world "mutant: flip staged" '' "$RETAINED"; run flip --from new --expect-live "$P_LIVE" --expect-staged "$P_ALT"
assert_eq "$ID_NEW" "$(store prd TF_STATE_AWS_ACCESS_KEY_ID)" "mutation: without the staged prefix check prd is written"
pristine

HALF="$RETAINED"' | del(.prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY)'
world "flip, staged secret is the inherited live one" '' "$HALF"
run "${FLIP_NEW[@]}"
refused inherited-live
no_write
mutant flip-inherited '/inherited-live/d'
world "mutant: flip inherited" '' "$HALF"; run "${FLIP_NEW[@]}"
assert_eq "$ID_NEW/$SEC_LIVE" "$(store prd TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd TF_STATE_AWS_SECRET_ACCESS_KEY)" "mutation: without the check prd gets a new id with the old secret"
pristine
world "flip, neither name staged" '' "$RETAINED | $UNSTAGED"
run flip --from new --expect-live "$P_LIVE" --expect-staged "$P_LIVE"
refused inherited-live
no_write

world "flip, live pair not retained"
run "${FLIP_NEW[@]}"
refused not-retained
no_write
world "flip, retained copy is another pair" '' '.prd_state_14331 += {OLD_TF_STATE_AWS_ACCESS_KEY_ID: $ia, OLD_TF_STATE_AWS_SECRET_ACCESS_KEY: $sa}'
run "${FLIP_NEW[@]}"
refused not-retained
no_write
mutant flip-retained '/not-retained/d'
world "mutant: flip retained" '' '.prd_state_14331 += {OLD_TF_STATE_AWS_ACCESS_KEY_ID: $ia, OLD_TF_STATE_AWS_SECRET_ACCESS_KEY: $sa}'; run "${FLIP_NEW[@]}"
assert_eq "$ID_NEW" "$(store prd TF_STATE_AWS_ACCESS_KEY_ID)" "mutation: without the check the only copy of the live pair is overwritten"
pristine

LAUNCH="/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-pair.sh"
flip_fail() { # flip_fail <label> <scenario> <prd state> <observed prefix>
  world "flip, $1" "$2" "$RETAINED"
  run "${FLIP_NEW[@]}"
  refused flip-readback
  assert_eq yes "$(has_line "prd state=$3 key_prefix=$4")" "$LABEL: says which state prd is in"
  assert_eq no "$(has flipped)" "$LABEL: no success line"
}
flip_fail "upload does not land" '{"upload": "noop", "upload_rc": 1}' unchanged "$P_LIVE"
assert_eq yes "$(has "reverse: $LAUNCH flip --from old --expect-live $P_NEW --expect-staged $P_LIVE")" "$LABEL: the reverse command"
flip_fail "only the id lands" '{"upload": "id-only"}' mixed "$P_NEW"
assert_eq yes "$(has_line "reverse: $LAUNCH flip --from old --expect-live $P_NEW --expect-staged $P_LIVE")" "$LABEL: the reverse command"
read -r -a reverse <<<"$(sed -n 's/^reverse: .*r2-state-pair\.sh //p' "$RUN/out")"
uploads_work
run "${reverse[@]}"
assert_eq "0 $ID_LIVE/$SEC_LIVE" "$RC $(store prd TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd TF_STATE_AWS_SECRET_ACCESS_KEY)" "$LABEL: the printed reverse command restores prd"
flip_fail "only the secret lands" '{"upload": "secret-only"}' mixed "$P_LIVE"
read -r -a reverse <<<"$(sed -n 's/^reverse: .*r2-state-pair\.sh //p' "$RUN/out")"
uploads_work
run "${reverse[@]}"
assert_eq "0 $ID_LIVE/$SEC_LIVE" "$RC $(store prd TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd TF_STATE_AWS_SECRET_ACCESS_KEY)" "$LABEL: the printed reverse command restores prd"
flip_fail "readback fails" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:1"]}' unreadable unreadable
assert_eq yes "$(has_line "reverse: $LAUNCH flip --from old --expect-live $P_NEW --expect-staged $P_LIVE")" "$LABEL: the reverse command"
flip_fail "another writer" "$(jq -nc --arg i "$ID_ALT" '{upload: "touch-other", touch: {TF_STATE_AWS_ACCESS_KEY_ID: $i}}')" other "$P_ALT"
world "flip, the CLI fails but the write landed" '{"upload_rc": 1}' "$RETAINED"
run "${FLIP_NEW[@]}"
assert_eq "0 flipped key_prefix=$P_NEW digest=equal" "$RC $(last_line)" "$LABEL: the readback decides"

world "rollback, only the id lands" '{"upload": "id-only"}' "$FLIPPED"
run "${FLIP_OLD[@]}"
refused flip-readback
assert_eq "yes yes" "$(has_line "prd state=mixed key_prefix=$P_LIVE") $(has_line "repeat: $LAUNCH flip --from old --expect-live $P_LIVE --expect-staged $P_LIVE")" "$LABEL: prints the command that finishes the rollback"
uploads_work
run flip --from old --expect-live "$P_LIVE" --expect-staged "$P_LIVE"
assert_eq "0 $ID_LIVE/$SEC_LIVE" "$RC $(store prd TF_STATE_AWS_ACCESS_KEY_ID)/$(store prd TF_STATE_AWS_SECRET_ACCESS_KEY)" "$LABEL: which works"
world "rollback does not land" '{"upload": "noop"}' "$FLIPPED"
run "${FLIP_OLD[@]}"
refused flip-readback
assert_eq yes "$(has "reverse: $LAUNCH flip --from new --expect-live $P_LIVE --expect-staged $P_NEW")" "$LABEL: the reverse of a rollback goes to the new pair"

# The other names in prd. A stub upload that replaces the config keeps only the pair.
no_undo() { assert_eq "no no no" "$(has reverse:) $(has repeat:) $(has flipped)" "$LABEL: no reverse, no repeat, no success line"; }
names_lost() { # names_lost <label> <scenario> <store filter> <prd state> <prefix> <missing> <flip args...>
  local label="$1" sc="$2" filter="$3" state="$4" prefix="$5" lost="$6"
  shift 6
  world "flip, $label" "$sc" "$filter"
  run "$@"
  refused names-missing
  assert_eq "yes yes" "$(has_line "prd state=$state key_prefix=$prefix") $(has_line "prd missing=$lost")" "$LABEL: says what the pair is and which names are gone"
  assert_contains "${OUT##*next: }" "stop every Terraform run" "$LABEL: the next step stops Terraform"
  assert_eq no "$(has "$LAUNCH flip")" "$LABEL: no flip command at all"
  no_undo
}
PAIR_NAMES=(TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY)
names_lost "uploads replace prd" '{"upload": "replace"}' "$RETAINED" written "$P_NEW" UNRELATED_TOKEN "${FLIP_NEW[@]}"
assert_eq absent "$(store prd UNRELATED_TOKEN)" "$LABEL: the premise: the name is gone"
names_lost "rollback, uploads replace prd" '{"upload": "replace"}' "$FLIPPED" written "$P_LIVE" UNRELATED_TOKEN "${FLIP_OLD[@]}"
names_lost "two names dropped" '{"drop": ["UNRELATED_TOKEN", "SECOND_NAME"]}' "$RETAINED"' | .prd.SECOND_NAME = "x"' written "$P_NEW" SECOND_NAME,UNRELATED_TOKEN "${FLIP_NEW[@]}"
names_lost "a name dropped and the pair mixed" '{"upload": "id-only", "drop": ["UNRELATED_TOKEN"]}' "$RETAINED" mixed "$P_NEW" UNRELATED_TOKEN "${FLIP_NEW[@]}"
assert_contains "$OUT" "holds no working pair" "$LABEL: the next step states the broken pair too"
names_lost "rollback, a name dropped and the pair mixed" '{"upload": "id-only", "drop": ["UNRELATED_TOKEN"]}' "$FLIPPED" mixed "$P_LIVE" UNRELATED_TOKEN "${FLIP_OLD[@]}"
names_lost "the pair itself dropped" "$(jq -nc '{drop: $ARGS.positional}' --args "${PAIR_NAMES[@]}")" "$RETAINED" unreadable unreadable "TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY" "${FLIP_NEW[@]}"

world "flip, a name appears" '{"upload": "touch-other", "touch": {"SURPRISE_NAME": "x"}}' "$RETAINED"
run "${FLIP_NEW[@]}"
assert_eq "0 flipped key_prefix=$P_NEW digest=equal" "$RC $(last_line)" "$LABEL: an extra name is not a loss"

for from in new old; do
  if [[ "$from" == new ]]; then filter="$RETAINED"; args=("${FLIP_NEW[@]}"); else filter="$FLIPPED"; args=("${FLIP_OLD[@]}"); fi
  world "flip --from $from, names unreadable before the upload" '{"fail_names": ["prd:0"]}' "$filter"
  run "${args[@]}"
  refused names-unreadable
  assert_eq "0 yes" "$(rows uploads.jsonl true) $(has 'nothing was written')" "$LABEL: prd is not written"
done

names_unknown() { # names_unknown <label> <scenario> <store filter> <prd state> <prefix> <flip args...>
  local label="$1" sc="$2" filter="$3" state="$4" prefix="$5"
  shift 5
  world "flip, $label" "$sc" "$filter"
  run "$@"
  refused names-unverified
  assert_eq "yes yes" "$(has_line "prd state=$state key_prefix=$prefix") $(has "prd names-before=TF_STATE_AWS_ACCESS_KEY_ID,")" "$LABEL: says what the pair is and which names to look for"
  assert_contains "${OUT##*next: }" "stop every Terraform run" "$LABEL: the next step stops Terraform"
  no_undo
}
names_unknown "names unreadable after the upload" '{"fail_names": ["prd:1"]}' "$RETAINED" written "$P_NEW" "${FLIP_NEW[@]}"
assert_eq no "$(has "$LAUNCH flip")" "$LABEL: no flip command, the pair is right"
names_unknown "rollback, names unreadable after the upload" '{"fail_names": ["prd:1"]}' "$FLIPPED" written "$P_LIVE" "${FLIP_OLD[@]}"
names_unknown "names unreadable and the pair mixed" '{"upload": "id-only", "fail_names": ["prd:1"]}' "$RETAINED" mixed "$P_NEW" "${FLIP_NEW[@]}"
assert_eq "yes yes" "$(has 'holds no working pair') $(has_line "only-if-no-name-is-missing: $LAUNCH flip --from old --expect-live $P_NEW --expect-staged $P_LIVE")" "$LABEL: states the broken pair, and the command is conditional"
names_unknown "names and pair both unreadable" '{"fail_get": ["prd:TF_STATE_AWS_ACCESS_KEY_ID:1"], "fail_names": ["prd:1"]}' "$RETAINED" unreadable unreadable "${FLIP_NEW[@]}"
assert_eq "yes yes" "$(has 'its pair was not read back') $(has_line "only-if-no-name-is-missing: $LAUNCH flip --from old --expect-live $P_NEW --expect-staged $P_LIVE")" "$LABEL: states both unknowns"
names_unknown "names unreadable and the upload did not land" '{"upload": "noop", "fail_names": ["prd:1"]}' "$RETAINED" unchanged "$P_LIVE" "${FLIP_NEW[@]}"
assert_eq "yes no" "$(has 'run the same flip again') $(has "$LAUNCH flip")" "$LABEL: nothing to undo"
names_unknown "rollback, names unreadable and the pair mixed" '{"upload": "id-only", "fail_names": ["prd:1"]}' "$FLIPPED" mixed "$P_LIVE" "${FLIP_OLD[@]}"
assert_eq yes "$(has_line "only-if-no-name-is-missing: $LAUNCH flip --from old --expect-live $P_LIVE --expect-staged $P_LIVE")" "$LABEL: the conditional command finishes the rollback"

mutant flip-names-missing '/names=missing$/d'
world "mutant: names missing" '{"upload": "replace"}' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq "0 yes absent" "$RC $(has flipped) $(store prd UNRELATED_TOKEN)" "mutation: without the check a flip that wiped prd reports success"
world "mutant: names missing, rollback" '{"upload": "replace"}' "$FLIPPED"; run "${FLIP_OLD[@]}"
assert_eq "0 yes absent" "$RC $(has flipped) $(store prd UNRELATED_TOKEN)" "mutation: the same for a rollback"
pristine
mutant flip-names-unreadable '/names=unreadable$/d'
world "mutant: names unreadable" '{"fail_names": ["prd:1"]}' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq "yes no" "$(has 'reason=names-missing') $(has 'reason=names-unverified')" "mutation: without the check a failed list reads as lost names"
pristine
mutant flip-names-before '/^ *\[\[ -n "\$before" \]\] .*names-unreadable/d'
world "mutant: names before" '{"fail_names": ["prd:0"]}' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq 1 "$(rows uploads.jsonl true)" "mutation: without the check prd is written with nothing to compare against"
pristine

echo "--- hardening ---"
world "xtrace" '' "$RETAINED"
FLAGS=(-p -x); run "${FLIP_NEW[@]}"; FLAGS=(-p)
assert_eq "78 none 0" "$RC $(leaks) $(rows doppler.jsonl true)" "$LABEL: refused before any call"
mutant xtrace '/^  \*x\*\) /d'
world "mutant: xtrace" '' "$RETAINED"; FLAGS=(-p -x); run "${FLIP_NEW[@]}"; FLAGS=(-p)
assert_eq no "$([[ "$(leaks)" == none ]] && echo yes || echo no)" "mutation: without the refusal the trace prints a credential"
pristine
world "no -p"; FLAGS=(); run retain "${LIVE_ARGS[@]}"; FLAGS=(-p)
assert_eq "78 0" "$RC $(rows doppler.jsonl true)" "$LABEL: refused"
world "BASH_XTRACEFD"; EXTRA_ENV=(BASH_XTRACEFD=2); run retain "${LIVE_ARGS[@]}"; EXTRA_ENV=()
assert_eq "78 0" "$RC $(rows doppler.jsonl true)" "$LABEL: refused"

mapfile -t redirect < <(sed -n '/^REDIRECT_ENV = (/,/)$/p' "$REPO_ROOT/scripts/r2-mint-receive.py" | grep -oE '"[A-Za-z_]+"' | tr -d '"')
assert_eq 8 "${#redirect[@]}" "redirect: r2-mint-receive.py lists eight variables"
for v in "${redirect[@]}"; do
  world "redirect $v"; EXTRA_ENV=("$v="); run retain "${LIVE_ARGS[@]}"; EXTRA_ENV=()
  assert_eq "2 0 yes" "$RC $(rows doppler.jsonl true) $(has "refused reason=redirect-env name=$v")" "$LABEL: refused, even when empty"
done
mutant redirect 's/^( *)for v in "\$\{REDIRECT_ENV\[@\]\}".*$/\1for v in; do/'
world "mutant: redirect"; EXTRA_ENV=(DOPPLER_API_HOST=http://127.0.0.1:9); run retain "${LIVE_ARGS[@]}"; EXTRA_ENV=()
assert_eq 0 "$RC" "mutation: without the check a redirected run goes on"
pristine

mutant argv 's|-K <\(printf .user = "%s:%s".n. "\$PAIR_ID" "\$PAIR_SECRET"\)|--user "$PAIR_ID:$PAIR_SECRET"|'
world "mutant: argv"; run "${CANARY_NEW[@]}"
assert_eq no "$([[ "$(leaks)" == none ]] && echo yes || echo no)" "mutation: a pair on curl's argv is seen by the leak check"
pristine
mutant upload-output 's|(secrets upload /dev/stdin .*) >/dev/null 2>&1|\1|'
world "mutant: upload output" '' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq no "$([[ "$(leaks)" == none ]] && echo yes || echo no)" "mutation: undiscarded upload output is seen by the leak check"
pristine
LEAK='s/^( *)say "loaded pair=.*$/\1say "loaded $PAIR_SECRET"/'
mutant leaky-say "$LEAK"
world "secret in an output line"; run "${CANARY_NEW[@]}"
assert_eq "78 none SOLEUR_OUTPUT_REFUSED" "$RC $(leaks) $ERR" "$LABEL: say refuses the line"
mutant leaky-say-unguarded '/SOLEUR_OUTPUT_REFUSED/d'
world "mutant: say"; run "${CANARY_NEW[@]}"
assert_eq no "$([[ "$(leaks)" == none ]] && echo yes || echo no)" "mutation: without the filter the secret is printed"
pristine

world "a real-shaped pair under the seam" '' '.prd += {TF_STATE_AWS_ACCESS_KEY_ID: $ir, TF_STATE_AWS_SECRET_ACCESS_KEY: $sr}'
run retain --expect-live eeee5555
assert_eq "78 0" "$RC $(rows uploads.jsonl true)" "$LABEL: refused before any write"
sane

echo "--- usage and --print ---"
usage_row() { world "usage: $*"; run "$@"; assert_eq "2 0 0" "$RC $(rows doppler.jsonl true) $(req true)" "$LABEL: exit 2, no call"; }
usage_row
usage_row bogus
usage_row retain
usage_row retain --expect-live AAAA1111
usage_row retain --expect-live "$P_LIVE" --expect-live "$P_LIVE"
usage_row retain --expect-live "$P_LIVE" --pair new
usage_row canary --pair new
usage_row canary --pair old --expect-key-prefix "$P_NEW"
usage_row flip --from new --expect-live "$P_LIVE"
usage_row flip --from tier-a --expect-live "$P_LIVE" --expect-staged "$P_NEW"
print_row() { # print_row <needle> <args...>
  local needle="$1"; shift
  world "--print $1 ${3:-}"
  run "$@" --print
  assert_eq "0 0 0" "$RC $(rows doppler.jsonl true) $(req true)" "$LABEL: exit 0, no call"
  assert_contains "$OUT" "$needle" "$LABEL: prints the planned steps"
  assert_eq no "$(has canary-ok)$([[ "$OUT" == *digest=equal* ]] && echo x || true)" "$LABEL: no success line"
}
print_row "upload OLD_TF_STATE_AWS_SECRET_ACCESS_KEY" retain "${LIVE_ARGS[@]}"
print_row "delete the scratch key in $SHARED" "${CANARY_NEW[@]}"
print_row "create a scratch key in $PRR: want 403" "${CANARY_TIA[@]}"
print_row "upload TF_STATE_AWS_ACCESS_KEY_ID and TF_STATE_AWS_SECRET_ACCESS_KEY" "${FLIP_NEW[@]}"
for from in new old; do
  if [[ "$from" == new ]]; then args=("${FLIP_NEW[@]}"); else args=("${FLIP_OLD[@]}"); fi
  print_row "list the names in soleur-infra-privileged/prd (names only)" "${args[@]}"
  assert_contains "$OUT" "list the names in prd again; refuse if one is missing" "$LABEL --from $from: prints the check after the upload"
done

echo "--- parity with the repo ---"
for b in "$PRR" "${CLOSED[@]}"; do
  assert_eq 1 "$(cat "$REPO_ROOT"/apps/web-platform/infra/r2-soleur-account.tf "$REPO_ROOT"/apps/cla-evidence/infra/bucket.tf | grep -cE "^ *name += \"$b\"\$")" "parity: $b is a bucket name in Terraform"
done
assert_eq 1 "$(grep -cF "readonly SOLEUR_HOST=\"https://$HOST\"" "$SCRIPT")" "parity: the endpoint host"
assert_eq "$(grep -F 'readonly SOLEUR_HOST=' "$REPO_ROOT/scripts/r2-state-move.sh")" "$(grep -F 'readonly SOLEUR_HOST=' "$SCRIPT")" "parity: the endpoint line equals r2-state-move.sh's"
fn() { sed -n '/^http_date_epoch() {/,/^}/p' "$1"; }
assert_eq "$(fn "$REPO_ROOT/scripts/r2-state-move.sh")" "$(fn "$SCRIPT")" "parity: http_date_epoch equals r2-state-move.sh's"

print_results 769
