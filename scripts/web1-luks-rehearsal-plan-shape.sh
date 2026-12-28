#!/usr/bin/env bash
# scripts/web1-luks-rehearsal-plan-shape.sh <plan.json> <seed|detach|adopt|destroy>
#
# Fail-closed plan-shape guard for Gate G1 Layer 2 disposable Hetzner LUKS rehearsal (Ref #14081).
# Single chokepoint deciding whether a saved JSON Terraform plan for infra/web1-luks-rehearsal/
# may be applied in each lifecycle phase:
#
#   Closed resource set (8 resources + 1 optional read-only data source):
#     - tls_private_key.rehearsal (tls_private_key)
#     - hcloud_ssh_key.rehearsal (hcloud_ssh_key)
#     - random_password.web1_rehearsal_luks (random_password)
#     - random_id.rehearsal_sentinel (random_id)
#     - hcloud_firewall.rehearsal (hcloud_firewall)
#     - hcloud_volume.web1_rehearsal_luks (hcloud_volume)
#     - hcloud_server.rehearsal[0] (hcloud_server)
#     - hcloud_volume_attachment.web1_rehearsal_luks[0] (hcloud_volume_attachment)
#     - data.hcloud_server_type.rehearsal (hcloud_server_type, mode=="data", actions==["read"] only)
#
#   seed     Only creates/reads/no-ops on the closed set; MUST create hcloud_volume.web1_rehearsal_luks
#            (format=null, delete_protection=false, location=hel1, 10<=size<=20, rehearsal prefix),
#            hcloud_firewall.rehearsal (apply_to empty, all rules direction=out),
#            hcloud_server.rehearsal[0] (rehearsal *-seed, location=hel1, server_type in {cpx22,cpx32},
#            image=ubuntu-24.04, empty network, placement_group_id=null), and
#            hcloud_volume_attachment.web1_rehearsal_luks[0] (automount=false, unknown server_id/volume_id).
#   detach   Only deletes of hcloud_server.rehearsal[0] and hcloud_volume_attachment.web1_rehearsal_luks[0];
#            zero volume mutations; both deletes required.
#   adopt    Strictly actions==["create"] on hcloud_server.rehearsal[0] (*-adopt, hel1, cpx22|cpx32,
#            ubuntu-24.04, empty network, placement_group_id=null) and
#            hcloud_volume_attachment.web1_rehearsal_luks[0] (automount=false, volume_id bound to
#            hcloud_volume.web1_rehearsal_luks before.id when present); zero volume mutations.
#   destroy  Only delete/no-op/read on the closed 8-resource set; every deleted Hetzner resource's
#            before.name (when present) must start with soleur-web1-luks-rehearsal- and never carry
#            delete_protection=true.
#
# Refuses every import, unlisted resource/data source in resource_changes or configuration, and
# unknown action verbs. Prints ONLY addresses, action verbs, and non-sensitive plan attributes.
# Exit: 0 admitted · 1 refused (or unparseable) · 64 usage.
set -euo pipefail

usage() {
  echo "usage: web1-luks-rehearsal-plan-shape.sh <plan.json> <seed|detach|adopt|destroy>" >&2
  exit 64
}

[[ $# -eq 2 ]] || usage
PLAN="$1"
MODE="$2"
case "$MODE" in
  seed|detach|adopt|destroy) ;;
  *) usage ;;
esac

if [[ ! -r "$PLAN" ]]; then
  echo "::error::web1-luks-rehearsal-plan-shape: cannot read ${PLAN}" >&2
  exit 1
fi

python3 - "$PLAN" "$MODE" <<'PY'
import json
import sys

plan_path, mode = sys.argv[1], sys.argv[2]

try:
    with open(plan_path, encoding="utf-8") as fh:
        plan = json.load(fh)
except Exception as exc:
    print(f"::error::web1-luks-rehearsal-plan-shape: unparseable plan JSON: {exc}", file=sys.stderr)
    sys.exit(1)

if not isinstance(plan, dict) or not isinstance(plan.get("format_version"), str):
    print("::error::web1-luks-rehearsal-plan-shape: plan JSON missing format_version", file=sys.stderr)
    sys.exit(1)

