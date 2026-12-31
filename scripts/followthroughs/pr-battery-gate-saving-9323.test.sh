#!/usr/bin/env bash
# pr-battery-gate-saving-9323.test.sh — drives the soak probe through a fake `gh` and pins its exit-code
# contract (0 PASS, 1 FAIL, 2 NOT YET, 3 CANNOT ESTABLISH, 78 xtrace refusal). An exit-code contract
# nothing drives is a comment.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROBE="$REPO_ROOT/scripts/followthroughs/pr-battery-gate-saving-9323.sh"
command -v jq >/dev/null 2>&1 || { echo "jq is required"; exit 2; }
TMP="$(mktemp -d "$TMPDIR/pbg-saving.XXXXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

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
passes=0; fails=0; asserted=0
pass() { passes=$((passes + 1)); asserted=$((asserted + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); asserted=$((asserted + 1)); printf '  FAIL: %s\n' "$1"; }

# --- the fake gh: answers the endpoints the probe reads from $FX/*.json, applying --jq with real jq ---
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'FAKE'
#!/usr/bin/env bash
[ "$1" = "api" ] || exit 64
ep="$2"; shift 2
printf '%s\n' "$ep" >> "$FX/requests.log"
jqx=""; while (( $# )); do if [ "$1" = "--jq" ]; then jqx="$2"; shift; fi; shift; done
[ -f "$FX/SLOW" ] && sleep "${SLOW_S:-1}"   # one second per call: drives the probe's PBG_BUDGET_S wall-deadline cut
case "$ep" in
  repos/*/pulls/9324) f="$FX/pr-9324.json" ;;
  repos/*/pulls/*/files*) n="${ep#*pulls/}"; f="$FX/files-${n%%/*}.json" ;;
  repos/*/pulls?head=*)
    # head-branch resolution: fixture is head-<branch>.json with '/' folded to '_'; an absent fixture
    # is a branch with no PR (empty list), not an API failure. The empty list must flow through the
    # --jq tail below like a real response, so it is materialised rather than printed directly.
    b="${ep##*head=}"; b="${b%%&*}"; b="${b#*:}"
    f="$FX/head-${b//\//_}.json"
    [ -f "$f" ] || { f="$FX/.empty-head.json"; printf '[]\n' > "$f"; } ;;
  repos/*/pulls/*) f="$FX/pr-${ep##*/}.json" ;;
  repos/*/actions/workflows/ci.yml/runs?event=pull_request*page=*)
    pg="${ep##*page=}"; pg="${pg%%&*}"
    if [ "$pg" = 1 ]; then f="$FX/runs.json"
    else f="$FX/runs-p$pg.json"; [ -f "$f" ] || { f="$FX/.empty-runs.json"; printf '{"workflow_runs":[]}\n' > "$f"; }
    fi ;;
  repos/*/actions/workflows/ci.yml/runs?event=pull_request*) f="$FX/runs.json" ;;
  repos/*/actions/workflows/ci.yml/runs?event=push*) f="$FX/push-${ep##*head_sha=}.json" ;;
  repos/*/actions/workflows/ci.yml/runs?event=merge_group*) f="$FX/mg-${ep##*head_sha=}.json" ;;
  repos/*/actions/runs/*/jobs*) r="${ep#*runs/}"; f="$FX/jobs-${r%%/*}.json" ;;
  repos/*/actions/runs/*/artifacts*) r="${ep#*runs/}"; f="$FX/arts-${r%%/*}.json" ;;
  repos/*/actions/artifacts/*/zip) a="${ep#*artifacts/}"; a="${a%%/*}"; f="$FX/art-$a.zip"; [ -f "$f" ] || f="$FX/art-any.zip" ;;
  rate_limit) f="$FX/rate_limit.json" ;;
  *) exit 64 ;;
esac
[ -f "$f" ] || exit 1
# KILL-JOBS: kill the WORKER unit behind this read to simulate a worker dying mid-flight with no
# result file (the missing-row → CANNOT ESTABLISH contract). Verified tree on bash 5.3:
# gh -> timeout -> `$(api)` cmdsub -> `( fn )`-spawned subshells -> worker — the row-owning unit is
# THREE /proc/<pid>/stat field-4 hops above gh's parent (fewer hops only kill the api read, which
# correctly surfaces as a `fail` row instead). Linux-only (/proc); the row is pool-mode only.
if [ -f "$FX/KILL-JOBS" ] && [[ "$ep" == */jobs\?* ]]; then
  wp="$PPID"; hops=0
  while [[ "$wp" =~ ^[0-9]+$ && "$wp" != "$SOLEUR_TEST_SUITE_PID" ]] && (( hops < 3 )); do
    hops=$((hops + 1)); wp="$(cut -d' ' -f4 "/proc/$wp/stat" 2>/dev/null)"
  done
  [[ "$wp" =~ ^[0-9]+$ && "$wp" != "$SOLEUR_TEST_SUITE_PID" ]] && kill -KILL "$wp" 2>/dev/null
fi
if [ -n "$jqx" ]; then jq -r "$jqx" "$f"; else cat "$f"; fi
FAKE
chmod +x "$TMP/bin/gh"

