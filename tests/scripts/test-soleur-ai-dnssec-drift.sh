#!/usr/bin/env bash
# Tests for scripts/soleur-ai-dnssec-drift.sh and its wiring in
# .github/workflows/scheduled-terraform-drift.yml (#12982, CTO ruling T4).
#
# Method:
#   - Unit tests invoke the SUT with a PATH-stubbed `curl` (stdin-draining,
#     ignored SIGPIPE, rejecting unexpected URLs with exit 64). No network,
#     no real credentials.
#   - Workflow-wiring tests parse scheduled-terraform-drift.yml with PyYAML
#     and split_top, and run sandbox positive controls on mktemp copies of
#     the workflow (dropped reporter fold-in; moved step order) asserting RED.
set -euo pipefail
trap '' PIPE

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SUT="$REPO_ROOT/scripts/soleur-ai-dnssec-drift.sh"
WF="${TERRAFORM_DRIFT_WF:-$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml}"
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
STUB_DIR="$TMPD/stubs"
mkdir -p "$STUB_DIR"

# ADR-193 instrument self-test: prove _report moves both counters before any test runs.
_st_pass=0; _st_fail=0
_st_report() {
  if [[ "$2" == "ok" ]]; then _st_pass=$((_st_pass + 1)); else _st_fail=$((_st_fail + 1)); fi
}
_st_report "self-ok" ok ""
_st_report "self-fail" fail "expected"
if [[ "$_st_pass" -ne 1 || "$_st_fail" -ne 1 ]]; then
  printf 'INSTRUMENT_SELF_TEST_FAILED pass=%d fail=%d\n' "$_st_pass" "$_st_fail" >&2
  exit 1
fi

pass=0
fail=0
EXPECTED_TESTS=15

_report() {
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
    printf '[ok] %s\n' "$1"
  else
    fail=$((fail + 1))
    printf '[FAIL] %s %s\n' "$1" "${3:-}" >&2
  fi
}

if [[ ! -f "$SUT" ]]; then
  printf 'ERROR: %s does not exist — RED phase expected this.\n' "$SUT" >&2
  exit 1
fi

# Strict stdin-draining curl stub: pins the exact Cloudflare DNSSEC endpoint URL.
cat > "$STUB_DIR/curl" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
trap '' PIPE
stdin_data="$(cat)"
printf '%s\n' "$*" >> "${CURL_ARGV_LOG:-/dev/null}"
printf '%s\n' "$stdin_data" >> "${CURL_STDIN_LOG:-/dev/null}"
url="${@: -1}"
expected_url="https://api.cloudflare.com/client/v4/zones/${EXPECTED_ZONE_ID:-951ce525552201ec6c696b24251abed7}/dnssec"
if [[ "$url" != "$expected_url" ]]; then
  printf 'STUB_UNEXPECTED_URL got=%s want=%s\n' "$url" "$expected_url" >&2
  exit 64
fi
if [[ "${CURL_FAIL_RC:-0}" != "0" ]]; then
  exit "${CURL_FAIL_RC}"
fi
printf '%s' "${CURL_BODY:-}"
exit 0
STUB
chmod +x "$STUB_DIR/curl"

export PATH="$STUB_DIR:$PATH"
export CLOUDFLARE_API_TOKEN="synthesized-test-token-AAAA_0000"
export CF_ZONE_ID="951ce525552201ec6c696b24251abed7"
export EXPECTED_ZONE_ID="$CF_ZONE_ID"
export CURL_ARGV_LOG="$TMPD/curl-argv.log"
export CURL_STDIN_LOG="$TMPD/curl-stdin.log"
export CURL_BODY CURL_FAIL_RC

OUT="$TMPD/out.txt"
_reset_logs() {
  : > "$CURL_ARGV_LOG"
  : > "$CURL_STDIN_LOG"
  : > "$OUT"
  CURL_FAIL_RC=0
}

_run() {
  bash "$SUT" >"$OUT" 2>&1
}

# T1: active + success:true -> exit 0, TLS >= 1.2 + https proto enforced, bearer in stdin only.
t1_active_passes() {
  _reset_logs
  CURL_BODY='{"success":true,"result":{"status":"active"}}'
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 0 ]] \
    && grep -q 'soleur.ai dnssec posture ok: status=active' "$OUT" \
    && [[ -s "$CURL_ARGV_LOG" ]] \
    && grep -q -- '--proto =https' "$CURL_ARGV_LOG" \
    && grep -q -- '--tlsv1.2' "$CURL_ARGV_LOG" \
    && ! grep -q "$CLOUDFLARE_API_TOKEN" "$CURL_ARGV_LOG" \
    && grep -q "Authorization: Bearer $CLOUDFLARE_API_TOKEN" "$CURL_STDIN_LOG"; then
    _report "T1 active passes with https/tlsv1.2 and stdin-only bearer" ok
  else
    _report "T1 active passes" fail "rc=$rc out=$(cat "$OUT") argv=$(cat "$CURL_ARGV_LOG")"
  fi
}

