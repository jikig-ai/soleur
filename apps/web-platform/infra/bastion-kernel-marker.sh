#!/usr/bin/env bash
# bastion-kernel-marker.sh — the bastion's SOLEUR_HOST_KERNEL marker, posted to its own Better Stack Logs source
# (#13157, ADR-327 addendum). Run as root by bastion-kernel-marker.timer; root because bastion-egress.sh admits only
# root to the Logs ingest host's addresses (the soleur_egress_logs set).
#
# It prints EXACTLY ONE line to stdout (the journal) and POSTs it as the one-key JSON body {"message":"<line>"}:
#
#   SOLEUR_HOST_KERNEL v=1 role=bastion kernel=<uname -r|unreadable> uptime_s=<uint|unknown> \
#     reboot_required=<0|1|unknown> sec_updates=<uint|unknown>
#
# (one physical line; no host=: the source is the bastion's own, so the source IS the identity). The measurement
# logic is the shared collector's (host-kernel-marker.sh) — the bastion ships no Vector and no Docker, so it cannot
# run the collector through the journald path the other hosts use. host-kernel-marker.test.sh runs every
# `run_hkm --role web` case through BOTH programs and requires the same line (role=web -> role=bastion), so a drift
# in either reds there.
#
# REFUSAL. The JSON body is built by hand (the host has no jq), so the line must match ONE anchored grammar regex
# whose token classes admit no `"`, `\` or control character before it is printed or posted; anything else exits 65
# with `bastion-kernel-marker: refused line`.
#
# CREDENTIAL. LOGS_TOKEN and LOGS_INGEST_URL come from /etc/soleur/bastion-kernel-marker.env (0600 root), read here
# (not through EnvironmentFile=, the bastion-heartbeat.sh precedent) so they are never exported. The token reaches
# curl only as a config line on stdin (-K -), never argv and never curl's environment. It must match ^[A-Za-z0-9]+$
# and the URL the Better Stack ingest shape ^https://s[0-9]+\.[a-z0-9-]+\.betterstackdata\.com/$ (the source's
# own s<id> host, as scripts/lib/betterstack-sources.sh spells its siblings'), else exit 78; neither is ever printed.
#
# EXIT CODES. 0 delivered (a 2xx); 75 any other answer or a curl failure (`bastion-kernel-marker: ingest
# http=<code>`; 402 is the vendor quota answer and is NOT delivered); 65 refused line; 78 xtrace or bad
# configuration; 64 usage (it takes no arguments).
#
# TEST SEAM. Honoured ONLY when BKM_TEST=1 (no unit sets it): BKM_STUB_BIN_DIR (prepended to PATH), BKM_ENV_FILE,
# BKM_LINE (a built line injected straight into the refusal check: the collector's own kernel regex already turns a
# forged kernel into `unreadable`, so only this seam can reach the refusal), and the collector's HKM_PROC_UPTIME,
# HKM_REBOOT_FILE, HKM_APT_TIMEOUT_S. bastion-kernel-marker.test.sh proves the seam is inert without BKM_TEST=1.
set -uo pipefail
case "$-" in
  *x*) printf 'bastion-kernel-marker: refusing to run under xtrace: it would print the ingest token\n' >&2; exit 78 ;;
esac
umask 077
# Load-bearing: a LOGS_TOKEN inherited as EXPORTED keeps its export attribute through the reassignment below, so
# without this unset the FILE token would reach curl's environment. bastion-kernel-marker.test.sh pins it.
unset LOGS_TOKEN LOGS_INGEST_URL

export LC_ALL=C
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

ENV_FILE=/etc/soleur/bastion-kernel-marker.env
UPTIME_FILE=/proc/uptime
REBOOT_FILE=/var/run/reboot-required
APT_TIMEOUT=20
INJECTED=0
if [[ "${BKM_TEST:-}" == 1 ]]; then
  if [[ -n "${BKM_STUB_BIN_DIR:-}" && -d "${BKM_STUB_BIN_DIR}" ]]; then PATH="${BKM_STUB_BIN_DIR}:${PATH}"; fi
  ENV_FILE="${BKM_ENV_FILE:-$ENV_FILE}"
  UPTIME_FILE="${HKM_PROC_UPTIME:-$UPTIME_FILE}"
  REBOOT_FILE="${HKM_REBOOT_FILE:-$REBOOT_FILE}"
  if [[ "${HKM_APT_TIMEOUT_S:-}" =~ ^[1-9][0-9]?$ ]]; then APT_TIMEOUT="$HKM_APT_TIMEOUT_S"; fi
  if [[ -n "${BKM_LINE+set}" ]]; then INJECTED=1; fi
fi

