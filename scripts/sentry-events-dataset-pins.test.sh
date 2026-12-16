#!/usr/bin/env bash
# Static endpoint-bound pins for the Sentry organization /events/ dataset migration (#14247).
#
# A file-wide grep for `dataset=` cannot prove the token belongs to the organization events
# constructor: these scripts also carry project-scoped /events/ readers, comments, and sibling
# curl invocations. Each manifest row below therefore pins an exact endpoint+query fragment (or
# the endpoint-paired curl -G builder shape) in one file from the post-rebase census. The suite
# is a migration regression corpus, not a future-caller lint.
#
# Values are synthesized; this suite reads source text only and never uses the network or a
# credential.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${SENTRY_PINS_ROOT:-$(cd "$HERE/.." && pwd)}"

fails=0
passes=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }

# Instrument self-test (ADR-193): drive both verdict helpers once and refuse to continue unless
# both counters moved. The two calls are undone so they do not count as cases.
p0=$passes; f0=$fails
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail, expected)" 2>/dev/null
if (( passes != p0 + 1 || fails != f0 + 1 )); then
  printf 'FATAL: verdict helpers did not move their counters (passes %d->%d, fails %d->%d)\n' "$p0" "$passes" "$f0" "$fails" >&2
  exit 1
fi
passes=$p0; fails=$f0

# Byte-for-byte copy of the canonical assertion in plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh drift-checks every copy). Guards the scratch root
# before any write lands under it.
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

WORK="$(mktemp -d -t sentry-event-pins.XXXXXXXX)" || { echo "FATAL: no scratch root" >&2; exit 1; }
assert_fixture_dir "$WORK"
readonly WORK
trap 'rm -rf -- "$WORK"' EXIT INT TERM

# Normalize shell line continuations before matching. Several constructors are one logical curl
# command spread over physical lines; matching physical lines would either miss the endpoint or
# detach the dataset argument from it.
logical_lines() {
  awk '
    {
      line=$0
      if (incont) buf=buf " " line; else buf=line
      if (buf ~ /\\[[:space:]]*$/) {
        sub(/\\[[:space:]]*$/, "", buf)
        incont=1
        next
      }
      print buf
      buf=""
      incont=0
    }
    END { if (incont) print buf }
  ' "$1"
}

resolve_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s/%s\n' "$REPO_ROOT" "$1" ;;
  esac
}

count_literal() { # <file> <literal> — occurrence count over logical lines
  local file="$1" needle="$2" lines n
  lines="$(logical_lines "$file")"
  n="$(printf '%s\n' "$lines" | grep -oF -- "$needle" | wc -l | tr -d '[:space:]')"
  printf '%s\n' "${n:-0}"
}

check_direct() { # <file> <needle> <wanted-count> <label> — print errors, rc 1 on mismatch
  local file="$1" needle="$2" want="$3" label="$4" n
  n="$(count_literal "$file" "$needle")"
  if [[ "$n" != "$want" ]]; then
    printf '%s: wanted %s occurrence(s) of exact endpoint fragment %s, found %s\n' "$label" "$want" "$needle" "$n"
    return 1
  fi
  return 0
}

eval_fresh() { # <file> <needle> <want>
  local file="$1" needle="$2" want="$3" errs=0 lines project_lines
  check_direct "$file" "$needle" "$want" "fresh-host-boot-trail org events row" || errs=$((errs + 1))
  lines="$(logical_lines "$file")"
  project_lines="$(printf '%s\n' "$lines" | grep -F "/api/0/projects/\${SENTRY_ORG}/\${SENTRY_PROJECT}/events/" || true)"
  if [[ -z "$project_lines" ]]; then
    printf 'fresh-host-boot-trail project-events negative control: project-scoped fallback endpoint missing\n'
    errs=$((errs + 1))
  elif grep -qF 'dataset=' <<< "$project_lines"; then
    printf 'fresh-host-boot-trail project-events negative control: project-scoped fallback gained dataset=\n'
    errs=$((errs + 1))
  fi
  (( errs == 0 ))
}

eval_rotate() { # <file>
  local file="$1" errs=0 lines org_count project_lines
  lines="$(logical_lines "$file")"
  org_count="$(printf '%s\n' "$lines" | grep -oF "/organizations/\${ORG}/events/?dataset=errors&" | wc -l | tr -d '[:space:]')"
  if [[ "${org_count:-0}" != "2" ]]; then
    printf 'rotate-sentry-actions-ro-token org rows: wanted exactly 2 organization /events/ URLs with dataset=errors, found %s\n' "${org_count:-0}"
    errs=$((errs + 1))
  fi
  project_lines="$(printf '%s\n' "$lines" | grep -F "/projects/\${ORG}/\${PROJECT}/events/?per_page=1" || true)"
  if [[ -z "$project_lines" ]]; then
    printf 'rotate-sentry-actions-ro-token project row: project-scoped /events/ probe missing\n'
    errs=$((errs + 1))
  elif grep -qF 'dataset=' <<< "$project_lines"; then
    printf 'rotate-sentry-actions-ro-token project row: project-scoped /events/ probe gained dataset=\n'
    errs=$((errs + 1))
  fi
  (( errs == 0 ))
}

