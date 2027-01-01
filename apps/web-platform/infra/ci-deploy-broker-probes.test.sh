#!/usr/bin/env bash
# Guard 5 behavioral + mutation suite for ci-deploy.sh Credential Broker & core-dump probes
# (#11637 / #13946: CTO-2 limb 2 broker_mirror_env_check and D2 core_dump_posture_probe).
# Auto-discovered by apps/web-platform/infra/run-registered-suites.sh.
#
# Covers:
#   - C1: broker_mirror_env_check dark posture (FLAG_CREDENTIAL_BROKER=0 -> status=ok)
#   - C2: broker_mirror_env_check misconfigured (FLAG_CREDENTIAL_BROKER=1 + empty key -> status=misconfigured,
#         logger -t ci-deploy -p user.err, secret redaction, shell-injection inertness)
#   - C3: broker_mirror_env_check enabled with key (CRLF + comments -> status=ok, secret redaction)
#   - C4: broker_mirror_env_check docker --env-file last-entry-wins, whitespace trim, unset & other
#   - C5: broker_mirror_env_check fail-open when logger exits non-zero under set -euo pipefail
#   - C6: core_dump_posture_probe clean posture (Max core file size 0 0 + core_pattern=/nonexistent/core -> status=ok, strict argv)
#   - C7: core_dump_posture_probe warn posture (1048576 unlimited + piped core_pattern -> status=warn, raw text redacted)
#   - C8: core_dump_posture_probe zero limits + piped core_pattern -> status=warn (second-member discrimination)
#   - C9: core_dump_posture_probe docker exec timeout/missing file -> unknown + ADR-323 metachar/64-hex sanitization
#   - C10: Static call-site invariants in web-platform) arm + redefinition/second-call/unbounded docker/wrapped call/|| true mutations
#   - C11: core_dump_posture_probe isolated soft-only 0 + hard unlimited -> status=warn (kills dropping hard==0)
#   - C12: core_dump_posture_probe isolated hard-only 0 + soft 1024 -> status=warn (kills dropping soft==0)
#   - C13: core_dump_posture_probe fail-open when logger exits non-zero under set -euo pipefail
#   - C14: core-pattern-harden.sh test helper refuses to run without every override and a stubbed systemctl
#   - C15: core-pattern-harden.sh success rows, whole line (apport present / absent / masked, dump counts)
#   - C16: core-pattern-harden.sh failure rows, whole line, one per reason word
#   - C17: core-pattern-harden.sh default paths are the literal real ones
#   - C18: core-pattern-harden.sh mutants, each RED on a named row
#   - C19: core_dump_posture_probe is ok only for our exact pattern; `|`, `@` and `@@` read as piped
#   - C20 to C23: container_memory_probe tables, whole line (both bounds / one breach each / one source lost each / odd text)
#   - C24: container_memory_probe containment under set -euo pipefail, with `|| true` alone as the failing control
#   - C25: container_memory_probe call site, bounded docker calls, 10 mutants
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/ci-deploy.sh"
APT_LIB="$SCRIPT_DIR/lib/apt-bounded.sh"

# shellcheck source-path=SCRIPTDIR
# shellcheck source=lib/apt-bounded.sh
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
  local def_count
  def_count="$(grep -cE "^${2}\(\)[[:space:]]*\{" "$1" || true)"
  if [[ "$def_count" -ne 1 ]]; then
    printf '[FATAL] extract_fn: expected exactly 1 definition of %s in %s, found %s\n' "$2" "$1" "$def_count" >&2
    return 1
  fi
  awk -v fn="$2" '$0 ~ "^" fn "\\(\\) \\{$" { f=1 } f { print } f && /^}$/ { exit }' "$1"
}

