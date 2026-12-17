#!/usr/bin/env bash
# Guard 5 behavioral + mutation suite for ci-deploy.sh Credential Broker & core-dump probes
# (#11637 / #13946: CTO-2 limb 2 broker_mirror_env_check and D2 core_dump_posture_probe).
# Auto-discovered by apps/web-platform/infra/run-registered-suites.sh.
#
# Covers:
#   - C1: broker_mirror_env_check dark posture (FLAG_CREDENTIAL_BROKER=0 -> status=ok)
#   - C2: broker_mirror_env_check misconfigured (FLAG_CREDENTIAL_BROKER=1 + empty key -> status=misconfigured,
#         logger -t soleur-deploy -p user.err, secret redaction, shell-injection inertness)
#   - C3: broker_mirror_env_check enabled with key (CRLF + comments -> status=ok, secret redaction)
#   - C4: broker_mirror_env_check docker --env-file last-entry-wins, whitespace trim, unset & other
#   - C5: broker_mirror_env_check fail-open when logger exits non-zero under set -euo pipefail
#   - C6: core_dump_posture_probe clean posture (Max core file size 0 0 + core_pattern=core -> status=ok, strict argv)
#   - C7: core_dump_posture_probe warn posture (1048576 unlimited + piped core_pattern -> status=warn, raw text redacted)
#   - C8: core_dump_posture_probe zero limits + piped core_pattern -> status=warn (second-member discrimination)
#   - C9: core_dump_posture_probe docker exec timeout/missing file -> unknown + ADR-323 metachar/64-hex sanitization
#   - C10: Static call-site invariants in web-platform) arm + || true removal mutation RED checks
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/ci-deploy.sh"
APT_LIB="$SCRIPT_DIR/lib/apt-bounded.sh"

# shellcheck source=apps/web-platform/infra/lib/apt-bounded.sh
source "$APT_LIB"

WORK="$(mktemp -d "${TMPDIR}/ci-deploy-broker-probes.XXXXXXXX")"
assert_fixture_dir "$WORK"
cleanup() {
  assert_fixture_dir "$WORK"
  rm -rf "$WORK"
}
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0

pass() { printf '  pass: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s\n' "$1"; FAIL=$((FAIL + 1)); }

# Instrument self-test (ADR-193): prove both pass and fail counters actually move.
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

extract_fn() { # <script> <fn_name>
  awk -v fn="$2" '$0 ~ "^" fn "\\(\\) \\{$" { f=1 } f { print } f && /^}$/ { exit }' "$1"
}

make_stub_env() { # <subname>
  local d="$WORK/$1"
  assert_fixture_dir "$d"
  mkdir -p "$d/bin"
  printf '%s' "$d"
}

write_logger_stub() { # <dir>
  local d="$1" rel
  [[ "$d" == "$WORK/"* ]] || { echo "FATAL: workdir outside WORK: '$d'" >&2; return 2; }
  rel="${d#"$WORK/"}"
  cat > "$WORK/$rel/bin/logger" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
EOF
  chmod 755 "$WORK/$rel/bin/logger"
}

run_probe_harness() { # <workdir> <command_line> [extra env vars...]
  local d="$1" cmd="$2" rel; shift 2
  [[ "$d" == "$WORK/"* ]] || { echo "FATAL: workdir outside WORK: '$d'" >&2; return 2; }
  rel="${d#"$WORK/"}"
  {
    printf 'set -euo pipefail\n'
    printf 'LOG_TAG=ci-deploy\n'
    extract_fn "$DEPLOY_SCRIPT" broker_mirror_env_check
    extract_fn "$DEPLOY_SCRIPT" core_dump_posture_probe
    printf '%s\n' "$cmd"
  } > "$WORK/$rel/run.sh"
  env PATH="$WORK/$rel/bin:/usr/bin:/bin" "$@" bash "$WORK/$rel/run.sh"
}

echo "=== ci-deploy-broker-probes.test.sh (#11637 / #13946 Guard 5) ==="

