#!/usr/bin/env bash
# token-sweep-preflight.sh — which closed-set token sweeps does this diff owe?
#
# Some repo suites are closed-set sweeps keyed on a literal token: they read every file in a scope for that token,
# so a diff that adds or removes the token can turn them red while the affected-test selection (which follows
# paths, not text) never runs them. The registry `<repo-top>/scripts/token-sweep-registry.tsv` names each such
# token once (columns: id ere scope_ere suite anchor runner); this script reads the diff's added AND removed lines,
# applies each row's scope_ere to the hunk's path and its ere to the line, and prints the suites to run.
# The tokens themselves live only in the registry, never in this file, so this file is outside every sweep's scope.
#
# Order (fixed): usage check, then the registry-absent check (before any ref is resolved or fetched), then refs.
# Callers: ship's ready guard (skills/ship/references/ready-run-wait.md) and review's verification seat.
# Test: plugins/soleur/test/token-sweep-registry.test.sh (Guard 3, with mutation rows).
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: token-sweep-preflight.sh (--base <ref> | --commit <sha>)

Selects the closed-set token sweeps a diff owes, from <repo-top>/scripts/token-sweep-registry.tsv
(tab-separated columns: id ere scope_ere suite anchor runner).

  --base <ref>    diff $(git merge-base <ref> HEAD)..HEAD
  --commit <sha>  diff <sha>^ <sha>

Every added or removed line of a hunk whose path (from the `diff --git` header) matches a row's
scope_ere is tested against the row's ere. Output, stdout:

  TOKEN_SWEEP registry=absent                               no registry file: nothing to select
  TOKEN_SWEEP suite=<path> token=<id>[,<id>...] hits=<n> run=<command>
                                    one per DISTINCT selected suite, in registry order; rows sharing a
                                    suite fold into one line (ids comma-joined, hits summed); run= is LAST
  TOKEN_SWEEP suite=<path> token=<id>[,<id>...] status=missing
                                    a selected suite file does not exist (in place of its run= line)
  TOKEN_SWEEP selected=<n>          always the last line on exit 0 or 1; n = the number of suite= lines

Run each run= value from the repository top level. Exit: 0 selection printed (selected=0 means
nothing to run) | 1 a selected suite is missing | 2 usage error, unresolvable ref, failed diff or
malformed registry (no selected= line: never read as an empty selection).
EOF
}

die() { printf 'TOKEN_SWEEP error: %s\n' "$1" >&2; exit 2; }

BASE=""; COMMIT=""
while (( $# )); do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --base) [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 2; }; BASE="$2"; shift 2 ;;
    --commit) [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 2; }; COMMIT="$2"; shift 2 ;;
    *) usage >&2; exit 2 ;;
  esac
done
if [[ -z "$BASE" && -z "$COMMIT" ]] || [[ -n "$BASE" && -n "$COMMIT" ]]; then usage >&2; exit 2; fi

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git work tree"
[[ -n "$TOP" ]] || die "not inside a git work tree"
REG="$TOP/scripts/token-sweep-registry.tsv"
if [[ ! -f "$REG" ]]; then
  echo "TOKEN_SWEEP registry=absent"
  echo "TOKEN_SWEEP selected=0"
  exit 0
fi

if [[ -n "$BASE" ]]; then
  MB="$(git merge-base "$BASE" HEAD 2>/dev/null)" || die "cannot resolve the merge-base of $BASE and HEAD"
  [[ -n "$MB" ]] || die "empty merge-base for $BASE"
  RANGE=("$MB" HEAD)
else
  git rev-parse --verify --quiet "$COMMIT^{commit}" >/dev/null || die "cannot resolve commit $COMMIT"
  RANGE=("$COMMIT^" "$COMMIT")
fi

TMPD="$(mktemp -d -t token-sweep.XXXXXXXX)" || die "mktemp failed"
trap 'rm -rf "$TMPD"' EXIT
DIFF="$TMPD/diff"; LINES="$TMPD/lines"; PATHS="$TMPD/paths"; INSCOPE="$TMPD/inscope"; HITLINES="$TMPD/hitlines"

