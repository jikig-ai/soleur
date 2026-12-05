#!/usr/bin/env bash
# Bounded retry around `apt-get update` + `apt-get install` for the bubblewrap/socat steps (#13512).
#
# Usage: bash .github/scripts/apt-install-retry.sh <package>...
#
# Why: the bare pair had no bound and no retry. On 2026-12-04 the runner's Azure Ubuntu mirror
# removed a green PR from the merge queue twice: run 47235704276 (update exited 0 having fetched
# only packages.microsoft.com, then install exited 100 "Unable to locate package") and run
# 47252875842 (update hung 34 min until the job was cancelled).
#
# - Each apt or dpkg call runs as `sudo -n timeout -k GRACE CAP ...`, never `timeout ... sudo`: KILL
#   cannot cross the sudo privilege boundary, so timeout must be root-side to reap a stuck apt.
# - Any non-zero exit of either call fails the attempt and the next attempt re-runs UPDATE too. That
#   is the only lever a retry has when update exited 0 without the Ubuntu archive.
# - Before a retry, a bounded `dpkg --configure -a` repairs a dpkg interrupted by a kill (a no-op on
#   a clean system); without it every later apt call exits 100 "dpkg was interrupted".
# - The 90 s per-call cap is the bound. The Acquire options only make a DEAD host fail over fast:
#   they repeat the runner image's own zz-retries values (Retries 1, Timeout 15 s) so that behaviour
#   does not depend on that file, and the image's mirrorlist then moves on (azure, archive.ubuntu.com,
#   security.ubuntu.com). They do not bound a host that answers and then stalls: in run 47252875842
#   apt left azure after about 17 s, then hung on archive.ubuntu.com with no timeout firing.
#   No mirror switching is done here: the mirrorlist already falls back.
# - On exhaustion the marker and ::error come FIRST, then a sources inventory that tells a missing
#   Ubuntu archive source apart from a stalled mirror. Two or more runs printing
#   "no Ubuntu archive source configured" is the trigger to switch this helper to fail-fast.
# - apt's output is never redirected: the ::error points the reader at it.
#
# Worst case: 3 x 2 x (90 + 10) + (10 + 20) + 2 x (20 + 10) = 690 s; a timed caller's step ceiling
# must be >= 1.2 x 690 s = 14 min (pinned by .github/scripts/test/test-apt-install-retry.sh, which
# reads the constants below, so keep each on its own line with no trailing comment).
set -uo pipefail
readonly APT_CALL_CAP=90
readonly APT_KILL_GRACE=10
readonly APT_REPAIR_CAP=20
readonly -a APT_BACKOFF=(10 20)
# Cancel: without this a SIGINT that reaches only bash lets the loop start the next attempt once the
# current child returns. TERM keeps its default disposition and ends the helper at once. Unlike
# tf-init-retry.sh, the CI callers run this as a child (sysctl and bwrap follow it, so they cannot
# `exec` it): the runner's INT lands on the step shell, and its TERM plus process-tree kill end a
# cancel there. The trap serves direct and `exec` invocations, which is what the suite's R14 drives.
trap 'exit 130' INT