# build_fx <dir> <n-runs> <minutes-per-run> [bot-count] [machinery-count] [escape-pr] [tsv-mode] [arts-per-run]
# tsv-mode: full = the 13 gated skip_suite labels of FULL_LABELS (realized: the full fixture set, PASS), lite = one cheap label
# (realized ~0.18, FAIL under the bar), none = an empty artifact listing (evidence_absent → NOT YET).
# arts-per-run: how many suite-timings-(scripts|scripts-heavy)-N artifacts each run carries (a real run has ~11).
# The full fixture's label set: 13 gated skip_suite labels (a subset of test-all.sh's), one of them
# (apps/web-platform [unit]) unpriced.
FULL_LABELS=("apps/web-platform [unit]" ".github/scripts/test/run-all.sh" "plugins/soleur/test/c4-from-components.test.sh" "scripts/battery-tag-authorship-mutations" "scripts/cf-tunnel-liveness-gate-mutations" "scripts/lint-orphan-test-suites-mutations-a" "scripts/lint-orphan-test-suites-mutations-b" "scripts/orphan-process-reaper-mutations" "scripts/test-all-affected-a" "scripts/test-all-affected-b" "scripts/test-all-affected-c" "scripts/test-all-affected-d" "tests/scripts/registry-gate-mutation-battery")
# price_sum strict|loose <label>... — the expected realized_saving_min of identical runs carrying <label>... once each,
# priced from the committed tables by the probe's pricing code (ms/60000 at %.4f per label, summed at %.4f, then %.1f). strict
# fails on an unpriced label; loose skips it, as the probe does. Derived here so a re-price never re-pins a row.
price_sum() {
  local mode="$1"; shift
  LBL="$(printf '%s\n' "$@")" LC_ALL=C awk -F'\t' -v mode="$mode" '$2 ~ /^[0-9]+$/ { p[$1] = $2 / 60000 }
    END { n = split(ENVIRON["LBL"], L, "\n")
          for (i = 1; i <= n; i++) { if (L[i] == "") continue
            if (!(L[i] in p)) { if (mode == "strict") exit 1; continue }
            s += sprintf("%.4f", p[L[i]]); hit++ }
          if (!hit) exit 1; printf "%.1f", sprintf("%.4f", s) + 0 }' "$REPO_ROOT/scripts/suite-durations.tsv" "$REPO_ROOT/scripts/suite-durations-heavy.tsv"
}
rsm() { printf '%s\n' "$1" | sed -n 's/^realized_saving_min=\([0-9.]*\) .*/\1/p'; }
# the probe's own bar, read rather than restated: an expected rc is derived from it
BAR="$(sed -n 's/^REQUIRED_SAVING_MIN=\([0-9][0-9]*\)$/\1/p' "$PROBE")"
want_rc() { awk -v m="$1" -v r="$BAR" 'BEGIN { exit !(r != "" && m >= r) }' && echo 0 || echo 1; }
build_fx() {
  local fx="$1" n="$2" mins="$3" bots="${4:-0}" mach="${5:-0}" esc="${6:-}" tsv_mode="${7:-full}" arts_n="${8:-1}"
  assert_fixture_dir "$fx"
  mkdir -p "$fx"
  printf '{"merged_at":"2026-10-01T00:00:00Z","merge_commit_sha":"gate"}\n' > "$fx/pr-9324.json"
  printf '{"resources":{"core":{"remaining":4900}}}' > "$fx/rate_limit.json"
  {   # the run's suite-timings artifact: gated skip rows priced by the committed durations TSVs
    local rows=""
    case "$tsv_mode" in
      full) for L in "${FULL_LABELS[@]}"; do rows+="$L\t0\tskip=relevance\n"; done ;;
      lite) rows="plugins/soleur/test/c4-from-components.test.sh\t0\tskip=relevance\n" ;;
      none) : ;;
    esac
    if [ -n "$rows" ]; then
      mkdir -p "$fx/zd"; printf '%b' "$rows" > "$fx/zd/suite-timings.tsv"
      ( cd "$fx/zd" && zip -q "$fx/art-any.zip" suite-timings.tsv )
    fi
  }
  local runs="" i pr sha actor files conc
  for ((i = 1; i <= n; i++)); do
    pr=$((100 + i)); sha="sha$pr"
    actor="User"; (( i <= bots )) && actor="Bot"
    files='[{"filename":"docs/x.md"}]'; (( i > bots && i <= bots + mach )) && files='[{"filename":"scripts/test-all.sh"}]'
    printf '%s\n' "$files" > "$fx/files-$pr.json"
    printf '{"merged_at":"2026-10-02T00:00:00Z","merge_commit_sha":"%s","state":"closed"}\n' "$sha" > "$fx/pr-$pr.json"
    conc="success"; [ "$esc" = "$pr" ] && conc="failure"
    # the push run carries an id so the escape arm can read its jobs (a distinct id from the
    # pull_request run $i — the jobs fixtures are keyed by run id and the two runs are different)
    printf '{"workflow_runs":[{"id":%s,"conclusion":"%s"}]}\n' "$((500000 + i))" "$conc" > "$fx/push-$sha.json"
    # an escape fixture's push run is red on a GATED job — the classifier must find it
    if [ "$esc" = "$pr" ]; then
      jq -n '{jobs:[{name:"test-scripts (3/7)",conclusion:"failure",created_at:"2026-10-02T00:00:00Z",started_at:"2026-10-02T00:00:00Z",completed_at:"2026-10-02T00:30:00Z"}]}' > "$fx/jobs-$((500000 + i)).json"
    fi
    # the run's artifact listing: an empty one for tsv-mode none (evidence_absent), else <arts_n> exactly-named
    # suite-timings-(scripts|scripts-heavy)-N artifacts (the strict selector the probe shares with watch-shard-balance)
    local aj="" an anm
    for ((an = 1; an <= arts_n; an++)); do
      anm="suite-timings-scripts-$an"; (( an > 12 )) && anm="suite-timings-scripts-heavy-$((an - 12))"
      aj="${aj:+$aj,}{\"id\":$((5000 + i * 100 + an)),\"name\":\"$anm\"}"
    done
    [ "$tsv_mode" != none ] && aj="[$aj]" || aj="[]"
    printf '{"artifacts":%s}' "$aj" > "$fx/arts-$i.json"
    # one real job of $mins minutes, one skipped job carrying a huge duration that must NOT count,
    # one test-scripts job with a 10-minute queue wait
    jq -n --argjson m "$mins" '{jobs:[
      {name:"test-scripts (1/7)", conclusion:"success", created_at:"2026-10-02T00:00:00Z", started_at:"2026-10-02T00:10:00Z", completed_at:("2026-10-02T00:10:00Z" | fromdateiso8601 + ($m * 60) | todateiso8601)},
      {name:"skipped-job", conclusion:"skipped", created_at:"2026-10-02T00:00:00Z", started_at:"2026-10-02T00:00:00Z", completed_at:"2026-10-02T09:00:00Z"}]}' > "$fx/jobs-$i.json"
    runs="$runs{\"id\":$i,\"conclusion\":\"success\",\"actor\":{\"type\":\"$actor\"},\"pull_requests\":[{\"number\":$pr}]},"
  done
  printf '{"workflow_runs":[%s]}\n' "${runs%,}" > "$fx/runs.json"
}

# expect <label> <want-rc> <want-text> <fx> [env...]
expect() {
  local label="$1" want="$2" text="$3" fx="$4"; shift 4
  local out rc
  out="$(env FX="$fx" PATH="$TMP/bin:$PATH" GH_TOKEN=x "$@" bash "$PROBE" 2>&1)"; rc=$?
  if [[ "$rc" == "$want" && "$out" == *"$text"* ]]; then pass "$label (rc=$rc)"; else fail "$label: want rc=$want containing '$text', got rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
}

