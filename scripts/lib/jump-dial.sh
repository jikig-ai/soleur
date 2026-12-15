#!/usr/bin/env bash
# scripts/lib/jump-dial.sh -- the ONE no-auth host-key check over the bridge's generated ssh_config
# (J-a, #12867, ADR-327). Sourced by the cf-tunnel-ssh-bridge up-check (action.yml, step "Jump up-check
# (bounded retry)") and by apps/web-platform/infra/scripts/jump-dial-probe.sh, so the bridge and the probe
# can never disagree about what "the jump answered with the holder's pin" means (Guard 6).
#
#   jump_dial_check <alias>
#
# Reads the config from $BRIDGE_SSH_CONFIG (the bridge exports it). Runs
#   ssh -F "$BRIDGE_SSH_CONFIG" -v -o PreferredAuthentications=none <alias> true </dev/null
# so NO key is offered to <alias> (ProxyJump's child does not inherit command-line -o, so the jump hop of
# a target still authenticates with the CI key as usual). The raw -v output goes to
# "$BRIDGE_SSH_CONFIG.dial.log" (mode 0600, overwritten per call, never echoed; the bridge's teardown.sh
# shreds it).
#
# Sets three globals and returns 0 only for ok:
#   JUMP_DIAL_VERDICT  ok | hostkey_mismatch | kex_closed | unreachable | jump_refused
#   JUMP_DIAL_KEX      negotiated KEX algorithm before the first anchored host-key match
#                      ([A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)?, <=64 chars),
#                      or `unknown` on failed/unverified dials (observational; never blocks a dial)
#   JUMP_DIAL_STDERR   the last stderr line, reduced to [A-Za-z0-9 .:@'()=/_+-] (callers print it only
#                      after a fixed prefix on the same line, so remote text -- a server version string,
#                      a login banner -- can never start a `::` workflow command)
#
# Classification, for <alias>'s own resolved HostKeyAlias, User and HostName (read with `ssh -G`):
#   hostkey_mismatch  any host-key failure text (`Host key verification failed`, `REMOTE HOST
#                     IDENTIFICATION HAS CHANGED`, `No <ALG> host key is known for`, and `no matching host
#                     key type found`: the host offers no key of the pinned algorithm, so it is not the
#                     pinned host -- review 2026-12-08, AP-021). Outranks ok.
#   ok                exit 255 AND the whole line `debug1: Host '<alias>' is known and matches the <ALG>
#                     host key.` AND a line starting `<user>@<hostname>: Permission denied (`. Remote text
#                     cannot satisfy an anchored debug1 line for the wrong alias.
#   jump_refused      (targets only: a host that resolves a ProxyJump) a jump-hop failure -- a non-debug
#                     line naming 127.0.0.1 or the jump alias together with a failure word (denied,
#                     refused, closed, reset, failed, timed out), `open failed`, or `stdio forwarding failed`.
#                     The jump's failure is not the target's.
#   kex_closed        (the jump class only) `kex_exchange_identification`, `Connection closed by` or
#                     `Connection reset by` on a non-debug line.
#   unreachable       anything else (refused, timed out, no listener, an unresolvable alias).

# JUMP_DIAL_VERDICT / JUMP_DIAL_KEX / JUMP_DIAL_STDERR are this library's outputs, read by the sourcing script.
# _jump_dial_sanitize: stdin -> one line over the safe character set.
_jump_dial_sanitize() { LC_ALL=C tr -cd "A-Za-z0-9 .:@'()=/_+-"; }