eval_builder() { # <file> <dataset> — curl -G endpoint-paired --data-urlencode row
  local file="$1" dataset="$2" errs=0 lines endpoint_lines sq dq n
  lines="$(logical_lines "$file")"
  endpoint_lines="$(printf '%s\n' "$lines" | grep -F '/api/0/organizations/' | grep -F '/events/' || true)"
  if [[ -z "$endpoint_lines" ]]; then
    printf '%s: curl -G organization /events/ endpoint constructor missing\n' "$file"
    return 1
  fi
  sq="--data-urlencode 'dataset=${dataset}'"
  dq='--data-urlencode "dataset=DATASET"'
  dq="${dq/DATASET/$dataset}"
  sq_n="$(printf '%s\n' "$endpoint_lines" | grep -oF -- "$sq" | wc -l | tr -d '[:space:]')"
  dq_n="$(printf '%s\n' "$endpoint_lines" | grep -oF -- "$dq" | wc -l | tr -d '[:space:]')"
  n=$(( ${sq_n:-0} + ${dq_n:-0} ))
  if [[ "$n" -ne 1 ]]; then
    printf '%s: endpoint-paired curl -G builder does not carry exactly one --data-urlencode dataset=%s entry\n' "$file" "$dataset"
    errs=$((errs + 1))
  fi
  (( errs == 0 ))
}

eval_sentry_issue() { # <file>
  python3 - "$file" <<'PY'
import sys

path = sys.argv[1]
s = open(path, encoding='utf-8').read()
errs = []
path_literal = 'PATH_PART="/api/0/organizations/${PINNED_ORG}/events/"'
if s.count(path_literal) != 1:
    errs.append(f"wanted exactly one pinned organization-events PATH_PART, found {s.count(path_literal)}")
needle = '--data-urlencode "dataset=errors"'
if s.count(needle) != 1:
    errs.append(f"wanted exactly one dataset=errors QARGS entry, found {s.count(needle)}")
outer = 'if [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then'
first = s.find(outer)
second = s.find(outer, first + len(outer)) if first >= 0 else -1
if second < 0:
    errs.append('could not find the second outer host-events|liveness mode gate')
else:
    inner = s.find('if [[ "$MODE" == "host-events" ]]; then', second)
    qpos = s.find('QARGS=(--data-urlencode', second)
    if qpos < 0 or inner < 0 or not second < qpos < inner:
        errs.append('initial QARGS assignment is not inside the outer mode gate before the inner host-events split')
    else:
        line = s[qpos:s.find('\n', qpos)]
        if line.count(needle) != 1:
            errs.append('dataset=errors is not on the initial shared QARGS assignment feeding both modes')
        if 'dataset=errors' not in line.split('--data-urlencode "project=', 1)[0]:
            errs.append('dataset=errors is not ahead of the project entry on the shared QARGS assignment')
for mode in ('issue)              PATH_PART=', 'latest-event)       PATH_PART=', 'tag-values)         PATH_PART='):
    pos = s.find(mode)
    if pos >= 0:
        line_end = s.find('\n', pos)
        if 'dataset=' in s[pos:line_end]:
            errs.append(f'{mode.split(")", 1)[0]} mode PATH_PART gained dataset=')
if errs:
    print('sentry-issue.sh organization-events builder: ' + '; '.join(errs))
    sys.exit(1)
PY
}

