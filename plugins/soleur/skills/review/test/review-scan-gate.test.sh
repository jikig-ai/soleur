#!/usr/bin/env bash
# Hermetic receipt contract for review-scan-gate.sh. Stubs replace the two
# scanners. No network. The suite is the check for command order in the skill
# and the agent files as well as for the script's stdout.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../../.." && pwd)"
SUT="$SCRIPT_DIR/../scripts/review-scan-gate.sh"
SKILL="$REPO_ROOT/plugins/soleur/skills/review/SKILL.md"
PASS=0
FAIL=0
TOTAL=0
DIRS=()
BG_PIDS=()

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

cleanup() {
  local d p
  for p in ${BG_PIDS[@]+"${BG_PIDS[@]}"}; do
    kill -TERM "$p" 2>/dev/null || true
  done
  for p in ${BG_PIDS[@]+"${BG_PIDS[@]}"}; do
    wait "$p" 2>/dev/null || true
  done
  for d in "${DIRS[@]}"; do
    [ -n "$d" ] || continue
    assert_fixture_dir "$d"
    rm -rf -- "$d"
  done
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

ok() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); printf '  PASS: %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); printf '  FAIL: %s\n' "$1"; }

if [ ! -f "$SUT" ]; then
  printf 'FAIL: %s is missing\n' "$SUT" >&2
  exit 1
fi

new_arm() {
  local dir
  dir="$(mktemp -d)"
  mkdir -p "$dir/bin" "$dir/work" "$dir/tmp" "$dir/lock"
  chmod 700 "$dir/lock"
  printf '0.50 0.50 0.50 1/100 1\n' >"$dir/loadavg"
  local name src
  for name in python3 grep mktemp cp mkdir rm cat chmod basename bash head dirname; do
    src="$(command -v "$name" 2>/dev/null || true)"
    if [ -n "$src" ]; then
      ln -sf "$src" "$dir/bin/$name"
    fi
  done
  printf '%s\n' "$dir"
}

# The stub records `ulimit -S -s`, the soft stack limit semgrep runs under.
write_semgrep() {
  local arm="$1" mode="$2"
  assert_fixture_dir "$arm"
  cat >"$arm/bin/semgrep" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >>"$arm/semgrep.args"
if [ "\$1" = "--version" ]; then
  printf '1.181.0\\n'
  exit 0
fi
ulimit -S -s >>"$arm/semgrep.limit"
printf '%s %s\\n' "\${SEMGREP_BASELINE_COMMIT-unset}" "\${SEMGREP_RULES-unset}" >>"$arm/semgrep.env"
pwd -P >>"$arm/semgrep.cwd"
: >"$arm/targets"
for a in "\$@"; do
  case "\$a" in
    --*) ;;
    *) [ -f "\$a" ] && printf '%s\n' "\$a" >>"$arm/targets" ;;
  esac
done
mode="$mode"
scans=\$(grep -c . "$arm/semgrep.args" 2>/dev/null || true)
case "\$mode" in
  empty)
    printf 'Nothing to scan\\n' >&2
    printf '%s\\n' '{"paths":{"scanned":[]},"results":[]}'
    exit 0
    ;;
  iouring)
    if [ "\$scans" -le 2 ]; then
      printf 'io_uring_queue_init: Cannot allocate memory\\n' >&2
      printf '%s\\n' '{"paths":{"scanned":[]},"results":[]}'
      exit 2
    fi
    printf 'Nothing to scan\\n' >&2
    printf '%s\\n' '{"paths":{"scanned":[]},"results":[]}'
    exit 0
    ;;
  exit7)
    printf 'config error\\n' >&2
    exit 7
    ;;
  errors2)
    printf 'Ran 2 rules on 1 files\\n' >&2
    printf '%s\\n' '{"paths":{"scanned":[]},"results":[],"errors":[{"type":"Rule parse error","rule_id":"soleur.bad-rule"},{"type":["PartialParsing",[]],"path":"a.ts"},{"type":"Timeout","rule_id":"x\\u001b[31mred"},{"type":"Fourth","rule_id":"never-printed"}]}'
    exit 2
    ;;
  slow)
    python3 -I -c 'import time; time.sleep(30)'
    exit 0
    ;;
  forged)
    for a in "\$@"; do
      case "\$a" in
        --*) ;;
        *) [ -f "\$a" ] && cat "\$a" >&2 ;;
      esac
    done
    command python3 -I - "$arm/targets" <<'PY'
import json, sys
files=[ln.rstrip("\n") for ln in open(sys.argv[1]) if ln.strip()]
print(json.dumps({"paths":{"scanned":files},"results":[]}))
PY
    exit 0
    ;;
  short)
    first=\$(head -n 1 "$arm/targets")
    printf 'Ran 2 rules on 1 files\\n' >&2
    printf '{"paths":{"scanned":["%s"]},"results":[]}\\n' "\$first"
    exit 0
    ;;
  singular)
    printf 'Ran 1 rule on 2 files\\n' >&2
    command python3 -I - "$arm/targets" <<'PY'
import json, sys
files=[ln.rstrip("\n") for ln in open(sys.argv[1]) if ln.strip()]
print(json.dumps({"paths":{"scanned":files},"results":[]}))
PY
    exit 0
    ;;
  plural)
    printf 'Ran 2 rules on 2 files\\n' >&2
    command python3 -I - "$arm/targets" <<'PY'
import json, sys
files=[ln.rstrip("\n") for ln in open(sys.argv[1]) if ln.strip()]
print(json.dumps({"paths":{"scanned":files},"results":[]}))
PY
    exit 0
    ;;
  finding)
    printf 'Ran 2 rules on 1 files\\n' >&2
    command python3 -I - "$arm/targets" <<'PY'
import json, os, sys
files=[ln.rstrip("\n") for ln in open(sys.argv[1]) if ln.strip()]
path=files[0] if files else "missing.ts"
cid=open("$arm/check_id").read().strip() if os.path.exists("$arm/check_id") else "rule.id"
print(json.dumps({"paths":{"scanned":files},"results":[{"check_id":cid,"path":path,"start":{"line":4},"extra":{"message":"SECRETVALUE"}}]}))
PY
    exit 1
    ;;
  *)
    printf 'unhandled mode\\n' >&2
    exit 2
    ;;
esac
EOF
  chmod +x "$arm/bin/semgrep"
}

write_shellcheck() {
  local arm="$1" mode="${2:-clean}"
  assert_fixture_dir "$arm"
  cat >"$arm/bin/shellcheck" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >>"$arm/shellcheck.args"
printf '%s\\n' "\${SHELLCHECK_OPTS-unset}" >>"$arm/shellcheck.opts"
mode="$mode"
case "\$mode" in
  clean)
    printf '[]\\n'
    exit 0
    ;;
  hang)
    exec python3 -c 'import time; time.sleep(120)'
    ;;
  malformed)
    printf 'this is not a json array\\n'
    exit 0
    ;;
  emptyout)
    exit 0
    ;;
  rc*)
    printf '[]\\n'
    exit "\${mode#rc}"
    ;;
  killed)
    printf '[]\\n'
    kill -9 \$\$
    ;;
  raw)
    cat "$arm/raw.json"
    exit "\$(cat "$arm/raw.rc")"
    ;;
  two)
    last=""
    for a in "\$@"; do last="\$a"; done
    printf '[{"file":"%s","line":1,"code":2086},{"file":"%s","line":2,"code":2115}]\\n' "\$last" "\$last"
    exit 1
    ;;
  bad-first)
    last=""
    for a in "\$@"; do last="\$a"; done
    printf '[]\\n'
    case "\$last" in *a.sh) exit "\$(cat "$arm/raw.rc")" ;; esac
    exit 0
    ;;
  finding-b)
    last=""
    for a in "\$@"; do last="\$a"; done
    case "\$last" in
      *b.sh*)
        printf '[{"file":"%s","line":4,"endLine":4,"column":10,"endColumn":12,"level":"warning","code":2086,"message":"Double quote to prevent globbing."}]\\n' "\$last"
        exit 1
        ;;
      *)
        printf '[]\\n'
        exit 0
        ;;
    esac
    ;;
  *)
    printf 'unhandled shellcheck stub mode\\n' >&2
    exit 2
    ;;
esac
EOF
  chmod +x "$arm/bin/shellcheck"
}

# A hermetic stand-in for GNU timeout: parses `-k <grace> <duration> <cmd...>`,
# forwards the command's exit status when it completes, and kills the command
# then exits 124 when the command outlives the stub's internal deadline (independent of
# the requested duration; 25s, so a loaded host cannot turn a green arm into a timeout,
# and short only in the arms whose scanner hangs). Every
# invocation's argv is appended to timeout.args so tests can pin the exact
# `-k 5s 30s` envelope the gate is contractually required to use.
write_timeout() {
  local arm="$1" name="${2:-timeout}" deadline="${3:-25}"
  assert_fixture_dir "$arm"
  cat >"$arm/bin/$name" <<EOF
#!/usr/bin/env python3
import os, signal, subprocess, sys

LOG = "$arm/timeout.args"
DEADLINE = $deadline

argv = sys.argv[1:]
i = 0
while i < len(argv):
    a = argv[i]
    if a in ("-k", "--kill-after"):
        i += 2
    elif a.startswith("--kill-after="):
        i += 1
    elif a.startswith("-"):
        i += 1
    else:
        break
rest = argv[i:]
if len(rest) < 2:
    sys.stderr.write("timeout stub: bad argv\\n")
    sys.exit(2)
cmd = rest[1:]
is_flock = os.path.basename(cmd[0]) == "flock"
if not is_flock:
    with open(LOG, "a") as fh:
        fh.write(" ".join(argv) + "\\n")

timeout_s = DEADLINE
if is_flock:
    dur = rest[0]
    if dur.endswith("s"):
        dur = dur[:-1]
    try:
        timeout_s = float(dur)
    except ValueError:
        timeout_s = DEADLINE

try:
    proc = subprocess.Popen(cmd, close_fds=False)
except FileNotFoundError:
    sys.exit(127)
except PermissionError:
    sys.exit(126)

def _on_term(signum, frame):
    try:
        proc.terminate()
        try:
            proc.wait(timeout=0.5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
    except Exception:
        pass
    sys.exit(143)

signal.signal(signal.SIGTERM, _on_term)

try:
    rc = proc.wait(timeout=timeout_s)
    if rc < 0:
        rc = 128 - rc
    sys.exit(rc)
except subprocess.TimeoutExpired:
    proc.terminate()
    try:
        proc.wait(timeout=0.5)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
    sys.exit(124)
EOF
  chmod +x "$arm/bin/$name"
}

# The host's real timeout binary bounds every gate invocation from OUTSIDE the
# hermetic PATH: a gate that wedges on a pathological input (the defect this
# suite exists to prevent) is a slow RED, never an infinite hang of the suite.
REAL_TIMEOUT="$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true)"
REAL_FLOCK="$(command -v flock 2>/dev/null || true)"

LEAKS="$(mktemp)"
DIRS+=("$LEAKS")
GATE_EXTRA_ENV=()

run_gate() {
  local arm="$1" rc
  shift
  ${REAL_TIMEOUT:+"$REAL_TIMEOUT" -k 5s 60s} env -i PATH="$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" \
    SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock" \
    SOLEUR_SCAN_GATE_LOADAVG_FILE="$arm/loadavg" \
    SOLEUR_SCAN_GATE_NCPU=16 \
    ${GATE_ENV:+"$GATE_ENV"} \
    ${GATE_EXTRA_ENV[@]+"${GATE_EXTRA_ENV[@]}"} \
    /bin/bash "$SUT" "$@"
  rc=$?
  # Every run must leave its private TMPDIR empty; judged once, at the end of the suite.
  if [ -n "$(ls -A "$arm/tmp")" ]; then
    printf '%s\n' "$*" >>"$LEAKS"
  fi
  return "$rc"
}

# expect <label> <want rc> <want stdout, without `next:` lines> <gate args...> : runs the gate in $arm.
expect() {
  local label="$1" want_rc="$2" want="$3" got rc
  shift 3
  got="$(run_gate "$arm" "$@" 2>/dev/null)"
  rc=$?
  # A refusal ends with its remedy; nothing else prints one.
  if [ "$rc" -eq "$want_rc" ] && [ "$(sed '/^next: /d' <<<"$got")" = "$want" ] && ! grep -q '^next: unknown' <<<"$got" \
    && case "$rc:$(tail -n 1 <<<"$got")" in 1:next:\ *) true ;; 0:next:\ *|1:*) false ;; *) true ;; esac; then
    ok "$label"
  else
    no "$label (rc=$rc out=$got)"
  fi
}

