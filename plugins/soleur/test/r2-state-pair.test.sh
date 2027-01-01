#!/usr/bin/env bash
# Suite for scripts/r2-state-pair.sh (step O1 of #14331): retain, canary and flip of the Tier-B
# Terraform state key pair. Delete it with the script after step O3.
#
# PROPERTY. The script writes prd only with a pair that R2 accepted in this run, and never over a key of
# which there is no copy; it says `flipped` only when prd holds the wanted pair and `retained` only for a pair
# that R2 accepts, and otherwise prints a next step that works in the state that printed it; it calls a scope
# refused only on a fresh 403 that follows a 200 of the same pair; it writes and deletes nothing in R2 but
# its own scratch key, and nothing at all in the shared bucket with the Tier A pair; and no credential
# reaches argv, disk, stdout or stderr.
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
# SWEEP. The flip rows are the cells of the state tables. The sweep then walks 1188 start states in memory.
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
# The stand-ins below start several thousand times, and `import json` (which imports re) takes longer than the rest of
# one. So a small reader and writer for the suite's own files; the reader evaluates only what jq wrote here.
cat >"$STUBS/mini.py" <<'PY'
from _json import encode_basestring_ascii as text
def loads(s):
    return eval(s, {"__builtins__": {}, "true": True, "false": False, "null": None})
def dumps(o):
    if o is None or o is True or o is False:
        return {None: "null", True: "true", False: "false"}[o]
    if isinstance(o, str):
        return text(o)
    if isinstance(o, dict):
        return "{%s}" % ", ".join("%s: %s" % (text(k), dumps(v)) for k, v in o.items())
    if isinstance(o, (list, tuple)):
        return "[%s]" % ", ".join(map(dumps, o))
    return repr(o)
PY
cat >"$STUBS/fake_doppler.py" <<'PY'
import mini, os, sys, time
STATE = sys.modules["__main__"].STATE
argv = sys.argv[1:]
UPPER, DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "0123456789"

def at(name):
    return os.path.join(STATE, name)

def append(name, obj):
    with open(at(name), "a", encoding="utf-8") as fh:
        fh.write(mini.dumps(obj) + "\n")

def refuse(reason):
    append("refusals.log", {"tool": "doppler", "reason": reason, "argv": argv})
    os._exit(64)
# A crash of the stand-in must not pass for a failed call.
sys.excepthook = lambda *exc: refuse("crash: %r" % (exc[1],))

def load(name):
    with open(at(name), encoding="utf-8") as fh:
        return mini.loads(fh.read())

def save(name, obj):
    with open(at(name), "w", encoding="utf-8") as fh:
        fh.write(mini.dumps(obj))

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

def send_signal(call):
    # Once per world, to the script: the topmost bash above this process. TSTP is sent only when it is
    # ignored, because a stopped script would hang the run; the logged mask says what would have happened.
    want = sc.get("signal", {})
    if want.get("at") != n or want.get("call", "set") != call or os.path.exists(at("signals.jsonl")):
        return
    import re, signal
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
    num = getattr(signal, "SIG" + want["name"])
    with open("/proc/%d/status" % target, encoding="latin-1") as fh:
        mask = int(re.search(r"^SigIgn:\s*([0-9a-f]+)$", fh.read(), re.M).group(1), 16)
    ignored = bool(mask >> (num - 1) & 1)
    append("signals.jsonl", {"name": want["name"], "ignored": ignored})
    if ignored or num != signal.SIGTSTP:
        os.kill(target, num)

if args == ["secrets"] and extra == ["--json", "--only-names"]:
    # fail_names: true (every list) or "config:writes so far" entries. A failing list still prints JSON.
    fail = sc.get("fail_names", [])
    if fail is True or (fail and "%s:%d" % (cfg, n) in fail):
        print(mini.dumps({"ERROR": {}}))
        sys.exit(1)
    # names_raw: an answer with exit 0 that is not the list.
    print(sc["names_raw"] if "names_raw" in sc else mini.dumps({k: {} for k in resolved(cfg)}))
elif len(args) == 3 and args[:2] == ["secrets", "get"] and extra == ["--plain"]:
    name = args[2]
    vals = resolved(cfg)
    if cfg == "prd":
        send_signal("get")
    if "%s:%s:%d" % (cfg, name, n) in sc.get("fail_get", []):
        sys.stderr.write("Doppler Error: synthetic failure\n")
        sys.exit(1)
    if name not in vals:
        sys.stderr.write("Doppler Error: Could not find requested secret: %s\n" % name)
        sys.exit(1)
    print(vals[name])
elif len(args) == 3 and args[:2] == ["secrets", "set"] and extra == ["--silent"]:
    # One name, its value on stdin: any other shape (NAME=value, two names, no value, a trailing newline) is
    # refused. `$(...)` drops a trailing newline, so the script's own readback would not see one.
    name, value = args[2], sys.stdin.read()
    if not name or name[0] not in UPPER or name.strip(UPPER + DIGITS + "_") or not value or value.strip(DIGITS + "abcdef"):
        refuse("set-shape")
    mode = sc.get("set", {}).get(str(n), "ok")
    append("sets.jsonl", {"config": cfg, "name": name, "mode": mode})
    send_signal("set")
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
        stream.write(mini.dumps(resolved(cfg)) + "\n")
    sys.exit(0 if mode in ("ok", "noop") else 1)
else:
    refuse("call")
PY

# --- the fake R2 -------------------------------------------------------------------------------------
cat >"$STUBS/fake_r2.py" <<'PY'
import hashlib, mini, os, sys, time
STATE = sys.modules["__main__"].STATE
argv = sys.argv[1:]

def append(name, obj):
    with open(os.path.join(STATE, name), "a", encoding="utf-8") as fh:
        fh.write(mini.dumps(obj) + "\n")

def refuse(reason):
    append("refusals.log", {"tool": "curl", "reason": reason, "argv": argv})
    os._exit(64)
sys.excepthook = lambda *exc: refuse("crash: %r" % (exc[1],))

with open(os.path.join(STATE, "scenario.json"), encoding="utf-8") as fh:
    sc = mini.loads(fh.read())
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
    prefix, _, fd = opts.get("-K", "").rpartition("/")
    if prefix != "/dev/fd" or not fd.isdigit():
        refuse("config-channel")
    with open(opts["-K"], encoding="utf-8") as fh:
        config = fh.read()
    user = config[8:-2]
    if config != 'user = "%s"\n' % user or '"' in user or "\n" in user:
        refuse("config-shape")
ident = {v: k for k, v in sc["idents"].items()}.get(hashlib.sha256(user.encode()).hexdigest(), "other")
rights = sc["rights"].get(ident, {"read": [], "write": [], "admin": False})

# https://<host>/, https://<host>/<bucket>?list-type=2 or https://<host>/<bucket>/<key>
scheme, _, rest = urls[0].partition("://")
host, slash, path = rest.partition("/")
path, mark, query = path.partition("?")
bucket, _, key = path.partition("/")
bucket, key = bucket or None, key or None
if scheme != "https" or host not in sc["hosts"] or not slash or (mark and (query != "list-type=2" or key or not bucket)):
    refuse("url")
if bucket and bucket.strip("abcdefghijklmnopqrstuvwxyz0123456789-"):
    refuse("url")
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
# Each host knows only the buckets of its own jurisdiction.
if bucket and (host == sc["hosts"][1]) != (bucket == sc["eu_bucket"]):
    status = 404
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
date = ov.get("raw_date", time.strftime("%a, %d %b %Y %H:%M:%S GMT", time.gmtime(time.time() + ov.get("date_offset", 0))))
sys.stdout.write(opts.get("-w", "").replace("\\n", "\n").replace("%{http_code}", "%03d" % status).replace("%header{date}", date))
# rc: a transfer that is cut after the headers exits non-zero with the real status.
sys.exit(ov.get("rc", 0))
PY

