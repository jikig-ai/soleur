#!/usr/bin/env bash
# r2-state-move.sh -- copy-and-proof wrapper for #13199 P3: moves the git-data root-key Terraform
# state object from the legacy Cloudflare account's R2 bucket to the Soleur account's bucket of the
# same name, proves the copy, probes the fence, reads the rollback boundary and deletes a bad copy.
#
# Run only in the launch shape that `--help` prints (doppler run --no-fallback, then env -u ... bash
# --noprofile --norc -p). The runbook and the suite (whose header carries the mutation matrix):
#   knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md
#   plugins/soleur/test/r2-state-move.test.sh
#
# Rules this file keeps (each is a Guard 2 row):
#   * credentials reach curl only as one `user = "<id>:<secret>"` line on `-K /dev/fd/N` from a
#     process substitution: never argv, never a file, never stdin (the PUT's stdin is the body);
#   * curl, jq, the hashers, tee, base64 and wc are called by absolute path; the one test seam,
#     R2_STATE_MOVE_TOOLDIR, is honoured only when every credential carries the fixture prefix;
#   * object bytes never sit in a shell variable or a file: they stream through tee into process
#     substitutions whose pids are captured and waited on, and every hash is shape-checked;
#   * every line goes through `say`, which accepts only verdict words and bounded values;
#   * nothing is ever written to the legacy host.
# First statement, before `set`: without -p bash imports exported functions (BASH_FUNC_*%%), which
# shadow builtins such as printf and would see the -K credential line (CTO ruling Q-H, 2026-12-13).
# The xtrace refusal shares this first case block, ahead of the -p arm, so that no command runs traced
# before it (lint-shell-trace-credential-refusal Rule A, #7797); `set` adds no x, so one check suffices.
# shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
  *p*) ;;
  *) builtin printf '[FATAL] run only in the launch shape --help prints (/usr/bin/bash --noprofile --norc -p)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
esac
# Each `exit 78` is followed by `: "${!:?...}"`: if an imported function shadows exit, that expansion
# ends the shell. `$!` stays unset until a background job or a process substitution starts, and no
# environment entry can set it, unlike a named variable; `$((1/0))` only aborts the enclosing compound
# command (R-8, measured). Every `exit 78` runs before the first process substitution; the pattern
# cannot extend into die(), which runs after them.
# Residual (CTO ruling R-8, 2026-12-13): an exported SHELLOPTS=privileged sets p in $- while bash still
# imports exported functions. The documented launch runs env -u SHELLOPTS; that shape is deliberate.
set -euo pipefail
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  printf '[FATAL] refusing to run with BASH_XTRACEFD set: this script handles a live credential (see #7797)\n' >&2
  exit 78
  # shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
  : "${!:?refusal bypassed}"
fi
ulimit -c 0
export TZ=UTC0

# --- constants -------------------------------------------------------------------------------------
readonly SOLEUR_HOST="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com"
readonly LEGACY_HOST="https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com"
readonly STATE_BUCKET_NAME="soleur-terraform-state-privileged"
readonly STATE_OBJECT_KEY="web-platform/git-data-root-key/terraform.tfstate"
readonly VALIDATOR_ADDRESS="tls_private_key.git_data_root"
readonly MAIN_ID_NAME="GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID"
readonly MAIN_SECRET_NAME="GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY"
readonly READ_ID_NAME="R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID"
readonly READ_SECRET_NAME="R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY"
readonly SIGV4_SCOPE="aws:amz:auto:s3"
readonly FIXTURE_PREFIX="FXSYN"
readonly POLL_STEP_SECONDS=15
readonly POLL_CAP_MAX=300
readonly CLOCK_SKEW_MAX=300
readonly UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
readonly CRED_RE='^[A-Za-z0-9]{16,256}$'
readonly PREFIX_RE='^[A-Za-z0-9]{8}$'

T_CURL=/usr/bin/curl
T_JQ=/usr/bin/jq
T_SHA256SUM=/usr/bin/sha256sum
T_MD5SUM=/usr/bin/md5sum
T_TEE=/usr/bin/tee
T_BASE64=/usr/bin/base64
T_WC=/usr/bin/wc
POLL_SLEEP_SECONDS="$POLL_STEP_SECONDS"

# --- output ----------------------------------------------------------------------------------------
SAY_WORDS=" loaded listing ok empty validated put sha256 lineage serial equal differ unchanged"
SAY_WORDS+=" copied verified open refused STILL-OPEN UNEXPECTED-REFUSED error before-boundary after-boundary"
SAY_WORDS+=" unknown deleted delete-allowed absent "
SAY_REASONS=" usage misfit credential-missing key-prefix test-seam legacy-listing destination-not-empty"
SAY_REASONS+=" malformed-listing hash-shape transfer size etag state validator clock control"
SAY_REASONS+=" destination-changed not-newer equal-sha256 lineage-differs destination-newer state-unreadable"
SAY_REASONS+=" delete-incomplete date-unreadable destination-invalid "
readonly SAY_WORDS SAY_REASONS

