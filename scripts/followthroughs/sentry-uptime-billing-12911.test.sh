#!/usr/bin/env bash
# Companion suite for scripts/followthroughs/sentry-uptime-billing-12911.sh (tracker #12911).
#
# Registered EXPLICITLY in scripts/test-all.sh: scripts/followthroughs/ matches no SUITE_GLOBS
# entry, so an unregistered .test.sh gates nothing.
#
# WHAT THIS PINS. The probe's exit 0 makes the sweeper close #12911, so the load-bearing property
# is: exit 0 only when one valid billing read shows a period starting on or after 2026-12-16 with
# uptime usage 1 and a derived figure of 50.06, AND exactly one Sentry Team ledger row on
# origin/main reads 50.06. Every failed or partial read exits non-zero. The verdict table and the
# Guard 1 mutation matrix live in
# knowledge-base/project/plans/archive/20261201-222654-2026-12-01-chore-sentry-billing-reread-followthrough-12911-plan.md.
#
# HOW IT RUNS THE PROBE. The way scripts/sweep-followthroughs.sh does: direct exec (shebang and
# exec bit exercised) under `env -i` with only PATH, HOME and the declared secret. The probe is a
# COPY inside a fixture repo, because it derives its repo root from its own path and reads the
# ledger with `git show origin/main:...`. curl is a strict-argv PATH shim: it exits 64 and logs a
# refusal on any argv other than the planned one, and records argv and stdin per call.
#
# Every exit-3 row also asserts its cause line, because 3 is the probe's default and an exit code
# alone would stay green with the check deleted. Every case checks that a canary placed in
# unvalidated response fields never reaches stdout or stderr (the sweeper posts both publicly).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SUT="$HERE/sentry-uptime-billing-12911.sh"

[[ -f "$SUT" ]] || { echo "FATAL: SUT not found at $SUT" >&2; exit 1; }
[[ -x "$SUT" ]] || { echo "FATAL: SUT not executable at $SUT" >&2; exit 1; }

# shellcheck source=../../plugins/soleur/test/lib/git-fixture-env.sh
source "${ROOT}/plugins/soleur/test/lib/git-fixture-env.sh" \
  || { echo "FATAL: cannot source git-fixture-env.sh" >&2; exit 2; }

fails=0; total=0
pass() { total=$((total + 1)); printf '  PASS: %s\n' "$1"; }
fail() { total=$((total + 1)); printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }

# Instrument self-test: both counters must move before any verdict is trusted.
_p0=$total; pass "instrument" >/dev/null; _f0=$fails
fail "instrument" 2>/dev/null
if [[ $total -ne $((_p0 + 2)) || $fails -ne $((_f0 + 1)) ]]; then
  printf 'FATAL: instrument self-test -- pass()/fail() did not both move counters\n' >&2; exit 1
fi
total=$_p0; fails=$_f0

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

WORK="$(mktemp -d -t ft12911.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK" 2>/dev/null' EXIT
git_fixture_env "$WORK" || { printf 'FATAL: git_fixture_env refused %s\n' "$WORK" >&2; exit 2; }

TOKEN="ft12911-synthetic-token"
CANARY="CANARY-ft12911-q7Zx"
PROBE_REL="scripts/followthroughs/sentry-uptime-billing-12911.sh"

# --- the fixture repos -----------------------------------------------------------------------
# new_repo <name> <mode>: builds $WORK/<name> with the probe copy and a ledger, and points
# refs/remotes/origin/main at HEAD with update-ref (no remote). It prints nothing: callers bind
# $WORK/<name>, a root the fixture scanners can resolve.
# Modes: an Amount (e.g. 50.06), norow, two, trunc, nofile, noref.
# The Notes cell carries `50.06` in prose and an escaped pipe on every row, as the real row does,
# so an Amount read as a substring of the line would be caught. Every ledger also carries a
# `>`-quoted and an indented copy of the row head with the Amount 50.06, so a match that is not
# anchored at the start of the line counts three rows and every ledger case exits 3.
ledger_row() { # ledger_row <amount>
  printf '| Sentry Team | Sentry | observability | %s | active | 2026-12-16 | Team plan; the 2026-11-18 cut projects 50.06 \\| cap 75 (#12911). |\n' "$1"
}
new_repo() {
  local d="$WORK/$1"; assert_fixture_dir "$d"
  local mode="$2"
  mkdir -p "$d/scripts/followthroughs" "$d/knowledge-base/operations" "$d/home"
  cp "$SUT" "$d/$PROBE_REL"
  chmod 755 "$d/$PROBE_REL"
  if [[ "$mode" != "nofile" ]]; then
    {
      printf -- '---\nlast_updated: 2026-11-30\n---\n\n# Expenses\n\n## Recurring\n\n'
      printf '| Service | Provider | Category | Amount | Status | Renewal Date | Notes |\n'
      printf '|---------|----------|----------|--------|--------|--------------|-------|\n'
      printf '| Sentry Errors | Sentry | observability | 50.06 | active | - | decoy row, different Service |\n'
      printf '> | Sentry Team | Sentry | observability | 50.06 | quoted decoy |\n'
      printf '  | Sentry Team | Sentry | observability | 50.06 | indented decoy |\n'
      case "$mode" in
        norow) : ;;
        two) ledger_row 50.06; ledger_row 54.06 ;;
        trunc) printf '| Sentry Team | Sentry | observability | 50.06\n' ;;
        *) ledger_row "$mode" ;;
      esac
    } > "$d/knowledge-base/operations/expenses.md"
  else
    printf 'placeholder\n' > "$d/knowledge-base/operations/README.md"
  fi
  git -C "$d" init -q \
    && git -C "$d" add -A \
    && git -C "$d" commit -q -m "fixture tree" \
    || { printf 'FATAL: fixture repo %s could not be built\n' "$d" >&2; exit 2; }
  if [[ "$mode" != "noref" ]]; then
    git -C "$d" update-ref refs/remotes/origin/main HEAD \
      || { printf 'FATAL: update-ref failed in %s\n' "$d" >&2; exit 2; }
  fi
}

