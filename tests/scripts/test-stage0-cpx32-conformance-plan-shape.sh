#!/usr/bin/env bash
# Offline unit suite for scripts/stage0-cpx32-conformance-plan-shape.sh and
# tests/scripts/lib/stage0-cpx32-conformance-gate.sh (Ref #9844, #9859, #14941).
set -uo pipefail
export LC_ALL=C

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PLAN_GUARD="${REPO_ROOT}/scripts/stage0-cpx32-conformance-plan-shape.sh"
GATE_LIB="${REPO_ROOT}/tests/scripts/lib/stage0-cpx32-conformance-gate.sh"
# shellcheck source=/dev/null
source "${GATE_LIB}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf 'FAIL: %s\n' "$1" >&2; }

# Positive control (ADR-193)
_p=$passes; _f=$fails
pass "self-check: pass() increments"
fail "self-check: fail() increments (expected)"
if [[ $((passes - _p)) -ne 1 || $((fails - _f)) -ne 1 ]]; then
  printf '[FATAL] verdict helpers failed to count\n' >&2
  exit 1
fi
passes=$_p; fails=$_f

# 1. --check-root on real repo root
cases=$((cases + 1))
OUT="$(bash "${PLAN_GUARD}" --check-root "${REPO_ROOT}/infra/stage0-cpx32-conformance" 2>&1)"
rc=$?
if [[ "$rc" -eq 0 && "$OUT" == PASS* ]]; then
  pass "--check-root passes on real infra/stage0-cpx32-conformance"
else
  fail "--check-root failed on real root (rc=${rc}): ${OUT}"
fi

# 2. Generate valid apply & destroy fixtures + mutated fixtures inside TMP_DIR via python3
python3 - "${TMP_DIR}" <<'PY'
import copy, json, pathlib, sys

tmp = pathlib.Path(sys.argv[1])

valid_apply = {
    "format_version": "1.2",
    "configuration": {
        "root_module": {
            "resources": [
                {"address": "tls_private_key.conformance", "mode": "managed", "type": "tls_private_key"},
                {"address": "hcloud_ssh_key.conformance", "mode": "managed", "type": "hcloud_ssh_key"},
                {"address": "hcloud_firewall.conformance", "mode": "managed", "type": "hcloud_firewall"},
                {"address": "hcloud_server.conformance", "mode": "managed", "type": "hcloud_server"},
                {"address": "data.hcloud_server_type.conformance", "mode": "data", "type": "hcloud_server_type"},
            ]
        }
    },
    "resource_changes": [
        {
            "address": "data.hcloud_server_type.conformance",
            "mode": "data",
            "type": "hcloud_server_type",
            "change": {"actions": ["read"], "before": None, "after": {"name": "cpx32"}},
        },
        {
            "address": "tls_private_key.conformance",
            "mode": "managed",
            "type": "tls_private_key",
            "change": {"actions": ["create"], "before": None, "after": {"algorithm": "ED25519"}},
        },
        {
            "address": "hcloud_ssh_key.conformance",
            "mode": "managed",
            "type": "hcloud_ssh_key",
            "change": {"actions": ["create"], "before": None, "after": {"name": "soleur-stage0-cpx32-123-ssh"}},
        },
        {
            "address": "hcloud_firewall.conformance",
            "mode": "managed",
            "type": "hcloud_firewall",
            "change": {
                "actions": ["create"],
                "before": None,
                "after": {
                    "name": "soleur-stage0-cpx32-123-fw",
                    "apply_to": [],
                    "rule": [{"direction": "out", "protocol": "tcp", "port": "443"}],
                },
                "after_unknown": {"apply_to": []},
            },
        },
        {
            "address": "hcloud_server.conformance",
            "mode": "managed",
            "type": "hcloud_server",
            "change": {
                "actions": ["create"],
                "before": None,
                "after": {
                    "name": "soleur-stage0-cpx32-123",
                    "server_type": "cpx32",
                    "location": "hel1",
                    "image": "ubuntu-26.04",
                    "network": [],
                    "placement_group_id": None,
                    "public_net": [{"ipv4_enabled": True, "ipv6_enabled": False}],
                },
                "after_unknown": {"network": [], "placement_group_id": False},
            },
        },
    ],
}

