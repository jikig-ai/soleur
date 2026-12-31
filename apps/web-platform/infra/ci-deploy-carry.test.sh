#!/usr/bin/env bash
# The carry step in ci-deploy.sh (#14806, ADR-358): a deploy deletes an older workspace copy only when that copy is proven saved, erased, or
# left over from a disconnect. Folders, moves, marks and the reap are real; Docker is a stub that runs the scripts of the root containers
# against a temp root. The verdicts themselves are tested in test/worktree-carry.test.ts; here a stub writes them, from the file `.v` of a copy.
#
# Run: bash apps/web-platform/infra/ci-deploy-carry.test.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The scaffold supplies the mocked PATH (doppler, curl, logger, findmnt, flock, mktemp, chown) and the docker mock.
# shellcheck source=apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh" >/dev/null

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS=0
FAIL=0

WORK="$(mktemp -d -t ci-deploy-carry.XXXXXX)"
cleanup_carry() {
  rm -rf "${WORK:?}" "$DEPLOY_DOCKER_CONFIG_DIR" "$INNGEST_LINK_TEST_DIR" "${CANARY_PROBE_TMPDIR:?}" "$MOCK_SLEEP_CAP_MARKER" 2>/dev/null || true
}
trap cleanup_carry EXIT
trap 'printf "[FATAL] stopped at line %s\n" "$LINENO" >&2' ERR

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
assert_fixture_dir "$WORK"

OLDEST=prod-20261101T000000Z-1
MIDDLE=prod-20261115T000000Z-4
OLD=prod-20261201T000000Z-1
CUR=prod-20261226T000000Z-7
NEXT=prod-20261227T000000Z-8
A=aaaaaaaa-0000-4000-8000-00000000000a
B=bbbbbbbb-0000-4000-8000-00000000000b
C=cccccccc-0000-4000-8000-00000000000c
E=eeeeeeee-0000-4000-8000-00000000000e
MARK="$(printf 'f%.0s' {1..64})"

# check <description> <command...>
check() {
  local desc="$1"
  shift
  CASES=$((CASES + 1))
  if "$@"; then pass "$desc"; else fail "$desc"; fi
}
not() { ! "$@"; }
tomb_name() { printf '%s' "$1" | sha256sum | cut -c1-64; }

# copy <root> <generation> <id> [verdict]: a workspace copy with one file. Without a verdict the stubs say `saved`.
copy() {
  local w="$1/$2/worktrees/$3"
  assert_fixture_dir "$w"
  mkdir -p "$w"
  printf 'work of %s in %s\n' "$3" "$2" > "$w/file"
  if [[ -n "${4:-}" ]]; then printf '%s\n' "$4" > "$w/.v"; fi
}
leftover() { echo "disconnected $(stat -c %W.%i "$1/$2/worktrees/$3")"; } # <root> <generation> <id>: the verdict on that very folder
# marker <root> <generation> <id> <name>
marker() {
  local m="$1/$2/worktrees/.soleur-markers/$3"
  assert_fixture_dir "$m"
  mkdir -p "$m"
  : > "$m/$4"
}

echo "=== ci-deploy-carry.test.sh ==="

# --- the setting ------------------------------------------------------------------------------------------------
eval "$(awk '/^carry_setting\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT")"
while IFS='|' read -r want body; do
  printf '%b' "$body" > "$WORK/setting.env"
  check "setting: $(printf '%q' "$body") is $want" test "$(carry_setting "$WORK/setting.env")" = "$want"
done <<'TABLE'
absent|
absent|OTHER=1\n
absent|WORKTREE_CARRY_UNSAVED_NOTE=true\n
absent|NOTE=WORKTREE_CARRY_UNSAVED=true\n
false|WORKTREE_CARRY_UNSAVED=false\n
true|A=1\nWORKTREE_CARRY_UNSAVED=true\nB=2\n
report|WORKTREE_CARRY_UNSAVED=report\n
invalid|WORKTREE_CARRY_UNSAVED=\n
invalid|WORKTREE_CARRY_UNSAVED\n
invalid|WORKTREE_CARRY_UNSAVED=TRUE\n
invalid|WORKTREE_CARRY_UNSAVED="true"\n
invalid|WORKTREE_CARRY_UNSAVED=false \n
invalid|WORKTREE_CARRY_UNSAVED=false\r\n
invalid| WORKTREE_CARRY_UNSAVED=false\n
invalid|export WORKTREE_CARRY_UNSAVED=false\n
invalid|worktree_carry_unsaved=false\n
invalid|WORKTREE_CARRY_UNSAVED=0\n
invalid|WORKTREE_CARRY_UNSAVED=false\nWORKTREE_CARRY_UNSAVED=false\n
invalid|WORKTREE_CARRY_UNSAVED=true\nWORKTREE_CARRY_UNSAVED=false\n
TABLE
check "setting: an env file that cannot be read is invalid" test "$(carry_setting "$WORK/absent.env")" = invalid

# --- the root helper on its own ---------------------------------------------------------------------------------
# helper <script> <root> [VAR=value ...]: runs it as the container does. Prints its output; the new generation is $CUR.
SHELL_BIN="$(command -v dash || echo /bin/sh)"
SHIM="$WORK/shim"
mkdir -p "$SHIM" "$WORK/nomv"
printf '#!/bin/sh\nexit 0\n' > "$WORK/nomv/mv"
printf '#!/bin/sh\n[ -z "${CHOWN_LOG:-}" ] || echo "$*" | tee -a "$CHOWN_LOG" > /dev/null\n' | tee "$SHIM/chown" > "$WORK/nomv/chown"
chmod +x "$SHIM/chown" "$WORK/nomv/chown" "$WORK/nomv/mv"
HELPER="$(awk "/^readonly CARRY_HELPER_SH='\$/{f=1;next} f&&/^'\$/{exit} f{print}" "$DEPLOY_SCRIPT")"
helper() {
  local script="$1" root="$2"
  shift 2
  assert_fixture_dir "$root"
  mkdir -p "$root/verdicts" "$root/w/$CUR/worktrees"
  script="${script//r=\/worktrees-root; v=\/verdicts/r=$root/w; v=$root/verdicts}"
  env PATH="$SHIM:$PATH" CARRY_MODE=true CARRY_ID=1d CARRY_NEW="$CUR" CARRY_MOUNTED="$OLD" CARRY_NOW=20261230T000000Z CARRY_SECONDS=20 "$@" "$SHELL_BIN" -c "$script" 2>&1
}
# hv <case> <generation> <line...>: verdict lines; every saved one is confirmed by the second look
hv() {
  local root="$WORK/h/$1" gen="$2" line
  shift 2
  assert_fixture_dir "$root"
  mkdir -p "$root/verdicts"
  printf '%s\n' "$@" >> "$root/verdicts/$gen"
  for line in "$@"; do if [[ "$line" == *" saved "* ]]; then echo "${line%% *}" >> "$root/verdicts/$gen.same"; fi; done
}
in_new() { [[ -f "$WORK/h/$1/w/$CUR/worktrees/$2/file" && ! -e "$WORK/h/$1/w/${3:-$OLD}/worktrees/$2" ]]; }
in_old() { [[ -f "$WORK/h/$1/w/${3:-$OLD}/worktrees/$2/file" && ! -e "$WORK/h/$1/w/$CUR/worktrees/$2" ]]; }
marked() { [[ -e "$WORK/h/$1/w/${4:-$OLD}/worktrees/.soleur-markers/$2/$3-1d" ]]; }

# One copy per verdict line
while IFS='|' read -r name line where counts; do
  R="$WORK/h/$name"
  copy "$R/w" "$OLD" "$A"
  if [[ -n "$line" ]]; then hv "$name" "$OLD" "${line//@/$A}"; fi
  OUT="$(helper "$HELPER" "$R")" || OUT="rc=$?"
  check "verdict $name: the copy is in the $where generation ($counts)" bash -c '
    n=$([[ -f "$1/w/$2/worktrees/$4/file" ]] && echo new || echo old)
    [[ "$n" == "$5" && "$6" == *CARRY_MARKED* ]] || exit 1
    for c in $7; do [[ " ${6##*CARRY_COUNTS} " == *" $c "* ]] || exit 1; done' _ "$R" "$CUR" "$OLD" "$A" "$where" "$OUT" "$counts"
done <<TABLE
saved|@ saved $MARK|old|saved=1 moved=0
edits|@ move live edits|new|moved=1 edits=1
no-entry|@ move live no-entry|new|moved=1 no_entry=1
unread|@ move live unread|new|moved=1 unread=1
unproven|@ move unproven|new|moved=1 unproven=1
missing||new|moved=1 unproven=1
gone|@ gone|old|gone=1 moved=0
disconnected-old-form|@ disconnected|new|moved=1 unproven=1
disconnected-other-folder|@ disconnected 1.1|new|moved=1 unread=1
disconnected-malformed|@ disconnected x|new|moved=1 unread=1
short-hash|@ saved ${MARK:1}|new|moved=1 unproven=1
upper-hash|@ saved ${MARK^^}|new|moved=1 unproven=1
trailing|@ saved $MARK x|new|moved=1 unproven=1
leading| @ saved $MARK|new|moved=1 unproven=1
unknown-class|@ move live maybe|new|moved=1 unproven=1
truncated|@ sav|new|moved=1 unproven=1
other-id|${A/a/b} gone|new|moved=1 unproven=1
TABLE

R="$WORK/h/twice"; copy "$R/w" "$OLD" "$A"; hv twice "$OLD" "$A saved $MARK" "$A saved $MARK"; helper "$HELPER" "$R" >/dev/null
check "two lines for one copy prove nothing: it moves" in_new twice "$A"
R="$WORK/h/recheck"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$B"; hv recheck "$OLD" "$A saved $MARK"; hv recheck "$OLDEST" "$B saved $MARK"; rm "$R/verdicts/$OLD.same" "$R/verdicts/$OLDEST.same"; helper "$HELPER" "$R" >/dev/null
check "a saved copy of the mounted generation moves unless the second look names it" in_new recheck "$A"
check "a saved copy of a generation that nothing mounted needs no second look" in_old recheck "$B" "$OLDEST"
R="$WORK/h/recheck-all"; copy "$R/w" "$OLDEST" "$B"; hv recheck-all "$OLDEST" "$B saved $MARK"; rm "$R/verdicts/$OLDEST.same"; helper "$HELPER" "$R" CARRY_MOUNTED=all >/dev/null
check "when the mounted generation is not known, every generation needs the second look" in_new recheck-all "$B" "$OLDEST"
R="$WORK/h/linked-verdict"; copy "$R/w" "$OLD" "$A"; mkdir -p "$R/verdicts"; echo "$A gone" > "$R/elsewhere"; ln -s "$R/elsewhere" "$R/verdicts/$OLD"; helper "$HELPER" "$R" >/dev/null
check "a verdict file that is a link is not read" in_new linked-verdict "$A"

R="$WORK/h/owner"; copy "$R/w" "$OLD" "$A"; helper "$HELPER" "$R" CHOWN_LOG="$R/chown" >/dev/null
check "every folder and marker that the helper makes goes to the app's user" bash -c '[[ "$(wc -l < "$1")" -eq 7 ]] && ! grep -v "^-h 1001:1001 " "$1"' _ "$R/chown"
R="$WORK/h/saved-pending"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLD" "$A" backup-pending-0d; hv saved-pending "$OLD" "$A saved $MARK"; OUT="$(helper "$HELPER" "$R")"
check "a saved copy with backup-pending, which the reap keeps, counts as such" bash -c '[[ "$1" == *CARRY_MARKED*" saved=0 "*" backup_pending=1 "* ]]' _ "$OUT"
R="$WORK/h/taken"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$CUR" "$A"; marker "$R/w" "$CUR" "$A" last-session; OUT="$(helper "$HELPER" "$R")"
check "the new generation has a copy already: nothing moves, and its markers stay" bash -c '[[ "$1" == *" moved=0 failed=0 conflict=1 "* && -e "$2" ]] && grep -q "$4" "$3"' _ "$OUT" "$R/w/$CUR/worktrees/.soleur-markers/$A/last-session" "$R/w/$CUR/worktrees/$A/file" "$CUR"
R="$WORK/h/linked-generation"; copy "$R/w" "$OLD" "$B"; copy "$R/out" x "$A"; ln -s "$R/out/x" "$R/w/$OLDEST"; OUT="$(helper "$HELPER" "$R")"
check "a link with the name of a generation is not followed" bash -c '[[ "$1" == *CARRY_MARKED*" moved=1 "* && -f "$2" ]]' _ "$OUT" "$R/out/x/worktrees/$A/file"
check "a move never copies" grep -qE 'm[v] -nT --no-copy -- "[$]src" "[$]dst"' <<<"$HELPER"

# What is not a workspace copy
R="$WORK/h/names"
for n in "${A}.orphaned-1" .dsar-export-x .soleur-push notes "${B^^}" "$C x" "canary"; do copy "$R/w" "$OLD" "$n"; done
copy "$R/w" canary-20261201T000000Z-3 "$A"; mkdir -p "$R/w/$OLD/claude/projects/$A" "$R/out"; ln -s "$R/out" "$R/w/$OLD/worktrees/$B"; echo x > "$R/w/$OLD/worktrees/$C"; mkdir -p "$R/w/$CUR/worktrees"
before="$(cd "$R/w" && find . | sort)"
OUT="$(helper "$HELPER" "$R")"
check "links, plain files, other names, claude and canary generations are neither moved nor marked" test "$before" = "$(cd "$R/w" && find . | sort)" -a "${OUT#*moved=0}" != "$OUT"

# Tombstones: of any generation, and only a live verdict outweighs one
for w in unproven:"@ move unproven":old silent::old live:"@ move live edits":new saved:"@ saved $MARK":old; do
  IFS=: read -r name line where <<<"$w"
  R="$WORK/h/tomb-$name"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLDEST" .erased "$(tomb_name "$A")"
  if [[ -n "$line" ]]; then hv "tomb-$name" "$OLD" "${line//@/$A}"; fi
  helper "$HELPER" "$R" >/dev/null
  check "a tombstone in another generation, verdict $name: $where" "in_$where" "tomb-$name" "$A"
done

