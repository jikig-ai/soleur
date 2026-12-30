#!/usr/bin/env bash
# Tests the CONSUMER half of the Cloudflare token-drift detector: the
# `scheduled-terraform-drift.yml` step that parses the detector's --json-file and
# publishes `verdict` / `causes` / `configs` / `coverage` / `coverage_ratio` /
# `configs_floor` / `configs_expected` / `configs_unread` / `inventory_age_days`,
# plus the email and issue bodies that render them.
#
# WHY THIS EXISTS. PR #7134 moved UNVERIFIABLE from one bucket with one static
# remedy to a closed CAUSE vocabulary the workflow branches on, and shipped with the
# emitting side pinned and the consuming side pinned by nothing — stated as a known
# gap in that PR's body rather than papered over. The gap matters because the
# failure it enables is silent: a cause the detector emits but the email never
# renders sends the operator a remedy for a different problem, which is the exact
# defect #7134 existed to remove.
#
# WHAT #7159 CHANGED HERE. The coverage vocabulary moved from `single-config` /
# `multi-config` (a count of configs ENUMERATED, with no denominator — it could not
# tell 2-of-13 from 13-of-13) to `unknown` / `degraded` / `at-floor`, graded by the
# DETECTOR against a floor this step DECLARES in its own `env:`. So the coverage
# cases below no longer test a derivation from `configs`; they test a passthrough
# with a closed-vocabulary clamp, plus the step's own EXTERNAL re-assertion of the
# floor against the pinned minimum of 16.
#
# THREE RULES THIS SUITE FOLLOWS, all learned the hard way:
#
#   1. The parser under test is EXTRACTED FROM THE WORKFLOW, never re-implemented.
#      A hand-copied `python3 -c` would pin the copy, and the workflow could drift
#      away from it while this suite stayed green.
#   2. The expected cause vocabulary is DERIVED FROM THE DETECTOR SOURCE, never
#      restated here. A restated list is a second unsynchronized pin: the detector
#      grows a cause, the list does not, and the parity assertion passes over a
#      cause no email can explain. Deriving it means adding a cause to the detector
#      REDS this suite until the email learns to render it.
#   3. NOTHING IS ASSERTED BY GREPPING THE WORKFLOW FILE (cq-assert-anchor-not-bare-token).
#      This workflow's comments quote the retired states (`multi-config`,
#      `single-config`), the falsified DEAD remedy, and the failure slugs by name —
#      so `! grep -q 'multi-config' "$WF"` FALSE-FAILS on prose, and
#      `grep -c "multi-config" "$WF"` counts prose as coverage. Every assertion here
#      reads a field parsed out of the YAML (comments cannot survive yaml.safe_load)
#      or the step's published outputs.
#
# ALSO PINNED HERE (R1-R5, bottom of file): no step in the drift workflow prints or runs a Hetzner write
# or a Doppler destroy (#9927 item 8c).
#
# Run: bash plugins/soleur/test/token-drift-workflow-causes.test.sh

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# Reachable: this file is `set -uo pipefail` with no `-e`, so a failed `cd` leaves REPO_ROOT
# empty and execution continues. `git -C ""` then reads the CALLER's repository and the
# comparison below silently reports a verdict about the wrong tree.
: "${REPO_ROOT:?repo root resolved empty; git -C with an empty operand would read the calling repository}"
WF="$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml"
DETECTOR="$REPO_ROOT/scripts/check-cloudflare-token-drift.sh"
INVENTORY="$REPO_ROOT/apps/web-platform/infra/doppler-config-inventory.txt"

# `/tmp` is a shared 4 GiB tmpfs and a direct invocation of this suite inherits it.
export TMPDIR="${TMPDIR:-/var/tmp}"
PASS=0
FAIL=0
pass() { echo "  pass: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

TMP=$(mktemp -d) || { echo "FATAL: sandbox"; exit 2; }
trap 'rm -rf "$TMP"' EXIT

for f in "$WF" "$DETECTOR" "$INVENTORY"; do
  [[ -f "$f" ]] || { echo "FATAL: missing $f"; exit 2; }
done

echo "=== token-drift workflow consumer ==="

# ---------------------------------------------------------------------------
# HARNESS. Every setup command's status is checked and aborts with exit 2 — a
# harness that fails to set up must not go on to produce a confident wrong verdict.
# ---------------------------------------------------------------------------

# step_get <selector> <path>
#   selector: `id:token_drift` or `name:<step name prefix>`
#   path:     `run` | `if` | `with.body` | `env.DOPPLER_CONFIGS_FLOOR` | `.` (whole step)
#   exit 2 = no such step, exit 3 = no such field.
#
# WHY THIS EXISTS. T12/T13/T14 originally grepped the WHOLE workflow for a literal, which
# pins spelling, not behavior — and this PR simultaneously added a comment block quoting
# those same literals, so a comment satisfies the assertion. All were measured green under
# mutations that reproduced the exact defect each one names:
#   T13  `always()` -> `failure()` on the coverage arm   (step skipped on every clean run)
#   T13  `if:` replaced, literal preserved in a comment  (cq-assert-anchor-not-bare-token)
#   T14  `exit 0` deleted under the short-circuit        (~730 duplicate issues a year)
#   T12  gate-absent re-gated onto the verdict ladder    (security finding pre-empted)
# Selecting the step and asserting inside ITS OWN parsed field is the shape the sibling
# detector suite's W10 adopted for the same reason. A comment cannot survive yaml.safe_load,
# and a missing step is a hard failure rather than a silent zero-match.
#
# LOADER. Every parse of the workflow here takes CSafeLoader when libyaml is present and the pure-python
# SafeLoader otherwise. Same document either way; the C one takes about 0.01 s instead of 0.4 s per parse.
step_get() {
  python3 - "$WF" "$1" "$2" <<'PYF'
import sys, yaml
wf, sel, path = sys.argv[1], sys.argv[2], sys.argv[3]
kind, want = sel.split(":", 1)
step = None
for job in yaml.load(open(wf), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))["jobs"].values():
    for st in job.get("steps", []) or []:
        if kind == "id" and st.get("id") == want:
            step = st
            break
        if kind == "name" and str(st.get("name", "")).startswith(want):
            step = st
            break
    if step is not None:
        break
if step is None:
    sys.stderr.write("no step matching %s\n" % sel)
    raise SystemExit(2)
if path == ".":
    sys.stdout.write(yaml.safe_dump(step, default_flow_style=False, allow_unicode=True))
    raise SystemExit(0)
cur = step
for part in path.split("."):
    if not isinstance(cur, dict) or part not in cur:
        sys.stderr.write("step %s has no '%s'\n" % (sel, path))
        raise SystemExit(3)
    cur = cur[part]
sys.stdout.write(str(cur))
PYF
}

# ---------------------------------------------------------------------------
# COMMENT-STRIPPING, applied to EVERY `run:` body this suite asserts over.
#
# Rule 3 at the top of this file says nothing is asserted by grepping the workflow because
# "comments cannot survive yaml.safe_load". That is true of the workflow's YAML STRUCTURE
# and FALSE of a `run:` block scalar, which yaml.safe_load hands back as one opaque string
# with every `#` line inside it intact. So a shell comment in a step's own `run:` body can
# satisfy an assertion about that body — and the coverage filer's body is ~27% comment
# lines, several of which quote the exact slugs and control-flow fragments asserted below.
# Measured: no in-comment match today, which is precisely why it is worth fixing now rather
# than after one appears.
#
# TWO HELPERS, and the difference matters. `strip_comments` removes comment LINES and keeps
# the line structure, so line-anchored negative assertions (`! grep -qE 'gh issue create.*|
# tail'`) stay scoped to one line. `flatten_body` additionally joins everything into one
# line, which is required only where a sentence is SPLIT ACROSS `echo` calls and a
# line-based grep therefore cannot see it — and which would make a `.*` in a negative
# assertion span the whole body. Use the narrower one unless the sentence spans lines.
strip_comments() { grep -vE '^[[:space:]]*#' <<<"$1"; }
flatten_body() { tr '\n' ' ' <<<"$(strip_comments "$1")" | tr -s ' '; }

# Every `if:` expression in the whole workflow, one per line. Comment-free by
# construction, so a plain grep over THIS is anchored on live syntax.
all_step_ifs() {
  python3 - "$WF" <<'PYA'
import sys, yaml
for job in yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))["jobs"].values():
    for st in job.get("steps", []) or []:
        v = st.get("if")
        if v is not None:
            print(" ".join(str(v).split()))
PYA
}

# ---------------------------------------------------------------------------
# Run the WHOLE `token_drift` step body, not a grepped line.
#
# v1 extracted one `read -r …` line and a three-line awk window, and its prose spoke
# about "the step". Review mutated the workflow and found 7 survivors living in the
# lines BETWEEN those two fragments — including deleting the ::warning:: and both
# email footers (the PR's entire user-visible deliverable) at a fully green suite,
# and `if [[ "$rc" == "2" || "$dead" == "-1" ]]` -> `if [[ "$rc" == "2" ]]`, which
# routes a corrupt verdict file to `clean` — the exact thing T4's pass-message claims
# to prevent.
#
# So: pull the step's `run:` body out of the YAML, stub ONLY the detector invocation
# (the external dependency), point $RUNNER_TEMP at a fixture dir and $GITHUB_OUTPUT at
# a temp file, and execute it under `bash -eo pipefail` — the shell Actions actually
# uses. Assertions then read the PUBLISHED outputs, which is what every downstream
# consumer sees.
#
# The invocation is now a FOUR-LINE backslash continuation (`--json-file`,
# `--inventory`, `--configs-floor`), so the stub is located and replaced in python
# rather than by a bash literal: a bash pattern substitution treats the embedded
# backslash-newlines as escapes, and reflowing the call must re-point the extractor
# loudly rather than silently stop stubbing and shell out for real.
# ---------------------------------------------------------------------------
python3 - "$WF" "$TMP/stub" <<'PYS'
import sys, yaml
wf, out = sys.argv[1], sys.argv[2]
body = None
for job in yaml.load(open(wf), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))["jobs"].values():
    for st in job.get("steps", []) or []:
        if st.get("id") == "token_drift":
            body = st.get("run")
if body is None:
    sys.stderr.write("no step with id: token_drift, or it has no run:\n")
    raise SystemExit(2)
lines = body.split("\n")
# Tolerates a runner prefix (`timeout N `, `env X=Y `) before `bash`. The invocation is
# wrapped in `timeout 300` so a rate-limited run cannot outlive the JOB timeout, which
# would kill it before $GITHUB_OUTPUT is written; anchoring on a bare `bash ` prefix made
# that wrapper invisible to this extractor and the whole harness FATAL'd.
hits = [i for i, l in enumerate(lines)
        if "bash scripts/check-cloudflare-token-drift.sh" in l and not l.lstrip().startswith("#")]
if len(hits) != 1:
    sys.stderr.write("expected exactly 1 detector invocation, found %d\n" % len(hits))
    raise SystemExit(3)
s = hits[0]
e = s
while lines[e].rstrip().endswith("\\"):
    e += 1
call = "\n".join(lines[s:e + 1])
indent = lines[s][:len(lines[s]) - len(lines[s].lstrip())]
lines[s:e + 1] = [indent + 'bash -c "exit ${DET_RC}" || rc=$?']
open(out + ".call", "w").write(call)
open(out + ".body", "w").write("\n".join(lines))
open(out + ".raw", "w").write(body)
PYS
STUB_RC=$?
if (( STUB_RC != 0 )); then
  echo "FATAL: could not extract and stub the token_drift step (exit ${STUB_RC}). Re-point the extractor rather than deleting this case — every assertion below would otherwise test nothing." >&2
  exit 2
fi
STEP_BODY=$(cat "$TMP/stub.raw") || { echo "FATAL: stub.raw unreadable" >&2; exit 2; }
STEP_BODY_STUB=$(cat "$TMP/stub.body") || { echo "FATAL: stub.body unreadable" >&2; exit 2; }
DETECTOR_CALL=$(cat "$TMP/stub.call") || { echo "FATAL: stub.call unreadable" >&2; exit 2; }
[[ -n "$STEP_BODY" && -n "$STEP_BODY_STUB" && -n "$DETECTOR_CALL" ]] \
  || { echo "FATAL: empty extraction" >&2; exit 2; }
pass "the token_drift step body was extracted from the workflow YAML and its detector call stubbed"

echo "H1: the stubbed invocation still captures the detector's status with '|| rc=\$?'"
# `set -uo pipefail` does NOT clear `-e`, and Actions runs this under `bash -eo pipefail
# {0}` — a bare invocation aborts the step at the detector line and every output below it
# is never written, which is the silent-channel shape the whole step is arranged to avoid.
if grep -Fq '|| rc=$?' <<<"$DETECTOR_CALL"; then
  pass "the detector invocation captures rc instead of aborting the step"
else
  fail "the detector invocation no longer carries '|| rc=\$?' (it is: ${DETECTOR_CALL}) — under 'bash -eo pipefail' a non-zero detector aborts the step before a single output is written, leaving every positive-polarity consumer arm unmatched"
fi

echo "H2: the DECLARED floor and the committed inventory each reach the detector's argv EXACTLY ONCE"
# The floor is declared in this step's `env:` and read from nowhere else. If it does not
# reach the detector's argv, the detector falls back to its own default and the step's
# declaration becomes decorative while `configs_floor` still echoes back a number.
#
# THIS WAS TWO `grep -Fq` CALLS, AND THREE MUTATIONS WALKED PAST THEM, all measured green:
#   S4  APPEND `--configs-floor 1` to the invocation, leaving the pinned spelling intact.
#       Both greps still match, F1/F2/F3 read the unchanged `env:` block, and the detector's
#       own arg loop is LAST-WINS — effective floor 1. The gate is disabled at 48/48 green.
#   S5  APPEND `--inventory /nonexistent/inv.txt`. Same shape, and SILENT: the run stays green
#       and `at-floor` while `configs_expected` -> -1, the ratio -> `-`, and `configs_unread`
#       empties. Every denominator this change adds vanishes from both emails and the issue
#       body while the suite reports full coverage.
#   S6  MOVE the pinned literals into inline `# …` comments while the live flags read
#       `--configs-floor 1`. `DETECTOR_CALL` is a raw slice of a `run:` BLOCK SCALAR, and
#       yaml.safe_load hands block scalars back with their `#` lines intact — so this file's
#       own rule 3 ("comments cannot survive yaml.safe_load") is FALSE for exactly this blob.
#
# So: strip comments, TOKENIZE, and count. Counting is what kills append-a-second-copy;
# tokenizing is what kills a value hidden in a comment; and asserting the VALUE (not just the
# flag) is what keeps `--configs-floor 1` from satisfying a presence check.
_H2_CALL=$(strip_comments "$DETECTOR_CALL" | sed -e 's/[[:space:]]*\\$//' | tr '\n' ' ' | tr -s ' ')
_h2=1
for _flag in --configs-floor --inventory; do
  _n=$(grep -oE -- "(^| )${_flag}( |$)" <<<"$_H2_CALL" | grep -c .) || _n=0
  [[ "$_n" == "1" ]] || { _h2=0; echo "    ${_flag} appears ${_n} time(s) in the resolved call, not exactly 1 (last-wins would silently re-point it)"; }
done
grep -qE -- '--configs-floor +"\$DOPPLER_CONFIGS_FLOOR"' <<<"$_H2_CALL" \
  || { _h2=0; echo "    --configs-floor is not passed the step's own \$DOPPLER_CONFIGS_FLOOR"; }
grep -qF -- '--inventory apps/web-platform/infra/doppler-config-inventory.txt' <<<"$_H2_CALL" \
  || { _h2=0; echo "    --inventory does not name the committed inventory path"; }
if [[ "$_h2" == "1" ]]; then
  pass "--configs-floor \$DOPPLER_CONFIGS_FLOOR and --inventory <committed path> each appear exactly once outside comments"
else
  fail "the detector invocation must hand the declared floor and the committed inventory to the detector EXACTLY ONCE each, outside comments (resolved call: ${_H2_CALL}). The arg loop is last-wins, so a second --configs-floor or --inventory silently overrides the first while every spelling-based assertion stays green; and a `#` line inside a run: block scalar survives yaml.safe_load, so a commented-out literal can satisfy a naive grep"
fi

# The floor the workflow declares, read once and reused by the harness so run_step
# reproduces the runner's env rather than inventing one.
WF_FLOOR=$(step_get "id:token_drift" env.DOPPLER_CONFIGS_FLOOR) \
  || { echo "FATAL: the token_drift step declares no env.DOPPLER_CONFIGS_FLOOR" >&2; exit 2; }

# run_step <fixture-dir> <detector-rc> [floor-override] -> "rc|<published key=value lines, ;-joined>"
# The floor override uses `${3-…}` (not `:-`) so an explicitly EMPTY floor reaches the guard.
run_step() {
  local dir="$1" det_rc="${2:-0}" floor="${3-$WF_FLOOR}"
  local out; out=$(mktemp -p "$TMP") || return 2
  local step_rc=0
  # Under $TMP so the EXIT trap reclaims it. `mktemp` put one file per call in TMPDIR
  # (exported to /var/tmp above) and never removed it — ~20 leaked strays per run.
  STEP_STDOUT="$TMP/step-stdout.$$"
  DET_RC="$det_rc" \
  DOPPLER_TOKEN="stub-not-a-credential" \
  DOPPLER_PROJECT="soleur" \
  DOPPLER_CONFIGS_FLOOR="$floor" \
  RUNNER_TEMP="$dir" GITHUB_OUTPUT="$out" \
    bash -eo pipefail -c "$STEP_BODY_STUB" >"$STEP_STDOUT" 2>&1 || step_rc=$?
  printf '%s|%s' "$step_rc" "$(tr '\n' ';' < "$out")"
  rm -f "$out"
}

# Read one published output value from a run_step result.
out_val() { printf '%s' "$1" | sed 's/^[0-9]*|//' | tr ';' '\n' | sed -n "s/^$2=//p" | tail -1; }
# The step's exit status from a run_step result.
step_rc_of() { printf '%s' "$1" | sed 's/|.*//'; }

# mkfix <name> <json>. Aborts the whole suite on a setup failure.
mkfix() {
  mkdir -p "$TMP/$1" || { echo "FATAL: mkdir $TMP/$1" >&2; exit 2; }
  printf '%s' "$2" > "$TMP/$1/token-drift.json" || { echo "FATAL: write fixture $1" >&2; exit 2; }
}

COVERAGE_STEP="Open or update an action-required issue (token drift — coverage below the declared floor)"
CLOSE_STEP="Close the coverage issue once the declared floor is met"
DEAD_EMAIL_STEP="Email notification (token drift — DEAD credential)"
DEAD_ISSUE_STEP="Open or update an action-required issue (token drift — DEAD credential)"
UNVER_EMAIL_STEP="Email notification (token drift — UNVERIFIABLE only)"
CHANNEL_EMAIL_STEP="Email notification (token drift — the coverage issue channel is unreachable)"
SCRATCH_STEP="File an issue when the scratch-config half of the sweep was not performed"
SCRATCH_EMAIL_STEP="Email notification (rung-2 sweep — the scratch-config finding could not reach its issue channel)"

# ---------------------------------------------------------------------------
# T1-T5 — the parser's contract.
# ---------------------------------------------------------------------------
mkfix two '{"live":3,"dead":0,"unverifiable":3,"probes":4,"configs":13,
 "configs_floor":16,"configs_expected":13,"configs_unread":[],
 "coverage":"at-floor","coverage_ratio":"13/13","inventory_age_days":0,
 "stale":[],
 "unverifiable_keys":[
   {"key":"A_ID/_SECRET","cause":"probe-failed","reason":"x"},
   {"key":"B_ID/_SECRET","cause":"gate-absent","reason":"y"},
   {"key":"C_ID/_SECRET","cause":"detector-env","reason":"z"}]}'
# These three are chosen so SET iteration order differs from SORTED order
# (set -> "gate-absent,probe-failed,detector-env"; sorted -> "detector-env,...").
# A two-element fixture happened to hash into sorted order, so dropping sorted()
# from the workflow left the assertion green — the sort was asserted by luck.
echo "T1: multiple causes are comma-joined and SORTED (stable for a downstream match)"
r=$(run_step "$TMP/two" 1)
got="$(out_val "$r" causes)"
if [[ "$got" == "detector-env,gate-absent,probe-failed" ]]; then
  pass "three causes -> sorted 'detector-env,gate-absent,probe-failed' (published output)"
else
  fail "expected sorted 'detector-env,gate-absent,probe-failed', got '$got' — the workflow's email interpolates this string verbatim, and an unsorted set order makes it unstable run-to-run"
fi

mkfix clean '{"live":9,"dead":0,"unverifiable":0,"probes":9,"configs":13,
 "configs_floor":16,"configs_expected":13,"configs_unread":[],
 "coverage":"at-floor","coverage_ratio":"13/13","inventory_age_days":0,
 "stale":[],"unverifiable_keys":[]}'
echo "T2: zero unverifiable rows yield the '-' sentinel, never an empty field"
r=$(run_step "$TMP/clean" 0)
got="$(out_val "$r" causes) $(out_val "$r" configs) $(out_val "$r" verdict) $(out_val "$r" configs_unread)"
if [[ "$got" == "- 13 clean -" ]]; then
  pass "empty vocabulary publishes causes='-', configs=13, verdict=clean, configs_unread='-'"
else
  fail "expected '- 13 clean -', got '$got' — an empty comma-joined field is collapsed by IFS word-splitting, which shifts every later field LEFT and lets \`configs\` (the greedy tail) receive a wrong-but-numeric value"
fi

mkfix nocause '{"live":0,"dead":0,"unverifiable":1,"probes":1,"configs":2,
 "configs_floor":16,"configs_expected":13,"configs_unread":["prd","dev"],
 "coverage":"degraded","coverage_ratio":"2/13","inventory_age_days":0,
 "stale":[],"unverifiable_keys":[{"key":"K","reason":"no cause key at all"}]}'
echo "T3: a row with no 'cause' key degrades to 'unknown', not to a crash"
r=$(run_step "$TMP/nocause" 1)
got="$(out_val "$r" causes) $(out_val "$r" configs)"
if [[ "$got" == "unknown 2" ]]; then
  pass "a malformed row is absorbed as 'unknown'"
else
  fail "expected 'unknown 2', got '$got' — a KeyError here takes the whole step's fallback path and reports the fleet unavailable"
fi

mkfix corrupt '{ this is not json'
echo "T4: corrupt JSON takes the fallback and is NEVER read as clean"
r=$(run_step "$TMP/corrupt" 1)
got="$(out_val "$r" verdict) $(out_val "$r" coverage) $(out_val "$r" coverage_ratio)"
if [[ "$got" == "unavailable unknown -/-" ]]; then
  pass "corrupt verdict file publishes verdict=unavailable, coverage=unknown, ratio='-/-' — never 'clean'"
else
  fail "expected 'unavailable unknown -/-', got '$got' — anything else risks an unreadable scan being read as a healthy fleet, and the ten-token fallback's ARITY moving out of lockstep with the ten-name \`read -r\` leaves the trailing variables empty on exactly the path where nothing else is known"
fi

mkdir -p "$TMP/missing" || { echo "FATAL: mkdir missing" >&2; exit 2; }
echo "T5: a MISSING verdict file takes the same fallback"
r=$(run_step "$TMP/missing" 1)
got="$(out_val "$r" verdict) $(out_val "$r" coverage)"
if [[ "$got" == "unavailable unknown" ]]; then
  pass "missing verdict file publishes verdict=unavailable, coverage=unknown"
else
  fail "expected 'unavailable unknown' for a missing file, got '$got'"
fi

# ---------------------------------------------------------------------------
# T6-T8c — COVERAGE. This is the fan-out question, separate from the verdict
# question: the detector's own header cites "5 of 7 configs stale".
#
# #7159 moved the LADDER into the detector (the side that knows which reads
# succeeded). This step is now a PASSTHROUGH with a closed-vocabulary clamp plus
# an external floor re-assertion, so these cases test exactly that — not a
# re-derivation from `configs`, which no longer happens here.
# ---------------------------------------------------------------------------
mkfix degraded '{"live":4,"dead":0,"unverifiable":0,"probes":4,"configs":7,
 "configs_floor":16,"configs_expected":13,
 "configs_unread":["ci","cli","cli_ops","dev","dev_personal","dev_scheduled"],
 "coverage":"degraded","coverage_ratio":"7/13","inventory_age_days":1,
 "stale":[],"unverifiable_keys":[]}'
mkfix grown '{"live":9,"dead":0,"unverifiable":0,"probes":9,"configs":14,
 "configs_floor":16,"configs_expected":13,"configs_unread":[],
 "coverage":"at-floor","coverage_ratio":"14/13","inventory_age_days":2,
 "stale":[],"unverifiable_keys":[]}'

echo "T6: a detector-graded 'at-floor' scan publishes coverage=at-floor with its ratio and floor"
r=$(run_step "$TMP/clean" 0)
got="$(out_val "$r" coverage) $(out_val "$r" coverage_ratio) $(out_val "$r" configs_floor) $(out_val "$r" configs_expected)"
if [[ "$got" == "at-floor 13/13 16 13" ]]; then
  pass "coverage=at-floor, ratio 13/13, floor 16, expected 13 all reach \$GITHUB_OUTPUT"
else
  fail "expected 'at-floor 13/13 16 13', got '$got' — every downstream arm (the close arm, both email caveats, the issue body) reads these four outputs, and a dropped one publishes a bare 'key=' that no positive-polarity condition matches"
fi

echo "T7: a detector-graded 'degraded' scan publishes degraded WITH the unread config names"
r=$(run_step "$TMP/degraded" 0)
got="$(out_val "$r" coverage) $(out_val "$r" coverage_ratio) $(out_val "$r" configs) $(out_val "$r" configs_unread)"
if [[ "$got" == "degraded 7/13 7 ci,cli,cli_ops,dev,dev_personal,dev_scheduled" ]]; then
  pass "7-of-13 publishes degraded, ratio 7/13, and the six unread names comma-joined and sorted"
else
  fail "expected 'degraded 7/13 7 ci,cli,cli_ops,dev,dev_personal,dev_scheduled', got '$got' — the unread list is the operator's only evidence of WHICH narrowing occurred (N2 scoped to prd reads exactly 7 of 13), and without it the issue body says a number and names nothing"
fi

echo "T7b: legitimate GROWTH above the floor stays at-floor (the gate is '>=', not '==')"
r=$(run_step "$TMP/grown" 0)
got="$(out_val "$r" coverage) $(out_val "$r" coverage_ratio)"
if [[ "$got" == "at-floor 14/13" ]]; then
  pass "14 configs against a floor of 13 -> at-floor at 14/13, no state flip"
else
  fail "expected 'at-floor 14/13', got '$got' — an equality gate reds the cron twice daily the first time a prd_git_data or a rehearsal config appears, which is the noise that gets a real alarm filtered"
fi

echo "T8: every value outside the closed vocabulary clamps to 'unknown', never to a confident state"
# The vocabulary is `unknown | degraded | at-floor`. The clamp's DEFAULT must be the
# unmeasured state: the first version of the old in-YAML ladder defaulted to the
# optimistic state and moved off it on two guarded assignments, so `None` (a JSON null
# reaching d.get), a negative, a word, or any field-shift out of `read -r`'s greedy last
# variable ALL asserted fleet-wide coverage — and the email then reassured the operator
# with that word. Pinning only one bad input cannot see that.
_t8=1
for bad in None null -1 abc AT-FLOOR at_floor "at-floor-ish"; do
  mkfix badcov "{\"live\":0,\"dead\":0,\"unverifiable\":0,\"probes\":0,\"configs\":13,
 \"configs_floor\":16,\"configs_expected\":13,\"configs_unread\":[],
 \"coverage\":$([[ "$bad" == "null" ]] && printf 'null' || printf '"%s"' "$bad"),\"coverage_ratio\":\"13/13\",\"inventory_age_days\":0,
 \"stale\":[],\"unverifiable_keys\":[]}"
  c=$(out_val "$(run_step "$TMP/badcov" 0)" coverage)
  [[ "$c" == "unknown" ]] || { _t8=0; echo "    coverage='$bad' published '$c'"; }
done
if [[ "$_t8" == "1" ]]; then
  pass "None, null, -1, abc, a case variant and a near-miss all clamp to unknown"
else
  fail "a coverage value outside {unknown,degraded,at-floor} published something other than 'unknown' — the confident state must never be the default for a value we could not recognise, because the close arm fires on it and silences the channel"
fi

echo "T8b: the RETIRED states are unproducible — no live construct can publish or match them"
# Two halves, because either alone is defeatable.
#  (a) BEHAVIOR: a detector still emitting the old vocabulary clamps to unknown rather
#      than being passed through as a state with no denominator behind it.
#  (b) SYNTAX: no `if:` expression anywhere in the workflow keys on them. Asserted over
#      the PARSED `if:` fields, never a file grep — this workflow's comments name
#      `multi-config` and `single-config` five times while explaining why they are gone,
#      and a file-wide `! grep -q` would FALSE-FAIL on that prose.
_t8b=1
for retired in multi-config single-config full; do
  mkfix retired "{\"live\":0,\"dead\":0,\"unverifiable\":0,\"probes\":0,\"configs\":13,
 \"configs_floor\":16,\"configs_expected\":13,\"configs_unread\":[],
 \"coverage\":\"${retired}\",\"coverage_ratio\":\"13/13\",\"inventory_age_days\":0,
 \"stale\":[],\"unverifiable_keys\":[]}"
  c=$(out_val "$(run_step "$TMP/retired" 0)" coverage)
  [[ "$c" == "unknown" ]] || { _t8b=0; echo "    retired state '$retired' was passed through as '$c'"; }
done
ALL_IFS=$(all_step_ifs) || { echo "FATAL: could not enumerate the workflow's if: expressions" >&2; exit 2; }
_retired_arms=$(grep -Ec "outputs\.coverage[[:space:]]*[!=]=[[:space:]]*'(multi-config|single-config|full)'" <<<"$ALL_IFS")
if [[ "$_t8b" == "1" && "$_retired_arms" == "0" ]]; then
  pass "multi-config / single-config / full clamp to unknown and no step's if: keys on them"
else
  fail "a retired coverage state is still live (passthrough ok=${_t8b}, if: arms matching a retired state=${_retired_arms}) — 'multi-config' counted configs ENUMERATED with no denominator, so it could not tell 2-of-13 from 13-of-13, and an arm still keying on it fires from a state nothing produces (dead channel) or passes a denominatorless count off as coverage"
fi

echo "T8c: a FIELD SHIFT lands in the greedy tail and publishes configs=-1, not a wrong number"
# `configs` is LAST in the `read -r` and therefore greedy. The list-valued fields are
# comma-joins that can be empty, and IFS word-splitting collapses an empty field, shifting
# every later field LEFT. An empty `coverage_ratio` reproduces that: nine words arrive for
# ten names, so the shift must terminate in `configs` — which then fails `^[0-9]+$` and
# publishes the -1 sentinel rather than a plausible count.
#
# `coverage` MUST FOLLOW `configs` DOWN. `coverage` sits BEFORE the shift point and is a
# detector passthrough, so the greedy-tail guarantee protects `configs` and not it — left
# alone, this fixture publishes `configs=-1` beside a confident `at-floor`, and the close
# arm fires on `at-floor` alone. That pair silently CLOSES the coverage issue on a run that
# parsed no count at all. The vocabulary clamp cannot catch it (`at-floor` is IN the
# vocabulary), so the step ties the two explicitly: an unreadable count forces `unknown`.
mkfix shifted '{"live":0,"dead":0,"unverifiable":0,"probes":0,"configs":13,
 "configs_floor":16,"configs_expected":13,"configs_unread":[],
 "coverage":"at-floor","coverage_ratio":"","inventory_age_days":0,
 "stale":[],"unverifiable_keys":[]}'
r=$(run_step "$TMP/shifted" 0)
if [[ "$(out_val "$r" configs)" == "-1" ]]; then
  pass "an empty mid-list field shifts into the greedy tail and configs publishes -1"
else
  fail "a field shift left configs='$(out_val "$r" configs)' — a wrong-but-numeric count is fail-OPEN: it is the number the issue body, both email caveats and the close arm's comment all quote as fact"
fi
if [[ "$(out_val "$r" coverage)" == "unknown" ]]; then
  pass "an unreadable configs drags coverage to unknown, so the close arm cannot fire"
else
  fail "configs was unparseable but coverage published '$(out_val "$r" coverage)' — the close arm fires on at-floor, so this silently closes the coverage issue on a run that measured nothing"
fi
if [[ "$(out_val "$r" coverage_ratio)" == "-/-" ]]; then
  pass "the ratio is blanked alongside the forced-unknown coverage"
else
  fail "coverage_ratio='$(out_val "$r" coverage_ratio)' survived a forced-unknown coverage — both ops emails quote this ratio as measured fact"
fi

# ---------------------------------------------------------------------------
# T9-T11 — VOCABULARY PARITY. The cause set is derived from the detector source,
# so a new cause reds this suite until the workflow email learns to render it.
# ---------------------------------------------------------------------------
# DERIVE FROM THE EMITTED LITERAL, not from the internal state string. `UNVERIFIABLE:
# <cause>` is the PAIR_VERDICT map VALUE; what actually reaches the JSON the workflow
# parses is the second field of an `UNVERIFIABLE_ROWS+=(...)` push, produced by a `case`
# that translates the first into the second. Deriving from PAIR_VERDICT pinned the wrong
# side: renaming ONE row literal (`|probe-failed|` -> `|probe-timeout|`) while leaving
# its PAIR_VERDICT string intact left this suite fully green while the detector emitted
# a cause the email had no <li> for — the exact defect this file exists to catch.
# Verified by mutation.
# Digits are in the class: the edge-error family carries them. `edge-error-${_edge_code}` is a
# row TEMPLATE (one member per Cloudflare 1xxx code), sampled at 1000 (the zone-move code, which
# the email names on its own) and 1016 (a member only the family remedy covers).
mapfile -t CAUSES < <({ grep -oE 'UNVERIFIABLE_ROWS\+=\("\$\{base\}_ID/_SECRET\|[a-z0-9-]+\|' "$DETECTOR" \
                        | grep -oE '\|[a-z0-9-]+\|$' | tr -d '|'
                      if grep -qF 'UNVERIFIABLE_ROWS+=("${base}_ID/_SECRET|edge-error-${_edge_code}|' "$DETECTOR"; then
                        printf '%s\n' edge-error-1000 edge-error-1016
                      fi; } | sort -u)
