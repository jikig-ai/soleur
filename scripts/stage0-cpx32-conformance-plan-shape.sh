#!/usr/bin/env bash
# Fail-closed Terraform plan-shape & root structural guard for infra/stage0-cpx32-conformance/
# (Ref #9844, #9859, #14941).
#
# Modes:
#   stage0-cpx32-conformance-plan-shape.sh <plan.json> <create|destroy>
#     Validates `terraform show -json <plan>` against the closed 4-managed + 1-data resource set:
#       Managed (4):
#         - tls_private_key.conformance
#         - hcloud_ssh_key.conformance
#         - hcloud_firewall.conformance
#         - hcloud_server.conformance
#       Data (1):
#         - data.hcloud_server_type.conformance
#     Refuses any unlisted resource/data source, child module_calls, imports, volumes, private
#     networks, placement groups, inbound firewall rules, non-cpx32/non-hel1/non-ubuntu-26.04
#     servers, or delete_protection=true deletes. Prints ONLY addresses, verbs, and non-sensitive attrs.
#
#   stage0-cpx32-conformance-plan-shape.sh --check-root <dir>
#     Fast (<1s) offline structural discoverability check verifying the Terraform root contains
#     exact closed-set resources, R2 backend key, .pr-plan-skip, hard $5.00 USD / 4h caps, and
#     zero prod/SSH/volume/network/Doppler references.
#
# Exit: 0 PASS | 1 FAIL/HOLD | 64 usage.
set -euo pipefail

usage() {
  echo "usage: stage0-cpx32-conformance-plan-shape.sh <plan.json> <create|destroy> | --check-root <dir>" >&2
  exit 64
}

[[ $# -eq 2 ]] || usage

if [[ "$1" == "--check-root" ]]; then
  ROOT_DIR="$2"
  if [[ ! -d "$ROOT_DIR" ]]; then
    echo "HOLD reason=missing_root_dir dir=${ROOT_DIR}" >&2
    exit 1
  fi
  python3 - "$ROOT_DIR" <<'PY'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])
required = ["main.tf", "conformance.tf", "variables.tf", "outputs.tf", "cloud-init.sh", ".pr-plan-skip", ".terraform.lock.hcl"]
missing = [f for f in required if not (root / f).is_file()]
if missing:
    print(f"HOLD reason=missing_required_files files={','.join(missing)}", file=sys.stderr)
    sys.exit(1)

tf_json_files = sorted(p.name for p in root.glob("*.tf.json"))
if tf_json_files:
    print(f"HOLD reason=tf_json_forbidden files={','.join(tf_json_files)}", file=sys.stderr)
    sys.exit(1)

expected_tf_files = {"main.tf", "conformance.tf", "variables.tf", "outputs.tf"}
actual_tf_files = {p.name for p in root.glob("*.tf")}
if actual_tf_files != expected_tf_files:
    print(f"HOLD reason=tf_file_set_mismatch files={','.join(sorted(actual_tf_files))}", file=sys.stderr)
    sys.exit(1)

def strip_hcl_comments(text):
    out = []
    for ln in text.splitlines():
        out.append(re.sub(r'(?:#|//).*$', '', ln))
    return "\n".join(out)

tf_raw = "\n".join((root / f).read_text(encoding="utf-8") for f in sorted(expected_tf_files))
tf_text = strip_hcl_comments(tf_raw)
ci_text = (root / "cloud-init.sh").read_text(encoding="utf-8")

errors = []
if not re.search(r'^\s*bucket\s*=\s*"soleur-terraform-state"', tf_text, re.M):
    errors.append("missing_r2_bucket")
if not re.search(r'^\s*key\s*=\s*"stage0-cpx32-conformance/terraform\.tfstate"', tf_text, re.M):
    errors.append("missing_r2_key")
if not re.search(r'^\s*conformance_prefix\s*=\s*"soleur-stage0-cpx32-"', tf_text, re.M):
    errors.append("missing_conformance_prefix")