# backup-pending, and markers that cannot be read
R="$WORK/h/backup"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLD" "$B"; marker "$R/w" "$OLD" "$A" backup-pending-0d; marker "$R/w" "$OLD" .erased "$(tomb_name "$A")"
hv backup "$OLD" "$A move live edits" "$B $(leftover "$R/w" "$OLD" "$B")"; marker "$R/w" "$OLD" "$B" backup-pending-0d
copy "$R/w" "$OLD" "$C"; hv backup "$OLD" "$C gone"; marker "$R/w" "$OLD" "$C" backup-pending-0d; OUT="$(helper "$HELPER" "$R")"
check "a copy with backup-pending stays where it is, and is marked against the tombstone" bash -c '[[ "$1" == *" backup_pending=1 "* ]]' _ "$OUT"
check "... in place" in_old backup "$A"
check "... marked" marked backup "$A" carry-pending-live
check "a proven leftover loses its backup-pending marker, so the reap deletes it" test ! -e "$R/w/$OLD/worktrees/.soleur-markers/$B/backup-pending-0d"
check "... and so does the copy of an owner who is gone" test ! -e "$R/w/$OLD/worktrees/.soleur-markers/$C/backup-pending-0d"
check "... both stay in place, counted" bash -c '[[ "$1" == *" moved=0 "*" gone=1 disconnected=1 "* ]]' _ "$OUT"
R="$WORK/h/replaced"; copy "$R/w" "$OLD" "$A"; hv replaced "$OLD" "$A $(leftover "$R/w" "$OLD" "$A")"; mv "$R/w/$OLD/worktrees/$A" "$R/leftover"; copy "$R/w" "$OLD" "$A"; helper "$HELPER" "$R" >/dev/null
check "a leftover that a new copy has replaced since the check: the new copy moves" in_new replaced "$A"
R="$WORK/h/bad-marker"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLD" "$B"; copy "$R/w" "$OLDEST" "$C"; marker "$R/w" "$OLD" x y; echo x > "$R/w/$OLD/worktrees/.soleur-markers/$A"
hv bad-marker "$OLD" "$A move live edits" "$B move live edits"; helper "$HELPER" "$R" >/dev/null
check "one marker folder that cannot be read: nothing moves from that generation" in_old bad-marker "$B"
check "... but its other copies are marked" marked bad-marker "$B" carry-pending-live
check "... and other generations move" in_new bad-marker "$C" "$OLDEST"
R="$WORK/h/bad-tombs"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLD" "$B"; copy "$R/w" "$OLDEST" "$C"; marker "$R/w" "$OLDEST" x y; echo x > "$R/w/$OLDEST/worktrees/.soleur-markers/.erased"
hv bad-tombs "$OLD" "$A move live edits" "$B move unproven"; hv bad-tombs "$OLDEST" "$C move live edits"; helper "$HELPER" "$R" >/dev/null
check "tombstones of another generation cannot be read: a live copy moves" in_new bad-tombs "$A"
check "... an unproven one stays" in_old bad-tombs "$B"
check "... marked" marked bad-tombs "$B" carry-pending
check "... and nothing moves from the generation itself" in_old bad-tombs "$C" "$OLDEST"
R="$WORK/h/bad-live-tomb"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLDEST" .erased "$(tomb_name "$A")"; marker "$R/w" "$OLD" x y; echo x > "$R/w/$OLD/worktrees/.soleur-markers/$A"
hv bad-live-tomb "$OLD" "$A move live edits"; OUT="$(helper "$HELPER" "$R" || true)"
check "a live copy that cannot be marked against its tombstone: no CARRY_MARKED, so the host does not reap" bash -c '[[ "$1" != *CARRY_MARKED* ]]' _ "$OUT"

# What cannot be read has no mark, so the host must not reap. As root everything can be read, so `ls` says it here.
mkdir -p "$WORK/blindls" "$WORK/nohash"; cp "$SHIM/chown" "$WORK/blindls/"; cp "$SHIM/chown" "$WORK/nohash/"
printf '#!/bin/sh\nfor a; do :; done\nif [ "$a" = "$BLIND" ]; then exit 2; fi\nexec /bin/ls "$@"\n' > "$WORK/blindls/ls"; printf '#!/bin/sh\nexit 1\n' > "$WORK/nohash/sha256sum"
chmod +x "$WORK/blindls/ls" "$WORK/nohash/sha256sum"
for w in generation:"$OLD/worktrees" root:; do
  R="$WORK/h/blind-${w%%:*}"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$B"; hv "blind-${w%%:*}" "$OLDEST" "$B move live edits"; at="$R/w/${w#*:}"
  OUT="$(helper "$HELPER" "$R" PATH="$WORK/blindls:$PATH" BLIND="${at%/}" || true)"
  check "the ${w%%:*} cannot be read: no CARRY_MARKED, so the host does not reap" bash -c '[[ "$1" == *CARRY_COUNTS* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
done
check "... and nothing moves from the older ones: a newer copy may be hidden" in_old blind-generation "$B" "$OLDEST"
R="$WORK/h/blind-older"; copy "$R/w" "$OLD" "$A"; hv blind-older "$OLD" "$A move live edits"; copy "$R/w" "$OLDEST" "$B"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLDEST/worktrees")"
check "... but from a newer one it does" bash -c '[[ "$1" == *" moved=1 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
mkdir -p "$WORK/nostat"; cp "$SHIM/chown" "$WORK/nostat/"; printf '#!/bin/sh\nfor a; do :; done\nif [ "$a" = "$BLIND" ]; then exit 1; fi\nexec /usr/bin/stat "$@"\n' > "$WORK/nostat/stat"; chmod +x "$WORK/nostat/stat"
R="$WORK/h/odd-entry"; copy "$R/w" "$OLD" "$A"; mkfifo "$R/w/$OLD/worktrees/$B"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nostat:$PATH" BLIND="$R/w/$OLD/worktrees/$B")"
check "an entry with a workspace name that cannot be read: no CARRY_MARKED" bash -c '[[ "$1" == *" moved=1 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
R="$WORK/h/empty-folder-id"; copy "$R/w" "$OLD" "$A"; hv empty-folder-id "$OLD" "$A disconnected "; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nostat:$PATH" BLIND="$R/w/$OLD/worktrees/$A")"
check "a leftover verdict without a folder, on a folder that cannot be read: no match" bash -c '[[ "$1" == *" disconnected=0 "* ]]' _ "$OUT"
R="$WORK/h/odd-generation"; copy "$R/w" "$OLD" "$A"; mkfifo "$R/w/$OLDEST"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nostat:$PATH" BLIND="$R/w/$OLDEST")"
check "an entry with a generation name that cannot be read: the same" bash -c '[[ "$1" == *CARRY_COUNTS* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
R="$WORK/h/lost-stat"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLD" "$A" last-session; hv lost-stat "$OLD" "$A move live edits"
OUT="$(helper "$HELPER" "$R" PATH="$WORK/nostat:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A")"
check "a marker folder whose kind cannot be read: no CARRY_MARKED" bash -c '[[ "$1" == *" kept=1 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
# A name that only the listing has: what is there is not known, whatever a glob would show.
mkdir -p "$WORK/morels"; cp "$SHIM/chown" "$WORK/morels/"; chmod +x "$WORK/morels/chown"
printf '#!/bin/sh\n/bin/ls "$@" || exit\nfor a; do :; done\nif [ "$a" = "$BLIND" ]; then echo "$EXTRA"; fi\n' > "$WORK/morels/ls"; chmod +x "$WORK/morels/ls"
listed_only() { R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; OUT="$(helper "$1" "$R" PATH="$WORK/morels:$PATH" BLIND="$R/w$3" EXTRA="$4" CARRY_MOUNTED="${5:-$OLD}")"; }
listed_only "$HELPER" listed-copy "/$OLD/worktrees" "$B"
check "a copy that is listed but cannot be found: no CARRY_MARKED" bash -c '[[ "$1" == *" moved=1 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
listed_only "$HELPER" listed-all "/$OLD/worktrees" "$B" all
check "... and with the app's generation not known, nothing moves" bash -c '[[ "$1" == *" moved=0 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
listed_only "$HELPER" listed-gen "" "$OLDEST"
check "a generation that is listed but cannot be found: no CARRY_MARKED" bash -c '[[ "$1" == *CARRY_COUNTS* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
# As root nothing is unreadable, so the shim fails here, and only for the helper: the reap can list the folder again.
for w in root: id:/$A; do
  name="lost-${w%%:*}"; R="$WORK/h/$name"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$B"; marker "$R/w" "$OLD" "$A" last-session; hv "$name" "$OLD" "$A move live edits"; hv "$name" "$OLDEST" "$B move live edits"
  OUT="$(helper "$HELPER" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers${w#*:}")"
  check "a marker folder that fails to list once (${w%%:*}): no CARRY_MARKED, so the reap that could list it does not run" bash -c '[[ "$1" == *" kept=1 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
  check "... and an older generation still moves" in_new "$name" "$B" "$OLDEST"
done
R="$WORK/h/all-blind"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; OUT="$(helper "$HELPER" "$R" CARRY_MOUNTED=all PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLDEST/worktrees")"
check "the app's generation is not known and an older one cannot be read: nothing moves" bash -c '[[ "$1" == *" moved=0 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
R="$WORK/h/no-hash"; copy "$R/w" "$OLD" "$A"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nohash:$PATH" || true)"
check "a hash that cannot be computed is no tombstone: no CARRY_MARKED and no move" bash -c '[[ "$1" != *CARRY_* ]]' _ "$OUT"

# Dates and strands
R="$WORK/h/dates"; copy "$R/w" "$OLD" "$A" ; hv dates "$OLD" "$A move live edits"
marker "$R/w" "$OLD" "$A" carried-20261215T000000Z; marker "$R/w" "$OLDEST" "$A" carried-20261115T000000Z; marker "$R/w" "$OLD" "$A" carried-2026
marker "$R/w" "$OLD" "$A" overlay-pending-0d; marker "$R/w" "$OLD" "$A" last-session; touch -d 2026-12-20T00:00:00Z "$R/w/$OLD/worktrees/.soleur-markers/$A/last-session"
helper "$HELPER" "$R" >/dev/null; NM="$R/w/$CUR/worktrees/.soleur-markers/$A"
check "the new generation gets the earliest carried date of all, and last-session; nothing else is copied" test "$(ls "$NM" | tr '\n' ' ')" = "carried-20261115T000000Z last-session "
check "last-session keeps its time" test "$(stat -c %Y "$NM/last-session")" = "$(date -d 2026-12-20T00:00:00Z +%s)"
check "a copy that moved leaves no mark behind" test ! -e "$R/w/$OLD/worktrees/.soleur-markers/$A/carry-pending-live-1d"
R="$WORK/h/conflict"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; OUT="$(helper "$HELPER" "$R")"
check "the same workspace in two generations: the newest copy moves" grep -q "$OLD" "$R/w/$CUR/worktrees/$A/file"
check "... the other one stays, marked and counted" bash -c '[[ -f "$1/w/$2/worktrees/$3/file" && -e "$1/w/$2/worktrees/.soleur-markers/$3/carry-pending-1d" && "$4" == *" moved=1 failed=0 conflict=1 "* ]]' _ "$R" "$OLDEST" "$A" "$OUT"
check "... and the app is told which workspace" test -e "$R/w/$CUR/worktrees/.soleur-markers/$A/carry-stranded"
# The first generation that holds a workspace decides for it, whatever its verdict
older_stays() { bash -c '[[ -f "$1/w/$2/worktrees/$3/file" && -e "$1/w/$2/worktrees/.soleur-markers/$3/carry-pending-live-1d" && -e "$1/w/$4/worktrees/.soleur-markers/$3/carry-stranded" && " $5 " == *" $6 "* ]]' _ "$WORK/h/$1" "$3" "$A" "$CUR" "$2" "$4"; }
for w in saved:"$A saved $MARK" gone:"$A gone" backup:"$A move live edits" kept:"$A move live edits" failed:"$A move live edits"; do
  name="newest-${w%%:*}"; R="$WORK/h/$name"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; hv "$name" "$OLD" "${w#*:}"; hv "$name" "$OLDEST" "$A move live edits"; p="$SHIM:$PATH"
  case "$name" in *backup) marker "$R/w" "$OLD" "$A" backup-pending-0d ;; *kept) copy "$R/w" "$OLD" "$B"; marker "$R/w" "$OLD" x y; echo x > "$R/w/$OLD/worktrees/.soleur-markers/$B" ;; *failed) p="$WORK/nomv:$PATH" ;; esac
  OUT="$(helper "$HELPER" "$R" PATH="$p")"
  check "the newest copy is ${w%%:*}: an older one is marked and reported, and does not move" older_stays "$name" "$OUT" "$OLDEST" conflict=1
done
# The older copy stays an older one at the next deploy, when the newer one is gone and no session has made another.
later_deploy() { # <script> <case> <how the older copy stands at the first deploy>: OUT is what the second one prints
  R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; hv "$2" "$OLD" "$A saved $MARK"; hv "$2" "$OLDEST" "$A move live edits"
  case "$3" in backup) marker "$R/w" "$OLDEST" "$A" backup-pending-0d ;; stay) copy "$R/w" "$OLDEST" "$B"; marker "$R/w" "$OLDEST" x y; echo x > "$R/w/$OLDEST/worktrees/.soleur-markers/$B" ;; esac
  helper "$1" "$R" >/dev/null
  rm -rf "${R:?}/w/$OLD" "$R/w/$OLDEST/worktrees/$B" "$R/w/$OLDEST/worktrees/.soleur-markers/$B"; rm -f "$R/w/$OLDEST/worktrees/.soleur-markers/$A/backup-pending-0d"
  mkdir -p "$R/w/$NEXT/worktrees"; OUT="$(helper "$1" "$R" CARRY_ID=2d CARRY_MOUNTED="$CUR" CARRY_NEW="$NEXT")"
}
# What is known to be older decides nothing at the next deploy, unless the app used it since.
second() { mkdir -p "$R/w/$NEXT/worktrees"; OUT="$(helper "$1" "$R" CARRY_ID=2d CARRY_MOUNTED="$2" CARRY_NEW="$NEXT")"; }
in_next() { grep -qs "$2" "$1/w/$NEXT/worktrees/$A/file"; }
failed_start() { # <script> <case>: the first deploy moves the newer copy, and its app does not start
  R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; hv "$2" "$OLD" "$A move live edits"; hv "$2" "$OLDEST" "$A move live edits"; helper "$1" "$R" >/dev/null; second "$1" all
}
failed_start "$HELPER" failed-start
check "after a failed start the newest copy moves on, and the older one stays" bash -c '[[ "$1" == *CARRY_MARKED*" moved=1 failed=0 conflict=1 "* ]] && grep -q "$3" "$2"' _ "$OUT" "$R/w/$NEXT/worktrees/$A/file" "$OLD"
first_boot() { # <script> <case> <what is mounted at the second deploy>: the app used first-boot, whose copy had to stay once
  R="$WORK/h/$2"; copy "$R/w" first-boot "$A"; copy "$R/w" "$OLD" "$A"; marker "$R/w" first-boot "$A" backup-pending-0d; helper "$1" "$R" CARRY_MOUNTED=first-boot >/dev/null
  rm -f "$R/w/first-boot/worktrees/.soleur-markers/$A/backup-pending-0d"; second "$1" "$3"
}
for w in known:"$CUR" unknown:all; do
  first_boot "$HELPER" "first-boot-${w%%:*}" "${w#*:}"
  check "the copy of the generation that the app used moves later, although another has a newer name (${w%%:*})" in_next "$R" first-boot
  check "... and is not marked as older" test ! -e "$R/w/first-boot/worktrees/.soleur-markers/$A/carry-older"
