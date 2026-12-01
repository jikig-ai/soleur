#!/usr/bin/env bash
# Fixture tests for .github/scripts/tf-init-retry.sh, the bounded retry around
# `terraform init` in the inngest_host and inngest_host_replace jobs (Ref #12742).
#
# T1-T7, T9 run the helper with `terraform`, `sleep` and `timeout` stubs first on PATH, under the
# REAL timeout, because a stub's own exit is just another failed attempt to a loop that lost its
# bound. T8 reads the two workflow steps that call it.
#
# Bash only (run-all.sh contract, #6454): no terraform, no python, no network.
set -uo pipefail
export LC_ALL=C
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
SCRIPT="$REPO_ROOT/.github/scripts/tf-init-retry.sh"
WORKFLOW="$REPO_ROOT/.github/workflows/apply-web-platform-infra.yml"
[[ -f "$SCRIPT" ]] || { echo "FAIL: $SCRIPT not found"; exit 1; }
[[ -f "$WORKFLOW" ]] || { echo "FAIL: $WORKFLOW not found"; exit 1; }
REAL_TIMEOUT=$(command -v timeout) || { echo "FAIL: no timeout(1)"; exit 1; }

# Canonical fixture-root guard, byte-for-byte from plugins/soleur/test/test-helpers.sh.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

TMP=$(mktemp -d "${TMPDIR%/}/tf-init-retry-test.XXXXXXXX")
assert_fixture_dir "$TMP"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
pass() { echo "PASS [$1]"; PASS=$((PASS+1)); }
fail() { echo "FAIL [$1]: $2"; FAIL=$((FAIL+1)); }
# eq <label> <actual> <expected>
eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "expected '$3', got '$2'"; fi; }

# Instrument self-test: the helpers must be able to accept AND reject, or no verdict below counts.
eq "selftest-right" a a >/dev/null
eq "selftest-wrong" a b >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf 'FATAL: eq() cannot accept or cannot reject (PASS=%s FAIL=%s)\n' "$PASS" "$FAIL"
  exit 1
fi
PASS=0
FAIL=0

# ---------------------------------------------------------------------------
# Stubs
# ---------------------------------------------------------------------------
assert_fixture_dir "$TMP"
mkdir -p "$TMP/bin" "$TMP/infra"
INFRA_REAL=$(cd "$TMP/infra" && pwd -P)

