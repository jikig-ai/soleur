#!/usr/bin/env bash
# scripts/r2-luks-header-move.sh
#
# Dedicated copy, digest-verify, scope-probe, zero-SSH /dev/shm LUKS2 restore-proof,
# Doppler-overwrite, and rollback-delete wrapper for Epic #13199 Phase P5
# (soleur-workspaces-luks-header and soleur-workspaces-luks-header-web).
#
# Governed by CTO rulings P5-1..P5-7 and CLO public-repo redaction rules:
#   knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md
#   plugins/soleur/test/r2-luks-header-move.test.sh
#
# Retires in P7 alongside scripts/r2-state-move.sh and scripts/r2-p4-fence.sh.

# First statement, before `set`: refuse xtrace (-x) and require privileged mode (-p) so
# exported functions (BASH_FUNC_*%%) cannot shadow builtins and intercept -K credentials.
# shellcheck disable=SC2317
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
  *p*) ;;
  *) builtin printf '[FATAL] run only in the launch shape --help prints (/usr/bin/bash --noprofile --norc -p)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
esac
set -euo pipefail
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  printf '[FATAL] refusing to run with BASH_XTRACEFD set: this script handles a live credential (see #7797)\n' >&2
  exit 78
  # shellcheck disable=SC2317
  : "${!:?refusal bypassed}"
fi
if ((BASH_VERSINFO[0] < 5)); then
  printf '[FATAL] refusing to run under bash %s: this script needs bash >= 5.0\n' "${BASH_VERSION:-unknown}" >&2
  exit 78
  # shellcheck disable=SC2317
  : "${!:?refusal bypassed}"
fi
ulimit -c 0
umask 077
export TZ=UTC0
export LC_ALL=C

# --- Immutable constants --------------------------------------------------------------------------
readonly SOLEUR_HOST="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com"
readonly LEGACY_HOST="https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com"
readonly WEB1_BUCKET="soleur-workspaces-luks-header"
readonly WEB_BUCKET="soleur-workspaces-luks-header-web"
readonly TFSTATE_BUCKET="soleur-terraform-state"
readonly TFSTATE_PRIV_BUCKET="soleur-terraform-state-privileged"
readonly FORBIDDEN_ADMIN_PREFIX="bb4a334a"
readonly FIXTURE_PREFIX="f170"
readonly HEADER_KEY_RE='^workspaces-luks-header-([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\.img$'
readonly PREFIX_RE='^[0-9a-f]{8}$'
readonly SHA256_RE='^[0-9a-f]{64}$'
readonly KEY_ID_RE='^[0-9a-f]{32}$'
readonly SECRET_RE='^[0-9a-f]{64}$'
readonly CLOCK_SKEW_MAX=300
readonly POLL_CAP_MAX=300
readonly NEG_CONTROL_A="soleur-p5-wrong-passphrase-negative-control-never-valid-00"
readonly NEG_CONTROL_B="soleur-p5-wrong-passphrase-negative-control-never-valid-99"

# --- Bounded output helpers (never emit secrets, full key IDs, full UUIDs, or object keys) --------
say() { printf '%s\n' "$*"; }
die() {
  local rc="$1"; shift
  printf 'error %s\n' "$*" >&2
  exit "$rc"
}

usage_error() {
  die 2 "reason=usage"
}

