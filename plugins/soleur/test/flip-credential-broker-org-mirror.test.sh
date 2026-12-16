#!/usr/bin/env bash
# Regression & contract test: flip.sh ORG_MIRROR_FLAGS Doppler mirror + post-write read-back
# (credential-broker; #13946 D1(i), CPO P6-a limb 3, CTO-3).
#
# Extracts ORG_MIRROR_FLAGS and helper functions from flip.sh by CONTENT anchor (matching
# flip-update-existing-override.test.sh), drives them against strict stubbed doppler and curl
# binaries (no TTY, no live secrets, no network), verifies both --org and role=prd branch
# structural guard/order contracts, and runs real flip.sh --dry-run end-to-end.
set -euo pipefail

if [[ -z "${FLIP:-}" ]]; then
  FLIP="$(git rev-parse --show-toplevel)/plugins/soleur/skills/flag-set-role/scripts/flip.sh"
fi

# Clear any ambient stub env vars so the suite is deterministic.
unset STUB_FS_KEY_VAL STUB_FS_KEY_FAIL STUB_DOPPLER_SET_FAIL STUB_DOPPLER_GET_FAIL \
      STUB_DOPPLER_READBACK_OVERRIDE STUB_DOPPLER_READBACK_CFG STUB_FS_FAIL \
      STUB_FS_BADJSON STUB_FS_NO_LIVE_VER STUB_CUR_ORGS STUB_ROLE_PRD_DEV \
      STUB_ROLE_PRD_PRD STUB_ENV_DEFAULT_ON STUB_ORGS_SEG_ABSENT

fail=0
checks=0

assert() { # <description> <command...>
  local desc="$1"; shift
  checks=$((checks + 1))
  if ! "$@"; then
    echo "flip-credential-broker-org-mirror: FAIL — $desc" >&2
    fail=1
  fi
}

is_equal() { [[ "$1" == "$2" ]]; }
contains() { [[ "$1" == *"$2"* ]]; }
not_contains() { [[ "$1" != *"$2"* ]]; }
assert_can_fail() { local fail=0 checks=0; assert "control" false 2>/dev/null; [[ "$fail" -eq 1 ]]; }

# --- 0. Instrument self-test (ADR-193: reported without assert helper) ---
checks=$((checks + 1))
if ! assert_can_fail; then
  printf 'flip-credential-broker-org-mirror: FAIL — assert cannot go red\n' >&2
  exit 1
fi

STUB_DIR="$(mktemp -d)"
trap 'rm -rf "$STUB_DIR"' EXIT

# --- Stub doppler binary (records every call; enforces strict arg shape; supports read-back mismatch) ---
cat > "$STUB_DIR/doppler" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
LOG="${DOPPLER_LOG:?DOPPLER_LOG not set}"
STORE_DIR="${DOPPLER_STORE_DIR:?DOPPLER_STORE_DIR not set}"

cmd="${1:-}"; sub="${2:-}"
if [[ "$cmd" != "secrets" ]]; then
  echo "stub doppler: unexpected command $cmd" >&2
  exit 2
fi
shift 2

if [[ "$sub" == "set" ]]; then
  key="${1:-}"; shift || true
  proj=""; cfg=""; silent=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p) proj="$2"; shift 2 ;;
      -c) cfg="$2"; shift 2 ;;
      --silent) silent=1; shift ;;
      *) echo "stub doppler set: unknown arg $1" >&2; exit 2 ;;
    esac
  done
  [[ -n "$key" && "$proj" == "soleur" && ( "$cfg" == "dev" || "$cfg" == "prd" ) && $silent -eq 1 ]] || {
    echo "stub doppler set: bad args key=${key} proj=${proj} cfg=${cfg} silent=${silent}" >&2
    exit 2
  }
  val="$(cat)"
  echo "set ${cfg} ${key}=${val}" >> "$LOG"
  if [[ "${STUB_DOPPLER_SET_FAIL:-}" == "$cfg" ]]; then
    exit 1
  fi
  printf '%s' "$val" > "$STORE_DIR/${cfg}_${key}"
  exit 0
fi

