#!/usr/bin/env bash
# Mutation proof for #6721 — merge-commit-exclusive content must be scannable.
#
# `gitleaks git` drives `git log -p`. Without `-m`, a merge commit contributes
# ZERO patch content, so a secret introduced only by a hand-resolved merge
# conflict — present in the merge's tree but in NEITHER parent — is invisible to
# every scan job. `main` carries merge commits and `allow_merge_commit: true`,
# so this is reachable, not theoretical.
#
# Two non-obvious properties are pinned here:
#
#   1. `--cc` is a SILENT NO-OP. It emits ~195 patch bytes that visibly contain
#      the secret, and gitleaks detects nothing (its diff parser does not consume
#      combined-diff `@@@` format). Byte volume is NOT detection. Shipping `--cc`
#      as an "equivalent" to `-m` would create a fresh structurally-unfailable
#      gate — the exact defect class this file exists to prevent. Both halves are
#      asserted (bytes > 0 AND rc == 0) so the trap cannot be re-read as
#      "--cc simply sees nothing".
#
#   2. The GATE assertion reads `--log-opts` OUT OF .github/workflows/secret-scan.yml
#      rather than hand-mirroring it. A prior draft of this test hardcoded the
#      log-opts strings, so deleting `-m` from the workflow left the suite fully
#      green — a mutation proof that could not fail. The hardcoded rows below are
#      kept as PARSER CHARACTERIZATION only; the gate is the extracted value.
#
# When gitleaks is not RUNNABLE (absent, or an unpinned version-manager shim
# that resolves on PATH but exits non-zero — #8266), every arm that needs it
# prints a SKIP line and the arms that do not (T0, T2's byte half, T6, P2, the
# workflow `-m` check) still run. A skip is never silent and never a pass:
# under CI=true the suite exits 1 at the end naming every skipped arm, because
# ci.yml's `test-scripts` shard installs the pinned 8.24.2 binary to
# /usr/local/bin, so a skip there means a broken environment. Locally it exits
# 0 after listing them. (This replaced a hard `ABORT … exit 2`, which on a host
# with an unrunnable shim was indistinguishable from a real regression.)
#
# DETECTION oracles (T3, T4, P1, the `-m` coupling arm) read the JSON report's
# RuleIDs, never `rc == 1`: gitleaks exits 1 on a finding AND on a scan that
# failed to run, so an exit-code oracle certifies "detected" about a scan that
# never happened.
#
# The fixture repo is built on a branch named `trunk`, NOT `main`: the repo's
# own commit-on-main guardrail blocks fixture commits when the ambient CWD sits
# on main, which would make this suite pass or fail based on where it was invoked.
#
# Synthesized token only (cq-test-fixtures-synthesized-only), assembled at
# runtime — this path is not in the doppler-api-token allowlist, so a contiguous
# literal here would trip the repo's own scan.
#
# T9/T9b (path rules) reuse the same extracted PR-diff log-opts to pin that the
# path-only doppler-cli-local-file rule fires in git mode: T9 for a commit that
# adds a doppler.json, T9b for one added in one commit and `git rm`-ed in the next.
#
# Run via:  bash plugins/soleur/test/gitleaks-merge-commit.test.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Guard 3 (#7833) tripwire adoption (#7849 exit condition). test-helpers.sh runs
# `set -euo pipefail`, so the `+e` below is REQUIRED to preserve this suite's
# deliberate no-errexit contract -- delete the source line and the `+e` becomes wrong.
# shellcheck source=plugins/soleur/test/test-helpers.sh
# Owning trap installed BEFORE the helper is sourced: test-helpers.sh composes its
# incident-sandbox cleanup over an existing EXIT trap, whereas a trap installed
# afterwards replaces it and leaks the sandbox on every direct run (#8659). The
# `:-` guard keeps it a no-op if the suite exits before allocating the scratch dir
# (e.g. the git-location tripwire's exit 97 inside the source line itself).
trap '[[ -z "${TMP:-}" ]] || rm -rf "$TMP"' EXIT
source "$SCRIPT_DIR/test-helpers.sh" || { echo "FATAL: could not source $SCRIPT_DIR/test-helpers.sh" >&2; exit 2; }

set +e -uo pipefail

REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CONFIG="$REPO_ROOT/.gitleaks.toml"
WORKFLOW="$REPO_ROOT/.github/workflows/secret-scan.yml"

# Runnability probe — runs the binary; `command -v` alone certifies a shim that
# cannot scan. `timeout` is optional (stock macOS lacks it and gtimeout).
SUITE="gitleaks-merge-commit"
# shellcheck source=lib/gitleaks-probe.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib/gitleaks-probe.sh"
gl_probe

# Per-ARM skip. See the header: CI=true turns any skip into exit 1 at the end.

PASS=0
FAIL=0
fail() {
  echo "  FAIL: $1"
  FAIL=$((FAIL + 1))
}
pass() {
  echo "  pass: $1"
  PASS=$((PASS + 1))
}

TMP=$(mktemp -d -t gitleaks-merge-commit.XXXXXXXX)

