#!/usr/bin/env bash
# Orchestrator scan receipt. Stdout is the status line, then `file:line rule-id` rows. A `refuse`
# names the inputs it can name in `file:0 unscannable-<reason>` rows and adds, last, one static `next:` line per distinct reason.
# The temp dir is created only for a scan and removed on every return.

set -u
# Not the reviewer's environment: these change what a scan reports without changing its receipt.
unset SHELLCHECK_OPTS SEMGREP_BASELINE_COMMIT SEMGREP_RULES

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RULES="$(cd "$SCRIPT_DIR/../references" && pwd)/semgrep-custom-rules.yaml"
ENSURE="$SCRIPT_DIR/ensure-semgrep.sh"

sources=()
shells=()
engine="none"
files=0
rules=0
findings=0
finding_lines=()
scanned=0
unscannable_rows=()
reasons=()

receipt() {
  local shell_fields=""
  if [ "${#shells[@]}" -gt 0 ] || [ "${#unscannable_rows[@]}" -gt 0 ]; then
    shell_fields=" scanned=${scanned} unscannable=${#unscannable_rows[@]}"
  fi
  echo "SOLEUR_REVIEW_SCAN_GATE ${1} engine=${engine} files=${files} rules=${rules} findings=${findings}${shell_fields}"
}

add_reason() {
  local r
  for r in ${reasons[@]+"${reasons[@]}"}; do
    [ "$r" != "$1" ] || return 0
  done
  reasons+=("$1")
}

unscannable() {
  unscannable_rows+=("$1:0 unscannable-$2${3:+ $3}")
  add_reason "${2%-rc[0-9]*}"
}

# One static remedy per reason: ASCII, no path, no scanner text, never a row shape. A remedy never
# weakens the analysis and never drops an input.
next_step() {
  case "$1" in
    shellcheck-binary-missing) echo "next: install shellcheck (brew install shellcheck, or apt-get install shellcheck), then rerun the gate" ;;
    timeout-binary-missing) echo "next: install GNU timeout (brew install coreutils, or apt-get install coreutils), then rerun the gate" ;;
    timeout) echo "next: rerun once on a quiet host; if it repeats, split the file so its scan ends inside the bound" ;;
    timeout-high-load) echo "next: the host was under high load at the timeout (see load= in the row); wait for load to drop and rerun the gate; leave the file as is" ;;
    lock-timeout) echo "next: another shellcheck run held the host lock past the wait cap; wait for sibling sessions to finish and rerun the gate; leave the file as is" ;;
    killed) echo "next: the scanner was killed from outside before its 30s bound (memory pressure or a host killer); rerun the gate once when the host is quiet; if it repeats, report the kill and leave the file as is" ;;
    scanner-status) echo "next: run shellcheck --norc -f json on that file to read its error, fix the cause (rc is in the row), then rerun the gate" ;;
    malformed-json) echo "next: the scanner output was not a consistent result; check python3 and the shellcheck version, and rerun in a UTF-8 locale" ;;
    parse) echo "next: shellcheck stopped before the end of that file; fix the syntax error or the shebang, then rerun the gate" ;;
    path) echo "next: rename the path or restore a regular file, pass names unquoted (git -c core.quotePath=false) and list only names that exist, then rerun the gate" ;;
    accounting) echo "next: the gate did not account for every shell input; report this as a gate defect" ;;
    mktemp) echo "next: no temp dir could be created; check TMPDIR and free space, then rerun the gate" ;;
    semgrep-missing) echo "next: semgrep is not available; run ensure-semgrep.sh to read its error, then rerun the gate" ;;
    semgrep-status) echo "next: semgrep failed; run it with the same configs on the same paths to read its error, then rerun the gate" ;;
    semgrep-rules) echo "next: semgrep reported no rules; check network access to the rule registry and that no ignore file drops every input, then rerun the gate" ;;
    semgrep-output) echo "next: the semgrep output could not be read; check python3 and the semgrep version, then rerun the gate" ;;
    semgrep-coverage) echo "next: semgrep did not scan every source input; check ignore files and file sizes, then rerun the gate" ;;
    *) echo "next: unknown reason; report this as a gate defect" ;;
  esac
}

