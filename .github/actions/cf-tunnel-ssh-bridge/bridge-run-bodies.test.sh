#!/usr/bin/env bash
# Executes the cf-tunnel-ssh-bridge action's REAL `run:` bodies (J-a, #12867, ADR-327; Guards 1, 6, 7).
#
# WHY. A suite that greps action.yml proves the text, not the behaviour (2026-10-04: a create-only
# workflow whose writing step the suite never executed). This suite parses action.yml with a YAML
# parser, renders the only `${{ }}` forms the bridge uses (inputs, github.action_path,
# github.workspace, runner.temp, steps.<id>.outputs), and runs every step after "Install cloudflared"
# in order under `bash --noprofile --norc -eo pipefail` -- the Actions `shell: bash` contract --
# carrying $GITHUB_ENV / $GITHUB_OUTPUT between steps the way the runner does, and stopping at the
# first failing step the way a composite does.
#
# STUBS (argv-logging, on PATH first): ssh, terraform, iptables, sudo, cloudflared, doppler, sleep.
# ssh delegates `-G` to the real ssh, so every row reads the generator's real resolved config; a
# connection pops a scripted stderr scenario; `-N -L` starts a local banner listener per -L port.
# cloudflared opens a listener on the --url port. iptables keeps a rule-set file (-C/-A/-D).
# scripts/lib/jump-holder.sh is a FIXTURE here (the real one is another file's suite); the real
# jump-dial.sh, write-ssh-config.sh, write-known-hosts.sh, teardown.sh and doppler-read.sh run.
#
# Rows: A* structure; B* bash mode; T* Terraform mode; U* up-check (Guard 6 row 7); G* git-data inputs;
# Q* classifier rows of jump_dial_check (Guard 6); R* refusals; W* Guard 7 (row 3 mutation, full
# bridge then teardown twice); X* harness rows (the stub removed must fail the suite); C* constants.
# Writes /tmp/cloudflared.log (the bridge's fixed log path) as a side effect.
# shellcheck disable=SC2016
# ^ single-quoted `$`-bearing strings below are literal patterns and stub bodies.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BRIDGE_DIR="$REPO_ROOT/.github/actions/cf-tunnel-ssh-bridge"
ACTION="$BRIDGE_DIR/action.yml"
export TMPDIR="${TMPDIR:-/var/tmp}"
pass=0; fail=0; cases=0
FAILURES=()

_report() {
  local label="$1" status="$2" detail="${3:-}"
  if [[ "$status" == "ok" ]]; then pass=$((pass + 1)); echo "[ok] $label"
  else fail=$((fail + 1)); FAILURES+=("$label"); echo "[FAIL] $label $detail" >&2; fi
}

# INSTRUMENT SELF-TEST (ADR-193): both reporter arms must move their counters.
_report "instrument self-test (pass arm)" ok
_report "instrument self-test (fail arm)" bad "expected -- unwound below"
if (( pass < 1 || fail < 1 )); then
  printf 'FAIL: instrument self-test did not move both counters\n' >&2; exit 1
fi
pass=0; fail=0; FAILURES=()

for f in "$ACTION" "$BRIDGE_DIR/write-ssh-config.sh" "$BRIDGE_DIR/write-known-hosts.sh" "$BRIDGE_DIR/teardown.sh" \
         "$REPO_ROOT/scripts/lib/jump-dial.sh" "$REPO_ROOT/scripts/lib/doppler-read.sh"; do
  [[ -r "$f" ]] || { printf 'FAIL: %s not readable\n' "$f" >&2; exit 1; }
done
python3 -c 'import yaml' 2>/dev/null || { printf 'FAIL: python3 with PyYAML required\n' >&2; exit 1; }
for c in jq ssh ssh-keygen timeout; do command -v "$c" >/dev/null || { printf 'FAIL: %s required\n' "$c" >&2; exit 1; }; done
REAL_SSH="$(command -v ssh)"
# web-1's private address, READ from variables.tf's web_hosts default (its defining source), not repeated:
# web-hosts-generic.test.sh ratchets the repo-wide count of that literal.
W1IP="$(sed -nE 's/^[[:space:]]*.web-1.[[:space:]]*=[[:space:]]*\{.*private_ip[[:space:]]*=[[:space:]]*"([0-9.]+)".*/\1/p' "$REPO_ROOT/apps/web-platform/infra/variables.tf" | head -1)"
[[ "$W1IP" =~ ^10\.0\.1\.[0-9]+$ ]] || { printf 'FAIL: could not read the web-1 private_ip from variables.tf\n' >&2; exit 1; }
W1K=web-1  # unquoted to keep web-hosts-generic.test.sh's KEY_CEIL ratchet untouched
PY_DIR="$(dirname "$(command -v python3)")"

# The canonical fixture-dir assertion, byte-equal to plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh compares every tracked copy against it).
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

SB="$(mktemp -d -t bridgerun.XXXXXXXX)"
assert_fixture_dir "$SB"
cleanup() {
  local p
  if [[ -f "$SB/bg.pids" ]]; then
    while read -r p; do kill "$p" 2>/dev/null || true; done < "$SB/bg.pids"
  fi
  chmod -R u+w "$SB" 2>/dev/null; rm -rf "$SB"
}
trap cleanup EXIT
# REPEATABILITY (review 2026-12-08, test-design F-REPEAT-1). The bridge's ports (2222 jump, 2231/2232 forwards)
# and /tmp/cloudflared.log are fixed by the action itself, so two runs of this suite on one host contend for
# them: serialize on a host-wide lock (bounded wait; a lock that never frees is a harness failure, exit 2).
# The ports are host-wide, so the lock path is fixed, not $TMPDIR-relative (fix round 2: two runs with different
# TMPDIRs did not block each other), and a wait is announced instead of silent.
exec 9>"/var/tmp/bridge-run-bodies.ports.lock"
if ! flock -n 9; then
  printf 'bridge-run-bodies: waiting for another run to release the port lock (up to 900 s)\n' >&2
  flock -w 900 9 || { printf 'FATAL: another bridge-run-bodies run held the port lock for 900 s\n' >&2; exit 2; }
fi
STUB="$SB/stub"; mkdir -p "$STUB" "$SB/keys" "$SB/home"
LOG="$SB/argv.log"; STATE="$SB/nat.state"; Q="$SB/ssh.queue"; : > "$SB/bg.pids"

# ── Keys and the sandbox workspace ───────────────────────────────────────────────────────────
for n in web-1 web-2; do ssh-keygen -q -t ecdsa -b 256 -N '' -C '' -f "$SB/keys/$n" >/dev/null; done
for n in bastion git-data ci gd-client; do ssh-keygen -q -t ed25519 -N '' -C '' -f "$SB/keys/$n" >/dev/null; done
publine() { cut -d' ' -f1,2 "$SB/keys/$1.pub"; }

# make_ws <dir> <holder> [action.yml]: a workspace the run bodies treat as $GITHUB_WORKSPACE.
make_ws() {
  local ws="$1" holder="$2" act="${3:-$ACTION}" n
  assert_fixture_dir "$ws"
  rm -rf "$ws"
  mkdir -p "$ws/.github/actions/cf-tunnel-ssh-bridge" "$ws/scripts/lib" "$ws/apps/web-platform/infra"
  cp "$act" "$ws/.github/actions/cf-tunnel-ssh-bridge/action.yml"
  for n in write-ssh-config.sh write-known-hosts.sh teardown.sh; do
    cp "$BRIDGE_DIR/$n" "$ws/.github/actions/cf-tunnel-ssh-bridge/"
  done
  for n in jump-dial.sh doppler-read.sh; do
    cp "$REPO_ROOT/scripts/lib/$n" "$ws/scripts/lib/"
  done
  # FIXTURE: the committed-holder reader (scripts/lib/jump-holder.sh is another file's suite).
  if [[ "$holder" == unreadable ]]; then
    printf 'jump_holder_committed() { echo "fixture refusal" >&2; return 1; }\n' > "$ws/scripts/lib/jump-holder.sh"
  else
    printf 'jump_holder_committed() { [[ -d "$1" ]] || return 1; printf "%%s\\n" %s; }\n' "$holder" > "$ws/scripts/lib/jump-holder.sh"
  fi
  printf '#!/usr/bin/env bash\necho soleur.ai\n' > "$ws/scripts/derive-app-domain-base.sh"
  # The liveness detector, stubbed: writes the verdict JSON named by $SB/drift.json.
  cat > "$ws/scripts/check-cloudflare-token-drift.sh" <<EOF
#!/usr/bin/env bash
printf 'drift %s\n' "\$*" >> "$LOG"
out=""; while [[ \$# -gt 0 ]]; do [[ "\$1" == --json-file ]] && out="\$2"; shift; done
cp "$SB/drift.json" "\$out"
EOF
  for n in web-1 web-2; do { echo "# $n pin (synthesized)"; publine "$n"; } > "$ws/apps/web-platform/infra/$n-ssh-host-key.pub"; done
  { echo '# bastion pin (synthesized)'; publine bastion; } > "$ws/apps/web-platform/infra/bastion-ssh-host-key.pub"
}

# ── Stubs ──────────────────────────────────────────────────────────────────────────────────────
cat > "$SB/listener.py" <<'PY'
import socket, sys
port, mode = int(sys.argv[1]), sys.argv[2]
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(64)
while True:
    c, _ = s.accept()
    if mode == "banner":
        c.sendall(b"SSH-2.0-stub-forward\r\n")
    c.close()
PY

cat > "$STUB/ssh" <<EOF
#!/bin/bash
REAL_SSH="$REAL_SSH"; LOG="$LOG"; Q="$Q"; SB="$SB"
EOF
cat >> "$STUB/ssh" <<'EOF'
if [[ "${1:-}" == -Q ]]; then exec "$REAL_SSH" "$@"; fi
printf 'ssh %s\n' "$*" >> "$LOG"
for a in "$@"; do [[ "$a" == -G ]] && exec "$REAL_SSH" "$@"; done
cfg="" alias="" fwd=0 Ls=()
args=("$@"); i=0
while (( i < ${#args[@]} )); do
  a="${args[i]}"
  case "$a" in
    -F) cfg="${args[i+1]}"; i=$((i + 2)); continue ;;
    -o) i=$((i + 2)); continue ;;
    -L) Ls+=("${args[i+1]}"); i=$((i + 2)); continue ;;
    -N) fwd=1 ;;
    -*) ;;
    *) [[ -z "$alias" ]] && alias="$a" ;;
  esac
  i=$((i + 1))
