#!/usr/bin/env bash
# scripts/r2-cla-evidence-move.sh — Dedicated P6 (#13199) soleur-cla-evidence R2 move,
# paginated ListObjectsV2, L6-4c signer stop-gate over the per-organisation ledgers (#14361),
# L6-2 Step 3 FreeTSA provenance sealing,
# 6-target scope probe, WORM probe, live boundary-check, 3-key secret-first Doppler overwrite,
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
readonly TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"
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
# #14361: each record is classified against the ledger of its pr_of_record.repo owner. Both ledgers are fetched
# from these fixed URLs (never origin) into this checkout's per-worktree refs, and pinned by commit SHA.
readonly LEDGER_URL_JIKIG_AI="https://github.com/jikig-ai/soleur"
readonly LEDGER_URL_SOLEUR_AI="https://github.com/soleur-ai/.github"
readonly LEDGER_REF_PREFIX="refs/worktree/soleur-ledger"
readonly LEDGER_PIN_RE='^jikig-ai@([0-9a-f]{40}),soleur-ai@([0-9a-f]{40})$'
readonly EXCLUSION_MANIFEST_HEADER="soleur-cla-exclusion-manifest v1"

readonly SIG_KEY_RE='^signatures/([0-9a-f]{64})\.json$'
readonly ALLOWLIST_KEY_RE='^allowlist/([A-Za-z0-9][A-Za-z0-9._-]*)/([0-9]{4}-q[1-4])\.json$'
readonly TOMBSTONE_KEY_RE='^tombstones/([0-9a-f]{64})\.deleted\.json$'
readonly TS_MANIFEST_KEY_RE='^timestamps/([0-9]{4}-[0-9]{2})/manifest(-[0-9]+-[0-9]+)?\.(jsonl|tsr)$'
readonly TS_ANCHOR_KEY_RE='^timestamps/([0-9]{4}-(0[1-9]|1[0-2]))/chain-anchor(-[0-9]+-[0-9]+)?\.json$'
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
      key-prefixes|inventory|classified|hard-abort|copied|verified|provenance-sealed|before-boundary|after-boundary|unknown|open|refused|STILL-OPEN|UNEXPECTED-REFUSED|UNEXPECTED-OPEN|scope-ok|worm=ok|overwritten|deleted|listing-empty|error) ;;
      side=legacy|side=soleur) ;;
      config=prd_cla|config=soleur-cla-evidence-prd) ;;
      live_config=soleur-cla-evidence-prd|live_config=soleur-cla-evidence-prd,prd_cla) ;;
      source=soleur|source=legacy) ;;
      mode=strict-equal|mode=frozen-subset|mode=delta|mode=initial|mode=live|mode=staged|mode=resume) ;;
      key_class=signature|key_class=allowlist|key_class=tombstone|key_class=timestamp|key_class=provenance|key_class=probe) ;;
      target=legacy-own|target=soleur-tfstate|target=soleur-tfstate-priv|target=soleur-tfstate-pr-readable|target=soleur-luks-web1|target=soleur-luks-web) ;;
      activity=unchanged|tsr_verified=ok|tsr_verified=fail) ;;
      keys_written=1|keys_written=2|keys_written=3|readback=ok) ;;
      signer_check=on|signer_check=skipped) ;;
      endpoint_ok=true|endpoint_ok=false|bucket_ok=true|bucket_ok=false) ;;
      written=R2_CLA_EVIDENCE_SECRET|written=R2_CLA_EVIDENCE_ACCESS_KEY_ID|written=R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ACCESS_KEY_ID) ;;
      index=*|count=*|canonical_count=*|copied_count=*|skipped_count=*|signer_count=*|excluded_count=*|hard_abort_count=*|signature_count=*|allowlist_count=*|tombstone_count=*|timestamp_count=*|provenance_count=*|probe_count=*|extra_count=*|pages=*|bytes=*|code=*)
        if ! [[ "$tok" =~ ^(index|count|canonical_count|copied_count|skipped_count|signer_count|excluded_count|hard_abort_count|signature_count|allowlist_count|tombstone_count|timestamp_count|provenance_count|probe_count|extra_count|pages|bytes)=[0-9]{1,12}$|^code=[0-9]{3}$ ]]; then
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
      sha256=*|manifest=*|exclusion_manifest=*|provenance_sha256=*|tsr_sha256=*)
        if ! [[ "$tok" =~ ^(sha256|manifest|exclusion_manifest|provenance_sha256|tsr_sha256)=[0-9a-f]{64}$ ]]; then
          printf 'SOLEUR_OUTPUT_REFUSED\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi ;;
      ledger_pin=*)
        if ! [[ "${tok#ledger_pin=}" =~ $LEDGER_PIN_RE ]]; then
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

# GHA-1: a die inside $(...) (e.g. s3_req's dot-segment refusal) would end only that subshell, and a caller whose
# errexit is suppressed would carry on with an empty value. So a subshell die records its rc and signals the main
# shell, whose USR1 trap (on_subshell_die) exits with that rc: the run stops whatever the caller's context.
die() {
  local rc="$1"; shift
  say "error $*" >&2
  if [[ "$BASHPID" != "$$" ]]; then
    if [[ -n "${SHM_WORK:-}" && -d "$SHM_WORK" ]]; then
      printf '%s' "$rc" > "$SHM_WORK/subshell-die.rc" 2>/dev/null || true
    fi
    kill -USR1 "$$" 2>/dev/null || true
  fi
  exit "$rc"
}

usage_error() {
  printf 'error reason=usage\n' >&2
  exit 2
}

# --- Global redirect-env guard BEFORE any subcommand runs -----------------------------------------
check_redirect_env

# The two ledger URL overrides are test-only (#14361): refused before argument parsing and any credential load
# unless the fixture seam is requested; resolve_tools then proves every loaded credential is a fixture.
if [[ -n "${R2_CLA_MOVE_LEDGER_JIKIG_AI:-}${R2_CLA_MOVE_LEDGER_SOLEUR_AI:-}" && -z "${R2_CLA_MOVE_TOOLDIR:-}" ]]; then
  printf 'error reason=ledger-seam-refused\n' >&2
  exit 78
  # shellcheck disable=SC2317
  : "${!:?refusal bypassed}"
fi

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
on_subshell_die() {
  local rc=2 got=""
  if [[ -n "$SHM_WORK" && -f "$SHM_WORK/subshell-die.rc" ]]; then
    got="$(< "$SHM_WORK/subshell-die.rc")"
  fi
  [[ "$got" =~ ^[0-9]{1,3}$ ]] && ((got > 0)) && rc="$got"
  cleanup_shm
  trap - EXIT
  exit "$rc"
}
trap on_subshell_die USR1
trap 'cleanup_shm; trap - INT; kill -INT $$' INT
trap 'cleanup_shm; trap - TERM; kill -TERM $$' TERM

