#!/usr/bin/env bash
# Unit and mutation suite for plugins/soleur/scripts/lib/shellcheck-polite.sh (#13636).
# Tests serialization, nice/ionice politeness, transparent passthrough, lock-path safety,
# blocked-SIGALRM defense (#7697), SIGTERM cleanup, scripts/lint-workflows.sh 3-branch
# routing, and explicit-array call-site wiring across all routed local callers.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
WRAPPER="$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"
LINT_WF="$REPO_ROOT/scripts/lint-workflows.sh"

passes=0
fails=0
CASES_RUN=0
FAILED=()

pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); printf '  FAIL: %s\n' "$1" >&2; }

# Instrument self-test (ADR-193): prove both verdict helpers actually record.
_iv_p="$passes"; _iv_f="$fails"; _iv_n="${#FAILED[@]}"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$passes" -ne $((_iv_p + 1)) || "$fails" -ne $((_iv_f + 1)) || "${#FAILED[@]}" -ne $((_iv_n + 1)) ]]; then
  printf '[FATAL] instrument self-test: verdict helpers did not both record\n' >&2
  exit 1
fi
passes=0; fails=0; FAILED=(); CASES_RUN=0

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

SANDBOX="$(mktemp -d)"; assert_fixture_dir "$SANDBOX"
BG_PIDS=()
# shellcheck disable=SC2329 # invoked via EXIT/INT/TERM traps
cleanup_suite() {
  local p
  for p in ${BG_PIDS[@]+"${BG_PIDS[@]}"}; do
    kill -TERM "$p" 2>/dev/null || true
  done
  for p in ${BG_PIDS[@]+"${BG_PIDS[@]}"}; do
    wait "$p" 2>/dev/null || true
  done
  rm -rf "$SANDBOX"
}
trap 'cleanup_suite' EXIT
trap 'cleanup_suite; exit 130' INT
trap 'cleanup_suite; exit 143' TERM

BASH_REAL="$(type -P bash 2>/dev/null || true)"
ENV_REAL="$(type -P env 2>/dev/null || true)"
MKTEMP_REAL="$(type -P mktemp 2>/dev/null || true)"
DIRNAME_REAL="$(type -P dirname 2>/dev/null || true)"
FLOCK_REAL="$(type -P flock 2>/dev/null || true)"
TIMEOUT_REAL="$(type -P timeout 2>/dev/null || type -P gtimeout 2>/dev/null || true)"
PY_REAL="$(type -P python3 2>/dev/null || true)"
SLEEP_REAL="$(type -P sleep 2>/dev/null || true)"
FIND_REAL="$(type -P find 2>/dev/null || true)"
MKDIR_REAL="$(type -P mkdir 2>/dev/null || true)"
CAT_REAL="$(type -P cat 2>/dev/null || true)"
RM_REAL="$(type -P rm 2>/dev/null || true)"
ACTIONLINT_REAL="$(type -P actionlint 2>/dev/null || true)"
SHELLCHECK_REAL="$(type -P shellcheck 2>/dev/null || true)"

if [[ -z "$PY_REAL" || -z "$FLOCK_REAL" || -z "$TIMEOUT_REAL" ]]; then
  printf '[FATAL] python3, flock, and timeout are required for shellcheck-polite.test.sh\n' >&2
  exit 2
fi

make_case_dir() {
  local d="$SANDBOX/$1"
  assert_fixture_dir "$d"
  rm -rf "$d"
  mkdir -p "$d/bin" "$d/lock"
  chmod 700 "$d/lock"
  printf '%s' "$d"
}

link_core_bins() {
  local bin="$1"
  [[ -n "$BASH_REAL" ]] && ln -sf "$BASH_REAL" "$bin/bash"
  [[ -n "$ENV_REAL" ]] && ln -sf "$ENV_REAL" "$bin/env"
  [[ -n "$MKTEMP_REAL" ]] && ln -sf "$MKTEMP_REAL" "$bin/mktemp"
  [[ -n "$DIRNAME_REAL" ]] && ln -sf "$DIRNAME_REAL" "$bin/dirname"
  [[ -n "$FLOCK_REAL" ]] && ln -sf "$FLOCK_REAL" "$bin/flock"
  [[ -n "$TIMEOUT_REAL" ]] && ln -sf "$TIMEOUT_REAL" "$bin/timeout"
  [[ -n "$PY_REAL" ]] && ln -sf "$PY_REAL" "$bin/python3"
  [[ -n "$SLEEP_REAL" ]] && ln -sf "$SLEEP_REAL" "$bin/sleep"
  [[ -n "$FIND_REAL" ]] && ln -sf "$FIND_REAL" "$bin/find"
  [[ -n "$MKDIR_REAL" ]] && ln -sf "$MKDIR_REAL" "$bin/mkdir"
  [[ -n "$CAT_REAL" ]] && ln -sf "$CAT_REAL" "$bin/cat"
  [[ -n "$RM_REAL" ]] && ln -sf "$RM_REAL" "$bin/rm"
  return 0
}

echo "== Guard 2: shellcheck-polite.sh unit & mutation suite =="

# T00: Wrapper exists, is executable (0755), and passes bash -n
CASES_RUN=$((CASES_RUN + 1))
if [[ -x "$WRAPPER" ]] && bash -n "$WRAPPER" 2>/dev/null; then
  pass "T00-wrapper-executable-and-valid-syntax"
else
  fail "T00-wrapper-executable-and-valid-syntax: missing, non-executable, or syntax error at $WRAPPER"
fi

# T01: Concurrent same-UID serialization (zero overlap between two 0.4s stub runs)
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t01)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
id="$1"
t0="$(python3 -I -c 'import time; print(f"{time.monotonic():.6f}")')"
printf 'START %s %s\n' "$id" "$t0" >> "$T01_LOG"
python3 -I -c 'import time; time.sleep(0.4)'
t1="$(python3 -I -c 'import time; print(f"{time.monotonic():.6f}")')"
printf 'END %s %s\n' "$id" "$t1" >> "$T01_LOG"
exit 0
STUB
chmod +x "$d/bin/shellcheck"
: >"$d/events.log"
T01_LOG="$d/events.log" SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" bash "$WRAPPER" A >"$d/outA" 2>"$d/errA" &
pidA=$!
T01_LOG="$d/events.log" SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" bash "$WRAPPER" B >"$d/outB" 2>"$d/errB" &
pidB=$!
rcA=0; wait "$pidA" || rcA=$?
rcB=0; wait "$pidB" || rcB=$?
t01_ok=0
"$PY_REAL" -I - "$d/events.log" <<'PY' || t01_ok=$?
import sys
rows = [l.strip().split() for l in open(sys.argv[1]) if l.strip()]
if len(rows) != 4:
    sys.exit(1)