(tmp / "apply-valid.json").write_text(json.dumps(valid_apply), encoding="utf-8")

# Mutants for apply
def write_mut(name, fn):
    m = copy.deepcopy(valid_apply)
    fn(m)
    (tmp / f"apply-{name}.json").write_text(json.dumps(m), encoding="utf-8")

write_mut("inbound-fw", lambda d: d["resource_changes"][3]["change"]["after"]["rule"].append({"direction": "in", "protocol": "tcp", "port": "22"}))
write_mut("wrong-type", lambda d: d["resource_changes"][4]["change"]["after"].update({"server_type": "cx33"}))
write_mut("wrong-loc", lambda d: d["resource_changes"][4]["change"]["after"].update({"location": "fsn1"}))
write_mut("wrong-img", lambda d: d["resource_changes"][4]["change"]["after"].update({"image": "ubuntu-24.04"}))
write_mut("priv-net", lambda d: d["resource_changes"][4]["change"]["after"].update({"network": [{"network_id": 1}]}))
write_mut("unlisted-vol", lambda d: d["resource_changes"].append({"address": "hcloud_volume.extra", "mode": "managed", "type": "hcloud_volume", "change": {"actions": ["create"], "after": {}}}))
write_mut("importing", lambda d: d["resource_changes"][4]["change"].update({"importing": {"id": "123"}}))
write_mut("empty", lambda d: d.update({"resource_changes": []}))

valid_destroy = {
    "format_version": "1.2",
    "resource_changes": [
        {
            "address": "hcloud_server.conformance",
            "mode": "managed",
            "type": "hcloud_server",
            "change": {"actions": ["delete"], "before": {"name": "soleur-stage0-cpx32-123", "delete_protection": False}, "after": None},
        },
        {
            "address": "hcloud_firewall.conformance",
            "mode": "managed",
            "type": "hcloud_firewall",
            "change": {"actions": ["delete"], "before": {"name": "soleur-stage0-cpx32-123-fw"}, "after": None},
        },
    ],
}
(tmp / "destroy-valid.json").write_text(json.dumps(valid_destroy), encoding="utf-8")

bad_destroy_prot = copy.deepcopy(valid_destroy)
bad_destroy_prot["resource_changes"][0]["change"]["before"]["delete_protection"] = True
(tmp / "destroy-protected.json").write_text(json.dumps(bad_destroy_prot), encoding="utf-8")

bad_destroy_prefix = copy.deepcopy(valid_destroy)
bad_destroy_prefix["resource_changes"][0]["change"]["before"]["name"] = "soleur-web-platform"
(tmp / "destroy-prod-prefix.json").write_text(json.dumps(bad_destroy_prefix), encoding="utf-8")

valid_evidence = {
    "schema": "soleur.stage0_cpx32_evidence.v1",
    "run_id": "1234567890",
    "repo_commit_sha": "a" * 40,
    "report_sha256": "b" * 64,
    "server_type": "cpx32",
    "location": "hel1",
    "image": "ubuntu-26.04",
    "max_hours": 2,
    "worst_case_vat_incl_usd": 0.1406,
    "pre_k3s_ordering_verified": True,
    "stages": {
        "baseline": {"status": "ok"},
        "arm_a_s2": {"status": "ok"},
        "s5_nftables": {"status": "ok"},
        "s6_parity": {"status": "ok", "stage0_pre_luks_cpx32_parity": True, "inner_bwrap_disabled": True},
        "arm_b_k3s": {"status": "ok"},
    },
    "teardown": {"destroy_ok": True, "surviving_resources": 0, "endpoints_checked": 6},
}
(tmp / "evidence-valid.json").write_text(json.dumps(valid_evidence), encoding="utf-8")

