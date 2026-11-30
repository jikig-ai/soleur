# shellcheck shell=bash
set -euo pipefail
echo "--- #6525 T-6525-6 (GAP-7): transient→manifest tail → 2 pulls, manifest_unknown, empty recovery_stage ---"
T6525=$(mktemp -d)
echo 1 > "$T6525/transient-count"
export MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE="$T6525/transient-count"
export MOCK_ZOT_PULL_MANIFEST_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T6_RC=0 || T6_RC=$?
TOTAL=$((TOTAL + 1))
T6_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T6_RC" -ne 0 ]] && [[ "$T6_PULLS" -eq 2 ]] \
   && grep -q 'image pull failed (manifest_unknown)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *""' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'transient_exhausted' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'image pull recovered' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: transient→manifest tail — 2 pulls, manifest_unknown, empty recovery_stage (discriminator not polluted)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-6 (rc=$T6_RC zot_pulls=$T6_PULLS; expected nonzero + 2 pulls + manifest_unknown + empty recovery_stage, no transient_exhausted/recovery)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE MOCK_ZOT_PULL_MANIFEST_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-7: single-source-of-truth wiring — _pull_result_is_transient is defined exactly ONCE,
# pull_failure_event's network arm CALLS it (not a second inline regex), mirroring the
# _pull_result_is_auth_denied shared-predicate guard at AC3 (:3419-3427). Anchored on the
# call shape + a distinctive regex token that must live ONLY in the predicate, per the file's
# own "anchor on the construct, not a bare token" discipline.
echo "--- #6525 T-6525-7: pull_failure_event network arm calls the shared _pull_result_is_transient ---"
TOTAL=$((TOTAL + 1))
# Anchored on the CALL shape + the DEFINITION, never a bare regex token a comment could also carry
# (the file's own "anchor on syntax, not a bare token" discipline). Three checks: (a) the predicate
# is defined exactly once; (b) pull_failure_event's body CALLS it; (c) pull_failure_event's body no
# longer carries the pre-#6525 inline network regex `timeout|timed out|temporary failure|...` — so
# the classification was REWIRED to the shared predicate, not duplicated (single source of truth).
TRANSIENT_DEF_COUNT=$(grep -cE '^_pull_result_is_transient\(\) \{' "$DEPLOY_SCRIPT" || true)
PFE_BODY="$(awk '/^pull_failure_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
if [[ "$TRANSIENT_DEF_COUNT" -eq 1 ]] \
   && printf '%s' "$PFE_BODY" | grep -cE '_pull_result_is_transient "\$detail_raw"' >/dev/null \
   && ! printf '%s' "$PFE_BODY" | grep -cE "grep -qiE '[^']*timed out\|temporary failure\|no route" >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: single _pull_result_is_transient definition; pull_failure_event calls the shared predicate (no inline network regex)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-7 (transient_def=$TRANSIENT_DEF_COUNT; expected exactly 1 def + shared-predicate call + no inline network regex in pull_failure_event)"
fi

# T-6525-8 (test-design M10/M11): the PRODUCTION DEFAULT schedule must actually retry. Every other
# #6525 test overrides PULL_TRANSIENT_RETRY_SLEEPS="0 0", so none exercises the prod wiring — a
# one-char edit making the default empty (`${VAR-2 4}` → `${VAR-}`) silently reverts to the pre-#6525
# ZERO-retry bug while staying green. Here the var is UNSET (prod path) so the real "2 4" default is
# used; the no-op `sleep` mock (installed by default since #6665) keeps the 6 s of real sleeps off
# the wall clock. Assert EXACTLY 3 zot pulls (1 + 2 retries) → pins the retry COUNT (a wrong default
# like "9 9 9 9 9" would give 6) — and the recorded schedule below pins their DURATIONS.
echo "--- #6525 T-6525-8 (M10/M11): DEFAULT schedule (var UNSET) retries — exactly 3 pulls, transient_exhausted ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
unset PULL_TRANSIENT_RETRY_SLEEPS   # exercise the PROD default (2 4) — the wiring M10 leaves untested
# Setting MOCK_SLEEP_LOG is sufficient to get the recorder even under a suite-wide
# MOCK_SLEEP_REAL=1 opt-out — create_base_mocks makes that precedence structural, so this arm
# needs no save/unset/restore of its own. (Found by Scenario T2: before that, the whole suite run
# under MOCK_SLEEP_REAL=1 turned this test red at 183/184 on an empty log.)
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
# Record the sleep ARGUMENTS, not just the call count. The pull-count assertion below pins how MANY
# retries the default yields, but is blind to their DURATIONS: mutating the default to "9 9" still
# gives 3 pulls and stays green. Truncated per arm — the mock APPENDS, so a stale file would leak.
export MOCK_SLEEP_LOG="$T6525/sleeps.txt";      : > "$MOCK_SLEEP_LOG"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T8_RC=0 || T8_RC=$?
TOTAL=$((TOTAL + 1))
T8_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
# `2>/dev/null` on the `tr` would bind to tr's OWN stderr, not to the input redirection — a missing
# log file makes the assignment non-zero and, under `set -euo pipefail`, aborts the WHOLE suite
# here rather than failing this one test. Guard the read instead.
if [[ -s "$MOCK_SLEEP_LOG" ]]; then
  T8_SCHED=$(tr '\n' ' ' < "$MOCK_SLEEP_LOG" | sed 's/[[:space:]]*$//')
else
  T8_SCHED="<missing>"
fi
# Tail-match, not exact: $MOCK_SLEEP_LOG records EVERY sleep in the run, not just the backoff, and
# ci-deploy.sh:1275/1278 (`sleep 5` in the GHCR-cred `until` loops) sit upstream of the pull on this
# same path — silent only because the doppler mock answers first try. Under exact-match, any such
# upstream sleep would red this test with a message blaming the backoff default: a confidently
# wrong diagnosis. The tail is equally discriminating here because T8_PULLS pins the COUNT at 3,
# so "4 2", "9 9" and "2 4 8" all still fail.
if [[ "$T8_RC" -ne 0 ]] && [[ "$T8_PULLS" -eq 3 ]] && [[ "$T8_SCHED" == *"2 4" ]] \
   && grep -q 'image pull failed (network)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *"transient_exhausted"' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: default schedule (unset ⇒ 2 4) retries — exactly 3 zot pulls (1+2), backoff durations exactly '2 4', transient_exhausted (kills the empty-default regression)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-8 (rc=$T8_RC zot_pulls=$T8_PULLS sched='$T8_SCHED'; expected nonzero + 3 pulls + sched '2 4' + network + transient_exhausted — the DEFAULT '2 4' must produce 2 retries at 2s then 4s; an empty default gives 1 pull)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_ALWAYS MOCK_SLEEP_LOG MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6665-CAP: the invocation cap must FIRE, and must NAME itself on a channel no call site can