EDGE_FAMILY_RE='^edge-error-1[0-9]{3}$'
# The two vocabularies must agree. They are separate literals in separate lines of the
# detector, so either can drift alone: a PAIR_VERDICT state with no `case` arm emits
# nothing (dead code), and an emitted cause with no PAIR_VERDICT state means the `case`
# invented one. Cardinality is the cheap cross-check — a member either extraction cannot
# see is otherwise silently exempt from every parity assertion below, and that exemption
# is invisible on a green run.
mapfile -t _PAIR_CAUSES < <(grep -oE 'UNVERIFIABLE:[a-z-]+' "$DETECTOR" | sed 's/^UNVERIFIABLE://' | sort -u)
# The unmapped-base row is pushed with a literal `|no-probe-configured|` field and has no
# PAIR_VERDICT state at all, so it is expected in CAUSES and not in _PAIR_CAUSES.
echo "T9a: the emitted cause vocabulary and the internal PAIR_VERDICT vocabulary agree"
_only_pair=()
for c in "${_PAIR_CAUSES[@]}"; do
  grep -qx "$c" <<<"$(printf '%s\n' "${CAUSES[@]}")" || _only_pair+=("$c")
done
if (( ${#_only_pair[@]} == 0 )); then
  pass "every PAIR_VERDICT state has a matching emitted row literal (${#_PAIR_CAUSES[@]} states, ${#CAUSES[@]} emitted)"
else
  fail "PAIR_VERDICT states with no matching emitted row literal: ${_only_pair[*]} — the case translating state to row has drifted, so the detector either emits a cause name nothing derived or drops one entirely"
fi
# `unknown` originates in the WORKFLOW's parser (r.get("cause","unknown")), not in the
# detector — so a detector-only derivation is blind to it, which is exactly where T3's
# fixture lives. T3 pins it as contract; the email must therefore explain it.
grep -qF 'r.get("cause","unknown")' <<<"$STEP_BODY" && CAUSES+=("unknown")
mapfile -t CAUSES < <(printf '%s\n' "${CAUSES[@]}" | sort -u)

# FLOOR AT THE CURRENT COUNT, not far below it. This was `>= 5` against 11 derived —
# six free slots, and a floor that slack cannot distinguish "the extraction broke" from
# "it worked". Measured: refactoring four detector cause literals behind a variable
# (invisible to the extraction) AND deleting their four email remedies left this suite
# 22/22 green, with T10 then checking 7 of 11 causes and the parity claim silently
# covering less. A DROP below this number means the extraction drifted; raise it when
# the detector legitimately grows a cause.
echo "T9: the cause vocabulary is complete (guards a silently-broken extraction)"
if (( ${#CAUSES[@]} >= 15 )); then
  pass "derived ${#CAUSES[@]} causes from the detector: ${CAUSES[*]}"
else
  fail "derived only ${#CAUSES[@]} causes — the extraction regex has drifted from the detector, and every parity assertion below would pass vacuously over an empty set"
fi

# The UNVERIFIABLE email body is the operator's per-cause remedy surface. Read from the
# step's PARSED `with.body`, not grepped out of the file: the previous `grep -F … -A 2 |
# head -4` window pinned a line offset, and this workflow's comments quote cause names.
UNVER_BODY=$(step_get "name:$UNVER_EMAIL_STEP" with.body) \
  || { echo "FATAL: could not read the UNVERIFIABLE email body" >&2; exit 2; }
echo "T10: every cause the detector can emit is explained in the UNVERIFIABLE email"
missing=()
# ANCHORED AT LIST-ITEM POSITION, via the SAME extraction its sibling T11 uses twenty lines
# down, and for the same reason T11 states: this body legitimately uses bare <code> for
# non-cause spans (access_hostname_for(), the script path, the coverage states `degraded` /
# `at-floor`, the output field names), so `grep -qF "<code>${c}</code>"` can be satisfied by
# a span that is not a per-cause remedy at all. No collision today — the collision arrives
# the first time a cause name is also a coverage state or an output field name, and T10 is
# then green over an email that explains nothing (cq-assert-anchor-not-bare-token).
#
# Deriving the SET once, rather than one grep per cause, is what keeps the two directions
# symmetric: T10 asks "is every derived cause in the rendered set", T11 asks "is every
# rendered entry a derived cause", and both now read the same rendered set.
mapfile -t _RENDERED_CAUSES < <(printf '%s' "$UNVER_BODY" \
         | grep -oE '<li><code>[a-z0-9-]+</code>( / <code>[a-z0-9-]+</code>)?' \
         | grep -oE '<code>[a-z0-9-]+</code>' | sed 's/<\/\?code>//g' | sort -u)
# The family remedy (`<code>edge-error-&lt;code&gt;</code>`) explains every member except 1000,
# which the email must name in its own entry.
# Inside an <li> span only, like the per-cause entries: a mention elsewhere is not a remedy.
_FAMILY_RENDERED=0
python3 -I -c 'import re, sys
sys.exit(0 if any("<code>edge-error-&lt;code&gt;</code>" in li for li in re.findall(r"<li>(.*?)</li>", sys.argv[1], re.S)) else 1)' \
  "$UNVER_BODY" && _FAMILY_RENDERED=1
for c in "${CAUSES[@]}"; do
  grep -qxF "$c" <<<"$(printf '%s\n' ${_RENDERED_CAUSES[@]+"${_RENDERED_CAUSES[@]}"})" && continue
  [[ "$c" =~ $EDGE_FAMILY_RE && "$c" != edge-error-1000 && "$_FAMILY_RENDERED" == 1 ]] && continue
  missing+=("$c")
done
if (( ${#missing[@]} == 0 )); then
  pass "all ${#CAUSES[@]} causes have a <li><code>cause</code> entry"
else
  fail "causes with no entry in the operator email: ${missing[*]} — the detector can emit these and the email cannot explain them, so the operator receives a remedy for a different problem (the exact defect #7134 removed one layer down)"
fi

echo "T11: the email does not explain a cause the detector cannot emit"
stale_entries=()
while IFS= read -r tok; do
  found=0
  for c in "${CAUSES[@]}"; do [[ "$tok" == "$c" ]] && { found=1; break; }; done
  (( found == 0 )) && stale_entries+=("$tok")
# NO membership filter on the input. The first version piped through
# `grep -E "^(${CAUSES[*]}|unknown)$"` — which keeps ONLY tokens already in CAUSES — and
# then asked whether each survivor was in CAUSES. `found` was always 1 and this assertion
# could not fail in either direction. Measured: injecting <code>bogus-orphan</code> into
# the email body left the suite 22/22 green.
#
# Anchored on `<li><code>` rather than a bare `<code>`, because the same body legitimately
# uses <code> for non-cause spans (access_hostname_for(), the script path, the coverage
# states) and those are not orphaned remedies. Cause entries are always at list-item
# position, optionally as a `<code>a</code> / <code>b</code>` pair sharing one remedy.
done < <(printf '%s' "$UNVER_BODY" \
         | grep -oE '<li><code>[a-z0-9-]+</code>( / <code>[a-z0-9-]+</code>)?' \
         | grep -oE '<code>[a-z0-9-]+</code>' | sed 's/<\/\?code>//g' | sort -u)
if (( ${#stale_entries[@]} == 0 )); then
  pass "no orphaned cause entries in the email"
else
  fail "email explains causes the detector no longer emits: ${stale_entries[*]} — dead remedies train the operator to skim"
fi

# ---------------------------------------------------------------------------
# T12 — the gate-absent arm must fire on CAUSES, not on VERDICT. The ladder is
# first-match (dead > unverifiable > clean), so a security finding gated on the
# verdict is dropped whenever any dead row co-occurs.
# ---------------------------------------------------------------------------
echo "T12: the gate-absent email arm keys on outputs.causes, independent of the verdict ladder"
GATE_IF=$(step_get "name:Email notification (token drift — ACCESS GATE MISSING)" if) || GATE_IF=""
if grep -qF "contains(steps.token_drift.outputs.causes, 'gate-absent')" <<<"$GATE_IF" \
   && ! grep -qE "outputs\.verdict *==" <<<"$GATE_IF"; then
  pass "gate-absent fires on causes, so a co-occurring dead row cannot pre-empt it"
else
  fail "the gate-absent arm does not key on outputs.causes (its if: is '${GATE_IF}') — with a first-match ladder, a dead row anywhere in the same run silently drops the 'nothing is gating this host' finding"
fi

# ---------------------------------------------------------------------------
# T13-T14d — the COVERAGE ISSUE CHANNEL. A degraded scan can still report
# `verdict: clean` and exit 0, matching NO email arm, so this issue is the only
# artifact that channel produces.
# ---------------------------------------------------------------------------
COV_IF=$(step_get "name:$COVERAGE_STEP" if) || COV_IF=""
COV_RUN=$(strip_comments "$(step_get "name:$COVERAGE_STEP" run)") || COV_RUN=""

echo "T13: narrow coverage has a delivery channel that survives a GREEN clean run"
# Three properties, all load-bearing, asserted on the step's OWN parsed `if:`:
#   always()   — a degraded run can exit 0, so failure()/success()-implicit would skip the
#                step on exactly the runs it exists for
#   degraded   — the state this channel's title, body and remedy describe
#   NO `!=`    — `token_drift` is matrix-gated, so on every other leg each output is '' and
#                `'' != 'at-floor'` is TRUE; the step then fires from a leg that never
#                scanned, with a blank body. Positive polarity is what makes it skip-safe.
if grep -qF 'always()' <<<"$COV_IF" \
   && grep -qF "steps.token_drift.outputs.coverage == 'degraded'" <<<"$COV_IF" \
   && ! grep -qF 'coverage !=' <<<"$COV_IF"; then
  pass "an arm fires on coverage alone, positively, independent of verdict/outcome"
else
  fail "the coverage arm's if: is '${COV_IF}' — it must be always() AND test coverage POSITIVELY. A degraded scan can yield verdict=clean, rc=0, outcome=success, so no email arm matches; and a negative test also matches the empty output published by the matrix leg where the detector never ran"
fi

echo "T13b: the coverage arm also covers 'unknown', which no email arm reaches"
if grep -qF "steps.token_drift.outputs.coverage == 'unknown'" <<<"$COV_IF"; then
  pass "an unmeasurable coverage still reaches the issue channel"
else
  fail "coverage=unknown has no channel. It is reachable with a CLEAN verdict (well-formed JSON that simply lacks 'configs'), and no email arm fires on clean — the verdict=='unavailable' email only covers the crash path"
fi

echo "T13c: the filer ALSO fires at 'at-floor' when a named config went unread"
# The third leg, and the counterpart to the close arm's `configs_unread` conjunct. Without it
# the run that the close arm now correctly DECLINES to close reaches nothing at all: `at-floor`
# matches no email arm, no ::warning:: arm and — before this leg — no issue arm, so an
# ephemeral rehearsal config padding the count back to the floor after a real config's read
# failed produced a GREEN cron run with no artifact whatsoever. Withholding a close and filing
# nothing is a channel that goes quiet on exactly the state it was widened to detect.
#
# Asserted on the step's own parsed `if:`, on the FULL comparison, and requiring BOTH halves of
# the conjunction to be present in one leg — `at-floor` alone anywhere in this expression would
# make the filer fire on every healthy run.
if grep -qE "outputs\.coverage[[:space:]]*==[[:space:]]*'at-floor'" <<<"$COV_IF" \
   && grep -qE "outputs\.configs_unread[[:space:]]*!=[[:space:]]*'-'" <<<"$COV_IF"; then
  pass "at-floor with a non-empty configs_unread still reaches the issue channel"
else
  fail "the coverage filer's if: is '${COV_IF}' — it must carry an (at-floor AND configs_unread != '-') leg. That run is the one the close arm declines to close, and it matches no email arm and no warning arm, so without this leg it is a GREEN cron run with no artifact at all: the credential silently skipped a config the inventory names and nothing anywhere says so"
fi

echo "T14: the filer is CREATE-OR-UPDATE-BODY — an existing issue is REWRITTEN, never commented on"
# The create-only shape this replaces froze the issue at whichever state filed FIRST:
# dedup here is label-scoped rather than title-scoped, so a `single-config`-era issue
# pinned a stale title and a remedy already performed, and a `degraded` -> `unknown`
# transition (a different fault with a different remedy) was never visible.
# Assert the CONTROL FLOW, not the log sentence: `create-only, not commenting` was an echo
# string, and keeping it while deleting the `exit 0` beneath it left the old suite green.
if grep -qF 'gh issue list --label "$LABEL" --state open' <<<"$COV_RUN" \
   && grep -qE 'gh issue edit "\$EXISTING" --title "\$TITLE" --body-file' <<<"$COV_RUN" \
   && ! grep -qF 'gh issue comment' <<<"$COV_RUN"; then
  pass "an existing open coverage issue has its title and body rewritten in place, and is never commented on"
else
  fail "the coverage filer must dedup on the open-issue query, rewrite the existing issue with 'gh issue edit --title --body-file', and never comment: coverage is a STANDING condition holding on every run until the credential is repaired, so create-or-comment posts ~730 comments a year — while create-only freezes the body at a state this run did not measure"
fi

echo "T14b: a failed UPDATE and a failed CREATE are both reported, not swallowed"
# `… 2>&1 | tail -2 || true` lost gh's exit code behind the pipe (tail exits 0) and then
# discarded what was left. The `gh issue create` here is a THREE-LINE backslash
# continuation, so a line-based grep for 'gh issue create.*| tail' cannot see a pipe added
# on its last line — join the continuations first, or the negative half is unfalsifiable.
COV_RUN_JOINED=$(printf '%s' "$COV_RUN" | sed -z 's/\\\n[[:space:]]*/ /g')
if grep -qF 'token_drift_coverage_update_failed' <<<"$COV_RUN" \
   && grep -qF 'token_drift_coverage_escalation_failed' <<<"$COV_RUN" \
   && ! grep -qE 'gh issue (create|edit).*\| *tail' <<<"$COV_RUN_JOINED"; then
  pass "both the edit and the create branch on their exit status and annotate on failure"
else
  fail "a failed 'gh issue edit' or 'gh issue create' leaves a GREEN step on a GREEN cron run with no correct issue and no annotation. A frozen body asserts a coverage state — and prescribes a remedy — this run did not measure (hr-no-dashboard-eyeball-pull-data-yourself)"
fi

echo "T14c: a failed dedup QUERY fails closed, rather than filing a duplicate"
if grep -qF 'token_drift_coverage_list_failed' <<<"$COV_RUN"; then
  pass "an errored 'gh issue list' declines to create instead of reading empty as 'none open'"
else
  fail "the dedup query's failure is indistinguishable from 'no issue open', and the create path reads empty as 'file one' — so every transient API fault adds a permanent duplicate"
fi

echo "T14d: the label re-assert is a SEPARATE '|| true' call, so it cannot swallow the edit's status"
# Folding `--add-label` into the body edit would swallow the body edit's exit status into
# the `|| true` the label re-assert needs — and a failed body update freezes the issue at
# whichever state filed first, the exact defect the update path exists to remove.
if grep -qE 'gh issue edit "\$EXISTING" --add-label action-required.*\|\| true' <<<"$COV_RUN" \
   && ! grep -qE 'gh issue edit "\$EXISTING" --title "\$TITLE" --body-file.*\|\| true' <<<"$COV_RUN"; then
  pass "the body edit's status is branched on; only the label re-assert is '|| true'"
else
  fail "the label re-assert and the body edit share one call, so '|| true' swallows the body edit's status — a failed rewrite is then indistinguishable from a successful one, and the issue silently freezes at the state that filed first while the label re-assert reports success"
fi

echo "T14e: the DEGRADED issue body names the UNREAD configs and the ratio, not just a count"
if grep -qF '${CONFIGS_UNREAD}' <<<"$COV_RUN" \
   && grep -qF '${COVERAGE_RATIO}' <<<"$COV_RUN" \
   && grep -qF '${CONFIGS_FLOOR}' <<<"$COV_RUN"; then
  pass "the body renders configs_unread, coverage_ratio and configs_floor"
else
  fail "the coverage issue body does not render the unread config names alongside the ratio and the floor — 'read 7 configs' does not tell the operator WHICH narrowing occurred, and the three (N1 role downgrade, N2 environment scoping, N3 a config-scoped token) have three different remedies. The unread list is the only field that discriminates them"
fi

echo "T14f: the close arm fires ONLY on 'at-floor', and closes rather than comments"
CLOSE_IF=$(step_get "name:$CLOSE_STEP" if) || CLOSE_IF=""
CLOSE_RUN=$(strip_comments "$(step_get "name:$CLOSE_STEP" run)") || CLOSE_RUN=""
_close_states=$(grep -Ec "outputs\.coverage[[:space:]]*==[[:space:]]*'(degraded|unknown)'" <<<"$CLOSE_IF")
if grep -qF "steps.token_drift.outputs.coverage == 'at-floor'" <<<"$CLOSE_IF" \
   && [[ "$_close_states" == "0" ]] \
   && grep -qF 'gh issue close' <<<"$CLOSE_RUN"; then
  pass "coverage recovery to at-floor closes the standing issue without an operator step, and no unhealthy state can trigger it"
else
  fail "the close arm's if: is '${CLOSE_IF}' (unhealthy states matched: ${_close_states}) — it must fire on 'at-floor' ALONE. Closing on 'degraded' or 'unknown' silences the channel on exactly the runs it exists for; firing on nothing makes the issue's stated closing condition ('a scheduled run reports coverage: at-floor') an operator step observable only by opening a GREEN cron run's log"
fi

echo "T14f2: 'at-floor' is NOT sufficient — the close arm carries all THREE conjuncts"
# `at-floor` says the credential read at least the DECLARED FLOOR. It does not say it read
# the configs the inventory NAMES, and it does not say anything was measured:
#   configs_unread == '-'      an ephemeral rehearsal config counts toward `configs` and pads
#                              it back to the floor ONE-FOR-ONE after a real config's read
#                              fails, so `at-floor` alone closes the operator's standing issue
#                              on a run that silently skipped a named config — and closes it
#                              quoting a healthy-looking ratio.
#   verdict != 'unavailable'   a credential that lists NAMES but reads no VALUES counts every
#                              config, satisfies the floor, and draws zero conclusions. The
#                              detector catches it ("PROBED ZERO", exit 2) and this conjunct
#                              is what stops that run closing the issue.
# ANCHORED ON SYNTAX A COMMENT CANNOT PRODUCE: asserted over the step's own PARSED `if:`
# expression, and on the full comparison (`outputs.configs_unread == '-'`), never on the bare
# field names — the workflow's comment block beside this step names both fields repeatedly
# while explaining why they are there (cq-assert-anchor-not-bare-token).
_t14f2=1
grep -qE "outputs\.configs_unread[[:space:]]*==[[:space:]]*'-'" <<<"$CLOSE_IF" \
  || { _t14f2=0; echo "    the close arm does not require configs_unread == '-'"; }
grep -qE "outputs\.verdict[[:space:]]*!=[[:space:]]*'unavailable'" <<<"$CLOSE_IF" \
  || { _t14f2=0; echo "    the close arm does not require verdict != 'unavailable'"; }
if [[ "$_t14f2" == "1" ]]; then
  pass "the close arm requires at-floor AND configs_unread=='-' AND verdict!='unavailable'"
else
  fail "the close arm's if: is '${CLOSE_IF}' — gating on 'at-floor' alone auto-closes the operator's standing coverage issue on a run that skipped a config the inventory names (an ephemeral rehearsal config pads the count back to the floor one-for-one) or that drew no conclusion at all. That is 'a clean bill of health for a question never asked' reproduced at the close arm, and it is strictly WORSE than the pre-PR behaviour, where a failed per-config read exited 2 and fired the DETECTOR-UNAVAILABLE email every run"
fi

echo "T14g: the close comment INTERPOLATES the measured denominator, never a hardcoded 13"
# IT USED TO ASSERT THE LITERAL `13/13` WAS PRESENT. That is the guard restating the value it
# guards: it pinned the literal's PRESENCE and never that it EQUALS the floor or the inventory
# count. Measured — apply the growth edit the inventory's own header prescribes (append
# `prd_git_data`, raise DOPPLER_CONFIGS_FLOOR to 14 in the same PR) and this suite went fully
# GREEN while the auto-close comment on the operator's P1 issue rendered "at `14/14` — the
# credential read 14 of the 13 configs the committed inventory names ... That is 13/13 in the
# steady state". Two false statements, on the one artifact that tells the operator the incident
# is over. Assert the WIRING instead: the run body must interpolate the output, and the step's
# `env:` must actually supply it (an interpolation of a variable no `env:` sets renders empty).
_t14g=1
grep -qF '${CONFIGS_EXPECTED}' <<<"$CLOSE_RUN" \
  || { _t14g=0; echo "    the close comment does not interpolate \${CONFIGS_EXPECTED}"; }
grep -qF '${COVERAGE_RATIO}' <<<"$CLOSE_RUN" \
  || { _t14g=0; echo "    the close comment does not interpolate \${COVERAGE_RATIO}"; }
grep -qE '(^|[^0-9])13/13([^0-9]|$)' <<<"$CLOSE_RUN" \
  && { _t14g=0; echo "    the close comment hardcodes 13/13 — it goes stale the moment the floor legitimately rises"; }
_close_expected=$(step_get "name:$CLOSE_STEP" env.CONFIGS_EXPECTED) || _close_expected=""
[[ "$_close_expected" == '${{ steps.token_drift.outputs.configs_expected }}' ]] \
  || { _t14g=0; echo "    the close step's env: does not carry CONFIGS_EXPECTED (it is '${_close_expected}')"; }
if [[ "$_t14g" == "1" ]]; then
  pass "the close comment renders the run's own configs_expected and ratio, and hardcodes neither"
else
  fail "the close comment must state what coverage was restored TO by interpolating this run's measurements, not by restating a literal. A hardcoded 13 survives every growth edit and every floor change — and the operator reads that comment exactly once, to decide the incident is over"
fi

echo "T14h: a dead ISSUE channel has an email backstop gated on either filer's channel_failed"
CHAN_IF=$(step_get "name:$CHANNEL_EMAIL_STEP" if) || CHAN_IF=""
if grep -qF "always()" <<<"$CHAN_IF" \
   && grep -qF "steps.coverage_issue.outputs.channel_failed == 'true'" <<<"$CHAN_IF" \
   && grep -qF "steps.coverage_close.outputs.channel_failed == 'true'" <<<"$CHAN_IF" \
   && grep -qF 'channel_failed=true' <<<"$COV_RUN" \
   && grep -qF 'channel_failed=true' <<<"$CLOSE_RUN"; then
  pass "both filers publish channel_failed and one always() email arm gates on either"
else
  fail "the coverage finding's only channel is a GitHub issue, and when THAT is what failed the sole artifact is a named ::error:: on a still-GREEN cron run (every path runs under continue-on-error and several 'exit 0' deliberately). The backstop email's if: is '${CHAN_IF}' — it must be always() and gate positively on coverage_issue AND coverage_close channel_failed, and both steps must set it"
fi

echo "T14h2: the backstop ALSO gates on each filer's outcome, which the flag cannot see"
# THE FLAG IS BLIND TO A STALL. Both filers carry `timeout-minutes: 2` plus
# `continue-on-error: true`, so a `gh` call that HANGS is killed AFTER `channel_failed=false`
# has been written and BEFORE `fail_channel` can overwrite it. Result: job green, no issue
# filed or closed, no email sent, and no named slug emitted — the single failure mode this
# backstop exists for, and gating on the flag alone is blind to precisely it.
#
# `outcome` is populated under `continue-on-error` and is `skipped` (never `failure`) for a
# skipped step, so these legs preserve the positive polarity that keeps every matrix leg but
# `apps/web-platform/infra`, and every healthy run, from firing the email.
_t14h2=1
for _st in coverage_issue coverage_close; do
  grep -qE "steps\.${_st}\.outcome[[:space:]]*==[[:space:]]*'failure'" <<<"$CHAN_IF" \
    || { _t14h2=0; echo "    the backstop does not gate on steps.${_st}.outcome == 'failure'"; }
done
grep -qE "steps\.(coverage_issue|coverage_close)\.outcome[[:space:]]*!=" <<<"$CHAN_IF" \
  && { _t14h2=0; echo "    the backstop tests an outcome NEGATIVELY, which also matches the skipped matrix leg"; }
if [[ "$_t14h2" == "1" ]]; then
  pass "both filers' outcome == 'failure' arm the backstop, positively"
else
  fail "the backstop's if: is '${CHAN_IF}' — it must carry an outcome == 'failure' leg for BOTH filers. A stalled gh call is killed by timeout-minutes after channel_failed=false is written and before it can be flipped, so the flag stays false, the job stays green, nothing is filed, no slug is emitted, and no email is sent"
fi

# ---------------------------------------------------------------------------
# T15-T16b — the IN-RUN annotations. Deriving coverage correctly and showing it
# to nobody is the defect this whole signal exists to fix.
# ---------------------------------------------------------------------------
echo "T15: a DEGRADED scan EMITS the ::warning:: annotation, naming the ratio and the unread list"
run_step "$TMP/degraded" 0 >/dev/null
if grep -q '::warning::.*Doppler config' "$STEP_STDOUT" \
   && grep -q '7/13' "$STEP_STDOUT" \
   && grep -q 'Unread: ci,cli' "$STEP_STDOUT"; then
  pass "the annotation is emitted with the ratio and the unread names, not merely derivable"
else
  fail "no ::warning:: carrying the ratio and the unread list on a degraded scan — the derivation was previously pinned while its only in-run surface was not, and a warning that omits WHICH configs went unread cannot distinguish the three narrowings"
fi

echo "T16: an AT-FLOOR scan does NOT emit the warning (no hedge when there is nothing to hedge)"
run_step "$TMP/clean" 0 >/dev/null
# POSITIVE CONTROL. A negative assertion over a log file is satisfied by an EMPTY log —
# a step that died before its first echo passes it vacuously. The verdict line is the last
# thing the step prints before its warning arms, so requiring it proves the step ran all
# the way there and then chose to stay quiet.
if grep -q 'token-drift verdict: clean' "$STEP_STDOUT" \
   && ! grep -q '::warning::' "$STEP_STDOUT"; then
  pass "a scan at the declared floor reaches its verdict line and emits no warning at all"
else
  fail "either the step did not reach its verdict line (so the 'no warning' half is vacuous) or it warned at full coverage — an unconditional hedge is the defect the enforce step's own comment records removing ('a hedge that fires when there is nothing to hedge makes a true alarm look uncertain')"
fi

echo "T16b: an UNMEASURABLE coverage emits its own, differently-worded annotation"
# The `unknown` branch of the ::warning:: was unpinned while its sibling was pinned —
# measured: deleting the branch entirely, and widening the degraded branch's test to
# `!= "at-floor"` (which makes an unreadable verdict file announce "read -/- Doppler
# config(s), below its declared floor of -1"), both left the suite green. That is T15's
# own defect one branch over, and the two states have DISJOINT remedies: `degraded` says
# the credential was narrowed, `unknown` says the detector could not run and the
# credential must not be touched.
run_step "$TMP/corrupt" 0 >/dev/null
if grep -q '::warning::.*could not measure its own coverage' "$STEP_STDOUT" \
   && ! grep -q '::warning::.*below its declared floor' "$STEP_STDOUT"; then
  pass "an unreadable verdict file says so, rather than reporting a narrowed credential"
else
  fail "coverage=unknown did not emit its own annotation — a detector that could not run is being described to the operator as a narrowed credential, whose remedy is unperformable on that path (there is nothing to widen: since #7234 the credential is thirteen config-scoped tokens keyed off the committed inventory, not one project-scoped identity that could be granted more), so the state never clears"
fi

# ---------------------------------------------------------------------------
# T17 — the EXTERNAL floor assertion. A declared number is exact about what the
# step demands, but a number cannot catch its own reduction: a floor edited DOWN
# in the same change that narrows the grant would hold the scan at `at-floor`
# while coverage regressed.
# ---------------------------------------------------------------------------
echo "T17: a floor BELOW the pinned minimum of 16 downgrades the run to degraded"
_t17=1
# 15 is one below; 0 is the degenerate floor every count satisfies. Both must downgrade.
for lowered in 15 0; do
  mkfix lowfloor "{\"live\":9,\"dead\":0,\"unverifiable\":0,\"probes\":9,\"configs\":13,
 \"configs_floor\":${lowered},\"configs_expected\":13,\"configs_unread\":[],
 \"coverage\":\"at-floor\",\"coverage_ratio\":\"13/${lowered}\",\"inventory_age_days\":0,
 \"stale\":[],\"unverifiable_keys\":[]}"
  c=$(out_val "$(run_step "$TMP/lowfloor" 0)" coverage)
  [[ "$c" == "degraded" ]] || { _t17=0; echo "    configs_floor=${lowered} published coverage='$c'"; }
done
# And a floor AT or ABOVE the minimum must NOT be downgraded — an assertion that fires on
# everything is not an assertion.
c_ok=$(out_val "$(run_step "$TMP/clean" 0)" coverage)
c_grown=$(out_val "$(run_step "$TMP/grown" 0)" coverage)
[[ "$c_ok" == "at-floor" && "$c_grown" == "at-floor" ]] || { _t17=0; echo "    floor 16 published '$c_ok', growth published '$c_grown'"; }
if [[ "$_t17" == "1" ]]; then
  pass "floors of 15 and 0 downgrade to degraded; a floor of 16 (and growth above it) does not"
else
  fail "the external floor assertion did not behave as '< 16 -> degraded, >= 16 -> unchanged' — three places must move together to defeat this pin (the run-time assertion, the consumer-suite integer, and the inventory-equality pin), and an assertion that fires on every run or on none is not one of them"
fi

echo "T17b: the floor assertion is GUARDED on 'unknown' — an unreadable run is not re-graded"
# The ladder's evaluation order is pinned `unknown` -> `degraded` -> `at-floor`. Re-grading
# `unknown` into `degraded` would claim a measurement was made, and route the operator to
# the credential remedy on a path where the credential is not the fault.
mkfix unk_lowfloor '{"live":0,"dead":0,"unverifiable":0,"probes":0,"configs":-1,
 "configs_floor":0,"configs_expected":13,"configs_unread":[],
 "coverage":"unknown","coverage_ratio":"-/-","inventory_age_days":0,
 "stale":[],"unverifiable_keys":[]}'
c=$(out_val "$(run_step "$TMP/unk_lowfloor" 0)" coverage)
if [[ "$c" == "unknown" ]]; then
  pass "coverage=unknown at a floor of 0 stays unknown, not degraded"
else
  fail "an unknown coverage at a sub-minimum floor was re-graded to '$c' — 'unknown' means the detector could not run, and its issue body says in as many words 'do not touch the Doppler identity'. Re-grading it to degraded swaps that for the credential remedy, which fixes nothing and never clears"
fi

# ---------------------------------------------------------------------------
# T18-T20 — the verdict ladder and the rendered caveats.
# ---------------------------------------------------------------------------
echo "T18: unverifiable rows publish verdict=unverifiable (the ladder branch actually fires)"
v=$(out_val "$(run_step "$TMP/two" 1)" verdict)
if [[ "$v" == "unverifiable" ]]; then
  pass "unver>0 with dead=0 publishes verdict=unverifiable"
else
  fail "expected verdict=unverifiable, got '$v' — widening the ladder's unver threshold silently disables the UNVERIFIABLE email arm entirely"
fi

echo "T19: both verdict-bearing email bodies carry ONE byte-identical coverage caveat"
# The caveat is the same sentence, in the same medium, for the same reader, in two email
# bodies — and nothing pinned the copies to each other. A presence-only check stays green
# while one is reworded and the other is not, leaving the DEAD and UNVERIFIABLE emails
# disagreeing about what coverage means, in the one sentence whose entire job is to stop
# `clean` being over-read. Same two-copies-one-pin shape as the #7134 defect this suite
# exists for, so: assert the copies are byte-identical.
#
# Read from the PARSED bodies, not from the file: a `grep -oP` over the workflow also
# matches the caveat quoted inside a comment, which would satisfy both the count and the
# uniqueness check without either email carrying it.
DEAD_BODY=$(step_get "name:$DEAD_EMAIL_STEP" with.body) \
  || { echo "FATAL: could not read the DEAD email body" >&2; exit 2; }
_t19=1
mapfile -t _CAVEATS < <(grep -oP '<em>Scan coverage:.*?</em>' <<<"${DEAD_BODY}"$'\n'"${UNVER_BODY}")
if (( ${#_CAVEATS[@]} != 2 )); then
  _t19=0
  echo "    expected exactly 2 coverage caveats (one per verdict-bearing body), found ${#_CAVEATS[@]}"
elif [[ "${_CAVEATS[0]}" != "${_CAVEATS[1]}" ]]; then
  _t19=0
  echo "    the two coverage caveats are not byte-identical"
fi
# And the caveat must carry the fields #7159 added. A caveat naming only the state is the
# denominatorless claim `multi-config` was retired for.
for field in 'outputs.coverage_ratio' 'outputs.configs_floor' 'outputs.configs_expected' 'outputs.configs_unread'; do
  grep -qF "$field" <<<"${_CAVEATS[0]:-}" || { _t19=0; echo "    the caveat omits ${field}"; }
done
if [[ "$_t19" == "1" ]]; then
  pass "the DEAD and UNVERIFIABLE bodies carry one identical caveat rendering ratio, floor, expected and unread"
else
  fail "a verdict-bearing email lost or reworded its coverage caveat — the reader is told a finding without being told how much of the fleet was actually looked at, and two bodies disagreeing about what coverage means is the exact defect this suite exists for"
fi

echo "T20: the verdict log line carries floor: and ratio:, not just the verdict"
run_step "$TMP/degraded" 0 >/dev/null
if grep -q 'token-drift verdict: clean .*floor: 16.*ratio: 7/13' "$STEP_STDOUT"; then
  pass "the echoed verdict line is a CONSUMER of the new fields"
else
  fail "the verdict log line does not carry both 'floor:' and 'ratio:' — the Observability discoverability_test greps this line's prefix, so the prefix keeps matching while the asserted fields are absent, and a `clean` verdict is printed with nothing qualifying its scope"
fi

# ---------------------------------------------------------------------------
# T21-T22 — THE STALE-DENOMINATOR CAVEAT. The >90-day rule exists TWICE in
# production: the detector emits `coverage_caveat`, and this step INDEPENDENTLY
# re-derives the same threshold from `inventory_age_days`. The producer suite
# pins the detector's copy; nothing pinned this one.
# ---------------------------------------------------------------------------
mkfix stale_inv '{"live":9,"dead":0,"unverifiable":0,"probes":9,"configs":13,
 "configs_floor":16,"configs_expected":13,"configs_unread":[],
 "coverage":"at-floor","coverage_ratio":"13/13","inventory_age_days":400,
 "coverage_caveat":"inventory is 400 days old (>90) — the denominator may no longer describe the project",
 "stale":[],"unverifiable_keys":[]}'

echo "T21: an inventory older than 90 days prints the staleness caveat and moves NO state"
# EVERY OTHER FIXTURE IN THIS FILE SETS inventory_age_days TO 0, 1 OR 2, so the workflow's own
# copy of the >90 threshold was exercised by nothing at all — deleting the whole branch, or
# inverting it to `< 90`, left the suite green. The threshold is duplicated across the
# producer and the consumer, which is the two-copies-one-pin shape this file exists for.
#
# BOTH HALVES. The caveat must PRINT (a derivation shown to nobody is the defect this whole
# signal exists to fix), and it must move nothing: the inventory REPORTS and gates nothing, so
# a 400-day-old file must still publish at-floor. If staleness could move a state, an
# un-regenerated file would be able to derive the unhealthy state — or, inverted, to close the
# channel — on the strength of its own mtime.
r=$(run_step "$TMP/stale_inv" 0)
_t21=1
[[ "$(out_val "$r" coverage)" == "at-floor" ]] || { _t21=0; echo "    a stale inventory moved coverage to '$(out_val "$r" coverage)'"; }
[[ "$(out_val "$r" inventory_age_days)" == "400" ]] || { _t21=0; echo "    inventory_age_days published '$(out_val "$r" inventory_age_days)', not 400"; }
grep -q 'token-drift coverage caveat: the committed config inventory is 400 days old' "$STEP_STDOUT" \
  || { _t21=0; echo "    the step did not print its own staleness caveat"; }
# POSITIVE CONTROL on the negative half: a FRESH inventory must NOT print it. A caveat that
# fires at every age is not a threshold, and this branch is the only in-run surface saying the
# denominator may be wrong.
run_step "$TMP/clean" 0 >/dev/null
grep -q 'token-drift coverage caveat' "$STEP_STDOUT" \
  && { _t21=0; echo "    a 0-day-old inventory also printed the staleness caveat"; }
if [[ "$_t21" == "1" ]]; then
  pass "a 400-day-old inventory prints the caveat, publishes age 400, and stays at-floor; a fresh one prints nothing"
else
  fail "the workflow re-derives the >90-day staleness rule independently of the detector, and nothing exercised it — every other fixture here sets the age to 0, 1 or 2. Deleting the branch, or flipping it to fire on a FRESH inventory, is invisible without this case; and if staleness ever moved a state, an un-regenerated file could derive the healthy state from its own mtime"
fi

echo "T22: coverage_caveat is PUBLISHED as an output and rendered in both verdict emails"
# IT HAD NO CONSUMER. The detector emitted it, the producer suite pinned it, and the workflow
# read it nowhere — so the one sentence saying "the denominator in this ratio may not describe
# the project any more" reached the operator in neither email. Emitted-and-unread is the same
# dead-channel shape as derived-and-unshown, which is the defect this whole signal exists for.
#
# IT MUST NOT RIDE THE `read -r`. The caveat is free text with SPACES; IFS word-splitting would
# scatter it across the remaining names and shift `configs`, which is exactly the greedy-tail
# failure T8c pins — manufactured on purpose. So it gets its own extraction, and this case
# proves the extraction works AND that `configs` beside it is undisturbed.
_t22=1
r=$(run_step "$TMP/stale_inv" 0)
[[ "$(out_val "$r" coverage_caveat)" == *"400 days old"* ]] \
  || { _t22=0; echo "    coverage_caveat published '$(out_val "$r" coverage_caveat)'"; }
[[ "$(out_val "$r" configs)" == "13" ]] \
  || { _t22=0; echo "    the multi-word caveat shifted the greedy tail: configs='$(out_val "$r" configs)'"; }
# The `-` sentinel on the path where the detector emitted none, for the same reason every
# other list-valued field carries one: a bare `key=` matches no positive-polarity consumer.
[[ "$(out_val "$(run_step "$TMP/clean" 0)" coverage_caveat)" == "-" ]] \
  || { _t22=0; echo "    an absent caveat did not publish the '-' sentinel"; }
for _body_var in DEAD_BODY UNVER_BODY; do
  grep -qF 'outputs.coverage_caveat' <<<"${!_body_var}" \
    || { _t22=0; echo "    ${_body_var} does not render outputs.coverage_caveat"; }
done
if [[ "$_t22" == "1" ]]; then
  pass "coverage_caveat is published, sentinel-guarded, harmless to the greedy tail, and rendered in both verdict-bearing emails"
else
  fail "coverage_caveat was emitted by the detector and read by nothing. The operator reads the ratio in both verdict emails; the caveat is the only thing that says the DENOMINATOR in that ratio may be stale, missing or unparseable. Either it is rendered beside the ratio or it should not be emitted at all"
fi

# hcl_uncommented <file> — strip `#` line comments, keeping code. Not a full HCL lexer: it
# does not know about `#` inside a quoted string, and it does not need to — no attribute in
# this file carries one, and F5's regex-literal assertion below would red if one appeared.
# Strips `#` AND `//` line comments AND `/* … */` blocks. All three are HCL comment forms,
# and stripping only `#` left C-a defeatable: a `/* … */` block containing a commented-out
# `config = each.key` satisfies C-a's anchored positive while the live attribute binds a
# `local.` (not a string literal, so the negative grep never fires). Measured — that .tf
# passes 60/60 with 13 tokens all bound to one config, which is the exact defect C-a is the
# pre-merge gate for. Not a full HCL lexer: it does not know about `#`/`//` inside a quoted
# string, and does not need to — no attribute in the guarded file carries one, and F5's
# regex-literal assertion would red if one appeared.
hcl_uncommented() {
  # `-z` on the FIRST pass is load-bearing: a `/* … */` block spans lines, and plain `sed`
  # is line-oriented, so a line-scoped pattern silently matches nothing and the block
  # survives whole. Measured — the first version of this fix left the bypass passing 60/60.
  # `-z` makes the file one record so the block pattern can span newlines.
  sed -Ez ':a; s@/\*([^*]|\*+[^*/])*\*+/@@g; ta' "$1" \
    | sed -E 's@(^|[[:space:]])(#|//).*$@@'
}

# ---------------------------------------------------------------------------
# F1-F3 — THE FLOOR PIN (AC29.3). Repo-internal: no credential, no network.
# This is the CI check that fails when the floor and the inventory drift apart.
#
# Three places must move together to lower the floor alongside a narrowed grant:
# the run-time `configs_floor >= 16` assertion (T17), this named integer, and the
# inventory-equality pin below. Defeating it requires editing a test whose only
# purpose is to stop that edit.
# ---------------------------------------------------------------------------
FLOOR_MINIMUM=16

echo "F1: DOPPLER_CONFIGS_FLOOR is declared in the step's own env: and parses as an integer"
if [[ "$WF_FLOOR" =~ ^[0-9]+$ ]]; then
  pass "env.DOPPLER_CONFIGS_FLOOR='${WF_FLOOR}' parses as a non-negative integer"
else
  fail "env.DOPPLER_CONFIGS_FLOOR is '${WF_FLOOR}', which is not an integer — the step's own guard then writes coverage=unknown and exits 2 on every scheduled run, which is a permanently dead detector rather than a silent one, but still a dead one"
fi

echo "F2: the declared floor is at or above the pinned minimum of ${FLOOR_MINIMUM}"
if [[ "$WF_FLOOR" =~ ^[0-9]+$ ]] && (( 10#$WF_FLOOR >= FLOOR_MINIMUM )); then
  pass "DOPPLER_CONFIGS_FLOOR=${WF_FLOOR} >= ${FLOOR_MINIMUM}"
else
  fail "DOPPLER_CONFIGS_FLOOR is '${WF_FLOOR}', below the pinned minimum of ${FLOOR_MINIMUM} — a floor lowered in the same change that narrows the grant holds the scan at 'at-floor' while coverage regresses, which is the one failure this whole coverage ladder exists to make impossible"
fi

# `grep -c` exits 1 on zero matches, so the status is captured rather than allowed to
# collapse a legitimate 0 into an empty string.
INV_RAW_COUNT=$(grep -cE '^[a-z0-9_]+$' "$INVENTORY") || INV_RAW_COUNT=0
# DEDUPED, because the SUT dedupes. See F3b for the divergence this closes.
INV_COUNT=$(grep -E '^[a-z0-9_]+$' "$INVENTORY" | sort -u | grep -c .) || INV_COUNT=0

echo "F2b: the floor is bounded ABOVE as well as below — it EQUALS the inventory count"
# F2 asserted only `>=`, with no ceiling anywhere and T17 exercising only downward (12, 0).
# Measured: a floor of 99 with the inventory padded to 99 names passes F2, F3 and the
# run-time re-assertion — and reds the twice-daily cron forever, because the live project
# can never reach 99. A one-sided ratchet stops the floor being lowered to hide a narrowing
# and does nothing about a floor raised past what the credential can possibly read; the
# second is quieter, because "the alarm has been red for months" reads as an alarm working.
# The equality is asserted against the DEDUPED inventory count for the reason F3b states.
# AND A CEILING THAT THE INVENTORY CANNOT MOVE. Equality alone is not a ceiling: the
# measured S3 mutation raises the floor to 99 AND pads the inventory to 99 names, which
# satisfies every equality in this file while reddening the twice-daily cron forever —
# quietly, because "that alarm has been red for months" reads as an alarm doing its job.
# FLOOR_HEADROOM is a small, deliberate band above the pinned minimum: the project's known
# growth is `prd_git_data` at git-data birth plus ephemeral rehearsal configs, and ephemeral
# ones need no floor edit at all (they only push the count ABOVE it, which the one-sided
# `>=` absorbs). Raising the floor past MINIMUM+HEADROOM is a real event and should cost a
# deliberate edit here, alongside the three `13`s named in the inventory's own header.
FLOOR_HEADROOM=3
_f2b=1
[[ "$WF_FLOOR" =~ ^[0-9]+$ ]] && (( 10#$WF_FLOOR == 10#$INV_COUNT )) \
  || { _f2b=0; echo "    floor ${WF_FLOOR} != inventory count ${INV_COUNT}"; }
[[ "$WF_FLOOR" =~ ^[0-9]+$ ]] && (( 10#$WF_FLOOR <= FLOOR_MINIMUM + FLOOR_HEADROOM )) \
  || { _f2b=0; echo "    floor ${WF_FLOOR} exceeds the ceiling of $((FLOOR_MINIMUM + FLOOR_HEADROOM)) (minimum ${FLOOR_MINIMUM} + headroom ${FLOOR_HEADROOM})"; }
if [[ "$_f2b" == "1" ]]; then
  pass "DOPPLER_CONFIGS_FLOOR=${WF_FLOOR} == ${INV_COUNT} and <= $((FLOOR_MINIMUM + FLOOR_HEADROOM)): bounded above and below"
else
  fail "DOPPLER_CONFIGS_FLOOR='${WF_FLOOR}' must EQUAL the inventory count (${INV_COUNT}) and stay within ${FLOOR_HEADROOM} of the pinned minimum (${FLOOR_MINIMUM}). A floor above what the project can contain is unreachable by any credential and reds the cron twice daily forever; padding the inventory to match it satisfies every equality here while doing exactly that"
fi

echo "F3: the declared floor EQUALS the committed inventory's DEDUPED name count"
if [[ "$WF_FLOOR" =~ ^[0-9]+$ ]] && [[ "$INV_COUNT" =~ ^[0-9]+$ ]] && (( 10#$WF_FLOOR == 10#$INV_COUNT )); then
  pass "DOPPLER_CONFIGS_FLOOR=${WF_FLOOR} == ${INV_COUNT} distinct bare name lines in $(basename "$INVENTORY")"
else
  fail "DOPPLER_CONFIGS_FLOOR='${WF_FLOOR}' but apps/web-platform/infra/doppler-config-inventory.txt lists ${INV_COUNT} distinct names. The change that alters the project's config set owns BOTH edits in the same PR — re-run the '# command:' line in the inventory's header and update the floor. This assertion reads no credential and makes no network call, so it cannot be defeated by narrowing the credential; that is the whole reason it lives here rather than in a live-Doppler verification step"
fi

echo "F3b: the raw and DEDUPED inventory counts agree — a duplicate line is loud, not silent"
# THE TWO SIDES COUNTED DIFFERENT THINGS, and F3 rested on the claim that they did not.
# F3 used `grep -cE '^[a-z0-9_]+$'` — RAW lines. The detector parses the same file with
# `grep -E '^[a-z0-9_]+$' | sort -u` — DEDUPED. Measured on the committed file: append one
# duplicate `prd` line and set the floor to 14 and F3 saw 14 == 14, F2 saw 14 >= 13, and the
# detector saw 13 — a permanent `degraded` that every gate in this suite waved through, with
# the run-time `>= 13` re-assertion agreeing.
#
# F3 dedupes now, which closes the divergence. This assertion is the SEPARATE half: making
# F3 dedupe alone would turn a duplicate line into a silent equality (13 == 13, nothing said)
# rather than a failure, and a duplicated name is a real defect in a file whose whole job is
# to name the configs the credential must reach.
if (( 10#$INV_RAW_COUNT == 10#$INV_COUNT )); then
  pass "${INV_RAW_COUNT} name lines, ${INV_COUNT} distinct — no duplicates"
else
  fail "apps/web-platform/infra/doppler-config-inventory.txt has ${INV_RAW_COUNT} name lines but only ${INV_COUNT} distinct ones. The detector dedupes and this pin dedupes, so the duplicate does not shift the gate — but the file is the operator's statement of which configs must be reachable, and a repeated name means it was hand-edited rather than regenerated. Re-run the '# command:' line in its header"
fi

echo "F4: every Doppler config the infra Terraform NAMES appears in the inventory"
# NOTHING TIED THE INVENTORY'S CONTENT TO ANYTHING. Measured: replace all 13 names with
# `zzz_nonexistent_01..13` and every assertion in this file stays green — the counts still
# match, the floor still equals them — while production prints ratio `13/13` and lists 13
# configs that do not exist in `configs_unread`, in both ops emails and the standing issue
# body. The counts were pinned; the NAMES were pinned by nothing.
#
# WHAT THIS CAN AND CANNOT DO. No offline check can confirm a name exists in live Doppler —
# that needs the credential, and a credential-derived denominator narrows in lockstep with
# the numerator, which is the whole reason the inventory is committed rather than fetched.
# What IS checkable offline: the infra Terraform NAMES several configs directly
# (`config = "prd_terraform"` and friends), and every one of those must be in the inventory,
# because a config the infrastructure depends on is by construction a config the scan must
# reach. That is a strict subset of the 13 and is stated as such — it kills the wholesale
# rename and any regeneration that drops a depended-on config, and it says nothing about the
# remainder.
INFRA_DIR="$REPO_ROOT/apps/web-platform/infra"
# COMMENT-STRIPPED, for the same reason F5 and C-a are (cq-assert-anchor-not-bare-token).
# This used to grep the RAW .tf files, so any `config = "<name>"` written in PROSE counted as
# a Terraform reference — and `token-drift-read-tokens.tf`'s header documents the mis-binding
# hazard by quoting `config = "prd"` verbatim, several times. Measured before and after this
# change: both extractions yield the same five names today, so nothing is being loosened. What
# it fixes is the NON-VACUITY GUARD below: with raw greps, deleting every real `config = "…"`
# attribute in the whole directory would still leave the guard satisfied by comment prose, so
# the one check that exists to catch a drifted extraction could be held up by a sentence.
mapfile -t _TF_CONFIGS < <(
  for _tf in "$INFRA_DIR"/*.tf; do
    [[ -f "$_tf" ]] || continue
    hcl_uncommented "$_tf"
  done 2>/dev/null | grep -ohE 'config[[:space:]]*=[[:space:]]*"[a-z0-9_]+"' \
                   | grep -oE '"[a-z0-9_]+"' | tr -d '"' | LC_ALL=C sort -u
)
unset _tf
_f4=1
if (( ${#_TF_CONFIGS[@]} == 0 )); then
  _f4=0
  echo "    the extraction found NO config names in ${INFRA_DIR}/*.tf (comments stripped) — it has drifted, and this assertion would pass vacuously"
fi
_inv_names=$(grep -E '^[a-z0-9_]+$' "$INVENTORY" | sort -u)
for _c in ${_TF_CONFIGS[@]+"${_TF_CONFIGS[@]}"}; do
  grep -qxF "$_c" <<<"$_inv_names" || { _f4=0; echo "    Terraform names config '${_c}' but the inventory does not list it"; }
done
if [[ "$_f4" == "1" ]]; then
  pass "all ${#_TF_CONFIGS[@]} Terraform-referenced configs are present in $(basename "$INVENTORY")"
else
  fail "the committed inventory must contain every Doppler config the infra Terraform names — those are configs production depends on, so a scan that cannot reach them is exactly the fan-out blindness this detector exists for. A regenerated-and-wrong or hand-edited inventory otherwise prints a healthy ratio over names that mean nothing, and lists nonexistent configs to the operator as 'not read'"
fi

echo "F4b: the inventory's name set never SHRINKS — it is a SUPERSET of the merge base's"
# THE ONE LAYER THAT IS NOT COUNT-FRAMED, and the gap that made it necessary.
#
# F2, F2b, F3 and the workflow's run-time re-assertion all bound a COUNT. Since #7234 the
# thing that matters is a SET: these name lines ARE the `for_each` key set, so the reach of
# the whole scan is the set, not its cardinality. A RENAME moves no count at all — swap
# `prd_cla` for `prd_cla_v2` and F2b's equality holds, F3 holds, F5's derived list still has
# 13 names, the run-time `>= 13` holds, and the scan reports a clean 13/13 while one config
# goes permanently unread and a token is minted for a config that does not exist. The
# 14->13 round trip the inventory's own header describes is the same blindness with the
# count moving DOWN and every pinned literal moving down with it.
#
# WHY NOT LEAVE THIS TO THE DESTROY GUARD. Removing a name DESTROYS that config's read
# token, and `destroy-guard-filter-web-platform.jq` does count planned deletes — but that
# count is inside the `[ack-destroy]`-bypassable `destroy_count` sum, and #7234's own merge
# commit carries `[ack-destroy]` (it retires the project-scoped service account). A PR
# shaped exactly like this one therefore sails through the only layer that fires above 13.
# That guard also has no `for_each` instance-delete fixture anywhere in its 40 tfplan
# cases. This assertion is pre-merge, reads no credential, makes no network call, and
# nothing in a commit message can wave it through.
#
# BASELINE IS THE MERGE BASE, NOT origin/main's TIP. Against the tip, every branch that has
# not rebased past a legitimate inventory GROWTH reds for a shrink it did not make. Against
# the merge base a stale branch compares to the tree it forked from, and CI — which builds
# the PR's MERGE commit — compares the merged result to main. Both are the semantics wanted.
# What this therefore does NOT catch: a stale branch that reverts a merged growth wholesale.
# F2/F3 pin the floor side of that, and a wholesale revert is not this ratchet's job.
#
# Names deliberately RETIRED from the Doppler project. Empty by default: adding a name here
# is what lets the ratchet down by exactly one config, and it is an edit to a test whose
# only purpose is to stop that edit — the same discipline as FLOOR_MINIMUM above. A stale
# entry (the name is gone from the baseline too) is inert rather than an error, because
# making it an error would red main for everyone the moment the removal merged.
INVENTORY_REMOVALS_ACK=()

_f4b=1
_INV_REL="apps/web-platform/infra/doppler-config-inventory.txt"
_base_names=""
_base_has_inventory=0
if ! _merge_base=$(git -C "$REPO_ROOT" merge-base HEAD origin/main 2>/dev/null) || [[ -z "$_merge_base" ]]; then
  _f4b=0
  echo "    could not resolve 'git merge-base HEAD origin/main' — run 'git fetch origin main' (CI: actions/checkout needs fetch-depth: 0, which the test-scripts shard already sets). This FAILS rather than skips: a ratchet that quietly disappears when its baseline is unreachable is the shape that lets the shrink through on exactly the runner where nobody is looking"
elif git -C "$REPO_ROOT" cat-file -e "${_merge_base}:${_INV_REL}" 2>/dev/null; then
  _base_has_inventory=1
  _base_names=$(git -C "$REPO_ROOT" show "${_merge_base}:${_INV_REL}" | LC_ALL=C grep -E '^[a-z0-9_]+$' | LC_ALL=C sort -u)
else
  echo "    the merge base has no ${_INV_REL} — the baseline set is empty, so any current set is a superset of it"
fi
# NON-VACUITY. A baseline blob that exists but parses to nothing means the extraction has
# drifted (a reformatted inventory, a changed name charset), and every comparison below
# would then pass over an empty set forever.
if (( _base_has_inventory )) && [[ -z "$_base_names" ]]; then
  _f4b=0
  echo "    the baseline inventory exists at ${_merge_base} but yielded ZERO parseable names — the extraction has drifted and this ratchet would pass vacuously"
fi
_base_n=$(grep -c . <<<"$_base_names") || _base_n=0
_checked=0
_acked_n=0
# Herestring, not `printf ... | while`: a pipe would put the loop in a SUBSHELL and every
# counter increment below would be discarded, which is the failure mode this loop's own
# accounting guard is written to detect.
while IFS= read -r _bn; do
  [[ -n "$_bn" ]] || continue
  _acked=0
  for _ack in ${INVENTORY_REMOVALS_ACK[@]+"${INVENTORY_REMOVALS_ACK[@]}"}; do
    [[ "$_ack" == "$_bn" ]] && { _acked=1; break; }
  done
  (( _acked )) && { _acked_n=$((_acked_n + 1)); continue; }
  _checked=$((_checked + 1))
  # Herestring, never a pipe: `producer | grep -q` takes SIGPIPE on an early match under
  # `pipefail`, which inverts a negative assertion into a silent pass.
  grep -qxF "$_bn" <<<"$_inv_names" \
    || { _f4b=0; echo "    config '${_bn}' is present in the merge base's inventory and absent from this branch's — a removal or a rename. That DESTROYS its read token and drops the config out of the scan's reach, and no count in this file moves when it is a rename"; }
done <<<"$_base_names"
# THE LOOP ACTUALLY RAN OVER THE BASELINE SET. Measured: deleting the comparison loop
# outright left this file reporting 61/61 and exit 0. The anti-vacuity floor at the bottom
# counts assertion CALLS, not assertion BODIES, so it sees a neutered control as a passing
# one — and the non-vacuity guard above only covers a baseline that fails to PARSE, not a
# comparison that never happens. This reconciles the two counts, so a body that stops
# iterating is as loud as a body that finds a missing name.
if (( _checked + _acked_n != _base_n )); then
  _f4b=0
  echo "    the comparison examined ${_checked} of ${_base_n} baseline names (${_acked_n} acked) — it did not run over the baseline set, so this assertion would report 'reach did not shrink' without having compared anything"
fi
if [[ "$_f4b" == "1" ]]; then
  # Says what was actually established. "all N survive" is FALSE the moment one is acked,
  # and a pass line that overstates its own scope is the defect this suite keeps finding
  # elsewhere.
  pass "reach did not shrink: ${_checked} of the merge base's ${_base_n} config names are still present in $(basename "$INVENTORY"), ${_acked_n} deliberately retired via INVENTORY_REMOVALS_ACK"
else
  fail "the committed inventory is the for_each key set, so its name set is the scan's REACH and must only ever grow. Every other layer here bounds a COUNT, and a rename moves no count: the ratio still reads 13/13 while one config is unread and one token is minted for a config that does not exist. Deliberately retiring a config means adding its name to INVENTORY_REMOVALS_ACK above — a visible edit to a test, which is the point"
fi

# ---------------------------------------------------------------------------
# F5 + C-a — THE PER-CONFIG READ-TOKEN SHAPE (#7234).
#
# The credential is now 13 config-scoped `doppler_service_token`s under one `for_each`,
# keyed off the committed inventory, published as ONE Actions secret holding a JSON map.
# Two things about that shape are worth pinning here, and neither is reachable from the
# workflow YAML the rest of this suite reads:
#
#   F5  the `for_each` list IS the inventory — not a hand-maintained copy of it. A fifth
#       place `13` lives would be a fifth place it can drift.
#   C-a `config = each.key`, never a string literal. This is the ONE mis-binding Terraform
#       can actually produce: `config = "prd"` mints 13 DISTINCT tokens with correct map
#       keys, all bound to one config. It passes every shape check, and Phase 0 measured
#       that it would then surface at runtime as 12 access-denied reads -> `1/13 degraded`.
#       That runtime signal is real but it costs a merge and up to 12 hours; this static
#       assertion costs nothing and fires on the PR.
#
# ASSERTED OVER COMMENT-STRIPPED HCL. The .tf deliberately DOCUMENTS the literal-vs-each.key
# hazard in prose beside the attribute, so a bare grep for `config = "` would match the
# warning against the defect and fail a correct file (cq-assert-anchor-not-bare-token; the
# "narrowing is not anchoring" class in #6456, four occurrences in one PR).
# ---------------------------------------------------------------------------
TF_READ_TOKENS="$INFRA_DIR/token-drift-read-tokens.tf"

# hcl_block <file> <type> <name> — the body of one `resource "<type>" "<name>" { … }`,
# comment-stripped. Brace-counted rather than awk-range'd so a nested block cannot end it
# early. Prints nothing and returns 1 when the block is absent, so callers fail loudly
# instead of asserting over an empty string.
hcl_block() {
  local _out
  _out=$(hcl_uncommented "$1" | awk -v t="$2" -v n="$3" '
    !inb && $0 ~ "resource[[:space:]]+\"" t "\"[[:space:]]+\"" n "\"" { inb=1; d=0 }
    inb {
      for (i=1; i<=length($0); i++) { c=substr($0,i,1); if (c=="{") d++; else if (c=="}") d-- }
      print
      # `seen` is set on the OPENING line unconditionally. Keying it on `d>0` meant a
      # single-line block (`resource "x" "y" { config = each.key }`) closed to d==0 on the
      # same line, never set `seen`, never hit the exit — so the extraction ran to EOF and
      # bled every following resource into the block, silently inverting both C-a greps.
      seen=1
      if (d<=0) { exit }
    }
  ')
  [[ -n "$_out" ]] || return 1
  printf '%s\n' "$_out"
}

echo "F5: the for_each config list is DERIVED from the committed inventory, not restated"
_f5=1
if [[ ! -f "$TF_READ_TOKENS" ]]; then
  _f5=0
  echo "    $(basename "$TF_READ_TOKENS") does not exist — the per-config read-token shape (#7234) is not in place"
else
  _tf_src=$(hcl_uncommented "$TF_READ_TOKENS")
  # (a) the list comes from the inventory FILE, by name.
  grep -qF 'file("${path.module}/doppler-config-inventory.txt")' <<<"$_tf_src" \
    || { _f5=0; echo "    the locals block does not read doppler-config-inventory.txt via file() — the config list has become a second, unpinned copy"; }
  # (b) no normaliser. R4 measured HCL's regex and the detector's grep agreeing on raw
  #     split("\n") lines; adding trimspace() BREAKS that agreement rather than helping.
  if grep -qE '(trimspace|chomp)\(|[^a-z_]trim\(' <<<"$_tf_src"; then
    _f5=0; echo "    the .tf normalises inventory lines (trimspace/trim/chomp) — that diverges it from the detector's grep, which does not"
  fi
  # (c) EXTRACT the accepted-name regex — do not assert it against a hardcoded copy. The
  #     literal is pulled out so (d) can APPLY it; asserting `== "^[a-z0-9_]+$"` here and
  #     then grepping with that same hardcoded string in (d) would compare the detector's
  #     regex to itself and pass for every possible .tf.
  _tf_re=$(sed -nE 's/.*can\(regex\("([^"]+)".*/\1/p' <<<"$_tf_src" | head -1)
  [[ -n "$_tf_re" ]] \
    || { _f5=0; echo "    the .tf's locals block contains no can(regex(\"…\")) name filter — nothing constrains which inventory lines become tokens"; }
  # (d) THE SET-EQUALITY. The regex APPLIED is the one extracted from the .tf; the expected
  #     set is the DETECTOR's own inventory parse. A .tf that filtered differently — a
  #     dropped anchor, an added character class, `[A-Za-z]` — selects a different set here
  #     and reds with the diff named.
  #
  #     ⚠️ THE REACH OF THIS ASSERTION IS BOUNDED BY THE CORPUS, and the comment here used
  #     to overstate it. Measured: `^[a-z]+$` fails, but `^[a-z0-9_-]+$`, `^[a-zA-Z0-9_]+$`
  #     and `^[a-z0-9_]*$` all select the SAME 13 names over the committed inventory and
  #     PASS. Both sides evaluate over one 13-line corpus, so only a corpus-witnessed
  #     divergence can ever fail. A widening that no current name exercises is invisible
  #     here — the reason (e) forbids a literal list and the reason the detector's own
  #     regex is extracted below rather than restated.
  if [[ -n "$_tf_re" ]]; then
    _tf_set=$(LC_ALL=C grep -E "$_tf_re" "$INVENTORY" | LC_ALL=C sort -u)
    # EXTRACTED, not restated. This line used to hardcode the detector's regex, so
    # changing the detector left BOTH suites green while the .tf and the detector diverged
    # — violating this file's own header Rule 2 ("derived from the detector source, never
    # restated here"). Now a change on either side reds.
    _det_re=$(sed -nE "s/.*LC_ALL=C grep -E '(\^[^']+)' \"\\\$INVENTORY_PATH\".*/\1/p" "$DETECTOR" | head -1)
    if [[ -z "$_det_re" ]]; then
      _f5=0; echo "    could not extract the detector's inventory-parse regex from $(basename "$DETECTOR") — the extraction has drifted and this comparison would be vacuous"
      _det_re='^[a-z0-9_]+$'
    fi
    # THE LITERALS THEMSELVES, because set-equality alone cannot pin this. Measured:
    # widening the DETECTOR's regex to `^[a-zA-Z0-9_-]+$` while the .tf keeps
    # `^[a-z0-9_]+$` leaves both sets identical over the committed 13 names and passes.
    # Extracting both sides was necessary and not sufficient — the comparison is bounded by
    # the corpus, so a widening no current name exercises is invisible to it. Comparing the
    # PREDICATES is corpus-independent and reds on any divergence.
    if [[ "$_tf_re" != "$_det_re" ]]; then
      _f5=0
      echo "    the .tf's filter and the detector's inventory parse are DIFFERENT predicates: .tf='${_tf_re}' detector='${_det_re}'. They must be the same string — a config name accepted by one and rejected by the other is either a token minted for a config the scan never counts, or a counted config with no token."
    fi
    _det_set=$(LC_ALL=C grep -E "$_det_re" "$INVENTORY" | LC_ALL=C sort -u)
    _n=$(grep -c . <<<"$_tf_set") || _n=0
    if [[ "$_tf_set" != "$_det_set" ]]; then
      _f5=0
      echo "    the .tf's filter '${_tf_re}' and the detector's inventory parse select DIFFERENT name sets:"
      diff <(printf '%s\n' "$_det_set") <(printf '%s\n' "$_tf_set") | sed 's/^/      /'
    elif (( _n < FLOOR_MINIMUM )); then
      _f5=0; echo "    the derived list has ${_n} names, below the pinned minimum of ${FLOOR_MINIMUM} — that would mint fewer tokens than the floor demands and hold the scan at 'degraded' forever"
    fi
  fi
  # (e) the list is not a hardcoded literal wearing a derivation's clothes.
  if grep -qE 'token_drift_configs[[:space:]]*=[[:space:]]*\[[[:space:]]*"' <<<"$_tf_src"; then
    _f5=0; echo "    local.token_drift_configs is assigned a literal list — a fifth place the number 13 lives, pinned to the inventory by nothing"
  fi
fi
if [[ "$_f5" == "1" ]]; then
  pass "local.token_drift_configs derives from the committed inventory with the detector's own name filter, and yields >= ${FLOOR_MINIMUM} names"
else
  fail "the per-config read tokens must be minted from the committed inventory using the detector's name filter. A restated list is a second unsynchronised pin: the inventory grows a config, the list does not, and the scan mints 13 tokens for a 14-config project while every count in the ladder still agrees with itself"
fi

echo "C-a: the token's config comes from each.key, never a string literal"
_ca=1
if [[ ! -f "$TF_READ_TOKENS" ]]; then
  _ca=0
  echo "    $(basename "$TF_READ_TOKENS") does not exist"
else
  _tok_block=$(hcl_block "$TF_READ_TOKENS" doppler_service_token token_drift) || _tok_block=""
  if [[ -z "$_tok_block" ]]; then
    _ca=0
    echo "    no 'resource \"doppler_service_token\" \"token_drift\"' block found — the extraction has drifted and every assertion below would pass vacuously"
  else
    grep -qE '^[[:space:]]*config[[:space:]]*=[[:space:]]*each\.key[[:space:]]*$' <<<"$_tok_block" \
      || { _ca=0; echo "    the token block does not set 'config = each.key'"; }
    grep -qE '^[[:space:]]*access[[:space:]]*=[[:space:]]*"read"[[:space:]]*$' <<<"$_tok_block" \
      || { _ca=0; echo "    the token block does not set 'access = \"read\"'"; }
    # WHITELIST, not blacklist: `config = local.pinned` (13 tokens, one config) once sailed through; anything but `each.key` is rejected.
    _cfg_binding=$(grep -oE '^[[:space:]]*config[[:space:]]*=[[:space:]]*[^[:space:]]+' <<<"$_tok_block" | head -1 | sed -E 's/.*=[[:space:]]*//')
    if [[ -n "$_cfg_binding" && "$_cfg_binding" != "each.key" ]]; then
      _ca=0
      echo "    the token block binds 'config' to '${_cfg_binding}', not each.key — every instance then reads the SAME config. A string literal, a local. or a var. are all the same defect: 13 distinct tokens, 13 correct map keys, one config actually read. Phase 0 measured the runtime consequence: 12 access-denied reads and a 1/13 degraded run, a merge and up to 12 hours after this line could have been caught here"
    fi
    grep -qE 'for_each[[:space:]]*=[[:space:]]*toset\(local\.token_drift_configs\)' <<<"$_tok_block" \
      || { _ca=0; echo "    for_each is not toset(local.token_drift_configs) — the instance keys and the config bindings are no longer the same set"; }
  fi
  # The map's key and value must come from the SAME iteration variable. A key/value skew
  # would be an HCL bug rather than a producible defect, but the assertion is one grep and
  # it is the line a future edit is most likely to get subtly wrong.
  _sec_block=$(hcl_block "$TF_READ_TOKENS" github_actions_secret doppler_token_drift_map) || _sec_block=""
  if [[ -z "$_sec_block" ]]; then
    _ca=0; echo "    no 'resource \"github_actions_secret\" \"doppler_token_drift_map\"' block found"
  else
    grep -qE 'for[[:space:]]+([A-Za-z_][A-Za-z0-9_]*),[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)[[:space:]]+in[[:space:]]+doppler_service_token\.token_drift[[:space:]]*:[[:space:]]*\1[[:space:]]*=>[[:space:]]*\2\.key' <<<"$_sec_block" \
      || { _ca=0; echo "    the published map's key and value do not come from the same 'for' iteration variables over doppler_service_token.token_drift — a skew here hands every config someone else's credential"; }
    grep -qE '\.api_key' <<<"$_sec_block" \
      && { _ca=0; echo "    the map reads .api_key, which belonged to the retired doppler_service_account_token; doppler_service_token exposes .key"; }
  fi
fi
if [[ "$_ca" == "1" ]]; then
  pass "config = each.key, for_each = toset(local.token_drift_configs), and the map's key/value share one iteration variable"
else
  fail "the per-config tokens must bind 'config' to each.key — not a string literal, not a local., not a var. Any of them is the same mis-binding: 13 distinct tokens, 13 correct map keys, one config actually read. It passes shape validation and pairwise-distinctness, which is exactly why it needs a static gate. This assertion reads COMMENT-STRIPPED HCL (#, // and multi-line /* */), because the guarded file documents this hazard in prose beside the attribute"
fi

# ---------------------------------------------------------------------------
# C1-C3 — the CREDENTIAL the step is wired to, and the guard on its floor.
# ---------------------------------------------------------------------------
echo "C1: the step is wired to the per-config credential MAP, not a bare token"
# WHAT THIS PINS, AND WHY IT IS AN EXACT MATCH RATHER THAN "either value". The step reads
# DOPPLER_TOKEN_DRIFT_MAP: ONE Actions secret carrying a JSON object of per-config read
# tokens, minted by `doppler_service_token.token_drift` under a `for_each` over the
# committed inventory. Any THIRD value fails here, and so does a flip back to a bare
# project-scoped credential.
#
# THE HISTORY THIS ASSERTION EXISTS TO STOP REPEATING. #7159 wired this step to a
# `doppler_service_account` on the INFERRED premise that a project membership can
# enumerate and read every config. It was never probed. Measured (#7234): that credential
# saw NOTHING — `doppler configs -p soleur --json` returned null and reading `prd`
# returned "Could not find requested config 'prd'". If you are changing this line, the
# thing to carry forward is not the value but the discipline: measure the credential's
# reach against live Doppler BEFORE wiring it, not after the first scheduled run.
WF_TOKEN_MAP=$(step_get "id:token_drift" env.DOPPLER_TOKEN_MAP) || WF_TOKEN_MAP=""
_has_bare_token=0
step_get "id:token_drift" env.DOPPLER_TOKEN >/dev/null 2>&1 && _has_bare_token=1
if [[ "$WF_TOKEN_MAP" == '${{ secrets.DOPPLER_TOKEN_DRIFT_MAP }}' && "$_has_bare_token" == "0" ]]; then
  pass "DOPPLER_TOKEN_MAP: \${{ secrets.DOPPLER_TOKEN_DRIFT_MAP }}, and no bare DOPPLER_TOKEN alongside it"
else
  fail "the step's DOPPLER_TOKEN_MAP is '${WF_TOKEN_MAP}' (bare DOPPLER_TOKEN present=${_has_bare_token}) — expected \${{ secrets.DOPPLER_TOKEN_DRIFT_MAP }} and no bare token. Setting BOTH is a hard error in the detector: they select different scan modes and there is no defensible precedence, so it refuses rather than grading a config set nobody asked for. Before wiring any different credential here, measure its reach against live Doppler first — the last two premises about this credential that went unmeasured both shipped a scan that read fewer configs than it reported"
fi

echo "C2: DOPPLER_CONFIG is absent, no bare token reference survives, and the map is referenced exactly once"
# Asserted over the PARSED step (comments stripped), because the step's own comment block
# discusses both variable names at length.
STEP_YAML=$(step_get "id:token_drift" .) || { echo "FATAL: could not dump the token_drift step" >&2; exit 2; }
# OCCURRENCES, not matching LINES: `grep -Ec` counts lines and would read 1 for two
# references sharing one. The `_MAP` suffix is what makes the bare-token count reach a
# clean 0 — `secrets\.DOPPLER_TOKEN[[:space:]]*\}\}` cannot match
# `secrets.DOPPLER_TOKEN_DRIFT_MAP }}` because the `_DRIFT_MAP` defeats the `\}\}` tail.
# Reusing the old secret NAME for a map would have made this assertion unwritable.
_bare_token=$(grep -Eo 'secrets\.DOPPLER_TOKEN[[:space:]]*\}\}' <<<"$STEP_YAML" | grep -c .) || _bare_token=0
_map_refs=$(grep -Eo 'secrets\.DOPPLER_TOKEN_DRIFT_MAP[[:space:]]*\}\}' <<<"$STEP_YAML" | grep -c .) || _map_refs=0
_has_cfg=0
step_get "id:token_drift" env.DOPPLER_CONFIG >/dev/null 2>&1 && _has_cfg=1
# DOPPLER_CONFIG must STAY absent. The detector reads each config with that config's OWN
# credential and names it explicitly on every read; a single ambient config would read as
# "which config this scans", the wrong mental model for a fan-out — and the detector
# unsets it anyway, so declaring it here could only mislead a reader.
if [[ "$_has_cfg" == "0" && "$_bare_token" == "0" && "$_map_refs" == "1" ]]; then
  pass "no DOPPLER_CONFIG, zero bare secrets.DOPPLER_TOKEN references, and exactly 1 secrets.DOPPLER_TOKEN_DRIFT_MAP"
else
  fail "the step declares DOPPLER_CONFIG (present=${_has_cfg}), references the bare secrets.DOPPLER_TOKEN ${_bare_token} time(s) (expected 0) or the credential map ${_map_refs} time(s) (expected exactly 1) — this grep sees the WHOLE step YAML, so it catches a reference in a \`with:\` block or a second env key that C1's single-field lookup cannot"
fi

echo "C3: an unset, empty or unparseable floor WRITES the outputs and THEN exits 2"
# THE ORDERING IS THE WHOLE POINT. Failing before the write leaves every
# `steps.token_drift.outputs.*` as the empty string, and every consumer arm in this job
# tests POSITIVELY — so nothing matches: no email, no issue. The final Sentry check-in
# derives its status from steps.plan.outputs.exit_code, not from this step, so the monitor
# would still report `ok`. A misconfigured floor would be a silently dead channel.
_c3=1
for badfloor in "" " " "abc" "13.5" "-1" "1e1"; do
  r=$(run_step "$TMP/clean" 0 "$badfloor")
  rc=$(step_rc_of "$r")
  cov=$(out_val "$r" coverage)
  ver=$(out_val "$r" verdict)
  ratio=$(out_val "$r" coverage_ratio)
  orc=$(out_val "$r" rc)
  [[ "$rc" == "2" && "$cov" == "unknown" && "$ver" == "unavailable" && "$ratio" == "-/-" && "$orc" == "2" ]] \
    || { _c3=0; echo "    floor='${badfloor}' -> step rc=${rc}, published rc=${orc} verdict=${ver} coverage=${cov} ratio=${ratio}"; }
done
if [[ "$_c3" == "1" ]]; then
  pass "empty, blank, non-numeric, fractional, negative and exponent floors all publish rc=2/unavailable/unknown BEFORE exiting 2"
else
  fail "a misconfigured floor did not write its outputs before failing. Failing first leaves every output the empty string, no positive-polarity arm matches, and the Sentry monitor still reports 'ok' — a silently dead channel. Writing first routes it to the DETECTOR-UNAVAILABLE email and the unknown-coverage issue arm, both of which gate on the values written"
fi

# ---------------------------------------------------------------------------
# D1 — the DEAD remedy. The 2026-08-02 census falsified "branch configs inherit
# it": CF_API_TOKEN_DNS_EDIT is carried independently by 7 configs, and the
# prd_terraform / prd root key sets are not in a superset relation in either
# direction. This is the acute arm, on the path that produced the 63-hour
# ADR-154 outage, so the wrong remedy there is the one that costs most.
# ---------------------------------------------------------------------------
echo "D1: neither DEAD body still claims branch configs inherit the prd root value"
DEAD_ISSUE_RUN=$(step_get "name:$DEAD_ISSUE_STEP" run) \
  || { echo "FATAL: could not read the DEAD issue filer's run body" >&2; exit 2; }
# The issue body is built from ~40 `echo` lines, so the remedy sentence is SPLIT ACROSS
# LINES and a line-based grep cannot see it — flatten first (`flatten_body` also drops the
# run body's own shell comments: a `#` line explaining the retired remedy would otherwise
# satisfy the positive half and false-fail the negative one, cq-assert-anchor-not-bare-token).
#
# THREE BODIES, NOT TWO. The `Enforce token-drift result` step was the SIXTH site carrying
# the falsified remedy and the only one this pin could not see: its `dead)` arm printed
# "Set the live value on the 'prd' ROOT config." while the plan recorded the remedy
# "corrected at all five sites". It is also the site that matters most — it is the ::error::
# annotation on the RED run, i.e. the first thing the operator reads — so leaving it
# unpinned meant the loudest copy of the falsified instruction was the unguarded one.
ENFORCE_RUN=$(step_get "name:Enforce token-drift result" run) \
  || { echo "FATAL: could not read the Enforce token-drift result step's run body" >&2; exit 2; }
_d1=1
for body_name in DEAD_EMAIL DEAD_ISSUE DEAD_ENFORCE; do
  case "$body_name" in
    DEAD_EMAIL)   b=$(flatten_body "$DEAD_BODY") ;;
    DEAD_ISSUE)   b=$(flatten_body "$DEAD_ISSUE_RUN") ;;
    DEAD_ENFORCE) b=$(flatten_body "$ENFORCE_RUN") ;;
  esac
  # The falsified claim, in the exact shape both bodies carried it.
  grep -qE 'configs inherit it' <<<"$b" && { _d1=0; echo "    ${body_name} still says 'configs inherit it'"; }
  # And the correction must be present, not merely the falsehood absent — deleting the
  # whole paragraph would satisfy a negative-only assertion while leaving the operator
  # with no remedy at all. `[^.]{0,40}` is bounded so the match stays local to one
  # sentence rather than spanning the flattened body.
  grep -qiE 'does[^.]{0,40}not[^.]{0,40}inherit' <<<"$b" \
    || { _d1=0; echo "    ${body_name} does not state the non-inheritance premise"; }
done
# The DEAD issue's closing condition must name the surviving coverage state. Read from the
# COMMENT-STRIPPED body like its two siblings three lines up: this string is exactly the kind
# a `#` line explaining the coverage vocabulary would carry, and an assertion satisfiable by
# a comment measures the comment (cq-assert-anchor-not-bare-token).
grep -qF 'coverage: at-floor' <<<"$(strip_comments "$DEAD_ISSUE_RUN")" \
  || { _d1=0; echo "    the DEAD issue's closing condition does not name 'coverage: at-floor'"; }
if [[ "$_d1" == "1" ]]; then
  pass "all three DEAD bodies (email, issue, red-run annotation) state that a config does NOT inherit from its environment root, and the issue closes at at-floor"
else
  fail "a DEAD body still carries the falsified inheritance remedy, or lost the correction. Telling the operator to set prd root and stop is the wrong action on the acute arm: measured 2026-08-02, CF_API_TOKEN_DNS_EDIT is carried independently by 7 configs, so the stale copies keep being served while the operator believes the rotation propagated"
fi

# ---------------------------------------------------------------------------
# S1-S2 — the rung-2 scratch-config probe. Its predicate was UNSATISFIABLE as
# wired (a config-scoped service token lists 1 config, so
# startswith("prd_git_data_rehearsal_") can never match), and the sweep reported
# "no orphans" unconditionally rather than because it looked.
# ---------------------------------------------------------------------------
echo "S1: the scratch-config probe publishes a three-state verdict, defaulting to the unconfident one"
SWEEP_RUN=$(strip_comments "$(step_get "id:sweep" run)") || SWEEP_RUN=""
if grep -qF 'scratch_cfg_probe=' <<<"$SWEEP_RUN" \
   && grep -qF '_cfg_probe=failed' <<<"$SWEEP_RUN" \
   && grep -qF '_cfg_probe=unsatisfiable' <<<"$SWEEP_RUN" \
   && grep -qF '_cfg_probe=performed' <<<"$SWEEP_RUN" \
   && ! grep -qE 'doppler configs list.*2>/dev/null' <<<"$SWEEP_RUN"; then
  pass "failed / unsatisfiable / performed are all reachable and the CLI's stderr is no longer discarded"
else
  fail "the scratch-config probe does not publish all three states, or still suppresses the doppler CLI's stderr. '2>/dev/null | jq … || true' made THREE outcomes indistinguishable — a real listing with no matches, a CLI failure, and a jq parse failure all produced the empty string, which the job then reported as 'no orphans': a clean verdict from inspecting nothing"
fi

echo "S2: the two dishonest probe states reach an issue channel, positively gated"
SCRATCH_IF=$(step_get "name:$SCRATCH_STEP" if) || SCRATCH_IF=""
if grep -qF 'always()' <<<"$SCRATCH_IF" \
   && grep -qF "steps.sweep.outputs.scratch_cfg_probe == 'failed'" <<<"$SCRATCH_IF" \
   && grep -qF "steps.sweep.outputs.scratch_cfg_probe == 'unsatisfiable'" <<<"$SCRATCH_IF" \
   && ! grep -qF 'scratch_cfg_probe !=' <<<"$SCRATCH_IF"; then
  pass "'failed' and 'unsatisfiable' both file, and 'performed' files nothing"
else
  fail "the scratch-config filer's if: is '${SCRATCH_IF}' — it must be always() and test the probe POSITIVELY for both dishonest states. A plain-expression if: also carries an implicit success(), and the orphan filer beside it is gated 'orphans != 0', so in the steady state (no Hetzner orphans) a finding routed there reaches nothing; a negative test additionally matches the empty output of a skipped sweep"
fi

echo "S3: the scratch-config filer's named failures arm an ops-email backstop"
# IT HAD NO CHANNEL AT ALL. Both `rung2_scratch_cfg_list_failed` and
# `rung2_scratch_cfg_escalation_failed` were emitted to the run log and nowhere else: the step
# is `continue-on-error: true` and `exit 0`s, this job publishes no Sentry check-in, and there
# was no email arm — so a `gh` failure left a GREEN cron run whose only artifact was an
# annotation nobody opens (`hr-no-dashboard-eyeball-pull-data-yourself`). That is the identical
# shape the coverage filer's own backstop exists to eliminate, one job over.
SCRATCH_RUN=$(strip_comments "$(step_get "name:$SCRATCH_STEP" run)") || SCRATCH_RUN=""
SCRATCH_EMAIL_IF=$(step_get "name:$SCRATCH_EMAIL_STEP" if) || SCRATCH_EMAIL_IF=""
_s3=1
# Both named failures must FLIP THE FLAG, not merely annotate. Asserted on the assignment
# syntax, which a `#` line cannot produce — and the body is comment-stripped besides.
grep -qF 'channel_failed=false' <<<"$SCRATCH_RUN" \
  || { _s3=0; echo "    the filer never writes the channel_failed=false default"; }
[[ "$(grep -c 'channel_failed=true' <<<"$SCRATCH_RUN")" -ge 1 ]] \
  || { _s3=0; echo "    no path in the filer sets channel_failed=true"; }
for _slug in rung2_scratch_cfg_list_failed rung2_scratch_cfg_escalation_failed; do
  grep -qF "$_slug" <<<"$SCRATCH_RUN" || { _s3=0; echo "    the filer no longer emits ${_slug}"; }
done
# The list path must go through the same flag-setting helper as the create path. A bare
# `echo "::error::…"` there is exactly what the close arm carried, and it left one of the two
# failure paths unable to arm the email it is backed by.
grep -qE 'fail_channel "rung2_scratch_cfg_list_failed' <<<"$SCRATCH_RUN" \
  || { _s3=0; echo "    the list-failure path annotates without arming the backstop"; }
grep -qE 'fail_channel "rung2_scratch_cfg_escalation_failed' <<<"$SCRATCH_RUN" \
  || { _s3=0; echo "    the create-failure path annotates without arming the backstop"; }
# And the email arm: always(), positive polarity, plus the outcome leg that covers the stall
# the flag cannot see (see T14h2 for the full reasoning — same failure mode, same fix).
grep -qF 'always()' <<<"$SCRATCH_EMAIL_IF" \
  || { _s3=0; echo "    the backstop email is not always() — the sweep job can fail earlier"; }
grep -qE "steps\.scratch_cfg_issue\.outputs\.channel_failed[[:space:]]*==[[:space:]]*'true'" <<<"$SCRATCH_EMAIL_IF" \
  || { _s3=0; echo "    the backstop email does not gate on the filer's channel_failed"; }
grep -qE "steps\.scratch_cfg_issue\.outcome[[:space:]]*==[[:space:]]*'failure'" <<<"$SCRATCH_EMAIL_IF" \
  || { _s3=0; echo "    the backstop email has no outcome == 'failure' leg (blind to a stalled gh call)"; }
grep -qE "channel_failed[[:space:]]*!=" <<<"$SCRATCH_EMAIL_IF" \
  && { _s3=0; echo "    the backstop email tests the flag NEGATIVELY, so it fires from the skipped steady-state run"; }
if [[ "$_s3" == "1" ]]; then
  pass "both named scratch-config failures set channel_failed and an always() ops-email arm gates on it plus outcome"
else
  fail "the scratch-config filer's only channel is a GitHub issue, and when THAT is what failed the sole artifact is a named ::error:: on a still-GREEN cron run (the step is continue-on-error and exits 0, and this job has no Sentry check-in). Its backstop email's if: is '${SCRATCH_EMAIL_IF}'"
fi

echo "S4: the scratch-config probe demands a DECLARED floor, not a bare count of 2"
# `elif (( 10#$_cfg_total < 2 ))` published `performed` for a credential listing 2 of 13
# configs — the sweep then reported "no orphaned scratch Doppler config" while a
# `prd_git_data_rehearsal_*` could sit in any of the 11 it never listed. That is `multi-config`
# verbatim, the retired state this same change exists to remove ("could not tell 2-of-13 from
# 13-of-13"), re-committed in a second job. Unreachable today (this job's credential lists
# exactly 1) and nothing held it there — S1 asserts only that the three state literals appear.
_s4=1
_rung2_floor=$(step_get "id:sweep" env.RUNG2_CONFIGS_FLOOR) || _rung2_floor=""
[[ "$_rung2_floor" =~ ^[0-9]+$ ]] \
  || { _s4=0; echo "    the sweep step declares no integer env.RUNG2_CONFIGS_FLOOR (it is '${_rung2_floor}')"; }
[[ "$_rung2_floor" =~ ^[0-9]+$ ]] && (( 10#$_rung2_floor >= FLOOR_MINIMUM )) \
  || { _s4=0; echo "    RUNG2_CONFIGS_FLOOR='${_rung2_floor}' is below the pinned minimum of ${FLOOR_MINIMUM}"; }
# EQUALITY, not just `>=`. The workflow's own comment on this literal reads "KEEP IN LOCKSTEP
# WITH `DOPPLER_CONFIGS_FLOOR` … Three literals, one number", and a one-sided `>=` pins no
# such thing: RUNG2_CONFIGS_FLOOR could sit at 99 against a token_drift floor of 13 and every
# assertion here would agree, reddening the scratch-config half of the twice-daily sweep
# forever while the prose says the two numbers move together. Same one-sided-ratchet defect
# F2b closes for DOPPLER_CONFIGS_FLOOR, in the file that documents the lockstep.
[[ "$_rung2_floor" =~ ^[0-9]+$ ]] && [[ "$WF_FLOOR" =~ ^[0-9]+$ ]] && (( 10#$_rung2_floor == 10#$WF_FLOOR )) \
  || { _s4=0; echo "    RUNG2_CONFIGS_FLOOR='${_rung2_floor}' != DOPPLER_CONFIGS_FLOOR='${WF_FLOOR}' — the workflow's own comment calls these one number kept in lockstep"; }
# The comparison must READ the declared floor. A literal left in place beside a declared-and-
# unused env var is the decorative-declaration shape H2 exists to catch on the sibling step.
grep -qF 'RUNG2_CONFIGS_FLOOR' <<<"$SWEEP_RUN" \
  || { _s4=0; echo "    the probe's threshold does not read RUNG2_CONFIGS_FLOOR — the declaration is decorative"; }
grep -qE '_cfg_total[[:space:]]*<[[:space:]]*2[^0-9]' <<<"$SWEEP_RUN" \
  && { _s4=0; echo "    the probe still thresholds on a bare 2, which grades 2-of-13 as 'performed'"; }
if [[ "$_s4" == "1" ]]; then
  pass "the probe grades against a declared floor of ${_rung2_floor}, so a partial listing cannot publish 'performed'"
else
  fail "the scratch-config probe must grade its listing against a DECLARED floor, not against 2. At a threshold of 2 a credential seeing 2 of 13 configs publishes 'performed', files nothing, and the sweep reports 'no orphaned scratch Doppler config' — an answer by construction, from a listing that never covered 11 of the places the config could be"
fi

# ---------------------------------------------------------------------------
# R1-R5 — THE DRIFT WORKFLOW PRINTS NO RUNNABLE HETZNER WRITE OR DOPPLER DESTROY (#9927 item 8c).
#
# The two orphan filers ("File an issue for orphaned rehearsal hosts") used to print a pasteable
# Hetzner delete call and a Doppler destroy one-liner into the auto-filed issue (ADR-282 residual).
# Listing stranded objects is a GET and stays; reclaiming one is an owner-authorized, per-command
# action (runbook inngest-provision-rehearsal.md), never text printed in an issue.
#
# SCOPE, stated exactly. Population: every string leaf of every step, of every job-level key and of
# the workflow-level keys outside `jobs` (run, with.*, env.*, dispatch inputs), not the two filers by
# name; both filers share one step name, so `step_get name:` reaches only the first. Text is matched
# in two forms: with line continuations joined, and "flattened" (quotes, backticks and backslashes
# removed, whitespace collapsed) so a command re-wrapped across echo lines is one string. Comments are
# NOT stripped: a match in a comment can only false-RED, the safe direction, and a `#` line inside a
# heredoc is printed content. Matchers: any non-GET method flag, key or word on a http client
# (-X / --request / --method / `request =` / httpie, any case, a variable value included), curl/wget
# body flags and hcloud write verbs (global flags tolerated), and a doppler subcommand followed by
# delete/destroy/revoke. A filer must assemble its body inline (no cat/bash of a repo file, no `uses:`).
# This is a tripwire against re-adding the recipes, not a proof: python/node clients, a Doppler CLI
# reached through a shell variable, a URL built across steps and any file the workflow executes are
# out of reach, and `terraform destroy` / `-replace` text (token re-mint) is a different class and is
# not scanned. New prose must not SPELL a command it replaces, or the guard fires on its own text.
# ---------------------------------------------------------------------------

# One python source for the scan, the verdict rule and the mutation table, so the file scan and the
# mutation rows run the SAME code. The mutation rows run in-process (one YAML load, no dump/reload).
SCAN_PY=$(cat <<'PYD'
ROWS_MIN = 99
import copy, re, sys, yaml

SKIP = {"name", "id", "if"}
def leaves(x, top=False):
    if isinstance(x, str):
        yield x
    elif isinstance(x, dict):
        for k, v in x.items():
            if top and k in SKIP:
                continue
            yield from leaves(v)
    elif isinstance(x, list):
        for v in x:
            yield from leaves(v)

METHOD = re.compile(r"(?:^|[\s=])(?:-[A-Za-z]*X|--request|--method)[ \t=]*([^\s]+)")
KEYWORD = re.compile(r"\brequest[ \t]*=[ \t]*(?:DELETE|PUT|POST|PATCH)\b", re.I)
HTTPIE = re.compile(r"\b(?:http|https|xh)[ \t]+(?:-\S+[ \t]+)*(?:DELETE|PUT|POST|PATCH)\b")
BARE = re.compile(r"\b(?:DELETE|PUT|POST|PATCH)[ \t]+https?://")
BODYF = re.compile(r"(?:^|\s)(?:-[A-Za-z]*d(?=[\"'@\s=]|$)|--data(?:-raw|-binary|-urlencode|-ascii)?|--post-data|--post-file|--json|-F|--form(?:-string)?|-T|--upload-file)(?=[\s=\"'@]|$)")
BODYF_FLAT = re.compile(r"\b(?:curl|wget)\b.{0,300}?" + BODYF.pattern)
CLI = re.compile(r"\bhcloud(?:[ \t]+-\S+(?:[ \t]+[^\s-]\S*)?)*[ \t]+(?:server|volume|firewall|ssh-key|network|floating-ip|primary-ip|image|load-balancer|certificate|placement-group|zone)[ \t]+(?:delete|rm|create|update|detach|attach|enable-protection|disable-protection|shutdown|poweroff|reset|reboot|rebuild|resize|change-[a-z-]+|add-[a-z-]+|remove-[a-z-]+|set-[a-z-]+|assign|unassign)\b")
DOP = re.compile(r"\bdoppler\b(?:[ \t]+-\S+(?:[ \t]+[^\s-]\S*)?)*[ \t]+(?:configs|environments|projects|secrets|tokens|api|workplace|groups|integrations)\b.{0,80}?\b(?:delete|destroy|revoke)\b", re.I)
REPOPATH = re.compile(r"(?:^|[\s<>=\"'(])(?:\.{1,2}/|\.github/|scripts/|docs/|knowledge-ba[s]e/|plugins/|apps/)\S*")
BODYFILE = re.compile(r"(?:--body-file|-F[ \t]+body=@)[ \t=]*(\S+)")
def filer_inline(joined):
    # a filer builds its body inline: no repo-path token anywhere, and every --body-file operand is the scratch file
    if REPOPATH.search(joined):
        return False
    return all(re.fullmatch(r"[\"']?/tmp/orphan-body(?:-inngest)?\.md[\"']?", m.group(1)) for m in BODYFILE.finditer(joined))
SCOPE = ("api.hetzner.cloud", "HCLOUD_TOKEN", "api.doppler.com")

def forms(unit):
    joined = re.sub(r"\\\n[ \t]*", " ", "\n".join(leaves(unit, top=True)))
    flat = re.sub(r"\s+", " ", re.sub(r"[`'\"\\]", " ", joined))
    return joined, flat

def write_hit(joined, flat):
    for text in (joined, flat):
        for m in METHOD.finditer(text):
            if m.group(1).strip("\\\"'").upper() not in ("GET", "HEAD"):
                return True
        if KEYWORD.search(text) or HTTPIE.search(text) or BARE.search(text) or CLI.search(text):
            return True
    if any(s in joined for s in SCOPE):
        for line in joined.split("\n"):
            if re.search(r"\b(?:curl|wget)\b", line) and BODYF.search(line):
                return True
        if BODYF_FLAT.search(flat):
            return True
    return False

def scan(wf):
    recs, n = [], 0
    units = [("(workflow-level)", {k: v for k, v in wf.items() if k != "jobs"}, False)]
    for jname, job in wf["jobs"].items():
        units.append(("%s/(job-level)" % jname, {k: v for k, v in job.items() if k != "steps"}, False))
        for st in job.get("steps", []) or []:
            n += 1
            units.append(("%s/%s" % (jname, st.get("name", "<unnamed>")), st, True))
    for who, unit, is_step in units:
        recs.append(("unit", who))
        joined, flat = forms(unit)
        if write_hit(joined, flat):
            recs.append(("write", who))
        if DOP.search(flat):
            recs.append(("destroy", who))
        if is_step and str(unit.get("name", "")).startswith("File an issue for orphaned rehearsal hosts"):
            label = ("rung2" if "app%3Dsoleur-rung2-rehearsal" in joined
                     else "inngest" if "app%3Dsoleur-inngest-provision-rehearsal" in joined else "?")
            ok = "label_selector=" in joined and "uses" not in unit and filer_inline(joined)
            recs.append(("filer", "%s:%s" % ("ok" if ok else "bad", label)))
    return recs, n

def verdict(expect, hit, other):
    # the rule every mutation row is judged by; the control below proves it can fail both ways
    if expect == "none":
        return (not hit) and other == 0
    return expect in hit

# (row, expect, field, payload); field: run | body | env | jobenv | wfenv | filer
ROWS = [
    ("control",   "none",    "run",  "echo ok"),
    ("x-delete",  "write",   "run",  "curl -sS -X DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("request",   "write",   "run",  "curl -sS --request DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("x-put",     "write",   "run",  "curl -sS -X PUT https://api.hetzner.cloud/v1/volumes/1"),
    ("x-post",    "write",   "run",  "curl -sS -X POST https://api.hetzner.cloud/v1/volumes/1/actions/detach"),
    ("x-patch",   "write",   "run",  "curl -sS -X PATCH https://api.hetzner.cloud/v1/volumes/1"),
    ("lowercase", "write",   "run",  'curl -sS -X delete "$HZ_API/volumes/1"'),
    ("combined",  "write",   "run",  'curl -sSX DELETE "$U"'),
    ("varmethod", "write",   "run",  'curl -sS -X "$M" "$U"'),
    ("method",    "write",   "run",  "wget --method=DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("continued", "write",   "run",  'curl -sS -X \\\n  DELETE "$U"'),
    ("rewrapped", "write",   "run",  "echo 'curl -sS -X'\necho 'DELETE \"https://api.hetzner.cloud/v1/volumes/1\"'"),
    ("rewrap-bs", "write",   "run",  "echo 'curl -sS -X \\'\necho '  DELETE https://api.hetzner.cloud/v1/volumes/1'"),
    ("configfile","write",   "run",  "curl -K - https://api.hetzner.cloud/v1/volumes/1 <<< 'request = \"DELETE\"'"),
    ("httpie",    "write",   "run",  "http DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("bare-verb", "write",   "run",  "echo DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("data",      "write",   "run",  'curl -sS -d "{}" -H "Authorization: Bearer $HCLOUD_TOKEN" https://api.hetzner.cloud/v1/volumes/1/actions/detach'),
    ("data-glued","write",   "run",  "curl -sS -d'{}' https://api.hetzner.cloud/v1/volumes/1/actions/detach"),
    ("data-sSd",  "write",   "run",  "curl -sSd '{}' https://api.hetzner.cloud/v1/volumes/1/actions/detach"),
    ("data-raw",  "write",   "run",  "curl -sS --data-raw '{}' https://api.hetzner.cloud/v1/volumes/1/actions/detach"),
    ("data-bin",  "write",   "run",  "curl -sS --data-binary @b https://api.hetzner.cloud/v1/volumes/1/actions/detach"),
    ("json",      "write",   "run",  'curl -sS --json "{}" https://api.hetzner.cloud/v1/volumes/1/actions/detach'),
    ("form",      "write",   "run",  "curl -sS -F a=b https://api.hetzner.cloud/v1/volumes/1"),
    ("upload",    "write",   "run",  "curl -sS --upload-file f https://api.hetzner.cloud/v1/volumes/1"),
    ("post-data", "write",   "run",  "wget --post-data=x https://api.hetzner.cloud/v1/volumes/1"),
    ("hc-detach", "write",   "run",  "hcloud volume detach 1"),
    ("hc-delete", "write",   "run",  "hcloud volume delete 1"),
    ("hc-server", "write",   "run",  "hcloud server delete 1"),
    ("hc-flag",   "write",   "run",  "hcloud --quiet volume delete 1"),
    ("hc-flagval","write",   "run",  'hcloud --token "$T" server poweroff 1'),
    ("doppler-api","write",  "run",  "curl -sS -X DELETE https://api.doppler.com/v3/configs/config"),
    ("email",     "write",   "body", "curl -sS -X DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("envtext",   "write",   "env",  "curl -sS -X DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("jobenv",    "write",   "jobenv", "curl -sS -X DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("wfenv",     "write",   "wfenv", "curl -sS -X DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("d-config",  "destroy", "run",  "doppler configs delete scratch -p soleur"),
    ("d-env",     "destroy", "run",  "doppler environments delete scratch -p soleur"),
    ("d-project", "destroy", "run",  "doppler projects delete scratch"),
    ("d-flag",    "destroy", "run",  "doppler -p soleur configs delete scratch"),
    ("d-flag2",   "destroy", "run",  "doppler configs -p soleur delete scratch"),
    ("d-secret",  "destroy", "run",  "doppler secrets delete GIT_DATA_LUKS_KEY -p soleur -c prd"),
    ("d-revoke",  "destroy", "run",  "doppler configs tokens revoke tok -p soleur"),
    ("d-destroy", "destroy", "run",  "doppler configs destroy scratch"),
    ("d-upper",   "destroy", "run",  "doppler api DELETE /v3/configs/config"),
    ("d-rewrap",  "destroy", "run",  "echo \"run `doppler configs\"\necho \"delete scratch -p soleur`\""),
    ("filer-cat", "filer-bad", "filer", "cat docs/orphan-remedy.md >> /tmp/orphan-body.md"),
    ("filer-envsubst", "filer-bad", "filer", "envsubst < .github/templates/orphan.md.tmpl >> /tmp/orphan-body.md"),
    ("filer-cp", "filer-bad", "filer", "cp docs/orphan-remedy.md /tmp/orphan-body.md"),
    ("filer-bodyfile", "filer-bad", "filer", "gh issue comment 1 --body-file docs/x/remedy.md"),
    ("filer-uppercase", "filer-bad", "filer", "cat docs/Orphan.MD >> /tmp/orphan-body.md"),
    ("filer-bodyfile-other", "filer-bad", "filer", "gh issue comment 1 --body-file \"$RUNNER_TEMP/remedy.md\""),
    ("filer-ok", "filer-ok", "filer", "gh issue comment 1 --body-file /tmp/orphan-body.md"),
    ("data-wrapped", "write", "run", "echo 'curl -sS -H \"Authorization: Bearer $HCLOUD_TOKEN\" \\'\necho '  -d \"{}\" https://api.hetzner.cloud/v1/volumes/1/actions/change_protection'"),
    ("json-wrapped", "write", "run", "echo 'curl -sS -H \"Authorization: Bearer $HCLOUD_TOKEN\" \\'\necho '  --json {} https://api.hetzner.cloud/v1/volumes/1/actions/change_protection'"),
    ("form-long", "write", "run", "curl -sS --form a=b https://api.hetzner.cloud/v1/volumes/1"),
    ("form-string", "write", "run", "curl -sS --form-string a=b https://api.hetzner.cloud/v1/volumes/1"),
    ("post-file", "write", "run", "wget --post-file=f https://api.hetzner.cloud/v1/volumes/1"),
    ("g-list",    "none",    "run",  'curl -sS -H "Authorization: Bearer $HCLOUD_TOKEN" "https://api.hetzner.cloud/v1/servers?label_selector=a"'),
    ("g-get",     "none",    "run",  "curl -sS -X GET https://api.hetzner.cloud/v1/servers"),
    ("g-head",    "none",    "run",  "curl -sS -X HEAD https://api.hetzner.cloud/v1/servers"),
    ("g-lower",   "none",    "run",  "curl -sS -X get https://api.hetzner.cloud/v1/servers"),
    ("g-hcloud",  "none",    "run",  "hcloud server list"),
    ("g-doppler", "none",    "run",  "doppler secrets get HCLOUD_TOKEN -p soleur -c prd_terraform --plain"),
    ("g-doppler-ro", "none", "run", "doppler secrets get HCLOUD_TOKEN_READONLY -p soleur -c prd_terraform --plain"),
    ("g-gh",      "none",    "run",  "gh issue create --title t --body-file b"),
    ("sc-x-delete", "write",  "scrun", "curl -sS -X DELETE https://api.hetzner.cloud/v1/volumes/1"),
    ("sc-detach",   "write",  "scrun", "hcloud volume detach 1"),
    ("sc-data",     "write",  "scrun", 'curl -sS -d "{}" -H "Authorization: Bearer $T" https://api.hetzner.cloud/v1/volumes/1/actions/change_protection'),
    ("sc-ok",       "none",   "scrun", "echo ok"),
]

# one row per alternative of each matcher family, so a tidy-up that drops one token goes red
for _res in ("firewall", "ssh-key", "network", "floating-ip", "primary-ip", "image", "load-balancer", "certificate", "placement-group", "zone"):
    ROWS.append(("hc-res-" + _res, "write", "run", "hcloud %s delete 1" % _res))
for _verb in ("rm", "create", "update", "attach", "enable-protection", "disable-protection", "shutdown", "reset", "reboot", "rebuild", "resize", "change-type", "add-label", "remove-label", "set-rdns", "assign", "unassign"):
    ROWS.append(("hc-verb-" + _verb, "write", "run", "hcloud server %s 1" % _verb))
for _res in ("tokens", "workplace", "groups", "integrations"):
    ROWS.append(("d-res-" + _res, "destroy", "run", "doppler %s delete x" % _res))

def build(wf, row, field, payload):
    m = copy.deepcopy(wf)
    jobs = list(m["jobs"].values())
    step = {"name": "ZZ injected " + row}
    if field == "run":
        step["run"] = payload
    elif field == "body":
        step["uses"] = "./.github/actions/notify-ops-email"
        step["with"] = {"body": payload}
    elif field == "env":
        step["run"] = "echo ok"
        step["env"] = {"REMEDY": payload}
    elif field == "jobenv":
        step["run"] = "echo ok"
        jobs[0].setdefault("env", {})["REMEDY"] = payload
    elif field == "scrun":
        step["run"] = payload
        m["jobs"]["sole-copy-protection-check"]["steps"].append(step)
        return m
    elif field == "wfenv":
        step["run"] = "echo ok"
        m.setdefault("env", {})["REMEDY"] = payload
    elif field == "filer":
        base = next(s for j in jobs for s in j["steps"] if str(s.get("name", "")).startswith("File an issue for orphaned rehearsal hosts"))
        step = copy.deepcopy(base)
        step["name"] = "File an issue for orphaned rehearsal hosts ZZ injected " + row
        step["run"] = step["run"] + "\n" + payload
        jobs[0]["steps"].append(step)
        return m
    else:
        raise SystemExit("unknown field " + field)
    jobs[0]["steps"].append(step)
    return m

if __name__ == "__main__":
    mode, path = sys.argv[1], sys.argv[2]
    wf = yaml.load(open(path), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
    if mode == "scan":
        recs, n = scan(wf)
        for k, who in recs:
            print("%s\t%s" % (k, who))
        print("steps=%d" % n)
    else:  # mutate
        base, _ = scan(wf)
        base_bad = [r for r in base if r[0] in ("write", "destroy")]
        base_filer_bad = [r for r in base if r[0] == "filer" and r[1].startswith("bad")]
        # instrument control: the verdict rule must be able to fail in BOTH directions
        ctl = (verdict("write", [], 0) is False and verdict("none", ["write"], 1) is False
               and verdict("write", ["write"], 1) is True and verdict("none", [], 0) is True)
        print("%s\tcontrol\tverdict rule rejects a missed red and a flagged green, accepts the right ones" % ("PASS" if ctl else "FAIL"))
        print("%s\trows\t%d mutation rows (table intact)" % ("PASS" if len(ROWS) >= ROWS_MIN else "FAIL", len(ROWS)))
        results = []
        for row, expect, field, payload in ROWS:
            recs, n = scan(build(wf, row, field, payload))
            if expect in ("filer-bad", "filer-ok"):
                nbad = len([r for r in recs if r[0] == "filer" and r[1].startswith("bad")])
                ok = nbad == len(base_filer_bad) + (1 if expect == "filer-bad" else 0)
                print("%s\t%s\t%s" % ("PASS" if ok else "FAIL", row, ("filer indirection is flagged" if expect == "filer-bad" else "an inline filer is not flagged") if ok else "filer verdict wrong (%s): bad filers %d" % (expect, nbad)))
                results.append(ok)
                continue
            marker = {"jobenv": "(job-level)", "wfenv": "(workflow-level)"}.get(field, "ZZ injected " + row)
            mine = [r for r in recs if r[0] in ("write", "destroy") and marker in r[1]]
            hit = [r[0] for r in mine]
            other = len([r for r in recs if r[0] in ("write", "destroy") and marker not in r[1]]) - len(base_bad)
            ok = verdict(expect, hit, other)
            what = "legitimate input is not flagged" if expect == "none" else "injected %s is flagged under its own unit" % expect
            print("%s\t%s\t%s" % ("PASS" if ok else "FAIL", row, what if ok else "wrong verdict (expect %s, got %s, collateral %d)" % (expect, hit or "nothing", other)))
            results.append(ok)
        print("RESULT\t%d\t%d" % (len(results), len([r for r in results if not r])))
PYD
)

scan_wf() { python3 -c "$SCAN_PY" scan "$1"; }

# scan_or_die <workflow-path>: the scan's output, or a non-zero status when the scan crashed or
# examined no steps — so a "must find nothing" check can never pass over a broken scan.
scan_or_die() {
  local out
  out=$(scan_wf "$1") || return 99
  grep -qE '^steps=[1-9][0-9]*$' <<<"$out" || return 99
  printf '%s\n' "$out"
}

R_REAL=$(scan_or_die "$WF") || { echo "FATAL: scan_wf failed on the real workflow" >&2; exit 2; }

echo "R1: no unit holds a Hetzner/Doppler write verb (non-GET method, curl body flag, hcloud write verb)"
_r1=$(grep -c '^write' <<<"$R_REAL") || _r1=0
if [[ "$_r1" == "0" ]]; then
  pass "no step, job or workflow-level key prints or runs a write verb"
else
  fail "a unit holds a write verb (${_r1}: $(grep '^write' <<<"$R_REAL" | cut -f2 | tr '\n' ';')) — an auto-filed issue body must list stranded objects with GET calls only; reclaiming one is an owner-authorized, per-command action, never a printed command (ADR-282 residual, #9927 item 8c)"
fi

echo "R2: no unit holds a Doppler delete/destroy/revoke"
_r2=$(grep -c '^destroy' <<<"$R_REAL") || _r2=0
if [[ "$_r2" == "0" ]]; then
  pass "no unit prints or runs a Doppler destroy"
else
  fail "a unit holds a Doppler destroy (${_r2}: $(grep '^destroy' <<<"$R_REAL" | cut -f2 | tr '\n' ';')) — the rung-2 scratch config holds a live GIT_DATA_LUKS_KEY, so a printed destroy is the same one-paste vector"
fi

echo "R3: the scan examined the right population (both orphan filers, inline, each keeping a label_selector listing)"
_r3=1
_nf=$(grep -c '^filer' <<<"$R_REAL") || _nf=0
(( _nf >= 2 )) || { _r3=0; echo "    ${_nf} step(s) named 'File an issue for orphaned rehearsal hosts', expected at least 2"; }
for _lbl in rung2 inngest; do
  grep -qxF "$(printf 'filer\tok:%s' "$_lbl")" <<<"$R_REAL" \
    || { _r3=0; echo "    the ${_lbl} filer is missing, lost its label_selector listing, or assembles its body from a repo file"; }
done
grep -qE '^filer.bad' <<<"$R_REAL" && { _r3=0; echo "    a filer lost its label_selector listing or assembles its body from a repo file"; }
if [[ "$_r3" == "1" ]]; then
  pass "${_nf} orphan filers examined, each inline and keeping its label_selector listing"
else
  fail "the R1/R2 scan could pass over nothing, or a filer's text lives outside the scanned YAML (${_nf} filer(s))"
fi

echo "R3b: the scan's population includes every unit of the sole-copy-protection-check job (#9927 item 9)"
_sc_want=$(python3 -c 'import sys,yaml; j=yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))["jobs"].get("sole-copy-protection-check") or {}; print(1+len(j.get("steps") or []) if j else 0)' "$WF") || _sc_want=0
_sc_units=$(cut -f2 <<<"$(grep '^unit' <<<"$R_REAL")" | grep -c '^sole-copy-protection-check/') || _sc_units=0
_r3b=1
(( _sc_want >= 10 )) || { _r3b=0; echo "    the job has ${_sc_want} units, expected the job-level unit plus at least 9 steps"; }
(( _sc_units == _sc_want )) || { _r3b=0; echo "    the scan examined ${_sc_units} units of the job, the workflow defines ${_sc_want}"; }
for _u in "sole-copy-protection-check/(job-level)" "sole-copy-protection-check/Probe the volume protection flag at Hetzner" "sole-copy-protection-check/Fail the run on any verdict that is not clean"; do
  grep -qxF "$(printf 'unit\t%s' "$_u")" <<<"$R_REAL" || { _r3b=0; echo "    unit '${_u}' was not examined"; }
done
if [[ "$_r3b" == "1" ]]; then
  pass "R3b all ${_sc_units} units of the sole-copy-protection-check job (job level, probe, filers, gate) are in the R1/R2 scanned population"
else
  fail "R3b the sole-copy-protection-check job's steps are not all in the R1/R2 scanned population — a write verb added to them would pass unseen"
fi

runbook_heading_ok() { grep -qE '^### Reclaiming survivors that state forgot( |$)' "$1"; }
echo "R4: the filers' pointer to the reclaim procedure resolves (the heading exists in the runbook)"
_rb="$REPO_ROOT/knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md"
_head="Reclaiming survivors that state forgot"
printf '#### Reclaiming survivors that state forgot\nsee "### Reclaiming survivors that state forgot" in prose\n' > "$TMP/rb-neg.md"
printf '### Reclaiming survivors that state forgot (x)\n' > "$TMP/rb-pos.md"
if runbook_heading_ok "$_rb" && runbook_heading_ok "$TMP/rb-pos.md" && ! runbook_heading_ok "$TMP/rb-neg.md" \
   && python3 -c 'import re,sys,yaml; w=yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader)); c=[re.sub(r"[\"\\\\]\s*\n\s*echo [\"]"," ",str(s.get("run",""))).count(sys.argv[2]) for j in w["jobs"].values() for s in j.get("steps",[]) or [] if str(s.get("name","")).startswith("File an issue for orphaned rehearsal hosts")]; sys.exit(0 if len(c)>=2 and min(c)>=1 else 1)' "$WF" "$_head"; then
  pass "each filer body names the runbook section, the section exists as a real heading, and a demoted or prose-only mention does not satisfy the check"
else
  fail "a filer body no longer names '${_head}', the runbook heading was renamed or demoted, or the heading check cannot reject a prose-only mention — the issue would point at nothing"
fi

# R6 (#9927 item 8b) -- the two pasteable listing blocks use the READ-ONLY Hetzner token with no
# fallback. The filers print a GET-only listing, so the token it loads must be the read-permission
# one: a pasted block that loads the destroy-capable token turns "list the survivors" into one
# typo away from "delete them". The checks assert BEHAVIOUR of the printed text (the read-only
# name is read, the bare name is not, the prose no longer claims the token is read/write), and a
# word-bounded name test, because `HCLOUD_TOKEN` is a PREFIX of `HCLOUD_TOKEN_READONLY`.
echo "R6: the listing blocks load the read-only Hetzner token, with no read/write fallback"
_r6ro=$(grep -cE "^[[:space:]]*echo 'TOKEN=\"\\$\(doppler secrets get HCLOUD_TOKEN_READONLY -p soleur -c prd_terraform --plain\)\"'$" "$WF") || _r6ro=0
_r6rw=$(grep -cE "doppler secrets get HCLOUD_TOKEN([[:space:]]|\"|'|$)" "$WF") || _r6rw=0
_r6prose=$(grep -cE "still (the|a) read/write|read/write one\)" "$WF") || _r6prose=0
if [[ "$_r6ro" -eq 2 ]]; then pass "R6a both listing blocks load HCLOUD_TOKEN_READONLY (found ${_r6ro})"
else fail "R6a expected 2 listing blocks loading HCLOUD_TOKEN_READONLY, found ${_r6ro}"; fi
if [[ "$_r6rw" -eq 0 ]]; then pass "R6b no step or printed block reads the bare read/write HCLOUD_TOKEN from Doppler"
else fail "R6b ${_r6rw} read(s) of the bare read/write HCLOUD_TOKEN remain in the workflow"; fi
if [[ "$_r6prose" -eq 0 ]]; then pass "R6c the filer prose no longer says the listing token is the read/write one"
else fail "R6c ${_r6prose} line(s) still describe the listing token as read/write"; fi

# R5 — the mutation table runs in-process (python, one YAML load); each row injects one spelling into a
# copy of the workflow. A red row must be flagged under its OWN unit; a green row must produce no
# finding. The control rows prove the verdict rule can fail in both directions and the table is intact.
R5_MIN=102
echo "R5: mutation rows — every spelling of an injected write/destroy is RED, legitimate steps are GREEN"
R5_OUT=$(python3 -c "$SCAN_PY" mutate "$WF") || { echo "FATAL: the mutation runner crashed" >&2; exit 2; }
r5_line() { if [[ "$1" == "PASS" ]]; then pass "R5/$2: $3"; else fail "R5/$2: $3"; fi; }
# the consumer is a verdict-owning helper: drive it once each way with stubbed counters, so a mapping
# that always passes (or always fails) is caught here and not only through the python rows
_c_fail=$( ( pass() { echo P; }; fail() { echo F; }; r5_line FAIL probe x ) )
_c_pass=$( ( pass() { echo P; }; fail() { echo F; }; r5_line PASS probe x ) )
if [[ "$_c_fail" == "F" && "$_c_pass" == "P" ]]; then pass "R5/consumer: the verdict mapping fails a FAIL line and passes a PASS line"
else fail "R5/consumer: the verdict mapping does not discriminate (FAIL->'${_c_fail}', PASS->'${_c_pass}')"; fi
_r5n=0; _r5res=""
while IFS=$'\t' read -r _verdict _row _msg; do
  if [[ "$_verdict" == "RESULT" ]]; then _r5res="$_row/$_msg"; continue; fi
  _r5n=$((_r5n + 1))
  r5_line "$_verdict" "$_row" "$_msg"
done <<<"$R5_OUT"
[[ -n "$_r5res" ]] || { echo "FATAL: the mutation runner printed no RESULT line" >&2; exit 2; }
(( _r5n >= R5_MIN )) || { echo "FATAL: the mutation runner produced only ${_r5n} verdict lines" >&2; exit 2; }

# ---------------------------------------------------------------------------
# R7 / R8 (orphan sweeps hold the read-only Hetzner token only, and a red sweep reaches a person)
#
# R7. Property: the Hetzner read/write credential cannot reach a job that lists Hetzner. Four layers:
#   (1) WORKFLOW SCOPE: the top-level `env:` names no Hetzner token or Tier-B secret (it reaches every job);
#   (2) POPULATION BY BEHAVIOUR, not by spelling: the jobs that call the credential loader or declare an
#       `environment:` are exactly the two Tier-B jobs, and a job that names api.hetzner.cloud or the read-only
#       secret is a sweep (job id ending `-orphan-sweep`) or the sole-copy job, so a third lister with another
#       name, or a loader call added elsewhere, fails here instead of passing outside the guard;
#   (3) PER SWEEP, a CLOSED job shape (only name/if/runs-on/steps/timeout-minutes, so no `uses:`, `secrets:`,
#       `env:`, `environment:`, `permissions:` or `container:`), the main-only `if:` (the dropped environment's
#       policy), steps limited to checkout, run steps and the notify action (no wrapper action can re-export a
#       token), no whole-job mention of the read/write name or a Tier-B secret (EVERY string, including values
#       under keys named `name` or `id`), every `doppler` call one of the two reviewed pairs, the repository
#       DOPPLER_TOKEN bound as the sweep step's only secret, the Doppler install pinned to the SAME release and
#       sha256 as the sole-copy job and checked with `sha256sum -c`, the 60 s secret-read bound (comment-stripped),
#       and a job cap that covers the sum of the step bounds (a job-level cancel skips `failure()`);
#   (4) the sweep step itself cannot be turned green (`continue-on-error`). The read's other properties (the pinned
#       argv, the rc handling, the shape check, the masking) are pinned by R9, which RUNS the step body.
# The population has a floor of 2 so a rename cannot empty it.
# R8. Property: each sweep job has a notify-ops-email step whose `if` is exactly `failure()`, placed AFTER the sweep
# step, continue-on-error, bounded, and carrying the repository RESEND_API_KEY.
# New prose in the sweep jobs must not spell the read/write token name, or R7 fires on its own text.
# ---------------------------------------------------------------------------
export R10_TF="$REPO_ROOT/apps/web-platform/infra/sentry/cron-monitors.tf"
export PRUNED_TS="$REPO_ROOT/apps/web-platform/test/server/inngest/pruned-monitor-slugs.ts"
SWEEP_PY=$(cat <<'PYD'
import copy, os, re, sys, yaml

LOADER = "./.github/actions/infra-credentials"
EMAIL = "actions/notify-ops-email"
# any spelling of the Hetzner token name except the read-only one: bare, TF_VAR_-prefixed, suffixed, any case
BARE = re.compile(r"(?i)hcloud_token(?!_readonly)")
PRIV = re.compile(r"DOPPLER_TOKEN_INFRA_PRIVILEGED")
DOPPLER_CALL = re.compile(r"\bdoppler[ \t]+([a-z]+)(?:[ \t]+([a-z]+))?(?:[ \t]+([A-Za-z0-9_]+))?")
# the CLI's subcommands: a match whose first word is NOT one of these is prose ("doppler config: ..."), not a call
DOPPLER_SUBS = {"run", "secrets", "configs", "configure", "projects", "setup", "login", "logout", "me", "update", "import",
                "environments", "access", "activity", "serviceaccounts", "workplace", "auth", "logs", "open", "oidc", "target"}
RO = "HCLOUD_TOKEN_READONLY"
LOADER_JOBS = {"drift-check", "heartbeat-live-reconcile"}   # the Tier-B jobs: the only loader callers
LISTERS = {"sole-copy-protection-check"}                    # non-sweep jobs that may name the Hetzner API
SWEEP_JOB_KEYS = {"name", "if", "runs-on", "steps", "timeout-minutes"}
MAIN_ONLY = "github.ref == 'refs/heads/main'"
SWEEP_SECRETS = {"DOPPLER_TOKEN", "RESEND_API_KEY", "GITHUB_TOKEN"}   # the only secrets a sweep job may be handed
SECRET_REF = re.compile(r"secrets\.([A-Za-z0-9_]+)")

def leaves(x):
    if isinstance(x, str):
        yield x
    elif isinstance(x, dict):
        for k, v in x.items():
            if isinstance(k, str):
                yield k
            yield from leaves(v)
    elif isinstance(x, list):
        for v in x:
            yield from leaves(v)

def code(run):
    """comment lines dropped, backslash-newline continuations joined (a continued command is one command)"""
    body = "\n".join(l for l in str(run).splitlines() if not l.lstrip().startswith("#"))
    return re.sub(r"\\\n[ \t]*", " ", body)

def is_email(s):
    return str(s.get("uses", "")).rstrip("/").endswith(EMAIL)

def sweeps(wf):
    return [(k, v) for k, v in wf["jobs"].items() if k.endswith("-orphan-sweep")]

def step_by_id(job, sid):
    return next((s for s in job.get("steps") or [] if s.get("id") == sid), None)

def r7(wf):
    out = []
    allj = sweeps(wf)
    if len(allj) < 2:
        out.append("population %d < 2" % len(allj))
    wtext = "\n".join(leaves(wf.get("env") or {}))
    if BARE.search(wtext) or PRIV.search(wtext):
        out.append("workflow-level env names a Hetzner or Tier-B credential")
    ref = step_by_id(wf["jobs"].get("sole-copy-protection-check", {}), "doppler_cli")
    if ref is None:
        out.append("the sole-copy job has no doppler_cli step to compare the installs against")
    for jid, job in wf["jobs"].items():
        uses = [str(s.get("uses", "")).rstrip("/") for s in job.get("steps") or []]
        if any("infra-credentials" in u for u in uses) and jid not in LOADER_JOBS:
            out.append("%s calls the credential loader but is not a Tier-B job (a new Tier-B job is added to LOADER_JOBS in this suite, with the runbook row)" % jid)
        if "environment" in job and jid not in LOADER_JOBS:
            out.append("%s declares an environment but is not a Tier-B job (a new Tier-B job is added to LOADER_JOBS in this suite, with the runbook row)" % jid)
        if jid.endswith("-orphan-sweep") or jid in LISTERS or jid in LOADER_JOBS:
            continue
        jt = "\n".join(leaves(job))
        if "api.hetzner.cloud" in jt or RO in jt:
            out.append("%s lists Hetzner or reads the read-only token but is outside the guarded population (name it *-orphan-sweep, or add it to LISTERS in this suite with its own pin)" % jid)
    for jid, job in allj:
        extra = sorted(set(job) - SWEEP_JOB_KEYS)
        if extra:
            out.append("%s carries job keys %s outside the closed shape" % (jid, ",".join(extra)))
        if str(job.get("if", "")).strip() != MAIN_ONLY:
            out.append("%s lacks the main-only job guard" % jid)
        steps = job.get("steps") or []
        for s in steps:
            u = str(s.get("uses", "")).rstrip("/")
            if u == LOADER:
                out.append("%s calls the credential loader" % jid)
            elif u and not (u.startswith("actions/checkout@") or u.endswith(EMAIL)):
                out.append("%s uses %s outside the allowed actions" % (jid, u))
        text = "\n".join(leaves(job))
        for sec in sorted(set(SECRET_REF.findall(text)) - SWEEP_SECRETS):
            out.append("%s is handed secret %s outside %s" % (jid, sec, "/".join(sorted(SWEEP_SECRETS))))
        if BARE.search(text):
            out.append("%s names the read/write token" % jid)
        if PRIV.search(text):
            out.append("%s names a Tier-B secret" % jid)
        for s in steps:
            for m in DOPPLER_CALL.finditer(code(s.get("run", ""))):
                pair = (m.group(1), m.group(2))
                if pair[0] not in DOPPLER_SUBS:
                    continue
                if pair == ("secrets", "get"):
                    if m.group(3) != RO:
                        out.append("%s reads secret %s" % (jid, m.group(3)))
                elif pair != ("configs", "list"):
                    out.append("%s runs doppler %s %s" % (jid, pair[0], pair[1] or ""))
            for ln in code(s.get("run", "")).splitlines():
                if DOPPLER_CALL.search(ln) and DOPPLER_CALL.search(ln).group(1) in DOPPLER_SUBS:
                    for proj in re.findall(r"(?:^|\s)(?:-p|--project)[ \t=]+(\S+)", ln):
                        if proj.strip("\"'") != "soleur":
                            out.append("%s runs doppler against project %s" % (jid, proj))
        st = step_by_id(job, "sweep")
        if st is None:
            out.append("%s has no sweep step" % jid)
            continue
        if "timeout -k 5 60" not in code(st.get("run", "")):
            out.append("%s sweep step lacks the 60 s secret-read bound" % jid)
        if (st.get("env") or {}).get("DOPPLER_TOKEN") != "${{ secrets.DOPPLER_TOKEN }}":
            out.append("%s sweep step does not bind the repository DOPPLER_TOKEN" % jid)
        inst = step_by_id(job, "doppler_cli")
        if inst is None:
            out.append("%s has no pinned Doppler install step" % jid)
        else:
            if ref is not None:
                for k in ("DOPPLER_CLI_VERSION", "DOPPLER_CLI_SHA256"):
                    if (inst.get("env") or {}).get(k) != (ref.get("env") or {}).get(k):
                        out.append("%s Doppler install %s differs from the sole-copy job's" % (jid, k))
            if ref is not None and code(inst.get("run", "")) != code(ref.get("run", "")):
                out.append("%s Doppler install body differs from the sole-copy job's (the checksum and PATH hand-off are part of it)" % jid)
            if "sha256sum -c" not in code(inst.get("run", "")):
                out.append("%s Doppler install is not checksum-verified" % jid)
        total = sum(s["timeout-minutes"] for s in steps if isinstance(s.get("timeout-minutes"), int))
        for s in steps:
            if not isinstance(s.get("timeout-minutes"), int):
                out.append("%s step %r has no timeout-minutes (an unbounded step counts as zero in the cap)" % (jid, s.get("name") or s.get("uses")))
        for sid in ("sweep", "doppler_cli"):
            s = step_by_id(job, sid)
            if s is not None:
                if "if" in s:
                    out.append("%s step %s carries an `if`, so it can be skipped" % (jid, sid))
                first = next((l.strip() for l in code(s.get("run", "")).splitlines() if l.strip()), "")
                if first != "set -euo pipefail":
                    out.append("%s step %s does not start with `set -euo pipefail`" % (jid, sid))
        for s in steps:
            g = str(s.get("if", ""))
            if "steps.sweep.outputs.orphans" in g:
                if "!= '0'" not in g or ("always()" in g and "!= ''" not in g):
                    out.append("%s orphan filer gate %r fires on an unset `orphans` or hides a real find" % (jid, g.strip()))
        cap = job.get("timeout-minutes")
        if not isinstance(cap, int) or cap < total:
            out.append("%s job cap %r is below the sum of its step bounds %d" % (jid, cap, total))
    return out

def r8(wf):
    out = []
    allj = sweeps(wf)
    if len(allj) < 2:
        out.append("population %d < 2" % len(allj))
    for jid, job in allj:
        steps = job.get("steps") or []
        st = step_by_id(job, "sweep")
        si = steps.index(st) if st is not None else None
        if st is not None and st.get("continue-on-error") not in (None, False):
            out.append("%s sweep step is continue-on-error, so a red sweep keeps the job green" % jid)
        if job.get("continue-on-error") not in (None, False):
            out.append("%s job is continue-on-error" % jid)
        fails = [e for e in steps if is_email(e) and re.sub(r"\s+", "", str(e.get("if", ""))) == "failure()"]
        if not fails:
            out.append("%s has no failure email gated on exactly failure()" % jid)
            continue
        f = fails[0]
        if si is not None and steps.index(f) < si:
            out.append("%s failure email precedes the sweep step" % jid)
        if steps.index(f) != len(steps) - 1:
            out.append("%s failure email is not the last step, so a later step's failure is not covered by it" % jid)
        if f.get("continue-on-error") is not True:
            out.append("%s failure email is not continue-on-error" % jid)
        t = f.get("timeout-minutes")
        if not (isinstance(t, int) and 1 <= t <= 5):
            out.append("%s failure email has no bounded timeout" % jid)
        if (f.get("with") or {}).get("resend-api-key") != "${{ secrets.RESEND_API_KEY }}":
            out.append("%s failure email does not carry the repository RESEND_API_KEY" % jid)
    return out

# ── R10: the sweeps' aggregator (one Sentry check-in, one per-slot email) ───────────────────────────────────────
HEARTBEAT = "./.github/actions/sentry-heartbeat"
SENTRY_SECRETS = {"SENTRY_INGEST_DOMAIN", "SENTRY_PROJECT_ID", "SENTRY_PUBLIC_KEY"}
AGG_SECRETS = SENTRY_SECRETS | {"RESEND_API_KEY"}
AGG_KEYS = {"name", "if", "needs", "runs-on", "steps", "timeout-minutes", "permissions"}
TF_TEXT = ""
# #6590 PR-B: emitters to destroyed monitors post void-check-ins BY DESIGN (spec NG4). Their
# slugs are registered in the shared pruned set — declared OR pruned is the legal universe.
PRUNED_TS = os.environ.get("PRUNED_TS", "")
try:
    PRUNED = set(re.findall(r'^\s*"([a-z0-9-]+)",?\s*$', open(PRUNED_TS).read(), re.M)) if PRUNED_TS else set()
except OSError:
    PRUNED = set()
TOKEN_RE = re.compile(r"\s*(?:('(?:[^']|'')*')|(\|\||&&|==|!=|!|\(|\))|([A-Za-z_][\w\-.]*(?:\(\))?))")

def gh_tokens(expr):
    s = str(expr).strip()
    m = re.fullmatch(r"\$\{\{(.*)\}\}", s, re.S)
    if m:
        s = m.group(1).strip()
    toks, pos = [], 0
    while pos < len(s):
        mm = TOKEN_RE.match(s, pos)
        if not mm:
            raise ValueError("cannot tokenize %r at %d" % (s, pos))
        toks.append(mm.group(1) or mm.group(2) or mm.group(3))
        pos = mm.end()
    return toks

def uses_status_fn(expr):
    """a status function is a TOKEN ending in () that is not a quoted literal; text inside a string literal is not one"""
    return any(t.endswith("()") and not t.startswith("'") for t in gh_tokens(expr))

def gh_eval(expr, ctx):
    """GitHub expression semantics for the subset these workflows use: string literals, ctx lookups, always(), !, ==, !=, &&, ||
    (&& and || return an operand, == is case-insensitive, an unset lookup is null and compares as the empty string)."""
    s = str(expr).strip()
    toks = gh_tokens(s)
    i = [0]
    def peek(): return toks[i[0]] if i[0] < len(toks) else None
    def take():
        t = toks[i[0]]; i[0] += 1; return t
    def truthy(v): return not (v is None or v == "" or v is False)
    def norm(v): return "" if v is None else (str(v).lower() if not isinstance(v, bool) else str(v).lower())
    def prim():
        t = take()
        if t == "(":
            v = orx(); assert take() == ")"; return v
        if t == "!": return not truthy(prim())
        if t.startswith("'"): return t[1:-1].replace("''", "'")
        if t == "always()": return True
        if t.endswith("()"): raise ValueError("status function %s is not modelled (fail closed)" % t)
        if t in ("true", "false"): return t == "true"
        if t == "null": return None
        return ctx.get(t)
    def eq():
        a = prim()
        while peek() in ("==", "!="):
            op = take(); b = prim()
            r = norm(a) == norm(b)
            a = r if op == "==" else not r
        return a
    def andx():
        v = eq()
        while peek() == "&&":
            take(); r = eq(); v = r if truthy(v) else v
        return v
    def orx():
        v = andx()
        while peek() == "||":
            take(); r = andx(); v = v if truthy(v) else r
        return v
    v = orx()
    if i[0] != len(toks):
        raise ValueError("trailing tokens in %r" % s)
    return v

def job_runs(job, ctx):
    """a job-level `if` with no status function carries an implicit success() over its needs"""
    expr = str(job.get("if", "true"))
    v = gh_eval(expr, ctx)
    ok = v is not None and v != "" and v is not False
    if not uses_status_fn(expr):
        needs = job.get("needs") or []
        needs = [needs] if isinstance(needs, str) else needs
        ok = ok and all(ctx.get("needs.%s.result" % n) == "success" for n in needs)
    return ok

def needs_ctx(sw, results, ref="refs/heads/main"):
    ctx = {"github.ref": ref}
    for k, r in zip(sw, results):
        if r is not None:
            ctx["needs.%s.result" % k] = r
    return ctx

def agg_population(wf):
    sw = {k for k, _ in sweeps(wf)}
    out = []
    for k, v in wf["jobs"].items():
        n = v.get("needs") or []
        n = [n] if isinstance(n, str) else list(n)
        if k not in sw and set(n) & sw:
            out.append((k, v))
    return out

RES = ("success", "failure", "cancelled", "skipped")
RES_PAIRS = [(a, b) for a in RES for b in RES]
RES_PAIRS_N = [(a, b) for a in RES + (None,) for b in RES + (None,)]

def r10(wf):
    out = []
    swj = sorted(k for k, _ in sweeps(wf))
    if len(swj) < 2:
        out.append("population %d < 2" % len(swj))
        return out
    aggs = agg_population(wf)
    if len(aggs) != 1:
        out.append("%d aggregator jobs depend on the sweeps (want exactly 1)" % len(aggs))
        return out
    jid, job = aggs[0]
    n = job.get("needs") or []
    n = [n] if isinstance(n, str) else list(n)
    if sorted(n) != swj:
        out.append("%s needs %s but the sweeps are %s" % (jid, sorted(n), swj))
    extra = sorted(set(job) - AGG_KEYS)
    if extra:
        out.append("%s carries job keys %s outside the closed shape" % (jid, ",".join(extra)))
    for oid, oj in wf["jobs"].items():
        if "outputs" in oj:
            out.append("%s declares outputs (the aggregator reads results only)" % oid)
    if job.get("permissions") != {"contents": "read"}:
        out.append("%s permissions are %r, not exactly contents: read" % (jid, job.get("permissions")))
    # the job-level condition, evaluated: it must run on every sweep outcome on main and never off main
    for res in (("success", "success"), ("failure", "failure"), ("cancelled", "success"), ("skipped", "skipped")):
        try:
            if not job_runs(job, needs_ctx(swj, res)):
                out.append("%s does not run on main when the sweeps are %s" % (jid, res))
            for off in ("refs/heads/feature", "refs/heads/dev", "refs/tags/v1", "refs/heads/release", "refs/heads/main-x", "refs/pull/1/merge"):
                if job_runs(job, needs_ctx(swj, res, ref=off)):
                    out.append("%s runs off main (%s)" % (jid, off))
        except Exception as e:
            out.append("%s if cannot be evaluated: %s" % (jid, e))
    # the job-level condition is pinned to its exact shape too: the evaluated probes above only sample ref names
    if_norm = re.sub(r"\s+", " ", re.sub(r"^\$\{\{|\}\}$", "", str(job.get("if", "")).strip()).strip())
    if if_norm != "always() && github.ref == 'refs/heads/main'":
        out.append("%s if is %r, not exactly always() && github.ref == 'refs/heads/main'" % (jid, if_norm))
    steps = job.get("steps") or []
    ck = [i for i, s in enumerate(steps) if str(s.get("uses", "")).startswith("actions/checkout@")]
    hb = [i for i, s in enumerate(steps) if str(s.get("uses", "")).rstrip("/") == HEARTBEAT]
    if len(ck) != 1 or len(hb) != 1:
        out.append("%s has %d checkout and %d heartbeat steps (want 1 and 1)" % (jid, len(ck), len(hb)))
        return out
    if ck[0] > hb[0]:
        out.append("%s checks out after the local heartbeat action" % jid)
    if not isinstance(steps[ck[0]].get("timeout-minutes"), int):
        out.append("%s checkout has no step timeout" % jid)
    h = steps[hb[0]]
    slug = (h.get("with") or {}).get("monitor-slug")
    tf_live = re.sub(r"/\*.*?\*/", "", TF_TEXT, flags=re.S)
    tf_live = "\n".join(l for l in tf_live.splitlines() if not re.match(r"\s*(?:#|//)", l))
    declared = isinstance(slug, str) and bool(re.search(r'resource\s+"sentry_cron_monitor"\s+"[^"]+"\s*\{(?:(?!\nresource\s)[\s\S])*?\bname\s*=\s*"%s"' % re.escape(slug), tf_live))
    if not (declared or slug in PRUNED):
        out.append("%s monitor-slug %r is not a monitor name in cron-monitors.tf nor a registered pruned slug" % (jid, slug))
    else:
        nslug = sum(1 for oj in wf["jobs"].values() for s in oj.get("steps") or []
                    if str(s.get("uses", "")).rstrip("/") == HEARTBEAT and (s.get("with") or {}).get("monitor-slug") == slug)
        if nslug != 1:
            out.append("slug %s has %d check-in steps in the workflow (want 1)" % (slug, nslug))
    if slug != "scheduled-orphan-sweeps":
        out.append("%s heartbeat posts to %r, not the slug scheduled-orphan-sweeps" % (jid, slug))
    mon = re.search(r'resource\s+"sentry_cron_monitor"\s+"[^"]+"\s*\{((?:(?!\nresource\s)[\s\S])*?\bname\s*=\s*"scheduled-orphan-sweeps"(?:(?!\nresource\s)[\s\S])*)', tf_live)
    if mon:
        blk = mon.group(1).split("\n}", 1)[0]
        for key, want in (("failure_issue_threshold", "1"), ("recovery_threshold", "1")):
            if not re.search(r"\b%s\s*=\s*%s\b" % (key, want), blk):
                out.append("monitor scheduled-orphan-sweeps does not set %s = %s" % (key, want))
        m2 = re.search(r"\bcheckin_margin_minutes\s*=\s*(\d+)", blk)
        if not (m2 and int(m2.group(1)) >= 45):
            out.append("monitor scheduled-orphan-sweeps checkin_margin_minutes is below 45 or unset")
        if not re.search(r'crontab\s*=\s*"0 6,18 \* \* \*"', blk):
            out.append("monitor scheduled-orphan-sweeps crontab is not the two drift slots 0 6,18 * * *")
    if h.get("continue-on-error") is not True:
        out.append("%s heartbeat step is not continue-on-error" % jid)
    # the heartbeat step must run on EVERY outcome (a check-in that only fires on success never reports `error`), and carry all three ingest inputs
    try:
        if "always()" not in gh_tokens(h.get("if", "")):
            out.append("%s heartbeat step does not use always()" % jid)
        for res in RES_PAIRS:
            if not gh_eval(h.get("if", ""), needs_ctx(swj, res)):
                out.append("%s heartbeat step is skipped for %s" % (jid, res)); break
    except Exception as ex:
        out.append("%s heartbeat condition cannot be evaluated: %s" % (jid, ex))
    for inp, sec in (("sentry-ingest-domain", "SENTRY_INGEST_DOMAIN"), ("sentry-project-id", "SENTRY_PROJECT_ID"), ("sentry-public-key", "SENTRY_PUBLIC_KEY")):
        if (h.get("with") or {}).get(inp) != "${{ secrets.%s }}" % sec:
            out.append("%s heartbeat input %s is not secrets.%s" % (jid, inp, sec))
    # the status expression, evaluated over every result pair: ok only when both are success
    for res in RES_PAIRS_N:
        try:
            got = gh_eval((h.get("with") or {}).get("status", ""), needs_ctx(swj, res))
        except Exception as e:
            out.append("%s status cannot be evaluated: %s" % (jid, e)); break
        want = "ok" if res == ("success", "success") else "error"
        if got != want:
            out.append("%s status for %s is %r, want %r" % (jid, res, got, want))
    mails = [s for s in steps if str(s.get("uses", "")).rstrip("/").endswith(EMAIL)]
    if len(mails) != 1:
        out.append("%s has %d email steps (want 1)" % (jid, len(mails)))
    else:
        e = mails[0]
        if "always()" not in str(e.get("if", "")):
            out.append("%s email step does not use always()" % jid)
        for res in RES_PAIRS_N:
            try:
                got = gh_eval(e.get("if", ""), needs_ctx(swj, res))
            except Exception as ex:
                out.append("%s email condition cannot be evaluated: %s" % (jid, ex)); break
            want = res != ("success", "success")
            if bool(got) != want:
                out.append("%s email fires=%s for %s, want %s" % (jid, bool(got), res, want))
        if e.get("continue-on-error") is not True:
            out.append("%s email step is not continue-on-error" % jid)
        t = e.get("timeout-minutes")
        if not (isinstance(t, int) and 1 <= t <= 5):
            out.append("%s email step has no bounded timeout" % jid)
        if (e.get("with") or {}).get("resend-api-key") != "${{ secrets.RESEND_API_KEY }}":
            out.append("%s email step does not carry the repository RESEND_API_KEY" % jid)
        for fld in ("subject", "body"):
            v = (e.get("with") or {}).get(fld)
            if not (isinstance(v, str) and v.strip()):
                out.append("%s email step has no %s" % (jid, fld))
        subj = str((e.get("with") or {}).get("subject", ""))
        rung_k, inn_k = next((k for k in swj if "rung2" in k), ""), next((k for k in swj if "inngest" in k), "")
        ia, ib = subj.find("needs.%s.result" % rung_k), subj.find("needs.%s.result" % inn_k)
        ra, rb = subj.find("rung-2"), subj.find("inngest")
        if not (0 <= ia and 0 <= ib and 0 <= ra < ia < rb < ib):
            out.append("%s email subject does not name the rung-2 result then the inngest result in order" % jid)
    # the job bound must cover the sum of its step bounds, or a hung step is cut by the job instead of by its own timeout
    step_sum = sum(s.get("timeout-minutes") for s in steps if isinstance(s.get("timeout-minutes"), int))
    jt = job.get("timeout-minutes")
    if not (isinstance(jt, int) and step_sum < jt <= 15):
        out.append("%s timeout-minutes %r is not above the step bounds (%d) and at most 15" % (jid, jt, step_sum))
    # each sweep's failure email names an unproven identity in its SUBJECT, and only then; its body renders the identity fields
    for sid, sj in sweeps(wf):
        sm = [s for s in sj.get("steps") or [] if str(s.get("uses", "")).rstrip("/").endswith(EMAIL) and str(s.get("if", "")).strip() == "failure()"]
        if len(sm) != 1:
            out.append("%s has %d job-failed email steps (want 1)" % (sid, len(sm))); continue
        w = sm[0].get("with") or {}
        for idv, want in (("proven", False), ("unproven", True), ("unreachable", False), (None, False)):
            try:
                sub = str(gh_eval(w.get("subject", ""), {"steps.sweep.outputs.identity": idv}))
            except Exception as ex:
                out.append("%s email subject cannot be evaluated: %s" % (sid, ex)); break
            if ("cannot prove" in sub) != want or "orphan sweep" not in sub:
                out.append("%s email subject for identity=%s is %r (cannot-prove=%s wanted)" % (sid, idv, sub, want))
        body = str(w.get("body", ""))
        for fld in ("identity", "identity_http", "identity_reason"):
            if not re.search(r"steps\.sweep\.outputs\.%s(?![\w])" % fld, body):
                out.append("%s email body does not render %s" % (sid, fld))
        # a sweep that failed before the proof ran leaves the outputs empty: each field must fall back to a stated word, never render blank
        for fld, fb in (("identity", "not reached"), ("identity_http", "none"), ("identity_reason", "none")):
            if not re.search(r"steps\.sweep\.outputs\.%s\s*\|\|\s*'%s'" % (fld, fb), body):
                out.append("%s email body renders %s without the '%s' fallback" % (sid, fld, fb))
        for phrase in ("HTTP 401 or 403 means Hetzner refused the token",
                       "HTTP 404 means either the volume is gone or the token belongs to another project",
                       "any other answer means the reply did not match the pinned volume or could not be read"):
            if phrase not in body:
                out.append("%s email body lacks the cause sentence: %s" % (sid, phrase))
    text = "\n".join(leaves(job))
    for sec in sorted(set(SECRET_REF.findall(text)) - AGG_SECRETS):
        out.append("%s is handed secret %s outside %s" % (jid, sec, "/".join(sorted(AGG_SECRETS))))
    if "api.hetzner.cloud" in text or RO in text or BARE.search(text) or PRIV.search(text) or "DOPPLER_TOKEN" in text:
        out.append("%s names a Hetzner endpoint, a Hetzner token or DOPPLER_TOKEN (it would become an unguarded lister)" % jid)
    return out

# ── R11: the labels on every sweep issue filer ────────────────────────────────────────────────────────────────
def r11(wf):
    out = []
    n_orphan = 0
    for jid, job in sweeps(wf):
        for s in job.get("steps") or []:
            for ln in code(s.get("run", "")).splitlines():
                # a COMMAND, not prose: at the start of the line or after a shell keyword / separator (an error string naming the command is not one)
                if not re.search(r"(?:^|[;&|(!]|\b(?:if|then|else|do)\b)[ \t]*gh[ \t]+issue[ \t]+create\b", ln):
                    continue
                labels = re.findall(r"--label(?:[ \t]+|=)\"?([^\s\"]+)\"?", ln)
                for need in ("infra-drift", "action-required"):
                    if need not in labels:
                        out.append("%s filer lacks label %s" % (jid, need))
                prio = sorted(l for l in labels if l.startswith("priority/"))
                if len(prio) != 1:
                    out.append("%s filer has priority labels %s (want exactly one)" % (jid, prio)); continue
                if "Orphaned rung-2" in ln:
                    n_orphan += 1
                    if prio != ["priority/p1-high"]:
                        out.append("%s rung-2 orphan filer has %s, want priority/p1-high" % (jid, prio))
                elif "Orphaned inngest" in ln:
                    n_orphan += 1
                    if prio != ["priority/p2-medium"]:
                        out.append("%s inngest orphan filer has %s, want priority/p2-medium" % (jid, prio))
    if n_orphan != 2:
        out.append("found %d orphan filers (want 2)" % n_orphan)
    return out

def jobs(m):
    return m["jobs"]

def sub_run(job, sid, old, new):
    st = step_by_id(job, sid)
    assert old in st["run"], "mutation did not land: %r" % old
    st["run"] = st["run"].replace(old, new)

def add_loader(job):
    job["steps"].insert(1, {"name": "Load infra credentials (tiered)", "uses": LOADER, "with": {}})

def no_email(job):
    job["steps"] = [s for s in job["steps"] if not is_email(s)]

def fail_email(job):
    return next(s for s in job["steps"] if is_email(s) and re.sub(r"\s+", "", str(s.get("if", ""))) == "failure()")

RUNG, INN = "rung2-rehearsal-orphan-sweep", "inngest-rehearsal-orphan-sweep"

def m_loader_inn(m): add_loader(jobs(m)[INN])
def m_env_rung(m): jobs(m)[RUNG]["environment"] = "infra-privileged"
def m_bare_get(m): sub_run(jobs(m)[INN], "sweep", "doppler secrets get " + RO, "doppler secrets get HCLOUD_TOKEN")
def m_third_loader(m):
    j = copy.deepcopy(jobs(m)[INN]); add_loader(j); jobs(m)["rehearsal-x-orphan-sweep"] = j
def m_rename(m):
    m["jobs"] = {("rung2-rehearsal-sweep" if k == RUNG else "inngest-rehearsal-sweep" if k == INN else k): v for k, v in m["jobs"].items()}
def m_env_read(m): step_by_id(jobs(m)[INN], "sweep").setdefault("env", {})["HCLOUD_TOKEN"] = "x"
def m_bare_line(m):
    st = step_by_id(jobs(m)[INN], "sweep"); st["run"] = st["run"] + "\nTOKEN=\"${HCLOUD_TOKEN:-}\"\n"
def m_no_timeout(m): sub_run(jobs(m)[INN], "sweep", "timeout -k 5 60 ", "")
def m_timeout_in_comment(m):
    sub_run(jobs(m)[INN], "sweep", "timeout -k 5 60 ", ""); step_by_id(jobs(m)[INN], "sweep")["run"] += "\n# timeout -k 5 60 \n"
def m_priv(m): step_by_id(jobs(m)[INN], "sweep").setdefault("env", {})["T"] = "${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}"
def m_wf_env(m): m["env"]["HCLOUD_TOKEN"] = "${{ secrets.X }}"
def m_wf_env_tf(m): m["env"]["TF_VAR_hcloud_token"] = "${{ secrets.X }}"
def m_env_value_under_name(m): jobs(m)[INN]["steps"][0].setdefault("with", {})["name"] = "${{ env.HCLOUD_TOKEN }}"
def m_env_value_under_id(m): step_by_id(jobs(m)[RUNG], "sweep").setdefault("env", {})["id"] = "${{ env.HCLOUD_TOKEN }}"
def m_third_lister(m):
    j = copy.deepcopy(jobs(m)[INN]); jobs(m)["hetzner-orphan-scan"] = j
def m_loader_elsewhere(m): add_loader(jobs(m)["sole-copy-protection-check"])
def m_env_elsewhere(m): jobs(m)["sole-copy-protection-check"]["environment"] = "infra-privileged"
def m_job_uses(m): jobs(m)[INN]["uses"] = "./.github/workflows/x.yml"; jobs(m)[INN]["secrets"] = "inherit"
def m_job_env(m): jobs(m)[RUNG]["env"] = {"A": "b"}
def m_wrapper_action(m): jobs(m)[INN]["steps"].insert(1, {"name": "wrap", "uses": "./.github/actions/wrapper"})
def m_loader_absolute(m): jobs(m)[INN]["steps"].insert(1, {"name": "wrap", "uses": "jikig-ai/soleur/.github/actions/infra-credentials@main"})
def m_no_main_if(m): jobs(m)[RUNG].pop("if")
def m_wide_main_if(m): jobs(m)[INN]["if"] = "github.ref != 'refs/heads/never'"
def m_doppler_run(m): step_by_id(jobs(m)[RUNG], "sweep")["run"] += "\ndoppler run -- env\n"
def m_doppler_download(m): step_by_id(jobs(m)[INN], "sweep")["run"] += "\ndoppler secrets download --no-file\n"
def m_install_sha(m): step_by_id(jobs(m)[INN], "doppler_cli")["env"]["DOPPLER_CLI_SHA256"] = "0" * 64
def m_install_version(m): step_by_id(jobs(m)[RUNG], "doppler_cli")["env"]["DOPPLER_CLI_VERSION"] = "latest"
def m_install_unchecked(m): sub_run(jobs(m)[RUNG], "doppler_cli", "| sha256sum -c -", "| cat")
def m_install_deleted(m): jobs(m)[INN]["steps"] = [s for s in jobs(m)[INN]["steps"] if s.get("id") != "doppler_cli"]
def m_dtoken_other(m): step_by_id(jobs(m)[INN], "sweep")["env"]["DOPPLER_TOKEN"] = "${{ secrets.OTHER }}"
def m_dtoken_removed(m): step_by_id(jobs(m)[RUNG], "sweep")["env"].pop("DOPPLER_TOKEN")
def m_cap_low(m): jobs(m)[RUNG]["timeout-minutes"] = 10
def m_sweep_no_timeout(m): step_by_id(jobs(m)[INN], "sweep").pop("timeout-minutes")

def m_secret_extra(m): jobs(m)[INN]["steps"][0].setdefault("with", {})["token"] = "${{ secrets.SENTRY_IAC_AUTH_TOKEN }}"
def m_loader_other_path(m): jobs(m)["sole-copy-protection-check"]["steps"].insert(1, {"name": "x", "uses": "jikig-ai/soleur/.github/actions/infra-credentials@main"})
def m_doppler_other_project(m): step_by_id(jobs(m)[INN], "sweep")["run"] += "\ndoppler configs list -p other --json\n"
def m_doppler_continued(m): step_by_id(jobs(m)[RUNG], "sweep")["run"] += "\ndoppler \\\n  run -- env\n"
def m_install_extra(m): sub_run(jobs(m)[INN], "doppler_cli", "| sha256sum -c -", "| sha256sum -c - || true")
def m_step_unbounded(m): jobs(m)[RUNG]["steps"][0].pop("timeout-minutes")
def m_no_strict_mode(m): sub_run(jobs(m)[INN], "sweep", "set -euo pipefail", "set -u")
def m_sweep_if(m): step_by_id(jobs(m)[RUNG], "sweep")["if"] = "false"
def m_filer_gate_unset(m):
    j = jobs(m)[RUNG]; i = [k for k, s in enumerate(j["steps"]) if "steps.sweep.outputs.orphans" in str(s.get("if", ""))][0]
    j["steps"][i]["if"] = "always() && steps.sweep.outputs.orphans != '0'"
def m_email_not_last(m):
    j = jobs(m)[INN]; e = fail_email(j); j["steps"].remove(e); j["steps"].insert(len(j["steps"]) - 1, e)

def m_no_email_inn(m): no_email(jobs(m)[INN])
def m_if_success(m): fail_email(jobs(m)[INN])["if"] = "success()"
def m_if_always(m): fail_email(jobs(m)[INN])["if"] = "always()"
def m_if_always_failure(m): fail_email(jobs(m)[INN])["if"] = "always() && failure()"
def m_if_not_failure(m): fail_email(jobs(m)[INN])["if"] = "${{ !failure() }}"
def m_if_and_false(m): fail_email(jobs(m)[INN])["if"] = "failure() && false"
def m_no_coe(m): fail_email(jobs(m)[INN]).pop("continue-on-error")
def m_no_email_timeout(m): fail_email(jobs(m)[INN]).pop("timeout-minutes")
def m_email_timeout_huge(m): fail_email(jobs(m)[RUNG])["timeout-minutes"] = 360
def m_email_key_blank(m): fail_email(jobs(m)[INN])["with"]["resend-api-key"] = ""
def m_email_key_other(m): fail_email(jobs(m)[RUNG])["with"]["resend-api-key"] = "${{ secrets.OTHER }}"
def m_email_first(m):
    j = jobs(m)[INN]; e = fail_email(j); j["steps"].remove(e); j["steps"].insert(1, e)
def m_sweep_coe(m): step_by_id(jobs(m)[INN], "sweep")["continue-on-error"] = True
def m_job_coe(m): jobs(m)[RUNG]["continue-on-error"] = True
def m_third_noemail(m):
    j = copy.deepcopy(jobs(m)[INN]); no_email(j); jobs(m)["rehearsal-x-orphan-sweep"] = j
def m_other_action(m): fail_email(jobs(m)[INN])["uses"] = "./.github/actions/other"
def m_email_body_reworded(m): fail_email(jobs(m)[RUNG])["with"]["body"] = "<p>reworded</p>"
def m_filer_timeout_changed(m):
    j = jobs(m)[INN]; i = [k for k, s in enumerate(j["steps"]) if s.get("name", "").startswith("File an issue")][0]
    j["steps"][i]["timeout-minutes"] = 3

def agg(m): return agg_population(m)[0][1]
def agg_step(m, pred): return next(s for s in agg(m)["steps"] if pred(s))
def is_hb(s): return str(s.get("uses", "")).rstrip("/") == HEARTBEAT
def m10_drop_need(m): agg(m)["needs"] = [agg(m)["needs"][0]]
def m10_third_sweep(m):
    j = copy.deepcopy(jobs(m)[INN]); jobs(m)["rehearsal-x-orphan-sweep"] = j
def m10_no_always(m): agg(m)["if"] = "github.ref == 'refs/heads/main'"
def m10_status_one_sided(m):
    h = agg_step(m, is_hb)["with"]; h["status"] = "${{ needs.%s.result == 'success' && 'ok' || 'error' }}" % RUNG
def m10_slug(m): agg_step(m, is_hb)["with"]["monitor-slug"] = "scheduled-orphan-sweep"
def m10_no_main(m): agg(m)["if"] = "always()"
def m10_hetzner_host(m): agg_step(m, is_hb)["with"]["note"] = "https://api.hetzner.cloud/v1/volumes"
def m10_read_token_name(m): agg_step(m, is_hb)["with"]["note"] = "HCLOUD_TOKEN_READONLY"
def m10_swap_ops(m):
    h = agg_step(m, is_hb)["with"]
    h["status"] = "${{ (needs.%s.result == 'success' || needs.%s.result == 'success') && 'ok' || 'error' }}" % (RUNG, INN)
def m10_neq(m):
    h = agg_step(m, is_hb)["with"]
    h["status"] = "${{ (needs.%s.result != 'failure' && needs.%s.result != 'failure') && 'ok' || 'error' }}" % (RUNG, INN)
def m10_checkout_late(m):
    st = agg(m)["steps"]; ck = [s for s in st if str(s.get("uses", "")).startswith("actions/checkout@")][0]
    st.remove(ck); st.append(ck)
def m10_no_permissions(m): agg(m).pop("permissions")
def m10_wide_permissions(m): agg(m)["permissions"] = {"contents": "read", "issues": "write"}
def m10_no_email(m): agg(m)["steps"] = [s for s in agg(m)["steps"] if not is_email(s)]
def m10_email_no_always(m): agg_step(m, is_email)["if"] = "needs.%s.result != 'success' || needs.%s.result != 'success'" % (RUNG, INN)
def m10_email_one_sweep(m): agg_step(m, is_email)["if"] = "always() && needs.%s.result != 'success'" % RUNG
def m10_email_always_on(m): agg_step(m, is_email)["if"] = "always()"
def m10_doppler(m): agg_step(m, is_hb)["with"]["note"] = "${{ secrets.DOPPLER_TOKEN }}"
def m10_other_secret(m): agg_step(m, is_hb)["with"]["note"] = "${{ secrets.SENTRY_IAC_AUTH_TOKEN }}"
def m10_outputs(m): jobs(m)[RUNG]["outputs"] = {"orphans": "${{ steps.sweep.outputs.orphans }}"}
def m10_second_checkin(m):
    j = copy.deepcopy(jobs(m)[INN]); j["steps"] = [copy.deepcopy(agg_step(m, is_hb))]; jobs(m)["other-checkin"] = j
def m10_no_jobs(m): m["jobs"] = {}
def m10_renamed(m):
    a = agg_population(m)[0][0]; m["jobs"] = {("cover-all" if k == a else k): v for k, v in m["jobs"].items()}
def m10_email_body_reworded(m): agg_step(m, is_email)["with"]["body"] = "<p>reworded</p>"
def m10_hb_timeout(m): agg_step(m, is_hb)["timeout-minutes"] = 3
def m10_hb_if_failure(m): agg_step(m, is_hb)["if"] = "failure()"
def m10_hb_if_never(m): agg_step(m, is_hb)["if"] = "github.event_name == 'never'"
def m10_hb_if_removed(m): agg_step(m, is_hb).pop("if")
def m10_hb_key_removed(m): agg_step(m, is_hb)["with"].pop("sentry-public-key")
def m10_email_subject_removed(m): agg_step(m, is_email)["with"].pop("subject")
def m10_email_subject_empty(m): agg_step(m, is_email)["with"]["subject"] = ""
def m10_job_timeout_removed(m): agg(m).pop("timeout-minutes")
def m10_job_timeout_huge(m): agg(m)["timeout-minutes"] = 360
def m10_if_not_cancelled(m): agg(m)["if"] = "${{ !cancelled() && github.ref == 'refs/heads/main' }}"
def m10_if_not_failure(m): agg(m)["if"] = "${{ !failure() && github.ref == 'refs/heads/main' }}"
def m10_if_quoted_always(m): agg(m)["if"] = "github.ref == 'refs/heads/main' && 'always()'"
def m10_if_ref_neq_feature(m): agg(m)["if"] = "always() && github.ref != 'refs/heads/feature'"
def m10_agg_if_release(m): agg(m)["if"] = "always() && github.ref == 'refs/heads/main' || github.ref == 'refs/heads/release'"
def m10_agg_if_prmerge(m): agg(m)["if"] = "always() && github.ref == 'refs/heads/main' || github.ref == 'refs/pull/1/merge'"
def m10_slug_other_monitor(m): agg_step(m, is_hb)["with"]["monitor-slug"] = "scheduled-oauth-probe"
def m10_agg_subject_swapped(m):
    w = agg_step(m, is_email)["with"]; a, b = "needs.%s.result" % RUNG, "needs.%s.result" % INN
    w["subject"] = w["subject"].replace(a, "@@").replace(b, a).replace("@@", b)
def m10_agg_subject_no_results(m): agg_step(m, is_email)["with"]["subject"] = "[INFRA DRIFT] Orphan sweep did not complete"
def m10_sweep_body_fb_removed(m):
    w = fail_email(jobs(m)[RUNG])["with"]; w["body"] = w["body"].replace("steps.sweep.outputs.identity || 'not reached'", "steps.sweep.outputs.identity")
def m10_sweep_body_fb_wrong(m):
    w = fail_email(jobs(m)[INN])["with"]; w["body"] = w["body"].replace("|| 'not reached'", "|| 'proven'")
def m10_sweep_body_http_fb_removed(m):
    w = fail_email(jobs(m)[RUNG])["with"]; w["body"] = w["body"].replace("steps.sweep.outputs.identity_http || 'none'", "steps.sweep.outputs.identity_http")
def m10_sweep_body_404_removed(m):
    w = fail_email(jobs(m)[RUNG])["with"]; w["body"] = w["body"].replace("HTTP 404 means either the volume is gone or the token belongs to another project", "HTTP 404 means something")
def m10_sweep_body_other_removed(m):
    w = fail_email(jobs(m)[INN])["with"]; w["body"] = w["body"].replace("any other answer means the reply did not match the pinned volume or could not be read", "any other answer means something")
def m10_sweep_body_401_removed(m):
    w = fail_email(jobs(m)[INN])["with"]; w["body"] = w["body"].replace("HTTP 401 or 403 means Hetzner refused the token", "HTTP 401 or 403 means something")
def m10_sweep_subject_static(m): fail_email(jobs(m)[RUNG])["with"]["subject"] = "[INFRA DRIFT] The rung-2 rehearsal orphan sweep failed"
def m10_sweep_subject_inverted(m):
    w = fail_email(jobs(m)[RUNG])["with"]; w["subject"] = w["subject"].replace("== 'unproven'", "== 'proven'")
def m10_sweep_subject_reason(m):
    w = fail_email(jobs(m)[INN])["with"]; w["subject"] = w["subject"].replace("outputs.identity ==", "outputs.identity_reason ==")
def m10_sweep_body_identity_removed(m):
    w = fail_email(jobs(m)[RUNG])["with"]; w["body"] = w["body"].replace("steps.sweep.outputs.identity ||", "steps.sweep.outputs.nothing ||")

def lab_steps(m, jid):
    return [s for s in jobs(m)[jid]["steps"] if "gh issue create" in str(s.get("run", ""))]
def strip_label(run, name):
    new, n = re.subn(r"--label[ =]\"?" + re.escape(name) + r"\"?(?: \\\n[ \t]*| )", "", run)
    assert n == 1, "label %s not removed exactly once (%d)" % (name, n)
    return new
def orphan_step(m, jid, marker): return [x for x in lab_steps(m, jid) if marker in x["run"]][0]
def m11_rung_no_action(m):
    s = orphan_step(m, RUNG, "Orphaned rung-2"); s["run"] = strip_label(s["run"], "action-required")
def m11_inn_no_priority(m):
    s = orphan_step(m, INN, "Orphaned inngest"); s["run"] = strip_label(s["run"], "priority/p2-medium")
def m11_swap_priorities(m):
    a = orphan_step(m, RUNG, "Orphaned rung-2"); a["run"] = a["run"].replace("priority/p1-high", "priority/p2-medium")
    b = orphan_step(m, INN, "Orphaned inngest"); b["run"] = b["run"].replace("priority/p2-medium", "priority/p1-high")
def m11_third_filer(m):
    jobs(m)[INN]["steps"].insert(-1, {"name": "x", "run": "gh issue create --title t --label infra-drift --body-file b"})
def m11_labels_equals_form(m):
    s = orphan_step(m, INN, "Orphaned inngest"); s["run"] = s["run"].replace("--label action-required", "--label=action-required")

# (name, checker, mutator, expect) -- expect "red" means the checker must report >= 1 violation
ROWS = [
    ("r7-loader-added",                r7, m_loader_inn,        "red"),
    ("r7-environment-added",           r7, m_env_rung,          "red"),
    ("r7-bare-name-read",              r7, m_bare_get,          "red"),
    ("r7-third-job-with-loader",       r7, m_third_loader,      "red"),
    ("r7-jobs-renamed-population-zero", r7, m_rename,           "red"),
    ("r7-env-key-names-rw-token",      r7, m_env_read,          "red"),
    ("r7-default-read-line",           r7, m_bare_line,         "red"),
    ("r7-timeout-removed",             r7, m_no_timeout,        "red"),
    ("r7-timeout-only-in-comment",     r7, m_timeout_in_comment, "red"),
    ("r7-tier-b-secret-named",         r7, m_priv,              "red"),
    ("r7-workflow-env-rw-token",       r7, m_wf_env,            "red"),
    ("r7-workflow-env-tf-var-name",    r7, m_wf_env_tf,         "red"),
    ("r7-rw-value-under-key-name",     r7, m_env_value_under_name, "red"),
    ("r7-rw-value-under-key-id",       r7, m_env_value_under_id, "red"),
    ("r7-third-lister-other-suffix",   r7, m_third_lister,      "red"),
    ("r7-loader-in-non-tier-b-job",    r7, m_loader_elsewhere,  "red"),
    ("r7-environment-in-non-tier-b-job", r7, m_env_elsewhere,   "red"),
    ("r7-job-level-uses-and-secrets",  r7, m_job_uses,          "red"),
    ("r7-job-level-env",               r7, m_job_env,           "red"),
    ("r7-wrapper-action-step",         r7, m_wrapper_action,    "red"),
    ("r7-loader-by-absolute-path",     r7, m_loader_absolute,   "red"),
    ("r7-main-only-guard-removed",     r7, m_no_main_if,        "red"),
    ("r7-main-only-guard-widened",     r7, m_wide_main_if,      "red"),
    ("r7-doppler-run",                 r7, m_doppler_run,       "red"),
    ("r7-doppler-secrets-download",    r7, m_doppler_download,  "red"),
    ("r7-install-sha-zeroed",          r7, m_install_sha,       "red"),
    ("r7-install-version-latest",      r7, m_install_version,   "red"),
    ("r7-install-checksum-dropped",    r7, m_install_unchecked, "red"),
    ("r7-install-step-deleted",        r7, m_install_deleted,   "red"),
    ("r7-doppler-token-swapped",       r7, m_dtoken_other,      "red"),
    ("r7-doppler-token-unbound",       r7, m_dtoken_removed,    "red"),
    ("r7-job-cap-below-step-bounds",   r7, m_cap_low,           "red"),
    ("r7-sweep-step-unbounded",        r7, m_sweep_no_timeout,  "red"),
    ("r7-must-pass-filer-timeout-changed", r7, m_filer_timeout_changed, "clean"),
    ("r7-secret-outside-the-allowed-set", r7, m_secret_extra,      "red"),
    ("r7-loader-by-other-path-elsewhere", r7, m_loader_other_path,  "red"),
    ("r7-doppler-other-project",       r7, m_doppler_other_project, "red"),
    ("r7-doppler-continued-line",      r7, m_doppler_continued,     "red"),
    ("r7-install-checksum-neutralised", r7, m_install_extra,        "red"),
    ("r7-step-without-timeout",        r7, m_step_unbounded,        "red"),
    ("r7-strict-mode-dropped",         r7, m_no_strict_mode,        "red"),
    ("r7-sweep-step-gated-by-if",      r7, m_sweep_if,              "red"),
    ("r7-orphan-filer-gate-fires-on-unset", r7, m_filer_gate_unset, "red"),
    ("r8-email-deleted",               r8, m_no_email_inn,      "red"),
    ("r8-email-not-last-step",         r8, m_email_not_last,    "red"),
    ("r8-if-success",                  r8, m_if_success,        "red"),
    ("r8-if-always",                   r8, m_if_always,         "red"),
    ("r8-if-always-and-failure",       r8, m_if_always_failure, "red"),
    ("r8-if-negated",                  r8, m_if_not_failure,    "red"),
    ("r8-if-and-false",                r8, m_if_and_false,      "red"),
    ("r8-continue-on-error-removed",   r8, m_no_coe,            "red"),
    ("r8-email-timeout-removed",       r8, m_no_email_timeout,  "red"),
    ("r8-email-timeout-huge",          r8, m_email_timeout_huge, "red"),
    ("r8-email-key-blank",             r8, m_email_key_blank,   "red"),
    ("r8-email-key-other-secret",      r8, m_email_key_other,   "red"),
    ("r8-email-before-sweep",          r8, m_email_first,       "red"),
    ("r8-sweep-step-continue-on-error", r8, m_sweep_coe,        "red"),
    ("r8-job-continue-on-error",       r8, m_job_coe,           "red"),
    ("r8-third-job-without-email",     r8, m_third_noemail,     "red"),
    ("r8-other-action",                r8, m_other_action,      "red"),
    ("r8-must-pass-email-body-reworded", r8, m_email_body_reworded, "clean"),
    ("r10-sweep-dropped-from-needs",   r10, m10_drop_need,        "red"),
    ("r10-third-sweep-not-in-needs",   r10, m10_third_sweep,      "red"),
    ("r10-always-removed",             r10, m10_no_always,        "red"),
    ("r10-status-omits-one-sweep",     r10, m10_status_one_sided, "red"),
    ("r10-slug-changed",               r10, m10_slug,             "red"),
    ("r10-main-only-guard-removed",    r10, m10_no_main,          "red"),
    ("r10-hetzner-host-named",         r10, m10_hetzner_host,     "red"),
    ("r10-read-only-token-named",      r10, m10_read_token_name,  "red"),
    ("r10-population-zero",            r10, m10_no_jobs,          "red"),
    ("r10-and-or-swapped",             r10, m10_swap_ops,         "red"),
    ("r10-compared-with-not-equal",    r10, m10_neq,              "red"),
    ("r10-checkout-after-heartbeat",   r10, m10_checkout_late,    "red"),
    ("r10-permissions-removed",        r10, m10_no_permissions,   "red"),
    ("r10-permissions-widened",        r10, m10_wide_permissions, "red"),
    ("r10-email-step-removed",         r10, m10_no_email,         "red"),
    ("r10-email-without-always",       r10, m10_email_no_always,  "red"),
    ("r10-email-covers-one-sweep",     r10, m10_email_one_sweep,  "red"),
    ("r10-email-fires-on-success",     r10, m10_email_always_on,  "red"),
    ("r10-doppler-token-named",        r10, m10_doppler,          "red"),
    ("r10-unlisted-secret",            r10, m10_other_secret,     "red"),
    ("r10-job-outputs-declared",       r10, m10_outputs,          "red"),
    ("r10-second-checkin-same-slug",   r10, m10_second_checkin,   "red"),
    ("r10-heartbeat-if-failure",       r10, m10_hb_if_failure,  "red"),
    ("r10-heartbeat-if-never",         r10, m10_hb_if_never,    "red"),
    ("r10-heartbeat-if-removed",       r10, m10_hb_if_removed,  "red"),
    ("r10-heartbeat-key-removed",      r10, m10_hb_key_removed, "red"),
    ("r10-email-subject-removed",      r10, m10_email_subject_removed, "red"),
    ("r10-email-subject-empty",        r10, m10_email_subject_empty, "red"),
    ("r10-job-timeout-removed",        r10, m10_job_timeout_removed, "red"),
    ("r10-job-timeout-huge",           r10, m10_job_timeout_huge, "red"),
    ("r10-job-if-not-cancelled",       r10, m10_if_not_cancelled, "red"),
    ("r10-job-if-not-failure",         r10, m10_if_not_failure, "red"),
    ("r10-job-if-quoted-always",       r10, m10_if_quoted_always, "red"),
    ("r10-job-if-ref-neq-feature",     r10, m10_if_ref_neq_feature, "red"),
    ("r10-sweep-subject-static",       r10, m10_sweep_subject_static, "red"),
    ("r10-sweep-subject-inverted",     r10, m10_sweep_subject_inverted, "red"),
    ("r10-sweep-subject-wrong-output", r10, m10_sweep_subject_reason, "red"),
    ("r10-sweep-body-identity-dropped", r10, m10_sweep_body_identity_removed, "red"),
    ("r10-agg-if-or-release-branch",  r10, m10_agg_if_release, "red"),
    ("r10-agg-if-or-pr-merge-ref",     r10, m10_agg_if_prmerge, "red"),
    ("r10-slug-other-monitor",         r10, m10_slug_other_monitor, "red"),
    ("r10-agg-subject-results-swapped", r10, m10_agg_subject_swapped, "red"),
    ("r10-agg-subject-drops-results",  r10, m10_agg_subject_no_results, "red"),
    ("r10-sweep-body-identity-fallback-removed", r10, m10_sweep_body_fb_removed, "red"),
    ("r10-sweep-body-identity-fallback-wrong-word", r10, m10_sweep_body_fb_wrong, "red"),
    ("r10-sweep-body-http-fallback-removed", r10, m10_sweep_body_http_fb_removed, "red"),
    ("r10-sweep-body-401-403-sentence-removed", r10, m10_sweep_body_401_removed, "red"),
    ("r10-sweep-body-404-sentence-removed", r10, m10_sweep_body_404_removed, "red"),
    ("r10-sweep-body-other-answer-sentence-removed", r10, m10_sweep_body_other_removed, "red"),
    ("r10-must-pass-aggregator-renamed", r10, m10_renamed,        "clean"),
    ("r10-must-pass-email-body-reworded", r10, m10_email_body_reworded, "clean"),
    ("r10-must-pass-heartbeat-timeout-changed", r10, m10_hb_timeout, "clean"),
    ("r11-rung2-filer-lacks-action-required", r11, m11_rung_no_action, "red"),
    ("r11-inngest-filer-lacks-priority", r11, m11_inn_no_priority, "red"),
    ("r11-priorities-swapped",         r11, m11_swap_priorities,  "red"),
    ("r11-third-filer-without-labels", r11, m11_third_filer,      "red"),
    ("r11-must-pass-label-equals-form", r11, m11_labels_equals_form, "clean"),
]

if __name__ == "__main__":
    mode, path = sys.argv[1], sys.argv[2]
    wf = yaml.load(open(path), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
    TF_TEXT = open(os.environ["R10_TF"]).read() if os.environ.get("R10_TF") else ""
    if mode in ("r7", "r8", "r10", "r11"):
        v = {"r7": r7, "r8": r8, "r10": r10, "r11": r11}[mode](wf)
        print("population=%d" % len(sweeps(wf)))
        for x in v:
            print("violation\t%s" % x)
    else:
        res = []
        for name, chk, mut, expect in ROWS:
            m = copy.deepcopy(wf)
            try:
                mut(m)
            except Exception as e:
                print("FAIL\t%s\tmutation could not be applied: %s %s" % (name, type(e).__name__, e)); res.append(False); continue
            if m == wf:
                print("FAIL\t%s\tthe mutation did not change the workflow" % name); res.append(False); continue
            v = chk(m)
            ok = bool(v) if expect == "red" else not v
            print("%s\t%s\t%s" % ("PASS" if ok else "FAIL", name,
                  ("flagged: " + v[0]) if (ok and expect == "red") else "legitimate variant is not flagged" if ok else "wrong verdict (expect %s, got %s)" % (expect, v[:2] or "no violation")))
            res.append(ok)
        print("RESULT\t%d\t%d" % (len(res), len([r for r in res if not r])))
PYD
)

echo "R7: no orphan-sweep job can reach the read/write Hetzner credential (workflow scope, loader/environment population, closed job shape, pinned install, bounds)"
_r7=$(python3 -c "$SWEEP_PY" r7 "$WF") || { echo "FATAL: the R7 scan crashed" >&2; exit 2; }
_r7_pop=$(sed -n 's/^population=//p' <<<"$_r7")
_r7_bad=$(grep -c '^violation' <<<"$_r7") || _r7_bad=0
if [[ "$_r7_pop" =~ ^[0-9]+$ ]] && (( _r7_pop >= 2 )) && [[ "$_r7_bad" == "0" ]]; then
  pass "R7 ${_r7_pop} orphan-sweep jobs, none can reach the read/write credential, each has the closed shape, the pinned install and the bounded read"
else
  fail "R7 (${_r7_pop:-?} jobs, ${_r7_bad} violation(s)): $(grep '^violation' <<<"$_r7" | cut -f2 | tr '\n' ';')"
fi

echo "R8: each orphan-sweep job emails on failure (exactly failure(), after the sweep, non-blocking, bounded, keyed) and its sweep step cannot turn the job green"
_r8=$(python3 -c "$SWEEP_PY" r8 "$WF") || { echo "FATAL: the R8 scan crashed" >&2; exit 2; }
_r8_bad=$(grep -c '^violation' <<<"$_r8") || _r8_bad=0
if [[ "$_r8_bad" == "0" ]]; then
  pass "R8 every orphan-sweep job has a failure()-gated, bounded, keyed, non-blocking email step placed after a fail-propagating sweep step"
else
  fail "R8 ${_r8_bad} violation(s): $(grep '^violation' <<<"$_r8" | cut -f2 | tr '\n' ';')"
fi

echo "R10: one aggregator covers every orphan-sweep job (needs, if, status, email, permissions, secrets, destination slug)"
_r10=$(python3 -c "$SWEEP_PY" r10 "$WF") || { echo "FATAL: the R10 scan crashed" >&2; exit 2; }
_r10_bad=$(grep -c '^violation' <<<"$_r10") || _r10_bad=0
_r10_pop=$(sed -n 's/^population=//p' <<<"$_r10")
if [[ "$_r10_pop" =~ ^[0-9]+$ ]] && (( _r10_pop >= 2 )) && [[ "$_r10_bad" == "0" ]]; then
  pass "R10 the aggregator covers all ${_r10_pop} orphan-sweep jobs: ok only when every sweep job succeeded, emails on every other result, reads contents only, names no Hetzner or Doppler credential, posts to a monitor declared in cron-monitors.tf or a registered pruned slug"
else
  fail "R10 (${_r10_pop:-?} jobs, ${_r10_bad} violation(s)): $(grep '^violation' <<<"$_r10" | cut -f2 | tr '\n' ';')"
fi

echo "R11: every orphan-sweep issue filer carries infra-drift, action-required and the ruled priority label"
_r11=$(python3 -c "$SWEEP_PY" r11 "$WF") || { echo "FATAL: the R11 scan crashed" >&2; exit 2; }
_r11_bad=$(grep -c '^violation' <<<"$_r11") || _r11_bad=0
if [[ "$_r11_bad" == "0" ]]; then
  pass "R11 both orphan filers carry infra-drift, action-required and their ruled priority (p1 rung-2, p2 inngest)"
else
  fail "R11 ${_r11_bad} violation(s): $(grep '^violation' <<<"$_r11" | cut -f2 | tr '\n' ';')"
fi

# The floor is the table's CURRENT size, so a removed row is visible in the diff that removes it.
# 61 -> 91 with R10 (22 red rows and 3 must-pass rows) and R11 (4 red rows and 1 must-pass row): 30 added.
# 91 -> 108 with the review round's 17 R10 mutation rows (all red), then 108 -> 122 with the fix-round's 14 (aggregator `if` pinned exactly,
# slug pinned, subject order, TF monitor values, the sweep email's identity fallbacks and its 401/403 sentence).
R78_MIN=118  # 122 - 4: the destroyed scheduled_orphan_sweeps tf-mutation rows retired (#6590 PR-B)
echo "R7/R8: mutation rows — every spelling that re-opens the read/write credential or drops the failure email is RED, legitimate variants GREEN"
R78_OUT=$(python3 -c "$SWEEP_PY" mutate "$WF") || { echo "FATAL: the R7/R8 mutation runner crashed" >&2; exit 2; }
r78_line() { if [[ "$1" == "PASS" ]]; then pass "R78/$2: $3"; else fail "R78/$2: $3"; fi; }
_r78n=0; _r78res=""
while IFS=$'\t' read -r _verdict _row _msg; do
  if [[ "$_verdict" == "RESULT" ]]; then _r78res="$_row/$_msg"; continue; fi
  _r78n=$((_r78n + 1))
  r78_line "$_verdict" "$_row" "$_msg"
done <<<"$R78_OUT"
[[ -n "$_r78res" ]] || { echo "FATAL: the R7/R8 mutation runner printed no RESULT line" >&2; exit 2; }
(( _r78n >= R78_MIN )) || { echo "FATAL: the R7/R8 mutation runner produced only ${_r78n} verdict lines" >&2; exit 2; }
[[ "$_r78res" == "${_r78n}/"* ]] || { echo "FATAL: the runner reports ${_r78res} rows but ${_r78n} verdict lines were judged" >&2; exit 2; }

# ---------------------------------------------------------------------------
# R9 -- the converted `sweep` steps BEHAVE as prescribed. R7/R8 pin the workflow's shape; this runs each job's
# real `run:` body (extracted with PyYAML, never a copy) under the runner's shell with a PATH-shimmed `doppler` and
# `curl`, and judges what each arm DECIDES: a clean listing, an absent token, a timed-out read, a shape-invalid
# token (no request may leave), and a found orphan. The `doppler` shim records its argv so the read-only name,
# project and config are asserted on the call actually made. Two mutation rows prove the case judge can fail.
# ---------------------------------------------------------------------------
R9_DIR="$TMP/r9"
mkdir -p "$R9_DIR/bin"
python3 - "$WF" "$R9_DIR" <<'PYD'
import sys, yaml, os
wf = yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
for job in ("rung2-rehearsal-orphan-sweep", "inngest-rehearsal-orphan-sweep"):
    st = next(s for s in wf["jobs"][job]["steps"] if s.get("id") == "sweep")
    open(os.path.join(sys.argv[2], job + ".sh"), "w").write(st["run"])
PYD
cat > "$R9_DIR/bin/doppler" <<'SHIM'
#!/usr/bin/env bash
echo "doppler $*" >> "$R9_CALLS"
case "$1 $2" in
  "secrets get")
    # the reviewed argv, exactly: any other spelling is refused so a drifted read cannot be judged against a lenient shim
    [[ "$*" == "secrets get HCLOUD_TOKEN_READONLY --plain --project soleur --config prd_terraform" ]] || { echo "BADARGV doppler $*" >> "$R9_CALLS"; exit 64; }
    case "$R9_MODE" in
      empty) exit 0 ;;
      unauth) exit 1 ;;
      trailws) printf 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA  \r\n' ;;
      timeout) exit 124 ;;
      killed) exit 137 ;;
      badshape) printf 'abc def\n' ;;
      *) printf 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\n' ;;
    esac ;;
  "configs list")
    [[ "$*" == "configs list -p soleur --json" ]] || { echo "BADARGV doppler $*" >> "$R9_CALLS"; exit 64; }
    printf '[{"name":"c1"},{"name":"c2"},{"name":"c3"},{"name":"c4"},{"name":"c5"},{"name":"c6"},{"name":"c7"},{"name":"c8"},{"name":"c9"},{"name":"c10"},{"name":"c11"},{"name":"c12"},{"name":"c13"}]\n' ;;
esac
SHIM
cat > "$R9_DIR/bin/curl" <<'SHIM'
#!/usr/bin/env bash
# stands in for curl: the stdin config is recorded, and -f is honoured (an HTTP error exits 22 only when -f was passed);
# -o and -w are honoured for the project-identity request, whose answer is chosen by R9_ANCHOR
cfg=""; [[ -t 0 ]] || cfg="$(cat)"   # a mutant that drops the stdin config must not hang on a terminal
echo "curl $*" >> "$R9_CALLS"
printf '%s\n' "$cfg" >> "$R9_CALLS.stdin"
has_f=0; out_file=""; wfmt=""; url=""; prev=""
for a in "$@"; do
  [[ "$a" =~ ^-[A-Za-z]*f[A-Za-z]*$ ]] && has_f=1
  [[ "$prev" == "-o" ]] && out_file="$a"
  [[ "$prev" == "-w" ]] && wfmt="$a"
  [[ "$a" == https://* ]] && url="$a"
  prev="$a"
done
if [[ "$url" == https://api.hetzner.cloud/v1/volumes/106903269 ]]; then
  [[ -z "$wfmt" || "$wfmt" == '%{http_code}' ]] || { echo "BADARGV curl -w $wfmt" >> "$R9_CALLS"; exit 64; }
  nth=$(grep -c ' https://api.hetzner.cloud/v1/volumes/106903269' "$R9_CALLS")
  code=200; body='{"volume":{"id":106903269,"name":"CANARY-9f3a"}}'
  case "${R9_ANCHOR:-proven}" in
    proven) ;;
    extra) body='{"volume":{"id":106903269,"name":"CANARY-9f3a","labels":{"a":"b"}},"unknown":true}' ;;
    other_id) body='{"volume":{"id":1,"name":"CANARY-9f3a"}}' ;;
    notfound) code=404; body='{"error":{"code":"not_found","message":"CANARY-9f3a"}}' ;;
    unauth) code=401; body='{"error":{"code":"unauthorized","message":"CANARY-9f3a"}}' ;;
    forbidden) code=403; body='{"error":{"code":"forbidden","message":"CANARY-9f3a"}}' ;;
    badbody) body='CANARY-9f3a is not json' ;;
    e503) code=503; body='{"error":{"message":"CANARY-9f3a"}}' ;;
    e503_then_ok) if (( nth == 1 )); then code=503; body='{"error":{"message":"CANARY-9f3a"}}'; fi ;;
    e429_then_ok) if (( nth == 1 )); then code=429; body='{"error":{"code":"rate_limit_exceeded","message":"CANARY-9f3a"}}'; fi ;;
    other_id_hi) body='{"volume":{"id":106903270,"name":"CANARY-9f3a"}}' ;;
    other_id_lo) body='{"volume":{"id":106903268,"name":"CANARY-9f3a"}}' ;;
    nested_id) body='{"volume":{"id":1,"meta":{"id":106903269},"name":"CANARY-9f3a"}}' ;;
    null_volume) body='{"volume":null,"note":"CANARY-9f3a"}' ;;
    empty_object) body='{}' ;;
    string_id) body='{"volume":{"id":"106903269","name":"CANARY-9f3a"}}' ;;
    wrong_key) body='{"data":{"volume":{"id":106903269,"name":"CANARY-9f3a"}}}' ;;
    e500_then_ok) if (( nth == 1 )); then code=500; body='{"error":{"message":"CANARY-9f3a"}}'; fi ;;
    e502_then_ok) if (( nth == 1 )); then code=502; body='{"error":{"message":"CANARY-9f3a"}}'; fi ;;
    e504_then_ok) if (( nth == 1 )); then code=504; body='{"error":{"message":"CANARY-9f3a"}}'; fi ;;
    e500) code=500; body='{"error":{"message":"CANARY-9f3a"}}' ;;
    e400) code=400; body='{"error":{"code":"invalid_input","message":"CANARY-9f3a"}}' ;;
    transport) printf '000'; exit 7 ;;
  esac
  [[ -n "$out_file" ]] && printf '%s' "$body" > "$out_file"
  if (( has_f )) && (( code >= 400 )); then exit 22; fi
  [[ -n "$wfmt" ]] && printf '%s' "$code"
  exit 0
fi
if [[ "$R9_MODE" == apifail ]]; then
  if (( has_f )); then exit 22; fi
  printf '{"message":"unauthorized"}'
elif [[ "$R9_MODE" == paginated ]]; then
  printf '{"servers":[],"volumes":[],"ssh_keys":[],"firewalls":[],"meta":{"pagination":{"next_page":2}}}'
elif [[ "$R9_MODE" == orphan ]]; then
  printf '{"servers":[{"name":"soleur-rehearsal-x","id":1}],"volumes":[],"ssh_keys":[],"firewalls":[],"meta":{"pagination":{"next_page":null}}}'
else
  printf '{"servers":[],"volumes":[],"ssh_keys":[],"firewalls":[],"meta":{"pagination":{"next_page":null}}}'
fi
SHIM
# the 5 s retry sleep stays out of the run; the call is recorded so a case can see it was taken
cat > "$R9_DIR/bin/sleep" <<'SHIM'
#!/usr/bin/env bash
echo "sleep $*" >> "$R9_CALLS"
SHIM
chmod +x "$R9_DIR/bin/doppler" "$R9_DIR/bin/curl" "$R9_DIR/bin/sleep"

# r9_case <script> <mode>: prints OK or BAD:<reason>; one fresh run directory per call
r9_case() {
  local script="$1" mode="$2" d rc out calls gho
  d=$(mktemp -d "$R9_DIR/run.XXXXXX") || { echo "BAD:no run dir"; return; }
  calls="$d/calls"; gho="$d/gho"; : > "$calls"; : > "$gho"
  out=$(env -i PATH="$R9_DIR/bin:/usr/bin:/bin" HOME="$d" GITHUB_WORKSPACE="$REPO_ROOT" GITHUB_OUTPUT="$gho" \
          RUNNER_TEMP="$d" DOPPLER_TOKEN=x R9_CALLS="$calls" R9_MODE="$mode" R9_ANCHOR="${4:-proven}" \
          REHEARSAL_PREFIX=soleur-rehearsal- RUNG2_CONFIGS_FLOOR=13 \
          bash --noprofile --norc -e "$script" 2>&1)
  rc=$?
  local ncurl; ncurl=$(grep -c '^curl ' "$calls") || ncurl=0
  case "$mode" in
    clean)
      [[ "$rc" == 0 ]] || { echo "BAD:clean listing rc=$rc"; return; }
      grep -q '^orphans=0$' "$gho" || { echo "BAD:no orphans=0 output"; return; }
      grep -qxF 'doppler secrets get HCLOUD_TOKEN_READONLY --plain --project soleur --config prd_terraform' "$calls" || { echo "BAD:the read-only secret was not read with the pinned project and config"; return; }
      grep -qE 'secrets get HCLOUD_TOKEN( |$)' "$calls" && { echo "BAD:the bare read/write name was read"; return; }
      grep -q '^::add-mask::AAAA' <<<"$out" || { echo "BAD:the token was not masked"; return; }
      (( ncurl >= 4 )) || { echo "BAD:only $ncurl listing calls"; return; }
      grep -q '^BADARGV' "$calls" && { echo "BAD:a doppler call used an unreviewed argv"; return; }
      local nbound; nbound=$(grep '^curl ' "$calls" | grep -c -- '--max-time 30') || nbound=0
      (( nbound == ncurl )) || { echo "BAD:$((ncurl - nbound)) of $ncurl requests carry no --max-time 30"; return; }
      local nlist; nlist=$(grep '^curl ' "$calls" | grep -vc 'v1/volumes/106903269') || nlist=0
      local nf; nf=$(grep '^curl ' "$calls" | grep -v 'v1/volumes/106903269' | grep -cE -- '(^| )-[A-Za-z]*f[A-Za-z]*( |$)') || nf=0
      (( nf == nlist )) || { echo "BAD:$((nlist - nf)) of $nlist listing requests lack -f"; return; }
      local nanc; nanc=$(grep '^curl ' "$calls" | grep -c 'v1/volumes/106903269') || nanc=0
      (( nanc == 1 )) || { echo "BAD:$nanc project-identity requests, want exactly 1"; return; }
      local anc_req; anc_req=$(grep '^curl ' "$calls" | grep 'v1/volumes/106903269') || anc_req=""
      grep -qE -- '(^| )-[A-Za-z]*f[A-Za-z]*( |$)' <<<"$anc_req" && { echo "BAD:the project-identity request carries -f, so its HTTP code could not be read"; return; }
      grep -q -- '--max-time 30' <<<"$anc_req" || { echo "BAD:the project-identity request is unbounded"; return; }
      grep -q '^identity=proven$' "$gho" || { echo "BAD:no identity=proven output"; return; }
      local ntok; ntok=$(grep -c 'AAAAAAAA' "$calls.stdin") || ntok=0
      (( ntok == ncurl )) || { echo "BAD:the token reached curl's stdin config on $ntok of $ncurl requests"; return; }
      grep '^curl ' "$calls" | grep -c 'AAAAAAAA' >/dev/null && { echo "BAD:the token is on a curl argv line"; return; } ;;
    trailws)
      [[ "$rc" == 0 ]] || { echo "BAD:a token with trailing whitespace rc=$rc"; return; }
      grep -qE '^::add-mask::A+$' <<<"$out" || { echo "BAD:the trimmed token was not the masked value"; return; }
      grep -qE '^::add-mask::A+[[:space:]]' <<<"$out" && { echo "BAD:a mask line carries trailing whitespace the sent value lacks"; return; }
      grep -q 'AAAAAAAA' "$calls.stdin" || { echo "BAD:the token did not reach curl"; return; } ;;
    unauth)
      [[ "$rc" != 0 ]] || { echo "BAD:a rejected secret read exited 0"; return; }
      grep -q 'secret-store exit status 1' <<<"$out" || { echo "BAD:the no-token error does not carry exit status 1"; return; }
      (( ncurl == 0 )) || { echo "BAD:a request left with no token"; return; } ;;
    paginated)
      [[ "$rc" != 0 ]] || { echo "BAD:a truncated listing exited 0"; return; }
      grep -q 'paginated beyond page 1' <<<"$out" || { echo "BAD:no named pagination error"; return; } ;;
    empty)
      [[ "$rc" != 0 ]] || { echo "BAD:empty token exited 0"; return; }
      grep -q 'orphan_sweep_no_token' <<<"$out" || { echo "BAD:no named no-token error"; return; }
      grep -q 'secret-store exit status 0' <<<"$out" || { echo "BAD:the no-token error does not carry the secret-store exit status"; return; }
      (( ncurl == 0 )) || { echo "BAD:a request left with no token"; return; } ;;
    timeout|killed)
      [[ "$rc" != 0 ]] || { echo "BAD:timed-out read exited 0"; return; }
      grep -q 'orphan_sweep_doppler_timeout' <<<"$out" || { echo "BAD:no named timeout error"; return; }
      (( ncurl == 0 )) || { echo "BAD:a request left after a timed-out read"; return; } ;;
    badshape)
      [[ "$rc" != 0 ]] || { echo "BAD:shape-invalid token exited 0"; return; }
      (( ncurl == 0 )) || { echo "BAD:a request left with a shape-invalid token"; return; }
      # the runner consumes ::add-mask:: directives (the masking itself), so only the visible log is judged
      local visible; visible=$(grep -v '^::add-mask::' <<<"$out" || true)
      grep -q 'abc def' <<<"$visible" && { echo "BAD:the shape-invalid value was printed"; return; }
      # a token the library refuses must stop at the shape check: the project-identity proof must not run on it, and an unusable
      # token must not be reported as an unreachable Hetzner
      grep -q 'project_identity' <<<"$visible" && { echo "BAD:a shape-invalid token reached the project-identity proof"; return; }
      grep -q '^identity=' "$gho" && { echo "BAD:an identity verdict was published for a shape-invalid token"; return; } ;;
    apifail)
      [[ "$rc" != 0 ]] || { echo "BAD:a rejected Hetzner listing exited 0"; return; }
      grep -q 'could not list Hetzner' <<<"$out" || { echo "BAD:no named listing-failure error"; return; }
      grep -q '^orphans=0$' "$gho" && { echo "BAD:a clean orphans=0 was published after a failed listing"; return; } ;;
    orphan)
      [[ "$rc" == 0 ]] || { echo "BAD:orphan listing rc=$rc"; return; }
      grep -qE '^orphans=[1-9]' "$gho" || { echo "BAD:an orphan was not counted"; return; } ;;
  esac
  echo OK
}

