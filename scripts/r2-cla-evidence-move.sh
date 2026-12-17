#!/usr/bin/env bash
# scripts/r2-cla-evidence-move.sh — Dedicated P6 (#13199) soleur-cla-evidence R2 move,
# paginated ListObjectsV2, L6-4c non-signer stop-gate, L6-2 Step 3 FreeTSA provenance sealing,
# 5-target scope probe, WORM probe, live boundary-check, 3-key secret-first Doppler overwrite,
# and two-pass delete-destination wrapper.
#
# Binding CTO rulings P6-1..P6-8; CLO Gate A rulings L6-1..L6-6.
# Pure /usr/bin/curl --aws-sigv4 + FreeTSA openssl ts + local Doppler CLI only. Zero aws CLI. Zero SSH.

# --- Step 0: Fail-closed hardening BEFORE anything else -------------------------------------------
# First statement before `set`: refuse xtrace (Rule A, #7797) and non-privileged shell (-p, Q-H).
# Every `exit 78` is followed by `: "${!:?refusal bypassed}"` so an imported function shadowing exit
# still terminates the shell (R-8). Zero process substitutions appear in this script, keeping `$!` unset.
# shellcheck disable=SC2317
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
  *p*) ;;
  *) builtin printf '[FATAL] run only in the launch shape (/usr/bin/bash --noprofile --norc -p)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
esac
set -euo pipefail
umask 077
ulimit -c 0 2>/dev/null || true
export TZ=UTC0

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
      # shellcheck disable=SC2317
      : "${!:?refusal bypassed}"
    fi
  done
}

# --- Immutable constants (CTO P6-1..P6-8, CLO L6-2..L6-5b) ----------------------------------------
readonly LEGACY_ACCOUNT_ID="4d5ba6f096b2686fbdd404167dd4e125"
readonly SOLEUR_ACCOUNT_ID="66d4f93f7397f196544e9fe84c3557c2"
readonly LEGACY_HOST="https://${LEGACY_ACCOUNT_ID}.r2.cloudflarestorage.com"
readonly SOLEUR_HOST="https://${SOLEUR_ACCOUNT_ID}.r2.cloudflarestorage.com"
readonly LEGACY_ACCOUNT_PREFIX="${LEGACY_ACCOUNT_ID:0:8}"
readonly SOLEUR_ACCOUNT_PREFIX="${SOLEUR_ACCOUNT_ID:0:8}"

readonly CLA_BUCKET="soleur-cla-evidence"
readonly TFSTATE_BUCKET="soleur-terraform-state"
readonly TFSTATE_PRIV_BUCKET="soleur-terraform-state-privileged"
readonly LUKS_WEB1_BUCKET="soleur-workspaces-luks-header"
readonly LUKS_WEB_BUCKET="soleur-workspaces-luks-header-web"
readonly FREETSA_URL="https://freetsa.org/tsr"

readonly FORBIDDEN_ADMIN_PREFIX="bb4a334a"
readonly FIXTURE_PREFIX="f170"
readonly FIXTURE_SUFFIX="f170f170f170"
readonly POLL_CAP_MAX=600
readonly MAX_PAGES=100

readonly PROVENANCE_JSONL_KEY="timestamps/migration-13199-p6/provenance.jsonl"
readonly PROVENANCE_TSR_KEY="timestamps/migration-13199-p6/provenance.tsr"
readonly CLA_SIGN_PHRASE_LC="i have read the cla document and i hereby sign the cla"

readonly SIG_KEY_RE='^signatures/([0-9a-f]{64})\.json$'
readonly ALLOWLIST_KEY_RE='^allowlist/([A-Za-z0-9][A-Za-z0-9._-]*)/([0-9]{4}-q[1-4])\.json$'
readonly TOMBSTONE_KEY_RE='^tombstones/([0-9a-f]{64})\.deleted\.json$'
readonly TS_MANIFEST_KEY_RE='^timestamps/([0-9]{4}-[0-9]{2})/manifest(-[0-9]+-[0-9]+)?\.(jsonl|tsr)$'
readonly TS_PROVENANCE_KEY_RE='^timestamps/migration-13199-p6/provenance\.(jsonl|tsr)$'
readonly PROBE_KEY_RE='^bootstrap-probe/[0-9]{8}T[0-9]{6}Z\.json$'

readonly KID_RE='^[0-9a-f]{32}$'
readonly SEC_RE='^[0-9a-f]{64}$'
readonly PREFIX_RE='^[0-9a-f]{8}$'
readonly SHA256_RE='^[0-9a-f]{64}$'
readonly GIT_SHA_RE='^[0-9a-f]{7,40}$'
readonly ETAG_RE='^[0-9a-f]{32}(-[0-9]{1,5})?$'
readonly SINGLE_ETAG_RE='^[0-9a-f]{32}$'
readonly ISO_UTC_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$'

# --- Closed-grammar output emitter (CLO L6-5b redaction: zero PII/secrets/full-keys) --------------
say() {
  local line="$*" tok
  for tok in $line; do
    case "$tok" in
      key-prefixes|inventory|classified|copied|verified|provenance-sealed|before-boundary|after-boundary|unknown|open|refused|STILL-OPEN|UNEXPECTED-REFUSED|UNEXPECTED-OPEN|scope-ok|worm=ok|overwritten|deleted|listing-empty|error) ;;
      side=legacy|side=soleur) ;;
      config=prd_cla) ;;
      source=soleur|source=legacy) ;;
      mode=strict-equal|mode=frozen-subset|mode=delta|mode=initial|mode=live|mode=staged|mode=resume) ;;
      key_class=signature|key_class=allowlist|key_class=tombstone|key_class=timestamp|key_class=provenance|key_class=probe) ;;
      target=legacy-own|target=soleur-tfstate|target=soleur-tfstate-priv|target=soleur-luks-web1|target=soleur-luks-web) ;;
      activity=unchanged|tsr_verified=ok|tsr_verified=fail) ;;
      keys_written=1|keys_written=2|keys_written=3|readback=ok) ;;
      signer_check=on|signer_check=skipped) ;;
      endpoint_ok=true|endpoint_ok=false|bucket_ok=true|bucket_ok=false) ;;
      written=R2_CLA_EVIDENCE_SECRET|written=R2_CLA_EVIDENCE_ACCESS_KEY_ID|written=R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ACCESS_KEY_ID) ;;
      index=*|count=*|canonical_count=*|copied_count=*|skipped_count=*|signer_count=*|non_signer_count=*|signature_count=*|allowlist_count=*|tombstone_count=*|timestamp_count=*|provenance_count=*|probe_count=*|extra_count=*|pages=*|bytes=*|code=*)
        if ! [[ "$tok" =~ ^(index|count|canonical_count|copied_count|skipped_count|signer_count|non_signer_count|signature_count|allowlist_count|tombstone_count|timestamp_count|provenance_count|probe_count|extra_count|pages|bytes)=[0-9]{1,12}$|^code=[0-9]{3}$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      key_prefix=*|soleur_prefix=*|legacy_prefix=*|restore_prefix=*|key_hash_prefix=*)
        if ! [[ "$tok" =~ ^(key_prefix|soleur_prefix|legacy_prefix|restore_prefix|key_hash_prefix)=[0-9a-f]{8}$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      sha256=*|manifest=*|provenance_sha256=*|tsr_sha256=*)
        if ! [[ "$tok" =~ ^(sha256|manifest|provenance_sha256|tsr_sha256)=[0-9a-f]{64}$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      etag=*|legacy_etag=*)
        if ! [[ "$tok" =~ ^(etag|legacy_etag)=([0-9a-f]{32}(-[0-9]{1,5})?|none)$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      activity_at=*)
        if ! [[ "${tok#activity_at=}" =~ $ISO_UTC_RE ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      reason=*)
        if ! [[ "$tok" =~ ^reason=[a-z0-9-]+$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      label=*)
        if ! [[ "$tok" =~ ^label=[a-z0-9-]+$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      *)
        printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
        exit 78
        # shellcheck disable=SC2317
        : "${!:?refusal bypassed}" ;;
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

# --- Resolve repo root & pinned absolute tool paths -----------------------------------------------
SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
FREETSA_CA_DEFAULT="${REPO_ROOT}/apps/cla-evidence/freetsa/cacert.pem"
FREETSA_TSA_DEFAULT="${REPO_ROOT}/apps/cla-evidence/freetsa/tsa.crt"
FREETSA_CA_SEAL="$FREETSA_CA_DEFAULT"
FREETSA_TSA_SEAL="$FREETSA_TSA_DEFAULT"

T_CURL="/usr/bin/curl"
T_OPENSSL="/usr/bin/openssl"
T_SHA256SUM="/usr/bin/sha256sum"
T_MD5SUM="/usr/bin/md5sum"
T_JQ="/usr/bin/jq"
T_DOPPLER=""
T_GIT="/usr/bin/git"
T_BASE64="/usr/bin/base64"
T_STAT="/usr/bin/stat"
T_FINDMNT="/usr/bin/findmnt"
T_SHRED="/usr/bin/shred"
T_ENV="/usr/bin/env"
T_GREP="/usr/bin/grep"
T_SORT="/usr/bin/sort"
T_DATE="/usr/bin/date"
T_MKTEMP="/usr/bin/mktemp"
T_CHMOD="/usr/bin/chmod"
T_SLEEP="/usr/bin/sleep"
T_RM="/usr/bin/rm"
T_TEE="/usr/bin/tee"
T_CP="/usr/bin/cp"
T_MKDIR="/usr/bin/mkdir"

# --- /dev/shm tmpfs scratch management (zero persistent disk writes) ------------------------------
SHM_WORK=""
cleanup_shm() {
  if [[ -n "$SHM_WORK" && -d "$SHM_WORK" ]]; then
    /usr/bin/find "$SHM_WORK" -type f ! -type l -exec "$T_SHRED" -u {} + 2>/dev/null || true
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
  # Pinned $T_MKTEMP creates the dir; SHM_WORK is then rebound from the absolute SHM_BASE root so
  # fixture-scan.py --rule relative can prove SHM_WORK inherits /dev/shm, and must equal what mktemp made.
  local made
  made="$("$T_MKTEMP" -d "${SHM_BASE}/r2cem-XXXXXXXX")" || die 2 "reason=shm-mktemp"
  [[ "${SHM_BASE}/${made##*/}" == "$made" ]] || die 2 "reason=shm-mktemp"
  SHM_WORK="${SHM_BASE}/${made##*/}"
  "$T_CHMOD" 0700 "$SHM_WORK" || die 2 "reason=shm-chmod"
}

# --- Argument parsing -----------------------------------------------------------------------------
(($# >= 1)) || usage_error
MODE="$1"
shift

A_SIDE=""
A_EXPECT=""
A_POLL=0
A_STAGED=0
A_LIVE=0
A_LIVE_SOLEUR=0
A_DELTA=0
A_FROZEN_SUBSET=0
A_EXPECT_PREFIX=""
A_REJECT_PREFIX=""
A_MANIFEST=""
A_SOURCE="soleur"
A_CLA_JSON=""
A_PRE_MANIFEST=""
A_PRE_R2_KEY=""
A_PRE_GIT_SHA=""
A_OUT_DIR=""
A_RESUME_FROM=""

declare -A GIVEN=()

while (($# > 0)); do
  flag="$1"
  case "$flag" in
    --staged)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_STAGED=1; shift ;;
    --live)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_LIVE=1; shift ;;
    --live-soleur)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_LIVE_SOLEUR=1; shift ;;
    --delta)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_DELTA=1; shift ;;
    --frozen-subset)
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1; A_FROZEN_SUBSET=1; shift ;;
    --side|--expect|--poll|--expect-key-prefix|--reject-key-prefix|--receipt-manifest|--source|--cla-json|--pre-migration-manifest|--pre-migration-r2-key|--pre-migration-git-sha|--out-dir|--resume-from)
      (($# >= 2)) || usage_error
      [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
      GIVEN[$flag]=1
      val="$2"
      shift 2
      case "$flag" in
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
        --source) [[ "$val" == soleur || "$val" == legacy ]] || usage_error; A_SOURCE="$val" ;;
        --cla-json)
          [[ -n "$val" ]] || usage_error
          # Test-only ledger override: production reads origin/cla-signatures (L6-4c). Refused before
          # any credential load unless the fixture seam is requested; resolve_tools then proves it.
          if [[ -z "${R2_CLA_MOVE_TOOLDIR:-}" ]]; then
            printf 'error reason=cla-json-seam-refused\n' >&2
            exit 78
            # shellcheck disable=SC2317
            : "${!:?refusal bypassed}"
          fi
          A_CLA_JSON="$val" ;;
        --pre-migration-manifest) [[ "$val" =~ $SHA256_RE ]] || usage_error; A_PRE_MANIFEST="$val" ;;
        --pre-migration-r2-key) [[ "$val" =~ $TS_MANIFEST_KEY_RE && "$val" == *.jsonl ]] || usage_error; A_PRE_R2_KEY="$val" ;;
        --pre-migration-git-sha) [[ "$val" =~ $GIT_SHA_RE ]] || usage_error; A_PRE_GIT_SHA="$val" ;;
        --out-dir) [[ -n "$val" ]] || usage_error; A_OUT_DIR="$val" ;;
        --resume-from) [[ -n "$val" ]] || usage_error; A_RESUME_FROM="$val" ;;
      esac ;;
    *) usage_error ;;
  esac
