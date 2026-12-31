#!/usr/bin/env bash
# r2-state-pair.sh -- step O1 of #14331: replace the live Tier-B Terraform state key pair with a new one.
#   retain  copies the live pair to OLD_TF_STATE_AWS_* in the staging config, so that it can be put back;
#   canary  proves what a staged pair can and cannot reach in R2, with one scratch key per bucket;
#   flip    writes a staged pair (new, or the retained old one) over the live pair in prd.
# `--help` prints the launch shape. Suite: plugins/soleur/test/r2-state-pair.test.sh (one mutation row
# per safety check). Sibling: scripts/r2-state-move.sh, whose request shape and prologue this file copies.
#
# THE TRAP THIS FILE GUARDS AGAINST. The staging config is a branch of prd: a name it does not set itself
# resolves to prd's value, with no sign that it did. The staged prefix checks and `inherited-live` are
# there for that.
#
# THE SECOND TRAP. Doppler does not document whether an upload keeps the names the file does not hold. If
# it replaced the config, a flip would leave prd with the state pair and nothing else. retain meets that
# case in the staging config first, but proves nothing about prd: flip lists prd's names before and after
# its own upload.
#
# Rules this file keeps:
#   * a pair reaches curl only as `user = "<id>:<secret>"` on -K /dev/fd/N, and Doppler only as JSON on
#     stdin (the CLI takes a path, so /dev/stdin); never argv, never a file;
#   * every line goes through `say`, which refuses a line that holds a piece of a loaded credential;
#   * every PUT and DELETE goes through r2_write, which checks the bucket and the scratch key first. R2
#     keeps no versions, so a wrong delete is final;
#   * a 403 is `refused` only after a 200 of the same pair in this run and with a fresh Date.
#
# The prologue is scripts/r2-state-move.sh's; its comments explain the shape (lint Rule A, #7797).
# shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
  *p*) ;;
  *) builtin printf '[FATAL] run only in the launch shape --help prints (/usr/bin/bash --noprofile --norc -p)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
esac
set -euo pipefail
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  printf '[FATAL] refusing to run with BASH_XTRACEFD set: this script handles a live credential (see #7797)\n' >&2
  exit 78
fi
if ((BASH_VERSINFO[0] < 5)); then
  printf '[FATAL] refusing to run under bash %s: this script needs bash >= 5.0 (EPOCHSECONDS)\n' "${BASH_VERSION:-unknown}" >&2
  exit 78
fi
ulimit -c 0

# --- constants ---------------------------------------------------------------------------------------
readonly SOLEUR_HOST="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com"
readonly PROJECT="soleur-infra-privileged"
readonly LIVE_CONFIG="prd"
readonly STAGING_CONFIG="prd_state_14331"
readonly PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"
readonly SHARED_BUCKET="soleur-terraform-state"
# Closed to both new pairs.
readonly -a CLOSED_BUCKETS=(
  "soleur-terraform-state-privileged"
  "soleur-workspaces-luks-header"
  "soleur-workspaces-luks-header-web"
  "soleur-cla-evidence"
)
# Name stems; each has _ACCESS_KEY_ID and _SECRET_ACCESS_KEY.
readonly TIER_B="TF_STATE_AWS" TIER_A="PR_READ_STATE_AWS" OLD="OLD_TF_STATE_AWS"
readonly LAUNCH="/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-pair.sh"
readonly CLOCK_SKEW_MAX=300
# The variables of scripts/r2-mint-receive.py's REDIRECT_ENV (the suite compares the two): each can send
# a pair to another host, and a readback through the same redirect would still agree.
readonly -a REDIRECT_ENV=(DOPPLER_API_HOST DOPPLER_DASHBOARD_HOST DOPPLER_NO_VERIFY_TLS
  DOPPLER_CONFIGURATION HTTPS_PROXY https_proxy ALL_PROXY all_proxy)

# --- output ------------------------------------------------------------------------------------------
# Pieces of every credential read so far; say refuses a line that holds one.
SECRETS=()
say() {
  local line="$*" s
  for s in "${SECRETS[@]}"; do [[ "$line" != *"$s"* ]] || { printf 'SOLEUR_OUTPUT_REFUSED\n' >&2; exit 78; }; done
  printf '%s\n' "$line"
}
# die <reason> <next step>
die() {
  say "refused reason=$1"
  say "next: $2"
  exit 1
}
usage_error() {
  say "error reason=usage"
  say "next: $LAUNCH --help"
  exit 2
}

