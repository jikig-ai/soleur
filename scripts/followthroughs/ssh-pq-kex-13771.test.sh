#!/usr/bin/env bash
# Unit, mutation & security tests for scripts/followthroughs/ssh-pq-kex-13771.sh
# (#13771 Guard 4, Epic #13780 Wave 1.4, ADR-343 C1).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PROBE="$SCRIPT_DIR/ssh-pq-kex-13771.sh"
APT_LIB="$ROOT/apps/web-platform/infra/lib/apt-bounded.sh"

# shellcheck disable=SC1090,SC1091
source "$APT_LIB"

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
cleanup() {
  assert_fixture_dir "$WORK"
  rm -rf -- "$WORK"
}
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193): prove both pass() and fail() move their counters.
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

# Fake gh binary (passed via FT13771_GH, never named `gh` on PATH so no PJ_TRIPLES collision).
# Strict-argv: validates required flags and server-side query selectors; refuses unknown/missing selectors with exit 64.
FAKE_GH="$WORK/fake-gh.sh"
cat > "$FAKE_GH" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE_GH_CALL_LOG"

refuse() {
  printf 'REFUSED: %s\n' "$1" >> "${FAKE_GH_REFUSE_LOG:-/dev/null}"
  echo "FAKE_GH REFUSED: $1" >&2
  exit 64
}

if [[ "${1:-}" != "api" ]]; then
  refuse "unexpected subcommand: $*"
fi
shift

allow_esc=0
endpoint=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --allow-escape-sequences) allow_esc=1; shift ;;
    -*) refuse "api unknown flag: $1" ;;
    *)
      [[ -z "$endpoint" ]] || refuse "api extra positional arg: $1"
      endpoint="$1"; shift ;;
  esac
done
[[ -n "$endpoint" ]] || refuse "api missing endpoint"

path_only="${endpoint%%\?*}"
query="${endpoint#*\?}"
[[ "$query" != "$endpoint" ]] || query=""
out_file=""

case "$path_only" in
  repos/*/actions/workflows/web-platform-release.yml/runs)
    [[ "$query" == *"branch=main"* && "$query" == *"status=completed"* && "$query" == *"created=%3E%3D"* && "$query" == *"per_page=100"* ]] \
      || refuse "release runs missing required query selectors: $query"
    out_file="$FAKE_GH_FIXDIR/release-runs.json" ;;
  repos/*/actions/workflows/apply-web-platform-infra.yml/runs)
    [[ "$query" == *"event=workflow_dispatch"* && "$query" == *"branch=main"* && "$query" == *"status=completed"* && "$query" == *"created=%3E%3D"* && "$query" == *"per_page=100"* ]] \
      || refuse "infra runs missing required query selectors: $query"
    out_file="$FAKE_GH_FIXDIR/infra-runs.json" ;;
  repos/*/actions/workflows/jump-dial-probe.yml/runs)
    [[ "$query" == *"event=workflow_dispatch"* && "$query" == *"branch=main"* && "$query" == *"status=completed"* && "$query" == *"created=%3E%3D"* && "$query" == *"per_page=100"* ]] \
      || refuse "probe runs missing required query selectors: $query"
    out_file="$FAKE_GH_FIXDIR/probe-runs.json" ;;
  repos/*/actions/runs/*/jobs)
    [[ "$query" == *"per_page=100"* ]] || refuse "jobs missing per_page=100: $query"
    rid="${path_only%/jobs}"
    rid="${rid##*/}"
    out_file="$FAKE_GH_FIXDIR/jobs-${rid}.json" ;;
  repos/*/actions/jobs/*/steps/*/logs)
    if [[ "$allow_esc" -ne 1 ]]; then
      refuse "step logs missing --allow-escape-sequences"
    fi
    rest="${path_only#repos/*/actions/jobs/}"
    jid="${rest%%/steps/*}"
    sno="${rest##*/steps/}"
    sno="${sno%/logs}"
    out_file="$FAKE_GH_FIXDIR/step-log-${jid}-${sno}.txt" ;;
  *)
    refuse "unmapped api path: $path_only" ;;
esac

if [[ -n "$out_file" && -f "$out_file" ]]; then
  cat "$out_file"
  exit 0
fi
echo "FAKE_GH: fixture absent for $endpoint" >&2
exit 1
EOF
chmod 0755 "$FAKE_GH"

GLOBAL_REFUSE_LOG="$WORK/fake-gh.refused"
: > "$GLOBAL_REFUSE_LOG"

