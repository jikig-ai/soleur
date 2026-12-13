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
# ok|absent, the raw dial stderr stays in the 0600 file teardown.sh shreds, and failed lines where hostkey is
# neither ok nor skipped append sanitized <=160-char JUMP_DIAL_STDERR as `cause=<text>` when non-blank):
#   SOLEUR_JUMP_DIAL v=1 holder=<h> target=jump banner=n/a hostkey=<ok|mismatch|unreachable|kex_closed> kex=<alg|unknown>[ cause=<sanitized>]
#   SOLEUR_JUMP_DIAL v=1 holder=<h> target=<t> banner=<ok|absent|skipped> hostkey=<ok|mismatch|jump_refused|unreachable|skipped> kex=<alg|unknown|skipped>[ cause=<sanitized>]
#   SOLEUR_JUMP_DIAL v=1 holder=<h> verdict=<PASS|FAIL> targets=<n> ok=<n>
# `targets` counts the jump plus every target; `ok` counts the hosts that passed. PASS needs the jump ok and
# at least one target, every one with banner=ok and hostkey=ok. FAIL exits 1; targets=0 (no host list) is
# FAIL. A config that cannot be read prints holder=unknown.
#
# Read-only: in the holder arm it authenticates to the jump holder only (the banner read), writes nothing remote,
# holds no lock. It never fetches a key, never re-pins and never calls a Cloudflare API (T4: the jump hop's pinned
# key IS the live-ingress check) or the J-log reader (T7).
#
# THE via-web-2 REHEARSAL ARM (J-b1, #12867, plan U2), selected by JUMP_PROBE_ARM=via-web-2 (the workflow's `arm`
# input; unset or `holder` is the arm above, byte-unchanged; any other value exits 2 printing nothing). It reads
# "$BRIDGE_SSH_CONFIG.rehearsal", which write-ssh-config.sh wrote in its rehearsal mode (via web-2): `jump` is the bastion at
# its private address through the `via-web-2` hop, which is reached through the `via-entry` hop (the tunnel's web-1
# landing). It logs in to web-1 and web-2 as root with the CI key (it uses each only to forward the next hop) and to the bastion as soleur-jump, so it proves the
# bastion's pin, its login and PermitOpen while the committed holder is still web-1. It refuses, dialling nothing,
# unless scripts/lib/jump-holder.sh reads the committed holder as web-1 (after J-b2 the arm is inert). Stages, in
# order, stopping at the first failure: via-entry, via-web-2, jump (each a jump_dial_check), then web-1, web-2,
# git-data (a banner read through jump, then a jump_dial_check). On a failure the earlier stages are checked once
# more, and the reason moves to the first one that now fails (a two-hop dial can race). Lines:
#   SOLEUR_JUMP_REHEARSAL v=1 via=web-2 stage=<via-entry|via-web-2|jump> hostkey=<ok|mismatch|refused|unreachable|kex_closed>
#   SOLEUR_JUMP_REHEARSAL v=1 via=web-2 stage=<target> banner=<ok|absent> hostkey=<ok|mismatch|refused|unreachable>
#   SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=<PASS|FAIL> reason=<word> hops=<3|0> targets=<3|0> ok=<n>
# `ok` counts the targets that passed; hops=0 targets=0 when nothing was dialled. Reason words, a closed set:
#   ok, holder_not_web_1 (or unreadable; nothing dialled), config_refused (the file is not the expected shape),
#   hop_hostkey_mismatch, hop_failed, bastion_hostkey_mismatch, bastion_refused (refused, auth or PermitOpen at the
#   bastion, or no answer through web-2), target_hostkey_mismatch, target_unreachable.
# bastion-host.md's probe subsection maps each word to its next act. No SOLEUR_JUMP_DIAL line is printed by this arm
# (Ruling C), so a rehearsal PASS can never be read as the post-flip UF-d PASS.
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
ARM="${JUMP_PROBE_ARM:-holder}"
case "$ARM" in
  holder|via-web-2) : ;;
  *) printf 'jump-dial-probe: refused (arm_unknown): JUMP_PROBE_ARM must be holder or via-web-2\n' >&2; exit 2 ;;
esac

emit() {
  LINES+=("$1")
  printf '%s\n' "$1"
}

