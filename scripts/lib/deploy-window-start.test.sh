#!/usr/bin/env bash
# Offline fixture tests for scripts/lib/deploy-window-start.sh.
# Stubs deploy-arm.sh and gh; nothing leaves the machine.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$SCRIPT_DIR" in
  ""|/|//|/.) echo "FATAL: bad SCRIPT_DIR: $SCRIPT_DIR" >&2; exit 2 ;;
  /*) : ;;
  *) echo "FATAL: relative SCRIPT_DIR: $SCRIPT_DIR" >&2; exit 2 ;;
esac

LIB="$SCRIPT_DIR/deploy-window-start.sh"
[[ -f "$LIB" ]] || { echo "FATAL: library not found at $LIB" >&2; exit 2; }

SCRATCH="$(mktemp -d -t dws-test.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
[[ "$SCRATCH" == /* && -d "$SCRATCH" && ! -L "$SCRATCH" ]] || { echo "FATAL: bad SCRATCH: $SCRATCH" >&2; exit 2; }
trap 'rm -rf -- "$SCRATCH"' EXIT

mkdir -p "$SCRATCH/bin"

cat > "$SCRATCH/deploy-arm.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == "find" ]] || { echo "unexpected subcommand: $1" >&2; exit 91; }
sha="$2"
if [[ -n "${STUB_ARM_SHA_LOG:-}" ]]; then
  printf '%s\n' "$sha" > "$STUB_ARM_SHA_LOG"
fi
if [[ ! "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "ARM=none REASON=error CAUSE=bad_input"
  exit 2
fi
if [[ -n "${STUB_ARM_STDERR:-}" ]]; then
  printf '%s\n' "$STUB_ARM_STDERR" >&2
fi
printf '%s\n' "${STUB_ARM_OUT:-ARM=52587683786 DEPLOYED_SHA=$sha MATCH=exact DEPLOY=success CI=success}"
exit "${STUB_ARM_RC:-0}"
EOF
chmod +x "$SCRATCH/deploy-arm.sh"

cat > "$SCRATCH/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" != "api" ]]; then
  echo "unexpected gh command: $*" >&2
  exit 92
fi
for arg in "$@"; do
  case "$arg" in
    --arg|--argjson|--raw-field)
      echo "forbidden gh arg: $arg" >&2
      exit 93
      ;;
  esac
done
url="${*: -1}"
case "$url" in
  repos/*/actions/runs/*/jobs*)
    if [[ "${STUB_GH_JOBS_RC:-0}" -ne 0 ]]; then
      echo "${STUB_GH_JOBS_ERR:-gh api jobs failed}" >&2
      exit "${STUB_GH_JOBS_RC}"
    fi
    printf '%s\n' "${STUB_GH_JOBS_JSON:-}"
    ;;
  repos/*/actions/runs/*)
    if [[ "${STUB_GH_RUN_RC:-0}" -ne 0 ]]; then
      echo "${STUB_GH_RUN_ERR:-gh api run failed}" >&2
      exit "${STUB_GH_RUN_RC}"
    fi
    printf '%s\n' "${STUB_GH_RUN_JSON:-}"
    ;;
  *)
    echo "unexpected gh api url: $url" >&2
    exit 94
    ;;
esac
EOF
chmod +x "$SCRATCH/bin/gh"

SHA_LOWER="e4d0d790a68fef2f451419944a780c4c27070696"
SHA_UPPER="E4D0D790A68FEF2F451419944A780C4C27070696"

# Two paginated pages with multiple verify-peer-deploy attempts; highest numeric id (10002) wins.
JOBS_HAPPY='[
  {"jobs":[
    {"id":1000,"name":"deploy","status":"completed","conclusion":"success","completed_at":"2026-12-29T18:55:00Z"},
    {"id":9999,"name":"verify-peer-deploy","status":"completed","conclusion":"failure","completed_at":"2026-12-29T19:00:00Z"}
  ]},
  {"jobs":[
    {"id":10002,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":"2026-12-29T19:07:29Z"}
  ]}
]'
EXPECTED_EPOCH="1798571249"

PASS=0
FAIL=0

record_pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
record_fail() { echo "  FAIL: $1 ($2)"; FAIL=$((FAIL + 1)); }

# run_cli <label> <want_rc> <want_stdout> <sha> [ENV=VAL...]
run_cli() {
  local label="$1" want_rc="$2" want_out="$3" sha="$4"
  shift 4
  local out="" rc=0
  out="$(env PATH="$SCRATCH/bin:$PATH" DEPLOY_ARM_SH="$SCRATCH/deploy-arm.sh" \
    GH_TOKEN="ghs_fixture_token" STUB_GH_JOBS_JSON="$JOBS_HAPPY" "$@" \
    bash "$LIB" "$sha" 2>"$SCRATCH/last.err")" || rc=$?
  if [[ "$rc" -eq "$want_rc" && "$out" == "$want_out" ]]; then
    record_pass "$label"
  else
    record_fail "$label" "want rc=$want_rc out='$want_out', got rc=$rc out='$out' err='$(cat "$SCRATCH/last.err")'"
  fi
}

echo "deploy-window-start.sh:"

# 1. Happy path: multiple attempts across pages, picks max_by(.id | tonumber) (10002 > 9999)
run_cli "happy path picks highest numeric verify-peer-deploy id across pages" 0 "$EXPECTED_EPOCH" "$SHA_LOWER"

# 2. Fractional seconds in completed_at are parsed cleanly
JOBS_FRAC='[{"jobs":[{"id":200,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":"2026-12-29T19:07:29.456Z"}]}]'
run_cli "fractional seconds in completed_at parse to integer epoch" 0 "$EXPECTED_EPOCH" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_FRAC"

# 3. Uppercase SHA normalization (asserts deploy-arm.sh receives lowercase 40-hex)
rm -f "$SCRATCH/sha.seen"
run_cli "uppercase SHA normalized to lowercase for deploy-arm.sh" 0 "$EXPECTED_EPOCH" "$SHA_UPPER" \
  STUB_ARM_SHA_LOG="$SCRATCH/sha.seen"
seen_sha="$(cat "$SCRATCH/sha.seen" 2>/dev/null || true)"
if [[ "$seen_sha" == "$SHA_LOWER" ]]; then
  record_pass "deploy-arm.sh received lowercase SHA ($seen_sha)"
else
  record_fail "deploy-arm.sh received lowercase SHA" "expected $SHA_LOWER, got '$seen_sha'"
fi

# 4. Pending cases -> rc 2, empty stdout
run_cli "deploy-arm.sh rc 4 (pending) -> rc 2" 2 "" "$SHA_LOWER" \
  STUB_ARM_RC=4 STUB_ARM_OUT="ARM=none REASON=arm_pending"

JOBS_IN_PROGRESS='[{"jobs":[{"id":300,"name":"verify-peer-deploy","status":"in_progress","conclusion":null,"completed_at":null}]}]'
run_cli "verify-peer-deploy in_progress -> rc 2" 2 "" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_IN_PROGRESS"

JOBS_ABSENT='[{"jobs":[{"id":100,"name":"deploy","status":"completed","conclusion":"success","completed_at":"2026-12-29T18:55:00Z"}]}]'
run_cli "verify-peer-deploy absent on in_progress run -> rc 2" 2 "" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_ABSENT" STUB_GH_RUN_JSON='{"status":"in_progress"}'

# 5. Failure cases -> rc 3, empty stdout
JOBS_FAILED='[{"jobs":[{"id":400,"name":"verify-peer-deploy","status":"completed","conclusion":"failure","completed_at":"2026-12-29T19:07:29Z"}]}]'
run_cli "verify-peer-deploy conclusion=failure -> rc 3" 3 "" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_FAILED"

run_cli "verify-peer-deploy absent on completed run -> rc 3" 3 "" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_ABSENT" STUB_GH_RUN_JSON='{"status":"completed"}'

run_cli "deploy-arm.sh DEPLOY=failure -> rc 3" 3 "" "$SHA_LOWER" \
  STUB_ARM_OUT="ARM=52587683786 DEPLOYED_SHA=$SHA_LOWER MATCH=exact DEPLOY=failure CI=success"

run_cli "deploy-arm.sh non-zero rc 3 -> rc 3" 3 "" "$SHA_LOWER" \
  STUB_ARM_RC=3 STUB_ARM_OUT="ARM=none REASON=no_candidate"

run_cli "deploy-arm.sh output missing ARM=<digits> -> rc 3" 3 "" "$SHA_LOWER" \
  STUB_ARM_OUT="ARM=none DEPLOY=success"

run_cli "invalid SHA (too short) -> rc 3" 3 "" "e4d0d79"
run_cli "invalid SHA (non-hex) -> rc 3" 3 "" "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz"

run_cli "missing GH_TOKEN -> rc 3" 3 "" "$SHA_LOWER" GH_TOKEN=""

JOBS_BAD_TS='[{"jobs":[{"id":500,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":"not-a-timestamp"}]}]'
run_cli "malformed completed_at -> rc 3" 3 "" "$SHA_LOWER" STUB_GH_JOBS_JSON="$JOBS_BAD_TS"

JOBS_EMPTY_TS='[{"jobs":[{"id":501,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":null}]}]'
run_cli "null completed_at -> rc 3" 3 "" "$SHA_LOWER" STUB_GH_JOBS_JSON="$JOBS_EMPTY_TS"

JOBS_OLD_TS='[{"jobs":[{"id":502,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":"2020-01-01T00:00:00Z"}]}]'
run_cli "epoch <= 1700000000 rejected -> rc 3" 3 "" "$SHA_LOWER" STUB_GH_JOBS_JSON="$JOBS_OLD_TS"

run_cli "gh api jobs failure -> rc 3" 3 "" "$SHA_LOWER" STUB_GH_JOBS_RC=1

run_cli "gh api run status failure when job absent -> rc 3" 3 "" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_ABSENT" STUB_GH_RUN_RC=1

# 6. CLI wrong arg count -> rc 3
arg_rc=0
env PATH="$SCRATCH/bin:$PATH" GH_TOKEN="ghs_fixture_token" bash "$LIB" >/dev/null 2>&1 || arg_rc=$?
if [[ "$arg_rc" -eq 3 ]]; then
  record_pass "CLI with 0 args exits 3"
else
  record_fail "CLI with 0 args exits 3" "got rc=$arg_rc"
fi

# 7. Xtrace refusal when GH_TOKEN is set -> rc 78 and no secret leak
xt_rc=0 xt_out=""
xt_out="$(env PATH="$SCRATCH/bin:$PATH" GH_TOKEN="ghs_SUPER_SECRET_MARKER" \
  bash -x "$LIB" "$SHA_LOWER" 2>&1)" || xt_rc=$?
if [[ "$xt_rc" -eq 78 && "$xt_out" != *"ghs_SUPER_SECRET_MARKER"* ]]; then
  record_pass "xtrace with GH_TOKEN set exits 78 without leaking token"
else
  record_fail "xtrace with GH_TOKEN set exits 78 without leaking token" "rc=$xt_rc"
fi

# 8. Xtrace when GH_TOKEN is unset is NOT refused with 78 (proceeds to rc 3 missing GH_TOKEN)
xt_unset_rc=0
env -u GH_TOKEN PATH="$SCRATCH/bin:$PATH" bash -x "$LIB" "$SHA_LOWER" >/dev/null 2>&1 || xt_unset_rc=$?
if [[ "$xt_unset_rc" -eq 3 ]]; then
  record_pass "xtrace with GH_TOKEN unset is not refused (exits 3 on missing token)"
else
  record_fail "xtrace with GH_TOKEN unset is not refused" "want rc=3, got rc=$xt_unset_rc"
fi

# 9. Sourced mode preserves caller's set +e and works across rc 0 / rc 2 / rc 3 without aborting caller
src_rc=0 src_out=""
src_out="$(env PATH="$SCRATCH/bin:$PATH" DEPLOY_ARM_SH="$SCRATCH/deploy-arm.sh" \
  GH_TOKEN="ghs_fixture_token" STUB_GH_JOBS_JSON="$JOBS_HAPPY" \
  bash -c '
    set +e
    source "$1"
    case "$-" in
      *e*) echo "ERR_SET_E_ENABLED"; exit 95 ;;
    esac
    e0="$(deploy_window_start_epoch "$2")"
    r0=$?
    STUB_ARM_RC=4 deploy_window_start_epoch "$2" >/dev/null 2>&1
    r2=$?
    deploy_window_start_epoch "bad" >/dev/null 2>&1
    r3=$?
    printf "ok:%s:%s:%s:%s\n" "$e0" "$r0" "$r2" "$r3"
  ' _ "$LIB" "$SHA_LOWER")" || src_rc=$?
if [[ "$src_rc" -eq 0 && "$src_out" == "ok:${EXPECTED_EPOCH}:0:2:3" ]]; then
  record_pass "sourced mode preserves caller set +e and returns 0/2/3 cleanly"
else
  record_fail "sourced mode preserves caller set +e and returns 0/2/3 cleanly" "rc=$src_rc out='$src_out'"
fi

# 10. Sourced mode under bash -x with GH_TOKEN set returns 78 without killing sourcing shell if guarded
src_xt_rc=0
env GH_TOKEN="ghs_SECRET_SOURCED" bash -c '
  set -x
  source "$1"
' _ "$LIB" >/dev/null 2>&1 || src_xt_rc=$?
if [[ "$src_xt_rc" -eq 78 ]]; then
  record_pass "sourced mode under xtrace with GH_TOKEN returns 78"
else
  record_fail "sourced mode under xtrace with GH_TOKEN returns 78" "got rc=$src_xt_rc"
fi

if [[ "$FAIL" -gt 0 ]]; then
  printf '%s passed, %s failed\n' "$PASS" "$FAIL" >&2
  exit 1
fi
# Anti-vacuity floor (ADR-193: direct printf + exit 1 outside helpers).
if [[ "$PASS" -lt 25 ]]; then
  printf '[FATAL] anti-vacuity floor: only %d check(s) passed, expected >= 25.\n' "$PASS" >&2
  exit 1
fi
printf '%s passed, 0 failed\n' "$PASS"
