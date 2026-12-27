#!/usr/bin/env bash
# Suite for scripts/watch-shard-balance-11564.sh — the weekly advisory drift
# probe (#11564). Mock-`gh` + fixture timings dirs: the mock serves run-list/
# download/issue verbs and records every argv; the WATCH_* env seams feed a
# synthetic committed durations/manifest base so flagged rows are fixture-made.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/watch-shard-balance-11564.sh"
WF="$SCRIPT_DIR/../.github/workflows/shard-balance-watch.yml"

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
ROOT="$(mktemp -d "${TMPDIR%/}/watch-shard-balance.XXXXXXXX")" || fatal "mktemp failed"
assert_fixture_dir "$ROOT"
trap 'rm -rf "$ROOT"' EXIT
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Committed-base fixture shared by all scenarios (legs 1-2; predicted legs are
# perfectly balanced at 7444ms so the predicted-ratio never fires here).
BASE="$ROOT/base"; mkdir -p "$BASE"; assert_fixture_dir "$BASE"
printf 'f-floor-big\t1222\tfloor\nf-floor-big2\t1222\tfloor\nf-floor-never\t1222\tfloor\nf-floor-sub\t1222\tfloor\nf-meas-x\t5000\tmeasured\nf-meas-y\t5000\tmeasured\n' \
  > "$BASE/durations.tsv"
{ printf '# fixture incumbent\n# n=2\n'
  printf 'f-floor-big\t1\nf-floor-big2\t1\nf-floor-never\t2\nf-floor-sub\t2\nf-meas-x\t1\nf-meas-y\t2\n'; } > "$BASE/manifest.tsv"

N=0; MOCKD=""; OUT=""; ERR=""; RC=0
mkscene() {
  N=$((N + 1)); MOCKD="$ROOT/mock$N"; assert_fixture_dir "$MOCKD"
  mkdir -p "$MOCKD/artifacts" || fatal "mkdir failed"
  : > "$MOCKD/calls"; : > "$MOCKD/bodies"; : > "$MOCKD/created"; : > "$MOCKD/closed"
  printf '101\n' > "$MOCKD/run_ids"
  printf '[]' > "$MOCKD/issues.json"
  printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[]}' > "$MOCKD/issue.json"
  cat > "$MOCKD/gh" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCKD/calls"
piped=""
case " $* " in *" --body-file - "*) piped="$(timeout 2 cat)" ;; esac
case "$1 $2" in
  "run list")
    [[ -f "$MOCKD/runlist_fail" ]] && { echo "gh: boom" >&2; exit 1; }
    lim="" prev=""
    for a in "$@"; do
      [[ "$prev" == "-L" ]] && lim="$a"
      prev="$a"
    done
    if [[ "$lim" =~ ^[0-9]+$ ]]; then
      head -n "$lim" "$MOCKD/run_ids"
    else
      cat "$MOCKD/run_ids"
    fi
    exit 0 ;;
  "run download")
    rid="$3"; dest=""
    prev=""; for a in "$@"; do [[ "$prev" == "-D" ]] && dest="$a"; prev="$a"; done
    [[ -n "$dest" && -d "$MOCKD/artifacts/$rid" ]] || exit 1
    mkdir -p "$dest"; cp -r "$MOCKD/artifacts/$rid/." "$dest"; exit 0 ;;
  "issue list") cat "$MOCKD/issues.json"; exit 0 ;;
  "issue view") cat "$MOCKD/issue.json"; exit 0 ;;
  "issue comment") printf '%s' "$piped" >> "$MOCKD/bodies"; exit 0 ;;
  "issue create")
    printf '%s' "$piped" >> "$MOCKD/created"; printf 'https://example.invalid/i/505\n'; exit 0 ;;
  "issue close") printf '%s\n' "$*" >> "$MOCKD/closed"; exit 0 ;;
esac
echo "mock gh: unexpected call: $*" >&2; exit 64
MOCK
  chmod +x "$MOCKD/gh"
}

# seed_run <rid> <artifact-dir> : writes suite-timings.tsv with stdin content.
seed() {
  local rid="$1" adir="$2"; assert_fixture_dir "$MOCKD/artifacts/$rid"
  mkdir -p "$MOCKD/artifacts/$rid/$adir" || fatal "seed mkdir failed"
  cat > "$MOCKD/artifacts/$rid/$adir/suite-timings.tsv"
}

