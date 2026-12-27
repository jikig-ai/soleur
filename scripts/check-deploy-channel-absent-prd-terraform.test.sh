#!/usr/bin/env bash
# Guard 2 (#13587) -- the names-only absence verdict of scripts/check-deploy-channel-absent-prd-terraform.sh.
#
# PROPERTY. The check reports `clean` only when the names-only listing of soleur/prd_terraform was read, is
# non-empty, every member's value is exactly {}, and no listed name is in the deploy-channel family of any @stems
# stem. Every other state is `present` or `could-not-read`, never `clean`; nothing but the closed vocabulary the
# script prints with `--vocabulary` ever reaches stdout, stderr or GITHUB_OUTPUT.
#
# HOW. A stub `doppler` on PATH accepts EXACTLY `secrets --only-names --json -p soleur -c prd_terraform` (anything
# else is logged to a refusal log and exits 64; every pristine row asserts that log is EMPTY), records its argv,
# the HOME / config dir it was given and whether the token reached it (TOKEN_SET=1 or empty, never the value), and
# plays one mode per row. A jq wrapper on the same PATH records whether the token reached jq (it must not). The stems come from a SYNTHESIZED fixture TSV whose
# @stems record carries made-up stems, and every family name a row feeds the stub is BUILT from the stems this suite
# reads out of that fixture at run time, so this file spells no real stem (it is input to the trio census). Row 10
# alone reads the committed tests/scripts/trio-baseline.tsv, again building its name at run time.
#
# MUTATION ROWS run against COPIES of the script in the suite's scratch dir; each asserts its edit LANDED (the copy
# differs from the pristine bytes and no longer carries the edited text) before it judges the outcome, so a row whose
# sed stopped matching reads as a broken row, never as a killed mutant.
#
# COUNTING. Every row calls `row`; the floors below (rows dispatched, assertions run) are checked with printf + exit,
# never through pass/fail, so a neutered fail() cannot hide a short run.
#
# Run: bash scripts/check-deploy-channel-absent-prd-terraform.test.sh

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "$REPO_ROOT" in
  "" | / | // | /.) printf 'FATAL: repo root resolved to %q\n' "$REPO_ROOT" >&2; exit 2 ;;
  /*) : ;;
  *) printf 'FATAL: repo root %q is relative\n' "$REPO_ROOT" >&2; exit 2 ;;
esac
SCRIPT="$REPO_ROOT/scripts/check-deploy-channel-absent-prd-terraform.sh"
REAL_TSV="$REPO_ROOT/tests/scripts/trio-baseline.tsv"
[[ -f "$SCRIPT" ]] || { printf 'FATAL: missing %s (the script under test)\n' "$SCRIPT" >&2; exit 2; }
[[ -f "$REAL_TSV" ]] || { printf 'FATAL: missing %s\n' "$REAL_TSV" >&2; exit 2; }
command -v jq >/dev/null || { printf 'FATAL: jq not found\n' >&2; exit 2; }

PASS=0
FAIL=0
ROWS=0
pass() { printf '  pass: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s\n' "$1"; FAIL=$((FAIL + 1)); }
row() { ROWS=$((ROWS + 1)); printf -- '-- %s\n' "$1"; }

WORK="$(mktemp -d "$TMPDIR/dcac-suite.XXXXXX")" || { printf 'FATAL: mktemp -d failed\n' >&2; exit 2; }
case "$WORK" in
  /*/*) : ;;
  *) printf 'FATAL: scratch dir %q is not an absolute nested path\n' "$WORK" >&2; exit 2 ;;
esac
# shellcheck disable=SC2329 # invoked by the EXIT trap
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf -- "$WORK"; return 0; }
trap cleanup EXIT

# ── The stub doppler ───────────────────────────────────────────────────────────────────────────────────────
STUBBIN="$WORK/bin"
mkdir -p "$STUBBIN"
cat >"$STUBBIN/doppler" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_ARGV_LOG"
printf 'HOME=%s\nCONFIG_DIR=%s\nVERSION_CHECK=%s\nTOKEN_SET=%s\n' "$HOME" "${DOPPLER_CONFIG_DIR:-}" "${DOPPLER_ENABLE_VERSION_CHECK:-}" "${DOPPLER_TOKEN:+1}" >>"$STUB_ENV_LOG"
if [[ "${STUB_MODE:-}" != "permissive" ]]; then
  if [[ "$#" -ne 7 || "$*" != "secrets --only-names --json -p soleur -c prd_terraform" ]]; then
    printf '%s\n' "$*" >>"$STUB_REFUSAL_LOG"
    exit 64
  fi