m_want="$(price_sum loose "${FULL_LABELS[@]}")" || m_want=""
if [[ "$BAR" =~ ^[0-9]+$ && "$m_want" =~ ^[0-9]+\.[0-9]$ && "$(want_rc "$m_want")" == 0 ]]; then pass "the full fixture set clears the bar ($m_want >= $BAR suite-min)"
else fail "the full fixture set clears the bar: m_want='$m_want' BAR='$BAR' (REQUIRED_SAVING_MIN= in the probe); every PASS row below depends on it"; fi
build_fx "$TMP/s1" 25 40;           expect "PASS: 25 runs at 40 runner-min (realized: the full fixture set clears the 20-min bar), a skipped job is not counted" 0 "PASS" "$TMP/s1"
if grep -q 'runs/500[0-9]*/jobs' "$TMP/s1/requests.log"; then fail "a green push run issued a jobs read — the jobs read is red-run-only"; else pass "a green push run issues no jobs read (the need_min listing bound holds)"; fi
build_fx "$TMP/s2" 25 70 0 0 "" lite; expect "FAIL: realized saving 0.18 suite-min is under the 20-min bar" 1 "FAIL: mean realized saving" "$TMP/s2"
build_fx "$TMP/s3" 25 40 0 0 110;   expect "FAIL: a green PR whose merge-commit push run is red is an escape" 1 "ESCAPE: PR 110" "$TMP/s3"
build_fx "$TMP/s4" 5 40;            expect "NOT YET: 5 qualifying runs (< 20)" 2 "NOT YET" "$TMP/s4"
build_fx "$TMP/s5" 25 40; printf '{"merged_at":null}\n' > "$TMP/s5/pr-9324.json"
                                    expect "NOT YET: the gate PR is not merged" 2 "not merged" "$TMP/s5"
build_fx "$TMP/s6" 25 40; rm -f "$TMP/s6/runs.json"
                                    expect "CANNOT ESTABLISH: the runs read fails" 3 "CANNOT ESTABLISH" "$TMP/s6"
build_fx "$TMP/s7" 25 40 0 10;      expect "machinery-touching PRs are excluded (25 - 10 = 15 < 20)" 2 "NOT YET: 15" "$TMP/s7"
build_fx "$TMP/s8" 25 40 10;        expect "bot PRs are excluded (25 - 10 = 15 < 20)" 2 "NOT YET: 15" "$TMP/s8"
build_fx "$TMP/s9" 25 40;           expect "an unset GH_TOKEN is CANNOT ESTABLISH, never a pass" 3 "GH_TOKEN is not set" "$TMP/s9" GH_TOKEN=
# --- boundaries and the qualification rules a reviewer found unpinned -----------------------------------
build_fx "$TMP/b1" 20 56;           expect "realized saving at the full fixture set meets the 20-min bar" 0 "PASS" "$TMP/b1"
build_fx "$TMP/b2" 20 56.1 0 0 "" lite; expect "realized saving under the bar FAILs honestly (0.18 suite-min, never a baseline pass)" 1 "FAIL: mean realized saving" "$TMP/b2"
build_fx "$TMP/b3" 19 40;           expect "boundary: 19 qualifying runs is NOT YET" 2 "NOT YET: 19" "$TMP/b3"
build_fx "$TMP/b4" 25 2; sed -i 's/"conclusion":"success"/"conclusion":"failure"/g' "$TMP/b4/runs.json"
                                    expect "red runs are excluded: 25 cheap FAILED runs must not read as a saving" 2 "NOT YET: 0" "$TMP/b4"
build_fx "$TMP/b5" 25 40; for i in $(seq 1 25); do sed -i 's/test-scripts (1\/7)/lint/' "$TMP/b5/jobs-$i.json"; done
                                    expect "a run with no test-scripts job measures nothing and is excluded" 2 "NOT YET: 0" "$TMP/b5"
build_fx "$TMP/b6" 25 40; rm -f "$TMP/b6/push-sha101.json"; printf '{"workflow_runs":[]}\n' > "$TMP/b6/push-sha101.json"
printf '{"workflow_runs":[]}\n' > "$TMP/b6/mg-sha101.json"   # absent push AND absent merge_group: genuinely pending
                                    expect "an absent push run is NOT YET, never 'no escape'" 2 "no completed push or merge_group run" "$TMP/b6"
build_fx "$TMP/b7" 25 40; printf '{"workflow_runs":[{"id":500777,"conclusion":"timed_out"}]}\n' > "$TMP/b7/push-sha102.json"
printf '{"jobs":[{"name":"test-scripts (5/7)","conclusion":"timed_out"}]}' > "$TMP/b7/jobs-500777.json"
                                    expect "a timed_out push run on a green PR is an escape" 1 "ESCAPE: PR 102" "$TMP/b7"
build_fx "$TMP/b7b" 25 40; printf '{"workflow_runs":[{"id":500778,"conclusion":"action_required"}]}\n' > "$TMP/b7b/push-sha103.json"
printf '{"jobs":[{"name":"test-scripts (1/7)","conclusion":"failure"}]}' > "$TMP/b7b/jobs-500778.json"
                                    expect "an action_required push run on a green PR is an escape (the conclusive list's membership is pinned)" 1 "ESCAPE: PR 103" "$TMP/b7b"
# --- Guard Contract rows 2-5 (#9323, Arm A ruling 2026-11-08): a red push run is an ADR-262 R1
# escape only when >=1 failed job is a gated test-scripts* leg; a run red solely on unrelated
# infra jobs is reported, never counted; a jobs read that cannot be established is pending, never ok.
build_fx "$TMP/e2" 25 40 0 0 112; printf '{"jobs":[{"name":"lint-bot-statuses","conclusion":"failure"},{"name":"tenant-integration","conclusion":"failure"}]}' > "$TMP/e2/jobs-500012.json"
                                    expect "a red push run on unrelated jobs only is reported, never an escape" 0 "never an escape" "$TMP/e2"
build_fx "$TMP/e3" 25 40 0 0 115; printf '{"jobs":[{"name":"lint-bot-statuses","conclusion":"failure"},{"name":"test-scripts (2/7)","conclusion":"failure"}]}' > "$TMP/e3/jobs-500015.json"
                                    expect "a gated test-scripts failure beside unrelated reds is still an escape" 1 "ESCAPE: PR 115" "$TMP/e3"
build_fx "$TMP/e4" 25 40 0 0 113; rm -f "$TMP/e4/jobs-500013.json"
                                    expect "a red push run whose jobs read fails is NOT YET, never ok" 2 "no completed push or merge_group run" "$TMP/e4"
build_fx "$TMP/e5" 25 40 0 0 114; printf '{"jobs":[]}' > "$TMP/e5/jobs-500014.json"
                                    expect "a red push run with an empty jobs read is NOT YET, never ok" 2 "no completed push or merge_group run" "$TMP/e5"
build_fx "$TMP/e6" 25 40 0 0 116; printf '{"workflow_runs":[{"conclusion":"failure"}]}\n' > "$TMP/e6/push-sha116.json"
                                    expect "a red push run with no run id is NOT YET, never ok" 2 "no completed push or merge_group run" "$TMP/e6"
