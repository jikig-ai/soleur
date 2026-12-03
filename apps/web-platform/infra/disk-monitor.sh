#!/usr/bin/env bash
set -euo pipefail
# (#7797) Refuse to run under shell tracing. UNCONDITIONAL — the credential this
# unit handles is bound BELOW this line (sourced from ENV_FILE), so a `${VAR:+x}`
# hatch would test an empty variable, open, and trace the bind itself. The
# `logger` leg ships the halt off-box through Vector Source 2 (PRIORITY 0-2 from
# any unit); it inlines the literal tag because a `readonly LOG_TAG=` is itself
# a command Rule A forbids above this refusal (#7898 §2).
case "$-" in
  *x*)
    printf 'SOLEUR_DISK_MONITOR_HALT reason=xtrace-credential-bound issue=7797\n'
    printf '[disk-monitor] refusing to run under xtrace: this unit handles a live credential and -x would print it\n' >&2
    logger -p user.crit -t disk-monitor 'SOLEUR_DISK_MONITOR_HALT reason=xtrace-credential-bound issue=7797' 2>/dev/null \
      || printf '[disk-monitor] logger=absent (SOLEUR_DISK_MONITOR_HALT not shipped off-box)\n' >&2
    exit 78
    ;;
esac

# disk-monitor.sh -- Proactive disk space monitoring with email alerting via Resend.
# Runs as a systemd timer every 5 minutes. Always exits 0.

readonly LOG_TAG="disk-monitor"
readonly COOLDOWN_DIR="${COOLDOWN_DIR:-/var/run}"
readonly COOLDOWN_SECONDS=3600
readonly WARN_THRESHOLD=80
readonly CRIT_THRESHOLD=95

# --- Load Configuration ---
ENV_FILE="${ENV_FILE:-/etc/default/disk-monitor}"
if [[ ! -f "$ENV_FILE" ]]; then
  echo "WARNING: $ENV_FILE not found, skipping" >&2
  exit 0
fi
set -a; . "$ENV_FILE"; set +a
# (#7873) `--disable` closes ~/.curlrc and `--noproxy '*'` closes the proxy vars,
# but neither touches the env that subverts TLS itself: SSLKEYLOGFILE writes the
# session keys, the CA vars substitute the trust store, OPENSSL_CONF loads an
# arbitrary provider .so, LD_PRELOAD applies to the curl child. Unset AFTER the
# env-file source so nothing sourced can re-arm them (#7898 §2).
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME \
      HOSTALIASES LOCALDOMAIN RES_OPTIONS \
      OPENSSL_CONF OPENSSL_MODULES OPENSSL_ENGINES LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT

# Emit a refusal/failed-send marker on every channel that survives it: stdout
# (journald), stderr (humans), and the crit row Vector Source 2 ships off-box
# (#7898). Reason tokens only — never an env value, a body or a credential. A
# missing `logger` must not take the alert down with it, but must not be silent.
emit_refusal() {
  printf '%s\n' "$1"
  printf '[%s] %s\n' "$LOG_TAG" "$1" >&2
  logger -p user.crit -t "$LOG_TAG" "$1" 2>/dev/null \
    || printf '[%s] logger=absent (%s not shipped off-box)\n' "$LOG_TAG" "${1%% *}" >&2
}

# (#9597) Bearer-token shape guard. The Resend key rides curl's stdin config
# channel (`--config -`), never its argv (/proc/<pid>/cmdline is world-readable),
# so a value that could break out of the config string (quote, newline, space)
# is refused before any byte moves. Reason token only -- never the value.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }

if [[ -z "${RESEND_API_KEY:-}" ]]; then
  echo "WARNING: RESEND_API_KEY not set, skipping" >&2
  exit 0
fi

# --- Cooldown Check (per-mount, per-threshold) ---
# Root `/` keeps the legacy cooldown filename `disk-monitor-alert-${threshold}`
# for backward compatibility; extra mounts append a sanitized path slug.
cooldown_path_for() {
  local target="$1" threshold="$2"
  if [[ "$target" == "/" ]]; then
    printf '%s/disk-monitor-alert-%s' "$COOLDOWN_DIR" "$threshold"
  else
    local slug
    slug=$(printf '%s' "$target" | LC_ALL=C tr -c 'A-Za-z0-9' '_' | sed 's/^_*//; s/_*$//')
    printf '%s/disk-monitor-alert-%s-%s' "$COOLDOWN_DIR" "$slug" "$threshold"
  fi
}

