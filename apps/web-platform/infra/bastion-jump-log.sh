#!/usr/bin/env bash
# bastion-jump-log.sh (#12867 J-log): posts soleur-jump logins, failed logins and new jump connections from the
# journal to the bastion's Logs source as SOLEUR_BASTION_JUMP lines. Contract: bastion-jump-log.test.sh's header.
# Seams only under BJL_TEST=1.
set -uo pipefail
case "$-" in
  *x*) printf 'bastion-jump-log: refusing to run under xtrace: it would print the ingest token\n' >&2; exit 78 ;;
esac
umask 077
unset LOGS_TOKEN LOGS_INGEST_URL

export LC_ALL=C
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

ENV_FILE=/etc/soleur/bastion-kernel-marker.env
STATE_DIR=/var/lib/bastion-jump-log
NFT_CONF=/etc/soleur/bastion-nftables.conf
BOOT_ID_FILE=/proc/sys/kernel/random/boot_id
BUDGET_S=30
MAX_POSTS=50
if [[ "${BJL_TEST:-}" == 1 ]]; then
  if [[ -n "${BJL_STUB_BIN_DIR:-}" && -d "${BJL_STUB_BIN_DIR}" ]]; then PATH="${BJL_STUB_BIN_DIR}:${PATH}"; fi
  ENV_FILE="${BJL_ENV_FILE:-$ENV_FILE}"
  STATE_DIR="${BJL_STATE_DIR:-$STATE_DIR}"
  NFT_CONF="${BJL_NFT_CONF:-$NFT_CONF}"
  BOOT_ID_FILE="${BJL_BOOT_ID_FILE:-$BOOT_ID_FILE}"
  if [[ "${BJL_BUDGET_S:-}" =~ ^([1-9]|[12][0-9]|30)$ ]]; then BUDGET_S="$BJL_BUDGET_S"; fi
fi

