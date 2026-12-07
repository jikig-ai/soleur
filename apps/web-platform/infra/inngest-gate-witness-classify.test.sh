#!/usr/bin/env bash
# inngest-gate-witness-classify.test.sh (#8080) — decision-table + lib-token
# census suite for scripts/inngest-gate-witness-classify.sh, the extracted
# verdict→action classifier of the satisfiability-witness arm in
# .github/workflows/scheduled-inngest-health.yml.
#
# WHY THE CENSUS IS LIB-DERIVED. The token vocabulary is the `_ihdg_verdict
# "<literal>"` call sites inside tests/scripts/lib/inngest-host-dark-gate.sh —
# read from the lib at run time, never pinned here (same idiom as
# cutover-inngest-workflow.test.sh: "every token the lib can emit has an arm
# in BOTH"). A new lib token lands UNMAPPED: the census reddens, because the
# classifier may only answer satisfy/refusal/suppressed for tokens it can
# name, and an unknown token must answer refusal — never satisfy.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SUT="$REPO_ROOT/scripts/inngest-gate-witness-classify.sh"
LIB="$REPO_ROOT/tests/scripts/lib/inngest-host-dark-gate.sh"
WF="$REPO_ROOT/.github/workflows/scheduled-inngest-health.yml"

SCRATCH=()
scratch_cleanup() { [[ ${#SCRATCH[@]} -gt 0 ]] && rm -rf "${SCRATCH[@]}" 2>/dev/null || true; }
trap scratch_cleanup EXIT

# The repo-wide path guard (byte-identical to every tracked copy): refuses an
# empty, relative, `..`-bearing or synthetic-fs operand before a write.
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

FIXTURE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/igw-classify.XXXXXXXX")"
SCRATCH+=("$FIXTURE_DIR")
assert_fixture_dir "$FIXTURE_DIR"

PASS=0; FAIL=0
assert() {
  local desc="$1" cond="$2"
  if eval "$cond"; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc"; echo "    cond: $cond"; FAIL=$((FAIL + 1)); fi
}

_ST_P=$PASS; _ST_F=$FAIL
assert "self-test: a FALSE condition fails (expected FAIL below)" "false"
if [[ "$FAIL" -ne $((_ST_F + 1)) || "$PASS" -ne "$_ST_P" ]]; then
  echo "  FATAL: assert() does not fail on a false condition — every row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (assert self-test OK — deliberate FAIL above is expected and subtracted)"

echo "== SUT presence =="
assert "classifier exists and is executable" "[[ -x '$SUT' ]]"
assert "--selftest prints the discoverability line" \
  "[[ \"\$(bash '$SUT' --selftest)\" == *'inngest-gate-witness-classify selftest: ok'* ]]"

EV=0
c_case() { # $1 desc, $2 token, $3 flag, $4 expected
  local got; got="$(bash "$SUT" "$2" "$3")"
  EV=$((EV + 1))
  assert "classify: $1 -> $4" "[[ '$got' == '$4' ]]"
}

echo "== decision table =="
c_case "dark + preflip flag is satisfy"                 "dark"          "rolled-back" "satisfy"
c_case "dark + empty flag is satisfy"                   "dark"          ""            "satisfy"
c_case "flag_armed verdict is suppressed"               "flag_armed"    "rolled-back" "suppressed"
c_case "armed-class flag suppresses a refusal token"    "stale_row"     "armed"       "suppressed"
c_case "flipping flag suppresses"                       "silent"        "flipping"    "suppressed"
c_case "flushed flag suppresses"                        "silent"        "flushed"     "suppressed"
c_case "done flag suppresses (self-retirement)"         "host_serving"  "done"        "suppressed"
c_case "armed flag suppresses even a dark token"        "dark"          "armed"       "suppressed"
c_case "preflip flag + refusal token is refusal"        "stale_row"     "aborted"     "refusal"
c_case "unknown-flag-class + refusal token is refusal"  "host_serving"  "unknown"     "refusal"
c_case "host_serving counts as a refusal"               "host_serving"  "rolled-back" "refusal"
c_case "unreadable is a refusal"                        "unreadable"    "aborted"     "refusal"
c_case "fsm_silent is a refusal"                        "fsm_silent"    "aborted"     "refusal"
# Guard-2 row 4: a token absent from the lib's vocabulary must classify
# refusal, never satisfy or suppressed (fail-closed default).
c_case "an unknown token fails closed to refusal"       "not_a_token"   "aborted"     "refusal"
c_case "a sentinel-ish token fails closed to refusal"   "__none__"      "aborted"     "refusal"
assert "decision-table rows dispatched (>=14)" "[[ '$EV' -ge 14 ]]"

# Harness canary: c_case must be able to FAIL.
_C_P=$PASS; _C_F=$FAIL
c_case "harness canary: wrong expectation MUST fail (expected FAIL below)" "dark" "aborted" "refusal"
if [[ "$FAIL" -ne $((_C_F + 1)) || "$PASS" -ne "$_C_P" ]]; then
  echo "  FATAL: c_case does not compare against the SUT — every row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (c_case harness canary OK — deliberate FAIL above is expected and subtracted)"

echo "== --file-refusal threshold (#13660 T-W1) =="
# The refusal-filing threshold lives in the classifier, not in a workflow `if:` (gha-expr.py has no
# relational operators, and `>=` on an Actions string is a coercion trap). Every output must be
# exactly `true` or `false` — a TOKEN (e.g. `refusal`, which the `*)` arm prints for an unknown
# argument) would make the `== 'true'` filer never fire.
FV=0
fr_case() { # $1 action, $2 streak, $3 expected
  local got; got="$(bash "$SUT" --file-refusal "$1" "$2" 2>/dev/null)"
  FV=$((FV + 1))
  assert "--file-refusal '$1' '$2' -> $3 (got '$got')" "[[ '$got' == '$3' ]]"
}
fr_case refusal    8   true
fr_case refusal    7   false
fr_case refusal    12  true
fr_case suppressed 12  false
fr_case satisfy    9   false
fr_case refusal    ""  false
fr_case refusal    1x  false
# 10# pins a leading zero as decimal (08 is not octal), and {1,9} bounds the digits (a 10-digit streak
# is not a number this helper grades).
fr_case refusal    08  true
fr_case refusal    1234567890 false
assert "--file-refusal rows dispatched (got $FV)" "[[ '$FV' -eq 9 ]]"
# HARNESS CANARY: fr_case must be able to FAIL (a helper comparing against its own expectation would not).
_F_P=$PASS; _F_F=$FAIL
fr_case refusal 8 false
if [[ "$FAIL" -ne $((_F_F + 1)) || "$PASS" -ne "$_F_P" ]]; then
  echo "  FATAL: fr_case does not compare against the SUT — every --file-refusal row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (fr_case harness canary OK — deliberate FAIL above is expected and subtracted)"
# The dispatcher requires exactly two operands (action, streak): fewer is a usage error, never `false`.
FR0_OUT="$(bash "$SUT" --file-refusal 2>/dev/null)"; FR0_RC=$?
assert "--file-refusal with no operands is a usage error: rc 2, no stdout (got rc $FR0_RC, '$FR0_OUT')" \
  "[[ '$FR0_RC' -eq 2 && -z \"\$FR0_OUT\" ]]"
FR1_OUT="$(bash "$SUT" --file-refusal refusal 2>/dev/null)"; FR1_RC=$?
assert "--file-refusal with one operand is a usage error: rc 2, no stdout (got rc $FR1_RC, '$FR1_OUT')" \
  "[[ '$FR1_RC' -eq 2 && -z \"\$FR1_OUT\" ]]"
FR3_OUT="$(bash "$SUT" --file-refusal refusal 8 extra 2>/dev/null)"; FR3_RC=$?
assert "--file-refusal with three operands is a usage error: rc 2, no stdout (got rc $FR3_RC, '$FR3_OUT')" \
  "[[ '$FR3_RC' -eq 2 && -z \"\$FR3_OUT\" ]]"
FR_ALL=""
for a in refusal suppressed satisfy bogus ""; do
  for s in 0 7 8 9 100 "" x -1 08; do FR_ALL+="$(bash "$SUT" --file-refusal "$a" "$s" 2>/dev/null)"$'\n'; done
done
FR_BAD="$(grep -cvxE 'true|false' <<<"${FR_ALL%$'\n'}" || true)"
assert "--file-refusal output is always exactly true|false over a 45-input sweep (non-boolean lines: $FR_BAD)" \
  "[[ '$FR_BAD' -eq 0 && \$(grep -c . <<<\"\$FR_ALL\") -eq 45 ]]"

echo "== lib-token census (derived, not pinned) =="
# Every `_ihdg_verdict "<token>"` literal the lib can emit. Guard-2 row 6: a
# neutered census (zero tokens) is vacuity, not green — the floor below reds it.
TOKENS="$(grep -oE '_ihdg_verdict "[a-z_]+"' "$LIB" | sed -E 's/.*"([a-z_]+)".*/\1/' | sort -u)"
N_TOKENS="$(printf '%s\n' "$TOKENS" | grep -c . || true)"
assert "the lib census is non-vacuous (>=10 tokens, got $N_TOKENS)" "[[ '$N_TOKENS' -ge 10 ]]"

# Expected mapping, evaluated with a PREFLIP flag so suppression cannot mask a
# token row: dark→satisfy, flag_armed→suppressed, everything else→refusal.
CV=0
while IFS= read -r tok; do
  [[ -n "$tok" ]] || continue
  case "$tok" in
    dark)       want="satisfy" ;;
    flag_armed) want="suppressed" ;;
    *)          want="refusal" ;;
  esac
  got="$(bash "$SUT" "$tok" "rolled-back")"
  CV=$((CV + 1))
  assert "census: lib token '$tok' -> $want (got '$got')" "[[ '$got' == '$want' ]]"
done <<< "$TOKENS"
assert "census dispatched every lib token (got $CV)" "[[ '$CV' -eq '$N_TOKENS' ]]"

# Every refusal-class lib token also has a LITERAL arm in the classifier's
# case table (Guard-2 row 1): deleting an arm falls through to `*)` — still
# `refusal`, but the token is no longer NAMED, which this grep census reds.
NV=0
while IFS= read -r tok; do
  [[ -n "$tok" ]] || continue
  NV=$((NV + 1))
  assert "named arm: '$tok' appears as a literal in the classifier" \
    "grep -qF '$tok' '$SUT'"
done <<< "$TOKENS"

echo "== suppression source =="
# The partition is the lib's own `_erg_flag_class` — the classifier sources the
# lib rather than re-listing flag values (a flag-vocabulary addition lands in
# both places via the lib).
assert "the classifier reuses _erg_flag_class (no re-typed flag set)" \
  "grep -qF '_erg_flag_class' '$SUT'"
assert "the classifier sources the dark-gate lib (override honored)" \
  "grep -qF 'INNGEST_HOST_DARK_GATE_LIB' '$SUT'"
# A classifier that cannot load the lib must not silently suppress: with a
# nonexistent lib path, an armed flag still yields refusal.
INNGEST_HOST_DARK_GATE_LIB="$FIXTURE_DIR/nonexistent-lib.sh"
export INNGEST_HOST_DARK_GATE_LIB
assert "unloadable lib fails closed: armed flag -> refusal, not suppressed" \
  "[[ \"\$(bash '$SUT' stale_row armed)\" == 'refusal' ]]"
unset INNGEST_HOST_DARK_GATE_LIB

echo "== workflow wiring (assembly, text-level) =="
assert "the workflow calls inngest_execute_registry_gate (never the retired host_dark_gate)" \
  "grep -qF 'inngest_execute_registry_gate' '$WF' && ! grep -qF 'inngest_host_dark_gate' '$WF'"
assert "the witness arm reads the streak artifact via monitor-streak-state.sh" \
  "grep -qF 'inngest-gate-witness-streak' '$WF'"
assert "the witness emits the #8080 verdict log line" \
  "grep -qF '#8080 gate-witness token=' '$WF'"
assert "the witness files under ci/inngest-gate-witness" \
  "grep -qF 'ci/inngest-gate-witness' '$WF'"
assert "the witness files action-required + priority/p2-medium" \
  "grep -qF 'label priority/p2-medium' '$WF'"
assert "the witness classifies via the extracted script (no inline second copy)" \
  "grep -qF 'scripts/inngest-gate-witness-classify.sh' '$WF'"
assert "a crashed witness is detected via steps.witness.OUTCOME" \
  "grep -qF \"steps.witness.outcome != 'success'\" '$WF'"

echo "== #13660 witness-family if: matrix (T-W2/T-W3, evaluated by gha-expr.py) =="
# Every witness-family `if:` is EVALUATED with the repo's Actions-expression interpreter over the
# steps as YAML parses them, not grep'd text: a consumer rewritten into a skip-unsafe shape, or a
# filer whose condition files under the wrong title, reddens a scenario.
EXPRLIB="$REPO_ROOT/plugins/soleur/test/lib/gha-expr.py"
# Reads "label<TAB>step<TAB>expected<TAB>ctx-json" rows; prints "label<TAB>got<TAB>expected". A step is
# found by its `id`, else by a `name` prefix, and must resolve to exactly one step of job `probe`.
if_eval() {
  python3 -I -c '
import sys, json, importlib.util, yaml
wf, lib = sys.argv[1], sys.argv[2]
sp = importlib.util.spec_from_file_location("gha_expr", lib); ge = importlib.util.module_from_spec(sp); sp.loader.exec_module(ge)
steps = yaml.safe_load(open(wf))["jobs"]["probe"]["steps"]
for line in sys.stdin:
    line = line.rstrip("\n")
    if not line:
        continue
    label, key, want, ctx = line.split("\t", 3)
    hits = [st for st in steps if st.get("id") == key or str(st.get("name", "")).startswith(key)]
    if len(hits) != 1:
        got = "__unresolved:%d" % len(hits)
    elif "if" not in hits[0]:
        got = "__noif"
    else:
        try:
            got = ge.evaluate("if", str(hits[0]["if"]), json.loads(ctx))
        except Exception as e:
            got = "__error:" + str(e).replace("\t", " ")
    print("%s\t%s\t%s" % (label, got, want))
' "$WF" "$EXPRLIB"
}
IFV=0
if_rows() {
  local label got want
  while IFS=$'\t' read -r label got want; do
    IFV=$((IFV + 1))
    assert "#13660 if: $label -> $want (got '$got')" "[[ '$got' == '$want' ]]"
  done < <(if_eval)
}
# The 11 witness-family steps. Producers by id; consumers by name prefix.
P_FETCH=witness-fetch; P_WIT=witness; P_SEAL=witness-seal; P_ASSERT=witness-assert; P_UPLOAD=witness-upload
F_REFUSAL='File or comment gate-witness refusal issue'
F_STORAGE='File or comment gate-witness storage-failure issue'
F_CRASH='Gate-witness consumer crashed'
X_REFUSAL='Auto-close gate-witness refusal issue'
X_STORAGE='Auto-close gate-witness storage-failure issue'
X_CRASH='Auto-close gate-witness crash issue'
# Anti-vacuity (Guard 2 row 10): every one of the 11 resolves to exactly one step that has an if:.
RESOLVED="$(for k in "$P_FETCH" "$P_WIT" "$P_SEAL" "$P_ASSERT" "$P_UPLOAD" "$F_REFUSAL" "$F_STORAGE" "$F_CRASH" "$X_REFUSAL" "$X_STORAGE" "$X_CRASH"; do
  printf 'r\t%s\tx\t{}\n' "$k"; done | if_eval | cut -f2 | grep -cvE '^__(unresolved|noif)' || true)"
