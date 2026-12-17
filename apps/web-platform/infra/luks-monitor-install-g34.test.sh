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
# in luks-monitor-install.test.sh; this file only selects the half.
set -uo pipefail
# execfail: a failed exec returns here instead of killing the shell, so the failure is NAMED (the
# runner's marker ERE anchors on the FAIL line below) rather than a blind tail.
shopt -s execfail
main="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/luks-monitor-install.test.sh"
exec bash "$main" --rows=g34
printf 'FAIL - could not exec %s --rows=g34 (rc %s)\n' "$main" "$?"
exit 2
