#!/usr/bin/env bash
# bastion-egress.sh — bastion egress allowlist (#12866, ADR-327; CTO F2).
# Loads in one atomic `nft -f` transaction: baseline (/etc/soleur/bastion-nftables.conf, drop policy)
# plus three always-declared IPv4 tcp/443 sets (allow for root/_apt, beat & logs for root) and conditional
# soleur_egress_cf_bootstrap when CF_BOOTSTRAP_HOST is rendered. Run at boot and by bastion-egress.timer.
# Mandatory row lookup/bad-answer failure dies before nft; optional Logs (SKIP) and cf-bootstrap (SKIP-CF)
# admit zero addresses on empty/bad answer without dying. Every hostname cites its consumer (`soleur-egress:`).
# NOT an exfiltration boundary: Better Stack & api.cftunnel.com use shared Cloudflare edges (SNI; ADR-327
# addenda 2026-11-29 and 2026-12-29), so the permitted uid for each set can reach other sites on those VIPs.
set -euo pipefail

ENV_FILE="${BASTION_EGRESS_ENV:-/etc/soleur/bastion-egress.env}"
BASELINE="${BASTION_EGRESS_BASELINE:-/etc/soleur/bastion-nftables.conf}"
# The time of the last OK load in /proc/uptime seconds, read by bastion-heartbeat.sh (#13113). Directly
# under /run: nothing here creates /run/soleur, and RuntimeDirectory= would delete it after each refresh.
STAMP=/run/bastion-egress.ok

# <hostname> soleur-egress: <consumer> [optional]. @SENTRY_INGEST_HOST@ and @BASTION_LOGS_INGEST_HOST@
# are read from $ENV_FILE (rendered from var.sentry_dsn and bastion.tf's Logs ingest URL), so a DSN or
# source change is a replace input, not a script edit. bastion-lint.py requires exactly one optional row.
# The Logs row's root-only rule also carries bastion-jump-log.service's posts (#12867 J-log); it cites one unit.
ALLOW='
archive.ubuntu.com    soleur-egress: /etc/apt/sources.list.d/ubuntu.sources
security.ubuntu.com   soleur-egress: /etc/apt/sources.list.d/ubuntu.sources
@SENTRY_INGEST_HOST@  soleur-egress: cloud-init
uptime.betterstack.com  soleur-egress: bastion-heartbeat.service
@BASTION_LOGS_INGEST_HOST@  soleur-egress: bastion-kernel-marker.service  optional
'

log() { printf '[bastion-egress] %s\n' "$*"; }
die() { printf '[bastion-egress] FAIL: %s; the loaded ruleset is unchanged\n' "$*" >&2; exit 1; }
resolve_v4() { timeout 10 getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sort -u || true; }
# bad_answer <ip>: prints why a lookup answer may not enter a set, or nothing. A public name that resolves into
# a private, loopback, link-local, CGNAT, multicast or reserved range would open the private network or metadata.
bad_answer() {
  [[ "$1" =~ ^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$ ]] || { printf "'%s', not an IPv4 address" "$1"; return 0; }
  case "$1" in
      10.*|127.*|169.254.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|0.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*|192.0.0.*|192.88.99.*|22[4-9].*|23[0-9].*|24[0-9].*|25[0-5].*)
        printf '%s, a private, loopback, link-local or reserved address' "$1" ;;
  esac
}
# public_answers <answers>: rc 0 when every line is an admissible answer; else logs nothing and returns 1 with
# the first reason in $why.
why=""
public_answers() {
  local ip
  why=""
  while IFS= read -r ip; do
    why="$(bad_answer "$ip")"
    [[ -z "$why" ]] || return 1
  done <<<"$1"
}