if [[ $# -ne 0 ]]; then
  printf 'usage: bastion-jump-log.sh (no arguments)\n' >&2
  exit 64
fi

IP4='[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}'
HEAD='^SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=[0-9]{1,20} event='
GRAMMAR_START="${HEAD}start cursor=(fresh|resumed)\$"
GRAMMAR_ACCEPT="${HEAD}accept src=${IP4} key_fp=SHA256:[A-Za-z0-9+/]{43} pid=[0-9]{1,10}\$"
GRAMMAR_FAILED="${HEAD}failed reason=(publickey|invalid_user|not_allowed|preauth) src=(unparsed|${IP4})\$"
GRAMMAR_OPEN="${HEAD}open dst=(other|${IP4}):22\$"
GRAMMAR_DENIED="${HEAD}denied src=(unparsed|${IP4}) dst=(other|${IP4})\$"
GRAMMAR_REFUSED="${HEAD}refused unit=(ssh|kernel|unknown)\$"
GRAMMAR_GAP="${HEAD}gap since=(unknown|[0-9]{1,20})\$"
GRAMMAR_ALIVE="${HEAD}alive\$"
grammar_ok() { # <line>: 0 when exactly one kind's grammar admits it
  local re n=0
  for re in "$GRAMMAR_START" "$GRAMMAR_ACCEPT" "$GRAMMAR_FAILED" "$GRAMMAR_OPEN" "$GRAMMAR_DENIED" "$GRAMMAR_REFUSED" "$GRAMMAR_GAP" "$GRAMMAR_ALIVE"; do
    [[ "$1" =~ $re ]] && n=$((n + 1))
  done
  [[ "$n" -eq 1 ]]
}
if [[ "${BJL_TEST:-}" == 1 && -n "${BJL_CHECK_LINE:-}" ]]; then grammar_ok "$BJL_CHECK_LINE" && exit 0; exit 65; fi

if [[ ! -r "$ENV_FILE" ]]; then
  printf 'bastion-jump-log: env file unreadable\n' >&2
  exit 78
fi
mapfile -t toks < <(sed -n 's/^LOGS_TOKEN=//p' "$ENV_FILE" 2>/dev/null)
mapfile -t urls < <(sed -n 's/^LOGS_INGEST_URL=//p' "$ENV_FILE" 2>/dev/null)
LOGS_TOKEN="${toks[0]:-}"
LOGS_INGEST_URL="${urls[0]:-}"
ntoks="${#toks[@]}"
unset toks
if [[ "${#urls[@]}" -ne 1 ]] || ! [[ "$LOGS_INGEST_URL" =~ ^https://s[0-9]+\.[a-z0-9-]+\.betterstackdata\.com/$ ]]; then
  printf 'bastion-jump-log: LOGS_INGEST_URL is missing, repeated or malformed\n' >&2
  exit 78
fi
if [[ "$ntoks" -ne 1 ]] || ! [[ "$LOGS_TOKEN" =~ ^[A-Za-z0-9]+$ ]]; then
  printf 'bastion-jump-log: LOGS_TOKEN is missing, repeated or malformed\n' >&2
  exit 78
fi

boot=""
{ read -r boot < "$BOOT_ID_FILE"; } 2>/dev/null
boot="${boot//-/}"
if ! [[ "$boot" =~ ^[0-9a-f]{32}$ ]]; then
  printf 'bastion-jump-log: boot id unreadable\n' >&2
  exit 78
fi

jrow="$(grep -E '^[[:space:]]*add rule inet soleur_bastion output meta skuid soleur-jump ip daddr \{ [0-9., ]+ \} tcp dport 22 accept ' "$NFT_CONF" 2>/dev/null)"
JUMP_SET=" "
if [[ "$(printf '%s\n' "$jrow" | grep -c .)" -eq 1 ]]; then
  members="${jrow#*\{ }"; members="${members%% \}*}"
  for m in ${members//,/ }; do
    if [[ "$m" =~ ^${IP4}$ ]]; then JUMP_SET+="$m "; else JUMP_SET=" "; break; fi
  done
fi
if [[ "$JUMP_SET" == " " ]]; then
  printf 'bastion-jump-log: the jump set is unreadable from %s\n' "$NFT_CONF" >&2
  exit 78
fi
member_or_other() { # <ip>
  if [[ "$JUMP_SET" == *" $1 "* ]]; then printf '%s' "$1"; else printf 'other'; fi
}

if [[ ! -d "$STATE_DIR" || ! -w "$STATE_DIR" ]]; then
  printf 'bastion-jump-log: state dir %s is not a writable directory\n' "$STATE_DIR" >&2
  exit 78
fi
save() { # <name> <value>
  printf '%s\n' "$2" > "$STATE_DIR/.$1.tmp" && mv -f "$STATE_DIR/.$1.tmp" "$STATE_DIR/$1"
}
read_state() { # <name>
  local v=""
  { read -r v < "$STATE_DIR/$1"; } 2>/dev/null
  printf '%s' "$v"
}
now_us() {
  local t
  t="$(date +%s%6N 2>/dev/null)"
  [[ "$t" =~ ^[0-9]{1,20}$ ]] || t=0
  printf '%s' "$t"
}
head_of() { printf 'SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=%s ts=%s event=' "$boot" "$1"; }

POSTS=0
post() { # <line>: 0 delivered, 75 not delivered, 65 refused by the grammar (nothing printed or posted)
  local line="$1" body code rc
  grammar_ok "$line" || return 65
  printf '%s\n' "$line"
  POSTS=$((POSTS + 1))
  body="$(printf '{"message":"%s"}' "$line")"
  rc=0
  code="$(curl --disable --noproxy '*' --proto =https --tlsv1.2 -sS --max-time 20 \
    -H 'Content-Type: application/json' --data-binary "$body" -o /dev/null -w '%{http_code}' \
    -K - "$LOGS_INGEST_URL" 2>/dev/null < <(printf 'header = "Authorization: Bearer %s"\n' "$LOGS_TOKEN"))" || rc=$?
  [[ "$code" =~ ^[0-9]{3}$ ]] || code=000
  case "$code" in
    2[0-9][0-9]) if [[ "$rc" -eq 0 ]]; then save last_post "$EPOCHSECONDS" || :; return 0; fi ;;
  esac
  printf 'bastion-jump-log: ingest http=%s\n' "$code" >&2
  return 75
}
post_or_die() {
  local prc=0
  post "$1" || prc=$?
  if [[ "$prc" -eq 65 ]]; then
    printf 'bastion-jump-log: a built line failed its grammar\n' >&2
    exit 65
  fi
  [[ "$prc" -eq 0 ]] || exit 75
  if [[ -n "$2" ]]; then
    save cursor "$2" || { printf 'bastion-jump-log: cursor write failed\n' >&2; exit 78; }
  fi
}

STARTED="$SECONDS"
CURSOR_RE='^s=[0-9a-f]{32};i=[0-9a-f]{1,16};b=[0-9a-f]{32};m=[0-9a-f]{1,16};t=[0-9a-f]{1,16};x=[0-9a-f]{1,16}$'

stored="$(read_state cursor)"
if [[ "$(read_state boot_id)" != "$boot" ]]; then
  mode=fresh
  [[ -n "$stored" ]] && mode=resumed
  post_or_die "$(head_of "$(now_us)")start cursor=$mode" ""
  save boot_id "$boot" || { printf 'bastion-jump-log: boot id write failed\n' >&2; exit 78; }
fi

after=""
if [[ -n "$stored" ]]; then
  found=""
  if [[ "$stored" =~ $CURSOR_RE ]]; then
    found="$(timeout 5 journalctl --cursor="$stored" -o export --no-pager --output-fields=__CURSOR 2>/dev/null | sed -n '1{s/^__CURSOR=//p;q}')"
  fi
  if [[ "$found" == "$stored" ]]; then
    after="$stored"
  else
    since=unknown
    t_re=';t=([0-9a-f]{1,15});'
    if [[ "$stored" =~ $t_re ]]; then since="$((16#${BASH_REMATCH[1]}))"; fi
    post_or_die "$(head_of "$(now_us)")gap since=$since" ""
    save cursor "" || { printf 'bastion-jump-log: cursor write failed\n' >&2; exit 78; }
  fi
fi

JOURNAL="$(mktemp "${TMPDIR:-/tmp}/bastion-jump-log.XXXXXXXX")" || { printf 'bastion-jump-log: mktemp failed\n' >&2; exit 78; }
trap 'rm -f "$JOURNAL"' EXIT
FIELDS='__CURSOR,__REALTIME_TIMESTAMP,_TRANSPORT,_SYSTEMD_UNIT,_PID,MESSAGE'
args=(_SYSTEMD_UNIT=ssh.service + _TRANSPORT=kernel -o export --no-pager "--output-fields=$FIELDS")
[[ -n "$after" ]] && args+=(--after-cursor="$after")
timeout 5 journalctl "${args[@]}" 2>/dev/null | head -c 8388608 > "$JOURNAL"
jrc=("${PIPESTATUS[@]}")
case "${jrc[0]}" in
  0|124|141) : ;;
  *) printf 'bastion-jump-log: journalctl exited %s\n' "${jrc[0]}" >&2; exit 75 ;;
esac

map_entry() {
  local h m="$E_MSG" ip='([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})'
  h="$(head_of "$E_TS")"
  if [[ "$E_TRANSPORT" == kernel ]]; then
    [[ "$m" == "soleur-jump-open "* ]] || { printf skip; return; }
    if [[ "$m" =~ \ DPT=22\  ]] && [[ "$m" =~ \ DST=$ip\  ]]; then
      printf '%sopen dst=%s:22' "$h" "$(member_or_other "${BASH_REMATCH[1]}")"
    else
      printf '%srefused unit=kernel' "$h"
    fi
    return
  fi
  [[ "$E_UNIT" == ssh.service ]] || { printf skip; return; }
  case "$m" in
    "Accepted "*)
      if [[ "$m" =~ ^Accepted\ publickey\ for\ soleur-jump\ from\ $ip\ port\ [0-9]{1,5}\ ssh2:\ ED25519\ (SHA256:[A-Za-z0-9+/]{43})$ ]]; then
        printf '%saccept src=%s key_fp=%s pid=%s' "$h" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$E_PID"
      else
        printf '%srefused unit=ssh' "$h"
      fi ;;
    "Connection closed by authenticating user "*)
      failed_line "$h" publickey "$m" ' port [0-9]{1,5} \[preauth\]$' ;;
    "Connection closed by invalid user "*) printf skip ;;
    "Invalid user "*)
      failed_line "$h" invalid_user "$m" ' port [0-9]{1,5}$' ;;
    "User "*" not allowed because not listed in AllowUsers")
      failed_line "$h" not_allowed "$m" ' not allowed because not listed in AllowUsers$' ;;
    "Connection closed by "*" [preauth]" | "Connection reset by "*)
      if [[ "$m" =~ ^Connection\ (closed|reset)\ by\ $ip\ port\ [0-9]{1,5}(\ \[preauth\])?$ ]]; then
        printf '%sfailed reason=preauth src=%s' "$h" "${BASH_REMATCH[2]}"
      else
        printf '%sfailed reason=preauth src=unparsed' "$h"
      fi ;;
    "Received request from "*", but the request was denied.")
      if [[ "$m" =~ ^Received\ request\ from\ $ip\ port\ [0-9]{1,5}\ to\ connect\ to\ host\ (.*)\ port\ ([0-9]{1,5}),\ but\ the\ request\ was\ denied\.$ ]]; then
        local src="${BASH_REMATCH[1]}" host="${BASH_REMATCH[2]}" port="${BASH_REMATCH[3]}" dst=other
        if [[ "$port" == 22 && "$host" =~ ^${IP4}$ ]]; then dst="$(member_or_other "$host")"; fi
        printf '%sdenied src=%s dst=%s' "$h" "$src" "$dst"
      else
        printf '%sdenied src=unparsed dst=other' "$h"
      fi ;;
    *) printf skip ;;
  esac
}
failed_line() {
  local re="(^| from | )([0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3})$4"
  if [[ "$3" =~ $re ]]; then
    printf '%sfailed reason=%s src=%s' "$1" "$2" "${BASH_REMATCH[2]}"
  else
    printf '%sfailed reason=%s src=unparsed' "$1" "$2"
  fi
}

