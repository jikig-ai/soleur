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
# - The Acquire options repeat the runner image's own zz-retries values (Retries 1, Timeout 15 s)
#   so the behaviour does not depend on that file. With them apt gives up on a stalled mirror in
#   about 31 s and moves to the next mirror of the image's mirrorlist (azure, then archive.ubuntu.com),
#   inside the 90 s cap. No mirror switching is done here: the mirrorlist already falls back.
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
# current child returns. TERM keeps its default disposition and ends the helper at once.
trap 'exit 130' INT

APT_OPTS=(-o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15)
attempts=$(( ${#APT_BACKOFF[@]} + 1 ))

apt_call() { sudo -n timeout -k "$APT_KILL_GRACE" "$APT_CALL_CAP" apt-get "${APT_OPTS[@]}" "$@"; }

is_archive() { [[ "$1" == *archive.ubuntu.com* || "$1" == mirror+file:* ]]; }

# The configured sources and the archive indexes apt downloaded. Roots under APT_ROOT (empty in CI).
# Never exits: an absent directory yields no lines.
inventory() {
  local root="${APT_ROOT:-}" f line uri archive=0 idx=0
  local -a words uris
  shopt -s nullglob
  for f in "$root"/etc/apt/sources.list.d/*.sources; do
    [[ -r "$f" ]] || continue
    while IFS= read -r line; do
      [[ "$line" == URIs:* ]] || continue
      read -ra uris <<< "${line#URIs:}"
      for uri in "${uris[@]}"; do
        echo "APT_SOURCES $uri"
        is_archive "$uri" && archive=1
      done
    done < "$f"
  done
  for f in "$root"/etc/apt/sources.list "$root"/etc/apt/sources.list.d/*.list; do
    [[ -r "$f" ]] || continue
    while IFS= read -r line; do
      read -ra words <<< "$line"
      [[ "${words[0]-}" == deb || "${words[0]-}" == deb-src ]] || continue
      words=("${words[@]:1}")
      if [[ "${words[0]-}" == \[* ]]; then
        while (( ${#words[@]} > 0 )) && [[ "${words[0]}" != *"]" ]]; do words=("${words[@]:1}"); done
        words=("${words[@]:1}")
      fi
      uri="${words[0]-}"
      [[ -n "$uri" ]] || continue
      echo "APT_SOURCES $uri"
      is_archive "$uri" && archive=1
    done < "$f"
  done
  (( archive )) || echo "APT_SOURCES no Ubuntu archive source configured"
  for f in "$root"/var/lib/apt/lists/*archive*Packages*; do
    [[ -r "$f" ]] && idx=$(( idx + 1 ))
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

case "$rc" in
  124|137) cause="stalled, cut by the ${APT_CALL_CAP}s cap" ;;
  100) cause="apt error (see the apt output above)" ;;
  *) cause="unexpected exit" ;;
esac
echo "::error title=apt mirror unavailable::apt ${stage} failed on all ${attempts} attempts (last exit ${rc}: ${cause}). The runner's Ubuntu package mirror is unreachable or stalled; this is not a test failure (#13512)."
echo "APT_MIRROR_UNAVAILABLE stage=${stage} rc=${rc} attempts=${attempts}"
inventory
exit "$rc"