echo "R9: each converted sweep step decides correctly (clean, absent token, timed-out or killed read, shape-invalid token, rejected listing, found orphan)"
_r9_ok=1
_R9_SEEN=()
for _job in rung2-rehearsal-orphan-sweep inngest-rehearsal-orphan-sweep; do
  for _mode in clean empty unauth trailws timeout killed badshape apifail paginated orphan; do
    _R9_SEEN+=("beh $_job $_mode")
    _v=$(r9_case "$R9_DIR/$_job.sh" "$_mode")
    if [[ "$_v" == OK ]]; then pass "R9/$_job/$_mode"; else fail "R9/$_job/$_mode: ${_v#BAD:}"; _r9_ok=0; fi
  done
done

# the case judge must be able to fail: remove the named no-token error, then the shape check, from a copy
sed 's/orphan_sweep_no_token/renamed_error/' "$R9_DIR/rung2-rehearsal-orphan-sweep.sh" > "$R9_DIR/mut-notoken.sh"
sed 's/if ! bc_ok_var TOKEN; then/if false; then/' "$R9_DIR/inngest-rehearsal-orphan-sweep.sh" > "$R9_DIR/mut-noshape.sh"
cmp -s "$R9_DIR/mut-notoken.sh" "$R9_DIR/rung2-rehearsal-orphan-sweep.sh" && fail "R9/mutation: the no-token mutation did not change the script"
cmp -s "$R9_DIR/mut-noshape.sh" "$R9_DIR/inngest-rehearsal-orphan-sweep.sh" && fail "R9/mutation: the shape-check mutation did not change the script"
_v=$(r9_case "$R9_DIR/mut-notoken.sh" empty)
if [[ "$_v" == BAD:* ]]; then pass "R9/mutation: a script without the named no-token error fails the empty-token case"; else fail "R9/mutation: the empty-token case passed over a script with its named error removed"; fi
_v=$(r9_case "$R9_DIR/mut-noshape.sh" badshape)
if [[ "$_v" == BAD:* ]]; then pass "R9/mutation: a script without the shape check fails the shape-invalid case"; else fail "R9/mutation: the shape-invalid case passed over a script with its shape check removed"; fi

