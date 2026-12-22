#!/usr/bin/env bash
# workflow-consumer-suites.test.sh — Guard 2 battery for scripts/workflow-consumer-suites.sh (plan
# 2026-12-11-chore-apply-keyward-slice-b-retro-ready-guards-and-lane, ## Guard Contract, Guard 2; CTO F4/F4a'-F4f).
#
# PROPERTY. A diff that adds, deletes or edits a file under .github/workflows/ selects every registered suite whose file
# names that workflow's `.github/workflows/<basename>` path plus every `census` row of scripts/workflow-consumer-census.tsv;
# any failure to compute that set is exit 2 (124 when an enumerate probe timed out), never `selected=0`.
#
# HOW. Synthesized scratch repos only (cq-test-fixtures-synthesized-only): each holds a copy of the selector,
# a stub scripts/test-all.sh that prints SUITE_COMMAND records from enum.<group>
# files, a census registry and stub suites. The rows that read the LIVE repo (L1-L4) run the shipped selector against this
# checkout's registry and runner. Mutation rows copy the selector, change one literal, and run ONE row on the copy.
# The pool rows (#14136, S12p-S44 and PM1-PM21; plan 2026-12-14-chore-workflow-consumers-member-fits-default-bound,
# Guard Contract 1-4) observe concurrency from an append-only event log and fire kills on events, never on sleeps.
#
#   bash scripts/workflow-consumer-suites.test.sh                 driver: rows + mutation rows
#   WCS_SUT=<copy> WCS_ONLY=<row> bash scripts/workflow-consumer-suites.test.sh   one row over a (mutant) selector
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
SUT="${WCS_SUT:-$REPO_ROOT/scripts/workflow-consumer-suites.sh}"
ONLY="${WCS_ONLY:-}"

# BYTE-IDENTICAL to plugins/soleur/test/test-helpers.sh's assert_fixture_dir().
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

PASSES=0; FAILS=0
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILS=$((FAILS + 1)); printf '[FAIL] %s\n' "$1"; }
dump() { sed 's/^/    /' <<<"${1:-}" | head -n 20; }
_p0=$PASSES; _f0=$FAILS
{ pass "instrument"; fail "instrument (expected)"; } >/dev/null
if (( PASSES == _p0 + 1 && FAILS == _f0 + 1 )); then PASSES=$_p0; FAILS=$_f0; else echo "FATAL: verdict helpers do not move their counters"; exit 2; fi

[[ -f "$SUT" ]] || { echo "[FAIL] the selector is missing: $SUT"; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/wcs-suite.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_CEILING_DIRECTORIES="$WORK"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
want() { [[ -z "$ONLY" || "$ONLY" == "$1" ]]; }
g() { git -C "$1" -c user.email=suite@example.com -c user.name=suite -c commit.gpgsign=false "${@:2}"; }

# suite_stub <repo> <path> <body-line...>: a stub suite that logs its run to <repo>/ran.log and goes red when
# <repo>/red.<basename> exists. Extra body lines carry the text the selector reads (workflow names, idioms).
suite_stub() {
  local r="$1" p="$2" b; shift 2
  assert_fixture_dir "$r"
  b="$(basename "$p")"
  mkdir -p "$r/$(dirname "$p")"
  { printf '#!/usr/bin/env bash\n'; printf '%s\n' "$@"
    cat <<EOS
top="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")/.." && pwd)"
echo "$b" >> "\$top/ran.log"
[ -f "\$top/red.$b" ] && exit 1
exit 0
EOS
  } > "$r/$p"
}
# mk_repo <name>: the canonical fixture, committed on main, then a `feat` branch. Sets R.
#   census: tests/census.test.sh (globs the directory)        names-mhm: names main-health-monitor.yml
#   names-ci-a / names-ci-b: name ci.yml                       myci / prose: decoys for ci.yml
#   deps (bun group) and rows (--rows split) name ci.yml       deploy-yaml: names deploy.yaml
mk_repo() {
  R="$WORK/$1"
  assert_fixture_dir "$R"
  mkdir -p "$R/scripts" "$R/.github/workflows" "$R/hooks" "$R/tests"
  printf '#!/bin/sh\nexit 0\n' > "$R/hooks/pre-commit"; chmod +x "$R/hooks/pre-commit"
  git init -q -b main "$R" && g "$R" config core.hooksPath "$R/hooks"
  cp "$SUT" "$R/scripts/workflow-consumer-suites.sh"
  # the REAL lanes library (#14136): the pool classifies rows with it; a fixture that needs a `*` row appends a
  # lane_declare to its own copy, and S44 deletes it
  mkdir -p "$R/scripts/lib"; cp "$REPO_ROOT/scripts/lib/test-suite-lanes.sh" "$R/scripts/lib/test-suite-lanes.sh"
  cat > "$R/scripts/test-all.sh" <<'RUNNER'
#!/usr/bin/env bash
# Stub runner: --enumerate-commands <group> prints enum.<group>; enum.rc forces an exit code; enum.hang sleeps.
top="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ "${1:-}" = --enumerate-commands ] || exit 64
[ -n "${SOLEUR_TEST_FORCE_ALL:-}" ] || exit 65
echo "ORPHAN_SCAN valid=1 preamble line"
[ -f "$top/enum.hang" ] && { echo "$$" >> "$top/enum.pids"; exec sleep 300; }
[ -f "$top/enum.$2" ] && cat "$top/enum.$2"
[ -f "$top/enum.rc" ] && exit "$(cat "$top/enum.rc")"
exit 0
RUNNER
  printf 'name: ci\n' > "$R/.github/workflows/ci.yml"
  printf 'name: mhm\n' > "$R/.github/workflows/main-health-monitor.yml"
  printf 'name: other\n' > "$R/.github/workflows/other.yml"
  printf 'name: deploy\n' > "$R/.github/workflows/deploy.yaml"
  suite_stub "$R" tests/census.test.sh 'WF_DIR="$ROOT/.github/workflows"'
  suite_stub "$R" tests/names-mhm.test.sh 'WF=".github/workflows/main-health-monitor.yml"'
  suite_stub "$R" tests/names-ci-a.test.sh 'F=".github/workflows/ci.yml"'
  suite_stub "$R" tests/names-ci-b.test.sh 'F=".github/workflows/ci.yml"'
  suite_stub "$R" tests/myci.test.sh 'F=".github/workflows/myci.yml"'
  suite_stub "$R" tests/prose.test.sh '# reads ci.yml in prose only'
  suite_stub "$R" tests/deps.test.sh 'F=".github/workflows/ci.yml"'
  suite_stub "$R" tests/rows.test.sh 'F=".github/workflows/ci.yml"'
  suite_stub "$R" tests/deploy-yaml.test.sh 'F=".github/workflows/deploy.yaml"'
  suite_stub "$R" tests/dummy.test.sh '# filler suite for the other groups; reads no workflow'
  {
    printf 'SUITE_COMMAND\ttests/census\tbash\ttests/census.test.sh\n'
    printf 'SUITE_COMMAND\ttests/names-ci-a\tbash\ttests/names-ci-a.test.sh\n'
    printf 'SUITE_COMMAND\ttests/names-ci-b\tbash\ttests/names-ci-b.test.sh\n'
    printf 'SUITE_COMMAND\ttests/names-mhm\tbash\ttests/names-mhm.test.sh\n'
    printf 'SUITE_COMMAND\ttests/myci\tbash\ttests/myci.test.sh\n'
    printf 'SUITE_COMMAND\ttests/prose\tbash\ttests/prose.test.sh\n'
    printf 'SUITE_COMMAND\ttests/rows-1\tbash\ttests/rows.test.sh\t--rows\t1-5\n'
    printf 'SUITE_COMMAND\ttests/deploy-yaml\tbash\ttests/deploy-yaml.test.sh\n'
    printf 'SUITE_COMMAND_DECLINED\ttests/declined\tsee the help text\n'
  } > "$R/enum.scripts"
  printf 'SUITE_COMMAND\ttests/deps\tbash\ttests/deps.test.sh\n' > "$R/enum.bun"
  for grp in webplat infra scripts-heavy; do printf 'SUITE_COMMAND\tdummy-%s\tbash\ttests/dummy.test.sh\n' "$grp" > "$R/enum.$grp"; done
  printf 'kind\tsuite\twhy\ncensus\ttests/census.test.sh\tlive-tree: WF_DIR is the live workflows dir\n' > "$R/scripts/workflow-consumer-census.tsv"
  printf 'ran.log\nred.*\nenum.pids\n' > "$R/.gitignore"
  g "$R" add -A && g "$R" commit -qm base && g "$R" checkout -qb feat
}
commit_all() { g "$R" add -A && g "$R" commit -qm "$1"; }
# commit_on_main <msg>: land fixture suites on main (fast-forwarding feat), so the branch diff carries only the workflow edit.
commit_on_main() { g "$R" checkout -q main && commit_all "$1" && g "$R" checkout -q feat && g "$R" merge -q --ff-only main; }
OUT=""; RC=0
sel() { OUT="$(cd "$R" && bash scripts/workflow-consumer-suites.sh "$@" 2>&1)"; RC=$?; }
has() { grep -qxF -- "$1" <<<"$OUT"; }
row() { if [[ "$2" == 0 ]]; then pass "$1"; else fail "$1"; dump "rc=$RC"; dump "$OUT"; fi; }
SEL_CENSUS='WORKFLOW_CONSUMERS suite=tests/census.test.sh workflow=census run=bash tests/census.test.sh'