# The one healthy pattern, read from the script that sets it, so the probe's literal cannot drift from it.
OUR_PATTERN="$(sed -n 's/^DEAD_PATTERN=//p' "$SCRIPT_DIR/core-pattern-harden.sh")"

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
    extract_fn "$DEPLOY_SCRIPT" container_memory_probe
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
  && ! grep -qF -- '-p user.err' "$D1/j.log" \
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
  && grep -qF -- '-t ci-deploy -p user.err broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key flag_credential_broker=1 flagsmith_key_present=0' "$D2/j.log" \
  && ! grep -qF 'soleur-deploy' "$D2/j.log" \
  && ! grep -qF 'super-secret-value-999' <<<"$c2_out" \
  && ! grep -qF 'super-secret-value-999' "$D2/err.log" \
  && ! grep -qF 'super-secret-value-999' "$D2/j.log" \
  && [[ ! -e "$D2/pwned" ]]; then
  pass "C2: broker_mirror_env_check flags missing Flagsmith key via ci-deploy user.err without leaking secrets or executing values"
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
  && grep -qF -- '-t ci-deploy broker_mirror_env_check status=ok flag_credential_broker=1 flagsmith_key_present=1' "$D3/j.log" \
  && ! grep -qF -- '-p user.err' "$D3/j.log" \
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
# Case 6: core_dump_posture_probe — clean posture (0 0 + our pattern) + strict docker argv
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
printf '%s\n' "$OUR_PATTERN" > "$D6/core_pattern"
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
printf '%s\n' "$OUR_PATTERN" > "$D9/core_pattern"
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
# Case 10: Static call-site invariants in web-platform) arm + mutation RED checks
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
check_call_sites() { # <script_path>
  local script="$1" arm hk_line broker_line canary_line pqc_line core_line done_line broker_body core_body
  local broker_defs core_defs stripped broker_calls core_calls
  local broker_live core_live core_docker_exec_total core_docker_exec_bounded
  broker_defs="$(grep -cE '^broker_mirror_env_check\(\)[[:space:]]*\{' "$script" || true)"
  core_defs="$(grep -cE '^core_dump_posture_probe\(\)[[:space:]]*\{' "$script" || true)"
  [[ "$broker_defs" -eq 1 && "$core_defs" -eq 1 ]] || return 1
  stripped="$(grep -vE '^[[:space:]]*#' "$script" || true)"
  broker_calls="$(grep -vE '^broker_mirror_env_check\(\)[[:space:]]*\{' <<<"$stripped" | grep -cE '(^|[;&|({[:space:]])broker_mirror_env_check([[:space:];&|)]|$)' || true)"
  core_calls="$(grep -vE '^core_dump_posture_probe\(\)[[:space:]]*\{' <<<"$stripped" | grep -cE '(^|[;&|({[:space:]])core_dump_posture_probe([[:space:];&|)]|$)' || true)"
  [[ "$broker_calls" -eq 1 && "$core_calls" -eq 1 ]] || return 1
  arm="$(awk '/^  web-platform\)/ { f=1 } f { print NR ":" $0 } f && /^  inngest\)/ { exit }' "$script")"
  # shellcheck disable=SC2016
  hk_line="$(grep -E '^[0-9]+:[[:space:]]+if ! host_key_next_check "\$ENV_FILE"; then$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  # shellcheck disable=SC2016
  broker_line="$(grep -E '^[0-9]+:[[:space:]]+broker_mirror_env_check "\$ENV_FILE" \|\| true$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  canary_line="$(grep -E '^[0-9]+:[[:space:]]+--name soleur-web-platform-canary \\$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  pqc_line="$(grep -E '^[0-9]+:[[:space:]]+pqc_runtime_probe \|\| true$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  core_line="$(grep -E '^[0-9]+:[[:space:]]+core_dump_posture_probe \|\| true$' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  done_line="$(grep -F -- 'echo "Deploy succeeded"' <<<"$arm" | head -n 1 | cut -d: -f1 || true)"
  broker_body="$(extract_fn "$script" broker_mirror_env_check)" || return 1
  core_body="$(extract_fn "$script" core_dump_posture_probe)" || return 1
  [[ -n "$hk_line" && -n "$broker_line" && -n "$canary_line" && -n "$pqc_line" && -n "$core_line" && -n "$done_line" ]] || return 1
  [[ "$hk_line" -lt "$broker_line" && "$broker_line" -lt "$canary_line" ]] || return 1
  [[ "$pqc_line" -lt "$core_line" && "$core_line" -lt "$done_line" ]] || return 1
  core_live="$(grep -vE '^[[:space:]]*#' <<<"$core_body" || true)"
  core_docker_exec_total="$(grep -cE 'docker[[:space:]]+exec[[:space:]]' <<<"$core_live" || true)"
  core_docker_exec_bounded="$(grep -cE 'timeout ([1-9]|1[0-5]) docker exec ' <<<"$core_live" || true)"
  [[ "$core_docker_exec_total" -ge 1 && "$core_docker_exec_total" -eq "$core_docker_exec_bounded" ]] || return 1
  # Every docker command must be a counted exec: another verb, a global flag or a full path is refused.
  [[ "$(grep -oE '(^|[^[:alnum:]_.-])docker[[:space:]]+[-a-z]' <<<"$core_live" | wc -l)" -eq "$core_docker_exec_bounded" ]] || return 1
  # Its live neighbours are the two PQC probes at the same indent, so no `if` can wrap the call alone.
  [[ "$(grep -vE '^[0-9]+:[[:space:]]*(#|$)' <<<"$arm" | cut -d: -f2- | grep -xF -B1 -A1 '        core_dump_posture_probe || true')" \
    == $'        pqc_runtime_probe || true\n        core_dump_posture_probe || true\n        pqc_inngest_kex_probe || true' ]] || return 1
  broker_live="$(grep -vE '^[[:space:]]*#' <<<"$broker_body" || true)"
  ! grep -qE '(^|[[:space:]])(source|\.|eval)[[:space:]]' <<<"$broker_live" || return 1
  return 0
}
D10="$(make_stub_env c10)"
# shellcheck disable=SC2016
sed 's/broker_mirror_env_check "\$ENV_FILE" || true/broker_mirror_env_check "\$ENV_FILE"/' "$DEPLOY_SCRIPT" > "$D10/mut_broker.sh"
sed 's/core_dump_posture_probe || true/core_dump_posture_probe/' "$DEPLOY_SCRIPT" > "$D10/mut_core.sh"
{ cat "$DEPLOY_SCRIPT"; printf '\nbroker_mirror_env_check() {\n  return 0\n}\n'; } > "$D10/mut_redef_broker.sh"
{ cat "$DEPLOY_SCRIPT"; printf '\ncore_dump_posture_probe() {\n  return 0\n}\n'; } > "$D10/mut_redef_core.sh"
# shellcheck disable=SC2016
{ cat "$DEPLOY_SCRIPT"; printf '\nbroker_mirror_env_check "$ENV_FILE"\n'; } > "$D10/mut_call2_broker.sh"
{ cat "$DEPLOY_SCRIPT"; printf '\ncore_dump_posture_probe\n'; } > "$D10/mut_call2_core.sh"
sed 's/timeout 8 docker exec /# timeout 8 docker exec \n  docker exec /' "$DEPLOY_SCRIPT" > "$D10/mut_unbounded_exec.sh"
sed 's/^        core_dump_posture_probe || true$/        if [[ -n "${NEVER_SET:-}" ]]; then\n        core_dump_posture_probe || true\n        fi/' "$DEPLOY_SCRIPT" > "$D10/mut_wrapped_core.sh"
sed 's/^core_dump_posture_probe() {$/&\n  docker inspect soleur-web-platform/' "$DEPLOY_SCRIPT" > "$D10/mut_unbounded_verb.sh"
c10_wr=0; c10_uv=0
check_call_sites "$D10/mut_wrapped_core.sh" || c10_wr=$?
check_call_sites "$D10/mut_unbounded_verb.sh" || c10_uv=$?
sed 's/^core_dump_posture_probe() {$/&\n  docker --log-level error inspect soleur-web-platform/' "$DEPLOY_SCRIPT" > "$D10/mut_docker_flag.sh"
sed 's#^core_dump_posture_probe() {$#&\n  /usr/bin/docker inspect soleur-web-platform#' "$DEPLOY_SCRIPT" > "$D10/mut_docker_path.sh"
for c10_m in docker_flag docker_path; do ! check_call_sites "$D10/mut_$c10_m.sh" || c10_uv=0; done
# An empty or unchanged mutant file proves nothing, so it never counts as caught.
c10_noop=""
for c10_m in broker core redef_broker redef_core call2_broker call2_core unbounded_exec wrapped_core unbounded_verb docker_flag docker_path; do
  if [[ ! -s "$D10/mut_$c10_m.sh" ]] || cmp -s "$DEPLOY_SCRIPT" "$D10/mut_$c10_m.sh"; then c10_noop+="$c10_m "; fi
done
c10_real=0; c10_mb=0; c10_mc=0; c10_rb=0; c10_rc=0; c10_cb=0; c10_cc=0; c10_ue=0
check_call_sites "$DEPLOY_SCRIPT" || c10_real=$?
check_call_sites "$D10/mut_broker.sh" || c10_mb=$?
check_call_sites "$D10/mut_core.sh" || c10_mc=$?
check_call_sites "$D10/mut_redef_broker.sh" 2>/dev/null || c10_rb=$?
check_call_sites "$D10/mut_redef_core.sh" 2>/dev/null || c10_rc=$?
check_call_sites "$D10/mut_call2_broker.sh" || c10_cb=$?
check_call_sites "$D10/mut_call2_core.sh" || c10_cc=$?
check_call_sites "$D10/mut_unbounded_exec.sh" || c10_ue=$?
if [[ "$c10_real" -eq 0 && -z "$c10_noop" && "$c10_mb" -ne 0 && "$c10_mc" -ne 0 && "$c10_rb" -ne 0 && "$c10_rc" -ne 0 && "$c10_cb" -ne 0 && "$c10_cc" -ne 0 && "$c10_ue" -ne 0 && "$c10_wr" -ne 0 && "$c10_uv" -ne 0 ]]; then
  pass "C10: web-platform) arm enforces single-def, single-call, bounded live docker exec, no source/eval, and || true (all 11 mutations RED)"
else
  fail "C10: static call-site invariant check failed (real=$c10_real mb=$c10_mb mc=$c10_mc rb=$c10_rb rc=$c10_rc cb=$c10_cb cc=$c10_cc ue=$c10_ue wr=$c10_wr uv=$c10_uv noop='$c10_noop')"
fi

# ---------------------------------------------------------------------------
# Case 11: core_dump_posture_probe — isolated soft=0, hard=unlimited + our pattern -> status=warn
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D11="$(make_stub_env c11)"
write_logger_stub "$D11"
cat > "$D11/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'Max core file size        0                    unlimited            bytes\n'
EOF
chmod 755 "$D11/bin/docker"
printf '%s\n' "$OUR_PATTERN" > "$D11/core_pattern"
c11_rc=0
c11_out="$(run_probe_harness "$D11" 'core_dump_posture_probe' \
  CORE_PATTERN_PATH="$D11/core_pattern" STUB_LOG="$D11/j.log" 2>"$D11/err.log")" || c11_rc=$?
if [[ "$c11_rc" -eq 0 ]] \
  && grep -qxF 'core_dump_posture_probe status=warn core_limit_soft=0 core_limit_hard=unlimited core_pattern_piped=false' <<<"$c11_out" \
  && grep -qF -- '-t ci-deploy core_dump_posture_probe status=warn core_limit_soft=0 core_limit_hard=unlimited core_pattern_piped=false' "$D11/j.log" \
  && [[ ! -s "$D11/err.log" ]]; then
  pass "C11: core_dump_posture_probe warns when soft=0 but hard=unlimited (kills dropping hard==0)"
else
  fail "C11: soft-only-zero warn mismatch (rc=$c11_rc out='$c11_out' log='$(cat "$D11/j.log" 2>/dev/null || true)')"
fi

# ---------------------------------------------------------------------------
# Case 12: core_dump_posture_probe — isolated soft=1024, hard=0 + our pattern -> status=warn
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D12="$(make_stub_env c12)"
write_logger_stub "$D12"
cat > "$D12/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'Max core file size        1024                 0                    bytes\n'
EOF
chmod 755 "$D12/bin/docker"
printf '%s\n' "$OUR_PATTERN" > "$D12/core_pattern"
c12_rc=0
c12_out="$(run_probe_harness "$D12" 'core_dump_posture_probe' \
  CORE_PATTERN_PATH="$D12/core_pattern" STUB_LOG="$D12/j.log" 2>"$D12/err.log")" || c12_rc=$?
if [[ "$c12_rc" -eq 0 ]] \
  && grep -qxF 'core_dump_posture_probe status=warn core_limit_soft=1024 core_limit_hard=0 core_pattern_piped=false' <<<"$c12_out" \
  && grep -qF -- '-t ci-deploy core_dump_posture_probe status=warn core_limit_soft=1024 core_limit_hard=0 core_pattern_piped=false' "$D12/j.log" \
  && [[ ! -s "$D12/err.log" ]]; then
  pass "C12: core_dump_posture_probe warns when hard=0 but soft=1024 (kills dropping soft==0)"
else
  fail "C12: hard-only-zero warn mismatch (rc=$c12_rc out='$c12_out' log='$(cat "$D12/j.log" 2>/dev/null || true)')"
fi

# ---------------------------------------------------------------------------
# Case 13: core_dump_posture_probe — fail-open when logger exits non-zero
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D13="$(make_stub_env c13)"
cat > "$D13/bin/logger" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "$D13/bin/logger"
cat > "$D13/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'Max core file size        0                    0                    bytes\n'
EOF
chmod 755 "$D13/bin/docker"
printf '%s\n' "$OUR_PATTERN" > "$D13/core_pattern"
c13_rc=0
c13_out="$(run_probe_harness "$D13" 'core_dump_posture_probe' \
  CORE_PATTERN_PATH="$D13/core_pattern" 2>"$D13/err.log")" || c13_rc=$?
if [[ "$c13_rc" -eq 0 ]] \
  && grep -qxF 'core_dump_posture_probe status=ok core_limit_soft=0 core_limit_hard=0 core_pattern_piped=false' <<<"$c13_out" \
  && [[ ! -s "$D13/err.log" ]]; then
  pass "C13: core_dump_posture_probe returns 0 and emits closed-grammar output even when logger fails under set -euo pipefail"
else
  fail "C13: logger failure broke core_dump_posture_probe non-blocking contract (rc=$c13_rc out='$c13_out' err='$(cat "$D13/err.log" 2>/dev/null || true)')"
fi

# ---------------------------------------------------------------------------
# core-pattern-harden.sh (#13946 Gate B-3). core_pattern belongs to the WHOLE kernel, so a run
# with a real path would change the machine the suite runs on. Nothing below starts the script
# except run_harden, and run_harden refuses unless every override points into $WORK and
# systemctl resolves to the stub.
# ---------------------------------------------------------------------------
HARDEN_SCRIPT="$SCRIPT_DIR/core-pattern-harden.sh"
HARDEN_OVERRIDES=(CPH_DEAD_PATH CPH_SYSCTL_DIR CPH_SYSTEMD_SYSCTL CPH_PROC_CORE_PATTERN CPH_DUMP_DIRS)
PIPE_PATTERN='|/usr/share/apport/apport -p%p -s%s -c%c'

harden_env_ok() { # <stub bin dir> <NAME=value...>  -- 0 only if a run cannot reach the real host
  local bin="$1" name val word pair; shift
  [[ "$bin" == "$WORK/"* && "$(PATH="$bin:/usr/bin:/bin" command -v systemctl)" == "$bin/systemctl" ]] || return 1
  for name in "${HARDEN_OVERRIDES[@]}"; do
    val=""
    for pair in "$@"; do [[ "$pair" == "$name="* ]] && val="${pair#*=}"; done
    [[ -n "$val" ]] || return 1
    for word in $val; do [[ "$word" == "$WORK/"* ]] || return 1; done
  done
}

make_harden_env() { # <subname>  -- fake root + stubs, prints the dir
  local d rel
  d="$(make_stub_env "$1")"
  [[ "$d" == "$WORK/"* ]] || { echo "FATAL: workdir outside WORK: '$d'" >&2; return 2; }
  rel="${d#"$WORK/"}"
  mkdir -p "$WORK/$rel/sysctl.d" "$WORK/$rel/proc" "$WORK/$rel/crash" "$WORK/$rel/coredump" "$WORK/$rel/apport"
  printf '%s\n' "$PIPE_PATTERN" > "$WORK/$rel/proc/core_pattern"
  cat > "$WORK/$rel/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$STUB_LOG"
[[ "${STUB_KILL:-}" == "$1" ]] && { kill -TERM "$PPID"; exit 1; }
[[ "${STUB_FAIL:-}" == "$1" ]] && { echo "stub: $1 refused" >&2; exit 1; }
case "$1" in
  show) printf '%s\n' "$STUB_APPORT" ;;
  stop)
    [[ "$STUB_APPORT" == "not-found" ]] && exit 5
    # The real apport.service writes the kernel's built-in name back when it stops.
    printf 'core\n' > "$CPH_PROC_CORE_PATTERN" ;;
  mask) echo "Created symlink /etc/systemd/system/$2" ;;
  *) exit 64 ;;