if "resource_changes" not in plan:
    if mode != "destroy":
        print("::error::web1-luks-rehearsal-plan-shape: plan JSON missing resource_changes array", file=sys.stderr)
        sys.exit(1)
    rc_list = []
elif isinstance(plan["resource_changes"], list):
    rc_list = plan["resource_changes"]
else:
    print("::error::web1-luks-rehearsal-plan-shape: plan JSON resource_changes is not an array", file=sys.stderr)
    sys.exit(1)

CLOSED_MANAGED = {
    "tls_private_key.rehearsal": "tls_private_key",
    "hcloud_ssh_key.rehearsal": "hcloud_ssh_key",
    "random_password.web1_rehearsal_luks": "random_password",
    "random_id.rehearsal_sentinel": "random_id",
    "hcloud_firewall.rehearsal": "hcloud_firewall",
    "hcloud_volume.web1_rehearsal_luks": "hcloud_volume",
    "hcloud_server.rehearsal[0]": "hcloud_server",
    "hcloud_volume_attachment.web1_rehearsal_luks[0]": "hcloud_volume_attachment",
}
CLOSED_CONFIG_ADDRS = {
    "tls_private_key.rehearsal": ("managed", "tls_private_key"),
    "hcloud_ssh_key.rehearsal": ("managed", "hcloud_ssh_key"),
    "random_password.web1_rehearsal_luks": ("managed", "random_password"),
    "random_id.rehearsal_sentinel": ("managed", "random_id"),
    "hcloud_firewall.rehearsal": ("managed", "hcloud_firewall"),
    "hcloud_volume.web1_rehearsal_luks": ("managed", "hcloud_volume"),
    "hcloud_server.rehearsal": ("managed", "hcloud_server"),
    "hcloud_volume_attachment.web1_rehearsal_luks": ("managed", "hcloud_volume_attachment"),
    "data.hcloud_server_type.rehearsal": ("data", "hcloud_server_type"),
}
ALLOWED_SERVER_TYPES = {"cpx22", "cpx32"}
REHEARSAL_PREFIX = "soleur-web1-luks-rehearsal-"
ALLOWED_VERBS = {"no-op", "read", "create", "delete", "update"}

errors = []

# Optional configuration block check: when present, forbid any unlisted resource or data source.
cfg = plan.get("configuration")
if isinstance(cfg, dict):
    root_mod = cfg.get("root_module")
    if isinstance(root_mod, dict):
        if root_mod.get("module_calls"):
            errors.append("unexpected child module_calls in rehearsal root configuration")
        for res in root_mod.get("resources") or []:
            if not isinstance(res, dict):
                errors.append("malformed configuration.root_module.resources entry")
                continue
            raddr = res.get("address", "")
            rmode = res.get("mode", "")
            rtype = res.get("type", "")
            exp = CLOSED_CONFIG_ADDRS.get(raddr)
            if exp is None or exp != (rmode, rtype):
                errors.append(f"unlisted configuration resource/data {raddr!r} (mode={rmode!r}, type={rtype!r})")

seen = {
    "volume_create": False,
    "volume_noop_id": None,
    "firewall_create": False,
    "server_create": False,
    "att_create": False,
    "att_after_vol_id": None,
    "server_delete": False,
    "att_delete": False,
}

def check_server_after(after, phase_suffix):
    sname = after.get("name", "")
    if not isinstance(sname, str) or not sname.startswith(REHEARSAL_PREFIX) or not sname.endswith(phase_suffix):
        errors.append(f"{mode} server name must match {REHEARSAL_PREFIX}*{phase_suffix}, got {sname!r}")
    if after.get("location") != "hel1":
        errors.append(f"{mode} server location must be hel1, got {after.get('location')!r}")
    if after.get("server_type") not in ALLOWED_SERVER_TYPES:
        errors.append(f"{mode} server_type must be in {sorted(ALLOWED_SERVER_TYPES)}, got {after.get('server_type')!r}")
    if after.get("image") != "ubuntu-24.04":
        errors.append(f"{mode} server image must be ubuntu-24.04, got {after.get('image')!r}")
    if after.get("network") not in (None, []):
        errors.append(f"{mode} server must not attach to any private network, got {after.get('network')!r}")
    if after.get("placement_group_id") is not None:
        errors.append(f"{mode} server must not join a placement group, got {after.get('placement_group_id')!r}")