fi
case "${STUB_MODE:-}" in
  listing | permissive) cat "$STUB_LISTING" ;;
  listing-then-fail) cat "$STUB_LISTING"; exit 1 ;;
  empty) : ;;
  nonjson) printf 'this is not json\n' ;;
  emptyobj) printf '{}\n' ;;
  timeout) exit 124 ;;
  stderr-noise) printf 'doppler error: %s\n' "$STUB_SENTINEL" >&2; exit 1 ;;
  sleep) sleep 1; cat "$STUB_LISTING" ;;
  *) printf 'stub: unknown mode\n' >&2; exit 99 ;;
esac
STUB
chmod +x "$STUBBIN/doppler"
# The jq wrapper: records JQ_TOKEN_SET (1 or empty, never the value), then runs the real jq.
REAL_JQ="$(command -v jq)"
cat >"$STUBBIN/jq" <<STUB
#!/usr/bin/env bash
if [[ -n "\${STUB_ENV_LOG:-}" ]]; then printf 'JQ_TOKEN_SET=%s\n' "\${DOPPLER_TOKEN:+1}" >>"\$STUB_ENV_LOG"; fi
exec "$REAL_JQ" "\$@"
STUB
chmod +x "$STUBBIN/jq"

# ── The synthesized stems fixture (made-up stems; never the real ones) ─────────────────────────────────────
FIXTURE_STEMS="ZETA_SIGNING_KEY,OMEGA_GATE_ID,OMEGA_GATE_SECRET"
mk_tsv() { # <body...> -> stdout (the caller redirects into its scratch file)
  printf '# synthesized fixture for check-deploy-channel-absent-prd-terraform.test.sh\n'
  printf '%s\n' "$@"
}
TSV="$WORK/stems.tsv"
mk_tsv "@stems ${FIXTURE_STEMS}" "@binary	.png" >"$TSV"
# Read the stems back out of the fixture the same way the production script must (record split on whitespace).
IFS=',' read -r -a STEMS <<<"$(awk '$1 == "@stems" { print $2; exit }' "$TSV")"
if (( ${#STEMS[@]} != 3 )); then printf 'FATAL: the fixture stems did not parse (%s)\n' "${#STEMS[@]}" >&2; exit 2; fi
S1="${STEMS[0]}"; S2="${STEMS[1]}"; S3="${STEMS[2]}"

BASE_NAMES=(AWS_ACCESS_KEY_ID R2_BUCKET_NAME STRIPE_PRICE_ID SENTRY_ORG HETZNER_LOCATION)
mk_listing() { # <name...> -> stdout: a names-only listing in the measured {"NAME":{}} shape
  jq -cn '[$ARGS.positional[] | {(.): {}}] | add' --args "$@"
}

SENTINEL="SYNTH-SENTINEL-VALUE-7f3a9c"
TOKEN="dp.st.synthetic-suite-token-0000"
BASEPATH="/usr/local/bin:/usr/bin:/bin"

# run_check <case> <script> <mode> <listing> [<tsv>|-default] [extra env...]
# Leaves RC, and the case files under $WORK/case/<case>/ : out err gho argv env refusal rt/
run_check() {
  local c="$1" s="$2" mode="$3" listing="$4" tsv="$5"
  shift 5
  CASE="$WORK/case/$c"
  mkdir -p "$CASE/rt" "$CASE/home"
  : >"$CASE/out"; : >"$CASE/err"; : >"$CASE/gho"; : >"$CASE/argv"; : >"$CASE/env"; : >"$CASE/refusal"
  local -a tsv_env=()
  if [[ "$tsv" != "-default" ]]; then tsv_env=("TRIO_BASELINE_TSV=$tsv"); fi
  env -i PATH="$STUBBIN:$BASEPATH" HOME="$CASE/home" RUNNER_TEMP="$CASE/rt" GITHUB_OUTPUT="$CASE/gho" \
    DOPPLER_TOKEN="$TOKEN" STUB_MODE="$mode" STUB_LISTING="$listing" STUB_SENTINEL="$SENTINEL" \
    STUB_ARGV_LOG="$CASE/argv" STUB_ENV_LOG="$CASE/env" STUB_REFUSAL_LOG="$CASE/refusal" \
    "${tsv_env[@]}" "$@" bash "$s" >"$CASE/out" 2>"$CASE/err"
  RC=$?
}

want_rc() { if [[ "$RC" == "$1" ]]; then pass "$2: exit $1"; else fail "$2: exit $RC, want $1"; fi; }
want_out() { # <label> <expected stdout, exact>
  local got; got="$(cat "$CASE/out")"
  if [[ "$got" == "$2" ]]; then pass "$1: stdout is exactly the expected closed-vocabulary lines"; else fail "$1: stdout was [$got], want [$2]"; fi
}
want_gho() { # <label> <verdict> <n> <matched> <reason slug>
  local got want
  got="$(cat "$CASE/gho")"
  want="$(printf 'verdict=%s\nnames_listed=%s\nmatched=%s\nreason=%s' "$2" "$3" "$4" "$5")"
  if [[ "$got" == "$want" ]]; then pass "$1: GITHUB_OUTPUT carries exactly one verdict ($2) and its reason ($5)"; else fail "$1: GITHUB_OUTPUT was [$got], want [$want]"; fi
}
want_err_empty() { if [[ ! -s "$CASE/err" ]]; then pass "$1: stderr empty"; else fail "$1: stderr not empty ($(wc -l <"$CASE/err") lines)"; fi; }
want_refusal_empty() { if [[ ! -s "$CASE/refusal" ]]; then pass "$1: the stub refused nothing (exact argv)"; else fail "$1: the stub refused argv [$(head -c 200 "$CASE/refusal")]"; fi; }
want_rt_empty() {
  local left; left="$(find "$CASE/rt" -mindepth 1 2>/dev/null | wc -l)"
  if [[ "$left" == "0" ]]; then pass "$1: the scratch dir under RUNNER_TEMP was removed"; else fail "$1: $left paths left under RUNNER_TEMP"; fi
}
want_absent() { # <label> <needle> -- the needle is in none of stdout, stderr, GITHUB_OUTPUT
  if grep -qF -- "$2" "$CASE/out" "$CASE/err" "$CASE/gho"; then fail "$1: [$2] reached stdout, stderr or GITHUB_OUTPUT"; else pass "$1: [$2] reached none of stdout, stderr, GITHUB_OUTPUT"; fi
}
want_argv_exact() { # passes only when every recorded call was exactly the names-only listing
  if argv_is_exact "$CASE/argv"; then pass "$1: the CLI was called exactly as the names-only listing"; else fail "$1: the CLI argv was [$(head -c 200 "$CASE/argv")]"; fi
}
argv_is_exact() { [[ "$(cat "$1")" == "secrets --only-names --json -p soleur -c prd_terraform" ]]; }
# Every case's stdout+stderr is kept for the behavioural closed-vocabulary row (9c).
collect() { cat "$CASE/out" "$CASE/err" >>"$WORK/all-lines"; }

summary() { printf 'deploy-channel-absent-check verdict=%s names_listed=%s matched=%s' "$1" "$2" "$3"; }

# Mutation helper: copy the pristine script, apply a sed, assert the edit landed.
mutant() { # <name> <sed expr> <text that must be gone>
  local m="$WORK/mut-$1.sh"
  sed -e "$2" "$SCRIPT" >"$m"
  if cmp -s "$m" "$SCRIPT" || grep -qF -- "$3" "$m"; then
    fail "mutant $1: the edit did not land (the copy still carries [$3]); the row is broken, not killed"
    MUT=""
  else
    pass "mutant $1: the edit landed"
    MUT="$m"
  fi
}

BASE="$WORK/base.json"; mk_listing "${BASE_NAMES[@]}" >"$BASE"

# ── P0 control: a clean listing reads clean, and every side channel is closed ─────────────────────────────
row "P0 control: clean names-only listing"
run_check p0 "$SCRIPT" listing "$BASE" "$TSV"
want_rc 0 P0
want_out P0 "$(printf '::notice::deploy_channel_names_absent\n'; summary clean 5 -)"
want_gho P0 clean 5 - deploy_channel_names_absent
want_err_empty P0; want_refusal_empty P0; want_argv_exact P0; want_rt_empty P0
want_absent P0 "$TOKEN"
if grep -qF -- "$TOKEN" "$CASE/argv"; then fail "P0: the token reached the CLI argv"; else pass "P0: the token never reached the CLI argv (env only)"; fi
if grep -qx "HOME=$CASE/rt/.*" "$CASE/env" && ! grep -qx "HOME=$CASE/home" "$CASE/env"; then pass "P0: the CLI ran with a throwaway HOME under RUNNER_TEMP"; else fail "P0: the CLI HOME was [$(grep '^HOME=' "$CASE/env")]"; fi
if grep -qx "CONFIG_DIR=$CASE/rt/.*" "$CASE/env"; then pass "P0: the CLI config dir is under RUNNER_TEMP"; else fail "P0: the CLI config dir was [$(grep '^CONFIG_DIR=' "$CASE/env")]"; fi
if grep -qx "VERSION_CHECK=false" "$CASE/env"; then pass "P0: the CLI version check is off"; else fail "P0: version check env was [$(grep '^VERSION_CHECK=' "$CASE/env")]"; fi
if grep -qx "TOKEN_SET=1" "$CASE/env"; then pass "P0: the token reached the CLI through its environment"; else fail "P0: the CLI ran without the token (TOKEN_SET line [$(grep '^TOKEN_SET=' "$CASE/env")])"; fi
if grep -qx "JQ_TOKEN_SET=" "$CASE/env" && ! grep -qx "JQ_TOKEN_SET=1" "$CASE/env"; then pass "P0: jq ran without the token in its environment"; else fail "P0: jq's token record was [$(grep '^JQ_TOKEN_SET=' "$CASE/env" | paste -sd, -)]"; fi
collect

row "P0b control: no GITHUB_OUTPUT set (local run) still prints the verdict"
run_check p0b "$SCRIPT" listing "$BASE" "$TSV" GITHUB_OUTPUT=
want_rc 0 P0b
want_out P0b "$(printf '::notice::deploy_channel_names_absent\n'; summary clean 5 -)"
want_err_empty P0b
collect

# ── Row 1-3: a family name is present ─────────────────────────────────────────────────────────────────────
row "R1 stem 1 exactly"
L="$WORK/r1.json"; mk_listing "${BASE_NAMES[@]}" "$S1" >"$L"
run_check r1 "$SCRIPT" listing "$L" "$TSV"
want_rc 1 R1
want_out R1 "$(printf '::error::deploy_channel_name_present\n'; summary present 6 "$S1")"
want_gho R1 present 6 "$S1" deploy_channel_name_present
want_err_empty R1; want_refusal_empty R1; want_rt_empty R1
collect

row "R2 second member, lower-case with a suffix, among unrelated names"
N2="$(tr '[:upper:]' '[:lower:]' <<<"$S3")_NEXT"
L="$WORK/r2.json"; mk_listing AWS_ACCESS_KEY_ID HETZNER_LOCATION "$N2" >"$L"
run_check r2 "$SCRIPT" listing "$L" "$TSV"
want_rc 1 R2
want_out R2 "$(printf '::error::deploy_channel_name_present\n'; summary present 3 "$N2")"
want_gho R2 present 3 "$N2" deploy_channel_name_present
want_refusal_empty R2
collect

row "R3 the TF_VAR_ form of stem 2"
N3="TF_VAR_${S2}"
L="$WORK/r3.json"; mk_listing "${BASE_NAMES[@]}" "$N3" >"$L"
run_check r3 "$SCRIPT" listing "$L" "$TSV"
want_rc 1 R3
want_out R3 "$(printf '::error::deploy_channel_name_present\n'; summary present 6 "$N3")"
want_gho R3 present 6 "$N3" deploy_channel_name_present
collect

row "R3b every matched name is reported, sorted, comma-joined"
L="$WORK/r3b.json"; mk_listing "${BASE_NAMES[@]}" "$S1" "${S1}_NEXT" "TF_VAR_${S3}" >"$L"
run_check r3b "$SCRIPT" listing "$L" "$TSV"
want_rc 1 R3b
EXP="$(printf '%s\n' "$S1" "${S1}_NEXT" "TF_VAR_${S3}" | LC_ALL=C sort | paste -sd, -)"
want_gho R3b present 8 "$EXP" deploy_channel_name_present
collect

row "R3c a two-part suffix on stem 2"
N3C="${S2}_PREV_2"
L="$WORK/r3c.json"; mk_listing "${BASE_NAMES[@]}" "$N3C" >"$L"
run_check r3c "$SCRIPT" listing "$L" "$TSV"
want_rc 1 R3c
want_gho R3c present 6 "$N3C" deploy_channel_name_present
collect

row "R3d the lower-case TF_VAR_ form of stem 1 with a two-part suffix"
N3D="$(tr '[:upper:]' '[:lower:]' <<<"TF_VAR_${S1}_A_B")"
L="$WORK/r3d.json"; mk_listing "${BASE_NAMES[@]}" "$N3D" >"$L"
run_check r3d "$SCRIPT" listing "$L" "$TSV"
want_rc 1 R3d
want_gho R3d present 6 "$N3D" deploy_channel_name_present
collect

# ── Row 4: the @stems record is unusable -> could-not-read, and the CLI is never called ──────────────────────
r4() { # <id> <label> <tsv lines...>
  local id="$1" label="$2"; shift 2
  local t="$WORK/$id.tsv"; mk_tsv "$@" >"$t"
  row "R4 $label"
  run_check "$id" "$SCRIPT" listing "$BASE" "$t"
  want_rc 2 "R4 $label"
  want_out "R4 $label" "$(printf '::error::deploy_channel_stems_unparseable\n'; summary could-not-read 0 -)"
  want_gho "R4 $label" could-not-read 0 - deploy_channel_stems_unparseable
  if [[ ! -s "$CASE/argv" ]]; then pass "R4 $label: the CLI was never called"; else fail "R4 $label: the CLI was called with unusable stems"; fi
  want_err_empty "R4 $label"; want_rt_empty "R4 $label"
  collect
}
r4 r4a "record absent" "@binary	.png"
r4 r4b "record duplicated" "@stems ${FIXTURE_STEMS}" "@stems ${FIXTURE_STEMS}"
r4 r4c "two stems only" "@stems ${S1},${S2}"
r4 r4d "a malformed stem" "@stems ${S1},${S2},lower_case_stem"
r4 r4e "a duplicated stem" "@stems ${S1},${S2},${S1}"
r4 r4f "a stem with a regex metacharacter" "@stems ${S1},${S2},BAD.STEM"
row "R4g the stems file is missing"
run_check r4g "$SCRIPT" listing "$BASE" "$WORK/no-such.tsv"
want_rc 2 R4g
want_out R4g "$(printf '::error::deploy_channel_stems_unparseable\n'; summary could-not-read 0 -)"
collect

# ── Row 5: the listing failed or is unusable ────────────────────────────────────────────────────────────────
r5() { # <id> <mode> <slug> <label>
  row "R5 $4"
  run_check "$1" "$SCRIPT" "$2" "$BASE" "$TSV"
  want_rc 2 "R5 $4"
  want_out "R5 $4" "$(printf '::error::%s\n' "$3"; summary could-not-read 0 -)"
  want_gho "R5 $4" could-not-read 0 - "$3"
  want_err_empty "R5 $4"; want_refusal_empty "R5 $4"; want_rt_empty "R5 $4"
  collect
}
r5 r5a listing-then-fail deploy_channel_listing_failed "valid listing then exit 1 (PIPESTATUS[0] is read)"
r5 r5b empty deploy_channel_listing_unparseable "empty output"
r5 r5c nonjson deploy_channel_listing_unparseable "non-JSON output"
r5 r5d emptyobj deploy_channel_listing_unparseable "an empty object (zero names)"
r5 r5e timeout deploy_channel_listing_failed "the CLI timed out (124)"
r5 r5f stderr-noise deploy_channel_listing_failed "the CLI failed with text on stderr"
want_absent "R5 stderr discarded" "$SENTINEL"
row "R5g a JSON array instead of an object"
L="$WORK/r5g.json"; printf '["%s"]\n' "AWS_ACCESS_KEY_ID" >"$L"
run_check r5g "$SCRIPT" listing "$L" "$TSV"
want_rc 2 R5g
want_out R5g "$(printf '::error::deploy_channel_listing_unparseable\n'; summary could-not-read 0 -)"
collect
row "R5h a key that is not an identifier (a hyphenated family name)"
L="$WORK/r5h.json"; mk_listing "${BASE_NAMES[@]}" "${S1}-NEXT" >"$L"
run_check r5h "$SCRIPT" listing "$L" "$TSV"
want_rc 2 R5h
want_out R5h "$(printf '::error::deploy_channel_listing_unparseable\n'; summary could-not-read 0 -)"
want_gho R5h could-not-read 0 - deploy_channel_listing_unparseable
collect
row "R5i a key ending in a newline (jq's \$ would accept it; \\z does not)"
L="$WORK/r5i.json"; jq -cn '{"AWS_ACCESS_KEY_ID": {}, "HETZNER_LOCATION\n": {}}' >"$L"
run_check r5i "$SCRIPT" listing "$L" "$TSV"
want_rc 2 R5i
want_out R5i "$(printf '::error::deploy_channel_listing_unparseable\n'; summary could-not-read 0 -)"
collect

# ── Row 6: CLI behaviour change -- the flag is present, but values come back ────────────────────────────────
VALUES="$WORK/values.json"
jq -cn --arg s "$SENTINEL" '{"AWS_ACCESS_KEY_ID": {"computed": $s, "raw": $s}, "R2_BUCKET_NAME": {}, "SENTRY_ORG": {"computed": $s}}' >"$VALUES"
row6() { # <case> <script> -- returns 0 when the row's own assertions all hold
  local before="$FAIL"
  run_check "$1" "$2" listing "$VALUES" "$TSV"
  want_rc 2 "R6[$1]"
  want_out "R6[$1]" "$(printf '::error::deploy_channel_listing_not_names_only\n'; summary could-not-read 0 -)"
  want_gho "R6[$1]" could-not-read 0 - deploy_channel_listing_not_names_only
  want_absent "R6[$1]" "$SENTINEL"
  want_err_empty "R6[$1]"; want_rt_empty "R6[$1]"
  [[ "$FAIL" == "$before" ]]
}
row "R6 values in a names-only listing -> could-not-read, sentinel nowhere"
row6 r6 "$SCRIPT"
collect
row "R6b a single value among {} members"
L="$WORK/r6b.json"; jq -cn --arg s "$SENTINEL" '{"AWS_ACCESS_KEY_ID": {}, "R2_BUCKET_NAME": $s}' >"$L"
run_check r6b "$SCRIPT" listing "$L" "$TSV"
want_rc 2 R6b
want_out R6b "$(printf '::error::deploy_channel_listing_not_names_only\n'; summary could-not-read 0 -)"
want_absent R6b "$SENTINEL"
collect

# ── Row 7: the argv is the identity control -- mutants that change it are refused by the stub ──────────────
r7() { # <id> <sed> <gone-text> <label>
  row "R7 $4"
  mutant "$1" "$2" "$3"
  [[ -n "$MUT" ]] || return 0
  run_check "$1" "$MUT" listing "$BASE" "$TSV"
  want_rc 2 "R7 $4"
  want_out "R7 $4" "$(printf '::error::deploy_channel_listing_failed\n'; summary could-not-read 0 -)"
  if [[ -s "$CASE/refusal" ]]; then pass "R7 $4: the stub refused the changed argv"; else fail "R7 $4: the stub accepted a changed argv"; fi
}
r7 r7a 's/secrets --only-names --json/secrets --json/' "secrets --only-names --json" "drop --only-names"
r7 r7b 's/ -p soleur / -p soleur-other /' " -p soleur " "change -p soleur"
r7 r7c 's/ -c prd_terraform/ -c prd/' " -c prd_terraform" "change -c prd_terraform"

# H2: a stub that ignores argv lets the flag-less mutant read clean -- only the argv-VALUE assertion catches it.
row "H2 a permissive stub is caught by the argv-value assertion"
if [[ -n "${WORK:-}" && -f "$WORK/mut-r7a.sh" ]]; then
  run_check h2 "$WORK/mut-r7a.sh" permissive "$BASE" "$TSV"
  if [[ "$RC" == "0" ]] && ! argv_is_exact "$CASE/argv"; then
    pass "H2: with a permissive stub the mutant reads clean, and the argv-value assertion flags it"
  else
    fail "H2: rc=$RC argv=[$(head -c 200 "$CASE/argv")] -- the permissive-stub control did not behave"
  fi
else
  fail "H2: the r7a mutant is missing"
fi

# ── Row 8: the {} assertion is load-bearing ────────────────────────────────────────────────────────────────
row "R8 drop the all(.[]; . == {}) assertion -> row 6 must catch the mutant"
# shellcheck disable=SC2016 # sed pattern matches the literal jq $d
mutant r8 's/(\$d | all(\.\[\]; \. == {}))/true/' 'all(.[]; . == {})'
if [[ -n "$MUT" ]]; then
  # Row 6 runs in a SUBSHELL here: its FAIL lines on the mutant are the expected kill and must not reach the tally.
  if (row6 r8 "$MUT") >"$WORK/r8.log" 2>&1; then
    fail "R8: the mutant without the {} check still satisfied row 6 -- the check is not load-bearing"
  else
    if grep -q '^  FAIL: R6\[r8\]: exit 0, want 2' "$WORK/r8.log"; then
      pass "R8: mutant killed -- without the {} check the values listing read clean (exit 0) and row 6 failed"
    else
      fail "R8: the mutant failed row 6 for an unexpected reason: $(grep '^  FAIL' "$WORK/r8.log" | head -1)"
    fi
  fi
fi

# ── Row 9: the verdict writer and the traps ────────────────────────────────────────────────────────────────
row "R9 a present verdict survives the EXIT trap"
run_check r9 "$SCRIPT" listing "$WORK/r1.json" "$TSV"
n_out="$(grep -c 'verdict=' "$CASE/out")"; n_gho="$(grep -c '^verdict=' "$CASE/gho")"
if [[ "$n_out" == "1" && "$n_gho" == "1" ]] && grep -qx 'verdict=present' "$CASE/gho"; then
  pass "R9: exactly one verdict line (present) on stdout and in GITHUB_OUTPUT after exit 1"
else
  fail "R9: stdout verdict lines=$n_out, GITHUB_OUTPUT verdict lines=$n_gho"
fi

row "R9b TERM mid-run -> could-not-read written by the trap alone, scratch removed"
CASE="$WORK/case/r9b"; mkdir -p "$CASE/rt" "$CASE/home"
: >"$CASE/out"; : >"$CASE/err"; : >"$CASE/gho"; : >"$CASE/argv"; : >"$CASE/env"; : >"$CASE/refusal"
env -i PATH="$STUBBIN:$BASEPATH" HOME="$CASE/home" RUNNER_TEMP="$CASE/rt" GITHUB_OUTPUT="$CASE/gho" \
  DOPPLER_TOKEN="$TOKEN" STUB_MODE=sleep STUB_LISTING="$BASE" STUB_SENTINEL="$SENTINEL" \
  STUB_ARGV_LOG="$CASE/argv" STUB_ENV_LOG="$CASE/env" STUB_REFUSAL_LOG="$CASE/refusal" TRIO_BASELINE_TSV="$TSV" \
  bash "$SCRIPT" >"$CASE/out" 2>"$CASE/err" &
pid=$!
for _ in $(seq 1 50); do [[ -s "$CASE/argv" ]] && break; sleep 0.1; done
if [[ -s "$CASE/argv" ]]; then pass "R9b: the listing was in flight when TERM was sent"; else fail "R9b: the stub never started"; fi
kill -TERM "$pid" 2>/dev/null
wait "$pid"; RC=$?
want_rc 2 R9b
want_out R9b "$(printf '::error::deploy_channel_check_incomplete\n'; summary could-not-read 0 -)"
want_gho R9b could-not-read 0 - deploy_channel_check_incomplete
want_rt_empty R9b
collect

# ── Row 9c: behavioural closed vocabulary over every line every row produced ───────────────────────────────
row "R9c every stdout/stderr line of every row is on --vocabulary"
VOC="$WORK/vocab"
env -i PATH="$BASEPATH" TRIO_BASELINE_TSV="$TSV" bash "$SCRIPT" --vocabulary >"$VOC" 2>"$WORK/vocab.err"
vrc=$?
if [[ "$vrc" == "0" && -s "$VOC" && ! -s "$WORK/vocab.err" ]]; then pass "R9c: --vocabulary exits 0 with $(wc -l <"$VOC") regexes and no stderr"; else fail "R9c: --vocabulary rc=$vrc"; fi
on_vocab() { # <file> -> 0 when every line matches one vocabulary regex
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    grep -qEf "$VOC" <<<"$line" || return 1
  done <"$1"
  return 0
}
off_lines() { local line n=0; while IFS= read -r line || [[ -n "$line" ]]; do grep -qEf "$VOC" <<<"$line" || n=$((n + 1)); done <"$1"; printf '%s' "$n"; }
if [[ -s "$WORK/all-lines" ]] && on_vocab "$WORK/all-lines"; then
  pass "R9c: all $(wc -l <"$WORK/all-lines") lines from every row are on the vocabulary"
else
  fail "R9c: $(off_lines "$WORK/all-lines") line(s) are off the vocabulary"
fi
printf '+ doppler secrets --only-names\n' >"$WORK/neg"
if on_vocab "$WORK/neg"; then fail "R9c control: an xtrace line matched the vocabulary (the matcher cannot fail)"; else pass "R9c control: an xtrace line is off the vocabulary"; fi
printf 'deploy-channel-absent-check verdict=clean names_listed=5 matched=dp.st.abc\n' >"$WORK/neg2"
if on_vocab "$WORK/neg2"; then fail "R9c control: a non-family matched= field matched the vocabulary"; else pass "R9c control: a matched= field outside the family is off the vocabulary"; fi
# The script closes its stderr, so the mutant sends its trace to stdout (the log), where the vocabulary must catch it.
mutant r9cx 's/^set -uo pipefail$/set -uo pipefail; BASH_XTRACEFD=1; set -o xtrace/' "@@never@@"
if [[ -n "$MUT" ]]; then
  run_check r9cx "$MUT" listing "$BASE" "$TSV"
  if [[ -s "$CASE/out" ]] && ! on_vocab "$CASE/out"; then pass "R9c: the xtrace mutant is killed by the vocabulary check"; else fail "R9c: the xtrace mutant produced no off-vocabulary line"; fi
fi

# ── Row 10: the COMMITTED @stems record parses (a reshaped record reds here, not in production) ─────────────
row "R10 the committed trio-baseline.tsv parses (default path)"
run_check r10 "$SCRIPT" listing "$BASE" -default
want_rc 0 R10
want_out R10 "$(printf '::notice::deploy_channel_names_absent\n'; summary clean 5 -)"
REAL_STEM1="$(awk '$1 == "@stems" { print $2; exit }' "$REAL_TSV" | cut -d, -f1)"
if [[ "$REAL_STEM1" =~ ^[A-Z][A-Z0-9_]*$ ]]; then pass "R10: a stem was read from the committed record at run time"; else fail "R10: no stem read from the committed record"; fi
L="$WORK/r10b.json"; mk_listing "${BASE_NAMES[@]}" "${REAL_STEM1}_NEXT" >"$L"
run_check r10b "$SCRIPT" listing "$L" -default
want_rc 1 "R10b committed stem 1 + _NEXT"
n_real="$(env -i PATH="$BASEPATH" bash "$SCRIPT" --vocabulary 2>/dev/null | wc -l)"
if (( n_real >= 7 )); then pass "R10: --vocabulary over the committed record prints $n_real regexes"; else fail "R10: --vocabulary over the committed record printed $n_real lines"; fi

# ── H1: near-miss names stay clean ─────────────────────────────────────────────────────────────────────────
row "H1 near-miss names read clean"
L="$WORK/h1.json"
mk_listing GITHUB_APP_WEBHOOK_SECRET "OLD_${S1}" "${S2}X" "GITHUB_APP_${S1}" "${S3%?}" "TF_VAR_${S2}X" "${S1}__" >"$L"
run_check h1 "$SCRIPT" listing "$L" "$TSV"
want_rc 0 H1
want_out H1 "$(printf '::notice::deploy_channel_names_absent\n'; summary clean 7 -)"
collect

# ── H3: the floors (printf + exit, never through pass/fail) ────────────────────────────────────────────────
printf '\n=== Results: %s passed, %s failed (%s assertions, %s rows) ===\n' "$PASS" "$FAIL" "$((PASS + FAIL))" "$ROWS"
# The floor literals sit directly above the floor (scripts/guard-vacuity-floor.test.sh slices this block into a neutered
# mutant and needs the bindings in the slice): raise them in the same commit as a new row.
ROW_FLOOR=36
ASSERT_FLOOR=161
if (( ROWS < ROW_FLOOR )); then
  printf 'FATAL: only %s rows dispatched; floor %s\n' "$ROWS" "$ROW_FLOOR" >&2
  exit 1
fi
if (( PASS + FAIL < ASSERT_FLOOR )); then
  printf 'FATAL: only %s assertions ran; floor %s\n' "$((PASS + FAIL))" "$ASSERT_FLOOR" >&2
  exit 1
fi
if (( FAIL > 0 )); then exit 1; fi
exit 0