# --- the world ---------------------------------------------------------------------------------------
pair_digest() { local d; d="$(printf '%s' "$1:$2" | sha256sum)"; printf '%s' "${d%% *}"; }
D_LIVE="$(pair_digest "$ID_LIVE" "$SEC_LIVE")" D_NEW="$(pair_digest "$ID_NEW" "$SEC_NEW")" D_TIA="$(pair_digest "$ID_TIA" "$SEC_TIA")"
RUN="" RUN_N=0 LABEL="" RC=0 OUT="" ERR="" ARGS="" WANT=""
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
  jq -n --arg host "$HOST" --arg eu "$EU_HOST" --arg eub "$EU" --arg prr "$PRR" --arg sh "$SHARED" --argjson extra "$extra" \
    --arg live "$D_LIVE" --arg new "$D_NEW" --arg tia "$D_TIA" \
    '{hosts: [$host, $eu], eu_bucket: $eub, idents: {live: $live, new: $new, tia: $tia}, overrides: {},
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

# The cap is far above any run on a loaded machine. A run that reaches it is a failure of its own, so that a
# hang never reads as the exit code that a row expects.
RUN_CAP=180
run() {
  assert_fixture_dir "$RUN"
  ARGS="$*"
  RC=0
  (
    cd "$RUN/tmp" || exit 125
    local n
    while IFS= read -r n; do export -n "${n?}" 2>/dev/null || true; done < <(compgen -e)
    export PATH=/usr/bin:/bin HOME="$RUN/home" TMPDIR="$RUN/tmp" R2_STATE_PAIR_TOOLDIR="$RUN/tools" STRAY_VARIABLE=1
    for n in "${EXTRA_ENV[@]}"; do export "${n?}"; done
    # A suite that runs in the background passes an ignored INT on, and a shell cannot undo that.
    exec /usr/bin/env --default-signal /usr/bin/timeout -k 5 "$RUN_CAP" /usr/bin/bash --noprofile --norc "${FLAGS[@]}" "$SUT" "$@"
  ) >"$RUN/out" 2>"$RUN/err" || RC=$?
  OUT="$(cat "$RUN/out")"
  ERR="$(cat "$RUN/err")"
  if [[ "$RC" == 124 || "$RC" == 137 ]]; then
    echo "  FAIL: $LABEL: the run did not end within $RUN_CAP s, so nothing was measured"
    FAIL=$((FAIL + 1))
  fi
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
# held <config> <stem>: whose id and whose secret a config holds, as "old/new". Compared inside jq, so that a
# trailing newline counts.
held() {
  jq -r --arg c "$1" --arg s "$2" --arg il "$ID_LIVE" --arg sl "$SEC_LIVE" --arg in "$ID_NEW" --arg sn "$SEC_NEW" --arg ia "$ID_ALT" --arg sa "$SEC_ALT" \
    '{($il): "old", ($sl): "old", ($in): "new", ($sn): "new", ($ia): "alt", ($sa): "alt"} as $who | .[$c] |
     [.[$s + "_ACCESS_KEY_ID", $s + "_SECRET_ACCESS_KEY"] | if . == null then "absent" else $who[.] // "other" end] | join("/")' "$RUN/state/store.json"
}
in_prd() { held prd TF_STATE_AWS; }
in_copy() { held prd_state_14331 OLD_TF_STATE_AWS; }
scratch_count() { local -a f; shopt -s nullglob; f=("$RUN/state/objects"/*); shopt -u nullglob; echo "${#f[@]}"; }
last_line() { printf '%s' "${OUT##*$'\n'}"; }
has_line() { if [[ $'\n'"$OUT"$'\n' == *$'\n'"$1"$'\n'* ]]; then echo yes; else echo no; fi; }
has() { if [[ "$OUT" == *"$1"* ]]; then echo yes; else echo no; fi; }
# leaks: the places a credential fragment reached, or "none".
refusal() { if [[ -s "$RUN/state/refusals.log" && "$(<"$RUN/state/refusals.log")" == *"$1"* ]]; then echo yes; else echo no; fi; }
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
# advice: the kind of the next step, in one word or two. Exactly one of: repeat (this command, and when to give
# up), run <another command>, mint (the full receiver command, for the new pair or tier-a), stop. Before it
# "correct" when the step starts with a wrong flag; after it what else the text says.
C_SENTENCE='If you ever started `flip --from new`, first run `flip --from old` until it prints `flipped`; if it refuses, stop and report on #14331.'
advice() {
  local k=none p
  p="$(printed)"
  if [[ "$OUT" == *"$RECEIVER"* ]]; then k=mint
  elif [[ "$OUT" == *"$RECEIVER_A"* ]]; then k=mint-tier-a
  elif [[ -n "$p" && "$p" == "$ARGS" ]]; then
    k=repeat
    [[ "$OUT" == *"if it ends the same way twice, stop and report on #14331"* ]] || k="repeat for ever"
  elif [[ -n "$p" ]]; then k="run $p"
  elif [[ "$OUT" == *"stop and report on #14331"* ]]; then k=stop; fi
  [[ "$OUT" != *"$C_SENTENCE"* ]] || k+="-after-rollback"
  if [[ "$OUT" == *"next: nothing was written; correct "* ]]; then k="correct $k" k="${k% none}"; fi
  [[ "$OUT" != *"start no Terraform run"* ]] || k+=" no-terraform"
  [[ "$OUT" != *"secrets delete"* ]] || k+=" DELETE"
  printf '%s' "$k"
}
flip() { if [[ "$1" == new ]]; then WANT="$NEW_OK new/new"; run "${FLIP_NEW[@]}"; else WANT="$OLD_OK old/old"; run "${FLIP_OLD[@]}"; fi; }
RECEIVER="python3 -I scripts/r2-mint-receive.py TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY soleur-infra-privileged prd_state_14331"
RECEIVER_A="${RECEIVER//TF_STATE_AWS/PR_READ_STATE_AWS}"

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
world "instrument: held" '' '.prd.TF_STATE_AWS_SECRET_ACCESS_KEY += "\n"'
assert_eq old/other "$(in_prd)" "instrument: held sees a trailing newline"
"$RUN/tools/doppler" secrets get --plain --project >/dev/null 2>&1 || true
assert_eq yes "$(refusal crash)" "instrument: a crash of a stand-in is a refusal"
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
assert_eq "LIST:$HOST/$SHARED:live" "$(jq -r '.kind + ":" + .host + "/" + .bucket + ":" + .ident' "$RUN/state/requests.jsonl")" "retain: one R2 request, a list of the shared bucket with the live pair"
assert_eq yes "$(jq -n --slurpfile r "$RUN/state/requests.jsonl" --slurpfile d "$RUN/state/doppler.jsonl" 'if ([$r[].t] | max) < ([$d[] | select(.argv | index("prd_state_14331")) | .t] | min) then "yes" else "no" end' -r)" "retain: R2 answers before the staging config is touched"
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
  case "$3" in *unreadable*) assert_eq repeat "$(advice)" "$LABEL: the same command again" ;; *) assert_eq stop "$(advice)" "$LABEL: a plain stop" ;; esac
}
old_copy_row "after a flip" "$FLIPPED" old-copy-differs old/old '' "$P_NEW"
old_copy_row "the copy has another id" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_ACCESS_KEY_ID = $ia' old-copy-differs alt/old
old_copy_row "the copy has another secret" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = $sa' old-copy-differs old/alt
old_copy_row "the copy is malformed" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"' "value-shape name=OLD_TF_STATE_AWS_SECRET_ACCESS_KEY" old/other
assert_eq yes "$(has 'do not delete it')" "$LABEL: says to keep the value"
old_copy_row "the id of the copy is malformed" "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_ACCESS_KEY_ID = "junk"' "value-shape name=OLD_TF_STATE_AWS_ACCESS_KEY_ID" other/old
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
  assert_eq "yes $4 old/old repeat" "$(has 'prd is unchanged') $(sets) $(in_prd) $(advice)" "$LABEL: prd is unchanged, and the same command is printed"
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
mutant retain-readback '/(die|again) "readback name=/d'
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
  assert_eq "run ${FLIP_OLD[*]} no-terraform" "$(advice)" "$LABEL: names the rollback, never the receiver"
  run_printed
  assert_eq "0 old/old" "$RC $(in_prd)" "$LABEL: which repairs prd"
done

# R2 has to accept the live pair before anything is stored: an interrupted flip leaves the old id with the new
# secret, and the prefix alone calls that the old pair.
MIXED='.prd.TF_STATE_AWS_SECRET_ACCESS_KEY = $sn'
retain_r2() { # retain_r2 <label> <scenario> <store filter> <reason> <advice> <copy>
  world "retain, $1" "$2" "$3"
  run retain "${LIVE_ARGS[@]}"
  refused "$4"
  assert_eq "0 $6 $5" "$(sets) $(in_copy) $(advice)" "$LABEL: nothing is stored, and the next step"
  assert_eq yes "$(has 'nothing was written')" "$LABEL: says so"
}
shared_list() { jq -nc --arg k "LIST:$SHARED" --argjson o "$1" '{overrides: {($k): $o}}'; }
retain_r2 "a mixed live pair" '' "$MIXED" pair-refused "stop no-terraform" absent/absent
retain_r2 "a mixed live pair and half a copy" '' "$MIXED"' | .prd_state_14331.OLD_TF_STATE_AWS_ACCESS_KEY_ID = $il' pair-refused "stop no-terraform" old/absent
retain_r2 "a revoked live pair" '{"rights": {"live": {"read": [], "write": []}}}' . pair-refused "stop no-terraform" absent/absent
for o in '{"status": 0}' '{"status": 503}' '{"status": 429}' '{"status": 403, "date_offset": -3600}' '{"status": 403, "raw_date": ""}'; do
  retain_r2 "R2 answers $o" "$(shared_list "$o")" . not-measured repeat absent/absent
done
heal
run_printed
assert_eq "0 $RETAIN_OK old/old" "$RC $(last_line) $(in_copy)" "$LABEL: the same command works later"
mutant retain-r2 '/^  r2_verdict live$/d'
world "mutant: retain R2" '' "$MIXED"; run retain "${LIVE_ARGS[@]}"
assert_eq "$RETAIN_OK old/new" "$(last_line) $(in_copy)" "mutation: without the check a worthless pair reads as retained"
pristine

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
assert_eq "yes 0 correct mint-after-rollback" "$(has inherits) $(req true) $(advice)" "$LABEL: the flags first, then the cause and the mint; the live pair is never sent"
mutant canary-inherited '/must_match "\$stem" "\$PAIR_ID" "\$\{ARG\[--expect-key-prefix\]\}"/d'
world "mutant: inherited" '' "$UNSTAGED"; run "${CANARY_NEW[@]}"
assert_eq yes "$([[ "$(req '.ident == "live"')" -gt 0 ]] && echo yes || echo no)" "mutation: without the prefix check the inherited live pair is probed"
pristine
world "canary new, staged secret malformed" '' '.prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY = "junk"'
run "${CANARY_NEW[@]}"
refused "value-shape name=TF_STATE_AWS_SECRET_ACCESS_KEY config=prd_state_14331"
assert_eq "mint-after-rollback 0" "$(advice) $(req true)" "$LABEL: gives the full receiver command"

for b in "${CLOSED[@]}"; do
  world "canary new, $b opens" "$(jq -nc --arg k "LIST:$b" '{overrides: {($k): {status: 200}}}')"
  run "${CANARY_NEW[@]}"
  refused pair-open
  assert_eq "yes yes" "$(has_line "check=list bucket=$b want=403 got=200 verdict=UNEXPECTED-OPEN") $(has "$C_SENTENCE Then revoke its token, mint the pair again with the right buckets and permission and store it: $RECEIVER")" "$LABEL: verdict, and the rollback comes before the revoke"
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
assert_eq "yes yes mint-after-rollback" "$(has_line "check=list bucket=$SHARED want=200 got=403 verdict=UNEXPECTED-REFUSED") $(has 'A wrong stored secret answers this way too') $(advice)" "$LABEL: verdict, causes and next step"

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
  assert_eq repeat "$(advice)" "$LABEL: the same command again"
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
date_row "408" '{"status": 408}' no-answer 408
date_row "429" '{"status": 429}' no-answer 429
# The edges of the 300 s window. The time between the answer and the check moves a Date towards the past, so
# the two sides on which that could change the verdict have some distance.
date_row "a Date 301 s old" '{"date_offset": -301}' stale-date 403
date_row "a Date 330 s ahead" '{"date_offset": 330}' stale-date 403
for o in -270 299; do
  world "canary, a Date off by $o s" "{\"overrides\": {\"LIST:soleur-cla-evidence\": {\"date_offset\": $o}}}"
  run "${CANARY_NEW[@]}"
  assert_eq "0 canary-ok" "$RC $(last_line)" "$LABEL: is inside the window"
done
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
for code in 408 429; do
  world "canary, create applied but answered $code" "$(jq -nc --arg k "PUT:$PRR" --argjson c "$code" '{overrides: {($k): {status: $c, applied: true}}}')"
  run "${CANARY_NEW[@]}"
  refused not-measured
  assert_eq "1 0 repeat" "$(req '.kind == "DELETE"') $(scratch_count) $(advice)" "$LABEL: the key that may exist is deleted"
done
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
assert_eq "yes 1 0 mint-tier-a" "$(leftover) $(scratch_count) $(req '.kind == "DELETE"') $(advice)" "$LABEL: the key is named, nothing is deleted, and the receiver command is Tier A's"
for code in 503 408 429; do
  world "canary tier-a, create answered $code" "$(jq -nc --arg k "PUT:$PRR" --argjson c "$code" '{overrides: {($k): {status: $c}}}')"
  run "${CANARY_TIA[@]}"
  refused not-measured
  assert_eq "yes yes" "$(has "check=create bucket=$PRR want=403 got=$code verdict=unknown reason=no-answer") $(leftover)" "$LABEL: unknown, and the key that may exist is named"
done
# Tier A is never in prd, so no text for it speaks of a flip.
world "canary tier-a, wrong prefix"
run canary --pair tier-a --expect-key-prefix "$P_ALT"
refused staged-prefix
assert_eq "correct mint-tier-a" "$(advice)" "$LABEL: the flag first"
world "canary tier-a, its secret is malformed" '' '.prd_state_14331.PR_READ_STATE_AWS_SECRET_ACCESS_KEY = "junk"'
run "${CANARY_TIA[@]}"
refused "value-shape name=PR_READ_STATE_AWS_SECRET_ACCESS_KEY config=prd_state_14331"
assert_eq mint-tier-a "$(advice)" "$LABEL: the next step"
world "canary tier-a, rejected" '{"rights": {"tia": {"read": []}}}'
run "${CANARY_TIA[@]}"
refused pair-refused
assert_eq mint-tier-a "$(advice)" "$LABEL: the next step"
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
probes() { jq -r '.kind + ":" + .host + "/" + .bucket + ":" + .ident' "$RUN/state/requests.jsonl" | tr '\n' ' ' | sed 's/ $//'; }
assert_eq "LIST:$HOST/$PRR:new LIST:$HOST/$SHARED:new" "$(probes)" "flip new: lists both open buckets on the default host, with the staged pair"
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
assert_eq "LIST:$HOST/$SHARED:live" "$(probes)" "flip old: lists only the shared bucket, on the default host, with the retained pair"
sane
mutant flip-host 's/^(  r2_list "\$SHARED_BUCKET" 200)$/\1 "$SOLEUR_EU_HOST"/'
world "mutant: flip host" '' "$FLIPPED"; run "${FLIP_OLD[@]}"
assert_eq "1 yes new/new" "$RC $(has "check=list bucket=$SHARED want=200 got=404 verdict=unexpected") $(in_prd)" "mutation: on the EU host the check blames a good pair and blocks the rollback"
pristine
# `$(...)` drops a trailing newline, so the script's own readback cannot see one.
mutant store-newline "s/^(store\(\) \{ printf '%s)'/\1\\\\n'/"
for from in new old; do
  world "mutant: newline, $from" '' "$RETAINED"; flip "$from"
  assert_eq "yes old/old" "$(refusal set-shape) $(in_prd)" "mutation: a flip --from $from that writes a trailing newline is refused by the stand-in"
done
world "mutant: newline, retain"; run retain "${LIVE_ARGS[@]}"
assert_eq "yes absent/absent" "$(refusal set-shape) $(in_copy)" "mutation: a retain that writes a trailing newline is refused by the stand-in"
pristine

echo "--- flip, before the live read ---"
no_write() { assert_eq "0 ${1:-old/old} no" "$(sets) $(in_prd) $(has "writing prd")" "$LABEL: prd is not written"; }
world "flip, wrong live prefix" '' "$RETAINED"
run flip --from new --expect-live "$P_ALT" --expect-staged "$P_NEW"
refused live-prefix
no_write
assert_eq correct "$(advice)" "$LABEL: correct the flag"
mutant flip-live 's/^( *"new old"\)) must_match live .*$/\1 ;;/'
world "mutant: flip live" '' "$RETAINED"; run flip --from new --expect-live "$P_ALT" --expect-staged "$P_NEW"
assert_eq new/new "$(in_prd)" "mutation: without the live prefix check prd is written"
pristine
for from in new old; do
  if [[ "$from" == new ]]; then args=(--from new --expect-live "$P_LIVE") want="correct mint-after-rollback"; else args=(--from old) want=correct; fi
  world "flip --from $from, wrong staged prefix" '' "$RETAINED"
  run flip "${args[@]}" --expect-staged "$P_ALT"
  refused staged-prefix
  no_write
  assert_eq "$want" "$(advice)" "$LABEL: the flag first; a new mint only for the new pair"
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
assert_eq "correct mint-after-rollback" "$(advice)" "$LABEL: the flags first, then the new mint"
mutant flip-inherited 's/^( *)not_staged inherited-live .*$/\1:/'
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
# Both flags equal, although the pair is staged and fine: before a flip and after one.
for filter in "$RETAINED" "$FLIPPED"; do
  world "flip, both flags name the new pair: $filter" '' "$filter"
  was="$(in_prd)"
  run flip --from new --expect-live "$P_NEW" --expect-staged "$P_NEW"
  refused inherited-live
  no_write "$was"
  assert_eq "correct mint-after-rollback" "$(advice)" "$LABEL: the flags first"
  run "${FLIP_NEW[@]}"
  assert_eq "0 $NEW_OK new/new" "$RC $(last_line) $(in_prd)" "$LABEL: the corrected command works"
done

# st <live> <staged new> <copy>: sets FILTER to a store in which each pair is "<id>/<secret>", with old, new, alt,
# junk (not the shape of a key) or absent for a half.
FILTER=""
st() {
  local i=0 h v at_=(prd.TF_STATE_AWS prd_state_14331.TF_STATE_AWS prd_state_14331.OLD_TF_STATE_AWS) pair
  local -A var=([id.old]='$il' [id.new]='$in' [id.alt]='$ia' [sec.old]='$sl' [sec.new]='$sn' [sec.alt]='$sa' [id.junk]='"junk"' [sec.junk]='"junk"')
  FILTER=.
  for pair in "$1" "$2" "$3"; do
    for h in "ACCESS_KEY_ID id.${pair%/*}" "SECRET_ACCESS_KEY sec.${pair#*/}"; do
      v="${h#* }"
      if [[ "$v" == *.absent ]]; then FILTER+=" | del(.${at_[i]}_${h%% *})"; else FILTER+=" | .${at_[i]}_${h%% *} = ${var[$v]}"; fi
    done
    i=$((i + 1))
  done
}
# cell <from> <live> <staged new> <copy> <flipped, or the reason> [advice] [scenario]: one cell of the tables.
cell() {
  st "$2" "$3" "$4"
  world "flip --from $1, prd $2, staged $3, copy $4${7:+, $7}" "${7:-}" "$FILTER"
  flip "$1"
  if [[ "$5" == flipped ]]; then
    assert_eq "0 $WANT" "$RC $(last_line) $(in_prd)" "$LABEL: flipped"
    sane
  else
    refused "$5"
    no_write "${2//junk/other}"
    assert_eq "$6" "$(advice)" "$LABEL: the next step"
  fi
}
for half in ACCESS_KEY_ID SECRET_ACCESS_KEY; do
  if [[ "$half" == ACCESS_KEY_ID ]]; then bad=junk/new gone=absent/new badc=junk/old gonec=absent/old; else bad=new/junk gone=new/absent badc=old/junk gonec=old/absent; fi
  cell new old/old "$bad" old/old "value-shape name=TF_STATE_AWS_$half" mint-after-rollback
  cell new "${gonec/old/new}" "$gone" old/old "absent name=TF_STATE_AWS_$half" mint-after-rollback
  run "${FLIP_OLD[@]}"
  assert_eq "0 $OLD_OK old/old" "$RC $(last_line) $(in_prd)" "$LABEL: the rollback that comes first works"
  cell old new/new new/new "$badc" "value-shape name=OLD_TF_STATE_AWS_$half" "stop no-terraform"
  cell old new/new new/new "$gonec" "absent name=OLD_TF_STATE_AWS_$half" "stop no-terraform"
done
# A damaged staged value after a flip: the mint text sends to the rollback, and that stops.
cell new new/new new/junk old/old "value-shape name=TF_STATE_AWS_SECRET_ACCESS_KEY" mint-after-rollback
run "${FLIP_OLD[@]}"
refused live-not-retained
assert_eq "stop no-terraform" "$(advice)" "$LABEL: then the rollback stops"
for from in new old; do
  for name in TF_STATE_AWS_ACCESS_KEY_ID OLD_TF_STATE_AWS_SECRET_ACCESS_KEY; do
    cell "$from" old/old new/new old/old "unreadable name=$name" repeat "{\"fail_get\": [\"prd_state_14331:$name:0\"]}"
    heal
    run_printed
    assert_eq "0 $WANT" "$RC $(last_line) $(in_prd)" "$LABEL: the same command works later"
  done
done

echo "--- flip, the R2 check ---"
r2_row() { # r2_row <label> <reason> <override of the shared list> <new|old>: in the state in which the flip would write
  local filter="$RETAINED"
  if [[ "$4" == old ]]; then filter="$FLIPPED"; fi
  world "flip --from $4, $1" "$(jq -nc --arg k "LIST:$SHARED" --argjson o "$3" '{overrides: {($k): $o}}')" "$filter"
  flip "$4"
  refused "$2"
  no_write "$(in_prd)"
  assert_eq "yes 0" "$(has 'nothing was written') $(rows doppler.jsonl '.argv | index("prd")')" "$LABEL: says that nothing was written, and prd was not even read"
  local want=repeat
  if [[ "$2" == pair-refused ]]; then
    want=mint-after-rollback
    if [[ "$4" == old ]]; then want="stop no-terraform"; else assert_eq yes "$(has 'A wrong stored secret answers this way too')" "$LABEL: names the stored secret as a cause"; fi
  fi
  assert_eq "$want" "$(advice)" "$LABEL: condemns the pair only on a fresh refusal"
}
for from in new old; do
  r2_row "a fresh 403" pair-refused '{"status": 403}' "$from"
  r2_row "a fresh 401" pair-refused '{"status": 401}' "$from"
  r2_row "a stale 403" not-measured '{"status": 403, "date_offset": -3600}' "$from"
  r2_row "a stale 401" not-measured '{"status": 401, "date_offset": -3600}' "$from"
  r2_row "a 403 without a Date" not-measured '{"status": 403, "raw_date": ""}' "$from"
  r2_row "a 403 with an unreadable Date" not-measured '{"status": 403, "raw_date": "%header{date}"}' "$from"
  r2_row "a 503" not-measured '{"status": 503}' "$from"
  r2_row "a 429" not-measured '{"status": 429}' "$from"
  r2_row "a 408" not-measured '{"status": 408}' "$from"
  r2_row "a 200 that is cut" not-measured '{"rc": 28}' "$from"
  r2_row "a 204" pair-refused '{"status": 204}' "$from"
  r2_row "no answer" not-measured '{"status": 0}' "$from"
  heal
  run_printed
  assert_eq "0 $WANT" "$RC $(last_line) $(in_prd)" "$LABEL: the same command works later"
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

echo "--- flip, before the write ---"
for from in new old; do
  # Whole pairs, then every mixed and every damaged prd in which no half is foreign.
  for live in old/old new/new old/new new/old junk/old old/junk junk/new new/junk junk/junk absent/old old/absent absent/new new/absent absent/absent; do
    cell "$from" "$live" new/new old/old flipped
  done
done
OLD_DEAD='{"rights": {"live": {"read": [], "write": []}}}'
cell new old/new new/new old/old flipped '' "$OLD_DEAD"
cell old old/new new/new old/old pair-refused "stop no-terraform" "$OLD_DEAD"
# A damaged or missing copy does not stop a repair in which every well-formed live half is known.
cell new junk/junk new/new absent/absent flipped
cell new new/junk new/new junk/absent flipped
cell new old/junk new/new old/absent flipped
cell new new/new new/new junk/absent flipped
assert_eq 0 "$(sets)" "$LABEL: without a write"
cell old new/junk new/junk old/old flipped
cell old new/new absent/absent old/old flipped # the limit that the header states

for copy in absent/absent old/absent absent/old; do
  cell new old/old new/new "$copy" not-retained "run retain ${LIVE_ARGS[*]}"
  run_printed
  assert_eq "0 $RETAIN_OK old/old" "$RC $(last_line) $(in_copy)" "$LABEL: retain works"
  run "${FLIP_NEW[@]}"
  assert_eq "0 $NEW_OK new/new" "$RC $(last_line) $(in_prd)" "$LABEL: and then the flip"
done
cell new alt/alt new/new absent/absent not-retained "run retain ${LIVE_ARGS[*]}"
run_printed
refused live-prefix
assert_eq "correct absent/absent" "$(advice) $(in_copy)" "$LABEL: retain stops on the unknown prefix"

# stranger <from> <live> <staged new> <copy> [damaged value]: a well-formed live half that equals no staged value.
stranger() {
  cell "$1" "$2" "$3" "$4" live-not-retained "stop no-terraform"
  assert_eq "yes yes" "$(has_line "prd state=foreign key_prefix=$(jq -r '.prd.TF_STATE_AWS_ACCESS_KEY_ID // "" | if test("^[0-9a-f]{32}$") then .[:8] else "unreadable" end' "$RUN/state/store.json")") $(if [[ -n "${5:-}" ]]; then has "$5, so the pair in prd cannot be recognised"; else has 'find out who wrote it and keep that pair'; fi)" "$LABEL: names the state and ${5:-the other writer}"
}
for from in new old; do
  for live in alt/alt alt/new alt/old new/alt old/alt alt/junk absent/alt; do stranger "$from" "$live" new/new old/old; done
done
for copy in alt/alt old/alt alt/old; do stranger new old/old new/new "$copy"; done
stranger old new/new alt/alt old/old
assert_eq yes "$(has 'a new pair that was replaced in prd_state_14331 looks like this too')" "$LABEL: says what else it can be"
stranger new old/old new/new junk/old "OLD_TF_STATE_AWS_ACCESS_KEY_ID is malformed"
stranger new old/old new/new old/junk "OLD_TF_STATE_AWS_SECRET_ACCESS_KEY is malformed"
stranger new old/old new/new absent/junk "OLD_TF_STATE_AWS_ACCESS_KEY_ID is absent and OLD_TF_STATE_AWS_SECRET_ACCESS_KEY is malformed"
stranger new old/new new/new absent/old "OLD_TF_STATE_AWS_ACCESS_KEY_ID is absent"
stranger new old/new new/new absent/absent "OLD_TF_STATE_AWS_SECRET_ACCESS_KEY is absent"
stranger new old/junk new/new absent/absent "OLD_TF_STATE_AWS_SECRET_ACCESS_KEY is absent"
stranger old new/new junk/new old/old "TF_STATE_AWS_ACCESS_KEY_ID is malformed"
stranger old new/new new/junk old/old "TF_STATE_AWS_SECRET_ACCESS_KEY is malformed"
cell new alt/old new/new old/old live-not-retained "stop no-terraform" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}'
mutant live-alien 's/^( *)\*" foreign" \| /\1/'
world "mutant: third pair" '' "$FLIPPED"' | .prd += {TF_STATE_AWS_ACCESS_KEY_ID: $ia, TF_STATE_AWS_SECRET_ACCESS_KEY: $sa}'; run "${FLIP_OLD[@]}"
assert_eq old/old "$(in_prd)" "mutation: without the refusal a third pair is overwritten"
pristine
mutant half-copy 's/^( *\[\[ -n "\$secret") .*STATE=foreign$/\1 \&\& 1 == 2 ]]; then STATE=foreign/'
world "mutant: half a copy" '' "$RETAINED"' | .prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY = $sa'; run "${FLIP_NEW[@]}"
assert_eq "new/new old/alt" "$(in_prd) $(in_copy)" "mutation: when the id alone counts, the live secret is lost"
pristine

unread_live() { # unread_live <label> <scenario>: refuse, and the same command works later
  local from
  for from in new old; do
    cell "$from" old/old new/new old/old live-unreadable "repeat no-terraform" "$2"
    heal
    run_printed
    assert_eq "0 $WANT" "$RC $(last_line) $(in_prd)" "flip --from $from, $1: the same command works later"
  done
}
unread_live "live secret listed but unreadable" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}'
unread_live "live id not read and the list fails" '{"fail_get": ["prd:TF_STATE_AWS_ACCESS_KEY_ID:0"], "fail_names": ["prd:0"]}'
unread_live "live id not read and the list is an error object" '{"fail_get": ["prd:TF_STATE_AWS_ACCESS_KEY_ID:0"], "names_raw": "{\"error\": {}}"}'
mutant live-unread 's/then STATE=unreadable$/then STATE=mixed/'
world "mutant: live unreadable" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:0"]}' "$FLIPPED"' | .prd.TF_STATE_AWS_SECRET_ACCESS_KEY = $sa'; run "${FLIP_OLD[@]}"
assert_eq old/old "$(in_prd)" "mutation: without the state an unread third secret is overwritten"
pristine

