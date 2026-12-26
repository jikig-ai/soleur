#!/usr/bin/env bash
# Guard 6 (J-a, #12867, ADR-327) for apps/web-platform/infra/scripts/jump-dial-probe.sh and the
# dispatch-only .github/workflows/jump-dial-probe.yml that runs it.
#
# PROPERTY. The probe prints verdict=PASS only when BOTH hold:
#   * the `jump` line shows hostkey=ok;
#   * every target in its host list (the generated config's Host lines after `Host jump`) shows banner=ok
#     (an SSH-2.0- first line through the jump) and hostkey=ok, with at least one target.
# hostkey=ok for a host means scripts/lib/jump-dial.sh's jump_dial_check passed for THAT host's alias, user and
# HostName (exit 255, the anchored `debug1: Host '<alias>' is known and matches the <ALG> host key.` line, the
# `<user>@<hostname>: Permission denied (` line); any host-key failure text outranks it. A jump-hop failure is
# attributed to the jump (hostkey=jump_refused), not the target. FAIL exits 1; no host list is targets=0 FAIL.
#
# HOW. The ssh_config is the REAL generator's output (a copy of write-ssh-config.sh and write-known-hosts.sh in
# a sandbox tree whose pins are SYNTHESIZED at test time, cq-test-fixtures-synthesized-only), and the probe and
# jump-dial.sh are the REAL committed files. Only `ssh` is stubbed: `-G` is passed to the real ssh (so the
# probe and the stub resolve the same alias, user, HostName and algorithm); a dial prints the stderr the row
# names and logs its argv. The stub's text templates are cross-checked against jump-dial.sh (C* rows), and
# the argv rows (A*) make the suite fail if the stub is ever bypassed.
#
# Rows: P* must-PASS (holder web-1, holder bastion); M1-M6 the Guard 6 mutation matrix (row 7, the bridge
# up-check, lives in .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh); E* other verdicts;
# A* argv of the dials; S* the step summary; C* cross-checks; W* the workflow's shape; RH* the J-b1 via-web-2
# rehearsal arm (#12867, plan U2): each terminal reason, the holder refusal, the stage order and the re-check.
#
# Run: bash apps/web-platform/infra/scripts/jump-dial-probe.test.sh
# Env: JDP_PROBE overrides the probe under test (default: the committed script).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
PROBE="${JDP_PROBE:-$REPO_ROOT/apps/web-platform/infra/scripts/jump-dial-probe.sh}"
DIAL_LIB="$REPO_ROOT/scripts/lib/jump-dial.sh"
BRIDGE_DIR="$REPO_ROOT/.github/actions/cf-tunnel-ssh-bridge"
GEN="$BRIDGE_DIR/write-ssh-config.sh"
WKH="$BRIDGE_DIR/write-known-hosts.sh"
WF="$REPO_ROOT/.github/workflows/jump-dial-probe.yml"
export TMPDIR="${TMPDIR:-/var/tmp}"
pass=0; fail=0
FAILURES=()

_report() {
  local label="$1" status="$2" detail="${3:-}"
  if [[ "$status" == "ok" ]]; then pass=$((pass + 1)); echo "[ok] $label"
  else fail=$((fail + 1)); FAILURES+=("$label"); echo "[FAIL] $label $detail" >&2; fi
}
check() { # <label> <cmd...>: ok when the command succeeds
  local label="$1"; shift
  if "$@"; then _report "$label" ok; else _report "$label" bad; fi
}

# INSTRUMENT SELF-TEST (ADR-193): both reporter arms must move their counters.
_report "instrument self-test (pass arm)" ok
_report "instrument self-test (fail arm)" bad "expected -- unwound below"
if (( pass < 1 || fail < 1 )); then printf 'FAIL: instrument self-test did not move both counters\n' >&2; exit 1; fi
pass=0; fail=0; FAILURES=()

for f in "$PROBE" "$DIAL_LIB" "$GEN" "$WKH"; do
  [[ -r "$f" ]] || { printf 'FAIL: %s is not readable (the probe under test must exist)\n' "$f" >&2; exit 1; }
done
command -v ssh-keygen >/dev/null || { printf 'FAIL: ssh-keygen required\n' >&2; exit 1; }
REAL_SSH="$(command -v ssh)" || { printf 'FAIL: ssh required (the stub delegates -G to it)\n' >&2; exit 1; }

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

SANDBOX="$(mktemp -d -t jumpdialprobe.XXXXXXXX)"
assert_fixture_dir "$SANDBOX"
trap 'chmod -R u+w "$SANDBOX" 2>/dev/null; rm -rf "$SANDBOX"' EXIT

# ── Synthesized keys and a sandbox tree for the generator ─────────────────────────────────────────
K="$SANDBOX/keys"; mkdir -p "$K"
for n in web-1 web-2; do ssh-keygen -q -t ecdsa -b 256 -N '' -C '' -f "$K/$n" >/dev/null; done
for n in bastion git-data ci; do ssh-keygen -q -t ed25519 -N '' -C '' -f "$K/$n" >/dev/null; done
publine() { cut -d' ' -f1,2 "$K/$1.pub"; }
GD_PIN="$K/git-data.pin"
{ echo '# git-data pin (synthesized)'; publine git-data; } > "$GD_PIN"
TREE="$SANDBOX/tree"
assert_fixture_dir "$TREE"
mkdir -p "$TREE/.github/actions/cf-tunnel-ssh-bridge" "$TREE/apps/web-platform/infra"
cp "$GEN" "$TREE/.github/actions/cf-tunnel-ssh-bridge/"
cp "$WKH" "$TREE/.github/actions/cf-tunnel-ssh-bridge/"
for n in web-1 web-2 bastion; do
  { echo "# $n pin (synthesized)"; publine "$n"; } > "$TREE/apps/web-platform/infra/$n-ssh-host-key.pub"
done
TGEN="$TREE/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
# gen_cfg <holder> <out>: the bridge's own call shape for the probe (a git-data pin, no git-data key).
gen_cfg() {
  assert_fixture_dir "$2"
  bash "$TGEN" --holder "$1" --ci-key "$K/ci" --out "$2" --git-data-pin "$GD_PIN" >/dev/null 2>&1 \
    || { printf 'FAIL SETUP: the generator refused holder %s\n' "$1" >&2; exit 1; }
}
CFG_W1="$SANDBOX/cfg-web1/jump-ssh-config"; mkdir -p "${CFG_W1%/*}"; gen_cfg web-1 "$CFG_W1"
CFG_B="$SANDBOX/cfg-bastion/jump-ssh-config"; mkdir -p "${CFG_B%/*}"; gen_cfg bastion "$CFG_B"