refused_seen=0
last_ok=""
reset_entry() { E_CURSOR=""; E_TS=""; E_TRANSPORT=""; E_UNIT=""; E_PID=""; E_MSG=""; E_BINARY=0; }
reset_entry
handle_entry() { # 0 continue, 1 stop at the budget (pass the skipped entries), 2 stop after a binary entry
  [[ -n "$E_CURSOR" ]] || return 0
  [[ "$E_TS" =~ ^[0-9]{1,20}$ ]] || E_TS="$(now_us)"
  [[ "$E_PID" =~ ^[0-9]{1,10}$ ]] || E_PID=0
  if (( POSTS >= MAX_POSTS || SECONDS - STARTED >= BUDGET_S )); then return 1; fi
  local line unit=unknown
  if [[ "$E_BINARY" -eq 1 ]]; then
    [[ "$E_TRANSPORT" == kernel ]] && unit=kernel
    [[ "$E_TRANSPORT" != kernel && "$E_UNIT" == ssh.service ]] && unit=ssh
    post_or_die "$(head_of "$E_TS")refused unit=$unit" "$E_CURSOR"
    refused_seen=1
    return 2
  fi
  line="$(map_entry)"
  if [[ "$line" == skip ]]; then last_ok="$E_CURSOR"; return 0; fi
  if ! grammar_ok "$line"; then
    [[ "$E_TRANSPORT" == kernel ]] && unit=kernel || unit=ssh
    line="$(head_of "$E_TS")refused unit=$unit"
  fi
  [[ "$line" == *" event=refused unit="* ]] && refused_seen=1
  post_or_die "$line" "$E_CURSOR"
  last_ok=""
  return 0
}
walk=0
while IFS= read -r l || [[ -n "$l" ]]; do
  if [[ -z "$l" ]]; then
    handle_entry || { walk=$?; break; }
    reset_entry
    continue
  fi
  case "$l" in
    __CURSOR=*) E_CURSOR="${l#__CURSOR=}" ;;
    __REALTIME_TIMESTAMP=*) E_TS="${l#__REALTIME_TIMESTAMP=}" ;;
    _TRANSPORT=*) E_TRANSPORT="${l#_TRANSPORT=}" ;;
    _SYSTEMD_UNIT=*) E_UNIT="${l#_SYSTEMD_UNIT=}" ;;
    _PID=*) E_PID="${l#_PID=}" ;;
    MESSAGE=*) E_MSG="${l#MESSAGE=}" ;;
    *=*) : ;;
    *)
      E_BINARY=1
      if ! [[ "$E_CURSOR" =~ $CURSOR_RE ]]; then
        printf 'bastion-jump-log: a binary field in an entry with no cursor\n' >&2
        exit 65
      fi
      handle_entry
      walk=$?
      break ;;
  esac
done < "$JOURNAL"
if [[ "$walk" -ne 2 && -n "$last_ok" ]]; then
  save cursor "$last_ok" || { printf 'bastion-jump-log: cursor write failed\n' >&2; exit 78; }
fi
last="$(read_state last_post)"
[[ "$last" =~ ^[0-9]{1,12}$ ]] || last=0
if (( EPOCHSECONDS - last >= 3600 )); then post_or_die "$(head_of "$(now_us)")alive" ""; fi
if [[ "$refused_seen" -eq 1 ]]; then
  printf 'bastion-jump-log: refused a line it could not admit (posted as event=refused)\n' >&2
  exit 65
fi
exit 0