build_fx "$TMP/e7" 25 40 0 0 117; printf '{"jobs":[{"name":"lint-bot-statuses","conclusion":"failure"},{"name":"test-scripts (4/7)","conclusion":"cancelled"}]}' > "$TMP/e7/jobs-500017.json"
                                    expect "a red push run whose gated job is cancelled (inconclusive) is NOT YET, never ok and never an escape" 2 "no completed push or merge_group run" "$TMP/e7"
out="$(env FX="$TMP/e7" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 2 && "$out" == *"cancelled/inconclusive"* ]]; then pass "the inconclusive-gated pending row echoes its detail"; else fail "inconclusive-gated pending detail: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
build_fx "$TMP/e8" 25 40 0 0 118; printf '{"jobs":[{"name":"lint-bot-statuses","conclusion":"failure"},{"name":"test-scripts (4/7)","conclusion":null}]}' > "$TMP/e8/jobs-500018.json"
                                    expect "a red push run whose gated job has null conclusion (still in flight at read) is NOT YET, never ok" 2 "no completed push or merge_group run" "$TMP/e8"
# --- Guard Contract: merge_group fallback (#12478, Arm A ruling 2026-11-09) --------------------------------
# A merged qualifying PR whose merge commit carries no conclusive `push` run is classified by the
# `merge_group` ci.yml run on that commit through the SAME classifier — a queue-merged PR's merge
# commit never gets a push run, so push-only evidence pends forever (the shipped defect). The
# `push-*.json` overrides below write the empty list (absent run), never a deleted file (transport
# failure) — matching the b6 idiom.
build_fx "$TMP/mg1" 25 40
printf '{"workflow_runs":[]}\n' > "$TMP/mg1/push-sha101.json"
printf '{"workflow_runs":[{"id":600101,"conclusion":"success"}]}\n' > "$TMP/mg1/mg-sha101.json"
expect "a queue-merged PR with a green merge_group run is ok — verified via the mg run, counted on the note line" 0 "verified via merge_group" "$TMP/mg1"
rm -f "$TMP/mg1/requests.log"   # single-run log for the read-count assertion (expect already ran one sweep)
out="$(env FX="$TMP/mg1" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 0 && "$out" == *"note: 1 qualifying PR(s) verified via merge_group run(s)"* ]]; then
  pass "the via_mg note names the count and the evidence source"
else fail "via_mg note line: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
if [ "$(grep -c 'event=merge_group.*head_sha=sha101' "$TMP/mg1/requests.log")" = "1" ] && [ "$(grep -c 'event=merge_group' "$TMP/mg1/requests.log")" = "1" ]; then
  pass "an absent-push merged PR issues exactly one merge_group read (sha-scoped and sweep-total)"
else fail "mg read count for the absent-push PR: $(grep -c 'event=merge_group' "$TMP/mg1/requests.log") total mg reads"; fi
if grep -q 'event=merge_group' "$TMP/s1/requests.log"; then
  fail "a conclusive push arm issued a merge_group read — the fallback is inconclusive-only"
else pass "conclusive push runs issue no merge_group read (the +1 read is inconclusive-arm only)"; fi
build_fx "$TMP/mg2" 25 40
printf '{"workflow_runs":[]}\n' > "$TMP/mg2/push-sha103.json"
printf '{"workflow_runs":[{"id":600103,"conclusion":"failure"}]}\n' > "$TMP/mg2/mg-sha103.json"
printf '{"jobs":[{"name":"test-scripts (6/7)","conclusion":"failure"}]}' > "$TMP/mg2/jobs-600103.json"
expect "a queue-merged PR whose mg run is red on a gated test-scripts* leg is an escape" 1 "merge-commit merge_group run" "$TMP/mg2"
build_fx "$TMP/mg3" 25 40
printf '{"workflow_runs":[]}\n' > "$TMP/mg3/push-sha104.json"
printf '{"workflow_runs":[{"id":600104,"conclusion":"failure"}]}\n' > "$TMP/mg3/mg-sha104.json"
printf '{"jobs":[{"name":"lint-bot-statuses","conclusion":"failure"},{"name":"tenant-integration","conclusion":"failure"}]}' > "$TMP/mg3/jobs-600104.json"
expect "a queue-merged PR whose mg run is red on non-gated jobs only is unrelated, never an escape" 0 "never an escape" "$TMP/mg3"
build_fx "$TMP/mg4" 25 40
printf '{"workflow_runs":[]}\n' > "$TMP/mg4/push-sha105.json"
# no mg-sha105.json — a MISSING mg fixture is a transport failure (fake gh exits 1), not an empty
# list: the fail row is CANNOT ESTABLISH, never folded into pending (the transport-vs-absent
# distinction the suite already enforces at b6/t1; absent-both pending is pinned at b6 + d3).
expect "absent push AND a failed merge_group read is CANNOT ESTABLISH, never pending" 3 "merge_group run" "$TMP/mg4"
build_fx "$TMP/mg5" 25 40
printf '{"workflow_runs":[]}\n' > "$TMP/mg5/push-sha106.json"
printf '{"workflow_runs":[{"id":600106,"conclusion":"failure"}]}\n' > "$TMP/mg5/mg-sha106.json"
# no jobs-600106.json — the jobs read fails; unreadable red evidence is pending, never ok
expect "a red merge_group run whose jobs read fails is NOT YET, never ok" 2 "no completed push or merge_group run" "$TMP/mg5"
out="$(env FX="$TMP/mg5" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 2 && "$out" == *"jobs read of red merge_group"* ]]; then pass "the mg jobs-read pending row echoes its event and detail"; else fail "mg5 pending detail: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
build_fx "$TMP/mg6" 25 40
printf '{"workflow_runs":[]}\n' > "$TMP/mg6/push-sha107.json"
printf '{"workflow_runs":[{"id":600107,"conclusion":null}]}\n' > "$TMP/mg6/mg-sha107.json"
expect "an in-flight merge_group run (null conclusion) is NOT YET, never 'no escape'" 2 "no completed push or merge_group run" "$TMP/mg6"
build_fx "$TMP/mg7" 25 40
printf '{"workflow_runs":[]}\n' > "$TMP/mg7/push-sha108.json"
printf '{"workflow_runs":[]}\n' > "$TMP/mg7/push-sha109.json"
printf '{"workflow_runs":[{"id":600108,"conclusion":"success"}]}\n' > "$TMP/mg7/mg-sha108.json"
printf '{"workflow_runs":[{"id":600109,"conclusion":"failure"}]}\n' > "$TMP/mg7/mg-sha109.json"
printf '{"jobs":[{"name":"test-scripts (2/7)","conclusion":"failure"}]}' > "$TMP/mg7/jobs-600109.json"
expect "two queue-merged PRs, first mg-green second mg-red-gated: the escape still fires on the second" 1 "ESCAPE: PR 109" "$TMP/mg7"
out="$(env FX="$TMP/mg7" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 1 && "$out" == *"verified via merge_group"* ]]; then
  pass "the green mg member counts via_mg beside the escaping second member"