# say <word>...: the only way this script prints. Every word is a verdict word or key=value with a
# bounded value class; anything else stops the run, so no credential, object byte or response body
# can reach stdout through a formatting slip.
say() {
  local w k v ts
  local -a words
  read -r -a words <<<"$*"
  for w in "${words[@]}"; do
    if [[ "$w" != *=* ]]; then
      [[ "$SAY_WORDS" == *" $w "* ]] || say_refuse
      continue
    fi
    k="${w%%=*}"
    v="${w#*=}"
    case "$k" in
      code) [[ "$v" =~ ^[0-9]{3}$ ]] || say_refuse ;;
      r2code) [[ "$v" =~ ^[A-Za-z]{1,64}$ ]] || say_refuse ;;
      sha256) [[ "$v" =~ ^[0-9a-f]{64}$ ]] || say_refuse ;;
      etag) [[ "$v" =~ ^[0-9a-f]{32}(-[0-9]{1,5})?$ ]] || say_refuse ;;
      serial | bytes) [[ "$v" =~ ^[0-9]{1,15}$ ]] || say_refuse ;;
      lineage) [[ "$v" =~ $UUID_RE ]] || say_refuse ;;
      key_prefix | new_key_prefix | legacy_read_prefix) [[ "$v" =~ $PREFIX_RE ]] || say_refuse ;;
      side) [[ "$v" == soleur || "$v" == legacy ]] || say_refuse ;;
      reason) [[ "$SAY_REASONS" == *" $v "* ]] || say_refuse ;;
      *) say_refuse ;;
    esac
  done
  printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
  printf '%s %s\n' "$ts" "${words[*]}"
}
say_refuse() { printf 'SOLEUR_OUTPUT_REFUSED\n' >&2; exit 2; }
die() { say "$@"; exit 2; }
usage_error() { die "error reason=usage"; }

read -r -d '' HELP_TEXT <<'HELP' || true
r2-state-move.sh -- copy-and-proof wrapper for #13199 P3 (git-data root-key state, legacy account
4d5ba6f096b2686fbdd404167dd4e125 to Soleur account 66d4f93f7397f196544e9fe84c3557c2, bucket
soleur-terraform-state-privileged, key web-platform/git-data-root-key/terraform.tfstate).

Run every mode in exactly the launch shape below, from the repository root. Doppler's --no-fallback
keeps an encrypted snapshot of the pairs off disk; env -u drops the variables bash reads at startup.
<old_key_prefix>, <new_key_prefix>, <hex>, <n> and <id> are values printed by earlier steps, never
credentials. Runbook: knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md

MODE | CONFIG | EXACT COMMAND | EXPECTED OUTPUT

key-prefixes | prd_r2_move_13199 (no request)
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh key-prefixes
  -> new_key_prefix=<8> legacy_read_prefix=<8>: two different prefixes; the first is <new_key_prefix>.

probe-legacy (control, before the copy) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --expect open --reject-key-prefix <new_key_prefix>
  -> loaded key_prefix=<old_key_prefix>, then open. Signed HEAD with -o /dev/null; never a GET.

copy-and-prove | prd_r2_move_13199
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh copy-and-prove --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>
  -> sha256 equal, lineage equal, serial equal, listing unchanged side=legacy, listing equal side=soleur,
     copied sha256=<hex> serial=<n> lineage=<id> new_key_prefix=<8> etag=<soleur etag>. On refused,
     error code=412 or exit 2: run verify (the validated line, if printed, carries the receipt sha256).

probe-legacy (after the revoke) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --expect refused --expect-key-prefix <old_key_prefix> --poll 300
  -> refused (401/403, R2 Date within 300 s). STILL-OPEN (exit 1): run once more; a dashboard look is
     diagnostic only, and only refused advances.
     error code=403 reason=clock: fix the workstation clock and re-run. reason=date-unreadable: R2 sent no
     readable Date header (or curl is older than 7.84); do not treat it as refused.

verify | prd_r2_move_13199
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh verify --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex>
  -> sha256 equal, lineage equal, serial equal, listing equal side=legacy, listing equal side=soleur,
     verified sha256=<hex> serial=<n> lineage=<id> etag=<soleur etag>. No write request. On differ (exit 1): delete-destination, then copy-and-prove again.

delete-destination | prd_r2_move_13199 (only while it holds both pairs)
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh delete-destination --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>
  -> delete-allowed reason=equal-sha256|not-newer|destination-invalid, listing empty side=soleur, deleted;
     or absent, listing empty side=soleur (no object: nothing deleted, exit 0). Deletes the Soleur object
     only when its bytes equal a fresh legacy GET, or the legacy state holds the key and the destination
     is not newer (same lineage, serial not greater) or is not a valid state; the destination ETag must
     be unchanged. Otherwise refused (exit 2), e.g. reason=validator, destination-newer, lineage-differs.

probe-legacy (after the prd overwrite) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --expect refused --expect-key-prefix <new_key_prefix> --positive-control soleur
  -> refused: the new pair cannot reach the legacy account and the same pair HEADs the Soleur object (200).

state-meta (Soleur side) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --side soleur --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>
  -> before-boundary etag=<etag> (SHA-256 equals the receipt; the ETag must equal the recorded Soleur
     ETag) or after-boundary serial=<n> (same lineage, higher serial); unknown (exit 1) goes to a CTO ruling.

state-meta (legacy side, rollback reads while the old pair is live) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --side legacy --expect-key-prefix <old_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>
  -> before-boundary etag=<etag>, after-boundary serial=<n> or unknown, as above.

Flags: --expect-key-prefix <8> binds the loaded GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID; --reject-key-prefix <8>
refuses it. copy-and-prove, verify and delete-destination take both; probe-legacy takes exactly one;
state-meta takes --expect-key-prefix. --poll <1-300> only with --expect refused (one HEAD every 15 s
up to the cap). --positive-control soleur only with --expect refused.

