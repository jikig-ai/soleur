#!/usr/bin/env bash
# soleur-webhook-tls — TLS 1.3 keypair fetch (ExecStartPre) and 5-minute health probe
# for soleur-webhook-tls.service on every web host (#13782, #14081, ADR-346).
#
# Modes:
#   fetch   Fetch WEBHOOK_TLS_KEY & WEBHOOK_TLS_CERT from isolated Doppler project
#           soleur-webhook-tls/prd into tmpfs RuntimeDirectory /run/soleur-webhook-tls
#           (0640 root:stunnel4 key, 0644 cert, DOPPLER_CONFIG_DIR inside tmpfs per #13634).
#           Each Doppler read is retried within one bounded budget (#14797); a read that still fails logs one
#           user.warning SOLEUR_WEBHOOK_TLS_FETCH_FAILED row, and one that needed a retry a user.notice
#           SOLEUR_WEBHOOK_TLS_FETCH_RECOVERED row, each with a classified reason, never the CLI's own text.
#           On Doppler failure, preserves a valid matching tmpfs keypair (> 24h remaining, notBefore <= now + 300s).
#   health  (default) Probes soleur-webhook-tls.service liveness, :9443 bind, TLS 1.3
#           verification against /etc/soleur/webhook-tls-ca.pem, TLS 1.2 refusal, served
#           cert SHA-256 parity, and cert expiry (< 90d), emitting SOLEUR_WEBHOOK_TLS_HEALTH
#           and (on fault) user.crit SOLEUR_WEBHOOK_TLS_REFUSED via emit_refusal(). The health line
#           also carries peer_sessions=<ip>:<n>[,...]|none|err and self_sessions=<n>|err: completed
#           TLS sessions per peer over the trailing 16 min of the terminator's journal (#13782 D12).
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# Real LOG_TAG assignment for vector-pii-scrub.test.sh derived-tag parity (must match vector.toml).
LOG_TAG="webhook-tls-health"

RUN_DIR="${WEBHOOK_TLS_RUN_DIR:-/run/soleur-webhook-tls}"
ENV_FILE="${WEBHOOK_TLS_ENV_FILE:-/etc/default/webhook-tls-doppler}"
CONF_FILE="${WEBHOOK_TLS_CONF_FILE:-/etc/soleur/webhook-tls.conf}"
CA_FILE="${WEBHOOK_TLS_CA_FILE:-/etc/soleur/webhook-tls-ca.pem}"
UNIT="${WEBHOOK_TLS_UNIT:-soleur-webhook-tls}"
STUNNEL_OWNER="${WEBHOOK_TLS_OWNER:-root}"
STUNNEL_GROUP="${WEBHOOK_TLS_GROUP:-stunnel4}"

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

emit_refusal() {
  logger -p user.crit -t "$LOG_TAG" "$1"
}

_pubkey_match() {
  local dir="$1" k c
  [ -s "$dir/key.pem" ] && [ -s "$dir/cert.pem" ] || return 1
  k="$(openssl pkey -in "$dir/key.pem" -pubout 2>/dev/null)" || return 1
  c="$(openssl x509 -in "$dir/cert.pem" -noout -pubkey 2>/dev/null)" || return 1
  [ -n "$k" ] && [ "$k" = "$c" ]
}

_cert_time_ok() {
  local cert_file="$1" raw nb nb_epoch now_epoch
  openssl x509 -in "$cert_file" -noout -checkend 86400 >/dev/null 2>&1 || return 1
  raw="$(openssl x509 -in "$cert_file" -noout -startdate 2>/dev/null)" || return 1
  nb="${raw#notBefore=}"
  [[ "$nb" =~ [A-Za-z0-9] ]] || return 1
  [[ "$nb" != "$raw" ]] || return 1
  nb_epoch="$(LC_ALL=C date -u -d "$nb" +%s 2>/dev/null)" || return 1
  now_epoch="$(date -u +%s 2>/dev/null)" || return 1
  [[ "$nb_epoch" =~ ^[0-9]+$ ]] || return 1
  [[ "$now_epoch" =~ ^[0-9]+$ ]] || return 1
  (( nb_epoch <= now_epoch + 300 )) || return 1
}

