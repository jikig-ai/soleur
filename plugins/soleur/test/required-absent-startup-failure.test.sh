#!/usr/bin/env bash
# Unit suite for plugins/soleur/scripts/required-absent-startup-failure.sh (#13415 retro, proposals 1 and 8).
#
# The probe answers ONE question for the Phase 7 poll at queue-wait expiry: is a base-branch required context absent on the PR
# head while a pull_request / pull_request_target workflow run at that head ended startup_failure and nothing at that head is
# still running? It prints exactly one marker line and exits 0 on every path.
#
# The `gh` on PATH is a FIXTURE: each row's directory holds RAW API JSON pages, and the stub pipes them through real `jq` with
# the argv's own `--jq` expression, one page at a time (page 2 only when `--paginate` is in argv), as the real CLI does. For
# `pr view` it also writes gh's open-PR hint to stderr first, so a read that merges stderr into stdout reds. Any argv shape the
# stub does not know is REFUSED (exit 64, refusal log); any call it cannot match is UNEXPECTED (exit 99, log); every row asserts
# both logs are empty. GH_TOKEN / GH_HOST / GITHUB_TOKEN are unset for each run, so an unmatched read never reaches the API.
#
# Synthesized-only (cq-test-fixtures-synthesized-only): no live gh call, no real PR. Run via:
#   bash plugins/soleur/test/required-absent-startup-failure.test.sh
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
PROBE="$REPO_ROOT/plugins/soleur/scripts/required-absent-startup-failure.sh"
HINT_FILE="$REPO_ROOT/plugins/soleur/test/fixtures/gh-pr-view-hint.txt"
[[ -s "$HINT_FILE" ]] || { printf 'FATAL: missing %s\n' "$HINT_FILE" >&2; exit 2; }

PASS=0; FAIL=0
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

# fail() positive control: a counter that cannot move makes every row vacuous. Reported via printf+exit, never pass/fail.
_fail0=$FAIL
fail "positive control (expected, unwound)" >/dev/null
if [[ "$FAIL" -ne $((_fail0 + 1)) ]]; then printf 'FATAL: fail() did not increment FAIL\n' >&2; exit 1; fi
FAIL=$_fail0

SUITE_TMP="$(mktemp -d "$TMPDIR/required-absent-sf.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
case "$SUITE_TMP" in /?*/?*) : ;; *) printf 'FATAL: suite temp %s is not an absolute nested path\n' "$SUITE_TMP" >&2; exit 2 ;; esac
trap 'rm -rf "$SUITE_TMP"' EXIT
BIN="$SUITE_TMP/bin"
mkdir -p "$BIN"

# The fixture gh. $FX is the row's directory; $HINT_FILE the shared gh 2.106.0 hint block.
cat > "$BIN/gh" <<'GHSTUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FX/calls"
refuse()     { printf 'REFUSED argv: %s\n' "$*" >> "$FX/refused"; echo "fixture gh: refused argv shape" >&2; exit 64; }
unexpected() { printf 'UNEXPECTED gh call: %s\n' "$*" >> "$FX/unexpected"; echo "UNEXPECTED gh call: $*" >&2; exit 99; }
# serve <kind> <jq-expr> <paginate 0|1>: page 1, then page 2 when paginated, each through real jq; then a scripted failure.
serve() {
  local kind="$1" expr="$2" pg="$3" f
  for f in "$FX/$kind.1.json" "$FX/$kind.2.json"; do
    [[ -f "$f" ]] || continue
    [[ "$f" == *.2.json && "$pg" != 1 ]] && continue
    jq -r "$expr" < "$f" || exit 1
  done
  if [[ -e "$FX/fail.$kind" ]]; then echo "gh: HTTP 502 from fixture ($kind)" >&2; exit 1; fi
  return 0
}
sha="$(cat "$FX/sha")"
case "${1:-} ${2:-}" in
  "api graphql")
    # The --event merge_group entry read: the exact argv shape the probe sends, the query naming the entry head, and the row's PR.
    [[ "$#" -eq 12 && "$3" == -F && "$4" == "owner={owner}" && "$5" == -F && "$6" == "name={repo}" && "$7" == -F && "$8" == number=* \
       && "$9" == -f && "${10}" == query=* && "${11}" == --jq ]] || refuse "$@"
    [[ "${10}" == *mergeQueueEntry*headCommit*oid* ]] || refuse "$@"
    [[ "$8" == "number=$(cat "$FX/pr")" ]] || unexpected "$@"
    serve entry "${12}" 0 ;;
  "pr view")
    [[ "$#" -eq 7 && "$4" == --json && "$5" == headRefOid && "$6" == --jq ]] || refuse "$@"
    [[ "$3" == "$(cat "$FX/pr")" ]] || unexpected "$@"
    cat "$HINT_FILE" >&2
    serve pr "$7" 0 ;;
  "api "*)
    shift; pg=0
    if [[ "${1:-}" == --paginate ]]; then pg=1; shift; fi
    [[ "$#" -eq 3 && "$2" == --jq ]] || refuse api "$@"
    case "$1" in
      "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100")       serve check-runs "$3" "$pg" ;;
      "repos/{owner}/{repo}/commits/$sha/status?per_page=100")           serve status "$3" "$pg" ;;
      "repos/{owner}/{repo}/actions/runs?head_sha=$sha&per_page=100")    serve runs "$3" "$pg" ;;
      *) unexpected api "$@" ;;
    esac ;;
  *) unexpected "$@" ;;
