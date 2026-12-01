#!/usr/bin/env bash
# archive-kb-staged-rename-9136.sh is a NOTIFY-ONLY probe: 5 when either trigger arm fires, 2 when
# both arms measured and neither fired, 3 when it could not measure, 78 under xtrace, and never 0 or 1
# (0 would close #9172 with its acceptance criteria unmet; 1 reads as FAIL). This suite runs a copy of
# it the way the sweeper's FT_LAUNCHER does in the respects this probe can observe (a direct exec of the
# script with a scrubbed environment: only PATH, with a stub `gh` first, and HOME; it reads no other
# variable), against a synthetic repo root, and asserts the exit code, empty stderr, the printed verdict
# line and the stub's call log for every case. It also checks the convention's structural rule (xtrace
# refusal, then the rc-remapping EXIT trap, one trap, no exec/kill). The mutation rows run on every CI run.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="archive-kb-staged-rename-9136.sh"
PROBE="$HERE/$NAME"

pass=0; fail=0; RAN=""
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
trap 'rm -rf "$D"' EXIT

# Stub gh: logs every call, answers only the one call the probe makes (from state files the cases
# write), and logs any other argv as refused — the probe discards gh's stderr, so the log is the only
# place a refusal can be seen.
mkdir -p "$D/bin" "$D/gh" "$D/home"
cat > "$D/bin/gh" <<EOS
#!/bin/sh
printf '%s\n' "\$*" >> "$D/gh/calls"
if [ "\$*" != "issue view 7400 --repo jikig-ai/soleur --json state --jq .state" ]; then
  printf '%s\n' "\$*" >> "$D/gh/refused"; echo "stub gh: unexpected argv: \$*" >&2; exit 64
fi
cat "$D/gh/out"
cat "$D/gh/err" >&2
exit "\$(cat "$D/gh/rc")"
EOS
chmod +x "$D/bin/gh"
CASE_PATH="$D/bin:/usr/bin:/bin"

# One CASE_PATH feeds the pre-check and every case, so a stub that does not resolve cannot go unseen.
if [ "$(PATH="$CASE_PATH" command -v gh)" != "$D/bin/gh" ]; then
  printf '[FATAL] stub gh does not resolve first on CASE_PATH\n' >&2; exit 1
fi

# fixture <case> <root>: gh answer plus the specs tree each case needs.
fixture() {
  local c="$1" r="$2" out=OPEN rc=0 err='' s="$2/knowledge-base/project/specs"
  mkdir -p "$r/scripts/followthroughs"
  rm -f "$D/gh/calls" "$D/gh/refused"
  case "$c" in
    T1|T7) out=CLOSED ;;
    # Two live entries and two archived ones whose stamp order differs from their name order.
    T2) mkdir -p "$s/feat-a" "$s/feat-x" "$s/archive/20250101-000000-feat-zzz" "$s/archive/20260101-000000-feat-x" ;;
    T3) mkdir -p "$s/feat-y" "$s/archive/2026-11-01-120000-feat-y" ;;   # legacy dashed stamp
    T4) mkdir -p "$s/feat-a" "$s/archive/20261101-120000-feat-b" ;;
    T5) out=''; rc=1; err='HTTP 401: Bad credentials'
        mkdir -p "$s/feat-a" "$s/archive/20261101-120000-feat-b" ;;
    T5b) out='NOT CLOSED'
        mkdir -p "$s/feat-a" "$s/archive/20261101-120000-feat-b" ;;
    T5c) out=''; rc=1; err='HTTP 401: Bad credentials'
        mkdir -p "$s/feat-x" "$s/archive/20260101-000000-feat-x" ;;
    T6) mkdir -p "$s/feat-a" ;;
  esac
  if [ -n "$out" ]; then printf '%s\n' "$out" > "$D/gh/out"; else : > "$D/gh/out"; fi
  printf '%s' "$err" > "$D/gh/err"
  printf '%s\n' "$rc" > "$D/gh/rc"
}

# static_verdict <probe-source> -> the first broken structural clause, or nothing
# (followthrough-convention.md: refusal first, the rc-remapping EXIT trap directly after it).
static_verdict() {
  local src="$1" n end tl
  n="$(grep -c '^trap ' "$src")"
  [ "$n" = 1 ] || { printf 'trap count %s (want 1)' "$n"; return; }
  if grep -nE '(^|[^A-Za-z_-])(exec|kill)[[:space:]]' "$src" | grep -qvE '^[0-9]+:[[:space:]]*#'; then
    printf 'exec or kill on an executable line'; return
  fi
  end="$(awk '/^case "\$-" in$/ { s = 1 } s && /^esac$/ { print NR; exit }' "$src")"
  tl="$(grep -n '^trap ' "$src" | cut -d: -f1)"
  [ -n "$end" ] && [ "$tl" = "$((end + 1))" ] || { printf 'trap is not the line after the xtrace refusal'; return; }
  grep -qF "2|3|5|78) ;; *)" "$src" || { printf 'trap does not keep the vocabulary'; return; }
  return 0
}