done
used_again() { R="$WORK/h/$2"; copy "$R/w" "$OLDEST" "$A"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLDEST" "$A" carry-older; second "$1" "$OLDEST"; }
used_again "$HELPER" used-again
check "an older copy whose generation the app used again decides" in_next "$R" "$OLDEST"
check "... and the other one is the older one now" test -e "$R/w/$OLD/worktrees/.soleur-markers/$A/carry-older"
listed_marker() { R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLD" "$A" last-session; OUT="$(helper "$1" "$R" PATH="$WORK/morels:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A" EXTRA="$3" CARRY_MOUNTED="$CUR")"; }
listed_marker "$HELPER" marker-older carry-older
check "carry-older that is listed but cannot be read: the copy stays" bash -c '[[ "$1" == *" moved=0 failed=0 conflict=1 "* ]]' _ "$OUT"
listed_marker "$HELPER" marker-backup backup-pending-0d
check "... backup-pending the same" bash -c '[[ "$1" == *" moved=0 "*" backup_pending=1 "* ]]' _ "$OUT"
odd_older() { # <script> <case> <dir|link>: something else has the name `carry-older`, and another workspace waits
  R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; copy "$R/w" "$OLDEST" "$B"; mkdir -p "$R/w/$OLDEST/worktrees/.soleur-markers/$A"
  for n in "$OLD $A" "$OLDEST $A" "$OLDEST $B"; do hv "$2" "${n% *}" "${n#* } move live edits"; done
  if [ "$3" = dir ]; then mkdir "$R/w/$OLDEST/worktrees/.soleur-markers/$A/carry-older"; else ln -s nowhere "$R/w/$OLDEST/worktrees/.soleur-markers/$A/carry-older"; fi
  OUT="$(helper "$1" "$R" || true)"
}
for w in dir link; do
  odd_older "$HELPER" "odd-older-$w" "$w"
  check "a $w with the name carry-older counts, and does not stop the other workspaces" bash -c '[[ "$1" == *CARRY_MARKED*" moved=2 failed=0 conflict=1 "* ]]' _ "$OUT"
done
for w in marked backup stay; do
  later_deploy "$HELPER" "later-$w" "$w"
  check "the newer copy was saved and is deleted ($w): the older one does not move at the next deploy either" bash -c '[[ "$1" == *" moved=0 failed=0 conflict=1 "* && -f "$2/worktrees/$3/file" ]]' _ "$OUT" "$R/w/$OLDEST" "$A"
  check "... and is named again" test -e "$R/w/$NEXT/worktrees/.soleur-markers/$A/carry-stranded"
done
R="$WORK/h/mounted-first"; copy "$R/w" first-boot "$A"; copy "$R/w" "$OLD" "$A"; hv mounted-first "$OLD" "$A move live edits"; OUT="$(helper "$HELPER" "$R" CARRY_MOUNTED=first-boot)"
check "the generation that the app used comes before a newer name" grep -q first-boot "$R/w/$CUR/worktrees/$A/file"
check "... whose copy stays" older_stays mounted-first "$OUT" "$OLD" conflict=1
# newest_first <script> <case>: the app's generation has no copy, three others have
newest_first() { R="$WORK/h/$2"; for g in "$OLDEST" "$MIDDLE" first-boot; do copy "$R/w" "$g" "$A"; done; OUT="$(helper "$1" "$R")"; }
newest_first "$HELPER" newest-first
check "the app's generation has no copy: the newest of the others moves" grep -q "$MIDDLE" "$R/w/$CUR/worktrees/$A/file"
check "... and both older ones stay" bash -c '[[ -f "$1/w/$2/worktrees/$3/file" && -f "$1/w/first-boot/worktrees/$3/file" && "$4" == *" moved=1 failed=0 conflict=2 "* ]]' _ "$R" "$OLDEST" "$A" "$OUT"
R="$WORK/h/all"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; copy "$R/w" "$OLDEST" "$B"; OUT="$(helper "$HELPER" "$R" CARRY_MOUNTED=all)"
check "it is not known which generation the app used: neither of two copies moves" bash -c '[[ "$1" == *" moved=1 failed=0 conflict=2 "* && ! -e "$2" ]]' _ "$OUT" "$R/w/$CUR/worktrees/$A"
check "... and a workspace with one copy moves as usual" in_new all "$B" "$OLDEST"
check "... and only the older one is marked as such" bash -c '[[ -e "$1/$2" && ! -e "$1/$3" ]]' _ "$R/w" "$OLDEST/worktrees/.soleur-markers/$A/carry-older" "$OLD/worktrees/.soleur-markers/$A/carry-older"
check "a copy that is kept is named" test -e "$WORK/h/bad-marker/w/$CUR/worktrees/.soleur-markers/$B/carry-stranded"
check "... so is one with backup-pending" test -e "$WORK/h/backup/w/$CUR/worktrees/.soleur-markers/$A/carry-stranded"
check "... and one that moved is not" test ! -e "$WORK/h/bad-marker/w/$CUR/worktrees/.soleur-markers/$C/carry-stranded"
no_name() { R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; mkdir -p "$R/w/$CUR/worktrees"; echo x > "$R/w/$CUR/worktrees/.soleur-markers"; OUT="$(helper "$1" "$R" || true)"; }
no_name "$HELPER" no-name
check "a name that cannot be written: no CARRY_MARKED and no move" bash -c '[[ "$1" != *CARRY_* && -f "$2" ]]' _ "$OUT" "$R/w/$OLD/worktrees/$A/file"
R="$WORK/h/lying-mv"; copy "$R/w" "$OLD" "$A"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nomv:$PATH")"
check "a move that did nothing but exit 0 counts as failed; the copy stays marked, no date is left" \
  bash -c '[[ "$1" == *" moved=0 failed=1 "* && "$(ls "$2/w/$3/worktrees/.soleur-markers/$4")" == carry-stranded ]]' _ "$OUT" "$R" "$CUR" "$A"
check "... marked" marked lying-mv "$A" carry-pending
lost_look() { R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; OUT="$(helper "$1" "$R" PATH="$WORK/nostat:$PATH" BLIND="$R/w/$CUR/worktrees/$A")"; }
lost_look "$HELPER" lost-look
check "the copy moved, but the look after it failed: it counts as failed, and keeps its date and its name" \
  bash -c '[[ "$1" == *" moved=0 failed=1 "* && "$(ls "$2" | tr "\n" " ")" == "carried-20261230T000000Z carry-stranded " ]]' _ "$OUT" "$R/w/$CUR/worktrees/.soleur-markers/$A"
check "... in the new generation" in_new lost-look "$A"
R="$WORK/h/late"; copy "$R/w" "$OLD" "$A"; OUT="$(helper "$HELPER" "$R" CARRY_SECONDS=0 || true)"
check "out of time before every mark is written: no CARRY_MARKED and no move" bash -c '[[ "$1" != *CARRY_* ]]' _ "$OUT"
check "... in place" in_old late "$A"
# The clock passes the limit during the first move. No real waiting: both commands are shims.
mkdir -p "$WORK/clock"
printf '#!/bin/sh\ntouch "$CLOCK"\nexec %s "$@"\n' "$(command -v mv)" > "$WORK/clock/mv"
printf '#!/bin/sh\nif [ "$1" = +%%s ] && [ -e "$CLOCK" ]; then echo 99999999999; else exec %s "$@"; fi\n' "$(command -v date)" > "$WORK/clock/date"
cp "$SHIM/chown" "$WORK/clock/chown"; chmod +x "$WORK/clock/mv" "$WORK/clock/date"
late_move() { R="$WORK/h/$2"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLD" "$B"; OUT="$(helper "$1" "$R" PATH="$WORK/clock:$PATH" CLOCK="$R/clock")"; }
late_move "$HELPER" late-move
check "out of time after the first move: no further copy moves, and it counts as failed" bash -c '[[ "$1" == *CARRY_MARKED*" moved=1 failed=1 "* ]]' _ "$OUT"
check "... the first one is there" in_new late-move "$A"
check "... the second one is in place and marked" bash -c 'exit $(( $1 + $2 ))' _ "$(in_old late-move "$B"; echo $?)" "$(marked late-move "$B" carry-pending; echo $?)"
R="$WORK/h/old-mark"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLD" "$A" carry-pending-live-0a; helper "$HELPER" "$R" CARRY_MODE=keep >/dev/null
check "keep: the copy is named" test -e "$R/w/$CUR/worktrees/.soleur-markers/$A/carry-stranded"
check "keep: a new mark, the earlier deploy's mark goes, nothing moves" bash -c '[[ "$(ls "$1")" == carry-pending-1d ]]' _ "$R/w/$OLD/worktrees/.soleur-markers/$A"
R="$WORK/h/report"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$A"; copy "$R/w" "$OLD" "$B"; hv report "$OLD" "$B $(leftover "$R/w" "$OLD" "$B")"; marker "$R/w" "$OLD" "$B" backup-pending-0d
before="$(cd "$R/w" && mkdir -p "$CUR/worktrees" && find . -printf '%p %i %T@\n' | sort)"; OUT="$(helper "$HELPER" "$R" CARRY_MODE=report)"
check "report: counts what would move, and changes nothing" bash -c '[[ "$1" == *" moved=1 failed=0 conflict=1 "* && "$2" == "$3" ]]' _ "$OUT" "$before" "$(cd "$R/w" && find . -printf '%p %i %T@\n' | sort)"

# replaced <source> <target> <old> <new> [<old> <new> ...]: each old text has to occur exactly once
replaced() {
  python3 -I - "$@" << 'PY'
import sys
src, dst, *pairs = sys.argv[1:]
s = open(src, encoding="utf-8").read()
for old, new in zip(pairs[::2], pairs[1::2]):
    if s.count(old) != 1:
        sys.exit("mutant: %d places for %r" % (s.count(old), old))
    s = s.replace(old, new)
open(dst, "w", encoding="utf-8").write(s)
PY
}
# helper_mutant <name> <old> <new>: MUTANT is the helper with that change
helper_mutant() { printf '%s' "$HELPER" > "$WORK/helper"; replaced "$WORK/helper" "$WORK/helper.m" "${@:2}"; "$SHELL_BIN" -n "$WORK/helper.m"; MUTANT="$(cat "$WORK/helper.m")"; R="$WORK/h/$1"; copy "$R/w" "$OLD" "$A"; }
# The comparison with the second list, which stands behind every guard that a mutant takes away
SECOND='if ! has "$dealt" "$b/${x##*/}"; then unmarked=1; fi'
helper_mutant m-default 'c=unproven
  state' 'c=saved
  state'; helper "$MUTANT" "$R" >/dev/null
check "mutant: a missing verdict read as saved is caught" not in_new m-default "$A"
helper_mutant m-exit-code '[ ! -e "$src" ] && [ ! -L "$src" ] && [ "$(stat -c %i -- "$dst" 2>/dev/null)" = "$i" ]' 'true'
check "mutant: the exit code of mv is caught" bash -c '[[ "$1" == *" moved=1 failed=0 "* && ! -e "$2" ]]' _ "$(helper "$MUTANT" "$R" PATH="$WORK/nomv:$PATH")" "$R/w/$CUR/worktrees/$A"
helper_mutant m-tomb 'unproven) if [ "$tomb" = 1 ]' 'unproven) if false'; marker "$R/w" "$OLDEST" .erased "$(tomb_name "$A")"; helper "$MUTANT" "$R" >/dev/null
check "mutant: no tombstone test without a verdict is caught" in_new m-tomb "$A"
helper_mutant m-backup 'if [ "$pending" = 1 ] && [ "$CARRY_MODE" = true ]; then rm' 'if false; then rm'; hv m-backup "$OLD" "$A gone"; marker "$R/w" "$OLD" "$A" backup-pending-0d; helper "$MUTANT" "$R" >/dev/null
check "mutant: backup-pending protecting a leftover is caught" test -e "$R/w/$OLD/worktrees/.soleur-markers/$A/backup-pending-0d"
helper_mutant m-blind '  case "$s" in bad|lost) unmarked=1 ;; esac
  [ "$s" = ok ] || continue' '  [ "$s" = ok ] || continue' "$SECOND" ':' $'would outweigh it.\n  if [ "$s" = lost ]; then nomark=1; fi' 'would outweigh it.'
check "mutant: a generation that cannot be read, passed over in silence, is caught" bash -c '[[ "$1" == *CARRY_MARKED* ]]' _ "$(helper "$MUTANT" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees")"
helper_mutant m-older '  seen="$seen $decide"' '  :'; copy "$R/w" "$OLDEST" "$A"; hv m-older "$OLD" "$A saved $MARK"; hv m-older "$OLDEST" "$A move live edits"; helper "$MUTANT" "$R" >/dev/null
check "mutant: an older copy that moves over newer saved work is caught" in_new m-older "$A" "$OLDEST"
helper_mutant m-order 'printf "%s\n" $gens | sort -r' 'printf "%s\n" $gens | sort'; newest_first "$MUTANT" m-order
check "mutant: the oldest copy first is caught" not grep -q "$MIDDLE" "$R/w/$CUR/worktrees/$A/file"
helper_mutant m-folder 'then c=disconnected; else c=unread; fi' 'then c=disconnected; else c=disconnected; fi'; hv m-folder "$OLD" "$A disconnected 1.1"; helper "$MUTANT" "$R" >/dev/null
check "mutant: a leftover verdict on another folder is caught" not in_new m-folder "$A"
helper_mutant m-lost '    if [ "$s" = lost ]; then nomark=1; fi' ''; marker "$R/w" "$OLD" "$A" x
check "mutant: a marker folder that failed to list, taken for marked, is caught" bash -c '[[ "$1" == *CARRY_MARKED* ]]' _ "$(helper "$MUTANT" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A")"
# A command that fails in the helper must not read as "there is no copy": without CARRY_MARKED the host does not reap.
failing() { # <folder> <command> <pattern of its arguments>: that call fails, the others work
  mkdir -p "$WORK/$1"; cp "$SHIM/chown" "$WORK/$1/"
  printf '#!/bin/sh\ncase " $* " in %s) exit 2 ;; esac\nexec %s "$@"\n' "$3" "$(command -v "$2")" > "$WORK/$1/$2"; chmod +x "$WORK/$1/$2"
}
failing nosort sort '*" -r "*'; failing nofind find '*'; failing nogrep grep '*" -cxF "*'; cp "$WORK/nostat/stat" "$WORK/nogrep/"; failing nograb grep '*" -a "*'
R="$WORK/h/no-sort"; copy "$R/w" "$OLD" "$A"; hv no-sort "$OLD" "$A move live edits"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nosort:$PATH" || true)"
check "the generations cannot be sorted: no CARRY_MARKED" bash -c '[[ "$1" != *CARRY_MARKED* ]]' _ "$OUT"
helper_mutant m-sort '| sort -r) || exit 5' '| sort -r) || true'; OUT="$(helper "$MUTANT" "$R" PATH="$WORK/nosort:$PATH")"
check "... nor when that failure goes unseen: the second list has a copy that nobody decided" bash -c '[[ "$1" == *CARRY_COUNTS* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
helper_mutant m-sort-alone '| sort -r) || exit 5' '| sort -r) || true' "$SECOND" ':'
check "mutant: no second list is caught" bash -c '[[ "$1" == *CARRY_MARKED* ]]' _ "$(helper "$MUTANT" "$R" PATH="$WORK/nosort:$PATH")"
helper_mutant m-grep "$SECOND" ':'
check "a folder whose kind cannot be read, and a search that fails: not taken for absent" bash -c '[[ "$1" == *CARRY_COUNTS* && "$1" != *CARRY_MARKED* ]]' _ "$(helper "$MUTANT" "$R" PATH="$WORK/nogrep:$PATH" BLIND="$R/w/$OLD/worktrees")"
helper_mutant m-sort-first '| sort -r) || exit 5' '| sort -r) || true'; rm -r "$R/w/$OLD"; copy "$R/w" first-boot "$A"
check "... also in first-boot" bash -c '[[ "$1" == *CARRY_COUNTS* && "$1" != *CARRY_MARKED* ]]' _ "$(helper "$MUTANT" "$R" PATH="$WORK/nosort:$PATH")"
R="$WORK/h/no-find"; copy "$R/w" "$OLD" "$A"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nofind:$PATH")"
check "the second list cannot be read: no CARRY_MARKED" bash -c '[[ "$1" == *" moved=1 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
R="$WORK/h/no-verdict-read"; copy "$R/w" "$OLD" "$A"; hv no-verdict-read "$OLD" "$A move live edits"; marker "$R/w" "$OLDEST" .erased "$(tomb_name "$A")"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nograb:$PATH")"
check "a verdict that cannot be read, on a copy with a tombstone: it moves" bash -c '[[ "$1" == *" moved=1 "*" gone=0 "*" unread=1" ]]' _ "$OUT"
R="$WORK/h/lost-verdicts"; copy "$R/w" "$OLD" "$A"; hv lost-verdicts "$OLD" "$A move live edits"; marker "$R/w" "$OLDEST" .erased "$(tomb_name "$A")"; OUT="$(helper "$HELPER" "$R" PATH="$WORK/nostat:$PATH" BLIND="$R/verdicts/$OLD")"
check "... nor can the file with the verdicts be looked up: the same" bash -c '[[ "$1" == *" moved=1 "*" gone=0 "*" unread=1" ]]' _ "$OUT"
# The reap may be able to read the tombstones that were lost here, and backup-pending does not outweigh one.
R="$WORK/h/lost-tombs"; copy "$R/w" "$OLD" "$A"; hv lost-tombs "$OLD" "$A move live edits"; marker "$R/w" "$OLD" "$A" backup-pending-0d; marker "$R/w" "$OLDEST" .erased "$(tomb_name "$A")"
OUT="$(helper "$HELPER" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLDEST/worktrees/.soleur-markers/.erased")"
check "tombstones that cannot be listed: no CARRY_MARKED" bash -c '[[ "$1" == *" backup_pending=1 "* && "$1" != *CARRY_MARKED* ]]' _ "$OUT"
check "... with them, a live mark outweighs the tombstone" bash -c '[[ "$1" == *CARRY_MARKED* && "$2" == 0 ]]' _ "$(helper "$HELPER" "$R")" "$(marked lost-tombs "$A" carry-pending-live; echo $?)"
# The counts of `report` decide on `true`
R="$WORK/h/report-blind"; copy "$R/w" "$OLD" "$A"; copy "$R/w" "$OLDEST" "$B"; OUT="$(helper "$HELPER" "$R" CARRY_MODE=report PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees" || echo "rc=$?")"
check "report: a generation that cannot be read gives no counts" test "$OUT" = rc=5
R="$WORK/h/report-odd"; copy "$R/w" "$OLD" "$A"; echo x > "$R/w/$OLD/worktrees/$B"
check "... a file with the name of a workspace does not stop them" bash -c '[[ "$1" == "CARRY_COUNTS "*" moved=1 "* ]]' _ "$(helper "$HELPER" "$R" CARRY_MODE=report)"
R="$WORK/h/second-list"; copy "$R/w" "$OLD" "$A"; copy "$R/w" canary-20261201T000000Z-1 "$B"; copy "$R/w" "$CUR" "$C"; echo x > "$R/w/$OLD/worktrees/$B"; ln -s nowhere "$R/w/$OLD/worktrees/$C"; mkdir -p "$R/w/$OLD/worktrees/$B x" "$R/w/$OLD/claude/$C"
check "a file, a link, a canary and the new generation do not hold the reap back" bash -c '[[ "$1" == *CARRY_MARKED*" moved=1 "* ]]' _ "$(helper "$HELPER" "$R")"

