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
# bound. It also models the pooled wall (POOL below) and fails above CENSUS_WALL_MS: `census-wall ms=<n> jobs=4
# limit_ms=<CENSUS_WALL_MS>`, else `census-wall-over-budget` (exit 2).
#
# USAGE
#   workflow-consumer-suites.sh --base <ref> [--run] [--cap N] [--jobs N]          changed set = the <ref>...HEAD diff
#                                                                       (standalone and test driver; the lane uses --changed-from (F4a'))
#   workflow-consumer-suites.sh --changed-from <file> [--run] [--cap N] [--jobs N] changed set = the file's lines (the lane)
#   workflow-consumer-suites.sh --census-check                          registry + completeness + cost + pooled wall only
#   workflow-consumer-suites.sh --print-idiom                           the directory-read idiom ERE
#
# NO TIME BUDGET OF ITS OWN (F4b'): the lane's COND_TIMEOUT kill decides; a selector that stopped early would
# PASS on a prefix. The enumerate probe runs under `timeout --foreground` so the lane's group kill reaches it. The one
# cut beside --cap is R1's cost admission (POOL), which is STATIC and PRINTED: it is decided from the durations table
# before anything runs, and every row it cuts prints `dropped ... reason=cost` (CI runs it), never a silent prefix.
#
# POOL (#14136; plan 2026-12-14-chore-workflow-consumers-member-fits-default-bound; rulings D1-D8, R1-R12, DP1-DP4 in
# that branch's spec decision-challenges.md, and ADR-242's 2026-12-14 amendment). This host runs
# the census 2-3x slower than CI, so the serial run overran the lane's 900 s bound. --run therefore runs the selection
# in a bounded pool of width --jobs (default 4, no clamp, no env knob: the lane's env -i would strip one; R2):
#   - classes from scripts/lib/test-suite-lanes.sh (row_class): a row whose lane tokens hold `*` is `star`, any other
#     token-bearing row is `chain`, a token-free row is `free`. Every chain row runs in turn on worker 0 and only there;
#     a free row goes, in selection order, to the least-loaded free worker (1..J-1, ties to the lowest), or to worker 0
#     when worker 0's load is strictly lower (a tie goes to the free worker; #14252 W1, Decision A); star rows run alone
#     after every worker is reaped (D2, R4). A free row on worker 0 only queues behind the chain, so the exclusion
#     test-all's own pool keeps still holds by construction (Guard 2).
#   - R1 admission (J>1 only, R1a): a NAMED row is placed only while its worker's modelled load (CI ms from the
#     durations table, row_cost_ms) stays <= CENSUS_WALL_MS; census rows are never dropped (F4e). Named rows are
#     walked in the order the round-robin cap took them (DP3), and selection-only runs print the same cut (DP4).
#   - every suite's verdict is its rc file: PASS only when it reads exactly `0` (R9); the verdict walk covers the
#     whole selection, so a suite the pool never ran is `red: ... (rc-unreadable)` (Guard 1).
#   - a kill: workers stay in this process group (never setsid), each forwards TERM to its suite and reaps it, and
#     the parent's TERM trap prints `killed done=<n>/<total> in-flight=<...> unstarted=<n>` and waits for every worker
#     before exit 143, so timeout's -k KILL still reaches a suite that ignores TERM (R5, R7, Guard 4).
#   - lines: `pool jobs= chain= free= star= load1= epoch=` (counted by class, not by worker), one
#     `assign worker=<k> ms=<load> suites=<a>,<b>` per non-empty worker, `done: <f> rc=<n> seconds=<s>` per finished
#     suite (D8, both paths), `drain load1= epoch=`.
#   --jobs 1 is the serial reference: today's foreground loop and output byte for byte apart from its `done:` lines,
#   with no admission (R6, R1a). The lanes library is required: missing, `blocked reason=lanes-lib-missing` (R3).
#
# EXIT  0 selected (and with --run, all green) | 1 --run and a selected suite went red (after `selected=N` and a
#       `red:` line) | 2 the set could not be computed: `blocked reason=<r>` (no-top, cd-failed, usage, mktemp,
#       changed-list-unreadable, diff-failed, registry-missing, registry-bad-header, ls-files-failed, enumerate-failed,
#       unresolved (a registration that names no tracked file), read-error), `census-unclassified suite=<p>`,
#       `census-bad-reason suite=<p>`, `census-unregistered suite=<p>`, status=missing, census-over-budget,
#       census-wall-over-budget, lanes-lib-missing |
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
# The pooled-wall limit (D4, R10, R12): (720 s D5 bar - 90 s of probes) / the measured chain slowdown 4.42 (acceptance
# run A2) = floor(630 / 4.42) s = 142000 ms. It is only ever lowered, never raised (a slower host gets a cost-exclude).
CENSUS_WALL_MS=142000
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

