#!/usr/bin/env bash
# Fixture tests for .github/scripts/apt-install-retry.sh, the bounded retry around the
# bubblewrap/socat apt install in ci.yml, main-health-monitor.yml and
# scheduled-real-sdk-ask-probe.yml (#13512).
#
# R-rows run the helper with `sudo`, `timeout`, `apt-get`, `dpkg` and `sleep` stubs first on PATH,
# under the REAL timeout, so a helper that lost its bound cannot hang the suite. Every apt or dpkg
# call lands in ONE ordered log as the triple `sudo` -> `timeout:<grace>/<cap>` -> `<stage>`, so a
# call that drops either wrapper, or swaps them, changes the log every row compares.
# W-rows read every workflow and composite action that calls the helper or installs bubblewrap/socat.
# Residual the census cannot see: a package list passed through a variable or matrix value, and apt
# run inside a script or Dockerfile a workflow invokes (those sites are listed in #13582).
#
# Bash and awk only (run-all.sh contract, #6454): no apt, no python, no network.
set -uo pipefail
export LC_ALL=C
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
SCRIPT="$REPO_ROOT/.github/scripts/apt-install-retry.sh"
WF_DIR="$REPO_ROOT/.github/workflows"
[[ -f "$SCRIPT" ]] || { echo "FAIL: $SCRIPT not found"; exit 1; }
REAL_TIMEOUT=$(command -v timeout) || { echo "FAIL: no timeout(1)"; exit 1; }

# Canonical fixture-root guard, byte-for-byte from plugins/soleur/test/test-helpers.sh.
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

TMP=$(mktemp -d "${TMPDIR%/}/apt-install-retry-test.XXXXXXXX")
assert_fixture_dir "$TMP"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
pass() { echo "PASS [$1]"; PASS=$((PASS+1)); }
fail() { echo "FAIL [$1]: $2"; FAIL=$((FAIL+1)); }
# eq <label> <actual> <expected>
eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "expected '$3', got '$2'"; fi; }

# Instrument self-test: the helpers must be able to accept AND reject, or no verdict below counts.
eq "selftest-right" a a >/dev/null
eq "selftest-wrong" a b >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf 'FATAL: eq() cannot accept or cannot reject (PASS=%s FAIL=%s)\n' "$PASS" "$FAIL"
  exit 1
fi
PASS=0
FAIL=0

# ---------------------------------------------------------------------------
# The helper's constants, read from the helper itself (anchored, number-only, exactly once).
# A miss or a duplicate is FATAL: an empty value fed to a comparison would pass it.
# ---------------------------------------------------------------------------
read_const() {
  local name=$1 n
  n=$(grep -cE "^readonly ${name}=[0-9]+\$" "$SCRIPT")
  if [[ "$n" != 1 ]]; then
    printf 'FATAL: expected exactly one "readonly %s=<number>" line in the helper, found %s\n' "$name" "$n"
    exit 1
  fi
  sed -nE "s/^readonly ${name}=([0-9]+)\$/\\1/p" "$SCRIPT"
}
CAP=$(read_const APT_CALL_CAP) || exit 1
GRACE=$(read_const APT_KILL_GRACE) || exit 1
REPAIR=$(read_const APT_REPAIR_CAP) || exit 1
n_backoff=$(grep -cE '^readonly -a APT_BACKOFF=\(([0-9]+( [0-9]+)*)\)$' "$SCRIPT")
if [[ "$n_backoff" != 1 ]]; then
  printf 'FATAL: expected exactly one "readonly -a APT_BACKOFF=(<numbers>)" line, found %s\n' "$n_backoff"
  exit 1
fi
read -ra BACKOFF <<< "$(sed -nE 's/^readonly -a APT_BACKOFF=\(([0-9 ]+)\)$/\1/p' "$SCRIPT")"
ATTEMPTS=$(( ${#BACKOFF[@]} + 1 ))
backoff_sum=0
for b in "${BACKOFF[@]}"; do backoff_sum=$(( backoff_sum + b )); done
# Worst case: every apt call runs to its cap plus the kill grace, every repair likewise, every wait.
WORST=$(( ATTEMPTS * 2 * (CAP + GRACE) + backoff_sum + (ATTEMPTS - 1) * (REPAIR + GRACE) ))

# ceiling_ok <minutes> <worst-case seconds>: rc 0 when the ceiling leaves >= 20% headroom,
# 1 when it does not, 2 when either operand is not a number (never a silent pass).
ceiling_ok() {
  [[ "${1-}" =~ ^[0-9]+$ && "${2-}" =~ ^[0-9]+$ ]] || return 2
  (( 10 * $1 * 60 >= 12 * $2 ))
}
eq "C1 derived worst case is 690 s today" "$WORST" 690
eq "C1 attempts derived from the backoff array" "$ATTEMPTS" 3
ceiling_ok 14 "$WORST"; eq "C2 comparator accepts 14 min" "$?" 0
ceiling_ok 11 "$WORST"; eq "C2 comparator rejects 11 min" "$?" 1
ceiling_ok 14 ""; eq "C2 comparator refuses an empty worst case" "$?" 2
# WORST assumes two apt calls per attempt and one repair between attempts: pin that shape, so a
# third call or a repair on attempt 1 reds here instead of leaving WORST stale.
code_only=$(grep -vE '^[[:space:]]*#' "$SCRIPT")
eq "C3 the loop makes exactly two apt calls" "$(grep -cE '^[[:space:]]*apt_call (update|install)' <<< "$code_only")" 2
eq "C3 exactly two sudo -n timeout sites (apt_call, repair)" "$(grep -c 'sudo -n timeout -k' <<< "$code_only")" 2

PKGS=(bubblewrap socat)
OPTS="-o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15"
UPD_ARGV="$OPTS update"
ins_argv() { echo "$OPTS install -y --no-install-recommends $*"; }
# log <words>: expand short stage names to the exact triples the shared log records.
log() {
  local w out=""
  for w in "$@"; do
    case "$w" in
      update|install) out+="sudo timeout:${GRACE}/${CAP} $w " ;;
      dpkg) out+="sudo timeout:${GRACE}/${REPAIR} dpkg " ;;
      *) out+="?$w? " ;;
    esac
  done
  echo "${out% }"
}