# --- the reap with a read that fails: its own script, on made-up generations
REAP="$(sed -n "s/^ *\"\$VERIFIED_REF\" -c '\(set -eu; case \"\$TARGET_GEN\".*\)' 200>&-\$/\1/p" "$DEPLOY_SCRIPT")"
check "the reap's script was found" bash -c '[[ "$1" == *"tomb()"*"reaped_count="* ]]' _ "$REAP"
reap() { # <script> <root> [VAR=value ...]
  local script="$1" root="$2"
  shift 2
  assert_fixture_dir "$root"
  mkdir -p "$root/w/$CUR/worktrees"
  env PATH="$SHIM:$PATH" REAP_MODE=except TARGET_GEN="$CUR" CARRY_ID=1d "$@" "$SHELL_BIN" -c "${script//\/worktrees-root/$root/w}" 2>&1
}
reap_mutant() { printf '%s' "$REAP" > "$WORK/reap"; replaced "$WORK/reap" "$WORK/reap.m" "$@"; "$SHELL_BIN" -n "$WORK/reap.m"; MUTANT="$(cat "$WORK/reap.m")"; }
# reap_host <case>: A has a tombstone and a live mark, B a mark, C a tombstone only; E has a tombstone and no marker folder
reap_host() {
  R="$WORK/h/$1"; for c in "$A" "$B" "$C" "$E"; do copy "$R/w" "$OLD" "$c"; done
  marker "$R/w" "$OLD" "$A" carry-pending-live-1d; marker "$R/w" "$OLD" "$B" carry-pending-1d; marker "$R/w" "$OLD" "$C" last-session
  for c in "$A" "$C" "$E"; do marker "$R/w" "$OLDEST" .erased "$(tomb_name "$c")"; done
}
kept_are() { [[ "$(cd "$WORK/h/$1/w" && find . -path "./$OLD/worktrees/*/file" | cut -d/ -f4 | sort | tr '\n' ' ')" == "$(printf '%s\n' "${@:2}" | sort | tr '\n' ' ')" ]]; }
tomb_stays() { [[ -e "$WORK/h/$1/w/$CUR/worktrees/.soleur-markers/.erased/$(tomb_name "$2")" ]]; }
printf '#!/bin/sh\nfor a; do :; done\nif [ "$a" = "$BLIND" ] || [ "$a" = "${BLIND2:-}" ]; then exit 2; fi\nexec /bin/ls "$@"\n' > "$WORK/blindls/ls"
reap_host reap-ok; OUT="$(reap "$REAP" "$R")"
check "the reap keeps the marked copies, also against a tombstone, and deletes the erased ones" kept_are reap-ok "$A" "$B"
check "... no tombstone is left behind" not tomb_stays reap-ok "$C"
reap_host reap-blind; OUT="$(reap "$REAP" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A")"
check "a marker folder that fails to list: a live copy with an old tombstone stays" kept_are reap-blind "$A" "$B"
check "... it is reported, and the tombstone stays" bash -c '[[ "$1" != *" delete_failed_count=0 "* && "$2" == 0 ]]' _ "$OUT" "$(tomb_stays reap-blind "$A"; echo $?)"
reap_host reap-blind-all; reap "$REAP" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A" BLIND2="$R/w/$OLD/worktrees/.soleur-markers" > /dev/null
check "... also when the folder above it fails" bash -c 'exit $(( $1 + $2 ))' _ "$([[ -e "$R/w/$OLD/worktrees/$A/file" && -e "$R/w/$OLD/worktrees/$B/file" ]]; echo $?)" "$(tomb_stays reap-blind-all "$A"; echo $?)"
reap_mutant 'elif tl=$(ls -A -- "$pm" 2>/dev/null); then if isin "$tl" "$i"; then fl=$((fl + 1)); return 1; fi; elif [ -e "$pm" ] || [ -z "$wl" ] || isin "$wl" .soleur-markers; then fl=$((fl + 1)); return 1; fi;' 'fi;'
reap_host reap-m-blind; reap "$MUTANT" "$R" PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A" > /dev/null
check "mutant: a failed list read as no mark is caught" kept_are reap-m-blind "$B"
R="$WORK/h/reap-no-markers"; copy "$R/w" "$OLD" "$A"; marker "$R/w" "$OLDEST" .erased "$(tomb_name "$A")"; reap "$REAP" "$R" > /dev/null
check "a generation without any marker goes whole" test ! -e "$R/w/$OLD/worktrees/$A"
# The first list of the copies fails, the next one works, and the marker folder cannot be read at all.
mkdir -p "$WORK/oncels"; cp "$WORK/blindls/chown" "$WORK/oncels/"
printf '#!/bin/sh\nfor a; do :; done\nif [ "$a" = "$ONCE" ] && [ ! -e "$ONCE_SEEN" ]; then touch "$ONCE_SEEN"; exit 2; fi\nexec "$BLINDLS" "$@"\n' > "$WORK/oncels/ls"; chmod +x "$WORK/oncels/ls"
reap_mutant 'elif [ -e "$pm" ] || [ -z "$wl" ]' 'elif false || [ -z "$wl" ]'; reap_host reap-no-list
OUT="$(reap "$MUTANT" "$R" PATH="$WORK/oncels:$PATH" BLINDLS="$WORK/blindls/ls" ONCE="$R/w/$OLD/worktrees" ONCE_SEEN="$R/seen" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A" BLIND2="$R/w/$OLD/worktrees/.soleur-markers")"
check "a copy whose marker folder nobody can list is kept, and so is its tombstone" bash -c '[[ -e "$4" && "$1" != *" delete_failed_count=0 "* && "$2" == 0 && "$3" == 0 ]]' _ "$OUT" "$([[ -e "$R/w/$OLD/worktrees/$A/file" ]]; echo $?)" "$(tomb_stays reap-no-list "$A"; echo $?)" "$R/seen"
# With the setting absent there is no id, and the reap does what it did before this step.
reap_host reap-off; for c in "$A" "$B"; do marker "$R/w" "$OLD" "$c" backup-pending-0d; done
reap "$REAP" "$R" CARRY_ID= PATH="$WORK/blindls:$PATH" BLIND="$R/w/$OLD/worktrees/.soleur-markers/$A" > /dev/null
check "absent: a tombstone decides, also when the marker folder cannot be listed" kept_are reap-off "$B"
# A shell pattern that cannot read its folder stays as it is, without an error.
GLOB='for e in "$pm"/* "$pm"/.[!.]* "$pm"/..?*; do n=$(basename "$e"); vis='; NOGLOB='for e in "$pm/*" "$pm/.[!.]*" "$pm/..?*"; do n=$(basename "$e"); vis='
reap_mutant "$GLOB" "$NOGLOB"; reap_host reap-noglob; OUT="$(reap "$MUTANT" "$R")"
check "a pattern that reads nothing: every marked copy stays" bash -c '[[ "$1" == *" retained_count=1 "*":ws_probe_failed"* && "$2" == 0 ]]' _ "$OUT" "$([[ -e "$R/w/$OLD/worktrees/$A/file" && -e "$R/w/$OLD/worktrees/$B/file" ]]; echo $?)"
reap_mutant "$GLOB" "$NOGLOB" 'if [ "${#n}" -eq 36 ] && ! isin "$vis" "$n"' 'if false'; reap_host reap-m-glob; reap "$MUTANT" "$R" > /dev/null
check "mutant: names that the pattern did not give, passed over, is caught" test ! -e "$R/w/$OLD"

reap_mutant "$GLOB" "$NOGLOB" 'if [ "$st" = 0 ]; then for e in "$wt"/* "$wt"/.[!.]* "$wt"/..?*; do' 'if [ "$st" = 0 ]; then for e in "$wt/*"; do'; reap_host reap-noglobs; OUT="$(reap "$MUTANT" "$R")"
check "... in both folders: an erased copy that stays keeps its tombstone" bash -c '[[ "$1" != *" delete_failed_count=0 "* && "$2" == 0 && "$3" == 0 ]]' _ "$OUT" "$([[ -e "$R/w/$OLD/worktrees/$C/file" ]]; echo $?)" "$(tomb_stays reap-noglobs "$C"; echo $?)"
reap_mutant "$GLOB" "$NOGLOB"; reap_host reap-off-glob; reap "$MUTANT" "$R" CARRY_ID= > /dev/null
check "... absent: as before, the generation goes" test ! -e "$R/w/$OLD"

helper_mutant m-forgets ' || has "$olders" "$n"' ''; later_deploy "$MUTANT" m-forgets marked
check "mutant: an older copy that comes back at the next deploy is caught" bash -c '[[ "$1" == *" moved=1 "* ]]' _ "$OUT"
helper_mutant m-unseen '""|directory) unmarked=1' '"") :'; listed_only "$MUTANT" m-unseen "/$OLD/worktrees" "$B"
check "mutant: a listed copy that is passed over is caught" bash -c '[[ "$1" == *CARRY_MARKED* ]]' _ "$OUT"
helper_mutant m-odd ' && ! has "$olders" "$n"' ''; odd_older "$MUTANT" m-odd dir
check "mutant: an odd carry-older that stops every deploy is caught" bash -c '[[ "$1" != *CARRY_COUNTS* ]]' _ "$OUT"
helper_mutant m-rival '    if listed carry-older; then continue; fi' ''; failed_start "$MUTANT" m-rival
check "mutant: an older copy that holds back the newest one is caught" bash -c '[[ "$1" == *" moved=0 "* ]]' _ "$OUT"
helper_mutant m-decides 'olders="$olders $n"; continue; fi' 'olders="$olders $n"; fi'; first_boot "$MUTANT" m-decides "$CUR"
check "mutant: an older copy that decides again is caught" not in_next "$R" first-boot
helper_mutant m-used 'if [ "$b" != "$CARRY_MOUNTED" ]; then olders' 'if true; then olders'; used_again "$MUTANT" m-used
check "mutant: a marker that outlives the use of its copy is caught" not in_next "$R" "$OLDEST"
helper_mutant m-unnamed '&& there "$nr/.soleur-markers/$n/carry-stranded" || exit 5' '&& there "$nr/.soleur-markers/$n/carry-stranded" || true'; no_name "$MUTANT" m-unnamed
check "mutant: going on without a name is caught" bash -c '[[ "$1" == *CARRY_MARKED* ]]' _ "$OUT"
helper_mutant m-late 'if [ "$over" = 0 ] && late' 'if false'; late_move "$MUTANT" m-late
check "mutant: a move that ignores the clock is caught" in_new m-late "$B"
helper_mutant m-look '    if [ -e "$src" ] || [ -L "$src" ]; then rm' '    if true; then rm'; lost_look "$MUTANT" m-look
check "mutant: a moved copy that loses its date is caught" test ! -e "$R/w/$CUR/worktrees/.soleur-markers/$A/carried-20261230T000000Z"
helper_mutant m-saved 'saved) if [ "$pending" = 1 ]' 'saved) if false'; marker "$R/w" "$OLD" "$A" backup-pending-0d; hv m-saved "$OLD" "$A saved $MARK"
check "mutant: a copy that stays, counted as saved, is caught" bash -c '[[ "$1" == *" saved=1 "*" backup_pending=0 "* ]]' _ "$(helper "$MUTANT" "$R")"
helper_mutant m-hash '    if [ "${#h}" -ne 64 ]; then exit 5; fi' '    :'
check "mutant: an empty hash that counts as erased is caught" bash -c '[[ "$1" == *CARRY_MARKED*" gone=1 "* ]]' _ "$(helper "$MUTANT" "$R" PATH="$WORK/nohash:$PATH")"
TUPLE="$WORK/tuple/apps/web-platform/infra"; mkdir -p "$TUPLE"; cp "$SCRIPT_DIR/cloud-init.yml" "$TUPLE/"
tuple_refuses() { replaced "$DEPLOY_SCRIPT" "$TUPLE/ci-deploy.sh" "$1" "$2" || return 1; ! python3 -I "$SCRIPT_DIR/lib/docker-run-tuple.py" check --root "$WORK/tuple" >/dev/null; }
cp "$DEPLOY_SCRIPT" "$TUPLE/ci-deploy.sh"
check "the closed set of container options accepts the script" python3 -I "$SCRIPT_DIR/lib/docker-run-tuple.py" check --root "$WORK/tuple"
check "mutant: a log driver for the helper is refused" tuple_refuses '--name soleur-worktree-carry --network=none --log-driver none' '--name soleur-worktree-carry --network=none --log-driver journald'
check "mutant: a log driver for the check is refused" tuple_refuses '--name soleur-worktree-carry-check --log-driver none' '--name soleur-worktree-carry-check --log-driver journald'
for c in ' --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER:' ' --cap-add CHOWN:' ' --cap-add FOWNER:' ' --cap-add FOWNER: --cap-add FOWNER --cap-add SYS_ADMIN' ' --cap-add FOWNER --security-opt no-new-privileges: --cap-add FOWNER' \
  ' --cap-drop ALL --cap-add DAC_OVERRIDE --security-opt: --security-opt' ' --cap-drop ALL --cap-add DAC_OVERRIDE --security-opt no-new-privileges: --cap-drop ALL --cap-add DAC_OVERRIDE' ' --cap-drop ALL --cap-add DAC_OVERRIDE --security-opt: --cap-drop ALL --cap-add DAC_OVERRIDE --cap-add CHOWN --security-opt'; do
  check "mutant: other rights for a root container are refused (${c%%:*} -> ${c#*:})" tuple_refuses "${c%%:*}" "${c#*:}"
done
check "mutant: another command before the helper is refused" tuple_refuses 'timeout -k 2 "$CARRY_MOVE_HARD_SECS" docker run' 'sudo docker run'
check "mutant: no limit on the host for the helper is refused" tuple_refuses 'timeout -k 2 "$CARRY_MOVE_HARD_SECS" docker run' 'docker run'
check "mutant: ... nor for the second look" tuple_refuses 'timeout -k 2 "$hard" docker run' 'docker run'
check "mutant: ... nor for the check" tuple_refuses 'timeout -k 5 "$hard" docker run' 'docker run'
check "mutant: ... nor for the clean-up of the folder" tuple_refuses 'timeout -k 2 20 docker run' 'docker run'
# The outage that ADR-358 promises: the second look with its margin and 2 s on top, the move with 2 s, and the removal of its container with 2 s
secs() { sed -nE "s/^readonly $1=(\"\\\$\{$1:-)?([0-9]+)(\}\")?\$/\2/p" "$DEPLOY_SCRIPT"; }
margin="$(sed -nE '/^carry_recheck_generation\(\)/,/^}/s/.* hard="\$\(\(\$2 \+ ([0-9]+)\)\)".*/\1/p' "$DEPLOY_SCRIPT")"
removal="$(sed -nE '/^carry_over\(\)/,/^}/s/.* timeout -k 2 ([0-9]+) docker rm -f soleur-worktree-carry >.*/\1/p' "$DEPLOY_SCRIPT")"
check "the limits are in order, and at most 55 s together" bash -c '[[ -n "$5" && -n "$6" ]] && (( $1 > 0 && $2 < $3 && $3 < $4 && $1 + $5 + 2 + $4 + 2 + $6 + 2 <= 55 ))' _ "$(secs CARRY_RECHECK_SECS)" "$(secs CARRY_MOVE_SECS)" "$(secs CARRY_MOVE_STOP_SECS)" "$(secs CARRY_MOVE_HARD_SECS)" "$margin" "$removal"
check "mutant: source and target on two mounts are refused" tuple_refuses '      --mount "type=bind,src=$WORKTREE_HOST_ROOT,dst=/worktrees-root$ro" \' '      --mount "type=bind,src=$WORKTREE_HOST_ROOT/$gen,dst=/from" --mount "type=bind,src=$WORKTREE_HOST_ROOT/$PROD_WORKTREE_GEN,dst=/to" \'

# --- whole deploys ----------------------------------------------------------------------------------------------
# new_host <name>: a host whose running app has $OLD mounted
new_host() {
  D="$WORK/d/$1"
  W="$D/mnt/worktrees"
  assert_fixture_dir "$D"
  mkdir -p "$W/$OLD/worktrees" "$W/$OLD/claude"
  echo "$OLD" > "$D/mounted"
}
# deploy <setting line or -> [VAR=value ...]: one deploy of the host in $D. Leaves out, log, sentry, state, docker.log; MOUNTED is what the app then has.
deploy() {
  local setting="$1" n
  shift
  assert_fixture_dir "$D"
  n="$(($(cat "$D/n" 2>/dev/null || echo 0) + 1))"
  echo "$n" > "$D/n"
  rm -f "$D"/{out,log,sentry,state,docker.log,at.start}
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    M="$D/bin$n"
    mkdir -p "$M"
    MOCK_DIR="$M"
    # The scaffold has one set of these for the whole suite; deploys that run at the same time need their own.
    mkdir -p "$D/tmp$n/probe" "$D/tmp$n/docker" "$D/tmp$n/link" "$D/tmp$n/files"
    export TMPDIR="$D/tmp$n/files"
    export CANARY_PROBE_TMPDIR="$D/tmp$n/probe" SDK_BASH_SMOKE_STATE_FILE="$D/tmp$n/probe/sdk-bash-smoke.json" DEPLOY_DOCKER_CONFIG_DIR="$D/tmp$n/docker"
    export MOCK_WORKTREES_REAP_PATH_PREPEND="$SHIM" MOCK_WORKTREES_REAP_SHELL="$SHELL_BIN" MOCK_METADATA_HOSTNAME=soleur-web-3 SOLEUR_PROXY_BIND_OVERRIDE=10.0.1.12
    export INNGEST_LINK_DIR="$D/tmp$n/link/inngest-link" MOCK_SLEEP_CAP_MARKER="$D/tmp$n/sleep-cap"
    export MOCK_DIR WORKTREE_HOST_ROOT="$W" FLUSH_SCRATCH_ROOT="$D/mnt/worktree-flush" PLUGIN_MOUNT_DIR="$D/plugin"
    export CI_DEPLOY_LOCK="$D/lock" CI_DEPLOY_STATE="$D/state" CRON_DEPLOY_LEASE_FILE="$D/lease" CRON_DRAIN_STATE_FILE="$D/drain.json"
    export MOCK_LOGGER_CAPTURE_FILE="$D/log" MOCK_SENTRY_CAPTURE_FILE="$D/sentry" MOCK_GAK_PRD_BODY="$D/prd.env" MOCK_DOCKER_MODE=trace
    printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock\nGIT_DATA_STORE_ENABLED=true\nSTRIPE_SECRET_KEY=synthetic-stripe\n' > "$D/prd.env"
    if [[ "$setting" != - ]]; then echo "WORKTREE_CARRY_UNSAVED=$setting" >> "$D/prd.env"; fi
    create_base_mocks "$M"
    mv "$M/docker" "$M/docker.base"
    cat > "$M/docker" << 'STUB'
#!/bin/bash
printf '%s\n' "${*//$'\n'/ }" >> "$CD_D/docker.log"
name="" prev="" script="" root="" verdicts="" gen="" envfile=""
for a in "$@"; do
  case "$prev:$a" in
    --name:*) name="$a" ;;
    --mount:*dst=/worktrees-root*) root="${a#*src=}"; root="${root%%,*}" ;;
    --mount:*dst=/var/lib/soleur/worktrees*) root="${a#*src=}"; root="${root%%,*}" ;;
    --mount:*dst=/verdicts*) verdicts="${a#*src=}"; verdicts="${verdicts%%,*}" ;;
    --env-file:*) envfile="$a" ;;
    --mount:*dst=/flush*) root="${a#*src=}"; root="${root%%,*}" ;;
    -e:SOLEUR_FLUSH_GENERATION=*) gen="${a#*=}" ;;
    -e:CARRY_*) export "${a?}" ;;
    -c:*) script="$a" ;;
  esac
  prev="$a"