assert "#13660 all 11 witness-family steps resolve by id/name with an if: (got $RESOLVED)" "[[ '$RESOLVED' -eq 11 ]]"

# Context builder: base main-ref, checkout success, job success; then key=value overrides.
ctx() {
  python3 -I -c '
import json, sys
c = {"github.ref": "refs/heads/main", "steps.checkout.outcome": "success"}
for kv in sys.argv[1:]:
    k, v = kv.split("=", 1)
    c[k] = None if v == "@null" else v
print(json.dumps(c))
' "$@"
}
OKSTORE=(steps.witness-fetch.outcome=success steps.witness-seal.outcome=success steps.witness-assert.outcome=success steps.witness-upload.outcome=success)
C_WS1="$(ctx steps.witness-fetch.outcome=failure steps.witness.outcome=success steps.witness-seal.outcome=success steps.witness-assert.outcome=failure steps.witness-upload.outcome=skipped steps.witness.outputs.action=suppressed steps.witness.outputs.flag=armed steps.witness.outputs.file_refusal=false __job_status=failure)"
C_WS2="$(ctx steps.witness-fetch.outcome=failure steps.witness.outcome=success steps.witness-seal.outcome=success steps.witness-assert.outcome=failure steps.witness-upload.outcome=skipped steps.witness.outputs.action=suppressed steps.witness.outputs.flag=done steps.witness.outputs.file_refusal=false __job_status=failure)"
C_WS3="$(ctx steps.witness-fetch.outcome=success steps.witness.outcome=failure steps.witness-seal.outcome=failure steps.witness-assert.outcome=success steps.witness-upload.outcome=skipped __job_status=failure)"
C_WR1="$(ctx "${OKSTORE[@]}" steps.witness.outcome=success steps.witness.outputs.action=refusal steps.witness.outputs.flag=rolled-back steps.witness.outputs.file_refusal=true)"
C_WR2="$(ctx "${OKSTORE[@]}" steps.witness.outcome=success steps.witness.outputs.action=refusal steps.witness.outputs.flag=rolled-back steps.witness.outputs.file_refusal=false)"
C_WD1="$(ctx "${OKSTORE[@]}" steps.witness.outcome=success steps.witness.outputs.action=suppressed steps.witness.outputs.flag=done steps.witness.outputs.file_refusal=false)"
C_WD2="$(ctx "${OKSTORE[@]}" steps.witness.outcome=success steps.witness.outputs.action=suppressed steps.witness.outputs.flag=armed steps.witness.outputs.file_refusal=false)"
C_WSAT="$(ctx "${OKSTORE[@]}" steps.witness.outcome=success steps.witness.outputs.action=satisfy steps.witness.outputs.flag=rolled-back steps.witness.outputs.file_refusal=false)"
C_WX1="$(ctx steps.witness-fetch.outcome=success steps.witness.outcome=failure steps.witness-seal.outcome=success steps.witness-assert.outcome=success steps.witness-upload.outcome=success steps.witness.outputs.action=refusal steps.witness.outputs.file_refusal=false __job_status=failure)"
# W-C1 / W-C2: checkout did not succeed. First the producers (their outcomes not yet set), then
# every consumer with every producer `skipped` and every output null.
C_C1_PRE="$(ctx steps.checkout.outcome=failure __job_status=failure)"
C_C2_PRE="$(ctx steps.checkout.outcome=cancelled __job_status=cancelled)"
SKIPPED=(steps.witness-fetch.outcome=skipped steps.witness.outcome=skipped steps.witness-seal.outcome=skipped steps.witness-assert.outcome=skipped steps.witness-upload.outcome=skipped)
C_C1="$(ctx steps.checkout.outcome=failure __job_status=failure "${SKIPPED[@]}")"
C_C2="$(ctx steps.checkout.outcome=cancelled __job_status=cancelled "${SKIPPED[@]}")"
# Guard 2 row 12 MUST-PASS (non-canonical): a refusal at streak 12 with the flag rolled-back. The
# file_refusal value is computed by the REAL helper, not typed here.
FR12="$(bash "$SUT" --file-refusal refusal 12)"
C_M12="$(ctx "${OKSTORE[@]}" steps.witness.outcome=success steps.witness.outputs.action=refusal steps.witness.outputs.flag=rolled-back steps.witness.outputs.streak=12 "steps.witness.outputs.file_refusal=$FR12")"
# #13660 review T3: exactly ONE storage step failing (witness success, flag armed so not done). Each
# must file the storage issue and must NOT close it — a clause dropped from either `||`/`&&` chain
# reddens exactly one of these.
WARMED=(steps.witness.outcome=success steps.witness.outputs.action=suppressed steps.witness.outputs.flag=armed steps.witness.outputs.file_refusal=false __job_status=failure)
C_SF_FETCH="$(ctx steps.witness-fetch.outcome=failure steps.witness-seal.outcome=success steps.witness-assert.outcome=success steps.witness-upload.outcome=success "${WARMED[@]}")"
C_SF_SEAL="$(ctx steps.witness-fetch.outcome=success steps.witness-seal.outcome=failure steps.witness-assert.outcome=success steps.witness-upload.outcome=success "${WARMED[@]}")"
C_SF_ASSERT="$(ctx steps.witness-fetch.outcome=success steps.witness-seal.outcome=success steps.witness-assert.outcome=failure steps.witness-upload.outcome=success "${WARMED[@]}")"
C_SF_UPLOAD="$(ctx steps.witness-fetch.outcome=success steps.witness-seal.outcome=success steps.witness-assert.outcome=success steps.witness-upload.outcome=failure "${WARMED[@]}")"
# action=refusal at flag done (unreachable from the classifier, which suppresses at done — but the
# close keys on action AND flag, so a refusal must never close the refusal issue).
C_RD="$(ctx "${OKSTORE[@]}" steps.witness.outcome=success steps.witness.outputs.action=refusal steps.witness.outputs.flag=done steps.witness.outputs.file_refusal=false)"
# #13660 review W12(b): a failed fetch still uploads when the seal verdict is `pass` (seal forces 0),
# never otherwise. Keyed on seal_verdict (R5): suppressed at done (pass) uploads; a held suppression
# (broken) does not.
C_UP_SAT="$(ctx steps.witness-fetch.outcome=failure steps.witness.outcome=success steps.witness-seal.outcome=success steps.witness.outputs.action=satisfy steps.witness.outputs.seal_verdict=pass steps.witness.outputs.flag=rolled-back __job_status=failure)"
C_UP_REF="$(ctx steps.witness-fetch.outcome=failure steps.witness.outcome=success steps.witness-seal.outcome=success steps.witness.outputs.action=refusal steps.witness.outputs.seal_verdict=transient steps.witness.outputs.flag=rolled-back __job_status=failure)"
C_UP_DONE="$(ctx steps.witness-fetch.outcome=failure steps.witness.outcome=success steps.witness-seal.outcome=success steps.witness.outputs.action=suppressed steps.witness.outputs.seal_verdict=pass steps.witness.outputs.flag=done __job_status=failure)"
C_UP_HELD="$(ctx steps.witness-fetch.outcome=failure steps.witness.outcome=success steps.witness-seal.outcome=success steps.witness.outputs.action=suppressed steps.witness.outputs.seal_verdict=broken steps.witness.outputs.flag=armed __job_status=failure)"