# ── The ssh stub ──────────────────────────────────────────────────────────────────────────────────
# Scenario file lines: `hk <alias> <mode>` and `banner <target-ip> <ok|absent>`; anything unlisted is ok.
# Modes: ok, otherkey (the presented key is another host's), mismatch, wrongalias (the matches line names
# another alias), jumprefused (the jump hop refuses the CI key), unreachable, kex.
BIN="$SANDBOX/bin"; mkdir -p "$BIN"
cat > "$BIN/ssh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
cfg="" alias="" g=0 w=""
args=("$@"); i=0
while (( i < ${#args[@]} )); do
  a="${args[$i]}"
  case "$a" in
    -G) g=1 ;;
    -F) i=$((i + 1)); cfg="${args[$i]}" ;;
    -W) i=$((i + 1)); w="${args[$i]}" ;;
    -o) i=$((i + 1)) ;;
    -v|-N|-T) : ;;
    -*) : ;;
    *) [[ -z "$alias" ]] && alias="$a" ;;
  esac
  i=$((i + 1))
done
mode_of() { awk -v k="$1" -v a="$2" '$1 == k && $2 == a { m = $3 } END { print (m == "" ? "ok" : m) }' "$STUB_SCENARIO" 2>/dev/null; }
if (( g )); then
  if [[ "$(mode_of gpad all)" == "big" ]]; then
    "$REAL_SSH" "$@"
    rc=$?
    awk 'BEGIN{s=sprintf("%0100d",0); for(i=0;i<1000;i++) print "sendenv " s}'
    exit "$rc"
  fi
  exec "$REAL_SSH" "$@"
fi
# `hkn <alias> <n> <mode>`: the n-th dial of <alias> uses <mode> (the rehearsal's re-check rows).
mode_n() { awk -v a="$1" -v n="$2" '$1 == "hkn" && $2 == a && $3 == n { m = $4 } END { print m }' "$STUB_SCENARIO" 2>/dev/null; }
res() { "$REAL_SSH" -G -F "$cfg" "$1" 2>/dev/null | awk -v k="$2" '$1 == k { print $2; exit }'; }
label() { case "$(res "$1" hostkeyalgorithms | cut -d, -f1)" in ecdsa-sha2-nistp256) echo ECDSA ;; ssh-ed25519) echo ED25519 ;; *) echo UNKNOWN ;; esac; }
jump_ok_lines() { # the healthy hop of a ProxyJump dial (debug and verbose lines naming 127.0.0.1); the hop is <alias>'s own ProxyJump
  printf "debug1: Connecting to 127.0.0.1 [127.0.0.1] port 2222.\n"
  printf "debug1: kex: algorithm: %s\n" "${1:-curve25519-sha256}"
  printf "debug1: Host '%s' is known and matches the %s host key.\n" "$(res "$pj" hostkeyalias)" "$(label "$pj")"
  printf 'Authenticated to 127.0.0.1 ([127.0.0.1]:2222) using "publickey".\n'
}
if [[ -n "$w" ]]; then
  # The banner read through the jump: stdout is the target's first line.
  case "$(mode_of banner "${w%:22}")" in
    ok) printf 'SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.5\r\n' ;;
    ok255) printf 'SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.5\r\n'; exit 255 ;;   # a hop closes after the banner
    okbig) printf 'SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.5\r\n'; awk 'BEGIN{s=sprintf("%0100d",0); for(i=0;i<1000;i++) print s}' ;;
  esac
  exit 0
fi
m="$(mode_of hk "$alias")"
cnt_f="${STUB_SCENARIO}.count.${alias}"; cnt=$(( $(cat "$cnt_f" 2>/dev/null || echo 0) + 1 )); echo "$cnt" > "$cnt_f"
mn="$(mode_n "$alias" "$cnt")"; [[ -n "$mn" ]] && m="$mn"
pj="$(res "$alias" proxyjump)"
hka="$(res "$alias" hostkeyalias)"; user="$(res "$alias" user)"; hn="$(res "$alias" hostname)"; lb="$(label "$alias")"
{
  [[ -n "$pj" && "$m" != jumprefused && "$m" != pqjump_fail && "$m" != jump_banner_spoof ]] && jump_ok_lines
  case "$m" in
    ok)
      if [[ -n "$pj" ]]; then
        printf "debug1: kex: algorithm: sntrup761x25519-sha512@openssh.com\n"
      else
        printf "debug1: kex: algorithm: curve25519-sha256\n"
      fi
      printf "debug1: Host '%s' is known and matches the %s host key.\n" "$hka" "$lb"
      printf '%s@%s: Permission denied (publickey).\n' "$user" "$hn" ;;
    otherkey)
      printf '@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@\n'
      printf '@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @\n'
      printf 'Host key verification failed.\n' ;;
    mismatch)
      printf 'Host key verification failed.\n' ;;
    wrongalias)
      printf "debug1: Host '%s' is known and matches the %s host key.\n" "some-other-alias" "$lb"
      printf '%s@%s: Permission denied (publickey).\n' "$user" "$hn" ;;
    jumprefused)
      printf '%s@127.0.0.1: Permission denied (publickey).\n' "$(res jump user)"
      printf 'Connection closed by UNKNOWN port 65535\n' ;;
    bastionrefused)  # the rehearsal: the bastion hop (jump, through via-web-2) refuses the CI key
      printf '%s@%s: Permission denied (publickey).\n' "$(res jump user)" "$(res jump hostname)"
      printf 'Connection closed by UNKNOWN port 65535\n' ;;
    permitopen)      # the rehearsal: the bastion's PermitOpen refuses the -W to a target
      printf 'channel 0: open failed: administratively prohibited: open failed\n'
      printf 'stdio forwarding failed\n' ;;
    pqjump_fail)
      jump_ok_lines "sntrup761x25519-sha512@openssh.com"
      printf 'ssh: connect to host %s port 22: Connection timed out\n' "$hn" ;;
    bannerspoof)
      printf "debug1: kex: algorithm: curve25519-sha256\n"
      printf "debug1: Host '%s' is known and matches the %s host key.\n" "$hka" "$lb"
      printf "debug1: kex: algorithm: mlkem768x25519-sha256\n"
      printf "debug1: Host '%s' is known and matches the %s host key.\n" "$hka" "$lb"
      printf '%s@%s: Permission denied (publickey).\n' "$user" "$hn" ;;
    jump_banner_spoof)
      printf "debug1: Connecting to 127.0.0.1 [127.0.0.1] port 2222.\n"
      printf "debug1: kex: algorithm: sntrup761x25519-sha512@openssh.com\n"
      printf "debug1: Host '%s' is known and matches the %s host key.\n" "$(res jump hostkeyalias)" "$(label jump)"
      printf "debug1: kex: algorithm: mlkem768x25519-sha256\n"
      printf "debug1: Host '%s' is known and matches the %s host key.\n" "$hka" "$lb"
      printf 'Authenticated to 127.0.0.1 ([127.0.0.1]:2222) using "publickey".\n'
      printf "debug1: kex: algorithm: curve25519-sha256\n"
      printf "debug1: Host '%s' is known and matches the %s host key.\n" "$hka" "$lb"
      printf '%s@%s: Permission denied (publickey).\n' "$user" "$hn" ;;
    unreachable)
      printf 'ssh: connect to host 127.0.0.1 port 2222: Connection refused\n' ;;
    kex)
      printf 'kex_exchange_identification: Connection closed by remote host\n' ;;
    longerr)
      printf 'ssh: connect failed: ;$%0180d\n' 0 ;;
    blankerr)
      printf ';;;   ;;;\n' ;;
  esac
} >&2
exit 255
STUB
chmod +x "$BIN/ssh"

