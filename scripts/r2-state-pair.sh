#!/usr/bin/env bash
# r2-state-pair.sh -- step O1 of #14331: replace the live Tier-B Terraform state key pair with a new one.
#   retain  copies the live pair to OLD_TF_STATE_AWS_* in the staging config, so that it can be put back;
#   canary  proves what a staged pair can and cannot reach in R2, with one scratch key per bucket;
#   flip    writes a staged pair (new, or the retained old one) over the live pair in prd.
# `--help` prints the launch shape. Suite: plugins/soleur/test/r2-state-pair.test.sh. Sibling:
# scripts/r2-state-move.sh, whose request shape and prologue this file copies.
#
# DELETE this file after step O3 of #14331, together with its suite, the suite's registrations and the
# Doppler config prd_state_14331. Once the old token is revoked, `flip --from old` can only refuse.
#
# THE TRAP THIS FILE GUARDS AGAINST. The staging config is a branch of prd: a name it does not set itself
# resolves to prd's value, with no sign that it did. The staged prefix checks and `inherited-live` are
# there for that. One case stays unseen: if the new pair is removed from staging, the branch returns the
# live value as "the staged new pair", so `flip --from old` overwrites whatever pair prd holds, also a third
# one, and cannot tell that it has no copy. So staging stays until O3.
#
# Rules this file keeps:
#   * a pair reaches curl only as `user = "<id>:<secret>"` on -K /dev/fd/N, and Doppler only as the stdin of
#     `doppler secrets set <NAME>`, one name per call (as scripts/r2-mint-receive.py), so no other name is
#     ever part of a write; never argv, never a file;
#   * the secret is written first and the id second, and the id is not tried when the secret failed. What
#     Doppler holds afterwards is read back; an exit code decides nothing else;
#   * every line after the first credential read goes through `say`, which refuses a line that holds a piece
#     of a loaded credential;
#   * every PUT and DELETE to R2 goes through r2_write, which checks the bucket and the scratch key first.
#     R2 keeps no versions, so a wrong delete is final;
#   * a 403 is `refused` only after a 200 of the same pair in this run and with a fresh Date;
#   * prd is written only with a pair that R2 accepted in this run, and only when each live half that has the
#     shape of a key equals a staged value. A half without that shape is worth nothing and may be replaced;
#   * a refusal ends in one of three ways: a command that works in that state, "the same command again" for a
#     fault that can pass, or a plain stop. No command deletes a value: a damaged copy can be the last one.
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
# The same account's endpoint for buckets with `jurisdiction = "eu"`. Only a list goes there.
readonly SOLEUR_EU_HOST="https://66d4f93f7397f196544e9fe84c3557c2.eu.r2.cloudflarestorage.com"
readonly PROJECT="soleur-infra-privileged"
readonly LIVE_CONFIG="prd"
readonly STAGING_CONFIG="prd_state_14331"
readonly PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"
readonly SHARED_BUCKET="soleur-terraform-state"
# Closed to both new pairs. The suite compares these lists with every bucket that Terraform declares.
readonly -a CLOSED_BUCKETS=(
  "soleur-terraform-state-privileged"
  "soleur-workspaces-luks-header"
  "soleur-workspaces-luks-header-web"
  "soleur-cla-evidence"
)
readonly EU_BUCKET="soleur-factory-artifacts-staging-eu"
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
# again <reason> <text>: for a fault that can pass.
again() { die "$1" "$2; run the same command again (if it ends the same way twice, stop and report on #14331): $RERUN"; }
# stop <reason> <text>: for a state that no command of this script repairs.
stop() { die "$1" "$2; stop and report on #14331"; }
readonly NO_RUN="start no Terraform run"
usage_error() {
  say "error reason=usage"
  say "next: $LAUNCH --help"
  exit 2
}