if_rows <<EOF
W-S1 storage failure + witness ok: storage filer	$F_STORAGE	true	$C_WS1
W-S1 storage failure + witness ok: refusal filer	$F_REFUSAL	false	$C_WS1
W-S1 storage failure: storage close	$X_STORAGE	false	$C_WS1
W-S2 storage failure + flag done: storage filer	$F_STORAGE	false	$C_WS2
W-S2 storage failure + flag done: refusal close	$X_REFUSAL	true	$C_WS2
W-S2 storage failure + flag done: storage close (retired)	$X_STORAGE	true	$C_WS2
W-S3 witness crash + seal failure: storage filer	$F_STORAGE	false	$C_WS3
W-S3 witness crash + seal failure: crash filer	$F_CRASH	true	$C_WS3
W-S3 witness crash: crash close	$X_CRASH	false	$C_WS3
W-R1 file_refusal=true: refusal filer	$F_REFUSAL	true	$C_WR1
W-R1 file_refusal=true: storage filer	$F_STORAGE	false	$C_WR1
W-R2 file_refusal=false + action refusal: refusal filer	$F_REFUSAL	false	$C_WR2
W-R2 action refusal: refusal close	$X_REFUSAL	false	$C_WR2
W-D1 suppressed + done: refusal close	$X_REFUSAL	true	$C_WD1
W-D2 suppressed + armed: refusal close	$X_REFUSAL	false	$C_WD2
W-SAT satisfy: refusal close	$X_REFUSAL	true	$C_WSAT
W-H1 all four storage steps success: storage close	$X_STORAGE	true	$C_WD2
W-H2 witness success: crash close	$X_CRASH	true	$C_WD2
W-X1 witness failure after a good checkout: crash filer	$F_CRASH	true	$C_WX1
W-X1 witness failure: storage filer	$F_STORAGE	false	$C_WX1
W-M12 must-PASS refusal at streak 12, flag rolled-back: refusal filer	$F_REFUSAL	true	$C_M12
W-M12 must-PASS: storage filer	$F_STORAGE	false	$C_M12
W-C1 checkout failure: witness-fetch	$P_FETCH	false	$C_C1_PRE
W-C1 checkout failure: witness	$P_WIT	false	$C_C1_PRE
W-C1 checkout failure: witness-seal	$P_SEAL	false	$C_C1_PRE
W-C1 checkout failure: witness-assert	$P_ASSERT	false	$C_C1_PRE
W-C1 checkout failure: witness-upload	$P_UPLOAD	false	$C_C1_PRE
W-C1 producers skipped: refusal filer	$F_REFUSAL	false	$C_C1
W-C1 producers skipped: storage filer	$F_STORAGE	false	$C_C1
W-C1 producers skipped: crash filer	$F_CRASH	false	$C_C1
W-C1 producers skipped: refusal close	$X_REFUSAL	false	$C_C1
W-C1 producers skipped: storage close	$X_STORAGE	false	$C_C1
W-C1 producers skipped: crash close	$X_CRASH	false	$C_C1
W-C2 checkout cancelled: witness	$P_WIT	false	$C_C2_PRE
W-C2 checkout cancelled: witness-fetch	$P_FETCH	false	$C_C2_PRE
W-C2 producers skipped (cancelled): refusal filer	$F_REFUSAL	false	$C_C2
W-C2 producers skipped (cancelled): storage filer	$F_STORAGE	false	$C_C2
W-C2 producers skipped (cancelled): crash filer	$F_CRASH	false	$C_C2
W-C2 producers skipped (cancelled): refusal close	$X_REFUSAL	false	$C_C2
W-C2 producers skipped (cancelled): storage close	$X_STORAGE	false	$C_C2
W-C2 producers skipped (cancelled): crash close	$X_CRASH	false	$C_C2
W-SF1 only fetch failed: storage filer	$F_STORAGE	true	$C_SF_FETCH
W-SF1 only fetch failed: storage close	$X_STORAGE	false	$C_SF_FETCH
W-SF2 only seal failed: storage filer	$F_STORAGE	true	$C_SF_SEAL
W-SF2 only seal failed: storage close	$X_STORAGE	false	$C_SF_SEAL
W-SF3 only assert failed: storage filer	$F_STORAGE	true	$C_SF_ASSERT
W-SF3 only assert failed: storage close	$X_STORAGE	false	$C_SF_ASSERT
W-SF4 only upload failed: storage filer	$F_STORAGE	true	$C_SF_UPLOAD
W-SF4 only upload failed: storage close	$X_STORAGE	false	$C_SF_UPLOAD
W-RD action refusal + flag done: refusal close	$X_REFUSAL	false	$C_RD
W-UP1 fetch failed + satisfy (seal pass) + seal ok: upload	$P_UPLOAD	true	$C_UP_SAT
W-UP2 fetch failed + refusal (seal transient) + seal ok: upload	$P_UPLOAD	false	$C_UP_REF
W-UP3 fetch failed + suppressed at done (seal pass) + seal ok: upload	$P_UPLOAD	true	$C_UP_DONE
W-UP4 fetch failed + suppressed held (seal broken) + seal ok: upload	$P_UPLOAD	false	$C_UP_HELD
EOF
assert "#13660 witness if: matrix rows dispatched (got $IFV)" "[[ '$IFV' -eq 54 ]]"
assert "#13660 the must-PASS row's file_refusal came from the real helper (got '$FR12')" "[[ '$FR12' == 'true' ]]"
# HARNESS CANARY (Guard 2 row 11): a wrong expectation must FAIL, then subtract.
_I_P=$PASS; _I_F=$FAIL
if_rows <<EOF
harness canary: a wrong expectation MUST fail (expected FAIL below)	$F_STORAGE	false	$C_WS1
EOF
if [[ "$FAIL" -ne $((_I_F + 1)) || "$PASS" -ne "$_I_P" ]]; then
  echo "  FATAL: if_rows does not compare against the evaluated if: — every if: row is void."
  exit 2