# run_probe <name> <cfg-or-empty> [scenario lines...] -- sets RC, OUT (file), LOG (argv), SUM (summary)
RC=0; OUT=""; LOG=""; SUM=""
run_probe() {
  local name="$1" cfg="$2"; shift 2
  local d="$SANDBOX/run-$name"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  : > "$d/scenario"
  local l
  for l in "$@"; do printf '%s\n' "$l" >> "$d/scenario"; done
  : > "$d/argv"; : > "$d/summary"
  OUT="$d/out"; LOG="$d/argv"; SUM="$d/summary"
  RC=0
  env -i PATH="$BIN:/usr/bin:/bin" HOME="$d" TMPDIR="$d" REAL_SSH="$REAL_SSH" STUB_LOG="$d/argv" \
    STUB_SCENARIO="$d/scenario" BRIDGE_SSH_CONFIG="$cfg" GITHUB_STEP_SUMMARY="$d/summary" \
    bash --noprofile --norc "$PROBE" > "$OUT" 2>"$d/err" || RC=$?
}
lines() { grep -c '^SOLEUR_JUMP_DIAL ' "$OUT" || true; }
first() { grep -m1 '^SOLEUR_JUMP_DIAL ' "$OUT" || true; }
last() { grep '^SOLEUR_JUMP_DIAL ' "$OUT" | tail -n 1; }
has() { grep -qxF -- "$1" "$OUT"; }
P="SOLEUR_JUMP_DIAL v=1"

# The target addresses as the generator resolves them (no address literal is repeated here).
ip_of() { "$REAL_SSH" -G -F "$1" "$2" | awk '$1 == "hostname" { print $2; exit }'; }
W2_IP="$(ip_of "$CFG_W1" web-2)"; GD_IP="$(ip_of "$CFG_W1" git-data)"; W1_IP_B="$(ip_of "$CFG_B" web-1)"
[[ -n "$W2_IP" && -n "$GD_IP" && -n "$W1_IP_B" ]] || { printf 'FAIL SETUP: ssh -G resolved no target address\n' >&2; exit 1; }

# ── P1: holder web-1, every hop answers with its pin ──────────────────────────────────────────────
run_probe p1 "$CFG_W1"
check "P1 holder web-1: exit 0" test "$RC" = 0
check "P1 holder web-1: the FIRST line is the jump with hostkey=ok and its own kex" test "$(first)" = "$P holder=web-1 target=jump banner=n/a hostkey=ok kex=curve25519-sha256"
check "P1 holder web-1: web-2 then git-data, each banner=ok hostkey=ok with ProxyJump target kex" test \
  "$(grep '^SOLEUR_JUMP_DIAL ' "$OUT" | sed -n '2,3p' | paste -sd'|' -)" = \
  "$P holder=web-1 target=web-2 banner=ok hostkey=ok kex=sntrup761x25519-sha512@openssh.com|$P holder=web-1 target=git-data banner=ok hostkey=ok kex=sntrup761x25519-sha512@openssh.com"
check "P1 holder web-1: the LAST line is verdict=PASS targets=3 ok=3" test "$(last)" = "$P holder=web-1 verdict=PASS targets=3 ok=3"
check "P1 holder web-1: exactly 4 result lines" test "$(lines)" = 4
check "S1 the step summary carries the same four lines" test \
  "$(grep '^SOLEUR_JUMP_DIAL ' "$SUM" | paste -sd'|' -)" = "$(grep '^SOLEUR_JUMP_DIAL ' "$OUT" | paste -sd'|' -)"
# A* -- the argv the dials actually used (the suite goes red if the stub is bypassed: an empty log).
a_dial() { grep -cxF -- "-F $1 -v -o PreferredAuthentications=none $2 true" "$LOG" || true; }
check "A1 one no-auth host-key dial of jump" test "$(a_dial "$CFG_W1" jump)" = 1
check "A2 one no-auth host-key dial of web-2 and of git-data" test "$(a_dial "$CFG_W1" web-2)$(a_dial "$CFG_W1" git-data)" = 11
check "A3 one banner read through jump per target, at the generated address" test \
  "$(grep -cxF -- "-F $CFG_W1 -W ${W2_IP}:22 jump" "$LOG")$(grep -cxF -- "-F $CFG_W1 -W ${GD_IP}:22 jump" "$LOG")" = 11
DIALS="$(grep -vE '^-G ' "$LOG" || true)"
check "A4 no dial offers an identity or overrides a pin on the command line" \
  bash -c '! grep -qE -- "(^| )-i |IdentityFile|StrictHostKeyChecking|UserKnownHostsFile|HostKeyAlias|HostKeyAlgorithms|ProxyCommand|-J " <<<"$1"' _ "$DIALS"
check "A5 every dial reads the generated config (-F <cfg>)" test "$(grep -cvF -- "-F $CFG_W1 " <<<"$DIALS" || true)" = 0
check "A6 the dial log is not empty (the stub was not bypassed)" test "$(grep -c . <<<"$DIALS")" -ge 5

# ── P2: holder bastion (synthesized pin), targets web-1, web-2, git-data ──────────────────────────
run_probe p2 "$CFG_B"
check "P2 holder bastion: exit 0, verdict=PASS targets=4 ok=4" test "$RC:$(last)" = "0:$P holder=bastion verdict=PASS targets=4 ok=4"
check "P2 holder bastion: the jump line, then web-1, web-2, git-data" test \
  "$(grep '^SOLEUR_JUMP_DIAL ' "$OUT" | sed -n '1,4p' | sed -E 's/.* target=([a-z0-9-]+) .*/\1/' | paste -sd' ' -)" = "jump web-1 web-2 git-data"
check "P2 holder bastion: web-1 is a target here (banner read at its address)" test "$(grep -cxF -- "-F $CFG_B -W ${W1_IP_B}:22 jump" "$LOG")" = 1