# Expect START X, END X, START Y, END Y (strict serialization)
if rows[0][0] != "START" or rows[1][0] != "END" or rows[0][1] != rows[1][1]:
    sys.exit(2)
if rows[2][0] != "START" or rows[3][0] != "END" or rows[2][1] != rows[3][1]:
    sys.exit(3)
if float(rows[2][2]) < float(rows[1][2]):
    sys.exit(4)
PY
if [[ "$rcA" -eq 0 && "$rcB" -eq 0 && "$t01_ok" -eq 0 && ! -s "$d/errA" && ! -s "$d/errB" ]]; then
  pass "T01-concurrent-serialization-zero-overlap"
else
  fail "T01-concurrent-serialization-zero-overlap: rcA=$rcA rcB=$rcB check=$t01_ok log=$(tr '\n' '|' <"$d/events.log") errA=$(cat "$d/errA") errB=$(cat "$d/errB")"
fi

# T02: nice -n 19, ionice -t -c3, stdin/stdout/stderr passthrough, and exact exit codes (0, 1, 2, 4)
d="$(make_case_dir t02)"
link_core_bins "$d/bin"
cat >"$d/bin/nice" <<'STUB'
#!/usr/bin/env bash
printf 'NICE:%s\n' "$*" >> "$T02_ARGV"
shift 2
exec "$@"
STUB
cat >"$d/bin/ionice" <<'STUB'
#!/usr/bin/env bash
printf 'IONICE:%s\n' "$*" >> "$T02_ARGV"
shift 2
exec "$@"
STUB
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf 'SC:%s\n' "$*" >> "$T02_ARGV"
printf 'OPTS:%s\n' "${SHELLCHECK_OPTS:-}" >> "$T02_ARGV"
cat > "$T02_STDIN"
printf '[{"file":"-","line":1,"code":2086}]\n'
printf 'sc-diagnostic\n' >&2
exit "${T02_EXIT:-0}"
STUB
chmod +x "$d/bin/nice" "$d/bin/ionice" "$d/bin/shellcheck"
for want_rc in 0 1 2 4; do
  CASES_RUN=$((CASES_RUN + 1))
  : >"$d/argv.log"; : >"$d/stdin.txt"
  rc=0
  printf '#!/bin/sh\necho %s\n' "\$x" | T02_ARGV="$d/argv.log" T02_STDIN="$d/stdin.txt" T02_EXIT="$want_rc" \
    SHELLCHECK_OPTS="-e SC2034" SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" \
    bash "$WRAPPER" --norc -f json - >"$d/out" 2>"$d/err" || rc=$?
  if [[ "$rc" -eq "$want_rc" ]] \
     && grep -Fq 'NICE:-n 19 ' "$d/argv.log" \
     && grep -Fq 'IONICE:-t -c3 ' "$d/argv.log" \
     && grep -qxF 'SC:--norc -f json -' "$d/argv.log" \
     && grep -qxF 'OPTS:-e SC2034' "$d/argv.log" \
     && grep -qxF '[{"file":"-","line":1,"code":2086}]' "$d/out" \
     && grep -qxF 'sc-diagnostic' "$d/err" \
     && grep -Fq -- "echo \$x" "$d/stdin.txt"; then
    pass "T02-passthrough-nice-ionice-stdin-rc${want_rc}"
  else
    fail "T02-passthrough-nice-ionice-stdin-rc${want_rc}: rc=$rc argv=$(tr '\n' '|' <"$d/argv.log") out=$(cat "$d/out") err=$(cat "$d/err")"
  fi
done

# T03: Zero-arg invocation under set -u succeeds without unbound "$@" error
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t03)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf 'argc=%d\n' "$#"
exit 0
STUB
chmod +x "$d/bin/shellcheck"
rc=0
SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" bash "$WRAPPER" >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 && "$(cat "$d/out")" == "argc=0" && ! -s "$d/err" ]]; then
  pass "T03-zero-arg-passthrough-set-u-safe"
