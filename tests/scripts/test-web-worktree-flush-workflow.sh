#!/usr/bin/env bash
# tests/scripts/test-web-worktree-flush-workflow.sh (#12870, ADR-358): the two ways to read the unflushed count.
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
rows="$GH_ROWS"; prog=""; wf=""; limit=20
while [[ $# -gt 0 ]]; do case "$1" in --jq) prog="$2"; shift ;; --workflow) wf="$2"; shift ;; --limit) limit="$2"; shift ;; esac; shift; done
[[ -z "${GH_ONLY:-}" || "$wf" == "$GH_ONLY" ]] || rows='[]'
jq -r --argjson n "$limit" ".[:\$n] | $prog" <<<"$rows"
SH
chmod +x "$T/bin/gh"
clear_rc() { # clear_rc <want rc> <rows> [only this workflow]
  local out rc=0
  out="$(env PATH="$T/bin:$PATH" REPO=o/r GH_ROWS="$2" GH_ONLY="${3:-}" bash "$T/clear.sh" 2>&1)" || rc=$?
  CLEAR_OUT="$out"
  [[ "$rc" == "$1" ]] && { [[ "$1" == 0 ]] || [[ "$(tail -n 1 <<<"$out")" == "VERDICT=UNKNOWN" ]]; }
}
check "W3: finished runs only: go on" clear_rc 0 '[{"status":"completed","databaseId":7}]'
for st in in_progress queued waiting pending requested; do
  check "W3: a $st release stops the count" clear_rc 1 "[{\"status\":\"completed\",\"databaseId\":7},{\"status\":\"$st\",\"databaseId\":8}]" web-platform-release.yml
done
check "W3: the blocking run is named" grep -q 'web-platform-release.yml has an unfinished run (8)' <<<"$CLEAR_OUT"
check "W3: an old unfinished run behind many finished ones is seen" clear_rc 1 \
  "$(jq -nc '[range(49) | {status: "completed", databaseId: .}] + [{status: "waiting", databaseId: 99}]')" web-platform-release.yml
# The list is derived from the group itself, so a workflow that joins it later is asked for here.
members=0
for f in .github/workflows/*.yml; do
  grep -qE '^[[:space:]]+group:[[:space:]]*web-1-swap[[:space:]]*$' "$f" && [[ "$f" != "$WF" ]] || continue
  members=$((members + 1))
  check "W3: an unfinished ${f##*/} stops the count" clear_rc 1 '[{"status":"queued","databaseId":8}]' "${f##*/}"
done
check "W3: every workflow in the list is in the group" test "$members" = "$(grep -oE 'for wf in [^;]+' "$T/clear.sh" | grep -o '\.yml' | grep -c .)"
check "W3: the group has members" test "$members" -ge 6
check "W3: unreadable runs stop the count" clear_rc 1 fail

# --- S: the status script ----------------------------------------------------------------------------------------------------
cat > "$T/query" <<'SH'
#!/usr/bin/env bash
# betterstack-query.sh: a plain substring of the raw line, the newest --limit rows, oldest first.
grep_for="" limit=100 since=""
while [[ $# -gt 0 ]]; do case "$1" in --grep) grep_for="$2" ;; --limit) limit="$2" ;; --since) since="$2" ;; esac; shift 2; done
[[ -f "$WFS_ROWS" && "$since" == 14d ]] || exit 1
jq -c --arg g "$grep_for" 'select((.raw | type) != "string" or (.raw | contains($g)))' "$WFS_ROWS" | tail -n "$limit"
SH
row() { jq -nc --arg i "${2:-ci-deploy}" --arg m "$1" '{dt: "2026-01-01 00:00:00", raw: ({SYSLOG_IDENTIFIER: $i, message: $m} | tojson)}'; }
# shellcheck source=tests/scripts/lib/flush-count-fixture.sh
source tests/scripts/lib/flush-count-fixture.sh || exit 1
obj() { flush_count_fixture ".unflushed = $1 | .clean = 5 - $1" "" "${2:-.}"; } # obj <unflushed> [edit of the object]
line() { row "WORKTREE_FLUSH_COUNT: $1" "${2:-ci-deploy}"; }
UNKNOWN_OBJ="$(flush_count_fixture . timed_out)"
STARTED="$(line '{"host":"web-3","started_at":1900}')"
DEPLOY="$(row 'ACCEPTED: deploy')"
says() { # says <rc> <VERDICT word> <rows, or "none" for a failed query>
  local out rc=0
  : > "$T/rows"; rm -f "$T/rows"
  [[ "$3" == none ]] || printf '%s\n' "$3" > "$T/rows"
  out="$(WFS_TEST=1 WFS_NOW="${WFS_NOW:-2000}" WFS_QUERY="$T/query" WFS_ROWS="$T/rows" bash scripts/worktree-flush-status.sh --host web-3 2>/dev/null)" || rc=$?
  LAST_OUT="$out"
  [[ "$rc" == "$1" && "$(tail -n 1 <<<"$out")" == "VERDICT=$2" ]] && { [[ "$2" != UNKNOWN && "$2" != NEVER ]] || [[ "$out" != *unflushed=* ]]; }
}
check "S1: a zero" says 0 FLUSHED "$(line "$(obj 0)")"
check "S1b: the time of the count is printed" grep -q ' started=1970-01-01T00:16:40Z finished=1970-01-01T00:26:40Z$' <<<"$LAST_OUT"
check "S1c: ignored files remain: not a bare FLUSHED" says 2 FLUSHED_WITH_REMAINDER "$(line "$(obj 0 '.ignored_trees = 4')")"
check "S1d: what remains is named" grep -qx 'remains outside the total: ignored_trees=4' <<<"$LAST_OUT"
WFS_NOW=87400 check "S1e: exactly 24 hours after its start a zero still counts" says 0 FLUSHED "$(line "$(obj 0)")"
WFS_NOW=87401 check "S1f: a second later it is stale" says 5 STALE "$(line "$(obj 0)")"
WFS_NOW=87401 check "S1g: so is a number above zero" says 5 STALE "$(line "$(obj 2)")"
check "S1j: for a host that the endpoint does not reach, a stale answer offers no command" \
  bash -c '[[ "$1" == *"only web-1 today, so web-3 cannot be counted"* && "$1" != *"gh workflow run"* ]]' _ "$LAST_OUT"
printf '%s\n' "$DEPLOY" > "$T/rows"
check "S1k: for web-1 it names the command, and that it needs the owner's go" \
  grep -qx "next: count again (needs the owner's go): gh workflow run web-worktree-flush.yml --ref main -f host=web-1 -f verb=count" \
  <<<"$(WFS_TEST=1 WFS_NOW=2000 WFS_QUERY="$T/query" WFS_ROWS="$T/rows" bash scripts/worktree-flush-status.sh --host web-1 2>/dev/null)"
WFS_NOW=700 check "S1h: a start 300 s ahead is clock skew" says 0 FLUSHED "$(line "$(obj 0)")"
WFS_NOW=699 check "S1i: further ahead proves nothing" says 3 UNKNOWN "$(line "$(obj 0)")"
check "S2: a number above zero" says 1 UNFLUSHED "$(line "$(obj 2)")"
check "S2c: and it says what the next deploy does to them" grep -q 'deploy deletes the copies of older generations' <<<"$LAST_OUT"
check "S2b: the rows are asked for from the start of that count" grep -q -- '--since 1970-01-01T00:16:40Z .*--grep worktree-flush-count-tree' <<<"$LAST_OUT"
check "S3: the newest line decides, not an older zero" says 1 UNFLUSHED "$(line "$(obj 0)")"$'\n'"$(line "$(obj 2)")"
check "S4: a failed count after a zero is unknown" says 3 UNKNOWN "$(line "$(obj 0)")"$'\n'"$(line "$UNKNOWN_OBJ")"
check "S4e: with its cause and its start" grep -qx 'host=web-3 causes=timed_out started=1970-01-01T00:16:40Z' <<<"$LAST_OUT"
check "S4k: and where its causes are explained, and which generation it was" \
  grep -qE '^next: ADR-358 lists what each cause asks for; .* --since 1970-01-01T00:16:40Z .*--grep WORKTREE_FLUSH_ROOT_UNKNOWN$' <<<"$LAST_OUT"
check "S4l: an image without the counter has its own next step" says 3 UNKNOWN "$(line "$(flush_count_fixture . executor_absent)")"
check "S4m: a release, then a count, and what a deploy deletes" grep -q 'release one that has, .*deletes older worktree generations' <<<"$LAST_OUT"
check "S4b: a count that named no host is unknown" says 3 UNKNOWN "$(line "$(obj 0)")"$'\n'"$(line reduce_failed)"
check "S4n: and does not ask for a newer checkout, which cannot help" bash -c '[[ "$1" == *"defect in ci-deploy.sh"* && "$1" != *"update this checkout"* ]]' _ "$LAST_OUT"
check "S4c: a count that only started, after a zero, is unknown" says 3 UNKNOWN "$(line "$(obj 0)")"$'\n'"$STARTED"
check "S4f: it may still run" grep -q 'has no result yet' <<<"$LAST_OUT"
WFS_NOW=6700 check "S4g: at the wrapper's limit it may still run" says 3 UNKNOWN "$STARTED"
check "S4h: and reads so, with the time at which it is stopped" grep -q 'at 1970-01-01T01:51:40Z the host has stopped it' <<<"$LAST_OUT"
WFS_NOW=6701 check "S4i: after it the count is dead" says 3 UNKNOWN "$STARTED"
check "S4j: and the next step is the host's own log" grep -q "ended early, without a result" <<<"$LAST_OUT"
check "S4o: up to the time at which it was dead, so that later runs do not fill the answer" grep -q -- '--since 1970-01-01T00:31:40Z --until 1970-01-01T01:52:40Z' <<<"$LAST_OUT"
check "S4d: another host's start is not this host's" says 0 FLUSHED "$(line "$(obj 0)")"$'\n'"${STARTED/web-3/web-2}"
check "S5: another host's count is not this host's" says 1 UNFLUSHED "$(line "$(obj 2)")"$'\n'"$(line "$(obj 0 '.host = "web-2"')")"
check "S6: a line that another program printed is no count" says 4 NEVER "$DEPLOY"$'\n'"$(line "$(obj 0)" github-runner)"
check "S7: no line at all is never counted, not zero" says 4 NEVER "$DEPLOY"
check "S7b: without any line of the deploy script the log proves nothing" says 3 UNKNOWN ""
check "S8: a failed query is unknown" says 3 UNKNOWN none
check "S9: rows of another shape are unknown" says 3 UNKNOWN '{"error":"x"}'
check "S10: totals that do not add up are unknown" says 3 UNKNOWN "$(line "$(obj 0 '.listed = 9')")"
self_test() { # self_test <rc> <last line> <rows>
  local out rc=0
  printf '%s\n' "$3" > "$T/rows"
  out="$(WFS_TEST=1 WFS_QUERY="$T/query" WFS_ROWS="$T/rows" bash scripts/worktree-flush-status.sh --self-test 2>/dev/null)" || rc=$?
  [[ "$rc" == "$1" && "$out" == "$2" ]]
}
# The real query and its credentials: a stray host in the environment must not reach the call that brings the password.
credentials() {
  mkdir -p "$T/bin"
  printf '#!/bin/bash\nprintf "%%s|" "${BETTERSTACK_QUERY_HOST-unset}" "${BETTERSTACK_QUERY_USERNAME-unset}" "${BETTERSTACK_QUERY_PASSWORD-unset}" >> "%s"\nprintf " %%s" "$@" >> "%s"\n' "$T/seen" "$T/seen" > "$T/bin/doppler"
  chmod +x "$T/bin/doppler"; : > "$T/seen"
  PATH="$T/bin:$PATH" BETTERSTACK_QUERY_HOST=stray.invalid BETTERSTACK_QUERY_USERNAME=stray BETTERSTACK_QUERY_PASSWORD="" \
    bash scripts/worktree-flush-status.sh --host web-3 >/dev/null 2>&1 || true
  grep -q '^unset|unset|unset| run --preserve-env .*--only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD' "$T/seen"
}
check "S14: a stray query host is dropped before Doppler adds the password" credentials
# --- T: words that two files share --------------------------------------------------------------------------------------------
tied() { # every per-row name in the printed query exists where the rows are written
  local out="" name=""
  out="$(source scripts/lib/flush-count-render.sh; flush_count_next FLUSHED_WITH_REMAINDER)"
  [[ "$(grep -o -- '--grep [A-Za-z_-]*' <<<"$out" | grep -c .)" == 3 && "$out" == *" --limit "* ]] || return 1
  for name in $(grep -o -- '--grep [A-Za-z_-]*' <<<"$out" | cut -d' ' -f2); do
    grep -qF -e "op: \"$name\"" -e "$name: " apps/web-platform/server/worktree-flush.ts apps/web-platform/infra/ci-deploy.sh || return 1
  done
}
check "T1: the printed query greps names that the count writes" tied
check "T2: the age of a dead run is the wrapper's limit" \
  bash -c '[[ "$(grep -oE "^MAX_RUN_SECS=[0-9]+" scripts/worktree-flush-status.sh)" == "MAX_RUN_SECS=$(grep -oE "timeout .*[^0-9]4800[^0-9]?" apps/web-platform/infra/ci-deploy-wrapper.sh | grep -oE "4800" | head -1)" ]]'
python3 -I - > "$T/words" <<'PY'
import re
host = open("apps/web-platform/infra/ci-deploy.sh").read()
track = open(".github/actions/dispatch-web-redeploy/track.sh").read()
def cut(start, end): return host[host.index(start):host.index(end, host.index(start))]
root, handler = cut("flush_count_root() {", "\n}\n"), cut('if [[ "$ACTION" == "flush-count" ]]; then\n  _fl_started', "\nfi\n")
words = set(re.findall(r"reason=([a-z_]{4,})", root)) | set(re.findall(r'"([a-z_]+)"', re.search(r"select\(IN\((.*?)\)\)", root).group(1)))
words |= set(re.findall(r'"reason":"([a-z_]+)"', handler)) | set(re.findall(r'final_write_state 1 "([a-z_]+)"', handler)) | set(re.findall(r'else \["([a-z_]+)"\]', host))
words |= {"command_malformed", "flush_count_running", "unhandled", "timeout", "action_unknown", "doppler_unavailable", "doppler_token_missing", "doppler_fetch_failed", "worktrees_luks_not_mounted", "reduce_failed"} | set(re.findall(r"_flush_unknown (flush_count_[a-z]+)", track))
table = open("knowledge-base/engineering/architecture/decisions/ADR-358-unsaved-work-snapshots-in-git-data.md").read().split("## When there is no total")[1].split("\n## ")[0]
print(len(words) >= 33, *sorted(w for w in words if "`%s`" % w not in table))
PY
check "T3: every cause has a row in ADR-358 (missing: $(cat "$T/words"))" grep -qx True "$T/words"
check "S11: self-test: deploy lines come back" self_test 0 FLUSH_STATUS_OK "$(row 'anything')"
check "S12: self-test: a silent log is a failure" self_test 1 "FLUSH_STATUS_FAILED reason=no_deploy_log_lines" ""
check "S13: self-test: rows of other programs prove nothing" self_test 1 "FLUSH_STATUS_FAILED reason=no_deploy_log_lines" "$(row x other)"

echo
echo "test-web-worktree-flush-workflow.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=69
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
