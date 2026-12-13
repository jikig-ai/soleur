#!/usr/bin/env bash
# Guard 7 (teardown half) for .github/actions/cf-tunnel-ssh-bridge/teardown.sh (T9, J-a, #12867).
#
# PROPERTY. teardown.sh removes every NAT rule and process the bridge RECORDED (BRIDGE_NAT_RULES,
# JUMP_FORWARD_PID, CLOUDFLARED_PID) and shreds the files it wrote (CI_SSH_KEYFILE, BRIDGE_SSH_CONFIG
# and its .known_hosts / .dial.log / .forward.* siblings); it reads only those five variables, sets its
# own PATH, checks every value against a full-string regex, kills a PID only when /proc/<pid>/comm is
# ssh or cloudflared (never with sudo), runs `iptables -C` before every `-D`, logs `nat_rule_left=` on a
# failed `-D`, always exits 0, and is safe to run twice and under `env -i`.
#
# HOW IT IS DRIVEN. teardown.sh pins PATH=/usr/sbin:/usr/bin:/sbin:/bin, so stubs on the caller's PATH
# would never be reached. Each row runs a COPY whose one PATH line is rewritten to the stub directory
# first (the rewrite is asserted to have landed, and row S1 pins the real line). The iptables stub keeps
# a rule-set file and answers -C/-A/-D from it; sudo and iptables log their argv. Processes are real:
# the "forward" is a copy of sleep(1) named `ssh` (so /proc/<pid>/comm is `ssh`) launched under the same
# rc-recording wrapper the bridge uses, and the "cloudflared" is a copy named `cloudflared`.
#
# Rows: S* structure; E* empty env; F* full teardown, twice; D* dropped forward; V* value refusals;
# N* process-name refusals; J env -i; L nat_rule_left; M4 the Guard 7 row-4 mutation (no -C before -D).
# (Guard 7 row 3, a rule recorded AFTER `-A`, needs the bridge's run body; it lives in
# bridge-run-bodies.test.sh.)
# shellcheck disable=SC2016
# ^ single-quoted `$`-bearing strings below are literal patterns and planted hostile values.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TD="$REPO_ROOT/.github/actions/cf-tunnel-ssh-bridge/teardown.sh"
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

[[ -r "$TD" ]] || { printf 'FAIL: teardown.sh not readable at %s\n' "$TD" >&2; exit 1; }
[[ "$(id -u)" != 0 ]] || { printf 'FAIL: run this suite as a non-root user (the sudo arm is under test)\n' >&2; exit 1; }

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

SB="$(mktemp -d -t teardown.XXXXXXXX)"
assert_fixture_dir "$SB"
PIDS_TO_REAP=()
cleanup() {
  local p
  for p in "${PIDS_TO_REAP[@]}"; do kill "$p" 2>/dev/null || true; done
  chmod -R u+w "$SB" 2>/dev/null; rm -rf "$SB"
}
trap cleanup EXIT

STUB="$SB/stub"; FAKE="$SB/fake"; mkdir -p "$STUB" "$FAKE" "$SB/rt"
LOG="$SB/argv.log"; STATE="$SB/nat.state"; STICKY="$SB/nat.sticky"
: > "$LOG"; : > "$STATE"; : > "$STICKY"

# Stubs bake in absolute paths, so they work under `env -i`.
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
  -A) echo "\$rule" >> "$STATE" ;;
  -D) grep -qxF "\$rule" "$STICKY" && exit 1
      grep -qxF "\$rule" "$STATE" || exit 1
      grep -vxF "\$rule" "$STATE" > "$STATE.tmp" || true; mv "$STATE.tmp" "$STATE" ;;
esac
EOF
chmod +x "$STUB/sudo" "$STUB/iptables"
cp "$(command -v sleep)" "$FAKE/ssh"
cp "$(command -v sleep)" "$FAKE/cloudflared"
cp "$(command -v sleep)" "$FAKE/notssh"
mkdir -p "$FAKE/early"
printf '#!/bin/bash\nexit 3\n' > "$FAKE/early/ssh"; chmod +x "$FAKE/early/ssh"