if [[ "$sub" == "get" ]]; then
  key="${1:-}"; shift || true
  proj=""; cfg=""; plain=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p) proj="$2"; shift 2 ;;
      -c) cfg="$2"; shift 2 ;;
      --plain) plain=1; shift ;;
      *) echo "stub doppler get: unknown arg $1" >&2; exit 2 ;;
    esac
  done
  [[ -n "$key" && "$proj" == "soleur" && -n "$cfg" && $plain -eq 1 ]] || { echo "stub doppler get: bad args" >&2; exit 2; }
  echo "get ${cfg} ${key}" >> "$LOG"
  if [[ "$key" == "FLAGSMITH_MANAGEMENT_API_KEY" && "$cfg" == "cli_ops" ]]; then
    printf '%s' "fs-mgmt-stub-token-0123456789"
    exit 0
  fi
  if [[ "$key" == "FLAGSMITH_ENVIRONMENT_KEY" && "$cfg" == "prd" ]]; then
    if [[ "${STUB_FS_KEY_FAIL:-0}" == "1" ]]; then
      exit 1
    fi
    printf '%s' "${STUB_FS_KEY_VAL-}"
    exit 0
  fi
  if [[ "${STUB_DOPPLER_GET_FAIL:-}" == "$cfg" ]]; then
    exit 1
  fi
  if [[ -n "${STUB_DOPPLER_READBACK_OVERRIDE:-}" && "${STUB_DOPPLER_READBACK_CFG:-$cfg}" == "$cfg" ]]; then
    printf '%s' "$STUB_DOPPLER_READBACK_OVERRIDE"
    exit 0
  fi
  if [[ -f "$STORE_DIR/${cfg}_${key}" ]]; then
    cat "$STORE_DIR/${cfg}_${key}"
    exit 0
  fi
  printf '%s' "0"
  exit 0
fi

echo "stub doppler: unexpected subcommand $sub" >&2
exit 2
STUB
chmod +x "$STUB_DIR/doppler"

# --- Stub curl binary (Flagsmith Admin API for feature, segments, versions, featurestates) ---
cat > "$STUB_DIR/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
url=""; method="GET"; prev=""
for a in "$@"; do
  case "$prev" in -X) method="$a" ;; esac
  case "$a" in http*) url="$a" ;; esac
  prev="$a"
done
echo "$method $url" >> "${CURL_LOG:?CURL_LOG not set}"

if [[ "${STUB_FS_FAIL:-0}" == "1" ]]; then
  exit 22
fi
if [[ "${STUB_FS_BADJSON:-0}" == "1" ]]; then
  echo "not-json-body"
  exit 0
fi

case "$url" in
  *"/features/?q="*)
    echo '{"results":[{"id":701,"name":"credential-broker"},{"id":702,"name":"byok-delegations"}]}'
    ;;
  *"/segments/")
    if [[ "${STUB_ORGS_SEG_ABSENT:-0}" == "1" ]]; then
      echo '{"results":[{"id":101,"name":"role-prd"},{"id":102,"name":"role-dev"}]}'
    else
      echo '{"results":[{"id":101,"name":"role-prd"},{"id":102,"name":"role-dev"},{"id":201,"name":"credential-broker-orgs"},{"id":202,"name":"byok-delegations-orgs"}]}'
    fi
    ;;
  *"/segments/201/"*)
    orgs="${STUB_CUR_ORGS:-}"
    if [[ -z "$orgs" ]]; then
      echo '{"id":201,"name":"credential-broker-orgs","rules":[{"type":"ALL","rules":[{"type":"ANY","rules":[],"conditions":[]}],"conditions":[]}]}'
    else
      ORGS="$orgs" python3 -c '
