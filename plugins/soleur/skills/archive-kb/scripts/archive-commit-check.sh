#!/usr/bin/env bash
# archive-commit-check.sh — is the one commit after the Review-Evidence head a pure archive-kb move?
#
# Ship Phase 6.45 commits archive-kb.sh's `git mv` AFTER `soleur:review` posted its evidence, so the
# arm check in review/references/review-evidence-comment.md refuses the PR. This checker is the
# deterministic predicate the `## Evidence route after the archive commit` block of archive-kb/SKILL.md
# runs before re-posting evidence for the archive commit (retro #13543 item 3; CTO rulings G4, G5, G7, G8 in the feature's
# decision-challenges.md). It never edits anything and never decides the merge: the arm check still
# re-reads everything from GitHub.
#
# Usage: archive-commit-check.sh --evidence-line <line> <H>
#   <line>  the first line of the latest Review-Evidence comment, the one the arm check reads; the route
#           passes it only when that comment's author is OWNER or MEMBER (CTO R7), else an empty line
#   <H>     the PR head commit
#
# The evidence head comes ONLY from <line>, never from a separate argument: an agent-typed head could
# launder unreviewed commits. The line must pass the arm check's own conditions.
#
# Output: the LAST stdout line is the verdict.
#   ARCHIVE_COMMIT_PURE=1 commit=<sha> renames=<N> rewrites=<M>     rc 0
#   ARCHIVE_COMMIT_PURE=0 commit=<sha|-> reason=<token>             rc 1, or rc 2 for an input/git error
# rc 1 tokens: not-one-commit not-archive-path not-rename mode content-change referenced-path
#              no-archive no-perl
# rc 2 tokens: usage bad-evidence not-ancestor git-error
#
# Gates, in order, each fail-closed on anything it cannot measure:
#   1. evidence line: `^Review-Evidence: head=<40 hex>[; ]` (a short head can name a prefix-colliding commit when
#      the reviewed one is absent locally or a ref shadows it, and this route would post it back as a full head),
#      `; coverage=full[; ]` and
#      `; unresolved-P1-P2=0([; ]|$)`; `coverage=` and `unresolved-P1-P2=` each exactly once, as the arm
#      check counts them (bad-evidence)
#   2. ancestry: the evidence head is an ancestor of H (not-ancestor)
#   3. count: `git rev-list --first-parent --no-merges EV..H` lists exactly one commit C
#      (not-one-commit). A later main-sync merge passes, exactly as the arm check passes it ("Not
#      covered": a merge and its conflict resolution are unchecked).
#   4. entry census over every `git diff-tree -r -z --no-renames --raw C^ C` entry: modes regular and
#      equal across a pair (mode); paths safe and inside the archive mapping (not-archive-path);
#      every A paired with its D, and no file left behind in a moved directory (not-rename); at least
#      one pair (no-archive)
#   5. content: each pair's post-image is its pre-image, or archive-kb's own link rewrite of it
#      (content-change; no-perl when perl is absent)
#   6. reference census: no moved file or directory is named by its `<kind>/<name>` tail (which every
#      `knowledge-base/project/`-relative spelling contains) in tree C outside knowledge-base/**/*.md,
#      bounded so `<name>-other` is not a hit, nor any symlink in tree C whose target names one
#      (referenced-path). Not covered: a path built at runtime, a glob, or a moved script's own relative reads.
#
# Archive mapping (archive-kb.sh archive_artifact), one shared <TS> matching ^[0-9]{8}-[0-9]{6}$:
#   lone file  knowledge-base/project/<kind>/<name>       -> <kind>/archive/<TS>-<name>
#   moved dir  knowledge-base/project/<kind>/<dir>/<rel>  -> <kind>/archive/<TS>-<dir>/<rel>
#   <kind> in {plans, specs, brainstorms}. Pairing is by this mapping, never by -M similarity (a
#   heavily linked plan can fall below the rename threshold).

set -uo pipefail
export LC_ALL=C
# A local refs/replace entry would make every read below see substituted objects.
export GIT_NO_REPLACE_OBJECTS=1

COMMIT="-"

# verdict <rc> <reason>: print the final line and exit.
verdict() {
  printf 'ARCHIVE_COMMIT_PURE=0 commit=%s reason=%s\n' "$COMMIT" "$2"
  exit "$1"
}

# `mapfile -d` needs bash 4.4; without it the census would die with no verdict line (macOS /bin/bash is 3.2).
(( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )) || verdict 2 git-error

readonly SCRIPT_NAME="archive-commit-check.sh"

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} --evidence-line <line> <H>

Decides whether the only first-parent non-merge commit between the Review-Evidence head named in
<line> and the PR head <H> is a pure archive-kb move of knowledge-base artifacts.

