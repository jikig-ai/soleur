# shellcheck shell=bash
set -euo pipefail
echo ""
echo "--- #13311 / ADR-337 CTO T2: blocking KB semantic canary probe (Layer 6) ---"
# Promoted from dark-launch non-blocking to deploy-blocking after #13455 72h OOM soak passed.
# Blocking failures set CANARY_FAIL_REASON="canary_kb_semantic_probe_failed" and tear down only
# soleur-web-platform-canary (skipping run_sdk_bash_smoke). Pre-Stage-3 probe_absent (pre_rc != 0)
# and #4941 infra exit codes (124/125/126/127/137/143 -> verdict=infra_error) stay non-blocking.
kb_deploy() {
  local d out
  d="$(mktemp -d)"
  if out="$(
    # shellcheck disable=SC2030,SC2031 # subshell-local exports for run_deploy_traced mocks
    export CI_DEPLOY_STATE="$d/state" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" \
      MOCK_DOCKER_STOPRM_LOG="$d/stoprm.log" MOCK_EXEC_ALL_LOG="$d/exec-all.log" \
      MOCK_SMOKE_LOG="$d/smoke.log"
    # shellcheck disable=SC2163 # each kv is a VAR=value pair, exported as such
    for kv in "$@"; do export "$kv"; done
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )"; then
    KB_RC=0
  else
    KB_RC=$?
  fi
  KB_REASON="$(jq -r '.reason' "$d/state" 2>/dev/null || true)"
  KB_EXIT_CODE="$(jq -r '.exit_code' "$d/state" 2>/dev/null || true)"
  KB_TRACE="$(printf '%s\n' "$out" | { grep '^DOCKER_TRACE:' || true; } | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//')"
  KB_LOG="$(cat "$d/logger.txt" 2>/dev/null || true)"
  KB_STOPRM="$(cat "$d/stoprm.log" 2>/dev/null || true)"
  KB_EXEC_ALL="$(cat "$d/exec-all.log" 2>/dev/null || true)"
  KB_SMOKE="$(cat "$d/smoke.log" 2>/dev/null || true)"
  rm -rf "$d"
  return 0
}
kb_tls_deploy() {
  local d out ca_b64
  KB_TRACE=""
  KB_STOPRM=""
  d="$(mktemp -d)"
  ca_b64=""
  if [[ "${IL_CERT_OK:-0}" -eq 1 && -n "${IL_GOOD_B64:-}" ]]; then
    ca_b64="$IL_GOOD_B64"
  elif command -v openssl >/dev/null 2>&1 \
     && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$d/k.pem" -out "$d/good.pem" -days 30 -subj /CN=kb-il-test \
          -addext subjectAltName=IP:10.0.1.40 -addext basicConstraints=critical,CA:FALSE -addext extendedKeyUsage=serverAuth >/dev/null 2>&1; then
    ca_b64="$(base64 < "$d/good.pem" 2>/dev/null | tr -d '\r\n' || true)"
  fi
  if [[ -z "$ca_b64" ]]; then
    KB_RC=99
    KB_REASON="test_prereq_openssl_missing"
    KB_EXIT_CODE=""
    KB_LOG=""
    KB_EXEC_ALL=""
    KB_SMOKE=""
    rm -rf "$d"
    return 0
  fi
  printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\nINNGEST_LINK_TLS=1\nINNGEST_TLS_CA=%s\n' \
    "$ca_b64" > "$d/prd.env"
  : > "$d/il.runs"
  if out="$(
    # shellcheck disable=SC2030,SC2031 # subshell-local exports for run_deploy mocks
    export INNGEST_LINK_DIR="$d/inngest-link" MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_CANARY=1 \
      MOCK_IL_RUN_LOG="$d/il.runs" MOCK_GAK_PRD_BODY="$d/prd.env" \
      CI_DEPLOY_STATE="$d/state" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" \
      MOCK_EXEC_ALL_LOG="$d/exec-all.log" MOCK_SMOKE_LOG="$d/smoke.log"
    # shellcheck disable=SC2163 # each kv is a VAR=value pair, exported as such
    for kv in "$@"; do export "$kv"; done
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )"; then
    KB_RC=0
  else
    KB_RC=$?
  fi
  KB_REASON="$(jq -r '.reason' "$d/state" 2>/dev/null || true)"
  KB_EXIT_CODE="$(jq -r '.exit_code' "$d/state" 2>/dev/null || true)"
  KB_LOG="$(cat "$d/logger.txt" 2>/dev/null || true)"
  KB_EXEC_ALL="$(cat "$d/exec-all.log" 2>/dev/null || true)"
  KB_SMOKE="$(cat "$d/smoke.log" 2>/dev/null || true)"
  rm -rf "$d"
  return 0
}
kb_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == ok ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $1"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $1 (rc=${KB_RC:-?} exit_code=${KB_EXIT_CODE:-?} reason=${KB_REASON:-?} trace=${KB_TRACE:-?} smoke_lines=$(grep -c . <<<"${KB_SMOKE:-}" || true))"
  fi
  return 0
}