else fail "mg7 via_mg beside escape: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
build_fx "$TMP/b8" 25 40; bash -c 'FX="'"$TMP/b8"'" PATH="'"$TMP/bin"':$PATH" GH_TOKEN=x bash "'"$PROBE"'"' >/dev/null 2>&1
if grep -q 'created=%3E2026-10-01T00:00:00Z' "$TMP/b8/requests.log" && grep -q 'status=completed' "$TMP/b8/requests.log" && grep -q 'event=pull_request' "$TMP/b8/requests.log"; then
  pass "the runs query is windowed after the merge time, completed and pull_request-only"
else fail "the runs query lost its created=/status=/event= parameters: $(grep 'ci.yml/runs?event=pull_request' "$TMP/b8/requests.log" | head -1)"; fi
# --- ADR-276 S3 (#9728): the draft light run must not move this probe -----------------------------------------------
# With CI_DRAFT_LIGHT on, a draft push's pull_request run concludes `failure` (Option R: the `test` aggregator is red by
# design) and its four heavy families (test-scripts*, test-webplat, shard-totality-mutations) are SKIPPED. Neither the
# baseline mean nor the escape count may see such a run: the probe's own rules (conclusion `success` only, a test-scripts*
# job that actually ran) already exclude it. These rows pin that, so a later edit to either rule cannot turn the soak of
# #9323 into a measurement of the draft policy. add_light <fx> <n-runs> <conclusion> appends <n> light runs for PRs 101..
add_light() {
  local fx="$1" n="$2" conc="$3" i pr
  for ((i = 1; i <= n; i++)); do
    pr=$((100 + i))
    jq -n '{jobs:[
      {name:"test-scripts (1/7)", conclusion:"skipped", created_at:"2026-10-02T00:00:00Z", started_at:"2026-10-02T00:00:00Z", completed_at:"2026-10-02T00:00:00Z"},
      {name:"lint", conclusion:"success", created_at:"2026-10-02T00:00:00Z", started_at:"2026-10-02T00:00:00Z", completed_at:"2026-10-02T10:00:00Z"}]}' > "$fx/jobs-$((900 + i)).json"
    jq --arg c "$conc" --argjson id "$((900 + i))" --argjson pr "$pr" \
      '.workflow_runs += [{id: $id, conclusion: $c, actor: {type: "User"}, pull_requests: [{number: $pr}]}]' "$fx/runs.json" > "$fx/runs.tmp" && mv "$fx/runs.tmp" "$fx/runs.json"
  done
}
build_fx "$TMP/c1" 25 40; add_light "$TMP/c1" 25 failure
                                    expect "S3: 25 failed light draft runs (600 runner-min each, heavy families skipped) leave the informational mean at 40.0 over 25 runs" 0 "qualifying_runs=25 evidenced_runs=25 mean_runner_min=40.0" "$TMP/c1"
build_fx "$TMP/c2" 25 40; add_light "$TMP/c2" 25 success
                                    expect "S3: even a light run reading success is excluded (no test-scripts job ran): still 25 runs, informational mean 40.0" 0 "qualifying_runs=25 evidenced_runs=25 mean_runner_min=40.0" "$TMP/c2"
build_fx "$TMP/c3" 25 40 0 0 110; add_light "$TMP/c3" 25 failure
                                    expect "S3: a real escape (push run red) is still found beside the light runs" 1 "ESCAPE: PR 110" "$TMP/c3"
build_fx "$TMP/c4" 0 40; add_light "$TMP/c4" 25 failure
                                    expect "S3: only failed light runs is NOT YET 0 (they are not a saving, not an escape)" 2 "NOT YET: 0" "$TMP/c4"
# --- pagination + head-branch resolution (the window-starvation fix) --------------------------------
# One runs page is ~24 h of PRs and `pull_requests` is populated only while a PR is open, so a merged
# PR's run needs the pulls?head= lookup. Page 1 here is 100 runs (90 bots + 10 head-resolvable humans);
# page 2 carries 15 runs with the association present. Both halves are needed for a PASS.
job40() { jq -n '{jobs:[{name:"test-scripts (1/7)", conclusion:"success", created_at:"2026-10-02T00:00:00Z", started_at:"2026-10-02T00:10:00Z", completed_at:"2026-10-02T00:50:00Z"}]}'; }
mk_pr_files() {  # <fx> <pr>
  printf '[{"filename":"docs/x.md"}]\n' > "$1/files-$2.json"
  printf '{"merged_at":"2026-10-02T00:00:00Z","merge_commit_sha":"psha%s","state":"closed"}\n' "$2" > "$1/pr-$2.json"
  printf '{"workflow_runs":[{"conclusion":"success"}]}\n' > "$1/push-psha$2.json"
}
build_paged_fx() {  # <fx>
  local fx="$1" i pr runs=""
  assert_fixture_dir "$fx"
  build_fx "$fx" 0 40                     # pr-9324.json; runs.json is overwritten below
  for ((i = 1; i <= 90; i++)); do
    runs="$runs{\"id\":$((90000 + i)),\"conclusion\":\"success\",\"actor\":{\"type\":\"Bot\"},\"pull_requests\":[{\"number\":$((900 + i))}],\"head_branch\":\"bot$i\"},"
  done
  for ((i = 1; i <= 10; i++)); do
    pr=$((300 + i)); mk_pr_files "$fx" "$pr"; job40 > "$fx/jobs-$((70000 + i)).json"
    printf '{"artifacts":[{"id":1,"name":"suite-timings-scripts-1"}]}' > "$fx/arts-$((70000 + i)).json"
    printf '[{"number":%s}]\n' "$pr" > "$fx/head-pb$i.json"
    runs="$runs{\"id\":$((70000 + i)),\"conclusion\":\"success\",\"actor\":{\"type\":\"User\"},\"pull_requests\":[],\"head_branch\":\"pb$i\",\"head_repository\":{\"full_name\":\"jikig-ai/soleur\"}},"
  done
  printf '{"workflow_runs":[%s]}\n' "${runs%,}" > "$fx/runs.json"
  runs=""
  for ((i = 1; i <= 15; i++)); do
    pr=$((400 + i)); mk_pr_files "$fx" "$pr"; job40 > "$fx/jobs-$((80000 + i)).json"
    printf '{"artifacts":[{"id":1,"name":"suite-timings-scripts-1"}]}' > "$fx/arts-$((80000 + i)).json"
    runs="$runs{\"id\":$((80000 + i)),\"conclusion\":\"success\",\"actor\":{\"type\":\"User\"},\"pull_requests\":[{\"number\":$pr}],\"head_branch\":\"pbx$i\"},"
  done
  printf '{"workflow_runs":[%s]}\n' "${runs%,}" > "$fx/runs-p2.json"
}
build_paged_fx "$TMP/pg1"
expect "pagination + head resolution: 10 head-resolved on page 1 + 15 direct on page 2 PASS" 0 "qualifying_runs=25" "$TMP/pg1"
if grep -q 'page=2' "$TMP/pg1/requests.log"; then pass "a full page 1 triggers a page-2 fetch"; else fail "the probe did not paginate past a full page 1"; fi
if grep -q 'pulls?head=' "$TMP/pg1/requests.log"; then pass "merged-PR runs resolve through pulls?head="; else fail "no head-branch PR lookup was issued"; fi
build_fx "$TMP/h1" 20 40
jq '.workflow_runs += [{id:70001,conclusion:"success",actor:{type:"User"},pull_requests:[],head_branch:"merged-a",head_repository:{full_name:"jikig-ai/soleur"}}]
                   | .workflow_runs += [{id:70002,conclusion:"success",actor:{type:"User"},pull_requests:[],head_branch:"no-pr",head_repository:{full_name:"jikig-ai/soleur"}}]
                   | .workflow_runs += [{id:70003,conclusion:"success",actor:{type:"User"},pull_requests:[],head_branch:"fork-br",head_repository:{full_name:"ext-contrib/soleur"}}]' \
   "$TMP/h1/runs.json" > "$TMP/h1/runs.tmp" && mv "$TMP/h1/runs.tmp" "$TMP/h1/runs.json"