# --- pool fixtures (#14136, plan 2026-12-14-chore-workflow-consumers-member-fits-default-bound, Phase 1) ---------------
# pool_repo <name>: the canonical repo with an EMPTY enumerate dump, registry and durations table, which the row fills
# with pstub. MARK is the row's event dir (outside $R, so no stub write is ever a tracked change).
pool_repo() {
  mk_repo "$1"; assert_fixture_dir "$R"
  MARK="$WORK/$1.mark"; assert_fixture_dir "$MARK"; mkdir -p "$MARK"
  : > "$R/enum.scripts"
  printf 'kind\tsuite\twhy\n' > "$R/scripts/workflow-consumer-census.tsv"
  : > "$R/scripts/suite-durations.tsv"
}
# pstub <name> <census|<workflow basename>> <free|token|star> <ms|-> [body-line...]: tests/<name>.test.sh, registered
# as tests/<name> (argv `bash tests/<name>.test.sh`, plus `<PSTUB_ARG>-<name>` when PSTUB_ARG is set: the cmdline token
# the survivor check reads), a census row or a reader of that workflow. `token` carries test-all.sh on a no-op code line,
# so the lanes lib derives lock:test-all (a comment-only mention derives nothing, #14252); `star` is declared `*` in the
# fixture's own lanes lib. <ms> is its duration row.
# The stub appends `start`/`end` events to $MARK/events (append-only: overlap is read from the log, never from the
# clock), touches $MARK/start.<name> / end.<name>, and goes red (printing one line) when $R/red.<name> exists.
PSTUB_ARG=""
pstub() {
  local n="$1" kind="$2" cls="$3" ms="$4" p; shift 4
  assert_fixture_dir "$R"; p="$R/tests/$n.test.sh"; assert_fixture_dir "$p"
  {
    printf '#!/usr/bin/env bash\n'
    [[ "$cls" == token ]] && printf ': scripts/test-all.sh  # fixture: a code-line mention, so the lanes lib derives lock:test-all\n'
    [[ "$kind" == census ]] || printf 'F=".github/workflows/%s"\n' "$kind"
    cat <<EOS
M="$MARK"; n="$n"
top="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")/.." && pwd)"
echo "\$n" >> "\$top/ran.log"; echo "start \$n" >> "\$M/events"; : > "\$M/start.\$n"
EOS
    (( $# )) && printf '%s\n' "$@"
    cat <<'EOS'
echo "end $n" >> "$M/events"; : > "$M/end.$n"
[ -f "$top/red.$n" ] && { echo "$n failed" >&2; exit 1; }
exit 0
EOS
  } > "$p"
  if [[ -n "$PSTUB_ARG" ]]; then printf 'SUITE_COMMAND\ttests/%s\tbash\ttests/%s.test.sh\t%s-%s\n' "$n" "$n" "$PSTUB_ARG" "$n" >> "$R/enum.scripts"
  else printf 'SUITE_COMMAND\ttests/%s\tbash\ttests/%s.test.sh\n' "$n" "$n" >> "$R/enum.scripts"; fi
  [[ "$kind" == census ]] && printf 'census\ttests/%s.test.sh\tlive-tree: fixture census row\n' "$n" >> "$R/scripts/workflow-consumer-census.tsv"
  [[ "$ms" == - ]] || printf 'tests/%s\t%s\tmeasured\n' "$n" "$ms" >> "$R/scripts/suite-durations.tsv"
  [[ "$cls" == star ]] && printf 'lane_declare "tests/%s" "*" "fixture: a drain-barrier stub"\n' "$n" >> "$R/scripts/lib/test-suite-lanes.sh"
  return 0
}
# pool_commit [workflow...]: land the stubs on main, then edit each workflow (default ci.yml) on feat.
pool_commit() {
  local wf; assert_fixture_dir "$R"; commit_on_main "${R##*/}-fixture"
  for wf in "${@:-ci.yml}"; do echo x >> "$R/.github/workflows/$wf"; done
  commit_all "${R##*/}"
}
# psel <tmp-name> <args...>: sel with a private TMPDIR (a pool row's wcs.* work dir is then the only one there).
psel() { local t="$WORK/tmp.$1"; shift; assert_fixture_dir "$t"; mkdir -p "$t"; OUT="$(cd "$R" && TMPDIR="$t" bash scripts/workflow-consumer-suites.sh "$@" 2>&1)"; RC=$?; }
nodone() { grep -v '^WORKFLOW_CONSUMERS done: ' <<<"$OUT"; }
# Hold snippets (stub body lines). The cap is $MARK/cap (ticks of 0.1 s) when present, else 30 (3 s): a correct pool
# run pays a cap at most once, and only a failure reaches it.
#   HOLD_PAIR (needs P=<partner>): hold until the partner starts; `met` when it has started and not ended at that
#     moment, else `alone`; a `met` stub then holds until the partner has looked too, so neither can end first.
#   HOLD_STAR: hold until the star stub starts.
HOLD_CAP="$(cat <<'EOS'
c=30; [ -f "$M/cap" ] && c="$(cat "$M/cap")"; i=0
EOS
)"
HOLD_PAIR="$HOLD_CAP
$(cat <<'EOS'
while [ ! -f "$M/start.$P" ] && [ "$i" -lt "$c" ]; do sleep 0.1; i=$((i + 1)); done
if [ -f "$M/start.$P" ] && [ ! -f "$M/end.$P" ]; then echo met > "$M/seen.$n"; i=0
  while [ ! -f "$M/seen.$P" ] && [ "$i" -lt "$c" ]; do sleep 0.1; i=$((i + 1)); done
else echo alone > "$M/seen.$n"; fi
EOS
)"
HOLD_STAR="$HOLD_CAP
$(cat <<'EOS'
while [ ! -f "$M/start.star" ] && [ "$i" -lt "$c" ]; do sleep 0.1; i=$((i + 1)); done
EOS
)"
# S40_BODY: start a tokened child, record it in $M/kids, install the TERM trap, and ONLY THEN atomically publish
# `<pid> <token>` in $MARK/pid.<name> (so pid.* is a true ready-barrier with no sleep race). With $MARK/slowterm the
# TERM trap first writes term.<pid> and holds until $MARK/release (cap 15 s).
S40_BODY="# S40 stub body
$(cat <<'EOS'
( exec -a "$1-kid" sleep 60 ) & c=$!; echo "$c $1" >> "$M/kids"
trap 'kill "$c" 2>/dev/null; if [ -f "$M/slowterm" ]; then : > "$M/term.$$"; i=0; while [ ! -f "$M/release" ] && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done; fi; exit 143' TERM
printf '%s %s\n' "$$" "$1" > "$M/.pid.$n.tmp" && mv -f "$M/.pid.$n.tmp" "$M/pid.$n"
wait "$c"
EOS
)"
# wcs_alive <pid-file...>: how many recorded `<pid> <token>` pairs are a live process whose /proc cmdline carries the
# token at THIS instant (arm 28's PID-reuse-safe a28_survivors read, single-shot); wcs_survivors polls it up to 5 s;
# wcs_reap KILLs every live one (arm 28's a28_reap), on every exit path, mutants included.
wcs_alive() {
  local f pid tok n=0
  for f in "$@"; do
    [[ -f "$f" ]] || continue
    while read -r pid tok; do
      [[ -r "/proc/$pid/cmdline" ]] && grep -qaF -- "$tok" "/proc/$pid/cmdline" && n=$((n + 1))
    done < "$f"
  done
  printf '%s' "$n"
}
wcs_survivors() { local n _; for _ in 1 2 3 4 5 6 7 8 9 10; do n="$(wcs_alive "$@")"; (( n == 0 )) && break; sleep 0.5; done; printf '%s' "$n"; }
wcs_reap() {
  local f pid tok
  for f in "$@"; do
    [[ -f "$f" ]] || continue
    while read -r pid tok; do
      [[ -r "/proc/$pid/cmdline" ]] && grep -qaF -- "$tok" "/proc/$pid/cmdline" && kill -9 "$pid" 2>/dev/null
    done < "$f"
  done
  return 0
}
# nfiles <dir> <glob>: how many entries match (0 when none).
nfiles() { local d="$1" n=0 x; for x in "$d"/$2; do [[ -e "$x" ]] && n=$((n + 1)); done; printf '%s' "$n"; }
# await_files <dir> <glob> <count> <ticks>: poll (0.1 s ticks) until at least <count> entries match.
await_files() { local i=0; while (( $(nfiles "$1" "$2") < $3 && i < $4 )); do sleep 0.1; i=$((i + 1)); done; (( $(nfiles "$1" "$2") >= $3 )); }
# s32_fixture <name>: 6 census rows (c1, c2 token; c3-c6 free) and 3 ci.yml readers (n1 token; n2, n3 free). The
# token rows are priced 1000 ms each (three unmeasured 60000 ms chain rows exceed CENSUS_WALL_MS=142000, so n1 would
# be cost-dropped); the free rows stay unmeasured (60000 each). Under the pool (#14252 W1: a free row may take worker 0
# when it is strictly less loaded): chain=c1,c2,n1 (all on worker 0); c3->w1, c4->w2, c5->w3, c6->w0 (2000 < 60000),
# n1 admitted on w0 (63000), n2->w1, n3->w2 (120000 each); n3 is still the last token-free row (PM1's target).
s32_fixture() {
  pool_repo "$1"
  pstub c1 census token 1000; pstub c2 census token 1000
  pstub c3 census free -; pstub c4 census free -; pstub c5 census free -; pstub c6 census free -
  pstub n1 ci.yml token 1000; pstub n2 ci.yml free -; pstub n3 ci.yml free -
  pool_commit
}
S32_ALL="c1 c2 c3 c4 c5 c6 n1 n2 n3"
# s42_fixture <name>: census chain c1 = 100000 ms; three ci.yml token readers in enumerate order N1 50000, N2 30000,
# N3 20000. R1 under CENSUS_WALL_MS=142000: N1 does not fit (150000), N2 does (130000), N3 does not (150000).
s42_fixture() {
  pool_repo "$1"
  pstub c1 census token 100000
  pstub N1 ci.yml token 50000; pstub N2 ci.yml token 30000; pstub N3 ci.yml token 20000
  pool_commit
}
# The serial goldens: the origin/main selector's output (`--run`, no --jobs; it predates the flag) on s32_fixture,
# on s32_fixture with red.c3, and on s42_fixture, frozen here (plan Phase 0.2). The new selector under --jobs 1 must
# print the same bytes once its `done:` lines are filtered out (R6, R1a). A diff that changes both is a golden edit.
GOLD_S32="$(cat <<'GOLD'
WORKFLOW_CONSUMERS suite=tests/deps.test.sh verdict=SKIP reason=needs-deps
WORKFLOW_CONSUMERS suite=tests/c1.test.sh workflow=census run=bash tests/c1.test.sh
WORKFLOW_CONSUMERS suite=tests/c2.test.sh workflow=census run=bash tests/c2.test.sh
WORKFLOW_CONSUMERS suite=tests/c3.test.sh workflow=census run=bash tests/c3.test.sh
WORKFLOW_CONSUMERS suite=tests/c4.test.sh workflow=census run=bash tests/c4.test.sh
WORKFLOW_CONSUMERS suite=tests/c5.test.sh workflow=census run=bash tests/c5.test.sh
WORKFLOW_CONSUMERS suite=tests/c6.test.sh workflow=census run=bash tests/c6.test.sh
WORKFLOW_CONSUMERS suite=tests/n1.test.sh workflow=ci.yml run=bash tests/n1.test.sh
WORKFLOW_CONSUMERS suite=tests/n2.test.sh workflow=ci.yml run=bash tests/n2.test.sh
WORKFLOW_CONSUMERS suite=tests/n3.test.sh workflow=ci.yml run=bash tests/n3.test.sh
WORKFLOW_CONSUMERS selected=9
WORKFLOW_CONSUMERS running: tests/c1.test.sh
WORKFLOW_CONSUMERS running: tests/c2.test.sh
WORKFLOW_CONSUMERS running: tests/c3.test.sh
WORKFLOW_CONSUMERS running: tests/c4.test.sh
WORKFLOW_CONSUMERS running: tests/c5.test.sh
WORKFLOW_CONSUMERS running: tests/c6.test.sh
WORKFLOW_CONSUMERS running: tests/n1.test.sh
WORKFLOW_CONSUMERS running: tests/n2.test.sh
WORKFLOW_CONSUMERS running: tests/n3.test.sh
GOLD
)"
GOLD_S32R="$(cat <<'GOLD'
WORKFLOW_CONSUMERS suite=tests/deps.test.sh verdict=SKIP reason=needs-deps
WORKFLOW_CONSUMERS suite=tests/c1.test.sh workflow=census run=bash tests/c1.test.sh
WORKFLOW_CONSUMERS suite=tests/c2.test.sh workflow=census run=bash tests/c2.test.sh
WORKFLOW_CONSUMERS suite=tests/c3.test.sh workflow=census run=bash tests/c3.test.sh
WORKFLOW_CONSUMERS suite=tests/c4.test.sh workflow=census run=bash tests/c4.test.sh
WORKFLOW_CONSUMERS suite=tests/c5.test.sh workflow=census run=bash tests/c5.test.sh
WORKFLOW_CONSUMERS suite=tests/c6.test.sh workflow=census run=bash tests/c6.test.sh
WORKFLOW_CONSUMERS suite=tests/n1.test.sh workflow=ci.yml run=bash tests/n1.test.sh
WORKFLOW_CONSUMERS suite=tests/n2.test.sh workflow=ci.yml run=bash tests/n2.test.sh
WORKFLOW_CONSUMERS suite=tests/n3.test.sh workflow=ci.yml run=bash tests/n3.test.sh
WORKFLOW_CONSUMERS selected=9
WORKFLOW_CONSUMERS running: tests/c1.test.sh
WORKFLOW_CONSUMERS running: tests/c2.test.sh
WORKFLOW_CONSUMERS running: tests/c3.test.sh
WORKFLOW_CONSUMERS red: bash tests/c3.test.sh
    c3 failed
WORKFLOW_CONSUMERS running: tests/c4.test.sh
WORKFLOW_CONSUMERS running: tests/c5.test.sh
WORKFLOW_CONSUMERS running: tests/c6.test.sh
WORKFLOW_CONSUMERS running: tests/n1.test.sh
WORKFLOW_CONSUMERS running: tests/n2.test.sh
WORKFLOW_CONSUMERS running: tests/n3.test.sh
GOLD
)"
GOLD_S43="$(cat <<'GOLD'
WORKFLOW_CONSUMERS suite=tests/deps.test.sh verdict=SKIP reason=needs-deps
WORKFLOW_CONSUMERS suite=tests/c1.test.sh workflow=census run=bash tests/c1.test.sh
WORKFLOW_CONSUMERS suite=tests/N1.test.sh workflow=ci.yml run=bash tests/N1.test.sh
WORKFLOW_CONSUMERS suite=tests/N2.test.sh workflow=ci.yml run=bash tests/N2.test.sh
WORKFLOW_CONSUMERS suite=tests/N3.test.sh workflow=ci.yml run=bash tests/N3.test.sh
WORKFLOW_CONSUMERS selected=4
WORKFLOW_CONSUMERS running: tests/c1.test.sh
WORKFLOW_CONSUMERS running: tests/N1.test.sh
WORKFLOW_CONSUMERS running: tests/N2.test.sh
WORKFLOW_CONSUMERS running: tests/N3.test.sh
GOLD
)"

if want S1; then mk_repo s1; assert_fixture_dir "$R"; printf 'on: pull_request\n' > "$R/.github/workflows/new.yml"; commit_all s1
  sel --base main; [[ "$RC" == 0 ]] && has "$SEL_CENSUS" && has 'WORKFLOW_CONSUMERS selected=1'
  row "S1 a new workflow selects the census row (no suite names it)" $?; fi
if want S2; then mk_repo s2; assert_fixture_dir "$R"; echo '  step: x' >> "$R/.github/workflows/main-health-monitor.yml"; commit_all s2
  sel --base main; [[ "$RC" == 0 ]] && has "$SEL_CENSUS" && has 'WORKFLOW_CONSUMERS selected=2' \
    && has 'WORKFLOW_CONSUMERS suite=tests/names-mhm.test.sh workflow=main-health-monitor.yml run=bash tests/names-mhm.test.sh'
  row "S2 a step added to main-health-monitor.yml selects the suite naming it, plus the census" $?; fi
if want S3; then mk_repo s3; assert_fixture_dir "$R"; echo x > "$R/README.md"; commit_all s3
  sel --base main; [[ "$RC" == 0 && "$OUT" == 'WORKFLOW_CONSUMERS selected=0' ]]
  row "S3 no workflow change -> selected=0, exit 0, nothing else" $?; fi
if want S4; then mk_repo s4; assert_fixture_dir "$R"; git -C "$R" rm -q scripts/workflow-consumer-census.tsv; echo x >> "$R/.github/workflows/ci.yml"; commit_all s4
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS blocked reason=registry-missing' && ! grep -q 'selected=' <<<"$OUT"
  row "S4 registry deleted -> blocked registry-missing, exit 2, no selected= line" $?; fi