# make_td <src> <dst>: a copy whose PATH line points at the stub directory first.
make_td() {
  local src="$1" dst="$2"
  python3 - "$src" "$dst" "$STUB" <<'PY'
import sys, re
src, dst, stub = sys.argv[1:4]
s = open(src).read()
s2, n = re.subn(r'(?m)^PATH=/usr/sbin:/usr/bin:/sbin:/bin$', 'PATH=' + stub + ':/usr/sbin:/usr/bin:/sbin:/bin', s)
assert n == 1, "the PATH line anchor is missing or repeated"
open(dst, "w").write(s2)
PY
  if cmp -s "$src" "$dst"; then printf 'FATAL: PATH rewrite did not land\n' >&2; exit 2; fi
}
TDC="$SB/teardown.sh"; make_td "$TD" "$TDC"

# start_forward <bin> <arg> <cfg>: the bridge's rc-recording wrapper. Sets FWD_PID.
start_forward() {
  local bin="$1" arg="$2" cfg="$3"
  rm -f "$cfg.forward.pid"
  ( "$bin" "$arg" & echo $! > "$cfg.forward.pid"; rc=0; wait $! || rc=$?; echo "$rc" > "$cfg.forward.rc" ) &
  disown $! 2>/dev/null || true
  for _ in $(seq 1 50); do [[ -s "$cfg.forward.pid" ]] && break; sleep 0.1; done
  FWD_PID="$(<"$cfg.forward.pid")"
  PIDS_TO_REAP+=("$FWD_PID")
}
start_cf() { "$FAKE/cloudflared" 300 & CF_PID=$!; disown "$CF_PID" 2>/dev/null || true; PIDS_TO_REAP+=("$CF_PID"); }
alive() {
  [[ -d "/proc/$1" ]] || return 1
  [[ "$(awk '{ print $3 }' "/proc/$1/stat" 2>/dev/null || true)" != Z ]]
}

# seed_files <cfg> <keyfile>: the files a bridge run leaves (known_hosts 0444 as write-known-hosts.sh does).
seed_files() {
  local cfg="$1" kf="$2" f
  for f in "$kf" "$cfg" "$cfg.dial.log" "$cfg.login.log" "$cfg.forward.log" "$cfg.rehearsal" "$cfg.rehearsal.dial.log"; do assert_fixture_dir "$f"; printf 'secret\n' > "$f"; chmod 600 "$f"; done
  printf 'web-1 x\n' > "$cfg.known_hosts"; chmod 444 "$cfg.known_hosts"
  printf 'web-1 x\n' > "$cfg.rehearsal.known_hosts"; chmod 444 "$cfg.rehearsal.known_hosts"  # J-b1: the probe's rehearsal file
}

# run_td <script> [VAR=value ...] -- runs under env -i plus the given vars. Sets RC, OUT.
run_td() {
  local script="$1"; shift
  : > "$LOG"
  set +e
  env -i "$@" bash "$script" > "$SB/td.out" 2>&1
  RC=$?
  set -e
  OUT="$(<"$SB/td.out")"
}

# ── S: structure of the real teardown.sh ───────────────────────────────────────────────────────
cases=$((cases + 1))
if [[ "$(grep -c '^PATH=/usr/sbin:/usr/bin:/sbin:/bin$' "$TD")" == 1 ]] && grep -qE '^export PATH$' "$TD"; then
  _report "S1: teardown.sh sets its own PATH=/usr/sbin:/usr/bin:/sbin:/bin" ok
