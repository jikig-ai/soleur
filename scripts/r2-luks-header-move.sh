#!/usr/bin/env bash
# scripts/r2-luks-header-move.sh — Dedicated P5 (#13199) LUKS2 header escrow R2 move,
# 5-target C4 scope probe, non-root /dev/shm cryptsetup restore-proof, Doppler credential
# overwrite, and P4-28 rollback wrapper.
#
# Binding CTO rulings P5-1..P5-7, P4-22, P4-28; CLO rulings L1-L3, L5, L6b-L6c.
# Pure S3-SigV4 + local Doppler CLI only. Zero SSH. Zero Cloudflare REST API calls.

# --- Step 0: Fail-closed hardening BEFORE anything else -------------------------------------------
set -euo pipefail
case "$-" in
  *x*)
    printf 'SOLEUR_HARDENING_REFUSED\n' >&2
    exit 78
    ;;
esac
umask 077
ulimit -c 0 2>/dev/null || true

# Refuse BASH_XTRACEFD, non-privileged shell, or bash < 5
if [[ -n "${BASH_XTRACEFD:-}" ]] || [[ "${BASH_VERSINFO[0]:-0}" -lt 5 ]]; then
  printf 'SOLEUR_HARDENING_REFUSED\n' >&2
  exit 78
fi
if [[ "${-}" != *p* ]]; then
  printf 'SOLEUR_HARDENING_REFUSED_NOPRIV\n' >&2
  exit 78
fi

# Reject any inherited env var that can redirect TLS/HTTP/Doppler or inject shell startup
check_redirect_env() {
  local v
  for v in \
    DOPPLER_API_HOST DOPPLER_DASHBOARD_HOST DOPPLER_TOKEN_FILE \
    DOPPLER_NO_VERIFY_TLS DOPPLER_VERIFY_TLS DOPPLER_CONFIGURATION DOPPLER_CONFIG_DIR \
    HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy \
    CURL_CA_BUNDLE CURL_HOME SSL_CERT_FILE SSL_CERT_DIR SSLKEYLOGFILE OPENSSL_CONF \
    HOSTALIASES LOCALDOMAIN RES_OPTIONS \
    BASH_ENV ENV LD_PRELOAD LD_LIBRARY_PATH; do
    if [[ -n "${!v:-}" ]]; then
      printf 'error reason=redirect-env var=%s\n' "$v" >&2
      exit 78
    fi
  done
}

# --- Immutable constants (CTO P5-2, P5-4, P5-6) ---------------------------------------------------
readonly LEGACY_ACCOUNT_ID="4d5ba6f096b2686fbdd404167dd4e125"
readonly SOLEUR_ACCOUNT_ID="66d4f93f7397f196544e9fe84c3557c2"
readonly LEGACY_HOST="https://${LEGACY_ACCOUNT_ID}.r2.cloudflarestorage.com"
readonly SOLEUR_HOST="https://${SOLEUR_ACCOUNT_ID}.r2.cloudflarestorage.com"

readonly WEB1_BUCKET="soleur-workspaces-luks-header"
readonly WEB_BUCKET="soleur-workspaces-luks-header-web"
readonly TFSTATE_BUCKET="soleur-terraform-state"
readonly TFSTATE_PRIV_BUCKET="soleur-terraform-state-privileged"
readonly TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"

readonly FORBIDDEN_ADMIN_PREFIX="bb4a334a"
readonly FIXTURE_PREFIX="f170"
readonly FIXTURE_SUFFIX="f170f170f170"
readonly POLL_CAP_MAX=600

readonly KEY_ALLOWLIST_RE='^workspaces-luks-header-([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\.img$'
readonly KID_RE='^[0-9a-f]{32}$'
readonly SEC_RE='^[0-9a-f]{64}$'
readonly PREFIX_RE='^[0-9a-f]{8}$'
readonly SHA256_RE='^[0-9a-f]{64}$'
readonly ETAG_RE='^[0-9a-f]{32}(-[0-9]{1,5})?$'
readonly SINGLE_ETAG_RE='^[0-9a-f]{32}$'
readonly ISO_UTC_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$'