run() {
  OUT=""; ERR=""; RC=0
  local o="$MOCKD/stdout" e="$MOCKD/stderr"
  ( cd "$REPO_ROOT" && env "PATH=$MOCKD:$PATH" "MOCKD=$MOCKD" GH_REPO=jikig-ai/soleur \
      WATCH_GEN="${WATCH_GEN:-}" \
      WATCH_DRIFT_GROUP=light WATCH_DURATIONS="${SCENE_DUR:-$BASE/durations.tsv}" WATCH_MANIFEST="${SCENE_MAN:-$BASE/manifest.tsv}" \
      bash "$SUT" "$@" ) > "$o" 2> "$e"
  RC=$?; OUT="$(cat "$o")"; ERR="$(cat "$e")"
}
ncalls() { grep -c "^$1" "$MOCKD/calls" || true; }
sentinel_of() { grep -oE 'drift=[0-9a-f]{40}' "$1" | tail -1; }

# ---- S1: over-bound floor row -> find-or-file creates the tracker -----------
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && "$(ncalls 'issue create')" -eq 1 && "$body" == *"f-floor-big"* \
   && "$body" == *"1500000"* && "$body" == *'<!-- shard-balance-watch:v1 drift='* ]] \
  && pass "S1 over-bound floor row files ONE tracker with sentinel" || fail "S1 (rc=$RC created=$(ncalls 'issue create'))"
[[ "$body" == *"leg"* && "$body" == *"1505000"* ]] \
  && pass "S1b the imbalanced observed leg is also flagged (max 1505000 > 1.30x bound)" || fail "S1b leg flag missing"
[[ "$body" != *"f-floor-sub"* && "$body" != *"f-meas-x"* ]] \
  && pass "S1c sub-bound and measured rows are not flagged" || fail "S1c wrong rows flagged"

# ---- S2: two over-bound floor rows -> BOTH appear ---------------------------
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-floor-big2	1600000
f-meas-x	5000
f-meas-y	5000
EOF
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && "$body" == *"f-floor-big"* && "$body" == *"f-floor-big2"* ]] \
  && pass "S2 two over-bound rows both land in the findings set" || fail "S2"

# ---- S3: identical flagged set on second run -> sentinel dedupe, no repost --
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run; sha="$(sentinel_of "$MOCKD/created")"; [[ -n "$sha" ]] || fatal "no sentinel captured"
: > "$MOCKD/calls"
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[{"author":{"login":"github-actions"},"body":"prior\\n<!-- shard-balance-watch:v1 %s -->"}]}' "$sha" > "$MOCKD/issue.json"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 0 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S3 identical flagged set: no second comment (sentinel dedupe)" || fail "S3 (comments=$(ncalls 'issue comment'))"

# ---- S4: flagged set empties while tracker open -> resolution + close -------
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-meas-x	5000
f-meas-y	5000
EOF
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 1 && "$(ncalls 'issue close')" -eq 1 \
   && "$(cat "$MOCKD/bodies")" == *"All-clear"* ]] \
  && pass "S4 all-clear posts a resolution comment and closes the tracker" || fail "S4 (comments=$(ncalls 'issue comment') closes=$(ncalls 'issue close'))"