done
state_of() { (cd "$1" && find . -printf '%p %i %C@ %s\n' | sort | sha256sum | cut -c1-64); }
case "$1:$name" in
  run:soleur-worktree-carry-check)
    [[ "$script" == *"/app/dist/server/worktree-flush.cjs carry-check "* ]] || exit 64
    cut -d= -f1 "$envfile" > "$CD_D/check.env"
    [[ "${CD_CHECK_FAILS:-}" != *"$gen"* && "${CD_CHECK_FAILS:-}" != all ]] || { echo "WORKTREE_CARRY_CHECK store_disabled"; exit 3; }
    for c in "$root"/*-*-*-*-*; do
      [[ -d "$c" ]] || continue
      if [[ -f "$c/.v" ]]; then v="$(cat "$c/.v")"; else v="saved $(state_of "$c")"; fi
      printf '%s %s\n' "$(basename "$c")" "$v"
    done > "$verdicts/$gen"
    [[ -z "${CD_CHECK_HALF:-}" ]] || { sed -i '$d' "$verdicts/$gen"; exit 124; }
    echo "WORKTREE_CARRY_CHECK complete"
    exit 0 ;;
  run:soleur-worktree-carry-recheck)
    [[ "$script" == *"/app/dist/server/worktree-flush.cjs carry-recheck" ]] || exit 64
    [[ -z "${CD_RECHECK_FAILS:-}" ]] || exit 124
    [[ -z "${CD_RECHECK_HANGS:-}" ]] || exec /usr/bin/tail -f /dev/null
    while read -r id v mark; do [[ "$v" != saved || "$(state_of "$root/$id")" != "$mark" ]] || echo "$id"; done < "$verdicts/$gen" > "$verdicts/$gen.same"
    echo "WORKTREE_CARRY_CHECK complete"
    exit 0 ;;
  run:soleur-worktree-carry)
    [[ -z "${CD_CHOWN_FAILS:-}" ]] || printf '#!/bin/sh\nexit 1\n' > "$(dirname "$0")/chown"
    [[ -z "${CD_LS_FAILS:-}" ]] || { printf '#!/bin/sh\nfor a; do :; done\ncase "$a" in */prod-*/worktrees) exit 2 ;; esac\nexec /bin/ls "$@"\n' > "$(dirname "$0")/ls"; chmod +x "$(dirname "$0")/ls"; }
    [[ -z "${CD_KILL_AT_MOVE:-}" ]] || { printf '#!/bin/sh\nkill -9 $PPID\n' > "$(dirname "$0")/mv"; chmod +x "$(dirname "$0")/mv"; }
    [[ -z "${CD_MOVE_HANGS:-}" ]] || { printf '#!/bin/sh\nexec /usr/bin/tail -f /dev/null\n' > "$(dirname "$0")/mv"; chmod +x "$(dirname "$0")/mv"; }
    export CARRY_HELPER="${CARRY_HELPER//r=\/worktrees-root; v=\/verdicts/r=$root; v=$verdicts}"
    script="${script//\/bin\/sh/$CD_SHELL}"
    [[ -z "${CD_CONTAINER_HANGS:-}" ]] || script="${script/echo CARRY_ENDED/exec \/usr\/bin\/tail -f \/dev\/null}"
    PATH="$(dirname "$0"):/usr/local/bin:/usr/bin:/bin" "$CD_SHELL" -c "$script"
    rc=$?
    rm -f "$(dirname "$0")/mv" "$(dirname "$0")/ls"
    [[ -z "${CD_LINK_MARKS:-}" ]] || for m in "$root"/*/worktrees/.soleur-markers/*/carry-pending-*; do rm "$m"; ln -s nowhere "$m"; done
    [[ -z "${CD_UNMOUNT:-}" ]] || printf '#!/bin/sh\necho /dev/sda1\n' > "$(dirname "$0")/findmnt"
    exit $rc ;;
  run:soleur-worktree-carry-clean) "$CD_SHELL" -c "${script//\/flush/$root}"; exit $? ;;
  run:soleur-web-platform)
    new="$(basename "$(dirname "$(sed -n 's/.*-v \([^ ]*\):\/var\/lib\/soleur\/worktrees .*/\1/p' <<<"$*")")")"
    (cd "$CD_D/mnt/worktrees" && find . -name file | sort) > "$CD_D/at.start"
    [[ -n "${CD_START_FAILS:-}" ]] || echo "$new" > "$CD_D/mounted"
    [[ -z "${CD_START_FAILS:-}" ]] || exit 1 ;;
  stop:) if [[ "${*: -1}" == soleur-web-platform && -x "$CD_D/on-stop" ]]; then "$CD_D/on-stop"; fi ;;
  rm:)
    # The first removal of the clean-up at the end of the script: what had reached Sentry by then?
    [[ "$*" != *soleur-worktree-carry-check\ soleur-worktree-carry-recheck* ]] || cp "$CD_D/sentry" "$CD_D/sentry.rm" 2>/dev/null || true
    [[ "$*" != *soleur-worktree-carry* ]] || exit 0 ;;
  inspect:) if [[ "$*" == *.Mounts* ]]; then [[ -z "${CD_INSPECT_FAILS:-}" ]] || exit 1; echo "$CD_D/mnt/worktrees/$(cat "$CD_D/mounted")/worktrees"; exit 0; fi ;;