read -r -d '' HELP_TEXT <<HELP || true
r2-state-pair.sh -- step O1 of #14331. Run from the repository root, with your own Doppler login:

  $LAUNCH <mode> [--print]

  retain --expect-live <8hex>
      copy the live pair to ${OLD}_* in $PROJECT/$STAGING_CONFIG
      last line: retained key_prefix=<8hex> digest=equal
  canary --pair new|tier-a --expect-key-prefix <8hex>
      prove the scope of the staged pair ${TIER_B}_* (new) or ${TIER_A}_* (tier-a)
      last line: canary-ok
  flip --from new|old --expect-live <8hex> --expect-staged <8hex>
      write the staged pair ${TIER_B}_* (new) or ${OLD}_* (old) over ${TIER_B}_* in $PROJECT/$LIVE_CONFIG
      last line: flipped key_prefix=<8hex> digest=equal

--print prints the planned steps and calls nothing. <8hex> is the first 8 characters of an access key id.
Exit codes: 0 done; 1 refused, with the next step on the last lines; 2 usage or a refused environment;
78 xtrace, a wrong launch shape, a refused test seam or a refused output line.
HELP

# --- arguments ---------------------------------------------------------------------------------------
LC_ALL=C
MODE="${1:-}"
case "$MODE" in
  -h | --help | help) printf '%s\n' "$HELP_TEXT"; exit 0 ;;
  retain | canary | flip) shift ;;
  *) usage_error ;;
esac
declare -A ARG=()
PRINT=0
while (($#)); do
  if [[ "$1" == --print ]]; then PRINT=1; shift; continue; fi
  (($# >= 2)) && [[ -z "${ARG[$1]:-}" ]] || usage_error
  case "$1" in
    --expect-live | --expect-staged | --expect-key-prefix) [[ "$2" =~ ^[0-9a-f]{8}$ ]] || usage_error ;;
    --pair) [[ "$2" == new || "$2" == tier-a ]] || usage_error ;;
    --from) [[ "$2" == new || "$2" == old ]] || usage_error ;;
    *) usage_error ;;
  esac
  ARG[$1]="$2"
  shift 2
done
case "$MODE" in
  retain) want=(--expect-live) ;;
  canary) want=(--pair --expect-key-prefix) ;;
  flip) want=(--from --expect-live --expect-staged) ;;
esac
((${#ARG[@]} == ${#want[@]})) || usage_error
for flag in "${want[@]}"; do [[ -n "${ARG[$flag]:-}" ]] || usage_error; done
unset want flag

# --- the plan ----------------------------------------------------------------------------------------
print_plan() {
  local b
  case "$MODE" in
    retain)
      say "plan: read ${TIER_B}_* from $PROJECT/$LIVE_CONFIG; refuse unless its prefix is ${ARG[--expect-live]}"
      say "plan: record the names in $PROJECT/$STAGING_CONFIG and digests of ${TIER_B}_* and ${TIER_A}_*"
      say "plan: refuse if ${OLD}_* already holds another pair"
      say "plan: upload ${OLD}_SECRET_ACCESS_KEY to $STAGING_CONFIG, then ${OLD}_ACCESS_KEY_ID"
      say "plan: read ${OLD}_* back and compare digests; stop if the second upload dropped the first one's name"
      say "plan: compare the record made before the upload" ;;
    canary)
      if [[ "${ARG[--pair]}" == new ]]; then b="$TIER_B"; else b="$TIER_A"; fi
      say "plan: read ${b}_* from $PROJECT/$STAGING_CONFIG; refuse unless its prefix is ${ARG[--expect-key-prefix]}"
      say "plan: list $PR_READABLE_BUCKET: want 200"
      if [[ "${ARG[--pair]}" == new ]]; then say "plan: list $SHARED_BUCKET: want 200"; else say "plan: list $SHARED_BUCKET: want 403"; fi
      for b in "${CLOSED_BUCKETS[@]}"; do say "plan: list $b: want 403"; done
      say "plan: ListBuckets: want 403"
      say "plan: stop here, before any write, if a check failed"
      if [[ "${ARG[--pair]}" == new ]]; then
        for b in "$PR_READABLE_BUCKET" "$SHARED_BUCKET"; do
          say "plan: create o1-canary-14331/<32 hex> in $b (If-None-Match: *) and read it back"
          say "plan: delete the scratch key in $b"
        done
      else
        say "plan: create a scratch key in $PR_READABLE_BUCKET: want 403"
      fi ;;
    flip)
      if [[ "${ARG[--from]}" == new ]]; then b="$TIER_B"; else b="$OLD"; fi
      say "plan: read ${TIER_B}_* from $PROJECT/$LIVE_CONFIG; refuse unless its prefix is ${ARG[--expect-live]}"
      say "plan: read ${b}_* from $PROJECT/$STAGING_CONFIG; refuse unless its prefix is ${ARG[--expect-staged]}"
      if [[ "${ARG[--from]}" == new ]]; then
        say "plan: refuse if either staged value is the live one; refuse unless ${OLD}_* equals the live pair"
      fi
      say "plan: list the names in $PROJECT/$LIVE_CONFIG (names only); refuse if the list is unreadable"
      say "plan: upload ${TIER_B}_ACCESS_KEY_ID and ${TIER_B}_SECRET_ACCESS_KEY to $LIVE_CONFIG in one call"
      say "plan: read both back and compare digests"
      say "plan: list the names in $LIVE_CONFIG again; refuse if one is missing or the list is unreadable" ;;
  esac
}
if ((PRINT)); then print_plan; exit 0; fi

