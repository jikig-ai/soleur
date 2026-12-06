#!/usr/bin/env bash
# Local entry point for linting .github/workflows/ with actionlint (#7002).
#
# WHY THIS EXISTS. actionlint pipes each `run:` body into shellcheck over a pipe. When a
# body exceeds the 65536-byte pipe buffer, actionlint blocks writing while shellcheck
# blocks reading, and the process NEVER RETURNS — so the repo's only workflow linter
# reported nothing at all, on every file, silently. Measured: cutover-inngest.yml's single
# 118722-byte run: body deadlocked; 65043 bytes completed and 65564 bytes hung, putting
# the threshold exactly at the pipe buffer.
#
# So this wrapper does three things a bare `actionlint` does not:
#   1. wraps the invocation in `timeout`, so a recurrence is a BOUNDED failure with a
#      nameable exit code instead of a hang someone eventually Ctrl-Cs;
#   2. reports `rc` explicitly and distinguishes 124 (timeout — either a #7002 pipe deadlock or
#      aggregate host shellcheck-lock contention) from 1 (findings, expected) and 0 (clean);
#   3. never pipes actionlint into `head`/`tail`, because `$?` after a pipe is the TAIL's
#      status — which is how a hang or a crash reads as success.
#
# EXITS 0 ON BOTH 0 AND 1. Findings are the expected steady state (93 of them across 20
# files as of 2026-07-28, 67% the benign SC2016 markdown-backtick shape; driving them down
# is tracked in #7042). A wrapper that exited non-zero on findings would break the
# discoverability chain in this repo's `discoverability_test` convention, where this script
# is chained after scripts/test-all.sh. Only a HANG is failure here.
#
# TEST COVERAGE: the 3-branch `-shellcheck=` wrapper-routing logic below (#13636) is tested in
# `plugins/soleur/test/shellcheck-polite.test.sh` (T14a-c); the #7002 workflow termination
# invariant stays enforced in CI by the actionlint hang guard step in `.github/workflows/ci.yml`.
#
# Usage:  bash scripts/lint-workflows.sh [<path>…]     # default: .github/workflows/

set -uo pipefail

# actionlint takes FILES, not a directory: `actionlint .github/workflows/` exits 3 with
# "is a directory", and only a bare `actionlint` auto-discovers. A wrapper that passed the
# directory would scan nothing and — unless every unrecognised status is a failure — report
# success forever. Hence the glob default AND the catch-all case arm below.
TARGETS=("$@")
if [[ "${#TARGETS[@]}" -eq 0 ]]; then
  shopt -s nullglob
  TARGETS=(.github/workflows/*.yml)
  shopt -u nullglob
  if [[ "${#TARGETS[@]}" -eq 0 ]]; then
    echo "lint-workflows: no .github/workflows/*.yml found from $(pwd) — refusing to report a clean sweep of nothing."
    exit 1
  fi
fi

if ! command -v actionlint >/dev/null 2>&1; then
  echo "lint-workflows: actionlint not installed."
  echo "  Install: go install github.com/rhysd/actionlint/cmd/actionlint@v1.7.7"
  echo "  or download the pinned release the CI hang guard uses (see .github/workflows/ci.yml)."
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELLCHECK_POLITE="$SCRIPT_DIR/../plugins/soleur/scripts/lib/shellcheck-polite.sh"
ACTIONLINT_ARGS=()
if type -P shellcheck >/dev/null 2>&1; then
  if [[ ! -x "$SHELLCHECK_POLITE" ]]; then
    echo "lint-workflows: shellcheck-polite.sh missing or not executable at $SHELLCHECK_POLITE" >&2
    exit 1
  fi
  ACTIONLINT_ARGS+=(-shellcheck="$SHELLCHECK_POLITE")
fi

# An OWNING trap, not an inline rm: the script can exit between allocation and cleanup via
# the `set -u` / signal paths, and a leaked file in a shared /tmp is the count-shaped growth
# tmpfs-guard cannot reclaim (#6734, ADR-129).
out="$(mktemp -t lint-workflows.XXXXXXXX.out)"
_al_pid=""
# shellcheck disable=SC2329 # invoked via EXIT/INT/TERM/HUP traps
_cleanup_lw() {
  if [[ -n "$_al_pid" ]]; then
    builtin kill -TERM "$_al_pid" 2>/dev/null || true
    wait "$_al_pid" 2>/dev/null || true
    _al_pid=""
  fi
  rm -f "$out"
}
trap '_cleanup_lw' EXIT
trap '_cleanup_lw; exit 130' INT
trap '_cleanup_lw; exit 143' TERM
trap '_cleanup_lw; exit 129' HUP

# 300s covers the serialized shellcheck-polite.sh sweep across all workflows (~75s uncontended)
# plus contention headroom; cap per-step lock wait at 180s so a single stuck lock surfaces via
# actionlint rather than always collapsing into the outer 300s timeout.
SOLEUR_SHELLCHECK_LOCK_WAIT_S="${SOLEUR_SHELLCHECK_LOCK_WAIT_S:-180}" \
  timeout -k 5s 300 actionlint ${ACTIONLINT_ARGS[@]+"${ACTIONLINT_ARGS[@]}"} "${TARGETS[@]}" > "$out" 2>&1 &
_al_pid=$!
rc=0
wait "$_al_pid" || rc=$?
_al_pid=""

cat "$out"

case "$rc" in
  0)
    echo "lint-workflows: rc=0 (clean)"
    ;;
  1)
    echo "lint-workflows: rc=1 (findings — expected; the census and ratchet are tracked in #7042)"
    ;;
  124)
    echo "lint-workflows: rc=124 — actionlint timed out after 300s."
    echo "  Two possible causes: (1) host-wide shellcheck lock contention from sibling sessions"
    echo "  (rerun on a quiet host first), or (2) a #7002 recurrence where a run: body crossed the"
    echo "  65536-byte pipe buffer and deadlocked actionlint's shellcheck integration. Find large"
    echo "  run: bodies with:"
    echo "    python3 -c 'import yaml,sys;d=yaml.safe_load(open(sys.argv[1]));[print(len(s[\"run\"]),s.get(\"name\")) for j in d[\"jobs\"].values() for s in j.get(\"steps\",[]) if \"run\" in s]' <workflow>"
    echo "  If #7002, extract the body to a checked-in script (precedent: scripts/cutover-inngest.sh)."
    echo "  Escape hatch to lint everything else meanwhile: actionlint -shellcheck= <paths>"
    exit 1
    ;;
  *)
    echo "lint-workflows: rc=$rc (unexpected — not 0, 1, or 124)"
    exit 1
    ;;
esac

exit 0