read -r -d '' HELP_TEXT <<HELP || true
r2-state-pair.sh -- step O1 of #14331. Run from the repository root, with your own Doppler login:

  $LAUNCH <mode>

  retain --expect-live <8hex>
      copy the live pair to ${OLD}_* in $PROJECT/$STAGING_CONFIG
      last line: retained key_prefix=<8hex> readback=equal
  canary --pair new|tier-a --expect-key-prefix <8hex>
      prove the scope of the staged pair ${TIER_B}_* (new) or ${TIER_A}_* (tier-a)
      last line: canary-ok. With --pair new this comes before flip --from new
  flip --from new --expect-live <8hex> --expect-staged <8hex>
      write the staged pair ${TIER_B}_* over ${TIER_B}_* in $PROJECT/$LIVE_CONFIG
  flip --from old --expect-staged <8hex>
      put the retained pair ${OLD}_* back. Valid only before PR C of #14331 merges and before the
      old token is revoked: after that the old pair does not open every bucket that Terraform needs
      last line of both: flipped key_prefix=<8hex> readback=equal

<8hex> is the first 8 characters of an access key id. For flip, --expect-live is always the old pair's, also
after a flip, and --expect-staged is that of the pair to write.
Exit codes: 0 done; 1 refused, with the next step on the last lines; 2 usage or a refused environment;
78 xtrace, a wrong launch shape, a refused test seam or a refused output line; 129, 130 or 143 stopped by
a signal (flip ignores HUP, INT, TERM and TSTP from its first write until its verdict).
HELP

# --- arguments ---------------------------------------------------------------------------------------
LC_ALL=C
MODE="${1:-}"
case "$MODE" in
  -h | --help | help) printf '%s\n' "$HELP_TEXT"; exit 0 ;;
  retain | canary | flip) RERUN="$LAUNCH $*"; shift ;; # printed only after every argument was checked
  *) usage_error ;;
esac
declare -A ARG=()
while (($#)); do
  (($# >= 2)) && [[ -n "$1" && -z "${ARG[$1]:-}" ]] || usage_error
  case "$1" in
    --expect-live | --expect-staged | --expect-key-prefix) [[ "$2" =~ ^[0-9a-f]{8}$ ]] || usage_error ;;
    --pair) [[ "$2" == new || "$2" == tier-a ]] || usage_error ;;
    --from) [[ "$2" == new || "$2" == old ]] || usage_error ;;
    *) usage_error ;;
  esac
  ARG[$1]="$2"
  shift 2
done
case "$MODE ${ARG[--from]:-}" in
  "retain ") want=(--expect-live) ;;
  "canary ") want=(--pair --expect-key-prefix) ;;
  "flip old") want=(--from --expect-staged) ;;
  "flip new") want=(--from --expect-live --expect-staged) ;;
  *) usage_error ;;
