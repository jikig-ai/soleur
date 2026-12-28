#!/usr/bin/env bash
# scripts/web1-luks-rehearsal-plan-shape.sh <plan.json> <seed|detach|adopt>
#
# Fail-closed plan-shape guard for Gate G1 Layer 2 disposable Hetzner LUKS rehearsal (Ref #14081).
# Single chokepoint deciding whether a saved JSON Terraform plan for infra/web1-luks-rehearsal/
# may be applied in each phase:
#
#   seed    Every resource_change is create/read/no-op, every created address is rehearsal-scoped
#           (`^[a-z0-9_]+\.rehearsal(_[a-z0-9_]+)?(\[[0-9]+\])?$`), ZERO imports, ZERO forbidden
#           resource types (`hcloud_server_network`, `doppler_*`, `cloudflare_*`), and the plan
#           MUST create hcloud_volume.rehearsal_luks (`format == null`, `delete_protection == false`,
#           `location == "hel1"`, `name` starting with `soleur-web1-luks-rehearsal-`),
#           hcloud_server.rehearsal[0] (`name` starting with `soleur-web1-luks-rehearsal-`,
#           `location == "hel1"`, `server_type` in `{cpx22, cpx32}`), and
#           hcloud_volume_attachment.rehearsal_luks[0] (`automount == false`).
#
#   detach  Phase F-mirroring intermediate detach: beyond reads/no-ops, the ONLY admitted changes
#           are `delete` of hcloud_server.rehearsal[0] and hcloud_volume_attachment.rehearsal_luks[0].
#           Both deletes MUST be present; ZERO volume changes; ZERO imports.
#
#   adopt   Phase B re-attach + primary-mapper verification: beyond reads/no-ops, the ONLY admitted
#           changes are `create` or `delete,create`/`create,delete` of hcloud_server.rehearsal[0]
#           (`name` matching `soleur-web1-luks-rehearsal-*-adopt`, `location == "hel1"`,
#           `server_type` in `{cpx22, cpx32}`) and hcloud_volume_attachment.rehearsal_luks[0]
#           (`automount == false`). Both MUST be present; ZERO changes to hcloud_volume.rehearsal_luks;
#           ZERO imports; ZERO forbidden resource types.
#
# Prints ONLY addresses, action verbs, and non-sensitive plan attributes (never secrets).
# Exit: 0 admitted · 1 refused (or unparseable) · 64 usage.
set -euo pipefail

usage() {
  echo "usage: web1-luks-rehearsal-plan-shape.sh <plan.json> <seed|detach|adopt>" >&2
  exit 64
}

[[ $# -eq 2 ]] || usage
PLAN="$1"
MODE="$2"
case "$MODE" in
  seed|detach|adopt) ;;
  *) usage ;;
esac

if [[ ! -r "$PLAN" ]]; then
  echo "::error::web1-luks-rehearsal-plan-shape: cannot read ${PLAN}" >&2
  exit 1
fi

python3 - "$PLAN" "$MODE" <<'PY'
import json
import re
import sys

plan_path, mode = sys.argv[1], sys.argv[2]

try:
    with open(plan_path, encoding="utf-8") as fh:
        plan = json.load(fh)
except Exception as exc:
    print(f"::error::web1-luks-rehearsal-plan-shape: unparseable plan JSON: {exc}", file=sys.stderr)
    sys.exit(1)

if not isinstance(plan, dict) or not isinstance(plan.get("resource_changes"), list):
    print("::error::web1-luks-rehearsal-plan-shape: plan JSON missing resource_changes array", file=sys.stderr)
    sys.exit(1)

REHEARSAL_ADDR_RE = re.compile(r"^[a-z0-9_]+\.rehearsal(_[a-z0-9_]+)?(\[[0-9]+\])?$")
FORBIDDEN_TYPE_PREFIXES = ("doppler_", "cloudflare_")
FORBIDDEN_TYPES = {"hcloud_server_network", "hcloud_network", "hcloud_network_subnet", "hcloud_placement_group"}
ALLOWED_SERVER_TYPES = {"cpx22", "cpx32"}
REHEARSAL_PREFIX = "soleur-web1-luks-rehearsal-"

errors = []
seen = {
    "volume_create": False,
    "server_create": False,
    "att_create": False,
    "server_delete": False,
    "att_delete": False,
}