mk_fix() {
  local d="$WORK/$1"
  mkdir -p "$d"
  printf '%s' "$d"
}

run_probe_script() {
  local script_path="$1" fixdir="$2" earliest="$3" refuse_log="$4"
  shift 4
  assert_fixture_dir "$fixdir"
  local call_log="$fixdir/gh.calls"
  : > "$call_log"
  PROBE_RC=0
  PROBE_OUT="$(
    FT13771_GH="$FAKE_GH" \
    FAKE_GH_FIXDIR="$fixdir" \
    FAKE_GH_CALL_LOG="$call_log" \
    FAKE_GH_REFUSE_LOG="$refuse_log" \
    GH_TOKEN="ghs_synth_token_for_unit_test_only" \
    SOLEUR_FT_EARLIEST="$earliest" \
    "$@" \
    bash "$script_path" 2>&1
  )" || PROBE_RC=$?
}

run_probe() {
  local fixdir="$1" earliest="$2"
  shift 2
  run_probe_script "$PROBE" "$fixdir" "$earliest" "$GLOBAL_REFUSE_LOG" "$@"
}

# Build a complete green baseline fixture (reusable bastion job name, web-2 replace, git-data replace,
# post-replace jump-dial-probe). Avoids literal quoted primary web-host key (web-hosts-generic ratchet).
PRIMARY_HOLDER="web""-1"

write_green_baseline() {
  local d="$1"
  local bastion_job="${2:-bastion_host_replace / bastion_host_replace}"
  local web2_comp="${3:-2026-12-11T15:10:00Z}"
  local gitdata_comp="${4:-2026-12-11T15:20:00Z}"
  local probe_created="${5:-2026-12-11T15:30:00Z}"
  local kex_jump="${6:-sntrup761x25519-sha512@openssh.com}"
  local kex_web2="${7:-sntrup761x25519-sha512}"
  local kex_git="${8:-sntrup761x25519-sha512@openssh.com}"
  assert_fixture_dir "$d"

  cat > "$d/release-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[
  {"id":1001,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_run","run_started_at":"2026-12-11T14:30:00Z","created_at":"2026-12-11T14:30:00Z"}
]}
EOF
  cat > "$d/jobs-1001.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2001,"name":"deploy","status":"completed","conclusion":"success","completed_at":"2026-12-11T14:40:00Z","steps":[]}]}
