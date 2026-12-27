# shellcheck shell=bash
# Sourced, never executed. Bounded apt for the git-data suites' fixture containers (#9379).
#
# WHY. The #8744 loop bounded the NUMBER of apt attempts (3, Acquire::Retries=5 inside each)
# and not their elapsed time, so one stalled apt fetch could eat a whole suite budget and
# surface as a bare rc=124 kill with an empty log. This puts ONE budget of apt seconds on every
# in-container apt cycle, shared across every container a suite spawns, and makes expiry produce
# exactly what apt exhaustion produced before: a credential-scrubbed log tail, a cause line, the
# bare FIXTURE_APT_FAILED marker, exit 100. Every existing consumer classifier is unchanged, and
# no arm that was fail-closed becomes a skip (ADR-188 amendment, #9379; #8744 keeps ownership hard).
#
# WHY APT-SECONDS AND NOT A WALL-CLOCK DEADLINE. A first cut armed one absolute epoch deadline.
# Measured on a real run, the suite's NON-apt container time (the T5 tarball downloads, sshd) spent
# that budget too, so later healthy primary arms inherited an expired deadline and starved. The
# shared state is therefore a host-owned directory mounted into every container: `budget` (apt
# seconds the suite may spend in total) and `spent` (one line appended per attempt). Only time
# inside the apt cycle is charged.
#
# A stalled attempt is killed at GD_APT_ATTEMPT_CAP (default 90 s) and retried, up to 3 attempts, all
# inside the shared budget. Measured: about one apt cycle in three stalled for the full allotted time and a
# fresh attempt succeeded in about 15 s. Acquire::http::Timeout=15, Acquire::https::Timeout=15 and
# Acquire::Retries=1 (matching .github/scripts/apt-install-retry.sh, #13577) bound idle-socket failover on a
# dead or unresponsive mirror to ~31 s inside a single 90 s attempt while GD_APT_ATTEMPT_CAP=90 remains the
# hard bound on a mirror that answers and stalls.
#
# HOST-DERIVED MIRRORLIST + SHARED LISTS/ARCHIVES + WARM-LISTS SKIP (#10781, #12549). Every container of one
# suite shares `-o Dir::State::lists=<state>/lists -o Dir::Cache::archives=<state>/archives` inside the host-owned
# state dir (`Dir::State::status` stays per container). When `APT_CONFIG` is unset and the container is Ubuntu
# `resolute` on x86 (`x86_64|i686|i386`), `gd_apt_state_arm` stages sanitized `http://`-only `<state>/mirrors.txt`
# (derived from `${GD_APT_HOST_MIRRORS_FILE:-/etc/apt/apt-mirrors.txt}` with explicit `priority:<n>` ordering and
# `archive`/`security` fallbacks) plus `<state>/ubuntu.sources` (`URIs: mirror+file:/work/apt/mirrors.txt`,
# `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg`, zero `Trusted:`), and both apt calls pass
# `-o Dir::Etc::sourcelist=<state>/ubuntu.sources -o Dir::Etc::sourceparts=-`. Callers setting `APT_CONFIG`
# (e.g. bastion HTTPS fixture), non-Ubuntu containers (Debian `bookworm`), or `arm64` skip the `sourcelist`
# override while keeping the shared lists/archives, timeouts, and warm-lists marker. After a container completes
# `update && install` with rc 0, `<state>/updated` (pre-created empty at arm time to prevent `fs.protected_regular=2`
# `EACCES` races with `_apt`) records `${APT_CONFIG:-__default__}:${_os_id}:${_os_code}:${_arch}`; subsequent serial
# containers on `try == 1` with a matching key skip redundant `apt-get update` round-trips, and any non-zero rc
# truncates `<state>/updated` so `try >= 2` always refreshes with `apt-get update` before `install`. A mirror outage
# during the FIRST container still fails closed (#8744).
#
# TWO HALVES.
#   host      gd_apt_state_arm <state-dir> <budget-seconds>   idempotent ON DISK (a second call, even from a
#             subshell, finds `budget` and changes nothing); creates the state dir, copies this file into it,
#             stages `mirrors.txt`/`ubuntu.sources`, pre-creates empty `updated`/`spent` and cache dirs
#             lists/partial + archives/partial (apt exits 100 without them), sets sticky 1777 + go-w permissions,
#             and writes `budget` LAST as the atomic armed sentinel; exports GD_APT_STATE. Returns non-zero on a
#             bad budget or an unwritable dir, which callers must treat as a harness defect. Call it immediately
#             before each apt-bearing `docker run`, which then mounts `-v "$GD_APT_STATE:/work/apt"` (read-write:
#             the container appends to `spent` and updates `updated`).
#             gd_apt_state_summary                            one `GD_APT: spent=..` line for the log
#   container . /work/apt/apt-bounded.sh || exit 97
#             gd_apt_install_bounded <pkg>... || exit $?
#             On EVERY RETURN path (success, decline, apt rc, the 98 unarmed case) it runs `_gd_apt_open_state`:
#             the state dir, `lists/`, and `archives/` stay host-owned sticky 1777 (host `rm -rf` unlinks even
#             root-owned 0644 entries inside a sticky dir it owns), all six top-level state files
#             (`apt-bounded.sh`, `mirrors.txt`, `ubuntu.sources`, `updated`, `budget`, `spent`) and cached regular
#             files directly under `lists/` and `archives/` (`*_Packages`, `*_InRelease`, `*.deb`) are kept
#             `a+r,go-w` (and `chown root:root` when running as root) without ever opening a transient `0666`
#             window via recursive chmod over the root dir, so `_apt` (uid 42) cannot overwrite, rename, or remove
#             them or poison warm-skipped lists/packages. Only scratch subdirectories (`lists/partial`,
#             `archives/partial`, etc.) receive `chmod -R a+rwX` so the host user can remove `_apt`-owned 0500/0700
#             partial dirs.
#             Two paths do NOT reach `_gd_apt_open_state`, by construction and not changed here:
#               - `assert_fixture_dir`'s `exit 2` (an empty/relative/synthetic state or log path ends the shell before
#                 any state exists to open);
#               - a container killed from OUTSIDE (for example by the suite's host-side `timeout`, or a docker rm -f).
#                 It leaves root- and `_apt`-owned 0700 partial dirs the host `rm -rf` cannot remove: debris under the
#                 suite's temp dir on a persistent dev machine (ephemeral CI runners are unaffected), and an orphaned
#                 container can still hold the lists/lock files until it is reaped.
#
# CONTRACT (return codes of gd_apt_install_bounded).
#   0    installed
#   100  environment decline: the shared budget is spent or expired mid-cycle, OR apt itself failed
#        (apt's own rc is 100) on every attempt. FIXTURE_APT_FAILED is the last stderr line.
#   98   state dir missing/unarmed (a site forgot the mount). A harness defect, NEVER 100: there is
#        deliberately no self-armed fallback that would hide the omission.
#   other  apt's own rc when it is not 100 (e.g. 137 from an OOM kill that was not a timeout).
#        Not retried, no marker: 100 sits in the environment allowlists of the rehearsal suite's skip-eligible
#        arms, and mapping an OOM kill onto it would turn a harness defect into a green skip.
# Callers load the lib as its OWN statement ending in `exit 97` (never in an && chain ending in
# `|| exit 100`: a missing mount must not be able to read as the environment decline), and pass the helper's rc
# through (`|| exit $?`): a hardcoded 100 would launder 97/98/137 into the decline.
#
# KNOWN LIMITS (accepted, recorded in the ADR-188 amendment). `timeout -k 5` signals the process GROUP
# with TERM but tracks only its direct child for the KILL, so an apt that ignores TERM is not reaped
# (real apt dies on TERM). A cap kill landing mid-dpkg leaves "dpkg was interrupted" for the next attempt, so
# every retry first runs a `dpkg --configure -a` repair INSIDE the same attempt timeout (the unit suite stubs
# `dpkg` on PATH because it executes this on the host). An OOM kill (137)
# that lands at or after the cap is indistinguishable from a timeout kill by rc and is classed as one.
#
# Discipline: `return`, not `exit` (the one exception is assert_fixture_dir below); no option changes; rc
# captured as `|| rc=$?` so the function is correct under `set -e` (R4's driver runs without it).