esac
exec "$0.base" "$@"
STUB
    chmod +x "$M/docker"
    printf '#!/bin/sh\ncase "${CD_NO_FOLDER:-}:$*" in 1:*/worktree-flush/carry/*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v mkdir)" > "$M/mkdir"; chmod +x "$M/mkdir"
    printf '#!/bin/sh\ncase "${CD_RM_FAILS:-}:$*" in folder:*/worktree-flush/carry|files:*/carry-env.*) exit 1 ;; esac\nPATH="%s"\nexec rm "$@"\n' "$TEST_PATH_BASE" > "$M/rm"; chmod +x "$M/rm"
    printf '#!/bin/sh\ncase "${CD_NO_LIST:-}:$*" in 1:*"/mnt/worktrees -mindepth 1 -maxdepth 1 -type d -printf "*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v find)" > "$M/find"; chmod +x "$M/find"
    printf '#!/bin/sh\ncase "${CD_NO_RECORD:-}:$*" in 1:*/worktree-flush/carry-on) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v touch)" > "$M/touch"; chmod +x "$M/touch"
    export CD_D="$D" CD_SHELL="$SHELL_BIN"
    # shellcheck disable=SC2163
    for kv in "$@"; do export "$kv"; done
    export DOPPLER_TOKEN="dp.st.prd.mock-token" PATH="$M:$TEST_PATH_BASE" CANARY_LAYER_3_SCRIPT="$M/canary-bundle-claim-check.sh"
    bash "${CD_SCRIPT:-$DEPLOY_SCRIPT}"
  ) > "$D/out" 2>&1 < /dev/null || true
}
# keep_as <name>: the files of the last deploy, for a scenario with several
keep_as() { mkdir -p "$D/$1" && cp "$D"/{out,log,sentry,state,docker.log,at.start,mounted} "$D/$1/" 2>/dev/null || true; (cd "$W" && find . | sort) > "$D/$1/tree"; }