if not re.search(r'^\s*nte_cap_usd\s*=\s*5\.00\b', tf_text, re.M):
    errors.append("missing_nte_cap_usd")
if not re.search(r'^\s*max_hours_cap\s*=\s*4\b', tf_text, re.M):
    errors.append("missing_max_hours_cap")
if not re.search(r'^\s*image\s*=\s*"ubuntu-26\.04"', tf_text, re.M):
    errors.append("missing_ubuntu_26_04_pin")

managed_found = set(re.findall(r'^\s*resource\s+"([^"]+)"\s+"([^"]+)"', tf_text, re.M))
expected_managed = {
    ("tls_private_key", "conformance"),
    ("hcloud_ssh_key", "conformance"),
    ("hcloud_firewall", "conformance"),
    ("hcloud_server", "conformance"),
}
if managed_found != expected_managed:
    errors.append(f"managed_set_mismatch:{sorted(managed_found)}")

data_found = set(re.findall(r'^\s*data\s+"([^"]+)"\s+"([^"]+)"', tf_text, re.M))
expected_data = {("hcloud_server_type", "conformance")}
if data_found != expected_data:
    errors.append(f"data_set_mismatch:{sorted(data_found)}")

if re.search(r'^\s*direction\s*=\s*"in"', tf_text, re.M):
    errors.append("inbound_firewall_rule_forbidden")
if re.search(r'^\s*provisioner\s+"', tf_text, re.M):
    errors.append("provisioner_forbidden")
if re.search(r'^\s*module\s+"', tf_text, re.M):
    errors.append("child_module_forbidden")
if re.search(r'soleur-web-platform([^a-z0-9-]|$)|soleur-web-2|soleur-private|10\.0\.1\.|workspaces_luks', tf_text + "\n" + ci_text):
    errors.append("prod_reference_forbidden")
if len(ci_text.encode("utf-8")) >= 8192:
    errors.append("cloud_init_too_large")
if "exit 78" not in ci_text or "-K -" not in ci_text or "shred -u" not in ci_text:
    errors.append("cloud_init_hygiene_missing")

if errors:
    print("HOLD reason=root_check_failed details=" + ",".join(errors), file=sys.stderr)
    sys.exit(1)

print("PASS reason=stage0_cpx32_root_verified managed=4 data=1 cap_usd=5.00 max_hours=4")
PY
  exit $?
fi

PLAN="$1"
MODE="$2"
case "$MODE" in
  create|destroy) ;;
  *) usage ;;
esac

if [[ ! -r "$PLAN" ]]; then
  echo "::error::stage0-cpx32-conformance-plan-shape: cannot read ${PLAN}" >&2
  exit 1
fi

python3 - "$PLAN" "$MODE" <<'PY'
import json
import sys

plan_path, mode = sys.argv[1], sys.argv[2]

def reject_const(val):
    raise ValueError(f"non-standard JSON constant {val!r}")

try:
    with open(plan_path, encoding="utf-8") as fh:
        plan = json.load(fh, parse_constant=reject_const)
except Exception as exc:
    print(f"::error::stage0-cpx32-conformance-plan-shape: unparseable plan JSON: {exc}", file=sys.stderr)
    sys.exit(1)

if not isinstance(plan, dict) or not isinstance(plan.get("format_version"), str):
    print("::error::stage0-cpx32-conformance-plan-shape: plan JSON missing format_version", file=sys.stderr)
    sys.exit(1)

if "resource_changes" not in plan:
    if mode != "destroy":
        print("::error::stage0-cpx32-conformance-plan-shape: plan JSON missing resource_changes array", file=sys.stderr)
        sys.exit(1)
    rc_list = []
elif isinstance(plan["resource_changes"], list):
    rc_list = plan["resource_changes"]
else:
    print("::error::stage0-cpx32-conformance-plan-shape: resource_changes is not an array", file=sys.stderr)
    sys.exit(1)