# T2: pending + success:true -> exit 0.
t2_pending_passes() {
  _reset_logs
  CURL_BODY='{"success":true,"result":{"status":"pending"}}'
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 0 ]] && grep -q 'soleur.ai dnssec posture ok: status=pending' "$OUT"; then
    _report "T2 pending passes" ok
  else
    _report "T2 pending passes" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T3: disabled -> exit 1, ::error:: annotation, no raw body leak.
t3_disabled_fails() {
  _reset_logs
  CURL_BODY='{"success":true,"result":{"status":"disabled","secret_note":"RAW_DISABLED_SENTINEL"}}'
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 1 ]] \
    && grep -q '::error::soleur_ai_dnssec_drift' "$OUT" \
    && grep -q 'status=disabled' "$OUT" \
    && ! grep -q 'RAW_DISABLED_SENTINEL' "$OUT"; then
    _report "T3 disabled fails closed with annotation and zero raw body echo" ok
  else
    _report "T3 disabled fails closed" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T4: pending-disabled -> exit 1.
t4_pending_disabled_fails() {
  _reset_logs
  CURL_BODY='{"success":true,"result":{"status":"pending-disabled"}}'
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 1 ]] && grep -q '::error::soleur_ai_dnssec_drift' "$OUT" && grep -q 'pending-disabled' "$OUT"; then
    _report "T4 pending-disabled fails closed" ok
  else
    _report "T4 pending-disabled fails closed" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T5: missing / empty / unknown status -> exit 1.
t5_missing_status_fails() {
  _reset_logs
  CURL_BODY='{"success":true,"result":{}}'
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 1 ]] && grep -q '::error::soleur_ai_dnssec_drift' "$OUT"; then
    _report "T5 missing status fails closed" ok
  else
    _report "T5 missing status fails closed" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T6: success:false -> exit 1 even if result.status says active; prints code only, not raw message.
t6_api_success_false_fails() {
  _reset_logs
  CURL_BODY='{"success":false,"result":{"status":"active"},"errors":[{"code":9109,"message":"RAW_ERR_MSG_SENTINEL"}]}'
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 1 ]] \
    && grep -q '::error::soleur_ai_dnssec_drift' "$OUT" \
    && grep -q '9109' "$OUT" \
    && ! grep -q 'RAW_ERR_MSG_SENTINEL' "$OUT"; then
    _report "T6 success:false fails closed with code and zero raw message echo" ok
  else
    _report "T6 success:false fails closed" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T7: curl transport error -> exit 1.
t7_curl_transport_error_fails() {
  _reset_logs
  CURL_FAIL_RC=22
  CURL_BODY=""
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 1 ]] && grep -q '::error::soleur_ai_dnssec_drift' "$OUT"; then
    _report "T7 curl transport error fails closed" ok
  else
    _report "T7 curl transport error fails closed" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T8: malformed non-JSON body -> exit 1, zero raw body echo.
