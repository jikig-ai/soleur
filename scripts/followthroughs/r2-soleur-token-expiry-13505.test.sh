#!/usr/bin/env bash
# r2-soleur-token-expiry-13505.sh prints the expiry warning and exits 5, always: never 0 or 1 (it must
# not close or reopen #13505), 78 under xtrace. It is a constant, so it is pinned as one: line 1 and
# everything from `set -uo pipefail` to the end must equal the text below byte for byte, and only comments
# and blank lines may stand between (code moved from the tail into the header is caught by the xtrace
# clause: see the movedexit row). A wording change is made in both files. It is also run the way the
# sweeper's launcher runs it (directly, with the launcher's fixed PATH, checked against the sweeper, the
# forwarded HOME and SOLEUR_FT_EARLIEST only, time-boxed), and it must write nothing to stderr, because
# the launcher's stderr goes into the public comment.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/r2-soleur-token-expiry-13505.sh"
SWEEPER="$HERE/../sweep-followthroughs.sh"
# The PATH scripts/sweep-followthroughs.sh gives every probe; checked against the sweeper below.
LAUNCH_PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
trap 'rm -rf "$D"' EXIT

# The launcher's PATH line, exactly once and as code (not a comment), and its HOME forwarding.
if [ "$(grep -cxF "    env = {b\"PATH\": b\"$LAUNCH_PATH\"}" "$SWEEPER")" != 1 ] \
  || ! grep -qE '^ +export -- HOME ' "$SWEEPER"; then
  printf '[FATAL] the launch environment no longer matches the launcher in %s\n' "$SWEEPER" >&2; exit 1
fi

cat > "$D/want" <<'EOC'
#!/usr/bin/env bash
set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac

# soleur:followthrough-stub v1

printf '%s\n' \
  'ACTION REQUIRED: the R2 token CF_API_TOKEN_R2_SOLEUR (Doppler soleur-r2-account-tokens/prd) expires on 2027-03-02.' \
  '' \
  'From that date every default push-apply plan of the web-platform infra root, its manual rerun and the' \
  'scheduled drift plan fail until a new token is in place.' \
  '' \
  '- Re-mint the token before 2027-03-02. The mint and the Doppler write are owner actions, each with its' \
  '  own typed go naming the exact command.' \
  '- Write the new value to soleur-r2-account-tokens/prd: that copy is the authoritative one, and the infra' \
  '  jobs read it. Until R2-O4 (#13623) deletes the broad copy, also set CF_API_TOKEN_R2_SOLEUR in' \
  '  soleur-infra-privileged/prd to the same value, or delete it there.' \
  '- Then open one PR that records the new expiry date everywhere `git grep 2027-03-02 -- scripts apps`' \
  '  finds it, including scripts/followthroughs/r2-soleur-token-expiry-13505.sh and its .test.sh.' \
  '- Then edit the directive in the body of #13505 so its earliest= is about a month before the new expiry.' \
  '  This comment repeats after every daily sweep until that date is in the future.' \
  '- Do not remove the `follow-through` label before the re-mint: it is the only reminder of this expiry.' \
  '  If #13505 is closed, move the directive and the label to a new tracker instead.'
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
  out="$(env -i PATH="$LAUNCH_PATH" HOME="${HOME:-/nonexistent}" SOLEUR_FT_EARLIEST=2027-02-01T00:00:00Z \
    timeout -k 2 10 "$p" 2>"$D/err" </dev/null)" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'rc %s (want 5)' "$rc"; return; }
  if [ -s "$D/err" ]; then printf 'writes to stderr'; return; fi
  # The comment is public: the sweeper keeps the last 4000 bytes and strips lines starting with +.
  if [ "$(printf '%s\n' "$out" | wc -c)" -ge 3500 ]; then printf 'output of 3500 bytes or more'; return; fi
  if grep -qF '@' <<<"$out"; then printf 'output has an @ (a mention)'; return; fi
  if grep -qF '<!--' <<<"$out"; then printf 'output has <!--'; return; fi
  if grep -qE '^\+' <<<"$out"; then printf 'output has a line the sweeper strips as trace'; return; fi
  if grep -qE '^::' <<<"$out"; then printf 'output has a workflow-command line'; return; fi
  rc=0; out="$(env -i PATH="$LAUNCH_PATH" timeout -k 2 10 "$BASH" -x "$p" 2>&1 </dev/null)" || rc=$?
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
  printf '[FATAL] self-test: a script that exits 0 was not judged by its exit code (is timeout on LAUNCH_PATH?)\n' >&2; exit 1