eval_spans() { # <file> <needle> <want>
  local file="$1" needle="$2" want="$3" base errs=0 n
  base="$(basename "$file")"
  check_direct "$file" "$needle" "$want" "$base spans org events row" || errs=$((errs + 1))
  n="$(count_literal "$file" 'is_transaction:true')"
  [[ "$n" == "1" ]] || { printf '%s: wanted exactly one is_transaction:true query term, found %s\n' "$base" "$n"; errs=$((errs + 1)); }
  n="$(count_literal "$file" 'field=title')"
  [[ "$n" == "0" ]] || { printf '%s: retired field=title remains (%s occurrence(s))\n' "$base" "$n"; errs=$((errs + 1)); }
  case "$base" in
    cwv-field-rum-9178.sh)
      check_direct "$file" 'field=transaction&field=timestamp&field=transaction.op' 1 "$base transaction field shape" || errs=$((errs + 1))
      local field
      for field in measurements.lcp measurements.fcp measurements.cls measurements.inp measurements.ttfb; do
        check_direct "$file" "field=${field}" 1 "$base measurement ${field}" || errs=$((errs + 1))
      done
      ;;
    dashboard-cold-tiers-8978.sh)
      check_direct "$file" 'field=transaction&field=timestamp&field=span.duration' 1 "$base transaction/duration field shape" || errs=$((errs + 1))
      n="$(count_literal "$file" 'transaction.duration')"
      [[ "$n" == "0" ]] || { printf '%s: retired transaction.duration remains (%s occurrence(s))\n' "$base" "$n"; errs=$((errs + 1)); }
      ;;
    *)
      printf '%s: unknown spans manifest file\n' "$base"
      errs=$((errs + 1))
      ;;
  esac
  (( errs == 0 ))
}

eval_control() { # <file> <needle> <want> — compliant controls are pinned as-is
  local file="$1" needle="$2" want="$3" base errs=0
  base="$(basename "$file")"
  case "$base" in
    dispatch-recovery-sweeper-11211.sh)
      check_direct "$file" "/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent%20op%3Ainngest-enqueue&start=2026-10-26T00%3A00%3A00&end=\${END_ISO}&dataset=errors" 1 'dispatch-recovery control enqueue URL' || errs=$((errs + 1))
      check_direct "$file" "/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent%20op%3Ainngest-replay-stale&start=2026-10-26T00%3A00%3A00&end=\${END_ISO}&dataset=errors" 1 'dispatch-recovery control stale URL' || errs=$((errs + 1))
      ;;
    *)
      check_direct "$file" "$needle" "$want" "$base control row" || errs=$((errs + 1))
      ;;
  esac
  (( errs == 0 ))
}

eval_row() { # <manifest row>
  local row="$1" type rel needle want file
  IFS='|' read -r type rel needle want <<< "$row"
  file="$(resolve_path "$rel")"
  if [[ ! -f "$file" ]]; then
    printf '%s: file missing\n' "$rel"
    return 1
  fi
  case "$type" in
    fresh) eval_fresh "$file" "$needle" "$want" ;;
    direct) check_direct "$file" "$needle" "$want" "$rel" ;;
    control) eval_control "$file" "$needle" "$want" ;;
    rotate) eval_rotate "$file" ;;
    builder) eval_builder "$file" "$needle" ;;
    sentry) eval_sentry_issue "$file" ;;
    spans) eval_spans "$file" "$needle" "$want" ;;
    *) printf '%s: unknown manifest row type %s\n' "$rel" "$type"; return 1 ;;
  esac
}

em_rows=0
em_failures=0
eval_manifest() { # <manifest-file> — every row is evaluated; no first-hit short circuit
  local row label type0 rel0 _rest0 fails_before
  fails_before=$fails
  em_rows=0
  em_failures=0
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    em_rows=$((em_rows + 1))
    cases=$((cases + 1))
    IFS='|' read -r type0 rel0 _rest0 <<< "$row"
    label="${type0}:${rel0}"
    if eval_row "$row" >"$WORK/row.out" 2>&1; then
      pass "manifest row: $label"
    else
      fail "manifest row: $label"
      sed 's/^/        | /' "$WORK/row.out" >&2
    fi
  done < "$1"
  em_failures=$((fails - fails_before))
}

manifest_rows() {
  cat <<'ROWS'
fresh|apps/web-platform/infra/scripts/fresh-host-boot-trail.sh|/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}|1
sentry|scripts/sentry-issue.sh||
rotate|scripts/rotate-sentry-actions-ro-token.sh||
direct|scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h|1
direct|scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&start=${START}&end=${END}|1
direct|scripts/followthroughs/accounted-beacon-live-6462.sh|/organizations/${ORG}/events/?dataset=errors&query=${enc}&start=${START}&end=${END}|1
builder|scripts/followthroughs/anthropic-admin-key-6297.sh|errors|
direct|scripts/followthroughs/cron-machinery-soak-9272.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${WINDOW_DAYS}d|1
direct|scripts/followthroughs/discord-blog-webhook-fallback.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=30d|1
direct|scripts/followthroughs/egress-enforce-probe-11361.sh|/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}%20stage%3Aegress_enforce_probe|1
builder|scripts/followthroughs/git-data-rehearsal-evidence.sh|errors|
direct|scripts/followthroughs/kb-semantic-oom-soak-13311.sh|/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}|1
direct|scripts/followthroughs/phase3-ga-soak-5274.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&start=${START}&end=${END}|1
direct|scripts/followthroughs/reconcile-ff-only-sentry-4977.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h|1
direct|scripts/followthroughs/workspaces-luks-soak-6604.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${SOAK_DAYS}d|1
direct|scripts/followthroughs/zot-soak-6122.sh|/organizations/${ORG}/events/?dataset=errors&query=${enc}&start=${START}&end=${END}|1
spans|scripts/followthroughs/cwv-field-rum-9178.sh|/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}|1
spans|scripts/followthroughs/dashboard-cold-tiers-8978.sh|/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h|1
control|scripts/followthroughs/dispatch-recovery-sweeper-11211.sh|/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent|2
control|tests/scripts/lib/bastion-host-replace-gate.sh|/organizations/jikigai-eu/events/?query=${enc}&statsPeriod=48h&dataset=errors|1
ROWS
}