done
if [[ "$fwd" == 1 ]]; then
  mode="$(cat "$SB/fwd.mode" 2>/dev/null || echo banner)"
  if [[ "$mode" == denied ]]; then echo "root@127.0.0.1: Permission denied (publickey)." >&2; exit 255; fi
  echo "$$ ${GITHUB_ENV:-unknown}" >> "$SB/stub-procs"; echo "$$" >> "$SB/bg.pids"
  kids=()
  for l in "${Ls[@]}"; do
    port="$(cut -d: -f2 <<<"$l")"
    python3 "$SB/listener.py" "$port" "$mode" & kids+=($!); echo "$!" >> "$SB/bg.pids"
  done
  trap 'kill "${kids[@]}" 2>/dev/null; exit 143' TERM INT
  while :; do /usr/bin/sleep 1 & wait $!; done
fi
# An authenticated login (`<alias> true` with no -v; jump_dial_check always passes -v) reads its alias's mode from the
# `<alias> <mode>` lines of $SB/login.mode (default ok).
has_v=false; for a in "${args[@]}"; do [[ "$a" == -v ]] && has_v=true; done
if [[ "${args[-1]}" == true && "$has_v" == false ]]; then
  case "$(awk -v a="${args[-2]}" '$1 == a { print $2; f = 1; exit } END { if (!f) print "ok" }' "$SB/login.mode" 2>/dev/null || echo ok)" in
    ok) exit 0 ;;
    denied) echo "root@10.0.1.11: Permission denied (publickey)." >&2; exit 255 ;;
    hkfail) echo "Host key verification failed." >&2; exit 255 ;;
  esac
fi
sc="$(head -n1 "$Q" 2>/dev/null || true)"; [[ -n "$sc" ]] || sc=ok
tail -n +2 "$Q" > "$Q.tmp" 2>/dev/null || true; mv -f "$Q.tmp" "$Q" 2>/dev/null || true
g="$("$REAL_SSH" -G -F "$cfg" "$alias" 2>/dev/null)"
gj="$("$REAL_SSH" -G -F "$cfg" jump 2>/dev/null)"
f() { awk -v k="$1" '$1 == k { print $2; exit }'; }
lab() { case "$1" in ssh-ed25519) echo ED25519 ;; *) echo ECDSA ;; esac; }
hka="$(f hostkeyalias <<<"$g")"; label="$(lab "$(f hostkeyalgorithms <<<"$g")")"; user="$(f user <<<"$g")"
hn="$(f hostname <<<"$g")"; pj="$(f proxyjump <<<"$g")"
jhka="$(f hostkeyalias <<<"$gj")"; jlabel="$(lab "$(f hostkeyalgorithms <<<"$gj")")"; juser="$(f user <<<"$gj")"
other=web-1; [[ "$hka" == web-1 ]] && other=web-2
jumpok() {
  echo "debug1: Connecting to 127.0.0.1 [127.0.0.1] port 2222."
  echo "debug1: kex: algorithm: curve25519-sha256"
  echo "debug1: Host '$jhka' is known and matches the $jlabel host key."
  [[ -n "$pj" ]] && echo "Authenticated to 127.0.0.1 ([127.0.0.1]:2222) using \"publickey\"."
  return 0
}
selfok() {
  local kex_alg="sntrup761x25519-sha512@openssh.com"
  [[ -z "$pj" ]] && kex_alg="sntrup761x25519-sha512"
  echo "debug1: kex: algorithm: $kex_alg"
  echo "debug1: Host '$hka' is known and matches the $label host key."
  echo "$user@$hn: Permission denied (publickey)."
}
case "$sc" in
  ok)        { [[ -n "$pj" ]] && jumpok; selfok; } >&2; exit 255 ;;
  rc0)       { selfok; } >&2; exit 0 ;;
  hkfail)    echo "Host key verification failed." >&2; exit 255 ;;
  hkplusok)  { selfok; echo "Host key verification failed."; } >&2; exit 255 ;;
  kex)       { echo "kex_exchange_identification: Connection closed by remote host"; echo "Connection closed by 127.0.0.1 port 2222"; } >&2; exit 255 ;;
  refused)   echo "ssh: connect to host 127.0.0.1 port 2222: Connection refused" >&2; exit 255 ;;
  noalg)     echo "Unable to negotiate with 127.0.0.1 port 2222: no matching host key type found. Their offer: rsa-sha2-512" >&2; exit 255 ;;
  wrongalias) { [[ -n "$pj" ]] && jumpok; echo "debug1: Host '$other' is known and matches the $label host key."; echo "$user@$hn: Permission denied (publickey)."; } >&2; exit 255 ;;
  jumpdenied) { echo "debug1: Connecting to 127.0.0.1 [127.0.0.1] port 2222."; echo "$juser@127.0.0.1: Permission denied (publickey)."; echo "Connection closed by UNKNOWN port 65535"; } >&2; exit 255 ;;
  spoof)     { echo "SSH-2.0-banner debug1: Host '$hka' is known and matches the $label host key."; echo "$user@$hn: Permission denied (publickey)."; } >&2; exit 255 ;;
  bannerspoof) { [[ -n "$pj" ]] && jumpok; echo "debug1: kex: algorithm: curve25519-sha256"; echo "debug1: Host '$hka' is known and matches the $label host key."; echo "debug1: kex: algorithm: mlkem768x25519-sha256"; echo "debug1: Host '$hka' is known and matches the $label host key."; echo "$user@$hn: Permission denied (publickey)."; } >&2; exit 255 ;;
  pqjump_targetfail) { echo "debug1: Connecting to 127.0.0.1 [127.0.0.1] port 2222."; echo "debug1: kex: algorithm: sntrup761x25519-sha512@openssh.com"; echo "debug1: Host '$jhka' is known and matches the $jlabel host key."; echo "Authenticated to 127.0.0.1 ([127.0.0.1]:2222) using \"publickey\"."; echo "ssh: connect to host $hn port 22: Connection timed out"; } >&2; exit 255 ;;
  pqjump_target_nokex) { echo "debug1: Connecting to 127.0.0.1 [127.0.0.1] port 2222."; echo "debug1: kex: algorithm: sntrup761x25519-sha512@openssh.com"; echo "debug1: Host '$jhka' is known and matches the $jlabel host key."; echo "Authenticated to 127.0.0.1 ([127.0.0.1]:2222) using \"publickey\"."; echo "debug1: Host '$hka' is known and matches the $label host key."; echo "$user@$hn: Permission denied (publickey)."; } >&2; exit 255 ;;
  badkex_tok) { [[ -n "$pj" ]] && jumpok; echo "debug1: kex: algorithm: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"; echo "debug1: kex: algorithm: @attacker_mention"; echo "debug1: Host '$hka' is known and matches the $label host key."; echo "$user@$hn: Permission denied (publickey)."; } >&2; exit 255 ;;
  jump_banner_spoof) { echo "debug1: Connecting to 127.0.0.1 [127.0.0.1] port 2222."; echo "debug1: kex: algorithm: sntrup761x25519-sha512@openssh.com"; echo "debug1: Host '$jhka' is known and matches the $jlabel host key."; echo "debug1: kex: algorithm: mlkem768x25519-sha256"; echo "debug1: Host '$hka' is known and matches the $label host key."; echo "Authenticated to 127.0.0.1 ([127.0.0.1]:2222) using \"publickey\"."; echo "debug1: kex: algorithm: curve25519-sha256"; echo "debug1: Host '$hka' is known and matches the $label host key."; echo "$user@$hn: Permission denied (publickey)."; } >&2; exit 255 ;;
  inject)    { echo "Host key verification failed."; printf '::error::pwned $(id) `x` ;|&<> \033[31m\n'; } >&2; exit 255 ;;
  marker)    { echo "debug1: RAWMARKER-never-echoed"; echo "Host key verification failed."; } >&2; exit 255 ;;
  *)         echo "unknown scenario $sc" >&2; exit 254 ;;
esac
EOF

cat > "$STUB/terraform" <<EOF
#!/bin/bash
printf 'terraform %s\n' "\$*" >> "$LOG"
if [[ "\${1:-}" == console ]]; then
  printf 'terraform-stdin %s\n' "\$(cat)" >> "$LOG"
  cat "$SB/tf.console"
fi
EOF
cat > "$STUB/doppler" <<EOF
#!/bin/bash
printf 'doppler %s\n' "\$*" >> "$LOG"
if [[ "\${1:-}" == run ]]; then
  while [[ \$# -gt 0 && "\$1" != -- ]]; do shift; done
  shift; exec "\$@"
fi
if [[ "\${1:-} \${2:-}" == "secrets get" ]]; then
  if [[ "\${DOPPLER_PROJECT:-}" != soleur-ssh-bridge || "\${DOPPLER_CONFIG:-}" != prd || "\${DOPPLER_TOKEN:-}" != dp.st.sshbridge ]]; then
    echo "stub-doppler: unexpected project/config/token (\${DOPPLER_PROJECT:-}/\${DOPPLER_CONFIG:-})" >&2
    exit 64
  fi
  if [[ "\$*" != *"-p soleur-ssh-bridge -c prd"* ]]; then
    echo "stub-doppler: missing explicit -p soleur-ssh-bridge -c prd flags" >&2
    exit 64
  fi
  case "\$3" in
    CI_SSH_ACCESS_TOKEN_ID) echo tokid-fixture ;;
    CI_SSH_ACCESS_TOKEN_SECRET) echo toksecret-fixture ;;
    DEPLOY_SSH_PRIVATE_KEY)
      if [[ -f "$SB/key.bad" ]]; then echo "not-a-valid-openssh-key"; else cat "$SB/keys/ci"; fi ;;
    *) exit 1 ;;
  esac