for rc in plan["resource_changes"]:
    if not isinstance(rc, dict):
        errors.append("malformed non-object resource_change entry")
        continue
    addr = rc.get("address", "")
    rtype = rc.get("type", "")
    change = rc.get("change")
    if not isinstance(change, dict) or not isinstance(change.get("actions"), list):
        errors.append(f"malformed change block for {addr or '<missing>'}")
        continue
    actions = change["actions"]
    after = change.get("after") if isinstance(change.get("after"), dict) else {}

    # 1. Refuse every import unconditionally.
    if change.get("importing") is not None:
        errors.append(f"plan IMPORTS {addr} — refusing to adopt existing object into disposable rehearsal state")

    # 2. Refuse forbidden resource types regardless of action.
    if rtype in FORBIDDEN_TYPES or any(rtype.startswith(p) for p in FORBIDDEN_TYPE_PREFIXES):
        errors.append(f"forbidden resource type {rtype} at {addr}")

    # 3. Refuse any non-rehearsal address.
    if not isinstance(addr, str) or not REHEARSAL_ADDR_RE.match(addr):
        errors.append(f"non-rehearsal address {addr!r}")

    # 4. Refuse unknown action verbs (deny-by-default for future Terraform actions such as forget).
    allowed_verbs = {"no-op", "read", "create", "delete", "update"}
    unknown = [a for a in actions if a not in allowed_verbs]
    if unknown:
        errors.append(f"unsupported action verb(s) {unknown} on {addr}")

    inert = all(a in ("no-op", "read") for a in actions) and len(actions) > 0
    if inert:
        continue

    if mode == "seed":
        if actions != ["create"]:
            errors.append(f"seed mode admits create/read/no-op only; got {actions} on {addr}")
            continue
        if addr == "hcloud_volume.rehearsal_luks":
            seen["volume_create"] = True
            if after.get("format") is not None:
                errors.append(f"hcloud_volume.rehearsal_luks must set format=null, got {after.get('format')!r}")
            if after.get("delete_protection") is not False:
                errors.append(f"hcloud_volume.rehearsal_luks must set delete_protection=false, got {after.get('delete_protection')!r}")
            if after.get("location") != "hel1":
                errors.append(f"hcloud_volume.rehearsal_luks must pin location=hel1, got {after.get('location')!r}")
            vname = after.get("name", "")
            if not isinstance(vname, str) or not vname.startswith(REHEARSAL_PREFIX):
                errors.append(f"hcloud_volume.rehearsal_luks name must start with {REHEARSAL_PREFIX}, got {vname!r}")
        elif addr == "hcloud_server.rehearsal[0]":
            seen["server_create"] = True
            sname = after.get("name", "")
            if not isinstance(sname, str) or not sname.startswith(REHEARSAL_PREFIX) or not sname.endswith("-seed"):
                errors.append(f"seed server name must match {REHEARSAL_PREFIX}*-seed, got {sname!r}")
            if after.get("location") != "hel1":
                errors.append(f"seed server location must be hel1, got {after.get('location')!r}")
            if after.get("server_type") not in ALLOWED_SERVER_TYPES:
                errors.append(f"seed server_type must be in {sorted(ALLOWED_SERVER_TYPES)}, got {after.get('server_type')!r}")
        elif addr == "hcloud_volume_attachment.rehearsal_luks[0]":
            seen["att_create"] = True
            if after.get("automount") is not False:
                errors.append(f"seed hcloud_volume_attachment must set automount=false, got {after.get('automount')!r}")

    elif mode == "detach":
        if actions != ["delete"]:
            errors.append(f"detach mode admits delete/read/no-op only; got {actions} on {addr}")
            continue
        if addr == "hcloud_server.rehearsal[0]":
            seen["server_delete"] = True
        elif addr == "hcloud_volume_attachment.rehearsal_luks[0]":
            seen["att_delete"] = True
        else:
            errors.append(f"detach mode forbids deleting {addr} (only rehearsal server and attachment may delete)")

    elif mode == "adopt":
        is_create_or_replace = actions in (["create"], ["delete", "create"], ["create", "delete"])
        if not is_create_or_replace:
            errors.append(f"adopt mode admits create/replace of server+attachment only; got {actions} on {addr}")
            continue
        if addr == "hcloud_server.rehearsal[0]":
            seen["server_create"] = True
            sname = after.get("name", "")
            if not isinstance(sname, str) or not sname.startswith(REHEARSAL_PREFIX) or not sname.endswith("-adopt"):
                errors.append(f"adopt server name must match {REHEARSAL_PREFIX}*-adopt, got {sname!r}")
            if after.get("location") != "hel1":
                errors.append(f"adopt server location must be hel1, got {after.get('location')!r}")
            if after.get("server_type") not in ALLOWED_SERVER_TYPES:
                errors.append(f"adopt server_type must be in {sorted(ALLOWED_SERVER_TYPES)}, got {after.get('server_type')!r}")
        elif addr == "hcloud_volume_attachment.rehearsal_luks[0]":
            seen["att_create"] = True
            if after.get("automount") is not False:
                errors.append(f"adopt hcloud_volume_attachment must set automount=false, got {after.get('automount')!r}")
        else:
            errors.append(f"adopt mode forbids mutating {addr} (rehearsal volume and support resources must remain no-op)")

if mode == "seed":
    if not seen["volume_create"]:
        errors.append("seed plan missing required create of hcloud_volume.rehearsal_luks")
    if not seen["server_create"]:
        errors.append("seed plan missing required create of hcloud_server.rehearsal[0]")
    if not seen["att_create"]:
        errors.append("seed plan missing required create of hcloud_volume_attachment.rehearsal_luks[0]")
elif mode == "detach":
    if not seen["server_delete"]:
        errors.append("detach plan missing required delete of hcloud_server.rehearsal[0]")
    if not seen["att_delete"]:
        errors.append("detach plan missing required delete of hcloud_volume_attachment.rehearsal_luks[0]")
elif mode == "adopt":
    if not seen["server_create"]:
        errors.append("adopt plan missing required create/replace of hcloud_server.rehearsal[0]")
    if not seen["att_create"]:
        errors.append("adopt plan missing required create/replace of hcloud_volume_attachment.rehearsal_luks[0]")

if errors:
    for err in errors:
        print(f"::error::web1-luks-rehearsal-plan-shape ({mode}): {err}", file=sys.stderr)
    sys.exit(1)

print(f"web1-luks-rehearsal-plan-shape: PASS mode={mode}")
PY