esac
GHSTUB
chmod +x "$BIN/gh"

SHA=0123456789abcdef0123456789abcdef01234567
ESHA=fedcba9876543210fedcba9876543210fedcba98
M=SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE
CLA=.github/workflows/cla.yml
CLAE=.github/workflows/cla-evidence.yml
CI=.github/workflows/ci.yml

# ── fixture builders (each writes into $FX) ─────────────────────────────────────────────────────────────────────────────
fx_new() {
  FX="$(mktemp -d "$SUITE_TMP/row.XXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
  printf '4387\n' > "$FX/pr"; printf '%s\n' "$SHA" > "$FX/sha"
  jq -n --arg s "$SHA" '{headRefOid: $s}' > "$FX/pr.1.json"
  fx_entry "$SHA"
  fx_checks 1; fx_status 1; fx_runs 1
}
# fx_entry <oid|null> — the GraphQL mergeQueueEntry page (null: the PR is not in the queue).
fx_entry() {
  if [[ "$1" == null ]]; then jq -n '{data: {repository: {pullRequest: {mergeQueueEntry: null}}}}' > "$FX/entry.1.json"
  else jq -n --arg o "$1" '{data: {repository: {pullRequest: {mergeQueueEntry: {state: "AWAITING_CHECKS", headCommit: {oid: $o}}}}}}' > "$FX/entry.1.json"; fi
}
# fx_mg — a merge_group-mode row: the queue entry's head ($ESHA) differs from the PR head ($SHA), and every commit read is served
# at the entry head only (a probe that reads headRefOid in this mode asks for $SHA's check-runs and hits an unexpected call).
fx_mg() { fx_new; printf '%s\n' "$ESHA" > "$FX/sha"; fx_entry "$ESHA"; }
# run_mg <label> <want-line> <want-calls> <required context>... — run_probe with `--event merge_group <pr>` leading the argv.
run_mg() { local l="$1" w="$2" c="$3"; shift 3; RAW_ARGV=1 run_probe "$l" "$w" "$c" --event merge_group "$(cat "$FX/pr")" "$@"; }
# fx_checks <page> <name>... — a check-runs page; fx_status <page> <context>... — a combined-status page.
fx_checks() { local p="$1"; shift; jq -n '{total_count: ($ARGS.positional | length), check_runs: [$ARGS.positional[] | {name: ., status: "completed", conclusion: "success"}]}' --args "$@" > "$FX/check-runs.$p.json"; }
fx_status() { local p="$1"; shift; jq -n '{state: "success", statuses: [$ARGS.positional[] | {context: ., state: "success"}]}' --args "$@" > "$FX/status.$p.json"; }
# fx_runs <page> "<event>|<status>|<conclusion>|<path>[|<id>]"... — an actions/runs page (an empty conclusion is JSON null, as the API
# sends for a run that has not completed). The run id defaults to page*1000 + position, so listing order is creation order; a row
# that gives ids lists them newest first, as the API does.
fx_runs() {
  local p="$1"; shift
  jq -n --argjson pg "$p" '{total_count: ($ARGS.positional | length), workflow_runs: [$ARGS.positional | to_entries[] | (.key as $k | .value | split("|") | {id: ((.[4] // "") | if . == "" then $pg * 1000 + $k else tonumber end), event: .[0], status: .[1], conclusion: (if .[2] == "" then null else .[2] end), path: .[3], head_sha: "x"})]}' --args "$@" > "$FX/runs.$p.json"
}
# The U1 shape: test reported, both CLA workflows ended startup_failure on pull_request_target, ci.yml succeeded.
fx_u1() {
  fx_new
  fx_checks 1 test
  fx_runs 1 "pull_request_target|completed|startup_failure|$CLA" "pull_request_target|completed|startup_failure|$CLAE" "pull_request|completed|success|$CI"
}