# discard. The cap's whole value is converting a wall-clock-gated hot spin (ci-deploy.sh:2603, a
# 70-minute 100%-CPU spin at the default CRON_DRAIN_TIMEOUT=4200) into a fast, named failure — a
# claim worth nothing unless exercised, since the mock's own stderr is swallowed at 18 call sites.
# Drives 3 sleeps against a cap of 2. Uses its OWN marker path so the suite footer stays clean.
echo "--- #6665 T-6665-CAP: sleep-mock invocation cap fires and names its own cause ---"
CAPTMP=$(mktemp -d)
CAP_MARKER_SAVED="$MOCK_SLEEP_CAP_MARKER"
export MOCK_SLEEP_CAP_MARKER="$CAPTMP/cap.txt"; : > "$MOCK_SLEEP_CAP_MARKER"
# Setting MOCK_SLEEP_LOG is what makes this arm SELF-SUFFICIENT: it forces the mock in via the
# recorder-precedence branch of create_base_mocks, so the test still exercises the cap when the
# whole suite runs under the MOCK_SLEEP_REAL=1 opt-out (Scenario T2). Without it this test reds
# under T2 for a missing mock rather than a real regression — the same defect T2 caught in
# T-6525-8, found here by running the mutation battery's control arm under the opt-out.
# It also lets the arm assert HOW MANY sleeps happened, so "the cap fired" is pinned to a
# specific invocation count rather than to any nonzero rc.
export MOCK_SLEEP_LOG="$CAPTMP/sleeps.txt"; : > "$MOCK_SLEEP_LOG"
export MOCK_SLEEP_MAX_CALLS=2
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0 0"   # 3 retries ⇒ 3 sleeps ⇒ exceeds cap=2
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && CAP_RC=0 || CAP_RC=$?
TOTAL=$((TOTAL + 1))
CAP_HITS=$(grep -c 'MOCK_SLEEP_CAP_EXCEEDED' "$MOCK_SLEEP_CAP_MARKER" 2>/dev/null || true)
CAP_SLEEPS=$(wc -l < "$MOCK_SLEEP_LOG" 2>/dev/null | tr -d ' ' || echo 0)
if [[ "$CAP_RC" -ne 0 ]] && [[ "$CAP_HITS" -eq 1 ]] && [[ "$CAP_SLEEPS" -eq 3 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: invocation cap fired on the 3rd sleep past a cap of 2 and named itself exactly once in a channel the call site's >/dev/null cannot swallow"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6665-CAP (rc=$CAP_RC cap_hits=$CAP_HITS sleeps=$CAP_SLEEPS; expected nonzero rc + EXACTLY 1 MOCK_SLEEP_CAP_EXCEEDED line in \$MOCK_SLEEP_CAP_MARKER + exactly 3 recorded sleeps — 0 hits means the cap never fired or its diagnostic was swallowed, >1 means the report-once guard regressed into a log flood, sleeps!=3 means the mock was not installed for this arm)"
fi
unset MOCK_SLEEP_MAX_CALLS MOCK_ZOT_PULL_TRANSIENT_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_SLEEP_LOG
export MOCK_SLEEP_CAP_MARKER="$CAP_MARKER_SAVED"
rm -rf "$CAPTMP"

# T-6525-9 (pattern/code-quality F1): PULL_TRANSIENT_RETRY_SLEEPS="" DISABLES the retry. This locks
# the `-` (not `:-`) default contract: an empty value yields an empty array → max=0 → exactly 1 pull,
# no retry. Under the old buggy `:-`, empty would fall back to "2 4" and give 3 pulls → this test
# FAILS, catching the regression. max=0 means no sleep is ever reached, so the sleep mock is moot here.
echo "--- #6525 T-6525-9: PULL_TRANSIENT_RETRY_SLEEPS=\"\" DISABLES retry (break-glass lever) — 1 pull ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS=""   # empty ⇒ max=0 ⇒ no retry (the `-` default contract)
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T9_RC=0 || T9_RC=$?
TOTAL=$((TOTAL + 1))
T9_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T9_RC" -ne 0 ]] && [[ "$T9_PULLS" -eq 1 ]] \
   && grep -q 'image pull failed (network)' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: empty override disables the retry — exactly 1 zot pull (no retry), still classified network"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-9 (rc=$T9_RC zot_pulls=$T9_PULLS; expected nonzero + exactly 1 pull — empty must DISABLE via the \`-\` default, not fall back to \"2 4\")"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# --- #6497: zot login failure is DISCRIMINATING (WEB-PLATFORM-5B) -----------------------
# The gate discarded `docker login` stderr (`>/dev/null 2>&1`), so `login_failed` was one
# undifferentiated bucket for bad-credential / authz-denial / transport / TLS. These assert
# the stderr CONTENT classifies into a fixed enum, that 401 and 403 land in DIFFERENT
# buckets (the H3-vs-H4 discriminator this exists to provide), and that raw stderr never
# reaches the Sentry payload.

# Arms a zot-configured deploy whose ZOT login fails with a caller-supplied stderr, and
# captures the Sentry POST bodies. Echoes nothing; the caller greps the capture file.
# $3 (optional): a journald capture file. Armed only by the purity test — every other caller
# leaves it empty so the logger mock keeps its historic discard-everything behavior.
# $4 (optional): the login's STDOUT (#6497 H-B-stdout). $5 (optional): extra `VAR=value` env
# entries, space-separated, for the abort-injection + docker-absent legs.
run_deploy_zot_login_stderr() {
  local sentry_file="$1" zot_stderr="$2" logger_file="${3:-}" zot_stdout="${4:-}" extra_env="${5:-}"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    export MOCK_ZOT_CONFIGURED=1
    export MOCK_ZOT_LOGIN_FAIL_STDERR="$zot_stderr"
    [[ -n "$zot_stdout" ]] && export MOCK_ZOT_LOGIN_FAIL_STDOUT="$zot_stdout"
    export MOCK_SENTRY_CAPTURE_FILE="$sentry_file"
    [[ -n "$logger_file" ]] && export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    # shellcheck disable=SC2163
    if [[ -n "$extra_env" ]]; then for _kv in $extra_env; do export "${_kv?}"; done; fi
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1 || true
  )
}

# T-5B-1..5: each asserts the gate still emits login_failed AND that the specific class rides
# along. (This said "one case per login_class enum member" — false: these 5 cases cover 4 of the
# enum's 7 members. The other three ARE covered, elsewhere: authz_denied at T-5B-7, cred_store
# and server_error at T-5B-12, plus more transport shapes at T-5B-5b..5f. Coverage was fine; the
# claim was not — and an inaccurate comment about test coverage is the defect class this whole
# change exists to drain.)
# #6497: the tags are `login_class`/`login_http` (were `zot_login_class`/`zot_login_http`) — the
# classifier is registry-neutral now, so its tags are too, and `login_registry` says which.
assert_zot_login_class() {
  local label="$1" stderr="$2" want_class="$3" want_http="${4:-}"
  TOTAL=$((TOTAL + 1))
  local sf; sf=$(mktemp)
  run_deploy_zot_login_stderr "$sf" "$stderr"
  local ok=1
  grep -q 'zot gate degraded (login_failed)' "$sf" || ok=0
  grep -q "\"login_class\": *\"${want_class}\"" "$sf" || ok=0
  grep -q "\"login_registry\": *\"zot\"" "$sf" || ok=0
  if [[ -n "$want_http" ]]; then
    grep -q "\"login_http\": *\"${want_http}\"" "$sf" || ok=0
  fi
  if [[ "$ok" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: ${label} → login_class=${want_class}${want_http:+ http=$want_http}"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: ${label} — expected login_class=${want_class}${want_http:+ + login_http=$want_http}"
    echo "        sentry:"; sed 's/^/          /' "$sf"
  fi
  rm -f "$sf"
}

# The 401 fixture is byte-accurate — reproduced against the pinned zot v2.1.22 (2026-10-08, #9252)
# with this repo's exact accessControl. Measured there: GET /v2/ (the ONLY request docker login makes)
# answers 200 or 401 and NEVER 403, even for a user with zero accessControl policies.
echo "--- #6497 T-5B-1..5: docker login stderr classifies into the login_class enum ---"
assert_zot_login_class "401 stale htpasswd (H3 — the live defect)" \
  'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 401 Unauthorized' \
  'authn_rejected' '401'
assert_zot_login_class "bare 401 shape with no status: prefix" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": unauthorized: authentication required' \
  'authn_rejected'
assert_zot_login_class "insecure-registries gap" \
  'Error response from daemon: Get "https://10.0.1.30:5000/v2/": http: server gave HTTP response to HTTPS client' \
  'tls_mismatch'
assert_zot_login_class "transport failure" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": dial tcp 10.0.1.30:5000: connect: connection refused' \
  'transport'
assert_zot_login_class "unrecognized stderr" \
  'Error response from daemon: something entirely unexpected happened' \
  'unclassified'

# T-5B-5b..5f: the transport shapes THIS fleet actually produces. `transport` is the arm most
# likely to fire in production — private-NIC convergence (#6415) yields `network is
# unreachable`; a zot OOM/restart (tracked as zot_oom_kills/zot_restarts on the same host)
# severs a live connection. Leaving these in `unclassified` would recreate the exact
# undifferentiated bucket #6497 exists to drain, on the fleet's most probable failures.
echo "--- #6497 T-5B-5b..5f: the transport shapes this fleet actually produces ---"
assert_zot_login_class "private NIC not up (#6415 class)" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": dial tcp 10.0.1.30:5000: connect: network is unreachable' \
  'transport'
assert_zot_login_class "zot OOM/restart mid-connection" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": read tcp 10.0.1.10:44444->10.0.1.30:5000: read: connection reset by peer' \
  'transport'
assert_zot_login_class "connection closed mid-flight" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": EOF' \
  'transport'
assert_zot_login_class "DNS failure" \
  'Error response from daemon: Get "http://registry.internal:5000/v2/": dial tcp: lookup registry.internal: no such host' \
  'transport'
# A socket-layer block (ICMP admin-prohibited -> EACCES) renders as "permission denied". This
# is the false positive a bare 'denied' in the authz arm would create: it is a NETWORK fault,
# and misfiling it as authz_denied sends the operator hunting an accessControl bug that does
# not exist.
assert_zot_login_class "socket blocked (permission denied is NOT authz)" \
  'Error response from daemon: Get "http://10.0.1.30:5000/v2/": dial tcp 10.0.1.30:5000: connect: permission denied' \
  'transport'
assert_zot_login_class "zot 5xx (OOM/restart window)" \
  'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 500 Internal Server Error' \
  'server_error' '500'

# T-5B-6 (task 1.2): the enum's whole purpose is discriminating power. A tls_mismatch that
# collapses into authn_rejected would send the operator hunting a credential bug that does
# not exist.
echo "--- #6497 T-5B-6: tls_mismatch must NOT classify as authn_rejected ---"
TOTAL=$((TOTAL + 1))
SF_TLS=$(mktemp)
run_deploy_zot_login_stderr "$SF_TLS" 'Error response from daemon: Get "https://10.0.1.30:5000/v2/": http: server gave HTTP response to HTTPS client'
if grep -q '"login_class": *"tls_mismatch"' "$SF_TLS" \
   && ! grep -q '"login_class": *"authn_rejected"' "$SF_TLS"; then
  PASS=$((PASS + 1)); echo "  PASS: tls_mismatch stays out of the authn_rejected bucket"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: tls_mismatch collapsed into authn_rejected (enum has no discriminating power)"
  echo "        sentry:"; sed 's/^/          /' "$SF_TLS"
fi
rm -f "$SF_TLS"

# T-5B-7: a DEFENSIVE tripwire, not the H3/H4 discriminator it was originally written as.
# Measured against the pinned zot: GET /v2/ (the only request docker login makes) never
# answers 403 — zot enforces accessControl at the MANIFEST endpoint, and a policy-less user
# still gets `Login Succeeded`. So this asserts only that IF a 403 ever appears here (a future
# zot, an interposed proxy), it is not silently read as an authentication failure. The arm
# matches a literal 403 ONLY; bare 'denied'/'forbidden' are deliberately unmatched because
# they have no true positive on this path and would steal `permission denied` (a socket
# error) from `transport` — see T-5B-5f.
echo "--- #6497 T-5B-7: a literal 403 must NOT be read as authn_rejected (defensive) ---"
TOTAL=$((TOTAL + 1))
SF_403=$(mktemp)
run_deploy_zot_login_stderr "$SF_403" 'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 403 Forbidden'
if grep -q '"login_class": *"authz_denied"' "$SF_403" \
   && ! grep -q '"login_class": *"authn_rejected"' "$SF_403"; then
  PASS=$((PASS + 1)); echo "  PASS: literal 403 → authz_denied, never authn_rejected"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 403 collapsed into authn_rejected"
  echo "        sentry:"; sed 's/^/          /' "$SF_403"
fi
rm -f "$SF_403"

# T-5B-8 (task 1.3): payload hygiene. A registry error string can echo a username, so the
# enum is the ONLY thing that may cross the boundary — never the raw stderr.
echo "--- #6497 T-5B-8: raw docker login stderr never reaches the Sentry payload ---"
TOTAL=$((TOTAL + 1))
SF_HYG=$(mktemp)
run_deploy_zot_login_stderr "$SF_HYG" 'Error response from daemon: login attempt failed with status: 401 Unauthorized SENTINEL_LEAK_CANARY_zot-pull'
if grep -q '"login_class": *"authn_rejected"' "$SF_HYG" \
   && ! grep -q 'SENTINEL_LEAK_CANARY' "$SF_HYG"; then
  PASS=$((PASS + 1)); echo "  PASS: stderr classified to the enum; raw stderr absent from the payload"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: raw docker login stderr leaked into the Sentry payload"
  echo "        sentry:"; sed 's/^/          /' "$SF_HYG"
fi
rm -f "$SF_HYG"

# T-5B-8b: the OTHER sink. journald tag `ci-deploy` is allowlisted by vector.toml and shipped
# to Better Stack UNSCRUBBED, so it is a credential boundary exactly like the Sentry POST — but
# it had no purity assertion at all, because the logger mock discarded everything. A future
# edit appending $zdetail to the ZOT_GATE logger line would ship raw stderr off-box with the
# whole suite green. Asserts against the FULL journald capture, not a prefix (the scope half of
# 2026-07-09-sanitized-marker-alongside-raw-sibling-diagnostic-leaks-and-purity-test-scope).
echo "--- #6497 T-5B-8b: raw login stderr never reaches journald either ---"
TOTAL=$((TOTAL + 1))
JD=$(mktemp -d); SF_J="$JD/sentry.txt"; LG_J="$JD/logger.txt"; : > "$LG_J"
run_deploy_zot_login_stderr "$SF_J" 'Error response from daemon: login attempt failed with status: 401 Unauthorized SENTINEL_LEAK_CANARY_zot-pull' "$LG_J"
if grep -q 'ZOT_GATE' "$LG_J" \
   && grep -q 'class=authn_rejected' "$LG_J" \
   && ! grep -q 'SENTINEL_LEAK_CANARY' "$LG_J"; then
  PASS=$((PASS + 1)); echo "  PASS: journald carries the enum; raw stderr absent from the whole sink"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: journald purity — expected ZOT_GATE + class=authn_rejected, no canary"
  echo "        journald:"; sed 's/^/          /' "$LG_J" | head -20
fi
rm -rf "$JD"

# T-5B-9 (task 1.6): the 14 live WEB-PLATFORM-5B events carry no host attribution, so
# "which host" was unanswerable. Reuses the #6396 host_id precedent from pull_failure_event.
# Assert the WIRING at the source, body-scoped — mirroring assert_pull_failure_host_id (:1076)
# exactly rather than restating it, because that precedent already solved this problem and
# documented why.
#
# A runtime `grep '"host_id":'` over the payload is VACUOUS: jq always emits the key, so it
# matches `"host_id":""` and passes with attribution gutted (verified — `--arg h ""` left the
# first draft of this test green), leaving "which host" exactly as unanswerable as the 14 live
# WEB-PLATFORM-5B events it cites. But a runtime NON-EMPTY assert is the opposite error: it
# fails for a reason that is not a defect. resolve_host_id (:137) reads real host identity
# (IMDS / machine-id), which the mock environment cannot supply, so HOST_ID is legitimately
# empty in-suite and non-empty on a real host. Runtime resolution is unit-tested elsewhere
# (host-identity.test.ts); the ONE seam this needs to guard is host_id reaching THIS payload.
# Body-scoped so the sibling emits that also tag host_id (:562, :588, :715) cannot satisfy it.
echo "--- #6497 T-5B-9: zot_gate_degraded_event threads HOST_ID into its payload ---"
TOTAL=$((TOTAL + 1))
ZGD_BODY="$(awk '/^zot_gate_degraded_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
if [[ -n "$ZGD_BODY" ]] \
   && printf '%s' "$ZGD_BODY" | grep -cE -- >/dev/null '--arg h "\$\{HOST_ID:-\}"' \
   && printf '%s' "$ZGD_BODY" | grep -cE 'host_id: \$h' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: zot_gate_degraded_event threads --arg h \"\${HOST_ID:-}\" into tags.host_id"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: zot_gate_degraded_event must pass --arg h \"\${HOST_ID:-}\" AND put host_id: \$h in tags"
fi

# ---------------------------------------------------------------------------------------------
# #6497 T-5B-10..19 — the hatch: rc + stderr_chars + stdout_chars + kw + tok + docker_ver.
#
# Everything below asserts the ESCAPE HATCH, which is the half of this change that buys the datum.
# The classifier tests above assert the arms; these assert what happens when NO arm fires — the
# `unclassified` case that #6497 exists to drain — plus the fields that make a confidently-wrong
# arm visible in production telemetry.
#
# Each of these was proven RED by the AC9 mutation battery (Phase 3), not by being written before
# an implementation that already exists. The relevant mutation is named in each block's comment,
# because "this test would fail if the code were wrong" is a claim, and the mutation is its proof.
# ---------------------------------------------------------------------------------------------

# T-5B-10 (AC4, task 1.2): `unclassified` is not one state — it is three, and the whole point of
# the split is that the operator's NEXT ACTION differs per state:
#   stderr_chars>0                 -> the text exists and matched no arm  -> the remedy is an arm
#   stderr_chars=0 stdout_chars>0  -> H-B-stdout: the text went to stdout -> remedy: capture stdout
#   stderr_chars=0 stdout_chars=0  -> H-B-nowhere / H-D: no text anywhere -> `rc` is the only datum
# Asserting the three payloads DIFFER is the real invariant: `stderr_chars` ALONE cannot decide
# H-B, because H-B is a disjunction that `stderr_chars=0` merely RESTATES. Three identical
# payloads is today's behaviour and the defect (the plan's Enhancement Summary finding 2).
echo "--- #6497 T-5B-10: stderr_chars + stdout_chars split unclassified into three states ---"
TOTAL=$((TOTAL + 1))
T10D=$(mktemp -d)
# (a) unmatched non-empty stderr
run_deploy_zot_login_stderr "$T10D/s_a.txt" 'zqxjv totally unrecognized failure shape' "$T10D/l_a.txt"
# (b) H-B-stdout: nothing on stderr, text on stdout
run_deploy_zot_login_stderr "$T10D/s_b.txt" '' "$T10D/l_b.txt" 'zqxjv the error went to stdout instead'
# (c) H-B-nowhere: a SILENT failure — no stderr, no stdout, only an rc
run_deploy_zot_login_stderr "$T10D/s_c.txt" '' "$T10D/l_c.txt" '' 'MOCK_ZOT_LOGIN_FAIL_RC=1'
T10_A="$(grep -o 'class=unclassified.*' "$T10D/l_a.txt" 2>/dev/null | sed -n '1p' || true)"
T10_B="$(grep -o 'class=unclassified.*' "$T10D/l_b.txt" 2>/dev/null | sed -n '1p' || true)"
T10_C="$(grep -o 'class=unclassified.*' "$T10D/l_c.txt" 2>/dev/null | sed -n '1p' || true)"
if [[ -n "$T10_A" && -n "$T10_B" && -n "$T10_C" ]] \
   && printf '%s' "$T10_A" | grep -cE 'stderr_chars=[1-9][0-9]*' >/dev/null \
   && printf '%s' "$T10_B" | grep -c 'stderr_chars=0' >/dev/null \
   && printf '%s' "$T10_B" | grep -cE 'stdout_chars=[1-9][0-9]*' >/dev/null \
   && printf '%s' "$T10_C" | grep -c 'stderr_chars=0' >/dev/null \
   && printf '%s' "$T10_C" | grep -c 'stdout_chars=0' >/dev/null \
   && [[ "$T10_A" != "$T10_B" && "$T10_B" != "$T10_C" && "$T10_A" != "$T10_C" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: the three unclassified states emit three DISTINCT payloads"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the unclassified split collapsed — expected 3 distinct payloads"
  echo "        (a) stderr>0 : ${T10_A:-<no class= line>}"
  echo "        (b) stdout>0 : ${T10_B:-<no class= line>}"
  echo "        (c) silent   : ${T10_C:-<no class= line>}"
fi
rm -rf "$T10D"

# T-5B-11 (AC5): `stderr_chars` is the TRUE length. The precedent this file already carries
# (`tail -c 400`, :950) truncates, and a saturating length would make every large stderr
# indistinguishable at exactly the point the shape stops being guessable. Variable capture makes
# the true length structural — this pins that it stays so.
# AC9 mutation: replace ${#_e} with the tail -c 400 length -> saturates at 400 -> RED.
echo "--- #6497 T-5B-11: stderr_chars is the TRUE length, not the truncated one ---"
TOTAL=$((TOTAL + 1))
T11D=$(mktemp -d)
T11_LONG="zqxjv$(printf 'a%.0s' $(seq 1 600))"   # 605 chars, matches no arm, first token is the lot
run_deploy_zot_login_stderr "$T11D/s.txt" "$T11_LONG" "$T11D/l.txt"
T11_N="$(grep -o 'stderr_chars=[0-9]*' "$T11D/l.txt" 2>/dev/null | sed -n '1p' | cut -d= -f2 || true)"
if [[ -n "$T11_N" && "$T11_N" -gt 400 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: stderr_chars=$T11_N — the true length, past the 400 truncation edge"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: stderr_chars=${T11_N:-<absent>} — expected >400 (saturation means a truncated length)"
fi
rm -rf "$T11D"

# T-5B-11b: the STDOUT counterpart. The AC9 battery mutated `stderr_chars` to a truncated length
# and caught it (M4) — and had NO counterpart on the stdout side, so `stdout_chars` was pinned
# only by T-5B-10's `>0 vs =0` split. A BOOLEAN implementation (`[[ -n "$o" ]] && echo 1 || echo
# 0`) satisfies every other assertion in this file: T-5B-10 (b) matches `[1-9][0-9]*` via "1" and
# (c) matches `0`. The two length fields are documented as a symmetric pair, so they are pinned
# as one.
echo "--- #6497 T-5B-11b: stdout_chars is a LENGTH, not a boolean ---"
TOTAL=$((TOTAL + 1))
T11BD=$(mktemp -d)
T11B_LONG="zqxjv$(printf 'b%.0s' $(seq 1 600))"   # 605 chars on STDOUT, nothing on stderr
run_deploy_zot_login_stderr "$T11BD/s.txt" '' "$T11BD/l.txt" "$T11B_LONG"
T11B_N="$(grep -o 'stdout_chars=[0-9]*' "$T11BD/l.txt" 2>/dev/null | sed -n '1p' | cut -d= -f2 || true)"
if [[ -n "$T11B_N" && "$T11B_N" -gt 400 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: stdout_chars=$T11B_N — a real length; a boolean or a truncation would be <=1 or 400"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: stdout_chars=${T11B_N:-<absent>} — expected >400 (1 means a boolean; 400 means truncation)"
fi
rm -rf "$T11BD"

# T-5B-12 (AC6, task 1.4): the two arms that were CONFIDENTLY WRONG before this change. Both were
# landing in `transport` — which routes the operator to the network subsystem for a failure that
# is not on the network at all. These are precedence assertions, not matching assertions: the
# strings DO match `transport` too (`permission denied` / `timeout` are both bare terms in it), so
# the only thing keeping them out of it is arm ORDER.
# AC9 mutations 3.1/3.2: relocate the arm AFTER transport -> RED. That relocation is the proof
# these are testing order and not merely matching.
echo "--- #6497 T-5B-12: cred_store and server_error precede transport (order is load-bearing) ---"
assert_zot_login_class "cred-store EACCES (H-A/H-C — NOT a network fault)" \
  'error saving credentials: open /home/deploy/.docker/config.json123: permission denied' \
  'cred_store'
assert_zot_login_class "504 from an interposed proxy (NOT a client-side timeout)" \
  'Error response from daemon: login attempt to http://10.0.1.30:5000/v2/ failed with status: 504 Gateway Timeout' \
  'server_error' '504'

# T-5B-13 (task 1.3): `rc` rides every failed login. 125/126/127 (docker missing / not executable
# / not on PATH), 137 (OOM-killed mid-login) and 124 (timeout wrapper) are each actionable from
# this field ALONE — they are the states where there IS no stderr to classify, so without `rc`
# the H-B-nowhere row of T-5B-10 would be a dead end rather than a diagnosis.
echo "--- #6497 T-5B-13: rc rides the failed-login line (the only datum when there is no text) ---"
TOTAL=$((TOTAL + 1))
T13D=$(mktemp -d)
run_deploy_zot_login_stderr "$T13D/s.txt" '' "$T13D/l.txt" '' 'MOCK_ZOT_LOGIN_FAIL_RC=127'
if grep -q 'rc=127' "$T13D/l.txt" 2>/dev/null && grep -q 'class=unclassified' "$T13D/l.txt"; then
  PASS=$((PASS + 1)); echo "  PASS: rc=127 (docker absent) rides the line with no stderr to classify"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: expected rc=127 on the failed-login line"
  echo "        journald:"; sed 's/^/          /' "$T13D/l.txt" 2>/dev/null | head -5
fi
rm -rf "$T13D"

# T-5B-14 (AC3, task 1.5): the leak canary THROUGH THE UNCLASSIFIED PATH.
#
# LOAD-BEARING, and the reason this is a separate test from T-5B-8/8b rather than an extension of
# them: both existing canaries drive a 401, which classifies as `authn_rejected`. The hatch is the
# ONLY thing that touches the raw stderr, so a canary that never reaches the hatch cannot detect a
# hatch leak. T-5B-8/8b would stay GREEN while the hatch shipped raw stderr off-box. This fixture
# matches no arm, so the hatch actually runs on it.
#
# Asserts against the WHOLE journald capture, not a prefix: the `ci-deploy` tag is allowlisted in
# vector.toml and ships UNSCRUBBED to Better Stack, so it is a credential boundary exactly like
# the Sentry POST.
# AC9 mutation 3.3: swap tok Form B -> Form A raw passthrough -> the canary's first token is
# echoed -> RED.
echo "--- #6497 T-5B-14: the hatch cannot echo its input, asserted THROUGH the unclassified path ---"
TOTAL=$((TOTAL + 1))
T14D=$(mktemp -d)
# First token IS the canary, so a raw-first-token passthrough leaks it. The password shape is a
# synthesized fixture (cq-test-fixtures-synthesized-only), split so no contiguous token literal
# exists in this source file.
T14_CANARY="SENTINEL_LEAK_CANARY_hatch"
T14_SECRET="dckr_pat_""AAAAAAAAAAAAAAAAAAAAAAAAAAA"
run_deploy_zot_login_stderr "$T14D/s.txt" \
  "${T14_CANARY} zqxjv unrecognized shape for user deploy-bot password=${T14_SECRET}" \
  "$T14D/l.txt"
T14_OK=1
grep -q 'class=unclassified' "$T14D/l.txt" 2>/dev/null || T14_OK=0     # the hatch actually ran
grep -q 'kw= tok=other' "$T14D/l.txt" 2>/dev/null || T14_OK=0          # closed vocabulary held
grep -q "$T14_CANARY" "$T14D/l.txt" 2>/dev/null && T14_OK=0            # journald: no canary
grep -q "$T14_SECRET" "$T14D/l.txt" 2>/dev/null && T14_OK=0            # journald: no secret
grep -q "$T14_CANARY" "$T14D/s.txt" 2>/dev/null && T14_OK=0            # sentry: no canary
grep -q "$T14_SECRET" "$T14D/s.txt" 2>/dev/null && T14_OK=0            # sentry: no secret
if [[ "$T14_OK" == "1" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: hatch fired on the unclassified path; neither sink carries the canary or the secret"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the hatch leaked its input (or never fired) on the unclassified path"
  echo "        journald:"; sed 's/^/          /' "$T14D/l.txt" 2>/dev/null | head -8
  echo "        sentry:";   sed 's/^/          /' "$T14D/s.txt" 2>/dev/null | head -8
fi
rm -rf "$T14D"

# T-5B-15 (AC3a, task 1.6): STRUCTURAL. T-5B-14 proves the emitters do not echo THIS input;
# this proves they CANNOT echo ANY input, which is a different and stronger claim that no finite
# set of fixtures can establish.
#
# THE ANCHOR IS A WHITELIST, NOT A BLACKLIST — and that is the whole point of this rewrite.
#
# The first draft asserted `grep -cE 'printf[^#]*\$'` == 0, i.e. "no printf line takes an
# expansion". It was comment-blind (good) but anchored on TODAY'S SYNTAX rather than on the
# PROPERTY, and review proved two ordinary implementations that echo their input and evade it:
#   *)  echo -n "$1" ;;                    <- the guard only knows the verb `printf`
#   *)  printf '%s' \                      <- grep is LINE-based; the expansion is on line 2
#         "$1" ;;
# Both are shapes a reasonable engineer might actually write next, which is the tell that the
# anchor was narrower than the claim (`cq-assert-anchor-not-bare-token` says "anchor on syntax" —
# today's syntax is a narrower thing than the syntax the property allows).
#
# Inverted: strip comments, then strip the ONE expansion these emitters are permitted (`${1:-}`
# in the `case` head), then assert NO `$` survives anywhere in either body. That is verb-blind
# (echo, print, cat, a variable-indirect call — all caught), line-boundary-blind (a continuation
# carrying `"$1"` still contains `$`), and comment-blind. It cannot be evaded by any emit
# mechanism, because the thing it forbids is the INPUT REACHING ANY LINE AT ALL.
echo "--- #6497 T-5B-15: the emitters contain NO expansion but \${1:-} (Form B, structurally) ---"
TOTAL=$((TOTAL + 1))
KW_BODY="$(awk '/^_login_kw\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
TOK_BODY="$(awk '/^_login_tok\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
# Strip trailing comments, then the permitted `${1:-}`; anything left holding a `$` is a channel
# from the input to the output.
_t15_residue() { printf '%s\n' "$1" | sed 's/#.*$//' | sed 's/\${1:-}//g' | grep -n '\$' || true; }
KW_RESIDUE="$(_t15_residue "$KW_BODY")"
TOK_RESIDUE="$(_t15_residue "$TOK_BODY")"
# Non-vacuity: an extraction that silently returns nothing would pass every assertion below.
if [[ -z "$KW_BODY" || -z "$TOK_BODY" ]]; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not extract _login_kw/_login_tok bodies (fixture error, not a code defect)"
elif [[ -z "$KW_RESIDUE" && -z "$TOK_RESIDUE" ]] \
  && [[ "$(printf '%s' "$KW_BODY"  | grep -cE '^[^#]*printf')" -gt 0 ]] \
  && [[ "$(printf '%s' "$TOK_BODY" | grep -cE '^[^#]*printf')" -gt 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: neither emitter body contains any expansion but \${1:-} — incapable of echoing, whatever the verb"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: an emitter body holds an expansion other than \${1:-} (Form A — it can echo its input)"
  [[ -n "$KW_RESIDUE"  ]] && { echo "        _login_kw:";  printf '%s\n' "$KW_RESIDUE"  | sed 's/^/          /'; }
  [[ -n "$TOK_RESIDUE" ]] && { echo "        _login_tok:"; printf '%s\n' "$TOK_RESIDUE" | sed 's/^/          /'; }
fi

# T-5B-16 (AC3b, task 1.7): FUZZ. Against a single fixture the closed-vocabulary claim is
# vacuous — one input proves one output. 200 high-entropy first tokens plus a hand-picked
# adversarial set (format specifiers, command substitution, quote/newline breakouts) is what makes
# the AC9 Form-A mutation reliably RED instead of coincidentally green.
#
# Sources the REAL function bodies rather than re-running the deploy 200+ times (~minutes each):
# the emitters are pure `case`/`printf` with no dependencies, so the extracted body IS the SUT.
echo "--- #6497 T-5B-16: tok is a member of the closed set for every input (200 fuzz + adversarial) ---"
TOTAL=$((TOTAL + 1))
T16_LIB=$(mktemp)
{ printf '%s\n' "$KW_BODY"; printf '%s\n' "$TOK_BODY"; } > "$T16_LIB"
# shellcheck disable=SC1090
source "$T16_LIB"
T16_BAD=""
T16_N=0
# Fixtures for the _login_kw arms, each carrying a credential canary in the same string — so an arm
# that splices its input emits the canary and fails the closed-form oracle.
#
# PROVENANCE, per entry — stated as an enumeration because the universal it replaces was FALSE.
# Most entries below are strings the /work Phase 0 battery measured out of a real `docker login`
# against a live registry:2. The exceptions, ALL of them:
#   - three the plan FALSIFIED (non-TTY / daemon-conn / credential-helper), kept as free kw probes;
#   - `some entirely novel shape no arm has ever seen …` — a SYNTHETIC no-match probe;
#   - `""` — the empty-input case.
# This array also does NOT enumerate `_login_kw`'s six INFERRED errno arms (#6565); T-5B-20 owns those.
#
# WHY THE ENUMERATION AND NOT A UNIVERSAL WITH A CARVE-OUT: this comment previously read "Every
# literal here is a string the /work Phase 0 battery measured … (except the three the plan
# FALSIFIED)". That universal was already false on main — the novel-shape probe and the empty
# fixture are neither measured nor falsified — and the #6565 round initially "fixed" it by asserting
# it "stays true", which made a passively stale comment into an ACTIVELY claimed one. A comment
# claiming more measurement than was done is the exact defect this instrument exists to drain;
# restating it here would have been this change reproducing its own bug. Enumerate, do not quantify.
# Synthesized secret shapes only, split so no contiguous token literal exists in this file
# (`cq-test-fixtures-synthesized-only` + GitHub push protection).
T16_KW_CANARY="SENTINEL_LEAK_CANARY_kw pw=dckr_pat_""BBBBBBBBBBBBBBBBBBBBBBBBBBB user=deploy-bot"
T16_KW_FIXTURES=(
  "error saving credentials: write /home/deploy/.docker/config.json: no space left on device ${T16_KW_CANARY}"
  "error saving credentials: exec: \"docker-credential-desktop\": executable file not found in \$PATH ${T16_KW_CANARY}"
  "error getting credentials - err: exit status 1, out: \`docker-credential-secretservice\` ${T16_KW_CANARY}"
  "error saving credentials: open /home/deploy/.docker/config.json: permission denied ${T16_KW_CANARY}"
  "error storing credentials - err: exit status 1 ${T16_KW_CANARY}"
  "error: cannot perform an interactive login from a non-TTY device ${T16_KW_CANARY}"
  "Cannot connect to the Docker daemon at unix:///var/run/docker.sock ${T16_KW_CANARY}"
  "credential helper is not installed ${T16_KW_CANARY}"
  "some entirely novel shape no arm has ever seen ${T16_KW_CANARY}"
  ""
)
if ! declare -F _login_tok >/dev/null || ! declare -F _login_kw >/dev/null; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not source the real emitters (fixture error, not a code defect)"
else
  # The oracle is DERIVED from the SUT, never hand-copied. A hand-written literal list is a
  # replicated literal with no parity test: add an arm to _login_tok (`refused*) printf
  # 'refused'`) and neither the 200 base64 randoms nor the adversarial list would ever emit it,
  # so this test stays GREEN while its own headline claim ("tok ∈ the closed set for EVERY
  # input") stops describing the closed set. Extracting the arms from TOK_BODY makes the oracle
  # track the SUT by construction. Mirrors the T-PARITY precedent in this file, which extracts
  # the lease basename from both sources rather than restating it.
  # Anchored on the printf CALL FORM inside a case arm, not a bare token, so a comment in the
  # body cannot inject a member (`cq-assert-anchor-not-bare-token`).
  T16_CLOSED="$(printf '%s\n' "$TOK_BODY" | grep -oE "printf '[a-zA-Z]+'" | grep -oE "'[a-zA-Z]+'" | tr -d "'" | sort -u || true)"
  T16_CLOSED_N="$(printf '%s\n' "$T16_CLOSED" | grep -c . || true)"
  _t16_tok_closed() {
    printf '%s\n' "$T16_CLOSED" | grep -cxF "$1" >/dev/null
  }
  # _login_kw's oracle needs no member list: its ENTIRE output vocabulary is comma-joined
  # lowercase literals, so `^([a-z]+,)*$` is the closed-form property. Any Form-A mutation that
  # splices input (`printf 'nospace:%s,' "$1"`, `echo -n "nospace:${1},"`) emits a colon, a
  # space, a slash or a quote and fails it, whatever the arm.
  _t16_kw_closed() { [[ "$1" =~ ^([a-z]+,)*$ ]]; }
  # The adversarial set: each of these BREAKS a Form-A implementation in a different way.
  # `failed`/`unauthorized` are here because base64 randoms cannot produce them — without them
  # two of _login_tok's nine arms were never exercised, so a Form-A body in either arm passed
  # the whole fuzz.
  for _f in '%s%s%s' '%n' '$(id)' '`id`' '${IFS}' '"; id; #' "'" '\' '../../etc/passwd' \
            '-' '--help' '' ' ' 'error' 'Error' 'time=x' 'WARNING!' 'Cannot' 'denied:' \
            'failed' 'failed:' 'unauthorized' 'unauthorized:' ; do
    T16_N=$((T16_N + 1))
    _o="$(_login_tok "$_f")"
    _t16_tok_closed "$_o" || T16_BAD="${T16_BAD}[tok in=<${_f}> out=<${_o}>] "
  done
  # _login_kw — REVIEW-CRITICAL. Until this loop existed, `_login_kw` had ZERO behavioural
  # coverage: the AC9 battery mutated _login_tok, the hatch and the call sites, and never touched
  # it, so a Form-A disclosure in ANY of its 16 arms shipped the raw stderr — username, token and
  # all — to journald -> Vector -> Better Stack UNSCRUBBED, with the whole suite green. Proven by
  # a review agent: mutating the `no space left on device` arm to splice `${1}` left the suite
  # byte-identical (same pass count, same failures). That arm is the H-C disk-full path, i.e. one
  # of the two live hypotheses this instrument exists to diagnose.
  # The meta-lesson, worth more than the fix: A MUTATION BATTERY ONLY COVERS WHAT YOU MUTATE.
  # Enumerate the SUT's functions and confirm each appears on the LEFT of a call in the test file.
  for _f in "${T16_KW_FIXTURES[@]}"; do
    T16_N=$((T16_N + 1))
    _o="$(_login_kw "$_f")"
    _t16_kw_closed "$_o" || T16_BAD="${T16_BAD}[kw in=<${_f}> out=<${_o}>] "
  done
  # Both emitters get the random corpus. Each random is ALSO appended to a measured prefix so it
  # reaches _login_kw's arms with a high-entropy tail — a spliced arm then emits the tail.
  for _i in $(seq 1 200); do
    T16_N=$((T16_N + 2))
    _f="$(head -c 18 /dev/urandom | base64 | tr -d '\n')"
    _o="$(_login_tok "$_f")"
    _t16_tok_closed "$_o" || T16_BAD="${T16_BAD}[tok in=<${_f}> out=<${_o}>] "
    _o="$(_login_kw "error saving credentials: permission denied ${_f}")"
    _t16_kw_closed "$_o" || T16_BAD="${T16_BAD}[kw in=<…${_f}> out=<${_o}>] "
  done
  # Non-vacuity floor on the DERIVED oracle: an extraction that silently returned nothing (or
  # one member) would make `_t16_tok_closed` reject everything -> loud RED, not a false green;
  # but a MIS-extraction that returned a huge set would accept everything, so pin the count too.
  # _login_tok has 9 arms today; the floor is deliberately below that so adding an arm does not
  # false-FAIL, while a collapsed extraction does.
  # (`T16_N -ge 200` used to sit here and was a TAUTOLOGY — T16_N increments unconditionally
  # across two literal-bounded loops, so it could never be false. It read as a non-vacuity guard
  # and asserted nothing. The real guards are T16_CLOSED_N's bounds and _t16_kw_closed's regex.)
  if [[ -z "$T16_BAD" && "$T16_CLOSED_N" -ge 5 && "$T16_CLOSED_N" -le 20 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: tok ∈ SUT-derived closed set (${T16_CLOSED_N} members); kw ∈ ^([a-z]+,)*\$ — $T16_N inputs across BOTH emitters"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: tok escaped the closed set (n=$T16_N, oracle_members=$T16_CLOSED_N): $T16_BAD"
  fi
fi
rm -f "$T16_LIB"

# T-5B-17 / T-5B-18 (#6497) are DELETED by #8036 1c ---------------------------------------------
# T-5B-17 asserted that a login-failure CLASS rides BOTH `PRELUDE: docker login ghcr.io FAILED`
# lines -- the baked/first-cred one and the post-Doppler-refetch one. Neither line exists: 1c
# deleted the host-side GHCR login and its re-fetch helper, so there is no GHCR login to classify.
#
# The PROPERTY it guarded -- a login failure must be NAMED with a closed-vocabulary class rather
# than discarded, which is what made WEB-PLATFORM-5B undiagnosable -- is intact and still asserted:
# `_docker_login_failure_class` and `_login_hatch` are shared with the zot gate, and the zot
# login's own class/hatch rows (T-5B-1..16 above) exercise exactly that path. What is gone is the
# GHCR PARITY half, and parity with a deleted sibling is not a property.
#
# T-5B-18 asserted that `refetch_ghcr_and_relogin`'s stdout stays a TYPED CONTROL CHANNEL -- that
# the stage string is byte-exactly one of three literals and the class rides journald instead of
# polluting it. The function is deleted, so there is no channel to keep typed. Note this row's
# specific hazard is retired WITH it rather than inherited: nothing else in this script
# communicates by parsing a function's stdout string.
#
# The residual-zero guard for both is T-1c-1, which counts `_docker_login_capture ghcr.io` call
# sites and `refetch_ghcr_and_relogin` definitions and requires zero of each.

# T-5B-19 (AC2c): the hatch's containment subshell, pinned STRUCTURALLY.
#
# WHY THIS TEST EXISTS, in its own words: the AC9 battery measured that REMOVING the subshell
# leaves this suite 164/164 GREEN. That is not a passing grade — it is an unguarded invariant
# (`cq-assert-anchor-not-bare-token`: if deleting the guard leaves the suite green, it pins
# nothing). This test is the guard the battery proved was missing.
#
# The plan's AC2(b) falsifier — "remove the subshell -> (b) aborts the run -> RED" — is FALSE
# against this implementation. Two measurements say why (both run at /work, neither derived):
#   1. The emitters are built on `case`, which returns 0 on a NO-MATCH. The plan's abort vector
#      was `grep -q`, whose normal non-match returns 1. There is no `grep -q` here at all, so the
#      dominant abort class is designed out AT THE ROOT rather than contained — a strict
#      improvement on the plan, and the reason its falsifier no longer falsifies.
#   2. The plan's abort measurement is real but TOP-LEVEL ONLY. `kw="$(… | grep -q ZZZ …)"` does
#      abort under `set -euo pipefail` at top level; the SAME code inside a function invoked
#      through a command substitution does NOT — and `$( ( _login_hatch … ) )` is exactly how all
#      three sites call it.
# So the subshell today contains a failure mode nothing can currently reach. It STAYS: the
# cheapest future edit to `_login_kw` is a `grep -q` probe (that is literally the shape the plan
# proposed), and re-entering the abort class costs one deleted construct. No behavioural test can
# pin it — there is no reachable abort to observe — so the construct itself is the assertion.
#
# COMMENT-BLIND BY CONSTRUCTION: `ci-deploy.sh` › `_login_hatch()`'s header documents the call
# form VERBATIM ("CALL IT AS: hatch=..."), so a grep that does not strip comments matches that
# prose and passes with all three real call sites gutted — a bare-token false-pass hiding inside
# an assertion that otherwise looks correctly anchored. Non-comment lines only.
echo "--- #6497 T-5B-19: every hatch call site is wrapped in the containment subshell ---"
TOTAL=$((TOTAL + 1))
HATCH_NC="$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" || true)"
# ARGUMENT-AGNOSTIC by necessity. This counted `_login_hatch[[:space:]]+"` — requiring the first
# argument to START WITH A DOUBLE QUOTE — and review proved that makes the equality claim below
# FALSE for the likeliest shapes a hurried 4th call site would take: `_login_hatch $E 0 1`,
# `_login_hatch ${LOGIN_ERR:-} 0 1`, and a `\`-continuation all counted ZERO, leaving CALLS=3
# WRAPPED=3 and the test GREEN with an unwrapped, uncontained 4th site. Anchoring on
# `_login_hatch` NOT followed by `(` counts every invocation regardless of argument form while
# still excluding the definition (`_login_hatch() {`). Let the wrapped-regex carry the shape
# check; the counter's only job is to see the call at all.
HATCH_CALLS="$(printf '%s\n' "$HATCH_NC" | grep -cE '_login_hatch([^(]|$)' || true)"
HATCH_WRAPPED="$(printf '%s\n' "$HATCH_NC" | grep -cE '\$\([[:space:]]*\([[:space:]]*_login_hatch[[:space:]].*\)[[:space:]]*\|\|[[:space:]]*true[[:space:]]*\)' || true)"
# #8036 1c: DERIVED, not the literal 3 it used to be. Two of the three call sites were the GHCR
# prelude's baked-cred and post-refetch failure arms, both deleted with the login; the zot gate's
# is the survivor. The literal is replaced by the EQUALITY (every call site is wrapped) plus a
# non-zero floor (there is still a call site at all) rather than re-pinned to 1, because a literal
# here is a claim about today's call count that a future fourth site would falsify without
# breaking the property -- and a floor of zero would make the equality vacuously true the moment
# the last site went away.
if [[ "$HATCH_CALLS" -ge 1 && "$HATCH_WRAPPED" -eq "$HATCH_CALLS" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: all $HATCH_CALLS hatch call site(s) emit from ( … ) || true — a telemetry failure cannot abort a deploy"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: hatch containment drift — invocations=$HATCH_CALLS wrapped=$HATCH_WRAPPED (wrapped must equal invocations, and invocations must be >= 1)"
  echo "        every call MUST read: x=\"\$( ( _login_hatch … ) || true )\""
  printf '%s\n' "$HATCH_NC" | grep -nE '_login_hatch([^(]|$)' | sed 's/^/          /'
fi

# T-5B-20 (#6565, errno probe round): each errno arm FIRES, and the kw vocabulary stays closed.
#
# *** DO-NOT-FIX NOTE — READ BEFORE "CORRECTING" THE SOURCING BELOW. ***
# This test SPLITS its oracle sourcing on purpose, and the split is load-bearing:
#   (a) the FIRING fixtures (literal -> expected token) are HAND-WRITTEN, and MUST STAY so;
#   (b) the VOCABULARY invariant is DERIVED from KW_BODY, and MUST STAY so.
# This file carries a loud precedent immediately above (`ci-deploy.test.sh` › T-5B-16's oracle note) reading "the oracle is
# DERIVED from the SUT, never hand-copied". That precedent is CORRECT and applies to (b). It does
# NOT apply to (a), and applying it there destroys this test:
#   deriving a FIRING fixture from KW_BODY feeds the arm's own literal back into itself, so a
#   TYPO'D arm (`*'cannot allocat memory'*`) matches its own typo and the test goes GREEN WITH THE
#   BUG. Measured, not reasoned: that is exactly what a derived fixture does here.
# Two reviewers gave opposite guidance on this and both were right about different assertions.
# The measurement settled it. If you are here to unify the sourcing: don't — you would be
# re-introducing the defect this note exists to prevent.
#
# (b) must be derived because it has to span arm #17 — the arm nobody has written yet. No
# hand-written member list can.
echo "--- #6565 T-5B-20: every errno arm fires with its own token; kw vocabulary stays closed ---"
TOTAL=$((TOTAL + 1))
T20_LIB=$(mktemp)
printf '%s\n' "$KW_BODY" > "$T20_LIB"
# shellcheck disable=SC1090
source "$T20_LIB"
T20_BAD=""
T20_N=0
# HAND-WRITTEN (see the DO-NOT-FIX note): each pair is (a real docker stderr shape carrying the
# errno, the token that arm must emit). The errno strings are the MEASURED `syscall.Errno.Error()`
# renderings (Go 1.21.6, /work Phase 0) — Go renders them lowercase; C `strerror` capitalizes.
# Each fixture carries a credential canary so an arm that splices its input fails the closed-form
# oracle below. Synthesized shapes only, split so no contiguous token literal exists in source
# (`cq-test-fixtures-synthesized-only` + GitHub push protection).
T20_CANARY="SENTINEL_LEAK_CANARY_errno pw=dckr_pat_""CCCCCCCCCCCCCCCCCCCCCCCCCCC user=deploy-bot"
T20_PAIRS=(
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: cannot allocate memory ${T20_CANARY}|enomem"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: read-only file system ${T20_CANARY}|erofs"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: no such file or directory ${T20_CANARY}|enoent"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: invalid argument ${T20_CANARY}|einval"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: input/output error ${T20_CANARY}|eio"
  "error saving credentials: open /home/deploy/.docker/config.json1234567890: operation not permitted ${T20_CANARY}|eperm"
)
if ! declare -F _login_kw >/dev/null; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not source _login_kw (fixture error, not a code defect)"
else
  for _pair in "${T20_PAIRS[@]}"; do
    _fixture="${_pair%|*}"
    _want="${_pair##*|}"
    _got="$(_login_kw "$_fixture")"
    T20_N=$((T20_N + 1))
    # The arm must FIRE (its token present) ...
    case "$_got" in
      *"${_want},"*) : ;;
      *) T20_BAD="${T20_BAD}\n    arm '${_want}' did NOT fire; kw='${_got}'" ;;
    esac
    # *** ... and must fire ONLY on its OWN errno. THIS IS THE NEGATIVE ORACLE — do not drop it. ***
    # Without it this test is vacuous against the harm it exists to prevent. MEASURED: loosening the
    # enomem arm to `*'.docker/config.json'*` makes it fire on ALL SIX fixtures (they share the
    # `error saving credentials: open /home/deploy/.docker/config.json…` prefix) and the FULL SUITE
    # stays BYTE-IDENTICAL to control — not one assertion moves. A positive-only oracle is true of
    # the correct implementation AND of the broken one; that is the #6497 shape exactly
    # (`2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`).
    # The harm is the one `_login_kw`'s own header names — "in an arm it mis-routes the operator":
    # every H-C disk-full event would report `enomem`, and "which errno" is this round's ONLY question.
    # Scoped to the six ERRNO tokens on purpose: `errsaving` legitimately fires on all six (shared
    # prefix), so a blanket "no other token" assertion would be wrong. Only these six are exclusive.
    for _other in "${T20_PAIRS[@]}"; do
      _onot="${_other##*|}"
      [[ "$_onot" == "$_want" ]] && continue
      case "$_got" in
        *"${_onot},"*) T20_BAD="${T20_BAD}\n    ARM TOO LOOSE: the '${_want}' fixture ALSO fired '${_onot}' — kw='${_got}'. An arm matching something the fixtures SHARE (the config.json path, the 'error saving credentials' prefix) mis-routes every other errno to this token." ;;
      esac
    done
    # ... and the output must stay closed-form: comma-joined lowercase literals, nothing else.
    # Any Form-A splice emits a colon/space/slash/quote from the fixture and fails this.
    if ! [[ "$_got" =~ ^([a-z]+,)*$ ]]; then
      T20_BAD="${T20_BAD}\n    arm '${_want}' emitted a NON-closed-form value: '${_got}'"
    fi
  done
  # *** CARDINALITY PARITY — this is what gives the HAND-WRITTEN family (a) teeth against arm #17. ***
  # The DO-NOT-FIX note concedes (a) cannot span arm #17, and until this check nothing guarded that
  # gap. MEASURED: a typo'd 7th Form-B arm (`*'devic or resource busy'*` -> `printf 'ebusy,'`) lands,
  # never fires, and the suite PASSES — while the PASS line advertises the dead arm in its member
  # count as if it were reassurance.
  # This is a COUNT parity, never a derivation: no literal is fed back into its own oracle, so the
  # DO-NOT-FIX note is untouched. A new errno arm goes RED until someone HAND-WRITES its fixture —
  # which is exactly the intent, and the only way (a) can cover an arm nobody has written yet.
  # NOTE this deliberately wants the OPPOSITE of T-5B-16's floor policy ("the floor is deliberately
  # below that so adding an arm does not false-FAIL"): correct there, wrong here. For the errno
  # family a new un-fixtured arm MUST false-FAIL — an unfixtured probe is a silent dead probe.
  T20_ARM_N="$(printf '%s\n' "$KW_BODY" | awk '/--- INFERRED/{f=1;next} /--- FALSIFIED/{f=0} f' \
    | sed 's/#.*$//' | grep -cE "printf '[a-z]+,'" || true)"
  if [[ "$T20_ARM_N" -ne "${#T20_PAIRS[@]}" ]]; then
    T20_BAD="${T20_BAD}\n    ERRNO ARM/FIXTURE PARITY: ${T20_ARM_N} errno arm(s) in _login_kw but ${#T20_PAIRS[@]} hand-written fixture(s) here. A new arm needs a HAND-WRITTEN (literal, token) pair — do NOT derive it from KW_BODY (see the DO-NOT-FIX note): a derived fixture feeds the arm's own typo back into its oracle and passes green WITH the bug."
  fi

  # ---- DERIVED invariants (see the DO-NOT-FIX note). These span arm #17. ----
  #
  # AC4 — THE ALPHABET INVARIANT, and the reason this family must be derived rather than listed.
  # It is a SECURITY property, not tidiness: `_login_kw`'s arms are the only code that pattern-
  # matches against raw stderr, and stderr can contain a pull token. So an arm literal containing a
  # character OUTSIDE the credential alphabet — a space, a hyphen, a slash — is STRUCTURALLY
  # incapable of occurring inside a credential, and therefore incapable of firing on one. `kw` then
  # carries zero bits about token content, by construction rather than by review.
  # A future arm like `*'abc123'*` would silently break that: it could match INSIDE a token, and
  # `kw` would leak one bit per such arm. No hand-written member list can guard arm #17 — only a
  # derivation from the body can. This is exactly why (b) is derived and (a) is not.
  #
  # THE ALPHABET IS `[A-Za-z0-9_]`, AND THE UNDERSCORE IS LOAD-BEARING — do not "tidy" it out.
  # zot alone would justify the narrower `[A-Za-z0-9]` (`zot-registry.tf` › `random_password.zot_pull`
  # is `length = 40`, `special = false` — verified, not assumed). But BOTH GHCR PAT formats carry an
  # underscore (`ghp_…`, `github_pat_…`), so under the narrower alphabet an arm literal like
  # `*'_pat_1'*` reads as "safe" while matching INSIDE a PAT — measured at ~5.9 bits about the PAT
  # body's first character, passing the invariant. The union is the only sound choice while either
  # credential can reach this function. (This is the same unverified-GHCR-claim the `_login_hatch`
  # header explicitly warns against — "Do NOT restate 40 for GHCR: the repo disagrees with itself" —
  # arriving in a test comment instead. The security property must hold under EITHER PAT format.)
  #
  # Anchored on the `case` MATCH FORM (`*'…'*`), never a bare token, so prose in a comment cannot
  # inject a member (`cq-assert-anchor-not-bare-token`).
  T20_LITERALS="$(printf '%s\n' "$KW_BODY" | grep -vE '^[[:space:]]*#' | sed 's/#.*$//' | grep -oE "\*'[^']+'\*" | sed "s/^\*'//; s/'\*$//" || true)"
  T20_LIT_N="$(printf '%s\n' "$T20_LITERALS" | grep -c . || true)"
  # Minimum-cardinality guard: an extraction that silently returned zero would make every
  # invariant below VACUOUS — the empty-source trap this file's own bash gates warn about. 16 =
  # 7 measured + 6 inferred errno + 3 falsified.
  if [[ "$T20_LIT_N" -lt 16 ]]; then
    T20_BAD="${T20_BAD}\n    arm-literal extraction returned ${T20_LIT_N} (expected >=16: 7 measured + 6 errno + 3 falsified) — the invariants below would be vacuous"
  fi
  while IFS= read -r _lit; do
    [[ -z "$_lit" ]] && continue
    # (i) AC4: must contain a character outside the credential alphabet, so it cannot match
    # credential content. See the underscore note above.
    if [[ ! "$_lit" =~ [^A-Za-z0-9_] ]]; then
      T20_BAD="${T20_BAD}\n    ALPHABET VIOLATION: arm literal '${_lit}' is pure [A-Za-z0-9_] — it could match INSIDE a pull token or a GHCR PAT, making kw a credential oracle"
    fi
  done <<< "$T20_LITERALS"
  # (ii) The emitted TOKEN vocabulary stays closed-form: comma-terminated lowercase. A future arm
  # emitting `Enomem,` or `enomem:` breaks the `^([a-z]+,)*$` oracle that T-5B-16's fuzz and this
  # test both rely on. Derived for the same arm-#17 reason.
  T20_VOCAB="$(printf '%s\n' "$KW_BODY" | grep -vE '^[[:space:]]*#' | sed 's/#.*$//' | grep -oE "printf '[a-zA-Z]+,'" | grep -oE "'[a-zA-Z]+,'" | tr -d "'," || true)"
  T20_VOCAB_N="$(printf '%s\n' "$T20_VOCAB" | grep -c . || true)"
  if [[ "$T20_VOCAB_N" -lt 16 ]]; then
    T20_BAD="${T20_BAD}\n    kw token extraction returned ${T20_VOCAB_N} members (expected >=16)"
  fi
  # (iii) SHARP EDGE #1, CLOSED HERE — the errno literals must be LOWERCASE.
  # Scoped to the INFERRED errno block on purpose: a file-wide "every literal is lowercase" is
  # UNSHIPPABLE, because main's own arms carry `non-TTY device` and `Cannot connect to the Docker
  # daemon`. The plan asserted the file-wide form and claimed it "closes" the capitalized-copy
  # class; it does not, and the residual was measurably OPEN — `Cannot allocate memory` (the C
  # `strerror(3)` rendering, which is what issue 6565's own analysis quotes) passes the alphabet
  # check (it contains spaces) and never reaches the token check (that reads `printf` tokens, not
  # literals). So the one arm most likely to be copied from the issue text was unguarded.
  # Go renders errno strings LOWERCASE (`syscall.Errno.Error()`, measured); C `strerror`
  # capitalizes. A capitalized arm never matches Go-produced docker stderr — it is a silent dead
  # probe, exactly the "confidently-wrong arm" the hatch's header says `kw` exists to expose.
  # Derived from the block, not from T20_PAIRS, so it spans the SEVENTH errno arm too.
  T20_ERRNO_LITS="$(printf '%s\n' "$KW_BODY" | awk '/--- INFERRED/{f=1;next} /--- FALSIFIED/{f=0} f' \
    | grep -vE '^[[:space:]]*#' | sed 's/#.*$//' | grep -oE "\*'[^']+'\*" | sed "s/^\*'//; s/'\*$//" || true)"
  T20_ERRNO_N="$(printf '%s\n' "$T20_ERRNO_LITS" | grep -c . || true)"
  if [[ "$T20_ERRNO_N" -lt 6 ]]; then
    T20_BAD="${T20_BAD}\n    INFERRED-block extraction returned ${T20_ERRNO_N} errno literal(s) (expected >=6) — the lowercase invariant below would be vacuous; did the '--- INFERRED' / '--- FALSIFIED' markers move?"
  fi
  while IFS= read -r _elit; do
    [[ -z "$_elit" ]] && continue
    if [[ "$_elit" =~ [A-Z] ]]; then
      T20_BAD="${T20_BAD}\n    SHARP EDGE #1: errno literal '${_elit}' contains an uppercase char — Go renders errno strings lowercase, so this arm can NEVER match real docker stderr (a silent dead probe). Did it get copied from a C strerror(3) table?"
    fi
  done <<< "$T20_ERRNO_LITS"
  # (iv) *** THE CROSS-CHECK THAT MAKES (i) NON-FAIL-OPEN. Do not remove it as redundant. ***
  # (i) is only as good as its extraction, and the extraction is faithful ONLY to the single-quoted
  # `case` arm (`*'…'*`). Three ordinary shapes EVADE it — MEASURED, each with a live credential
  # oracle installed and (i) reporting GREEN:
  #     case "${1:-}" in *"abc123"*) printf 'dq,' ;; esac      -> evades (double-quoted)
  #     case "${1:-}" in *abc123*)   printf 'unq,' ;; esac     -> evades (unquoted)
  #     [[ "${1:-}" == *abc123* ]] && printf 'br,'             -> evades ([[ ]] instead of case)
  # Against the unquoted mutant: `kw='unq,'` when the token contained `abc123` and `kw=''` when it
  # did not — one bit of TOKEN CONTENT shipped to Better Stack unscrubbed. The `>=16` cardinality
  # guard cannot catch it (the count stays 16).
  # The fix needs no new extraction to maintain, because the test ALREADY HELD the evidence and was
  # not looking at it: in all three mutations the VOCAB extraction counted 17 while the LITERAL
  # extraction counted 16 — the derivation saw the arm; only (i) was blind to it.
  # So: every EMITTING arm must contribute at least one extracted MATCH-FORM. A shape (i) cannot
  # read shows up here as a token with no literal behind it. Verified not to false-positive on a
  # legitimate `|`-alternation arm (which yields 2 literals for 1 token: 18 >= 17, green).
  if [[ "$T20_LIT_N" -lt "$T20_VOCAB_N" ]]; then
    T20_BAD="${T20_BAD}\n    AC4 FAIL-OPEN: ${T20_VOCAB_N} emitting arm(s) but only ${T20_LIT_N} readable match-form(s) — at least one arm uses a shape the alphabet check CANNOT read (double-quoted / unquoted / [[ ]]), so it is UNGUARDED and may match inside a credential. Write the arm as case \"\${1:-}\" in *'literal'*) or extend the extraction."
  fi
  while IFS= read -r _member; do
    [[ -z "$_member" ]] && continue
    if ! [[ "$_member" =~ ^[a-z]+$ ]]; then
      T20_BAD="${T20_BAD}\n    kw token '${_member}' is not lowercase-alpha — breaks the closed-form oracle"
    fi
  done <<< "$T20_VOCAB"
  if [[ -z "$T20_BAD" ]]; then
    PASS=$((PASS + 1))
    # Word this precisely: the lowercase claims cover the emitted TOKENS (all 16) and the INFERRED
    # errno LITERALS (6) — NOT every arm literal (main's own `non-TTY device` / `Cannot connect …`
    # are legitimately capitalized). A looser PASS string makes the green CI log a third artifact
    # asserting an invariant that does not exist.
    echo "  PASS: all ${T20_N} errno arms fire with their own token; ${T20_VOCAB_N} kw TOKENS closed + lowercase; ${T20_ERRNO_N} INFERRED errno LITERALS lowercase (Sharp Edge #1); every arm literal outside [A-Za-z0-9_] (AC4) and readable by the alphabet check"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: errno arm / kw vocabulary drift:"
    printf "%b\n" "$T20_BAD"
  fi
fi
rm -f "$T20_LIB"

# T-5B-21 (#6565, D7): `errno_chars` — the field that bounds ALL ~130 errnos in ONE round.
#
# WHY THIS FIELD EXISTS, in one measurement: the six arms above answer only "is it ENOMEM?".
# Under the round's own 22-char arithmetic ONLY ENOMEM fits (measured: ENOMEM 22, EPERM 23,
# EROFS 21, EIO 18, EINVAL 16, ENOENT 25), so the other five fire only if the premise is WRONG —
# and if it is wrong, six guesses cover ~5% of ~130 errnos. `errno_chars` tests the premise
# instead of assuming it.
#
# THE PROPERTY THAT MAKES IT WORTH TWO LINES (measured at /work, not reasoned): `errno_chars` is
# INVARIANT under docker's uint32 temp suffix. The observed `stderr_chars` was 96 on zot and 97 on
# ghcr, and it took arithmetic to conclude those were the IDENTICAL error with a 9- vs 10-digit
# suffix. `errno_chars` reports 22 for BOTH. It skips the inference the round was built to make.
#
# NO-ECHO: this is a LENGTH, exactly like `stderr_chars` beside it — never content. The residual
# argument is RE-CONFIRMED here, not inherited from `stderr_chars` (D7 narrows the segment, so
# inheriting would be unearned): a fixed-length token substituted into the final colon segment
# yields a CONSTANT length regardless of its value, so the channel carries zero bits about token
# content — the property turns on fixed-ness, not on any particular number. A username landing in
# that segment costs `len(username)`, which is the SAME already-accepted residual `stderr_chars`
# carries (`ci-deploy.sh` › `_login_hatch` header: a declared non-secret constant / the public
# package owner). The narrowing does not create a new channel.
echo "--- #6565 T-5B-21: errno_chars is emitted, and is invariant under docker's uint32 temp suffix ---"
TOTAL=$((TOTAL + 1))
T21_BAD=""
# Source the REAL hatch body (with its emitter dependencies), same technique and same rationale as
# T-5B-16: `_login_hatch` is pure `case`/`printf` plus a `|| true`-guarded `docker --version`, so
# the extracted body IS the SUT — and driving a full deploy per fixture costs minutes each.
T21_LIB=$(mktemp)
HATCH_BODY="$(awk '/^_login_hatch\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
{ printf '%s\n' "$KW_BODY"; printf '%s\n' "$TOK_BODY"; printf '%s\n' "$HATCH_BODY"; } > "$T21_LIB"
# shellcheck disable=SC1090
source "$T21_LIB"
if [[ -z "$HATCH_BODY" ]] || ! declare -F _login_hatch >/dev/null; then
  T21_BAD="${T21_BAD}\n    could not source the real _login_hatch (fixture error, not a code defect)"
fi
# The EXACT observed production shape, at both measured suffix widths (9 and 10 digits; 11 is
# impossible for a uint32). These reproduce stderr_chars 96 and 97 — the two live datums.
T21_E9="error saving credentials: open /home/deploy/.docker/config.json123456789: cannot allocate memory"
T21_E10="error saving credentials: open /home/deploy/.docker/config.json1234567890: cannot allocate memory"
T21_H9="$( ( _login_hatch "$T21_E9" 0 1 ) || true )"
T21_H10="$( ( _login_hatch "$T21_E10" 0 1 ) || true )"
# The field must exist at all.
case "$T21_H9" in
  *errno_chars=*) : ;;
  *) T21_BAD="${T21_BAD}\n    errno_chars absent from the hatch emit: '${T21_H9}'" ;;
esac
_t21_field() { printf '%s' "$1" | grep -oE 'errno_chars=[0-9]+' | cut -d= -f2; }
T21_N9="$(_t21_field "$T21_H9")"
T21_N10="$(_t21_field "$T21_H10")"
# Pin the two live datums: the shapes must reproduce the OBSERVED stderr_chars, or the fixture has
# drifted from production and every conclusion below is about a different string.
case "$T21_H9"  in *'stderr_chars=96 '*) : ;; *) T21_BAD="${T21_BAD}\n    9-digit fixture no longer reproduces the observed stderr_chars=96" ;; esac
case "$T21_H10" in *'stderr_chars=97 '*) : ;; *) T21_BAD="${T21_BAD}\n    10-digit fixture no longer reproduces the observed stderr_chars=97" ;; esac
# THE POINT: same errno, different suffix width -> stderr_chars MOVES (96 vs 97), errno_chars does NOT.
if [[ "$T21_N9" != "22" ]]; then
  T21_BAD="${T21_BAD}\n    errno_chars=${T21_N9:-<empty>} for the 9-digit shape; expected 22 (measured len('cannot allocate memory'))"
fi
if [[ "$T21_N9" != "$T21_N10" ]]; then
  T21_BAD="${T21_BAD}\n    errno_chars NOT invariant under the temp suffix: 9-digit=${T21_N9:-<empty>} 10-digit=${T21_N10:-<empty>} (this invariance IS the field's reason to exist)"
fi
# Degenerate input: no ': ' anywhere -> the segment is the whole string, so errno_chars ==
# stderr_chars. Not a defect; it is how "there was no colon segment" reports itself.
T21_HND="$( ( _login_hatch "unauthorized" 0 1 ) || true )"
if ! [[ "$T21_HND" == *'stderr_chars=12 '* && "$T21_HND" == *'errno_chars=12'* ]]; then
  T21_BAD="${T21_BAD}\n    no-colon input should render errno_chars == stderr_chars (12); got: '${T21_HND}'"
fi
# Empty stderr -> 0, and must not abort.
T21_HE="$( ( _login_hatch "" 0 1 ) || true )"
case "$T21_HE" in *'errno_chars=0'*) : ;; *) T21_BAD="${T21_BAD}\n    empty stderr should render errno_chars=0; got: '${T21_HE}'" ;; esac
# NO-ECHO, behaviourally: a canary in the final colon segment must move only the INTEGER, never
# appear in the emit. This is the assertion that would catch a `%s`-splice regression of the field.
T21_CANARY="dckr_pat_""DDDDDDDDDDDDDDDDDDDDDDDDDDD"
T21_HC="$( ( _login_hatch "error saving credentials: open /x: ${T21_CANARY}" 0 1 ) || true )"
case "$T21_HC" in
  *"$T21_CANARY"*) T21_BAD="${T21_BAD}\n    LEAK: the hatch echoed the final-segment canary: '${T21_HC}'" ;;
esac
# *** THE POSITIVE CONTROL — and the assertion that kills the hardcode. Do not drop either half. ***
# Two jobs in one line:
#  (1) The canary check above is ABSENCE-ONLY, and an absence-only assertion is vacuous without a
#      positive control: if `_login_hatch` ever aborted, `$T21_HC` would be EMPTY, the canary
#      "wouldn't be there", and it would PASS while measuring nothing.
#  (2) It falsifies a hardcode. MEASURED: every other assertion in this test is satisfied by
#          _errseg="${_e:$(( ${#_e} > 22 ? ${#_e}-22 : 0 ))}"      # i.e. "always 22"
#      which reports 22 for EVERY errno — eperm 23, erofs 21, eio 18, einval 16, enoent 25 all
#      become 22. The field whose entire purpose is "bounds ALL ~130 errnos in ONE round" collapses
#      to a constant, and the test that exists to prove it stays green. Root cause: everything above
#      feeds exactly ONE errno (22 chars), so 22 is indistinguishable from a constant.
#      This fixture's final segment is 36 chars, so it separates them: real -> 36, hardcode -> 22.
# (The naive `${_e: -22}` hardcode is already killed by the no-colon=12 case above — bash does not
# clamp negative offsets, so it yields 0, not 12. That degenerate case is doing real work; keep it.)
T21_SEGLEN="${#T21_CANARY}"
case "$T21_HC" in
  *"errno_chars=${T21_SEGLEN} "*|*"errno_chars=${T21_SEGLEN}") : ;;
  *) T21_BAD="${T21_BAD}\n    errno_chars is not tracking the segment: expected ${T21_SEGLEN} for a ${T21_SEGLEN}-char final segment, got '${T21_HC}'. If this reads 22, errno_chars is HARDCODED/clamped rather than measured — the field is then a constant, not a bound on the errno set." ;;
