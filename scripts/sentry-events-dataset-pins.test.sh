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

# Compare the fixed manifest census with the affected-runner edge census. The three meta entries
# are intentional: the suite itself, the scanner implementation, and the declarations file.
parity_exact_files() { # <manifest-file> <test-affected-paths.sh>
  python3 - "$1" "$2" <<'PY'
import sys

manifest_path, edge_path = sys.argv[1:3]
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

in_array = False
edges = []
for raw in open(edge_path, encoding="utf-8"):
    line = raw.strip()
    if line == "AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=(":
        in_array = True
        continue
    if in_array and line == ")":
        break
    if in_array and line.startswith('"') and line.endswith('"'):
        edges.append(line[1:-1])

errors = []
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
parity_mismatches() { ! parity_exact_files "$@" >/dev/null 2>&1; }

echo "== sentry organization events dataset pins =="
manifest_rows > "$WORK/manifest.rows"
eval_manifest "$WORK/manifest.rows"

check_true "manifest contains exactly the 20 post-rebase census rows" test "$em_rows" -eq 20
check_true "manifest subjects and affected-runner edges are in exact parity" parity_exact_files "$WORK/manifest.rows" "$REPO_ROOT/scripts/lib/test-affected-paths.sh"
check_true "a scanner traceback or crash is never accepted as a mutation rejection" scanner_crash_is_not_a_rejection

# Ordering/self-test rows: a compliant first row must not let a later noncompliant row escape,
# and the reverse order must evaluate past the first failure too. The checker is driven in a
# subshell so these synthetic verdicts do not enter the real totals.
cat > "$WORK/compliant.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --config - "$URL"
EOF
cat > "$WORK/noncompliant.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?query=x"
curl --config - "$URL"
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
curl --config - "$URL"
EOF
check_true "a compliant trailing comment cannot satisfy a reverted executable constructor" scan_rejects direct "$WORK/direct-comment-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-separator-comment-copy.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x"
curl --config - "$URL";# URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
EOF
check_true "a compliant comment after a shell separator cannot satisfy the constructor pin" scan_rejects direct "$WORK/direct-separator-comment-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-inert-copy.sh" <<'EOF'
INERT="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x"
curl --config - "$URL"
EOF
check_true "an orphaned compliant assignment cannot satisfy the executable constructor pin" scan_rejects direct "$WORK/direct-inert-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-heredoc-copy.sh" <<'EOF'
cat <<'TXT'
curl "https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
TXT
URL="https://sentry.io/api/0/organizations/example/events/?dataset=spans&query=x"
curl --config - "$URL"
EOF
check_true "a compliant here-doc copy cannot satisfy the executable constructor pin" scan_rejects direct "$WORK/direct-heredoc-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-conflicting-duplicate.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x&dataset=discover"
curl --config - "$URL"
EOF
check_true "a direct constructor rejects a conflicting duplicate dataset key" scan_rejects direct "$WORK/direct-conflicting-duplicate.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-echo-copy.sh" <<'EOF'
echo 'curl "https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"'
EOF
check_true "a compliant string inside echo cannot pose as a curl constructor" scan_rejects direct "$WORK/direct-echo-copy.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
URL="${URL/dataset=errors&/}"
curl --config - "$URL"
EOF
check_true "reassigning the producer variable before curl reddens even when source text remains" scan_rejects direct "$WORK/direct-producer-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-printf-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
printf -v URL '%s' "${URL/dataset=errors&/}"
curl --config - "$URL"
EOF
check_true "printf -v reassignment of the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-printf-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-array-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
URL[0]="${URL/dataset=errors&/}"
curl --config - "$URL"
EOF
check_true "array-element reassignment of the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-array-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-read-strip.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
read -r URL <<<"${URL/dataset=errors&/}"
curl --config - "$URL"
EOF
check_true "read reassignment of the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-read-strip.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-producer-unset.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
unset URL
curl --config - "$URL"
EOF
check_true "unsetting the producer variable before curl reddens" scan_rejects direct "$WORK/direct-producer-unset.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-consumer-before-assignment.sh" <<'EOF'
curl --config - "$URL"
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
EOF
check_true "a consumer before the assignment cannot bind the producer backwards in time" scan_rejects direct "$WORK/direct-consumer-before-assignment.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cat > "$WORK/direct-header-reference.sh" <<'EOF'
URL="https://sentry.io/api/0/organizations/example/events/?dataset=errors&query=x"
curl --config - -H "X-Endpoint:$URL"
EOF
check_true "a producer reference inside a header value cannot pose as the curl URL operand" scan_rejects direct "$WORK/direct-header-reference.sh" '/organizations/example/events/?dataset=errors&query=x' 1

cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-rebound.sh"
python3 - "$WORK/cwv-query-rebound.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "QUERY='transaction:/dashboard is_transaction:true (transaction.op:pageload OR transaction.op:navigation)'\n"
s = s.replace(needle, needle + "QUERY='transaction:/other'\n", 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects rebinding QUERY before the shared QUERY_ENC derivation" scan_rejects spans "$WORK/cwv-query-rebound.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-printf-rebound.sh"
python3 - "$WORK/cwv-query-printf-rebound.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = "QUERY='transaction:/dashboard is_transaction:true (transaction.op:pageload OR transaction.op:navigation)'\n"
s = s.replace(needle, needle + 'printf -v QUERY "%s" "transaction:/other"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects printf -v overwrite of QUERY before the QUERY_ENC derivation" scan_rejects spans "$WORK/cwv-query-printf-rebound.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-enc-mutated.sh"
python3 - "$WORK/cwv-query-enc-mutated.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'QUERY_ENC=$(printf \'%s\' "$QUERY" | jq -sRr @uri)\n'
s = s.replace(needle, needle + 'QUERY_ENC="${QUERY_ENC//%20/}"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects mutating QUERY_ENC before the organization events constructor" scan_rejects spans "$WORK/cwv-query-enc-mutated.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

cp "$REPO_ROOT/scripts/followthroughs/cwv-field-rum-9178.sh" "$WORK/cwv-query-enc-array-mutated.sh"
python3 - "$WORK/cwv-query-enc-array-mutated.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'QUERY_ENC=$(printf \'%s\' "$QUERY" | jq -sRr @uri)\n'
s = s.replace(needle, needle + 'QUERY_ENC[0]="${QUERY_ENC//%20/}"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
# shellcheck disable=SC2016 # the needle is literal shell source text; its expansions must not expand here
check_true "spans rejects array-element overwrite of QUERY_ENC before the organization events constructor" scan_rejects spans "$WORK/cwv-query-enc-array-mutated.sh" '/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}' 1

# Builder cardinality and transport self-tests: grep -q can prove presence but not exact
# occurrence count, and --data-urlencode becomes query text only under curl -G.
printf '%s\n' 'curl -G --data-urlencode '"'"'dataset=errors'"'"' "https://sentry.io/api/0/organizations/acme/events/"' > "$WORK/builder-compliant.sh"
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

# Fixed-member and negative-control self-tests against mutated copies. These copies stay under
# the guarded scratch root; production files are never mutated by the suite.
cp "$REPO_ROOT/scripts/followthroughs/dispatch-recovery-sweeper-11211.sh" "$WORK/dispatch-producer-strip.sh"
python3 - "$WORK/dispatch-producer-strip.sh" <<'PY'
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
check_true "dispatch rejects stripping dataset from a producer before the read_sentry consumer" scan_rejects control "$WORK/dispatch-producer-strip.sh" '/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent' 2

cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-duplicate-probe.sh"
python3 - "$WORK/rotate-duplicate-probe.sh" <<'PY'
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
check_true "rotate rejects duplicating one organization probe over the distinct second probe" scan_rejects rotate "$WORK/rotate-duplicate-probe.sh"

cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-unused-probes.sh"
python3 - "$WORK/rotate-unused-probes.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('for u in "${probes[@]}"; do', 'for u in "${unused_probes[@]}"; do', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects probe URLs that are not iterated by the probe loop" scan_rejects rotate "$WORK/rotate-unused-probes.sh"

cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-no-readonly.sh"
python3 - "$WORK/rotate-no-readonly.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes\n', '', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "rotate rejects dropping the readonly seal over the probe table" scan_rejects rotate "$WORK/rotate-no-readonly.sh"

cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-after-seal-probes.sh"
python3 - "$WORK/rotate-after-seal-probes.sh" <<'PY'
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
check_true "rotate rejects a probes reassignment after the readonly seal" scan_rejects rotate "$WORK/rotate-after-seal-probes.sh"

cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-after-seal-element.sh"
python3 - "$WORK/rotate-after-seal-element.sh" <<'PY'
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
check_true "rotate rejects an array-element overwrite after the readonly seal" scan_rejects rotate "$WORK/rotate-after-seal-element.sh"

cp "$REPO_ROOT/scripts/rotate-sentry-actions-ro-token.sh" "$WORK/rotate-inert-probe-text.sh"
python3 - "$WORK/rotate-inert-probe-text.sh" <<'PY'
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
check_true "rotate rejects compliant probe text outside the probes array while the array rows are empty" scan_rejects rotate "$WORK/rotate-inert-probe-text.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-no-g.sh"
python3 - "$WORK/sentry-no-g.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' --max-time 30 -G -o ', ' --max-time 30 -o ', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects removing -G from the QARGS curl invocation" scan_rejects sentry "$WORK/sentry-no-g.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-negative-dataset.sh"
python3 - "$WORK/sentry-negative-dataset.sh" <<'PY'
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
check_true "sentry-issue rejects dataset on a non-events mode even when spacing changes" scan_rejects sentry "$WORK/sentry-negative-dataset.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-negative-missing.sh"
python3 - "$WORK/sentry-negative-missing.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  issue)              PATH_PART="/api/0/organizations/${ORG}/issues/${ISSUE_ID}/" ;;', '', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects deletion of a negative mode control" scan_rejects sentry "$WORK/sentry-negative-missing.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-reset.sh"
python3 - "$WORK/sentry-qargs-reset.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  QARGS=()\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects resetting QARGS after the initial dataset binding" scan_rejects sentry "$WORK/sentry-qargs-reset.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-printf-overwrite.sh"
python3 - "$WORK/sentry-qargs-printf-overwrite.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  printf -v QARGS "%s" "--data-urlencode project=x"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects printf -v overwrite of QARGS before curl" scan_rejects sentry "$WORK/sentry-qargs-printf-overwrite.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-qargs-element-overwrite.sh"
python3 - "$WORK/sentry-qargs-element-overwrite.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  QARGS[0]="--data-urlencode project=x"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects array-element overwrite of the dataset-bearing QARGS entry" scan_rejects sentry "$WORK/sentry-qargs-element-overwrite.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-path-part-rewrite.sh"
python3 - "$WORK/sentry-path-part-rewrite.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'esac\nif [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then\n  URL="https://${PINNED_HOST}${PATH_PART}"\n'
s = s.replace(needle, 'esac\nprintf -v PATH_PART "%s" "/api/0/projects/${ORG}/${PROJECT}/events/"\nif [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then\n  URL="https://${PINNED_HOST}${PATH_PART}"\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects overwriting PATH_PART before URL construction" scan_rejects sentry "$WORK/sentry-path-part-rewrite.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-url-pregate-rewrite.sh"
python3 - "$WORK/sentry-url-pregate-rewrite.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
needle = 'fi\n\n# ── the organization-events modes (#7481) ──────────────────────────────────────────────────\n'
s = s.replace(needle, 'fi\nprintf -v URL "%s" "https://example.invalid/api/0/organizations/jikigai-eu/events/?dataset=errors"\n\n# ── the organization-events modes (#7481) ──────────────────────────────────────────────────\n', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects rewriting URL after host selection before the organization-events gate" scan_rejects sentry "$WORK/sentry-url-pregate-rewrite.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-url-late-rewrite.sh"
python3 - "$WORK/sentry-url-late-rewrite.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  URL="https://example.invalid/api/0/organizations/jikigai-eu/events/?dataset=errors"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects rewriting URL inside the organization-events construction window" scan_rejects sentry "$WORK/sentry-url-late-rewrite.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-url-printf-rewrite.sh"
python3 - "$WORK/sentry-url-printf-rewrite.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace('  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', '  printf -v URL "%s" "https://example.invalid/api/0/organizations/jikigai-eu/events/?dataset=errors"\n  _body_f="$(mktemp -t sentry-disc.XXXXXXXX.json)"', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects printf -v rewriting URL inside the organization-events construction window" scan_rejects sentry "$WORK/sentry-url-printf-rewrite.sh"

cp "$REPO_ROOT/scripts/sentry-issue.sh" "$WORK/sentry-explicit-post.sh"
python3 - "$WORK/sentry-explicit-post.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace(' --max-time 30 -G -o ', ' --max-time 30 -G -X POST -o ', 1)
open(p, "w", encoding="utf-8").write(s)
PY
check_true "sentry-issue rejects an explicit POST override on the data-urlencode curl invocation" scan_rejects sentry "$WORK/sentry-explicit-post.sh"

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

# FLOORS AND CONSERVATION (ADR-193): reported with printf + exit, never through the helpers they
# back-stop. MIN_CASES is a literal; raise it in the SAME edit that adds a row.
MIN_CASES=71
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
