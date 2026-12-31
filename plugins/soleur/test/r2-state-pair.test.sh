#!/usr/bin/env bash
# Suite for scripts/r2-state-pair.sh (step O1 of #14331): retain, canary and flip of the Tier-B
# Terraform state key pair. Delete it with the script after step O3.
#
# PROPERTY. The script writes prd only with a pair that R2 accepted in this run, and only over a pair of
# which a copy exists or that does not work; it says `flipped` only when prd holds the wanted pair, and
# otherwise prints the one next step that fits the state prd is in; it calls a scope refused only on a
# fresh 403 that follows a 200 of the same pair; it writes and deletes nothing in R2 but its own scratch
# key, and nothing at all in the shared bucket with the Tier A pair; and no credential reaches argv, disk,
# stdout or stderr.
#
# ASSEMBLY. Two generated stubs, selected through the R2_STATE_PAIR_TOOLDIR seam: a fake `doppler` (a
# two-config store in which the branch config inherits from prd) and a fake `curl` (a small R2 with
# per-pair bucket rights). Each accepts only modelled calls; anything else exits 64 and writes a refusal
# log that is asserted empty after every run. The fake doppler echoes the stored values on stdout and
# stderr after a write, as the real CLI does on stdout, so an undiscarded stream is a leak the suite sees.
#
# MUTATION ROWS. `mutant` copies the script with one safety check removed, proves the edit landed, and
# the row asserts that the unsafe outcome now happens in the scenario in which the real script refuses.
# Where two checks cover one state, the mutant removes both.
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
CLOSED=(soleur-terraform-state-privileged soleur-workspaces-luks-header soleur-workspaces-luks-header-web soleur-cla-evidence soleur-factory-artifacts-staging-eu)
EU="${CLOSED[4]}"
HOST="66d4f93f""7397f196""544e9fe8""4c3557c2.r2.cloudflarestorage.com"
EU_HOST="${HOST/.r2./.eu.r2.}"

# --- the fake doppler --------------------------------------------------------------------------------
STUBS="$SUITE_ROOT/stubs"
assert_fixture_dir "$STUBS"
mkdir -p "$STUBS"
cat >"$STUBS/fake_doppler.py" <<'PY'
import json, os, re, signal, sys, time
STATE = sys.modules["__main__"].STATE
argv = sys.argv[1:]

def at(name):
    return os.path.join(STATE, name)

def append(name, obj):
    with open(at(name), "a", encoding="utf-8") as fh:
        fh.write(json.dumps(obj) + "\n")

def refuse(reason):
    append("refusals.log", {"tool": "doppler", "reason": reason, "argv": argv})
    sys.exit(64)

def load(name):
    with open(at(name), encoding="utf-8") as fh:
        return json.load(fh)

def save(name, obj):
    with open(at(name), "w", encoding="utf-8") as fh:
        json.dump(obj, fh)

sc = load("scenario.json")
store = load("store.json")
# A write that was given up on lands after the given number of further calls.
if os.path.exists(at("late.json")):
    late = load("late.json")
    late["calls"] -= 1
    if late["calls"] > 0:
        save("late.json", late)
    else:
        os.remove(at("late.json"))
        store[late["config"]][late["name"]] = late["value"]
        save("store.json", store)
n = 0
if os.path.exists(at("sets.jsonl")):
    with open(at("sets.jsonl"), encoding="utf-8") as fh:
        n = len(fh.readlines())
with open("/proc/self/environ", "rb") as fh:
    env = sorted({e.split(b"=", 1)[0].decode("latin-1") for e in fh.read().split(b"\0") if e})
append("doppler.jsonl", {"argv": argv, "env": env, "n": n, "t": time.monotonic_ns(), "stdin": os.readlink("/proc/self/fd/0")})

args, flags, i = [], {}, 0
while i < len(argv):
    if argv[i] in flags:
        refuse("repeated:" + argv[i])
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
extra = sorted(set(flags) - {"--project", "--config"})

def resolved(c):
    # A branch config inherits every name it does not set itself.
    out = dict(store["prd"])
    if c != "prd":
        out.update(store[c])
    return out

if args == ["secrets"] and extra == ["--json", "--only-names"]:
    # fail_names: true (every list) or "config:writes so far" entries. A failing list still prints JSON.
    fail = sc.get("fail_names", [])
    if fail is True or (fail and "%s:%d" % (cfg, n) in fail):
        print(json.dumps({"ERROR": {}}))
        sys.exit(1)
    # names_raw: an answer with exit 0 that is not the list.
    print(sc["names_raw"] if "names_raw" in sc else json.dumps({k: {} for k in resolved(cfg)}))
elif len(args) == 3 and args[:2] == ["secrets", "get"] and extra == ["--plain"]:
    name = args[2]
    vals = resolved(cfg)
    if "%s:%s:%d" % (cfg, name, n) in sc.get("fail_get", []):
        sys.stderr.write("Doppler Error: synthetic failure\n")
        sys.exit(1)
    if name not in vals:
        sys.stderr.write("Doppler Error: Could not find requested secret: %s\n" % name)
        sys.exit(1)
    print(vals[name])
elif len(args) == 3 and args[:2] == ["secrets", "set"] and extra == ["--silent"]:
    # One name, its value on stdin: any other shape (NAME=value, two names, no value) is refused.
    name, value = args[2], sys.stdin.read()
    if not re.fullmatch(r"[A-Z][A-Z0-9_]*", name) or not value:
        refuse("set-shape")
    mode = sc.get("set", {}).get(str(n), "ok")
    append("sets.jsonl", {"config": cfg, "name": name, "mode": mode})
    if sc.get("signal", {}).get("at") == n:
        # The script is the topmost bash above this process.
        pid, target = os.getpid(), 0
        while pid > 1:
            with open("/proc/%d/cmdline" % pid, "rb") as fh:
                cmd = fh.read().split(b"\0")
            if cmd[0] == b"/usr/bin/bash" and b"--noprofile" in cmd:
                target = pid
            with open("/proc/%d/stat" % pid, encoding="latin-1") as fh:
                pid = int(fh.read().rsplit(")", 1)[1].split()[1])
        if not target:
            refuse("no-signal-target")
        os.kill(target, getattr(signal, "SIG" + sc["signal"]["name"]))
        append("signals.jsonl", sc["signal"])
    if mode in ("ok", "landed-rc1"):
        store[cfg][name] = value
    elif mode.startswith("late:"):
        save("late.json", {"calls": int(mode[5:]), "config": cfg, "name": name, "value": value})
    elif mode not in ("fail", "noop"):
        refuse("mode")
    # touch: another writer, right after write number `at`. A null value removes the name.
    if sc.get("touch", {}).get("at") == n:
        for k, v in sc["touch"]["prd"].items():
            store["prd"].pop(k, None)
            if v is not None:
                store["prd"][k] = v
    save("store.json", store)
    for stream in (sys.stdout, sys.stderr):
        stream.write(json.dumps(resolved(cfg)) + "\n")
    sys.exit(0 if mode in ("ok", "noop") else 1)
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
if not m or m.group(1) not in sc["hosts"]:
    refuse("url")
host, bucket, key, query = m.groups()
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
append("requests.jsonl", {"argv": argv, "env": env, "kind": kind, "host": host, "bucket": bucket, "key": key, "ident": ident, "status": status, "t": time.monotonic_ns()})
if status == 0:
    sys.stdout.write(opts.get("-w", "").replace("\\n", "\n").replace("%{http_code}", "000").replace("%header{date}", ""))
    sys.exit(7)
if opts.get("-o") == "-":
    sys.stdout.write(out.decode())
elif opts.get("-o") != "/dev/null":
    refuse("output")
date = ov.get("raw_date", formatdate(time.time() + ov.get("date_offset", 0), usegmt=True))
sys.stdout.write(opts.get("-w", "").replace("\\n", "\n").replace("%{http_code}", "%03d" % status).replace("%header{date}", date))
# rc: a transfer that is cut after the headers exits non-zero with the real status.
sys.exit(ov.get("rc", 0))
PY