cat > "$TMP/bin/terraform" <<'STUB'
#!/bin/bash
# Fails the first $FAILS calls; call n exits with the n-th word of $RC (the last repeats). Refuses any argv it was not told to expect.
printf '%s|%s\n' "$(pwd -P)" "$*" >> "${CALLS_TF:?}"
if [[ "$*" != "init -input=false -lockfile=readonly" ]]; then echo "STUB-REFUSED argv: $*" >&2; exit 64; fi
n=$(grep -c . "$CALLS_TF")
echo "TF-STDOUT-MARKER"
if (( n <= FAILS )); then
  echo "${TF_STDERR:-Error: Failed to install provider 618}" >&2
  codes=($RC)
  (( n > ${#codes[@]} )) && n=${#codes[@]}
  exit "${codes[n-1]}"
fi
exit 0
STUB
cat > "$TMP/bin/timeout" <<'STUB'
#!/bin/bash
# Records its own argv, requires the exact per-attempt bound, then runs the rest.
printf '%s\n' "$*" >> "${CALLS_TO:?}"
if [[ "${1-} ${2-} ${3-}" != "-k 10 90" ]]; then echo "STUB-REFUSED timeout: $*" >&2; exit 64; fi
shift 3
exec "$@"
STUB
cat > "$TMP/bin/sleep" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${CALLS_SL:?}"
if [[ "${SLEEP_INT:-0}" == 1 ]]; then
  pid=$(cat "${HELPER_PID:?}")
  if [[ ! "$pid" =~ ^[1-9][0-9]*$ ]] || (( pid == 1 )); then echo "STUB-REFUSED pid: $pid" >&2; exit 64; fi
  kill -INT "$pid"
fi
exit 0
STUB
chmod +x "$TMP/bin/terraform" "$TMP/bin/timeout" "$TMP/bin/sleep"

# drive [VAR=value ... | env -u VAR]: run the helper from the fixture root; sets OUT, RC_GOT, TF_N,
# SLEEPS. --default-signal=INT: a suite started with `&` inherits SIGINT ignored, and bash cannot
# trap a signal that was ignored on entry. The helper's own PID is written to helper.pid before the
# exec, so the sleep stub signals that one process and never a parent it looked up
# (plugins/soleur/scripts/scan-ancestor-signal-helpers.py refuses the parent form).
drive() {
  assert_fixture_dir "$TMP"
  : > "$TMP/tf.calls"; : > "$TMP/to.calls"; : > "$TMP/sl.calls"; : > "$TMP/helper.pid"
  RC_GOT=0
  # shellcheck disable=SC2016  # $$, $HELPER_PID and $1 belong to the inner bash
  ( cd "$TMP" && env --default-signal=INT -u CDPATH PATH="$TMP/bin:$PATH" CALLS_TF="$TMP/tf.calls" \
      CALLS_TO="$TMP/to.calls" CALLS_SL="$TMP/sl.calls" HELPER_PID="$TMP/helper.pid" \
      INFRA_DIR=infra FAILS=0 RC=1 "$@" \
      "$REAL_TIMEOUT" -k 2 20 bash -c 'echo "$$" > "$HELPER_PID" || exit 66; exec bash "$1"' _ "$SCRIPT" \
  ) > "$TMP/out" 2>&1 || RC_GOT=$?
  OUT=$(cat "$TMP/out")
  TF_N=$(grep -c . "$TMP/tf.calls")
  SLEEPS=$(tr '\n' ' ' < "$TMP/sl.calls"); SLEEPS=${SLEEPS% }
}
count() { grep -c -- "$1" <<< "$OUT"; }

# ---------------------------------------------------------------------------
# Helper rows
# ---------------------------------------------------------------------------
drive FAILS=0
eq "T1 first try works: rc" "$RC_GOT" 0
eq "T1 first try works: calls" "$TF_N" 1
eq "T1 first try works: no sleep" "$SLEEPS" ""
eq "T1 first try works: no annotation" "$(count '^::')" 0

drive FAILS=1
eq "T2 success after a 618: rc" "$RC_GOT" 0
eq "T2 success after a 618: calls" "$TF_N" 2
eq "T2 success after a 618: sleeps" "$SLEEPS" "10"
eq "T2 success after a 618: one warning" "$(count '^::warning::')" 1
eq "T2 success after a 618: warning names attempt, code and wait" \
   "$(count '^::warning::terraform init attempt 1/4 exited 1; retrying in 10s$')" 1

drive FAILS=3
eq "T3 last attempt works: rc" "$RC_GOT" 0
eq "T3 last attempt works: calls" "$TF_N" 4
eq "T3 last attempt works: sleeps" "$SLEEPS" "10 20 40"
eq "T3 last attempt works: three warnings" "$(count '^::warning::')" 3
eq "T3 last attempt works: the last warning" \
   "$(count '^::warning::terraform init attempt 3/4 exited 1; retrying in 40s$')" 1
eq "T3 last attempt works: no error" "$(count '^::error::')" 0

drive FAILS=99 RC=1
eq "T4 persistent failure is bounded: rc" "$RC_GOT" 1
eq "T4 persistent failure is bounded: calls" "$TF_N" 4
eq "T4 persistent failure is bounded: sleeps" "$SLEEPS" "10 20 40"
eq "T4 persistent failure is bounded: one error" \
   "$(count '^::error::terraform init failed on all 4 attempts; last exit 1$')" 1

drive FAILS=99 RC="7 5 4 3" TF_STDERR="Error: Invalid provider configuration"
eq "T5 non-download error: the LAST attempt's code" "$RC_GOT" 3
eq "T5 non-download error: stdout kept on every attempt" "$(count 'TF-STDOUT-MARKER')" 4
eq "T5 non-download error: stderr kept on every attempt" "$(count 'Error: Invalid provider configuration')" 4
for code in 124 137; do   # an attempt cut by timeout(1)
  drive FAILS=99 RC="$code"
  eq "T5 attempt cut by timeout ($code): its own code" "$RC_GOT" "$code"
  eq "T5 attempt cut by timeout ($code): calls" "$TF_N" 4
  eq "T5 attempt cut by timeout ($code): sleeps" "$SLEEPS" "10 20 40"
done

drive FAILS=99
eq "T6 every terraform call: directory and argv" "$(sort -u "$TMP/tf.calls")" \
   "$INFRA_REAL|init -input=false -lockfile=readonly"
eq "T6 every timeout call: argv" "$(sort -u "$TMP/to.calls")" \
   "-k 10 90 terraform init -input=false -lockfile=readonly"
eq "T6 one timeout call per attempt" "$(grep -c . "$TMP/to.calls")" 4

# bash 5.2: `cd ""` succeeds, so only `${INFRA_DIR:?}` refuses the empty arm there.
for arm in "env -u INFRA_DIR" "INFRA_DIR=" "INFRA_DIR=no-such-dir"; do
  # shellcheck disable=SC2086  # `env -u INFRA_DIR` must split into words
  drive $arm
  eq "T7 no usable INFRA_DIR ($arm): refuses" "$RC_GOT" 1
  eq "T7 no usable INFRA_DIR ($arm): 0 terraform calls" "$TF_N" 0
  [[ "$arm" == *no-such* ]] || eq "T7 no usable INFRA_DIR ($arm): the guard refused" \
     "$(count 'INFRA_DIR: parameter null or not set')" 1
done

drive FAILS=99 SLEEP_INT=1
eq "T9 cancelled during a wait: rc" "$RC_GOT" 130
eq "T9 cancelled during a wait: 1 terraform call" "$TF_N" 1

# ---------------------------------------------------------------------------
# T8 wiring: the two callers
# ---------------------------------------------------------------------------
# job_block <job>: that job's lines, from its 2-space key to the next 2-space key.
job_block() { awk -v j="  $1:" '$0 == j {on=1; print; next} on && /^  [A-Za-z_]/ {exit} on' "$WORKFLOW"; }
# init_steps <job>: every step of the job whose name starts with "Terraform init", comments and
# blank lines dropped, each step prefixed by a line "STEP".
init_steps() {
  job_block "$1" | awk '
    /^      - /                  { on = ($0 ~ /^      - name: Terraform init/); if (on) print "STEP" }
    on && /^    [^ ]/            { on = 0 }
    on && !/^[[:space:]]*(#|$)/  { print }'
}
EXPECT="STEP
      - name: Terraform init
        run: exec bash .github/scripts/tf-init-retry.sh"
for job in inngest_host inngest_host_replace; do
  steps=$(init_steps "$job")
  eq "T8 $job: the one init step's whole content" "$steps" "$EXPECT"
  code=$(job_block "$job" | grep -v '^[[:space:]]*#')
  eq "T8 $job: no other terraform init on one line" \
     "$(grep -cE 'terraform.*[[:space:]]init([^[:alnum:]_-]|$)' <<< "$code")" 0
  eq "T8 $job: the helper is called once" "$(grep -c 'tf-init-retry' <<< "$code")" 1
  # A job-level env could re-point INFRA_DIR or set TF_CLI_ARGS_init; the others could move or mask the step.
  eq "T8 $job: no job-level env, defaults or continue-on-error" \
     "$(grep -cE '^    (env|defaults|continue-on-error):' <<< "$code")" 0
done
eq "T8 INFRA_DIR is the workflow-level value" \
   "$(grep -c '^  INFRA_DIR: apps/web-platform/infra$' "$WORKFLOW")" 1
eq "T8 no workflow-level defaults" "$(grep -c '^defaults:' "$WORKFLOW")" 0

# ---------------------------------------------------------------------------
TOTAL=$((PASS + FAIL))
echo ""
echo "$PASS passed, $FAIL failed ($TOTAL assertions)"
# Anti-vacuity floor (= the green count, 2026-12-01): raise when adding rows, never lower it silently.
MIN_ASSERTIONS=51
if (( TOTAL < MIN_ASSERTIONS )); then
  printf 'FAIL: only %s assertions ran, expected >= %s (a block was deleted or short-circuited)\n' "$TOTAL" "$MIN_ASSERTIONS"
  exit 1
fi
(( FAIL == 0 )) || exit 1
exit 0
