#!/usr/bin/env bash
# TEST ONLY. Run a command that sees the test sandbox wrapper in /etc, without touching the machine's /etc:
#
#   apps/web-platform/scripts/run-with-test-bwrap-wrapper.sh npx vitest run test/sandbox-wrapped-command-runtime.test.ts
#
# The files live in a private mount namespace (a read-only overlay on /etc) and are gone when the command ends. The command runs under
# the caller's own uid. A Claude Code outside this command is not affected.
set -euo pipefail
[[ $# -gt 0 ]] || { echo "usage: run-with-test-bwrap-wrapper.sh <command> [args...]" >&2; exit 2; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# lint-trap-ownership: ok removed by the trap on the next line; TMPDIR can be /dev/shm, and the installer refuses /dev
layer="$(mktemp -d -p /tmp)"
trap 'rm -rf -- "$layer"' EXIT
# As the top layer it also gives /etc its mode, and mktemp made it 0700.
chmod 0755 "$layer"
bash "$here/install-test-bwrap-wrapper.sh" --into "$layer" >&2

rc=0
unshare --user --map-root-user --mount bash -c '
  set -eu
  layer="$1"; uid="$2"; gid="$3"; shift 3
  mount -t overlay overlay -o "ro,lowerdir=$layer:/etc" /etc
  exec unshare --user --map-user="$uid" --map-group="$gid" -- "$@"
' _ "$layer" "$(id -u)" "$(id -g)" "$@" || rc=$?
exit "$rc"
