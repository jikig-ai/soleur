#!/usr/bin/env bash
# jump-dial-probe.sh -- the jump holder's dial probe (J-a, #12867, ADR-327; F6, Guard 6).
#
# Run by .github/workflows/jump-dial-probe.yml after the cf-tunnel-ssh-bridge (bash mode, with the
# git-data PIN only: no git-data key is ever fetched, so no identity is offered to git-data). Reads ONE
# input, the generated ssh_config the bridge exports:
#
#   BRIDGE_SSH_CONFIG   .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh's output
#   GITHUB_STEP_SUMMARY optional; the result lines are appended to it as well as printed
#
# WHAT IT CHECKS. The host list is the `Host` lines of the generated config, in order: the first is
# `Host jump <holder> <holder-ip>` (the holder is its second word), every later one except `Host *` is a
# target (holder web-1: web-2, git-data). For each host:
#   * jump:    the shared no-auth host-key check, jump_dial_check (scripts/lib/jump-dial.sh, the bridge
#              up-check's own function): the jump answers with the HOLDER'S PINNED key and refuses a login
#              that is offered no key. No banner read (banner=n/a).
#   * targets: a banner read through the jump (`ssh -F <cfg> -W <target-ip>:22 jump`, the first stdout line
#              must start SSH-2.0-), then jump_dial_check <target>: the target answers with ITS pin and
#              refuses a keyless login. The jump hop's own ssh child does not inherit command-line -o, so it
#              authenticates with the CI key as usual; no key is offered to the target.
#   When the jump does not pass, no target is dialled: each prints banner=skipped hostkey=skipped kex=skipped.
#
# OUTPUT (stdout and the step summary; nothing remote-controlled is ever printed -- a banner is reduced to
# ok|absent, and the dial's stderr stays in the 0600 file teardown.sh shreds):
#   SOLEUR_JUMP_DIAL v=1 holder=<h> target=jump banner=n/a hostkey=<ok|mismatch|unreachable|kex_closed> kex=<alg|unknown>
#   SOLEUR_JUMP_DIAL v=1 holder=<h> target=<t> banner=<ok|absent|skipped> hostkey=<ok|mismatch|jump_refused|unreachable|skipped> kex=<alg|unknown|skipped>
#   SOLEUR_JUMP_DIAL v=1 holder=<h> verdict=<PASS|FAIL> targets=<n> ok=<n>
# `targets` counts the jump plus every target; `ok` counts the hosts that passed. PASS needs the jump ok and
# at least one target, every one with banner=ok and hostkey=ok. FAIL exits 1; targets=0 (no host list) is
# FAIL. A config that cannot be read prints holder=unknown.
#
# Read-only: it authenticates to the jump holder only (the banner read), writes nothing remote, holds no
# lock. It never fetches a key, never re-pins and never calls a Cloudflare API (T4: the jump hop's pinned
# key IS the live-ingress check) or the J-log reader (T7).
#
# Test: apps/web-platform/infra/scripts/jump-dial-probe.test.sh (Guard 6 rows, ssh stub).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=scripts/lib/jump-dial.sh
source "$REPO_ROOT/scripts/lib/jump-dial.sh"

PREFIX="SOLEUR_JUMP_DIAL v=1"
CFG="${BRIDGE_SSH_CONFIG:-}"
LINES=()

emit() {
  LINES+=("$1")
  printf '%s\n' "$1"
}

finish() { # <holder> <verdict> <targets> <ok>
  emit "${PREFIX} holder=$1 verdict=$2 targets=$3 ok=$4"
  local s="${GITHUB_STEP_SUMMARY:-}"
  if [[ -n "$s" && "$s" =~ ^/[A-Za-z0-9/_.-]+$ ]]; then
    { printf '### jump dial probe\n\n```\n'; printf '%s\n' "${LINES[@]}"; printf '```\n'; } >> "$s" 2>/dev/null || true
  fi
  [[ "$2" == PASS ]]
  exit $?
}

# The host list, read once from the generated config: "<first-pattern> <second-pattern>" per Host line.
hosts=()
holder=unknown
if [[ "$CFG" =~ ^/[A-Za-z0-9/_.-]+$ && -f "$CFG" && -r "$CFG" ]]; then
  while read -r kw a b _rest; do
    [[ "$kw" == Host ]] || continue
    [[ "$a" == "*" ]] && continue
    hosts+=("$a")
    if [[ "$a" == jump && "${#hosts[@]}" -eq 1 && "$b" =~ ^(bastion|web-[0-9]+)$ ]]; then holder="$b"; fi
  done < "$CFG"
fi
if [[ "${#hosts[@]}" -eq 0 || "${hosts[0]}" != jump ]]; then
  # No `Host jump` first: an unreadable or foreign config is no host list at all.
  finish "$holder" FAIL 0 0
fi

n=0 ok=0
# The jump.
n=$((n + 1))
if jump_dial_check jump; then jhk=ok; else
  case "${JUMP_DIAL_VERDICT:-}" in
    hostkey_mismatch) jhk=mismatch ;;
    kex_closed) jhk=kex_closed ;;
    *) jhk=unreachable ;;
  esac
fi
jkex="${JUMP_DIAL_KEX:-unknown}"
emit "${PREFIX} holder=${holder} target=jump banner=n/a hostkey=${jhk} kex=${jkex}"
[[ "$jhk" == ok ]] && ok=$((ok + 1))

# Every target, never stopping at the first failure.
for t in "${hosts[@]:1}"; do
  n=$((n + 1))
  if [[ "$jhk" != ok ]]; then
    emit "${PREFIX} holder=${holder} target=${t} banner=skipped hostkey=skipped kex=skipped"
    continue
  fi
  ip="$(ssh -G -F "$CFG" "$t" 2>/dev/null | awk '$1 == "hostname" { print $2; exit }')" || ip=""
  banner=absent
  if [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    first="$(timeout 45 ssh -F "$CFG" -W "${ip}:22" jump </dev/null 2>/dev/null | head -n 1 | tr -d '\r')" || first=""
    [[ "$first" == SSH-2.0-* ]] && banner=ok
  fi
  if jump_dial_check "$t"; then thk=ok; else
    case "${JUMP_DIAL_VERDICT:-}" in
      hostkey_mismatch) thk=mismatch ;;
      jump_refused) thk=jump_refused ;;
      *) thk=unreachable ;;
    esac
  fi
  tkex="${JUMP_DIAL_KEX:-unknown}"
  emit "${PREFIX} holder=${holder} target=${t} banner=${banner} hostkey=${thk} kex=${tkex}"
  [[ "$banner" == ok && "$thk" == ok ]] && ok=$((ok + 1))
done

if [[ "$jhk" == ok && "$n" -ge 2 && "$ok" -eq "$n" ]]; then
  finish "$holder" PASS "$n" "$ok"
fi
finish "$holder" FAIL "$n" "$ok"