KB_STOPRM_CANARY_TWICE="stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"$'\n'"rm -f soleur-plugin-seed"$'\n'"stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"

# KB-1: Passing probe promotes, preserves trailing space on verdict=ok, logs blocking=true, and runs smoke.
kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=0
if [[ "$KB_RC" -eq 0 && "$KB_EXIT_CODE" == "0" && "$KB_REASON" == "ok" \
   && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail="* \
   && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" \
   && -n "$KB_SMOKE" ]]; then
  kb_check "KB-1 passing probe (verdict=ok): promotes, preserves soak-query prefix, runs smoke" ok
else
  kb_check "KB-1 passing probe (verdict=ok): promotes, preserves soak-query prefix, runs smoke" bad
fi

# KB-2: Blocking failures (rc=1 with fail JSON, rc=2, rc=1 with empty output) refuse promotion,
# tear down only canary, skip smoke, write canary_kb_semantic_probe_failed, and log DEPLOY_ROLLBACK.
for _kb_case in "1:failjson" "2:rc2" "1:empty"; do
  _kb_rc="${_kb_case%%:*}"
  _kb_kind="${_kb_case#*:}"
  _kb_want_detail=""
  if [[ "$_kb_kind" == "empty" ]]; then
    kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_rc" "MOCK_KB_SEMANTIC_PROBE_OUT="
  elif [[ "$_kb_kind" == "failjson" ]]; then
    _kb_want_detail='{"verdict":"fail","code":"E_MODEL_SHA256","message":"integrity mismatch"}'
    kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_rc" \
      "MOCK_KB_SEMANTIC_PROBE_OUT=${_kb_want_detail}"
  else
    _kb_want_detail='{"verdict":"fail","code":"E_FTS5_FAILED"}'
    kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_rc" \
      "MOCK_KB_SEMANTIC_PROBE_OUT=${_kb_want_detail}"
  fi
  _kb_detail_ok=0
  if [[ "$_kb_kind" == "empty" ]]; then
    if grep -qE "KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${_kb_rc} blocking=true detail=$" <<< "$KB_LOG"; then
      _kb_detail_ok=1
    fi
  else
    if grep -qF "KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${_kb_rc} blocking=true detail=${_kb_want_detail}" <<< "$KB_LOG"; then
      _kb_detail_ok=1
    fi
  fi
  if [[ "$KB_RC" -eq 1 && "$KB_EXIT_CODE" == "1" && "$KB_REASON" == "canary_kb_semantic_probe_failed" \
     && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm" \
     && "$KB_STOPRM" == "$KB_STOPRM_CANARY_TWICE" \
     && -z "$KB_SMOKE" \
     && "$_kb_detail_ok" -eq 1 \
     && "$KB_LOG" == *"DEPLOY_ROLLBACK: canary failed for "*" (reason=canary_kb_semantic_probe_failed)"* ]]; then
    kb_check "KB-2 blocking failure (${_kb_kind}, rc=${_kb_rc}): canary_kb_semantic_probe_failed, canary-only teardown, smoke skipped" ok
  else
    kb_check "KB-2 blocking failure (${_kb_kind}, rc=${_kb_rc}): canary_kb_semantic_probe_failed, canary-only teardown, smoke skipped" bad
  fi
done
unset _kb_case _kb_rc _kb_kind _kb_want_detail _kb_detail_ok

# KB-3: Pre-Stage-3 rollback image (probe_absent: pre_rc=1 and pre_rc=124) stays non-blocking and skips node.
for _kb_abs in 1 124; do
  kb_deploy "MOCK_KB_SEMANTIC_PROBE_ABSENT=$_kb_abs" MOCK_KB_SEMANTIC_PROBE_RC=1
  if [[ "$KB_RC" -eq 0 && "$KB_EXIT_CODE" == "0" && "$KB_REASON" == "ok" \
     && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${_kb_abs} non_blocking=true"* \
     && "$KB_EXEC_ALL" != *"node /app/scripts/kb-semantic-canary-probe.mjs"* \
     && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" ]]; then
    kb_check "KB-3 probe_absent (pre_rc=${_kb_abs}): non-blocking rollback safety, node exec skipped" ok
  else
    kb_check "KB-3 probe_absent (pre_rc=${_kb_abs}): non-blocking rollback safety, node exec skipped" bad
  fi
done
unset _kb_abs

# KB-4: All six #4941 infrastructure exit codes (124/125/126/127/137/143) log verdict=infra_error non-blocking.
for _kb_irc in 124 125 126 127 137 143; do
  kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 "MOCK_KB_SEMANTIC_PROBE_RC=$_kb_irc" \
    "MOCK_KB_SEMANTIC_PROBE_OUT=infra-fault-rc-${_kb_irc}"
  if [[ "$KB_RC" -eq 0 && "$KB_EXIT_CODE" == "0" && "$KB_REASON" == "ok" \
     && "$KB_LOG" != *"DEPLOY_ROLLBACK"* \
     && "$KB_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" ]] \
     && grep -qF "KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=${_kb_irc} non_blocking=true detail=infra-fault-rc-${_kb_irc}" <<< "$KB_LOG"; then
    kb_check "KB-4 #4941 infra exit code rc=${_kb_irc}: verdict=infra_error, non-blocking, promotes cleanly" ok
  else
    kb_check "KB-4 #4941 infra exit code rc=${_kb_irc}: verdict=infra_error, non-blocking, promotes cleanly" bad
  fi
done
unset _kb_irc

# KB-5: Runtime ordering: inngest_link_canary_check -> run_kb_semantic_canary_probe -> run_sdk_bash_smoke.
kb_tls_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=0
_kb_l_il="$(printf '%s\n' "$KB_EXEC_ALL" | { grep -n 'inngest_link_canary' || true; } | tail -n 1 | cut -d: -f1)"
_kb_l_kb="$(printf '%s\n' "$KB_EXEC_ALL" | { grep -n 'kb-semantic-canary-probe.mjs' || true; } | head -n 1 | cut -d: -f1)"
_kb_l_sm="$(printf '%s\n' "$KB_EXEC_ALL" | { grep -n 'sdk-bash-probe.mjs' || true; } | head -n 1 | cut -d: -f1)"
if [[ "$KB_RC" -eq 0 && "$KB_REASON" == "ok" \
   && -n "$_kb_l_il" && -n "$_kb_l_kb" && -n "$_kb_l_sm" \
   && "$_kb_l_il" -lt "$_kb_l_kb" && "$_kb_l_kb" -lt "$_kb_l_sm" ]]; then
  kb_check "KB-5 runtime ordering: inngest_link_canary (${_kb_l_il}) < kb-semantic-canary-probe (${_kb_l_kb}) < sdk-bash-probe (${_kb_l_sm})" ok
else
  kb_check "KB-5 runtime ordering: inngest_link_canary (${_kb_l_il:-?}) < kb-semantic-canary-probe (${_kb_l_kb:-?}) < sdk-bash-probe (${_kb_l_sm:-?})" bad
fi
unset _kb_l_il _kb_l_kb _kb_l_sm

# KB-6: Upstream inngest_link_canary_check failure short-circuits before run_kb_semantic_canary_probe.
kb_tls_deploy MOCK_IL_NEG=inngest_link_canary_neg=accepted MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=1
if [[ "$KB_RC" -eq 1 && "$KB_REASON" == "canary_inngest_link_failed" \
   && "$KB_EXEC_ALL" != *"kb-semantic-canary-probe.mjs"* ]]; then
  kb_check "KB-6 upstream gate failure short-circuit: inngest_link failure skips kb-semantic probe and preserves reason" ok
else
  kb_check "KB-6 upstream gate failure short-circuit: inngest_link failure skips kb-semantic probe and preserves reason" bad
fi

# KB-7: Realistic 2-line Node 22 ExperimentalWarning stderr merged via 2>&1 on rc=0 collapses to one line and preserves full JSON payload.
_kb_warn_l1='(node:42) ExperimentalWarning: SQLite is an experimental feature and might change at any time'
_kb_warn_l2='(Use `node --trace-warnings ...` to show where the warning was created)'
_kb_warn_json='{"verdict":"ok","files":5,"transformersResolved":true,"sqliteFts5":true,"rssMiB":12.4}'
kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=0 \
  "MOCK_KB_SEMANTIC_PROBE_OUT=${_kb_warn_l1}"$'\n'"${_kb_warn_l2}"$'\n'"${_kb_warn_json}"
_kb_want_flat="KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=${_kb_warn_l1} ${_kb_warn_l2} ${_kb_warn_json}"
_kb_ok_lines="$(printf '%s\n' "$KB_LOG" | { grep -cF "$_kb_want_flat" || true; })"
if [[ "$KB_RC" -eq 0 && "$KB_REASON" == "ok" && "$_kb_ok_lines" -eq 1 ]]; then
  kb_check "KB-7 Node 22 ExperimentalWarning 2-line stderr on rc=0: collapses to single line and preserves full JSON payload" ok
else
  kb_check "KB-7 Node 22 ExperimentalWarning 2-line stderr on rc=0: collapses to single line and preserves full JSON payload" bad
fi
unset _kb_warn_l1 _kb_warn_l2 _kb_warn_json _kb_want_flat _kb_ok_lines

# KB-8: Static source & isolation pins on comment-stripped ci-deploy.sh.
_kb_src_ok="$(python3 - "$DEPLOY_SCRIPT" <<'PYKB8'
import re, sys

with open(sys.argv[1], encoding="utf-8") as fh:
    lines = fh.read().splitlines()

def strip_inline_comment(line: str) -> str:
    if re.match(r'^\s*#', line):
        return ""
    in_sq = False
    in_dq = False
    esc = False
    for idx, ch in enumerate(line):
        if esc:
            esc = False
            continue
        if ch == '\\' and not in_sq:
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
        elif ch == '"' and not in_sq:
            in_dq = not in_dq
        elif ch == '#' and not in_sq and not in_dq and (idx == 0 or line[idx - 1].isspace()):
            return line[:idx].rstrip()
    return line

code = [strip_inline_comment(l) for l in lines]

blocking_calls = [i + 1 for i, l in enumerate(code) if re.match(r'^\s*if \[\[ "\$CANARY_HEALTHY" == "true" \]\] && ! run_kb_semantic_canary_probe; then\s*$', l)]
all_kb_refs = [i + 1 for i, l in enumerate(code) if re.search(r'\brun_kb_semantic_canary_probe\b', l)]
or_true_calls = [i + 1 for i, l in enumerate(code) if re.search(r'\brun_kb_semantic_canary_probe\b.*\|\|\s*true', l)]
inngest_calls = [i + 1 for i, l in enumerate(code) if re.match(r'^\s*if \[\[ "\$CANARY_HEALTHY" == "true" \]\] && ! inngest_link_canary_check; then\s*$', l)]
smoke_calls = [i + 1 for i, l in enumerate(code) if re.match(r'^\s*run_sdk_bash_smoke \|\| true\s*$', l)]

fn_start = next((i for i, l in enumerate(code) if re.match(r'^run_kb_semantic_canary_probe\(\)\s*\{', l)), None)
fn_end = next((i for i in range(fn_start + 1, len(code)) if re.match(r'^\}\s*$', code[i])), None) if fn_start is not None else None
fn_body = "\n".join(code[fn_start:fn_end + 1]) if fn_start is not None and fn_end is not None else ""

exec_lines = [l for l in fn_body.splitlines() if "docker exec" in l]
next_body_line = code[blocking_calls[0]].strip() if len(blocking_calls) == 1 and blocking_calls[0] < len(code) else ""
ok = (
    len(blocking_calls) == 1
    and next_body_line == "CANARY_HEALTHY=false"
    and len(all_kb_refs) == 2
    and len(or_true_calls) == 0
    and len(inngest_calls) == 1
    and len(smoke_calls) == 1
    and inngest_calls[0] < blocking_calls[0] < smoke_calls[0]
    and 'local ctr="soleur-web-platform-canary"' in fn_body
    and len(exec_lines) == 2
    and all('timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT" docker exec "$ctr"' in l and '200>&-' in l for l in exec_lines)
    and any('env -i PATH=/usr/local/bin:/usr/bin:/bin node "$KB_SEMANTIC_CANARY_PROBE"' in l for l in exec_lines)
    and not re.search(r'soleur-web-platform(?!-canary\b)', fn_body)
)
print("ok" if ok else f"bad:blocking={blocking_calls},body={next_body_line},refs={all_kb_refs},or_true={or_true_calls},inngest={inngest_calls},smoke={smoke_calls},execs={len(exec_lines)}")
PYKB8
)"
if [[ "$_kb_src_ok" == "ok" ]]; then
  kb_check "KB-8 static source & isolation pins (single blocking call, ordering, canary-only, env -i, 200>&-, timeout)" ok
else
  kb_check "KB-8 static source & isolation pins ($_kb_src_ok)" bad
fi
unset _kb_src_ok

# KB-9: Guard mutation self-checks (anchored 2-line fail mutant, #4941 mutant, and probe_absent mutant; verified landed via ! cmp -s).
_kb_mut_dir="$(mktemp -d)"
_kb_mut1="$_kb_mut_dir/ci-deploy-mut1.sh"
_kb_mut2="$_kb_mut_dir/ci-deploy-mut2.sh"
_kb_mut3="$_kb_mut_dir/ci-deploy-mut3.sh"
_kb_mut_prep="$(python3 - "$DEPLOY_SCRIPT" "$_kb_mut1" "$_kb_mut2" "$_kb_mut3" <<'PYKB9'
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    src = fh.read()
needle1 = '  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"\n  return 1'
repl1 = '  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"\n  return 0'
needle2 = '    124|125|126|127|137|143)'
repl2 = '    124|125|126|127|143)'
needle3 = '    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true" || true\n    return 0'
repl3 = '    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true" || true\n    return 1'

if src.count(needle1) != 1 or src.count(needle2) != 1 or src.count(needle3) != 1:
    print(f"missing:{src.count(needle1)}:{src.count(needle2)}:{src.count(needle3)}")
    sys.exit(0)

with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write(src.replace(needle1, repl1, 1))
with open(sys.argv[3], "w", encoding="utf-8") as fh:
    fh.write(src.replace(needle2, repl2, 1))
with open(sys.argv[4], "w", encoding="utf-8") as fh:
    fh.write(src.replace(needle3, repl3, 1))
print("ok")
PYKB9
)"
if [[ "$_kb_mut_prep" == "ok" ]] && ! cmp -s "$DEPLOY_SCRIPT" "$_kb_mut1" && ! cmp -s "$DEPLOY_SCRIPT" "$_kb_mut2" && ! cmp -s "$DEPLOY_SCRIPT" "$_kb_mut3"; then
  # Mutant 1: return 1 -> return 0 on fail branch must produce exact inverse (promotes rc=0/ok despite fail log).
  DEPLOY_SCRIPT="$_kb_mut1" kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=1
  _kb_m1_caught=0
  if [[ "$KB_RC" -eq 0 && "$KB_REASON" == "ok" && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=fail rc=1 blocking=true"* ]]; then _kb_m1_caught=1; fi
  # Mutant 2: dropping 137 from #4941 case must produce exact inverse (blocks rc=1 with canary_kb_semantic_probe_failed).
  DEPLOY_SCRIPT="$_kb_mut2" kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=0 MOCK_KB_SEMANTIC_PROBE_RC=137
  _kb_m2_caught=0
  if [[ "$KB_RC" -eq 1 && "$KB_REASON" == "canary_kb_semantic_probe_failed" && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=fail rc=137 blocking=true"* ]]; then _kb_m2_caught=1; fi
  # Mutant 3: return 0 -> return 1 on probe_absent branch must produce exact inverse (blocks rc=1 despite probe_absent log).
  DEPLOY_SCRIPT="$_kb_mut3" kb_deploy MOCK_KB_SEMANTIC_PROBE_ABSENT=1 MOCK_KB_SEMANTIC_PROBE_RC=0
  _kb_m3_caught=0
  if [[ "$KB_RC" -eq 1 && "$KB_LOG" == *"KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=1 non_blocking=true"* ]]; then _kb_m3_caught=1; fi
  if [[ "$_kb_m1_caught" -eq 1 && "$_kb_m2_caught" -eq 1 && "$_kb_m3_caught" -eq 1 ]]; then
    kb_check "KB-9 guard mutation self-checks (fail return 1->0, dropping 137, probe_absent return 0->1 all produce exact inverse)" ok
  else
    kb_check "KB-9 guard mutation self-checks (m1=${_kb_m1_caught} m2=${_kb_m2_caught} m3=${_kb_m3_caught})" bad
  fi
  unset _kb_m1_caught _kb_m2_caught _kb_m3_caught
else
  kb_check "KB-9 guard mutation self-checks (mutants did not land: ${_kb_mut_prep:-cmp})" bad
fi
rm -rf "$_kb_mut_dir"
unset _kb_mut_dir _kb_mut1 _kb_mut2 _kb_mut3 _kb_mut_prep KB_STOPRM_CANARY_TWICE KB_RC KB_REASON KB_EXIT_CODE KB_TRACE KB_LOG KB_STOPRM KB_EXEC_ALL KB_SMOKE
unset -f kb_deploy kb_tls_deploy kb_check