else _report "S1: teardown.sh sets its own PATH" bad ""; fi
cases=$((cases + 1))
vars="$(grep -v '^[[:space:]]*#' "$TD" | grep -oE '\$\{?[A-Z][A-Z0-9_]*' | tr -d '${' | sort -u | paste -sd' ' -)" || vars=""
if [[ "$vars" == "BRIDGE_NAT_RULES BRIDGE_SCRUB_FILES BRIDGE_SSH_CONFIG CI_SSH_KEYFILE CLOUDFLARED_PID JUMP_FORWARD_PID" ]]; then
  _report "S2: teardown.sh reads exactly the six bridge variables" ok
else _report "S2: teardown.sh reads exactly the six bridge variables" bad "got [$vars]"; fi
cases=$((cases + 1))
td_code="$(grep -v '^[[:space:]]*#' "$TD" || true)"
if ! grep -qE 'sudo[^|;&]*kill|kill[^|;&]*sudo' <<<"$td_code" && grep -qE '/proc/\$[a-z_0-9]+/comm' "$TD"; then
  _report "S3: no sudo on kill; kills are gated on /proc/<pid>/comm" ok
else _report "S3: no sudo on kill; kills are gated on /proc/<pid>/comm" bad ""; fi

# ── E: no bridge env -> exit 0, calls nothing ──────────────────────────────────────────────────
run_td "$TDC"
cases=$((cases + 1))
if [[ "$RC" == 0 && ! -s "$LOG" ]]; then _report "E1: with no bridge env set, teardown exits 0 and calls nothing" ok
else _report "E1: with no bridge env set" bad "rc=$RC log=[$(<"$LOG")]"; fi
run_td "$TDC" BRIDGE_NAT_RULES= JUMP_FORWARD_PID= CLOUDFLARED_PID= CI_SSH_KEYFILE= BRIDGE_SSH_CONFIG= BRIDGE_SCRUB_FILES=
cases=$((cases + 1))
if [[ "$RC" == 0 && ! -s "$LOG" ]]; then _report "E2: with every variable present but empty, teardown exits 0 and calls nothing" ok
else _report "E2: every variable empty" bad "rc=$RC log=[$(<"$LOG")]"; fi

# ── F: a full bridge's leftovers, then a second run ───────────────────────────────────────────
CFG="$SB/rt/jump-ssh-config"; KF="$SB/rt/ci-ssh-key.abc123"
seed_files "$CFG" "$KF"
printf '198.51.100.10:2222\n198.51.100.11:2232\n' > "$STATE"
start_forward "$FAKE/ssh" 300 "$CFG"
start_cf
ENV_FULL=(BRIDGE_NAT_RULES="198.51.100.10:2222 198.51.100.11:2232" JUMP_FORWARD_PID="$FWD_PID"
  CLOUDFLARED_PID="$CF_PID" CI_SSH_KEYFILE="$KF" BRIDGE_SSH_CONFIG="$CFG")
run_td "$TDC" "${ENV_FULL[@]}"
F1_LOG="$(<"$LOG")"; F1_OUT="$OUT"
cases=$((cases + 1))
if [[ "$RC" == 0 && ! -s "$STATE" ]] && grep -qx 'sudo -n iptables -t nat -C OUTPUT -d 198.51.100.10 -p tcp --dport 22 -j REDIRECT --to-ports 2222' <<<"$F1_LOG" \
   && grep -qx 'sudo -n iptables -t nat -D OUTPUT -d 198.51.100.11 -p tcp --dport 22 -j REDIRECT --to-ports 2232' <<<"$F1_LOG"; then
  _report "F1: both recorded NAT rules are checked (-C) then deleted (-D) through sudo -n" ok
else _report "F1: both recorded NAT rules are checked then deleted" bad "rc=$RC state=[$(<"$STATE")] log=[$F1_LOG]"; fi
cases=$((cases + 1))
if [[ "$(grep -c '^nat_rule_deleted=' <<<"$F1_OUT")" == 2 ]]; then _report "F2: two nat_rule_deleted= lines" ok
else _report "F2: two nat_rule_deleted= lines" bad "out=[$F1_OUT]"; fi
cases=$((cases + 1))
sleep 0.3
if ! alive "$FWD_PID" && ! alive "$CF_PID" && grep -qx 'forward_exit=143' <<<"$F1_OUT"; then
  _report "F3: the forward and cloudflared are killed; forward_exit=143 is logged" ok
