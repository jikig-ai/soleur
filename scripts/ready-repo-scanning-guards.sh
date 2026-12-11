#!/usr/bin/env bash
# ready-repo-scanning-guards.sh — the repo-scanning guards ship runs before `gh pr ready`, run from THIS checkout.
#
# WHY. Each guard below derives its repository root from its own path, so it verifies whichever tree it sits in.
# Run from the plugin root (the main checkout's plugins/soleur), they scanned main and passed a PR they never read
# (PR #13884: 63/63 PASS from the plugin root's copy, then the ratchet lane went RED on the same head). This file
# finds its top from its own location (never from the caller's cwd or `git rev-parse`), cds there and runs each
# guard by the relative argv CI registers in scripts/test-all.sh. It names only these plugin-tree paths and never a
# script the skill loader supplies through the plugin root (ADR-179).
#
# CONTRACT. ready-run-wait.md's `ready-repo-guards` block calls it as
#   bash "$(git rev-parse --show-toplevel)/scripts/ready-repo-scanning-guards.sh"
# Every row runs (a red row never stops the rest), stdin from /dev/null, one line each:
#   READY_REPO_GUARD name=<n> verdict=PASS|RED rc=<rc>
# then the terminal line, which names the tree it scanned:
#   READY_REPO_GUARDS verdict=PASS|RED ran=<k> tree=<top>
# Exit: 0 all passed · 1 a guard red · 2 not measured, with a `reason=` on the terminal line: no-top (the top could
# not be resolved), cd-failed, argv-unsafe row=<name> (a row argv outside the allowlist below: words of
# [A-Za-z0-9_./:=+,@%-] joined by single spaces, the first without `=`; anything else (quotes, $, globs, ; | & < > ( ) ` [ { ~ #, tabs,
# newlines) this file's plain word split, the lane's `bash -c` and test-all could read differently; refused before
# any row runs; remedy: rewrite the row to CI's registration in that form) or no-rows (vacuous: the table parsed to
# zero rows).
# The one SKIP: no plugins/soleur/test/ under the top (a repo without these suites) prints
#   READY_REPO_GUARDS verdict=SKIP reason=absent tree=<top>   and exits 0.
# `--print-rows` prints the table (name|argv) and runs nothing.
#
# PARITY. plugins/soleur/test/ready-ratchet-lane-fence.test.sh pins each row's argv to a SUITE_COMMAND record of
# `test-all.sh --enumerate-commands` (G-P1) and, for a row that is also a ratchet-lane member, to the lane's argv
# (G-P2); its G-B rows run a copy in a scratch repo under a decoy plugin root.
set -uo pipefail

TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || { echo "READY_REPO_GUARDS verdict=RED ran=0 tree=unresolved reason=no-top"; exit 2; }

# Rows: name|argv. argv is CI's registration, byte for byte, split on spaces (no quoting inside).
# __READY_GUARDS_BEGIN__
READY_GUARDS=(
  "fixture-relative-assert|bash plugins/soleur/test/fixture-relative-assert.test.sh"
  "fixture-env-adoption|bash plugins/soleur/test/fixture-env-adoption.test.sh"
  "lint-ratchet-ruff|python3 plugins/soleur/scripts/lint-ratchet.py ruff --check"
)
# __READY_GUARDS_END__

if [[ "${1:-}" == "--print-rows" ]]; then
  for row in ${READY_GUARDS[@]+"${READY_GUARDS[@]}"}; do printf '%s\n' "$row"; done
  exit 0
fi

cd "$TOP" || { echo "READY_REPO_GUARDS verdict=RED ran=0 tree=$TOP reason=cd-failed"; exit 2; }
if [[ ! -d plugins/soleur/test ]]; then
  echo "READY_REPO_GUARDS verdict=SKIP reason=absent tree=$TOP"
  exit 0
fi

# Every row's argv must mean the same under a plain word split, `bash -c` and test-all, so it is an ALLOWLIST:
# words of [A-Za-z0-9_./:=+,@%-] joined by single spaces, the first word without `=` (a leading NAME=value is an
# assignment to `bash -c` but a command name here, V-6). A denylist of shell metacharacters left `;`, `|`, `&&`,
# backticks and redirections through (review fix round 1). Checked for all rows before any runs.
ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*$'
for row in ${READY_GUARDS[@]+"${READY_GUARDS[@]}"}; do
  [[ "$row" == *"|"* ]] || continue
  [[ "${row#*|}" =~ $ARGV_SAFE_RE ]] || { echo "READY_REPO_GUARDS verdict=RED ran=0 tree=$TOP reason=argv-unsafe row=${row%%|*}"; exit 2; }
done

ran=0; red=0
for row in ${READY_GUARDS[@]+"${READY_GUARDS[@]}"}; do
  [[ "$row" == *"|"* ]] || continue
  name="${row%%|*}"; argv="${row#*|}"
  [[ -n "$name" && -n "$argv" ]] || continue
  read -r -a args <<<"$argv"
  rc=0
  "${args[@]}" < /dev/null || rc=$?
  v=PASS; (( rc == 0 )) || { v=RED; red=1; }
  echo "READY_REPO_GUARD name=$name verdict=$v rc=$rc"
  ran=$((ran + 1))
done

if (( ran == 0 )); then
  echo "READY_REPO_GUARDS verdict=RED ran=0 tree=$TOP reason=no-rows"
  exit 2
fi
if (( red == 1 )); then
  echo "READY_REPO_GUARDS verdict=RED ran=$ran tree=$TOP"
  exit 1
fi
echo "READY_REPO_GUARDS verdict=PASS ran=$ran tree=$TOP"
exit 0
