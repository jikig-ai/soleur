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
# Census rows run FIRST and are never cut by --cap; --cap (default 12) bounds the name-matched suites only (F4e).
# A selected suite is SKIPped (printed, not run) when it is registered outside the `scripts` group (needs-deps), when
# its registration is a --rows split (rows-split), or when the branch diff itself touches it (branch-tier: the lane's
# branch tier already runs it).
#
# COMPLETENESS (S15, F4f). Every registered argv file whose non-comment lines match the directory-read idiom
# (--print-idiom) must be a `census` or `exclude` row, else `census-unclassified`. Reasons are `<category>: <evidence>`;
# census rows use `live-tree`, exclude rows one of lane-member | fixture-only | named-file | string-literal | cost.
# --census-check also sums scripts/suite-durations*.tsv over the census rows (an unmeasured suite costs 60000 ms) and
# fails above 450000 ms, half the lane's conditional bound.
#
# USAGE
#   workflow-consumer-suites.sh --base <ref> [--run] [--cap N]          changed set = the <ref>...HEAD diff
#   workflow-consumer-suites.sh --changed-from <file> [--run] [--cap N] changed set = the file's lines (the lane)
#   workflow-consumer-suites.sh --census-check                          registry + completeness + cost only
#   workflow-consumer-suites.sh --print-idiom                           the directory-read idiom ERE
#
# NO TIME BUDGET OF ITS OWN (F4b'): the lane's COND_TIMEOUT kill decides; a selector that stopped early would
# PASS on a prefix. The enumerate probe runs under `timeout --foreground` so the lane's group kill reaches it.
#
# EXIT  0 selected (and with --run, all green) | 1 --run and a selected suite went red | 2 the set could not be
#       computed (blocked reason=..., census-unclassified, census-bad-reason, status=missing, census-over-budget) |
#       124 an enumerate probe exceeded WORKFLOW_CONSUMERS_PROBE_TIMEOUT. A non-zero exit never prints `selected=`.
set -uo pipefail

TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || { echo "WORKFLOW_CONSUMERS blocked reason=no-top"; exit 2; }
cd "$TOP" || exit 2
REGISTRY="scripts/workflow-consumer-census.tsv"
IDIOM='WORKFLOWS_DIR|\.github/workflows/\*|\.github/workflows"'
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
    --base) base="${2-}"; shift 2 || blocked usage ;;
    --changed-from) from="${2-}"; shift 2 || blocked usage ;;
    --run) run=1; shift ;;
    --cap) cap="${2-}"; shift 2 || blocked usage ;;
    --census-check) mode=census; shift ;;
    --print-idiom) printf '%s\n' "$IDIOM"; exit 0 ;;
    *) blocked "usage arg=$1" ;;
  esac
done
[[ "$cap" =~ ^[0-9]+$ ]] || blocked "usage cap=$cap"

WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/wcs.XXXXXXXX")" || blocked mktemp
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 143' TERM INT   # run the EXIT cleanup when the lane's bound signals the group
CHANGED="$WORK/changed"
assert_fixture_dir "$CHANGED"