# --- the world ---------------------------------------------------------------------------------------
pair_digest() { local d; d="$(printf '%s' "$1:$2" | sha256sum)"; printf '%s' "${d%% *}"; }
D_LIVE="$(pair_digest "$ID_LIVE" "$SEC_LIVE")" D_NEW="$(pair_digest "$ID_NEW" "$SEC_NEW")" D_TIA="$(pair_digest "$ID_TIA" "$SEC_TIA")"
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
  jq -n --arg host "$HOST" --arg eu "$EU_HOST" --arg prr "$PRR" --arg sh "$SHARED" --argjson extra "$extra" \
    --arg live "$D_LIVE" --arg new "$D_NEW" --arg tia "$D_TIA" \
    '{hosts: [$host, $eu], idents: {live: $live, new: $new, tia: $tia}, overrides: {},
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
    printf '#!/usr/bin/python3 -IS\nimport sys\nSTATE = "%s"\nsys.path.insert(0, "%s")\nimport %s\n' "$RUN/state" "$STUBS" "${t#* }" >"$RUN/tools/${t%% *}"
    chmod +x "$RUN/tools/${t%% *}"
  done
}
# Store filters. RETAINED: the staging config also holds the copy of the live pair. FLIPPED: and prd holds
# the new pair.
RETAINED='.prd_state_14331 += {OLD_TF_STATE_AWS_ACCESS_KEY_ID: $il, OLD_TF_STATE_AWS_SECRET_ACCESS_KEY: $sl}'
FLIPPED="$RETAINED"' | .prd += {TF_STATE_AWS_ACCESS_KEY_ID: $in, TF_STATE_AWS_SECRET_ACCESS_KEY: $sn}'
UNSTAGED='del(.prd_state_14331.TF_STATE_AWS_ACCESS_KEY_ID, .prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY)'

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
# heal: the faults of this world end; what they left in the store stays.
heal() {
  assert_fixture_dir "$RUN"
  jq 'del(.set, .touch, .signal, .fail_get, .fail_names, .names_raw) | .overrides = {}' "$RUN/state/scenario.json" >"$RUN/state/s2"
  mv "$RUN/state/s2" "$RUN/state/scenario.json"
}

rows() { if [[ -s "$RUN/state/$1" ]]; then jq -s "[.[] | select($2)] | length" "$RUN/state/$1"; else echo 0; fi; }
# counts <log> <filter> <filter>: both counts from one read.
counts() { if [[ -s "$RUN/state/$1" ]]; then jq -rs "\"\\([.[] | select($2)] | length) \\([.[] | select($3)] | length)\"" "$RUN/state/$1"; else echo "0 0"; fi; }
req() { rows requests.jsonl "$1"; }
sets() { rows sets.jsonl true; }
store() { jq -r --arg c "$1" --arg n "$2" '.[$c][$n] // "absent"' "$RUN/state/store.json"; }
# held <config> <stem>: whose id and whose secret a config holds, as "old/new".
held() {
  local half v out=""
  for half in ACCESS_KEY_ID SECRET_ACCESS_KEY; do
    v="$(store "$1" "$2_$half")"
    case "$v" in
      "$ID_LIVE" | "$SEC_LIVE") v=old ;;
      "$ID_NEW" | "$SEC_NEW") v=new ;;
      "$ID_ALT" | "$SEC_ALT") v=alt ;;
      absent) ;;
      *) v=other ;;
    esac
    out+="${out:+/}$v"
  done
  printf '%s' "$out"
}
in_prd() { held prd TF_STATE_AWS; }
in_copy() { held prd_state_14331 OLD_TF_STATE_AWS; }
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
  assert_eq "0 0" "$(counts doppler.jsonl '(.env - ["_","PATH","HOME","DOPPLER_TOKEN","DBUS_SESSION_BUS_ADDRESS","XDG_RUNTIME_DIR"]) != []' '(.argv[1] != "set") and .stdin != "/dev/null"')" "$LABEL: doppler sees only the constructed environment, and no read has the caller's stdin"
  assert_eq "0 0" "$(counts requests.jsonl '.env != ["PATH"]' "(.kind == \"PUT\" or .kind == \"DELETE\") and (((.key | test(\"^o1-canary-14331/[0-9a-f]{32}\$\")) | not) or .host != \"$HOST\")")" "$LABEL: curl sees only PATH, and every write names a scratch key on the default host"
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

LAUNCH="/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-pair.sh"
# printed: the arguments of the one command that ends the next step; empty when there is none.
printed() { local l="${OUT##*next: }"; if [[ "$l" == *"$LAUNCH "* ]]; then printf '%s' "${l##*"$LAUNCH "}"; fi; }
run_printed() { local -a cmd; read -r -a cmd <<<"$(printed)"; run "${cmd[@]}"; }
RECEIVER="python3 -I scripts/r2-mint-receive.py TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY soleur-infra-privileged prd_state_14331"

LIVE_ARGS=(--expect-live "$P_LIVE")
FLIP_NEW=(flip --from new --expect-live "$P_LIVE" --expect-staged "$P_NEW")
FLIP_OLD=(flip --from old --expect-staged "$P_LIVE")
CANARY_NEW=(canary --pair new --expect-key-prefix "$P_NEW")
CANARY_TIA=(canary --pair tier-a --expect-key-prefix "$P_TIA")
ALT_COPY='.prd_state_14331 += {OLD_TF_STATE_AWS_ACCESS_KEY_ID: $ia, OLD_TF_STATE_AWS_SECRET_ACCESS_KEY: $sa}'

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
OUT="next: x; run $LAUNCH flip --from old"
assert_eq "flip --from old" "$(printed)" "instrument: printed finds the command"
assert_eq "old/old absent/absent" "$(in_prd) $(in_copy)" "instrument: held names the pair of each half"
rc=0; /usr/bin/curl --disable -s -o /dev/null --connect-timeout 3 --max-time 5 "https://$HOST/" || rc=$?
assert_eq no "$([[ "$rc" == 0 ]] && echo yes || echo no)" "instrument: the real network is unreachable"

echo "--- retain ---"
RETAIN_OK="retained key_prefix=$P_LIVE readback=equal"
world "retain"
run retain "${LIVE_ARGS[@]}"
assert_eq "0 $RETAIN_OK" "$RC $(last_line)" "retain: success line"
assert_eq "old/old" "$(in_copy)" "retain: the copy is the live pair"
assert_eq "old/old new/new $ID_TIA" "$(in_prd) $(held prd_state_14331 TF_STATE_AWS) $(store prd_state_14331 PR_READ_STATE_AWS_ACCESS_KEY_ID)" "retain: prd and the other staged pairs are untouched"
assert_eq 'prd_state_14331:OLD_TF_STATE_AWS_SECRET_ACCESS_KEY prd_state_14331:OLD_TF_STATE_AWS_ACCESS_KEY_ID' "$(jq -r '.config + ":" + .name' "$RUN/state/sets.jsonl" | tr '\n' ' ' | sed 's/ $//')" "retain: two writes, the secret first, the id second"
assert_eq 0 "$(req true)" "retain: no R2 request"
sane
run retain "${LIVE_ARGS[@]}"
assert_eq "0 $RETAIN_OK 2" "$RC $(last_line) $(sets)" "retain again: the same line, and nothing is written"
sane

for half in ACCESS_KEY_ID SECRET_ACCESS_KEY; do
  world "retain, only $half is missing" '' "$RETAINED | del(.prd_state_14331.OLD_TF_STATE_AWS_$half)"
  run retain "${LIVE_ARGS[@]}"
  assert_eq "0 $RETAIN_OK OLD_TF_STATE_AWS_$half old/old" "$RC $(last_line) $(jq -r .name "$RUN/state/sets.jsonl") $(in_copy)" "$LABEL: writes only that half"
  sane
done

world "retain, wrong live prefix"
run retain --expect-live "$P_ALT"
refused live-prefix
assert_eq 0 "$(sets)" "$LABEL: nothing is written"
mutant retain-live-prefix '/must_match live "\$PAIR_ID"/d'
world "mutant: live prefix"; run retain --expect-live "$P_ALT"
assert_eq 2 "$(sets)" "mutation: without the prefix check retain writes"
pristine

old_copy_row() { # old_copy_row <label> <store filter> <reason> <copy that stays>: a listed copy is never replaced
  world "retain, $1" "${5:-}" "$2"
  run retain --expect-live "${6:-$P_LIVE}"
  refused "$3"
  assert_eq "0 $4" "$(sets) $(in_copy)" "$LABEL: nothing is written"
}
old_copy_row "after a flip" "$FLIPPED" old-copy-differs old/old '' "$P_NEW"
old_copy_row "the copy has another id" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_ACCESS_KEY_ID = $ia' old-copy-differs alt/old
old_copy_row "the copy has another secret" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = $sa' old-copy-differs old/alt
old_copy_row "the copy is malformed" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"' "value-shape name=OLD_TF_STATE_AWS_SECRET_ACCESS_KEY" old/other
assert_eq "no yes yes" "$(has r2-mint-receive) $(has 'doppler secrets delete OLD_TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd_state_14331 --yes >/dev/null 2>&1') $(has 'nothing was written')" "$LABEL: never names the receiver; the removal drops its output"
UNREAD_COPY='"fail_get": ["prd_state_14331:OLD_TF_STATE_AWS_ACCESS_KEY_ID:0", "prd_state_14331:OLD_TF_STATE_AWS_SECRET_ACCESS_KEY:0"]'
old_copy_row "the copy is listed but unreadable" "$ALT_COPY" "unreadable name=OLD_TF_STATE_AWS_SECRET_ACCESS_KEY" alt/alt "{$UNREAD_COPY}"
old_copy_row "the list fails but prints JSON" "$ALT_COPY" names-unreadable alt/alt "{$UNREAD_COPY, \"fail_names\": true}"
for raw in '{"error": {}}' '{"A_NAME": {}, "bad-name": {}}' '{"A_NAME\nB": {}}' '{}' '[]' '["A_NAME"]' 'no json' ''; do
  old_copy_row "the list is '${raw//$'\n'/ }'" "$ALT_COPY" names-unreadable alt/alt "$(jq -nc --arg r "$raw" "{$UNREAD_COPY, names_raw: \$r}")"