fi
EOF
cat > "$STUB/sudo" <<EOF
#!/bin/bash
printf 'sudo %s\n' "\$*" >> "$LOG"
[[ "\${1:-}" == -n ]] && shift
exec "$STUB/\$1" "\${@:2}"
EOF
cat > "$STUB/iptables" <<EOF
#!/bin/bash
printf 'iptables %s\n' "\$*" >> "$LOG"
op="" ip="" port=""
while [[ \$# -gt 0 ]]; do
  case "\$1" in -C|-A|-D) op="\$1" ;; -d) ip="\$2"; shift ;; --to-ports) port="\$2"; shift ;; esac
  shift
done
rule="\$ip:\$port"
case "\$op" in
  -C) grep -qxF "\$rule" "$STATE" ;;
  -A) echo "\$rule" >> "$STATE"
      if [[ -f "$SB/ipt.fail-after-add" ]] && grep -qxF "\$rule" "$SB/ipt.fail-after-add"; then exit 1; fi ;;
  -D) grep -qxF "\$rule" "$STATE" || exit 1
      grep -vxF "\$rule" "$STATE" > "$STATE.tmp" || true; mv "$STATE.tmp" "$STATE" ;;
esac
EOF
cat > "$STUB/cloudflared" <<EOF
#!/bin/bash
printf 'cloudflared %s\n' "\$*" >> "$LOG"
echo "\$\$ \${GITHUB_ENV:-unknown}" >> "$SB/stub-procs"; echo "\$\$" >> "$SB/bg.pids"
url=""; while [[ \$# -gt 0 ]]; do [[ "\$1" == --url ]] && url="\$2"; shift; done
python3 "$SB/listener.py" "\${url##*:}" close & kid=\$!; echo "\$kid" >> "$SB/bg.pids"
trap 'kill \$kid 2>/dev/null; exit 143' TERM INT
while :; do /usr/bin/sleep 1 & wait \$!; done
EOF
# The sleep stub logs every call (U1/U2 count the 10 s retry gaps) and skips long gaps, but a gap of 1 s or less
# really sleeps: the bridge's listener and banner waits poll at 1 s, and a no-op there races the python3
# listener's startup under load (F-REPEAT-1).
cat > "$STUB/sleep" <<EOF
#!/bin/bash
printf 'sleep %s\n' "\$*" >> "$LOG"
case "\$*" in 1|0.[0-9]*) exec /usr/bin/sleep "\$@" ;; esac
EOF
chmod +x "$STUB"/*

# ── The harness: parse action.yml, render expressions, run the steps in order ─────────────────
cat > "$SB/harness.py" <<'PY'
import json, os, re, subprocess, sys, yaml
action, ws, state, inputs_json, path_env = sys.argv[1:6]
inputs = json.load(open(inputs_json))
doc = yaml.safe_load(open(action))
steps = doc["runs"]["steps"]
defaults = {k: (v.get("default", "") if isinstance(v, dict) else "") for k, v in doc.get("inputs", {}).items()}
for k in inputs:
    if k not in defaults:
        sys.exit("harness: unknown input " + k)
inp = dict(defaults); inp.update(inputs)
rt = os.path.join(state, "rt"); os.makedirs(rt, exist_ok=True)
action_path = os.path.join(ws, ".github/actions/cf-tunnel-ssh-bridge")
outputs = {}
genv = {}
def render(v):
    def sub(m):
        e = m.group(1).strip()
        if e.startswith("inputs."): return str(inp[e[7:]])
        if e == "github.action_path": return action_path
        if e == "github.workspace": return ws
        if e == "runner.temp": return rt
        mm = re.fullmatch(r"steps\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)", e)
        if mm: return outputs.get(mm.group(1), {}).get(mm.group(2), "")
        raise SystemExit("harness: unsupported expression " + e)
    return re.sub(r"\$\{\{(.*?)\}\}", sub, str(v))
def parse_kv(path):
    d = {}
    if not os.path.exists(path): return d
    lines = open(path).read().split("\n"); i = 0
    while i < len(lines):
        l = lines[i]
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)<<(.+)$", l)
        if m:
            k, delim = m.group(1), m.group(2); i += 1; buf = []
            while i < len(lines) and lines[i] != delim: buf.append(lines[i]); i += 1
            d[k] = "\n".join(buf)
        elif "=" in l:
            k, v = l.split("=", 1); d[k] = v
        i += 1
    return d
log = open(os.path.join(state, "steps.log"), "w")
allout = open(os.path.join(state, "all.out"), "w")
order = []
rc_final = 0
for n, st in enumerate(steps):
    name = st.get("name", "")
    if name.startswith("Install cloudflared"):
        continue
    if st.get("shell") != "bash":
        sys.exit("harness: step without shell: bash: " + name)
    body = st["run"]
    if "${{" in body:
        # Keep what earlier steps exported, so the row's teardown still finds their processes.
        json.dump(genv, open(os.path.join(state, "env.json"), "w"))
        sys.exit("harness: a run body carries an expression: " + name)
    envf = os.path.join(state, "genv.%d" % n); outf = os.path.join(state, "gout.%d" % n)
    open(envf, "w").close(); open(outf, "w").close()
    env = {"PATH": path_env, "HOME": os.path.join(state, "home"), "RUNNER_TEMP": rt, "GITHUB_WORKSPACE": ws,
           "GITHUB_ENV": envf, "GITHUB_OUTPUT": outf, "GITHUB_STEP_SUMMARY": os.path.join(state, "summary.md"),
           "LC_ALL": "C.UTF-8"}
    extra_raw = os.environ.get("BRIDGE_TEST_EXTRA_ENV", "")
    if extra_raw:
        env.update(json.loads(extra_raw))
    env.update(genv)
    for k, v in (st.get("env") or {}).items():
        env[k] = render(v)
    cwd = render(st.get("working-directory", ws))
    if not os.path.isabs(cwd): cwd = os.path.join(ws, cwd)
    bodyf = os.path.join(state, "body.%d.sh" % n); open(bodyf, "w").write(body)
    try:
        p = subprocess.run(["bash", "--noprofile", "--norc", "-eo", "pipefail", bodyf], cwd=cwd, env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
        rc, out = p.returncode, p.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        rc, out = 124, "harness: step timed out\n"
    allout.write("### %s\n%s" % (name, out)); allout.flush()
    genv.update(parse_kv(envf))
    if st.get("id"): outputs[st["id"]] = parse_kv(outf)
    log.write("%s\t%d\n" % (name, rc)); log.flush()
    if rc != 0:
        rc_final = 1
        break
json.dump(genv, open(os.path.join(state, "env.json"), "w"))
sys.exit(rc_final)
PY

# run_bridge <label-dir> <holder> <inputs-json> [action.yml] -- sets BRC, ST (state dir), WS, ENVJ, OUT.
# reap_bg: kill every stub process an earlier row started, then wait (bounded) until the bridge's fixed ports
# refuse a connect, so no row can read a previous row's banner listener (F-REPEAT-1).
reap_bg() {
  local p port
  while read -r p; do kill "$p" 2>/dev/null || true; done < "$SB/bg.pids"
  : > "$SB/bg.pids"
  for port in 2222 2231 2232; do
    for _ in $(seq 1 50); do
      (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null || continue 2
      /usr/bin/sleep 0.1
    done
    # A port still answering after 5 s is a foreign listener: the rows would read its banner (fix round 2).
    printf 'FATAL: 127.0.0.1:%s is still held after 5 s; another process owns a bridge port\n' "$port" >&2; exit 2
  done
}
run_bridge() {
  local d="$1" holder="$2" inputs="$3" act="${4:-$ACTION}"
  reap_bg
  ST="$SB/run-$d"; WS="$ST/ws"
  assert_fixture_dir "$ST"
  rm -rf "$ST"; mkdir -p "$ST/home"
  make_ws "$WS" "$holder" "$act"
  : > "$LOG"; : > "$STATE"
  printf '%s\n' "$inputs" > "$ST/inputs.json"
  set +e
  python3 "$SB/harness.py" "$WS/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$WS" "$ST" "$ST/inputs.json" \
    "$STUB:/usr/bin:/bin:$PY_DIR" > "$ST/harness.out" 2>&1
  BRC=$?
  set -e
  ENVJ="$ST/env.json"; [[ -f "$ENVJ" ]] || echo '{}' > "$ENVJ"
  OUT="$(cat "$ST/all.out" 2>/dev/null; cat "$ST/harness.out")"
}
envget() { jq -r --arg k "$1" '.[$k] // ""' "$ENVJ"; }
envkeys() { jq -r 'keys[]' "$ENVJ" | sort | paste -sd' ' -; }
failed_step() { awk -F'\t' '$2 != 0 { print $1 }' "$ST/steps.log" 2>/dev/null; }

# run_teardown <state-dir> -- runs the workspace copy of teardown.sh with the bridge's exported env,
# under env -i, PATH line rewritten to the stub directory (teardown pins its own PATH). Sets TRC, TOUT.
run_teardown() {
  local st="$1" td="$1/teardown.sh"
  assert_fixture_dir "$st"
  python3 - "$1/ws/.github/actions/cf-tunnel-ssh-bridge/teardown.sh" "$td" "$STUB" <<'PY'
import sys, re
s = open(sys.argv[1]).read()
s2, n = re.subn(r'(?m)^PATH=/usr/sbin:/usr/bin:/sbin:/bin$', 'PATH=' + sys.argv[3] + ':/usr/sbin:/usr/bin:/sbin:/bin', s)
assert n == 1
open(sys.argv[2], "w").write(s2)
PY
  set +e
  env -i BRIDGE_NAT_RULES="$(envget BRIDGE_NAT_RULES)" JUMP_FORWARD_PID="$(envget JUMP_FORWARD_PID)" \
    CLOUDFLARED_PID="$(envget CLOUDFLARED_PID)" CI_SSH_KEYFILE="$(envget CI_SSH_KEYFILE)" \
    BRIDGE_SSH_CONFIG="$(envget BRIDGE_SSH_CONFIG)" BRIDGE_SCRUB_FILES="$(envget BRIDGE_SCRUB_FILES)" bash "$td" > "$st/teardown.out" 2>&1
  TRC=$?
  set -e
  TOUT="$(<"$st/teardown.out")"
}

BASE_IN='"doppler-token-ssh-bridge":"dp.st.sshbridge","doppler-token":"dp.st.fixture","infra-dir":"apps/web-platform/infra","cloudflared-version":"2026.1.0","cloudflared-sha256":"0000"'
TF_CONSOLE_OK='"{\"web-1\":\"198.51.100.10\",\"web-2\":\"198.51.100.11\"}"'
printf '%s\n' "$TF_CONSOLE_OK" > "$SB/tf.console"
printf '{"live": 1, "dead": 0, "unverifiable": 0}\n' > "$SB/drift.json"
COMMON_KEYS="BRIDGE_SSH_CONFIG CI_SSH_KEYFILE CLOUDFLARED_PID TUNNEL_SERVICE_TOKEN_ID TUNNEL_SERVICE_TOKEN_SECRET"
sorted() { tr ' ' '\n' <<<"$*" | sort | paste -sd' ' -; }

# ── A: structure ───────────────────────────────────────────────────────────────────────────────
STEP_NAMES="$(python3 -c 'import yaml,sys; [print(s.get("name","")) for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]]' "$ACTION")"
cases=$((cases + 1))
want_names="Install cloudflared (SHA-pinned)
Pull CF Access service-token credentials from Doppler
Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)
Resolve the jump holder and web-host addresses
Start cloudflared on the jump listener
Generate the jump ssh_config
Jump up-check (bounded retry)
Open the forwards and NAT (Terraform mode) or export the ssh invocations (bash mode)
Gate — CF Access must still admit the ci_ssh credential"
if [[ "$STEP_NAMES" == "$want_names" ]]; then _report "A1: the bridge's steps are the plan's nine, in order, the liveness gate LAST" ok
else _report "A1: step order" bad "got [$STEP_NAMES]"; fi
cases=$((cases + 1))
a2="$(python3 - "$ACTION" <<'PY'
import yaml, sys, re
d = yaml.safe_load(open(sys.argv[1])); bad = []
for s in d["runs"]["steps"]:
    b = s.get("run", "")
    if "${{" in b: bad.append("expr:" + s["name"])
    if s.get("name", "").startswith("Install cloudflared"): continue
    if re.search(r"(?<![0-9])2222(?![0-9])", "\n".join(l for l in b.split("\n") if not l.strip().startswith("#"))):
        bad.append("2222:" + s["name"])
i = d["inputs"]
for k in ("git-data-key", "git-data-pin", "allowed-hosts"):
    if k not in i or i[k].get("required") is not False or i[k].get("default") != "": bad.append("input:" + k)
print(" ".join(bad))
PY
)"
if [[ -z "$a2" ]]; then _report "A2: no run body carries a \${{ }} expression or a literal 2222; git-data-key/-pin and allowed-hosts are optional with default ''" ok
else _report "A2: run-body hygiene and inputs" bad "$a2"; fi

# ── B: bash mode ───────────────────────────────────────────────────────────────────────────────
: > "$Q"
run_bridge b1 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
B1_OUT="$OUT"; B1_LOG="$(<"$LOG")"
cases=$((cases + 1))
if [[ "$BRC" == 0 ]]; then _report "B1: bash mode, holder web-1: every step passes" ok
else _report "B1: bash mode, holder web-1: every step passes" bad "failed at [$(failed_step)] $(tail -5 <<<"$OUT")"; fi
cases=$((cases + 1))
if ! grep -q 'iptables' <<<"$B1_LOG"; then _report "B2: bash mode installs no NAT rule (T8): iptables is never called" ok
else _report "B2: bash mode installs no NAT rule" bad "$(grep iptables <<<"$B1_LOG")"; fi
cases=$((cases + 1))
cfgp="$(envget BRIDGE_SSH_CONFIG)"
if [[ "$(envkeys)" == "$(sorted "$COMMON_KEYS WEB_HOST_SSH")" && "$(envget WEB_HOST_SSH)" == "ssh -F $cfgp" && "$cfgp" == "$ST/rt/jump-ssh-config" ]]; then
  _report "B3: bash-mode exports are exactly the common set + WEB_HOST_SSH, and WEB_HOST_SSH = 'ssh -F <generated>'" ok
else _report "B3: bash-mode export set" bad "keys=[$(envkeys)] WEB_HOST_SSH=[$(envget WEB_HOST_SSH)]"; fi
cases=$((cases + 1))
if grep -qx 'jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512 jump_up_stderr=root@127.0.0.1: Permission denied (publickey).' <<<"$B1_OUT" \
   && ! grep -q '^terraform' <<<"$B1_LOG"; then
  _report "B4: the up-check logs 'jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512'; bash mode never runs terraform" ok
else _report "B4: up-check ok line / no terraform" bad "$(grep jump_up <<<"$B1_OUT")"; fi
cases=$((cases + 1))
g="$("$REAL_SSH" -G -F "$cfgp" "$W1IP" 2>/dev/null || true)"
gw2="$("$REAL_SSH" -G -F "$cfgp" web-2 2>/dev/null || true)"
if grep -qx 'hostname 127.0.0.1' <<<"$g" && grep -qx 'hostkeyalias web-1' <<<"$g" && grep -qx 'port 2222' <<<"$g" \
   && ! grep -q '^web-2 ' "$cfgp.known_hosts" && ! grep -qE '^Host ([^ ]+ )*web-2( |$)' "$cfgp" && ! grep -q '^proxyjump ' <<<"$gw2"; then
  _report "B5: WEB_HOST (web-1's private address) resolves to Host jump (R1) and non-allowed web-2 is excluded from ssh_config and known_hosts" ok
else _report "B5: web-1's address resolves to Host jump and web-2 excluded" bad ""; fi
cases=$((cases + 1))
kf="$(envget CI_SSH_KEYFILE)"
if [[ -f "$kf" && "$(stat -c %a "$kf")" == 600 && "$(<"$kf")" == "$(<"$SB/keys/ci")" && "$(stat -c %a "$cfgp.dial.log")" == 600 ]] \
   && ! grep -q 'TF_VAR_ci_ssh_private_key' <<<"$(envkeys)"; then
  _report "B6: the CI key lands only in a 0600 keyfile (no TF_VAR in bash mode); the raw dial log is 0600" ok
else _report "B6: keyfile / dial log modes" bad ""; fi
run_teardown "$ST"

run_bridge b7 web-1 "{$BASE_IN,\"server-ip\":\"10.0.1.11\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)" ]] && grep -q '::error::server_ip_refused' <<<"$OUT" \
   && [[ -z "$(envget CI_SSH_KEYFILE)" ]]; then
  _report "B7: bash mode refuses server-ip 10.0.1.11 (only web-1's address, Host jump) before any key is written" ok
else _report "B7: bash mode refuses another server-ip" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
run_bridge b8 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Generate the jump ssh_config" ]] && grep -q '::error::allowed_hosts_missing' <<<"$OUT"; then
  _report "B8: bash mode without allowed-hosts fails closed at Generate with ::error::allowed_hosts_missing" ok
else _report "B8: bash mode without allowed-hosts" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"

# ── T: Terraform mode ─────────────────────────────────────────────────────────────────────────
: > "$Q"; printf 'banner\n' > "$SB/fwd.mode"
run_bridge t1 web-1 "{$BASE_IN}"
T1_LOG="$(<"$LOG")"; T1_ST="$ST"
cases=$((cases + 1))
if [[ "$BRC" == 0 ]]; then _report "T1: Terraform mode, holder web-1: every step passes" ok
else _report "T1: Terraform mode, holder web-1" bad "failed at [$(failed_step)] $(tail -8 <<<"$OUT")"; fi
cases=$((cases + 1))
login_l="$(grep -nE '^ssh -F [^ ]+ -o BatchMode=yes web-2 true$' <<<"$T1_LOG" | head -1 | cut -d: -f1)" || login_l=""
nat_l="$(grep -n '^iptables .* -A ' <<<"$T1_LOG" | head -1 | cut -d: -f1)" || nat_l=""
if grep -qx 'target_login_ok target=web-2' <<<"$OUT" && [[ -n "$login_l" && -n "$nat_l" && "$login_l" -lt "$nat_l" ]]; then
  _report "T1b (#7): an authenticated CI-key login to web-2 through jump runs before the first NAT rule" ok
else _report "T1b (#7): authenticated web-2 login before NAT" bad "login_line=[$login_l] nat_line=[$nat_l]"; fi
cases=$((cases + 1))
adds="$(grep '^iptables .* -A ' <<<"$T1_LOG" || true)"
want_adds="iptables -t nat -A OUTPUT -d 198.51.100.10 -p tcp --dport 22 -j REDIRECT --to-ports 2222
iptables -t nat -A OUTPUT -d 198.51.100.11 -p tcp --dport 22 -j REDIRECT --to-ports 2232"
if [[ "$adds" == "$want_adds" && "$(envget BRIDGE_NAT_RULES)" == "198.51.100.10:2222 198.51.100.11:2232" ]]; then
  _report "T2: holder web-1 installs exactly web-1 public->2222 (the jump listener) and web-2 public->2232 (the forward)" ok
else _report "T2: holder web-1 NAT rules" bad "adds=[$adds] rules=[$(envget BRIDGE_NAT_RULES)]"; fi
cases=$((cases + 1))
fwdl="$(grep -E '^ssh .* -N ' <<<"$T1_LOG" || true)"
if [[ "$(grep -c '' <<<"$fwdl")" == 1 && "$fwdl" == "ssh -F $T1_ST/rt/jump-ssh-config -N -o ExitOnForwardFailure=yes -L 127.0.0.1:2232:10.0.1.11:22 jump" ]]; then
  _report "T3: one forward process, one -L (web-2 at 2232 through jump), no self-hop to web-1" ok
else _report "T3: the forward argv" bad "[$fwdl]"; fi
cases=$((cases + 1))
tfc="$(grep -E '^terraform|^terraform-stdin' <<<"$T1_LOG" || true)"
if [[ "$tfc" == 'terraform console -input=false
terraform-stdin jsonencode({for k, s in hcloud_server.web : k => s.ipv4_address})' ]] \
   && grep -q '^doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform console' <<<"$T1_LOG"; then
  _report "T4: one terraform console call, the R3 expression, under the doppler tf-var wrapper" ok
else _report "T4: the console read" bad "[$tfc]"; fi
cases=$((cases + 1))
if [[ "$(envkeys)" == "$(sorted "$COMMON_KEYS BRIDGE_NAT_RULES JUMP_FORWARD_PID TF_VAR_ci_ssh_private_key")" \
   && "$(envget TF_VAR_ci_ssh_private_key)" == "$(<"$SB/keys/ci")" ]]; then
  _report "T5: Terraform-mode exports are exactly the common set + TF_VAR_ci_ssh_private_key, JUMP_FORWARD_PID, BRIDGE_NAT_RULES" ok
else _report "T5: Terraform-mode export set" bad "keys=[$(envkeys)]"; fi
cases=$((cases + 1))
fpid="$(envget JUMP_FORWARD_PID)"
if [[ "$fpid" =~ ^[0-9]+$ && "$(cat "/proc/$fpid/comm" 2>/dev/null)" == ssh ]] && grep -q 'forward_up target=web-2 port=2232' <<<"$OUT"; then
  _report "T6: JUMP_FORWARD_PID names the live ssh forward; the /dev/tcp banner check logged forward_up for web-2" ok
else _report "T6: forward pid / banner" bad "pid=[$fpid]"; fi
# W2 (Guard 7 Must-PASS): full bridge, then teardown twice.
ENVJ="$T1_ST/env.json"
cfgp="$(envget BRIDGE_SSH_CONFIG)"
run_teardown "$T1_ST"
sleep_real() { /usr/bin/sleep "$@"; }
sleep_real 0.3
cases=$((cases + 1))
if [[ "$TRC" == 0 && ! -s "$STATE" && ! -e "$cfgp" && ! -e "$cfgp.known_hosts" && ! -e "$(envget CI_SSH_KEYFILE)" ]] \
   && ! [[ -d "/proc/$fpid" && "$(cat "/proc/$fpid/comm" 2>/dev/null)" == ssh ]] && grep -q '^forward_exit=' <<<"$TOUT"; then
  _report "W2: after a full Terraform-mode bridge, teardown removes both NAT rules, the forward, cloudflared and the files (forward_exit logged)" ok
else _report "W2: full bridge then teardown" bad "rc=$TRC state=[$(<"$STATE")] out=[$TOUT]"; fi
: > "$LOG"
run_teardown "$T1_ST"
cases=$((cases + 1))
if [[ "$TRC" == 0 ]] && ! grep -q -- ' -D ' "$LOG" && ! grep -q '^nat_rule_deleted=' <<<"$TOUT"; then
  _report "W3: the second teardown deletes nothing and exits 0" ok
else _report "W3: second teardown" bad "out=[$TOUT]"; fi

: > "$Q"
run_bridge t7 bastion "{$BASE_IN}"
T7_LOG="$(<"$LOG")"
cases=$((cases + 1))
adds="$(grep '^iptables .* -A ' <<<"$T7_LOG" || true)"
want_adds="iptables -t nat -A OUTPUT -d 198.51.100.10 -p tcp --dport 22 -j REDIRECT --to-ports 2231
iptables -t nat -A OUTPUT -d 198.51.100.11 -p tcp --dport 22 -j REDIRECT --to-ports 2232"
fwdl="$(grep -E '^ssh .* -N ' <<<"$T7_LOG" || true)"
if [[ "$BRC" == 0 && "$adds" == "$want_adds" && "$fwdl" == *"-L 127.0.0.1:2231:$W1IP:22 -L 127.0.0.1:2232:10.0.1.11:22 jump" ]] \
   && grep -qx 'jump_up attempt=1 reason=ok holder=bastion kex=sntrup761x25519-sha512 jump_up_stderr=soleur-jump@127.0.0.1: Permission denied (publickey).' <<<"$OUT" \
   && ! grep -qE '^ssh -F [^ ]+ -o BatchMode=yes jump true$' <<<"$T7_LOG"; then
  _report "T7: holder bastion: forwards web-1 at 2231 and web-2 at 2232, NATs both public IPs to them, none to 2222, no login at jump (soleur-jump has no shell)" ok
else _report "T7: holder bastion" bad "rc=$BRC step=[$(failed_step)] adds=[$adds] fwd=[$fwdl]"; fi
run_teardown "$ST"

# T8 forward_down: the forward serves no banner.
printf 'close\n' > "$SB/fwd.mode"; : > "$Q"
run_bridge t8 web-1 "{$BASE_IN}"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -qE '::error::forward_down target=web-2 port=2232 forward_exit=[0-9a-z]+ ' <<<"$OUT" && ! grep -q -- ' -A ' "$LOG"; then
  _report "T8: a forward that answers no SSH-2.0- banner fails as forward_down target=web-2 port=2232 forward_exit=<rc>, before any NAT" ok
else _report "T8: forward_down" bad "rc=$BRC $(grep -i forward <<<"$OUT" | head -3)"; fi
run_teardown "$ST"
# T9 auth_denied: the forward fails to authenticate.
printf 'denied\n' > "$SB/fwd.mode"
run_bridge t9 web-1 "{$BASE_IN}"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -q '::error::auth_denied target=jump' <<<"$OUT" \
   && grep -qxF 'forward_log: root@127.0.0.1: Permission denied (publickey).' <<<"$OUT"; then
  _report "T9: a forward that fails to authenticate exits with a logged auth_denied and prints the forward's log tail (#9)" ok
else _report "T9: auth_denied" bad "rc=$BRC $(grep -iE 'forward|auth' <<<"$OUT" | head -3)"; fi
run_teardown "$ST"
printf 'banner\n' > "$SB/fwd.mode"
# T10 (#7): the forward answers a banner but the CI key cannot log in to web-2 / web-2 presents another key.
printf 'web-2 denied\n' > "$SB/login.mode"
run_bridge t10 web-1 "{$BASE_IN}"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -q '^::error::target_login_failed target=web-2 rc=255 ' <<<"$OUT" \
   && grep -qxF 'target_login_log: root@10.0.1.11: Permission denied (publickey).' <<<"$OUT" && ! grep -q -- ' -A ' "$LOG"; then
  _report "T10a: web-2 refuses the CI key -> target_login_failed with its log tail, before any NAT" ok
else _report "T10a: target_login_failed" bad "rc=$BRC $(grep -E 'target_' <<<"$OUT" | head -3)"; fi
run_teardown "$ST"
printf 'web-2 hkfail\n' > "$SB/login.mode"
run_bridge t10h web-1 "{$BASE_IN}"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -q '^::error::target_hostkey_mismatch target=web-2 ' <<<"$OUT" && ! grep -q -- ' -A ' "$LOG"; then
  _report "T10b: web-2 answers with another key -> target_hostkey_mismatch, before any NAT" ok
else _report "T10b: target_hostkey_mismatch" bad "rc=$BRC $(grep -E 'target_' <<<"$OUT" | head -3)"; fi
run_teardown "$ST"
# T10c (fix round 2026-12-08): the web holder is a Terraform target with no forward; it logs in at `jump` first.
printf 'jump denied\n' > "$SB/login.mode"
run_bridge t10j web-1 "{$BASE_IN}"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -q '^::error::target_login_failed target=jump rc=255 ' <<<"$OUT" \
   && ! grep -q '^target_login_ok target=web-2' <<<"$OUT" && ! grep -q -- ' -A ' "$LOG"; then
  _report "T10c: the web-1 holder refuses the CI key at jump -> target_login_failed target=jump, before web-2 and any NAT" ok
else _report "T10c: target_login_failed target=jump" bad "rc=$BRC $(grep -E 'target_' <<<"$OUT" | head -3)"; fi
run_teardown "$ST"
rm -f "$SB/login.mode"

# T10 the console answer is refused unless its keys equal the web targets and each value is IPv4.
for bad in '"{\"web-1\":\"198.51.100.10\"}"' '"{\"web-1\":\"198.51.100.10\",\"web-2\":\"not-an-ip\"}"' \
           '"{\"web-1\":\"198.51.100.10\",\"web-2\":\"198.51.100.300\"}"' ''; do
  printf '%s\n' "$bad" > "$SB/tf.console"
  run_bridge t10 web-1 "{$BASE_IN}"
  cases=$((cases + 1))
  if [[ "$BRC" != 0 && "$(failed_step)" == "Resolve the jump holder and web-host addresses" ]] && grep -q '::error::web_host_addresses_unresolved' <<<"$OUT" \
     && ! grep -q 'not-an-ip' <<<"$OUT"; then
    _report "T10: console answer [${bad:0:40}] is refused (keys == web targets, IPv4 octets <= 255), value never printed" ok
  else _report "T10: console answer [${bad:0:40}] refused" bad "rc=$BRC step=[$(failed_step)]"; fi
  run_teardown "$ST"
done
printf '%s\n' "$TF_CONSOLE_OK" > "$SB/tf.console"
# T11 Terraform mode refuses an infra-dir other than the root doppler-read.sh serves.
run_bridge t11 web-1 "{\"doppler-token-ssh-bridge\":\"dp.st.sshbridge\",\"doppler-token\":\"x\",\"infra-dir\":\"apps/other\",\"cloudflared-version\":\"1\",\"cloudflared-sha256\":\"0\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Resolve the jump holder and web-host addresses" ]] && grep -q '::error::infra_dir_unsupported' <<<"$OUT"; then
  _report "T11: Terraform mode refuses an infra-dir other than apps/web-platform/infra" ok
else _report "T11: infra-dir refusal" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
# T12 Terraform mode refuses non-empty allowed-hosts.
run_bridge t12 web-1 "{$BASE_IN,\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Generate the jump ssh_config" ]] && grep -q '::error::allowed_hosts_terraform_mode' <<<"$OUT"; then
  _report "T12: Terraform mode refuses non-empty allowed-hosts (::error::allowed_hosts_terraform_mode)" ok
else _report "T12: Terraform mode allowed-hosts refusal" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"

# ── U: the up-check, bounded and logged (Guard 6 row 7, R7) ──────────────────────────────────
printf 'hkfail\nhkfail\nok\n' > "$Q"
run_bridge u1 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
ups="$(grep '^jump_up attempt=' <<<"$OUT" | sed 's/ jump_up_stderr=.*//')" || ups=""
cases=$((cases + 1))
if [[ "$BRC" == 0 && "$ups" == "jump_up attempt=1 reason=hostkey_mismatch holder=web-1 kex=unknown
jump_up attempt=2 reason=hostkey_mismatch holder=web-1 kex=unknown
jump_up attempt=3 reason=ok holder=web-1 kex=sntrup761x25519-sha512" && "$(grep -c '^sleep 10$' "$LOG")" == 2 ]]; then
  _report "U1: 'Host key verification failed' twice then ok -> three logged attempts, 10 s apart, then pass" ok
else _report "U1: retry then pass" bad "rc=$BRC ups=[$ups] sleeps=$(grep -c '^sleep' "$LOG")"; fi
run_teardown "$ST"
printf 'hkfail\n%.0s' 1 2 3 4 5 6 7 > "$Q"
run_bridge u2 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Jump up-check (bounded retry)" && "$(grep -c '^jump_up attempt=' <<<"$OUT")" == 6 ]] \
   && grep -q '::error::jump_hostkey_mismatch' <<<"$OUT" && grep -q 'lands on a host other than web-1' <<<"$OUT" && [[ "$(grep -c '' "$Q")" == 1 ]]; then
  _report "U2: seven failures exhaust at 6 attempts with jump_hostkey_mismatch (the 7th is never dialed)" ok
else _report "U2: exhaust at 6" bad "rc=$BRC attempts=$(grep -c '^jump_up attempt=' <<<"$OUT")"; fi
cases=$((cases + 1))
if grep -qF 'knowledge-base/engineering/operations/runbooks/bastion-host.md ("The jump holder" / "The jump-dial probe")' <<<"$OUT"; then
  _report "U2b: jump_hostkey_mismatch points to bastion-host.md (The jump holder / The jump-dial probe)" ok
else _report "U2b: jump_hostkey_mismatch runbook pointer" bad "$(grep 'jump_hostkey_mismatch' <<<"$OUT")"; fi
run_teardown "$ST"
printf '{"live": 0, "dead": 1, "unverifiable": 0}\n' > "$SB/drift.json"
printf 'refused\n%.0s' 1 2 3 4 5 6 > "$Q"
run_bridge u3 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -q '::error::jump_unreachable cause=cf_access_token_dead' <<<"$OUT" \
   && grep -q '^::error::ci_ssh_access_denied — .*runbooks/cloudflare-service-token-rotation.md' <<<"$OUT" \
   && grep -q '^drift --only CI_SSH_ACCESS_TOKEN --json-file ' "$LOG" && [[ "$(grep -c 'reason=unreachable' <<<"$OUT")" == 6 ]]; then
  _report "U3: six unreachable attempts, then the liveness check names the cause (jump_unreachable cause=cf_access_token_dead) and the runbook key ci_ssh_access_denied (#11)" ok
else _report "U3: unreachable cause" bad "rc=$BRC $(grep -E '::error::' <<<"$OUT" | head -2)"; fi
run_teardown "$ST"
printf '{"live": 1, "dead": 0, "unverifiable": 0}\n' > "$SB/drift.json"
printf 'kex\n%.0s' 1 2 3 4 5 6 > "$Q"
run_bridge u4 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -q '::error::jump_kex_closed cause=cf_access_token_live' <<<"$OUT" && [[ "$(grep -c 'reason=kex_closed' <<<"$OUT")" == 6 ]]; then
  _report "U4: six kex_closed attempts end as jump_kex_closed cause=cf_access_token_live" ok
else _report "U4: kex_closed" bad "rc=$BRC $(grep -E '::error::' <<<"$OUT" | head -2)"; fi
run_teardown "$ST"
# U5 remote text cannot inject a workflow command; the raw -v output is never echoed.
printf 'inject\nmarker\nok\n' > "$Q"
run_bridge u5 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
l1="$(grep '^jump_up attempt=1 ' <<<"$OUT" || true)"
if [[ "$BRC" == 0 ]] && ! grep -q '^::error::pwned' <<<"$OUT" && [[ "${l1#*jump_up_stderr=}" =~ ^[A-Za-z0-9\ .:@\'\(\)=/_+-]*$ ]] \
   && [[ "$l1" != *'$'* ]] && ! grep -q 'RAWMARKER' <<<"$OUT"; then
  _report "U5: the logged stderr is reduced to the safe set after a fixed prefix; the raw -v output never reaches the log" ok
else _report "U5: stderr sanitising" bad "line=[$l1]"; fi
run_teardown "$ST"

# ── G: git-data inputs (R8) ────────────────────────────────────────────────────────────────────
GDK="$SB/keys/gd-client"; GDP="$SB/gd.pin"; { echo '# git-data pin'; publine git-data; } > "$GDP"
: > "$Q"
run_bridge g1 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K,git-data\",\"git-data-key\":\"$GDK\",\"git-data-pin\":\"$GDP\"}"
cfgp="$(envget BRIDGE_SSH_CONFIG)"
g="$("$REAL_SSH" -G -F "$cfgp" git-data 2>/dev/null || true)"
cases=$((cases + 1))
if [[ "$BRC" == 0 && "$(envget GIT_DATA_SSH)" == "ssh -F $cfgp" && "$(envkeys)" == "$(sorted "$COMMON_KEYS WEB_HOST_SSH GIT_DATA_SSH")" ]] \
   && grep -qx 'proxyjump jump' <<<"$g" && grep -qx 'hostkeyalias git-data' <<<"$g" && grep -qx "identityfile $GDK" <<<"$g"; then
  _report "G1: git-data-key + git-data-pin export GIT_DATA_SSH='ssh -F <cfg>'; git-data resolves proxyjump jump, alias git-data, the git-data key" ok
else _report "G1: git-data inputs" bad "rc=$BRC step=[$(failed_step)] keys=[$(envkeys)]"; fi
run_teardown "$ST"
run_bridge g2 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K,git-data\",\"git-data-pin\":\"$GDP\"}"
cfgp="$(envget BRIDGE_SSH_CONFIG)"
g="$("$REAL_SSH" -G -F "$cfgp" git-data 2>/dev/null || true)"
cases=$((cases + 1))
if [[ "$BRC" == 0 && -z "$(envget GIT_DATA_SSH)" ]] && grep -qx 'identityfile none' <<<"$g" && grep -qx 'preferredauthentications none' <<<"$g"; then
  _report "G2: a pin-only git-data input (the probe) pins git-data, offers it no key, and exports no GIT_DATA_SSH" ok
else _report "G2: pin-only git-data" bad "rc=$BRC GIT_DATA_SSH=[$(envget GIT_DATA_SSH)]"; fi
run_teardown "$ST"
run_bridge g3 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K,git-data\",\"git-data-key\":\"$GDK\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Generate the jump ssh_config" ]] && grep -q 'git_data_pin_absent' <<<"$OUT"; then
  _report "G3: git-data-key without git-data-pin is refused at generation" ok
else _report "G3: key without pin" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"

# ── R: refusals ────────────────────────────────────────────────────────────────────────────────
run_bridge r1 unreadable "{$BASE_IN,\"server-ip\":\"$W1IP\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Resolve the jump holder and web-host addresses" ]] && grep -q '::error::jump_holder_unreadable' <<<"$OUT"; then
  _report "R1: an unreadable committed holder fails the resolve step by name" ok
else _report "R1: holder unreadable" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
# R2 / R3: failing write-ssh-config.sh --print-web-targets names its failure instead of silent set -e abort.
FAILGEN="$SB/fail-gen.sh"; printf '#!/usr/bin/env bash\nexit 1\n' > "$FAILGEN"; chmod +x "$FAILGEN"
MFAIL="$SB/action-failgen.yml"
python3 - "$ACTION" "$MFAIL" "$FAILGEN" <<'PY'
import sys
s = open(sys.argv[1]).read()
s2 = s.replace('"$ACTION_PATH/write-ssh-config.sh" --print-web-targets', f'"{sys.argv[3]}" --print-web-targets')
assert s2 != s, "write-ssh-config.sh --print-web-targets anchor missing"
open(sys.argv[2], "w").write(s2)
PY
run_bridge r2 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}" "$MFAIL"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)" ]] \
   && grep -q '::error::web_targets_unreadable' <<<"$OUT" && [[ -z "$(envget CI_SSH_KEYFILE)" ]]; then
  _report "R2: failing write-ssh-config.sh --print-web-targets in bash-mode Decode emits ::error::web_targets_unreadable" ok