# --- environment -------------------------------------------------------------------------------------
for v in "${REDIRECT_ENV[@]}"; do
  if [[ -n "${!v+x}" ]]; then
    say "refused reason=redirect-env name=$v"
    say "next: unset $v and run the same command again; it can send a key pair to another host"
    exit 2
  fi
done
T_CURL=/usr/bin/curl
T_DOPPLER="$(type -P doppler)" || T_DOPPLER=""
# The one test seam: honoured only for values that carry the fixture mark (read_value).
SEAM=0
if [[ -n "${R2_STATE_PAIR_TOOLDIR+x}" ]]; then
  SEAM=1
  T_CURL="$R2_STATE_PAIR_TOOLDIR/curl"
  T_DOPPLER="$R2_STATE_PAIR_TOOLDIR/doppler"
fi
if [[ "$T_DOPPLER" != /* || ! -x "$T_DOPPLER" || "$T_CURL" != /* || ! -x "$T_CURL" ]]; then
  say "error reason=tool-missing"
  say "next: install the Doppler CLI and curl (7.84 or later), then run the same command again"
  exit 2
fi
readonly T_CURL T_DOPPLER SEAM
# A constructed environment, as scripts/r2-mint-receive.py: Doppler's login and nothing else of the
# caller's. No other child sees even that: tool() and curl run under env -i.
while IFS= read -r v; do
  case "$v" in
    HOME | DOPPLER_TOKEN | DBUS_SESSION_BUS_ADDRESS | XDG_RUNTIME_DIR) ;;
    *) export -n "${v?}" ;;
  esac
done < <(compgen -e)
unset v
export PATH="${T_DOPPLER%/*}:/usr/bin:/bin"
tool() { /usr/bin/env -i PATH=/usr/bin:/bin "$@"; }

# --- Doppler -----------------------------------------------------------------------------------------
doppler_cli() { /usr/bin/timeout -k 5 60 "$T_DOPPLER" "$@"; }

# read_value <config> <name>: sets VAL. Returns 1 when the CLI fails, 2 when the value has not the R2
# shape. The CLI's own message is dropped.
VAL=""
read_value() {
  local re='^[0-9a-f]{32}$' from=8 i
  VAL="$(doppler_cli secrets get "$2" --plain --project "$PROJECT" --config "$1" 2>/dev/null)" || { VAL=""; return 1; }
  if [[ "$2" == *_SECRET_ACCESS_KEY ]]; then re='^[0-9a-f]{64}$' from=0; fi
  [[ "$VAL" =~ $re ]] || { VAL=""; return 2; }
  for ((i = from; i < ${#VAL}; i += 8)); do SECRETS+=("${VAL:i:8}"); done
  if ((SEAM)) && [[ "${VAL:8:12}" != f1c7f1c7f1c7 ]]; then
    say "error reason=test-seam"
    exit 78
  fi
}
# read_pair <config> <stem>: sets PAIR_ID and PAIR_SECRET, or refuses.
PAIR_ID="" PAIR_SECRET=""
read_pair() {
  local name rc
  for name in "$2_ACCESS_KEY_ID" "$2_SECRET_ACCESS_KEY"; do
    rc=0
    read_value "$1" "$name" || rc=$?
    case "$rc" in
      0) ;;
      1) die "unreadable name=$name config=$1" "check that your Doppler login reads $PROJECT/$1 and that $name is set there; nothing was written" ;;
      *) die "value-shape name=$name config=$1" "$name is not an R2 key value; store the pair again with scripts/r2-mint-receive.py; nothing was written" ;;
    esac
    if [[ "$name" == *_SECRET_ACCESS_KEY ]]; then PAIR_SECRET="$VAL"; else PAIR_ID="$VAL"; fi
  done
}
# upload <config> <json>: one `doppler secrets upload` from stdin. The CLI prints the config's secrets on
# stdout, so both streams are dropped. Its exit code is only a hint: every caller reads back.
upload() {
  doppler_cli secrets upload /dev/stdin --project "$PROJECT" --config "$1" --silent < <(printf '%s' "$2") >/dev/null 2>&1
}
digest() {
  local d
  d="$(printf '%s' "$1" | tool /usr/bin/sha256sum)" || d=""
  d="${d%% *}"
  [[ "$d" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$d"
}
# same <a> <b>: 0 only when both digests were computed and are equal.
same() {
  local a b
  a="$(digest "$1")" || return 1
  b="$(digest "$2")" || return 1
  [[ "$a" == "$b" ]]
}

# must_match live|staged <key id> <expected prefix>
must_match() {
  [[ "${2:0:8}" != "$3" ]] || return 0
  if [[ "$1" == live ]]; then
    die "live-prefix got=${2:0:8} want=$3" "find out who changed $PROJECT/$LIVE_CONFIG before you go on; nothing was written"
  fi
  die "staged-prefix got=${2:0:8} want=$3" "compare got with the live prefix: a name that is not staged inherits the live value; store the staged pair with scripts/r2-mint-receive.py, or correct the flag; nothing was written"
}

# config_names <config>: prints the names in a config, sorted, one per line; nothing when the list cannot
# be read. No value is requested.
config_names() {
  local names
  names="$(doppler_cli secrets --only-names --json --project "$PROJECT" --config "$1" 2>/dev/null | tool /usr/bin/jq -r 'keys[]' 2>/dev/null)" || names=""
  printf '%s' "$names"
}
# has_name <names> <name>
has_name() { [[ $'\n'"$1"$'\n' == *$'\n'"$2"$'\n'* ]]; }

# snapshot: sets SNAP to every name in the staging config except the OLD pair, plus the digests of the
# other staged pairs, and HAS_OLD to the OLD names present. Other values are not read.
SNAP="" HAS_OLD=()
snapshot() {
  local names name d
  names="$(config_names "$STAGING_CONFIG")"
  [[ -n "$names" ]] || die names-unreadable "check that $PROJECT/$STAGING_CONFIG exists and that your Doppler login reads it"
  SNAP="" HAS_OLD=()
  while IFS= read -r name; do
    case "$name" in
      "${OLD}_ACCESS_KEY_ID" | "${OLD}_SECRET_ACCESS_KEY") HAS_OLD+=("$name") ;;
      "${TIER_B}_ACCESS_KEY_ID" | "${TIER_B}_SECRET_ACCESS_KEY" | "${TIER_A}_ACCESS_KEY_ID" | "${TIER_A}_SECRET_ACCESS_KEY")
        read_value "$STAGING_CONFIG" "$name" || die "unreadable name=$name config=$STAGING_CONFIG" "check $name in $STAGING_CONFIG; if ${OLD}_* was already written, run retain again"
        d="$(digest "$VAL")" || die digest-failed "check /usr/bin/sha256sum"
        SNAP+="$name=$d"$'\n' ;;
      *) SNAP+="$name"$'\n' ;;
    esac
  done <<<"$names"
}

# --- retain ------------------------------------------------------------------------------------------
mode_retain() {
  local id secret before name conflicts=0
  read_pair "$LIVE_CONFIG" "$TIER_B"
  id="$PAIR_ID" secret="$PAIR_SECRET"
  must_match live "$id" "${ARG[--expect-live]}"
  snapshot
  before="$SNAP"
  # After a flip the live pair is the new one, and the copy is the only place that still holds the old.
  for name in "${HAS_OLD[@]}"; do
    read_value "$STAGING_CONFIG" "$name" || die "unreadable name=$name config=$STAGING_CONFIG" "read $name again before you retain; nothing was written"
    if [[ "$name" == *_SECRET_ACCESS_KEY ]]; then same "$VAL" "$secret" || conflicts=1; else same "$VAL" "$id" || conflicts=1; fi
  done
  [[ "$conflicts" == 0 ]] || die old-copy-differs "${OLD}_* already holds another pair, maybe the only copy of it; nothing was written; remove it yourself only when that pair is revoked"
  # Two calls, the secret first and the id second (scripts/r2-mint-receive.py). If uploads replaced this
  # config, the second call would drop the first one's name, and the readback below sees that on every run.
  # So a pass shows that the second upload merged, in the staging config, today. It shows nothing about
  # prd: flip makes its own check there. A replacing upload would also have dropped the other staged
  # names by then, and a second retain would end the same way: hence "stop", not "again".
  upload "$STAGING_CONFIG" "{\"${OLD}_SECRET_ACCESS_KEY\":\"$secret\"}" || true
  upload "$STAGING_CONFIG" "{\"${OLD}_ACCESS_KEY_ID\":\"$id\"}" || true
  for name in ACCESS_KEY_ID SECRET_ACCESS_KEY; do
    if ! read_value "$STAGING_CONFIG" "${OLD}_$name"; then VAL=""; fi
    if [[ "$name" == ACCESS_KEY_ID ]]; then same "$VAL" "$id"; else same "$VAL" "$secret"; fi && continue
    # The id is there (checked first) and the secret stored before it is not. A name that is listed but
    # could not be read is an ordinary readback failure; an unreadable list is not proof that it is there.
    [[ "$name" == ACCESS_KEY_ID || -n "$VAL" ]] || has_name "$(config_names "$STAGING_CONFIG")" "${OLD}_$name" || die "uploads-may-not-merge name=${OLD}_$name" "stop and do not flip: ${OLD}_$name is gone after the next upload, so uploads may not merge, and a flip could then drop every other name in $LIVE_CONFIG; do not repeat retain, it would end the same way; $LIVE_CONFIG is unchanged; check which staged names are left in $PROJECT/$STAGING_CONFIG and report this on #14331"
    die "readback name=${OLD}_$name" "$LIVE_CONFIG is unchanged; do not flip; look at $PROJECT/$STAGING_CONFIG, then run retain again"
  done
  snapshot
  [[ "$SNAP" == "$before" ]] || die other-names-changed "$LIVE_CONFIG is unchanged; do not flip; another name in $STAGING_CONFIG changed during the run: check each staged prefix, then run retain again"
  say "retained key_prefix=${id:0:8} digest=equal"
}

# --- R2 ----------------------------------------------------------------------------------------------
# r2 <path and query> <output: /dev/null or -> [curl args...]: the only curl call. Sets R_CODE (000 when curl fails),
# R_DATE and R_BODY. The body is never printed: an R2 error body holds the full key id.
R_CODE="" R_DATE="" R_BODY=""
r2() {
  local out rc=0 path="$1" to="$2"
  shift 2
  out="$(/usr/bin/env -i PATH=/usr/bin:/bin "$T_CURL" --disable --proto =https --globoff --connect-timeout 10 --max-time 60 --noproxy '*' --aws-sigv4 aws:amz:auto:s3 -s \
    -K <(printf 'user = "%s:%s"\n' "$PAIR_ID" "$PAIR_SECRET") -o "$to" -w '\n%{http_code}|%header{date}' "$@" "$SOLEUR_HOST/$path")" || rc=$?
  R_BODY="${out%$'\n'*}"
  out="${out##*$'\n'}"
  R_CODE="${out%%|*}"
  R_DATE="${out#*|}"
  [[ "$rc" == 0 && "$R_CODE" =~ ^[0-9]{3}$ ]] || R_CODE="000"
}

# PENDING names a scratch key that exists, or may exist, until its delete is answered. The exit trap
# prints it on every way out.
PENDING=""
on_exit() {
  [[ -z "$PENDING" ]] || {
    say "leftover $PENDING"
    say "next: delete exactly that key, and no other, with a pair that may write to that bucket"
  }
}
trap on_exit EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

scratch_key_ok() { [[ "$1" =~ ^o1-canary-14331/[0-9a-f]{32}$ ]]; }
# Tier A may only try to create, and only in the PR-readable bucket.
write_bucket_ok() {
  case "${ARG[--pair]} $1 $2" in
    "new PUT $PR_READABLE_BUCKET" | "new PUT $SHARED_BUCKET" | "new DELETE $PR_READABLE_BUCKET" | "new DELETE $SHARED_BUCKET") ;;
    "tier-a PUT $PR_READABLE_BUCKET") ;;
    *) return 1 ;;
  esac
}
# r2_write PUT|DELETE <bucket> <key>: the only sender of a write.
r2_write() {
  local method="$1" bucket="$2" key="$3"
  local -a args=(-X "$method")
  if [[ "$method" == PUT ]]; then
    args+=(-H 'If-None-Match: *' -H 'Content-Type: application/octet-stream' --data-binary "o1-canary ${key##*/}")
  fi
  write_bucket_ok "$method" "$bucket" || die write-bucket-guard "this is a defect in the script: it was about to write to a wrong bucket; nothing was sent"
  scratch_key_ok "$key" || die scratch-key-guard "this is a defect in the script: it was about to write a key that is not a scratch key; nothing was sent"
  r2 "$bucket/$key" /dev/null "${args[@]}"
}
new_key() {
  local t
  t="$(tool /usr/bin/od -An -N16 -tx1 /dev/urandom)" || t=""
  printf 'o1-canary-14331/%s' "${t//[[:space:]]/}"
}