done
mutant retain-overwrite 's/^( *)ok\) \[\[ "\$VAL" == .*old-copy-differs.*$/\1ok) todo+=("$half") ;;/'
world "mutant: overwrite" '' "$FLIPPED"; run retain --expect-live "$P_NEW"
assert_eq new/new "$(in_copy)" "mutation: without the check the only copy of the old pair is lost"
pristine
mutant retain-listed 's/HOW=unreadable; fi/HOW=absent; fi/'
world "mutant: listed" "{$UNREAD_COPY}" "$ALT_COPY"; run retain "${LIVE_ARGS[@]}"
assert_eq old/old "$(in_copy)" "mutation: when unreadable reads as absent, another pair's copy is lost"
pristine
mutant names-exit 's/(2>\/dev\/null\)") \|\| return 1$/\1 || true/'
world "mutant: names exit" "{$UNREAD_COPY, \"fail_names\": true}" "$ALT_COPY"; run retain "${LIVE_ARGS[@]}"
assert_eq old/old "$(in_copy)" "mutation: when a failed list counts, another pair's copy is lost"
pristine
mutant names-shape 's/ and all\(keys\[\]; .*\) then keys/ then keys/'
world "mutant: names shape" "{$UNREAD_COPY, \"names_raw\": \"{\\\"error\\\": {}}\"}" "$ALT_COPY"; run retain "${LIVE_ARGS[@]}"
assert_eq old/old "$(in_copy)" "mutation: when any object counts as a list, another pair's copy is lost"
pristine

retain_fail() { # retain_fail <label> <scenario> <name> <writes tried>
  world "retain, $1" "$2"
  run retain "${LIVE_ARGS[@]}"
  refused "readback name=OLD_TF_STATE_AWS_$3"
  assert_eq "yes $4 old/old retain ${LIVE_ARGS[*]}" "$(has 'prd is unchanged') $(sets) $(in_prd) $(printed)" "$LABEL: prd is unchanged, and the same command is printed"
  heal
  run_printed
  assert_eq "0 $RETAIN_OK old/old" "$RC $(last_line) $(in_copy)" "$LABEL: which then works"
}
retain_fail "the first write fails" '{"set": {"0": "fail"}}' SECRET_ACCESS_KEY 1
retain_fail "the second write fails" '{"set": {"1": "fail"}}' ACCESS_KEY_ID 2
retain_fail "a write that reports success does not land" '{"set": {"1": "noop"}}' ACCESS_KEY_ID 2
retain_fail "the first write lands and exits non-zero" '{"set": {"0": "landed-rc1"}}' ACCESS_KEY_ID 1
retain_fail "the readback fails" '{"fail_get": ["prd_state_14331:OLD_TF_STATE_AWS_SECRET_ACCESS_KEY:2"]}' SECRET_ACCESS_KEY 2
world "retain, the second write lands and exits non-zero" '{"set": {"1": "landed-rc1"}}'
run retain "${LIVE_ARGS[@]}"
assert_eq "0 $RETAIN_OK" "$RC $(last_line)" "$LABEL: the readback decides"
mutant retain-stop 's/ \|\| break; done$/ || true; done/'
world "mutant: second write" '{"set": {"0": "fail"}}'; run retain "${LIVE_ARGS[@]}"
assert_eq "2 old/absent" "$(sets) $(in_copy)" "mutation: without the stop the id is stored without its secret"
pristine
mutant retain-readback '/die "readback name=/d'
world "mutant: readback" '{"set": {"1": "fail"}}'; run retain "${LIVE_ARGS[@]}"
assert_eq "yes absent/old" "$(has_line "$RETAIN_OK") $(in_copy)" "mutation: without the readback half a copy reads as retained"
pristine

world "retain, live secret listed but unreadable" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}'
run retain "${LIVE_ARGS[@]}"
refused "unreadable name=TF_STATE_AWS_SECRET_ACCESS_KEY config=prd"
for bad in '.prd.TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"' 'del(.prd.TF_STATE_AWS_SECRET_ACCESS_KEY)'; do
  world "retain, live secret broken: $bad" '' "$RETAINED | $bad"
  run retain "${LIVE_ARGS[@]}"
  refused "$([[ "$bad" == del* ]] && echo absent || echo value-shape) name=TF_STATE_AWS_SECRET_ACCESS_KEY config=prd"
  assert_eq "no ${FLIP_OLD[*]}" "$(has r2-mint-receive) $(printed)" "$LABEL: names the rollback, never the receiver"
  run_printed
  assert_eq "0 old/old" "$RC $(in_prd)" "$LABEL: which repairs prd"
done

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
assert_eq "LIST:$EU" "$(jq -r --arg h "$HOST" 'select(.host != $h) | .kind + ":" + .bucket' "$RUN/state/requests.jsonl")" "canary new: only the list of the EU bucket goes to the EU host"
assert_eq "0 0 0" "$(scratch_count) $(req '.ident != "new"') $(sets)" "canary new: no scratch key is left, every request carries the staged pair, Doppler is not written"
sane
mutant write-host 's|r2 "\$SOLEUR_HOST/\$bucket/\$key" /dev/null|r2 "$SOLEUR_EU_HOST/$bucket/$key" /dev/null|'
world "mutant: write host"; run "${CANARY_NEW[@]}"
assert_eq no "$([[ "$(req "(.kind == \"PUT\") and .host != \"$HOST\"")" == 0 ]] && echo yes || echo no)" "mutation: a write to the EU host is seen by the host check"
pristine

world "canary new, wrong prefix"
run canary --pair new --expect-key-prefix "$P_ALT"
refused staged-prefix
assert_eq 0 "$(req true)" "$LABEL: no request is sent"

world "canary new, name not staged" '' "$UNSTAGED"
run "${CANARY_NEW[@]}"
refused staged-prefix
assert_eq "yes yes yes 0" "$(has inherits) $(has "$RECEIVER") $(has 'doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID --plain -p soleur-infra-privileged -c prd | cut -c1-8') $(req true)" "$LABEL: names the cause, the full receiver command and the safe prefix read; the live pair is never sent"
mutant canary-inherited '/must_match "\$stem" "\$PAIR_ID" "\$\{ARG\[--expect-key-prefix\]\}"/d'
world "mutant: inherited" '' "$UNSTAGED"; run "${CANARY_NEW[@]}"
assert_eq yes "$([[ "$(req '.ident == "live"')" -gt 0 ]] && echo yes || echo no)" "mutation: without the prefix check the inherited live pair is probed"
pristine
world "canary new, staged secret malformed" '' '.prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"'
run "${CANARY_NEW[@]}"
refused "value-shape name=TF_STATE_AWS_SECRET_ACCESS_KEY config=prd_state_14331"
assert_eq "yes 0" "$(has "$RECEIVER") $(req true)" "$LABEL: gives the full receiver command"

for b in "${CLOSED[@]}"; do
  world "canary new, $b opens" "$(jq -nc --arg k "LIST:$b" '{overrides: {($k): {status: 200}}}')"
  run "${CANARY_NEW[@]}"
  refused pair-open
  assert_eq "yes yes" "$(has_line "check=list bucket=$b want=403 got=200 verdict=UNEXPECTED-OPEN") $(has "revoke its token, then mint it again with the right buckets and permission and store it: $RECEIVER")" "$LABEL: verdict and next step"
  assert_eq 0 "$(req '.kind == "PUT"')" "$LABEL: nothing is written after a failed scope check"
