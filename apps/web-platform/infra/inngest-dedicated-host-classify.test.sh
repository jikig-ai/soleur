#!/usr/bin/env bash
# inngest-dedicated-host-classify.test.sh (#7674) — unit tests for the pure classifier that
# gives SOLEUR_INNGEST_SERVER_PROBE its first consumer.
#
# WHY THIS SUITE EXISTS. The marker had been emitted hourly and read by NOTHING: measured
# 2026-08-25, the dedicated host had been `server_active=inactive` for 5.4 days on a single
# unchanged boot_id, and every one of those rows also carried `cutover_flag=rolled-back` — the
# cause, sitting in the same line as the symptom, for 130 consecutive hours. A dead dedicated
# host was invisible by construction because nothing read the row.
#
# The classifier is extracted (rather than inlined in the workflow) for the reason
# inngest-liveness-classify.sh was: a verdict that cannot be driven RED is not a verdict.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SUT="$REPO_ROOT/scripts/inngest-dedicated-host-classify.sh"
WF="$REPO_ROOT/.github/workflows/scheduled-inngest-health.yml"

# Tempfile ownership (ADR-129): this suite allocates scratch via mktemp, so it must register a
# single owning trap — otherwise nothing removes them if the script dies mid-run. An earlier
# revision used SCRATCH+=() copied from the sibling suite WITHOUT this infrastructure, i.e. it
# recorded paths into an array nothing ever read. lint-trap-tempfile-ownership.py caught it.
SCRATCH=()
scratch_cleanup() { [[ ${#SCRATCH[@]} -gt 0 ]] && rm -rf "${SCRATCH[@]}" 2>/dev/null || true; }
trap scratch_cleanup EXIT

PASS=0; FAIL=0
assert() {
  local desc="$1" cond="$2"
  if eval "$cond"; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc"; echo "    cond: $cond"; FAIL=$((FAIL + 1)); fi
}

# SELF-TEST of the assertion helper. A neutered `assert` reports every row below as a PASS and
# the pass COUNT is not a tell, because PASS increments on the same branch either way.
_ST_P=$PASS; _ST_F=$FAIL
assert "self-test: a FALSE condition fails (expected FAIL below)" "false"
if [[ "$FAIL" -ne $((_ST_F + 1)) || "$PASS" -ne "$_ST_P" ]]; then
  echo "  FATAL: assert() does not fail on a false condition — every row in this suite is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (assert self-test OK — deliberate FAIL above is expected and subtracted)"

echo "== SUT presence =="
assert "classifier exists" "[[ -f '$SUT' ]]"
# shellcheck source=/dev/null
. "$SUT"
assert "classify_dedicated_host() is defined after sourcing" "declare -F classify_dedicated_host >/dev/null"

# --- (a) THE DECISION TABLE ------------------------------------------------------------------
EV=0
c_case() { # $1 desc, $2 rowcount-or-sentinel, $3 server_active, $4 http_code, $5 cutover_flag, $6 expected
  local got; got="$(classify_dedicated_host "$2" "$3" "$4" "$5")"
  EV=$((EV + 1))
  assert "classify: $1 -> $6" "[[ '$got' == '$6' ]]"
}

c_case "serving host is healthy"                    "1" "active"   "200" "done"         "healthy"
# The brake case — TODAY's measured state. It must name the flag, not report health, and not
# be confused with an unexplained stop: the remediations are completely different.
c_case "inactive under a standing rollback brake"   "1" "inactive" "000" "rolled-back"  "stopped-by-brake"
c_case "inactive under an in-flight rollback"       "1" "inactive" "000" "rollback"     "stopped-by-brake"
# Unexplained stop: the flag does NOT explain it, so this is a genuine unknown.
c_case "inactive with no brake is not-serving"      "1" "inactive" "000" "done"         "not-serving"
c_case "inactive while armed is not-serving"        "1" "inactive" "000" "armed"        "not-serving"
c_case "failed unit with no brake is not-serving"   "1" "failed"   "000" "unset"        "not-serving"
# A brake flag must NOT launder a host that is actually serving into a non-healthy verdict,
# and must not launder a 500 into health either.
c_case "active but non-200 is not-serving"          "1" "active"   "500" "done"         "not-serving"
# ABSENCE IS NEVER HEALTH. This is the probe_unavailable discipline the sibling classifier
# exists to enforce: a missing signal must not read as a working one.
c_case "no probe row at all is probe-unavailable"   "0" "" "" ""                        "probe-unavailable"
c_case "an unreadable query is probe-unavailable"   "__UNREADABLE__" "" "" ""           "probe-unavailable"
c_case "a non-decimal rowcount is probe-unavailable" "n/a" "active" "200" "done"        "probe-unavailable"
c_case "rows present but fields empty is probe-unavailable" "1" "" "" ""                "probe-unavailable"
# #13534 AWAITING-RESUME. After a host replace the new generation inherits INNGEST_CUTOVER_FLIP=done
# from Doppler without its root-disk done-owner marker, so inngest-server-flip-guard refuses every
# start (server_active=activating). The verdict names that state ONLY on a 5th argument of exactly
# `seen` — op=resume writes `flushed`, so recommending it without proof the guard is the cause NOW
# could push a host crash-looping for another reason down a state-changing path.
c5_case() { # $1 desc, $2 rows, $3 server_active, $4 http_code, $5 cutover_flag, $6 owner_evidence, $7 expected
  local got; got="$(classify_dedicated_host "$2" "$3" "$4" "$5" "$6")"
  EV=$((EV + 1))
  assert "classify5: $1 -> $7 (got '$got')" "[[ '$got' == '$7' ]]"
}
c5_case "#13534 activating + done + guard evidence seen is awaiting-resume" "1" "activating" "000" "done" "seen"   "awaiting-resume"
c5_case "#13534 activating + done + EMPTY evidence stays not-serving"      "1" "activating" "000" "done" ""       "not-serving"
c5_case "#13534 activating + done + evidence none stays not-serving"       "1" "activating" "000" "done" "none"   "not-serving"
c5_case "#13534 activating + done + evidence unread stays not-serving"     "1" "activating" "000" "done" "unread" "not-serving"
c5_case "#13534 inactive (not activating) + done + seen stays not-serving" "1" "inactive"   "000" "done" "seen"   "not-serving"
c5_case "#13534 a brake flag still wins over seen"                         "1" "activating" "000" "rolled-back" "seen" "stopped-by-brake"
c5_case "#13534 a serving host stays healthy whatever the evidence"        "1" "active"     "200" "done" "seen"   "healthy"
c5_case "#13534 activating + armed + seen stays not-serving (flag must be done)" "1" "activating" "000" "armed" "seen" "not-serving"
# The feeder's REAL call shape: exactly FOUR arguments (scripts/inngest-probe-heartbeat-feeder.sh).
# c5_case always passes a 5th, so this row is written outside it (kills `${5-seen}` / `$# < 5` mutants).
GOT4="$(classify_dedicated_host 1 activating 000 done)"
EV=$((EV + 1))
assert "#13534 a 4-argument call (the feeder's shape) on activating+done is not-serving (got '$GOT4')" \
  "[[ '$GOT4' == 'not-serving' ]]"
assert "classifier scenarios actually dispatched (>=20)" "[[ '$EV' -ge 20 ]]"
# DIRECT EXECUTION (#13534, the plan's discoverability_test): executed, the script prints the verdict.
DIRECT_OUT="$(bash "$SUT" 1 activating 000 done seen 2>&1)"; DIRECT_RC=$?
assert "#13534 direct execution prints awaiting-resume and exits 0 (got '$DIRECT_OUT', rc $DIRECT_RC)" \
  "[[ '$DIRECT_OUT' == 'awaiting-resume' && '$DIRECT_RC' -eq 0 ]]"
DIRECT4_OUT="$(bash "$SUT" 1 activating 000 done 2>&1)"
assert "#13534 direct execution with 4 arguments prints not-serving (got '$DIRECT4_OUT')" \
  "[[ '$DIRECT4_OUT' == 'not-serving' ]]"
# Fewer than four operands is a usage error (rc 2, usage on stderr, nothing on stdout) — never the
# `probe-unavailable` verdict an empty call would otherwise print.
DIRECT0_OUT="$(bash "$SUT" 2>/dev/null)"; DIRECT0_RC=$?
# shellcheck disable=SC2034  # read inside the assert eval string below
DIRECT0_ERR="$(bash "$SUT" 2>&1 >/dev/null)"
DIRECT3_OUT="$(bash "$SUT" 1 activating 000 2>/dev/null)"; DIRECT3_RC=$?
assert "#13534 direct execution with 0 or 3 operands exits 2 with usage on stderr and no verdict (got rc $DIRECT0_RC/'$DIRECT0_OUT', rc $DIRECT3_RC/'$DIRECT3_OUT')" \
  "[[ '$DIRECT0_RC' -eq 2 && -z '$DIRECT0_OUT' && '$DIRECT3_RC' -eq 2 && -z '$DIRECT3_OUT' ]] && grep -qF 'usage: ' <<<\"\$DIRECT0_ERR\" && grep -qF 'rows server_active http_code cutover_flag [owner_evidence seen|none|unread]' <<<\"\$DIRECT0_ERR\""
# SOURCING IS INERT. The heartbeat feeder sources this file and fails closed on a non-zero `source`
# (`if ! source "$_ic_lib" || …`). A `[[ … ]] && { … }` tail would return 1 when sourced and stop the
# heartbeat. Sourced from a `set -e` script whose OWN "$@" is non-empty, it must return 0, print
# nothing, and still define the function.
SRC_PROBE="$(mktemp)"; SCRATCH+=("$SRC_PROBE")
printf '#!/usr/bin/env bash\nset -e\nsource %q\necho "src_rc=$?"\ndeclare -F classify_dedicated_host >/dev/null && echo defined\n' "$SUT" > "$SRC_PROBE"
SRC_OUT="$(bash "$SRC_PROBE" 1 activating 000 done seen 2>&1)"; SRC_RC=$?
assert "#13534 sourcing under set -e with non-empty \"\$@\" returns 0, prints nothing, defines the fn (got rc $SRC_RC, '$(tr '\n' '|' <<<"$SRC_OUT")')" \
  "[[ '$SRC_RC' -eq 0 && \"\$SRC_OUT\" == \$'src_rc=0\ndefined' ]]"

# HARNESS CANARY. A c_case that stopped comparing against the real function would report every
# row above as a PASS; prove it can FAIL, then subtract.
_C_P=$PASS; _C_F=$FAIL
c_case "harness canary: a deliberately wrong expectation MUST fail (expected FAIL below)" \
  "1" "active" "200" "done" "not-serving"
if [[ "$FAIL" -ne $((_C_F + 1)) || "$PASS" -ne "$_C_P" ]]; then
  echo "  FATAL: c_case does not compare against classify_dedicated_host — every row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (c_case harness canary OK — deliberate FAIL above is expected and subtracted)"
# c5_case gets its own canary: it is a separate helper and could stop comparing on its own.
_C5_P=$PASS; _C5_F=$FAIL
c5_case "harness canary: a deliberately wrong expectation MUST fail (expected FAIL below)" \
  "1" "activating" "000" "done" "seen" "not-serving"
if [[ "$FAIL" -ne $((_C5_F + 1)) || "$PASS" -ne "$_C5_P" ]]; then
  echo "  FATAL: c5_case does not compare against classify_dedicated_host — every 5-argument row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (c5_case harness canary OK — deliberate FAIL above is expected and subtracted)"

# --- (b) THE NO-RESTART CONTRACT, STRUCTURALLY ------------------------------------------------
# The workflow auto-dispatches restart-inngest-server.yml, which is LB-routed to the WEB host.
# A dedicated-host verdict reaching that dispatch would fight the standing brake every 15
# minutes with a restart aimed at the wrong host that cannot fix the condition.
#
# This is asserted the strongest available way: the dispatch condition is an allowlist of two
# liveness modes, and NO dedicated-host verdict token appears anywhere in it. That is stronger
# than "the arm sets no failure_mode", because it holds even if a future edit wires one.
DISPATCH_IF=$(grep -n "if: (steps.effmode.outputs.failure_mode == 'inngest_down'" "$WF" | sed -n '1p') || true
assert "the restart dispatch condition still exists (non-vacuity for the rows below)" \
  "[[ -n '$DISPATCH_IF' ]]"
# `healthy` is deliberately NOT in this list: it is not a dedicated-host-specific token and it
# is a SUBSTRING of the legitimate liveness mode `inngest_unhealthy`, so asserting on it would
# match the real dispatch condition and fail for a reason that has nothing to do with this arm.
# That is the bare-token trap (cq-assert-anchor-not-bare-token) — the tokens below are all
# hyphenated verdicts that no liveness mode can contain.
for v in stopped-by-brake not-serving probe-unavailable awaiting-resume dedicated_host DEDICATED; do
  assert "restart dispatch cannot see the '$v' verdict" \
    "! grep -qE \"^ *if: .*failure_mode == '[^']*${v}\" '$WF'"
done
# CORRECTED (#7674 review): this asserted on `DEDICATED_VERDICT`, which appears ZERO times in the
# workflow — the arm's variable is `VERDICT`. It could never fail. Assert the real property: the
# arm's $GITHUB_OUTPUT block writes exactly verdict/detail/flag and never failure_mode.
ARM_OUT=$(awk '/^      - name: Dedicated inngest host probe consumer/,/^      - name: Note the known brake/' "$WF" | grep -cE '^ *echo "failure_mode=') || true
assert "#7674 the arm never writes failure_mode (it could then reach the restart dispatch)" \
  "[[ '$ARM_OUT' -eq 0 ]]"
# The restart dispatch must not be wired to the arm's OUTPUT either — the five rows below only
# cover `failure_mode == '<token>'`, but `steps.dedicated.outputs.verdict == '<token>'` is the
# natural way someone would wire this arm in, and it was uncovered.
# The natural way to wire this arm into the restart path is `steps.dedicated.outputs.verdict`,
# which the five failure_mode rows above cannot see. Assert the dispatch condition never mentions
# the arm at all — the strongest available form, and it covers any verdict token.
DISPATCH_LINE=$(grep -nF "if: (steps.effmode.outputs.failure_mode == 'inngest_down'" "$WF" | sed -n '1p' | cut -d: -f1) || true
assert "#7674 the restart dispatch condition was located (non-vacuity for the row below)" \
  "[[ -n '$DISPATCH_LINE' ]]"
DISPATCH_TXT=$(sed -n "${DISPATCH_LINE}p" "$WF" 2>/dev/null) || true
assert "#7674 the restart dispatch never reads the dedicated arm (any verdict token)" \
  "! grep -qF 'steps.dedicated' <<<\"\$DISPATCH_TXT\""

# --- (c) ASSEMBLY: the arm is wired, isolates the host, and carries the cause ------------------
assert "the workflow sources the classifier (no inlined second copy)" \
  "grep -qF 'scripts/inngest-dedicated-host-classify.sh' '$WF'"
assert "the workflow reads SOLEUR_INNGEST_SERVER_PROBE (the marker gains a consumer)" \
  "grep -qF 'SOLEUR_INNGEST_SERVER_PROBE' '$WF'"
# HOST ISOLATION. inngest-server-probe.sh is the SHARED renderer for the dedicated host AND
# web-1, and vector.toml states all hosts multiplex into ONE Logs source with host_name the
# sole discriminator. web-1 legitimately reports cutover_flag=unknown; counting its rows as the
# dedicated host's would make this arm report health for the wrong machine.
# Anchored on the FULL conjunction as one string: `grep -qF 'host_name'` passed on the four
# COMMENT occurrences alone, so deleting the only line that isolates would have stayed green.
assert "the arm isolates on BOTH identity fields (anchored on the conjunction, not a bare token)" \
  "grep -qF 'select(.host == env.DEDICATED_HOST and .host_name == env.DEDICATED_HOST_NAME)' '$WF'"
# #6616 is OPEN — "host_name telemetry is lying": a web host has been observed self-labelling
# with the dedicated node's sed-rendered literal. host_name ALONE would let that web host's rows
# be read as this host's state, and the arm auto-CLOSES its issue on a `healthy` verdict — so the
# collision would silently resolve a dedicated-host alarm from the wrong machine's telemetry.
assert '#6616 the arm ALSO isolates on the unforgeable host field (host_name alone can lie)' \
  "grep -qE '^ *DEDICATED_HOST: soleur-inngest\$' '$WF' && grep -qF '.host == env.DEDICATED_HOST' '$WF'"
# `raw` is DOUBLE-ENCODED in ClickHouse: a "host_name":"..." literal matched against the outer
# row matches NOTHING, EVER. The arm must decode before it matches or it reads 0 rows forever
# and reports probe-unavailable permanently.
# `fromjson` also appears in the comments, so the bare form could not fail. Anchor on the -R
# call shape, which a comment does not produce. #8846: the shape now opens with the shared
# probe-row def (scripts/lib/inngest-probe-row.sh), prefixed to the same program.
# shellcheck disable=SC2016,SC2034  # a literal shape, read inside the assert eval string below
JQ_SHAPE='jq -R -r "${INNGEST_PROBE_ROW_JQ:?}"'"'"' fromjson? | .raw? | fromjson?'
assert "the arm decodes with jq -R + the shared def + double fromjson? (one bad line must not lose the rest)" \
  "grep -qF -- \"\$JQ_SHAPE\" '$WF'"
assert "the arm carries cutover_flag into its alert (the cause travels with the alarm)" \
  "grep -qF 'cutover_flag' '$WF'"
assert "the arm has its own issue class, distinct from [ci/inngest-down]" \
  "grep -qF 'ci/inngest-dedicated-host' '$WF'"
assert "the arm does not pollute the [ci/inngest-down] age gate" \
  "! grep -qE 'ci/inngest-dedicated-host.*age|agegate.*dedicated' '$WF'"
# --- (d) THE CONSUMER'S OWN OBSERVABILITY (#7674 review) --------------------------------------
# Every verdict branch keys on an OUTPUT of the probe step. A crashed step writes no outputs, so
# without a branch keyed on its OUTCOME a broken reader is indistinguishable from a healthy host —
# the defect this whole PR exists to fix, one level up.
assert "#7674 a crashed consumer is detected via steps.dedicated.OUTCOME, not its outputs" \
  "grep -qF \"steps.dedicated.outcome != 'success'\" '$WF'"
# Every consumer branch must be reachable on a failing run. A step `if:` with no status function is
# implicitly ANDed with success(), which would skip the branch on 100% of the runs it exists for.
DED_IFS=$(grep -cE "^ *if: always\(\) && steps\.dedicated\." "$WF") || true
assert "#7674 every dedicated-host consumer branch carries always() (>=4, got $DED_IFS)" \
  "[[ '$DED_IFS' -ge 4 ]]"
# operator-digest harvests ONLY action-required. The ci/inngest-* labels are not harvested, so a
# genuine fault without this label is detected and then discarded into a log nobody reads.
assert "#7674 genuine faults carry action-required (operator-digest harvests only that label)" \
  "grep -qF 'label action-required' '$WF'"
assert "#7674 genuine faults are p1-high, not p2-medium" \
  "grep -qF 'label priority/p1-high' '$WF'"
# The KNOWN brake must NOT share the issue channel: ~96 comments/day for ~3 months, and closing the
# issue makes the next tick file a new one. It gets the run log instead.
assert "#7674 the known brake is excluded from the issue channel (run-log only)" \
  "grep -qF \"steps.dedicated.outputs.verdict != 'stopped-by-brake'\" '$WF'"
assert "#7674 the arm emits an ::error:: annotation on a genuine fault (run-log legibility)" \
  "grep -qE '::error::#7674 dedicated inngest host verdict=' '$WF'"
# One malformed warehouse line must not lose every valid row after it.
assert "#7674 the arm decodes with jq -R (a stream-parse abort would read as 'host silent')" \
  "grep -qF 'jq -R -r' '$WF'"

assert "the three BETTERSTACK_QUERY_* secrets are wired into the workflow" \
  "grep -qF 'BETTERSTACK_QUERY_HOST' '$WF' && grep -qF 'BETTERSTACK_QUERY_USERNAME' '$WF' && grep -qF 'BETTERSTACK_QUERY_PASSWORD' '$WF'"

# --- (e) THE ARM, EXECUTED (#7674 review) -----------------------------------------------------
# Everything above this point asserts TEXT. A test-design pass drove 13 mutations against those
# assertions and 11 SURVIVED — including severing the classifier from its only caller
# (`VERDICT="healthy"`), making the whole step dead (`if: false`), and pointing the query at a
# marker that does not exist. All three left the suite fully green, because "the token appears in
# the file" is not "the code does the thing" — and the long rationale comments this PR adds are
# themselves matchable text, so the prose explaining an assertion was satisfying it.
#
# So: extract the arm's `run:` body and RUN it against stubbed rows, asserting the verdict it
# actually writes to $GITHUB_OUTPUT. This is behaviour, not spelling.
ARM_BODY="$(mktemp)"; SCRATCH+=("$ARM_BODY")
# The range's LAST line is the next step's `- name: Note the known brake (…)` header. Kept in the
# body it is a shell syntax error, so every execution exited 2 after writing its outputs — harmless
# while nothing read the exit code, fatal now that #8846 asserts on it. The second awk stops at it.
awk '/^      - name: Dedicated inngest host probe consumer/,/^      - name: Note the known brake/' "$WF" \
  | awk '/^        run: \|$/{g=1; next} g && /^      - name: /{exit} g' | sed 's/^          //' > "$ARM_BODY"
ARM_N=$(wc -l < "$ARM_BODY" | tr -d '[:space:]')
assert "#7674 the arm's run body extracted non-vacuously (>20 lines, got $ARM_N)" "[[ '$ARM_N' -gt 20 ]]"

PROBE_ROW_LIB_SRC="$REPO_ROOT/scripts/lib/inngest-probe-row.sh"
BS_EMITTER_LIB_SRC="$REPO_ROOT/scripts/lib/bs-emitter-row.sh"
# #13534: the step's own env pins, re-exported by hand below (the arm body runs `set -u`). Read
# from the workflow so a changed pin cannot drift from what the stubs accept.
step_env() { # $1 = env key inside the dedicated step
  awk -v k="$1" '/^        id: dedicated$/{f=1; next} f && /^      - /{exit} f && $1 == k":" {print $2; exit}' "$WF" | tr -d "'\""
}
OWNER_WINDOW_PIN="$(step_env OWNER_WINDOW)"; OWNER_LIMIT_PIN="$(step_env OWNER_LIMIT)"
assert "#13534 the dedicated step pins OWNER_WINDOW: 30m and OWNER_LIMIT: 500 (got '${OWNER_WINDOW_PIN:-<none>}'/'${OWNER_LIMIT_PIN:-<none>}')" \
  "[[ '$OWNER_WINDOW_PIN' == '30m' && '$OWNER_LIMIT_PIN' == '500' ]]"
GH_REPO_FX="example-org/example-repo"

# STRICT STUBS (#13534 T-D2). Both refuse argv they do not model (exit 64 + a line in REFUSALS), and
# the suite asserts REFUSALS is empty: a step that drops a modeled flag (`--status waiting`,
# `--workflow cutover-inngest.yml`, `--branch main`, `--event workflow_dispatch`, `--since "$OWNER_WINDOW"`, `--limit "$OWNER_LIMIT"`) reddens.
REFUSALS="$(mktemp)"; SCRATCH+=("$REFUSALS")
STUB_DIR="$(mktemp -d)"; SCRATCH+=("$STUB_DIR")
# The reader stub ROUTES on --grep: the probe read gets $STUB_PROBE_ROWS, the flip-guard read gets
# $STUB_GUARD_ROWS and then exits $STUB_GUARD_RC (a BLOCK-then-exit-1 fixture gives the rc check
# weight: a mutant that ignores the rc would read `seen`). Rows are served oldest-first, as the real
# reader returns them.
cat > "$STUB_DIR/betterstack-query.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_ARGV"
refuse() { printf 'reader: unmodeled argv: %s\n' "$*" >> "$STUB_REFUSALS"; exit 64; }
[[ $# -eq 6 && "$1" == --since && "$3" == --grep && "$5" == --limit ]] || refuse "$@"
case "$4" in
  SOLEUR_INNGEST_SERVER_PROBE)
    [[ "$2" == 3h && "$6" == 500 ]] || refuse "$@"
    cat "$STUB_PROBE_ROWS" ;;
  inngest-server-flip-guard)
    [[ "$2" == "$STUB_OWNER_WINDOW" && "$6" == "$STUB_OWNER_LIMIT" ]] || refuse "$@"
    cat "$STUB_GUARD_ROWS"
    if [[ "${STUB_GUARD_RC:-0}" != 0 ]]; then echo "HTTP 503: stubbed guard read failure" >&2; fi
    exit "${STUB_GUARD_RC:-0}" ;;
  *) refuse "$@" ;;
esac
STUB
# The gh stub models exactly the waiting-run lookup (live-captured 2026-12-07: a JSON array, newest
# first, exactly the requested keys — url and displayTitle — `[]` when nothing waits) and the issue-filer shapes the
# executed filer bodies use (issue edit included: the filer refreshes an open issue's body; issue reopen: it reopens a
# recently closed one). `issue list` serves the open OR closed issues of $STUB_GH_ISSUES under the asked
# label and applies --jq the way gh does, so a label-only dedupe really does see a sibling issue.
mkdir -p "$STUB_DIR/bin"
cat > "$STUB_DIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_GH_ARGV"
refuse() { printf 'gh: unmodeled argv: %s\n' "$*" >> "$STUB_REFUSALS"; exit 64; }
if [[ "$*" == "run list --repo $STUB_GH_REPO --workflow cutover-inngest.yml --branch main --event workflow_dispatch --status waiting --limit 10 --json url,displayTitle" ]]; then
  if [[ "${STUB_GH_RUNS_RC:-0}" != 0 ]]; then echo "HTTP 502: stubbed failure" >&2; exit "$STUB_GH_RUNS_RC"; fi
  cat "$STUB_GH_RUNS"; exit 0
fi
verb="${1:-} ${2:-}"
case "$verb" in
  "label create") exit 0 ;;
  "issue list")
    shift 2; repo=""; label=""; state=""; json=""; q=""
    while [[ $# -gt 0 ]]; do
      [[ $# -ge 2 ]] || refuse "issue list ... $*"
      case "$1" in
        --repo) repo="$2" ;; --label) label="$2" ;; --state) state="$2" ;; --limit) : ;;
        --json) json="$2" ;; --jq) q="$2" ;; *) refuse "issue list ... $*" ;;
      esac
      shift 2
    done
    [[ "$repo" == "$STUB_GH_REPO" && -n "$label" && "$state" =~ ^(open|closed)$ && -n "$json" ]] || refuse "issue list repo=$repo label=$label state=$state json=$json"
    # A fixture issue is open unless it says "state":"closed"; only the --json keys asked for are served.
    out="$(jq -c --arg l "$label" --arg s "$state" --arg j "$json" '($j | split(",")) as $k | [.[] | select(.labels | index($l)) | select((.state // "open") == $s) | with_entries(select(.key as $x | $k | index($x)))]' "$STUB_GH_ISSUES")"
    if [[ -n "$q" ]]; then jq -r "$q" <<<"$out"; else printf '%s\n' "$out"; fi
    exit 0 ;;
  "issue create"|"issue comment"|"issue close"|"issue edit"|"issue reopen")
    title=""; body=""; num=""; a=("$@")
    for ((i = 2; i < ${#a[@]}; i++)); do
      case "${a[i]}" in
        --title) title="${a[i+1]}" ;; --body|--comment) body="${a[i+1]}" ;;
        --repo|--label) : ;;
        *) [[ "${a[i]}" =~ ^[0-9]+$ && "${a[i-1]}" != --* ]] && num="${a[i]}" ;;
      esac
    done
    printf '=== %s num=%s title=%s\n%s\n' "$verb" "$num" "$title" "$body" >> "$STUB_GH_BODIES"
    # A reopen is recorded as attempted, then fails with $STUB_GH_REOPEN_RC like an API error.
    if [[ "$verb" == "issue reopen" && "${STUB_GH_REOPEN_RC:-0}" != 0 ]]; then echo "HTTP 502: stubbed failure" >&2; exit "$STUB_GH_REOPEN_RC"; fi
    exit 0 ;;
  "issue view")
    # Exactly the filer's body read; serves the numbered issue's body from $STUB_GH_ISSUES, or fails
    # with $STUB_GH_VIEW_RC like an API error.
    num="${3:-}"; [[ "$num" =~ ^[0-9]+$ ]] || refuse "$@"
    [[ "$*" == "issue view $num --repo $STUB_GH_REPO --json body --jq .body" ]] || refuse "$@"
    if [[ "${STUB_GH_VIEW_RC:-0}" != 0 ]]; then echo "HTTP 502: stubbed failure" >&2; exit "$STUB_GH_VIEW_RC"; fi
    jq -r --argjson n "$num" '[.[] | select(.number == $n)][0].body // ""' "$STUB_GH_ISSUES"
    exit 0 ;;
