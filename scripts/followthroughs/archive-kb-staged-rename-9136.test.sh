#!/usr/bin/env bash
# archive-kb-staged-rename-9136.sh is a NOTIFY-ONLY probe: 5 when either trigger arm fires, 2 when
# neither does, 78 under xtrace, and never 0 or 1 (0 would close #9172 with its acceptance criteria
# unmet; 1 reads as FAIL). This suite runs a copy of it the way the sweeper's launcher does (directly,
# under env -i with only PATH and HOME), against a synthetic repo root and a stub `gh`, and asserts the
# exit code AND the arm message of every exit statement. The mutation rows below run on every CI run.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="archive-kb-staged-rename-9136.sh"
PROBE="$HERE/$NAME"

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
trap 'rm -rf "$D"' EXIT

# Stub gh: answers only the one call the probe makes, from two state files the cases write.
mkdir -p "$D/bin" "$D/gh" "$D/home"
cat > "$D/bin/gh" <<EOS
#!/bin/sh
[ "\$*" = "issue view 7400 --repo jikig-ai/soleur --json state --jq .state" ] || { echo "stub gh: unexpected argv: \$*" >&2; exit 64; }
cat "$D/gh/out"
exit "\$(cat "$D/gh/rc")"
EOS
chmod +x "$D/bin/gh"
CASE_PATH="$D/bin:/usr/bin:/bin"

# One CASE_PATH feeds the pre-check and every case, so a stub that does not resolve cannot go unseen.
if [ "$(PATH="$CASE_PATH" command -v gh)" != "$D/bin/gh" ]; then
  printf '[FATAL] stub gh does not resolve first on CASE_PATH\n' >&2; exit 1
fi

# fixture <case> <root>: gh state plus the specs tree each case needs.
fixture() {
  local c="$1" r="$2" out=OPEN rc=0
  mkdir -p "$r/scripts/followthroughs"
  case "$c" in
    T1|T7) out=CLOSED ;;
    T2) mkdir -p "$r/knowledge-base/project/specs/feat-x" "$r/knowledge-base/project/specs/archive/20261101-120000-feat-x" ;;
    T4) mkdir -p "$r/knowledge-base/project/specs/feat-a" "$r/knowledge-base/project/specs/archive/20261101-120000-feat-b" ;;
    T5) out='NOT CLOSED'; rc=1
        mkdir -p "$r/knowledge-base/project/specs/feat-a" "$r/knowledge-base/project/specs/archive/20261101-120000-feat-b" ;;
    T6) mkdir -p "$r/knowledge-base/project/specs/feat-a" ;;
  esac
  printf '%s\n' "$out" > "$D/gh/out"
  printf '%s\n' "$rc" > "$D/gh/rc"
}

# verdict <probe-source> <case> -> prints the first broken clause, or nothing. The only judge, so the
# real probe and every mutant are graded by the same code.
verdict() {
  local src="$1" c="$2" r="$D/root-$2-$RANDOM" p rc=0 want=2 msg='' o e
  fixture "$c" "$r"
  p="$r/scripts/followthroughs/$NAME"
  if ! cp "$src" "$p" || ! chmod +x "$p"; then printf 'could not stage the probe'; return; fi
  o="$D/out"; e="$D/err"
  if [ "$c" = T7 ]; then
    env -i PATH="$CASE_PATH" HOME="$D/home" "$BASH" -x "$p" > "$o" 2> "$e" || rc=$?
    [ "$rc" -eq 78 ] || { printf 'rc %s (want 78)' "$rc"; return; }
    grep -qF 'refusing to run under xtrace' "$e" || { printf 'no xtrace refusal on stderr'; return; }
    grep -qF 'arm fired' "$o" && { printf 'an arm fired under xtrace'; return; }
    return
  fi
  env -i PATH="$CASE_PATH" HOME="$D/home" "$p" > "$o" 2> "$e" || rc=$?
  case "$c" in
    T1) want=5; msg='dependency arm fired' ;;
    T2) want=5; msg='event-grep arm fired' ;;
  esac
  [ "$rc" -eq "$want" ] || { printf 'rc %s (want %s)' "$rc" "$want"; return; }
  # Stderr must be empty: a syntax error also exits 2, and it must not pass as NOT YET.
  [ -s "$e" ] && { printf 'stderr not empty: %s' "$(head -c 200 "$e")"; return; }
  if [ -n "$msg" ]; then
    grep -qF "$msg" "$o" || { printf 'missing "%s"' "$msg"; return; }
  else
    grep -qF 'arm fired' "$o" && { printf 'an arm fired on NOT YET'; return; }
  fi
  return 0
}

# Instrument self-test, reported with printf + exit rather than through the helpers it guards.
ok 'self-test' >/dev/null; bad 'self-test' >/dev/null
if [ "$pass" -ne 1 ] || [ "$fail" -ne 1 ]; then
  printf '[FATAL] helper self-test: pass %s fail %s (want 1 1)\n' "$pass" "$fail" >&2; exit 1
fi
pass=0; fail=0
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/neg.sh"
if [ "$(verdict "$D/neg.sh" T4)" != 'rc 0 (want 2)' ]; then
  printf '[FATAL] self-test: a script that exits 0 was not judged by its exit code\n' >&2; exit 1
fi

if [ ! -f "$PROBE" ]; then
  printf '[FATAL] probe missing: %s\n' "$PROBE" >&2; exit 1
fi

CASES="T1 T2 T4 T5 T6 T7"
for c in $CASES; do
  v="$(verdict "$PROBE" "$c")"
  if [ -z "$v" ]; then ok "probe $c"; else bad "probe $c: $v"; fi
done

# mutate <name> <sed-expression> <case> <expected-verdict>: the mutant must be caught by that case
# with that verdict (an empty expected verdict means the mutant must PASS that case).
mutate() {
  local mp="$D/mut-$1.sh" got
  sed -E "$2" "$PROBE" > "$mp"
  if cmp -s "$PROBE" "$mp"; then bad "mutant $1 did not land"; return; fi
  got="$(verdict "$mp" "$3")"
  if [ "$got" = "$4" ]; then ok "mutant $1 ($3: ${got:-passes})"; else bad "mutant $1 ($3): got '$got', want '$4'"; fi
}
mutate M1-arm1-exit0  '/dependency arm fired/{n;s/exit 5/exit 0/}'                 T1 'rc 0 (want 5)'
mutate M2-arm2-exit0  '/event-grep arm fired/{n;s/exit 5/exit 0/}'                 T2 'rc 0 (want 5)'
mutate M4-fall-exit1  's/^exit 2$/exit 1/'                                         T4 'rc 1 (want 2)'
# shellcheck disable=SC2016 # the $twins is probe source text, not to be expanded here
mutate M5-extra-exit0 's/^exit 2$/[[ "$twins" -eq 0 ]] \&\& exit 0\nexit 2/'      T4 'rc 0 (want 2)'
mutate M6-no-xtrace   '/^  \*x\*\)/d'                                              T7 'rc 5 (want 78)'
mutate M7-no-anchor   "s/'\\^CLOSED\\$'/'CLOSED\$'/"                               T5 'rc 5 (want 2)'
# Must-pass: rewording the arm message after its marker changes no verdict.
mutate H4-reworded    's/(dependency arm fired): .*"$/\1: reworded"/'              T1 ''

# --- anti-vacuity floor (printf + exit, not through the helpers) ---
MIN_ASSERTIONS=13
if [ "$((pass + fail))" -lt "$MIN_ASSERTIONS" ]; then
  printf '[FATAL] assertion floor: %s ran, want >= %s\n' "$((pass + fail))" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
