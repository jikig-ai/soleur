#!/usr/bin/env bash
# workflow-consumer-suites.sh — select (and with --run, run) the registered suites a .github/workflows/ change can turn red.
#
# WHY. A workflow edit can break a suite that reads that workflow (by name) or reads the whole directory (globs it,
# copies it, lints every file), and the affected-suite selection cannot see either: neither suite file changed. On the
# keyward slice-B PR (#13884) a workflow edit reached CI with those suites unrun. Plan
# 2026-12-11-chore-apply-keyward-slice-b-retro-ready-guards-and-lane, Phase 3; CTO rulings F4, F4a'-F4f in its
# decision-challenges.md. The ratchet lane runs this as its `workflow-consumers` conditional member.
#
# SELECTION. For every changed path under .github/workflows/ (added, edited, deleted, renamed away):
#   (a) every registered suite whose file names `.github/workflows/<basename>` (fixed string, path boundary after it);
#   (b) every `census` row of scripts/workflow-consumer-census.tsv (suites that read the whole directory).
# Census rows run FIRST and are never cut by --cap; --cap (default 12) bounds the name-matched suites only, filled
# round-robin across the changed workflows, rarest-referenced first (F4e'): a suite counts toward every workflow it
# names and is labelled with the one it was taken through; each suite the cap cuts prints a `dropped` line.
# A selected suite is SKIPped (printed, not run) when it is registered outside the `scripts` group (needs-deps) or
# when its registration is a --rows split (rows-split). A suite the branch diff itself touches is NOT skipped: the
# lane's branch tier runs only suite-file-shaped names (`*.test.sh`, `test_*.sh`, `test-*.sh`) and is capped, so it
# does not cover every consumer (a `.py` lint, a capped-out suite); running it here as well is the only way it is covered before ready.
#
# COMPLETENESS (S15, F4f'). Every registered argv file whose non-comment lines match the directory-read idiom
# (--print-idiom: WORKFLOWS_DIR, or any `.github/workflows` reference not followed by a filename) must be a `census` or `exclude` row, else `census-unclassified`. Reasons are `<category>: <evidence>`;
# census rows use `live-tree`, exclude rows one of lane-member | fixture-only | named-file | string-literal | cost.
# --census-check also sums scripts/suite-durations*.tsv over the census rows the lane runs (an unmeasured suite, or one
# whose only row is a `floor` default weight, costs 60000 ms; a row it SKIPs as needs-deps or rows-split costs 0) and fails above 450000 ms, half the lane's conditional
# bound.
#
# USAGE
#   workflow-consumer-suites.sh --base <ref> [--run] [--cap N]          changed set = the <ref>...HEAD diff
#                                                                       (standalone and test driver; the lane uses --changed-from (F4a'))
#   workflow-consumer-suites.sh --changed-from <file> [--run] [--cap N] changed set = the file's lines (the lane)
#   workflow-consumer-suites.sh --census-check                          registry + completeness + cost only
#   workflow-consumer-suites.sh --print-idiom                           the directory-read idiom ERE
#
# NO TIME BUDGET OF ITS OWN (F4b'): the lane's COND_TIMEOUT kill decides; a selector that stopped early would
# PASS on a prefix. The enumerate probe runs under `timeout --foreground` so the lane's group kill reaches it.
#
# EXIT  0 selected (and with --run, all green) | 1 --run and a selected suite went red (after `selected=N` and a
#       `red:` line) | 2 the set could not be computed: `blocked reason=<r>` (no-top, cd-failed, usage, mktemp,
#       changed-list-unreadable, diff-failed, registry-missing, registry-bad-header, ls-files-failed, enumerate-failed,
#       unresolved (a registration that names no tracked file), read-error), `census-unclassified suite=<p>`,
#       `census-bad-reason suite=<p>`, `census-unregistered suite=<p>`, status=missing, census-over-budget |
#       124 an enumerate probe exceeded WORKFLOW_CONSUMERS_PROBE_TIMEOUT (`blocked reason=probe-timeout`).
#       Exit 2 and 124 never print `selected=`; exit 1 always follows a printed `selected=N`.
#       (assert_fixture_dir's FATAL lines are the one exit-2 path that prints nothing under the WORKFLOW_CONSUMERS
#       prefix: the helper is byte-identical.) Operator-supplied values in a usage line are printed %q-quoted, so a
#       newline in an argument cannot forge a receipt line (SEC-4).
set -uo pipefail

TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || { echo "WORKFLOW_CONSUMERS blocked reason=no-top"; exit 2; }
cd "$TOP" || { echo "WORKFLOW_CONSUMERS blocked reason=cd-failed"; exit 2; }
REGISTRY="scripts/workflow-consumer-census.tsv"
IDIOM='WORKFLOWS_DIR|\.github/workflows($|[^/A-Za-z0-9_.-]|/($|[^A-Za-z0-9_]))'
PROBE_TIMEOUT="${WORKFLOW_CONSUMERS_PROBE_TIMEOUT:-90}"
CENSUS_BUDGET_MS=450000
UNMEASURED_MS=60000
GROUPS_ALL=(scripts bun webplat infra scripts-heavy)

say() { printf 'WORKFLOW_CONSUMERS %s\n' "$*"; }
# BYTE-IDENTICAL to plugins/soleur/test/test-helpers.sh's assert_fixture_dir(): every scratch path below is rooted
# at the mktemp dir, and an empty or relative root must stop the run rather than write into the checkout.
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
blocked() { say "blocked reason=$*"; exit 2; }

mode=select base="" from="" run=0 cap=12
while (( $# )); do
  case "$1" in
    --base) base="${2-}"; shift 2 || blocked usage
            [[ "$base" != -* ]] || blocked "usage base=$(printf %q "$base")" ;;   # an option-shaped ref would reach git diff as an option
    --changed-from) from="${2-}"; shift 2 || blocked usage ;;
    --run) run=1; shift ;;
    --cap) cap="${2-}"; shift 2 || blocked usage ;;
    --census-check) mode=census; shift ;;
    --print-idiom) printf '%s\n' "$IDIOM"; exit 0 ;;
    *) blocked "usage arg=$(printf %q "$1")" ;;
  esac
done
[[ "$cap" =~ ^[0-9]+$ ]] || blocked "usage cap=$(printf %q "$cap")"

WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/wcs.XXXXXXXX")" || blocked mktemp
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 143' TERM INT   # run the EXIT cleanup when the lane's bound signals the group
CHANGED="$WORK/changed"
assert_fixture_dir "$CHANGED"

