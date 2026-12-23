#!/usr/bin/env bash
# Contract & mutation test suite for scripts/followthroughs/openrouter-dpa-transition-14416.sh
# (W36 notify-only DPA transition follow-through probe for #14416, Ref #14404).
#
# Invariants pinned:
#   - NEVER exits 0 (must not auto-close #14416) or 1 (must not reopen #14416).
#   - Exit 2 (NOT YET) before 2027-01-03.
#   - Exit 5 (ACTION REQUIRED) on Milestone 1 (2027-01-03..2027-01-09) and Milestone 2 (>=2027-01-10).
#   - Exit 3 (CANNOT ESTABLISH) on malformed date override or unexpected command failure (via EXIT trap).
#   - Exit 78 (REFUSED) under xtrace (-x) without emitting ACTION REQUIRED.
#   - Structural ordering: Rule A xtrace refusal directly below `set -uo pipefail`, single EXIT trap
#     directly after xtrace refusal, no exec/kill calls, SIGPIPE-safe execution, clean stdout-only
#     bounded public output (<3500 bytes, no stderr, no @, no <!--, no leading + or ::).

set -uo pipefail

# Refuses an empty, relative, root or synthetic-fs fixture dir (byte-identical copy; the
# fixture-dir-operand-assert suite pins every tracked copy).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/openrouter-dpa-transition-14416.sh"
SWEEPER="$HERE/../sweep-followthroughs.sh"
LAUNCH_PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

D="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
assert_fixture_dir "$D"
trap 'rm -rf "$D"' EXIT