# ── M1: the jump presents another host's key ──────────────────────────────────────────────────────
run_probe m1 "$CFG_W1" "hk jump otherkey"
check "M1 jump presents web-2's key: target=jump hostkey=mismatch kex=unknown with cause=" has "$P holder=web-1 target=jump banner=n/a hostkey=mismatch kex=unknown cause=Host key verification failed."
check "M1 jump mismatch: web-2 is skipped (banner=skipped hostkey=skipped kex=skipped)" has "$P holder=web-1 target=web-2 banner=skipped hostkey=skipped kex=skipped"
check "M1 jump mismatch: git-data is skipped (banner=skipped hostkey=skipped kex=skipped)" has "$P holder=web-1 target=git-data banner=skipped hostkey=skipped kex=skipped"
check "M1 jump mismatch: FAIL targets=3 ok=0, exit 1" test "$RC:$(last)" = "1:$P holder=web-1 verdict=FAIL targets=3 ok=0"
check "M1 jump mismatch: only the jump was dialled" test "$(grep -vcE '^-G ' "$LOG")" = 1

# ── M2: first target ok, second target fails its pin (no stop at the first member) ───────────────
run_probe m2 "$CFG_W1" "hk git-data mismatch"
check "M2 web-2 still ok with target kex" has "$P holder=web-1 target=web-2 banner=ok hostkey=ok kex=sntrup761x25519-sha512@openssh.com"
check "M2 git-data hostkey=mismatch kex=unknown with cause=" has "$P holder=web-1 target=git-data banner=ok hostkey=mismatch kex=unknown cause=Host key verification failed."
check "M2 FAIL targets=3 ok=2, exit 1" test "$RC:$(last)" = "1:$P holder=web-1 verdict=FAIL targets=3 ok=2"

# ── M3: the dispatch -- the host list is empty ────────────────────────────────────────────────────
EMPTY_CFG="$SANDBOX/cfg-empty/jump-ssh-config"; mkdir -p "${EMPTY_CFG%/*}"; : > "$EMPTY_CFG"
run_probe m3 "$EMPTY_CFG"
check "M3 empty host list: verdict=FAIL targets=0, exit 1" test "$RC:$(last)" = "1:$P holder=unknown verdict=FAIL targets=0 ok=0"
check "M3 empty host list: nothing was dialled" test "$(grep -vcE '^-G ' "$LOG" || true)" = 0
run_probe m3b ""
check "M3b no BRIDGE_SSH_CONFIG: verdict=FAIL targets=0, exit 1" test "$RC:$(last)" = "1:$P holder=unknown verdict=FAIL targets=0 ok=0"
JUMPLESS="$SANDBOX/cfg-jumpless/jump-ssh-config"; mkdir -p "${JUMPLESS%/*}"
sed '/^Host jump /,/^$/d' "$CFG_W1" > "$JUMPLESS"
run_probe m3c "$JUMPLESS"
check "M3c a config whose first Host is not jump: targets=0 FAIL" test "$RC:$(last)" = "1:$P holder=unknown verdict=FAIL targets=0 ok=0"

# ── M4: banner absent but host key ok ─────────────────────────────────────────────────────────────
run_probe m4 "$CFG_W1" "banner $W2_IP absent"
check "M4 web-2 banner=absent hostkey=ok with target kex" has "$P holder=web-1 target=web-2 banner=absent hostkey=ok kex=sntrup761x25519-sha512@openssh.com"
check "M4 FAIL targets=3 ok=2, exit 1" test "$RC:$(last)" = "1:$P holder=web-1 verdict=FAIL targets=3 ok=2"

# ── M5: the jump hop refuses (soleur-jump@127.0.0.1), the target never runs ───────────────────────
run_probe m5 "$CFG_B" "hk web-2 jumprefused"
check "M5 holder bastion, web-2: hostkey=jump_refused kex=unknown with cause= (the jump's line is not the target's)" has "$P holder=bastion target=web-2 banner=ok hostkey=jump_refused kex=unknown cause=Connection closed by UNKNOWN port 65535"
check "M5 the bastion jump's login is soleur-jump (the refusal the stub prints is soleur-jump@127.0.0.1)" test "$("$REAL_SSH" -G -F "$CFG_B" jump | awk '$1 == "user" { print $2 }')" = soleur-jump
check "M5 FAIL targets=4 ok=3, exit 1" test "$RC:$(last)" = "1:$P holder=bastion verdict=FAIL targets=4 ok=3"

# ── M6: the target's Permission denied line, but `is known and matches` names another alias ───────
run_probe m6 "$CFG_W1" "hk git-data wrongalias"
check "M6 git-data hostkey=unreachable kex=unknown with cause= (a matches line for the wrong alias is not ok)" has "$P holder=web-1 target=git-data banner=ok hostkey=unreachable kex=unknown cause=root@${GD_IP}: Permission denied (publickey)."
check "M6 FAIL, exit 1" test "$RC:$(last)" = "1:$P holder=web-1 verdict=FAIL targets=3 ok=2"

# ── M7: failed target after PQ jump reports kex=unknown (never leaks jump's PQ KEX) ──────────────
run_probe m7 "$CFG_W1" "hk web-2 pqjump_fail"
check "M7 failed ProxyJump target after PQ jump reports hostkey=unreachable kex=unknown with cause=" has "$P holder=web-1 target=web-2 banner=ok hostkey=unreachable kex=unknown cause=ssh: connect to host ${W2_IP} port 22: Connection timed out"
check "M7 FAIL targets=3 ok=2, exit 1" test "$RC:$(last)" = "1:$P holder=web-1 verdict=FAIL targets=3 ok=2"

# ── M8: banner-replay spoof after real host-key match is ignored on both jump and target ─────────
run_probe m8 "$CFG_W1" "hk jump bannerspoof" "hk web-2 bannerspoof"
check "M8 jump banner-replay spoof reports true pre-anchor kex=curve25519-sha256" has "$P holder=web-1 target=jump banner=n/a hostkey=ok kex=curve25519-sha256"
check "M8 target banner-replay spoof reports true pre-anchor kex=curve25519-sha256" has "$P holder=web-1 target=web-2 banner=ok hostkey=ok kex=curve25519-sha256"
check "M8 PASS targets=3 ok=3, exit 0" test "$RC:$(last)" = "0:$P holder=web-1 verdict=PASS targets=3 ok=3"

