#!/usr/bin/env bash
# Guard 1 (J-a, #12867, ADR-327) for .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh, the
# bridge's ONLY ssh_config writer.
#
# PROPERTY. For each holder in {web-1, bastion} and each host row listed below, what
# `ssh -G -F <generated> <host>` RESOLVES (not what the file contains) is:
#   every host   stricthostkeychecking true; its own user, hostkeyalias and hostkeyalgorithms;
#                userknownhostsfile = <out>.known_hosts; globalknownhostsfile /dev/null;
#                updatehostkeys false; EXACTLY ONE identityfile, equal to that host's key;
#                forwardagent no; permitlocalcommand no; checkhostip no; batchmode yes;
#                identitiesonly yes; controlpath none; the deny-list (proxycommand, localcommand,
#                remotecommand, knownhostscommand) is none or absent.
#   jump class   (jump, the holder's name, the holder's private address): no proxyjump, port 2222,
#                hostname 127.0.0.1, clearallforwardings no.
#   target class (every other target): proxyjump jump, port 22, hostname <private ip>,
#                clearallforwardings yes.
# REHEARSAL (J-b1, #12867, plan U2): with `--holder bastion --rehearsal-via web-2` the jump class
# (jump, bastion, 10.0.1.70) resolves hostname 10.0.1.70, port 22, proxyjump via-web-2; `via-entry`
# resolves the web-1 jump-class row (127.0.0.1:2222, web-1's login, alias and pin); `via-web-2`
# resolves web-2's login, alias and pin at 10.0.1.11:22 with proxyjump via-entry; every target row
# is unchanged. Without the flag the output is byte-identical to J-a's golden (V-rows).
# The known_hosts holds exactly one line per alias and that line's key equals the pin. The set of
# `Host` patterns in the output equals the listed rows exactly.
#
# Learnings applied: ssh_config is first-match, but a LATER block can still add an option an earlier
# block left unset and can add to accumulating options (IdentityFile), so the rows read the resolved
# value; one row runs the generator in place over the committed pins with the real
# write-known-hosts.sh and the real `ssh -G` (2026-10-15: a stubbed step hid that the pin writer and
# the pin reader never met); every constant the generator repeats is cross-checked against its
# defining source (C* rows).
#
# Every key here is GENERATED AT TEST TIME (cq-test-fixtures-synthesized-only), except the committed
# web-1/web-2 pins, which row L1 reads as the real production input.
#
# Rows: H* per-host resolved values; K* known_hosts; P* shapes (pin-only git-data, no git-data,
# header-only bastion pin); R* refusals; L1 in-place; M1-M9 the Guard 1 mutation matrix (each drives
# the mutated input and asserts the NAMED row goes red); X* harness rows; V* the J-b1 rehearsal rows
# and MV*/XV* their mutation and harness rows; C* cross-checks.
# shellcheck disable=SC2016
# ^ single-quoted `$`-bearing patterns below are literal regexes over source files.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BRIDGE_DIR="$REPO_ROOT/.github/actions/cf-tunnel-ssh-bridge"
GEN="$BRIDGE_DIR/write-ssh-config.sh"
WKH="$BRIDGE_DIR/write-known-hosts.sh"
INFRA="$REPO_ROOT/apps/web-platform/infra"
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

[[ -r "$GEN" ]] || { printf 'FAIL: generator not readable at %s\n' "$GEN" >&2; exit 1; }
[[ -r "$WKH" ]] || { printf 'FAIL: write-known-hosts.sh not readable at %s\n' "$WKH" >&2; exit 1; }
command -v ssh-keygen >/dev/null || { printf 'FAIL: ssh-keygen required\n' >&2; exit 1; }
REAL_SSH="$(command -v ssh)" || { printf 'FAIL: ssh required (the rows read ssh -G)\n' >&2; exit 1; }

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

SANDBOX="$(mktemp -d -t writesshcfg.XXXXXXXX)"
assert_fixture_dir "$SANDBOX"
trap 'chmod -R u+w "$SANDBOX" 2>/dev/null; rm -rf "$SANDBOX"' EXIT

# ── Expected tables (literal here, each value cross-checked against its source in the C* rows) ──
JUMP_PORT=2222
# The web addresses are READ from variables.tf's web_hosts default (their defining source) rather than
# repeated: web-hosts-generic.test.sh ratchets the repo-wide count of web-1's address literal, and the
# generator's target table is its one literal site. git-data's and the bastion's are literal here and
# cross-checked against git-data.tf / bastion.tf in rows C2 / C3.
src_web="$(python3 - "$INFRA/variables.tf" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r'(?ms)^variable "web_hosts" \{\n(.*?)^\}', s)
body = m.group(1)
d = re.search(r'(?ms)^  default = \{\n(.*?)^  \}', body).group(1)
for k, ip in re.findall(r'^\s*"([a-z0-9-]+)"\s*=\s*\{[^}\n]*private_ip\s*=\s*"([0-9.]+)"', d, re.M):
    print(k, ip)
PY
)"
[[ -n "$src_web" ]] || { printf 'FAIL: could not read the web_hosts default from variables.tf\n' >&2; exit 1; }
declare -A ADDR=([git-data]=10.0.1.20 [bastion]=10.0.1.70)
while read -r _k _ip; do ADDR[$_k]="$_ip"; done <<<"$src_web"
declare -A USERN=([web-1]=root [web-2]=root [git-data]=root [bastion]=soleur-jump)
declare -A ALG=([web-1]=ecdsa-sha2-nistp256 [web-2]=ecdsa-sha2-nistp256 [git-data]=ssh-ed25519 [bastion]=ssh-ed25519)
WEB_TARGETS=(web-1 web-2)

# ── Synthesized keys ───────────────────────────────────────────────────────────────────────────
K="$SANDBOX/keys"; mkdir -p "$K"
for n in web-1 web-2; do ssh-keygen -q -t ecdsa -b 256 -N '' -C '' -f "$K/$n" >/dev/null; done
for n in bastion bastion-alt git-data ci gd-client; do ssh-keygen -q -t ed25519 -N '' -C '' -f "$K/$n" >/dev/null; done
publine() { cut -d' ' -f1,2 "$K/$1.pub"; }
CI_KEY="$K/ci"
GD_KEY="$K/gd-client"
GD_PIN="$K/git-data.pin"
{ echo '# git-data pin (synthesized)'; publine git-data; } > "$GD_PIN"
{ publine git-data; publine bastion; } > "$K/two.pin"

# build_tree <dir> <bastion-mode: key|alt|header|absent>
# A sandbox repo holding copies of the generator and the pin writer plus synthesized pins. The
# generator resolves its pins relative to its own location, so a copy here reads these pins.
build_tree() {
  local d="$1" bmode="$2"
  assert_fixture_dir "$d"
  mkdir -p "$d/.github/actions/cf-tunnel-ssh-bridge" "$d/apps/web-platform/infra"
  cp "$GEN" "$d/.github/actions/cf-tunnel-ssh-bridge/"
  cp "$WKH" "$d/.github/actions/cf-tunnel-ssh-bridge/"
  local n
  for n in web-1 web-2; do
    { echo "# $n pin (synthesized)"; publine "$n"; } > "$d/apps/web-platform/infra/$n-ssh-host-key.pub"
  done
  case "$bmode" in
    key)    { echo '# bastion pin (synthesized)'; publine bastion; } > "$d/apps/web-platform/infra/bastion-ssh-host-key.pub" ;;
    alt)    { echo '# bastion pin (synthesized, alternate)'; publine bastion-alt; } > "$d/apps/web-platform/infra/bastion-ssh-host-key.pub" ;;
    header) printf '# bastion pin: header only (the T2 draft shape)\n# no key line until capture\n' > "$d/apps/web-platform/infra/bastion-ssh-host-key.pub" ;;
    absent) : ;;
  esac
}
TREE="$SANDBOX/tree"; build_tree "$TREE" key
TGEN="$TREE/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"

# gen <generator> <out> <args...> -- sets RC, ERR
gen() {
  local g="$1" out="$2"; shift 2
  set +e
  bash "$g" --out "$out" "$@" >"$SANDBOX/gen.stdout" 2>"$SANDBOX/gen.stderr"
  RC=$?
  set -e
  ERR="$(<"$SANDBOX/gen.stderr")"
}

# ── The resolved-value checker ─────────────────────────────────────────────────────────────────
SSH_BIN="$REAL_SSH"
# Compute the expected hybrid-PQ-first KexAlgorithms list from the local ssh binary (same filter as the generator).
_local_kex_raw="$("$REAL_SSH" -Q kex </dev/null 2>/dev/null | tr -d '\r' || true)"
EXPECTED_KEX=""
for _alg in mlkem768x25519-sha256 sntrup761x25519-sha512 sntrup761x25519-sha512@openssh.com curve25519-sha256 curve25519-sha256@libssh.org; do
  if grep -qxF -- "$_alg" <<<"$_local_kex_raw"; then
    EXPECTED_KEX="${EXPECTED_KEX:+$EXPECTED_KEX,}$_alg"
  fi
done
[[ "$EXPECTED_KEX" =~ ^(mlkem768x25519-sha256|sntrup761x25519-sha512(@openssh\.com)?)(,|$) ]] \
  || { printf 'FAIL: local ssh lacks hybrid-PQ KEX (%s)\n' "$EXPECTED_KEX" >&2; exit 1; }
# resolve <cfg> <host> -> stdout of ssh -G (stderr discarded: -G prints a tty notice there).
resolve() { "$SSH_BIN" -G -F "$1" "$2" 2>/dev/null || true; }