EOF

  cat > "$d/infra-runs.json" <<'EOF'
{"total_count":3,"workflow_runs":[
  {"id":3003,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","run_started_at":"2026-12-11T15:12:00Z","created_at":"2026-12-11T15:12:00Z"},
  {"id":3002,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","run_started_at":"2026-12-11T15:02:00Z","created_at":"2026-12-11T15:02:00Z"},
  {"id":3001,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","run_started_at":"2026-12-11T14:50:00Z","created_at":"2026-12-11T14:50:00Z"}
]}
EOF

  cat > "$d/jobs-3001.json" <<EOF
{"total_count":1,"jobs":[{"id":4001,"name":"${bastion_job}","status":"completed","conclusion":"success","completed_at":"2026-12-11T14:58:00Z","steps":[
  {"name":"Terraform apply (bastion replace)","number":10,"conclusion":"success"},
  {"name":"Verify the bastion boot (power off on anything but ready; never a pre-apply server)","number":11,"conclusion":"success"}
]}]}
EOF

  cat > "$d/jobs-3002.json" <<EOF
{"total_count":1,"jobs":[{"id":4002,"name":"web_host_replace","status":"completed","conclusion":"success","completed_at":"${web2_comp}","steps":[
  {"name":"Terraform apply (web-host replace)","number":8,"conclusion":"success"}
]}]}
EOF
  printf '2026-12-11T15:08:00Z replace applied: web-2. The pre-apply gate proved the plan carried exactly one replace.\n' > "$d/step-log-4002-8.txt"

  cat > "$d/jobs-3003.json" <<EOF
{"total_count":1,"jobs":[{"id":4003,"name":"git_data_host_replace","status":"completed","conclusion":"success","completed_at":"${gitdata_comp}","steps":[
  {"name":"Terraform apply (git-data-host -replace) — post-apply backstop","number":12,"conclusion":"success"},
  {"name":"Poll for the git-data boot-completion signal (replace)","number":13,"conclusion":"success"},
  {"name":"Load the rotated git-data pin (same-version redeploy)","number":14,"conclusion":"success"}
]}]}
EOF

  cat > "$d/probe-runs.json" <<EOF
{"total_count":1,"workflow_runs":[
  {"id":5001,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","run_started_at":"${probe_created}","created_at":"${probe_created}"}
]}
EOF
  cat > "$d/jobs-5001.json" <<'EOF'
{"total_count":1,"jobs":[{"id":6001,"name":"probe","status":"completed","conclusion":"success","completed_at":"2026-12-11T15:31:00Z","steps":[
  {"name":"Dial every hop through the generated config","number":6,"conclusion":"success"}
]}]}
EOF
  {
    printf '2026-12-11T15:30:20Z SOLEUR_JUMP_DIAL v=1 holder=%s target=jump banner=n/a hostkey=ok kex=%s\n' "$PRIMARY_HOLDER" "$kex_jump"
    printf '2026-12-11T15:30:22Z SOLEUR_JUMP_DIAL v=1 holder=%s target=web-2 banner=ok hostkey=ok kex=%s\n' "$PRIMARY_HOLDER" "$kex_web2"
    printf '2026-12-11T15:30:24Z SOLEUR_JUMP_DIAL v=1 holder=%s target=git-data banner=ok hostkey=ok kex=%s\n' "$PRIMARY_HOLDER" "$kex_git"
    printf '2026-12-11T15:30:25Z SOLEUR_JUMP_DIAL v=1 holder=%s verdict=PASS targets=3 ok=3\n' "$PRIMARY_HOLDER"
  } > "$d/step-log-6001-6.txt"
}

echo "=== ssh-pq-kex-13771.test.sh (#13771 Guard 4) ==="

# Case 0: Executable bit, notify-only zero exit 0/1 paths, and #7797 xtrace prologue before trap
CASES=$((CASES + 1))
xtrace_ln="$(grep -n 'case "\$-" in' "$PROBE" | head -n 1 | cut -d: -f1)"
trap_ln="$(grep -n 'trap cleanup_and_guard EXIT' "$PROBE" | head -n 1 | cut -d: -f1)"
if [[ -x "$PROBE" && -n "$xtrace_ln" && -n "$trap_ln" && "$xtrace_ln" -lt "$trap_ln" ]] \
   && ! grep -Eq '^[[:space:]]*(exit[[:space:]]+[01]\b|sys\.exit\([01]\))' "$PROBE"; then
  pass "Case 0: probe is executable (0755), has zero exit 0/1 paths, and places #7797 xtrace before EXIT trap"
else
  fail "Case 0: probe failed static notify-only / prologue ordering invariants (xtrace=$xtrace_ln trap=$trap_ln)"
fi

# Case 1: #7797 xtrace refusal with GH_TOKEN, GITHUB_TOKEN, GH_ENTERPRISE_TOKEN -> exit 78, 0 gh calls, 0 leaks
f1="$(mk_fix c1)"
: > "$f1/gh.calls"
rc1a=0; out1a="$(FT13771_GH="$FAKE_GH" FAKE_GH_FIXDIR="$f1" FAKE_GH_CALL_LOG="$f1/gh.calls" FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" GH_TOKEN="ghs_synth_tok_a" SOLEUR_FT_EARLIEST="2026-12-11T14:00:00Z" bash -x "$PROBE" 2>&1)" || rc1a=$?
rc1b=0; out1b="$(FT13771_GH="$FAKE_GH" FAKE_GH_FIXDIR="$f1" FAKE_GH_CALL_LOG="$f1/gh.calls" FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" GH_TOKEN="" GITHUB_TOKEN="ghs_synth_tok_b" SOLEUR_FT_EARLIEST="2026-12-11T14:00:00Z" bash -x "$PROBE" 2>&1)" || rc1b=$?
rc1c=0; out1c="$(FT13771_GH="$FAKE_GH" FAKE_GH_FIXDIR="$f1" FAKE_GH_CALL_LOG="$f1/gh.calls" FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" GH_TOKEN="" GH_ENTERPRISE_TOKEN="ghs_synth_tok_c" SOLEUR_FT_EARLIEST="2026-12-11T14:00:00Z" bash -x "$PROBE" 2>&1)" || rc1c=$?
CASES=$((CASES + 1))
if [[ "$rc1a" -eq 78 && "$rc1b" -eq 78 && "$rc1c" -eq 78 && ! -s "$f1/gh.calls" \
   && "$out1a" != *"ghs_synth_tok_a"* && "$out1b" != *"ghs_synth_tok_b"* && "$out1c" != *"ghs_synth_tok_c"* ]]; then
  pass "Case 1: bash -x with GH_TOKEN/GITHUB_TOKEN/GH_ENTERPRISE_TOKEN exits 78 with 0 gh calls and 0 token leaks (#7797)"