else _report "F3: processes killed, forward_exit logged" bad "fwd_alive=$(alive "$FWD_PID" && echo y) cf_alive=$(alive "$CF_PID" && echo y) out=[$F1_OUT]"; fi
cases=$((cases + 1))
left=""
for f in "$KF" "$CFG" "$CFG.known_hosts" "$CFG.dial.log" "$CFG.login.log" "$CFG.forward.log" "$CFG.forward.rc" "$CFG.forward.pid" \
  "$CFG.rehearsal" "$CFG.rehearsal.known_hosts" "$CFG.rehearsal.dial.log"; do [[ -e "$f" ]] && left+=" $f"; done
if [[ -z "$left" ]]; then _report "F4: keyfile, config, known_hosts (0444), dial and login logs, forward files and the rehearsal config with its siblings are shredded" ok
else _report "F4: files shredded" bad "left:$left"; fi
cases=$((cases + 1))
if ! grep -q 'kill' <<<"$F1_LOG"; then _report "F5: no kill went through sudo" ok
else _report "F5: no kill went through sudo" bad "$F1_LOG"; fi

# second_run_ok <log> <out>: the second run deletes nothing.
second_run_ok() { ! grep -q -- ' -D ' <<<"$1" && ! grep -q '^nat_rule_deleted=' <<<"$2"; }
run_td "$TDC" "${ENV_FULL[@]}"
cases=$((cases + 1))
if [[ "$RC" == 0 ]] && second_run_ok "$(<"$LOG")" "$OUT" && [[ "$(grep -c '^nat_rule_absent=' <<<"$OUT")" == 2 ]] \
   && ! grep -q '^forward_exit=' <<<"$OUT"; then
  _report "F6: a second run exits 0, issues no -D, reports both rules absent and the forward gone" ok
else _report "F6: second run deletes nothing" bad "rc=$RC log=[$(<"$LOG")] out=[$OUT]"; fi

# ── D: the forward dropped during the run ─────────────────────────────────────────────────────
CFG2="$SB/rt/d-config"; seed_files "$CFG2" "$SB/rt/d-key"; printf 'Timeout, server jump not responding.\n' > "$CFG2.forward.log"
start_forward "$FAKE/early/ssh" 0 "$CFG2"
for _ in $(seq 1 50); do [[ -s "$CFG2.forward.rc" ]] && break; sleep 0.1; done
run_td "$TDC" JUMP_FORWARD_PID="$FWD_PID" BRIDGE_SSH_CONFIG="$CFG2"
cases=$((cases + 1))
if [[ "$RC" == 0 ]] && grep -qx '::warning::forward_dropped_during_run forward_exit=3' <<<"$OUT" \
   && grep -qx 'forward_log: Timeout server jump not responding.' <<<"$OUT"; then
  _report "D1: a forward that exited before teardown logs ::warning::forward_dropped_during_run forward_exit=<rc> and its log tail" ok
else _report "D1: dropped forward" bad "out=[$OUT]"; fi

# ── N: a PID whose comm is not ssh / cloudflared is never killed ─────────────────────────────
"$FAKE/notssh" 300 & NP=$!; disown "$NP" 2>/dev/null || true; PIDS_TO_REAP+=("$NP")
run_td "$TDC" JUMP_FORWARD_PID="$NP" CLOUDFLARED_PID="$NP"
cases=$((cases + 1))
sleep 0.2
if [[ "$RC" == 0 ]] && alive "$NP" && grep -q '^forward_pid_not_ssh=' <<<"$OUT" && grep -q '^cloudflared_pid_not_cloudflared=' <<<"$OUT"; then
  _report "N1: a PID whose /proc/<pid>/comm is neither ssh nor cloudflared is left alone and named" ok
