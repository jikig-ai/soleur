#!/usr/bin/env bash
# tests/scripts/lib/stage0-cpx32-conformance-gate.sh
#
# Offline fail-closed verifier for Stage-0 bundled S2 Phase B + S0 cpx32 conformance evidence
# JSON (`soleur.stage0_cpx32_evidence.v1`, Ref #9844, #9859, #14941).
#
# Validates:
#   - strict JSON (rejecting NaN / Infinity via parse_constant)
#   - schema == "soleur.stage0_cpx32_evidence.v1"
#   - server_type == "cpx32", location == "hel1", image == "ubuntu-26.04"
#   - 1 <= max_hours <= 4, finite worst_case_vat_incl_usd in (0, 5.00]
#   - valid 40-char lowercase repo_commit_sha and 64-char lowercase report_sha256
#   - all 5 stages present and status == "ok": baseline, arm_a_s2, s5_nftables, s6_parity, arm_b_k3s
#   - pre_k3s_ordering_verified == true (Stages 1-4 completed before k3s install)
#   - s6_parity.stage0_pre_luks_cpx32_parity == true and s6_parity.inner_bwrap_disabled == true
#   - teardown: { destroy_ok == true, surviving_resources == 0 (strict int, not bool), endpoints_checked == 6 }
#
# Never exits the caller shell when sourced; returns 0 (PASS) or 1 (HOLD).

stage0_cpx32_grade_evidence() {
  local json_path="${1:-}"
  if [[ -z "$json_path" || ! -r "$json_path" ]]; then
    echo "HOLD reason=unreadable_evidence_json"
    return 1
  fi
  python3 - "$json_path" <<'PY'
import json
import math
import re
import sys

def reject_const(val):
    raise ValueError(f"non-standard JSON constant {val!r}")

try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        doc = json.load(fh, parse_constant=reject_const)
except Exception as exc:
    print(f"HOLD reason=invalid_json detail={exc}")
    sys.exit(1)

if not isinstance(doc, dict):
    print("HOLD reason=non_object_evidence")
    sys.exit(1)

errors = []
if doc.get("schema") != "soleur.stage0_cpx32_evidence.v1":
    errors.append("invalid_schema")
if doc.get("server_type") != "cpx32":
    errors.append("server_type_not_cpx32")
if doc.get("location") != "hel1":
    errors.append("location_not_hel1")
if doc.get("image") != "ubuntu-26.04":
    errors.append("image_not_ubuntu_26_04")

mh = doc.get("max_hours")
if not isinstance(mh, int) or isinstance(mh, bool) or mh < 1 or mh > 4:
    errors.append("max_hours_out_of_range")

usd = doc.get("worst_case_vat_incl_usd")
if not isinstance(usd, (int, float)) or isinstance(usd, bool) or not math.isfinite(usd) or usd <= 0 or usd > 5.00:
    errors.append("spend_exceeds_5_usd_cap")

run_id = doc.get("run_id")
if not isinstance(run_id, str) or not re.fullmatch(r"[0-9]{1,20}", run_id):
    errors.append("invalid_run_id")

sha = doc.get("repo_commit_sha")
if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{40}", sha):
    errors.append("invalid_repo_commit_sha")

rsha = doc.get("report_sha256")
if not isinstance(rsha, str) or not re.fullmatch(r"[0-9a-f]{64}", rsha):
    errors.append("invalid_report_sha256")

if doc.get("report_sha256_verified") is not True:
    errors.append("report_sha256_not_verified")

if doc.get("pre_k3s_ordering_verified") is not True:
    errors.append("pre_k3s_ordering_not_verified")

summary = doc.get("summary")
if not isinstance(summary, dict):
    errors.append("missing_summary_object")
else:
    ev = summary.get("evaluation")
    if not isinstance(ev, dict):
        errors.append("missing_summary_evaluation")
    else:
        if ev.get("overallPassed") is not True:
            errors.append("summary_evaluation_not_passed")
        if ev.get("selectedArm") not in ("arm_a_bespoke_runsc", "arm_b_k3s_agent_sandbox_gvisor"):
            errors.append("summary_invalid_selected_arm")

stages = doc.get("stages")
if not isinstance(stages, dict):
    errors.append("missing_stages_object")
else:
    for name in ("baseline", "arm_a_s2", "s5_nftables", "s6_parity", "arm_b_k3s"):
        st = stages.get(name)
        if not isinstance(st, dict) or st.get("status") != "ok":
            errors.append(f"stage_{name}_not_ok")
    s6 = stages.get("s6_parity")
    if isinstance(s6, dict):
        if s6.get("stage0_pre_luks_cpx32_parity") is not True:
            errors.append("s6_missing_pre_luks_honesty_flag")
        if s6.get("inner_bwrap_disabled") is not True:
            errors.append("s6_inner_bwrap_not_disabled")

td = doc.get("teardown")
if not isinstance(td, dict):
    errors.append("missing_teardown_object")
else:
    if td.get("destroy_ok") is not True:
        errors.append("teardown_destroy_not_ok")
    surv = td.get("surviving_resources")
    if not isinstance(surv, int) or isinstance(surv, bool) or surv != 0:
        errors.append("teardown_surviving_resources_nonzero")
    ep = td.get("endpoints_checked")
    if not isinstance(ep, int) or isinstance(ep, bool) or ep < 6:
        errors.append("teardown_endpoints_checked_lt_6")

if errors:
    print("HOLD reason=evidence_failed details=" + ",".join(errors))
    sys.exit(1)

print("PASS reason=stage0_cpx32_evidence_verified stages=5 surviving_resources=0")
PY
}
