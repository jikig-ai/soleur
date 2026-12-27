#!/usr/bin/env bash
# Suite for scripts/watch-wallclock-p90-11774.sh — the weekly required-check
# wall-clock p50/p90 probe + bound ratchet (#11774, epic #11556 Lever E). Mock
# `gh` serves workflow-runs-list / check-runs / issue / label verbs and records
# every argv; WATCH_* env seams feed fixture required-checks.txt, bounds TSVs,
# and sample sizes. One scenario per Guard Contract mutation row.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/watch-wallclock-p90-11774.sh"
WF="$SCRIPT_DIR/../.github/workflows/wallclock-p90-watch.yml"

PASS=0; FAIL=0; TOTAL=0
pass() { echo "PASS: $1"; PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); }
fail() { echo "FAIL: $1"; FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); }
fatal() { printf 'FATAL: %s\n' "$*" >&2; exit 2; }
finish() { [[ "$FAIL" -eq 0 ]]; }

pass "self-test" >/dev/null; fail "self-test" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 || "$TOTAL" -ne 2 ]]; then
  printf 'FATAL: verdict helpers are not dispatching\n' >&2; exit 2
fi
PASS=0; FAIL=0; TOTAL=0
if ( FAIL=1; finish ) || ! ( FAIL=0; finish ); then
  printf 'FATAL: finish() does not map FAIL to an exit status\n' >&2; exit 2
fi
if [[ "$(tail -n 1 "${BASH_SOURCE[0]}")" != 'finish || exit 1' ]]; then
  printf 'FATAL: last line is not `finish || exit 1`\n' >&2; exit 2
fi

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

TMPDIR="${TMPDIR:-/var/tmp}"; export TMPDIR
ROOT="$(mktemp -d "${TMPDIR%/}/watch-wallclock-p90.XXXXXXXX")" || fatal "mktemp failed"
assert_fixture_dir "$ROOT"
trap 'rm -rf "$ROOT"' EXIT
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Default small fixture population: three required names keep fixtures legible;
# Guard-2 scenarios rewrite WATCH_REQUIRED per scene.
REQ="$ROOT/required-checks.txt"; assert_fixture_dir "$ROOT"
printf '# fixture required set\n' > "$REQ"
printf 'test\ne2e\ncla-check\n' >> "$REQ"

# Default bounds fixture: tight 600 s bounds so hand-built latencies control the
# verdict deterministically (nearest-rank p90 over the scene's small sample).
BND="$ROOT/bounds.tsv"
printf '# fixture bounds\n' > "$BND"
printf 'test\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' >> "$BND"

N=0; MOCKD=""; OUT=""; ERR=""; RC=0
mkscene() {
  N=$((N + 1)); MOCKD="$ROOT/mock$N"; assert_fixture_dir "$MOCKD"
  mkdir -p "$MOCKD" || fatal "mkdir failed"
  : > "$MOCKD/calls"; : > "$MOCKD/bodies"; : > "$MOCKD/created"; : > "$MOCKD/edited"
  printf '[]' > "$MOCKD/issues.json"
  printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[]}' > "$MOCKD/issue.json"
  cat > "$MOCKD/gh" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCKD/calls"
piped=""
case " $* " in *" --body-file - "*) piped="$(timeout 2 cat)" ;; esac
case "$1" in
  "api")
    ep=""; for a in "$@"; do case "$a" in repos/*) ep="$a" ;; esac; done
    case "$ep" in
      */actions/workflows/*/runs*)
        [[ -f "$MOCKD/fail_runlist" ]] && { echo "gh: boom" >&2; exit 1; }
        ev=""; case "$ep" in *"event="*) ev="${ep#*event=}"; ev="${ev%%&*}" ;; esac
        [[ -f "$MOCKD/runlist_$ev" ]] && cat "$MOCKD/runlist_$ev"; exit 0 ;;
      */check-runs*)
        [[ -f "$MOCKD/fail_api" ]] && { echo "gh: boom" >&2; exit 1; }
        sha="${ep#*/commits/}"; sha="${sha%%/check-runs*}"
        [[ -f "$MOCKD/checks_$sha.json" ]] && cat "$MOCKD/checks_$sha.json" || { echo "gh: no fixture checks $sha" >&2; exit 1; }
        exit 0 ;;
    esac ;;
  "issue")
    case "$2" in
      "list") cat "$MOCKD/issues.json"; exit 0 ;;
      "view") cat "$MOCKD/issue.json"; exit 0 ;;
      "comment") [[ -f "$MOCKD/fail_comment" ]] && { echo "gh: comment boom" >&2; exit 1; }
        printf '%s' "$piped" >> "$MOCKD/bodies"; exit 0 ;;
      "create") printf '%s' "$piped" >> "$MOCKD/created"; printf 'https://example.invalid/i/505\n'; exit 0 ;;
      "edit") printf '%s' "$piped" >> "$MOCKD/edited"; exit 0 ;;
    esac ;;
  "label")
    case "$2" in
      "create") exit 0 ;;
    esac ;;
esac
echo "mock gh: unexpected call: $*" >&2; exit 64
MOCK
  chmod +x "$MOCKD/gh"
}

# seed_run <event> <rid> <sha> <created-iso> <suite-id> : one sampled ci.yml run.
# The workflow-runs list returns id + check_suite_id + head_sha + created_at
# inline — the fixture is the post-jq TSV row the probe reads.
seed_run() {
  local ev="$1" rid="$2" sha="$3" created="$4" suite="$5"
  assert_fixture_dir "$MOCKD"
  printf '%s\t%s\t%s\t%s\n' "$rid" "$suite" "$sha" "$created" >> "$MOCKD/runlist_$ev"
}

# seed_checks <sha> <json-array> : the check-runs payload for a head sha.
seed_checks() { assert_fixture_dir "$MOCKD"; printf '{"check_runs":%s}\n' "$2" > "$MOCKD/checks_$1.json"; }

# cr <name> <conclusion> <suite-id> <started> <completed> : one check-run object.
cr() { printf '{"name":"%s","conclusion":%s,"check_suite":{"id":%s},"started_at":%s,"completed_at":%s}' \
  "$1" "$2" "$3" "$4" "$5"; }

run() {
  OUT=""; ERR=""; RC=0
  local o="$MOCKD/stdout" e="$MOCKD/stderr"
  ( cd "$REPO_ROOT" && env "PATH=$MOCKD:$PATH" "MOCKD=$MOCKD" GH_REPO=jikig-ai/soleur \
      WATCH_SAMPLE="${WSAMP:-10}" WATCH_REQUIRED="$REQ" WATCH_BOUNDS="$BND" \
      bash "$SUT" "$@" ) > "$o" 2> "$e"
  RC=$?; OUT="$(cat "$o")"; ERR="$(cat "$e")"
}
iso_plus() { local t; t="$(date -u -d "$1" +%s)"; date -u -d "@$((t + $2))" +%FT%TZ; }
ncalls() { grep -c "^$1" "$MOCKD/calls" || true; }
sentinel_of() { grep -oE 'drift=[0-9a-f]{40}' "$1" | tail -1; }

# A compact green fixture: one PR run + one MQ run, every required check green
# with latency 300 s (well inside every 600 s bound) -> zero findings.
seed_green_scene() {
  seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
  seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
  seed_run merge_group 201 sham1 "2026-11-02T09:00:00Z" 9003
  seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"')]"
}

# ---- G1-1: one (check, surface) p90 above bound x (1+margin) -> exit 1 -------
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_run pull_request 102 shap2 "2026-11-02T08:10:00Z" 9011
# test latencies 300 s then 5000 s -> p90 = 5000 > 600*1.3 = 780
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
seed_checks shap2 "[$(cr test '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T09:33:20Z"'),$(cr e2e '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9012 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"')]"
seed_run merge_group 201 sham1 "2026-11-02T09:00:00Z" 9003
seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"')]"
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 1 && "$body" == *'- breach: `test` (`pull_request`)'* \
   && "$body" == *'<!-- wallclock-p90-watch:v1 drift='* \
   && "$(ncalls 'issue create')" -eq 1 ]] \
  && pass "G1-1 breaching p90 -> exit 1, finding names (test, pull_request) anchored" \
  || fail "G1-1 (rc=$RC creates=$(ncalls 'issue create'))"
[[ "$body" != *"e2e pull_request"* ]] \
  && pass "G1-1b in-bound check is not flagged" || fail "G1-1b"
# aggregate-only: no run id or head sha anywhere in the posted report
[[ "$body" != *"shap"* && "$body" != *" 101"* && "$body" != *" 102"* ]] \
  && pass "G1-1c report carries no run ids / head shas (ADR-057)" || fail "G1-1c"

# ---- G1-2: empty bounds TSV -> RED, never "0 checked" ------------------------
mkscene; seed_green_scene
printf '# empty fixture bounds\n' > "$BND"
run
[[ "$RC" -eq 1 && "$OUT$ERR$(cat "$MOCKD/created" 2>/dev/null)" == *"unbound"* ]] \
  && pass "G1-2 empty bounds TSV -> exit 1, every required context unbound" || fail "G1-2 (rc=$RC)"
