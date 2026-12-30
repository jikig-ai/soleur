# shellcheck shell=bash
set -euo pipefail
echo ""
echo "--- Deploy state file (#2185 observability) ---"

# Happy path -> reason="ok", exit_code=0
assert_state_contains "happy path writes reason=ok" "ok" "0"

# Low disk -> reason="insufficient_disk_space"
assert_state_contains "low disk writes reason=insufficient_disk_space" \
  "insufficient_disk_space" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DF_LOW=1"

# Flock contention -> reason="lock_contention"
assert_state_contains "flock contention writes reason=lock_contention" \
  "lock_contention" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_FLOCK_CONTENDED=1"

# Docker pull failure -> reason=image_pull_failed (#6005). The pull is now against a
# PRIVATE package (M2 SPOF), so a denial is caught explicitly and a scrubbed, no-SSH
# pull_failure_event fires before aborting — replacing the legacy "unhandled" EXIT-trap
# fallthrough (the #2202 follow-up this comment anticipated).
assert_state_contains "docker pull fail writes reason=image_pull_failed (#6005)" \
  "image_pull_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_PULL_FAIL=1"

# Canary container run crash -> unhandled via set -e. Today's behavior: docker run
# failures for the canary container fall through to the EXIT trap as "unhandled"
# (no explicit canary_crashed handler). When the follow-up adds a canary_crashed
# reason, this assertion will fail and force a single-direction update.
assert_state_contains "canary container run crash writes reason=unhandled" \
  "unhandled" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_RUN_FAIL_CANARY=1"

# Canary health probe failure -> reason=canary_health_failed (per-layer reason
# taxonomy added in #3014 — replaces the legacy generic canary_failed reason).
assert_state_contains "canary health failure writes reason=canary_health_failed" \
  "canary_health_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_CANARY_FAIL=1"

# Per-layer canary failure reasons — each layer fails independently and writes
# its own reason for incident attribution.
assert_state_contains "canary /login 5xx writes reason=canary_login_failed" \
  "canary_login_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_LOGIN_5XX=1"

assert_state_contains "canary /dashboard 5xx writes reason=canary_dashboard_5xx" \
  "canary_dashboard_5xx" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_DASH_5XX=1"

assert_state_contains "canary error-boundary marker in body writes reason=canary_error_boundary" \
  "canary_error_boundary" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_DASH_ERROR_BODY=1"

assert_state_contains "canary Layer 3 JWT-claims failure writes reason=canary_layer3_jwt_claims" \
  "canary_layer3_jwt_claims" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_LAYER3_FAIL=1"

# -- Command parsing reason coverage (#2202) --
# These validations run BEFORE flock and Doppler resolution, so run_deploy_traced
# (with its generic docker/doppler mocks) exercises them correctly.

# Empty SSH_ORIGINAL_COMMAND -> reason=command_missing
assert_state_contains "empty command writes reason=command_missing" \
  "command_missing" "1" \
  ""

# Wrong field count (not 4) -> reason=command_malformed
assert_state_contains "malformed command writes reason=command_malformed" \
  "command_malformed" "1" \
  "deploy"

# Unknown action verb -> reason=action_unknown
assert_state_contains "unknown action writes reason=action_unknown" \
  "action_unknown" "1" \
  "notify web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Unknown component -> reason=component_unknown
assert_state_contains "unknown component writes reason=component_unknown" \
  "component_unknown" "1" \
  "deploy unknown-app ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Wrong image for component -> reason=image_mismatch
assert_state_contains "wrong image writes reason=image_mismatch" \
  "image_mismatch" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-attacker-repo v1.0.0"

# Malformed semver tag -> reason=tag_malformed
assert_state_contains "bad tag writes reason=tag_malformed" \
  "tag_malformed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform latest"