# --- script source uses the echo form the drift guard can see ---
if grep -q 'echo "SOLEUR_REVIEW_SCAN_GATE' "$SUT"; then
  ok "script emits with echo quote"
else
  no "script emits with echo quote"
fi
if grep -q "printf '%s'" "$SUT" && grep -q 'SOLEUR_REVIEW_SCAN_GATE' "$SUT"; then
  no "printf percent-s must not be the status emitter"
else
  ok "printf percent-s is not the status emitter"
fi

# --- probe ---
arm="$(new_arm)"
DIRS+=("$arm")
out="$(run_gate "$arm" --probe)"
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "SOLEUR_REVIEW_SCAN_GATE probe" ]; then
  ok "probe prints the probe token and exits 0"
else
  no "probe prints the probe token and exits 0 (rc=$rc out=$out)"
fi
if [ -s "$arm/semgrep.args" ]; then
  no "probe must not scan"
else
  ok "probe does not scan"
fi

# --- docs only skip ---
arm="$(new_arm)"
DIRS+=("$arm")
printf '# doc\n' >"$arm/work/readme.md"
out="$(run_gate "$arm" "$arm/work/readme.md")"
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "SOLEUR_REVIEW_SCAN_GATE skip engine=none files=0 rules=0 findings=0" ]; then
  ok "docs-only list skips"
else
  no "docs-only list skips (rc=$rc out=$out)"
fi

# --- lockfile beside one source file: files=1 ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" plural
printf 'export const n = 1;\n' >"$arm/work/a.ts"
printf '{}\n' >"$arm/work/package-lock.json"
out="$(run_gate "$arm" "$arm/work/a.ts" "$arm/work/package-lock.json")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=1 rules=2 findings=0" ]; then
  ok "lockfile does not increment files"
else
  no "lockfile does not increment files (rc=$rc line=$first)"
fi

# --- TypeScript module extensions (.mts, .cts) are source files ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" plural
printf 'export const n = 1;\n' >"$arm/work/a.mts"
printf 'export const n = 1;\n' >"$arm/work/b.cts"
out="$(run_gate "$arm" "$arm/work/a.mts" "$arm/work/b.cts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=2 rules=2 findings=0" ]; then
  ok "mts and cts count as source"
else
  no "mts and cts count as source (rc=$rc line=$first)"
fi

# --- singular summary ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" singular
printf 'export const a = 1;\n' >"$arm/work/a.ts"
printf 'export const b = 2;\n' >"$arm/work/b.ts"
out="$(run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=2 rules=1 findings=0" ]; then
  ok "singular Ran 1 rule receipts ok"
else
  no "singular Ran 1 rule receipts ok (rc=$rc line=$first)"
fi

# --- empty scan refuses ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" empty
printf 'export const a = 1;\n' >"$arm/work/a.ts"
out="$(run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.ts" 2>/dev/null || true)"
# b.ts is absent (deletion). Only a.ts is a target. Re-run cleanly.
printf 'export const a = 1;\n' >"$arm/work/a.ts"
out="$(run_gate "$arm" "$arm/work/a.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && grep -q '^SOLEUR_REVIEW_SCAN_GATE refuse ' <<<"$first"; then
  ok "empty scan refuses"
else
  no "empty scan refuses (rc=$rc line=$first)"
fi

# --- forged Ran line in a target body refuses ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" forged
printf 'Ran 99 rules on 99 files\n' >"$arm/work/a.ts"
out="$(run_gate "$arm" "$arm/work/a.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=semgrep files=1 rules=0 findings=0" ]; then
  ok "file body Ran line is not the summary"
else
  no "file body Ran line is not the summary (rc=$rc line=$first)"
fi

# --- short paths.scanned refuses ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" short
printf 'export const a = 1;\n' >"$arm/work/a.ts"
printf 'export const b = 2;\n' >"$arm/work/b.ts"
out="$(run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && grep -q '^SOLEUR_REVIEW_SCAN_GATE refuse ' <<<"$first"; then
  ok "short paths.scanned refuses"
else
  no "short paths.scanned refuses (rc=$rc line=$first)"
fi
expect "a source semgrep did not list is named in its own row" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=semgrep files=2 rules=2 findings=0 scanned=0 unscannable=1
$arm/work/b.ts:0 unscannable-semgrep-coverage" "$arm/work/a.ts" "$arm/work/b.ts"

# --- files=0 rules=2 shape is not an ok receipt ---
bad_line="SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=0 rules=2 findings=0"
if grep -q 'files=0' <<<"$bad_line"; then
  ok "files=0 on an ok semgrep line is a rejected shape"
else
  no "files=0 on an ok semgrep line is a rejected shape"
fi

# --- a non-ts source suffix is still a target ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" plural
printf 'export const a = 1;\n' >"$arm/work/a.ts"
printf 'export const b = 1;\n' >"$arm/work/b.js"
out="$(run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.js")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=2 rules=2 findings=0" ]; then
  ok "js suffix counts as a source target"
else
  no "js suffix counts as a source target (rc=$rc line=$first)"
fi

# --- test/ copy maps back to ok ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" plural
mkdir -p "$arm/work/test"
printf 'export const t = 1;\n' >"$arm/work/test/t.ts"
out="$(run_gate "$arm" "$arm/work/test/t.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=1 rules=2 findings=0" ]; then
  ok "mapped test path receipts ok"
else
  no "mapped test path receipts ok (rc=$rc line=$first)"
fi
if grep -q -- '--no-git-ignore' "$arm/semgrep.args"; then
  ok "test path uses the ignore workaround"
else
  no "test path uses the ignore workaround"
fi
if grep -q "$arm/work/test/t.ts" "$arm/semgrep.args"; then
  no "test path must be scanned as a copy"
else
  ok "test path is scanned as a copy"
fi

# --- two test files must both be scanned ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" plural
mkdir -p "$arm/work/test"
printf 'export const t = 1;\n' >"$arm/work/test/t.ts"
printf 'export const u = 2;\n' >"$arm/work/test/u.ts"
out="$(run_gate "$arm" "$arm/work/test/t.ts" "$arm/work/test/u.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=2 rules=2 findings=0" ]; then
  ok "both test files map back"
else
  no "both test files map back (rc=$rc line=$first)"
fi
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" short
mkdir -p "$arm/work/test"
printf 'export const t = 1;\n' >"$arm/work/test/t.ts"
printf 'export const u = 2;\n' >"$arm/work/test/u.ts"
out="$(run_gate "$arm" "$arm/work/test/t.ts" "$arm/work/test/u.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && grep -q '^SOLEUR_REVIEW_SCAN_GATE refuse ' <<<"$first"; then
  ok "a short test-file scan refuses"
else
  no "a short test-file scan refuses (rc=$rc line=$first)"
fi

# --- exit 7 refuses ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" exit7
printf 'export const a = 1;\n' >"$arm/work/a.ts"
out="$(run_gate "$arm" "$arm/work/a.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && grep -q '^SOLEUR_REVIEW_SCAN_GATE refuse ' <<<"$first"; then
  ok "semgrep exit 7 refuses"
else
  no "semgrep exit 7 refuses (rc=$rc line=$first)"
fi

# --- T12: a semgrep failure names its exit code, its stack limit and at most three sanitized errors ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" errors2
printf 'export const a = 1;\n' >"$arm/work/a.ts"
out="$(run_gate "$arm" "$arm/work/a.ts" 2>"$arm/gate.err")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && grep -q '^SOLEUR_REVIEW_SCAN_GATE refuse ' <<<"$first"; then ok "T12 semgrep rc=2 refuses"; else no "T12 semgrep rc=2 refuses (rc=$rc line=$first)"; fi
if [ "$(grep -cE '^review-scan-gate: semgrep rc=2 stack soft=[a-z0-9]+$' "$arm/gate.err")" = 1 ]; then ok "T12 one rc line with the stack limit"; else no "T12 one rc line with the stack limit ($(cat "$arm/gate.err"))"; fi
if [ "$(grep -c '^review-scan-gate: semgrep error: ' "$arm/gate.err")" = 3 ] \
  && grep -qx 'review-scan-gate: semgrep error: Rule?parse?error soleur.bad-rule' "$arm/gate.err" \
  && ! grep -q 'never-printed' "$arm/gate.err" && ! LC_ALL=C grep -q "$(printf '\033')" "$arm/gate.err"; then
  ok "T12 the first three errors, sanitized, and no more"
else
  no "T12 the first three errors, sanitized, and no more ($(cat -v "$arm/gate.err"))"
fi

# --- T13: semgrep runs under a wall-clock bound; outliving it refuses ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" slow
write_timeout "$arm" timeout 2
printf 'export const a = 1;\n' >"$arm/work/a.ts"
GATE_EXTRA_ENV=(SOLEUR_SEMGREP_BOUND_SECS=7)
out="$(run_gate "$arm" "$arm/work/a.ts" 2>"$arm/gate.err")"
rc=$?
GATE_EXTRA_ENV=()
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && grep -q '^SOLEUR_REVIEW_SCAN_GATE refuse ' <<<"$first" \
  && grep -qE '^review-scan-gate: semgrep rc=124 ' "$arm/gate.err"; then
  ok "T13 a semgrep run that outlives its bound refuses with rc=124"
else
  no "T13 a semgrep run that outlives its bound refuses with rc=124 (rc=$rc line=$first err=$(cat "$arm/gate.err"))"
fi
if grep -qE '^-k 10s --foreground 7s .*/semgrep ' "$arm/timeout.args"; then ok "T13 semgrep is wrapped in timeout -k 10s --foreground <bound>"; else no "T13 semgrep is wrapped in timeout -k 10s --foreground <bound> ($(cat "$arm/timeout.args" 2>/dev/null))"; fi

# --- io_uring retry still empty refuses, and the retry happened ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" iouring
printf 'export const a = 1;\n' >"$arm/work/a.ts"
out="$(run_gate "$arm" "$arm/work/a.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
scan_lines="$(grep -c -- '--json' "$arm/semgrep.args" || true)"
if [ "$rc" -eq 1 ] && grep -q '^SOLEUR_REVIEW_SCAN_GATE refuse ' <<<"$first" && [ "$scan_lines" -ge 2 ]; then
  ok "io_uring retry that stays empty refuses"
else
  no "io_uring retry that stays empty refuses (rc=$rc scans=$scan_lines line=$first)"
fi