fi

if [ ! -f "$PROBE" ]; then
  printf '[FATAL] probe missing: %s\n' "$PROBE" >&2; exit 1
fi

v="$(verdict "$PROBE")"
if [ -z "$v" ]; then ok 'probe: exit 5 as launched, no stderr, 78 under xtrace, pinned text'; else bad "probe: $v"; fi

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
mutate stderr    's/^(exit 5)$/printf "note\\n" >\&2\n\1/'          'writes to stderr'
# Exactly 3500 bytes with the probe's 1257: the boundary itself.
mutate long      's/^(exit 5)$/printf "%02242d\\n" 0\n\1/'         'output of 3500 bytes or more'
mutate mention   "s/^  'From that date/  '@ From that date/"        'output has an @ (a mention)'
mutate comment   's/^(exit 5)$/printf "<!--\\n"\n\1/'              'output has <!--'
mutate plusline  's/^(exit 5)$/printf "+\\n"\n\1/'                 'output has a line the sweeper strips as trace'
mutate wfcmd     's/^(exit 5)$/printf "::\\n"\n\1/'                'output has a workflow-command line'
mutate noxtrace  '/^  \*x\*\)/d'                                   'rc 5 under xtrace (want 78)'
mutate latetrace '/^case/,/^esac/d;s/^exit 5$/case "$-" in *x*) exit 78 ;; esac\nexit 5/' 'prints the message under xtrace'
# A dropped continuation runs the next message line as a command, which the stderr clause sees.
mutate noslash   '/This comment repeats/s/ \\$//'                  'writes to stderr'
mutate movedexit '/^exit 5$/d;s/^(set -uo pipefail)$/exit 5\n\1/'  'rc 5 under xtrace (want 78)'
# What no run here can see: a branch not taken, code written as a literal, code in the header, changed words.
PIN='differs from the pinned text'
mutate date      's/^(exit 5)$/printf -v n "%(%Y)T" -1; [ "$n" -gt 2090 ] \&\& exit 0\n\1/' "$PIN"
mutate evalword  "s/^(exit 5)\$/  'eval' \\\\\\n  '[ -n \"\${GITHUB_ACTIONS:-}\" ] \&\& exit 0; :'\\n\\1/" "$PIN"
mutate header    's/^(# Credential posture:.*)$/\1\n: ok/'         "$PIN"
mutate stray     's/^(# Credential posture:.*)$/\1\n: ok # \xff/' "$PIN"
mutate expiry    's/expires on 2027-03-02/expires on 2027-03-20/'  "$PIN"
# Killed by the pin alone: under env -i the read finds nothing. What keeps the token out of this probe is
# the directive having no secrets= and the sweeper workflow not binding the name.
mutate credread  's/^(exit 5)$/printenv CF_API_TOKEN_R2_SOLEUR >\/dev\/null\n\1/' "$PIN"
mutate inverted  's/- Re-mint the token before/- Do not re-mint the token before/' "$PIN"
mutate swapped   's/about a month before the new expiry/about a month after the new expiry/' "$PIN"
mutate appended  's/^(exit 5)$/printf "Nothing is owed.\\n"\n\1/'  "$PIN"

# mutate() must report a mutant killed for the wrong reason and a mutant that survives, each as that exact
# FAIL line (run in a subshell, so the counters above are untouched; printf + exit, not the helpers).
st1="$(mutate selftest 's/^exit 5$/exit 0/' 'writes to stderr')"
st2="$(mutate survivor 's/^(# Convention:.*)$/\1 x/' "$PIN")"
if [ "$st1" != "[FAIL] mutant selftest: got 'rc 0 (want 5)', want 'writes to stderr'" ] \
  || [ "$st2" != "[FAIL] mutant survivor: got '', want '$PIN'" ]; then
  printf '[FATAL] self-test: mutate() did not report a wrong-reason kill and a survivor as failures\n' >&2; exit 1
fi

# --- assertion count (printf + exit, not through the helpers): the probe row plus 23 mutants ---
WANT_ASSERTIONS=24
if [ "$((pass + fail))" -ne "$WANT_ASSERTIONS" ]; then
  printf '[FATAL] assertion count: %s ran, want %s\n' "$((pass + fail))" "$WANT_ASSERTIONS" >&2
  exit 1
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