# ---------------------------------------------------------------------------
# R9 (project identity): the listing is CLEAN in every case below, so any red verdict comes from the proof alone. Each failing
# case asserts the exact named slug, the published identity / identity_reason / identity_http, ZERO listing requests after the
# proof, the exact number of identity requests (the retry budget), and that a canary planted in every shim body appears in no
# stdout, stderr or $GITHUB_OUTPUT and that the temp body file is gone.
# ---------------------------------------------------------------------------
# r9_anchor_case <script> <anchor> <want state:reason:http> <identity requests expected>: prints OK or BAD:<reason>
r9_anchor_case() {
  local script="$1" anchor="$2" want="$3" want_n="$4" d rc out calls gho nanc nlist nsleep nsleep5 state reason http
  IFS=: read -r state reason http <<<"$want"
  d=$(mktemp -d "$R9_DIR/run.XXXXXX") || { echo "BAD:no run dir"; return; }
  calls="$d/calls"; gho="$d/gho"; : > "$calls"; : > "$gho"
  out=$(env -i PATH="$R9_DIR/bin:/usr/bin:/bin" HOME="$d" GITHUB_WORKSPACE="$REPO_ROOT" GITHUB_OUTPUT="$gho" \
          RUNNER_TEMP="$d" DOPPLER_TOKEN=x R9_CALLS="$calls" R9_MODE=clean R9_ANCHOR="$anchor" \
          REHEARSAL_PREFIX=soleur-rehearsal- RUNG2_CONFIGS_FLOOR=13 \
          bash --noprofile --norc -e "$script" 2>&1)
  rc=$?
  nanc=$(grep '^curl ' "$calls" | grep -c 'v1/volumes/106903269') || nanc=0
  nlist=$(grep '^curl ' "$calls" | grep -vc 'v1/volumes/106903269') || nlist=0
  (( nanc == want_n )) || { echo "BAD:$nanc project-identity requests, want $want_n"; return; }
  # the 5 s back-off sits between attempts only: one `sleep 5` when a second attempt was made, none otherwise
  nsleep=$(grep -c '^sleep ' "$calls") || nsleep=0
  nsleep5=$(grep -c '^sleep 5$' "$calls") || nsleep5=0
  (( nsleep == want_n - 1 && nsleep5 == want_n - 1 )) || { echo "BAD:$nsleep sleep call(s) ($nsleep5 of them 'sleep 5'), want $((want_n - 1))"; return; }
  grep -q 'CANARY-9f3a' <<<"$out" && { echo "BAD:a response body reached the log"; return; }
  grep -q 'CANARY-9f3a' "$gho" && { echo "BAD:a response body reached \$GITHUB_OUTPUT"; return; }
  if compgen -G "$d/orphan-sweep-identity.*" >/dev/null; then echo "BAD:the temp body file was left behind"; return; fi
  grep -q '^BADARGV' "$calls" && { echo "BAD:a request used an unreviewed argv"; return; }
  grep -qE '^identity=(proven|unproven|unreachable)$' "$gho" || { echo "BAD:no closed-vocabulary identity output"; return; }
  grep -q "^identity=${state}$" "$gho" || { echo "BAD:identity is not ${state}"; return; }
  grep -q "^identity_reason=${reason}$" "$gho" || { echo "BAD:identity_reason is not ${reason}"; return; }
  grep -q "^identity_http=${http}$" "$gho" || { echo "BAD:identity_http is not ${http}"; return; }
  if [[ "$state" == proven ]]; then
    [[ "$rc" == 0 ]] || { echo "BAD:a proven identity ended rc=$rc"; return; }
    (( nlist >= 4 )) || { echo "BAD:only $nlist listing requests after a proven identity"; return; }
  else
    [[ "$rc" != 0 ]] || { echo "BAD:an unproven identity exited 0"; return; }
    grep -q "orphan_sweep_project_identity_${state}" <<<"$out" || { echo "BAD:no named orphan_sweep_project_identity_${state} error"; return; }
    (( nlist == 0 )) || { echo "BAD:$nlist listing request(s) ran after a failed proof"; return; }
    grep -q '^orphans=' "$gho" && { echo "BAD:a verdict was published after a failed proof"; return; }
    # the operator-facing sentence is a claim too: each cause carries its own wording and none carries another's
    local must="" mustnot=""
    case "$anchor" in
      unauth) must="Hetzner refused the token (HTTP 401)"; mustnot="volume is gone" ;;
      forbidden) must="Hetzner refused the token (HTTP 403)"; mustnot="volume is gone" ;;
      notfound) must="a 404 is not measured to tell them apart"; mustnot="refused the token" ;;
      e400) must="did not match the pinned volume or could not be read (HTTP 400, reason http)"; mustnot="volume is gone" ;;
      other_id|other_id_hi|other_id_lo|nested_id) must="did not match the pinned volume or could not be read (HTTP 200, reason id_mismatch)"; mustnot="refused the token" ;;
      badbody|null_volume|empty_object|string_id|wrong_key) must="did not match the pinned volume or could not be read (HTTP 200, reason malformed)"; mustnot="refused the token" ;;
      e503|e500|transport) must="This is not a statement about the token's project"; mustnot="refused the token" ;;
    esac
    [[ -n "$must" ]] || { echo "BAD:no wording expectation exists for the failing anchor $anchor"; return; }
    grep -qF -- "$must" <<<"$out" || { echo "BAD:the error text lacks: $must"; return; }
    if grep -qF -- "$mustnot" <<<"$out"; then echo "BAD:the error text wrongly carries: $mustnot"; return; fi
  fi
  echo OK
}