done
mutant no-eu '/r2_list "\$EU_BUCKET"/d'
world "mutant: EU bucket" "$(jq -nc --arg k "LIST:$EU" '{overrides: {($k): {status: 200}}}')"; run "${CANARY_NEW[@]}"
assert_eq canary-ok "$(last_line)" "mutation: without the EU probe a pair that opens the EU bucket passes"
pristine
world "canary new, ListBuckets opens" '{"rights": {"new": {"admin": true}}}'
run "${CANARY_NEW[@]}"
refused pair-open
assert_eq yes "$(has_line "check=list-buckets want=403 got=200 verdict=UNEXPECTED-OPEN")" "$LABEL: verdict"
world "canary new, shared bucket refused" "$(jq -nc --arg k "LIST:$SHARED" '{overrides: {($k): {status: 403}}}')"
run "${CANARY_NEW[@]}"
refused pair-refused
assert_eq yes "$(has_line "check=list bucket=$SHARED want=200 got=403 verdict=UNEXPECTED-REFUSED")" "$LABEL: verdict"

# Two different faults in one run: the worse one picks the next step, whichever comes first.
world "canary new, a bucket opens and a later one is missing" '{"overrides": {"LIST:soleur-terraform-state-privileged": {"status": 200}, "LIST:soleur-cla-evidence": {"status": 404}}}'
run "${CANARY_NEW[@]}"
refused pair-open
mutant worst-open 's/^( *\*\)) \[\[ "\$WORST" == open \]\] \|\| WORST=wrong/\1 WORST=wrong/'
world "mutant: worst open" '{"overrides": {"LIST:soleur-terraform-state-privileged": {"status": 200}, "LIST:soleur-cla-evidence": {"status": 404}}}'; run "${CANARY_NEW[@]}"
assert_eq "no yes" "$(has 'revoke its token') $(has reason=pair-refused)" "mutation: without the order a later fault hides an open bucket"
pristine
world "canary new, a bucket is refused and a later answer is stale" "$(jq -nc --arg k "LIST:$SHARED" '{overrides: {($k): {status: 403}, "LIST:soleur-cla-evidence": {date_offset: -3600}}}')"
run "${CANARY_NEW[@]}"
refused pair-refused
mutant worst-wrong 's/unknown\*\) \[\[ -n "\$WORST" \]\] \|\| WORST/unknown*) WORST/'
world "mutant: worst wrong" "$(jq -nc --arg k "LIST:$SHARED" '{overrides: {($k): {status: 403}, "LIST:soleur-cla-evidence": {date_offset: -3600}}}')"; run "${CANARY_NEW[@]}"
assert_eq yes "$(has reason=not-measured)" "mutation: without the order a later unknown hides a refused bucket"
pristine

world "canary, 403 with no 200" '{"overrides": {"*": {"status": 403}}}'
run "${CANARY_NEW[@]}"
refused pair-refused
assert_eq "6 no" "$(grep -c 'verdict=unknown reason=no-control$' "$RUN/out") $(has verdict=refused)" "$LABEL: all six refusals are unknown, never refused"
mutant no-control 's/\(\(!GOT_200\)\)/false/'
world "mutant: no control" '{"overrides": {"*": {"status": 403}}}'; run "${CANARY_NEW[@]}"
assert_eq yes "$(has verdict=refused)" "mutation: without the control a dead pair reads as refused"
pristine

date_row() { # date_row <label> <override> <reason> <code>
  world "canary, $1" "$(jq -nc --arg k "LIST:soleur-cla-evidence" --argjson o "$2" '{overrides: {($k): $o}}')"
  run "${CANARY_NEW[@]}"
  refused not-measured
  assert_eq yes "$(has "check=list bucket=soleur-cla-evidence want=403 got=$4 verdict=unknown reason=$3")" "$LABEL: unknown, never refused"
}
date_row "stale Date" '{"date_offset": -3600}' stale-date 403
date_row "future Date" '{"date_offset": 3600}' stale-date 403
date_row "a Date that an old curl does not expand" '{"raw_date": "%header{date}"}' stale-date 403
assert_contains "$OUT" "before 7.84 it gives an unreadable Date" "$LABEL: the next step names the curl version"
date_row "missing Date" '{"raw_date": ""}' no-date 403
date_row "stale 401" '{"status": 401, "date_offset": -3600}' stale-date 401
date_row "network error" '{"status": 0}' no-answer 000
date_row "5xx" '{"status": 503}' no-answer 503
date_row "a transfer cut after the headers" '{"rc": 28}' no-answer 000
mutant curl-exit 's/\[\[ "\$rc" == 0 && /[[ /'
world "mutant: curl exit" '{"overrides": {"LIST:soleur-cla-evidence": {"rc": 28}}}'; run "${CANARY_NEW[@]}"
assert_eq "canary-ok" "$(last_line)" "mutation: without the exit code a cut transfer passes"
pristine
mutant stale-date 's/elif ! date_fresh "\$R_DATE"; then/elif false; then/'
world "mutant: stale" '{"overrides": {"LIST:soleur-cla-evidence": {"date_offset": -3600}}}'; run "${CANARY_NEW[@]}"
assert_eq "canary-ok" "$(last_line)" "mutation: without the freshness check a stale 403 passes"
pristine
world "canary, a wrong clock breaks every signature" '{"overrides": {"*": {"status": 403, "date_offset": -1200}}}'
run "${CANARY_NEW[@]}"
refused not-measured
assert_eq "no no yes" "$(has UNEXPECTED-REFUSED) $(has 'do not use this pair') $(has "this machine's clock")" "$LABEL: the pair is not condemned"
world "canary, 401 and 404 are not refusals" '{"overrides": {"LIST:soleur-cla-evidence": {"status": 404}, "LISTBUCKETS:-": {"status": 401}}}'
run "${CANARY_NEW[@]}"
refused pair-refused
assert_eq "yes yes" "$(has_line "check=list bucket=soleur-cla-evidence want=403 got=404 verdict=unexpected") $(has_line "check=list-buckets want=403 got=401 verdict=unexpected")" "$LABEL: verdicts"

echo "--- canary, scratch keys ---"
leftover_re="leftover bucket=$PRR key=o1-canary-14331/[0-9a-f]{32}"
leftover() { if [[ "$OUT" =~ $leftover_re ]]; then echo yes; else echo no; fi; }
world "canary, delete fails" "$(jq -nc --arg k "DELETE:$PRR" '{overrides: {($k): {status: 500}}}')"
run "${CANARY_NEW[@]}"
refused not-measured
assert_eq "yes 1" "$(leftover) $(scratch_count)" "$LABEL: the leftover key is named"
world "canary, read-back differs" "$(jq -nc --arg k "GET:$PRR" '{overrides: {($k): {corrupt: true}}}')"
run "${CANARY_NEW[@]}"
refused pair-refused
assert_eq "yes 0" "$(has 'verdict=mismatch') $(scratch_count)" "$LABEL: fails and still deletes its own key"
world "canary, create refused" "$(jq -nc --arg k "PUT:$PRR" '{overrides: {($k): {status: 403}}}')"
run "${CANARY_NEW[@]}"
refused pair-refused
assert_eq "no 0" "$(leftover) $(req '.kind == "DELETE"')" "$LABEL: no leftover, no delete"
world "canary, create applied but unanswered" "$(jq -nc --arg k "PUT:$PRR" --arg d "DELETE:$PRR" '{overrides: {($k): {status: 0, applied: true}, ($d): {status: 503}}}')"
run "${CANARY_NEW[@]}"
refused not-measured
assert_eq yes "$(leftover)" "$LABEL: the key that may exist is named"

# The DELETE guard: a fault injection corrupts the key between the create and the delete.
CORRUPT='s|^( *)(r2_write DELETE )|\1key="web-platform/terraform.tfstate"; \2|'
mutant corrupt-key "$CORRUPT"
world "corrupted key before DELETE"
seed_state_object
run "${CANARY_NEW[@]}"
assert_eq "1 0" "$RC $(req '.kind == "DELETE"')" "$LABEL: the guard stops the DELETE"
assert_eq "yes yes" "$(has 'reason=scratch-key-guard') $(leftover)" "$LABEL: says why and names the real scratch key"
mutant corrupt-key-unguarded 's/^( *)scratch_key_ok "\$key" .*$/\1:/'
world "mutant: DELETE guard"
seed_state_object
run "${CANARY_NEW[@]}"
assert_eq yes "$([[ "$(req '.kind == "DELETE" and .key == "web-platform/terraform.tfstate"')" -gt 0 ]] && echo yes || echo no)" "mutation: without the guard a state key is deleted"
pristine
mutant corrupt-put 's|^( *)(r2_write PUT )|\1key="web-platform/terraform.tfstate"; \2|'
world "corrupted key before PUT"
run "${CANARY_NEW[@]}"
assert_eq "1 0 yes no" "$RC $(req '.kind == "PUT"') $(has 'reason=scratch-key-guard') $(has leftover)" "$LABEL: the guard stops the PUT, and no leftover is named"
pristine
mutant no-od 's|tool /usr/bin/od |tool /usr/bin/false |'
world "od fails"
run "${CANARY_NEW[@]}"
assert_eq "1 0 yes no" "$RC $(req '.kind == "PUT"') $(has 'reason=scratch-key-guard') $(has leftover)" "$LABEL: no PUT, and no leftover is named"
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
assert_eq "$EU_HOST" "$(jq -r --arg b "$EU" 'select(.bucket == $b) | .host' "$RUN/state/requests.jsonl")" "canary tier-a: the EU bucket is probed on the EU host"
sane

