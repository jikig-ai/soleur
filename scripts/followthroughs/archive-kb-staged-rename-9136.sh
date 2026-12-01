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
# Re-eval trigger (dependency + event-grep, either arm fires):
#   dependency   — issue #7400 (archival convention Tier 2, ADR-174) closes:
#                  the archive-kb.sh fix is then either moot or overdue.
#   event-grep   — a NEW specs/ live∩archive twin appears (any producer),
#                  i.e. the twin count rises above its post-#9127-dedup zero.
#
# NOTIFY-ONLY probe: a firing arm means the fix is due (or moot) and a human
# acts, never that the work is done. Exit semantics (scripts/sweep-followthroughs.sh):
#   5  = ACTION REQUIRED  (either arm fired; the sweeper comments on #9172 and leaves it open)
#   2  = NOT YET          (both arms measured, neither fired; or the specs tree is not laid out)
#   3  = CANNOT ESTABLISH (#7400's state could not be read and arm 2 did not fire, or a specs
#                          listing could not be read or compared; the line printed says which)
#   78 = refused under xtrace
# It never exits 0 or 1 (0 would close #9172 with its acceptance criteria unmet; 1 reads as
# FAIL): the EXIT trap below maps any other exit status to 3. A death by signal still reports
# 128+N, which the sweeper reads as TRANSIENT (its own timeout kill it maps to 3).
# archive-kb-staged-rename-9136.test.sh pins this.
#
# CREDENTIAL POSTURE: GH_TOKEN (the #9172 directive's secrets=GH_TOKEN) for one read-only
# `gh issue view 7400`. No git network call, no other credential.
#
# RETIREMENT: close #9172 AND remove its follow-through label (followthrough-convention.md
# §Author workflow and §Retiring a probe). Then delete this file and its .test.sh, remove the
# run_suite line and the comment block above it in scripts/test-all.sh, and regenerate
# scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv (do not hand-delete their
# rows). Re-census `git grep -n archive-kb-staged-rename` outside knowledge-base/ first.
set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this probe handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac
trap 'set -- "$?"; case "$1" in 2|3|5|78) ;; *) echo "CANNOT ESTABLISH: internal error (exit status $1) or killed by a signal"; exit 3 ;; esac' EXIT

cannot() { echo "CANNOT ESTABLISH: $1"; exit 3; }

# Arm 1 (dependency): #7400 closed. Allowlist the two states gh returns; a failed or
# unrecognised read is not "open", so it is remembered and reported if arm 2 does not fire.
dep_unknown=""
state="$(gh issue view 7400 --repo jikig-ai/soleur --json state --jq '.state' 2>/dev/null)" || state="(read failed)"
case "$state" in
  CLOSED)
    echo "dependency arm fired: #7400 (archival convention Tier 2) is closed — archive-kb.sh fix is due-or-moot"
    exit 5 ;;
  OPEN) ;;
  *) dep_unknown="could not read #7400's state (gh failed or returned an unrecognised value)" ;;
esac

# not_yet <what arm 2 established>: NOT YET, unless arm 1 could not be measured.
not_yet() {
  [[ -z "$dep_unknown" ]] || cannot "$dep_unknown; $1"
  exit 2
}

# Arm 2 (event-grep): any live∩archive spec twin (the post-9127 baseline is 0).
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SPECS="$REPO_ROOT/knowledge-base/project/specs"
[[ -d "$SPECS" && -d "$SPECS/archive" ]] || not_yet "the specs tree is not laid out"

live="$(ls -1 "$SPECS" 2>/dev/null)" || cannot "could not list the specs tree"
archived="$(ls -1 "$SPECS/archive" 2>/dev/null)" || cannot "could not list the specs archive"

# Each stage runs under pipefail and is checked, so a failed tool is CANNOT ESTABLISH, never a
# silent empty list; its stderr is discarded so the tracker comment carries only the CANNOT line.
# grep's "no match" (1) is a measurement, not a failure.
live_feat="$( { printf '%s\n' "$live" | { grep '^feat' || [ $? -eq 1 ]; } | sort; } 2>/dev/null )" \
  || cannot "could not read the live specs listing"
# Strip BOTH stamp prefixes (compact YYYYMMDD-HHMMSS- and legacy dashed
# YYYY-MM-DD-HHMMSS-) so either archive lineage matches its live twin.
arch_names="$( { printf '%s\n' "$archived" \
  | sed -E 's/^[0-9]{8}-[0-9]{6}-//; s/^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}-//' | sort; } 2>/dev/null )" \
  || cannot "could not read the archive listing"
twins="$(comm -12 <(printf '%s\n' "$live_feat") <(printf '%s\n' "$arch_names") 2>/dev/null)" \
  || cannot "could not compare the specs listings"
count="$(grep -c . <<<"$twins" 2>/dev/null)" || [[ $? -eq 1 ]] || cannot "could not count the twins"
if [[ "$count" -gt 0 ]]; then
  echo "event-grep arm fired: $count stranded spec twin(s) present (post-#9127 baseline is 0)"
  exit 5
fi
not_yet "arm 2 found no twin"