if [[ $# -ne 0 ]]; then
  printf 'usage: bastion-kernel-marker.sh (no arguments)\n' >&2
  exit 64
fi

# ── Measurement: the shared collector's logic (host-kernel-marker.sh), role fixed to bastion ──────────────────
# kernel: only the anchored shape is ever printed.
kernel=unreadable
if k="$(uname -r 2>/dev/null)" && [[ "$k" =~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-[a-z0-9-]+$ ]]; then
  kernel="$k"
fi

# uptime_s: integer part of the first /proc/uptime field.
uptime_s=unknown
up=""
{ read -r up _ < "$UPTIME_FILE"; } 2>/dev/null
if [[ "$up" =~ ^[0-9]{1,12}(\.[0-9]+)?$ ]]; then uptime_s="${up%%.*}"; fi

# reboot_required: marker file present -> 1; absent in a readable directory -> 0; unreadable directory -> unknown.
if [[ -e "$REBOOT_FILE" ]]; then
  reboot_required=1
elif [[ -d "${REBOOT_FILE%/*}" ]]; then
  reboot_required=0
else
  reboot_required=unknown
fi

# sec_updates: simulated upgrade over the local lists, bounded, display only.
sec_updates=unknown
if command -v timeout > /dev/null 2>&1 && command -v apt-get > /dev/null 2>&1; then
  if apt_out="$(timeout -k 2 "$APT_TIMEOUT" apt-get -s -o Debug::NoLocking=1 upgrade 2> /dev/null)"; then
    n="$(printf '%s\n' "$apt_out" | grep -c '^Inst .*-security')"
    if [[ "$n" =~ ^[0-9]{1,9}$ ]]; then sec_updates="$n"; fi
  fi
fi

line="SOLEUR_HOST_KERNEL v=1 role=bastion kernel=${kernel} uptime_s=${uptime_s} reboot_required=${reboot_required} sec_updates=${sec_updates}"
if [[ "$INJECTED" -eq 1 ]]; then line="$BKM_LINE"; fi

# ── Refusal: one anchored grammar regex, before anything is printed or posted ─────────────────────────────────
GRAMMAR_RE='^SOLEUR_HOST_KERNEL v=1 role=bastion kernel=(unreadable|[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-[a-z0-9-]+) uptime_s=(unknown|[0-9]{1,12}) reboot_required=(0|1|unknown) sec_updates=(unknown|[0-9]{1,9})$'
if ! [[ "$line" =~ $GRAMMAR_RE ]]; then
  printf 'bastion-kernel-marker: refused line\n' >&2
  exit 65
fi
printf '%s\n' "$line"

# ── Configuration: exactly one LOGS_TOKEN= and one LOGS_INGEST_URL= line, each whole-string checked ───────────
if [[ ! -r "$ENV_FILE" ]]; then
  printf 'bastion-kernel-marker: env file unreadable\n' >&2
  exit 78
fi
mapfile -t toks < <(sed -n 's/^LOGS_TOKEN=//p' "$ENV_FILE" 2>/dev/null)
mapfile -t urls < <(sed -n 's/^LOGS_INGEST_URL=//p' "$ENV_FILE" 2>/dev/null)
LOGS_TOKEN="${toks[0]:-}"
LOGS_INGEST_URL="${urls[0]:-}"
ntoks="${#toks[@]}"
unset toks
if [[ "${#urls[@]}" -ne 1 ]] || ! [[ "$LOGS_INGEST_URL" =~ ^https://s[0-9]+\.[a-z0-9-]+\.betterstackdata\.com/$ ]]; then
  printf 'bastion-kernel-marker: LOGS_INGEST_URL is missing, repeated or malformed\n' >&2
  exit 78
fi
if [[ "$ntoks" -ne 1 ]] || ! [[ "$LOGS_TOKEN" =~ ^[A-Za-z0-9]+$ ]]; then
  printf 'bastion-kernel-marker: LOGS_TOKEN is missing, repeated or malformed\n' >&2
  exit 78
fi

# ── Post: the token on stdin only; only a 2xx is delivered ───────────────────────────────────────────────────
body="$(printf '{"message":"%s"}' "$line")"
rc=0
code="$(curl --disable --noproxy '*' --proto =https --tlsv1.2 -sS --max-time 20 \
  -H 'Content-Type: application/json' --data-binary "$body" -o /dev/null -w '%{http_code}' \
  -K - "$LOGS_INGEST_URL" 2>/dev/null < <(printf 'header = "Authorization: Bearer %s"\n' "$LOGS_TOKEN"))" || rc=$?
unset LOGS_TOKEN
[[ "$code" =~ ^[0-9]{3}$ ]] || code=000
case "$code" in
  2[0-9][0-9]) [[ "$rc" -eq 0 ]] && exit 0 ;;
esac
printf 'bastion-kernel-marker: ingest http=%s\n' "$code" >&2
exit 75