world "canary tier-a, create succeeds" "$(jq -nc --arg p "$PRR" '{rights: {tia: {write: [$p]}}}')"
run "${CANARY_TIA[@]}"
refused pair-open
assert_eq "yes 1 0 yes" "$(leftover) $(scratch_count) $(req '.kind == "DELETE"') $(has "${RECEIVER//TF_STATE_AWS/PR_READ_STATE_AWS}")" "$LABEL: the key is named, nothing is deleted, and the receiver command is Tier A's"
world "canary tier-a, create unanswered" "$(jq -nc --arg k "PUT:$PRR" '{overrides: {($k): {status: 503}}}')"
run "${CANARY_TIA[@]}"
refused not-measured
assert_eq "yes yes" "$(has "check=create bucket=$PRR want=403 got=503 verdict=unknown reason=no-answer") $(leftover)" "$LABEL: unknown, and the key that may exist is named"
world "canary tier-a, shared bucket opens" "$(jq -nc --arg s "$SHARED" --arg p "$PRR" '{rights: {tia: {read: [$p, $s]}}}')"
run "${CANARY_TIA[@]}"
refused pair-open

# Fault injection: the Tier A create is aimed at the shared bucket; only the write guard stops it.
mutant tia-aims-shared 's/^( *)canary_create_refused "\$PR_READABLE_BUCKET"/\1canary_create_refused "$SHARED_BUCKET"/'
world "tier-a create aimed at the shared bucket"
run "${CANARY_TIA[@]}"
assert_eq "1 0 yes no" "$RC $(req '.kind == "PUT"') $(has 'reason=write-bucket-guard') $(has leftover)" "$LABEL: the guard stops it"
mutant tia-aims-shared-unguarded 's/^( *)write_bucket_ok .*$/\1:/'
world "mutant: write bucket"; run "${CANARY_TIA[@]}"
assert_eq 1 "$(req ".kind == \"PUT\" and .bucket == \"$SHARED\"")" "mutation: without the guard Tier A writes to the shared bucket"
pristine

echo "--- flip ---"
NEW_OK="flipped key_prefix=$P_NEW readback=equal"
OLD_OK="flipped key_prefix=$P_LIVE readback=equal"
WRITING="writing prd; if this run ends without a verdict, run the same command again"
world "flip new" '' "$RETAINED"
run "${FLIP_NEW[@]}"
assert_eq "0 $NEW_OK yes" "$RC $(last_line) $(has_line "$WRITING")" "flip new: success line"
assert_eq "new/new $OTHER_VALUE" "$(in_prd) $(store prd UNRELATED_TOKEN)" "flip new: prd holds the staged pair and its other names"
assert_eq 'prd:TF_STATE_AWS_SECRET_ACCESS_KEY prd:TF_STATE_AWS_ACCESS_KEY_ID' "$(jq -r '.config + ":" + .name' "$RUN/state/sets.jsonl" | tr '\n' ' ' | sed 's/ $//')" "flip new: two writes, the secret first, the id second"
assert_eq "LIST:$PRR:new LIST:$SHARED:new" "$(jq -r '.kind + ":" + .bucket + ":" + .ident' "$RUN/state/requests.jsonl" | tr '\n' ' ' | sed 's/ $//')" "flip new: lists both open buckets with the staged pair"
assert_eq yes "$(jq -n --slurpfile r "$RUN/state/requests.jsonl" --slurpfile d "$RUN/state/doppler.jsonl" 'if ([$r[].t] | max) < ([$d[] | select(.argv | index("prd")) | .t] | min) then "yes" else "no" end' -r)" "flip new: prd is read only after the last R2 answer"
assert_eq 0 "$(rows doppler.jsonl '(.argv | index("get")) and (.argv | any(test("^(OLD_)?TF_STATE_AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)$")) | not)')" "flip new: reads the value of no other name"
sane
run "${FLIP_NEW[@]}"
assert_eq "0 $NEW_OK no 2" "$RC $(last_line) $(has "writing prd") $(sets)" "flip new again: flipped, and nothing is written"
sane
mutant repeat-writes 's/^( *)"new new"\) say .*$/\1"new new") ;;/'
world "mutant: repeat" '' "$FLIPPED"; run "${FLIP_NEW[@]}"
assert_eq 2 "$(sets)" "mutation: without the arm a repeat writes prd again"
pristine

world "flip old" '' "$FLIPPED"
run "${FLIP_OLD[@]}"
assert_eq "0 $OLD_OK old/old" "$RC $(last_line) $(in_prd)" "flip old: rolls prd back"
assert_eq "LIST:$SHARED:live" "$(jq -r '.kind + ":" + .bucket + ":" + .ident' "$RUN/state/requests.jsonl")" "flip old: lists only the shared bucket, with the retained pair"
sane

no_write() { assert_eq "0 ${1:-old/old} no" "$(sets) $(in_prd) $(has "writing prd")" "$LABEL: prd is not written"; }
world "flip, wrong live prefix" '' "$RETAINED"
run flip --from new --expect-live "$P_ALT" --expect-staged "$P_NEW"
refused live-prefix
no_write
mutant flip-live 's/^( *"new old"\)) must_match live .*$/\1 ;;/'
world "mutant: flip live" '' "$RETAINED"; run flip --from new --expect-live "$P_ALT" --expect-staged "$P_NEW"
assert_eq new/new "$(in_prd)" "mutation: without the live prefix check prd is written"
pristine
for from in new old; do
  if [[ "$from" == new ]]; then args=(--from new --expect-live "$P_LIVE"); else args=(--from old); fi
  world "flip --from $from, wrong staged prefix" '' "$RETAINED"
  run flip "${args[@]}" --expect-staged "$P_ALT"
  refused staged-prefix
  no_write
  assert_eq "$([[ "$from" == new ]] && echo yes || echo no)" "$(has r2-mint-receive)" "$LABEL: the receiver is named only for the new pair"
done
mutant flip-staged '/must_match "\$stem" "\$PAIR_ID" "\$\{ARG\[--expect-staged\]\}"/d'
world "mutant: flip staged" '' "$RETAINED"; run flip --from new --expect-live "$P_LIVE" --expect-staged "$P_ALT"
assert_eq new/new "$(in_prd)" "mutation: without the staged prefix check prd is written"
pristine

HALF="$RETAINED"' | del(.prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY)'
world "flip, staged secret is the inherited live one" '' "$HALF"
run "${FLIP_NEW[@]}"
refused inherited-live
no_write
assert_eq yes "$(has "$RECEIVER")" "$LABEL: gives the full receiver command"
mutant flip-inherited 's/^( *)die inherited-live .*$/\1:/'
world "mutant: flip inherited, R2 answers" '' "$HALF"; run "${FLIP_NEW[@]}"
assert_eq "yes 0" "$(has reason=pair-refused) $(sets)" "mutation: without the check R2 is the next net"
mutant flip-inherited-r2 '/^  r2_verdict "\$stem"$/d'
world "mutant: flip inherited" '' "$HALF"; run "${FLIP_NEW[@]}"
assert_eq new/old "$(in_prd)" "mutation: without both, prd gets a new id with the old secret"
pristine
for filter in "$RETAINED | $UNSTAGED" "$UNSTAGED"; do
  world "flip, neither name staged: $filter" '' "$filter"
  run flip --from new --expect-live "$P_LIVE" --expect-staged "$P_LIVE"
  refused inherited-live
  no_write
done