# ---- S5: zero timing artifacts in every sampled run -> exit 3 ---------------
mkscene; run
[[ "$RC" -eq 3 && "$ERR" == *"::error::"* && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S5 no artifact-bearing run: exit 3, never a green all-clear" || fail "S5 (rc=$RC)"

# ---- S6: floor row just under the bound -> must-PASS unflagged --------------
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-sub	299000
f-meas-x	304000
f-meas-y	5000
EOF
run
[[ "$RC" -eq 0 && "$(ncalls 'issue create')" -eq 0 && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "S6 sub-bound floor row (299s < 300s) unflagged; balanced legs unflagged" || fail "S6 (rc=$RC)"

# ---- S7: shrunk non-empty set -> exactly one comment, new sentinel ----------
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[{"author":{"login":"github-actions"},"body":"old\\n<!-- shard-balance-watch:v1 drift=0000000000000000000000000000000000000001 -->"}]}' > "$MOCKD/issue.json"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 1 && "$(cat "$MOCKD/bodies")" == *"drift="* \
   && "$(sentinel_of "$MOCKD/bodies")" != "drift=0000000000000000000000000000000000000001" ]] \
  && pass "S7 changed flagged set posts exactly one comment with a new sentinel" || fail "S7"

# ---- S8: --dry-run prints findings, posts nothing ---------------------------
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run --dry-run
[[ "$RC" -eq 0 && "$OUT" == *"f-floor-big"* && "$OUT" == *"drift="* \
   && "$(ncalls 'issue create')" -eq 0 && "$(ncalls 'issue comment')" -eq 0 ]] \
  && pass "S8 --dry-run prints the would-be comment and posts nothing" || fail "S8 (rc=$RC)"

# ---- S9: exit vocabulary ----------------------------------------------------
mkscene; run --bogus
[[ "$RC" -eq 2 && "$ERR" == *"usage:"* && ! -s "$MOCKD/calls" ]] \
  && pass "S9a unknown arg: exit 2 usage, no gh call" || fail "S9a (rc=$RC)"
mkscene; : > "$MOCKD/runlist_fail"; run
[[ "$RC" -eq 3 && "$(ncalls 'issue')" -eq 0 ]] \
  && pass "S9b run-list failure: exit 3" || fail "S9b (rc=$RC)"
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
( cd "$REPO_ROOT" && env "PATH=$MOCKD:$PATH" "MOCKD=$MOCKD" GH_REPO=jikig-ai/soleur bash -x "$SUT" ) >/dev/null 2>"$MOCKD/stderr"; RC=$?
ERR="$(cat "$MOCKD/stderr")"
[[ "$RC" -eq 78 && "$ERR" == *"xtrace"* ]] && pass "S9c bash -x refused with exit 78" || fail "S9c (rc=$RC)"

# ---- S12: sentinel in the tracker BODY dedupes the run right after create ---
# gh issue create lands the sentinel in the issue BODY; a comments-only scan
# reposts the identical set once. Replay the created body back as the live
# issue and the second run must no-op.
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run
[[ "$(ncalls 'issue create')" -eq 1 ]] || fatal "S12 setup: no tracker created"
python3 -c 'import json,sys; print(json.dumps({"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":open(sys.argv[1]).read(),"comments":[]}))' \
  "$MOCKD/created" > "$MOCKD/issue.json"
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
: > "$MOCKD/calls"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 0 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S12 body-sentinel dedupe: the run right after create does not repost" || fail "S12 (comments=$(ncalls 'issue comment') creates=$(ncalls 'issue create'))"

# ---- S13: magnitude shift, same membership -> no repost ----------------------
# The sentinel hashes flag IDENTITY (type+group+label): a persistent episode's
# median/max sliding with the 5-run window must not churn the tracker.
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run
[[ "$(ncalls 'issue create')" -eq 1 ]] || fatal "S13 setup: no tracker created"
python3 -c 'import json,sys; print(json.dumps({"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":open(sys.argv[1]).read(),"comments":[]}))' \
  "$MOCKD/created" > "$MOCKD/issue.json"
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
: > "$MOCKD/calls"
seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1900000
f-meas-x	5000
f-meas-y	5000
EOF
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 0 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S13 median slide (1500s->1900s) with identical membership does not repost" || fail "S13 (comments=$(ncalls 'issue comment'))"

# ---- S14: tracker find-or-file is author-scoped + dup-warned -----------------
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
# A same-title issue filed by a non-bot user is NEVER adopted as the tracker.
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"mallory"}}]' > "$MOCKD/issues.json"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue view')" -eq 0 && "$(ncalls 'issue comment')" -eq 0 \
   && "$(ncalls 'issue create')" -eq 1 ]] \
  && pass "S14a a foreign-authored same-title issue is ignored; the watch files its own" || fail "S14a (views=$(ncalls 'issue view') creates=$(ncalls 'issue create'))"
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}},{"number":777,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions[bot]"}}]' > "$MOCKD/issues.json"
run
[[ "$RC" -eq 0 && "$(grep -c '^issue view 505 ' "$MOCKD/calls")" -eq 1 \
   && "$(grep -c '^issue comment 505 ' "$MOCKD/calls")" -eq 1 && "$ERR" == *"::warning::"* ]] \
  && pass "S14b duplicate watch-authored trackers warn and act on the lowest number" || fail "S14b (views505=$(grep -c '^issue view 505 ' "$MOCKD/calls") warn=${ERR:+set})"

# ---- S15: a non-matching artifact name does not count as artifact-bearing ----
# A suite-timings.tsv under a dir the -p pattern never names (infra family) is
# not a measurement for this watch — the run must be skipped, not sampled.
mkscene; seed 101 suite-timings-infra-9 <<'EOF'
f-floor-big	1500000
EOF
run
[[ "$RC" -eq 3 && "$ERR" == *"zero suite-timings artifacts"* && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S15 infra-named artifact only: run skipped, exit 3, never an all-clear" || fail "S15 (rc=$RC)"

# ---- S16: changed membership -> repost AND a DIFFERENT computed sentinel -----
# Computed-vs-computed: S7's fixed drift=000...1 oracle cannot catch a
# constant-payload hash (a constant still differs from a hardcoded literal).
# sentinel_B must differ from sentinel_A whenever the flagged-set MEMBERSHIP
# differs — same flag count, same flag types, one label swapped.
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run; sha_a="$(sentinel_of "$MOCKD/created")"; [[ -n "$sha_a" ]] || fatal "S16 setup: no sentinel captured"
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[{"author":{"login":"github-actions"},"body":"prior\\n<!-- shard-balance-watch:v1 %s -->"}]}' "$sha_a" > "$MOCKD/issue.json"
: > "$MOCKD/calls"
# Same shape (one over-bound floor row, same imbalanced observed leg) but a
# DIFFERENT member: f-floor-big2 flags where f-floor-big did.
seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big2	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run
sha_b="$(sentinel_of "$MOCKD/bodies")"
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 1 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S16a changed membership reposts on the open tracker" || fail "S16a (comments=$(ncalls 'issue comment'))"
[[ -n "$sha_b" && "$sha_b" != "$sha_a" ]] \
  && pass "S16b sentinel_B != sentinel_A — the hash reads the set, not a constant" || fail "S16b (A=$sha_a B=$sha_b)"

# ---- S17: a stray drift=<hex> before the sentinel cannot shadow it -----------
# The capture is anchored on the sentinel marker itself — a bot-authored body
# mentioning a bare drift=<40hex> earlier (a quoted log line, another probe's
# hash) does not pre-register watch state.
mkscene; seed 101 suite-timings-scripts-0 <<'EOF'
f-floor-big	1500000
f-meas-x	5000
f-meas-y	5000
EOF
run; sha="$(sentinel_of "$MOCKD/created")"; [[ -n "$sha" ]] || fatal "S17 setup: no sentinel captured"
: > "$MOCKD/calls"
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[{"author":{"login":"github-actions"},"body":"quoted log line drift=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa here\\n<!-- shard-balance-watch:v1 %s -->"}]}' "$sha" > "$MOCKD/issue.json"
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 0 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S17 a stray drift=<hex> before the sentinel does not shadow it (dedupe binds)" || fail "S17 (comments=$(ncalls 'issue comment'))"

# ---- S18: a non-digit artifact suffix is not artifact-shaped -----------------
# The counted shape is suite-timings-(scripts|scripts-heavy)-<digits> — the
# same predicate the generator merges on (pinned copies, see ARTIFACT_NAME_RE).
# A suite-timings-scripts-<non-digit> dir yields ZERO artifact rows: the run
# is skipped, exit 3, never an all-clear.
mkscene; seed 101 suite-timings-scripts-foo <<'EOF'
f-floor-big	1500000
EOF
run
[[ "$RC" -eq 3 && "$ERR" == *"zero suite-timings artifacts"* && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S18 non-digit artifact suffix: run skipped, exit 3, never an all-clear" || fail "S18 (rc=$RC)"

# ---- S19: stale measured price -> price-drift finding (#12016) ---------------
# The arm needs timed>=3 sampled runs, so this scenario feeds three artifact-
# bearing runs (run_ids 101/102/103) instead of the usual one. f-meas-x times
# 350000 in every run against a committed 5000 (70x) — over the 4x/120000ms
# bound in every sample.
mkscene
printf '101\n102\n103\n' > "$MOCKD/run_ids"
for rid in 101 102 103; do seed "$rid" suite-timings-scripts-0 <<'EOF'
f-meas-x	350000
f-meas-y	5000
f-floor-big	1222
f-floor-big2	1222
f-floor-sub	1222
EOF
done
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && "$(ncalls 'issue create')" -eq 1 && "$body" == *"price-drift light f-meas-x"* \
   && "$body" == *"committed=5000ms"* && "$body" == *"median=350000ms"* ]] \
  && pass "S19 stale measured price flags a price-drift finding" || fail "S19 (rc=$RC body has price-drift: $(grep -c price-drift <<<"$body"))"
[[ "$body" != *"price-drift light f-meas-y"* ]] \
  && pass "S19b stable measured row is not flagged" || fail "S19b stable row flagged"

# ---- S20: two stale measured prices -> BOTH flag (no break-after-first) ------
mkscene
printf '101\n102\n103\n' > "$MOCKD/run_ids"
for rid in 101 102 103; do seed "$rid" suite-timings-scripts-0 <<'EOF'
f-meas-x	350000
f-meas-y	350000
f-floor-big	1222
f-floor-big2	1222
f-floor-sub	1222
EOF
done
run
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && "$body" == *"price-drift light f-meas-x"* && "$body" == *"price-drift light f-meas-y"* ]] \
  && pass "S20 two stale measured prices both land in the findings set" || fail "S20"