t8_non_json_fails() {
  _reset_logs
  CURL_BODY='<html><body>RAW_HTML_LEAK_SENTINEL</body></html>'
  local rc=0
  _run || rc=$?
  if [[ "$rc" -eq 1 ]] \
    && grep -q '::error::soleur_ai_dnssec_drift' "$OUT" \
    && ! grep -q 'RAW_HTML_LEAK_SENTINEL' "$OUT"; then
    _report "T8 malformed non-JSON fails closed without raw body echo" ok
  else
    _report "T8 malformed non-JSON fails closed" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T9: missing CLOUDFLARE_API_TOKEN -> exit 1, zero curl calls.
t9_missing_token_refuses() {
  _reset_logs
  local rc=0
  env -u CLOUDFLARE_API_TOKEN bash "$SUT" >"$OUT" 2>&1 || rc=$?
  if [[ "$rc" -eq 1 ]] && [[ ! -s "$CURL_ARGV_LOG" ]] && grep -q '::error::soleur_ai_dnssec_drift' "$OUT"; then
    _report "T9 missing CLOUDFLARE_API_TOKEN fails closed with zero curl calls" ok
  else
    _report "T9 missing CLOUDFLARE_API_TOKEN" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T10: malformed CLOUDFLARE_API_TOKEN (whitespace / newline) -> exit 1, zero curl calls.
t10_malformed_token_refuses() {
  _reset_logs
  local rc=0
  CLOUDFLARE_API_TOKEN=$'bad token\ninjected' bash "$SUT" >"$OUT" 2>&1 || rc=$?
  if [[ "$rc" -eq 1 ]] && [[ ! -s "$CURL_ARGV_LOG" ]]; then
    _report "T10 malformed CLOUDFLARE_API_TOKEN rejected with zero curl calls" ok
  else
    _report "T10 malformed CLOUDFLARE_API_TOKEN" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# T11: missing or non-32-hex CF_ZONE_ID -> exit 1, zero curl calls.
t11_malformed_zone_id_refuses() {
  _reset_logs
  local rc1=0 rc2=0
  env -u CF_ZONE_ID bash "$SUT" >"$OUT" 2>&1 || rc1=$?
  CF_ZONE_ID="not-a-32-hex-zone-id" bash "$SUT" >"$OUT" 2>&1 || rc2=$?
  if [[ "$rc1" -eq 1 && "$rc2" -eq 1 && ! -s "$CURL_ARGV_LOG" ]]; then
    _report "T11 missing/malformed CF_ZONE_ID fails closed with zero curl calls" ok
  else
    _report "T11 missing/malformed CF_ZONE_ID" fail "rc1=$rc1 rc2=$rc2"
  fi
}

# T12: unconditional xtrace refusal -> exit 78, zero curl calls.
t12_xtrace_refused() {
  _reset_logs
  local rc=0
  bash -x "$SUT" >"$OUT" 2>&1 || rc=$?
  if [[ "$rc" -eq 78 ]] && [[ ! -s "$CURL_ARGV_LOG" ]]; then
    _report "T12 bash -x refused unconditionally with exit 78 and zero curl calls" ok
  else
    _report "T12 bash -x refused" fail "rc=$rc out=$(cat "$OUT")"
  fi
}

# Shared PyYAML wiring validator (reused by T13 pass and T14/T15 sandbox positive controls).
_check_workflow_wiring() {
  local wf_path="$1"
  python3 -I - "$wf_path" <<'PY'
import re, sys, yaml

wf_path = sys.argv[1]
with open(wf_path, "r", encoding="utf-8") as fh:
    doc = yaml.safe_load(fh)

steps = doc["jobs"]["drift-check"]["steps"]
errs = []

def norm(e):
    e = str(e or "").strip()
    if e.startswith("${{") and e.endswith("}}"):
        e = e[3:-2].strip()
    return re.sub(r"\s+", " ", e)

def split_top(e, op):
    parts, cur, depth, q, i = [], "", 0, False, 0
    while i < len(e):
        c = e[i]
        if q:
            cur += c
            if c == "'":
                q = False
            i += 1
            continue
        if c == "'":
            q = True
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        if depth == 0 and e.startswith(op, i):
            parts.append(cur.strip()); cur = ""; i += len(op); continue
        cur += c
        i += 1
    parts.append(cur.strip())
    return parts

def unparen(e):
    e = e.strip()
    if e.startswith("(") and e.endswith(")"):
        depth = 0
        for i, c in enumerate(e):
            depth += (c == "(") - (c == ")")
            if depth == 0 and i < len(e) - 1:
                return e
        return e[1:-1].strip()
    return e

def find_one(pred, label):
    hits = [i for i, s in enumerate(steps) if pred(s)]
    if len(hits) != 1:
        errs.append(f"{label}: found {len(hits)} steps, expected 1")
        return None
    return hits[0]

idx_probe = find_one(lambda s: s.get("id") == "soleur_ai_dnssec", "soleur_ai_dnssec")
idx_tok = find_one(lambda s: s.get("id") == "token_drift", "token_drift")
idx_ssh = find_one(lambda s: s.get("id") == "ssh_token_drift", "ssh_token_drift")
idx_tz_email = find_one(lambda s: s.get("name") == "Email notification (tunnel zone — drift, or the issue channel is unreachable)", "tunnel_zone_email")
idx_cla = find_one(lambda s: s.get("id") == "cla_startup_failure", "cla_startup_failure")
idx_label = find_one(lambda s: s.get("name") == "Ensure infra-drift label exists", "label")
idx_issue = find_one(lambda s: s.get("name") == "Create or update drift issue", "drift_issue")
idx_email_prep = find_one(lambda s: s.get("id") == "email" and s.get("name") == "Prepare email content", "email_prepare")
idx_email_send = find_one(lambda s: s.get("name") == "Email notification (drift/error)", "email_send")
idx_sentry = find_one(lambda s: s.get("name") == "Sentry check-in (final)", "sentry_checkin")
idx_enforce = find_one(lambda s: s.get("name") == "Enforce token-drift result", "enforce_token_drift")

if idx_probe is not None:
    st = steps[idx_probe]
    conj = split_top(norm(st.get("if", "")), "&&")
    if conj != ["always()", "matrix.directory == 'apps/web-platform/infra'"]:
        errs.append(f"soleur_ai_dnssec if: unexpected conjuncts {conj!r}")
    if st.get("working-directory") != "apps/web-platform/infra":
        errs.append(f"soleur_ai_dnssec working-directory: {st.get('working-directory')!r}")
    tm = st.get("timeout-minutes")
    if not (isinstance(tm, int) and not isinstance(tm, bool) and 1 <= tm <= 5):
        errs.append(f"soleur_ai_dnssec timeout-minutes: {tm!r}")
    if "continue-on-error" in st:
        errs.append("soleur_ai_dnssec must not set continue-on-error")
    run_body = str(st.get("run", ""))
    for needle in (
        "terraform output -raw cf_tunnel_zone_id",
        "::add-mask::",
        "scripts/soleur-ai-dnssec-drift.sh",
        "env -i",
    ):
        if needle not in run_body:
            errs.append(f"soleur_ai_dnssec run missing {needle!r}")
    # Verify token validation happens before ::add-mask::
    pos_mask = run_body.find("::add-mask::")
    pos_re = run_body.find("A-Za-z0-9._~+/=-")
    if pos_re == -1 or pos_mask == -1 or pos_re > pos_mask:
        errs.append("soleur_ai_dnssec must validate token shape before ::add-mask::")

# Order checks
if all(x is not None for x in (idx_tok, idx_ssh, idx_tz_email, idx_probe, idx_cla, idx_label, idx_enforce)):
    if not (idx_tok < idx_probe and idx_ssh < idx_probe and idx_tz_email < idx_probe):
        errs.append(f"soleur_ai_dnssec (#{idx_probe}) must sit after token_drift/ssh_token_drift/tunnel_zone_email")
    if not (idx_probe < idx_cla < idx_label < idx_enforce):
        errs.append(f"order broken: probe={idx_probe} cla={idx_cla} label={idx_label} enforce={idx_enforce}")

CLAUSE = "steps.soleur_ai_dnssec.outcome == 'failure'"
for name, idx in (
    ("label", idx_label),
    ("drift_issue", idx_issue),
    ("email_prepare", idx_email_prep),
    ("email_send", idx_email_send),
):
    if idx is None:
        continue
    cond = norm(steps[idx].get("if", ""))
    conj = split_top(cond, "&&")
    if not (len(conj) == 2 and conj[0] == "always()" and CLAUSE in split_top(unparen(conj[1]), "||")):
        errs.append(f"{name} if: missing top-level disjunct {CLAUSE!r} (got {cond!r})")

if idx_issue is not None:
    ienv = {k: norm(v) for k, v in (steps[idx_issue].get("env") or {}).items()}
    if ienv.get("DNSSEC_PROBE_FAILED") != CLAUSE:
        errs.append(f"drift_issue env DNSSEC_PROBE_FAILED={ienv.get('DNSSEC_PROBE_FAILED')!r}")
    if ienv.get("EXIT_CODE") != "steps.plan.outputs.exit_code":
        errs.append(f"drift_issue env EXIT_CODE={ienv.get('EXIT_CODE')!r}")
    irun = str(steps[idx_issue].get("run", ""))
    # Must mention DNSSEC_PROBE_FAILED in BOTH existing-issue comment and new-issue body branches.
    parts = irun.split("else\n", 1)
    if len(parts) != 2 or "DNSSEC_PROBE_FAILED" not in parts[0] or "DNSSEC_PROBE_FAILED" not in parts[1]:
        errs.append("drift_issue run must handle DNSSEC_PROBE_FAILED in both existing-issue and new-issue branches")

if idx_email_prep is not None:
    eenv = {k: norm(v) for k, v in (steps[idx_email_prep].get("env") or {}).items()}
    if eenv.get("DNSSEC_PROBE_FAILED") != CLAUSE:
        errs.append(f"email_prepare env DNSSEC_PROBE_FAILED={eenv.get('DNSSEC_PROBE_FAILED')!r}")
    erun = str(steps[idx_email_prep].get("run", ""))
    if "DNSSEC_PROBE_FAILED" not in erun or "soleur.ai DNSSEC" not in erun:
        errs.append("email_prepare run missing DNSSEC_PROBE_FAILED subject/body handling")

if idx_sentry is not None:
    s_status = norm((steps[idx_sentry].get("with") or {}).get("status", ""))
    or_parts = split_top(s_status, "||")
    if len(or_parts) < 2 or or_parts[-1] != "'error'":
        errs.append(f"sentry_checkin status unexpected shape: {s_status!r}")
    else:
        ok_conj = split_top(or_parts[0], "&&")
        if "steps.soleur_ai_dnssec.outcome != 'failure'" not in ok_conj:
            errs.append(f"sentry_checkin ok branch missing soleur_ai_dnssec != failure (got {ok_conj!r})")

if errs:
    for e in errs:
        print("WIRING_ERR:", e, file=sys.stderr)
    sys.exit(1)
PY
}

# T13: real workflow wiring passes all structural, order, and 5-reporter fold-in checks.
t13_workflow_wiring_passes() {
  local rc=0
  _check_workflow_wiring "$WF" >"$OUT" 2>&1 || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T13 scheduled-terraform-drift.yml wiring & 5-reporter fold-in pass" ok
  else
    _report "T13 scheduled-terraform-drift.yml wiring" fail "rc=$rc $(cat "$OUT")"
  fi
}

# T14: Guard 1 Row 3 sandbox positive control — dropping reporter fold-in MUST fail RED.
t14_sandbox_mutant_dropped_reporter_fails() {
  local mutant="$TMPD/wf-dropped-reporter.yml"
  python3 -I - "$WF" "$mutant" <<'PY'
import sys
src = open(sys.argv[1], "r", encoding="utf-8").read()
target = "      - name: Email notification (drift/error)\n"
idx = src.find(target)
assert idx != -1, "email step not found"
head, tail = src[:idx], src[idx:]
needle = " || steps.soleur_ai_dnssec.outcome == 'failure'"
if needle in tail:
    tail = tail.replace(needle, "", 1)
else:
    tail = tail.replace("steps.soleur_ai_dnssec.outcome == 'failure' || ", "", 1)
open(sys.argv[2], "w", encoding="utf-8").write(head + tail)
PY
  local rc=0
  _check_workflow_wiring "$mutant" >"$OUT" 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]] && grep -q 'email_send' "$OUT"; then
    _report "T14 sandbox mutant (dropped reporter fold-in) fails RED" ok
  else
    _report "T14 sandbox mutant (dropped reporter fold-in)" fail "expected RED on email_send, got rc=$rc out=$(cat "$OUT")"
  fi
}

# T15: Guard 1 Row 4 sandbox positive control — moving soleur_ai_dnssec after cla_startup_failure MUST fail RED.
t15_sandbox_mutant_reordered_step_fails() {
  local mutant="$TMPD/wf-reordered.yml"
  python3 -I - "$WF" "$mutant" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], "r", encoding="utf-8"))