# ── M9: jump-host banner replay BEFORE Authenticated to is ignored; target's real KEX is reported ─
run_probe m9 "$CFG_W1" "hk web-2 jump_banner_spoof"
check "M9 ProxyJump jump-banner spoof before Authenticated to reports target kex=curve25519-sha256" has "$P holder=web-1 target=web-2 banner=ok hostkey=ok kex=curve25519-sha256"
check "M9 PASS targets=3 ok=3, exit 0" test "$RC:$(last)" = "0:$P holder=web-1 verdict=PASS targets=3 ok=3"

# ── E*: the jump's other failure words, cause= boundaries, and SIGPIPE regressions ───────────────
run_probe e1 "$CFG_W1" "hk jump unreachable"
check "E1 jump unreachable: hostkey=unreachable kex=unknown with cause=, FAIL ok=0" test "$(first)|$RC" = "$P holder=web-1 target=jump banner=n/a hostkey=unreachable kex=unknown cause=ssh: connect to host 127.0.0.1 port 2222: Connection refused|1"
run_probe e2 "$CFG_W1" "hk jump kex"
check "E2 jump closed before a host key: hostkey=kex_closed kex=unknown with cause=, FAIL" test "$(first)|$RC" = "$P holder=web-1 target=jump banner=n/a hostkey=kex_closed kex=unknown cause=kex_exchange_identification: Connection closed by remote host|1"
run_probe e3 "$CFG_W1" "hk jump mismatch"
check "E3 jump Host key verification failed: hostkey=mismatch kex=unknown with cause=" test "$(first)" = "$P holder=web-1 target=jump banner=n/a hostkey=mismatch kex=unknown cause=Host key verification failed."
run_probe e4 "$CFG_W1" "hk web-2 unreachable"
check "E4 a target that never answers: hostkey=unreachable, the next target still runs" test \
  "$(grep -c 'target=git-data banner=ok hostkey=ok kex=sntrup761x25519-sha512@openssh.com' "$OUT")|$(last)" = "1|$P holder=web-1 verdict=FAIL targets=3 ok=2"
run_probe e5 "$CFG_W1" "hk jump blankerr"
check "E5 whitespace-only sanitized JUMP_DIAL_STDERR omits cause= on failed line" test "$(first)|$RC" = "$P holder=web-1 target=jump banner=n/a hostkey=unreachable kex=unknown|1"
run_probe e6 "$CFG_W1" "hk web-2 longerr"
e6_line="$(grep 'target=web-2 ' "$OUT" || true)"
e6_cause="${e6_line#* cause=}"
check "E6 overlong stderr is sanitized and capped at 160 chars" test "$e6_line" != "$e6_cause" -a "${#e6_cause}" = 160
check "E6 capped cause= contains no disallowed ; or \$ characters" bash -c '[[ "$1" != *";"* && "$1" != *"$"* && "$1" == "ssh: connect failed: "* ]]' _ "$e6_cause"
run_probe e7 "$CFG_W1" "gpad all big"
check "E7 holder arm survives >64 KB ssh -G output without SIGPIPE: PASS targets=3 ok=3" test "$RC:$(last)" = "0:$P holder=web-1 verdict=PASS targets=3 ok=3"
run_probe e8 "$CFG_W1" "banner $W2_IP ok255" "banner $GD_IP okbig"
check "E8 holder arm preserves valid banner across ssh exit 255 and >64 KB banner SIGPIPE: PASS" test "$RC:$(last)" = "0:$P holder=web-1 verdict=PASS targets=3 ok=3"

# ── RH*: the via-web-2 rehearsal arm (J-b1, #12867, plan U2) ─────────────────────────────────────
# The rehearsal config is the REAL generator's --rehearsal-via output, written beside the bridge's config as
# <BRIDGE_SSH_CONFIG>.rehearsal (the workflow's own path). The committed holder is read from a sandbox tree's
# tunnel.tf, so the arm's holder gate is driven without touching the repo: the probe, jump-dial.sh and
# jump-holder.sh are copied into it unchanged.
RP="SOLEUR_JUMP_REHEARSAL v=1 via=web-2"
RCFG_DIR="$SANDBOX/cfg-rh"; mkdir -p "$RCFG_DIR"
RBASE="$RCFG_DIR/jump-ssh-config"; gen_cfg web-1 "$RBASE"
bash "$TGEN" --holder bastion --rehearsal-via web-2 --ci-key "$K/ci" --out "$RBASE.rehearsal" --git-data-pin "$GD_PIN" >/dev/null 2>&1 \
  || { printf 'FAIL SETUP: the generator refused --rehearsal-via web-2\n' >&2; exit 1; }
# rh_tree <dir> <holder|-> : a sandbox repo root carrying the probe, its two libraries and a tunnel.tf (or none).
rh_tree() {
  local d="$1" h="$2"
  assert_fixture_dir "$d"
  mkdir -p "$d/apps/web-platform/infra/scripts" "$d/scripts/lib"
  cp "$PROBE" "$d/apps/web-platform/infra/scripts/jump-dial-probe.sh"
  cp "$DIAL_LIB" "$REPO_ROOT/scripts/lib/jump-holder.sh" "$d/scripts/lib/"
  if [[ "$h" != - ]]; then printf 'locals {\n  jump_holder = "%s"\n}\n' "$h" > "$d/apps/web-platform/infra/tunnel.tf"; fi
}
rh_tree "$SANDBOX/rh-web1" web-1
rh_tree "$SANDBOX/rh-bastion" bastion
rh_tree "$SANDBOX/rh-none" -
# run_rh <name> <tree> <base-cfg> [scenario...] -- the probe from <tree> with JUMP_PROBE_ARM=via-web-2.
run_rh() {
  local name="$1" tree="$2" cfg="$3"; shift 3
  local d="$SANDBOX/run-$name" l
  assert_fixture_dir "$d"; mkdir -p "$d"; : > "$d/scenario"
  for l in "$@"; do printf '%s\n' "$l" >> "$d/scenario"; done
  : > "$d/argv"; : > "$d/summary"
  OUT="$d/out"; LOG="$d/argv"; SUM="$d/summary"; RC=0
  env -i PATH="$BIN:/usr/bin:/bin" HOME="$d" TMPDIR="$d" REAL_SSH="$REAL_SSH" STUB_LOG="$d/argv" \
    STUB_SCENARIO="$d/scenario" BRIDGE_SSH_CONFIG="$cfg" GITHUB_STEP_SUMMARY="$d/summary" JUMP_PROBE_ARM=via-web-2 \
    bash --noprofile --norc "$tree/apps/web-platform/infra/scripts/jump-dial-probe.sh" > "$OUT" 2>"$d/err" || RC=$?
}
rlast() { grep '^SOLEUR_JUMP_REHEARSAL ' "$OUT" | tail -n 1; }
rstages() { grep '^SOLEUR_JUMP_REHEARSAL .* stage=' "$OUT" | sed -E 's/.* stage=([a-z0-9-]+) .*/\1/' | paste -sd' ' -; }
ndials() { grep -vcE '^-G ' "$LOG" || true; }
dials_of() { grep -cE -- "-o PreferredAuthentications=none $1 true\$" "$LOG" || true; }
W1T="$SANDBOX/rh-web1"