fi
FAIL=$((FAIL - 1))
echo "  (if_rows harness canary OK — deliberate FAIL above is expected and subtracted)"

echo "== #13660 producer gate and consumer shapes (AC5, CTO ruling R2) =="
# Over the YAML: (1) the six producers each carry the literal checkout conjunct; (2) every
# steps.<id> referenced ANYWHERE in a job-probe step — its if:, every env: and with: value, and its
# comment-stripped run: (#13660 review T5: a typo'd id in an env: reads as an empty string, silently)
# — names a step declared in job probe, and `checkout` is
# the probe job's own; (3) no named consumer (the 6 witness consumers + the dedicated step's 5) uses
# failure(), or `steps.X.outcome != 'success'` without `steps.X.outcome != 'skipped'`. Each check
# prints its offenders, so an empty list is the pass and the counts are non-vacuity pins.
SHAPE="$(python3 -I -c '
import re, sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["probe"]["steps"]
ids = {st.get("id") for st in steps if st.get("id")}
def find(k):
    h = [st for st in steps if st.get("id") == k or str(st.get("name", "")).startswith(k)]
    return h[0] if len(h) == 1 else None
producers = ["dedicated", "witness-fetch", "witness", "witness-seal", "witness-assert", "witness-upload"]
consumers = ["File or comment gate-witness refusal issue", "File or comment gate-witness storage-failure issue",
             "Gate-witness consumer crashed", "Auto-close gate-witness refusal issue",
             "Auto-close gate-witness storage-failure issue", "Auto-close gate-witness crash issue",
             "Note the known brake", "File or comment dedicated-host issue",
             "Dedicated-host consumer crashed", "Auto-close dedicated-host issue",
             "Auto-close dedicated-host consumer-broken issue"]
bad_p = [p for p in producers if find(p) is None or "steps.checkout.outcome == '"'"'success'"'"'" not in str(find(p).get("if", ""))]
refs, undeclared = 0, []
for st in steps:
    texts = [str(st.get("if", ""))]
    for k in ("env", "with"):
        texts += [str(v) for v in (st.get(k) or {}).values()]
    texts.append("\n".join(l for l in str(st.get("run") or "").split("\n") if not re.match(r"^\s*#", l)))
    for t in texts:
        for ref in re.findall(r"steps\.([A-Za-z0-9_-]+)\.", t):
            refs += 1
            if ref not in ids:
                undeclared.append(ref)
bad_c, ncons = [], 0
for c in consumers:
    st = find(c)
    if st is None:
        bad_c.append("unresolved:" + c); continue
    ncons += 1
    e = str(st.get("if", ""))
    if "failure()" in e:
        bad_c.append(c + ":failure()")
    for x in re.findall(r"steps\.([A-Za-z0-9_-]+)\.outcome != '"'"'success'"'"'", e):
        if ("steps.%s.outcome != '"'"'skipped'"'"'" % x) not in e:
            bad_c.append(c + ":" + x)
chk = find("checkout")
print("producers_bad=%s" % ",".join(bad_p))
print("refs=%d" % refs)
print("undeclared=%s" % ",".join(sorted(set(undeclared))))
print("checkout_is_probe_step=%s" % ("yes" if chk is not None and str(chk.get("uses", "")).startswith("actions/checkout@") else "no"))
print("consumers=%d" % ncons)
print("consumers_bad=%s" % ",".join(bad_c))
' "$WF")"
shape_val() { grep -E "^$1=" <<<"$SHAPE" | cut -d= -f2-; }
assert "#13660 every one of the six producers carries steps.checkout.outcome == 'success' (offenders: '$(shape_val producers_bad)')" \
  "[[ -z \"\$(shape_val producers_bad)\" && -n \"\$SHAPE\" ]]"
assert "#13660 every steps.<id> in a job-probe if:/env:/with:/run: is declared in job probe (refs $(shape_val refs), undeclared: '$(shape_val undeclared)')" \
  "[[ -z \"\$(shape_val undeclared)\" && \"\$(shape_val refs)\" -ge 90 ]]"
assert "#13660 steps.checkout names the probe job's own actions/checkout step" "[[ \"\$(shape_val checkout_is_probe_step)\" == yes ]]"
assert "#13660 no named consumer uses failure() or a skip-unsafe != 'success' (consumers $(shape_val consumers), offenders: '$(shape_val consumers_bad)')" \
  "[[ -z \"\$(shape_val consumers_bad)\" && \"\$(shape_val consumers)\" -eq 11 ]]"