Config fit: copy-and-prove, verify, delete-destination and key-prefixes need prd_r2_move_13199 (the
R2_MOVE_13199_LEGACY_READ_* pair present, with a key id prefix different from the main pair's);
probe-legacy and state-meta need prd (that pair absent). A misfit exits 2 before any request.

Exit codes: 0 pass; 1 differ, STILL-OPEN, UNEXPECTED-REFUSED or unknown; 2 error, refused, usage,
misfit or SOLEUR_CREDENTIAL_REFUSED; 78 xtrace, BASH_XTRACEFD or a refused test seam.
Never paste raw output into #13199: build comments from the matched fields only.
HELP

# --- arguments -------------------------------------------------------------------------------------
MODE="${1:-}"
case "$MODE" in
  -h | --help | help) printf '%s\n' "$HELP_TEXT"; exit 0 ;;
  key-prefixes | copy-and-prove | verify | probe-legacy | state-meta | delete-destination) shift ;;
  *) usage_error ;;
esac

A_EXPECT_PREFIX="" A_REJECT_PREFIX="" A_PROBE="" A_POLL="" A_CONTROL="" A_SIDE=""
A_RECEIPT_SHA="" A_RECEIPT_SERIAL="" A_RECEIPT_LINEAGE=""
declare -A GIVEN=()
while (($#)); do
  flag="$1"
  case "$flag" in
    --expect-key-prefix | --reject-key-prefix | --expect | --poll | --positive-control | --side | \
      --receipt-sha256 | --receipt-serial | --receipt-lineage) ;;
    *) usage_error ;;
  esac
  (($# >= 2)) || usage_error
  [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
  GIVEN[$flag]=1
  value="$2"
  shift 2
  case "$flag" in
    --expect-key-prefix) [[ "$value" =~ $PREFIX_RE ]] || usage_error; A_EXPECT_PREFIX="$value" ;;
    --reject-key-prefix) [[ "$value" =~ $PREFIX_RE ]] || usage_error; A_REJECT_PREFIX="$value" ;;
    --expect) [[ "$value" == open || "$value" == refused ]] || usage_error; A_PROBE="$value" ;;
    --poll)
      if [[ ! "$value" =~ ^[1-9][0-9]{0,2}$ ]] || ((10#$value > POLL_CAP_MAX)); then usage_error; fi
      A_POLL="$value" ;;
    --positive-control) [[ "$value" == soleur ]] || usage_error; A_CONTROL="$value" ;;
    --side) [[ "$value" == soleur || "$value" == legacy ]] || usage_error; A_SIDE="$value" ;;
    --receipt-sha256) [[ "$value" =~ ^[0-9a-f]{64}$ ]] || usage_error; A_RECEIPT_SHA="$value" ;;
    --receipt-serial) [[ "$value" =~ ^[0-9]{1,15}$ ]] || usage_error; A_RECEIPT_SERIAL="$value" ;;
    --receipt-lineage) [[ "$value" =~ $UUID_RE ]] || usage_error; A_RECEIPT_LINEAGE="$value" ;;
  esac
done
unset flag value

# only_flags <flag>...: the flags given are exactly a subset of these.
only_flags() {
  local f allowed=" $* "
  for f in "${!GIVEN[@]}"; do [[ "$allowed" == *" $f "* ]] || usage_error; done
}
need_flags() {
  local f
  for f in "$@"; do [[ -n "${GIVEN[$f]:-}" ]] || usage_error; done
}
case "$MODE" in
  key-prefixes) only_flags ;;
  copy-and-prove | delete-destination)
    only_flags --expect-key-prefix --reject-key-prefix
    need_flags --expect-key-prefix --reject-key-prefix ;;
  verify)
    only_flags --expect-key-prefix --reject-key-prefix --receipt-sha256
    need_flags --expect-key-prefix --reject-key-prefix --receipt-sha256 ;;
  probe-legacy)
    only_flags --expect --expect-key-prefix --reject-key-prefix --poll --positive-control
    need_flags --expect
    # Exactly one prefix flag on a probe.
    [[ -n "$A_EXPECT_PREFIX" || -n "$A_REJECT_PREFIX" ]] || usage_error
    [[ -z "$A_EXPECT_PREFIX" || -z "$A_REJECT_PREFIX" ]] || usage_error
    if [[ "$A_PROBE" != refused ]]; then
      [[ -z "$A_POLL" && -z "$A_CONTROL" ]] || usage_error
    fi ;;
  state-meta)
    only_flags --side --expect-key-prefix --receipt-sha256 --receipt-serial --receipt-lineage
    need_flags --side --expect-key-prefix --receipt-sha256 --receipt-serial --receipt-lineage ;;
esac

# --- credentials -----------------------------------------------------------------------------------
# Read into shell variables, then removed from the exported environment, so tee, jq and the hashers
# never inherit them and curl receives them only through its -K channel.
MAIN_ID="${GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID:-}"
MAIN_SECRET="${GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY:-}"
READ_PRESENT=0
if [[ -n "${R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID+x}" || -n "${R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY+x}" ]]; then
  READ_PRESENT=1
fi
READ_ID="${R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID:-}"
READ_SECRET="${R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY:-}"
export -n "${MAIN_ID_NAME?}" "${MAIN_SECRET_NAME?}" "${READ_ID_NAME?}" "${READ_SECRET_NAME?}" 2>/dev/null || true
unset "$MAIN_ID_NAME" "$MAIN_SECRET_NAME" "$READ_ID_NAME" "$READ_SECRET_NAME"

[[ -n "$MAIN_ID" && -n "$MAIN_SECRET" ]] || die "error reason=credential-missing"
case "$MODE" in
  key-prefixes | copy-and-prove | verify | delete-destination)
    [[ -n "$READ_ID" && -n "$READ_SECRET" ]] || die "error reason=misfit"
    [[ "${READ_ID:0:8}" != "${MAIN_ID:0:8}" ]] || die "error reason=misfit" ;;
  probe-legacy | state-meta)
    [[ "$READ_PRESENT" == 0 ]] || die "error reason=misfit" ;;