# Canonical fixture-dir guard, copied byte-for-byte from the repo's hook suites (the fixture-relative
# ratchet recognises only this exact text; an inline `case` is not accepted). `exit 2` is deliberate here:
# an empty or relative state path is a harness defect and must end the shell with a FATAL line, never
# fall through to a write that retargets the cwd or the filesystem root.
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

_GD_APT_LIB_SELF="${BASH_SOURCE[0]}"

# Sum of the `spent` ledger. Only non-negative integer lines count (awk rejects negative/NaN/scientific values).
_gd_apt_spent() { awk '/^[0-9]+$/ {s += $1} END {printf "%.0f\n", s + 0}' "$1/spent" 2>/dev/null; }

# Stage sanitized http://-only mirrorlist and deb822 ubuntu.sources inside the state dir (#12549).
# Accepts ONLY http:// URIs (pinned stock ubuntu:26.04 ships no /etc/ssl/certs/ca-certificates.crt);
# GPG authenticity comes from Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg (never Trusted:).
# Explicit `\tpriority:<n>` on every line prevents apt methods/mirror.cc from random-shuffling unprioritized entries.
_gd_apt_write_sources() {
  local LC_ALL=C
  local dir="$1" host_file="${GD_APT_HOST_MIRRORS_FILE:-/etc/apt/apt-mirrors.txt}"
  assert_fixture_dir "$dir"
  local -a uris=() prios=() toks=()
  local max_prio=0 line="" line_notab uri prio _tok _i _pnum _port_part _host_part _rest seen=$'\n'
  local _http_re='^http://([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*)(:([0-9]{1,5}))?(/[A-Za-z0-9._/-]*)?$'
  if [ -f "$host_file" ] && [ -r "$host_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"   # strip trailing CRLF only; embedded CR stays a control char and is rejected below
      line_notab="${line//$'\t'/ }"
      case "$line_notab" in *[[:cntrl:]]*) continue ;; esac
      line="${line%%#*}"
      IFS=$' \t' read -r -a toks <<< "$line"
      [ "${#toks[@]}" -gt 0 ] || continue
      uri="${toks[0]}"
      # Reject control chars, @, .. path segments, non-http schemes, empty host/port under LC_ALL=C.
      [[ "$uri" =~ $_http_re ]] || continue
      case "$uri" in */..|*/../*) continue ;; esac
      # Validate port range 1..65535 when explicit port is present (_http_re already enforces 1..5 ASCII digits).
      _rest="${uri#http://}"
      _host_part="${_rest%%/*}"
      case "$_host_part" in
        *:*)
          _port_part="${_host_part#*:}"
          _pnum=$(( 10#$_port_part ))
          if [ "$_pnum" -lt 1 ] || [ "$_pnum" -gt 65535 ]; then continue; fi ;;
      esac
      while [[ "$uri" == */ ]]; do uri="${uri%/}"; done
      uri="${uri}/"
      # Dedup BEFORE priority scanning so a duplicate URI cannot inflate max_prio.
      case "$seen" in *$'\n'"$uri"$'\n'*) continue ;; esac
      seen="${seen}${uri}"$'\n'
      prio=""
      for (( _i=1; _i<${#toks[@]}; _i++ )); do
        _tok="${toks[$_i]}"
        # Cap explicit priority at 6 digits (1..999999) to prevent bash integer overflow on untrusted lines.
        if [[ "$_tok" =~ ^priority:[1-9][0-9]{0,5}$ ]]; then
          prio="${_tok#priority:}"
          _pnum=$(( 10#$prio ))
          [ "$_pnum" -gt "$max_prio" ] && max_prio="$_pnum"
          break
        fi
      done
      uris+=("$uri")
      prios+=("$prio")
    done < "$host_file"
  fi
  if [ "${#uris[@]}" -eq 0 ]; then
    printf 'http://archive.ubuntu.com/ubuntu/\tpriority:1\nhttp://azure.archive.ubuntu.com/ubuntu/\tpriority:2\nhttp://security.ubuntu.com/ubuntu/\tpriority:3\n' \
      > "$dir/mirrors.txt" || return 2
  else
    local fb
    for fb in "http://archive.ubuntu.com/ubuntu/" "http://security.ubuntu.com/ubuntu/"; do
      case "$seen" in *$'\n'"$fb"$'\n'*) continue ;; esac
      seen="${seen}${fb}"$'\n'
      uris+=("$fb")
      prios+=("")
    done
    local next_prio="$max_prio" _p
    for (( _i=0; _i<${#uris[@]}; _i++ )); do
      if [ -n "${prios[$_i]}" ]; then _p="${prios[$_i]}"; else next_prio=$(( next_prio + 1 )); _p="$next_prio"; fi
      printf '%s\tpriority:%s\n' "${uris[$_i]}" "$_p"
    done > "$dir/mirrors.txt" || return 2
  fi
  cat > "$dir/ubuntu.sources" <<'EOF' || return 2
Types: deb
URIs: mirror+file:/work/apt/mirrors.txt
Suites: resolute resolute-updates resolute-backports resolute-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
}

gd_apt_state_arm() {
  local dir="${1:?gd_apt_state_arm needs a state dir}" budget="${2:?gd_apt_state_arm needs a budget in seconds}"
  assert_fixture_dir "$dir"
  case "$budget" in ''|*[!0-9]*) echo "GD_APT: budget '${budget}' is not an integer" >&2; return 2 ;; esac
  budget=$(( 10#$budget ))   # a leading zero would otherwise read as octal downstream
  if [ -r "$dir/budget" ]; then GD_APT_STATE="$dir"; export GD_APT_STATE; return 0; fi   # already armed on disk
  mkdir -p "$dir" "$dir/lists/partial" "$dir/archives/partial" || return 2   # apt's update/install exit 100 without partial/
  cp "$_GD_APT_LIB_SELF" "$dir/apt-bounded.sh" || return 2
  _gd_apt_write_sources "$dir" || return 2
  : > "$dir/updated" || return 2   # pre-create owned by host dir->i_uid so root's > avoids fs.protected_regular=2 EACCES
  : > "$dir/spent" || return 2
  _gd_apt_open_state "$dir" || return 2
  printf '%s\n' "$budget" > "$dir/budget" || return 2   # atomic armed sentinel: written last after dir/files are hardened
  chmod a+r,go-w "$dir/budget" || return 2
  GD_APT_STATE="$dir"; export GD_APT_STATE
  echo "GD_APT: armed budget=${budget}s of apt time, shared across every apt-bearing container" >&2
}

gd_apt_state_summary() {
  [ -n "${GD_APT_STATE:-}" ] || return 0
  printf 'GD_APT: spent=%ss of budget=%ss across %s apt attempt(s)\n' \
    "$(_gd_apt_spent "$GD_APT_STATE")" "$(cat "$GD_APT_STATE/budget")" "$(wc -l < "$GD_APT_STATE/spent" | tr -d ' ')"
}

# THE SCRUBBED-TAIL LENGTH: the one place the number lives. The container prints this many lines of the apt log; the host
# excerpt (gd_apt_out_tail) never shows more than this many lines of it. Plain assignment, so sourcing twice is harmless.
GD_APT_TAIL_LINES=20

# Make the state dir removable by the host user whatever uid container root and `_apt` left files under, WITHOUT
# leaving protected state files or warm-cached lists/archives writable or replaceable by `_apt` (uid 42):
#   - Top-level "$1", "$1/lists", and "$1/archives" are host-owned sticky 1777 dirs (host rm -rf can unlink
#     even root-owned 0644 entries inside a sticky dir it owns, while `_apt` cannot rename/remove them).
#   - All six top-level state files (`apt-bounded.sh`, `mirrors.txt`, `ubuntu.sources`, `updated`, `budget`, `spent`)
#     and regular files directly under `lists/` and `archives/` are set `a+r,go-w` directly (never `chmod -R a+rwX "$1"`
#     first, avoiding a transient 0666 TOCTOU window); as root, cached files in `lists/`/`archives/` are chowned
#     `root:root` so `_apt` cannot poison warm-skipped `Packages` or `.deb` files across serial containers.
#   - Only scratch subdirectories under `lists/` and `archives/` (`partial/`, `auxfiles/`) receive `chmod -R a+rwX`.
_gd_apt_open_state() {
  local rc=0 _pf _d _f
  chmod 1777 "$1" || rc=$?
  for _pf in apt-bounded.sh mirrors.txt ubuntu.sources updated budget spent; do
    if [ -e "$1/$_pf" ] && [ ! -L "$1/$_pf" ]; then
      chmod a+r,go-w "$1/$_pf" || rc=$?
    fi
  done
  for _d in "$1/lists" "$1/archives"; do
    [ -d "$_d" ] && [ ! -L "$_d" ] || continue
    chmod 1777 "$_d" || rc=$?
    for _f in "$_d"/* "$_d"/.[!.]* "$_d"/..?*; do
      [ -e "$_f" ] && [ ! -L "$_f" ] || continue
      if [ -d "$_f" ]; then
        # find -P never follows command-line or nested symlinks (unlike chmod -R's -H default on coreutils <= 9.4).
        find -P "$_f" ! -type l -exec chmod a+rwX -- {} + || rc=$?
      elif [ -f "$_f" ]; then
        [ "$(id -u)" -ne 0 ] || chown root:root "$_f" || rc=$?
        chmod a+r,go-w "$_f" || rc=$?
      fi
    done
  done
  return "$rc"
}

# Container: the GD_APT_TAIL_LINES-line credential-scrubbed tail (apt error text can embed proxy user:pass@host), then a cause
# line, then (decline only) the bare marker. All on stderr: docker demuxes the two streams, so a marker on
# stdout could land BEFORE the diagnostics it follows (measured, #8744). The scrub cuts a URL authority at its
# LAST `@` (a password may itself contain `@` or `/`), also masks scheme-less `user:pass@host` and
# Authorization headers; a retention row in the unit suite pins that an ordinary archive URL survives.
# Sets _GD_APT_TAIL_N to the number of lines it actually printed (the cause line carries it as tail_lines=, so the host
# excerpt takes exactly the scrubbed block and never reaches into the unscrubbed container stdout above it).
_gd_apt_scrubbed_tail() {
  local out
  _GD_APT_TAIL_N=0
  out="$(tail -n "$GD_APT_TAIL_LINES" "$1" 2>/dev/null | sed -E \
    -e 's#//[^[:space:]]*@#//***@#g' \
    -e 's#(^|[[:space:]])[A-Za-z0-9._~%-]+:[^[:space:]@/]+@#\1***:***@#g' \
    -e 's#([Aa]uthorization:[[:space:]]*[A-Za-z]+)[[:space:]]+[^[:space:]]+#\1 ***#g')"
  [ -n "$out" ] || return 0
  printf '%s\n' "$out" >&2
  _GD_APT_TAIL_N="$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
}

# HOST: the excerpt of a captured container log for a failure or skip message. gd_apt_out_tail <file> [fallback-lines]
# With a FIXTURE_APT_CAUSE line in the file it prints that line FIRST, then exactly the scrubbed block that precedes it (the
# tail_lines= count the cause carries, never more than GD_APT_TAIL_LINES): at most 1 + GD_APT_TAIL_LINES lines, and nothing
# from the unscrubbed container stdout around the block. A cause line WITHOUT a valid tail_lines= (absent, empty, non-numeric,
# or absurdly long) shows the cause line ALONE: the count is what proves the lines above it are the scrubbed block, so without
# it nothing above the cause may be trusted. Cause first because every consumer truncates from the END: the
# runner keeps grep -A3 around the first FAIL marker, 40 lines and 2000 chars per line, and the one-line consumers join the
# lines with `tr`. With no cause line (an arm with no apt, a container that died earlier) it is the plain `tail -n`.
# EVERY line it prints has the workflow-command openers defused (`::` -> `: :`, `##[` -> `#-#[`): the captured text is container
# output and a consumer's failure/skip message lands in a CI log, where a line starting `::error::` would be parsed as a command.
gd_apt_out_tail() {
  _gd_apt_out_tail_raw "$@" | sed -e 's/::/: :/g' -e 's/##\[/#-#[/g'
  return 0
}

_gd_apt_out_tail_raw() {
  local f="${1:?gd_apt_out_tail needs a captured log}" n="${2:-5}" hit ln cause k=0 start
  hit="$(grep -an '^FIXTURE_APT_CAUSE:' "$f" 2>/dev/null | tail -n 1)"
  if [ -z "$hit" ]; then tail -n "$n" "$f" 2>/dev/null; return 0; fi
  ln="${hit%%:*}"; cause="${hit#*:}"
  case "$cause" in *" tail_lines="[0-9]*) k="${cause##* tail_lines=}"; k="${k%%[!0-9]*}" ;; esac
  # More than 3 digits is a forged count (the real one is at most GD_APT_TAIL_LINES): clamp BEFORE the arithmetic, because $(( 10#N ))
  # wraps a 20-digit N to a small number (18446744073709551617 reads as 1) and would then be honoured as an honest count.
  [ "${#k}" -gt 3 ] && k="$GD_APT_TAIL_LINES"
  k=$(( 10#$k )); [ "$k" -gt "$GD_APT_TAIL_LINES" ] && k="$GD_APT_TAIL_LINES"
  printf '%s\n' "$cause"
  [ "$k" -gt 0 ] || return 0
  start=$(( ln - k )); [ "$start" -lt 1 ] && start=1
  sed -n "${start},$(( ln - 1 ))p" "$f" 2>/dev/null
}

# HOST: the SHORT cause field for a skip message, so it survives the runner's `cut -b1-400` of every `SKIP (loud): ` line (the
# excerpt above is far longer). gd_apt_skip_field <captured-log> prints one token run, `apt=<cause> stage=<s> attempt=<n>`, or
# `apt=none` when the log carries no (parseable) FIXTURE_APT_CAUSE line. Callers put it FIRST in the message, before any prose.
# Reduced to [A-Za-z0-9=_. -] and capped at 80 bytes: it is container output going into a CI log.
gd_apt_skip_field() {
  local f="${1:?gd_apt_skip_field needs a captured log}" c
  c="$(grep -a '^FIXTURE_APT_CAUSE: ' "$f" 2>/dev/null | tail -n 1)"
  c="$(printf '%s\n' "$c" | sed -nE 's/^FIXTURE_APT_CAUSE: ([A-Za-z0-9_-]+) stage=([A-Za-z0-9_-]+) attempt=([0-9]+)( .*)?$/apt=\1 stage=\2 attempt=\3/p' | head -c 80)"
  printf '%s' "${c:-apt=none}"
}

# The public entry: runs the bounded cycle and then makes the state dir removable by the host user whatever the
# outcome. rc passes through untouched. `|| rc=$?` keeps it correct under `set -e`.
gd_apt_install_bounded() {
  local rc=0 dir="${GD_APT_STATE_DIR:-/work/apt}"
  _gd_apt_install_bounded_cycle "$@" || rc=$?
  [ -d "$dir" ] && { _gd_apt_open_state "$dir" 2>/dev/null || true; }
  return "$rc"
}

_gd_apt_install_bounded_cycle() {
  local dir="${GD_APT_STATE_DIR:-/work/apt}" budget
  budget="$(cat "$dir/budget" 2>/dev/null || true)"
  case "$budget" in
    ''|*[!0-9]*) echo "GD_APT: no armed apt budget at ${dir} — the site forgot the state mount" >&2; return 98 ;;
  esac
  [ -r "$dir/spent" ] || { echo "GD_APT: ${dir}/spent is missing — the state dir is half-armed" >&2; return 98; }
  budget=$(( 10#$budget ))
  local log="${GD_APT_LOG:-/tmp/apt-fixture.log}"
  assert_fixture_dir "$dir"; assert_fixture_dir "$log"
  # Read container OS/arch as plain data (never sourced) so ubuntu.sources activates ONLY for Ubuntu resolute x86
  # with APT_CONFIG unset (preserving bastion HTTPS APT_CONFIG, Debian bookworm containers, and local arm64).
  local _os_file="${GD_APT_OS_RELEASE:-/etc/os-release}" _os_id="unknown" _os_code="unknown" _os_line="" _arch
  if [ -f "$_os_file" ] && [ -r "$_os_file" ]; then
    while IFS= read -r _os_line || [ -n "$_os_line" ]; do
      case "$_os_line" in
        ID=*) _os_id="${_os_line#ID=}"; _os_id="${_os_id#\"}"; _os_id="${_os_id%\"}"; _os_id="${_os_id#\'}"; _os_id="${_os_id%\'}" ;;
        VERSION_CODENAME=*) _os_code="${_os_line#VERSION_CODENAME=}"; _os_code="${_os_code#\"}"; _os_code="${_os_code%\"}"; _os_code="${_os_code#\'}"; _os_code="${_os_code%\'}" ;;
      esac
    done < "$_os_file"
  fi
  _arch="${GD_APT_ARCH:-$(uname -m)}"
  local use_src=0
  if [ -z "${APT_CONFIG:-}" ] && [ "$_os_id" = "ubuntu" ] && [ "$_os_code" = "resolute" ]; then
    case "$_arch" in
      x86_64|i686|i386) use_src=1 ;;
    esac
  fi
  if [ "$use_src" -eq 1 ]; then
    [ -f "$dir/ubuntu.sources" ] && [ -r "$dir/ubuntu.sources" ] \
      || { echo "GD_APT: ${dir}/ubuntu.sources is missing — the state dir is half-armed" >&2; return 98; }
    [ -f "$dir/mirrors.txt" ] && [ -r "$dir/mirrors.txt" ] \
      || { echo "GD_APT: ${dir}/mirrors.txt is missing — the state dir is half-armed" >&2; return 98; }
  fi
  local cfg_key="${APT_CONFIG:-__default__}:${_os_id}:${_os_code}:${_arch}" _mk="" warm=0
  local -a backoffs; IFS=$' \t' read -r -a backoffs <<< "${GD_APT_BACKOFFS:-10 30}"
  # PER-ATTEMPT CAP: an integer >= 1 (`timeout 0` means NO timeout, which would silently defeat the bound).
  local cap="${GD_APT_ATTEMPT_CAP:-90}"
  case "$cap" in ''|*[!0-9]*|0|0*) cap=90 ;; esac
  local spent_before try=1 left allot started rc stage=none cause="" sl dt=0
  spent_before="$(_gd_apt_spent "$dir")"
  : > "$log"
  while :; do
    left=$(( budget - $(_gd_apt_spent "$dir") ))
    if [ "$left" -le 0 ]; then cause=timeout; rc=124; stage=none; break; fi
    allot="$left"; [ "$cap" -lt "$allot" ] && allot="$cap"
    warm=0
    if [ "$try" -eq 1 ] && [ -f "$dir/updated" ] && [ ! -L "$dir/updated" ] && [ -r "$dir/updated" ]; then
      _mk=""
      IFS= read -r _mk < "$dir/updated" || true
      [ "$_mk" = "$cfg_key" ] && warm=1
    fi
    started=$(date +%s); rc=0
    # ONE timeout per attempt around the whole pair: no per-call cap to clamp and no AND-OR errexit hazard.
    # shellcheck disable=SC2016  # the script is deliberately single-quoted: it expands inside bash -c
    # The shared options come from the SAME $dir (GD_APT_STATE_DIR) as the budget, not a second literal.
    timeout -k 5 "$allot" bash -c '
      d="$1"; t="$2"; use_src="$3"; warm="$4"; shift 4
      declare -a opts=()
      if [ "$use_src" -eq 1 ]; then
        opts+=(-o "Dir::Etc::sourcelist=$d/ubuntu.sources" -o "Dir::Etc::sourceparts=-")
      fi
      opts+=(-o "Dir::State::lists=$d/lists" -o "Dir::Cache::archives=$d/archives" -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1)
      # A cap kill landing mid-configure leaves dpkg half-configured, and every later apt-get exits
      # 100 on "dpkg was interrupted" — without a repair the retry loop just re-pays the poison.
      # Run it BEFORE the retry, inside this attempt timeout, so a wedged repair burns its own
      # allotment and stays charged to spent by the outer dt measurement.
      [ "$t" -le 1 ] || { echo GD_APT_STAGE=repair; dpkg --configure -a || true; }
      if [ "$warm" -ne 1 ]; then
        echo GD_APT_STAGE=update
        apt-get update -qq "${opts[@]}" || exit $?
      fi
      echo GD_APT_STAGE=install
      apt-get install -y -qq "${opts[@]}" "$@"
    ' _ "$dir" "$try" "$use_src" "$warm" "$@" >> "$log" 2>&1 || rc=$?
    dt=$(( $(date +%s) - started )); [ "$dt" -lt 0 ] && dt=0   # a backward clock step must not refund budget
    printf '%s\n' "$dt" >> "$dir/spent"   # charge the attempt whatever its outcome
    if [ "$rc" -eq 0 ]; then
      if [ ! -L "$dir/updated" ] && [ ! -d "$dir/updated" ]; then
        printf '%s\n' "$cfg_key" > "$dir/updated" 2>/dev/null || true
      fi
      return 0
    fi
    # Truncate (never rm -f) on any non-zero rc so try >= 2 refreshes lists while keeping the host-owned inode.
    if [ ! -L "$dir/updated" ] && [ ! -d "$dir/updated" ]; then
      : > "$dir/updated" 2>/dev/null || true
    fi
    stage="$(grep -ao 'GD_APT_STAGE=[a-z]*' "$log" | tail -n 1 | cut -d= -f2 || true)"
    [ -n "$stage" ] || { [ "$warm" -eq 1 ] && stage=install || stage=update; }
    sl=0
    # 124 = timeout fired and the child exited on TERM; 137 = it needed the -k KILL. An OOM kill is
    # ALSO 137, so rc alone cannot tell them apart: the elapsed >= allotted test is required.
    if { [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; } && [ "$dt" -ge "$allot" ]; then
      cause=timeout                                  # a stall: retry on a fresh connection if budget and attempts remain
      [ "$allot" -ge "$left" ] && break              # it spent the rest of the shared budget
    elif [ "$rc" -ne 100 ]; then cause=apt-rc; break
    else
      cause=apt-error                                # apt's own failure rc: retry with backoff
      sl="${backoffs[$(( try - 1 ))]:-0}"
    fi
    [ "$try" -ge 3 ] && break
    left=$(( budget - $(_gd_apt_spent "$dir") ))
    [ "$sl" -ge "$left" ] && break                   # the backoff would consume the rest: no attempt could follow it
    if [ "$sl" -gt 0 ]; then sleep "$sl"; printf '%s\n' "$sl" >> "$dir/spent"; fi   # a backoff is apt-cycle time
    try=$(( try + 1 ))
  done
  _gd_apt_scrubbed_tail "$log"
  echo "FIXTURE_APT_CAUSE: ${cause} stage=${stage} attempt=${try} attempt_secs=${dt} spent_before=${spent_before}s budget=${budget}s rc=${rc} tail_lines=${_GD_APT_TAIL_N}" >&2
  case "$cause" in
    timeout|apt-error) echo FIXTURE_APT_FAILED >&2; return 100 ;;
  esac
  return "$rc"
}