echo "--- flip, the state after the write ---"
alien_after="$(jq -nc --arg i "$ID_ALT" '{touch: {at: 1, prd: {TF_STATE_AWS_ACCESS_KEY_ID: $i}}}')"
BAD_AFTER='{"touch": {"at": 1, "prd": {"TF_STATE_AWS_SECRET_ACCESS_KEY": "junk"}}}'
GONE_AFTER='{"touch": {"at": 1, "prd": {"TF_STATE_AWS_ACCESS_KEY_ID": null}}}'
# after <from> <label> <scenario> <state> <prefix>
after() {
  local filter="$RETAINED" want=repeat
  if [[ "$1" == old ]]; then filter="$FLIPPED"; fi
  world "flip --from $1, then $2" "$3" "$filter"
  flip "$1"
  refused flip-readback
  assert_eq "yes yes no" "$(has_line "$WRITING") $(has_line "prd state=$4 key_prefix=$5") $(has flipped)" "$LABEL: says what prd holds, and no success line"
  if [[ "$4" == foreign ]]; then want=stop; fi
  case "$4" in old | new) ;; *) want+=" no-terraform" ;; esac
  assert_eq "$want" "$(advice)" "$LABEL: the next step"
  assert_eq "$([[ "$4" == unreadable ]] && echo yes || echo no)" "$(has 'the result of the write is not known')" "$LABEL: says so only when the result is not known"
  [[ "$4" != foreign ]] || return 0
  heal
  run_printed
  assert_eq "0 $WANT" "$RC $(last_line) $(in_prd)" "$LABEL: the same command then works"
  sane
}
after new "the first write fails" '{"set": {"0": "fail"}}' old "$P_LIVE"
assert_eq "TF_STATE_AWS_SECRET_ACCESS_KEY:fail" "$(jq -rs '.[0] | .name + ":" + .mode' "$RUN/state/sets.jsonl")" "flip new, first write fails: it was the secret"
after new "neither write lands" '{"set": {"0": "noop", "1": "noop"}}' old "$P_LIVE"
after new "the readback fails" '{"fail_get": ["prd:TF_STATE_AWS_ACCESS_KEY_ID:2"]}' unreadable unreadable
assert_eq 2 "$(sets)" "$LABEL: the repeat wrote nothing"
after new "the second write fails" '{"set": {"1": "fail"}}' mixed "$P_LIVE"
after new "the first write lands and exits non-zero" '{"set": {"0": "landed-rc1"}}' mixed "$P_LIVE"
after new "a half is malformed" "$BAD_AFTER" malformed "$P_NEW"
after new "a half is absent" "$GONE_AFTER" absent unreadable
after new "another writer" "$alien_after" foreign "$P_ALT"
assert_eq yes "$(has 'find out who wrote it and keep that pair')" "$LABEL: keeps the other writer's pair"
after old "the first write fails" '{"set": {"0": "fail"}}' new "$P_NEW"
after old "the readback fails" '{"fail_get": ["prd:TF_STATE_AWS_SECRET_ACCESS_KEY:2"]}' unreadable "$P_LIVE"
after old "the second write fails" '{"set": {"1": "fail"}}' mixed "$P_NEW"
after old "a half is malformed" "$BAD_AFTER" malformed "$P_LIVE"
after old "a half is absent" "$GONE_AFTER" absent unreadable
after old "another writer" "$alien_after" foreign "$P_ALT"