# ---------------------------------------------------------------------------
# Case 1: broker_mirror_env_check — clean dark posture (FLAG_CREDENTIAL_BROKER=0)
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D1="$(make_stub_env c1)"
write_logger_stub "$D1"
printf 'FLAG_CREDENTIAL_BROKER=0\n' > "$D1/prd.env"
c1_rc=0
# shellcheck disable=SC2016
c1_out="$(run_probe_harness "$D1" 'broker_mirror_env_check "$TEST_ENV_FILE"' \
  TEST_ENV_FILE="$D1/prd.env" STUB_LOG="$D1/j.log" 2>"$D1/err.log")" || c1_rc=$?
if [[ "$c1_rc" -eq 0 ]] \
  && grep -qxF 'broker_mirror_env_check status=ok flag_credential_broker=0 flagsmith_key_present=0' <<<"$c1_out" \
  && grep -qF -- '-t ci-deploy broker_mirror_env_check status=ok flag_credential_broker=0 flagsmith_key_present=0' "$D1/j.log" \
  && ! grep -qF 'soleur-deploy' "$D1/j.log" \
  && [[ ! -s "$D1/err.log" ]]; then
  pass "C1: broker_mirror_env_check dark posture (FLAG_CREDENTIAL_BROKER=0) exits 0 with status=ok"
else
  fail "C1: dark posture mismatch (rc=$c1_rc out='$c1_out' log='$(cat "$D1/j.log" 2>/dev/null || true)' err='$(cat "$D1/err.log" 2>/dev/null || true)')"
fi

# ---------------------------------------------------------------------------
# Case 2: broker_mirror_env_check — misconfigured + secret redaction + injection inertness
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D2="$(make_stub_env c2)"
write_logger_stub "$D2"
cat > "$D2/prd.env" <<EOF
# comment line
FLAG_CREDENTIAL_BROKER=1
FLAGSMITH_ENVIRONMENT_KEY=
DOPPLER_SECRET=super-secret-value-999
INJECT_TEST=\$(touch "$D2/pwned")
EOF
c2_rc=0
# shellcheck disable=SC2016
c2_out="$(run_probe_harness "$D2" 'broker_mirror_env_check "$TEST_ENV_FILE"' \
  TEST_ENV_FILE="$D2/prd.env" STUB_LOG="$D2/j.log" 2>"$D2/err.log")" || c2_rc=$?
if [[ "$c2_rc" -eq 0 ]] \
  && grep -qxF 'broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key flag_credential_broker=1 flagsmith_key_present=0' <<<"$c2_out" \
  && grep -qF -- '-t soleur-deploy -p user.err broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key flag_credential_broker=1 flagsmith_key_present=0' "$D2/j.log" \
  && ! grep -qF 'super-secret-value-999' <<<"$c2_out" \
  && ! grep -qF 'super-secret-value-999' "$D2/err.log" \
  && ! grep -qF 'super-secret-value-999' "$D2/j.log" \
  && [[ ! -e "$D2/pwned" ]]; then
  pass "C2: broker_mirror_env_check flags missing Flagsmith key via soleur-deploy user.err without leaking secrets or executing values"
else
  fail "C2: misconfigured/redaction failed (rc=$c2_rc out='$c2_out' log='$(tr '\n' ';' < "$D2/j.log" 2>/dev/null || true)' pwned=$([[ -e "$D2/pwned" ]] && echo yes || echo no))"
fi

# ---------------------------------------------------------------------------
# Case 3: broker_mirror_env_check — enabled with Flagsmith key + CRLF + secret redaction
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D3="$(make_stub_env c3)"
write_logger_stub "$D3"
printf '# leading comment\r\n   # indented comment\r\nFLAG_CREDENTIAL_BROKER=1\r\nFLAGSMITH_ENVIRONMENT_KEY=ser.live-secret-flagsmith-token-42\r\n' > "$D3/prd.env"
c3_rc=0
# shellcheck disable=SC2016
c3_out="$(run_probe_harness "$D3" 'broker_mirror_env_check "$TEST_ENV_FILE"' \
  TEST_ENV_FILE="$D3/prd.env" STUB_LOG="$D3/j.log" 2>"$D3/err.log")" || c3_rc=$?