# run_probe <label> <want-line> <want-calls> <required context>... — runs the probe once in the row's $FX and asserts: rc 0, exactly one stdout
# line equal to <want-line>, empty stderr, no refused/unexpected gh call, and exactly <want-calls> gh calls.
run_probe() {
  local label="$1" want="$2" want_calls="$3"; shift 3
  local out="$FX/out" err="$FX/err" rc n line calls
  # The PR argument is the row's own ($FX/pr) unless RAW_ARGV=1, where the args are the probe's whole argv (the usage rows).
  [[ "${RAW_ARGV:-0}" == 1 ]] || set -- "$(cat "$FX/pr")" "$@"
  env -u GH_TOKEN -u GH_HOST -u GITHUB_TOKEN PATH="$BIN:$PATH" FX="$FX" HINT_FILE="$HINT_FILE" bash "$PROBE" "$@" >"$out" 2>"$err"; rc=$?
  n="$(grep -c '' "$out" || true)"
  line="$(head -n 1 "$out")"
  if [[ "$rc" -eq 0 ]]; then pass "[$label] exit 0"; else fail "[$label] exit $rc (want 0)"; fi
  if [[ "$n" -eq 1 ]]; then pass "[$label] exactly one stdout line"; else fail "[$label] $n stdout lines (want 1): $(tr '\n' '|' < "$out" | cut -c1-300)"; fi
  if [[ "$line" == "$want" ]]; then pass "[$label] line is: ${want:0:160}"; else fail "[$label] line mismatch
      want: $want
      got:  $line"; fi
  if [[ -s "$err" ]]; then fail "[$label] stderr not empty: $(head -c 200 "$err" | tr '\n' '|')"; else pass "[$label] stderr empty"; fi
  if [[ -s "$FX/refused" || -s "$FX/unexpected" ]]; then
    fail "[$label] gh stub refused/unmatched a call: $(cat "$FX/refused" "$FX/unexpected" 2>/dev/null | head -2 | tr '\n' '|')"
  else
    pass "[$label] every gh call matched a fixture arm"
  fi
  calls=0; [[ -f "$FX/calls" ]] && calls="$(grep -c '' "$FX/calls" || true)"
  if [[ "$calls" -eq "$want_calls" ]]; then pass "[$label] gh called ${calls}x"; else fail "[$label] gh called ${calls}x, want $want_calls"; fi
}

echo "=== required-absent-startup-failure.sh ==="
if [[ ! -f "$PROBE" ]]; then
  fail "probe script missing: $PROBE"
fi

# run_probe self-test: a deliberately wrong want-line must raise FAIL by exactly 1 (the line assertion is live), then the counters
# are unwound. Reported via printf+exit on failure, like the fail() control above.
fx_u1
_p0=$PASS; _f0=$FAIL
run_probe "self-test (expected, unwound)" "$M state=none pr=0 sha=wrong reason=wrong event=pull_request ctx=- wf=-" 4 cla-check cla-evidence test >/dev/null
if [[ "$FAIL" -ne $((_f0 + 1)) ]]; then printf 'FATAL: run_probe did not fail exactly once on a wrong want-line (FAIL %s -> %s)\n' "$_f0" "$FAIL" >&2; exit 1; fi
PASS=$_p0; FAIL=$_f0
pass "[run_probe-self-test] a wrong want-line fails exactly one assertion"
# Second arm: the right line with a wrong call count must also fail exactly once (the call-count assertion is live).
fx_u1
_p0=$PASS; _f0=$FAIL
run_probe "self-test calls (expected, unwound)" "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check, cla-evidence wf=$CLA, $CLAE" 3 cla-check cla-evidence test >/dev/null
if [[ "$FAIL" -ne $((_f0 + 1)) ]]; then printf 'FATAL: run_probe did not fail exactly once on a wrong call count (FAIL %s -> %s)\n' "$_f0" "$FAIL" >&2; exit 1; fi
PASS=$_p0; FAIL=$_f0
pass "[run_probe-self-test] a wrong call count fails exactly one assertion"

