#!/usr/bin/env bash
# Structural guard for the first-probe liveness gate (#12708 replace, #13663 birth) — the step that
# keeps "terraform apply succeeded" from being read as "the new host is alive".
#
# The gate body lives in tests/scripts/lib/inngest-first-probe-gate.sh <replace|birth>; both jobs
# (inngest_host_replace, inngest_host) call it from one step each. This suite pins the SCRIPT body
# and the WORKFLOW wiring (step names, order, `if:`, timeouts), because either half alone can rot.
#
# WHAT THIS PINS (each was a measured defect or review finding):
#   1. `set +e` — Actions runs a bare `run:` block as `bash -e {0}` (ADR-170). Without it the
#      FIRST rc=4 read (the expected state for the first minutes of every healthy gate) kills the
#      script at the read line; the poll loop is dead code.
#   2. `--instance-id "$INNGEST_NEW_IID"` on the read — dropping it re-opens the #12695 shape:
#      the destroyed host's in-window rows mask the replacement's silence and the gate greens
#      on a dead host.
#   3. The 1200s deadline, the rc==0 -> exit 0 arm, `env -u` seam-stripping (INNGEST_STATE_QUERY
#      / INNGEST_PROBE_ROW_LIB / INNGEST_STATE_SINCE are reader overrides doppler run would
#      otherwise inject), and `timeout-minutes: 40` on BOTH jobs (the poll's bound).
#   4. `verdict_reads` — a window of pure instrument faults must report UNMEASURED, not "the
#      host is not emitting" (a host verdict on an unmeasured state).
#   5. Wiring: the replace step keeps its name and carries `if: inputs.plan_only != true` (a
#      rehearsal has no host); the birth step follows the birth apply step and calls `birth`.
#   6. The script's seams: the iid is resolved under doppler inside INFRA_DIR, the poll is called
#      by absolute path, INNGEST_NEW_IID stays script-local (no GITHUB_ENV write), and the script
#      refuses to run under xtrace with a credential in scope.
#
# METHOD: step bodies come from PARSED YAML by job+step name (a grep would pass on a commented-out
# line). Mutation arms delete each pinned shape in a sandbox copy and require THIS suite to notice
# — a structural pin that cannot fail is vacuous. A must-PASS arm adds comments to the script.
#
# Run: bash apps/web-platform/infra/inngest-host-replace-liveness-gate.test.sh
# Presence under apps/web-platform/infra/ IS registration - derived and run by run-registered-suites.sh (#8736).

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
WF="$REPO_ROOT/.github/workflows/apply-web-platform-infra.yml"
GATE="$REPO_ROOT/tests/scripts/lib/inngest-first-probe-gate.sh"
REPLACE_STEP="Post-replace liveness gate — first probe row on the new iid (#12708)"
BIRTH_STEP="Post-birth liveness gate — first probe row on the new iid (#13663)"
BIRTH_APPLY_STEP="Terraform apply (inngest-host)"

passes=0; fails=0
pass() { passes=$((passes+1)); printf 'PASS: %s\n' "$1"; }
fail() { fails=$((fails+1)); printf 'FAIL: %s\n' "$1" >&2; }

python3 -c 'import yaml' 2>/dev/null || { printf 'FAIL SETUP: python3 yaml module unavailable\n' >&2; exit 1; }
[ -f "$GATE" ] || { printf 'FAIL SETUP: %s missing\n' "$GATE" >&2; exit 1; }

SANDBOX="$(mktemp -d "${TMPDIR}/inngest-liveness-gate.XXXXXX")"
trap 'rm -rf "$SANDBOX"' EXIT