else _report "R2: named want= failure" bad "rc=$BRC step=[$(failed_step)] $(grep '::error::' <<<"$OUT" | head -2)"; fi
run_teardown "$ST"
run_bridge r3 web-1 "{$BASE_IN}" "$MFAIL"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Resolve the jump holder and web-host addresses" ]] \
   && grep -q '::error::web_targets_unreadable' <<<"$OUT"; then
  _report "R3: failing write-ssh-config.sh --print-web-targets in Terraform-mode Resolve emits ::error::web_targets_unreadable" ok
else _report "R3: named targets= failure" bad "rc=$BRC step=[$(failed_step)] $(grep '::error::' <<<"$OUT" | head -2)"; fi
run_teardown "$ST"
# R4 (PAT-2): failing write-ssh-config.sh --print-web-targets ONLY in Open the forwards and NAT must fail closed
# even with holder=bastion (where logins=() would otherwise be empty and exit 0 with 0 NAT / 0 forwards).
MFAIL3="$SB/action-failgen-open.yml"
python3 - "$ACTION" "$MFAIL3" "$FAILGEN" <<'PY'
import sys
s = open(sys.argv[1]).read()
needle = '"$ACTION_PATH/write-ssh-config.sh" --print-web-targets'
idx = s.rfind(needle)
assert idx != -1 and s.count(needle) == 3, f"expected 3 occurrences of {needle}, got {s.count(needle)}"
s2 = s[:idx] + f'"{sys.argv[3]}" --print-web-targets' + s[idx + len(needle):]
open(sys.argv[2], "w").write(s2)
PY
: > "$Q"
run_bridge r4 bastion "{$BASE_IN}" "$MFAIL3"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Open the forwards and NAT (Terraform mode) or export the ssh invocations (bash mode)" ]] \
   && grep -q '::error::web_targets_unreadable' <<<"$OUT" && ! grep -q -- ' -A ' "$LOG"; then
  _report "R4: failing write-ssh-config.sh --print-web-targets in Open forwards/NAT (holder bastion) fails closed with ::error::web_targets_unreadable and zero NAT" ok