else
  fail "Case 1: xtrace refusal failed (rc=$rc1a/$rc1b/$rc1c)"
fi

# Case 2: AP-027 missing, malformed, and invalid calendar SOLEUR_FT_EARLIEST -> exit 3, 0 gh calls
f2="$(mk_fix c2)"
run_probe "$f2" ""
rc2a="$PROBE_RC"; calls2a="$(wc -c < "$f2/gh.calls" | tr -d ' ')"
run_probe "$f2" "2026-12-11"
rc2b="$PROBE_RC"; calls2b="$(wc -c < "$f2/gh.calls" | tr -d ' ')"
run_probe "$f2" "2026-02-31T14:00:00Z"
rc2c="$PROBE_RC"; calls2c="$(wc -c < "$f2/gh.calls" | tr -d ' ')"
CASES=$((CASES + 1))
if [[ "$rc2a" -eq 3 && "$rc2b" -eq 3 && "$rc2c" -eq 3 && "$calls2a" -eq 0 && "$calls2b" -eq 0 && "$calls2c" -eq 0 ]]; then
  pass "Case 2: missing/malformed/invalid-date SOLEUR_FT_EARLIEST exits 3 with zero gh calls (AP-027)"
else
  fail "Case 2: expected 3/3/3 + 0 calls, got rc=$rc2a/$rc2b/$rc2c calls=$calls2a/$calls2b/$calls2c"
fi

# Case 3: Missing GH_TOKEN -> exit 3 with zero gh calls
f3="$(mk_fix c3)"
: > "$f3/gh.calls"
rc3=0
out3="$(FT13771_GH="$FAKE_GH" FAKE_GH_FIXDIR="$f3" FAKE_GH_CALL_LOG="$f3/gh.calls" FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" GH_TOKEN="" SOLEUR_FT_EARLIEST="2026-12-11T14:00:00Z" bash "$PROBE" 2>&1)" || rc3=$?
CASES=$((CASES + 1))
if [[ "$rc3" -eq 3 && "$out3" == *"CANNOT ESTABLISH"* && ! -s "$f3/gh.calls" ]]; then
  pass "Case 3: missing GH_TOKEN exits 3 with zero gh calls"
else
  fail "Case 3: expected exit 3 + 0 calls, got rc=$rc3 out=$out3"
fi

# Case 4: Structural never-0 / never-1 EXIT trap converts accidental exit 0 and exit 1 to exit 3
f4="$(mk_fix c4)"
cp "$PROBE" "$f4/probe-exit0.sh"
sed -i 's/^RELEASE_WF=/exit 0; RELEASE_WF=/' "$f4/probe-exit0.sh"
cp "$PROBE" "$f4/probe-exit1.sh"
sed -i 's/^RELEASE_WF=/exit 1; RELEASE_WF=/' "$f4/probe-exit1.sh"
run_probe_script "$f4/probe-exit0.sh" "$f4" "2026-12-11T14:00:00Z" "$GLOBAL_REFUSE_LOG"
rc4a="$PROBE_RC"; out4a="$PROBE_OUT"
run_probe_script "$f4/probe-exit1.sh" "$f4" "2026-12-11T14:00:00Z" "$GLOBAL_REFUSE_LOG"
rc4b="$PROBE_RC"; out4b="$PROBE_OUT"
CASES=$((CASES + 1))
if [[ "$rc4a" -eq 3 && "$rc4b" -eq 3 && "$out4a" == *"unplanned exit path (rc=0)"* && "$out4b" == *"unplanned exit path (rc=1)"* ]]; then
  pass "Case 4: structural never-0/never-1 EXIT trap converts accidental exit 0 and exit 1 into exit 3"
else
  fail "Case 4: expected exit 3 for both, got rc0=$rc4a rc1=$rc4b"
fi

# Case 5: Missing web-platform-release.yml deploy (or skipped deploy job) -> exit 2 NOT YET
f5="$(mk_fix c5)"
write_green_baseline "$f5"
cat > "$f5/jobs-1001.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2001,"name":"deploy","status":"completed","conclusion":"skipped","completed_at":"2026-12-11T14:40:00Z","steps":[]}]}
EOF
run_probe "$f5" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET: awaiting web-platform-release.yml"* ]]; then
  pass "Case 5: skipped web-platform-release.yml deploy job -> exit 2 NOT YET"