command -v nft >/dev/null || die "nft binary not found"
[[ -s "$BASELINE" ]] || die "baseline $BASELINE is missing"
[[ -r "$ENV_FILE" ]] || die "env file $ENV_FILE is missing"
SENTRY_INGEST_HOST="$(sed -n 's/^SENTRY_INGEST_HOST=//p' "$ENV_FILE" | head -1)"
[[ "$SENTRY_INGEST_HOST" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] || die "SENTRY_INGEST_HOST='${SENTRY_INGEST_HOST}' is not a hostname"
BASTION_LOGS_INGEST_HOST="$(sed -n 's/^BASTION_LOGS_INGEST_HOST=//p' "$ENV_FILE" | head -1)"
[[ "$BASTION_LOGS_INGEST_HOST" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] || die "BASTION_LOGS_INGEST_HOST='${BASTION_LOGS_INGEST_HOST}' is not a hostname"
cf_host=""
cf_count=0
cf_line=""
env_n="$(wc -c < "$ENV_FILE")" || die "failed reading $ENV_FILE"
env_clean_n="$(tr -d '\0' < "$ENV_FILE" | wc -c)" || die "failed reading $ENV_FILE"
[[ "$env_n" -eq "$env_clean_n" ]] || die "invalid NUL byte in $ENV_FILE"
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" =~ ^[[:space:]]*# ]] && continue
  if [[ "$line" == *CF_BOOTSTRAP_HOST* ]]; then
    cf_count=$((cf_count + 1))
    cf_line="$line"
  fi
done < "$ENV_FILE" || die "failed reading CF_BOOTSTRAP_HOST from $ENV_FILE"
if [[ "$cf_count" -gt 1 ]]; then
  die "duplicate CF_BOOTSTRAP_HOST in $ENV_FILE"
elif [[ "$cf_count" -eq 1 ]]; then
  [[ "$cf_line" == "CF_BOOTSTRAP_HOST=api.cftunnel.com" ]] || die "invalid CF_BOOTSTRAP_HOST in $ENV_FILE"
  cf_host="api.cftunnel.com"
fi

ips=""
beat_ips=""
logs_ips=""
while read -r host cite consumer opt; do
  [[ -z "${host:-}" ]] && continue
  [[ "$cite" == "soleur-egress:" && -n "${consumer:-}" ]] || die "allowlist row '${host}' carries no soleur-egress citation"
  [[ -z "${opt:-}" || "$opt" == optional ]] || die "allowlist row '${host}' has an unknown fourth field '${opt}'"
  [[ "$host" == "@SENTRY_INGEST_HOST@" ]] && host="$SENTRY_INGEST_HOST"
  [[ "$host" == "@BASTION_LOGS_INGEST_HOST@" ]] && host="$BASTION_LOGS_INGEST_HOST"
  got="$(resolve_v4 "$host")"
  if [[ -z "$got" && "${opt:-}" == optional ]]; then log "SKIP: ${host} (${consumer})"; continue; fi
  [[ -n "$got" ]] || die "lookup failed for ${host} (${consumer})"
  # The optional row never dies and never admits a bad answer: one bad answer SKIPs the whole row.
  if [[ "${opt:-}" == optional ]] && ! public_answers "$got"; then
    log "SKIP: ${host} (${consumer}): the lookup returned ${why}; none of its addresses is admitted"
    continue
  fi
  while IFS= read -r ip; do
    reason="$(bad_answer "$ip")"
    [[ -z "$reason" ]] || die "lookup for ${host} returned ${reason}"
    if [[ "$consumer" == bastion-heartbeat.service ]]; then beat_ips="${beat_ips:+$beat_ips, }$ip"
    elif [[ "$consumer" == bastion-kernel-marker.service ]]; then logs_ips="${logs_ips:+$logs_ips, }$ip"
    else ips="${ips:+$ips, }$ip"; fi
  done <<<"$got"
done <<<"$ALLOW"
[[ -n "$ips" && -n "$beat_ips" ]] || die "an allowlist set resolved to nothing"

cf_ips=""
if [[ -n "$cf_host" ]]; then
  got="$(resolve_v4 "$cf_host")"
  if [[ -z "$got" ]]; then
    log "SKIP-CF: ${cf_host}"
  elif ! public_answers "$got"; then
    log "SKIP-CF: ${cf_host}: the lookup returned ${why}; none of its addresses is admitted"
  else
    while IFS= read -r ip; do
      cf_ips="${cf_ips:+$cf_ips, }$ip"
    done <<<"$got"
  fi
fi

BATCH="include \"${BASELINE}\"
add set inet soleur_bastion soleur_egress_allow { type ipv4_addr; }
add element inet soleur_bastion soleur_egress_allow { ${ips} }
add set inet soleur_bastion soleur_egress_beat { type ipv4_addr; }
add element inet soleur_bastion soleur_egress_beat { ${beat_ips} }
add rule inet soleur_bastion output ip daddr @soleur_egress_allow tcp dport 443 meta skuid { root, _apt } accept comment \"soleur-egress: bastion-egress.service\"
add rule inet soleur_bastion output ip daddr @soleur_egress_beat tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-heartbeat.service\"
add set inet soleur_bastion soleur_egress_logs { type ipv4_addr; }
add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"
"
# An empty `add element ... { }` is an nft syntax error: a skipped optional row leaves its set declared
# and empty, so the element line is left out rather than emitted empty.
[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }
"
[[ -z "$cf_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_cf_bootstrap { ${cf_ips} }
"
printf '%s' "$BATCH" | nft -c -f - || die "the batch failed nft -c"
printf '%s' "$BATCH" | nft -f - || die "nft -f failed"
# A stamp that cannot be written never fails the refresh: the beat keeps the old one, if any, until it
# ages out. Written beside (by pid, because the boot and refresh units can overlap; /run is root's) and moved.
write_stamp() {
  local up
  read -r up _ < /proc/uptime || return 1
  if printf '%s\n' "${up%%.*}" > "${STAMP}.$$" && mv -f "${STAMP}.$$" "$STAMP"; then return 0; fi
  rm -f "${STAMP}.$$"
  return 1
}
write_stamp || log "the egress stamp ${STAMP} was not written; the heartbeat keeps the previous stamp, if any"
log "OK: baseline plus ${ips} and, for root only, ${beat_ips} and logs ${logs_ips:-skipped} on tcp/443${cf_host:+; cf-bootstrap ${cf_ips:-skipped}}"