SHM_BASE="/dev/shm"
FIXTURE_SEAM_ACTIVE=0
LEDGER_SRC_JIKIG_AI="$LEDGER_URL_JIKIG_AI"
LEDGER_SRC_SOLEUR_AI="$LEDGER_URL_SOLEUR_AI"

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
A_LEDGER_PIN=""
A_PRIOR_LEDGER_PIN=""
A_EXCLUSION_MANIFEST=""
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
    --side|--expect|--poll|--expect-key-prefix|--reject-key-prefix|--receipt-manifest|--source|--ledger-pin|--prior-ledger-pin|--exclusion-manifest|--pre-migration-manifest|--pre-migration-r2-key|--pre-migration-git-sha|--out-dir|--resume-from)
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
        --ledger-pin) [[ "$val" =~ $LEDGER_PIN_RE ]] || usage_error; A_LEDGER_PIN="$val" ;;
        --prior-ledger-pin) [[ "$val" =~ $LEDGER_PIN_RE ]] || usage_error; A_PRIOR_LEDGER_PIN="$val" ;;
        --exclusion-manifest) [[ "$val" =~ $SHA256_RE ]] || usage_error; A_EXCLUSION_MANIFEST="$val" ;;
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

  if [[ -n "${R2_CLA_MOVE_TOOLDIR:-}" || -n "${R2_CLA_MOVE_SHM_DIR:-}" || -n "${R2_CLA_MOVE_FREETSA_CA:-}" || -n "${R2_CLA_MOVE_FREETSA_TSA:-}" || -n "${R2_CLA_MOVE_LEDGER_JIKIG_AI:-}" || -n "${R2_CLA_MOVE_LEDGER_SOLEUR_AI:-}" ]]; then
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
    local lvar
    for lvar in R2_CLA_MOVE_LEDGER_JIKIG_AI R2_CLA_MOVE_LEDGER_SOLEUR_AI; do
      if [[ -n "${!lvar:-}" ]]; then
        if [[ "${!lvar}" != /* || ! -d "${!lvar}" ]]; then
          printf 'error reason=test-seam-refused\n' >&2
          exit 78
          # shellcheck disable=SC2317
          : "${!:?refusal bypassed}"
        fi
      fi
    done
    [[ -n "${R2_CLA_MOVE_LEDGER_JIKIG_AI:-}" ]] && LEDGER_SRC_JIKIG_AI="${R2_CLA_MOVE_LEDGER_JIKIG_AI}"
    [[ -n "${R2_CLA_MOVE_LEDGER_SOLEUR_AI:-}" ]] && LEDGER_SRC_SOLEUR_AI="${R2_CLA_MOVE_LEDGER_SOLEUR_AI}"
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
# #14361 R4: the live config is identified by what `doppler run` injects, never by a typed label
LIVE_DOPPLER_PROJECT="${DOPPLER_PROJECT:-}"
LIVE_DOPPLER_CONFIG="${DOPPLER_CONFIG:-}"

live_config_label() {
  case "${LIVE_DOPPLER_PROJECT}/${LIVE_DOPPLER_CONFIG}" in
    soleur/prd_cla) printf 'prd_cla' ;;
    soleur-cla-evidence/prd) printf 'soleur-cla-evidence-prd' ;;
    *) return 1 ;;
  esac
}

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

# CQA-3/PRS-2: a hash is assigned first (so set -e sees its substitution fail) and shape-checked here before it
# enters a manifest or a provenance row; a failed hash never travels on as an empty field.
need_sha256() {
  [[ "$1" =~ $SHA256_RE ]] || die 1 "reason=${2:-hash-invalid}"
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
    tfstate)             bucket="$TFSTATE_BUCKET" ;;
    tfstate-priv)        bucket="$TFSTATE_PRIV_BUCKET" ;;
    tfstate-pr-readable) bucket="$TFSTATE_PR_READABLE_BUCKET" ;;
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
  elif [[ "$k" =~ $TS_MANIFEST_KEY_RE || "$k" =~ $TS_ANCHOR_KEY_RE ]]; then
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
# --- #14361 R1/R2: per-organisation CLA ledgers, fetched from fixed URLs and pinned by commit SHA -------
# Each ledger is fetched (full history) into this checkout's refs/worktree/soleur-ledger/<owner>; a failed fetch
# dies instead of falling back to whatever ref is already there. A given --ledger-pin is re-proved to be on the
# fetched branch, and the ledger is read at the pin with `git cat-file`, never from a working tree.
LEDGER_PIN=""
LEDGER_J_F=""
LEDGER_S_F=""
PRIOR_LEDGER_J_F=""
PRIOR_LEDGER_S_F=""

# Every ledger git call strips GIT_* by PREFIX: a hook-exported GIT_DIR/GIT_INDEX_FILE beats -C. Global and system
# config are then switched off, replace refs are ignored, hooks are disabled, TLS verify is forced, any config proxy
# is cleared and only https may be fetched (plus file, for the fixture seam's local bare repos only).
ledger_git() {
  local -a unset_args=()
  local v
  for v in $(compgen -e); do
    if [[ "$v" == GIT_* ]]; then
      unset_args+=(-u "$v")
    fi
  done
  local -a proto_args=(-c protocol.allow=never -c protocol.https.allow=always)
  if ((FIXTURE_SEAM_ACTIVE == 1)); then
    proto_args+=(-c protocol.file.allow=always)
  fi
  local scratch_home="${SHM_WORK:-/nonexistent}"
  "$T_ENV" "${unset_args[@]}" GIT_TERMINAL_PROMPT=0 \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/dev/null \
    HOME="$scratch_home" XDG_CONFIG_HOME="$scratch_home" \
    "$T_GIT" --no-replace-objects -C "$REPO_ROOT" \
    -c core.hooksPath=/dev/null -c core.fsmonitor=false -c credential.helper= \
    -c http.sslVerify=true -c http.proxy= "${proto_args[@]}" "$@"
}

# SS-1: the repo-local config is still read (it cannot be switched off), so refuse one that could redirect the
# ledger: an insteadOf/pushInsteadOf that rewrites either ledger source, any http.* key (CA, proxy, headers), or
# any refs/replace ref (merge-base and cat-file would otherwise answer for a substituted commit).
ledger_git_config_check() {
  local src expanded
  for src in "$LEDGER_SRC_JIKIG_AI" "$LEDGER_SRC_SOLEUR_AI"; do
    expanded="$(ledger_git ls-remote --get-url "$src" 2>/dev/null)" || die 2 "reason=ledger-git-config-unsafe"
    [[ "$expanded" == "$src" ]] || die 2 "reason=ledger-git-config-unsafe"
  done
  local risky replaced
  # --show-scope so ledger_git's own `-c http.*` overrides (scope "command") are not mistaken for repo config.
  # A url rewrite that touches neither ledger source (e.g. git@github.com: -> https://github.com/) is harmless and
  # was cleared above; every repo-scope http.* key (CA, proxy, extra headers) is refused outright.
  risky="$({ ledger_git config --show-scope --get-regexp '^http\.' 2>/dev/null || true; } \
    | "$T_GREP" -vE '^command[[:space:]]' || true)"
  [[ -z "$risky" ]] || die 2 "reason=ledger-git-config-unsafe"
  # SV-1: `git fetch <url>` also reads a [remote "<url>"] section, whose proxy overrides -c http.proxy=. Refuse any
  # repo-scope key of a remote named as a ledger source, and any remote's proxy or vcs key.
  local remotes rsrc
  remotes="$({ ledger_git config --show-scope --get-regexp '^remote\.' 2>/dev/null || true; } \
    | "$T_GREP" -vE '^command[[:space:]]' || true)"
  if [[ -n "$remotes" ]]; then
    if "$T_GREP" -qiE '^[a-z]+[[:space:]]+remote\..*\.(proxy|proxyauthmethod|vcs)([[:space:]]|$)' <<<"$remotes"; then
      die 2 "reason=ledger-git-config-unsafe"
    fi
    for rsrc in "$LEDGER_SRC_JIKIG_AI" "$LEDGER_SRC_SOLEUR_AI"; do
      if "$T_GREP" -qF $'\t'"remote.${rsrc}." <<<"$remotes"; then
        die 2 "reason=ledger-git-config-unsafe"
      fi
    done
  fi
  replaced="$(ledger_git for-each-ref --format='%(refname)' refs/replace 2>/dev/null)" || die 2 "reason=ledger-git-config-unsafe"
  [[ -z "$replaced" ]] || die 2 "reason=ledger-git-config-unsafe"
  # SV-2: a legacy grafts file rewrites parents (an off-branch pin could pass --is-ancestor). GIT_GRAFT_FILE is pinned
  # to /dev/null on every ledger call, and a grafts file in the worktree or common git dir is refused outright.
  local gdirs gd
  gdirs="$(ledger_git rev-parse --path-format=absolute --git-dir --git-common-dir 2>/dev/null)" || die 2 "reason=ledger-git-config-unsafe"
  [[ -n "$gdirs" ]] || die 2 "reason=ledger-git-config-unsafe"
  while IFS= read -r gd; do
    [[ -n "$gd" ]] || continue
    if [[ -e "${gd}/info/grafts" ]]; then
      die 2 "reason=ledger-git-config-unsafe"
    fi
  done <<<"$gdirs"
}

# PERF-3: the ledger branches share no history with this checkout, so skip have-negotiation entirely.
ledger_fetch_one() {
  local owner="$1" src="$2"
  if ! ledger_git -c fetch.negotiationAlgorithm=noop fetch --quiet --no-tags --no-write-fetch-head "$src" \
    "+refs/heads/cla-signatures:${LEDGER_REF_PREFIX}/${owner}" >/dev/null 2>&1; then
    die 2 "reason=ledger-fetch-failed"
  fi
}

ledger_pin_on_branch() {
  local pin="$1" owner="$2"
  if ! ledger_git merge-base --is-ancestor "$pin" "${LEDGER_REF_PREFIX}/${owner}" >/dev/null 2>&1; then
    die 1 "reason=ledger-pin-not-on-branch"
  fi
}

# Live cla.json has a signedContributors array and NO schema_version field; slurp asserts a single JSON value.
# Writes "$SHM_WORK/<name>.json" (the path is built here so it is provably under the tmpfs scratch root).
ledger_blob_at() {
  local pin="$1" name="$2"
  local out_f="$SHM_WORK/${name}.json"
  if ! ledger_git cat-file blob "${pin}:signatures/cla.json" > "$out_f" 2>/dev/null; then
    die 1 "reason=cla-ledger-invalid"
  fi
  if ! "$T_JQ" -e -s '
    length == 1
    and (.[0] | type == "object"
      and (.signedContributors | type == "array" and length > 0)
      and all(.signedContributors[]; type == "object" and (.id | type == "number" and . >= 0 and floor == .)
        and (.comment_id == null or (.comment_id | type == "number" and . >= 0 and floor == .))))
  ' "$out_f" >/dev/null 2>&1; then
    die 1 "reason=cla-ledger-invalid"
  fi
}

# Fetches both ledgers, resolves the pin (--ledger-pin, else both tips) into LEDGER_PIN and loads the two ledger
# files. With --prior-ledger-pin (copy --delta only) also proves prior <= pin per ledger and loads the prior files.
load_ledgers() {
  ledger_git_config_check
  ledger_fetch_one jikig-ai "$LEDGER_SRC_JIKIG_AI"
  ledger_fetch_one soleur-ai "$LEDGER_SRC_SOLEUR_AI"
  local pin_j pin_s
  if [[ -n "$A_LEDGER_PIN" ]]; then
    [[ "$A_LEDGER_PIN" =~ $LEDGER_PIN_RE ]] || usage_error
    pin_j="${BASH_REMATCH[1]}"
    pin_s="${BASH_REMATCH[2]}"
    ledger_pin_on_branch "$pin_j" jikig-ai
    ledger_pin_on_branch "$pin_s" soleur-ai
  else
    pin_j="$(ledger_git rev-parse --verify -q "${LEDGER_REF_PREFIX}/jikig-ai^{commit}" 2>/dev/null)" || die 2 "reason=ledger-fetch-failed"
    pin_s="$(ledger_git rev-parse --verify -q "${LEDGER_REF_PREFIX}/soleur-ai^{commit}" 2>/dev/null)" || die 2 "reason=ledger-fetch-failed"
  fi
  LEDGER_PIN="jikig-ai@${pin_j},soleur-ai@${pin_s}"
  [[ "$LEDGER_PIN" =~ $LEDGER_PIN_RE ]] || die 2 "reason=ledger-fetch-failed"
  ledger_blob_at "$pin_j" ledger_jikig-ai
  ledger_blob_at "$pin_s" ledger_soleur-ai
  LEDGER_J_F="$SHM_WORK/ledger_jikig-ai.json"
  LEDGER_S_F="$SHM_WORK/ledger_soleur-ai.json"

  if [[ -n "$A_PRIOR_LEDGER_PIN" ]]; then
    [[ "$A_PRIOR_LEDGER_PIN" =~ $LEDGER_PIN_RE ]] || usage_error
    local prior_j="${BASH_REMATCH[1]}" prior_s="${BASH_REMATCH[2]}"
    ledger_pin_on_branch "$prior_j" jikig-ai
    ledger_pin_on_branch "$prior_s" soleur-ai
    if ! ledger_git merge-base --is-ancestor "$prior_j" "$pin_j" >/dev/null 2>&1 \
      || ! ledger_git merge-base --is-ancestor "$prior_s" "$pin_s" >/dev/null 2>&1; then
      die 1 "reason=ledger-pin-regressed"
    fi
    ledger_blob_at "$prior_j" prior_ledger_jikig-ai
    ledger_blob_at "$prior_s" prior_ledger_soleur-ai
    PRIOR_LEDGER_J_F="$SHM_WORK/prior_ledger_jikig-ai.json"
    PRIOR_LEDGER_S_F="$SHM_WORK/prior_ledger_soleur-ai.json"
  fi
}

# --- #14361 R5/R6: the signer classifier (CLO table C1-C4), closed verdict set, fails closed ---------------
# The ledger is the one belonging to the owner of pr_of_record.repo (case-insensitive owner/name). Verdicts:
#   signer | excluded (C4) | c2 (exact match, body lacks the phrase: resolved after the walk) | hard-abort:<reason>
# R13 (CLO, C5): an enrolled actor whose comment is not in the ledger and whose body is null (live-degraded) cannot
# be placed in C3 or C4 without reading the live comment, so it is hard-abort:phrase-unknown, not excluded.
CLASS_VERDICT=""
CLASS_PAIR=""
CLASS_PHRASE=""

classify_signature() {
  local obj_f="$1" lj_f="$2" ls_f="$3" out rc=0
  # shellcheck disable=SC2016
  out="$("$T_JQ" -r --slurpfile lj "$lj_f" --slurpfile ls "$ls_f" --arg phrase "$CLA_SIGN_PHRASE_LC" '
    .actor.id as $aid
    | .comment_id as $cid
    | ((.comment_body != null) and ((.comment_body | ascii_downcase) | contains($phrase))) as $ph
    | (.pr_of_record.repo | ascii_downcase) as $repo
    | (if ($repo | test("^[^/\\s]+/[^/\\s]+$")) then ($repo | split("/") | .[0]) else null end) as $owner
    | (if $owner == "jikig-ai" then $lj[0] elif $owner == "soleur-ai" then $ls[0] else null end) as $ledger
    | (if .actor.type == "Bot" then "hard-abort:bot-actor"
       elif $ledger == null then "hard-abort:unknown-ledger-owner"
       else
         $ledger.signedContributors as $sc
         | if ($sc | any((.comment_id != null and .comment_id != 0 and .comment_id == $cid) and .id != $aid)) then "hard-abort:comment-id-other-owner"
           elif ($sc | any(.id == $aid and .comment_id == $cid)) then (if (.comment_body == null or $ph) then "signer" else "c2" end)
           elif ($sc | any(.id == $aid)) then (if $ph then "signer" elif .comment_body == null then "hard-abort:phrase-unknown" else "excluded" end)
           else "hard-abort:actor-not-enrolled" end
       end) as $verdict
    | "\($verdict)\t\($aid):\($cid)\t\(if $ph then "yes" else "no" end)"
  ' "$obj_f" 2>/dev/null)" || rc=$?
  ((rc == 0)) || die 1 "reason=classifier-error"
  local v="" pair="" ph=""
  IFS=$'\t' read -r v pair ph <<<"$out" || die 1 "reason=classifier-error"
  [[ "$pair" =~ ^[0-9]+:[0-9]+$ ]] || die 1 "reason=classifier-error"
  case "$ph" in
    yes|no) ;;
    *) die 1 "reason=classifier-error" ;;
  esac
  case "$v" in
    signer|excluded|c2|hard-abort:bot-actor|hard-abort:unknown-ledger-owner|hard-abort:comment-id-other-owner|hard-abort:actor-not-enrolled|hard-abort:phrase-unknown) ;;
    *) die 1 "reason=classifier-error" ;;
  esac
  CLASS_VERDICT="$v"
  CLASS_PAIR="$pair"
  CLASS_PHRASE="$ph"
}

# Accumulates one inventory walk's signature verdicts (at the pin, and at the prior pin on copy --delta).
declare -A CLS_VERDICT=() CLS_PRIOR=() CLS_PAIR=() CLS_INDEX=() CLS_OBJSHA=() CLS_PHRASE_PAIRS=() CLS_EXCLUDED=()
CLS_ORDER=()
CLS_SIGNER_C=0
CLS_EXCLUDED_C=0
CLS_HARD_C=0
CLS_EXCLUSION_MANIFEST=""

classify_record() {
  local k="$1" obj_f="$2" idx="$3" osha="$4"
  need_sha256 "$osha" classifier-error
  classify_signature "$obj_f" "$LEDGER_J_F" "$LEDGER_S_F"
  CLS_VERDICT[$k]="$CLASS_VERDICT"
  CLS_PAIR[$k]="$CLASS_PAIR"
  CLS_INDEX[$k]="$idx"
  CLS_OBJSHA[$k]="$osha"
  CLS_ORDER+=("$k")
  if [[ "$CLASS_PHRASE" == yes ]]; then
    CLS_PHRASE_PAIRS[$CLASS_PAIR]=1
  fi
  if [[ -n "$PRIOR_LEDGER_J_F" ]]; then
    classify_signature "$obj_f" "$PRIOR_LEDGER_J_F" "$PRIOR_LEDGER_S_F"
    CLS_PRIOR[$k]="$CLASS_VERDICT"
  fi
}

# C2: an exact match whose body lacks the phrase is a signer only if another record of the inventory with the same
# actor.id:comment_id carries it. Then counts, the excluded set, and the v1 exclusion manifest.
classify_resolve() {
  local k ksha lines=""
  for k in "${CLS_ORDER[@]}"; do
    if [[ "${CLS_VERDICT[$k]}" == c2 ]]; then
      if [[ -n "${CLS_PHRASE_PAIRS[${CLS_PAIR[$k]}]:-}" ]]; then
        CLS_VERDICT[$k]="signer"
      else
        CLS_VERDICT[$k]="hard-abort:signer-hard-abort"
      fi
    fi
    if [[ "${CLS_PRIOR[$k]:-}" == c2 ]]; then
      if [[ -n "${CLS_PHRASE_PAIRS[${CLS_PAIR[$k]}]:-}" ]]; then
        CLS_PRIOR[$k]="signer"
      else
        CLS_PRIOR[$k]="hard-abort:signer-hard-abort"
      fi
    fi
    case "${CLS_VERDICT[$k]}" in
      signer) CLS_SIGNER_C=$((CLS_SIGNER_C + 1)) ;;
      excluded)
        CLS_EXCLUDED_C=$((CLS_EXCLUDED_C + 1))
        CLS_EXCLUDED[$k]=1
        ksha="$(key_sha256 "$k")"
        need_sha256 "$ksha" classifier-error
        need_sha256 "${CLS_OBJSHA[$k]}" classifier-error
        lines+="${ksha} ${CLS_OBJSHA[$k]}"$'\n' ;;
      hard-abort:*) CLS_HARD_C=$((CLS_HARD_C + 1)) ;;
      *) die 1 "reason=classifier-error" ;;
    esac
  done
  CLS_EXCLUSION_MANIFEST="$({
    printf '%s\n' "$EXCLUSION_MANIFEST_HEADER"
    printf '%s' "$lines" | LC_ALL=C "$T_SORT"
  } | "$T_SHA256SUM" | /usr/bin/awk '{print $1}')"
  [[ "$CLS_EXCLUSION_MANIFEST" =~ $SHA256_RE ]] || die 1 "reason=classifier-error"
}

cls_die_first_hard_abort() {
  local k
  for k in "${CLS_ORDER[@]}"; do
    if [[ "${CLS_VERDICT[$k]}" == hard-abort:* ]]; then
      die 1 "reason=${CLS_VERDICT[$k]#hard-abort:} index=${CLS_INDEX[$k]}"
    fi
  done
}

cls_check_exclusion_manifest() {
  if [[ "$CLS_EXCLUSION_MANIFEST" != "$A_EXCLUSION_MANIFEST" ]]; then
    die 1 "reason=exclusion-manifest-differ"
  fi
}

# copy --delta (CTO R2): a record already on Soleur must still be a signer at the new pin, and a record excluded
# at the prior pin must not have become a signer: the acknowledged (and possibly sealed) exclusion set must not
# change between pins without a fresh classify-signers and CLO review. (Such a record would be copied, not lost.)
cls_check_delta() {
  local -n _on_soleur="$1"
  local k
  for k in "${CLS_ORDER[@]}"; do
    if [[ -n "${_on_soleur[$k]:-}" && "${CLS_VERDICT[$k]}" != signer ]]; then
      die 1 "reason=classification-regressed index=${CLS_INDEX[$k]}"
    fi
  done
  for k in "${CLS_ORDER[@]}"; do
    if [[ "${CLS_PRIOR[$k]:-}" == excluded && "${CLS_VERDICT[$k]}" == signer ]]; then
      die 1 "reason=exclusion-flipped index=${CLS_INDEX[$k]}"
    fi
  done
}

# --- Shared Helper 1: validate_legacy_object() (per-prefix schema/SHA/FreeTSA verify) --------------
# Shape only: signer classification is classify_record()'s, over the whole inventory (#14361 C2 needs siblings).
validate_legacy_object() {
  local k="$1" obj_f="$2" ts_cache_dir="$3"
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
      elif [[ "$k" == *.json ]]; then
        local anchor_ym
        [[ "$k" =~ $TS_ANCHOR_KEY_RE ]] || die 1 "reason=unknown-key"
        anchor_ym="${BASH_REMATCH[1]}"
        # Reject duplicate JSON keys (blocks jq last-key-wins PII smuggling) and require exact flat 9-key stream.
        if ! "$T_JQ" -e -n --stream '
          [inputs | select(length == 2) | .[0]] | (length == 9) and all(.[]; length == 1) and (length == (unique | length))
        ' < "$obj_f" >/dev/null 2>&1; then
          die 1 "reason=schema-version-mismatch"
        fi
        # shellcheck disable=SC2016
        if ! "$T_JQ" -e -s --arg ym "$anchor_ym" '
          length == 1
          and (.[0] |
            type == "object"
            and ((keys | sort) == [
              "anchor_yyyy_mm",
              "chain_sha512",
              "manifest_sha256",
              "manifest_sha512",
              "prev_chain_sha512",
              "prev_yyyy_mm",
              "schema_version",
              "tsr_sha256",
              "tsr_sha512"
            ])
            and .schema_version == "1.0"
            and .anchor_yyyy_mm == $ym
            and (.manifest_sha256 | type == "string" and test("^[0-9a-f]{64}$"))
            and (.manifest_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
            and (.tsr_sha256 | type == "string" and test("^[0-9a-f]{64}$"))
            and (.tsr_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
            and (.chain_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
            and (
              if .prev_yyyy_mm == null then
                .prev_chain_sha512 == "GENESIS"
              else
                (.prev_yyyy_mm | type == "string" and test("^[0-9]{4}-(0[1-9]|1[0-2])$"))
                and (.prev_yyyy_mm < .anchor_yyyy_mm)
                and (.prev_chain_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
              end
            )
          )
        ' "$obj_f" >/dev/null 2>&1; then
          die 1 "reason=schema-version-mismatch"
        fi
        # Recompute and verify chain_sha512 self-consistency (mirrors apps/cla-evidence/scripts/cla-archival-anchor.sh).
        # Use command substitution + here-string (never `< <(...)`) to preserve R-8 ($! remains unset).
        local a_tsv a_m256 a_m512 a_t256 a_t512 a_pym a_pc512 a_c512 want_c512
        a_tsv="$("$T_JQ" -r '[.manifest_sha256, .manifest_sha512, .tsr_sha256, .tsr_sha512, (.prev_yyyy_mm // "null"), .prev_chain_sha512, .chain_sha512] | @tsv' "$obj_f")"
        IFS=$'\t' read -r a_m256 a_m512 a_t256 a_t512 a_pym a_pc512 a_c512 <<<"$a_tsv"
        want_c512="$(printf 'cla-archival-anchor/v1\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' \
          "$anchor_ym" "$a_m256" "$a_m512" "$a_t256" "$a_t512" "$a_pym" "$a_pc512" \
          | "$T_OPENSSL" dgst -sha512 -r | /usr/bin/awk '{print $1}')"
        if [[ "$a_c512" != "$want_c512" ]]; then
          die 1 "reason=schema-version-mismatch"
        fi
      else
        die 1 "reason=unknown-key"
      fi
      ;;
    *)
      die 1 "reason=unknown-key" ;;
  esac
}

# --- Shared Helper 2: walk_and_verify_dual() (strict-equal | frozen-subset) -----------------------
# Pass 1 GETs, validates and classifies every legacy object (kept in shm); the excluded set (#14361 R3) is then
# subtracted from the expected key set. Pass 2 GETs Soleur only for the expected keys. An excluded key on Soleur
# is refused in both modes. DUAL_COUNT and the manifest cover the expected (copied) set only.
DUAL_MANIFEST=""
DUAL_COUNT=0
DUAL_EXTRA_COUNT=0
DUAL_PROBE_COUNT=0
DUAL_RECORDS_TSV=""
DUAL_EXCLUDED_TSV=""

walk_and_verify_dual() {
  local mode="$1"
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

  local ts_cache="$SHM_WORK/ts_dual_cache"
  "$T_MKDIR" -p "$ts_cache"
  local -A leg_file=() leg_hdr_of=()
  local idx=0 sig_idx=0 leg_hdr leg_f leg_sz code cls leg_osha x_ksha
  for k in "${leg_keys[@]}"; do
    idx=$((idx + 1))
    cls="$(classify_key "$k" "legacy")"
    leg_hdr="$SHM_WORK/vleg_${idx}.hdr"; leg_f="$SHM_WORK/vleg_${idx}.bin"
    code="$(s3_req "legacy" "legacy" "own" GET "/${k}" "$leg_hdr" "$leg_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-legacy-failed index=$idx"
    leg_sz="$("$T_STAT" -c '%s' "$leg_f")"
    ((leg_sz > 0)) || die 1 "reason=empty-object index=$idx"
    validate_legacy_object "$k" "$leg_f" "$ts_cache"
    if [[ "$cls" == "signature" ]]; then
      sig_idx=$((sig_idx + 1))
      leg_osha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
      classify_record "$k" "$leg_f" "$sig_idx" "$leg_osha"
    fi
    leg_file[$k]="$leg_f"
    leg_hdr_of[$k]="$leg_hdr"
  done
  "$T_RM" -rf "$ts_cache"
  classify_resolve
  cls_die_first_hard_abort
  cls_check_exclusion_manifest

  local -a exp_keys=()
  DUAL_EXCLUDED_TSV="$SHM_WORK/dual_excluded.tsv"
  : > "$DUAL_EXCLUDED_TSV"
  for k in "${leg_keys[@]}"; do
    if [[ -n "${CLS_EXCLUDED[$k]:-}" ]]; then
      if [[ -n "${sol_set[$k]:-}" ]]; then
        die 1 "reason=excluded-key-present"
      fi
      x_ksha="$(key_sha256 "$k")"
      need_sha256 "$x_ksha"
      need_sha256 "${CLS_OBJSHA[$k]}"
      printf '%s\t%s\n' "$x_ksha" "${CLS_OBJSHA[$k]}" >> "$DUAL_EXCLUDED_TSV"
      "$T_SHRED" -u "${leg_file[$k]}" 2>/dev/null || "$T_RM" -f "${leg_file[$k]}"
      "$T_RM" -f "${leg_hdr_of[$k]}"
    else
      exp_keys+=("$k")
    fi
  done

  if [[ "$mode" == "strict-equal" ]]; then
    if ((${#exp_keys[@]} != ${#sol_keys[@]})); then
      die 1 "reason=key-set-differ"
    fi
    local i
    for ((i = 0; i < ${#exp_keys[@]}; i++)); do
      if [[ "${exp_keys[$i]}" != "${sol_keys[$i]}" ]]; then
        die 1 "reason=key-set-differ"
      fi
    done
    DUAL_EXTRA_COUNT=0
  else
    # frozen-subset: every expected legacy key MUST exist on Soleur; extra Soleur keys counted
    for k in "${exp_keys[@]}"; do
      if [[ -z "${sol_set[$k]:-}" ]]; then
        die 1 "reason=key-set-differ"
      fi
    done
    DUAL_EXTRA_COUNT=$((${#sol_keys[@]} - ${#exp_keys[@]}))
  fi

  DUAL_RECORDS_TSV="$SHM_WORK/dual_records.tsv"
  : > "$DUAL_RECORDS_TSV"
  local manifest_lines="" sol_hdr sol_f sol_sz leg_sha sol_sha sol_md5 leg_etag sol_etag ksha
  idx=0
  for k in "${exp_keys[@]}"; do
    idx=$((idx + 1))
    cls="$(classify_key "$k" "legacy")"
    ksha="$(key_sha256 "$k")"
    leg_f="${leg_file[$k]}"; leg_hdr="${leg_hdr_of[$k]}"
    sol_hdr="$SHM_WORK/vsol_${idx}.hdr"; sol_f="$SHM_WORK/vsol_${idx}.bin"
    leg_sz="$("$T_STAT" -c '%s' "$leg_f")"

    code="$(s3_req "soleur" "soleur" "own" GET "/${k}" "$sol_hdr" "$sol_f")"
    [[ "$code" == "200" ]] || die 2 "code=$code reason=get-soleur-failed index=$idx"
    sol_sz="$("$T_STAT" -c '%s' "$sol_f")"
    ((sol_sz > 0)) || die 1 "reason=empty-object index=$idx"

    leg_sha="$("$T_SHA256SUM" "$leg_f" | /usr/bin/awk '{print $1}')"
    sol_sha="$("$T_SHA256SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    sol_md5="$("$T_MD5SUM" "$sol_f" | /usr/bin/awk '{print $1}')"
    need_sha256 "$ksha"
    need_sha256 "$leg_sha"
    need_sha256 "$sol_sha"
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

    "$T_SHRED" -u "$leg_f" "$sol_f" 2>/dev/null || "$T_RM" -f "$leg_f" "$sol_f"
    "$T_RM" -f "$leg_hdr" "$sol_hdr"
    manifest_lines+="${k} ${sol_sz} ${sol_sha}"$'\n'
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$idx" "$cls" "$ksha" "$sol_sha" "$sol_sz" "$leg_etag" "$sol_etag" "${leg_lm[$k]}" "${sol_lm[$k]}" \
      >> "$DUAL_RECORDS_TSV"
  done

  DUAL_COUNT="${#exp_keys[@]}"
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
    # R18: a 412 on a RETRY means an earlier attempt that answered 5xx/429 may have committed. Resolve it by a GET
    # and SHA-256 compare: equal bytes count as written, anything else dies. A 412 on attempt 1 still dies below.
    if [[ "$code" == "412" ]] && ((attempt > 1)); then
      "$T_RM" -f "$put_hdr" "$put_out"
      local r_h="$SHM_WORK/put_412.hdr" r_f="$SHM_WORK/put_412.bin" rcode rsha
      rcode="$(s3_req "soleur" "soleur" "own" GET "/${key}" "$r_h" "$r_f")"
      "$T_RM" -f "$r_h"
      [[ "$rcode" == "200" ]] || die 2 "code=$rcode reason=get-soleur-failed"
      rsha="$("$T_SHA256SUM" "$r_f" | /usr/bin/awk '{print $1}')"
      "$T_SHRED" -u "$r_f" 2>/dev/null || "$T_RM" -f "$r_f"
      need_sha256 "$rsha"
      if [[ "$rsha" != "$sha" ]]; then
        die 1 "reason=put-retry-precondition-mismatch"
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
  only_flags --staged --ledger-pin --expect-key-prefix --reject-key-prefix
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
  # Both ledgers are fetched and shape-checked BEFORE counting signatures (even 0 signatures needs valid ledgers)
  load_ledgers

  list_bucket_or_die "legacy" "$role" "no"
  local al_c=0 tomb_c=0 ts_c=0 idx=0 k cls hdr_f obj_f code osha
  for k in "${LIST_CANONICAL_KEYS[@]}"; do
    cls="${LIST_META_CLASS[$k]}"
    case "$cls" in
      signature)
        idx=$((idx + 1))
        hdr_f="$SHM_WORK/cs_${idx}.hdr"; obj_f="$SHM_WORK/cs_${idx}.json"
        code="$(s3_req "legacy" "$role" "own" GET "/${k}" "$hdr_f" "$obj_f")"
        [[ "$code" == "200" ]] || die 2 "code=$code reason=get-legacy-failed index=$idx"
        validate_legacy_object "$k" "$obj_f" ""
        osha="$("$T_SHA256SUM" "$obj_f" | /usr/bin/awk '{print $1}')"
        classify_record "$k" "$obj_f" "$idx" "$osha"
        "$T_SHRED" -u "$obj_f" 2>/dev/null || "$T_RM" -f "$obj_f"
        "$T_RM" -f "$hdr_f" ;;
      allowlist) al_c=$((al_c + 1)) ;;
      tombstone) tomb_c=$((tomb_c + 1)) ;;
      timestamp) ts_c=$((ts_c + 1)) ;;
    esac
  done
  classify_resolve

  for k in "${CLS_ORDER[@]}"; do
    if [[ "${CLS_VERDICT[$k]}" == hard-abort:* ]]; then
      say "hard-abort reason=${CLS_VERDICT[$k]#hard-abort:} index=${CLS_INDEX[$k]}"
    fi
  done
  say "classified signer_count=$CLS_SIGNER_C excluded_count=$CLS_EXCLUDED_C hard_abort_count=$CLS_HARD_C allowlist_count=$al_c tombstone_count=$tomb_c timestamp_count=$ts_c probe_count=${#LIST_PROBE_KEYS[@]} exclusion_manifest=$CLS_EXCLUSION_MANIFEST ledger_pin=$LEDGER_PIN"
  if ((CLS_HARD_C > 0)); then
    exit 1
  fi
}

# --- Mode 4: copy (initial & --delta) -------------------------------------------------------------
do_copy() {
  only_flags --delta --ledger-pin --prior-ledger-pin --exclusion-manifest --expect-key-prefix --reject-key-prefix
  [[ -n "$A_LEDGER_PIN" && -n "$A_EXCLUSION_MANIFEST" ]] || usage_error
  if ((A_DELTA == 1)); then
    [[ -n "$A_PRIOR_LEDGER_PIN" ]] || usage_error
  else
    [[ -z "$A_PRIOR_LEDGER_PIN" ]] || usage_error
  fi
  load_staged_soleur
  load_staged_legacy_read
  scrub_cred_env
  resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir
  load_ledgers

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
  local idx=0 sig_idx=0 skipped_c=0 manifest_lines=""
  local -a staged_order=()
  local -A stage_present=()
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
    need_sha256 "$ksha"
    need_sha256 "$sha"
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

    # Always validate and classify every legacy object (L6-4c signer stop-gate, #14361 classes) before ANY PUT!
    local item_cls
    item_cls="$(classify_key "$k" "legacy")"
    validate_legacy_object "$k" "$leg_f" "$ts_cache"
    if [[ "$item_cls" == "signature" ]]; then
      sig_idx=$((sig_idx + 1))
      classify_record "$k" "$leg_f" "$sig_idx" "$sha"
    fi
    staged_order+=("$k")
    stage_ct[$k]="$ct"
    stage_sz[$k]="$sz"
    stage_sha[$k]="$sha"
    stage_leg_etag[$k]="$leg_etag"
    stage_present[$k]="${sol_has[$k]:-}"
  done

  classify_resolve
  if ((A_DELTA == 1)); then
    cls_check_delta sol_has
  fi
  cls_die_first_hard_abort
  cls_check_exclusion_manifest

  # Excluded records are never PUT and never enter the manifest; their bytes are shredded here.
  local excluded_c=0
  idx=0
  for k in "${staged_order[@]}"; do
    idx=$((idx + 1))
    ksha="$(key_sha256 "$k")"
    leg_f="${stage_dir}/${ksha}.bin"
    sz="${stage_sz[$k]}"
    sha="${stage_sha[$k]}"
    # An excluded key already on Soleur cannot reach here (SS-3/CQA-2): initial mode died destination-not-empty,
    # and in delta mode cls_check_delta died classification-regressed (excluded != signer) before any PUT.
    # verify (walk_and_verify_dual) keeps the reason=excluded-key-present check, where it is reachable.
    if [[ -n "${CLS_EXCLUDED[$k]:-}" ]]; then
      "$T_SHRED" -u "$leg_f" 2>/dev/null || "$T_RM" -f "$leg_f"
      excluded_c=$((excluded_c + 1))
      continue
    fi
    if ((A_DELTA == 1)) && [[ -n "${stage_present[$k]}" ]]; then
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
    fi
    manifest_lines+="${k} ${sz} ${sha}"$'\n'
  done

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
  say "copied mode=$mode_lbl count=$((${#leg_keys[@]} - excluded_c)) excluded_count=$excluded_c copied_count=$copied_c skipped_count=$skipped_c probe_count=$probe_cnt manifest=$manifest exclusion_manifest=$CLS_EXCLUSION_MANIFEST ledger_pin=$LEDGER_PIN"
}

# --- Mode 5: verify (strict-equal | --frozen-subset) ----------------------------------------------
do_verify() {
  only_flags --frozen-subset --receipt-manifest --ledger-pin --exclusion-manifest --expect-key-prefix --reject-key-prefix
  # Verify always classifies (#14361 R3): the pin and the acknowledged exclusion set are required inputs.
  [[ -n "$A_LEDGER_PIN" && -n "$A_EXCLUSION_MANIFEST" ]] || usage_error
  load_staged_soleur
  load_staged_legacy_read
  scrub_cred_env
  resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir

  load_ledgers
  local vmode="strict-equal"
  ((A_FROZEN_SUBSET == 1)) && vmode="frozen-subset"
  walk_and_verify_dual "$vmode"

  if [[ -n "$A_MANIFEST" && "$DUAL_MANIFEST" != "$A_MANIFEST" ]]; then
    die 1 "reason=manifest-differ"
  fi
  say "verified mode=$vmode count=$DUAL_COUNT excluded_count=$CLS_EXCLUDED_C extra_count=$DUAL_EXTRA_COUNT probe_count=$DUAL_PROBE_COUNT manifest=$DUAL_MANIFEST exclusion_manifest=$CLS_EXCLUSION_MANIFEST signer_check=on"
}

# --- Mode 6: provenance-seal (L6-2 Step 3, pre-PUT out-dir, retry, --resume-from) -----------------
# Builds provenance.jsonl from the dual walk's TSVs. The first seal and the resume check share it, so a resumed file
# is byte-compared against exactly what a fresh seal would write from the same walk and the same row constants.
build_provenance_jsonl() {
  local out_f="$1" mat="$2" pman="$3" pr2k="$4" pgsha="$5"
  # R8 (CLO): the pin is sealed once, as the FIRST line, outside the copied-set indexing and the record counts.
  [[ "$LEDGER_PIN" =~ $LEDGER_PIN_RE ]] || die 1 "reason=ledger-pin-malformed"
  # shellcheck disable=SC2016
  "$T_JQ" -nc --arg lp "$LEDGER_PIN" '{disposition:"ledger_pin",ledger_pin:$lp}' > "$out_f"
  local r_idx r_cls r_ksha r_sha r_sz r_let r_set r_llm r_slm
  while IFS=$'\t' read -r r_idx r_cls r_ksha r_sha r_sz r_let r_set r_llm r_slm; do
    [[ -n "$r_idx" ]] || continue
    need_sha256 "$r_ksha"
    need_sha256 "$r_sha"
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
      --arg mat "$mat" \
      --arg pman "$pman" \
      --arg pr2k "$pr2k" \
      --arg pgsha "$pgsha" \
      '{disposition:"copied",index:$idx,key_class:$cls,key_sha256:$ksha,sha256:$sha,bytes:$bytes,legacy_etag:$letag,soleur_etag:$setag,legacy_last_modified:$llm,soleur_last_modified:$slm,legacy_account_prefix:$lap,soleur_account_prefix:$sap,migrated_at_utc:$mat,pre_migration_manifest_sha256:$pman,pre_migration_r2_key:$pr2k,pre_migration_git_sha:$pgsha}' \
      >> "$out_f"
  done < "$DUAL_RECORDS_TSV"
  # #14361 R7: one hash-only row per excluded record, sorted by key_sha256, after the copied rows
  local x_ksha x_sha x_sorted="$SHM_WORK/dual_excluded.sorted"
  LC_ALL=C "$T_SORT" "$DUAL_EXCLUDED_TSV" > "$x_sorted"
  while IFS=$'\t' read -r x_ksha x_sha; do
    [[ -n "$x_ksha" ]] || continue
    need_sha256 "$x_ksha"
    need_sha256 "$x_sha"
    # shellcheck disable=SC2016
    "$T_JQ" -nc --arg ksha "$x_ksha" --arg sha "$x_sha" '{disposition:"excluded",key_sha256:$ksha,sha256:$sha}' >> "$out_f"
  done < "$x_sorted"
}

# SE-1: --resume-from runs the same gates as a first seal (pin re-proved on the fetched branches, full dual walk,
# classification, first hard-abort, exclusion manifest), then rebuilds the JSONL from that walk and requires it to
# be byte-identical to the resumed file before either PUT. The row constants a fresh run takes from its clock and
# its flags (migrated_at_utc, pre_migration_*) are read back from the resumed file's copied rows (one value each),
# unless the pre-migration flags are given again, in which case the flags are used.
do_provenance_seal() {
  only_flags --pre-migration-manifest --pre-migration-r2-key --pre-migration-git-sha --out-dir --resume-from --ledger-pin --exclusion-manifest --expect-key-prefix --reject-key-prefix
  [[ -n "$A_LEDGER_PIN" && -n "$A_EXCLUSION_MANIFEST" ]] || usage_error
  if [[ -z "$A_RESUME_FROM" ]]; then
    [[ -n "$A_PRE_MANIFEST" && -n "$A_PRE_R2_KEY" && -n "$A_PRE_GIT_SHA" && -n "$A_OUT_DIR" ]] || usage_error
  else
    [[ -z "$A_OUT_DIR" ]] || usage_error
  fi
  load_staged_soleur
  load_staged_legacy_read
  scrub_cred_env
  resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC" "$LEGACY_KID" "$LEGACY_SEC"
  assert_distinct_pair_prefixes "$SOLEUR_KID" "$LEGACY_KID"
  check_prefix_constraints "$SOLEUR_KID"
  init_shm_dir

  local prov_jsonl="$SHM_WORK/provenance.jsonl"
  local prov_tsr="$SHM_WORK/provenance.tsr"
  local sealed_count=0 excluded_count=0

  if [[ -n "$A_RESUME_FROM" ]]; then
    local src_j="${A_RESUME_FROM}/provenance.jsonl"
    local src_t="${A_RESUME_FROM}/provenance.tsr"
    [[ -s "$src_j" && -s "$src_t" ]] || die 2 "reason=resume-files-missing"
    "$T_CP" "$src_j" "$prov_jsonl"
    "$T_CP" "$src_t" "$prov_tsr"
    local rvout rvrc=0
    rvout="$("$T_OPENSSL" ts -verify \
      -in "$prov_tsr" \
      -data "$prov_jsonl" \
      -CAfile "$FREETSA_CA_SEAL" \
      -untrusted "$FREETSA_TSA_SEAL" 2>&1)" || rvrc=$?
    if ((rvrc != 0)) || ! "$T_GREP" -qxF "Verification: OK" <<<"$rvout"; then
      die 1 "reason=tsr-verify-failed"
    fi
    # One line per constant ("-" when the file has no copied row); more than one distinct value is invalid.
    local consts
    # shellcheck disable=SC2016
    consts="$("$T_JQ" -rs '
      [.[] | select(type == "object" and .disposition == "copied")]
      | [(map(.migrated_at_utc) | unique), (map(.pre_migration_manifest_sha256) | unique),
         (map(.pre_migration_r2_key) | unique), (map(.pre_migration_git_sha) | unique)]
      | .[] | if length == 0 then "-" elif length == 1 and (.[0] | type == "string") then .[0] else error("multi") end
    ' "$prov_jsonl" 2>/dev/null)" || die 1 "reason=resume-files-invalid"
    local -a cv=()
    mapfile -t cv <<<"$consts"
    ((${#cv[@]} == 4)) || die 1 "reason=resume-files-invalid"
    local i
    for ((i = 0; i < 4; i++)); do
      [[ "${cv[$i]}" == "-" ]] && cv[i]=""
    done
    [[ -z "${cv[0]}" || "${cv[0]}" =~ $ISO_UTC_RE ]] || die 1 "reason=resume-files-invalid"
    # SV-3: the pointers read back from the file get the same shape checks a fresh seal applies to its flags.
    if [[ -n "${cv[0]}" ]]; then
      [[ "${cv[1]}" =~ $SHA256_RE ]] || die 1 "reason=resume-files-invalid"
      [[ "${cv[2]}" =~ $TS_MANIFEST_KEY_RE && "${cv[2]}" == *.jsonl ]] || die 1 "reason=resume-files-invalid"
      [[ "${cv[3]}" =~ $GIT_SHA_RE ]] || die 1 "reason=resume-files-invalid"
    fi
    [[ -n "$A_PRE_MANIFEST" ]] && cv[1]="$A_PRE_MANIFEST"
    [[ -n "$A_PRE_R2_KEY" ]] && cv[2]="$A_PRE_R2_KEY"
    [[ -n "$A_PRE_GIT_SHA" ]] && cv[3]="$A_PRE_GIT_SHA"

    load_ledgers
    walk_and_verify_dual "frozen-subset"
    # R8: after the gates, the first line must be the sealed pin row naming exactly the --ledger-pin given.
    local pin_row
    pin_row="$("$T_JQ" -r 'if .disposition == "ledger_pin" and (.ledger_pin | type == "string") then .ledger_pin else "-" end' \
      <<<"$(/usr/bin/head -n 1 "$prov_jsonl")" 2>/dev/null)" || die 1 "reason=resume-files-invalid"
    [[ "$pin_row" == "$A_LEDGER_PIN" ]] || die 1 "reason=ledger-pin-mismatch"
    local rebuilt="$SHM_WORK/provenance.rebuilt.jsonl" want_sha got_sha
    build_provenance_jsonl "$rebuilt" "${cv[0]}" "${cv[1]}" "${cv[2]}" "${cv[3]}"
    want_sha="$("$T_SHA256SUM" "$rebuilt" | /usr/bin/awk '{print $1}')"
    got_sha="$("$T_SHA256SUM" "$prov_jsonl" | /usr/bin/awk '{print $1}')"
    need_sha256 "$want_sha"
    need_sha256 "$got_sha"
    [[ "$want_sha" == "$got_sha" ]] || die 1 "reason=resume-provenance-differ"
    sealed_count="$DUAL_COUNT"
    excluded_count="$CLS_EXCLUDED_C"
  else
    [[ -d "$A_OUT_DIR" ]] || "$T_MKDIR" -p "$A_OUT_DIR" || die 2 "reason=out-dir-unwritable"
    load_ledgers
    walk_and_verify_dual "frozen-subset"
    sealed_count="$DUAL_COUNT"
    excluded_count="$CLS_EXCLUDED_C"
    local now_utc
    now_utc="$("$T_DATE" -u +%Y-%m-%dT%H:%M:%SZ)"
    build_provenance_jsonl "$prov_jsonl" "$now_utc" "$A_PRE_MANIFEST" "$A_PRE_R2_KEY" "$A_PRE_GIT_SHA"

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
  fi

  # Upload both to Soleur R2 (accepting 409/403 WORM iff remote SHA == local SHA)
  put_soleur_with_retry "$PROVENANCE_JSONL_KEY" "$prov_jsonl" "application/x-ndjson" "yes"
  put_soleur_with_retry "$PROVENANCE_TSR_KEY" "$prov_tsr" "application/timestamp-reply" "yes"

  local psha tsha
  psha="$("$T_SHA256SUM" "$prov_jsonl" | /usr/bin/awk '{print $1}')"
  tsha="$("$T_SHA256SUM" "$prov_tsr" | /usr/bin/awk '{print $1}')"
  say "provenance-sealed count=$sealed_count excluded_count=$excluded_count provenance_sha256=$psha tsr_sha256=$tsha tsr_verified=ok"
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
      # #14361 R4: name the Doppler config this ran under (two configs now carry the CLA pair)
      local cfg_lbl
      cfg_lbl="$(live_config_label)" || die 2 "reason=config-unidentified"
      local want_ep="$SOLEUR_HOST"
      [[ "$A_SIDE" == legacy ]] && want_ep="$LEGACY_HOST"
      if [[ "$LIVE_ENDPOINT_ENV" != "$want_ep" ]]; then
        die 2 "reason=endpoint-mismatch side=$A_SIDE endpoint_ok=false"
      fi
      if [[ "$LIVE_BUCKET_ENV" != "$CLA_BUCKET" ]]; then
        die 2 "reason=bucket-mismatch side=$A_SIDE bucket_ok=false"
      fi
      extra_toks=" config=${cfg_lbl} endpoint_ok=true bucket_ok=true"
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

# --- Mode 9: probe-scope (6-target negative isolation + own-bucket 200 control) -------------------
do_probe_scope() {
  only_flags --staged --expect-key-prefix --reject-key-prefix
  local role pref cfg_tok=""
  if ((A_STAGED == 1)); then
    load_staged_soleur; scrub_cred_env; role="soleur"; pref="${SOLEUR_KID:0:8}"
    resolve_tools "$SOLEUR_KID" "$SOLEUR_SEC"
    check_prefix_constraints "$SOLEUR_KID"
  else
    load_live_pair; scrub_cred_env; role="live"; pref="${LIVE_KID:0:8}"
    resolve_tools "$LIVE_KID" "$LIVE_SEC"
    check_prefix_constraints "$LIVE_KID"
    # #14361 R4: a live probe names the Doppler config it ran under
    local cfg_lbl
    cfg_lbl="$(live_config_label)" || die 2 "reason=config-unidentified"
    cfg_tok=" config=${cfg_lbl}"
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

  _neg_one "legacy-own"                 "legacy" "own"
  _neg_one "soleur-tfstate"             "soleur" "tfstate"
  _neg_one "soleur-tfstate-priv"        "soleur" "tfstate-priv"
  _neg_one "soleur-tfstate-pr-readable" "soleur" "tfstate-pr-readable"
  _neg_one "soleur-luks-web1"           "soleur" "luks-web1"
  _neg_one "soleur-luks-web"            "soleur" "luks-web"

  say "scope-ok key_prefix=${pref}${cfg_tok}"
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
  local proj="$1" cfg="$2" act_json
  act_json="$("$T_DOPPLER" activity --json 2>/dev/null)" || return 1
  [[ -n "$act_json" ]] || return 1
  # shellcheck disable=SC2016
  printf '%s' "$act_json" | "$T_JQ" -s -r --arg proj "$proj" --arg cfg "$cfg" '
    if length != 1 then error("activity-stream") else .[0] end
    | if type == "array" then .
      elif type == "object" and ((.logs | type) == "array") then .logs
      else error("activity-shape") end
    | [.[] | select(((.project // .enclave_project // "") == $proj)
        and ((.text // "") | test("secrets in " + $cfg + " of " + $proj + " project ")))]
    | .[0] // {}
    | [(.id // ""), (.created_at // "")] | @tsv
  ' 2>/dev/null || return 1
}

# Writes one allowlisted config 3-key secret-first, reads it back, and proves a new activity event for it.
# $live_before: the live_config= suffix that is true before this config's first write (empty for the first config);
# $live_after: the suffix that is true once this config's readback has succeeded.
overwrite_one_config() {
  local proj="$1" cfg="$2" lbl="$3" pre_id="$4" kid="$5" sec="$6" ep="$7" live_before="$8" live_after="$9"
  local cur_sec cur_kid cur_ep post_line post_id post_ts
  local w_sec=0 w_kid=0 w_ep=0 changed=0
  cur_sec="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_SECRET -p "$proj" -c "$cfg" --plain 2>/dev/null || true)"
  cur_kid="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ACCESS_KEY_ID -p "$proj" -c "$cfg" --plain 2>/dev/null || true)"
  cur_ep="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ENDPOINT -p "$proj" -c "$cfg" --plain 2>/dev/null || true)"

  # 1. R2_CLA_EVIDENCE_SECRET FIRST
  if [[ "$cur_sec" != "$sec" ]]; then
    if ! printf '%s' "$sec" | "$T_DOPPLER" secrets set R2_CLA_EVIDENCE_SECRET -p "$proj" -c "$cfg" --silent >/dev/null 2>&1; then
      die 2 "reason=write-secret-failed config=${lbl}${live_before}"
    fi
    w_sec=1
  fi

  # 2. R2_CLA_EVIDENCE_ACCESS_KEY_ID SECOND
  if [[ "$cur_kid" != "$kid" ]]; then
    if ! printf '%s' "$kid" | "$T_DOPPLER" secrets set R2_CLA_EVIDENCE_ACCESS_KEY_ID -p "$proj" -c "$cfg" --silent >/dev/null 2>&1; then
      if ((w_sec == 1)); then
        die 2 "reason=write-key-id-failed config=$lbl written=R2_CLA_EVIDENCE_SECRET${live_before}"
      else
        die 2 "reason=write-key-id-failed config=${lbl}${live_before}"
      fi
    fi
    w_kid=1
  fi

  # 3. R2_CLA_EVIDENCE_ENDPOINT THIRD
  if [[ "$cur_ep" != "$ep" ]]; then
    if ! printf '%s' "$ep" | "$T_DOPPLER" secrets set R2_CLA_EVIDENCE_ENDPOINT -p "$proj" -c "$cfg" --silent >/dev/null 2>&1; then
      if ((w_sec == 1 && w_kid == 1)); then
        die 2 "reason=write-endpoint-failed config=$lbl written=R2_CLA_EVIDENCE_SECRET,R2_CLA_EVIDENCE_ACCESS_KEY_ID${live_before}"
      elif ((w_sec == 1)); then
        die 2 "reason=write-endpoint-failed config=$lbl written=R2_CLA_EVIDENCE_SECRET${live_before}"
      elif ((w_kid == 1)); then
        die 2 "reason=write-endpoint-failed config=$lbl written=R2_CLA_EVIDENCE_ACCESS_KEY_ID${live_before}"
      else
        die 2 "reason=write-endpoint-failed config=${lbl}${live_before}"
      fi
    fi
    w_ep=1
  fi

  # 3-key readback verification
  local rb_sec rb_kid rb_ep
  rb_sec="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_SECRET -p "$proj" -c "$cfg" --plain 2>/dev/null || true)"
  rb_kid="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ACCESS_KEY_ID -p "$proj" -c "$cfg" --plain 2>/dev/null || true)"
  rb_ep="$("$T_DOPPLER" secrets get R2_CLA_EVIDENCE_ENDPOINT -p "$proj" -c "$cfg" --plain 2>/dev/null || true)"
  if [[ "$rb_sec" != "$sec" || "$rb_kid" != "$kid" || "$rb_ep" != "$ep" ]]; then
    die 2 "reason=readback-mismatch config=${lbl}${live_before}"
  fi

  # Single source for "was anything written" (TDF5-1): derived from the per-key flags, never a separate latch.
  changed=$((w_sec + w_kid + w_ep))

  # The 3-key readback has already succeeded here. When a key was written, say so, so the operator knows the
  # keys are live and must not re-run. When nothing changed, no write happened: report the pre-write reason
  # (a re-run is harmless), never "after-write keys_written=0".
  if ! post_line="$(newest_activity_id_and_ts "$proj" "$cfg")"; then
    if ((changed == 0)); then
      die 2 "reason=activity-lookup-failed config=${lbl}${live_before}"
    fi
    die 2 "reason=activity-lookup-failed-after-write config=$lbl keys_written=$changed readback=ok${live_after}"
  fi
  post_id="${post_line%%$'\t'*}"
  post_ts="${post_line#*$'\t'}"
  [[ "$post_line" == *$'\t'* ]] || post_ts=""

  if ((changed == 0)); then
    if [[ "$post_id" == "$pre_id" ]]; then
      say "overwritten config=$lbl source=$A_SOURCE key_prefix=${kid:0:8} activity=unchanged"
    elif [[ -n "$post_ts" && "$post_ts" =~ $ISO_UTC_RE ]]; then
      say "overwritten config=$lbl source=$A_SOURCE key_prefix=${kid:0:8} activity_at=$post_ts"
    else
      say "overwritten config=$lbl source=$A_SOURCE key_prefix=${kid:0:8} activity=unchanged"
    fi
  else
    if [[ -n "$post_id" && "$post_id" != "$pre_id" && -n "$post_ts" && "$post_ts" =~ $ISO_UTC_RE ]]; then
      say "overwritten config=$lbl source=$A_SOURCE key_prefix=${kid:0:8} activity_at=$post_ts"
    else
      die 2 "reason=activity-missing config=${lbl}${live_after}"
    fi
  fi
}

# #14361 R4: the CLA pair lives in TWO Doppler configs: soleur/prd_cla (jikig-ai/soleur's workflows) and
# soleur-cla-evidence/prd (the soleur-ai reusable workflow). One run writes both, the second writer's config first,
# after a preflight that reads the activity baseline of both, so a failure names which config is already live.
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

  local pre_a pre_b
  pre_a="$(newest_activity_id_and_ts soleur-cla-evidence prd)" || die 2 "reason=activity-lookup-failed config=soleur-cla-evidence-prd"
  pre_b="$(newest_activity_id_and_ts soleur prd_cla)" || die 2 "reason=activity-lookup-failed config=prd_cla"

  overwrite_one_config soleur-cla-evidence prd soleur-cla-evidence-prd "${pre_a%%$'\t'*}" "$kid" "$sec" "$ep" \
    "" " live_config=soleur-cla-evidence-prd"
  overwrite_one_config soleur prd_cla prd_cla "${pre_b%%$'\t'*}" "$kid" "$sec" "$ep" \
    " live_config=soleur-cla-evidence-prd" " live_config=soleur-cla-evidence-prd,prd_cla"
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