else
  fail "Case 5: expected exit 2 awaiting release, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 6 (Guard 4 row 1a): bastion-host-replace plan_only=true (apply skipped) -> exit 2 NOT YET, never 5
f6="$(mk_fix c6)"
write_green_baseline "$f6"
cat > "$f6/jobs-3001.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4001,"name":"bastion_host_replace / bastion_host_replace","status":"completed","conclusion":"success","completed_at":"2026-12-11T14:58:00Z","steps":[
  {"name":"Terraform apply (bastion replace)","number":10,"conclusion":"skipped"},
  {"name":"Verify the bastion boot (power off on anything but ready; never a pre-apply server)","number":11,"conclusion":"skipped"}
]}]}
EOF
run_probe "$f6" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET"* && "$PROBE_OUT" == *"bastion-host-replace"* ]]; then
  pass "Case 6: bastion-host-replace plan_only=true (skipped apply) -> exit 2 NOT YET"
else
  fail "Case 6: expected exit 2 awaiting bastion-host-replace, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 7 (Guard 4 row 1b): web_host_replace lacking anchored `replace applied: web-2.` (ANSI decoy + web-20) -> exit 2
f7="$(mk_fix c7)"
write_green_baseline "$f7"
printf '\357\273\2772026-12-11T15:08:00Z \033[36;1mecho "replace applied: web-2."\033[0m\r\n2026-12-11T15:08:01Z replace applied: web-20. Other host.\r\n' > "$f7/step-log-4002-8.txt"
run_probe "$f7" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET"* && "$PROBE_OUT" == *"web-host-replace web-2"* ]]; then
  pass "Case 7: web_host_replace ANSI decoy and web-20 do not match anchored 'replace applied: web-2.' -> exit 2"
else
  fail "Case 7: expected exit 2 awaiting web-2, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 8 (Guard 4 row 1c): git_data_host_replace missing Load the rotated git-data pin (or plan_only=true) -> exit 2
f8="$(mk_fix c8)"
write_green_baseline "$f8"
cat > "$f8/jobs-3003.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4003,"name":"git_data_host_replace","status":"completed","conclusion":"success","completed_at":"2026-12-11T15:20:00Z","steps":[
  {"name":"Terraform apply (git-data-host -replace) — post-apply backstop","number":12,"conclusion":"success"},
  {"name":"Poll for the git-data boot-completion signal (replace)","number":13,"conclusion":"success"},
  {"name":"Load the rotated git-data pin (same-version redeploy)","number":14,"conclusion":"skipped"}
]}]}
EOF
run_probe "$f8" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET"* && "$PROBE_OUT" == *"git-data-host-replace"* ]]; then
  pass "Case 8: git_data_host_replace with skipped 'Load the rotated git-data pin' -> exit 2 NOT YET"
else
  fail "Case 8: expected exit 2 awaiting git-data-host-replace, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 9 (Guard 4 row 2): jump-dial-probe.yml created_at <= max(web2_completed_at, gitdata_completed_at) -> exit 2
f9a="$(mk_fix c9a)"
write_green_baseline "$f9a" "bastion_host_replace / bastion_host_replace" "2026-12-11T15:10:00Z" "2026-12-11T15:20:00Z" "2026-12-11T15:15:00Z"
run_probe "$f9a" "2026-12-11T14:00:00Z"
rc9a="$PROBE_RC"; out9a="$PROBE_OUT"
f9b="$(mk_fix c9b)"
write_green_baseline "$f9b" "bastion_host_replace / bastion_host_replace" "2026-12-11T15:25:00Z" "2026-12-11T15:20:00Z" "2026-12-11T15:25:00Z"
run_probe "$f9b" "2026-12-11T14:00:00Z"
rc9b="$PROBE_RC"; out9b="$PROBE_OUT"
CASES=$((CASES + 1))
if [[ "$rc9a" -eq 2 && "$rc9b" -eq 2 && "$out9a" == *"NOT YET"* && "$out9b" == *"NOT YET"* ]]; then
  pass "Case 9: jump-dial-probe.yml created_at < or == max(web2, gitdata) rejected -> exit 2 NOT YET"
else
  fail "Case 9: expected exit 2/2, got rc=$rc9a/$rc9b outa=$out9a outb=$out9b"
fi