esac
refuse "$@"
STUB
chmod +x "$STUB_DIR/betterstack-query.sh" "$STUB_DIR/bin/gh"
GH_RUNS_NONE="$(mktemp)"; SCRATCH+=("$GH_RUNS_NONE"); printf '[]\n' > "$GH_RUNS_NONE"
GH_ISSUES_NONE="$(mktemp)"; SCRATCH+=("$GH_ISSUES_NONE"); printf '[]\n' > "$GH_ISSUES_NONE"
EMPTY_FX="$(mktemp)"; SCRATCH+=("$EMPTY_FX")

# run_arm reports through GLOBALS, not stdout, so one execution yields the verdict, the step's exit
# code, its detail= and the stub reader's argv together (#8846: a selector that cannot run must
# fail the STEP, and that is only observable as an exit code plus a verdict= that is absent).
# #13534 per-call knobs, also GLOBALS, reset to their defaults after every run_arm so a row cannot
# leak its setting into the next: ARM_GUARD_FX (flip-guard rows), ARM_GUARD_RC (the guard read's
# rc), ARM_GH_RUNS (waiting-run JSON), ARM_GH_RUNS_RC, ARM_BER (lib | nolib for bs-emitter-row.sh).
ARM_RC=0; ARM_VERDICT=""; ARM_DETAIL=""; ARM_OUT=""; ARM_ARGV=""; ARM_LIB_COPY=""; ARM_LOG=""; ARM_GH_ARGV=""
arm_knobs_reset() { ARM_GUARD_FX="$EMPTY_FX"; ARM_GUARD_RC=0; ARM_GH_RUNS="$GH_RUNS_NONE"; ARM_GH_RUNS_RC=0; ARM_BER=lib; }
arm_knobs_reset
# $2 lib modes: lib = the real shared lib; nolib = absent; emptylib = a file that sources cleanly and
# defines NOTHING; permissivelib = the real lib with its def rewritten to `true` (selftest intact).
# $4 = an INHERITED INNGEST_PROBE_ROW_JQ exported into the step's env (Doppler keys reach a job's
# env through $GITHUB_ENV), or empty for none.
run_arm() { # $1 = file of stub rows; $2 = lib mode (above); $3 = optional PATH prefix dir; $4 = inherited JQ
  local rows="$1" lib="${2:-lib}" pathpre="${3:-}" inherit="${4:-}" out ws argv log ghargv
  out="$(mktemp)"; ws="$(mktemp -d)"; argv="$(mktemp)"; log="$(mktemp)"; ghargv="$(mktemp)"
  SCRATCH+=("$out" "$ws" "$argv" "$log" "$ghargv")
  mkdir -p "$ws/scripts/lib"
  # Stub ONLY the external reader and gh (they record their argv, so the query's flags are
  # observable). The REAL classifier and the REAL libs are placed at the paths the arm sources, so
  # the `source` lines, the shared defs and the classify call are all exercised — severing any of
  # them must be detectable.
  cp "$STUB_DIR/betterstack-query.sh" "$ws/scripts/betterstack-query.sh"
  cp "$SUT" "$ws/scripts/inngest-dedicated-host-classify.sh"
  case "$lib" in
    nolib) ;;
    emptylib) : > "$ws/scripts/lib/inngest-probe-row.sh" ;;
    permissivelib) sed "s/^INNGEST_PROBE_ROW_JQ=.*/INNGEST_PROBE_ROW_JQ='def inngest_probe_row: true;'/" \
                     "$PROBE_ROW_LIB_SRC" > "$ws/scripts/lib/inngest-probe-row.sh"
                   ARM_LIB_COPY="$ws/scripts/lib/inngest-probe-row.sh" ;;
    *) cp "$PROBE_ROW_LIB_SRC" "$ws/scripts/lib/inngest-probe-row.sh" ;;
  esac
  [[ "$ARM_BER" == nolib ]] || cp "$BS_EMITTER_LIB_SRC" "$ws/scripts/lib/bs-emitter-row.sh"
  ARM_RC=0
  (
    # The overrides must not leak in from a caller's environment: with one set, a nolib case
    # would load the lib from elsewhere and never reach the selector-unavailable arm.
    unset INNGEST_PROBE_ROW_LIB INNGEST_PROBE_ROW_JQ BS_EMITTER_ROW_LIB BS_EMITTER_ROW_JQ BS_EMITTER_MARKER_ROW_JQ
    if [[ -n "$inherit" ]]; then export INNGEST_PROBE_ROW_JQ="$inherit"; fi
    export GITHUB_OUTPUT="$out" GITHUB_WORKSPACE="$ws" RUNNER_TEMP="$ws"
    export BETTERSTACK_QUERY_HOST=x BETTERSTACK_QUERY_USERNAME=x BETTERSTACK_QUERY_PASSWORD=x
    export DEDICATED_HOST=soleur-inngest DEDICATED_HOST_NAME=soleur-inngest-prd PROBE_WINDOW=3h
    export OWNER_WINDOW="$OWNER_WINDOW_PIN" OWNER_LIMIT="$OWNER_LIMIT_PIN" GH_REPO="$GH_REPO_FX" GH_TOKEN=x
    export STUB_ARGV="$argv" STUB_REFUSALS="$REFUSALS" STUB_PROBE_ROWS="$rows" STUB_GUARD_ROWS="$ARM_GUARD_FX"
    export STUB_GUARD_RC="$ARM_GUARD_RC" STUB_OWNER_WINDOW="$OWNER_WINDOW_PIN" STUB_OWNER_LIMIT="$OWNER_LIMIT_PIN"
    export STUB_GH_ARGV="$ghargv" STUB_GH_REPO="$GH_REPO_FX" STUB_GH_RUNS="$ARM_GH_RUNS" STUB_GH_RUNS_RC="$ARM_GH_RUNS_RC"
    export STUB_GH_ISSUES="$GH_ISSUES_NONE" STUB_GH_BODIES=/dev/null
    export PATH="$STUB_DIR/bin:$PATH"
    if [[ -n "$pathpre" ]]; then export PATH="$pathpre:$PATH"; fi
    # Executed the way Actions runs a `run:` block with no `shell:` key (errexit already on).
    bash --noprofile --norc -eo pipefail "$ARM_BODY"
  ) >"$log" 2>&1 || ARM_RC=$?
  ARM_OUT="$out"; ARM_ARGV="$argv"; ARM_LOG="$log"; ARM_GH_ARGV="$ghargv"
  ARM_VERDICT="$(grep -oE '^verdict=.*' "$out" 2>/dev/null | sed -n '1p' | cut -d= -f2-)" || true
  ARM_DETAIL="$(grep -oE '^detail=.*' "$out" 2>/dev/null | sed -n '1p' | cut -d= -f2-)" || true
  arm_knobs_reset
}