for from in new old; do
  if [[ "$from" == new ]]; then filter="$RETAINED"; else filter="$FLIPPED"; fi
  world "flip --from $from, the second write lands and exits non-zero" '{"set": {"1": "landed-rc1"}}' "$filter"
  flip "$from"
  assert_eq "0 $WANT" "$RC $(last_line) $(in_prd)" "$LABEL: the readback decides"
  # The readback makes two calls, so a write that lands on the third one lands after the verdict.
  for w in 1 0; do
    world "flip --from $from, write $w lands late" "{\"set\": {\"$w\": \"late:3\"}}" "$filter"
    flip "$from"
    refused flip-readback
    assert_eq "$([[ "$w" == 1 ]] && echo "yes repeat no-terraform" || echo "no repeat")" "$(has 'prd state=mixed ') $(advice)" "$LABEL: the verdict is what prd holds at that moment"
    heal
    run_printed
    assert_eq "0 $WANT" "$RC $(last_line) $(in_prd)" "$LABEL: the same command works after the late landing"
  done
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
# Three moments: the first write, the first read of the readback, and a second write that fails. The logged mask
# says whether the script ignores the signal; the outcome says that it does.
sig_world() { world "$1" "{\"signal\": {\"call\": \"$2\", \"at\": $3, \"name\": \"$4\"}${5:-}}" "$6"; }
masks() { jq -rs 'map(.ignored | tostring) | join(",")' "$RUN/state/signals.jsonl"; }
for sig in INT TERM HUP TSTP; do
  for from in new old; do
    if [[ "$from" == new ]]; then filter="$RETAINED"; else filter="$FLIPPED"; fi
    for when in "set 0" "get 2"; do
      sig_world "flip --from $from, $sig at $when" "${when% *}" "${when#* }" "$sig" '' "$filter"
      flip "$from"
      assert_eq "true 0 $WANT" "$(masks) $RC $(last_line) $(in_prd)" "$LABEL: the run finishes and prints its verdict"
      sane
    done
  done