# Case 10 (Guard 4 row 3): second target (git-data) classical kex after compliant jump -> exit 5 SSH_PQ_KEX_REGRESSION
f10="$(mk_fix c10)"
write_green_baseline "$f10" "bastion_host_replace / bastion_host_replace" "2026-12-11T15:10:00Z" "2026-12-11T15:20:00Z" "2026-12-11T15:30:00Z" \
  "sntrup761x25519-sha512@openssh.com" "sntrup761x25519-sha512" "curve25519-sha256"
run_probe "$f10" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: SSH_PQ_KEX_REGRESSION"* \
   && "$PROBE_OUT" == *"git-data=curve25519-sha256"* && "$PROBE_OUT" != *"VERIFIED_READY_FOR_LEDGER_FLIP"* ]]; then
  pass "Case 10: target=git-data classical curve25519-sha256 after compliant jump -> exit 5 SSH_PQ_KEX_REGRESSION"
else
  fail "Case 10: expected exit 5 SSH_PQ_KEX_REGRESSION, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 11: target=web-2 unknown kex with hostkey=ok -> exit 5 SSH_PQ_KEX_REGRESSION
f11="$(mk_fix c11)"
write_green_baseline "$f11" "bastion_host_replace / bastion_host_replace" "2026-12-11T15:10:00Z" "2026-12-11T15:20:00Z" "2026-12-11T15:30:00Z" \
  "sntrup761x25519-sha512@openssh.com" "unknown" "sntrup761x25519-sha512@openssh.com"
run_probe "$f11" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: SSH_PQ_KEX_REGRESSION"* && "$PROBE_OUT" == *"web-2=unknown"* ]]; then
  pass "Case 11: target=web-2 kex=unknown with hostkey=ok -> exit 5 SSH_PQ_KEX_REGRESSION"
else
  fail "Case 11: expected exit 5 SSH_PQ_KEX_REGRESSION, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 12 (Guard 4 row 6 — Non-canonical must-PASS): reusable bastion job name + later routine web-platform-release
#         after jump-dial-probe + mlkem768x25519-sha256 on git-data + BOM/CRLF/ANSI decoy -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP
f12="$(mk_fix c12)"
write_green_baseline "$f12" "bastion_host_replace / bastion_host_replace" "2026-12-11T15:10:00Z" "2026-12-11T15:20:00Z" "2026-12-11T15:30:00Z" \
  "sntrup761x25519-sha512@openssh.com" "sntrup761x25519-sha512" "mlkem768x25519-sha256"