_fp() {
  openssl x509 -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2 | tr -d ':' | tr 'A-F' 'a-f'
}

if [ "${1:-health}" = "fetch" ]; then
  umask 0077
  FETCH_TMP=""
  # shellcheck disable=SC2329  # invoked via trap EXIT
  cleanup_fetch() {
    if [ -n "${FETCH_TMP:-}" ]; then
      assert_fixture_dir "$FETCH_TMP"
      rm -rf "$FETCH_TMP" 2>/dev/null || true
    fi
  }
  trap cleanup_fetch EXIT

  die() {
    local code="$1" rc_tmp=""
    if [ -d "$RUN_DIR" ] && [ ! -L "$RUN_DIR" ] && [ ! -L "$RUN_DIR/fetch.rc" ]; then
      assert_fixture_dir "$RUN_DIR"
      rc_tmp="$(mktemp "$RUN_DIR/.fetch.rc.XXXXXX" 2>/dev/null || true)"
      if [ -n "$rc_tmp" ]; then
        assert_fixture_dir "$rc_tmp"
        if chmod 0600 "$rc_tmp" 2>/dev/null && printf '%s\n' "$code" > "$rc_tmp" 2>/dev/null \
           && mv -f "$rc_tmp" "$RUN_DIR/fetch.rc" 2>/dev/null; then
          rc_tmp=""
        else
          rm -f "$rc_tmp" 2>/dev/null || true
        fi
      fi
    fi
    if [ ! -L "$RUN_DIR" ] && [ ! -L "$RUN_DIR/key.pem" ] && [ ! -L "$RUN_DIR/cert.pem" ] \
       && _pubkey_match "$RUN_DIR" && _cert_time_ok "$RUN_DIR/cert.pem"; then
      chgrp "$STUNNEL_GROUP" "$RUN_DIR" 2>/dev/null || true
      chmod 0750 "$RUN_DIR" 2>/dev/null || true
      chown "${STUNNEL_OWNER}:${STUNNEL_GROUP}" "$RUN_DIR/key.pem" 2>/dev/null || true
      chmod 0640 "$RUN_DIR/key.pem" 2>/dev/null || true
      chmod 0644 "$RUN_DIR/cert.pem" 2>/dev/null || true
      exit 0
    fi
    exit 1
  }

  assert_fixture_dir "$RUN_DIR"
  [ -d "$RUN_DIR" ] && [ ! -L "$RUN_DIR" ] || die 90
  if ! chgrp "$STUNNEL_GROUP" "$RUN_DIR" || ! chmod 0750 "$RUN_DIR"; then die 91; fi

  FETCH_TMP="$(mktemp -d -p "$RUN_DIR")" || die 92
  assert_fixture_dir "$FETCH_TMP"
  : "${HOME:=/root}"
  export HOME
  export DOPPLER_CONFIG_DIR="$FETCH_TMP/.doppler"
  if ! mkdir -p "$DOPPLER_CONFIG_DIR" || ! chmod 0700 "$DOPPLER_CONFIG_DIR"; then die 92; fi

  # Parse WEBHOOK_TLS_TOKEN (primary, #14081) with legacy DOPPLER_TOKEN fallback via sed; never source as root (#9639 F5).
  [ -f "$ENV_FILE" ] && [ -r "$ENV_FILE" ] && [ ! -L "$ENV_FILE" ] || die 90
  _tok="$(sed -n 's/^WEBHOOK_TLS_TOKEN=//p' "$ENV_FILE" 2>/dev/null | tail -n 1)"
  if [ -z "$_tok" ]; then
    _tok="$(sed -n 's/^DOPPLER_TOKEN=//p' "$ENV_FILE" 2>/dev/null | tail -n 1)"
  fi
  [ -n "$_tok" ] || die 90

  # Fixed words only: the CLI's stderr is matched here and never printed, so no secret or token can reach a log.
  _fetch_reason() {
    local rc="$1" err="${2,,}"
    case "$rc" in 124|137) printf 'timeout'; return ;; esac
    case "$err" in
      *"dial tcp: lookup "*) printf 'dns' ;;
      *"client.timeout"*|*"deadline exceeded"*|*"handshake timeout"*|*"i/o timeout"*) printf 'timeout' ;;
      *"x509:"*|*"tls: "*) printf 'tls' ;;
      *"invalid service token"*|*"invalid auth token"*|*unauthorized*|*"does not have access"*) printf 'auth' ;;
      *"dial tcp "*|*"read tcp "*|*": eof"*) printf 'network' ;;
      *) printf 'other' ;;
    esac
  }

  # #14797: a daemon restart can close the DNS resolver for a few seconds, and one failed read latched fetch.rc until
  # the next restart. Both reads share ONE retry budget: at most 2 + 3 attempts of 12s (10s limit + 2s kill) plus
  # 2+4+8s of sleep = 74s, under the unit's TimeoutStartSec=90. If systemd killed this fetch instead, die() would not
  # run: no tmpfs fallback, and fetch.rc would keep the previous start's value (RuntimeDirectoryPreserve=restart).
  # Changing a number here means re-checking that sum (webhook-tls.test.sh T3b3).
  # The CLI's own 5 attempts and 10s request limit are lowered: with the defaults, timeout kills a refused or hanging
  # read before the CLI prints its error, and every such failure would be logged as reason=timeout.
  # Log rows say item=, not secret=: Vector redacts the value of any secret= field. The 2s limit on logger keeps a
  # stalled journal from holding up die() (at most 4s more, for two rows).
  _RETRY_DELAYS=(2 4 8)
  _retries_used=0
  _doppler_get() {
    local key_name="$1" out_file="$2" attempts=0 rc err reason=""
    assert_fixture_dir "$out_file"
    while :; do
      attempts=$((attempts + 1))
      rc=0
      # stderr goes to $err, the secret value goes only to the file.
      err="$(DOPPLER_TOKEN="$_tok" \
        timeout -k 2 10 doppler secrets get "$key_name" \
          --project soleur-webhook-tls --config prd --plain --raw \
          --attempts 1 --timeout 8s 2>&1 >"$out_file")" || rc=$?
      if [ "$rc" -eq 0 ]; then
        # A recovery is logged too: it is the only trace that the retry was needed, and why.
        [ "$attempts" -eq 1 ] || timeout 2 logger -p user.notice -t "$LOG_TAG" \
          "SOLEUR_WEBHOOK_TLS_FETCH_RECOVERED item=$key_name attempts=$attempts reason=$reason" || true
        return 0
      fi
      reason="$(_fetch_reason "$rc" "$err")"
      [ "$_retries_used" -lt "${#_RETRY_DELAYS[@]}" ] || break
      sleep "${_RETRY_DELAYS[$_retries_used]}"
      _retries_used=$((_retries_used + 1))
    done
    timeout 2 logger -p user.warning -t "$LOG_TAG" \
      "SOLEUR_WEBHOOK_TLS_FETCH_FAILED item=$key_name attempts=$attempts rc=$rc reason=$reason" || true
    return 1
  }

  _doppler_get WEBHOOK_TLS_KEY "$FETCH_TMP/key.pem" || die 93
  _doppler_get WEBHOOK_TLS_CERT "$FETCH_TMP/cert.pem" || die 94
  _pubkey_match "$FETCH_TMP" || die 95
  _cert_time_ok "$FETCH_TMP/cert.pem" || die 95

  _install_pair() {
    assert_fixture_dir "$FETCH_TMP"
    assert_fixture_dir "$RUN_DIR"
    chown "${STUNNEL_OWNER}:${STUNNEL_GROUP}" "$FETCH_TMP/key.pem" \
      && chmod 0640 "$FETCH_TMP/key.pem" \
      && chmod 0644 "$FETCH_TMP/cert.pem" \
      && printf '0\n' > "$FETCH_TMP/fetch.rc" \
      && chmod 0600 "$FETCH_TMP/fetch.rc" \
      && mv -f "$FETCH_TMP/key.pem" "$RUN_DIR/key.pem" \
      && mv -f "$FETCH_TMP/cert.pem" "$RUN_DIR/cert.pem" \
      && mv -f "$FETCH_TMP/fetch.rc" "$RUN_DIR/fetch.rc" || return 1
  }

  _install_pair || die 96
  exit 0