CLOSED_MANAGED = {
    "tls_private_key.conformance": "tls_private_key",
    "hcloud_ssh_key.conformance": "hcloud_ssh_key",
    "hcloud_firewall.conformance": "hcloud_firewall",
    "hcloud_server.conformance": "hcloud_server",
}
CLOSED_CONFIG = {
    "tls_private_key.conformance": ("managed", "tls_private_key"),
    "hcloud_ssh_key.conformance": ("managed", "hcloud_ssh_key"),
    "hcloud_firewall.conformance": ("managed", "hcloud_firewall"),
    "hcloud_server.conformance": ("managed", "hcloud_server"),
    "data.hcloud_server_type.conformance": ("data", "hcloud_server_type"),
}
PREFIX = "soleur-stage0-cpx32-"
ALLOWED_VERBS = {"no-op", "read", "create", "delete", "update"}

ALLOWED_PUBLIC_NET_EXPR_KEYS = {"ipv4_enabled", "ipv6_enabled"}
ALLOWED_PUBLIC_NET_UNKNOWN_TRUE_KEYS = {"ipv4", "ipv6"}
ALLOWED_PUBLIC_NET_UNKNOWN_FALSE_KEYS = {"ipv4_enabled", "ipv6_enabled", "ipv4", "ipv6"}

errors = []

seen_cfg_addrs = set()
if "configuration" not in plan:
    if mode == "create":
        errors.append("configuration: missing configuration object on create plan")
else:
    cfg = plan["configuration"]
    if not isinstance(cfg, dict):
        errors.append("configuration: configuration must be an object")
    else:
        root_mod = cfg.get("root_module")
        if not isinstance(root_mod, dict):
            errors.append("configuration: root_module must be an object")
        else:
            if root_mod.get("module_calls"):
                errors.append("unexpected child module_calls in conformance root")
            if mode == "destroy" and "resources" not in root_mod:
                resources = []
            else:
                resources = root_mod.get("resources")
            if not isinstance(resources, list):
                errors.append("configuration: root_module.resources must be an array")
            else:
                for res in resources:
                    if not isinstance(res, dict):
                        errors.append("malformed configuration resource entry")
                        continue
                    raddr = res.get("address")
                    rmode = res.get("mode")
                    rtype = res.get("type")
                    if not isinstance(raddr, str):
                        errors.append(f"malformed configuration resource address: {raddr!r}")
                        continue
                    if raddr in seen_cfg_addrs:
                        errors.append(f"configuration: duplicate resource entry {raddr}")
                        continue
                    seen_cfg_addrs.add(raddr)
                    if raddr not in CLOSED_CONFIG or CLOSED_CONFIG[raddr] != (rmode, rtype):
                        errors.append(f"unlisted configuration resource: {raddr} ({rmode}/{rtype})")
                    if res.get("provisioners"):
                        errors.append(f"configuration resource {raddr} declares forbidden provisioners")
                    if raddr == "hcloud_server.conformance":
                        exprs = res.get("expressions")
                        if not isinstance(exprs, dict):
                            if mode == "create" or "expressions" in res:
                                errors.append("configuration: hcloud_server.conformance expressions must be an object")
                        elif mode == "create":
                            fw_expr = exprs.get("firewall_ids")
                            refs = fw_expr.get("references") if isinstance(fw_expr, dict) else None
                            if not isinstance(refs, list) or "hcloud_firewall.conformance.id" not in refs:
                                errors.append("configuration: hcloud_server.conformance must reference hcloud_firewall.conformance.id")
                            pnet_expr = exprs.get("public_net")
                            if not isinstance(pnet_expr, list) or len(pnet_expr) != 1 or not isinstance(pnet_expr[0], dict):
                                errors.append("configuration: hcloud_server.conformance must declare exactly one static public_net expression block")
                            else:
                                extra_keys = sorted(set(pnet_expr[0].keys()) - ALLOWED_PUBLIC_NET_EXPR_KEYS)
                                if extra_keys:
                                    errors.append(f"configuration: hcloud_server.conformance public_net declares disallowed expressions {extra_keys!r}")
                                for pk, pv in pnet_expr[0].items():
                                    if not isinstance(pv, dict):
                                        errors.append(f"configuration: hcloud_server.conformance public_net.{pk} expression must be an object")
                if mode == "create" and "hcloud_server.conformance" not in seen_cfg_addrs:
                    errors.append("configuration: hcloud_server.conformance missing from root_module.resources")