# U1 — two required CLA contexts absent, both CLA workflows ended startup_failure on pull_request_target, nothing running.
fx_u1
run_probe "U1-cla-pair-absent-startup-failure-hits" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check, cla-evidence wf=$CLA, $CLAE" 4 cla-check cla-evidence test

# U2 — cla-check is reported as a commit STATUS, not a check run: only cla-evidence is absent.
fx_u1; fx_status 1 cla-check
run_probe "U2-a-status-context-counts-as-present" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-evidence wf=$CLA, $CLAE" 4 cla-check cla-evidence test

# U3 — second member: the first required context is present, the second absent.
fx_u1
run_probe "U3-the-second-member-is-checked" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check wf=$CLA, $CLAE" 4 test cla-check

# U4 — an absent required context with no startup_failure run: none.
fx_new; fx_checks 1 test; fx_runs 1 "pull_request|completed|success|$CI" "pull_request_target|completed|failure|$CLA"
run_probe "U4-absent-without-startup-failure-is-none" \
  "$M state=none pr=4387 sha=$SHA reason=no-startup-failure event=pull_request ctx=cla-check wf=-" 4 test cla-check

# U5 — a startup_failure run but every required context is present: none.
fx_u1; fx_checks 1 test cla-check cla-evidence
run_probe "U5-every-context-present-is-none" \
  "$M state=none pr=4387 sha=$SHA reason=all-present event=pull_request ctx=- wf=-" 4 cla-check cla-evidence test

# U6 — U1 plus one run still in flight (any non-completed status): none, for each status the API uses.
for st in in_progress queued waiting requested pending; do
  fx_u1
  fx_runs 1 "pull_request_target|completed|startup_failure|$CLA" "pull_request_target|completed|startup_failure|$CLAE" "push|$st||$CI"
  run_probe "U6-a-run-$st-is-none" \
    "$M state=none pr=4387 sha=$SHA reason=run-in-flight event=pull_request ctx=cla-check, cla-evidence wf=-" 4 cla-check cla-evidence test
done

# U7 — each read failing in turn. The failing read first prints its (hit-shaped) page, then exits non-zero: a probe that ignores
# the rc and parses stdout lands on `hit` here and reds. Every error is state=error, exit 0, never hit.
for k in pr check-runs status runs; do
  fx_u1; : > "$FX/fail.$k"
  case "$k" in
    pr) want="$M state=error pr=4387 sha=unknown reason=pr-view event=pull_request ctx=- wf=-"; calls=1 ;;
    check-runs) want="$M state=error pr=4387 sha=$SHA reason=check-runs event=pull_request ctx=- wf=-"; calls=2 ;;
    status) want="$M state=error pr=4387 sha=$SHA reason=status event=pull_request ctx=- wf=-"; calls=3 ;;
    runs) want="$M state=error pr=4387 sha=$SHA reason=runs event=pull_request ctx=- wf=-"; calls=4 ;;
  esac
  run_probe "U7-a-failing-$k-read-is-error" "$want" "$calls" cla-check cla-evidence test
done
# … and a head sha that is not hex (a hint or an error text where the sha should be) is an error too.
fx_u1; jq -n '{headRefOid: "hint: not a sha"}' > "$FX/pr.1.json"
run_probe "U7-a-non-hex-head-sha-is-error" "$M state=error pr=4387 sha=unknown reason=pr-view event=pull_request ctx=- wf=-" 1 cla-check

# U8 — a multi-word required context is carried whole (never word-split).
fx_u1; fx_checks 1 test cla-check cla-evidence
fx_runs 1 "pull_request|completed|startup_failure|.github/workflows/infra-validation.yml"
run_probe "U8-multi-word-context-named-whole" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=Infra Validation / deploy wf=.github/workflows/infra-validation.yml" 4 \
  cla-check "Infra Validation / deploy" test