fi

# Default mode: health probe (never reads /etc/default/webhook-tls-doppler).
BIND_IP="$(sed -n 's/^[[:space:]]*accept[[:space:]]*=[[:space:]]*\([^:[:space:]]*\):9443.*/\1/p' "$CONF_FILE" 2>/dev/null | head -n 1 || true)"

st="$(systemctl is-active "$UNIT" 2>/dev/null || true)"
[ -n "$st" ] || st=unknown
nr="$(systemctl show -p NRestarts --value "$UNIT" 2>/dev/null || true)"
[ -n "$nr" ] || nr=unknown
rc="$(cat "$RUN_DIR/fetch.rc" 2>/dev/null || true)"
[ -n "$rc" ] || rc=unknown

b="$(ss -ltnH 'sport = :9443' 2>/dev/null | awk '{print $4}' | head -n 1 || true)"
l=0
if [ -n "$BIND_IP" ] && [ "$b" = "${BIND_IP}:9443" ]; then
  l=1
fi

cs="missing"
nd="-1"
if [ -r "$RUN_DIR/cert.pem" ]; then
  cs="$(_fp < "$RUN_DIR/cert.pem" || true)"
  [ -n "$cs" ] || cs="unreadable"
  _enddate="$(openssl x509 -noout -enddate < "$RUN_DIR/cert.pem" 2>/dev/null | cut -d= -f2 || true)"
  if [ -n "$_enddate" ]; then
    _end_epoch="$(date -d "$_enddate" +%s 2>/dev/null || true)"
    _now_epoch="$(date +%s 2>/dev/null || true)"
    if [[ "$_end_epoch" =~ ^[0-9]+$ ]] && [[ "$_now_epoch" =~ ^[0-9]+$ ]]; then
      nd=$(( (_end_epoch - _now_epoch) / 86400 ))
    fi
  fi