import json, os
conds = [{"operator":"EQUAL","property":"orgId","value":o} for o in os.environ["ORGS"].split(",") if o]
print(json.dumps({"id":201,"name":"credential-broker-orgs","rules":[{"type":"ALL","rules":[{"type":"ANY","rules":[],"conditions":conds}],"conditions":[]}]}))
'
    fi
    ;;
  *"/segments/202/"*)
    echo '{"id":202,"name":"byok-delegations-orgs","rules":[{"type":"ALL","rules":[{"type":"ANY","rules":[],"conditions":[]}],"conditions":[]}]}'
    ;;
  *"/environments/90722/features/701/versions/")
    if [[ "${STUB_FS_NO_LIVE_VER:-0}" == "1" ]]; then
      echo '{"results":[]}'
    else
      echo '{"results":[{"uuid":"11111111-1111-4111-8111-000000000001","is_live":true}]}'
    fi
    ;;
  *"/environments/90721/features/701/versions/")
    if [[ "${STUB_FS_NO_LIVE_VER:-0}" == "1" ]]; then
      echo '{"results":[]}'
    else
      echo '{"results":[{"uuid":"22222222-2222-4222-8222-000000000002","is_live":true}]}'
    fi
    ;;
  *"/environments/90722/features/701/versions/11111111-1111-4111-8111-000000000001/featurestates/")
    st="${STUB_ROLE_PRD_DEV:-false}"
    def_on="${STUB_ENV_DEFAULT_ON:-false}"
    if [[ "$st" == "missing" ]]; then
      printf '[{"feature_segment":null,"enabled":%s}]\n' "$def_on"
    else
      printf '[{"feature_segment":null,"enabled":%s},{"feature_segment":{"segment":101},"enabled":%s}]\n' "$def_on" "$st"
    fi
    ;;
  *"/environments/90721/features/701/versions/22222222-2222-4222-8222-000000000002/featurestates/")
    st="${STUB_ROLE_PRD_PRD:-false}"
    def_on="${STUB_ENV_DEFAULT_ON:-false}"
    if [[ "$st" == "missing" ]]; then
      printf '[{"feature_segment":null,"enabled":%s}]\n' "$def_on"
    else
      printf '[{"feature_segment":null,"enabled":%s},{"feature_segment":{"segment":101},"enabled":%s}]\n' "$def_on" "$st"
    fi
    ;;
  *)
    echo '{"detail":"stub: unexpected url"}' >&2
    exit 22
    ;;
esac
STUB
chmod +x "$STUB_DIR/curl"

# Stub self-checks: prove stubs resolve and reject bad arguments/URLs
assert "doppler resolves to stub dir" is_equal "$(PATH="$STUB_DIR:$PATH" command -v doppler)" "$STUB_DIR/doppler"
assert "curl resolves to stub dir" is_equal "$(PATH="$STUB_DIR:$PATH" command -v curl)" "$STUB_DIR/curl"
DOPPLER_LOG="$STUB_DIR/d_self.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_self"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" "$STUB_DIR/doppler" secrets set FLAG_X -p soleur -c dev <<< "1" 2>/dev/null || rc=$?
assert "doppler stub rejects set without --silent" is_equal "$rc" 2
CURL_LOG="$STUB_DIR/c_self.log"
rc=0; CURL_LOG="$CURL_LOG" "$STUB_DIR/curl" "https://api.flagsmith.com/api/v1/unexpected/" 2>/dev/null || rc=$?
assert "curl stub rejects unexpected URL" is_equal "$rc" 22

# --- 1. Extract ORG_MIRROR_FLAGS and helper functions from flip.sh by content anchor ---
extract_fn() {
  awk -v n="$1" '$0 ~ ("^" n "\\(\\) \\{") {p=1} p {print} p && /^}$/ {exit}' "$FLIP"
}

extract_org_mirror_decl() {
  awk '/^declare -A ORG_MIRROR_FLAGS=\(/ {p=1} p {print} p && /^\)$/ {exit}' "$FLIP"
}

has_fn_construct() { [[ "$(extract_fn "$1")" == *"$2"* ]]; }

assert "ORG_MIRROR_FLAGS declares credential-broker" contains "$(extract_org_mirror_decl)" '["credential-broker"]=1'
assert "is_org_mirror_flag checks ORG_MIRROR_FLAGS" has_fn_construct is_org_mirror_flag 'ORG_MIRROR_FLAGS'
assert "verify_prd_flagsmith_key_present reads FLAGSMITH_ENVIRONMENT_KEY from prd" has_fn_construct verify_prd_flagsmith_key_present 'FLAGSMITH_ENVIRONMENT_KEY'
assert "doppler_mirror reads back via doppler secrets get" has_fn_construct doppler_mirror 'doppler secrets get'
assert "read_segment_state_strict checks env-default-true" has_fn_construct read_segment_state_strict 'env-default-true'
assert "compute_org_mirror_value checks role-prd" has_fn_construct compute_org_mirror_value 'role-prd'
assert "compute_role_prd_off_mirror_value checks -orgs segment" has_fn_construct compute_role_prd_off_mirror_value '-orgs'
assert "apply_org_doppler_mirror calls doppler_mirror for dev and prd" has_fn_construct apply_org_doppler_mirror 'doppler_mirror prd'