# restore
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- G1-3: two breaching (check, surface) pairs -> both named -----------------
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_run pull_request 102 shap2 "2026-11-02T08:10:00Z" 9011
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
seed_checks shap2 "[$(cr test '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T09:33:20Z"'),$(cr e2e '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9012 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"')]"
seed_run merge_group 201 sham1 "2026-11-02T09:00:00Z" 9003
seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T10:25:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"')]"
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 1 && "$body" == *'- breach: `test` (`pull_request`)'* \
   && "$body" == *'- breach: `e2e` (`merge_group`)'* ]] \
  && pass "G1-3 two breaching pairs both named in one flagged set" || fail "G1-3 (rc=$RC)"

# ---- G1-4: bound row removed for a required context -> unbound finding -------
mkscene; seed_green_scene
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 1 && "$OUT$ERR$(cat "$MOCKD/created")" == *"cla-check"* ]] \
  && pass "G1-4 required context with no bound row -> unbound finding" || fail "G1-4 (rc=$RC)"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- G1-5: p90 above bound but within margin band -> PASS --------------------
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_run pull_request 102 shap2 "2026-11-02T08:10:00Z" 9011
# test latencies 300 then 750: bound 600 < p90 750 < 600*1.3=780 -> inside band
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
seed_checks shap2 "[$(cr test '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:22:30Z"'),$(cr e2e '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9012 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"')]"
seed_run merge_group 201 sham1 "2026-11-02T09:00:00Z" 9003
seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"')]"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "G1-5 p90 inside the margin band -> PASS (margin is load-bearing)" || fail "G1-5 (rc=$RC)"

# ---- G1-6: missing timestamps -> excluded, n drops, no breach no credit ------
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_run pull_request 102 shap2 "2026-11-02T08:10:00Z" 9011
# run 102's test carries null timestamps -> excluded; n=1 not 2; e2e/cla lat=300
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
seed_checks shap2 "[$(cr test '"success"' 9011 'null' 'null'),$(cr e2e '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9012 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"')]"
seed_run merge_group 201 sham1 "2026-11-02T09:00:00Z" 9003
seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"')]"
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 ]] || fail "G1-6 (rc=$RC, expected 0)"
[[ "$body" == *'`test` | pull_request | 1'* ]] \
  && pass "G1-6 null-timestamp check run excluded; n drops to 1" || fail "G1-6 body=$(grep -c 'pull_request | 1' <<<"$body")"

# ---- G1-7: identical flagged set -> no repost, body still rewrites -----------
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_run pull_request 102 shap2 "2026-11-02T08:10:00Z" 9011
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
seed_checks shap2 "[$(cr test '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T09:33:20Z"'),$(cr e2e '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9012 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"')]"
seed_run merge_group 201 sham1 "2026-11-02T09:00:00Z" 9003
seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"')]"
run; sha="$(sentinel_of "$MOCKD/created")"; [[ -n "$sha" ]] || fatal "G1-7 setup: no sentinel"
[[ "$RC" -eq 1 ]] || fatal "G1-7 setup: expected breach rc=1, got $RC"
# Replay the created body back as the live tracker; second run must not repost
# the identical flagged set, but the body rewrite (issue edit) still happens.
python3 -c 'import json,sys; print(json.dumps({"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":open(sys.argv[1]).read(),"comments":[]}))' \
  "$MOCKD/created" > "$MOCKD/issue.json"
printf '[{"number":505,"title":"ci-wallclock-p90: required-check wall-clock report","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
: > "$MOCKD/calls"
run
[[ "$RC" -eq 1 && "$(ncalls 'issue comment')" -eq 0 && "$(ncalls 'issue edit')" -eq 1 \
   && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "G1-7 identical flagged set: no repost, body still rewritten" \
  || fail "G1-7 (rc=$RC comments=$(ncalls 'issue comment') edits=$(ncalls 'issue edit'))"

# ---- G1-8: no green runs listed at all -> exit 0 with a no-data report -------
# Zero listed runs is the reported missing-data state. (A surface that lists
# runs but resolves zero samples is NOT this case — see G3-1.)
mkscene
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && ("$body" == *"No qualifying samples"* || "$OUT" == *"No qualifying samples"*) \
   && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "G1-8 zero listed runs -> exit 0 no-data report, never a ratchet fail" \
  || fail "G1-8 (rc=$RC)"

# ---- G2-1: required-checks.txt +1 row with no bound -> unbound finding -------
# The new gate DOES produce check-runs (seeded below) — isolating the unbound
# arm from the unmeasured arm that would otherwise fire on a zero-sample name.
mkscene; seed_green_scene
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr brand-new-gate '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"'),$(cr brand-new-gate '"success"' 9003 '"2026-11-02T09:01:00Z"' '"2026-11-02T09:05:00Z"')]"
printf 'brand-new-gate\n' >> "$REQ"
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 1 && "$body" == *'- unbound: `brand-new-gate`'* \
   && "$body" != *'- unmeasured: `brand-new-gate`'* ]] \
  && pass "G2-1 added required row w/o bound -> unbound finding names it (unmeasured isolated)" \
  || fail "G2-1 (rc=$RC)"
sed -i '/^brand-new-gate$/d' "$REQ"

# ---- G2-2: renamed required row carries no check run -> unmeasured finding ---
mkscene; seed_green_scene
printf 'nonexistent-required-name\n' >> "$REQ"
printf 'nonexistent-required-name\t600\t600\t0.30\n' >> "$BND"
run
[[ "$RC" -eq 1 && "$OUT$ERR$(cat "$MOCKD/created")" == *"nonexistent-required-name"* ]] \
  && pass "G2-2 zero-sample required context reported, not silently dropped" || fail "G2-2 (rc=$RC)"
sed -i '/^nonexistent-required-name$/d' "$REQ"; sed -i '/^nonexistent-required-name\t/d' "$BND"

# ---- G2-3: commented row -> population shrinks by exactly that name ----------
mkscene; seed_green_scene
printf '# fixture required set\ntest\n# e2e\ncla-check\n' > "$REQ"
run --print-report
[[ "$RC" -eq 0 && "$OUT" == *"test"* && "$OUT" == *"cla-check"* && "$OUT" != *"e2e"* ]] \
  && pass "G2-3 commented row leaves the derived population (name-level)" || fail "G2-3"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- G2-4: derivation returns empty while fixture file has rows -> RED -------
mkscene; seed_green_scene
printf '# every row commented\n# test\n# e2e\n' > "$REQ"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "G2-4 empty derived population can never reach a verdict" || fail "G2-4 (rc=$RC)"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- G2-5: non-required check-run names are excluded from measurement --------
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr 'not-a-required-check' '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T09:55:00Z"')]"
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && "$body" != *"not-a-required-check"* ]] \
  && pass "G2-5 non-required check-run name excluded from measurement" || fail "G2-5 (rc=$RC)"

# ---- G3-1: dead surface — listed runs resolve to zero samples -> unsampled ----
# pull_request samples fine; merge_group lists a run whose check-runs ALL fail
# resolution (every check completed before the run was created — a stale batch
# on the same sha). The surface-level `unsampled` finding names the surface;
# it must NOT exit green.
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
seed_run merge_group 201 sham1 "2026-11-02T09:00:00Z" 9003
seed_checks sham1 "[$(cr test '"success"' 9003 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9003 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9004 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 1 && "$body" == *'- unsampled: `merge_group` surface'* \
   && "$body" != *'- unmeasured: `test` (`merge_group`)'* ]] \
  && pass "G3-1 dead surface -> surface-level unsampled finding, exit 1" || fail "G3-1 (rc=$RC)"

# ---- G3-2: mis-shaped check-runs payload counts as a fetch failure ------------
# A 200 response whose body lacks the check_runs key yields zero rows per run;
# every listed run empty -> cannot-establish, exit 3 (not a green window).
mkscene; seed_green_scene
printf '{"runs":[]}\n' > "$MOCKD/checks_shap1.json"
printf '{"runs":[]}\n' > "$MOCKD/checks_sham1.json"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "G3-2 wrong-shape 200 payload is a fetch failure -> exit 3" || fail "G3-2 (rc=$RC)"

# ---- T1: standing tracker lifecycle ------------------------------------------
mkscene; seed_green_scene
run
[[ "$RC" -eq 0 && "$(ncalls 'issue create')" -eq 1 && "$(cat "$MOCKD/created")" == *"required-check wall-clock"* \
   && "$(ncalls 'issue close')" -eq 0 ]] \
  && pass "T1 green run files the standing tracker once, never closes it" || fail "T1 (rc=$RC)"

# ---- T2: foreign-authored same-title issue is never adopted ------------------
mkscene; seed_green_scene
printf '[{"number":505,"title":"ci-wallclock-p90: required-check wall-clock report","author":{"login":"mallory"}}]' > "$MOCKD/issues.json"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue view')" -eq 0 && "$(ncalls 'issue edit')" -eq 0 \
   && "$(ncalls 'issue create')" -eq 1 ]] \
  && pass "T2 foreign-authored same-title issue ignored; watch files its own" || fail "T2"

# ---- T3: duplicate watch-authored trackers warn + lowest number wins ---------
mkscene; seed_green_scene
printf '[{"number":505,"title":"ci-wallclock-p90: required-check wall-clock report","author":{"login":"github-actions"}},{"number":777,"title":"ci-wallclock-p90: required-check wall-clock report","author":{"login":"github-actions[bot]"}}]' > "$MOCKD/issues.json"
run
[[ "$(grep -c '^issue view 505 ' "$MOCKD/calls")" -eq 1 \
   && "$(grep -c '^issue edit 505 ' "$MOCKD/calls")" -eq 1 && "$ERR" == *"::warning::"* ]] \
  && pass "T3 duplicate trackers warn; the lowest number is the tracker" || fail "T3"