Last stdout line:
  ARCHIVE_COMMIT_PURE=1 commit=<sha> renames=<N> rewrites=<M>   (rc 0)
  ARCHIVE_COMMIT_PURE=0 commit=<sha|-> reason=<token>           (rc 1 or 2)

rc 1 reasons:
  not-one-commit    EV..H does not list exactly one first-parent non-merge commit
  not-archive-path  a path outside the archive mapping, an unsafe path, or a non-A/D entry
  not-rename        an archived file with no matching source deletion, or a deletion with no move
  mode              a non-regular mode (symlink, submodule) or a mode change across a move
  content-change    a moved file's bytes differ from the source and from archive-kb's link rewrite
  referenced-path   code (anything outside knowledge-base/**/*.md) names a moved path
  no-archive        the commit moves nothing
  no-perl           perl is absent, so the link rewrite cannot be measured
rc 2 reasons:
  usage             bad arguments
  bad-evidence      the line would not pass the arm check (coverage=full, unresolved-P1-P2=0)
  not-ancestor      the evidence head is not an ancestor of H
  git-error         a git read failed, a commit is missing locally, or bash is older than 4.4
EOF
}

# --- Arguments ---

LINE=""; HAVE_LINE=0; H_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --evidence-line)
      [[ $# -ge 2 ]] || { usage >&2; verdict 2 usage; }
      LINE="$2"; HAVE_LINE=1; shift 2 ;;
    -*) usage >&2; verdict 2 usage ;;
    *)
      [[ -z "$H_ARG" ]] || { usage >&2; verdict 2 usage; }
      H_ARG="$1"; shift ;;
  esac
done
[[ "$HAVE_LINE" == 1 && -n "$H_ARG" ]] || { usage >&2; verdict 2 usage; }

# --- Gate 1: the evidence line, under the arm check's own conditions ---

count_of() { # count_of <haystack> <needle>
  local s="$1" n="$2" t
  t="${s//"$n"/}"
  printf '%s' $(( (${#s} - ${#t}) / ${#n} ))
}

# A CRLF comment body: the arm check's jq split keeps the trailing CR, so the field conditions read RAW (a CR after a
# final `unresolved-P1-P2=0` fails `([; ]|$)` there too); only the embedded-byte check reads the stripped LINE.
RAW="$LINE"; LINE="${LINE%$'\r'}"
case "$LINE" in *$'\n'*|*$'\r'*) verdict 2 bad-evidence ;; esac
re_head='^Review-Evidence: head=([0-9a-f]{40})[; ]'
re_cov='; coverage=full[; ]'
re_p12='; unresolved-P1-P2=0([; ]|$)'
[[ "$LINE" =~ $re_head ]] || verdict 2 bad-evidence
EV_ARG="${BASH_REMATCH[1]}"
[[ "$RAW" =~ $re_cov && "$RAW" =~ $re_p12 ]] || verdict 2 bad-evidence
[[ "$(count_of "$LINE" 'coverage=')" == 1 && "$(count_of "$LINE" 'unresolved-P1-P2=')" == 1 ]] \
  || verdict 2 bad-evidence

# --- Gate 2: ancestry ---

EV="$(git rev-parse --verify --quiet "${EV_ARG}^{commit}")" || verdict 2 git-error
# A full head resolves to itself: anything else is a ref or object substitution.
[[ "$EV" == "$EV_ARG" ]] || verdict 2 bad-evidence
H="$(git rev-parse --verify --quiet "${H_ARG}^{commit}")" || verdict 2 git-error
git merge-base --is-ancestor "$EV" "$H"
case $? in
  0) : ;;
  1) verdict 2 not-ancestor ;;
  *) verdict 2 git-error ;;
esac

# --- Gate 3: exactly one first-parent non-merge commit ---

RANGE="$(git rev-list --first-parent --no-merges "$EV..$H")" || verdict 2 git-error
[[ -n "$RANGE" && "$RANGE" != *$'\n'* ]] || verdict 1 not-one-commit
COMMIT="$RANGE"
# A root commit has no C^: rc 2. `--no-merges` already excludes a second parent.
P="$(git rev-parse --verify --quiet "${COMMIT}^1^{commit}")" || verdict 2 git-error

# --- Gate 4: entry census ---