esac
((${#ARG[@]} == ${#want[@]})) || usage_error
for flag in "${want[@]}"; do [[ -n "${ARG[$flag]:-}" ]] || usage_error; done
unset want flag

# --- environment -------------------------------------------------------------------------------------
for v in "${REDIRECT_ENV[@]}"; do
  if [[ -n "${!v+x}" ]]; then
    say "refused reason=redirect-env name=$v"
    say "next: unset $v and run the same command again; it can send a key pair to another host"
    exit 2
  fi
done
T_CURL=/usr/bin/curl
T_DOPPLER="$(type -P doppler)" || T_DOPPLER=doppler
# The one test seam: honoured only for values that carry the fixture mark (read_half).
SEAM=0
if [[ -n "${R2_STATE_PAIR_TOOLDIR+x}" ]]; then
  SEAM=1
  T_CURL="$R2_STATE_PAIR_TOOLDIR/curl"
  T_DOPPLER="$R2_STATE_PAIR_TOOLDIR/doppler"
fi
for v in "$T_DOPPLER" "$T_CURL" /usr/bin/jq /usr/bin/od /usr/bin/timeout; do
  if [[ "$v" != /* || ! -x "$v" ]]; then
    say "error reason=tool-missing name=${v##*/}"
    say "next: install ${v##*/} (curl: 7.84 or later; all but doppler must be in /usr/bin), then run the same command again"
    exit 2
  fi
done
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

# config_names <config>: sets NAMES to the names in a config, one per line. Returns 1 unless the CLI and jq
# succeed and the answer is a nonempty object of secret names: an error printed as JSON is not a list.
NAMES=""
config_names() {
  NAMES="$(doppler_cli secrets --only-names --json --project "$PROJECT" --config "$1" </dev/null 2>/dev/null |
    tool /usr/bin/jq -r 'if type == "object" and length > 0 and all(keys[]; test("\\A[A-Z][A-Z0-9_]*\\z")) then keys[] else error end' 2>/dev/null)" || return 1
  [[ -n "$NAMES" ]]
}
# read_half <config> <name>: sets VAL, and HOW to ok, malformed, absent, unreadable or names-unreadable. VAL
# is empty unless HOW is ok. `secrets get` fails in the same way for a name that is not set and for a failed
# call, so the name list tells the two apart. The CLI's own message is dropped.
VAL="" HOW=""
read_half() {
  local re='^[0-9a-f]{32}$' from=8 i
  if ! VAL="$(doppler_cli secrets get "$2" --plain --project "$PROJECT" --config "$1" </dev/null 2>/dev/null)"; then
    VAL="" HOW=absent
    if ! config_names "$1"; then HOW=names-unreadable; elif [[ $'\n'"$NAMES"$'\n' == *$'\n'"$2"$'\n'* ]]; then HOW=unreadable; fi
    return 0
  fi
  if [[ "$2" == *_SECRET_ACCESS_KEY ]]; then re='^[0-9a-f]{64}$' from=0; fi
  if [[ ! "$VAL" =~ $re ]]; then VAL="" HOW=malformed; return 0; fi
  HOW=ok
  for ((i = from; i < ${#VAL}; i += 8)); do SECRETS+=("${VAL:i:8}"); done
  if ((SEAM)) && [[ "${VAL:8:12}" != f1c7f1c7f1c7 ]]; then
    say "error reason=test-seam"
    exit 78
  fi
}
# receiver <stem>: the command that mints and stores a staged pair. Never for prd or for the OLD pair.
receiver() { printf 'python3 -I scripts/r2-mint-receive.py %s_ACCESS_KEY_ID %s_SECRET_ACCESS_KEY %s %s' "$1" "$1" "$PROJECT" "$STAGING_CONFIG"; }
# mint <stem> [first step]: how to replace a staged pair. prd may already hold the new pair, and then the staged
# values are its only copy, so the rollback comes first. Tier A is never in prd.
# shellcheck disable=SC2016  # the backticks are text
mint() {
  local lead='If you ever started `flip --from new`, first run `flip --from old` until it prints `flipped`; if it refuses, stop and report on #14331. Then'
  [[ "$1" != "$TIER_A" ]] || lead=Now
  printf '%s %smint the pair again with the right buckets and permission and store it: %s' "$lead" "${2:-}" "$(receiver "$1")"
}
# not_staged <reason> <stem>
not_staged() { die "$1" "nothing was written; correct the flags first (--help says what each one is). If they are right, a value is not staged: such a name inherits the live value. $(mint "$2")"; }
# refuse_half <config> <name>: the refusal for a HOW that is not ok, before anything was written.
refuse_half() {
  local stem="${2%_SECRET_ACCESS_KEY}" reason=value-shape what="is not an R2 key value" broken=""
  stem="${stem%_ACCESS_KEY_ID}"
  case "$HOW" in
    names-unreadable) again "names-unreadable config=$1" "nothing was written; $2 was not read and the names in $PROJECT/$1 could not be listed, so it is not known whether it is set; check your Doppler login" ;;
    unreadable) again "unreadable name=$2 config=$1" "nothing was written; $2 is set, but reading it failed" ;;
    absent) reason=absent what="is not set" ;;
  esac
  reason+=" name=$2 config=$1" what="nothing was written; $2 $what"
  case "$1 $stem" in
    "$LIVE_CONFIG "*) die "$reason" "$what, so $LIVE_CONFIG holds no working pair: $NO_RUN; if the old pair was retained, put it back: $LAUNCH flip --from old --expect-staged ${ARG[--expect-live]}" ;;
    *" $OLD")
      # retain has just seen that the live pair works; flip has not read it yet.
      if [[ "$MODE" == flip ]]; then broken="; $NO_RUN"; fi
      stop "$reason" "$what; if a value is there, do not delete it: it can be the last copy, and a person may be able to repair it$broken" ;;
    *) die "$reason" "$what. $(mint "$stem")" ;;
  esac
}
# need_pair <config> <stem>: sets PAIR_ID and PAIR_SECRET, or refuses.
PAIR_ID="" PAIR_SECRET=""
need_pair() {
  read_half "$1" "$2_ACCESS_KEY_ID"
  [[ "$HOW" == ok ]] || refuse_half "$1" "$2_ACCESS_KEY_ID"
  PAIR_ID="$VAL"
  read_half "$1" "$2_SECRET_ACCESS_KEY"
  [[ "$HOW" == ok ]] || refuse_half "$1" "$2_SECRET_ACCESS_KEY"
  PAIR_SECRET="$VAL"
}
# store <config> <name> <value>: one write. The CLI prints values after a write, so both streams are dropped.
store() { printf '%s' "$3" | doppler_cli secrets set "$2" --project "$PROJECT" --config "$1" --silent >/dev/null 2>&1; }