# --- the changed set ----------------------------------------------------------------------------------------------
declare -A TOUCHED=()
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
    TOUCHED[$p]=1
    if [[ "$p" == .github/workflows/* ]]; then
      b="${p##*/}"
      [[ -n "$b" && -z "${seen_wf[$b]:-}" ]] && { seen_wf[$b]=1; WORKFLOWS+=("$b"); }
    fi
  done < "$CHANGED"
  if (( ${#WORKFLOWS[@]} == 0 )); then say "selected=0"; exit 0; fi
fi

# --- the registry ---------------------------------------------------------------------------------------------------
[[ -f "$REGISTRY" ]] || blocked registry-missing
[[ "$(head -n 1 "$REGISTRY")" == $'kind\tsuite\twhy' ]] || blocked registry-missing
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
  if (( ok == 0 )) || [[ -z "$p" ]]; then say "census-bad-reason $p"; bad=1; fi
  if ! git ls-files --error-unmatch -- "$p" >/dev/null 2>&1; then say "suite=$p status=missing"; missing=1; fi
  ROW_KIND[$p]="$kind"
  [[ "$kind" == census ]] && CENSUS+=("$p")
done < <(tail -n +2 "$REGISTRY")

# --- the registered suites ------------------------------------------------------------------------------------------
declare -A CAND_GROUP=() RUN=() ROWSPLIT=() LABELS=()
FILES=()
for grp in "${GROUPS_ALL[@]}"; do
  out="$WORK/enum.$grp"
  assert_fixture_dir "$out"
  # --foreground keeps the probe in this process group: the lane's own bound (a non-foreground timeout)
  # signals the whole group, so a probe in a group of its own would outlive the lane's kill.
  SOLEUR_TEST_FORCE_ALL=1 env -u SCRIPTS_SHARD -u TEST_GROUP timeout --foreground -k 5 "$PROBE_TIMEOUT" \
    bash scripts/test-all.sh --enumerate-commands "$grp" < /dev/null > "$out" 2>&1
  rc=$?
  if (( rc == 124 || rc == 137 )); then say "probe-timeout group=$grp bound=${PROBE_TIMEOUT}s"; exit 124; fi
  (( rc == 0 )) || blocked "enumerate-failed group=$grp rc=$rc"
  n=0
  while IFS=$'\t' read -r -a rec; do
    [[ "${rec[0]}" == SUITE_COMMAND ]] || continue
    n=$((n + 1))
    f=""
    for tok in "${rec[@]:2}"; do [[ "$tok" != -* && -f "$tok" ]] && { f="$tok"; break; }; done
    [[ -n "$f" ]] || continue
    LABELS[$f]+="${rec[1]} "
    if [[ -z "${CAND_GROUP[$f]:-}" ]]; then
      CAND_GROUP[$f]="$grp"; FILES+=("$f")
      RUN[$f]="$(IFS=$'\t'; printf '%s' "${rec[*]:2}")"
    fi
    for tok in "${rec[@]:2}"; do [[ "$tok" == --rows ]] && ROWSPLIT[$f]=1; done
  done < "$out"
  (( n > 0 )) || blocked "enumerate-failed group=$grp records=0"
done

# --- completeness (S15) ---------------------------------------------------------------------------------------------
unclassified=0
for f in "${FILES[@]}"; do
  # process substitution, never `producer | grep -q` (pipefail + SIGPIPE would read a match as a miss)
  if grep -qE -- "$IDIOM" < <(grep -v '^[[:space:]]*#' -- "$f" 2>/dev/null); then
    [[ -n "${ROW_KIND[$f]:-}" ]] || { say "census-unclassified $f"; unclassified=1; }
  fi
done
(( bad == 0 && missing == 0 && unclassified == 0 )) || exit 2

if [[ "$mode" == census ]]; then
  # cost of the census rows: a file-keyed row wins, else the sum of its registration labels' rows
  total=0 unmeasured=0
  for p in ${CENSUS[@]+"${CENSUS[@]}"}; do
    ms="$(awk -F'\t' -v k="$p" '$1==k && $2 ~ /^[0-9]+$/ {print $2; exit}' scripts/suite-durations*.tsv 2>/dev/null)"
    if [[ -z "$ms" ]]; then
      ms=0 hit=0
      for l in ${LABELS[$p]:-}; do
        v="$(awk -F'\t' -v k="$l" '$1==k && $2 ~ /^[0-9]+$/ {print $2; exit}' scripts/suite-durations*.tsv 2>/dev/null)"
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
  if [[ -z "${CAND_GROUP[$f]:-}" ]]; then echo unregistered
  elif [[ -n "${TOUCHED[$f]:-}" ]]; then echo branch-tier
  elif [[ "${CAND_GROUP[$f]}" != scripts ]]; then echo needs-deps
  elif [[ -n "${ROWSPLIT[$f]:-}" ]]; then echo rows-split
  fi
}
for p in ${CENSUS[@]+"${CENSUS[@]}"}; do PICKED[$p]=1; WHY[$p]=census; done
for wf in "${WORKFLOWS[@]}"; do
  esc="$(printf '%s' "$wf" | sed 's/[][\.*^$+?(){}|/]/\\&/g')"
  NAMED=()
  for f in "${FILES[@]}"; do
    [[ -n "${PICKED[$f]:-}" ]] && continue
    if grep -qE -- "\.github/workflows/${esc}([^A-Za-z0-9_.-]|\$)" "$f" 2>/dev/null; then
      NAMED+=("$f")
    fi
  done
  for f in ${NAMED[@]+"${NAMED[@]}"}; do PICKED[$f]=1; WHY[$f]="$wf"; done
done
SKIPPED=()
for p in ${CENSUS[@]+"${CENSUS[@]}"}; do
  r="$(skip_reason "$p")"; if [[ -n "$r" ]]; then SKIPPED+=("$p:$r"); else CENSUS_SEL+=("$p"); fi
done
for f in "${FILES[@]}"; do
  [[ -n "${PICKED[$f]:-}" && "${WHY[$f]}" != census ]] || continue
  r="$(skip_reason "$f")"; if [[ -n "$r" ]]; then SKIPPED+=("$f:$r"); else NAMED_SEL+=("$f"); fi
done
name_cap=$cap
remaining=0
if (( ${#NAMED_SEL[@]} > name_cap )); then
  remaining=$(( ${#NAMED_SEL[@]} - name_cap )); NAMED_SEL=("${NAMED_SEL[@]:0:name_cap}")
fi
ORDERED=(${CENSUS_SEL[@]+"${CENSUS_SEL[@]}"} ${NAMED_SEL[@]+"${NAMED_SEL[@]}"})
for s in ${SKIPPED[@]+"${SKIPPED[@]}"}; do say "suite=${s%:*} verdict=SKIP reason=${s##*:}"; done
for f in ${ORDERED[@]+"${ORDERED[@]}"}; do
  argv="${RUN[$f]}"; say "suite=$f workflow=${WHY[$f]} run=${argv//$'\t'/ }"
done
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