mode=select base="" from="" run=0 cap=12 jobs=4
while (( $# )); do
  case "$1" in
    --base) base="${2-}"; shift 2 || blocked usage
            [[ "$base" != -* ]] || blocked "usage base=$(printf %q "$base")" ;;   # an option-shaped ref would reach git diff as an option
    --changed-from) from="${2-}"; shift 2 || blocked usage ;;
    --run) run=1; shift ;;
    --cap) cap="${2-}"; shift 2 || blocked usage ;;
    --jobs) jobs="${2-}"; shift 2 || blocked usage ;;
    --census-check) mode=census; shift ;;
    --print-idiom) printf '%s\n' "$IDIOM"; exit 0 ;;
    *) blocked "usage arg=$(printf %q "$1")" ;;
  esac
done
[[ "$cap" =~ ^[0-9]+$ ]] || blocked "usage cap=$(printf %q "$cap")"
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || blocked "usage jobs=$(printf %q "$jobs")"
# The pool's token model (R3): tracked in this repo, so a missing, symlinked, or incomplete copy is a broken checkout,
# and a loud exit 2 is stricter than a serial fallback that would only overrun the lane's bound. Pure at source time.
if [[ -f scripts/lib/test-suite-lanes.sh && ! -L scripts/lib/test-suite-lanes.sh && -r scripts/lib/test-suite-lanes.sh ]] \
   && {
     # shellcheck source=scripts/lib/test-suite-lanes.sh
     source scripts/lib/test-suite-lanes.sh
   } \
   && declare -F lane_tokens_for >/dev/null 2>&1 \
   && declare -F lane_tokens_has_star >/dev/null 2>&1; then
  :
else
  blocked lanes-lib-missing
fi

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
    LABELS[$f]+="${LABELS[$f]:+$'\t'}${rec[1]}"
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

# --- the shared cost, class and assignment model (#14136) ---------------------------------------------------------
# skip_reason <f>: prints the SKIP reason of suite <f>, nothing when it runs. Above the census block so the cost
# model calls it too (D7, #14072 SIMP-E2/ARCH-E5/CQ-E1): there is one copy of the skip rule.
skip_reason() {
  local f="$1"
  if [[ "${CAND_GROUP[$f]:-}" != scripts ]]; then echo needs-deps   # every candidate is registered: census rows are checked above
  elif [[ -n "${ROWSPLIT[$f]:-}" ]]; then echo rows-split
  fi
}
# Preload non-floor numeric durations once (first entry per key wins, matching awk ... exit) so row_cost_ms does O(1)
# lookups with zero forks. A `floor` duration is the generator's default weight, not a timing (PAT-C2-1).
declare -A DUR_MS=()
while IFS=$'\t' read -r _dk _dm; do
  [[ -n "$_dk" && -n "$_dm" && -z "${DUR_MS[$_dk]+x}" ]] && DUR_MS[$_dk]="$_dm"
