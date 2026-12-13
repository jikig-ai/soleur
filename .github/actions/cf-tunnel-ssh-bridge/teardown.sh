#!/usr/bin/env bash
# teardown.sh -- the cf-tunnel-ssh-bridge's ONE teardown (T9, J-a, #12867, ADR-327).
#
# A composite action cannot register a post-job hook, so every job that `uses:` the bridge runs this from
# an `if: always()` step after its last SSH use:
#
#   - name: Tear down the SSH bridge
#     if: always()
#     run: bash .github/actions/cf-tunnel-ssh-bridge/teardown.sh
#
# A step that scrubs its environment passes the six variables explicitly (git-data-cutover.yml's W13):
#
#   env -i PATH="$PATH" HOME="$HOME" BRIDGE_NAT_RULES="${BRIDGE_NAT_RULES:-}" \
#     JUMP_FORWARD_PID="${JUMP_FORWARD_PID:-}" CLOUDFLARED_PID="${CLOUDFLARED_PID:-}" \
#     CI_SSH_KEYFILE="${CI_SSH_KEYFILE:-}" BRIDGE_SSH_CONFIG="${BRIDGE_SSH_CONFIG:-}" \
#     BRIDGE_SCRUB_FILES="${BRIDGE_SCRUB_FILES:-}" \
#     bash .github/actions/cf-tunnel-ssh-bridge/teardown.sh
#
# INPUTS: only these six, each optional (the bridge appends the first five to $GITHUB_ENV as it creates the
# thing each names -- a NAT rule BEFORE its `iptables -A`, a PID on the line after `&` -- so a bridge that
# failed in between is still torn down; callers may pass BRIDGE_SCRUB_FILES via step `env:`):
#   BRIDGE_NAT_RULES   space-separated `<ipv4>:<22NN>` (Terraform mode only)
#   JUMP_FORWARD_PID   the Terraform-mode `ssh -N -L` forward
#   CLOUDFLARED_PID    the `cloudflared access tcp` listener
#   CI_SSH_KEYFILE     the 0600 CI key
#   BRIDGE_SSH_CONFIG  the generated ssh_config; its `.known_hosts`, `.dial.log`, `.forward.log`,
#                      `.forward.rc` and `.forward.pid` siblings go with it, and so does the probe's
#                      rehearsal config `.rehearsal` with its `.known_hosts` and `.dial.log` (J-b1, #12867)
#   BRIDGE_SCRUB_FILES optional whitespace-separated absolute paths (e.g. saved plans, plan/state JSONs) to
#                      shred alongside the bridge's own files; split with globbing disabled (`set -f`) and
#                      pinned `IFS=$' \t\n'`, checked with safe_path (which rejects leaf and parent-directory
#                      symlinks; invalid/symlink emits `::warning::scrub_file_path_invalid`)
# Every value is re-checked against a full-string regex here (the bridge checked it before writing it):
# a NAT rule ^([0-9]{1,3}\.){3}[0-9]{1,3}:22[0-9]{2}$ with every octet <= 255, a PID ^[0-9]+$, a path
# ^/[A-Za-z0-9/_.-]+$ with no dot or empty segment and no symlink component (leaf or parent). Invalid values
# emit `::warning::<field>_invalid` so silent cleanup degradation surfaces in the run summary.
#
# WHAT IT DOES, in order: each NAT rule `iptables -C` then `-D` only if present (`::warning::nat_rule_left=`
# on a failed -D); the forward, killed only when /proc/<pid>/comm is `ssh` (`forward_exit=<rc>`, or
# `::warning::forward_dropped_during_run forward_exit=<rc>` when it had already exited); cloudflared, killed
# only when its comm is `cloudflared`; shred the files; tail /tmp/cloudflared.log. Never sudo for kill.
# Always exit 0; safe to run twice (the second run deletes nothing: every rule is absent at -C).
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
IFS=$' \t\n'

nat_re='^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3}):(22[0-9]{2})$'
pid_re='^[0-9]+$'
path_re='^/[A-Za-z0-9/_.-]+$'

no_symlink_components() {
  local p="$1"
  while [[ "$p" != "/" && -n "$p" ]]; do
    [[ ! -L "$p" ]] || return 1
    p="${p%/*}"
    [[ -n "$p" ]] || p="/"
  done
  return 0
}

safe_path() {
  [[ "$1" =~ $path_re ]] || return 1
  case "$1" in */../*|*/..|*/./*|*/.|*//*|/proc/*|/sys/*|/dev/*) return 1 ;; esac
  no_symlink_components "$1" || return 1
  return 0
}

sudo_cmd=()
[[ "$(id -u)" == 0 ]] || sudo_cmd=(sudo -n)
ipt() { "${sudo_cmd[@]}" iptables -t nat "$1" OUTPUT -d "$2" -p tcp --dport 22 -j REDIRECT --to-ports "$3" 2>/dev/null; }

# 1. NAT rules.
nat_rules="${BRIDGE_NAT_RULES:-}"
if [[ -n "$nat_rules" ]]; then
  for rule in $nat_rules; do
    if ! [[ "$rule" =~ $nat_re ]] || (( BASH_REMATCH[1] > 255 || BASH_REMATCH[2] > 255 || BASH_REMATCH[3] > 255 || BASH_REMATCH[4] > 255 )); then
      echo "::warning::nat_rule_invalid (not <ipv4>:22NN; not touched)"
      continue
    fi
    ip="${rule%:*}" port="${rule##*:}"
    if ipt -C "$ip" "$port"; then
      if ipt -D "$ip" "$port"; then echo "nat_rule_deleted=$rule"
      else echo "::warning::nat_rule_left=$rule"; fi
    else
      echo "nat_rule_absent=$rule"
    fi
  done