# The rc rides in as the last NUL-terminated element, so no temp file is needed.
mapfile -d '' -t ENT < <(git diff-tree -r -z --no-renames --no-abbrev --no-ext-diff --ignore-submodules=none --raw "$P" "$COMMIT"; printf 'rc=%s\0' "$?")
[[ "${ENT[${#ENT[@]}-1]}" == "rc=0" ]] || verdict 2 git-error
unset 'ENT[${#ENT[@]}-1]'
(( ${#ENT[@]} % 2 == 0 )) || verdict 2 git-error

declare -a ST=() PA=() SM=() DM=() SS=() DS=()
re_raw='^:([0-7]{6}) ([0-7]{6}) ([0-9a-f]{40,64}) ([0-9a-f]{40,64}) ([A-Z])[0-9]*$'
for (( i = 0; i < ${#ENT[@]}; i += 2 )); do
  [[ "${ENT[i]}" =~ $re_raw ]] || verdict 2 git-error
  SM+=("${BASH_REMATCH[1]}"); DM+=("${BASH_REMATCH[2]}")
  SS+=("${BASH_REMATCH[3]}"); DS+=("${BASH_REMATCH[4]}")
  ST+=("${BASH_REMATCH[5]}"); PA+=("${ENT[i+1]}")
done
N_ENT=${#ST[@]}

# 4a. Modes: every entry regular (or absent on its A/D side).
for (( i = 0; i < N_ENT; i++ )); do
  for m in "${SM[i]}" "${DM[i]}"; do
    case "$m" in 000000|100644|100755) ;; *) verdict 1 mode ;; esac
  done
done

# 4b. Path shape: no empty, `.` or `..` component, no non-printable byte.
for (( i = 0; i < N_ENT; i++ )); do
  p="${PA[i]}"
  [[ -n "$p" && "$p" != *[![:print:]]* ]] || verdict 1 not-archive-path
  IFS=/ read -r -a comps <<<"$p"
  [[ "$p" != /* && "$p" != */ && "$p" != *//* ]] || verdict 1 not-archive-path
  for c in "${comps[@]}"; do
    [[ -n "$c" && "$c" != "." && "$c" != ".." ]] || verdict 1 not-archive-path
  done
done

# 4c. Classification against the archive mapping, one shared timestamp.
re_kb='^knowledge-base/project/(plans|specs|brainstorms)/(.+)$'
re_arch='^knowledge-base/project/(plans|specs|brainstorms)/archive/([0-9]{8}-[0-9]{6})-([^/]+)(/(.+))?$'
TS=""
declare -A DEL=()       # old path -> entry index
declare -a A_IDX=() A_SRC=() A_REL=()
declare -A TAILS=()   # <kind>/<name> per moved file or dir: a moved dir is one key, not one per file
declare -A MDIRS=()   # source directory of each moved dir
for (( i = 0; i < N_ENT; i++ )); do
  p="${PA[i]}"
  case "${ST[i]}" in
    D)
      [[ "$p" =~ $re_kb ]] || verdict 1 not-archive-path
      rest="${BASH_REMATCH[2]}"
      # Already archived (`<kind>/archive/...`): never archive-kb's move. A moved spec dir may hold its own archive/.
      [[ "$rest" != archive/* ]] || verdict 1 not-archive-path
      DEL["$p"]=$i ;;
    A)
      [[ "$p" =~ $re_arch ]] || verdict 1 not-archive-path
      kind="${BASH_REMATCH[1]}"; ts="${BASH_REMATCH[2]}"; name="${BASH_REMATCH[3]}"; rel="${BASH_REMATCH[5]}"
      [[ -z "$TS" || "$TS" == "$ts" ]] || verdict 1 not-archive-path
      TS="$ts"
      A_IDX+=("$i"); A_REL+=("$rel"); TAILS["$kind/$name"]=1
      if [[ -n "$rel" ]]; then
        A_SRC+=("knowledge-base/project/$kind/$name/$rel"); MDIRS["knowledge-base/project/$kind/$name"]=1
      else
        A_SRC+=("knowledge-base/project/$kind/$name")
      fi ;;
    *) verdict 1 not-archive-path ;;
  esac
done

# 4d. Pairing: every A claims exactly its mapped D; every D is claimed.
declare -A CLAIMED=()
for (( k = 0; k < ${#A_IDX[@]}; k++ )); do
  src="${A_SRC[k]}"
  [[ -n "${DEL[$src]+x}" && -z "${CLAIMED[$src]+x}" ]] || verdict 1 not-rename
  CLAIMED["$src"]=1
done
for p in "${!DEL[@]}"; do
  [[ -n "${CLAIMED[$p]+x}" ]] || verdict 1 not-rename
done
# archive-kb.sh moves a spec directory whole: a source directory still present in tree C is a partial move.
for p in "${!MDIRS[@]}"; do
  git rev-parse --verify --quiet "$COMMIT:$p" >/dev/null && verdict 1 not-rename
done

# 4e. A pair keeps its mode.
for (( k = 0; k < ${#A_IDX[@]}; k++ )); do
  a="${A_IDX[k]}"; d="${DEL[${A_SRC[k]}]}"
  [[ "${SM[d]}" == "${DM[a]}" ]] || verdict 1 mode
done

# 4f. At least one pair.
(( ${#A_IDX[@]} >= 1 )) || verdict 1 no-archive

# --- Gate 5: content ---

command -v perl >/dev/null 2>&1 || verdict 1 no-perl

# transformed_sha <blob> <rel>: the blob id of archive-kb's rewrite of <blob>.
# COPY of archive-kb.sh::rewrite_relative_links — row A17 pins byte-equality
# (plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh). Edit both or neither.
transformed_sha() {
  local blob="$1" rel="$2" depth
  if [[ -z "$rel" ]]; then
    git cat-file blob "$blob" \
      | perl -pe 's{(\]\()(?![a-zA-Z][a-zA-Z0-9+.-]*:|#|/|<|\)|\s)(?:\./)?}{$1../}g' \
      | git hash-object --stdin
  else
    depth="${rel//[!\/]/}"; depth="${#depth}"
    git cat-file blob "$blob" \
      | perl -pe 'BEGIN{$d=shift} s{(\]\()((?:\.\./)+)}{(length($2)/3 > $d) ? "$1../$2" : "$1$2"}ge' "$depth" \
      | git hash-object --stdin
  fi
}

REWRITES=0
for (( k = 0; k < ${#A_IDX[@]}; k++ )); do
  a="${A_IDX[k]}"; d="${DEL[${A_SRC[k]}]}"
  pre="${SS[d]}"; post="${DS[a]}"
  [[ "$pre" == "$post" ]] && continue
  [[ "${PA[a]}" == *.md ]] || verdict 1 content-change
  want="$(transformed_sha "$pre" "${A_REL[k]}")" || verdict 2 git-error
  [[ "$want" == "$post" ]] || verdict 1 content-change
  REWRITES=$((REWRITES + 1))
done

# --- Gate 6: reference census (CTO G8) ---

# One pattern per moved file or directory: its `<kind>/<name>` tail, regex-escaped, with no path
# character on either side (a sibling `<name>-other` or `old<kind>/` is not a hit; `/` before it is).
# A fixed-string pass picks the candidate files first: a bounded -E pattern defeats git grep's literal
# fast path, and on the whole tree it cost ~15x the -F scan per pattern (fix-round 1, perf seat).
FIX=() PATS=()
for t in "${!TAILS[@]}"; do
  FIX+=(-e "$t")
  t="$(sed 's/[][\\.*^$+?(){}|]/\\&/g' <<<"$t")"
  PATS+=(-e "(^|[^A-Za-z0-9._-])${t}([^A-Za-z0-9._-]|\$)")
done
# --no-color: under color.ui=always git colours -l names even into a pipe, and an escaped name would match no path,
# silently passing the census (fix-round 2, code-quality seat). Any name not shaped `<C>:path` is a git-error.
mapfile -d '' -t CAND < <(git grep -l -z --full-name --no-color -F "${FIX[@]}" "$COMMIT" -- ':/' ':(top,exclude,glob)knowledge-base/**/*.md'; printf 'rc=%s\0' "$?")
case "${CAND[${#CAND[@]}-1]}" in
  rc=0|rc=1) unset 'CAND[${#CAND[@]}-1]' ;;
  *) verdict 2 git-error ;;
esac
if (( ${#CAND[@]} )); then
  for c in "${CAND[@]}"; do [[ "$c" == "$COMMIT":?* ]] || verdict 2 git-error; done
  CAND=("${CAND[@]#"$COMMIT":}")
  git grep -q -E "${PATS[@]}" "$COMMIT" -- "${CAND[@]/#/:(top,literal)}"
  case $? in
    0) verdict 1 referenced-path ;;
    1) : ;;
    *) verdict 2 git-error ;;
  esac
fi
# git grep never reads a symlink's target, so check every tracked symlink in tree C against the same patterns.
mapfile -d '' -t LNK < <(git ls-tree -r -z --full-tree "$COMMIT"; printf 'rc=%s\0' "$?")
[[ "${LNK[${#LNK[@]}-1]}" == "rc=0" ]] || verdict 2 git-error
unset 'LNK[${#LNK[@]}-1]'
for e in "${LNK[@]}"; do
  [[ "$e" == "120000 blob "* ]] || continue
  o="${e#120000 blob }"; o="${o%%$'\t'*}"
  tgt="$(git cat-file blob "$o")" || verdict 2 git-error
  grep -qE "${PATS[@]}" <<<"$tgt"
  case $? in
    0) verdict 1 referenced-path ;;
    1) : ;;
    *) verdict 2 git-error ;;
  esac
done

printf 'ARCHIVE_COMMIT_PURE=1 commit=%s renames=%s rewrites=%s\n' "$COMMIT" "${#A_IDX[@]}" "$REWRITES"
exit 0