else
  fail "T03-zero-arg-passthrough-set-u-safe: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T04: ionice container EPERM tolerance (-t required)
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t04)"
link_core_bins "$d/bin"
cat >"$d/bin/ionice" <<'STUB'
#!/usr/bin/env bash
has_t=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -t) has_t=1; shift ;;
    -c3) shift ;;
    -c) shift 2 ;;
    *) break ;;
  esac
done
if [[ "$has_t" -ne 1 ]]; then
  printf 'ionice: ioprio_set failed: Operation not permitted\n' >&2
  exit 1
fi
exec "$@"
STUB
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/ionice" "$d/bin/shellcheck"
rc=0
SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" bash "$WRAPPER" foo.sh >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 && "$(cat "$d/out")" == "[]" && ! -s "$d/err" ]]; then
  pass "T04-ionice-t-container-eperm-safe"
else
  fail "T04-ionice-t-container-eperm-safe: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T05: Minimal PATH omitting flock, nice, and ionice degrades silently
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t05)"
[[ -n "$BASH_REAL" ]] && ln -sf "$BASH_REAL" "$d/bin/bash"
[[ -n "$ENV_REAL" ]] && ln -sf "$ENV_REAL" "$d/bin/env"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf 'minimal-ok:%s\n' "$*"
exit 1
STUB
chmod +x "$d/bin/shellcheck"
rc=0
env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" "$BASH_REAL" "$WRAPPER" a.sh >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 1 && "$(cat "$d/out")" == "minimal-ok:a.sh" && ! -s "$d/err" ]]; then
  pass "T05-minimal-path-silent-degradation"
else
  fail "T05-minimal-path-silent-degradation: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T06: Missing shellcheck exits 127 with stderr diagnostic
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t06)"
link_core_bins "$d/bin"
rc=0
env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" "$BASH_REAL" "$WRAPPER" a.sh >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 127 && ! -s "$d/out" ]] && grep -Fq 'shellcheck not found' "$d/err"; then
  pass "T06-missing-shellcheck-exits-127"
else
  fail "T06-missing-shellcheck-exits-127: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T07a: Self-recursion symlink with no real shellcheck exits 127 (no infinite loop)
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t07a)"
link_core_bins "$d/bin"
ln -sf "$WRAPPER" "$d/bin/shellcheck"
rc=0
"$TIMEOUT_REAL" 5 env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" bash "$WRAPPER" a.sh >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 127 && ! -s "$d/out" ]] && grep -Fq 'shellcheck not found' "$d/err"; then
  pass "T07a-self-symlink-no-recursion-exits-127"
else
  fail "T07a-self-symlink-no-recursion-exits-127: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T07b: Self-symlink earlier in PATH skips self and runs real shellcheck later in PATH
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t07b)"
mkdir -p "$d/bin2"
link_core_bins "$d/bin"
ln -sf "$WRAPPER" "$d/bin/shellcheck"
cat >"$d/bin2/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf 'real-sc-ran:%s\n' "$*"
exit 0
STUB
chmod +x "$d/bin2/shellcheck"
rc=0
"$TIMEOUT_REAL" 5 env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin:$d/bin2" bash "$WRAPPER" b.sh >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 && "$(cat "$d/out")" == "real-sc-ran:b.sh" && ! -s "$d/err" ]]; then
  pass "T07b-self-symlink-skips-to-real-shellcheck"
else
  fail "T07b-self-symlink-skips-to-real-shellcheck: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T08a-f: Lock-path safety rejections (warn on stderr, run unlocked, pure stdout, do not follow/open)
run_unsafe_case() {
  local name="$1" lock_dir_val="$2" extra_bin="$3" expect_target_absent="$4"
  CASES_RUN=$((CASES_RUN + 1))
  local rc=0
  local run_path="$extra_bin"
  SOLEUR_SHELLCHECK_LOCK_DIR="$lock_dir_val" PATH="$run_path" bash "$WRAPPER" test.sh >"$d/out" 2>"$d/err" || rc=$?
  local target_ok=1
  if [[ -n "$expect_target_absent" && -e "$expect_target_absent" ]]; then
    target_ok=0
  fi
  if [[ "$rc" -eq 0 && "$(cat "$d/out")" == "[]" && "$target_ok" -eq 1 ]] \
     && grep -Fq 'unsafe lock path, running unlocked' "$d/err"; then
    pass "$name"
  else
    fail "$name: rc=$rc target_ok=$target_ok out=$(cat "$d/out") err=$(cat "$d/err")"
  fi
}

# T08a: symlinked lock_dir
d="$(make_case_dir t08a)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
mkdir -p "$d/real-target"; chmod 700 "$d/real-target"
ln -s "$d/real-target" "$d/sym-dir"
run_unsafe_case "T08a-symlink-lock-dir" "$d/sym-dir" "$d/bin" "$d/real-target/shellcheck.lock"

# T08b: trailing-slash symlinked lock_dir/
d="$(make_case_dir t08b)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
mkdir -p "$d/real-target"; chmod 700 "$d/real-target"
ln -s "$d/real-target" "$d/sym-dir"
run_unsafe_case "T08b-trailing-slash-symlink-lock-dir" "$d/sym-dir///" "$d/bin" "$d/real-target/shellcheck.lock"