DRIVER="$STUB_DIR/driver.sh"
{
  echo 'TOKEN=fs-mgmt-stub-token-0123456789'
  echo 'FLAGSMITH_PROJECT_ID=39082'
  echo 'FLAGSMITH_ENV_DEV_ID=90722'
  echo 'FLAGSMITH_ENV_PRD_ID=90721'
  echo 'FLAGSMITH_API=https://api.flagsmith.com/api/v1'
  echo 'ENV_VAR=FLAG_CREDENTIAL_BROKER'
  extract_org_mirror_decl
  extract_fn fs_api
  extract_fn resolve_feature_id
  extract_fn resolve_segment_id
  extract_fn get_live_version_uuid
  extract_fn read_segment_state_strict
  extract_fn is_org_mirror_flag
  extract_fn verify_prd_flagsmith_key_present
  extract_fn doppler_mirror
  extract_fn compute_org_mirror_value
  extract_fn compute_role_prd_off_mirror_value
  extract_fn apply_org_doppler_mirror
} > "$DRIVER"
assert "extracted driver parses cleanly" bash -n "$DRIVER"

# --- 2. Test ORG_MIRROR_FLAGS isolation (including empty input guard) ---
rc=0; bash -c 'set -euo pipefail; source "$1"; is_org_mirror_flag credential-broker' _ "$DRIVER" || rc=$?
assert "credential-broker is opted into ORG_MIRROR_FLAGS" is_equal "$rc" 0

rc=0; bash -c 'set -euo pipefail; source "$1"; is_org_mirror_flag byok-delegations' _ "$DRIVER" || rc=$?
assert "byok-delegations is NOT in ORG_MIRROR_FLAGS" is_equal "$rc" 1

rc=0; bash -c 'set -euo pipefail; source "$1"; is_org_mirror_flag approval-queue' _ "$DRIVER" || rc=$?
assert "approval-queue is NOT in ORG_MIRROR_FLAGS" is_equal "$rc" 1

rc=0; bash -c 'set -euo pipefail; source "$1"; is_org_mirror_flag ""' _ "$DRIVER" || rc=$?
assert "empty flag name returns 1 without bash subscript error" is_equal "$rc" 1

# --- 3. verify_prd_flagsmith_key_present (non-empty passes silently; empty/whitespace/error exits 4) ---
DOPPLER_LOG="$STUB_DIR/d_key_ok.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_key_ok"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; out="$(PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_FS_KEY_VAL="fs-env-prd-secret-value-xyz" \
  bash -c 'set -euo pipefail; source "$1"; verify_prd_flagsmith_key_present' _ "$DRIVER" 2>&1)" || rc=$?
assert "verify_prd_flagsmith_key_present exits 0 when key is non-empty" is_equal "$rc" 0
assert "verify_prd_flagsmith_key_present never echoes the secret value" not_contains "$out" "fs-env-prd-secret-value-xyz"

DOPPLER_LOG="$STUB_DIR/d_key_empty.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_key_empty"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_FS_KEY_VAL="" \
  bash -c 'set -euo pipefail; source "$1"; verify_prd_flagsmith_key_present' _ "$DRIVER" 2>/dev/null || rc=$?
assert "verify_prd_flagsmith_key_present exits 4 when key is empty" is_equal "$rc" 4

DOPPLER_LOG="$STUB_DIR/d_key_ws.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_key_ws"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_FS_KEY_VAL="   	  " \
  bash -c 'set -euo pipefail; source "$1"; verify_prd_flagsmith_key_present' _ "$DRIVER" 2>/dev/null || rc=$?
assert "verify_prd_flagsmith_key_present exits 4 when key is whitespace-only" is_equal "$rc" 4

DOPPLER_LOG="$STUB_DIR/d_key_err.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_key_err"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_FS_KEY_FAIL=1 \
  bash -c 'set -euo pipefail; source "$1"; verify_prd_flagsmith_key_present' _ "$DRIVER" 2>/dev/null || rc=$?
assert "verify_prd_flagsmith_key_present exits 4 when doppler get fails" is_equal "$rc" 4

# --- 4. apply_org_doppler_mirror + mandatory post-write read-back in doppler_mirror ---
DOPPLER_LOG="$STUB_DIR/d_mir_ok.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_mir_ok"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  bash -c 'set -euo pipefail; source "$1"; apply_org_doppler_mirror 1' _ "$DRIVER" >/dev/null || rc=$?
assert "apply_org_doppler_mirror 1 exits 0 when read-back matches" is_equal "$rc" 0
expected_seq=$'set dev FLAG_CREDENTIAL_BROKER=1\nget dev FLAG_CREDENTIAL_BROKER\nset prd FLAG_CREDENTIAL_BROKER=1\nget prd FLAG_CREDENTIAL_BROKER'
actual_seq="$(cat "$DOPPLER_LOG")"
assert "apply_org_doppler_mirror writes+reads dev then writes+reads prd" is_equal "$actual_seq" "$expected_seq"