# --- Global scratch cleanup trap ------------------------------------------------------------------
SHM_WORK=""
cleanup_shm() {
  if [[ -n "${SHM_WORK:-}" && -d "$SHM_WORK" ]]; then
    local f
    for f in "$SHM_WORK"/*; do
      if [[ -L "$f" ]]; then
        /usr/bin/rm -f "$f" 2>/dev/null || true
      elif [[ -f "$f" ]]; then
        /usr/bin/shred -u "$f" 2>/dev/null || /usr/bin/rm -f "$f" 2>/dev/null || true
      fi
    done
    /usr/bin/rm -rf "$SHM_WORK" 2>/dev/null || true
  fi
}
trap cleanup_shm EXIT INT TERM

# --- Help text ------------------------------------------------------------------------------------
read -r -d '' HELP_TEXT <<'HELP' || true
r2-luks-header-move.sh -- #13199 P5 LUKS header escrow move, scope-probe, restore-proof & rollback.

Launch shape:
  doppler run --no-fallback -p <project> -c <config> --only-secrets <NAMES> -- \
    /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 \
    /usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh <mode> [flags]

Modes:
  key-prefixes       --bucket-class <web1|web> [--staged] [--reject-key-prefix <8>]
  inventory          --bucket-class <web1|web> --side <legacy|soleur> [--staged]
  copy               --bucket-class <web1|web> [--expect-key-prefix <8>] [--reject-key-prefix <8>]
  verify             --bucket-class <web1|web> [--receipt-manifest <64-hex>]
  boundary-check     --bucket-class <web1|web> --side <legacy|soleur> --receipt-manifest <64-hex> [--staged]
  probe-legacy       --bucket-class <web1|web> --expect <open|refused> [--poll <1-300>] [--expect-key-prefix <8>] [--reject-key-prefix <8>]
  probe-scope        --bucket-class <web1|web> [--staged] [--expect-key-prefix <8>]
  restore-proof      --bucket-class <web1|web> [--staged] [--receipt-manifest <64-hex>]
  overwrite-doppler  [--config <prd_workspaces_luks|prd_workspaces_luks_web>]
  delete-destination --bucket-class <web1|web> [--live-soleur]

Exit codes: 0 pass; 1 differ/UNEXPECTED-OPEN/STILL-OPEN/after-boundary/restore-fail/inventory-fail;
2 usage/error/refused/forbidden-admin-token; 78 xtrace/-p/BASH_XTRACEFD/test-seam refusal.
HELP

# --- Argument parsing -----------------------------------------------------------------------------
MODE="${1:-}"
case "$MODE" in
  -h | --help | help) printf '%s\n' "$HELP_TEXT"; exit 0 ;;
  key-prefixes | inventory | copy | verify | boundary-check | probe-legacy | probe-scope | restore-proof | overwrite-doppler | delete-destination) shift ;;
  *) usage_error ;;
esac

A_CLASS="" A_SIDE="" A_EXPECT="" A_POLL="" A_EXPECT_PREFIX="" A_REJECT_PREFIX=""
A_MANIFEST="" A_CONFIG="" A_STAGED=0 A_LIVE_SOLEUR=0
declare -A GIVEN=()

while (($#)); do
  flag="$1"
  case "$flag" in
    --staged)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_STAGED=1; shift ;;
    --live-soleur)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_LIVE_SOLEUR=1; shift ;;
    --bucket-class | --side | --expect | --poll | --expect-key-prefix | --reject-key-prefix | --receipt-manifest | --config)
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
          [[ "$val" =~ ^[1-9][0-9]{0,2}$ ]] && ((10#$val <= POLL_CAP_MAX)) || usage_error
          A_POLL="$val" ;;
        --expect-key-prefix) [[ "$val" =~ $PREFIX_RE ]] || usage_error; A_EXPECT_PREFIX="$val" ;;
        --reject-key-prefix) [[ "$val" =~ $PREFIX_RE ]] || usage_error; A_REJECT_PREFIX="$val" ;;
        --receipt-manifest) [[ "$val" =~ $SHA256_RE ]] || usage_error; A_MANIFEST="$val" ;;
        --config) [[ "$val" == prd_workspaces_luks || "$val" == prd_workspaces_luks_web ]] || usage_error; A_CONFIG="$val" ;;
      esac ;;
    *) usage_error ;;
  esac
done

# --- Bucket resolution ----------------------------------------------------------------------------
BUCKET="" SIBLING_BUCKET=""
resolve_bucket() {
  case "$A_CLASS" in
    web1) BUCKET="$WEB1_BUCKET"; SIBLING_BUCKET="$WEB_BUCKET" ;;
    web)  BUCKET="$WEB_BUCKET";  SIBLING_BUCKET="$WEB1_BUCKET" ;;
    *) usage_error ;;
  esac
}

# --- Tool resolution (test seam honoured ONLY when every loaded key ID has FIXTURE_PREFIX) --------
T_CURL="/usr/bin/curl"
T_CRYPTSETUP="/usr/bin/cryptsetup"
T_SHA256SUM="/usr/bin/sha256sum"
T_MD5SUM="/usr/bin/md5sum"
T_JQ="/usr/bin/jq"
T_DOPPLER=""
T_BASE64="/usr/bin/base64"
T_STAT="/usr/bin/stat"
T_TRUNCATE="/usr/bin/truncate"
T_FINDMNT="/usr/bin/findmnt"
T_DF="/usr/bin/df"

resolve_tools() {
  local all_fixture=1 k
  if (($# == 0)); then all_fixture=0; fi
  for k in "$@"; do
    if [[ "$k" != "${FIXTURE_PREFIX}"* ]]; then
      all_fixture=0
    fi
  done
  if [[ -n "${R2_LUKS_MOVE_TOOLDIR:-}" || -n "${R2_LUKS_MOVE_SHM_DIR:-}" ]]; then
    if ((all_fixture != 1)); then
      printf '[FATAL] refusing test-seam override with non-fixture credentials\n' >&2
      exit 78
    fi
    if [[ -n "${R2_LUKS_MOVE_TOOLDIR:-}" ]]; then
      T_CURL="$R2_LUKS_MOVE_TOOLDIR/curl"
      T_DOPPLER="$R2_LUKS_MOVE_TOOLDIR/doppler"
    fi
  fi
  if [[ -z "$T_DOPPLER" ]]; then
    T_DOPPLER="$(command -v doppler 2>/dev/null || true)"
  fi
}

# --- Credential validation ------------------------------------------------------------------------
validate_pair() {
  local kid="$1" sec="$2" label="$3"
  [[ -n "$kid" && -n "$sec" ]] || die 2 "reason=missing-creds label=$label"
  [[ "$kid" =~ $KEY_ID_RE ]] || die 2 "reason=cred-shape label=$label field=id"
  [[ "$sec" =~ $SECRET_RE ]] || die 2 "reason=cred-shape label=$label field=secret"
  if [[ "${kid:0:8}" == "$FORBIDDEN_ADMIN_PREFIX" ]]; then
    die 2 "reason=forbidden-admin-token label=$label"
  fi
}

check_prefix_constraints() {
  local pfx="$1"
  if [[ -n "$A_EXPECT_PREFIX" && "$pfx" != "$A_EXPECT_PREFIX" ]]; then
    die 2 "reason=prefix-mismatch key_prefix=$pfx"
  fi
  if [[ -n "$A_REJECT_PREFIX" && "$pfx" == "$A_REJECT_PREFIX" ]]; then
    die 2 "reason=prefix-rejected key_prefix=$pfx"
  fi
}

check_redirect_env() {
  local v
  for v in DOPPLER_API_HOST DOPPLER_DASHBOARD_HOST HTTPS_PROXY HTTP_PROXY ALL_PROXY NO_PROXY \
           https_proxy http_proxy all_proxy no_proxy SSL_CERT_FILE CURL_CA_BUNDLE; do
    if [[ -n "${!v+x}" ]]; then
      die 2 "reason=redirect-env var=$v"
    fi
  done
}

# --- Load credentials by role ---------------------------------------------------------------------
SOLEUR_KID="" SOLEUR_SEC="" LEGACY_KID="" LEGACY_SEC="" LIVE_KID="" LIVE_SEC=""

load_staged_soleur() {
  if [[ "$A_CLASS" == web1 ]]; then
    SOLEUR_KID="${P5_WEB1_SOLEUR_ACCESS_KEY_ID:-}"
    SOLEUR_SEC="${P5_WEB1_SOLEUR_SECRET_ACCESS_KEY:-}"
  else
    SOLEUR_KID="${P5_WEB_SOLEUR_ACCESS_KEY_ID:-}"
    SOLEUR_SEC="${P5_WEB_SOLEUR_SECRET_ACCESS_KEY:-}"
  fi
  validate_pair "$SOLEUR_KID" "$SOLEUR_SEC" "soleur"
}

load_staged_legacy() {
  if [[ "$A_CLASS" == web1 ]]; then
    LEGACY_KID="${P5_WEB1_LEGACY_READ_ACCESS_KEY_ID:-}"
    LEGACY_SEC="${P5_WEB1_LEGACY_READ_SECRET_ACCESS_KEY:-}"
  else
    LEGACY_KID="${P5_WEB_LEGACY_READ_ACCESS_KEY_ID:-}"
    LEGACY_SEC="${P5_WEB_LEGACY_READ_SECRET_ACCESS_KEY:-}"
  fi
  validate_pair "$LEGACY_KID" "$LEGACY_SEC" "legacy"
}

load_live_pair() {
  LIVE_KID="${WORKSPACES_HEADER_R2_ACCESS_KEY_ID:-}"
  LIVE_SEC="${WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY:-}"
  validate_pair "$LIVE_KID" "$LIVE_SEC" "live"
}

# --- RAM-only /dev/shm tmpfs setup ----------------------------------------------------------------
init_shm_dir() {
  local base="${R2_LUKS_MOVE_SHM_DIR:-/dev/shm}"
  [[ -d "$base" ]] || die 2 "reason=not-tmpfs"
  local fstype
  fstype="$("$T_FINDMNT" -n -o FSTYPE --target "$base" 2>/dev/null || true)"
  if [[ "$fstype" != "tmpfs" ]]; then
    die 2 "reason=not-tmpfs"
  fi
  SHM_WORK="$(mktemp -d "${base}/r2lhm-XXXXXXXX")"
  chmod 0700 "$SHM_WORK"
}

check_shm_space() {
  local need_bytes="$1"
  local avail_kb avail_bytes
  avail_kb="$("$T_DF" -Pk "$SHM_WORK" | awk 'NR==2 {print $4}')"
  [[ "$avail_kb" =~ ^[0-9]+$ ]] || die 2 "reason=shm-space-unreadable"
  avail_bytes=$((avail_kb * 1024))
  if ((avail_bytes < need_bytes)); then
    die 2 "reason=shm-space-low"
  fi
}

# --- S3 SigV4 curl helper (credentials ONLY via -K /dev/fd/N; hosts & buckets pinned to literals) -
s3_req() {
  local side="$1" role="$2" bslot="$3" path_part="$4" out_body="$5" out_hdr="$6"
  shift 6
  local host bucket kid sec
  case "$side" in
    soleur) host="$SOLEUR_HOST" ;;
    legacy) host="$LEGACY_HOST" ;;
    *) die 2 "reason=bad-side" ;;
  esac
  case "$bslot" in
    own)
      if [[ "$A_CLASS" == web1 ]]; then bucket="$WEB1_BUCKET"; else bucket="$WEB_BUCKET"; fi ;;
    sibling)
      if [[ "$A_CLASS" == web1 ]]; then bucket="$WEB_BUCKET"; else bucket="$WEB1_BUCKET"; fi ;;
    tfstate)      bucket="$TFSTATE_BUCKET" ;;
    tfstate-priv) bucket="$TFSTATE_PRIV_BUCKET" ;;
    *) die 2 "reason=bad-bucket-slot" ;;
  esac
  case "$role" in
    soleur) kid="$SOLEUR_KID"; sec="$SOLEUR_SEC" ;;
    legacy) kid="$LEGACY_KID"; sec="$LEGACY_SEC" ;;
    live)   kid="$LIVE_KID";   sec="$LIVE_SEC" ;;
    *) die 2 "reason=bad-cred-role" ;;
  esac
  local full_url
  if [[ "$path_part" == "?list-type=2" ]]; then
    full_url="${host}/${bucket}?list-type=2"
  else
    [[ "$path_part" =~ $HEADER_KEY_RE ]] || die 1 "reason=unexpected-key"
    full_url="${host}/${bucket}/${path_part}"
  fi
  local code
  code="$("$T_CURL" --disable --proto =https --globoff --noproxy '*' --silent --show-error --max-time 120 \
    --aws-sigv4 'aws:amz:auto:s3' \
    -K <(printf 'user = "%s:%s"\n' "$kid" "$sec") \
    -D "$out_hdr" -o "$out_body" -w '%{http_code}' "$@" "$full_url" 2>/dev/null)" || code="000"
  printf '%s' "$code"
}

date_check() {
  local hdr_file="$1"
  local dline r2_epoch now_epoch diff
  dline="$(awk 'tolower($1)=="date:" {sub(/^[^:]+:[[:space:]]*/, ""); gsub("\r", ""); print; exit}' "$hdr_file" 2>/dev/null || true)"
  [[ -n "$dline" ]] || return 2
  r2_epoch="$(date -u -d "$dline" +%s 2>/dev/null || true)"
  [[ "$r2_epoch" =~ ^[0-9]+$ ]] || return 2
  now_epoch="$EPOCHSECONDS"
  diff=$((now_epoch - r2_epoch))
  if ((diff < 0)); then diff=$((-diff)); fi
  if ((diff > CLOCK_SKEW_MAX)); then return 1; fi
  return 0
}