printf '[{"number":555}]\n' > "$TMP/h1/head-merged-a.json"
printf '[{"filename":"scripts/test-all.sh"}]\n' > "$TMP/h1/files-555.json"
expect "head resolution: a machinery-touching PR found via head_branch is still excluded" 0 "qualifying_runs=20" "$TMP/h1"
if grep -q 'pulls?head=jikig-ai:merged-a' "$TMP/h1/requests.log"; then pass "the head lookup names owner:branch"; else fail "no head lookup for merged-a: $(cat "$TMP/h1/requests.log")"; fi
if grep -q 'pulls?head=jikig-ai:no-pr' "$TMP/h1/requests.log"; then pass "a branch with no PR gets a lookup, then is skipped"; else fail "no head lookup for no-pr"; fi
if grep -q 'pulls?head=jikig-ai:fork-br' "$TMP/h1/requests.log"; then fail "a fork-head run must never be resolved — its head_branch can collide with a same-repo branch"; else pass "a run whose head_repository is a fork gets no head lookup"; fi
build_fx "$TMP/d1" 20 40
# a qualifying PR closed UNMERGED: no merge commit will ever exist, so it must drop out of the escape
# check rather than pend forever (head-branch resolution makes this state reachable; pre-resolution it
# was not — the association only existed on open PRs). NB: the API still reports the TEST-merge sha in
# merge_commit_sha on closed-unmerged PRs (verified on #11038) — the discriminator is merged_at=null.
printf '{"merged_at":null,"merge_commit_sha":"tms105","state":"closed"}\n' > "$TMP/d1/pr-105.json"
expect "a closed-unmerged qualifying PR drops out of the escape check" 0 "closed unmerged" "$TMP/d1"
build_fx "$TMP/d2" 20 40
# the twin state that must NOT drop and (#12360) must NOT pend either: an OPEN qualifying PR — its
# merge_commit_sha is the test merge and no push run can exist for it, but that absence is EXPECTED
# for an unmerged PR, not missing evidence. It lands in the `open` bucket mirroring `dropped`: a
# note line, pending==0, the verdict stays reachable — and it costs ZERO extra reads (state rides
# the same pulls/N meta read), so no push-run request may be issued for it.
printf '{"merged_at":null,"merge_commit_sha":"tms105","state":"open"}\n' > "$TMP/d2/pr-105.json"
expect "an open qualifying PR lands in the open bucket (note line, pending==0) and the sweep still PASSes" 0 "qualifying PR(s) still open" "$TMP/d2"
out="$(env FX="$TMP/d2" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 0 && "$out" == *"note: 1 qualifying PR(s) still open"* && "$out" != *"no completed push or merge_group run"* ]]; then
  pass "the open bucket removes the PR from pending entirely (no NOT YET line for open PRs)"
else fail "open-PR re-scope: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
if grep -q 'head_sha=tms105' "$TMP/d2/requests.log"; then
  fail "an open PR must not issue a push-run read — its merge_commit_sha is a test merge"
else pass "an open PR issues no push-run read (state rides the existing pulls/N meta read)"; fi
if grep -q 'event=merge_group' "$TMP/d2/requests.log"; then
  fail "an open PR must not issue a merge_group read either — its merge_commit_sha is a test merge"
else pass "an open PR issues no merge_group read (the open bucket's zero-extra-reads contract survives)"; fi
if grep -qE 'page=[2-9]' "$TMP/s1/requests.log"; then fail "a short page 1 must not trigger a second-page fetch"; else pass "a short page 1 (<100 runs) does not paginate"; fi
# --- realized-skip evidence arms (the re-instrument) ----------------------------------------------------
build_fx "$TMP/q1" 25 40; printf '{"resources":{"core":{"remaining":5}}}' > "$TMP/q1/rate_limit.json"
                                    expect "quota cut: remaining=5 under the floor is NOT YET, never a failed read" 2 "NOT YET" "$TMP/q1"
build_fx "$TMP/e1" 25 40 0 0 "" none; expect "missing suite-timings artifact evidence is NOT YET, never FAIL" 2 "NOT YET" "$TMP/e1"
# --- the review-round rows: the real ~15-artifact run shape at K=12+3, cross-artifact dedupe, transport-vs-absent, the
# strict name selector, the hostile branch, the unpriced gated label, the wall deadline ---------------------
build_fx "$TMP/m11" 25 40 0 0 "" full 15
                                    expect "15 suite-timings artifacts per run (the real shape at K=12+3, 16 reads/run): 20 fully evidenced under the 320 cap — the old 60 cap starved this to ~5" 0 "qualifying_runs=25 evidenced_runs=20" "$TMP/m11"