# Synthesized Doppler-shape token, assembled at runtime. The doppler-api-token
# rule is used deliberately instead of database-url-with-password: it keeps this
# #6721 proof INDEPENDENT of the #6723 rule/allowlist changes shipping alongside
# it, so a regression in one cannot mask the other.
SEC="dp.pt."
SEC="${SEC}$(printf 'aB3x%.0s' {1..11})Zq9"

FIXTURE="$TMP/repo"
BASE_SHA=""

build_fixture() {
  mkdir -p "$FIXTURE"
  (
    cd "$FIXTURE" || exit 1
    gl_run 60 git init -q -b trunk
    gl_run 60 git config user.email "merge-fixture@example.com"
    gl_run 60 git config user.name "merge fixture"
    echo base > conf.txt
    gl_run 60 git add -A
    gl_run 60 git commit -qm "base"
    gl_run 60 git rev-parse HEAD > .base-sha
    gl_run 60 git checkout -q -b feature
    echo feature-side > conf.txt
    gl_run 60 git commit -qam "feature side"
    gl_run 60 git checkout -q trunk
    echo trunk-side > conf.txt
    gl_run 60 git commit -qam "trunk side"
    # Genuine 2-parent merge with a hand-resolved conflict. The resolution
    # introduces content present in NEITHER parent — the #6721 shape.
    gl_run 60 git merge feature -q >/dev/null 2>&1 || true
    printf 'url = "%s"\n' "$SEC" > conf.txt
    gl_run 60 git add conf.txt
    gl_run 60 git commit -q --no-edit
  )
  BASE_SHA=$(cat "$FIXTURE/.base-sha" 2>/dev/null)
}

# scan_git <log-opts> -> echoes gitleaks exit code
scan_git() {
  (
    cd "$FIXTURE" || exit 1
    gl_run 120 gitleaks git --config "$CONFIG" --no-banner --exit-code 1 --log-opts="$1" >/dev/null 2>&1
    echo $?
  )
}

# scan_git_count <log-opts> -> number of findings reported (NOT the exit code)
#
# Use this for any assertion of the form "the shipped config DETECTS X".
# `gitleaks git` exits 1 on a git-invocation failure as well as on a finding, so
# an exit-code oracle cannot distinguish "found the secret" from "the walk never
# ran". Reading the report separates them: a failed walk yields zero findings.
scan_git_count() {
  (
    cd "$FIXTURE" || exit 1
    rpt=$(mktemp -t glreport.XXXXXXXX.json)
    gl_run 120 gitleaks git --config "$CONFIG" --no-banner --exit-code 1 --log-opts="$1" \
      --report-format json --report-path "$rpt" >/dev/null 2>&1
    n=$(gl_run 30 jq 'length' "$rpt" 2>/dev/null || echo 0)
    rm -f "$rpt"
    echo "${n:-0}"
  )
}

# The rule the synthesized token is shaped for. Detection oracles assert THIS
# RuleID is in the parsed report — not just "some finding", and never rc == 1.
RULE="doppler-api-token"

# report_rules <report.json> -> newline-separated, de-duplicated RuleIDs.
# A missing, empty or unparseable report yields nothing, so an oracle built on
# this reads a scan that never ran as "not detected" — the fail-loud direction.
report_rules() {
  gl_run 30 jq -r '.[].RuleID' "$1" 2>/dev/null | sort -u
}

# ...but that is only honest about gitleaks if jq can actually parse. Without this
# probe a missing or broken jq returns empty and T3/T4/T7 report "gitleaks dir
# missed on-tree content" — a verdict about the SUBJECT sourced from a broken
# INSTRUMENT, which is verbatim the #8266 class this suite exists to close, one
# layer down. jq is not optional here; it IS the oracle, so it fails loud.
if ! printf '%s' '[{"RuleID":"probe"}]' | jq -e -r '.[].RuleID' >/dev/null 2>&1; then
  echo "FATAL: gitleaks-merge-commit.test: jq cannot parse a findings report, so every RuleID oracle below would read as 'gitleaks found nothing'. This is a broken instrument, not a gitleaks verdict — install jq." >&2
  exit 2
fi

# scan_git_rules <repo-dir> <log-opts> -> RuleIDs `gitleaks git` reported.
scan_git_rules() {
  (
    cd "$1" || exit 1
    rpt=$(mktemp -t glreport.XXXXXXXX.json)
    gl_run 120 gitleaks git --config "$CONFIG" --no-banner --exit-code 1 --log-opts="$2" \
      --report-format json --report-path "$rpt" >/dev/null 2>&1
    report_rules "$rpt"
    rm -f "$rpt"
  )
}

# scan_dir_rules <dir> -> RuleIDs `gitleaks dir .` reported for that tree.
scan_dir_rules() {
  (
    cd "$1" || exit 1
    rpt=$(mktemp -t glreport.XXXXXXXX.json)
    gl_run 120 gitleaks dir . --config "$CONFIG" --no-banner --exit-code 1 \
      --report-format json --report-path "$rpt" >/dev/null 2>&1
    report_rules "$rpt"
    rm -f "$rpt"
  )
}