run_rh rh1 "$W1T" "$RBASE"
check "RH1 all stages ok: exit 0, verdict=PASS reason=ok hops=3 targets=3 ok=3" test "$RC:$(rlast)" = "0:$RP verdict=PASS reason=ok hops=3 targets=3 ok=3"
check "RH1 stage order: via-entry via-web-2 jump web-1 web-2 git-data" test "$(rstages)" = "via-entry via-web-2 jump web-1 web-2 git-data"
check "RH1 the hop and bastion lines" test "$(grep '^SOLEUR_JUMP_REHEARSAL .* stage=' "$OUT" | sed -n '1,3p' | paste -sd'|' -)" = \
  "$RP stage=via-entry hostkey=ok|$RP stage=via-web-2 hostkey=ok|$RP stage=jump hostkey=ok"
check "RH1 a target line carries its banner" has "$RP stage=web-1 banner=ok hostkey=ok"
check "RH1 no SOLEUR_JUMP_DIAL line is printed by the rehearsal (Ruling C)" test "$(grep -c '^SOLEUR_JUMP_DIAL ' "$OUT" || true)" = 0
check "RH1 every dial reads the rehearsal config, never the bridge's" test "$(grep -vE '^-G ' "$LOG" | grep -cvF -- "-F $RBASE.rehearsal " || true)" = 0
# shellcheck disable=SC2016  # the single-quoted body is expanded by the inner bash
check "RH1 no dial offers an identity or overrides a pin on the command line" \
  bash -c 'test -s "$1" && ! grep -qE -- "(^| )-i |IdentityFile|StrictHostKeyChecking|UserKnownHostsFile|HostKeyAlias|HostKeyAlgorithms|ProxyCommand|-J " < <(grep -vE "^-G " "$1")' _ "$LOG"
check "RH1 the step summary carries the rehearsal lines" test \
  "$(grep '^SOLEUR_JUMP_REHEARSAL ' "$SUM" | paste -sd'|' -)" = "$(grep '^SOLEUR_JUMP_REHEARSAL ' "$OUT" | paste -sd'|' -)"
check "RH1 the dial log is the rehearsal file's own sibling (teardown.sh shreds it)" test -f "$RBASE.rehearsal.dial.log"

run_rh rh2 "$SANDBOX/rh-bastion" "$RBASE"
check "RH2 committed holder bastion: FAIL reason=holder_not_web_1 hops=0 targets=0 ok=0, exit 1" test "$RC:$(rlast)" = "1:$RP verdict=FAIL reason=holder_not_web_1 hops=0 targets=0 ok=0"
check "RH2 holder bastion: nothing is dialled" test "$(ndials)" = 0
run_rh rh2b "$SANDBOX/rh-none" "$RBASE"
check "RH2b holder unreadable (no tunnel.tf): holder_not_web_1, nothing dialled" test "$RC:$(rlast):$(ndials)" = "1:$RP verdict=FAIL reason=holder_not_web_1 hops=0 targets=0 ok=0:0"

# config_refused: no rehearsal file; the bridge's own (non-rehearsal) config; an extra hop; a missing target.
NORH="$SANDBOX/cfg-norh/jump-ssh-config"; mkdir -p "${NORH%/*}"; gen_cfg web-1 "$NORH"
run_rh rh3a "$W1T" "$NORH"
check "RH3a no rehearsal file: FAIL reason=config_refused, nothing dialled" test "$RC:$(rlast):$(ndials)" = "1:$RP verdict=FAIL reason=config_refused hops=0 targets=0 ok=0:0"
for v in plain extrahop notarget; do
  cv="$SANDBOX/cfg-$v/jump-ssh-config"; mkdir -p "${cv%/*}"; cp "$RBASE" "$cv"
  case "$v" in
    plain) cp "$CFG_B" "$cv.rehearsal" ;;
    extrahop) sed 's/^Host \*$/Host via-extra\n  HostName 10.0.1.99\n\nHost */' "$RBASE.rehearsal" > "$cv.rehearsal" ;;
    notarget) sed '/^Host git-data /,/^$/d' "$RBASE.rehearsal" > "$cv.rehearsal" ;;
  esac
  run_rh "rh3-$v" "$W1T" "$cv"
  check "RH3 ($v) a rehearsal file of the wrong shape: config_refused, nothing dialled" test "$RC:$(rlast):$(ndials)" = "1:$RP verdict=FAIL reason=config_refused hops=0 targets=0 ok=0:0"
done