echo "== #13660 text pins (T-W5..T-W7) =="
step_range() { # $1 = name prefix; prints the step from its `- name:` line to the next step
  awk -v n="      - name: $1" 'index($0, n) == 1 {f=1; print; next} f && /^      - /{exit} f' "$WF"
}
REFUSAL_STEP="$(step_range "$F_REFUSAL")"
# Count-based (a negated grep folds a rc 2 into "no match"); the positive pair proves the range is real.
N_STORE_CLAUSE="$(grep -c 'or the streak store failed' <<<"$REFUSAL_STEP" || true)"
N_REFUSAL_TITLE="$(grep -cF 'TITLE="[ci/inngest-gate-witness] execute-gate unsatisfiable by cron"' <<<"$REFUSAL_STEP" || true)"
assert "#13660 the refusal filer no longer says 'or the streak store failed' (count $N_STORE_CLAUSE; its title in range: $N_REFUSAL_TITLE)" \
  "[[ '$N_STORE_CLAUSE' -eq 0 && '$N_REFUSAL_TITLE' -eq 1 ]]"
assert "#13660 the refusal filer's if: is exactly the file_refusal form" \
  "grep -qxF \"        if: always() && github.ref == 'refs/heads/main' && steps.witness.outputs.file_refusal == 'true'\" <<<\"\$REFUSAL_STEP\""
N_STORAGE_TITLE_FILER="$(step_range "$F_STORAGE" | grep -cxF '          TITLE="[ci/inngest-gate-witness] streak storage failed"' || true)"
N_STORAGE_TITLE_CLOSE="$(step_range "$X_STORAGE" | grep -cF 'streak storage failed' || true)"
assert "#13660 the storage title is a literal TITLE= in its filer and is matched by its close ($N_STORAGE_TITLE_FILER/$N_STORAGE_TITLE_CLOSE)" \
  "[[ '$N_STORAGE_TITLE_FILER' -eq 1 && '$N_STORAGE_TITLE_CLOSE' -ge 1 ]]"
N_CRASH_TITLE_FILER="$(step_range "$F_CRASH" | grep -cxF '          TITLE="[ci/inngest-gate-witness] witness consumer is broken"' || true)"
N_CRASH_TITLE_CLOSE="$(step_range "$X_CRASH" | grep -cF 'witness consumer is broken' || true)"
assert "#13660 the crash title is a literal TITLE= in its filer and is matched by the crash close ($N_CRASH_TITLE_FILER/$N_CRASH_TITLE_CLOSE)" \
  "[[ '$N_CRASH_TITLE_FILER' -eq 1 && '$N_CRASH_TITLE_CLOSE' -ge 1 ]]"
# T-W7: the threshold is the helper's, with the fallback on the assignment itself (bash -e cannot
# abort the witness before its outputs are written).
assert "#13660 the witness computes file_refusal via --file-refusal with the fallback on the same assignment" \
  "grep -qF 'FILE_REFUSAL=\"\$(bash \"\$GITHUB_WORKSPACE/scripts/inngest-gate-witness-classify.sh\" --file-refusal \"\$ACTION\" \"\$NEW_STREAK\")\" || { FILE_REFUSAL_RC=\$?; FILE_REFUSAL=false; }' '$WF'"
assert "#13660 the workflow no longer tests the streak threshold inside an if:" \
  "[[ \$(grep -cE '^ *if: .*steps\\.witness\\.outputs\\.streak' '$WF') -eq 0 ]]"

echo "== #13660 bodies, EXECUTED (T-W4, T-W4b) =="
extract_run() { # $1 = name prefix; prints the de-indented run: body of that step
  step_range "$1" | awk '/^        run: \|$/{g=1; next} g' | sed 's/^          //'
}
REFUSALS="$FIXTURE_DIR/refusals"; : > "$REFUSALS"
mkdir -p "$FIXTURE_DIR/bin"
# A strict gh stub: label create, issue list (served from $STUB_GH_ISSUES under the asked label, --jq
# applied the way gh does), issue create/comment/close/edit (recorded with title and body), and the
# storage filer's exact body read (issue view, failing with $STUB_GH_VIEW_RC). Anything else is refused
# with exit 64 and logged; the suite asserts that log is empty.
cat > "$FIXTURE_DIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
refuse() { printf 'gh: unmodeled argv: %s\n' "$*" >> "$STUB_REFUSALS"; exit 64; }
verb="${1:-} ${2:-}"
case "$verb" in
  "label create") exit 0 ;;
  "issue list")
    shift 2; repo=""; label=""; state=""; json=""; q=""
    while [[ $# -gt 0 ]]; do
      [[ $# -ge 2 ]] || refuse "issue list ... $*"
      case "$1" in
        --repo) repo="$2" ;; --label) label="$2" ;; --state) state="$2" ;; --limit) : ;;
        --json) json="$2" ;; --jq) q="$2" ;; *) refuse "issue list ... $*" ;;
      esac
      shift 2
    done
    [[ "$repo" == "$STUB_GH_REPO" && -n "$label" && "$state" == open && -n "$json" ]] || refuse "issue list repo=$repo label=$label"
    # Only the --json keys asked for are served (as gh does), so a lookup that drops `title` sees null.
    out="$(jq -c --arg l "$label" --arg j "$json" '($j | split(",")) as $k | [.[] | select(.labels | index($l)) | with_entries(select(.key as $x | $k | index($x)))]' "$STUB_GH_ISSUES")"
    if [[ -n "$q" ]]; then jq -r "$q" <<<"$out"; else printf '%s\n' "$out"; fi
    exit 0 ;;
  "issue create"|"issue comment"|"issue close"|"issue edit")
    title=""; body=""; num=""; a=("$@")
    for ((i = 2; i < ${#a[@]}; i++)); do
      case "${a[i]}" in
        --title) title="${a[i+1]}" ;; --body|--comment) body="${a[i+1]}" ;;
        *) [[ "${a[i]}" =~ ^[0-9]+$ && "${a[i-1]}" != --* ]] && num="${a[i]}" ;;
      esac
    done
    # The number is recorded only when there is one (comment/close), so a create line is unchanged.
    printf '=== %s%s title=%s\n%s\n' "$verb" "${num:+ num=$num}" "$title" "$body" >> "$STUB_GH_BODIES"
    exit 0 ;;
  "issue view")
    num="${3:-}"; [[ "$num" =~ ^[0-9]+$ ]] || refuse "$@"
    [[ "$*" == "issue view $num --repo $STUB_GH_REPO --json body --jq .body" ]] || refuse "$@"
    if [[ "${STUB_GH_VIEW_RC:-0}" != 0 ]]; then echo "HTTP 502: stubbed failure" >&2; exit "$STUB_GH_VIEW_RC"; fi
    jq -r --argjson n "$num" '[.[] | select(.number == $n)][0].body // ""' "$STUB_GH_ISSUES"
    exit 0 ;;