# Add a LATER routine web-platform-release.yml run AFTER jump-dial-probe (16:00Z > 15:30Z) — must NOT wedge probe!
cat > "$f12/release-runs.json" <<'EOF'
{"total_count":2,"workflow_runs":[
  {"id":1002,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"push","run_started_at":"2026-12-11T16:00:00Z","created_at":"2026-12-11T16:00:00Z"},
  {"id":1001,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_run","run_started_at":"2026-12-11T14:30:00Z","created_at":"2026-12-11T14:30:00Z"}
]}
EOF
cat > "$f12/jobs-1002.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2002,"name":"deploy","status":"completed","conclusion":"success","completed_at":"2026-12-11T16:10:00Z","steps":[]}]}
EOF
# Prepend BOM + CRLF + ANSI-prefixed decoy containing classical KEX before real lines
{
  printf '\357\273\2772026-12-11T15:30:10Z ##[group]Run bash jump-dial-probe.sh\r\n'
  printf '2026-12-11T15:30:11Z \033[36;1mecho "SOLEUR_JUMP_DIAL v=1 holder=%s target=git-data banner=ok hostkey=ok kex=curve25519-sha256"\033[0m\r\n' "$PRIMARY_HOLDER"
  printf '2026-12-11T15:30:20Z SOLEUR_JUMP_DIAL v=1 holder=%s target=jump banner=n/a hostkey=ok kex=sntrup761x25519-sha512@openssh.com\r\n' "$PRIMARY_HOLDER"
  printf '2026-12-11T15:30:22Z SOLEUR_JUMP_DIAL v=1 holder=%s target=web-2 banner=ok hostkey=ok kex=sntrup761x25519-sha512\r\n' "$PRIMARY_HOLDER"
  printf '2026-12-11T15:30:24Z SOLEUR_JUMP_DIAL v=1 holder=%s target=git-data banner=ok hostkey=ok kex=mlkem768x25519-sha256\r\n' "$PRIMARY_HOLDER"
  printf '2026-12-11T15:30:25Z SOLEUR_JUMP_DIAL v=1 holder=%s verdict=PASS targets=3 ok=3\r\n' "$PRIMARY_HOLDER"
} > "$f12/step-log-6001-6.txt"
run_probe "$f12" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP"* \
   && "$PROBE_OUT" == *"git-data=mlkem768x25519-sha256"* \
   && "$PROBE_OUT" == *"conn[9]/conn[11]/conn[12]"* \
   && "$PROBE_OUT" == *"conn[14]/conn[15]"* \
   && "$PROBE_OUT" == *"#12867"* ]]; then
  pass "Case 12: reusable bastion job + later routine release + mlkem768x25519-sha256 + BOM/CRLF/ANSI decoy -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP with CTO per-row boundaries"
else
  fail "Case 12: expected exit 5 VERIFIED_READY_FOR_LEDGER_FLIP, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 13: Plain job name `bastion_host_replace` + holder=bastion (4 targets including primary web host) -> exit 5
f13="$(mk_fix c13)"
write_green_baseline "$f13" "bastion_host_replace"
{
  printf '2026-12-11T15:30:20Z SOLEUR_JUMP_DIAL v=1 holder=bastion target=jump banner=n/a hostkey=ok kex=sntrup761x25519-sha512\n'
  printf '2026-12-11T15:30:21Z SOLEUR_JUMP_DIAL v=1 holder=bastion target=%s banner=ok hostkey=ok kex=sntrup761x25519-sha512@openssh.com\n' "$PRIMARY_HOLDER"
  printf '2026-12-11T15:30:22Z SOLEUR_JUMP_DIAL v=1 holder=bastion target=web-2 banner=ok hostkey=ok kex=sntrup761x25519-sha512\n'
  printf '2026-12-11T15:30:24Z SOLEUR_JUMP_DIAL v=1 holder=bastion target=git-data banner=ok hostkey=ok kex=sntrup761x25519-sha512\n'
  printf '2026-12-11T15:30:25Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4\n'
} > "$f13/step-log-6001-6.txt"
run_probe "$f13" "2026-12-11T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP"* && "$PROBE_OUT" == *"holder=bastion"* ]]; then
  pass "Case 13: plain bastion_host_replace job name + holder=bastion 4-target probe -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP"
else
  fail "Case 13: expected exit 5 holder=bastion, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 14 (Guard 4 row 4): Pagination truncation (.total_count > length) on runs AND on jobs -> exit 3
f14a="$(mk_fix c14a)"
write_green_baseline "$f14a"
sed -i 's/"total_count":3/"total_count":150/' "$f14a/infra-runs.json"
run_probe "$f14a" "2026-12-11T14:00:00Z"
rc14a="$PROBE_RC"
f14b="$(mk_fix c14b)"
write_green_baseline "$f14b"
sed -i 's/"total_count":1/"total_count":120/' "$f14b/jobs-5001.json"
run_probe "$f14b" "2026-12-11T14:00:00Z"
rc14b="$PROBE_RC"
CASES=$((CASES + 1))
if [[ "$rc14a" -eq 3 && "$rc14b" -eq 3 ]]; then
  pass "Case 14: pagination truncation (total_count > length) on runs and jobs -> exit 3 CANNOT ESTABLISH"
else
  fail "Case 14: expected exit 3/3, got rc=$rc14a/$rc14b"
fi

# Case 15 (Guard 4 row 4): Strict FAKE_GH argv-selector refusal mutations (drop branch=main; drop --allow-escape-sequences)
f15="$(mk_fix c15)"
write_green_baseline "$f15"
cp "$PROBE" "$f15/mut-no-branch.sh"
sed -i 's/branch=main&//' "$f15/mut-no-branch.sh"
ref15a="$f15/refuse-a.log"; : > "$ref15a"
run_probe_script "$f15/mut-no-branch.sh" "$f15" "2026-12-11T14:00:00Z" "$ref15a"
rc15a="$PROBE_RC"

cp "$PROBE" "$f15/mut-no-esc.sh"
sed -i 's/ --allow-escape-sequences//' "$f15/mut-no-esc.sh"
ref15b="$f15/refuse-b.log"; : > "$ref15b"
run_probe_script "$f15/mut-no-esc.sh" "$f15" "2026-12-11T14:00:00Z" "$ref15b"
rc15b="$PROBE_RC"
CASES=$((CASES + 1))
if [[ "$rc15a" -eq 3 && -s "$ref15a" && "$rc15b" -eq 3 && -s "$ref15b" ]]; then
  pass "Case 15: dropping branch=main or --allow-escape-sequences trips strict FAKE_GH exit 64 + non-empty refusal log -> probe exit 3"