for rc in rc_list:
    if not isinstance(rc, dict):
        errors.append("malformed non-object resource_change entry")
        continue
    addr = rc.get("address", "")
    rtype = rc.get("type", "")
    rmode = rc.get("mode", "managed")
    change = rc.get("change")
    if not isinstance(change, dict) or not isinstance(change.get("actions"), list):
        errors.append(f"malformed change block for {addr or '<missing>'}")
        continue
    actions = change["actions"]
    before = change.get("before") if isinstance(change.get("before"), dict) else {}
    after = change.get("after") if isinstance(change.get("after"), dict) else {}
    after_unknown = change.get("after_unknown") if isinstance(change.get("after_unknown"), dict) else {}

    # 1. Refuse every import unconditionally.
    if change.get("importing") is not None:
        errors.append(f"plan IMPORTS {addr} — refusing to adopt existing object into disposable rehearsal state")

    # 2. Refuse unknown action verbs (deny-by-default for future actions such as forget).
    unknown = [a for a in actions if a not in ALLOWED_VERBS]
    if unknown:
        errors.append(f"unsupported action verb(s) {unknown} on {addr}")

    # 3. Closed allowlist check: data.hcloud_server_type.rehearsal (read-only) OR exact 8 managed resources.
    if addr == "data.hcloud_server_type.rehearsal":
        if rmode != "data" or rtype != "hcloud_server_type" or actions not in (["read"], ["no-op"]):
            errors.append(f"invalid data source change on {addr}: mode={rmode!r} type={rtype!r} actions={actions!r}")
        continue

    expected_type = CLOSED_MANAGED.get(addr)
    if expected_type is None or rtype != expected_type or rmode != "managed":
        errors.append(f"address/type outside closed rehearsal allowlist: addr={addr!r} type={rtype!r} mode={rmode!r}")
        continue

    inert = all(a in ("no-op", "read") for a in actions) and len(actions) > 0
    if inert:
        if addr == "hcloud_volume.web1_rehearsal_luks" and before.get("id") is not None:
            seen["volume_noop_id"] = before.get("id")
        continue

    if mode == "seed":
        if actions != ["create"]:
            errors.append(f"seed mode admits create/read/no-op only; got {actions} on {addr}")
            continue
        if addr == "hcloud_volume.web1_rehearsal_luks":
            seen["volume_create"] = True
            if after.get("format") is not None:
                errors.append(f"hcloud_volume.web1_rehearsal_luks must set format=null, got {after.get('format')!r}")
            if after.get("delete_protection") is not False:
                errors.append(f"hcloud_volume.web1_rehearsal_luks must set delete_protection=false, got {after.get('delete_protection')!r}")
            if after.get("location") != "hel1":
                errors.append(f"hcloud_volume.web1_rehearsal_luks must pin location=hel1, got {after.get('location')!r}")
            size = after.get("size")
            if not isinstance(size, int) or isinstance(size, bool) or size < 10 or size > 20:
                errors.append(f"hcloud_volume.web1_rehearsal_luks size must be integer 10..20, got {size!r}")
            vname = after.get("name", "")
            if not isinstance(vname, str) or not vname.startswith(REHEARSAL_PREFIX):
                errors.append(f"hcloud_volume.web1_rehearsal_luks name must start with {REHEARSAL_PREFIX}, got {vname!r}")
        elif addr == "hcloud_firewall.rehearsal":
            seen["firewall_create"] = True
            if after.get("apply_to") not in (None, []):
                errors.append(f"hcloud_firewall.rehearsal must not set apply_to, got {after.get('apply_to')!r}")
            for rule in after.get("rule") or []:
                if not isinstance(rule, dict) or rule.get("direction") != "out":
                    errors.append(f"hcloud_firewall.rehearsal forbids non-outbound rule: {rule!r}")
        elif addr == "hcloud_server.rehearsal[0]":
            seen["server_create"] = True
            check_server_after(after, "-seed")
        elif addr == "hcloud_volume_attachment.web1_rehearsal_luks[0]":
            seen["att_create"] = True
            if after.get("automount") is not False:
                errors.append(f"seed hcloud_volume_attachment must set automount=false, got {after.get('automount')!r}")
            if after.get("volume_id") is not None:
                errors.append(f"seed hcloud_volume_attachment must reference newly created volume (unknown id), got literal {after.get('volume_id')!r}")
            if after.get("server_id") is not None:
                errors.append(f"seed hcloud_volume_attachment must reference newly created server (unknown id), got literal {after.get('server_id')!r}")
            if after_unknown and (after_unknown.get("volume_id") is not True or after_unknown.get("server_id") is not True):
                errors.append("seed hcloud_volume_attachment after_unknown must mark volume_id and server_id unknown")

    elif mode == "detach":
        if actions != ["delete"]:
            errors.append(f"detach mode admits delete/read/no-op only; got {actions} on {addr}")
            continue
        if addr == "hcloud_server.rehearsal[0]":
            seen["server_delete"] = True
        elif addr == "hcloud_volume_attachment.web1_rehearsal_luks[0]":
            seen["att_delete"] = True
        else:
            errors.append(f"detach mode forbids deleting {addr} (only rehearsal server and attachment may delete)")

    elif mode == "adopt":
        if actions != ["create"]:
            errors.append(f"adopt mode admits strictly create on server+attachment only; got {actions} on {addr}")
            continue
        if addr == "hcloud_server.rehearsal[0]":
            seen["server_create"] = True
            check_server_after(after, "-adopt")
        elif addr == "hcloud_volume_attachment.web1_rehearsal_luks[0]":
            seen["att_create"] = True
            if after.get("automount") is not False:
                errors.append(f"adopt hcloud_volume_attachment must set automount=false, got {after.get('automount')!r}")
            if after.get("server_id") is not None:
                errors.append(f"adopt hcloud_volume_attachment must reference newly created server (unknown id), got literal {after.get('server_id')!r}")
            seen["att_after_vol_id"] = after.get("volume_id")
        else:
            errors.append(f"adopt mode forbids mutating {addr} (rehearsal volume and support resources must remain no-op)")

    elif mode == "destroy":
        if actions != ["delete"]:
            errors.append(f"destroy mode admits delete/read/no-op only; got {actions} on {addr}")
            continue
        if before.get("delete_protection") is True:
            errors.append(f"destroy mode refuses deleting delete-protected resource {addr}")
        if rtype.startswith("hcloud_") and rtype != "hcloud_volume_attachment":
            bname = before.get("name")
            if bname is not None and (not isinstance(bname, str) or not bname.startswith(REHEARSAL_PREFIX)):
                errors.append(f"destroy mode refuses deleting non-rehearsal Hetzner resource {addr} name={bname!r}")