parse_etag() {
  local hdr_file="$1"
  awk 'tolower($1)=="etag:" {gsub(/[\r"]/, ""); print tolower($2); exit}' "$hdr_file" 2>/dev/null || true
}

# --- ListObjectsV2 parser (untruncated, strict key allowlist, lexicographic sort) -----------------
LIST_KEYS=()
list_bucket() {
  local side="$1" role="$2" allow_empty="$3"
  LIST_KEYS=()
  local body="$SHM_WORK/list.xml" hdr="$SHM_WORK/list.hdr" code
  code="$(s3_req "$side" "$role" own "?list-type=2" "$body" "$hdr")"
  [[ "$code" == "200" ]] || die 2 "code=$code reason=list-failed"

  local trunc keys_raw
  trunc="$(grep -oE '<IsTruncated>[^<]+</IsTruncated>' "$body" | sed -E 's/<[^>]+>//g' | head -n 1 || true)"
  if [[ "$trunc" == "true" ]]; then
    die 1 "reason=truncated"
  fi
  keys_raw="$(grep -oE '<Key>[^<]+</Key>' "$body" | sed -E 's/<[^>]+>//g' | LC_ALL=C sort || true)"

  local k
  while IFS= read -r k; do
    [[ -n "$k" ]] || continue
    if [[ ! "$k" =~ $HEADER_KEY_RE ]]; then
      die 1 "reason=unexpected-key"
    fi
    LIST_KEYS+=("$k")
  done <<<"$keys_raw"

  if ((${#LIST_KEYS[@]} == 0)) && [[ "$allow_empty" != "yes" ]]; then
    die 1 "reason=empty-listing"
  fi
}

key_uuid_lower() {
  local k="$1"
  if [[ "$k" =~ $HEADER_KEY_RE ]]; then
    printf '%s' "${BASH_REMATCH[1],,}"
  else
    die 1 "reason=unexpected-key"
  fi
}

# --- Compute manifest over sorted (index, bytes, sha256) lines ------------------------------------
compute_manifest() {
  local lines="$1"
  printf '%s' "$lines" | "$T_SHA256SUM" | awk '{print $1}'
}

# --- Mode implementations -------------------------------------------------------------------------

do_key_prefixes() {
  resolve_bucket
  if ((A_STAGED == 1)); then
    load_staged_soleur; load_staged_legacy
    resolve_tools "$SOLEUR_KID" "$LEGACY_KID"
    local sp="${SOLEUR_KID:0:8}" lp="${LEGACY_KID:0:8}"
    [[ "$sp" != "$lp" ]] || die 2 "reason=same-prefix"
    check_prefix_constraints "$sp"
    say "staged bucket_class=$A_CLASS soleur_key_prefix=$sp legacy_read_key_prefix=$lp"
  else
    load_live_pair
    resolve_tools "$LIVE_KID"
    local pfx="${LIVE_KID:0:8}"
    check_prefix_constraints "$pfx"
    say "loaded bucket_class=$A_CLASS key_prefix=$pfx"
  fi
}

do_inventory() {
  resolve_bucket
  [[ -n "$A_SIDE" ]] || usage_error
  local role
  if ((A_STAGED == 1)); then
    load_staged_soleur; load_staged_legacy
    resolve_tools "$SOLEUR_KID" "$LEGACY_KID"
    role="$A_SIDE"
  else
    load_live_pair
    resolve_tools "$LIVE_KID"
    role="live"
  fi
  init_shm_dir
  local allow_empty="no"
  if [[ "$A_SIDE" == soleur ]]; then allow_empty="yes"; fi
  list_bucket "$A_SIDE" "$role" "$allow_empty"
  local idx=0 k u
  for k in "${LIST_KEYS[@]}"; do
    idx=$((idx + 1))
    u="$(key_uuid_lower "$k")"
    say "object bucket_class=$A_CLASS side=$A_SIDE index=$idx uuid_prefix=${u:0:8}"
  done
  say "inventory bucket_class=$A_CLASS side=$A_SIDE count=${#LIST_KEYS[@]}"
}

do_copy() {
  resolve_bucket
  load_staged_soleur; load_staged_legacy
  resolve_tools "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "${SOLEUR_KID:0:8}"
  init_shm_dir

  # Soleur destination MUST be empty before copy
  list_bucket soleur soleur "yes"
  if ((${#LIST_KEYS[@]} > 0)); then
    die 2 "reason=destination-not-empty count=${#LIST_KEYS[@]}"
  fi

  list_bucket legacy legacy "no"
  local -a keys=("${LIST_KEYS[@]}")
  local idx=0 k u leg_f sol_f hdr_f code sz sha md5_hex md5_b64 sol_sha sol_etag leg_etag
  local manifest_lines=""

  for k in "${keys[@]}"; do
    idx=$((idx + 1))
    u="$(key_uuid_lower "$k")"
    leg_f="$SHM_WORK/leg_${idx}.img"
    sol_f="$SHM_WORK/sol_${idx}.img"
    hdr_f="$SHM_WORK/op_${idx}.hdr"

    code="$(s3_req legacy legacy own "$k" "$leg_f" "$hdr_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=legacy-get-failed index=$idx"
    sz="$("$T_STAT" -c %s "$leg_f")"
    ((sz > 0)) || die 1 "reason=empty-object index=$idx"
    sha="$("$T_SHA256SUM" "$leg_f" | awk '{print $1}')"
    md5_hex="$("$T_MD5SUM" "$leg_f" | awk '{print $1}')"
    md5_b64="$(xxd_or_py_md5_b64 "$leg_f")"
    leg_etag="$(parse_etag "$hdr_f")"

    # Upload with If-None-Match: * and Content-MD5
    code="$(s3_req soleur soleur own "$k" /dev/null "$hdr_f" \
      -T "$leg_f" \
      -H "If-None-Match: *" \
      -H "Content-MD5: ${md5_b64}" \
      -H "x-amz-content-sha256: ${sha}")"
    [[ "$code" == "200" || "$code" == "201" ]] || die 2 "code=$code reason=soleur-put-failed index=$idx"

    # Re-download Soleur copy and assert exact digest & ETag equality
    code="$(s3_req soleur soleur own "$k" "$sol_f" "$hdr_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=soleur-readback-failed index=$idx"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | awk '{print $1}')"
    sol_etag="$(parse_etag "$hdr_f")"
    if [[ "$sol_sha" != "$sha" || "$sol_etag" != "$md5_hex" ]]; then
      die 1 "reason=differ index=$idx"
    fi

    /usr/bin/shred -u "$leg_f" "$sol_f" 2>/dev/null || /usr/bin/rm -f "$leg_f" "$sol_f"
    manifest_lines+="${idx} ${sz} ${sha}"$'\n'
    say "object bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} bytes=$sz sha256=$sha etag=$sol_etag legacy_etag=${leg_etag:-none}"
  done

  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  say "copied bucket_class=$A_CLASS count=${#keys[@]} manifest=$manifest soleur_key_prefix=${SOLEUR_KID:0:8}"
}

xxd_or_py_md5_b64() {
  local f="$1"
  python3 -c 'import base64, hashlib, pathlib, sys; print(base64.b64encode(hashlib.md5(pathlib.Path(sys.argv[1]).read_bytes()).digest()).decode("ascii"))' "$f"
}

do_verify() {
  resolve_bucket
  load_staged_soleur; load_staged_legacy
  resolve_tools "$SOLEUR_KID" "$LEGACY_KID"
  init_shm_dir

  list_bucket legacy legacy "no"
  local -a leg_keys=("${LIST_KEYS[@]}")
  list_bucket soleur soleur "no"
  local -a sol_keys=("${LIST_KEYS[@]}")

  if [[ "${#leg_keys[@]}" -ne "${#sol_keys[@]}" ]]; then
    die 1 "reason=differ cause=count-mismatch"
  fi
  local i
  for ((i = 0; i < ${#leg_keys[@]}; i++)); do
    if [[ "${leg_keys[$i]}" != "${sol_keys[$i]}" ]]; then
      die 1 "reason=differ cause=key-list-mismatch"
    fi
  done

  local idx=0 k u leg_f sol_f hdr_f code leg_sz sol_sz leg_sha sol_sha leg_etag sol_etag
  local manifest_lines=""
  for k in "${leg_keys[@]}"; do
    idx=$((idx + 1))
    u="$(key_uuid_lower "$k")"
    leg_f="$SHM_WORK/vleg_${idx}.img"
    sol_f="$SHM_WORK/vsol_${idx}.img"
    hdr_f="$SHM_WORK/vop_${idx}.hdr"

    code="$(s3_req legacy legacy own "$k" "$leg_f" "$hdr_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=legacy-get-failed index=$idx"
    leg_sz="$("$T_STAT" -c %s "$leg_f")"
    leg_sha="$("$T_SHA256SUM" "$leg_f" | awk '{print $1}')"
    leg_etag="$(parse_etag "$hdr_f")"

    code="$(s3_req soleur soleur own "$k" "$sol_f" "$hdr_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=soleur-get-failed index=$idx"
    sol_sz="$("$T_STAT" -c %s "$sol_f")"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | awk '{print $1}')"
    sol_etag="$(parse_etag "$hdr_f")"

    /usr/bin/shred -u "$leg_f" "$sol_f" 2>/dev/null || /usr/bin/rm -f "$leg_f" "$sol_f"

    if [[ "$leg_sz" != "$sol_sz" || "$leg_sha" != "$sol_sha" || "$leg_etag" != "$sol_etag" ]]; then
      die 1 "reason=differ index=$idx"
    fi
    manifest_lines+="${idx} ${sol_sz} ${sol_sha}"$'\n'
    say "equal bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} bytes=$sol_sz sha256=$sol_sha etag=$sol_etag"
  done

  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  if [[ -n "$A_MANIFEST" && "$manifest" != "$A_MANIFEST" ]]; then
    die 1 "reason=differ cause=manifest-mismatch"
  fi
  say "verified bucket_class=$A_CLASS count=${#leg_keys[@]} manifest=$manifest"
}

do_boundary_check() {
  resolve_bucket
  [[ -n "$A_SIDE" && -n "$A_MANIFEST" ]] || usage_error
  local role
  if ((A_STAGED == 1)); then
    if [[ "$A_SIDE" == soleur ]]; then
      load_staged_soleur; resolve_tools "$SOLEUR_KID"; role="soleur"
    else
      load_staged_legacy; resolve_tools "$LEGACY_KID"; role="legacy"
    fi
  else
    load_live_pair; resolve_tools "$LIVE_KID"; role="live"
  fi
  init_shm_dir

  local body="$SHM_WORK/blist.xml" hdr="$SHM_WORK/blist.hdr" code
  code="$(s3_req "$A_SIDE" "$role" own "?list-type=2" "$body" "$hdr")"
  if [[ "$code" != "200" ]]; then
    say "unknown bucket_class=$A_CLASS side=$A_SIDE code=$code"
    exit 1
  fi
  list_bucket "$A_SIDE" "$role" "no"
  local idx=0 k f sz sha manifest_lines=""
  for k in "${LIST_KEYS[@]}"; do
    idx=$((idx + 1))
    f="$SHM_WORK/bc_${idx}.img"
    code="$(s3_req "$A_SIDE" "$role" own "$k" "$f" "$hdr")"
    if [[ "$code" != "200" ]]; then
      say "unknown bucket_class=$A_CLASS side=$A_SIDE index=$idx code=$code"
      exit 1
    fi
    sz="$("$T_STAT" -c %s "$f")"
    sha="$("$T_SHA256SUM" "$f" | awk '{print $1}')"
    /usr/bin/shred -u "$f" 2>/dev/null || /usr/bin/rm -f "$f"
    manifest_lines+="${idx} ${sz} ${sha}"$'\n'
  done

  local got_manifest
  got_manifest="$(compute_manifest "$manifest_lines")"
  if [[ "$got_manifest" == "$A_MANIFEST" ]]; then
    say "before-boundary bucket_class=$A_CLASS side=$A_SIDE count=${#LIST_KEYS[@]} manifest=$got_manifest"
    exit 0
  else
    say "after-boundary bucket_class=$A_CLASS side=$A_SIDE count=${#LIST_KEYS[@]} manifest=$got_manifest"
    exit 1
  fi
}

do_probe_legacy() {
  resolve_bucket
  [[ -n "$A_EXPECT" ]] || usage_error
  load_live_pair
  resolve_tools "$LIVE_KID"
  local pfx="${LIVE_KID:0:8}"
  check_prefix_constraints "$pfx"
  init_shm_dir

  local hdr="$SHM_WORK/pl.hdr" deadline=$((EPOCHSECONDS + ${A_POLL:-0})) code dc_rc
  while true; do
    code="$(s3_req legacy live own "?list-type=2" /dev/null "$hdr")"
    if [[ "$A_EXPECT" == open ]]; then
      if [[ "$code" == "200" ]]; then
        say "loaded bucket_class=$A_CLASS key_prefix=$pfx"
        say "open bucket_class=$A_CLASS"
        exit 0
      fi
      die 1 "reason=UNEXPECTED-REFUSED code=$code key_prefix=$pfx"
    else
      if [[ "$code" == "401" || "$code" == "403" ]]; then
        dc_rc=0
        date_check "$hdr" || dc_rc=$?
        if ((dc_rc == 0)); then
          say "refused bucket_class=$A_CLASS code=$code key_prefix=$pfx"
          exit 0
        elif ((dc_rc == 1)); then
          die 2 "code=$code reason=clock"
        else
          die 2 "code=$code reason=date-unreadable"
        fi
      fi
      if ((EPOCHSECONDS >= deadline)); then
        say "STILL-OPEN bucket_class=$A_CLASS code=$code key_prefix=$pfx"
        exit 1
      fi
      sleep 15
    fi
  done
}

do_probe_scope() {
  resolve_bucket
  local role pfx
  if ((A_STAGED == 1)); then
    load_staged_soleur; resolve_tools "$SOLEUR_KID"
    role="soleur"; pfx="${SOLEUR_KID:0:8}"
  else
    load_live_pair; resolve_tools "$LIVE_KID"
    role="live"; pfx="${LIVE_KID:0:8}"
  fi
  check_prefix_constraints "$pfx"
  init_shm_dir

  local hdr="$SHM_WORK/ps.hdr" code dc_rc
  # Positive control: own Soleur bucket MUST answer 200
  code="$(s3_req soleur "$role" own "?list-type=2" /dev/null "$hdr")"
  [[ "$code" == "200" ]] || die 2 "code=$code reason=control side=soleur"

  # 4 negative targets (CTO P5-4, ADR-119 C4, closes #9377 C1) — literal side/slot args
  _neg_one() {
    local name="$1" tcode="$2"
    if [[ "$tcode" == "401" || "$tcode" == "403" ]]; then
      dc_rc=0
      date_check "$hdr" || dc_rc=$?
      if ((dc_rc == 1)); then die 2 "code=$tcode reason=clock target=$name"; fi
      if ((dc_rc == 2)); then die 2 "code=$tcode reason=date-unreadable target=$name"; fi
      say "neg-probe bucket_class=$A_CLASS target=$name verdict=refused code=$tcode"
    else
      say "UNEXPECTED-OPEN bucket_class=$A_CLASS target=$name code=$tcode"
      exit 1
    fi
  }
  _neg_one legacy-own          "$(s3_req legacy "$role" own          "?list-type=2" /dev/null "$hdr")"
  _neg_one soleur-sibling      "$(s3_req soleur "$role" sibling      "?list-type=2" /dev/null "$hdr")"
  _neg_one soleur-tfstate      "$(s3_req soleur "$role" tfstate      "?list-type=2" /dev/null "$hdr")"
  _neg_one soleur-tfstate-priv "$(s3_req soleur "$role" tfstate-priv "?list-type=2" /dev/null "$hdr")"
  say "scope-ok bucket_class=$A_CLASS key_prefix=$pfx"
}

do_restore_proof() {
  resolve_bucket
  local role
  if ((A_STAGED == 1)); then
    load_staged_soleur; resolve_tools "$SOLEUR_KID"
    role="soleur"
  else
    load_live_pair; resolve_tools "$LIVE_KID"
    role="live"
    # When WORKSPACES_HEADER_R2_ENDPOINT is present in live env, assert it equals SOLEUR_HOST
    if [[ -n "${WORKSPACES_HEADER_R2_ENDPOINT:-}" && "${WORKSPACES_HEADER_R2_ENDPOINT}" != "$SOLEUR_HOST" ]]; then
      die 2 "reason=endpoint-mismatch"
    fi
  fi

  local luks_key="${WORKSPACES_LUKS_KEY:-}"
  [[ -n "$luks_key" ]] || die 2 "reason=missing-luks-key"
  local neg_pass="$NEG_CONTROL_A"
  if [[ "$luks_key" == "$neg_pass" ]]; then
    neg_pass="$NEG_CONTROL_B"
  fi

  init_shm_dir
  list_bucket soleur "$role" "no"
  local -a keys=("${LIST_KEYS[@]}")
  local n="${#keys[@]}" matched=0 idx=0 k u hdr_f tgt_f rhdr code sz sha etag
  local dump_out dump_ver dump_uuid dump_cipher pos_rc neg_rc pass_verdict manifest_lines=""

  for k in "${keys[@]}"; do
    idx=$((idx + 1))
    u="$(key_uuid_lower "$k")"
    hdr_f="$SHM_WORK/rp_hdr_${idx}.img"
    tgt_f="$SHM_WORK/rp_tgt_${idx}.img"
    rhdr="$SHM_WORK/rp_${idx}.hdr"

    code="$(s3_req soleur "$role" own "$k" "$hdr_f" "$rhdr")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=soleur-get-failed index=$idx"
    sz="$("$T_STAT" -c %s "$hdr_f")"
    ((sz > 0)) || die 1 "header_restore=fail reason=empty-object index=$idx"
    check_shm_space $((sz * 3))
    sha="$("$T_SHA256SUM" "$hdr_f" | awk '{print $1}')"
    etag="$(parse_etag "$rhdr")"
    manifest_lines+="${idx} ${sz} ${sha}"$'\n'

    # Create dynamic sparse target file in RAM tmpfs and restore header
    "$T_TRUNCATE" -s $((sz + 16777216)) "$tgt_f"
    if ! "$T_CRYPTSETUP" luksHeaderRestore "$tgt_f" --header-backup-file "$hdr_f" --batch-mode --disable-locks >/dev/null 2>&1; then
      say "object bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} header_restore=fail"
      die 1 "reason=header-restore-failed index=$idx"
    fi

    # Inspect restored header in-process (never print raw luksDump)
    dump_out="$("$T_CRYPTSETUP" luksDump --disable-locks "$tgt_f" 2>/dev/null)" || die 1 "reason=luks-dump-failed index=$idx"
    dump_ver="$(awk '/^Version:/ {print $2; exit}' <<<"$dump_out")"
    dump_uuid="$(awk '/^UUID:/ {print tolower($2); exit}' <<<"$dump_out")"
    dump_cipher="$(awk '/cipher:/ {print $2; exit}' <<<"$dump_out")"

    if [[ "$dump_ver" != "2" ]]; then
      die 1 "reason=luks-version-mismatch index=$idx"
    fi
    if [[ "$dump_uuid" != "$u" ]]; then
      say "object bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} uuid_match=differ"
      die 1 "reason=uuid-mismatch index=$idx"
    fi
    if [[ -n "$dump_cipher" && "$dump_cipher" != "aes-xts-plain64" ]]; then
      die 1 "reason=cipher-mismatch index=$idx"
    fi

    # Negative wrong-passphrase control MUST exit 2
    neg_rc=0
    printf '%s' "$neg_pass" | "$T_CRYPTSETUP" open --test-passphrase --disable-locks --key-file - "$tgt_f" >/dev/null 2>&1 || neg_rc=$?
    if ((neg_rc != 2)); then
      say "object bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} neg_control=UNEXPECTED-OK rc=$neg_rc"
      die 1 "reason=neg-control-failed index=$idx"
    fi

    # Positive live-passphrase test (stdin only)
    pos_rc=0
    printf '%s' "$luks_key" | "$T_CRYPTSETUP" open --test-passphrase --disable-locks --key-file - "$tgt_f" >/dev/null 2>&1 || pos_rc=$?
    if ((pos_rc == 0)); then
      pass_verdict="ok"
      matched=$((matched + 1))
    elif ((pos_rc == 2)); then
      pass_verdict="mismatch"
    else
      say "object bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} passphrase_test=fail rc=$pos_rc"
      die 1 "reason=passphrase-test-error index=$idx"
    fi

    /usr/bin/shred -u "$hdr_f" "$tgt_f" 2>/dev/null || /usr/bin/rm -f "$hdr_f" "$tgt_f"
    say "object bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} bytes=$sz sha256=$sha etag=$etag luks_version=2 header_restore=ok uuid_match=equal passphrase_test=$pass_verdict neg_control=refused"
  done

  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  if [[ -n "$A_MANIFEST" && "$manifest" != "$A_MANIFEST" ]]; then
    die 1 "reason=manifest-mismatch"
  fi
  if ((matched == 0)); then
    die 1 "reason=zero-passphrase-matches count=$n"
  fi
  if ((n == 1 && matched != 1)); then
    die 1 "reason=single-object-mismatch"
  fi
  say "restore_proof=ok bucket_class=$A_CLASS count=$n matched_count=$matched manifest=$manifest"
}

overwrite_one_config() {
  local cfg="$1" kid="$2" sec="$3"
  local pre_sec pre_kid changed=0 rb_sec rb_kid
  pre_sec="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY --plain -p soleur -c "$cfg" 2>/dev/null || true)"
  pre_kid="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_ACCESS_KEY_ID --plain -p soleur -c "$cfg" 2>/dev/null || true)"
  if [[ "$pre_sec" != "$sec" || "$pre_kid" != "$kid" ]]; then
    changed=1
  fi

  # Secret FIRST, Access Key ID SECOND (stdin only, --silent)
  if ! printf '%s' "$sec" | "$T_DOPPLER" secrets set WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY -p soleur -c "$cfg" --silent >/dev/null 2>&1; then
    die 2 "reason=doppler-set-failed config=$cfg field=secret"
  fi
  if ! printf '%s' "$kid" | "$T_DOPPLER" secrets set WORKSPACES_HEADER_R2_ACCESS_KEY_ID -p soleur -c "$cfg" --silent >/dev/null 2>&1; then
    die 2 "reason=doppler-set-failed config=$cfg field=id written=WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY"
  fi

  # Readback verification by SHA-256 (never printing values)
  rb_sec="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_SECRET_ACCESS_KEY --plain -p soleur -c "$cfg" 2>/dev/null || true)"
  rb_kid="$("$T_DOPPLER" secrets get WORKSPACES_HEADER_R2_ACCESS_KEY_ID --plain -p soleur -c "$cfg" 2>/dev/null || true)"
  if [[ "$rb_sec" != "$sec" || "$rb_kid" != "$kid" ]]; then
    die 2 "reason=readback-mismatch config=$cfg"
  fi

  # Activity log check using #14209-safe project+config-delimited regex (prevents _web prefix collision)
  local act_json act_ts
  act_json="$("$T_DOPPLER" activity -p soleur --json 2>/dev/null || true)"
  act_ts="$(printf '%s' "$act_json" | "$T_JQ" -r --arg cfg "$cfg" '
    [.[] | select(((.project // .enclave_project // "") == "soleur")
      and ((.text // "") | test("secrets in " + $cfg + " of soleur project ")))]
    | .[0].created_at // ""
  ' 2>/dev/null || true)"

  if ((changed == 0)) && [[ -z "$act_ts" ]]; then
    say "overwritten config=$cfg key_prefix=${kid:0:8} activity=unchanged"
  elif [[ -n "$act_ts" ]]; then
    say "overwritten config=$cfg key_prefix=${kid:0:8} activity_at=$act_ts"
  else
    die 2 "reason=activity-missing config=$cfg"
  fi
}

do_overwrite_doppler() {
  check_redirect_env
  local -a pairs=()
  if [[ -z "$A_CONFIG" || "$A_CONFIG" == prd_workspaces_luks ]]; then
    local w1_id="${P5_WEB1_SOLEUR_ACCESS_KEY_ID:-}" w1_sec="${P5_WEB1_SOLEUR_SECRET_ACCESS_KEY:-}"
    validate_pair "$w1_id" "$w1_sec" "web1-soleur"
    pairs+=("prd_workspaces_luks|${w1_id}|${w1_sec}")
  fi
  if [[ -z "$A_CONFIG" || "$A_CONFIG" == prd_workspaces_luks_web ]]; then
    local web_id="${P5_WEB_SOLEUR_ACCESS_KEY_ID:-}" web_sec="${P5_WEB_SOLEUR_SECRET_ACCESS_KEY:-}"
    validate_pair "$web_id" "$web_sec" "web-soleur"
    pairs+=("prd_workspaces_luks_web|${web_id}|${web_sec}")
  fi

  local -a all_kids=()
  local entry c k s
  for entry in "${pairs[@]}"; do
    IFS='|' read -r c k s <<<"$entry"
    all_kids+=("$k")
  done
  resolve_tools "${all_kids[@]}"
  [[ -n "$T_DOPPLER" ]] || die 2 "reason=doppler-not-found"

  for entry in "${pairs[@]}"; do
    IFS='|' read -r c k s <<<"$entry"
    overwrite_one_config "$c" "$k" "$s"
  done
}

do_delete_destination() {
  resolve_bucket
  load_staged_legacy
  local sol_role="soleur"
  if ((A_LIVE_SOLEUR == 1)); then
    load_live_pair
    resolve_tools "$LIVE_KID" "$LEGACY_KID"
    sol_role="live"
  else
    load_staged_soleur
    resolve_tools "$SOLEUR_KID" "$LEGACY_KID"
  fi
  init_shm_dir

  list_bucket soleur "$sol_role" "yes"
  local -a sol_keys=("${LIST_KEYS[@]}")
  if ((${#sol_keys[@]} == 0)); then
    say "listing-empty side=soleur"
    say "deleted bucket_class=$A_CLASS count=0"
    exit 0
  fi

  local idx=0 k u leg_f sol_f hdr_f code leg_sha sol_sha
  for k in "${sol_keys[@]}"; do
    idx=$((idx + 1))
    u="$(key_uuid_lower "$k")"
    leg_f="$SHM_WORK/dleg_${idx}.img"
    sol_f="$SHM_WORK/dsol_${idx}.img"
    hdr_f="$SHM_WORK/dop_${idx}.hdr"

    code="$(s3_req legacy legacy own "$k" "$leg_f" "$hdr_f")"
    [[ "$code" == "200" ]] || die 2 "reason=legacy-missing index=$idx"
    code="$(s3_req soleur "$sol_role" own "$k" "$sol_f" "$hdr_f")"
    [[ "$code" == "200" ]] || die 2 "reason=soleur-get-failed index=$idx"

    leg_sha="$("$T_SHA256SUM" "$leg_f" | awk '{print $1}')"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | awk '{print $1}')"
    /usr/bin/shred -u "$leg_f" "$sol_f" 2>/dev/null || /usr/bin/rm -f "$leg_f" "$sol_f"

    if [[ "$leg_sha" != "$sol_sha" ]]; then
      die 2 "reason=destination-differs-from-legacy index=$idx"
    fi

    code="$(s3_req soleur "$sol_role" own "$k" /dev/null "$hdr_f" -X DELETE)"
    [[ "$code" == "204" || "$code" == "200" ]] || die 2 "code=$code reason=delete-failed index=$idx"
    say "delete-allowed bucket_class=$A_CLASS index=$idx uuid_prefix=${u:0:8} reason=equal-sha256"
  done

  list_bucket soleur "$sol_role" "yes"
  if ((${#LIST_KEYS[@]} != 0)); then
    die 2 "reason=delete-incomplete remaining=${#LIST_KEYS[@]}"
  fi
  say "listing-empty side=soleur"
  say "deleted bucket_class=$A_CLASS count=${#sol_keys[@]}"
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
  *) usage_error ;;
esac
