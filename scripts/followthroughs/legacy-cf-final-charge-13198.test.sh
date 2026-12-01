#!/usr/bin/env bash
# legacy-cf-final-charge-13198.sh prints the owed read and exits 5, always: never 0 or 1 (it must not
# close or reopen #13198), 78 under xtrace. It is a constant, so it is pinned as one: line 1 and everything
# from `set -uo pipefail` to the end must equal the text below byte for byte, and only comments and blank
# lines may stand between. A wording change is made in both files. It is also run the way the sweeper's
# launcher runs it (directly, with PATH, HOME and SOLEUR_FT_EARLIEST only).

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/legacy-cf-final-charge-13198.sh"

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
trap 'rm -rf "$D"' EXIT

cat > "$D/want" <<'EOC'
#!/usr/bin/env bash
set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac

# soleur:followthrough-stub v1

printf '%s\n' \
  'ACTION REQUIRED: read whether the legacy Cloudflare account (4d5ba6f0) was charged again.' \
  '' \
  'Basic Load Balancing there was cancelled on 2026-11-30 and runs to 2026-12-21.' \
  '' \
  '- In the signed-in Cloudflare dashboard session of the owner, read the invoices and subscriptions' \
  '  of that account. Only a read made on or after 2026-12-21 counts.' \
  '- Until that read, the "Cloudflare Load Balancing (legacy account)" row of the expense ledger' \
  '  (operations/expenses.md in the knowledge base) stays `active`.' \
  '- No charge above $0.00 dated after 2026-11-21 (the last charges on record):' \
  '  set that row to `retired` and record the read on #13198.' \
  '- Any charge above $0.00 dated after 2026-11-21:' \
  '  leave the row as it is and report the charge on #13198.' \
  '- This comment repeats after every daily sweep. After the read, remove the `follow-through` label' \
  '  to stop it; close this issue by hand only if its other items are done.'
exit 5
EOC

# The pinned part of a probe, then any line of its header that is neither blank nor a comment (want: none).
pinned() {
  head -n 1 "$1"
  sed -n '/^set -uo pipefail$/,$p' "$1"
  # -a and the C locale: one invalid byte must not make grep drop the line as binary.
  sed '1d;/^set -uo pipefail$/,$d' "$1" | LC_ALL=C grep -avE '^(#.*)?$'
}

# verdict <probe> -> prints the first broken clause, or nothing. The only judge, so mutants and the
# real probe are graded by the same code.
verdict() {
  local p="$1" out rc=0
  out="$(env -i PATH="$PATH" HOME=/nonexistent SOLEUR_FT_EARLIEST=2026-12-22T00:00:00Z "$p" 2>&1)" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'rc %s (want 5)' "$rc"; return; }
  # The sweeper keeps the last 4000 bytes and strips trace-looking lines; the comment is public.
  if [ "${#out}" -ge 3500 ] || grep -qE '@|<!--|^\+|^::' <<<"$out"; then printf 'output the sweeper would cut or act on'; return; fi
  rc=0; out="$(env -i PATH="$PATH" "$BASH" -x "$p" 2>&1)" || rc=$?
  [ "$rc" -eq 78 ] || { printf 'rc %s under xtrace (want 78)' "$rc"; return; }
  if grep -qF 'ACTION REQUIRED' <<<"$out"; then printf 'prints the message under xtrace'; return; fi
  pinned "$p" > "$D/got"
  cmp -s "$D/want" "$D/got" || { printf 'differs from the pinned text'; return; }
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
if [ -z "$v" ]; then ok 'probe: exit 5 as launched, 78 under xtrace, pinned text'; else bad "probe: $v"; fi

mutate() { # name sed-expression expected-clause
  local mp="$D/$1.sh" got
  sed -E "$2" "$PROBE" > "$mp"; chmod +x "$mp"
  if cmp -s "$PROBE" "$mp"; then bad "mutant $1 did not land"; return; fi
  got="$(verdict "$mp")"
  if [ "$got" = "$3" ]; then ok "mutant $1 is killed ($got)"; else bad "mutant $1: got '$got', want '$3'"; fi
}
mutate exit0     's/^exit 5$/exit 0/'                              'rc 0 (want 5)'
mutate exit1     's/^exit 5$/exit 1/'                              'rc 1 (want 5)'
mutate shebang   '1s/bash$/bashh/'                                 'rc 127 (want 5)'
mutate earliest  's/^(exit 5)$/[ -n "${SOLEUR_FT_EARLIEST:-}" ] \&\& exit 0\n\1/' 'rc 0 (want 5)'
mutate mention   "s/^  'Basic Load/  '@someone Basic Load/"         'output the sweeper would cut or act on'
mutate noxtrace  '/^  \*x\*\)/d'                                   'rc 5 under xtrace (want 78)'
mutate latetrace '/^case/,/^esac/d;s/^exit 5$/case "$-" in *x*) exit 78 ;; esac\nexit 5/' 'prints the message under xtrace'
# What no run here can see: a branch not taken, code written as a literal, code in the header, changed words.
PIN='differs from the pinned text'
mutate date      's/^(exit 5)$/printf -v n "%(%Y)T" -1; [ "$n" -gt 2090 ] \&\& exit 0\n\1/' "$PIN"
mutate evalword  "s/^(exit 5)\$/  'eval' \\\\\\n  '[ -n \"\${GITHUB_ACTIONS:-}\" ] \&\& exit 0; :'\\n\\1/" "$PIN"
mutate noslash   '/remove the `follow-through` label/s/ \\$//'     "$PIN"
mutate header    's/^(# Credential posture:.*)$/\1\n: ok/'         "$PIN"
mutate stray     's/^(# Credential posture:.*)$/\1\n: ok # \xff/' "$PIN"
mutate inverted  's/Only a read made/It is false that only a read made/' "$PIN"
mutate swapped   's/set that row to/@@/; s/leave the row as it is and report the charge/set that row to `retired` and record the read/; s/@@ `retired` and record the read/leave the row as it is and report the charge/' "$PIN"
mutate appended  's/^(exit 5)$/printf "Nothing is owed.\\n"\n\1/'  "$PIN"

# --- anti-vacuity floor (printf + exit, not through the helpers) ---
MIN_ASSERTIONS=16
if [ "$((pass + fail))" -lt "$MIN_ASSERTIONS" ]; then
  printf '[FATAL] assertion floor: %s ran, want >= %s\n' "$((pass + fail))" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