done
sig_world "flip, TERM during the second write that fails" set 1 TERM ', "set": {"1": "fail"}' "$RETAINED"
run "${FLIP_NEW[@]}"
refused flip-readback
# ended <moment> <writing line expected>: a mutant without the protection ends the run without a verdict.
ended() {
  local sig
  for sig in INT TERM HUP TSTP; do
    sig_world "mutant: $sig at $1" "${1% *}" "${1#* }" "$sig" '' "$RETAINED"; run "${FLIP_NEW[@]}"
    if [[ "$sig" == TSTP ]]; then assert_eq false "$(masks)" "mutation: $2 TSTP stops the run"; continue; fi
    assert_eq "false no no yes" "$(masks) $([[ "$RC" == 0 ]] && echo yes || echo no) $(has flipped) $(has_line "$WRITING")" "mutation: $2 $sig ends the run without a verdict"
  done
}
mutant signals "/^  trap '' HUP INT TERM TSTP\$/d"
ended "set 0" "without the trap"
sig_world "mutant: TERM, then the repeat" set 0 TERM '' "$RETAINED"; run "${FLIP_NEW[@]}"
pristine
run "${FLIP_NEW[@]}"
assert_eq "0 $NEW_OK new/new" "$RC $(last_line) $(in_prd)" "mutation: and the announced repeat still repairs prd"
mutant signals-early '/^    store "\$LIVE_CONFIG" .*_ACCESS_KEY_ID/{n; s/$/; trap - HUP INT TERM TSTP/}'
ended "get 2" "when the trap ends before the readback"
pristine