if [[ "$c3_rc" -eq 0 ]] \
  && grep -qxF 'broker_mirror_env_check status=ok flag_credential_broker=1 flagsmith_key_present=1' <<<"$c3_out" \
  && ! grep -qF 'ser.live-secret-flagsmith-token-42' <<<"$c3_out" \
  && ! grep -qF 'ser.live-secret-flagsmith-token-42' "$D3/err.log" \
  && ! grep -qF 'ser.live-secret-flagsmith-token-42' "$D3/j.log" \
  && ! grep -qF 'soleur-deploy' "$D3/j.log"; then
  pass "C3: broker_mirror_env_check accepts FLAG_CREDENTIAL_BROKER=1 with key (CRLF/comments) and never logs key value"
else
  fail "C3: enabled-with-key failed (rc=$c3_rc out='$c3_out' log='$(cat "$D3/j.log" 2>/dev/null || true)')"
fi

# ---------------------------------------------------------------------------
# Case 4: broker_mirror_env_check — last-entry-wins, whitespace trim, missing file, other value
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D4="$(make_stub_env c4)"
write_logger_stub "$D4"
printf 'FLAG_CREDENTIAL_BROKER=1\nFLAG_CREDENTIAL_BROKER=0\n' > "$D4/a.env"
printf 'FLAG_CREDENTIAL_BROKER=1\nFLAGSMITH_ENVIRONMENT_KEY=ser.real-key-88\nFLAGSMITH_ENVIRONMENT_KEY=\n' > "$D4/b.env"
printf 'FLAG_CREDENTIAL_BROKER= 1 \n' > "$D4/c.env"
printf 'FLAG_CREDENTIAL_BROKER=canary-token-xyz\n' > "$D4/e.env"
# shellcheck disable=SC2016
{
  c4a="$(run_probe_harness "$D4" 'broker_mirror_env_check "$TEST_ENV_FILE"' TEST_ENV_FILE="$D4/a.env" STUB_LOG="$D4/ja.log")"
  c4b="$(run_probe_harness "$D4" 'broker_mirror_env_check "$TEST_ENV_FILE"' TEST_ENV_FILE="$D4/b.env" STUB_LOG="$D4/jb.log")"
  c4c="$(run_probe_harness "$D4" 'broker_mirror_env_check "$TEST_ENV_FILE"' TEST_ENV_FILE="$D4/c.env" STUB_LOG="$D4/jc.log")"
  c4d="$(run_probe_harness "$D4" 'broker_mirror_env_check "$TEST_ENV_FILE"' TEST_ENV_FILE="$D4/absent.env" STUB_LOG="$D4/jd.log")"
  c4e="$(run_probe_harness "$D4" 'broker_mirror_env_check "$TEST_ENV_FILE"' TEST_ENV_FILE="$D4/e.env" STUB_LOG="$D4/je.log")"
}
if [[ "$c4a" == "broker_mirror_env_check status=ok flag_credential_broker=0 flagsmith_key_present=0" ]] \
  && [[ "$c4b" == "broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key flag_credential_broker=1 flagsmith_key_present=0" ]] \
  && ! grep -qF 'ser.real-key-88' "$D4/jb.log" \
  && [[ "$c4c" == "broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key flag_credential_broker=1 flagsmith_key_present=0" ]] \
  && [[ "$c4d" == "broker_mirror_env_check status=ok flag_credential_broker=unset flagsmith_key_present=0" ]] \
  && [[ "$c4e" == "broker_mirror_env_check status=ok flag_credential_broker=other flagsmith_key_present=0" ]] \
  && ! grep -qF 'canary-token-xyz' "$D4/je.log"; then
  pass "C4: broker_mirror_env_check enforces last-entry-wins, trims whitespace, handles absent file, and collapses unknown values to other"
