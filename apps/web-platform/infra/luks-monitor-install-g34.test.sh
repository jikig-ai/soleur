#!/usr/bin/env bash
#
# The G3+G4 half of luks-monitor-install.test.sh's 76 mutation rows (14 Guard 3 + 30 Guard 4).
#
# Why it exists: run in one suite, the 76 rows outgrew the runner's 360 s per-suite bound on slow
# CI runners (#13349, #13796, #14339). A slow suite is made faster or split, never given a larger
# bound (operator policy P1, 2026-12-17; operator policy P2, the <5 min test-suite target, #14345).
# This half is pinned to a different shard leg than the G1+G2 half (suite-shard-legs.tsv).
#
# Do not add assertions here. The checker, the rows and the G4 change-detector pin are single-sourced
# in luks-monitor-install.test.sh; this file only selects the half and confirms it ran.
set -uo pipefail
# The main file is run, not exec'd, so this separate process can confirm from the output that the
# G3+G4 rows ran: an edit that made the main file ignore --rows=g34 would otherwise run G1+G2 here,
# pass, and leave G3+G4 run on no leg. Output streams through tee, so a bound-kill still leaves the
# log. A missing or unreadable main file, a red main run, and a green run without the G3+G4
# partition line are each NAMED with a FAIL line.
main="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/luks-monitor-install.test.sh"
[[ -r "$main" ]] || { printf 'FAIL - %s is missing or unreadable; the G3+G4 rows did not run\n' "$main"; exit 2; }
out="$(mktemp "${TMPDIR:-/tmp}/lmi-g34.XXXXXX")" || { printf 'FAIL - mktemp failed; the G3+G4 rows did not run\n'; exit 2; }
trap 'rm -f "$out"' EXIT
bash "$main" --rows=g34 2>&1 | tee "$out"
rc="${PIPESTATUS[0]}"
[[ "$rc" -eq 0 ]] || { printf 'FAIL - %s --rows=g34 exited %s\n' "$main" "$rc"; exit "$rc"; }
want="[ok] partition: the rows that ran are exactly the '--rows=g34' half (G1=0 G2=0 G3=14 G4=30)"
grep -qxF -- "$want" "$out" || { printf 'FAIL - %s passed without running the G3+G4 rows (no line: %s)\n' "$main" "$want"; exit 1; }