esac
refuse "$@"
STUB
chmod +x "$FIXTURE_DIR/bin/gh"
GH_REPO_FX="example-org/example-repo"
STORAGE_BODY="$FIXTURE_DIR/storage-body.sh"; extract_run "$F_STORAGE" > "$STORAGE_BODY"
STORAGE_N=$(wc -l < "$STORAGE_BODY" | tr -d '[:space:]')
assert "#13660 the storage filer's run body extracted non-vacuously (>15 lines, got $STORAGE_N)" "[[ '$STORAGE_N' -gt 15 ]]"
SF_RC=0; SF_OUT=""; SF_BODIES=""
run_storage() { # $1 = open-issues JSON; env overrides via the rest (KEY=VAL)
  local issues="$1"; shift
  SF_OUT="$(mktemp "$FIXTURE_DIR/sf-out.XXXX")"; SF_BODIES="$(mktemp "$FIXTURE_DIR/sf-bodies.XXXX")"; SF_RC=0
  ( export GH_TOKEN=x GH_REPO="$GH_REPO_FX" TOKEN=stale_row FLAG=armed RUN_URL=https://example.invalid/run/9
    export FETCH_OUTCOME=success SEAL_OUTCOME=success ASSERT_OUTCOME=success UPLOAD_OUTCOME=success
    for kv in "$@"; do export "${kv?}"; done
    export STUB_GH_REPO="$GH_REPO_FX" STUB_GH_ISSUES="$issues" STUB_GH_BODIES="$SF_BODIES" STUB_REFUSALS="$REFUSALS"
    export PATH="$FIXTURE_DIR/bin:$PATH"
    bash --noprofile --norc -eo pipefail "$STORAGE_BODY" ) >"$SF_OUT" 2>&1 || SF_RC=$?
}
ISSUES_NONE="$FIXTURE_DIR/issues-none.json"; printf '[]\n' > "$ISSUES_NONE"
ISSUES_REFUSAL="$FIXTURE_DIR/issues-refusal.json"
printf '[{"number":21,"title":"[ci/inngest-gate-witness] execute-gate unsatisfiable by cron","labels":["ci/inngest-gate-witness","action-required"]}]\n' > "$ISSUES_REFUSAL"
ISSUES_STORAGE="$FIXTURE_DIR/issues-storage.json"
printf '[{"number":21,"title":"[ci/inngest-gate-witness] execute-gate unsatisfiable by cron","labels":["ci/inngest-gate-witness"]},{"number":22,"title":"[ci/inngest-gate-witness] streak storage failed","labels":["ci/inngest-gate-witness"]}]\n' > "$ISSUES_STORAGE"
run_storage "$ISSUES_NONE" FETCH_OUTCOME=failure ASSERT_OUTCOME=failure UPLOAD_OUTCOME=skipped
SB="$(cat "$SF_BODIES")"
assert "#13660 storage filer EXECUTED: gh issue create with the storage title (rc $SF_RC)" \
  "[[ \$(grep -cxF '=== issue create title=[ci/inngest-gate-witness] streak storage failed' <<<\"\$SB\") -eq 1 && '$SF_RC' -eq 0 ]]"
assert "#13660 …the body names the failed steps witness-fetch and witness-assert and the auto-close condition" \
  "grep -qF 'witness-fetch' <<<\"\$SB\" && grep -qF 'witness-assert' <<<\"\$SB\" && grep -qF 'auto-closes on the next watchdog run whose four streak steps' <<<\"\$SB\""
# #13660 review W7: the remedy is split by cause (monitor-streak-state.sh: an unreadable store is fatal
# under either bootstrap value; only an unusable newest artifact is discarded by bootstrap=true).
assert "#13660 …the remedy is cause-split: bootstrap=true does not help a listing/download failure, and reseeds (streak to 0) only an unusable artifact" \
  "grep -qF 'failed **listing or downloading** the artifact (the artifact API, or the token): \`bootstrap=true\` does **not** help' <<<\"\$SB\" && grep -qF '**newest streak artifact itself is unusable** (not an archive, wrong member, malformed value) does \`gh workflow run scheduled-inngest-health.yml --ref main -f bootstrap=true\` reseed it. That discards the artifact and resets the refusal streak to 0.' <<<\"\$SB\" && [[ \$(grep -c 'still open after 1 hour' <<<\"\$SB\") -eq 0 ]]"
assert "#13660 …the body names neither witness-seal nor witness-upload, and never says 'consecutive'" \
  "[[ \$(grep -cE 'witness-seal|witness-upload|consecutive' <<<\"\$SB\") -eq 0 ]]"
assert "#13660 …and emits ::error::#13660 gate-witness streak storage failed (steps: witness-fetch, witness-assert)" \
  "grep -qF '::error::#13660 gate-witness streak storage failed (steps: witness-fetch, witness-assert)' '$SF_OUT'"
run_storage "$ISSUES_REFUSAL" SEAL_OUTCOME=failure
SB="$(cat "$SF_BODIES")"
assert "#13660 storage filer EXECUTED facing an open REFUSAL issue: still gh issue create, no comment (title filter)" \
  "[[ \$(grep -c '^=== issue create title=\[ci/inngest-gate-witness\] streak storage failed\$' <<<\"\$SB\") -eq 1 && \$(grep -c '^=== issue comment' <<<\"\$SB\") -eq 0 ]]"
assert "#13660 …and names only witness-seal" \
  "grep -qF 'witness-seal' <<<\"\$SB\" && [[ \$(grep -cE 'witness-(fetch|assert|upload)' <<<\"\$SB\") -eq 0 ]]"
run_storage "$ISSUES_STORAGE" UPLOAD_OUTCOME=failure
SB="$(cat "$SF_BODIES")"
assert "#13660 storage filer EXECUTED facing an open STORAGE issue: comments, no create" \
  "[[ \$(grep -c '^=== issue comment' <<<\"\$SB\") -eq 1 && \$(grep -c '^=== issue create' <<<\"\$SB\") -eq 0 ]]"
# E4: comment only when the failed-step set (the body's first line) changes; edit every run. #22 last
# reported witness-seal alone.
ISSUES_STORAGE_SEAL="$FIXTURE_DIR/issues-storage-seal.json"
printf '[{"number":22,"title":"[ci/inngest-gate-witness] streak storage failed","labels":["ci/inngest-gate-witness"],"body":"failed step(s): `witness-seal`\\n\\nolder body"}]\n' > "$ISSUES_STORAGE_SEAL"
run_storage "$ISSUES_STORAGE_SEAL" SEAL_OUTCOME=failure
SB="$(cat "$SF_BODIES")"
assert "#13660 storage filer EXECUTED, same failed set (witness-seal): no comment, one edit of #22, the ::notice:: (rc $SF_RC)" \
  "[[ \$(grep -c '^=== issue comment' <<<\"\$SB\") -eq 0 && \$(grep -c '^=== issue edit num=22 ' <<<\"\$SB\") -eq 1 && \$(grep -c '^=== issue ' <<<\"\$SB\") -eq 1 && '$SF_RC' -eq 0 ]] && grep -qF '::notice::#13660 storage-failure issue #22 already reports failed step(s) witness-seal; no comment' '$SF_OUT'"
run_storage "$ISSUES_STORAGE_SEAL" FETCH_OUTCOME=failure SEAL_OUTCOME=failure
SB="$(cat "$SF_BODIES")"
assert "#13660 storage filer EXECUTED, a different failed set (witness-fetch, witness-seal): one comment and one edit of #22, the new set first (rc $SF_RC)" \
  "[[ \$(grep -c '^=== issue comment num=22 ' <<<\"\$SB\") -eq 1 && \$(grep -c '^=== issue edit num=22 ' <<<\"\$SB\") -eq 1 && '$SF_RC' -eq 0 ]] && grep -qxF 'failed step(s): \`witness-fetch, witness-seal\`' < <(grep -A1 -F '=== issue edit num=22 ' <<<\"\$SB\")"
run_storage "$ISSUES_STORAGE_SEAL" SEAL_OUTCOME=failure STUB_GH_VIEW_RC=1
# shellcheck disable=SC2034  # read inside the assert eval string below
SB="$(cat "$SF_BODIES")"
assert "#13660 storage filer EXECUTED, the body read fails: comments and edits #22 anyway, and warns (rc $SF_RC)" \
  "[[ \$(grep -c '^=== issue comment num=22 ' <<<\"\$SB\") -eq 1 && \$(grep -c '^=== issue edit num=22 ' <<<\"\$SB\") -eq 1 && '$SF_RC' -eq 0 ]] && grep -qF '::warning::#13660 could not read issue #22 body (rc=1); commenting anyway' '$SF_OUT'"

# E16: the refusal and crash filers' title-filtered dedupe, EXECUTED. #22 (storage, listed NEWEST) sits
# under the same label as #21 (refusal): the refusal filer must comment on #21 only, and the crash filer
# (no crash issue open) must file its own title — neither ever touches #22.
ISSUES_STORAGE_FIRST="$FIXTURE_DIR/issues-storage-first.json"
printf '[{"number":22,"title":"[ci/inngest-gate-witness] streak storage failed","labels":["ci/inngest-gate-witness"]},{"number":21,"title":"[ci/inngest-gate-witness] execute-gate unsatisfiable by cron","labels":["ci/inngest-gate-witness"]}]\n' > "$ISSUES_STORAGE_FIRST"
WS_RC=0; WS_BODIES=""
run_wstep() { # $1 = step name prefix; $2 = issues JSON; then KEY=VAL env overrides
  local body="$FIXTURE_DIR/wstep-body.sh" issues="$2" name="$1"; shift 2
  extract_run "$name" > "$body"
  WS_BODIES="$(mktemp "$FIXTURE_DIR/ws-bodies.XXXX")"; WS_RC=0
  ( export GH_TOKEN=x GH_REPO="$GH_REPO_FX" RUN_URL=https://example.invalid/run/9
    for kv in "$@"; do export "${kv?}"; done
    export STUB_GH_REPO="$GH_REPO_FX" STUB_GH_ISSUES="$issues" STUB_GH_BODIES="$WS_BODIES" STUB_REFUSALS="$REFUSALS"
    export PATH="$FIXTURE_DIR/bin:$PATH"
    bash --noprofile --norc -eo pipefail "$body" ) >/dev/null 2>&1 || WS_RC=$?
}
run_wstep "$F_REFUSAL" "$ISSUES_STORAGE_FIRST" TOKEN=stale_row FLAG=rolled-back STREAK=8
assert "#8080 refusal filer EXECUTED beside a newer storage issue: comments on #21 only, never #22, no create (rc $WS_RC)" \
  "[[ \$(grep -c '^=== issue comment num=21 ' '$WS_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$WS_BODIES') -eq 1 && '$WS_RC' -eq 0 ]]"