else
  fail "C4: edge-case mismatch (a='$c4a' b='$c4b' c='$c4c' d='$c4d' e='$c4e')"
fi

# ---------------------------------------------------------------------------
# Case 5: broker_mirror_env_check — fail-open when logger exits non-zero
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D5="$(make_stub_env c5)"
cat > "$D5/bin/logger" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "$D5/bin/logger"
printf 'FLAG_CREDENTIAL_BROKER=1\n' > "$D5/mis.env"
printf 'FLAG_CREDENTIAL_BROKER=0\n' > "$D5/ok.env"
c5a_rc=0; c5b_rc=0
# shellcheck disable=SC2016
c5a_out="$(run_probe_harness "$D5" 'broker_mirror_env_check "$TEST_ENV_FILE"' TEST_ENV_FILE="$D5/mis.env")" || c5a_rc=$?
# shellcheck disable=SC2016
c5b_out="$(run_probe_harness "$D5" 'broker_mirror_env_check "$TEST_ENV_FILE"' TEST_ENV_FILE="$D5/ok.env")" || c5b_rc=$?
if [[ "$c5a_rc" -eq 0 && "$c5b_rc" -eq 0 ]] \
  && [[ "$c5a_out" == *"status=misconfigured"* && "$c5b_out" == *"status=ok"* ]]; then
  pass "C5: broker_mirror_env_check returns 0 even when logger fails under set -euo pipefail"
else
  fail "C5: logger failure broke non-blocking contract (rc_a=$c5a_rc rc_b=$c5b_rc)"
fi

# ---------------------------------------------------------------------------
# Case 6: core_dump_posture_probe — clean posture (0 0 + core_pattern=core) + strict docker argv
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D6="$(make_stub_env c6)"
write_logger_stub "$D6"
cat > "$D6/bin/docker" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" != "exec" || "${2:-}" != "soleur-web-platform" || "${3:-}" != "grep" || "${4:-}" != "^Max core file size" || "${5:-}" != "/proc/1/limits" ]]; then
  echo "BAD_DOCKER_ARGV: $*" >&2
  exit 64
fi
printf 'Max core file size        0                    0                    bytes\n'
EOF
chmod 755 "$D6/bin/docker"
printf 'core\n' > "$D6/core_pattern"
c6_rc=0
c6_out="$(run_probe_harness "$D6" 'core_dump_posture_probe' \
  CORE_PATTERN_PATH="$D6/core_pattern" STUB_LOG="$D6/j.log" 2>"$D6/err.log")" || c6_rc=$?
if [[ "$c6_rc" -eq 0 ]] \
  && grep -qxF 'core_dump_posture_probe status=ok core_limit_soft=0 core_limit_hard=0 core_pattern_piped=false' <<<"$c6_out" \
  && grep -qF -- '-t ci-deploy core_dump_posture_probe status=ok core_limit_soft=0 core_limit_hard=0 core_pattern_piped=false' "$D6/j.log" \
  && [[ ! -s "$D6/err.log" ]]; then
  pass "C6: core_dump_posture_probe clean posture validates docker exec argv and emits status=ok"
else
  fail "C6: clean core_dump_posture_probe mismatch (rc=$c6_rc out='$c6_out' log='$(cat "$D6/j.log" 2>/dev/null || true)' err='$(cat "$D6/err.log" 2>/dev/null || true)')"
fi

# ---------------------------------------------------------------------------
# Case 7: core_dump_posture_probe — non-zero limits + piped core_pattern + raw host text redaction
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D7="$(make_stub_env c7)"
write_logger_stub "$D7"
cat > "$D7/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'Max core file size        1048576              unlimited            bytes\n'
EOF
chmod 755 "$D7/bin/docker"
printf '|/usr/share/apport/apport -p%%p -s%%s -c%%c\n' > "$D7/core_pattern"
c7_rc=0
c7_out="$(run_probe_harness "$D7" 'core_dump_posture_probe' \
  CORE_PATTERN_PATH="$D7/core_pattern" STUB_LOG="$D7/j.log" 2>"$D7/err.log")" || c7_rc=$?