# ---- T4: changed flagged set -> comment with new sentinel + body rewrite -----
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
printf '[{"number":505,"title":"ci-wallclock-p90: required-check wall-clock report","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"prior body\\n<!-- wallclock-p90-watch:v1 drift=0000000000000000000000000000000000000001 -->","comments":[]}' > "$MOCKD/issue.json"
# breach: second run's test is slow -> flagged set changed vs sentinel 000...1
seed_run pull_request 102 shap2 "2026-11-02T08:10:00Z" 9011
seed_checks shap2 "[$(cr test '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T09:33:20Z"'),$(cr e2e '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9012 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"')]"
run
newsha="$(sentinel_of "$MOCKD/bodies")"
[[ "$RC" -eq 1 && "$(ncalls 'issue comment')" -eq 1 && "$(ncalls 'issue edit')" -eq 1 \
   && "$newsha" =~ ^drift=[0-9a-f]{40}$ && "$newsha" != "drift=0000000000000000000000000000000000000001" ]] \
  && pass "T4 changed flagged set comments once with a new sentinel; body rewritten" || fail "T4"

# ---- T14: failed drift comment must not burn the sentinel --------------------
# The comment posts BEFORE the body rewrite: a failed comment leaves the OLD
# sentinel in the un-rewritten body, so the next run reposts
# (duplicate-on-failure, never drop-on-failure).
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
printf '[{"number":505,"title":"ci-wallclock-p90: required-check wall-clock report","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"prior body\\n<!-- wallclock-p90-watch:v1 drift=0000000000000000000000000000000000000001 -->","comments":[]}' > "$MOCKD/issue.json"
seed_run pull_request 102 shap2 "2026-11-02T08:10:00Z" 9011
seed_checks shap2 "[$(cr test '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T09:33:20Z"'),$(cr e2e '"success"' 9011 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9012 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"')]"
: > "$MOCKD/fail_comment"
run
[[ "$RC" -eq 1 && "$(ncalls 'issue comment')" -eq 1 && "$(ncalls 'issue edit')" -eq 0 \
   && ! -s "$MOCKD/bodies" && ! -s "$MOCKD/edited" ]] \
  && pass "T14a failed drift comment: body rewrite skipped, sentinel unburned" \
  || fail "T14a (rc=$RC comments=$(ncalls 'issue comment') edits=$(ncalls 'issue edit'))"
rm -f "$MOCKD/fail_comment"; : > "$MOCKD/calls"
run
[[ "$RC" -eq 1 && "$(ncalls 'issue comment')" -eq 1 && "$(ncalls 'issue edit')" -eq 1 \
   && "$(sentinel_of "$MOCKD/bodies")" =~ ^drift=[0-9a-f]{40}$ ]] \
  && pass "T14b next run reposts the drift comment then rewrites the body" || fail "T14b (rc=$RC)"

# ---- T14e: sentinel recovery ignores embedded lookalikes ----------------------
# Only the exact standalone sentinel line is state. Printable sentinel-shaped
# text inside a prior body/comment (for example inside a committed check name)
# is display content and must not burn or spoof dedupe.
mkscene; seed_green_scene
printf '# fixture bounds\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
sha="$(sentinel_of "$MOCKD/created")"; hex="${sha#drift=}"
[[ "$RC" -eq 1 && "$hex" =~ ^[0-9a-f]{40}$ ]] || fatal "T14e setup: no initial sentinel"
python3 - "$MOCKD" "$hex" <<'PY'
import json, sys
mockd, hexsha = sys.argv[1:3]
fake = "prefix <!-- wallclock-p90-watch:v1 drift=" + hexsha + " --> trailing\n"
issue = {"number": 505, "state": "OPEN", "author": {"login": "github-actions"}, "body": fake, "comments": []}
open(mockd + "/issues.json", "w", encoding="utf-8").write(json.dumps([
    {"number": 505, "title": "ci-wallclock-p90: required-check wall-clock report", "author": {"login": "github-actions"}}
]))
open(mockd + "/issue.json", "w", encoding="utf-8").write(json.dumps(issue))
PY
: > "$MOCKD/calls"; : > "$MOCKD/bodies"
run
[[ "$RC" -eq 1 && "$(ncalls 'issue comment')" -eq 1 ]] \
  && pass "T14e embedded sentinel-shaped text does not suppress the drift comment" \
  || fail "T14e (rc=$RC comments=$(ncalls 'issue comment'))"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T14f: CRLF-transported sentinel lines remain exact state ---------------