fx() { local f; f="$(mktemp)"; SCRATCH+=("$f"); printf '%s\n' "$@" > "$f"; printf '%s' "$f"; }
AEV=0
arm_case() { # $1 desc, $2 fixture file, $3 expected verdict
  local got; run_arm "$2"; got="$ARM_VERDICT"; AEV=$((AEV + 1))
  assert "#7674 arm EXECUTED: $1 -> $3 (got '${got:-<none>}')" "[[ '$got' == '$3' ]]"
}

R_OK='{"dt":"2026-08-25 12:00:00.000000","raw":"{\"host\":\"soleur-inngest\",\"host_name\":\"soleur-inngest-prd\",\"SYSLOG_IDENTIFIER\":\"inngest-server-probe\",\"message\":\"SOLEUR_INNGEST_SERVER_PROBE http_code=200 server_active=active cutover_flag=done\"}"}'
R_BRAKE='{"dt":"2026-08-25 12:00:00.000000","raw":"{\"host\":\"soleur-inngest\",\"host_name\":\"soleur-inngest-prd\",\"SYSLOG_IDENTIFIER\":\"inngest-server-probe\",\"message\":\"SOLEUR_INNGEST_SERVER_PROBE http_code=000 server_active=inactive cutover_flag=rolled-back\"}"}'
R_DEAD='{"dt":"2026-08-25 12:00:00.000000","raw":"{\"host\":\"soleur-inngest\",\"host_name\":\"soleur-inngest-prd\",\"SYSLOG_IDENTIFIER\":\"inngest-server-probe\",\"message\":\"SOLEUR_INNGEST_SERVER_PROBE http_code=000 server_active=inactive cutover_flag=done\"}"}'
R_WEB='{"dt":"2026-08-25 12:00:00.000000","raw":"{\"host\":\"soleur-web-platform\",\"host_name\":\"soleur-web-platform\",\"SYSLOG_IDENTIFIER\":\"inngest-server-probe\",\"message\":\"SOLEUR_INNGEST_SERVER_PROBE http_code=200 server_active=active cutover_flag=unknown\"}"}'
R_SPOOF='{"dt":"2026-08-25 12:00:00.000000","raw":"{\"host\":\"soleur-web-platform\",\"host_name\":\"soleur-inngest-prd\",\"SYSLOG_IDENTIFIER\":\"inngest-server-probe\",\"message\":\"SOLEUR_INNGEST_SERVER_PROBE http_code=200 server_active=active cutover_flag=unknown\"}"}'
R_MALFORMED='not json at all'

arm_case "a serving host is healthy"                 "$(fx "$R_OK")"                 "healthy"
arm_case "today's state: stopped by the brake"        "$(fx "$R_BRAKE")"              "stopped-by-brake"
arm_case "inactive with no brake is not-serving"      "$(fx "$R_DEAD")"               "not-serving"
arm_case "NO rows at all is probe-unavailable"        "$(fx "")"                      "probe-unavailable"
# HOST ISOLATION, executed end-to-end: web-1's healthy row must not be read as OUR health, or the
# arm auto-closes the dedicated-host alarm off the wrong machine's telemetry.
arm_case "web-1 rows alone are probe-unavailable"     "$(fx "$R_WEB")"                "probe-unavailable"
arm_case "#6616 a web host SPOOFING our host_name is probe-unavailable" "$(fx "$R_SPOOF")" "probe-unavailable"
# A malformed line must not lose the valid row after it (this is what jq -R buys).
arm_case "a malformed line does not lose the real row" "$(fx "$R_MALFORMED" "$R_BRAKE")" "stopped-by-brake"

# --- #8846: SELECT BY EMITTER, NOT BY SUBSTRING -----------------------------------------------
# The inngest server's own event log ships under SYSLOG_IDENTIFIER=doppler on the SAME host, and
# it quotes the marker whenever a GitHub issue/PR/comment about the probe is webhooked in. The arm
# kept any host-matching row whose message CONTAINED the marker, then read the newest (`tail -1`),
# so a quoting event-log row won and a healthy host graded probe-unavailable (P1 pairs hourly).
# Fixtures are SYNTHESIZED to the live row shape (host, host_name, SYSLOG_IDENTIFIER, a
# `{"caller":"api","event":{"data":…}}` message), never pasted (cq-test-fixtures-synthesized-only),
# and placed LAST so they are the newest rows, as they were live.
row_json() { # $1 host, $2 host_name, $3 SYSLOG_IDENTIFIER, $4 message
  jq -cn --arg h "$1" --arg hn "$2" --arg id "$3" --arg m "$4" \
    '{dt: "2026-08-25 12:05:00.000000", raw: ({host: $h, host_name: $hn, SYSLOG_IDENTIFIER: $id, message: $m} | tojson)}'
}
evlog_row() { # $1 = the text an issue body quotes; builds shape (a): a doppler event-log row
  local msg
  msg="$(jq -cn --arg b "$1" '{caller: "api", event: {name: "github/issues.closed", data: {action: "closed", issue: {number: 8833}, body: $b}}}')"
  row_json soleur-inngest soleur-inngest-prd 'dop''pler' "$msg"
}
# (a) quoting prose with NO server_active=/http_code= token: the incident as it happened live.
R_EVLOG_BARE="$(evlog_row $'verdict: `probe-unavailable`\n\nno SOLEUR_INNGEST_SERVER_PROBE row from soleur-inngest-prd within 3h, or the read failed.')"
# (a) quoting a probe line. Each parsed token is followed by a SPACE, so today's `[^ ]+` extraction
# reads exactly these values and the RED is certain (a trailing `"}` would be read into the flag).
R_EVLOG_TOKENS="$(evlog_row 'the last reading was SOLEUR_INNGEST_SERVER_PROBE http_code=000 server_active=inactive cutover_flag=done boot_id=0 (quoted from the run log)')"
# A row whose raw decodes to a NON-object. `.host` on a number is a jq ERROR, and a jq error now
# fails the step (crash_reason=jq_rc) — so the type-safe emitter predicate must run first. It is
# placed LAST: jq -R's exit status reflects only the FINAL input (measured, jq 1.8), so the same
# row placed first errors on stderr yet exits 0, and would not catch a reordered predicate.
R_NONOBJ='{"dt":"2026-08-25 12:06:00.000000","raw":"42"}'

arm_case "#8846 R_OK then a marker-quoting event-log row (no tokens) is healthy" "$(fx "$R_OK" "$R_EVLOG_BARE")" "healthy"
assert "#8846 …and the step exits 0 (got $ARM_RC)" "[[ '$ARM_RC' -eq 0 ]]"
arm_case "#8846 R_OK then an event-log row QUOTING not-serving tokens is healthy" "$(fx "$R_OK" "$R_EVLOG_TOKENS")" "healthy"
# FORGED shape: a doppler-emitted row whose message BEGINS with the marker and a space, carrying
# not-serving tokens. The live event-log rows above are JSON, so the ANCHOR alone rejects them; this
# is the ONLY row that needs the EMITTER clause. An anchor-only select reads it as the newest probe
# row and grades not-serving (kills: select(inngest_probe_row) -> select(.message|startswith(marker))).
R_FORGED="$(row_json soleur-inngest soleur-inngest-prd 'dop''pler' 'SOLEUR_INNGEST_SERVER_PROBE http_code=000 server_active=inactive cutover_flag=done boot_id=0')"
arm_case "#8846 R_OK then a FORGED doppler row that begins with the marker is healthy (emitter clause)" "$(fx "$R_OK" "$R_FORGED")" "healthy"
# CONTROL: an event-log row alone is no probe row at all — probe-unavailable before and after.
arm_case "#8846 control: an event-log row alone is probe-unavailable" "$(fx "$R_EVLOG_BARE")" "probe-unavailable"
# shellcheck disable=SC2034  # read inside the assert eval string below
CTRL_DETAIL="$ARM_DETAIL"
assert "#8846 the unavailable detail carries returned=<rows read>/500 (got '${CTRL_DETAIL:0:40}…')" \
  "grep -qF 'returned=1/500' <<<\"\$CTRL_DETAIL\""
arm_case "#8846 web-1 row, R_OK, then an event-log row is healthy" "$(fx "$R_WEB" "$R_OK" "$R_EVLOG_BARE")" "healthy"
# MUST-PASS: the plain healthy path. An uninitialised JQ_RC under `set -u` would kill the step
# HERE — on every healthy tick — and re-create the consumer-broken issue loop (deepen obs F4).
run_arm "$(fx "$R_OK")"
assert "#8846 must-PASS: R_OK alone is healthy (got '${ARM_VERDICT:-<none>}')" "[[ '$ARM_VERDICT' == 'healthy' ]]"
assert "#8846 must-PASS: R_OK alone exits 0 (got $ARM_RC)" "[[ '$ARM_RC' -eq 0 ]]"
# shellcheck disable=SC2034  # read inside the assert eval string below
ARGV_TXT="$(cat "$ARM_ARGV" 2>/dev/null)"
assert "#8846 the reader is asked for --limit 500 (got '${ARGV_TXT}')" \
  "grep -qE -- '(^| )--limit 500( |\$)' <<<\"\$ARGV_TXT\""
# MUST-PASS guard: a non-object decoded row must not crash the step (predicate order).
run_arm "$(fx "$R_OK" "$R_NONOBJ")"
assert "#8846 must-PASS: R_OK then a non-object decoded row is still healthy (got '${ARM_VERDICT:-<none>}')" "[[ '$ARM_VERDICT' == 'healthy' ]]"
assert "#8846 must-PASS: …and exits 0 (got $ARM_RC)" "[[ '$ARM_RC' -eq 0 ]]"
# SELECTOR UNAVAILABLE: the lib is absent from the workspace. The arm must fail the STEP (which
# routes to the consumer-broken issue) and name why — never grade the host at all.
run_arm "$(fx "$R_OK")" nolib
assert "#8846 lib missing: the step exits non-zero (got $ARM_RC)" "[[ '$ARM_RC' -ne 0 ]]"
assert "#8846 lib missing: crash_reason=selector_unavailable is written to GITHUB_OUTPUT" \
  "grep -qE '^crash_reason=selector_unavailable( |\$)' '$ARM_OUT'"
assert "#8846 lib missing: NO verdict= is written (got '${ARM_VERDICT:-<none>}')" "! grep -qE '^verdict=' '$ARM_OUT'"
# A LIB THAT LOADS BUT DEFINES NOTHING: the source succeeds, so only the declare -F + selftest check
# can name it. Without that check the unset JQ makes jq fail to compile and the cause is misfiled as
# selector_failed (kills: dropping the declare -F/selftest clauses).
run_arm "$(fx "$R_OK")" emptylib
assert "#8846 empty lib: the step exits non-zero (got $ARM_RC)" "[[ '$ARM_RC' -ne 0 ]]"
assert "#8846 empty lib: crash_reason=selector_unavailable (not selector_failed)" \
  "grep -qE '^crash_reason=selector_unavailable lib=' '$ARM_OUT'"
assert "#8846 empty lib: NO verdict= is written (got '${ARM_VERDICT:-<none>}')" "! grep -qE '^verdict=' '$ARM_OUT'"
# A PERMISSIVE lib: loads, defines the selftest, but its def accepts every row. Only the selftest
# call catches it; without it the FORGED row is read as the newest probe row (kills: dropping the
# `! inngest_probe_row_selftest` clause while keeping declare -F).
run_arm "$(fx "$R_OK" "$R_FORGED")" permissivelib
assert "#8846 permissive lib fixture really rewrote the def (non-vacuity)" \
  "grep -qxF \"INNGEST_PROBE_ROW_JQ='def inngest_probe_row: true;'\" '$ARM_LIB_COPY'"
assert "#8846 permissive lib: crash_reason=selector_unavailable" "grep -qE '^crash_reason=selector_unavailable lib=' '$ARM_OUT'"
assert "#8846 permissive lib: NO verdict= is written (got '${ARM_VERDICT:-<none>}')" "! grep -qE '^verdict=' '$ARM_OUT'"
# INHERITED PERMISSIVE JQ (security P2-1): an INNGEST_PROBE_ROW_JQ already in the env must never
# stand in for the lib — with the lib missing, and with a lib that defines nothing.
PERMISSIVE_JQ='def inngest_probe_row: true;'
run_arm "$(fx "$R_OK" "$R_FORGED")" nolib "" "$PERMISSIVE_JQ"
assert "#8846 inherited permissive JQ + lib missing: crash_reason=selector_unavailable" \
  "grep -qE '^crash_reason=selector_unavailable lib=' '$ARM_OUT'"
assert "#8846 inherited permissive JQ + lib missing: NO verdict= (got '${ARM_VERDICT:-<none>}')" "! grep -qE '^verdict=' '$ARM_OUT'"
run_arm "$(fx "$R_OK" "$R_FORGED")" emptylib "" "$PERMISSIVE_JQ"
assert "#8846 inherited permissive JQ + empty lib: crash_reason=selector_unavailable" \
  "grep -qE '^crash_reason=selector_unavailable lib=' '$ARM_OUT'"
assert "#8846 inherited permissive JQ + empty lib: NO verdict= (got '${ARM_VERDICT:-<none>}')" "! grep -qE '^verdict=' '$ARM_OUT'"
# The load contract's ORDER is text-only observable once the selftest backstops it (dropping the
# unset alone changes no verdict): the unset must precede the source, and the source's stderr must
# stay visible (a missing file vs a syntax error).
UNSET_LN=$(grep -nxF 'unset INNGEST_PROBE_ROW_JQ INNGEST_PROBE_EMITTER INNGEST_PROBE_MARKER' "$ARM_BODY" | sed -n '1p' | cut -d: -f1) || true
SRC_LN=$(grep -nE '^if ! source "\$PROBE_ROW_LIB" \|\| ! declare -F inngest_probe_row_selftest >/dev/null \|\| ! inngest_probe_row_selftest; then$' "$ARM_BODY" | sed -n '1p' | cut -d: -f1) || true
# SRC_LN is a whole-line match, so a `2>/dev/null` added to the source also reds this row.
assert "#8846 load contract: unset (line ${UNSET_LN:-none}) precedes the guarded, stderr-visible source (line ${SRC_LN:-none})" \
  "[[ -n '$UNSET_LN' && -n '$SRC_LN' && '$UNSET_LN' -lt '$SRC_LN' ]]"