echo "--- sweep ---"
# 1188 start states, with the script's own text: a copy without its last line, and after it a driver that puts
# the store and R2 in memory (the read of a value, config_names, store and r2; the rows above cover the real
# ones) and runs the three commands in every state. Each half of the live pair is old, new, alt (a third
# key), junk, absent or unread, in every combination; the lists below give the staged pairs and the copies.
# In every state and for every command:
#   lost     no well-formed value disappears from the store, but for the limit that the header states
#   scope    a flip writes prd only, retain fills only absent halves of the copy
#   untrue   a success line is true, and R2 accepts the pair that it names
#   success  a flip succeeds exactly when R2 accepts the pair and each live half is known, not usable or absent;
#            retain exactly when prd holds the old pair and the copy holds nothing else
#   advice   a refusal gives a step, and never a delete; a printed command carries this rotation's own prefixes
#   loop     the printed steps end in a success line, a stop, or the same command for an unread value
assert_fixture_dir "$STUBS"
cat >"$STUBS/sweep.sh" <<'SWEEP'
# shellcheck shell=bash disable=SC2154  # the head of this file is the script, and FX_* are the caller's
declare -A S=() CODE=() VALUE=() RESULT=() PROBLEM=() BAD=()
for v in "${!FX_@}"; do VALUE[${v#FX_}]="${!v}" CODE[${!v}]="${v##*_}"; done
CODE[junk]=junk CODE[unread]=unread
readonly LID=prd.TF_STATE_AWS_ACCESS_KEY_ID LSEC=prd.TF_STATE_AWS_SECRET_ACCESS_KEY
readonly NID=prd_state_14331.TF_STATE_AWS_ACCESS_KEY_ID NSEC=prd_state_14331.TF_STATE_AWS_SECRET_ACCESS_KEY
readonly OID=prd_state_14331.OLD_TF_STATE_AWS_ACCESS_KEY_ID OSEC=prd_state_14331.OLD_TF_STATE_AWS_SECRET_ACCESS_KEY
memory_get() { # <name> --plain --project <project> --config <config>
  [[ "$2 $3 $4 $5" == "--plain --project $PROJECT --config" ]] || { printf 'SWEEP: unmodelled call\n' >&2; return 1; }
  local v="${S[$6.$1]:-${S[prd.$1]:-}}"
  [[ -n "$v" && "$v" != unread ]] || return 1
  printf '%s\n' "$v"
}
config_names() {
  local k
  NAMES=OTHER_NAME
  for k in "${!S[@]}"; do if [[ "$k" == prd.* || "$k" == "$1".* ]]; then NAMES+=$'\n'"${k#*.}"; fi; done
}
store() { S[$1.$2]="$3"; }
r2() {
  local id="${CODE[$PAIR_ID]}" secret="${CODE[$PAIR_SECRET]}"
  R_BODY="" R_CODE=403
  TZ=UTC printf -v R_DATE '%(%a, %d %b %Y %H:%M:%S GMT)T' -1
  if [[ "$id" == "$secret" && "$id" != "$SWEEP_DEAD" ]]; then R_CODE=200; fi
}
code() { if [[ -z "${S[$1]:-}" ]]; then REPLY=absent; else REPLY="${CODE[${S[$1]}]}"; fi; }
state_out() { local k; printf 'STATE'; for k in "$LID" "$LSEC" "$NID" "$NSEC" "$OID" "$OSEC"; do code "$k"; printf ' %s' "$REPLY"; done; }
bad() { BAD[$1]=$((${BAD[$1]:-0} + 1)); PROBLEM[$1]="${PROBLEM[$1]:-$2}"; }
# known <live code> <staged code> <copy code>: the half may be overwritten. An absent staged name inherits.
known() { [[ "$1" == junk || "$1" == absent || "$1" == "$3" || "$2" == absent || "$1" == "$2" ]]; }
declare -A ARGS_OF=([new]="flip --from new --expect-live $P_OLD --expect-staged $P_NEW" [old]="flip --from old --expect-staged $P_OLD" [retain]="retain --expect-live $P_OLD")
# visit "<six codes>" <command>: runs it once, checks it, and records "<end> <next state>".
visit() {
  local out rc=0 i k edge="" end after ok=no pair
  local -a c a
  read -r -a c <<<"$1"
  out="$(
    set -e
    trap state_out EXIT
    ARG=() S=() i=0
    for k in "$LID" "$LSEC" "$NID" "$NSEC" "$OID" "$OSEC"; do
      pair=ID; if ((i % 2)); then pair=SEC; fi
      case "${c[i]}" in absent) ;; junk | unread) S[$k]="${c[i]}" ;; *) S[$k]="${VALUE[${pair}_${c[i]}]}" ;; esac
      i=$((i + 1))
    done
    RERUN="$LAUNCH ${ARGS_OF[$2]}"
    MODE=flip
    case "$2" in
      retain) MODE=retain ARG=([--expect-live]="$P_OLD") ;;
      new) ARG=([--from]=new [--expect-live]="$P_OLD" [--expect-staged]="$P_NEW") ;;
      old) ARG=([--from]=old [--expect-staged]="$P_OLD") ;;
    esac
    "mode_$MODE"
  )"; rc=$?
  after="${out##*$'\nSTATE '}" out="${out%$'\nSTATE '*}"
  RUNS=$((RUNS + 1))
  read -r -a a <<<"$after"
  # lost
  for i in 0 1 2 3 4 5; do
    case "${c[i]}" in junk | absent) continue ;; esac
    k=$((i % 2))
    [[ "${a[k]}" == "${c[i]}" || "${a[k + 2]}" == "${c[i]}" || "${a[k + 4]}" == "${c[i]}" ]] || [[ "$2" == old && "${c[k + 2]}" == absent ]] || bad lost "$1 / $2"
  done
  # scope
  if [[ "$2" == retain ]]; then
    [[ "${a[*]:0:4}" == "${c[*]:0:4}" && "${c[4]}" =~ ^(absent|${a[4]})$ && "${c[5]}" =~ ^(absent|${a[5]})$ ]] || bad scope "$1 / $2"
  else [[ "${a[*]:2:4}" == "${c[*]:2:4}" ]] || bad scope "$1 / $2"; fi
  # untrue
  if [[ "$rc" == 0 ]]; then
    end=success
    case "$2 ${out##*$'\n'}" in
      "new flipped key_prefix=$P_NEW readback=equal") [[ "${a[*]:0:2}" == "new new" && "$SWEEP_DEAD" != new ]] || bad untrue "$1 / $2" ;;
      "old flipped key_prefix=$P_OLD readback=equal") [[ "${a[*]:0:2}" == "old old" && "$SWEEP_DEAD" != old ]] || bad untrue "$1 / $2" ;;
      "retain retained key_prefix=$P_OLD readback=equal") [[ "${a[*]:0:2} ${a[*]:4:2}" == "old old old old" && "$SWEEP_DEAD" != old ]] || bad untrue "$1 / $2" ;;
      *) bad untrue "$1 / $2" ;;
    esac
  else
    # advice
    end=none
    case "${out##*next: }" in
      *"secrets delete"*) bad advice "$1 / $2" ;;
      *"$LAUNCH "*)
        for k in new old retain; do if [[ "${out##*"$LAUNCH "}" == "${ARGS_OF[$k]}" ]]; then end=$k; fi; done
        [[ "$end" != none ]] || bad advice "$1 / $2" ;;
      *'first run `flip --from old`'*) end=old ;;
      *"; correct --expect"* | *"report on #14331"* | *"keep that pair"*) end=stop ;;
      *) bad advice "$1 / $2" ;;
    esac
  fi
  # success
  case "$2" in
    new) if [[ "${c[2]/absent/${c[0]}} ${c[3]/absent/${c[1]}}" == "new new" && "$SWEEP_DEAD" != new ]] && known "${c[0]}" "${c[2]}" "${c[4]}" && known "${c[1]}" "${c[3]}" "${c[5]}"; then ok=yes; fi ;;
    old) if [[ "${c[4]} ${c[5]}" == "old old" && "$SWEEP_DEAD" != old && "${c[0]} ${c[1]}" != *unread* ]] && known "${c[0]}" "${c[2]}" "${c[4]}" && known "${c[1]}" "${c[3]}" "${c[5]}"; then ok=yes; fi ;;
    retain) if [[ "${c[0]} ${c[1]}" == "old old" && "$SWEEP_DEAD" != old && "${c[4]} ${c[5]}" =~ ^(old|absent)\ (old|absent)$ ]]; then ok=yes; fi ;;
  esac
  [[ "$ok" == yes && "$rc" == 0 || "$ok" == no && "$rc" != 0 ]] || bad success "$1 / $2"
  RESULT["$1 / $2"]="$end / $after"
}
# walk "<six codes>" <command>
walk() {
  local at="$1 / $2" seen="" to cmd
  while :; do
    [[ -n "${RESULT[$at]:-}" ]] || visit "${at% / *}" "${at##* / }"
    to="${RESULT[$at]}"
    cmd="${to%% / *}"
    case "$cmd" in success | stop | none) return 0 ;; esac
    seen+="|$at|"
    # The same command in the same state is right only for a value that could not be read.
    if [[ "$cmd / ${to#* / }" == "${at##* / } / ${at% / *}" ]]; then [[ "${at% / *}" == *unread* ]] || bad loop "$1 / $2"; return 0; fi
    at="${to#* / } / $cmd"
    if [[ "$seen" == *"|$at|"* ]]; then bad loop "$1 / $2"; return 0; fi
  done
}
set +e
RUNS=0 STATES=0
for l0 in $SWEEP_LIVE_ID; do for l1 in $SWEEP_LIVE; do
  for n in $SWEEP_STAGED; do for o in $SWEEP_COPY; do
    STATES=$((STATES + 1))
    for cmd in new old retain; do walk "$l0 $l1 ${n/\// } ${o/\// }" "$cmd"; done
  done; done