# last-session is there on every host: the app writes it whatever the setting is.
s_off() { new_host "$1"; copy "$W" "$OLD" "$A" "move live edits"; marker "$W" "$OLD" "$A" last-session; deploy "$2"; keep_as 1; }
# A host where the count (#12870) has run: its folder is there, the record is not.
s_counted() { new_host counted; mkdir -p "$D/mnt/worktree-flush/scratch"; copy "$W" "$OLD" "$A" "move live edits"; deploy -; keep_as 1; }
s_true() {
  new_host true
  copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B"; copy "$W" "$OLDEST" "$C" "move live no-entry"; copy "$W" first-boot "$E" "move unproven"
  mkdir -p "$W/$OLD/worktrees/$A/.git/worktrees/x" "$W/$OLD/worktrees/$A/x"; echo "gitdir: ../.git/worktrees/x" > "$W/$OLD/worktrees/$A/x/.git"
  (cd "$W/$OLD/worktrees/$A" && find . -printf '%p %i %s\n' | sort) > "$D/before"
  deploy true; keep_as 1
  (cd "$W/$(cat "$D/mounted")/worktrees/$A" && find . -printf '%p %i %s\n' | sort) > "$D/after" 2>/dev/null || true
  copy "$W" "$(cat "$D/mounted")" "$B"
  deploy true; keep_as 2
}
s_late_edit() {
  new_host late-edit; copy "$W" "$OLD" "$A"; copy "$W" "$OLD" "$B"
  printf '#!/bin/sh\necho late >> %s\nls "$TMPDIR" > %s\n' "$W/$OLD/worktrees/$A/file" "$D/at.stop" > "$D/on-stop"; chmod +x "$D/on-stop"
  deploy true; keep_as 1
}
s_invalid() {
  new_host invalid; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B"; copy "$W" "$OLD" "$C"; marker "$W" "$OLD" .erased "$(tomb_name "$C")"
  deploy TRUE; keep_as 1
}
s_dropped() { # <name> <the setting afterwards>
  new_host "$1"; copy "$W" "$OLD" "$A" "move live edits"; deploy true
  copy "$W" "$(cat "$D/mounted")" "$B"
  deploy "$2"; keep_as 1
  if [[ -e "$D/mnt/worktree-flush/carry-on" ]]; then echo yes; else echo no; fi > "$D/recorded"
}
s_report() { new_host report; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B"; deploy report; keep_as 1; if [[ -e "$D/mnt/worktree-flush/carry-on" ]]; then echo yes; else echo no; fi > "$D/recorded"; }
s_unmarked() { new_host unmarked; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B"; deploy true CD_CHOWN_FAILS=1; keep_as 1; }
s_killed() { new_host killed; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B" "move unproven"; copy "$W" "$OLD" "$C"; deploy true CD_KILL_AT_MOVE=1; keep_as 1; }
s_stale_mark() {
  # A live copy could not be moved and stays marked. Then its account is erased.
  new_host stale-mark; copy "$W" "$OLD" "$A" "move live edits"; deploy true CD_KILL_AT_MOVE=1; keep_as 1
  marker "$W" "$(cat "$D/mounted")" .erased "$(tomb_name "$A")"; echo gone > "$W/$OLD/worktrees/$A/.v"
  deploy true; keep_as 2
}
s_unfinished() {
  new_host unfinished; copy "$W" "$OLD" "$A"; copy "$W" "$OLD" "$B"; copy "$W" "$OLD" "$C"; marker "$W" "$OLD" .erased "$(tomb_name "$C")"
  deploy true CD_CHECK_FAILS=all; keep_as 1
  deploy true; keep_as 2
}
s_half() { new_host half; copy "$W" "$OLD" "$A"; copy "$W" "$OLD" "$B"; deploy true CD_CHECK_HALF=1; keep_as 1; }
s_start_fails() {
  new_host start-fails; copy "$W" "$OLD" "$A" "move live edits"; deploy true CD_START_FAILS=1; keep_as 1
  deploy true CD_INSPECT_FAILS=1; keep_as 2
}
s_dates() {
  new_host dates; copy "$W" "$OLD" "$A" "move live edits"; deploy true
  mv "$W/$(cat "$D/mounted")/worktrees/.soleur-markers/$A"/carried-* "$W/$(cat "$D/mounted")/worktrees/.soleur-markers/$A/carried-20261227T000000Z"
  deploy true; keep_as 1
}
s_dropped_absent() { s_dropped dropped-absent -; }
s_leftover() { new_host leftover; mkdir -p "$D/mnt/worktree-flush/carry/verdicts"; echo "$A gone" > "$D/mnt/worktree-flush/carry/verdicts/$OLD"; deploy false; keep_as 1; }
s_refused() { new_host refused; copy "$W" "$OLD" "$A" "move live edits"; deploy true MOCK_FINDMNT_FAIL_ON_MATCH="/worktree-flush" MOCK_FINDMNT_FAIL_SOURCE=/dev/sda1; keep_as 1; }

# The first deploy with `true` cannot make its folder. Then the setting is removed.
s_no_folder() { new_host no-folder; copy "$W" "$OLD" "$A" "move live edits"; deploy true CD_NO_FOLDER=1; keep_as 1; deploy -; keep_as 2; }
s_no_touch() { new_host no-touch; copy "$W" "$OLD" "$A" "move live edits"; deploy true CD_NO_RECORD=1; keep_as 1; deploy -; keep_as 2; }
s_no_record() { new_host no-record; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B"; mkdir -p "$D/mnt/worktree-flush"; ln -s nowhere "$D/mnt/worktree-flush/carry-on"; deploy true; keep_as 1; }
# The marks are there, but a test that follows them says no: being listed has to be enough for the reap.
s_link_marks() {
  new_host link-marks; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B" "move live edits"; copy "$W" "$OLD" "$C" "move unproven"; marker "$W" "$OLDEST" .erased "$(tomb_name "$A")"
  deploy true CD_KILL_AT_MOVE=1 CD_LINK_MARKS=1; keep_as 1
}
s_not_listed() { new_host not-listed; copy "$W" "$OLD" "$A"; deploy true CD_NO_LIST=1; keep_as 1; }
# A killed deploy left its verdicts, and they cannot be removed. The user has worked in the copy since.
s_old_verdicts() { # <name> <setting>
  new_host "$1"; copy "$W" "$OLDEST" "$A" "move live edits"; mkdir -p "$D/mnt/worktree-flush/carry/verdicts"; printf '%s saved %064d\n' "$A" 0 > "$D/mnt/worktree-flush/carry/verdicts/$OLDEST"
  deploy "$2" CD_RM_FAILS=folder CD_CHECK_FAILS=all; keep_as 1
}
s_files_stay() { new_host files-stay; copy "$W" "$OLD" "$A" "move live edits"; deploy true CD_RM_FAILS=files; keep_as 1; }
s_report_blind() { new_host report-blind; copy "$W" "$OLD" "$A" "move live edits"; deploy report CD_LS_FAILS=1; keep_as 1; }
s_recheck_fails() { new_host recheck-fails; copy "$W" "$OLD" "$A"; deploy true CD_RECHECK_FAILS=1; keep_as 1; }
s_recheck_hangs() { new_host recheck-hangs; copy "$W" "$OLD" "$A"; deploy true CD_RECHECK_HANGS=1; keep_as 1; }
s_older_later() {
  new_host older-later; copy "$W" "$OLD" "$A"; copy "$W" "$OLDEST" "$A" "move live edits"
  deploy true; keep_as 1
  deploy true; keep_as 2
}
s_hangs() { new_host hangs; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B"; deploy true CD_MOVE_HANGS=1 CARRY_MOVE_STOP_SECS=15; keep_as 1; }
s_container_hangs() { new_host container-hangs; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLD" "$B"; deploy true CD_CONTAINER_HANGS=1 CARRY_MOVE_HARD_SECS=10; keep_as 1; }
s_pre_run() { new_host pre-run; copy "$W" "$OLD" "$A" "move live edits"; deploy true CD_UNMOUNT=1; keep_as 1; }
s_ends() { new_host ends; copy "$W" "$OLD" "$A" "move live edits"; copy "$W" "$OLDEST" "$A" "move live edits"; deploy true; keep_as 1; }
s_gone_later() {
  # The owner deletes the account between the check and the stop: a mark, a backup-pending marker and a tombstone. The next check finds the owner gone.
  new_host gone-later; copy "$W" "$OLDEST" "$A" "move live edits"; marker "$W" "$OLDEST" "$A" backup-pending-0d; marker "$W" "$OLD" .erased "$(tomb_name "$A")"; marker "$W" "$OLD" .erased "$(tomb_name "$C")"
  deploy true; keep_as 1
  echo gone > "$W/$OLDEST/worktrees/$A/.v"; deploy true; keep_as 2
}

# at_most <n> <command...>: starts it once fewer than n jobs run. The deploys are independent; each has its own folder.
at_most() { local n="$1"; shift; while (( $(jobs -rp | wc -l) >= n )); do wait -n || true; done; "$@" & }
JOBS="${CARRY_TEST_JOBS:-6}"
at_most "$JOBS" s_off off-absent -
at_most "$JOBS" s_off off-false false
for s in s_counted s_true s_late_edit s_invalid s_report s_unmarked s_killed s_stale_mark s_unfinished s_half s_start_fails s_dates s_leftover s_refused s_recheck_fails s_recheck_hangs s_older_later s_hangs s_container_hangs s_pre_run s_gone_later s_no_folder s_no_record s_no_touch s_link_marks s_not_listed s_files_stay s_report_blind; do at_most "$JOBS" "$s"; done
at_most "$JOBS" s_dropped dropped-absent -
at_most "$JOBS" s_dropped dropped-report report
at_most "$JOBS" s_dropped dropped-false false
at_most "$JOBS" s_dropped dropped-typo TRUE
at_most "$JOBS" s_old_verdicts old-true true
at_most "$JOBS" s_old_verdicts old-typo TRUE

# --- mutants of the host script ----------------------------------------------------------------------------------
# mutant <name> <scenario> <old> <new> [...]: the scenario on a changed script, in its own work folder
mutant() {
  local name="$1" scenario="$2"
  shift 2
  replaced "$DEPLOY_SCRIPT" "$WORK/m-$name.sh" "$@"
  at_most "$JOBS" env_mutant "$name" "$scenario"
}
env_mutant() { WORK="$WORK/m-$1"; assert_fixture_dir "$WORK"; mkdir -p "$WORK"; CD_SCRIPT="$WORK.sh" "$2"; }
mutant reap-first s_true $'      carry_over\n' $'      reap_worktrees_generations except "$PROD_WORKTREE_GEN" || true\n      carry_over\n'
mutant reap-unmarked s_unmarked 'if [[ "$CARRY_MODE" != report ]]; then CARRY_REAP=0; fi' ':'
mutant no-recheck s_late_edit 'if [ "$CARRY_MOUNTED" = all ] || [ "$CARRY_MOUNTED" = "$1" ]; then' 'if false; then'
mutant first-only s_true '    ids="$ids $n"' '    [ "$b" = "$CARRY_MOUNTED" ] || continue; ids="$ids $n"'
mutant invalid-off s_invalid $'      CARRY_MODE=keep\n      worktrees_luks_emit carry_setting_invalid error "host=$HOST_KEY cause=value $(carry_recorded_word)"' '      CARRY_MODE=off'
mutant reap-new s_start_fails '  if (( CARRY_BEGAN == 0 )); then return 1; fi' '  return 1'
mutant any-mark s_stale_mark '"carry-pending-${CARRY_ID:-none}"' '"carry-pending-*"' 'isin "$tl" "carry-pending-live-$CARRY_ID"' '[ -n "$(find "$pm/$i" -name "carry-pending-live-*")" ]'
mutant move-unmarked s_killed ' && file "$m/$mark-$CARRY_ID" || exit 5' ' || exit 5'
mutant id-in-alert s_killed 'cause=unfinished rc=$rc' 'cause=unfinished seen=$(ls "$WORKTREE_HOST_ROOT"/*/worktrees | tr "\n" " ")'
mutant alert-after s_dropped_absent $'        CARRY_MODE=keep\n        worktrees_luks_emit carry_setting_dropped' $'        CARRY_MODE=keep\n        carry_alert_later carry_setting_dropped' $'        carry_report\n\n        # #13365: reap earlier' $'        # #13365: reap earlier' $'          carry_reap || true\n' $'          carry_reap || true\n          carry_report\n'
mutant date-again s_dates 'first=$({ echo "$CARRY_NOW"; for e in' 'first=$({ echo "$CARRY_NOW"; false && for e in'
mutant dropped-deletes s_dropped_absent $'        CARRY_MODE=keep\n        worktrees_luks_emit carry_setting_dropped' $'        CARRY_MODE=off\n        worktrees_luks_emit carry_setting_dropped'
mutant ends s_ends $'      carry_over\n' $'      carry_over\n      exit 9\n'
mutant ends-silent s_ends $'      carry_over\n' $'      carry_over\n      exit 9\n' 'carry_alerts_flush; carry_clean'"' EXIT" 'carry_clean'"' EXIT"
mutant ends-late s_ends $'      carry_over\n' $'      carry_over\n      exit 9\n' 'carry_alerts_flush; carry_clean'"' EXIT" 'carry_clean; carry_alerts_flush'"' EXIT"
mutant record-late s_no_folder 'if [[ "$CARRY_MODE" == true ]] && (( folder_ok == 1 ))' 'if [[ "$CARRY_MODE" == true ]] && (( folder_ok == 1 )) && mkdir -p "$CARRY_DIR/scratch"'
mutant record-refused s_refused '[[ "$CARRY_MODE" == true ]] && (( folder_ok == 1 )) &&' '[[ "$CARRY_MODE" == true ]] &&'
mutant touch-fails s_no_touch 'touch -- "$CARRY_RECORD"; }' 'touch -- "$CARRY_RECORD" || true; }'
mutant no-record s_no_record '[[ ! -L "$CARRY_RECORD" ]] && touch -- "$CARRY_RECORD"' 'true'
mutant mark-test s_link_marks 'if [ -n "$hits" ]; then' 'if [ -e "$e/carry-pending-$CARRY_ID" ] || [ -e "$e/carry-pending-live-$CARRY_ID" ]; then'
mutant tomb-test s_link_marks 'isin "$tl" "carry-pending-live-$CARRY_ID"' '[ -e "$pm/$i/carry-pending-live-$CARRY_ID" ]'
mutant folder-left s_leftover 'if [[ ! -e "$CARRY_DIR" && ! -L "$CARRY_DIR" ]]; then return 0; fi' 'return 0'

while (( $(jobs -rp | wc -l) > 0 )); do wait -n || true; done

# has_copy <host> <run> <id> [generation]: in the app's generation, or in the one named
has_copy() { local h="$WORK/d/$1"; grep -qx "./${4:-$(cat "$h/$2/mounted")}/worktrees/$3/file" "$h/$2/tree"; }
no_copy() { if [[ ! -s "$WORK/d/$1/$2/tree" ]] || grep -q "worktrees/$3/file" "$WORK/d/$1/$2/tree"; then return 1; fi; }
line_has() { local l; l="$(grep -o 'WORKTREES_CARRY: .*' "$WORK/d/$1/$2/log")" || return 1; shift 2; local f; for f in "$@"; do [[ " $l " == *" $f "* ]] || return 1; done; }
alerted() { jq -r '.tags.reason // empty' "$WORK/d/$1/$2/sentry" 2>/dev/null | grep -x "$3" >/dev/null; }
reason_is() { [[ "$(jq -r .reason "$WORK/d/$1/$2/state")" == "$3" ]]; }
# before_reap <host> <run> <text>: the text is logged, and before the reap's own line
before_reap() { awk -v t="$3" 'index($0, t) && !a {a=NR} /WORKTREES_REAP: mode=except/ {r=NR} END {exit !(a && (!r || a < r))}' "$WORK/d/$1/$2/log"; }

check "absent: the dirty copy is gone after a deploy, as before" no_copy off-absent 1 "$A"
check "... with its generation, although it holds last-session" bash -c '[[ -s "$1/tree" ]] && ! grep -q "^./$2" "$1/tree"' _ "$WORK/d/off-absent/1" "$OLD"
check "false: the same" no_copy off-false 1 "$A"
check "... the deploys succeeded" reason_is off-false 1 ok
norm() { sed -E 's/(canary|prod)-[0-9]{8}T[0-9]{6}Z-[0-9]+/\1-GEN/g; s#/d/off-(absent|false)/#/d/off/#g; s#--env-file [^ ]+#--env-file F#g; s/NONCE=[0-9a-f]+/NONCE=N/; s/20[0-9]{6}T[0-9]{6}Z/TS/g' "$WORK/d/$1/1/docker.log"; }
check "absent and false make the same docker calls, none for this step" bash -c '[[ -n "$1" && "$1" == "$2" && "$1" != *worktree-carry* ]]' _ "$(norm off-absent)" "$(norm off-false)"
check "... and write no line, record or folder" bash -c '! grep -q WORKTREES_CARRY "$1/1/log" && [[ ! -e "$1/mnt/worktree-flush" ]]' _ "$WORK/d/off-false"
check "absent, on a host where the count has run: the same" no_copy counted 1 "$A"
check "... without a line or an alert" bash -c '! grep -q WORKTREES_CARRY "$1/log" && ! grep -q carry_ "$1/sentry"' _ "$WORK/d/counted/1"
host_fn() { awk -v n="$1() {" '$0 == n {f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT"; }
recorded() { # <record> [what stat says when it fails]
  bash -c 'CARRY_RECORD="$1" say="$3"; if [[ -n "$say" ]]; then stat() { echo "$say" >&2; return 1; }; fi; eval "$2"; carry_recorded' _ "$1" "$(host_fn carry_recorded)" "${2:-}"
}
mkdir -p "$WORK/rec"; : > "$WORK/rec/yes"; ln -s nowhere "$WORK/rec/link"
check "a folder without the record: this host never ran with true" not recorded "$WORK/rec/no"
check "... nor did one without the folder" not recorded "$WORK/rec/none/carry-on"
check "the record, also as a link: it did" bash -c 'exit $(( $1 + $2 ))' _ "$(recorded "$WORK/rec/yes"; echo $?)" "$(recorded "$WORK/rec/link"; echo $?)"
check "a record that cannot be looked up counts as if it had" bash -c 'exit $(( $1 + $2 ))' _ "$(recorded x "stat: cannot statx 'x': Input/output error"; echo $?)" "$(recorded x "stat: cannot statx 'x': Permission denied"; echo $?)"
# listed <what fails>: carry_generations with a command that fails
listed() { bash -c 'set -uo pipefail; WORKTREE_HOST_ROOT="$1" PROD_WORKTREE_GEN=x CARRY_MOUNTED=all; case "$3" in find) find() { return 1; } ;; sort) sort() { return 1; } ;; grep) grep() { return 2; } ;; esac; eval "$2"; if ! all="$(carry_generations)"; then exit 1; fi; printf "%s\n" "$all"' _ "$1" "$(host_fn carry_generations)" "$2"; }
mkdir -p "$WORK/gens/$OLD" "$WORK/gens/$OLDEST" "$WORK/gens/other" "$WORK/no-gens"
check "the older generations, the newest first" test "$(listed "$WORK/gens" none | tr '\n' ' ')" = "$OLD $OLDEST "
check "... whatever grep does" test "$(listed "$WORK/gens" grep | tr '\n' ' ')" = "$OLD $OLDEST "
check "... none is not a failure" listed "$WORK/no-gens" none
check "... a list that failed is" bash -c '(( $1 != 0 && $2 != 0 ))' _ "$(listed "$WORK/gens" find > /dev/null; echo $?)" "$(listed "$WORK/gens" sort > /dev/null; echo $?)"
check "how a check ended, in words" bash -c 'eval "$1"; [[ "$(for i in 2: 44: 124: 125: 137: 0:complete; do carry_word "${i%%:*}" "WORKTREE_CARRY_CHECK ${i#*:}"; done | tr "\n" " ")" == "executor_failed_2 executor_absent timed_out container_refused killed complete " ]]' _ "$(host_fn carry_word)"
check "every removal of a container of this step has a limit on the host" bash -c '[[ "$(grep -c "timeout -k 2 [0-9]* docker rm -f soleur-worktree-carry" "$1")" -ge 5 ]] && ! grep -v "timeout -k 2 [0-9]* docker rm -f soleur-worktree-carry" "$1" | grep "docker rm -f soleur-worktree-carry"' _ "$DEPLOY_SCRIPT"
# A check whose container never ends, with 2 s instead of its 20 s on top
mkdir -p "$WORK/stuck"; printf '#!/bin/sh\n[ "$1" = run ] || exit 0\nexec /usr/bin/tail -f /dev/null\n' > "$WORK/stuck/docker"; chmod +x "$WORK/stuck/docker"
check "a check whose container does not end is ended by the host" test "$(PATH="$WORK/stuck:$PATH" timeout 20 bash -c "$(host_fn carry_word)"$'\n'"$(host_fn carry_check_generation)"$'\nCARRY_ERR_FILE=/dev/null; carry_check_generation "$1" -18' _ "$OLD")" = timed_out

check "true: the deploy succeeds" reason_is true 1 ok
check "true: an edited copy is in the app's generation" has_copy true 1 "$A"
check "true: so is one of an older generation, and an unproven one of first-boot" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy true 1 "$C"; echo $?)" "$(has_copy true 1 "$E"; echo $?)"
check "true: they were there before the app started" bash -c 'grep -q "$2/file" "$1" && grep -q "$3/file" "$1"' _ "$WORK/d/true/1/at.start" "$(cat "$WORK/d/true/1/mounted")/worktrees/$A" "$(cat "$WORK/d/true/1/mounted")/worktrees/$C"
check "true: the copy proven saved is deleted" no_copy true 1 "$B"
check "true: a copy with a linked worktree is the same files, inode for inode" cmp -s "$WORK/d/true/before" "$WORK/d/true/after"
check "true: one line with the totals" line_has true 1 mode=true host=web-3 check=finished "mounted=$OLD" recorded=1 saved=1 moved=3 failed=0 conflict=0 unproven=1 edits=1 no_entry=1 unread=0
check "true: no alert of this step" bash -c '[[ -s "$1" ]] && ! grep -q "carry_\|generation_retained" "$1"' _ "$WORK/d/true/1/sentry"
check "true: when every generation holds saved copies only, all of them are deleted" no_copy true 2 "$B"
check "true: only the app's generation is left" test "$(ls "$WORK/d/true/mnt/worktrees")" = "$(cat "$WORK/d/true/2/mounted")"
check "true: the verdict folder is gone, the record stays" test "$(ls -A "$WORK/d/true/mnt/worktree-flush")" = carry-on
check "a file changed after the check: the copy moves" has_copy late-edit 1 "$A"
check "... the other one is deleted" no_copy late-edit 1 "$B"
check "the files of the check, one with keys, are gone before the app stops" bash -c '[[ -f "$1" ]] && ! grep -q carry- "$1"' _ "$WORK/d/late-edit/at.stop"

check "invalid: both copies stay in their generation, the saved one too" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy invalid 1 "$A" "$OLD"; echo $?)" "$(has_copy invalid 1 "$B" "$OLD"; echo $?)"
check "invalid: the erased one goes" no_copy invalid 1 "$C"
check "invalid: nothing is read or moved, and it alerts" bash -c '! grep -q "^run .*carry-\(re\)\?check" "$1/docker.log"' _ "$WORK/d/invalid/1"
check "... carry_setting_invalid" alerted invalid 1 carry_setting_invalid
check "... and the line says that the app's generation is not known" line_has invalid 1 mode=keep mounted=unknown
says_recorded() { line_has "$1" 1 mode=keep "recorded=$2" && grep -q "reason=carry_setting_invalid .*cause=value recorded=$2" "$WORK/d/$1/1/log"; }
check "... and that no record protects the copies when the value is removed" says_recorded invalid 0
check "an invalid value after true: the record does" says_recorded dropped-typo 1
check "a live copy that could not move is kept by its mark" has_copy stale-mark 1 "$A" "$OLD"
check "... which protects nothing in the next deploy: the account was erased, the copy goes" no_copy stale-mark 2 "$A"

check "dropped, absent: both copies are kept" bash -c 'exit $(( $1 + $2 ))' _ "$(grep -q "$A/file" "$WORK/d/dropped-absent/1/tree"; echo $?)" "$(grep -q "$B/file" "$WORK/d/dropped-absent/1/tree"; echo $?)"
check "dropped, report: the same" bash -c 'exit $(( $1 + $2 ))' _ "$(grep -q "$A/file" "$WORK/d/dropped-report/1/tree"; echo $?)" "$(grep -q "$B/file" "$WORK/d/dropped-report/1/tree"; echo $?)"
check "dropped, false: deleted as before" no_copy dropped-false 1 "$A"
for h in absent report false; do
  check "dropped, $h: carry_setting_dropped" alerted "dropped-$h" 1 carry_setting_dropped
  check "... before the reap" before_reap "dropped-$h" 1 "WORKTREES_LUKS: reason=carry_setting_dropped"
done
check "only a finished reap under false removes the record" test "$(cat "$WORK"/d/dropped-{absent,report,false}/recorded | tr '\n' ' ')" = "yes yes no "

check "report: every older copy is deleted as before" bash -c 'exit $(( $1 + $2 ))' _ "$(no_copy report 1 "$A"; echo $?)" "$(no_copy report 1 "$B"; echo $?)"
check "report: the line says what would have moved" line_has report 1 mode=report check=finished saved=1 moved=1 edits=1
check "report: no marker, no record; the root is mounted read-only" bash -c '! grep -q "/\.soleur-markers" "$1/1/tree" && [[ "$(cat "$1/recorded")" == no ]] && grep -q "dst=/worktrees-root,readonly" "$1/1/docker.log"' _ "$WORK/d/report"

check "marking failed: no reap, every copy is still there" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy unmarked 1 "$A" "$OLD"; echo $?)" "$(has_copy unmarked 1 "$B" "$OLD"; echo $?)"
check "... carry_reap_skipped, and the deploy still succeeds" alerted unmarked 1 carry_reap_skipped
check "... ok" reason_is unmarked 1 ok
check "the helper dies at the first move: the reap keeps both marked copies" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy killed 1 "$A" "$OLD"; echo $?)" "$(has_copy killed 1 "$B" "$OLD"; echo $?)"
check "... deletes the saved one" no_copy killed 1 "$C"
check "... and alerts" alerted killed 1 carry_move_failed

check "no check at all: unproven copies move" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy unfinished 1 "$A"; echo $?)" "$(has_copy unfinished 1 "$B"; echo $?)"
check "... the erased one does not" no_copy unfinished 1 "$C"
check "... carry_check_unfinished" alerted unfinished 1 carry_check_unfinished
check "... once: there is nothing for a second look" bash -c '! grep -q "look=second" "$1/log" && ! grep -q "^run .*--name soleur-worktree-carry-recheck" "$1/docker.log"' _ "$WORK/d/unfinished/1"
check "the generations cannot be listed: not a finished check, and the copy moves" bash -c 'exit $(( $1 + $2 + $3 ))' _ "$(has_copy not-listed 1 "$A"; echo $?)" "$(line_has not-listed 1 check=unfinished moved=1; echo $?)" "$(grep "reason=carry_check_unfinished .*generations=not_listed" "$WORK/d/not-listed/1/log" | grep -v look=second > /dev/null; echo $?)"
check "... at both looks" grep -q "reason=carry_check_unfinished .*look=second generations=not_listed" "$WORK/d/not-listed/1/log"
check "... and the next finished check deletes what is saved" no_copy unfinished 2 "$A"
check "a check that stopped halfway: the line that was written counts, the missing one keeps its copy" bash -c 'exit $(( $1 + $2 ))' _ "$(no_copy half 1 "$A"; echo $?)" "$(has_copy half 1 "$B"; echo $?)"

check "the second look fails: the saved copy moves" has_copy recheck-fails 1 "$A"
check "... the line says so" line_has recheck-fails 1 check=unfinished moved=1
check "... and alerts" alerted recheck-fails 1 carry_check_unfinished
check "a second look that does not end: the deploy succeeds, and the saved copy moves" bash -c 'exit $(( $1 + $2 ))' _ "$(reason_is recheck-hangs 1 ok; echo $?)" "$(has_copy recheck-hangs 1 "$A"; echo $?)"
check "an older copy behind a saved one stays at the first deploy" has_copy older-later 1 "$A" "$OLDEST"
check "... whose reap deletes the saved one" bash -c '! grep -q "$2/worktrees/$3/file" "$1/1/tree"' _ "$WORK/d/older-later" "$OLD" "$A"
check "... and at the second" bash -c 'exit $(( $1 + $2 + $3 ))' _ "$(has_copy older-later 2 "$A" "$OLDEST"; echo $?)" "$(line_has older-later 2 moved=0 conflict=1; echo $?)" "$(alerted older-later 2 carry_move_failed; echo $?)"
check "killed at the first move: every copy that did not move is named" bash -c 'grep -q "$2/carry-stranded" "$1" && grep -q "$3/carry-stranded" "$1"' _ "$WORK/d/killed/1/tree" "$A" "$B"
check "the first deploy with true cannot make its folder: nothing is deleted" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy no-folder 1 "$A" "$OLD"; echo $?)" "$(alerted no-folder 1 carry_check_unfinished; echo $?)"
check "... and when the setting is then removed, the copy stays" bash -c 'exit $(( $1 + $2 + $3 ))' _ "$(has_copy no-folder 2 "$A" "$OLD"; echo $?)" "$(line_has no-folder 2 mode=keep; echo $?)" "$(alerted no-folder 2 carry_setting_dropped; echo $?)"
check "a record that cannot be written: nothing moves, and it alerts" bash -c 'exit $(( $1 + $2 + $3 + $4 ))' _ "$(has_copy no-record 1 "$A" "$OLD"; echo $?)" "$(has_copy no-record 1 "$B" "$OLD"; echo $?)" "$(line_has no-record 1 mode=keep; echo $?)" "$(alerted no-record 1 carry_setting_invalid; echo $?)"
check "old verdicts that cannot be removed are not used: the copy stays" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy old-true 1 "$A" "$OLDEST"; echo $?)" "$(has_copy old-typo 1 "$A" "$OLDEST"; echo $?)"
check "... it alerts, and the deploy succeeds" bash -c 'grep -q "reason=carry_check_unfinished .*cause=no_folder" "$1" && grep -q "reason=carry_check_unfinished .*cause=no_folder" "$2" && exit "$3"' _ "$WORK/d/old-true/1/log" "$WORK/d/old-typo/1/log" "$(reason_is old-true 1 ok; echo $?)"
check "files of the check that cannot be deleted do not end the deploy" bash -c 'exit $(( $1 + $2 ))' _ "$(reason_is files-stay 1 ok; echo $?)" "$(has_copy files-stay 1 "$A"; echo $?)"
check "report on a generation that cannot be read: no counts, and an alert" bash -c 'exit $(( $1 + $2 ))' _ "$(line_has report-blind 1 mode=report counts=unknown; echo $?)" "$(grep -q "reason=carry_move_failed .*cause=unfinished rc=5" "$WORK/d/report-blind/1/log"; echo $?)"
check "... the clean-up runs as before" no_copy report-blind 1 "$A"
check "... also when the volume refuses the write" bash -c 'exit $(( $1 + $2 + $3 ))' _ "$(has_copy no-touch 1 "$A" "$OLD"; echo $?)" "$(line_has no-touch 1 mode=keep; echo $?)" "$(alerted no-touch 1 carry_setting_invalid; echo $?)"
check "... without the record, a removed setting deletes as before" no_copy no-touch 2 "$A"
check "a mark that is listed but cannot be followed keeps its copy" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy link-marks 1 "$B" "$OLD"; echo $?)" "$(has_copy link-marks 1 "$C" "$OLD"; echo $?)"
check "... also against a tombstone" has_copy link-marks 1 "$A" "$OLD"
check "a move that hangs is ended: the deploy succeeds" reason_is hangs 1 ok
check "... the copy is kept by its mark, the saved one goes" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy hangs 1 "$A" "$OLD"; echo $?)" "$(no_copy hangs 1 "$B"; echo $?)"
check "... and alerts" alerted hangs 1 carry_move_failed
check "a container that does not end: the deploy succeeds" reason_is container-hangs 1 ok
check "... without a reap next to a helper that may still run" bash -c 'exit $(( $1 + $2 ))' _ "$(has_copy container-hangs 1 "$B" "$OLD"; echo $?)" "$(alerted container-hangs 1 carry_reap_skipped; echo $?)"
check "... although the helper had finished" line_has container-hangs 1 moved=1
# order_of <pattern> <pattern>: the first line of docker.log with the one comes before the first with the other
order_of() { awk -v a="$2" -v b="$3" '$0 ~ a && !x {x=NR} $0 ~ b && !y {y=NR} END {exit !(x && y && x < y)}' "$WORK/d/$1/docker.log"; }
check "... and its container is removed" order_of container-hangs/1 '^run .*--name soleur-worktree-carry ' '^rm -f soleur-worktree-carry$'
check "what a killed deploy left running is removed before the first run" order_of true/1 '^rm -f soleur-worktree-carry soleur-worktree-carry-recheck soleur-worktree-carry-clean$' '^run .*--name soleur-worktree-carry'
check "the mount is lost after the move: the line, and an alert that the new generation was kept" bash -c 'exit $(( $1 + $2 + $3 ))' _ "$(line_has pre-run 1 moved=1; echo $?)" "$(alerted pre-run 1 carry_generation_kept; echo $?)" "$(grep -q "$A/file" "$WORK/d/pre-run/1/tree"; echo $?)"
check "erased between the check and the stop: the live verdict keeps the copy once" has_copy gone-later 1 "$A" "$OLDEST"
check "... and the next deploy deletes it, backup-pending or not" no_copy gone-later 2 "$A"
check "... an old tombstone is still dropped after a clean reap" bash -c '! grep -q "/.erased/" "$1"' _ "$WORK/d/gone-later/2/tree"