else _report "N1: wrong-comm PID left alone" bad "alive=$(alive "$NP" && echo y) out=[$OUT]"; fi
start_cf
run_td "$TDC" JUMP_FORWARD_PID="$CF_PID"
cases=$((cases + 1))
if alive "$CF_PID" && grep -q '^forward_pid_not_ssh=' <<<"$OUT"; then
  _report "N2: the forward variable naming a cloudflared PID does not kill it (each variable has its own name)" ok
else _report "N2: forward variable naming cloudflared" bad "out=[$OUT]"; fi
kill "$CF_PID" 2>/dev/null || true

# ── Z: a ZOMBIE is gone, not running ──────────────────────────────────────────────────────────
# A dead process whose parent never reaps it keeps /proc/<pid> and its comm (state Z). Measured in
# the container rehearsal, where PID 1 is not an init: the second teardown re-"stopped" a dead
# cloudflared. A zombie must read as gone: never signalled, never waited on, named *_gone.
make_zombie() { # make_zombie <fake-bin> <pidfile>: prints "<zombie-pid> <parent-pid>"
  bash -c '"$0" 300 & echo $! > "$1"; exec "$2" 300' "$1" "$2" "$(command -v sleep)" &
  local parent=$! z=""
  for _ in $(seq 1 50); do [[ -s "$2" ]] && break; sleep 0.1; done
  z="$(<"$2")"; kill -KILL "$z" 2>/dev/null || true
  for _ in $(seq 1 50); do [[ "$(awk '{ print $3 }' "/proc/$z/stat" 2>/dev/null || true)" == Z ]] && break; sleep 0.1; done
  printf '%s %s\n' "$z" "$parent"
}
read -r ZCF ZCF_PARENT < <(make_zombie "$FAKE/cloudflared" "$SB/zcf.pid")
read -r ZFW ZFW_PARENT < <(make_zombie "$FAKE/ssh" "$SB/zfw.pid")
PIDS_TO_REAP+=("$ZCF_PARENT" "$ZFW_PARENT")
zstate="$(awk '{ print $3 }' "/proc/$ZCF/stat" 2>/dev/null || true)$(awk '{ print $3 }' "/proc/$ZFW/stat" 2>/dev/null || true)"
t0=$SECONDS
run_td "$TDC" CLOUDFLARED_PID="$ZCF" JUMP_FORWARD_PID="$ZFW"
dt=$((SECONDS - t0))
cases=$((cases + 1))
if [[ "$zstate" == ZZ && "$RC" == 0 && "$dt" -lt 4 ]] && grep -qx "cloudflared_gone=$ZCF" <<<"$OUT" \
   && grep -qx "forward_gone=$ZFW" <<<"$OUT"; then
  _report "Z1: a zombie cloudflared / forward (state Z, comm intact) reads as gone, without a 5 s stop wait" ok
else _report "Z1: zombie reads as gone" bad "zstate=$zstate dt=${dt}s out=[$OUT]"; fi
kill "$ZCF_PARENT" "$ZFW_PARENT" 2>/dev/null || true

# ── V: values are checked against full-string regexes before use ─────────────────────────────
: > "$STATE"
v_row() { # <label> <expect-regex-in-out> VAR=value ...
  local label="$1" re="$2"; shift 2
  run_td "$TDC" "$@"
  cases=$((cases + 1))
  if [[ "$RC" == 0 ]] && ! grep -q 'iptables' "$LOG" && grep -qE "$re" <<<"$OUT"; then _report "$label" ok
  else _report "$label" bad "rc=$RC log=[$(<"$LOG")] out=[$OUT]"; fi
}
v_row "V1: a NAT rule carrying a shell metacharacter is refused before iptables" '^::warning::nat_rule_invalid' \
  BRIDGE_NAT_RULES='198.51.100.10:2222;reboot'