# wiring_report <workflow>: one `ok <name>` or `bad <name>` line per wiring pin, read from parsed YAML.
wiring_report() {
  python3 - "$1" "$REPLACE_STEP" "$BIRTH_STEP" "$BIRTH_APPLY_STEP" <<'PY'
import sys, yaml
wf, rep, birth, apply_ = sys.argv[1:5]
doc = yaml.safe_load(open(wf))
def step(job, name):
    steps = doc["jobs"][job].get("steps", [])
    for i, st in enumerate(steps):
        if st.get("name") == name:
            return i, st
    return None, None
def emit(ok, name):
    print(("ok " if ok else "bad ") + name)
ri, rs = step("inngest_host_replace", rep)
emit(rs is not None, "replace step exists under its exact name")
emit(rs is not None and str(rs.get("run", "")).strip() == "bash tests/scripts/lib/inngest-first-probe-gate.sh replace",
     "replace step calls the script with `replace`")
emit(rs is not None and rs.get("if") == "inputs.plan_only != true",
     "replace step carries `if: inputs.plan_only != true`")
emit(rs is not None and "DOPPLER_TOKEN" in (rs.get("env") or {}), "replace step carries DOPPLER_TOKEN")
emit(rs is not None and "working-directory" not in rs, "replace step sets no working-directory (the script owns its dirs)")
emit(step("inngest_host_replace", "Resolve the new host's server id")[1] is None, "the inline iid step is gone")
emit(doc["jobs"]["inngest_host_replace"].get("timeout-minutes") == 40, "replace job timeout-minutes is 40")
bi, bs = step("inngest_host", birth)
ai, _ = step("inngest_host", apply_)
emit(bs is not None, "birth step exists under its exact name")
emit(bs is not None and ai is not None and bi == ai + 1, "birth step is immediately after the birth apply step")
emit(bs is not None and str(bs.get("run", "")).strip() == "bash tests/scripts/lib/inngest-first-probe-gate.sh birth",
     "birth step calls the script with `birth`")
emit(bs is not None and "if" not in bs, "birth step is unconditional (the birth job has no plan_only rehearsal)")
emit(bs is not None and "DOPPLER_TOKEN" in (bs.get("env") or {}), "birth step carries DOPPLER_TOKEN")
emit(doc["jobs"]["inngest_host"].get("timeout-minutes") == 40, "birth job timeout-minutes is 40 (was 20: poll + apply)")
PY
}

# body_report <script>: one `ok <name>` / `bad <name>` line per script-body pin.
body_report() {
  # Full-line comments are stripped first: a commented-out copy of a pinned line must not satisfy its pin.
  local f="$SANDBOX/body-stripped.sh"
  grep -v '^[[:space:]]*#' "$1" > "$f" || true
  chk() { if "${@:2}"; then echo "ok $1"; else echo "bad $1"; fi; }
  chk "set +e (bash -e would kill the gate on the first rc=4 read)" grep -qxF 'set +e' "$f"
  chk "the read is pinned to the NEW host's iid" grep -qF -- '--instance-id "$INNGEST_NEW_IID"' "$f"
  chk "the poll is deadline-bounded at 1200s" grep -qE 'SECONDS *\+ *1200' "$f"
  chk "rc==0 reaches the pass arm" grep -qE 'last_rc.{0,4}-eq 0' "$f"
  for seam in INNGEST_STATE_QUERY INNGEST_PROBE_ROW_LIB INNGEST_STATE_SINCE; do
    chk "env -u strips $seam" grep -qF -- "-u $seam" "$f"
  done
  chk "verdict_reads separates an all-instrument-fault window from a dark host" grep -qF 'verdict_reads' "$f"
  chk "the instrument-fault message says UNMEASURED" grep -qF 'UNMEASURED' "$f"
  chk "the ::error::liveness gate annotation is kept" grep -qF '::error::liveness gate: no SOLEUR_INNGEST_SERVER_PROBE row for iid=' "$f"
  chk "the BOOT_STAGE betterstack-query guidance is kept" grep -qF 'scripts/betterstack-query.sh --since $SINCE --grep SOLEUR_INNGEST_BOOT_STAGE' "$f"
  chk "set +e comes after the iid resolve (resolve stays errexit-guarded)" \
    bash -c 'a=$(grep -nF "terraform show -json" "$1" | head -1 | cut -d: -f1); b=$(grep -nxF "set +e" "$1" | head -1 | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$f"
  chk "the iid is read inside INFRA_DIR under doppler" grep -qE '\( *cd "\$INFRA_DIR" *&& *doppler run .*--name-transformer tf-var' "$f"
  chk "the poll is called by absolute path (no bare relative scripts/)" bash -c '! grep -E "^[[:space:]]+scripts/inngest-host-state.sh" "$1" >/dev/null && grep -qF "\$STATE_SCRIPT" "$1"' _ "$f"
  chk "INNGEST_NEW_IID is script-local (no GITHUB_ENV write)" bash -c '! grep -qF GITHUB_ENV "$1"' _ "$f"
  chk "xtrace is refused with a credential in scope" grep -qE '\*x\*\)' "$f"
}