fi

# running <pid>: /proc/<pid> exists and is not a zombie. A dead process whose parent has not reaped
# it keeps /proc/<pid> and its comm (state Z); it is gone, and signalling or waiting on it is wrong.
running() {
  [[ -d "/proc/$1" ]] || return 1
  local st
  st="$(awk '{ print $3 }' "/proc/$1/stat" 2>/dev/null)" || return 1
  [[ -n "$st" && "$st" != Z ]]
}
# comm_is <pid> <name>: the running process's /proc/<pid>/comm equals <name>.
comm_is() { running "$1" && [[ "$(cat "/proc/$1/comm" 2>/dev/null)" == "$2" ]]; }
# stop <pid>: TERM, wait up to 5 s, then KILL.
stop() {
  local pid="$1"
  kill -TERM "$pid" 2>/dev/null || return 0
  for _ in $(seq 1 50); do running "$pid" || return 0; sleep 0.1; done
  kill -KILL "$pid" 2>/dev/null || true
}

cfg="${BRIDGE_SSH_CONFIG:-}"
cfg_ok=0
if [[ -n "$cfg" ]]; then
  if safe_path "$cfg"; then cfg_ok=1; else echo "::warning::config_path_invalid (not shredded)"; fi
fi
fwd_rc() { # the rc the bridge's forward wrapper recorded, waiting up to 5 s for it
  [[ "$cfg_ok" == 1 ]] || { echo unknown; return; }
  for _ in $(seq 1 50); do
    if [[ -f "$cfg.forward.rc" && ! -L "$cfg.forward.rc" ]]; then
      local rc; rc="$(head -c 8 "$cfg.forward.rc" | tr -cd '0-9')"
      echo "${rc:-unknown}"; return
    fi
    sleep 0.1
  done
  echo unknown
}

# 2. The forward.
fwd_pid="${JUMP_FORWARD_PID:-}"
if [[ -n "$fwd_pid" ]]; then
  if ! [[ "$fwd_pid" =~ $pid_re ]]; then
    echo "::warning::forward_pid_invalid (not killed)"
  elif comm_is "$fwd_pid" ssh; then
    stop "$fwd_pid"
    echo "forward_exit=$(fwd_rc)"
  elif running "$fwd_pid"; then
    echo "forward_pid_not_ssh=$fwd_pid (left alone)"
  elif [[ "$cfg_ok" == 1 && -f "$cfg.forward.rc" ]]; then
    echo "::warning::forward_dropped_during_run forward_exit=$(fwd_rc)"
    # The forward's own stderr names why it died (a keepalive timeout, a reset): print its tail before the shred below
    # (fix round 2), filtered as the bridge's banner check filters it, so remote text cannot start a workflow command.
    tail -n 5 "$cfg.forward.log" 2>/dev/null | LC_ALL=C tr -cd "A-Za-z0-9 .:@'()=/_+\n-" | sed 's/^/forward_log: /' || true
  else
    echo "forward_gone=$fwd_pid"
  fi
fi

# 3. cloudflared.
cf_pid="${CLOUDFLARED_PID:-}"
if [[ -n "$cf_pid" ]]; then
  if ! [[ "$cf_pid" =~ $pid_re ]]; then
    echo "::warning::cloudflared_pid_invalid (not killed)"
  elif comm_is "$cf_pid" cloudflared; then
    stop "$cf_pid"
    echo "cloudflared_stopped=$cf_pid"
  elif running "$cf_pid"; then
    echo "cloudflared_pid_not_cloudflared=$cf_pid (left alone)"
  else
    echo "cloudflared_gone=$cf_pid"
  fi
fi

# 4. Files.
scrub() { # <path>: a regular, non-symlink file (with no symlink parent) is made writable and shredded
  [[ -f "$1" && ! -L "$1" ]] || return 0
  no_symlink_components "$1" || return 0
  chmod u+w "$1" 2>/dev/null || true
  shred -u "$1" 2>/dev/null || rm -f "$1" 2>/dev/null || true
}
kf="${CI_SSH_KEYFILE:-}"
if [[ -n "$kf" ]]; then
  if safe_path "$kf"; then scrub "$kf"; else echo "::warning::keyfile_path_invalid (not shredded)"; fi
fi
if [[ "$cfg_ok" == 1 ]]; then
  for f in "$cfg" "$cfg.known_hosts" "$cfg.dial.log" "$cfg.login.log" "$cfg.forward.log" "$cfg.forward.rc" "$cfg.forward.pid" \
    "$cfg.rehearsal" "$cfg.rehearsal.known_hosts" "$cfg.rehearsal.dial.log"; do
    scrub "$f"
  done
fi
scrub_files="${BRIDGE_SCRUB_FILES:-}"
if [[ -n "$scrub_files" ]]; then
  set -f
  for sf in $scrub_files; do
    if ! safe_path "$sf" || [[ -L "$sf" ]]; then
      echo "::warning::scrub_file_path_invalid (not shredded)"
    else
      scrub "$sf"
    fi
  done
  set +f
fi

# 5. The cloudflared log, for diagnosis.
if [[ -f /tmp/cloudflared.log ]]; then tail -n 200 /tmp/cloudflared.log 2>/dev/null || true; fi
exit 0