# Verify launcher PATH and HOME forwarding in sweep-followthroughs.sh match our env -i invocation.
if [ "$(grep -cxF "    env = {b\"PATH\": b\"$LAUNCH_PATH\"}" "$SWEEPER")" != 1 ] \
  || ! grep -qE '^ +export -- HOME ' "$SWEEPER"; then
  printf '[FATAL] the launch environment no longer matches the launcher in %s\n' "$SWEEPER" >&2; exit 1
fi

# Helper: run a probe with a given UTC date override (or unset) under sweeper-like env -i.
run_probe() {
  local p="$1" override="$2" out_f="$3" err_f="$4" rc=0
  if [ "$override" = "__UNSET__" ]; then
    env -i PATH="$LAUNCH_PATH" HOME="${HOME:-/nonexistent}" SOLEUR_FT_EARLIEST=2027-01-03T00:00:00Z \
      timeout -k 2 10 "$p" >"$out_f" 2>"$err_f" </dev/null || rc=$?
  else
    env -i PATH="$LAUNCH_PATH" HOME="${HOME:-/nonexistent}" SOLEUR_FT_EARLIEST=2027-01-03T00:00:00Z \
      OPENROUTER_DPA_NOW_UTC="$override" \
      timeout -k 2 10 "$p" >"$out_f" 2>"$err_f" </dev/null || rc=$?
  fi
  return "$rc"
}

check_public_hygiene() {
  local out_f="$1" err_f="$2"
  if [ -s "$err_f" ]; then printf 'writes to stderr'; return; fi
  if [ "$(wc -c < "$out_f")" -ge 3500 ]; then printf 'output of 3500 bytes or more'; return; fi
  if grep -qF '@' "$out_f"; then printf 'output has an @ (a mention)'; return; fi
  if grep -qF '<!--' "$out_f"; then printf 'output has <!--'; return; fi
  if grep -qE '^\+' "$out_f"; then printf 'output has a line the sweeper strips as trace'; return; fi
  if grep -qE '^::' "$out_f"; then printf 'output has a workflow-command line'; return; fi
}

# Single judge for both the real probe and every mutant.
verdict() {
  local p="$1" rc=0 h="" out_f="$D/out" err_f="$D/err"

  # 1. Structural ordering: set -uo pipefail -> xtrace refusal -> single EXIT trap; no exec/kill.
  local trap_count
  trap_count="$(grep -cE '^[[:space:]]*trap[[:space:]]+' "$p" || true)"
  [ "$trap_count" -eq 1 ] || { printf 'trap count %s (want 1)' "$trap_count"; return; }
  if grep -qE '^[[:space:]]*(exec|kill)[[:space:]]+' "$p"; then
    printf 'forbidden exec/kill statement'; return
  fi
  local ln_set ln_xtrace ln_trap
  ln_set="$(grep -n '^set -uo pipefail$' "$p" | head -n1 | cut -d: -f1)"
  ln_xtrace="$(grep -n '^case "\$-" in$' "$p" | head -n1 | cut -d: -f1)"
  ln_trap="$(grep -n '^trap _on_exit EXIT$' "$p" | head -n1 | cut -d: -f1)"
  if [ -z "$ln_set" ] || [ -z "$ln_xtrace" ] || [ -z "$ln_trap" ] \
    || [ "$ln_xtrace" -le "$ln_set" ] || [ "$ln_trap" -le "$ln_xtrace" ]; then
    printf 'prologue ordering violated'; return
  fi
  # Between set -uo pipefail and xtrace refusal, only comments/blank lines allowed.
  if grep -qEv '^(#.*|[[:space:]]*)$' < <(sed -n "$((ln_set + 1)),$((ln_xtrace - 1))p" "$p"); then
    printf 'code between set -uo pipefail and xtrace refusal'; return
  fi

  # 2. Pre-2027-01-03 exact boundary (2027-01-02 and ISO-8601 2027-01-02T23:59:59Z) -> exit 2 (NOT YET).
  rc=0; run_probe "$p" "2027-01-02" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 2 ] || { printf 'pre-m1 rc %s (want 2)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'pre-m1 %s' "$h"; return; }
  grep -qF 'NOT YET:' "$out_f" || { printf 'pre-m1 missing NOT YET'; return; }

  rc=0; run_probe "$p" "2027-01-02T23:59:59Z" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 2 ] || { printf 'pre-m1-iso rc %s (want 2)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'pre-m1-iso %s' "$h"; return; }

  # 3. Milestone 1 (2027-01-03 and ISO-8601 2027-01-03T00:00:00Z) -> exit 5 (ACTION REQUIRED).
  rc=0; run_probe "$p" "2027-01-03" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'm1 rc %s (want 5)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'm1 %s' "$h"; return; }
  grep -qF 'ACTION REQUIRED:' "$out_f" || { printf 'm1 missing ACTION REQUIRED'; return; }
  grep -qF '2027-01-03' "$out_f" || { printf 'm1 missing 2027-01-03'; return; }
  grep -qF 'follow-through' "$out_f" || { printf 'm1 missing label-removal note'; return; }

  rc=0; run_probe "$p" "2027-01-03T00:00:00Z" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'm1-iso rc %s (want 5)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'm1-iso %s' "$h"; return; }

  # 4. Milestone 1 upper bound (2027-01-09) -> exit 5 (still Milestone 1, not Milestone 2).
  rc=0; run_probe "$p" "2027-01-09" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'm1-end rc %s (want 5)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'm1-end %s' "$h"; return; }
  grep -qF 'Milestone 1' "$out_f" || { printf 'm1-end missing Milestone 1'; return; }

  # 5. Milestone 2 (2027-01-10) -> exit 5 (ACTION REQUIRED, standalone DPA live public read-back).
  rc=0; run_probe "$p" "2027-01-10" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 5 ] || { printf 'm2 rc %s (want 5)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'm2 %s' "$h"; return; }
  grep -qF 'ACTION REQUIRED:' "$out_f" || { printf 'm2 missing ACTION REQUIRED'; return; }
  grep -qF 'transition review Milestone 2' "$out_f" || { printf 'm2 missing Milestone 2'; return; }
  grep -qF '2027-01-10' "$out_f" || { printf 'm2 missing 2027-01-10'; return; }
  grep -qF 'follow-through' "$out_f" || { printf 'm2 missing label-removal note'; return; }

  # 6. Malformed clock override (incl. invalid ISO hour T25:00:00Z) -> exit 3 (CANNOT ESTABLISH).
  rc=0; run_probe "$p" "not-a-date" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 3 ] || { printf 'bad-date rc %s (want 3)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'bad-date %s' "$h"; return; }
  grep -qF 'CANNOT ESTABLISH:' "$out_f" || { printf 'bad-date missing CANNOT ESTABLISH'; return; }

  rc=0; run_probe "$p" "2027-02-31" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 3 ] || { printf 'impossible-date rc %s (want 3)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'impossible-date %s' "$h"; return; }

  rc=0; run_probe "$p" "2027-01-03T25:00:00Z" "$out_f" "$err_f" || rc=$?
  [ "$rc" -eq 3 ] || { printf 'impossible-iso-time rc %s (want 3)' "$rc"; return; }
  h="$(check_public_hygiene "$out_f" "$err_f")"; [ -z "$h" ] || { printf 'impossible-iso-time %s' "$h"; return; }

  # 7. Xtrace refusal -> exit 78 without printing ACTION REQUIRED.
  rc=0
  env -i PATH="$LAUNCH_PATH" OPENROUTER_DPA_NOW_UTC=2027-01-10 \
    timeout -k 2 10 "$BASH" -x "$p" >"$out_f" 2>"$err_f" </dev/null || rc=$?
  [ "$rc" -eq 78 ] || { printf 'xtrace rc %s (want 78)' "$rc"; return; }
  if grep -qF 'ACTION REQUIRED' "$out_f" || grep -qF 'ACTION REQUIRED' "$err_f"; then
    printf 'prints ACTION REQUIRED under xtrace'; return
  fi

  # 8. SIGPIPE-ignored subshell -> exit 5 cleanly.
  rc=0
  ( trap '' PIPE; run_probe "$p" "2027-01-10" "$out_f" "$err_f" ) || rc=$?
  [ "$rc" -eq 5 ] || { printf 'sigpipe rc %s (want 5)' "$rc"; return; }

  # 9. Unset override runs real system clock and never exits 0 or 1.
  rc=0; run_probe "$p" "__UNSET__" "$out_f" "$err_f" || rc=$?
  case "$rc" in
    2|5) ;;
    *) printf 'live-clock rc %s (want 2 or 5)' "$rc"; return ;;
  esac
}