run_rh rh4 "$W1T" "$RBASE" "hk via-entry otherkey"
check "RH4 via-entry presents another key: reason=hop_hostkey_mismatch ok=0, exit 1" test "$RC:$(rlast)" = "1:$RP verdict=FAIL reason=hop_hostkey_mismatch hops=3 targets=3 ok=0"
check "RH4 stops at the first failure: only via-entry was dialled" test "$(rstages):$(ndials)" = "via-entry:1"
run_rh rh5 "$W1T" "$RBASE" "hk via-web-2 unreachable"
check "RH5 via-web-2 unreachable: reason=hop_failed" test "$(rlast)" = "$RP verdict=FAIL reason=hop_failed hops=3 targets=3 ok=0"
check "RH5 the via-web-2 line names a failure word, not ok" grep -qE "^$RP stage=via-web-2 hostkey=(refused|unreachable)\$" "$OUT"
run_rh rh6 "$W1T" "$RBASE" "hk jump mismatch"
check "RH6 the bastion's key differs from the pin: reason=bastion_hostkey_mismatch" test "$(rlast)" = "$RP verdict=FAIL reason=bastion_hostkey_mismatch hops=3 targets=3 ok=0"
check "RH6 the earlier stages were re-checked once (via-entry and via-web-2 dialled twice)" test "$(dials_of via-entry)$(dials_of via-web-2)" = 22
run_rh rh7 "$W1T" "$RBASE" "hk jump mismatch" "hkn via-web-2 2 mismatch"
check "RH7 a hop that fails its re-check takes the reason: hop_hostkey_mismatch" test "$(rlast)" = "$RP verdict=FAIL reason=hop_hostkey_mismatch hops=3 targets=3 ok=0"
run_rh rh8 "$W1T" "$RBASE" "hk jump unreachable"
check "RH8 the bastion does not answer through web-2: reason=bastion_refused" test "$(rlast)" = "$RP verdict=FAIL reason=bastion_refused hops=3 targets=3 ok=0"
run_rh rh9 "$W1T" "$RBASE" "hk web-2 mismatch"
check "RH9 a target's key differs: reason=target_hostkey_mismatch ok=1" test "$(rlast)" = "$RP verdict=FAIL reason=target_hostkey_mismatch hops=3 targets=3 ok=1"
check "RH9 stops at the first failing target: git-data is never dialled" test "$(dials_of git-data)" = 0
run_rh rh10 "$W1T" "$RBASE" "hk web-1 bastionrefused"
check "RH10 the bastion refuses the CI key as soleur-jump: reason=bastion_refused ok=0" test "$(rlast)" = "$RP verdict=FAIL reason=bastion_refused hops=3 targets=3 ok=0"
run_rh rh11 "$W1T" "$RBASE" "hk git-data permitopen"
check "RH11 the bastion's PermitOpen refuses a target: reason=bastion_refused ok=2" test "$(rlast)" = "$RP verdict=FAIL reason=bastion_refused hops=3 targets=3 ok=2"
run_rh rh12 "$W1T" "$RBASE" "hk git-data unreachable"
check "RH12 a target that never answers: reason=target_unreachable ok=2" test "$(rlast)" = "$RP verdict=FAIL reason=target_unreachable hops=3 targets=3 ok=2"
run_rh rh13 "$W1T" "$RBASE" "banner $W2_IP absent"
check "RH13 a target with no SSH banner: reason=target_unreachable ok=1" test "$(rlast)" = "$RP verdict=FAIL reason=target_unreachable hops=3 targets=3 ok=1"
run_rh rh13b "$W1T" "$RBASE" "banner $W2_IP ok255"
check "RH13b a banner read before a hop closes (ssh 255 under pipefail) still counts: PASS ok=3" test "$(rlast)" = "$RP verdict=PASS reason=ok hops=3 targets=3 ok=3"
run_rh rh13c "$W1T" "$RBASE" "gpad all big"
check "RH13c rehearsal arm survives >64 KB ssh -G output without SIGPIPE: PASS ok=3" test "$RC:$(rlast)" = "0:$RP verdict=PASS reason=ok hops=3 targets=3 ok=3"
# The holder arm is byte-unchanged: JUMP_PROBE_ARM=holder prints exactly what no arm prints.
run_probe rh14a "$CFG_W1"; H_UNSET="$(cat "$OUT")"
d="$SANDBOX/run-rh14b"; mkdir -p "$d"; : > "$d/scenario"
env -i PATH="$BIN:/usr/bin:/bin" HOME="$d" TMPDIR="$d" REAL_SSH="$REAL_SSH" STUB_LOG="$d/argv" STUB_SCENARIO="$d/scenario" \
  BRIDGE_SSH_CONFIG="$CFG_W1" JUMP_PROBE_ARM=holder bash --noprofile --norc "$PROBE" > "$d/out" 2>/dev/null || true
check "RH14 JUMP_PROBE_ARM=holder prints byte-for-byte what an unset arm prints (SOLEUR_JUMP_DIAL unchanged)" test "$(cat "$d/out")" = "$H_UNSET"
d="$SANDBOX/run-rh15"; mkdir -p "$d"; : > "$d/scenario"; rc=0
env -i PATH="$BIN:/usr/bin:/bin" HOME="$d" TMPDIR="$d" REAL_SSH="$REAL_SSH" STUB_LOG="$d/argv" STUB_SCENARIO="$d/scenario" \
  BRIDGE_SSH_CONFIG="$CFG_W1" JUMP_PROBE_ARM=sideways bash --noprofile --norc "$PROBE" > "$d/out" 2>/dev/null || rc=$?
check "RH15 an unknown arm exits non-zero and prints no SOLEUR_ line" test "$rc:$(grep -c '^SOLEUR_' "$d/out" || true)" = "2:0"
# The reason vocabulary is closed: the probe emits exactly the nine words of plan U2.
rh_words="$(sed -nE 's/^RH_REASONS="([a-z_0-9 ]+)"$/\1/p' "$PROBE" | tr ' ' '\n' | sort | paste -sd' ' -)"
check "RH16 the rehearsal's reason set (RH_REASONS, enforced by rh_finish) is exactly plan U2's nine words" test "$rh_words" = \
  "bastion_hostkey_mismatch bastion_refused config_refused holder_not_web_1 hop_failed hop_hostkey_mismatch ok target_hostkey_mismatch target_unreachable"

# ── C*: the stub's text is the text jump-dial.sh matches (its defining source) ────────────────────
# shellcheck disable=SC2016  # the single-quoted text is the literal source line to find
check "C1 jump-dial.sh anchors the matches line the stub prints" grep -qF 'grep -qxF "debug1: Host '"'"'$hka'"'"' is known and matches the $label host key."' "$DIAL_LIB"
# shellcheck disable=SC2016
check "C2 jump-dial.sh matches the <user>@<hostname>: Permission denied ( prefix the stub prints" grep -qF 'p="$user@$hostname: Permission denied ("' "$DIAL_LIB"
check "C3 jump-dial.sh maps ecdsa-sha2-nistp256 to ECDSA and ssh-ed25519 to ED25519 (the stub's labels)" \
  bash -c 'grep -qF "ecdsa-sha2-nistp256) label=ECDSA ;;" "$1" && grep -qF "ssh-ed25519) label=ED25519 ;;" "$1"' _ "$DIAL_LIB"
check "C4 jump-dial.sh counts Host key verification failed and REMOTE HOST IDENTIFICATION HAS CHANGED as a mismatch" \
  grep -qF "Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED" "$DIAL_LIB"
# shellcheck disable=SC2016
check "C5 the probe sources the shared jump-dial.sh (one check for the bridge and the probe)" grep -qE '^source "\$REPO_ROOT/scripts/lib/jump-dial\.sh"$' "$PROBE"
# shellcheck disable=SC2016
check "C6 the bridge up-check sources the same jump-dial.sh" grep -qF 'source "$GITHUB_WORKSPACE/scripts/lib/jump-dial.sh"' "$BRIDGE_DIR/action.yml"
check "C7 the verdict prefix is the v=1 contract the runbook and the plan cite" grep -qxF 'PREFIX="SOLEUR_JUMP_DIAL v=1"' "$PROBE"
check "C8 jump-dial.sh matches the debug1: kex: algorithm: prefix the stub prints" grep -qF 'debug1: kex: algorithm: ' "$DIAL_LIB"

# ── W*: the workflow's shape (F6) ─────────────────────────────────────────────────────────────────
if [[ -r "$WF" ]]; then
  wf_out="$(python3 -I - "$WF" <<'PY'
