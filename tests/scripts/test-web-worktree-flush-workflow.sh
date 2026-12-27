#!/usr/bin/env bash
# tests/scripts/test-web-worktree-flush-workflow.sh (#12870, ADR-357): the two ways to read the unflushed count.
#   W*  .github/workflows/web-worktree-flush.yml: its shape, with mutants, and its "no release is waiting" step, run for real.
#   S*  scripts/worktree-flush-status.sh over a stub log query.
# The request, the poll and the verdicts of a live count are track.sh's: tests/scripts/test-dispatch-web-redeploy.sh, rows F*.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1

# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (#7652).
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
WF=.github/workflows/web-worktree-flush.yml
PASS=0 FAIL=0 CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
_st="$( (pass x >/dev/null; fail y >/dev/null; printf '%s %s' "$PASS" "$FAIL") )"
[[ "$_st" == "1 1" ]] || { printf '[FATAL] instrument self-test read "%s"\n' "$_st" >&2; exit 1; }
check() { # check <label> <command...>
  local label="$1"; shift
  CASES=$((CASES + 1))
  if "$@"; then pass "$label"; else fail "$label"; fi
}

T="$(mktemp -d)"
assert_fixture_dir "$T"
trap 'rm -rf "$T"' EXIT

# --- W: the workflow -------------------------------------------------------------------------------------------------------
cat > "$T/check.py" <<'PY'
import re, sys, yaml
raw = open(sys.argv[1], encoding="utf-8").read()
wf = yaml.safe_load(raw)
on = wf.get("on", wf.get(True))
jobs = wf["jobs"]
clear, count = jobs.get("clear", {}), jobs.get("count", {})
budget = int(re.search(r"FLUSH_COUNT_BUDGET_SECS:-(\d+)\}", open("apps/web-platform/infra/ci-deploy.sh").read()).group(1))
steps = count.get("steps", [])
last = steps[-1] if steps else {}
env = last.get("env", {})
rules = {
    "manual_only": list(on) == ["workflow_dispatch"],
    "count_only": on["workflow_dispatch"]["inputs"]["verb"]["options"] == ["count"],
    "one_host": len(on["workflow_dispatch"]["inputs"]["host"]["options"]) == 1,
    "read_only_token": wf.get("permissions") == {"contents": "read"} and clear.get("permissions") == {"actions": "read"} and count.get("permissions") == {"contents": "read"},
    "main_only": clear.get("if") == "github.ref == 'refs/heads/main'" and count.get("environment") == "deploy-channel",
    "waits_for_clear": count.get("needs") == "clear" and "if" not in count,
    "shared_lock": count.get("concurrency") == {"group": "web-1-swap", "cancel-in-progress": False},
    "clear_outside_lock": "concurrency" not in clear and "concurrency" not in wf,
    "poll_outlasts_budget": budget < int(env.get("REDEPLOY_TIMEOUT_S", 0)) < count.get("timeout-minutes", 0) * 60,
    "count_action": env.get("TRACK_ACTION") == "flush-count" and env.get("FLUSH_HOST") == "${{ inputs.host }}",
    "runs_track": last.get("run", "").rstrip().endswith("bash .github/actions/dispatch-web-redeploy/track.sh"),
    "no_peers": "WEB_HOST_PRIVATE_IPS" not in raw,
    "no_inline_input": not any("${{" in s.get("run", "") for j in jobs.values() for s in j["steps"]),
    "no_masked_failure": "continue-on-error" not in re.sub(r"#.*", "", raw),
    "pinned_actions": all(re.search(r"@[0-9a-f]{40}$", s["uses"]) or s["uses"].startswith("./") for j in jobs.values() for s in j["steps"] if "uses" in s),
}
bad = [k for k, ok in rules.items() if not ok]
print(" ".join(bad) if bad else "ok %d" % len(rules))
PY
wf_says() { [[ "$(python3 "$T/check.py" "$2" 2>&1)" == "$1" ]]; }
check "W1: the workflow has every property" wf_says "ok 15" "$WF"
wf_mutant() { # wf_mutant <rule> <old> <new>: the edit must apply once, and break that rule
  python3 - "$WF" "$T/mutant.yml" "$2" "$3" <<'PY' || { CASES=$((CASES + 1)); fail "W2: mutant $1 did not apply"; return; }
import sys
s = open(sys.argv[1]).read()
if s.count(sys.argv[3]) != 1: sys.exit(1)
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4]))
PY
  check "W2: mutant caught: $1" wf_says "$1" "$T/mutant.yml"
}
wf_mutant manual_only $'on:\n  workflow_dispatch:' $'on:\n  push:\n  workflow_dispatch:'
wf_mutant count_only $'          - count\n' $'          - count\n          - run\n'
wf_mutant waits_for_clear $'    needs: clear\n' ''
wf_mutant shared_lock 'group: web-1-swap' 'group: web-flush'
wf_mutant poll_outlasts_budget 'REDEPLOY_TIMEOUT_S: "2700"' 'REDEPLOY_TIMEOUT_S: "2400"'
wf_mutant count_action 'TRACK_ACTION: flush-count' 'TRACK_ACTION: redeploy'
# shellcheck disable=SC2016 # literal workflow text
wf_mutant no_peers '          REDEPLOY_POLL_INTERVAL_S: "15"' $'          REDEPLOY_POLL_INTERVAL_S: "15"\n          WEB_HOST_PRIVATE_IPS: x'