# ---- S21: sub-bound measured drift -> must-PASS unflagged --------------------
# f-meas-x at 19000 vs committed 5000: ratio 3.8 (<4) AND |delta|=14000
# (<120000) — under both conjuncts, so no price-drift finding. The audit's
# ordinary +12%..+190% band must never alert.
mkscene
printf '101\n102\n103\n' > "$MOCKD/run_ids"
for rid in 101 102 103; do seed "$rid" suite-timings-scripts-0 <<'EOF'
f-meas-x	19000
f-meas-y	5000
f-floor-big	1222
f-floor-big2	1222
f-floor-sub	1222
EOF
done
run
# A tracker may legitimately be created for the leg-observed imbalance this
# fixture carries; the property under test is that NO price-drift line lands.
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && "$body" != *"price-drift"* ]] \
  && pass "S21 sub-bound measured drift (3.8x, |d|=14s) is not flagged" || fail "S21 (rc=$RC body: $(grep -c price-drift <<<"$body") price-drift lines)"

# ---- S22: price-drift magnitude slide -> same identity, no repost ------------
# The sentinel hashes type+group+label only — an episode whose median slides
# (350s -> 1900s) while staying over bound must NOT churn the tracker.
mkscene
printf '101\n102\n103\n' > "$MOCKD/run_ids"
for rid in 101 102 103; do seed "$rid" suite-timings-scripts-0 <<'EOF'
f-meas-x	350000
f-meas-y	5000
f-floor-big	1222
f-floor-big2	1222
f-floor-sub	1222
EOF
done
run; sha="$(sentinel_of "$MOCKD/created")"; [[ -n "$sha" ]] || fatal "S22 setup: no sentinel captured"
: > "$MOCKD/calls"
printf '[{"number":505,"title":"ci-shard-balance-watch: manifest drift findings","author":{"login":"github-actions"}}]' > "$MOCKD/issues.json"
printf '{"number":505,"state":"OPEN","author":{"login":"github-actions"},"body":"","comments":[{"author":{"login":"github-actions"},"body":"prior\\n<!-- shard-balance-watch:v1 %s -->"}]}' "$sha" > "$MOCKD/issue.json"
for rid in 101 102 103; do seed "$rid" suite-timings-scripts-0 <<'EOF'
f-meas-x	1900000
f-meas-y	5000
f-floor-big	1222
f-floor-big2	1222
f-floor-sub	1222
EOF
done
run
[[ "$RC" -eq 0 && "$(ncalls 'issue comment')" -eq 0 && "$(ncalls 'issue create')" -eq 0 ]] \
  && pass "S22 magnitude slide inside a persistent price-drift episode does not repost" || fail "S22 (comments=$(ncalls 'issue comment'))"