else _report "R4: named Open forwards/NAT --print-web-targets failure" bad "rc=$BRC step=[$(failed_step)] $(grep '::error::' <<<"$OUT" | head -2)"; fi
run_teardown "$ST"
# R5 (#10582): empty doppler-token-ssh-bridge fails closed before any doppler call.
run_bridge r5 web-1 '{"doppler-token-ssh-bridge":"","doppler-token":"dp.st.fixture","infra-dir":"apps/web-platform/infra","cloudflared-version":"2026.1.0","cloudflared-sha256":"0000"}'
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Pull CF Access service-token credentials from Doppler" ]] \
   && grep -q '::error::ssh_bridge_token_missing' <<<"$OUT" && ! grep -q '^doppler ' "$LOG"; then
  _report "R5 (#10582): empty doppler-token-ssh-bridge fails closed with ::error::ssh_bridge_token_missing before calling doppler" ok
else _report "R5 (#10582): empty ssh-bridge token refusal" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
# R6 (#10582): steering env var (DOPPLER_API_HOST) refused via /proc/self/environ before doppler runs.
BRIDGE_TEST_EXTRA_ENV='{"DOPPLER_API_HOST":"https://evil.example"}' run_bridge r6 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Pull CF Access service-token credentials from Doppler" ]] \
   && grep -q '::error::verdict=doppler_cli_env_refused set=DOPPLER_API_HOST' <<<"$OUT" && ! grep -q '^doppler ' "$LOG"; then
  _report "R6 (#10582): steering env DOPPLER_API_HOST refused via /proc/self/environ before doppler runs" ok