# Set failure on dev: exits 4 and does NOT write prd
DOPPLER_LOG="$STUB_DIR/d_mir_setfail_dev.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_mir_sf_dev"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_DOPPLER_SET_FAIL="dev" \
  bash -c 'set -euo pipefail; source "$1"; apply_org_doppler_mirror 1' _ "$DRIVER" >/dev/null 2>&1 || rc=$?
assert "doppler_mirror set failure on dev exits 4" is_equal "$rc" 4
assert "dev set failure aborts before writing prd" not_contains "$(cat "$DOPPLER_LOG")" "set prd"

# Read-back mismatch on dev: exits 4 and does NOT write prd
DOPPLER_LOG="$STUB_DIR/d_mir_mismatch_dev.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_mir_mm_dev"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_DOPPLER_READBACK_OVERRIDE="0" STUB_DOPPLER_READBACK_CFG="dev" \
  bash -c 'set -euo pipefail; source "$1"; apply_org_doppler_mirror 1' _ "$DRIVER" >/dev/null 2>&1 || rc=$?
assert "doppler_mirror read-back mismatch on dev exits 4" is_equal "$rc" 4
assert "dev read-back mismatch aborts before writing prd" not_contains "$(cat "$DOPPLER_LOG")" "set prd"

# Read-back mismatch on prd: exits 4
DOPPLER_LOG="$STUB_DIR/d_mir_mismatch_prd.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_mir_mm_prd"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_DOPPLER_READBACK_OVERRIDE="0" STUB_DOPPLER_READBACK_CFG="prd" \
  bash -c 'set -euo pipefail; source "$1"; apply_org_doppler_mirror 1' _ "$DRIVER" >/dev/null 2>&1 || rc=$?
assert "doppler_mirror read-back mismatch on prd exits 4" is_equal "$rc" 4

# Read-back command failure: exits 4
DOPPLER_LOG="$STUB_DIR/d_mir_getfail.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_mir_getfail"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_DOPPLER_GET_FAIL="dev" \
  bash -c 'set -euo pipefail; source "$1"; doppler_mirror dev 1' _ "$DRIVER" >/dev/null 2>&1 || rc=$?
assert "doppler_mirror exits 4 when post-write get fails" is_equal "$rc" 4

# --- 5. compute_org_mirror_value matrix (including env default & malformed JSON) ---
CURL_LOG="$STUB_DIR/c_on.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value on "11111111-1111-4111-8111-111111111111" credential-broker' _ "$DRIVER")"
assert "compute_org_mirror_value on -> 1" is_equal "$val" "1"
assert "compute_org_mirror_value on makes zero Flagsmith requests" test ! -s "$CURL_LOG"

# off with remaining org -> keeps 1 without querying Flagsmith (must-PASS non-canonical)
CURL_LOG="$STUB_DIR/c_rem.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "22222222-2222-4222-8222-222222222222" credential-broker' _ "$DRIVER")"
assert "compute_org_mirror_value off with remaining org -> 1" is_equal "$val" "1"
assert "compute_org_mirror_value off with remaining org makes zero Flagsmith requests" test ! -s "$CURL_LOG"

# off with empty orgs and role-prd=true in prd -> keeps 1
CURL_LOG="$STUB_DIR/c_role_prd_true.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_ROLE_PRD_DEV=false STUB_ROLE_PRD_PRD=true \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER")"
assert "compute_org_mirror_value off with empty orgs + role-prd=true (prd) -> 1" is_equal "$val" "1"

# off with empty orgs and role-prd=true in dev -> keeps 1
CURL_LOG="$STUB_DIR/c_role_dev_true.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_ROLE_PRD_DEV=true STUB_ROLE_PRD_PRD=false \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER")"
assert "compute_org_mirror_value off with empty orgs + role-prd=true (dev) -> 1" is_equal "$val" "1"

# off with empty orgs and env default_enabled=true -> keeps 1 (fail-closed)
CURL_LOG="$STUB_DIR/c_env_default.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_ROLE_PRD_DEV=false STUB_ROLE_PRD_PRD=false STUB_ENV_DEFAULT_ON=true \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER")"
assert "compute_org_mirror_value off with env default enabled=true -> 1" is_equal "$val" "1"