# ---- S23: multi-word label carrying $(cmd) -> never arithmetic-evaluated -----
# A registered label like `a b c[$(cmd)]` shifts `read -r` fields so the
# `c[$(cmd)]` fragment lands in $fresh — `(( fresh >= BOUND ))` would evaluate
# it, a command-injection primitive inside the issues:write workflow. The
# numeric gate must skip the row without evaluating the fragment. The ${IFS}
# inside $() keeps the label whitespace-free so it survives as one field
# through the tsvs and the emitted report line.
mkscene
SCENE_DUR="$MOCKD/durations.tsv"; SCENE_MAN="$MOCKD/manifest.tsv"
cp "$BASE/durations.tsv" "$SCENE_DUR"; cp "$BASE/manifest.tsv" "$SCENE_MAN"
evil="a b c[\$(touch\${IFS}$MOCKD/pwned)]"
printf '%s\t1000\tfloor\n' "$evil" >> "$SCENE_DUR"
printf '%s\t1\n' "$evil" >> "$SCENE_MAN"
seed 101 suite-timings-scripts-0 <<EOF
$evil	2000000
f-meas-x	5000
f-meas-y	5000
f-floor-big	1222
f-floor-big2	1222
f-floor-sub	1222
EOF
run
unset SCENE_DUR SCENE_MAN
[[ "$RC" -eq 0 && ! -e "$MOCKD/pwned" ]] \
  && pass "S23 label fragment carrying \$(cmd): skipped, never evaluated" \
  || fail "S23 (rc=$RC pwned=$(test -e "$MOCKD/pwned" && echo yes || echo no))"

# ---- S24: numeric-word label shifting payload into timed= -> skipped ---------
# `x 1 2 <payload>` passes the committed/fresh numeric gates (words 2-3 ARE
# digits) but leaves the free-text tail in $ts — without the ts-shape gate it
# lands verbatim in the finding's timed= field on the issues:write body.
mkscene
SCENE_DUR="$MOCKD/durations.tsv"; SCENE_MAN="$MOCKD/manifest.tsv"
cp "$BASE/durations.tsv" "$SCENE_DUR"; cp "$BASE/manifest.tsv" "$SCENE_MAN"
evil2='x 1 2 ![b](http://e.example/x)'
printf '%s\t1000\tfloor\n' "$evil2" >> "$SCENE_DUR"
printf '%s\t1\n' "$evil2" >> "$SCENE_MAN"
seed 101 suite-timings-scripts-0 <<EOF
$evil2	2000000
f-meas-x	5000
f-meas-y	5000
f-floor-big	1222
f-floor-big2	1222
f-floor-sub	1222
EOF
run
unset SCENE_DUR SCENE_MAN
body="$(cat "$MOCKD/created")"
[[ "$RC" -eq 0 && "$body" != *'![b](http://e.example/x)'* && "$body" != *'timed=2000000'* ]] \
  && pass "S24 free-text tail in the timed= channel: row skipped, payload never posted" \
  || fail "S24 (rc=$RC)"