# ---------------------------------------------------------------------------
# Stubs. Each appends its entry to ONE shared ordered log BEFORE checking its argv, as
# REFUSED:<argv> when it then refuses with exit 64.
# ---------------------------------------------------------------------------
assert_fixture_dir "$TMP"
mkdir -p "$TMP/bin"

cat > "$TMP/bin/sudo" <<'STUB'
#!/bin/bash
if [[ "${1-}" != "-n" ]]; then echo "REFUSED:sudo $*" >> "${CALLS:?}"; exit 64; fi
echo "sudo" >> "${CALLS:?}"
shift
exec "$@"
STUB
cat > "$TMP/bin/timeout" <<'STUB'
#!/bin/bash
if [[ "${1-}" == "-k" && "${2-}" == "$S_GRACE" && "${3-}" == "$S_CAP" && "${4-}" == "apt-get" ]] ||
   [[ "${1-}" == "-k" && "${2-}" == "$S_GRACE" && "${3-}" == "$S_REPAIR" && "${4-}" == "dpkg" ]]; then
  echo "timeout:$2/$3" >> "${CALLS:?}"
  shift 3
  exec "$@"
fi
echo "REFUSED:timeout $*" >> "${CALLS:?}"
exit 64
STUB
cat > "$TMP/bin/apt-get" <<'STUB'
#!/bin/bash
# Call n of a stage exits with the n-th word of UPD_RC / INS_RC (the last repeats).
printf '%s\n' "$*" >> "${ARGV_LOG:?}"
if [[ "$*" == "$EXPECT_UPD" ]]; then stage=update; codes=(${UPD_RC:-0})
elif [[ "$*" == "$EXPECT_INS" ]]; then stage=install; codes=(${INS_RC:-0})
else echo "REFUSED:apt-get $*" >> "${CALLS:?}"; exit 64; fi
echo "$stage" >> "${CALLS:?}"
n=$(grep -cx "$stage" "$CALLS")
echo "STUB-OUT $stage $n"
(( n > ${#codes[@]} )) && n=${#codes[@]}
rc=${codes[n-1]}
# apt prints its error only on a failing call.
[[ "$stage" == install && "$rc" != 0 && -n "${INS_STDERR:-}" ]] && echo "$INS_STDERR" >&2
exit "$rc"
STUB
cat > "$TMP/bin/dpkg" <<'STUB'
#!/bin/bash
if [[ "$*" != "--configure -a" ]]; then echo "REFUSED:dpkg $*" >> "${CALLS:?}"; exit 64; fi
echo "dpkg" >> "${CALLS:?}"
exit "${DPKG_RC:-0}"
STUB
cat > "$TMP/bin/sleep" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${CALLS_SL:?}"
if [[ "${SLEEP_INT:-0}" == 1 ]]; then
  pid=$(cat "${HELPER_PID:?}")
  if [[ ! "$pid" =~ ^[1-9][0-9]*$ ]] || (( pid == 1 )); then echo "STUB-REFUSED pid: $pid" >&2; exit 64; fi
  kill -INT "$pid"
fi
exit 0
STUB
chmod +x "$TMP/bin/sudo" "$TMP/bin/timeout" "$TMP/bin/apt-get" "$TMP/bin/dpkg" "$TMP/bin/sleep"

# ---------------------------------------------------------------------------
# apt configuration fixture trees (APT_ROOT). No row reads the host's /etc/apt.
# ---------------------------------------------------------------------------
mkfx() { assert_fixture_dir "$TMP"; mkdir -p "$TMP/fx/$1/etc/apt/sources.list.d"; }
mkfx mirror      # the real runner shape: deb822 source through the mirrorlist, one archive index
cat > "$TMP/fx/mirror/etc/apt/sources.list.d/ubuntu.sources" <<'EOF'
Types: deb
URIs: mirror+file:/etc/apt/apt-mirrors.txt
Suites: noble noble-updates
Components: main restricted universe multiverse
EOF
echo "http://azure.archive.ubuntu.com/ubuntu/	priority:1" > "$TMP/fx/mirror/etc/apt/apt-mirrors.txt"
mkdir -p "$TMP/fx/mirror/var/lib/apt/lists"
# The names apt writes on a mirror+file: source (measured, ubuntu:24.04): named after the
# mirrorlist file, never after the host it reached. The Microsoft index must not count.
: > "$TMP/fx/mirror/var/lib/apt/lists/_etc_apt_apt-mirrors.txt_dists_noble_main_binary-amd64_Packages.lz4"
: > "$TMP/fx/mirror/var/lib/apt/lists/_etc_apt_apt-mirrors.txt_dists_noble_InRelease"
: > "$TMP/fx/mirror/var/lib/apt/lists/packages.microsoft.com_ubuntu_24.04_prod_dists_noble_main_binary-amd64_Packages"
mkfx msonly      # the failure-1 signature: only packages.microsoft.com, no index
printf '%s\n' "deb [arch=amd64,arm64,armhf] https://packages.microsoft.com/ubuntu/24.04/prod noble main" \
  "# deb http://archive.ubuntu.com/ubuntu noble main" \
  > "$TMP/fx/msonly/etc/apt/sources.list.d/microsoft-prod.list"
mkfx msfile      # same, plus a mirrorlist FILE that no source references
cp "$TMP/fx/msonly/etc/apt/sources.list.d/microsoft-prod.list" "$TMP/fx/msfile/etc/apt/sources.list.d/"
cp "$TMP/fx/mirror/etc/apt/apt-mirrors.txt" "$TMP/fx/msfile/etc/apt/"
mkdir -p "$TMP/fx/empty"
mkdir -p "$TMP/fx/plainidx/var/lib/apt/lists"   # a plain archive URI names its index after the host
: > "$TMP/fx/plainidx/var/lib/apt/lists/azure.archive.ubuntu.com_ubuntu_dists_noble_main_binary-amd64_Packages"
mkfx listarch    # archive via a one-line source with a multi-word option block
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] http://azure.archive.ubuntu.com/ubuntu noble main" \
  > "$TMP/fx/listarch/etc/apt/sources.list.d/ubuntu.list"
mkfx srconly     # only a deb-src line for the archive: no binary packages come from it
cp "$TMP/fx/msonly/etc/apt/sources.list.d/microsoft-prod.list" "$TMP/fx/srconly/etc/apt/sources.list.d/"
echo "deb-src http://archive.ubuntu.com/ubuntu noble main" > "$TMP/fx/srconly/etc/apt/sources.list.d/src.list"
mkfx second      # archive as the SECOND URI of a deb822 URIs: line
printf 'Types: deb\nURIs: https://packages.microsoft.com/x http://archive.ubuntu.com/ubuntu/\nSuites: noble\n' \
  > "$TMP/fx/second/etc/apt/sources.list.d/two.sources"
mkfx disabled    # archive stanza switched off, a deb-src-only archive stanza, one live Microsoft stanza
printf 'Types: deb\nURIs: http://azure.archive.ubuntu.com/ubuntu/\nEnabled: no\n\nTypes: deb-src\nURIs: http://archive.ubuntu.com/ubuntu/\n\nTypes: deb\nURIs: https://packages.microsoft.com/y\n' \
  > "$TMP/fx/disabled/etc/apt/sources.list.d/off.sources"
mkfx nonl        # lowercase key, value on a continuation line, no trailing newline
printf 'Types: deb\nSuites: noble\nuris:\n http://archive.ubuntu.com/ubuntu/' \
  > "$TMP/fx/nonl/etc/apt/sources.list.d/cont.sources"
mkfx creds       # a source URI carrying credentials, one with a raw @ in the password
printf '%s\n' "deb https://ci-user:not-a-real-secret@archive.ubuntu.com/ubuntu noble main" \
  "deb https://u:not-a-@real-secret@packages.microsoft.com/z noble main" \
  > "$TMP/fx/creds/etc/apt/sources.list.d/auth.list"
mkfx mixed       # Types with deb and deb-src, a tab, CRLF line ends, Enabled: yes; plus Enabled: false
printf 'Types:\tdeb deb-src\r\nURIs: http://archive.ubuntu.com/ubuntu/\r\nEnabled: yes\r\n\r\nTypes: deb\r\nURIs: https://packages.microsoft.com/w\r\nEnabled: false\r\n' \
  > "$TMP/fx/mixed/etc/apt/sources.list.d/mixed.sources"
mkfx ports       # arm64 runners use ports.ubuntu.com
echo "deb http://ports.ubuntu.com/ubuntu-ports noble main" > "$TMP/fx/ports/etc/apt/sources.list.d/ports.list"
mkdir -p "$TMP/fx/ports/var/lib/apt/lists"
: > "$TMP/fx/ports/var/lib/apt/lists/ports.ubuntu.com_ubuntu-ports_dists_noble_main_binary-arm64_Packages"

# drive [VAR=value ...] -- <packages>: run the helper; sets OUT, RC_GOT, LOG, SLEEPS.
# --default-signal=INT: a suite started with `&` inherits SIGINT ignored, and bash cannot trap a
# signal that was ignored on entry. The helper's own PID is written before the exec, so the sleep
# stub signals that one process and never a parent it looked up.
drive() {
  local envs=() root="$TMP/fx/mirror"
  while [[ $# -gt 0 && "$1" != "--" ]]; do
    case "$1" in APT_ROOT=*) root=${1#APT_ROOT=} ;; *) envs+=("$1") ;; esac
    shift
  done
  shift
  case "$root" in "$TMP"/*) : ;; *) echo "FATAL: APT_ROOT $root is outside the fixture root"; exit 2 ;; esac
  assert_fixture_dir "$TMP"
  : > "$TMP/all.calls"; : > "$TMP/argv.calls"; : > "$TMP/sl.calls"; : > "$TMP/helper.pid"
  RC_GOT=0
  # shellcheck disable=SC2016  # $$, $HELPER_PID and $1 belong to the inner bash
  ( cd "$TMP" && env --default-signal=INT -u CDPATH PATH="$TMP/bin:$PATH" \
      CALLS="$TMP/all.calls" ARGV_LOG="$TMP/argv.calls" CALLS_SL="$TMP/sl.calls" \
      HELPER_PID="$TMP/helper.pid" S_GRACE="$GRACE" S_CAP="$CAP" S_REPAIR="$REPAIR" \
      EXPECT_UPD="$UPD_ARGV" EXPECT_INS="$(ins_argv "$@")" APT_ROOT="$root" "${envs[@]}" \
      "$REAL_TIMEOUT" -k 2 20 bash -c 'echo "$$" > "$HELPER_PID" || exit 66; shift; exec bash "$@"' _ _ "$SCRIPT" "$@" \
  ) > "$TMP/out" 2>&1 || RC_GOT=$?
  OUT=$(cat "$TMP/out")
  LOG=$(tr '\n' ' ' < "$TMP/all.calls"); LOG=${LOG% }
  SLEEPS=$(tr '\n' ' ' < "$TMP/sl.calls"); SLEEPS=${SLEEPS% }
}
count() { grep -c -- "$1" <<< "$OUT"; }
refused() { grep -c '^REFUSED' "$TMP/all.calls"; }
first_line() { grep -n -m1 -- "$1" <<< "$OUT" | cut -d: -f1; }

# ---------------------------------------------------------------------------
# Helper rows
# ---------------------------------------------------------------------------
drive -- "${PKGS[@]}"
eq "R1 first try: rc" "$RC_GOT" 0
eq "R1 first try: log" "$LOG" "$(log update install)"
eq "R1 first try: no refusal" "$(refused)" 0
eq "R1 first try: no sleep" "$SLEEPS" ""
eq "R1 first try: no annotation" "$(count '^::')" 0
eq "R1 first try: no APT_ line" "$(count '^APT_')" 0
eq "R8 success argv: exact ordered apt-get calls" "$(cat "$TMP/argv.calls")" \
   "$UPD_ARGV
$(ins_argv "${PKGS[@]}")"

drive UPD_RC="100 0" -- "${PKGS[@]}"
eq "R2 update fails once: rc" "$RC_GOT" 0
eq "R2 update fails once: log" "$LOG" "$(log update dpkg update install)"
eq "R2 update fails once: no refusal" "$(refused)" 0
eq "R2 update fails once: sleeps" "$SLEEPS" "${BACKOFF[0]}"
eq "R2 update fails once: one warning" "$(count '^::warning::')" 1
eq "R2 update fails once: warning text" \
   "$(count "^::warning::apt update attempt 1/$ATTEMPTS exited 100; retrying in ${BACKOFF[0]}s\$")" 1

drive UPD_RC=0 INS_RC="100 0" INS_STDERR="E: Unable to locate package bubblewrap" -- "${PKGS[@]}"
eq "R3 install fails once: rc" "$RC_GOT" 0
eq "R3 install fails once: update re-runs" "$LOG" "$(log update install dpkg update install)"
eq "R3 install fails once: no refusal" "$(refused)" 0
eq "R3 install fails once: warning text" \
   "$(count "^::warning::apt install attempt 1/$ATTEMPTS exited 100; retrying in ${BACKOFF[0]}s\$")" 1
eq "R3 install fails once: apt stdout kept" "$(count '^STUB-OUT install 1$')" 1
eq "R3 install fails once: apt stderr kept" "$(count '^E: Unable to locate package bubblewrap$')" 1

# R4 exhaustion, table-driven: env | last rc | stage | cause
while IFS='|' read -r envspec want_rc stage cause title; do
  # shellcheck disable=SC2086  # envspec is a word list of VAR=value
  drive $envspec -- "${PKGS[@]}"
  tag="R4 exhausted ($envspec)"
  eq "$tag: rc" "$RC_GOT" "$want_rc"
  if [[ "$stage" == update ]]; then
    want_log=$(log update dpkg update dpkg update)
  else
    want_log=$(log update install dpkg update install dpkg update install)
  fi
  eq "$tag: 3 attempts, 2 repairs" "$LOG" "$want_log"
  eq "$tag: no refusal" "$(refused)" 0
  eq "$tag: sleeps" "$SLEEPS" "${BACKOFF[*]}"
  eq "$tag: two warnings" "$(count '^::warning::')" 2
  eq "$tag: warning 1" \
     "$(count "^::warning::apt $stage attempt 1/$ATTEMPTS exited $want_rc; retrying in ${BACKOFF[0]}s\$")" 1
  eq "$tag: warning 2" \
     "$(count "^::warning::apt $stage attempt 2/$ATTEMPTS exited $want_rc; retrying in ${BACKOFF[1]}s\$")" 1
  eq "$tag: one error" "$(count '^::error')" 1
  if [[ "$title" == mirror ]]; then
    want_err="::error title=apt mirror unavailable::apt $stage failed on all $ATTEMPTS attempts (last exit $want_rc: $cause). The runner's Ubuntu package mirror is unreachable or stalled; this is not a test failure (#13512)."
  else
    want_err="::error title=apt install failed::apt $stage failed on all $ATTEMPTS attempts (last exit $want_rc: $cause). If the APT_SOURCES and APT_LISTS lines below show no Ubuntu archive, the runner's mirror is the cause; this is not a test failure (#13512)."
  fi
  eq "$tag: error text" "$(grep -cxF -- "$want_err" <<< "$OUT")" 1
  eq "$tag: one marker" "$(count "^APT_MIRROR_UNAVAILABLE stage=$stage rc=$want_rc attempts=3\$")" 1
  eq "$tag: one APT_LISTS line" "$(count '^APT_LISTS ')" 1
  m=$(first_line '^APT_MIRROR_UNAVAILABLE '); s=$(first_line '^APT_SOURCES ')
  if [[ "$m" =~ ^[0-9]+$ && "$s" =~ ^[0-9]+$ ]] && (( m < s )); then
    pass "$tag: marker precedes the inventory"
  else
    fail "$tag: marker precedes the inventory" "marker line '$m', first APT_SOURCES line '$s'"
  fi
  eq "$tag: apt output on every call" "$(count '^STUB-OUT ')" "$(grep -cxE 'update|install' "$TMP/all.calls")"
done <<TABLE
UPD_RC=124|124|update|stalled, cut by the ${CAP}s cap|mirror
UPD_RC=137|137|update|killed: the ${CAP}s cap or out of memory|mirror
UPD_RC=100|100|update|apt error (see the apt output above)|mirror
UPD_RC=1|1|update|unexpected exit|neutral
UPD_RC=0 INS_RC=124|124|install|stalled, cut by the ${CAP}s cap|mirror
UPD_RC=0 INS_RC=137|137|install|killed: the ${CAP}s cap or out of memory|mirror
UPD_RC=0 INS_RC=100|100|install|apt error (see the apt output above)|neutral
TABLE

# The last R4 row is the install-stage exhaustion: tie the worst case to what the loop ran.
trace=$(( $(sed -nE 's#^timeout:([0-9]+)/([0-9]+)$#\1+\2+#p' "$TMP/all.calls" | tr -d '\n')0 ))
for s in $SLEEPS; do trace=$(( trace + s )); done
eq "R4 worst case recomputed from the trace" "$trace" "$WORST"
want_argv=""
for _ in 1 2 3; do want_argv+="$UPD_ARGV"$'\n'"$(ins_argv "${PKGS[@]}")"$'\n'; done
eq "R8 exhaustion argv: exact ordered apt-get calls" "$(cat "$TMP/argv.calls")" "${want_argv%$'\n'}"

drive UPD_RC=0 INS_RC="124 137 100" -- "${PKGS[@]}"
eq "R5 last rc wins (install): rc" "$RC_GOT" 100
eq "R5 last rc wins (install): marker" "$(count '^APT_MIRROR_UNAVAILABLE stage=install rc=100 attempts=3$')" 1
eq "R5 last rc wins (install): cause" "$(count 'last exit 100: apt error (see the apt output above)')" 1

drive UPD_RC="124 100 137" -- "${PKGS[@]}"
eq "R5b last rc wins (update): rc" "$RC_GOT" 137
eq "R5b last rc wins (update): marker" "$(count '^APT_MIRROR_UNAVAILABLE stage=update rc=137 attempts=3$')" 1
eq "R5b last rc wins (update): cause" "$(count "last exit 137: killed: the ${CAP}s cap or out of memory")" 1

drive UPD_RC="100 0" DPKG_RC=124 -- "${PKGS[@]}"
eq "R16 a failed repair still retries: rc" "$RC_GOT" 0
eq "R16 a failed repair still retries: log" "$LOG" "$(log update dpkg update install)"
eq "R16 a failed repair still retries: no error" "$(count '^::error')" 0

drive -- jq
eq "R9 other package: rc" "$RC_GOT" 0
eq "R9 other package: no refusal" "$(refused)" 0
eq "R9 other package: install argv" "$(tail -n1 "$TMP/argv.calls")" "$(ins_argv jq)"

drive UPD_RC=100 -- "${PKGS[@]}"
eq "R11 mirrorlist source: listed" "$(count '^APT_SOURCES mirror+file:/etc/apt/apt-mirrors.txt$')" 1
eq "R11 mirrorlist source: mirrorlist-named index counted, Microsoft index not" "$(count '^APT_LISTS archive_indexes=1$')" 1
eq "R11 mirrorlist source: archive counts as configured" "$(count 'no Ubuntu archive source configured')" 0

drive UPD_RC=100 APT_ROOT="$TMP/fx/msonly" -- "${PKGS[@]}"
eq "R12 archive absent: rc is apt's" "$RC_GOT" 100
eq "R12 archive absent: one-line deb source listed" \
   "$(count '^APT_SOURCES https://packages.microsoft.com/ubuntu/24.04/prod$')" 1
eq "R12 archive absent: named" "$(count '^APT_SOURCES no Ubuntu archive source configured$')" 1
eq "R12 archive absent: no index" "$(count '^APT_LISTS archive_indexes=0$')" 1

drive UPD_RC=100 APT_ROOT="$TMP/fx/msfile" -- "${PKGS[@]}"
eq "R12b mirrorlist file alone is not a source" "$(count '^APT_SOURCES no Ubuntu archive source configured$')" 1

drive UPD_RC=100 APT_ROOT="$TMP/fx/plainidx" -- "${PKGS[@]}"
eq "R11c host-named archive index counted" "$(count '^APT_LISTS archive_indexes=1$')" 1

# inv_rows <fixture>: run the helper to exhaustion on that fixture; INV = its APT_SOURCES lines.
inv() { drive UPD_RC=100 APT_ROOT="$TMP/fx/$1" -- "${PKGS[@]}"; INV=$(grep '^APT_SOURCES ' <<< "$OUT"); }
inv listarch
eq "R11b one-line archive behind a multi-word option block" "$INV" "APT_SOURCES http://azure.archive.ubuntu.com/ubuntu"
inv second
eq "R11b archive as the second deb822 URI" "$INV" "APT_SOURCES https://packages.microsoft.com/x
APT_SOURCES http://archive.ubuntu.com/ubuntu/"
inv srconly
eq "R12c a deb-src archive line is not a source" "$INV" "APT_SOURCES https://packages.microsoft.com/ubuntu/24.04/prod
APT_SOURCES no Ubuntu archive source configured"
inv disabled
eq "R12d Enabled: no and deb-src-only stanzas are not sources" "$INV" "APT_SOURCES https://packages.microsoft.com/y
APT_SOURCES no Ubuntu archive source configured"
inv nonl
eq "R11d lowercase key, continuation value, no trailing newline" "$INV" "APT_SOURCES http://archive.ubuntu.com/ubuntu/"
inv creds
eq "R11e credentials stripped from a printed source" "$INV" "APT_SOURCES https://archive.ubuntu.com/ubuntu
APT_SOURCES https://packages.microsoft.com/z"
eq "R11e the secret never prints" "$(count 'real-secret')" 0
inv mixed
eq "R11f deb+deb-src, tab, CRLF, Enabled: yes counted; Enabled: false not" "$INV" "APT_SOURCES http://archive.ubuntu.com/ubuntu/"
inv ports
eq "R11g ports.ubuntu.com is the archive" "$INV" "APT_SOURCES http://ports.ubuntu.com/ubuntu-ports"
eq "R11g ports.ubuntu.com index counted" "$(count '^APT_LISTS archive_indexes=1$')" 1

drive UPD_RC=100 APT_ROOT="$TMP/fx/empty" -- "${PKGS[@]}"
eq "R13 no apt config: rc is apt's" "$RC_GOT" 100
eq "R13 no apt config: marker" "$(count '^APT_MIRROR_UNAVAILABLE ')" 1
eq "R13 no apt config: error" "$(count '^::error')" 1
eq "R13 no apt config: archive absent named" "$(count '^APT_SOURCES no Ubuntu archive source configured$')" 1
eq "R13 no apt config: no index" "$(count '^APT_LISTS archive_indexes=0$')" 1
eq "R13 no apt config: no literal glob" "$(grep -c '^APT_.*\*' <<< "$OUT")" 0

drive UPD_RC=100 SLEEP_INT=1 -- "${PKGS[@]}"
eq "R14 cancelled during a wait: rc" "$RC_GOT" 130
eq "R14 cancelled during a wait: log" "$LOG" "$(log update)"
eq "R14 cancelled during a wait: no error" "$(count '^::error')" 0
eq "R14 cancelled during a wait: no marker" "$(count '^APT_MIRROR_UNAVAILABLE')" 0

# ---------------------------------------------------------------------------
# W-rows: every workflow that installs bubblewrap/socat
# ---------------------------------------------------------------------------
shopt -s nullglob
WFS=("$WF_DIR"/*.yml "$WF_DIR"/*.yaml)
ACTIONS=("$REPO_ROOT"/.github/actions/*/action.yml "$REPO_ROOT"/.github/actions/*/action.yaml)
shopt -u nullglob
if (( ${#WFS[@]} > 0 )); then pass "W0 the workflow glob matched ${#WFS[@]} files"; else fail "W0 the workflow glob matched" "0 files"; fi

# The only workflow whose helper steps carry no step ceiling: its check (6) reads the FIRST step
# ceiling in a job as the suite's, so a timed apt step ahead of the suite would shadow it (CTO fork A).
UNTIMED_WF=main-health-monitor.yml
# A helper step's call line, whole: no prefix (echo), no suffix (|| true).
CALL_RE='^[[:space:]]*bash \.github/scripts/apt-install-retry\.sh [a-z0-9.+ -]+$'
# Any apt or apt-get install, once the helper's own name is taken out of the line.
APT_RE='\bapt(-get)?\b.*\binstall\b'

# logical <file>: non-comment lines with backslash continuations joined.
logical() {
  awk '/^[[:space:]]*#/ {next}
       { if (sub(/\\[[:space:]]*$/, "")) { buf = buf $0 " "; next } print buf $0; buf = "" }
       END { if (buf != "") print buf }' "$1"
}
# A helper call is ANY mention of the helper's name under jobs: (workflows) or runs: (composite
# actions), however it is spelled; W2 then requires the one allowed spelling. A trigger's paths:
# entry naming the file sits outside jobs: and is not a call.
in_jobs() { awk '/^[^ #]/ { top = $1 } top == "jobs:" || top == "runs:"' "$1"; }
bare=0; calls=0
for wf in "${WFS[@]}" "${ACTIONS[@]}"; do
  code=$(logical "$wf")
  bare=$(( bare + $(grep -E "$APT_RE" <<< "${code//apt-install-retry.sh/}" | grep -cE 'bubblewrap|socat') ))
  calls=$(( calls + $(in_jobs "$wf" | grep -vE '^[[:space:]]*#' | grep -c 'apt-install-retry\.sh') ))
done
eq "W1 no workflow or composite action installs bubblewrap/socat with a bare apt/apt-get (install them via \`bash .github/scripts/apt-install-retry.sh <pkgs>\`)" "$bare" 0
if (( calls >= 5 )); then pass "W1 at least 5 helper calls ($calls)"; else fail "W1 at least 5 helper calls" "found $calls"; fi

# helper_steps <file>: each step block (6-space `- ` delimited, under jobs:) naming the helper,
# comment lines dropped, prefixed by a line STEP.
helper_steps() {
  awk '/^[[:space:]]*#/ {next}
       /^[^ ]/ { flush(); on = 0; top = $1; next }
       top == "jobs:" && /^      - / { flush(); on = 1; blk = $0 "\n"; next }
       /^  [^ ]/ || /^    [^ ]/ { flush(); on = 0; next }
       on { blk = blk $0 "\n" }
       END { flush() }
       function flush() { if (on && blk ~ /apt-install-retry\.sh/) printf "STEP\n%s", blk; blk = "" }' "$1"
}
examined=0; timed=0; untimed_ok=0; w2bad=""
for wf in "${WFS[@]}"; do
  base=$(basename "$wf")
  blocks=$(helper_steps "$wf")
  [[ -z "$blocks" ]] && continue
  while IFS= read -r -d $'\x1e' blk; do
    [[ -z "$blk" ]] && continue
    examined=$(( examined + 1 ))
    (( $(grep -c 'apt-install-retry\.sh' <<< "$blk") == 1 )) || w2bad+=" $base:helper-named-twice"
    (( $(grep -cE "$CALL_RE" <<< "$blk") == 1 )) || w2bad+=" $base:call-line-not-whole"
    (( $(grep -cE '\bapt(-get)?\b' <<< "${blk//apt-install-retry.sh/}") == 0 )) || w2bad+=" $base:apt-beside-helper"
    (( $(grep -c 'working-directory:' <<< "$blk") == 0 )) || w2bad+=" $base:step-working-directory"
    (( $(grep -cE '^[[:space:]]*(cd|pushd)([[:space:]]|$)' <<< "$blk") == 0 )) || w2bad+=" $base:cd-in-step"
    tm=$(sed -nE 's/^        timeout-minutes: *([0-9]+) *$/\1/p' <<< "$blk")
    if [[ "$base" == "$UNTIMED_WF" ]]; then
      if [[ -n "$tm" ]]; then w2bad+=" $base:must-carry-no-step-ceiling"; else untimed_ok=$(( untimed_ok + 1 )); fi
    elif [[ -n "$tm" ]]; then
      timed=$(( timed + 1 ))
      ceiling_ok "$tm" "$WORST" || w2bad+=" $base:ceiling-${tm}min-below-1.2x${WORST}s"
    else
      w2bad+=" $base:no-step-ceiling"
    fi
  done < <(awk '/^STEP$/ { if (n++) printf "\x1e"; next } { print } END { if (n) printf "\x1e" }' <<< "$blocks")
done
eq "W2 every helper step examined (= helper calls)" "$examined" "$calls"
eq "W2 every helper step outside $UNTIMED_WF carries a step ceiling" "$timed" "$(( examined - untimed_ok ))"
eq "W2 helper step bodies and ceilings" "${w2bad# }" ""

# W4: in each job, a full checkout of THIS repo (no path:, sparse-checkout: or repository:) precedes
# every helper step, and no defaults.run.working-directory moves the step's cwd off the repo root.
w4ok=0; w4bad=""
for wf in "${WFS[@]}"; do
  res=$(awk -v f="$(basename "$wf")" '
    /^[[:space:]]*#/ {next}
    /^defaults:/ { wfdef = 1; next }
    /^[^ ]/ { wfdef = 0; top = $1 }
    wfdef && /^ +working-directory:/ { wfwd = 1 }
    /^  [^ ]/ { endstep(); seen = 0; jobwd = 0; jobdef = 0; next }
    /^    defaults:/ { jobdef = 1; next }
    /^    [^ ]/ { jobdef = 0 }
    jobdef && /^ +working-directory:/ { jobwd = 1 }
    /^      - / { endstep(); instep = 1; isco = ($0 ~ /uses: actions\/checkout@/); partial = 0 }
    instep && /^        uses: actions\/checkout@/ { isco = 1 }
    instep && /^ +(path|sparse-checkout|repository):/ { partial = 1 }
    top == "jobs:" && instep && /apt-install-retry\.sh/ { print ((seen && !jobwd && !wfwd) ? "OK" : "BAD " f) }
    function endstep() { if (instep && isco && !partial) seen = 1; instep = 0; isco = 0 }
  ' "$wf")
  w4ok=$(( w4ok + $(grep -c '^OK$' <<< "$res") ))
  w4bad+=$(grep '^BAD' <<< "$res" | tr '\n' ' ')
done
eq "W4 a full checkout of this repo precedes every helper step" "$w4ok" "$calls"
eq "W4 no helper step before its checkout or under a moved cwd" "${w4bad% }" ""

# W5: each job that runs the helper has a job ceiling that fits the helper's worst case plus every
# other step ceiling in the job plus 180 s of setup (checkout, runtimes, npm ci). This is what keeps
# a monitor leg (whose apt step is untimed) and the probe from being cut before they report.
# ci.yml's long steps carry no step ceiling (the job ceiling bounds them), so an untimed step would
# count as 0 and the check would collapse to a floor: those jobs declare the long step's measured
# budget here instead (the derivations in ci.yml's job comments). A key no job uses is a failure.
declare -A UNTIMED_BUDGET=(
  ["ci.yml:test-webplat:"]=15             # healthy vitest shard ~10-15 min
  ["ci.yml:test-webplat-mutations:"]=30   # approval-guard1-mutation measured_max ~30
)
declare -A budget_used=()
w5n=0; w5bad=""
for wf in "${WFS[@]}"; do
  rows=$(awk -v f="$(basename "$wf")" '
    /^[[:space:]]*#/ {next}
    /^[^ ]/ { endjob(); injob = 0; top = $1; next }
    top == "jobs:" && /^  [^ ]/ { endjob(); injob = 1; job = $1; jt = ""; sum = 0; has = 0; next }
    injob && /^    timeout-minutes:/ { jt = $2 + 0 }
    injob && /^      - / { endstep(); instep = 1; cur = 0; ish = 0 }
    instep && /^        timeout-minutes:/ { cur = $2 + 0 }
    instep && /apt-install-retry\.sh/ { ish = 1 }
    END { endjob() }
    function endstep() { if (instep) { if (ish) has = 1; else sum += cur } instep = 0 }
    function endjob() { endstep(); if (has) print f "|" job "|" jt "|" sum; has = 0 }
  ' "$wf")
  while IFS='|' read -r f job jt sum; do
    [[ -z "$f" ]] && continue
    w5n=$(( w5n + 1 ))
    if [[ ! "$jt" =~ ^[0-9]+$ ]]; then w5bad+=" $f:$job:no-job-ceiling"; continue; fi
    key="$f:$job"
    if [[ -n "${UNTIMED_BUDGET[$key]-}" ]]; then sum=$(( sum + UNTIMED_BUDGET[$key] )); budget_used[$key]=1; fi
    (( jt * 60 >= sum * 60 + WORST + 180 )) || w5bad+=" $f:$job${jt}min<${sum}min+${WORST}s+180s"
  done <<< "$rows"
done
for key in "${!UNTIMED_BUDGET[@]}"; do [[ -n "${budget_used[$key]-}" ]] || w5bad+=" budget-for-absent-job:$key"; done
eq "W5 every job running the helper examined (= helper calls)" "$w5n" "$calls"
eq "W5 job ceilings fit the helper's worst case beside the other steps" "${w5bad# }" ""

# ---------------------------------------------------------------------------
TOTAL=$((PASS + FAIL))
echo ""
echo "$PASS passed, $FAIL failed ($TOTAL assertions)"
# Anti-vacuity floor (= the green count, 2026-12-05): raise when adding rows, never lower it silently.
MIN_ASSERTIONS=170
if (( TOTAL < MIN_ASSERTIONS )); then
  printf 'FAIL: only %s assertions ran, expected >= %s (a block was deleted or short-circuited)\n' "$TOTAL" "$MIN_ASSERTIONS"
  exit 1
fi
(( FAIL == 0 )) || exit 1
exit 0