echo "R9: the project-identity proof (volume the token must see) — proven, wrong id, 404, 401, 403, malformed body, 5xx, transport, retried 429 and 503"
for _job in rung2-rehearsal-orphan-sweep inngest-rehearsal-orphan-sweep; do
  while read -r _anchor _want _n; do
    _R9_SEEN+=("id $_job $_anchor")
    _v=$(r9_anchor_case "$R9_DIR/$_job.sh" "$_anchor" "$_want" "$_n")
    if [[ "$_v" == OK ]]; then pass "R9/$_job/identity-$_anchor"; else fail "R9/$_job/identity-$_anchor: ${_v#BAD:}"; fi
  done <<'CASES'
proven proven:none:200 1
extra proven:none:200 1
e503_then_ok proven:none:200 2
e429_then_ok proven:none:200 2
other_id unproven:id_mismatch:200 1
notfound unproven:http:404 1
unauth unproven:http:401 1
forbidden unproven:http:403 1
badbody unproven:malformed:200 1
e503 unreachable:http:503 2
transport unreachable:transport:none 2
e500_then_ok proven:none:200 2
e502_then_ok proven:none:200 2
e504_then_ok proven:none:200 2
e500 unreachable:http:500 2
e400 unproven:http:400 1
other_id_hi unproven:id_mismatch:200 1
other_id_lo unproven:id_mismatch:200 1
nested_id unproven:id_mismatch:200 1
null_volume unproven:malformed:200 1
empty_object unproven:malformed:200 1
string_id unproven:malformed:200 1
wrong_key unproven:malformed:200 1
CASES
done