if [[ "$c7_rc" -eq 0 ]] \
  && grep -qxF 'core_dump_posture_probe status=warn core_limit_soft=1048576 core_limit_hard=unlimited core_pattern_piped=true' <<<"$c7_out" \
  && grep -qF 'core_dump_posture_probe status=warn core_limit_soft=1048576 core_limit_hard=unlimited core_pattern_piped=true' "$D7/j.log" \
  && ! grep -qF '/usr/share/apport/apport' <<<"$c7_out" \
  && ! grep -qF '/usr/share/apport/apport' "$D7/j.log" \
  && ! grep -qF '/usr/share/apport/apport' "$D7/err.log"; then
  pass "C7: core_dump_posture_probe emits status=warn for non-zero limits + piped handler without leaking raw core_pattern"
else
  fail "C7: warn/redaction mismatch (rc=$c7_rc out='$c7_out' log='$(cat "$D7/j.log" 2>/dev/null || true)')"
fi

# ---------------------------------------------------------------------------
# Case 8: core_dump_posture_probe — zero limits + piped core_pattern still emits status=warn
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D8="$(make_stub_env c8)"
write_logger_stub "$D8"
cat > "$D8/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'Max core file size        0                    0                    bytes\n'
EOF
chmod 755 "$D8/bin/docker"
printf '|/usr/lib/systemd/systemd-coredump %%P %%u %%g\n' > "$D8/core_pattern"
c8_rc=0
c8_out="$(run_probe_harness "$D8" 'core_dump_posture_probe' \
  CORE_PATTERN_PATH="$D8/core_pattern" STUB_LOG="$D8/j.log" 2>"$D8/err.log")" || c8_rc=$?
if [[ "$c8_rc" -eq 0 ]] \
  && grep -qxF 'core_dump_posture_probe status=warn core_limit_soft=0 core_limit_hard=0 core_pattern_piped=true' <<<"$c8_out" \
  && ! grep -qF 'systemd-coredump' <<<"$c8_out" \
  && ! grep -qF 'systemd-coredump' "$D8/j.log"; then
  pass "C8: core_dump_posture_probe warns when limits are 0/0 but host core_pattern is piped"
else
  fail "C8: piped-only warn mismatch (rc=$c8_rc out='$c8_out')"
fi

# ---------------------------------------------------------------------------
# Case 9: core_dump_posture_probe — docker exec timeout/missing file + ADR-323 sanitization
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D9="$(make_stub_env c9)"
write_logger_stub "$D9"
cat > "$D9/bin/docker" <<'EOF'
#!/usr/bin/env bash
if [[ "${STUB_MODE:-}" == "timeout" ]]; then
  exit 124
fi
printf 'Max core file size        0;rm-rf/             %s bytes\n' "$STUB_HEX64"
EOF
chmod 755 "$D9/bin/docker"
printf 'core\n' > "$D9/core_pattern"
HEX64="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
c9a_rc=0; c9b_rc=0
c9a_out="$(run_probe_harness "$D9" 'core_dump_posture_probe' \
  STUB_MODE=timeout CORE_PATTERN_PATH="$D9/nonexistent" STUB_LOG="$D9/ja.log")" || c9a_rc=$?
c9b_out="$(run_probe_harness "$D9" 'core_dump_posture_probe' \
  STUB_MODE=dirty STUB_HEX64="$HEX64" CORE_PATTERN_PATH="$D9/core_pattern" STUB_LOG="$D9/jb.log")" || c9b_rc=$?