# ---- S25: interleaved over-fetch skips empty/non-matching runs, breaks at 5 --
mkscene
assert_fixture_dir "$MOCKD"
printf '201\n202\n203\n204\n205\n206\n207\n208\n' > "$MOCKD/run_ids"
# 201 unseeded (gh run download fails); 203 has non-matching artifact dir name;
# 202 and 204..207 are 5 bearing runs; 208 is a 6th bearing run that must NOT be fetched.
seed 202 suite-timings-scripts-0 <<'EOF'
f-meas-x	5000
f-meas-y	5000
EOF
seed 203 suite-timings-scripts-x <<'EOF'
f-meas-x	5000
f-meas-y	5000
EOF
for rid in 204 205 206 207 208; do
  seed "$rid" suite-timings-scripts-0 <<'EOF'
f-meas-x	5000
f-meas-y	5000
EOF
done
run --dry-run
if [[ "$RC" -eq 0 ]] && grep -q -- '-L 20' < <(grep '^run list ' "$MOCKD/calls") \
   && [[ "$OUT" == *'artifact-bearing runs: 5'* ]] \
   && [[ "$OUT" == *'Sample: last 7 scanned green `merge_group` `ci.yml` runs (5 artifact-bearing; target 5).'* ]] \
   && ! grep -q '^run download 208 ' "$MOCKD/calls"; then
  pass "S25 interleaved over-fetch queries -L 20, skips 201+203, breaks at 5 (208 skipped), reports 7 scanned"
else
  fail "S25 (rc=$RC calls=$(grep '^run ' "$MOCKD/calls" | tr '\n' ';') out=$(printf '%s' "$OUT" | grep -E 'artifact-bearing|Sample:' | tr '\n' ';'))"
fi

# ---- S26: atomic n_suites <= n_legs (2-on-2) suppresses leg-predicted --------
mkscene
assert_fixture_dir "$MOCKD"
SCENE_DUR="$MOCKD/durations.tsv"; SCENE_MAN="$MOCKD/manifest.tsv"
assert_fixture_dir "$SCENE_DUR"; assert_fixture_dir "$SCENE_MAN"
printf 'a-big\t1000000\tmeasured\na-small\t100000\tmeasured\n' > "$SCENE_DUR"
{ printf '# fixture atomic\n# n=2\n'; printf 'a-big\t1\na-small\t2\n'; } > "$SCENE_MAN"
# Balanced observed timings so leg-observed stays silent while predicted ratio=1.82>1.30.
seed 101 suite-timings-scripts-0 <<'EOF'
a-big	5000
a-small	5000
EOF
run --dry-run
unset SCENE_DUR SCENE_MAN
if [[ "$RC" -eq 0 && "$OUT" == *'flagged findings: 0'* && "$OUT" != *'leg-predicted'* ]]; then
  pass "S26 atomic 2-on-2 (GROUP_SHAPE 2 2) suppresses unactionable leg-predicted"
else
  fail "S26 (rc=$RC out=$(printf '%s' "$OUT" | grep -E 'flagged|leg-predicted' | tr '\n' ';'))"
fi

# ---- S27: packable n_suites > n_legs (3-on-2) still fires leg-predicted ------
mkscene
assert_fixture_dir "$MOCKD"
SCENE_DUR="$MOCKD/durations.tsv"; SCENE_MAN="$MOCKD/manifest.tsv"
assert_fixture_dir "$SCENE_DUR"; assert_fixture_dir "$SCENE_MAN"
printf 'p-1\t500000\tmeasured\np-2\t500000\tmeasured\np-3\t100000\tmeasured\n' > "$SCENE_DUR"
{ printf '# fixture packable\n# n=2\n'; printf 'p-1\t1\np-2\t1\np-3\t2\n'; } > "$SCENE_MAN"
seed 101 suite-timings-scripts-0 <<'EOF'
p-1	2500
p-2	2500
p-3	5000
EOF
run --dry-run
unset SCENE_DUR SCENE_MAN
if [[ "$RC" -eq 0 && "$OUT" == *'flagged findings: 1'* && "$OUT" == *'leg-predicted light max=1000000ms mean=550000ms'* ]]; then
  pass "S27 packable 3-on-2 (GROUP_SHAPE 3 2) still fires leg-predicted"
