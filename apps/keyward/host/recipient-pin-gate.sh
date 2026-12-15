#!/usr/bin/env bash
# D-6 (CTO ruling, B-2): the merge gate on operator act O1. Fails unless recipient.txt is
# non-empty and keyward-host.sha256 is build.sh's release stdout minus `out` (three lines:
# amd64, arm64, recipient_sha256; 64 lowercase hex each, none all-zero). Red until O1 by design.
# Reads recipient.txt's size only, never its content. Run by build.test.sh (required `test`
# check, bun shard), which also runs it against synthesized fixture dirs.
#   recipient-pin-gate.sh [module-dir]   (default: this directory)
set -uo pipefail
dir=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
bad=()
[[ -s "$dir/recipient.txt" ]] || bad+=("O1 pending: recipient.txt empty")
pin="$dir/keyward-host.sha256"
zero=$(printf '0%.0s' {1..64})
if [[ ! -f "$pin" ]]; then
  bad+=("O1 pending: keyward-host.sha256 absent (commit the pin keyward-host.yml's filled-slot step prints)")
else
  mapfile -t l <"$pin"
  if ((${#l[@]} != 3)) || [[ -n "$(tail -c1 "$pin")" ]]; then
    bad+=("keyward-host.sha256: want exactly three newline-terminated lines, got ${#l[@]}")
  elif ! [[ "${l[0]}" =~ ^([0-9a-f]{64})\ \ keyward-host-linux-amd64$ ]]; then
    bad+=("keyward-host.sha256 line 1 is not '<sha256>  keyward-host-linux-amd64'")
  elif ! [[ "${l[1]}" =~ ^([0-9a-f]{64})\ \ keyward-host-linux-arm64$ ]]; then
    bad+=("keyward-host.sha256 line 2 is not '<sha256>  keyward-host-linux-arm64'")
  elif ! [[ "${l[2]}" =~ ^recipient_sha256\ ([0-9a-f]{64})$ ]]; then
    bad+=("keyward-host.sha256 line 3 is not 'recipient_sha256 <sha256>'")
  elif [[ "${l[0]:0:64}" == "$zero" || "${l[1]:0:64}" == "$zero" || "${l[2]#recipient_sha256 }" == "$zero" ]]; then
    bad+=("keyward-host.sha256 carries an all-zero hash")
  fi
fi
if ((${#bad[@]})); then
  printf 'FAIL %s\n' "${bad[@]}"
  exit 1
fi
echo "ok   O1 done: recipient.txt non-empty, keyward-host.sha256 well-formed"