# must_match live|<staged stem> <key id> <expected prefix>
must_match() {
  local got="${2:0:8}"
  [[ "$got" != "$3" ]] || return 0
  case "$1" in
    live) die "live-prefix got=$got want=$3" "nothing was written; correct --expect-live if you mistyped it; if not, find out who changed $PROJECT/$LIVE_CONFIG before you go on (a flip of your own changes it too)" ;;
    "$OLD") die "staged-prefix got=$got want=$3" "nothing was written; correct --expect-staged: it is the prefix of the retained pair" ;;
    *) not_staged "staged-prefix got=$got want=$3" "$1" ;;
  esac
}

# --- retain ------------------------------------------------------------------------------------------
mode_retain() {
  local half
  local -A live
  local -a todo=()
  need_pair "$LIVE_CONFIG" "$TIER_B"
  must_match live "$PAIR_ID" "${ARG[--expect-live]}"
  # An interrupted flip leaves the old id with the new secret: the prefix is right, and the pair is worthless.
  r2_list "$SHARED_BUCKET" 200
  r2_verdict live
  live=([SECRET_ACCESS_KEY]="$PAIR_SECRET" [ACCESS_KEY_ID]="$PAIR_ID")
  # After a flip the live pair is the new one, and the copy is the only place that still holds the old.
  for half in SECRET_ACCESS_KEY ACCESS_KEY_ID; do
    read_half "$STAGING_CONFIG" "${OLD}_$half"
    case "$HOW" in
      ok) [[ "$VAL" == "${live[$half]}" ]] || stop old-copy-differs "nothing was written; ${OLD}_* already holds another pair, maybe the only copy of it: do not delete it" ;;
      absent) todo+=("$half") ;;
      *) refuse_half "$STAGING_CONFIG" "${OLD}_$half" ;;
    esac
  done
  for half in "${todo[@]}"; do store "$STAGING_CONFIG" "${OLD}_$half" "${live[$half]}" || break; done
  for half in SECRET_ACCESS_KEY ACCESS_KEY_ID; do
    read_half "$STAGING_CONFIG" "${OLD}_$half"
    [[ "$VAL" == "${live[$half]}" ]] || again "readback name=${OLD}_$half" "$LIVE_CONFIG is unchanged; do not flip yet"
  done
  say "retained key_prefix=${PAIR_ID:0:8} readback=equal"
}