# --- Closed-grammar output emitter (CLO L6c redaction: zero secrets/headers/full-UUIDs/kids) -----
# Every token emitted through say() MUST belong to the closed vocabulary below.
say() {
  local line="$*" tok
  for tok in $line; do
    case "$tok" in
      key-prefixes|inventory|copied|verified|before-boundary|after-boundary|unknown|open|refused|STILL-OPEN|UNEXPECTED-REFUSED|UNEXPECTED-OPEN|scope-ok|restore_proof=ok|restore-item|overwritten|deleted|listing-empty|error) ;;
      bucket_class=web1|bucket_class=web) ;;
      side=legacy|side=soleur) ;;
      config=prd_workspaces_luks|config=prd_workspaces_luks_web) ;;
      source=soleur|source=legacy) ;;
      target=legacy-own|target=soleur-sibling|target=soleur-tfstate|target=soleur-tfstate-priv|target=soleur-tfstate-pr-readable) ;;
      luks_version=2|header_restore=ok|header_restore=fail|uuid_match=equal|uuid_match=differ|passphrase_test=ok|passphrase_test=mismatch|passphrase_test=fail|neg_control=refused|neg_control=UNEXPECTED-OK|activity=unchanged) ;;
      index=[0-9]*|count=[0-9]*|matched_count=[0-9]*|bytes=[0-9]*|code=[0-9][0-9][0-9])
        if ! [[ "$tok" =~ ^(index|count|matched_count|bytes)=[0-9]{1,12}$|^code=[0-9]{3}$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
        fi ;;
      uuid_prefix=*|key_prefix=*|soleur_prefix=*|legacy_prefix=*)
        if ! [[ "$tok" =~ ^(uuid_prefix|key_prefix|soleur_prefix|legacy_prefix)=[0-9a-f]{8}$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
        fi ;;
      sha256=*|manifest=*)
        if ! [[ "$tok" =~ ^(sha256|manifest)=[0-9a-f]{64}$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
        fi ;;
      etag=*|legacy_etag=*)
        if ! [[ "$tok" =~ ^(etag|legacy_etag)=([0-9a-f]{32}(-[0-9]{1,5})?|none)$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
        fi ;;
      activity_at=*)
        if ! [[ "${tok#activity_at=}" =~ $ISO_UTC_RE ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
        fi ;;
      reason=*)
        if ! [[ "$tok" =~ ^reason=[a-z0-9-]+$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
        fi ;;
      label=*)
        if ! [[ "$tok" =~ ^label=[a-z0-9-]+$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
        fi ;;
      written=WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY) ;;
      *)
        printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
        exit 78 ;;
    esac
  done
  printf '%s\n' "$line"
}

die() {
  local rc="$1"; shift
  say "error $*" >&2
  exit "$rc"
}

usage_error() {
  printf 'error reason=usage\n' >&2
  exit 2
}

# --- Global redirect-env guard BEFORE any subcommand runs -----------------------------------------
check_redirect_env

# --- Pinned absolute coreutils & tool paths -------------------------------------------------------
T_CURL="/usr/bin/curl"
T_CRYPTSETUP="/usr/sbin/cryptsetup"
if [[ ! -x "$T_CRYPTSETUP" && -x "/usr/bin/cryptsetup" ]]; then
  T_CRYPTSETUP="/usr/bin/cryptsetup"
fi
T_SHA256SUM="/usr/bin/sha256sum"
T_MD5SUM="/usr/bin/md5sum"
T_JQ="/usr/bin/jq"
T_DOPPLER=""
T_BASE64="/usr/bin/base64"
T_STAT="/usr/bin/stat"
T_TRUNCATE="/usr/bin/truncate"
T_FINDMNT="/usr/bin/findmnt"
T_DF="/usr/bin/df"
T_SHRED="/usr/bin/shred"
T_ENV="/usr/bin/env"
T_GREP="/usr/bin/grep"
T_SED="/usr/bin/sed"
T_SORT="/usr/bin/sort"
T_HEAD="/usr/bin/head"
T_DATE="/usr/bin/date"
T_MKTEMP="/usr/bin/mktemp"
T_CHMOD="/usr/bin/chmod"
T_SLEEP="/usr/bin/sleep"
T_RM="/usr/bin/rm"

# --- /dev/shm tmpfs scratch management (zero persistent disk writes) ------------------------------
SHM_WORK=""
cleanup_shm() {
  if [[ -n "$SHM_WORK" && -d "$SHM_WORK" ]]; then
    local f
    shopt -s nullglob dotglob
    for f in "$SHM_WORK"/*; do
      if [[ -f "$f" && ! -L "$f" ]]; then
        "$T_SHRED" -u "$f" 2>/dev/null || "$T_RM" -f "$f" 2>/dev/null || true
      else
        "$T_RM" -rf "$f" 2>/dev/null || true
      fi
    done
    shopt -u nullglob dotglob
    "$T_RM" -rf "$SHM_WORK" 2>/dev/null || true
  fi
  SHM_WORK=""
}
trap cleanup_shm EXIT
trap 'cleanup_shm; trap - INT; kill -INT $$' INT
trap 'cleanup_shm; trap - TERM; kill -TERM $$' TERM

SHM_BASE="/dev/shm"
FIXTURE_SEAM_ACTIVE=0

init_shm_dir() {
  local base="$SHM_BASE" fstype
  if [[ ! -d "$base" || -L "$base" ]]; then
    die 2 "reason=shm-missing"
  fi
  fstype="$("$T_FINDMNT" -n -o FSTYPE --target "$base" 2>/dev/null || true)"
  if [[ "$fstype" != "tmpfs" ]]; then
    die 2 "reason=not-tmpfs"
  fi
  SHM_WORK="$("$T_MKTEMP" -d "${base}/r2lhm-XXXXXXXX")" || die 2 "reason=shm-mktemp"
  "$T_CHMOD" 0700 "$SHM_WORK" || die 2 "reason=shm-chmod"
}

check_shm_space() {
  local need_bytes="$1" avail_kb avail_bytes
  avail_kb="$("$T_DF" -Pk "$SHM_WORK" 2>/dev/null | /usr/bin/awk 'NR==2 {print $4}' || true)"
  if ! [[ "$avail_kb" =~ ^[0-9]+$ ]]; then
    die 2 "reason=shm-space-unreadable"
  fi
  avail_bytes=$((avail_kb * 1024))
  if ((avail_bytes < need_bytes)); then
    die 2 "reason=shm-insufficient-space"
  fi
}

# --- Argument parsing -----------------------------------------------------------------------------
(($# >= 1)) || usage_error
MODE="$1"
shift

A_CLASS=""
A_SIDE=""
A_EXPECT=""
A_POLL=0
A_STAGED=0
A_LIVE_SOLEUR=0
A_EXPECT_PREFIX=""
A_REJECT_PREFIX=""
A_MANIFEST=""
A_CONFIG=""
A_SOURCE="soleur"

declare -A GIVEN=()

while (($# > 0)); do
  flag="$1"
  case "$flag" in
    --staged)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_STAGED=1; shift ;;
    --live-soleur)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_LIVE_SOLEUR=1; shift ;;
    --bucket-class|--side|--expect|--poll|--expect-key-prefix|--reject-key-prefix|--receipt-manifest|--config|--source)
      (($# >= 2)) || usage_error
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1
      val="$2"
      shift 2
      case "$flag" in
        --bucket-class) [[ "$val" == web1 || "$val" == web ]] || usage_error; A_CLASS="$val" ;;
        --side) [[ "$val" == legacy || "$val" == soleur ]] || usage_error; A_SIDE="$val" ;;
        --expect) [[ "$val" == open || "$val" == refused ]] || usage_error; A_EXPECT="$val" ;;
        --poll)
          if ! [[ "$val" =~ ^[1-9][0-9]{0,2}$ ]] || ! ((10#$val <= POLL_CAP_MAX)); then
            usage_error
          fi
          A_POLL="$val" ;;
        --expect-key-prefix) [[ "$val" =~ $PREFIX_RE ]] || usage_error; A_EXPECT_PREFIX="$val" ;;
        --reject-key-prefix) [[ "$val" =~ $PREFIX_RE ]] || usage_error; A_REJECT_PREFIX="$val" ;;
        --receipt-manifest) [[ "$val" =~ $SHA256_RE ]] || usage_error; A_MANIFEST="$val" ;;
        --config) [[ "$val" == prd_workspaces_luks || "$val" == prd_workspaces_luks_web ]] || usage_error; A_CONFIG="$val" ;;
        --source) [[ "$val" == soleur || "$val" == legacy ]] || usage_error; A_SOURCE="$val" ;;
      esac ;;
    *) usage_error ;;
  esac
done

# Per-mode flag allowlist: reject any flag not explicitly permitted for the active mode
only_flags() {
  local allowed=" $* " f
  for f in "${!GIVEN[@]}"; do
    if [[ "$allowed" != *" $f "* ]]; then
      usage_error
    fi
  done
}

# --- Bucket class validation ----------------------------------------------------------------------
resolve_bucket() {
  case "$A_CLASS" in
    web1|web) : ;;
    *) usage_error ;;
  esac
}

# --- Tool resolution (test seam honoured ONLY when EVERY loaded secret carries 64-bit fixture sentinel)
resolve_tools() {
  local all_fixture=1 k
  if (($# == 0)); then all_fixture=0; fi
  for k in "$@"; do
    if [[ "$k" != "${FIXTURE_PREFIX}"*"${FIXTURE_SUFFIX}" ]]; then
      all_fixture=0
    fi
  done

  if [[ -n "${R2_LUKS_MOVE_TOOLDIR:-}" || -n "${R2_LUKS_MOVE_SHM_DIR:-}" ]]; then
    if ((all_fixture != 1)); then
      printf 'error reason=test-seam-refused\n' >&2
      exit 78
    fi
    if [[ -n "${R2_LUKS_MOVE_TOOLDIR:-}" ]]; then
      if [[ "${R2_LUKS_MOVE_TOOLDIR}" != /* || ! -d "${R2_LUKS_MOVE_TOOLDIR}" ]]; then
        printf 'error reason=test-seam-refused\n' >&2
        exit 78
      fi
      [[ -x "${R2_LUKS_MOVE_TOOLDIR}/curl" ]] && T_CURL="${R2_LUKS_MOVE_TOOLDIR}/curl"
      [[ -x "${R2_LUKS_MOVE_TOOLDIR}/doppler" ]] && T_DOPPLER="${R2_LUKS_MOVE_TOOLDIR}/doppler"
    fi
    if [[ -n "${R2_LUKS_MOVE_SHM_DIR:-}" ]]; then
      if [[ "${R2_LUKS_MOVE_SHM_DIR}" != /* || ! -d "${R2_LUKS_MOVE_SHM_DIR}" ]]; then
        printf 'error reason=test-seam-refused\n' >&2
        exit 78
      fi
      SHM_BASE="${R2_LUKS_MOVE_SHM_DIR}"
    fi
    FIXTURE_SEAM_ACTIVE=1
  fi

  if [[ -z "$T_DOPPLER" ]]; then
    if [[ -x "/usr/bin/doppler" ]]; then
      T_DOPPLER="/usr/bin/doppler"
    elif [[ -x "/usr/local/bin/doppler" ]]; then
      T_DOPPLER="/usr/local/bin/doppler"
    elif [[ -n "${HOME:-}" && -f "${HOME}/.local/bin/doppler" && ! -L "${HOME}/.local/bin/doppler" && -O "${HOME}/.local/bin/doppler" && -x "${HOME}/.local/bin/doppler" ]]; then
      T_DOPPLER="${HOME}/.local/bin/doppler"
    fi
  fi
  PATH="/usr/bin:/bin"
  export PATH
}

# --- Credential loading, validation, and environment scrubbing ------------------------------------
scrub_cred_env() {
  local v
  for v in \
    P5_WEB1_SOLEUR_ACCESS_KEY_ID P5_WEB1_SOLEUR_SECRET_ACCESS_KEY \
    P5_WEB1_LEGACY_READ_ACCESS_KEY_ID P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY \
    P5_WEB_SOLEUR_ACCESS_KEY_ID P5_WEB_SOLEUR_SECRET_ACCESS_KEY \
    P5_WEB_LEGACY_READ_ACCESS_KEY_ID P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY \
    WORKSPACES_HEADER_R2_ACCESS_KEY_ID WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY \
    WORKSPACES_LUKS_KEY; do
    export -n "${v?}" 2>/dev/null || true
    unset "$v" 2>/dev/null || true
  done
}

validate_pair() {
  local kid="$1" sec="$2" label="$3" _clr="0"
  [[ -n "$kid" && -n "$sec" ]] || die 2 "reason=missing-creds label=$label"
  [[ "$kid" =~ $KID_RE ]] || die 2 "reason=bad-key-id label=$label"
  [[ "$sec" =~ $SEC_RE ]] || die 2 "reason=bad-secret label=$label"
  if [[ "${kid:0:8}" == "$FORBIDDEN_ADMIN_PREFIX" ]]; then
    die 2 "reason=forbidden-admin-token label=$label"
  fi
  # Clear BASH_REMATCH so no 64-hex secret lingers in shell state
  [[ "$_clr" =~ ^0$ ]] || true
}

check_prefix_constraints() {
  local kid="$1"
  local pref="${kid:0:8}"
  if [[ -n "$A_EXPECT_PREFIX" && "$pref" != "$A_EXPECT_PREFIX" ]]; then
    die 2 "reason=prefix-mismatch key_prefix=$pref"
  fi
  if [[ -n "$A_REJECT_PREFIX" && "$pref" == "$A_REJECT_PREFIX" ]]; then
    die 2 "reason=prefix-rejected key_prefix=$pref"
  fi
}

SOLEUR_KID="" SOLEUR_SEC=""
LEGACY_KID="" LEGACY_SEC=""
LIVE_KID="" LIVE_SEC=""

load_staged_soleur() {
  if [[ "$A_CLASS" == web1 ]]; then
    SOLEUR_KID="${P5_WEB1_SOLEUR_ACCESS_KEY_ID:-}"
    SOLEUR_SEC="${P5_WEB1_SOLEUR_SECRET_ACCESS_KEY:-}"
  else
    SOLEUR_KID="${P5_WEB_SOLEUR_ACCESS_KEY_ID:-}"
    SOLEUR_SEC="${P5_WEB_SOLEUR_SECRET_ACCESS_KEY:-}"
  fi
  validate_pair "$SOLEUR_KID" "$SOLEUR_SEC" "staged-soleur"
}

load_staged_legacy() {
  if [[ "$A_CLASS" == web1 ]]; then
    LEGACY_KID="${P5_WEB1_LEGACY_READ_ACCESS_KEY_ID:-}"
    LEGACY_SEC="${P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY:-}"
  else
    LEGACY_KID="${P5_WEB_LEGACY_READ_ACCESS_KEY_ID:-}"
    LEGACY_SEC="${P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY:-}"
  fi
  validate_pair "$LEGACY_KID" "$LEGACY_SEC" "staged-legacy"
}

load_live_pair() {
  LIVE_KID="${WORKSPACES_HEADER_R2_ACCESS_KEY_ID:-}"
  LIVE_SEC="${WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY:-}"
  validate_pair "$LIVE_KID" "$LIVE_SEC" "live"
}

# --- Pure bash + /usr/bin/base64 Content-MD5 from 32-hex MD5 (zero python3) -----------------------
md5_b64_from_hex() {
  local hex="$1" esc="" i
  for ((i = 0; i < 32; i += 2)); do
    esc+="\\x${hex:i:2}"
  done
  printf '%b' "$esc" | "$T_BASE64"
}

# --- S3 SigV4 curl helper (credentials delivered via -K /dev/fd/3 only, never argv; env -i) ------
# Usage: s3_req <side:legacy|soleur> <role:soleur|legacy|live> <bucket_slot:own|sibling|tfstate|tfstate-priv|tfstate-pr-readable> <method> <path_or_query> <hdr_out> <body_out> [extra curl args...]
# Every host and bucket is resolved internally from readonly constants (never env-settable).
s3_req() {
  local side="$1" role="$2" slot="$3" method="$4" path_q="$5" hdr_out="$6" body_out="$7"
  shift 7
  local host kid sec bucket url cfg_f code
  case "$side" in
    legacy) host="$LEGACY_HOST" ;;
    soleur) host="$SOLEUR_HOST" ;;
    *) die 2 "reason=bad-side" ;;
  esac
  case "$role" in
    soleur) kid="$SOLEUR_KID"; sec="$SOLEUR_SEC" ;;
    legacy) kid="$LEGACY_KID"; sec="$LEGACY_SEC" ;;
    live)   kid="$LIVE_KID";   sec="$LIVE_SEC" ;;
    *) die 2 "reason=bad-role" ;;
  esac
  case "$slot" in
    own)
      if [[ "$A_CLASS" == web1 ]]; then bucket="$WEB1_BUCKET"; else bucket="$WEB_BUCKET"; fi ;;
    sibling)
      if [[ "$A_CLASS" == web1 ]]; then bucket="$WEB_BUCKET"; else bucket="$WEB1_BUCKET"; fi ;;
    tfstate)             bucket="$TFSTATE_BUCKET" ;;
    tfstate-priv)        bucket="$TFSTATE_PRIV_BUCKET" ;;
    tfstate-pr-readable) bucket="$TFSTATE_PR_READABLE_BUCKET" ;;
    *) die 2 "reason=bad-slot" ;;
  esac
  url="${host}/${bucket}${path_q}"
  # Never redirect into an unguarded $cfg_f path (avoid other-cmdsubst redirect hit): pass via fd 3 pipe/subshell?
  # Actually mktemp -d /dev/shm/... is classified cleanly when literal; keep $base check explicit.
  cfg_f="$(/usr/bin/mktemp "${SHM_WORK}/curl-cfg.XXXXXXXX")"
  "$T_CHMOD" 0600 "$cfg_f"
  printf 'user = "%s:%s"\n' "$kid" "$sec" | /usr/bin/tee "$cfg_f" >/dev/null

  local -a env_cmd=("$T_ENV" -i "PATH=/usr/bin:/bin")
  if ((FIXTURE_SEAM_ACTIVE == 1)) && [[ -n "${FAKE_R2_STORE:-}" ]]; then
    env_cmd+=("FAKE_R2_STORE=${FAKE_R2_STORE}")
  fi

  local -a curl_args=(
    --disable --proto '=https' --proto-redir '=https' --noproxy '*'
    --silent --connect-timeout 10 --max-time 120 --aws-sigv4 'aws:amz:auto:s3'
    -K /dev/fd/3
    -X "$method"
    -D "$hdr_out"
    -o "$body_out"
    -w '%{http_code}'
    "$@"
    "$url"
  )
  code="$("${env_cmd[@]}" "$T_CURL" "${curl_args[@]}" 3<"$cfg_f" 2>/dev/null || echo "000")"
  "$T_SHRED" -u "$cfg_f" 2>/dev/null || "$T_RM" -f "$cfg_f" 2>/dev/null || true
  if ! [[ "$code" =~ ^[0-9]{3}$ ]]; then
    code="000"
  fi
  printf '%s' "$code"
}

# --- HTTP header parsers (keep LAST header block; tolerant of no space after colon) ---------------
parse_etag() {
  local hdr_f="$1" raw
  raw="$(/usr/bin/awk '
    BEGIN { val = "" }
    {
      line = $0
      sub(/\r$/, "", line)
      low = tolower(line)
      if (low ~ /^etag:/) {
        sub(/^[^:]*:[[:space:]]*/, "", line)
        gsub(/"/, "", line)
        gsub(/[[:space:]]+$/, "", line)
        val = tolower(line)
      }
    }
    END { print val }
  ' "$hdr_f")"
  if [[ -n "$raw" && "$raw" =~ $ETAG_RE ]]; then
    printf '%s' "$raw"
  else
    printf ''
  fi
}

date_check() {
  local hdr_f="$1" d_str srv_epoch now_epoch diff
  d_str="$(/usr/bin/awk '
    BEGIN { val = "" }
    {
      line = $0
      sub(/\r$/, "", line)
      low = tolower(line)
      if (low ~ /^date:/) {
        sub(/^[^:]*:[[:space:]]*/, "", line)
        gsub(/[[:space:]]+$/, "", line)
        val = line
      }
    }
    END { print val }
  ' "$hdr_f")"
  [[ -n "$d_str" ]] || { printf 'unreadable'; return 0; }
  srv_epoch="$("$T_DATE" -u -d "$d_str" +%s 2>/dev/null || true)"
  [[ "$srv_epoch" =~ ^[0-9]+$ ]] || { printf 'unreadable'; return 0; }
  now_epoch="$("$T_DATE" -u +%s)"
  diff=$((now_epoch - srv_epoch))
  ((diff < 0)) && diff=$((-diff))
  if ((diff > 180)); then
    printf 'clock'
  else
    printf 'ok'
  fi
}

# --- Strict ListObjectsV2 XML parser (fails closed on malformed/truncated/empty 200 XML) ----------
LIST_KEYS=()
LIST_KEY_COUNT=0
LIST_PARSE_ERR=""

parse_list_xml() {
  local body_f="$1" allow_empty="$2" flat trunc key_count
  LIST_KEYS=()
  LIST_KEY_COUNT=0
  LIST_PARSE_ERR=""

  flat="$(/usr/bin/awk '{ gsub(/\r/, ""); printf "%s", $0 }' "$body_f" 2>/dev/null || true)"
  if [[ -z "$flat" || "$flat" != *"<ListBucketResult"* || "$flat" != *"</ListBucketResult>"* ]]; then
    LIST_PARSE_ERR="malformed-listing"
    return 1
  fi
  trunc="$(printf '%s' "$flat" | "$T_GREP" -oE '<IsTruncated>[^<]+</IsTruncated>' | "$T_HEAD" -n 1 | "$T_SED" 's/<[^>]*>//g' || true)"
  if [[ "$trunc" == "true" ]]; then
    LIST_PARSE_ERR="truncated"
    return 1
  elif [[ "$trunc" != "false" ]]; then
    LIST_PARSE_ERR="malformed-listing"
    return 1
  fi
  key_count="$(printf '%s' "$flat" | "$T_GREP" -oE '<KeyCount>[0-9]{1,6}</KeyCount>' | "$T_HEAD" -n 1 | "$T_SED" 's/<[^>]*>//g' || true)"
  if ! [[ "$key_count" =~ ^[0-9]{1,6}$ ]]; then
    LIST_PARSE_ERR="malformed-listing"
    return 1
  fi
  LIST_KEY_COUNT=$((10#$key_count))

  local keys_parsed k
  keys_parsed="$(printf '%s' "$flat" | /usr/bin/awk '
    {
      s = $0
      while (match(s, /<Contents>.*<\/Contents>/)) {
        idx = index(s, "<Contents>")
        s = substr(s, idx + 10)
        eidx = index(s, "</Contents>")
        if (eidx == 0) { print "__MALFORMED__"; exit }
        blk = substr(s, 1, eidx - 1)
        s = substr(s, eidx + 11)
        k1 = index(blk, "<Key>")
        k2 = index(blk, "</Key>")
        if (k1 == 0 || k2 == 0 || k2 <= k1 + 5) { print "__MALFORMED__"; exit }
        k = substr(blk, k1 + 5, k2 - k1 - 5)
        if (index(k, "<") > 0 || index(k, "&") > 0) { print "__MALFORMED__"; exit }
        print k
      }
    }
  ' | LC_ALL=C "$T_SORT")"

  while IFS= read -r k; do
    [[ -n "$k" ]] || continue
    if [[ "$k" == "__MALFORMED__" ]]; then
      LIST_PARSE_ERR="malformed-listing"
      return 1
    fi
    if ! [[ "$k" =~ $KEY_ALLOWLIST_RE ]]; then
      LIST_PARSE_ERR="unknown-key"
      return 1
    fi
    LIST_KEYS+=("$k")
  done < <(printf '%s\n' "$keys_parsed")

  if ((${#LIST_KEYS[@]} != LIST_KEY_COUNT)); then
    LIST_PARSE_ERR="malformed-listing"
    return 1
  fi
  if ((${#LIST_KEYS[@]} == 0)) && [[ "$allow_empty" != "yes" ]]; then
    LIST_PARSE_ERR="empty-listing"
    return 1
  fi
  return 0
}

list_bucket() {
  local side="$1" role="$2" allow_empty="$3"
  local hdr_f="$SHM_WORK/list.hdr" body_f="$SHM_WORK/list.xml" code
  code="$(s3_req "$side" "$role" "own" GET "?list-type=2" "$hdr_f" "$body_f")"
  if [[ "$code" != "200" ]]; then
    die 2 "code=$code reason=list-failed side=$side"
  fi
  if ! parse_list_xml "$body_f" "$allow_empty"; then
    local err_rc=1
    [[ "$LIST_PARSE_ERR" == "malformed-listing" ]] && err_rc=2
    die "$err_rc" "reason=$LIST_PARSE_ERR side=$side"
  fi
}

key_uuid_prefix() {
  local k="$1"
  if [[ "$k" =~ $KEY_ALLOWLIST_RE ]]; then
    local u="${BASH_REMATCH[1],,}"
    printf '%s' "${u:0:8}"
  else
    die 1 "reason=unknown-key"
  fi
}

# Manifest hashes LC_ALL=C-sorted "<key> <bytes> <sha256>" lines (zero key leak: only SHA-256 emitted)
compute_manifest() {
  local lines="$1"
  printf '%s' "$lines" | "$T_SHA256SUM" | /usr/bin/awk '{print $1}'
}

assert_distinct_pair_prefixes() {
  local kid_a="$1" kid_b="$2"
  if [[ "${kid_a:0:8}" == "${kid_b:0:8}" ]]; then
    die 2 "reason=same-prefix"
  fi
}

# --- Mode: key-prefixes ---------------------------------------------------------------------------
do_key_prefixes() {
  only_flags --bucket-class --staged --expect-key-prefix --reject-key-prefix
  resolve_bucket
  if ((A_STAGED == 1)); then
    load_staged_soleur
    load_staged_legacy
    scrub_cred_env
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
    assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
    check_prefix_constraints "$SOLEUR_KID"
    say "key-prefixes bucket_class=$A_CLASS soleur_prefix=${SOLEUR_KID:0:8} legacy_prefix=${LEGACY_KID:0:8}"
  else
    load_live_pair
    scrub_cred_env
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
    say "key-prefixes bucket_class=$A_CLASS key_prefix=${LIVE_KID:0:8}"
  fi
}

# --- Mode: inventory ------------------------------------------------------------------------------
do_inventory() {
  only_flags --bucket-class --side --staged --expect-key-prefix --reject-key-prefix
  resolve_bucket
  [[ -n "$A_SIDE" ]] || usage_error
  local role allow_empty="no"
  if ((A_STAGED == 1)); then
    if [[ "$A_SIDE" == soleur ]]; then
      load_staged_soleur; scrub_cred_env; role="soleur"
      resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
      check_prefix_constraints "$SOLEUR_KID"
      allow_empty="yes"
    else
      load_staged_legacy; scrub_cred_env; role="legacy"
      resolve_tools "$LEGACY_KID" "$LEGACY_SEC"
      check_prefix_constraints "$LEGACY_KID"
    fi
  else
    load_live_pair; scrub_cred_env; role="live"
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
    [[ "$A_SIDE" == soleur ]] && allow_empty="yes"
  fi
  init_shm_dir
  list_bucket "$A_SIDE" "$role" "$allow_empty"
  local idx=0 k up
  for k in "${LIST_KEYS[@]}"; do
    idx=$((idx + 1))
    up="$(key_uuid_prefix "$k")"
    say "inventory bucket_class=$A_CLASS side=$A_SIDE index=$idx uuid_prefix=$up"
  done
  say "inventory bucket_class=$A_CLASS side=$A_SIDE count=${#LIST_KEYS[@]}"
}

# --- Mode: copy -----------------------------------------------------------------------------------
do_copy() {
  only_flags --bucket-class --expect-key-prefix --reject-key-prefix
  resolve_bucket
  load_staged_soleur
  load_staged_legacy
  scrub_cred_env
  resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir

  # Precondition: Soleur destination MUST be empty (fail closed on non-empty or malformed listing)
  list_bucket "soleur" "soleur" "yes"
  if ((${#LIST_KEYS[@]} > 0)); then
    die 2 "reason=destination-not-empty bucket_class=$A_CLASS count=${#LIST_KEYS[@]}"
  fi

  # List legacy (must be non-empty, all keys in allowlist)
  list_bucket "legacy" "legacy" "no"
  local -a keys=("${LIST_KEYS[@]}")

  local idx=0 manifest_lines="" k up leg_hdr leg_f put_hdr put_out code sz sha md5_hex md5_b64 leg_etag sol_etag
  for k in "${keys[@]}"; do
    idx=$((idx + 1))
    up="$(key_uuid_prefix "$k")"
    leg_hdr="$SHM_WORK/leg_${idx}.hdr"
    leg_f="$SHM_WORK/leg_${idx}.img"
    put_hdr="$SHM_WORK/put_${idx}.hdr"
    put_out="$SHM_WORK/put_${idx}.out"

    # Require at least 48 MiB free in /dev/shm before downloading header bytes
    check_shm_space 50331648

    code="$(s3_req "legacy" "legacy" "own" GET "/${k}" "$leg_hdr" "$leg_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-legacy-failed index=$idx"
    sz="$("$T_STAT" -c '%s' "$leg_f")"
    ((sz > 0)) || die 1 "reason=empty-object index=$idx"
    check_shm_space $((sz * 3))
    sha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    md5_hex="$("$T_MD5SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    md5_b64="$(md5_b64_from_hex "$md5_hex")"
    leg_etag="$(parse_etag "$leg_hdr")"
    if [[ -z "$leg_etag" ]]; then
      die 2 "reason=bad-legacy-etag index=$idx"
    fi
    if [[ "$leg_etag" =~ $SINGLE_ETAG_RE && "$leg_etag" != "$md5_hex" ]]; then
      die 1 "reason=legacy-etag-mismatch index=$idx"
    fi

    code="$(s3_req "soleur" "soleur" "own" PUT "/${k}" "$put_hdr" "$put_out" \
      -H "Content-MD5: ${md5_b64}" \
      -H "x-amz-content-sha256: ${sha}" \
      -T "$leg_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=put-soleur-failed index=$idx"
    sol_etag="$(parse_etag "$put_hdr")"
    if [[ -z "$sol_etag" || "$sol_etag" != "$md5_hex" ]]; then
      die 1 "reason=etag-mismatch index=$idx"
    fi

    "$T_SHRED" -u "$leg_f" 2>/dev/null || "$T_RM" -f "$leg_f"
    "$T_RM" -f "$leg_hdr" "$put_hdr" "$put_out"
    manifest_lines+="${k} ${sz} ${sha}"$'\n'
    say "copied bucket_class=$A_CLASS index=$idx uuid_prefix=$up bytes=$sz sha256=$sha etag=$sol_etag legacy_etag=$leg_etag"
  done

  # Post-copy relist on both sides confirming no key arrived/vanished mid-copy
  list_bucket "legacy" "legacy" "no"
  local -a post_leg=("${LIST_KEYS[@]}")
  list_bucket "soleur" "soleur" "no"
  local -a post_sol=("${LIST_KEYS[@]}")
  if ((${#post_leg[@]} != ${#keys[@]} || ${#post_sol[@]} != ${#keys[@]})); then
    die 1 "reason=post-copy-listing-changed bucket_class=$A_CLASS"
  fi
  local i
  for ((i = 0; i < ${#keys[@]}; i++)); do
    if [[ "${post_leg[$i]}" != "${keys[$i]}" || "${post_sol[$i]}" != "${keys[$i]}" ]]; then
      die 1 "reason=post-copy-listing-changed bucket_class=$A_CLASS"
    fi
  done

  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  say "copied bucket_class=$A_CLASS count=${#keys[@]} manifest=$manifest"
}

# --- Mode: verify ---------------------------------------------------------------------------------
do_verify() {
  only_flags --bucket-class --receipt-manifest --expect-key-prefix --reject-key-prefix
  resolve_bucket
  load_staged_soleur
  load_staged_legacy
  scrub_cred_env
  resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir

  list_bucket "legacy" "legacy" "no"
  local -a leg_keys=("${LIST_KEYS[@]}")
  list_bucket "soleur" "soleur" "no"
  local -a sol_keys=("${LIST_KEYS[@]}")

  if ((${#leg_keys[@]} != ${#sol_keys[@]})); then
    die 1 "reason=key-set-differ bucket_class=$A_CLASS"
  fi
  local i
  for ((i = 0; i < ${#leg_keys[@]}; i++)); do
    if [[ "${leg_keys[$i]}" != "${sol_keys[$i]}" ]]; then
      die 1 "reason=key-set-differ bucket_class=$A_CLASS"
    fi
  done

  local idx=0 manifest_lines="" k up leg_hdr leg_f sol_hdr sol_f code leg_sz sol_sz leg_sha sol_sha sol_md5 leg_etag sol_etag
  for k in "${leg_keys[@]}"; do
    idx=$((idx + 1))
    up="$(key_uuid_prefix "$k")"
    leg_hdr="$SHM_WORK/vleg_${idx}.hdr"; leg_f="$SHM_WORK/vleg_${idx}.img"
    sol_hdr="$SHM_WORK/vsol_${idx}.hdr"; sol_f="$SHM_WORK/vsol_${idx}.img"

    check_shm_space 50331648

    code="$(s3_req "legacy" "legacy" "own" GET "/${k}" "$leg_hdr" "$leg_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-legacy-failed index=$idx"
    leg_sz="$("$T_STAT" -c '%s' "$leg_f")"
    ((leg_sz > 0)) || die 1 "reason=empty-object index=$idx"
    check_shm_space $((leg_sz * 3))

    code="$(s3_req "soleur" "soleur" "own" GET "/${k}" "$sol_hdr" "$sol_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-soleur-failed index=$idx"
    sol_sz="$("$T_STAT" -c '%s' "$sol_f")"
    ((sol_sz > 0)) || die 1 "reason=empty-object index=$idx"

    leg_sha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    sol_md5="$("$T_MD5SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    leg_etag="$(parse_etag "$leg_hdr")"
    sol_etag="$(parse_etag "$sol_hdr")"

    # Multipart legacy ETags (<32hex>-N from aws s3 cp on >=8 MiB headers) are valid;
    # cross-side integrity is proven by bytes + SHA-256, and Soleur single-part PUT ETag must equal MD5.
    if [[ -z "$leg_etag" || -z "$sol_etag" ]]; then
      die 2 "reason=bad-etag index=$idx"
    fi
    if [[ "$leg_etag" =~ $SINGLE_ETAG_RE && "$leg_etag" != "$sol_md5" ]]; then
      die 1 "reason=differ index=$idx"
    fi
    if [[ "$leg_sz" != "$sol_sz" || "$leg_sha" != "$sol_sha" || "$sol_etag" != "$sol_md5" ]]; then
      die 1 "reason=differ index=$idx"
    fi

    "$T_SHRED" -u "$leg_f" "$sol_f" 2>/dev/null || "$T_RM" -f "$leg_f" "$sol_f"
    "$T_RM" -f "$leg_hdr" "$sol_hdr"
    manifest_lines+="${k} ${sol_sz} ${sol_sha}"$'\n'
    say "verified bucket_class=$A_CLASS index=$idx uuid_prefix=$up bytes=$sol_sz sha256=$sol_sha etag=$sol_etag legacy_etag=$leg_etag"
  done

  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  if [[ -n "$A_MANIFEST" && "$manifest" != "$A_MANIFEST" ]]; then
    die 1 "reason=manifest-differ bucket_class=$A_CLASS"
  fi
  say "verified bucket_class=$A_CLASS count=${#leg_keys[@]} manifest=$manifest"
}

# --- Mode: boundary-check -------------------------------------------------------------------------
do_boundary_check() {
  only_flags --bucket-class --side --staged --receipt-manifest --expect-key-prefix --reject-key-prefix
  resolve_bucket
  [[ -n "$A_SIDE" && -n "$A_MANIFEST" ]] || usage_error
  local role
  if ((A_STAGED == 1)); then
    if [[ "$A_SIDE" == soleur ]]; then
      load_staged_soleur; scrub_cred_env; role="soleur"
      resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
      check_prefix_constraints "$SOLEUR_KID"
    else
      load_staged_legacy; scrub_cred_env; role="legacy"
      resolve_tools "$LEGACY_KID" "$LEGACY_SEC"
      check_prefix_constraints "$LEGACY_KID"
    fi
  else
    load_live_pair; scrub_cred_env; role="live"
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
  fi
  init_shm_dir

  # Single ListObjectsV2 request; emit unknown on non-200 or malformed XML, after-boundary on count=0
  local hdr_f="$SHM_WORK/blist.hdr" body_f="$SHM_WORK/blist.xml" code
  code="$(s3_req "$A_SIDE" "$role" "own" GET "?list-type=2" "$hdr_f" "$body_f")"
  if [[ "$code" != "200" ]]; then
    say "unknown bucket_class=$A_CLASS side=$A_SIDE code=$code"
    exit 1
  fi
  if ! parse_list_xml "$body_f" "yes"; then
    say "unknown bucket_class=$A_CLASS side=$A_SIDE reason=$LIST_PARSE_ERR"
    exit 1
  fi
  if ((${#LIST_KEYS[@]} == 0)); then
    say "after-boundary bucket_class=$A_CLASS side=$A_SIDE count=0"
    exit 1
  fi

  local idx=0 manifest_lines="" k f h sz sha
  for k in "${LIST_KEYS[@]}"; do
    idx=$((idx + 1))
    h="$SHM_WORK/b_${idx}.hdr"; f="$SHM_WORK/b_${idx}.img"
    check_shm_space 50331648
    code="$(s3_req "$A_SIDE" "$role" "own" GET "/${k}" "$h" "$f")"
    if [[ "$code" != "200" ]]; then
      say "unknown bucket_class=$A_CLASS side=$A_SIDE code=$code index=$idx"
      exit 1
    fi
    sz="$("$T_STAT" -c '%s' "$f")"
    sha="$("$T_SHA256SUM" "$f" | /usr/bin/awk '{print $1}')"
    "$T_SHRED" -u "$f" 2>/dev/null || "$T_RM" -f "$f"
    "$T_RM" -f "$h"
    manifest_lines+="${k} ${sz} ${sha}"$'\n'
  done

  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  if [[ "$manifest" == "$A_MANIFEST" ]]; then
    say "before-boundary bucket_class=$A_CLASS side=$A_SIDE count=${#LIST_KEYS[@]} manifest=$manifest"
    exit 0
  else
    say "after-boundary bucket_class=$A_CLASS side=$A_SIDE count=${#LIST_KEYS[@]} manifest=$manifest"
    exit 1
  fi
}

# --- Mode: probe-legacy ---------------------------------------------------------------------------
do_probe_legacy() {
  only_flags --bucket-class --expect --poll --expect-key-prefix --reject-key-prefix
  resolve_bucket
  [[ -n "$A_EXPECT" ]] || usage_error
  if ((A_POLL > 0)) && [[ "$A_EXPECT" != "refused" ]]; then
    usage_error
  fi
  load_live_pair
  scrub_cred_env
  resolve_tools "$LIVE_KID" "$LIVE_SEC"
  check_prefix_constraints "$LIVE_KID"
  init_shm_dir

  local start_s now_s elapsed code hdr_f body_f dchk
  start_s="$("$T_DATE" +%s)"
  hdr_f="$SHM_WORK/pleg.hdr"; body_f="$SHM_WORK/pleg.xml"
  while :; do
    code="$(s3_req "legacy" "live" "own" GET "?list-type=2" "$hdr_f" "$body_f")"
    if [[ "$A_EXPECT" == "open" ]]; then
      if [[ "$code" == "200" ]]; then
        say "open bucket_class=$A_CLASS key_prefix=${LIVE_KID:0:8}"
        exit 0
      elif [[ "$code" == "401" || "$code" == "403" ]]; then
        say "UNEXPECTED-REFUSED bucket_class=$A_CLASS code=$code"
        exit 1
      else
        die 2 "code=$code reason=probe-failed"
      fi
    else
      if [[ "$code" == "401" || "$code" == "403" ]]; then
        dchk="$(date_check "$hdr_f")"
        case "$dchk" in
          ok)
            say "refused bucket_class=$A_CLASS key_prefix=${LIVE_KID:0:8} code=$code"
            exit 0 ;;
          clock)
            die 2 "reason=clock code=$code" ;;
          *)
            die 2 "reason=date-unreadable code=$code" ;;
        esac
      fi
      now_s="$("$T_DATE" +%s)"
      elapsed=$((now_s - start_s))
      if ((A_POLL == 0 || elapsed >= A_POLL)); then
        if [[ "$code" == "200" ]]; then
          say "STILL-OPEN bucket_class=$A_CLASS code=$code"
          exit 1
        else
          die 2 "code=$code reason=probe-failed"
        fi
      fi
      "$T_SLEEP" 5
    fi
  done
}

# --- Mode: probe-scope (5-target C4 negative isolation + own-bucket positive control) -------------
do_probe_scope() {
  only_flags --bucket-class --staged --expect-key-prefix --reject-key-prefix
  resolve_bucket
  local role pref
  if ((A_STAGED == 1)); then
    load_staged_soleur; scrub_cred_env; role="soleur"; pref="${SOLEUR_KID:0:8}"
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
    check_prefix_constraints "$SOLEUR_KID"
  else
    load_live_pair; scrub_cred_env; role="live"; pref="${LIVE_KID:0:8}"
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
  fi
  init_shm_dir

  local hdr_f="$SHM_WORK/ps.hdr" body_f="$SHM_WORK/ps.xml" code
  # Positive control: own Soleur bucket MUST return 200
  code="$(s3_req "soleur" "$role" "own" GET "?list-type=2" "$hdr_f" "$body_f")"
  if [[ "$code" != "200" ]]; then
    die 2 "code=$code reason=control bucket_class=$A_CLASS"
  fi

  # 5 negative targets (literal side + slot args so every curl destination is statically pinned)
  _neg_one() {
    local name="$1" side="$2" slot="$3" tcode dchk
    tcode="$(s3_req "$side" "$role" "$slot" GET "?list-type=2" "$hdr_f" "$body_f")"
    if [[ "$tcode" == "401" || "$tcode" == "403" ]]; then
      dchk="$(date_check "$hdr_f")"
      case "$dchk" in
        ok) return 0 ;;
        clock) die 2 "reason=clock target=$name code=$tcode" ;;
        *) die 2 "reason=date-unreadable target=$name code=$tcode" ;;
      esac
    elif [[ "$tcode" == "200" ]]; then
      say "UNEXPECTED-OPEN bucket_class=$A_CLASS target=$name code=$tcode"
      exit 1
    else
      die 2 "code=$tcode reason=probe-failed target=$name"
    fi
  }

  _neg_one "legacy-own"                 "legacy" "own"
  _neg_one "soleur-sibling"             "soleur" "sibling"
  _neg_one "soleur-tfstate"             "soleur" "tfstate"
  _neg_one "soleur-tfstate-priv"        "soleur" "tfstate-priv"
  _neg_one "soleur-tfstate-pr-readable" "soleur" "tfstate-pr-readable"

  say "scope-ok bucket_class=$A_CLASS key_prefix=$pref"
}

# --- Mode: restore-proof (env-driven, non-root /dev/shm cryptsetup, P5-3 & P5-6) -----------------
do_restore_proof() {
  only_flags --bucket-class --staged --receipt-manifest --expect-key-prefix --reject-key-prefix
  resolve_bucket
  local role luks_key="${WORKSPACES_LUKS_KEY:-}"
  [[ -n "$luks_key" ]] || die 2 "reason=missing-passphrase"

  if ((A_STAGED == 1)); then
    load_staged_soleur; scrub_cred_env; role="soleur"
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$luks_key"
    check_prefix_constraints "$SOLEUR_KID"
  else
    load_live_pair; scrub_cred_env; role="live"
    resolve_tools "$LIVE_KID" "$LIVE_SEC" "$luks_key"
    check_prefix_constraints "$LIVE_KID"
    # Live Step 7 MUST verify WORKSPACES_HEADER_R2_ENDPOINT equals SOLEUR_HOST (fail closed if unset)
    if [[ "${WORKSPACES_HEADER_R2_ENDPOINT:-}" != "$SOLEUR_HOST" ]]; then
      die 2 "reason=endpoint-mismatch"
    fi
  fi
  [[ -x "$T_CRYPTSETUP" ]] || die 2 "reason=cryptsetup-missing"

  init_shm_dir
  list_bucket "soleur" "$role" "no"
  local -a keys=("${LIST_KEYS[@]}")
  local n=${#keys[@]}

  local idx=0 matched=0 manifest_lines="" k key_uuid up hdr_f hdr_h tgt_f code sz sha etag
  local dump_out dump_ver dump_uuid dump_cipher pos_rc neg_rc pass_verdict
  for k in "${keys[@]}"; do
    idx=$((idx + 1))
    if [[ "$k" =~ $KEY_ALLOWLIST_RE ]]; then
      key_uuid="${BASH_REMATCH[1],,}"
      up="${key_uuid:0:8}"
    else
      die 1 "reason=unknown-key index=$idx"
    fi

    hdr_h="$SHM_WORK/rp_${idx}.hdr"
    hdr_f="$SHM_WORK/rp_${idx}.img"
    tgt_f="$SHM_WORK/rp_${idx}.target.img"

    check_shm_space 67108864

    code="$(s3_req "soleur" "$role" "own" GET "/${k}" "$hdr_h" "$hdr_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-soleur-failed index=$idx"

    sz="$("$T_STAT" -c '%s' "$hdr_f")"
    ((sz > 0)) || die 1 "reason=empty-header index=$idx"
    # Headroom: hdr_f + materialized target (sz + 16 MiB) during shred + 4 MiB margin
    check_shm_space $((sz * 2 + 16777216 + 4194304))

    sha="$("$T_SHA256SUM" "$hdr_f" | /usr/bin/awk '{print $1}')"
    etag="$(parse_etag "$hdr_h")"
    [[ -n "$etag" ]] || die 2 "reason=bad-etag index=$idx"
    manifest_lines+="${k} ${sz} ${sha}"$'\n'

    "$T_TRUNCATE" -s $((sz + 16777216)) "$tgt_f"
    if ! "$T_CRYPTSETUP" luksHeaderRestore "$tgt_f" \
      --header-backup-file "$hdr_f" --batch-mode --disable-locks >/dev/null 2>&1; then
      die 1 "header_restore=fail index=$idx"
    fi

    dump_out="$("$T_CRYPTSETUP" luksDump --disable-locks "$tgt_f" 2>/dev/null || true)"
    # Use pipe (never <<<) so bash 5.0 never spills raw luksDump to $TMPDIR
    dump_ver="$(printf '%s\n' "$dump_out" | /usr/bin/awk '/^Version:/ {print $2; exit}')"
    dump_uuid="$(printf '%s\n' "$dump_out" | /usr/bin/awk '/^UUID:/ {print tolower($2); exit}')"
    dump_cipher="$(printf '%s\n' "$dump_out" | /usr/bin/awk '/cipher:/ {print $2; exit}')"
    dump_out=""

    if [[ "$dump_ver" != "2" ]]; then
      die 1 "reason=not-luks2 index=$idx"
    fi
    if [[ "$dump_uuid" != "$key_uuid" ]]; then
      die 1 "uuid_match=differ index=$idx"
    fi
    if [[ "$dump_cipher" != "aes-xts-plain64" ]]; then
      die 1 "reason=cipher-mismatch index=$idx"
    fi

    # Positive passphrase test (stdin only, never argv/disk; rc=0 match, rc=2 wrong key, else fail)
    pos_rc=0
    printf '%s' "$luks_key" | "$T_CRYPTSETUP" open --test-passphrase --disable-locks \
      --key-file - "$tgt_f" >/dev/null 2>&1 || pos_rc=$?
    case "$pos_rc" in
      0)
        matched=$((matched + 1))
        pass_verdict="ok" ;;
      2)
        pass_verdict="mismatch" ;;
      *)
        die 1 "passphrase_test=fail index=$idx" ;;
    esac

    # Negative control: guaranteed-wrong passphrase MUST fail with exit code 2
    neg_rc=0
    printf '%s' "wrong-${luks_key}-negctrl" | "$T_CRYPTSETUP" open --test-passphrase --disable-locks \
      --key-file - "$tgt_f" >/dev/null 2>&1 || neg_rc=$?
    if ((neg_rc != 2)); then
      die 1 "neg_control=UNEXPECTED-OK index=$idx"
    fi

    "$T_SHRED" -u "$hdr_f" "$tgt_f" 2>/dev/null || "$T_RM" -f "$hdr_f" "$tgt_f"
    "$T_RM" -f "$hdr_h"

    say "restore-item bucket_class=$A_CLASS index=$idx uuid_prefix=$up bytes=$sz sha256=$sha etag=$etag luks_version=2 header_restore=ok uuid_match=equal passphrase_test=$pass_verdict neg_control=refused"
  done

  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  if [[ -n "$A_MANIFEST" && "$manifest" != "$A_MANIFEST" ]]; then
    die 1 "reason=manifest-differ bucket_class=$A_CLASS"
  fi
  if ((matched == 0)); then
    die 1 "reason=zero-passphrase-matches bucket_class=$A_CLASS count=$n"
  fi

  say "restore_proof=ok bucket_class=$A_CLASS count=$n matched_count=$matched manifest=$manifest"
}

# --- Mode: overwrite-doppler (secret-first, --config resume, --source soleur|legacy, #14209-safe) -
newest_activity_id_and_ts() {
  local cfg="$1" act_json
  # doppler activity is workplace-wide and accepts NO -p/--project flag (verified via `doppler activity --help`)
  act_json="$("$T_DOPPLER" activity --json 2>/dev/null || true)"
  # shellcheck disable=SC2016
  printf '%s' "$act_json" | "$T_JQ" -r --arg cfg "$cfg" '
    (if type == "array" then . else (.logs // []) end)
    | [.[] | select(((.project // .enclave_project // "") == "soleur")
        and ((.text // "") | test("secrets in " + $cfg + " of soleur project ")))]
    | .[0] // {}
    | [(.id // ""), (.created_at // "")] | @tsv
  ' 2>/dev/null || true
}

overwrite_one_config() {
  local cfg="$1" kid="$2" sec="$3"
  local cur_kid cur_sec changed=0 pre_line pre_id post_line post_id post_ts
  cur_kid="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_ACCESS_KEY_ID -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  cur_sec="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -p soleur -c "$cfg" --plain 2>/dev/null || true)"

  pre_line="$(newest_activity_id_and_ts "$cfg")"
  pre_id="${pre_line%%$'\t'*}"

  # 1. Secret FIRST (stdin piping — never argv)
  if [[ "$cur_sec" != "$sec" ]]; then
    if ! printf '%s' "$sec" | "$T_DOPPLER" secrets set WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -p soleur -c "$cfg" --silent >/dev/null 2>&1; then
      die 2 "reason=write-secret-failed config=$cfg"
    fi
    changed=1
  fi

  # 2. Key ID SECOND (emit written= sentinel if this fails after secret write)
  if [[ "$cur_kid" != "$kid" ]]; then
    if ! printf '%s' "$kid" | "$T_DOPPLER" secrets set WORKSPACES_HEADER_R2_ACCESS_KEY_ID -p soleur -c "$cfg" --silent >/dev/null 2>&1; then
      if ((changed == 1)); then
        die 2 "reason=write-key-id-failed config=$cfg written=WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY"
      else
        die 2 "reason=write-key-id-failed config=$cfg"
      fi
    fi
    changed=1
  fi

  # Readback verification
  local rb_kid rb_sec
  rb_kid="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_ACCESS_KEY_ID -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  rb_sec="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  if [[ "$rb_sec" != "$sec" || "$rb_kid" != "$kid" ]]; then
    die 2 "reason=readback-mismatch config=$cfg"
  fi

  # Activity log verification against pre-write baseline ID (#14209-safe project+config regex)
  post_line="$(newest_activity_id_and_ts "$cfg")"
  post_id="${post_line%%$'\t'*}"
  post_ts="${post_line#*$'\t'}"
  [[ "$post_line" == *$'\t'* ]] || post_ts=""

  if ((changed == 0)); then
    if [[ "$post_id" == "$pre_id" ]]; then
      say "overwritten config=$cfg source=$A_SOURCE key_prefix=${kid:0:8} activity=unchanged"
    elif [[ -n "$post_ts" && "$post_ts" =~ $ISO_UTC_RE ]]; then
      say "overwritten config=$cfg source=$A_SOURCE key_prefix=${kid:0:8} activity_at=$post_ts"
    else
      say "overwritten config=$cfg source=$A_SOURCE key_prefix=${kid:0:8} activity=unchanged"
    fi
  else
    if [[ -n "$post_id" && "$post_id" != "$pre_id" && -n "$post_ts" && "$post_ts" =~ $ISO_UTC_RE ]]; then
      say "overwritten config=$cfg source=$A_SOURCE key_prefix=${kid:0:8} activity_at=$post_ts"
    else
      die 2 "reason=activity-missing config=$cfg"
    fi
  fi
}

do_overwrite_doppler() {
  only_flags --config --source --expect-key-prefix --reject-key-prefix
  local -a pair_cfgs=() pair_kids=() pair_secs=() all_creds=()
  local w1_id w1_sec web_id web_sec
  if [[ "$A_SOURCE" == "soleur" ]]; then
    w1_id="${P5_WEB1_SOLEUR_ACCESS_KEY_ID:-}"
    w1_sec="${P5_WEB1_SOLEUR_SECRET_ACCESS_KEY:-}"
    web_id="${P5_WEB_SOLEUR_ACCESS_KEY_ID:-}"
    web_sec="${P5_WEB_SOLEUR_SECRET_ACCESS_KEY:-}"
  else
    w1_id="${P5_WEB1_LEGACY_READ_ACCESS_KEY_ID:-}"
    w1_sec="${P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY:-}"
    web_id="${P5_WEB_LEGACY_READ_ACCESS_KEY_ID:-}"
    web_sec="${P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY:-}"
  fi
  scrub_cred_env

  if [[ -z "$A_CONFIG" || "$A_CONFIG" == "prd_workspaces_luks" ]]; then
    validate_pair "$w1_id" "$w1_sec" "web1-${A_SOURCE}"
    pair_cfgs+=("prd_workspaces_luks"); pair_kids+=("$w1_id"); pair_secs+=("$w1_sec")
    all_creds+=("$w1_id" "$w1_sec")
  fi
  if [[ -z "$A_CONFIG" || "$A_CONFIG" == "prd_workspaces_luks_web" ]]; then
    validate_pair "$web_id" "$web_sec" "web-${A_SOURCE}"
    pair_cfgs+=("prd_workspaces_luks_web"); pair_kids+=("$web_id"); pair_secs+=("$web_sec")
    all_creds+=("$web_id" "$web_sec")
  fi
  if ((${#pair_cfgs[@]} == 2)); then
    assert_distinct_pair_prefixes "${pair_kids[0]}" "${pair_kids[1]}"
  fi
  if [[ -n "$A_EXPECT_PREFIX" || -n "$A_REJECT_PREFIX" ]]; then
    if ((${#pair_cfgs[@]} == 1)); then
      check_prefix_constraints "${pair_kids[0]}"
    else
      usage_error
    fi
  fi

  resolve_tools "${all_creds[@]}"
  [[ -n "$T_DOPPLER" && -x "$T_DOPPLER" ]] || die 2 "reason=doppler-missing"

  local i
  for ((i = 0; i < ${#pair_cfgs[@]}; i++)); do
    overwrite_one_config "${pair_cfgs[$i]}" "${pair_kids[$i]}" "${pair_secs[$i]}"
  done
}

# --- Mode: delete-destination (two-pass verify-all-then-delete + HEAD ETag TOCTOU check) ----------
do_delete_destination() {
  only_flags --bucket-class --live-soleur --expect-key-prefix --reject-key-prefix
  resolve_bucket
  local sol_role sol_kid
  load_staged_legacy
  if ((A_LIVE_SOLEUR == 1)); then
    load_live_pair; scrub_cred_env; sol_role="live"; sol_kid="$LIVE_KID"
    resolve_tools "$LIVE_KID" "$LIVE_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  else
    load_staged_soleur; scrub_cred_env; sol_role="soleur"; sol_kid="$SOLEUR_KID"
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  fi
  assert_distinct_pair_prefixes "$sol_kid" "$LEGACY_KID"
  check_prefix_constraints "$sol_kid"
  init_shm_dir

  list_bucket "soleur" "$sol_role" "yes"
  local -a sol_keys=("${LIST_KEYS[@]}")
  if ((${#sol_keys[@]} == 0)); then
    say "listing-empty side=soleur bucket_class=$A_CLASS"
    exit 0
  fi

  # Pass 1: verify EVERY key exists on legacy with identical SHA-256 (ZERO DELETEs issued in Pass 1!)
  local -a verified_etags=()
  local idx=0 k leg_h leg_f sol_h sol_f code leg_sha sol_sha sol_etag
  for k in "${sol_keys[@]}"; do
    idx=$((idx + 1))
    leg_h="$SHM_WORK/dleg_${idx}.hdr"; leg_f="$SHM_WORK/dleg_${idx}.img"
    sol_h="$SHM_WORK/dsol_${idx}.hdr"; sol_f="$SHM_WORK/dsol_${idx}.img"

    check_shm_space 50331648

    code="$(s3_req "legacy" "legacy" "own" GET "/${k}" "$leg_h" "$leg_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=legacy-missing index=$idx"
    code="$(s3_req "soleur" "$sol_role" "own" GET "/${k}" "$sol_h" "$sol_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=soleur-get-failed index=$idx"

    leg_sha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    sol_etag="$(parse_etag "$sol_h")"
    "$T_SHRED" -u "$leg_f" "$sol_f" 2>/dev/null || "$T_RM" -f "$leg_f" "$sol_f"
    "$T_RM" -f "$leg_h" "$sol_h"

    if [[ -z "$sol_etag" ]]; then
      die 2 "reason=bad-etag index=$idx"
    fi
    if [[ "$leg_sha" != "$sol_sha" ]]; then
      die 2 "reason=destination-differs-from-legacy index=$idx"
    fi
    verified_etags+=("$sol_etag")
  done

  # Pass 2: pre-DELETE HEAD ETag TOCTOU check + DELETE (only after ALL 1..N passed Pass 1)
  local i head_h head_b head_etag del_h del_b
  for ((i = 0; i < ${#sol_keys[@]}; i++)); do
    idx=$((i + 1))
    k="${sol_keys[$i]}"
    head_h="$SHM_WORK/dhead_${idx}.hdr"; head_b="$SHM_WORK/dhead_${idx}.out"
    code="$(s3_req "soleur" "$sol_role" "own" HEAD "/${k}" "$head_h" "$head_b")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=destination-changed index=$idx"
    head_etag="$(parse_etag "$head_h")"
    "$T_RM" -f "$head_h" "$head_b"
    if [[ "$head_etag" != "${verified_etags[$i]}" ]]; then
      die 2 "reason=destination-changed index=$idx"
    fi

    del_h="$SHM_WORK/ddel_${idx}.hdr"; del_b="$SHM_WORK/ddel_${idx}.out"
    code="$(s3_req "soleur" "$sol_role" "own" DELETE "/${k}" "$del_h" "$del_b")"
    [[ "$code" == "204" || "$code" == "200" ]] || die 2 "code=$code reason=delete-failed index=$idx"
    "$T_RM" -f "$del_h" "$del_b"
  done

  # Verify Soleur bucket is now KeyCount=0 via strict XML parse
  list_bucket "soleur" "$sol_role" "yes"
  if ((${#LIST_KEYS[@]} > 0)); then
    die 2 "reason=delete-incomplete count=${#LIST_KEYS[@]}"
  fi
  say "deleted bucket_class=$A_CLASS count=${#sol_keys[@]}"
  say "listing-empty side=soleur bucket_class=$A_CLASS"
}

# --- Dispatch -------------------------------------------------------------------------------------
case "$MODE" in
  key-prefixes)       do_key_prefixes ;;
  inventory)          do_inventory ;;
  copy)               do_copy ;;
  verify)             do_verify ;;
  boundary-check)     do_boundary_check ;;
  probe-legacy)       do_probe_legacy ;;
  probe-scope)        do_probe_scope ;;
  restore-proof)      do_restore_proof ;;
  overwrite-doppler)  do_overwrite_doppler ;;
  delete-destination) do_delete_destination ;;
  *)                  usage_error ;;
esac