esac
LOADED=("$MAIN_ID" "$MAIN_SECRET")
if [[ "$READ_PRESENT" == 1 ]]; then LOADED+=("$READ_ID" "$READ_SECRET"); fi
# ADR-280's refusal marker, on stderr; the reason is a fixed word, never the value.
for cred in "${LOADED[@]}"; do
  if [[ ! "$cred" =~ $CRED_RE ]]; then
    if [[ "$cred" == *[[:cntrl:]]* ]]; then cred_reason=control_char; else cred_reason=token_shape; fi
    printf 'SOLEUR_CREDENTIAL_REFUSED script=r2-state-move reason=%s\n' "$cred_reason" >&2
    exit 2
  fi
done

# The one test seam. Honoured only when every loaded credential is a synthesized fixture, so a real
# credential never reaches a stub.
if [[ -n "${R2_STATE_MOVE_TOOLDIR+x}" ]]; then
  tooldir="$R2_STATE_MOVE_TOOLDIR"
  for cred in "${LOADED[@]}"; do
    if [[ "$cred" != "$FIXTURE_PREFIX"* ]]; then
      say "error reason=test-seam"
      exit 78
      # shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
      : "${!:?refusal bypassed}"
    fi
  done
  if [[ "$tooldir" != /* || ! -d "$tooldir" ]]; then
    say "error reason=test-seam"
    exit 78
    # shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
    : "${!:?refusal bypassed}"
  fi
  T_CURL="$tooldir/curl"
  T_JQ="$tooldir/jq"
  T_SHA256SUM="$tooldir/sha256sum"
  T_MD5SUM="$tooldir/md5sum"
  T_TEE="$tooldir/tee"
  T_BASE64="$tooldir/base64"
  T_WC="$tooldir/wc"
  if [[ "${R2_STATE_MOVE_POLL_INTERVAL:-}" =~ ^(0|[1-9][0-9]{0,2})$ ]]; then
    POLL_SLEEP_SECONDS="$R2_STATE_MOVE_POLL_INTERVAL"
  fi
  unset tooldir
fi
unset cred
readonly T_CURL T_JQ T_SHA256SUM T_MD5SUM T_TEE T_BASE64 T_WC POLL_SLEEP_SECONDS

if [[ "$MODE" == key-prefixes ]]; then
  say "new_key_prefix=${MAIN_ID:0:8} legacy_read_prefix=${READ_ID:0:8}"
  exit 0
fi

# Key-prefix binding: printed, then checked, before any request.
say "loaded key_prefix=${MAIN_ID:0:8}"
if [[ -n "$A_EXPECT_PREFIX" && "${MAIN_ID:0:8}" != "$A_EXPECT_PREFIX" ]]; then die "error reason=key-prefix"; fi
if [[ -n "$A_REJECT_PREFIX" && "${MAIN_ID:0:8}" == "$A_REJECT_PREFIX" ]]; then die "error reason=key-prefix"; fi

# --- requests --------------------------------------------------------------------------------------
host_of() { if [[ "$1" == soleur ]]; then printf '%s' "$SOLEUR_HOST"; else printf '%s' "$LEGACY_HOST"; fi; }
object_url() { printf '%s/%s/%s' "$(host_of "$1")" "$STATE_BUCKET_NAME" "$STATE_OBJECT_KEY"; }

# r2_curl <id> <secret> <curl args>: the only curl call site. The pair goes on its own -K channel
# from a process substitution; env -i leaves curl nothing but PATH; --disable is first.
r2_curl() {
  local id="$1" secret="$2"
  shift 2
  /usr/bin/env -i PATH=/usr/bin:/bin "$T_CURL" --disable --proto =https --globoff --connect-timeout 10 --max-time 60 --noproxy '*' --aws-sigv4 "$SIGV4_SCOPE" -s \
    -K <(printf 'user = "%s:%s"\n' "$id" "$secret") "$@"
}

# The validator runs inside jq's try: a jq type error prints a prefix of the offending value, so
# errors are caught and stderr is discarded. It prints one line built only from checked shapes.
# shellcheck disable=SC2016  # $uuid, $vt, $vn, $l, $s and $v are jq variables, not shell ones
readonly JQ_VALIDATOR='try (
  if length != 1 or (.[0] | type) != "object" then "invalid"
  else .[0]
    | (if (.lineage | type) == "string" and (.lineage | test($uuid)) then .lineage else "bad" end) as $l
    | (if (.serial | type) == "number" and .serial >= 0 and .serial == (.serial | floor) and .serial < 1000000000000000
       then (.serial | tostring) else "bad" end) as $s
    | [.resources[] | select(.mode == "managed" and .type == $vt and .name == $vn and (has("module") | not))] as $r
    | (if ($r | length) == 1 and (($r[0].instances | length) == 1)
          and (($r[0].instances[0].attributes.private_key_pem | type) == "string")
       then "present" else "absent" end) as $v
    | "ok \($l) \($s) \($v)"
  end
) catch "invalid"'

hash_line() {
  local label="$1" tool="$2" h rc=0
  h="$("$tool")" || rc=$?
  printf '%s %s %s\n' "$label" "$rc" "${h%% *}"
}
count_line() {
  local n rc=0
  n="$("$T_WC" -c)" || rc=$?
  printf 'bytes %s %s\n' "$rc" "${n//[[:space:]]/}"
}
validate_line() {
  local out rc=0
  out="$("$T_JQ" -r -s --arg uuid "$UUID_RE" --arg vt "${VALIDATOR_ADDRESS%%.*}" --arg vn "${VALIDATOR_ADDRESS#*.}" "$JQ_VALIDATOR" 2>/dev/null)" || rc=$?
  [[ "$out" != *$'\n'* ]] || out="invalid"
  printf 'state %s %s\n' "$rc" "$out"
}

# stream_read <id> <secret> <url>: one GET whose bytes go straight into tee and from there into MD5,
# SHA-256, a byte count and the validator, each a process substitution whose pid is waited on.
# Prints labelled result lines only; run it inside a command substitution.
stream_read() {
  local id="$1" secret="$2" url="$3" w rc=0
  local f_md5 f_sha f_wc f_jq f_tee p_md5 p_sha p_wc p_jq p_tee tee_rc=0
  exec {f_md5}> >(hash_line md5 "$T_MD5SUM"); p_md5=$!
  exec {f_sha}> >(hash_line sha256 "$T_SHA256SUM"); p_sha=$!
  exec {f_wc}> >(count_line); p_wc=$!
  exec {f_jq}> >(validate_line); p_jq=$!
  exec {f_tee}> >("$T_TEE" "/dev/fd/$f_md5" "/dev/fd/$f_sha" "/dev/fd/$f_wc" "/dev/fd/$f_jq" >/dev/null); p_tee=$!
  w="$(r2_curl "$id" "$secret" --fail -o "/dev/fd/$f_tee" -w '%{http_code}|%header{etag}' "$url")" || rc=$?
  exec {f_tee}>&- {f_jq}>&- {f_wc}>&- {f_sha}>&- {f_md5}>&-
  # tee's status is reported: a tee killed by SIGPIPE (an early-exiting reader) leaves well-shaped
  # hashes of a truncated stream, so read_object refuses anything but 0.
  wait "$p_tee" || tee_rc=$?
  wait "$p_jq" || true
  wait "$p_wc" || true
  wait "$p_sha" || true
  wait "$p_md5" || true
  printf 'tee %s\n' "$tee_rc"
  printf 'curl %s %s\n' "$rc" "$w"
}

strip_etag() {
  local e="${1//&quot;/}"
  e="${e//\"/}"
  printf '%s' "$e"
}

# read_object <side> <id> <secret> [allow-404]: sets O_MD5 O_SHA O_BYTES O_STATE O_LINEAGE O_SERIAL
# O_VALIDATOR O_ETAG. Anything but a complete 200 with well-shaped hashes exits 2, except that a caller
# passing allow-404 gets O_STATE=absent back for a clean 404 (delete-destination only; ruling R-4).
# O_STATE is ok, invalid (the validator ran and said it is not a state: jq rc 0, or jq's input parse
# error rc 5 with no output; jq >= 1.7) or unreadable (any other jq outcome, including rc 2, a usage
# error, or no state line; rulings R-5, S-2).
read_object() {
  local side="$1" allow404="${4:-}" res rc=0 line code="000" etag="" curl_rc="" tee_rc="" f1 f2 f3
  local -a lines
  res="$(stream_read "$2" "$3" "$(object_url "$side")")" || rc=$?
  O_MD5="" O_SHA="" O_BYTES="" O_STATE="unreadable" O_LINEAGE="" O_SERIAL="" O_VALIDATOR="" O_ETAG=""
  mapfile -t lines < <(printf '%s\n' "$res")
  for line in "${lines[@]}"; do
    read -r f1 f2 f3 _ <<<"$line"
    case "$f1" in
      md5) [[ "$f2" == 0 ]] && O_MD5="${f3:-}" ;;
      sha256) [[ "$f2" == 0 ]] && O_SHA="${f3:-}" ;;
      bytes) [[ "$f2" == 0 ]] && O_BYTES="${f3:-}" ;;
      tee) tee_rc="$f2" ;;
      curl)
        curl_rc="$f2"
        code="${f3%%|*}"
        etag="${f3#*|}" ;;
      state)
        if [[ "$f2" == 0 ]]; then
          O_STATE="invalid"
          if [[ "$line" =~ ^state\ 0\ ok\ ([0-9a-f-]{36})\ ([0-9]{1,15})\ (present|absent)$ ]]; then
            O_LINEAGE="${BASH_REMATCH[1]}"
            O_SERIAL="${BASH_REMATCH[2]}"
            O_VALIDATOR="${BASH_REMATCH[3]}"
            if [[ "$O_LINEAGE" =~ $UUID_RE ]]; then O_STATE=ok; fi
          fi
        elif [[ "$f2" == 5 && -z "${f3:-}" ]]; then
          O_STATE="invalid"
        fi ;;
    esac
  done
  [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
  [[ "$rc" == 0 ]] || die "error code=$code reason=transfer side=$side"
  if [[ "$code" == 404 && "$allow404" == allow-404 && "$tee_rc" == 0 ]]; then O_STATE="absent"; return 0; fi
  if [[ "$code" != 200 ]]; then die "error code=$code side=$side"; fi
  [[ "$curl_rc" == 0 && "$tee_rc" == 0 ]] || die "error code=$code reason=transfer side=$side"
  if [[ ! "$O_MD5" =~ ^[0-9a-f]{32}$ || ! "$O_SHA" =~ ^[0-9a-f]{64}$ || ! "$O_BYTES" =~ ^[0-9]{1,15}$ ]]; then
    die "error reason=hash-shape side=$side"
  fi
  O_ETAG="$(strip_etag "$etag")"
}

# list_bucket <side> <id> <secret>: sets L_COUNT L_TRUNC L_KEYS L_SIZES L_ETAGS. The listing is not
# object bytes; a non-200 body is dropped except a bounded <Code>, because it can carry the full id.
list_bucket() {
  local side="$1" out rc=0 code body r2code=""
  out="$(r2_curl "$2" "$3" -o - -w '\n%{http_code}' "$(host_of "$side")/$STATE_BUCKET_NAME?list-type=2")" || rc=$?
  code="${out##*$'\n'}"
  body="${out%$'\n'*}"
  [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
  if [[ "$rc" != 0 || "$code" != 200 ]]; then
    if [[ "$body" =~ \<Code\>([A-Za-z]{1,64})\</Code\> ]]; then r2code=" r2code=${BASH_REMATCH[1]}"; fi
    die "error code=$code${r2code} side=$side"
  fi
  parse_listing "$body" || die "error code=200 reason=malformed-listing side=$side"
}

parse_listing() {
  local xml="$1" rest blk
  L_COUNT="" L_TRUNC="" L_KEYS=() L_SIZES=() L_ETAGS=()
  [[ "$xml" == *"<ListBucketResult"* && "$xml" == *"</ListBucketResult>" ]] || return 1
  [[ "$xml" =~ \<KeyCount\>([0-9]{1,6})\</KeyCount\> ]] || return 1
  L_COUNT="${BASH_REMATCH[1]}"
  [[ "$xml" =~ \<IsTruncated\>(true|false)\</IsTruncated\> ]] || return 1
  L_TRUNC="${BASH_REMATCH[1]}"
  rest="$xml"
  while [[ "$rest" == *"<Contents>"* ]]; do
    rest="${rest#*<Contents>}"
    [[ "$rest" == *"</Contents>"* ]] || return 1
    blk="${rest%%</Contents>*}"
    rest="${rest#*</Contents>}"
    [[ "$blk" =~ \<Key\>([^\<]{1,1024})\</Key\> ]] || return 1
    L_KEYS+=("${BASH_REMATCH[1]}")
    [[ "$blk" =~ \<Size\>([0-9]{1,15})\</Size\> ]] || return 1
    L_SIZES+=("${BASH_REMATCH[1]}")
    [[ "$blk" =~ \<ETag\>([^\<]{1,80})\</ETag\> ]] || return 1
    L_ETAGS+=("$(strip_etag "${BASH_REMATCH[1]}")")
  done
  ((${#L_KEYS[@]} == 10#$L_COUNT)) || return 1
}

# is_key_set: the last listing holds exactly the one state key and is not truncated (one object
# until P4, ruling R10).
is_key_set() {
  [[ "$L_TRUNC" == false && "${#L_KEYS[@]}" == 1 && "${L_KEYS[0]}" == "$STATE_OBJECT_KEY" ]]
}
etag_ok() { [[ "$1" =~ ^[0-9a-f]{32}(-[0-9]{1,5})?$ ]]; }

# head_object <side>: sets H_CODE H_ETAG H_DATE (signed HEAD, -o /dev/null, main pair).
head_object() {
  local out rc=0
  out="$(r2_curl "$MAIN_ID" "$MAIN_SECRET" -I -o /dev/null -w '%{http_code}|%header{etag}|%header{date}' "$(object_url "$1")")" || rc=$?
  H_CODE="${out%%|*}"
  out="${out#*|}"
  H_ETAG="$(strip_etag "${out%%|*}")"
  H_DATE="${out#*|}"
  [[ "$H_CODE" =~ ^[0-9]{3}$ ]] || H_CODE="000"
  if [[ "$rc" != 0 ]]; then H_CODE="000"; fi
}

# http_date_epoch <IMF-fixdate>: sets DATE_EPOCH; returns 1 on any other shape.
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

md5_base64() {
  local hex="$1" esc="" i
  for ((i = 0; i < 32; i += 2)); do esc+="\\x${hex:i:2}"; done
  printf '%b' "$esc" | "$T_BASE64"
}

# --- step 5 and step 6, shared by copy-and-prove and verify ----------------------------------------
# prove <reference sha256> [<lineage> <serial>]: re-download both sides; each limb is equal only when
# the Soleur object matches the reference and the legacy re-download on that limb. copy-and-prove
# also binds lineage and serial to GET #1; verify passes none and relies on the SHA-256 binding (D2).
# Nothing is read from the environment (ruling Q-L).
prove() {
  local ref="$1" want_lin="${2:-}" want_ser="${3:-}" d_sha d_state d_lin d_ser fails=0
  read_object soleur "$MAIN_ID" "$MAIN_SECRET"
  d_sha="$O_SHA" d_state="$O_STATE" d_lin="$O_LINEAGE" d_ser="$O_SERIAL"
  P_LINEAGE="$d_lin" P_SERIAL="$d_ser"
  read_object legacy "$READ_ID" "$READ_SECRET"
  if [[ "$d_sha" == "$ref" && "$d_sha" == "$O_SHA" ]]; then say "sha256 equal"; else say "sha256 differ"; fails=1; fi
  if [[ "$d_state" == ok && "$O_STATE" == ok && "$d_lin" == "$O_LINEAGE" && ( -z "$want_lin" || "$d_lin" == "$want_lin" ) ]]; then
    say "lineage equal"
  else
    say "lineage differ"; fails=1
  fi
  if [[ "$d_state" == ok && "$O_STATE" == ok && "$d_ser" == "$O_SERIAL" && ( -z "$want_ser" || "$d_ser" == "$want_ser" ) ]]; then
    say "serial equal"
  else
    say "serial differ"; fails=1
  fi
  ((fails == 0)) || exit 1
}

# relist <legacy size> <legacy etag>: step 6. Empty arguments mean "no earlier listing" (verify).
relist() {
  local want_size="$1" want_etag="$2" leg_size fails=0
  list_bucket legacy "$READ_ID" "$READ_SECRET"
  if is_key_set && [[ -z "$want_size" || ( "${L_SIZES[0]}" == "$want_size" && "${L_ETAGS[0]}" == "$want_etag" ) ]]; then
    if [[ -n "$want_size" ]]; then say "listing unchanged side=legacy"; else say "listing equal side=legacy"; fi
  else
    say "listing differ side=legacy"; fails=1
  fi
  leg_size="${L_SIZES[0]:-}"
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  if is_key_set && [[ "${L_SIZES[0]}" == "${want_size:-$leg_size}" ]]; then
    say "listing equal side=soleur"
  else
    say "listing differ side=soleur"; fails=1
  fi
  ((fails == 0)) || exit 1
}

# --- modes -----------------------------------------------------------------------------------------
mode_copy_and_prove() {
  local leg_size leg_etag g1_sha g1_md5 g1_lin g1_ser b64 out rc=0 get2="" put="" pipe=""
  # (1) The legacy listing is exactly the key set.
  list_bucket legacy "$READ_ID" "$READ_SECRET"
  is_key_set || die "refused reason=legacy-listing"
  leg_size="${L_SIZES[0]}"
  leg_etag="${L_ETAGS[0]}"
  etag_ok "$leg_etag" || die "refused reason=etag"
  say "listing ok side=legacy bytes=$leg_size etag=$leg_etag"
  # (2) The destination reads a positive KeyCount=0.
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  if [[ "$L_TRUNC" != false || "$L_COUNT" != 0 ]]; then die "refused reason=destination-not-empty"; fi
  say "listing empty side=soleur"
  # (3) GET #1, validated.
  read_object legacy "$READ_ID" "$READ_SECRET"
  [[ "$O_STATE" == ok ]] || die "refused reason=state"
  [[ "$O_VALIDATOR" == present ]] || die "refused reason=validator"
  [[ "$O_BYTES" == "$leg_size" ]] || die "refused reason=size"
  if [[ "$leg_etag" =~ ^[0-9a-f]{32}$ && "$O_MD5" != "$leg_etag" ]]; then die "refused reason=etag"; fi
  g1_sha="$O_SHA" g1_md5="$O_MD5" g1_lin="$O_LINEAGE" g1_ser="$O_SERIAL"
  say "validated bytes=$O_BYTES sha256=$g1_sha serial=$g1_ser lineage=$g1_lin"
  # (4) GET #2 streamed into a PUT that R2 refuses if any object appeared since the listing.
  b64="$(md5_base64 "$g1_md5")" || die "error reason=hash-shape side=legacy"
  [[ "$b64" =~ ^[A-Za-z0-9+/]{22}==$ ]] || die "error reason=hash-shape side=legacy"
  out="$(copy_stream "$b64")" || rc=$?
  [[ "$out" =~ (^|$'\n')get2\ ([0-9]{3})($'\n'|$) ]] && get2="${BASH_REMATCH[2]}"
  [[ "$out" =~ (^|$'\n')put\ ([0-9]{3})($'\n'|$) ]] && put="${BASH_REMATCH[2]}"
  [[ "$out" =~ (^|$'\n')pipe\ ([0-9]+\ [0-9]+)($'\n'|$) ]] && pipe="${BASH_REMATCH[2]}"
  [[ -n "$put" ]] || put="000"
  if [[ "$put" != 200 ]]; then
    # A failed GET #2 sends an empty or short body, which R2 then rejects: name the read, not the 400.
    if [[ "$get2" != 200 ]]; then die "error code=${get2:-000} reason=transfer side=legacy"; fi
    die "error code=$put"
  fi
  say "put code=200"
  if [[ "$get2" != 200 || "$pipe" != "0 0" ]]; then die "error code=${get2:-000} reason=transfer side=legacy"; fi
  # (5) Re-download both sides; bind to GET #1.
  prove "$g1_sha" "$g1_lin" "$g1_ser"
  # (6) Both listings again.
  relist "$leg_size" "$leg_etag"
  # (7) The receipt line. The last listing was the Soleur one, so its ETag is the copy's.
  etag_ok "${L_ETAGS[0]}" || die "error reason=etag side=soleur"
  say "copied sha256=$g1_sha serial=$g1_ser lineage=$g1_lin new_key_prefix=${MAIN_ID:0:8} etag=${L_ETAGS[0]}"
}

copy_stream() {
  local b64="$1" ps
  {
    # Both curl statuses are read in either branch: the pipeline's outcome is decided below.
    if r2_curl "$READ_ID" "$READ_SECRET" --fail -o - -w '%{stderr}get2 %{http_code}\n' "$(object_url legacy)" 2>&3 \
      | r2_curl "$MAIN_ID" "$MAIN_SECRET" -X PUT --data-binary @- -H "Content-MD5: $b64" -H 'If-None-Match: *' \
        -H 'Content-Type: application/octet-stream' -o /dev/null -w '\nput %{http_code}\n' "$(object_url soleur)"; then
      ps="${PIPESTATUS[0]} ${PIPESTATUS[1]}"
    else
      ps="${PIPESTATUS[0]} ${PIPESTATUS[1]}"
    fi
    printf 'pipe %s\n' "$ps"
  } 3>&1
}

mode_verify() {
  prove "$A_RECEIPT_SHA"
  relist "" ""
  etag_ok "${L_ETAGS[0]}" || die "error reason=etag side=soleur"
  say "verified sha256=$A_RECEIPT_SHA serial=$P_SERIAL lineage=$P_LINEAGE etag=${L_ETAGS[0]}"
}

mode_delete_destination() {
  local d_sha d_state d_lin d_ser d_etag reason=""
  # No destination object (the copy refused before its PUT): nothing to delete. Prove the bucket is
  # empty and stop, with no DELETE (ruling Q-E ii). Any other non-200 exits 2 inside read_object.
  read_object soleur "$MAIN_ID" "$MAIN_SECRET" allow-404
  if [[ "$O_STATE" == absent ]]; then
    list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
    if [[ "$L_TRUNC" != false || "$L_COUNT" != 0 ]]; then die "error reason=destination-not-empty side=soleur"; fi
    say "absent"
    say "listing empty side=soleur"
    exit 0
  fi
  d_sha="$O_SHA" d_state="$O_STATE" d_lin="$O_LINEAGE" d_ser="$O_SERIAL" d_etag="$O_ETAG"
  etag_ok "$d_etag" || die "refused reason=etag side=soleur"
  # A fresh legacy read; anything but a 200 has already exited 2.
  read_object legacy "$READ_ID" "$READ_SECRET"
  # Branch order (rulings R4, D1, Q-D, Q-E i, Q-F, R-5). Equal bytes delete nothing unique. A
  # destination the validator judged not a state is a broken copy, deletable only while legacy is a
  # state holding the key; an unreadable verdict on either side refuses. Otherwise same lineage, serial
  # not greater, and the legacy copy still holds the key.
  if [[ "$d_sha" == "$O_SHA" ]]; then
    reason="equal-sha256"
  elif [[ "$d_state" == invalid && "$O_STATE" == ok ]]; then
    [[ "$O_VALIDATOR" == present ]] || die "refused reason=validator"
    reason="destination-invalid"
  elif [[ "$O_STATE" != ok || "$d_state" != ok ]]; then
    die "refused reason=state-unreadable"
  elif [[ "$d_lin" != "$O_LINEAGE" ]]; then
    die "refused reason=lineage-differs"
  elif ((10#$d_ser > 10#$O_SERIAL)); then
    die "refused reason=destination-newer"
  else
    [[ "$O_VALIDATOR" == present ]] || die "refused reason=validator"
    reason="not-newer"
  fi
  # Unchanged since the check: R2 documents no conditional DeleteObject, so re-read the ETag.
  head_object soleur
  if [[ "$H_CODE" != 200 || "$H_ETAG" != "$d_etag" ]]; then die "refused reason=destination-changed"; fi
  say "delete-allowed reason=$reason"
  local out rc=0 code
  out="$(r2_curl "$MAIN_ID" "$MAIN_SECRET" -X DELETE -o /dev/null -w '%{http_code}' "$(object_url soleur)")" || rc=$?
  code="$out"
  [[ "$code" =~ ^[0-9]{3}$ && "$rc" == 0 ]] || code="000"
  if [[ "$code" != 204 && "$code" != 200 ]]; then die "error code=$code side=soleur"; fi
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  if [[ "$L_TRUNC" != false || "$L_COUNT" != 0 ]]; then die "error reason=delete-incomplete side=soleur"; fi
  say "listing empty side=soleur"
  say "deleted"
}

mode_probe_legacy() {
  local attempts=1 i now skew
  if [[ -n "$A_POLL" ]]; then attempts=$((10#$A_POLL / POLL_STEP_SECONDS + 1)); fi
  for ((i = 1; ; i++)); do
    head_object legacy
    case "$H_CODE" in
      200)
        if [[ "$A_PROBE" == open ]]; then say "open"; exit 0; fi
        if ((i >= attempts)); then say "STILL-OPEN"; exit 1; fi
        if ((POLL_SLEEP_SECONDS > 0)); then /usr/bin/sleep "$POLL_SLEEP_SECONDS"; fi ;;
      401 | 403)
        if [[ "$A_PROBE" == open ]]; then say "UNEXPECTED-REFUSED"; exit 1; fi
        http_date_epoch "$H_DATE" || die "error code=$H_CODE reason=date-unreadable"
        now="$EPOCHSECONDS"
        skew=$((now - DATE_EPOCH))
        ((skew < 0)) && skew=$((-skew))
        ((skew <= CLOCK_SKEW_MAX)) || die "error code=$H_CODE reason=clock"
        if [[ "$A_CONTROL" == soleur ]]; then
          head_object soleur
          [[ "$H_CODE" == 200 ]] || die "error code=$H_CODE reason=control side=soleur"
        fi
        say "refused"
        exit 0 ;;
      *) die "error code=$H_CODE" ;;
    esac
  done
}

mode_state_meta() {
  local side="$A_SIDE"
  read_object "$side" "$MAIN_ID" "$MAIN_SECRET"
  if [[ "$O_SHA" == "$A_RECEIPT_SHA" ]]; then
    # The ETag is what the owner's dashboard quote is matched against before a delete (ruling Q-A).
    etag_ok "$O_ETAG" || die "error reason=etag side=$side"
    say "before-boundary etag=$O_ETAG"
    exit 0
  fi
  if [[ "$O_STATE" == ok && "$O_LINEAGE" == "$A_RECEIPT_LINEAGE" ]] && ((10#$O_SERIAL > 10#$A_RECEIPT_SERIAL)); then
    say "after-boundary serial=$O_SERIAL"
    exit 0
  fi
  say "unknown"
  exit 1
}

case "$MODE" in
  copy-and-prove) mode_copy_and_prove ;;
  verify) mode_verify ;;
  delete-destination) mode_delete_destination ;;
  probe-legacy) mode_probe_legacy ;;
  state-meta) mode_state_meta ;;
esac