if want S5; then mk_repo s5; assert_fixture_dir "$R"; git -C "$R" rm -q .github/workflows/main-health-monitor.yml; commit_all s5
  sel --base main; [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS suite=tests/names-mhm.test.sh workflow=main-health-monitor.yml ' <<<"$OUT"
  row "S5 a workflow deleted on the branch still selects the suite naming it" $?; fi
if want S6; then mk_repo s6; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s6
  sel --base no-such-ref; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS blocked reason=diff-failed' && ! grep -q 'selected=' <<<"$OUT"
  row "S6 an unreadable --base -> blocked diff-failed, exit 2, never selected=0" $?; fi
if want S7; then mk_repo s7; assert_fixture_dir "$R"; : > "$R/enum.scripts"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s7
  sel --base main; [[ "$RC" == 2 ]] && grep -q '^WORKFLOW_CONSUMERS blocked reason=enumerate-failed group=scripts' <<<"$OUT" && ! grep -q 'selected=' <<<"$OUT"
  row "S7 the enumerate probe prints no SUITE_COMMAND records -> blocked enumerate-failed, exit 2, never selected=0" $?; fi
if want S8; then mk_repo s8; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s8
  sel --base main; [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS suite=tests/names-ci-a.test.sh workflow=ci.yml run=bash tests/names-ci-a.test.sh' \
    && has 'WORKFLOW_CONSUMERS suite=tests/names-ci-b.test.sh workflow=ci.yml run=bash tests/names-ci-b.test.sh'
  row "S8 two suites name the changed workflow -> both selected" $?; fi
if want S9; then mk_repo s9; assert_fixture_dir "$R"; mkdir -p "$R/docs"; git -C "$R" mv .github/workflows/main-health-monitor.yml docs/mhm.yml; commit_all s9
  sel --base main; [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS suite=tests/names-mhm.test.sh workflow=main-health-monitor.yml ' <<<"$OUT"
  row "S9 a workflow renamed out of .github/workflows/ selects the suite naming its old path" $?; fi
if want S10; then mk_repo s10; assert_fixture_dir "$R"; printf 'census\ttests/untracked.test.sh\tlive-tree: x\n' >> "$R/scripts/workflow-consumer-census.tsv"
  echo x >> "$R/.github/workflows/ci.yml"; commit_all s10
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS suite=tests/untracked.test.sh status=missing' && ! grep -q 'selected=' <<<"$OUT"
  row "S10 a registry row naming an untracked path -> status=missing, exit 2" $?; fi
if want S10d; then mk_repo s10d; assert_fixture_dir "$R"; printf 'census\ttests\tlive-tree: a directory, not a suite\n' >> "$R/scripts/workflow-consumer-census.tsv"
  echo x >> "$R/.github/workflows/ci.yml"; commit_all s10d
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS suite=tests status=missing' && ! grep -q 'selected=' <<<"$OUT"
  row "S10d a registry row naming a tracked directory (many paths, none the row) -> status=missing (TD-FR3)" $?; fi
if want S10b; then mk_repo s10b; assert_fixture_dir "$R"; printf 'census\ttests/census.test.s?\tlive-tree: a glob, not a suite\n' >> "$R/scripts/workflow-consumer-census.tsv"
  echo x >> "$R/.github/workflows/ci.yml"; commit_all s10b
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS suite=tests/census.test.s? status=missing' && ! grep -q 'selected=' <<<"$OUT"
  row "S10b a registry row that is a glob matching one tracked suite -> status=missing (literal path, never a pathspec)" $?; fi
if want S10c; then mk_repo s10c; assert_fixture_dir "$R"; suite_stub "$R" tests/orphan.test.sh 'F=".github/workflows/ci.yml"'
  printf 'census\ttests/orphan.test.sh\tlive-tree: tracked, but no registration runs it\n' >> "$R/scripts/workflow-consumer-census.tsv"; commit_all s10c
  sel --census-check; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-unregistered suite=tests/orphan.test.sh' && ! grep -q 'census-check ok' <<<"$OUT"
  row "S10c a census row naming a tracked but unregistered suite -> census-unregistered, --census-check exit 2" $?; fi
if want S11; then mk_repo s11; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s11
  sel --base main; [[ "$RC" == 0 ]] && ! grep -q 'suite=tests/myci.test.sh\|suite=tests/prose.test.sh' <<<"$OUT" && has 'WORKFLOW_CONSUMERS selected=3'
  row "S11 a ci.yml edit selects neither a myci.yml suite nor a prose mention" $?; fi
if want S12; then mk_repo s12; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s12
  # --jobs 1 (#14136): under the pool census.test.sh and names-ci-a start together on two free workers, so the ran.log
  # order check (and M13) would be a coin flip there; S12p carries the pool arm
  sel --base main --cap 1 --run --jobs 1
  [[ "$RC" == 0 ]] && has "$SEL_CENSUS" && has 'WORKFLOW_CONSUMERS truncated cap=1 remaining=1' && has 'WORKFLOW_CONSUMERS selected=2' \
    && has 'WORKFLOW_CONSUMERS dropped suite=tests/names-ci-b.test.sh workflow=ci.yml' \
    && [[ "$(grep -c '^WORKFLOW_CONSUMERS suite=.* run=' <<<"$OUT")" == 2 && "$(head -n 1 "$R/ran.log" 2>/dev/null)" == census.test.sh ]] \
    && [[ "$(grep -c '' "$R/ran.log")" == 2 ]]
  row "S12 cap 1 with a census row and two name-matched suites -> census first and uncut, one name-matched, the cut one named dropped, truncated remaining=1" $?; fi
if want S13; then mk_repo s13; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s13
  sel --base main; [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS suite=tests/deps.test.sh verdict=SKIP reason=needs-deps'
  row "S13 a non-scripts candidate naming the workflow -> SKIP needs-deps" $?; fi
if want S14; then mk_repo s14; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s14; touch "$R/red.names-ci-b.test.sh"
  sel --base main --run; [[ "$RC" == 1 ]] && has 'WORKFLOW_CONSUMERS red: bash tests/names-ci-b.test.sh' \
    && has 'WORKFLOW_CONSUMERS running: tests/names-ci-a.test.sh' && grep -qx 'names-ci-a.test.sh' "$R/ran.log"
  row "S14 --run with one red suite -> exit 1 naming it, the others still ran" $?; fi
if want S15a; then mk_repo s15a; assert_fixture_dir "$R"; suite_stub "$R" tests/glob2.test.sh 'for f in .github/workflows/*.yml; do :; done'
  printf 'SUITE_COMMAND\ttests/glob2\tbash\ttests/glob2.test.sh\n' >> "$R/enum.scripts"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s15a
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-unclassified suite=tests/glob2.test.sh' && ! grep -q 'selected=' <<<"$OUT"
  row "S15a a registered suite globbing the directory in neither row kind -> census-unclassified, exit 2" $?; fi
if want S15b; then mk_repo s15b; assert_fixture_dir "$R"; printf 'kind\tsuite\twhy\n' > "$R/scripts/workflow-consumer-census.tsv"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s15b
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-unclassified suite=tests/census.test.sh'
  row "S15b the seeded census row deleted -> its suite is census-unclassified" $?; fi
if want S15c; then mk_repo s15c; assert_fixture_dir "$R"; printf 'exclude\ttests/names-mhm.test.sh\t\n' >> "$R/scripts/workflow-consumer-census.tsv"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s15c
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-bad-reason suite=tests/names-mhm.test.sh'
  row "S15c an exclude row with an empty reason -> census-bad-reason, exit 2" $?; fi
if want S15d; then mk_repo s15d; assert_fixture_dir "$R"; printf 'exclude\ttests/names-mhm.test.sh\tseems fine: it is ok\n' >> "$R/scripts/workflow-consumer-census.tsv"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s15d
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-bad-reason suite=tests/names-mhm.test.sh'
  row "S15d an exclude row whose category is outside the closed set -> census-bad-reason" $?; fi
if want S15e; then mk_repo s15e; assert_fixture_dir "$R"; printf 'exclude\ttests/names-mhm.test.sh\tnamed-file: reads main-health-monitor.yml by name\n' >> "$R/scripts/workflow-consumer-census.tsv"
  suite_stub "$R" tests/glob2.test.sh '# for f in .github/workflows/*.yml (a comment, not a read)'
  printf 'SUITE_COMMAND\ttests/glob2\tbash\ttests/glob2.test.sh\n' >> "$R/enum.scripts"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s15e
  sel --census-check; [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS census-check ok rows=2' <<<"$OUT"
  row "S15e control: a valid exclude row and an idiom only in a comment -> census-check ok" $?; fi
if want S15n; then mk_repo s15n; assert_fixture_dir "$R"
  # a named-file row whose file reaches its workflow only by a composed path is never name-matched (SE-E1)
  suite_stub "$R" tests/composed.test.sh 'for wf in ci.yml; do cat ".github/workflows/$wf"; done'
  printf 'SUITE_COMMAND\ttests/composed\tbash\ttests/composed.test.sh\n' >> "$R/enum.scripts"
  printf 'exclude\ttests/composed.test.sh\tnamed-file: reads ci.yml\n' >> "$R/scripts/workflow-consumer-census.tsv"; commit_all s15n
  sel --census-check; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-bad-reason suite=tests/composed.test.sh (named-file: the file never spells .github/workflows/ci.yml, so a ci.yml edit never selects it; make it a census row or an exclude cost: row, then run --census-check)'
  row "S15n a named-file row whose file never spells its workflow's literal path -> census-bad-reason, exit 2 (SE-E1)" $?; fi
if want S15o; then mk_repo s15o; assert_fixture_dir "$R"
  # the file spells one workflow the reason names but not the other: the second is never selected (ARCH-E2-1)
  suite_stub "$R" tests/half.test.sh 'cat .github/workflows/ci.yml; for wf in infra.yml; do cat ".github/workflows/$wf"; done'
  printf 'SUITE_COMMAND\ttests/half\tbash\ttests/half.test.sh\n' >> "$R/enum.scripts"
  printf 'exclude\ttests/half.test.sh\tnamed-file: reads ci.yml and infra.yml\n' >> "$R/scripts/workflow-consumer-census.tsv"; commit_all s15o
  sel --census-check; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-bad-reason suite=tests/half.test.sh (named-file: the file never spells .github/workflows/infra.yml, so a infra.yml edit never selects it; make it a census row or an exclude cost: row, then run --census-check)'
  row "S15o a named-file row whose file spells only ONE of the workflows its reason names -> census-bad-reason, exit 2 (ARCH-E2-1)" $?; fi
if want S15f; then mk_repo s15f; assert_fixture_dir "$R"; printf 'plugins/x\t1\tmeasured\ntests/census\t450001\tmeasured\n' > "$R/scripts/suite-durations.tsv"; commit_all s15f
  sel --census-check; [[ "$RC" == 2 ]] && grep -q '^WORKFLOW_CONSUMERS census-over-budget total_ms=450001 limit_ms=450000' <<<"$OUT"
  row "S15f census rows summing past 450000 ms of suite-durations -> census-over-budget, exit 2" $?; fi
if want S15g; then mk_repo s15g
  sel --census-check; [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS census-budget total_ms=60000 limit_ms=450000 rows=1 unmeasured=1$' <<<"$OUT"
  row "S15g an unmeasured census suite is charged 60000 ms" $?; fi
if want S15p; then mk_repo s15p; assert_fixture_dir "$R"; printf 'plugins/x\t1\tmeasured\ntests/census\t1658\tfloor\n' > "$R/scripts/suite-durations.tsv"; commit_all s15p
  # a `floor` row is the generator's default weight for a suite with no run, not a timing (PAT-C2-1)
  sel --census-check; [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS census-budget total_ms=60000 limit_ms=450000 rows=1 unmeasured=1$' <<<"$OUT"
  row "S15p a census suite whose only duration row is a floor default is charged 60000 ms as unmeasured (PAT-C2-1)" $?; fi
# S15h-S15l (F4f'): every `.github/workflows` reference not followed by a filename is a directory read; a filename is not.
s15_spell() {  # <row-id> <repo> <the suite's one body line> <red|clean> <label>
  mk_repo "$2"; assert_fixture_dir "$R"; suite_stub "$R" tests/spell.test.sh "$3"
  printf 'SUITE_COMMAND\ttests/spell\tbash\ttests/spell.test.sh\n' >> "$R/enum.scripts"; commit_on_main "$2-fixture"
  echo x >> "$R/.github/workflows/ci.yml"; commit_all "$2"
  sel --base main
  if [[ "$4" == red ]]; then
    [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-unclassified suite=tests/spell.test.sh' && ! grep -q 'selected=' <<<"$OUT"
  else
    [[ "$RC" == 0 ]] && ! grep -q 'census-unclassified' <<<"$OUT" \
      && has 'WORKFLOW_CONSUMERS suite=tests/spell.test.sh workflow=ci.yml run=bash tests/spell.test.sh'
  fi
  row "$1 $5" $?
}
if want S15h; then s15_spell S15h s15h 'WF_DIR="${WF_DIR:-$ROOT/.github/workflows}"' red "a defaulted dir variable ending in .github/workflows} -> census-unclassified"; fi
if want S15i; then s15_spell S15i s15i 'git ls-files .github/workflows | grep x' red "git ls-files .github/workflows -> census-unclassified"; fi
if want S15j; then s15_spell S15j s15j 'load(root + "/.github/workflows/" + f)' red "a \"/.github/workflows/\" + f concatenation -> census-unclassified"; fi
if want S15k; then s15_spell S15k s15k '"$D/.github/workflows/$wf"' red "a .github/workflows/\$wf variable filename -> census-unclassified"; fi
if want S15l; then s15_spell S15l s15l 'F=".github/workflows/ci.yml"' clean "negative: a suite whose only reference is .github/workflows/ci.yml is not flagged (name-matched instead)"; fi
if want S16; then mk_repo s16; assert_fixture_dir "$R"; echo 127 > "$R/enum.rc"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s16
  sel --base main; [[ "$RC" == 2 ]] && grep -q '^WORKFLOW_CONSUMERS blocked reason=enumerate-failed group=scripts rc=127' <<<"$OUT"
  row "S16 an enumerate probe exiting 127 -> exit 2 with a named reason, never selected=0" $?; fi
if want S17; then mk_repo s17
  sel --changed-from "$R/no-such-list.txt"; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS blocked reason=changed-list-unreadable' && ! grep -q 'selected=' <<<"$OUT"
  row "S17 --changed-from unreadable -> blocked changed-list-unreadable, exit 2" $?; fi
# S18 (CTO Q1): a consumer the branch diff itself touches still runs here: the lane's branch tier runs only
# `*.test.sh`-shaped names and is capped, so it does not cover a `.py` lint (or a capped-out suite).
if want S18; then mk_repo s18; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; echo '# edit' >> "$R/tests/names-ci-a.test.sh"
  cat > "$R/tests/lint_ci.py" <<'PYSTUB'
import os
F = ".github/workflows/ci.yml"
top = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with open(os.path.join(top, "ran.log"), "a") as fh:
    fh.write("lint_ci.py\n")
PYSTUB
  printf 'SUITE_COMMAND\ttests/lint-ci\tpython3\ttests/lint_ci.py\n' >> "$R/enum.scripts"; commit_all s18
  sel --base main --run; [[ "$RC" == 0 ]] && ! grep -q 'branch-tier' <<<"$OUT" \
    && has 'WORKFLOW_CONSUMERS suite=tests/names-ci-a.test.sh workflow=ci.yml run=bash tests/names-ci-a.test.sh' \
    && has 'WORKFLOW_CONSUMERS suite=tests/lint_ci.py workflow=ci.yml run=python3 tests/lint_ci.py' \
    && grep -qx 'names-ci-a.test.sh' "$R/ran.log" && grep -qx 'lint_ci.py' "$R/ran.log"
  row "S18 consumers the branch diff touches (a .test.sh and a .py lint) are selected and run, never SKIPped" $?; fi
if want S28; then mk_repo s28; assert_fixture_dir "$R"; mkdir -p "$R/tests/scripts"
  printf 'F = ".github/workflows/ci.yml"\n' > "$R/tests/scripts/test_lint_ci.py"
  printf 'SUITE_COMMAND\ttests/ut-lint-ci\tpython3\t-m\tunittest\ttests.scripts.test_lint_ci\n' >> "$R/enum.scripts"; commit_on_main s28
  echo x >> "$R/.github/workflows/ci.yml"; commit_all s28b
  sel --base main; [[ "$RC" == 0 ]] \
    && grep -q '^WORKFLOW_CONSUMERS suite=tests/scripts/test_lint_ci.py workflow=ci.yml run=python3 -m unittest tests.scripts.test_lint_ci$' <<<"$OUT"
  row "S28 a python3 -m unittest <module> suite resolves to its .py file and is selected by name (CQ-5)" $?; fi
# FR1-F1: record resolution. S29 a directory registration stands for each tracked test file under it (an untracked
# or non-test file under it is not one); S30 module spellings resolve; S31 anything still unresolved, or a module/path
# token that would leave the tracked tree, fails closed with exit 2.
if want S29; then mk_repo s29; assert_fixture_dir "$R"; mkdir -p "$R/tests/js"
  printf 'const F = ".github/workflows/ci.yml";\n' > "$R/tests/js/a.test.ts"
  printf 'const F = ".github/workflows/ci.yml";\n' > "$R/tests/js/helper.ts"
  printf 'F = ".github/workflows/ci.yml"\n' > "$R/tests/js/test_py.py"
  printf 'SUITE_COMMAND\ttests/js-dir\tbun\ttest\ttests/js/\n' >> "$R/enum.bun"; commit_on_main s29
  echo x >> "$R/.github/workflows/ci.yml"; commit_all s29b
  printf 'const F = ".github/workflows/ci.yml";\n' > "$R/tests/js/untracked.test.ts"
  sel --base main; [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS suite=tests/js/a.test.ts verdict=SKIP reason=needs-deps' \
    && ! grep -q 'helper.ts\|untracked.test.ts\|test_py.py' <<<"$OUT"
  row "S29 a bun directory registration expands to its tracked JS/TS test files: a.test.ts is selected (SKIP needs-deps); helper.ts, a test_*.py and an untracked test file are not" $?; fi
if want S15m; then mk_repo s15m; assert_fixture_dir "$R"
  # the budget line BEFORE the SKIPped row is added is the baseline; the row must leave it byte-identical apart
  # from rows=N+1 (a mutant that prints the ms=0 line but still charges the row moves total_ms or unmeasured)
  sel --census-check; b15m="$(grep -o 'census-budget total_ms=[0-9]* limit_ms=[0-9]* rows=[0-9]* unmeasured=[0-9]*' <<<"$OUT")"
  b15m_rows="${b15m#* rows=}"; b15m_rows="${b15m_rows%% *}"
  printf 'census\ttests/deps.test.sh\tlive-tree: a bun-group reader\n' >> "$R/scripts/workflow-consumer-census.tsv"; commit_all s15m
  sel --census-check; [[ "$RC" == 0 && -n "$b15m" ]] && has 'WORKFLOW_CONSUMERS census-cost suite=tests/deps.test.sh ms=0 skip=needs-deps' \
    && has "WORKFLOW_CONSUMERS ${b15m/ rows=$b15m_rows / rows=$((b15m_rows + 1)) }"
  row "S15m a census row the lane SKIPs (needs-deps) costs 0 in the census budget: total_ms and unmeasured equal the baseline without it, and the check passes (V-1, TD-E1)" $?; fi
if want S30; then mk_repo s30; assert_fixture_dir "$R"; mkdir -p "$R/tests/scripts"
  for n in a b c; do printf 'F = ".github/workflows/ci.yml"\n' > "$R/tests/scripts/test_$n.py"; done
  {
    printf 'SUITE_COMMAND\ttests/ut-a\tpython3\t-m\tunittest\t-v\ttests.scripts.test_a\n'
    printf 'SUITE_COMMAND\ttests/ut-b\tpython3\t-m\tunittest\ttests.scripts.test_b.C.test_x\n'
    printf 'SUITE_COMMAND\ttests/pt-c\tpython3\t-m\tpytest\ttests.scripts.test_c::t\n'
  } >> "$R/enum.scripts"
  # priced (1000 ms each) so R1 admission under CENSUS_WALL_MS=142000 cannot cost-drop a spelling this row asserts
  printf 'tests/ut-a\t1000\tmeasured\ntests/ut-b\t1000\tmeasured\ntests/pt-c\t1000\tmeasured\n' >> "$R/scripts/suite-durations.tsv"
  commit_on_main s30
  echo x >> "$R/.github/workflows/ci.yml"; commit_all s30b
  sel --base main; [[ "$RC" == 0 ]] \
    && grep -q '^WORKFLOW_CONSUMERS suite=tests/scripts/test_a.py workflow=ci.yml run=python3 -m unittest -v tests.scripts.test_a$' <<<"$OUT" \
    && grep -q '^WORKFLOW_CONSUMERS suite=tests/scripts/test_b.py workflow=ci.yml run=python3 -m unittest tests.scripts.test_b.C.test_x$' <<<"$OUT" \
    && grep -q '^WORKFLOW_CONSUMERS suite=tests/scripts/test_c.py workflow=ci.yml run=python3 -m pytest tests.scripts.test_c::t$' <<<"$OUT"
  row "S30 module spellings resolve: -m unittest -v a.b.c, a.b.C.test_x (longest tracked prefix), -m pytest a.b::t" $?; fi
if want S31; then v=0; k31=0
  for bad in '-m\tunittest\t.tests.names-ci-a' '-m\tunittest\ttests..names-ci-a' '-m\tunittest\ttests/names-ci-a' \
             '-m\tunittest\tdiscover\t-s\ttests' 'ABS'; do
    mk_repo "s31-$((++k31))"; assert_fixture_dir "$R"
    if [[ "$bad" == ABS ]]; then printf 'SUITE_COMMAND\ttests/bad\tbash\t%s/tests/names-ci-a.test.sh\n' "$R" >> "$R/enum.scripts"
    else printf "SUITE_COMMAND\ttests/bad\tpython3\t$bad\n" >> "$R/enum.scripts"; fi
    echo x >> "$R/.github/workflows/ci.yml"; commit_all "s31-$k31"
    sel --base main; { [[ "$RC" == 2 ]] && grep -q '^WORKFLOW_CONSUMERS blocked reason=unresolved suite=tests/bad argv=' <<<"$OUT"; } || { v=1; break; }
  done
  (( v == 0 )); row "S31 an unresolved record (leading-dot, .., /-bearing module, discover -s, an absolute path) -> exit 2, blocked reason=unresolved" $?; fi
if want S19; then mk_repo s19; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s19
  sel --base main; [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS suite=tests/rows.test.sh verdict=SKIP reason=rows-split'
  row "S19 a --rows-split candidate -> SKIP rows-split" $?; fi
if want S20; then mk_repo s20; assert_fixture_dir "$R"; printf 'census\ttests/census.test.sh\tlive-tree: x\n' > "$R/scripts/workflow-consumer-census.tsv"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s20
  sel --base main; [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS blocked reason=registry-bad-header' && ! grep -q 'selected=' <<<"$OUT"
  row "S20 a registry with no header -> registry-bad-header (not registry-missing)" $?; fi
if want S22; then mk_repo s22; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s22
  printf '.github/workflows/main-health-monitor.yml\nscripts/x.sh\n' > "$R/changed.txt"
  sel --changed-from "$R/changed.txt"; [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS selected=2' \
    && grep -q '^WORKFLOW_CONSUMERS suite=tests/names-mhm.test.sh ' <<<"$OUT" && ! grep -q 'names-ci-' <<<"$OUT"
  row "S22 --changed-from is the only changed set read (the committed ci.yml edit is not re-diffed)" $?; fi
# S23 (F4e' fairness): three ci.yml-only suites first in enumerate order, one naming ci.yml AND main-health-monitor.yml
# last; both workflows edited, --cap 2. Round-robin, rarest first: the shared suite is taken through main-health-monitor.yml.
s23_ok() {
  [[ "$RC" == 0 ]] && [[ "$(grep -m1 '^WORKFLOW_CONSUMERS suite=.* run=' <<<"$OUT")" == "$SEL_CENSUS" ]] \
    && has 'WORKFLOW_CONSUMERS suite=tests/both.test.sh workflow=main-health-monitor.yml run=bash tests/both.test.sh' \
    && [[ "$(grep -cE '^WORKFLOW_CONSUMERS suite=tests/(names-ci-a|names-ci-b|ci-c)\.test\.sh workflow=ci\.yml run=' <<<"$OUT")" == 1 ]] \
    && [[ "$(grep -c '^WORKFLOW_CONSUMERS dropped ' <<<"$OUT")" == 2 ]] \
    && [[ "$(grep -cE '^WORKFLOW_CONSUMERS dropped suite=tests/(names-ci-a|names-ci-b|ci-c)\.test\.sh workflow=ci\.yml$' <<<"$OUT")" == 2 ]] \
    && has 'WORKFLOW_CONSUMERS truncated cap=2 remaining=2' && has 'WORKFLOW_CONSUMERS selected=3'
}
if want S23; then mk_repo s23; assert_fixture_dir "$R"
  suite_stub "$R" tests/ci-c.test.sh 'F=".github/workflows/ci.yml"'
  suite_stub "$R" tests/both.test.sh 'A=".github/workflows/ci.yml"' 'B=".github/workflows/main-health-monitor.yml"'
  {
    printf 'SUITE_COMMAND\ttests/census\tbash\ttests/census.test.sh\n'
    printf 'SUITE_COMMAND\ttests/names-ci-a\tbash\ttests/names-ci-a.test.sh\n'
    printf 'SUITE_COMMAND\ttests/names-ci-b\tbash\ttests/names-ci-b.test.sh\n'
    printf 'SUITE_COMMAND\ttests/ci-c\tbash\ttests/ci-c.test.sh\n'
    printf 'SUITE_COMMAND\ttests/both\tbash\ttests/both.test.sh\n'
  } > "$R/enum.scripts"
  printf 'SUITE_COMMAND\tdummy-bun\tbash\ttests/dummy.test.sh\n' > "$R/enum.bun"
  commit_on_main s23-fixture; echo x >> "$R/.github/workflows/ci.yml"; echo x >> "$R/.github/workflows/main-health-monitor.yml"; commit_all s23
  g "$R" diff --name-only main...HEAD > "$WORK/s23.list"
  sel --base main --cap 2; s23_ok; v=$?; o1="$OUT"
  sel --changed-from "$WORK/s23.list" --cap 2; s23_ok || v=1
  (( v == 0 )) || OUT="--- --base main:"$'\n'"$o1"$'\n'"--- --changed-from:"$'\n'"$OUT"
  row "S23 cap 2, three ci.yml-only suites then one naming both edited workflows -> the shared one via main-health-monitor.yml, one ci.yml-only, two dropped, census first (--base and --changed-from)" $v; fi
# S24 (F4a''): --base and --changed-from over the same diff list print byte-identical output.
if want S24; then mk_repo s24; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; echo x >> "$R/.github/workflows/main-health-monitor.yml"; commit_all s24
  g "$R" diff --name-only main...HEAD > "$WORK/s24.list"
  sel --base main; o1="$OUT" r1=$RC
  sel --changed-from "$WORK/s24.list"
  [[ "$r1" == 0 && "$RC" == 0 && "$o1" == "$OUT" ]] && has 'WORKFLOW_CONSUMERS selected=4'; v=$?
  (( v == 0 )) || OUT="--- --base main (rc=$r1):"$'\n'"$o1"$'\n'"--- --changed-from:"$'\n'"$OUT"
  row "S24 parity: --base main and --changed-from <the same diff list> print byte-identical output" $v; fi
# S25 (CQ-2): a blank line and a tab-only line in the enumerate dump are not records, never an unbound-variable abort.
if want S25; then mk_repo s25; assert_fixture_dir "$R"; printf '\n\t\n' >> "$R/enum.scripts"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s25
  sel --base main; [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS selected=3' && ! grep -q 'unbound' <<<"$OUT"
  row "S25 a blank and a tab-only line in the enumerate dump -> skipped, selected=3, exit 0" $?; fi
# S26a/S26b (GH-P2-3): a grep read error (rc 2) on a registered suite fails closed. A PATH grep shim returns 2 for
# tests/names-ci-a.test.sh only: S26a on the name-match read (no -v), S26b on the completeness read (-v).
s26() {  # <row-id> <repo> <-v|plain> <label>
  mk_repo "$2"; assert_fixture_dir "$R"; mkdir -p "$R/shim"; echo x >> "$R/.github/workflows/ci.yml"; commit_all "$2"
  local real; real="$(command -v grep)"
  { printf '#!/usr/bin/env bash\nv=0; hit=0\nfor a in "$@"; do [[ "$a" == -v ]] && v=1; [[ "$a" == tests/names-ci-a.test.sh ]] && hit=1; done\n'
    if [[ "$3" == -v ]]; then printf '(( hit && v )) && exit 2\n'; else printf '(( hit && !v )) && exit 2\n'; fi
    printf 'exec %q "$@"\n' "$real"; } > "$R/shim/grep"; chmod +x "$R/shim/grep"
  OUT="$(cd "$R" && PATH="$R/shim:$PATH" bash scripts/workflow-consumer-suites.sh --base main 2>&1)"; RC=$?
  [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS blocked reason=read-error suite=tests/names-ci-a.test.sh' && ! grep -q 'selected=' <<<"$OUT"
  row "$1 $4" $?
}
if want S26a; then s26 S26a s26a plain "a read error on the name-match grep -> blocked read-error, exit 2 (never 'not a consumer')"; fi
if want S26b; then s26 S26b s26b -v "a read error on the completeness grep -> blocked read-error, exit 2 (never 'not a reader')"; fi
# S27 (SEC-3): an option-shaped --base never reaches git diff.
if want S27; then mk_repo s27; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/ci.yml"; commit_all s27
  sel --base "--output=$R/pwned"; [[ "$RC" == 2 ]] && grep -q '^WORKFLOW_CONSUMERS blocked reason=usage base=--output=' <<<"$OUT" \
    && ! grep -q 'selected=' <<<"$OUT" && [[ -z "$(find "$R" -maxdepth 1 -name 'pwned*' -print -quit)" ]]
  row "S27 --base starting with '-' -> blocked usage, exit 2, git diff never sees it" $?; fi
# B1 (PAT-8): the three assert_fixture_dir copies that claim BYTE-IDENTICAL are.
if want B1; then
  afd() { awk '/^assert_fixture_dir\(\) \{/{on=1} on{print} on&&/^\}/{exit}' "$1"; }
  h="$(afd "$REPO_ROOT/plugins/soleur/test/test-helpers.sh")"; a="$(afd "$SUT")"; b="$(afd "${BASH_SOURCE[0]}")"
  OUT="helpers=$(wc -l <<<"$h") selector=$(wc -l <<<"$a") suite=$(wc -l <<<"$b")"; RC=0
  [[ -n "$h" && "$(wc -l <<<"$h")" -ge 5 && "$h" == "$a" && "$h" == "$b" ]]
  row "B1 assert_fixture_dir in the selector and this suite is byte-identical to test-helpers.sh's" $?; fi
if want P1; then mk_repo p1; assert_fixture_dir "$R"; echo 2 > "$R/enum.rc"; touch "$R/enum.hang"; echo x >> "$R/.github/workflows/ci.yml"; commit_all p1
  s=$(date +%s); OUT="$(cd "$R" && WORKFLOW_CONSUMERS_PROBE_TIMEOUT=2 bash scripts/workflow-consumer-suites.sh --base main --run 2>&1)"; RC=$?; e=$(( $(date +%s) - s ))
  [[ "$RC" == 124 && "$e" -lt 60 ]] && has 'WORKFLOW_CONSUMERS blocked reason=probe-timeout group=scripts bound=2s' && ! grep -q 'selected=\|running:' <<<"$OUT" && [[ ! -s "$R/ran.log" ]]
  v=$?; sleep 1; surv=0
  while read -r pid; do [[ -e "/proc/$pid/cmdline" ]] && grep -qa 'sleep' "/proc/$pid/cmdline" && { surv=1; kill "$pid" 2>/dev/null; }; done < "$R/enum.pids"
  (( v == 0 && surv == 0 )); v=$?
  row "P1 an enumerate probe past WORKFLOW_CONSUMERS_PROBE_TIMEOUT -> exit 124 with a blocked reason=probe-timeout line, nothing run, no probe survivor" $v; fi
if want P2; then
  grep -qxF 'PROBE_TIMEOUT="${WORKFLOW_CONSUMERS_PROBE_TIMEOUT:-90}"' "$SUT"; RC=$?; OUT=""
  row "P2 the enumerate-probe bound defaults to 90 s (the lane's own probe bound)" $RC; fi
if want N1; then mk_repo n1; assert_fixture_dir "$R"; echo x >> "$R/.github/workflows/deploy.yaml"; commit_all n1
  sel --base main; [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS suite=tests/deploy-yaml.test.sh workflow=deploy.yaml ' <<<"$OUT"
  row "N1 must-pass: a .yaml workflow selects the suite naming it" $?; fi
if want N2; then mk_repo n2; assert_fixture_dir "$R"; printf 'kind\tsuite\twhy\ncensus\ttests/census.test.sh\tlive-tree: WF_DIR  \t \n' > "$R/scripts/workflow-consumer-census.tsv"
  echo x >> "$R/.github/workflows/other.yml"; commit_all n2
  sel --base main; [[ "$RC" == 0 ]] && has "$SEL_CENSUS"
  row "N2 must-pass: a census row with trailing whitespace still selects" $?; fi
if want I1; then mk_repo i1
  sel --print-idiom; [[ "$RC" == 0 && "$OUT" == 'WORKFLOWS_DIR|\.github/workflows($|[^/A-Za-z0-9_.-]|/($|[^A-Za-z0-9_]))' ]]
  row "I1 --print-idiom prints the directory-read idiom S15 uses" $?; fi
# --- pool rows (#14136; plan Phase 1 table, Guard Contract 1-4) -------------------------------------------------------
# S12p: the pool arm of S12 (S12 itself is pinned to --jobs 1, where its ran.log order check is deterministic): driven
# on s32_fixture (6 census + 3 named across 4 workers) so at least one worker queue holds both kinds (`mixed >= 1`
# anti-vacuity) and on every `assign worker=` line all census rows precede all name-matched rows (D3, pinned by M13p).
if want S12p; then s32_fixture s12p
  psel s12p --base main --run; v=1; mixed=0
  if [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS assign worker=' <<<"$OUT"; then v=0
    while IFS= read -r a; do
      saw_c=0 saw_n=0
      IFS=, read -r -a sl <<<"${a##* suites=}"
      for s in "${sl[@]}"; do
        if [[ "$s" == tests/c*.test.sh ]]; then (( saw_n == 0 )) || v=1; saw_c=1
        else saw_n=1; fi
      done
      (( saw_c && saw_n )) && mixed=$((mixed + 1))
    done < <(grep '^WORKFLOW_CONSUMERS assign worker=' <<<"$OUT")
    (( mixed >= 1 )) || v=1
  fi
  row "S12p pool arm of S12: at least one worker queue holds both census and named rows (mixed=$mixed), and on every assign line census rows precede named rows" $v; fi
if want S32; then s32_fixture s32
  psel s32 --base main --run --jobs 1; v=1
  if [[ "$RC" == 0 && "$(nodone)" == "$GOLD_S32" ]]; then v=0
    for s in $S32_ALL; do [[ "$(grep -cE "^WORKFLOW_CONSUMERS done: tests/$s\.test\.sh rc=0 seconds=[0-9]+$" <<<"$OUT")" == 1 ]] || v=1; done
    [[ "$(grep -c '^WORKFLOW_CONSUMERS done: ' <<<"$OUT")" == 9 ]] || v=1
  fi
  row "S32 --jobs 1 is the serial reference: output minus done: lines equals the frozen origin/main golden, one done: rc=0 per suite (R6, D8)" $v; fi
if want S32r; then s32_fixture s32r; touch "$R/red.c3"
  psel s32r --base main --run --jobs 1
  [[ "$RC" == 1 && "$(nodone)" == "$GOLD_S32R" ]] && grep -qE '^WORKFLOW_CONSUMERS done: tests/c3\.test\.sh rc=1 seconds=[0-9]+$' <<<"$OUT"
  row "S32r --jobs 1 with a red census stub: exit 1, output minus done: lines equals the frozen golden (red block inline after the suite)" $?; fi
if want S32p; then s32_fixture s32p
  psel s32p --base main --run; v=1
  if [[ "$RC" == 0 ]]; then v=0
    for s in $S32_ALL; do
      [[ "$(grep -cxF "WORKFLOW_CONSUMERS running: tests/$s.test.sh" <<<"$OUT")" == 1 ]] || v=1
      [[ "$(grep -cE "^WORKFLOW_CONSUMERS done: tests/$s\.test\.sh rc=0 seconds=[0-9]+$" <<<"$OUT")" == 1 ]] || v=1
    done
    [[ "$(grep -cE '^WORKFLOW_CONSUMERS pool jobs=4 chain=3 free=6 star=0 load1=[^ ]+ epoch=[0-9]+$' <<<"$OUT")" == 1 ]] || v=1
    [[ "$(grep -cE '^WORKFLOW_CONSUMERS assign worker=[0-3] ms=[0-9]+ suites=[^ ]+$' <<<"$OUT")" == 4 ]] || v=1
    # the placement s32_fixture's header derives (#14252 W1): c6 joins the chain on worker 0
    has 'WORKFLOW_CONSUMERS assign worker=0 ms=63000 suites=tests/c1.test.sh,tests/c2.test.sh,tests/c6.test.sh,tests/n1.test.sh' || v=1
    has 'WORKFLOW_CONSUMERS assign worker=1 ms=120000 suites=tests/c3.test.sh,tests/n2.test.sh' || v=1
    has 'WORKFLOW_CONSUMERS assign worker=2 ms=120000 suites=tests/c4.test.sh,tests/n3.test.sh' || v=1
    has 'WORKFLOW_CONSUMERS assign worker=3 ms=60000 suites=tests/c5.test.sh' || v=1
    [[ "$(grep -cE '^WORKFLOW_CONSUMERS drain load1=[^ ]+ epoch=[0-9]+$' <<<"$OUT")" == 1 ]] || v=1
    ! grep -q 'rc-unreadable\|^WORKFLOW_CONSUMERS red:' <<<"$OUT" || v=1
  fi
  row "S32p pool completeness: exit 0, every selected suite has exactly one running: and one done: rc=0 line, one pool line, one assign line per worker (the derived placement), one drain line" $v; fi
if want S33; then s32_fixture s33; touch "$R/red.c4"
  psel s33 --base main --run; v=1
  if [[ "$RC" == 1 && "$(grep -c '^WORKFLOW_CONSUMERS red: ' <<<"$OUT")" == 1 ]] \
     && has 'WORKFLOW_CONSUMERS red: bash tests/c4.test.sh' && has '    c4 failed'; then
    dl="$(grep -n '^WORKFLOW_CONSUMERS drain ' <<<"$OUT" | head -n 1 | cut -d: -f1)"; rl="$(grep -n '^WORKFLOW_CONSUMERS red: ' <<<"$OUT" | cut -d: -f1)"
    v=0; [[ -n "$dl" && "$rl" -gt "$dl" ]] || v=1
    for s in $S32_ALL; do grep -qx "$s" "$R/ran.log" || v=1; done
  fi
  row "S33 a red off the chain (a free worker's suite): exit 1, its red: line and indented log tail printed once after drain, every other suite still ran" $v; fi
# S34 (R9): the rc file is the verdict channel. Control arm: all green, exit 0. Injection arm: c3 (ORDERED index 2 in
# s32_fixture) pre-creates its own rc temp path as a DIRECTORY, so the worker's temp write fails and no rc file appears;
# the row couples to the selector's internal `$WORK/rc.<idx>.tmp` name on purpose.
if want S34c; then s32_fixture s34c
  psel s34c --base main --run; [[ "$RC" == 0 ]] && ! grep -q '^WORKFLOW_CONSUMERS red:' <<<"$OUT"
  row "S34c rc contract, control arm: an all-green pool exits 0 with no red: line" $?; fi
if want S34i; then pool_repo s34i
  pstub c1 census token -; pstub c2 census token -
  pstub c3 census free - 'for d in "$TMPDIR"/wcs.*/; do mkdir -p "${d}rc.2.tmp"; done'
  pstub c4 census free -; pool_commit
  psel s34i --base main --run
  [[ "$RC" == 1 ]] && has 'WORKFLOW_CONSUMERS red: bash tests/c3.test.sh (rc-unreadable)' && [[ "$(grep -c '^WORKFLOW_CONSUMERS red: ' <<<"$OUT")" == 1 ]]
  row "S34i rc contract, injection arm: a suite whose rc file never appears is red: ... (rc-unreadable), exit 1" $?; fi
# S35 (Guard 2): A and B carry lock:test-all; F1 and F2 are token-free. A holds until B starts, F1/F2 until each other.
s35_fixture() {
  pool_repo "$1"
  pstub A census token - 'P=B' "$HOLD_PAIR"; pstub B census token - 'P=A' "$HOLD_PAIR"
  pstub F1 census free - 'P=F2' "$HOLD_PAIR"; pstub F2 census free - 'P=F1' "$HOLD_PAIR"
  pool_commit
}
# s35_serialized <a> <b>: in the event log every start of one follows the other's end
s35_serialized() {
  local ev="$MARK/events" sa sb ea eb
  sa="$(grep -n "^start $1\$" "$ev" | cut -d: -f1)"; ea="$(grep -n "^end $1\$" "$ev" | cut -d: -f1)"
  sb="$(grep -n "^start $2\$" "$ev" | cut -d: -f1)"; eb="$(grep -n "^end $2\$" "$ev" | cut -d: -f1)"
  [[ -n "$sa" && -n "$sb" && -n "$ea" && -n "$eb" ]] && { (( sb > ea )) || (( sa > eb )); }
}
if want S35p; then s35_fixture s35p
  psel s35p --base main --run
  [[ "$RC" == 0 && "$(cat "$MARK/seen.A" 2>/dev/null)" == alone && "$(cat "$MARK/seen.B" 2>/dev/null)" == alone ]] \
    && s35_serialized A B && [[ "$(cat "$MARK/seen.F1" 2>/dev/null)" == met && "$(cat "$MARK/seen.F2" 2>/dev/null)" == met ]]
  v=$?; (( v == 0 )) || OUT="$OUT"$'\n'"events: $(tr '\n' ' ' < "$MARK/events" 2>/dev/null) seen: $(head -n 1 "$MARK"/seen.* 2>/dev/null | tr '\n' ' ')"
  row "S35p chain exclusion (pool): the lock:test-all pair never meets and is serialized in the event log; the token-free pair meets (anti-vacuity)" $v; fi
if want S35s; then s35_fixture s35s; assert_fixture_dir "$MARK"; echo 20 > "$MARK/cap"
  psel s35s --base main --run --jobs 1
  [[ "$RC" == 0 && "$(cat "$MARK/seen.F1" 2>/dev/null)" == alone && "$(cat "$MARK/seen.F2" 2>/dev/null)" == alone ]]
  row "S35s chain exclusion (serial control): under --jobs 1 the token-free pair records alone (a harness that always records met fails)" $?; fi
if want S36; then pool_repo s36
  pstub star census star -
  pstub H1 census free - "$HOLD_STAR"; pstub H2 census free - "$HOLD_STAR"; pstub H3 census free - "$HOLD_STAR"
  pool_commit
  psel s36 --base main --run; v=1
  ss="$(grep -n '^start star$' "$MARK/events" 2>/dev/null | cut -d: -f1)"
  if [[ "$RC" == 0 && -n "$ss" ]]; then v=0
    for h in H1 H2 H3; do e="$(grep -n "^end $h\$" "$MARK/events" | cut -d: -f1)"; [[ -n "$e" ]] && (( ss > e )) || v=1; done
  fi
  (( v == 0 )) || OUT="$OUT"$'\n'"events: $(tr '\n' ' ' < "$MARK/events" 2>/dev/null)"
  row "S36 a * row (first in selection order) starts only after every other suite has ended (the drain)" $v; fi
# S38 (D4): --census-check adds census-wall beside the unchanged census-budget line (frozen from the origin/main
# selector on the same fixtures).
if want S38a; then pool_repo s38a; pstub c1 census token 142001; pool_commit
  psel s38a --census-check
  [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-budget total_ms=142001 limit_ms=450000 rows=1 unmeasured=0' \
    && has 'WORKFLOW_CONSUMERS census-wall ms=142001 jobs=4 limit_ms=142000' \
    && has 'WORKFLOW_CONSUMERS assign worker=0 ms=142001 suites=tests/c1.test.sh' \
    && grep -q '^WORKFLOW_CONSUMERS census-wall-over-budget ms=142001 limit_ms=142000 (' <<<"$OUT" && ! grep -q 'census-check ok' <<<"$OUT"
  row "S38a a 142001 ms census token chain -> census-wall ms=142001 jobs=4 limit_ms=142000, assign lines, census-wall-over-budget, exit 2; census-budget line unchanged" $?; fi
if want S38b; then pool_repo s38b; pstub c1 census token 142000; pstub f1 census free 80000; pstub f2 census free 80000; pstub f3 census free 80000; pool_commit
  psel s38b --census-check
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS census-budget total_ms=382000 limit_ms=450000 rows=4 unmeasured=0' \
    && has 'WORKFLOW_CONSUMERS census-wall ms=142000 jobs=4 limit_ms=142000' && has 'WORKFLOW_CONSUMERS census-check ok rows=4' \
    && ! grep -q 'census-wall-over-budget' <<<"$OUT"
  row "S38b exact 142000 ms boundary + multi-worker census (total 382000 > 142000, wall=142000) -> census-check ok (must-pass)" $?; fi
if want S38c; then pool_repo s38c; pstub s1 census star 50000; pstub c1 census token 100000; pool_commit
  psel s38c --census-check
  [[ "$RC" == 2 ]] && has 'WORKFLOW_CONSUMERS census-wall ms=150000 jobs=4 limit_ms=142000' \
    && has 'WORKFLOW_CONSUMERS assign worker=star ms=50000 suites=tests/s1.test.sh' \
    && grep -q '^WORKFLOW_CONSUMERS census-wall-over-budget ms=150000 limit_ms=142000 (' <<<"$OUT"
  row "S38c a star census row adds to max worker load in census-wall (100000+50000=150000 > 142000), prints assign worker=star, exits 2" $?; fi
# S38d/S38e (#14252 W1, Decision A): a free row may also go to worker 0 when it is strictly less loaded than the
# least-loaded free worker; ties go to the free worker. Both walls are under the limit, so --census-check prints no
# assign lines: the --run arm reads the same assignment from the pool's own assign lines.
if want S38d; then pool_repo s38d; pstub c1 census token 10000
  pstub f1 census free 40000; pstub f2 census free 40000; pstub f3 census free 40000; pstub f4 census free 40000; pool_commit
  psel s38d --census-check; v=1
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS census-wall ms=50000 jobs=4 limit_ms=142000' && grep -q '^WORKFLOW_CONSUMERS census-check ok ' <<<"$OUT" && v=0
  o1="$OUT"; psel s38d-run --base main --run
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS assign worker=0 ms=50000 suites=tests/c1.test.sh,tests/f4.test.sh' \
    && has 'WORKFLOW_CONSUMERS assign worker=1 ms=40000 suites=tests/f1.test.sh' \
    && grep -qE '^WORKFLOW_CONSUMERS pool jobs=4 chain=1 free=4 star=0 ' <<<"$OUT" || v=1
  (( v == 0 )) || OUT="--- census-check:"$'\n'"$o1"$'\n'"--- run (rc=$RC):"$'\n'"$OUT"
  row "S38d a free row goes to the chain worker when it is strictly the least loaded (c1 10000 + f4 40000 = 50000 < 80000): census-wall ms=50000, census-check ok, assign worker=0 holds c1,f4, pool line still counts f4 as free" $v; fi
if want S38e; then pool_repo s38e; pstub c1 census token 40000
  pstub f1 census free 40000; pstub f2 census free 40000; pstub f3 census free 40000; pstub f4 census free 40000; pool_commit
  psel s38e --census-check; v=1
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS census-wall ms=80000 jobs=4 limit_ms=142000' && grep -q '^WORKFLOW_CONSUMERS census-check ok ' <<<"$OUT" && v=0
  o1="$OUT"; psel s38e-run --base main --run
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS assign worker=1 ms=80000 suites=tests/f1.test.sh,tests/f4.test.sh' \
    && has 'WORKFLOW_CONSUMERS assign worker=0 ms=40000 suites=tests/c1.test.sh' || v=1
  (( v == 0 )) || OUT="--- census-check:"$'\n'"$o1"$'\n'"--- run (rc=$RC):"$'\n'"$OUT"
  row "S38e a tie between worker 0 and the least-loaded free worker goes to the free worker (c1 40000 vs w1 40000): f4 joins f1 on worker 1, worker 0 holds only c1" $v; fi
# S38f (#14252 P-W1-HEADROOM): census chain rows are placed before free rows whatever their selection order. At J=2
# with free fa(10000), free fb(10000), chain cc(100000) in that order, selection-order W1 put fb on the empty worker 0
# and cc on top of it (wall 110000); chain-first gives wall 100000.
if want S38f; then pool_repo s38f
  pstub fa census free 10000; pstub fb census free 10000; pstub cc census token 100000; pool_commit
  psel s38f --base main --run --jobs 2
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS assign worker=0 ms=100000 suites=tests/cc.test.sh' \
    && has 'WORKFLOW_CONSUMERS assign worker=1 ms=20000 suites=tests/fa.test.sh,tests/fb.test.sh' \
    && grep -qE '^WORKFLOW_CONSUMERS pool jobs=2 chain=1 free=2 star=0 ' <<<"$OUT"
  row "S38f J=2 free fa, free fb, chain cc (selection order): chain-first placement keeps worker 0 to cc alone (100000) and both free rows on worker 1 (20000), so the wall is 100000, not 110000" $?; fi
# S40 (Guard 4): 3 token-free stubs and 1 token stub record `<pid> <token>` and sleep. The kill fires on an EVENT (all
# pid files present), as the lane's own group kill: GNU timeout reads SIGALRM as its own expiry.
s40_fixture() {
  pool_repo "$1"; PSTUB_ARG="wcsk-$1-${WORK##*/}"
  pstub f1 census free - "$S40_BODY"; pstub f2 census free - "$S40_BODY"; pstub f3 census free - "$S40_BODY"
  pstub t1 census token - "$S40_BODY"
  PSTUB_ARG=""; pool_commit
}
# s40_group <row> <expect-pids> <timeout-args> <selector-args...>: run under `timeout <timeout-args> 120`, fire
# kill -ALRM on the timeout once <expect-pids> pid files exist; sets S40_RC, S40_NP (pids recorded at the kill), S40_SV.
s40_group() {
  local t="$WORK/tmp.$1" n="$2" targs="$3" tp; shift 3
  assert_fixture_dir "$WORK"; assert_fixture_dir "$MARK"; assert_fixture_dir "$t"; mkdir -p "$t"; rm -f "$MARK"/pid.* "$MARK"/.pid.*.tmp "$MARK/kids"
  # shellcheck disable=SC2086  # $targs is two words on purpose (-k 10 / -s KILL)
  ( cd "$R" && TMPDIR="$t" exec timeout $targs 120 bash scripts/workflow-consumer-suites.sh "$@" ) > "$WORK/$1.out" 2>&1 & tp=$!
  await_files "$MARK" 'pid.*' "$n" 600
  S40_NP="$(nfiles "$MARK" 'pid.*')"
  kill -ALRM "$tp" 2>/dev/null; wait "$tp"; S40_RC=$?
  S40_SV="$(wcs_survivors "$MARK"/pid.* "$MARK/kids")"
  wcs_reap "$MARK"/pid.* "$MARK/kids"
  OUT="$(cat "$WORK/$1.out")"
}
if want S40p; then s40_fixture s40p; v=0; why=""
  # arm 1, TERM: the lane's `timeout -k 10` expiry; every suite and worker is gone, the work dir removed
  s40_group s40p 4 '-k 10' --base main --run
  [[ "$S40_NP" == 4 && "$S40_RC" == 124 && "$S40_SV" == 0 && "$(nfiles "$WORK/tmp.s40p" 'wcs.*')" == 0 ]] || { v=1; why="TERM arm: pids=$S40_NP rc=$S40_RC (137 = the reap outran -k 10: void, not a pass) survivors=$S40_SV wcs=$(nfiles "$WORK/tmp.s40p" 'wcs.*')"; }
  # arm 2, KILL: the lane's -k KILL stage reaches only its own process group, so a worker or suite moved out of it
  # (set -m, setsid) survives; this is the arm that sees PM15, because under TERM the parent's trap still forwards
  s40_group s40pk 4 '-s KILL' --base main --run
  [[ "$S40_NP" == 4 && "$S40_RC" == 137 && "$S40_SV" == 0 ]] || { v=1; why="$why KILL arm: pids=$S40_NP rc=$S40_RC survivors=$S40_SV"; }
  assert_fixture_dir "$WORK/tmp.s40pk"; rm -rf "$WORK/tmp.s40pk"
  (( v == 0 )) || OUT="$why"$'\n'"$OUT"
  row "S40p group kill (pool): 4 pids recorded before the kill; under timeout TERM rc 124, no survivor, no wcs.* left; under a group KILL no survivor" $v; fi
if want S40s; then s40_fixture s40s
  s40_group s40s 1 '-k 10' --base main --run --jobs 1
  [[ "$S40_NP" == 1 && "$S40_RC" == 124 && "$S40_SV" == 0 && "$(nfiles "$WORK/tmp.s40s" 'wcs.*')" == 0 ]]; v=$?
  (( v == 0 )) || OUT="pids=$S40_NP rc=$S40_RC survivors=$S40_SV"$'\n'"$OUT"
  row "S40s group kill (serial): 1 pid recorded, rc 124, no survivor, no wcs.* left" $v; fi
# S40b: TERM to the selector ALONE (no timeout wrapper). The stubs' TERM traps write term.<pid> and hold until
# $MARK/release, so the window in which PM17 (the parent exits without waiting) is visible is event-driven.
if want S40b; then s40_fixture s40b; assert_fixture_dir "$MARK"; assert_fixture_dir "$WORK"; : > "$MARK/slowterm"; t="$WORK/tmp.s40b"; mkdir -p "$t"; v=0; why=""
  ( cd "$R" && TMPDIR="$t" exec bash scripts/workflow-consumer-suites.sh --base main --run ) > "$WORK/s40b.out" 2>&1 & selp=$!
  if await_files "$MARK" 'pid.*' 4 600; then
    np="$(nfiles "$MARK" 'pid.*')"; [[ "$np" == 4 ]] || { v=1; why="pids=$np"; }
    kill -TERM "$selp"
    await_files "$MARK" 'term.*' 4 30 || { v=1; why="$why term-markers=$(nfiles "$MARK" 'term.*')"; }
    # Brief hold while stubs are held (up to 15 s) so PM17's EXIT cleanup finishes before the liveness check
    sleep 0.3
    kill -0 "$selp" 2>/dev/null || { v=1; why="$why selector-gone-while-held"; }
    [[ "$(nfiles "$t" 'wcs.*')" == 1 ]] || { v=1; why="$why workdir-removed-while-held"; }
    : > "$MARK/release"
    if (( v == 0 )); then
      i=0; while kill -0 "$selp" 2>/dev/null && (( i < 300 )); do sleep 0.1; i=$((i + 1)); done
      kill -0 "$selp" 2>/dev/null && { v=1; why="$why selector-hung"; kill -9 "$selp" 2>/dev/null; }
      wait "$selp"; rc=$?; sv="$(wcs_alive "$MARK"/pid.*)"
      [[ "$rc" == 143 && "$sv" == 0 && "$(nfiles "$t" 'wcs.*')" == 0 ]] || { v=1; why="$why rc=$rc alive-at-exit=$sv wcs=$(nfiles "$t" 'wcs.*')"; }
    else
      kill -9 "$selp" 2>/dev/null; wait "$selp" 2>/dev/null
    fi
  else v=1; why="only $(nfiles "$MARK" 'pid.*') pid files"; : > "$MARK/release"; kill -9 "$selp" 2>/dev/null; wait "$selp"; fi
  wcs_reap "$MARK"/pid.* "$MARK/kids"
  OUT="$(cat "$WORK/s40b.out")"
  grep -qxF 'WORKFLOW_CONSUMERS killed done=0/4 in-flight=tests/t1.test.sh,tests/f1.test.sh,tests/f2.test.sh,tests/f3.test.sh unstarted=0' <<<"$OUT" || { v=1; why="$why no-killed-line"; }
  (( v == 0 )) || OUT="$why"$'\n'"$OUT"
  row "S40b selector-only TERM: all 4 suites get TERM, the selector outlives its held suites, exits 143 with none alive and no wcs.* left, and prints the killed line" $v; fi
if want S41; then mk_repo s41; v=0; o=""
  for j in 0 x ''; do
    sel --base main --jobs "$j"; [[ "$RC" == 2 && "$OUT" == "WORKFLOW_CONSUMERS blocked reason=usage jobs=$(printf %q "$j")" ]] || v=1; o="$o"$'\n'"jobs=[$j] rc=$RC: $OUT"
  done
  OUT="$o"; row "S41 --jobs 0 / x / '' -> the exact line blocked reason=usage jobs=<%q value>, exit 2" $v; fi
if want S42; then s42_fixture s42
  psel s42 --base main --run
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS dropped suite=tests/N1.test.sh workflow=ci.yml reason=cost' \
    && has 'WORKFLOW_CONSUMERS dropped suite=tests/N3.test.sh workflow=ci.yml reason=cost' \
    && has 'WORKFLOW_CONSUMERS suite=tests/N2.test.sh workflow=ci.yml run=bash tests/N2.test.sh' \
    && has 'WORKFLOW_CONSUMERS truncated cap=12 remaining=2' && has 'WORKFLOW_CONSUMERS selected=2' \
    && ! grep -q 'suite=tests/N[13]\.test\.sh workflow=ci\.yml run=' <<<"$OUT" \
    && grep -qx c1 "$R/ran.log" && grep -qx N2 "$R/ran.log" && ! grep -qx 'N[13]' "$R/ran.log"
  row "S42 R1 admission (pool): N1 and N3 print dropped ... reason=cost and never run, N2 still admitted, truncated remaining=2, selected=2, the census row runs" $?; fi
# S42b (DP3): ci.yml (2 readers) has two 70000 ms token readers enumerated first; main-health-monitor.yml (1 reader,
# so taken first) has one 15000 ms token reader enumerated last; census chain 60000; CENSUS_WALL_MS=142000. Take order
# admits the cheap reader (75000) and drops both expensive ones (145000); an enumerate-order walk admits e1 (130000)
# and drops the cheap one (145000). A 5000 ms cheap reader fits under both walks (135000), so PM19 would survive.
if want S42b; then pool_repo s42b
  pstub c1 census token 60000
  pstub e1 ci.yml token 70000; pstub e2 ci.yml token 70000; pstub cheap main-health-monitor.yml token 15000
  pool_commit ci.yml main-health-monitor.yml
  psel s42b --base main
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS suite=tests/cheap.test.sh workflow=main-health-monitor.yml run=bash tests/cheap.test.sh' \
    && grep -qE '^WORKFLOW_CONSUMERS dropped suite=tests/e[12]\.test\.sh workflow=ci\.yml reason=cost$' <<<"$OUT"
  row "S42b admission walks the cap's take order (rarest first): the rarer workflow's cheap reader is admitted, an expensive ci.yml reader is dropped reason=cost" $?; fi
# S42c: a census star row (80000 ms) plus a named free row (70000 ms) has AP_LOAD[1]+70000 <= 142000 but
# AP_LOAD[1]+AP_STARMS+70000 = 150000 > 142000, so R1 admission must drop the named free row and keep the cheap one (50000).
if want S42c; then pool_repo s42c
  pstub s1 census star 80000
  pstub big ci.yml free 70000; pstub ok ci.yml free 50000
  pool_commit
  psel s42c --base main --run
  [[ "$RC" == 0 ]] && has 'WORKFLOW_CONSUMERS dropped suite=tests/big.test.sh workflow=ci.yml reason=cost' \
    && has 'WORKFLOW_CONSUMERS suite=tests/ok.test.sh workflow=ci.yml run=bash tests/ok.test.sh' \
    && has 'WORKFLOW_CONSUMERS assign worker=star ms=80000 suites=tests/s1.test.sh' \
    && ! grep -qx big "$R/ran.log" && grep -qx ok "$R/ran.log" && grep -qx s1 "$R/ran.log"
  row "S42c R1 admission counts AP_STARMS on non-star named rows (80000+70000 > 142000 drops big, 80000+50000 admits ok, assign worker=star printed)" $?; fi
if want S43; then s42_fixture s43
  psel s43 --base main --run --jobs 1
  [[ "$RC" == 0 && "$(nodone)" == "$GOLD_S43" ]] && ! grep -q 'reason=cost' <<<"$OUT" \
    && grep -qx N1 "$R/ran.log" && grep -qx N2 "$R/ran.log" && grep -qx N3 "$R/ran.log"
  row "S43 no admission under --jobs 1 (R1a): N1-N3 all selected and run, no reason=cost, output minus done: equals the origin/main golden" $?; fi
if want S44; then pool_repo s44; pstub c1 census free -; assert_fixture_dir "$R"; git -C "$R" rm -q scripts/lib/test-suite-lanes.sh; pool_commit
  psel s44 --base main --run; v=1
  [[ "$RC" == 2 && "$OUT" == 'WORKFLOW_CONSUMERS blocked reason=lanes-lib-missing' && ! -e "$R/ran.log" ]] && v=0; o1="$OUT"
  psel s44 --census-check; [[ "$RC" == 2 && "$OUT" == 'WORKFLOW_CONSUMERS blocked reason=lanes-lib-missing' ]] || v=1
  OUT="--run: $o1"$'\n'"--census-check: $OUT"
  row "S44 the lanes library missing -> blocked reason=lanes-lib-missing, exit 2, nothing ran (--run and --census-check)" $v; fi

# Live rows: the shipped registry and runner of this checkout.
if want L1; then OUT="$(cat "$REPO_ROOT/scripts/workflow-consumer-census.tsv" 2>&1)"; RC=0
  [[ "$(head -n 1 <<<"$OUT")" == $'kind\tsuite\twhy' ]] && [[ "$(grep -c $'^census\t' <<<"$OUT")" -ge 1 ]] \
    && grep -q $'^census\tplugins/soleur/test/pr-fanout-ledger.test.sh\tlive-tree: ' <<<"$OUT"
  row "L1 the shipped registry has a header, >= 1 census row, and the seed census row pr-fanout-ledger.test.sh" $?; fi
if want L2; then OUT="$(cd "$REPO_ROOT" && env -u SCRIPTS_SHARD -u TEST_GROUP timeout 300 bash "$SUT" --census-check 2>&1)"; RC=$?
  [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS census-check ok rows=' <<<"$OUT" && grep -q '^WORKFLOW_CONSUMERS census-budget total_ms=' <<<"$OUT"
  row "L2 live census check: every registered suite matching the idiom is classified, reasons valid, census cost within budget" $?; fi
if want L3; then OUT="$(cd "$REPO_ROOT" && bash "$SUT" --base HEAD 2>&1)"; RC=$?
  [[ "$RC" == 0 && "$OUT" == 'WORKFLOW_CONSUMERS selected=0' ]]
  row "L3 discoverability: --base HEAD on this checkout -> selected=0" $?; fi
# L4 (F4e', DP2): replay #13884's three workflow paths at the default cap and width. pr-fanout-ledger is a census row
# (never cost-dropped), so it is selected; main-health-monitor-workflow has passed the name match and the cap when it
# is either selected or printed `dropped ... reason=cost` (R1 admission, CI runs it); it is never absent and never
# cap-dropped (a `dropped` line without reason=cost).
if want L4; then printf '%s\n' .github/workflows/ci.yml .github/workflows/keyward-host.yml .github/workflows/main-health-monitor.yml > "$WORK/l4.list"
  OUT="$(cd "$REPO_ROOT" && env -u SCRIPTS_SHARD -u TEST_GROUP timeout 300 bash "$SUT" --changed-from "$WORK/l4.list" --cap 12 2>&1)"; RC=$?
  [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/pr-fanout-ledger.test.sh workflow=' <<<"$OUT" \
    && { grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/main-health-monitor-workflow.test.sh workflow=' <<<"$OUT" \
         || grep -qE '^WORKFLOW_CONSUMERS dropped suite=plugins/soleur/test/main-health-monitor-workflow\.test\.sh workflow=[^ ]+ reason=cost$' <<<"$OUT"; } \
    && ! grep -qE '^WORKFLOW_CONSUMERS dropped suite=plugins/soleur/test/main-health-monitor-workflow\.test\.sh workflow=[^ ]+$' <<<"$OUT"; v=$?
  # TD-7: the cap-12 pass is order-dependent (a 5th mhm.yml reader ahead of it in enumerate order could cut it), so a
  # cap-200 pass over the same list must select both too: a cap-12 miss then reads as the cap, not the matcher. It is
  # pinned to --jobs 1: it checks the name match, not R1 admission (which applies only to the pool, R1a).
  o12="$OUT"; OUT="$(cd "$REPO_ROOT" && env -u SCRIPTS_SHARD -u TEST_GROUP timeout 300 bash "$SUT" --changed-from "$WORK/l4.list" --cap 200 --jobs 1 2>&1)"; RC=$?
  [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/pr-fanout-ledger.test.sh workflow=' <<<"$OUT" \
    && grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/main-health-monitor-workflow.test.sh workflow=' <<<"$OUT" || v=1
  (( v == 0 )) || OUT="--- cap 12:"$'\n'"$o12"$'\n'"--- cap 200 (rc=$RC):"$'\n'"$OUT"
  RC=$v
  row "L4 live replay of #13884 (ci.yml, keyward-host.yml, main-health-monitor.yml): cap 12 at the default width selects pr-fanout-ledger and selects or cost-drops (never cap-drops) main-health-monitor-workflow; cap 200 under --jobs 1 selects both" $v; fi

# Mutation rows (driver run only): one literal changed in a copy of the selector; ONE row must go RED on it.
if [[ -z "$ONLY" && -z "${WCS_SUT:-}" ]]; then
  MUT="$WORK/mut"; assert_fixture_dir "$MUT"; mkdir -p "$MUT"
  _GT='>'  # spells the redirect inside a mutation string, so the fixture scanner does not read it as one of this file
  # smrow <id> <row> <desc> <old> <new> [<old2> <new2> ...]: every pair must land (and change the file), in order, so a
  # compound mutant (PM6) is one row. With SM_ISO=1 the one-row run goes through the PID-namespace helper (the
  # signal-path mutants PM15-PM17); where the namespace is refused the row reports UNVERIFIED-NO-NAMESPACE instead.
  SM_ISO=0
  NS_HELPER="$REPO_ROOT/plugins/soleur/scripts/run-in-pid-namespace.sh"
  smrow() {
    local id="$1" target="$2" desc="$3" m="$MUT/$1.sh" out rc=0
    shift 3
    assert_fixture_dir "$m"
    cp "$SUT" "$m" || { fail "$id: copy failed"; return; }
    if ! python3 -I - "$m" "$@" <<'PY'
import sys
p, pairs = sys.argv[1], sys.argv[2:]
if not pairs or len(pairs) % 2: sys.exit(8)
s = open(p).read()
for old, new in zip(pairs[0::2], pairs[1::2]):
    if old not in s: sys.exit(7)
    t = s.replace(old, new, 1)
    if t == s: sys.exit(9)
    s = t
open(p, "w").write(s)
PY
    then fail "$id ($desc): the mutation did not land"; return; fi
    if cmp -s "$SUT" "$m"; then fail "$id ($desc): the mutant is identical to the selector"; return; fi
    if (( SM_ISO )); then
      out="$(WCS_SUT="$m" WCS_ONLY="$target" timeout -k 10 900 "$NS_HELPER" -- bash "${BASH_SOURCE[0]}" 2>&1)" || rc=$?
      if (( rc == 125 )) && grep -q '^RUN_IN_PID_NAMESPACE_REFUSED' <<<"$out"; then pass "$id ($desc): UNVERIFIED-NO-NAMESPACE on $target"; return; fi
    else
      out="$(WCS_SUT="$m" WCS_ONLY="$target" bash "${BASH_SOURCE[0]}" 2>&1)" || rc=$?
    fi
    # caught = the one-row run exits 1 (its row FAILed) AND names the target; rc >= 2 is the instrument, not evidence
    if (( rc == 1 )) && grep -q "^\[FAIL\] $target " <<<"$out"; then pass "$id ($desc): RED on $target"
    elif (( rc >= 2 )); then fail "$id ($desc): the one-row run broke (rc=$rc), not evidence"; dump "$(tail -n 4 <<<"$out")"
    else fail "$id ($desc): survived on $target (rc=$rc)"; dump "$(grep -E '^\[(FAIL|pass)\]' <<<"$out" | head -4)"; fi
  }
  smrow M3 S8 "keep only the first suite naming a workflow" 'ELIG_F+=("$f"); n=$((n + 1))' 'ELIG_F+=("$f"); n=$((n + 1)); break'
  smrow M7 S10 "skip the tracked-path check" 'if [[ "$(git --literal-pathspecs ls-files' 'if false && [[ "$(git --literal-pathspecs ls-files'
  smrow M11 P1 "map a probe timeout to exit 2" 'exit 124' 'exit 2'
  smrow M12 S17 "read an unreadable --changed-from as an empty list" 'blocked changed-list-unreadable' ": $_GT \"\$CHANGED\""
  smrow M13 S12 "dispatch census rows after the name-matched suites" 'ORDERED=(${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"} ${NAMED_SEL[@]+"${NAMED_SEL[@]}"})' 'ORDERED=(${NAMED_SEL[@]+"${NAMED_SEL[@]}"} ${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"})'
  smrow M13p S12p "dispatch census rows after the name-matched suites (pool assign order)" 'ORDERED=(${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"} ${NAMED_SEL[@]+"${NAMED_SEL[@]}"})' 'ORDERED=(${NAMED_SEL[@]+"${NAMED_SEL[@]}"} ${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"})'
  smrow M13b S12 "let the cap count census rows" '(( taken < cap )) || break 2' '(( taken < cap - ${#CENSUS_SEL[@]} )) || break 2'
  smrow M14 S15a "drop the completeness check" 'say "census-unclassified suite=$f"; unclassified=1' ':'
  smrow M15 S15c "accept any exclude reason" 'say "census-bad-reason suite=$p"; bad=1' ':'
  smrow M16 S7 "treat zero SUITE_COMMAND records as an empty group" 'blocked "enumerate-failed group=$grp records=0"' ':'
  smrow M17 S13 "run non-scripts candidates" '[[ "${CAND_GROUP[$f]:-}" != scripts ]]' 'false'
  smrow M18 S18 "restore the branch-tier SKIP of suites the branch touched" '  if [[ "${CAND_GROUP[$f]:-}" != scripts ]]; then echo needs-deps' '  if grep -qxF -- "$f" "$CHANGED"; then echo branch-tier; elif [[ "${CAND_GROUP[$f]:-}" != scripts ]]; then echo needs-deps'
  smrow M19 S15f "drop the census budget check" '(( total > CENSUS_BUDGET_MS ))' 'false'
  smrow M20 S23 "fill the cap in enumerate order" 'taken=0   #' 'taken=0; for f in "${FILES[@]}"; do [[ -n "${FIRST_WF[$f]:-}" ]] && (( taken < cap )) && { TAKEN[$f]=1; WHY[$f]="${FIRST_WF[$f]}"; taken=$((taken + 1)); }; done   #'
  _OLD_IDIOM='WORKFLOWS_DIR|\.github/workflows/\*|\.github/workflows"'
  _NEW_IDIOM='WORKFLOWS_DIR|\.github/workflows($|[^/A-Za-z0-9_.-]|/($|[^A-Za-z0-9_]))'
  for _r in S15h S15i S15j S15k; do smrow "M21-$_r" "$_r" "restore the pre-F4f' idiom" "$_NEW_IDIOM" "$_OLD_IDIOM"; done
  smrow M23 S25 "read a blank enumerate line under set -u" '[[ "${rec[0]-}" == SUITE_COMMAND ]]' '[[ "${rec[0]}" == SUITE_COMMAND ]]'
  smrow M24a S26a "read a name-match read error as no match" 'blocked "read-error suite=$f"   # rc' ':   # rc'
  smrow M24b S26b "read a completeness read error as not a reader" 'blocked "read-error suite=$f"
  if grep' ':
  if grep'
  smrow M25 S27 "pass an option-shaped --base to git diff" '[[ "$base" != -* ]] || blocked' 'true || blocked'
  smrow M26 S10b "check registry rows with the old pathspec form" 'if [[ "$(git --literal-pathspecs ls-files -- "$p" 2>/dev/null)" != "$p" ]]; then' 'if ! git ls-files --error-unmatch -- "$p" >/dev/null 2>&1; then'
  smrow M27 S10c "let an unregistered census row pass" 'say "census-unregistered suite=$p"; unregistered=1' ':'
  smrow M28 S9 "let the diff detect renames" 'diff -z --no-renames --ignore-submodules=none' 'diff -z -M --ignore-submodules=none'
  smrow M29 S11 "match the bare basename, not the .github/workflows/ path" 'grep -qE -- "\.github/workflows/${esc}(' 'grep -qE -- "${esc}('
  smrow M30 S15d "accept any exclude category" 'exclude:cost:\ ?*) ok=1' 'exclude:*) ok=1'
  smrow M31 S22 "also re-diff main under --changed-from" 'blocked changed-list-unreadable; fi' "blocked changed-list-unreadable; fi; git -C \"\$TOP\" diff --name-only main...HEAD $_GT$_GT \"\$CHANGED\""
  smrow M32 S31 "drop an unresolved record silently" 'blocked "unresolved suite=${rec[1]-} argv=$(printf '"'"'%q '"'"' "${rec[@]:2}")"' 'continue'
  smrow M33 S31 "resolve any existing file, tracked or not" 'is_file() { [[ -n "${TRACKED[$1]:-}" && -f "$1" && ! -L "$1" ]]; }' 'is_file() { [[ -f "$1" ]]; }'
  smrow M34 S15m "print a SKIPped census row's cost line without its skip reason" 'if [[ -n "$ROW_SKIP" ]]; then say "census-cost suite=$p ms=0 skip=$ROW_SKIP"' 'if false; then say "census-cost suite=$p ms=0 skip=$ROW_SKIP"'
  smrow M34b S15m "print the ms=0 SKIP line but still charge the row" '[[ -z "$ROW_SKIP" ]] || return 0' 'true'
  smrow M35 S15n "drop the named-file literal check" '(( ok == 1 )) && [[ "$kind:$why" == exclude:named-file:*' '(( ok == 2 )) && [[ "$kind:$why" == exclude:named-file:*'
  smrow M36 S15o "check only the first workflow the reason names" '<<<"$why" | sort -u)' '<<<"$why" | sort -u | head -1)'
  smrow M37 S15p "price a floor row as a timing" 'awk -F'"'"'\t'"'"' '"'"'$2 ~ /^[0-9]+$/ && $3 != "floor" && $1 != "" {' 'awk -F'"'"'\t'"'"' '"'"'$2 ~ /^[0-9]+$/ && $1 != "" {'
  smrow M22 S24 "the --base branch drops the last diff path" "\"\$WORK/diff.nul\" $_GT \"\$CHANGED\"" "\"\$WORK/diff.nul\" | sed '\$d' $_GT \"\$CHANGED\""
  # PM rows (#14136, plan Phase 1 mutation table; ids PM<n> because M3-M37 are taken). PM18 is arm 28's K-mut in
  # the ratchet lane's own test suite, not here (it lands on the literal `(( run )) || exit 0`).
  smrow PM1 S32p "the assignment skips the last token-free suite" 'AP_WORKER[$f]=$k; i=$((i + 1))' '[[ "$f" == "${!#}" && "$ROW_CLASS" == free ]] || AP_WORKER[$f]=$k; i=$((i + 1))'
  smrow PM2 S34c "remove the rc-file write" "printf '%s' \"\$rc\" $_GT \"\$rct\" && mv -f \"\$rct\" \"\$rcf\"" ':'
  smrow PM3 S34c "write the rc file empty" "printf '%s' \"\$rc\" $_GT \"\$rct\"" "printf '' $_GT \"\$rct\""
  smrow PM3b S34c "write garbage text to the rc file" "printf '%s' \"\$rc\" $_GT \"\$rct\"" "printf 'ok' $_GT \"\$rct\""
  smrow PM4 S34i "an arithmetic pass test (an absent or empty rc file reads as 0)" 'if [[ "$rcv" == 0 ]]; then continue; fi' 'if (( rcv == 0 )); then continue; fi'
  smrow PM5 S33 "suppress a free worker's red" 'if [[ "$rcv" == 0 ]]; then continue; fi' 'if [[ "$rcv" == 0 || "${AP_WORKER[$f]:-}" != 0 ]]; then continue; fi'
  smrow PM6 S32p "compound: PM1 plus a verdict walk over the queues instead of ORDERED" \
    'AP_WORKER[$f]=$k; i=$((i + 1))' '[[ "$f" == "${!#}" && "$ROW_CLASS" == free ]] || AP_WORKER[$f]=$k; i=$((i + 1))' \
    'for i in "${!ORDERED[@]}"; do   # the verdict walk' 'for i in ${QIDX[*]} $STARIDX; do   # the verdict walk'
  smrow PM7 S35p "token rows go to the free workers (chain predicate inverted)" 'elif [[ "$ROW_CLASS" == chain ]]; then k=0' 'elif [[ "$ROW_CLASS" != chain ]]; then k=0'
  smrow PM8 S35p "every queue collapses to worker 0 (the pool silently serial)" 'elif [[ "$ROW_CLASS" == chain ]]; then k=0' 'elif true; then k=0'
  smrow PM9 S36 "the star pass runs before the worker wait loop" 'for p in ${PIDS[@]+"${PIDS[@]}"}; do wait "$p" 2>/dev/null; done; PIDS=()
STAR_STARTED=1; for i in $STARIDX; do run_one "$i"; done' 'STAR_STARTED=1; for i in $STARIDX; do run_one "$i"; done
for p in ${PIDS[@]+"${PIDS[@]}"}; do wait "$p" 2>/dev/null; done; PIDS=()'
  smrow PM10 S38a "delete the census-wall comparison" 'if (( AP_WALL > CENSUS_WALL_MS )); then' 'if false; then'
  smrow PM11 S42 "delete the admission check (named rows always admitted)" 'if (( cur + c > CENSUS_WALL_MS )); then' 'if false; then'
  smrow PM11b S42c "omit AP_STARMS on non-star named admission" 'else cur=$((AP_LOAD[k] + AP_STARMS)); fi' 'else cur=${AP_LOAD[k]}; fi'
  smrow PM12 S42 "admission stops at the first rejected row" 'AP_COSTDROP+=("$f"); i=$((i + 1)); continue; fi' 'AP_COSTDROP+=("$f"); i=$((i + 1)); break; fi'
  smrow PM13 S43 "apply admission under --jobs 1" 'if (( jobs > 1 )); then   # R1 admission' 'if (( jobs >= 1 )); then   # R1 admission'
  smrow PM14 S15m "row_cost_ms stops calling skip_reason (a skipped row is priced)" 'ROW_SKIP="$(skip_reason "$f")"; ROW_MS=0' 'ROW_SKIP=""; ROW_MS=0'
  smrow PM19 S42b "admission walks the named rows in enumerate order, not the cap's take order" '${TAKE_SEQ[@]+"${TAKE_SEQ[@]}"}' '${NAMED_SEL[@]+"${NAMED_SEL[@]}"}'
  # PM20/PM21 (#14252 W1, Decision A; the plan's PM11/PM12, renumbered because those ids are taken above)
  smrow PM20 S38e "a tie between worker 0 and the least-loaded free worker goes to worker 0" '(( AP_LOAD[0] < AP_LOAD[k] )) && k=0' '(( AP_LOAD[0] <= AP_LOAD[k] )) && k=0'
  smrow PM21 S38d "free rows never go to worker 0 (the worker-0 clause deleted)" '(( AP_LOAD[0] < AP_LOAD[k] )) && k=0' ':'
  SM_ISO=1
  smrow PM15 S40p "set -m before the worker launch (each worker leaves the member's process group)" 'PIDS=()   # the worker launch' 'set -m; PIDS=()   # the worker launch'
  smrow PM16 S40b "the worker's TERM trap stops forwarding to its suite" "trap 'trap \"\" TERM INT; is_child_pid \"\$sp\" && kill -TERM \"\$sp\" 2$_GT/dev/null; is_child_pid \"\$sp\" && wait" "trap 'trap \"\" TERM INT; is_child_pid \"\$sp\" && wait"
  smrow PM17 S40b "the parent's TERM trap exits without waiting for the workers" 'while kill -0 "$p" 2>/dev/null; do wrc=0; wait "$p" 2>/dev/null || wrc=$?; (( wrc == 127 )) && break; sleep 0.1; done   # R7' ':   # R7'
  SM_ISO=0
fi

# FLOOR is the measured full-run count (named rows plus mutation rows: 88 with M34b, 90 with S15n and M35, 92 with S15o
# and M36, 94 with S15p and M37; TD-E6; 132 with #14136's initial 20 pool rows + 18 PM rows; 137 after review fixes
# adding S38c, S42c, M13p, PM3b, PM11b; 141 with #14252 W1's S38d, S38e, PM20, PM21; 142 with S38f). A one-row
# (WCS_ONLY) run ends here by design and scores on its label. The two
# assignments above the `if` stay plain (no `;`, no command substitution) so guard-vacuity-floor can build its mutant.
TOTAL=$((PASSES + FAILS))
FLOOR=142
if (( TOTAL < FLOOR )) && [[ -z "${WCS_ONLY:-}" ]]; then
  printf '[FATAL] only %d assertions ran (floor %d)\n' "$TOTAL" "$FLOOR" >&2; exit 1
fi
echo ""
echo "=== workflow-consumer-suites: $PASSES passed, $FAILS failed ==="
(( FAILS == 0 ))