import re, sys
import yaml
p = sys.argv[1]
text = open(p).read()
d = yaml.safe_load(text)
on = d.get(True, d.get("on"))
def row(name, ok, why=""):
    print(("OK " if ok else "BAD ") + name + ("" if ok else " :: " + why))
inp = ((on or {}).get("workflow_dispatch") or {}).get("inputs") or {} if isinstance(on, dict) else {}
arm = inp.get("arm") or {}
row("W1 on: workflow_dispatch only, with one input `arm`: a choice of holder|via-web-2, default holder", isinstance(on, dict) and list(on) == ["workflow_dispatch"] and list(inp) == ["arm"] and arm.get("type") == "choice" and arm.get("options") == ["holder", "via-web-2"] and arm.get("default") == "holder", repr(on))
row("W2 permissions: contents read, nothing else", d.get("permissions") == {"contents": "read"}, repr(d.get("permissions")))
c = d.get("concurrency") or {}
row("W3 concurrency group jump-dial-probe without cancel-in-progress", c.get("group") == "jump-dial-probe" and c.get("cancel-in-progress") is False, repr(c))
jobs = d.get("jobs") or {}
row("W4 exactly one job", len(jobs) == 1, repr(list(jobs)))
j = list(jobs.values())[0] if jobs else {}
row("W5 the job runs on main only", str(j.get("if", "")).replace(" ", "") == "github.ref=='refs/heads/main'", repr(j.get("if")))
row("W6 the job grants no permission of its own", "permissions" not in j, repr(j.get("permissions")))
steps = j.get("steps") or []
uses = [str(s.get("uses", "")) for s in steps]
row("W7 checkout is pinned to a full commit SHA", any(re.fullmatch(r"actions/checkout@[0-9a-f]{40}", u) for u in uses), repr(uses))
bi = [i for i, s in enumerate(steps) if s.get("uses") == "./.github/actions/cf-tunnel-ssh-bridge"]
row("W8 one bridge step", len(bi) == 1, repr(bi))
b = steps[bi[0]] if bi else {}
w = b.get("with") or {}
row("W9 the bridge runs in bash mode with server-ip from a step output, not a literal", str(w.get("server-ip", "")).startswith("${{ steps.") , repr(w.get("server-ip")))
row("W10 the bridge gets the git-data PIN, never a git-data key, and exact allowed-hosts web-1,web-2,git-data", "git-data-pin" in w and "git-data-key" not in w and w.get("allowed-hosts") == "web-1,web-2,git-data", repr((sorted(w), w.get("allowed-hosts"))))
pi = [i for i, s in enumerate(steps) if "git-data-flag-precheck.sh" in str(s.get("run", ""))]
row("W11 the pin is written (precheck FLAG_MODE pin_only) before the bridge", len(pi) == 1 and bi and pi[0] < bi[0] and (steps[pi[0]].get("env") or {}).get("FLAG_MODE") == "pin_only", repr(pi))
si = [i for i, s in enumerate(steps) if "${{" not in str(s.get("with", {}).get("server-ip", "x")) and "--print-web-targets" in str(s.get("run", ""))]
row("W12 server-ip is web-1's row of the generator's own target table", len(si) == 1 and bi and si[0] < bi[0], repr(si))
qi = [i for i, s in enumerate(steps) if re.search(r"(^|\s)bash apps/web-platform/infra/scripts/jump-dial-probe\.sh(\s|$)", str(s.get("run", "")))]
row("W13 the probe runs after the bridge", len(qi) == 1 and bi and qi[0] > bi[0], repr(qi))
ti = [i for i, s in enumerate(steps) if "cf-tunnel-ssh-bridge/teardown.sh" in str(s.get("run", ""))]
row("W14 teardown.sh is the LAST step, if: always()", len(ti) == 1 and ti[0] == len(steps) - 1 and "always()" in str(steps[ti[0]].get("if", "")), repr(ti))
row("W15 no write: no doppler secrets set, no gh issue/pr, no terraform", not re.search(r"doppler secrets set|gh (issue|pr|api)|terraform (apply|plan|import)", text), "")
row("W16 the probe never fetches the git-data root key", "GIT_DATA_ROOT" not in text, "")
ri = [i for i, s in enumerate(steps) if "--rehearsal-via" in str(s.get("run", ""))]
r = steps[ri[0]] if len(ri) == 1 else {}
rrun = str(r.get("run", ""))
row("W17 one rehearsal-config step, after the bridge and before the probe, only when arm is via-web-2", len(ri) == 1 and bi and qi and bi[0] < ri[0] < qi[0] and str(r.get("if", "")).replace(" ", "") == "inputs.arm=='via-web-2'", repr(ri))
row("W18 it writes <BRIDGE_SSH_CONFIG>.rehearsal with --holder bastion --rehearsal-via web-2, the bridge's CI key and the git-data pin, never a git-data key", all(x in rrun for x in ['--holder bastion', '--rehearsal-via web-2', '--ci-key "${CI_SSH_KEYFILE:?', '--out "${BRIDGE_SSH_CONFIG:?', '}.rehearsal"', '--git-data-pin']) and "--git-data-key" not in rrun, rrun)
q = steps[qi[0]] if qi else {}
row("W19 the probe step passes the arm as JUMP_PROBE_ARM from the input", str((q.get("env") or {}).get("JUMP_PROBE_ARM", "")).replace(" ", "") == "${{inputs.arm}}", repr(q.get("env")))
row("W20 the job runs on ubuntu-latest or ubuntu-26.04 (OpenSSH >= 9.9 for mlkem768x25519-sha256, #13777)", j.get("runs-on") in ("ubuntu-latest", "ubuntu-26.04"), repr(j.get("runs-on")))
PY
)" || wf_out="BAD W0 the workflow did not parse"
  while IFS= read -r l; do
    case "$l" in OK\ *) _report "${l#OK }" ok ;; BAD\ *) _report "${l#BAD }" bad ;; esac
  done <<<"$wf_out"
  check "W0 the workflow parser printed every row (20)" test "$(grep -cE '^(OK|BAD) W' <<<"$wf_out")" = 20
else
  _report "W0 .github/workflows/jump-dial-probe.yml exists" bad
fi

# ── Floor: an assertion block that stops running must not read green ──────────────────────────────
FLOOR=114  # measured 2026-12-26: 113 prior + 1 (#13777 W20 runner >= Ubuntu 26.04 / OpenSSH 9.9 for ML-KEM) = 114
total=$((pass + fail))
if (( total < FLOOR )); then _report "floor: $total assertions ran, floor $FLOOR" bad; fi

echo "jump-dial-probe.test.sh: $pass passed, $fail failed ($total assertions, floor $FLOOR)"
if (( fail )); then printf '  - %s\n' "${FAILURES[@]}" >&2; exit 1; fi