# Every fault of a staged half: the config, the name and the direction pick the advice.
staged_fault() { # staged_fault <label> <scenario> <store filter> <reason> <flip args...>
  world "flip, $1" "$2" "$3"
  local reason="$4"
  shift 4
  run "$@"
  refused "$reason"
  no_write "$(in_prd)"
}
staged_fault "the new secret is malformed" '' "$RETAINED"' | .prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"' "value-shape name=TF_STATE_AWS_SECRET_ACCESS_KEY" "${FLIP_NEW[@]}"
assert_eq yes "$(has "$RECEIVER")" "$LABEL: gives the full receiver command"
staged_fault "the old secret is malformed" '' "$FLIPPED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"' "value-shape name=OLD_TF_STATE_AWS_SECRET_ACCESS_KEY" "${FLIP_OLD[@]}"
assert_eq no "$(has r2-mint-receive)" "$LABEL: never names the receiver"
staged_fault "no copy of the old pair" '' . "absent name=OLD_TF_STATE_AWS_ACCESS_KEY_ID" "${FLIP_OLD[@]}"
assert_eq "no retain ${LIVE_ARGS[*]}" "$(has r2-mint-receive) $(printed)" "$LABEL: names retain, never the receiver"
run_printed
assert_eq "0 $RETAIN_OK" "$RC $(last_line)" "$LABEL: which works while prd holds the old pair"
staged_fault "the old copy is unreadable" '{"fail_get": ["prd_state_14331:OLD_TF_STATE_AWS_ACCESS_KEY_ID:0"]}' "$RETAINED" "unreadable name=OLD_TF_STATE_AWS_ACCESS_KEY_ID" "${FLIP_NEW[@]}"
staged_fault "rollback, the staged new pair is unreadable" '{"fail_get": ["prd_state_14331:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}' "$FLIPPED" "unreadable name=TF_STATE_AWS_SECRET_ACCESS_KEY" "${FLIP_OLD[@]}"

echo "--- flip, the R2 check ---"
r2_row() { # r2_row <label> <reason> <override of the shared list> <flip args...>: in the state in which the flip would write
  local filter="$RETAINED"
  if [[ "$6" == old ]]; then filter="$FLIPPED"; fi
  world "flip --from $6, $1" "$(jq -nc --arg k "LIST:$SHARED" --argjson o "$3" '{overrides: {($k): $o}}')" "$filter"
  local reason="$2"
  shift 3
  run "$@"
  refused "$reason"
  no_write "$(in_prd)"
  assert_eq "yes 0" "$(has 'nothing was written') $(rows doppler.jsonl '.argv | index("prd")')" "$LABEL: says that nothing was written, and prd was not even read"
  assert_eq "$([[ "$reason" == pair-refused ]] && echo yes || echo no)" "$(has 'do not use this pair')" "$LABEL: condemns the pair only on a fresh refusal"
}
for from in new old; do
  if [[ "$from" == new ]]; then args=("${FLIP_NEW[@]}"); else args=("${FLIP_OLD[@]}"); fi
  r2_row "a fresh 403" pair-refused '{"status": 403}' "${args[@]}"
  r2_row "a fresh 401" pair-refused '{"status": 401}' "${args[@]}"
  r2_row "a stale 403" not-measured '{"status": 403, "date_offset": -3600}' "${args[@]}"
  r2_row "a stale 401" not-measured '{"status": 401, "date_offset": -3600}' "${args[@]}"
  r2_row "a 403 without a Date" not-measured '{"status": 403, "raw_date": ""}' "${args[@]}"
  r2_row "a 403 with an unreadable Date" not-measured '{"status": 403, "raw_date": "%header{date}"}' "${args[@]}"
  r2_row "no answer" not-measured '{"status": 0}' "${args[@]}"
  r2_row "a 503" not-measured '{"status": 503}' "${args[@]}"
  r2_row "a 200 that is cut" not-measured '{"rc": 28}' "${args[@]}"
  r2_row "a 204" pair-refused '{"status": 204}' "${args[@]}"
done
world "flip new, the PR-readable bucket is refused" '{"rights": {"new": {"read": ["soleur-terraform-state"]}}}' "$RETAINED"
run "${FLIP_NEW[@]}"
refused pair-refused
no_write
mutant flip-prr '/then r2_list "\$PR_READABLE_BUCKET" 200; fi$/d'
world "mutant: PR-readable" '{"rights": {"new": {"read": ["soleur-terraform-state"]}}}' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq new/new "$(in_prd)" "mutation: without that list a pair that misses a bucket is installed"
pristine
mutant flip-r2 '/^  r2_verdict "\$stem"$/d'
world "mutant: revoked new pair" '{"rights": {"new": {"read": []}}}' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq "new/new $NEW_OK" "$(in_prd) $(last_line)" "mutation: without the check a dead new pair is installed and reads as flipped"
world "mutant: revoked old pair" '{"rights": {"live": {"read": []}}}' "$FLIPPED"; run "${FLIP_OLD[@]}"
assert_eq "old/old $OLD_OK" "$(in_prd) $(last_line)" "mutation: the same for a revoked old pair"
pristine

echo "--- flip, the live pair before the write ---"
ID_BAD='.prd.TF_STATE_AWS_ACCESS_KEY_ID = "junk"' SEC_BAD='.prd.TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"'
ID_GONE='del(.prd.TF_STATE_AWS_ACCESS_KEY_ID)' SEC_GONE='del(.prd.TF_STATE_AWS_SECRET_ACCESS_KEY)'
ID_ALIEN='.prd.TF_STATE_AWS_ACCESS_KEY_ID = $ia' SEC_ALIEN='.prd.TF_STATE_AWS_SECRET_ACCESS_KEY = $sa'
ID_OLD='.prd.TF_STATE_AWS_ACCESS_KEY_ID = $il' SEC_OLD='.prd.TF_STATE_AWS_SECRET_ACCESS_KEY = $sl'
# broken_live <label> <state> <prefix> <store filter>: prd holds no working pair at the start.
broken_live() {
  world "flip old, live $1" '' "$4"
  run "${FLIP_OLD[@]}"
  assert_eq "0 $OLD_OK old/old" "$RC $(last_line) $(in_prd)" "$LABEL: the rollback goes on"
  sane
  world "flip new, live $1" '' "$4"
  local was; was="$(in_prd)"
  run "${FLIP_NEW[@]}"
  refused "live-$2"
  no_write "$was"
  assert_eq "yes yes ${FLIP_OLD[*]}" "$(has_line "prd state=$2 key_prefix=$3") $(has 'start no Terraform run') $(printed)" "$LABEL: names the state and the rollback"
  run_printed
  assert_eq "0 old/old" "$RC $(in_prd)" "$LABEL: which works"
}
broken_live "mixed, the id is old" mixed "$P_LIVE" "$FLIPPED | $ID_OLD"
broken_live "mixed, the secret is old" mixed "$P_NEW" "$FLIPPED | $SEC_OLD"
broken_live "id malformed" malformed unreadable "$FLIPPED | $ID_BAD"
broken_live "secret malformed" malformed "$P_NEW" "$FLIPPED | $SEC_BAD"
broken_live "id absent" absent unreadable "$FLIPPED | $ID_GONE"
broken_live "secret absent" absent "$P_NEW" "$FLIPPED | $SEC_GONE"
broken_live "both absent" absent unreadable "$FLIPPED | $ID_GONE | $SEC_GONE"
world "flip old, live is already the old pair" '' "$RETAINED"
run "${FLIP_OLD[@]}"
assert_eq "0 $OLD_OK old/old" "$RC $(last_line) $(in_prd)" "$LABEL: goes on"
world "flip old, the new pair is no longer staged" '' "$FLIPPED | $UNSTAGED"
run "${FLIP_OLD[@]}"
assert_eq "0 $OLD_OK old/old" "$RC $(last_line) $(in_prd)" "$LABEL: goes on (the limit that the header states)"

unread_live() { # unread_live <label> <scenario> <store filter>: refuse, and the same command works later
  local from args want
  for from in new old; do
    if [[ "$from" == new ]]; then args=("${FLIP_NEW[@]}") want="$NEW_OK"; else args=("${FLIP_OLD[@]}") want="$OLD_OK"; fi
    world "flip --from $from, $1" "$2" "$3"
    run "${args[@]}"
    refused live-unreadable
    no_write "$(in_prd)"
    assert_eq "${args[*]}" "$(printed)" "$LABEL: the same command again"
    heal
    run_printed
    assert_eq "0 $want" "$RC $(last_line)" "$LABEL: which works"
  done
}
unread_live "live secret listed but unreadable" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}' "$RETAINED"
unread_live "live id not read and the list fails" '{"fail_get": ["prd:TF_STATE_AWS_ACCESS_KEY_ID:0"], "fail_names": ["prd:0"]}' "$RETAINED"
unread_live "live id not read and the list is an error object" '{"fail_get": ["prd:TF_STATE_AWS_ACCESS_KEY_ID:0"], "names_raw": "{\"error\": {}}"}' "$RETAINED"
mutant live-unread 's/then STATE=unreadable$/then STATE=mixed/'
world "mutant: live unreadable" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}' "$FLIPPED | $SEC_ALIEN"; run "${FLIP_OLD[@]}"
assert_eq old/old "$(in_prd)" "mutation: without the state an unread third secret is overwritten"
pristine