# -- Doppler reason coverage (#2202), RE-ORDERED by #8036 1c --------------------------------
# Doppler reasons require run_deploy_doppler (restricted PATH + configurable doppler mock);
# pass it as the 6th arg to assert_state_contains.
#
# THE TERMINAL REASON MOVED, AND THAT IS A REAL CONSEQUENCE OF 1c, NOT A TEST DETAIL.
# `resolve_env_file` still classifies a Doppler failure into `doppler_unavailable` /
# `doppler_token_missing` / `doppler_fetch_failed`, and those arms are UNCHANGED. But it runs
# AFTER the pull, and after 1c the pull is the first thing a Doppler-less host cannot do: zot is
# the only registry, its URL and credential come from Doppler, and there is no GHCR fallback to
# carry the deploy to `resolve_env_file` any more. So the deploy now dies at the pull with
# `image_pull_failed`, and the three specific reasons are UNREACHABLE on the paths that used to
# produce them.
#
# That loses diagnostic specificity, so 1c pays it back where it is lost rather than accepting
# it: the terminal `pull_failure_event` carries `ZOT_GATE_STATUS`, and `zot_gate_and_login` emits
# a matching `ZOT_GATE_DEGRADED: reason=<measured>` journald line. The rows below assert BOTH —
# the new terminal reason AND that the cause is still named — because asserting only
# `image_pull_failed` would pass against a version that reports a credential problem as a bare
# registry outage, which is the regression this pairing exists to prevent.
#
# (Pre-1c these read `doppler_unavailable` / `doppler_token_missing` / `doppler_fetch_failed`
# with exit 1. The exit code is unchanged.)
_assert_doppler_pull_terminal() {
  local desc="$1" extra="$2" want_gate_reason="$3"
  TOTAL=$((TOTAL + 1))
  local sd sf out rc=0 reason exitc
  sd=$(mktemp -d); sf="$sd/ci-deploy.state"
  out=$(
    eval "$extra"
    export CI_DEPLOY_STATE="$sf"
    export MOCK_LOGGER_CAPTURE_FILE="$sd/logger.txt"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || rc=$?
  read_state_reason_and_exit "$sf" reason exitc
  local gate_named=n
  grep -qF "ZOT_GATE_DEGRADED: reason=${want_gate_reason}" "$sd/logger.txt" 2>/dev/null && gate_named=y
  if [[ "$rc" -eq 1 && "$reason" == "image_pull_failed" && "$gate_named" == "y" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $desc (rc=$rc reason=$reason gate_reason_named=$gate_named, want rc=1 / image_pull_failed / ${want_gate_reason})"
    grep -E 'ZOT_GATE|IMAGE_PULL' "$sd/logger.txt" 2>/dev/null | sed 's/^/          /' | head -5
  fi
  rm -rf "$sd"
}
_assert_doppler_pull_terminal \
  "missing doppler binary -> image_pull_failed, cause named no_doppler_binary (#8036 1c)" \
  "export MOCK_DOPPLER_MISSING=1" no_doppler_binary
_assert_doppler_pull_terminal \
  "unset DOPPLER_TOKEN -> image_pull_failed, cause named no_doppler_token (#8036 1c)" \
  "export MOCK_DOPPLER_TOKEN_UNSET=1" no_doppler_token
_assert_doppler_pull_terminal \
  "doppler fetch failure -> image_pull_failed, cause named cred_read_failed (#8036 1c)" \
  "export MOCK_DOPPLER_FAIL=1" cred_read_failed

# -- Bwrap sandbox verification failure (#2202) --
# canary_sandbox_failed is written when `docker exec soleur-web-platform-canary bwrap ...`
# fails after the canary is running and healthy. Needs a custom docker mock that accepts
# `run` and curl-health-check but fails on `exec ... bwrap`.
assert_canary_sandbox_failed_state() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"

  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: canary_sandbox_failed writes reason (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "canary_sandbox_failed" ]] && [[ "$actual_exit_code" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: bwrap sandbox failure writes reason=canary_sandbox_failed"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: bwrap sandbox failure writes reason=canary_sandbox_failed"
    echo "        expected: reason=canary_sandbox_failed exit_code=1"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
    echo "        output:   $output"
  fi

  rm -rf "$state_dir"
}

assert_canary_sandbox_failed_state

# -- #8016: the blocking bwrap probe must self-report --------------------------------
# The 2026-09-09 v0.264.6 rollback emitted exactly one journald line:
#   DEPLOY_ROLLBACK: bwrap sandbox non-functional in <registry>/<image>:v0.264.6
# and nothing else. `2>&1` inside the `if !` merged the probe's stderr into the
# script's stdout, which journald never sees, so the deploy rolled back leaving zero
# evidence of cause. These scenarios pin the fields that make the next occurrence
# self-diagnosing.
#
# Anchor discipline (cq-assert-anchor-not-bare-token): every assertion SELECTS the one
# line containing the rollback marker and then tests fields ON THAT LINE. A bare
# `grep -q err_chars` over the whole capture would pass on any line anywhere. A second
# DEPLOY_ROLLBACK emitter (canary-health) lives in the same file, which is why the
# selector is the full 'bwrap sandbox non-functional' phrase and never DEPLOY_ROLLBACK
# alone -- and why the match count is asserted to be exactly 1 rather than head -1'd
# (head -1 stops at the first match and makes the count assertion vacuous).
assert_blocking_probe_line() {
  local desc="$1" stderr_val="$2" rc_val="$3" sleep_val="$4"
  shift 4
  # remaining args: extended-regex field assertions applied to the SELECTED line
  TOTAL=$((TOTAL + 1))

  local d state_file logger_file output
  d=$(mktemp -d)
  state_file="$d/ci-deploy.state"
  logger_file="$d/logger.txt"
  : > "$logger_file"

  output=$(
    # These exports live INSIDE this subshell on purpose. Hoisting
    # MOCK_LOGGER_CAPTURE_FILE to file scope contaminates the four later scenarios
    # that arm their own capture file.
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="$stderr_val"
    export MOCK_BWRAP_FAIL_RC="$rc_val"
    [[ -n "$sleep_val" ]] && export MOCK_BWRAP_FAIL_SLEEP="$sleep_val"
    [[ -n "${MOCK_BWRAP_CSTATE:-}" ]] && export MOCK_BWRAP_CSTATE
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || true

  local marker='DEPLOY_ROLLBACK: bwrap sandbox non-functional'
  local hits line
  hits=$(grep -cF "$marker" "$logger_file" || true)

  if [[ "$hits" != "1" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc (expected exactly 1 rollback line, got $hits)"
    echo "        journald capture:"; sed 's/^/          /' "$logger_file"
    # A zero-count here usually means the deploy aborted BEFORE the probe; without the
    # deploy's own output there is no evidence of why (review finding, #8026).
    echo "        deploy output (tail):"; printf '%s\n' "$output" | tail -n 25 | sed 's/^/          /'
    rm -rf "$d"
    return
  fi

  # `|| true`: the count assertion above guarantees exactly one match, so grep cannot
  # exit non-zero here -- but under `set -e` a capture of a grep that CAN return 1 is
  # the lint-shell-capture-exit S1 class, and the linter cannot see the count guard.
  line=$(grep -F "$marker" "$logger_file" || true)

  local pat failed=0
  for pat in "$@"; do
    if ! printf '%s' "$line" | grep -cE -- >/dev/null "$pat"; then
      failed=1
      echo "  (missing field pattern: $pat)"
    fi
  done

  if [[ "$failed" == "0" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc"
    echo "        line: $line"
    echo "        deploy output (tail):"; printf '%s\n' "$output" | tail -n 25 | sed 's/^/          /'
  fi

  rm -rf "$d"
}

# INSTRUMENT CONTROL -- run FIRST, because every scenario below is scored through this
# helper. assert_blocking_probe_line decides its own pass/fail, which means it is disarmable
# INDEPENDENTLY of pass()/fail() and of any assertion-count floor: flipping its `failed=1` to
# `failed=0` silently voids every field anchor in four scenarios while TOTAL/PASS/FAIL still
# reconcile exactly. Measured -- that mutant survived the whole suite. This drives the helper
# with a pattern that CANNOT match and requires it to report failure.
assert_probe_helper_positive_control() {
  local _p0=$PASS _f0=$FAIL _t0=$TOTAL
  # Output suppressed: the inner call is SUPPOSED to fail, and an unsuppressed `FAIL:` line
  # here would be indistinguishable from a real failure to any log scanner.
  assert_blocking_probe_line \
    "(instrument control -- expected failure, unwound below)" \
    "bwrap: No permissions to create new namespace" 1 "" \
    'THIS_PATTERN_CANNOT_MATCH_ANY_ROLLBACK_LINE' >/dev/null 2>&1
  local _fired=$(( FAIL - _f0 ))
  # Unwind the control's own bookkeeping, then score the control itself.
  PASS=$_p0; FAIL=$_f0; TOTAL=$_t0
  TOTAL=$((TOTAL + 1))
  if [[ "$_fired" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 instrument control: assert_blocking_probe_line can still FAIL"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 instrument control: the helper did NOT fail on an unmatchable pattern"
    echo "        every #8016 field assertion below is therefore vacuous"
  fi
}
assert_probe_helper_positive_control

# Scenario 1 -- SPOKEN: the probe failed and said why. The message must ride the line.
MOCK_BWRAP_CSTATE=running assert_blocking_probe_line \
  "#8016 spoken: rc + message ride the rollback line" \
  "bwrap: No permissions to create new namespace" 1 "" \
  'rc=1' 'ms=[0-9]{1,3} ' 'cstate=running ' 'err_chars=[0-9]+' \
  'bwrap_err="[^"]*No permissions to create new namespace[^"]*"$'

# Scenario 2 -- SILENT: the ACTUAL production shape. Zero bytes, signalled rc.
# This is the scenario that makes the <empty> sentinel load-bearing: without it,
# "bwrap failed silently" and "we discarded the message" render identically, and
# that distinction IS the diagnosis.
# cstate is asserted HERE specifically: rc=137 with zero bytes is the exact production
# shape, and cstate is the only field that separates "the container died" from "bwrap
# itself failed". Asserting it anywhere else would leave that discrimination unpinned.
MOCK_BWRAP_CSTATE=exited assert_blocking_probe_line \
  "#8016 silent: rc=137 with zero output renders the <empty> sentinel" \
  "" 137 "" \
  'rc=137' 'ms=[0-9]{1,3} ' 'cstate=exited ' 'err_chars=0' 'bwrap_err="<empty>"$'

# Scenario 3 -- PASS-WITH-CHATTER: rc=0 but the probe wrote to stderr.
# The deploy must NOT roll back, so there must be NO rollback line at all.
assert_probe_pass_chatter_reemits() {
  TOTAL=$((TOTAL + 1))
  local d state_file logger_file
  d=$(mktemp -d); state_file="$d/ci-deploy.state"; logger_file="$d/logger.txt"; : > "$logger_file"
  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="bwrap: warning namespace fallback engaged"
    export MOCK_BWRAP_FAIL_RC=0
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local rb; rb=$(grep -cF 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$logger_file" || true)
  # The probe passed, so the deploy must not have rolled back for a sandbox reason,
  # and the chatter must still have been re-emitted rather than swallowed.
  # SANDBOX_PROBE_OK is the pass-path liveness marker: without it, "no bwrap line in
  # journald" is ambiguous across five states, and a probe that silently stopped running is
  # indistinguishable from a healthy fleet. Deleting it left the suite green.
  local ok; ok=$(grep -cF 'SANDBOX_PROBE_OK' "$logger_file" || true)
  # The OK line must carry the chatter itself as a quote-bounded, LAST bwrap_err field --
  # `err_chars>0` alone says only THAT bwrap spoke, and the stdout copy lands untagged in
  # the webhook leg where no literal can find it (review finding, #8026).
  local ok_line; ok_line=$(grep -F 'SANDBOX_PROBE_OK' "$logger_file" || true)
  local ok_err=0
  printf '%s' "$ok_line" | grep -cE 'err_chars=[0-9]+ bwrap_err="[^"]*namespace fallback engaged"$' >/dev/null && ok_err=1
  if [[ "$rb" == "0" ]] && [[ "$ok" == "1" ]] && [[ "$ok_err" == "1" ]] && printf '%s' "$output" | grep -cF 'namespace fallback engaged' >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 pass-with-chatter: no rollback, probe output re-emitted AND carried on the OK line"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 pass-with-chatter: no rollback, probe output re-emitted AND carried on the OK line"
    echo "        rollback_lines=$rb probe_ok_markers=$ok ok_line_carries_bwrap_err=$ok_err exit=$actual_exit"
    echo "        ok_line: $ok_line"
    echo "        output: $output"
  fi
  rm -rf "$d"
}
assert_probe_pass_chatter_reemits

# Scenario 4 -- PURITY: the security gate. The canary runs with --env-file, so the
# production secret set lives in its Config.Env and is re-injected into EVERY
# docker exec. Capturing the probe's stream therefore opens a path from container
# env -> journald -> Vector -> Better Stack. Nothing secret-shaped, and no control
# byte that could forge a second journald record, may survive to any sink.
#
# The token fixtures are built by CONCATENATION so no contiguous secret-shaped
# literal exists in this source file -- GitHub Push Protection scans the diff and
# blocks the push on a synthesized value with a real token shape, even though it is
# entirely fake (cq-test-fixtures-synthesized-only).
assert_probe_output_purity() {
  TOTAL=$((TOTAL + 1))
  local d state_file logger_file
  d=$(mktemp -d); state_file="$d/ci-deploy.state"; logger_file="$d/logger.txt"; : > "$logger_file"

  local dp_tok sk_tok jwt_tok wh_tok dirty
  dp_tok="dp.""st.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
  sk_tok="sk_""live_AAAAAAAAAAAAAAAAAAAAAAAA"
  jwt_tok="eyJ""hbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.AAAAAAAAAAAA"
  wh_tok="whsec_""AAAAAAAAAAAAAAAAAAAAAAAA"
  # CR (forges a second journald record), a double quote (breaks the quoted field),
  # a non-ASCII byte, and a leak canary that must never appear in any sink.
  # $'...' is required for the non-ASCII leg: bash does NOT expand \x escapes inside
  # "..." , so the previous form put the 12 literal ASCII chars `caf\xc3\xa9` in the
  # fixture and that leg tested nothing.
  dirty="SENTINEL_LEAK_CANARY $(printf 'a\rb') \"quoted\" "$'caf\xc3\xa9'" $dp_tok $sk_tok $jwt_tok $wh_tok"

  local output
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="$dirty"
    export MOCK_BWRAP_FAIL_RC=1
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || true

  local line problems=""
  line=$(grep -F 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$logger_file" || true)

  # Every raw token must be absent from BOTH sinks. This loop used to test only
  # $line while its comment claimed both -- and $output IS a sink: ci-deploy runs
  # under adnanh/webhook -v, so this script's stdout is captured and re-logged to
  # journald under SYSLOG_IDENTIFIER=webhook, which vector.toml allowlists. That
  # gap is exactly what let an unsanitized re-emit ship; the assertion that would
  # have caught it was the one asserting half of what it said.
  local t
  for t in "$dp_tok" "$sk_tok" "$jwt_tok" "$wh_tok"; do
    if printf '%s' "$line"   | grep -cF -- >/dev/null "$t"; then problems="$problems raw-token-in-journald"; fi
    if printf '%s' "$output" | grep -cF -- >/dev/null "$t"; then problems="$problems raw-token-in-stdout"; fi
  done
  # RETENTION, not absence. The canary is ordinary diagnostic text, and preserving
  # ordinary text is the sanitizer's JOB -- asserting its absence would demand
  # over-redaction. Every fixture here asserts a secret is REMOVED; without this
  # arm nothing catches _cred_err_tail becoming too aggressive and destroying the
  # diagnostic the whole change exists to produce. Direction axis, not content.
  if ! printf '%s' "$line" | grep -cF -- >/dev/null 'SENTINEL_LEAK_CANARY'; then
    problems="$problems diagnostic-text-destroyed-in-journald"
  fi
  # A CR must not survive into the journald line -- it would forge a second record.
  if printf '%s' "$line" | grep -c $'\r' >/dev/null; then problems="$problems CR-survived"; fi
  # The non-ASCII leg must ASSERT something (review finding, #8026): the two bytes of `é`
  # are blanked by `tr -c '[:print:]'` under LC_ALL=C, so no byte outside printable ASCII
  # may reach the journald line, and the `caf` prefix must survive as ordinary text.
  if LC_ALL=C grep -q '[^ -~]' <<<"$line"; then problems="$problems non-ascii-byte-in-journald"; fi
  if ! printf '%s' "$line" | grep -cF 'caf ' >/dev/null; then problems="$problems non-ascii-leg-shredded-neighbour"; fi
  # The field must remain parseable: bwrap_err is last, value carries no bare quote.
  if ! printf '%s' "$line" | grep -cE 'bwrap_err="[^"]*"$' >/dev/null; then problems="$problems err-field-unparseable"; fi

  if [[ -z "$problems" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 purity: no secret-shaped token, CR, or bare quote reaches any sink"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 purity: no secret-shaped token, CR, or bare quote reaches any sink"
    echo "        problems:$problems"
    echo "        line: $line"
  fi
  rm -rf "$d"
}
assert_probe_output_purity

# Scenario 5 -- TRUNCATION provenance. err_chars reports the PRE-sanitization length,
# so a 200-char field beside err_chars=4000 is visibly truncated. If err_chars were
# computed from the sanitized value it would report 200 beside a 200-char value and
# truncation would become permanently undetectable -- one field's provenance carries
# the whole property.
# The tail anchor is load-bearing twice over. `err_chars=4000` alone is computed from
# ${#BWRAP_ERR} and so is satisfied whether truncation happened or not (raising the clamp to
# 100000 passes) AND whether the helper keeps the head or the tail (the fixture is 4000
# identical X, so head and tail are indistinguishable by construction). Pinning a distinct
# TAILMARKER present + the head absent kills both mutants. The field is EXACTLY 200 chars
# (nothing in this fixture is redactable, so sanitized length == clamp): a `{1,200}` bound let
# a pre-clamp of 100 survive the battery, silently shrinking the diagnostic (#8026 review).
assert_blocking_probe_line \
  "#8016 truncation: err_chars is pre-sanitization AND the TAIL is what survives" \
  "HEADMARKER$(printf 'X%.0s' $(seq 1 4000))TAILMARKER" 1 "" \
  'err_chars=402[0-9]' 'bwrap_err="[^"]{200}"$' 'bwrap_err="[^"]*TAILMARKER"$'

# Scenario 6 -- SLOW: without this, ms has one value across the whole set and a
# hardcoded ms=0 would satisfy every other scenario. Bounded, never exact.
# 2.0s, not 1.1s: the fast scenarios now bound ms at <=3 digits (<1000), so the gap between
# fast-max and slow-min is 2x rather than touching, and no single hardcoded constant can
# satisfy both arms. A BOUND, never a pin -- pinning a wall-clock quantity would flake.
assert_blocking_probe_line \
  "#8016 slow probe: ms reflects real elapsed time (>=1000)" \
  "" 137 "2.0" \
  'ms=[1-9][0-9]{3,}'

# H4 -- the knobs must not leak into later scenarios. A hoisted export would
# contaminate the four later scenarios that arm their own MOCK_LOGGER_CAPTURE_FILE.
assert_probe_knobs_unset() {
  TOTAL=$((TOTAL + 1))
  if [[ -z "${MOCK_LOGGER_CAPTURE_FILE:-}" && -z "${MOCK_BWRAP_FAIL_STDERR:-}" \
     && -z "${MOCK_BWRAP_FAIL_RC:-}" && -z "${MOCK_BWRAP_FAIL_SLEEP:-}" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 probe scenario knobs did not leak to file scope"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 probe scenario knobs did not leak to file scope"
  fi
}
assert_probe_knobs_unset

# Production container start failure (after canary passes) -> reason=production_start_failed
assert_state_contains "production start failure writes reason=production_start_failed" \
  "production_start_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_RUN_FAIL_PROD=1"

# Note: no_handler is unreachable without modifying ci-deploy.sh (requires a
# component allowlisted in ALLOWED_IMAGES but missing from the case statement).
# Skipped per #2202 scope.

# Issue #2199 fix 1: initial "running" write must happen AFTER command parsing,
# so tag/component are populated (not empty strings).
# We snapshot the state file mid-deploy by making `df` (called after the initial
# "running" write) copy the live state file to a side location before returning.
assert_initial_running_has_tag() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"
  local snapshot="$state_dir/running.snapshot"

  local output actual_exit
  output=$(
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    # Redirect the plugin-seed bind-mount under MOCK_DIR so the seed block can
    # mkdir/find/cp/sentinel-write without needing /mnt/data on the runner.
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    # #5669: keep the cron-drain lease + state writes off /mnt/data and /var/run
    # on the runner unless the caller pinned them (drain tests do).
    if [[ -z "${CRON_DEPLOY_LEASE_FILE:-}" ]]; then
      export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    fi
    if [[ -z "${CRON_DRAIN_STATE_FILE:-}" ]]; then
      export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    fi
    export CI_DEPLOY_STATE="$state_file"
    export RUNNING_SNAPSHOT="$snapshot"
    create_base_mocks "$MOCK_DIR"

    # df runs immediately after the initial "running" write_state; snapshot state here.
    cat > "$MOCK_DIR/df" << 'MOCK'
#!/bin/bash
if [[ -n "${RUNNING_SNAPSHOT:-}" ]] && [[ -f "${CI_DEPLOY_STATE:-}" ]]; then
  cp "$CI_DEPLOY_STATE" "$RUNNING_SNAPSHOT"
fi
echo "Avail"
echo "20000000"
MOCK
    chmod +x "$MOCK_DIR/df"

    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ ! -f "$snapshot" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: initial running state snapshot was not captured"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  local snap_reason snap_exit snap_tag snap_component
  if command -v jq >/dev/null 2>&1; then
    snap_reason=$(jq -r '.reason // ""' "$snapshot" 2>/dev/null)
    snap_exit=$(jq -r '.exit_code // ""' "$snapshot" 2>/dev/null)
    snap_tag=$(jq -r '.tag // ""' "$snapshot" 2>/dev/null)
    snap_component=$(jq -r '.component // ""' "$snapshot" 2>/dev/null)
  else
    snap_reason=$(grep -oE '"reason":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
    snap_exit=$(grep -oE '"exit_code":-?[0-9]+' "$snapshot" | sed 's/.*://') || true
    snap_tag=$(grep -oE '"tag":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
    snap_component=$(grep -oE '"component":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
  fi

  if [[ "$snap_reason" == "running" ]] && [[ "$snap_exit" == "-1" ]] && \
     [[ "$snap_tag" == "v1.0.0" ]] && [[ "$snap_component" == "web-platform" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: initial running state has populated tag/component (tag=$snap_tag component=$snap_component)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: initial running state has populated tag/component"
    echo "        expected: reason=running exit_code=-1 tag=v1.0.0 component=web-platform"
    echo "        actual:   reason=$snap_reason exit_code=$snap_exit tag=$snap_tag component=$snap_component"
    echo "        snapshot: $(cat "$snapshot")"
  fi

  rm -rf "$state_dir"
}

assert_initial_running_has_tag

# Issue #2199 fix 3: a stale ${STATE_FILE}.final sentinel from a prior SIGKILLed
# run must not suppress the current run's failure reason. We pre-create the
# sentinel, trigger a known failure (low disk), and verify the explicit reason
# is still written (not silently dropped by the EXIT trap's "unhandled" guard).
assert_stale_sentinel_cleared() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"
  # Pre-create the stale sentinel as if a prior run was SIGKILLed.
  touch "${state_file}.final"

  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DF_LOW=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: stale sentinel test (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "insufficient_disk_space" ]] && [[ "$actual_exit_code" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: stale sentinel cleared; new run's explicit reason is preserved"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: stale sentinel cleared; new run's explicit reason is preserved"
    echo "        expected: reason=insufficient_disk_space exit_code=1"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
  fi

  rm -rf "$state_dir"
}

assert_stale_sentinel_cleared

# ADR-027 — pre-`docker run` single-replica assertion. When a leftover
# soleur-web-platform container is still running after docker stop|| rm
# masked a failure (|| true), the script must abort with a clear,
# ADR-027-referencing error rather than letting docker run produce a
# cryptic "name already in use".
echo ""