# T08c: group-writable (0770) lock_dir
d="$(make_case_dir t08c)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
chmod 770 "$d/lock"
run_unsafe_case "T08c-group-writable-lock-dir" "$d/lock" "$d/bin" "$d/lock/shellcheck.lock"

# T08d: failing find stub (fail-closed, never || true)
d="$(make_case_dir t08d)"
link_core_bins "$d/bin"
rm -f "$d/bin/find"
cat >"$d/bin/find" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/find" "$d/bin/shellcheck"
run_unsafe_case "T08d-failing-find-fails-closed" "$d/lock" "$d/bin" "$d/lock/shellcheck.lock"

# T08e: symlinked shellcheck.lock
d="$(make_case_dir t08e)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
ln -s "$d/should-not-create" "$d/lock/shellcheck.lock"
run_unsafe_case "T08e-symlink-lock-file" "$d/lock" "$d/bin" "$d/should-not-create"

# T08f: FIFO at shellcheck.lock (must not hang on open(2))
d="$(make_case_dir t08f)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
mkfifo "$d/lock/shellcheck.lock"
CASES_RUN=$((CASES_RUN + 1))
rc=0
"$TIMEOUT_REAL" 5 env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" bash "$WRAPPER" test.sh >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 && "$(cat "$d/out")" == "[]" ]] && grep -Fq 'unsafe lock path, running unlocked' "$d/err"; then
  pass "T08f-fifo-lock-file-not-opened"
else
  fail "T08f-fifo-lock-file-not-opened: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T08g: 0755 lock_dir rejected (0o077 mask prevents cross-user O_RDONLY flock DoS)
d="$(make_case_dir t08g)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
chmod 755 "$d/lock"
run_unsafe_case "T08g-0755-lock-dir-rejected" "$d/lock" "$d/bin" "$d/lock/shellcheck.lock"

# T08h: lock_dir="/" rejected
d="$(make_case_dir t08h)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
run_unsafe_case "T08h-root-dir-rejected" "/" "$d/bin" ""

# T08i: find absent -> python3 -I fallback accepts 0700 and rejects 0755
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t08i)"
link_core_bins "$d/bin"
rm -f "$d/bin/find"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
rc_ok=0
env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" "$BASH_REAL" "$WRAPPER" a.sh >"$d/out1" 2>"$d/err1" || rc_ok=$?
chmod 755 "$d/lock"
rc_bad=0
env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" "$BASH_REAL" "$WRAPPER" a.sh >"$d/out2" 2>"$d/err2" || rc_bad=$?
if [[ "$rc_ok" -eq 0 && ! -s "$d/err1" && "$rc_bad" -eq 0 ]] && grep -Fq 'unsafe lock path, running unlocked' "$d/err2"; then
  pass "T08i-find-absent-python3-fallback-enforces-0700"
else
  fail "T08i-find-absent-python3-fallback-enforces-0700: rc_ok=$rc_ok err1=$(cat "$d/err1") rc_bad=$rc_bad err2=$(cat "$d/err2")"
fi

# T08j: both find and python3 absent -> fails closed (unsafe lock path warning, unlocked)
d="$(make_case_dir t08j)"
link_core_bins "$d/bin"
rm -f "$d/bin/find" "$d/bin/python3"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
run_unsafe_case "T08j-find-and-python3-absent-fails-closed" "$d/lock" "$d/bin" "$d/lock/shellcheck.lock"

# T08k: non-timeout flock error (rc=64 EX_USAGE) degrades unlocked with diagnostic, never 124
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t08k)"
link_core_bins "$d/bin"
rm -f "$d/bin/flock"
cat >"$d/bin/flock" <<'STUB'
#!/usr/bin/env bash
exit 64
STUB
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '[]\n'
exit 0
STUB
chmod +x "$d/bin/flock" "$d/bin/shellcheck"
rc=0
env -i SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" "$BASH_REAL" "$WRAPPER" a.sh >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 && "$(cat "$d/out")" == "[]" ]] && grep -Fq 'flock failed (rc=64), running unlocked' "$d/err"; then
  pass "T08k-flock-non-timeout-rc-degrades-unlocked"
else
  fail "T08k-flock-non-timeout-rc-degrades-unlocked: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T09: Lock-wait timeout returns 124 (never 1) and does not invoke shellcheck
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t09)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
echo ran > "$T09_RAN"
exit 0
STUB
chmod +x "$d/bin/shellcheck"
: >"$d/lock/shellcheck.lock"
( exec 8>"$d/lock/shellcheck.lock"; "$FLOCK_REAL" -x 8; : >"$d/lock.held"; exec "$SLEEP_REAL" 15 ) &
holder_pid=$!
BG_PIDS+=("$holder_pid")
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40; do
  [[ -e "$d/lock.held" ]] && break
  "$PY_REAL" -I -c 'import time; time.sleep(0.05)'
done
rc=0
T09_RAN="$d/ran" SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" SOLEUR_SHELLCHECK_LOCK_WAIT_S=1 PATH="$d/bin" \
  bash "$WRAPPER" a.sh >"$d/out" 2>"$d/err" || rc=$?