# shipped_log_opts <step-name-regex> -> the --log-opts value of the first
# log-opts line at or after the matching step in secret-scan.yml; empty when the
# step or the quoted value is missing (sed -n ... p prints nothing on no match).
# The regex travels through ENVIRON, not awk -v, so its backslashes survive.
shipped_log_opts() {
  STEP_RE="$1" awk '$0 ~ ENVIRON["STEP_RE"] {f=1} f && /log-opts=/ {print; exit}' "$WORKFLOW" \
    | sed -nE 's/.*--log-opts="([^"]*)".*/\1/p'
}

# patch_bytes <log-opts-for-git-log> -> bytes of patch body
# Anchored on 'diff --' so it catches BOTH `diff --git` (normal) and
# `diff --cc` (combined). Anchoring on 'diff --git' alone silently reports 0
# for --cc and fabricates the wrong conclusion.
patch_bytes() {
  (
    cd "$FIXTURE" || exit 1
    # shellcheck disable=SC2086
    gl_run 60 git log -p $1 -1 HEAD | sed -n '/^diff --/,$p' | wc -c | tr -d ' '
  )
}

echo "=== #6721 merge-commit coverage mutation proof ==="
echo ""

build_fixture

echo "T0: fixture is a genuine 2-parent merge carrying content absent from both parents"
parents=$( (cd "$FIXTURE" && gl_run 30 git rev-list --parents -1 HEAD | wc -w) )
in_merge=$( (cd "$FIXTURE" && gl_run 30 git show HEAD:conf.txt) | grep -c 'dp\.pt\.' )
in_p1=$( (cd "$FIXTURE" && gl_run 30 git show HEAD^1:conf.txt) | grep -c 'dp\.pt\.' )
in_p2=$( (cd "$FIXTURE" && gl_run 30 git show HEAD^2:conf.txt) | grep -c 'dp\.pt\.' )
if [[ "$parents" == "3" && "$in_merge" == "1" && "$in_p1" == "0" && "$in_p2" == "0" ]]; then
  pass "2-parent merge; secret in merge tree only (parents clean)"
else
  fail "fixture did not reach the intended state (parents=$parents merge=$in_merge p1=$in_p1 p2=$in_p2)"
fi

echo "T1: parser characterization — which walks see merge-exclusive content"
# Hardcoded rows: characterization of gitleaks' walk behaviour, NOT the gate.
# The gate is T3, which reads the shipped workflow.
if [[ "$HAVE_GITLEAKS" != "1" ]]; then
  _skip_arm "$SUITE: T1" "$GITLEAKS_REASON"
else
for row in \
  "--no-merges HEAD|0|today's PR/merge_group/push:main shape — MISSES" \
  "HEAD|0|bare HEAD — MISSES" \
  "-m HEAD|1|-m — DETECTS" \
  "-m --first-parent HEAD|1|-m --first-parent — DETECTS" \
  ; do
  opts="${row%%|*}"
  rest="${row#*|}"
  want="${rest%%|*}"
  label="${rest#*|}"
  got=$(scan_git "$opts")
  if [[ "$got" == "$want" ]]; then
    pass "$label (rc=$got)"
  else
    fail "$label — expected rc=$want, got rc=$got"
  fi
done
fi  # T1 HAVE_GITLEAKS

echo "T2: --cc is a SILENT NO-OP (emits patch bytes, detects nothing)"
# Both halves matter. Asserting only rc=0 would leave the trap re-readable as
# "--cc simply produces no output"; asserting only bytes>0 would not show the
# miss. Together they pin: gitleaks ignores combined-diff format.
# The byte half needs only git, so it runs without gitleaks; the rc half skips.
cc_bytes=$(patch_bytes "--cc")
m_bytes=$(patch_bytes "-m")
plain_bytes=$(patch_bytes "")
if [[ "$cc_bytes" -gt 0 ]]; then
  pass "--cc emits patch content ($cc_bytes bytes)"
else
  fail "--cc emitted no patch bytes — fixture/extraction broken, trap unproven"
fi
if [[ "$HAVE_GITLEAKS" != "1" ]]; then
  _skip_arm "$SUITE: T2 (--cc detects nothing)" "$GITLEAKS_REASON"
else
  cc_rc=$(scan_git "--cc HEAD")
  if [[ "$cc_rc" == "0" ]]; then
    pass "--cc detects NOTHING despite emitting content (rc=0) — never substitute for -m"
  else
    fail "--cc unexpectedly detected (rc=$cc_rc) — gitleaks parser behaviour changed; re-evaluate #6721"
  fi
fi
if [[ "$plain_bytes" == "0" && "$m_bytes" -gt 0 ]]; then
  pass "plain walk emits 0 patch bytes; -m emits $m_bytes"
else
  fail "expected plain=0 and -m>0; got plain=$plain_bytes -m=$m_bytes"
fi

echo "T3: GATE — the log-opts SHIPPED in secret-scan.yml's weekly cron detects it"
# Reads the artifact. This is what goes RED if someone drops -m from the cron.
CRON_OPTS=$(shipped_log_opts 'name: Scan \(full history, weekly cron\)')
if [[ -z "$CRON_OPTS" ]]; then
  fail "could not extract cron --log-opts from secret-scan.yml (YAML restructured?)"