def is_nonempty_unknown(val):
    if val is True:
        return True
    if isinstance(val, dict):
        return any(is_nonempty_unknown(v) for v in val.values())
    if isinstance(val, list):
        return any(is_nonempty_unknown(v) for v in val)
    return False

def is_allowed_public_net_unknown(val):
    if val is None:
        return True
    if not isinstance(val, list) or len(val) != 1 or not isinstance(val[0], dict):
        return False
    for k, v in val[0].items():
        if v is True:
            if k not in ALLOWED_PUBLIC_NET_UNKNOWN_TRUE_KEYS:
                return False
        elif v is False:
            if k not in ALLOWED_PUBLIC_NET_UNKNOWN_FALSE_KEYS:
                return False
        else:
            return False
    return True

by_addr = {}
for rc in rc_list:
    if not isinstance(rc, dict):
        errors.append("malformed resource_changes entry")
        continue
    addr = rc.get("address")
    rmode = rc.get("mode")
    rtype = rc.get("type")
    if not isinstance(addr, str):
        errors.append(f"malformed resource_changes address: {addr!r}")
        continue
    change = rc.get("change")
    if not isinstance(change, dict):
        errors.append(f"{addr}: missing change object")
        continue
    if change.get("importing") is not None:
        errors.append(f"{addr}: import action forbidden")
    actions = change.get("actions")
    if not isinstance(actions, list) or not actions or not all(isinstance(a, str) and a in ALLOWED_VERBS for a in actions):
        errors.append(f"{addr}: invalid actions {actions!r}")
        continue

    if rmode == "data":
        if addr != "data.hcloud_server_type.conformance" or rtype != "hcloud_server_type":
            errors.append(f"unlisted data source: {addr} ({rtype})")
        if actions not in (["read"], ["no-op"]):
            errors.append(f"{addr}: disallowed data actions {actions!r}")
        continue

    if rmode != "managed" or addr not in CLOSED_MANAGED or CLOSED_MANAGED[addr] != rtype:
        errors.append(f"unlisted managed resource: {addr} ({rmode}/{rtype})")
        continue

    if addr in by_addr:
        errors.append(f"duplicate resource_changes entry for {addr}")
    by_addr[addr] = (actions, change)