# the dispatch loops must name BOTH sweeps once each: a loop naming one job twice keeps the assertion count and silently skips the other
_dupn=$(printf '%s\n' "${_R9_SEEN[@]}" | sort | uniq -d | wc -l)
if (( _dupn == 0 )); then pass "R9/dispatch: no (job, case) pair ran twice"; else fail "R9/dispatch: ${_dupn} (job, case) pair(s) ran twice, so another pair did not run"; fi
for _job in rung2-rehearsal-orphan-sweep inngest-rehearsal-orphan-sweep; do
  _nb=$(printf '%s\n' "${_R9_SEEN[@]}" | grep -c "^beh $_job ") || _nb=0
  _ni=$(printf '%s\n' "${_R9_SEEN[@]}" | grep -c "^id $_job ") || _ni=0
  if (( _nb == 10 && _ni == 23 )); then pass "R9/dispatch/$_job: 10 behaviour modes and 23 identity cases ran"; else fail "R9/dispatch/$_job: ran ${_nb} behaviour modes and ${_ni} identity cases, want 10 and 23"; fi
done
if (( $(printf 'a\na\nb\n' | sort | uniq -d | wc -l) == 1 )); then pass "R9/dispatch/control: the duplicate detector sees a repeated pair"; else fail "R9/dispatch/control: the duplicate detector missed a repeated pair"; fi