done; done
printf 'states=%s' "$STATES"
for v in lost scope untrue success advice loop; do printf ' %s=%s' "$v" "${BAD[$v]:-0}"; done
printf '\n'
for v in "${!PROBLEM[@]}"; do printf 'first %s: %s\n' "$v" "${PROBLEM[$v]}"; done
SWEEP
# sweep <file> <pair that R2 rejects, or none> <live ids> <live secrets> <staged pairs> <copies>
sweep() {
  assert_fixture_dir "$1"
  { sed '$d; s/doppler_cli secrets get /memory_get /' "$SUT"; cat "$STUBS/sweep.sh"; } >"$1.sh"
  /usr/bin/env -i PATH=/usr/bin:/bin HOME="$RUN/home" R2_STATE_PAIR_TOOLDIR="$RUN/tools" \
    P_OLD="$P_LIVE" P_NEW="$P_NEW" FX_ID_old="$ID_LIVE" FX_SEC_old="$SEC_LIVE" FX_ID_new="$ID_NEW" FX_SEC_new="$SEC_NEW" FX_ID_alt="$ID_ALT" FX_SEC_alt="$SEC_ALT" \
    SWEEP_DEAD="$2" SWEEP_LIVE_ID="$3" SWEEP_LIVE="$4" SWEEP_STAGED="$5" SWEEP_COPY="$6" \
    /usr/bin/timeout -k 5 900 /usr/bin/bash --noprofile --norc -p "$1.sh" retain "${LIVE_ARGS[@]}" >"$1" 2>&1 || printf 'exit %s\n' "$?" >>"$1"
}
world "sweep"
for id in old new alt junk absent unread; do
  sweep "$RUN/sweep-$id" none "$id" "old new alt junk absent unread" "new/new new/junk absent/new absent/absent alt/alt" "old/old old/junk junk/old absent/old absent/absent" &