kill -TERM "$holder_pid" 2>/dev/null || true
wait "$holder_pid" 2>/dev/null || true
if [[ "$rc" -eq 124 && ! -e "$d/ran" && ! -s "$d/out" ]] && grep -Fq 'timed out waiting for host shellcheck lock' "$d/err"; then
  pass "T09-lock-wait-timeout-returns-124"
else
  fail "T09-lock-wait-timeout-returns-124: rc=$rc ran=$(test -e "$d/ran" && echo yes || echo no) out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T10: #7697 blocked SIGALRM still times out cleanly (rc=124) within timeout bound
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t10)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
echo ran > "$T10_RAN"
exit 0
STUB
chmod +x "$d/bin/shellcheck"
: >"$d/lock/shellcheck.lock"
( exec 8>"$d/lock/shellcheck.lock"; "$FLOCK_REAL" -x 8; : >"$d/lock.held"; exec "$SLEEP_REAL" 15 ) &
holder_pid=$!
BG_PIDS+=("$holder_pid")
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40; do
  [[ -e "$d/lock.held" ]] && break
  "$PY_REAL" -I -c 'import time; time.sleep(0.05)'
done
rc=0
T10_RAN="$d/ran" SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" SOLEUR_SHELLCHECK_LOCK_WAIT_S=1 SOLEUR_SHELLCHECK_LOCK_SLACK_S=2 PATH="$d/bin" \
  "$TIMEOUT_REAL" 10 "$PY_REAL" -I -c '
import os, signal, sys
signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGALRM})
os.execv("/usr/bin/env", ["/usr/bin/env", "bash", sys.argv[1], "a.sh"])
' "$WRAPPER" >"$d/out" 2>"$d/err" || rc=$?
kill -TERM "$holder_pid" 2>/dev/null || true
wait "$holder_pid" 2>/dev/null || true
if [[ "$rc" -eq 124 && ! -e "$d/ran" ]] && grep -Fq 'timed out waiting for host shellcheck lock' "$d/err"; then
  pass "T10-blocked-sigalrm-7697-bounded-124"
else
  fail "T10-blocked-sigalrm-7697-bounded-124: rc=$rc ran=$(test -e "$d/ran" && echo yes || echo no) err=$(cat "$d/err")"
fi

# T11a: SIGTERM mid-lock-wait exits 143 within 2s and closes FD 9
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t11a)"
link_core_bins "$d/bin"
rm -f "$d/bin/flock"
cat >"$d/bin/flock" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do
  if [[ "\$a" == "-w" ]]; then
    : >"$d/waiting.flag"
    break
  fi
done
exec "$FLOCK_REAL" "\$@"
EOF
chmod +x "$d/bin/flock"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$d/bin/shellcheck"
: >"$d/lock/shellcheck.lock"
( exec 8>"$d/lock/shellcheck.lock"; "$FLOCK_REAL" -x 8; : >"$d/lock.held"; exec "$SLEEP_REAL" 15 ) &
holder_pid=$!
BG_PIDS+=("$holder_pid")
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40; do
  [[ -e "$d/lock.held" ]] && break
  "$PY_REAL" -I -c 'import time; time.sleep(0.05)'
done
SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" SOLEUR_SHELLCHECK_LOCK_WAIT_S=30 PATH="$d/bin" \
  bash "$WRAPPER" a.sh >"$d/out" 2>"$d/err" &
waiter_pid=$!
BG_PIDS+=("$waiter_pid")
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40; do
  [[ -e "$d/waiting.flag" ]] && break
  "$PY_REAL" -I -c 'import time; time.sleep(0.05)'
done
t0=$SECONDS
kill -TERM "$waiter_pid" 2>/dev/null || true
rc=0; wait "$waiter_pid" || rc=$?
elapsed=$((SECONDS - t0))
kill -TERM "$holder_pid" 2>/dev/null || true
wait "$holder_pid" 2>/dev/null || true
lock_free=0
"$FLOCK_REAL" -n -x "$d/lock/shellcheck.lock" "$BASH_REAL" -c ':' || lock_free=$?
if [[ "$rc" -eq 143 && -e "$d/waiting.flag" && "$elapsed" -le 2 && "$lock_free" -eq 0 ]]; then
  pass "T11a-sigterm-mid-lock-wait-exits-143"
else
  fail "T11a-sigterm-mid-lock-wait-exits-143: rc=$rc waiting=$(test -e "$d/waiting.flag" && echo yes || echo no) elapsed=$elapsed lock_free=$lock_free"
fi

# T11b: SIGTERM mid-scan exits 143 within 2s, kills shellcheck, releases lock immediately
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t11b)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "$T11B_PID"
exec sleep 30
STUB
chmod +x "$d/bin/shellcheck"
T11B_PID="$d/sc.pid" SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" \
  bash "$WRAPPER" a.sh >"$d/out" 2>"$d/err" &
wpid=$!
BG_PIDS+=("$wpid")
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40; do
  [[ -s "$d/sc.pid" ]] && break
  "$PY_REAL" -I -c 'import time; time.sleep(0.05)'
done
t0=$SECONDS
kill -TERM "$wpid" 2>/dev/null || true
rc=0; wait "$wpid" || rc=$?
elapsed=$((SECONDS - t0))
sc_pid="$(cat "$d/sc.pid" 2>/dev/null || true)"
sc_alive=0
if [[ -n "$sc_pid" ]] && kill -0 "$sc_pid" 2>/dev/null; then
  sc_alive=1
  kill -KILL "$sc_pid" 2>/dev/null || true