# advance_head <name> <amount>: commits a ledger with <amount> ON TOP of origin/main, so HEAD and the
# working tree read <amount> while origin/main keeps the amount new_repo wrote (ruling D5).
advance_head() {
  local d="$WORK/$1"; assert_fixture_dir "$d"
  local f="$d/knowledge-base/operations/expenses.md" tmpf
  tmpf="$(mktemp)" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }
  sed "s/^| Sentry Team | Sentry | observability | [0-9.]* |/| Sentry Team | Sentry | observability | $2 |/" "$f" > "$tmpf" && mv "$tmpf" "$f" \
    && git -C "$d" commit -q -am "advance HEAD past origin/main" \
    || { printf 'FATAL: advance_head failed in %s\n' "$d" >&2; exit 2; }
  [[ "$(git -C "$d" rev-parse HEAD)" != "$(git -C "$d" rev-parse refs/remotes/origin/main)" ]] \
    || { printf 'FATAL: advance_head left HEAD at origin/main in %s\n' "$d" >&2; exit 2; }
}

R_5006="$WORK/r5006"; new_repo r5006 50.06
R_5406="$WORK/r5406"; new_repo r5406 54.06
R_501="$WORK/r501";   new_repo r501 50.1
R_NOROW="$WORK/rnorow"; new_repo rnorow norow
R_TWO="$WORK/rtwo";   new_repo rtwo two
R_NOFILE="$WORK/rnofile"; new_repo rnofile nofile
R_NOREF="$WORK/rnoref"; new_repo rnoref noref
# origin/main 54.06, HEAD and working tree 50.06 (an unmerged ledger edit): must NOT pass.
R_DIVA="$WORK/rdiva"; new_repo rdiva 54.06; advance_head rdiva 50.06
# origin/main 50.06, HEAD and working tree 54.06: must PASS.
R_DIVB="$WORK/rdivb"; new_repo rdivb 50.06; advance_head rdivb 54.06
# No origin/main, but a BRANCH named refs/remotes/origin/main at a 50.06 commit: must not be read.
# A branch, not a tag: rev-parse's fallback resolves either, and a tag-writing command here would
# be an undeclared tag author in the battery closure (scripts/battery-tag-authorship.test.sh).
R_SHADOW="$WORK/rshadow"; new_repo rshadow 50.06
git -C "$R_SHADOW" update-ref -d refs/remotes/origin/main \
  && git -C "$R_SHADOW" update-ref refs/heads/refs/remotes/origin/main HEAD \
  || { printf 'FATAL: shadow branch failed\n' >&2; exit 2; }
# origin/main points at the TREE of a 50.06 commit, not a commit: must not be read.
R_TREE="$WORK/rtree"; new_repo rtree 50.06
git -C "$R_TREE" update-ref refs/remotes/origin/main "$(git -C "$R_TREE" rev-parse 'HEAD^{tree}')" \
  || { printf 'FATAL: tree ref failed\n' >&2; exit 2; }
R_TRUNC="$WORK/rtrunc"; new_repo rtrunc trunc
for r in "$R_5006" "$R_5406" "$R_501" "$R_NOROW" "$R_TWO" "$R_NOFILE" "$R_NOREF" "$R_DIVA" "$R_DIVB" "$R_SHADOW" "$R_TREE" "$R_TRUNC"; do
  [[ -x "$r/$PROBE_REL" ]] || { printf 'FATAL: probe copy not executable in %s\n' "$r" >&2; exit 2; }
done