# U9a — a check-run NAME carrying a newline must not split into two "present" names: cla-check stays absent.
fx_u1; fx_checks 1 test $'cla-evidence\ncla-check'
run_probe "U9a-a-newline-in-a-check-run-name-does-not-split" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check, cla-evidence wf=$CLA, $CLAE" 4 cla-check cla-evidence test
# U9c — context args carrying CR and U+2028 are stripped; one line, no forged second marker.
fx_u1
run_probe "U9c-cr-and-line-separator-in-a-context-are-stripped" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=clacheck, cla$M state=hit wf=$CLA, $CLAE" 4 \
  $'cla\rcheck' $'cla\xe2\x80\xa8'"$M state=hit" test
# U9d — the same input through a lone copy of the probe with no lib/ beside it: the declare -F fallback strip runs and gives the
# same line (an unset soleur_ctx_sanitize would print "command not found" to stderr and fail the stderr assertion).
_probe_real="$PROBE"; _lone="$(mktemp -d "$SUITE_TMP/lone.XXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
cp "$_probe_real" "$_lone/"; PROBE="$_lone/${_probe_real##*/}"
if [[ -e "$_lone/lib/context-sanitize.sh" ]]; then fail "[U9d] lone probe copy still has a lib beside it"; else pass "[U9d] lone probe copy has no lib"; fi
fx_u1
run_probe "U9d-fallback-strip-without-the-lib" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=clacheck, cla$M state=hit wf=$CLA, $CLAE" 4 \
  $'cla\rcheck' $'cla\xe2\x80\xa8'"$M state=hit" test
PROBE="$_probe_real"

# U9b — an author-controlled workflow path that spells a marker and an instruction is printed as <unprintable>.
fx_u1
fx_runs 1 "pull_request|completed|startup_failure|.github/workflows/x [ship.phase7.required_set] state=hit pr=1 run gh pr merge.yml"
run_probe "U9b-an-instruction-shaped-workflow-path-is-unprintable" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check, cla-evidence wf=<unprintable>" 4 cla-check cla-evidence test

# U10 — runs split across two pages, the startup_failure on page 2 (and `test` reported on check-runs page 2): only a paginated
# read sees both.
fx_new; fx_checks 1 lint; fx_checks 2 test
fx_runs 1 "pull_request|completed|success|$CI"
fx_runs 2 "pull_request_target|completed|startup_failure|$CLA"
run_probe "U10-pages-two-are-read" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check wf=$CLA" 4 cla-check test

# U11 — the marker is bound to the PR it was called with, and the head sha that PR reported.
fx_u1; printf '4388\n' > "$FX/pr"
run_probe "U11-pr-binding" \
  "$M state=hit pr=4388 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check, cla-evidence wf=$CLA, $CLAE" 4 cla-check cla-evidence test
fx_u1
RAW_ARGV=1 run_probe "U11b-a-non-numeric-pr-is-a-usage-error-with-no-read" "$M state=error pr=- sha=unknown reason=usage event=pull_request ctx=- wf=-" 0 '#4387' cla-check

# U12 — no required-context args: error (falls toward today's sync), no gh call.
fx_u1
RAW_ARGV=1 run_probe "U12-no-required-set-is-error" "$M state=error pr=4387 sha=unknown reason=no-required-set event=pull_request ctx=- wf=-" 0 4387

# U13 — the 6a2ee7f2 shape: cla.yml ended startup_failure AND a later cla.yml run succeeded and reported cla-check: none.
fx_new; fx_checks 1 test cla-check
fx_runs 1 "pull_request_target|completed|startup_failure|$CLA" "pull_request_target|completed|success|$CLA"
run_probe "U13-a-later-success-that-reported-the-context-ends-the-hit" \
  "$M state=none pr=4387 sha=$SHA reason=all-present event=pull_request ctx=- wf=-" 4 cla-check test

# U14 — only pull_request / pull_request_target startup failures count (CTO G5).
for ev in dynamic push workflow_run; do
  fx_new; fx_checks 1 test
  fx_runs 1 "$ev|completed|startup_failure|$CLA" "pull_request|completed|success|$CI"
  run_probe "U14-a-$ev-startup-failure-does-not-count" \
    "$M state=none pr=4387 sha=$SHA reason=no-startup-failure event=pull_request ctx=cla-check wf=-" 4 cla-check test