fi
lock_free=0
"$FLOCK_REAL" -n -x "$d/lock/shellcheck.lock" "$BASH_REAL" -c ':' || lock_free=$?
if [[ "$rc" -eq 143 && -n "$sc_pid" && "$elapsed" -le 2 && "$sc_alive" -eq 0 && "$lock_free" -eq 0 ]]; then
  pass "T11b-sigterm-mid-scan-kills-and-releases-lock"
else
  fail "T11b-sigterm-mid-scan-kills-and-releases-lock: rc=$rc sc_pid=${sc_pid:-empty} elapsed=$elapsed sc_alive=$sc_alive lock_free=$lock_free"
fi

# T12: Exported BASH_FUNC_shellcheck%% is bypassed by type -aP
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t12)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf 'binary-ran\n'
exit 0
STUB
chmod +x "$d/bin/shellcheck"
rc=0
(
  # shellcheck disable=SC2329
  shellcheck() { printf 'function-hijacked\n'; return 99; }
  export -f shellcheck
  SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" bash "$WRAPPER" a.sh >"$d/out" 2>"$d/err"
) || rc=$?
if [[ "$rc" -eq 0 && "$(cat "$d/out")" == "binary-ran" ]]; then
  pass "T12-exported-bash-func-bypassed"
else
  fail "T12-exported-bash-func-bypassed: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T13: Sourced API contract under set -u (double-source, prefix, acquire idempotent, release frees lock)
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t13)"
link_core_bins "$d/bin"
rc=0
(
  set -u
  export SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock"
  export PATH="$d/bin"
  # shellcheck source=/dev/null
  . "$WRAPPER"
  # shellcheck source=/dev/null
  . "$WRAPPER"
  shellcheck_polite_build_prefix
  # Empty prefix expansion must be set -u safe
  set -- ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "probe-arg"
  [[ "$1" == "probe-arg" ]] || exit 11
  shellcheck_polite_lock_acquire || exit 12
  # Idempotent second acquire must succeed
  shellcheck_polite_lock_acquire || exit 13
  # While held, another process cannot acquire non-blocking
  if "$FLOCK_REAL" -n -x "$d/lock/shellcheck.lock" "$BASH_REAL" -c ':' 2>/dev/null; then
    exit 14
  fi
  shellcheck_polite_lock_release
  # Stderr must still work after lock release (regression pin for braced `{ exec 9>&-; } 2>/dev/null`)
  printf 'stderr-still-open\n' >&2
  # After release, another process CAN acquire non-blocking
  "$FLOCK_REAL" -n -x "$d/lock/shellcheck.lock" "$BASH_REAL" -c ':' || exit 15
) >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 && "$(cat "$d/err")" == "stderr-still-open" ]]; then
  pass "T13-sourced-api-set-u-and-lock-lifecycle"
else
  fail "T13-sourced-api-set-u-and-lock-lifecycle: rc=$rc out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T13b: Exported _SOLEUR_SHELLCHECK_POLITE_LOADED=1 cannot bypass sourcing (P1 security pin)
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t13b)"
link_core_bins "$d/bin"
rc=0
# shellcheck disable=SC2016 # $1 expands in the child bash -c shell
env -i _SOLEUR_SHELLCHECK_POLITE_LOADED=1 SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" "$BASH_REAL" -u -c '
  . "$1"
  declare -F shellcheck_polite_lock_acquire >/dev/null || exit 21
  shellcheck_polite_lock_acquire || exit 22
  shellcheck_polite_lock_release || exit 23
' _ "$WRAPPER" >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 && ! -s "$d/err" ]]; then
  pass "T13b-exported-loaded-guard-cannot-bypass-sourcing"
else
  fail "T13b-exported-loaded-guard-cannot-bypass-sourcing: rc=$rc err=$(cat "$d/err")"
fi

# T14: scripts/lint-workflows.sh 3-branch synthesized workflow test
SYN_WF="$SANDBOX/t14-workflow.yml"
cat >"$SYN_WF" <<'YAML'
name: test-sc2086
on: push
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - name: unquoted-var
        run: |
          foo="bar baz"
          echo $foo
YAML

# T14a: shellcheck present -> passes -shellcheck=<wrapper> to actionlint and reports SC2086
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t14a)"
link_core_bins "$d/bin"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
printf 'WRAPPER_INVOKED:%s\n' "$*" >> "$T14A_LOG"
printf '[{"file":"-","line":2,"endLine":2,"column":6,"endColumn":10,"level":"info","code":2086,"message":"Double quote to prevent globbing and word splitting."}]\n'
exit 1
STUB
cat >"$d/bin/actionlint" <<'STUB'
#!/usr/bin/env bash
sc_path=""
for arg in "$@"; do
  case "$arg" in
    -shellcheck=*) sc_path="${arg#-shellcheck=}" ;;
  esac
done
printf 'ACTIONLINT_ARGS:%s\n' "$*" >> "$T14A_LOG"
if [[ -z "$sc_path" ]]; then
  printf 'no -shellcheck passed\n'
  exit 0
fi
printf 'foo=bar\necho $foo\n' | "$sc_path" --norc -f json -s bash - >/dev/null
sc_rc=$?
if [[ "$sc_rc" -eq 1 ]]; then
  printf 'test.yml:10:11: shellcheck reported issue in this script: SC2086:info:2:6: Double quote [shellcheck]\n'
  exit 1