# verdict <probe-source> <case> -> prints the first broken clause, or nothing. The only judge, so the
# real probe and every mutant are graded by the same code.
verdict() {
  local src="$1" c="$2" r="$D/root-$2-$RANDOM" p rc=0 want=2 msg='' o e
  if [ "$c" = S ]; then static_verdict "$src"; return; fi
  fixture "$c" "$r"
  p="$r/scripts/followthroughs/$NAME"
  if ! cp "$src" "$p" || ! chmod +x "$p"; then printf 'could not stage the probe'; return; fi
  o="$D/out"; e="$D/err"
  if [ "$c" = T7 ]; then
    env -i PATH="$CASE_PATH" HOME="$D/home" "$BASH" -x "$p" > "$o" 2> "$e" || rc=$?
    [ "$rc" -eq 78 ] || { printf 'rc %s (want 78)' "$rc"; return; }
    grep -qF 'refusing to run under xtrace' "$e" || { printf 'no xtrace refusal on stderr'; return; }
    grep -qF 'arm fired' "$o" && { printf 'an arm fired under xtrace'; return; }
    [ -s "$D/gh/calls" ] && { printf 'gh invoked under xtrace'; return; }
    return 0
  fi
  env -i PATH="$CASE_PATH" HOME="$D/home" "$p" > "$o" 2> "$e" || rc=$?
  [ -s "$D/gh/refused" ] && { printf 'stub gh refused argv: %s' "$(head -n 1 "$D/gh/refused")"; return; }
  case "$c" in
    T1) want=5; msg='dependency arm fired' ;;
    T2|T3|T5c) want=5; msg='event-grep arm fired' ;;
    T5|T5b) want=3; msg='CANNOT ESTABLISH' ;;
  esac
  [ "$rc" -eq "$want" ] || { printf 'rc %s (want %s)' "$rc" "$want"; return; }
  # Stderr must be empty: a syntax error also exits 2, and it must not pass as NOT YET.
  [ -s "$e" ] && { printf 'stderr not empty: %s' "$(head -c 200 "$e")"; return; }
  if [ -n "$msg" ]; then
    grep -qF "$msg" "$o" || { printf 'missing "%s"' "$msg"; return; }
  else
    grep -qF 'arm fired' "$o" && { printf 'an arm fired on NOT YET'; return; }
    grep -qF 'CANNOT ESTABLISH' "$o" && { printf 'CANNOT ESTABLISH on NOT YET'; return; }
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

for c in T1 T2 T3 T4 T5 T5b T5c T6 T7 S; do
  RAN="$RAN probe:$c"
  v="$(verdict "$PROBE" "$c")"
  if [ -z "$v" ]; then ok "probe $c"; else bad "probe $c: $v"; fi
done