fi

sv="none"
tls13_ok=0
tls12_refused=0
if [ "$l" = 1 ] && [ -n "$BIND_IP" ] && [ -r "$CA_FILE" ]; then
  _sclient_out=""
  _sclient_rc=0
  _sclient_out="$(timeout -k 3 8 openssl s_client -connect "${BIND_IP}:9443" -tls1_3 \
    -CAfile "$CA_FILE" -verify_return_error -verify_ip "$BIND_IP" </dev/null 2>/dev/null)" || _sclient_rc=$?
  if [ "$_sclient_rc" -eq 0 ]; then
    sv="$(printf '%s\n' "$_sclient_out" | _fp || true)"
    if [ -n "$sv" ]; then
      tls13_ok=1
    else
      sv="none"
    fi
  fi

  # Only grade TLS 1.2 refusal when the listener is live and TLS 1.3 succeeded (avoid false pass on a dead listener).
  if [ "$tls13_ok" = 1 ]; then
    _tls12_rc=0
    timeout -k 3 8 openssl s_client -connect "${BIND_IP}:9443" -tls1_2 \
      -CAfile "$CA_FILE" -verify_return_error -verify_ip "$BIND_IP" </dev/null >/dev/null 2>&1 || _tls12_rc=$?
    if [ "$_tls12_rc" -ne 0 ]; then
      tls12_refused=1
    fi

    # Self-session exchange (#13782 D12): the two probes above send no application data, so stunnel logs
    # their close as 0/0 bytes, which never counts as a completed session. One request over the verified
    # TLS 1.3 path gives self_sessions its expected > 0 baseline (the parser self-check). Result ignored.
    # It is a malformed request line: Go net/http answers 400 and closes before any handler or middleware
    # runs, so `webhook -verbose` logs nothing and Vector ships no row. Bytes flow both ways, so the session
    # counts. Budget: TLS probes 29s (11+11+7) + journal read 11s + two systemctl calls with no timeout
    # wrapper (sd-bus default 25s each) + typically a few seconds of ss/openssl/awk over <= 20000 lines/logger
    # = ~100s, under the unit's TimeoutStartSec=120 and well under the 300s period.
    printf 'X\r\n\r\n' | timeout -k 2 5 openssl s_client -connect "${BIND_IP}:9443" -tls1_3 \
      -CAfile "$CA_FILE" -verify_return_error -verify_ip "$BIND_IP" -quiet >/dev/null 2>&1 || true
  fi