# --- the curl shim ---------------------------------------------------------------------------
# Strict argv: exactly the planned 15 arguments, `-o` taking any absolute path. Anything else is
# logged to `refused` and exits 64. Per case it serves case.body to the -o file (when present),
# prints case.code as the -w output and exits case.rc.
STUB="$WORK/bin"; assert_fixture_dir "$STUB"
mkdir -p "$STUB"
cat > "$STUB/curl" <<'SHIM'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")" && pwd)"
n=0; [[ -s "$d/calls" ]] && n="$(cat "$d/calls")"
n=$((n + 1)); printf '%s\n' "$n" > "$d/calls"
printf '%s\0' "$@" > "$d/argv.$n"
cat > "$d/stdin.$n"
want=(--disable --noproxy '*' -sS --max-time 30 --max-filesize 1048576 -o __OUT__ -w '%{http_code}' --config - 'https://jikigai-eu.sentry.io/api/0/customers/jikigai-eu/')
args=("$@"); out=""
if [[ ${#args[@]} -ne ${#want[@]} ]]; then
  printf 'argc %s, want %s\n' "${#args[@]}" "${#want[@]}" >> "$d/refused"; exit 64
fi
for i in "${!want[@]}"; do
  if [[ "${want[$i]}" == "__OUT__" ]]; then
    case "${args[$i]}" in /*) out="${args[$i]}" ;; *) printf 'arg %s not absolute\n' "$i" >> "$d/refused"; exit 64 ;; esac
  elif [[ "${args[$i]}" != "${want[$i]}" ]]; then
    printf 'arg %s mismatch\n' "$i" >> "$d/refused"; exit 64
  fi
done
[[ -f "$d/case.body" ]] && cp "$d/case.body" "$out"
printf '%s' "$(cat "$d/case.code")"
exit "$(cat "$d/case.rc")"
SHIM
chmod 755 "$STUB/curl"

# mkbody [key=rawjson ...]: the measured wire shape, values inserted RAW so a case can pass null,
# a string, a float. reserved defaults to the JSON float 1.0, as Sentry sends it.
mkbody() {
  local start='"2026-12-17"' end='"2027-01-16"' renew='"2027-01-17"' name="\"$CANARY\""
  local up_usage=1 up_res=1.0 up_res_key=reserved up_odq=0
  local seats_key=monitorSeats seats_usage=28 seats_res=1.0 extra=''
  local kv
  for kv in "$@"; do local "${kv%%=*}"="${kv#*=}"; done
  printf '{"id":"jikigai-eu","name":%s,"billingPeriodStart":%s,"billingPeriodEnd":%s,"renewalDate":%s,"contractPeriodStart":null,%s"categories":{"uptime":{"%s":%s,"prepaid":1.0,"usage":%s,"onDemandQuantity":%s,"onDemandSpendUsed":0},"%s":{"reserved":%s,"usage":%s,"onDemandQuantity":27,"onDemandSpendUsed":2106}}}' \
    "$name" "$start" "$end" "$renew" "$extra" "$up_res_key" "$up_res" "$up_usage" "$up_odq" "$seats_key" "$seats_res" "$seats_usage"
}

# set_case <code> <rc> [body-json|-]: resets the shim's per-case state. `-` means no body file.
set_case() {
  local d="$STUB"; assert_fixture_dir "$d"
  rm -f "$d"/calls "$d"/argv.* "$d"/stdin.* "$d"/refused "$d"/case.body
  printf '%s' "$1" > "$d/case.code"
  printf '%s' "$2" > "$d/case.rc"
  if [[ "${3--}" != "-" ]]; then printf '%s' "$3" > "$d/case.body"; fi
}

# run_probe <repo> [token|__UNSET__] [xtrace]: leaves RC and OUT (stdout+stderr). NOT a command
# substitution around the helper, so RC and OUT reach the assertions.
RC=0; OUT=""
run_probe() {
  local d="$1"; assert_fixture_dir "$d"
  local tok="${2-$TOKEN}" mode="${3:-}"
  local -a envv=(PATH="$STUB:/usr/bin:/bin" HOME="$d/home")
  [[ "$tok" == "__UNSET__" ]] || envv+=(SENTRY_ACTIONS_RO_TOKEN="$tok")
  RC=0
  if [[ "$mode" == "xtrace" ]]; then
    OUT="$(cd "$d" && env -i "${envv[@]}" /bin/bash -x "$d/$PROBE_REL" 2>&1)" || RC=$?
  elif [[ "$mode" == "relative" ]]; then
    # The sweeper's launcher form: cwd at the repo root, the probe path relative.
    OUT="$(cd "$d" && env -i "${envv[@]}" "$PROBE_REL" 2>&1)" || RC=$?
  else
    OUT="$(cd "$d" && env -i "${envv[@]}" "$d/$PROBE_REL" 2>&1)" || RC=$?
  fi
}

want_out() { if printf '%s' "$OUT" | grep -cF >/dev/null -- "$2"; then pass "$1"; else fail "$1: output lacks '$2'"; printf '%s\n' "$OUT" | sed 's/^/      | /' >&2; fi; }
deny_out() { if printf '%s' "$OUT" | grep -cF >/dev/null -- "$2"; then fail "$1: output carries '$2'"; else pass "$1"; fi; }
first_line_is() { if [[ "$(printf '%s\n' "$OUT" | head -1)" == "$2" ]]; then pass "$1"; else fail "$1: first line is '$(printf '%s\n' "$OUT" | head -1)'"; fi; }

# Matcher self-test: each verdict-owning helper must accept its positive AND reject its negative,
# checked per call and reported with printf + exit, never through the helpers under test.
_matcher_ok() { # _matcher_ok <want-fail-delta> <helper> <needle>
  local f0=$fails; "$2" "self-test" "$3" >/dev/null 2>&1
  [[ $(( fails - f0 )) -eq "$1" ]] || { printf 'FATAL: matcher self-test -- %s %q moved fails by %d, want %d\n' "$2" "$3" "$(( fails - f0 ))" "$1" >&2; exit 1; }
}
_m_t=$total; _m_f=$fails; OUT=$'alpha line\nbeta'
_matcher_ok 0 want_out "alpha"; _matcher_ok 1 want_out "gamma"
_matcher_ok 0 deny_out "gamma"; _matcher_ok 1 deny_out "alpha"
_matcher_ok 0 first_line_is "alpha line"; _matcher_ok 1 first_line_is "beta"
total=$_m_t; fails=$_m_f; OUT=""

SUMMARY_RE='^SENTRY_UPTIME_BILLING period_start=([0-9]{4}-[0-9]{2}-[0-9]{2}|\?) period_end=([0-9]{4}-[0-9]{2}-[0-9]{2}|\?) renewal=([0-9]{4}-[0-9]{2}-[0-9]{2}|\?) uptime_usage=([0-9]+|\?) uptime_reserved=([0-9]+|\?) uptime_on_demand_qty=([0-9]+|\?) cron_seats_usage=([0-9]+|\?) cron_seats_reserved=([0-9]+|\?) ledger_amount=([0-9]+\.[0-9]{2}|\?) derived_amount=([0-9]+\.[0-9]{2}|\?) verdict=(PASS|FAIL|NOT YET|CANNOT ESTABLISH|ACTION REQUIRED)$'

# check <label> <want-rc> <want-verdict>: the five assertions every summarised case carries --
# exit code; the last line is the strict summary with that verdict (no decimal counts); no
# canary; no token; no shim refusal.
check() {
  local label="$1" want_rc="$2" want_v="$3" last
  if [[ "$RC" == "$want_rc" ]]; then pass "$label: rc=$RC"; else fail "$label: want rc=$want_rc, got rc=$RC"; printf '%s\n' "$OUT" | sed 's/^/      | /' >&2; fi
  last="$(printf '%s\n' "$OUT" | tail -1)"
  if [[ "$last" =~ $SUMMARY_RE ]] && [[ "${BASH_REMATCH[11]}" == "$want_v" ]]; then
    pass "$label: last line is the summary, verdict=$want_v"
  else
    fail "$label: last line is not the strict summary with verdict=$want_v: '$last'"
  fi
  if printf '%s' "$OUT" | grep -cF >/dev/null -- "$CANARY"; then fail "$label: canary reached the output"; else pass "$label: no canary"; fi
  if printf '%s' "$OUT" | grep -cF >/dev/null -- "$TOKEN"; then fail "$label: token reached the output"; else pass "$label: no token"; fi
  if [[ -s "$STUB/refused" ]]; then fail "$label: curl shim refused argv: $(cat "$STUB/refused")"; else pass "$label: curl argv accepted"; fi
}
no_curl_call() { if [[ -e "$STUB/calls" ]]; then fail "$1: curl was called"; else pass "$1: curl not called"; fi; }

# check() self-test: its rc arm is the only guard on a wrong exit 0, so each arm must be able to
# fail. Reported with printf + exit, never through the helpers under test.
_check_ok() { # _check_ok <want-fail-delta> <want-rc> <want-verdict> <what>
  local f0=$fails; check "self-test" "$2" "$3" >/dev/null 2>&1
  [[ $(( fails - f0 )) -eq "$1" ]] || { printf 'FATAL: check() self-test (%s) moved fails by %d, want %d\n' "$4" "$(( fails - f0 ))" "$1" >&2; exit 1; }
}
_c_t=$total; _c_f=$fails; rm -f "$STUB/refused"
_c_sum='SENTRY_UPTIME_BILLING period_start=2026-12-17 period_end=? renewal=? uptime_usage=1 uptime_reserved=1 uptime_on_demand_qty=0 cron_seats_usage=28 cron_seats_reserved=1 ledger_amount=54.06 derived_amount=50.06 verdict=ACTION REQUIRED'
RC=5; OUT="$_c_sum"
_check_ok 0 5 "ACTION REQUIRED" "clean"; _check_ok 2 0 "PASS" "rc and verdict"
OUT="$CANARY"$'\n'"$_c_sum"; _check_ok 1 5 "ACTION REQUIRED" "canary"
OUT="$TOKEN"$'\n'"$_c_sum"; _check_ok 1 5 "ACTION REQUIRED" "token"
OUT="$_c_sum"; printf 'x\n' > "$STUB/refused"; _check_ok 1 5 "ACTION REQUIRED" "shim refusal"
rm -f "$STUB/refused"; total=$_c_t; fails=$_c_f; RC=0; OUT=""

MSG_A_START='Billing confirmed: Sentry uptime usage is 1 for the period starting'
PASS_BODY="$(mkbody)"

echo "== PASS and the period gate"
set_case 200 0 "$PASS_BODY"; run_probe "$R_5006"
check "T1 defaults" 0 "PASS"
want_out "T1 reserved float prints as a whole number" "uptime_reserved=1 "
deny_out "T1 no decimal count" "uptime_reserved=1.0"
want_out "T1 ledger amount" "ledger_amount=50.06 "
want_out "T1 derived amount" "derived_amount=50.06 "
want_out "T1 cron seats reserved" "cron_seats_reserved=1 "

set_case 200 0 "$(mkbody start='"2026-12-16"')"; run_probe "$R_5006"
check "T2 boundary period start 2026-12-16" 0 "PASS"

set_case 200 0 "$(mkbody start='"2026-12-15"')"; run_probe "$R_5006"
check "T3 period start 2026-12-15" 2 "NOT YET"
want_out "T3 names the gate" "predates 2026-12-16"

set_case 200 0 "$(mkbody start='"2026-11-17"' end='"2026-12-16"' renew='"2026-12-17"' up_usage=5 up_odq=4)"; run_probe "$R_5406"
check "T4 live-today shape" 2 "NOT YET"
want_out "T4 usage" "uptime_usage=5 "
want_out "T4 derived pins the uptime term" "derived_amount=54.06 "
want_out "T4 period start" "period_start=2026-11-17 "

set_case 200 0 "$(mkbody start='"2026-11-17"' renew="\"$CANARY\"")"; run_probe "$R_5406"
check "T44 NOT YET with an unreadable renewalDate" 2 "NOT YET"
want_out "T44 no date in the renewal clause" "starts on its renewal date."
deny_out "T44 no (?)" "(?)"

echo "== FAIL (usage above 1)"
set_case 200 0 "$(mkbody up_usage=2)"; run_probe "$R_5006"
check "T5 usage 2, ledger 50.06" 1 "FAIL"
want_out "T5 names condition (1)" "condition (1) unmet"
want_out "T5 accrual remedy" "FAIL: usage accrues over the whole period"
deny_out "T5 does not name condition (2)" "condition (2)"

set_case 200 0 "$(mkbody up_usage=5)"; run_probe "$R_5406"
check "T6 usage 5, ledger 54.06" 1 "FAIL"
want_out "T6 names condition (1)" "condition (1) unmet"
want_out "T6 names condition (2)" "condition (2) unmet"
want_out "T6 accrual remedy" "FAIL: usage accrues over the whole period"

echo "== ACTION REQUIRED (exit 5)"
set_case 200 0 "$PASS_BODY"; run_probe "$R_5406"
check "T7 usage 1, ledger 54.06" 5 "ACTION REQUIRED"
first_line_is "T7 message A first line" "$MSG_A_START 2026-12-17. One ledger edit is owed."
want_out "T7 Amount edit" "54.06 → 50.06"
want_out "T7 Renewal Date edit" "3. Renewal Date cell → 2027-01-16 (the billing period end"
want_out "T7 last_updated bump" "5. Bump the file front matter last_updated:"
want_out "T7 last step numbered 6" "6. Land it as a PR to main"
want_out "T7 note text" "(#12911):** Amount 54.06 → 50.06, read live (GET /customers/jikigai-eu/, period 2026-12-17 to 2027-01-16): uptime usage 1 (reserved 1), cron seats usage 28 (reserved 1)."
if (( ${#OUT} < 3500 )); then pass "T7 output under 3,500 bytes (${#OUT})"; else fail "T7 output is ${#OUT} bytes"; fi

set_case 200 0 "$(mkbody seats_usage=32)"; run_probe "$R_5406"
check "T8 usage 1, ledger 54.06, cron seats 32" 5 "ACTION REQUIRED"
first_line_is "T8 message B first line" "Do NOT edit the ledger to 50.06: the figure derived from the live counts is 53.18."
deny_out "T8 no 50.06 edit printed" "→ 50.06"
want_out "T8 names the stale ledger" "The ledger Amount (54.06) also differs from that figure."

set_case 200 0 "$(mkbody seats_usage=32)"; run_probe "$R_5006"
check "T27 ledger 50.06 but derived 53.18" 5 "ACTION REQUIRED"
first_line_is "T27 message B, ledger already 50.06" "The ledger on origin/main reads 50.06, but the figure derived from the live counts is 53.18: restate both the ledger Amount and this probe's close figure."
deny_out "T27 no do-not-edit line" "Do NOT edit"

set_case 200 0 "$(mkbody seats_usage=0)"; run_probe "$R_5006"
check "T35 cron seats 0 clamps to derived 29.00" 5 "ACTION REQUIRED"
first_line_is "T35 message B" "The ledger on origin/main reads 50.06, but the figure derived from the live counts is 29.00: restate both the ledger Amount and this probe's close figure."

# Only the period END is unreadable (renewalDate stays valid): the Renewal Date step keys on it.
set_case 200 0 "$(mkbody end="\"$CANARY\"")"; run_probe "$R_5406"
check "T36 message A with a canary billingPeriodEnd" 5 "ACTION REQUIRED"
first_line_is "T36 message A" "$MSG_A_START 2026-12-17. One ledger edit is owed."
deny_out "T36 drops the Renewal Date step" "Renewal Date"
want_out "T36 period end prints ?" "period_end=? "
want_out "T36 steps stay contiguous" "3. Append to the end of the Notes cell"
want_out "T36 steps stay contiguous after the note" "4. Bump the file front matter"
want_out "T36 note names only the period start" "(GET /customers/jikigai-eu/, period 2026-12-17): "

set_case 200 0 "$(mkbody seats_res=0)"; run_probe "$R_5006"
check "T37 cron seats reserved 0 feeds the derived figure" 5 "ACTION REQUIRED"
want_out "T37 derived counts every seat over reserved" "derived_amount=50.84 "

echo "== CANNOT ESTABLISH (exit 3): the response"
set_case 200 0 "$(mkbody up_usage=0)"; run_probe "$R_5006"
check "T9 usage 0" 3 "CANNOT ESTABLISH"
want_out "T9 the V6 message" "the app uptime monitor is not billed"
want_out "T9 the uptime term clamps at 0" "derived_amount=50.06 "

for v in '"1"' 1.5 "\"$CANARY\"" -1 1e300 10000000000; do
  set_case 200 0 "$(mkbody up_usage="$v")"; run_probe "$R_5006"
  check "T10/T32 uptime usage $v" 3 "CANNOT ESTABLISH"
  want_out "T10/T32 uptime usage $v: cause" "categories.uptime.usage is missing or not a non-negative whole number"
done

for v in null '"2026-12-17T00:00:00Z"' "\"$CANARY\"" '"2026-12-17\nX"'; do
  set_case 200 0 "$(mkbody start="$v")"; run_probe "$R_5006"
  check "T11 billingPeriodStart $v" 3 "CANNOT ESTABLISH"
  want_out "T11 billingPeriodStart $v: cause" "billingPeriodStart is missing or not YYYY-MM-DD"
done

for c in 401 403; do
  set_case "$c" 0 "$PASS_BODY"; run_probe "$R_5006"
  check "T12/T29 HTTP $c" 3 "CANNOT ESTABLISH"
  want_out "T12/T29 HTTP $c names the token" "HTTP $c from the Sentry billing endpoint: SENTRY_ACTIONS_RO_TOKEN lacks org:read or was revoked"
done

set_case 500 0 "$PASS_BODY"; run_probe "$R_5006"
check "T13/T29 HTTP 500 with a PASS body" 3 "CANNOT ESTABLISH"
want_out "T13/T29 HTTP 500 cause" "HTTP 500 from the Sentry billing endpoint"

set_case 206 0 "$PASS_BODY"; run_probe "$R_5006"
check "T38 HTTP 206 with a PASS body" 3 "CANNOT ESTABLISH"
want_out "T38 HTTP 206 cause" "HTTP 206 from the Sentry billing endpoint"

set_case 000 28 -; run_probe "$R_5006"
check "T13 curl rc 28, no body" 3 "CANNOT ESTABLISH"
want_out "T13 curl rc 28 cause" "curl exited 28 reading the Sentry billing endpoint"

set_case 200 28 "$PASS_BODY"; run_probe "$R_5006"
check "T29 curl rc 28 with -w 200 and a PASS body" 3 "CANNOT ESTABLISH"
want_out "T29 curl rc 28 cause" "curl exited 28 reading the Sentry billing endpoint"

set_case 200 63 "${PASS_BODY:0:120}"; run_probe "$R_5006"
check "T30 curl rc 63 with -w 200 and a truncated body" 3 "CANNOT ESTABLISH"
want_out "T30 curl rc 63 cause" "curl exited 63 reading the Sentry billing endpoint"

for b in 'not json' '[1]' '{}{}'; do
  set_case 200 0 "$b"; run_probe "$R_5006"
  check "T13/T31 body $b" 3 "CANNOT ESTABLISH"
  want_out "T13/T31 body $b cause" "the response is not exactly one JSON object"
done

set_case 200 0 "$(mkbody seats_key=renamedSeats)"; run_probe "$R_5006"
check "T28 monitorSeats absent" 3 "CANNOT ESTABLISH"
want_out "T28 monitorSeats absent cause" "categories.monitorSeats.usage is missing or not a non-negative whole number"

set_case 200 0 "$(mkbody seats_res="\"$CANARY\"")"; run_probe "$R_5006"
check "T28 monitorSeats.reserved a string" 3 "CANNOT ESTABLISH"
want_out "T28 monitorSeats.reserved cause" "categories.monitorSeats.reserved is missing or not a non-negative whole number"

set_case 200 0 "$(mkbody up_res_key=notReserved)"; run_probe "$R_5006"
check "T28 uptime.reserved absent" 3 "CANNOT ESTABLISH"
want_out "T28 uptime.reserved absent cause" "categories.uptime.reserved is missing or not a non-negative whole number"

set_case 200 0 "$(mkbody up_res="\"$CANARY\"")"; run_probe "$R_5006"
check "T28 uptime.reserved a string" 3 "CANNOT ESTABLISH"
want_out "T28 uptime.reserved string cause" "categories.uptime.reserved is missing or not a non-negative whole number"

set_case 200 0 "$(mkbody seats_usage="\"$CANARY\"")"; run_probe "$R_5006"
check "T32 monitorSeats.usage the canary" 3 "CANNOT ESTABLISH"
want_out "T32 monitorSeats.usage cause" "categories.monitorSeats.usage is missing or not a non-negative whole number"

# The period IS read (2026-11-17, pre-gate) and a later read fails: the failure must still decide.
set_case 200 0 "$(mkbody start='"2026-11-17"')"; run_probe "$R_NOREF"
check "T24 a read failure outranks NOT YET" 3 "CANNOT ESTABLISH"
want_out "T24 the period was read" "period_start=2026-11-17 "
deny_out "T24 not rendered as the period gate" "predates 2026-12-16"

echo "== CANNOT ESTABLISH (exit 3): the token"
set_case 200 0 "$PASS_BODY"; run_probe "$R_5006" ""
check "T14 token empty" 3 "CANNOT ESTABLISH"
want_out "T14 token empty names the token" "SENTRY_ACTIONS_RO_TOKEN is empty or not bearer-shaped"
no_curl_call "T14 token empty"

set_case 200 0 "$PASS_BODY"; run_probe "$R_5006" "$(printf 'ft12911-synthetic-token\nurl = "https://evil.example/"')"
check "T14 token with a newline" 3 "CANNOT ESTABLISH"
want_out "T14 token with a newline names the token" "SENTRY_ACTIONS_RO_TOKEN is empty or not bearer-shaped"
no_curl_call "T14 token with a newline"

echo "== CANNOT ESTABLISH (exit 3): the ledger"
set_case 200 0 "$PASS_BODY"; run_probe "$R_NOREF"
check "T16 no origin/main ref" 3 "CANNOT ESTABLISH"
want_out "T16 cause" "origin/main does not resolve"

set_case 200 0 "$PASS_BODY"; run_probe "$R_NOROW"
check "T17 no Sentry Team row" 3 "CANNOT ESTABLISH"
want_out "T17 no row cause" "0 rows match | Sentry Team | Sentry | observability |"

set_case 200 0 "$PASS_BODY"; run_probe "$R_TWO"
check "T17 two Sentry Team rows" 3 "CANNOT ESTABLISH"
want_out "T17 two rows cause" "2 rows match | Sentry Team | Sentry | observability |"

set_case 200 0 "$PASS_BODY"; run_probe "$R_501"
check "T18 Amount 50.1" 3 "CANNOT ESTABLISH"
want_out "T18 cause" "the Sentry Team Amount cell is not a two-decimal figure"

set_case 200 0 "$PASS_BODY"; run_probe "$R_NOFILE"
check "T33 ledger absent at origin/main" 3 "CANNOT ESTABLISH"
want_out "T33 cause" "knowledge-base/operations/expenses.md is not present at origin/main"

set_case 200 0 "$PASS_BODY"; run_probe "$R_DIVA"
check "T39 HEAD reads 50.06, origin/main 54.06" 5 "ACTION REQUIRED"
want_out "T39 reads origin/main" "54.06 → 50.06"

set_case 200 0 "$PASS_BODY"; run_probe "$R_DIVB"
check "T40 HEAD reads 54.06, origin/main 50.06" 0 "PASS"

set_case 200 0 "$PASS_BODY"; run_probe "$R_SHADOW"
check "T41 only a branch named refs/remotes/origin/main" 3 "CANNOT ESTABLISH"
want_out "T41 cause" "origin/main does not resolve"

set_case 200 0 "$PASS_BODY"; run_probe "$R_TREE"
check "T45 origin/main points at a tree" 3 "CANNOT ESTABLISH"
want_out "T45 cause" "knowledge-base/operations/expenses.md is not present at origin/main"

set_case 200 0 "$PASS_BODY"; run_probe "$R_TRUNC"
check "T46 row cut off after the Amount" 3 "CANNOT ESTABLISH"
want_out "T46 cause" "the Sentry Team Amount cell is not a two-decimal figure"

echo "== must-PASS variants"
set_case 200 0 "$(mkbody start='"2027-01-17"' end='"2027-02-16"' renew='"2027-02-17"' up_res=1 seats_res=1 extra='"unknownField":{"x":[1,2]},')"; run_probe "$R_5006"
check "T20 non-canonical must-PASS" 0 "PASS"

set_case 200 0 "$(mkbody end="\"$CANARY\"" renew="\"$CANARY\"")"; run_probe "$R_5006"
check "T21 canary in name, billingPeriodEnd and renewalDate" 0 "PASS"
want_out "T21 period_end prints ?" "period_end=? "
want_out "T21 renewal prints ?" "renewal=? "

set_case 200 0 "$(mkbody up_res=2)"; run_probe "$R_5006"
check "T42 uptime reserved 2 above usage 1" 0 "PASS"
want_out "T42 derived amount" "derived_amount=50.06 "

set_case 200 0 "$PASS_BODY"; run_probe "$R_5006" "$TOKEN" relative
check "T43 relative path from the repo root, as the sweeper runs it" 0 "PASS"

echo "== credential transport"
set_case 200 0 "$PASS_BODY"; run_probe "$R_5006"
check "T22 recorder run" 0 "PASS"
if [[ "$(cat "$STUB/calls" 2>/dev/null)" == "1" ]]; then pass "T22 exactly one curl call"; else fail "T22 curl call count is not 1"; fi
if [[ -e "$STUB/argv.1" ]] && ! tr '\0' '\n' < "$STUB/argv.1" | grep -cF -- "$TOKEN" >/dev/null; then
  pass "T22 token ABSENT from curl argv"
else
  fail "T22 token ABSENT from curl argv: curl not called or token on argv"
fi
if [[ -e "$STUB/stdin.1" ]] && [[ "$(grep -cxF -- "header = \"Authorization: Bearer ${TOKEN}\"" "$STUB/stdin.1")" == "1" ]] \
   && [[ "$(wc -l < "$STUB/stdin.1")" -eq 1 ]]; then
  pass "T22 token arrives once on curl stdin as a config header line"
else
  fail "T22 token arrives once on curl stdin as a config header line"
fi
if [[ "$(tr '\0' '\n' < "$STUB/argv.1" | head -1)" == "--disable" ]] \
   && tr '\0' '\n' < "$STUB/argv.1" | grep -cxF -- "--config" >/dev/null; then
  pass "T22 --disable first and --config present"
else
  fail "T22 --disable first and --config present"
fi

echo "== xtrace"
set_case 200 0 "$PASS_BODY"; run_probe "$R_5006" "$TOKEN" xtrace
if [[ "$RC" == "78" ]]; then pass "T15 xtrace with the token set: rc=78"; else fail "T15 xtrace with the token set: want rc=78, got $RC"; fi
deny_out "T15 token absent" "$TOKEN"
no_curl_call "T15 xtrace"

set_case 200 0 "$PASS_BODY"; run_probe "$R_5006" __UNSET__ xtrace
if [[ "$RC" != "78" ]]; then pass "T34 xtrace with the token unset is not refused (rc=$RC)"; else fail "T34 xtrace with the token unset: refused with 78"; fi

# Assertion count, EXACT, reported with printf + exit, never through fail() (ADR-193).
# 299 = the count this file ran when written (#12911, 2026-12-01). Change it only together with
# the cases, and say which cases moved it.
# 345 = review round (PR #13297): T19 removed (-6, a duplicate of T7); T37-T43, the HTTP 206 row,
# 1e300 in the T10 loop and the extra want_out lines on T1/T9/T24/T27/T36 added (+52).
# 375 = review fix round 2: T44, T45, T46 (+19), 10000000000 in the T10 loop (+6), and one more
# want_out each on T5, T6, T7, T8 and T36 (+5).
EXACT=375
if (( total != EXACT )); then
  printf 'FATAL: %d assertions ran, expected exactly %d -- coverage changed; update EXACT deliberately\n' "$total" "$EXACT" >&2
  exit 1
fi
printf '\n%d passed, %d failed\n' "$((total - fails))" "$fails"
# The verdict is an explicit `exit`: a trailing test expression would let an appended line, or
# the EXIT trap, decide the status.
exit $(( fails > 0 ))
