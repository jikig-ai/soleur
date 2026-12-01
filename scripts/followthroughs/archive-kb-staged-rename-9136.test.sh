#!/usr/bin/env bash
# archive-kb-staged-rename-9136.sh is a NOTIFY-ONLY probe: 5 when either trigger arm fires, 2 when
# both arms measured and neither fired, 3 when it could not measure, 78 under xtrace, and never 0 or 1
# (0 would close #9172 with its acceptance criteria unmet; 1 reads as FAIL). This suite runs a copy of
# it the way the sweeper's FT_LAUNCHER does in the respects this probe can observe (a direct exec with
# a scrubbed environment: only PATH, with stubs first, and HOME; it reads no other variable), against a
# synthetic repo root, with SIGPIPE ignored as on a CI runner. Stubs: `gh` checks its argv argument by
# argument and logs calls and refusals; `ls`, `grep`, `sort`, `sed` and `comm` pass through to the real
# tool unless a case tells them to fail (they then drain their input and print an error on stderr).
#
# Per case the judge asserts: no refused gh argv; the exit code (a mismatch prints the first stdout
# line); exactly one gh call; empty stderr; then stdout — empty on NOT YET, otherwise exactly one line matching the case's
# expected line (exact, or a prefix for the dependency arm). T7 asserts 78, the refusal on stderr,
# empty stdout, and no gh call. Case S is structural: the shebang, then opening code lines that are
# exactly the xtrace refusal followed by the rc-remapping EXIT trap, one trap, and no exec/kill. Every clause has
# a mutation row that proves it fires; the rows run on every CI run.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="archive-kb-staged-rename-9136.sh"
PROBE="$HERE/$NAME"

pass=0; fail=0; RAN=""
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
trap 'rm -rf "$D"' EXIT

# Stub gh: logs every call, answers only the probe's one call (from state files the cases write), and
# logs any other argv as refused — the probe discards gh's stderr, so the log is where a refusal shows.
mkdir -p "$D/bin" "$D/gh" "$D/home" "$D/fail"
cat > "$D/bin/gh" <<EOS
#!/bin/sh
printf '%s|' "\$@" >> "$D/gh/calls"; echo >> "$D/gh/calls"
if [ "\$(printf '%s|' "\$@")" != "issue|view|7400|--repo|jikig-ai/soleur|--json|state|--jq|.state|" ]; then
  printf '%s|' "\$@" >> "$D/gh/refused"; exit 64
fi
cat "$D/gh/out"
cat "$D/gh/err" >&2
exit "\$(cat "$D/gh/rc")"
EOS
# Failable pass-through stubs: fail (exit 2) when "$D/fail/<tool>" exists and the last argument ends
# with its content (empty content: every call fails). A failing stub first drains its piped stdin and
# any /dev/fd operands, so its writer never takes EPIPE (SIGPIPE is ignored on CI runners), then
# prints an error on stderr the way a real tool does.
for t in ls grep sort sed comm; do
  real="$(PATH=/usr/bin:/bin command -v "$t")" || { printf '[FATAL] no real %s\n' "$t" >&2; exit 1; }
  cat > "$D/bin/$t" <<EOS