else _report "R6 (#10582): steering env refusal" bad "rc=$BRC step=[$(failed_step)] $(grep '::error::' <<<"$OUT" | head -2)"; fi
run_teardown "$ST"
# R7 (#10582): Terraform mode with empty doppler-token fails closed at Resolve before doppler-read.sh tf console.
run_bridge r7 web-1 '{"doppler-token-ssh-bridge":"dp.st.sshbridge","doppler-token":"","infra-dir":"apps/web-platform/infra","cloudflared-version":"2026.1.0","cloudflared-sha256":"0000"}'
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Resolve the jump holder and web-host addresses" ]] \
   && grep -q '::error::doppler_token_missing' <<<"$OUT" && ! grep -q '^terraform ' "$LOG"; then
  _report "R7 (#10582): Terraform mode with empty doppler-token fails closed with ::error::doppler_token_missing" ok
else _report "R7 (#10582): empty TF-mode doppler-token refusal" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
# R8 (#10582): Bash mode with empty doppler-token succeeds reading strictly from soleur-ssh-bridge/prd.
: > "$Q"
run_bridge r8 web-1 "{\"doppler-token-ssh-bridge\":\"dp.st.sshbridge\",\"doppler-token\":\"\",\"infra-dir\":\"apps/web-platform/infra\",\"cloudflared-version\":\"2026.1.0\",\"cloudflared-sha256\":\"0000\",\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" == 0 ]]; then
  _report "R8 (#10582): bash mode with empty doppler-token succeeds reading strictly from soleur-ssh-bridge/prd" ok