check_true() { # <name> <test-command...>
  local name="$1"; shift
  cases=$((cases + 1))
  if "$@"; then
    pass "$name"
  else
    fail "$name"
  fi
}

echo "== sentry organization events dataset pins =="
manifest_rows > "$WORK/manifest.rows"
eval_manifest "$WORK/manifest.rows"

check_true "manifest contains exactly the 20 post-rebase census rows" test "$em_rows" -eq 20

# Ordering/self-test rows: a compliant first row must not let a later noncompliant row escape,
# and the reverse order must evaluate past the first failure too. The checker is driven in a
# subshell so these synthetic verdicts do not enter the real totals.
printf '/organizations/example/events/?dataset=errors&query=x\n' > "$WORK/compliant.sh"
printf '/organizations/example/events/?query=x\n' > "$WORK/noncompliant.sh"
printf 'direct|%s|/organizations/example/events/?dataset=errors&query=x|1\n' "$WORK/compliant.sh" > "$WORK/syn-forward.rows"
printf 'direct|%s|/organizations/example/events/?dataset=errors&query=x|1\n' "$WORK/noncompliant.sh" >> "$WORK/syn-forward.rows"
printf 'direct|%s|/organizations/example/events/?dataset=errors&query=x|1\n' "$WORK/noncompliant.sh" > "$WORK/syn-reverse.rows"
printf 'direct|%s|/organizations/example/events/?dataset=errors&query=x|1\n' "$WORK/compliant.sh" >> "$WORK/syn-reverse.rows"
eval_summary() (
  eval_manifest "$1" >/dev/null 2>&1
  printf '%s %s' "$em_rows" "$em_failures"
)
forward_summary="$(eval_summary "$WORK/syn-forward.rows")"
check_true "compliant-first then noncompliant-second evaluates both rows and reddens" test "$forward_summary" = "2 1"
reverse_summary="$(eval_summary "$WORK/syn-reverse.rows")"
check_true "noncompliant-first then compliant-second evaluates both rows and reddens" test "$reverse_summary" = "2 1"
: > "$WORK/empty.rows"
empty_summary="$(eval_summary "$WORK/empty.rows")"
check_true "empty manifest yields zero rows so the row-count/anti-vacuity floors reject it" test "$empty_summary" = "0 0"

# Builder cardinality self-tests: grep -q can prove presence but not exact occurrence count.
printf '%s\n' 'curl -G --data-urlencode '"'"'dataset=errors'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-compliant.sh"
printf '%s\n' 'curl -G --data-urlencode '"'"'dataset=errors'"'"' --data-urlencode '"'"'dataset=errors'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-duplicate.sh"
check_true "curl -G builder self-test accepts exactly one endpoint-paired dataset entry" eval_builder "$WORK/builder-compliant.sh" errors
eval_builder_rejects() { ! eval_builder "$1" "$2" >/dev/null 2>&1; }
check_true "curl -G builder self-test rejects a duplicated dataset entry" eval_builder_rejects "$WORK/builder-duplicate.sh" errors

# FLOORS AND CONSERVATION (ADR-193): reported with printf + exit, never through the helpers they
# back-stop. MIN_CASES is a literal; raise it in the SAME edit that adds a row.
MIN_CASES=26
if (( cases < MIN_CASES )); then
  printf 'FATAL: only %d cases ran, floor is %d (a gutted manifest reports green)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if (( passes + fails != cases )); then
  printf 'FATAL: conservation broken: passes=%d fails=%d cases=%d (a verdict helper was neutered)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
printf '\nsentry-events-dataset-pins: %d passed, %d failed, cases=%d (floor %d)\n' "$passes" "$fails" "$cases" "$MIN_CASES"
(( fails == 0 ))