done < <(awk -F'\t' '$2 ~ /^[0-9]+$/ && $3 != "floor" && $1 != "" {print $1 "\t" $2}' scripts/suite-durations*.tsv 2>/dev/null)
# row_cost_ms <f>: sets ROW_MS (CI ms), ROW_UNMEASURED (0|1) and ROW_SKIP. A row the lane SKIPs (registered outside
# `scripts`, or a --rows split) never runs here, so it costs nothing; it still prints its SKIP line on every workflow
# change, which puts it in the Test plan's owed-to-CI list (V-1). Otherwise a file-keyed row wins, else the sum of its
# registration labels' rows, else UNMEASURED_MS. A `floor` duration is the generator's default weight for a suite
# with no recorded run, not a timing, so it prices as unmeasured (PAT-C2-1); an `estimate` row is a declared price.
row_cost_ms() {
  local f="$1" ms v l hit=0 labels=()
  ROW_SKIP="$(skip_reason "$f")"; ROW_MS=0 ROW_UNMEASURED=0
  [[ -z "$ROW_SKIP" ]] || return 0
  ms="${DUR_MS[$f]:-}"
  if [[ -z "$ms" ]]; then
    ms=0
    if [[ -n "${LABELS[$f]:-}" ]]; then
      IFS=$'\t' read -r -a labels <<<"${LABELS[$f]}"
      for l in "${labels[@]}"; do
        v="${DUR_MS[$l]:-}"
        [[ -n "$v" ]] && { ms=$((ms + v)); hit=1; }
      done
    fi
    (( hit )) || { ms=$UNMEASURED_MS; ROW_UNMEASURED=1; }
  fi
  ROW_MS=$ms
}
# row_class <f>: sets ROW_CLASS to star | chain | free from the lanes library, the selector's ONLY caller of
# lane_tokens_for and lane_tokens_has_star (Guard 2): star when any registration label's token set holds `*`, chain
# when any yields a token, free otherwise. A suite with no label (a directory-expanded file) asks with label "". A
# failed lookup is star (fail closed: a drain barrier, never a guess).
row_class() {
  local f="$1" l toks any=0 argv=() labels=()
  IFS=$'\t' read -r -a argv <<<"${RUN[$f]}"
  if [[ -n "${LABELS[$f]:-}" ]]; then IFS=$'\t' read -r -a labels <<<"${LABELS[$f]}"; fi
  (( ${#labels[@]} )) || labels=("")
  for l in "${labels[@]}"; do
    toks="$(lane_tokens_for "$l" "${argv[@]}")" || { ROW_CLASS=star; return 0; }
    if lane_tokens_has_star "$toks"; then ROW_CLASS=star; return 0; fi
    [[ -n "${toks//[[:space:]]/}" ]] && any=1
  done
  if (( any )); then ROW_CLASS=chain; else ROW_CLASS=free; fi
}
# assign_pool <J> <n-census> <rows...>: the ONE assignment, used by --census-check (J=4, census rows only), by the
# selection (J>1: census rows in selection order, then named rows in the cap's take order, DP3) and so by the run and
# R1 admission. The first <n-census> rows are never dropped; each later (named) row is placed only while modelled wall
# stays <= CENSUS_WALL_MS (including AP_STARMS), else it is cost-dropped and the walk goes on (R1). Sets AP_WORKER[<f>]
# (a worker index or `star`), AP_CLASS[<f>] (row_class's verdict, which the pool line counts by), AP_LOAD[k], AP_STAR,
# AP_STARMS, AP_COSTDROP and AP_WALL (largest worker + the star sum).
# Placement order (#14252 P-W1-HEADROOM): within the census prefix, chain rows go first (given order), then free rows
# by cost descending (LPT), then star rows (given order); ties keep the given order, so the result is deterministic.
# Chain-first stops free rows landing on an empty worker 0 before a later chain row stacks on them (J=2: free 10, free
# 10, chain 100 is wall 100, not 110). The named suffix keeps the cap's take order: R1 admits in that order.
declare -A AP_WORKER=() AP_CLASS=()
AP_LOAD=() AP_STAR=() AP_COSTDROP=() AP_STARMS=0 AP_WALL=0
assign_pool() {
  local J="$1" nc="$2" i=0 j k f c cur mx rank pre=() order=()
  local -A pcls=() pms=()
  shift 2
  AP_WORKER=() AP_CLASS=() AP_LOAD=() AP_STAR=() AP_COSTDROP=() AP_STARMS=0 AP_WALL=0
  for (( k = 0; k < J; k++ )); do AP_LOAD[k]=0; done
  for f in "$@"; do
    (( i < nc )) || break
    row_class "$f"; row_cost_ms "$f"; pcls[$f]=$ROW_CLASS pms[$f]=$ROW_MS
    case "$ROW_CLASS" in chain) rank="0"$'\t'"0" ;; free) rank="1"$'\t'"$ROW_MS" ;; *) rank="2"$'\t'"0" ;; esac
    pre+=("$rank"$'\t'"$i"$'\t'"$f"); i=$((i + 1))
  done
  if (( ${#pre[@]} )); then
    mapfile -t order < <(printf '%s\n' "${pre[@]}" | LC_ALL=C sort -t $'\t' -k1,1n -k2,2nr -k3,3n | cut -f4-)
  fi
  order+=("${@:i+1}")
  i=0
  for f in ${order[@]+"${order[@]}"}; do
    if [[ -n "${pcls[$f]:-}" ]]; then ROW_CLASS=${pcls[$f]} c=${pms[$f]}
    else row_class "$f"; row_cost_ms "$f"; c=$ROW_MS; fi
    AP_CLASS[$f]=$ROW_CLASS
    if [[ "$ROW_CLASS" == star ]]; then k=star
    elif [[ "$ROW_CLASS" == chain ]]; then k=0
    else k=1; for (( j = 2; j < J; j++ )); do (( AP_LOAD[j] < AP_LOAD[k] )) && k=$j; done
         (( AP_LOAD[0] < AP_LOAD[k] )) && k=0
    fi
    if (( i >= nc )); then   # a named row: R1 admission (census rows are never dropped, F4e)
      if [[ "$k" == star ]]; then cur=0; for j in "${AP_LOAD[@]}"; do (( j > cur )) && cur=$j; done; cur=$((cur + AP_STARMS))
      else cur=$((AP_LOAD[k] + AP_STARMS)); fi
      if (( cur + c > CENSUS_WALL_MS )); then AP_COSTDROP+=("$f"); i=$((i + 1)); continue; fi
    fi
    if [[ "$k" == star ]]; then AP_STAR+=("$f"); AP_STARMS=$((AP_STARMS + c)); else AP_LOAD[k]=$((AP_LOAD[k] + c)); fi
    AP_WORKER[$f]=$k; i=$((i + 1))
  done
  mx=0; for j in "${AP_LOAD[@]}"; do (( j > mx )) && mx=$j; done
  AP_WALL=$((mx + AP_STARMS))
}

if [[ "$mode" == census ]]; then
  total=0 unmeasured=0 RUNNABLE=()
  for p in ${CENSUS[@]+"${CENSUS[@]}"}; do
    row_cost_ms "$p"
    if [[ -n "$ROW_SKIP" ]]; then say "census-cost suite=$p ms=0 skip=$ROW_SKIP"
    else say "census-cost suite=$p ms=$ROW_MS"; RUNNABLE+=("$p"); fi
    total=$((total + ROW_MS)); unmeasured=$((unmeasured + ROW_UNMEASURED))
  done
  say "census-budget total_ms=$total limit_ms=$CENSUS_BUDGET_MS rows=${#CENSUS[@]} unmeasured=$unmeasured"
  if (( total > CENSUS_BUDGET_MS )); then
    say "census-over-budget total_ms=$total limit_ms=$CENSUS_BUDGET_MS (measure the unmeasured rows, then move the heaviest census rows to exclude with cost: <ms> ms, CI runs it)"
    exit 2
  fi
  # the pooled wall at the lane's fixed width (D4): the census rows the lane runs, through the run's own assignment
  assign_pool 4 "${#RUNNABLE[@]}" ${RUNNABLE[@]+"${RUNNABLE[@]}"}
  say "census-wall ms=$AP_WALL jobs=4 limit_ms=$CENSUS_WALL_MS"
  if (( AP_WALL > CENSUS_WALL_MS )); then
    for (( k = 0; k < 4; k++ )); do
      names=""
      for p in ${RUNNABLE[@]+"${RUNNABLE[@]}"}; do [[ "${AP_WORKER[$p]:-}" == "$k" ]] && names+="${names:+,}$p"; done
      [[ -n "$names" ]] && say "assign worker=$k ms=${AP_LOAD[k]} suites=$names"
    done
    if (( ${#AP_STAR[@]} )); then
      names=""; for p in "${AP_STAR[@]}"; do names+="${names:+,}$p"; done
      say "assign worker=star ms=$AP_STARMS suites=$names"
    fi
    say "census-wall-over-budget ms=$AP_WALL limit_ms=$CENSUS_WALL_MS (inspect the assign lines above for the long pole — worker 0 (every chain row, plus any free row it was least loaded for), a free worker, or star rows: if a long-pole row's lock:test-all comes from a test-all.sh mention it does not need on a code line, move that mention into a full-line comment and run scripts/lib/test-suite-lanes.test.sh, or move the heaviest long-pole census row to exclude with cost: <ms> ms, CI runs it; never mask lock:test-all with a lane_declare override and never raise CENSUS_WALL_MS)"
    exit 2
  fi
  say "census-check ok rows=$rows"
  exit 0
fi

# --- selection --------------------------------------------------------------------------------------------------------
declare -A PICKED=() WHY=()
CENSUS_SEL=() NAMED_SEL=()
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
TAKE_SEQ=()   # the named rows in the order the cap takes them: R1 admission walks this order (DP3)
taken=0   # name-matched suites taken so far
while :; do
  progress=0
  for wf in "${ORDER_WF[@]}"; do
    k=${POS[$wf]} end=$(( ${START[$wf]} + ${WF_N[$wf]} ))
    while (( k < end )) && [[ -n "${TAKEN[${ELIG_F[k]}]:-}" ]]; do k=$((k + 1)); done
    POS[$wf]=$k
    (( k < end )) || continue
    (( taken < cap )) || break 2
    TAKEN[${ELIG_F[k]}]=1; TAKE_SEQ+=("${ELIG_F[k]}"); WHY[${ELIG_F[k]}]="$wf"; taken=$((taken + 1)); POS[$wf]=$((k + 1)); progress=1
  done
  (( progress )) || break
done
remaining=0 DROPPED=()
for f in "${FILES[@]}"; do
  [[ -n "${FIRST_WF[$f]:-}" ]] || continue
  if [[ -n "${TAKEN[$f]:-}" ]]; then NAMED_SEL+=("$f"); else DROPPED+=("$f"); remaining=$((remaining + 1)); fi
done
ORDERED=(${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"} ${NAMED_SEL[@]+"${NAMED_SEL[@]}"})
# R1 admission, pool only (R1a: --jobs 1 keeps today's selection byte for byte). It runs before the print, so a
# selection-only run prints the cut the lane applies (DP4). A cost-dropped row leaves ORDERED and `selected=`, and is
# counted in `truncated` like a cap cut; the printed suite= order stays census, then NAMED_SEL in enumerate order.
declare -A COSTDROP=()
if (( jobs > 1 )); then   # R1 admission
  assign_pool "$jobs" "${#CENSUS_SEL[@]}" ${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"} ${TAKE_SEQ[@]+"${TAKE_SEQ[@]}"}
  for f in ${AP_COSTDROP[@]+"${AP_COSTDROP[@]}"}; do COSTDROP[$f]=1; remaining=$((remaining + 1)); done
  if (( ${#AP_COSTDROP[@]} )); then
    KEEP=(); for f in "${ORDERED[@]}"; do [[ -n "${COSTDROP[$f]:-}" ]] || KEEP+=("$f"); done
    ORDERED=(${KEEP[@]+"${KEEP[@]}"})
  fi
fi
for s in ${SKIPPED[@]+"${SKIPPED[@]}"}; do say "suite=${s%:*} verdict=SKIP reason=${s##*:}"; done
for f in ${ORDERED[@]+"${ORDERED[@]}"}; do
  runs="${RUN[$f]}"; say "suite=$f workflow=${WHY[$f]} run=${runs//$'\t'/ }"
done
for f in ${DROPPED[@]+"${DROPPED[@]}"}; do say "dropped suite=$f workflow=${FIRST_WF[$f]}"; done
for f in ${NAMED_SEL[@]+"${NAMED_SEL[@]}"}; do [[ -n "${COSTDROP[$f]:-}" ]] && say "dropped suite=$f workflow=${WHY[$f]} reason=cost"; done
(( remaining == 0 )) || say "truncated cap=$cap remaining=$remaining"
say "selected=${#ORDERED[@]}"
(( run )) || exit 0

if (( jobs == 1 )); then
  # --jobs 1: the serial reference (R6), today's foreground loop with its inline red blocks, plus one `done:` line per
  # finished suite (D8). A TERM here keeps today's semantics: `trap 'exit 143'` runs once the foreground suite returns.
  red=0
  for f in ${ORDERED[@]+"${ORDERED[@]}"}; do
    IFS=$'\t' read -r -a argv <<<"${RUN[$f]}"
    say "running: $f"
    log="$WORK/run.$(printf '%s' "$f" | tr '/' '_').log"
    assert_fixture_dir "$log"
    s0=$SECONDS
    "${argv[@]}" < /dev/null > "$log" 2>&1; rc=$?
    say "done: $f rc=$rc seconds=$((SECONDS - s0))"
    if (( rc != 0 )); then
      red=1; say "red: ${argv[*]}"; tail -n 20 "$log" | sed 's/^/    /'
    fi
  done
  (( red == 0 )) || exit 1
  exit 0
fi

# --- the pool (J > 1) -------------------------------------------------------------------------------------------------
# Queues in ORDERED order (census first in every queue, D3) from the selection's own assignment; a row the assignment
# never placed is in no queue, and the verdict walk below reports it rc-unreadable (Guard 1).
QIDX=() STARIDX="" sp="" STAR_STARTED=0 nchain=0 nfree=0 nstar=0
for (( k = 0; k < jobs; k++ )); do QIDX[k]=""; done
for i in "${!ORDERED[@]}"; do
  k="${AP_WORKER[${ORDERED[i]}]:-}"
  case "$k" in
    "") ;;
    star) STARIDX+="$i "; nstar=$((nstar + 1)) ;;
    *) QIDX[k]+="$i "   # worker 0 holds every chain row and may hold free rows too (#14252 W1): count by class
       if [[ "${AP_CLASS[${ORDERED[i]}]:-}" == chain ]]; then nchain=$((nchain + 1)); else nfree=$((nfree + 1)); fi ;;
  esac
done
load1() { local l _; read -r l _ 2>/dev/null < /proc/loadavg || l=na; printf '%s' "${l:-na}"; }
say "pool jobs=$jobs chain=$nchain free=$nfree star=$nstar load1=$(load1) epoch=$(date +%s)"
for (( k = 0; k < jobs; k++ )); do
  [[ -n "${QIDX[k]}" ]] || continue
  names=""; for i in ${QIDX[k]}; do names+="${names:+,}${ORDERED[i]}"; done
  say "assign worker=$k ms=${AP_LOAD[k]} suites=$names"
done
if [[ -n "$STARIDX" ]]; then
  names=""; for i in $STARIDX; do names+="${names:+,}${ORDERED[i]}"; done
  say "assign worker=star ms=$AP_STARMS suites=$names"
fi
# is_child_pid <pid>: true only for a numeric pid > 1 (covers valid single-digit pids 2..9 in PID namespaces while
# refusing empty, 0, 1 or non-numeric operands that would send a process-group or init signal).
is_child_pid() { [[ "${1:-}" =~ ^[1-9][0-9]*$ ]] && (( $1 > 1 )); }
# run_one <i>: run ORDERED[i] and record its verdict, the ONE writer of rc.<i> (Guard 1), for the workers and the
# star pass. The suite is a background child the caller's TERM trap forwards to (R7); its rc goes to a temp file that
# is moved into place, so a killed writer leaves no file, never a torn one (R9). A killed suite prints no done: (D8).
run_one() {
  local i="$1" f="${ORDERED[$1]}" s0 rc argv=() log rct rcf
  IFS=$'\t' read -r -a argv <<<"${RUN[$f]}"
  say "running: $f"
  log="$WORK/log.$i"; rct="$WORK/rc.$i.tmp"; rcf="$WORK/rc.$i"
  assert_fixture_dir "$log"
  assert_fixture_dir "$rct"
  assert_fixture_dir "$rcf"
  s0=$SECONDS
  "${argv[@]}" < /dev/null > "$log" 2>&1 & sp=$!
  wait "$sp"; rc=$?; sp=""
  printf '%s' "$rc" > "$rct" && mv -f "$rct" "$rcf"
  say "done: $f rc=$rc seconds=$((SECONDS - s0))"
}
# pool_term: the parent's TERM/INT trap (pool path only; R5, R7). It prints what the kill cut, TERMs each live worker
# child (and a running star suite), and waits until every one is gone before exit 143 lets the EXIT cleanup remove
# $WORK: the selector must not exit first, or timeout would see its child gone and never send -k KILL to a
# TERM-ignoring suite. Verifies PPid==$$ when /proc is readable and stops reaping on wait rc=127 (non-child) so a
# recycled PID can never be mis-signalled or wedge the reap loop.
pool_term() {
  trap '' TERM INT
  local i k p pp wrc n=0 nf=0 fl=""
  for i in "${!ORDERED[@]}"; do [[ -e "$WORK/rc.$i" ]] && n=$((n + 1)); done
  for (( k = 0; k < jobs; k++ )); do
    for i in ${QIDX[k]}; do [[ -e "$WORK/rc.$i" ]] || { fl+="${fl:+,}${ORDERED[i]}"; nf=$((nf + 1)); break; }; done
  done
  if (( STAR_STARTED )); then
    for i in $STARIDX; do [[ -e "$WORK/rc.$i" ]] || { fl+="${fl:+,}${ORDERED[i]}"; nf=$((nf + 1)); break; }; done
  fi
  say "killed done=$n/${#ORDERED[@]} in-flight=$fl unstarted=$(( ${#ORDERED[@]} - n - nf ))"
  for p in ${PIDS[@]+"${PIDS[@]}"} $sp; do
    is_child_pid "$p" || continue
    if [[ -r "/proc/$p/status" ]]; then
      pp="$(awk '/^PPid:/{print $2; exit}' "/proc/$p/status" 2>/dev/null)"
      [[ "$pp" == "$$" ]] || continue
    fi
    kill -TERM "$p" 2>/dev/null
  done
  for p in ${PIDS[@]+"${PIDS[@]}"} $sp; do
    is_child_pid "$p" || continue
    while kill -0 "$p" 2>/dev/null; do wrc=0; wait "$p" 2>/dev/null || wrc=$?; (( wrc == 127 )) && break; sleep 0.1; done   # R7: reap before exit 143
  done
  exit 143
}
PIDS=()   # the worker launch: plain ( ... ) & in this process group, never setsid, so the lane's group kill reaches it
trap pool_term TERM INT
for (( k = 0; k < jobs; k++ )); do
  [[ -n "${QIDX[k]}" ]] || continue
  (
    trap - INT QUIT   # an async subshell starts with INT/QUIT ignored
    sp=""
    trap 'trap "" TERM INT; is_child_pid "$sp" && kill -TERM "$sp" 2>/dev/null; is_child_pid "$sp" && wait "$sp" 2>/dev/null; exit 143' TERM INT
    for i in ${QIDX[k]}; do run_one "$i"; done
  ) &
  PIDS+=("$!")
done
# the drain: every worker reaped (and PIDS cleared so post-drain signals never touch recycled PIDs), THEN star rows alone (Guard 2)
for p in ${PIDS[@]+"${PIDS[@]}"}; do wait "$p" 2>/dev/null; done; PIDS=()
STAR_STARTED=1; for i in $STARIDX; do run_one "$i"; done
trap 'exit 143' TERM INT
say "drain load1=$(load1) epoch=$(date +%s)"
red=0
for i in "${!ORDERED[@]}"; do   # the verdict walk: ORDERED, never the queues (Guard 1)
  f="${ORDERED[i]}"; IFS=$'\t' read -r -a argv <<<"${RUN[$f]}"
  rcv=""; [[ -f "$WORK/rc.$i" ]] && rcv="$(< "$WORK/rc.$i")"
  if [[ "$rcv" == 0 ]]; then continue; fi   # R9: PASS only when the file reads exactly 0
  red=1
  if [[ "$rcv" =~ ^[0-9]+$ ]]; then say "red: ${argv[*]}"; tail -n 20 "$WORK/log.$i" 2>/dev/null | sed 's/^/    /'
  else say "red: ${argv[*]} (rc-unreadable)"; fi
done
(( red == 0 ))