#!/bin/sh
if [ -f "$D/fail/$t" ]; then
  pat="\$(cat "$D/fail/$t")"; last=""
  for a in "\$@"; do last="\$a"; done
  case "\$last" in *"\$pat")
    if [ -p /dev/stdin ]; then cat >/dev/null; fi
    for a in "\$@"; do case "\$a" in /dev/fd/*) cat "\$a" >/dev/null ;; esac; done
    echo "$t: simulated failure" >&2; exit 2 ;;
  esac
fi
exec "$real" "\$@"
EOS
done
chmod +x "$D/bin/"*
CASE_PATH="$D/bin:/usr/bin:/bin"

# One CASE_PATH feeds the pre-check and every case, so a stub that does not resolve cannot go unseen.
for t in gh ls grep sort sed comm; do
  if [ "$(PATH="$CASE_PATH" command -v "$t")" != "$D/bin/$t" ]; then
    printf '[FATAL] stub %s does not resolve first on CASE_PATH\n' "$t" >&2; exit 1
  fi
done

# Every probe run below has SIGPIPE ignored, as a GitHub Actions job step does. Negative control: the
# disposition really reaches a child (Linux /proc; skipped where /proc is absent).
if [ -r /proc/self/status ]; then
  sigign="$( (trap '' PIPE; awk '/^SigIgn:/ { print $2 }' /proc/self/status) )"
  if [ $(( 16#${sigign:-0} & 0x1000 )) -eq 0 ]; then
    printf '[FATAL] SIGPIPE is not ignored in the probe environment (SigIgn=%s)\n' "$sigign" >&2; exit 1
  fi
fi

# fixture <case> <root>: gh answer, failing tools, and the specs tree each case needs.
fixture() {
  local c="$1" r="$2" out=OPEN rc=0 err='' s="$2/knowledge-base/project/specs"
  mkdir -p "$r/scripts/followthroughs"
  rm -f "$D/gh/calls" "$D/gh/refused" "$D/fail/"*
  # T2's tree: two live entries, and two archived ones whose stamp order differs from name order.
  case "$c" in T2|T8|T8b|T9|T9b|T9c|T9d|T9e)
    mkdir -p "$s/feat-a" "$s/feat-x" "$s/archive/20250101-000000-feat-zzz" "$s/archive/20260101-000000-feat-x" ;;
  esac
  case "$c" in
    T1|T7) out=CLOSED ;;
    T2b) mkdir -p "$s/feat-p" "$s/feat-q" "$s/archive/20260101-000000-feat-p" "$s/archive/2026-01-02-000000-feat-q" ;;
    T3) mkdir -p "$s/feat-y" "$s/archive/2026-11-01-120000-feat-y" ;;   # legacy dashed stamp
    # A non-feat twin whose name contains "feat" is not a spec twin: still NOT YET.
    T4) mkdir -p "$s/feat-a" "$s/fix-feat-x" "$s/archive/20261101-120000-feat-b" "$s/archive/20261101-120000-fix-feat-x" ;;
    T5) out=OPEN; rc=1; err='HTTP 401: Bad credentials'       # a failed read, whatever it printed
        mkdir -p "$s/feat-a" "$s/archive/20261101-120000-feat-b" ;;
    T5b) out='NOT CLOSED'
        mkdir -p "$s/feat-a" "$s/archive/20261101-120000-feat-b" ;;
    T5d) out=''                                                # gh succeeded and printed nothing
        mkdir -p "$s/feat-a" "$s/archive/20261101-120000-feat-b" ;;
    T5e) out='OPENED'
        mkdir -p "$s/feat-a" "$s/archive/20261101-120000-feat-b" ;;
    T5c) out=''; rc=1; err='HTTP 401: Bad credentials'
        mkdir -p "$s/feat-x" "$s/archive/20260101-000000-feat-x" ;;
    T6) mkdir -p "$s/feat-a" ;;
    T6b) out=''; rc=1; mkdir -p "$s/feat-a" ;;
    T8) printf '/specs/archive' > "$D/fail/ls" ;;
    T8b) printf '/project/specs' > "$D/fail/ls" ;;
    T9) : > "$D/fail/comm" ;;
    T9b) : > "$D/fail/sort" ;;
    T9c) : > "$D/fail/sed" ;;
    T9d) : > "$D/fail/grep" ;;
    T9e) printf '.' > "$D/fail/grep" ;;                            # only the count's `grep -c .` fails
    T10) mkdir -p "$s/archive/20261101-120000-feat-b" ;;           # no live feat entry at all
  esac
  if [ -n "$out" ]; then printf '%s\n' "$out" > "$D/gh/out"; else : > "$D/gh/out"; fi
  printf '%s' "$err" > "$D/gh/err"
  printf '%s\n' "$rc" > "$D/gh/rc"
}

# The probe's opening code lines (comments and blank lines removed), pinned verbatim: the refusal
# first, the rc-remapping EXIT trap directly after it (followthrough-convention.md NOTIFY-ONLY rule).
read -r -d '' PROLOGUE <<'EOP'
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this probe handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac
trap 'set -- "$?"; case "$1" in 2|3|5|78) ;; *) echo "CANNOT ESTABLISH: internal error (exit status $1) or killed by a signal"; exit 3 ;; esac' EXIT
EOP

# static_verdict <probe-source>: PASS, or the first broken structural clause.
static_verdict() {
  local code n
  [ "$(head -n 1 "$1")" = '#!/usr/bin/env bash' ] || { printf 'shebang is not #!/usr/bin/env bash'; return; }
  code="$(grep -vE '^[[:space:]]*(#|$)' "$1")"
  [ "$(head -n 5 <<<"$code")" = "$PROLOGUE" ] || { printf 'prologue differs'; return; }
  n="$(grep -cE '(^|[^A-Za-z0-9_-])trap([^A-Za-z0-9_-]|$)' <<<"$code")"
  [ "$n" = 1 ] || { printf 'trap count %s (want 1)' "$n"; return; }
  if grep -qE '(^|[^A-Za-z0-9_-])(exec|kill|pkill|killall)([^A-Za-z0-9_-]|$)' <<<"$code"; then
    printf 'exec or kill on a code line'; return
  fi
  printf 'PASS'
}

# verdict <probe-source> <case>: PASS, or the first broken clause. The only judge, so the real probe
# and every mutant are graded by the same code.
verdict() {
  local src="$1" c="$2" r="$D/root-$2-$RANDOM" p rc=0 want=2 line='' o e first n
  if [ "$c" = S ]; then static_verdict "$src"; return; fi
  fixture "$c" "$r"
  p="$r/scripts/followthroughs/$NAME"
  if ! cp "$src" "$p" || ! chmod +x "$p"; then printf 'could not stage the probe'; return; fi
  o="$D/out"; e="$D/err"
  if [ "$c" = T7 ]; then
    (trap '' PIPE; exec env -i PATH="$CASE_PATH" HOME="$D/home" "$BASH" -x "$p") > "$o" 2> "$e" || rc=$?
    [ "$rc" -eq 78 ] || { printf 'rc %s (want 78)' "$rc"; return; }
    grep -qF 'refusing to run under xtrace' "$e" || { printf 'no xtrace refusal on stderr'; return; }
    [ -s "$o" ] && { printf 'stdout under xtrace: %s' "$(head -n 1 "$o")"; return; }
    [ -s "$D/gh/calls" ] && { printf 'gh invoked under xtrace'; return; }
    printf 'PASS'; return
  fi
  (trap '' PIPE; exec env -i PATH="$CASE_PATH" HOME="$D/home" "$p") > "$o" 2> "$e" || rc=$?
  [ -s "$D/gh/refused" ] && { printf 'stub gh refused argv: %s' "$(cat "$D/gh/refused")"; return; }
  local unread="CANNOT ESTABLISH: could not read #7400's state (gh failed or returned an unrecognised value)"
  case "$c" in
    T1) want=5; line='dependency arm fired: *' ;;
    T2|T3|T5c) want=5; line='event-grep arm fired: 1 stranded spec twin(s) present (post-#9127 baseline is 0)' ;;
    T2b) want=5; line='event-grep arm fired: 2 stranded spec twin(s) present (post-#9127 baseline is 0)' ;;
    T5|T5b|T5d|T5e) want=3; line="$unread; arm 2 found no twin" ;;
    T6b) want=3; line="$unread; the specs tree is not laid out" ;;
    T8) want=3; line='CANNOT ESTABLISH: could not list the specs archive' ;;
    T8b) want=3; line='CANNOT ESTABLISH: could not list the specs tree' ;;
    T9) want=3; line='CANNOT ESTABLISH: could not compare the specs listings' ;;
    T9b) want=3; line='CANNOT ESTABLISH: could not read the live specs listing' ;;
    T9c) want=3; line='CANNOT ESTABLISH: could not read the archive listing' ;;
    T9d) want=3; line='CANNOT ESTABLISH: could not read the live specs listing' ;;
    T9e) want=3; line='CANNOT ESTABLISH: could not count the twins' ;;
  esac
  first="$(head -n 1 "$o")"
  [ "$rc" -eq "$want" ] || { printf 'rc %s (want %s): %s' "$rc" "$want" "$first"; return; }
  n="$(grep -c '' "$D/gh/calls" 2>/dev/null)"
  [ "$n" = 1 ] || { printf 'gh called %s times (want 1)' "${n:-0}"; return; }
  # Stderr must be empty: a syntax error also exits 2, and it must not pass as NOT YET.
  [ -s "$e" ] && { printf 'stderr not empty: %s' "$(head -c 200 "$e")"; return; }
  if [ -z "$line" ]; then
    [ -s "$o" ] && { printf 'stdout on NOT YET: %s' "$first"; return; }
  else
    n="$(grep -c '' "$o")"
    [ "$n" = 1 ] || { printf 'stdout has %s lines (want 1)' "$n"; return; }
    # shellcheck disable=SC2053 # $line is a glob on purpose (T1 matches a prefix)
    [[ "$first" == $line ]] || { printf 'stdout line: %s' "$first"; return; }
  fi
  printf 'PASS'
}

# Instrument self-test, reported with printf + exit rather than through the helpers it guards.
ok 'self-test' >/dev/null; bad 'self-test' >/dev/null
if [ "$pass" -ne 1 ] || [ "$fail" -ne 1 ]; then
  printf '[FATAL] helper self-test: pass %s fail %s (want 1 1)\n' "$pass" "$fail" >&2; exit 1
fi
pass=0; fail=0
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/neg.sh"
if [ "$(verdict "$D/neg.sh" T4)" != 'rc 0 (want 2): ' ]; then
  printf '[FATAL] self-test: a script that exits 0 was not judged by its exit code\n' >&2; exit 1
fi

if [ ! -f "$PROBE" ]; then
  printf '[FATAL] probe missing: %s\n' "$PROBE" >&2; exit 1
fi

for c in T1 T2 T2b T3 T4 T5 T5b T5c T5d T5e T6 T6b T7 T8 T8b T9 T9b T9c T9d T9e T10 S; do
  RAN="$RAN probe:$c"
  v="$(verdict "$PROBE" "$c")"
  if [ "$v" = PASS ]; then ok "probe $c"; else bad "probe $c: $v"; fi
done

# mutate <name> <sed-expression> <case> <expected-verdict>: the mutant must get exactly that verdict
# from that case (PASS for a must-pass row).
mutate() {
  local mp="$D/mut-$1.sh" got
  RAN="$RAN mutant:$1"
  sed -E "$2" "$PROBE" > "$mp"
  if cmp -s "$PROBE" "$mp"; then bad "mutant $1 did not land"; return; fi
  got="$(verdict "$mp" "$3")"
  if [ "$got" = "$4" ]; then ok "mutant $1 ($3: $got)"; else bad "mutant $1 ($3): got '$got', want '$4'"; fi
}
A1='dependency arm fired: #7400 (archival convention Tier 2) is closed — archive-kb.sh fix is due-or-moot'
A2='event-grep arm fired: 1 stranded spec twin(s) present (post-#9127 baseline is 0)'
IE='CANNOT ESTABLISH: internal error (exit status'
UR="CANNOT ESTABLISH: could not read #7400's state (gh failed or returned an unrecognised value)"
# shellcheck disable=SC2016 # the sed scripts quote probe source text, not expansions for this shell
{
# Exit vocabulary: a stray 0 or 1 anywhere is remapped to 3 by the EXIT trap.
mutate M1-arm1-exit0      '/dependency arm fired/{n;s/exit 5/exit 0/}'          T1  "rc 3 (want 5): $A1"
mutate M2-arm2-exit0      '/event-grep arm fired/{n;s/exit 5/exit 0/}'          T2  "rc 3 (want 5): $A2"
mutate M4-notyet-exit0    's/^  exit 2$/  exit 0/'                              T4  "rc 3 (want 2): $IE 0) or killed by a signal"
mutate M4b-notyet-exit1   's/^  exit 2$/  exit 1/'                              T4  "rc 3 (want 2): $IE 1) or killed by a signal"
# Arm 1: allowlisted state; a failed or unrecognised read is CANNOT ESTABLISH, never NOT YET.
mutate M7-allowlist       's/^  CLOSED\)$/  *CLOSED*)/'                         T5b "rc 5 (want 3): $A1"
mutate M7b-unknown-ignored 's/^  \[\[ -z "\$dep_unknown" \]\] \|\| cannot .*$/  :/' T5 'rc 2 (want 3): '
mutate M7c-no-read-fallback 's/\|\| state="\(read failed\)"/|| true/'            T5  'rc 2 (want 3): '
mutate M17-open-widened   's/^  OPEN\) ;;$/  *OPEN*) ;;/'                       T5e 'rc 2 (want 3): '
mutate M17b-empty-is-open 's/^  OPEN\) ;;$/  OPEN|"") ;;/'                       T5d 'rc 2 (want 3): '
mutate M24-gh-twice       's/^dep_unknown=""$/dep_unknown=""\ngh issue view 7400 --repo jikig-ai\/soleur --json state --jq .state >\/dev\/null 2>\&1/' T4 'gh called 2 times (want 1)'
mutate M12-argv-drift     's/view 7400/view 7401/'                              T4  'stub gh refused argv: issue|view|7401|--repo|jikig-ai/soleur|--json|state|--jq|.state|'
mutate M12b-argv-joined   's/--json state/"--json state"/'                      T4  'stub gh refused argv: issue|view|7400|--repo|jikig-ai/soleur|--json state|--jq|.state|'
# Arm 2: both stamp lineages, feat-only, sorted, and every stage checked.
mutate M3-legacy-stamp    's/\[0-9\]\{4\}-\[0-9\]\{2\}-/[0-9]{4}-NOPE-/'          T3  'rc 2 (want 5): '
mutate M3b-archive-unsorted 's#\{6\}-//'"'"' \| sort; \}#{6}-//'"'"'; }#'       T2  'rc 3 (want 5): CANNOT ESTABLISH: could not compare the specs listings'
mutate M14-feat-filter    's/\| \{ grep '"'"'\^feat'"'"' \|\| \[ \$\? -eq 1 \]; \} \|/|/' T4 "rc 5 (want 2): $A2"
mutate M15-grep-nomatch   's/\{ grep '"'"'\^feat'"'"' \|\| \[ \$\? -eq 1 \]; \}/grep '"'"'^feat'"'"'/' T10 'rc 3 (want 2): CANNOT ESTABLISH: could not read the live specs listing'
mutate M16-count-nomatch  's/ \|\| \[\[ \$\? -eq 1 \]\] \|\| cannot "could not count/ || cannot "could not count/' T4 'rc 3 (want 2): CANNOT ESTABLISH: could not count the twins'
mutate M25-count-error-ok  's/\|\| \[\[ \$\? -eq 1 \]\] \|\|/|| [[ $? -ge 1 ]] ||/' T9e 'rc 2 (want 3): '
mutate M18-count-literal  's/fired: \$count stranded/fired: 1 stranded/'         T2b 'stdout line: event-grep arm fired: 1 stranded spec twin(s) present (post-#9127 baseline is 0)'
mutate M19-feat-unanchored "s/grep '\\^feat'/grep 'feat'/"                          T4  "rc 5 (want 2): $A2"
mutate M20-grep-error-ok  "s/\\{ grep '\\^feat' \\|\\| \\[ \\\$\\? -eq 1 \\]; \\}/{ grep '^feat' || true; }/" T9d 'stdout line: CANNOT ESTABLISH: could not count the twins'
mutate M21-ls-stderr      's/ls -1 "\$SPECS\/archive" 2>\/dev\/null/ls -1 "$SPECS\/archive"/' T8 'stderr not empty: ls: simulated failure'
mutate M22-comm-stderr    's/"\$arch_names"\) 2>\/dev\/null\)"/"$arch_names"))"/' T9 'stderr not empty: comm: simulated failure'
mutate C1-tree-unchecked  's/\|\| cannot "could not list the specs tree"/|| live=""/'      T8b 'rc 2 (want 3): '
mutate C2-archive-unchecked 's/\|\| cannot "could not list the specs archive"/|| archived=""/' T8 'rc 2 (want 3): '
mutate C3-live-unchecked  's/\|\| cannot "could not read the live specs listing"/|| :/' T9b 'stdout line: CANNOT ESTABLISH: could not read the archive listing'
mutate C4-arch-unchecked  's/\|\| cannot "could not read the archive listing"/|| :/'   T9c 'rc 2 (want 3): '
mutate C5-comm-exit1      's/\|\| cannot "could not compare the specs listings"/|| exit 1/' T9 "stdout line: $IE 1) or killed by a signal"
mutate C6-wrong-cause     's/not_yet "the specs tree is not laid out"/not_yet "arm 2 found no twin"/' T6b "stdout line: $UR; arm 2 found no twin"
# xtrace refusal: first, before any gh call, and silent on stdout.
mutate M6-no-xtrace       '/^  \*x\*\)/d'                                       T7  'rc 5 (want 78)'
mutate M6b-gh-before-refusal 's/^case "\$-" in$/gh issue view 7400 --repo jikig-ai\/soleur --json state --jq .state >\/dev\/null 2>\&1\ncase "$-" in/' T7 'gh invoked under xtrace'
mutate M6c-stdout-before-refusal 's/^case "\$-" in$/echo early\ncase "$-" in/'   T7  'stdout under xtrace: early'
mutate M11-refusal-text   's/refusing to run under xtrace/xtrace refused/'      T7  'no xtrace refusal on stderr'
# Every clause of the verdict fires: stderr, NOT YET silence, line count, line content.
mutate M8-stderr-noise    's/^not_yet "arm 2 found no twin"$/echo noise >\&2\nnot_yet "arm 2 found no twin"/' T4 'stderr not empty: noise'
mutate M10-stray-line     's/^not_yet "arm 2 found no twin"$/echo stray\nnot_yet "arm 2 found no twin"/'    T4 'stdout on NOT YET: stray'
mutate M9-arm1-silent     's/^    echo "dependency arm fired/    : "dependency arm fired/' T1 'stdout has 0 lines (want 1)'
mutate M9b-arm2-silent    's/^  echo "event-grep arm fired/  : "event-grep arm fired/'     T2 'stdout has 0 lines (want 1)'
mutate M9c-extra-line     's/^    exit 5 ;;$/    echo extra\n    exit 5 ;;/'    T1  'stdout has 2 lines (want 1)'
mutate M10b-wrong-line    's/^not_yet "arm 2 found no twin"$/not_yet "xx"/'     T5  "stdout line: $UR; xx"
# Structural rule: the exact prologue, one trap, nothing that bypasses it.
mutate S1-indented-trap   's/^  exit 2$/  trap - EXIT\n  exit 2/'              S   'trap count 2 (want 1)'
mutate S2-gap-before-trap 's/^trap /FOO=1\ntrap /'                              S   'prologue differs'
mutate S3-exec            's/^not_yet "arm 2 found no twin"$/exec true\nnot_yet "arm 2 found no twin"/' S 'exec or kill on a code line'
mutate S4-quoted-kill     's/^not_yet "arm 2 found no twin"$/"kill" -9 $$\nnot_yet "arm 2 found no twin"/' S 'exec or kill on a code line'
mutate S6-shebang         's@^#!/usr/bin/env bash$@#!/bin/sh@'                  S   'shebang is not #!/usr/bin/env bash'
mutate S5-trap-admits-1   's/in 2\|3\|5\|78\) ;;/in 1|2|3|5|78) ;;/'           S   'prologue differs'
# Must-pass: rewording the dependency message after its marker changes no verdict.
mutate H4-reworded        's/(dependency arm fired): .*"$/\1: reworded"/'       T1  'PASS'
}

# --- anti-vacuity: every expected row ran exactly once, in order (printf + exit, not the helpers) ---
EXPECTED_RAN=" probe:T1 probe:T2 probe:T2b probe:T3 probe:T4 probe:T5 probe:T5b probe:T5c probe:T5d probe:T5e probe:T6 probe:T6b probe:T7 probe:T8 probe:T8b probe:T9 probe:T9b probe:T9c probe:T9d probe:T9e probe:T10 probe:S"
EXPECTED_RAN="$EXPECTED_RAN mutant:M1-arm1-exit0 mutant:M2-arm2-exit0 mutant:M4-notyet-exit0 mutant:M4b-notyet-exit1 mutant:M7-allowlist mutant:M7b-unknown-ignored mutant:M7c-no-read-fallback mutant:M17-open-widened mutant:M17b-empty-is-open mutant:M24-gh-twice mutant:M12-argv-drift mutant:M12b-argv-joined"
EXPECTED_RAN="$EXPECTED_RAN mutant:M3-legacy-stamp mutant:M3b-archive-unsorted mutant:M14-feat-filter mutant:M15-grep-nomatch mutant:M16-count-nomatch mutant:M25-count-error-ok mutant:M18-count-literal mutant:M19-feat-unanchored mutant:M20-grep-error-ok mutant:M21-ls-stderr mutant:M22-comm-stderr mutant:C1-tree-unchecked mutant:C2-archive-unchecked mutant:C3-live-unchecked mutant:C4-arch-unchecked mutant:C5-comm-exit1 mutant:C6-wrong-cause"
EXPECTED_RAN="$EXPECTED_RAN mutant:M6-no-xtrace mutant:M6b-gh-before-refusal mutant:M6c-stdout-before-refusal mutant:M11-refusal-text mutant:M8-stderr-noise mutant:M10-stray-line mutant:M9-arm1-silent mutant:M9b-arm2-silent mutant:M9c-extra-line mutant:M10b-wrong-line"
EXPECTED_RAN="$EXPECTED_RAN mutant:S1-indented-trap mutant:S2-gap-before-trap mutant:S3-exec mutant:S4-quoted-kill mutant:S6-shebang mutant:S5-trap-admits-1 mutant:H4-reworded"
if [ "$RAN" != "$EXPECTED_RAN" ]; then
  printf '[FATAL] row set: ran [%s], want [%s]\n' "$RAN" "$EXPECTED_RAN" >&2
  exit 1
fi
MIN_ASSERTIONS=68
if [ "$((pass + fail))" -lt "$MIN_ASSERTIONS" ]; then
  printf '[FATAL] assertion floor: %s ran, want >= %s\n' "$((pass + fail))" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