CAUSE_SUFFIX=""
set_cause_suffix() { # <hostkey> -> sets CAUSE_SUFFIX to " cause=<sanitized <=160 chars>" on failed dials, else ""
  CAUSE_SUFFIX=""
  [[ "$1" != ok && "$1" != skipped ]] || return 0
  local cause_val="${JUMP_DIAL_STDERR:-}"
  cause_val="${cause_val:0:160}"
  [[ -n "${cause_val// /}" ]] || return 0
  CAUSE_SUFFIX=" cause=${cause_val}"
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


# ── The via-web-2 rehearsal arm (see the header) ─────────────────────────────────────────────────────
RPREFIX="SOLEUR_JUMP_REHEARSAL v=1 via=web-2"
# The closed reason set (plan U2). rh_finish refuses any other word, so a new path cannot invent one silently.
RH_REASONS="ok holder_not_web_1 config_refused hop_hostkey_mismatch hop_failed bastion_hostkey_mismatch bastion_refused target_hostkey_mismatch target_unreachable"
rh_finish() { # <PASS|FAIL> <reason> <hops> <targets> <ok>
  case " $RH_REASONS " in *" $2 "*) : ;; *) printf 'jump-dial-probe: refused (reason_unknown): %s\n' "$2" >&2; exit 3 ;; esac
  emit "${RPREFIX} verdict=$1 reason=$2 hops=$3 targets=$4 ok=$5"
  local s="${GITHUB_STEP_SUMMARY:-}"
  if [[ -n "$s" && "$s" =~ ^/[A-Za-z0-9/_.-]+$ ]]; then
    { printf '### jump rehearsal (via web-2)\n\n```\n'; printf '%s\n' "${LINES[@]}"; printf '```\n'; } >> "$s" 2>/dev/null || true
  fi
  [[ "$1" == PASS ]]
  exit $?
}
# rh_hop <alias> -> echoes the hostkey word; 0 only for ok.
rh_hop() {
  if jump_dial_check "$1"; then echo ok; return 0; fi
  case "${JUMP_DIAL_VERDICT:-}" in
    hostkey_mismatch) echo mismatch ;;
    jump_refused) echo refused ;;
    kex_closed) echo kex_closed ;;
    *) echo unreachable ;;
  esac
  return 1
}
# rh_hop_reason <stage> <word> -> the verdict reason for a failed hop or bastion stage.
rh_hop_reason() {
  if [[ "$1" == jump ]]; then
    [[ "$2" == mismatch ]] && echo bastion_hostkey_mismatch || echo bastion_refused
  else
    [[ "$2" == mismatch ]] && echo hop_hostkey_mismatch || echo hop_failed
  fi
}
# rh_recheck <n> -> re-dials the first <n> stages once; echoes the reason of the first that now fails, else nothing.
rh_recheck() {
  local i w
  for (( i = 0; i < $1; i++ )); do
    w="$(rh_hop "${RH_STAGES[$i]}")" && continue
    rh_hop_reason "${RH_STAGES[$i]}" "$w"
    return 0
  done
}
rehearse() {
  local holder_root holder rcfg kw a _b _rest hosts=() hops=() targets=() t i w r g ip first banner thk text ok=0
  holder_root="$REPO_ROOT"
  # shellcheck source=scripts/lib/jump-holder.sh
  source "$REPO_ROOT/scripts/lib/jump-holder.sh"
  holder="$(jump_holder_committed "$holder_root" 2>/dev/null)" || holder=""
  [[ "$holder" == web-1 ]] || rh_finish FAIL holder_not_web_1 0 0 0
  rcfg="${CFG}.rehearsal"
  if [[ "$CFG" =~ ^/[A-Za-z0-9/_.-]+$ && -f "$rcfg" && -r "$rcfg" ]]; then
    while read -r kw a _b _rest; do
      [[ "$kw" == Host && "$a" != "*" ]] || continue
      hosts+=("$a")
      case "$a" in
        jump) : ;;
        via-*) hops+=("$a") ;;
        *) targets+=("$a") ;;
      esac
    done < "$rcfg"
  fi
  # The exact shape the generator's rehearsal mode writes; anything else dials nothing.
  if [[ "${hosts[*]:-}" != "jump via-entry via-web-2 web-1 web-2 git-data" ]]; then
    rh_finish FAIL config_refused 0 0 0
  fi
  # jump_dial_check reads the config from BRIDGE_SSH_CONFIG; its dial log becomes <rehearsal>.dial.log.
  BRIDGE_SSH_CONFIG="$rcfg"
  RH_STAGES=(via-entry via-web-2 jump)
  for (( i = 0; i < 3; i++ )); do
    if w="$(rh_hop "${RH_STAGES[$i]}")"; then
      emit "${RPREFIX} stage=${RH_STAGES[$i]} hostkey=ok"
      continue
    fi
    emit "${RPREFIX} stage=${RH_STAGES[$i]} hostkey=${w}"
    r="$(rh_recheck "$i")"
    rh_finish FAIL "${r:-$(rh_hop_reason "${RH_STAGES[$i]}" "$w")}" 3 3 0
  done
  for t in "${targets[@]}"; do
    g="$(ssh -G -F "$rcfg" "$t" 2>/dev/null)" || g=""
    ip="$(awk '$1 == "hostname" { print $2; exit }' <<<"$g")"
    banner=absent
    if [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
      first=""
      first="$(timeout 45 ssh -F "$rcfg" -W "${ip}:22" jump </dev/null 2>/dev/null | head -n 1 | tr -d '\r')" || true   # pipefail: a hop closing after the banner (255) or the timeout (124) keeps the banner read
      [[ "$first" == SSH-2.0-* ]] && banner=ok
    fi
    if jump_dial_check "$t"; then thk=ok; else
      # The bastion's own refusal is not the target's. The shared library cannot attribute it here (it names a
      # jump-hop failure by the 127.0.0.1 entry, which in this chain is web-1), so read the dial log for the two
      # bastion refusal texts: the CI key refused as soleur-jump, and PermitOpen's `administratively prohibited`.
      # A `connect failed` from the bastion (it could not reach the target) stays the target's.
      text="$(grep -v '^debug[0-9]*:' "${rcfg}.dial.log" 2>/dev/null | tr -d '\r' || true)"
      if [[ "${JUMP_DIAL_VERDICT:-}" == hostkey_mismatch ]]; then thk=mismatch
      elif grep -qE '(^|[^A-Za-z0-9._-])soleur-jump@[0-9.]+: Permission denied|administratively prohibited' <<<"$text"; then thk=refused
      else thk=unreachable; fi
    fi
    emit "${RPREFIX} stage=${t} banner=${banner} hostkey=${thk}"
    if [[ "$banner" == ok && "$thk" == ok ]]; then ok=$((ok + 1)); continue; fi
    r="$(rh_recheck 3)"
    if [[ -z "$r" ]]; then
      case "$thk" in
        mismatch) r=target_hostkey_mismatch ;;
        refused) r=bastion_refused ;;
        *) r=target_unreachable ;;
      esac
    fi
    rh_finish FAIL "$r" 3 3 "$ok"
  done
  rh_finish PASS ok 3 3 "$ok"
}
if [[ "$ARM" == via-web-2 ]]; then rehearse; fi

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
set_cause_suffix "$jhk"
emit "${PREFIX} holder=${holder} target=jump banner=n/a hostkey=${jhk} kex=${jkex}${CAUSE_SUFFIX}"
[[ "$jhk" == ok ]] && ok=$((ok + 1))

# Every target, never stopping at the first failure.
for t in "${hosts[@]:1}"; do
  n=$((n + 1))
  if [[ "$jhk" != ok ]]; then
    emit "${PREFIX} holder=${holder} target=${t} banner=skipped hostkey=skipped kex=skipped"
    continue
  fi
  g="$(ssh -G -F "$CFG" "$t" 2>/dev/null)" || g=""
  ip="$(awk '$1 == "hostname" { print $2; exit }' <<<"$g")"
  banner=absent
  if [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    first=""
    first="$(timeout 45 ssh -F "$CFG" -W "${ip}:22" jump </dev/null 2>/dev/null | head -n 1 | tr -d '\r')" || true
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
  set_cause_suffix "$thk"
  emit "${PREFIX} holder=${holder} target=${t} banner=${banner} hostkey=${thk} kex=${tkex}${CAUSE_SUFFIX}"
  [[ "$banner" == ok && "$thk" == ok ]] && ok=$((ok + 1))
done

if [[ "$jhk" == ok && "$n" -ge 2 && "$ok" -eq "$n" ]]; then
  finish "$holder" PASS "$n" "$ok"
fi
finish "$holder" FAIL "$n" "$ok"
