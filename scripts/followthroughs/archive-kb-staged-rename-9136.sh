#!/usr/bin/env bash
# Follow-through probe for the archive-kb.sh staged-rename scope-out (PR #9136
# review; parent defect class #9127).
#
# Deferred finding: archive-kb.sh performs `git add` + `git mv` for interactive
# KB archival and never commits. On a non-committable checkout (main/master,
# detached, bare) that leaves a staged-but-unpersisted rename which the next
# session-start `git reset --hard` (SOLEUR-GUARD-MAINRESET) reverts
# symmetrically — the archive operation is silently undone (weaker than the
# reaper's live+archive twin, same unpersisted-mutation family).
#
# Re-eval trigger (dependency + event-grep, either arm fires). A firing arm
# means the archive-kb.sh fix is due (or moot) and a human acts; it never
# means the work is done.
#   dependency   — issue #7400 (retire KB archival) closes: the archive-kb.sh
#                  fix is then either moot or overdue.
#   event-grep   — a NEW specs/ live∩archive twin appears (any producer),
#                  i.e. the twin count rises above its post-#9127-dedup zero.
#
# NOTIFY-ONLY probe. Exit semantics (read by scripts/sweep-followthroughs.sh):
#   5  = ACTION REQUIRED (either arm fired; the sweeper comments on #9172 each
#        sweep and leaves it open; a human closes it, including when #7400
#        makes the fix moot)
#   2  = NOT YET         (neither arm fired, or the specs tree is not laid out)
#   78 = refused under xtrace
# It never exits 0 or 1: 0 would close #9172 with its acceptance criteria
# unmet, and 1 reads as FAIL. archive-kb-staged-rename-9136.test.sh pins this.
# Retire per followthrough-convention.md §Author workflow (close #9172 AND
# remove its follow-through label), then delete everything
# `git grep -l archive-kb-staged-rename-9136` lists outside knowledge-base/.
set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this probe handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac

# Arm 1 (dependency): #7400 closed.
if grep -qi '^CLOSED$' < <(gh issue view 7400 --repo jikig-ai/soleur --json state --jq '.state' 2>/dev/null); then
  echo "dependency arm fired: #7400 (retire KB archival) is closed — archive-kb.sh fix is due-or-moot"
  exit 5
fi

# Arm 2 (event-grep): any live∩archive spec twin (the post-9127 baseline is 0).
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SPECS="$REPO_ROOT/knowledge-base/project/specs"
[[ -d "$SPECS" && -d "$SPECS/archive" ]] || exit 2   # TRANSIENT: tree not laid out

live="$(mktemp)"; arch="$(mktemp)"
trap 'rm -f "$live" "$arch"' EXIT

ls -1 "$SPECS" | grep '^feat' | sort > "$live" || true
# Strip BOTH stamp prefixes (compact YYYYMMDD-HHMMSS- and legacy dashed
# YYYY-MM-DD-HHMMSS-) so either archive lineage matches its live twin.
ls -1 "$SPECS/archive" \
  | sed -E 's/^[0-9]{8}-[0-9]{6}-//; s/^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}-//' \
  | sort > "$arch" || true

twins=$(comm -12 "$live" "$arch" | grep -c . || true)
if [[ "$twins" -gt 0 ]]; then
  echo "event-grep arm fired: $twins stranded spec twin(s) present (post-#9127 baseline is 0)"
  exit 5
fi
exit 2