done

# U15 — duplicate startup_failure paths are named once (a re-run at the same head).
fx_u1
fx_runs 1 "pull_request_target|completed|startup_failure|$CLA" "pull_request_target|completed|startup_failure|$CLA"
run_probe "U15-a-repeated-path-is-named-once" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check wf=$CLA" 4 cla-check test

# U17 — only the LATEST pull_request / pull_request_target run of a workflow path counts (ordered by run id, never by listing order):
# a later run of the same path that did not end startup_failure supersedes the earlier startup_failure.
fx_new; fx_checks 1 test
fx_runs 1 "pull_request_target|completed|success|$CLA|102" "pull_request_target|completed|startup_failure|$CLA|101"
run_probe "U17a-a-later-success-supersedes-the-startup-failure" \
  "$M state=none pr=4387 sha=$SHA reason=no-startup-failure event=pull_request ctx=cla-check wf=-" 4 cla-check test
fx_new; fx_checks 1 test
fx_runs 1 "pull_request_target|completed|startup_failure|$CLA|101" "pull_request_target|completed|success|$CLA|102"
run_probe "U17b-superseded-in-oldest-first-listing-order-too" \
  "$M state=none pr=4387 sha=$SHA reason=no-startup-failure event=pull_request ctx=cla-check wf=-" 4 cla-check test
fx_new; fx_checks 1 test
fx_runs 1 "pull_request_target|completed|startup_failure|$CLA|102" "pull_request_target|completed|success|$CLA|101" \
  "pull_request_target|completed|startup_failure|$CLAE|103"
run_probe "U17c-a-later-startup-failure-after-a-success-counts" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-check wf=$CLA, $CLAE" 4 cla-check test

# U18 — a required context whose name starts with `-` is a context, never a jq option (a `-e` would otherwise vanish into jq's argv).
fx_u1
run_probe "U18-a-dash-led-context-is-named" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=-e, --arg wf=$CLA, $CLAE" 4 -e --arg test

# U19 — the status read is paginated too: the required context reported only on status page 2 is present.
fx_u1; fx_status 2 cla-check
run_probe "U19-status-page-two-is-read" \
  "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=cla-evidence wf=$CLA, $CLAE" 4 cla-check cla-evidence test

# U20 — zero runs at the head and an absent context: none (nothing failed at startup).
fx_new; fx_checks 1 test
run_probe "U20-no-runs-at-all-is-none" \
  "$M state=none pr=4387 sha=$SHA reason=no-startup-failure event=pull_request ctx=cla-check wf=-" 4 cla-check test

# U21 — default mode: a merge_group startup_failure does not count (only pull_request / pull_request_target do), and no entry read.
fx_new; fx_checks 1 test
fx_runs 1 "merge_group|completed|startup_failure|$CLA" "pull_request|completed|success|$CI"
run_probe "U21-default-mode-ignores-a-merge-group-startup-failure" \
  "$M state=none pr=4387 sha=$SHA reason=no-startup-failure event=pull_request ctx=cla-check wf=-" 4 cla-check test

# ── --event merge_group mode (#13614 item 3): the queue entry's head, merge_group runs only ─────────────────────────────────────
# MG1 — a merge_group startup_failure at the ENTRY head with a required context absent: hit, bound to the entry head (not headRefOid).
fx_mg; fx_checks 1 test
fx_runs 1 "merge_group|completed|startup_failure|$CLA" "merge_group|completed|success|$CI"
run_mg "MG1-entry-head-merge-group-startup-failure-hits" \
  "$M state=hit pr=4387 sha=$ESHA reason=startup-failure event=merge_group ctx=cla-check wf=$CLA" 4 cla-check test
# MG2 — the same failure on a pull_request (and pull_request_target) run, in merge_group mode: none.
fx_mg; fx_checks 1 test
fx_runs 1 "pull_request|completed|startup_failure|$CLA" "pull_request_target|completed|startup_failure|$CLAE"
run_mg "MG2-a-pull-request-startup-failure-does-not-count-in-merge-group-mode" \
  "$M state=none pr=4387 sha=$ESHA reason=no-startup-failure event=merge_group ctx=cla-check wf=-" 4 cla-check test
