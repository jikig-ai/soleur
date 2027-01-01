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

mkdir -p "$SCRATCH/bin" "$SCRATCH/outside"
: > "$SCRATCH/gh-refusals.log"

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
printf '%s\n' "${STUB_ARM_OUT-ARM=52587683786 DEPLOYED_SHA=$sha MATCH=exact DEPLOY=success CI=success}"
exit "${STUB_ARM_RC:-0}"
EOF
chmod +x "$SCRATCH/deploy-arm.sh"

cat > "$SCRATCH/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
refuse() {
  if [[ -n "${STUB_GH_REFUSAL_LOG:-}" ]]; then
    printf 'refused gh argv: %s\n' "$*" >> "$STUB_GH_REFUSAL_LOG"
  fi
  printf 'refused gh argv: %s\n' "$*" >&2
  exit 64
}
want_repo="${STUB_GH_EXPECT_REPO:-}"
if [[ -z "$want_repo" ]]; then
  want_repo='{owner}/{repo}'
fi
want_run_id="${STUB_GH_EXPECT_RUN_ID:-52587683786}"
want_jobs_url="repos/${want_repo}/actions/runs/${want_run_id}/jobs?per_page=100"
want_run_url="repos/${want_repo}/actions/runs/${want_run_id}"

if [[ $# -eq 4 && "$1" == "api" && "$2" == "--paginate" && "$3" == "--slurp" && "$4" == "$want_jobs_url" ]]; then
  if [[ "${STUB_GH_JOBS_RC:-0}" -ne 0 ]]; then
    echo "${STUB_GH_JOBS_ERR:-gh api jobs failed}" >&2
    exit "${STUB_GH_JOBS_RC}"
  fi
  if [[ -n "${STUB_GH_JOBS_STDERR:-}" ]]; then
    printf '%s\n' "$STUB_GH_JOBS_STDERR" >&2
  fi
  printf '%s\n' "${STUB_GH_JOBS_JSON:-}"
elif [[ $# -eq 2 && "$1" == "api" && "$2" == "$want_run_url" ]]; then
  if [[ "${STUB_GH_RUN_RC:-0}" -ne 0 ]]; then
    echo "${STUB_GH_RUN_ERR:-gh api run failed}" >&2
    exit "${STUB_GH_RUN_RC}"
  fi
  if [[ -n "${STUB_GH_RUN_STDERR:-}" ]]; then
    printf '%s\n' "$STUB_GH_RUN_STDERR" >&2
  fi
  printf '%s\n' "${STUB_GH_RUN_JSON:-}"
else
  refuse "$@"
fi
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

# run_cli <label> <want_rc> <want_stdout> <want_err> <sha> [ENV=VAL...]
run_cli() {
  local label="$1" want_rc="$2" want_out="$3" want_err="$4" sha="$5"
  shift 5
  if [[ "$want_rc" -ne 0 && -z "$want_err" ]]; then
    record_fail "$label" "test bug: non-zero want_rc=$want_rc requires non-empty want_err"
    return
  fi
  local out="" err="" rc=0
  out="$(env PATH="$SCRATCH/bin:$PATH" DEPLOY_ARM_SH="$SCRATCH/deploy-arm.sh" \
    GH_TOKEN="ghs_fixture_token" STUB_GH_JOBS_JSON="$JOBS_HAPPY" \
    STUB_GH_REFUSAL_LOG="$SCRATCH/gh-refusals.log" "$@" \
    bash "$LIB" "$sha" 2>"$SCRATCH/last.err")" || rc=$?
  err="$(cat "$SCRATCH/last.err")"
  local err_ok=0
  if [[ "$want_rc" -eq 0 ]]; then
    if [[ ( -z "$want_err" && -z "$err" ) || ( -n "$want_err" && "$err" == *"$want_err"* ) ]]; then
      err_ok=1
    fi
  else
    if [[ "$err" == *"$want_err"* ]]; then
      err_ok=1
    fi
  fi
  if [[ "$rc" -eq "$want_rc" && "$out" == "$want_out" && "$err_ok" -eq 1 ]]; then
    record_pass "$label"
  else
    record_fail "$label" "want rc=$want_rc out='$want_out' err*='$want_err', got rc=$rc out='$out' err='$err'"
  fi
}

echo "deploy-window-start.sh:"

# 1. Happy path: multiple attempts across pages, picks max_by(.id | tonumber) (10002 > 9999)
run_cli "happy path picks highest numeric verify-peer-deploy id across pages" 0 "$EXPECTED_EPOCH" "" "$SHA_LOWER"

# 2. Fractional seconds in completed_at are parsed cleanly
JOBS_FRAC='[{"jobs":[{"id":200,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":"2026-12-29T19:07:29.456Z"}]}]'
run_cli "fractional seconds in completed_at parse to integer epoch" 0 "$EXPECTED_EPOCH" "" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_FRAC"

# 3. Uppercase SHA normalization (asserts deploy-arm.sh receives lowercase 40-hex)
rm -f "$SCRATCH/sha.seen"
run_cli "uppercase SHA normalized to lowercase for deploy-arm.sh" 0 "$EXPECTED_EPOCH" "" "$SHA_UPPER" \
  STUB_ARM_SHA_LOG="$SCRATCH/sha.seen"
seen_sha="$(cat "$SCRATCH/sha.seen" 2>/dev/null || true)"
if [[ "$seen_sha" == "$SHA_LOWER" ]]; then
  record_pass "deploy-arm.sh received lowercase SHA ($seen_sha)"
else
  record_fail "deploy-arm.sh received lowercase SHA" "expected $SHA_LOWER, got '$seen_sha'"
fi

# 4. Pending cases -> rc 2, empty stdout
run_cli "deploy-arm.sh rc 4 (pending) -> rc 2" 2 "" "deploy still pending" "$SHA_LOWER" \
  STUB_ARM_RC=4 STUB_ARM_OUT="ARM=none REASON=arm_pending"

JOBS_IN_PROGRESS='[{"jobs":[{"id":300,"name":"verify-peer-deploy","status":"in_progress","conclusion":null,"completed_at":null}]}]'
run_cli "verify-peer-deploy in_progress -> rc 2" 2 "" "still running" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_IN_PROGRESS"

JOBS_ABSENT='[{"jobs":[{"id":100,"name":"deploy","status":"completed","conclusion":"success","completed_at":"2026-12-29T18:55:00Z"}]}]'
run_cli "verify-peer-deploy absent on in_progress run -> rc 2" 2 "" "not yet present" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_ABSENT" STUB_GH_RUN_JSON='{"status":"in_progress"}'

# 5. Failure cases -> rc 3, empty stdout
JOBS_FAILED='[{"jobs":[{"id":400,"name":"verify-peer-deploy","status":"completed","conclusion":"failure","completed_at":"2026-12-29T19:07:29Z"}]}]'
run_cli "verify-peer-deploy conclusion=failure -> rc 3" 3 "" "did not succeed" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_FAILED"

run_cli "verify-peer-deploy absent on completed run -> rc 3" 3 "" "absent on completed run" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_ABSENT" STUB_GH_RUN_JSON='{"status":"completed"}'

run_cli "verify-peer-deploy absent on unknown run status -> rc 3" 3 "" "unrecognized run status (unknown)" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_ABSENT" STUB_GH_RUN_JSON='{"status":"unknown"}'

JOBS_NULL_STATUS='[{"jobs":[{"id":301,"name":"verify-peer-deploy","status":null,"conclusion":null,"completed_at":null}]}]'
run_cli "verify-peer-deploy status=null -> rc 3" 3 "" "unrecognized verify-peer-deploy status (empty)" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_NULL_STATUS"

JOBS_UNKNOWN_STATUS='[{"jobs":[{"id":302,"name":"verify-peer-deploy","status":"unknown","conclusion":null,"completed_at":null}]}]'
run_cli "verify-peer-deploy status=unknown -> rc 3" 3 "" "unrecognized verify-peer-deploy status (unknown)" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_UNKNOWN_STATUS"

run_cli "deploy-arm.sh DEPLOY=failure -> rc 3" 3 "" "deploy did not succeed" "$SHA_LOWER" \
  STUB_ARM_OUT="ARM=52587683786 DEPLOYED_SHA=$SHA_LOWER MATCH=exact DEPLOY=failure CI=success"

run_cli "deploy-arm.sh non-zero rc 3 -> rc 3" 3 "" "deploy-arm.sh find failed" "$SHA_LOWER" \
  STUB_ARM_RC=3 STUB_ARM_OUT="ARM=none REASON=no_candidate"

run_cli "deploy-arm.sh output missing ARM=<digits> -> rc 3" 3 "" "missing ARM=<id>" "$SHA_LOWER" \
  STUB_ARM_OUT="ARM=none DEPLOY=success"

run_cli "deploy-arm.sh stderr cannot spoof ARM=/DEPLOY=success -> rc 3" 3 "" "missing ARM=<id>" "$SHA_LOWER" \
  STUB_ARM_OUT="" STUB_ARM_STDERR="ARM=999 DEPLOY=success"

run_cli "gh api stderr noise does not corrupt jobs JSON" 0 "$EXPECTED_EPOCH" "" "$SHA_LOWER" \
  STUB_GH_JOBS_STDERR="warning: rate limit header missing"

run_cli "invalid GH_REPO slug rejected -> rc 3" 3 "" "invalid GH_REPO slug" "$SHA_LOWER" \
  GH_REPO="../evil"

run_cli "invalid SHA (too short) -> rc 3" 3 "" "invalid commit SHA" "e4d0d79"
run_cli "invalid SHA (non-hex) -> rc 3" 3 "" "invalid commit SHA" "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz"

run_cli "missing GH_TOKEN -> rc 3" 3 "" "GH_TOKEN is not set" "$SHA_LOWER" GH_TOKEN=""

JOBS_BAD_TS='[{"jobs":[{"id":500,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":"not-a-timestamp"}]}]'
run_cli "malformed completed_at -> rc 3" 3 "" "invalid completed_at" "$SHA_LOWER" STUB_GH_JOBS_JSON="$JOBS_BAD_TS"

JOBS_EMPTY_TS='[{"jobs":[{"id":501,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":null}]}]'
run_cli "null completed_at -> rc 3" 3 "" "invalid completed_at" "$SHA_LOWER" STUB_GH_JOBS_JSON="$JOBS_EMPTY_TS"

JOBS_OLD_TS='[{"jobs":[{"id":502,"name":"verify-peer-deploy","status":"completed","conclusion":"success","completed_at":"2020-01-01T00:00:00Z"}]}]'
run_cli "epoch <= 1700000000 rejected -> rc 3" 3 "" "invalid completed_at" "$SHA_LOWER" STUB_GH_JOBS_JSON="$JOBS_OLD_TS"

run_cli "gh api jobs failure -> rc 3" 3 "" "gh api jobs query failed" "$SHA_LOWER" STUB_GH_JOBS_RC=1

run_cli "gh api run status failure when job absent -> rc 3" 3 "" "run status query failed" "$SHA_LOWER" \
  STUB_GH_JOBS_JSON="$JOBS_ABSENT" STUB_GH_RUN_RC=1

run_cli "custom valid GH_REPO slug -> rc 0" 0 "$EXPECTED_EPOCH" "" "$SHA_LOWER" \
  GH_REPO="acme/widgets" STUB_GH_EXPECT_REPO="acme/widgets"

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
  STUB_GH_REFUSAL_LOG="$SCRATCH/gh-refusals.log" \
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

# 10. Sourced mode under bash -x with GH_TOKEN set returns 78 without leaking token
src_xt_rc=0 src_xt_out=""
src_xt_out="$(env GH_TOKEN="ghs_SECRET_SOURCED" bash -c '
  set -x
  source "$1"
' _ "$LIB" 2>&1)" || src_xt_rc=$?
if [[ "$src_xt_rc" -eq 78 && "$src_xt_out" != *"ghs_SECRET_SOURCED"* ]]; then
  record_pass "sourced mode under xtrace with GH_TOKEN returns 78 without leaking token"
else
  record_fail "sourced mode under xtrace with GH_TOKEN returns 78 without leaking token" "got rc=$src_xt_rc"
fi

# 11. Post-source set -x with GH_TOKEN set returns 78 without leaking token
post_xt_rc=0 post_xt_out=""
post_xt_out="$(env PATH="$SCRATCH/bin:$PATH" DEPLOY_ARM_SH="$SCRATCH/deploy-arm.sh" \
  GH_TOKEN="ghs_LEAK_ME" STUB_GH_JOBS_JSON="$JOBS_HAPPY" \
  STUB_GH_REFUSAL_LOG="$SCRATCH/gh-refusals.log" \
  bash -c '
    source "$1"
    set -x
    deploy_window_start_epoch "$2"
  ' _ "$LIB" "$SHA_LOWER" 2>&1)" || post_xt_rc=$?
if [[ "$post_xt_rc" -eq 78 && "$post_xt_out" != *"ghs_LEAK_ME"* ]]; then
  record_pass "post-source set -x with GH_TOKEN returns 78 without leaking token"
else
  record_fail "post-source set -x with GH_TOKEN returns 78 without leaking token" "got rc=$post_xt_rc"
fi

# 12. Invoking from outside REPO_ROOT (including relative DEPLOY_ARM_SH) succeeds
out_cwd_rc=0 out_cwd_out=""
out_cwd_out="$(cd "$SCRATCH/outside" && env PATH="$SCRATCH/bin:$PATH" \
  DEPLOY_ARM_SH="../deploy-arm.sh" GH_TOKEN="ghs_fixture_token" \
  STUB_GH_JOBS_JSON="$JOBS_HAPPY" STUB_GH_REFUSAL_LOG="$SCRATCH/gh-refusals.log" \
  bash "$LIB" "$SHA_LOWER" 2>"$SCRATCH/last.err")" || out_cwd_rc=$?
if [[ "$out_cwd_rc" -eq 0 && "$out_cwd_out" == "$EXPECTED_EPOCH" ]]; then
  record_pass "invoking from outside repo root with relative DEPLOY_ARM_SH succeeds"
else
  record_fail "invoking from outside repo root with relative DEPLOY_ARM_SH succeeds" "rc=$out_cwd_rc out='$out_cwd_out' err='$(cat "$SCRATCH/last.err")'"
fi

# 13. Stub gh refusal log must remain empty (every gh invocation matched exact modeled argv)
if [[ ! -s "$SCRATCH/gh-refusals.log" ]]; then
  record_pass "stub gh refusal log is empty"
else
  record_fail "stub gh refusal log is empty" "$(cat "$SCRATCH/gh-refusals.log")"
fi

if [[ "$FAIL" -gt 0 ]]; then
  printf '%s passed, %s failed\n' "$PASS" "$FAIL" >&2
  exit 1
fi
# Anti-vacuity floor (ADR-193: direct printf + exit 1 outside helpers).
if [[ "$PASS" -lt 35 ]]; then
  printf '[FATAL] anti-vacuity floor: only %d check(s) passed, expected >= 35.\n' "$PASS" >&2
  exit 1
fi
printf '%s passed, 0 failed\n' "$PASS"
