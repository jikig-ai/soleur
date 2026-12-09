#!/usr/bin/env bash
# bastion-heartbeat.sh — the bastion's Better Stack beat (#13113, ADR-327 addendum). Run as root every
# 60 s by bastion-heartbeat.timer; root because bastion-egress.sh admits only root to this URL's addresses.
#
#   fresh egress stamp (<= 900 s of uptime old)   -> beat
#   no stamp and uptime <= 900 s                  -> no request, exit 106 (a boot whose first refresh has
#                                                    not loaded yet; absence pages if it stays that way)
#   anything else                                 -> <url>/fail, reason=egress_refresh_stale age_s=<n|unknown>
# (#12867 PR B, F1) Only when the egress verdict is a beat:
#   the gate's verdict file exists, whether or not -> /fail reason=ssh_gate_<word> (a regular file's first line,
#   the armed marker does                            at most 33 bytes, matching ^[a-z_]{1,32}$), else
#                                                    reason=ssh_gate_invalid; it outranks the unit's state, and a
#                                                    verdict exists only if the gate ran (so `not_armed` reaches it)
# then, only once sshd has been armed (/var/lib/soleur/ssh-armed, written at ssh_listen):
#   ssh.service active                           -> beat
#   ssh.service activating, reloading or         -> no request, exit 108 (sshd starting, reloading or restarting)
#   deactivating
#   ssh.service activating in auto-restart       -> /fail reason=ssh_down_<Result> (a start that failed outside the
#                                                    gate, e.g. `sshd -t`, retries forever with no start limit)
#   ssh.service anything else                    -> /fail reason=ssh_down_<Result> (^[a-z_-]{1,32}$, else unknown)
# Before the marker exists (first boot, a not-ready boot) the unit's state is not reported.
#
# A successful /fail exits 0: the incident is the signal. EXIT CODES name one cause each: 101 env file
# unreadable, 102 bad URL, 103/104/105 a 3xx/4xx/5xx answer, 106 above, 107 an answer outside 2xx-5xx,
# 108 above, 78 xtrace, any other = curl's rc. 101-108 are outside this curl call's own codes and systemd's 200-243.
# The stamp is /proc/uptime seconds, not a date, so a clock step cannot fake staleness. The URL is a
# credential (it can spoof this one monitor): stdin config only, never argv, output or the journal.
set -uo pipefail
case "$-" in
  *x*) printf '[bastion-heartbeat] refusing to run under xtrace: it would print the heartbeat URL\n' >&2; exit 78 ;;
esac
umask 077
# The PATH the script runs curl, sed, head and cat under is its own, as the kernel-marker emitter's; and the
# credential URL is never exported: an inherited, exported URL or target would keep its export attribute through
# the reassignments below and carry the URL into curl's environment.
unset URL target
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
# TEST SEAM, honoured only under BASTION_HEARTBEAT_TEST=1 (no unit sets it): stub directories prepended to PATH.
if [[ "${BASTION_HEARTBEAT_TEST:-}" == 1 && -n "${BASTION_HEARTBEAT_BIN_DIR:-}" ]]; then PATH="${BASTION_HEARTBEAT_BIN_DIR}:${PATH}"; fi

ENV_FILE="${BASTION_HEARTBEAT_ENV:-/etc/soleur/bastion-heartbeat.env}"
STAMP="${BASTION_EGRESS_STAMP:-/run/bastion-egress.ok}"
UPTIME_FILE="${BASTION_HEARTBEAT_UPTIME:-/proc/uptime}"
SSH_ARMED="${BASTION_SSH_ARMED:-/var/lib/soleur/ssh-armed}"
SSH_VERDICT="${BASTION_SSH_VERDICT:-/run/soleur/ssh-gate.verdict}"
MAX_AGE_S=900

log() { printf '[bastion-heartbeat] %s\n' "$*"; }

