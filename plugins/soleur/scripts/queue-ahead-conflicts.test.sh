#!/usr/bin/env bash
# Unit suite for plugins/soleur/scripts/queue-ahead-conflicts.sh: synthesized git repositories and a stub `gh`.
#
# Every row compares the WHOLE stdout and the exit code, so an extra or a missing line is a failure. The stub `gh` holds raw API JSON and
# runs the script's own --jq expression through the real `jq`; it refuses any other argv and logs the refusal, and every row wants an
# empty refusal log. The rows named G<n> are the rows of Guard 1 in the plan (the mutation each one must catch).
# shellcheck disable=SC2016,SC2319  # literal $ in single-quoted fixtures; `[[ … ]]; chk $?` passes the condition's own status on purpose
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test/lib/git-fixture-env.sh
source "$DIR/../test/lib/git-fixture-env.sh"
SUT="$DIR/queue-ahead-conflicts.sh"
[[ -r "$SUT" ]] || { printf 'FATAL: SUT not found at %s\n' "$SUT" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { printf 'FATAL: the stub gh needs jq\n' >&2; exit 1; }

CASES_RUN=0; passes=0; fails=0; FAILED=()
pass() { passes=$((passes + 1)); printf '  [ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); printf '  [FAIL] %s\n' "$1" >&2; [[ -n "${2:-}" ]] && printf '        %s\n' "$2" >&2; return 0; }
chk() { CASES_RUN=$((CASES_RUN + 1)); if [[ "${1:-1}" -eq 0 ]]; then pass "$2"; else fail "$2" "${3:-}"; fi; }

# INSTRUMENT SELF-TEST (ADR-193): each helper must move its own counter, or every assertion below is decorative. Reported with printf and
# exit 1, never through the helpers it checks.
pass "selftest" >/dev/null; fail "selftest" >/dev/null 2>&1
[[ "$passes" -eq 1 && "$fails" -eq 1 && "${#FAILED[@]}" -eq 1 ]] || { printf '[FATAL] pass()/fail() do not move their own counters\n' >&2; exit 1; }
chk 0 "selftest" >/dev/null; chk 1 "selftest" >/dev/null 2>&1
[[ "$passes" -eq 2 && "$fails" -eq 2 && "$CASES_RUN" -eq 2 ]] || { printf '[FATAL] chk() does not route by its status\n' >&2; exit 1; }
CASES_RUN=0; passes=0; fails=0; FAILED=()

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
ROOT="$(mktemp -d)"; assert_fixture_dir "$ROOT"
trap 'rm -rf "$ROOT"' EXIT
git_fixture_env "$ROOT" || exit 2

# ── the stub gh ──
mkdir -p "$ROOT/bin"
cat > "$ROOT/bin/gh" <<'EOF'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")/.." && pwd)"
refuse() { printf '%s\n' "$*" >> "$d/refused"; exit 64; }
[[ -z "${GH_REPO:-}" ]] || refuse "GH_REPO=$GH_REPO"
[[ $# -eq 12 && "$1 $2" == "api graphql" && "$3 $4" == "-F owner={owner}" && "$5 $6" == "-F name={repo}" \
   && "$7" == -F && "$8" == "number=$(cat "$d/pr")" && "$9" == -f && "${10}" == query=* && "${11}" == --jq ]] || refuse argv "$@"
for field in baseRefName headRefOid 'isCrossRepository mergeQueueEntry{position}' 'entries(first:100)' totalCount 'pageInfo{hasNextPage}' \
    'nodes{position estimatedTimeToMerge pullRequest{number headRefOid isCrossRepository}}'; do
  [[ "${10}" == *"$field"* ]] || refuse "query without $field" "$@"
done
# A failing read prints a complete, clean-looking answer first: only its exit code says that it failed.
jq -r "${12}" < "$d/api.json" || refuse jq "$@"
exit "$(cat "$d/ghrc")"
EOF
chmod +x "$ROOT/bin/gh"

# api <own-oid> <own-position|null> [<number>:<position>:<oid>:<eta|null>[:<isCrossRepository|absent>]...]; STATE, BASE, TOTAL, NEXT, QUEUE, OWN_CROSS override one field.
STATE=OPEN; BASE=main; TOTAL=""; NEXT=false; QUEUE=yes; OWN_CROSS=false
api() {
  local own="$1" pos="$2" nodes="" n p o e xr entry=null queue=null own_xr_json=""; shift 2
  local count=$#
  for n in "$@"; do
    xr=""
    IFS=: read -r n p o e xr <<<"$n"
    [[ -n "$xr" ]] || xr="false"
    if [[ "$xr" == "absent" ]]; then
      nodes="$nodes${nodes:+,}{\"position\":$p,\"state\":\"QUEUED\",\"estimatedTimeToMerge\":$e,\"pullRequest\":{\"number\":$n,\"headRefOid\":\"$o\"}}"
    else
      nodes="$nodes${nodes:+,}{\"position\":$p,\"state\":\"QUEUED\",\"estimatedTimeToMerge\":$e,\"pullRequest\":{\"number\":$n,\"headRefOid\":\"$o\",\"isCrossRepository\":$xr}}"
    fi
  done
  [[ "$pos" == null ]] || entry="{\"position\":$pos}"
  [[ "$QUEUE" == no ]] || queue="{\"entries\":{\"totalCount\":${TOTAL:-$count},\"pageInfo\":{\"hasNextPage\":$NEXT},\"nodes\":[$nodes]}}"
  [[ "$OWN_CROSS" == absent ]] || own_xr_json=",\"isCrossRepository\":$OWN_CROSS"
  assert_fixture_dir "$ROOT"
  printf '{"data":{"repository":{"pullRequest":{"state":"%s","baseRefName":"%s","headRefOid":"%s"%s,"mergeQueueEntry":%s,"mergeQueue":%s}}}}\n' \
    "$STATE" "$BASE" "$own" "$own_xr_json" "$entry" "$queue" > "$ROOT/api.json"
  STATE=OPEN; BASE=main; TOTAL=""; NEXT=false; QUEUE=yes; OWN_CROSS=false
}

# ── the synthesized history ──
# main is M0 - M1 - M2 (M2 changes c.txt). Every PR head is pushed as refs/pull/<n>/head to a bare origin and to nothing else.
ORIGIN="$ROOT/origin.git"; W="$ROOT/work"
git init -q --bare -b main "$ORIGIN"
git init -q -b main "$W"
g() { git -C "$W" "$@"; }
put() { local f="$1"; shift; assert_fixture_dir "$W"; mkdir -p "$(dirname "$W/$f")"; printf '%s\n' "$@" > "$W/$f"; g add -A; }
commit() { g commit -q -m "$1" && g rev-parse HEAD; }
at() { g checkout -q --detach "$1"; }
pull() { g push -q "$ORIGIN" "+$2:refs/pull/$1/head"; }
put a.txt one two three; put b.txt one two three; put c.txt one two three
put dir/f1 f1 1 1 1; put dir/f2 f2 2 2 2; put dir/f3 f3 3 3 3; put dir/f4 f4 4 4 4
put apps/web-platform/.keep keep
M0="$(commit M0)"
put m.txt m1; M1="$(commit M1)"
put c.txt one main three; M2="$(commit M2)"
g push -q "$ORIGIN" main

at "$M0"; put a.txt one own three; P10="$(commit own)"; pull 10 "$P10"
at "$M0"; put a.txt one other three; E11="$(commit conflicts-with-own)"; pull 11 "$E11"
at "$M0"; put b.txt one twelve three; E12="$(commit clean-with-own)"; pull 12 "$E12"
at "$M0"; put n.txt n; E13="$(commit clean-too)"; pull 13 "$E13"
# stacked: both heads contain S, which is not on main
at "$M0"; put s.txt s; S="$(commit S)"
put s1.txt x; P20="$(commit stacked-own)"; pull 20 "$P20"
at "$S"; put s2.txt y; E21="$(commit stacked-entry)"; pull 21 "$E21"
# two merge bases: M1 (on main) and O (not on main)
# O is dated before M1, so a plain `git merge-base` prints M1 only and hides O: that is what --all is for.
at "$M0"; put o.txt o; O="$(GIT_COMMITTER_DATE="2001-01-01T00:00:00Z" commit O)"
at "$M1"; g merge -q --no-ff -m m22 "$O"; put t22.txt x; P22="$(commit two-bases-own)"; pull 22 "$P22"
at "$M1"; g merge -q --no-ff -m m23 "$O"; put t23.txt y; E23="$(commit two-bases-entry)"; pull 23 "$E23"
# a directory-rename split: git reports a conflict and names no file
at "$M0"; assert_fixture_dir "$W"; mkdir -p "$W/left" "$W/right"
g mv dir/f1 left/f1; g mv dir/f2 left/f2; g mv dir/f3 right/f3; g mv dir/f4 right/f4
E24="$(commit split)"; pull 24 "$E24"
at "$M0"; put dir/new new; P25="$(commit adds-to-split-dir)"; pull 25 "$P25"
# two files in conflict, one with a newline, an ESC and a non-ASCII letter in its name
WEIRD=$'we\nird\033[31m\303\251'
at "$M0"; put "$WEIRD" left; put a.txt one w1 three; P26="$(commit weird-own)"; pull 26 "$P26"
at "$M0"; put "$WEIRD" right; put a.txt one w2 three; E27="$(commit weird-entry)"; pull 27 "$E27"
g checkout -q --orphan alone; g rm -rfq .; put z.txt z; E31="$(commit unrelated)"; pull 31 "$E31"
# a release branch off main; main's M2 is what the PR 40 and the entry 41 are stacked on when the base is rel/1
g push -q "$ORIGIN" "$M0:refs/heads/rel/1"
at "$M2"; put r40.txt x; P40="$(commit on-main-own)"; pull 40 "$P40"
at "$M2"; put r41.txt y; E41="$(commit on-main-entry)"; pull 41 "$E41"
# own PR 42 conflicts with main (c.txt); entry 43 only contains main's change and touches another file
at "$M1"; put c.txt one own three; P42="$(commit conflicts-with-main)"; pull 42 "$P42"
at "$M2"; put r43.txt y; E43="$(commit only-contains-main)"; pull 43 "$E43"
# one file renamed two ways: a conflict only while rename detection is on
at "$M0"; g mv b.txt b-own.txt; P44="$(commit renamed-one-way)"; pull 44 "$P44"
at "$M0"; g mv b.txt b-entry.txt; E45="$(commit renamed-another-way)"; pull 45 "$E45"
# the base branch says that dir2/lock cannot be merged; both sides change different lines of it
at "$M0"; put dir2/lock 1 2 3 4 5 6 7 8 9; put .gitattributes 'lock -merge' 'a.txt -merge merge=union' '[attr]binary merge=union' 'a.txt binary' 'b.txt -merge' 'b.txt merge'; NM="$(commit no-merge)"
g push -q "$ORIGIN" "$NM:refs/heads/rel/nm"
put dir2/lock own 2 3 4 5 6 7 8 9; P46="$(commit lock-own)"; pull 46 "$P46"
at "$NM"; put dir2/lock 1 2 3 4 5 6 7 8 entry; E47="$(commit lock-entry)"; pull 47 "$E47"
# two PRs made on the tip of main that conflict: in a depth 1 clone their merge base is the cut commit itself
at "$M2"; put a.txt own on tip; P48="$(commit tip-own)"; pull 48 "$P48"
at "$M2"; put a.txt entry on tip; E49="$(commit tip-entry)"; pull 49 "$E49"
# the base branch alone says that dir2/bin is binary: both heads fork before that line exists
at "$M0"; put dir2/bin 1 2 3 4 5 6 7 8 9; S0="$(commit before-the-attribute)"; put .gitattributes 'bin binary'; NB="$(commit marks-binary)"
put .gitattributes 'bin merge=binary'; ND="$(commit names-the-binary-driver)"
put .gitattributes 'bin merge=binary merge=binary'; N2="$(commit names-it-twice)"
at "$S0"; put .gitattributes 'bin -merge' 'bin merge'; NT="$(commit takes-it-back)"
g push -q "$ORIGIN" "$NB:refs/heads/rel/nb" "$ND:refs/heads/rel/nd" "$N2:refs/heads/rel/n2" "$NT:refs/heads/rel/nt"
at "$S0"; put dir2/bin own 2 3 4 5 6 7 8 9; P50="$(commit bin-own)"; pull 50 "$P50"
at "$S0"; put dir2/bin 1 2 3 4 5 6 7 8 entry; E51="$(commit bin-entry)"; pull 51 "$E51"
# main moved past F0, the entry builds on that, and PR 52 puts the line back and merges a side branch from F0:
# in a depth 2 clone the real merge base F1 is cut off on the PR's side and F0 looks like the merge base
at "$M0"; put dir3/f 1 2 3 4 5; F0="$(commit before-the-change)"; put dir3/f 1 2 main 4 5; F1="$(commit main-changes-the-line)"
at "$F0"; put side.txt s; SIDE="$(commit side-branch)"
at "$F1"; put dir3/f 1 2 entry 4 5; E53="$(commit entry-changes-it-again)"; pull 53 "$E53"
at "$F1"; put p52.txt x; put dir3/f 1 2 3 4 5; commit puts-it-back >/dev/null
put p52.txt y; commit above-it >/dev/null; g merge -q --no-ff -m merges-the-side "$SIDE"; P52="$(g rev-parse HEAD)"; pull 52 "$P52"
g push -q "$ORIGIN" "$F1:refs/heads/rel/f" "$P52:refs/heads/own-52"
# the real merge base G1 is cut off on the side of PR 54, which merged the base branch; G0 looks like the merge base through its fork
at "$M0"; put dir4/f 1 2 3 4 5; G0="$(commit g0)"; put dir4/f 1 2 main 4 5; G1="$(commit g1)"
put g2.txt x; commit g2 >/dev/null; put g3.txt x; G3="$(commit g3)"; put g4.txt x; G4="$(commit g4)"
at "$G0"; put p54.txt x; commit own-54 >/dev/null; g merge -q --no-ff -m merges-the-base "$G4"; P54="$(g rev-parse HEAD)"; pull 54 "$P54"
at "$G1"; put dir4/f 1 2 entry 4 5; E55="$(commit entry-55)"; pull 55 "$E55"
g push -q "$ORIGIN" "$G3:refs/heads/old-g" "$G4:refs/heads/rel/g"
# two merge bases are visible, H1 and HB; H1 is below HB, but only through the cut below H3
at "$M0"; put dir5/f 1 2 3 4 5; H0="$(commit h0)"; put dir5/f 1 2 main 4 5; H1="$(commit h1)"
put h2.txt x; commit h2 >/dev/null; put dir5/f 1 2 3 4 5; H3="$(commit h3-puts-it-back)"
at "$H0"; put ha.txt x; HA="$(commit side-from-h0)"; at "$H1"; put hc.txt x; HC="$(commit side-from-h1)"
at "$H3"; g merge -q --no-ff -m hb "$HA"; HB="$(g rev-parse HEAD)"; g merge -q --no-ff -m hm "$HC"; HM="$(g rev-parse HEAD)"
at "$H1"; put p56.txt x; commit own-56 >/dev/null; g merge -q --no-ff -m m56 "$HB"; put dir5/f 1 2 main 4 5; P56="$(commit own-56-line)"; pull 56 "$P56"
at "$H1"; put e57.txt x; commit entry-57 >/dev/null; g merge -q --no-ff -m m57 "$HB"; put dir5/f 1 2 entry 4 5; E57="$(commit entry-57-line)"; pull 57 "$E57"
g push -q "$ORIGIN" "$H3:refs/heads/old-h" "$HM:refs/heads/rel/h"
# the base branch moved: the entry 59 now conflicts with it, and the PR 58, which is up to date with the base, never touched that file
at "$M0"; put dir6/f 1 2 3 4 5; I0="$(commit i0)"; put dir6/f 1 2 main 4 5; I1="$(commit i1)"
put p58.txt x; P58="$(commit own-58)"; pull 58 "$P58"; at "$I0"; put dir6/f 1 2 entry 4 5; E59="$(commit entry-59)"; pull 59 "$E59"
at "$I0"; put dir6/f 1 2 own 4 5; P60="$(commit own-60)"; pull 60 "$P60"
# the entry 62 renames the file that the PR 61 changes: the conflict carries the new name, which the PR does not know
at "$I0"; put dir6/f 1 2 own 4 5; P61="$(commit own-61)"; pull 61 "$P61"
at "$I0"; g mv dir6/f dir6/new; put dir6/new 1 2 entry 4 5; E62="$(commit entry-62-renames)"; pull 62 "$E62"
g push -q "$ORIGIN" "$I0:refs/heads/rel/i0" "$I1:refs/heads/rel/i1"
git -C "$ORIGIN" config uploadpack.allowFilter true
GONE=0123456789abcdef0123456789abcdef01234567   # no such object anywhere
# candidates for --head: they exist in the clone only, never on origin
at "$P10"; put e.txt e; C_OK="$(commit fix-clean)"
at "$P10"; put b.txt one fix three; C_B="$(commit fix-touching-b)"
at "$P10"; put c.txt one fix three; C_C="$(commit fix-touching-c)"
at "$P10"; g merge -q --no-ff -m merges-the-entry "$E12"; C_ST="$(g rev-parse HEAD)"
at "$M1"; put e.txt e; C_OFF="$(commit not-on-top-of-own)"
# cumulative 3-way combined conflict: E70 and E71 are each clean with P10 (which touches a.txt), but conflict with each other on combo.txt
at "$M0"; put combo.txt one from-70 three; E70="$(commit combo-70)"; pull 70 "$E70"
at "$M0"; put combo.txt one from-71 three; E71="$(commit combo-71)"; pull 71 "$E71"

# ── the runner ──
ROWN=0
clone() {  # a fresh clone of main per row: the PR heads are on the remote only
  ROWN=$((ROWN + 1)); C="$ROOT/clone$ROWN"
  git clone -q --no-local "$ORIGIN" "$C"   # --no-local: a plain local clone would link every object, the PR heads included
}
cand() { git -C "$C" fetch -q --no-tags --no-write-fetch-head "$W" "$1"; }   # the unpushed fix is a local object of the clone
ENVV=()
# row <label> <pr> <want-rc> <want-stdout> [extra args...]: runs the script in the current clone
row() {
  local label="$1" pr="$2" wrc="$3" want="$4" tmp="$ROOT/tmp$ROWN" rc=0 out; shift 4
  assert_fixture_dir "$ROOT"
  mkdir -p "$tmp"; rm -f "$ROOT/refused"; printf '%s' "$pr" > "$ROOT/pr"; [[ -f "$ROOT/ghrc" ]] || printf 0 > "$ROOT/ghrc"
  out="$(cd "$C" && env PATH="$ROOT/bin:$PATH" TMPDIR="$tmp" "${ENVV[@]}" bash "$SUT" "$pr" "$@" 2>"$ROOT/err" </dev/null)" || rc=$?
  [[ "$out" == "$want" ]]; chk $? "$label: stdout" "want=[$want] got=[$out]"
  [[ "$rc" -eq "$wrc" ]]; chk $? "$label: exit $wrc" "rc=$rc"
  [[ ! -e "$ROOT/refused" && ! -s "$ROOT/err" && -z "$(ls -A "$tmp")" ]]
  chk $? "$label: no refused gh call, no stderr, no temp file" "refused=[$(cat "$ROOT/refused" 2>/dev/null)] stderr=[$(cat "$ROOT/err")]"
  rm -f "$ROOT/ghrc"; ENVV=()
}
Q="queue-ahead:"

# ── fixture controls: a row whose fixture does not have the shape it claims proves nothing ──
g merge-tree --write-tree "$P20" "$E21" >/dev/null; chk $? "CONTROL the stacked pair merges cleanly" ""
g merge-tree --write-tree "$P22" "$E23" >/dev/null; chk $? "CONTROL the two-base pair merges cleanly" ""
[[ "$(g merge-base --all "$P22" "$E23" | sort)" == "$(printf '%s\n' "$M1" "$O" | sort)" ]]; chk $? "CONTROL the two-base pair has exactly the bases M1 and O" "$(g merge-base --all "$P22" "$E23")"
[[ "$(g merge-base "$P22" "$E23")" == "$M1" ]]; chk $? "CONTROL without --all git prints M1 only (else flip the date of O)" "$(g merge-base "$P22" "$E23")"
g merge-base --is-ancestor "$M1" "$M2" && ! g merge-base --is-ancestor "$O" "$M2"; chk $? "CONTROL M1 is on main and O is not" ""
_rc=0; _o="$(g merge-tree --write-tree --name-only --no-messages "$P25" "$E24")" || _rc=$?
[[ "$_rc" -eq 1 && "$_o" =~ ^[0-9a-f]{40}$ ]]; chk $? "CONTROL the directory split is rc 1 with a tree and no file name" "rc=$_rc out=[$_o]"
_rc=0; _o="$(g merge-tree --write-tree "$P10" "$GONE" 2>/dev/null)" || _rc=$?
[[ "$_rc" -eq 1 && -z "$_o" ]]; chk $? "CONTROL a missing object is rc 1 with empty output" "rc=$_rc out=[$_o]"

# ── entries ahead ──
clone; api "$P10" null "11:1:$E11:600"
row "conflict, eta given" 10 1 "conflict ahead=#11 eta_min=10 files=a.txt
$Q state=conflict pr=10 listed=2 checked=2"
clone; api "$P10" null "12:1:$E12:601"
! git -C "$C" cat-file -e "$E12" 2>/dev/null; chk $? "CONTROL the entry head is not in the clone before the run" ""
row "G8 clean pair prints only the last line; the head is fetched from the remote" 10 0 "$Q state=clean pr=10 listed=1 checked=1"
clone; api "$P10" null "12:1:$E12:0" "11:2:$E11:601"
row "G3 clean first, conflict second; not queued means every entry counts; eta rounds up" 10 1 "conflict ahead=#11 eta_min=11 files=a.txt
$Q state=conflict pr=10 listed=3 checked=3"
clone; api "$P10" 2 "12:1:$E12:60" "10:2:$P10:120" "11:3:$E11:180"
row "G5 the only conflict is behind a queued PR" 10 0 "$Q state=clean pr=10 listed=1 checked=1"
clone; api "$P10" 3 "11:1:$E11:null" "12:2:$E12:60" "10:3:$P10:120"
row "queued behind a conflict, null estimate" 10 1 "conflict ahead=#11 eta_min=unknown files=a.txt
$Q state=conflict pr=10 listed=3 checked=3"
clone; api "$P10" 1 "10:1:$P10:60" "11:2:$E11:60"
row "first in the queue: nothing is ahead" 10 0 "$Q state=clean pr=10 listed=0 checked=0"
clone; api "$P10" null
row "an empty queue" 10 0 "$Q state=clean pr=10 listed=0 checked=0"
clone; QUEUE=no; api "$P10" null
row "a repository without a merge queue" 10 0 "$Q state=no-queue pr=10 listed=0 checked=0"
clone; api "$P25" null "24:1:$E24:60"
row "a conflict without a file name" 25 1 "conflict ahead=#24 eta_min=1 files=-
$Q state=conflict pr=25 listed=2 checked=2"
clone; api "$P26" null "27:1:$E27:60"
row "two files, one with control characters in its name, stay on one line" 26 1 'conflict ahead=#27 eta_min=1 files=a.txt, "we\nird\033[31m\303\251"
'"$Q state=conflict pr=26 listed=2 checked=2"

clone; api "$P10" 10 "11:9:$E11:60" "10:10:$P10:60"
row "positions compare as numbers: 9 is ahead of 10" 10 1 "conflict ahead=#11 eta_min=1 files=a.txt
$Q state=conflict pr=10 listed=2 checked=2"
clone; api "$P10" 1 "10:1:$P10:60" "11:1:$E11:60"
row "an entry with the PR's own position is compared, not dropped" 10 1 "conflict ahead=#11 eta_min=1 files=a.txt
$Q state=conflict pr=10 listed=2 checked=2"
clone; api "$P42" null "43:1:$E43:60"
row "a PR that conflicts with the base is told so, not only that an entry conflicts" 42 1 "conflict ahead=#43 eta_min=1 files=c.txt
conflict base=main files=c.txt
$Q state=conflict pr=42 listed=2 checked=2"

# ── the caller's git settings do not decide: each of these makes a plain merge-tree in the clone read clean ──
HIT="conflict ahead=#11 eta_min=1 files=a.txt
$Q state=conflict pr=10 listed=2 checked=2"
plain() {  # plain <own> <entry>: the control, the same pair judged with the clone's own settings
  git -C "$C" fetch -q --no-tags --no-write-fetch-head origin "refs/pull/$1/head" "refs/pull/$2/head"
  git -C "$C" merge-tree --write-tree "$3" "$4" >/dev/null 2>&1; chk $? "CONTROL $5: a plain merge-tree reads clean" ""
}
clone; api "$P10" null "11:1:$E11:60"; git -C "$C" config merge.default union; plain 10 11 "$P10" "$E11" "merge.default=union"
row "merge.default=union" 10 1 "$HIT"
clone; api "$P10" null "11:1:$E11:60"; git -C "$C" config merge.mine.driver "touch $ROOT/driver-ran"
mkdir -p "$C/.git/info"; printf 'a.txt merge=mine\n' > "$C/.git/info/attributes"; plain 10 11 "$P10" "$E11" "a local merge driver"; rm -f "$ROOT/driver-ran"
row "a merge driver selected by .git/info/attributes" 10 1 "$HIT"
[[ ! -e "$ROOT/driver-ran" ]]; chk $? "the caller's merge driver was not run" ""
clone; api "$P10" null "11:1:$E11:60"; printf 'a.txt merge=union\n' > "$C/.gitattributes"; plain 10 11 "$P10" "$E11" "merge=union in the working tree"
row "merge=union in the working tree" 10 1 "$HIT"
clone; api "$P44" null "45:1:$E45:60"; git -C "$C" config merge.renames false
row "rename detection switched off" 44 1 "$(git -C "$W" merge-tree --write-tree --name-only --no-messages "$E45" "$P44" | sed 1d | paste -sd, | sed 's/,/, /g; s/^/conflict ahead=#45 eta_min=1 files=/')
$Q state=conflict pr=44 listed=2 checked=2"
clone; api "$P10" null "11:1:$E11:60"; git -C "$C" fetch -q --no-tags --no-write-fetch-head origin refs/pull/11/head refs/pull/13/head; git -C "$C" replace "$E11" "$E13"; plain 10 11 "$P10" "$E11" "a replace ref"
row "a replace ref for the entry head" 10 1 "$HIT"
clone; BASE=rel/nm; api "$P10" null "11:1:$E11:60"
row "merge=union on a -merge line or in a macro of the base branch does not hide a conflict" 10 1 "$HIT"
clone; BASE=rel/nm; api "$P46" null "47:1:$E47:60"
g merge-tree --write-tree "$P46" "$E47" >/dev/null 2>&1; chk $? "CONTROL the lock pair merges cleanly without the attribute" ""
row "a file that the base branch marks -merge conflicts, although its lines do not" 46 1 "conflict ahead=#47 eta_min=1 files=dir2/lock
$Q state=conflict pr=46 listed=2 checked=2"

BINHIT="conflict ahead=#51 eta_min=1 files=dir2/bin
$Q state=conflict pr=50 listed=2 checked=2"
clone; BASE=rel/nb; api "$P50" null "51:1:$E51:60"; row "a file that only the base branch marks binary" 50 1 "$BINHIT"
clone; BASE=rel/nd; api "$P50" null "51:1:$E51:60"; row "a file that the base branch gives the binary driver" 50 1 "$BINHIT"
clone; BASE=rel/n2; api "$P50" null "51:1:$E51:60"; row "the binary driver named twice on one line" 50 1 "$BINHIT"
clone; BASE=rel/nt; api "$P50" null "51:1:$E51:60"; row "a later bare merge line of the base branch takes -merge back" 50 0 "$Q state=clean pr=50 listed=1 checked=1"
clone; git -C "$C" fetch -q --no-tags --no-write-fetch-head origin refs/pull/20/head refs/pull/21/head; git -C "$C" replace --graft "$P20" "$M0"
api "$P20" null "21:1:$E21:60"; row "a graft does not hide that two PRs are stacked" 20 2 "unknown ahead=#21 reason=stacked
$Q state=unknown pr=20 listed=1 checked=0"

# ── kinds of clone ──
clone; git -C "$C" worktree add -q --detach "$ROOT/linked"; C="$ROOT/linked"; api "$P10" null "12:1:$E12:60"
row "a linked worktree" 10 0 "$Q state=clean pr=10 listed=1 checked=1"
partial() { ROWN=$((ROWN + 1)); C="$ROOT/clone$ROWN"; git clone -q --filter=blob:none "file://$ORIGIN" "$C"; }
partial; api "$P10" null "11:1:$E11:60"; row "a partial clone, conflict" 10 1 "$HIT"
partial; api "$P44" null "12:1:$E12:60"; row "a partial clone, both sides touch one file, clean" 44 0 "$Q state=clean pr=44 listed=1 checked=1"
partial; BASE=rel/nb; api "$P50" null "51:1:$E51:60"; row "a partial clone, attributes of the base branch" 50 1 "$BINHIT"

# ── unknown, never clean ──
clone; BASE=rel/1; api "$P40" null "41:1:$E41:60"
row "a pair that is stacked for its own base branch, though not for main" 40 2 "unknown ahead=#41 reason=stacked
$Q state=unknown pr=40 listed=1 checked=0"
shallow() { ROWN=$((ROWN + 1)); C="$ROOT/clone$ROWN"; git clone -q --depth 1 "file://$ORIGIN" "$C"; }
shallow; api "$P10" null "12:1:$E12:60"; row "depth 1, merge base below the cut and not known to be on main" 10 2 "unknown ahead=#12 reason=stacked
$Q state=unknown pr=10 listed=1 checked=0"
shallow; api "$P42" null "12:1:$E12:60"; row "depth 1, a fetched head brought the missing parent in" 42 0 "$Q state=clean pr=42 listed=1 checked=1"
shallow; api "$P10" null "11:1:$E11:60"; row "depth 1, merge base below the cut, conflict" 10 1 "conflict ahead=#11 eta_min=1 files=a.txt
unknown base=main reason=unreadable
$Q state=conflict pr=10 listed=2 checked=1"
shallow; api "$P40" null "41:1:$E41:60"; row "depth 1, heads made on the cut, clean" 40 0 "$Q state=clean pr=40 listed=1 checked=1"
shallow; api "$P48" null "49:1:$E49:60"; row "depth 1, heads made on the cut, conflict" 48 1 "conflict ahead=#49 eta_min=1 files=a.txt
$Q state=conflict pr=48 listed=2 checked=2"
clone; api "$P10" null "30:1:$GONE:60"
row "G1 an entry head that cannot be fetched" 10 2 "unknown ahead=#30 reason=unreadable
$Q state=unknown pr=10 listed=1 checked=0"
clone; api "$P10" null "12:1:$GONE:60"
row "an entry head that moved after the read is not replaced by the new one" 10 2 "unknown ahead=#12 reason=unreadable
$Q state=unknown pr=10 listed=1 checked=0"
clone; api "$P10" null "31:1:$E31:60"
row "unrelated histories" 10 2 "unknown ahead=#31 reason=unreadable
$Q state=unknown pr=10 listed=1 checked=0"
clone; api "$P10" null "12:1:$E12:60" "30:2:$GONE:60"
row "one clean and one unreadable entry" 10 2 "unknown ahead=#30 reason=unreadable
$Q state=unknown pr=10 listed=2 checked=1"
clone; api "$P10" null "30:1:$GONE:60" "11:2:$E11:60"
row "G7 a conflict wins over an unknown, and the unknown is not counted as checked" 10 1 "unknown ahead=#30 reason=unreadable
conflict ahead=#11 eta_min=1 files=a.txt
$Q state=conflict pr=10 listed=3 checked=2"
clone; api "$P20" null "21:1:$E21:60"
row "G6 a stacked pair" 20 2 "unknown ahead=#21 reason=stacked
$Q state=unknown pr=20 listed=1 checked=0"
clone; api "$P22" null "23:1:$E23:60"
row "G6 two merge bases, one of them not on the base branch" 22 2 "unknown ahead=#23 reason=stacked
$Q state=unknown pr=22 listed=1 checked=0"

# ── an entry that conflicts with the base branch itself ──
clone; BASE=rel/i1; api "$P58" null "59:1:$E59:60"; row "an entry that conflicts with the base is not this PR's conflict" 58 0 "blocked ahead=#59
$Q state=clean pr=58 listed=2 checked=2"
clone; BASE=rel/i1; api "$P60" null "59:1:$E59:60"; row "a PR that conflicts with the base as well" 60 1 "blocked ahead=#59
conflict base=rel/i1 files=dir6/f
$Q state=conflict pr=60 listed=2 checked=2"
clone; BASE=rel/i0; api "$P61" null "62:1:$E62:60"; row "an entry that renames the file the PR changes is a conflict" 61 1 "conflict ahead=#62 eta_min=1 files=dir6/new
$Q state=conflict pr=61 listed=2 checked=2"
# ── a cut that hides the nearest merge base ──
clone; BASE=rel/f; api "$P52" null "53:1:$E53:60"; row "the line put back conflicts in a full clone" 52 1 "conflict ahead=#53 eta_min=1 files=dir3/f
$Q state=conflict pr=52 listed=2 checked=2"
ROWN=$((ROWN + 1)); C="$ROOT/clone$ROWN"; git clone -q --depth 2 --branch own-52 "file://$ORIGIN" "$C"
BASE=rel/f; api "$P52" null "53:1:$E53:60"; row "depth 2, the nearest merge base is cut off" 52 2 "unknown ahead=#53 reason=unreadable
$Q state=unknown pr=52 listed=1 checked=0"
deep() { ROWN=$((ROWN + 1)); C="$ROOT/clone$ROWN"; git clone -q --depth 2 --branch own-52 "file://$ORIGIN" "$C"; }
deep; BASE=rel/f; api "$E53" null "52:1:$P52:60"; row "depth 2, the cut is on the side of the entry" 53 2 "unknown ahead=#52 reason=unreadable
$Q state=unknown pr=53 listed=1 checked=0"
mkdir -p "$ROOT/nogrep"; printf '#!/usr/bin/env bash\nexit 2\n' > "$ROOT/nogrep/grep"; chmod +x "$ROOT/nogrep/grep"
deep; BASE=rel/f; api "$P52" null "53:1:$E53:60"; ENVV=(PATH="$ROOT/nogrep:$ROOT/bin:$PATH"); row "depth 2, a search for the cut that fails" 52 2 "unknown ahead=#53 reason=unreadable
$Q state=unknown pr=52 listed=1 checked=0"
cut() { ROWN=$((ROWN + 1)); C="$ROOT/clone$ROWN"; git clone -q --depth 1 --branch "$1" "file://$ORIGIN" "$C"; }
clone; BASE=rel/g; api "$P54" null "55:1:$E55:60"; row "a PR that merged its base branch is clean in a full clone" 54 0 "$Q state=clean pr=54 listed=1 checked=1"
cut old-g; BASE=rel/g; api "$P54" null "55:1:$E55:60"; row "depth 1, a hidden merge base is not reported as a conflict" 54 2 "unknown ahead=#55 reason=unreadable
$Q state=unknown pr=54 listed=1 checked=0"
cut old-g; BASE=rel/g; api "$E55" null "54:1:$P54:60"; row "depth 1, the cut is on the side of the entry, no false conflict" 55 2 "unknown ahead=#54 reason=unreadable
$Q state=unknown pr=55 listed=1 checked=0"
clone; BASE=rel/h; api "$P56" null "57:1:$E57:60"; row "a base branch with merges conflicts in a full clone" 56 1 "conflict ahead=#57 eta_min=1 files=dir5/f
$Q state=conflict pr=56 listed=2 checked=2"
cut old-h; BASE=rel/h; api "$P56" null "57:1:$E57:60"; row "depth 1, two merge bases with a cut below one of them" 56 2 "unknown ahead=#57 reason=unreadable
$Q state=unknown pr=56 listed=1 checked=0"

# ── whole-run unknowns ──
wu() { printf '%s state=unknown pr=%s reason=%s listed=0 checked=0' "$Q" "$1" "$2"; }
clone; api "$P10" null; printf 1 > "$ROOT/ghrc"
row "G2 a failed read that printed an empty queue" 10 2 "$(wu 10 gh)"
mkdir -p "$ROOT/drop"; printf '#!/usr/bin/env bash\nshift 3; [[ "$2" != cat-file ]] || exit 128; exec "$@"\n' > "$ROOT/drop/timeout"; chmod +x "$ROOT/drop/timeout"
treeless() { ROWN=$((ROWN + 1)); C="$ROOT/clone$ROWN"; git clone -q --filter=tree:0 --no-checkout "file://$ORIGIN" "$C"; }
treeless; BASE=rel/nb; api "$P50" null "51:1:$E51:60"; row "a treeless clone, attributes of the base branch" 50 1 "$BINHIT"
partial; BASE=rel/nb; api "$P50" null "51:1:$E51:60"; ENVV=(PATH="$ROOT/drop:$ROOT/bin:$PATH"); row "a partial clone, the attributes could not be loaded" 50 2 "$(wu 50 unreadable)"
treeless; BASE=rel/nb; api "$P50" null "51:1:$E51:60"; ENVV=(PATH="$ROOT/drop:$ROOT/bin:$PATH"); row "a treeless clone, the attributes could not be loaded" 50 2 "$(wu 50 unreadable)"
clone; TOTAL=2; api "$P10" null "12:1:$E12:60"
row "G4 fewer rows than totalCount" 10 2 "$(wu 10 partial)"
clone; NEXT=true; api "$P10" null "12:1:$E12:60"
row "G4 another page" 10 2 "$(wu 10 partial)"
clone; NEXT=null; api "$P10" null "12:1:$E12:60"
row "G4 an unreadable page marker" 10 2 "$(wu 10 partial)"
clone; STATE=MERGED; api "$P10" null "12:1:$E12:60"
row "a merged PR" 10 2 "$(wu 10 not-open)"
clone; : > "$ROOT/api.json"   # gh exits 0 and prints nothing: one empty row, refused by the shape check of the first line
row "an empty answer from gh" 10 2 "$(wu 10 parse)"
clone; api "$P10" null "12:1:nothex:60"
row "an entry head that is not a SHA" 10 2 "$(wu 10 parse)"
clone; api "$P10" null "12:null:$E12:60"
row "an entry without a position" 10 2 "$(wu 10 parse)"
clone; api "$P10" null "12:1:$E12:\"soon\""
row "an estimate that is not a number" 10 2 "$(wu 10 parse)"
clone; BASE='--upload-pack=x'; api "$P10" null "12:1:$E12:60"
row "a branch name that looks like an option" 10 2 "$(wu 10 parse)"
clone; QUEUE=no; api "$P10" 1
row "a queue position without a queue" 10 2 "$(wu 10 parse)"
for json in '{"data":{"repository":{"pullRequest":null}}}' '{"data":{"repository":{"pullRequest":{"state":"OPEN","baseRefName":"main","headRefOid":"'"$P10"'","mergeQueueEntry":null}}}}' '{"data":{"repository":{"pullRequest":{"state":"OPEN","baseRefName":"main","headRefOid":"'"$P10"'"}}}}'; do
  clone; printf '%s\n' "$json" > "$ROOT/api.json"
  row "an answer without the queue fields" 10 2 "$(wu 10 parse)"
done
clone; BASE=gone; api "$P10" null "12:1:$E12:60"
row "a base branch that cannot be fetched" 10 2 "$(wu 10 base-fetch)"
clone; git -C "$C" update-ref refs/remotes/origin/main "$M0"; cand "$C_C"; git -C "$ORIGIN" update-ref -d refs/heads/main "$M2"
api "$P10" null; row "a base that is gone from origin is not replaced by the old tracking ref" 10 2 "$(wu 10 base-fetch)" --head "$C_C"
git -C "$ORIGIN" update-ref refs/heads/main "$M2"
clone; git -C "$C" fetch -q --no-tags --no-write-fetch-head origin refs/pull/12/head; api "$E12" null "13:1:$E13:60"   # the wrong head is a local object
row "origin's pull ref is not the head the API named: another repository, or just pushed" 10 2 "$(wu 10 head)"
clone; api "$E12" null; row "another repository with an empty queue" 10 2 "$(wu 10 head)"
clone; QUEUE=no; api "$E12" null; row "another repository without a queue" 10 2 "$(wu 10 head)"
clone; api "$P10" null; C_BR="$(printf 'tree %s\nparent %s\nauthor t <t@example.invalid> 1 +0000\ncommitter t <t@example.invalid> 1 +0000\n\nx\n' \
  "$(g rev-parse "$M1^{tree}")" "$GONE" | git -C "$C" hash-object -t commit -w --stdin --literally)"
row "--head with history that cannot be read" 10 2 "$(wu 10 unreadable)" --head "$C_BR"
clone; git -C "$C" remote set-url origin "$ROOT/no-such-repository"; api "$P10" null "12:1:$E12:60"
row "an origin that cannot be read" 10 2 "$(wu 10 origin)"
# a stalled connection: ssh never answers; the stub timeout keeps the script's argv and shortens only the limit
mkdir -p "$ROOT/slow"
printf '#!/usr/bin/env bash\n[[ "$1 $2 $3" == "-k 2 60" ]] || exit 64\nshift 3; [[ "$1" == git ]] || exec "$@"\nexec "%s" -k 1 2 "$@"\n' "$(command -v timeout)" > "$ROOT/slow/timeout"
printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$ROOT/slow/ssh"; chmod +x "$ROOT/slow/timeout" "$ROOT/slow/ssh"
clone; git -C "$C" remote set-url origin ssh://stalled.invalid/x; api "$P10" null "12:1:$E12:60"
ENVV=(PATH="$ROOT/slow:$ROOT/bin:$PATH" GIT_SSH_COMMAND="$ROOT/slow/ssh"); t0=$SECONDS
row "a stalled connection is ended by the limit" 10 2 "$(wu 10 origin)"
(( SECONDS - t0 < 25 )); chk $? "the stalled row ended before the connection did" "$((SECONDS - t0)) s"
mkdir -p "$ROOT/seen"; printf '#!/usr/bin/env bash\nshift 3; printf "%%s " "$1 $2" >> "%s/calls"; exec "$@"\n' "$ROOT" > "$ROOT/seen/timeout"; chmod +x "$ROOT/seen/timeout"
clone; api "$P10" null "12:1:$E12:60"; ENVV=(PATH="$ROOT/seen:$ROOT/bin:$PATH"); row "every network call runs under the limit" 10 0 "$Q state=clean pr=10 listed=1 checked=1"
_c="$(cat "$ROOT/calls")"; [[ "$_c" == "gh api git ls-remote git fetch git fetch git fetch " ]]; chk $? "the calls under the limit are gh, ls-remote and three fetches" "[$_c]"
rm -f "$ROOT/calls"; partial; api "$P44" null "12:1:$E12:60"; ENVV=(PATH="$ROOT/seen:$ROOT/bin:$PATH"); row "every load in a partial clone runs under the limit" 44 0 "$Q state=clean pr=44 listed=1 checked=1"
_c="$(cat "$ROOT/calls")"; [[ "$_c" == "gh api git ls-remote git fetch git fetch git fetch git cat-file git diff git diff " ]]; chk $? "a partial clone adds one attribute load and two diffs" "[$_c]"
clone; api "$P10" null "12:1:$E12:60"; ENVV=(SECONDS=55)   # bash starts its clock at an inherited value
row "no call to origin starts after the deadline" 10 2 "$(wu 10 origin)"
clone; api "$P10" null "12:1:$E12:60"; ENVV=(TMPDIR=/nonexistent)
row "no place for the isolated repository" 10 2 "$(wu 10 temp)"
clone; api "$GONE" null "12:1:$E12:60"
row "a PR head that cannot be read" 10 2 "$(wu 10 head)"
clone; api "$P10" null
row "an argument that is not a number" x10 2 "$(wu - usage)"
row "a leading zero" 010 2 "$(wu - usage)"
row "no argument" "" 2 "$(wu - usage)"
row "an unknown option" 10 2 "$(wu 10 usage)" --heads "$C_OK"
row "--head without a value" 10 2 "$(wu 10 usage)" --head

# ── --head: the unpushed fix against everything it would queue behind ──
clone; cand "$C_OK"; api "$P10" 1 "10:1:$P10:60" "12:2:$E12:60" "13:3:$E13:60"
row "--head, a fix that is clean with two entries and the base" 10 0 "$Q state=clean pr=10 listed=3 checked=3" --head "$C_OK"
clone; cand "$C_B"; api "$P10" 1 "10:1:$P10:60" "12:2:$E12:60"
row "G9 --head, the only conflict is with an entry behind" 10 1 "conflict ahead=#12 eta_min=1 files=b.txt
$Q state=conflict pr=10 listed=2 checked=2" --head "$C_B"
clone; cand "$C_C"; api "$P10" null "12:1:$E12:60"
row "G9 --head, the only conflict is with the base" 10 1 "conflict base=main files=c.txt
$Q state=conflict pr=10 listed=2 checked=2" --head "$C_C"
clone; cand "$C_C"; QUEUE=no; api "$P10" null
row "--head without a merge queue still compares the base" 10 1 "conflict base=main files=c.txt
$Q state=conflict pr=10 listed=1 checked=1" --head "$C_C"
clone; cand "$C_C"; api "$P10" null
git -C "$C" config remote.origin.fetch '+refs/heads/other:refs/remotes/origin/other'; git -C "$C" update-ref refs/remotes/origin/main "$M1"
row "G11 a clone whose refspec leaves the base out, with an old base" 10 1 "conflict base=main files=c.txt
$Q state=conflict pr=10 listed=1 checked=1" --head "$C_C"
clone; cand "$C_ST"; api "$P10" null "12:1:$E12:60"
row "--head, a fix that merged the entry's branch is stacked, not clean" 10 2 "unknown ahead=#12 reason=stacked
$Q state=unknown pr=10 listed=2 checked=1" --head "$C_ST"
clone; cand "$C_OFF"; api "$P10" null "12:1:$E12:60"
row "G10 --head that is not on top of the PR head" 10 2 "$(wu 10 head)" --head "$C_OFF"
clone; api "$P10" null "12:1:$E12:60"
row "--head that is no object" 10 2 "$(wu 10 head)" --head "$GONE"

# ── read-only, and the caller's environment ──
snap() {
  git -C "$C" for-each-ref | grep -v 'refs/remotes/origin/main$'; git -C "$C" rev-parse HEAD; git -C "$C" symbolic-ref HEAD
  cksum < "$C/.git/index"; cksum < "$C/.git/FETCH_HEAD"; cksum < "$C/.git/config"; git -C "$C" --no-optional-locks status --porcelain; cat "$C/a.txt"
}
clone; assert_fixture_dir "$C"; g push -q "$ORIGIN" "$M2:refs/tags/seen-by-a-fetch"
[[ "$(git -C "$ORIGIN" rev-parse -q --verify refs/tags/seen-by-a-fetch)" == "$M2" ]]; chk $? "the tag that a fetch could bring in is on origin"
git -C "$C" fetch -q --no-tags "$W" "$C_OK"; printf 'dirty\n' > "$C/a.txt"; printf 'staged\n' > "$C/st.txt"; git -C "$C" add st.txt
api "$P10" null "11:1:$E11:60" "12:2:$E12:60"; before="$(snap)"
row "read-only run" 10 1 "conflict ahead=#11 eta_min=1 files=a.txt
$Q state=conflict pr=10 listed=3 checked=3" --head "$C_OK"
[[ -n "$before" && "$(snap)" == "$before" ]]; chk $? "refs, HEAD, index, FETCH_HEAD, config and working tree are unchanged" "before=[$before] after=[$(snap)]"
clone; git -C "$C" config --add remote.origin.fetch '+refs/pull/*/head:refs/remotes/origin/pr/*'; api "$P10" null "12:1:$E12:60"; before="$(git -C "$C" for-each-ref)"
row "a refspec for pull requests" 10 0 "$Q state=clean pr=10 listed=1 checked=1"
[[ -n "$before" && "$(git -C "$C" for-each-ref)" == "$before" ]]; chk $? "a configured refspec for pull requests writes no ref" "after=[$(git -C "$C" for-each-ref)]"
clone; api "$P10" null "11:1:$E11:60"; ENVV=(GIT_DIR=/nonexistent GIT_INDEX_FILE=/nonexistent/index)
row "an inherited GIT_DIR does not redirect the reads" 10 1 "conflict ahead=#11 eta_min=1 files=a.txt
$Q state=conflict pr=10 listed=2 checked=2"
clone; api "$P10" null "12:1:$E12:60"; ENVV=(GH_REPO=someone/else)
row "an inherited GH_REPO does not reach gh" 10 0 "$Q state=clean pr=10 listed=1 checked=1"
_o="$(bash "$SUT" --help)"; _rc=$?
[[ "$_rc" -eq 0 && "$_o" == *"$Q state="* ]]; chk $? "--help prints the output contract, exit 0" "rc=$_rc"

# ── --check-list-tests: opt-in cumulative same-repo combined-tree check (Proposal 14839-06 / 02 step 3) ──
g merge-tree --write-tree "$P10" "$E70" >/dev/null; chk $? "CONTROL E70 merges cleanly with P10" ""
g merge-tree --write-tree "$P10" "$E71" >/dev/null; chk $? "CONTROL E71 merges cleanly with P10" ""
! g merge-tree --write-tree "$E70" "$E71" >/dev/null 2>&1; chk $? "CONTROL E70 and E71 conflict with each other" ""

install_lt_stub() {  # install_lt_stub [rc] [extra-body]
  local stub_rc="${1:-0}" extra="${2:-}"
  assert_fixture_dir "$C"
  mkdir -p "$C/scripts" "$C/apps/web-platform/node_modules/vitest"
  printf '{}\n' > "$C/apps/web-platform/node_modules/vitest/package.json"
  cat > "$C/scripts/run-list-tests.sh" <<STUB
#!/usr/bin/env bash
set -uo pipefail
tree=""
if [[ "\${1:-}" == "--tree" && -n "\${2:-}" ]]; then tree="\$2"; fi
printf 'tree=%s git_head=%s nm=%s a=%s b=%s n=%s e=%s\n' \
  "\$tree" \
  "\$(git -C "\$tree" rev-parse --verify --quiet HEAD 2>/dev/null || echo no-git)" \
  "\$( [ -L "\$tree/apps/web-platform/node_modules" ] && echo symlink || echo no-nm )" \
  "\$( [ -f "\$tree/a.txt" ] && tr '\n' ',' < "\$tree/a.txt" || echo absent )" \
  "\$( [ -f "\$tree/b.txt" ] && tr '\n' ',' < "\$tree/b.txt" || echo absent )" \
  "\$( [ -f "\$tree/n.txt" ] && tr '\n' ',' < "\$tree/n.txt" || echo absent )" \
  "\$( [ -f "\$tree/e.txt" ] && tr '\n' ',' < "\$tree/e.txt" || echo absent )" \
  >> "$ROOT/lt-calls"
${extra}
exit ${stub_rc}
STUB
  chmod +x "$C/scripts/run-list-tests.sh"
}

# CL1: clean cumulative combined tree (2 same-repo ahead PRs + ours); verifies tree contents, symlinked node_modules, single call
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "12:2:$E12:60:false" "13:1:$E13:60:false"
row "CL1 --check-list-tests clean combined tree" 10 0 "$Q state=clean pr=10 listed=2 checked=2" --check-list-tests
[[ "$(grep -c '^tree=' "$ROOT/lt-calls" 2>/dev/null || true)" -eq 1 ]] \
  && grep -q 'nm=symlink' "$ROOT/lt-calls" \
  && grep -q 'a=one,own,three,' "$ROOT/lt-calls" \
  && grep -q 'b=one,twelve,three,' "$ROOT/lt-calls" \
  && grep -q 'n=n,' "$ROOT/lt-calls" \
  && ! grep -q 'git_head=no-git' "$ROOT/lt-calls"
chk $? "CL1 runner invoked once on real git combined tree with P10+E12+E13 and symlinked node_modules" "$(cat "$ROOT/lt-calls" 2>/dev/null)"

# CL2: list-tests-fail (runner exits 1); ahead list ordered ascending by queue position (#13 pos 1, #12 pos 2), surfaces failed IDs + per-unit stderr excerpt even after >50 trailing passing lines
rm -f "$ROOT/lt-calls" "$ROOT/refused"; clone
install_lt_stub 1 'printf "FAIL test/c4-render-argv-fixture.test.ts: unexpected bwrap site\nLIST_TEST id=vitest-batch kind=vitest verdict=RED rc=1\n"; for _k in $(seq 1 60); do printf "passing suite line %d\n" "$_k"; done; printf "LIST_TEST id=harness-parity-tree kind=bun verdict=PASS rc=0\nLIST_TEST id=no-tofu-ssh kind=shell verdict=RED rc=1\nLIST_TESTS verdict=RED ran=4 failed=2 seconds=1 tree=%s\n" "$tree"'
api "$P10" null "12:2:$E12:60:false" "13:1:$E13:60:false"
printf '10\n' > "$ROOT/pr"; printf '0\n' > "$ROOT/ghrc"
_cl2_err="$ROOT/cl2.err"; _cl2_out=""; _cl2_rc=0
_cl2_out="$(cd "$C" && PATH="$ROOT/bin:$PATH" bash "$SUT" 10 --check-list-tests 2>"$_cl2_err")" || _cl2_rc=$?
[[ "$_cl2_rc" -eq 1 && ! -s "$ROOT/refused" && "$_cl2_out" == "list-tests-fail ahead=#13,#12 failed=vitest-batch,no-tofu-ssh
$Q state=list-tests-fail pr=10 listed=2 checked=2" ]]
chk $? "CL2 --check-list-tests list-tests-fail ordered by position with failed IDs" "rc=$_cl2_rc out=[$_cl2_out] ref=[$(cat "$ROOT/refused" 2>/dev/null)]"
grep -q 'unexpected bwrap site' "$_cl2_err" && grep -q 'LIST_TEST id=vitest-batch kind=vitest verdict=RED rc=1' "$_cl2_err" && ! grep -q 'passing suite line 60' "$_cl2_err"
chk $? "CL2 --check-list-tests preserves failing vitest-batch excerpt past trailing passing output" "err=[$(cat "$_cl2_err" 2>/dev/null)]"

# CL3: mixed same-repo + fork -> skips fork (fork's n.txt absent from combined tree), runs on same-repo E12 + P10
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "12:1:$E12:60:false" "13:2:$E13:60:true"
row "CL3 --check-list-tests skips fork PR and checks same-repo entry" 10 0 "list-tests skipped-fork ahead=#13
$Q state=clean pr=10 listed=2 checked=2" --check-list-tests
[[ "$(grep -c '^tree=' "$ROOT/lt-calls" 2>/dev/null || true)" -eq 1 ]] \
  && grep -q 'b=one,twelve,three,' "$ROOT/lt-calls" \
  && grep -q 'n=absent' "$ROOT/lt-calls"
chk $? "CL3 fork PR E13 excluded from combined tree" "$(cat "$ROOT/lt-calls" 2>/dev/null)"

# CL4: all-forks -> unknown reason=list-tests-all-forks, runner never invoked
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "12:1:$E12:60:true"
row "CL4 --check-list-tests all-forks exits 2 without running list tests" 10 2 "list-tests skipped-fork ahead=#12
$Q state=unknown pr=10 reason=list-tests-all-forks listed=1 checked=1" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL4 runner not invoked when all ahead entries are forks" ""

# CL5: null or absent isCrossRepository treated as fork-skip (fail closed)
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "12:1:$E12:60:null"
row "CL5a --check-list-tests isCrossRepository=null skipped as fork" 10 2 "list-tests skipped-fork ahead=#12
$Q state=unknown pr=10 reason=list-tests-all-forks listed=1 checked=1" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL5a runner not invoked on null isCrossRepository" ""

rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "12:1:$E12:60:absent"
row "CL5b --check-list-tests absent isCrossRepository skipped as fork" 10 2 "list-tests skipped-fork ahead=#12
$Q state=unknown pr=10 reason=list-tests-all-forks listed=1 checked=1" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL5b runner not invoked on absent isCrossRepository" ""

# CL6: cumulative 3-way combined conflict -> conflict combined ahead=#70,#71 files=combo.txt, rc 1, runner not invoked
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "70:1:$E70:60:false" "71:2:$E71:60:false"
row "CL6 --check-list-tests cumulative combined conflict" 10 1 "conflict combined ahead=#70,#71 files=combo.txt
$Q state=conflict pr=10 listed=2 checked=2" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL6 runner not invoked on combined conflict" ""

# CL7: runner missing -> list-tests-skipped reason=runner-missing, rc 2
rm -f "$ROOT/lt-calls"; clone
api "$P10" null "12:1:$E12:60:false"
row "CL7 --check-list-tests runner missing" 10 2 "list-tests-skipped reason=runner-missing
$Q state=unknown pr=10 reason=list-tests-runner-missing listed=1 checked=1" --check-list-tests

# CL8a: runner exits 2 with dirty chars in reason -> sanitized reason, rc 2
rm -f "$ROOT/lt-calls"; clone
install_lt_stub 2 'printf "LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=%s reason=vitest-missing!@# row=foo\n" "$tree"'
api "$P10" null "12:1:$E12:60:false"
row "CL8a --check-list-tests runner exit 2 surfaces sanitized reason" 10 2 "list-tests-skipped reason=vitest-missing
$Q state=unknown pr=10 reason=list-tests-vitest-missing listed=1 checked=1" --check-list-tests

# CL8b: runner exits 2 without LIST_TESTS line -> fallback reason=runner-error
rm -f "$ROOT/lt-calls"; clone
install_lt_stub 2 'printf "unexpected crash\n"'
api "$P10" null "12:1:$E12:60:false"
row "CL8b --check-list-tests runner exit 2 without LIST_TESTS -> runner-error" 10 2 "list-tests-skipped reason=runner-error
$Q state=unknown pr=10 reason=list-tests-runner-error listed=1 checked=1" --check-list-tests

# CL9: runner times out under timeout -k 5 180 -> list-tests-skipped reason=timeout, rc 2 (portable timeout/gtimeout)
mkdir -p "$ROOT/lt-slow"
REAL_TO="$(command -v timeout || command -v gtimeout || true)"
if [[ -n "$REAL_TO" ]]; then
  printf '#!/usr/bin/env bash\nif [[ "$1 $2 $3" == "-k 5 180" ]]; then shift 3; exec "%s" -k 1 2 "$@"; fi\nexec "%s" "$@"\n' \
    "$REAL_TO" "$REAL_TO" > "$ROOT/lt-slow/timeout"
else
  printf '#!/usr/bin/env bash\nif [[ "$1 $2 $3" == "-k 5 180" ]]; then exit 124; fi\nshift 3; exec "$@"\n' > "$ROOT/lt-slow/timeout"
fi
chmod +x "$ROOT/lt-slow/timeout"
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0 'sleep 30'
api "$P10" null "12:1:$E12:60:false"
ENVV=(PATH="$ROOT/lt-slow:$ROOT/bin:$PATH")
row "CL9 --check-list-tests runner timeout" 10 2 "list-tests-skipped reason=timeout
$Q state=unknown pr=10 reason=list-tests-timeout listed=1 checked=1" --check-list-tests

# CL10: default flagless invocation ignores same-repo & fork entries and never invokes runner
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 1
api "$P10" null "12:1:$E12:60:false" "13:2:$E13:60:true"
row "CL10 flagless run remains read-only and never runs list tests" 10 0 "$Q state=clean pr=10 listed=2 checked=2"
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL10 runner never invoked when flagless" ""

# CL11: --check-list-tests works with --head <sha> in either order
rm -f "$ROOT/lt-calls"; clone; cand "$C_OK"; install_lt_stub 0
api "$P10" null "12:1:$E12:60:false"
row "CL11a --head then --check-list-tests" 10 0 "$Q state=clean pr=10 listed=2 checked=2" --head "$C_OK" --check-list-tests
grep -q 'e=e,' "$ROOT/lt-calls" && grep -q 'b=one,twelve,three,' "$ROOT/lt-calls"
chk $? "CL11a combined tree carries both --head fix and ahead entry" "$(cat "$ROOT/lt-calls" 2>/dev/null)"

rm -f "$ROOT/lt-calls"; clone; cand "$C_OK"; install_lt_stub 0
api "$P10" null "12:1:$E12:60:false"
row "CL11b --check-list-tests then --head" 10 0 "$Q state=clean pr=10 listed=2 checked=2" --check-list-tests --head "$C_OK"
grep -q 'e=e,' "$ROOT/lt-calls"
chk $? "CL11b flag order accepted and combined tree carries --head fix" "$(cat "$ROOT/lt-calls" 2>/dev/null)"

# CL12: only blocked ahead entry -> zero non-blocked entries, clean without running list tests
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 1
BASE=rel/i1; api "$P58" null "59:1:$E59:60:false"
row "CL12 --check-list-tests skips blocked ahead entry" 58 0 "blocked ahead=#59
$Q state=clean pr=58 listed=2 checked=2" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL12 runner not invoked when only ahead entry is blocked" ""

# CL13: duplicate --check-list-tests -> usage
clone; api "$P10" null
row "CL13 duplicate --check-list-tests -> usage" 10 2 "$(wu 10 usage)" --check-list-tests --check-list-tests

# CL14: target PR itself is a fork (isCrossRepository = true, null, absent) -> fork-pr, exit 2, 0 runner calls
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
OWN_CROSS=true; api "$P10" null "12:1:$E12:60:false"
row "CL14a --check-list-tests target PR isCrossRepository=true -> fork-pr" 10 2 "list-tests-skipped reason=fork-pr
$Q state=unknown pr=10 reason=list-tests-fork-pr listed=1 checked=1" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL14a runner not invoked when target PR is a fork" ""

rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
OWN_CROSS=null; api "$P10" null "12:1:$E12:60:false"
row "CL14b --check-list-tests target PR isCrossRepository=null -> fork-pr" 10 2 "list-tests-skipped reason=fork-pr
$Q state=unknown pr=10 reason=list-tests-fork-pr listed=1 checked=1" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL14b runner not invoked when target PR isCrossRepository is null" ""

rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
OWN_CROSS=absent; api "$P10" null "12:1:$E12:60:false"
row "CL14c --check-list-tests target PR isCrossRepository absent -> fork-pr" 10 2 "list-tests-skipped reason=fork-pr
$Q state=unknown pr=10 reason=list-tests-fork-pr listed=1 checked=1" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL14c runner not invoked when target PR isCrossRepository is absent" ""

# CL15: pairwise conflict / stacked negative controls under --check-list-tests (never run list tests or flip verdict)
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "11:1:$E11:60:false"
row "CL15a --check-list-tests preserves pairwise conflict" 10 1 "conflict ahead=#11 eta_min=1 files=a.txt
$Q state=conflict pr=10 listed=2 checked=2" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL15a runner not invoked on pairwise conflict" ""

rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P20" null "21:1:$E21:60:false"
row "CL15b --check-list-tests preserves pairwise stacked unknown" 20 2 "unknown ahead=#21 reason=stacked
$Q state=unknown pr=20 listed=1 checked=0" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL15b runner not invoked on pairwise stacked" ""

# CL16: ahead entry conflicts with base_oid (c.txt) but NOT with ours (a.txt) -> treated as blocked in cumulative merge, not conflict combined
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 1
api "$P10" null "42:1:$P42:60:false"
row "CL16 --check-list-tests treats base-blocked ahead entry as blocked, not combined conflict" 10 0 "blocked ahead=#42
$Q state=clean pr=10 listed=1 checked=1" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL16 runner not invoked when only eligible ahead entry is base-blocked" ""

# CL17: mixed fork + base-blocked same-repo entry -> all unblocked entries are forks -> unknown reason=list-tests-all-forks (exit 2)
rm -f "$ROOT/lt-calls"; clone; install_lt_stub 0
api "$P10" null "12:1:$E12:60:true" "42:2:$P42:60:false"
row "CL17 --check-list-tests mixed fork + base-blocked same-repo -> list-tests-all-forks" 10 2 "list-tests skipped-fork ahead=#12
blocked ahead=#42
$Q state=unknown pr=10 reason=list-tests-all-forks listed=2 checked=2" --check-list-tests
[[ ! -e "$ROOT/lt-calls" ]]; chk $? "CL17 runner not invoked when remaining unblocked entry is a fork" ""

# ── totals and the assertion floor ──
echo ""
echo "cases_run=$CASES_RUN passes=$passes fails=$fails"
_min_cases=412
if [[ "$CASES_RUN" -lt "$_min_cases" ]]; then
  printf '[FATAL] assertion floor: only %s case(s) ran, floor is %s\n' "$CASES_RUN" "$_min_cases" >&2; exit 1
fi
if [[ $((passes + fails)) -ne "$CASES_RUN" || "${#FAILED[@]}" -ne "$fails" ]]; then
  printf '[FATAL] counters disagree: cases=%s passes=%s fails=%s ledger=%s\n' "$CASES_RUN" "$passes" "$fails" "${#FAILED[@]}" >&2; exit 1
fi
if [[ "${#FAILED[@]}" -ne 0 ]]; then
  printf '[FATAL] %s failing assertion(s):\n' "${#FAILED[@]}" >&2
  printf '  - %s\n' "${FAILED[@]}" >&2; exit 1
fi
echo "queue-ahead-conflicts: all $passes assertions passed"