# JQ FAILURE: a jq that exits non-zero must fail the step with its code, not read as "no rows". The
# shim fails only the consumer's `jq -R` call and passes everything else to the real jq, so the
# lib's selftest still runs (a blanket failing jq is selector_unavailable, not this row).
JQ_SHIM="$(mktemp -d)"; SCRATCH+=("$JQ_SHIM")
REAL_JQ="$(command -v jq)"
printf '#!/usr/bin/env bash\nfor a in "$@"; do if [[ "$a" == -R ]]; then cat >/dev/null; exit 3; fi; done\nexec %q "$@"\n' "$REAL_JQ" > "$JQ_SHIM/jq"
chmod +x "$JQ_SHIM/jq"
run_arm "$(fx "$R_OK")" lib "$JQ_SHIM"
assert "#8846 jq exit 3: the step exits non-zero (got $ARM_RC)" "[[ '$ARM_RC' -ne 0 ]]"
assert "#8846 jq exit 3: crash_reason=selector_failed jq_rc=3 is written to GITHUB_OUTPUT" "grep -qxF 'crash_reason=selector_failed jq_rc=3' '$ARM_OUT'"
assert "#8846 jq exit 3: NO verdict= is written (got '${ARM_VERDICT:-<none>}')" "! grep -qE '^verdict=' '$ARM_OUT'"
# --- #13534: AWAITING-RESUME, EXECUTED ----------------------------------------------------------
# The verdict is evidence-gated: `seen` only when the NEWEST flip-guard row in the window that is
# host-isolated (host + host_name) and emitter-anchored (SYSLOG_IDENTIFIER=inngest-server-flip-guard,
# message beginning `BLOCK: `/`ALLOW: `) is the done-owner BLOCK. Fixtures are SYNTHESIZED to the
# guard's logger lines (inngest-server-flip-guard.sh), served oldest-first like the real reader.
R_ACT_DONE='{"dt":"2026-12-04 05:00:00.000000","raw":"{\"host\":\"soleur-inngest\",\"host_name\":\"soleur-inngest-prd\",\"SYSLOG_IDENTIFIER\":\"inngest-server-probe\",\"message\":\"SOLEUR_INNGEST_SERVER_PROBE http_code=000 server_active=activating cutover_flag=done\"}"}'
GTAG='inngest-server-flip-guard'
G_BLOCK="$(row_json soleur-inngest soleur-inngest-prd "$GTAG" "BLOCK: cutover flag='done' but this host carries no done-owner marker at /var/lib/inngest-cutover/done-owner — refusing a prod start on an INHERITED done (#7228)")"
G_BLOCK_B="$(row_json soleur-inngest soleur-inngest-prd "$GTAG" "BLOCK: cutover flag='done' but this host carries no done-owner marker at /var/lib/inngest-cutover/done-owner.v2 — refusing a prod start on an INHERITED done (#7228)")"
G_ALLOW="$(row_json soleur-inngest soleur-inngest-prd "$GTAG" "ALLOW: is_prod=1 flag='flushed'")"
G_PGBLOCK="$(row_json soleur-inngest soleur-inngest-prd "$GTAG" "BLOCK: prod Postgres URI with cutover flag='unset' not in {armed,flipping,flushed,done} — refusing inngest-server start (P1-5)")"
G_BLOCK_WEB="$(row_json soleur-web-platform soleur-web-platform "$GTAG" "BLOCK: cutover flag='done' but this host carries no done-owner marker at /var/lib/inngest-cutover/done-owner — refusing a prod start on an INHERITED done (#7228)")"
G_BLOCK_SPOOF="$(row_json soleur-web-platform soleur-inngest-prd "$GTAG" "BLOCK: cutover flag='done' but this host carries no done-owner marker at /var/lib/inngest-cutover/done-owner — refusing a prod start on an INHERITED done (#7228)")"
G_BLOCK_FOREIGN_HN="$(row_json soleur-inngest soleur-inngest-stg "$GTAG" "BLOCK: cutover flag='done' but this host carries no done-owner marker at /var/lib/inngest-cutover/done-owner — refusing a prod start on an INHERITED done (#7228)")"
# The emitter clause: a doppler event-log row QUOTING the BLOCK text, and a FORGED doppler row whose
# message BEGINS with it (only the emitter clause rejects the latter).
G_EVLOG="$(evlog_row "flip guard said: BLOCK: cutover flag='done' but this host carries no done-owner marker at /var/lib/inngest-cutover/done-owner")"
G_FORGED="$(row_json soleur-inngest soleur-inngest-prd 'dop''pler' "BLOCK: cutover flag='done' but this host carries no done-owner marker at /var/lib/inngest-cutover/done-owner — refusing a prod start on an INHERITED done (#7228)")"
RUN_URL_RESUME='https://github.com/example-org/example-repo/actions/runs/4242'
GH_RUNS_RESUME="$(mktemp)"; SCRATCH+=("$GH_RUNS_RESUME")
printf '[{"displayTitle":"cutover-inngest resume","url":"%s"}]\n' "$RUN_URL_RESUME" > "$GH_RUNS_RESUME"
GH_RUNS_ROLLBACK="$(mktemp)"; SCRATCH+=("$GH_RUNS_ROLLBACK")
RUN_URL_ROLLBACK='https://github.com/example-org/example-repo/actions/runs/4343'
printf '[{"displayTitle":"cutover-inngest rollback","url":"%s"}]\n' "$RUN_URL_ROLLBACK" > "$GH_RUNS_ROLLBACK"
# TWO waiting runs, the rollback FIRST (newest): the filter must walk every row, not take `.[0]`.
GH_RUNS_BOTH="$(mktemp)"; SCRATCH+=("$GH_RUNS_BOTH")
printf '[{"displayTitle":"cutover-inngest rollback","url":"%s"},{"displayTitle":"cutover-inngest resume","url":"%s"}]\n' "$RUN_URL_ROLLBACK" "$RUN_URL_RESUME" > "$GH_RUNS_BOTH"
# A body gh returned with rc 0 that is not JSON: the jq stage fails, not the gh stage.
GH_RUNS_GARBLED="$(mktemp)"; SCRATCH+=("$GH_RUNS_GARBLED"); printf 'not json\n' > "$GH_RUNS_GARBLED"
# T1 (#13534 review): the GUARD-TEXT CONTRACT. `seen` is graded by substring: the newest guard row must
# begin `BLOCK: ` and contain `no done-owner marker`. The fixtures above are synthesized to the guard's
# text, so a reworded guard would leave every row green while production never grades `seen` again.
# Pin the producer: exactly ONE non-comment `logger -t "$LOG_TAG" "BLOCK: …` call carries the substring,
# and the arm still matches that exact substring.
FLIP_GUARD_SH="$REPO_ROOT/apps/web-platform/infra/inngest-server-flip-guard.sh"
GUARD_LOGGER_N="$(grep -v '^[[:space:]]*#' "$FLIP_GUARD_SH" | grep -cE '^[[:space:]]*logger -t "\$LOG_TAG" "BLOCK: [^"]*no done-owner marker' || true)"
assert "#13534 guard-text contract: exactly one flip-guard logger BLOCK line carries 'no done-owner marker' (got $GUARD_LOGGER_N), and the arm matches that substring" \
  "[[ '$GUARD_LOGGER_N' -eq 1 ]] && grep -qF '\"\$OWNER_LAST\" == *\"no done-owner marker\"*' '$ARM_BODY'"
reader_calls() { grep -c . "$ARM_ARGV" 2>/dev/null || true; }
gh_calls() { grep -c . "$ARM_GH_ARGV" 2>/dev/null || true; }

# T-D3: the canonical state, with a waiting op=resume run -> Approve <url>.
ARM_GUARD_FX="$(fx "$G_ALLOW" "$G_BLOCK")"; ARM_GH_RUNS="$GH_RUNS_RESUME"
arm_case "#13534 activating+done, newest guard row is the done-owner BLOCK -> awaiting-resume" "$(fx "$R_ACT_DONE")" "awaiting-resume"
# shellcheck disable=SC2034  # read inside the assert eval string below
AR_DETAIL="$ARM_DETAIL"; AR_RC="$ARM_RC"
assert "#13534 awaiting-resume: the step exits 0 (got $AR_RC)" "[[ '$AR_RC' -eq 0 ]]"
assert "#13534 awaiting-resume + waiting resume run: detail says Approve <that run's url>" \
  "grep -qF \"Approve \$RUN_URL_RESUME\" <<<\"\$AR_DETAIL\""
assert "#13534 awaiting-resume detail names the known cause and the runbook section, never UNEXPLAINED" \
  "grep -qF 'the cause is known' <<<\"\$AR_DETAIL\" && grep -qF 'Inherited done after a host replace' <<<\"\$AR_DETAIL\" && [[ \$(grep -c 'UNEXPLAINED' <<<\"\$AR_DETAIL\") -eq 0 ]]"
assert "#13534 awaiting-resume detail carries returned=<n>/500 for the guard read" \
  "grep -qF 'returned=2/500' <<<\"\$AR_DETAIL\""
# The heartbeat feeder keeps grading activating + done as not-serving (ruling F2), so a Better Stack
# heartbeat incident is open too: the detail must say it is expected and clears after op=resume.
assert "#13534 awaiting-resume detail says the heartbeat incident is expected, needs no action, and resolves after op=resume" \
  "grep -qF 'A Better Stack heartbeat incident is also open in this state (scripts/inngest-probe-heartbeat-feeder.sh deliberately keeps grading activating + done as not-serving, ruling F2): it is expected, needs no separate action, and resolves on its own once the host serves after op=resume.' <<<\"\$AR_DETAIL\""
# T-D9: the evidence read is conditional. Exactly 2 reader calls here, and exactly 1 gh call.
assert "#13534 activating+done makes exactly 2 reader calls (got $(reader_calls))" "[[ \"\$(reader_calls)\" -eq 2 ]]"
assert "#13534 awaiting-resume makes exactly 1 gh call (the waiting-run lookup; got $(gh_calls))" "[[ \"\$(gh_calls)\" -eq 1 ]]"
run_arm "$(fx "$R_OK")"
assert "#13534 a healthy row makes exactly 1 reader call and no gh call (got $(reader_calls)/$(gh_calls))" \
  "[[ '$ARM_VERDICT' == 'healthy' && \"\$(reader_calls)\" -eq 1 && \"\$(gh_calls)\" -eq 0 ]]"
run_arm "$(fx "$R_DEAD")"
assert "#13534 inactive+done (not activating) makes exactly 1 reader call (got $(reader_calls))" \
  "[[ '$ARM_VERDICT' == 'not-serving' && \"\$(reader_calls)\" -eq 1 ]]"

# T-D13: only a waiting ROLLBACK -> Dispatch, never Approve (case-sensitive: the Dispatch text says
# "approve the inngest-cutover environment" in lower case).
ARM_GUARD_FX="$(fx "$G_BLOCK")"; ARM_GH_RUNS="$GH_RUNS_ROLLBACK"
arm_case "#13534 awaiting-resume with only a waiting rollback run" "$(fx "$R_ACT_DONE")" "awaiting-resume"
assert "#13534 …the detail says Dispatch: gh workflow run cutover-inngest.yml -f op=resume and NOT Approve" \
  "grep -qF 'Dispatch: gh workflow run cutover-inngest.yml -f op=resume' <<<\"\$ARM_DETAIL\" && [[ \$(grep -c 'Approve' <<<\"\$ARM_DETAIL\") -eq 0 ]]"
ARM_GUARD_FX="$(fx "$G_BLOCK")"
arm_case "#13534 awaiting-resume with no waiting run" "$(fx "$R_ACT_DONE")" "awaiting-resume"
assert "#13534 …the detail says Dispatch and NOT Approve, and links the runs page" \
  "grep -qF 'Dispatch: gh workflow run cutover-inngest.yml -f op=resume' <<<\"\$ARM_DETAIL\" && [[ \$(grep -c 'Approve' <<<\"\$ARM_DETAIL\") -eq 0 ]] && grep -qF 'actions/workflows/cutover-inngest.yml' <<<\"\$ARM_DETAIL\""
# Who may act: both arms (Approve above, Dispatch here) carry the owner-only approval sentence.
assert "#13534 both NEXT_STEP arms say the approval is the owner's and an agent never approves it (runbook A1b)" \
  "grep -qF \"Approving the inngest-cutover environment is the owner's own required-reviewer action: an agent never approves it (pending_deployments) and dispatches op=resume only under a valid recorded Standing Delegation (delegation-verify.sh exits 0) or an in-session per-command owner go (runbook A1b, forms (a)/(b)).\" <<<\"\$AR_DETAIL\" && grep -qF 'an agent never approves it (pending_deployments) and dispatches op=resume only under a valid recorded Standing Delegation (delegation-verify.sh exits 0) or an in-session per-command owner go (runbook A1b, forms (a)/(b)).' <<<\"\$ARM_DETAIL\""
ARM_GUARD_FX="$(fx "$G_BLOCK")"; ARM_GH_RUNS="$GH_RUNS_RESUME"; ARM_GH_RUNS_RC=1
arm_case "#13534 awaiting-resume when the waiting-run lookup fails" "$(fx "$R_ACT_DONE")" "awaiting-resume"
assert "#13534 …the detail says Dispatch and that the waiting runs could not be listed (stage=gh rc=1), rc 0" \
  "grep -qF 'Dispatch: gh workflow run' <<<\"\$ARM_DETAIL\" && grep -qF '(waiting runs could not be listed, stage=gh rc=1)' <<<\"\$ARM_DETAIL\" && [[ '$ARM_RC' -eq 0 ]]"
assert "#13534 …and a ::warning::#13534 dedicated-host arm: waiting-run lookup failed stage=gh rc=1 is logged" \
  "grep -qE '::warning::#13534 dedicated-host arm: waiting-run lookup failed stage=gh rc=1 stderr_bytes=[1-9]' '$ARM_LOG'"
ARM_GUARD_FX="$(fx "$G_BLOCK")"; ARM_GH_RUNS="$GH_RUNS_GARBLED"
arm_case "#13534 awaiting-resume when gh succeeds but its body is not JSON" "$(fx "$R_ACT_DONE")" "awaiting-resume"
assert "#13534 …the jq stage is named in the detail and the warning, never stage=gh" \
  "grep -qF '(waiting runs could not be listed, stage=jq rc=' <<<\"\$ARM_DETAIL\" && grep -qF '::warning::#13534 dedicated-host arm: waiting-run lookup failed stage=jq rc=' '$ARM_LOG' && [[ \$(grep -c 'stage=gh' '$ARM_LOG') -eq 0 ]]"
ARM_GUARD_FX="$(fx "$G_BLOCK")"; ARM_GH_RUNS="$GH_RUNS_BOTH"
arm_case "#13534 awaiting-resume with a waiting rollback (newest) and a waiting resume" "$(fx "$R_ACT_DONE")" "awaiting-resume"
assert "#13534 …the detail says Approve with ONLY the resume run's url (never the rollback's)" \
  "grep -qF \"Approve \$RUN_URL_RESUME (the op=resume run\" <<<\"\$ARM_DETAIL\" && [[ \$(grep -cF \"\$RUN_URL_ROLLBACK\" <<<\"\$ARM_DETAIL\") -eq 0 ]]"
# T-D13 newest-row rule (CTO R5): a newer ALLOW means the resume was approved — never re-recommend.
ARM_GUARD_FX="$(fx "$G_BLOCK" "$G_ALLOW")"
arm_case "#13534 BLOCK then a NEWER ALLOW is not-serving (resume already approved)" "$(fx "$R_ACT_DONE")" "not-serving"
assert "#13534 …and the detail says owner_evidence=none" "grep -qF 'owner_evidence=none' <<<\"\$ARM_DETAIL\""
ARM_GUARD_FX="$(fx "$G_BLOCK" "$G_PGBLOCK")"
arm_case "#13534 a newest prod-Postgres BLOCK (another BLOCK kind) is not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
# T-D4: no guard rows at all.
arm_case "#13534 activating+done with an EMPTY guard read is not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
assert "#13534 …the detail says owner_evidence=none and keeps UNEXPLAINED" \
  "grep -qF '(inherited-done check: owner_evidence=none)' <<<\"\$ARM_DETAIL\" && grep -qF 'UNEXPLAINED' <<<\"\$ARM_DETAIL\""
# T-D5: host isolation.
ARM_GUARD_FX="$(fx "$G_BLOCK_WEB")"
arm_case "#13534 a BLOCK row from host soleur-web-platform is not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
ARM_GUARD_FX="$(fx "$G_BLOCK_SPOOF")"
arm_case "#13534 a BLOCK row spoofing host_name with a foreign host is not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
ARM_GUARD_FX="$(fx "$G_BLOCK_FOREIGN_HN")"
arm_case "#13534 a BLOCK row with the right host and a foreign host_name is not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
# T-D6: the emitter clause.
ARM_GUARD_FX="$(fx "$G_EVLOG" "$G_FORGED")"
arm_case "#13534 doppler rows quoting / beginning with the BLOCK text are not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
ARM_GUARD_FX="$(fx "$G_BLOCK" "$G_FORGED")"
arm_case "#13534 a real BLOCK then a newer forged doppler BLOCK row stays awaiting-resume (the guard row is still the newest selected)" "$(fx "$R_ACT_DONE")" "awaiting-resume"
# T-D7: the guard read prints a valid newest BLOCK, then exits 1 -> unread, never seen.
ARM_GUARD_FX="$(fx "$G_BLOCK")"; ARM_GUARD_RC=1
arm_case "#13534 a guard read that prints a BLOCK then exits 1 is not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
assert "#13534 …with owner_evidence=unread, step rc 0, and a ::warning::#13534 naming rc=1" \
  "grep -qF 'owner_evidence=unread' <<<\"\$ARM_DETAIL\" && [[ '$ARM_RC' -eq 0 ]] && grep -qF 'rc=1' '$ARM_LOG' && grep -qF '::warning::#13534' '$ARM_LOG'"
assert "#13534 …and the warning carries the reader's first stderr line (E19)" \
  "grep -qF 'first stderr line: HTTP 503: stubbed guard read failure) — inherited-done evidence not read' '$ARM_LOG'"
# F6: the guard SELECTOR (jq) prints the done-owner BLOCK message, then exits 5 -> unread, never seen.
# The shim fails ONLY the guard selector (recognised by its flip-guard BLOCK predicate); the probe-row
# selector and the lib selftest run the real jq. Its stdout is teed, so the row also proves the BLOCK
# line really was emitted before the failure.
F6_SHIM="$(mktemp -d)"; SCRATCH+=("$F6_SHIM"); F6_TEE="$(mktemp)"; SCRATCH+=("$F6_TEE")
printf '#!/usr/bin/env bash\nfor a in "$@"; do if [[ "$a" == *%q* ]]; then %q "$@" | tee -a %q; exit 5; fi; done\nexec %q "$@"\n' \
  'bs_emitter_marker_row("inngest-server-flip-guard"; "BLOCK:")' "$REAL_JQ" "$F6_TEE" "$REAL_JQ" > "$F6_SHIM/jq"
chmod +x "$F6_SHIM/jq"
ARM_GUARD_FX="$(fx "$G_BLOCK")"
run_arm "$(fx "$R_ACT_DONE")" lib "$F6_SHIM"
assert "#13534 F6 the guard selector prints the done-owner BLOCK then exits 5: not-serving, step rc 0 (got '${ARM_VERDICT:-<none>}', rc $ARM_RC)" \
  "[[ '$ARM_VERDICT' == not-serving && '$ARM_RC' -eq 0 ]] && grep -qF 'no done-owner marker' '$F6_TEE'"
assert "#13534 F6 …owner_evidence=unread and the selector warning names exit 5" \
  "grep -qF 'owner_evidence=unread' <<<\"\$ARM_DETAIL\" && grep -qF '::warning::#13534 dedicated-host arm: selector_failed jq_rc=5 (the flip-guard selector)' '$ARM_LOG'"
# T-D8: the emitter lib is absent -> unread + selector_unavailable warning, NOT a crash.
ARM_GUARD_FX="$(fx "$G_BLOCK")"; ARM_BER=nolib
arm_case "#13534 bs-emitter-row lib absent is not-serving" "$(fx "$R_ACT_DONE")" "not-serving"
assert "#13534 …owner_evidence=unread, rc 0, selector_unavailable warning, no crash_reason" \
  "grep -qF 'owner_evidence=unread' <<<\"\$ARM_DETAIL\" && [[ '$ARM_RC' -eq 0 ]] && grep -qF '::warning::#13534 dedicated-host arm: selector_unavailable lib=' '$ARM_LOG' && ! grep -qE '^crash_reason=' '$ARM_OUT'"
# Guard 1 row 9 MUST-PASS (non-canonical): older ALLOW, two BLOCKs whose trailing path text differs,
# and a quoting doppler row last.
ARM_GUARD_FX="$(fx "$G_ALLOW" "$G_BLOCK" "$G_BLOCK_B" "$G_EVLOG")"
arm_case "#13534 must-PASS: older ALLOW, two differing BLOCKs, doppler row -> awaiting-resume" "$(fx "$R_ACT_DONE")" "awaiting-resume"
# The strict stubs refused nothing across every row above (Guard 1 row 4b).
assert "#13534 the strict reader/gh stubs refused no argv (refusals: $(grep -c . "$REFUSALS" || true))" \
  "[[ ! -s '$REFUSALS' ]]"
assert "#7674 arm-executed scenarios actually dispatched (>=27)" "[[ '$AEV' -ge 27 ]]"
# HARNESS CANARY: prove arm_case can FAIL, then subtract.
_A_P=$PASS; _A_F=$FAIL
arm_case "harness canary: a deliberately wrong expectation MUST fail (expected FAIL below)" "$(fx "$R_OK")" "not-serving"
if [[ "$FAIL" -ne $((_A_F + 1)) || "$PASS" -ne "$_A_P" ]]; then
  echo "  FATAL: arm_case does not compare against the executed arm — every executed row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (arm_case harness canary OK — deliberate FAIL above is expected and subtracted)"

# --- (f) #6921/#8077 QUIESCED: classifier mode set <-> probe-step case arms (cross-file) --------
# op=quiesce-web leaves the web unit inactive|failed + disabled; inngest-inventory.sh prints the
# QUIESCED sentinel and classify_liveness_mode maps it to inngest_quiesced. A mode the classifier
# can print but the probe `case` has no arm for falls to `*) → probe_unavailable` (#6374 trap):
# for a quiesced unit that files a soft alert every 15 minutes forever post-cutover. Every grep
# below runs over COMMENT-STRIPPED text, so a commented-out arm/branch cannot satisfy a row.
CLASSIFIER="$REPO_ROOT/scripts/inngest-liveness-classify.sh"
WF_NC="$(mktemp)"; SCRATCH+=("$WF_NC")
grep -v '^[[:space:]]*#' "$WF" > "$WF_NC"
PROBE_NC="$(mktemp)"; SCRATCH+=("$PROBE_NC")
awk '/^      - id: probe$/{f=1; print; next} f && /^      - /{exit} f' "$WF_NC" > "$PROBE_NC"
PROBE_N=$(wc -l < "$PROBE_NC" | tr -d '[:space:]')
assert "#8077 the probe step extracted non-vacuously (>60 non-comment lines, got $PROBE_N)" "[[ '$PROBE_N' -gt 60 ]]"
CASE_NC="$(mktemp)"; SCRATCH+=("$CASE_NC")
awk '/^ *case "\$MODE" in$/{f=1; next} f && /^ *esac$/{exit} f' "$PROBE_NC" > "$CASE_NC"
CASE_N=$(wc -l < "$CASE_NC" | tr -d '[:space:]')
assert "#8077 the probe step's case \"\$MODE\" block extracted non-vacuously (>8 lines, got $CASE_N)" "[[ '$CASE_N' -gt 8 ]]"

# (ii) The restart dispatch `if:` is an allowlist of exactly two restart-family modes: it must
# never name the quiesced mode, and a second `||` member is the natural way one gets wired in.
# (The row in (b) only proves the line exists; this negative row is the sole producer.)
DISP_IF_NC=$(awk '/^      - name: Auto-dispatch inngest restart/{f=1; next} f && /^ *if: /{print; exit} f && /^      - /{exit}' "$WF_NC")
assert "#8077 the Auto-dispatch inngest restart step's if: was located (non-vacuity)" \
  "[[ -n \"\$DISP_IF_NC\" ]] && grep -qF \"failure_mode == 'inngest_down'\" <<<\"\$DISP_IF_NC\""
assert "#8077 the restart dispatch if: never names a quiesced mode" \
  "! grep -qF 'quiesced' <<<\"\$DISP_IF_NC\""
assert "#8077 the restart dispatch if: never names the disabled-unattributed mode" \
  "! grep -qF 'unattributed' <<<\"\$DISP_IF_NC\""
DISP_OR_N=$(grep -oF '||' <<<"$DISP_IF_NC" | wc -l | tr -d '[:space:]')
assert "#8077 the restart dispatch if: carries exactly one || (got $DISP_OR_N)" "[[ '$DISP_OR_N' -eq 1 ]]"

# (v) Every mode classify_liveness_mode can print — derived from the classifier, never listed
# here — has a probe `case` arm. `healthy` is excluded: it is handled by the `if` branch before
# the case (asserted to exist below). The derived-set floor runs BEFORE the loop, so a broken
# derivation (zero modes) cannot pass by iterating nothing.
MODES=$(grep -v '^[[:space:]]*#' "$CLASSIFIER" | grep -oE 'echo "[a-z_]+"' | sed -E 's/^echo "([a-z_]+)"$/\1/' | sort -u | grep -vx 'healthy') || true
MODE_N=$(printf '%s\n' "$MODES" | grep -c .) || true
assert "#8077 classifier modes derived excluding healthy (>=7, got $MODE_N: $(tr '\n' ' ' <<<"$MODES"))" "[[ '$MODE_N' -ge 7 ]]"
for m in $MODES; do
  assert "#8077 the probe case has an arm for classifier mode '$m' (else *) → probe_unavailable)" \
    "grep -qE '^ *${m}\\)' '$CASE_NC'"
done
DEFAULT_ARM=$(awk '/^ *\*\)/{f=1} f{print} f && /;;/{exit}' "$CASE_NC")
assert "#6374 the probe case's *) default arm still exists and maps to probe_unavailable" \
  "grep -qF 'last_mode=\"probe_unavailable\"' <<<\"\$DEFAULT_ARM\""
assert "#8077 the healthy mode is handled by the if [[ \"\$MODE\" == \"healthy\" ]] branch" \
  "grep -qF 'if [[ \"\$MODE\" == \"healthy\" ]]; then' '$PROBE_NC'"

# Declaration row (Guard 1 #6): web_quiesced_since is read by the post-loop record_failure guard and
# by the output block, so it must be declared on the SAME line as fail_mode="" — OUTSIDE
# `if [[ -z "$fail_mode" ]]`. Declared inside that block, the secret_unset path never assigns it and
# the output block's read under `set -u` kills the step before it writes failure_mode. (The executed
# rows in (g) are what catch the mutation; this row names the invariant.)
DECL_LN=$(grep -nF 'fail_mode=""; fail_detail=""' "$PROBE_NC" | sed -n '1p' | cut -d: -f1) || true
assert "#8077 the fail_mode=\"\" declaration line was located (non-vacuity)" "[[ -n '$DECL_LN' ]]"
DECL_TXT=$(sed -n "${DECL_LN:-0}p" "$PROBE_NC" 2>/dev/null) || true
assert "#8077 web_quiesced_since=\"\" is declared on the fail_mode=\"\" line" \
  "grep -qF 'web_quiesced_since=\"\"' <<<\"\$DECL_TXT\""
FIRST_WQ_LN=$(grep -nE 'web_quiesced_since=' "$PROBE_NC" | sed -n '1p' | cut -d: -f1) || true
assert "#8077 no web_quiesced_since= assignment precedes that declaration (first at ${FIRST_WQ_LN:-none}, decl ${DECL_LN:-none})" \
  "[[ -n '$FIRST_WQ_LN' && '$FIRST_WQ_LN' == '$DECL_LN' ]]"

# (vi) The disabled-unattributed alarm has its own file-issue arm — it must never fall to the
# file-issue step's `*)` default, which maps to the `down` class (a false [ci/inngest-down] P1 that
# also claims a restart this workflow never dispatches for that mode).
# shellcheck disable=SC2034  # read inside the assert eval string below
FILE_CASE_NC=$(awk '/^      - name: File or comment tracking issue \(failure\)/{f=1; next} f && /^ *case "\$FAIL_MODE" in$/{g=1; next} g && /^ *esac$/{exit} g' "$WF_NC")
assert "#8077 the file-issue step's case \"\$FAIL_MODE\" block was located (non-vacuity)" \
  "grep -qE '^ *\\*\\) +ISSUE_CLASS=\"down\"' <<<\"\$FILE_CASE_NC\""
assert "#8077 the file-issue step routes inngest_disabled_unattributed to its own class (not *) → down)" \
  "grep -qE '^ *inngest_disabled_unattributed\\) +ISSUE_CLASS=\"disabled-unattributed\"' <<<\"\$FILE_CASE_NC\""
assert "#8077 the disabled-unattributed issue title carries [ci/inngest-disabled-unattributed] and remedy op=rollback" \
  "grep -qF 'ISSUE_TITLE=\"[ci/inngest-disabled-unattributed]' '$WF_NC' && awk '/ISSUE_CLASS\" == \"disabled-unattributed\"/{f=1} f&&/op=rollback/{print; exit}' '$WF_NC' | grep -c . >/dev/null"
# (vii) The Sentry check-in is `ok` only when the no-live-scheduler alarm did not fire.
# shellcheck disable=SC2034  # read inside the assert eval string below
CHECKIN_NC=$(grep -E '^ *status: \$\{\{ \(steps\.effmode\.outcome' "$WF_NC" | sed -n '1p')
assert "#8077 the Sentry check-in status expression was located (non-vacuity)" "[[ -n \"\$CHECKIN_NC\" ]]"
assert "#8077 the Sentry check-in ok requires steps.nolive.outputs.alarm != 'true'" \
  "grep -qF \"steps.effmode.outcome == 'success' && steps.nolive.outputs.alarm != 'true' && (\" <<<\"\$CHECKIN_NC\""

# --- (g) THE PROBE STEP AND THE NOLIVE STEP, EXECUTED (#8077 review) ---------------------------
# The rows in (f) assert TEXT, and the panel drove four workflow mutations through them that all
# stayed green: W1 the quiesced arm's body replaced by `last_mode="inngest_down"`, W2 the arm
# calling record_failure, W3 the web_quiesced_since declaration moved into a comment, W4 the
# post-loop guard reverted to `[[ "$healthy" == "no" ]] && record_failure`. So the real `run:`
# blocks are extracted by their step anchors and EXECUTED the way Actions runs them
# (`bash --noprofile --norc -eo pipefail`), against a stub curl serving scripted (code, body)
# sequences, the REAL classifier at the path the step sources, and a fake $GITHUB_OUTPUT.
extract_run() { # $1 = awk regex of the step's first line; prints the de-indented run: body
  awk -v start="$1" '$0 ~ start {f=1; next} f && /^      - /{exit} f' "$WF" \
    | awk '/^        run: \|$/{g=1; next} g' | sed 's/^          //'
}
PROBE_BODY="$(mktemp)"; SCRATCH+=("$PROBE_BODY")
extract_run '^      - id: probe$' > "$PROBE_BODY"
PROBE_BODY_N=$(wc -l < "$PROBE_BODY" | tr -d '[:space:]')
assert "#8077 the probe step's run body extracted non-vacuously (>100 lines, got $PROBE_BODY_N)" "[[ '$PROBE_BODY_N' -gt 100 ]]"
# The step writes its body to a fixed /tmp path; redirect it into scratch (and prove it was there).
PROBE_WS="$(mktemp -d)"; SCRATCH+=("$PROBE_WS")
HB_N=$(grep -cF '/tmp/health-body' "$PROBE_BODY") || true
assert "#8077 the probe body names its /tmp/health-body scratch (>=2 uses, got $HB_N)" "[[ '$HB_N' -ge 2 ]]"
sed -i "s#/tmp/health-body#$PROBE_WS/health-body#g" "$PROBE_BODY"
mkdir -p "$PROBE_WS/scripts" "$PROBE_WS/bin"
cp "$REPO_ROOT/scripts/inngest-liveness-classify.sh" "$PROBE_WS/scripts/"
mkdir -p "$PROBE_WS/scripts/lib" && cp "$REPO_ROOT/scripts/lib/bearer-curl.sh" "$PROBE_WS/scripts/lib/"  # the probe step sources it from $GITHUB_WORKSPACE (ADR-280)
cat > "$PROBE_WS/bin/curl" <<'STUB'
#!/usr/bin/env bash
# Serve the Nth scripted response (or the last one) — $SEQ_DIR/<n>.code + <n>.body.
n=$(( $(cat "$SEQ_DIR/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$SEQ_DIR/calls"
k=$n; while [[ ! -f "$SEQ_DIR/$k.code" && $k -gt 1 ]]; do k=$((k - 1)); done
out=""; prev=""
for a in "$@"; do [[ "$prev" == "-o" ]] && out="$a"; prev="$a"; done
[[ -n "$out" ]] && cat "$SEQ_DIR/$k.body" > "$out"
cat "$SEQ_DIR/$k.code"
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$PROBE_WS/bin/sleep"
printf '#!/usr/bin/env bash\ncat >/dev/null; echo "SHA2-256(stdin)= 00"\n' > "$PROBE_WS/bin/openssl"
chmod +x "$PROBE_WS/bin/curl" "$PROBE_WS/bin/sleep" "$PROBE_WS/bin/openssl"

PROBE_RC=0; PROBE_OUT=""; PROBE_CALLS=0
run_probe() { # $1 = "secrets"|"nosecrets"; then pairs: <code> <body> ... served in order
  local mode="$1"; shift
  local seq out i=0; seq="$(mktemp -d)"; out="$(mktemp)"; SCRATCH+=("$seq" "$out")
  while [[ $# -ge 2 ]]; do i=$((i + 1)); printf '%s' "$1" > "$seq/$i.code"; printf '%s' "$2" > "$seq/$i.body"; shift 2; done
  PROBE_RC=0
  (
    export GITHUB_OUTPUT="$out" GITHUB_WORKSPACE="$PROBE_WS" SEQ_DIR="$seq" PATH="$PROBE_WS/bin:$PATH"
    if [[ "$mode" == secrets ]]; then export WEBHOOK_DEPLOY_SECRET=x CF_ACCESS_CLIENT_ID=x CF_ACCESS_CLIENT_SECRET=x
    else unset WEBHOOK_DEPLOY_SECRET CF_ACCESS_CLIENT_ID CF_ACCESS_CLIENT_SECRET; fi
    bash --noprofile --norc -eo pipefail "$PROBE_BODY"
  ) >/dev/null 2>&1 || PROBE_RC=$?
  PROBE_OUT="$out"; PROBE_CALLS=$(cat "$seq/calls" 2>/dev/null || echo 0)
}
# Prints the LAST value written for key $1, or the literal <absent> when the key was never written.
out_val() {
  if grep -qE "^$1=" "$PROBE_OUT" 2>/dev/null; then grep -E "^$1=" "$PROBE_OUT" | tail -1 | cut -d= -f2-; else printf '<absent>'; fi
}

B_Q='inngest-inventory: QUIESCED host_id=soleur-web-1 unit=inactive enabled=disabled quiesced_since=1789000000 capture=present rebooted_since_quiesce=false — deliberate stop+disable (op=quiesce-web); no restart'
B_Q_NOSINCE='inngest-inventory: QUIESCED host_id=soleur-web-1 unit=inactive enabled=disabled — deliberate stop+disable (op=quiesce-web); no restart'
B_F='inngest-inventory: FATAL host_id=soleur-web-1 /v0/gql functions query failed or non-array (errors=["connection refused"]); is inngest-server.service up?'
B_U='inngest-inventory: DISABLED_UNATTRIBUTED host_id=soleur-web-1 unit=inactive enabled=disabled — scheduler disabled with no valid quiesce marker; not a deliberate quiesce; dispatch op=rollback'
B_OK='{"functions":["cron-a"],"event_names":[],"armed_reminders":[],"durability_state":"durable","host_id":"soleur-web-1"}'

run_probe secrets 503 "$B_Q"
assert "#8077 probe EXECUTED: QUIESCED body → rc 0 (got $PROBE_RC)" "[[ '$PROBE_RC' -eq 0 ]]"
assert "#8077 probe EXECUTED: QUIESCED body → failure_mode='' (got '$(out_val failure_mode)')" "[[ \"\$(out_val failure_mode)\" == '' ]]"
assert "#8077 probe EXECUTED: QUIESCED body → web_quiesced_since=1789000000 (got '$(out_val web_quiesced_since)')" "[[ \"\$(out_val web_quiesced_since)\" == '1789000000' ]]"
assert "#8077 probe EXECUTED: QUIESCED breaks the retry loop (1 curl, got $PROBE_CALLS)" "[[ '$PROBE_CALLS' -eq 1 ]]"

run_probe secrets 503 "$B_Q_NOSINCE"
assert "#8077 probe EXECUTED: QUIESCED line without a parseable since → web_quiesced_since=unknown (got '$(out_val web_quiesced_since)')" "[[ \"\$(out_val web_quiesced_since)\" == 'unknown' ]]"
assert "#8077 probe EXECUTED: …and still failure_mode='' (got '$(out_val failure_mode)')" "[[ \"\$(out_val failure_mode)\" == '' ]]"

run_probe secrets 503 "${B_Q}"$'\n'"${B_Q/1789000000/1799999999}"
assert "#8077 probe EXECUTED: since is read from the FIRST QUIESCED line (got '$(out_val web_quiesced_since)')" "[[ \"\$(out_val web_quiesced_since)\" == '1789000000' ]]"

run_probe secrets 500 "$B_F"
assert "#8077 probe EXECUTED: FATAL body → failure_mode=inngest_down (got '$(out_val failure_mode)', rc $PROBE_RC)" "[[ \"\$(out_val failure_mode)\" == 'inngest_down' && '$PROBE_RC' -eq 0 ]]"
assert "#8077 probe EXECUTED: FATAL body → web_quiesced_since='' (got '$(out_val web_quiesced_since)')" "[[ \"\$(out_val web_quiesced_since)\" == '' ]]"
assert "#8077 probe EXECUTED: FATAL retried 3 times (got $PROBE_CALLS)" "[[ '$PROBE_CALLS' -eq 3 ]]"

run_probe secrets 503 "$B_U"
assert "#8077 probe EXECUTED: DISABLED_UNATTRIBUTED → failure_mode=inngest_disabled_unattributed (got '$(out_val failure_mode)')" "[[ \"\$(out_val failure_mode)\" == 'inngest_disabled_unattributed' ]]"
assert "#8077 probe EXECUTED: DISABLED_UNATTRIBUTED → web_quiesced_since='' (got '$(out_val web_quiesced_since)')" "[[ \"\$(out_val web_quiesced_since)\" == '' ]]"

run_probe nosecrets 200 "$B_OK"
assert "#8077 probe EXECUTED: secrets unset → rc 0 (got $PROBE_RC)" "[[ '$PROBE_RC' -eq 0 ]]"
assert "#8077 probe EXECUTED: secrets unset → failure_mode=secret_unset, no curl (got '$(out_val failure_mode)', calls $PROBE_CALLS)" "[[ \"\$(out_val failure_mode)\" == 'secret_unset' && '$PROBE_CALLS' -eq 0 ]]"
assert "#8077 probe EXECUTED: secrets unset → web_quiesced_since written empty (got '$(out_val web_quiesced_since)')" "[[ \"\$(out_val web_quiesced_since)\" == '' ]]"

run_probe secrets 500 "$B_F" 503 "$B_Q"
assert "#8077 probe EXECUTED: FATAL then QUIESCED → failure_mode='' (got '$(out_val failure_mode)')" "[[ \"\$(out_val failure_mode)\" == '' ]]"
assert "#8077 probe EXECUTED: FATAL then QUIESCED → web_quiesced_since=1789000000 (got '$(out_val web_quiesced_since)')" "[[ \"\$(out_val web_quiesced_since)\" == '1789000000' ]]"

run_probe secrets 200 "$B_OK"
assert "#8077 probe EXECUTED: healthy body → failure_mode='' and web_quiesced_since='' (got '$(out_val failure_mode)'/'$(out_val web_quiesced_since)')" \
  "[[ \"\$(out_val failure_mode)\" == '' && \"\$(out_val web_quiesced_since)\" == '' && '$PROBE_CALLS' -eq 1 ]]"
# PROBE HARNESS CANARY: a wrong expectation must fail, then subtract.
_P_P=$PASS; _P_F=$FAIL
run_probe secrets 500 "$B_F"
assert "probe harness canary: FATAL must NOT read as failure_mode='' (expected FAIL below)" "[[ \"\$(out_val failure_mode)\" == '' ]]"
if [[ "$FAIL" -ne $((_P_F + 1)) || "$PASS" -ne "$_P_P" ]]; then
  echo "  FATAL: run_probe/out_val do not observe the executed step — every executed probe row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (probe harness canary OK — deliberate FAIL above is expected and subtracted)"

# The nolive step: alarm iff web quiesced AND the dedicated host is not healthy AND the quiesce is
# older than the grace (or its epoch is unknown). It must ALWAYS write alarm=true|false.
NOLIVE_BODY="$(mktemp)"; SCRATCH+=("$NOLIVE_BODY")
extract_run '^        id: nolive$' > "$NOLIVE_BODY"
NOLIVE_N=$(wc -l < "$NOLIVE_BODY" | tr -d '[:space:]')
assert "#8077 the nolive step's run body extracted non-vacuously (>10 lines, got $NOLIVE_N)" "[[ '$NOLIVE_N' -gt 10 ]]"
GRACE=$(awk '/^        id: nolive$/{f=1; next} f && /^      - /{exit} f && /^ +INNGEST_QUIESCE_GRACE_MIN: /{print $2; exit}' "$WF" | tr -d "'\"")
assert "#8077 the nolive step's env pins INNGEST_QUIESCE_GRACE_MIN: 60 (got '${GRACE:-<none>}')" "[[ '$GRACE' == '60' ]]"
NOW_S=$(date -u +%s)
nolive_case() { # $1 desc, $2 WEB_QUIESCED_SINCE, $3 DEDICATED_VERDICT, $4 expected alarm
  local out got; out="$(mktemp)"; SCRATCH+=("$out")
  ( export GITHUB_OUTPUT="$out" WEB_QUIESCED_SINCE="$2" DEDICATED_VERDICT="$3" INNGEST_QUIESCE_GRACE_MIN="$GRACE"
    bash --noprofile --norc -eo pipefail "$NOLIVE_BODY" ) >/dev/null 2>&1
  got="$(grep -E '^alarm=' "$out" 2>/dev/null | tail -1 | cut -d= -f2-)"
  assert "#8077 nolive EXECUTED: $1 → alarm=$4 (got '${got:-<absent>}')" "[[ '$got' == '$4' ]]"
}
OLD=$((NOW_S - 2 * 3600)); FRESH=$((NOW_S - 10 * 60))
nolive_case "quiesced 2h ago + dedicated stopped-by-brake"   "$OLD"   "stopped-by-brake"  true
nolive_case "quiesced 2h ago + dedicated probe-unavailable"  "$OLD"   "probe-unavailable" true
nolive_case "quiesced 2h ago + dedicated verdict empty"      "$OLD"   ""                  true
nolive_case "quiesced 2h ago + dedicated not-serving"        "$OLD"   "not-serving"       true
nolive_case "quiesced 10m ago (within grace) + brake"        "$FRESH" "stopped-by-brake"  false
nolive_case "quiesced 2h ago + dedicated healthy"            "$OLD"   "healthy"           false
nolive_case "quiesce epoch unknown + brake"                  "unknown" "stopped-by-brake" true
nolive_case "web not quiesced (since '') + brake"            ""       "stopped-by-brake"  false
# #13534: awaiting-resume is NOT healthy — a host refusing every start runs no crons.
nolive_case "quiesced 2h ago + dedicated awaiting-resume"    "$OLD"   "awaiting-resume"   true
# #8846: an EMPTY verdict is a consumer that failed, not a host that is down — the detail (which
# becomes the no-live-scheduler issue body) must say NOT MEASURED, while the alarm still fires.
NL_OUT="$(mktemp)"; SCRATCH+=("$NL_OUT")
( export GITHUB_OUTPUT="$NL_OUT" WEB_QUIESCED_SINCE="$OLD" DEDICATED_VERDICT="" INNGEST_QUIESCE_GRACE_MIN="$GRACE"
  bash --noprofile --norc -eo pipefail "$NOLIVE_BODY" ) >/dev/null 2>&1
# shellcheck disable=SC2034  # read inside the assert eval string below
NL_DETAIL="$(grep -E '^detail=' "$NL_OUT" 2>/dev/null | tail -1 | cut -d= -f2-)"
assert "#8846 nolive EXECUTED: empty verdict -> detail says 'dedicated host NOT MEASURED' (got '${NL_DETAIL:0:60}…')" \
  "grep -qF 'dedicated host NOT MEASURED — the dedicated-host consumer failed' <<<\"\$NL_DETAIL\""
# #13534 review W11: awaiting-resume's remedy is op=resume, never op=rollback (log and the remedy output).
NL_AR="$(mktemp)"; SCRATCH+=("$NL_AR"); NL_AR_LOG="$(mktemp)"; SCRATCH+=("$NL_AR_LOG")
( export GITHUB_OUTPUT="$NL_AR" WEB_QUIESCED_SINCE="$OLD" DEDICATED_VERDICT=awaiting-resume INNGEST_QUIESCE_GRACE_MIN="$GRACE"
  bash --noprofile --norc -eo pipefail "$NOLIVE_BODY" ) >"$NL_AR_LOG" 2>&1
NL_AR_REMEDY='approve or dispatch op=resume, named in the [ci/inngest-dedicated-host] issue (the environment approval is owner-only)'
assert "#13534 nolive EXECUTED: awaiting-resume -> remedy '$NL_AR_REMEDY', no op=rollback" \
  "grep -qxF 'remedy=$NL_AR_REMEDY' '$NL_AR' && grep -qF 'Remedy: $NL_AR_REMEDY.' '$NL_AR_LOG' && [[ \$(grep -c 'op=rollback' '$NL_AR_LOG') -eq 0 ]]"
# #7674 review R3: a standing brake files no [ci/inngest-dedicated-host] issue, so its remedy names #7674
# and the cutover window instead of pointing at an issue that does not exist.
NL_BR="$(mktemp)"; SCRATCH+=("$NL_BR")
( export GITHUB_OUTPUT="$NL_BR" WEB_QUIESCED_SINCE="$OLD" DEDICATED_VERDICT=stopped-by-brake INNGEST_QUIESCE_GRACE_MIN="$GRACE"
  bash --noprofile --norc -eo pipefail "$NOLIVE_BODY" ) >/dev/null 2>&1
assert "#7674 nolive EXECUTED: stopped-by-brake -> remedy names #7674 and the cutover window, never the [ci/inngest-dedicated-host] issue" \
  "grep -qxF 'remedy=the dedicated host is held by a standing brake tracked by #7674, which only a cutover window releases; dispatch op=rollback to re-arm the web scheduler' '$NL_BR' && [[ \$(grep -c 'ci/inngest-dedicated-host' '$NL_BR') -eq 0 ]]"
_N_P=$PASS; _N_F=$FAIL
nolive_case "harness canary: a wrong expectation MUST fail (expected FAIL below)" "$OLD" "healthy" true
if [[ "$FAIL" -ne $((_N_F + 1)) || "$PASS" -ne "$_N_P" ]]; then
  echo "  FATAL: nolive_case does not observe the executed step — every nolive row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (nolive harness canary OK — deliberate FAIL above is expected and subtracted)"
assert "#8077 the no-live-scheduler issue step keys on steps.nolive.outputs.alarm == 'true' and labels action-required" \
  "awk '/^      - name: File or comment no-live-scheduler issue/{f=1} f&&/^      - name: /&&!/no-live-scheduler issue/{exit} f' '$WF_NC' | grep -cF >/dev/null \"if: always() && steps.nolive.outputs.alarm == 'true'\" && grep -qF '[ci/inngest-no-live-scheduler]' '$WF_NC'"
assert "#8077 a close step closes [ci/inngest-no-live-scheduler] on alarm == 'false'" \
  "grep -qF \"steps.nolive.outputs.alarm == 'false'\" '$WF_NC'"

# --- (h) #13534/#13660: THE DEDICATED FAMILY'S `if:`s, EVALUATED ---------------------------------
# The producer gate is `steps.checkout.outcome == 'success'` on the dedicated step only (CTO ruling
# R2); its four consumers stay unchanged and must read FALSE when it is skipped. Evaluated with the
# repo's Actions-expression interpreter (plugins/soleur/test/lib/gha-expr.py) over the steps as YAML
# parses them — not over grep'd text — so a consumer rewritten into a skip-unsafe shape reddens.
EXPRLIB="$REPO_ROOT/plugins/soleur/test/lib/gha-expr.py"
# if_eval reads "label<TAB>step<TAB>expected<TAB>ctx-json" rows on stdin and prints
# "label<TAB>got<TAB>expected". A step is found by its `id`, else by a `name` prefix, and must resolve
# to exactly one step of job `probe` (anything else prints __unresolved:<n>, which fails the row).
if_eval() {
  python3 -I -c '
import sys, json, importlib.util, yaml
wf, lib = sys.argv[1], sys.argv[2]
sp = importlib.util.spec_from_file_location("gha_expr", lib); ge = importlib.util.module_from_spec(sp); sp.loader.exec_module(ge)
steps = yaml.safe_load(open(wf))["jobs"]["probe"]["steps"]
for line in sys.stdin:
    line = line.rstrip("\n")
    if not line:
        continue
    label, key, want, ctx = line.split("\t", 3)
    hits = [st for st in steps if st.get("id") == key or str(st.get("name", "")).startswith(key)]
    if len(hits) != 1:
        got = "__unresolved:%d" % len(hits)
    elif "if" not in hits[0]:
        got = "__noif"
    else:
        try:
            got = ge.evaluate("if", str(hits[0]["if"]), json.loads(ctx))
        except Exception as e:
            got = "__error:" + str(e).replace("\t", " ")
    print("%s\t%s\t%s" % (label, got, want))
' "$WF" "$EXPRLIB"
}
IFV=0
if_rows() { # stdin: if_eval rows; asserts each
  local label got want
  while IFS=$'\t' read -r label got want; do
    IFV=$((IFV + 1))
    assert "#13660 if: $label -> $want (got '$got')" "[[ '$got' == '$want' ]]"
  done < <(if_eval)
}
S_BRAKE='Note the known brake'; S_FILER='File or comment dedicated-host issue'
S_CRASH='Dedicated-host consumer crashed'; S_CLOSE='Auto-close dedicated-host issue'
S_CBCLOSE='Auto-close dedicated-host consumer-broken issue'
S_NLCLOSE='Auto-close no-live-scheduler issue'
C_NL_OK='{"steps.nolive.outputs.alarm":"false","steps.probe.outcome":"success","steps.probe.outputs.failure_mode":""}'
C_NL_UNMEASURED='{"steps.nolive.outputs.alarm":"false","steps.probe.outcome":"success","steps.probe.outputs.failure_mode":"probe_unavailable"}'
C_CANCEL='{"__job_status":"cancelled","steps.checkout.outcome":"cancelled"}'
C_FAIL='{"__job_status":"failure","steps.checkout.outcome":"failure"}'
C_SKIP_FAIL='{"__job_status":"failure","steps.checkout.outcome":"failure","steps.dedicated.outcome":"skipped"}'
C_SKIP_CANCEL='{"__job_status":"cancelled","steps.checkout.outcome":"cancelled","steps.dedicated.outcome":"skipped"}'
C_AR='{"steps.checkout.outcome":"success","steps.dedicated.outcome":"success","steps.dedicated.outputs.verdict":"awaiting-resume"}'
C_OK='{"steps.checkout.outcome":"success"}'
if_rows <<EOF
dedicated is false with checkout cancelled (job cancelled)	dedicated	false	$C_CANCEL
dedicated is false with checkout failure (job failure)	dedicated	false	$C_FAIL
dedicated runs with checkout success	dedicated	true	$C_OK
brake note is false with dedicated skipped (job failure)	$S_BRAKE	false	$C_SKIP_FAIL
filer is false with dedicated skipped (job failure)	$S_FILER	false	$C_SKIP_FAIL
crash is false with dedicated skipped (job failure)	$S_CRASH	false	$C_SKIP_FAIL
healthy close is false with dedicated skipped (job failure)	$S_CLOSE	false	$C_SKIP_FAIL
brake note is false with dedicated skipped (job cancelled)	$S_BRAKE	false	$C_SKIP_CANCEL
filer is false with dedicated skipped (job cancelled)	$S_FILER	false	$C_SKIP_CANCEL
crash is false with dedicated skipped (job cancelled)	$S_CRASH	false	$C_SKIP_CANCEL
healthy close is false with dedicated skipped (job cancelled)	$S_CLOSE	false	$C_SKIP_CANCEL
filer files verdict=awaiting-resume	$S_FILER	true	$C_AR
brake note is false for awaiting-resume	$S_BRAKE	false	$C_AR
healthy close is false for awaiting-resume	$S_CLOSE	false	$C_AR
crash fires when the dedicated step failed after a good checkout	$S_CRASH	true	{"__job_status":"failure","steps.checkout.outcome":"success","steps.dedicated.outcome":"failure"}
consumer-broken close is false with dedicated skipped (job failure)	$S_CBCLOSE	false	$C_SKIP_FAIL
consumer-broken close is false with dedicated skipped (job cancelled)	$S_CBCLOSE	false	$C_SKIP_CANCEL
consumer-broken close fires when the dedicated step succeeded (any verdict)	$S_CBCLOSE	true	$C_AR
consumer-broken close is false when the dedicated step failed	$S_CBCLOSE	false	{"__job_status":"failure","steps.checkout.outcome":"success","steps.dedicated.outcome":"failure"}
healthy close fires on verdict=healthy	$S_CLOSE	true	{"steps.checkout.outcome":"success","steps.dedicated.outcome":"success","steps.dedicated.outputs.verdict":"healthy"}
no-live close fires: alarm false, probe success, no failure mode	$S_NLCLOSE	true	$C_NL_OK
no-live close is false when the probe recorded failure_mode=probe_unavailable	$S_NLCLOSE	false	$C_NL_UNMEASURED
EOF
assert "#13660 dedicated-family if: rows dispatched (got $IFV)" "[[ '$IFV' -eq 22 ]]"
# HARNESS CANARY: a wrong expectation must FAIL, then subtract.
_I_P=$PASS; _I_F=$FAIL
if_rows <<EOF
harness canary: a wrong expectation MUST fail (expected FAIL below)	$S_FILER	false	$C_AR
EOF
if [[ "$FAIL" -ne $((_I_F + 1)) || "$PASS" -ne "$_I_P" ]]; then
  echo "  FATAL: if_rows does not compare against the evaluated if: — every if: row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (if_rows harness canary OK — deliberate FAIL above is expected and subtracted)"
# AC4: the not-serving filer's `if:` is byte-identical to its pre-#13534 text (it already admits any
# verdict other than '', healthy and stopped-by-brake, so awaiting-resume files through it).
assert "#13534 the not-serving filer's if: is byte-identical (awaiting-resume needs no if: change)" \
  "grep -qxF \"        if: always() && steps.dedicated.outputs.verdict != '' && steps.dedicated.outputs.verdict != 'healthy' && steps.dedicated.outputs.verdict != 'stopped-by-brake'\" '$WF'"
assert "#13660 the dedicated producer carries the literal checkout conjunct" \
  "awk '/^        id: dedicated\$/{f=1; next} f && /^ *if: /{print; exit}' '$WF' | grep -cxF \"        if: always() && steps.checkout.outcome == 'success'\" >/dev/null"

# T-D14: the cutover run-name the waiting-run filter depends on (CTO ruling R4).
CUTOVER_WF="$REPO_ROOT/.github/workflows/cutover-inngest.yml"
assert "#13534 cutover-inngest.yml carries exactly 'run-name: cutover-inngest \${{ inputs.op }}'" \
  "grep -qxF 'run-name: cutover-inngest \${{ inputs.op }}' '$CUTOVER_WF'"
assert "#13534 the dedicated arm keeps only waiting runs titled exactly 'cutover-inngest resume'" \
  "grep -qF 'select(.displayTitle == \"cutover-inngest resume\")' '$ARM_BODY'"
# R8(a): the waiting-run lookup is bounded — an unbounded stall inside the producer would replace
# awaiting-resume with a false consumer-broken filing. Comment-stripped, anchored on the call form,
# and the arm's ONLY `gh run list`.
# shellcheck disable=SC2034  # read inside the assert eval string below
WAIT_CODE="$(grep -vE '^[[:space:]]*#' "$ARM_BODY")"
assert "#13534 the waiting-run call is exactly once 'WAIT_JSON=\"\$(timeout 20 gh run list ', the arm's only gh run list" \
  "[[ \$(grep -cF 'WAIT_JSON=\"\$(timeout 20 gh run list --repo ' <<<\"\$WAIT_CODE\") -eq 1 && \$(grep -c 'gh run list' <<<\"\$WAIT_CODE\") -eq 1 ]]"

# T-D12 CENSUS (Guard 1 row 6): exactly ONE non-test caller passes a 5th argument (the evidence) to
# classify_dedicated_host — the workflow arm. A second caller passing a literal `seen` would grade
# awaiting-resume without evidence. The feeder keeps its 4-argument call.
# Code lines only (`^[^#]*`): prose such as "the classify_dedicated_host def (scripts/…) grades them"
# would otherwise read as five arguments.
FIVE_ARG_RE='^[^#]*classify_dedicated_host +[^ |;)]+ +[^ |;)]+ +[^ |;)]+ +[^ |;)]+ +[^ |;)]+'
FIVE_ARG_FILES="$(git -C "$REPO_ROOT" grep -lE "$FIVE_ARG_RE" -- '*.sh' '*.yml' '*.yaml' ':!*.test.sh' ':!scripts/inngest-dedicated-host-classify.sh' ':!knowledge-base/' 2>/dev/null || true)"
assert "#13534 census: exactly one non-test file passes a 5th argument to classify_dedicated_host, the workflow (got '$(tr '\n' ' ' <<<"$FIVE_ARG_FILES")')" \
  "[[ \"\$FIVE_ARG_FILES\" == '.github/workflows/scheduled-inngest-health.yml' ]]"
FIVE_ARG_N="$(grep -cE "$FIVE_ARG_RE" "$WF" || true)"
assert "#13534 census: the workflow has exactly one 5-argument call (got $FIVE_ARG_N)" "[[ '$FIVE_ARG_N' -eq 1 ]]"
assert "#13534 census: the heartbeat feeder's grading call keeps exactly 4 arguments" \
  "grep -qF 'SERVING=\"\$(classify_dedicated_host 1 \"\$sa\" \"\$hc\" \"\$cf\")\"' '$REPO_ROOT/scripts/inngest-probe-heartbeat-feeder.sh'"

# T-D15: the not-serving filer, EXECUTED under the strict gh stub. Its dedupe is title-filtered, so an
# open "consumer is broken" issue under the same label is NOT commented on (CTO ruling R1).
FILER_BODY="$(mktemp)"; SCRATCH+=("$FILER_BODY")
extract_run '^      - name: File or comment dedicated-host issue' > "$FILER_BODY"
FILER_N=$(wc -l < "$FILER_BODY" | tr -d '[:space:]')
assert "#13534 the not-serving filer's run body extracted non-vacuously (>15 lines, got $FILER_N)" "[[ '$FILER_N' -gt 15 ]]"
FILER_RC=0; FILER_BODIES=""; FILER_LOG=""
run_filer() { # $1 = issues JSON file; $2 = verdict (default awaiting-resume); $3 = issue-view rc (default 0); $4 = reopen rc (default 0)
  local ghargv bodies log; ghargv="$(mktemp)"; bodies="$(mktemp)"; log="$(mktemp)"; SCRATCH+=("$ghargv" "$bodies" "$log")
  FILER_RC=0
  ( export GH_TOKEN=x GH_REPO="$GH_REPO_FX" VERDICT="${2:-awaiting-resume}" DETAIL="NOT serving, and the cause is known" RUN_URL=https://example.invalid/run/1
    export STUB_GH_ARGV="$ghargv" STUB_GH_REPO="$GH_REPO_FX" STUB_GH_ISSUES="$1" STUB_GH_BODIES="$bodies" STUB_REFUSALS="$REFUSALS"
    export STUB_GH_RUNS="$GH_RUNS_NONE" STUB_GH_VIEW_RC="${3:-0}" STUB_GH_REOPEN_RC="${4:-0}" PATH="$STUB_DIR/bin:$PATH"
    bash --noprofile --norc -eo pipefail "$FILER_BODY" ) >"$log" 2>&1 || FILER_RC=$?
  FILER_BODIES="$bodies"; FILER_LOG="$log"
}
ISSUES_BROKEN="$(mktemp)"; SCRATCH+=("$ISSUES_BROKEN")
printf '[{"number":11,"title":"[ci/inngest-dedicated-host] Dedicated-host probe consumer is broken","labels":["ci/inngest-dedicated-host","action-required"]}]\n' > "$ISSUES_BROKEN"
ISSUES_NOTSERVING="$(mktemp)"; SCRATCH+=("$ISSUES_NOTSERVING")
# #12's body last reported a THIRD verdict, so both the awaiting-resume and not-serving runs below are a change.
printf '[{"number":11,"title":"[ci/inngest-dedicated-host] Dedicated-host probe consumer is broken","labels":["ci/inngest-dedicated-host"]},{"number":12,"title":"[ci/inngest-dedicated-host] Dedicated inngest host is not serving","labels":["ci/inngest-dedicated-host","action-required"],"body":"verdict: `probe-unavailable`\\n\\nolder detail"}]\n' > "$ISSUES_NOTSERVING"
# X2 fixtures: #12 already reports awaiting-resume (SAME), or reports not-serving on its FIRST line with an
# exact `verdict: \`awaiting-resume\`` line further down (DIFF: only the first line counts).
ISSUES_SAME="$(mktemp)"; SCRATCH+=("$ISSUES_SAME")
printf '[{"number":12,"title":"[ci/inngest-dedicated-host] Dedicated inngest host is not serving","labels":["ci/inngest-dedicated-host"],"body":"verdict: `awaiting-resume`\\n\\nolder detail"}]\n' > "$ISSUES_SAME"
ISSUES_DIFF="$(mktemp)"; SCRATCH+=("$ISSUES_DIFF")
printf '[{"number":12,"title":"[ci/inngest-dedicated-host] Dedicated inngest host is not serving","labels":["ci/inngest-dedicated-host"],"body":"verdict: `not-serving`\\n\\nverdict: `awaiting-resume`\\nolder detail"}]\n' > "$ISSUES_DIFF"
run_filer "$ISSUES_BROKEN"
assert "#13534 filer EXECUTED facing an open consumer-broken issue: gh issue create, no comment (rc $FILER_RC)" \
  "[[ \$(grep -c '^=== issue create num= title=\[ci/inngest-dedicated-host\] Dedicated inngest host is not serving\$' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue comment' '$FILER_BODIES') -eq 0 && '$FILER_RC' -eq 0 ]]"
run_filer "$ISSUES_NOTSERVING"
assert "#13534 filer EXECUTED facing an open not-serving issue: gh issue comment on #12, no create (rc $FILER_RC)" \
  "[[ \$(grep -c '^=== issue comment num=12 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue create' '$FILER_BODIES') -eq 0 && '$FILER_RC' -eq 0 ]]"
# The body is refreshed to the CURRENT verdict alongside the comment: exactly one edit, of #12 only.
assert "#13534 …and refreshes that issue's body: exactly one gh issue edit, of #12" \
  "[[ \$(grep -c '^=== issue edit num=12 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue edit' '$FILER_BODIES') -eq 1 ]]"
# The footer follows the verdict: awaiting-resume names op=resume, never the brake/cutover-window text.
assert "#13534 awaiting-resume footer: 'The recovery is op=resume, named above.' and no standing-rollback-flag sentence" \
  "grep -qF 'cannot reach 10.0.1.40. The recovery is op=resume, named above.' '$FILER_BODIES' && [[ \$(grep -c 'standing rollback flag' '$FILER_BODIES') -eq 0 ]]"
# X2: act on a verdict CHANGE only (a standing outage used to comment every 15 minutes).
# Same verdict, changed detail (#12's body still carries the older detail): the body is refreshed
# with an edit — which notifies nobody — and no comment is posted.
run_filer "$ISSUES_SAME"
assert "#7674 filer EXECUTED, same verdict but a changed detail: exactly one edit of #12, no comment, no create, the ::notice:: (rc $FILER_RC)" \
  "[[ \$(grep -c '^=== issue edit num=12 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 1 && '$FILER_RC' -eq 0 ]] && grep -qF '::notice::#7674 dedicated-host issue #12 already reports verdict=awaiting-resume; no comment' '$FILER_LOG'"
# Same verdict AND same body: #12 carries exactly the body this run would write, except its `Run:`
# line names an older run. Built from the filer's own created body, so it tracks any footer change.
# The body is edited on every run (E3), so this still edits — the verdict gate keeps the comment off.
run_filer "$GH_ISSUES_NONE"
IDENT_BODY="$(sed '1d' "$FILER_BODIES" | sed 's|^Run: .*|Run: https://example.invalid/run/0|')"
ISSUES_IDENT="$(mktemp)"; SCRATCH+=("$ISSUES_IDENT")
jq -n --arg b "$IDENT_BODY" '[{number: 12, title: "[ci/inngest-dedicated-host] Dedicated inngest host is not serving", labels: ["ci/inngest-dedicated-host"], body: $b}]' > "$ISSUES_IDENT"
run_filer "$ISSUES_IDENT"
assert "#7674 filer EXECUTED, same verdict and the same body but for its Run: line: one edit of #12 (edited every run), no comment, no create (rc $FILER_RC)" \
  "grep -qF 'verdict: \`awaiting-resume\`' '$ISSUES_IDENT' && [[ \$(grep -c '^=== issue edit num=12 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 1 && '$FILER_RC' -eq 0 ]] && grep -qF '::notice::#7674 dedicated-host issue #12 already reports verdict=awaiting-resume; no comment' '$FILER_LOG'"
run_filer "$ISSUES_DIFF"
assert "#7674 filer EXECUTED, issue's FIRST line reports another verdict: exactly one comment and one edit of #12" \
  "[[ \$(grep -c '^=== issue comment num=12 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue edit num=12 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 2 && '$FILER_RC' -eq 0 ]]"
run_filer "$ISSUES_SAME" awaiting-resume 1
assert "#7674 filer EXECUTED, the body read fails: it still comments on and edits #12 (fail toward visibility) and warns" \
  "[[ \$(grep -c '^=== issue comment num=12 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue edit num=12 ' '$FILER_BODIES') -eq 1 && '$FILER_RC' -eq 0 ]] && grep -qF '::warning::#7674 could not read issue #12 body (rc=1); commenting anyway' '$FILER_LOG'"
run_filer "$ISSUES_NOTSERVING" not-serving
assert "#13534 not-serving footer keeps the cutover-window sentence and #7674, never 'The recovery is op=resume'" \
  "grep -qF 'and a standing rollback flag is released only by a cutover window. Restoration is tracked by #7674.' '$FILER_BODIES' && [[ \$(grep -c 'The recovery is op=resume' '$FILER_BODIES') -eq 0 && '$FILER_RC' -eq 0 ]]"
# #7674 review R2: no OPEN not-serving issue, but one CLOSED within 24h (#14, e.g. by the brake note) is
# reopened and commented on instead of filing a fresh issue. #16, a consumer-broken issue closed as
# recently, must never be reopened (title filter); #15, closed 48h ago, is outside the window. Every
# issue carries the author shape gh returns for a workflow filing (read live 2026-12-07 from #13517:
# {"is_bot":true,"login":"app/github-actions"}) and stateReason COMPLETED unless $2 rewrites #14.
closed_fx() { # $1 = #14's closedAt offset (a `date -d` phrase); $2 = optional jq update applied to #14
  jq -n --arg r "$(date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ)" --arg o "$(date -u -d '-48 hours' +%Y-%m-%dT%H:%M:%SZ)" '
    {is_bot: true, login: "app/github-actions"} as $bot | [
    {number: 16, title: "[ci/inngest-dedicated-host] Dedicated-host probe consumer is broken", labels: ["ci/inngest-dedicated-host"], state: "closed", closedAt: $r, stateReason: "COMPLETED", author: $bot},
    ({number: 14, title: "[ci/inngest-dedicated-host] Dedicated inngest host is not serving", labels: ["ci/inngest-dedicated-host"], state: "closed", closedAt: $r, stateReason: "COMPLETED", author: $bot, body: "verdict: `awaiting-resume`\n\nolder detail"} | '"${2:-.}"'),
    {number: 15, title: "[ci/inngest-dedicated-host] Dedicated inngest host is not serving", labels: ["ci/inngest-dedicated-host"], state: "closed", closedAt: $o, stateReason: "COMPLETED", author: $bot, body: "verdict: `not-serving`"}]'
}
ISSUES_CLOSED_RECENT="$(mktemp)"; SCRATCH+=("$ISSUES_CLOSED_RECENT"); closed_fx '-2 hours' > "$ISSUES_CLOSED_RECENT"
ISSUES_CLOSED_OLD="$(mktemp)"; SCRATCH+=("$ISSUES_CLOSED_OLD"); closed_fx '-30 hours' > "$ISSUES_CLOSED_OLD"
run_filer "$ISSUES_CLOSED_RECENT"
assert "#7674 filer EXECUTED, the not-serving issue closed 2h ago: reopens #14, then one comment and one edit of it, no create (rc $FILER_RC)" \
  "[[ \$(grep -c '^=== issue reopen num=14 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue comment num=14 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue edit num=14 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 3 && '$FILER_RC' -eq 0 ]] && grep -qF '::notice::#7674 reopened dedicated-host issue #14 (closed within the last 24h)' '$FILER_LOG'"
run_filer "$ISSUES_CLOSED_OLD"
assert "#7674 filer EXECUTED, every not-serving issue closed over 24h ago: files a new issue, reopens nothing (rc $FILER_RC)" \
  "[[ \$(grep -c '^=== issue create num= ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 1 && '$FILER_RC' -eq 0 ]]"
# #7674 review Q2: a deliberate "not planned" close, or an issue a human filed, is never reopened.
ISSUES_CLOSED_NP="$(mktemp)"; SCRATCH+=("$ISSUES_CLOSED_NP"); closed_fx '-2 hours' '.stateReason = "NOT_PLANNED"' > "$ISSUES_CLOSED_NP"
run_filer "$ISSUES_CLOSED_NP"
assert "#7674 filer EXECUTED, #14 closed 2h ago as NOT_PLANNED: not reopened, a new issue is filed (rc $FILER_RC)" \
  "grep -qF 'NOT_PLANNED' '$ISSUES_CLOSED_NP' && [[ \$(grep -c '^=== issue create num= ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 1 && '$FILER_RC' -eq 0 ]]"
ISSUES_CLOSED_HUMAN="$(mktemp)"; SCRATCH+=("$ISSUES_CLOSED_HUMAN"); closed_fx '-2 hours' '.author = {is_bot: false, login: "some-operator"}' > "$ISSUES_CLOSED_HUMAN"
run_filer "$ISSUES_CLOSED_HUMAN"
assert "#7674 filer EXECUTED, #14 closed 2h ago but filed by a human: not reopened, a new issue is filed (rc $FILER_RC)" \
  "grep -qF 'some-operator' '$ISSUES_CLOSED_HUMAN' && [[ \$(grep -c '^=== issue create num= ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 1 && '$FILER_RC' -eq 0 ]]"
ISSUES_CLOSED_BOTSPELL="$(mktemp)"; SCRATCH+=("$ISSUES_CLOSED_BOTSPELL"); closed_fx '-2 hours' '.author = {is_bot: true, login: "github-actions[bot]"}' > "$ISSUES_CLOSED_BOTSPELL"
run_filer "$ISSUES_CLOSED_BOTSPELL"
assert "#7674 filer EXECUTED, #14 closed 2h ago and authored as 'github-actions[bot]' (the repo idiom's third spelling): reopened (rc $FILER_RC)" \
  "grep -qF 'github-actions[bot]' '$ISSUES_CLOSED_BOTSPELL' && [[ \$(grep -c '^=== issue reopen num=14 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue create' '$FILER_BODIES') -eq 0 && '$FILER_RC' -eq 0 ]]"
run_filer "$ISSUES_CLOSED_RECENT" awaiting-resume 0 1
assert "#7674 filer EXECUTED, the reopen of #14 fails: warns and files a new issue, no comment or edit (rc $FILER_RC)" \
  "[[ \$(grep -c '^=== issue reopen num=14 ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue create num= ' '$FILER_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$FILER_BODIES') -eq 2 && '$FILER_RC' -eq 0 ]] && grep -qF '::warning::#7674 could not reopen issue #14 — filing a new one' '$FILER_LOG'"

# #13534 review W5/W6: the brake note's not-serving close and the consumer-broken close, EXECUTED under
# the strict gh stub against ONE fixture holding both titles (#11 consumer-broken, #12 not-serving):
# each step closes exactly its own title and never the other.
BRAKE_BODY="$(mktemp)"; SCRATCH+=("$BRAKE_BODY")
extract_run '^      - name: Note the known brake' > "$BRAKE_BODY"
CBCLOSE_BODY="$(mktemp)"; SCRATCH+=("$CBCLOSE_BODY")
extract_run '^      - name: Auto-close dedicated-host consumer-broken issue' > "$CBCLOSE_BODY"
assert "#13534 the brake note and consumer-broken close run bodies extracted (each >=4 lines; got $(grep -c . "$BRAKE_BODY")/$(grep -c . "$CBCLOSE_BODY"))" \
  "[[ \$(grep -c . '$BRAKE_BODY') -ge 4 && \$(grep -c . '$CBCLOSE_BODY') -ge 4 ]]"
STEP_RC=0; STEP_BODIES=""; STEP_LOG=""
run_gh_step() { # $1 = extracted run body, $2 = open-issues JSON file, then KEY=VAL env overrides
  local body="$1" issues="$2" ghargv bodies log; shift 2
  ghargv="$(mktemp)"; bodies="$(mktemp)"; log="$(mktemp)"; SCRATCH+=("$ghargv" "$bodies" "$log")
  STEP_RC=0
  ( export GH_TOKEN=x GH_REPO="$GH_REPO_FX" FLAG=rolled-back RUN_URL=https://example.invalid/run/2
    for kv in "$@"; do export "${kv?}"; done
    export STUB_GH_ARGV="$ghargv" STUB_GH_REPO="$GH_REPO_FX" STUB_GH_ISSUES="$issues" STUB_GH_BODIES="$bodies" STUB_REFUSALS="$REFUSALS"
    export STUB_GH_RUNS="$GH_RUNS_NONE" PATH="$STUB_DIR/bin:$PATH"
    bash --noprofile --norc -eo pipefail "$body" ) >"$log" 2>&1 || STEP_RC=$?
  STEP_BODIES="$bodies"; STEP_LOG="$log"
}
# #12 last reported awaiting-resume; #13 shares the title but reports probe-unavailable. A brake
# verdict needs readable probe rows, so BOTH close — #13 with the probe-recovered wording.
ISSUES_BRAKE="$(mktemp)"; SCRATCH+=("$ISSUES_BRAKE")
printf '[{"number":11,"title":"[ci/inngest-dedicated-host] Dedicated-host probe consumer is broken","labels":["ci/inngest-dedicated-host"]},{"number":12,"title":"[ci/inngest-dedicated-host] Dedicated inngest host is not serving","labels":["ci/inngest-dedicated-host"],"body":"verdict: `awaiting-resume`\\n\\nolder detail"},{"number":13,"title":"[ci/inngest-dedicated-host] Dedicated inngest host is not serving","labels":["ci/inngest-dedicated-host"],"body":"verdict: `probe-unavailable`\\n\\nolder detail"}]\n' > "$ISSUES_BRAKE"
run_gh_step "$BRAKE_BODY" "$ISSUES_BRAKE"
assert "#13534 brake note EXECUTED: closes #12 and #13 (both not-serving titled), never #11 (consumer-broken); #12 gets the brake comment (rc $STEP_RC)" \
  "[[ \$(grep -c '^=== issue close' '$STEP_BODIES') -eq 2 && \$(grep -c '^=== issue close num=12 ' '$STEP_BODIES') -eq 1 && \$(grep -c '^=== issue close num=13 ' '$STEP_BODIES') -eq 1 && '$STEP_RC' -eq 0 ]] && grep -qF \"Now stopped by a standing brake (cutover_flag=rolled-back), tracked by #7674 — this issue's earlier recovery advice no longer applies.\" < <(grep -A1 '^=== issue close num=12 ' '$STEP_BODIES')"
assert "#7674 …#12's close comment ends with 'Auto-closed by <run url>.' (RUN_URL via env)" \
  "grep -qE '^Now stopped by a standing brake .* no longer applies\\. Auto-closed by https://example\\.invalid/run/2\\.\$' < <(grep -A1 '^=== issue close num=12 ' '$STEP_BODIES')"
# FLAG reaches the step through env: an inline ${{ }} left in run: would not expand under bash.
assert "#13534 …and its ::notice:: carries the flag passed via env" \
  "grep -qF '::notice::#7674 dedicated host stopped by a standing brake (cutover_flag=rolled-back)' '$STEP_LOG'"
run_gh_step "$BRAKE_BODY" "$ISSUES_NOTSERVING"
assert "#7674 brake note EXECUTED facing a probe-unavailable not-serving issue: closes #12 with the probe-recovered comment, never the stale-advice one (rc $STEP_RC)" \
  "[[ \$(grep -c '^=== issue close' '$STEP_BODIES') -eq 1 && \$(grep -c '^=== issue close num=12 ' '$STEP_BODIES') -eq 1 && \$(grep -c 'earlier recovery advice' '$STEP_BODIES') -eq 0 && '$STEP_RC' -eq 0 ]] && grep -qxF 'Probe rows read again, and the host is stopped by a standing brake (cutover_flag=rolled-back), tracked by #7674. Auto-closed by https://example.invalid/run/2.' '$STEP_BODIES'"
# E14: the healthy close, EXECUTED — the open not-serving issue #12 is closed with the serving-again comment.
HCLOSE_BODY="$(mktemp)"; SCRATCH+=("$HCLOSE_BODY")
extract_run '^      - name: Auto-close dedicated-host issue .serving again' > "$HCLOSE_BODY"
run_gh_step "$HCLOSE_BODY" "$ISSUES_NOTSERVING"
assert "#7674 healthy close EXECUTED: closes the open not-serving issue #12 with the serving-again comment and run URL (rc $STEP_RC)" \
  "[[ \$(grep -c . '$HCLOSE_BODY') -ge 4 && \$(grep -c '^=== issue close num=12 ' '$STEP_BODIES') -eq 1 && '$STEP_RC' -eq 0 ]] && grep -qxF 'Dedicated inngest host is serving again (server_active=active, http_code=200). Auto-closed by https://example.invalid/run/2.' < <(grep -A1 '^=== issue close num=12 ' '$STEP_BODIES')"
run_gh_step "$CBCLOSE_BODY" "$ISSUES_NOTSERVING"
assert "#13534 consumer-broken close EXECUTED: closes exactly #11, never #12 (rc $STEP_RC)" \
  "[[ \$(grep -c '^=== issue close' '$STEP_BODIES') -eq 1 && \$(grep -c '^=== issue close num=11 ' '$STEP_BODIES') -eq 1 && '$STEP_RC' -eq 0 ]] && grep -qF 'probe consumer completed on a later run' '$STEP_BODIES'"
# #13534 review W11: the no-live-scheduler filer quotes the nolive step's remedy (an awaiting-resume
# host must not be answered with op=rollback in the issue body either).
NLF_BODY="$(mktemp)"; SCRATCH+=("$NLF_BODY")
extract_run '^      - name: File or comment no-live-scheduler issue' > "$NLF_BODY"
run_gh_step "$NLF_BODY" "$GH_ISSUES_NONE" DETAIL="web scheduler QUIESCED" REMEDY="$NL_AR_REMEDY"
assert "#13534 no-live-scheduler filer EXECUTED: the created body quotes the op=resume remedy and never op=rollback (rc $STEP_RC)" \
  "[[ \$(grep -c '^=== issue create' '$STEP_BODIES') -eq 1 && \$(grep -c 'op=rollback' '$STEP_BODIES') -eq 0 && '$STEP_RC' -eq 0 ]] && grep -qF 'Remedy: $NL_AR_REMEDY.' '$STEP_BODIES'"
# #7674 review R3: facing an OPEN no-live-scheduler issue it comments AND refreshes that issue's body,
# so a remedy that changed (brake -> awaiting-resume) does not stay stale in the headline. Q3: the
# lookup is title-filtered — #32, an unrelated issue listed NEWEST under the same label, is never touched.
ISSUES_NOLIVE="$(mktemp)"; SCRATCH+=("$ISSUES_NOLIVE")
printf '[{"number":32,"title":"[ci/inngest-no-live-scheduler] an unrelated note under this label","labels":["ci/inngest-no-live-scheduler"]},{"number":31,"title":"[ci/inngest-no-live-scheduler] No live inngest scheduler (web quiesced, dedicated host not serving)","labels":["ci/inngest-no-live-scheduler","action-required"]}]\n' > "$ISSUES_NOLIVE"
run_gh_step "$NLF_BODY" "$ISSUES_NOLIVE" DETAIL="web scheduler QUIESCED" REMEDY="$NL_AR_REMEDY"
assert "#7674 no-live-scheduler filer EXECUTED facing open #31: one comment and one edit of #31, no create (rc $STEP_RC)" \
  "[[ \$(grep -c '^=== issue comment num=31 ' '$STEP_BODIES') -eq 1 && \$(grep -c '^=== issue edit num=31 ' '$STEP_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$STEP_BODIES') -eq 2 && '$STEP_RC' -eq 0 ]] && grep -qF 'Remedy: $NL_AR_REMEDY.' '$STEP_BODIES'"
assert "#7674 …and never comments on or edits #32, the newer unrelated issue under the same label" \
  "[[ \$(grep -c '^=== issue [a-z]* num=32 ' '$STEP_BODIES') -eq 0 ]]"
assert "#13534 the strict gh stub refused no argv from the executed filer and close steps" "[[ ! -s '$REFUSALS' ]]"

echo
echo "=== Results: $PASS passed, $FAIL failed ==="
# WHOLE-SUITE EXACT FLOOR. The only merge gate is `FAIL -gt 0`, so a deleted or skipped assertion
# is otherwise indistinguishable from a clean run; an exact count also catches a row that silently
# stopped dispatching (the canaries above subtract their deliberate FAILs before this point).
# Written as `<` OR `>` (not `!=`) with a plain assignment directly above the `if`:
# scripts/guard-vacuity-floor.test.sh recognises a floor only by an ordered comparison and binds
# the threshold only from contiguous simple assignments, and this suite is on its PROMOTED_FILES pin.
# 104 -> 122 (#8846, +18): the watchdog (a) cases — no-token quote healthy + exit 0 (2), token
# quote healthy (1), control probe-unavailable + returned=1/500 detail (2), web-1/R_OK/(a) healthy
# (1); R_OK must-PASS verdict + exit 0 (2); --limit 500 argv (1); non-object row guard verdict +
# exit 0 (2); lib missing exit/crash_reason/no-verdict (3); jq exit 3 exit/crash_reason/no-verdict
# (3); nolive empty-verdict NOT MEASURED wording (1). The jq-shape row was re-anchored in place
# (count unchanged).
# 122 -> 134 (#8846 review, +12): FORGED doppler row newest after R_OK is healthy (1, the only row
# needing the emitter clause); empty lib exit/selector_unavailable/no-verdict (3); permissive lib
# non-vacuity/selector_unavailable/no-verdict (3); inherited permissive JQ + lib missing
# selector_unavailable/no-verdict (2); inherited permissive JQ + empty lib selector_unavailable/
# no-verdict (2); load-contract order row, unset before the stderr-visible guarded source (1). The
# jq-exit-3 crash_reason row was re-tokened to `selector_failed jq_rc=3` in place (count unchanged).
# 134 -> 147 (#13534 phase 1, +13): c5_case awaiting-resume table (8) + the 4-argument feeder-shape
# row (1) + the raised dispatched-scenarios floor (re-thresholded in place, count unchanged); the
# awaiting-resume token in the no-restart loop (1); direct execution 5-arg + 4-arg (2); sourcing
# under set -e is inert (1).
# 147 -> 208 (#13534/#13660 phase 2, +61, re-derived from a green run's dispatched count): the
# OWNER_WINDOW/OWNER_LIMIT env pin; the executed awaiting-resume rows (newest-row rule, host isolation,
# emitter anchor, rc/lib failures, Approve vs Dispatch, reader/gh call counts, strict-stub refusal
# log; the arm_case floor re-thresholded in place); nolive awaiting-resume; the dedicated-family if:
# matrix and its dispatch count (canary subtracted); the byte-identical filer if: and the producer
# conjunct; the run-name pin and the resume-only filter; the 5-argument census; the executed
# not-serving filer (extraction, two dedupe rows, refusal log).
# 208 -> 212 (#13534 review W1-W3, +4): both NEXT_STEP arms carry the owner-only approval sentence
# (1); the filer refreshes the open issue's body with exactly one issue edit (1); the verdict-aware
# footer, awaiting-resume and not-serving (2).
# 212 -> 216 (#13534 review W4, +4): the garbled-body run names stage=jq (arm_case + detail/warning
# row, 2); the rollback-then-resume run approves only the resume url (arm_case + url row, 2). The gh
# failure rows were re-worded to stage=gh in place (count unchanged).
# 216 -> 224 (#13534 review W5/W6, +8): the consumer-broken close if: rows (4; IFV re-pinned 15 -> 19
# in place); the brake note and close-step extraction (1); the brake note's executed close of #12 only
# and its env-carried flag (2); the consumer-broken close's executed close of #11 only (1). The
# refusal-log row was re-worded in place and moved after them (count unchanged).
# 224 -> 227 (#13534 review W11, +3): nolive with the dedicated step skipped says "not measured
# (repository checkout failed)" (1); nolive on awaiting-resume offers op=resume, never op=rollback (1);
# the executed no-live-scheduler filer quotes that remedy (1).
# 227 -> 228 (#13534 review C3, +1): direct execution with 0 or 3 operands is a usage error (rc 2).
# The c5_case canary's deliberate FAIL is subtracted.
# 228 -> 229 (#13534 review T1, +1): the flip-guard logger line and the arm's match share the exact
# `no done-owner marker` substring (T6 removed an unread variable; no assertion change).
# 229 -> 230 (#13534 review X1, +1): the awaiting-resume detail names the expected heartbeat incident.
# 230 -> 233 (#7674 review X2, +3): the filer acts only on a verdict change — same verdict (no comment
# or edit), first-line-only different verdict (one comment, one edit), body read fails (still comments).
# 233 -> 234 (#7674 review R1, +1): the filer EDITS whenever the body differs bar its Run: line — the
# same-verdict row now expects one edit and no comment (re-worded in place), a new row with an identical
# body expects neither (1); the body-read-failure row also requires the edit (in place).
# 234 -> 238 (#7674 review R2, +4): the brake close ends with the run URL (1) and skips an issue
# reporting probe-unavailable (1; the main brake row moved to a three-issue fixture in place); the filer
# reopens a not-serving issue closed within 24h (1) and files anew past it (1).
# 238 -> 239 (#7674 review R3, +1): the unreachable skipped-step nolive row is deleted (-1); nolive on
# stopped-by-brake names #7674 and the cutover window (+1); the no-live-scheduler filer comments and
# edits an open issue (+1). The awaiting-resume remedy rows were re-worded in place (owner-only).
# 239 -> 242 (#13534 review R8, +3): the waiting-run call is pinned as `timeout 60 gh run list` (1);
# F6, the guard selector prints the BLOCK line then exits 5 -> not-serving with owner_evidence=unread (2).
# 242 (#7674 review Q1, +0): the brake closes a probe-unavailable issue too, with the probe-recovered
# comment — the two brake rows were flipped in place (count unchanged).
# 242 -> 245 (#7674 review Q2, +3): the reopen skips a NOT_PLANNED close (1) and a human-filed issue
# (1), and a failed reopen warns and files anew (1). The closed fixtures now carry stateReason and the
# live author shape.
# 245 -> 246 (#7674 review Q3, +1): the no-live-scheduler lookup is title-filtered — a newer unrelated
# issue under its label is never commented on or edited (1; #31's row now runs against both issues).
# 246 (#13534 review E1, +0): the waiting-run pin now reads `timeout 20 gh run list` (in place).
# 246 -> 248 (#8077 review E2, +2): the no-live-scheduler close fires with no probe failure mode (1)
# and not when the probe recorded one (1); IFV re-pinned 19 -> 21 in place.
# 248 (#7674 review E3, +0): the filer edits the body on every run — the identical-body row now
# expects one edit and no comment (re-worded in place).
# 248 -> 249 (#7674 review E12, +1): the reopen accepts the `github-actions[bot]` author spelling.
# 249 -> 251 (#7674 review E14, +2): the healthy close's if: is true on verdict=healthy (1; IFV
# re-pinned 21 -> 22 in place) and its executed close of the open not-serving issue (1).
# 251 -> 252 (#13534 review E19, +1): the failed flip-guard read's warning carries the reader's first
# stderr line (the stub reader now prints one when it fails).
EXPECTED_ASSERTIONS=252
if (( PASS + FAIL < EXPECTED_ASSERTIONS )) || (( PASS + FAIL > EXPECTED_ASSERTIONS )); then
  printf '  FAIL: suite dispatched %s assertions, expected exactly %s — an assertion was added, removed or skipped.\n' "$((PASS + FAIL))" "$EXPECTED_ASSERTIONS" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
printf '  PASS: exact assertion floor (%s dispatched)\n' "$EXPECTED_ASSERTIONS"