# off with empty orgs and role-prd=false in both envs -> clears to 0
CURL_LOG="$STUB_DIR/c_clear_false.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_ROLE_PRD_DEV=false STUB_ROLE_PRD_PRD=false \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER")"
assert "compute_org_mirror_value off with empty orgs + role-prd=false both envs -> 0" is_equal "$val" "0"

# off with empty orgs and role-prd=missing in dev, false in prd -> clears to 0
CURL_LOG="$STUB_DIR/c_clear_missing.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_ROLE_PRD_DEV=missing STUB_ROLE_PRD_PRD=false \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER")"
assert "compute_org_mirror_value off with empty orgs + role-prd missing/false -> 0" is_equal "$val" "0"

# off with empty orgs and Flagsmith read failure -> fails closed to 1
CURL_LOG="$STUB_DIR/c_failclosed_err.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_FS_FAIL=1 \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER" 2>/dev/null)"
assert "compute_org_mirror_value off fails closed to 1 on Flagsmith API error" is_equal "$val" "1"

# off with empty orgs and malformed JSON -> fails closed to 1
CURL_LOG="$STUB_DIR/c_failclosed_json.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_FS_BADJSON=1 \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER" 2>/dev/null)"
assert "compute_org_mirror_value off fails closed to 1 on malformed Flagsmith JSON" is_equal "$val" "1"

# off with empty orgs and missing live version -> fails closed to 1 (must not collapse into missing!)
CURL_LOG="$STUB_DIR/c_failclosed_nover.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_FS_NO_LIVE_VER=1 \
  bash -c 'set -euo pipefail; source "$1"; compute_org_mirror_value off "" credential-broker' _ "$DRIVER" 2>/dev/null)"
assert "compute_org_mirror_value off fails closed to 1 when live version is unreadable" is_equal "$val" "1"

# --- 5b. compute_role_prd_off_mirror_value matrix (symmetric role=prd off protection) ---
ORG_A="11111111-1111-4111-8111-111111111111"
CURL_LOG="$STUB_DIR/c_rpo_active.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_CUR_ORGS="$ORG_A" \
  bash -c 'set -euo pipefail; source "$1"; compute_role_prd_off_mirror_value credential-broker' _ "$DRIVER")"
assert "role=prd off keeps mirror=1 while credential-broker-orgs has an active org" is_equal "$val" "1"

CURL_LOG="$STUB_DIR/c_rpo_empty.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_CUR_ORGS="" \
  bash -c 'set -euo pipefail; source "$1"; compute_role_prd_off_mirror_value credential-broker' _ "$DRIVER")"
assert "role=prd off clears mirror=0 when credential-broker-orgs is empty" is_equal "$val" "0"

CURL_LOG="$STUB_DIR/c_rpo_absent.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_ORGS_SEG_ABSENT=1 \
  bash -c 'set -euo pipefail; source "$1"; compute_role_prd_off_mirror_value credential-broker' _ "$DRIVER")"
assert "role=prd off clears mirror=0 when credential-broker-orgs segment is absent" is_equal "$val" "0"

CURL_LOG="$STUB_DIR/c_rpo_err.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_FS_FAIL=1 \
  bash -c 'set -euo pipefail; source "$1"; compute_role_prd_off_mirror_value credential-broker' _ "$DRIVER" 2>/dev/null)"
assert "role=prd off fails closed to mirror=1 on Flagsmith API error" is_equal "$val" "1"

CURL_LOG="$STUB_DIR/c_rpo_badjson.log"
val="$(PATH="$STUB_DIR:$PATH" CURL_LOG="$CURL_LOG" STUB_FS_BADJSON=1 \
  bash -c 'set -euo pipefail; source "$1"; compute_role_prd_off_mirror_value credential-broker' _ "$DRIVER" 2>/dev/null)"
assert "role=prd off fails closed to mirror=1 on malformed Flagsmith JSON" is_equal "$val" "1"