# http_date_epoch <IMF-fixdate>: sets DATE_EPOCH; returns 1 on any other shape. A copy of
# scripts/r2-state-move.sh › http_date_epoch() (the suite compares the two).
http_date_epoch() {
  local re='^(Mon|Tue|Wed|Thu|Fri|Sat|Sun), ([0-9]{2}) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) ([0-9]{4}) ([0-9]{2}):([0-9]{2}):([0-9]{2}) GMT$'
  local months=" Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec " d m y era yoe mp doy doe days
  [[ "$1" =~ $re ]] || return 1
  d=$((10#${BASH_REMATCH[2]}))
  m="${months%% "${BASH_REMATCH[3]}" *}"
  m=$(((${#m} + 4) / 4))
  y=$((10#${BASH_REMATCH[4]}))
  ((m <= 2)) && y=$((y - 1))
  era=$((y / 400))
  yoe=$((y - era * 400))
  mp=$(((m + 9) % 12))
  doy=$(((153 * mp + 2) / 5 + d - 1))
  doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
  days=$((era * 146097 + doe - 719468))
  DATE_EPOCH=$((days * 86400 + 10#${BASH_REMATCH[5]} * 3600 + 10#${BASH_REMATCH[6]} * 60 + 10#${BASH_REMATCH[7]}))
}
date_fresh() {
  local skew
  http_date_epoch "$1" || return 1
  skew=$((EPOCHSECONDS - DATE_EPOCH))
  ((skew <= CLOCK_SKEW_MAX && skew >= -CLOCK_SKEW_MAX))
}

# judge <check> <wanted code>: one verdict line for the last answer. GOT_200 is the control that makes a
# later 403 mean something; WORST picks the next step.
GOT_200=0 WORST=""
judge() {
  local v
  case "$R_CODE" in
    000 | 5??) v="unknown reason=no-answer" ;;
    2??) if [[ "$2" == 2?? ]]; then v="ok"; GOT_200=1; else v="UNEXPECTED-OPEN"; fi ;;
    403)
      v="refused"
      date_fresh "$R_DATE" || v="unknown reason=stale-date"
      [[ -n "$R_DATE" ]] || v="unknown reason=no-date"
      ((GOT_200)) || v="unknown reason=no-control"
      [[ "$2" == 403 ]] || v="UNEXPECTED-REFUSED" ;;
    *) v="unexpected" ;;
  esac
  say "check=$1 want=$2 got=$R_CODE verdict=$v"
  case "$v" in
    ok | refused) ;;
    UNEXPECTED-OPEN) WORST=open ;;
    unknown*) [[ -n "$WORST" ]] || WORST=unknown ;;
    *) [[ "$WORST" == open ]] || WORST=wrong ;;
  esac
}
canary_verdict() {
  case "$WORST" in
    "") return 0 ;;
    open) die canary "do not use this pair: it reaches more than it should; revoke its token, mint it again with the right buckets and permission, and store it with scripts/r2-mint-receive.py" ;;
    wrong) die canary "do not use this pair: check the token's buckets and permission in Cloudflare, then run the canary again" ;;
    *) die canary "not measured, so not a pass: check the network and this machine's clock, then run the canary again" ;;
  esac
}