run_wstep "$F_CRASH" "$ISSUES_STORAGE_FIRST" WITNESS_OUTCOME=failure CRASH_REASON=unknown
assert "#8080 crash filer EXECUTED beside a storage and a refusal issue: files its own title, comments on neither (rc $WS_RC)" \
  "[[ \$(grep -cxF '=== issue create title=[ci/inngest-gate-witness] witness consumer is broken' '$WS_BODIES') -eq 1 && \$(grep -c '^=== issue ' '$WS_BODIES') -eq 1 && '$WS_RC' -eq 0 ]]"

# T-W4b: the witness body with a --file-refusal helper that prints a TOKEN (the `*)` misdispatch).
# The step must still write every output (seal needs its verdict), then fail LOUDLY so the crash
# filer reports it (cq-silent-fallback-must-mirror-to-sentry).
WIT_BODY="$FIXTURE_DIR/witness-body.sh"
awk '/^        id: witness$/{f=1; next} f && /^      - /{exit} f' "$WF" | awk '/^        run: \|$/{g=1; next} g' | sed 's/^          //' > "$WIT_BODY"
WIT_N=$(wc -l < "$WIT_BODY" | tr -d '[:space:]')
assert "#13660 the witness step's run body extracted non-vacuously (>60 lines, got $WIT_N)" "[[ '$WIT_N' -gt 60 ]]"
WIT_WS="$FIXTURE_DIR/wit-ws"; mkdir -p "$WIT_WS/scripts/lib" "$WIT_WS/tests/scripts/lib"
# The gate lib is stubbed: the gate call is not under test here. It answers $STUB_GATE_TOKEN.
# With $STUB_GATE_FLAG set it also writes `flag=<value>` to the --emit-file, the witness's first flag source.
cat > "$WIT_WS/tests/scripts/lib/inngest-host-dark-gate.sh" <<'STUB'
INNGEST_PROBE_ROW_JQ='def inngest_probe_row: false;'
inngest_execute_registry_gate() {
  local ef=""
  while [[ $# -gt 0 ]]; do if [[ "$1" == --emit-file ]]; then ef="${2:-}"; fi; shift; done
  if [[ -n "${STUB_GATE_FLAG:-}" && -n "$ef" ]]; then printf 'flag=%s\n' "$STUB_GATE_FLAG" >> "$ef"; fi
  echo "${STUB_GATE_TOKEN:-dark}"
}
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$WIT_WS/scripts/betterstack-query.sh"
WIT_RC=0; WIT_OUT=""; WIT_LOG=""
WIT_STREAK="$FIXTURE_DIR/wit-state/streak"
run_witness() { # $1 = classifier mode (real | token-helper); $2 = gate token; $3 = PRIOR; $4 = gate flag (optional)
  WIT_OUT="$(mktemp "$FIXTURE_DIR/wit-out.XXXX")"; WIT_LOG="$(mktemp "$FIXTURE_DIR/wit-log.XXXX")"; WIT_RC=0
  rm -f "$WIT_STREAK"  # each run starts from a fresh runner: no state file until fetch/witness write one
  if [[ "$1" == real ]]; then cp "$SUT" "$WIT_WS/scripts/inngest-gate-witness-classify.sh"
  else printf '#!/usr/bin/env bash\necho refusal\n' > "$WIT_WS/scripts/inngest-gate-witness-classify.sh"; fi
  ( export GITHUB_OUTPUT="$WIT_OUT" GITHUB_WORKSPACE="$WIT_WS" STUB_GATE_TOKEN="$2" PRIOR="$3" STUB_GATE_FLAG="${4:-}"
    export INNGEST_HOST_DARK_GATE_LIB="$LIB" STREAK_FILE="$WIT_STREAK"
    export BETTERSTACK_QUERY_HOST=x BETTERSTACK_QUERY_USERNAME=x BETTERSTACK_QUERY_PASSWORD=x
    export DEDICATED_HOST=soleur-inngest DEDICATED_HOST_NAME=soleur-inngest-prd
    bash --noprofile --norc -eo pipefail "$WIT_BODY" ) >"$WIT_LOG" 2>&1 || WIT_RC=$?
}
wout() { grep -E "^$1=" "$WIT_OUT" 2>/dev/null | tail -1 | cut -d= -f2-; }
run_witness token-helper dark 0
assert "#13660 witness EXECUTED with a token-printing helper: exits 1 (got $WIT_RC)" "[[ '$WIT_RC' -eq 1 ]]"
assert "#13660 …emits ::error::#13660 file-refusal helper failed" "grep -qF '::error::#13660 file-refusal helper failed' '$WIT_LOG'"
assert "#13660 …still writes file_refusal=false and action= and seal_verdict= (got '$(wout file_refusal)'/'$(wout action)'/'$(wout seal_verdict)')" \
  "[[ \"\$(wout file_refusal)\" == false && -n \"\$(wout action)\" && -n \"\$(wout seal_verdict)\" ]]"
run_witness real stale_row 7
assert "#13660 witness EXECUTED with the real helper: refusal at streak 8 writes file_refusal=true, rc 0 (got '$(wout file_refusal)', streak '$(wout streak)', rc $WIT_RC)" \
  "[[ \"\$(wout file_refusal)\" == true && \"\$(wout streak)\" == 8 && '$WIT_RC' -eq 0 ]]"
run_witness real stale_row 6
assert "#13660 witness EXECUTED with the real helper: refusal at streak 7 writes file_refusal=false, rc 0 (got '$(wout file_refusal)', rc $WIT_RC)" \
  "[[ \"\$(wout file_refusal)\" == false && '$WIT_RC' -eq 0 ]]"
# The REAL carrier's seal, run on the witness's own state file and seal_verdict (monitor-streak contract).
STREAK_SH="$REPO_ROOT/scripts/monitor-streak-state.sh"
SEAL_RC=0
run_seal() { # $1 = VERDICT, $2 = RESTORED
  SEAL_RC=0
  ( export STREAK_FILE="$WIT_STREAK" VERDICT="$1" RESTORED="$2"; bash "$STREAK_SH" seal ) >/dev/null 2>&1 || SEAL_RC=$?
}
# #13660 review W12(a): at flag done the witness is retired AND so is its streak — suppressed writes
# streak 0 with seal_verdict=pass, and the real seal stores 0 (a later rollback starts from zero).
run_witness real host_serving 5 done
run_seal "$(wout seal_verdict)" 5
assert "#13660 witness EXECUTED at flag done: suppressed, streak 0, seal_verdict pass, and the real seal stores 0 (got '$(wout action)'/'$(wout streak)'/'$(wout seal_verdict)', seal rc $SEAL_RC, file '$(cat "$WIT_STREAK" 2>/dev/null)')" \
  "[[ \"\$(wout action)\" == suppressed && \"\$(wout streak)\" == 0 && \"\$(wout seal_verdict)\" == pass && '$SEAL_RC' -eq 0 && \"\$(cat '$WIT_STREAK')\" == 0 && '$WIT_RC' -eq 0 ]]"
# Control: an armed (not done) suppression still HOLDS the streak — seal_verdict broken keeps 5.
run_witness real host_serving 5 armed
run_seal "$(wout seal_verdict)" 5
assert "#13660 witness EXECUTED at flag armed: suppressed, streak HELD at 5 via seal_verdict broken (got '$(wout streak)'/'$(wout seal_verdict)', file '$(cat "$WIT_STREAK" 2>/dev/null)')" \
  "[[ \"\$(wout action)\" == suppressed && \"\$(wout streak)\" == 5 && \"\$(wout seal_verdict)\" == broken && '$SEAL_RC' -eq 0 && \"\$(cat '$WIT_STREAK')\" == 5 ]]"
# #13660 review W12(b): the upload may run on satisfy after a FAILED fetch only because seal forces 0
# with no restored value at all (RESTORED empty, no state file).
rm -f "$WIT_STREAK"; run_seal pass ""
assert "#13660 seal EXECUTED: verdict pass with no restored value and no state file stores 0 (rc $SEAL_RC, file '$(cat "$WIT_STREAK" 2>/dev/null)')" \
  "[[ '$SEAL_RC' -eq 0 && \"\$(cat '$WIT_STREAK')\" == 0 ]]"

echo "== #13660 close bodies, EXECUTED (T2) =="
# The three witness close steps run under the strict gh stub against ONE fixture holding all three
# titles: each closes exactly its own number, and the comment names the clause that fired.
X_REFUSAL_BODY="$FIXTURE_DIR/x-refusal.sh"; extract_run "$X_REFUSAL" > "$X_REFUSAL_BODY"
X_STORAGE_BODY="$FIXTURE_DIR/x-storage.sh"; extract_run "$X_STORAGE" > "$X_STORAGE_BODY"
X_CRASH_BODY="$FIXTURE_DIR/x-crash.sh"; extract_run "$X_CRASH" > "$X_CRASH_BODY"
assert "#13660 the three close run bodies extracted (each >=4 lines; got $(grep -c . "$X_REFUSAL_BODY")/$(grep -c . "$X_STORAGE_BODY")/$(grep -c . "$X_CRASH_BODY"))" \
  "[[ \$(grep -c . '$X_REFUSAL_BODY') -ge 4 && \$(grep -c . '$X_STORAGE_BODY') -ge 4 && \$(grep -c . '$X_CRASH_BODY') -ge 4 ]]"
ISSUES_ALL="$FIXTURE_DIR/issues-all.json"
printf '[{"number":21,"title":"[ci/inngest-gate-witness] execute-gate unsatisfiable by cron","labels":["ci/inngest-gate-witness"]},{"number":22,"title":"[ci/inngest-gate-witness] streak storage failed","labels":["ci/inngest-gate-witness"]},{"number":23,"title":"[ci/inngest-gate-witness] witness consumer is broken","labels":["ci/inngest-gate-witness"]}]\n' > "$ISSUES_ALL"
XC_RC=0; XC_BODIES=""
run_close() { # $1 = close body; then KEY=VAL env overrides
  local body="$1"; shift
  XC_BODIES="$(mktemp "$FIXTURE_DIR/xc-bodies.XXXX")"; XC_RC=0
  ( export GH_TOKEN=x GH_REPO="$GH_REPO_FX" RUN_URL=https://example.invalid/run/9
    for kv in "$@"; do export "${kv?}"; done
    export STUB_GH_REPO="$GH_REPO_FX" STUB_GH_ISSUES="$ISSUES_ALL" STUB_GH_BODIES="$XC_BODIES" STUB_REFUSALS="$REFUSALS"
    export PATH="$FIXTURE_DIR/bin:$PATH"
    bash --noprofile --norc -eo pipefail "$body" ) >/dev/null 2>&1 || XC_RC=$?
}
closes_only() { # $1 = the one number expected closed
  [[ "$(grep -c '^=== issue close' "$XC_BODIES")" -eq 1 && "$(grep -c "^=== issue close num=$1 " "$XC_BODIES")" -eq 1 && "$XC_RC" -eq 0 ]]
}
run_close "$X_REFUSAL_BODY" ACTION=satisfy
assert "#13660 refusal close EXECUTED on satisfy: closes only #21, with the satisfied comment" \
  "closes_only 21 && grep -qF 'The execute-gate satisfied on a cron witness run' '$XC_BODIES'"
run_close "$X_REFUSAL_BODY" ACTION=suppressed
assert "#13660 refusal close EXECUTED on suppressed (flag done): closes only #21, with the retired comment" \
  "closes_only 21 && grep -qF 'so the witness is retired (suppressed)' '$XC_BODIES'"
run_close "$X_STORAGE_BODY" ACTION=refusal FLAG=rolled-back
assert "#13660 storage close EXECUTED (store healthy): closes only #22, with the healthy-again comment" \
  "closes_only 22 && grep -qF 'streak store is healthy again' '$XC_BODIES' && [[ \$(grep -c 'is retired' '$XC_BODIES') -eq 0 ]]"
run_close "$X_STORAGE_BODY" ACTION=suppressed FLAG=done
assert "#13660 storage close EXECUTED (suppressed + flag done): closes only #22, with the retired comment (W8)" \
  "closes_only 22 && grep -qF 'the refusal streak this store carries is retired' '$XC_BODIES' && [[ \$(grep -c 'healthy again' '$XC_BODIES') -eq 0 ]]"
run_close "$X_CRASH_BODY"
assert "#13660 crash close EXECUTED: closes only #23" \
  "closes_only 23 && grep -qF 'the witness consumer works again' '$XC_BODIES'"
assert "#13660 the strict gh stub refused no argv" "[[ ! -s '$REFUSALS' ]]"

echo
echo "=== Results: $PASS passed, $FAIL failed ==="
# WHOLE-SUITE EXACT FLOOR (ordered comparison + contiguous simple assignment,
# per guard-vacuity-floor's recognition contract).
# 52 -> 61 (#13660 phase 1, +9): --file-refusal table (7), its dispatch count (1), and the
# 45-input true|false-only sweep (1).
# 61 -> 130 (#13660 phase 3, +69, re-derived from a green run's dispatched count): the 11-step
# resolution row; the witness if: matrix (41 scenario rows + its dispatch count + the must-PASS
# helper-value row; canary subtracted); the producer-gate / declared-id / checkout / consumer-shape
# rows (4); the text pins (refusal-clause count, refusal if:, storage and crash title pairs,
# --file-refusal call shape, no relational if:; 6); the executed storage filer (extraction + 7) and
# witness body (extraction + 5); the strict-stub refusal log (1).
# 130 -> 151 (#13660 review, +21): the witness if: matrix gains 4 single-storage-failure contexts x
# (storage filer, storage close) (8), refusal + flag done never closes the refusal issue (1) and the
# fetch-failed upload on satisfy/refusal (2) — IFV re-pinned 41 -> 52 in place; the cause-split
# storage remedy pin (1; the 1-hour pin re-worded in place); the executed witness at flag done/armed
# with the real seal (2) and seal pass with no restored value (1); the three close bodies executed
# (extraction + 5 close rows, 6).
# 151 -> 155 (#13660 review C1, +4): fr_case `refusal 08 true` and `refusal 1234567890 false` (2;
# FV re-pinned 7 -> 9 in place); --file-refusal with zero and one operand exits 2 (2). The fr_case
# canary's deliberate FAIL is subtracted.
# 155 -> 157 (#13660 review R5, +2): the upload's fetch-failed exception keys on seal_verdict == 'pass'
# — W-UP3 suppressed at done uploads, W-UP4 a held suppression does not (IFV re-pinned 52 -> 54 in
# place; W-UP1/W-UP2 now carry their seal verdicts).
# 157 -> 158 (#13660 review R8(b), +1): --file-refusal with three operands (a streak above the
# threshold plus an extra operand) exits 2 with no stdout.
# 158 -> 161 (#13660 review E4, +3): the storage filer comments only on a failed-set change — same set
# (no comment, one edit), different set (comment + edit, new set first), unreadable body (comment +
# edit + warning).
# 161 -> 163 (#8080 review E16, +2): the refusal filer comments on its own issue beside a newer
# storage issue (1), and the crash filer files its own title there (1). E15: the strict stub now serves
# only the requested --json keys (no assertion change).
EXPECTED_ASSERTIONS=163
if (( PASS + FAIL < EXPECTED_ASSERTIONS )) || (( PASS + FAIL > EXPECTED_ASSERTIONS )); then
  printf '  FAIL: suite dispatched %s assertions, expected exactly %s — an assertion was added, removed or skipped.\n' "$((PASS + FAIL))" "$EXPECTED_ASSERTIONS" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
printf '  PASS: exact assertion floor (%s dispatched)\n' "$EXPECTED_ASSERTIONS"