# the two sweeps carry ONE proof: the blocks between the markers must be byte-identical (a fix applied to one copy only is a defect in the other)
_blk() { sed -n '/# IDENTITY-PROOF-BEGIN/,/# IDENTITY-PROOF-END/p' "$1"; }
_nb1=$(_blk "$R9_DIR/rung2-rehearsal-orphan-sweep.sh" | wc -l); _nb2=$(_blk "$R9_DIR/inngest-rehearsal-orphan-sweep.sh" | wc -l)
if (( _nb1 > 20 )) && (( _nb1 == _nb2 )) && cmp -s <(_blk "$R9_DIR/rung2-rehearsal-orphan-sweep.sh") <(_blk "$R9_DIR/inngest-rehearsal-orphan-sweep.sh"); then
  pass "R9/identity: the two sweeps carry a byte-identical project-identity proof (${_nb1} lines)"
else
  fail "R9/identity: the two project-identity proof blocks differ (${_nb1} vs ${_nb2} lines) or are missing"
fi
# the equality check must be able to fail: edit one copy by one character
sed 's/sleep 5; fi/sleep 6; fi/' "$R9_DIR/inngest-rehearsal-orphan-sweep.sh" > "$R9_DIR/mut-blockdiff.sh"
if cmp -s <(_blk "$R9_DIR/rung2-rehearsal-orphan-sweep.sh") <(_blk "$R9_DIR/mut-blockdiff.sh"); then
  fail "R9/identity/mutation: a one-character edit to one copy still compared equal"
