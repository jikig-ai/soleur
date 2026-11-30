#!/usr/bin/env bash
# legacy-cf-final-charge-13198.sh prints the owed read and exits 5, always: never 0 or 1 (it must not
# close or reopen #13198), 78 under xtrace, the same under the sweeper's env -i, and it runs no external
# command. The wording is part of the contract: a reader who sees only the comment must learn what to
# read, when, and what ends the daily comment.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/legacy-cf-final-charge-13198.sh"

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)"
trap 'rm -rf "$D"' EXIT

WORDS=(
  'ACTION REQUIRED'
  '2026-12-21'
  '4d5ba6f0'
  'Cloudflare Load Balancing (legacy account)'
  'knowledge-base/operations/expenses.md'
  '`retired`'
  'stays `active`'
  'on #13198'
  'follow-through` label'
)

# verdict <probe> -> prints the first broken clause, or nothing. The only judge, so mutants and the
# real probe are graded by the same code.
verdict() {
  local p="$1" out rc=0 w
  out="$(env -i PATH="$PATH" bash "$p" 2>&1)" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'rc %s (want 5)' "$rc"; return; }
  for w in "${WORDS[@]}"; do
    grep -qF -- "$w" <<<"$out" || { printf 'wording lacks: %s' "$w"; return; }
  done
  # An empty PATH makes any external command fail with 127 on stderr.
  rc=0; out="$(env -i PATH= "$BASH" "$p" 2>&1)" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'rc %s with an empty PATH (want 5)' "$rc"; return; }
  if grep -qE 'command not found|No such file' <<<"$out"; then printf 'runs an external command'; return; fi
  rc=0; out="$("$BASH" -x "$p" 2>&1)" || rc=$?
  [ "$rc" -eq 78 ] || { printf 'rc %s under xtrace (want 78)' "$rc"; return; }
  if grep -qF 'ACTION REQUIRED' <<<"$out"; then printf 'prints the message under xtrace'; return; fi
}

# Instrument self-test, reported with printf + exit rather than through the helpers it guards.
ok 'self-test' >/dev/null; bad 'self-test' >/dev/null
if [ "$pass" -ne 1 ] || [ "$fail" -ne 1 ]; then
  printf '[FATAL] helper self-test: pass %s fail %s (want 1 1)\n' "$pass" "$fail" >&2; exit 1
fi
pass=0; fail=0
printf 'exit 0\n' > "$D/neg.sh"
if [ -z "$(verdict "$D/neg.sh")" ]; then
  printf '[FATAL] self-test: a script that exits 0 was judged healthy\n' >&2; exit 1
fi

if [ ! -f "$PROBE" ]; then
  printf '[FATAL] probe missing: %s\n' "$PROBE" >&2; exit 1
fi

v="$(verdict "$PROBE")"
if [ -z "$v" ]; then ok 'probe: exit 5, wording, no external command, 78 under xtrace'; else bad "probe: $v"; fi
if [ -x "$PROBE" ]; then ok 'probe is executable'; else bad 'probe is not executable'; fi

mutate() { # name sed-expression expected-clause
  local mp="$D/$1.sh" got
  sed -E "$2" "$PROBE" > "$mp"
  if cmp -s "$PROBE" "$mp"; then bad "mutant $1 did not land"; return; fi
  got="$(verdict "$mp")"
  if [[ "$got" == "$3"* ]]; then ok "mutant $1 is killed ($got)"; else bad "mutant $1: got '$got', want '$3'"; fi
}
mutate exit0    's/^exit 5$/exit 0/'               'rc 0 (want 5)'
mutate exit1    's/^exit 5$/exit 1/'               'rc 1 (want 5)'
mutate noxtrace '/^  \*x\*\)/d'                    'rc 5 under xtrace'
mutate external 's/^exit 5$/uname >\&2; exit 5/'   'runs an external command'
mutate noactive 's/stays `active`/is done/'        'wording lacks: stays'
mutate norow    's/Cloudflare Load Balancing \(legacy account\)/a ledger row/' 'wording lacks: Cloudflare Load'

# --- anti-vacuity floor (printf + exit, not through the helpers) ---
MIN_ASSERTIONS=8
if [ "$((pass + fail))" -lt "$MIN_ASSERTIONS" ]; then
  printf '[FATAL] assertion floor: %s ran, want >= %s\n' "$((pass + fail))" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