alien_live() { # alien_live <label> <store filter>
  local from args
  for from in new old; do
    if [[ "$from" == new ]]; then args=("${FLIP_NEW[@]}"); else args=("${FLIP_OLD[@]}"); fi
    world "flip --from $from, $1" '' "$2"
    local was; was="$(in_prd)"
    run "${args[@]}"
    refused live-not-retained
    no_write "$was"
    assert_eq "yes " "$(has 'keep that pair') $(printed)" "$LABEL: keeps the pair and prints no command"
  done
}
alien_live "live is a third pair" "$FLIPPED | $ID_ALIEN | $SEC_ALIEN"
alien_live "only the live id is a third one" "$FLIPPED | $ID_ALIEN"
alien_live "only the live secret is a third one" "$RETAINED | $SEC_ALIEN"
alien_live "live id is a third one and the secret is malformed" "$RETAINED | $ID_ALIEN | $SEC_BAD"
mutant live-alien 's/^( *)refuse_state before ;;$/\1;;/'
world "mutant: third pair" '' "$FLIPPED | $ID_ALIEN | $SEC_ALIEN"; run "${FLIP_OLD[@]}"
assert_eq old/old "$(in_prd)" "mutation: without the refusal a third pair is overwritten"
pristine

for filter in . '.prd_state_14331.OLD_TF_STATE_AWS_ACCESS_KEY_ID = $il' "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"'; do
  world "flip, live pair not retained: $filter" '' "$filter"
  run "${FLIP_NEW[@]}"
  refused not-retained
  no_write
  assert_eq "retain ${LIVE_ARGS[*]}" "$(printed)" "$LABEL: names retain"
  run_printed
  if [[ "$filter" == *junk* ]]; then refused value-shape; else assert_eq "0 $RETAIN_OK old/old" "$RC $(last_line) $(in_copy)" "$LABEL: which works"; fi
done
# The copy counts only when BOTH halves are the live ones.
for filter in "$ALT_COPY" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = $sa' "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_ACCESS_KEY_ID = $ia'; do
  world "flip, the copy is not the live pair: $filter" '' "$filter"
  run "${FLIP_NEW[@]}"
  refused live-not-retained
  no_write
done
mutant half-copy 's/^( *\[\[ -n "\$secret") .*STATE=foreign$/\1 \&\& 1 == 2 ]]; then STATE=foreign/; s/(== "\$OTHER_ID") && "\$secret" == "\$OTHER_SECRET"/\1/'
world "mutant: half a copy" '' "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = $sa'; run "${FLIP_NEW[@]}"
assert_eq "new/new old/alt" "$(in_prd) $(in_copy)" "mutation: when the id alone counts, the live secret is lost"
pristine

echo "--- flip, the state after the write ---"
alien_after="$(jq -nc --arg i "$ID_ALT" '{touch: {at: 1, prd: {TF_STATE_AWS_ACCESS_KEY_ID: $i}}}')"
BAD_AFTER='{"touch": {"at": 1, "prd": {"TF_STATE_AWS_SECRET_ACCESS_KEY": "junk"}}}'
GONE_AFTER='{"touch": {"at": 1, "prd": {"TF_STATE_AWS_ACCESS_KEY_ID": null}}}'
# after <from> <label> <scenario> <state> <prefix> <next: again, rollback or none> <prd after the printed command>
after() {
  local from="$1" want="$6" end="$7" filter="$RETAINED"
  local -a args=("${FLIP_NEW[@]}")
  if [[ "$from" == old ]]; then args=("${FLIP_OLD[@]}") filter="$FLIPPED"; fi
  world "flip --from $from, then $2" "$3" "$filter"
  run "${args[@]}"
  refused flip-readback
  assert_eq "yes yes no" "$(has_line "$WRITING") $(has_line "prd state=$4 key_prefix=$5") $(has flipped)" "$LABEL: says what prd holds, and no success line"
  case "$4" in mixed | malformed | absent) want+=" yes" ;; *) want+=" no" ;; esac
  case "$want" in
    again*) want="${args[*]}${want#again}" ;;
    rollback*) want="${FLIP_OLD[*]}${want#rollback}" ;;
    none*) want="${want#none}" ;;
  esac
  assert_eq "$want" "$(printed) $(has 'start no Terraform run')" "$LABEL: the next command, and the Terraform stop only without a working pair"
  [[ "$end" != - ]] || return 0
  heal
  run_printed
  assert_eq "0 $end" "$RC $(in_prd)" "$LABEL: the printed command works"
  sane
}
after new "the first write fails" '{"set": {"0": "fail"}}' old "$P_LIVE" again new/new
assert_eq "TF_STATE_AWS_SECRET_ACCESS_KEY:fail" "$(jq -rs '.[0] | .name + ":" + .mode' "$RUN/state/sets.jsonl")" "flip new, first write fails: it was the secret"
after new "neither write lands" '{"set": {"0": "noop", "1": "noop"}}' old "$P_LIVE" again new/new
after new "the readback fails" '{"fail_get": ["prd:TF_STATE_AWS_ACCESS_KEY_ID:2"]}' unreadable unreadable again new/new
assert_eq 2 "$(sets)" "$LABEL: the repeat wrote nothing"
after new "the second write fails" '{"set": {"1": "fail"}}' mixed "$P_LIVE" rollback old/old
after new "the first write lands and exits non-zero" '{"set": {"0": "landed-rc1"}}' mixed "$P_LIVE" rollback old/old
after new "a half is malformed" "$BAD_AFTER" malformed "$P_NEW" rollback old/old
after new "a half is absent" "$GONE_AFTER" absent unreadable rollback old/old
after new "another writer" "$alien_after" foreign "$P_ALT" none -
assert_eq yes "$(has 'find out who wrote it and keep that pair')" "$LABEL: keeps the other writer's pair"
after old "the first write fails" '{"set": {"0": "fail"}}' new "$P_NEW" again old/old
after old "the readback fails" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:2"]}' unreadable "$P_LIVE" again old/old
after old "the second write fails" '{"set": {"1": "fail"}}' mixed "$P_NEW" again old/old
after old "a half is malformed" "$BAD_AFTER" malformed "$P_LIVE" again old/old
after old "a half is absent" "$GONE_AFTER" absent unreadable again old/old
after old "another writer" "$alien_after" foreign "$P_ALT" none -

for from in new old; do
  if [[ "$from" == new ]]; then args=("${FLIP_NEW[@]}") filter="$RETAINED" want="$NEW_OK"; else args=("${FLIP_OLD[@]}") filter="$FLIPPED" want="$OLD_OK"; fi
  world "flip --from $from, the second write lands and exits non-zero" '{"set": {"1": "landed-rc1"}}' "$filter"
  run "${args[@]}"
  assert_eq "0 $want" "$RC $(last_line)" "$LABEL: the readback decides"
  # The readback makes two calls, so a write that lands on the third one lands after the verdict.
  world "flip --from $from, the second write lands late" '{"set": {"1": "late:3"}}' "$filter"
  run "${args[@]}"
  refused flip-readback
  assert_eq yes "$(has 'prd state=mixed ')" "$LABEL: the verdict is what prd holds at that moment"
  heal
  run_printed
  assert_eq "0 old/old" "$RC $(in_prd)" "$LABEL: the printed command works after the late landing"
  world "flip --from $from, the first write lands late" '{"set": {"0": "late:3"}}' "$filter"
  run "${args[@]}"
  refused flip-readback
  heal
  run_printed
  if [[ "$from" == new ]]; then
    refused live-mixed
    run_printed
  fi
  assert_eq "0 old/old" "$RC $(in_prd)" "$LABEL: the printed commands end on a whole pair"
done
mutant flip-stop 's/^( *)if (store "\$LIVE_CONFIG" .*); then$/\1\2 || true; if true; then/'
world "mutant: second write" '{"set": {"0": "fail"}}' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq "new/old" "$(in_prd)" "mutation: without the stop a failed secret still changes the id, and prd breaks"
pristine
mutant flip-verdict '/^  \[\[ "\$STATE" == "\$from" \]\] \|\| refuse_state after$/d'
world "mutant: verdict" '{"set": {"1": "fail"}}' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq "$NEW_OK old/new" "$(last_line) $(in_prd)" "mutation: without the readback a broken prd reads as flipped"
pristine