# --- the changed set ----------------------------------------------------------------------------------------------
WORKFLOWS=()
if [[ "$mode" == select ]]; then
  if [[ -n "$from" ]]; then
    if [[ -f "$from" && -r "$from" ]] && cp "$from" "$CHANGED"; then :; else blocked changed-list-unreadable; fi
  elif [[ -n "$base" ]]; then
    # The INLINE reader (NUL-delimited, rename-free, submodule-honest, `git -C <top>`), the form the changed-path
    # helper's own header prescribes for a script that must not depend on a plugin root: this script also runs in
    # the lane's env -i scratch, where no plugin root is set. A git failure is diff-failed, never an empty list.
    git -C "$TOP" diff -z --no-renames --ignore-submodules=none --name-only "$base...HEAD" > "$WORK/diff.nul" 2>"$WORK/diff.err" \
      || blocked diff-failed
    tr '\0' '\n' < "$WORK/diff.nul" > "$CHANGED" || blocked diff-failed
  else
    blocked "usage need --base or --changed-from"
  fi
  declare -A seen_wf=()
  while IFS= read -r p || [[ -n "$p" ]]; do
    [[ -n "$p" ]] || continue
    if [[ "$p" == .github/workflows/* ]]; then
      b="${p##*/}"
      [[ -n "$b" && -z "${seen_wf[$b]:-}" ]] && { seen_wf[$b]=1; WORKFLOWS+=("$b"); }
    fi
  done < "$CHANGED"
  if (( ${#WORKFLOWS[@]} == 0 )); then say "selected=0"; exit 0; fi
fi

# --- the registry ---------------------------------------------------------------------------------------------------
[[ -f "$REGISTRY" && -r "$REGISTRY" ]] || blocked registry-missing
[[ "$(head -n 1 "$REGISTRY")" == $'kind\tsuite\twhy' ]] || blocked registry-bad-header
declare -A ROW_KIND=()
CENSUS=()
bad=0 missing=0 rows=0
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%"${line##*[![:space:]]}"}"
  [[ -n "$line" ]] || continue
  IFS=$'\t' read -r kind p why <<<"$line"
  rows=$((rows + 1))
  ok=0
  case "$kind:$why" in
    census:live-tree:\ ?*) ok=1 ;;
    exclude:lane-member:\ ?*|exclude:fixture-only:\ ?*|exclude:named-file:\ ?*|exclude:string-literal:\ ?*|exclude:cost:\ ?*) ok=1 ;;
  esac
  if (( ok == 0 )) || [[ -z "$p" ]]; then say "census-bad-reason suite=$p"; bad=1; fi
  # a named-file row is covered only by the name match below, so EVERY workflow its reason names must pass that same
  # grep on the row's file (comments included, as the name match reads them); a composed path (`for wf in a.yml`
  # joined to the dir) or a workflow the file never spells is never selected (SE-E1, ARCH-E2-1). A reason that names
  # no workflow, a symlink or an unreadable file is refused too: nothing can be shown to select it.
  if (( ok == 1 )) && [[ "$kind:$why" == exclude:named-file:* ]]; then
    nf_bad="" nf_any=0
    if [[ ! -f "$p" || -L "$p" ]]; then nf_bad="the row is not a regular file"
    else
      while IFS= read -r nf_wf; do
        nf_any=1
        nf_esc="$(printf '%s' "$nf_wf" | sed 's/[][\.*^$+?(){}|/]/\\&/g')"
        grep -qE -- "\.github/workflows/${nf_esc}([^A-Za-z0-9_.-]|\$)" "$p" 2>/dev/null; nf_rc=$?
        if (( nf_rc >= 2 )); then nf_bad="the file is unreadable"; break; fi
        if (( nf_rc == 1 )); then nf_bad="the file never spells .github/workflows/$nf_wf, so a $nf_wf edit never selects it"; break; fi
      done < <(grep -oE '[A-Za-z0-9_.-]+\.ya?ml' <<<"$why" | sort -u)
      (( nf_any )) || [[ -n "$nf_bad" ]] || nf_bad="its reason names no <name>.yml"
    fi
    if [[ -n "$nf_bad" ]]; then
      say "census-bad-reason suite=$p (named-file: $nf_bad; make it a census row or an exclude cost: row, then run --census-check)"
      bad=1
    fi
  fi
  # literal pathspec, and the one tracked path must BE the row: a glob or a directory row names no single suite
  if [[ "$(git --literal-pathspecs ls-files -- "$p" 2>/dev/null)" != "$p" ]]; then
    say "suite=$p status=missing"; missing=1
  fi
  ROW_KIND[$p]="$kind"
  [[ "$kind" == census ]] && CENSUS+=("$p")
done < <(tail -n +2 "$REGISTRY")

# --- the registered suites ------------------------------------------------------------------------------------------
declare -A CAND_GROUP=() RUN=() ROWSPLIT=() LABELS=() TRACKED=()
FILES=() TRACKED_LIST=() DIR_CANDS=()
# A record resolves only to a TRACKED regular file (FR1-F1 / SEC-3): an absolute path, a `..` path, a symlink or an
# untracked file never resolves. NUL-delimited, so no path is split; a failed listing fails closed.
assert_fixture_dir "$WORK/tracked"
git ls-files -z > "$WORK/tracked" || blocked "ls-files-failed"
while IFS= read -r -d '' t; do TRACKED[$t]=1; TRACKED_LIST+=("$t"); done < "$WORK/tracked"
is_file() { [[ -n "${TRACKED[$1]:-}" && -f "$1" && ! -L "$1" ]]; }
# resolve_module <token>: a `-m unittest|pytest` module name -> the longest dotted prefix that is a tracked .py file
# (a.b.C.test_x -> a/b.py), cut at `::`. Empty, leading-dot, `/`-bearing or empty-part names never resolve.
resolve_module() {
  local t="${1%%::*}" k cand parts=()
  [[ -n "$t" && "$t" != .* && "$t" != */* && "$t" != *..* && "$t" != *. ]] || return 1
  IFS=. read -r -a parts <<<"$t"
  for (( k = ${#parts[@]}; k > 0; k-- )); do
    cand="$(IFS=/; printf '%s' "${parts[*]:0:k}").py"
    is_file "$cand" && { printf '%s' "$cand"; return 0; }
  done
  return 1
}
# Test files a directory registration runs, by its runner: pytest-style names for a python/pytest registration,
# bun/vitest-style JS/TS names for any other (V-2: a bun directory never claims a test_*.py).
DIR_JS_RE='(\.(test|spec)|_(test|spec))\.(ts|tsx|js|jsx|mjs|cjs)$'
DIR_PY_RE='(^|/)test_[^/]*\.py$|_test\.py$'
add_cand() {  # <file> <group> <run-argv>
  if [[ -z "${CAND_GROUP[$1]:-}" ]]; then CAND_GROUP[$1]="$2"; FILES+=("$1"); RUN[$1]="$3"; fi
}
for grp in "${GROUPS_ALL[@]}"; do
  out="$WORK/enum.$grp"
  assert_fixture_dir "$out"
  # --foreground keeps the probe in this process group: the lane's own bound (a non-foreground timeout)
  # signals the whole group, so a probe in a group of its own would outlive the lane's kill.
  SOLEUR_TEST_FORCE_ALL=1 env -u SCRIPTS_SHARD -u TEST_GROUP timeout --foreground -k 5 "$PROBE_TIMEOUT" \
    bash scripts/test-all.sh --enumerate-commands "$grp" < /dev/null > "$out" 2>&1
  rc=$?
  if (( rc == 124 || rc == 137 )); then say "blocked reason=probe-timeout group=$grp bound=${PROBE_TIMEOUT}s"; exit 124; fi
  (( rc == 0 )) || blocked "enumerate-failed group=$grp rc=$rc"
  n=0
  while IFS=$'\t' read -r -a rec; do
    [[ "${rec[0]-}" == SUITE_COMMAND ]] || continue   # a blank line is rec=(): no unbound-variable abort
    n=$((n + 1))
    f="" dir="" modrun=0 prev=""
    for tok in "${rec[@]:2}"; do
      [[ "$tok" == -* ]] && continue
      t="${tok#./}"; t="${t%%::*}"
      is_file "$t" && { f="$t"; break; }
      # the last directory operand, spelled with a trailing `/` (so `bun test`'s own `test` word never counts)
      [[ "$t" == */ && "$t" != /* && "$t" != *..* && -d "$t" && ! -L "${t%/}" ]] && dir="$tok"
    done
    # `python3 -m unittest|pytest <module>` names a module, not a file (review CQ-5, FR1-F1): flags are skipped,
    # and the first module token that resolves wins.
    if [[ -z "$f" ]]; then
      for tok in "${rec[@]:2}"; do
        if [[ "$prev" == -m && ( "$tok" == unittest || "$tok" == pytest ) ]]; then modrun=1
        elif (( modrun )) && [[ "$tok" != -* ]] && f="$(resolve_module "$tok")"; then break; fi
        prev="$tok"
      done
    fi
    if [[ -z "$f" && -n "$dir" ]]; then
      # a directory registration (`bun test plugins/soleur/`) stands for each tracked test file under it; each is a
      # candidate of its own, run with the directory replaced by that file. Added after every group's records, so an
      # explicit registration of the same file wins, and no label is charged (census-cost would bill the whole tree).
      d="${dir#./}"; d="${d%/}/"; hits=0
      case "${rec[2]-}" in python*|pytest) dre="$DIR_PY_RE" ;; *) dre="$DIR_JS_RE" ;; esac
      for t in "${TRACKED_LIST[@]}"; do
        [[ "$t" == "$d"* && "$t" =~ $dre ]] || continue
        dargv=(); for tok in "${rec[@]:2}"; do if [[ "$tok" == "$dir" ]]; then dargv+=("$t"); else dargv+=("$tok"); fi; done
        DIR_CANDS+=("$t"$'\x1f'"$grp"$'\x1f'"$(IFS=$'\t'; printf '%s' "${dargv[*]}")"); hits=$((hits + 1))
      done
      (( hits > 0 )) && continue
    fi
    # anything still unresolved fails closed: a dropped record would hide its suite from the census and from name
    # matching with exit 0
    [[ -n "$f" ]] || blocked "unresolved suite=${rec[1]-} argv=$(printf '%q ' "${rec[@]:2}")"
    LABELS[$f]+="${rec[1]} "
    add_cand "$f" "$grp" "$(IFS=$'\t'; printf '%s' "${rec[*]:2}")"
    for tok in "${rec[@]:2}"; do [[ "$tok" == --rows ]] && ROWSPLIT[$f]=1; done
  done < "$out"
  (( n > 0 )) || blocked "enumerate-failed group=$grp records=0"
done
for c in ${DIR_CANDS[@]+"${DIR_CANDS[@]}"}; do
  IFS=$'\x1f' read -r cf cg cr <<<"$c"; add_cand "$cf" "$cg" "$cr"
done

# --- completeness (S15) ---------------------------------------------------------------------------------------------
unclassified=0
for f in "${FILES[@]}"; do
  # a here-string, never `producer | grep -q` (pipefail + SIGPIPE would read a match as a miss); grep -v rc 1 is
  # "every line a comment", rc >= 2 is a read error and fails closed (never read as "not a reader").
  body="$(grep -v '^[[:space:]]*#' -- "$f" 2>/dev/null)"; rc=$?
  (( rc <= 1 )) || blocked "read-error suite=$f"
  if grep -qE -- "$IDIOM" <<<"$body"; then
    [[ -n "${ROW_KIND[$f]:-}" ]] || { say "census-unclassified suite=$f"; unclassified=1; }
  fi
done
# a census row whose suite no registration runs would SKIP `unregistered` on every workflow change: its coverage
# would be gone with exit 0, so it fails the check instead
unregistered=0
for p in ${CENSUS[@]+"${CENSUS[@]}"}; do
  [[ -n "${CAND_GROUP[$p]:-}" ]] || { say "census-unregistered suite=$p"; unregistered=1; }
done
(( bad == 0 && missing == 0 && unclassified == 0 && unregistered == 0 )) || exit 2

if [[ "$mode" == census ]]; then
  # cost of the census rows: a file-keyed row wins, else the sum of its registration labels' rows
  total=0 unmeasured=0
  for p in ${CENSUS[@]+"${CENSUS[@]}"}; do
    # a `floor` duration is the generator's default weight for a suite with no recorded run, not a timing, so it
    # prices as unmeasured (PAT-C2-1)
    # a row the lane SKIPs (registered outside `scripts`, or a --rows split) never runs here, so it costs nothing;
    # it still prints its SKIP line on every workflow change, which puts it in the Test plan's owed-to-CI list (V-1)
    if [[ "${CAND_GROUP[$p]:-}" != scripts ]]; then say "census-cost suite=$p ms=0 skip=needs-deps"; continue; fi
    if [[ -n "${ROWSPLIT[$p]:-}" ]]; then say "census-cost suite=$p ms=0 skip=rows-split"; continue; fi
    ms="$(awk -F'\t' -v k="$p" '$1==k && $2 ~ /^[0-9]+$/ && $3 != "floor" {print $2; exit}' scripts/suite-durations*.tsv 2>/dev/null)"
    if [[ -z "$ms" ]]; then
      ms=0 hit=0
      for l in ${LABELS[$p]:-}; do
        v="$(awk -F'\t' -v k="$l" '$1==k && $2 ~ /^[0-9]+$/ && $3 != "floor" {print $2; exit}' scripts/suite-durations*.tsv 2>/dev/null)"
        [[ -n "$v" ]] && { ms=$((ms + v)); hit=1; }
      done
      (( hit )) || { ms=$UNMEASURED_MS; unmeasured=$((unmeasured + 1)); }
    fi
    total=$((total + ms))
    say "census-cost suite=$p ms=$ms"
  done
  say "census-budget total_ms=$total limit_ms=$CENSUS_BUDGET_MS rows=${#CENSUS[@]} unmeasured=$unmeasured"
  if (( total > CENSUS_BUDGET_MS )); then
    say "census-over-budget total_ms=$total limit_ms=$CENSUS_BUDGET_MS (measure the unmeasured rows, then move the heaviest census rows to exclude with cost: <ms> ms, CI runs it)"
    exit 2
  fi
  say "census-check ok rows=$rows"
  exit 0
fi

# --- selection --------------------------------------------------------------------------------------------------------
declare -A PICKED=() WHY=()
CENSUS_SEL=() NAMED_SEL=()
skip_reason() {  # prints the SKIP reason of suite $1, nothing when it runs
  local f="$1"
  if [[ "${CAND_GROUP[$f]:-}" != scripts ]]; then echo needs-deps   # every candidate is registered: census rows are checked above
  elif [[ -n "${ROWSPLIT[$f]:-}" ]]; then echo rows-split
  fi
}
for p in ${CENSUS[@]+"${CENSUS[@]}"}; do PICKED[$p]=1; WHY[$p]=census; done
SKIPPED=()
for p in ${CENSUS[@]+"${CENSUS[@]}"}; do
  r="$(skip_reason "$p")"; if [[ -n "$r" ]]; then SKIPPED+=("$p:$r"); else CENSUS_SEL+=("$p"); fi
done
# One eligible list per changed workflow, in enumerate order, held as a contiguous run of ELIG_F starting at
# START[wf] (WF_N[wf] long). A suite naming two changed workflows is on both lists; a SKIPped suite is on none.
declare -A SKIP_OF=() START=() WF_N=() FIRST_WF=() TAKEN=() POS=()
ELIG_F=()
for wf in "${WORKFLOWS[@]}"; do
  esc="$(printf '%s' "$wf" | sed 's/[][\.*^$+?(){}|/]/\\&/g')"
  START[$wf]=${#ELIG_F[@]}; n=0
  for f in "${FILES[@]}"; do
    [[ -n "${PICKED[$f]:-}" ]] && continue
    grep -qE -- "\.github/workflows/${esc}([^A-Za-z0-9_.-]|\$)" "$f" 2>/dev/null; rc=$?
    (( rc <= 1 )) || blocked "read-error suite=$f"   # rc >= 2 is a read error: fail closed, never "not a consumer"
    (( rc == 0 )) || continue
    [[ -n "${SKIP_OF[$f]+x}" ]] || SKIP_OF[$f]="$(skip_reason "$f")"
    [[ -z "${SKIP_OF[$f]}" ]] || continue
    ELIG_F+=("$f"); n=$((n + 1))
  done
  WF_N[$wf]=$n
done
for f in "${FILES[@]}"; do [[ -n "${SKIP_OF[$f]:-}" ]] && SKIPPED+=("$f:${SKIP_OF[$f]}"); done
# Rarest-referenced workflow first (ties by name, C collation), then fill the cap round-robin: each pass takes the
# next not-yet-taken suite from each list, so one widely-read workflow cannot crowd out the others (F4e').
mapfile -t ORDER_WF < <(for wf in "${WORKFLOWS[@]}"; do printf '%s\t%s\n' "${WF_N[$wf]}" "$wf"; done \
  | LC_ALL=C sort -t$'\t' -k1,1n -k2,2 | cut -f2-)
for wf in "${ORDER_WF[@]}"; do
  POS[$wf]=${START[$wf]}
  for (( i = ${START[$wf]}; i < ${START[$wf]} + ${WF_N[$wf]}; i++ )); do
    [[ -n "${FIRST_WF[${ELIG_F[i]}]:-}" ]] || FIRST_WF[${ELIG_F[i]}]="$wf"
  done
done
taken=0   # name-matched suites taken so far
while :; do
  progress=0
  for wf in "${ORDER_WF[@]}"; do
    k=${POS[$wf]} end=$(( ${START[$wf]} + ${WF_N[$wf]} ))
    while (( k < end )) && [[ -n "${TAKEN[${ELIG_F[k]}]:-}" ]]; do k=$((k + 1)); done
    POS[$wf]=$k
    (( k < end )) || continue
    (( taken < cap )) || break 2
    TAKEN[${ELIG_F[k]}]=1; WHY[${ELIG_F[k]}]="$wf"; taken=$((taken + 1)); POS[$wf]=$((k + 1)); progress=1
  done
  (( progress )) || break
done
remaining=0 DROPPED=()
for f in "${FILES[@]}"; do
  [[ -n "${FIRST_WF[$f]:-}" ]] || continue
  if [[ -n "${TAKEN[$f]:-}" ]]; then NAMED_SEL+=("$f"); else DROPPED+=("$f"); remaining=$((remaining + 1)); fi
done
ORDERED=(${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"} ${NAMED_SEL[@]+"${NAMED_SEL[@]}"})
for s in ${SKIPPED[@]+"${SKIPPED[@]}"}; do say "suite=${s%:*} verdict=SKIP reason=${s##*:}"; done
for f in ${ORDERED[@]+"${ORDERED[@]}"}; do
  argv="${RUN[$f]}"; say "suite=$f workflow=${WHY[$f]} run=${argv//$'\t'/ }"
done
for f in ${DROPPED[@]+"${DROPPED[@]}"}; do say "dropped suite=$f workflow=${FIRST_WF[$f]}"; done
(( remaining == 0 )) || say "truncated cap=$cap remaining=$remaining"
say "selected=${#ORDERED[@]}"
(( run )) || exit 0

red=0
for f in ${ORDERED[@]+"${ORDERED[@]}"}; do
  IFS=$'\t' read -r -a argv <<<"${RUN[$f]}"
  say "running: $f"
  log="$WORK/run.$(printf '%s' "$f" | tr '/' '_').log"
  assert_fixture_dir "$log"
  if ! "${argv[@]}" < /dev/null > "$log" 2>&1; then
    red=1; say "red: ${argv[*]}"; tail -n 20 "$log" | sed 's/^/    /'
  fi
done
(( red == 0 ))