mkscene; seed_green_scene
printf '# fixture bounds\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
sha="$(sentinel_of "$MOCKD/created")"; hex="${sha#drift=}"
[[ "$RC" -eq 1 && "$hex" =~ ^[0-9a-f]{40}$ ]] || fatal "T14f setup: no initial sentinel"
python3 - "$MOCKD" "$hex" <<'PY'
import json, sys
mockd, hexsha = sys.argv[1:3]
sentinel = "<!-- wallclock-p90-watch:v1 drift=" + hexsha + " -->"
issue = {
    "number": 505,
    "state": "OPEN",
    "author": {"login": "github-actions"},
    "body": "prior body\r\n" + sentinel + "\r\n",
    "comments": [],
}
open(mockd + "/issues.json", "w", encoding="utf-8").write(json.dumps([
    {"number": 505, "title": "ci-wallclock-p90: required-check wall-clock report", "author": {"login": "github-actions"}}
]))
open(mockd + "/issue.json", "w", encoding="utf-8").write(json.dumps(issue))
PY
: > "$MOCKD/calls"; : > "$MOCKD/bodies"
run
[[ "$RC" -eq 1 && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "T14f CRLF sentinel suppresses a duplicate drift comment" \
  || fail "T14f (rc=$RC comments=$(ncalls 'issue comment'))"
[[ "$(ncalls 'issue edit')" -eq 1 ]] \
  && pass "T14g CRLF sentinel run still rewrites the standing body" || fail "T14g"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T13: ci/wallclock-p90 label contract — the digest §6 read's selector ----
mkscene; seed_green_scene
run
[[ "$RC" -eq 0 \
   && "$(grep -c '^label create ci/wallclock-p90 ' "$MOCKD/calls")" -eq 1 \
   && "$(grep -c '^issue create .*--label ci/wallclock-p90' "$MOCKD/calls")" -eq 1 ]] \
  && pass "T13a create path: label created idempotently + --label on the new tracker" \
  || fail "T13a (rc=$RC)"
[[ "$(cat "$MOCKD/created")" == *"Report refreshed: "* ]] \
  && pass "T13c report body carries the 'Report refreshed' staleness line" || fail "T13c"
# Tracker exists but its label was stripped -> the weekly body rewrite re-adds
# it (the digest's label-scoped read must never lose the standing tracker).
mkscene; seed_green_scene
printf '[{"number":505,"title":"ci-wallclock-p90: required-check wall-clock report","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[]}' > "$MOCKD/issue.json"
run
[[ "$RC" -eq 0 && "$(grep -c '^issue edit 505 .*--add-label ci/wallclock-p90' "$MOCKD/calls")" -eq 1 ]] \
  && pass "T13b stripped tracker label self-heals via edit --add-label" || fail "T13b (rc=$RC)"

# ---- T5: malformed bounds rows -> cannot-establish, never silent skip --------
mkscene; seed_green_scene
printf 'test\tnonsense\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5a unparsable bound number -> exit 3" || fail "T5a (rc=$RC)"
printf 'test\t600\t600\te2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5b wrong column count -> exit 3" || fail "T5b (rc=$RC)"
printf 'test\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\ntest\t900\t900\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$ERR" == *"duplicate"* && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5c duplicate bounds row -> exit 3" || fail "T5c (rc=$RC)"
printf 'test\t600\t600\t9999\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5d margin >= 2 (vacuous bound) -> exit 3" || fail "T5d (rc=$RC)"
printf 'test\t600\t600\t0.30\t\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5e trailing-empty 5th column -> exit 3" || fail "T5e (rc=$RC)"
printf '\t#junk\t600\t0.30\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5e2 leading-empty comment-shaped key is not silently skipped" || fail "T5e2 (rc=$RC)"
[[ "$ERR" == *"empty check_name"* ]] \
  && pass "T5e3 leading-empty comment-shaped key is diagnosed" || fail "T5e3"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
mkscene; seed_green_scene
printf '  test\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 0 ]] \
  && pass "T5f leading-whitespace bound key trims before matching" || fail "T5f (rc=$RC)"
: > "$MOCKD/calls"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
printf 'test\t600\tnonsense\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5g nonnumeric MQ bound -> exit 3" || fail "T5g (rc=$RC)"
printf 'test\t600\t0\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5h zero MQ bound -> exit 3" || fail "T5h (rc=$RC)"
printf 'test\t0\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5h2 zero PR bound -> exit 3" || fail "T5h2 (rc=$RC)"
printf 'test\t600\t600\tnonsense\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"
run
[[ "$RC" -eq 3 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "T5i nonnumeric margin -> exit 3" || fail "T5i (rc=$RC)"
python3 - "$BND" <<'PY'
import sys
# A one followed by thousands of zeroes is lexically positive but can wrap to
# zero in a host-width conversion; that shape must not be accepted as zero.
huge = "1" + ("0" * 5000)
rows = "test\t" + huge + "\t600\t0.30\n"
rows += "e2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n"
open(sys.argv[1], "w", encoding="utf-8").write(rows)
PY
run
[[ "$RC" -eq 0 ]] \
  && pass "T5j oversized positive integer PR bound is lexical data, not wrapped zero" || fail "T5j (rc=$RC)"
python3 - "$BND" <<'PY'
import sys
huge = "1" + ("0" * 5000)
rows = "test\t600\t" + huge + "\t0.30\n"
rows += "e2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n"
open(sys.argv[1], "w", encoding="utf-8").write(rows)
PY
run
[[ "$RC" -eq 0 ]] \
  && pass "T5j2 oversized positive integer MQ bound is lexical data, not wrapped zero" || fail "T5j2 (rc=$RC)"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T6: same-sha suites resolve to the SAMPLED run's check suite ------------
# The sha carries two `test` check runs: the sampled run's own suite (green,
# fast) and a retry's suite (slow). The retry's started_at (08:00:30) is
# CLOSER to the run's created_at than the own check's (08:01:00) — if
# nearest-started_at won over own-suite-id, the retry's check would fabricate
# a breach. Own-suite id match must win outright.
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr test '"success"' 9999 '"2026-11-02T08:00:30Z"' '"2026-11-02T09:40:00Z"'),$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "T6 same-sha retry suite: own check_suite.id wins over nearer-started_at, no fabricated breach" || fail "T6 (rc=$RC)"

# ---- T7: a check completed BEFORE the sampled run was created is unresolvable
# (it belongs to an earlier trigger batch on the same sha — a retry sees the
# stale suite). It must not be sampled for THIS run.
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:10:00Z" 9001
# cla-check completed at 08:05 < run created 08:10 -> unresolvable for this run;
# test+e2e green normally. cla-check is then unmeasured -> finding (exit 1).
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:11:00Z"' '"2026-11-02T08:15:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
run
[[ "$RC" -eq 1 && "$OUT$ERR$(cat "$MOCKD/created")" == *"cla-check"* ]] \
  && pass "T7 stale-suite check (completed before run created) is not sampled" || fail "T7 (rc=$RC)"

# ---- T15: two candidates inside the OWN suite -> latest completed wins --------
# A retried run reuses the same check_suite.id and API order is not
# chronological: the EARLIER completion sorts first in the array while the
# LATER one is the live attempt. Array-order-first would hide the breach.
mkscene
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr test '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr test '"success"' 9001 '"2026-11-02T08:30:00Z"' '"2026-11-02T09:30:00Z"'),$(cr e2e '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"'),$(cr cla-check '"success"' 9002 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 1 && "$body" == *'- breach: `test` (`pull_request`)'* ]] \
  && pass "T15 inside the own suite the LATEST completed candidate wins" || fail "T15 (rc=$RC)"

# ---- T8: exit vocabulary ------------------------------------------------------
mkscene; run --bogus
[[ "$RC" -eq 2 && "$ERR" == *"usage:"* && ! -s "$MOCKD/calls" ]] \
  && pass "T8a unknown arg: exit 2 usage, no gh call" || fail "T8a (rc=$RC)"
mkscene; : > "$MOCKD/fail_runlist"; run
[[ "$RC" -eq 3 && "$(ncalls 'issue')" -eq 0 ]] \
  && pass "T8b run-list failure: exit 3" || fail "T8b (rc=$RC)"
mkscene; seed_green_scene; : > "$MOCKD/fail_api"; run
[[ "$RC" -eq 3 && "$(ncalls 'issue')" -eq 0 ]] \
  && pass "T8c check-runs API failure: exit 3" || fail "T8c (rc=$RC)"
mkscene; seed_green_scene
( cd "$REPO_ROOT" && env -u PS4 "PATH=$MOCKD:$PATH" "MOCKD=$MOCKD" GH_REPO=jikig-ai/soleur \
    WATCH_SAMPLE=secretish-value WATCH_REQUIRED="$REQ" WATCH_BOUNDS="$BND" bash -x "$SUT" ) >/dev/null 2>"$MOCKD/stderr"; RC=$?
ERR="$(cat "$MOCKD/stderr")"
if [[ "$(sed -n '1p' "$MOCKD/stderr")" == '+ set -uo pipefail' \
  && "$(sed -n '2p' "$MOCKD/stderr")" == '+ case "$-" in' ]]; then
  pass "T8d0 xtrace's first traced commands are the set-u/refusal prologue"
else
  fail "T8d0 xtrace prologue order: $(sed -n '1,2p' "$MOCKD/stderr" | tr '\n' '|')"
fi
[[ "$RC" -eq 78 && "$ERR" == *"xtrace"* ]] && pass "T8d bash -x refused with exit 78" || fail "T8d (rc=$RC)"
if [[ "$(sed -n '3p' "$MOCKD/stderr")" == '+ printf '\''[FATAL] refusing to run under xtrace: this script holds a live GitHub token and -x would print it (see #7797)\n'\''' \
  && "$(sed -n '4p' "$MOCKD/stderr")" == '[FATAL] refusing to run under xtrace: this script holds a live GitHub token and -x would print it (see #7797)' \
  && "$(sed -n '5p' "$MOCKD/stderr")" == '+ exit 78' \
  && "$(wc -l < "$MOCKD/stderr")" -eq 5 ]]; then
  pass "T8d1 xtrace refusal arm is the exact fixed no-expansion diagnostic before exit"
else
  fail "T8d1 xtrace refusal arm shape drifted: $(sed -n '1,7p' "$MOCKD/stderr" | tr '\n' '|')"
fi
[[ "$ERR" != *"secretish-value"* ]] \
  && pass "T8d1b xtrace refusal does not expand environment-bearing diagnostics" || fail "T8d1b"
if python3 - "$SUT" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
try:
    setu = next(i for i, line in enumerate(lines) if line == "set -uo pipefail")
except StopIteration:
    sys.exit(1)
first_code = next((line.strip() for line in lines[1:] if line.strip() and not line.strip().startswith("#")), "")
if first_code != "set -uo pipefail":
    sys.exit(1)
def next_code(index):
    while index < len(lines):
        stripped = lines[index].strip()
        if stripped and not stripped.startswith("#"):
            return index, stripped
        index += 1
    return len(lines), ""
i, first = next_code(setu + 1)
if first != 'case "$-" in':
    sys.exit(1)
try:
    esac = next(i for i in range(i + 1, len(lines)) if lines[i] == "esac")
except StopIteration:
    sys.exit(1)
_, after = next_code(esac + 1)
sys.exit(0 if after == "export LC_ALL=C" else 1)
PY
then
  pass "T8d2 xtrace refusal is the first command after set -u and precedes LC_ALL"
else
  fail "T8d2 xtrace refusal prologue ordering drifted"
fi
mkscene
( cd "$REPO_ROOT" && env "PATH=$MOCKD:$PATH" "MOCKD=$MOCKD" GH_REPO=jikig-ai/soleur \
    WATCH_SAMPLE='10; rm -rf /' WATCH_REQUIRED="$REQ" WATCH_BOUNDS="$BND" \
    bash "$SUT" ) >/dev/null 2>"$MOCKD/stderr"; RC=$?
ERR="$(cat "$MOCKD/stderr")"
[[ "$RC" -eq 2 && "$ERR" == *"invalid WATCH_SAMPLE"* && ! -s "$MOCKD/calls" ]] \
  && pass "T8e non-numeric WATCH_SAMPLE -> exit 2, no arithmetic, no gh call" || fail "T8e (rc=$RC)"

# ---- T9: --dry-run prints the table, posts nothing ----------------------------
mkscene; seed_green_scene
run --dry-run
[[ "$RC" -eq 0 && "$OUT" == *"test"* && "$OUT" == *"pull_request"* \
   && "$(ncalls 'issue create')" -eq 0 && "$(ncalls 'issue comment')" -eq 0 \
   && "$(ncalls 'issue edit')" -eq 0 && "$(ncalls 'label create')" -eq 0 ]] \
  && pass "T9 --dry-run prints the table and writes nothing (incl. label)" || fail "T9 (rc=$RC)"

# ---- T10: --print-report emits sanitized rows, zero issue calls ---------------
mkscene; seed_green_scene
run --print-report
[[ "$RC" -eq 0 && "$OUT" == *"test"* && "$(ncalls 'issue')" -eq 0 && "$(ncalls 'label create')" -eq 0 ]] \
  && pass "T10 --print-report prints rows, no tracker reads or writes" || fail "T10 (rc=$RC)"

# ---- P1: exact p50/p90 values pin nearest-rank (not a max-mutant) -------------
# test bucket (n=4): latencies 100/200/300/700 -> p50=v[1]=200, p90=v[3]=700
# (at n=4 nearest-rank p90 IS the max — the n=11 bucket is the discriminant).
# e2e bucket (n=11): latencies 100..1100 -> p50=v[5]=600, p90=v[9]=1000;
# a max-equivalent mutant would print 1100 here.
mkscene
lats=(100 200 300 700)
for i in 0 1 2 3; do
  c0="2026-11-02T07:0${i}:00Z"
  seed_run pull_request "40$i" "tsha$i" "$c0" "60$i"
  st="$(iso_plus "$c0" "$((lats[i] - 60))")"; cp="$(iso_plus "$c0" "${lats[i]}")"
  cs="$(iso_plus "$c0" 60)"; cc="$(iso_plus "$c0" 120)"
  seed_checks "tsha$i" "[$(cr test '"success"' "60$i" "\"$st\"" "\"$cp\""),$(cr cla-check '"success"' "60$i" "\"$cs\"" "\"$cc\"")]"
done
for i in $(seq 1 11); do
  c0="2026-11-02T10:00:00Z"
  seed_run pull_request "50$i" "esha$i" "$c0" "70$i"
  st="$(iso_plus "$c0" "$((i * 100 - 60))")"; cp="$(iso_plus "$c0" "$((i * 100))")"
  seed_checks "esha$i" "[$(cr e2e '"success"' "70$i" "\"$st\"" "\"$cp\""),$(cr cla-check '"success"' "70$i" '"2026-11-02T10:00:30Z"' '"2026-11-02T10:01:30Z"')]"