if [[ "$c9a_rc" -eq 0 && "$c9b_rc" -eq 0 ]] \
  && [[ "$c9a_out" == "core_dump_posture_probe status=warn core_limit_soft=unknown core_limit_hard=unknown core_pattern_piped=unknown" ]] \
  && [[ "$c9b_out" == "core_dump_posture_probe status=warn core_limit_soft=unknown core_limit_hard=unknown core_pattern_piped=false" ]] \
  && ! grep -qF ';rm-rf/' "$D9/jb.log" \
  && ! grep -qF "$HEX64" "$D9/jb.log"; then
  pass "C9: core_dump_posture_probe degrades timeout/missing to unknown and sanitizes metacharacters and 64-hex tokens"
else
  fail "C9: timeout/sanitization failed (rc_a=$c9a_rc a='$c9a_out' rc_b=$c9b_rc b='$c9b_out')"
fi

# ---------------------------------------------------------------------------
# Case 10: Static call-site invariants in web-platform) arm + || true removal mutation RED
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
check_call_sites() { # <script_path>
  local script="$1" arm hk_line broker_line canary_line pqc_line core_line done_line broker_body core_body
  arm="$(awk '/^  web-platform\)/ { f=1 } f { print NR ":" $0 } f && /^  inngest\)/ { exit }' "$script")"
  # shellcheck disable=SC2016
  hk_line="$(grep -E '^[0-9]+:[[:space:]]+if ! host_key_next_check "\$ENV_FILE"; then$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  # shellcheck disable=SC2016
  broker_line="$(grep -E '^[0-9]+:[[:space:]]+broker_mirror_env_check "\$ENV_FILE" \|\| true$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  canary_line="$(grep -E '^[0-9]+:[[:space:]]+--name soleur-web-platform-canary \\$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  pqc_line="$(grep -E '^[0-9]+:[[:space:]]+pqc_runtime_probe \|\| true$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  core_line="$(grep -E '^[0-9]+:[[:space:]]+core_dump_posture_probe \|\| true$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  done_line="$(grep -F -- 'echo "Deploy succeeded"' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  broker_body="$(extract_fn "$script" broker_mirror_env_check)"
  core_body="$(extract_fn "$script" core_dump_posture_probe)"
  [[ -n "$hk_line" && -n "$broker_line" && -n "$canary_line" && -n "$pqc_line" && -n "$core_line" && -n "$done_line" ]] || return 1
  [[ "$hk_line" -lt "$broker_line" && "$broker_line" -lt "$canary_line" ]] || return 1
  [[ "$pqc_line" -lt "$core_line" && "$core_line" -lt "$done_line" ]] || return 1
  grep -qE 'timeout ([1-9]|1[0-5]) docker exec ' <<<"$core_body" || return 1
  ! grep -qE '(^|[[:space:]])(source|\.|eval)[[:space:]]' <<<"$broker_body" || return 1
  return 0
}
D10="$(make_stub_env c10)"
# shellcheck disable=SC2016
sed 's/broker_mirror_env_check "\$ENV_FILE" || true/broker_mirror_env_check "\$ENV_FILE"/' "$DEPLOY_SCRIPT" > "$D10/mut_broker.sh"
sed 's/core_dump_posture_probe || true/core_dump_posture_probe/' "$DEPLOY_SCRIPT" > "$D10/mut_core.sh"
c10_real=0; c10_mb=0; c10_mc=0
check_call_sites "$DEPLOY_SCRIPT" || c10_real=$?
check_call_sites "$D10/mut_broker.sh" || c10_mb=$?
check_call_sites "$D10/mut_core.sh" || c10_mc=$?
if [[ "$c10_real" -eq 0 && "$c10_mb" -ne 0 && "$c10_mc" -ne 0 ]]; then
  pass "C10: web-platform) arm places both probes with || true (bounded timeout, no source/eval) and removing || true drives check RED"
else
  fail "C10: static call-site invariant check failed (real=$c10_real mut_broker=$c10_mb mut_core=$c10_mc)"
fi

echo
echo "ci-deploy-broker-probes.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=10
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