v_row "V2: a NAT rule with an octet over 255 is refused" '^::warning::nat_rule_invalid' BRIDGE_NAT_RULES='300.1.1.1:2222'
v_row "V3: a NAT rule whose port is outside 22NN is refused" '^::warning::nat_rule_invalid' BRIDGE_NAT_RULES='198.51.100.10:2300'
v_row "V4: a NAT rule with no port is refused" '^::warning::nat_rule_invalid' BRIDGE_NAT_RULES='198.51.100.10'
v_row "V5: a non-numeric forward PID is refused" '^::warning::forward_pid_invalid' JUMP_FORWARD_PID='12 34'
v_row "V6: a non-numeric cloudflared PID is refused" '^::warning::cloudflared_pid_invalid' CLOUDFLARED_PID='$(id)'
victim="$SB/rt/victim"; printf 'keep\n' > "$victim"
v_row "V7: a keyfile path with a .. segment is refused and nothing is shredded" '^::warning::keyfile_path_invalid' \
  CI_SSH_KEYFILE="$SB/rt/sub/../victim"
cases=$((cases + 1))
if [[ -f "$victim" ]]; then _report "V8: the file behind the refused .. path still exists" ok
else _report "V8: the file behind the refused .. path still exists" bad ""; fi
v_row "V9: a relative config path is refused" '^::warning::config_path_invalid' BRIDGE_SSH_CONFIG='rt/jump-ssh-config'
ln -s "$victim" "$SB/rt/link-key"
run_td "$TDC" CI_SSH_KEYFILE="$SB/rt/link-key"
cases=$((cases + 1))
if [[ -f "$victim" && "$(<"$victim")" == keep ]]; then _report "V10: a symlinked keyfile path is not followed into a shred" ok
else _report "V10: a symlinked keyfile path is not followed" bad ""; fi

# ── L: a failed -D logs nat_rule_left= and still exits 0 ──────────────────────────────────────
printf '198.51.100.12:2232\n' > "$STATE"; printf '198.51.100.12:2232\n' > "$STICKY"
run_td "$TDC" BRIDGE_NAT_RULES='198.51.100.12:2232'
cases=$((cases + 1))
if [[ "$RC" == 0 ]] && grep -qx '::warning::nat_rule_left=198.51.100.12:2232' <<<"$OUT"; then
  _report "L1: a -D that fails logs ::warning::nat_rule_left=<rule> and exits 0" ok
else _report "L1: nat_rule_left" bad "rc=$RC out=[$OUT]"; fi
: > "$STICKY"; : > "$STATE"

# ── J: env -i with nothing but the five variables (no PATH, no HOME) ──────────────────────────
CFG3="$SB/rt/j-config"; KF3="$SB/rt/j-key"; seed_files "$CFG3" "$KF3"
printf '198.51.100.20:2222\n' > "$STATE"
start_forward "$FAKE/ssh" 300 "$CFG3"; start_cf
run_td "$TDC" BRIDGE_NAT_RULES='198.51.100.20:2222' JUMP_FORWARD_PID="$FWD_PID" CLOUDFLARED_PID="$CF_PID" \
  CI_SSH_KEYFILE="$KF3" BRIDGE_SSH_CONFIG="$CFG3"
sleep 0.3
cases=$((cases + 1))
if [[ "$RC" == 0 && ! -s "$STATE" && ! -e "$KF3" && ! -e "$CFG3" ]] && ! alive "$FWD_PID" && ! alive "$CF_PID"; then
  _report "J1: under env -i with only the five variables, teardown removes the rule, both processes and the files" ok
else _report "J1: env -i" bad "rc=$RC state=[$(<"$STATE")] out=[$OUT]"; fi