elif [[ "$HAVE_GITLEAKS" != "1" ]]; then
  _skip_arm "$SUITE: T3" "$GITLEAKS_REASON"
else
  # The cron ships `-m --all`; --all is meaningless in the fixture repo (no other
  # refs) but harmless. Substitute the fixture's own ref so the walk is scoped.
  fixture_opts="${CRON_OPTS/--all/HEAD}"
  # Counts FINDINGS, not the exit code. gitleaks exits 1 both when it detects a
  # secret AND when the underlying `git log` invocation fails, so an exit-code
  # oracle passes when the walk never ran at all. Mutation-verified: rewriting
  # the cron to build its opts in a shell variable (`OPTS="--cc --all"` /
  # `--log-opts="$OPTS"`) makes git fail on the unexpanded literal, rc=1, and
  # the old form reported "DETECTS" while the shipped config — now the `--cc`
  # no-op T2 proves detects nothing — found zero. That is this file's own
  # defect class: a gate certifying the wrong property.
  got=$(scan_git_count "$fixture_opts")
  if [[ "$got" -ge 1 ]]; then
    pass "shipped cron log-opts ('$CRON_OPTS') DETECTS merge-exclusive secret ($got finding(s))"
  else
    fail "shipped cron log-opts ('$CRON_OPTS') found ZERO findings — either #6721 is not fixed, or the walk errored (an exit code alone cannot tell these apart)"
  fi
fi

echo "T4: GATE — full-tree scan detects content still on the tree"
# RuleID oracle, as T3: `gitleaks dir` exits 1 when the scan fails to run too,
# so `rc == 1` passed this gate about a scan that read nothing (#8266).
if [[ "$HAVE_GITLEAKS" != "1" ]]; then
  _skip_arm "$SUITE: T4" "$GITLEAKS_REASON"
else
  tree_rules=$(scan_dir_rules "$FIXTURE")
  if grep -qx "$RULE" <<<"$tree_rules"; then
    pass "gitleaks dir detects merge-introduced content on the tree ($RULE in report)"
  else
    fail "gitleaks dir missed on-tree content — $RULE not in the report (got: ${tree_rules:-<none>}); a scan that never ran reads the same"
  fi
fi

echo "T5: GATE — the PR-time window (BASE..HEAD spanning a conflict resolution)"
# The issue frames #6721 around main; the PR job is uncovered too and is the
# MORE common shape (developer merges main into a feature branch, resolves a
# conflict, introduces a secret in the resolution).
if [[ -z "$BASE_SHA" ]]; then
  fail "could not resolve fixture BASE_SHA"
elif [[ "$HAVE_GITLEAKS" != "1" ]]; then
  _skip_arm "$SUITE: T5" "$GITLEAKS_REASON"
else
  pr_rc=$(scan_git "--no-merges ${BASE_SHA}..HEAD")
  if [[ "$pr_rc" == "0" ]]; then
    pass "today's PR-range shape MISSES the resolution secret (the gap, rc=0)"
  else
    fail "expected PR-range shape to miss (rc=0), got rc=$pr_rc"
  fi
  # The shipped remedy for the PR job is a full-tree scan (T4 proves it fires).
fi

echo "T6: workflow text — the shipped configuration is what the gates above assume"
wf=$(cat "$WORKFLOW")
# AC4: -m must carry --all. Bare `-m` silently narrows breadth to HEAD, which
# would regress #6706's deliberate all-refs cron design.
all_form=$(grep -cF 'log-opts="-m --all"' "$WORKFLOW")
bare_form=$(grep -cF 'log-opts="-m"' "$WORKFLOW")
if [[ "$all_form" -ge 1 ]]; then
  pass "cron carries log-opts=\"-m --all\" ($all_form occurrence(s))"
else
  fail "expected log-opts=\"-m --all\" in secret-scan.yml; found none"
fi
if [[ "$bare_form" == "0" ]]; then
  pass "no bare log-opts=\"-m\" form (would narrow breadth to HEAD)"
else
  fail "found bare log-opts=\"-m\" ($bare_form) — --all is load-bearing"