# The `clear` step, extracted from the YAML and run with a stub gh.
python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))["jobs"]["clear"]["steps"][0]["run"])' "$WF" > "$T/clear.sh"
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'SH'
#!/usr/bin/env bash
# answers from $GH_ROWS through the caller's own --jq program; one workflow name can be singled out with $GH_ONLY
[[ "${GH_ROWS:-}" != fail ]] || exit 1
rows="$GH_ROWS"; prog=""; wf=""
while [[ $# -gt 0 ]]; do case "$1" in --jq) prog="$2"; shift ;; --workflow) wf="$2"; shift ;; esac; shift; done
[[ -z "${GH_ONLY:-}" || "$wf" == "$GH_ONLY" ]] || rows='[]'
jq "$prog" <<<"$rows"
SH
chmod +x "$T/bin/gh"
clear_rc() { # clear_rc <want rc> <rows> [only this workflow]
  local out rc=0
  out="$(env PATH="$T/bin:$PATH" REPO=o/r GH_ROWS="$2" GH_ONLY="${3:-}" bash "$T/clear.sh" 2>&1)" || rc=$?
  [[ "$rc" == "$1" ]] && { [[ "$1" == 0 ]] || [[ "$(tail -n 1 <<<"$out")" == "VERDICT=UNKNOWN" ]]; }
}
check "W3: finished runs only: go on" clear_rc 0 '[{"status":"completed"}]'
for st in in_progress queued waiting pending requested; do
  check "W3: a $st release stops the count" clear_rc 1 "[{\"status\":\"completed\"},{\"status\":\"$st\"}]" web-platform-release.yml
done
check "W3: the second workflow is read too" clear_rc 1 '[{"status":"queued"}]' apply-deploy-pipeline-fix.yml
check "W3: unreadable runs stop the count" clear_rc 1 fail

# --- S: the status script ----------------------------------------------------------------------------------------------------
cat > "$T/query" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$WFS_ROWS.args"
[[ -f "$WFS_ROWS" ]] || exit 1
cat "$WFS_ROWS"
SH
row() { jq -nc --arg i "${2:-ci-deploy}" --arg m "$1" '{dt: "2026-01-01 00:00:00", raw: ({SYSLOG_IDENTIFIER: $i, message: $m} | tojson)}'; }
obj() { # obj <unflushed> [jq edit]
  jq -nc --argjson n "$1" '{host: "web-3", verified_at: 1, unflushed_work: $n, dirty_worktrees: $n, git_index_locks: 0, tmp_packs: "unknown", backup_pending: 0, overlay_pending: 0, listed: 5, clean: (5 - $n), flushed: 0, settled: 0, system: 0, reflog_only_commits: 0, ignored_trees: 0, bytes: 0, roots: 1, reasons: []}' | jq -c "${2:-.}"
}
line() { row "WORKTREE_FLUSH_COUNT: $1" "${2:-ci-deploy}"; }
UNKNOWN_OBJ="$(obj 0 '.unflushed_work = "unknown" | .dirty_worktrees = "unknown" | .reasons = ["timed_out"]')"
says() { # says <rc> <VERDICT word> <rows, or "none" for a failed query>
  local out rc=0
  rm -f "$T/rows"
  [[ "$3" == none ]] || printf '%s\n' "$3" > "$T/rows"
  out="$(WFS_TEST=1 WFS_QUERY="$T/query" WFS_ROWS="$T/rows" bash scripts/worktree-flush-status.sh --host web-3 2>/dev/null)" || rc=$?
  LAST_OUT="$out"
  [[ "$rc" == "$1" && "$(tail -n 1 <<<"$out")" == "VERDICT=$2" ]] && { [[ "$2" != UNKNOWN && "$2" != NEVER ]] || [[ "$out" != *unflushed=* ]]; }
}
check "S1: a zero" says 0 FLUSHED "$(line "$(obj 0)")"
check "S1b: the time of the count is printed" grep -q 'counted_at=1970-01-01T00:00:01Z unflushed=0 ' <<<"$LAST_OUT"
check "S2: a number above zero" says 1 UNFLUSHED "$(line "$(obj 2)")"
check "S3: the newest line decides, not an older zero" says 1 UNFLUSHED "$(line "$(obj 0)")"$'\n'"$(line "$(obj 2)")"
check "S4: a failed count after a zero is unknown" says 3 UNKNOWN "$(line "$(obj 0)")"$'\n'"$(line "$UNKNOWN_OBJ")"
check "S4b: a count that named no host is unknown" says 3 UNKNOWN "$(line "$(obj 0)")"$'\n'"$(line reduce_failed)"
check "S5: another host's count is not this host's" says 1 UNFLUSHED "$(line "$(obj 2)")"$'\n'"$(line "$(obj 0 '.host = "web-2"')")"
check "S6: a line that another program printed is no count" says 4 NEVER "$(line "$(obj 0)" github-runner)"
check "S7: no line at all is never counted, not zero" says 4 NEVER ""
check "S8: a failed query is unknown" says 3 UNKNOWN none
check "S9: rows of another shape are unknown" says 3 UNKNOWN '{"error":"x"}'
check "S10: totals that do not add up are unknown" says 3 UNKNOWN "$(line "$(obj 0 '.listed = 9')")"
self_test() { # self_test <rc> <last line> <rows>
  local out rc=0
  printf '%s\n' "$3" > "$T/rows"
  out="$(WFS_TEST=1 WFS_QUERY="$T/query" WFS_ROWS="$T/rows" bash scripts/worktree-flush-status.sh --self-test 2>/dev/null)" || rc=$?
  [[ "$rc" == "$1" && "$out" == "$2" ]]
}
check "S11: self-test: deploy lines come back" self_test 0 FLUSH_STATUS_OK "$(row 'anything')"
check "S12: self-test: a silent log is a failure" self_test 1 "FLUSH_STATUS_FAILED reason=no_deploy_log_lines" ""
check "S13: self-test: rows of other programs prove nothing" self_test 1 "FLUSH_STATUS_FAILED reason=no_deploy_log_lines" "$(row x other)"

echo
echo "test-web-worktree-flush-workflow.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=31
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