# mutate <name> <sed-expression> <case> <expected-verdict>: the mutant must be caught by that case
# with that verdict (an empty expected verdict means the mutant must PASS that case).
mutate() {
  local mp="$D/mut-$1.sh" got
  RAN="$RAN mutant:$1"
  sed -E "$2" "$PROBE" > "$mp"
  if cmp -s "$PROBE" "$mp"; then bad "mutant $1 did not land"; return; fi
  got="$(verdict "$mp" "$3")"
  if [ "$got" = "$4" ]; then ok "mutant $1 ($3: ${got:-passes})"; else bad "mutant $1 ($3): got '$got', want '$4'"; fi
}
# shellcheck disable=SC2016 # the sed scripts quote probe source text, not expansions for this shell
{
# Exit vocabulary: a stray 0 anywhere is remapped to 3 by the EXIT trap (so these also pin the trap).
mutate M1-arm1-exit0      '/dependency arm fired/{n;s/exit 5/exit 0/}'                    T1 'rc 3 (want 5)'
mutate M2-arm2-exit0      '/event-grep arm fired/{n;s/exit 5/exit 0/}'                    T2 'rc 3 (want 5)'
mutate M4-notyet-exit0    's/^  exit 2$/  exit 0/'                                        T4 'rc 3 (want 2)'
# Arm 1 reads: allowlist, and a failed read is CANNOT ESTABLISH, not NOT YET.
mutate M7-allowlist       's/^  CLOSED\)$/  *CLOSED*)/'                                   T5b 'rc 5 (want 3)'
mutate M7b-unknown-ignored 's/^  \[\[ -z "\$dep_unknown" \]\] \|\| cannot .*$/  :/'       T5 'rc 2 (want 3)'
mutate M12-argv-drift     's/view 7400/view 7401/'                                        T4 'stub gh refused argv: issue view 7401 --repo jikig-ai/soleur --json state --jq .state'
# Arm 2 reads: both stamp lineages, and the archive listing is sorted before comm.
mutate M3-legacy-stamp    's/\[0-9\]\{4\}-\[0-9\]\{2\}-/[0-9]{4}-NOPE-/'                    T3 'rc 2 (want 5)'
mutate M3b-archive-unsorted 's/^      \| sort\)\)"/      | cat))"/'                        T2 'rc 3 (want 5)'
# xtrace refusal: first, and before any gh call.
mutate M6-no-xtrace       '/^  \*x\*\)/d'                                                 T7 'rc 5 (want 78)'
mutate M6b-gh-before-refusal 's/^case "\$-" in$/gh issue view 7400 --repo jikig-ai\/soleur --json state --jq .state >\/dev\/null 2>\&1\ncase "$-" in/' T7 'gh invoked under xtrace'
mutate M11-refusal-text   's/refusing to run under xtrace/xtrace refused/'                T7 'no xtrace refusal on stderr'
# Every clause of the verdict is load-bearing: stderr, each arm line, the CANNOT line, NOT YET silence.
mutate M8-stderr-noise    's/^not_yet$/echo noise >\&2\nnot_yet/'                         T4 'stderr not empty: noise'
mutate M9-arm1-silent     's/^    echo "dependency arm fired/    : "dependency arm fired/' T1 'missing "dependency arm fired"'
mutate M9b-arm2-silent    's/^  echo "event-grep arm fired/  : "event-grep arm fired/'     T2 'missing "event-grep arm fired"'
mutate M10-stray-arm      's/^not_yet$/echo "stray arm fired"\nnot_yet/'                  T4 'an arm fired on NOT YET'
mutate M10b-cannot-silent 's/echo "CANNOT ESTABLISH: \$1"; //'                            T5 'missing "CANNOT ESTABLISH"'
# Structural rule: one trap, directly after the refusal, nothing that bypasses it.
mutate S1-second-trap     's/^cannot\(\)/trap - EXIT\ncannot()/'                           S 'trap count 2 (want 1)'
mutate S2-gap-before-trap 's/^trap /FOO=1\ntrap /'                                        S 'trap is not the line after the xtrace refusal'
mutate S3-exec            's/^not_yet$/exec true\nnot_yet/'                               S 'exec or kill on an executable line'
# Must-pass: rewording the arm message after its marker changes no verdict.
mutate H4-reworded        's/(dependency arm fired): .*"$/\1: reworded"/'                 T1 ''
}

# --- anti-vacuity: every expected row ran exactly once (printf + exit, not through the helpers) ---
EXPECTED_RAN=" probe:T1 probe:T2 probe:T3 probe:T4 probe:T5 probe:T5b probe:T5c probe:T6 probe:T7 probe:S mutant:M1-arm1-exit0 mutant:M2-arm2-exit0 mutant:M4-notyet-exit0 mutant:M7-allowlist mutant:M7b-unknown-ignored mutant:M12-argv-drift mutant:M3-legacy-stamp mutant:M3b-archive-unsorted mutant:M6-no-xtrace mutant:M6b-gh-before-refusal mutant:M11-refusal-text mutant:M8-stderr-noise mutant:M9-arm1-silent mutant:M9b-arm2-silent mutant:M10-stray-arm mutant:M10b-cannot-silent mutant:S1-second-trap mutant:S2-gap-before-trap mutant:S3-exec mutant:H4-reworded"
if [ "$RAN" != "$EXPECTED_RAN" ]; then
  printf '[FATAL] row set: ran [%s], want [%s]\n' "$RAN" "$EXPECTED_RAN" >&2
  exit 1
fi
MIN_ASSERTIONS=30
if [ "$((pass + fail))" -lt "$MIN_ASSERTIONS" ]; then
  printf '[FATAL] assertion floor: %s ran, want >= %s\n' "$((pass + fail))" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