# check_host <cfg> <host> <class jump|target> <name> <identity> [kh] [want-kex] -> sets VERR (empty when compliant).
# [kh] is the known_hosts path the host must resolve (default <cfg>.known_hosts; a mutated copy of a
# config still points at its original's known_hosts). `ssh -G` omits controlpath when it is none.
# <name> is the table key whose user / alias / algorithm / address the host must resolve to.
check_host() {
  local cfg="$1" host="$2" class="$3" name="$4" ident="$5" kh="${6:-$1.known_hosts}" wkex="${7:-$EXPECTED_KEX}" g ids nid v
  VERR=""
  g="$(resolve "$cfg" "$host")"
  if [[ -z "$g" ]]; then VERR=" resolve_empty"; return; fi
  val() { awk -v k="$1" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' <<<"$g"; }
  has() { awk -v k="$1" '$1 == k { f = 1 } END { exit !f }' <<<"$g"; }
  want() { v="$(val "$1")"; [[ "$v" == "$2" ]] || VERR+=" $1=[$v]want[$2]"; }
  want stricthostkeychecking true
  want user "${USERN[$name]}"
  want hostkeyalias "$name"
  want hostkeyalgorithms "${ALG[$name]}"
  want kexalgorithms "$wkex"
  want userknownhostsfile "$kh"
  want globalknownhostsfile /dev/null
  want updatehostkeys false
  want forwardagent no
  want permitlocalcommand no
  want checkhostip no
  want batchmode yes
  want identitiesonly yes
  want serveraliveinterval 30   # K (review 2026-12-08): 30 s x 6, the pre-J-a forward budget
  want serveralivecountmax 6
  if has controlpath; then v="$(val controlpath)"; [[ "$v" == none ]] || VERR+=" controlpath=[$v]want[none|absent]"; fi
  ids="$(awk '$1 == "identityfile" { $1 = ""; sub(/^ /, ""); print }' <<<"$g")"
  nid="$(grep -c '' <<<"$ids" || true)"; [[ -n "$ids" ]] || nid=0
  [[ "$nid" == 1 ]] || VERR+=" identityfile_count=[$nid]"
  [[ "$ids" == "$ident" ]] || VERR+=" identityfile=[${ids//$'\n'/,}]want[$ident]"
  local d
  for d in proxycommand localcommand remotecommand knownhostscommand; do
    if has "$d"; then v="$(val "$d")"; [[ "$v" == none ]] || VERR+=" deny:$d=[$v]"; fi
  done
  if [[ "$class" == jump ]]; then
    has proxyjump && VERR+=" proxyjump=[$(val proxyjump)]want[absent]"
    want port "$JUMP_PORT"
    want hostname 127.0.0.1
    want clearallforwardings no
  elif [[ "$class" == bjump ]]; then  # bash-mode jump (--allowed-hosts set): no -L forwards opened
    has proxyjump && VERR+=" proxyjump=[$(val proxyjump)]want[absent]"
    want port "$JUMP_PORT"
    want hostname 127.0.0.1
    want clearallforwardings yes
  elif [[ "$class" == rjump ]]; then  # the rehearsal's jump: the bastion itself, reached through via-web-2
    want proxyjump via-web-2
    want port 22
    want hostname "${ADDR[$name]}"
    want clearallforwardings no
  elif [[ "$class" == hop ]]; then    # the rehearsal's web-2 hop, reached through via-entry
    want proxyjump via-entry
    want port 22
    want hostname "${ADDR[$name]}"
    want clearallforwardings yes
  else
    want proxyjump jump
    want port 22
    want hostname "${ADDR[$name]}"
    want clearallforwardings yes
  fi
  return 0
}

# rows_for <holder> [git-data] [jump-class] -> "host class name" lines (the Guard 1 row table)
rows_for() {
  local h="$1" gd="${2:-}" jc="${3:-jump}" t
  printf "%s $jc %s\n" jump "$h" "$h" "$h" "${ADDR[$h]}" "$h"
  for t in "${WEB_TARGETS[@]}"; do
    [[ "$t" == "$h" ]] && continue
    printf '%s target %s\n' "$t" "$t" "${ADDR[$t]}" "$t"
  done
  if [[ -n "$gd" ]]; then printf '%s target %s\n' git-data git-data "${ADDR[git-data]}" git-data; fi
}
# patterns_expected <holder> [git-data] -> sorted Host patterns
patterns_expected() {
  { awk '{ print $1 }' <<<"$(rows_for "$@")"; echo '*'; } | sort
}
patterns_parsed() { awk '$1 == "Host" { for (i = 2; i <= NF; i++) print $i }' "$1" | sort; }

# verify_config <cfg> <holder> <gd-mode: key|pin|none> [kh] [jump-class] -> sets VFAIL (newline list of "host:detail")
verify_config() {
  local cfg="$1" h="$2" gdm="$3" kh="${4:-$1.known_hosts}" jc="${5:-jump}" host class name ident gdflag=""
  VFAIL=""
  [[ "$gdm" != none ]] && gdflag=git-data
  if [[ "$(patterns_parsed "$cfg")" != "$(patterns_expected "$h" "$gdflag" "$jc")" ]]; then
    VFAIL+="patterns:Host patterns parsed != listed rows [$(patterns_parsed "$cfg" | paste -sd' ' -)]"$'\n'
  fi
  while read -r host class name; do
    ident="$CI_KEY"
    if [[ "$name" == git-data ]]; then
      if [[ "$gdm" == key ]]; then ident="$GD_KEY"; else ident=none; fi
    fi
    check_host "$cfg" "$host" "$class" "$name" "$ident" "$kh"
    if [[ "$name" == git-data && "$gdm" == pin ]]; then
      local g; g="$(resolve "$cfg" "$host")"
      awk '$1 == "preferredauthentications" && $2 == "none" { f = 1 } END { exit !f }' <<<"$g" \
        || VERR+=" pinonly:preferredauthentications!=none"
    fi
    [[ -z "$VERR" ]] || VFAIL+="$host:$VERR"$'\n'
  done <<<"$(rows_for "$h" "$gdflag" "$jc")"
  return 0
}

# check_kh <kh> <holder> <gd yes|no> [pin-tree] -> sets KERR
check_kh() {
  local kh="$1" h="$2" gd="$3" tree="${4:-$TREE}" a want got n aliases
  KERR=""
  [[ -f "$kh" ]] || { KERR=" known_hosts_missing"; return 0; }
  aliases=("$h")
  for a in "${WEB_TARGETS[@]}"; do [[ "$a" == "$h" ]] || aliases+=("$a"); done
  [[ "$gd" == yes ]] && aliases+=(git-data)
  for a in "${aliases[@]}"; do
    n="$(awk -v a="$a" '$1 == a' "$kh" | grep -c '' || true)"
    [[ "$n" == 1 ]] || { KERR+=" $a:lines=$n"; continue; }
    got="$(awk -v a="$a" '$1 == a { print $2 " " $3 }' "$kh")"
    if [[ "$a" == git-data ]]; then want="$(awk '!/^[[:space:]]*#/ && NF' "$GD_PIN")"
    else want="$(awk '!/^[[:space:]]*#/ && NF' "$tree/apps/web-platform/infra/$a-ssh-host-key.pub")"; fi
    [[ "$got" == "$want" ]] || KERR+=" $a:key!=pin"
  done
  n="$(grep -c '' "$kh" || true)"
  [[ "$n" == "${#aliases[@]}" ]] || KERR+=" total_lines=$n want ${#aliases[@]}"
  return 0
}

# ── H/K: the main rows, both holders, git-data with key and pin ───────────────────────────────
declare -A CFG
for h in web-1 bastion; do
  out="$SANDBOX/$h.cfg"
  gen "$TGEN" "$out" --holder "$h" --ci-key "$CI_KEY" --git-data-key "$GD_KEY" --git-data-pin "$GD_PIN"
  cases=$((cases + 1))
  if [[ "$RC" -ne 0 || ! -s "$out" ]]; then
    _report "G0 ($h): generator exits 0 and writes the config" bad "rc=$RC err=[$ERR]"
    continue
  fi
  _report "G0 ($h): generator exits 0 and writes the config" ok
  CFG[$h]="$out"
  verify_config "$out" "$h" key
  cases=$((cases + 1))
  if grep -q '^patterns:' <<<"$VFAIL"; then _report "H0 ($h): Host patterns parsed == listed rows" bad "$(grep '^patterns:' <<<"$VFAIL")"
  else _report "H0 ($h): Host patterns parsed == listed rows" ok; fi
  while read -r host class name; do
    cases=$((cases + 1))
    line="$(grep "^$host:" <<<"$VFAIL" || true)"
    if [[ -z "$line" ]]; then _report "H ($h): ssh -G $host resolves the $class-class row for $name" ok
    else _report "H ($h): ssh -G $host resolves the $class-class row for $name" bad "$line"; fi
  done <<<"$(rows_for "$h" git-data)"
  check_kh "$out.known_hosts" "$h" yes
  cases=$((cases + 1))
  if [[ -z "$KERR" ]]; then _report "K1 ($h): known_hosts holds exactly one line per alias, each equal to its pin" ok
  else _report "K1 ($h): known_hosts holds exactly one line per alias, each equal to its pin" bad "$KERR"; fi
  cases=$((cases + 1))
  mode="$(stat -c '%a' "$out")"
  if [[ "$mode" == 600 ]]; then _report "K2 ($h): the config is mode 0600" ok
  else _report "K2 ($h): the config is mode 0600" bad "mode=$mode"; fi
done

# Test Scenarios, spelled exactly.
cases=$((cases + 1))
ts_ok=1
for host in jump web-1 "${ADDR[web-1]}"; do
  g="$(resolve "${CFG[web-1]}" "$host")"
  for kv in "user root" "hostkeyalias web-1" "port 2222" "hostname 127.0.0.1"; do grep -qx "$kv" <<<"$g" || ts_ok=0; done
  grep -q '^proxyjump ' <<<"$g" && ts_ok=0
done
g="$(resolve "${CFG[web-1]}" web-2)"
for kv in "user root" "proxyjump jump" "hostname ${ADDR[web-2]}"; do grep -qx "$kv" <<<"$g" || ts_ok=0; done
g="$(resolve "${CFG[bastion]}" jump)"
for kv in "user soleur-jump" "hostkeyalias bastion" "hostkeyalgorithms ssh-ed25519"; do grep -qx "$kv" <<<"$g" || ts_ok=0; done
grep -qx 'proxyjump jump' <<<"$(resolve "${CFG[bastion]}" web-1)" || ts_ok=0
g="$(resolve "${CFG[web-1]}" git-data)"
for kv in "proxyjump jump" "hostkeyalias git-data" "identityfile $GD_KEY"; do grep -qx "$kv" <<<"$g" || ts_ok=0; done
if [[ "$ts_ok" == 1 ]]; then _report "T1: the Test Scenarios lines resolve exactly as the plan states (both holders, git-data)" ok
else _report "T1: the Test Scenarios lines resolve exactly as the plan states" bad ""; fi

# Host * carries no identity, certificate or alias (identities accumulate across blocks).
cases=$((cases + 1))
star="$(awk '$1 == "Host" { inb = ($2 == "*") ; next } inb' "${CFG[web-1]}")"
if [[ -n "$star" ]] && ! grep -qiE '^[[:space:]]*(IdentityFile|CertificateFile|HostKeyAlias)[[:space:]]' <<<"$star" \
   && grep -qiE '^[[:space:]]*StrictHostKeyChecking[[:space:]]+yes' <<<"$star"; then
  _report "K3: the final Host * block carries no IdentityFile, CertificateFile or HostKeyAlias" ok
else _report "K3: the final Host * block carries no IdentityFile, CertificateFile or HostKeyAlias" bad "[$star]"; fi

# An unlisted host falls through to Host * and gets no ProxyCommand, strict checking, and hybrid-PQ KexAlgorithms.
cases=$((cases + 1))
g="$(resolve "${CFG[web-1]}" unlisted.example)"
if grep -qx 'stricthostkeychecking true' <<<"$g" && ! grep -qE '^proxycommand [^n]' <<<"$g" && grep -qx 'batchmode yes' <<<"$g" \
   && grep -qx "kexalgorithms $EXPECTED_KEX" <<<"$g"; then
  _report "K4: an unlisted host resolves strict checking, batch mode, no proxy command, and hybrid-PQ kexalgorithms" ok
else _report "K4: an unlisted host resolves strict checking, batch mode, no proxy command, and hybrid-PQ kexalgorithms" bad "kex=[$(awk '$1=="kexalgorithms"{print $2}' <<<"$g")]"; fi

# ── QK: hybrid-PQ KexAlgorithms capability filtering (OpenSSH 10.0p2, 9.6p1, classical-only) ──
KEX_STUBS="$SANDBOX/kex-stubs"; mkdir -p "$KEX_STUBS"
cat > "$KEX_STUBS/ssh-10.0p2" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == -Q && "${2:-}" == kex && $# -eq 2 ]]; then
  printf 'diffie-hellman-group14-sha256\r\necdh-sha2-nistp256\r\ncurve25519-sha256\r\ncurve25519-sha256@libssh.org\r\nsntrup761x25519-sha512\r\nsntrup761x25519-sha512@openssh.com\r\nmlkem768x25519-sha256\r\n'
  exit 0
fi
exit 2
STUB
cat > "$KEX_STUBS/ssh-9.6p1" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == -Q && "${2:-}" == kex && $# -eq 2 ]]; then
  printf 'diffie-hellman-group14-sha256\necdh-sha2-nistp256\ncurve25519-sha256\ncurve25519-sha256@libssh.org\nsntrup761x25519-sha512@openssh.com\n'
  exit 0
fi
exit 2
STUB
cat > "$KEX_STUBS/ssh-classical" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == -Q && "${2:-}" == kex && $# -eq 2 ]]; then
  printf 'diffie-hellman-group14-sha256\necdh-sha2-nistp256\ncurve25519-sha256\ncurve25519-sha256@libssh.org\n'
  exit 0
fi
exit 2
STUB
chmod +x "$KEX_STUBS"/*

# QK1: OpenSSH 10.0p2 (with CRLF output) puts mlkem768x25519-sha256 first in common() and Host *.
out="$SANDBOX/kex-10.cfg"
want_k10="mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org"
WRITE_SSH_CONFIG_SSH="$KEX_STUBS/ssh-10.0p2" gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY"
cases=$((cases + 1))
qk1_star="$(awk '$1 == "Host" { inb = ($2 == "*"); next } inb' "$out" 2>/dev/null || true)"
qk1_jump="$(awk '$1 == "Host" { inb = ($2 == "jump"); next } inb' "$out" 2>/dev/null || true)"
if [[ "$RC" -eq 0 ]] && grep -qxF "  KexAlgorithms $want_k10" <<<"$qk1_jump" && grep -qxF "  KexAlgorithms $want_k10" <<<"$qk1_star"; then
  _report "QK1: OpenSSH 10.0p2 (CRLF) emits mlkem768x25519-sha256-first KexAlgorithms in common() and Host *" ok
else _report "QK1: OpenSSH 10.0p2 KexAlgorithms" bad "rc=$RC err=[$ERR]"; fi

# QK2: OpenSSH 9.6p1 omits mlkem768x25519-sha256 and resolves via real ssh -G on jump, web-2, and unlisted.example.
out="$SANDBOX/kex-96.cfg"
want_k96="sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org"
WRITE_SSH_CONFIG_SSH="$KEX_STUBS/ssh-9.6p1" gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY"
cases=$((cases + 1))
qk2_ok=1
if [[ "$RC" -ne 0 ]]; then qk2_ok=0; fi
for host in jump web-2 unlisted.example; do
  grep -qx "kexalgorithms $want_k96" <<<"$(resolve "$out" "$host")" || qk2_ok=0
done
if [[ "$qk2_ok" == 1 ]]; then
  _report "QK2: OpenSSH 9.6p1 emits sntrup761x25519-sha512-first KexAlgorithms verified by real ssh -G (including unlisted.example)" ok
else _report "QK2: OpenSSH 9.6p1 KexAlgorithms" bad "rc=$RC err=[$ERR]"; fi

# QK3: classical-only ssh fails closed with kex_pq_unavailable and writes zero files.
out="$SANDBOX/kex-classical.cfg"
WRITE_SSH_CONFIG_SSH="$KEX_STUBS/ssh-classical" gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY"
cases=$((cases + 1))
if [[ "$RC" -ne 0 && "$ERR" == *"refused (kex_pq_unavailable)"* ]] && grep -q 'reason=kex_pq_unavailable' "$SANDBOX/gen.stdout" \
   && [[ ! -e "$out" && ! -e "$out.known_hosts" ]]; then
  _report "QK3: classical-only ssh fails closed (kex_pq_unavailable) with zero files written" ok
else _report "QK3: classical-only fail-closed" bad "rc=$RC err=[$ERR] out=$(ls -la "$out"* 2>/dev/null || echo absent)"; fi

# ── P: shapes ─────────────────────────────────────────────────────────────────────────────────
# P1 pin-only git-data (the probe): PreferredAuthentications none and no configured identity.
out="$SANDBOX/pinonly.cfg"
gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY" --git-data-pin "$GD_PIN"
verify_config "$out" web-1 pin
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$VFAIL" ]]; then _report "P1: pin-only git-data resolves preferredauthentications none and identityfile none (no key offered)" ok
else _report "P1: pin-only git-data resolves preferredauthentications none and identityfile none" bad "rc=$RC $VFAIL"; fi
PINONLY_CFG="$out"

# P2 no git-data inputs: no git-data block at all.
out="$SANDBOX/nogd.cfg"
gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY"
verify_config "$out" web-1 none
check_kh "$out.known_hosts" web-1 no
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$VFAIL" && -z "$KERR" ]]; then _report "P2: without git-data inputs the config has no git-data block and known_hosts no git-data line" ok
else _report "P2: without git-data inputs the config has no git-data block" bad "rc=$RC $VFAIL $KERR"; fi

# P3 holder web-1 never opens the bastion pin: a header-only pin and an absent pin both generate.
for bm in header absent; do
  t="$SANDBOX/tree-$bm"; build_tree "$t" "$bm"
  out="$SANDBOX/web1-$bm.cfg"
  gen "$t/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" "$out" --holder web-1 --ci-key "$CI_KEY" --git-data-key "$GD_KEY" --git-data-pin "$GD_PIN"
  verify_config "$out" web-1 key
  cases=$((cases + 1))
  if [[ "$RC" -eq 0 && -z "$VFAIL" ]]; then _report "P3 ($bm bastion pin): holder web-1 generates without reading the bastion pin" ok
  else _report "P3 ($bm bastion pin): holder web-1 generates without reading the bastion pin" bad "rc=$RC err=[$ERR] $VFAIL"; fi
done

# P4 holder bastion with the header-only (draft) pin refuses, and writes nothing.
t="$SANDBOX/tree-header"
out="$SANDBOX/bastion-header.cfg"
gen "$t/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" "$out" --holder bastion --ci-key "$CI_KEY"
cases=$((cases + 1))
if [[ "$RC" -ne 0 && ! -e "$out" && ! -e "$out.known_hosts" ]]; then _report "P4: holder bastion with a header-only pin refuses and writes nothing" ok
else _report "P4: holder bastion with a header-only pin refuses and writes nothing" bad "rc=$RC"; fi

# P5 Must-PASS: holder bastion with a DIFFERENT synthesized ED25519 pin.
t="$SANDBOX/tree-alt"; build_tree "$t" alt
out="$SANDBOX/bastion-alt.cfg"
gen "$t/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" "$out" --holder bastion --ci-key "$CI_KEY" --git-data-key "$GD_KEY" --git-data-pin "$GD_PIN"
verify_config "$out" bastion key
check_kh "$out.known_hosts" bastion yes "$t"
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$VFAIL" && -z "$KERR" ]] && grep -qF "bastion $(publine bastion-alt)" "$out.known_hosts"; then
  _report "P5: Must-PASS holder bastion with a different synthesized ED25519 pin" ok
else _report "P5: Must-PASS holder bastion with a different synthesized ED25519 pin" bad "rc=$RC $VFAIL $KERR"; fi

# P6 regenerating over a previous run's output succeeds (a persistent runner's leftovers).
out="${CFG[web-1]}"
gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY" --git-data-key "$GD_KEY" --git-data-pin "$GD_PIN"
verify_config "$out" web-1 key
check_kh "$out.known_hosts" web-1 yes
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$VFAIL" && -z "$KERR" ]]; then _report "P6: regenerating over an existing config and known_hosts succeeds" ok
else _report "P6: regenerating over an existing config and known_hosts succeeds" bad "rc=$RC err=[$ERR] $VFAIL $KERR"; fi

# P7 --print-jump-port and --print-web-targets.
cases=$((cases + 1))
jp="$(bash "$GEN" --print-jump-port 2>/dev/null || true)"
if [[ "$jp" == "$JUMP_PORT" ]]; then _report "P7: --print-jump-port prints $JUMP_PORT" ok
else _report "P7: --print-jump-port prints $JUMP_PORT" bad "got [$jp]"; fi
cases=$((cases + 1))
wt="$(bash "$GEN" --print-web-targets 2>/dev/null || true)"
want_wt="$(printf 'web-1 %s 2231\nweb-2 %s 2232' "${ADDR[web-1]}" "${ADDR[web-2]}")"
if [[ "$wt" == "$want_wt" ]]; then _report "P8: --print-web-targets prints each web target, its address and its forward port" ok
else _report "P8: --print-web-targets" bad "got [$wt]"; fi

# ── R: refusals (non-zero, nothing written) ───────────────────────────────────────────────────
expect_refuse() {
  local label="$1" out="$2"; shift 2
  cases=$((cases + 1))
  gen "$TGEN" "$out" "$@"
  if [[ "$RC" -ne 0 && ! -e "$out" && ! -e "$out.known_hosts" ]]; then _report "$label" ok
  else _report "$label" bad "rc=$RC"; fi
}
expect_refuse "R1: an unknown holder (web-9)" "$SANDBOX/r1.cfg" --holder web-9 --ci-key "$CI_KEY"
expect_refuse "R2: --git-data-key without --git-data-pin" "$SANDBOX/r2.cfg" --holder web-1 --ci-key "$CI_KEY" --git-data-key "$GD_KEY"
expect_refuse "R3: a missing CI key file" "$SANDBOX/r3.cfg" --holder web-1 --ci-key "$SANDBOX/nope"
expect_refuse "R4: an out path with a space" "$SANDBOX/r 4.cfg" --holder web-1 --ci-key "$CI_KEY"
expect_refuse "R5: a ci-key path with a metacharacter" "$SANDBOX/r5.cfg" --holder web-1 --ci-key "$SANDBOX/k;x"
expect_refuse "R6: a git-data pin holding two key lines" "$SANDBOX/r6.cfg" --holder web-1 --ci-key "$CI_KEY" \
  --git-data-key "$GD_KEY" --git-data-pin "$K/two.pin"
expect_refuse "R7: a missing --holder" "$SANDBOX/r7.cfg" --ci-key "$CI_KEY"
expect_refuse "R8: an unknown option" "$SANDBOX/r8.cfg" --holder web-1 --ci-key "$CI_KEY" --extra x
cases=$((cases + 1))
set +e; bash "$TGEN" --holder web-1 --ci-key "$CI_KEY" --out relative.cfg >/dev/null 2>&1; rc=$?; set -e
if [[ "$rc" -ne 0 && ! -e relative.cfg ]]; then _report "R9: a relative --out path" ok
else rm -f relative.cfg relative.cfg.known_hosts; _report "R9: a relative --out path" bad "rc=$rc"; fi

# ── D4 (Ruled by CTO agent, 2026-12-08): the holder set is every web target plus bastion ─────────
# A committed flip to any web host must generate (web-2 is the drain's only flip target once web-1 retires), and
# git-data (a target with no forward port) or a name in no table must refuse as holder_unknown with nothing written.
cases=$((cases + 1)); d4bad=""; d4n=0
for h in $(bash "$TGEN" --print-web-targets | awk '{ print $1 }') bastion; do
  d4n=$((d4n + 1))
  gen "$TGEN" "$SANDBOX/d4-$h.cfg" --holder "$h" --ci-key "$CI_KEY"
  [[ "$RC" -eq 0 && -s "$SANDBOX/d4-$h.cfg" ]] && grep -qE "^Host jump $h " "$SANDBOX/d4-$h.cfg" || d4bad+=" $h:rc=$RC"
done
if [[ -z "$d4bad" && "$d4n" -ge 3 ]]; then _report "D4-1: every web target and bastion generates as the holder (${d4n} holders)" ok
else _report "D4-1: every web target and bastion generates as the holder" bad "n=$d4n${d4bad}"; fi
cases=$((cases + 1)); d4bad=""
for h in git-data web-9; do
  gen "$TGEN" "$SANDBOX/d4x-$h.cfg" --holder "$h" --ci-key "$CI_KEY"
  [[ "$RC" -ne 0 && "$ERR" == *"refused (holder_unknown)"* && ! -e "$SANDBOX/d4x-$h.cfg" ]] || d4bad+=" $h:rc=$RC"
done
if [[ -z "$d4bad" ]]; then _report "D4-2: git-data and web-9 refuse as holder_unknown, nothing written" ok
else _report "D4-2: git-data and web-9 refuse as holder_unknown" bad "$d4bad"; fi

# ── L1: in place, the committed pins, the real writer and the real ssh -G ────────────────────
out="$SANDBOX/inplace.cfg"
gen "$GEN" "$out" --holder web-1 --ci-key "$CI_KEY"
cases=$((cases + 1))
l1=""
[[ "$RC" -eq 0 ]] || l1+=" rc=$RC err=[$ERR]"
for a in web-1 web-2; do
  want="$(awk '!/^[[:space:]]*#/ && NF' "$INFRA/$a-ssh-host-key.pub")"
  [[ "$(awk -v a="$a" '$1 == a { print $2 " " $3 }' "$out.known_hosts" 2>/dev/null)" == "$want" ]] || l1+=" $a:kh!=committed"
done
check_host "$out" jump jump web-1 "$CI_KEY"; l1+="$VERR"
check_host "$out" web-2 target web-2 "$CI_KEY"; l1+="$VERR"
if [[ -z "$l1" ]]; then _report "L1: in place over the committed web pins, real write-known-hosts.sh, real ssh -G" ok
else _report "L1: in place over the committed web pins" bad "$l1"; fi

# ── M: the Guard 1 mutation matrix. Each drives the mutated input and requires the NAMED row red ──
# expect_red <label> <cfg> <holder> <gd-mode> <row-regex> <original-cfg>
expect_red() {
  local label="$1" cfg="$2" h="$3" gdm="$4" re="$5" orig="$6"
  cases=$((cases + 1))
  verify_config "$cfg" "$h" "$gdm" "$orig.known_hosts"
  if grep -qE "$re" <<<"$VFAIL"; then _report "$label" ok
  else _report "$label" bad "the named row did not go red; VFAIL=[${VFAIL//$'\n'/ | }]"; fi
}
# landed <a> <b>: the mutation must have changed the file.
landed() { if cmp -s "$1" "$2"; then printf 'FATAL: mutation did not land (%s)\n' "$2" >&2; exit 2; fi; }

# M1 the dispatch: the emit function writes no Host blocks.
MT="$SANDBOX/tree-m1"; build_tree "$MT" key
MG="$MT/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
python3 - "$MG" <<'PY'
import sys, re
p = sys.argv[1]; s = open(p).read()
s2, n = re.subn(r'(?m)^(emit_config\(\) \{\n)', r'\1  return 0\n', s, count=1)
assert n == 1, "emit_config() anchor missing"
open(p, "w").write(s2)
PY
landed "$GEN" "$MG"
out="$SANDBOX/m1.cfg"
gen "$MG" "$out" --holder web-1 --ci-key "$CI_KEY" --git-data-key "$GD_KEY" --git-data-pin "$GD_PIN"
[[ -f "$out" ]] || : > "$out"
expect_red "M1: the emit function writes no Host blocks -> 'Host patterns parsed != listed rows'" "$out" web-1 key '^patterns:Host patterns parsed != listed rows' "$out"

# M2 holder bastion keeps HostKeyAlgorithms ecdsa-sha2-nistp256 on jump.
m="$SANDBOX/m2.cfg"; cp "${CFG[bastion]}" "$m"; cp "${CFG[bastion]}.known_hosts" "$m.known_hosts"
python3 - "$m" <<'PY'
import sys
p = sys.argv[1]; lines = open(p).read().split("\n"); inb = False; done = False
for i, l in enumerate(lines):
    if l.startswith("Host "): inb = l.split()[1] == "jump"; continue
    if inb and l.strip().startswith("HostKeyAlgorithms"):
        lines[i] = "  HostKeyAlgorithms ecdsa-sha2-nistp256"; done = True
assert done
open(p, "w").write("\n".join(lines))
PY
landed "${CFG[bastion]}" "$m"
expect_red "M2: holder bastion keeps ECDSA on jump -> resolved-algorithm row (bastion, jump)" "$m" bastion key '^jump:.*hostkeyalgorithms=\[ecdsa-sha2-nistp256\]' "${CFG[bastion]}"

# M3 a second `Host web-1` block appended, adding an IdentityFile for a second (sandbox) key.
m="$SANDBOX/m3.cfg"; cp "${CFG[web-1]}" "$m"; printf '\nHost web-1\n  IdentityFile %s\n' "$SANDBOX/second_key" >> "$m"
landed "${CFG[web-1]}" "$m"
expect_red "M3: a later Host web-1 adds an IdentityFile -> 'exactly one identityfile' row" "$m" web-1 key '^web-1:.*identityfile_count=\[2\]' "${CFG[web-1]}"

# M4 a later `Host web-2` block (before Host *) adds RemoteCommand sh.
m="$SANDBOX/m4.cfg"
python3 - "${CFG[web-1]}" "$m" <<'PY'
import sys
s = open(sys.argv[1]).read(); i = s.index("Host *")
open(sys.argv[2], "w").write(s[:i] + "Host web-2\n  RemoteCommand sh\n\n" + s[i:])
PY
landed "${CFG[web-1]}" "$m"
expect_red "M4: a later Host web-2 adds RemoteCommand sh -> deny-list row" "$m" web-1 key '^web-2:.*deny:remotecommand=\[sh\]' "${CFG[web-1]}"

# M5 ProxyJump dropped from web-2 only (git-data stays compliant).
m="$SANDBOX/m5.cfg"
python3 - "${CFG[web-1]}" "$m" <<'PY'
import sys
lines = open(sys.argv[1]).read().split("\n"); out = []; inb = False
for l in lines:
    if l.startswith("Host "): inb = l.split()[1] == "web-2"
    if inb and l.strip().startswith("ProxyJump"): continue
    out.append(l)
open(sys.argv[2], "w").write("\n".join(out))
PY
landed "${CFG[web-1]}" "$m"
cases=$((cases + 1))
verify_config "$m" web-1 key "${CFG[web-1]}.known_hosts"
if grep -qE '^web-2:.*proxyjump=' <<<"$VFAIL" && ! grep -q '^git-data:' <<<"$VFAIL"; then
  _report "M5: ProxyJump dropped from web-2 only -> the per-host proxyjump row for web-2 (git-data stays green)" ok
else _report "M5: ProxyJump dropped from web-2 only" bad "VFAIL=[${VFAIL//$'\n'/ | }]"; fi

# M6 ClearAllForwardings yes on Host jump.
m="$SANDBOX/m6.cfg"
python3 - "${CFG[web-1]}" "$m" <<'PY'
import sys
s = open(sys.argv[1]).read(); i = s.index("\n", s.index("Host jump")) + 1
open(sys.argv[2], "w").write(s[:i] + "  ClearAllForwardings yes\n" + s[i:])
PY
landed "${CFG[web-1]}" "$m"
expect_red "M6: ClearAllForwardings yes on Host jump -> jump-class 'clearallforwardings no' row" "$m" web-1 key '^jump:.*clearallforwardings=\[yes\]' "${CFG[web-1]}"

# M7 User root missing from the target blocks.
m="$SANDBOX/m7.cfg"
python3 - "${CFG[web-1]}" "$m" <<'PY'
import sys
lines = open(sys.argv[1]).read().split("\n"); out = []; inb = False
for l in lines:
    if l.startswith("Host "): inb = l.split()[1] not in ("jump", "*")
    if inb and l.strip() == "User root": continue
    out.append(l)
open(sys.argv[2], "w").write("\n".join(out))
PY
landed "${CFG[web-1]}" "$m"
expect_red "M7: User root dropped from target blocks -> per-host user row" "$m" web-1 key '^web-2:.*user=\[' "${CFG[web-1]}"

# M8 the known_hosts gets web-2's key under alias web-1.
mkh="$SANDBOX/m8.known_hosts"
w2="$(awk '$1 == "web-2" { print $2 " " $3 }' "${CFG[web-1]}.known_hosts")"
awk -v k="$w2" -v a=web-1 '$1 == a { print a " " k; next } { print }' "${CFG[web-1]}.known_hosts" > "$mkh"
landed "${CFG[web-1]}.known_hosts" "$mkh"
cases=$((cases + 1))
check_kh "$mkh" web-1 yes
if [[ "$KERR" == *"web-1:key!=pin"* ]]; then _report "M8: web-2's key under alias web-1 -> per-alias key-equals-pin compare" ok
else _report "M8: web-2's key under alias web-1" bad "KERR=[$KERR]"; fi

# M9 pin-only git-data: (a) Host * gains an IdentityFile; (b) PreferredAuthentications none dropped.
m="$SANDBOX/m9a.cfg"
python3 - "$PINONLY_CFG" "$m" <<'PY'
import sys
s = open(sys.argv[1]).read(); i = s.index("\n", s.index("Host *")) + 1
open(sys.argv[2], "w").write(s[:i] + "  IdentityFile /tmp/planted\n" + s[i:])
PY
landed "$PINONLY_CFG" "$m"
expect_red "M9a: pin-only git-data gets an IdentityFile from Host * -> pin-only no-identity row" "$m" web-1 pin '^git-data:.*identityfile_count=\[2\]' "$PINONLY_CFG"
m="$SANDBOX/m9b.cfg"
python3 - "$PINONLY_CFG" "$m" <<'PY'
import sys
lines = open(sys.argv[1]).read().split("\n"); out = []; inb = False
for l in lines:
    if l.startswith("Host "): inb = l.split()[1] == "git-data"
    if inb and l.strip() == "PreferredAuthentications none": continue
    out.append(l)
open(sys.argv[2], "w").write("\n".join(out))
PY
landed "$PINONLY_CFG" "$m"
expect_red "M9b: pin-only git-data drops PreferredAuthentications none -> pin-only row" "$m" web-1 pin '^git-data:.*pinonly:preferredauthentications!=none' "$PINONLY_CFG"

# M10 omitting KexAlgorithms from Host * only -> unlisted.example fails kexalgorithms check while jump stays green.
m="$SANDBOX/m10.cfg"
python3 - "${CFG[web-1]}" "$m" <<'PY'
import sys
lines = open(sys.argv[1]).read().split("\n"); out = []; inb = False; dropped = False
for l in lines:
    if l.startswith("Host "): inb = l.split()[1] == "*"
    if inb and l.strip().startswith("KexAlgorithms "):
        dropped = True
        continue
    out.append(l)
assert dropped, "KexAlgorithms not found in Host *"
open(sys.argv[2], "w").write("\n".join(out))
PY
landed "${CFG[web-1]}" "$m"
cases=$((cases + 1))
m10_unlisted="$(resolve "$m" unlisted.example)"
m10_jump="$(resolve "$m" jump)"
if ! grep -qx "kexalgorithms $EXPECTED_KEX" <<<"$m10_unlisted" && grep -qx "kexalgorithms $EXPECTED_KEX" <<<"$m10_jump"; then
  _report "M10: omitting KexAlgorithms from Host * fails unlisted.example kexalgorithms check while jump stays green" ok
else _report "M10: omitting KexAlgorithms from Host *" bad "unlisted=[$(awk '$1=="kexalgorithms"{print $2}' <<<"$m10_unlisted")]"; fi

# ── X: harness rows ────────────────────────────────────────────────────────────────────────────
# X1 an ssh that prints nothing for -G: the checker must fail, not pass with zero rows.
mkdir -p "$SANDBOX/stubbin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$SANDBOX/stubbin/ssh"; chmod +x "$SANDBOX/stubbin/ssh"
SSH_BIN="$SANDBOX/stubbin/ssh"
cases=$((cases + 1))
verify_config "${CFG[web-1]}" web-1 key
if grep -q 'resolve_empty' <<<"$VFAIL"; then _report "X1: an ssh that resolves nothing makes every row fail (resolve_empty)" ok
else _report "X1: an ssh that resolves nothing makes every row fail" bad "VFAIL=[$VFAIL]"; fi
SSH_BIN="$REAL_SSH"
# X2 the unmutated config is green under the same checker (control for every M row).
cases=$((cases + 1))
verify_config "${CFG[web-1]}" web-1 key
if [[ -z "$VFAIL" ]]; then _report "X2: control -- the unmutated web-1 config passes the checker the M rows use" ok
else _report "X2: control" bad "$VFAIL"; fi

# ── V: the J-b1 rehearsal (#12867, plan U2) ──────────────────────────────────────────────────
# GOLDEN: sha256 of each no-flag config with the sandbox path replaced by <SANDBOX> and the
# exact local KexAlgorithms line ($EXPECTED_KEX, #13965) normalized to <KEX> (so OpenSSH 9.6p1 and
# 10.0p2 hash identically while any wrong or missing KexAlgorithms fails), measured against
# origin/main's generator (dc6280cbaa, J-a + #13965) over this file's own layout. The config carries
# paths, never key material, so the normalized text is fixed. A change to the no-flag output is a
# deliberate re-pin.
norm_sha() { sed -e "s#$SANDBOX#<SANDBOX>#g" -e "s#^  KexAlgorithms $EXPECTED_KEX\$#  KexAlgorithms <KEX>#" "$1" | sha256sum | cut -c1-64; }
declare -A GOLDEN=(
  [web-1]=132baa43c6a650664b565d5caec080870d9879e2e49613055c19239555df9211
  [bastion]=41e93a23c4fcd92c78119897120162c947175ced154732d274e3e3913a063f12
  [bpin]=badf39fbb1804f7f37298f963ccf075e986c66ddebb804511bdb94a0dfa5a077
)
BPIN_CFG="$SANDBOX/bpin.cfg"
gen "$TGEN" "$BPIN_CFG" --holder bastion --ci-key "$CI_KEY" --git-data-pin "$GD_PIN"
# golden_check <cfg-web-1> <cfg-bastion> <cfg-bpin> -> GERR
golden_check() {
  GERR=""
  [[ "$(norm_sha "$1")" == "${GOLDEN[web-1]}" ]] || GERR+=" web-1"
  [[ "$(norm_sha "$2")" == "${GOLDEN[bastion]}" ]] || GERR+=" bastion"
  [[ "$(norm_sha "$3")" == "${GOLDEN[bpin]}" ]] || GERR+=" bpin"
  return 0
}
cases=$((cases + 1))
golden_check "${CFG[web-1]}" "${CFG[bastion]}" "$BPIN_CFG"
if [[ -z "$GERR" ]]; then _report "V0: without --rehearsal-via the output is byte-identical to J-a's golden (web-1, bastion, bastion pin-only)" ok
else _report "V0: without --rehearsal-via the output is byte-identical to J-a's golden" bad "differs:$GERR"; fi

# The rehearsal row table: host class name. Hops first-class rows; targets exactly as J-a's bastion rows.
rows_rehearsal() {
  printf '%s rjump bastion\n' jump bastion "${ADDR[bastion]}"
  printf 'via-entry jump web-1\nvia-web-2 hop web-2\n'
  local t
  for t in web-1 web-2 git-data; do printf '%s target %s\n' "$t" "$t" "${ADDR[$t]}" "$t"; done
}
VROWS_WANT=11
# verify_rehearsal <cfg> [kh] [rows-override] -> VFAIL, VN (rows checked). Pin-only git-data (the probe's shape).
verify_rehearsal() {
  local cfg="$1" kh="${2:-$1.known_hosts}" rows="${3-__default__}" host class name ident want_pat got_pat order
  VFAIL=""; VN=0
  [[ "$rows" == __default__ ]] && rows="$(rows_rehearsal)"
  want_pat="$( { awk 'NF { print $1 }' <<<"$(rows_rehearsal)"; echo '*'; } | sort)"
  got_pat="$(patterns_parsed "$cfg")"
  [[ "$got_pat" == "$want_pat" ]] || VFAIL+="patterns:[$(paste -sd' ' - <<<"$got_pat")]"$'\n'
  order="$(awk '$1 == "Host" { print $2 }' "$cfg" | paste -sd' ' -)"
  [[ "$order" == "jump via-entry via-web-2 web-1 web-2 git-data *" ]] || VFAIL+="order:[$order]"$'\n'
  while read -r host class name; do
    [[ -n "$host" ]] || continue
    VN=$((VN + 1))
    ident="$CI_KEY"; [[ "$name" == git-data ]] && ident=none
    check_host "$cfg" "$host" "$class" "$name" "$ident" "$kh"
    [[ -z "$VERR" ]] || VFAIL+="$host:$VERR"$'\n'
  done <<<"$rows"
  (( VN == VROWS_WANT )) || VFAIL+="vacuity:rows_checked=$VN want $VROWS_WANT"$'\n'
  return 0
}
RH_CFG="$SANDBOX/rehearsal.cfg"
gen "$TGEN" "$RH_CFG" --holder bastion --ci-key "$CI_KEY" --git-data-pin "$GD_PIN" --rehearsal-via web-2
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -s "$RH_CFG" ]]; then _report "V1: --holder bastion --rehearsal-via web-2 exits 0 and writes the config" ok
else _report "V1: --holder bastion --rehearsal-via web-2 exits 0 and writes the config" bad "rc=$RC err=[$ERR]"; : > "$RH_CFG"; fi
verify_rehearsal "$RH_CFG"
cases=$((cases + 1))
if ! grep -qE '^(patterns|order):' <<<"$VFAIL"; then _report "V2: rehearsal Host patterns and block order are jump, via-entry, via-web-2, web-1, web-2, git-data, *" ok
else _report "V2: rehearsal Host patterns and block order" bad "$(grep -E '^(patterns|order):' <<<"$VFAIL" | paste -sd' ' -)"; fi
while read -r host class name; do
  cases=$((cases + 1))
  line="$(grep "^$host:" <<<"$VFAIL" || true)"
  if [[ -z "$line" ]]; then _report "V3: rehearsal ssh -G $host resolves the $class-class row for $name" ok
  else _report "V3: rehearsal ssh -G $host resolves the $class-class row for $name" bad "$line"; fi
done <<<"$(rows_rehearsal)"
# V4 the targets are J-a's bastion target blocks, byte for byte; only the jump block's address lines differ.
cases=$((cases + 1))
v4="$(python3 - "$RH_CFG" "$BPIN_CFG" <<'PY'
import sys
def blocks(p):
    out = {}; cur = None
    for l in open(p).read().replace(p, "<CFG>").split("\n"):  # each file names its own known_hosts
        if l.startswith("Host "): cur = l; out[cur] = []
        elif cur is not None: out[cur].append(l)
    return out
r, b = blocks(sys.argv[1]), blocks(sys.argv[2]); bad = []
for k in b:
    if k.startswith("Host jump "): continue
    if r.get(k) != b[k]: bad.append(k)
jr = [l for l in r.get("Host jump bastion 10.0.1.70", []) if l.split()[:1] not in (["HostName"], ["Port"], ["ProxyJump"])]
jb = [l for l in b.get("Host jump bastion 10.0.1.70", []) if l.split()[:1] not in (["HostName"], ["Port"])]
if jr != jb or not jb: bad.append("jump-block-other-lines")
extra = sorted(set(r) - set(b))
if extra != ["Host via-entry", "Host via-web-2"]: bad.append("extra=" + ",".join(extra))
print(" ".join(bad))
PY
)"
if [[ -z "$v4" ]]; then _report "V4: every non-jump block equals J-a's bastion config byte for byte; jump differs only in HostName/Port/ProxyJump; the only added blocks are via-entry and via-web-2" ok
else _report "V4: rehearsal differs from J-a's bastion config beyond the jump block and the two hops" bad "[$v4]"; fi
# V5 no new pin: the hops reuse the web-1 and web-2 alias lines, so the known_hosts equals the no-flag one.
cases=$((cases + 1))
if [[ -f "$RH_CFG.known_hosts" ]] && cmp -s "$RH_CFG.known_hosts" "$BPIN_CFG.known_hosts"; then
  _report "V5: the rehearsal known_hosts equals the no-flag bastion known_hosts (hops reuse the web-1/web-2 pins)" ok
else _report "V5: the rehearsal known_hosts equals the no-flag bastion known_hosts" bad ""; fi
# V6 refusals, nothing written: a web holder, an unknown via, a missing value.
expect_refuse "V6a: --rehearsal-via with --holder web-1 refuses" "$SANDBOX/v6a.cfg" --holder web-1 --ci-key "$CI_KEY" --rehearsal-via web-2
cases=$((cases + 1))
if [[ "$ERR" == *"refused (rehearsal_holder_not_bastion)"* ]]; then _report "V6a': the refusal names rehearsal_holder_not_bastion" ok
else _report "V6a': the refusal names rehearsal_holder_not_bastion" bad "err=[$ERR]"; fi
expect_refuse "V6b: --rehearsal-via web-1 refuses (only web-2 is a rehearsal hop)" "$SANDBOX/v6b.cfg" --holder bastion --ci-key "$CI_KEY" --rehearsal-via web-1
cases=$((cases + 1))
if [[ "$ERR" == *"refused (rehearsal_via_invalid)"* ]]; then _report "V6b': the refusal names rehearsal_via_invalid" ok
else _report "V6b': the refusal names rehearsal_via_invalid" bad "err=[$ERR]"; fi
expect_refuse "V6c: --rehearsal-via with no value refuses" "$SANDBOX/v6c.cfg" --holder bastion --ci-key "$CI_KEY" --rehearsal-via
# V7 the rehearsal keeps the header-only-pin refusal: the bastion pin is still read.
gen "$SANDBOX/tree-header/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" "$SANDBOX/v7.cfg" --holder bastion --ci-key "$CI_KEY" --rehearsal-via web-2
cases=$((cases + 1))
if [[ "$RC" -ne 0 && ! -e "$SANDBOX/v7.cfg" ]]; then _report "V7: the rehearsal with a header-only bastion pin refuses and writes nothing" ok
else _report "V7: the rehearsal with a header-only bastion pin refuses" bad "rc=$RC"; fi

# MV: the plan's Guard 1 mutation matrix over the rehearsal config. Each requires the NAMED row red.
# mut_block <src> <dst> <block-first-word> <python-op> : edit inside one Host block.
mut_rh() {
  python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys
src, dst, blk, op = sys.argv[1:5]
lines = open(src).read().split("\n"); out = []; inb = False; done = False
for l in lines:
    if l.startswith("Host "): inb = l.split()[1] == blk
    if op == "drop-hka" and inb and l.strip().startswith("HostKeyAlgorithms"): done = True; continue
    if op == "drop-alias" and inb and l.strip().startswith("HostKeyAlias"): done = True; continue
    if op == "star-before" and l == "Host via-entry":
        out += ["Host *", "  StrictHostKeyChecking no", ""]; done = True
    out.append(l)
assert done, op
open(dst, "w").write("\n".join(out))
PY
}
m="$SANDBOX/mv1.cfg"; mut_rh "$RH_CFG" "$m" jump drop-hka; landed "$RH_CFG" "$m"
cases=$((cases + 1)); verify_rehearsal "$m" "$RH_CFG.known_hosts"
if grep -qE '^jump:.*hostkeyalgorithms=' <<<"$VFAIL"; then _report "MV1: HostKeyAlgorithms ssh-ed25519 dropped from jump -> the jump algorithm row" ok
else _report "MV1: HostKeyAlgorithms dropped from jump" bad "VFAIL=[${VFAIL//$'\n'/ | }]"; fi
m="$SANDBOX/mv2.cfg"; mut_rh "$RH_CFG" "$m" - star-before; landed "$RH_CFG" "$m"
cases=$((cases + 1)); verify_rehearsal "$m" "$RH_CFG.known_hosts"
if grep -qE '^via-entry:.*stricthostkeychecking=\[false\]' <<<"$VFAIL" && grep -qE '^via-web-2:.*stricthostkeychecking=\[false\]' <<<"$VFAIL"; then
  _report "MV2: a permissive Host * (strict checking off) above the hops -> both hop rows' strict-checking" ok
else _report "MV2: a permissive Host * (strict checking off) above the hops" bad "VFAIL=[${VFAIL//$'\n'/ | }]"; fi
m="$SANDBOX/mv3.cfg"; mut_rh "$RH_CFG" "$m" via-web-2 drop-alias; landed "$RH_CFG" "$m"
cases=$((cases + 1)); verify_rehearsal "$m" "$RH_CFG.known_hosts"
if grep -qE '^via-web-2:.*hostkeyalias=' <<<"$VFAIL"; then _report "MV3: HostKeyAlias omitted from via-web-2 -> the via-web-2 alias row" ok
else _report "MV3: HostKeyAlias omitted from via-web-2" bad "VFAIL=[${VFAIL//$'\n'/ | }]"; fi
# MV4 the generator emits the rehearsal with the flag unset -> V0's golden goes red.
MT="$SANDBOX/tree-mv4"; build_tree "$MT" key
MG="$MT/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
python3 - "$MG" <<'PY'
import sys, re
p = sys.argv[1]; s = open(p).read()
s2, n = re.subn(r'(?m)^rehearsal=""$', 'rehearsal="web-2"', s, count=1)
assert n == 1, "rehearsal default anchor missing"
open(p, "w").write(s2)
PY
landed "$GEN" "$MG"
gen "$MG" "$SANDBOX/mv4-b.cfg" --holder bastion --ci-key "$CI_KEY" --git-data-key "$GD_KEY" --git-data-pin "$GD_PIN"
[[ -f "$SANDBOX/mv4-b.cfg" ]] || : > "$SANDBOX/mv4-b.cfg"
gen "$MG" "$SANDBOX/mv4-p.cfg" --holder bastion --ci-key "$CI_KEY" --git-data-pin "$GD_PIN"
[[ -f "$SANDBOX/mv4-p.cfg" ]] || : > "$SANDBOX/mv4-p.cfg"
cases=$((cases + 1)); golden_check "${CFG[web-1]}" "$SANDBOX/mv4-b.cfg" "$SANDBOX/mv4-p.cfg"
if [[ "$GERR" == *bastion* && "$GERR" == *bpin* ]]; then _report "MV4: the override emitted with the flag unset -> V0's golden row (bastion, bastion pin-only)" ok
else _report "MV4: the override emitted with the flag unset" bad "GERR=[$GERR]"; fi
# XV1 anti-vacuity: the row loop iterating zero rows must fail, not pass.
cases=$((cases + 1)); verify_rehearsal "$RH_CFG" "$RH_CFG.known_hosts" ""
if grep -q '^vacuity:rows_checked=0' <<<"$VFAIL"; then _report "XV1: the rehearsal row loop over zero rows fails (anti-vacuity)" ok
else _report "XV1: the rehearsal row loop over zero rows fails" bad "VFAIL=[${VFAIL//$'\n'/ | }]"; fi
# XV2 an ssh -G stub that prints one canonical answer (jump's) for every host must turn the suite red.
printf '#!/usr/bin/env bash\nexec %q -G -F "$3" jump\n' "$REAL_SSH" > "$SANDBOX/stubbin/ssh"; chmod +x "$SANDBOX/stubbin/ssh"
SSH_BIN="$SANDBOX/stubbin/ssh"
cases=$((cases + 1)); verify_rehearsal "$RH_CFG"
SSH_BIN="$REAL_SSH"
if grep -qE '^via-entry:' <<<"$VFAIL" && grep -qE '^web-2:' <<<"$VFAIL"; then _report "XV2: an ssh -G stub returning one canonical answer for every host turns the rehearsal rows red" ok
else _report "XV2: an ssh -G stub returning one canonical answer" bad "VFAIL=[${VFAIL//$'\n'/ | }]"; fi
# XV3 control: the unmutated rehearsal config is green under the checker the MV rows use.
cases=$((cases + 1)); verify_rehearsal "$RH_CFG"
if [[ -z "$VFAIL" ]]; then _report "XV3: control -- the unmutated rehearsal config passes the checker the MV rows use" ok
else _report "XV3: control" bad "${VFAIL//$'\n'/ | }"; fi

# ── AH: --allowed-hosts per-caller target filtering and fail-closed refusals (CTO Ruling T1) ───
ah_refuse() { # <label> <reason> <out> <args...>
  local label="$1" reason="$2" out="$3"; shift 3
  cases=$((cases + 1))
  gen "$TGEN" "$out" "$@"
  if [[ "$RC" -ne 0 && "$ERR" == *"refused ($reason)"* && ! -e "$out" && ! -e "$out.known_hosts" ]]; then
    _report "$label" ok
  else
    _report "$label" bad "rc=$RC err=[$ERR]"
  fi
}

# AH1: holder=web-1, --allowed-hosts web-1 -> only jump/web-1 + *, 1 pin; web-2 and git-data fall through to Host *
out="$SANDBOX/ah1.cfg"
gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY" --allowed-hosts web-1
ah1_pat="$(patterns_parsed "$out" | paste -sd' ' -)"
ah1_want="$(printf '%s\n' '*' "${ADDR[web-1]}" jump web-1 | sort | paste -sd' ' -)"
ah1_w2="$(resolve "$out" web-2)"
ah1_gd="$(resolve "$out" git-data)"
check_host "$out" web-1 bjump web-1 "$CI_KEY"
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$VERR" && "$ah1_pat" == "$ah1_want" ]] \
   && ! grep -q '^proxyjump ' <<<"$ah1_w2" && ! grep -q '^proxyjump ' <<<"$ah1_gd" \
   && [[ "$(grep -c '' "$out.known_hosts")" == 1 ]] && grep -q '^web-1 ' "$out.known_hosts" \
   && ! grep -qE '^(web-2|git-data) ' "$out.known_hosts"; then
  _report "AH1: holder web-1 --allowed-hosts web-1 emits only jump/web-1 (ClearAllForwardings yes) + * and 1 pin (web-2/git-data absent)" ok
else _report "AH1: holder web-1 --allowed-hosts web-1" bad "rc=$RC verr=[$VERR] pat=[$ah1_pat] kh=$(wc -l < "$out.known_hosts" 2>/dev/null)"; fi

# AH2: holder=bastion, --allowed-hosts web-1 -> jump/bastion + web-1 + *, 2 pins; web-2 absent
out="$SANDBOX/ah2.cfg"
gen "$TGEN" "$out" --holder bastion --ci-key "$CI_KEY" --allowed-hosts web-1
ah2_pat="$(patterns_parsed "$out" | paste -sd' ' -)"
ah2_want="$(printf '%s\n' '*' "${ADDR[bastion]}" "${ADDR[web-1]}" bastion jump web-1 | sort | paste -sd' ' -)"
ah2_w2="$(resolve "$out" web-2)"
check_host "$out" jump bjump bastion "$CI_KEY"; ah2_e1="$VERR"
check_host "$out" web-1 target web-1 "$CI_KEY"; ah2_e2="$VERR"
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$ah2_e1" && -z "$ah2_e2" && "$ah2_pat" == "$ah2_want" ]] \
   && ! grep -q '^proxyjump ' <<<"$ah2_w2" \
   && [[ "$(grep -c '' "$out.known_hosts")" == 2 ]] \
   && grep -q '^bastion ' "$out.known_hosts" && grep -q '^web-1 ' "$out.known_hosts" \
   && ! grep -q '^web-2 ' "$out.known_hosts"; then
  _report "AH2: holder bastion --allowed-hosts web-1 emits jump/bastion + web-1 + * and 2 pins (web-2 absent)" ok
else _report "AH2: holder bastion --allowed-hosts web-1" bad "rc=$RC e1=[$ah2_e1] e2=[$ah2_e2] pat=[$ah2_pat]"; fi

# AH3: holder=web-1, --allowed-hosts web-1,git-data + pin + key -> web-1 + git-data, 2 pins; web-2 absent
out="$SANDBOX/ah3.cfg"
gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY" --git-data-pin "$GD_PIN" --git-data-key "$GD_KEY" --allowed-hosts web-1,git-data
ah3_pat="$(patterns_parsed "$out" | paste -sd' ' -)"
ah3_want="$(printf '%s\n' '*' "${ADDR[web-1]}" "${ADDR[git-data]}" git-data jump web-1 | sort | paste -sd' ' -)"
ah3_w2="$(resolve "$out" web-2)"
check_host "$out" web-1 bjump web-1 "$CI_KEY"; ah3_e1="$VERR"
check_host "$out" git-data target git-data "$GD_KEY"; ah3_e2="$VERR"
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$ah3_e1" && -z "$ah3_e2" && "$ah3_pat" == "$ah3_want" ]] \
   && ! grep -q '^proxyjump ' <<<"$ah3_w2" \
   && [[ "$(grep -c '' "$out.known_hosts")" == 2 ]] \
   && grep -q '^web-1 ' "$out.known_hosts" && grep -q '^git-data ' "$out.known_hosts" \
   && ! grep -q '^web-2 ' "$out.known_hosts"; then
  _report "AH3: holder web-1 --allowed-hosts web-1,git-data emits jump/web-1 + git-data and 2 pins (web-2 absent)" ok
else _report "AH3: holder web-1 --allowed-hosts web-1,git-data" bad "rc=$RC e1=[$ah3_e1] e2=[$ah3_e2] pat=[$ah3_pat]"; fi

# AH4: probe allow-list web-1,web-2,git-data with pin-only git-data -> all three targets and 3 pins
out="$SANDBOX/ah4.cfg"
gen "$TGEN" "$out" --holder web-1 --ci-key "$CI_KEY" --git-data-pin "$GD_PIN" --allowed-hosts web-1,web-2,git-data
verify_config "$out" web-1 pin "$out.known_hosts" bjump
cases=$((cases + 1))
if [[ "$RC" -eq 0 && -z "$VFAIL" && "$(grep -c '' "$out.known_hosts")" == 3 ]]; then
  _report "AH4: --allowed-hosts web-1,web-2,git-data with pin-only git-data matches full probe config (3 pins)" ok
else _report "AH4: --allowed-hosts web-1,web-2,git-data" bad "rc=$RC $VFAIL"; fi

# AH5..AH15: fail-closed refusals (nothing written)
ah_refuse "AH5: empty --allowed-hosts '' refuses (allowed_hosts_empty)" allowed_hosts_empty "$SANDBOX/ah5.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts ''
ah_refuse "AH6: duplicate --allowed-hosts flag refuses (allowed_hosts_duplicate)" allowed_hosts_duplicate "$SANDBOX/ah6.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts web-1 --allowed-hosts web-2
ah_refuse "AH7: --allowed-hosts with --rehearsal-via refuses (allowed_hosts_rehearsal_conflict)" allowed_hosts_rehearsal_conflict "$SANDBOX/ah7.cfg" \
  --holder bastion --ci-key "$CI_KEY" --rehearsal-via web-2 --allowed-hosts web-1
ah8_bad=""
for bad_csv in 'web-1,' ',web-1' 'web-1,,web-2'; do
  gen "$TGEN" "$SANDBOX/ah8.cfg" --holder web-1 --ci-key "$CI_KEY" --allowed-hosts "$bad_csv"
  [[ "$RC" -ne 0 && "$ERR" == *"refused (allowed_hosts_empty_token)"* && ! -e "$SANDBOX/ah8.cfg" ]] || ah8_bad+=" [$bad_csv:rc=$RC]"
done
cases=$((cases + 1))
if [[ -z "$ah8_bad" ]]; then _report "AH8: empty CSV tokens (trailing/leading/double comma) refuse (allowed_hosts_empty_token)" ok
else _report "AH8: empty CSV tokens refuse" bad "$ah8_bad"; fi
ah_refuse "AH9: duplicate CSV target (web-1,web-1) refuses (allowed_hosts_duplicate_target)" allowed_hosts_duplicate_target "$SANDBOX/ah9.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts web-1,web-1
ah_refuse "AH10: unknown second target (web-1,bogus) refuses (allowed_hosts_unknown)" allowed_hosts_unknown "$SANDBOX/ah10.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts web-1,bogus
ah_refuse "AH11: non-target bastion in --allowed-hosts refuses (allowed_hosts_unknown)" allowed_hosts_unknown "$SANDBOX/ah11.cfg" \
  --holder bastion --ci-key "$CI_KEY" --allowed-hosts bastion
ah_refuse "AH12: non-target jump in --allowed-hosts refuses (allowed_hosts_unknown)" allowed_hosts_unknown "$SANDBOX/ah12.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts jump
ah_refuse "AH13: git-data in --allowed-hosts without --git-data-pin refuses (allowed_hosts_git_data_pin_absent)" allowed_hosts_git_data_pin_absent "$SANDBOX/ah13.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts web-1,git-data
ah_refuse "AH14: --git-data-pin without git-data in --allowed-hosts refuses (allowed_hosts_git_data_excluded)" allowed_hosts_git_data_excluded "$SANDBOX/ah14.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --git-data-pin "$GD_PIN" --allowed-hosts web-1
ah_refuse "AH15: --git-data-pin + --git-data-key without git-data in --allowed-hosts refuses (allowed_hosts_git_data_excluded)" allowed_hosts_git_data_excluded "$SANDBOX/ah15.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --git-data-pin "$GD_PIN" --git-data-key "$GD_KEY" --allowed-hosts web-1
ah_refuse "AH16: multiline --allowed-hosts (LF) refuses (allowed_hosts_unknown)" allowed_hosts_unknown "$SANDBOX/ah16.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts $'web-1\nweb-2'
ah_refuse "AH17: CR-bearing --allowed-hosts (CR) refuses (allowed_hosts_unknown)" allowed_hosts_unknown "$SANDBOX/ah17.cfg" \
  --holder web-1 --ci-key "$CI_KEY" --allowed-hosts $'web-1\rweb-2'

# ── C: every constant the generator repeats, cross-checked against its defining source ─────────
# C1 web_hosts default keys and private IPs (variables.tf) == the expected table == --print-web-targets.
cases=$((cases + 1))
exp_web="$(for t in "${WEB_TARGETS[@]}"; do echo "$t ${ADDR[$t]}"; done)"
gen_web="$(bash "$GEN" --print-web-targets 2>/dev/null | awk '{ print $1, $2 }' || true)"
if [[ -n "$src_web" && "$src_web" == "$exp_web" && "$gen_web" == "$exp_web" ]]; then
  _report "C1: web targets and addresses == variables.tf web_hosts default == generator table" ok
else _report "C1: web targets and addresses" bad "src=[$src_web] exp=[$exp_web] gen=[$gen_web]"; fi
# C2 git-data address == git-data.tf local.git_data_private_ip.
cases=$((cases + 1))
src_gd="$(sed -nE 's/^[[:space:]]*git_data_private_ip[[:space:]]*=[[:space:]]*"([0-9.]+)".*/\1/p' "$INFRA/git-data.tf" | head -1)"
gen_gd="$(resolve "${CFG[web-1]}" git-data | awk '$1 == "hostname" { print $2 }')"
if [[ "$src_gd" == "${ADDR[git-data]}" && "$gen_gd" == "$src_gd" ]]; then _report "C2: git-data address == git-data.tf local.git_data_private_ip ($src_gd)" ok
else _report "C2: git-data address" bad "src=[$src_gd] gen=[$gen_gd]"; fi
# C3 bastion address == bastion.tf local.bastion_private_ip, and the bastion jump pattern carries it.
cases=$((cases + 1))
src_b="$(sed -nE 's/^[[:space:]]*bastion_private_ip[[:space:]]*=[[:space:]]*"([0-9.]+)".*/\1/p' "$INFRA/bastion.tf" | head -1)"
if [[ "$src_b" == "${ADDR[bastion]}" ]] && grep -qx "Host jump bastion $src_b" "${CFG[bastion]}"; then
  _report "C3: bastion address == bastion.tf local.bastion_private_ip ($src_b), on the Host jump line" ok
else _report "C3: bastion address" bad "src=[$src_b]"; fi
# C4 algorithms: the committed web pins' own algorithm; bastion and git-data host keys' tls algorithm.
cases=$((cases + 1))
c4=""
for a in web-1 web-2; do
  alg="$(awk '!/^[[:space:]]*#/ && NF { print $1; exit }' "$INFRA/$a-ssh-host-key.pub")"
  [[ "$alg" == "${ALG[$a]}" ]] || c4+=" $a:pin=$alg"
done
tls_alg() { awk -v r="resource \"tls_private_key\" \"$2\" {" 'index($0, r) == 1 { f = 1; next } f && /algorithm/ { gsub(/[" ]/, ""); split($0, a, "="); print a[2]; exit }' "$1"; }
[[ "$(tls_alg "$INFRA/bastion.tf" bastion_host_ssh)" == ED25519 && "${ALG[bastion]}" == ssh-ed25519 ]] || c4+=" bastion"
[[ "$(tls_alg "$INFRA/git-data.tf" git_data_host_ssh)" == ED25519 && "${ALG[git-data]}" == ssh-ed25519 ]] || c4+=" git-data"
if [[ -z "$c4" ]]; then _report "C4: per-hop algorithms == the committed pins' and the Terraform host keys' algorithms" ok
else _report "C4: per-hop algorithms" bad "$c4"; fi
# C5 users: web hosts AllowUsers root; bastion AllowUsers soleur-jump + the users entry; git-data root login.
cases=$((cases + 1))
c5=""
grep -qE '^[[:space:]]+AllowUsers root$' "$INFRA/cloud-init.yml" && [[ "${USERN[web-1]}" == root && "${USERN[web-2]}" == root ]] || c5+=" web"
grep -qE "^[[:space:]]+AllowUsers ${USERN[bastion]}\$" "$INFRA/bastion-cloud-init.yml" || c5+=" bastion-allowusers"
grep -qE "^[[:space:]]+- name: ${USERN[bastion]}\$" "$INFRA/bastion-cloud-init.yml" || c5+=" bastion-user"
grep -qE '^[[:space:]]+PermitRootLogin prohibit-password$' "$INFRA/cloud-init-git-data.yml" && [[ "${USERN[git-data]}" == root ]] || c5+=" git-data"
if [[ -z "$c5" ]]; then _report "C5: logins == cloud-init.yml AllowUsers, bastion-cloud-init.yml user, git-data root login" ok
else _report "C5: logins" bad "$c5"; fi
# C6 the generator's table keys == web_hosts keys + git-data (the config with git-data names exactly those targets).
cases=$((cases + 1))
tk="$(awk '$1 == "Host" && $2 != "*" { print ($2 == "jump" ? $3 : $2) }' "${CFG[bastion]}" | sort | paste -sd' ' -)"
want_tk="$( { awk '{ print $1 }' <<<"$src_web"; echo git-data; echo bastion; } | sort | paste -sd' ' -)"
if [[ "$tk" == "$want_tk" ]]; then _report "C6: the target table == web_hosts keys + git-data (holder bastion lists all three)" ok
else _report "C6: the target table == web_hosts keys + git-data" bad "got [$tk] want [$want_tk]"; fi
# C7 the forward ports never collide with the jump port and sit in the 22NN NAT range teardown accepts.
cases=$((cases + 1))
c7=""
while read -r _t _ip port; do
  [[ "$port" != "$JUMP_PORT" && "$port" =~ ^22[0-9]{2}$ ]] || c7+=" $_t:$port"
done <<<"$(bash "$GEN" --print-web-targets 2>/dev/null || true)"
[[ "$JUMP_PORT" =~ ^22[0-9]{2}$ ]] || c7+=" jump:$JUMP_PORT"
if [[ -z "$c7" ]]; then _report "C7: forward ports are distinct from the jump port and inside teardown's 22NN NAT shape" ok
else _report "C7: forward ports" bad "$c7"; fi

# ── Accounting (ADR-193) ─────────────────────────────────────────────────────────────────────
if [[ $((pass + fail)) -ne "$cases" ]]; then
  printf '[FATAL] accounting: pass+fail (%d) != cases (%d)\n' "$((pass + fail))" "$cases" >&2; exit 1
fi
FLOOR=117  # measured 2026-12-12: 100 prior + AH1..AH17 (+17, #13764 T1 + TD-6)
if (( cases < FLOOR )); then
  printf '[FATAL] anti-vacuity floor: only %d cases ran, expected >= %d\n' "$cases" "$FLOOR" >&2; exit 1
fi
echo "=== write-ssh-config: $pass passed, $fail failed ($cases cases) ==="
if (( fail > 0 )); then printf '  - %s\n' "${FAILURES[@]}" >&2; exit 1; fi