# ── B: BRIDGE_SCRUB_FILES extra absolute files (saved plans / plan JSONs, #13764) ─────────────
SF1="$SB/rt/ssh-stage.tfplan"; SF2="$SB/rt/webplat-tfstate.json"; SF_ABS="$SB/rt/not-created.json"
printf 'secret-plan\n' > "$SF1"; chmod 600 "$SF1"
printf '{"secret":1}\n' > "$SF2"; chmod 444 "$SF2"
run_td "$TDC" BRIDGE_SCRUB_FILES="$SF1 $SF2 $SF_ABS"
cases=$((cases + 1))
if [[ "$RC" == 0 && ! -e "$SF1" && ! -e "$SF2" ]] && ! grep -q 'scrub_file_path_invalid' <<<"$OUT"; then
  _report "B1: BRIDGE_SCRUB_FILES shreds valid regular files (including 0444) and ignores absent ones" ok
else _report "B1: BRIDGE_SCRUB_FILES valid shred" bad "rc=$RC sf1=$([[ -e "$SF1" ]] && echo left) sf2=$([[ -e "$SF2" ]] && echo left) out=[$OUT]"; fi

SF_GV="$SB/rt/glob-victim"; printf 'keep-glob\n' > "$SF_GV"
run_td "$TDC" BRIDGE_SCRUB_FILES="$SB/rt/* /tmp/*"
cases=$((cases + 1))
if [[ "$RC" == 0 && -f "$SF_GV" && "$(<"$SF_GV")" == keep-glob ]] && [[ "$(grep -c '^::warning::scrub_file_path_invalid' <<<"$OUT")" == 2 ]]; then
  _report "B2: BRIDGE_SCRUB_FILES glob tokens are not expanded (set -f) and emit ::warning::scrub_file_path_invalid" ok
else _report "B2: BRIDGE_SCRUB_FILES glob rejection" bad "rc=$RC gv=$([[ -f "$SF_GV" ]] && cat "$SF_GV") out=[$OUT]"; fi

SF_SV="$SB/rt/sym-victim"; printf 'keep-sym\n' > "$SF_SV"
ln -s "$SF_SV" "$SB/rt/sym-link"
run_td "$TDC" BRIDGE_SCRUB_FILES="$SB/rt/sym-link"
cases=$((cases + 1))
if [[ "$RC" == 0 && -f "$SF_SV" && "$(<"$SF_SV")" == keep-sym && -L "$SB/rt/sym-link" ]] && grep -q '^::warning::scrub_file_path_invalid' <<<"$OUT"; then
  _report "B3: BRIDGE_SCRUB_FILES refuses symlink with ::warning::scrub_file_path_invalid without touching target" ok
else _report "B3: BRIDGE_SCRUB_FILES symlink rejection" bad "rc=$RC out=[$OUT]"; fi

run_td "$TDC" BRIDGE_SCRUB_FILES=""
cases=$((cases + 1))
if [[ "$RC" == 0 && ! -s "$LOG" ]] && ! grep -q 'scrub_file_path_invalid' <<<"$OUT"; then
  _report "B4: empty BRIDGE_SCRUB_FILES is a silent no-op" ok
else _report "B4: empty BRIDGE_SCRUB_FILES" bad "rc=$RC out=[$OUT]"; fi

mkdir -p "$SB/outside"
SF_PV="$SB/outside/parent-victim"; printf 'keep-parent\n' > "$SF_PV"
ln -s "$SB/outside" "$SB/rt/sym-dir"
run_td "$TDC" BRIDGE_SCRUB_FILES="$SB/rt/sym-dir/parent-victim"
cases=$((cases + 1))
if [[ "$RC" == 0 && -f "$SF_PV" && "$(<"$SF_PV")" == keep-parent ]] && grep -q '^::warning::scrub_file_path_invalid' <<<"$OUT"; then
  _report "B5: BRIDGE_SCRUB_FILES refuses parent-directory symlink traversal with ::warning::scrub_file_path_invalid without touching target" ok
else _report "B5: BRIDGE_SCRUB_FILES parent-symlink rejection" bad "rc=$RC out=[$OUT]"; fi