# Two oracles, neither a literal copied from the committed prices: the same fixture with ONE artifact per run (a broken
# dedupe reads 15x on the m11 side only), and that 1-artifact value against price_sum over the fixture's labels (a
# probe whose gated set or pricing drifts moves both runs together and is caught here, #14159 PR 2 review TD-3).
build_fx "$TMP/m1" 25 40 0 0 "" full 1
v1="$(rsm "$(env FX="$TMP/m1" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)")"
out="$(env FX="$TMP/m11" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)"; rc=$?
v15="$(rsm "$out")"
if [[ "$m_want" =~ ^[0-9]+\.[0-9]$ && "$v1" == "$m_want" && "$v15" == "$v1" && "$rc" == "$(want_rc "$m_want")" && "$out" == *"unpriced=apps/web-platform [unit]"* ]]; then
  pass "15-artifact fixture: cross-artifact dedupe holds (realized_saving_min=$v15 equals the 1-artifact value and the priced full set, not 15x it) and the unpriced gated label is named on the status line"
else fail "multi-artifact dedupe/unpriced: want=$m_want (rc=$(want_rc "$m_want")) 1-artifact=$v1 15-artifact=$v15 rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
build_fx "$TMP/dx" 25 40 0 0 "" full 2
mkdir -p "$TMP/dx/zd1" "$TMP/dx/zd2"
# one gated label priced twice in a run — once inside a single artifact and once across two artifacts: dedupe must
# count it once either way (b+b+c / c+d unions to b+c+d; without dedupe it reads 2b+c+d, b+2c+d or 2b+2c+d).
# zd2 also carries a priced label outside the gated set, which the probe must not count.
dx_ungated="scripts/pre-push-ratchet-lane"   # a label, not a file path: a path would add that suite's reads to this one
printf 'scripts/test-all-affected-b\t0\tskip=relevance\nscripts/test-all-affected-b\t0\tskip=relevance\nscripts/test-all-affected-c\t0\tskip=relevance\n' > "$TMP/dx/zd1/suite-timings.tsv"
printf 'scripts/test-all-affected-c\t0\tskip=relevance\nscripts/test-all-affected-d\t0\tskip=relevance\n%s\t0\tskip=relevance\n' "$dx_ungated" > "$TMP/dx/zd2/suite-timings.tsv"
for i in $(seq 1 25); do
  ( cd "$TMP/dx/zd1" && zip -q "$TMP/dx/art-$((5000 + i * 100 + 1)).zip" suite-timings.tsv )
  ( cd "$TMP/dx/zd2" && zip -q "$TMP/dx/art-$((5000 + i * 100 + 2)).zip" suite-timings.tsv )
done
# b+c+d counted once, priced by price_sum; the rc follows the probe's bar rather than assuming it.
dx_want="$(price_sum strict scripts/test-all-affected-b scripts/test-all-affected-c scripts/test-all-affected-d)" || dx_want=""
# What a probe that counts the ungated label prints; if it is the same value, the row would prove nothing.
dx_bad="$(price_sum strict scripts/test-all-affected-b scripts/test-all-affected-c scripts/test-all-affected-d "$dx_ungated")" || dx_bad=""
if [[ "$dx_want" =~ ^[0-9]+\.[0-9]$ && "$dx_bad" =~ ^[0-9]+\.[0-9]$ && "$dx_bad" != "$dx_want" ]]; then
  expect "a skip=relevance row priced in two of a run's artifacts (or twice in one) counts once, and a priced label outside the gated set not at all (b+c+d=$dx_want; $dx_bad = $dx_ungated was counted, more = dedupe broke)" "$(want_rc "$dx_want")" "realized_saving_min=$dx_want " "$TMP/dx"
else fail "dx oracle: b, c, d or $dx_ungated is unpriced in the committed durations tables, or $dx_ungated is too cheap to move the sum (want '$dx_want', with it '$dx_bad')"; fi
build_fx "$TMP/t1" 25 40; rm -f "$TMP/t1/arts-1.json"
                                    expect "a failed artifact LISTING is CANNOT ESTABLISH, never folded into evidence_absent" 3 "CANNOT ESTABLISH" "$TMP/t1"
build_fx "$TMP/n1" 25 40; for i in $(seq 1 25); do printf '{"artifacts":[{"id":%s,"name":"suite-timings-ts"}]}' "$((5000 + i))" > "$TMP/n1/arts-$i.json"; done
                                    expect "a suite-timings-* artifact whose name misses the exact (scripts|scripts-heavy)-N pattern is not evidence" 2 "NOT YET" "$TMP/n1"
build_fx "$TMP/b9" 20 40
jq '.workflow_runs += [{id:70010,conclusion:"success",actor:{type:"User"},pull_requests:[],head_branch:"x;rm -rf /",head_repository:{full_name:"jikig-ai/soleur"}}]' \
   "$TMP/b9/runs.json" > "$TMP/b9/runs.tmp" && mv "$TMP/b9/runs.tmp" "$TMP/b9/runs.json"