# MG3 — a later merge_group run of the same path supersedes the startup_failure: none.
fx_mg; fx_checks 1 test
fx_runs 1 "merge_group|completed|success|$CLA|202" "merge_group|completed|startup_failure|$CLA|201"
run_mg "MG3-a-later-merge-group-run-supersedes" \
  "$M state=none pr=4387 sha=$ESHA reason=no-startup-failure event=merge_group ctx=cla-check wf=-" 4 cla-check test
# MG4 — a run still in flight at the entry head: none reason=run-in-flight.
fx_mg; fx_checks 1 test
fx_runs 1 "merge_group|completed|startup_failure|$CLA" "merge_group|in_progress||$CI"
run_mg "MG4-a-run-in-flight-is-none" \
  "$M state=none pr=4387 sha=$ESHA reason=run-in-flight event=merge_group ctx=cla-check wf=-" 4 cla-check test
# MG5 — two paths: the first path's latest merge_group run is green, the second's ended startup_failure: hit naming the second.
fx_mg; fx_checks 1 test
fx_runs 1 "merge_group|completed|success|$CI|302" "merge_group|completed|startup_failure|$CI|301" \
  "merge_group|completed|startup_failure|$CLA|303"
run_mg "MG5-second-path-startup-failure-hits" \
  "$M state=hit pr=4387 sha=$ESHA reason=startup-failure event=merge_group ctx=cla-check wf=$CLA" 4 cla-check test
# MG6 — the PR is not in the queue: none reason=not-queued, nothing else read.
fx_mg; fx_entry null
run_mg "MG6-not-queued-is-none" "$M state=none pr=4387 sha=unknown reason=not-queued event=merge_group ctx=- wf=-" 1 cla-check test
# MG7 — a failed entry read is an error, never not-queued (a failed read read as "not queued" is the #13693 class). The failing read
# prints a not-queued page first, then exits non-zero.
fx_mg; fx_entry null; : > "$FX/fail.entry"
run_mg "MG7-a-failed-entry-read-is-error" "$M state=error pr=4387 sha=unknown reason=entry event=merge_group ctx=- wf=-" 1 cla-check test
# MG8 — unparseable entry answers are errors too: no pullRequest object, no mergeQueueEntry key, a non-hex head oid.
fx_mg; jq -n '{data: {repository: {pullRequest: null}}}' > "$FX/entry.1.json"
run_mg "MG8a-a-null-pull-request-is-error" "$M state=error pr=4387 sha=unknown reason=entry event=merge_group ctx=- wf=-" 1 cla-check test
fx_mg; jq -n '{data: {repository: {pullRequest: {}}}}' > "$FX/entry.1.json"
run_mg "MG8b-a-missing-entry-field-is-error" "$M state=error pr=4387 sha=unknown reason=entry event=merge_group ctx=- wf=-" 1 cla-check test
fx_mg; fx_entry "hint: not a sha"
run_mg "MG8c-a-non-hex-entry-head-is-error" "$M state=error pr=4387 sha=unknown reason=entry event=merge_group ctx=- wf=-" 1 cla-check test
# MG9 — an --event value other than merge_group (or none at all) is a usage error with no read.
fx_mg
RAW_ARGV=1 run_probe "MG9a-an-unknown-event-is-a-usage-error" "$M state=error pr=- sha=unknown reason=usage event=- ctx=- wf=-" 0 --event push 4387 cla-check
fx_mg
RAW_ARGV=1 run_probe "MG9b-a-bare-event-flag-is-a-usage-error" "$M state=error pr=- sha=unknown reason=usage event=- ctx=- wf=-" 0 --event
# MG9c (#13709 review) — --event after the first position is a usage error with no read, never a context named "--event".
fx_mg
RAW_ARGV=1 run_probe "MG9c-a-late-event-flag-is-a-usage-error" "$M state=error pr=- sha=unknown reason=usage event=- ctx=- wf=-" 0 4387 cla-check --event merge_group
# MG9d (#13709 fix round 1) — every argument is scanned: a repeated leading --event, and an --event=<x> spelling anywhere, are
# usage errors with event=- and no read (before the fix the repeat read as event=merge_group with the second flag as the PR).
fx_mg
RAW_ARGV=1 run_probe "MG9d-a-repeated-leading-event-flag-is-a-usage-error" "$M state=error pr=- sha=unknown reason=usage event=- ctx=- wf=-" 0 --event merge_group --event merge_group 4387 cla-check
fx_mg
RAW_ARGV=1 run_probe "MG9e-an-event-equals-spelling-is-a-usage-error" "$M state=error pr=- sha=unknown reason=usage event=- ctx=- wf=-" 0 4387 cla-check --event=merge_group