steps = doc["jobs"]["drift-check"]["steps"]
i_probe = [i for i, s in enumerate(steps) if s.get("id") == "soleur_ai_dnssec"]
i_cla = [i for i, s in enumerate(steps) if s.get("id") == "cla_startup_failure"]
if len(i_probe) == 1 and len(i_cla) == 1:
    probe = steps.pop(i_probe[0])
    i_cla_new = [i for i, s in enumerate(steps) if s.get("id") == "cla_startup_failure"][0]
    steps.insert(i_cla_new + 1, probe)
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    yaml.safe_dump(doc, fh, sort_keys=False)
PY
  local rc=0
  _check_workflow_wiring "$mutant" >"$OUT" 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    _report "T15 sandbox mutant (soleur_ai_dnssec after cla_startup_failure) fails RED" ok
  else
    _report "T15 sandbox mutant (reordered step)" fail "expected RED, got rc=0"
  fi
}

t1_active_passes
t2_pending_passes
t3_disabled_fails
t4_pending_disabled_fails
t5_missing_status_fails
t6_api_success_false_fails
t7_curl_transport_error_fails
t8_non_json_fails
t9_missing_token_refuses
t10_malformed_token_refuses
t11_malformed_zone_id_refuses
t12_xtrace_refused
t13_workflow_wiring_passes
t14_sandbox_mutant_dropped_reporter_fails
t15_sandbox_mutant_reordered_step_fails

total=$((pass + fail))
printf 'Summary: %d/%d passed, %d failed\n' "$pass" "$EXPECTED_TESTS" "$fail"
if [[ "$total" -ne "$EXPECTED_TESTS" ]]; then
  printf 'ACCOUNTING_ERROR: ran %d tests, expected %d\n' "$total" "$EXPECTED_TESTS" >&2
  exit 1
fi
[[ "$fail" -eq 0 ]]