# --- R2 ----------------------------------------------------------------------------------------------
# r2 <url> <output: /dev/null or -> [curl args...]: the only curl call. Sets R_CODE (000 when curl fails),
# R_DATE and R_BODY. The body is never printed: an R2 error body holds the full key id.
R_CODE="" R_DATE="" R_BODY=""
r2() {
  local out rc=0 url="$1" to="$2"
  shift 2
  out="$(/usr/bin/env -i PATH=/usr/bin:/bin "$T_CURL" --disable --proto =https --globoff --connect-timeout 10 --max-time 60 --noproxy '*' --aws-sigv4 aws:amz:auto:s3 -s \
    -K <(printf 'user = "%s:%s"\n' "$PAIR_ID" "$PAIR_SECRET") -o "$to" -w '\n%{http_code}|%header{date}' "$@" "$url")" || rc=$?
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
# r2_write PUT|DELETE <bucket> <key>: the only sender of a write, and only to SOLEUR_HOST. PENDING is set
# after the guards, so a refused PUT names no key.
r2_write() {
  local method="$1" bucket="$2" key="$3"
  local -a args=(-X "$method")
  if [[ "$method" == PUT ]]; then
    args+=(-H 'If-None-Match: *' -H 'Content-Type: application/octet-stream' --data-binary "o1-canary ${key##*/}")
  fi
  write_bucket_ok "$method" "$bucket" || die write-bucket-guard "this is a defect in the script: it was about to write to a wrong bucket; this request was not sent"
  scratch_key_ok "$key" || die scratch-key-guard "this is a defect in the script, or /usr/bin/od failed: the key is not a scratch key; this request was not sent"
  if [[ "$method" == PUT ]]; then PENDING="bucket=$bucket key=$key state=possible"; fi
  r2 "$SOLEUR_HOST/$bucket/$key" /dev/null "${args[@]}"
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
# later 403 mean something; WORST picks the next step. A refusal without a fresh Date is `unknown` whatever
# was wanted: a wrong clock breaks every signature, and that says nothing about the pair.
# A 401 never counts as `refused`: it says that R2 does not accept the pair at all, not that a good pair may
# not open this bucket, so it is no evidence of the scope.
GOT_200=0 WORST=""
judge() {
  local v
  case "$R_CODE" in
    000 | 408 | 429 | 5??) v="unknown reason=no-answer" ;;
    2??)
      if [[ "$2" == 403 ]]; then v="UNEXPECTED-OPEN"
      elif [[ "$R_CODE" == "$2" || "$2" == 204 ]]; then v="ok" GOT_200=1
      else v="unexpected"; fi ;;
    401 | 403)
      if [[ -z "$R_DATE" ]]; then v="unknown reason=no-date"
      elif ! date_fresh "$R_DATE"; then v="unknown reason=stale-date"
      elif [[ "$R_CODE" == 401 ]]; then v="unexpected"
      elif [[ "$2" != 403 ]]; then v="UNEXPECTED-REFUSED"
      elif ((!GOT_200)); then v="unknown reason=no-control"
      else v="refused"; fi ;;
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
# r2_verdict live|<staged stem>: goes on only when every check so far passed. The names say whose pair it was.
r2_verdict() {
  local kept="nothing was written; "
  if [[ "$MODE" == canary ]]; then kept=""; fi
  case "$WORST $1" in
    " "*) return 0 ;;
    open*) die pair-open "do not use this pair: it reaches more than it should. $(mint "$1" "revoke its token, ")" ;;
    "wrong live" | "wrong $OLD") stop pair-refused "${kept}R2 does not accept this pair; $NO_RUN" ;;
    wrong*) die pair-refused "${kept}do not use this pair. Check its token in Cloudflare: it may be revoked, or miss a bucket or a permission. A wrong stored secret answers this way too. $(mint "$1")" ;;
    *) again not-measured "${kept}not measured, so not a pass: check the network, this machine's clock and the curl version (before 7.84 it gives an unreadable Date)" ;;
  esac
}

# r2_list <bucket> <wanted code> [host]
r2_list() {
  r2 "${3:-$SOLEUR_HOST}/$1?list-type=2" /dev/null
  judge "list bucket=$1" "$2"
}
# canary_round_trip <bucket>: create, read back and delete one scratch key.
canary_round_trip() {
  local bucket="$1" key created
  key="$(new_key)"
  r2_write PUT "$bucket" "$key"
  created="$R_CODE"
  judge "create bucket=$bucket" 200
  case "$created" in
    2??)
      PENDING="bucket=$bucket key=$key state=created"
      r2 "$SOLEUR_HOST/$bucket/$key" -
      if [[ "$R_CODE" == 200 && "$R_BODY" != "o1-canary ${key##*/}" ]]; then
        say "check=read-back bucket=$bucket want=200 got=200 verdict=mismatch"
        WORST=wrong
      else
        judge "read-back bucket=$bucket" 200
      fi ;;
    000 | 408 | 429 | 5??) ;; # the object may exist: go on to the delete
    *) PENDING="" ;;
  esac
  if [[ -n "$PENDING" ]]; then
    r2_write DELETE "$bucket" "$key"
    judge "delete bucket=$bucket" 204
    if [[ "$R_CODE" == 2?? ]]; then PENDING=""; fi
  fi
  r2_verdict "$TIER_B"
}
# canary_create_refused <bucket>: the Tier A create. Nothing is deleted, whatever the answer is.
canary_create_refused() {
  local bucket="$1" key
  key="$(new_key)"
  r2_write PUT "$bucket" "$key"
  case "$R_CODE" in
    2??) PENDING="bucket=$bucket key=$key state=created" ;;
    000 | 408 | 429 | 5??) ;;
    *) PENDING="" ;;
  esac
  judge "create bucket=$bucket" 403
  r2_verdict "$TIER_A"
}