expect "a hostile head_branch is never interpolated into a pulls?head= URL (the run is skipped)" 0 "qualifying_runs=20" "$TMP/b9"
if grep -q 'pulls?head=jikig-ai:x' "$TMP/b9/requests.log"; then fail "the hostile branch still got a head lookup"; else pass "the hostile branch got no head lookup"; fi
build_fx "$TMP/w1" 25 40; : > "$TMP/w1/SLOW"
expect "the wall deadline cuts mid-sweep (1 s per call, 10 s budget): NOT YET naming the deadline" 2 "wall deadline" "$TMP/w1" PBG_BUDGET_S=10 SLOW_S=1
out="$(env FX="$TMP/w1" PATH="$TMP/bin:$PATH" GH_TOKEN=x PBG_BUDGET_S=10 SLOW_S=1 bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 2 && "$out" != *"CANNOT ESTABLISH"* ]]; then pass "the deadline cut stays NOT YET, never CANNOT ESTABLISH"; else fail "deadline cut: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
# --- the PBG_UNBOUNDED operator seam (#9323): the local verdict run replaces the wall deadline ------
build_fx "$TMP/u0" 5 40; : > "$TMP/u0/SLOW"
expect "the budgeted path still binds: PBG_BUDGET_S=1 + slow fixture (no PBG_UNBOUNDED) is a wall-deadline NOT YET" 2 "wall deadline" "$TMP/u0" PBG_BUDGET_S=1 SLOW_S=1
# PBG_BUDGET_S=1 pins the distinguishing power: a seam that leaves END at the
# budgeted deadline (or never reads the variable) yields "wall deadline" on
# the first slow read — the negative assertion below fails it.
build_fx "$TMP/u1" 5 40; : > "$TMP/u1/SLOW"
out="$(env FX="$TMP/u1" PATH="$TMP/bin:$PATH" GH_TOKEN=x PBG_UNBOUNDED=1 PBG_BUDGET_S=1 SLOW_S=1 bash "$PROBE" 2>&1)"; rc=$?
if [[ "$out" != *"wall deadline ("* && "$out" == *"operator-local"* ]]; then pass "PBG_UNBOUNDED=1 on the slow fixture: deadline replaced, override marker printed"; else fail "unbounded still cut on the deadline (or no marker): $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
if [[ "$rc" =~ ^[0-2]$ && -n "$out" ]]; then pass "PBG_UNBOUNDED=1 runs the slow sweep to a verdict-path exit (rc=$rc)"; else fail "unbounded exit off the verdict contract: rc=$rc"; fi
build_fx "$TMP/u2" 5 40
expect "PBG_UNBOUNDED=1 bypasses budget validation: PBG_BUDGET_S=301 proceeds to a verdict" 2 "NOT YET: 5" "$TMP/u2" PBG_UNBOUNDED=1 PBG_BUDGET_S=301
expect "the sweeper contract still guards: PBG_BUDGET_S=301 without PBG_UNBOUNDED is CANNOT ESTABLISH" 3 "PBG_BUDGET_S is not an integer" "$TMP/u2" PBG_UNBOUNDED= PBG_BUDGET_S=301
expect "the seam refuses under the sweeper channel: SOLEUR_FT_EARLIEST set-but-empty still reads sweeper-side" 3 "operator-local only" "$TMP/u2" PBG_UNBOUNDED=1 SOLEUR_FT_EARLIEST=
if grep -q 'rate_limit' "$TMP/s1/requests.log"; then pass "the quota preflight reads rate_limit"; else fail "no rate_limit preflight issued"; fi
out="$(env FX="$TMP/s1" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash -x "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 78 ]]; then pass "xtrace with a live GH_TOKEN is refused (rc=78)"; else fail "xtrace refusal: rc=$rc"; fi
# --- #12360: open-bucket composition + the bounded-parallel read phases --------------------------------
build_fx "$TMP/d3" 20 40
# an open qualifying PR beside a MERGED one whose push run is absent: the open bucket must not mask
# real pending — the merged PR still NOT YETs while the open one only notes.
printf '{"merged_at":null,"merge_commit_sha":"tms105","state":"open"}\n' > "$TMP/d3/pr-105.json"
printf '{"workflow_runs":[]}\n' > "$TMP/d3/push-sha106.json"
printf '{"workflow_runs":[]}\n' > "$TMP/d3/mg-sha106.json"   # absent push AND absent merge_group: still pending
expect "open bucket does not mask pending: a merged PR with an absent push run still NOT YETs beside an open PR" 2 "no completed push or merge_group run" "$TMP/d3"
out="$(env FX="$TMP/d3" PATH="$TMP/bin:$PATH" GH_TOKEN=x bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 2 && "$out" == *"qualifying PR(s) still open"* && "$out" == *"no completed push or merge_group run"* ]]; then
  pass "the open note prints beside a real pending NOT YET (open excluded, merged still pends)"
else fail "d3 open+pending mix: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi
# parallel-mode wall row: the SLOW fixture (1 s per fake-gh call) is ~123 serial reads — serial cannot
# fit 60 s; the bounded pool must converge to a real verdict inside the same budget, and the forced-
# serial control (PBG_JOBS=1) must still die on the deadline as NOT YET.
build_fx "$TMP/pw1" 20 40; : > "$TMP/pw1/SLOW"
expect "parallel reads converge under the budget where serial cannot: SLOW fixture PASSes inside PBG_BUDGET_S=60" 0 "PASS" "$TMP/pw1" PBG_BUDGET_S=60 SLOW_S=1
expect "the same fixture forced serial (PBG_JOBS=1) still hits the wall deadline: NOT YET, never a partial verdict" 2 "wall deadline" "$TMP/pw1" PBG_BUDGET_S=60 SLOW_S=1 PBG_JOBS=1
expect "forced serial (PBG_JOBS=1) aggregates identically to the pool: same qualifying/evidenced counts" 0 "qualifying_runs=25 evidenced_runs=25" "$TMP/s1" PBG_JOBS=1
# a worker killed mid-read leaves no result file: the parent must CANNOT ESTABLISH, never silently
# treat the unit as skipped/absent evidence.
build_fx "$TMP/mr1" 20 40; : > "$TMP/mr1/KILL-JOBS"
if (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 1) )); then
  expect "a worker dying without writing its result row is CANNOT ESTABLISH, never a silent skip" 3 "produced no result" "$TMP/mr1"
else
  pass "worker-kill row not applicable on this bash: the pool needs bash>=5.1 (wait -n -p); serial path runs the worker in-process"
fi
# --- PBG_JOBS knob: integer validation (same refuse shape as PBG_BUDGET_S) + the 1-16 clamp -----------
expect "PBG_JOBS=abc is not an integer: CANNOT ESTABLISH" 3 "PBG_JOBS is not an integer" "$TMP/s4" PBG_JOBS=abc
expect "PBG_JOBS=99 clamps to the 16-worker ceiling and the sweep still converges" 0 "16-worker ceiling" "$TMP/s1" PBG_JOBS=99
expect "PBG_JOBS=0 clamps to the serial floor and still converges" 0 "PASS" "$TMP/s1" PBG_JOBS=0
# 08/09 are VALID per the ^[0-9]+$ accept but octal-ambiguous in (( )): the normalize step must make them width 8, never a silent serial degrade
expect "PBG_JOBS=08 normalizes to width 8 (no octal trap) and converges" 0 "PASS" "$TMP/s1" PBG_JOBS=08
out="$(env FX="$TMP/s1" PATH="$TMP/bin:$PATH" GH_TOKEN=x PBG_JOBS=08 bash "$PROBE" 2>&1)"; rc=$?
if [[ "$rc" == 0 && "$out" != *"value too great for base"* && "$out" != *"serial fallback"* ]]; then
  pass "PBG_JOBS=08 emits no octal error and no serial-fallback banner (it runs the pool at width 8)"
else fail "PBG_JOBS=08 octal normalization: rc=$rc: $(printf '%s' "$out" | head -3 | tr '\n' '|')"; fi

printf 'pr-battery-gate-saving-9323: %d passed, %d failed, %d assertion(s) executed\n' "$passes" "$fails" "$asserted"
PBGS_MIN_ASSERTIONS=87
if (( asserted < PBGS_MIN_ASSERTIONS )); then
  printf '[FATAL] assertion floor: executed %d < PBGS_MIN_ASSERTIONS=%d\n' "$asserted" "$PBGS_MIN_ASSERTIONS" >&2
  exit 1
fi
(( fails == 0 )) || exit 1
exit 0