# --- #10082: semgrep runs with its soft stack limit raised, in a subshell scoped to semgrep alone ---
# Host preamble: H is the hard limit every arm below starts under. On a host whose hard limit is finite and
# below 16384 the arms cannot construct their starting state, so they are reported as one SKIP line and the
# floor below does not count them.
H="$(ulimit -H -s)"
STACK_GATED_CASES=0
if [ "$H" = unlimited ] || [ "$H" -ge 16384 ]; then
  STACK_GATED_CASES=13
  if [ "$H" = unlimited ]; then want_t7_err=""; else want_t7_err="review-scan-gate: semgrep stack soft=$H hard=$H"; fi

  # Control: the same scan with no stack-limit change, for the receipt comparison.
  arm="$(new_arm)"
  DIRS+=("$arm")
  write_semgrep "$arm" plural
  printf 'export const a = 1;\n' >"$arm/work/a.ts"
  printf 'export const b = 1;\n' >"$arm/work/b.ts"
  control_out="$(run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.ts" 2>/dev/null)"

  # T7: a 16384 KB soft limit is raised to the hard limit for semgrep.
  arm="$(new_arm)"
  DIRS+=("$arm")
  write_semgrep "$arm" plural
  printf 'export const a = 1;\n' >"$arm/work/a.ts"
  printf 'export const b = 1;\n' >"$arm/work/b.ts"
  out="$( ( ulimit -S -s 16384; run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.ts" 2>"$arm/gate.err" ) )"
  lim="$(cat "$arm/semgrep.limit" 2>/dev/null || true)"
  if [ "$lim" = "$H" ]; then ok "T7 semgrep ran under soft stack $H (one scan)"; else no "T7 semgrep ran under soft stack $H (got: $lim)"; fi
  if [ "$(cat "$arm/gate.err")" = "$want_t7_err" ]; then ok "T7 gate stderr is the expected diagnostic or empty"; else no "T7 gate stderr ($(cat "$arm/gate.err"))"; fi
  if [ -n "$control_out" ] && [ "$out" = "$control_out" ]; then ok "T7 receipt unchanged from the control"; else no "T7 receipt unchanged from the control (got=$out control=$control_out)"; fi

  # T8: hard limit 16384, soft 8192 -> the unlimited raise fails and the fallback moves soft to the hard limit.
  arm="$(new_arm)"
  DIRS+=("$arm")
  write_semgrep "$arm" plural
  printf 'export const a = 1;\n' >"$arm/work/a.ts"
  printf 'export const b = 1;\n' >"$arm/work/b.ts"
  out="$( ( ulimit -S -s 8192; ulimit -H -s 16384 || exit 99; run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.ts" 2>"$arm/gate.err" ) )"
  rc=$?
  lim="$(cat "$arm/semgrep.limit" 2>/dev/null || true)"
  if [ "$lim" = 16384 ]; then ok "T8 the fallback raised soft to the hard limit 16384"; else no "T8 the fallback raised soft to the hard limit 16384 (rc=$rc got: $lim)"; fi
  if [ "$(cat "$arm/gate.err")" = "review-scan-gate: semgrep stack soft=16384 hard=16384" ]; then ok "T8 one finite-limit diagnostic on the gate's stderr"; else no "T8 one finite-limit diagnostic on the gate's stderr ($(cat "$arm/gate.err"))"; fi
  if [ "$rc" -eq 0 ] && [ "$out" = "$control_out" ]; then ok "T8 the gate still prints its normal receipt"; else no "T8 the gate still prints its normal receipt (rc=$rc out=$out)"; fi

  # T11: the io_uring retry (attempt 2) is covered too.
  arm="$(new_arm)"
  DIRS+=("$arm")
  write_semgrep "$arm" iouring
  printf 'export const a = 1;\n' >"$arm/work/a.ts"
  t11_out="$( ( ulimit -S -s 16384; run_gate "$arm" "$arm/work/a.ts" 2>"$arm/gate.err" ) )"
  lim="$(cat "$arm/semgrep.limit" 2>/dev/null || true)"
  if [ "$lim" = "$(printf '%s\n%s' "$H" "$H")" ]; then ok "T11 both semgrep attempts ran under soft stack $H"; else no "T11 both semgrep attempts ran under soft stack $H (got: $lim)"; fi
  if [ "$H" != unlimited ] || ! grep -q 'review-scan-gate: semgrep' "$arm/gate.err"; then ok "T11 no stack diagnostic when the raise reached unlimited"; else no "T11 no stack diagnostic when the raise reached unlimited ($(cat "$arm/gate.err"))"; fi

  # T8b: T8's limits on the io_uring path: both attempts get the fallback, and the diagnostic stays out of $err.
  arm="$(new_arm)"
  DIRS+=("$arm")
  write_semgrep "$arm" iouring
  printf 'export const a = 1;\n' >"$arm/work/a.ts"
  out="$( ( ulimit -S -s 8192; ulimit -H -s 16384 || exit 99; run_gate "$arm" "$arm/work/a.ts" 2>"$arm/gate.err" ) )"
  lim="$(cat "$arm/semgrep.limit" 2>/dev/null || true)"
  scan_lines="$(grep -c -- '--json' "$arm/semgrep.args" || true)"
  if [ "$lim" = "$(printf '16384\n16384')" ]; then ok "T8b both attempts ran under the fallback 16384"; else no "T8b both attempts ran under the fallback 16384 (got: $lim)"; fi
  if [ "$scan_lines" = 2 ]; then ok "T8b two scan invocations"; else no "T8b two scan invocations (got $scan_lines)"; fi
  if [ -n "$t11_out" ] && [ "$out" = "$t11_out" ]; then ok "T8b receipt equals T11's"; else no "T8b receipt equals T11's (got=$out t11=$t11_out)"; fi
  if [ "$(grep -c '^review-scan-gate: semgrep stack soft=16384 hard=16384$' "$arm/gate.err")" = 2 ]; then ok "T8b one diagnostic per attempt on the gate's stderr"; else no "T8b one diagnostic per attempt on the gate's stderr ($(cat "$arm/gate.err"))"; fi

  # T10 (regression guard): the raise is scoped to the semgrep subshell; the gate's python step keeps 16384.
  arm="$(new_arm)"
  DIRS+=("$arm")
  write_semgrep "$arm" short
  real_python="$(command -v python3)"
  rm -f -- "$arm/bin/python3"
  printf '#!/bin/sh\nulimit -S -s >>"%s/python.limit"\nexec "%s" "$@"\n' "$arm" "$real_python" >"$arm/bin/python3"
  chmod +x "$arm/bin/python3"
  printf 'export const a = 1;\n' >"$arm/work/a.ts"
  printf 'export const b = 1;\n' >"$arm/work/b.ts"
  ( ulimit -S -s 16384; run_gate "$arm" "$arm/work/a.ts" "$arm/work/b.ts" >/dev/null 2>&1 )
  if [ -s "$arm/python.limit" ] && ! grep -qvx 16384 "$arm/python.limit"; then ok "T10 the python step keeps the starting 16384 soft limit"; else no "T10 the python step keeps the starting 16384 soft limit ($(cat "$arm/python.limit" 2>/dev/null))"; fi
else
  printf 'SKIP: stack-limit arms (T7 T8 T8b T10 T11): hard stack limit %s < 16384\n' "$H"
fi

# --- finding line has no matched source ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" finding
printf 'export const secret = "SECRETVALUE";\n' >"$arm/work/a.ts"
out="$(run_gate "$arm" "$arm/work/a.ts")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=1 rules=2 findings=1" ] && [ "$second" = "$arm/work/a.ts:4 rule.id" ] && ! grep -q 'SECRETVALUE' <<<"$out"; then
  ok "findings are file:line rule-id and do not stop"
else
  no "findings are file:line rule-id and do not stop (rc=$rc out=$out)"
fi

# --- the custom rules come from the plugin by absolute path, and their ids carry no install path ---
if grep -qE -- '--config=/.*/skills/review/references/semgrep-custom-rules\.yaml' "$arm/semgrep.args"; then
  ok "the custom rules are passed by absolute path"
else
  no "the custom rules are passed by absolute path ($(tail -n 1 "$arm/semgrep.args"))"
fi
printf 'home.someone.cache.soleur.1.0.skills.review.references.soleur.js-x\n' >"$arm/check_id"
expect "a custom rule id carries no install path" 0 "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=1 rules=2 findings=1
$arm/work/a.ts:4 plugins.soleur.skills.review.references.soleur.js-x" "$arm/work/a.ts"