check "failed start: the new generation keeps the moved copy" bash -c 'grep -q "$2/file" "$1/1/tree" && ! grep -q "$3/worktrees/$2" "$1/1/tree"' _ "$WORK/d/start-fails" "$A" "$OLD"
check "... production_start_failed" reason_is start-fails 1 production_start_failed
check "... carry_generation_kept" alerted start-fails 1 carry_generation_kept
check "... the next deploy carries it on, although no app was there to ask" has_copy start-fails 2 "$A"
check "the first carried date survives the second move" grep -q "$(cat "$WORK/d/dates/1/mounted")/worktrees/.soleur-markers/$A/carried-20261227T000000Z\$" "$WORK/d/dates/1/tree"
check "a verdict folder that a crash left behind goes with the next deploy, also with false" test ! -e "$WORK/d/leftover/mnt/worktree-flush/carry"
unwritten() { [[ -z "$(ls -A "$WORK/d/$1/mnt/worktree-flush" 2>&1)" ]]; }
check "not on the encrypted volume: nothing is written there, no reap" bash -c 'exit $(( $1 + $2 + $3 ))' _ "$(unwritten refused; echo $?)" "$(has_copy refused 1 "$A" "$OLD"; echo $?)" "$(alerted refused 1 carry_reap_skipped; echo $?)"

leaks() { cat "$1"/d/*/[12]/{out,log,sentry,state} 2>/dev/null | grep -cE "$A|$B|$C|$E|$(tomb_name "$A")|$(tomb_name "$C")" || true; }
check "no workspace id or hash in any log, alert, state file or output" test "$(leaks "$WORK")" = 0
check "the check gets the named variables only" bash -c 'grep -qx GIT_DATA_STORE_ENABLED "$1" && ! grep -vxE "$2" "$1"' _ "$WORK/d/true/check.env" "$(sed -n "s/^readonly FLUSH_ENV_NAMES='\(.*\)'\$/\1/p" "$DEPLOY_SCRIPT")"
check "every container of this step runs without a log driver" bash -c 'n=$(grep -c "^run .*--name soleur-worktree-carry" "$1"); [[ "$n" -ge 4 && "$n" == "$(grep -c "^run .*--name soleur-worktree-carry.*--log-driver none" "$1")" ]]' _ "$WORK/d/true/1/docker.log"

# Each mutant breaks the property that its scenario shows
# ... and its deploy ran to the end: a script that dies at once would leave the same files as some of them.
ran() { [[ -s "$1/tree" && "$(jq -r .reason "$1/state")" == ok ]]; }
red() { local name="$1"; shift; (WORK="$WORK/m-$name"; if ! ran "$WORK/d/$2/$3" || "$@"; then exit 1; fi); }
check "mutant: the reap before the move is caught" red reap-first has_copy true 1 "$A"
check "mutant: a reap after a failed marking is caught" red reap-unmarked has_copy unmarked 1 "$A" "$OLD"
check "mutant: no second look is caught" red no-recheck has_copy late-edit 1 "$A"
check "mutant: only the first older generation is caught" red first-only has_copy true 1 "$C"
check "mutant: an invalid setting taken for false is caught" red invalid-off has_copy invalid 1 "$A" "$OLD"
check "mutant: deleting the new generation after a failed start is caught" red reap-new has_copy start-fails 2 "$A"
check "mutant: honouring any mark is caught" red any-mark no_copy stale-mark 2 "$A"
check "mutant: a move without marks is caught" red move-unmarked has_copy killed 1 "$A" "$OLD"
check "mutant: an id in a host alert is caught" test "$(leaks "$WORK/m-id-in-alert")" -gt 0
check "mutant: the alert after the reap is caught" red alert-after before_reap dropped-absent 1 "WORKTREES_LUKS: reason=carry_setting_dropped"
alerts_of() { jq -r '.tags.reason // empty' "$WORK/m-$1/d/ends/1/sentry" | grep -cx "$2" || true; }
check "a deploy that ends right after the move still sends its alert, once" test "$(alerts_of ends carry_move_failed)" = 1
check "mutant: no alert at the end of the script is caught" bash -c '[[ "$1" == 0 && "$2" == "$3" ]]' _ "$(alerts_of ends-silent carry_move_failed)" "$(jq -r .exit_code "$WORK/m-ends/d/ends/1/state")" "$(jq -r .exit_code "$WORK/m-ends-silent/d/ends/1/state")"
check "... and before the clean-up, which can hang" grep -q carry_move_failed "$WORK/m-ends/d/ends/sentry.rm"
check "mutant: the alert after the clean-up is caught" bash -c '[[ "$1" == 1 ]] && ! grep -q carry_move_failed "$2"' _ "$(alerts_of ends-late carry_move_failed)" "$WORK/m-ends-late/d/ends/sentry.rm"
check "an alert of the outage is in the log before it is sent" grep -q 'WORKTREES_CARRY_ALERT: reason=carry_move_failed level=error ' "$WORK/m-ends-silent/d/ends/1/log"
check "mutant: a record after the folders is caught" red record-late has_copy no-folder 2 "$A" "$OLD"
check "mutant: a record on the refused volume is caught" red record-refused unwritten refused 1
check "mutant: a write that failed, taken for a record, is caught" red touch-fails has_copy no-touch 1 "$A" "$OLD"
check "mutant: a move without a record is caught" red no-record has_copy no-record 1 "$A" "$OLD"
check "mutant: a mark that the reap tests is caught" red mark-test has_copy link-marks 1 "$B" "$OLD"
check "mutant: ... and for the tombstone" red tomb-test has_copy link-marks 1 "$A" "$OLD"
lacks() { ran "$1" && ! grep -q "$2" "$1/tree"; }
check "mutant: a new date at the second move is caught" lacks "$WORK/m-date-again/d/dates/1" 'carried-20261227T000000Z$'
check "mutant: absent after true deletes: caught" lacks "$WORK/m-dropped-deletes/d/dropped-absent/1" "$B/file"
check "mutant: a folder that stays is caught" bash -c '[[ "$(jq -r .reason "$1/1/state")" == ok && -e "$1/mnt/worktree-flush/carry" ]]' _ "$WORK/m-folder-left/d/leftover"

echo ""
echo "=== ci-deploy-carry: $PASS passed, $FAIL failed ($CASES cases) ==="
MIN_CASES=335
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] only %s of at least %s cases ran\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] %s passed + %s failed is not %s cases\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
exit "$((FAIL > 0))"