else
  fail "S27 (rc=$RC out=$(printf '%s' "$OUT" | grep -E 'flagged|leg-predicted' | tr '\n' ';'))"
fi

# ---- S28: WATCH_GEN multi-group independence, hostile GROUP_SHAPE, must-PASS -
mkscene
assert_fixture_dir "$MOCKD"
seed 101 suite-timings-scripts-0 <<'EOF'
f-meas-x	5000
f-meas-y	5000
EOF
# S28a: heavy 3-on-3 skewed suppressed while light 10-on-2 AND infra 10-on-2
# fire independently (multi-digit 10 > 2 pins awk +0 numeric compare, and two
# packable groups kill any `continue` -> `break` mutant regardless of awk hash order)
WATCH_GEN="$MOCKD/fake-gen-a.py"
assert_fixture_dir "$WATCH_GEN"
cat > "$WATCH_GEN" <<'PYEOF'
print("GROUP_SHAPE heavy 3 3")
print("LEG_PREDICTED heavy 1 900000")
print("LEG_PREDICTED heavy 2 100000")
print("LEG_PREDICTED heavy 3 100000")
print("GROUP_SHAPE light 10 2")
print("LEG_PREDICTED light 1 900000")
print("LEG_PREDICTED light 2 100000")
print("GROUP_SHAPE infra 10 2")
print("LEG_PREDICTED infra 1 900000")
print("LEG_PREDICTED infra 2 100000")
PYEOF
run --dry-run
unset WATCH_GEN
if [[ "$RC" -eq 0 && "$OUT" == *'leg-predicted light max=900000ms mean=500000ms'* \
   && "$OUT" == *'leg-predicted infra max=900000ms mean=500000ms'* \
   && "$OUT" != *'leg-predicted heavy'* ]]; then
  pass "S28a multi-group GROUP_SHAPE: heavy 3-on-3 suppressed while multi-digit light+infra 10-on-2 both fire"
else
  fail "S28a (rc=$RC out=$(printf '%s' "$OUT" | grep -E 'flagged|leg-predicted' | tr '\n' ';'))"
fi

# S28b: hostile GROUP_SHAPE/LEG_PREDICTED ($ns, $g, $nl) rejected before awk;
# 2bad tests numeric $a4 (awk coerces "2bad"+0 == 2, suppressing light if unvalidated);
# LEG_PREDICTED light;evil tests $g charset (would emit into findings if unvalidated).
WATCH_GEN="$MOCKD/fake-gen-b.py"
assert_fixture_dir "$WATCH_GEN"
cat > "$WATCH_GEN" <<'PYEOF'
import os
m = os.environ["MOCKD"]
print(f"GROUP_SHAPE light a[$(touch${{IFS}}{m}/pwned)] 2")
print("GROUP_SHAPE light 1 2bad")
print("LEG_PREDICTED light;evil 1 900000")
print("LEG_PREDICTED light;evil 2 100000")
print("LEG_PREDICTED light 1 900000")
print("LEG_PREDICTED light 2 100000")
PYEOF
run --dry-run
unset WATCH_GEN
if [[ "$RC" -eq 0 && ! -e "$MOCKD/pwned" \
   && "$OUT" == *'leg-predicted light max=900000ms mean=500000ms'* \
   && "$OUT" != *'evil'* ]]; then
  pass "S28b hostile GROUP_SHAPE/LEG_PREDICTED (\$ns/\$g/\$nl) dropped safely (no eval) and falls back to packable"
else
  fail "S28b (rc=$RC pwned=$(test -e "$MOCKD/pwned" && echo yes || echo no) out=$(printf '%s' "$OUT" | grep -E 'flagged|leg-predicted' | tr '\n' ';'))"
fi

# S28c: non-canonical must-PASS — packable multi-digit 10-on-2 with ratio 1.25 <= 1.30 stays silent
WATCH_GEN="$MOCKD/fake-gen-c.py"
assert_fixture_dir "$WATCH_GEN"
cat > "$WATCH_GEN" <<'PYEOF'
print("GROUP_SHAPE light 10 2")
print("LEG_PREDICTED light 1 625000")
print("LEG_PREDICTED light 2 375000")
PYEOF
run --dry-run
unset WATCH_GEN
if [[ "$RC" -eq 0 && "$OUT" == *'flagged findings: 0'* ]]; then
  pass "S28c packable 10-on-2 with compliant ratio 1.25 <= 1.30 produces 0 findings"
else
  fail "S28c (rc=$RC out=$(printf '%s' "$OUT" | grep -E 'flagged|leg-predicted' | tr '\n' ';'))"