fi
exit 0
STUB
chmod +x "$d/bin/shellcheck" "$d/bin/actionlint"
: >"$d/t14a.log"
rc=0
T14A_LOG="$d/t14a.log" SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" PATH="$d/bin" \
  bash "$LINT_WF" "$SYN_WF" >"$d/out" 2>"$d/err" || rc=$?
live_ok=1
if [[ -n "$ACTIONLINT_REAL" && -n "$SHELLCHECK_REAL" ]]; then
  live_rc=0
  SOLEUR_SHELLCHECK_LOCK_DIR="$d/lock" bash "$LINT_WF" "$SYN_WF" >"$d/live.out" 2>"$d/live.err" || live_rc=$?
  if [[ "$live_rc" -ne 0 ]] || ! grep -Fq 'SC2086' "$d/live.out"; then
    live_ok=0
  fi
fi
if [[ "$rc" -eq 0 && "$live_ok" -eq 1 ]] \
   && grep -Fq -- "-shellcheck=" "$d/t14a.log" \
   && grep -Fq 'shellcheck-polite.sh' "$d/t14a.log" \
   && grep -Fq 'WRAPPER_INVOKED:' "$d/t14a.log" \
   && grep -Fq 'SC2086' "$d/out"; then
  pass "T14a-lint-workflows-routes-via-wrapper-when-shellcheck-present"
else
  fail "T14a-lint-workflows-routes-via-wrapper-when-shellcheck-present: rc=$rc live_ok=$live_ok log=$(tr '\n' '|' <"$d/t14a.log") out=$(tr '\n' '|' <"$d/out")"
fi

# T14b: shellcheck present + non-executable wrapper -> exits 1 loudly
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t14b)"
link_core_bins "$d/bin"
mkdir -p "$d/repo/scripts" "$d/repo/plugins/soleur/scripts/lib"
cp "$LINT_WF" "$d/repo/scripts/lint-workflows.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/repo/plugins/soleur/scripts/lib/shellcheck-polite.sh"
chmod 644 "$d/repo/plugins/soleur/scripts/lib/shellcheck-polite.sh"
cat >"$d/bin/shellcheck" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
cat >"$d/bin/actionlint" <<'STUB'
#!/usr/bin/env bash
echo actionlint-should-not-run > "$T14B_AL"
exit 0
STUB
chmod +x "$d/bin/shellcheck" "$d/bin/actionlint"
rc=0
T14B_AL="$d/al.ran" PATH="$d/bin" bash "$d/repo/scripts/lint-workflows.sh" "$SYN_WF" >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 1 && ! -e "$d/al.ran" ]] && grep -Fq 'shellcheck-polite.sh' "$d/err"; then
  pass "T14b-lint-workflows-fails-loud-on-non-executable-wrapper"
else
  fail "T14b-lint-workflows-fails-loud-on-non-executable-wrapper: rc=$rc al_ran=$(test -e "$d/al.ran" && echo yes || echo no) err=$(cat "$d/err")"
fi

# T14c: shellcheck absent from PATH -> omits -shellcheck and exits 0
CASES_RUN=$((CASES_RUN + 1))
d="$(make_case_dir t14c)"
link_core_bins "$d/bin"
cat >"$d/bin/actionlint" <<'STUB'
#!/usr/bin/env bash
printf 'ACTIONLINT_ARGS:%s\n' "$*" >> "$T14C_LOG"
for arg in "$@"; do
  case "$arg" in
    -shellcheck=*) printf 'unexpected -shellcheck\n' >&2; exit 3 ;;
  esac
done
exit 0
STUB
chmod +x "$d/bin/actionlint"
: >"$d/t14c.log"
rc=0
env -i T14C_LOG="$d/t14c.log" PATH="$d/bin" TMPDIR="$d" "$BASH_REAL" "$LINT_WF" "$SYN_WF" >"$d/out" 2>"$d/err" || rc=$?
if [[ "$rc" -eq 0 ]] && grep -Fq 'ACTIONLINT_ARGS:' "$d/t14c.log" && ! grep -Fq -- '-shellcheck=' "$d/t14c.log"; then
  pass "T14c-lint-workflows-omits-shellcheck-when-absent"
else
  fail "T14c-lint-workflows-omits-shellcheck-when-absent: rc=$rc log=$(cat "$d/t14c.log") out=$(cat "$d/out") err=$(cat "$d/err")"
fi

# T15: Explicit-array call-site wiring check across the 7 routed local callers
# (edges declared in scripts/lib/test-affected-paths.sh under AFFECTED_PLUGINS_SOLEUR_TEST_SHELLCHECK_POLITE_TEST_SH_PATHS).
ROUTED_CALLERS=(
  "$REPO_ROOT/scripts/lint-workflows.sh"
  "$REPO_ROOT/plugins/soleur/skills/verification-scaffold/test/manifest.test.sh"
  "$REPO_ROOT/apps/web-platform/infra/inngest-key-rotate-workflow.test.sh"
  "$REPO_ROOT/apps/web-platform/infra/inngest-link-flip-workflow.test.sh"
  "$REPO_ROOT/apps/web-platform/infra/inngest-nic-wait.test.sh"
  "$REPO_ROOT/apps/web-platform/infra/key-rotate-workflow.test.sh"
  "$REPO_ROOT/plugins/soleur/test/pr-overlap-preflight.test.sh"
)