# Exactly one HEARTBEAT_URL= line and a whole-string match. A `?` would push /fail into the query and
# turn a fail into a success.
[[ -r "$ENV_FILE" ]] || { log "env file unreadable"; exit 101; }
mapfile -t urls < <(sed -n 's/^HEARTBEAT_URL=//p' "$ENV_FILE" 2>/dev/null)
URL="${urls[0]:-}"
url_ok() {
  local LC_ALL=C re='^https://uptime\.betterstack\.com/api/v1/heartbeat/[A-Za-z0-9_-]+$'
  [[ "$1" =~ $re ]]
}
if [[ "${#urls[@]}" -ne 1 ]] || ! url_ok "$URL"; then
  log "HEARTBEAT_URL is missing, repeated or not a heartbeat URL"
  exit 102
fi

# whole_seconds <value>: a canonical non-negative integer, or nothing.
whole_seconds() { local LC_ALL=C; [[ "$1" =~ ^(0|[1-9][0-9]{0,9})$ ]] && printf '%s' "$1"; }
# The stamp is read BEFORE the uptime: read after it, a refresh landing in between reads as a future stamp
# and sends a false /fail.
age=unknown
have_stamp=0
at=""
if [[ -e "$STAMP" ]]; then have_stamp=1; at="$(whole_seconds "$(cat "$STAMP" 2>/dev/null)")"; fi
now="$(head -n 1 "$UPTIME_FILE" 2>/dev/null)"
now="$(whole_seconds "${now%%.*}")"
if [[ "$have_stamp" -eq 1 ]]; then
  if [[ -n "$now" && -n "$at" && "$at" -le "$now" ]]; then age=$((now - at)); fi
elif [[ -n "$now" && "$now" -le "$MAX_AGE_S" ]]; then
  log "no egress stamp yet (uptime ${now}s); no beat sent"
  exit 106
fi

fail_args=()
target="$URL"
what=beat
reason=""
if [[ "$age" == unknown || "$age" -gt "$MAX_AGE_S" ]]; then
  reason="egress_refresh_stale age_s=${age}"
elif [[ -e "$SSH_VERDICT" || -L "$SSH_VERDICT" ]]; then
  word=""
  if [[ -f "$SSH_VERDICT" && ! -L "$SSH_VERDICT" ]]; then word="$(head -c 33 "$SSH_VERDICT" 2>/dev/null | head -n 1)"; fi
  if [[ "$word" =~ ^[a-z_]{1,32}$ ]]; then reason="ssh_gate_${word}"; else reason=ssh_gate_invalid; fi
elif [[ -e "$SSH_ARMED" ]]; then
  # Bounded reads: a stalled PID 1 must not eat the unit's TimeoutStartSec before curl runs.
  state="$(timeout 5 systemctl is-active ssh.service 2>/dev/null)"
  case "$state" in
    active) ;;
    activating|reloading|deactivating)
      sub="$(timeout 5 systemctl show -p SubState --value ssh.service 2>/dev/null)"
      if [[ "$state" != activating || "$sub" != auto-restart ]]; then log "ssh.service ${state}; no beat sent"; exit 108; fi
      result="$(timeout 5 systemctl show -p Result --value ssh.service 2>/dev/null)"
      [[ "$result" =~ ^[a-z_-]{1,32}$ ]] || result=unknown
      reason="ssh_down_${result}"
      ;;
    *)
      result="$(timeout 5 systemctl show -p Result --value ssh.service 2>/dev/null)"
      [[ "$result" =~ ^[a-z_-]{1,32}$ ]] || result=unknown
      reason="ssh_down_${result}"
      ;;
  esac
fi
if [[ -n "$reason" ]]; then
  what=fail
  target="$URL/fail"
  fail_args=(-d "reason=${reason}")
fi

rc=0
code="$(curl --disable --noproxy '*' --proto =https --tlsv1.2 -g -sS --connect-timeout 5 -m 10 \
  "${fail_args[@]}" -o /dev/null -w '%{http_code}' --config - 2>/dev/null < <(printf 'url = "%s"\n' "$target"))" || rc=$?
case "$code" in
  3[0-9][0-9]) rc=103 ;;
  4[0-9][0-9]) rc=104 ;;
  5[0-9][0-9]) rc=105 ;;
  2[0-9][0-9]) ;;
  *) [[ "$rc" -ne 0 ]] || rc=107 ;;
esac
if [[ "$rc" -ne 0 ]]; then
  log "${what} not delivered: rc=${rc} http=${code:-none} age_s=${age}"
  exit "$rc"
fi
[[ "$what" == beat ]] || log "fail sent: ${reason}"
