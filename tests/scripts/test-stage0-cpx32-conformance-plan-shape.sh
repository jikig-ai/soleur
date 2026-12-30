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

# 1. --check-root on real repo root + mutated root with extra .tf.json
cases=$((cases + 1))
OUT="$(bash "${PLAN_GUARD}" --check-root "${REPO_ROOT}/infra/stage0-cpx32-conformance" 2>&1)"
rc=$?
if [[ "$rc" -eq 0 && "$OUT" == PASS* ]]; then
  pass "--check-root passes on real infra/stage0-cpx32-conformance"
else
  fail "--check-root failed on real root (rc=${rc}): ${OUT}"
fi

cp -R "${REPO_ROOT}/infra/stage0-cpx32-conformance" "${TMP_DIR}/bad-root"
printf '{"resource":{}}\n' > "${TMP_DIR}/bad-root/evil.tf.json"
cases=$((cases + 1))
rc=0
bash "${PLAN_GUARD}" --check-root "${TMP_DIR}/bad-root" >/dev/null 2>&1 || rc=$?
if [[ "$rc" -ne 0 ]]; then
  pass "--check-root rejects extra *.tf.json smuggling"
else
  fail "--check-root failed to reject extra *.tf.json"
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
                {
                    "address": "hcloud_server.conformance",
                    "mode": "managed",
                    "type": "hcloud_server",
                    "expressions": {
                        "firewall_ids": {"references": ["hcloud_firewall.conformance.id"]},
                        "public_net": [
                            {
                                "ipv4_enabled": {"constant_value": True},
                                "ipv6_enabled": {"constant_value": False},
                            }
                        ],
                    },
                },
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
                    "delete_protection": False,
                    "firewall_ids": None,
                    "public_net": [{"ipv4_enabled": True, "ipv6_enabled": False}],
                },
                "after_unknown": {
                    "network": [],
                    "placement_group_id": False,
                    "delete_protection": False,
                    "firewall_ids": [True],
                    "public_net": [{"ipv4": True, "ipv6": True}],
                },
            },
        },
    ],
}

(tmp / "apply-valid.json").write_text(json.dumps(valid_apply), encoding="utf-8")

# Mutants & alternates for apply
def write_mut(name, fn):
    m = copy.deepcopy(valid_apply)
    fn(m)
    (tmp / f"apply-{name}.json").write_text(json.dumps(m), encoding="utf-8")

# Permitted alternate valid shapes (non-canonical must-PASS)
write_mut(
    "pnet-explicit-null-empty-unknown",
    lambda d: (
        d["resource_changes"][4]["change"]["after"].update(
            {"public_net": [{"ipv4_enabled": True, "ipv6_enabled": False, "ipv4": None, "ipv6": None}]}
        ),
        d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{}]}),
    ),
)
write_mut(
    "pnet-omitted-unknown",
    lambda d: d["resource_changes"][4]["change"]["after_unknown"].pop("public_net", None),
)
write_mut(
    "pnet-explicit-false-unknown",
    lambda d: d["resource_changes"][4]["change"]["after_unknown"].update(
        {"public_net": [{"ipv4_enabled": False, "ipv6_enabled": False, "ipv4": True, "ipv6": True}]}
    ),
)
write_mut(
    "pnet-single-ipv4-unknown",
    lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv4": True}]}),
)