APT_OPTS=(-o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15)
attempts=$(( ${#APT_BACKOFF[@]} + 1 ))

apt_call() { sudo -n timeout -k "$APT_KILL_GRACE" "$APT_CALL_CAP" apt-get "${APT_OPTS[@]}" "$@"; }

is_archive() { [[ "$1" == *archive.ubuntu.com* || "$1" == *ports.ubuntu.com* || "$1" == mirror+file:* ]]; }

# apt names a list file after the source URI, not the mirror it reached: a mirror+file: source
# writes _etc_apt_apt-mirrors.txt_dists_..., a plain archive URI writes <host>_ubuntu_dists_...
is_archive_index() {
  case "${1##*/}" in
    _etc_apt_apt-mirrors.txt_*_Packages*|*archive.ubuntu.com_*_Packages*|*ports.ubuntu.com_*_Packages*) return 0 ;;
    *) return 1 ;;
  esac
}

# show_uri <uri>: print one source, credentials (user:pass@) stripped up to the LAST @ before the path.
show_uri() {
  local uri=$1
  [[ "$uri" =~ ^([A-Za-z0-9+.-]+://)[^/]*@(.*)$ ]] && uri="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
  echo "APT_SOURCES $uri"
  is_archive "$uri" && archive=1
  return 0
}

# One deb822 stanza: counted only when enabled and its Types include deb (not deb-src alone).
flush_stanza() {
  local u on=1
  local -a us
  case "${st_enabled,,}" in no|false|off|0|without|disable) on=0 ;; esac
  if (( on )) && [[ " ${st_types//[[:space:]]/ } " == *" deb "* ]]; then
    read -ra us <<< "$st_uris"
    for u in "${us[@]}"; do show_uri "$u"; done
  fi
  st_types=""; st_uris=""; st_enabled=""; st_field=""
}

# The configured sources and the archive indexes apt downloaded. Roots under APT_ROOT (empty in CI).
# An absent directory or file yields no per-file lines; the two summary lines always print.
inventory() {
  local root="${APT_ROOT:-}" f line key val archive=0 idx=0
  local st_types st_uris st_enabled st_field
  local -a words
  shopt -s nullglob
  for f in "$root"/etc/apt/sources.list.d/*.sources; do
    [[ -r "$f" ]] || continue
    st_types=""; st_uris=""; st_enabled=""; st_field=""
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      if [[ "$line" =~ ^[[:space:]]*$ ]]; then flush_stanza; continue; fi
      if [[ "$line" =~ ^[[:space:]] ]]; then
        # A continuation line extends the field above it.
        case "$st_field" in uris) st_uris+=" $line" ;; types) st_types+=" $line" ;; esac
        continue
      fi
      key="${line%%:*}"; key="${key,,}"; val="${line#*:}"
      st_field="$key"
      case "$key" in
        uris) st_uris+=" $val" ;;
        types) st_types+=" $val" ;;
        enabled) st_enabled="${val//[[:space:]]/}" ;;
      esac
    done < "$f"
    flush_stanza
  done
  for f in "$root"/etc/apt/sources.list "$root"/etc/apt/sources.list.d/*.list; do
    [[ -r "$f" ]] || continue
    while IFS= read -r line || [[ -n "$line" ]]; do
      read -ra words <<< "${line%$'\r'}"
      [[ "${words[0]-}" == deb ]] || continue
      words=("${words[@]:1}")
      if [[ "${words[0]-}" == \[* ]]; then
        while (( ${#words[@]} > 0 )) && [[ "${words[0]}" != *"]" ]]; do words=("${words[@]:1}"); done
        words=("${words[@]:1}")
      fi
      [[ -n "${words[0]-}" ]] && show_uri "${words[0]}"
    done < "$f"
  done
  (( archive )) || echo "APT_SOURCES no Ubuntu archive source configured"
  for f in "$root"/var/lib/apt/lists/*_Packages*; do
    [[ -r "$f" ]] && is_archive_index "$f" && idx=$(( idx + 1 ))
  done
  echo "APT_LISTS archive_indexes=$idx"
  shopt -u nullglob
}

for (( n = 1; ; n++ )); do
  if (( n > 1 )); then
    sudo -n timeout -k "$APT_KILL_GRACE" "$APT_REPAIR_CAP" dpkg --configure -a || true
  fi
  stage=update
  rc=0
  apt_call update || rc=$?
  if (( rc == 0 )); then
    stage=install
    apt_call install -y --no-install-recommends "$@" || rc=$?
  fi
  (( rc == 0 )) && exit 0
  (( n == attempts )) && break
  echo "::warning::apt ${stage} attempt ${n}/${attempts} exited ${rc}; retrying in ${APT_BACKOFF[n-1]}s"
  sleep "${APT_BACKOFF[n-1]}"
done

# 137 is also an OOM kill, so it is not claimed as a stall (apt-bounded.sh draws the same line).
case "$rc" in
  124) cause="stalled, cut by the ${APT_CALL_CAP}s cap" ;;
  137) cause="killed: the ${APT_CALL_CAP}s cap or out of memory" ;;
  100) cause="apt error (see the apt output above)" ;;
  *) cause="unexpected exit" ;;
esac
# Blame the mirror only where the evidence points at it: a cut call, or update itself failing.
if [[ "$rc" == 124 || "$rc" == 137 || ( "$stage" == update && "$rc" == 100 ) ]]; then
  echo "::error title=apt mirror unavailable::apt ${stage} failed on all ${attempts} attempts (last exit ${rc}: ${cause}). The runner's Ubuntu package mirror is unreachable or stalled; this is not a test failure (#13512)."
else
  echo "::error title=apt install failed::apt ${stage} failed on all ${attempts} attempts (last exit ${rc}: ${cause}). If the APT_SOURCES and APT_LISTS lines below show no Ubuntu archive, the runner's mirror is the cause; this is not a test failure (#13512)."
fi
echo "APT_MIRROR_UNAVAILABLE stage=${stage} rc=${rc} attempts=${attempts}"
inventory
exit "$rc"