if mode == "create":
    if not by_addr:
        errors.append("create plan contains zero managed resources")
    for addr, (actions, change) in by_addr.items():
        if actions not in (["create"], ["no-op"]):
            errors.append(f"create: {addr} has disallowed actions {actions!r}")
        raw_after = change.get("after")
        if raw_after is not None and not isinstance(raw_after, dict):
            errors.append(f"create: {addr} change.after must be an object")
            continue
        after = raw_after or {}
        raw_after_unknown = change.get("after_unknown")
        if raw_after_unknown is not None and not isinstance(raw_after_unknown, dict):
            errors.append(f"create: {addr} change.after_unknown must be an object")
            continue
        after_unknown = raw_after_unknown or {}

        if addr == "hcloud_ssh_key.conformance":
            name = after.get("name", "")
            if not isinstance(name, str) or not name.startswith(PREFIX):
                errors.append(f"apply: ssh key name must start with {PREFIX!r} (got {name!r})")

        if addr == "hcloud_firewall.conformance":
            name = after.get("name", "")
            if not isinstance(name, str) or not name.startswith(PREFIX):
                errors.append(f"apply: firewall name must start with {PREFIX!r} (got {name!r})")
            if after.get("apply_to") not in (None, []):
                errors.append("apply: firewall apply_to must be empty")
            if is_nonempty_unknown(after_unknown.get("apply_to")):
                errors.append("apply: firewall apply_to must not be unknown")
            rules = after.get("rule") or []
            if not isinstance(rules, list) or not rules:
                errors.append("apply: firewall must declare outbound rules")
            for idx, rule in enumerate(rules):
                if not isinstance(rule, dict) or rule.get("direction") != "out":
                    errors.append(f"apply: firewall rule[{idx}] must have direction='out'")

        if addr == "hcloud_server.conformance":
            name = after.get("name", "")
            if not isinstance(name, str) or not name.startswith(PREFIX):
                errors.append(f"apply: server name must start with {PREFIX!r} (got {name!r})")
            if after.get("server_type") != "cpx32":
                errors.append(f"apply: server_type must be 'cpx32' (got {after.get('server_type')!r})")
            if after.get("location") != "hel1":
                errors.append(f"apply: location must be 'hel1' (got {after.get('location')!r})")
            if after.get("image") != "ubuntu-26.04":
                errors.append(f"apply: image must be 'ubuntu-26.04' (got {after.get('image')!r})")
            if after.get("network") not in (None, []) or is_nonempty_unknown(after_unknown.get("network")):
                errors.append("apply: server network block forbidden (must stay off prod private net)")
            pg_id = after.get("placement_group_id")
            if isinstance(pg_id, bool) or pg_id not in (None, 0) or is_nonempty_unknown(after_unknown.get("placement_group_id")):
                errors.append("apply: server placement_group_id forbidden")
            if after.get("delete_protection") is True or is_nonempty_unknown(after_unknown.get("delete_protection")):
                errors.append("apply: server delete_protection must be false/unset on disposable host")
            if not is_allowed_public_net_unknown(after_unknown.get("public_net")):
                errors.append("apply: server after_unknown.public_net contains disallowed unknown fields or shape")
            pnet = after.get("public_net")
            if not isinstance(pnet, list) or len(pnet) != 1 or not isinstance(pnet[0], dict):
                errors.append("apply: server must declare exactly one public_net block")
            else:
                if pnet[0].get("ipv4_enabled") is not True:
                    errors.append("apply: server ipv4_enabled must be true")
                if pnet[0].get("ipv6_enabled") is not False:
                    errors.append("apply: server ipv6_enabled must be false")
                if pnet[0].get("ipv4") is not None or pnet[0].get("ipv6") is not None:
                    errors.append("apply: server must not attach managed primary_ip ipv4/ipv6")
            fw_unknown = is_nonempty_unknown(after_unknown.get("firewall_ids"))
            fw_ids = after.get("firewall_ids")
            if not fw_unknown:
                errors.append(f"apply: server firewall_ids must reference planned hcloud_firewall.conformance.id (got {fw_ids!r})")

    for req in ("hcloud_ssh_key.conformance", "hcloud_firewall.conformance", "hcloud_server.conformance"):
        if req not in by_addr:
            errors.append(f"apply: required resource {req} missing from plan")

elif mode == "destroy":
    for addr, (actions, change) in by_addr.items():
        if actions not in (["delete"], ["no-op"]):
            errors.append(f"destroy: {addr} has disallowed actions {actions!r}")
        if actions == ["delete"]:
            raw_before = change.get("before")
            if not isinstance(raw_before, dict):
                errors.append(f"destroy: {addr} change.before must be an object")
                continue
            before = raw_before
            if addr.startswith("hcloud_"):
                bname = before.get("name")
                if not isinstance(bname, str) or not bname.startswith(PREFIX):
                    errors.append(f"destroy: {addr} before.name {bname!r} missing or lacks prefix {PREFIX!r}")
                if before.get("delete_protection") is True:
                    errors.append(f"destroy: {addr} carries delete_protection=true")

if errors:
    for err in errors:
        print(f"::error::stage0-cpx32-conformance-plan-shape: {err}", file=sys.stderr)
    sys.exit(1)

summary = ",".join(f"{a}:{'+'.join(act)}" for a, (act, _) in sorted(by_addr.items()))
print(f"PASS mode={mode} resources={len(by_addr)} actions={summary or 'empty'}")
PY