refuse() {
  local r
  [ -z "${1:-}" ] || add_reason "$1"
  receipt refuse
  if [ "${#unscannable_rows[@]}" -gt 0 ]; then
    printf '%s\n' "${unscannable_rows[@]}"
  fi
  if [ "${#finding_lines[@]}" -gt 0 ]; then
    printf '%s\n' "${finding_lines[@]}"
  fi
  for r in ${reasons[@]+"${reasons[@]}"}; do
    next_step "$r"
  done
  exit 1
}

if [ "${1:-}" = "--probe" ]; then
  echo "SOLEUR_REVIEW_SCAN_GATE probe"
  exit 0
fi

is_lock() {
  case "$(basename -- "$1")" in
    package-lock.json|bun.lock|yarn.lock|Cargo.lock|go.sum|Gemfile.lock|poetry.lock|uv.lock) return 0 ;;
    *) return 1 ;;
  esac
}

kind_of() {
  local base
  base="$(basename -- "$1")"
  case "$base" in
    *.sh|*.bash) printf 'shell\n'; return ;;
  esac
  case "$base" in
    *.py|*.js|*.jsx|*.ts|*.tsx|*.mjs|*.cjs|*.mts|*.cts|*.rb|*.go|*.java|*.rs|*.swift|*.kt|*.kts|*.c|*.cc|*.cpp|*.h|*.hpp|*.cs|*.php|*.scala)
      printf 'source\n'
      return
      ;;
  esac
  printf 'other\n'
}