done
WSAMP=20; run --print-report; WSAMP=""
[[ "$RC" -eq 0 \
   && "$(grep -cF $'test\tpull_request\t4\t200\t700\t' <<<"$OUT")" -eq 1 \
   && "$(grep -cF $'e2e\tpull_request\t11\t600\t1000\t' <<<"$OUT")" -eq 1 ]] \
  && pass "P1 exact p50/p90 on 4- and 11-sample buckets pin nearest-rank" || fail "P1 (rc=$RC)"

# ---- T16: hostile bytes in bounds diagnostics are neutralized -----------------
# U+2028/U+2029 and format/control bytes are constructed, never literal source
# characters. Assertions inspect bytes because shell pattern matching cannot
# reliably distinguish the raw separator from its rendered effect.
file_has_hex() { # <file> <hex-bytes>
  python3 - "$1" "$2" <<'PY'
import sys
try:
    data = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(1)
sys.exit(0 if bytes.fromhex(sys.argv[2]) in data else 1)
PY
}

count_lines_starting() { # <file> <prefix> — byte-exact count after LF splitting only
  python3 - "$1" "$2" <<'PY'
import sys
try:
    data = open(sys.argv[1], "rb").read()
except OSError:
    print(0)
    sys.exit(0)
prefix = sys.argv[2].encode("utf-8")
print(sum(1 for line in data.split(b"\n") if line.startswith(prefix)))
PY
}

mkscene; seed_green_scene
python3 - "$BND" <<'PY'
import sys
key = "bad" + chr(0x2028) + "key"
rows = "\t" + key + "\t600\n"  # empty key; the diagnostic interpolates the whole raw line
rows += "test\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n"
open(sys.argv[1], "w", encoding="utf-8").write(rows)
PY
run
[[ "$RC" -eq 3 ]] && pass "T16a malformed row carrying U+2028 exits cannot-establish" || fail "T16a (rc=$RC)"
if file_has_hex "$MOCKD/stderr" e280a8; then
  fail "T16b raw U+2028 survived stderr"
else
  pass "T16b raw U+2028 is absent from stderr"
fi
[[ "$ERR" == *"malformed bounds row"* ]] \
  && pass "T16c malformed-bounds diagnostic remains visible" || fail "T16c"

mkscene; seed_green_scene
python3 - "$BND" <<'PY'
import sys
key = "stale" + chr(0x2029) + chr(0x202e) + chr(0x1b) + "key"
rows = key + "\t600\t600\t0.30\n"
rows += "test\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n"
open(sys.argv[1], "w", encoding="utf-8").write(rows)
PY
run
[[ "$RC" -eq 0 ]] && pass "T16d stale hostile bounds row keeps ordinary verdict semantics" || fail "T16d (rc=$RC)"
bad_bytes=0
for hx in e280a9 e280ae 1b; do
  file_has_hex "$MOCKD/stderr" "$hx" && bad_bytes=$((bad_bytes + 1))
done
[[ "$bad_bytes" -eq 0 ]] \
  && pass "T16e U+2029/bidi/ESC bytes are absent from stale-row stderr" \
  || fail "T16e ($bad_bytes raw byte sequences survived)"
[[ "$ERR" == *"stale bound"* ]] \
  && pass "T16f stale-bound warning remains visible" || fail "T16f"

mkscene; seed_green_scene
printf 'pct%%0Akey\t600\t600\n' > "$BND"
run
[[ "$RC" -eq 3 ]] && pass "T16g percent-digraph malformed key exits cannot-establish" || fail "T16g (rc=$RC)"
if file_has_hex "$MOCKD/stderr" 2532353041; then  # literal %250A after workflow-command escaping
  pass "T16h % in a workflow-command diagnostic is percent-encoded"
else
  fail "T16h stderr did not contain encoded %250A"
fi
if file_has_hex "$MOCKD/stderr" 253041; then    # unencoded %0A digraph
  fail "T16i unencoded %0A digraph survived stderr"
else
  pass "T16i unencoded %0A digraph is absent from stderr"
fi

mkscene; seed_green_scene
python3 - "$BND" <<'PY'
import sys
key = "cr" + chr(0x0d) + "key"
open(sys.argv[1], "w", encoding="utf-8", newline="").write(key + "\t600\t600\n")
PY
run
[[ "$RC" -eq 3 ]] && pass "T16j carriage-return malformed key exits cannot-establish" || fail "T16j (rc=$RC)"
if file_has_hex "$MOCKD/stderr" 0d; then
  fail "T16k raw carriage return survived stderr"
else
  pass "T16k raw carriage return is absent from stderr"
fi
[[ "$ERR" == *"cr key"* ]] \
  && pass "T16l carriage return flattens to a visible space in the workflow-command diagnostic" \
  || fail "T16l"

# Invalid UTF-8 must become replacement text, not round-trip through Python's
# surrogateescape stdin/stdout handling.
mkscene; seed_green_scene
python3 - "$BND" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"\xffbad\t600\t600\n")
PY
run
[[ "$RC" -eq 3 ]] && pass "T20a invalid-UTF8 bounds input exits cannot-establish" || fail "T20a (rc=$RC)"
if file_has_hex "$MOCKD/stderr" ff; then
  fail "T20b raw invalid UTF-8 byte survived stderr"
else
  pass "T20b raw invalid UTF-8 byte is absent from stderr"
fi
[[ "$ERR" == *"bounds TSV is not valid UTF-8"* ]] \
  && pass "T20c invalid UTF-8 input is diagnosed explicitly" || fail "T20c"
[[ ! -s "$MOCKD/calls" && "$ERR" != *"malformed bounds row"* ]] \
  && pass "T20d invalid UTF-8 is rejected before shell row parsing and the first gh API call" || fail "T20d"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

hostile_validation_scene() { # <id> <duplicate|number|margin|zero|arity|empty-key> <expected diagnostic>
  local id="$1" kind="$2" expected="$3"
  mkscene; seed_green_scene
  python3 - "$BND" "$kind" <<'PY'
import sys
path, kind = sys.argv[1:3]
key = "bad" + chr(0x2028) + "key"
if kind == "duplicate":
    rows = key + "\t600\t600\t0.30\n" + key + "\t700\t700\t0.30\n"
elif kind == "number":
    rows = key + "\t600x\t600\t0.30\n"
elif kind == "margin":
    rows = key + "\t600\t600\t2\n"
elif kind == "zero":
    rows = key + "\t000\t600\t0.30\n"
elif kind == "arity":
    rows = key + "\t600\t600\n"
elif kind == "empty-key":
    rows = "\t600\t" + key + "\t0.30\n"
else:
    raise SystemExit(2)
open(path, "w", encoding="utf-8").write(rows)
PY
  run
  [[ "$RC" -eq 3 ]] && pass "$id-1 hostile $kind validation exits cannot-establish" || fail "$id-1 (rc=$RC)"
  if file_has_hex "$MOCKD/stderr" e280a8; then
    fail "$id-2 raw U+2028 survived the $kind diagnostic"
  else
    pass "$id-2 raw U+2028 is absent from the $kind diagnostic"
  fi
  [[ "$ERR" == *"$expected"* && "$ERR" == *"bad key"* ]] \
    && pass "$id-3 hostile $kind diagnostic remains visible and sanitized" || fail "$id-3"
}
hostile_validation_scene T16m duplicate "duplicate bounds row"
hostile_validation_scene T16n number "unparsable number"
hostile_validation_scene T16o margin "vacuous bound"
hostile_validation_scene T16p zero "bound must be > 0"
hostile_validation_scene T16q arity "needs exactly 4 columns"
hostile_validation_scene T16r empty-key "empty check_name"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T17: print-report/report/flagged output is sanitized field-aware --------
# One hostile-but-JSON-representable name is measured and breaches; one ordinary
# visible name is measured. This covers population, aggregate row, flagged-set,
# report-body, and workflow-command output in one behavioral scene.
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
hostile = "h" + chr(0x2028) + "ost" + chr(0x202e) + "ile"
ordinary = "ordinary % visible é"
open(req_path, "w", encoding="utf-8").write(hostile + "\n" + ordinary + "\n")
open(bnd_path, "w", encoding="utf-8").write(
    hostile + "\t10\t10\t0.30\n" + ordinary + "\t600\t600\t0.30\n"
)
def cr(name, suite, started, completed):
    return {"name": name, "conclusion": "success", "check_suite": {"id": suite},
            "started_at": started, "completed_at": completed}