check_cooldown() {
  local target="$1" threshold="$2"
  local cooldown_file
  cooldown_file=$(cooldown_path_for "$target" "$threshold")
  if [[ -f "$cooldown_file" ]]; then
    local last_alert
    last_alert=$(cat "$cooldown_file" 2>/dev/null | tr -d ' \n\r') || last_alert="0"
    [[ "$last_alert" =~ ^[0-9]+$ ]] || last_alert=0
    local now
    now=$(date +%s)
    if [[ "$now" -lt "$((last_alert + COOLDOWN_SECONDS))" ]]; then
      return 1  # still in cooldown
    fi
  fi
  return 0  # not in cooldown
}

update_cooldown() {
  local target="$1" threshold="$2"
  local cooldown_file
  cooldown_file=$(cooldown_path_for "$target" "$threshold")
  date +%s > "$cooldown_file"
}

# Privacy-safe top-consumer summary (#13311 S3): NEVER run `du` directly on
# `/mnt/data/workspaces/*` or `/var/lib/soleur/worktrees/*` (their direct
# children are raw workspace UUIDs, which must never enter Resend alert emails).
# Uses `-x` (single-filesystem) and `sed -n '1,5p'` (drains stdin, zero SIGPIPE
# under `set -euo pipefail`).
top_consumers_for() {
  local target="$1" du_raw=""
  if [[ "$target" == "/" ]]; then
    du_raw=$(timeout 10 du -xsh /* 2>/dev/null || true)
  elif [[ "$target" == /mnt/data/* || "$target" == "/mnt/data" ]]; then
    du_raw=$(timeout 10 du -xsh /mnt/data/* 2>/dev/null || true)
  elif [[ "$target" == /var/lib/soleur/* || "$target" == "/var/lib/soleur" ]]; then
    du_raw=$(timeout 10 du -xsh /var/lib/soleur/* 2>/dev/null || true)
  else
    local parent_dir
    parent_dir=$(dirname "$target")
    du_raw=$(timeout 10 du -xsh "${parent_dir}"/* 2>/dev/null || true)
  fi
  if [[ -z "$du_raw" ]]; then
    printf '(unavailable)'
  else
    printf '%s\n' "$du_raw" | sort -rh | sed -n '1,5p'
  fi
}

# --- Send Alert ---
send_alert() {
  local level="$1" threshold="$2" target="$3" usage_pct="$4" avail_gb="$5" top_consumers="${6:-}"
  local server_hostname
  server_hostname=$(hostname)

  # Build disk consumer report lazily (only when alerting; reusable across CRIT+WARN)
  local TOP_CONSUMERS="$top_consumers"
  if [[ -z "$TOP_CONSUMERS" ]]; then
    TOP_CONSUMERS=$(top_consumers_for "$target") || TOP_CONSUMERS="(timed out)"
  fi

  local SUBJECT
  if [[ "$target" == "/" ]]; then
    SUBJECT="[${level}] Disk usage at ${usage_pct}% on ${server_hostname}"
  else
    SUBJECT="[${level}] Disk usage at ${usage_pct}% on ${server_hostname} (${target})"
  fi
  local BODY
  BODY=$(printf 'Mount: %s\nDisk usage: %s%%\nAvailable: %sGB\n\nTop consumers:\n%s' \
    "$target" "$usage_pct" "$avail_gb" "$TOP_CONSUMERS")

  local PAYLOAD
  PAYLOAD=$(jq -n \
    --arg from "Soleur Ops <noreply@soleur.ai>" \
    --arg subject "$SUBJECT" \
    --arg text "$BODY" \
    '{from: $from, to: ["ops@jikigai.com"], subject: $subject, text: $text}')

  # (#7873) transport confinement, position load-bearing: `--disable` aborts
  # ~/.curlrc parsing only when FIRST; `--noproxy '*'` ignores every proxy var;
  # `--proto '=https'` refuses a scheme downgrade; `-g` disables URL globbing.
  # (#9597) The credential rides stdin (`--config -`), one config per call.
  _bearer_ok "${RESEND_API_KEY:-}" || {
    echo "WARNING: RESEND_API_KEY failed the token-shape guard, refusing to send" >&2
    emit_refusal "SOLEUR_DISK_MONITOR_REFUSED channel=resend reason=token_shape"
    return 0
  }
  local HTTP_CODE rc=0
  HTTP_CODE=$(curl --disable --noproxy '*' --proto '=https' -g -s -o /dev/null -w "%{http_code}" \
    --max-time 10 \
    -X POST --config - "https://api.resend.com/emails" \
    -H "Content-Type: application/json" \
    -d "$PAYLOAD" 2>/dev/null \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$RESEND_API_KEY")) || { rc=$?; HTTP_CODE="000"; }

  if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    echo "WARNING: Resend API POST failed (HTTP ${HTTP_CODE})" >&2
    emit_refusal "SOLEUR_DISK_MONITOR_SEND_FAILED channel=resend http_code=${HTTP_CODE} rc=${rc}"
  fi
}

# --- Check Disk Usage across `/` + workspace/worktree mounts (#13311) ---
# Deduplicate by `df --output=source` so a path sharing `/` (e.g. container
# root-layer worktrees when not separately mounted) never fires duplicate alerts.
# Uses `-` (not `:-`) so callers/tests can explicitly set DISK_MONITOR_EXTRA_PATHS="".
EXTRA_PATHS="${DISK_MONITOR_EXTRA_PATHS-/mnt/data/workspaces /var/lib/soleur/worktrees}"
TARGETS=("/")
if [[ -n "$EXTRA_PATHS" ]]; then
  read -r -a _extra_arr <<< "$EXTRA_PATHS"
  TARGETS+=("${_extra_arr[@]}")
fi

SEEN_DEVICES=" "
for target in "${TARGETS[@]}"; do
  if [[ "$target" != "/" && ! -e "$target" ]]; then
    continue
  fi

  dev=$(df --output=source "$target" 2>/dev/null | tail -1 | tr -d ' \r') || dev=""
  if [[ -n "$dev" ]]; then
    if [[ "$SEEN_DEVICES" == *" ${dev} "* ]]; then
      continue
    fi
    SEEN_DEVICES="${SEEN_DEVICES}${dev} "
  fi

  USAGE_PCT=$(df --output=pcent "$target" 2>/dev/null | tail -1 | tr -d ' %\r') || {
    echo "WARNING: df command failed for ${target}" >&2
    continue
  }
  if [[ ! "$USAGE_PCT" =~ ^[0-9]+$ ]]; then
    echo "WARNING: non-numeric df usage for ${target}, skipping" >&2
    continue
  fi
  AVAIL_KB=$(df --output=avail "$target" 2>/dev/null | tail -1 | tr -d ' \r') || AVAIL_KB="0"
  [[ "$AVAIL_KB" =~ ^[0-9]+$ ]] || AVAIL_KB=0
  AVAIL_GB=$(( AVAIL_KB / 1048576 ))

  # Both thresholds are evaluated independently (not elif) so a 96% disk triggers
  # both CRITICAL and WARNING if neither is in cooldown. Compute top_consumers
  # at most once per mount per tick.
  cached_consumers=""
  if [[ "$USAGE_PCT" -ge "$CRIT_THRESHOLD" ]]; then
    if check_cooldown "$target" "$CRIT_THRESHOLD"; then
      cached_consumers=$(top_consumers_for "$target") || cached_consumers="(timed out)"
      send_alert "CRITICAL" "$CRIT_THRESHOLD" "$target" "$USAGE_PCT" "$AVAIL_GB" "$cached_consumers"
      update_cooldown "$target" "$CRIT_THRESHOLD"
    fi
  fi

  if [[ "$USAGE_PCT" -ge "$WARN_THRESHOLD" ]]; then
    if check_cooldown "$target" "$WARN_THRESHOLD"; then
      if [[ -z "$cached_consumers" ]]; then
        cached_consumers=$(top_consumers_for "$target") || cached_consumers="(timed out)"
      fi
      send_alert "WARNING" "$WARN_THRESHOLD" "$target" "$USAGE_PCT" "$AVAIL_GB" "$cached_consumers"
      update_cooldown "$target" "$WARN_THRESHOLD"
    fi
  fi
done

exit 0