is_test_path() {
  case "$1" in
    test/*|*/test/*) return 0 ;;
    *) return 1 ;;
  esac
}

line_copied_from_target() {
  local line="$1" f
  shift
  for f in "$@"; do
    [ -f "$f" ] || continue
    if grep -Fxq -- "$line" "$f"; then
      return 0
    fi
  done
  return 1
}

summary_rules() {
  local err="$1" rules=0 line n
  shift
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ ^Ran[[:space:]]([0-9]+)[[:space:]]rules?[[:space:]]on[[:space:]]([0-9]+)[[:space:]]files? ]]; then
      n="${BASH_REMATCH[1]}"
      if line_copied_from_target "$line" "$@"; then
        continue
      fi
      if [ "${BASH_REMATCH[2]}" -eq 0 ]; then
        continue
      fi
      rules="$n"
    fi
  done <"$err"
  printf '%s\n' "$rules"
}

for path in "$@"; do
  # A name that git C-quoted, or one that carries a control character, cannot be matched to a file or
  # printed as a row. An absent path or a directory is dropped (a range may name a file it later deleted);
  # a classified name that is any other non-regular entry is refused, because it cannot be scanned.
  # A name that starts like a receipt or a remedy would print as one.
  # A newline-bearing name is refused whatever its extension: it is most often a whole path list
  # passed as ONE quoted argument ("$files"), and classifying it by its last extension would drop
  # every path silently when the last one is a document.
  case "$path" in
    *$'\n'*)
      unscannable "./$(printf '%q' "$path")" path
      continue
      ;;
    \"*|*[[:cntrl:]]*|next:*|SOLEUR_*)
      [ "$(kind_of "${path%[\"[:cntrl:]]}")" = other ] || unscannable "./$(printf '%q' "$path")" path
      continue
      ;;
  esac
  if [ ! -f "$path" ]; then
    if { [ -e "$path" ] || [ -L "$path" ]; } && [ ! -d "$path" ] && [ "$(kind_of "$path")" != other ]; then
      unscannable "$path" path
    fi
    continue
  fi
  if is_lock "$path"; then
    continue
  fi
  case "$(kind_of "$path")" in
    source) sources+=("$path") ;;
    shell) shells+=("$path") ;;
    *) ;;
  esac
done

files=$(( ${#sources[@]} + ${#shells[@]} ))
if [ "${#sources[@]}" -gt 0 ] && [ "${#shells[@]}" -gt 0 ]; then
  engine="mixed"
elif [ "${#sources[@]}" -gt 0 ]; then
  engine="semgrep"
elif [ "${#shells[@]}" -gt 0 ]; then
  engine="shellcheck"
fi

if [ "${#unscannable_rows[@]}" -gt 0 ]; then
  refuse
fi

if [ "$files" -eq 0 ]; then
  echo "SOLEUR_REVIEW_SCAN_GATE skip engine=none files=0 rules=0 findings=0"
  exit 0
fi

TMP="$(mktemp -d)" || refuse mktemp
_scan_pid=""
# shellcheck disable=SC2329 # invoked via EXIT/INT/TERM traps
_cleanup() {
  if [ -n "$_scan_pid" ]; then
    builtin kill -TERM "$_scan_pid" 2>/dev/null || true
    wait "$_scan_pid" 2>/dev/null || true
    _scan_pid=""
  fi
  if declare -F shellcheck_polite_cleanup >/dev/null 2>&1; then
    shellcheck_polite_cleanup
  fi
  if [ -n "${TMP:-}" ]; then
    rm -rf "$TMP"
  fi
}
trap '_cleanup' EXIT
trap '_cleanup; exit 130' INT
trap '_cleanup; exit 143' TERM

_read_load1() {
  local v="" raw="" sysctl_bin uptime_bin
  if [ -n "${SOLEUR_SCAN_GATE_LOADAVG_FILE:-}" ]; then
    if [ -r "$SOLEUR_SCAN_GATE_LOADAVG_FILE" ]; then
      read -r v _ <"$SOLEUR_SCAN_GATE_LOADAVG_FILE" 2>/dev/null || v=""
    fi
    if [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
      printf '%s\n' "$v"
    else
      printf 'unknown\n'
    fi
    return 0
  fi
  if [ -r /proc/loadavg ]; then
    read -r v _ </proc/loadavg 2>/dev/null || v=""
  else
    sysctl_bin="$(type -P sysctl 2>/dev/null || true)"
    if [ -n "$sysctl_bin" ]; then
      raw="$(LC_ALL=C "$sysctl_bin" -n vm.loadavg 2>/dev/null || true)"
      raw="${raw//[\{\}]/}"
      read -r v _ <<<"$raw"
    else
      uptime_bin="$(type -P uptime 2>/dev/null || true)"
      if [ -n "$uptime_bin" ]; then
        raw="$(LC_ALL=C "$uptime_bin" 2>/dev/null || true)"
        case "$raw" in
          *"load average:"*) raw="${raw##*load average:}" ;;
          *"load averages:"*) raw="${raw##*load averages:}" ;;
          *) raw="" ;;
        esac
        read -r v _ <<<"$raw"
        v="${v%,}"
      fi
    fi
  fi
  if [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    printf '%s\n' "$v"
  else
    printf 'unknown\n'
  fi
}

_read_ncpu() {
  local n="" nproc_bin sysctl_bin getconf_bin l
  if [ -n "${SOLEUR_SCAN_GATE_NCPU:-}" ]; then
    if [[ "$SOLEUR_SCAN_GATE_NCPU" =~ ^[1-9][0-9]*$ ]]; then
      printf '%s\n' "$(( 10#$SOLEUR_SCAN_GATE_NCPU ))"
    else
      printf 'unknown\n'
    fi
    return 0
  fi
  nproc_bin="$(type -P nproc 2>/dev/null || true)"
  if [ -n "$nproc_bin" ]; then
    n="$("$nproc_bin" 2>/dev/null || true)"
  else
    sysctl_bin="$(type -P sysctl 2>/dev/null || true)"
    if [ -n "$sysctl_bin" ]; then
      n="$("$sysctl_bin" -n hw.ncpu 2>/dev/null || true)"
    else
      getconf_bin="$(type -P getconf 2>/dev/null || true)"
      if [ -n "$getconf_bin" ]; then
        n="$("$getconf_bin" _NPROCESSORS_ONLN 2>/dev/null || true)"
      elif [ -r /proc/cpuinfo ]; then
        n=0
        while IFS= read -r l; do
          case "$l" in
            processor*) n=$((n + 1)) ;;
          esac
        done </proc/cpuinfo
      fi
    fi
  fi
  if [[ "$n" =~ ^[1-9][0-9]*$ ]]; then
    printf '%s\n' "$(( 10#$n ))"
  else
    printf 'unknown\n'
  fi
}

_is_high_load() {
  local load1="$1" ncpu="$2" whole frac
  if [[ ! "$load1" =~ ^[0-9]+(\.[0-9]+)?$ ]] || [[ ! "$ncpu" =~ ^[1-9][0-9]*$ ]]; then
    return 1
  fi
  case "$load1" in
    *.*)
      whole="${load1%%.*}"
      frac="${load1#*.}00"
      frac="${frac:0:2}"
      ;;
    *)
      whole="$load1"
      frac="00"
      ;;
  esac
  (( 10#$whole * 100 + 10#$frac >= 10#$ncpu * 75 ))
}

_sleep_async() {
  local sleep_bin py_bin
  sleep_bin="$(type -P sleep 2>/dev/null || true)"
  if [ -n "$sleep_bin" ]; then
    "$sleep_bin" "$1" &
  else
    py_bin="$(type -P python3 2>/dev/null || true)"
    if [ -n "$py_bin" ]; then
      "$py_bin" -I -c 'import sys,time; time.sleep(float(sys.argv[1]))' "$1" &
    else
      return 1
    fi
  fi
  _scan_pid=$!
  wait "$_scan_pid" 2>/dev/null || true
  _scan_pid=""
  return 0
}

_run_one_shellcheck() {
  local sh_file="$1" acq_rc sh_start sh_elapsed sh_rc
  _ONE_KIND=""
  _ONE_RC=0
  acq_rc=0
  shellcheck_polite_lock_acquire || acq_rc=$?
  if [ "$acq_rc" -eq 124 ]; then
    _ONE_KIND="lock-timeout"
    return 0
  fi
  sh_start=$SECONDS
  "$TIMEOUT_BIN" -k 5s "${SH_BOUND}s" ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN" --norc -f json -- "$sh_file" >"$TMP/sh-one.json" 2>/dev/null 9>&- </dev/null &
  _scan_pid=$!
  sh_rc=0
  wait "$_scan_pid" || sh_rc=$?
  _scan_pid=""
  sh_elapsed=$((SECONDS - sh_start))
  shellcheck_polite_lock_release
  _ONE_RC="$sh_rc"
  # timeout(1) returns 124 at the bound and 137 only after its own KILL, 5s past it. A 137 that
  # arrives before the bound is an outside kill, and its remedy differs (#13443 fix round).
  case "$sh_rc" in
    0|1) _ONE_KIND="ok" ;;
    124) _ONE_KIND="timeout" ;;
    137)
      if [ "$sh_elapsed" -lt "$SH_BOUND" ]; then
        _ONE_KIND="killed"
      else
        _ONE_KIND="timeout"
      fi
      ;;
    *) _ONE_KIND="scanner-status" ;;
  esac
}

if [ "${#sources[@]}" -gt 0 ]; then
  if ! bash "$ENSURE" >/dev/null 2>&1; then
    refuse semgrep-missing
  fi
  map="$TMP/map.tsv"
  : >"$map"
  scan_args=()
  need_ignore=0
  idx=0
  for src in "${sources[@]}"; do
    if is_test_path "$src"; then
      need_ignore=1
      ext="${src##*.}"
      copy="$TMP/scan/$idx.$ext"
      mkdir -p "$TMP/scan"
      cp -- "$src" "$copy"
      printf '%s\t%s\n' "$copy" "$src" >>"$map"
      scan_args+=("$copy")
      idx=$((idx + 1))
    else
      printf '%s\t%s\n' "$src" "$src" >>"$map"
      scan_args+=("$src")
    fi
  done
  if [ "$need_ignore" -eq 1 ]; then
    : >"$TMP/scan/.semgrepignore"
  fi
  sem_args=(
    --config=auto
    --config=p/javascript
    --config=p/typescript
    --config=p/owasp-top-ten
    --config="$RULES"
    --json
    --error
  )
  if [ "$need_ignore" -eq 1 ]; then
    sem_args+=(--no-git-ignore)
  fi
  out="$TMP/sem.json"
  err="$TMP/sem.err"
  attempt=0
  sem_rc=0
  while [ "$attempt" -lt 2 ]; do
    attempt=$((attempt + 1))
    if [ "$attempt" -eq 2 ]; then
      EIO_BACKEND=posix "$(type -P semgrep)" -j 1 "${sem_args[@]}" "${scan_args[@]}" >"$out" 2>"$err"
    else
      "$(type -P semgrep)" "${sem_args[@]}" "${scan_args[@]}" >"$out" 2>"$err"
    fi
    sem_rc=$?
    if [ "$attempt" -eq 1 ] && grep -q 'io_uring_queue_init: Cannot allocate memory' "$err"; then
      continue
    fi
    break
  done
  if [ "$sem_rc" -ne 0 ] && [ "$sem_rc" -ne 1 ]; then
    refuse semgrep-status
  fi
  rules="$(summary_rules "$err" "${sources[@]}")"
  if [ "$rules" -eq 0 ]; then
    refuse semgrep-rules
  fi
  parsed="$TMP/parsed.txt"
  if ! "$(type -P python3)" -I - "$out" "$map" >"$parsed" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
mapping = {}
for raw in open(sys.argv[2]):
    raw = raw.rstrip("\n")
    if not raw:
        continue
    src, orig = raw.split("\t", 1)
    mapping[src] = orig
paths = data.get("paths") or {}
scanned = paths.get("scanned") or []
print("SCANNED")
for item in scanned:
    print(mapping.get(item, item))
print("FINDINGS")
for row in data.get("results") or []:
    path = mapping.get(row.get("path", ""), row.get("path", ""))
    start = row.get("start") or {}
    line = start.get("line", 0)
    rule = row.get("check_id") or "unknown"
    # semgrep builds a custom rule's id from the path of its file: keep the part below the plugin root.
    own = rule.find("skills.review.references.")
    if own > 0:
        rule = "plugins.soleur." + rule[own:]
    print(f"{path}:{line} {rule}")
PY
  then
    refuse semgrep-output
  fi
  mode="wait"
  scanned_tmp="$TMP/scanned.list"
  : >"$scanned_tmp"
  while IFS= read -r row || [ -n "$row" ]; do
    if [ "$row" = "SCANNED" ]; then
      mode="scanned"
      continue
    fi
    if [ "$row" = "FINDINGS" ]; then
      mode="findings"
      continue
    fi
    if [ "$mode" = "scanned" ]; then
      printf '%s\n' "$row" >>"$scanned_tmp"
    elif [ "$mode" = "findings" ] && [ -n "$row" ]; then
      finding_lines+=("$row")
      findings=$((findings + 1))
    fi
  done <"$parsed"
  for src in "${sources[@]}"; do
    grep -Fxq -- "$src" "$scanned_tmp" || unscannable "$src" semgrep-coverage
  done
  if [ "${#unscannable_rows[@]}" -gt 0 ]; then
    refuse
  fi
  scanned_n="$(grep -c . "$scanned_tmp" || true)"
  if [ "$scanned_n" -ne "${#sources[@]}" ]; then
    refuse semgrep-coverage
  fi
fi

if [ "${#shells[@]}" -gt 0 ]; then
  # Per-file bounded scanning (ADR-324 as amended): each classified shell input gets one
  # `timeout -k 5s 30s` run of full analysis behind the host-wide polite lock (lock wait excluded
  # from the bound), with one bounded wait-and-retry on a high-load timeout. No byte-size prefilter
  # and no degraded pass. A run counts as scanned only when its status is 0 or 1, its output is a
  # list of rows for that file that agrees with the status, and no row says ShellCheck stopped at
  # parse. Anything else is unscannable, and one unscannable input refuses. In-file directives are a
  # named residual (ADR-324).
  # `type -P`: an exported shell function must not stand in for a binary.
  POLITE_LIB="$SCRIPT_DIR/../../../scripts/lib/shellcheck-polite.sh"
  if [ -r "$POLITE_LIB" ]; then
    # shellcheck source=/dev/null
    . "$POLITE_LIB"
    shellcheck_polite_build_prefix
  else
    printf 'review-scan-gate: shellcheck-polite.sh unreadable at %s, running unlocked\n' "$POLITE_LIB" >&2
    _SP_POLITE_PREFIX=()
    shellcheck_polite_lock_acquire() { return 0; }
    shellcheck_polite_lock_release() { return 0; }
    # shellcheck disable=SC2329 # invoked via _cleanup when POLITE_LIB is unreadable
    shellcheck_polite_cleanup() { return 0; }
  fi
  TIMEOUT_BIN="$(type -P timeout || type -P gtimeout || true)"
  SHELLCHECK_BIN="$(type -P shellcheck || true)"
  missing=""
  if [ -z "$SHELLCHECK_BIN" ]; then
    missing="shellcheck-binary-missing"
  elif [ -z "$TIMEOUT_BIN" ]; then
    missing="timeout-binary-missing"
  fi
  sh_out="$TMP/sh-one.json"
  SH_BOUND=30  # one literal for the bound and the early-kill test below
  LOAD_WAIT_S="${SOLEUR_SCAN_GATE_LOAD_WAIT_S:-60}"
  if [[ "$LOAD_WAIT_S" =~ ^[0-9]+$ ]]; then
    LOAD_WAIT_S=$(( 10#$LOAD_WAIT_S ))
  else
    LOAD_WAIT_S=60
  fi
  LOAD_POLL_S="${SOLEUR_SCAN_GATE_LOAD_POLL_S:-5}"
  if [[ ! "$LOAD_POLL_S" =~ ^[0-9]+(\.[0-9]+)?$ ]] || [[ ! "$LOAD_POLL_S" =~ [1-9] ]]; then
    LOAD_POLL_S=5
  fi
  sh_parsed="$TMP/sh-parsed.txt"
  for sh_file in "${shells[@]}"; do
    if [ -n "$missing" ]; then
      unscannable "$sh_file" "$missing"
      continue
    fi
    _run_one_shellcheck "$sh_file"
    if [ "$_ONE_KIND" = "timeout" ]; then
      load1="$(_read_load1)"
      ncpu="$(_read_ncpu)"
      if ! _is_high_load "$load1" "$ncpu"; then
        unscannable "$sh_file" timeout "load=${load1}/${ncpu}"
        continue
      fi
      load_dropped=0
      wait_start=$SECONDS
      while [ $((SECONDS - wait_start)) -lt "$LOAD_WAIT_S" ]; do
        rem=$((LOAD_WAIT_S - (SECONDS - wait_start)))
        poll_use="$LOAD_POLL_S"
        if [[ "$poll_use" =~ ^[0-9]+$ ]] && [ "$((10#$poll_use))" -gt "$rem" ]; then
          poll_use="$rem"
        fi
        _sleep_async "$poll_use" || break
        load1="$(_read_load1)"
        ncpu="$(_read_ncpu)"
        if ! _is_high_load "$load1" "$ncpu"; then
          load_dropped=1
          break
        fi
      done
      if [ "$load_dropped" -eq 0 ]; then
        unscannable "$sh_file" timeout-high-load "load=${load1}/${ncpu}"
        continue
      fi
      _run_one_shellcheck "$sh_file"
      if [ "$_ONE_KIND" = "timeout" ]; then
        load1="$(_read_load1)"
        ncpu="$(_read_ncpu)"
        if _is_high_load "$load1" "$ncpu"; then
          unscannable "$sh_file" timeout-high-load "load=${load1}/${ncpu}"
        else
          unscannable "$sh_file" timeout "load=${load1}/${ncpu}"
        fi
        continue
      fi
    fi
    case "$_ONE_KIND" in
      ok) sh_rc="$_ONE_RC" ;;
      lock-timeout) unscannable "$sh_file" lock-timeout; continue ;;
      killed) unscannable "$sh_file" killed; continue ;;
      *) unscannable "$sh_file" "scanner-status-rc$_ONE_RC"; continue ;;
    esac
    "$(type -P python3)" -I - "$sh_out" "$sh_file" "$sh_rc" >"$sh_parsed" 2>/dev/null <<'PY'
import json, sys
PARSE_STOP = {1070, 1071, 1072, 1073, 1088, 1089}
rows = json.load(open(sys.argv[1]))
if not isinstance(rows, list) or bool(rows) != (sys.argv[3] == "1"):
    sys.exit(2)
out, stopped = [], False
for row in rows:
    if type(row["code"]) is not int or type(row["line"]) is not int or row["file"] != sys.argv[2]:
        sys.exit(2)
    stopped = stopped or row["code"] in PARSE_STOP
    out.append(f"{row['file']}:{row['line']} SC{row['code']}")
sys.stdout.write("".join(r + "\n" for r in out))
sys.exit(3 if stopped else 0)
PY
    case "$?" in
      0) scanned=$((scanned + 1)) ;;
      3) unscannable "$sh_file" parse ;;
      *) unscannable "$sh_file" malformed-json; continue ;;
    esac
    while IFS= read -r row; do
      finding_lines+=("$row")
      findings=$((findings + 1))
    done <"$sh_parsed"
  done
  if [ "${#unscannable_rows[@]}" -gt 0 ]; then
    refuse
  fi
  if [ "$scanned" -ne "${#shells[@]}" ]; then
    refuse accounting
  fi
fi

receipt ok
if [ "${#finding_lines[@]}" -gt 0 ]; then
  printf '%s\n' "${finding_lines[@]}"
fi
exit 0