done
for dead in old new; do sweep "$RUN/sweep-dead-$dead" "$dead" "old new junk absent" "old new junk absent" "new/new new/junk absent/absent" "old/old old/absent absent/absent" & done
wait
SWEEP_OK="lost=0 scope=0 untrue=0 success=0 advice=0 loop=0"
for id in old new alt junk absent unread; do assert_eq "states=150 $SWEEP_OK" "$(cat "$RUN/sweep-$id")" "sweep: prd holds the id '$id', 150 states, three commands"; done
for dead in old new; do assert_eq "states=144 $SWEEP_OK" "$(cat "$RUN/sweep-dead-$dead")" "sweep: R2 rejects the $dead pair, 144 states, three commands"; done
# The sweep sees what it is there for.
sweep_mutant() { # sweep_mutant <label> <sed program> <problem> [live ids]
  mutant "$1" "$2"
  sweep "$RUN/$1" none "${4:-old}" "old alt junk new" new/new "old/old absent/absent"
  assert_eq yes "$(grep -q "^first $3: " "$RUN/$1" && echo yes || echo no)" "mutation: the sweep sees $1 as $3"
  pristine
}
sweep_mutant sweep-foreign 's/^( *)\*" foreign" \| /\1/' lost
sweep_mutant sweep-retain-unproved '/^  r2_verdict live$/d' untrue
sweep_mutant sweep-circle 's/^      stop "\$reason" "\$what; if a value.*$/      die "$reason" "run $LAUNCH retain --expect-live $P_OLD" ;;/' loop
sweep_mutant sweep-refuses-mixed 's/^( *)\*" foreign" \| /\1*" mixed" | *" foreign" | /' success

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
pristine
mutant leaky-id 's/^( *)say "loaded pair=.*$/\1say "loaded ${PAIR_ID:20}"/'
world "part of a key id in an output line"; run "${CANARY_NEW[@]}"
assert_eq "78 SOLEUR_OUTPUT_REFUSED no" "$RC $ERR $(has "${ID_NEW:20}")" "$LABEL: say refuses the line"
mutant leaky-id-unregistered 's/do SECRETS\+=\(/do [[ "$2" == *_SECRET_ACCESS_KEY ]] \&\& SECRETS+=(/'
world "mutant: key id pieces"; run "${CANARY_NEW[@]}"
assert_eq yes "$(has "${ID_NEW:20}")" "mutation: without the pieces of the id, part of it is printed"
pristine
mutant leaky-say "$LEAK"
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
assert_eq "yes yes yes" "$(has 'last line: canary-ok. With --pair new this comes before flip --from new') $(has 'HUP, INT, TERM and TSTP') $(has "--expect-live is always the old pair's")" "help: the canary comes first, the ignored signals, and whose prefix each flag is"
assert_eq "0 0 0 1" "$(grep -c 'secrets delete' "$SCRIPT" || true) $(grep -c 'configs logs' "$SCRIPT" || true) $(grep -ciE 'next.*look at|die .*look at' "$SCRIPT" || true) $(grep -c '^# DELETE this file after step O3 of #14331' "$SCRIPT")" "texts: no delete command, no config log, no \"look at\" a config; the header says when the file goes"

echo "--- parity with the repo ---"
# tf_buckets <file...>: one line per cloudflare_r2_bucket block, "<name> <jurisdiction>", or BAD when either is not
# one literal. Each file is read by itself. A bucket made by a module or by another provider is not seen.
tf_buckets() {
  awk '
    function flush() { if (open) print (names == 1 && !bad) ? name " " (juris == "" ? "default" : juris) : "BAD"; open = 0 }
    function literal(line, part) { if (line !~ /=[[:space:]]*"[a-z0-9.-]+"[[:space:]]*(#.*)?$/) { bad = 1; return "" }; split(line, part, "\""); return part[2] }
    FNR == 1 { flush() }
    /^[[:space:]]*resource[[:space:]]+"cloudflare_r2_bucket"/ { flush(); open = 1; names = 0; juris = ""; bad = ($0 !~ /\{[[:space:]]*$/); next }
    open && /^[[:space:]]*name[[:space:]]*=/ { name = literal($0); names++ }
    open && /^[[:space:]]*jurisdiction[[:space:]]*=/ { juris = literal($0) }
    open && /^\}/ { flush() }
    END { flush() }' "$@"
}
# tf_count <file...>: how many such resources a looser pattern finds, so that a block that awk skips is noticed.
tf_count() { cat -- "$@" | grep -cE '^[^#]*resource[[:space:]]+"?cloudflare_r2_bucket"?[[:space:]]' || true; }
tf_block() { printf 'resource "cloudflare_r2_bucket" "%s" {\n%s\n}\n' "$1" "$2"; }
TF="$SUITE_ROOT/tf"
assert_fixture_dir "$TF"
mkdir -p "$TF"
{ tf_block a '  name = "a-b"'; tf_block b '  name = var.b'; tf_block c '  name = "x-${var.c}"'; tf_block d '  location = "WEUR"'; tf_block e $'  name = "e"\n  jurisdiction = "eu"'; tf_block f $'  name = "f"\n  jurisdiction = var.j'; tf_block g $'  /*\n  name = "known"\n  */\n  name = "g"'; } >"$TF/a.tf"
printf 'resource "cloudflare_r2_bucket" "h" {\n  name = "h"\n}' >"$TF/no-newline.tf"
tf_block i '  name = "i"' >"$TF/z.tf"
assert_eq "a-b default,BAD,BAD,BAD,e eu,BAD,BAD,h default,i default" "$(tf_buckets "$TF"/*.tf | paste -sd,)" "parity: name and jurisdiction per block, a value that is not one literal is reported, and files do not run together"
printf 'resource cloudflare_r2_bucket "u" {\n  name = "u"\n}\n/* x */ resource "cloudflare_r2_bucket" "v" {\n  name = "v"\n}\n' >"$TF/odd.txt"
assert_eq "0 2" "$(tf_buckets "$TF/odd.txt" | wc -l) $(tf_count "$TF/odd.txt")" "parity: a block that the parser skips is still counted"
mapfile -d '' -t tf_files < <(cd "$REPO_ROOT" && git ls-files -z -- '*.tf' | sed -z "s|^|$REPO_ROOT/|")
mapfile -t declared < <(tf_buckets "${tf_files[@]}")
assert_eq yes "$([[ "${#declared[@]}" -ge 6 ]] && echo yes || echo no)" "parity: the enumeration of Terraform buckets is not empty (${#declared[@]} blocks)"
assert_eq "$(tf_count "${tf_files[@]}")" "${#declared[@]}" "parity: every cloudflare_r2_bucket resource was parsed"
listed="$({ sed -n '/^readonly PR_READABLE_BUCKET=/,/^)$/p' "$SCRIPT" | { grep -oE '"soleur-[a-z0-9-]+"' || true; } | sed 's/$/ default/'; sed -n 's/^readonly EU_BUCKET=\(".*"\)$/\1 eu/p' "$SCRIPT"; } | tr -d '"' | sort -u)"
declared_and() { printf '%s\n' "${declared[@]}" "$SHARED default" "$@" | sort -u; }
assert_eq "$(declared_and)" "$listed" "parity: the script lists every bucket that Terraform declares, on its own host, plus the shared one"
assert_fixture_dir "$TF"
tf_block cla_evidence_eu $'  name = "soleur-cla-evidence"\n  jurisdiction = "eu"' >"$TF/second.tf"
assert_eq "soleur-cla-evidence eu" "$(comm -13 <(printf '%s\n' "$listed") <(declared_and "$(tf_buckets "$TF/second.tf")"))" "parity: a second bucket with a known name in the EU jurisdiction is not covered by the list"
assert_eq "1 1" "$(grep -cF "readonly SOLEUR_HOST=\"https://$HOST\"" "$SCRIPT") $(grep -cF "readonly SOLEUR_EU_HOST=\"https://$EU_HOST\"" "$SCRIPT")" "parity: the endpoint hosts"
for line in 'readonly SOLEUR_HOST=' 'readonly SHARED_BUCKET='; do
  assert_eq "$(grep -F "$line" "$REPO_ROOT/scripts/r2-state-move.sh")" "$(grep -F "$line" "$SCRIPT")" "parity: the line $line equals r2-state-move.sh's"
done
fn() { sed -n '/^http_date_epoch() {/,/^}/p' "$1"; }
assert_eq "$(fn "$REPO_ROOT/scripts/r2-state-move.sh")" "$(fn "$SCRIPT")" "parity: http_date_epoch equals r2-state-move.sh's"

print_results 2229