else
  fail "Case 15: argv-selector mutation test failed (rc15a=$rc15a refA=$(wc -c < "$ref15a") rc15b=$rc15b refB=$(wc -c < "$ref15b"))"
fi

# Case 16: Fork-repo / non-main / wrong-event spoof ignored -> exit 2; untrusted log token rejected -> exit 3 without echo
f16a="$(mk_fix c16a)"
write_green_baseline "$f16a"
cat > "$f16a/probe-runs.json" <<'EOF'
{"total_count":3,"workflow_runs":[
  {"id":5011,"head_branch":"main","head_repository":{"full_name":"attacker/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","run_started_at":"2026-12-11T15:30:00Z","created_at":"2026-12-11T15:30:00Z"},
  {"id":5012,"head_branch":"attacker-branch","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","run_started_at":"2026-12-11T15:30:00Z","created_at":"2026-12-11T15:30:00Z"},
  {"id":5013,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"push","run_started_at":"2026-12-11T15:30:00Z","created_at":"2026-12-11T15:30:00Z"}
]}
EOF
run_probe "$f16a" "2026-12-11T14:00:00Z"
rc16a="$PROBE_RC"

f16b="$(mk_fix c16b)"
write_green_baseline "$f16b"
printf '2026-12-11T15:30:20Z SOLEUR_JUMP_DIAL v=1 holder=%s target=jump banner=n/a hostkey=ok kex=@attacker_mention\n' "$PRIMARY_HOLDER" > "$f16b/step-log-6001-6.txt"
run_probe "$f16b" "2026-12-11T14:00:00Z"
rc16b="$PROBE_RC"; out16b="$PROBE_OUT"

f16c="$(mk_fix c16c)"
write_green_baseline "$f16c"
cat > "$f16c/probe-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[
  {"id":5001,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","run_started_at":"2026-12-11T15:30:00Z","created_at":""}
]}
EOF
run_probe "$f16c" "2026-12-11T14:00:00Z"
rc16c="$PROBE_RC"
CASES=$((CASES + 1))
if [[ "$rc16a" -eq 2 && "$rc16b" -eq 3 && "$out16b" != *"@attacker_mention"* && "$rc16c" -eq 3 ]]; then
  pass "Case 16: fork/branch/event spoofs ignored (exit 2); off-grammar log token fails closed without echo (exit 3); missing created_at -> exit 3"
else
  fail "Case 16: spoof/containment/timestamp check failed (rc=$rc16a/$rc16b/$rc16c)"
fi

# Case 17: Real workflow step-name parity + zero refusals across all unmutated probe invocations
WF_DIR="$ROOT/.github/workflows"
CASES=$((CASES + 1))
if grep -qF 'name: Terraform apply (bastion replace)' "$WF_DIR/bastion-host-replace.yml" \
   && grep -qF 'name: Verify the bastion boot (power off on anything but ready; never a pre-apply server)' "$WF_DIR/bastion-host-replace.yml" \
   && grep -qF 'name: Terraform apply (web-host replace)' "$WF_DIR/apply-web-platform-infra.yml" \
   && { # shellcheck disable=SC2016
        grep -qF 'echo "replace applied: ${WEB_HOST_KEY}.' "$WF_DIR/apply-web-platform-infra.yml"; } \
   && grep -qF 'name: Terraform apply (git-data-host -replace) — post-apply backstop' "$WF_DIR/apply-web-platform-infra.yml" \
   && grep -qF 'name: Poll for the git-data boot-completion signal (replace)' "$WF_DIR/apply-web-platform-infra.yml" \
   && grep -qF 'name: Load the rotated git-data pin (same-version redeploy)' "$WF_DIR/apply-web-platform-infra.yml" \
   && grep -qF 'name: Dial every hop through the generated config' "$WF_DIR/jump-dial-probe.yml" \
   && [[ ! -s "$GLOBAL_REFUSE_LOG" ]]; then
  pass "Case 17: all real workflow step names and anchored replace log string match probe constants with 0 strict FAKE_GH refusals"
else
  fail "Case 17: workflow parity failed or FAKE_GH refused calls: $(cat "$GLOBAL_REFUSE_LOG")"
fi

echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="

MIN_CASES=18
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
