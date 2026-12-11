#!/usr/bin/env bash
# review-seat-guard-probe.sh — discoverability probe for the review-seat guard (ADR-339, #13331).
# Feeds the CAPTURED real seat envelope (fixtures/review-seat-envelope.json), with the 2026-12-02
# incident command substituted for its command, to the guard and prints the decision it returns:
# deny, ask, or allow (no output). Read-only: the incident command is data here, never executed.
# SOLEUR_SEAT_GUARD_HOOK overrides the hook path (the suite points it at its copy).
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="${SOLEUR_SEAT_GUARD_HOOK:-$DIR/../hooks/review-seat-guard.sh}"
FIXTURE="$DIR/fixtures/review-seat-envelope.json"
# shellcheck disable=SC2016  # the incident command is data, never expanded
INCIDENT='L=$(ls scripts/*trace*lint* scripts/lint-*trace* | head -1); bash "$L"'
out="$(jq -c --arg c "$INCIDENT" '.tool_input.command = $c' "$FIXTURE" | bash "$HOOK")" || { echo "hook-failed"; exit 1; }
if [[ -z "$out" ]]; then echo allow; exit 0; fi
printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision'