check_caller_wired() {
  "$PY_REAL" -I - "$1" <<'PY'
import re, sys
p = sys.argv[1]
lines = open(p).read().splitlines()
has_wrapper = False
bare_hits = []
for idx, raw in enumerate(lines, 1):
    stripped = raw.lstrip()
    if stripped.startswith("#"):
        continue
    code = re.sub(r'\s+#.*$', '', raw)
    if "shellcheck-polite.sh" in code:
        has_wrapper = True
    # Remove quoted string literals, availability probes, actionlint flag, and wrapper path
    scrub = re.sub(r'"[^"]*"|\'[^\']*\'', ' "" ', code)
    scrub = re.sub(r'\b(command\s+-v|type\s+-[a-zA-Z]*P)\s+shellcheck\b', '', scrub)
    scrub = re.sub(r'-shellcheck=[^\s]*', '', scrub)
    scrub = scrub.replace("shellcheck-polite.sh", "")
    # Flag any remaining bare executable `shellcheck` token (including indented, after if/then, or after check "...")
    if re.search(r'(^|[\s;&|!(\`])shellcheck(\s|$|[;&|)])', scrub):
        bare_hits.append((idx, raw))
if not has_wrapper:
    print(f"MISSING_WRAPPER:{p}")
    sys.exit(1)
if bare_hits:
    for idx, raw in bare_hits:
        print(f"BARE_CALL:{p}:{idx}:{raw}")
    sys.exit(2)
PY
}

CASES_RUN=$((CASES_RUN + 1))
wiring_bad=""
for caller in "${ROUTED_CALLERS[@]}"; do
  wout=""
  wrc=0
  wout="$(check_caller_wired "$caller" 2>&1)" || wrc=$?
  if [[ "$wrc" -ne 0 ]]; then
    wiring_bad="${wiring_bad}${wout}; "
  fi
done
if [[ -z "$wiring_bad" ]]; then
  pass "T15a-all-7-routed-callers-wired-no-bare-shellcheck"
else
  fail "T15a-all-7-routed-callers-wired-no-bare-shellcheck: $wiring_bad"
fi

# T15b: Mutation proofs — reverting a caller to bare shellcheck (even when wrapper is also referenced!) must exit 2 (BARE_CALL)
CASES_RUN=$((CASES_RUN + 1))
mut_ok=1
mut_diag=""
for mut_kind in indented if_clause check_wrapper; do
  mut_file="$SANDBOX/t15-mutant-${mut_kind}.sh"
  case "$mut_kind" in
    indented)
      cat >"$mut_file" <<'MUT'
#!/usr/bin/env bash
WRAPPER="plugins/soleur/scripts/lib/shellcheck-polite.sh"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S warning "$SCRIPT"
fi
MUT
      ;;
    if_clause)
      cat >"$mut_file" <<'MUT'
#!/usr/bin/env bash
WRAPPER="plugins/soleur/scripts/lib/shellcheck-polite.sh"
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -s sh "$HELPER"; then echo ok; fi
fi
MUT
      ;;
    check_wrapper)
      cat >"$mut_file" <<'MUT'
#!/usr/bin/env bash
WRAPPER="plugins/soleur/scripts/lib/shellcheck-polite.sh"
if command -v shellcheck >/dev/null 2>&1; then check "B2 shellcheck is clean" shellcheck "$BODY"; fi
MUT
      ;;
  esac
  mut_rc=0
  mut_out="$(check_caller_wired "$mut_file" 2>&1)" || mut_rc=$?
  if [[ "$mut_rc" -ne 2 ]] || ! grep -Fq 'BARE_CALL:' <<<"$mut_out"; then
    mut_ok=0
    mut_diag="${mut_diag}${mut_kind}(rc=$mut_rc out=$mut_out) "
  fi
done
if [[ "$mut_ok" -eq 1 ]]; then
  pass "T15b-wiring-check-catches-indented-if-and-check-mutants-rc2"
else
  fail "T15b-wiring-check-catches-indented-if-and-check-mutants-rc2: $mut_diag"
fi

echo
echo "cases_run=$CASES_RUN passes=$passes fails=$fails ledger=${#FAILED[@]}"
_min_cases=35
if [[ "$CASES_RUN" -lt "$_min_cases" ]]; then
  printf '[FATAL] assertion floor: only %s case(s) ran, floor is %s\n' "$CASES_RUN" "$_min_cases" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$CASES_RUN" ]]; then
  printf '[FATAL] %s verdicts for %s cases\n' "$((passes + fails))" "$CASES_RUN" >&2
  exit 1
fi
if [[ "${#FAILED[@]}" -ne "$fails" ]]; then
  printf '[FATAL] ledger/counter disagree: %s vs %s\n' "${#FAILED[@]}" "$fails" >&2
  exit 1
fi
if [[ "${#FAILED[@]}" -ne 0 ]]; then
  printf '[FATAL] %s failing assertion(s):\n' "${#FAILED[@]}" >&2
  printf '  - %s\n' "${FAILED[@]}" >&2
  exit 1
fi
echo "shellcheck-polite: all $passes cases passed"