done

only_flags() {
  local allowed=" $* " f
  for f in "${!GIVEN[@]}"; do
    if [[ "$allowed" != *" $f "* ]]; then
      usage_error
    fi
  done
}

# --- Tool resolution (test seam honoured ONLY when EVERY loaded secret carries fixture sentinel) --
resolve_tools() {
  local all_fixture=1 k
  if (($# == 0)); then all_fixture=0; fi
  for k in "$@"; do
    if [[ "$k" != "${FIXTURE_PREFIX}"*"${FIXTURE_SUFFIX}" ]]; then
      all_fixture=0
    fi
  done

  if [[ -n "${R2_CLA_MOVE_TOOLDIR:-}" || -n "${R2_CLA_MOVE_SHM_DIR:-}" || -n "${R2_CLA_MOVE_FREETSA_CA:-}" || -n "${R2_CLA_MOVE_FREETSA_TSA:-}" ]]; then
    if ((all_fixture != 1)); then
      printf 'error reason=test-seam-refused\n' >&2
      exit 78
      # shellcheck disable=SC2317
      : "${!:?refusal bypassed}"
    fi
    if [[ -n "${R2_CLA_MOVE_TOOLDIR:-}" ]]; then
      if [[ "${R2_CLA_MOVE_TOOLDIR}" != /* || ! -d "${R2_CLA_MOVE_TOOLDIR}" ]]; then
        printf 'error reason=test-seam-refused\n' >&2
        exit 78
        # shellcheck disable=SC2317
        : "${!:?refusal bypassed}"
      fi
      [[ -x "${R2_CLA_MOVE_TOOLDIR}/curl" ]] && T_CURL="${R2_CLA_MOVE_TOOLDIR}/curl"
      [[ -x "${R2_CLA_MOVE_TOOLDIR}/doppler" ]] && T_DOPPLER="${R2_CLA_MOVE_TOOLDIR}/doppler"
    fi
    if [[ -n "${R2_CLA_MOVE_SHM_DIR:-}" ]]; then
      if [[ "${R2_CLA_MOVE_SHM_DIR}" != /* || ! -d "${R2_CLA_MOVE_SHM_DIR}" ]]; then
        printf 'error reason=test-seam-refused\n' >&2
        exit 78
        # shellcheck disable=SC2317
        : "${!:?refusal bypassed}"
      fi
      SHM_BASE="${R2_CLA_MOVE_SHM_DIR}"
    fi
    if [[ -n "${R2_CLA_MOVE_FREETSA_CA:-}" ]]; then
      if [[ "${R2_CLA_MOVE_FREETSA_CA}" != /* || ! -f "${R2_CLA_MOVE_FREETSA_CA}" ]]; then
        printf 'error reason=test-seam-refused\n' >&2
        exit 78
        # shellcheck disable=SC2317
        : "${!:?refusal bypassed}"
      fi
      FREETSA_CA_SEAL="${R2_CLA_MOVE_FREETSA_CA}"
    fi
    if [[ -n "${R2_CLA_MOVE_FREETSA_TSA:-}" ]]; then
      if [[ "${R2_CLA_MOVE_FREETSA_TSA}" != /* || ! -f "${R2_CLA_MOVE_FREETSA_TSA}" ]]; then
        printf 'error reason=test-seam-refused\n' >&2
        exit 78
        # shellcheck disable=SC2317
        : "${!:?refusal bypassed}"
      fi
      FREETSA_TSA_SEAL="${R2_CLA_MOVE_FREETSA_TSA}"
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
LIVE_ENDPOINT_ENV="${R2_CLA_EVIDENCE_ENDPOINT:-}"
LIVE_BUCKET_ENV="${R2_CLA_EVIDENCE_BUCKET:-}"

scrub_cred_env() {
  local v
  for v in \
    P6_CLA_SOLEUR_ACCESS_KEY_ID P6_CLA_SOLEUR_SECRET_ACCESS_KEY \
    P6_CLA_LEGACY_READ_ACCESS_KEY_ID P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY \
    P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY \
    R2_CLA_EVIDENCE_ACCESS_KEY_ID R2_CLA_EVIDENCE_SECRET \
    R2_CLA_EVIDENCE_ENDPOINT R2_CLA_EVIDENCE_BUCKET; do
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

assert_distinct_pair_prefixes() {
  local kid_a="$1" kid_b="$2"
  if [[ "${kid_a:0:8}" == "${kid_b:0:8}" ]]; then
    die 2 "reason=same-prefix"
  fi
}

SOLEUR_KID="" SOLEUR_SEC=""
LEGACY_KID="" LEGACY_SEC=""
RESTORE_KID="" RESTORE_SEC=""
LIVE_KID="" LIVE_SEC=""

load_staged_soleur() {
  SOLEUR_KID="${P6_CLA_SOLEUR_ACCESS_KEY_ID:-}"
  SOLEUR_SEC="${P6_CLA_SOLEUR_SECRET_ACCESS_KEY:-}"
  validate_pair "$SOLEUR_KID" "$SOLEUR_SEC" "staged-soleur"
}

load_staged_legacy_read() {
  LEGACY_KID="${P6_CLA_LEGACY_READ_ACCESS_KEY_ID:-}"
  LEGACY_SEC="${P6_CLA_LEGACY_READ_SECRET_ACCESS_KEY:-}"
  validate_pair "$LEGACY_KID" "$LEGACY_SEC" "staged-legacy-read"
}

load_staged_legacy_restore() {
  RESTORE_KID="${P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID:-}"
  RESTORE_SEC="${P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY:-}"
  validate_pair "$RESTORE_KID" "$RESTORE_SEC" "staged-legacy-restore"
}

load_live_pair() {
  LIVE_KID="${R2_CLA_EVIDENCE_ACCESS_KEY_ID:-}"
  LIVE_SEC="${R2_CLA_EVIDENCE_SECRET:-}"
  validate_pair "$LIVE_KID" "$LIVE_SEC" "live"
}

# --- Pure bash + /usr/bin/base64 Content-MD5 from 32-hex MD5 --------------------------------------
md5_b64_from_hex() {
  local hex="$1" esc="" i
  for ((i = 0; i < 32; i += 2)); do
    esc+="\\x${hex:i:2}"
  done
  printf '%b' "$esc" | "$T_BASE64"
}

key_sha256() {
  printf '%s' "$1" | "$T_SHA256SUM" | /usr/bin/awk '{print $1}'
}

compute_manifest() {
  local lines="$1"
  printf '%s' "$lines" | "$T_SHA256SUM" | /usr/bin/awk '{print $1}'
}

default_content_type() {
  local k="$1"
  case "$k" in
    *.json)  printf 'application/json' ;;
    *.jsonl) printf 'application/x-ndjson' ;;
    *.tsr)   printf 'application/timestamp-reply' ;;
    *)       printf 'application/octet-stream' ;;
  esac
}

# --- S3 SigV4 curl helper (-K /dev/fd/3 only, --disable first, --globoff, --noproxy '*') ----------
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
    soleur)  kid="$SOLEUR_KID";  sec="$SOLEUR_SEC" ;;
    legacy)  kid="$LEGACY_KID";  sec="$LEGACY_SEC" ;;
    restore) kid="$RESTORE_KID"; sec="$RESTORE_SEC" ;;
    live)    kid="$LIVE_KID";    sec="$LIVE_SEC" ;;
    *) die 2 "reason=bad-role" ;;
  esac
  case "$slot" in
    own)          bucket="$CLA_BUCKET" ;;
    tfstate)      bucket="$TFSTATE_BUCKET" ;;
    tfstate-priv) bucket="$TFSTATE_PRIV_BUCKET" ;;
    luks-web1)    bucket="$LUKS_WEB1_BUCKET" ;;
    luks-web)     bucket="$LUKS_WEB_BUCKET" ;;
    *) die 2 "reason=bad-slot" ;;
  esac
  # No `--path-as-is`: curl >= 8.x refuses it with `--aws-sigv4` (exit 43, every request read as
  # 000; #13199 P6 H4, 2026-12-17). Instead the path is refused here if it holds a `.` or `..`
  # segment, so curl's dot-segment squashing can never change what is signed or sent.
  local path_only="${path_q%%\?*}"
  case "/${bucket}${path_only}/" in
    */./*|*/../*) die 2 "reason=dot-segment-path" ;;
  esac
  url="${host}/${bucket}${path_q}"
  cfg_f="$("$T_MKTEMP" "${SHM_WORK}/curl-cfg.XXXXXXXX")"
  "$T_CHMOD" 0600 "$cfg_f"
  printf 'user = "%s:%s"\n' "$kid" "$sec" | "$T_TEE" "$cfg_f" >/dev/null

  local -a env_cmd=("$T_ENV" -i "PATH=/usr/bin:/bin")
  if ((FIXTURE_SEAM_ACTIVE == 1)); then
    [[ -n "${FAKE_R2_STORE:-}" ]] && env_cmd+=("FAKE_R2_STORE=${FAKE_R2_STORE}")
    [[ -n "${FAKE_FREETSA_DIR:-}" ]] && env_cmd+=("FAKE_FREETSA_DIR=${FAKE_FREETSA_DIR}")
  fi

  local -a method_args
  if [[ "$method" == "HEAD" ]]; then
    method_args=(--head)
  else
    method_args=(-X "$method")
  fi
  local -a curl_args=(
    --disable --globoff --proto '=https' --proto-redir '=https' --noproxy '*'
    --silent --connect-timeout 10 --max-time 120 --aws-sigv4 'aws:amz:auto:s3'
    -K /dev/fd/3
    "${method_args[@]}"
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

# Unauthenticated FreeTSA POST (RFC 3161)
freetsa_post() {
  local tsq_f="$1" hdr_out="$2" tsr_out="$3" code
  local -a env_cmd=("$T_ENV" -i "PATH=/usr/bin:/bin")
  if ((FIXTURE_SEAM_ACTIVE == 1)); then
    [[ -n "${FAKE_R2_STORE:-}" ]] && env_cmd+=("FAKE_R2_STORE=${FAKE_R2_STORE}")
    [[ -n "${FAKE_FREETSA_DIR:-}" ]] && env_cmd+=("FAKE_FREETSA_DIR=${FAKE_FREETSA_DIR}")
  fi
  code="$("${env_cmd[@]}" "$T_CURL" \
    --disable --globoff --proto '=https' --proto-redir '=https' --noproxy '*' \
    --silent --connect-timeout 15 --max-time 60 \
    -X POST \
    -H 'Content-Type: application/timestamp-query' \
    --data-binary "@${tsq_f}" \
    -D "$hdr_out" \
    -o "$tsr_out" \
    -w '%{http_code}' \
    "$FREETSA_URL" 2>/dev/null || echo "000")"
  if ! [[ "$code" =~ ^[0-9]{3}$ ]]; then
    code="000"
  fi
  printf '%s' "$code"
}

# --- HTTP header parsers --------------------------------------------------------------------------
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

parse_content_type() {
  local hdr_f="$1" raw
  raw="$(/usr/bin/awk '
    BEGIN { val = "" }
    {
      line = $0
      sub(/\r$/, "", line)
      low = tolower(line)
      if (low ~ /^content-type:/) {
        sub(/^[^:]*:[[:space:]]*/, "", line)
        gsub(/[[:space:]]+$/, "", line)
        val = line
      }
    }
    END { print val }
  ' "$hdr_f")"
  printf '%s' "$raw"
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

# --- Strict key classifier (P6-2) -----------------------------------------------------------------
classify_key() {
  local k="$1" side="$2"
  if [[ "$k" =~ $SIG_KEY_RE ]]; then
    printf 'signature'
  elif [[ "$k" =~ $ALLOWLIST_KEY_RE ]]; then
    printf 'allowlist'
  elif [[ "$k" =~ $TOMBSTONE_KEY_RE ]]; then
    printf 'tombstone'
  elif [[ "$k" =~ $TS_MANIFEST_KEY_RE ]]; then
    printf 'timestamp'
  elif [[ "$k" =~ $TS_PROVENANCE_KEY_RE && "$side" == "soleur" ]]; then
    printf 'provenance'
  elif [[ "$k" =~ $PROBE_KEY_RE && "$side" == "legacy" ]]; then
    printf 'probe'
  else
    return 1
  fi
}

# --- Paginated strict ListObjectsV2 XML parser ----------------------------------------------------
LIST_CANONICAL_KEYS=()
LIST_PROV_KEYS=()
LIST_PROBE_KEYS=()
declare -A LIST_META_SIZE=()
declare -A LIST_META_ETAG=()
declare -A LIST_META_LM=()
declare -A LIST_META_CLASS=()
LIST_PAGES=0
LIST_PARSE_ERR=""

xml_unescape() {
  local s="$1"
  # Use jq (immune to bash 5.2+ patsub_replacement where unescaped & expands to the match)
  printf '%s' "$s" | "$T_JQ" -Rr '
    gsub("&quot;"; "\"")
    | gsub("&apos;"; "\u0027")
    | gsub("&lt;"; "<")
    | gsub("&gt;"; ">")
    | gsub("&amp;"; "&")
  '
}

list_bucket_paginated() {
  local side="$1" role="$2" allow_empty="$3"
  LIST_CANONICAL_KEYS=()
  LIST_PROV_KEYS=()
  LIST_PROBE_KEYS=()
  LIST_META_SIZE=()
  LIST_META_ETAG=()
  LIST_META_LM=()
  LIST_META_CLASS=()
  LIST_PAGES=0
  LIST_PARSE_ERR=""

  local -A seen_tokens=()
  local -A seen_keys=()
  local next_tok="" page_num=0
  local all_tsv="$SHM_WORK/list_all_${side}.tsv"
  : > "$all_tsv"

  while :; do
    page_num=$((page_num + 1))
    if ((page_num > MAX_PAGES)); then
      LIST_PARSE_ERR="pagination-limit"
      return 1
    fi
    local q="?list-type=2"
    if [[ -n "$next_tok" ]]; then
      local enc_tok
      enc_tok="$(printf '%s' "$next_tok" | "$T_JQ" -Rr '@uri')"
      q="?continuation-token=${enc_tok}&list-type=2"
    fi
    local hdr_f="$SHM_WORK/list_${side}_p${page_num}.hdr"
    local body_f="$SHM_WORK/list_${side}_p${page_num}.xml"
    local code
    code="$(s3_req "$side" "$role" "own" GET "$q" "$hdr_f" "$body_f")"
    "$T_RM" -f "$hdr_f"
    if [[ "$code" != "200" ]]; then
      "$T_RM" -f "$body_f"
      LIST_PARSE_ERR="http-${code}"
      return 2
    fi

    local page_tsv="$SHM_WORK/list_${side}_p${page_num}.tsv"
    /usr/bin/awk '
      BEGIN { buf = "" }
      { gsub(/\r/, ""); buf = buf $0 }
      END {
        if (index(buf, "<ListBucketResult") == 0 || index(buf, "</ListBucketResult>") == 0) {
          print "ERR\tmalformed-listing"
          exit
        }
        trunc = ""
        if (match(buf, /<IsTruncated>[^<]+<\/IsTruncated>/)) {
          trunc = substr(buf, RSTART + 13, RLENGTH - 27)
        }
        if (trunc != "true" && trunc != "false") {
          print "ERR\tmalformed-listing"
          exit
        }
        kc = ""
        if (match(buf, /<KeyCount>[0-9]+<\/KeyCount>/)) {
          kc = substr(buf, RSTART + 10, RLENGTH - 21)
          if (length(kc) > 6) {
            kc = ""
          }
        }
        if (kc == "") {
          print "ERR\tmalformed-listing"
          exit
        }
        ntok = ""
        if (match(buf, /<NextContinuationToken>[^<]*<\/NextContinuationToken>/)) {
          ntok = substr(buf, RSTART + 23, RLENGTH - 47)
        }
        printf "META\t%s\t%s\t%s\n", trunc, kc, (ntok == "" ? "-" : ntok)

        s = buf
        cnt = 0
        while (index(s, "<Contents>") > 0) {
          i1 = index(s, "<Contents>")
          s = substr(s, i1 + 10)
          i2 = index(s, "</Contents>")
          if (i2 == 0) { print "ERR\tmalformed-listing"; exit }
          blk = substr(s, 1, i2 - 1)
          s = substr(s, i2 + 11)

          k1 = index(blk, "<Key>"); k2 = index(blk, "</Key>")
          if (k1 == 0 || k2 == 0 || k2 <= k1 + 5) { print "ERR\tmalformed-listing"; exit }
          k = substr(blk, k1 + 5, k2 - k1 - 5)
          if (index(k, "<") > 0 || index(k, "&") > 0 || index(k, "\t") > 0) { print "ERR\tmalformed-listing"; exit }

          sz = "0"
          if (match(blk, /<Size>[0-9]+<\/Size>/)) {
            sz = substr(blk, RSTART + 6, RLENGTH - 13)
          }
          lm = "-"
          if (match(blk, /<LastModified>[^<]+<\/LastModified>/)) {
            lm = substr(blk, RSTART + 14, RLENGTH - 29)
          }
          et = "-"
          if (match(blk, /<ETag>[^<]+<\/ETag>/)) {
            et = substr(blk, RSTART + 6, RLENGTH - 13)
          }
          cnt++
          printf "ITEM\t%s\t%s\t%s\t%s\n", k, sz, lm, et
        }
        printf "COUNT\t%d\n", cnt
      }
    ' "$body_f" > "$page_tsv"
    "$T_RM" -f "$body_f"

    local p_trunc="" p_kc="" p_ntok="" p_cnt="" p_err=""
    local tag f1 f2 f3 f4
    while IFS=$'\t' read -r tag f1 f2 f3 f4; do
      case "$tag" in
        ERR)
          p_err="$f1"
          break ;;
        META)
          p_trunc="$f1"; p_kc="$f2"; p_ntok="$f3" ;;
        ITEM)
          if [[ -n "${seen_keys[$f1]:-}" ]]; then
            p_err="duplicate-key"
            break
          fi
          seen_keys[$f1]=1
          printf '%s\t%s\t%s\t%s\n' "$f1" "$f2" "$f3" "$f4" >> "$all_tsv" ;;
        COUNT)
          p_cnt="$f1" ;;
      esac
    done < "$page_tsv"
    "$T_RM" -f "$page_tsv"
    if [[ -n "$p_err" ]]; then
      LIST_PARSE_ERR="$p_err"
      "$T_RM" -f "$all_tsv"
      return 1
    fi

    if [[ -z "$p_kc" || ! "$p_kc" =~ ^[0-9]{1,6}$ || -z "$p_cnt" || "$((10#$p_kc))" -ne "$((10#$p_cnt))" ]]; then
      LIST_PARSE_ERR="malformed-listing"
      "$T_RM" -f "$all_tsv"
      return 1
    fi

    if [[ "$p_trunc" == "true" ]]; then
      if [[ -z "$p_ntok" || "$p_ntok" == "-" ]]; then
        LIST_PARSE_ERR="malformed-listing"
        "$T_RM" -f "$all_tsv"
        return 1
      fi
      local unesc_tok tok_h
      unesc_tok="$(xml_unescape "$p_ntok")"
      tok_h="$(key_sha256 "$unesc_tok")"
      if [[ -n "${seen_tokens[$tok_h]:-}" ]]; then
        LIST_PARSE_ERR="pagination-loop"
        "$T_RM" -f "$all_tsv"
        return 1
      fi
      seen_tokens[$tok_h]=1
      next_tok="$unesc_tok"
    else
      break
    fi
  done

  LIST_PAGES="$page_num"
  local sorted_tsv="$SHM_WORK/list_sorted_${side}.tsv"
  LC_ALL=C "$T_SORT" -t $'\t' -k1,1 "$all_tsv" > "$sorted_tsv"
  "$T_RM" -f "$all_tsv"

  local k sz lm raw_et norm_et cls bad_key=0 bad_meta=0
  while IFS=$'\t' read -r k sz lm raw_et; do
    [[ -n "$k" ]] || continue
    if [[ "$lm" != "-" && ! "$lm" =~ $ISO_UTC_RE ]]; then
      bad_meta=1
      break
    fi
    if ! cls="$(classify_key "$k" "$side")"; then
      bad_key=1
      break
    fi
    norm_et="$(xml_unescape "$raw_et")"
    norm_et="${norm_et//\"/}"
    norm_et="${norm_et,,}"
    if [[ "$norm_et" == "-" || -z "$norm_et" ]]; then
      norm_et="none"
    fi
    LIST_META_SIZE[$k]="$sz"
    LIST_META_ETAG[$k]="$norm_et"
    LIST_META_LM[$k]="$lm"
    LIST_META_CLASS[$k]="$cls"
    case "$cls" in
      probe)      LIST_PROBE_KEYS+=("$k") ;;
      provenance) LIST_PROV_KEYS+=("$k") ;;
      *)          LIST_CANONICAL_KEYS+=("$k") ;;
    esac
  done < "$sorted_tsv"
  "$T_RM" -f "$sorted_tsv"
  if ((bad_meta == 1)); then
    LIST_PARSE_ERR="malformed-listing"
    return 1
  fi
  if ((bad_key == 1)); then
    LIST_PARSE_ERR="unknown-key"
    return 1
  fi

  # Check for orphan .tsr without matching .jsonl in timestamps/
  local -A ts_set=()
  for k in "${LIST_CANONICAL_KEYS[@]}"; do
    [[ "$k" == timestamps/* ]] && ts_set[$k]=1
  done
  for k in "${LIST_CANONICAL_KEYS[@]}"; do
    if [[ "$k" == timestamps/*.tsr ]]; then
      local paired="${k%.tsr}.jsonl"
      if [[ -z "${ts_set[$paired]:-}" ]]; then
        LIST_PARSE_ERR="orphan-tsr"
        return 1
      fi
    fi
  done

  if ((${#LIST_CANONICAL_KEYS[@]} == 0)) && [[ "$allow_empty" != "yes" ]]; then
    LIST_PARSE_ERR="empty-listing"
    return 1
  fi
  return 0
}

list_bucket_or_die() {
  local side="$1" role="$2" allow_empty="$3" rc=0
  list_bucket_paginated "$side" "$role" "$allow_empty" || rc=$?
  if ((rc == 2)); then
    local code="${LIST_PARSE_ERR#http-}"
    die 2 "code=$code reason=list-failed side=$side"
  elif ((rc != 0)); then
    local err_rc=1
    [[ "$LIST_PARSE_ERR" == "malformed-listing" ]] && err_rc=2
    die "$err_rc" "reason=$LIST_PARSE_ERR side=$side"
  fi
}

# --- CLA ledger loader & validator (L6-4c) --------------------------------------------------------
load_and_validate_cla_json() {
  local out_f="$SHM_WORK/cla_ledger.json"
  if [[ -n "$A_CLA_JSON" ]]; then
    # Deliberately unreachable today (every caller runs resolve_tools first); backstop for a future caller that does not.
    if ((FIXTURE_SEAM_ACTIVE != 1)); then
      printf 'error reason=cla-json-seam-refused\n' >&2
      exit 78
      # shellcheck disable=SC2317
      : "${!:?refusal bypassed}"
    fi
    if [[ ! -r "$A_CLA_JSON" ]]; then
      die 1 "reason=cla-ledger-invalid"
    fi
    "$T_CP" "$A_CLA_JSON" "$out_f"
  else
    if ! "$T_GIT" -C "$REPO_ROOT" show "origin/cla-signatures:signatures/cla.json" > "$out_f" 2>/dev/null; then
      die 1 "reason=cla-ledger-invalid"
    fi
  fi
  # Live cla.json has signedContributors array and NO schema_version field; slurp asserts single JSON value
  if ! "$T_JQ" -e -s '
    length == 1
    and (.[0] | type == "object"
      and (.signedContributors | type == "array" and length > 0)
      and all(.signedContributors[]; type == "object" and (.id | type == "number" and . >= 0 and floor == .)))
  ' "$out_f" >/dev/null 2>&1; then
    die 1 "reason=cla-ledger-invalid"
  fi
  printf '%s' "$out_f"
}

# --- Shared Helper 1: validate_legacy_object() (per-prefix schema/SHA/L6-4c/FreeTSA verify) -------
# Sets VALIDATE_SIGNER_VERDICT to "signer" | "non-signer" | "n/a"
VALIDATE_SIGNER_VERDICT="n/a"

validate_legacy_object() {
  local k="$1" obj_f="$2" cla_json_f="$3" ts_cache_dir="$4"
  VALIDATE_SIGNER_VERDICT="n/a"
  local cls
  cls="$(classify_key "$k" "legacy")" || die 1 "reason=unknown-key"

  case "$cls" in
    signature)
      local key_sha actual_sha
      [[ "$k" =~ $SIG_KEY_RE ]] || die 1 "reason=unknown-key"
      key_sha="${BASH_REMATCH[1]}"
      actual_sha="$("$T_SHA256SUM" "$obj_f" | /usr/bin/awk '{print $1}')"
      if [[ "$actual_sha" != "$key_sha" ]]; then
        die 1 "reason=content-sha-mismatch"
      fi
      # Schema version & shape validation (single JSON object; all 4 capture_method values)
      if ! "$T_JQ" -e -s '
        length == 1
        and (.[0] |
          type == "object"
          and .schema_version == "1.0"
          and (.capture_method | IN("live", "live-degraded", "backfilled", "backfilled-pre-existed"))
          and (.comment_id | type == "number" and . >= 0 and floor == .)
          and (.actor | type == "object"
               and (.login | type == "string" and length > 0)
               and (.id | type == "number" and . >= 0 and floor == .)
               and (.type | IN("User", "Bot")))
          and (.pr_of_record | type == "object"
               and (.number | type == "number" and . > 0 and floor == .)
               and (.repo | type == "string" and length > 0))
          and (.cla_doc | type == "object"
               and (.path | type == "string" and length > 0)
               and (.git_sha | type == "string" and test("^[0-9a-f]{7,40}$"))
               and (.content_sha256 | type == "string" and test("^[0-9a-f]{64}$")))
          and (.signed_at | type == "string" and length > 0)
          and (
            if .comment_body == null or .comment_body_sha256 == null then
              (.capture_method == "live-degraded" and .comment_body == null and .comment_body_sha256 == null)
            else
              ((.comment_body | type == "string") and (.comment_body_sha256 | type == "string" and test("^[0-9a-f]{64}$")))
            end
          )
        )
      ' "$obj_f" >/dev/null 2>&1; then
        die 1 "reason=schema-version-mismatch"
      fi
      # Raw UTF-8 comment_body_sha256 check via jq -j (NEVER strips trailing \n!)
      local has_body
      has_body="$("$T_JQ" -r 'if .comment_body != null then "yes" else "no" end' "$obj_f")"
      if [[ "$has_body" == "yes" ]]; then
        local want_csha got_csha
        want_csha="$("$T_JQ" -r '.comment_body_sha256' "$obj_f")"
        got_csha="$("$T_JQ" -j '.comment_body' "$obj_f" | "$T_SHA256SUM" | /usr/bin/awk '{print $1}')"
        if [[ "$got_csha" != "$want_csha" ]]; then
          die 1 "reason=comment-sha-mismatch"
        fi
      fi
      # L6-4c signer classification against cla.json (reject cross-signer comment_id regardless of body)
      if [[ -n "$cla_json_f" ]]; then
        local is_signer
        # shellcheck disable=SC2016
        is_signer="$("$T_JQ" -r --slurpfile cla "$cla_json_f" --arg phrase "$CLA_SIGN_PHRASE_LC" '
          if .actor.type == "Bot" then
            "non-signer"
          else
            .actor.id as $aid
            | .comment_id as $cid
            | (($cla[0].signedContributors // []) | any((.comment_id != null and .comment_id != 0 and .comment_id == $cid) and .id != $aid)) as $other_owner
            | (($cla[0].signedContributors // []) | any(.id == $aid and .comment_id == $cid)) as $exact_match
            | (($cla[0].signedContributors // []) | any(.id == $aid)) as $id_enrolled
            | ((.comment_body != null) and ((.comment_body | ascii_downcase) | contains($phrase))) as $phrase_match
            | if $other_owner then "non-signer"
              elif ($exact_match or ($id_enrolled and $phrase_match)) then "signer"
              else "non-signer" end
          end
        ' "$obj_f" 2>/dev/null || echo "non-signer")"
        if [[ "$is_signer" == "signer" ]]; then
          VALIDATE_SIGNER_VERDICT="signer"
        else
          VALIDATE_SIGNER_VERDICT="non-signer"
        fi
      fi
      ;;
    allowlist)
      local key_psafe key_q
      [[ "$k" =~ $ALLOWLIST_KEY_RE ]] || die 1 "reason=unknown-key"
      key_psafe="${BASH_REMATCH[1]}"
      key_q="${BASH_REMATCH[2]}"
      # shellcheck disable=SC2016
      if ! "$T_JQ" -e -s --arg ps "$key_psafe" --arg q "$key_q" '
        length == 1
        and (.[0] |
          type == "object"
          and .schema_version == "1.0"
          and (.principal | type == "string" and length > 0)
          and .quarter == $q
          and ((.principal | gsub("\\[bot\\]"; "-bot")) == $ps)
        )
      ' "$obj_f" >/dev/null 2>&1; then
        die 1 "reason=schema-version-mismatch"
      fi
      ;;
    tombstone)
      local key_tsha
      [[ "$k" =~ $TOMBSTONE_KEY_RE ]] || die 1 "reason=unknown-key"
      key_tsha="${BASH_REMATCH[1]}"
      # shellcheck disable=SC2016
      if ! "$T_JQ" -e -s --arg sha "$key_tsha" '
        length == 1
        and (.[0] |
          type == "object"
          and .schema_version == "1.0"
          and .prior_object_sha == $sha
          and (.deleted_at | type == "string" and length > 0)
          and (.gdpr_request_ref | type == "string" and length > 0)
        )
      ' "$obj_f" >/dev/null 2>&1; then
        die 1 "reason=schema-version-mismatch"
      fi
      ;;
    timestamp)
      if [[ "$k" == *.jsonl ]]; then
        # Committed fixtures/manifest.jsonl omits schema_version: validate every line as JSON object
        if ! "$T_JQ" -e -s 'length > 0 and all(.[]; type == "object")' "$obj_f" >/dev/null 2>&1; then
          die 1 "reason=malformed-manifest"
        fi
        if [[ -n "$ts_cache_dir" ]]; then
          local ksha
          ksha="$(key_sha256 "$k")"
          "$T_CP" "$obj_f" "${ts_cache_dir}/${ksha}.jsonl"
        fi
      elif [[ "$k" == *.tsr ]]; then
        local paired_key="${k%.tsr}.jsonl"
        local paired_ksha paired_f vout vrc=0
        paired_ksha="$(key_sha256 "$paired_key")"
        paired_f="${ts_cache_dir}/${paired_ksha}.jsonl"
        if [[ ! -f "$paired_f" ]]; then
          die 1 "reason=orphan-tsr"
        fi
        vout="$("$T_OPENSSL" ts -verify \
          -in "$obj_f" \
          -data "$paired_f" \
          -CAfile "$FREETSA_CA_DEFAULT" \
          -untrusted "$FREETSA_TSA_DEFAULT" 2>&1)" || vrc=$?
        if ((vrc != 0)) || ! "$T_GREP" -qxF "Verification: OK" <<<"$vout"; then
          die 1 "reason=tsr-verify-failed"
        fi
      fi
      ;;
    *)
      die 1 "reason=unknown-key" ;;
  esac
}

# --- Shared Helper 2: walk_and_verify_dual() (strict-equal | frozen-subset) -----------------------
DUAL_MANIFEST=""
DUAL_COUNT=0
DUAL_EXTRA_COUNT=0
DUAL_PROBE_COUNT=0
DUAL_RECORDS_TSV=""

walk_and_verify_dual() {
  local mode="$1" cla_json_f="$2"
  list_bucket_or_die "legacy" "legacy" "no"
  local -a leg_keys=("${LIST_CANONICAL_KEYS[@]}")
  DUAL_PROBE_COUNT="${#LIST_PROBE_KEYS[@]}"
  local -A leg_lm=()
  local k
  for k in "${leg_keys[@]}"; do
    leg_lm[$k]="${LIST_META_LM[$k]:--}"
  done

  list_bucket_or_die "soleur" "soleur" "no"
  local -a sol_keys=("${LIST_CANONICAL_KEYS[@]}")
  local -A sol_set=() sol_lm=()
  for k in "${sol_keys[@]}"; do
    sol_set[$k]=1
    sol_lm[$k]="${LIST_META_LM[$k]:--}"
  done

  if [[ "$mode" == "strict-equal" ]]; then
    if ((${#leg_keys[@]} != ${#sol_keys[@]})); then
      die 1 "reason=key-set-differ"
    fi
    local i
    for ((i = 0; i < ${#leg_keys[@]}; i++)); do
      if [[ "${leg_keys[$i]}" != "${sol_keys[$i]}" ]]; then
        die 1 "reason=key-set-differ"
      fi
    done
    DUAL_EXTRA_COUNT=0
  else
    # frozen-subset: every legacy canonical key MUST exist on Soleur; extra Soleur keys counted
    for k in "${leg_keys[@]}"; do
      if [[ -z "${sol_set[$k]:-}" ]]; then
        die 1 "reason=key-set-differ"
      fi
    done
    DUAL_EXTRA_COUNT=$((${#sol_keys[@]} - ${#leg_keys[@]}))
  fi

  local ts_cache="$SHM_WORK/ts_dual_cache"
  "$T_MKDIR" -p "$ts_cache"
  DUAL_RECORDS_TSV="$SHM_WORK/dual_records.tsv"
  : > "$DUAL_RECORDS_TSV"

  local idx=0 manifest_lines=""
  local leg_hdr leg_f sol_hdr sol_f code leg_sz sol_sz leg_sha sol_sha sol_md5 leg_etag sol_etag cls ksha
  for k in "${leg_keys[@]}"; do
    idx=$((idx + 1))
    cls="$(classify_key "$k" "legacy")"
    ksha="$(key_sha256 "$k")"
    leg_hdr="$SHM_WORK/vleg_${idx}.hdr"; leg_f="$SHM_WORK/vleg_${idx}.bin"
    sol_hdr="$SHM_WORK/vsol_${idx}.hdr"; sol_f="$SHM_WORK/vsol_${idx}.bin"

    code="$(s3_req "legacy" "legacy" "own" GET "/${k}" "$leg_hdr" "$leg_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-legacy-failed index=$idx"
    leg_sz="$("$T_STAT" -c '%s' "$leg_f")"
    ((leg_sz > 0)) || die 1 "reason=empty-object index=$idx"

    code="$(s3_req "soleur" "soleur" "own" GET "/${k}" "$sol_hdr" "$sol_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-soleur-failed index=$idx"
    sol_sz="$("$T_STAT" -c '%s' "$sol_f")"
    ((sol_sz > 0)) || die 1 "reason=empty-object index=$idx"

    leg_sha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    sol_md5="$("$T_MD5SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    leg_etag="$(parse_etag "$leg_hdr")"
    sol_etag="$(parse_etag "$sol_hdr")"

    if [[ -z "$leg_etag" || -z "$sol_etag" ]]; then
      die 2 "reason=bad-etag index=$idx"
    fi
    if [[ "$leg_etag" =~ $SINGLE_ETAG_RE && "$leg_etag" != "$sol_md5" ]]; then
      die 1 "reason=differ index=$idx"
    fi
    if [[ "$leg_sz" != "$sol_sz" || "$leg_sha" != "$sol_sha" || "$sol_etag" != "$sol_md5" ]]; then
      die 1 "reason=differ index=$idx"
    fi

    validate_legacy_object "$k" "$leg_f" "$cla_json_f" "$ts_cache"
    if [[ "$cls" == "signature" && -n "$cla_json_f" && "$VALIDATE_SIGNER_VERDICT" != "signer" ]]; then
      die 1 "reason=non-signer-detected index=$idx"
    fi

    "$T_SHRED" -u "$leg_f" "$sol_f" 2>/dev/null || "$T_RM" -f "$leg_f" "$sol_f"
    "$T_RM" -f "$leg_hdr" "$sol_hdr"
    manifest_lines+="${k} ${sol_sz} ${sol_sha}"$'\n'
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$idx" "$cls" "$ksha" "$sol_sha" "$sol_sz" "$leg_etag" "$sol_etag" "${leg_lm[$k]}" "${sol_lm[$k]}" \
      >> "$DUAL_RECORDS_TSV"
  done

  "$T_RM" -rf "$ts_cache"
  DUAL_COUNT="${#leg_keys[@]}"
  DUAL_MANIFEST="$(compute_manifest "$manifest_lines")"
}

# --- PUT helper with 3x retry on 5xx/429 ----------------------------------------------------------
put_soleur_with_retry() {
  local key="$1" file_f="$2" ct="$3" allow_worm_idemp="${4:-no}"
  local sha md5_hex md5_b64 attempt=1 backoff_ms=250 code put_hdr put_out sol_etag
  sha="$("$T_SHA256SUM" "$file_f" | /usr/bin/awk '{print $1}')"
  md5_hex="$("$T_MD5SUM" "$file_f" | /usr/bin/awk '{print $1}')"
  md5_b64="$(md5_b64_from_hex "$md5_hex")"
  put_hdr="$SHM_WORK/put_retry.hdr"
  put_out="$SHM_WORK/put_retry.out"

  while ((attempt <= 3)); do
    code="$(s3_req "soleur" "soleur" "own" PUT "/${key}" "$put_hdr" "$put_out" \
      -H "If-None-Match: *" \
      -H "Content-Type: ${ct}" \
      -H "Content-MD5: ${md5_b64}" \
      -H "x-amz-content-sha256: ${sha}" \
      -T "$file_f")"
    if [[ "$code" == "200" || "$code" == "201" ]]; then
      sol_etag="$(parse_etag "$put_hdr")"
      "$T_RM" -f "$put_hdr" "$put_out"
      if [[ -z "$sol_etag" || "$sol_etag" != "$md5_hex" ]]; then
        die 1 "reason=etag-mismatch"
      fi
      return 0
    fi
    if [[ "$allow_worm_idemp" == "yes" ]] && [[ "$code" == "409" || "$code" == "403" ]] \
       && "$T_GREP" -qF "<Code>ObjectLockedByBucketPolicy</Code>" "$put_out" 2>/dev/null; then
      "$T_RM" -f "$put_hdr" "$put_out"
      # Verify remote object SHA-256 equals local file SHA-256!
      local chk_h="$SHM_WORK/worm_chk.hdr" chk_f="$SHM_WORK/worm_chk.bin" gcode gsha
      gcode="$(s3_req "soleur" "soleur" "own" GET "/${key}" "$chk_h" "$chk_f")"
      "$T_RM" -f "$chk_h"
      [[ "$gcode" == "200" ]] || die 2 "code=$gcode reason=provenance-worm-get-failed"
      gsha="$("$T_SHA256SUM" "$chk_f" | /usr/bin/awk '{print $1}')"
      "$T_SHRED" -u "$chk_f" 2>/dev/null || "$T_RM" -f "$chk_f"
      if [[ "$gsha" != "$sha" ]]; then
        die 1 "reason=provenance-worm-mismatch"
      fi
      return 0
    fi
    if [[ "$code" == "429" ]] || ((10#$code >= 500 && 10#$code < 600)); then
      if ((attempt < 3)); then
        local sleep_s
        sleep_s="$(/usr/bin/awk -v ms="$backoff_ms" 'BEGIN { printf "%.3f", ms / 1000 }')"
        "$T_SLEEP" "$sleep_s"
        backoff_ms=$((backoff_ms * 2))
        attempt=$((attempt + 1))
        continue
      fi
      "$T_RM" -f "$put_hdr" "$put_out"
      die 2 "code=$code reason=put-soleur-failed"
    fi
    "$T_RM" -f "$put_hdr" "$put_out"
    die 2 "code=$code reason=put-soleur-failed"
  done
  die 2 "reason=put-soleur-failed"
}

# --- Mode 1: key-prefixes -------------------------------------------------------------------------
do_key_prefixes() {
  only_flags --staged --expect-key-prefix --reject-key-prefix
  if ((A_STAGED == 1)); then
    load_staged_soleur
    load_staged_legacy_read
    local has_restore=0
    if [[ -n "${P6_CLA_LEGACY_RESTORE_ACCESS_KEY_ID:-}" || -n "${P6_CLA_LEGACY_RESTORE_SECRET_ACCESS_KEY:-}" ]]; then
      load_staged_legacy_restore
      has_restore=1
    fi
    scrub_cred_env
    if ((has_restore == 1)); then
      resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC" "$RESTORE_KID" "$RESTORE_SEC"
      assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
      check_prefix_constraints "$SOLEUR_KID"
      say "key-prefixes soleur_prefix=${SOLEUR_KID:0:8} legacy_prefix=${LEGACY_KID:0:8} restore_prefix=${RESTORE_KID:0:8}"
    else
      resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
      assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
      check_prefix_constraints "$SOLEUR_KID"
      say "key-prefixes soleur_prefix=${SOLEUR_KID:0:8} legacy_prefix=${LEGACY_KID:0:8}"
    fi
  else
    load_live_pair
    scrub_cred_env
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
    say "key-prefixes key_prefix=${LIVE_KID:0:8}"
  fi
}

# --- Mode 2: inventory ----------------------------------------------------------------------------
do_inventory() {
  only_flags --side --staged --expect-key-prefix --reject-key-prefix
  [[ -n "$A_SIDE" ]] || usage_error
  local role allow_empty="no"
  if ((A_STAGED == 1)); then
    if [[ "$A_SIDE" == soleur ]]; then
      load_staged_soleur; scrub_cred_env; role="soleur"
      resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
      check_prefix_constraints "$SOLEUR_KID"
      allow_empty="yes"
    else
      load_staged_legacy_read; scrub_cred_env; role="legacy"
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
  list_bucket_or_die "$A_SIDE" "$role" "$allow_empty"

  local idx=0 sig_c=0 al_c=0 tomb_c=0 ts_c=0 k cls khp
  for k in "${LIST_CANONICAL_KEYS[@]}"; do
    idx=$((idx + 1))
    cls="${LIST_META_CLASS[$k]}"
    case "$cls" in
      signature) sig_c=$((sig_c + 1)) ;;
      allowlist) al_c=$((al_c + 1)) ;;
      tombstone) tomb_c=$((tomb_c + 1)) ;;
      timestamp) ts_c=$((ts_c + 1)) ;;
    esac
    khp="$(key_sha256 "$k")"
    say "inventory side=$A_SIDE index=$idx key_class=$cls key_hash_prefix=${khp:0:8} bytes=${LIST_META_SIZE[$k]} etag=${LIST_META_ETAG[$k]}"
  done
  say "inventory side=$A_SIDE count=${#LIST_CANONICAL_KEYS[@]} signature_count=$sig_c allowlist_count=$al_c tombstone_count=$tomb_c timestamp_count=$ts_c provenance_count=${#LIST_PROV_KEYS[@]} probe_count=${#LIST_PROBE_KEYS[@]} pages=$LIST_PAGES"
}

# --- Mode 3: classify-signers (L6-4c stop-gate) ---------------------------------------------------
do_classify_signers() {
  only_flags --staged --cla-json --expect-key-prefix --reject-key-prefix
  local role
  if ((A_STAGED == 1)); then
    load_staged_legacy_read; scrub_cred_env; role="legacy"
    resolve_tools "$LEGACY_KID" "$LEGACY_SEC"
    check_prefix_constraints "$LEGACY_KID"
  else
    load_live_pair; scrub_cred_env; role="live"
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
  fi
  init_shm_dir
  # Validate cla.json BEFORE counting signatures (even 0 signatures requires valid cla.json!)
  local cla_f
  cla_f="$(load_and_validate_cla_json)"

  list_bucket_or_die "legacy" "$role" "no"
  local signer_c=0 nonsigner_c=0 al_c=0 tomb_c=0 ts_c=0 idx=0 k cls hdr_f obj_f code
  for k in "${LIST_CANONICAL_KEYS[@]}"; do
    cls="${LIST_META_CLASS[$k]}"
    case "$cls" in
      signature)
        idx=$((idx + 1))
        hdr_f="$SHM_WORK/cs_${idx}.hdr"; obj_f="$SHM_WORK/cs_${idx}.json"
        code="$(s3_req "legacy" "$role" "own" GET "/${k}" "$hdr_f" "$obj_f")"
        [[ "$code" == "200" ]] || die 2 "code=$code reason=get-legacy-failed index=$idx"
        validate_legacy_object "$k" "$obj_f" "$cla_f" ""
        "$T_SHRED" -u "$obj_f" 2>/dev/null || "$T_RM" -f "$obj_f"
        "$T_RM" -f "$hdr_f"
        if [[ "$VALIDATE_SIGNER_VERDICT" == "signer" ]]; then
          signer_c=$((signer_c + 1))
        else
          nonsigner_c=$((nonsigner_c + 1))
        fi ;;
      allowlist) al_c=$((al_c + 1)) ;;
      tombstone) tomb_c=$((tomb_c + 1)) ;;
      timestamp) ts_c=$((ts_c + 1)) ;;
    esac
  done

  say "classified signer_count=$signer_c non_signer_count=$nonsigner_c allowlist_count=$al_c tombstone_count=$tomb_c timestamp_count=$ts_c probe_count=${#LIST_PROBE_KEYS[@]}"
  if ((nonsigner_c > 0)); then
    exit 1
  fi
}

# --- Mode 4: copy (initial & --delta) -------------------------------------------------------------
do_copy() {
  only_flags --delta --cla-json --expect-key-prefix --reject-key-prefix
  load_staged_soleur
  load_staged_legacy_read
  scrub_cred_env
  resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir

  local cla_f
  cla_f="$(load_and_validate_cla_json)"

  list_bucket_or_die "soleur" "soleur" "yes"
  local -a sol_existing=("${LIST_CANONICAL_KEYS[@]}")
  local -A sol_has=()
  local k
  for k in "${sol_existing[@]}"; do
    sol_has[$k]=1
  done
  if ((A_DELTA == 0)); then
    if ((${#sol_existing[@]} > 0 || ${#LIST_PROV_KEYS[@]} > 0)); then
      die 2 "reason=destination-not-empty count=$((${#sol_existing[@]} + ${#LIST_PROV_KEYS[@]}))"
    fi
  fi

  list_bucket_or_die "legacy" "legacy" "no"
  local -a leg_keys=("${LIST_CANONICAL_KEYS[@]}")
  local probe_cnt="${#LIST_PROBE_KEYS[@]}"

  # Pass 1: Download & validate ALL legacy keys (and verify existing Soleur keys on --delta) BEFORE ANY PUT!
  local stage_dir="$SHM_WORK/stage"
  local ts_cache="$SHM_WORK/ts_copy_cache"
  "$T_MKDIR" -p "$stage_dir" "$ts_cache"
  local -a to_put_keys=()
  local -A stage_ct=() stage_sz=() stage_sha=() stage_leg_etag=()
  local idx=0 nonsigner_c=0 skipped_c=0 manifest_lines=""
  local leg_hdr leg_f code sz sha md5_hex leg_etag ct ksha

  for k in "${leg_keys[@]}"; do
    idx=$((idx + 1))
    ksha="$(key_sha256 "$k")"
    leg_hdr="$SHM_WORK/cleg_${idx}.hdr"
    leg_f="${stage_dir}/${ksha}.bin"
    code="$(s3_req "legacy" "legacy" "own" GET "/${k}" "$leg_hdr" "$leg_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-legacy-failed index=$idx"
    sz="$("$T_STAT" -c '%s' "$leg_f")"
    ((sz > 0)) || die 1 "reason=empty-object index=$idx"
    sha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    md5_hex="$("$T_MD5SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    leg_etag="$(parse_etag "$leg_hdr")"
    ct="$(parse_content_type "$leg_hdr")"
    [[ -n "$ct" ]] || ct="$(default_content_type "$k")"
    "$T_RM" -f "$leg_hdr"

    if [[ -z "$leg_etag" ]]; then
      die 2 "reason=bad-legacy-etag index=$idx"
    fi
    if [[ "$leg_etag" =~ $SINGLE_ETAG_RE && "$leg_etag" != "$md5_hex" ]]; then
      die 1 "reason=legacy-etag-mismatch index=$idx"
    fi

    # Always validate every legacy object (including L6-4c non-signer stop-gate) before ANY PUT!
    local item_cls
    item_cls="$(classify_key "$k" "legacy")"
    validate_legacy_object "$k" "$leg_f" "$cla_f" "$ts_cache"
    if [[ "$item_cls" == "signature" && "$VALIDATE_SIGNER_VERDICT" != "signer" ]]; then
      nonsigner_c=$((nonsigner_c + 1))
    fi

    if ((A_DELTA == 1)) && [[ -n "${sol_has[$k]:-}" ]]; then
      # Verify already-present Soleur object is byte-identical; skip PUT (WORM-safe)
      local s_h="$SHM_WORK/dchk_${idx}.hdr" s_f="$SHM_WORK/dchk_${idx}.bin" s_code s_sha s_sz
      s_code="$(s3_req "soleur" "soleur" "own" GET "/${k}" "$s_h" "$s_f")"
      "$T_RM" -f "$s_h"
      [[ "$s_code" == "200" ]] || die 2 "code=$s_code reason=get-soleur-failed index=$idx"
      s_sz="$("$T_STAT" -c '%s' "$s_f")"
      s_sha="$("$T_SHA256SUM" "$s_f" | /usr/bin/awk '{print $1}')"
      "$T_SHRED" -u "$s_f" 2>/dev/null || "$T_RM" -f "$s_f"
      if [[ "$s_sz" != "$sz" || "$s_sha" != "$sha" ]]; then
        die 1 "reason=delta-existing-differ index=$idx"
      fi
      "$T_SHRED" -u "$leg_f" 2>/dev/null || "$T_RM" -f "$leg_f"
      skipped_c=$((skipped_c + 1))
    else
      to_put_keys+=("$k")
      stage_ct[$k]="$ct"
      stage_sz[$k]="$sz"
      stage_sha[$k]="$sha"
      stage_leg_etag[$k]="$leg_etag"
    fi
    manifest_lines+="${k} ${sz} ${sha}"$'\n'
  done

  if ((nonsigner_c > 0)); then
    die 1 "reason=non-signer-detected non_signer_count=$nonsigner_c"
  fi

  # Pass 2: PUT validated objects to Soleur
  local copied_c=0 cls
  for k in "${to_put_keys[@]}"; do
    copied_c=$((copied_c + 1))
    ksha="$(key_sha256 "$k")"
    cls="$(classify_key "$k" "legacy")"
    leg_f="${stage_dir}/${ksha}.bin"
    put_soleur_with_retry "$k" "$leg_f" "${stage_ct[$k]}" "no"
    "$T_SHRED" -u "$leg_f" 2>/dev/null || "$T_RM" -f "$leg_f"
    say "copied key_class=$cls key_hash_prefix=${ksha:0:8} bytes=${stage_sz[$k]} sha256=${stage_sha[$k]} legacy_etag=${stage_leg_etag[$k]}"
  done
  "$T_RM" -rf "$stage_dir" "$ts_cache"

  # Post-copy relist verification (exact sorted key-set equality)
  list_bucket_or_die "legacy" "legacy" "no"
  local -a post_leg=("${LIST_CANONICAL_KEYS[@]}")
  if ((${#post_leg[@]} != ${#leg_keys[@]})); then
    die 1 "reason=post-copy-listing-changed"
  fi
  local pi
  for ((pi = 0; pi < ${#leg_keys[@]}; pi++)); do
    if [[ "${post_leg[$pi]}" != "${leg_keys[$pi]}" ]]; then
      die 1 "reason=post-copy-listing-changed"
    fi
  done
  local mode_lbl="initial"
  ((A_DELTA == 1)) && mode_lbl="delta"
  local manifest
  manifest="$(compute_manifest "$manifest_lines")"
  say "copied mode=$mode_lbl count=${#leg_keys[@]} copied_count=$copied_c skipped_count=$skipped_c probe_count=$probe_cnt manifest=$manifest"
}

# --- Mode 5: verify (strict-equal | --frozen-subset) ----------------------------------------------
do_verify() {
  only_flags --frozen-subset --receipt-manifest --cla-json --expect-key-prefix --reject-key-prefix
  load_staged_soleur
  load_staged_legacy_read
  scrub_cred_env
  resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir

  local cla_f=""
  if [[ -n "$A_CLA_JSON" ]]; then
    cla_f="$(load_and_validate_cla_json)"
  fi
  local vmode="strict-equal"
  ((A_FROZEN_SUBSET == 1)) && vmode="frozen-subset"
  walk_and_verify_dual "$vmode" "$cla_f"

  if [[ -n "$A_MANIFEST" && "$DUAL_MANIFEST" != "$A_MANIFEST" ]]; then
    die 1 "reason=manifest-differ"
  fi
  local signer_check="skipped"
  [[ -n "$cla_f" ]] && signer_check="on"
  say "verified mode=$vmode count=$DUAL_COUNT extra_count=$DUAL_EXTRA_COUNT probe_count=$DUAL_PROBE_COUNT manifest=$DUAL_MANIFEST signer_check=$signer_check"
}

# --- Mode 6: provenance-seal (L6-2 Step 3, pre-PUT out-dir, retry, --resume-from) -----------------
do_provenance_seal() {
  only_flags --pre-migration-manifest --pre-migration-r2-key --pre-migration-git-sha --out-dir --resume-from --cla-json --expect-key-prefix --reject-key-prefix
  load_staged_soleur
  if [[ -z "$A_RESUME_FROM" ]]; then
    [[ -n "$A_PRE_MANIFEST" && -n "$A_PRE_R2_KEY" && -n "$A_PRE_GIT_SHA" && -n "$A_OUT_DIR" ]] || usage_error
    load_staged_legacy_read
    scrub_cred_env
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
    assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  else
    [[ -z "$A_OUT_DIR" ]] || usage_error
    scrub_cred_env
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
  fi
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir

  local prov_jsonl="$SHM_WORK/provenance.jsonl"
  local prov_tsr="$SHM_WORK/provenance.tsr"
  local sealed_count=0

  if [[ -z "$A_RESUME_FROM" ]]; then
    [[ -d "$A_OUT_DIR" ]] || "$T_MKDIR" -p "$A_OUT_DIR" || die 2 "reason=out-dir-unwritable"
    local cla_f=""
    if [[ -n "$A_CLA_JSON" ]]; then
      cla_f="$(load_and_validate_cla_json)"
    fi
    walk_and_verify_dual "frozen-subset" "$cla_f"
    sealed_count="$DUAL_COUNT"
    local now_utc
    now_utc="$("$T_DATE" -u +%Y-%m-%dT%H:%M:%SZ)"
    : > "$prov_jsonl"
    local r_idx r_cls r_ksha r_sha r_sz r_let r_set r_llm r_slm
    while IFS=$'\t' read -r r_idx r_cls r_ksha r_sha r_sz r_let r_set r_llm r_slm; do
      [[ -n "$r_idx" ]] || continue
      # shellcheck disable=SC2016
      "$T_JQ" -nc \
        --argjson idx "$r_idx" \
        --arg cls "$r_cls" \
        --arg ksha "$r_ksha" \
        --arg sha "$r_sha" \
        --argjson bytes "$r_sz" \
        --arg letag "$r_let" \
        --arg setag "$r_set" \
        --arg llm "$r_llm" \
        --arg slm "$r_slm" \
        --arg lap "$LEGACY_ACCOUNT_PREFIX" \
        --arg sap "$SOLEUR_ACCOUNT_PREFIX" \
        --arg mat "$now_utc" \
        --arg pman "$A_PRE_MANIFEST" \
        --arg pr2k "$A_PRE_R2_KEY" \
        --arg pgsha "$A_PRE_GIT_SHA" \
        '{index:$idx,key_class:$cls,key_sha256:$ksha,sha256:$sha,bytes:$bytes,legacy_etag:$letag,soleur_etag:$setag,legacy_last_modified:$llm,soleur_last_modified:$slm,legacy_account_prefix:$lap,soleur_account_prefix:$sap,migrated_at_utc:$mat,pre_migration_manifest_sha256:$pman,pre_migration_r2_key:$pr2k,pre_migration_git_sha:$pgsha}' \
        >> "$prov_jsonl"
    done < "$DUAL_RECORDS_TSV"

    # Generate TSQ and POST to FreeTSA with 3x retry on 5xx/429
    local prov_tsq="$SHM_WORK/provenance.tsq"
    local tsa_hdr="$SHM_WORK/freetsa.hdr"
    if ! "$T_OPENSSL" ts -query -data "$prov_jsonl" -sha256 -cert -no_nonce -out "$prov_tsq" >/dev/null 2>&1; then
      die 2 "reason=tsq-create-failed"
    fi
    local attempt=1 backoff_ms=250 fcode
    while ((attempt <= 3)); do
      fcode="$(freetsa_post "$prov_tsq" "$tsa_hdr" "$prov_tsr")"
      if [[ "$fcode" == "200" ]]; then
        break
      fi
      if [[ "$fcode" == "429" ]] || ((10#$fcode >= 500 && 10#$fcode < 600)); then
        if ((attempt < 3)); then
          local sleep_s
          sleep_s="$(/usr/bin/awk -v ms="$backoff_ms" 'BEGIN { printf "%.3f", ms / 1000 }')"
          "$T_SLEEP" "$sleep_s"
          backoff_ms=$((backoff_ms * 2))
          attempt=$((attempt + 1))
          continue
        fi
      fi
      die 2 "code=$fcode reason=freetsa-post-failed"
    done

    # Offline verify BEFORE writing --out-dir or issuing ANY R2 PUT!
    local vout vrc=0
    vout="$("$T_OPENSSL" ts -verify \
      -in "$prov_tsr" \
      -data "$prov_jsonl" \
      -CAfile "$FREETSA_CA_SEAL" \
      -untrusted "$FREETSA_TSA_SEAL" 2>&1)" || vrc=$?
    if ((vrc != 0)) || ! "$T_GREP" -qxF "Verification: OK" <<<"$vout"; then
      die 1 "reason=tsr-verify-failed"
    fi

    # Write BOTH provenance files to --out-dir BEFORE any R2 PUT (prevents mid-upload WORM bricking!)
    "$T_CP" "$prov_jsonl" "${A_OUT_DIR}/provenance.jsonl"
    "$T_CP" "$prov_tsr" "${A_OUT_DIR}/provenance.tsr"
  else
    local src_j="${A_RESUME_FROM}/provenance.jsonl"
    local src_t="${A_RESUME_FROM}/provenance.tsr"
    [[ -s "$src_j" && -s "$src_t" ]] || die 2 "reason=resume-files-missing"
    "$T_CP" "$src_j" "$prov_jsonl"
    "$T_CP" "$src_t" "$prov_tsr"
    local vout vrc=0
    vout="$("$T_OPENSSL" ts -verify \
      -in "$prov_tsr" \
      -data "$prov_jsonl" \
      -CAfile "$FREETSA_CA_SEAL" \
      -untrusted "$FREETSA_TSA_SEAL" 2>&1)" || vrc=$?
    if ((vrc != 0)) || ! "$T_GREP" -qxF "Verification: OK" <<<"$vout"; then
      die 1 "reason=tsr-verify-failed"
    fi
    sealed_count="$(/usr/bin/awk 'END { print NR }' "$prov_jsonl")"
  fi

  # Upload both to Soleur R2 (accepting 409/403 WORM iff remote SHA == local SHA)
  put_soleur_with_retry "$PROVENANCE_JSONL_KEY" "$prov_jsonl" "application/x-ndjson" "yes"
  put_soleur_with_retry "$PROVENANCE_TSR_KEY" "$prov_tsr" "application/timestamp-reply" "yes"

  local psha tsha
  psha="$("$T_SHA256SUM" "$prov_jsonl" | /usr/bin/awk '{print $1}')"
  tsha="$("$T_SHA256SUM" "$prov_tsr" | /usr/bin/awk '{print $1}')"
  say "provenance-sealed count=$sealed_count provenance_sha256=$psha tsr_sha256=$tsha tsr_verified=ok"
}

# --- Mode 7: boundary-check (staged & --live) -----------------------------------------------------
do_boundary_check() {
  only_flags --side --staged --live --receipt-manifest --expect-key-prefix --reject-key-prefix
  [[ -n "$A_SIDE" && -n "$A_MANIFEST" ]] || usage_error
  if ((A_STAGED == 1 && A_LIVE == 1)); then
    usage_error
  fi
  local role extra_toks=""
  if ((A_STAGED == 1)); then
    if [[ "$A_SIDE" == soleur ]]; then
      load_staged_soleur; scrub_cred_env; role="soleur"
      resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
      check_prefix_constraints "$SOLEUR_KID"
    else
      load_staged_legacy_read; scrub_cred_env; role="legacy"
      resolve_tools "$LEGACY_KID" "$LEGACY_SEC"
      check_prefix_constraints "$LEGACY_KID"
    fi
  else
    load_live_pair; scrub_cred_env; role="live"
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
    if ((A_LIVE == 1)); then
      local want_ep="$SOLEUR_HOST"
      [[ "$A_SIDE" == legacy ]] && want_ep="$LEGACY_HOST"
      if [[ "$LIVE_ENDPOINT_ENV" != "$want_ep" ]]; then
        die 2 "reason=endpoint-mismatch side=$A_SIDE endpoint_ok=false"
      fi
      if [[ "$LIVE_BUCKET_ENV" != "$CLA_BUCKET" ]]; then
        die 2 "reason=bucket-mismatch side=$A_SIDE bucket_ok=false"
      fi
      extra_toks=" endpoint_ok=true bucket_ok=true"
    fi
  fi
  init_shm_dir

  local lrc=0
  list_bucket_paginated "$A_SIDE" "$role" "yes" || lrc=$?
  if ((lrc == 2)); then
    local code="${LIST_PARSE_ERR#http-}"
    say "unknown side=$A_SIDE${extra_toks} code=$code"
    exit 2
  elif ((lrc != 0)); then
    say "unknown side=$A_SIDE${extra_toks} reason=$LIST_PARSE_ERR"
    exit 2
  fi

  if ((${#LIST_CANONICAL_KEYS[@]} == 0)); then
    say "after-boundary side=$A_SIDE${extra_toks} count=0"
    exit 1
  fi

  local idx=0 manifest_lines="" k h f code sz sha
  for k in "${LIST_CANONICAL_KEYS[@]}"; do
    idx=$((idx + 1))
    h="$SHM_WORK/b_${idx}.hdr"; f="$SHM_WORK/b_${idx}.bin"
    code="$(s3_req "$A_SIDE" "$role" "own" GET "/${k}" "$h" "$f")"
    if [[ "$code" != "200" ]]; then
      "$T_RM" -f "$h" "$f"
      say "unknown side=$A_SIDE${extra_toks} code=$code index=$idx"
      exit 2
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
    say "before-boundary side=$A_SIDE${extra_toks} count=${#LIST_CANONICAL_KEYS[@]} manifest=$manifest"
    exit 0
  else
    say "after-boundary side=$A_SIDE${extra_toks} count=${#LIST_CANONICAL_KEYS[@]} manifest=$manifest"
    exit 1
  fi
}

# --- Mode 8: probe-legacy -------------------------------------------------------------------------
do_probe_legacy() {
  only_flags --expect --poll --expect-key-prefix --reject-key-prefix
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
        say "open key_prefix=${LIVE_KID:0:8}"
        exit 0
      elif [[ "$code" == "401" || "$code" == "403" ]]; then
        say "UNEXPECTED-REFUSED code=$code"
        exit 1
      else
        die 2 "code=$code reason=probe-failed"
      fi
    else
      if [[ "$code" == "401" || "$code" == "403" ]]; then
        dchk="$(date_check "$hdr_f")"
        case "$dchk" in
          ok)
            say "refused key_prefix=${LIVE_KID:0:8} code=$code"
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
          say "STILL-OPEN code=$code"
          exit 1
        else
          die 2 "code=$code reason=probe-failed"
        fi
      fi
      "$T_SLEEP" 5
    fi
  done
}

# --- Mode 9: probe-scope (5-target negative isolation + own-bucket 200 control) -------------------
do_probe_scope() {
  only_flags --staged --expect-key-prefix --reject-key-prefix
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
  code="$(s3_req "soleur" "$role" "own" GET "?list-type=2" "$hdr_f" "$body_f")"
  if [[ "$code" != "200" ]]; then
    die 2 "code=$code reason=control"
  fi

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
      say "UNEXPECTED-OPEN target=$name code=$tcode"
      exit 1
    else
      die 2 "code=$tcode reason=probe-failed target=$name"
    fi
  }

  _neg_one "legacy-own"          "legacy" "own"
  _neg_one "soleur-tfstate"      "soleur" "tfstate"
  _neg_one "soleur-tfstate-priv" "soleur" "tfstate-priv"
  _neg_one "soleur-luks-web1"    "soleur" "luks-web1"
  _neg_one "soleur-luks-web"     "soleur" "luks-web"

  say "scope-ok key_prefix=$pref"
}

# --- Mode 10: probe-worm (auto-selects first canonical key internally, NO --key flag) -------------
do_probe_worm() {
  only_flags --staged --expect-key-prefix --reject-key-prefix
  local role
  if ((A_STAGED == 1)); then
    load_staged_soleur; scrub_cred_env; role="soleur"
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
    check_prefix_constraints "$SOLEUR_KID"
  else
    load_live_pair; scrub_cred_env; role="live"
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
  fi
  init_shm_dir

  list_bucket_or_die "soleur" "$role" "no"
  local target_key="${LIST_CANONICAL_KEYS[0]}"
  local khp
  khp="$(key_sha256 "$target_key")"

  local probe_f="$SHM_WORK/worm_probe.json" hdr_f="$SHM_WORK/worm_probe.hdr" body_f="$SHM_WORK/worm_probe.out"
  printf '{"probe":"worm-check"}' > "$probe_f"
  local sha md5_hex md5_b64 code
  sha="$("$T_SHA256SUM" "$probe_f" | /usr/bin/awk '{print $1}')"
  md5_hex="$("$T_MD5SUM" "$probe_f" | /usr/bin/awk '{print $1}')"
  md5_b64="$(md5_b64_from_hex "$md5_hex")"

  code="$(s3_req "soleur" "$role" "own" PUT "/${target_key}" "$hdr_f" "$body_f" \
    -H "If-None-Match: *" \
    -H "Content-Type: application/json" \
    -H "Content-MD5: ${md5_b64}" \
    -H "x-amz-content-sha256: ${sha}" \
    -T "$probe_f")"

  if [[ "$code" == "409" || "$code" == "403" ]] \
     && "$T_GREP" -qF "<Code>ObjectLockedByBucketPolicy</Code>" "$body_f" 2>/dev/null; then
    say "worm=ok key_hash_prefix=${khp:0:8} code=$code"
    exit 0
  elif [[ "$code" == "412" ]]; then
    die 1 "reason=worm-not-enforced code=412"
  elif [[ "$code" == "200" || "$code" == "201" ]]; then
    die 1 "reason=worm-overwritten code=$code"
  else
    die 2 "reason=worm-probe-failed code=$code"
  fi
}

# --- Mode 11: overwrite-doppler (3-key secret-first, #14209-safe activity check) ------------------
# Returns non-zero when the lookup itself fails (CLI error, empty or unparseable JSON, unexpected
# shape): a failed lookup must never read as "no prior event". Empty id only for a parsed log with no match.
newest_activity_id_and_ts() {
  local cfg="$1" act_json
  act_json="$("$T_DOPPLER" activity --json 2>/dev/null)" || return 1
  [[ -n "$act_json" ]] || return 1
  # shellcheck disable=SC2016
  printf '%s' "$act_json" | "$T_JQ" -s -r --arg cfg "$cfg" '
    if length != 1 then error("activity-stream") else .[0] end
    | if type == "array" then .
      elif type == "object" and ((.logs | type) == "array") then .logs
      else error("activity-shape") end
    | [.[] | select(((.project // .enclave_project // "") == "soleur")
        and ((.text // "") | test("secrets in " + $cfg + " of soleur project ")))]
    | .[0] // {}
    | [(.id // ""), (.created_at // "")] | @tsv
  ' 2>/dev/null || return 1
}

do_overwrite_doppler() {
  only_flags --source --expect-key-prefix --reject-key-prefix
  local kid sec ep
  if [[ "$A_SOURCE" == "soleur" ]]; then
    load_staged_soleur
    kid="$SOLEUR_KID"; sec="$SOLEUR_SEC"; ep="$SOLEUR_HOST"
  else
    # --source legacy reads ONLY P6_CLA_LEGACY_RESTORE_* (never P6_CLA_LEGACY_READ_*)
    load_staged_legacy_restore
    kid="$RESTORE_KID"; sec="$RESTORE_SEC"; ep="$LEGACY_HOST"
  fi
  scrub_cred_env
  check_prefix_constraints "$kid"
  resolve_tools "$kid" "$sec"
  [[ -n "$T_DOPPLER" && -x "$T_DOPPLER" ]] || die 2 "reason=doppler-missing"

  local cfg="prd_cla"
  local cur_sec cur_kid cur_ep pre_line pre_id post_line post_id post_ts
  local w_sec=0 w_kid=0 w_ep=0 changed=0
  cur_sec="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_SECRET -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  cur_kid="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ACCESS_KEY_ID -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  cur_ep="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ENDPOINT -p soleur -c "$cfg" --plain 2>/dev/null || true)"

  pre_line="$(newest_activity_id_and_ts "$cfg")" || die 2 "reason=activity-lookup-failed config=$cfg"
  pre_id="${pre_line%%$'\t'*}"

  # 1. R2_CLA_EVIDENCE_SECRET FIRST
  if [[ "$cur_sec" != "$sec" ]]; then
    if ! printf '%s' "$sec" | "$T_DOPPLER" secrets set R2_CLA_EVIDENCE_SECRET -p soleur -c "$cfg" --silent >/dev/null 2>&1; then
      die 2 "reason=write-secret-failed config=$cfg"
    fi
    w_sec=1
  fi

  # 2. R2_CLA_EVIDENCE_ACCESS_KEY_ID SECOND
  if [[ "$cur_kid" != "$kid" ]]; then
    if ! printf '%s' "$kid" | "$T_DOPPLER" secrets set R2_CLA_EVIDENCE_ACCESS_KEY_ID -p soleur -c "$cfg" --silent >/dev/null 2>&1; then
      if ((w_sec == 1)); then
        die 2 "reason=write-key-id-failed config=$cfg written=R2_CLA_EVIDENCE_SECRET"
      else
        die 2 "reason=write-key-id-failed config=$cfg"
      fi
    fi
    w_kid=1
  fi

  # 3. R2_CLA_EVIDENCE_ENDPOINT THIRD
  if [[ "$cur_ep" != "$ep" ]]; then
    if ! printf '%s' "$ep" | "$T_DOPPLER" secrets set R2_CLA_EVIDENCE_ENDPOINT -p soleur -c "$cfg" --silent >/dev/null 2>&1; then
      if ((w_sec == 1 && w_kid == 1)); then
        die 2 "reason=write-endpoint-failed config=$cfg written=R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ACCESS_KEY_ID"
      elif ((w_sec == 1)); then
        die 2 "reason=write-endpoint-failed config=$cfg written=R2_CLA_EVIDENCE_SECRET"
      elif ((w_kid == 1)); then
        die 2 "reason=write-endpoint-failed config=$cfg written=R2_CLA_EVIDENCE_ACCESS_KEY_ID"
      else
        die 2 "reason=write-endpoint-failed config=$cfg"
      fi
    fi
    w_ep=1
  fi

  # 3-key readback verification
  local rb_sec rb_kid rb_ep
  rb_sec="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_SECRET -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  rb_kid="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ACCESS_KEY_ID -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  rb_ep="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ENDPOINT -p soleur -c "$cfg" --plain 2>/dev/null || true)"
  if [[ "$rb_sec" != "$sec" || "$rb_kid" != "$kid" || "$rb_ep" != "$ep" ]]; then
    die 2 "reason=readback-mismatch config=$cfg"
  fi

  # Single source for "was anything written" (TDF5-1): derived from the per-key flags, never a separate latch.
  changed=$((w_sec + w_kid + w_ep))

  # The 3-key readback has already succeeded here. When a key was written, say so, so the operator knows the
  # keys are live and must not re-run. When nothing changed, no write happened: report the pre-write reason
  # (a re-run is harmless), never "after-write keys_written=0".
  if ! post_line="$(newest_activity_id_and_ts "$cfg")"; then
    if ((changed == 0)); then
      die 2 "reason=activity-lookup-failed config=$cfg"
    fi
    die 2 "reason=activity-lookup-failed-after-write config=$cfg keys_written=$((w_sec + w_kid + w_ep)) readback=ok"
  fi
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

# --- Mode 12: delete-destination (two-pass + HEAD ETag TOCTOU on all keys, WORM refusal) ----------
do_delete_destination() {
  only_flags --live-soleur --expect-key-prefix --reject-key-prefix
  local sol_role sol_kid
  load_staged_legacy_read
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

  list_bucket_or_die "soleur" "$sol_role" "yes"
  local -a sol_all=("${LIST_CANONICAL_KEYS[@]}" "${LIST_PROV_KEYS[@]}")
  if ((${#sol_all[@]} == 0)); then
    say "listing-empty side=soleur"
    exit 0
  fi

  # Pass 1: verify EVERY canonical key matches legacy SHA-256 (exempting ONLY provenance.{jsonl,tsr});
  # record ETag for ALL keys (including provenance) for Pass 2 HEAD TOCTOU check. ZERO DELETEs in Pass 1!
  local -a verified_etags=()
  local idx=0 k leg_h leg_f sol_h sol_f code leg_sha sol_sha sol_etag
  for k in "${sol_all[@]}"; do
    idx=$((idx + 1))
    sol_h="$SHM_WORK/dsol_${idx}.hdr"; sol_f="$SHM_WORK/dsol_${idx}.bin"
    code="$(s3_req "soleur" "$sol_role" "own" GET "/${k}" "$sol_h" "$sol_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=soleur-get-failed index=$idx"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    sol_etag="$(parse_etag "$sol_h")"
    "$T_SHRED" -u "$sol_f" 2>/dev/null || "$T_RM" -f "$sol_f"
    "$T_RM" -f "$sol_h"
    [[ -n "$sol_etag" ]] || die 2 "reason=bad-etag index=$idx"

    if [[ "$k" != "$PROVENANCE_JSONL_KEY" && "$k" != "$PROVENANCE_TSR_KEY" ]]; then
      leg_h="$SHM_WORK/dleg_${idx}.hdr"; leg_f="$SHM_WORK/dleg_${idx}.bin"
      code="$(s3_req "legacy" "legacy" "own" GET "/${k}" "$leg_h" "$leg_f")"
      if [[ "$code" != "200" ]]; then
        "$T_RM" -f "$leg_h" "$leg_f"
        die 2 "code=$code reason=legacy-missing index=$idx"
      fi
      leg_sha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
      "$T_SHRED" -u "$leg_f" 2>/dev/null || "$T_RM" -f "$leg_f"
      "$T_RM" -f "$leg_h"
      if [[ "$leg_sha" != "$sol_sha" ]]; then
        die 2 "reason=destination-differs-from-legacy index=$idx"
      fi
    fi
    verified_etags+=("$sol_etag")
  done

  # Pass 2: pre-DELETE HEAD ETag TOCTOU check + DELETE (ALL keys including provenance pair)
  local i head_h head_b head_etag del_h del_b
  for ((i = 0; i < ${#sol_all[@]}; i++)); do
    idx=$((i + 1))
    k="${sol_all[$i]}"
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
    if [[ "$code" == "409" || "$code" == "403" ]] \
       && "$T_GREP" -qF "<Code>ObjectLockedByBucketPolicy</Code>" "$del_b" 2>/dev/null; then
      "$T_RM" -f "$del_h" "$del_b"
      die 1 "reason=worm-locked code=$code index=$idx"
    fi
    "$T_RM" -f "$del_h" "$del_b"
    [[ "$code" == "204" || "$code" == "200" ]] || die 2 "code=$code reason=delete-failed index=$idx"
  done

  list_bucket_or_die "soleur" "$sol_role" "yes"
  if ((${#LIST_CANONICAL_KEYS[@]} > 0 || ${#LIST_PROV_KEYS[@]} > 0)); then
    die 2 "reason=delete-incomplete count=$((${#LIST_CANONICAL_KEYS[@]} + ${#LIST_PROV_KEYS[@]}))"
  fi
  say "deleted count=${#sol_all[@]}"
  say "listing-empty side=soleur"
}

# --- Dispatch -------------------------------------------------------------------------------------
case "$MODE" in
  key-prefixes)       do_key_prefixes ;;
  inventory)          do_inventory ;;
  classify-signers)   do_classify_signers ;;
  copy)               do_copy ;;
  verify)             do_verify ;;
  provenance-seal)    do_provenance_seal ;;
  boundary-check)     do_boundary_check ;;
  probe-legacy)       do_probe_legacy ;;
  probe-scope)        do_probe_scope ;;
  probe-worm)         do_probe_worm ;;
  overwrite-doppler)  do_overwrite_doppler ;;
  delete-destination) do_delete_destination ;;
  *)                  usage_error ;;
esac