def write_ev(name, fn):
    m = copy.deepcopy(valid_evidence)
    fn(m)
    (tmp / f"evidence-{name}.json").write_text(json.dumps(m), encoding="utf-8")

write_ev("missing-stage", lambda d: d["stages"].pop("arm_b_k3s"))
write_ev("orphan", lambda d: d["teardown"].update({"surviving_resources": 1}))
write_ev("destroy-false", lambda d: d["teardown"].update({"destroy_ok": False}))
write_ev("spend-over", lambda d: d.update({"worst_case_vat_incl_usd": 5.01}))
write_ev("s6-bwrap", lambda d: d["stages"]["s6_parity"].update({"inner_bwrap_disabled": False}))
write_ev("pre-k3s-false", lambda d: d.update({"pre_k3s_ordering_verified": False}))
(tmp / "evidence-nan.json").write_text(json.dumps(valid_evidence).replace("0.1406", "NaN"), encoding="utf-8")
PY

run_plan_case() {
  local label="$1" file="$2" mode="$3" want_rc="$4"
  cases=$((cases + 1))
  local rc=0
  bash "${PLAN_GUARD}" "${TMP_DIR}/${file}" "${mode}" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq "$want_rc" ]]; then
    pass "$label"
  else
    fail "$label (got rc=${rc}, want ${want_rc})"
  fi
}

run_plan_case "valid apply plan passes (incl. TF 1.10 empty after_unknown)" "apply-valid.json" "create" 0
run_plan_case "apply rejects inbound firewall rule" "apply-inbound-fw.json" "create" 1
run_plan_case "apply rejects non-cpx32 server_type" "apply-wrong-type.json" "create" 1
run_plan_case "apply rejects non-hel1 location" "apply-wrong-loc.json" "create" 1
run_plan_case "apply rejects non-ubuntu-26.04 image" "apply-wrong-img.json" "create" 1
run_plan_case "apply rejects private network block" "apply-priv-net.json" "create" 1
run_plan_case "apply rejects unlisted hcloud_volume" "apply-unlisted-vol.json" "create" 1
run_plan_case "apply rejects importing action" "apply-importing.json" "create" 1
run_plan_case "apply rejects empty resource_changes" "apply-empty.json" "create" 1
run_plan_case "valid destroy plan passes" "destroy-valid.json" "destroy" 0
run_plan_case "destroy rejects delete_protection=true" "destroy-protected.json" "destroy" 1
run_plan_case "destroy rejects production server prefix" "destroy-prod-prefix.json" "destroy" 1

run_ev_case() {
  local label="$1" file="$2" want_rc="$3"
  cases=$((cases + 1))
  local rc=0
  stage0_cpx32_grade_evidence "${TMP_DIR}/${file}" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq "$want_rc" ]]; then
    pass "$label"
  else
    fail "$label (got rc=${rc}, want ${want_rc})"
  fi
}

run_ev_case "valid evidence JSON grades PASS" "evidence-valid.json" 0
run_ev_case "evidence rejects missing stage" "evidence-missing-stage.json" 1
run_ev_case "evidence rejects surviving_resources=1" "evidence-orphan.json" 1
run_ev_case "evidence rejects destroy_ok=false" "evidence-destroy-false.json" 1
run_ev_case "evidence rejects spend > USD 5.00" "evidence-spend-over.json" 1
run_ev_case "evidence rejects inner_bwrap_disabled=false" "evidence-s6-bwrap.json" 1
run_ev_case "evidence rejects pre_k3s_ordering_verified=false" "evidence-pre-k3s-false.json" 1
run_ev_case "evidence rejects non-standard JSON NaN" "evidence-nan.json" 1

MIN_CASES=21
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] case count %d below MIN_CASES %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '[FATAL] accounting mismatch: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh: FAIL (%d/%d failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh: PASS (%d/%d)\n' "$passes" "$cases"
