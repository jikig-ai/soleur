#!/usr/bin/env bash
# Execute a command while holding an exclusive flock on a caller-supplied lock file.
# The lock fd remains open across exec so the child can prove re-entry by inode.
set -u

if [ "$#" -lt 3 ]; then
  echo "usage: with-flock.sh <lock-file> <wait-seconds|blocking> <command> [args...]" >&2
  exit 64
fi

lock_file=$1
wait_mode=$2
shift 2

exec 3<>"$lock_file" || exit 65
if [ "$wait_mode" = "blocking" ]; then
  echo "blocking flock waits are not bounded; pass an integer wait budget" >&2
  exit 64
fi
case "$wait_mode" in
  ''|*[!0-9]*) exit 64 ;;
esac
outer=$((wait_mode + 2))
timeout -k 1s "${outer}s" flock -w "$wait_mode" -E 66 -x 3 || exit $?
exec "$@"