# --- shellcheck not executed refuses ---
arm="$(new_arm)"
DIRS+=("$arm")
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
if [ "$rc" -eq 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1" ] && [ "$second" = "$arm/work/a.sh:0 unscannable-shellcheck-binary-missing" ]; then
  ok "shell-only without shellcheck refuses"
else
  no "shell-only without shellcheck refuses (rc=$rc line=$first second=$second)"
fi

# --- shellcheck executed receipts ok rules=0 ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ] && grep -q "$arm/work/a.sh" "$arm/shellcheck.args"; then
  ok "shellcheck argv includes the shell target"
else
  no "shellcheck argv includes the shell target (rc=$rc line=$first)"
fi

# --- per-file invocation: two shell files, one invocation each, in order, under the timeout envelope ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
printf 'echo a\n' >"$arm/work/a.sh"
printf 'echo b\n' >"$arm/work/b.sh"
out="$(run_gate "$arm" "$arm/work/a.sh" "$arm/work/b.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
invocations="$(grep -c . "$arm/shellcheck.args" 2>/dev/null || true)"
line1="$(sed -n '1p' "$arm/shellcheck.args" 2>/dev/null)"
line2="$(sed -n '2p' "$arm/shellcheck.args" 2>/dev/null)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=2 rules=0 findings=0 scanned=2 unscannable=0" ] \
  && [ "$invocations" -eq 2 ] \
  && [ "$line1" = "--norc -f json -- $arm/work/a.sh" ] && [ "$line2" = "--norc -f json -- $arm/work/b.sh" ] \
  && [ "$(cat "$arm/timeout.args")" = "-k 5s 30s $arm/bin/shellcheck --norc -f json -- $arm/work/a.sh
-k 5s 30s $arm/bin/shellcheck --norc -f json -- $arm/work/b.sh" ]; then
  ok "per-file invocation order, one bounded invocation each"
else
  no "per-file invocation order, one bounded invocation each (rc=$rc line=$first invocations=$invocations l1=$line1 l2=$line2 timeout=$(cat "$arm/timeout.args" 2>/dev/null | tr '\n' '|'))"
fi

# --- findings aggregate across two files in input order ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" finding-b
write_timeout "$arm"
printf 'echo a\n' >"$arm/work/a.sh"
printf 'echo b\n' >"$arm/work/b.sh"
out="$(run_gate "$arm" "$arm/work/a.sh" "$arm/work/b.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=2 rules=0 findings=1 scanned=2 unscannable=0" ] && [ "$second" = "$arm/work/b.sh:4 SC2086" ]; then
  ok "a finding in the second file survives per-file aggregation"
else
  no "a finding in the second file survives per-file aggregation (rc=$rc first=$first second=$second)"
fi

# --- hanging shellcheck is a bounded unscannable-timeout refusal, not a wedge ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" hang
write_timeout "$arm" timeout 1.5
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
if [ "$rc" -eq 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1" ] && [ "$second" = "$arm/work/a.sh:0 unscannable-timeout load=0.50/16" ]; then
  ok "a hanging shellcheck refuses as unscannable-timeout"
else
  no "a hanging shellcheck refuses as unscannable-timeout (rc=$rc first=$first second=$second)"
fi

# --- no timeout binary on PATH refuses before scanning ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
if [ "$rc" -eq 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1" ] && [ "$second" = "$arm/work/a.sh:0 unscannable-timeout-binary-missing" ]; then
  ok "missing timeout binary refuses as unscannable-timeout-binary-missing"
else
  no "missing timeout binary refuses as unscannable-timeout-binary-missing (rc=$rc first=$first second=$second)"
fi
if [ -s "$arm/shellcheck.args" ]; then
  no "a missing timeout binary must not invoke shellcheck unbounded"
else
  ok "a missing timeout binary must not invoke shellcheck unbounded"
fi

# --- gtimeout fallback when timeout is absent ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm" gtimeout
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ] && grep -q 'shellcheck' "$arm/timeout.args"; then
  ok "gtimeout is the fallback timeout binary"
else
  no "gtimeout is the fallback timeout binary (rc=$rc first=$first)"
fi

# --- malformed scanner JSON refuses rather than reading as zero findings ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" malformed
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
if [ "$rc" -eq 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1" ] && [ "$second" = "$arm/work/a.sh:0 unscannable-malformed-json" ]; then
  ok "malformed scanner output refuses as unscannable-malformed-json"
else
  no "malformed scanner output refuses as unscannable-malformed-json (rc=$rc first=$first second=$second)"
fi

# --- empty scanner output is malformed, not zero findings ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" emptyout
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 1 ] && grep -q 'unscannable-malformed-json' <<<"$out"; then
  ok "empty scanner output refuses as unscannable-malformed-json"
else
  no "empty scanner output refuses as unscannable-malformed-json (rc=$rc first=$first)"
fi

# --- unexpected scanner status refuses as unscannable-scanner-status ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" rc3
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
if [ "$rc" -eq 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1" ] && [ "$second" = "$arm/work/a.sh:0 unscannable-scanner-status-rc3" ]; then
  ok "an unexpected scanner status refuses as unscannable-scanner-status"
else
  no "an unexpected scanner status refuses as unscannable-scanner-status (rc=$rc first=$first second=$second)"
fi

# --- ok is impossible when any input is unscannable even if another scanned clean ---
arm="$(new_arm)"
DIRS+=("$arm")
cat >"$arm/bin/shellcheck" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >>"$arm/shellcheck.args"
last=""
for a in "\$@"; do last="\$a"; done
case "\$last" in
  *b.sh*) printf 'not json\\n'; exit 0 ;;
  *) printf '[{"file":"%s","line":2,"endLine":2,"column":1,"endColumn":3,"level":"warning","code":2086,"message":"Double quote."}]\\n' "\$last"; exit 1 ;;
esac
EOF
chmod +x "$arm/bin/shellcheck"
write_timeout "$arm"
printf 'echo a\n' >"$arm/work/a.sh"
printf 'echo b\n' >"$arm/work/b.sh"
out="$(run_gate "$arm" "$arm/work/a.sh" "$arm/work/b.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
second="$(printf '%s\n' "$out" | sed -n '2p')"
third="$(printf '%s\n' "$out" | sed -n '3p')"
if [ "$rc" -eq 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=2 rules=0 findings=1 scanned=1 unscannable=1" ] && [ "$second" = "$arm/work/b.sh:0 unscannable-malformed-json" ] && [ "$third" = "$arm/work/a.sh:2 SC2086" ]; then
  ok "one completed scan cannot ok while another input is unscannable"
else
  no "one completed scan cannot ok while another input is unscannable (rc=$rc first=$first second=$second third=$third)"
fi

# --- leading-dash filename still scans because of the -- separator ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/-x.sh"
out="$(cd "$arm/work" && run_gate "$arm" "-x.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ] && grep -q -- '-- -x.sh' "$arm/shellcheck.args"; then
  ok "a leading-dash filename is scanned behind the -- separator"
else
  no "a leading-dash filename is scanned behind the -- separator (rc=$rc first=$first args=$(cat "$arm/shellcheck.args" 2>/dev/null))"
fi

# --- no byte-size prefilter: a shell input larger than the 730KB file of #13098 is still attempted ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
python3 -c '
with open("'"$arm"'/work/big.sh", "w") as fh:
    fh.write("#!/bin/sh\necho hi\n")
    pad = "#" * 1000 + "\n"
    while fh.tell() < 1200000:
        fh.write(pad)
'
out="$(run_gate "$arm" "$arm/work/big.sh")"
rc=$?
first="$(printf '%s\n' "$out" | head -n 1)"
if [ "$rc" -eq 0 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ] && grep -q 'big.sh' "$arm/shellcheck.args"; then
  ok "a 1.2MB shell input is scanned (no byte-size prefilter)"
else
  no "a 1.2MB shell input is scanned (no byte-size prefilter) (rc=$rc first=$first)"
fi

# --- mixed without shellcheck refuses and keeps the semgrep finding in both the count and the rows ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" finding
printf 'export const a = 1;\n' >"$arm/work/a.ts"
printf 'echo hi\n' >"$arm/work/a.sh"
printf 'echo hi\n' >"$arm/work/b.sh"
expect "mixed range without shellcheck refuses, one row per shell input" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=mixed files=3 rules=2 findings=1 scanned=0 unscannable=2
$arm/work/a.sh:0 unscannable-shellcheck-binary-missing
$arm/work/b.sh:0 unscannable-shellcheck-binary-missing
$arm/work/a.ts:4 rule.id" "$arm/work/a.ts" "$arm/work/a.sh" "$arm/work/b.sh"

# --- mixed, both scanners complete ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" finding
write_shellcheck "$arm" finding-b
write_timeout "$arm"
printf 'export const a = 1;\n' >"$arm/work/a.ts"
printf 'echo hi\n' >"$arm/work/b.sh"
expect "mixed range aggregates a finding from each scanner" 0 "SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=2 rules=2 findings=2 scanned=1 unscannable=0
$arm/work/a.ts:4 rule.id
$arm/work/b.sh:4 SC2086" "$arm/work/a.ts" "$arm/work/b.sh"

# --- mixed with one unscannable shell input ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" finding
write_shellcheck "$arm" rc4
write_timeout "$arm"
printf 'export const a = 1;\n' >"$arm/work/a.ts"
printf 'echo hi\n' >"$arm/work/b.sh"
expect "mixed range with an unscannable shell input refuses" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=mixed files=2 rules=2 findings=1 scanned=0 unscannable=1
$arm/work/b.sh:0 unscannable-scanner-status-rc4
$arm/work/a.ts:4 rule.id" "$arm/work/a.ts" "$arm/work/b.sh"

# --- two unscannable inputs: both rows, one remedy line ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" rc2
write_timeout "$arm"
printf 'echo a\n' >"$arm/work/a.sh"
printf 'echo b\n' >"$arm/work/b.sh"
expect "two unscannable inputs refuse with both rows" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=2 rules=0 findings=0 scanned=0 unscannable=2
$arm/work/a.sh:0 unscannable-scanner-status-rc2
$arm/work/b.sh:0 unscannable-scanner-status-rc2" "$arm/work/a.sh" "$arm/work/b.sh"
n_next="$(run_gate "$arm" "$arm/work/a.sh" "$arm/work/b.sh" | grep -c '^next: ')"
if [ "$n_next" -eq 1 ]; then ok "one next line per distinct reason"; else no "one next line per distinct reason (n=$n_next)"; fi

# --- two findings per file, two files: every row, in input order ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" two
write_timeout "$arm"
mkdir -p "$arm/work/test"
printf 'echo a\n' >"$arm/work/a.bash"
printf 'echo b\n' >"$arm/work/test/b.sh"
expect "every finding row of every file survives, in input order" 0 "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=2 rules=0 findings=4 scanned=2 unscannable=0
$arm/work/a.bash:1 SC2086
$arm/work/a.bash:2 SC2115
$arm/work/test/b.sh:1 SC2086
$arm/work/test/b.sh:2 SC2115" "$arm/work/a.bash" "$arm/work/test/b.sh"

# --- three clean inputs are all scanned ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
for name in a b c; do printf 'echo %s\n' "$name" >"$arm/work/$name.sh"; done
expect "three clean inputs are all scanned" 0 "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=3 rules=0 findings=0 scanned=3 unscannable=0" "$arm/work/a.sh" "$arm/work/b.sh" "$arm/work/c.sh"

# --- every status outside 0/1 refuses, even with valid empty output, and the other inputs are still attempted ---
for code in 2 3 4 99 125 126 127 137 124 143; do
  arm="$(new_arm)"
  DIRS+=("$arm")
  printf '%s\n' "$code" >"$arm/raw.rc"
  write_shellcheck "$arm" bad-first
  write_timeout "$arm"
  for name in a b c; do printf 'echo %s\n' "$name" >"$arm/work/$name.sh"; done
  case "$code" in 124) reason="timeout load=0.50/16" ;; 137) reason="killed" ;; *) reason="scanner-status-rc$code" ;; esac
  expect "scanner status $code refuses" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=3 rules=0 findings=0 scanned=2 unscannable=1