# U16 — ctx is capped at 200 bytes, cut on a character boundary (multi-byte names).
fx_u1
args=(); for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do args+=("ctx-éééé-$n"); done
env -u GH_TOKEN -u GH_HOST -u GITHUB_TOKEN PATH="$BIN:$PATH" FX="$FX" HINT_FILE="$HINT_FILE" bash "$PROBE" 4387 "${args[@]}" >"$FX/out" 2>"$FX/err"; rc=$?
line="$(head -n 1 "$FX/out")"; ctx="${line#* ctx=}"; ctx="${ctx% wf=*}"
bytes="$(printf '%s' "$ctx" | LC_ALL=C wc -c | tr -d ' ')"
if [[ "$rc" -eq 0 && "$line" == "$M state=hit pr=4387 sha=$SHA reason=startup-failure event=pull_request ctx=ctx-éééé-1, "* && "$bytes" -le 200 && "$bytes" -ge 150 ]] \
   && printf '%s' "$ctx" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then
  pass "[U16-ctx-capped-on-a-character-boundary] ctx is $bytes bytes of valid UTF-8"
else
  fail "[U16-ctx-capped-on-a-character-boundary] rc=$rc bytes=$bytes line=${line:0:300}"
fi

# --help names the marker, exits 0 and reads nothing.
fx_u1
env -u GH_TOKEN -u GH_HOST -u GITHUB_TOKEN PATH="$BIN:$PATH" FX="$FX" HINT_FILE="$HINT_FILE" bash "$PROBE" --help >"$FX/out" 2>"$FX/err"; rc=$?
if [[ "$rc" -eq 0 ]] && grep -qF "$M state=<hit|none|error> pr=<N|-> " "$FX/out" && [[ ! -e "$FX/calls" ]]; then
  pass "[help] --help names the marker (pr=<N|-> as the header), exits 0, no gh call"
else
  fail "[help] rc=$rc out=$(head -c 200 "$FX/out" | tr '\n' '|') calls=$(cat "$FX/calls" 2>/dev/null | head -1)"
fi

# Stub fidelity control: the fixture gh refuses an unknown argv shape and logs an unmatched call (so "no refusal" above means
# something).
fx_u1
rc=0; env -u GH_TOKEN PATH="$BIN:$PATH" FX="$FX" HINT_FILE="$HINT_FILE" gh pr view 4387 --json headRefOid >/dev/null 2>&1 || rc=$?
rc2=0; env -u GH_TOKEN PATH="$BIN:$PATH" FX="$FX" HINT_FILE="$HINT_FILE" gh api "repos/{owner}/{repo}/pulls/4387" --jq . >/dev/null 2>&1 || rc2=$?
if [[ "$rc" -eq 64 && -s "$FX/refused" && "$rc2" -eq 99 && -s "$FX/unexpected" ]]; then
  pass "[stub-control] a wrong argv shape is refused (64) and an unknown read is unexpected (99), both logged"
else
  fail "[stub-control] rc=$rc refused=$(cat "$FX/refused" 2>/dev/null) rc2=$rc2 unexpected=$(cat "$FX/unexpected" 2>/dev/null)"
fi

echo
echo "required-absent-startup-failure: $PASS pass, $FAIL fail"
# Anti-vacuity floor: every row is a fixed assertion list, so the verdict count is deterministic. Reported directly, never
# through pass/fail (the machinery it backstops). Ratchet the literal up when rows are added; never down.
MIN_VERDICTS=312
if (( PASS + FAIL < MIN_VERDICTS )); then
  printf '  FATAL: anti-vacuity: only %s verdicts; the floor is %s (fix the dispatch, do not lower it).\n' "$((PASS + FAIL))" "$MIN_VERDICTS" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