if mode == "seed":
    if not seen["volume_create"]:
        errors.append("seed plan missing required create of hcloud_volume.web1_rehearsal_luks")
    if not seen["firewall_create"]:
        errors.append("seed plan missing required create of hcloud_firewall.rehearsal")
    if not seen["server_create"]:
        errors.append("seed plan missing required create of hcloud_server.rehearsal[0]")
    if not seen["att_create"]:
        errors.append("seed plan missing required create of hcloud_volume_attachment.web1_rehearsal_luks[0]")
elif mode == "detach":
    if not seen["server_delete"]:
        errors.append("detach plan missing required delete of hcloud_server.rehearsal[0]")
    if not seen["att_delete"]:
        errors.append("detach plan missing required delete of hcloud_volume_attachment.web1_rehearsal_luks[0]")
elif mode == "adopt":
    if not seen["server_create"]:
        errors.append("adopt plan missing required create of hcloud_server.rehearsal[0]")
    if not seen["att_create"]:
        errors.append("adopt plan missing required create of hcloud_volume_attachment.web1_rehearsal_luks[0]")
    if seen["volume_noop_id"] is not None and seen["att_after_vol_id"] is not None:
        if str(seen["volume_noop_id"]) != str(seen["att_after_vol_id"]):
            errors.append(
                f"adopt hcloud_volume_attachment volume_id ({seen['att_after_vol_id']}) != web1_rehearsal_luks id ({seen['volume_noop_id']})"
            )

if errors:
    for err in errors:
        print(f"::error::web1-luks-rehearsal-plan-shape ({mode}): {err}", file=sys.stderr)
    sys.exit(1)

print(f"web1-luks-rehearsal-plan-shape: PASS mode={mode}")
PY
