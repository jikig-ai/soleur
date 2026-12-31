#!/usr/bin/env bash
# required-check-feeds.sh <failing check name> <required check name>...
#
# Says whether a red check that is not required will make a required check fail. The ship and merge-pr polls print the
# answer next to the name of the red check. Always one line on stdout, always exit 0.
#
# The table is scripts/required-check-feeders.txt of the checked-out tree, one `<check>TAB<required>TAB<will|may>` per row.
# Without a usable row the answer is only that the name is not on the required list. That does not mean that the red is
# harmless: the table can be absent, as it is in most repositories, or out of date.
#
# A required name is printed only when the caller passed it, and only its characters A-Za-z0-9 ._/(),- up to 100. Text of
# the table and the failing name are never printed.
#
# Runs on bash 3.2. No temp file: no here-string and no here-document, which are temp files there.

# A caller can export shell options and a git location.
set +e +u
shopt -u nocasematch
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
LC_ALL=C

failing="${1-}"
if [ "$#" -gt 0 ]; then shift; fi
case "$failing" in *' ('*')') failing="${failing% (*}" ;; esac   # the matrix leg, as in `test-scripts (3/12)`

root="$(git rev-parse --show-toplevel 2>/dev/null)" || root=""
table="$root/scripts/required-check-feeders.txt"
tab=$'\t'
unsafe='[!A-Za-z0-9 ._/(),-]'
said=""

if [ -n "$failing" ] && [ -n "$root" ] && [ -f "$table" ] && [ -r "$table" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in '#'*) continue ;; esac
    name="${line%%"$tab"*}"
    rest="${line#*"$tab"}"
    required="${rest%%"$tab"*}"
    verb="${rest#*"$tab"}"
    [ "$name" = "$failing" ] || continue
    [ "$line" = "$name$tab$required$tab$verb" ] || continue
    case "$verb" in will | may) ;; *) continue ;; esac
    for passed in "$@"; do
      if [ "$passed" = "$required" ]; then
        clean="${required//$unsafe/}"
        said="${said:+$said; }required check '${clean:0:100}' $verb fail when it reports"
        break
      fi
    done
  done < "$table"
fi

if [ -n "$said" ]; then
  printf '%s; if the cause is known and random, rerun the failed job once its workflow run has ended.\n' "$said"
else
  printf 'this name is not on the required list.\n'
fi
exit 0