canary_list() {
  r2 "$1?list-type=2" /dev/null
  judge "list bucket=$1" "$2"
}
# canary_round_trip <bucket>: create, read back and delete one scratch key.
canary_round_trip() {
  local bucket="$1" key created
  key="$(new_key)"
  PENDING="bucket=$bucket key=$key state=possible"
  r2_write PUT "$bucket" "$key"
  created="$R_CODE"
  judge "create bucket=$bucket" 200
  case "$created" in
    2??)
      PENDING="bucket=$bucket key=$key state=created"
      r2 "$bucket/$key" -
      if [[ "$R_CODE" == 200 && "$R_BODY" != "o1-canary ${key##*/}" ]]; then
        say "check=read-back bucket=$bucket want=200 got=200 verdict=mismatch"
        WORST=wrong
      else
        judge "read-back bucket=$bucket" 200
      fi ;;
    000 | 5??) ;; # the object may exist: go on to the delete
    *) PENDING="" ;;
  esac
  if [[ -n "$PENDING" ]]; then
    r2_write DELETE "$bucket" "$key"
    judge "delete bucket=$bucket" 204
    if [[ "$R_CODE" == 2?? ]]; then PENDING=""; fi
  fi
  canary_verdict
}
# canary_create_refused <bucket>: the Tier A create. Nothing is deleted, whatever the answer is.
canary_create_refused() {
  local bucket="$1" key
  key="$(new_key)"
  PENDING="bucket=$bucket key=$key state=possible"
  r2_write PUT "$bucket" "$key"
  case "$R_CODE" in
    2??) PENDING="bucket=$bucket key=$key state=created" ;;
    000 | 5??) ;;
    *) PENDING="" ;;
  esac
  judge "create bucket=$bucket" 403
  canary_verdict
}