else
  pass "R9/identity/mutation: a one-character edit to one copy is detected"
fi

# the identity judge must be able to fail: no proof at all, a wrong id accepted, and -f on the request (the code could no longer be read)
sed '/# IDENTITY-PROOF-BEGIN/,/# IDENTITY-PROOF-END/d' "$R9_DIR/rung2-rehearsal-orphan-sweep.sh" > "$R9_DIR/mut-noproof.sh"
sed 's|elif .volume.id == \$pin then "ok" else "other-id" end|else "ok" end|' "$R9_DIR/inngest-rehearsal-orphan-sweep.sh" > "$R9_DIR/mut-anyid.sh"
sed 's|-sS --max-time 30 -o "\$id_body"|-sSf --max-time 30 -o "$id_body"|' "$R9_DIR/rung2-rehearsal-orphan-sweep.sh" > "$R9_DIR/mut-dashf.sh"
cmp -s "$R9_DIR/mut-noproof.sh" "$R9_DIR/rung2-rehearsal-orphan-sweep.sh" && fail "R9/mutation: the no-proof mutation did not change the script"
cmp -s "$R9_DIR/mut-anyid.sh" "$R9_DIR/inngest-rehearsal-orphan-sweep.sh" && fail "R9/mutation: the any-id mutation did not change the script"
cmp -s "$R9_DIR/mut-dashf.sh" "$R9_DIR/rung2-rehearsal-orphan-sweep.sh" && fail "R9/mutation: the -f mutation did not change the script"
_v=$(r9_anchor_case "$R9_DIR/mut-noproof.sh" notfound unproven:http:404 1)
if [[ "$_v" == BAD:* ]]; then pass "R9/mutation: a sweep without the proof fails the 404 case (listing ran unproven)"; else fail "R9/mutation: the 404 case passed over a sweep with no project-identity proof"; fi
_v=$(r9_anchor_case "$R9_DIR/mut-anyid.sh" other_id unproven:id_mismatch:200 1)
if [[ "$_v" == BAD:* ]]; then pass "R9/mutation: a proof that accepts any id fails the wrong-id case"; else fail "R9/mutation: the wrong-id case passed over a proof that accepts any id"; fi
_v=$(r9_anchor_case "$R9_DIR/mut-dashf.sh" notfound unproven:http:404 1)
if [[ "$_v" == BAD:* ]]; then pass "R9/mutation: -f on the proof request fails the 404 case (the code is unreadable)"; else fail "R9/mutation: the 404 case passed over a proof request that carries -f"; fi

# one row per way the proof can be widened or its retry loop weakened; each runs against BOTH sweeps, because the two copies are pinned equal
# only by their shape, and each names the case that must turn red
r9_identity_mut() {   # <label> <sed expression> <anchor> <want> <n>
  local label="$1" expr="$2" anchor="$3" want="$4" n="$5" job
  for job in rung2-rehearsal-orphan-sweep inngest-rehearsal-orphan-sweep; do
    sed -e "$expr" "$R9_DIR/$job.sh" > "$R9_DIR/mut-$label-$job.sh"
    if cmp -s "$R9_DIR/mut-$label-$job.sh" "$R9_DIR/$job.sh"; then fail "R9/mutation/$label/$job: the mutation did not change the script"; continue; fi
    _v=$(r9_anchor_case "$R9_DIR/mut-$label-$job.sh" "$anchor" "$want" "$n")
    if [[ "$_v" == BAD:* ]]; then pass "R9/mutation/$label/$job: fails the $anchor case"; else fail "R9/mutation/$label/$job: the $anchor case passed over the mutant"; fi
  done
}
r9_identity_mut id-ge 's#elif .volume.id == \$pin then#elif .volume.id >= $pin then#' other_id_hi unproven:id_mismatch:200 1
r9_identity_mut id-window 's#elif .volume.id == \$pin then#elif (.volume.id - $pin) > -2 and (.volume.id - $pin) < 2 then#' other_id_lo unproven:id_mismatch:200 1
r9_identity_mut id-recursive 's#if (.volume | type) != "object" or (.volume.id | type) != "number" then "bad-body" elif .volume.id == \$pin then#if ([.. | objects | .id?] | index($pin)) != null then "ok" elif false then#' nested_id unproven:id_mismatch:200 1
r9_identity_mut type-guard 's# or (.volume.id | type) != "number"##' string_id unproven:malformed:200 1
r9_identity_mut sleep-removed 's#if (( id_attempt < 2 )); then sleep 5; fi#:#' e503_then_ok proven:none:200 2
r9_identity_mut sleep-long 's#then sleep 5; fi#then sleep 5000; fi#' e503_then_ok proven:none:200 2
r9_identity_mut sleep-trailing 's#^if (( id_fetched != 1 )); then#sleep 5\n&#' e503 unreachable:http:503 2
r9_identity_mut retry-narrowed 's#429|5??) ;;#429|503) ;;#' e500_then_ok proven:none:200 2
r9_identity_mut retry-widened 's#429|5??) ;;#429|5??|4??) ;;#' e400 unproven:http:400 1
r9_identity_mut refused-403-narrowed 's#401|403) id_cause=#401) id_cause=#' forbidden unproven:http:403 1
r9_identity_mut cause-dropped-from-error 's# \${id_cause}##' unauth unproven:http:401 1
r9_identity_mut notfound-arm-retargeted 's#404) id_cause=#999) id_cause=#' notfound unproven:http:404 1
r9_identity_mut unreachable-sentence-dropped 's# This is not a statement about the token.s project\.##' e503 unreachable:http:503 2
r9_identity_mut zero-as-status 's#\[\[ "\$id_http" == 000 \]\] \&\& id_http=""##' transport unreachable:transport:none 2

# ---------------------------------------------------------------------------
# R12 -- the labels, from a REAL run of each orphan filer step with a recording `gh` (not a grep of the text). The step is
# extracted from the workflow; its /tmp scratch path is redirected into the run directory so a sibling session is not touched.
# ---------------------------------------------------------------------------
cat > "$R9_DIR/bin/gh" <<'SHIM'
#!/usr/bin/env bash
echo "gh $*" >> "$R9_CALLS"
case "$1 $2" in
  "issue list") exit 0 ;;
esac
exit 0
SHIM
chmod +x "$R9_DIR/bin/gh"
python3 - "$WF" "$R9_DIR" <<'PYD'
import sys, yaml, os
wf = yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
for job in ("rung2-rehearsal-orphan-sweep", "inngest-rehearsal-orphan-sweep"):
    st = next(s for s in wf["jobs"][job]["steps"] if str(s.get("name", "")).startswith("File an issue for orphaned rehearsal hosts"))
    open(os.path.join(sys.argv[2], job + ".filer.sh"), "w").write(st["run"].replace("/tmp/orphan-body", "${RUNNER_TEMP}/orphan-body"))
PYD
# r12_case <script> <expected labels, space separated>: prints OK or BAD:<reason>
r12_case() {
  local script="$1" want="$2" d rc calls got l
  d=$(mktemp -d "$R9_DIR/run.XXXXXX") || { echo "BAD:no run dir"; return; }
  calls="$d/calls"; : > "$calls"
  env -i PATH="$R9_DIR/bin:/usr/bin:/bin" HOME="$d" RUNNER_TEMP="$d" R9_CALLS="$calls" GH_TOKEN=x NAMES="server: soleur-rehearsal-x" \
    SERVER_URL=https://example.invalid REPOSITORY=o/r bash --noprofile --norc -e "$script" >/dev/null 2>&1
  rc=$?
  [[ "$rc" == 0 ]] || { echo "BAD:the filer step ended rc=$rc"; return; }
  grep -q '^gh issue create ' "$calls" || { echo "BAD:no gh issue create was recorded"; return; }
  got=$(grep '^gh issue create ' "$calls" | tr ' ' '\n' | sed -n 's/^--label=//p;/^--label$/{n;p}' | tr -d '"' | sort | tr '\n' ' ')
  l=$(printf '%s\n' $want | sort | tr '\n' ' ')
  [[ "$got" == "$l" ]] || { echo "BAD:labels recorded '$got', want '$l'"; return; }
  echo OK
}
echo "R12: the labels each orphan filer sends to gh issue create (recorded from a real run)"
_v=$(r12_case "$R9_DIR/rung2-rehearsal-orphan-sweep.filer.sh" "infra-drift action-required priority/p1-high")
if [[ "$_v" == OK ]]; then pass "R12/rung2: infra-drift, action-required, priority/p1-high"; else fail "R12/rung2: ${_v#BAD:}"; fi
_v=$(r12_case "$R9_DIR/inngest-rehearsal-orphan-sweep.filer.sh" "infra-drift action-required priority/p2-medium")
if [[ "$_v" == OK ]]; then pass "R12/inngest: infra-drift, action-required, priority/p2-medium"; else fail "R12/inngest: ${_v#BAD:}"; fi
sed 's|--label action-required||' "$R9_DIR/inngest-rehearsal-orphan-sweep.filer.sh" > "$R9_DIR/mut-nolabel.sh"
cmp -s "$R9_DIR/mut-nolabel.sh" "$R9_DIR/inngest-rehearsal-orphan-sweep.filer.sh" && fail "R12/mutation: the label mutation did not change the script"
_v=$(r12_case "$R9_DIR/mut-nolabel.sh" "infra-drift action-required priority/p2-medium")
if [[ "$_v" == BAD:* ]]; then pass "R12/mutation: a filer without action-required fails the label case"; else fail "R12/mutation: the label case passed over a filer with action-required removed"; fi

# ---------------------------------------------------------------------------
# S-SSH (#10582 G1b PR-B) — Tier-B ssh-bridge token-drift step & consumer wiring
# ---------------------------------------------------------------------------
echo "S-SSH: Tier-B ssh_token_drift probes soleur-ssh-bridge/prd, fails closed on live=0/corrupt/rc=2, and wires every reporter"
SSH_DRIFT_ENV_TOK=$(step_get "id:ssh_token_drift" env.DOPPLER_TOKEN) || SSH_DRIFT_ENV_TOK=""
SSH_DRIFT_ENV_PROJ=$(step_get "id:ssh_token_drift" env.DOPPLER_PROJECT) || SSH_DRIFT_ENV_PROJ=""
SSH_DRIFT_ENV_CFG=$(step_get "id:ssh_token_drift" env.DOPPLER_CONFIG) || SSH_DRIFT_ENV_CFG=""
SSH_DRIFT_COE=$(step_get "id:ssh_token_drift" continue-on-error) || SSH_DRIFT_COE=""
SSH_DRIFT_RUN_CODE=$(strip_comments "$(step_get "id:ssh_token_drift" run)") || SSH_DRIFT_RUN_CODE=""
if [[ "$SSH_DRIFT_ENV_TOK" == '${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}' && "$SSH_DRIFT_ENV_PROJ" == "soleur-ssh-bridge" && "$SSH_DRIFT_ENV_CFG" == "prd" && "$SSH_DRIFT_COE" == "True" ]] \
   && grep -qF "unset DOPPLER_TOKEN_MAP" <<<"$SSH_DRIFT_RUN_CODE" \
   && grep -qF -- "--only CI_SSH_ACCESS_TOKEN" <<<"$SSH_DRIFT_RUN_CODE" \
   && grep -qF -- '|| rc=$?' <<<"$SSH_DRIFT_RUN_CODE"; then
  pass "S-SSH-1: ssh_token_drift pins exact soleur-ssh-bridge/prd + DOPPLER_TOKEN_SSH_BRIDGE + continue-on-error, unsets DOPPLER_TOKEN_MAP, and captures '|| rc=\$?' (comment-stripped)"
else
  fail "S-SSH-1: ssh_token_drift env/run mismatch (tok='${SSH_DRIFT_ENV_TOK}' proj='${SSH_DRIFT_ENV_PROJ}' cfg='${SSH_DRIFT_ENV_CFG}' coe='${SSH_DRIFT_COE}')"
fi

python3 - "$WF" "$TMP/ssh_stub.body" <<'PYS'
import sys, yaml
wf, out = sys.argv[1], sys.argv[2]
body = None
for job in yaml.load(open(wf), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))["jobs"].values():
    for st in job.get("steps", []) or []:
        if st.get("id") == "ssh_token_drift":
            body = st.get("run")
assert body is not None, "ssh_token_drift missing"
lines = body.split("\n")
hits = [i for i, l in enumerate(lines) if "bash scripts/check-cloudflare-token-drift.sh" in l and not l.lstrip().startswith("#")]
assert len(hits) == 1, f"expected 1 call, got {len(hits)}"
assert "|| rc=$?" in lines[hits[0]], "real ssh_token_drift invocation must carry || rc=$?"
indent = lines[hits[0]][:len(lines[hits[0]]) - len(lines[hits[0]].lstrip())]
lines[hits[0]] = indent + 'bash -c "exit ${DET_RC}" || rc=$?'
open(out, "w").write("\n".join(lines))
PYS
run_ssh_step() {
  local fix_json="$1" det_rc="$2"
  local d="$TMP/ssh_run_$$_${RANDOM}"
  mkdir -p "$d"; : > "$d/gh_out"
  [[ -n "$fix_json" ]] && printf '%s' "$fix_json" > "$d/ssh-token-drift.json"
  local rc=0
  DET_RC="$det_rc" RUNNER_TEMP="$d" GITHUB_OUTPUT="$d/gh_out" bash -eo pipefail "$TMP/ssh_stub.body" >/dev/null 2>&1 || rc=$?
  printf '%s|%s' "$rc" "$(tr '\n' ';' < "$d/gh_out")"
  rm -rf "$d"
}
_r=$(run_ssh_step '{"live":1,"dead":0,"unverifiable":0,"unverifiable_keys":[]}' 0)
if [[ "$(step_rc_of "$_r")" == "0" && "$(out_val "$_r" verdict)" == "clean" ]]; then
  pass "S-SSH-2: ssh_token_drift emits verdict=clean and rc=0 when live=1"
else
  fail "S-SSH-2: expected rc=0 clean, got '$_r'"
fi
_r=$(run_ssh_step '{"live":0,"dead":0,"unverifiable":0,"unverifiable_keys":[]}' 0)
if [[ "$(step_rc_of "$_r")" == "2" && "$(out_val "$_r" verdict)" == "unavailable" ]]; then
  pass "S-SSH-3: ssh_token_drift fails closed (rc=2, verdict=unavailable) when detector exits 0 with live=0"
else
  fail "S-SSH-3: expected rc=2 unavailable on live=0, got '$_r'"
fi
_r=$(run_ssh_step '{"live":0,"dead":1,"unverifiable":0,"unverifiable_keys":[]}' 1)
if [[ "$(step_rc_of "$_r")" == "1" && "$(out_val "$_r" verdict)" == "dead" ]]; then
  pass "S-SSH-4: ssh_token_drift emits verdict=dead and rc=1 when dead=1"
else
  fail "S-SSH-4: expected rc=1 dead, got '$_r'"
fi
_r=$(run_ssh_step '{"live":0,"dead":0,"unverifiable":1,"unverifiable_keys":[{"cause":"gate-absent"}]}' 1)
if [[ "$(step_rc_of "$_r")" == "1" && "$(out_val "$_r" verdict)" == "unverifiable" && "$(out_val "$_r" causes)" == "gate-absent" ]]; then
  pass "S-SSH-5: ssh_token_drift surfaces gate-absent cause and verdict=unverifiable"
else
  fail "S-SSH-5: expected rc=1 unverifiable gate-absent, got '$_r'"
fi
_r=$(run_ssh_step '{corrupt json' 0)
if [[ "$(step_rc_of "$_r")" == "2" && "$(out_val "$_r" verdict)" == "unavailable" ]]; then
  pass "S-SSH-5b: ssh_token_drift fails closed (rc=2, verdict=unavailable) on corrupt JSON"
else
  fail "S-SSH-5b: expected rc=2 unavailable on corrupt JSON, got '$_r'"
fi
_r=$(run_ssh_step '' 0)
if [[ "$(step_rc_of "$_r")" == "2" && "$(out_val "$_r" verdict)" == "unavailable" ]]; then
  pass "S-SSH-5c: ssh_token_drift fails closed (rc=2, verdict=unavailable) when verdict JSON is absent"
else
  fail "S-SSH-5c: expected rc=2 unavailable on absent JSON, got '$_r'"
fi
_r=$(run_ssh_step '{"live":1,"dead":0,"unverifiable":0,"unverifiable_keys":[]}' 2)
if [[ "$(step_rc_of "$_r")" == "2" && "$(out_val "$_r" verdict)" == "unavailable" ]]; then
  pass "S-SSH-5d: ssh_token_drift fails closed (rc=2, verdict=unavailable) when detector exits 2 even with live=1"
else
  fail "S-SSH-5d: expected rc=2 unavailable on det_rc=2, got '$_r'"
fi
_r=$(run_ssh_step '{"live":1,"dead":0,"unverifiable_keys":[]}' 0)
if [[ "$(step_rc_of "$_r")" == "2" && "$(out_val "$_r" verdict)" == "unavailable" ]]; then
  pass "S-SSH-5e: ssh_token_drift fails closed (rc=2, verdict=unavailable) when unverifiable field is missing"
else
  fail "S-SSH-5e: expected rc=2 unavailable on missing unverifiable field, got '$_r'"
fi

# S-SSH-5f: DEAD issue body renders Tier-B soleur-ssh-bridge/prd stale rows even if Tier-A token-drift.json is corrupt.
_dead_py=$(grep -m1 "soleur-ssh-bridge/" <<<"$(strip_comments "$DEAD_ISSUE_RUN")")
_dead_py="${_dead_py%\\}"
_dd="$TMP/ssh_dead_issue_$$"; mkdir -p "$_dd"
printf '{truncated' > "$_dd/token-drift.json"
printf '{"stale":[{"key":"CI_SSH_ACCESS_TOKEN_ID","config":"prd"}]}' > "$_dd/ssh-token-drift.json"
_dead_out=$(RUNNER_TEMP="$_dd" bash -c "$_dead_py \"\$RUNNER_TEMP/token-drift.json\" \"\$RUNNER_TEMP/ssh-token-drift.json\"" 2>/dev/null || true)
rm -rf "$_dd"
if grep -qF "CI_SSH_ACCESS_TOKEN_ID  in  soleur-ssh-bridge/prd" <<<"$_dead_out"; then
  pass "S-SSH-5f: DEAD issue filer isolates per-file JSON faults and qualifies Tier-B stale rows with soleur-ssh-bridge/"
else
  fail "S-SSH-5f: DEAD issue filer failed to quote soleur-ssh-bridge/prd over corrupt token-drift.json (got: '${_dead_out}')"
fi

_ssh_wire_ok=1
_check_if() {
  local sname="$1" needle="$2" _sif
  _sif=$(step_get "name:${sname}" if) || _sif=""
  if ! grep -qF "$needle" <<<"$_sif"; then
    _ssh_wire_ok=0
    echo "    missing exact '${needle}' in: ${sname} (got: ${_sif})"
  fi
}
_check_if "Email notification (token drift — DEAD credential)" "|| steps.ssh_token_drift.outputs.verdict == 'dead'"
_check_if "Email notification (token drift — ACCESS GATE MISSING)" "|| contains(steps.ssh_token_drift.outputs.causes, 'gate-absent')"
_check_if "Open or update an action-required issue (token drift — DEAD credential)" "|| steps.ssh_token_drift.outputs.verdict == 'dead'"
_check_if "Email notification (token drift — UNVERIFIABLE only)" "|| steps.ssh_token_drift.outputs.verdict == 'unverifiable'"
_check_if "Email notification (token drift — detector could not run)" "|| steps.ssh_token_drift.outputs.verdict == 'unavailable'"
_check_if "Enforce token-drift result" "|| steps.ssh_token_drift.outcome == 'failure'"
_sentry_st=$(step_get "name:Sentry check-in (final)" with.status) || _sentry_st=""
if ! grep -qF "matrix.directory != 'apps/web-platform/infra' || (steps.ssh_token_drift.outputs.verdict != 'unavailable' && steps.ssh_token_drift.outputs.verdict != '')" <<<"$_sentry_st"; then
  _ssh_wire_ok=0
  echo "    missing matrix-scoped ssh_token_drift clause in Sentry check-in"
fi
if ! grep -qF 'SSH_TOKEN_DRIFT_OUTCOME' <<<"$(strip_comments "$ENFORCE_RUN")" \
   || ! grep -qF 'SSH_VERDICT' <<<"$(strip_comments "$ENFORCE_RUN")"; then
  _ssh_wire_ok=0
  echo "    Enforce token-drift result run: body does not branch on SSH_TOKEN_DRIFT_OUTCOME / SSH_VERDICT"
fi
if [[ "$_ssh_wire_ok" == "1" ]]; then
  pass "S-SSH-6: all 6 token-drift reporters + Enforce run body + matrix-scoped Sentry check-in wire steps.ssh_token_drift"
else
  fail "S-SSH-6: at least one downstream reporter is missing exact steps.ssh_token_drift wiring"
fi

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed, $FAIL failed ==="
# ANTI-VACUITY FLOOR. Deleting every assertion call yields "0/0 passed" and exit 0,
# which test-all.sh (reading only the exit code) cannot distinguish from success.
# A FLOOR, not equality: adding a case must not require editing this line.
#
# SET AT THE CURRENT COUNT, not below it. At 20 against 22 running there were two free
# slots — measured: deleting the T15 AND T16 blocks, i.e. that PR's only in-run
# deliverable, reported "20/20 passed" and exit 0. A floor with slack licenses the
# deletion of exactly the assertions under review. Raise it when adding a case; that edit
# is the point, because it is what makes a REMOVAL visible in the diff.
#
# Raised 57 -> 60 with #7234's F5 (the for_each list IS the inventory) and C-a
# (`config = each.key`, never a literal), then 60 -> 61 with F4b (the inventory's name set
# never shrinks), then 61 -> 163 with R1-R5 (no step prints or runs a Hetzner write or Doppler
# destroy, #9927 item 8c: 5 assertions + 97 mutation-runner verdicts), then 163 -> 168 with R3b (the sole-copy-protection-check
# job's units are in the scanned population) and its 4 injected-step mutation rows (#9927 item 9). 168 is the REALIZED `PASS + FAIL`, and the number
# in this comment and the number in the guard below MUST be the same number. They disagreed once
# (comment 46, guard 48, run 48/48), which is a ratchet whose own prose says the notch is
# lower than it is — a reader trusting the comment would have "raised" it downward.
# Then 168 -> 172 with R6a-c (the listing blocks load the read-only Hetzner token, no read/write fallback, #9927 item 8b) and the g-doppler-ro
# classifier row, 172 is the REALIZED `PASS + FAIL`. (R7a-c, three rows pinning the spelling of ten empty-token guards, were added and then removed in the same
# PR: every one of those ten steps pre-binds HCLOUD_TOKEN="${HCLOUD_TOKEN:-}" so the guard could never hit `unbound variable`; CTO ruling 2026-10-22.)
# Then 172 -> 257 with R7 and R8 (the orphan sweeps hold the read-only Hetzner token only, and email on failure; NOT the retired R7a-c above, which are different rows) with their 61 mutation rows (the review round hardened the guard from the sweeps' spelling to the property: loader/environment population, closed job shape, pinned install, bounds, fail-propagating sweep), and R9 (the converted sweep steps run under the runner's shell with shimmed doppler and curl: 20 case rows and 2 mutation rows) (#10664 follow-up): 85 added, 257 is the REALIZED `PASS + FAIL`.
# Then 257 -> 317 with #10952: R10 (the sweeps' aggregator: 1 row plus 25 mutation rows), R11 (the label population: 1 row plus 5 mutation rows), the project-identity
# proof in R9 (11 cases for each of the two sweeps, 22 rows, and 3 mutation rows), and R12 (the labels recorded from a real run of each orphan filer: 3 rows):
# 60 added, 317 was the REALIZED `PASS + FAIL` before the review round.
# Then 317 -> 406 with the #10952 review round: R10 gains 17 mutation rows (the heartbeat step's own condition and inputs, the email subject and
# body, the job bound, a job-level `if` the evaluator used to mis-model, a slug that is only a comment, and each sweep's distinct subject and
# body fields), 12 more identity cases for each of the two sweeps (24 rows: the 5xx class, a 4xx that is not retried, ids either side of the
# pin, a nested id, a null or empty or mistyped volume, and the back-off sleep now asserted on every case), and 10 identity mutation rows for each of
# the two sweeps (20 rows): 89 added (two more: the byte-identity of the two proof blocks, and its mutation; then 26 from the fix round: 14 R10 mutation rows, 8 wording mutation rows across the two sweeps, 4 dispatch-ledger rows), 406 is the REALIZED `PASS + FAIL`.
# Then 406 -> 402 with #6590 PR-B: the 4 tf-mutation rows probed fields of the now-destroyed
# scheduled_orphan_sweeps block — deletion is the deliberate pruned state (PRUNED_MONITOR_SLUGS),
# not a red verdict, so the rows are retired, not repointed. 402 is the REALIZED `PASS + FAIL`.
# Then 402 -> 413 with #10582 G1b PR-B + review fix round: S-SSH-1..6 + 5b..5f (Tier-B
# ssh_token_drift env/command, behavioral verdicts incl. fail-closed live=0/corrupt/absent/rc=2/missing-field,
# DEAD issue per-file JSON fault isolation + soleur-ssh-bridge/ prefix, and exact downstream wiring).
# 413 is the REALIZED `PASS + FAIL`.
#
# LATE dispatch re-validation (the launder defence). Re-drive both helpers HERE, after every row, and require both counters to move: a
# `fail() { PASS=$((PASS + 1)); ... }` inserted anywhere routes every failure into the PASS counter, the floor below still reconciles
# (PASS + FAIL is unchanged), and the suite prints `N passed, 0 failed` over a broken workflow. Reported with printf + exit, never
# through the helpers under test; the two synthetic verdicts are undone so the floor counts real rows only.
_LATE_P="$PASS"; _LATE_F="$FAIL"
pass "late dispatch re-validation: pass() still increments (EXPECTED)" >/dev/null
fail "late dispatch re-validation: fail() still records (EXPECTED, not a real failure)" >/dev/null
if [[ "$PASS" -ne "$((_LATE_P + 1))" || "$FAIL" -ne "$((_LATE_F + 1))" ]]; then
  printf 'LATE DISPATCH RE-VALIDATION FAILED: PASS %s->%s (want +1), FAIL %s->%s (want +1). The assertion helpers were neutered or laundered.\n' \
    "$_LATE_P" "$PASS" "$_LATE_F" "$FAIL" >&2
  exit 2
fi
PASS=$((PASS - 1))
FAIL=$((FAIL - 1))
if [[ "$((PASS + FAIL))" -lt 413 ]]; then
  echo "FATAL: only $((PASS + FAIL)) assertions ran; expected >= 413." >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