echo "--- flip, signals ---"
for sig in INT TERM HUP; do
  for from in new old; do
    if [[ "$from" == new ]]; then args=("${FLIP_NEW[@]}") filter="$RETAINED" want="$NEW_OK new/new"; else args=("${FLIP_OLD[@]}") filter="$FLIPPED" want="$OLD_OK old/old"; fi
    world "flip --from $from, $sig during the first write" "{\"signal\": {\"at\": 0, \"name\": \"$sig\"}}" "$filter"
    run "${args[@]}"
    assert_eq "1 0 $want" "$(rows signals.jsonl true) $RC $(last_line) $(in_prd)" "$LABEL: the run finishes and prints its verdict"
    sane
  done
done
world "flip, TERM during the second write that fails" '{"signal": {"at": 1, "name": "TERM"}, "set": {"1": "fail"}}' "$RETAINED"
run "${FLIP_NEW[@]}"
refused flip-readback
mutant signals "/^  trap '' HUP INT TERM\$/d"
for sig in INT TERM HUP; do
  world "mutant: $sig" "{\"signal\": {\"at\": 0, \"name\": \"$sig\"}}" "$RETAINED"; run "${FLIP_NEW[@]}"
  assert_eq "no no yes" "$([[ "$RC" == 0 ]] && echo yes || echo no) $(has flipped) $(has_line "$WRITING")" "mutation: without the trap $sig ends the run without a verdict"
done
run "${FLIP_NEW[@]}"
assert_eq "yes ${FLIP_OLD[*]}" "$(has reason=live-mixed) $(printed)" "mutation: and the announced repeat still finds the way back"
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
world "the login reaches doppler"; EXTRA_ENV=(DOPPLER_TOKEN=x XDG_RUNTIME_DIR=/x DBUS_SESSION_BUS_ADDRESS=x); run retain "${LIVE_ARGS[@]}"; EXTRA_ENV=()
assert_eq '["DBUS_SESSION_BUS_ADDRESS","DOPPLER_TOKEN","HOME","PATH","XDG_RUNTIME_DIR"]' "$(jq -c '.env - ["_"]' "$RUN/state/doppler.jsonl" | sort -u)" "$LABEL: exactly the login and PATH"

for t in curl doppler; do
  world "$t is missing"
  rm "$RUN/tools/$t"
  run retain "${LIVE_ARGS[@]}"
  assert_eq "2 yes" "$RC $(has_line "error reason=tool-missing name=$t")" "$LABEL: refused by name"
done
mutant no-jq 's|/usr/bin/jq|/usr/bin/jq-is-gone|'
world "jq is missing"; run retain "${LIVE_ARGS[@]}"
assert_eq "2 yes 0" "$RC $(has_line "error reason=tool-missing name=jq-is-gone") $(rows doppler.jsonl true)" "$LABEL: refused by name, before any call"
pristine

mutant argv 's|-K <\(printf .user = "%s:%s".n. "\$PAIR_ID" "\$PAIR_SECRET"\)|--user "$PAIR_ID:$PAIR_SECRET"|'
world "mutant: argv"; run "${CANARY_NEW[@]}"
assert_eq no "$([[ "$(leaks)" == none ]] && echo yes || echo no)" "mutation: a pair on curl's argv is seen by the leak check"
pristine
mutant store-argv 's/printf .%s. "\$3" \| doppler_cli secrets set "\$2"/doppler_cli secrets set "$2=$3"/'
world "mutant: store argv" '' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq "no old/old" "$([[ "$(leaks)" == none ]] && echo yes || echo no) $(in_prd)" "mutation: a value on doppler's argv is refused by the stub and seen by the leak check"
pristine
mutant store-output 's|(secrets set .* --silent) >/dev/null 2>&1|\1|'
world "mutant: store output" '' "$RETAINED"; run "${FLIP_NEW[@]}"
assert_eq no "$([[ "$(leaks)" == none ]] && echo yes || echo no)" "mutation: undiscarded output of a write is seen by the leak check"
pristine
mutant read-stdin 's| </dev/null 2>/dev/null\)"; then| 2>/dev/null)"; then|'
world "mutant: read stdin"; run retain "${LIVE_ARGS[@]}" </etc/hostname
assert_eq no "$([[ "$(rows doppler.jsonl '(.argv[1] != "set") and .stdin != "/dev/null"')" == 0 ]] && echo yes || echo no)" "mutation: a read with the caller's stdin is seen by the stdin check"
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
assert_eq "78 0" "$RC $(sets)" "$LABEL: refused before any write"
sane

echo "--- usage and texts ---"
usage_row() { world "usage: $*"; run "$@"; assert_eq "2 0 0 " "$RC $(rows doppler.jsonl true) $(req true) $ERR" "$LABEL: exit 2, no call, no shell error"; }
usage_row
usage_row bogus
usage_row retain
usage_row retain "" x
usage_row retain --expect-live AAAA1111
usage_row retain --expect-live "$P_LIVE" --expect-live "$P_LIVE"
usage_row retain --expect-live "$P_LIVE" --pair new
usage_row retain --expect-live "$P_LIVE" --print
usage_row canary --pair new
usage_row canary --pair old --expect-key-prefix "$P_NEW"
usage_row flip --expect-staged "$P_NEW"
usage_row flip --from new --expect-staged "$P_NEW"
usage_row flip --from old --expect-live "$P_NEW" --expect-staged "$P_LIVE"
usage_row flip --from tier-a --expect-live "$P_LIVE" --expect-staged "$P_NEW"
world "help"; run --help
assert_eq "0 0 yes yes" "$RC $(rows doppler.jsonl true) $(has 'Valid only before PR C of #14331 merges and before the') $(has 'old token is revoked')" "help: says until when the rollback is valid"
assert_eq "0 0 1" "$(grep -c 'configs logs' "$SCRIPT" || true) $(grep -ciE 'next.*look at|die .*look at' "$SCRIPT" || true) $(grep -c '^# DELETE this file after step O3 of #14331' "$SCRIPT")" "texts: no config log, no \"look at\" a config; the header says when the file goes"

echo "--- parity with the repo ---"
# tf_buckets: one line per cloudflare_r2_bucket block on stdin: its name, or BAD when the name is not a literal.
tf_buckets() {
  awk '
    /^[[:space:]]*resource[[:space:]]+"cloudflare_r2_bucket"/ { if (open) print "BAD"; open = 1; if ($0 !~ /\{[[:space:]]*$/) { print "BAD"; open = 0 }; next }
    open && /^[[:space:]]*name[[:space:]]*=/ { if (match($0, /=[[:space:]]*"[a-z0-9.-]+"[[:space:]]*(#.*)?$/)) { split($0, part, "\""); print part[2] } else print "BAD"; open = 0 }
    open && /^\}/ { print "BAD"; open = 0 }
    END { if (open) print "BAD" }'
}
assert_eq "a-b BAD BAD BAD" "$(printf 'resource "cloudflare_r2_bucket" "%s" {\n%s\n}\n' a '  name = "a-b"' b '  name = var.b' c '  name = "x-${var.c}"' d '  location = "WEUR"' | tf_buckets | tr '\n' ' ' | sed 's/ $//')" "parity: a name that is not a literal is reported"
mapfile -t declared < <(cd "$REPO_ROOT" && git ls-files -z -- '*.tf' | xargs -0 cat | tf_buckets | sort -u)
assert_eq yes "$([[ "${#declared[@]}" -ge 6 ]] && echo yes || echo no)" "parity: the enumeration of Terraform buckets is not empty (${#declared[@]} names)"
listed="$(sed -n '/^readonly PR_READABLE_BUCKET=/,/^readonly EU_BUCKET=/p' "$SCRIPT" | grep -oE '"soleur-[a-z0-9-]+"' | tr -d '"' | sort -u)"
assert_eq "$(printf '%s\n' "${declared[@]}" "$SHARED" | sort -u)" "$listed" "parity: the script lists every bucket that Terraform declares, plus the shared one"
assert_eq "1 1" "$(grep -cF "readonly SOLEUR_HOST=\"https://$HOST\"" "$SCRIPT") $(grep -cF "readonly SOLEUR_EU_HOST=\"https://$EU_HOST\"" "$SCRIPT")" "parity: the endpoint hosts"
for line in 'readonly SOLEUR_HOST=' 'readonly SHARED_BUCKET='; do
  assert_eq "$(grep -F "$line" "$REPO_ROOT/scripts/r2-state-move.sh")" "$(grep -F "$line" "$SCRIPT")" "parity: the line $line equals r2-state-move.sh's"
done
fn() { sed -n '/^http_date_epoch() {/,/^}/p' "$1"; }
assert_eq "$(fn "$REPO_ROOT/scripts/r2-state-move.sh")" "$(fn "$SCRIPT")" "parity: http_date_epoch equals r2-state-move.sh's"

print_results 1511