esac
EOF
  cat > "$WORK/$rel/bin/sysctl" <<'EOF'
#!/usr/bin/env bash
printf 'sysctl %s\n' "$*" >> "$STUB_LOG"
exit 1
EOF
  # Applies the LAST value the drop-in folder holds in name order, like the boot does.
  cat > "$WORK/$rel/bin/systemd-sysctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemd-sysctl %s\n' "$*" >> "$STUB_LOG"
[[ "$#" -eq 1 && "$1" == "--prefix=kernel.core_pattern" ]] || exit 64
[[ "${STUB_FAIL:-}" == "apply" ]] && exit 1
val=""
for f in "$CPH_SYSCTL_DIR"/*.conf; do
  while IFS= read -r line; do
    [[ "$line" == kernel.core_pattern=* ]] && val="${line#*=}"
  done < "$f"
done
printf '%s\n' "$val" > "$CPH_PROC_CORE_PATTERN"
[[ "${STUB_FAIL:-}" == "vanish" ]] && rm -f "$CPH_PROC_CORE_PATTERN"
exit 0
EOF
  chmod 755 "$WORK/$rel/bin/systemctl" "$WORK/$rel/bin/sysctl" "$WORK/$rel/bin/systemd-sysctl"
  printf '%s' "$d"
}

run_harden() { # <script> <dir> [NAME=value...]  -- a later pair wins
  local script="$1" d="$2"; shift 2
  local -a e=(CPH_DEAD_PATH="$d/nonexistent" CPH_SYSCTL_DIR="$d/sysctl.d" CPH_SYSTEMD_SYSCTL="$d/bin/systemd-sysctl"
    CPH_PROC_CORE_PATTERN="$d/proc/core_pattern" CPH_DUMP_DIRS="$d/crash $d/coredump $d/apport" STUB_APPORT=loaded "$@")
  harden_env_ok "$d/bin" "${e[@]}" || { echo "REFUSED: harden run is not fully redirected" >&2; return 99; }
  env -i PATH="$d/bin:/usr/bin:/bin" STUB_LOG="$d/calls.log" "${e[@]}" bash "$script"
}

SHOW_CALL='systemctl show --property=LoadState --value apport.service'
STOP_CALL='systemctl stop apport.service'
MASK_CALL='systemctl mask apport.service'
APPLY_CALL='systemd-sysctl --prefix=kernel.core_pattern'
HARDEN_OK_ROWS=(present absent masked two_dumps no_dirs)
HARDEN_FAIL_ROWS=(dead_file dead_dir dead_link dropin_write dropin_rename unit_query unit_empty apport_stop apport_mask sysctl_apply
  readback_unreadable later_pipe later_socket death find_error)
HARDEN_N=0

# One row: 0 when exit status, whole stdout, whole call log and side effects all match.
# On a mismatch it prints what it got to stderr.
harden_row() { # <script> <row>
  local script="$1" row="$2" d rel rc=0 out calls want_rc=0 want_line want_calls dropin_want=yes
  local -a env_pairs=()
  HARDEN_N=$((HARDEN_N + 1))
  # A caller inside $(...) loses the counter, so its folder could meet a used one: take the next free number.
  while [[ -e "$WORK/harden-$HARDEN_N-$row" ]]; do HARDEN_N=$((HARDEN_N + 1)); done
  d="$(make_harden_env "harden-$HARDEN_N-$row")" || return 1
  rel="${d#"$WORK/"}"
  local all="$SHOW_CALL"$'\n'"$STOP_CALL"$'\n'"$MASK_CALL"$'\n'"$APPLY_CALL"
  local nostop="$SHOW_CALL"$'\n'"$MASK_CALL"$'\n'"$APPLY_CALL"
  local ok='core_pattern_harden status=ok reason=none core_pattern_piped=false crash_files=0 crash_kib=0'
  want_line="$ok" want_calls="$all"
  case "$row" in
    present) ;;
    absent) env_pairs=(STUB_APPORT=not-found); want_calls="$nostop" ;;
    masked) env_pairs=(STUB_APPORT=masked); want_calls="$nostop" ;;
    two_dumps)
      head -c 1500 /dev/zero > "$WORK/$rel/crash/_usr_bin_node.1001.crash"
      mkdir -p "$WORK/$rel/coredump/sub"
      head -c 600 /dev/zero > "$WORK/$rel/coredump/sub/core.node.1001.zst"
      want_line="${ok/crash_files=0 crash_kib=0/crash_files=2 crash_kib=3}" ;;
    no_dirs) rmdir "$WORK/$rel/crash" "$WORK/$rel/coredump" "$WORK/$rel/apport"; env_pairs=(STUB_APPORT=not-found); want_calls="$nostop" ;;
    find_error)
      # A dump folder that cannot be fully read must not report the part that could.
      printf '#!/usr/bin/env bash\necho 5\nexit 1\n' > "$WORK/$rel/bin/find"; chmod 755 "$WORK/$rel/bin/find"
      want_line="${ok/crash_files=0 crash_kib=0/crash_files=unknown crash_kib=unknown}" ;;
    dead_file | dead_dir | dead_link)
      case "$row" in
        dead_file) : > "$WORK/$rel/nonexistent" ;;
        dead_dir) mkdir "$WORK/$rel/nonexistent" ;;
        dead_link) ln -s "$WORK/$rel/absent-target" "$WORK/$rel/nonexistent" ;;
      esac
      want_rc=1 want_calls="" dropin_want=no
      want_line='core_pattern_harden status=fail reason=dead_path_exists core_pattern_piped=true crash_files=0 crash_kib=0' ;;
    dropin_write)
      rmdir "$WORK/$rel/sysctl.d"
      want_rc=1 want_calls="" dropin_want=no
      want_line='core_pattern_harden status=fail reason=dropin_write core_pattern_piped=true crash_files=0 crash_kib=0' ;;
    dropin_rename)
      # The temporary file exists by now, so this is the row that sees whether it is removed.
      printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/$rel/bin/mv"; chmod 755 "$WORK/$rel/bin/mv"
      want_rc=1 want_calls="" dropin_want=no
      want_line='core_pattern_harden status=fail reason=dropin_write core_pattern_piped=true crash_files=0 crash_kib=0' ;;
    unit_query | unit_empty)
      env_pairs=(STUB_FAIL=show); [[ "$row" == unit_empty ]] && env_pairs=(STUB_APPORT=)
      want_rc=1 want_calls="$SHOW_CALL"
      want_line='core_pattern_harden status=fail reason=unit_query core_pattern_piped=true crash_files=0 crash_kib=0' ;;
    apport_stop)
      env_pairs=(STUB_FAIL=stop); want_rc=1 want_calls="$SHOW_CALL"$'\n'"$STOP_CALL"
      want_line='core_pattern_harden status=fail reason=apport_stop core_pattern_piped=true crash_files=0 crash_kib=0' ;;
    apport_mask)
      env_pairs=(STUB_FAIL=mask); want_rc=1 want_calls="$SHOW_CALL"$'\n'"$STOP_CALL"$'\n'"$MASK_CALL"
      want_line='core_pattern_harden status=fail reason=apport_mask core_pattern_piped=false crash_files=0 crash_kib=0' ;;
    sysctl_apply)
      env_pairs=(STUB_FAIL=apply); want_rc=1
      want_line='core_pattern_harden status=fail reason=sysctl_apply core_pattern_piped=false crash_files=0 crash_kib=0' ;;
    readback_unreadable)
      env_pairs=(STUB_FAIL=vanish); want_rc=1
      want_line='core_pattern_harden status=fail reason=readback_unreadable core_pattern_piped=unknown crash_files=0 crash_kib=0' ;;
    later_pipe | later_socket)
      # A drop-in that sorts later wins at the next boot, so it must lose the run now.
      if [[ "$row" == later_pipe ]]; then
        printf 'kernel.core_pattern=%s\n' "$PIPE_PATTERN" > "$WORK/$rel/sysctl.d/zz-other.conf"
      else
        printf 'kernel.core_pattern=@/run/coredump.socket\n' > "$WORK/$rel/sysctl.d/zz-other.conf"
      fi
      want_rc=1
      want_line='core_pattern_harden status=fail reason=readback_mismatch core_pattern_piped=true crash_files=0 crash_kib=0' ;;
    death)
      env_pairs=(STUB_KILL=stop); want_rc=143 want_calls="$SHOW_CALL"$'\n'"$STOP_CALL"
      want_line='core_pattern_harden status=fail reason=unexpected core_pattern_piped=true crash_files=0 crash_kib=0' ;;
    *) echo "unknown harden row $row" >&2; return 1 ;;
  esac
  out="$(run_harden "$script" "$d" ${env_pairs[@]+"${env_pairs[@]}"} 2>"$WORK/$rel/err.log")" || rc=$?
  calls="$(cat "$d/calls.log" 2>/dev/null || true)"
  local dropin_ok=yes leftovers
  if [[ "$dropin_want" == yes ]]; then
    [[ "$(grep -v '^#' "$d/sysctl.d/99-soleur-core-pattern.conf" 2>/dev/null)" == "kernel.core_pattern=/nonexistent/core" \
      && "$(stat -c %a "$d/sysctl.d/99-soleur-core-pattern.conf")" == "644" ]] || dropin_ok=no
  elif [[ -e "$d/sysctl.d/99-soleur-core-pattern.conf" ]]; then
    dropin_ok=no
  fi
  leftovers="$(find "$d/sysctl.d" -mindepth 1 ! -name 99-soleur-core-pattern.conf ! -name zz-other.conf 2>/dev/null || true)"
  if [[ "$rc" -eq "$want_rc" && "$out" == "$want_line" && "$calls" == "$want_calls" && "$dropin_ok" == yes && -z "$leftovers" ]] \
    && ! grep -qE 'apport/apport|coredump\.socket|\.crash|\.zst' <<<"$out" "$d/err.log"; then
    return 0
  fi
  printf '    row %s: rc=%s (want %s) out=%s calls=%s dropin=%s leftovers=%s err=%s\n' "$row" "$rc" "$want_rc" "$out" \
    "${calls//$'\n'/;}" "$dropin_ok" "$leftovers" "$(tr '\n' ';' < "$d/err.log")" >&2
  return 1
}

harden_rows_failing() { # <script> <row...>  -- prints the rows that do not match
  local script="$1" row; shift
  for row in "$@"; do harden_row "$script" "$row" || printf '%s ' "$row"; done
}

CASES=$((CASES + 1))
D14="$(make_harden_env c14)"
c14_bad=""
c14_all=(CPH_DEAD_PATH="$D14/n" CPH_SYSCTL_DIR="$D14/s" CPH_SYSTEMD_SYSCTL="$D14/b" CPH_PROC_CORE_PATTERN="$D14/p" CPH_DUMP_DIRS="$D14/a $D14/c")
harden_env_ok "$D14/bin" "${c14_all[@]}" || c14_bad+="full-set-refused "
for i in "${!c14_all[@]}"; do
  c14_some=("${c14_all[@]}"); unset 'c14_some[i]'
  harden_env_ok "$D14/bin" "${c14_some[@]}" && c14_bad+="missing-${c14_all[$i]%%=*}-accepted "
done
harden_env_ok "$D14/bin" "${c14_all[@]}" CPH_DUMP_DIRS="$D14/a /var/crash" && c14_bad+="real-path-accepted "
mkdir -p "$D14/nobin"
harden_env_ok "$D14/nobin" "${c14_all[@]}" && c14_bad+="real-systemctl-accepted "
# The override list is the script's own, so a path added to the script cannot run unredirected.
c14_script_vars="$(grep -oE 'CPH_[A-Z_]+' "$HARDEN_SCRIPT" 2>/dev/null | sort -u | tr '\n' ' ')"
c14_test_vars="$(printf '%s\n' "${HARDEN_OVERRIDES[@]}" | sort -u | tr '\n' ' ')"
[[ -n "$c14_script_vars" && "$c14_script_vars" == "$c14_test_vars" ]] || c14_bad+="override-list-differs "
if [[ -z "$c14_bad" ]]; then
  pass "C14: harden test helper refuses a run with a missing override, a real path or a real systemctl"
else
  fail "C14: harden test helper would allow an unsafe run ($c14_bad)"
fi

CASES=$((CASES + 1))
c15_bad="$(harden_rows_failing "$HARDEN_SCRIPT" "${HARDEN_OK_ROWS[@]}")"
[[ "${#HARDEN_OK_ROWS[@]}" -eq 5 ]] || c15_bad+="row-count=${#HARDEN_OK_ROWS[@]} "
if [[ -z "$c15_bad" ]]; then
  pass "C15: core-pattern-harden.sh proves /nonexistent/core with apport present, absent and masked, and counts dumps"
else
  fail "C15: core-pattern-harden.sh success rows differ ($c15_bad)"
fi

CASES=$((CASES + 1))
c16_bad="$(harden_rows_failing "$HARDEN_SCRIPT" "${HARDEN_FAIL_ROWS[@]}")"
[[ "${#HARDEN_FAIL_ROWS[@]}" -eq 15 ]] || c16_bad+="row-count=${#HARDEN_FAIL_ROWS[@]} "
if [[ -z "$c16_bad" ]]; then
  pass "C16: core-pattern-harden.sh prints one exact line per failure and leaks no pattern or file name"
else
  fail "C16: core-pattern-harden.sh failure rows differ ($c16_bad)"
fi

harden_defaults_ok() { # <script>  -- every default is the literal real path
  local script="$1" want
  for want in 'CPH_DEAD_PATH:-/nonexistent}' 'CPH_SYSCTL_DIR:-/etc/sysctl.d}' \
    'CPH_SYSTEMD_SYSCTL:-/usr/lib/systemd/systemd-sysctl}' 'CPH_PROC_CORE_PATTERN:-/proc/sys/kernel/core_pattern}' \
    'CPH_DUMP_DIRS:-/var/crash /var/lib/systemd/coredump /var/lib/apport/coredump}'; do
    [[ "$(grep -v '^[[:space:]]*#' "$script" | grep -cF -- "$want")" -eq 1 ]] || return 1
  done
}
CASES=$((CASES + 1))
if harden_defaults_ok "$HARDEN_SCRIPT"; then
  pass "C17: core-pattern-harden.sh defaults are the literal real paths"
else
  fail "C17: a core-pattern-harden.sh default path changed"
fi

# Each mutant is a sed edit of the shipped script. An edit that changes nothing is itself a
# failure, and so is a mutant that stays green on the row named for it.
CASES=$((CASES + 1))
D18="$(make_stub_env c18)"
c18_bad="" c18_n=0
[[ -s "$HARDEN_SCRIPT" ]] || c18_bad+="script-missing "
harden_mutant() { # <name> <row> <sed expression...>
  local name="$1" row="$2"; shift 2
  c18_n=$((c18_n + 1))
  sed -E "$@" "$HARDEN_SCRIPT" > "$D18/$name.sh" 2>/dev/null
  if [[ ! -s "$D18/$name.sh" ]] || cmp -s "$HARDEN_SCRIPT" "$D18/$name.sh"; then c18_bad+="$name:no-op "; return; fi
  bash -n "$D18/$name.sh" 2>/dev/null || { c18_bad+="$name:syntax "; return; }
  if [[ "$row" == defaults ]]; then
    harden_defaults_ok "$D18/$name.sh" && c18_bad+="$name:survived "
  else
    harden_row "$D18/$name.sh" "$row" 2>/dev/null && c18_bad+="$name:survived "
  fi
  return 0
}
# shellcheck disable=SC2016
{
harden_mutant no_compare later_pipe -e '/fail readback_mismatch/d'
harden_mutant no_stop present -e 's/^( *)systemctl stop .*$/\1:/'
harden_mutant stop_absent absent -e 's/not-found \| masked\)/masked)/'
harden_mutant no_mask present -e '/^systemctl mask /d'
harden_mutant sysctl_w present -e 's/^"\$systemd_sysctl" --prefix=kernel.core_pattern/sysctl -w "kernel.core_pattern=$DEAD_PATTERN"/'
harden_mutant direct_write later_pipe -e 's/^"\$systemd_sysctl" --prefix=kernel.core_pattern/echo "$DEAD_PATTERN" | dd of="$proc_core_pattern" status=none; : /'
harden_mutant no_dead_check dead_dir -e '/fail dead_path_exists/d'
harden_mutant dead_follows_link dead_link -e 's/ \|\| -L "\$dead_path"//'
harden_mutant leaves_tmp dropin_rename -e '/rm -f -- "\$tmp"/d'
harden_mutant leaks_pattern later_pipe -e 's/crash_kib=%s\\n/crash_kib=%s raw=$raw\\n/'
harden_mutant default_path defaults -e 's#:-/etc/sysctl\.d\}#:-/etc/sysctl.dd}#'
}
# Mutant 2 of the plan moves whole blocks, which a line edit cannot express.
awk '/^# step 3/ { hold=1 } /^# step 4/ { hold=0; four=1 } /^# step 5/ && four { printf "%s", held; four=0 }
  hold { held = held $0 "\n"; next } { print }' "$HARDEN_SCRIPT" > "$D18/apply_first.sh" 2>/dev/null
c18_n=$((c18_n + 1))
if [[ ! -s "$D18/apply_first.sh" ]] || cmp -s "$HARDEN_SCRIPT" "$D18/apply_first.sh" || ! bash -n "$D18/apply_first.sh"; then
  c18_bad+="apply_first:no-op "
elif harden_row "$D18/apply_first.sh" present 2>/dev/null; then
  c18_bad+="apply_first:survived "
fi
[[ "$c18_n" -eq 12 ]] || c18_bad+="ran $c18_n of 12 mutants "
if [[ -z "$c18_bad" ]]; then
  pass "C18: all 12 core-pattern-harden.sh mutants are RED on their named row"
else
  fail "C18: core-pattern-harden.sh mutants not killed ($c18_bad)"
fi

# ---------------------------------------------------------------------------
# Case 19: core_dump_posture_probe — a socket handler (`@`, `@@`) bypasses the limit like a pipe
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D19="$(make_stub_env c19)"
write_logger_stub "$D19"
cat > "$D19/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'Max core file size        0                    0                    bytes\n'
EOF
chmod 755 "$D19/bin/docker"
c19_bad="" c19_n=0
while IFS=' ' read -r c19_want_status c19_want_piped c19_pattern; do
  c19_n=$((c19_n + 1))
  printf '%s\n' "$c19_pattern" > "$D19/core_pattern"
  c19_out="$(run_probe_harness "$D19" 'core_dump_posture_probe' CORE_PATTERN_PATH="$D19/core_pattern" STUB_LOG="$D19/j.log" 2>&1)" || c19_bad+="rc "
  [[ "$c19_out" == "core_dump_posture_probe status=$c19_want_status core_limit_soft=0 core_limit_hard=0 core_pattern_piped=$c19_want_piped" ]] \
    || c19_bad+="[$c19_pattern -> $c19_out] "
done <<'EOF'
warn true |/usr/bin/handler
warn false core
warn false /var/crash/core.%p
warn false /nonexistent/core.%p
warn true @/run/coredump.socket
warn true @@/run/coredump.socket
EOF
printf '%s\n' "$OUR_PATTERN" > "$D19/core_pattern"
c19_out="$(run_probe_harness "$D19" 'core_dump_posture_probe' CORE_PATTERN_PATH="$D19/core_pattern" STUB_LOG="$D19/j.log" 2>&1)" || c19_bad+="rc "
[[ "$c19_out" == "core_dump_posture_probe status=ok core_limit_soft=0 core_limit_hard=0 core_pattern_piped=false" ]] || c19_bad+="[ours -> $c19_out] "
[[ "$c19_n" -eq 6 ]] || c19_bad+="ran $c19_n of 6 rows "
if [[ -z "$c19_bad" ]]; then
  pass "C19: core_dump_posture_probe is ok only for the exact pattern core-pattern-harden.sh sets, and reports a pipe or socket as piped"
else
  fail "C19: handler classification differs: $c19_bad"
fi

# ---------------------------------------------------------------------------
# container_memory_probe (#13946 R16 baseline). The docker stub runs the RECEIVED grep on a
# fixture cgroup folder, so the pattern and the file list are exercised, not assumed.
# ---------------------------------------------------------------------------
MIB=1048576
make_memory_env() { # <subname> [KEY=value...]  -- prints the dir; the defaults are row A, at both bounds
  local d rel pair
  local current=$((3172 * MIB)) inactive=$((100 * MIB)) peak=$((4000 * MIB)) max=$((6144 * MIB)) oom=0 avail=$((1024 * 1024))
  d="$(make_stub_env "$1")"; shift
  for pair in "$@"; do
    case "${pair%%=*}" in
      current) current="${pair#*=}" ;; inactive) inactive="${pair#*=}" ;; peak) peak="${pair#*=}" ;;
      max) max="${pair#*=}" ;; oom) oom="${pair#*=}" ;; avail) avail="${pair#*=}" ;;
      *) echo "FATAL: unknown fixture key '$pair'" >&2; return 2 ;;
    esac
  done
  [[ "$d" == "$WORK/"* ]] || { echo "FATAL: workdir outside WORK: '$d'" >&2; return 2; }
  rel="${d#"$WORK/"}"
  mkdir -p "$WORK/$rel/cg"
  printf '%s\n' "$current" > "$WORK/$rel/cg/memory.current"
  printf '%s\n' "$peak" > "$WORK/$rel/cg/memory.peak"
  printf '%s\n' "$max" > "$WORK/$rel/cg/memory.max"
  # Decoys beside each counter: a loose pattern would pick one of them up.
  printf 'anon 5\ninactive_anon 999999999999\ntotal_inactive_file 777777777777\ninactive_file %s\nactive_file 888888888888\n' "$inactive" > "$WORK/$rel/cg/memory.stat"
  printf 'low 0\nhigh 0\nmax 41\noom 42\noom_kill %s\noom_group_kill 43\n' "$oom" > "$WORK/$rel/cg/memory.events"
  printf 'MemTotal:       8000000 kB\nMemFree:         111111 kB\nMemAvailable:   %s kB\n' "$avail" > "$WORK/$rel/meminfo"
  write_logger_stub "$d"
  cat > "$WORK/$rel/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$STUB_DOCKER_LOG"
if [[ "$1" == inspect ]]; then
  [[ "$*" == "inspect --type container --format {{.RestartCount}} {{.State.StartedAt}} soleur-web-platform" ]] || { echo "BAD_DOCKER_ARGV: $*" >&2; exit 64; }
  case "${STUB_INSPECT:-ok}" in
    ok) printf '%s %s\n' "$STUB_RESTARTS" "$STUB_STARTED" ;;
    warned) echo "WARNING: DOCKER_TRACE:inspect" >&2; printf '%s %s\n' "$STUB_RESTARTS" "$STUB_STARTED" ;;
    gone) echo "Error: No such container: soleur-web-platform" >&2; exit 1 ;;
    down) echo "Cannot connect to the Docker daemon" >&2; exit 1 ;;
    slow) exit 124 ;;
    trace) echo "DOCKER_TRACE:inspect" ;;
  esac
  exit 0
fi
[[ "$1 $2 $3 $4" == "exec soleur-web-platform grep -HE" ]] || { echo "BAD_DOCKER_ARGV: $*" >&2; exit 64; }
case "${STUB_EXEC:-ok}" in
  trace) echo "DOCKER_TRACE:exec"; exit 0 ;;
  slow) exit 124 ;;
  gone) echo "OCI runtime exec failed" >&2; exit 126 ;;
esac
pattern="$5"; shift 5
rc=0
out="$(grep -HE "$pattern" "${@//\/sys\/fs\/cgroup/$STUB_CG}")" || rc=$?
printf '%s\n' "${out//$STUB_CG//sys/fs/cgroup}"
[[ "${STUB_EXEC:-ok}" == late ]] && exit 124
exit "$rc"
EOF
  chmod 755 "$WORK/$rel/bin/docker"
  printf '%s' "$d"
}

run_memory() { # <dir> <command line> [env pairs...]
  local d="$1" cmd="$2"; shift 2
  run_probe_harness "$d" "$cmd" MEMINFO_PATH="$d/meminfo" STUB_CG="$d/cg" STUB_LOG="$d/j.log" STUB_DOCKER_LOG="$d/docker.log" \
    STUB_RESTARTS=0 STUB_STARTED="$(date -u -d '-1000 seconds' +%Y-%m-%dT%H:%M:%S).123456789Z" "$@"
}

MEM_N=0
MEM_BAD=""
# <label> <fixture pairs> <env pairs> <expected line after the probe's name; uptime_s=AGE means 1000 to 1060>
mem_row() {
  local label="$1" want="container_memory_probe $4" d out rc=0 age
  local -a fx=() ev=()
  read -ra fx <<<"$2"; read -ra ev <<<"$3"
  MEM_N=$((MEM_N + 1))
  d="$(make_memory_env "mem-$MEM_N" ${fx[@]+"${fx[@]}"})" || { MEM_BAD+="$label:fixture "; return 0; }
  out="$(run_memory "$d" '( container_memory_probe ) || true' ${ev[@]+"${ev[@]}"} 2>"$d/err.log")" || rc=$?
  age="${out##*uptime_s=}"
  if [[ "$age" =~ ^[0-9]{4}$ && "$age" -ge 1000 && "$age" -le 1060 ]]; then want="${want/uptime_s=AGE/uptime_s=$age}"; fi
  if [[ "$rc" -ne 0 || "$out" != "$want" || -s "$d/err.log" ]] || ! grep -qxF -- "-t ci-deploy $want" "$d/j.log"; then
    MEM_BAD+=$'\n'"    $label rc=$rc"$'\n'"      got  $out"$'\n'"      want $want"$'\n'"      err  $(tr '\n' ';' < "$d/err.log") "
  fi
  return 0
}
mem_verdict() { # <case id> <what it proves>
  if [[ -z "$MEM_BAD" ]]; then pass "$1: container_memory_probe $2"; else fail "$1: container_memory_probe rows differ: $MEM_BAD"; fi
  MEM_BAD=""
}
MEM_FULL='working_set_mib=3072 peak_mib=4000 limit_mib=6144 oom_kills=0 restarts=0 host_available_mib=1024 uptime_s=AGE'

CASES=$((CASES + 1))
mem_row "A at both bounds" "" "" "status=ok read=ok $MEM_FULL"
mem_row "A with a docker warning before the values" "" "STUB_INSPECT=warned" "status=ok read=ok $MEM_FULL"
mem_verdict C20 "is ok at exactly 3,072 MiB used and 1,024 MiB free, with decoy counters beside the real ones"

CASES=$((CASES + 1))
mem_row "B one byte over" "current=$((3172 * MIB + 1))" "" "status=warn read=ok ${MEM_FULL/working_set_mib=3072/working_set_mib=3073}"
mem_row "B one kB under" "avail=$((1024 * 1024 - 1))" "" "status=warn read=ok ${MEM_FULL/available_mib=1024/available_mib=1023}"
mem_row "B two OOM kills" "oom=2" "" "status=warn read=ok ${MEM_FULL/oom_kills=0/oom_kills=2}"
mem_row "B one restart" "" "STUB_RESTARTS=1" "status=warn read=ok ${MEM_FULL/restarts=0/restarts=1}"
mem_verdict C21 "warns on each breached bound alone"

MEM_NO_CG='working_set_mib=unknown peak_mib=unknown limit_mib=unknown oom_kills=unknown'
MEM_NO_EXEC="$MEM_NO_CG restarts=unknown host_available_mib=1024 uptime_s=unknown"
CASES=$((CASES + 1))
mem_row "C no container" "" "STUB_INSPECT=gone" "status=warn read=no_container $MEM_NO_EXEC"
mem_row "C daemon down" "" "STUB_INSPECT=down" "status=warn read=inspect_failed $MEM_NO_EXEC"
mem_row "C inspect timeout" "" "STUB_INSPECT=slow" "status=warn read=inspect_failed $MEM_NO_EXEC"
c22_docker="$(for i in $((MEM_N - 2)) $((MEM_N - 1)) "$MEM_N"; do cat "$WORK/mem-$i/docker.log"; done | sort | uniq -c | tr -s ' ')"
[[ "$c22_docker" == " 3 inspect" ]] || MEM_BAD+="exec-not-skipped[$c22_docker] "
mem_row "C exec timeout" "" "STUB_EXEC=slow" "status=warn read=exec_failed $MEM_NO_CG restarts=0 host_available_mib=1024 uptime_s=AGE"
mem_row "C exec 126" "" "STUB_EXEC=gone" "status=warn read=exec_failed $MEM_NO_CG restarts=0 host_available_mib=1024 uptime_s=AGE"
mem_row "C exec timeout after output" "" "STUB_EXEC=late" "status=warn read=exec_failed $MEM_FULL"
mem_row "C no limit set" "max=max" "" "status=warn read=partial ${MEM_FULL/limit_mib=6144/limit_mib=unknown}"
mem_row "C no meminfo" "" "MEMINFO_PATH=$WORK/absent" "status=warn read=partial ${MEM_FULL/available_mib=1024/available_mib=unknown}"
# One absent cgroup file makes grep exit 2 and must blank only its own field.
mem_absent() { # <file> <expected>
  local d out
  MEM_N=$((MEM_N + 1))
  d="$(make_memory_env "mem-$MEM_N")" || return 0
  rm -f "$WORK/mem-$MEM_N/cg/$1"
  out="$(run_memory "$d" '( container_memory_probe ) || true' 2>&1)" || MEM_BAD+="absent-$1:rc "
  [[ "${out%uptime_s=*}" == "container_memory_probe status=warn read=partial ${2%uptime_s=*}" ]] || MEM_BAD+=$'\n'"    absent $1: $out"
}
mem_absent memory.current "${MEM_FULL/working_set_mib=3072/working_set_mib=unknown}"
mem_absent memory.stat "${MEM_FULL/working_set_mib=3072/working_set_mib=unknown}"
mem_absent memory.peak "${MEM_FULL/peak_mib=4000/peak_mib=unknown}"
mem_absent memory.max "${MEM_FULL/limit_mib=6144/limit_mib=unknown}"
mem_absent memory.events "${MEM_FULL/oom_kills=0/oom_kills=unknown}"
mem_verdict C22 "names why a field is missing, skips the exec without a container, and blanks only the lost field"

CASES=$((CASES + 1))
mem_row "D trace text from both calls" "" "STUB_INSPECT=trace STUB_EXEC=trace" "status=warn read=exec_failed $MEM_NO_CG restarts=unknown host_available_mib=1024 uptime_s=unknown"
mem_row "D 19 digits" "peak=1234567890123456789" "" "status=warn read=partial ${MEM_FULL/peak_mib=4000/peak_mib=unknown}"
mem_row "D leading zero" "oom=08" "STUB_RESTARTS=08" "status=warn read=partial ${MEM_FULL/oom_kills=0 restarts=0/oom_kills=unknown restarts=unknown}"
mem_row "D negative" "" "STUB_RESTARTS=-1" "status=warn read=partial ${MEM_FULL/restarts=0/restarts=unknown}"
mem_row "D cache above current" "inactive=$((9000 * MIB))" "" "status=ok read=ok ${MEM_FULL/working_set_mib=3072/working_set_mib=0}"
# shellcheck disable=SC2016
for started in 0001-01-01T00:00:00Z 2099-01-01T00:00:00Z 2026-12-30 '2026-13-45T00:00:00Z' '$(id)Z' "@0"; do
  mem_row "D StartedAt $started" "" "STUB_STARTED=$started" "status=warn read=partial ${MEM_FULL/uptime_s=AGE/uptime_s=unknown}"
done
mem_row "D StartedAt without a fraction" "" "STUB_STARTED=$(date -u -d '-1000 seconds' +%Y-%m-%dT%H:%M:%SZ)" "status=ok read=ok $MEM_FULL"
d23="$(make_memory_env c23-logger)"
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/c23-logger/bin/logger"
c23_rc=0
c23_out="$(run_memory "$d23" 'container_memory_probe; echo NEXT' 2>&1)" || c23_rc=$?
[[ "$MEM_N" -eq 31 ]] || MEM_BAD+="row-count=$MEM_N "
[[ "$c23_rc" -eq 0 && "$c23_out" == "container_memory_probe status=ok read=ok "*$'\n'NEXT ]] || MEM_BAD+="logger-failure:$c23_rc:$c23_out "
mem_verdict C23 "turns trace text, odd numbers and odd dates into unknown, and survives a failing logger"

# ---------------------------------------------------------------------------
# Case 24: containment. Under set -euo pipefail `|| true` alone does not contain an arithmetic
# error or an unset variable; only a call inside a compound command shows the lost next step.
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
c24_bad=""
c24_call="$(grep -E '^[[:space:]]+(\([[:space:]]*)?container_memory_probe' "$DEPLOY_SCRIPT" || true)"
[[ -n "$c24_call" && "$(wc -l <<<"$c24_call")" -eq 1 ]] || c24_bad+="call-line-count "
contain() { # <body of a stand-in container_memory_probe> <call>
  printf 'set -euo pipefail\ncontainer_memory_probe() {\n%s\n}\ncase x in\n  x)\n%s\n    echo NEXT ;;\nesac\n' "$1" "$2" > "$WORK/contain.sh"
  bash "$WORK/contain.sh" 2>/dev/null || true
}
# shellcheck disable=SC2016
for body in 'local n=$((08))' ': "$unset_name"'; do
  [[ "$(contain "$body" "$c24_call")" == NEXT ]] || c24_bad+="lost-next[$body] "
  [[ "$(contain "$body" 'container_memory_probe || true')" != *NEXT* ]] || c24_bad+="control-vacuous[$body] "
done
D24="$(make_memory_env c24)"
c24_arm='case x in x) '"${c24_call:-false}"$'\n'' echo NEXT ;; esac'
c24_out="$(run_memory "$D24" "unset LOG_TAG; $c24_arm" 2>/dev/null || true)"
[[ "$c24_out" == *NEXT ]] || c24_bad+="unset-log-tag[$c24_out] "
c24_out="$(run_memory "$D24" "$c24_arm" STUB_RESTARTS=08 2>/dev/null || true)"
[[ "$c24_out" == *" restarts=unknown "*NEXT ]] || c24_bad+="restarts-08[$c24_out] "
if [[ -z "$c24_bad" ]]; then
  pass "C24: the shipped call line contains every failure of the memory probe, and '|| true' alone does not"
else
  fail "C24: containment failed: $c24_bad"
fi

# ---------------------------------------------------------------------------
# Case 25: container_memory_probe's call site, with one mutant per way to break it
# ---------------------------------------------------------------------------
# shellcheck disable=SC2016
check_memory_call_site() { # <script>
  local script="$1" live body total bounded at
  live="$(grep -vE '^[[:space:]]*(#|$)' "$script")"
  [[ "$(grep -cE '^container_memory_probe\(\)[[:space:]]*\{' <<<"$live")" -eq 1 ]] || return 1
  [[ "$(grep -cE '(^|[;&|({[:space:]])container_memory_probe([[:space:];&|)]|$)' <<<"$live")" -eq 1 ]] || return 1
  live="$(awk '/^  web-platform\)/ { f=1 } f { print } f && /^  inngest\)/ { exit }' <<<"$live")"
  at="$(grep -nxF '      ( container_memory_probe ) || true' <<<"$live" | cut -d: -f1)"
  [[ -n "$at" ]] || return 1
  [[ "$(sed -n "$((at - 1))p" <<<"$live")" == '      { docker rm soleur-web-platform-canary 2>/dev/null || true; }' ]] || return 1
  [[ "$(sed -n "$((at + 1))p" <<<"$live")" == '      if ! prepare_worktrees_gen_dir prod "$PROD_WORKTREE_GEN"; then' ]] || return 1
  body="$(extract_fn "$script" container_memory_probe | grep -vE '^[[:space:]]*#')" || return 1
  total="$(grep -oE '(^|[^[:alnum:]_.-])docker[[:space:]]+[-a-z]' <<<"$body" | wc -l)"
  bounded="$(grep -oE 'timeout 8 docker (exec|inspect) ' <<<"$body" | wc -l)"
  [[ "$total" -eq 2 && "$bounded" -eq 2 ]]
}
CASES=$((CASES + 1))
D25="$(make_stub_env c25)"
c25_bad="" c25_n=0
check_memory_call_site "$DEPLOY_SCRIPT" || c25_bad+="real-red "
mem_mutant() { # <name>  -- the mutant is on stdin; never call it at the end of a pipe, whose subshell would lose c25_bad
  c25_n=$((c25_n + 1))
  cat > "$D25/$1.sh"
  if [[ ! -s "$D25/$1.sh" ]] || cmp -s "$DEPLOY_SCRIPT" "$D25/$1.sh"; then c25_bad+="$1:no-op "
  elif check_memory_call_site "$D25/$1.sh" 2>/dev/null; then c25_bad+="$1:survived "; fi
}
C25_AT="$(grep -nxF '      ( container_memory_probe ) || true' "$DEPLOY_SCRIPT" | cut -d: -f1)"
C25_RM="$(awk -v at="${C25_AT:-0}" 'NR < at && /docker rm soleur-web-platform-canary/ { n=NR } END { print n+0 }' "$DEPLOY_SCRIPT")"
C25_IF="$(awk -v at="${C25_AT:-0}" 'NR > at && /if ! prepare_worktrees_gen_dir prod/ { print NR; exit }' "$DEPLOY_SCRIPT")"
if [[ -n "$C25_AT" && "$C25_RM" -gt 0 && -n "$C25_IF" ]]; then
  mem_mutant no_or_true < <(sed 's/^      ( container_memory_probe ) || true$/      ( container_memory_probe )/' "$DEPLOY_SCRIPT")
  mem_mutant no_subshell < <(sed 's/^      ( container_memory_probe ) || true$/      container_memory_probe || true/' "$DEPLOY_SCRIPT")
  mem_mutant one_up < <(awk -v at="$C25_AT" -v rm="$C25_RM" 'NR == rm { print "      ( container_memory_probe ) || true" } NR != at { print }' "$DEPLOY_SCRIPT")
  mem_mutant one_down < <(awk -v at="$C25_AT" -v ifl="$C25_IF" 'NR != at { print } NR == ifl { print "      ( container_memory_probe ) || true" }' "$DEPLOY_SCRIPT")
  mem_mutant second_call < <(sed "${C25_AT}p" "$DEPLOY_SCRIPT")
  mem_mutant redefined < <({ cat "$DEPLOY_SCRIPT"; printf '\ncontainer_memory_probe() {\n  return 0\n}\n'; })
  for verb in inspect exec; do
    mem_mutant "unbounded_$verb" < <(awk -v verb="$verb" '/^container_memory_probe\(\)/ { f=1 } f && index($0, "timeout 8 docker " verb " ") { sub("timeout 8 docker " verb, "docker " verb) } f && /^}$/ { f=0 } { print }' "$DEPLOY_SCRIPT")
  done
  for form in 'docker --log-level error inspect' '/usr/bin/docker inspect'; do
    mem_mutant "added_${form//[^a-z]/_}" < <(sed "s#^container_memory_probe() {\$#&\n  $form soleur-web-platform#" "$DEPLOY_SCRIPT")
  done
else
  c25_bad+="anchors-missing "
fi
[[ "$c25_n" -eq 10 ]] || c25_bad+="ran $c25_n of 10 mutants "
if [[ -z "$c25_bad" ]]; then
  pass "C25: container_memory_probe is called once, contained, between canary removal and prod preparation, with both docker calls bounded (10 mutants RED)"
else
  fail "C25: container_memory_probe call site: $c25_bad"
fi

echo
echo "ci-deploy-broker-probes.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=25
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