fi

# Completed TLS sessions per peer over the trailing 16 minutes (#13782 D12, read from the terminator's journal):
# about three timer periods, so overlapping rows count the same session again and counts never add up across
# rows. -n 20000 bounds the read; a truncated read drops the oldest lines and can only undercount: strict for
# presence checks, lenient for peer_sessions=none (not expected on a private bind).
# A session counts only when ONE stunnel connection id logs both `accepted connection from <peer>` and
# `Connection <closed|reset|reset/closed|closed/reset>: N byte(s) sent to TLS|SSL, M byte(s) sent to socket`
# with N > 0 and M > 0: stunnel logs the accept BEFORE the handshake, so a cert-rejecting client is accepted
# and then closes at 0 bytes. Ids restart with stunnel, so a startup line opens a new epoch and ids are never
# joined across it. A SIGHUP reload also logs `Configuration successful` and would over-split (undercount
# only); nothing reloads stunnel today (no ExecReload; the installer restarts it). A late duplicate startup
# line between a session's syslog and stderr copies can split it in two (n inflated by one, only for a
# session that ends within moments of a stunnel start); it never creates presence for a peer that sent
# nothing. The bind IP and loopback count as self; every other peer is listed (holder membership is
# asserted at query time, never here, since this file is in webhook_tls_install files_hash).
_wtls_sessions() {
  awk -v self_ip="$1" '
    function peer_ip(tok) {
      sub(/:$/, "", tok)
      if (tok ~ /^\[/) { sub(/^\[/, "", tok); sub(/\].*$/, "", tok) } else { sub(/:[0-9]+$/, "", tok) }
      sub(/^::[fF][fF][fF][fF]:/, "", tok)
      return tok
    }
    /^Start(ing|ed) / || /Configuration successful/ || /LOG[0-7]\[ui\]: stunnel [0-9]/ { epoch++; next }
    {
      if (!match($0, /LOG[0-7]\[[0-9]+\]: /)) next
      id = epoch SUBSEP substr($0, RSTART + 5, RLENGTH - 8)
      rest = substr($0, RSTART + RLENGTH)
      if (match(rest, /^Service \[[A-Za-z0-9_.-]+\] accepted connection from /)) {
        split(substr(rest, RSTART + RLENGTH), f, " ")
        ip = peer_ip(f[1])
        # First accept wins. Defensive only: the default sequential stunnel log ids are assumed unique within a
        # stunnel process (no row pins this guard).
        if (ip ~ /^[0-9A-Fa-f:.]+$/ && !(id in peer)) peer[id] = ip
        next
      }
      if (match(rest, /^Connection (closed|reset|reset\/closed|closed\/reset): [0-9]+ byte[(]s[)] sent to (TLS|SSL), [0-9]+ byte[(]s[)] sent to socket/)) {
        split(rest, f, " ")
        if (f[3] + 0 > 0 && f[8] + 0 > 0) done[id] = 1
      }
    }
    END {
      selfn = 0
      for (id in done) {
        if (!(id in peer)) continue
        ip = peer[id]
        if (ip == self_ip || ip ~ /^127\./ || ip == "::1") selfn++
        else cnt[ip]++
      }
      print "self " selfn
      for (ip in cnt) print "peer " ip ":" cnt[ip]
    }'
}

# A journal read failure renders err in both fields, never none / 0.
peer_sessions="err"
self_sessions="err"
_jrc=0
_jout="$(timeout -k 3 8 journalctl -u "${UNIT}.service" --since "-16min" -n 20000 -o cat --no-pager -q 2>/dev/null)" || _jrc=$?
if [ "$_jrc" -eq 0 ]; then
  _arc=0
  _sess="$(printf '%s\n' "$_jout" | _wtls_sessions "$BIND_IP")" || _arc=$?
  _self="$(printf '%s\n' "$_sess" | sed -n 's/^self //p')"
  if [ "$_arc" -eq 0 ] && [[ "$_self" =~ ^[0-9]+$ ]]; then
    _prc=0
    _peers="$(printf '%s\n' "$_sess" | sed -n 's/^peer //p' | LC_ALL=C sort | paste -sd, -)" || _prc=$?
    if [ "$_prc" -eq 0 ]; then
      self_sessions="$_self"
      peer_sessions="${_peers:-none}"
    fi
  fi
fi

logger -t "$LOG_TAG" "SOLEUR_WEBHOOK_TLS_HEALTH unit=$st nrestarts=$nr fetch_rc=$rc bind=${b:-none} listener=$l tls13_ok=$tls13_ok tls12_refused=$tls12_refused served_sha256=$sv cert_sha256=$cs notafter_days=$nd peer_sessions=$peer_sessions self_sessions=$self_sessions"

r=""
add_reason() {
  if [ -z "$r" ]; then r="$1"; else r="${r},$1"; fi
}
if [ -z "$BIND_IP" ]; then
  add_reason "bind_ip_missing"
fi
if [ ! -r "$CA_FILE" ]; then
  add_reason "ca_missing"
fi
if [ "$l" != 1 ] || [ "$st" != "active" ]; then
  add_reason "listener_down"
fi
if [ "$rc" != "0" ]; then
  add_reason "fetch_failed"
fi
if [ "$l" = 1 ] && [ -r "$CA_FILE" ] && [ "$tls13_ok" != 1 ]; then
  add_reason "tls13_fail"
fi
if [ "$l" = 1 ] && [ "$tls13_ok" = 1 ] && [ "$tls12_refused" != 1 ]; then
  add_reason "tls12_accepted"
fi
if [ "$l" = 1 ] && [ "$tls13_ok" = 1 ] && [ "$sv" != "none" ] && [ "$sv" != "$cs" ]; then
  add_reason "cert_mismatch"
fi
if [ ! -r "$RUN_DIR/cert.pem" ] || [ "$cs" = "missing" ] || [ "$cs" = "unreadable" ]; then
  add_reason "cert_missing"
elif ! [[ "$nd" =~ ^-?[0-9]+$ ]] || [ "$nd" -lt 90 ]; then
  add_reason "cert_expiring"
fi

if [ -n "$r" ]; then
  emit_refusal "SOLEUR_WEBHOOK_TLS_REFUSED reason=$r unit=$st fetch_rc=$rc nrestarts=$nr listener=$l tls13_ok=$tls13_ok tls12_refused=$tls12_refused notafter_days=$nd"
fi
