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
  sel --base main --cap 1 --run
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
  } >> "$R/enum.scripts"; commit_on_main s30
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
# L4 (F4e'): replay #13884's three workflow paths at the default cap; both reds the lane exists to catch are selected.
if want L4; then printf '%s\n' .github/workflows/ci.yml .github/workflows/keyward-host.yml .github/workflows/main-health-monitor.yml > "$WORK/l4.list"
  OUT="$(cd "$REPO_ROOT" && env -u SCRIPTS_SHARD -u TEST_GROUP timeout 300 bash "$SUT" --changed-from "$WORK/l4.list" --cap 12 2>&1)"; RC=$?
  [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/pr-fanout-ledger.test.sh workflow=' <<<"$OUT" \
    && grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/main-health-monitor-workflow.test.sh workflow=' <<<"$OUT"; v=$?
  # TD-7: the cap-12 pass is order-dependent (a 5th mhm.yml reader ahead of it in enumerate order could cut it), so a
  # cap-200 pass over the same list must select both too: a cap-12 miss then reads as the cap, not the matcher.
  o12="$OUT"; OUT="$(cd "$REPO_ROOT" && env -u SCRIPTS_SHARD -u TEST_GROUP timeout 300 bash "$SUT" --changed-from "$WORK/l4.list" --cap 200 2>&1)"; RC=$?
  [[ "$RC" == 0 ]] && grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/pr-fanout-ledger.test.sh workflow=' <<<"$OUT" \
    && grep -q '^WORKFLOW_CONSUMERS suite=plugins/soleur/test/main-health-monitor-workflow.test.sh workflow=' <<<"$OUT" || v=1
  (( v == 0 )) || OUT="--- cap 12:"$'\n'"$o12"$'\n'"--- cap 200 (rc=$RC):"$'\n'"$OUT"
  RC=$v
  row "L4 live replay of #13884 (ci.yml, keyward-host.yml, main-health-monitor.yml; cap 12 and cap 200) selects pr-fanout-ledger and main-health-monitor-workflow" $v; fi

# Mutation rows (driver run only): one literal changed in a copy of the selector; ONE row must go RED on it.
if [[ -z "$ONLY" && -z "${WCS_SUT:-}" ]]; then
  MUT="$WORK/mut"; assert_fixture_dir "$MUT"; mkdir -p "$MUT"
  _GT='>'  # spells the redirect inside a mutation string, so the fixture scanner does not read it as one of this file
  smrow() {  # <id> <row> <desc> <old> <new>
    local id="$1" target="$2" desc="$3" m="$MUT/$1.sh" out rc=0
    assert_fixture_dir "$m"
    cp "$SUT" "$m" || { fail "$id: copy failed"; return; }
    if ! python3 -I - "$m" "$4" "$5" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if old not in s: sys.exit(7)
open(p, "w").write(s.replace(old, new, 1))
PY
    then fail "$id ($desc): the mutation did not land"; return; fi
    if cmp -s "$SUT" "$m"; then fail "$id ($desc): the mutant is identical to the selector"; return; fi
    out="$(WCS_SUT="$m" WCS_ONLY="$target" bash "${BASH_SOURCE[0]}" 2>&1)" || rc=$?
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
  smrow M34 S15m "charge a SKIPped census row" 'then say "census-cost suite=$p ms=0 skip=needs-deps"; continue; fi' 'then :; fi'
  smrow M34b S15m "print the ms=0 SKIP line but still charge the row" 'then say "census-cost suite=$p ms=0 skip=needs-deps"; continue; fi' 'then say "census-cost suite=$p ms=0 skip=needs-deps"; fi'
  smrow M35 S15n "drop the named-file literal check" '(( ok == 1 )) && [[ "$kind:$why" == exclude:named-file:*' '(( ok == 2 )) && [[ "$kind:$why" == exclude:named-file:*'
  smrow M36 S15o "check only the first workflow the reason names" '<<<"$why" | sort -u)' '<<<"$why" | sort -u | head -1)'
  smrow M37 S15p "price a floor row as a timing" 'v="$(awk -F'"'"'\t'"'"' -v k="$l" '"'"'$1==k && $2 ~ /^[0-9]+$/ && $3 != "floor" {' 'v="$(awk -F'"'"'\t'"'"' -v k="$l" '"'"'$1==k && $2 ~ /^[0-9]+$/ {'
  smrow M22 S24 "the --base branch drops the last diff path" "\"\$WORK/diff.nul\" $_GT \"\$CHANGED\"" "\"\$WORK/diff.nul\" | sed '\$d' $_GT \"\$CHANGED\""
fi

# FLOOR is the measured full-run count (named rows plus mutation rows: 88 with M34b, 90 with S15n and M35, 92 with S15o
# and M36, 94 with S15p and M37; TD-E6). A one-row (WCS_ONLY) run ends here by design and scores on its label. The two
# assignments above the `if` stay plain (no `;`, no command substitution) so guard-vacuity-floor can build its mutant.
TOTAL=$((PASSES + FAILS))
FLOOR=94
if (( TOTAL < FLOOR )) && [[ -z "${WCS_ONLY:-}" ]]; then
  printf '[FATAL] only %d assertions ran (floor %d)\n' "$TOTAL" "$FLOOR" >&2; exit 1
fi
echo ""
echo "=== workflow-consumer-suites: $PASSES passed, $FAILS failed ==="
(( FAILS == 0 ))