# assert_report <label> <expected: allok|somebad> <report text>
count_bad() { printf '%s\n' "$1" | grep -c '^bad '; }
print_report() { # prints PASS/FAIL per line of a report that is expected to be all-ok
  local line
  while IFS= read -r line; do
    case "$line" in
      "ok "*) pass "${line#ok }" ;;
      "bad "*) fail "${line#bad }" ;;
    esac
  done <<<"$1"
}

# --- structural pins: the real script and the real workflow -------------------
print_report "$(body_report "$GATE")"
print_report "$(wiring_report "$WF")"

# --- must-PASS arm: comments and blank lines do not move any pin ---------------
{ printf '# an extra comment\n\n'; cat "$GATE"; printf '\n# trailing comment\n'; } > "$SANDBOX/commented.sh"
[ "$(count_bad "$(body_report "$SANDBOX/commented.sh")")" -eq 0 ] \
  && pass "a script copy with extra comments still passes every body pin" \
  || fail "extra comments broke a body pin — the pins are position-sensitive"

# --- mutation arms: each pinned shape must be able to fail ----------------------
mut_body() { # <label> <python-replace-old> <python-replace-new>
  python3 - "$GATE" "$SANDBOX/mut.sh" "$2" "$3" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
assert old in s, "mutation anchor missing — the script drifted; fix the test: " + old
open(dst, "w").write(s.replace(old, new, 1))
PY
  [ "$(count_bad "$(body_report "$SANDBOX/mut.sh")")" -gt 0 ] \
    && pass "mutation observable: $1" \
    || fail "mutation NOT observable (vacuous pin): $1"
}
mut_body "deleting --instance-id" '--instance-id "$INNGEST_NEW_IID"' ''
mut_body "--instance-id only in a comment" '--instance-id "$INNGEST_NEW_IID" --no-errors' $'--no-errors\n# --instance-id "$INNGEST_NEW_IID"'
mut_body "deleting set +e" $'\nset +e\n' $'\n'
mut_body "deleting the 1200s deadline" 'SECONDS + 1200' 'SECONDS + 99'
mut_body "reintroducing the GITHUB_ENV write" 'echo "new host iid=$INNGEST_NEW_IID"' 'echo "INNGEST_NEW_IID=$INNGEST_NEW_IID" >> "$GITHUB_ENV"'

mut_wf() { # <label> <old> <new> <python assertion that old exists once>
  python3 - "$WF" "$SANDBOX/mut-wf.yml" "$2" "$3" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
assert s.count(old) == 1, "mutation anchor not unique — the workflow drifted; fix the test: " + old
open(dst, "w").write(s.replace(old, new, 1))
PY
  [ "$(count_bad "$(wiring_report "$SANDBOX/mut-wf.yml")")" -gt 0 ] \
    && pass "mutation observable: $1" \
    || fail "mutation NOT observable (vacuous pin): $1"
}
mut_wf "birth step deleted" $'      - name: Post-birth liveness gate — first probe row on the new iid (#13663)\n' $'      - name: Post-birth liveness gate RENAMED\n'
mut_wf "birth step calls replace" 'inngest-first-probe-gate.sh birth' 'inngest-first-probe-gate.sh replace'
python3 - "$WF" "$SANDBOX/mut-wf.yml" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
j = s.index("\n  inngest_host:\n"); je = s.index("\n  inngest_host_replace:\n")
blk = s[j:je]
assert blk.count("    timeout-minutes: 40\n") == 1, "birth job timeout anchor drifted"
open(sys.argv[2], "w").write(s[:j] + blk.replace("    timeout-minutes: 40\n", "    timeout-minutes: 20\n") + s[je:])
PY
[ "$(count_bad "$(wiring_report "$SANDBOX/mut-wf.yml")")" -gt 0 ] \
  && pass "mutation observable: birth job timeout-minutes back to 20" \
  || fail "mutation NOT observable (vacuous pin): birth job timeout-minutes back to 20"
mut_wf "replace step loses its plan_only guard" $'      - name: Post-replace liveness gate — first probe row on the new iid (#12708)\n        if: inputs.plan_only != true\n' $'      - name: Post-replace liveness gate — first probe row on the new iid (#12708)\n'