fi

# ---- S29: non-numeric/traversal run IDs & all-excluded TSV runs skipped ------
mkscene
assert_fixture_dir "$MOCKD"
printf '../escape\nbad-id\n211\n212\n' > "$MOCKD/run_ids"
seed 211 suite-timings-scripts-0 <<'EOF'
__run_boundary	0
f-meas-x	0	skip=relevance
f-meas-y	12	FAIL
EOF
seed 212 suite-timings-scripts-0 <<'EOF'
f-meas-x	5000
f-meas-y	5000
EOF
run --dry-run
if [[ "$RC" -eq 0 && "$OUT" == *'artifact-bearing runs: 1'* \
   && "$ERR" == *'ignoring non-numeric run id'* \
   && "$ERR" == *'only 1/5 artifact-bearing run(s)'* ]] \
   && ! grep -q '^run download \.\./escape' "$MOCKD/calls"; then
  pass "S29a non-numeric/traversal run IDs and all-excluded TSV run 211 skipped; partial sample warned"
else
  fail "S29a (rc=$RC out=$(printf '%s' "$OUT" | grep -E 'artifact-bearing|Sample:' | tr '\n' ';') err=$(printf '%s' "$ERR" | tr '\n' ';'))"
fi
# All-excluded run ONLY -> must fail closed exit 3 (never all-clear)
printf '211\n' > "$MOCKD/run_ids"
run --dry-run
if [[ "$RC" -eq 3 && "$ERR" == *'zero suite-timings artifacts'* ]]; then
  pass "S29b all-excluded suite-timings.tsv run alone fails closed (exit 3), never all-clear"
else
  fail "S29b (rc=$RC err=$(printf '%s' "$ERR" | tail -n 3 | tr '\n' ';'))"
fi

# ---- S10: workflow contract --------------------------------------------------
[[ -s "$WF" ]] || fatal "workflow missing: $WF"
wf="$(grep -vE '^[[:space:]]*#' "$WF")"
wf_missing=""
grep -qF "cron: '41 9 * * 2'" <<<"$wf" || wf_missing="$wf_missing cron"
grep -qE '^permissions: \{\}' <<<"$wf" || wf_missing="$wf_missing permissions-top"
grep -qE '^      actions: read' <<<"$wf" || wf_missing="$wf_missing actions-read"
grep -qE '^      contents: read$' <<<"$wf" || wf_missing="$wf_missing contents-read"
grep -qE '^      issues: write$' <<<"$wf" || wf_missing="$wf_missing issues-write"
grep -qF 'group: shard-balance-watch' <<<"$wf" || wf_missing="$wf_missing concurrency"
grep -qF 'cancel-in-progress: false' <<<"$wf" || wf_missing="$wf_missing cancel"
grep -qE '^        run: bash scripts/watch-shard-balance-11564\.sh' <<<"$wf" || wf_missing="$wf_missing run"
grep -qE 'dry_run' <<<"$wf" || wf_missing="$wf_missing dry_run-input"
grep -qF "github.repository == 'jikig-ai/soleur'" <<<"$wf" || wf_missing="$wf_missing repo-scope"
[[ -z "$wf_missing" ]] && pass "S10 workflow contract: cron/permissions/concurrency/repo-scope/dry_run/run line" || fail "S10 missing:$wf_missing"

# ---- S11: observed gh call allowlist -----------------------------------------
bad=0
for d in "$ROOT"/mock*; do
  [[ -s "$d/calls" ]] || continue
  while IFS= read -r line; do
    case "$line" in
      "run list "*|"run download "*|"issue list "*|"issue view "*|"issue comment "*|"issue create "*|"issue close "*) ;;
      *) bad=$((bad + 1)); echo "unexpected call: $line" ;;
    esac
  done < "$d/calls"
done
[[ "$bad" -eq 0 ]] && pass "S11 gh call set is a subset of the allowlist" || fail "S11 ($bad unexpected)"

# Exit-gate check
if [[ -z "${WSB_INJECT_FAIL:-}" ]]; then
  WSB_INJECT_FAIL=1 bash "${BASH_SOURCE[0]}" >/dev/null 2>&1; nested_rc=$?
  [[ "$nested_rc" -eq 1 ]] || { printf 'FATAL: exit gate returned %s with one injected failure\n' "$nested_rc" >&2; exit 2; }
else
  fail "injected failure (exit-gate check)"
fi

echo; echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL"
MIN_ASSERTIONS=39
if [[ "$TOTAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FATAL: assertion floor breached (TOTAL=%s < %s)\n' "$TOTAL" "$MIN_ASSERTIONS" >&2; exit 2
fi
finish || exit 1