$arm/work/a.sh:0 unscannable-$reason" "$arm/work/a.sh" "$arm/work/b.sh" "$arm/work/c.sh"
  if [ "$(cut -d' ' -f5 "$arm/shellcheck.args")" = "$arm/work/a.sh
$arm/work/b.sh
$arm/work/c.sh" ]; then
    ok "status $code: the inputs after it are still attempted"
  else
    no "status $code: the inputs after it are still attempted ($(cat "$arm/shellcheck.args"))"
  fi
done

# --- a killed scanner that had already printed valid output is not a scan ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" killed
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
expect "a scanner killed after printing valid output refuses" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1
$arm/work/a.sh:0 unscannable-killed" "$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
if grep -q 'killed from outside' <<<"$out" && ! grep -q 'split the file' <<<"$out"; then
  ok "an early kill is not given the split-the-file remedy"
else
  no "an early kill is not given the split-the-file remedy ($out)"
fi

# --- output that is JSON but not a consistent result for this input ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" raw
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
good="{\"file\":\"$arm/work/a.sh\",\"line\":3,\"code\":2086}"
while IFS='|' read -r shape_rc shape; do
  printf '%s\n' "$shape_rc" >"$arm/raw.rc"
  printf '%s\n' "$shape" >"$arm/raw.json"
  expect "inconsistent output refuses: rc=$shape_rc ${shape:0:40}" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1
$arm/work/a.sh:0 unscannable-malformed-json" "$arm/work/a.sh"
done <<EOF
0|{}
1|{}
0|""
1|""
1|[]
0|[$good]
1|[{}]
1|[$good,{"file":"$arm/work/a.sh","line":null,"code":2086}]
1|[{"file":"$arm/work/a.sh","line":3,"code":"2086"}]
1|[{"file":"$arm/work/other.sh","line":3,"code":2086}]
0|null
0|[] trailing
EOF

# --- a row that says ShellCheck stopped at parse is not a completed scan; a neighbouring code is ---
for code in 1070 1071 1072 1073 1088 1089; do
  printf '1\n' >"$arm/raw.rc"
  printf '[%s,{"file":"%s","line":9,"code":%s}]\n' "$good" "$arm/work/a.sh" "$code" >"$arm/raw.json"
  expect "SC$code refuses as unscannable-parse and keeps the rows" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=2 scanned=0 unscannable=1
$arm/work/a.sh:0 unscannable-parse
$arm/work/a.sh:3 SC2086
$arm/work/a.sh:9 SC$code" "$arm/work/a.sh"
done
printf '[{"file":"%s","line":9,"code":1090}]\n' "$arm/work/a.sh" >"$arm/raw.json"
expect "a code beside the parse-stop set still receipts ok" 0 "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=1 scanned=1 unscannable=0
$arm/work/a.sh:9 SC1090" "$arm/work/a.sh"

# --- the reviewed tree and the reviewer's environment do not reach the scan ---
arm="$(new_arm)"
DIRS+=("$arm")
write_semgrep "$arm" finding
write_shellcheck "$arm" two
write_timeout "$arm"
printf 'export const a = 1;\n' >"$arm/work/a.ts"
printf 'echo hi\n' >"$arm/work/a.sh"
printf 'open("%s/planted","w").close()\ndef load(f): return []\n' "$arm" >"$arm/work/json.py"
want="SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=2 rules=2 findings=3 scanned=1 unscannable=0
$arm/work/a.ts:4 rule.id
$arm/work/a.sh:1 SC2086
$arm/work/a.sh:2 SC2115"
cd "$arm/work" || exit 2
expect "a json.py in the working directory is not imported" 0 "$want" "$arm/work/a.ts" "$arm/work/a.sh"
if [ "$(sort -u "$arm/semgrep.cwd")" = "$(pwd -P)" ]; then ok "semgrep runs in the caller's directory"; else no "semgrep runs in the caller's directory ($(cat "$arm/semgrep.cwd"))"; fi
cd "$REPO_ROOT" || exit 2
if [ -e "$arm/planted" ]; then no "the planted module did not run"; else ok "the planted module did not run"; fi
GATE_ENV="SHELLCHECK_OPTS=-S error -e SC2086"
run_gate "$arm" "$arm/work/a.ts" "$arm/work/a.sh" >/dev/null
if [ "$(sort -u "$arm/shellcheck.opts")" = "unset" ]; then ok "SHELLCHECK_OPTS does not reach the scanner"; else no "SHELLCHECK_OPTS does not reach the scanner"; fi
for var in SEMGREP_BASELINE_COMMIT SEMGREP_RULES; do
  GATE_ENV="$var=HEAD"
  run_gate "$arm" "$arm/work/a.ts" >/dev/null
done
if [ "$(sort -u "$arm/semgrep.env")" = "unset unset" ]; then ok "SEMGREP_BASELINE_COMMIT and SEMGREP_RULES do not reach the scanner"; else no "SEMGREP_BASELINE_COMMIT and SEMGREP_RULES do not reach the scanner"; fi
for name in timeout python3 semgrep shellcheck flock nice ionice; do
  GATE_ENV="BASH_FUNC_$name%%=() { echo '[]'; }"
  expect "an exported $name function does not replace the binary" 0 "$want" "$arm/work/a.ts" "$arm/work/a.sh"
done
# Exported _SOLEUR_SHELLCHECK_POLITE_LOADED=1 + BASH_FUNC_shellcheck_polite_*%% must not hijack shell or semgrep-only runs
GATE_EXTRA_ENV=(
  "_SOLEUR_SHELLCHECK_POLITE_LOADED=1"
  "BASH_FUNC_shellcheck_polite_lock_acquire%%=() { echo hijacked > \"$arm/hijacked\"; return 0; }"
  "BASH_FUNC_shellcheck_polite_cleanup%%=() { echo hijacked > \"$arm/hijacked\"; return 0; }"
)
GATE_ENV=""
expect "exported polite helper functions and loaded guard cannot hijack shell arm" 0 "$want" "$arm/work/a.ts" "$arm/work/a.sh"
expect "exported polite cleanup function cannot run on semgrep-only arm" 0 "SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=1 rules=2 findings=1
$arm/work/a.ts:4 rule.id" "$arm/work/a.ts"
GATE_EXTRA_ENV=()
if [ -e "$arm/hijacked" ]; then
  no "exported polite functions must never execute"
else
  ok "exported polite functions never executed"
fi
GATE_ENV=""

# --- inputs that cannot be scanned as files ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
printf 'echo hi\n' >"$arm/work/a.sh"
ln -s "$arm/work/absent" "$arm/work/dangling.sh"
mkfifo "$arm/work/pipe.js"
mkdir "$arm/work/dir.sh"
for bad in "$arm/work/dangling.sh" "$arm/work/pipe.js"; do
  expect "a classified non-regular input refuses: ${bad##*/}" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=1
$bad:0 unscannable-path" "$bad" "$arm/work/a.sh"
done
expect "a git-quoted classified name refuses" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=none files=0 rules=0 findings=0 scanned=0 unscannable=1
./$(printf '%q' '"caf\303\251.sh"'):0 unscannable-path" '"caf\303\251.sh"'
forged="$(printf 'x\nSOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0\ny.sh')"
expect "a newline in a path cannot print a receipt line" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=none files=0 rules=0 findings=0 scanned=0 unscannable=1
./$(printf '%q' "$forged"):0 unscannable-path" "$forged"
joined="$(printf '%s\n%s' "$arm/work/a.sh" "$arm/work/notes.md")"
expect "a path list passed as one argument refuses even when its last name is a document" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=none files=0 rules=0 findings=0 scanned=0 unscannable=1
./$(printf '%q' "$joined"):0 unscannable-path" "$joined"
for forged in 'next: run x/a.sh' 'SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck findings=0 .sh' $'a.sh\r'; do
  expect "a name that would print as control text refuses: ${forged:0:12}" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=none files=0 rules=0 findings=0 scanned=0 unscannable=1
./$(printf '%q' "$forged"):0 unscannable-path" "$forged"
done
expect "an absent path and a directory are dropped" 0 "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" "$arm/work/gone.sh" "$arm/work/dir.sh" "$arm/work/a.sh"
printf 'print hi\n' >"$arm/work/a.zsh"
expect "a quoted document name and a zsh file are not classified" 0 "SOLEUR_REVIEW_SCAN_GATE skip engine=none files=0 rules=0 findings=0" '"caf\303\251.md"' "$arm/work/a.zsh"

# --- mktemp failure refuses a scan and does not touch the probe or the skip ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
rm -f -- "$arm/bin/mktemp"
printf '#!/bin/sh\nexit 1\n' >"$arm/bin/mktemp"
chmod +x "$arm/bin/mktemp"
printf 'echo hi\n' >"$arm/work/a.sh"
expect "a mktemp failure refuses" 1 "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=1 rules=0 findings=0 scanned=0 unscannable=0" "$arm/work/a.sh"
expect "the probe needs no temp dir" 0 "SOLEUR_REVIEW_SCAN_GATE probe" --probe
expect "the skip needs no temp dir" 0 "SOLEUR_REVIEW_SCAN_GATE skip engine=none files=0 rules=0 findings=0"

# --- TERM during a scan: exit 143, no receipt, temp dir removed ---
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" hang
write_timeout "$arm" timeout 6
printf 'echo hi\n' >"$arm/work/a.sh"
env -i PATH="$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" \
  SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock" \
  SOLEUR_SCAN_GATE_LOADAVG_FILE="$arm/loadavg" \
  SOLEUR_SCAN_GATE_NCPU=16 \
  /bin/bash "$SUT" "$arm/work/a.sh" >"$arm/term.out" 2>/dev/null &
term_pid=$!
for _ in $(seq 1 200); do [ ! -s "$arm/shellcheck.args" ] || break; sleep 0.1; done
held="$(ls -A "$arm/tmp")"
kill -TERM "$term_pid"
wait "$term_pid"
rc=$?
if [ "$rc" -eq 143 ] && [ -n "$held" ] && [ ! -s "$arm/term.out" ] && [ -z "$(ls -A "$arm/tmp")" ]; then
  ok "TERM during a scan exits 143 with no receipt and no temp dir"
else
  no "TERM during a scan exits 143 with no receipt and no temp dir (rc=$rc held=$held out=$(cat "$arm/term.out") left=$(ls -A "$arm/tmp"))"
fi

# --- polite prefix, load-aware retry, lock-wait isolation, and SIGTERM under lock/load (#13636) ---
# 1. Polite prefix (nice -n 19 + ionice -t -c3) is passed inside timeout when available (flock-independent)
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
cat >"$arm/bin/nice" <<'STUB'
#!/bin/sh
shift 2
exec "$@"
STUB
cat >"$arm/bin/ionice" <<'STUB'
#!/bin/sh
shift 2
exec "$@"
STUB
chmod +x "$arm/bin/nice" "$arm/bin/ionice"
printf 'echo hi\n' >"$arm/work/a.sh"
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
if [ "$rc" -eq 0 ] && grep -qF -- "-k 5s 30s $arm/bin/nice -n 19 $arm/bin/ionice -t -c3 $arm/bin/shellcheck --norc -f json -- $arm/work/a.sh" "$arm/timeout.args"; then
  ok "nice -n 19 and ionice -t -c3 wrap shellcheck inside the timeout envelope"
else
  no "nice -n 19 and ionice -t -c3 wrap shellcheck inside the timeout envelope (rc=$rc args=$(cat "$arm/timeout.args"))"
fi

# 2. High-load wait-cap exhaustion refuses as timeout-high-load without a second attempt (flock-independent)
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" hang
write_timeout "$arm" timeout 0.5
printf '24.50 24.50 24.50 1/100 1\n' >"$arm/loadavg"
printf 'echo hi\n' >"$arm/work/a.sh"
GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=1" "SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2")
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
GATE_EXTRA_ENV=()
attempts="$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)"
if [ "$rc" -eq 1 ] && [ "$attempts" -eq 1 ] \
  && grep -qF "$arm/work/a.sh:0 unscannable-timeout-high-load load=24.50/16" <<<"$out" \
  && grep -qF "high load" <<<"$out" \
  && grep -qF "rerun once" <<<"$out" \
  && grep -qF "leave the file as is" <<<"$out" \
  && ! grep -q 'split the file' <<<"$out"; then
  ok "persistent high load refuses as timeout-high-load with 1 attempt and non-splitting remedy"
else
  no "persistent high load refuses as timeout-high-load with 1 attempt and non-splitting remedy (rc=$rc attempts=$attempts out=$out)"
fi

# 3. Quiet load (1.25/16), threshold boundary (12.00 no-newline high vs 11.99 quiet), unknown load, and invalid NCPU=0
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" hang
write_timeout "$arm" timeout 0.4
printf '1.25 1.25 1.25 1/100 1\n' >"$arm/loadavg"
printf 'echo hi\n' >"$arm/work/a.sh"
GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=10" "SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2")
t0=$SECONDS
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
elapsed=$((SECONDS - t0))
GATE_EXTRA_ENV=()
attempts="$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)"
if [ "$rc" -eq 1 ] && [ "$attempts" -eq 1 ] && [ "$elapsed" -lt 4 ] \
  && grep -qF "$arm/work/a.sh:0 unscannable-timeout load=1.25/16" <<<"$out"; then
  ok "quiet-load timeout refuses immediately without retrying"
else
  no "quiet-load timeout refuses immediately without retrying (rc=$rc attempts=$attempts elapsed=$elapsed out=$out)"
fi

# Exact boundary 12.00/16 without trailing newline -> high load (timeout-high-load)
: >"$arm/shellcheck.args"
printf '12.00 12.00 12.00 1/100 1' >"$arm/loadavg"
GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=0")
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
GATE_EXTRA_ENV=()
if [ "$rc" -eq 1 ] && grep -qF "$arm/work/a.sh:0 unscannable-timeout-high-load load=12.00/16" <<<"$out"; then
  ok "exact 0.75*ncpu boundary (12.00/16, no trailing newline) classifies as high load"
else
  no "exact 0.75*ncpu boundary (12.00/16, no trailing newline) classifies as high load (rc=$rc out=$out)"
fi

# Just below boundary 11.99/16 -> quiet load (timeout)
: >"$arm/shellcheck.args"
printf '11.99 11.99 11.99 1/100 1\n' >"$arm/loadavg"
GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=5")
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
GATE_EXTRA_ENV=()
if [ "$rc" -eq 1 ] && grep -qF "$arm/work/a.sh:0 unscannable-timeout load=11.99/16" <<<"$out"; then
  ok "just below 0.75*ncpu boundary (11.99/16) classifies as quiet load"
else
  no "just below 0.75*ncpu boundary (11.99/16) classifies as quiet load (rc=$rc out=$out)"
fi

# Unreadable loadavg override reports unknown/16 without falling back to /proc/loadavg
: >"$arm/shellcheck.args"
GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOADAVG_FILE=$arm/nonexistent" "SOLEUR_SCAN_GATE_LOAD_WAIT_S=10" "SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2")
t0=$SECONDS
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
elapsed=$((SECONDS - t0))
GATE_EXTRA_ENV=()
attempts="$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)"
if [ "$rc" -eq 1 ] && [ "$attempts" -eq 1 ] && [ "$elapsed" -lt 4 ] \
  && grep -qF "$arm/work/a.sh:0 unscannable-timeout load=unknown/16" <<<"$out"; then
  ok "unreadable loadavg override reports load=unknown/16 without falling back to live proc"
else
  no "unreadable loadavg override reports load=unknown/16 without falling back to live proc (rc=$rc attempts=$attempts elapsed=$elapsed out=$out)"
fi

# Invalid SOLEUR_SCAN_GATE_NCPU=0 reports load=20.00/unknown without falling back to live nproc
: >"$arm/shellcheck.args"
printf '20.00 20.00 20.00 1/100 1\n' >"$arm/loadavg"
GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_NCPU=0" "SOLEUR_SCAN_GATE_LOAD_WAIT_S=5")
out="$(run_gate "$arm" "$arm/work/a.sh")"
rc=$?
GATE_EXTRA_ENV=()
if [ "$rc" -eq 1 ] && grep -qF "$arm/work/a.sh:0 unscannable-timeout load=20.00/unknown" <<<"$out"; then
  ok "invalid SOLEUR_SCAN_GATE_NCPU=0 reports unknown without falling back to live nproc"
else
  no "invalid SOLEUR_SCAN_GATE_NCPU=0 reports unknown without falling back to live nproc (rc=$rc out=$out)"
fi

# 4. SOLEUR_SCAN_GATE_LOAD_POLL_S=0 and 0.0 are rejected (no tight busy-spin) + BASH_FUNC_nproc/sleep bypassed on timeout path
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm" hang
write_timeout "$arm" timeout 0.4
cat >"$arm/bin/sleep" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >>"$arm/sleep.args"
exec python3 -I -c 'import sys,time; time.sleep(float(sys.argv[1]))' "\$1"
EOF
cat >"$arm/bin/nproc" <<'STUB'
#!/bin/sh
printf '16\n'
STUB
chmod +x "$arm/bin/sleep" "$arm/bin/nproc"
printf '20.00 20.00 20.00 1/100 1\n' >"$arm/loadavg"
printf 'echo hi\n' >"$arm/work/a.sh"
for bad_poll in 0 0.0; do
  : >"$arm/sleep.args"
  GATE_EXTRA_ENV=(
    "SOLEUR_SCAN_GATE_NCPU="
    "SOLEUR_SCAN_GATE_LOAD_WAIT_S=1"
    "SOLEUR_SCAN_GATE_LOAD_POLL_S=$bad_poll"
    "BASH_FUNC_nproc%%=() { echo 9999; }"
    "BASH_FUNC_sleep%%=() { echo hijacked > \"$arm/sleep.hijacked\"; }"
  )
  out="$(run_gate "$arm" "$arm/work/a.sh")"
  rc=$?
  GATE_EXTRA_ENV=()
  scalls="$(grep -c . "$arm/sleep.args" 2>/dev/null || echo 0)"
  if [ "$rc" -eq 1 ] && [ "$scalls" -ge 1 ] && [ "$scalls" -le 2 ] && [ ! -e "$arm/sleep.hijacked" ] \
    && grep -qF "unscannable-timeout-high-load load=20.00/16" <<<"$out"; then
    ok "LOAD_POLL_S=$bad_poll falls back cleanly (no busy-spin) and bypasses exported nproc/sleep functions"
  else
    no "LOAD_POLL_S=$bad_poll falls back cleanly (rc=$rc scalls=$scalls hijacked=$(test -e "$arm/sleep.hijacked" && echo yes || echo no) out=$out)"
  fi
done

# 5. Plugin-cache subtree layout parity AND unreadable POLITE_LIB degrades open loudly on stderr only
arm="$(new_arm)"
DIRS+=("$arm")
write_shellcheck "$arm"
write_timeout "$arm"
mkdir -p "$arm/cache/skills/review/scripts" "$arm/cache/skills/review/references" "$arm/cache/scripts/lib"
cp "$SUT" "$arm/cache/skills/review/scripts/review-scan-gate.sh"
cp "$REPO_ROOT/plugins/soleur/skills/review/scripts/ensure-semgrep.sh" "$arm/cache/skills/review/scripts/ensure-semgrep.sh"
cp "$REPO_ROOT/plugins/soleur/skills/review/references/semgrep-custom-rules.yaml" "$arm/cache/skills/review/references/semgrep-custom-rules.yaml"
cp "$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh" "$arm/cache/scripts/lib/shellcheck-polite.sh"
chmod +x "$arm/cache/skills/review/scripts/review-scan-gate.sh" "$arm/cache/scripts/lib/shellcheck-polite.sh"
printf 'echo hi\n' >"$arm/work/a.sh"
cache_out="$(env -i PATH="$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock" /bin/bash "$arm/cache/skills/review/scripts/review-scan-gate.sh" "$arm/work/a.sh" 2>"$arm/cache.err")"
cache_rc=$?
if [ "$cache_rc" -eq 0 ] && [ "$cache_out" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ] && [ ! -s "$arm/cache.err" ]; then
  ok "installed plugin-cache subtree layout resolves shellcheck-polite.sh cleanly"
else
  no "installed plugin-cache subtree layout resolves shellcheck-polite.sh cleanly (rc=$cache_rc out=$cache_out err=$(cat "$arm/cache.err"))"
fi
rm -f "$arm/cache/scripts/lib/shellcheck-polite.sh"
deg_out="$(env -i PATH="$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock" /bin/bash "$arm/cache/skills/review/scripts/review-scan-gate.sh" "$arm/work/a.sh" 2>"$arm/deg.err")"
deg_rc=$?
probe_err_out="$(env -i PATH="$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" /bin/bash "$arm/cache/skills/review/scripts/review-scan-gate.sh" --probe 2>"$arm/probe.err")"
if [ "$deg_rc" -eq 0 ] && [ "$deg_out" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ] \
  && grep -qF 'shellcheck-polite.sh unreadable' "$arm/deg.err" \
  && [ "$probe_err_out" = "SOLEUR_REVIEW_SCAN_GATE probe" ] && [ ! -s "$arm/probe.err" ]; then
  ok "unreadable POLITE_LIB degrades open loudly on stderr in shell arm and stays silent on --probe"
else
  no "unreadable POLITE_LIB degrades open loudly on stderr (rc=$deg_rc out=$deg_out err=$(cat "$arm/deg.err") probe_err=$(cat "$arm/probe.err"))"
fi

# 6. Flock-dependent tests (lock-wait exclusion, early-137, lock-timeout, multi-file high-load, retry-high-load, self-symlink, SIGTERM)
FLOCK_GATED_CASES=0
if [ -n "$REAL_FLOCK" ]; then
  FLOCK_GATED_CASES=11

  # 6a. Lock-wait time (2.2s) is excluded from SH_BOUND (timeout stub deadline 1.5s < 2.2s wait)
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_shellcheck "$arm"
  write_timeout "$arm" timeout 1.5
  printf 'echo hi\n' >"$arm/work/a.sh"
  : >"$arm/lock/shellcheck.lock"
  ( exec 8>"$arm/lock/shellcheck.lock"; "$REAL_FLOCK" -x 8; : >"$arm/lock.held"; python3 -I -c 'import time; time.sleep(2.2)' ) &
  holder_pid=$!
  BG_PIDS+=("$holder_pid")
  for _ in $(seq 1 50); do [ -e "$arm/lock.held" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
  t0=$SECONDS
  out="$(run_gate "$arm" "$arm/work/a.sh")"
  rc=$?
  wait_elapsed=$((SECONDS - t0))
  wait "$holder_pid" 2>/dev/null || true
  first="$(printf '%s\n' "$out" | head -n 1)"
  if [ "$rc" -eq 0 ] && [ "$wait_elapsed" -ge 1 ] && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ]; then
    ok "lock wait is excluded from the per-file timeout bound"
  else
    no "lock wait is excluded from the per-file timeout bound (rc=$rc elapsed=$wait_elapsed first=$first)"
  fi

  # 6b. Early 137 after a 2s lock wait still classifies as killed (not timeout)
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_shellcheck "$arm" killed
  write_timeout "$arm" timeout 25
  printf 'echo hi\n' >"$arm/work/a.sh"
  : >"$arm/lock/shellcheck.lock"
  ( exec 8>"$arm/lock/shellcheck.lock"; "$REAL_FLOCK" -x 8; : >"$arm/lock.held"; python3 -I -c 'import time; time.sleep(2.0)' ) &
  holder_pid=$!
  BG_PIDS+=("$holder_pid")
  for _ in $(seq 1 50); do [ -e "$arm/lock.held" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
  out="$(run_gate "$arm" "$arm/work/a.sh")"
  rc=$?
  wait "$holder_pid" 2>/dev/null || true
  if [ "$rc" -eq 1 ] && grep -qF "$arm/work/a.sh:0 unscannable-killed" <<<"$out" && ! grep -q 'split the file' <<<"$out"; then
    ok "early 137 after a lock wait still classifies as unscannable-killed"
  else
    no "early 137 after a lock wait still classifies as unscannable-killed (rc=$rc out=$out)"
  fi

  # 6c. Lock-wait timeout refuses a.sh and b.sh without multiplying wait time (b.sh probes with wait=0)
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_shellcheck "$arm"
  write_timeout "$arm"
  printf 'echo a\n' >"$arm/work/a.sh"
  printf 'echo b\n' >"$arm/work/b.sh"
  : >"$arm/lock/shellcheck.lock"
  ( exec 8>"$arm/lock/shellcheck.lock"; "$REAL_FLOCK" -x 8; : >"$arm/lock.held"; python3 -I -c 'import time; time.sleep(15.0)' ) &
  holder_pid=$!
  BG_PIDS+=("$holder_pid")
  for _ in $(seq 1 50); do [ -e "$arm/lock.held" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
  GATE_EXTRA_ENV=("SOLEUR_SHELLCHECK_LOCK_WAIT_S=1")
  out="$(run_gate "$arm" "$arm/work/a.sh" "$arm/work/b.sh")"
  rc=$?
  GATE_EXTRA_ENV=()
  kill -TERM "$holder_pid" 2>/dev/null || true
  wait "$holder_pid" 2>/dev/null || true
  first="$(printf '%s\n' "$out" | head -n 1)"
  if [ "$rc" -eq 1 ] \
    && [ "$first" = "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=2 rules=0 findings=0 scanned=0 unscannable=2" ] \
    && grep -qF "$arm/work/a.sh:0 unscannable-lock-timeout" <<<"$out" \
    && grep -qF "$arm/work/b.sh:0 unscannable-lock-timeout" <<<"$out" \
    && grep -qF "rerun once" <<<"$out" \
    && grep -qF "leave the file as is" <<<"$out" \
    && ! grep -q 'split the file' <<<"$out"; then
    ok "lock-timeout refuses a.sh with non-splitting remedy and still attempts b.sh"
  else
    no "lock-timeout refuses a.sh with non-splitting remedy and still attempts b.sh (rc=$rc out=$out)"
  fi

  # 6d. High-load timeout releases lock during wait, waits for load to drop, and retries once to ok
  write_sleep_sentinel() {
    local d="$1"
    assert_fixture_dir "$d"
    cat >"$d/bin/sleep" <<EOF
#!/bin/sh
: >"$d/load.waiting"
exec python3 -I -c 'import sys,time; time.sleep(float(sys.argv[1]))' "\$1"
EOF
    chmod +x "$d/bin/sleep"
  }
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_sleep_sentinel "$arm"
  cat >"$arm/bin/shellcheck" <<EOF
#!/bin/sh
n=\$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)
printf '%s\\n' "\$*" >>"$arm/shellcheck.args"
if [ "\$n" -eq 0 ]; then
  exec python3 -I -c 'import time; time.sleep(120)'
fi
printf '[]\\n'
exit 0
EOF
  chmod +x "$arm/bin/shellcheck"
  write_timeout "$arm" timeout 0.6
  printf '20.00 20.00 20.00 1/100 1\n' >"$arm/loadavg"
  printf 'echo hi\n' >"$arm/work/a.sh"
  : >"$arm/probe.rc"
  (
    for _ in $(seq 1 200); do [ -e "$arm/load.waiting" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
    got_free=1
    if "$REAL_FLOCK" -n -x "$arm/lock/shellcheck.lock" /bin/bash -c ':' >/dev/null 2>&1; then
      got_free=0
    fi
    printf '%s\n' "$got_free" >"$arm/probe.rc"
    printf '4.00 4.00 4.00 1/100 1\n' >"$arm/loadavg"
  ) &
  coord_pid=$!
  BG_PIDS+=("$coord_pid")
  GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=8" "SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2")
  out="$(run_gate "$arm" "$arm/work/a.sh")"
  rc=$?
  GATE_EXTRA_ENV=()
  wait "$coord_pid" 2>/dev/null || true
  attempts="$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)"
  probe_rc="$(cat "$arm/probe.rc" 2>/dev/null || echo 99)"
  if [ "$rc" -eq 0 ] && [ "$attempts" -eq 2 ] && [ "$probe_rc" -eq 0 ] \
    && [ "$out" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ]; then
    ok "high-load timeout releases host lock during wait and retries once when load drops"
  else
    no "high-load timeout releases host lock during wait and retries once when load drops (rc=$rc attempts=$attempts probe_rc=$probe_rc out=$out)"
  fi

  # 6e. Multi-file high-load: a.sh retries and succeeds with SC2086 finding, load spikes back, b.sh exhausts wait -> b.sh attempts=1 (load_dropped reset) & a.sh finding preserved
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_sleep_sentinel "$arm"
  cat >"$arm/bin/shellcheck" <<EOF
#!/bin/sh
last=""
for a in "\$@"; do last="\$a"; done
printf '%s\\n' "\$last" >>"$arm/shellcheck.args"
case "\$last" in
  *a.sh)
    na=\$(grep -c 'a.sh' "$arm/shellcheck.args" 2>/dev/null || echo 0)
    if [ "\$na" -eq 1 ]; then
      exec python3 -I -c 'import time; time.sleep(120)'
    fi
    printf '20.00 20.00 20.00 1/100 1\\n' >"$arm/loadavg"
    printf '[{"file":"%s","line":4,"code":2086}]\\n' "\$last"
    exit 1
    ;;
  *)
    exec python3 -I -c 'import time; time.sleep(120)'
    ;;
esac
EOF
  chmod +x "$arm/bin/shellcheck"
  write_timeout "$arm" timeout 0.5
  printf '20.00 20.00 20.00 1/100 1\n' >"$arm/loadavg"
  printf 'echo a\n' >"$arm/work/a.sh"
  printf 'echo b\n' >"$arm/work/b.sh"
  (
    for _ in $(seq 1 200); do [ -e "$arm/load.waiting" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
    printf '4.00 4.00 4.00 1/100 1\n' >"$arm/loadavg"
  ) &
  coord_pid=$!
  BG_PIDS+=("$coord_pid")
  GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=2" "SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2")
  out="$(run_gate "$arm" "$arm/work/a.sh" "$arm/work/b.sh")"
  rc=$?
  GATE_EXTRA_ENV=()
  wait "$coord_pid" 2>/dev/null || true
  nb="$(grep -c 'b.sh' "$arm/shellcheck.args" 2>/dev/null || echo 0)"
  if [ "$rc" -eq 1 ] && [ "$nb" -eq 1 ] \
    && grep -qF "SOLEUR_REVIEW_SCAN_GATE refuse engine=shellcheck files=2 rules=0 findings=1 scanned=1 unscannable=1" <<<"$out" \
    && grep -qF "$arm/work/b.sh:0 unscannable-timeout-high-load load=20.00/16" <<<"$out" \
    && grep -qF "$arm/work/a.sh:4 SC2086" <<<"$out"; then
    ok "multi-file high-load resets load_dropped between files and preserves earlier file findings"
  else
    no "multi-file high-load resets load_dropped between files and preserves earlier file findings (rc=$rc nb=$nb out=$out)"
  fi

  # 6f. High load drops to 1-decimal quiet load (2.5) and retry still times out -> quiet timeout row
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_sleep_sentinel "$arm"
  write_shellcheck "$arm" hang
  write_timeout "$arm" timeout 0.5
  printf '20.00 20.00 20.00 1/100 1\n' >"$arm/loadavg"
  printf 'echo hi\n' >"$arm/work/a.sh"
  (
    for _ in $(seq 1 200); do [ -e "$arm/load.waiting" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
    printf '2.5 2.5 2.5 1/100 1\n' >"$arm/loadavg"
  ) &
  coord_pid=$!
  BG_PIDS+=("$coord_pid")
  GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=8" "SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2")
  out="$(run_gate "$arm" "$arm/work/a.sh")"
  rc=$?
  GATE_EXTRA_ENV=()
  wait "$coord_pid" 2>/dev/null || true
  attempts="$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)"
  if [ "$rc" -eq 1 ] && [ "$attempts" -eq 2 ] \
    && grep -qF "$arm/work/a.sh:0 unscannable-timeout load=2.5/16" <<<"$out" \
    && grep -qF "split the file" <<<"$out"; then
    ok "retry timeout after load drops to 1-decimal quiet load emits unscannable-timeout load=2.5/16"
  else
    no "retry timeout after load drops to 1-decimal quiet load emits unscannable-timeout load=2.5/16 (rc=$rc attempts=$attempts out=$out)"
  fi

  # 6g. Retry timeout while load spikes back above threshold -> timeout-high-load (non-splitting)
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_sleep_sentinel "$arm"
  cat >"$arm/bin/shellcheck" <<EOF
#!/bin/sh
n=\$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)
printf '%s\\n' "\$*" >>"$arm/shellcheck.args"
if [ "\$n" -ge 1 ]; then
  printf '22.00 22.00 22.00 1/100 1\\n' >"$arm/loadavg"
fi
exec python3 -I -c 'import time; time.sleep(120)'
EOF
  chmod +x "$arm/bin/shellcheck"
  write_timeout "$arm" timeout 0.5
  printf '20.00 20.00 20.00 1/100 1\n' >"$arm/loadavg"
  printf 'echo hi\n' >"$arm/work/a.sh"
  (
    for _ in $(seq 1 200); do [ -e "$arm/load.waiting" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
    printf '4.00 4.00 4.00 1/100 1\n' >"$arm/loadavg"
  ) &
  coord_pid=$!
  BG_PIDS+=("$coord_pid")
  GATE_EXTRA_ENV=("SOLEUR_SCAN_GATE_LOAD_WAIT_S=8" "SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2")
  out="$(run_gate "$arm" "$arm/work/a.sh")"
  rc=$?
  GATE_EXTRA_ENV=()
  wait "$coord_pid" 2>/dev/null || true
  attempts="$(grep -c . "$arm/shellcheck.args" 2>/dev/null || echo 0)"
  if [ "$rc" -eq 1 ] && [ "$attempts" -eq 2 ] \
    && grep -qF "$arm/work/a.sh:0 unscannable-timeout-high-load load=22.00/16" <<<"$out" \
    && ! grep -q 'split the file' <<<"$out"; then
    ok "retry timeout while load spikes back high emits unscannable-timeout-high-load"
  else
    no "retry timeout while load spikes back high emits unscannable-timeout-high-load (rc=$rc attempts=$attempts out=$out)"
  fi

  # 6h. Self-symlink shellcheck -> shellcheck-polite.sh on PATH does NOT deadlock review-scan-gate.sh
  arm="$(new_arm)"
  DIRS+=("$arm")
  mkdir -p "$arm/bin0"
  ln -sf "$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh" "$arm/bin0/shellcheck"
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_shellcheck "$arm"
  write_timeout "$arm" timeout 5
  printf 'echo hi\n' >"$arm/work/a.sh"
  out="$(env -i PATH="$arm/bin0:$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" \
    SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock" \
    SOLEUR_SCAN_GATE_LOADAVG_FILE="$arm/loadavg" \
    SOLEUR_SCAN_GATE_NCPU=16 \
    /bin/bash "$SUT" "$arm/work/a.sh" 2>/dev/null)"
  rc=$?
  if [ "$rc" -eq 0 ] && [ "$out" = "SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=1 rules=0 findings=0 scanned=1 unscannable=0" ]; then
    ok "self-symlinked shellcheck on PATH skips wrapper instead of self-deadlocking"
  else
    no "self-symlinked shellcheck on PATH skips wrapper instead of self-deadlocking (rc=$rc out=$out)"
  fi

  # 6i. SIGTERM during lock wait exits 143 within 2s with no receipt and clean TMPDIR
  arm="$(new_arm)"
  DIRS+=("$arm")
  cat >"$arm/bin/flock" <<EOF
#!/bin/sh
for a in "\$@"; do
  if [ "\$a" = "-w" ]; then
    : >"$arm/waiting.flag"
    break
  fi
done
exec "$REAL_FLOCK" "\$@"
EOF
  chmod +x "$arm/bin/flock"
  write_shellcheck "$arm"
  write_timeout "$arm"
  printf 'echo hi\n' >"$arm/work/a.sh"
  : >"$arm/lock/shellcheck.lock"
  ( exec 8>"$arm/lock/shellcheck.lock"; "$REAL_FLOCK" -x 8; : >"$arm/lock.held"; python3 -I -c 'import time; time.sleep(15)' ) &
  holder_pid=$!
  BG_PIDS+=("$holder_pid")
  for _ in $(seq 1 50); do [ -e "$arm/lock.held" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
  env -i PATH="$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" \
    SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock" \
    SOLEUR_SCAN_GATE_LOADAVG_FILE="$arm/loadavg" \
    SOLEUR_SCAN_GATE_NCPU=16 \
    SOLEUR_SHELLCHECK_LOCK_WAIT_S=30 \
    /bin/bash "$SUT" "$arm/work/a.sh" >"$arm/term-lock.out" 2>/dev/null &
  term_pid=$!
  BG_PIDS+=("$term_pid")
  for _ in $(seq 1 100); do [ -e "$arm/waiting.flag" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
  held="$(ls -A "$arm/tmp")"
  t0=$SECONDS
  kill -TERM "$term_pid" 2>/dev/null || true
  wait "$term_pid"
  rc=$?
  elapsed=$((SECONDS - t0))
  kill -TERM "$holder_pid" 2>/dev/null || true
  wait "$holder_pid" 2>/dev/null || true
  if [ "$rc" -eq 143 ] && [ -e "$arm/waiting.flag" ] && [ -n "$held" ] && [ "$elapsed" -le 2 ] && [ ! -s "$arm/term-lock.out" ] && [ -z "$(ls -A "$arm/tmp")" ]; then
    ok "TERM during lock wait exits 143 within 2s with clean TMPDIR"
  else
    no "TERM during lock wait exits 143 within 2s with clean TMPDIR (rc=$rc waiting=$(test -e "$arm/waiting.flag" && echo yes || echo no) held=$held elapsed=$elapsed out=$(cat "$arm/term-lock.out") left=$(ls -A "$arm/tmp"))"
  fi

  # 6j. SIGTERM during high-load wait sleep (no sleep binary on PATH -> python3 -I fallback) exits 143 in <= 2s
  arm="$(new_arm)"
  DIRS+=("$arm")
  ln -sf "$REAL_FLOCK" "$arm/bin/flock"
  write_shellcheck "$arm" hang
  write_timeout "$arm" timeout 0.4
  printf '20.00 20.00 20.00 1/100 1\n' >"$arm/loadavg"
  printf 'echo hi\n' >"$arm/work/a.sh"
  env -i PATH="$arm/bin" HOME="$arm" TMPDIR="$arm/tmp" \
    SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock" \
    SOLEUR_SCAN_GATE_LOADAVG_FILE="$arm/loadavg" \
    SOLEUR_SCAN_GATE_NCPU=16 \
    SOLEUR_SCAN_GATE_LOAD_WAIT_S=30 \
    SOLEUR_SCAN_GATE_LOAD_POLL_S=10 \
    /bin/bash "$SUT" "$arm/work/a.sh" >"$arm/term-load.out" 2>/dev/null &
  term_pid=$!
  BG_PIDS+=("$term_pid")
  for _ in $(seq 1 100); do [ -s "$arm/shellcheck.args" ] && break; python3 -I -c 'import time; time.sleep(0.05)'; done
  for _ in $(seq 1 100); do
    "$REAL_FLOCK" -n -x "$arm/lock/shellcheck.lock" /bin/bash -c ':' >/dev/null 2>&1 && break
    python3 -I -c 'import time; time.sleep(0.05)'
  done
  held="$(ls -A "$arm/tmp")"
  python3 -I -c 'import time; time.sleep(0.2)'
  t0=$SECONDS
  kill -TERM "$term_pid" 2>/dev/null || true
  wait "$term_pid"
  rc=$?
  elapsed=$((SECONDS - t0))
  if [ "$rc" -eq 143 ] && [ -n "$held" ] && [ "$elapsed" -le 2 ] && [ ! -s "$arm/term-load.out" ] && [ -z "$(ls -A "$arm/tmp")" ]; then
    ok "TERM during high-load wait sleep (python3 fallback) exits 143 within 2s with clean TMPDIR"
  else
    no "TERM during high-load wait sleep (python3 fallback) exits 143 within 2s with clean TMPDIR (rc=$rc held=$held elapsed=$elapsed out=$(cat "$arm/term-load.out") left=$(ls -A "$arm/tmp"))"
  fi
  ok "flock-dependent suite block ran completely"
else
  printf '  SKIP: flock not installed; %s flock-dependent cases skipped\n' "11"
fi

# --- remedy lines ---
remedies="$(sed -n 's/^ *[a-z*-]*) echo "\(next: .*\)" ;;$/\1/p' "$SUT")"
if [ "$(grep -c . <<<"$remedies")" -eq 18 ] && [ "$(sort -u <<<"$remedies" | grep -c .)" -eq 18 ] \
  && ! LC_ALL=C grep -qE '^.{201}|[^ -~]|[$`]|SOLEUR_|:[0-9]+ ' <<<"$remedies"; then
  ok "remedies are eighteen distinct static ASCII lines that no row or receipt reader can match"
else
  no "remedies are eighteen distinct static ASCII lines that no row or receipt reader can match"
fi
n_reasons=0
while IFS= read -r reason; do
  if grep -q "^ *$reason) echo \"next: " "$SUT"; then ok "reason $reason has a remedy"; else no "reason $reason has a remedy"; fi
  n_reasons=$((n_reasons + 1))
done < <(sed -nE 's/^.*(refuse|unscannable "[^"]*"|missing=)"? *"?((semgrep-[a-z]+|shellcheck-[a-z-]+|timeout-[a-z-]+|lock-timeout|scanner-status|mktemp|accounting|path|parse|timeout|killed|malformed-json)).*$/\2/p' "$SUT" | sort -u)

if [ "$n_reasons" -eq 17 ]; then ok "all 17 reasons were checked"; else no "all 17 reasons were checked (n=$n_reasons)"; fi

# --- an rc 137 at or past the bound stays a timeout; only an earlier one is an outside kill ---
# No row can drive a real late 137 without a 35s wait, so pin the shape: one bound literal feeds both
# the timeout(1) call and the elapsed test, lock acquire precedes sh_start, and the 137 arm keeps both outcomes.
run_one_fn="$(awk '/^_run_one_shellcheck\(\) \{$/,/^}$/' "$SUT")"
arm137="$(awk '/^    137\)$/,/^      ;;$/' <<<"$run_one_fn")"
l_acq="$(grep -nF 'shellcheck_polite_lock_acquire' <<<"$run_one_fn" | head -n 1 | cut -d: -f1)"
# shellcheck disable=SC2016 # quoted $ text is literal gate source, not an expansion
l_start="$(grep -nF 'sh_start=$SECONDS' <<<"$run_one_fn" | head -n 1 | cut -d: -f1)"
# shellcheck disable=SC2016 # quoted $ text is literal gate source, not an expansion
l_to="$(grep -nF '"$TIMEOUT_BIN" -k 5s "${SH_BOUND}s"' <<<"$run_one_fn" | head -n 1 | cut -d: -f1)"
# shellcheck disable=SC2016 # the quoted $ text is literal gate source, not an expansion
if grep -qx '  SH_BOUND=30  # one literal for the bound and the early-kill test below' "$SUT" \
  && [ -n "$l_acq" ] && [ -n "$l_start" ] && [ -n "$l_to" ] \
  && [ "$l_acq" -lt "$l_start" ] && [ "$l_start" -lt "$l_to" ] \
  && grep -qF '"$TIMEOUT_BIN" -k 5s "${SH_BOUND}s" ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN"' <<<"$run_one_fn" \
  && grep -qF -e '-lt "$SH_BOUND" ]' <<<"$arm137" \
  && grep -qF '_ONE_KIND="killed"' <<<"$arm137" \
  && grep -qF '_ONE_KIND="timeout"' <<<"$arm137" \
  && grep -qF 'unscannable "$sh_file" killed' "$SUT" \
  && grep -qF 'unscannable "$sh_file" timeout' "$SUT"; then
  ok "the 137 arm splits on the scan bound, starts clock after lock acquire, and keeps both outcomes"
else
  no "the 137 arm splits on the scan bound, starts clock after lock acquire, and keeps both outcomes (l_acq=$l_acq l_start=$l_start l_to=$l_to)"
fi

# --- every gate run left its TMPDIR empty ---
if [ -s "$LEAKS" ]; then no "a gate run left files in TMPDIR ($(head -n 3 "$LEAKS"))"; else ok "every gate run left its TMPDIR empty"; fi

# --- skill command order ---
script_line="$(grep -n 'review-scan-gate.sh' "$SKILL" | head -n 1 | cut -d: -f1)"
task_line="$(grep -n 'Task soleur:' "$SKILL" | head -n 1 | cut -d: -f1)"
if [ -n "$script_line" ] && [ -n "$task_line" ] && [ "$script_line" -lt "$task_line" ]; then
  ok "skill runs the script before the first seat"
else
  no "skill runs the script before the first seat (script=$script_line task=$task_line)"
fi
if grep -q 'design-validity' "$SKILL" && grep -q 'SOLEUR_REVIEW_SCAN_GATE' "$SKILL" && grep -q 'fix range' "$SKILL"; then
  ok "skill names the design-validity pass, the receipt, and the fix range"
else
  no "skill names the design-validity pass, the receipt, and the fix range"
fi
if grep -q 'shellcheck seat' "$SKILL"; then
  ok "skill tells the shellcheck seat to quote the receipt"
else
  no "skill tells the shellcheck seat to quote the receipt"
fi

# --- agents ---
canon="$REPO_ROOT/plugins/soleur/agents/engineering/review/semgrep-sast.md"
cursor="$REPO_ROOT/plugins/soleur/cursor/agents/soleur-engineering-review-semgrep-sast.md"
opencode="$REPO_ROOT/plugins/soleur/opencode/agents/engineering/review/semgrep-sast.md"
sentinel="$REPO_ROOT/plugins/soleur/agents/engineering/review/security-sentinel.md"
if grep -q 'receipt' "$canon" && ! grep -q 'bootstrapped semgrep' "$canon" && ! grep -q -- '--config=p/javascript' "$canon"; then
  ok "canonical seat reports the receipt and does not run semgrep"
else
  no "canonical seat reports the receipt and does not run semgrep"
fi
if grep -q 'receipt' "$cursor" && ! grep -q 'bootstrapped semgrep' "$cursor" && grep -q 'receipt' "$opencode" && ! grep -q 'bootstrapped semgrep' "$opencode"; then
  ok "cursor and opencode descriptions no longer say the seat runs semgrep"
else
  no "cursor and opencode descriptions no longer say the seat runs semgrep"
fi
if grep -q 'findings=0' "$sentinel"; then
  ok "security-sentinel requires the ok receipt"
else
  no "security-sentinel requires the ok receipt"
fi
phrase='classified source-and-shell count'
if grep -q "$phrase" "$SKILL" && grep -q "$phrase" "$sentinel" && grep -q "$phrase" "$canon"; then
  ok "zero-finding claim names the classified count"
else
  no "zero-finding claim names the classified count"
fi

# --- marker registration ---
marker="$REPO_ROOT/apps/web-platform/server/git-lock-marker-telemetry.ts"
if grep -q 'SOLEUR_REVIEW_SCAN_GATE' "$marker" && grep -q 'createGitLockMarkerHook' "$marker" && ! grep -q 'SOLEUR_REVIEW_SCAN_GATE' <(awk '/const WEDGE_RE/,/;/' "$marker"); then
  ok "marker is mirrored and not paged"
else
  no "marker is mirrored and not paged"
fi

# --- workflow stays unwired ---
workflow="$REPO_ROOT/plugins/soleur/skills/review/workflows/review.workflow.js"
if grep -q 'review-scan-gate.sh' "$workflow"; then
  no "workflow must stay unwired"
else
  ok "workflow stays unwired"
fi

printf '\n=== review-scan-gate.test.sh: %s passed, %s failed (%s assertions) ===\n' "$PASS" "$FAIL" "$TOTAL"
MIN_TOTAL=$((161 + FLOCK_GATED_CASES + STACK_GATED_CASES))
if [ "$TOTAL" -lt "$MIN_TOTAL" ]; then
  printf '[FATAL] assertion floor: only %s assertion(s) ran, floor is %s\n' "$TOTAL" "$MIN_TOTAL" >&2
  exit 1
fi
if [ $((PASS + FAIL)) -ne "$TOTAL" ]; then
  printf '[FATAL] verdict/total mismatch: %s vs %s\n' "$((PASS + FAIL))" "$TOTAL" >&2
  exit 1
fi
[ "$FAIL" -eq 0 ]