mode_canary() {
  local b
  if [[ "${ARG[--pair]}" == new ]]; then read_pair "$STAGING_CONFIG" "$TIER_B"; else read_pair "$STAGING_CONFIG" "$TIER_A"; fi
  must_match staged "$PAIR_ID" "${ARG[--expect-key-prefix]}"
  say "loaded pair=${ARG[--pair]} key_prefix=${PAIR_ID:0:8}"
  canary_list "$PR_READABLE_BUCKET" 200
  if [[ "${ARG[--pair]}" == new ]]; then canary_list "$SHARED_BUCKET" 200; else canary_list "$SHARED_BUCKET" 403; fi
  for b in "${CLOSED_BUCKETS[@]}"; do canary_list "$b" 403; done
  r2 "" /dev/null
  judge list-buckets 403
  # No write with a pair whose scope is already wrong or unmeasured.
  canary_verdict
  if [[ "${ARG[--pair]}" == new ]]; then
    canary_round_trip "$PR_READABLE_BUCKET"
    canary_round_trip "$SHARED_BUCKET"
  else
    canary_create_refused "$PR_READABLE_BUCKET"
  fi
  say "canary-ok"
}

# --- flip --------------------------------------------------------------------------------------------
# After the upload two facts are read: which pair prd holds (state) and whether prd still has every name it
# had (names). `flipped` needs both. Otherwise the state line is always printed, and the reason is the worst
# fact, in this order:
#   names-missing     prd lost names. No flip command is printed: another flip restores no name, and it
#                     would list the names that are left as its "before" and could then pass.
#   names-unverified  prd may have lost names. A flip command is printed only under that condition.
#   flip-readback     prd has every name, and only the pair is wrong: reverse or repeat.
mode_flip() {
  local from="${ARG[--from]}" stem="$OLD" id secret old_id old_secret got_id="" got_secret="" state prefix retained=0
  local before after name missing="" names=kept command note label
  read_pair "$LIVE_CONFIG" "$TIER_B"
  old_id="$PAIR_ID" old_secret="$PAIR_SECRET"
  must_match live "$old_id" "${ARG[--expect-live]}"
  if [[ "$from" == new ]]; then stem="$TIER_B"; fi
  read_pair "$STAGING_CONFIG" "$stem"
  id="$PAIR_ID" secret="$PAIR_SECRET"
  must_match staged "$id" "${ARG[--expect-staged]}"
  if [[ "$from" == new ]]; then
    # One staged name is enough for the prefix check to pass while the other resolves to the live value.
    if same "$id" "$old_id" || same "$secret" "$old_secret"; then die inherited-live "a staged ${TIER_B}_* value is the live one: it is not staged, or $LIVE_CONFIG already holds it; store the new pair with scripts/r2-mint-receive.py; nothing was written"; fi
    # R2 shows a secret once: without the copy, this write would destroy the live pair.
    if read_value "$STAGING_CONFIG" "${OLD}_ACCESS_KEY_ID" && same "$VAL" "$old_id" &&
      read_value "$STAGING_CONFIG" "${OLD}_SECRET_ACCESS_KEY" && same "$VAL" "$old_secret"; then retained=1; fi
    ((retained)) || die not-retained "run retain --expect-live ${old_id:0:8} first; nothing was written"
  fi
  before="$(config_names "$LIVE_CONFIG")"
  [[ -n "$before" ]] || die names-unreadable "the names in $PROJECT/$LIVE_CONFIG could not be listed, so a lost name would go unseen; check your Doppler login, then run the same flip again; nothing was written"

  upload "$LIVE_CONFIG" "{\"${TIER_B}_ACCESS_KEY_ID\":\"$id\",\"${TIER_B}_SECRET_ACCESS_KEY\":\"$secret\"}" || true
  if read_value "$LIVE_CONFIG" "${TIER_B}_ACCESS_KEY_ID"; then got_id="$VAL"; fi
  if read_value "$LIVE_CONFIG" "${TIER_B}_SECRET_ACCESS_KEY"; then got_secret="$VAL"; fi
  after="$(config_names "$LIVE_CONFIG")"
  while IFS= read -r name; do
    has_name "$after" "$name" || missing+="${missing:+,}$name"
  done <<<"$before"
  [[ -z "$missing" ]] || names=missing
  [[ -n "$after" ]] || names=unreadable

  prefix="${got_id:0:8}"
  if [[ -z "$got_id" || -z "$got_secret" ]]; then
    state=unreadable prefix=unreadable note="its pair was not read back"
  elif same "$got_id" "$id" && same "$got_secret" "$secret"; then
    state=written note="it holds the pair this flip wrote"
  elif same "$got_id" "$old_id" && same "$got_secret" "$old_secret"; then
    state=unchanged note="it still holds the pair it had"
  elif { same "$got_id" "$id" || same "$got_id" "$old_id"; } && { same "$got_secret" "$secret" || same "$got_secret" "$old_secret"; }; then
    state=mixed note="it holds no working pair"
  else
    state=other note="it holds no working pair"
  fi
  if [[ "$state" == written && "$names" == kept ]]; then
    say "flipped key_prefix=${id:0:8} digest=equal"
    return 0
  fi
  say "prd state=$state key_prefix=$prefix"
  if [[ "$names" == missing ]]; then
    say "prd missing=$missing"
    die names-missing "stop every Terraform run: $PROJECT/$LIVE_CONFIG lost the names on the missing= line, and $note; no flip in either direction puts a name back, so run none; roll this change back in the config's log (doppler configs logs rollback, output discarded: it can hold values), then check that every name and prefix ${old_id:0:8} are there"
  fi

  # The command that repairs the pair. Unchanged or unreadable: for the case that the write did land, or
  # lands later.
  label=reverse
  if [[ "$from $state" == "old mixed" || "$from $state" == "old other" ]]; then
    # The reverse of a rollback needs a whole live pair, so finish the rollback instead.
    label=repeat
    command="$LAUNCH flip --from old --expect-live $prefix --expect-staged ${id:0:8}"
  else
    if [[ "$state" == unchanged || "$state" == unreadable ]]; then prefix="${id:0:8}"; fi
    if [[ "$from" == new ]]; then from=old; else from=new; fi
    command="$LAUNCH flip --from $from --expect-live $prefix --expect-staged ${old_id:0:8}"
  fi
  if [[ "$names" == unreadable ]]; then
    say "prd names-before=${before//$'\n'/,}"
    case "$state" in
      written) note+="; if none is missing, the flip is complete" ;;
      unchanged) note+="; if none is missing, run the same flip again" ;;
      unreadable) note+="; if none is missing and the prefix of ${TIER_B}_ACCESS_KEY_ID is $prefix, the only-if command undoes the write" ;;
      *) note+="; if none is missing, run the only-if command" ;;
    esac
    case "$state" in written | unchanged) ;; *) say "only-if-no-name-is-missing: $command" ;; esac
    die names-unverified "stop every Terraform run: the names in $PROJECT/$LIVE_CONFIG could not be listed after the upload, which may have dropped some; list them (doppler secrets --only-names) and compare with the names-before= line; if one is missing, run no flip and roll this change back in the config's log (doppler configs logs rollback, output discarded); $note"
  fi
  say "$label: $command"
  case "$state" in
    unchanged) die flip-readback "$LIVE_CONFIG still holds the pair it had, so there is nothing to reverse; run the same flip again; use the reverse command only if $LIVE_CONFIG later shows prefix $prefix" ;;
    unreadable) die flip-readback "$LIVE_CONFIG was not read back, so its pair is not known; stop every Terraform run and read the prefix of ${TIER_B}_ACCESS_KEY_ID; if it is $prefix, the write landed and the reverse command undoes it" ;;
    *)
      if [[ "$label" == repeat ]]; then die flip-readback "$LIVE_CONFIG holds no working pair; stop every Terraform run, then run the repeat command, which finishes the rollback"; fi
      die flip-readback "$LIVE_CONFIG holds no working pair; stop every Terraform run, then run the reverse command" ;;
  esac
}

"mode_$MODE"