# Negative mutants
write_mut("inbound-fw", lambda d: d["resource_changes"][3]["change"]["after"]["rule"].append({"direction": "in", "protocol": "tcp", "port": "22"}))
write_mut("wrong-type", lambda d: d["resource_changes"][4]["change"]["after"].update({"server_type": "cx33"}))
write_mut("wrong-loc", lambda d: d["resource_changes"][4]["change"]["after"].update({"location": "fsn1"}))
write_mut("wrong-img", lambda d: d["resource_changes"][4]["change"]["after"].update({"image": "ubuntu-24.04"}))
write_mut("priv-net", lambda d: d["resource_changes"][4]["change"]["after"].update({"network": [{"network_id": 1}]}))
write_mut("unlisted-vol", lambda d: d["resource_changes"].append({"address": "hcloud_volume.extra", "mode": "managed", "type": "hcloud_volume", "change": {"actions": ["create"], "after": {}}}))
write_mut("importing", lambda d: d["resource_changes"][4]["change"].update({"importing": {"id": "123"}}))
write_mut("empty", lambda d: d.update({"resource_changes": []}))
write_mut("provisioner", lambda d: d["configuration"]["root_module"]["resources"][3].update({"provisioners": [{"type": "remote-exec"}]}))
write_mut("no-fw-ids", lambda d: (d["resource_changes"][4]["change"]["after"].update({"firewall_ids": []}), d["resource_changes"][4]["change"]["after_unknown"].update({"firewall_ids": False})))
write_mut("no-public-net", lambda d: d["resource_changes"][4]["change"]["after"].update({"public_net": []}))
write_mut("delete-prot", lambda d: d["resource_changes"][4]["change"]["after"].update({"delete_protection": True}))
write_mut("fw-after-unknown-bool", lambda d: d["resource_changes"][3]["change"].update({"after_unknown": True}))
write_mut("tls-after-not-dict", lambda d: d["resource_changes"][1]["change"].update({"after": []}))
write_mut("rc-non-str-addr", lambda d: d["resource_changes"].append({"address": ["hcloud_server.conformance"], "mode": "managed", "type": "hcloud_server", "change": {"actions": ["create"], "after": {}}}))
write_mut("pg-bool-false", lambda d: d["resource_changes"][4]["change"]["after"].update({"placement_group_id": False}))