fi
# AC5 + AC6a: full-tree coverage, asserted PER EVENT.
#
# This was `dir_steps -ge 2`, which is a count masquerading as a coverage claim.
# The workflow ships four full-tree steps, so deleting the PR-side one — the
# actual shipped remedy for the #6721 shape T5 proves is otherwise uncovered —
# left the count at 3, still `-ge 2`, and this suite fully GREEN. A `>=`
# threshold cannot fail for any deletion that keeps the floor, which is the
# vacuity class this whole file exists to prevent, inside the file itself.
#
# Now: every event that runs the scan job must have its own full-tree step, and
# each such step must reach an actual invocation. Anchored on the step-name and
# invocation shapes, so a comment cannot satisfy either half.
#
# #12089 folded the gitleaks scan job into the `secret-guards` umbrella: `name:`
# stopped being the list-item opener (`- id:` is) and the event gate moved off
# the job onto each member step as `if: ${{ !cancelled() && github.event_name
# == '<event>' }}`. The equivalent coverage proof is therefore the PAIR: inside
# jobs.secret-guards.steps, a member step named `Scan (full tree, <ev>)` whose
# own `if:` scopes it to <ev>'s event. A name-only grep would still pass a step
# whose `if:` silently lost its event — the same vacuity class as the count
# this replaced. The awk below cuts one step block per `      - ` item inside
# the umbrella job only (no other job's steps can satisfy the anchor).
for row in \
  "PR|pull_request" \
  "merge_group candidate|merge_group" \
  "push:main|push" \
  "weekly cron|schedule" \
  ; do
  ev="${row%%|*}"
  gh_ev="${row#*|}"
  step_block=$(awk -v target="name: Scan (full tree, ${ev})" '
    /^  secret-guards:/        { injob=1; next }
    injob && /^  [a-zA-Z_-]+:/ { exit }
    injob && /^      - /       { if (inblock) exit; buf=""; inblock=0 }
    injob                      { buf = buf $0 "\n"; if (index($0, target)) inblock=1 }
    END                        { if (inblock) printf "%s", buf }
  ' "$WORKFLOW")
  if [[ -z "$step_block" ]]; then
    fail "no full-tree step for '${ev}' — that event has no tree coverage"
  elif grep -qF "github.event_name == '${gh_ev}'" <<<"$step_block"; then
    pass "full-tree member step for '${ev}' scopes to ${gh_ev} (secret-guards fold)"
  else
    fail "full-tree step for '${ev}' lost its '${gh_ev}' event if: — that event has no tree coverage"
  fi
done
dir_steps=$(grep -cE '^ +\./gitleaks dir \.' "$WORKFLOW")
if [[ "$dir_steps" == "4" ]]; then
  pass "exactly 4 './gitleaks dir .' invocations — one per event, none orphaned"
else
  fail "expected exactly 4 './gitleaks dir .' invocations (one per event); found $dir_steps"
fi
# Diagnosability: a bare full-tree failure prints only 'leaks found: N' with no
# File/RuleID/Line, and the search space for a tree scan is the whole repo.
# Measured: without -v the output is two INF/WRN lines and nothing else.
dir_verbose=$(grep -cE '^ +\./gitleaks dir \. .*--exit-code 1 -v$' "$WORKFLOW")
if [[ "$dir_verbose" == "4" ]]; then
  pass "all 4 full-tree scans carry -v (findings name File/RuleID/Line)"
else
  fail "only $dir_verbose/4 full-tree scans carry -v — a red gate would be undiagnosable"
fi
# AC6: the push:main comment must no longer describe #6721 as unfixed.
if grep -qF 'direction 1 would invert it' <<<"$wf"; then
  fail "push:main comment still describes #6721 as unfixed ('direction 1 would invert it')"
else
  pass "stale '#6721 unfixed' framing removed from push:main comment"
fi
# The behavioural invariant, not a prose check: no step may SHIP --cc as a
# log-opts value. T2 proves --cc detects nothing, so shipping it anywhere would
# install a gate that cannot fail. Goes RED if someone "simplifies" -m to --cc.
cc_shipped=$(grep -cE 'log-opts="[^"]*--cc' "$WORKFLOW")
if [[ "$cc_shipped" == "0" ]]; then
  pass "no step ships --cc as a log-opts value (it detects nothing — see T2)"
else
  fail "a step ships --cc in log-opts ($cc_shipped) — T2 proves that gate cannot fire"
fi
if grep -qF 'TRAP: `--cc` is NOT an equivalent' <<<"$wf"; then
  pass "workflow documents the --cc silent-no-op trap"
else
  fail "workflow should document the --cc silent-no-op trap for future editors"
fi

echo "T7: WHY the PR job uses 'gitleaks dir', not '-m' — main-sync coupling"
# T5 shows the PR job has a real gap. `-m` is the obvious remedy and is the
# WRONG one: because GitHub sets BASE_SHA to `pull_request.base.sha` (main's
# TIP at PR-event time, not the merge-base), a routine "merge main into my
# branch" puts main's own commits inside BASE..HEAD. Without `-m` the merge
# commit contributes no patch, so they stay invisible. With `-m`, the merge is
# diffed against each parent — and the M-vs-feature diff replays everything
# main brought in, making main-originated content count against THIS PR.
#
# The first attempt to measure this was INCONCLUSIVE: both arms returned rc=0
# because the fixture never reached the state under test, and a silent
# rc=0/rc=0 reads exactly like "no coupling". P1/P2 below exist so that
# failure mode is loud: a broken fixture fails the suite instead of
# fabricating a clean result.
COUPLING="$TMP/coupling"
CB=""; CM=""
build_coupling_fixture() {
  mkdir -p "$COUPLING"
  (
    cd "$COUPLING" || exit 1
    gl_run 60 git init -q -b trunk
    gl_run 60 git config user.email "coupling-fixture@example.com"
    gl_run 60 git config user.name "coupling fixture"
    echo clean > readme.md
    gl_run 60 git add -A && gl_run 60 git commit -qm "A: base"
    gl_run 60 git rev-parse HEAD > .a-sha
    # B: trunk gains a secret of its own. Clean merge, no conflict anywhere —
    # this is the ordinary main-sync shape, not the #6721 conflict shape.
    printf 'url = "%s"\n' "$SEC" > trunk-secret.conf
    gl_run 60 git add -A && gl_run 60 git commit -qm "B: trunk gains a secret"
    gl_run 60 git rev-parse HEAD > .b-sha
    gl_run 60 git checkout -q -b feature "$(cat .a-sha)"
    echo feature-work > feature.md
    gl_run 60 git add -A && gl_run 60 git commit -qm "C: unrelated feature work"
    gl_run 60 git merge -q --no-ff trunk -m "M: sync trunk into feature" >/dev/null 2>&1
  )
  CB=$(cat "$COUPLING/.b-sha" 2>/dev/null)
  CM=$(gl_run 30 git -C "$COUPLING" rev-parse HEAD 2>/dev/null)
}
scan_coupling() {
  (
    cd "$COUPLING" || exit 1
    gl_run 120 gitleaks git --config "$CONFIG" --no-banner --exit-code 1 --log-opts="$1" >/dev/null 2>&1
    echo $?
  )
}
build_coupling_fixture

if [[ -z "$CB" || -z "$CM" ]]; then
  fail "coupling fixture did not build (BASE=$CB HEAD=$CM)"
else
  # P1 (non-vacuity): the planted secret must be detectable at all. Without
  # this, every arm below returns rc=0 and the suite reports "no coupling"
  # about a fixture that contains nothing to find. RuleID oracle, not rc: a scan
  # that fails to run also exits 1, and would certify a fixture it never read.
  if [[ "$HAVE_GITLEAKS" != "1" ]]; then
    _skip_arm "$SUITE: T7 P1" "$GITLEAKS_REASON"
  else
    p1_rules=$(scan_git_rules "$COUPLING" "${CB}~1..${CB}")
    if grep -qx "$RULE" <<<"$p1_rules"; then
      pass "P1: planted trunk secret fires standalone ($RULE in report — fixture is non-vacuous)"
    else
      fail "P1: planted trunk secret does NOT fire standalone ($RULE not in report, got: ${p1_rules:-<none>}) — fixture invalid, T7 result is meaningless"
    fi
  fi
  # P2: the merge must be a genuine 2-parent merge, else -m has nothing to expand.
  if [[ "$(gl_run 30 git -C "$COUPLING" rev-list --parents -n1 "$CM" | wc -w)" == "3" ]]; then
    pass "P2: M is a genuine 2-parent merge"
  else
    fail "P2: M is not a 2-parent merge — -m has nothing to expand"
  fi

  if [[ "$HAVE_GITLEAKS" != "1" ]]; then
    _skip_arm "$SUITE: T7 arm_today" "$GITLEAKS_REASON"
    _skip_arm "$SUITE: T7 arm_dash_m" "$GITLEAKS_REASON"
  else
    arm_today=$(scan_coupling "--no-merges ${CB}..${CM}")
    # The coupling claim is "the -m walk REPORTS trunk's secret", so it reads the
    # report's RuleIDs. On rc it passed against a scan that never ran.
    arm_dash_m=$(scan_git_rules "$COUPLING" "-m ${CB}..${CM}")
    if [[ "$arm_today" == "0" ]]; then
      pass "shipped PR form (--no-merges BASE..HEAD) does NOT attribute trunk's secret to the PR (rc=0)"
    else
      fail "expected shipped PR form to stay clean (rc=0), got rc=$arm_today"
    fi
    if grep -qx "$RULE" <<<"$arm_dash_m"; then
      pass "COUPLING CONFIRMED: -m BASE..HEAD attributes trunk-originated content to the PR ($RULE in report)"
    else
      fail "expected -m to couple trunk content ($RULE in report), got: ${arm_dash_m:-<none>} — re-derive the PR-job decision before trusting it"
    fi
  fi
fi

# The consequence, asserted against the shipped artifact: the PR and
# merge_group steps must NOT carry -m in their log-opts. Anchored on the
# range-bearing form so the cron's own `-m --all` (a different, correct use)
# cannot satisfy or trip it.
# Order-independent: `git log` accepts options AFTER revisions, so the original
# `-m ${BASE_SHA}` anchor was evaded by `${BASE_SHA}..${HEAD_SHA} -m` (verified:
# the coupling T7 measures returns in full, suite stayed green). Match `-m` as a
# standalone token anywhere inside a range-bearing log-opts value.
pr_dash_m=$(grep -E 'log-opts="[^"]*\$\{BASE_SHA\}[^"]*"' "$WORKFLOW" \
  | grep -cE '(^|[ "])-m([ "]|$)' || true)
if [[ "$pr_dash_m" == "0" ]]; then
  pass "no PR/merge_group step uses '-m BASE..HEAD' (would couple main's content — see above)"
else
  fail "a PR/merge_group step uses '-m BASE..HEAD' ($pr_dash_m) — coupling is confirmed above"
fi

echo "T8: a wedged external invocation returns at its bound, not never (#7697)"
# The 4.6-day wedged-holder incident was a gitleaks/git child parked in
# anon_pipe_read while its parent held the repo-wide test-all lock. Every
# external call in this suite routes through gl_run, which puts an exec-
# boundary deadline on it. A PATH-pinned stub that never exits must return
# rc=124-class inside the bound — not hang the suite.
if ! command -v timeout >/dev/null 2>&1 && ! command -v gtimeout >/dev/null 2>&1; then
  echo "  [note] no timeout/gtimeout on PATH — bounded invocations degrade to unbounded by design; arm not measurable here"
else
  STUB_DIR="$TMP/stub-bin"; mkdir -p "$STUB_DIR"
  printf '#!/usr/bin/env bash\nexec sleep 3600\n' > "$STUB_DIR/gitleaks"
  printf '#!/usr/bin/env bash\nexec sleep 3600\n' > "$STUB_DIR/git"
  chmod +x "$STUB_DIR/gitleaks" "$STUB_DIR/git"
  _t8_start=$(date +%s)
  # The stubs sleep an hour; an outer bound keeps a regressed gl_run failing
  # here instead of stalling the suite.
  timeout 60 env PATH="$STUB_DIR:$PATH" bash -c \
    'source "$0"; gl_run 3 gitleaks git --config "$1" --log-opts="HEAD"' \
    "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib/gitleaks-probe.sh" \
    "$CONFIG" >/dev/null 2>&1
  _t8_rc=$?
  _t8_elapsed=$(( $(date +%s) - _t8_start ))
  if [[ "$_t8_rc" == "124" ]] && (( _t8_elapsed < 15 )); then
    pass "a never-exiting gitleaks returns rc=124 in ${_t8_elapsed}s (bound=3s)"
  else
    fail "wedged gitleaks not bounded: rc=$_t8_rc elapsed=${_t8_elapsed}s"
  fi
  _t8_start=$(date +%s)
  timeout 60 env PATH="$STUB_DIR:$PATH" bash -c \
    'source "$0"; gl_run 3 git log -p -1 HEAD' \
    "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib/gitleaks-probe.sh" \
    >/dev/null 2>&1
  _t8_rc=$?
  _t8_elapsed=$(( $(date +%s) - _t8_start ))
  if [[ "$_t8_rc" == "124" ]] && (( _t8_elapsed < 15 )); then
    pass "a never-exiting git returns rc=124 in ${_t8_elapsed}s (bound=3s)"
  else
    fail "wedged git not bounded: rc=$_t8_rc elapsed=${_t8_elapsed}s"
  fi
fi

echo "T9/T9b: the PR-diff scan flags a committed doppler.json by path (doppler-cli-local-file)"
# The merge-blocking "Scan (PR diff)" step runs gitleaks git over BASE..HEAD, so
# git mode is gated input for the path-only rule. The log-opts are read OUT OF
# secret-scan.yml (as T3 does) and must carry both placeholders before
# substitution and none after, so a workflow rewrite reports as a harness error,
# never as a rule failure. A file left at the tip is also caught by the
# full-tree scan (gitleaks-rules.test.sh T12); T9b pins the case only the diff
# scan can see: a file added in one commit and `git rm`-ed in the next.
# shellcheck disable=SC2016  # the literal ${BASE_SHA}/${HEAD_SHA} placeholders are the subject
PH_BASE='${BASE_SHA}' PH_HEAD='${HEAD_SHA}' PH_OPEN='${'
PR_OPTS=$(shipped_log_opts 'name: Scan \(PR diff\)')
# _t9_case <label> <base> <head> <must-differ-from-head> <what>
#   Substitutes the shipped PR-diff log-opts for the fixture range and requires
#   doppler-cli-local-file in the RuleIDs. A degenerate range (base == head, or
#   head equal to the commit the case must be past) is a fixture error.
_t9_case() {
  local label="$1" base="$2" head="$3" not_head="$4" what="$5" opts rules
  opts="${PR_OPTS//"$PH_BASE"/$base}"
  opts="${opts//"$PH_HEAD"/$head}"
  if [[ -z "$base" || -z "$head" || -z "$not_head" ]]; then
    fail "$label fixture repo did not record its commit SHAs — fixture error, not a rule verdict"
  elif [[ "$base" == "$head" || "$head" == "$not_head" ]]; then
    fail "$label fixture range is degenerate (base=$base head=$head) — fixture error, not a rule verdict"
  elif [[ "$opts" == *"$PH_OPEN"* ]]; then
    fail "$label substitution left a placeholder in '$opts' — harness error, not a rule verdict"
  else
    rules=$(scan_git_rules "$DREPO" "$opts")
    if grep -qx 'doppler-cli-local-file' <<<"$rules"; then
      pass "$label: PR-diff log-opts ('$PR_OPTS') report doppler-cli-local-file for $what"
    else
      fail "$label: PR-diff scan must report doppler-cli-local-file for $what (got: ${rules:-<none>}); a scan that never ran reads the same"
    fi
  fi
}
if [[ -z "$PR_OPTS" ]]; then
  fail "could not extract the PR-diff --log-opts from secret-scan.yml (YAML restructured?)"
elif [[ "$PR_OPTS" != *"$PH_BASE"* || "$PR_OPTS" != *"$PH_HEAD"* ]]; then
  fail "PR-diff --log-opts ('$PR_OPTS') no longer carries \${BASE_SHA} and \${HEAD_SHA} — T9/T9b cannot substitute the range"
elif [[ "$HAVE_GITLEAKS" != "1" ]]; then
  _skip_arm "$SUITE: T9" "$GITLEAKS_REASON"
  _skip_arm "$SUITE: T9b" "$GITLEAKS_REASON"
else
  DREPO="$TMP/doppler-repo"
  mkdir -p "$DREPO"
  (
    cd "$DREPO" || exit 1
    gl_run 60 git init -q -b trunk
    gl_run 60 git config user.email "doppler-fixture@example.com"
    gl_run 60 git config user.name "doppler fixture"
    echo base > conf.txt
    gl_run 60 git add -A
    gl_run 60 git commit -qm "base"
    gl_run 60 git rev-parse HEAD > "$TMP/doppler-base-sha"
    mkdir -p cfg
    printf '%s\n' '{"synthesized_fixture": true, "purpose": "path-only rule test"}' > cfg/doppler.json
    gl_run 60 git add -A
    gl_run 60 git commit -qm "add synthesized config"
    gl_run 60 git rev-parse HEAD > "$TMP/doppler-add-sha"
    gl_run 60 git rm -q cfg/doppler.json
    gl_run 60 git commit -qm "remove synthesized config"
    gl_run 60 git rev-parse HEAD > "$TMP/doppler-rm-sha"
  )
  d_base=$(cat "$TMP/doppler-base-sha" 2>/dev/null)
  d_add=$(cat "$TMP/doppler-add-sha" 2>/dev/null)
  d_rm=$(cat "$TMP/doppler-rm-sha" 2>/dev/null)
  # T9: head = the commit that adds the file (it must differ from base).
  _t9_case "T9" "$d_base" "$d_add" "$d_base" "a committed cfg/doppler.json"
  # T9b: head = the removal commit, which must be past the add commit, and the
  # file must be absent from its tree (otherwise this is T9 again). `cat-file -e`
  # answers the same for a bogus SHA and a removed file, so the SHA is resolved
  # to a commit first.
  if [[ -n "$d_rm" ]] && ! git -C "$DREPO" rev-parse --verify -q "${d_rm}^{commit}" >/dev/null 2>&1; then
    fail "T9b removal SHA '$d_rm' does not resolve to a commit — fixture error, not a rule verdict"
  elif [[ -n "$d_rm" ]] && git -C "$DREPO" cat-file -e "${d_rm}:cfg/doppler.json" 2>/dev/null; then
    fail "T9b removal commit still carries cfg/doppler.json — fixture error, not a rule verdict"
  else
    _t9_case "T9b" "$d_base" "$d_rm" "$d_add" "cfg/doppler.json added then git rm-ed within the range"
  fi
fi

# CI fail-on-skip contract, asserted against the epilogue's REAL BYTES. That
# contract is the only thing stopping the skipped arms from reading as green on a
# runner without gitleaks, and nothing asserted it — a refactor of the tail would
# drop it silently and the shard would stay green. Extracted between the markers
# and driven through a three-row truth table, so a mutation to the SHIPPED code
# (not a copy) reds.
_t_ci_contract() {
  local body rc
  body=$(awk '/^# >>> ci-contract-epilogue$/{f=1;next} /^# <<< ci-contract-epilogue$/{f=0} f' "${BASH_SOURCE[0]}")
  if [[ -z "${body//[[:space:]]/}" ]]; then
    fail "CI fail-on-skip contract — epilogue markers matched nothing — the extraction is broken, not the contract"
    return
  fi
  rc=0; ( set +e; eval 'SKIPPED_ARMS=(x); CI=true; PASS=1; FAIL=0'"
$body" ) >/dev/null 2>&1 || rc=$?
  if [[ "$rc" != 1 ]]; then fail "CI fail-on-skip contract — CI=true with skips did not exit 1"; return; fi
  rc=0; ( set +e; eval 'SKIPPED_ARMS=(x); unset CI; PASS=1; FAIL=0'"
$body" ) >/dev/null 2>&1 || rc=$?
  if [[ "$rc" == 1 ]]; then fail "CI fail-on-skip contract — a local skip (no CI) exited 1"; return; fi
  rc=0; ( set +e; eval 'SKIPPED_ARMS=(); CI=true; PASS=1; FAIL=0'"
$body" ) >/dev/null 2>&1 || rc=$?
  if [[ "$rc" == 1 ]]; then fail "CI fail-on-skip contract — CI=true with no skips exited 1"; return; fi
  pass "CI fail-on-skip contract (3-row truth table on the real epilogue)"
}
_t_ci_contract

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed, $FAIL failed, ${#SKIPPED_ARMS[@]} arm(s) skipped ==="
# >>> ci-contract-epilogue
if [[ "${#SKIPPED_ARMS[@]}" -gt 0 ]]; then
  echo "Skipped arms (gitleaks not runnable):"
  printf '  - %s\n' "${SKIPPED_ARMS[@]}"
  if [[ "${CI:-}" == "true" ]]; then
    echo "FAIL: ${#SKIPPED_ARMS[@]} arm(s) skipped under CI=true — CI installs the pinned gitleaks 8.24.2, so every arm above must run there."
    exit 1
  fi
fi
# <<< ci-contract-epilogue
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