# --- 6. Structural guard & ordering pins on BOTH --org and role=prd branches (Guard 3 Mutations #1 & #4) ---
org_branch_ok() {
  python3 - "$FLIP" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
start = next(i for i, l in enumerate(lines) if 'SEG_NAME="${FLAG}-orgs"' in l)
end = next(i for i in range(start + 1, len(lines)) if lines[i] == "fi")
body = [(i, l) for i, l in enumerate(lines[start:end], start) if not l.lstrip().startswith("#")]
def first(pat, after=-1):
    for i, l in body:
        if i > after and re.search(pat, l):
            return i
    return -1
i_gate = first(r'\bgate_or_confirm\b')
i_key_guard = first(r'^\s*if is_org_mirror_flag "\$FLAG" && \[\[ "\$VALUE" == "on" \]\]; then$', i_gate)
i_key = first(r'\bverify_prd_flagsmith_key_present\b', i_key_guard)
i_audit = first(r'\baudit_append\b', i_key)
i_mir_on_guard = first(r'^\s*if is_org_mirror_flag "\$FLAG" && \[\[ "\$VALUE" == "on" \]\]; then$', i_audit)
i_mir_on = first(r'\bapply_org_doppler_mirror\s+"1"', i_mir_on_guard)
i_prov = first(r'\bprovision_feature_segment\b', i_mir_on)
i_put = first(r'-X PUT\b', i_prov)
i_eval = first(r'\beval_until\b', i_put)
i_mir_off_guard = first(r'^\s*if is_org_mirror_flag "\$FLAG" && \[\[ "\$VALUE" == "off" \]\]; then$', i_eval)
i_resp_parse = first(r'POST_ORGS=\$\(printf .* "\$RESP"', i_mir_off_guard)
i_comp = first(r'TARGET_MIRROR=\$\(compute_org_mirror_value\b', i_resp_parse)
i_mir_off = first(r'\bapply_org_doppler_mirror\s+"\$TARGET_MIRROR"', i_comp)
order = [i_gate, i_key_guard, i_key, i_audit, i_mir_on_guard, i_mir_on, i_prov, i_put, i_eval, i_mir_off_guard, i_resp_parse, i_comp, i_mir_off]
if any(x < 0 for x in order) or order != sorted(order):
    print(f"invalid --org guard/order: {order}", file=sys.stderr)
    sys.exit(1)
PY
}
assert "flip.sh --org branch encloses key-check (pre-audit) + mirror=1 (pre-PUT) and post-PUT RESP mirror under is_org_mirror_flag" org_branch_ok

role_branch_ok() {
  python3 - "$FLIP" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
start = next(i for i, l in enumerate(lines) if '# --- resolve ---' in l)
body = [(i, l) for i, l in enumerate(lines[start:], start) if not l.lstrip().startswith("#")]
def first(pat, after=-1):
    for i, l in body:
        if i > after and re.search(pat, l):
            return i
    return -1
i_gate = first(r'\bgate_or_confirm\b')
i_key_guard = first(r'^\s*if \[\[ "\$ROLE" == "prd" && "\$VALUE" == "on" \]\] && is_org_mirror_flag "\$FLAG"; then$', i_gate)
i_key = first(r'\bverify_prd_flagsmith_key_present\b', i_key_guard)
i_audit = first(r'\baudit_append\b', i_key)
i_mir_on_guard = first(r'^\s*if \[\[ "\$ROLE" == "prd" && "\$VALUE" == "on" \]\] && is_org_mirror_flag "\$FLAG"; then$', i_audit)
i_mir_on = first(r'\bapply_org_doppler_mirror\s+"1"', i_mir_on_guard)
i_flip = first(r'\bflip_segment_in_env\b', i_mir_on)
i_off_guard = first(r'^\s*if is_org_mirror_flag "\$FLAG"; then$', i_flip)
i_off_comp = first(r'DOPPLER_VAL=\$\(compute_role_prd_off_mirror_value "\$FLAG"\)', i_off_guard)
i_off_mir = first(r'\bapply_org_doppler_mirror "\$DOPPLER_VAL"', i_off_comp)
order = [i_gate, i_key_guard, i_key, i_audit, i_mir_on_guard, i_mir_on, i_flip, i_off_guard, i_off_comp, i_off_mir]
if any(x < 0 for x in order) or order != sorted(order):
    print(f"invalid role=prd guard/order: {order}", file=sys.stderr)
    sys.exit(1)
PY
}
assert "flip.sh role=prd branch runs key-check (pre-audit) + mirror=1 (pre-Flagsmith) on 'on', and checks -orgs before clearing on 'off'" role_branch_ok