SF_I1="$SB/rt/ifs1.tfplan"; SF_I2="$SB/rt/ifs2.tfplan"
printf 's1\n' > "$SF_I1"; printf 's2\n' > "$SF_I2"
# GNU bash resets exported IFS on startup, so set IFS=':' inside the subshell before sourcing $TDC;
# deleting `IFS=$' \t\n'` in teardown.sh leaves IFS=':' active and breaks splitting of BRIDGE_SCRUB_FILES.
: > "$LOG"
set +e
env -i BRIDGE_SCRUB_FILES="$SF_I1 $SF_I2" bash -c 'IFS=":"; source "$1"' _ "$TDC" > "$SB/td.out" 2>&1
RC=$?
set -e
OUT="$(<"$SB/td.out")"
cases=$((cases + 1))
if [[ "$RC" == 0 && ! -e "$SF_I1" && ! -e "$SF_I2" ]] && ! grep -q 'scrub_file_path_invalid' <<<"$OUT"; then
  _report "B6: hostile ambient IFS does not break whitespace splitting of BRIDGE_SCRUB_FILES" ok
else _report "B6: hostile ambient IFS" bad "rc=$RC i1=$([[ -e "$SF_I1" ]] && echo left) i2=$([[ -e "$SF_I2" ]] && echo left) out=[$OUT]"; fi

# ── M4 (Guard 7 row 4): teardown runs -D without -C -> the second-run row goes red ───────────
MTD="$SB/teardown-m4.sh"
python3 - "$TDC" "$MTD" <<'PY'
import sys, re
s = open(sys.argv[1]).read()
s2, n = re.subn(r'(?m)^(\s*)if ipt -C ', r'\1if true || ipt -C ', s)
assert n == 1, "the -C guard anchor is missing"
open(sys.argv[2], "w").write(s2)
PY
if cmp -s "$TDC" "$MTD"; then printf 'FATAL: M4 mutation did not land\n' >&2; exit 2; fi
printf '198.51.100.30:2222\n' > "$STATE"
run_td "$MTD" BRIDGE_NAT_RULES='198.51.100.30:2222'
run_td "$MTD" BRIDGE_NAT_RULES='198.51.100.30:2222'
cases=$((cases + 1))
if ! second_run_ok "$(<"$LOG")" "$OUT"; then _report "M4: -D without -C makes the second-run row red (it issues a -D on an absent rule)" ok
else _report "M4: -D without -C" bad "the second-run row stayed green; log=[$(<"$LOG")]"; fi
# Control: the unmutated copy on the same inputs is green.
printf '198.51.100.30:2222\n' > "$STATE"
run_td "$TDC" BRIDGE_NAT_RULES='198.51.100.30:2222'
run_td "$TDC" BRIDGE_NAT_RULES='198.51.100.30:2222'
cases=$((cases + 1))
if second_run_ok "$(<"$LOG")" "$OUT"; then _report "M4 control: the unmutated teardown's second run is green on the same inputs" ok
else _report "M4 control" bad "log=[$(<"$LOG")]"; fi

# ── Accounting (ADR-193) ─────────────────────────────────────────────────────────────────────
if [[ $((pass + fail)) -ne "$cases" ]]; then
  printf '[FATAL] accounting: pass+fail (%d) != cases (%d)\n' "$((pass + fail))" "$cases" >&2; exit 1
fi
FLOOR=33  # prior 27 + B1..B6 (+6, #13764 BRIDGE_SCRUB_FILES + SEC-06)
if (( cases < FLOOR )); then
  printf '[FATAL] anti-vacuity floor: only %d cases ran, expected >= %d\n' "$cases" "$FLOOR" >&2; exit 1
fi
echo "=== teardown: $pass passed, $fail failed ($cases cases) ==="
if (( fail > 0 )); then printf '  - %s\n' "${FAILURES[@]}" >&2; exit 1; fi