# The diff is pinned against the caller's config and attributes, since every flag below has a config twin that
# would silently empty the selection: diff.noprefix / diff.mnemonicPrefix (the header parser below needs a/ b/),
# diff.relative (paths relative to a subdirectory miss every scope_ere), a textconv driver (the token rewritten
# away), and a `-diff`/`binary` attribute (a hunk reduced to "Binary files differ" with no lines; the suites grep
# such files anyway, so --text keeps them).
git -c core.quotePath=false diff --unified=0 --no-color --no-ext-diff --no-textconv --text --no-relative \
  --src-prefix=a/ --dst-prefix=b/ --no-renames --ignore-submodules=none \
  "${RANGE[@]}" > "$DIFF" || die "git diff failed for ${RANGE[*]}"

# One `<path>\t<line>` per added or removed line. The path comes from the `diff --git a/P b/P` header (renames are
# off, so both sides are equal: P is the first half), never from `+++`, whose side reads /dev/null on a deletion.
# Every line between a `diff --git` header and its first `@@` is header (index, mode, ---/+++ lines) and is skipped.
# LC_ALL=C: the diff is bytes, and a UTF-8 locale warns `Invalid multibyte data` on a non-UTF-8 line (PR #13857).
LC_ALL=C awk -v paths="$PATHS" '
  /^diff --git / {
    rest = substr($0, 12)
    if (substr(rest, 1, 1) == "\"") { path = rest; sub(/^"a\//, "", path); sub(/".*$/, "", path) }
    else { path = substr(rest, 3, (length(rest) - 1) / 2 - 2) }
    print path > paths
    hdr = 1; next
  }
  /^@@/ { hdr = 0; next }
  hdr { next }
  /^[-+]/ { print path "\t" substr($0, 2) }
' "$DIFF" > "$LINES" || die "could not parse the diff"
[[ -f "$PATHS" ]] || : > "$PATHS"

# One entry per distinct suite, in the order a row first selects it (TD8: two rows on one suite run it once).
selected=0; missing=0; order=(); declare -A s_ids=() s_hits=() s_runner=()
while IFS=$'\t' read -r id ere scope suite anchor runner extra; do
  [[ "$id" == "id" || -z "$id" || "$id" == \#* ]] && continue
  [[ -n "$ere" && -n "$scope" && -n "$suite" && -n "$anchor" && -n "$runner" && -z "${extra:-}" ]] \
    || die "malformed registry row '$id' (want 6 tab-separated columns)"
  inscope="$(grep -E -- "$scope" "$PATHS")"; rc=$?
  (( rc <= 1 )) || die "scope_ere of row '$id' does not compile"
  [[ -n "$inscope" ]] || continue
  printf '%s\n' "$inscope" > "$INSCOPE"
  LC_ALL=C awk -F'\t' 'NR == FNR { want[$0] = 1; next } ($1 in want) { print substr($0, index($0, "\t") + 1) }' \
    "$INSCOPE" "$LINES" > "$HITLINES"
  hits="$(grep -acE -- "$ere" "$HITLINES")"; rc=$?
  (( rc <= 1 )) || die "ere of row '$id' does not compile"
  (( hits > 0 )) || continue
  if [[ -n "${s_ids[$suite]+x}" ]]; then
    s_ids[$suite]="${s_ids[$suite]},$id"; s_hits[$suite]=$(( ${s_hits[$suite]} + hits )); continue
  fi
  order+=("$suite"); s_ids[$suite]="$id"; s_hits[$suite]="$hits"; s_runner[$suite]="$runner"
done < "$REG"

for suite in ${order[@]+"${order[@]}"}; do
  selected=$((selected + 1))
  if [[ -f "$TOP/$suite" ]]; then
    printf 'TOKEN_SWEEP suite=%s token=%s hits=%s run=%s\n' "$suite" "${s_ids[$suite]}" "${s_hits[$suite]}" "${s_runner[$suite]}"
  else
    printf 'TOKEN_SWEEP suite=%s token=%s status=missing\n' "$suite" "${s_ids[$suite]}"
    missing=1
  fi
done
echo "TOKEN_SWEEP selected=$selected"
exit "$missing"