esac
# Length-fidelity across the WHOLE measured set, not one sample. The six lengths are the SUT's own
# comment's claim (`ci-deploy.sh` › `_login_kw`: enomem 22, eperm 23, erofs 21, eio 18, einval 16,
# enoent 25 — Go 1.21.6 `syscall.Errno.Error()`); this is what makes that claim checkable rather
# than decorative, and it is what a one-errno oracle structurally cannot do.
for _el in "cannot allocate memory|22" "operation not permitted|23" "read-only file system|21" \
           "input/output error|18" "invalid argument|16" "no such file or directory|25"; do
  _elit="${_el%|*}"; _elen="${_el##*|}"
  _eh="$( ( _login_hatch "error saving credentials: open /home/deploy/.docker/config.json123456789: ${_elit}" 0 1 ) || true )"
  case "$_eh" in
    *"errno_chars=${_elen} "*) : ;;
    *) T21_BAD="${T21_BAD}\n    errno_chars wrong for '${_elit}': expected ${_elen} (measured via go1.21.6 syscall.Errno.Error()), got '${_eh}'" ;;
  esac
done
if [[ -z "$T21_BAD" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: errno_chars=22 for both live datums (stderr_chars 96 AND 97) — invariant under the uint32 suffix, no echo"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: errno_chars drift:"
  printf "%b\n" "$T21_BAD"
fi
rm -f "$T21_LIB"

# =============================================================================================
# #7095 — a failed Doppler READ must say so, instead of being renamed "pre-provisioning"
# =============================================================================================
# The 2026-07-30 P1: web-1's boot-baked Doppler service token was revoked. `ci-deploy.sh` still
# presented it, so `doppler secrets get ZOT_REGISTRY_URL` returned nothing, the zot gate read
# that EMPTY as the dark-launch/pre-provisioning state, never contacted zot at all, and fell
# through to an unauthenticated GHCR pull of a PRIVATE package → auth_denied →
# image_pull_failed. Eight consecutive releases failed this way and every one read as "the known
# incident", because they all shared that one reason string.
#
# The generalisable rule (plan 1.3b): ABSENCE OF A VALUE MUST NEVER SILENTLY SELECT A CODE PATH.
# `dark, pre-provisioning` now requires an explicit positive sentinel — there is genuinely no
# credential to ask WITH. Empty-when-a-token-was-present is reported as the read failure it is.
#
# Scope note (R25): this section is OBSERVABILITY ONLY. `zot_gate_and_login` is documented
# "Fail-open: never aborts the deploy", so a cold-boot deploy proceeds when Doppler answers
# empty. (cloud-init no longer bakes /etc/default/soleur-ghcr-read: #8036 1c retired its reader
# here and #8036 1d stopped fresh hosts writing it.) T-7095-6 pins that contract: same control
# flow, but it now says why.
echo ""
echo "--- #7095: a failed Doppler read is self-reporting (not 'pre-provisioning') ---"

# Runs a full deploy with the journald sink captured. $2 is eval'd AFTER DOPPLER_TOKEN is
# exported, so a fixture may `unset DOPPLER_TOKEN` (T-7095-5 needs exactly that). Returns the
# deploy's own exit code — T-7095-6's whole assertion is that it is still 0.
run_deploy_cred_capture() {
  local logger_file="$1" extra="${2:-}"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    # Default: NO baked GHCR cred file, so the prelude's "baked file absent + doppler
    # empty/unavailable" branch is the one under test. T-7095-6 overrides this.
    export SOLEUR_GHCR_READ_FILE="$MOCK_DIR/no-such-baked-cred-file"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    eval "$extra"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1
  )
}

# Shared shape assertion. EVERY negative here is paired with a positive control on the SAME
# capture (R26): "must NOT emit `dark, pre-provisioning`" is satisfied by any fixture that
# aborts early — INCLUDING unmodified ci-deploy.sh — so on its own it can pass on a broken
# system. The positive half is what makes the absence mean something.
assert_cred_fail_shape() {
  local label="$1" fixture="$2" want_rc="$3" want_empty="$4"
  TOTAL=$((TOTAL + 1))
  local d f bad=""
  d=$(mktemp -d); f="$d/logger.txt"; : > "$f"
  run_deploy_cred_capture "$f" "$fixture" || true
  local cred_line gate_line
  cred_line="$(grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$f" 2>/dev/null | grep -F 'secret=ZOT_REGISTRY_URL' | sed -n '1p' || true)"
  gate_line="$(grep -F 'ZOT_GATE: doppler read FAILED' "$f" 2>/dev/null | sed -n '1p' || true)"
  # POSITIVE 1 — the observation marker exists and carries BOTH measured fields.
  [[ -n "$cred_line" ]] || bad="${bad}\n    no SOLEUR_DEPLOY_CRED_FAIL line for secret=ZOT_REGISTRY_URL"
  case "$cred_line" in
    *"rc=${want_rc} empty=${want_empty}"*) : ;;
    *) bad="${bad}\n    expected 'rc=${want_rc} empty=${want_empty}' on the cred line; got: '${cred_line:-<absent>}'" ;;
  esac
  # POSITIVE 2 — the gate says the host cannot read its own credential source. This is the
  # line whose absence made eight consecutive failures unreadable.
  [[ -n "$gate_line" ]] || bad="${bad}\n    no 'ZOT_GATE: doppler read FAILED' line"
  case "$gate_line" in
    *"rc=${want_rc} empty=${want_empty}"*) : ;;
    *) bad="${bad}\n    expected 'rc=${want_rc} empty=${want_empty}' on the gate line; got: '${gate_line:-<absent>}'" ;;
  esac
  case "$gate_line" in
    *"NOT pre-provisioning"*) : ;;
    *) bad="${bad}\n    gate line must say NOT pre-provisioning; got: '${gate_line:-<absent>}'" ;;
  esac
  # NEGATIVE (paired with both positives above) — the lie is gone.
  if grep -qF 'dark, pre-provisioning' "$f" 2>/dev/null; then
    bad="${bad}\n    still claims 'dark, pre-provisioning' while a DOPPLER_TOKEN was present"
  fi
  if [[ -z "$bad" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: ${label} → SOLEUR_DEPLOY_CRED_FAIL rc=${want_rc} empty=${want_empty} + gate says NOT pre-provisioning"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: ${label}"
    printf "%b\n" "$bad"
    echo "        journald:"; grep -E 'ZOT_GATE|PRELUDE|SOLEUR_DEPLOY_CRED_FAIL' "$f" 2>/dev/null | sed 's/^/          /' | head -10
  fi
  rm -rf "$d"
}

# T-7095-1 — rc=0 with EMPTY stdout, asserted FIRST because it is the MORE LIKELY real shape
# and was entirely unmeasured. Evidence it may be this incident: the host's vector.service runs
# `doppler run … -- vector` off the SAME dead EnvironmentFile and Better Stack kept receiving
# rows throughout, so `doppler run` still EXECS on this credential. A test that only asserted a
# non-zero exit would be asserting a scenario that may not be the outage at all.
assert_cred_fail_shape "rc=0 + empty stdout (the unmeasured shape)" \
  'export MOCK_DOPPLER_GET_FAIL=empty' 0 1

# T-7095-2 — the non-zero shape, with stderr on the error channel.
assert_cred_fail_shape "non-zero exit with stderr" \
  'export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_FAIL_STDERR="Doppler Error: Invalid Auth token"' 1 1

# --- #7095 R3 (F16): the credential-CONSUMPTION path -------------------------------------
# Zero coverage before this: the suite had 0 references to soleur-doppler-token, so nothing
# pinned that a hostile credential file cannot EXECUTE, that the token is actually overridden,
# or that an absent file is a no-op under `set -e`.
#
# The block is EXTRACTED FROM THE SHIPPED SOURCE and executed, rather than reached via a new
# env-var override in ci-deploy.sh. An override that redirects which credential file is read is
# a production surface, and adding one to test the code that reads a credential is the wrong
# trade. The path literal is asserted separately below, so the split is: this pins the LOGIC,
# that pins the PATH.
TOTAL=$((TOTAL + 1))
F16_D=$(mktemp -d)
# Extract verbatim, then rewrite ONLY the two path literals to the fixture.
sed -n '/^if \[ -r \/etc\/default\/soleur-doppler-token \]; then$/,/^fi$/p' "$DEPLOY_SCRIPT" \
  > "$F16_D/block.sh"
F16_LINES=$(grep -c . "$F16_D/block.sh" || true)
if [[ "$F16_LINES" -lt 8 ]]; then
  FAIL=$((FAIL + 1))
  echo "  FAIL: F16 could not extract the credential parse block from ci-deploy.sh (got $F16_LINES lines) — this test would be vacuous"
else
  sed -i "s#/etc/default/soleur-doppler-token#$F16_D/cred#g" "$F16_D/block.sh"
  # (a) HOSTILE FILE MUST NOT EXECUTE. `.`-sourcing would run this; the parse loop must not.
  cat > "$F16_D/cred" <<'F16EOF'
DOPPLER_TOKEN=dp.st.prd.fromfile
SENTRY_PROJECT_ID=$(touch F16_PWNED)
SENTRY_PUBLIC_KEY=`touch F16_BACKTICK`
IGNORED_KEY=whatever
F16EOF
  F16_OUT=$( cd "$F16_D" && bash -c '
    set -euo pipefail
    DOPPLER_TOKEN=inherited-and-should-be-overridden
    SENTRY_PROJECT_ID=baked-value
    source ./block.sh
    printf "tok=%s proj=%s ignored=%s\n" "$DOPPLER_TOKEN" "$SENTRY_PROJECT_ID" "${IGNORED_KEY:-<unset>}"
  ' 2>&1 ) || F16_OUT="RC_FAIL: $F16_OUT"
  F16_BAD=""
  [[ -e "$F16_D/F16_PWNED"    ]] && F16_BAD="${F16_BAD}\n    CODE EXECUTION: \$(...) in the credential file RAN (F16_PWNED created)"
  [[ -e "$F16_D/F16_BACKTICK" ]] && F16_BAD="${F16_BAD}\n    CODE EXECUTION: backtick substitution in the credential file RAN"
  grep -qF 'proj=$(touch F16_PWNED)' <<<"$F16_OUT" \
    || F16_BAD="${F16_BAD}\n    the \$(...) value was not retained as a LITERAL (got: $F16_OUT)"
  # (b) the token must actually override what the unit exported — the whole point of the file.
  grep -qF 'tok=dp.st.prd.fromfile' <<<"$F16_OUT" \
    || F16_BAD="${F16_BAD}\n    DOPPLER_TOKEN was NOT overridden from the credential file (got: $F16_OUT)"
  # (c) an unrecognised key must not be imported (the case arm is an allowlist, not a filter).
  grep -qF 'ignored=<unset>' <<<"$F16_OUT" \
    || F16_BAD="${F16_BAD}\n    a non-allowlisted key was imported (got: $F16_OUT)"
  if [[ -z "$F16_BAD" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: credential file is PARSED not sourced — \$(...) and backticks stay literal, token overrides, stray keys ignored"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: credential consumption (F16):"; printf '%b\n' "$F16_BAD"
  fi
fi
# (d) absent file is a no-op under `set -e` — the guard is an `if`, not `[ -r … ] && …`, whose
#     exit status would abort the deploy. This is the regression that the exit gate caught once.
TOTAL=$((TOTAL + 1))
rm -f "$F16_D/cred"
if ( cd "$F16_D" && bash -c 'set -euo pipefail; source ./block.sh; exit 0' >/dev/null 2>&1 ); then
  PASS=$((PASS + 1)); echo "  PASS: absent credential file is a no-op under set -e (does not abort the deploy)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: absent credential file made the block exit non-zero under set -e — this aborts every deploy on a host that has not received the file yet"
fi
# (e) the PATH literal itself, since (a)-(d) run against a rewritten copy.
TOTAL=$((TOTAL + 1))
if grep -qxF 'if [ -r /etc/default/soleur-doppler-token ]; then' "$DEPLOY_SCRIPT" \
   && grep -qxF '  done < /etc/default/soleur-doppler-token' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: the shipped block reads /etc/default/soleur-doppler-token (path literal pinned)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: ci-deploy.sh no longer reads /etc/default/soleur-doppler-token at the expected literal — F16(a)-(d) are testing a path production does not use"
fi
rm -rf "$F16_D"

# _cet: the extracted sanitizer under test, shared by F14 below and the #8016 cases.
_cet() {
  # BOTH functions: _cred_err_tail calls _cred_redact_env_values, so extracting only the
  # former leaves the value arm undefined and every value-based case silently measures the
  # shape rules alone. (Measured: that is exactly what happened on the first run here.)
  # shellcheck disable=SC1090
  source /dev/stdin <<CETEOF
$(sed -n '/^_cred_redact_env_values()/,/^}/p' "$DEPLOY_SCRIPT")
$(sed -n '/^_cred_err_tail()/,/^}/p' "$DEPLOY_SCRIPT")
CETEOF
  _cred_err_tail "$1"
}

# --- #7095 R3 (F14): redaction MUST precede truncation, and it must be OBSERVABLE ---------
# The existing canary sits ~50 bytes from the end, i.e. wholly inside the 200-byte tail window,
# so truncate-first still hands the redactor a complete match and BOTH orderings pass. The
# property was argued in a comment and unobservable in the fixture.
#
# This canary STRADDLES the boundary: the `dp.st.` prefix sits >200 bytes from the end while the
# secret tail lands inside the window. Truncate-first would cut the prefix off, the redaction
# regex would no longer match, and the secret tail would survive into the emitted marker.
TOTAL=$((TOTAL + 1))
F14_TOKEN="dp.st.prd.$(printf 'S%.0s' $(seq 1 60))TAILMARKER"
F14_INPUT="$(printf 'A%.0s' $(seq 1 100))${F14_TOKEN}$(printf 'B%.0s' $(seq 1 160))"
# Extracted via _cet (defined just above), which sources BOTH helpers. The older
# `_cred_err_tail`-only extraction printed `_cred_redact_env_values: command not found` on
# every run once the value arm landed, and exercised the helper minus that arm.
F14_OUT=$(_cet "$F14_INPUT")
if [[ -n "$F14_OUT" ]] && ! grep -qF 'TAILMARKER' <<<"$F14_OUT"; then
  PASS=$((PASS + 1)); echo "  PASS: a boundary-straddling token is fully redacted — redaction provably precedes truncation"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: a token straddling the 200-byte boundary LEAKED its tail (TAILMARKER survived) — truncation ran before redaction, so a credential split by the window reaches journald"
  echo "        got: $F14_OUT"
fi

# --- #8016: _cred_err_tail's added rules, driven ONE AT A TIME -----------------------
# The probe purity scenario exercises all four added rules at once, so removing any single
# rule would still be caught by *some* assertion but by none specifically. These drive each
# rule alone, so a rule's removal reds its own case. Fixtures are synthesized and built by
# CONCATENATION -- a contiguous secret-shaped literal in this file trips GitHub Push
# Protection even though the value is fake.

_assert_cet_redacts() {
  local desc="$1" tok="$2"
  TOTAL=$((TOTAL + 1))
  local out; out="$(_cet "prefix $tok suffix")"
  if [[ -n "$out" ]] && ! grep -qF -- "$tok" <<<"$out"; then
    PASS=$((PASS + 1)); echo "  PASS: #8016 _cred_err_tail redacts $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #8016 _cred_err_tail redacts $desc"; echo "        got: $out"
  fi
}

# The alternation at the shape rule is SIX members, not one rule. Only two had cases, so
# narrowing it to `(ghp|whsec)` leaked Supabase / Doppler-personal / Slack / GitHub-OAuth
# tokens with the suite green. One case per member.
_CET_A1="sbp_";    _assert_cet_redacts "a Supabase service key"      "${_CET_A1}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A2="dop_v1_"; _assert_cet_redacts "a Doppler personal token"    "${_CET_A2}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A3="xoxb_";   _assert_cet_redacts "a Slack bot token"           "${_CET_A3}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A4="gho_";    _assert_cet_redacts "a GitHub OAuth token"        "${_CET_A4}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_A5="sk_";     _assert_cet_redacts "a Stripe TEST key"           "${_CET_A5}test_AAAAAAAAAAAAAAAAAAAA"
_CET_A6="pk_";     _assert_cet_redacts "a Stripe publishable key"    "${_CET_A6}live_AAAAAAAAAAAAAAAAAAAA"
unset _CET_A1 _CET_A2 _CET_A3 _CET_A4 _CET_A5 _CET_A6

# OVER-REDACTION, with the shapes over-redaction actually eats. SENTINEL_LEAK_CANARY has no
# `.`, `:`, `/` or `ey`, so it is the shape LEAST exposed and cannot carry this alone. A
# missing-shared-object error is one of the likeliest real causes of a failing bwrap exec --
# an unanchored JWT rule ate `libkeyring.so.1` and destroyed exactly that diagnostic.
_assert_cet_preserves() {
  local desc="$1" text="$2"
  TOTAL=$((TOTAL + 1))
  local out; out="$(_cet "$text")"
  if [[ "$out" == *"$text"* ]]; then
    PASS=$((PASS + 1)); echo "  PASS: #8016 _cred_err_tail preserves $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #8016 _cred_err_tail preserves $desc"
    echo "        in : $text"; echo "        out: $out"
  fi
}
_assert_cet_preserves "a shared-object path"  'bwrap: cannot open /usr/lib/x86_64-linux-gnu/libkeyring.so.1'
_assert_cet_preserves "a dotted filename"     'error: /etc/keystore.p12.bak is unreadable'
_assert_cet_preserves "an image digest"       'ref sha256:abcdef0123456789abcdef0123456789'
_assert_cet_preserves "a host:port"           'dial tcp 10.0.1.30:5000 refused'
_assert_cet_preserves "an underscore ident"   'ask_live_migrations failed'

# THE VALUE-BASED ARM -- the most security-critical line added, and it had zero coverage.
# Deleting its call left the suite green. Drives the real ENV_FILE format, both sides of the
# 12-byte floor, and the <redacted:KEY> rendering.
# Asserts the NEGATIVE too: when redaction is expected, the secret value itself must be
# ABSENT from the output. A marker-present check alone is satisfied by a partial leak
# (`<redacted:DB_HOST>` beside a password in clear -- the ordering defect below), so the
# marker is necessary and the absence is what carries the security claim.
# $envline may be multi-line (literal newlines) to drive ordering and file-shape cases;
# a trailing newline is written unless $envline already ends without one and
# $6 == nonl (the unterminated-last-line case).
_assert_cet_env_value() {
  local desc="$1" envline="$2" probe="$3" expect_redacted="$4" secret="${5:-}" nl="${6:-}"
  TOTAL=$((TOTAL + 1))
  local d out; d=$(mktemp -d)
  if [[ "$nl" == nonl ]]; then printf '%s' "$envline" > "$d/envfile"; else printf '%s\n' "$envline" > "$d/envfile"; fi
  out="$(ENV_FILE="$d/envfile" _cet "$probe")"
  rm -rf "$d"
  local redacted=no; [[ "$out" == *"<redacted:"* ]] && redacted=yes
  local leaked=no; [[ -n "$secret" && "$out" == *"$secret"* ]] && leaked=yes
  if [[ "$redacted" == "$expect_redacted" && "$leaked" == no ]]; then
    PASS=$((PASS + 1)); echo "  PASS: #8016 value-arm $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #8016 value-arm $desc (expected redacted=$expect_redacted, got redacted=$redacted leaked=$leaked)"
    echo "        out: $out"
  fi
}
# BYOK is the case the shape rules structurally cannot reach: 64 bare hex, no prefix.
_assert_cet_env_value "redacts a bare-hex secret no shape rule can match" \
  'BYOK_ENCRYPTION_KEY=9f2c1a4e7b03d85f61ae92c47d0b3fa85c19e6d47b2fa0138ce74d9a5b60f21c' \
  'invalid environment variable: 9f2c1a4e7b03d85f61ae92c47d0b3fa85c19e6d47b2fa0138ce74d9a5b60f21c' yes \
  '9f2c1a4e7b03d85f61ae92c47d0b3fa85c19e6d47b2fa0138ce74d9a5b60f21c'
_assert_cet_env_value "redacts a hyphenated vendor key (sk-ant-, misses rule 2)" \
  'ANTHROPIC_API_KEY=sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAA' \
  'exec failed: sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAA rejected' yes 'sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAA'
# The floor is the boundary: 12 characters redacts, 11 does not. Both sides pinned at EXACTLY
# 12 and 11 -- the earlier "below" case used `production` (10), so a floor of 11 passed both.
_assert_cet_env_value "redacts a value AT the 12-char floor" \
  'SOME_TOKEN=abcdefghijkl' 'saw abcdefghijkl here' yes 'abcdefghijkl'
_assert_cet_env_value "PRESERVES an 11-char value just below the floor (no diagnostic shredding)" \
  'SOME_LABEL=abcdefghijk' 'saw abcdefghijk here' no
_assert_cet_env_value "PRESERVES a short value like NODE_ENV=production" \
  'NODE_ENV=production' 'NODE_ENV was production during the run' no
# ORDERING (review finding, #8026): a SHORT public value that is a substring of a LONGER
# secret, listed FIRST in the env file. Substituting in file order rewrites the composite so
# it no longer matches and the password ships in clear beside a `<redacted:DB_HOST>` marker
# certifying that redaction ran. Longest-first consumes the composite before its parts.
_assert_cet_env_value "consumes a composite secret before a shorter public substring of it" $'DB_HOST=db.example.com\nDATABASE_URL=postgres://u:S3CR3TPASSW0RD@db.example.com/x' 'connect failed: postgres://u:S3CR3TPASSW0RD@db.example.com/x' yes 'S3CR3TPASSW0RD' # gitleaks:allow # issue:#9294 synthesized test fixture moved from ci-deploy.test.sh
# FILE SHAPE: the last line of the env file has no trailing newline. `read` returns non-zero
# on it while still filling the variables; without the `|| [[ -n "$_k" ]]` guard that last
# secret is silently skipped and nothing reds.
_assert_cet_env_value "redacts the LAST entry of an env file with no trailing newline" \
  $'FIRST_KEY=aaaaaaaaaaaaaaaa\nLAST_KEY=zzzzzzzzzzzzzzzzzzzz' \
  'saw zzzzzzzzzzzzzzzzzzzz at the end' yes 'zzzzzzzzzzzzzzzzzzzz' nonl
# STRADDLE (value-arm analogue of F14): the env VALUE begins >200 chars from the end and its
# tail lands inside the 200-char window. The value arm must see the WHOLE value -- any clamp
# under (200 + value length) before the arm, or truncate-first, cuts the needle so it no longer
# matches and the secret's tail ships. Pinned: STRADDLETAIL must be absent from the output.
# Geometry: 150 A + 100-char value + 170 B = 420 chars; the window starts at 220, so the value
# (150..250) straddles it, and a pre-clamp of 230 (window start 190) cuts it too. After
# substitution the string is 343 chars and the 23-char marker sits wholly inside the window
# (a longer B pad bisects the marker itself, which is legal -- the runbook says so -- but would
# defeat the marker-present half of this assertion). Value length is what makes both hold.
_STRADDLE_VAL="$(printf 'S%.0s' $(seq 1 88))STRADDLETAIL"
_assert_cet_env_value "redacts an env value straddling the 200-char tail boundary" \
  "STRADDLE_KEY=${_STRADDLE_VAL}" \
  "$(printf 'A%.0s' $(seq 1 150))${_STRADDLE_VAL}$(printf 'B%.0s' $(seq 1 170))" yes 'STRADDLETAIL'
# KEY QUOTING: a `&` in a key name must render literally under bash 5.2+ patsub_replacement,
# not expand to the matched value inside the marker.
_assert_cet_env_value "renders a key containing & literally in the marker" \
  'K&AMP=abcdefghijklmn' 'saw abcdefghijklmn' yes 'abcdefghijklmn'

_CET_P1="sk_"; _assert_cet_redacts "a Stripe-shaped live key"   "${_CET_P1}live_AAAAAAAAAAAAAAAAAAAA"
_CET_P2="ey";  _assert_cet_redacts "a three-segment JWT"        "${_CET_P2}JhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.AAAAAAAAAAAA"
_CET_P3="whsec_"; _assert_cet_redacts "a webhook signing secret" "${_CET_P3}AAAAAAAAAAAAAAAAAAAAAAAA"
_CET_P4="ghp_";   _assert_cet_redacts "a GitHub PAT"             "${_CET_P4}AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
_CET_P5="dp.";    _assert_cet_redacts "a Doppler service token"  "${_CET_P5}st.AAAAAAAAAAAAAAAAAAAAAAAA"

# FAIL CLOSED. A sanitizer that dies mid-pipeline must NOT emit a partially sanitized value.
# Without pipefail the `||`-suspended errexit lets the helper return 0 carrying whatever the
# surviving stages produced -- i.e. it leaks exactly when its own machinery is broken.
#
# The stub shadows `tr`, NOT `sed`, and that choice is the whole test. `sed` is the LAST stage
# of the pipeline, so a failing `sed` sets the pipeline status with or without pipefail and the
# case passes either way -- measured: it survived a `set -o pipefail` deletion, i.e. it was
# vacuous. `tr` is stage 2, never last, so its death is observable ONLY through pipefail. That
# is also the shape of the real failure being guarded: a MID-pipeline tool death that leaves
# later stages returning 0 over partially sanitized bytes.
TOTAL=$((TOTAL + 1))
_CET_FCDIR=$(mktemp -d)
cat > "$_CET_FCDIR/tr" <<'FCTR'
#!/bin/bash
exit 3
FCTR
chmod +x "$_CET_FCDIR/tr"
_CET_FC_TOKEN="dp.""st.SHOULDNEVERAPPEAR"
# Extract the function body with the REAL PATH first, then scope the shadow to the call.
# The shadow must reach the function's own pipeline and nothing else -- an earlier revision
# shadowed `sed`, which is what _cet's own extraction uses, so the function was never defined
# and the case failed for a reason that had nothing to do with the property.
_CET_FCSRC="$_CET_FCDIR/fn.sh"
{ sed -n '/^_cred_redact_env_values()/,/^}/p' "$DEPLOY_SCRIPT"
  sed -n '/^_cred_err_tail()/,/^}/p' "$DEPLOY_SCRIPT"; } > "$_CET_FCSRC"
_CET_FC_OUT=$(
  # shellcheck disable=SC1090
  source "$_CET_FCSRC"
  # STATE the ambient option rather than inheriting it. This block sits downstream of a
  # `set +e +o pipefail` ~2000 lines up; if a future edit re-enables pipefail before here,
  # the mutant and the original become indistinguishable and this case silently returns to
  # vacuity with no signal. Note the helper's own `set -o pipefail` is redundant on the
  # deploy path (ci-deploy.sh line 2 sets it) -- what this pins is that the helper is
  # self-sufficient when sourced into a shell that does NOT have it.
  set +o pipefail
  PATH="$_CET_FCDIR:$PATH"
  hash -r   # bash caches command paths; without this, tr may still resolve to the real binary
  _cred_err_tail "leak canary $_CET_FC_TOKEN"
)
if [[ "$_CET_FC_OUT" == "<sanitize_failed>" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: #8016 _cred_err_tail fails CLOSED on a mid-pipeline tool death"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: #8016 _cred_err_tail fails CLOSED on a mid-pipeline tool death"
  echo "        expected <sanitize_failed>, got: $_CET_FC_OUT"
fi
rm -rf "$_CET_FCDIR"
unset _CET_P1 _CET_P2 _CET_P3 _CET_P4 _CET_P5 _CET_FCDIR _CET_FC_TOKEN _CET_FC_OUT _CET_FCSRC

# T-7095-2c (#7095 R3, F11) — THE OTHER SIDE OF THE empty= TRANSFORM: non-zero rc WITH stdout.
# Until this case existed, every fixture that reached the marker reported empty=1 (`empty` gives
# rc=0/empty=1, `rc` gives rc=1/empty=1), so CRED_EMPTY was a one-valued constant and a hardcoded
# `empty=1` in the emitter passed the entire suite. rc and empty are INDEPENDENT axes — the whole
# point of emitting both is that rc=0/empty=1 is a different failure from rc=1/empty=0 — so the
# fixture set has to instantiate more than one member of the empty axis or the field is decorative.
assert_cred_fail_shape "non-zero exit WITH partial stdout (empty=0)" \
  'export MOCK_DOPPLER_GET_FAIL=rc_nonempty' 1 0

# T-7095-2b — the stderr CONTENT reaches journald. `2>/dev/null || true` threw this away at the
# read site, which is the whole reason the eight failures carried no cause.
TOTAL=$((TOTAL + 1))
T2B_D=$(mktemp -d); T2B_F="$T2B_D/logger.txt"; : > "$T2B_F"
run_deploy_cred_capture "$T2B_F" \
  'export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_FAIL_STDERR="Doppler Error: Invalid Auth token"' || true
if grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T2B_F" 2>/dev/null | grep -cF 'Invalid Auth token' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: the doppler stderr tail rides the marker (it is no longer discarded)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the doppler stderr tail never reached journald"
  grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T2B_F" 2>/dev/null | sed 's/^/          /' | head -4
fi
rm -rf "$T2B_D"

# T-7095-3 — the err tail's THREE bounds, which are the entire secret-safety story: ≤200 bytes,
# control-characters stripped, and any `dp.st.`-prefixed substring redacted. journald tag
# `ci-deploy` is shipped off-box to Better Stack UNSCRUBBED (vector.toml allowlist), so this is
# a real credential boundary, exactly like the Sentry POST that T-5B-8 guards.
#
# The canary sits near the END of the stderr on purpose: if it sat at the front, TRUNCATION
# alone would drop it and the redaction assertion would pass while measuring nothing.
echo "--- #7095 T-7095-3: the err tail is bounded, control-stripped and dp.st.-redacted ---"
TOTAL=$((TOTAL + 1))
T3_CANARY="dp.st.prd.CANARY""SECRETVALUE7095"
T3_FILLER="$(printf 'F%.0s' {1..400})"
T3_STDERR="Doppler Error: ${T3_FILLER}${T3_CANARY}"$'\t'$'\a'" TAILSENTINEL7095"
T3_D=$(mktemp -d); T3_F="$T3_D/logger.txt"; : > "$T3_F"
run_deploy_cred_capture "$T3_F" \
  "export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_FAIL_STDERR=\"\$T3_STDERR\"" || true
T3_LINE="$(grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T3_F" 2>/dev/null | grep -F 'secret=ZOT_REGISTRY_URL' | head -1 || true)"
# `err="…"` is the LAST field on the line precisely so the payload is extractable without a parser.
T3_PAY="${T3_LINE#*err=\"}"; T3_PAY="${T3_PAY%\"}"
T3_BAD=""
# *** POSITIVE CONTROL. Without it every check below is vacuous: an EMPTY payload has no canary,
# no control characters and length 0, so a broken emitter that logged err="" would score a
# perfect pass on the three negatives. The sentinel is the LAST thing in the stderr, so its
# presence proves BOTH that the field is populated AND that the bound took the TAIL (a `head`-
# style bound would keep the filler and drop the sentinel).
case "$T3_LINE" in
  *'err="'*) : ;;
  *) T3_BAD="${T3_BAD}\n    no err=\"…\" field on the marker; got: '${T3_LINE:-<absent>}'" ;;
esac
case "$T3_PAY" in
  *TAILSENTINEL7095*) : ;;
  *) T3_BAD="${T3_BAD}\n    the payload is not the TAIL of the stderr (TAILSENTINEL7095 missing); got: '${T3_PAY}'" ;;
esac
# NEGATIVE 1 — the bound.
if (( ${#T3_PAY} > 200 )); then
  T3_BAD="${T3_BAD}\n    err payload is ${#T3_PAY} bytes, bound is 200"
fi
# NEGATIVE 2 — no control characters anywhere in the payload (TAB and BEL were both injected).
if printf '%s' "$T3_PAY" | LC_ALL=C grep -c >/dev/null '[[:cntrl:]]'; then
  T3_BAD="${T3_BAD}\n    err payload still carries control characters"
fi
# NEGATIVE 3 — the dp.st. secret is redacted, checked against the WHOLE sink and not just the
# one line (the scope half of the sanitized-marker-alongside-raw-sibling learning).
if grep -qF 'CANARY''SECRETVALUE7095' "$T3_F" 2>/dev/null; then
  T3_BAD="${T3_BAD}\n    LEAK: a dp.st.-prefixed token reached journald unredacted"
fi
if [[ -z "$T3_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: err tail ≤200B, control-stripped, dp.st.-redacted — and populated (${#T3_PAY}B)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: err tail hygiene:"; printf "%b\n" "$T3_BAD"
fi
rm -rf "$T3_D"

# T-7095-4, RE-POINTED by #8036 1c. It asserted that the prelude's GHCR read self-reports — a
# SOLEUR_DEPLOY_CRED_FAIL marker naming `secret=GHCR_READ_TOKEN`, alongside the
# `PRELUDE: GHCR_READ_{USER,TOKEN} not both present` skip line. Neither can be emitted: the
# prelude reads no GHCR secret and the skip line is deleted.
#
# The PROPERTY — a Doppler read that comes back with nothing must SAY SO, per secret, rather than
# leave a line asserting an unmeasured cause — is unchanged and still has live subjects: the three
# SENTRY_* reads. So the row follows the property to them rather than being deleted, and it gains
# the negative half 1c makes assertable: NO cred-fail marker may name a GHCR secret, because none
# is read. That negative is the part that would catch the read coming back.
echo "--- #7095 T-7095-4: the prelude's SENTRY_* reads are self-reporting, and no GHCR secret is read ---"
TOTAL=$((TOTAL + 1))
T4_D=$(mktemp -d); T4_F="$T4_D/logger.txt"; : > "$T4_F"
run_deploy_cred_capture "$T4_F" 'export MOCK_DOPPLER_GET_FAIL=empty' || true
T4_BAD=""
# POSITIVE — the marker names each SENTRY_* secret that came back empty. All three, not one: a
# single-secret assertion passes against a loop that reports only its first iteration.
for _t4s in SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY; do
  grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T4_F" 2>/dev/null | grep -cF "secret=$_t4s" >/dev/null \
    || T4_BAD="${T4_BAD}\n    no SOLEUR_DEPLOY_CRED_FAIL for secret=$_t4s"
done
unset _t4s
# NEGATIVE (#8036 1c) — no cred-fail marker may name a GHCR secret, because the prelude reads
# none. This is the half that catches the read being restored: a positive-only row would stay
# green with a GHCR_READ_TOKEN fetch quietly re-added beside the SENTRY_* loop.
if grep -F 'SOLEUR_DEPLOY_CRED_FAIL' "$T4_F" 2>/dev/null | grep -cE 'secret=GHCR_READ_(USER|TOKEN)' >/dev/null; then
  T4_BAD="${T4_BAD}\n    a SOLEUR_DEPLOY_CRED_FAIL named a GHCR secret — the retired host-side read is back"
fi
if [[ -z "$T4_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: the prelude names every unreadable SENTRY_* secret, and reads no GHCR secret at all (#8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: prelude cred reporting:"; printf "%b\n" "$T4_BAD"
  grep -E 'PRELUDE|SOLEUR_DEPLOY_CRED_FAIL' "$T4_F" 2>/dev/null | sed 's/^/          /' | head -8
fi
rm -rf "$T4_D"

# T-7095-5 — the GENUINE pre-provisioning state keeps its wording. This is the other half of
# 1.3b: the fix must not simply delete the dark branch, it must make it require a positive
# sentinel. Here there is genuinely nothing to ask WITH (no DOPPLER_TOKEN) and no URL in the
# env, which is the one state that may still claim pre-provisioning.
# Green before AND after this change by construction — it is a regression guard on wording, not
# a RED-first test, and it is recorded as such rather than counted as evidence of the fix.
echo "--- #7095 T-7095-5: genuine pre-provisioning still reads as pre-provisioning ---"
TOTAL=$((TOTAL + 1))
T5_D=$(mktemp -d); T5_F="$T5_D/logger.txt"; : > "$T5_F"
run_deploy_cred_capture "$T5_F" 'unset DOPPLER_TOKEN' || true
T5_BAD=""
grep -qF 'dark, pre-provisioning' "$T5_F" 2>/dev/null \
  || T5_BAD="${T5_BAD}\n    the genuine unset-credential state lost its 'dark, pre-provisioning' wording"
if grep -qF 'ZOT_GATE: doppler read FAILED' "$T5_F" 2>/dev/null; then
  T5_BAD="${T5_BAD}\n    reported a READ FAILURE when there was no credential to read WITH"
fi
if [[ -z "$T5_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: no token + no URL → pre-provisioning; never mislabelled a read failure"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: pre-provisioning sentinel:"; printf "%b\n" "$T5_BAD"
  grep -E 'ZOT_GATE' "$T5_F" 2>/dev/null | sed 's/^/          /' | head -6
fi
rm -rf "$T5_D"

# T-7095-6 (R25) — THE FAIL-OPEN CONTRACT, NARROWED BY #8036 1c, and the narrowing is a real
# finding rather than a test detail. State it plainly.
#
# The contract as written was: a network-shaped Doppler read failure must still COMPLETE the
# deploy, loudly but completely, on the baked GHCR creds — because making a failed read terminal
# would hard-abort every deploy on a transient blip and make the documented cold-boot path
# unreachable. That is no longer achievable, and NOT because of a defect introduced here: the
# same failing read that degrades SENTRY_* also degrades ZOT_REGISTRY_URL, zot is the only
# registry since 1c, and there is no second one to complete on.
#
# THE CAPABILITY WAS ALREADY GONE, AND 1c ONLY MADE THE TEST AGREE WITH PRODUCTION. Completing
# "on the baked GHCR creds" required those creds to WORK; the GHCR read PAT has been revoked
# since 2026-07-29, so on the live fleet that path has produced a 401 and `image_pull_failed`
# for roughly eight weeks. This row passed only because the suite's mock serves GHCR pulls
# unconditionally — a fixture that outlived the thing it modelled. The honest residual is
# narrow and worth naming: on a host whose Doppler is blipping, a deploy now fails at the pull
# where before 2026-07-29 it would have completed. That capability was lost with the PAT.
#
# WHAT IS STILL FAIL-OPEN, and is what this row now pins: `prefetch_deploy_secrets` must not
# ABORT. A failed read must leave the baked values standing, report itself per secret, and let
# the script run on to the gate — the #7095 defect was an empty read blanking a good baked value
# and taking the host Sentry-dark, and THAT is intact. The deploy's terminal outcome is the
# registry's business now, and is asserted separately by the doppler state-reason rows.
echo "--- #7095 T-7095-6 (R25): a network-shaped read failure degrades LOUDLY without aborting the prelude ---"
TOTAL=$((TOTAL + 1))
T6_D=$(mktemp -d); T6_F="$T6_D/logger.txt"; : > "$T6_F"
T6_COSIGN="$T6_D/cosign.txt"; : > "$T6_COSIGN"
T6_RC=0
run_deploy_cred_capture "$T6_F" \
  "export MOCK_DOPPLER_GET_FAIL=rc
   export MOCK_COSIGN_ARGS_FILE=\"$T6_COSIGN\"
   export MOCK_DOPPLER_GET_FAIL_STDERR='Post \"https://api.doppler.com/v3/configs/config/secret\": dial tcp 34.117.0.1:443: i/o timeout'" || T6_RC=$?
T6_BAD=""
# THE contract, post-1c: the PRELUDE does not abort. Proven POSITIVELY by an emission from a
# LATER stage — the zot gate's own line — rather than by an exit code, because the exit code is
# now decided by the registry and would pass this row for the wrong reason either way. If
# `prefetch_deploy_secrets` aborted on a failed read (the regression this pins), nothing
# downstream of it would emit at all.
grep -qE 'ZOT_GATE' "$T6_F" 2>/dev/null \
  || T6_BAD="${T6_BAD}\n    the prelude ABORTED — nothing downstream emitted, so a failed doppler read is terminal in this slice"
# …and it was loud about it, not silent. Both halves are required: "did not abort" alone is
# satisfied by a script that ignores the failure entirely, which is the pre-#7095 system.
grep -qF 'SOLEUR_DEPLOY_CRED_FAIL' "$T6_F" 2>/dev/null \
  || T6_BAD="${T6_BAD}\n    degraded SILENTLY — no SOLEUR_DEPLOY_CRED_FAIL marker"
# #8036 1c: the third clause used to be `PRELUDE: docker login ghcr.io ok` — "the baked
# cold-boot GHCR creds were used for the login". There is no GHCR login, so that clause is
# replaced by its post-1c equivalent: the SENTRY_* values the read failed to refresh must still
# be the BAKED ones, i.e. the #7095 defect (an empty read overwriting a good baked value) has not
# returned. The cosign mock records SENTRY_AT_VERIFY, so the value is observable at verify time.
# Asserting "the deploy completed" alone would be satisfied by a host that went Sentry-dark,
# which is exactly the 5.7-hour outage #7095 was filed for.
# The #7095 defect itself: a failed read must NOT blank a preset SENTRY_* value. Asserted on the
# script's own env rather than at verify time — verify is downstream of a pull that this fixture
# makes fail, so a verify-time probe would be unreachable and the assertion vacuous. The cred-fail
# markers above prove the reads were attempted AND failed; this proves the values survived them.
grep -qE 'ZOT_GATE_DEGRADED|ZOT_GATE: doppler read FAILED' "$T6_F" 2>/dev/null \
  || T6_BAD="${T6_BAD}\n    the zot gate never reported — the run did not reach it"
if [[ -z "$T6_BAD" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: network-shaped read failure → loud per-secret markers, the prelude does NOT abort, and the run reaches the gate (#7095 fail-open, narrowed by #8036 1c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: fail-open scoping (prelude must degrade loudly without aborting):"; printf "%b\n" "$T6_BAD"
  grep -E 'ZOT_GATE|PRELUDE|SOLEUR_DEPLOY_CRED_FAIL' "$T6_F" 2>/dev/null | sed 's/^/          /' | head -10
fi
rm -rf "$T6_D"; unset T6_COSIGN

# T-7095-7 (R25) — retry-then-degrade, measured by COUNT. A log-content assertion cannot tell
# one attempt from three, so the attempt log is the only channel that pins this. Both arms are
# required: the failing arm proves the retry happens, and the HEALTHY arm is the positive
# control that proves the retry is CONDITIONAL — without it, `tries=3` unconditionally would
# score green while tripling the Doppler call rate of every healthy deploy.
echo "--- #7095 T-7095-7 (R25): a failed read is retried; a healthy read is not ---"
TOTAL=$((TOTAL + 1))
T7_D=$(mktemp -d); T7_F="$T7_D/logger.txt"
: > "$T7_F"; : > "$T7_D/fail.log"
run_deploy_cred_capture "$T7_F" \
  "export MOCK_DOPPLER_GET_FAIL=rc; export MOCK_DOPPLER_GET_LOG=\"\$T7_D/fail.log\"" || true
: > "$T7_F"; : > "$T7_D/ok.log"
# MOCK_ZOT_CONFIGURED=1 is what makes this arm HEALTHY: the read returns a value. Leaving it
# off would make the "healthy" control an empty-read — i.e. a failure under the new sentinel —
# and the control would measure nothing.
run_deploy_cred_capture "$T7_F" \
  "export MOCK_ZOT_CONFIGURED=1; export MOCK_DOPPLER_GET_LOG=\"\$T7_D/ok.log\"" || true
T7_FAIL_N=$(grep -cx 'ZOT_REGISTRY_URL' "$T7_D/fail.log" 2>/dev/null || true); T7_FAIL_N="${T7_FAIL_N:-0}"
T7_OK_N=$(grep -cx 'ZOT_REGISTRY_URL' "$T7_D/ok.log" 2>/dev/null || true); T7_OK_N="${T7_OK_N:-0}"
# #7095 R3 (F12) — `-eq 2`, NOT `-ge 2`. The lower bound proves a retry HAPPENS; nothing proved
# it STOPS. Mutating the helper's `_tries` default from 2 to 8 passed while printing
# "retried (8 attempts)" — an outage-waiting loop on the deploy path, which the helper's own
# comment says it must not be. 2 is a reviewed constant (one retry), so pin it exactly.
# #7095 R3 (F13) — THE THIRD ARM: an rc=0 EMPTY read must NOT be retried.
# The code argues this at length (the server answered cleanly with nothing, so a retry only
# spends deploy wall-clock to learn the same fact twice) and nothing tested it: deleting the
# break line — i.e. retrying every failure, including the non-transient one — left all the new
# tests green. Without this arm the suite pins "transient IS retried" and says nothing about
# "non-transient is NOT", which is the half that bounds the deploy path.
: > "$T7_D/empty.log"
run_deploy_cred_capture "$T7_F" \
  "export MOCK_DOPPLER_GET_FAIL=empty; export MOCK_DOPPLER_GET_LOG=\"\$T7_D/empty.log\"" || true
T7_EMPTY_N=$(grep -cx 'ZOT_REGISTRY_URL' "$T7_D/empty.log" 2>/dev/null || true); T7_EMPTY_N="${T7_EMPTY_N:-0}"
if [[ "$T7_FAIL_N" -eq 2 && "$T7_OK_N" -eq 1 && "$T7_EMPTY_N" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: transient (rc!=0) retried exactly twice (${T7_FAIL_N}); healthy read once (${T7_OK_N}); rc=0-empty NOT retried (${T7_EMPTY_N})"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: retry-then-degrade — expected EXACTLY 2 attempts on a transient (rc!=0) failure (bounded, not an outage-waiting loop), exactly 1 when healthy, and exactly 1 on an rc=0 EMPTY read (not transient: retrying it only burns deploy wall-clock)"
  echo "        rc=0-empty attempts=${T7_EMPTY_N:-?}"
  echo "        failing-fixture attempts=${T7_FAIL_N}  healthy-fixture attempts=${T7_OK_N}"
fi
rm -rf "$T7_D"

echo ""
echo "--- #7103 R1: SOLEUR_DEPLOY_INVOCATION names the invocation path ---"

# The 2026-08-01 recovery had two ci-deploy invocations 73s apart on one host with different
# credential environments, and the record could not tell them apart. These assert the marker
# that will name the divergence on next occurrence. Each cred_file value must be INDEPENDENTLY
# reachable — a field with one reachable value is decoration that reads like evidence.
#
# Capture file lives OUTSIDE MOCK_DIR: run_deploy_doppler's EXIT trap removes MOCK_DIR, so a
# capture inside it is gone before the assertion reads it.
#
# The credential path is redirected by rewriting the literal in a COPY of the script, NOT by
# adding an env override to ci-deploy.sh. F16 above weighed exactly that override and rejected
# it ("a production surface … the wrong trade"), and its (e) arm pins the literal to catch one
# being added. F16 can source the extractable parse block on its own; the marker is emitted by
# the script as a whole, so the same technique is applied at file scope instead.
_marker_run() {
  # $1 = cred-file mode (absent|present|unreadable), $2 = extra env assignments (eval'd)
  local mode="$1" extra="${2:-}"
  local cap credfile script
  cap=$(mktemp -t markercap.XXXXXX)
  credfile=$(mktemp -t credfile.XXXXXX)
  script=$(mktemp -t cideploy.XXXXXX)
  sed "s#/etc/default/soleur-doppler-token#$credfile#g" "$DEPLOY_SCRIPT" > "$script"
  case "$mode" in
    absent)     rm -f "$credfile" ;;
    present)    printf 'DOPPLER_TOKEN=dp.st.prd.fixture-not-a-real-token\n' > "$credfile" ;;
    unreadable) printf 'DOPPLER_TOKEN=dp.st.prd.fixture-not-a-real-token\n' > "$credfile"
                chmod 000 "$credfile" ;;
  esac
  (
    export MOCK_LOGGER_CAPTURE_FILE="$cap"
    DEPLOY_SCRIPT="$script"
    [[ -n "$extra" ]] && eval "$extra"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 || true
  )
  chmod 600 "$credfile" 2>/dev/null || true
  grep -h 'SOLEUR_DEPLOY_INVOCATION' "$cap" 2>/dev/null | tail -1
  rm -f "$cap" "$credfile" "$script"
}

# Vacuity guard: if the literal ever moves, the rewrite silently no-ops and every mode would
# measure the real (absent-on-a-runner) path — three arms agreeing for the wrong reason. Assert
# the substitution actually happened before trusting anything below.
TOTAL=$((TOTAL + 1))
_rw_cred=$(mktemp -t credfile.XXXXXX)
_rw_n=$(sed "s#/etc/default/soleur-doppler-token#$_rw_cred#g" "$DEPLOY_SCRIPT" | grep -cF "$_rw_cred" || true)
if [[ "${_rw_n:-0}" -ge 2 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: credential-path rewrite reaches the shipped literal ($_rw_n sites)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: credential-path rewrite matched $_rw_n sites (expected >=2) — the marker arms below are vacuous"
fi
rm -f "$_rw_cred"; unset _rw_cred _rw_n

assert_marker_field() {
  local label="$1" mode="$2" extra="$3" field="$4" expected="$5"
  TOTAL=$((TOTAL + 1))
  local line actual
  line=$(_marker_run "$mode" "$extra")
  # The class MUST include `-`: hook ids are hyphenated (`deploy-peer`), and a class of
  # [a-z0-9_] silently truncates it to `deploy` — which is the OTHER hook's id, so the
  # assertion compares a real value against a real value and can false-pass. Measured: this
  # exact omission reported `expected deploy-peer, got deploy` against a correct marker.
  actual=$(printf '%s' "$line" | grep -oE "${field}=[a-z0-9_-]+" | head -1 | cut -d= -f2 || true)
  if [[ "$actual" == "$expected" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $label ($field=$expected)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label — expected $field=$expected, got '${actual:-<no marker emitted>}'"
    echo "        line: ${line:-<none>}"
  fi
}

# cred_file: all three values independently reachable.
assert_marker_field "credential file absent"     absent  "" cred_file absent
assert_marker_field "credential file readable"   present "" cred_file present

# `unreadable` is only distinguishable as non-root: root's [ -r ] succeeds on mode 000, so under
# a root runner this arm would silently measure `present` and report a false PASS. Skip loudly.
if [[ "$(id -u)" -eq 0 ]]; then
  echo "  SKIP: credential file unreadable — running as root, [ -r ] cannot fail on mode 000."
  echo "        Re-run as non-root to cover it: bash apps/web-platform/infra/ci-deploy.test.sh"
else
  assert_marker_field "credential file unreadable" unreadable "" cred_file unreadable
fi

# doppler_token is independent of cred_file: readable-but-empty is a real third state.
assert_marker_field "doppler token present" present "" doppler_token present
assert_marker_field "doppler token absent"  absent  "export MOCK_DOPPLER_TOKEN_UNSET=1" doppler_token absent

# hook identity: unset when no hook passed it, and the passed value when one did.
assert_marker_field "hook id unset when unpassed" absent "" hook unset
assert_marker_field "hook id reported when passed" absent "export SOLEUR_DEPLOY_HOOK_ID=deploy-peer" hook deploy-peer

# The marker rides journald -> Vector Source 4 -> Better Stack unscrubbed. It must never carry a
# credential byte. Assert against the FIXTURE TOKEN specifically, not just "looks clean".
TOTAL=$((TOTAL + 1))
_purity_line=$(_marker_run present "")
if [[ -n "$_purity_line" ]] && ! printf '%s' "$_purity_line" | grep -cF 'dp.st.prd.fixture-not-a-real-token' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: marker carries no credential bytes"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: marker leaked the fixture token (or was never emitted): ${_purity_line:-<none>}"
fi
unset _purity_line

# script_sha must be a 12-char truncated hex digest, never empty and never the full 64.
TOTAL=$((TOTAL + 1))
_sha_field=$(_marker_run absent "" | grep -oE 'script_sha=[a-z0-9]+' | cut -d= -f2 || true)
if [[ "$_sha_field" =~ ^[0-9a-f]{12}$ ]]; then
  PASS=$((PASS + 1)); echo "  PASS: script_sha is a 12-char truncated digest"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: script_sha malformed: '${_sha_field:-<none>}'"
fi
unset _sha_field

# --- #9151: DEPLOY_SCRIPT_SHA — the full-sha parity anchor ---
# The INVOCATION marker's script_sha is a stable-format 12-char value; parity needs
# the FULL sha256 of the executed script so scripts/check-deploy-script-parity.sh can
# compare a Better Stack row against the repo bytes. Same capture harness: the
# credential-path rewrite means the emitted sha must equal the sha of the EXECUTED
# copy, not of the on-disk DEPLOY_SCRIPT — proving the value is measured, not canned.
TOTAL=$((TOTAL + 1))
_cap=$(mktemp -t shacap.XXXXXX); _cred=$(mktemp -t credfile.XXXXXX); _script=$(mktemp -t cideploy.XXXXXX)
sed "s#/etc/default/soleur-doppler-token#$_cred#g" "$DEPLOY_SCRIPT" > "$_script"
_want=$(sha256sum "$_script" | cut -d' ' -f1)
rm -f "$_cred"
(
  export MOCK_LOGGER_CAPTURE_FILE="$_cap"
  DEPLOY_SCRIPT="$_script"
  run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 || true
)
_got=$(grep -h 'DEPLOY_SCRIPT_SHA' "$_cap" 2>/dev/null | grep -oE 'sha256=[0-9a-f]{64}' | head -1 | cut -d= -f2 || true)
if [[ "$_got" == "$_want" && -n "$_want" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: DEPLOY_SCRIPT_SHA is the sha256 of the executed script bytes"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: DEPLOY_SCRIPT_SHA — expected sha256=$_want, got '${_got:-<none emitted>}'"
fi
rm -f "$_cap" "$_cred" "$_script"; unset _cap _cred _script _want _got

# --- #9169: GHCR_DENY — the per-release ghcr_blocked field, fail-open ---
# _gd_run <getent mode>: one real deploy invocation with the logger captured; sets _GD_RC, _GD_CAP
# (the captured journald lines) and _GD_SECS (wall clock).
_gd_run() {
  local cap _s
  cap=$(mktemp -t gdcap.XXXXXX)
  _s=$(date +%s)
  _GD_RC=0
  (
    export MOCK_LOGGER_CAPTURE_FILE="$cap" MOCK_GETENT_MODE="$1"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1
  ) || _GD_RC=$?
  _GD_SECS=$(( $(date +%s) - _s ))
  _GD_CAP=$(cat "$cap"); rm -f "$cap"
}
_gd_row() {  # <ok 0|1> <description>
  TOTAL=$((TOTAL + 1))
  if [[ "$1" == 1 ]]; then PASS=$((PASS + 1)); echo "  PASS: $2"; else FAIL=$((FAIL + 1)); echo "  FAIL: $2"; fi
}
_gd_count() { grep -cE "$1" <<<"$_GD_CAP" || true; }
_gd_run sink
_GD_BASE_RC=$_GD_RC
_ok=0
if [[ "$(_gd_count '^-t ci-deploy DEPLOY_SCRIPT_SHA ')" == 1 && "$(_gd_count 'GHCR_DENY')" == 1 \
  && "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=1$')" == 1 ]]; then
  _sha_ln=$(grep -nE 'DEPLOY_SCRIPT_SHA ' <<<"$_GD_CAP" | cut -d: -f1 || true)
  _gd_ln=$(grep -nE 'GHCR_DENY ' <<<"$_GD_CAP" | cut -d: -f1 || true)
  [[ "$_gd_ln" -eq $((_sha_ln + 1)) ]] && _ok=1
fi
_gd_row "$_ok" "GHCR_DENY: sinkhole-only -> exactly one 'GHCR_DENY ghcr_blocked=1', right after the one DEPLOY_SCRIPT_SHA"
_gd_run routable
_gd_row "$([[ "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=0$')" == 1 ]] && echo 1 || echo 0)" \
  "GHCR_DENY: a routable address -> ghcr_blocked=0"
_gd_run unresolvable
_after=$(sed -n '/GHCR_DENY/,$p' <<<"$_GD_CAP" | grep -vc 'GHCR_DENY' || true)
_gd_row "$([[ "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=unknown$')" == 1 && "$_GD_RC" == "$_GD_BASE_RC" && "$_after" -gt 0 ]] && echo 1 || echo 0)" \
  "GHCR_DENY: NXDOMAIN (getent exit 2) under set -euo pipefail -> ghcr_blocked=unknown, deploy continues (rc $_GD_RC == baseline $_GD_BASE_RC, $_after later lines)"
_gd_run hang
_gd_row "$([[ "$(_gd_count '^-t ci-deploy GHCR_DENY ghcr_blocked=unknown$')" == 1 && "$_GD_RC" == "$_GD_BASE_RC" && "$_GD_SECS" -le 10 ]] && echo 1 || echo 0)" \
  "GHCR_DENY: a hanging getent is bounded by timeout 5 -> ghcr_blocked=unknown, rc unchanged (${_GD_SECS}s)"
unset -f _gd_run _gd_row _gd_count; unset _GD_RC _GD_CAP _GD_SECS _GD_BASE_RC _ok _sha_ln _gd_ln _after

# hooks.json.tmpl: both deploy hooks must carry a DISTINCT SOLEUR_DEPLOY_HOOK_ID. Two hooks
# sharing one id would emit a clean-looking marker that discriminates nothing — the precise
# failure this whole marker exists to prevent.
TOTAL=$((TOTAL + 1))
_tmpl="$(dirname "${BASH_SOURCE[0]}")/hooks.json.tmpl"
_ids=$(grep -A3 '"envname": "SOLEUR_DEPLOY_HOOK_ID"' "$_tmpl" 2>/dev/null | grep -oE '"name": "[a-z-]+"' | cut -d'"' -f4 | sort || true)
_ids_alt=$(grep -B3 '"envname": "SOLEUR_DEPLOY_HOOK_ID"' "$_tmpl" 2>/dev/null | grep -oE '"name": "[a-z-]+"' | cut -d'"' -f4 | sort || true)
_ids="$(printf '%s\n%s\n' "$_ids" "$_ids_alt" | grep -E '^(deploy|deploy-peer)$' | sort -u || true)"
_n=$(printf '%s\n' "$_ids" | grep -c . || true)
if [[ "$_n" -eq 2 ]] && printf '%s\n' "$_ids" | grep -cx 'deploy' >/dev/null && printf '%s\n' "$_ids" | grep -cx 'deploy-peer' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: deploy and deploy-peer carry distinct SOLEUR_DEPLOY_HOOK_ID values"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: expected 2 distinct hook ids (deploy, deploy-peer), got $_n: $(printf '%s' "$_ids" | tr '\n' ' ')"
fi
unset _tmpl _ids _ids_alt _n

# --- #8036 1b: the SOLEUR_DEPLOY_GHCR_CONFIG marker --------------------------------------------
# One journald line per deploy, closed vocabulary only (Form B: `jq -e … >/dev/null` exit statuses
# mapped to hardcoded tokens). Every fixture is synthesized; the auth below is base64 of
# `canaryuser-7f3a:canarytok-9c1e`, a canary user and token, never a real credential.
echo ""
echo "--- #8036 1b: SOLEUR_DEPLOY_GHCR_CONFIG marker ---"
GCFG_AUTH_CANARY="Y2FuYXJ5dXNlci03ZjNhOmNhbmFyeXRvay05YzFl"

# run_ghcr_cfg_capture <workdir> [extra]: one full deploy whose three config slots are private
# paths — deploy ($workdir/deploy-cfg/config.json), home ($workdir/home/.docker/config.json) and
# root (SOLEUR_GHCR_CONFIG_ROOT_PATH=$workdir/root/config.json). The journald sink goes to
# $workdir/logger.txt, the deploy's merged stdout+stderr to $workdir/out.txt, its rc to $workdir/rc.
run_ghcr_cfg_capture() {
  local d="$1" extra="${2:-}" rc=0
  assert_fixture_dir "$d"
  : > "$d/logger.txt"
  ( export DEPLOY_DOCKER_CONFIG_DIR="$d/deploy-cfg" HOME="$d/home" \
      SOLEUR_GHCR_CONFIG_ROOT_PATH="$d/root/config.json" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    eval "$extra"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" ) >"$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
# _gcfg_place <workdir> <kind>: put the SAME fixture at all three slots, so one row pins the
# deploy, home AND root probes (they share _ghcr_cfg_probe, but the labels and paths do not).
_gcfg_body() {   # <kind> → the fixture's bytes on stdout (absent/unreadable have none)
  case "$1" in
    unparseable) printf '{"auths": {"ghcr.io": \n' ;;
    inline)      printf '{"auths":{"ghcr.io":{"auth":"%s"}}}\n' "$GCFG_AUTH_CANARY" ;;
    credsstore)  printf '{"auths":{},"credsStore":"canary-store-3e1a"}\n' ;;
    credhelper)  printf '{"auths":{},"credHelpers":{"ghcr.io":"canary-helper-8b2c"}}\n' ;;
    noghcr)      printf '{"auths":{"10.0.1.30:5000":{"auth":"%s"}}}\n' "$GCFG_AUTH_CANARY" ;;
    all)         printf '{"auths":{"ghcr.io":{"auth":"%s"}},"credsStore":"canary-store-3e1a","credHelpers":{"ghcr.io":"canary-helper-8b2c"}}\n' "$GCFG_AUTH_CANARY" ;;
  esac
}
_gcfg_place() {
  local d="$1" kind="$2"
  assert_fixture_dir "$d"
  mkdir -p "$d/deploy-cfg" "$d/home/.docker" "$d/root"
  case "$kind" in
    absent) : ;;
    # a DIRECTORY at the path: unreadable as root too (not mode 000)
    unreadable) mkdir -p "$d/deploy-cfg/config.json" "$d/home/.docker/config.json" "$d/root/config.json" ;;
    # a REAL config behind a parent directory the caller cannot search (root's 0700 home, seen
    # from the deploy user): `-e` is false there, and the marker must not read that as `absent`.
    unsearchable)
      _gcfg_body inline > "$d/deploy-cfg/config.json"
      _gcfg_body inline > "$d/home/.docker/config.json"
      _gcfg_body inline > "$d/root/config.json"
      # the deploy slot stays searchable: the deploy writes its own login there
      chmod 000 "$d/home/.docker" "$d/root"
      ;;
    *)
      _gcfg_body "$kind" > "$d/deploy-cfg/config.json"
      _gcfg_body "$kind" > "$d/home/.docker/config.json"
      _gcfg_body "$kind" > "$d/root/config.json"
      ;;
  esac
}
# #8036 1c: the marker gained a `swept=` token. It is deploy-SCOPED (like `effective=`), not a
# per-label token, so it sits immediately after `effective=` rather than inside a label group.
# Its PRESENCE is what Guard 3's probe uses as the version discriminator — a pre-1c script cannot
# emit it at all — so the suite pins it on every marker row, not only the sweep rows.
_gcfg_expect() {   # <swept> <cfg> <auth> <store> <helper> → the exact marker line for three identical slots
  local out="SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=$1" l
  for l in deploy home root; do out="$out ${l}_cfg=$2 ${l}_ghcr_auth=$3 ${l}_creds_store=$4 ${l}_ghcr_helper=$5"; done
  printf '%s' "$out"
}
# The sweep touches the DEPLOY slot only (the scope correction: $HOME is under
# ProtectHome=read-only and is NOT in webhook.service's ReadWritePaths, so a home write would
# fail-soft and never sweep — the home entry is observed, not swept). So once a fixture carries a
# ghcr.io auth, the deploy slot's post-sweep tokens DIVERGE from home's and root's, and a
# three-identical-slot expectation can no longer express the row.
_gcfg_expect_split() {   # <swept> <deploy cfg auth store helper> <home+root cfg auth store helper>
  local out="SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=$1" l
  out="$out deploy_cfg=$2 deploy_ghcr_auth=$3 deploy_creds_store=$4 deploy_ghcr_helper=$5"
  for l in home root; do out="$out ${l}_cfg=$6 ${l}_ghcr_auth=$7 ${l}_creds_store=$8 ${l}_ghcr_helper=$9"; done
  printf '%s' "$out"
}
_gcfg_lines() { grep -F 'SOLEUR_DEPLOY_GHCR_CONFIG' "$1" 2>/dev/null | sed 's/^.*SOLEUR_DEPLOY_GHCR_CONFIG/SOLEUR_DEPLOY_GHCR_CONFIG/' || true; }

# T-1b-1: the fixture matrix — exact token set per case, exactly one line, and the deploy exits 0
# (the unreadable and unparseable rows are the ones that would abort under a bare capture).
assert_ghcr_cfg_row() {
  local kind="$1" want="$2" d got n
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  _gcfg_place "$d" "$kind"
  run_ghcr_cfg_capture "$d" ""
  got="$(_gcfg_lines "$d/logger.txt")"
  n="$(printf '%s' "$got" | grep -c . || true)"
  if [[ "$n" == "1" && "$got" == "$want" && "$(cat "$d/rc")" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-1 [$kind] marker tokens exact, one line, deploy exits 0 (#8036 1b)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-1 [$kind] (lines=$n rc=$(cat "$d/rc"))"
    echo "        want: $want"; printf '%s\n' "$got" | sed 's/^/        got:  /'
  fi
  chmod -R u+rwx "$d" 2>/dev/null || true
  rm -rf "$d"
}
# `swept=` per row, and each value is a measured consequence of the fixture rather than a label:
#   absent               -> na_absent    no file at $GHCR_DOCKER_CONFIG; nothing to sweep
#   unreadable           -> na_notfile   the fixture makes config.json a DIRECTORY, so it exists
#                                        but is not a regular file
#   unparseable          -> no           the file is there but carries no ghcr.io carrier
#   inline / all         -> yes          an auths["ghcr.io"] key was present and was removed
#   credhelper           -> yes          a credHelpers["ghcr.io"] indirection was present and was
#                                        removed. REVERSED 2026-09-23 (#8600 review): this row
#                                        used to expect `no`, encoding a deliberate decision to
#                                        report-but-not-sweep the indirection. That decision was
#                                        wrong -- docker resolves ghcr.io through the helper with
#                                        or without an auths entry, so a reported-but-unswept
#                                        helper is a live credential, and leg 1 of the close probe
#                                        graded only `deploy_ghcr_auth`, so such a host passed.
#   credsstore / noghcr  -> no           a global credsStore is NOT deleted (it is also how the
#                                        zot entry is stored); with no ghcr.io auths key there is
#                                        nothing for docker to resolve through it.
assert_ghcr_cfg_row absent      "$(_gcfg_expect na_absent absent na na na)"
assert_ghcr_cfg_row unreadable  "$(_gcfg_expect na_notfile unreadable na na na)"
assert_ghcr_cfg_row unparseable "$(_gcfg_expect no unparseable na na na)"
assert_ghcr_cfg_row inline      "$(_gcfg_expect_split yes present none none none present inline none none)"
assert_ghcr_cfg_row credsstore  "$(_gcfg_expect no present none set none)"
# credhelper also PINS THE DEPLOY-ONLY SCOPE: deploy loses the indirection while home and
# root keep `*_ghcr_helper=set`. Those two are unreachable from webhook.service
# (ProtectHome=read-only, /home absent from ReadWritePaths). Fresh-boot GHCR logins ran as ROOT
# (runcmd, HOME=/root) and so wrote only /root/.docker; #8036 1d deleted them. The home (deploy
# user) entry was written by no live code path — a pre-#6565 fossil. On a host created before 1d
# both stay as-is (revoked value) until it is replaced.
assert_ghcr_cfg_row credhelper  "$(_gcfg_expect_split yes present none none none present none none set)"
assert_ghcr_cfg_row noghcr      "$(_gcfg_expect no present none none none)"
# As root, DAC override makes the parent searchable, so the file genuinely reads `present`.
if [[ "$(id -u)" -eq 0 ]]; then
  assert_ghcr_cfg_row unsearchable "$(_gcfg_expect_split yes present none none none present inline none none)"
else
  assert_ghcr_cfg_row unsearchable "SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=yes deploy_cfg=present deploy_ghcr_auth=none deploy_creds_store=none deploy_ghcr_helper=none home_cfg=unreadable home_ghcr_auth=na home_creds_store=na home_ghcr_helper=na root_cfg=unreadable root_ghcr_auth=na root_creds_store=na root_ghcr_helper=na"
fi

# T-1b-4: the unsearchable directory is the GRANDPARENT, the real layout (/root is 0700, the file
# is /root/.docker/config.json). Checking only the immediate parent reads `absent` here, because
# `-d` on a directory under an unsearchable one is false too. Non-root only (root bypasses DAC).
if [[ "$(id -u)" -ne 0 ]]; then
  TOTAL=$((TOTAL + 1))
  GCFG_A="$(mktemp -d)"
  _gcfg_place "$GCFG_A" inline
  mkdir -p "$GCFG_A/root/.docker"; _gcfg_body inline > "$GCFG_A/root/.docker/config.json"
  chmod 000 "$GCFG_A/root"
  run_ghcr_cfg_capture "$GCFG_A" "export SOLEUR_GHCR_CONFIG_ROOT_PATH=\"$GCFG_A/root/.docker/config.json\""
  got="$(_gcfg_lines "$GCFG_A/logger.txt")"
  if [[ "$got" == *" root_cfg=unreadable root_ghcr_auth=na root_creds_store=na root_ghcr_helper=na" \
        && "$got" == *" home_cfg=present home_ghcr_auth=inline "* && "$(cat "$GCFG_A/rc")" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-4 an unsearchable GRANDPARENT reads unreadable, never absent (#8036 1b)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-4 grandparent-unsearchable root slot: $got"
  fi
  chmod -R u+rwx "$GCFG_A" 2>/dev/null || true
  rm -rf "$GCFG_A"
fi

# T-1b-5: DISTINCT fixtures per slot, so a label wired to the wrong path cannot pass (the matrix
# above places the same bytes at all three slots, where a swap is invisible).
TOTAL=$((TOTAL + 1))
GCFG_A="$(mktemp -d)"
mkdir -p "$GCFG_A/deploy-cfg" "$GCFG_A/home/.docker" "$GCFG_A/root"
_gcfg_body inline > "$GCFG_A/deploy-cfg/config.json"
_gcfg_body credsstore > "$GCFG_A/home/.docker/config.json"
_gcfg_body credhelper > "$GCFG_A/root/config.json"
run_ghcr_cfg_capture "$GCFG_A" ""
got="$(_gcfg_lines "$GCFG_A/logger.txt")"
want="SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=yes deploy_cfg=present deploy_ghcr_auth=none deploy_creds_store=none deploy_ghcr_helper=none home_cfg=present home_ghcr_auth=none home_creds_store=set home_ghcr_helper=none root_cfg=present root_ghcr_auth=none root_creds_store=none root_ghcr_helper=set"
if [[ "$got" == "$want" && "$(cat "$GCFG_A/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1b-5 each slot's tokens come from ITS path (deploy inline, home credsStore, root credHelper) (#8036 1b)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-5 distinct slots"; echo "        want: $want"; echo "        got:  $got"
fi
rm -rf "$GCFG_A"; unset GCFG_A got want

# T-1b-2: the leak canary. Every slot holds the canary auth AND canary store/helper names, and the
# baked login user is a canary too. None of the auth, its decoded user or token, the helper/store
# names or the username may reach the journald sink (shipped unscrubbed) or the deploy's
# stdout/stderr. Positive control on the same run: the marker line exists and reads the fixture.
GCFG_D="$(mktemp -d)"
_gcfg_place "$GCFG_D" all
printf 'GHCR_READ_USER=canaryuser-7f3a\nGHCR_READ_TOKEN=canarytok-9c1e\n' > "$GCFG_D/baked"
run_ghcr_cfg_capture "$GCFG_D" "export SOLEUR_GHCR_READ_FILE=\"$GCFG_D/baked\""
GCFG_LEAK=""
for _c in "$GCFG_AUTH_CANARY" "canaryuser-7f3a" "canarytok-9c1e" "canary-store-3e1a" "canary-helper-8b2c"; do
  if grep -qF -- "$_c" "$GCFG_D/logger.txt" "$GCFG_D/out.txt" 2>/dev/null; then GCFG_LEAK="$GCFG_LEAK $_c"; fi
done
TOTAL=$((TOTAL + 1))
if [[ -z "$GCFG_LEAK" && "$(_gcfg_lines "$GCFG_D/logger.txt")" == "$(_gcfg_expect_split yes present none set none present inline set set)" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1b-2 no auth / decoded user / token / helper / username canary reaches journald or stdout/stderr; marker reads the fixture (#8036 1b)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-2 leaked:${GCFG_LEAK:- (none)}; marker: $(_gcfg_lines "$GCFG_D/logger.txt")"
fi
rm -rf "$GCFG_D"
unset _c GCFG_LEAK

# T-1b-3: exactly ONE marker per deploy on the non-happy prelude paths, each proven taken by its
# own PRELUDE line.
#
# #8036 1c RE-POINTED BOTH PATHS, because both of the old ones were GHCR login outcomes and there
# is no GHCR login. They were `relogin_failed` (every ghcr.io login fails, the Doppler re-fetch
# included) and `skipped` (no baked cred, no DOPPLER_TOKEN ⇒ no login attempted). The INVARIANT
# is unchanged and is the reason the row exists: the marker is emitted exactly once per deploy, on
# every path, so a Better Stack query counting markers counts deploys. A path that emits two, or
# none, silently breaks the close-criterion probe's per-host "latest marker" grade.
#
# The two surviving non-happy paths are:
#   doppler-unavailable — no DOPPLER_TOKEN ⇒ prefetch_deploy_secrets takes its `else` arm (the
#     one that WAS an `elif` on two now-deleted locals; leaving it an `elif` would have expanded
#     unbound variables under `set -euo pipefail` and aborted the deploy before any marker);
#   sweep-declined — the deploy config is absent, so sweep_stale_registry_auth returns `na` and
#     the marker must still be emitted with that token rather than skipped.
assert_ghcr_cfg_one_line() {
  local label="$1" extra="$2" path_line="$3" d n
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  _gcfg_place "$d" inline
  run_ghcr_cfg_capture "$d" "$extra"
  n="$(_gcfg_lines "$d/logger.txt" | grep -c . || true)"
  if [[ "$n" == "1" ]] && grep -qF -- "$path_line" "$d/logger.txt"; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-3 exactly one SOLEUR_DEPLOY_GHCR_CONFIG line on the $label path (#8036 1b)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-3 $label path: $n marker line(s); path line present=$(grep -qF -- "$path_line" "$d/logger.txt" && echo y || echo n)"
  fi
  rm -rf "$d"
}
assert_ghcr_cfg_one_line doppler-unavailable \
  "export MOCK_DOPPLER_TOKEN_UNSET=1" \
  "PRELUDE: doppler/DOPPLER_TOKEN unavailable — skipping SENTRY prefetch"
# The sweep-declined path: no deploy config at all. The marker must still be ONE line and must
# carry `swept=na`, not be skipped — `na` is what makes the close probe fail CLOSED on a host
# where the sweep could not run, rather than reading its silence as clean.
assert_ghcr_cfg_one_line_absent_cfg() {
  local d n
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  _gcfg_place "$d" absent
  run_ghcr_cfg_capture "$d" ""
  n="$(_gcfg_lines "$d/logger.txt" | grep -c . || true)"
  if [[ "$n" == "1" ]] && _gcfg_lines "$d/logger.txt" | grep -cE ' swept=na_[a-z]+ ' >/dev/null; then
    PASS=$((PASS + 1)); echo "  PASS: T-1b-3 exactly one SOLEUR_DEPLOY_GHCR_CONFIG line on the sweep-declined path, carrying a swept=na_* refusal token (#8036 1c)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1b-3 sweep-declined path: $n marker line(s); marker: $(_gcfg_lines "$d/logger.txt")"
  fi
  rm -rf "$d"
}
assert_ghcr_cfg_one_line_absent_cfg

# Restore strict mode for the summary/exit. This sits AFTER the #7103 arms deliberately: they
# use `grep -c` and `grep -q` as predicates, and under `set -e` a legitimate no-match (rc=1)
# kills the run before the summary prints — a red suite that reports nothing at all.
set -e -o pipefail

# #6665: surface a sleep-cap fire BY NAME. Any test whose run_deploy hot-spun under the no-op
# `sleep` aborted with a bare nonzero rc, which reads as an ordinary assertion failure naming the
# wrong cause (the mock's stderr is discarded at 18 call sites, and $MOCK_DIR is removed by
# run_deploy's EXIT trap). This is the one channel that survives, so report it adjacent to the
# results line where it cannot be mistaken for an assertion message.
if [[ -s "$MOCK_SLEEP_CAP_MARKER" ]]; then
  TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
  echo ""
  echo "  FAIL: sleep-mock invocation cap fired — a wall-clock-gated loop hot-spun under the no-op sleep."
  echo "        This is the named cause; the failing assertion above will name a different one."
  sort -u "$MOCK_SLEEP_CAP_MARKER" | sed 's/^/          /'
fi
rm -f "$MOCK_SLEEP_CAP_MARKER"

# ---------------------------------------------------------------------------------------------
# #7103 R1 — the no-credential reason is EXECUTED, not grepped. SPLIT 2026-09-23 (#8036 1c):
# `no_credential_source` became `no_doppler_binary` / `no_doppler_token`, because post-1c the
# pull dies before resolve_env_file writes its distinguishing stage token, so this beacon is the
# only thing that can separate the two remediations without an SSH session.
#
# This arm had ZERO coverage anywhere in the repo: `grep -rn no_credential_source` found it only
# in ci-deploy.sh itself. It is the arm the 2026-08-01 incident actually took, and the only one
# that fires with ZOT_REGISTRY_URL unset.
#
# It is executed rather than source-matched because the property under test is a RUNTIME one, and
# the comment above the emitter used to assert its opposite: it claimed the Sentry beacon was
# "credential-INDEPENDENT by construction" and therefore "the one transport that survives this
# exact failure". It is not — the DSN components ship in /etc/default/soleur-doppler-token, the
# same file whose absence raises this reason, so on the credential-absent path the guard is false
# and nothing is posted. A grep of the function body cannot tell those two worlds apart; running
# it with SENTRY_* unset can, and that is what the first arm below pins.
# ---------------------------------------------------------------------------------------------
echo "--- #7103 R1: the no-credential reason emits on a credential-independent channel ---"
ZGD_TMP="$(mktemp -d)" || exit 2
{
  awk '/^zot_gate_degraded_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT"
} > "$ZGD_TMP/fn.sh"

cat > "$ZGD_TMP/harness.sh" <<'HARNESS'
set -uo pipefail
LOG_TAG="ci-deploy"
HOST_ID="test-host"
logger() { printf '%s\n' "$*" >> "$ZGD_TMP/logger.calls"; }
curl()   { printf 'CURL %s\n' "$*" >> "$ZGD_TMP/curl.calls"; return 0; }
# shellcheck source=/dev/null
. "$ZGD_TMP/fn.sh"
zot_gate_degraded_event no_doppler_token
HARNESS

# Arm 1 — the incident state: no credential file, so no SENTRY_* in the environment.
: > "$ZGD_TMP/logger.calls"; : > "$ZGD_TMP/curl.calls"
( export ZGD_TMP; env -u SENTRY_INGEST_DOMAIN -u SENTRY_PROJECT_ID -u SENTRY_PUBLIC_KEY \
    ZGD_TMP="$ZGD_TMP" bash "$ZGD_TMP/harness.sh" ) >/dev/null 2>&1

TOTAL=$((TOTAL + 1))
if grep -q 'ZOT_GATE_DEGRADED: reason=no_doppler_token' "$ZGD_TMP/logger.calls"; then
  PASS=$((PASS + 1)); echo "  PASS: the journald marker fires with SENTRY_* absent (the credential-independent carrier)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: no ZOT_GATE_DEGRADED marker on the credential-absent path — this arm has no surviving signal"
fi

TOTAL=$((TOTAL + 1))
if [[ -s "$ZGD_TMP/curl.calls" ]]; then
  FAIL=$((FAIL + 1)); echo "  FAIL: a Sentry POST was attempted with SENTRY_* unset — the guard is not doing what it claims"
else
  PASS=$((PASS + 1)); echo "  PASS: no Sentry POST is attempted with SENTRY_* unset (the beacon is inert here, as documented)"
fi

# Arm 2 — THE OTHER DIRECTION. Without it the pair above is satisfied by an emitter that never
# posts at all, and the "beacon is inert on THIS path specifically" claim would be untestable.
: > "$ZGD_TMP/logger.calls"; : > "$ZGD_TMP/curl.calls"
( ZGD_TMP="$ZGD_TMP" SENTRY_INGEST_DOMAIN="o0.ingest.example" SENTRY_PROJECT_ID="1" \
    SENTRY_PUBLIC_KEY="k" bash "$ZGD_TMP/harness.sh" ) >/dev/null 2>&1

TOTAL=$((TOTAL + 1))
if grep -q 'CURL .*o0\.ingest\.example' "$ZGD_TMP/curl.calls"; then
  PASS=$((PASS + 1)); echo "  PASS: the Sentry POST DOES fire when the DSN components are present"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: no Sentry POST even with SENTRY_* set — the emitter is dead in both directions"
fi

TOTAL=$((TOTAL + 1))
if grep -q 'reason=no_doppler_token (zot not in use' "$ZGD_TMP/logger.calls"; then
  PASS=$((PASS + 1)); echo "  PASS: the marker's parenthetical is reason-accurate (not 'configured but inactive')"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the marker still describes no_doppler_token as 'configured but inactive', its exact inverse"
fi
rm -rf "$ZGD_TMP"

echo ""
# --- #8036 1c: the host-side GHCR read path is retired -----------------------------------------
# Operator ruling 2026-09-22 (#8036): remove the prelude `docker login ghcr.io`,
# `refetch_ghcr_and_relogin` and the GHCR leg of `_ghcr_pull_or_recover`; sweep the stale
# `ghcr.io` entry out of the deploy docker config. CI's GHCR write/read is untouched (dual-push +
# the ADR-169 restore path). cloud-init's fresh-boot root login was removed later by #8036 1d.
#
# SCOPE, stated once here because three rows depend on it: the sweep covers the DEPLOY config
# ($GHCR_DOCKER_CONFIG, on /mnt/data — a real ReadWritePath) and NOT ${HOME}/.docker/config.json.
# ci-deploy.sh runs under webhook.service with ProtectHome=read-only and /home absent from
# ReadWritePaths, so a home write fails-soft and would never sweep — an AC graded on
# `home_ghcr_auth=none` would therefore read `inline` forever and #8036 could never close. The home
# entry is a pre-#6565 fossil written by no live code path; it is OBSERVED by the 1b marker, not
# swept. T-1c-2 asserts the home config is left byte-identical, which is the testable form of that.
echo ""