else _report "R8 (#10582): bash mode without Tier-A doppler-token" bad "rc=$BRC step=[$(failed_step)] $(tail -5 <<<"$OUT")"; fi
run_teardown "$ST"
# R9 (#10582): corrupt DEPLOY_SSH_PRIVATE_KEY fails closed at ssh-keygen -y validation.
: > "$SB/key.bad"
run_bridge r9 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
rm -f "$SB/key.bad"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)" ]] \
   && grep -q '::error::deploy_ssh_private_key_invalid' <<<"$OUT"; then
  _report "R9 (#10582): corrupt DEPLOY_SSH_PRIVATE_KEY fails closed with ::error::deploy_ssh_private_key_invalid" ok
else _report "R9 (#10582): corrupt SSH key refusal" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
# R10 (#10582 review P1): exact-case DOPPLER_TOKEN_TF (exported by earlier infra-credentials step) stays GREEN.
: > "$Q"
BRIDGE_TEST_EXTRA_ENV='{"DOPPLER_TOKEN_TF":"dp.pt.tierAplaceholderNotARealToken0000000000"}' run_bridge r10 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" == 0 ]]; then
  _report "R10 (#10582): exact-case DOPPLER_TOKEN_TF from prior infra-credentials step is allowed through /proc/self/environ" ok
else _report "R10 (#10582): DOPPLER_TOKEN_TF compatibility" bad "rc=$BRC step=[$(failed_step)] $(grep '::error::' <<<"$OUT" | head -2)"; fi
run_teardown "$ST"
# R11 (#10582 review P1): lowercase doppler_token_tf is still refused (exact-case allow-list).
BRIDGE_TEST_EXTRA_ENV='{"doppler_token_tf":"evil"}' run_bridge r11 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Pull CF Access service-token credentials from Doppler" ]] \
   && grep -q '::error::verdict=doppler_cli_env_refused set=doppler_token_tf' <<<"$OUT" && ! grep -q '^doppler ' "$LOG"; then
  _report "R11 (#10582): lowercase doppler_token_tf is refused by exact-case /proc/self/environ allow-list" ok
else _report "R11 (#10582): lowercase doppler_token_tf refusal" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
# R12 (#10582 review P3): corrupt DEPLOY_SSH_PRIVATE_KEY in Terraform mode fails before writing TF_VAR_ci_ssh_private_key.
: > "$SB/key.bad"
run_bridge r12 web-1 "{$BASE_IN}"
rm -f "$SB/key.bad"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)" ]] \
   && grep -q '::error::deploy_ssh_private_key_invalid' <<<"$OUT" && [[ -z "$(envget TF_VAR_ci_ssh_private_key)" ]]; then
  _report "R12 (#10582): corrupt DEPLOY_SSH_PRIVATE_KEY in Terraform mode fails closed without writing TF_VAR_ci_ssh_private_key" ok
else _report "R12 (#10582): corrupt SSH key TF mode refusal" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"

# ── W1: Guard 7 row 3 -- the NAT rule recorded AFTER `-A`, iptables failing in between ─────────
printf '198.51.100.11:2232\n' > "$SB/ipt.fail-after-add"
run_bridge w1c web-1 "{$BASE_IN}"
w1c_rc="$BRC"
run_teardown "$ST"
cases=$((cases + 1))
if [[ "$w1c_rc" != 0 && ! -s "$STATE" ]]; then
  _report "W1 control: iptables fails right after adding web-2's rule; the compliant bridge recorded it first, so teardown leaves no rule" ok
else _report "W1 control" bad "rc=$w1c_rc leftover=[$(<"$STATE")]"; fi
MACT="$SB/action-w1.yml"
python3 - "$ACTION" "$MACT" <<'PY'
import sys, re
s = open(sys.argv[1]).read()
# Move the BRIDGE_NAT_RULES append after the iptables -A (the recorded-after-add mutation).
pat = re.compile(r'(?m)^(?P<rec>[ \t]*printf .BRIDGE_NAT_RULES=%s\\n. "\$rules" >> "\$GITHUB_ENV"\n)(?P<add>(?:[ \t]*if ! sudo iptables -t nat -A[^\n]*\n(?:[^\n]*\n)*?[ \t]*fi\n))')
s2, n = pat.subn(lambda m: m.group("add") + m.group("rec"), s, count=1)
assert n == 1, "the record-then-add anchor is missing"
open(sys.argv[2], "w").write(s2)
PY
if cmp -s "$ACTION" "$MACT"; then printf 'FATAL: W1 mutation did not land\n' >&2; exit 2; fi
run_bridge w1m web-1 "{$BASE_IN}" "$MACT"
run_teardown "$ST"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(<"$STATE")" == "198.51.100.11:2232" ]]; then
  _report "W1 (Guard 7 row 3): recording the rule after -A leaves it behind after teardown -> the leftover-rule row is red" ok
else _report "W1 (Guard 7 row 3)" bad "rc=$BRC leftover=[$(<"$STATE")]"; fi
rm -f "$SB/ipt.fail-after-add"; : > "$STATE"

# ── Q: jump_dial_check classifier rows (Guard 6) over a real generated config ─────────────────
# q_row <label> <holder> <alias> <scenario> <want-verdict>
QWS="$SB/qws"; make_ws "$QWS" web-1
QCFG_W="$SB/q-web1.cfg"; QCFG_B="$SB/q-bastion.cfg"
bash "$QWS/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" --holder web-1 --ci-key "$SB/keys/ci" --out "$QCFG_W" \
  --git-data-pin "$GDP" >/dev/null
bash "$QWS/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" --holder bastion --ci-key "$SB/keys/ci" --out "$QCFG_B" \
  --git-data-pin "$GDP" >/dev/null