mode_canary() {
  local b stem="$TIER_A" shared=403
  if [[ "${ARG[--pair]}" == new ]]; then stem="$TIER_B" shared=200; fi
  need_pair "$STAGING_CONFIG" "$stem"
  must_match "$stem" "$PAIR_ID" "${ARG[--expect-key-prefix]}"
  say "loaded pair=${ARG[--pair]} key_prefix=${PAIR_ID:0:8}"
  r2_list "$PR_READABLE_BUCKET" 200
  r2_list "$SHARED_BUCKET" "$shared"
  for b in "${CLOSED_BUCKETS[@]}"; do r2_list "$b" 403; done
  # Weaker evidence than the lines above: neither pair may open a bucket on the EU host, so there is no 200
  # there that shows that this host accepts the pair at all.
  r2_list "$EU_BUCKET" 403 "$SOLEUR_EU_HOST"
  r2 "$SOLEUR_HOST/" /dev/null
  judge list-buckets 403
  # No write with a pair whose scope is already wrong or unmeasured.
  r2_verdict "$stem"
  if [[ "${ARG[--pair]}" == new ]]; then
    canary_round_trip "$PR_READABLE_BUCKET"
    canary_round_trip "$SHARED_BUCKET"
  else
    canary_create_refused "$PR_READABLE_BUCKET"
  fi
  say "canary-ok"
}