jump_dial_check() {
  local alias="${1:-}" cfg="${BRIDGE_SSH_CONFIG:-}" raw g user hostname hka alg label pj rc=0 nondebug kex=""
  JUMP_DIAL_VERDICT=unreachable
  JUMP_DIAL_KEX=unknown
  JUMP_DIAL_STDERR=""
  if ! [[ "$alias" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then JUMP_DIAL_STDERR="alias_invalid"; return 1; fi
  if ! [[ "$cfg" =~ ^/[A-Za-z0-9/_.-]+$ && -f "$cfg" ]]; then JUMP_DIAL_STDERR="config_absent"; return 1; fi
  g="$(ssh -G -F "$cfg" "$alias" 2>/dev/null)" || g=""
  user="$(awk '$1 == "user" { print $2; exit }' <<<"$g")"
  hostname="$(awk '$1 == "hostname" { print $2; exit }' <<<"$g")"
  hka="$(awk '$1 == "hostkeyalias" { print $2; exit }' <<<"$g")"
  alg="$(awk '$1 == "hostkeyalgorithms" { split($2, a, ","); print a[1]; exit }' <<<"$g")"
  pj="$(awk '$1 == "proxyjump" { print $2; exit }' <<<"$g")"
  case "$alg" in
    ecdsa-sha2-nistp256) label=ECDSA ;;
    ssh-ed25519) label=ED25519 ;;
    *) label="" ;;
  esac
  if [[ -z "$user" || -z "$hostname" || -z "$hka" || -z "$label" ]]; then
    JUMP_DIAL_STDERR="config_unresolvable"; return 1
  fi

  raw="$cfg.dial.log"
  case "$raw" in
    /*) : ;;
    *) JUMP_DIAL_STDERR="config_path_relative"; return 1 ;;
  esac
  # Created 0600 and emptied before ssh writes the raw -v output into it.
  ( umask 077; touch -- "$raw" && truncate -s 0 -- "$raw" ) || { JUMP_DIAL_STDERR="dial_log_unwritable"; return 1; }
  chmod 0600 "$raw" 2>/dev/null || true
  # 30 s per dial (review 2026-12-08, performance): ConnectTimeout 15 bounds each hop's TCP connect, and a
  # healthy no-auth dial ends at the denial line in seconds, so 6 up-check attempts stay near 4 minutes.
  timeout 30 ssh -F "$cfg" -v -o PreferredAuthentications=none "$alias" true </dev/null >/dev/null 2>"$raw" || rc=$?
  # CR bytes would let a remote line hide a suffix from an anchored match.
  local text; text="$(tr -d '\r' <"$raw")"
  # shellcheck disable=SC2034
  JUMP_DIAL_STDERR="$(awk 'NF { l = $0 } END { print l }' <<<"$text" | _jump_dial_sanitize)"

  if grep -qE 'Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED|No [A-Z0-9]+ host key is known for|no matching host key type found' <<<"$text"; then
    JUMP_DIAL_VERDICT=hostkey_mismatch; return 1
  fi
  if [[ "$rc" -eq 255 ]] \
     && grep -qxF "debug1: Host '$hka' is known and matches the $label host key." <<<"$text" \
     && awk -v p="$user@$hostname: Permission denied (" 'index($0, p) == 1 { f = 1 } END { exit !f }' <<<"$text"; then
    # Extract target-hop KEX strictly before the FIRST exact host-key verification anchor after entering
    # the target hop (defeats SSH_MSG_USERAUTH_BANNER replay on both jump and target hops; #13771).
    kex="$(LC_ALL=C awk -v hka="$hka" -v label="$label" -v pj="$pj" -v q="'" '
      BEGIN {
        anchor = "debug1: Host " q hka q " is known and matches the " label " host key."
        host_prefix = "debug1: Host " q
        in_target = (pj == "" ? 1 : 0)
        kex = ""
        found = 0
      }
      {
        if (pj != "" && $0 ~ /^Authenticated to /) {
          in_target = 1
          kex = ""
          next
        }
        if (!in_target) {
          next
        }
        if ($0 == anchor) {
          found = 1
          exit
        }
        if (pj != "" && index($0, host_prefix) == 1 && $0 != anchor) {
          kex = ""
          next
        }
        if (length($0) <= 88 && index($0, "debug1: kex: algorithm: ") == 1 && $0 ~ /^debug1: kex: algorithm: [A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)?$/) {
          kex = substr($0, 25)
        }
      }
      END {
        if (found == 1) print kex
      }
    ' <<<"$text")"
    if [[ -n "$kex" ]]; then
      # shellcheck disable=SC2034
      JUMP_DIAL_KEX="$kex"
    fi
    JUMP_DIAL_VERDICT=ok; return 0
  fi
  nondebug="$(grep -v '^debug[0-9]*:' <<<"$text" || true)"
  if [[ -n "$pj" ]]; then
    # A FAILURE line of the jump hop. Not merely a line naming 127.0.0.1: under -v, ssh prints its
    # verbose() lines unprefixed (e.g. `Authenticated to 127.0.0.1 ([127.0.0.1]:2222) using "publickey".`),
    # so a healthy jump hop names it too.
    local hop
    hop="$(grep -E '(^|[^0-9])127\.0\.0\.1([^0-9]|$)|(^|[^A-Za-z0-9.-])'"$pj"'([^A-Za-z0-9.-]|$)' <<<"$nondebug" || true)"
    if grep -qiE 'denied|refused|closed|reset|failed|timed out|could not resolve' <<<"$hop" \
       || grep -qE 'open failed|stdio forwarding failed' <<<"$nondebug"; then
      JUMP_DIAL_VERDICT=jump_refused; return 1
    fi
    # shellcheck disable=SC2034
    JUMP_DIAL_VERDICT=unreachable; return 1
  fi
  if grep -qE 'kex_exchange_identification|Connection closed by|Connection reset by' <<<"$nondebug"; then
    JUMP_DIAL_VERDICT=kex_closed; return 1
  fi
  # shellcheck disable=SC2034
  JUMP_DIAL_VERDICT=unreachable
  return 1
}