# Negative after_unknown.public_net mutants
write_mut("pnet-unk-true", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": True}))
write_mut("pnet-unk-false", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": False}))
write_mut("pnet-unk-empty-list", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": []}))
write_mut("pnet-unk-two-blocks", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{}, {}]}))
write_mut("pnet-unk-list-true", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [True]}))
write_mut("pnet-unk-ipv4-enabled", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv4_enabled": True, "ipv4": True, "ipv6": True}]}))
write_mut("pnet-unk-ipv6-enabled", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv6_enabled": True, "ipv4": True, "ipv6": True}]}))
write_mut("pnet-unk-extra-true", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv4": True, "ipv6": True, "extra_attr": True}]}))
write_mut("pnet-unk-extra-false", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"extra_attr": False}]}))
write_mut("pnet-unk-nested", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv4": {"nested": True}}]}))
write_mut("pnet-unk-int", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv4": 1}]}))
write_mut("pnet-unk-zero", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv4_enabled": 0}]}))
write_mut("pnet-unk-str", lambda d: d["resource_changes"][4]["change"]["after_unknown"].update({"public_net": [{"ipv4": "true"}]}))

# Negative after.public_net[0] mutants
write_mut("pnet-two-blocks", lambda d: d["resource_changes"][4]["change"]["after"]["public_net"].append({"ipv4_enabled": True, "ipv6_enabled": False}))
write_mut("pnet-ipv4-disabled", lambda d: d["resource_changes"][4]["change"]["after"]["public_net"][0].update({"ipv4_enabled": False}))
write_mut("pnet-ipv4-int", lambda d: d["resource_changes"][4]["change"]["after"]["public_net"][0].update({"ipv4_enabled": 1}))
write_mut("pnet-ipv6-enabled", lambda d: d["resource_changes"][4]["change"]["after"]["public_net"][0].update({"ipv6_enabled": True}))
write_mut("pnet-ipv6-int", lambda d: d["resource_changes"][4]["change"]["after"]["public_net"][0].update({"ipv6_enabled": 0}))
write_mut("pnet-static-ipv4", lambda d: d["resource_changes"][4]["change"]["after"]["public_net"][0].update({"ipv4": 12345}))
write_mut("pnet-static-ipv6", lambda d: d["resource_changes"][4]["change"]["after"]["public_net"][0].update({"ipv6": 67890}))

# Negative configuration mutants (computed primary_ip smuggling & dispatch bypass)
write_mut("cfg-smuggle-ipv4", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"]["public_net"][0].update({"ipv4": {"references": ["hcloud_primary_ip.smuggled.id"]}}))
write_mut("cfg-smuggle-ipv6", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"]["public_net"][0].update({"ipv6": {"references": ["hcloud_primary_ip.smuggled_v6.id"]}}))
write_mut("cfg-pnet-extra-key", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"]["public_net"][0].update({"extra": {"constant_value": True}}))
write_mut("cfg-pnet-non-dict-val", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"]["public_net"][0].update({"ipv4_enabled": True}))
write_mut("cfg-pnet-two-blocks", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"]["public_net"].append({"ipv4_enabled": {"constant_value": True}, "ipv6_enabled": {"constant_value": False}}))
write_mut("cfg-pnet-empty-list", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"].update({"public_net": []}))
write_mut("cfg-pnet-non-dict-elem", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"].update({"public_net": [True]}))
write_mut("cfg-pnet-missing", lambda d: d["configuration"]["root_module"]["resources"][3]["expressions"].pop("public_net"))
write_mut("cfg-missing-server", lambda d: d["configuration"]["root_module"]["resources"].pop(3))
write_mut("cfg-dup-server", lambda d: d["configuration"]["root_module"]["resources"].append(copy.deepcopy(d["configuration"]["root_module"]["resources"][3])))
write_mut("cfg-resources-not-list", lambda d: d["configuration"]["root_module"].update({"resources": {}}))
write_mut("cfg-not-dict", lambda d: d.update({"configuration": []}))
write_mut("cfg-missing-root-module", lambda d: d.update({"configuration": {}}))
write_mut("cfg-server-missing-expressions", lambda d: d["configuration"]["root_module"]["resources"][3].pop("expressions"))
write_mut("cfg-server-non-dict-expressions", lambda d: d["configuration"]["root_module"]["resources"][3].update({"expressions": []}))
write_mut("cfg-non-str-address", lambda d: d["configuration"]["root_module"]["resources"].append({"address": ["x"], "mode": "managed", "type": "hcloud_server"}))
write_mut("cfg-omitted", lambda d: d.pop("configuration"))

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

destroy_with_config = copy.deepcopy(valid_destroy)
destroy_with_config["configuration"] = copy.deepcopy(valid_apply["configuration"])
(tmp / "destroy-with-config.json").write_text(json.dumps(destroy_with_config), encoding="utf-8")

destroy_empty_with_config = {
    "format_version": "1.2",
    "configuration": copy.deepcopy(valid_apply["configuration"]),
}
(tmp / "destroy-empty-with-config.json").write_text(json.dumps(destroy_empty_with_config), encoding="utf-8")

destroy_cfg_omitted_resources = copy.deepcopy(valid_destroy)
destroy_cfg_omitted_resources["configuration"] = {"root_module": {}}
(tmp / "destroy-cfg-omitted-resources.json").write_text(json.dumps(destroy_cfg_omitted_resources), encoding="utf-8")

destroy_cfg_omitted_expressions = copy.deepcopy(destroy_with_config)
destroy_cfg_omitted_expressions["configuration"]["root_module"]["resources"][3].pop("expressions")
(tmp / "destroy-cfg-omitted-expressions.json").write_text(json.dumps(destroy_cfg_omitted_expressions), encoding="utf-8")

destroy_cfg_empty_expressions = copy.deepcopy(destroy_with_config)
destroy_cfg_empty_expressions["configuration"]["root_module"]["resources"][3]["expressions"] = {}
(tmp / "destroy-cfg-empty-expressions.json").write_text(json.dumps(destroy_cfg_empty_expressions), encoding="utf-8")

bad_destroy_cfg_null = copy.deepcopy(valid_destroy)
bad_destroy_cfg_null["configuration"] = None
(tmp / "destroy-cfg-null.json").write_text(json.dumps(bad_destroy_cfg_null), encoding="utf-8")

bad_destroy_cfg_null_res = copy.deepcopy(valid_destroy)
bad_destroy_cfg_null_res["configuration"] = {"root_module": {"resources": None}}
(tmp / "destroy-cfg-null-resources.json").write_text(json.dumps(bad_destroy_cfg_null_res), encoding="utf-8")

bad_destroy_before_null = copy.deepcopy(valid_destroy)
bad_destroy_before_null["resource_changes"][0]["change"]["before"] = None
(tmp / "destroy-before-null.json").write_text(json.dumps(bad_destroy_before_null), encoding="utf-8")

bad_destroy_cfg_bad_expr = copy.deepcopy(destroy_with_config)
bad_destroy_cfg_bad_expr["configuration"]["root_module"]["resources"][3]["expressions"] = None
(tmp / "destroy-cfg-bad-expressions.json").write_text(json.dumps(bad_destroy_cfg_bad_expr), encoding="utf-8")

bad_destroy_cfg_prov = copy.deepcopy(destroy_with_config)
bad_destroy_cfg_prov["configuration"]["root_module"]["resources"][3]["provisioners"] = [{"type": "local-exec"}]
(tmp / "destroy-cfg-provisioner.json").write_text(json.dumps(bad_destroy_cfg_prov), encoding="utf-8")

bad_destroy_prot = copy.deepcopy(valid_destroy)
bad_destroy_prot["resource_changes"][0]["change"]["before"]["delete_protection"] = True
(tmp / "destroy-protected.json").write_text(json.dumps(bad_destroy_prot), encoding="utf-8")

bad_destroy_prefix = copy.deepcopy(valid_destroy)
bad_destroy_prefix["resource_changes"][0]["change"]["before"]["name"] = "soleur-web-platform"
(tmp / "destroy-prod-prefix.json").write_text(json.dumps(bad_destroy_prefix), encoding="utf-8")

bad_destroy_missing_name = copy.deepcopy(valid_destroy)
bad_destroy_missing_name["resource_changes"][0]["change"]["before"].pop("name")
(tmp / "destroy-missing-name.json").write_text(json.dumps(bad_destroy_missing_name), encoding="utf-8")

valid_evidence = {
    "schema": "soleur.stage0_cpx32_evidence.v1",
    "run_id": "1234567890",
    "repo_commit_sha": "a" * 40,
    "report_sha256": "b" * 64,
    "report_sha256_verified": True,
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
    "summary": {
        "status": "ok",
        "evaluation": {"overallPassed": True, "selectedArm": "arm_a_bespoke_runsc"},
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
write_ev("bool-max-hours", lambda d: d.update({"max_hours": True}))
write_ev("endpoints-5", lambda d: d["teardown"].update({"endpoints_checked": 5}))
write_ev("sha-newline", lambda d: d.update({"repo_commit_sha": ("a" * 40) + "\n"}))
write_ev("sha-unverified", lambda d: d.update({"report_sha256_verified": False}))
write_ev("missing-eval", lambda d: d["summary"].pop("evaluation"))
(tmp / "evidence-nan.json").write_text(json.dumps(valid_evidence).replace("0.1406", "NaN"), encoding="utf-8")
PY

run_plan_case() {
  local label="$1" file="$2" mode="$3" want_rc="$4" want_substr="${5:-}"
  cases=$((cases + 1))
  local out="" rc=0
  out="$(bash "${PLAN_GUARD}" "${TMP_DIR}/${file}" "${mode}" 2>&1)" || rc=$?
  if [[ "$rc" -ne "$want_rc" ]]; then
    fail "$label (got rc=${rc}, want ${want_rc}; out=${out})"
    return
  fi
  if [[ "$want_rc" -eq 0 ]]; then
    if [[ "$out" == *"PASS mode=${mode} "* ]]; then
      pass "$label"
    else
      fail "$label (missing PASS mode=${mode} marker; out=${out})"
    fi
  else
    if [[ "$out" == *"Traceback (most recent call last):"* ]]; then
      fail "$label (unexpected Python traceback; out=${out})"
    elif [[ "$out" != *"::error::stage0-cpx32-conformance-plan-shape:"* ]]; then
      fail "$label (missing structured ::error:: diagnostic; out=${out})"
    elif [[ -n "$want_substr" && "$out" != *"$want_substr"* ]]; then
      fail "$label (expected diagnostic substring '${want_substr}'; out=${out})"
    else
      pass "$label"
    fi
  fi
}

run_plan_case "valid apply plan passes (real hcloud computed public_net ipv4/ipv6)" "apply-valid.json" "create" 0
run_plan_case "apply passes with explicit null ipv4/ipv6 and empty after_unknown.public_net" "apply-pnet-explicit-null-empty-unknown.json" "create" 0
run_plan_case "apply passes with omitted after_unknown.public_net" "apply-pnet-omitted-unknown.json" "create" 0
run_plan_case "apply passes with explicit false ipv4_enabled/ipv6_enabled in after_unknown" "apply-pnet-explicit-false-unknown.json" "create" 0
run_plan_case "apply passes with single computed ipv4 in after_unknown.public_net" "apply-pnet-single-ipv4-unknown.json" "create" 0
run_plan_case "apply rejects inbound firewall rule" "apply-inbound-fw.json" "create" 1 "must have direction='out'"
run_plan_case "apply rejects non-cpx32 server_type" "apply-wrong-type.json" "create" 1 "server_type must be 'cpx32'"
run_plan_case "apply rejects non-hel1 location" "apply-wrong-loc.json" "create" 1 "location must be 'hel1'"
run_plan_case "apply rejects non-ubuntu-26.04 image" "apply-wrong-img.json" "create" 1 "image must be 'ubuntu-26.04'"
run_plan_case "apply rejects private network block" "apply-priv-net.json" "create" 1 "server network block forbidden"
run_plan_case "apply rejects unlisted hcloud_volume" "apply-unlisted-vol.json" "create" 1 "unlisted managed resource: hcloud_volume.extra"
run_plan_case "apply rejects importing action" "apply-importing.json" "create" 1 "import action forbidden"
run_plan_case "apply rejects empty resource_changes" "apply-empty.json" "create" 1 "create plan contains zero managed resources"
run_plan_case "apply rejects configuration provisioner smuggling" "apply-provisioner.json" "create" 1 "declares forbidden provisioners"
run_plan_case "apply rejects empty/non-planned firewall_ids" "apply-no-fw-ids.json" "create" 1 "server firewall_ids must reference planned"
run_plan_case "apply rejects missing public_net block" "apply-no-public-net.json" "create" 1 "server must declare exactly one public_net block"
run_plan_case "apply rejects delete_protection=true on create" "apply-delete-prot.json" "create" 1 "delete_protection must be false/unset"
run_plan_case "apply rejects non-object change.after_unknown on firewall" "apply-fw-after-unknown-bool.json" "create" 1 "change.after_unknown must be an object"
run_plan_case "apply rejects non-object change.after on tls_private_key" "apply-tls-after-not-dict.json" "create" 1 "change.after must be an object"
run_plan_case "apply rejects non-string address in resource_changes" "apply-rc-non-str-addr.json" "create" 1 "malformed resource_changes address"
run_plan_case "apply rejects boolean False placement_group_id" "apply-pg-bool-false.json" "create" 1 "server placement_group_id forbidden"
run_plan_case "apply rejects after_unknown.public_net=True" "apply-pnet-unk-true.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects after_unknown.public_net=False" "apply-pnet-unk-false.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects empty after_unknown.public_net list" "apply-pnet-unk-empty-list.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects multi-block after_unknown.public_net" "apply-pnet-unk-two-blocks.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects non-dict element in after_unknown.public_net" "apply-pnet-unk-list-true.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects unknown ipv4_enabled in after_unknown.public_net" "apply-pnet-unk-ipv4-enabled.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects unknown ipv6_enabled in after_unknown.public_net" "apply-pnet-unk-ipv6-enabled.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects unexpected True key in after_unknown.public_net" "apply-pnet-unk-extra-true.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects unexpected False key in after_unknown.public_net" "apply-pnet-unk-extra-false.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects nested dict in after_unknown.public_net" "apply-pnet-unk-nested.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects integer 1 in after_unknown.public_net" "apply-pnet-unk-int.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects integer 0 in after_unknown.public_net" "apply-pnet-unk-zero.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects string value in after_unknown.public_net" "apply-pnet-unk-str.json" "create" 1 "after_unknown.public_net contains disallowed unknown fields or shape"
run_plan_case "apply rejects multi-block after.public_net" "apply-pnet-two-blocks.json" "create" 1 "server must declare exactly one public_net block"
run_plan_case "apply rejects after.public_net ipv4_enabled=False" "apply-pnet-ipv4-disabled.json" "create" 1 "server ipv4_enabled must be true"
run_plan_case "apply rejects after.public_net ipv4_enabled=1" "apply-pnet-ipv4-int.json" "create" 1 "server ipv4_enabled must be true"
run_plan_case "apply rejects after.public_net ipv6_enabled=True" "apply-pnet-ipv6-enabled.json" "create" 1 "server ipv6_enabled must be false"
run_plan_case "apply rejects after.public_net ipv6_enabled=0" "apply-pnet-ipv6-int.json" "create" 1 "server ipv6_enabled must be false"
run_plan_case "apply rejects static managed primary_ip ipv4" "apply-pnet-static-ipv4.json" "create" 1 "must not attach managed primary_ip ipv4/ipv6"
run_plan_case "apply rejects static managed primary_ip ipv6" "apply-pnet-static-ipv6.json" "create" 1 "must not attach managed primary_ip ipv4/ipv6"
run_plan_case "apply rejects computed primary_ip ipv4 smuggling in configuration" "apply-cfg-smuggle-ipv4.json" "create" 1 "declares disallowed expressions ['ipv4']"
run_plan_case "apply rejects computed primary_ip ipv6 smuggling in configuration" "apply-cfg-smuggle-ipv6.json" "create" 1 "declares disallowed expressions ['ipv6']"
run_plan_case "apply rejects unexpected key in configuration expressions.public_net" "apply-cfg-pnet-extra-key.json" "create" 1 "declares disallowed expressions ['extra']"
run_plan_case "apply rejects non-dict expression value in configuration expressions.public_net" "apply-cfg-pnet-non-dict-val.json" "create" 1 "public_net.ipv4_enabled expression must be an object"
run_plan_case "apply rejects multi-block configuration expressions.public_net" "apply-cfg-pnet-two-blocks.json" "create" 1 "exactly one static public_net expression block"
run_plan_case "apply rejects empty-list configuration expressions.public_net" "apply-cfg-pnet-empty-list.json" "create" 1 "exactly one static public_net expression block"
run_plan_case "apply rejects non-dict element in configuration expressions.public_net" "apply-cfg-pnet-non-dict-elem.json" "create" 1 "exactly one static public_net expression block"
run_plan_case "apply rejects missing configuration expressions.public_net" "apply-cfg-pnet-missing.json" "create" 1 "exactly one static public_net expression block"
run_plan_case "apply rejects missing hcloud_server.conformance in configuration" "apply-cfg-missing-server.json" "create" 1 "hcloud_server.conformance missing from root_module.resources"
run_plan_case "apply rejects duplicate hcloud_server.conformance in configuration" "apply-cfg-dup-server.json" "create" 1 "duplicate resource entry hcloud_server.conformance"
run_plan_case "apply rejects non-list configuration.root_module.resources" "apply-cfg-resources-not-list.json" "create" 1 "root_module.resources must be an array"
run_plan_case "apply rejects non-dict configuration" "apply-cfg-not-dict.json" "create" 1 "configuration must be an object"
run_plan_case "apply rejects missing configuration.root_module" "apply-cfg-missing-root-module.json" "create" 1 "root_module must be an object"
run_plan_case "apply rejects missing expressions on hcloud_server.conformance" "apply-cfg-server-missing-expressions.json" "create" 1 "hcloud_server.conformance expressions must be an object"
run_plan_case "apply rejects non-dict expressions on hcloud_server.conformance" "apply-cfg-server-non-dict-expressions.json" "create" 1 "hcloud_server.conformance expressions must be an object"
run_plan_case "apply rejects non-string address in configuration.root_module.resources" "apply-cfg-non-str-address.json" "create" 1 "malformed configuration resource address"
run_plan_case "apply rejects omitted top-level configuration on create" "apply-cfg-omitted.json" "create" 1 "missing configuration object on create plan"
run_plan_case "valid destroy plan passes (omitted configuration)" "destroy-valid.json" "destroy" 0
run_plan_case "valid destroy plan passes (with real configuration)" "destroy-with-config.json" "destroy" 0
run_plan_case "valid destroy plan passes (empty resource_changes with real configuration)" "destroy-empty-with-config.json" "destroy" 0
run_plan_case "valid destroy plan passes (configuration.root_module omits resources)" "destroy-cfg-omitted-resources.json" "destroy" 0
run_plan_case "valid destroy plan passes (configuration omits server expressions)" "destroy-cfg-omitted-expressions.json" "destroy" 0
run_plan_case "valid destroy plan passes (configuration has empty server expressions)" "destroy-cfg-empty-expressions.json" "destroy" 0
run_plan_case "destroy rejects explicit null configuration" "destroy-cfg-null.json" "destroy" 1 "configuration must be an object"
run_plan_case "destroy rejects explicit null configuration.root_module.resources" "destroy-cfg-null-resources.json" "destroy" 1 "root_module.resources must be an array"
run_plan_case "destroy rejects null change.before on delete" "destroy-before-null.json" "destroy" 1 "change.before must be an object"
run_plan_case "destroy rejects null server expressions in configuration" "destroy-cfg-bad-expressions.json" "destroy" 1 "hcloud_server.conformance expressions must be an object"
run_plan_case "destroy rejects configuration provisioners" "destroy-cfg-provisioner.json" "destroy" 1 "declares forbidden provisioners"
run_plan_case "destroy rejects delete_protection=true" "destroy-protected.json" "destroy" 1 "carries delete_protection=true"
run_plan_case "destroy rejects production server prefix" "destroy-prod-prefix.json" "destroy" 1 "missing or lacks prefix"
run_plan_case "destroy rejects missing before.name" "destroy-missing-name.json" "destroy" 1 "missing or lacks prefix"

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
run_ev_case "evidence rejects boolean-for-int max_hours" "evidence-bool-max-hours.json" 1
run_ev_case "evidence rejects endpoints_checked=5" "evidence-endpoints-5.json" 1
run_ev_case "evidence rejects trailing newline in repo_commit_sha" "evidence-sha-newline.json" 1
run_ev_case "evidence rejects report_sha256_verified=false" "evidence-sha-unverified.json" 1
run_ev_case "evidence rejects missing summary.evaluation" "evidence-missing-eval.json" 1
run_ev_case "evidence rejects non-standard JSON NaN" "evidence-nan.json" 1

MIN_CASES=87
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