# --- 7. Real flip.sh CLI --dry-run tests (credential-broker vs non-opted-in byok-delegations) ---
DOPPLER_LOG="$STUB_DIR/d_dry_cb_on.log"; CURL_LOG="$STUB_DIR/c_dry_cb_on.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_dry1"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; dry_cb_on="$(PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" CURL_LOG="$CURL_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  bash "$FLIP" credential-broker prd on --org "$ORG_A" --dry-run 2>/dev/null)" || rc=$?
assert "flip.sh credential-broker --org on --dry-run exits 0" is_equal "$rc" 0
assert "credential-broker --org on --dry-run prints planned Doppler mirror =1" contains "$dry_cb_on" "FLAG_CREDENTIAL_BROKER=1"
assert "credential-broker --org on --dry-run performs zero doppler writes" not_contains "$(cat "$DOPPLER_LOG")" "set "
assert "credential-broker --org on --dry-run performs zero Flagsmith writes" not_contains "$(cat "$CURL_LOG")" "POST "

DOPPLER_LOG="$STUB_DIR/d_dry_cb_off.log"; CURL_LOG="$STUB_DIR/c_dry_cb_off.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_dry2"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; dry_cb_off="$(PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" CURL_LOG="$CURL_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_CUR_ORGS="$ORG_A" STUB_ROLE_PRD_DEV=false STUB_ROLE_PRD_PRD=false \
  bash "$FLIP" credential-broker prd off --org "$ORG_A" --dry-run 2>/dev/null)" || rc=$?
assert "flip.sh credential-broker --org off --dry-run exits 0" is_equal "$rc" 0
assert "credential-broker --org off --dry-run prints planned Doppler mirror =0 when last org removed and role-prd off" contains "$dry_cb_off" "FLAG_CREDENTIAL_BROKER=0"
assert "credential-broker --org off --dry-run prints post-PUT mirror order" contains "$dry_cb_off" "eval-verify, then mirror FLAG_CREDENTIAL_BROKER=0"
assert "credential-broker --org off --dry-run performs zero doppler writes" not_contains "$(cat "$DOPPLER_LOG")" "set "

# role=prd off --dry-run with active org remaining -> preview stays FLAG_CREDENTIAL_BROKER=1
DOPPLER_LOG="$STUB_DIR/d_dry_role_off.log"; CURL_LOG="$STUB_DIR/c_dry_role_off.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_dry_r"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; dry_role_off="$(PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" CURL_LOG="$CURL_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  STUB_CUR_ORGS="$ORG_A" \
  bash "$FLIP" credential-broker prd off --dry-run 2>/dev/null)" || rc=$?
assert "flip.sh credential-broker prd off --dry-run exits 0" is_equal "$rc" 0
assert "credential-broker prd off --dry-run keeps FLAG_CREDENTIAL_BROKER=1 when pilot org remains" contains "$dry_role_off" "FLAG_CREDENTIAL_BROKER=1"

DOPPLER_LOG="$STUB_DIR/d_dry_byok.log"; CURL_LOG="$STUB_DIR/c_dry_byok.log"; DOPPLER_STORE_DIR="$STUB_DIR/store_dry3"; mkdir -p "$DOPPLER_STORE_DIR"
rc=0; dry_byok="$(PATH="$STUB_DIR:$PATH" DOPPLER_LOG="$DOPPLER_LOG" CURL_LOG="$CURL_LOG" DOPPLER_STORE_DIR="$DOPPLER_STORE_DIR" \
  bash "$FLIP" byok-delegations prd on --org "$ORG_A" --dry-run 2>/dev/null)" || rc=$?
assert "flip.sh byok-delegations --org on --dry-run exits 0" is_equal "$rc" 0
assert "byok-delegations --org on --dry-run prints NO Doppler mirror" not_contains "$dry_byok" "FLAG_BYOK_DELEGATIONS"
assert "byok-delegations --org on --dry-run performs zero doppler writes" not_contains "$(cat "$DOPPLER_LOG")" "set "

# Anti-vacuity floor (ADR-193: reported without assert helper; keep equal to actual check count).
MIN_CHECKS=63
if [[ "$checks" -lt "$MIN_CHECKS" ]]; then
  printf 'flip-credential-broker-org-mirror: FAIL — only %d assertions ran (anti-vacuity floor %d)\n' "$checks" "$MIN_CHECKS" >&2
  exit 1
fi
if (( fail != 0 )); then
  printf 'flip-credential-broker-org-mirror: FAILED (%d checks)\n' "$checks" >&2
  exit 1
fi
printf 'flip-credential-broker-org-mirror: %d checks passed\n' "$checks"