# Instrument self-test (ADR-193), reported with printf + exit rather than through ok()/bad().
ok 'self-test' >/dev/null; bad 'self-test' >/dev/null
if [ "$pass" -ne 1 ] || [ "$fail" -ne 1 ]; then
  printf '[FATAL] helper self-test: pass %s fail %s (want 1 1)\n' "$pass" "$fail" >&2; exit 1
fi
pass=0; fail=0

printf '#!/usr/bin/env bash\nexit 0\n' > "$D/neg.sh"; chmod +x "$D/neg.sh"
if [ "$(verdict "$D/neg.sh")" != 'trap count 0 (want 1)' ]; then
  printf '[FATAL] self-test: verdict did not reject bare exit-0 script\n' >&2; exit 1
fi

if [ ! -f "$PROBE" ]; then
  printf '[FATAL] probe missing: %s\n' "$PROBE" >&2; exit 1
fi
if [ ! -x "$PROBE" ]; then
  printf '[FATAL] probe not executable: %s\n' "$PROBE" >&2; exit 1
fi

v="$(verdict "$PROBE")"
if [ -z "$v" ]; then ok 'probe: all branches, never 0/1, xtrace 78, EXIT trap, SIGPIPE-safe, public hygiene'; else bad "probe: $v"; fi

# Verify EXIT trap remaps unexpected exit 0 and exit 1 directly to exit 3.
for bad_rc in 0 1; do
  mp="$D/trap-remap-${bad_rc}.sh"
  sed -E "s/^exit 5$/exit ${bad_rc}/" "$PROBE" > "$mp"; chmod +x "$mp"
  rc=0; run_probe "$mp" "2027-01-10" "$D/tr-out" "$D/tr-err" || rc=$?
  if [ "$rc" -eq 3 ] && grep -qF "CANNOT ESTABLISH: unexpected exit status ${bad_rc}" "$D/tr-out"; then
    ok "EXIT trap remaps stray exit ${bad_rc} -> exit 3 (never ${bad_rc})"
  else
    bad "EXIT trap remap for ${bad_rc}: got rc=${rc} out=$(cat "$D/tr-out")"
  fi