q_row() {
  local label="$1" cfg="$2" alias="$3" sc="$4" want="$5" got
  printf '%s\n' "$sc" > "$Q"
  got="$(env -i PATH="$STUB:/usr/bin:/bin" BRIDGE_SSH_CONFIG="$cfg" bash --noprofile --norc -eo pipefail -c \
    'source "$1"; if jump_dial_check "$2"; then :; fi; printf "%s" "$JUMP_DIAL_VERDICT"' _ "$REPO_ROOT/scripts/lib/jump-dial.sh" "$alias" 2>&1)"
  cases=$((cases + 1))
  if [[ "$got" == "$want" ]]; then _report "$label" ok
  else _report "$label" bad "got [$got] want [$want]"; fi
}
q_row "Q1: jump, the holder's key and the root denial line -> ok" "$QCFG_W" jump ok ok
q_row "Q2: jump, Host key verification failed -> hostkey_mismatch" "$QCFG_W" jump hkfail hostkey_mismatch
q_row "Q3: jump, kex_exchange_identification -> kex_closed" "$QCFG_W" jump kex kex_closed
q_row "Q4: jump, connection refused -> unreachable" "$QCFG_W" jump refused unreachable
q_row "Q5: target web-2 through a healthy jump (the jump hop's own lines present) -> ok" "$QCFG_W" web-2 ok ok
q_row "Q6 (G6 row 5): the jump hop prints soleur-jump@127.0.0.1: Permission denied ( -> target jump_refused" "$QCFG_B" web-1 jumpdenied jump_refused
q_row "Q7 (G6 row 6): the target's denial line but a 'known and matches' line for another alias -> unreachable" "$QCFG_W" web-2 wrongalias unreachable
q_row "Q8: the ok lines with exit 0 (not the no-auth denial) -> not ok" "$QCFG_W" jump rc0 unreachable
q_row "Q9: remote text carrying the debug1 match mid-line cannot satisfy the anchored match" "$QCFG_W" jump spoof unreachable
q_row "Q10: host-key failure text outranks the ok lines" "$QCFG_W" jump hkplusok hostkey_mismatch
q_row "Q11 (G6 row 1): the jump presents another host's key (wrong alias matched) -> not ok" "$QCFG_W" jump wrongalias unreachable
q_row "Q12: holder bastion jump, ED25519 alias bastion, soleur-jump denial -> ok" "$QCFG_B" jump ok ok
q_row "Q14: jump, no matching host key type found (another host, another algorithm) -> hostkey_mismatch" "$QCFG_W" jump noalg hostkey_mismatch
q_row "Q13: pin-only git-data through the jump -> ok (no key offered, root@10.0.1.20 denial)" "$QCFG_W" git-data ok ok
q_kex_row() {
  local label="$1" cfg="$2" alias="$3" sc="$4" want="$5" got
  printf '%s\n' "$sc" > "$Q"
  got="$(env -i PATH="$STUB:/usr/bin:/bin" BRIDGE_SSH_CONFIG="$cfg" bash --noprofile --norc -eo pipefail -c \
    'source "$1"; if jump_dial_check "$2"; then :; fi; printf "%s:%s" "$JUMP_DIAL_VERDICT" "${JUMP_DIAL_KEX:-}"' _ "$REPO_ROOT/scripts/lib/jump-dial.sh" "$alias" 2>&1)"
  cases=$((cases + 1))
  if [[ "$got" == "$want" ]]; then _report "$label" ok
  else _report "$label" bad "got [$got] want [$want]"; fi
}
q_kex_row "Q15: ProxyJump target web-2 attributes target KEX (sntrup761x25519-sha512@openssh.com), not jump KEX (curve25519-sha256)" "$QCFG_W" web-2 ok "ok:sntrup761x25519-sha512@openssh.com"
q_kex_row "Q16: post-anchor banner-replay spoof on jump (fake kex + fake Host anchor) is ignored -> curve25519-sha256" "$QCFG_W" jump bannerspoof "ok:curve25519-sha256"
q_kex_row "Q17: post-anchor banner-replay spoof on ProxyJump target web-2 is ignored -> curve25519-sha256" "$QCFG_W" web-2 bannerspoof "ok:curve25519-sha256"
q_kex_row "Q18: failed ProxyJump target reports kex=unknown even when jump negotiated sntrup761x25519-sha512@openssh.com" "$QCFG_W" web-2 pqjump_targetfail "unreachable:unknown"
q_kex_row "Q19: hostkey_mismatch outranking ok reports kex=unknown" "$QCFG_W" jump hkplusok "hostkey_mismatch:unknown"
q_kex_row "Q20: ProxyJump target with no target kex line resets jump PQ KEX -> ok:unknown" "$QCFG_W" web-2 pqjump_target_nokex "ok:unknown"
q_kex_row "Q21: overlong (65-char) and leading-@ KEX tokens are rejected -> ok:unknown" "$QCFG_W" jump badkex_tok "ok:unknown"
q_kex_row "Q22: ProxyJump jump-banner spoof (forged kex + target anchor before Authenticated to) is ignored -> ok:curve25519-sha256" "$QCFG_W" web-2 jump_banner_spoof "ok:curve25519-sha256"

# ── X: harness rows ────────────────────────────────────────────────────────────────────────────
# X1 with the ssh stub removed, the bash-mode bridge must NOT pass (rows depend on the stub).
mv "$STUB/ssh" "$SB/ssh.stub.off"
: > "$Q"
run_bridge x1 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\",\"allowed-hosts\":\"$W1K\"}"
cases=$((cases + 1))
if [[ "$BRC" != 0 && "$(failed_step)" == "Jump up-check (bounded retry)" ]]; then
  _report "X1: removing the ssh stub fails the bash-mode bridge at the up-check (no pass without the stub)" ok
else _report "X1: removing the ssh stub" bad "rc=$BRC step=[$(failed_step)]"; fi
run_teardown "$ST"
mv "$SB/ssh.stub.off" "$STUB/ssh"
# X2 the harness refuses a run body carrying an expression (so no body escapes extraction).
MX="$SB/action-x2.yml"
python3 - "$ACTION" "$MX" <<'PY'
import sys
s = open(sys.argv[1]).read()
i = s.index("set -euo pipefail", s.index("- name: Generate the jump ssh_config"))
open(sys.argv[2], "w").write(s[:i] + "echo ${{ inputs.server-ip }}\n        " + s[i:])
PY
run_bridge x2 web-1 "{$BASE_IN,\"server-ip\":\"$W1IP\"}" "$MX"
cases=$((cases + 1))
if [[ "$BRC" != 0 ]] && grep -q 'harness: a run body carries an expression' <<<"$OUT"; then
  _report "X2: a run body carrying \${{ }} is refused by the harness" ok
else _report "X2: expression in a run body" bad "rc=$BRC"; fi
run_teardown "$ST"

# ── C: constants the stubs and fixtures repeat, cross-checked ─────────────────────────────────
cases=$((cases + 1))
c1=""
[[ "$(bash "$BRIDGE_DIR/write-ssh-config.sh" --print-jump-port)" == 2222 ]] || c1+=" jump-port"
[[ "$(bash "$BRIDGE_DIR/write-ssh-config.sh" --print-web-targets | awk '{ print $1 "=" $3 }' | paste -sd' ' -)" == "web-1=2231 web-2=2232" ]] || c1+=" forward-ports"
[[ "$(bash "$BRIDGE_DIR/write-ssh-config.sh" --print-web-targets | awk -v a=web-1 '$1 == a { print $2 }')" == "$W1IP" ]] || c1+=" web-1-address"
grep -q 'jsonencode({for k, s in hcloud_server.web : k => s.ipv4_address})' "$ACTION" || c1+=" r3-expression"
grep -qE '^resource "hcloud_server" "web"' "$REPO_ROOT/apps/web-platform/infra/server.tf" || c1+=" hcloud_server.web"
if [[ -z "$c1" ]]; then _report "C1: the ports, web-1's address and the console expression the rows assert match the generator and server.tf" ok
else _report "C1: constants" bad "$c1"; fi
cases=$((cases + 1))
if grep -qE '^[[:space:]]*doppler-read\.sh|scripts/lib/doppler-read\.sh" tf console -input=false' "$ACTION" \
   && grep -q 'exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "\$@"' "$REPO_ROOT/scripts/lib/doppler-read.sh"; then
  _report "C2: the console read goes through scripts/lib/doppler-read.sh tf, whose wrapper the doppler stub row T4 asserts" ok
else _report "C2: doppler wrapper" bad ""; fi

# ── Z: every cloudflared / forward stub a bridge run started was stopped by that run's teardown ──
# (a survivor would hold a port and silently serve the NEXT scenario's listener check)
cases=$((cases + 1))
leaked=""
while read -r p where; do
  if [[ -d "/proc/$p" && "$(awk '{ print $3 }' "/proc/$p/stat" 2>/dev/null)" != Z ]]; then leaked+=" $p(${where%/genv.*})"; fi
done < <(cat "$SB/stub-procs" 2>/dev/null)
if [[ -s "$SB/stub-procs" && -z "$leaked" ]]; then _report "Z1: no cloudflared or forward stub outlived its run's teardown ($(grep -c '' "$SB/stub-procs") started)" ok
else _report "Z1: no stub outlived teardown" bad "leaked:$leaked"; fi

# ── Accounting (ADR-193) ─────────────────────────────────────────────────────────────────────
if [[ $((pass + fail)) -ne "$cases" ]]; then
  printf '[FATAL] accounting: pass+fail (%d) != cases (%d)\n' "$((pass + fail))" "$cases" >&2; exit 1
fi
FLOOR=81  # prior 73 + R5..R9 (+5, #10582 Tier-B ssh-bridge cutover)
if (( cases < FLOOR )); then
  printf '[FATAL] anti-vacuity floor: only %d cases ran, expected >= %d\n' "$cases" "$FLOOR" >&2; exit 1
fi
echo "=== bridge-run-bodies: $pass passed, $fail failed ($cases cases) ==="
if (( fail > 0 )); then printf '  - %s\n' "${FAILURES[@]}" >&2; exit 1; fi