# --- behavioural smoke: the real script against stubs (no network, no Doppler) ---
FW="$SANDBOX/ws"
mkdir -p "$FW/bin" "$FW/scripts" "$FW/apps/web-platform/infra"
cat > "$FW/bin/doppler" <<'STUB'
#!/usr/bin/env bash
# Accepts `doppler run ... -- <cmd...>`; the terraform leg answers from $STUB_STATE_JSON, others exec <cmd>.
shift_to_cmd=0; cmd=()
for a in "$@"; do
  if [ "$shift_to_cmd" -eq 1 ]; then cmd+=("$a"); elif [ "$a" = "--" ]; then shift_to_cmd=1; fi
done
if [ "${cmd[0]:-}" = "terraform" ]; then printf '%s' "${STUB_STATE_JSON:-}"; exit 0; fi
exec "${cmd[@]}"
STUB
cat > "$FW/scripts/inngest-host-state.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_ARGV_LOG"
# STUB_STATE_SEQ (e.g. "4,4,0") answers call N with its Nth rc; the last one repeats.
if [ -n "${STUB_STATE_SEQ:-}" ]; then
  n=$(wc -l < "$STUB_ARGV_LOG"); IFS=, read -r -a seq <<< "$STUB_STATE_SEQ"
  i=$(( n - 1 )); [ "$i" -lt "${#seq[@]}" ] || i=$(( ${#seq[@]} - 1 )); exit "${seq[$i]}"
fi
exit "${STUB_STATE_RC:-0}"
STUB
# The poll's 60s wait, shortened; its argv is logged so a changed wait is seen.
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$STUB_SLEEP_LOG"\nexec /bin/sleep 0.3\n' > "$FW/bin/sleep"
chmod +x "$FW/bin/doppler" "$FW/scripts/inngest-host-state.sh" "$FW/bin/sleep"
GOOD_JSON='{"values":{"root_module":{"resources":[{"address":"hcloud_server.inngest","values":{"id":4242}}]}}}'
run_gate() { # <mode> <state-json> <state-rc> [bash flags...]
  local mode="$1" json="$2" rc="$3"; shift 3
  : > "$FW/argv.log"; : > "$FW/sleep.log"
  env -i PATH="$FW/bin:/usr/bin:/bin" STUB_SLEEP_LOG="$FW/sleep.log" ${SEQ:+STUB_STATE_SEQ=$SEQ} HOME="$FW" DOPPLER_TOKEN=dp.st.synthetic-not-a-secret GITHUB_WORKSPACE="$FW" \
    ${DEADLINE_S:+INNGEST_PROBE_DEADLINE_S=$DEADLINE_S} ${GHA:+GITHUB_ACTIONS=$GHA} \
    STUB_STATE_JSON="$json" STUB_STATE_RC="$rc" STUB_ARGV_LOG="$FW/argv.log" \
    bash "$@" "$GATE" "$mode" > "$FW/out.log" 2>&1
}
for mode in replace birth; do
  run_gate "$mode" "$GOOD_JSON" 0; grc=$?
  if [ "$grc" -eq 0 ] && grep -qF -- '--instance-id 4242' "$FW/argv.log" && grep -qF 'liveness gate PASSED' "$FW/out.log"; then
    pass "smoke ($mode): a landed row for the resolved iid passes, the read pinned to --instance-id 4242"
  else fail "smoke ($mode): rc=$grc out=$(head -c 300 "$FW/out.log")"; fi
done
run_gate replace "$GOOD_JSON" 0; grep -qF -- '--since 30m --instance-id 4242' "$FW/argv.log" \
  && pass "smoke: replace reads a 30m window (the new host emits at boot)" || fail "smoke: replace window: $(cat "$FW/argv.log")"
run_gate birth "$GOOD_JSON" 0; grep -qF -- '--since 90m --instance-id 4242' "$FW/argv.log" \
  && pass "smoke: birth reads a 90m window (an hourly timer on an existing host)" || fail "smoke: birth window: $(cat "$FW/argv.log")"
# The poll itself: two empty reads, then a row. The gate keeps polling, waits exactly 60s between reads, and passes.
SEQ=4,4,0 DEADLINE_S=30 run_gate replace "$GOOD_JSON" 0; grc=$?
if [ "$grc" -eq 0 ] && [ "$(wc -l < "$FW/argv.log")" -eq 3 ] && [ "$(sort -u "$FW/sleep.log")" = 60 ] && [ "$(wc -l < "$FW/sleep.log")" -eq 2 ]; then
  pass "smoke: rc=4, rc=4, rc=0 => three reads, two 60s waits, PASSED"
else fail "smoke: poll sequence: rc=$grc reads=$(wc -l < "$FW/argv.log") sleeps=$(tr '\n' ' ' < "$FW/sleep.log")"; fi
DEADLINE_S=1 run_gate replace "$GOOD_JSON" 7; grc=$?
if [ "$grc" -eq 1 ] && grep -qF 'unexpected read rc=7' "$FW/out.log" && ! grep -qF 'liveness gate PASSED' "$FW/out.log"; then
  pass "smoke: an unexpected read rc (7) never passes the gate"
else fail "smoke: unexpected rc: rc=$grc out=$(head -c 300 "$FW/out.log")"; fi
# The failing arms (a dark host, an instrument that never reads) under a 1s window.
DEADLINE_S=1 run_gate birth "$GOOD_JSON" 4; grc=$?
if [ "$grc" -eq 1 ] && grep -qF '::error::liveness gate: no SOLEUR_INNGEST_SERVER_PROBE row for iid=4242' "$FW/out.log" && grep -qF 'BOOT_STAGE read: doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 90m --grep SOLEUR_INNGEST_BOOT_STAGE (a row with instance_id=unknown' "$FW/out.log"; then
  pass "smoke: a host that never emits (rc=4) fails the gate (exit 1) and logs the BOOT_STAGE read with the birth window"
else fail "smoke: dark host: rc=$grc out=$(head -c 400 "$FW/out.log")"; fi
DEADLINE_S=1 run_gate replace "$GOOD_JSON" 6; grc=$?
if [ "$grc" -eq 1 ] && grep -qF 'UNMEASURED' "$FW/out.log" && ! grep -qF 'liveness gate PASSED' "$FW/out.log"; then
  pass "smoke: an instrument that never reads (rc=6) fails as UNMEASURED, never a pass"
else fail "smoke: unmeasured: rc=$grc out=$(head -c 400 "$FW/out.log")"; fi
DEADLINE_S=0 GHA=true run_gate birth "$GOOD_JSON" 0; grc=$?
if [ "$grc" -eq 0 ] && [ -s "$FW/argv.log" ]; then
  pass "smoke: the deadline seam is ignored under GITHUB_ACTIONS (a 0s window still reads)"
else fail "smoke: seam under GITHUB_ACTIONS: rc=$grc argv=$(cat "$FW/argv.log")"; fi
run_gate birth "$GOOD_JSON" 0; grep -qF 'newly born host' "$FW/out.log" \
  && pass "smoke: birth mode words the pass for the newly born host" || fail "smoke: birth wording missing"
run_gate replace "$GOOD_JSON" 0; grep -qF 'replacement host' "$FW/out.log" \
  && pass "smoke: replace mode words the pass for the replacement host" || fail "smoke: replace wording missing"
for bad in '' '{"values":{"root_module":{"resources":[]}}}' '{"values":{"root_module":{"resources":[{"address":"hcloud_server.inngest","values":{"id":"12ab"}}]}}}'; do
  run_gate replace "$bad" 0; grc=$?
  if [ "$grc" -eq 1 ] && grep -qF 'could not resolve the new inngest server id' "$FW/out.log" && [ ! -s "$FW/argv.log" ]; then
    pass "smoke: an unresolvable iid (${bad:0:24}) fails before any poll"
  else fail "smoke: unresolvable iid rc=$grc polled=$(wc -c < "$FW/argv.log")"; fi
done
run_gate bogus "$GOOD_JSON" 0; grc=$?
[ "$grc" -eq 64 ] && pass "smoke: an unknown mode is a usage error (64)" || fail "smoke: unknown mode rc=$grc"
run_gate replace "$GOOD_JSON" 0 -x; grc=$?
if [ "$grc" -eq 1 ] && grep -qF 'refusing to run under shell tracing' "$FW/out.log" && ! grep -qF 'dp.st.synthetic' "$FW/out.log"; then
  pass "smoke: xtrace with DOPPLER_TOKEN in scope is refused and leaks no token"
else fail "smoke: xtrace refusal rc=$grc"; fi

printf '\nliveness-gate guard: %d pass / %d fail\n' "$passes" "$fails"
MIN_PASSES=55
if [ "$passes" -lt "$MIN_PASSES" ]; then
  printf 'FAIL: only %d assertions ran (floor %d) — a pin loop silently dropped rows\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[ "$fails" -eq 0 ]