# --- flip --------------------------------------------------------------------------------------------
# PAIR_* is the pair to write and OTHER the other staged one; a half of OTHER that has no usable value is empty
# and named in DAMAGED. live_state reads prd into LIVE and sets STATE, before and after the write:
#   new, old    prd holds that whole pair
#   foreign     a half has the shape of a key and equals no staged value: maybe its only copy
#   unreadable  a half could not be read
#   malformed, absent, mixed   no working pair, and nothing in it that is worth keeping or has no copy
declare -A LIVE=() OTHER=()
STATE="" DAMAGED=""
live_state() {
  local half how="" id secret other=new
  if [[ "${ARG[--from]}" == new ]]; then other=old; fi
  for half in ACCESS_KEY_ID SECRET_ACCESS_KEY; do
    read_half "$LIVE_CONFIG" "${TIER_B}_$half"
    LIVE[$half]="$VAL" how+=" $HOW"
  done
  id="${LIVE[ACCESS_KEY_ID]}" secret="${LIVE[SECRET_ACCESS_KEY]}"
  if [[ -n "$id" && "$id" != "$PAIR_ID" && "$id" != "${OTHER[ACCESS_KEY_ID]}" ]] ||
    [[ -n "$secret" && "$secret" != "$PAIR_SECRET" && "$secret" != "${OTHER[SECRET_ACCESS_KEY]}" ]]; then STATE=foreign
  elif [[ "$how" == *unreadable* ]]; then STATE=unreadable
  elif [[ "$how" == *malformed* ]]; then STATE=malformed
  elif [[ "$how" == *absent* ]]; then STATE=absent
  elif [[ "$id" == "$PAIR_ID" && "$secret" == "$PAIR_SECRET" ]]; then STATE="${ARG[--from]}"
  elif [[ "$id" == "${OTHER[ACCESS_KEY_ID]}" && "$secret" == "${OTHER[SECRET_ACCESS_KEY]}" ]]; then STATE="$other"
  else STATE=mixed; fi
}
# can_retain: prd holds a whole pair that is not the new one, and what the copy has of it is right.
can_retain() {
  local id="${LIVE[ACCESS_KEY_ID]}" secret="${LIVE[SECRET_ACCESS_KEY]}"
  [[ "${ARG[--from]}" == new && "$DAMAGED" != *malformed* ]] &&
    [[ -n "$id" && "$id" != "$PAIR_ID" && (-z "${OTHER[ACCESS_KEY_ID]}" || "${OTHER[ACCESS_KEY_ID]}" == "$id") ]] &&
    [[ -n "$secret" && "$secret" != "$PAIR_SECRET" && (-z "${OTHER[SECRET_ACCESS_KEY]}" || "${OTHER[SECRET_ACCESS_KEY]}" == "$secret") ]]
}
# refuse_state before|after: the next step for a STATE that may not be overwritten, or that is not the wanted one.
refuse_state() {
  local reason="live-$STATE" when="nothing was written" prefix="${LIVE[ACCESS_KEY_ID]:0:8}"
  if [[ "$STATE" == foreign ]]; then reason="live-not-retained"; fi
  if [[ "$1" == after ]]; then
    reason=flip-readback when="the write did not end as wanted"
    if [[ "$STATE" == unreadable ]]; then when="$LIVE_CONFIG was written but not read back, so the result of the write is not known"; fi
  elif can_retain; then
    die not-retained "nothing was written; there is no whole copy of the live pair; run $LAUNCH retain --expect-live ${ARG[--expect-live]}"
  fi
  say "prd state=$STATE key_prefix=${prefix:-unreadable}"
  [[ "$STATE" == new || "$STATE" == old ]] || when+="; $NO_RUN"
  [[ "$STATE" == foreign ]] || again "$reason" "$when"
  if [[ "$1" == before && -n "$DAMAGED" ]]; then
    stop "$reason" "$when; in $STAGING_CONFIG $DAMAGED, so the pair in $LIVE_CONFIG cannot be recognised, and either may be the last copy: do not delete or overwrite them"
  fi
  stop "$reason" "$when; $LIVE_CONFIG holds a value of neither the old nor the new pair, maybe the only copy of it: run no flip, find out who wrote it and keep that pair (a new pair that was replaced in $STAGING_CONFIG looks like this too)"
}
mode_flip() {
  local from="${ARG[--from]}" stem="$OLD" other="$TIER_B" half
  if [[ "$from" == new ]]; then stem="$TIER_B" other="$OLD"; fi
  need_pair "$STAGING_CONFIG" "$stem"
  must_match "$stem" "$PAIR_ID" "${ARG[--expect-staged]}"
  for half in ACCESS_KEY_ID SECRET_ACCESS_KEY; do
    read_half "$STAGING_CONFIG" "${other}_$half"
    OTHER[$half]="$VAL"
    case "$HOW" in
      ok) ;;
      *unreadable) refuse_half "$STAGING_CONFIG" "${other}_$half" ;;
      *) DAMAGED+="${DAMAGED:+ and }${other}_$half is $HOW" ;;
    esac
  done
  # One staged name is enough for the prefix check to pass while the other resolves to the live value.
  if [[ "$from" == new ]] && [[ "${ARG[--expect-live]}" == "${ARG[--expect-staged]}" || "$PAIR_ID" == "${OTHER[ACCESS_KEY_ID]}" || "$PAIR_SECRET" == "${OTHER[SECRET_ACCESS_KEY]}" ]]; then
    not_staged inherited-live "$TIER_B"
  fi

  # A pair that R2 does not accept never reaches prd. The old pair is not expected to open the PR-readable
  # bucket. This comes before the live read, so that little time passes between that read and the write.
  if [[ "$from" == new ]]; then r2_list "$PR_READABLE_BUCKET" 200; fi
  r2_list "$SHARED_BUCKET" 200
  r2_verdict "$stem"

  live_state
  case "$from $STATE" in
    *" foreign" | *" unreadable") refuse_state before ;;
    "new new") say "flipped key_prefix=${PAIR_ID:0:8} readback=equal"; return 0 ;; # an earlier run wrote it
    "new old") must_match live "${LIVE[ACCESS_KEY_ID]}" "${ARG[--expect-live]}" ;;
  esac

  # The CLI runs in timeout's own process group, so a signal would end or stop this script but not the write.
  trap '' HUP INT TERM TSTP
  say "writing prd; if this run ends without a verdict, run the same command again"
  if store "$LIVE_CONFIG" "${TIER_B}_SECRET_ACCESS_KEY" "$PAIR_SECRET"; then
    store "$LIVE_CONFIG" "${TIER_B}_ACCESS_KEY_ID" "$PAIR_ID" || true
  fi
  live_state
  [[ "$STATE" == "$from" ]] || refuse_state after
  say "flipped key_prefix=${PAIR_ID:0:8} readback=equal"
}

"mode_$MODE"