done

mutate() { # name sed-expression expected-clause
  local mp="$D/$1.sh" got
  sed -E "$2" "$PROBE" > "$mp"; chmod +x "$mp"
  if cmp -s "$PROBE" "$mp"; then bad "mutant $1 did not land"; return; fi
  got="$(verdict "$mp")"
  if [ "$got" = "$3" ]; then ok "mutant $1 is killed ($got)"; else bad "mutant $1: got '$got', want '$3'"; fi
}

mutate exit0_m2       's/^exit 5$/exit 0/'                                            'm2 rc 3 (want 5)'
mutate exit1_pre      's/^  exit 2$/  exit 1/'                                        'pre-m1 rc 3 (want 2)'
mutate notrap         '/^trap _on_exit EXIT$/d'                                       'trap count 0 (want 1)'
mutate noxtrace       '/^\s*\*x\*\)/d'                                                'xtrace rc 5 (want 78)'
mutate bad_order      's/^set -uo pipefail$/set -uo pipefail\n: stray/'               'code between set -uo pipefail and xtrace refusal'
mutate exec_call      's/^  exit 2$/  exec true/'                                     'forbidden exec/kill statement'
mutate stderr_m2      's/^(exit 5)$/printf "err\\n" >\&2\n\1/'                        'm2 writes to stderr'
mutate mention_m1     's/Milestone 1 \(<=/Milestone 1 @owner (<=/'                    'm1 output has an @ (a mention)'
mutate comment_m2     's/^(exit 5)$/printf "<!--\\n"\n\1/'                            'm2 output has <!--'
mutate plusline_m2    's/^(exit 5)$/printf "+trace\\n"\n\1/'                          'm2 output has a line the sweeper strips as trace'
mutate wfcmd_m2       's/^(exit 5)$/printf "::notice::x\\n"\n\1/'                     'm2 output has a workflow-command line'
mutate missing_m1     's/MILESTONE_1_DATE="2027-01-03"/MILESTONE_1_DATE="2027-01-02"/' 'pre-m1 rc 5 (want 2)'
mutate missing_m2     's/MILESTONE_2_DATE="2027-01-10"/MILESTONE_2_DATE="2027-01-19"/' 'm2 missing Milestone 2'
mutate badclock_pass  's/^  exit 3$/  exit 2/'                                        'bad-date rc 2 (want 3)'

# Subshell self-test: mutate() must report both wrong-reason kill and survivor as exact [FAIL] lines.
st1="$(mutate selftest 's/^exit 5$/exit 0/' 'm2 writes to stderr')"
st2="$(mutate survivor 's/^(# Convention:.*)$/\1 x/' 'm2 rc 3 (want 5)')"
if [ "$st1" != "[FAIL] mutant selftest: got 'm2 rc 3 (want 5)', want 'm2 writes to stderr'" ] \
  || [ "$st2" != "[FAIL] mutant survivor: got '', want 'm2 rc 3 (want 5)'" ]; then
  printf '[FATAL] self-test: mutate() did not report wrong-reason kill and survivor as failures\n' >&2; exit 1
fi

WANT_ASSERTIONS=17
if [ "$((pass + fail))" -ne "$WANT_ASSERTIONS" ]; then
  printf '[FATAL] assertion count: %s ran, want %s\n' "$((pass + fail))" "$WANT_ASSERTIONS" >&2; exit 1
fi

printf '\nopenrouter-dpa-transition-14416.test.sh: %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