payload = {"check_runs": [
    cr(hostile, 9001, "2026-11-02T08:01:00Z", "2026-11-02T08:05:00Z"),
    cr(ordinary, 9001, "2026-11-02T08:01:00Z", "2026-11-02T08:05:00Z"),
]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run --print-report
[[ "$RC" -eq 0 ]] && pass "T17a hostile print-report scene exits 0 in print mode" || fail "T17a (rc=$RC)"
bad_bytes=0
for stream in stdout stderr; do
  for hx in e280a8 e280ae; do
    file_has_hex "$MOCKD/$stream" "$hx" && bad_bytes=$((bad_bytes + 1))
  done
done
[[ "$bad_bytes" -eq 0 ]] \
  && pass "T17b hostile separator/format bytes are absent from print-report stdout/stderr" \
  || fail "T17b ($bad_bytes raw byte sequences survived)"
[[ "$OUT" == *"h ost ile"* ]] \
  && pass "T17c sanitized hostile name remains readable" || fail "T17c"
[[ "$OUT" == *"ordinary % visible é"* ]] \
  && pass "T17d ordinary percent/space/accented text survives print output" || fail "T17d"
[[ "$(grep -cF $'h ost ile	pull_request	1	300	300	' <<<"$OUT")" -eq 1 ]] \
  && pass "T17e aggregate rows keep structural TSV tabs after sanitization" || fail "T17e"

# ---- T17f: line-leading workflow-command text is neutralized in print output ----
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
name = "::error::forged"
open(req_path, "w", encoding="utf-8").write(name + "\n")
open(bnd_path, "w", encoding="utf-8").write(name + "\t600\t600\t0.30\n")
payload = {"check_runs": [{
    "name": name, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run --print-report
[[ "$RC" -eq 0 ]] && pass "T17f line-leading workflow-command name scene exits 0" || fail "T17f (rc=$RC)"
if python3 - "$MOCKD/stdout" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
neutral = b": :error: :forged"
lines = data.split(b"\n")
sys.exit(0 if b"::" not in data
         and sum(1 for line in lines if line.startswith(neutral)) == 2 else 1)
PY
then
  pass "T17g line-leading workflow-command introducers are broken on population and aggregate rows"
else
  fail "T17g"
fi

# ---- T17h: legacy and whitespace-exposed workflow commands are neutralized ----
# The runner recognizes legacy `##[command]` mid-line, and trims leading Unicode
# whitespace before recognizing `::`. The output boundary must break the
# introducer bytes themselves; denting the line cannot satisfy either shape.
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
legacy = "ordinary ##[stop-commands]pause suffix"
unicode_cmd = chr(0x2000) + "::error::forged"
open(req_path, "w", encoding="utf-8").write(legacy + "\n" + unicode_cmd + "\n")
open(bnd_path, "w", encoding="utf-8").write(
    legacy + "\t600\t600\t0.30\n" + unicode_cmd + "\t600\t600\t0.30\n"
)
def cr(name):
    return {"name": name, "conclusion": "success", "check_suite": {"id": 9001},
            "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z"}
payload = {"check_runs": [cr(legacy), cr(unicode_cmd)]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run --print-report
[[ "$RC" -eq 0 ]] && pass "T17h legacy/Unicode workflow-command scene exits 0" || fail "T17h (rc=$RC)"
if python3 - "$MOCKD/stdout" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
legacy = "ordinary # #[stop-commands]pause suffix".encode()
ucmd = (chr(0x2000) + ": :error: :forged").encode()
sys.exit(0 if b"##[" not in data and b"::" not in data
         and legacy in data and ucmd in data else 1)
PY
then
  pass "T17i legacy and whitespace-exposed workflow-command introducers are absent from print output"
else
  fail "T17i"
fi
[[ "$OUT" == *"ordinary # #[stop-commands]pause suffix"* ]] \
  && pass "T17j neutralized legacy command text remains readable" || fail "T17j"

# ---- T17k: printable Markdown/HTML metacharacters cannot reshape the report ----
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
name = "x | @soleur-ai #1 | `tick` [click](https://evil.example) <b>&\\back"
open(req_path, "w", encoding="utf-8").write(name + "\n")
open(bnd_path, "w", encoding="utf-8").write(name + "\t600\t600\t0.30\n")
payload = {"check_runs": [{
    "name": name, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run
md_body="$(cat "$MOCKD/created" 2>/dev/null)"
[[ "$RC" -eq 0 && -n "$md_body" ]] && pass "T17k Markdown-hostile tracker-body scene exits 0" || fail "T17k (rc=$RC)"
[[ "$md_body" != *"x | @soleur-ai"* ]] \
  && pass "T17l raw table-splitting pipe bytes are absent from the tracker body" || fail "T17l"
[[ "$md_body" == *'| `x \| @soleur-ai #1 \| ˋtickˋ [click](https://evil.example) <b>&\\back` | pull_request |'* ]] \
  && pass "T17m Markdown-hostile name is one code-span table cell with exact pipe/backslash escapes" || fail "T17m"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T18: control bytes in an unbound required name cannot reach body/stdout --
mkscene
python3 - "$REQ" "$BND" <<'PY'
import sys
name = "esc" + chr(0x1b) + "cr" + chr(0x0d) + "name"
open(sys.argv[1], "w", encoding="utf-8").write(name + "\n")
open(sys.argv[2], "w", encoding="utf-8").write("# no matching rows\n")
PY
run
[[ "$RC" -eq 1 && -s "$MOCKD/created" ]] \
  && pass "T18a unbound control-byte name still follows the normal finding path" || fail "T18a (rc=$RC)"
bad_bytes=0
for f in stdout stderr created; do
  for hx in 1b 0d; do
    file_has_hex "$MOCKD/$f" "$hx" && bad_bytes=$((bad_bytes + 1))
  done
done
[[ "$bad_bytes" -eq 0 ]] \
  && pass "T18b ESC/CR bytes are absent from stdout/stderr/tracker body" \
  || fail "T18b ($bad_bytes raw byte sequences survived)"
[[ "$OUT" == *"esc cr name"* ]] \
  && pass "T18c sanitized control-byte name remains readable in the report" || fail "T18c"
run --dry-run
[[ "$RC" -eq 1 && "$OUT" == *"--- would-be comment ---"* ]] \
  && pass "T18d dry-run composes the hostile drift comment path" || fail "T18d (rc=$RC)"
bad_bytes=0
for f in stdout stderr; do
  for hx in 1b 0d; do
    file_has_hex "$MOCKD/$f" "$hx" && bad_bytes=$((bad_bytes + 1))
  done
done
[[ "$bad_bytes" -eq 0 ]] \
  && pass "T18e ESC/CR bytes are absent from the drift-comment output path" \
  || fail "T18e ($bad_bytes raw byte sequences survived)"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T18f: duplicate required names fail closed before measurement ------------
mkscene
python3 - "$REQ" <<'PY'
import sys
name = "bad" + chr(0x2028) + "dupe"
open(sys.argv[1], "w", encoding="utf-8").write(name + "\n" + name + "\n")
PY
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T18f duplicate required names exit before the first gh API call" || fail "T18f (rc=$RC)"
[[ "$ERR" == *"duplicate check name(s)"* ]] \
  && pass "T18g duplicate required names are diagnosed" || fail "T18g"
if file_has_hex "$MOCKD/stderr" e280a8; then
  fail "T18h raw U+2028 survived the duplicate-name diagnostic"
else
  pass "T18h raw U+2028 is absent from the duplicate-name diagnostic"
fi
[[ "$ERR" == *"bad dupe"* ]] \
  && pass "T18i sanitized duplicate name remains visible" || fail "T18i"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- T18j: invalid UTF-8 required input fails closed before measurement --------
mkscene
python3 - "$REQ" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"bad\xffname\n")
PY
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T18j invalid-UTF8 required input exits before the first gh API call" || fail "T18j (rc=$RC)"
[[ "$ERR" == *"required-checks population is not valid UTF-8"* ]] \
  && pass "T18k invalid-UTF8 required input is diagnosed" || fail "T18k"
if file_has_hex "$MOCKD/stderr" ff; then
  fail "T18l raw invalid UTF-8 byte survived stderr"
else
  pass "T18l raw invalid UTF-8 byte is absent from stderr"
fi
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- T19: raw-tab required names fail closed before TSV state -----------------
mkscene
python3 - "$REQ" <<'PY'
import sys
open(sys.argv[1], "w", encoding="utf-8").write("bad\tname\n")
PY
run
[[ "$RC" -eq 3 ]] && pass "T19a raw-tab required name exits cannot-establish" || fail "T19a (rc=$RC)"
[[ ! -s "$MOCKD/calls" ]] \
  && pass "T19b rejection happens before the first gh API call" || fail "T19b"
if file_has_hex "$MOCKD/stderr" 09; then
  fail "T19c raw tab survived the cannot-establish diagnostic"
else
  pass "T19c raw tab is absent from the cannot-establish diagnostic"
fi
[[ "$ERR" == *"contains a TAB in check name(s)"* ]] \
  && pass "T19d tab rejection diagnostic remains visible" || fail "T19d"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- T20e: NUL-bearing required input fails closed before shell key loss ------
mkscene
python3 - "$REQ" <<'PYFIX'
import sys
open(sys.argv[1], "wb").write(b"ab\x00cd\n")
PYFIX
run
[[ "$RC" -eq 3 ]] && pass "T20e NUL-bearing required input exits cannot-establish" || fail "T20e (rc=$RC)"
[[ ! -s "$MOCKD/calls" && "$ERR" == *"required-checks population contains a NUL byte"* ]] \
  && pass "T20f NUL rejection is diagnosed before the first gh API call" || fail "T20f"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- T20g: unterminated final required row fails closed ------------------------
mkscene
printf 'alpha check' > "$REQ"
run
[[ "$RC" -eq 3 ]] && pass "T20g unterminated final required row exits cannot-establish" || fail "T20g (rc=$RC)"
[[ ! -s "$MOCKD/calls" && "$ERR" == *"unterminated final line"* ]] \
  && pass "T20h unterminated final row is diagnosed before the first gh API call" || fail "T20h"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- T20i: NUL-bearing bounds input fails closed before shell key loss --------
mkscene
python3 - "$BND" <<'PYFIX'
import sys
open(sys.argv[1], "wb").write(b"bad\x00key\t600\t600\t0.30\n")
PYFIX
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T20i NUL-bearing bounds input exits before the first gh API call" || fail "T20i (rc=$RC)"
[[ "$ERR" == *"bounds TSV contains a NUL byte"* ]] \
  && pass "T20j bounds NUL rejection is diagnosed" || fail "T20j"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T20u: unterminated final bounds row fails closed -------------------------
mkscene
printf 'test\t600\t600\t0.30' > "$BND"
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T20u unterminated final bounds row exits before the first gh API call" || fail "T20u (rc=$RC)"
[[ "$ERR" == *"bounds TSV has an unterminated final line"* ]] \
  && pass "T20v unterminated final bounds row is diagnosed" || fail "T20v"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T20k: logically accepted but TSV-unrepresentable names fail closed --------
# The leading-# and ASCII-edge-whitespace disjuncts are independent validation
# arms. They are split deliberately: one compound fixture would let either arm
# mask deletion of the other.
mkscene
printf '"#hash-leading"\n' > "$REQ"
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T20k hash-leading logical name exits before the first gh API call" || fail "T20k (rc=$RC)"
[[ "$ERR" == *"check name(s) the bounds TSV cannot represent"* && "$ERR" == *"#hash-leading"* ]] \
  && pass "T20k2 hash-leading offender is diagnosed" || fail "T20k2"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

mkscene
printf '" edge spaced "\n' > "$REQ"
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T20l edge-whitespace logical name exits before the first gh API call" || fail "T20l (rc=$RC)"
[[ "$ERR" == *"check name(s) the bounds TSV cannot represent"* && "$ERR" == *" edge spaced "* ]] \
  && pass "T20l2 edge-whitespace offender is diagnosed" || fail "T20l2"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- T20m: hostile unsupported-name diagnostics sanitize at emission ----------
mkscene
python3 - "$REQ" <<'PY'
import sys
name = " bad" + chr(0x2028) + "key "
open(sys.argv[1], "w", encoding="utf-8").write('"' + name + '"\n')
PY
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T20m hostile unsupported name exits before the first gh API call" || fail "T20m (rc=$RC)"
if file_has_hex "$MOCKD/stderr" e280a8; then
  fail "T20n raw U+2028 survived the unsupported-name diagnostic"
else
  pass "T20n raw U+2028 is absent from the unsupported-name diagnostic"
fi
[[ "$ERR" == *"check name(s) the bounds TSV cannot represent"* && "$ERR" == *"bad key"* ]] \
  && pass "T20o hostile unsupported-name diagnostic remains visible and sanitized" || fail "T20o"

# ---- T20p: hostile hash-leading diagnostics sanitize at emission -------------
mkscene
python3 - "$REQ" <<'PY'
import sys
name = "#bad" + chr(0x2028) + "key"
open(sys.argv[1], "w", encoding="utf-8").write('"' + name + '"\n')
PY
run
[[ "$RC" -eq 3 && ! -s "$MOCKD/calls" ]] \
  && pass "T20p hostile hash-leading name exits before the first gh API call" || fail "T20p (rc=$RC)"
if file_has_hex "$MOCKD/stderr" e280a8; then
  fail "T20q raw U+2028 survived the hash-leading diagnostic"
else
  pass "T20q raw U+2028 is absent from the hash-leading diagnostic"
fi
[[ "$ERR" == *"check name(s) the bounds TSV cannot represent"* && "$ERR" == *"#bad key"* ]] \
  && pass "T20r hostile hash-leading diagnostic remains visible and sanitized" || fail "T20r"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"

# ---- T21: quote-as-syntax required rows measure the logical unquoted name ----
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
logical = "quoted check"
open(req_path, "w", encoding="utf-8").write('"' + logical + '"\n')
open(bnd_path, "w", encoding="utf-8").write(logical + "\t600\t600\t0.30\n")
payload = {"check_runs": [{
    "name": logical, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run --print-report
[[ "$RC" -eq 0 ]] && pass "T21a quoted-population print-report scene exits 0" || fail "T21a (rc=$RC)"
[[ "$(grep -cFx 'quoted check' <<<"$OUT")" -ge 1 ]] \
  && pass "T21b derived population renders the logical unquoted name" || fail "T21b"
[[ "$OUT" != *'"quoted check"'* ]] \
  && pass "T21c quote syntax is not carried into the measured population" || fail "T21c"
[[ "$(count_lines_starting "$MOCKD/stdout" $'quoted check\tpull_request')" -eq 1 ]] \
  && pass "T21d logical unquoted name is matched to check-run samples" || fail "T21d"

# ---- T21e: inline-# required names measure intact -----------------------------
mkscene
hash_name='waiver discipline (issue:#NNN trailer)'
printf '%s\n' "$hash_name" > "$REQ"
printf '%s\t600\t600\t0.30\n' "$hash_name" > "$BND"
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr "$hash_name" '"success"' 9001 '"2026-11-02T08:01:00Z"' '"2026-11-02T08:05:00Z"')]"
run --print-report
[[ "$RC" -eq 0 ]] && pass "T21e inline-# print-report scene exits 0" || fail "T21e (rc=$RC)"
[[ "$(grep -cFx "$hash_name" <<<"$OUT")" -eq 1 ]] \
  && pass "T21f inline-# name is not truncated at the hash" || fail "T21f"
[[ "$(count_lines_starting "$MOCKD/stdout" "$hash_name	pull_request")" -eq 1 ]] \
  && pass "T21g inline-# name is matched to check-run samples intact" || fail "T21g"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T22: carriage returns inside accepted keys stay inside LF-delimited state --
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
hostile = "evil\rrealcheck"
open(req_path, "w", encoding="utf-8", newline="").write(hostile + "\nrealcheck\n")
open(bnd_path, "w", encoding="utf-8", newline="").write(
    hostile + "\t600\t600\t0.30\nrealcheck\t600\t600\t0.30\n"
)
payload = {"check_runs": [{
    "name": hostile, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run --print-report
[[ "$RC" -eq 0 ]] && pass "T22a CR-bearing measured-name print-report scene exits 0" || fail "T22a (rc=$RC)"
[[ "$(count_lines_starting "$MOCKD/stdout" $'realcheck\tpull_request')" -eq 0 ]] \
  && pass "T22b CR cannot forge a sample for the suffix check name" || fail "T22b"
[[ "$(count_lines_starting "$MOCKD/stdout" $'evil realcheck\tpull_request')" -eq 1 ]] \
  && pass "T22c CR-bearing key remains one sanitized aggregate row" || fail "T22c"

# ---- T23: locale-pinned trimming treats Unicode spaces as exact data -----------
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
name = chr(0x2000) + "edge" + chr(0x2000)
open(req_path, "w", encoding="utf-8").write(name + "\n")
open(bnd_path, "w", encoding="utf-8").write(name + "\t600\t600\t0.30\n")
payload = {"check_runs": [{
    "name": name, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
old_lc="${LC_ALL-}"
export LC_ALL=C.UTF-8
run --print-report
if [[ -n "$old_lc" ]]; then export LC_ALL="$old_lc"; else unset LC_ALL; fi
[[ "$RC" -eq 0 ]] && pass "T23a U+2000 scene under caller UTF-8 locale exits 0" || fail "T23a (rc=$RC)"
if python3 - "$MOCKD/stdout" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
prefix = (chr(0x2000) + "edge" + chr(0x2000) + "\tpull_request").encode("utf-8")
sys.exit(0 if sum(1 for line in data.split(b"\n") if line.startswith(prefix)) == 1 else 1)
PY
then
  pass "T23b U+2000-wrapped name is measured as exact data regardless of caller locale"
else
  fail "T23b"
fi
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T23c: ASCII padding and blank rows are parser syntax, not name data ------
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
name = "padded multi word"
open(req_path, "w", encoding="utf-8").write("\n \t \n  " + name + "  \n")
open(bnd_path, "w", encoding="utf-8").write("  " + name + "  \t600\t600\t0.30\n")
payload = {"check_runs": [{
    "name": name, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run --print-report
[[ "$RC" -eq 0 ]] && pass "T23c padded/blank required population scene exits 0" || fail "T23c (rc=$RC)"
[[ "$(grep -cFx 'padded multi word' <<<"$OUT")" -eq 1 ]] \
  && pass "T23d ASCII padding is stripped and whitespace-only rows are skipped" || fail "T23d"
[[ "$(count_lines_starting "$MOCKD/stdout" $'padded multi word\tpull_request')" -eq 1 ]] \
  && pass "T23e padded logical name is matched to check-run samples" || fail "T23e"

# ---- T23f: an unmatched leading quote is exact measurement-key data ------------
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
name = '"unmatched multi word'
open(req_path, "w", encoding="utf-8").write(name + "\n")
open(bnd_path, "w", encoding="utf-8").write(name + "\t600\t600\t0.30\n")
payload = {"check_runs": [{
    "name": name, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
run --print-report
[[ "$RC" -eq 0 ]] && pass "T23f unmatched-quote population scene exits 0" || fail "T23f (rc=$RC)"
[[ "$(grep -cFx '"unmatched multi word' <<<"$OUT")" -eq 1 ]] \
  && pass "T23g unmatched leading quote is preserved in the derived population" || fail "T23g"
[[ "$(count_lines_starting "$MOCKD/stdout" $'"unmatched multi word\tpull_request')" -eq 1 ]] \
  && pass "T23h unmatched-quote key is matched to check-run samples exactly" || fail "T23h"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T24: aggregation reads and writes UTF-8 explicitly under a C locale -----
mkscene
python3 - "$MOCKD" "$REQ" "$BND" <<'PY'
import json, sys
mockd, req_path, bnd_path = sys.argv[1:4]
name = "é-check"
open(req_path, "w", encoding="utf-8").write(name + "\n")
open(bnd_path, "w", encoding="utf-8").write(name + "\t600\t600\t0.30\n")
payload = {"check_runs": [{
    "name": name, "conclusion": "success", "check_suite": {"id": 9001},
    "started_at": "2026-11-02T08:01:00Z", "completed_at": "2026-11-02T08:05:00Z",
}]}
open(mockd + "/checks_shap1.json", "w", encoding="utf-8").write(json.dumps(payload, ensure_ascii=False))
PY
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
( cd "$REPO_ROOT" && env "PATH=$MOCKD:$PATH" "MOCKD=$MOCKD" GH_REPO=jikig-ai/soleur \
    PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 WATCH_REQUIRED="$REQ" WATCH_BOUNDS="$BND" \
    bash "$SUT" --print-report ) >"$MOCKD/stdout" 2>"$MOCKD/stderr"; RC=$?
OUT="$(cat "$MOCKD/stdout")"; ERR="$(cat "$MOCKD/stderr")"
[[ "$RC" -eq 0 ]] && pass "T24a UTF-8 check aggregation exits 0 with Python UTF-8 mode disabled" || fail "T24a (rc=$RC err=$ERR)"
[[ "$(count_lines_starting "$MOCKD/stdout" $'é-check\tpull_request')" -eq 1 ]] \
  && pass "T24b UTF-8 aggregate row survives explicit encoding" || fail "T24b"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T25: threshold comparison is exact decimal arithmetic --------------------
# 45 x 1.4 is exactly 63. Binary floating point represents that product just
# below 63, so an exact boundary must NOT breach.
mkscene
printf 'boundary\n' > "$REQ"
printf 'boundary\t45\t45\t0.4\n' > "$BND"
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr boundary '"success"' 9001 '"2026-11-02T08:00:01Z"' '"2026-11-02T08:01:03Z"')]"
run --dry-run
[[ "$RC" -eq 0 ]] && pass "T25a exact decimal boundary does not breach" || fail "T25a (rc=$RC)"
[[ "$OUT" != *"- breach:"* ]] && pass "T25b exact decimal boundary emits no breach finding" || fail "T25b"

# A high-precision margin below 1 must retain its fractional meaning. Binary
# rounding collapses 1 + 0.99999999999999999999 to exactly 2 and suppresses the
# exact p90=2 breach; integer-scaled decimal comparison must not.
mkscene
printf 'boundary\n' > "$REQ"
printf 'boundary\t1\t1\t0.99999999999999999999\n' > "$BND"
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr boundary '"success"' 9001 '"2026-11-02T08:00:00Z"' '"2026-11-02T08:00:02Z"')]"
run --dry-run
[[ "$RC" -eq 1 ]] && pass "T25c high-precision decimal margin breach exits 1" || fail "T25c (rc=$RC)"
[[ "$OUT$ERR$(cat "$MOCKD/created" 2>/dev/null)" == *"- breach:"* ]] \
  && pass "T25d high-precision decimal margin emits the breach finding" || fail "T25d"

# The schema boundary is exact too: a margin just below 2 is valid even though
# binary floating point rounds it to 2. With bound=1 and p90=2 it remains
# inside the exact 1 x (1 + margin) < 3 threshold.
mkscene
printf 'boundary\n' > "$REQ"
printf 'boundary\t1\t1\t1.99999999999999999999\n' > "$BND"
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr boundary '"success"' 9001 '"2026-11-02T08:00:00Z"' '"2026-11-02T08:00:02Z"')]"
run --dry-run
[[ "$RC" -eq 0 ]] && pass "T25e high-precision margin just below 2 passes schema" || fail "T25e (rc=$RC err=$ERR)"
[[ "$OUT" != *"- breach:"* ]] && pass "T25f high-precision sub-2 margin emits no breach" || fail "T25f"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# The exact-decimal helper's false verdict is stdout data, not exit 1. A python
# failure that merely exits 1 must therefore be cannot-establish, never a
# silent no-breach. The double passes every non-threshold python invocation
# through unchanged.
mkscene
printf 'boundary\n' > "$REQ"
printf 'boundary\t45\t45\t0.4\n' > "$BND"
seed_run pull_request 101 shap1 "2026-11-02T08:00:00Z" 9001
seed_checks shap1 "[$(cr boundary '"success"' 9001 '"2026-11-02T08:00:01Z"' '"2026-11-02T08:01:03Z"')]"
real_python3="$(command -v python3)"
cat > "$MOCKD/python3" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-" && "\$#" -eq 4 ]]; then
  exit 1
fi
exec "$real_python3" "\$@"
EOF
chmod +x "$MOCKD/python3"
run --dry-run
[[ "$RC" -eq 3 ]] && pass "T25g threshold-python exit 1 is cannot-establish, not a false verdict" || fail "T25g (rc=$RC)"
[[ "$ERR" == *"could not evaluate the exact decimal wallclock threshold"* ]] \
  && pass "T25h threshold evaluation failure is diagnosed" || fail "T25h"
printf '# fixture required set\ntest\ne2e\ncla-check\n' > "$REQ"
printf '# fixture bounds\ntest\t600\t600\t0.30\ne2e\t600\t600\t0.30\ncla-check\t600\t600\t0.30\n' > "$BND"

# ---- T11: workflow contract ---------------------------------------------------
[[ -s "$WF" ]] || fatal "workflow missing: $WF"
wf="$(grep -vE '^[[:space:]]*#' "$WF")"
wf_missing=""
grep -qF "cron: '7 9 * * 5'" <<<"$wf" || wf_missing="$wf_missing cron"
grep -qE '^permissions: \{\}' <<<"$wf" || wf_missing="$wf_missing permissions-top"
grep -qE '^      actions: read' <<<"$wf" || wf_missing="$wf_missing actions-read"
grep -qE '^      checks: read' <<<"$wf" || wf_missing="$wf_missing checks-read"
grep -qE '^      contents: read$' <<<"$wf" || wf_missing="$wf_missing contents-read"
grep -qE '^      issues: write$' <<<"$wf" || wf_missing="$wf_missing issues-write"
grep -qF 'group: wallclock-p90-watch' <<<"$wf" || wf_missing="$wf_missing concurrency"
grep -qF 'cancel-in-progress: false' <<<"$wf" || wf_missing="$wf_missing cancel"
grep -qE '^        run: bash scripts/watch-wallclock-p90-11774\.sh' <<<"$wf" || wf_missing="$wf_missing run"
grep -qE 'dry_run' <<<"$wf" || wf_missing="$wf_missing dry_run-input"
grep -qF "github.repository == 'jikig-ai/soleur'" <<<"$wf" || wf_missing="$wf_missing repo-scope"
grep -qF 'timeout-minutes: 15' <<<"$wf" || wf_missing="$wf_missing timeout"
[[ -z "$wf_missing" ]] && pass "T11 workflow contract: cron/permissions/concurrency/repo-scope/dry_run/run line" || fail "T11 missing:$wf_missing"

# ---- T12: observed gh call allowlist ------------------------------------------
bad=0
for d in "$ROOT"/mock*; do
  [[ -s "$d/calls" ]] || continue
  while IFS= read -r line; do
    case "$line" in
      "api "*|"issue list "*|"issue view "*|"issue comment "*|"issue create "*|"issue edit "*|"label create "*) ;;
      *) bad=$((bad + 1)); echo "unexpected call: $line" ;;
    esac
  done < "$d/calls"
done
[[ "$bad" -eq 0 ]] && pass "T12 gh call set is a subset of the allowlist" || fail "T12 ($bad unexpected)"

# Exit-gate check
if [[ -z "${WWP_INJECT_FAIL:-}" ]]; then
  WWP_INJECT_FAIL=1 bash "${BASH_SOURCE[0]}" >/dev/null 2>&1; nested_rc=$?
  [[ "$nested_rc" -eq 1 ]] || { printf 'FATAL: exit gate returned %s with one injected failure\n' "$nested_rc" >&2; exit 2; }
else
  fail "injected failure (exit-gate check)"
fi

echo; echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL"
MIN_ASSERTIONS=169
if [[ "$TOTAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FATAL: assertion floor breached (TOTAL=%s < %s)\n' "$TOTAL" "$MIN_ASSERTIONS" >&2; exit 2
fi
finish || exit 1
