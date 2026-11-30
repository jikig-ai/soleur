#!/usr/bin/env bash
# legacy-cf-final-charge-13198.sh prints the owed read and exits 5, always: never 0 or 1 (it must not
# close or reopen #13198), 78 under xtrace. Two things make "always" checkable: the probe is executed as the
# sweeper's launcher does (directly, with PATH, HOME and SOLEUR_FT_EARLIEST only), and its code, message
# literals aside, must equal the closed set below, so no date, environment, file or network branch fits.
# The wording is part of the contract: a reader who sees only the comment must learn what to read, when,
# what each outcome means, and what ends the daily comment.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/legacy-cf-final-charge-13198.sh"

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
trap 'rm -rf "$D"' EXIT

WORDS=(
  'ACTION REQUIRED: read whether'
  '4d5ba6f0'
  'read the invoices and subscriptions'
  'Only a read made on or after 2026-12-21 counts'
  'Until that read, the "Cloudflare Load Balancing (legacy account)" row'
  'operations/expenses.md'
  'stays `active`'
  'No charge above $0.00 dated after 2026-11-21'
  'set that row to `retired` and record the read on #13198'
  'Any charge above $0.00 dated after 2026-11-21'
  'leave the row as it is and report the charge on #13198'
  'After the read, remove the `follow-through` label'
  'close this issue by hand only if'
)

CODE="$(cat <<'EOC'
#!/usr/bin/env bash
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac
printf '%s\n' \
exit 5
EOC
)"

# verdict <probe> -> prints the first broken clause, or nothing. The only judge, so mutants and the
# real probe are graded by the same code.
verdict() {
  local p="$1" out code rc=0 w
  out="$(env -i PATH="$PATH" HOME=/nonexistent SOLEUR_FT_EARLIEST=2026-12-22T00:00:00Z "$p" 2>&1)" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'rc %s (want 5)' "$rc"; return; }
  for w in "${WORDS[@]}"; do
    grep -qF -- "$w" <<<"$out" || { printf 'wording lacks: %s' "$w"; return; }
  done
  # Both outcomes can be present and swapped, so each is read under its own condition.
  case "$out" in
    *'on record):'$'\n''  set that row to `retired`'*'2026-11-21:'$'\n''  leave the row as it is'*) ;;
    *) printf 'an outcome is not under its condition'; return ;;
  esac
  # The sweeper keeps the last 4000 bytes and strips trace-looking lines; the comment is public.
  if [ "${#out}" -ge 3500 ] || grep -qE '@|<!--|^\+|^::' <<<"$out"; then printf 'output the sweeper would cut or act on'; return; fi
  rc=0; out="$(env -i PATH="$PATH" "$BASH" -x "$p" 2>&1)" || rc=$?
  [ "$rc" -eq 78 ] || { printf 'rc %s under xtrace (want 78)' "$rc"; return; }
  if grep -qF 'ACTION REQUIRED' <<<"$out"; then printf 'prints the message under xtrace'; return; fi
  # Line 1, then every line that is not blank, a comment, or one single-quoted message literal.
  code="$(head -n 1 "$p"; tail -n +2 "$p" | grep -vE "^(#.*)?$|^  '([^']|'\\\\'')*'( \\\\)?$")"
  [ "$code" = "$CODE" ] || { printf 'code outside the closed set'; return; }
}

# Instrument self-test, reported with printf + exit rather than through the helpers it guards.
ok 'self-test' >/dev/null; bad 'self-test' >/dev/null
if [ "$pass" -ne 1 ] || [ "$fail" -ne 1 ]; then
  printf '[FATAL] helper self-test: pass %s fail %s (want 1 1)\n' "$pass" "$fail" >&2; exit 1
fi
pass=0; fail=0
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/neg.sh"; chmod +x "$D/neg.sh"
if [ "$(verdict "$D/neg.sh")" != 'rc 0 (want 5)' ]; then
  printf '[FATAL] self-test: a script that exits 0 was not judged by its exit code\n' >&2; exit 1
fi

if [ ! -f "$PROBE" ]; then
  printf '[FATAL] probe missing: %s\n' "$PROBE" >&2; exit 1
fi

v="$(verdict "$PROBE")"
if [ -z "$v" ]; then ok 'probe: exit 5 as launched, wording, 78 under xtrace, closed code'; else bad "probe: $v"; fi

judge() { # name expected-clause: grades the mutant at $D/$1.sh
  local mp="$D/$1.sh" got
  if cmp -s "$PROBE" "$mp"; then bad "mutant $1 did not land"; return; fi
  chmod +x "$mp"; got="$(verdict "$mp")"
  if [ "$got" = "$2" ]; then ok "mutant $1 is killed ($got)"; else bad "mutant $1: got '$got', want '$2'"; fi
}
mutate() { # name sed-expression expected-clause
  sed -E "$2" "$PROBE" > "$D/$1.sh"; judge "$1" "$3"
}
mutate exit0     's/^exit 5$/exit 0/'                              'rc 0 (want 5)'
mutate exit1     's/^exit 5$/exit 1/'                              'rc 1 (want 5)'
mutate shebang   '1s/bash$/bashh/'                                 'rc 127 (want 5)'
mutate earliest  's/^(exit 5)$/[ -n "${SOLEUR_FT_EARLIEST:-}" ] \&\& exit 0\n\1/' 'rc 0 (want 5)'
mutate swapped   's/set that row to/@@/; s/leave the row as it is and report the charge/set that row to `retired` and record the read/; s/@@ `retired` and record the read/leave the row as it is and report the charge/' 'an outcome is not under its condition'
mutate mention   "s/^  'Basic Load/  '@someone Basic Load/"         'output the sweeper would cut or act on'
mutate noxtrace  '/^  \*x\*\)/d'                                   'rc 5 under xtrace (want 78)'
mutate latetrace '/^case/,/^esac/{H;d};s/^exit 5$/case "$-" in *x*) exit 78 ;; esac\nexit 5/' 'prints the message under xtrace'
# Branches no run here can take: only the closed set sees them.
mutate date      's/^(exit 5)$/printf -v n "%(%Y)T" -1; [ "$n" -gt 2090 ] \&\& exit 0\n\1/' 'code outside the closed set'
mutate ci        's/^(exit 5)$/[ -n "${GITHUB_ACTIONS:-}" ] \&\& exit 0\n\1/'               'code outside the closed set'
mutate read      's/^(exit 5)$/: "$(<\/dev\/null)"\n\1/'                                    'code outside the closed set'
mutate external  's/^(exit 5)$/command -v curl >\/dev\/null 2>\&1\n\1/'                     'code outside the closed set'

# Every wording entry is load-bearing: deleting its text breaks exactly that clause.
src="$(cat "$PROBE")"
for i in "${!WORDS[@]}"; do
  printf '%s\n' "${src/"${WORDS[$i]}"/x}" > "$D/word$i.sh"; judge "word$i" "wording lacks: ${WORDS[$i]}"
done

# --- anti-vacuity floor (printf + exit, not through the helpers) ---
MIN_ASSERTIONS=26
if [ "$((pass + fail))" -lt "$MIN_ASSERTIONS" ]; then
  printf '[FATAL] assertion floor: %s ran, want >= %s\n' "$((pass + fail))" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
