#!/usr/bin/env bash
# tests/scripts/lib/web1-luks-rehearsal-gate.sh
#
# Offline fail-closed verifiers for Gate G1 Layer 2 disposable Hetzner LUKS rehearsal (Ref #14081):
#   1. web1_luks_rehearsal_grade_pref_volume_parity <parity_json>
#      Verifies pre-F read-only volume metadata parity between the disposable rehearsal volume and
#      the live production workspaces LUKS volume (no literal prod numeric IDs committed in repo):
#        - distinct physical volume IDs (rehearsal never touches prod volume)
#        - both location.name == "hel1"
#        - both format == null
#        - both status == "available"
#        - both linux_device matching ^/dev/disk/by-id/scsi-0HC_Volume_[0-9]+$ and binding its own id
#        - both attachment_automount == false
#        - asymmetric protection.delete: rehearsal == false, prod == true
#        - rehearsal name starts with soleur-web1-luks-rehearsal-, prod name == soleur-web-platform-data-luks
#   2. web1_luks_rehearsal_grade_evidence <evidence_json>
#      Verifies the redacted Layer 2 rehearsal evidence JSON artifact (nested schema
#      `soleur.web1_luks_rehearsal_evidence.v1`):
#        - nonreusable_for_ac2_exact_tuple == true (supplemental provider research boundary preserved)
#        - server_type in {cpx22, cpx32}, max_hours in 1..72, finite worst_case_vat_incl_eur in (0, 10.00]
#        - seed: { status == "ok", 0 <= attach_seconds < 300, automount_observed == false }
#        - detach: { volume_unassigned_verified == true }
#        - adopt: { status == "ok", profile == "primary", mapper == "/dev/mapper/workspaces",
#            0 <= attach_seconds < 300, automount_observed == false, blkid_type == "crypto_LUKS",
#            luks_uuid_match == true, header_sha256_match == true, sentinel_sha256_match == true }
#        - teardown: { destroy_ok == true, surviving_rehearsal_resources == 0 (strict int, not bool) }
#
# Never exits the caller shell when sourced; returns 0 (PASS) or 1 (HOLD).

web1_luks_rehearsal_grade_pref_volume_parity() {
  local json_path="${1:-}"
  if [[ -z "$json_path" || ! -r "$json_path" ]]; then
    echo "HOLD reason=unreadable_parity_json"
    return 1
  fi
  python3 - "$json_path" <<'PY'
import json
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
    print("HOLD reason=non_object_parity")
    sys.exit(1)

if doc.get("schema") != "soleur.web1_pref_volume_parity.v1":
    print("HOLD reason=invalid_schema")
    sys.exit(1)

reh = doc.get("rehearsal_volume")
prd = doc.get("production_volume")
if not isinstance(reh, dict) or not isinstance(prd, dict):
    print("HOLD reason=missing_volume_objects")
    sys.exit(1)

DEV_RE = re.compile(r"^/dev/disk/by-id/scsi-0HC_Volume_([0-9]+)$")

def check_common(vol, label):
    errs = []
    vid = vol.get("id")
    if not isinstance(vid, int) or isinstance(vid, bool) or vid <= 0:
        errs.append(f"{label}_invalid_id")
    loc = vol.get("location")
    loc_name = loc.get("name") if isinstance(loc, dict) else loc
    if loc_name != "hel1":
        errs.append(f"{label}_location_not_hel1")
    if "format" not in vol or vol.get("format") is not None:
        errs.append(f"{label}_format_not_null")
    if vol.get("status") != "available":
        errs.append(f"{label}_status_not_available")
    if vol.get("attachment_automount") is not False:
        errs.append(f"{label}_automount_not_false")
    dev = vol.get("linux_device")
    if not isinstance(dev, str):
        errs.append(f"{label}_missing_linux_device")
    else:
        m = DEV_RE.match(dev)
        if not m:
            errs.append(f"{label}_linux_device_shape_invalid")
        elif isinstance(vid, int) and not isinstance(vid, bool) and int(m.group(1)) != vid:
            errs.append(f"{label}_linux_device_id_mismatch")
    return errs

errors = []
errors.extend(check_common(reh, "rehearsal"))
errors.extend(check_common(prd, "production"))

if reh.get("id") == prd.get("id"):
    errors.append("rehearsal_and_production_volume_id_collision")

rname = reh.get("name", "")
if not isinstance(rname, str) or not rname.startswith("soleur-web1-luks-rehearsal-"):
    errors.append("rehearsal_name_prefix_invalid")

if prd.get("name") != "soleur-web-platform-data-luks":
    errors.append("production_name_mismatch")

rprot = reh.get("protection") if isinstance(reh.get("protection"), dict) else {}
pprot = prd.get("protection") if isinstance(prd.get("protection"), dict) else {}
if rprot.get("delete") is not False:
    errors.append("rehearsal_delete_protection_must_be_false")
if pprot.get("delete") is not True:
    errors.append("production_delete_protection_must_be_true")

if errors:
    print("HOLD reason=parity_mismatch details=" + ",".join(errors))
    sys.exit(1)

print("PASS reason=pref_volume_parity_verified")
PY
}

web1_luks_rehearsal_grade_evidence() {
  local json_path="${1:-}"
  if [[ -z "$json_path" || ! -r "$json_path" ]]; then
    echo "HOLD reason=unreadable_evidence_json"
    return 1
  fi
  python3 - "$json_path" <<'PY'
import json
import math
import sys

def reject_const(val):
    raise ValueError(f"non-standard JSON constant {val!r}")

try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        doc = json.load(fh, parse_constant=reject_const)
except Exception as exc:
    print(f"HOLD reason=invalid_json detail={exc}")
    sys.exit(1)

if not isinstance(doc, dict) or doc.get("schema") != "soleur.web1_luks_rehearsal_evidence.v1":
    print("HOLD reason=invalid_schema")
    sys.exit(1)

errors = []
if doc.get("nonreusable_for_ac2_exact_tuple") is not True:
    errors.append("missing_nonreusable_research_boundary_flag")
if doc.get("server_type") not in ("cpx22", "cpx32"):
    errors.append("invalid_server_type")

mh = doc.get("max_hours")
if not isinstance(mh, int) or isinstance(mh, bool) or mh < 1 or mh > 72:
    errors.append("invalid_max_hours")

cost = doc.get("worst_case_vat_incl_eur")
if not isinstance(cost, (int, float)) or isinstance(cost, bool) or not math.isfinite(cost) or cost <= 0 or cost > 10.0:
    errors.append("spend_cap_exceeded")

seed = doc.get("seed") if isinstance(doc.get("seed"), dict) else {}
detach = doc.get("detach") if isinstance(doc.get("detach"), dict) else {}
adopt = doc.get("adopt") if isinstance(doc.get("adopt"), dict) else {}
teardown = doc.get("teardown") if isinstance(doc.get("teardown"), dict) else {}

if seed.get("status") != "ok":
    errors.append("seed_not_ok")
sa = seed.get("attach_seconds")
if not isinstance(sa, int) or isinstance(sa, bool) or sa < 0 or sa >= 300:
    errors.append("seed_attach_seconds_invalid")
if seed.get("automount_observed") is not False:
    errors.append("seed_automount_observed")

if detach.get("volume_unassigned_verified") is not True:
    errors.append("detach_unassigned_not_verified")

if adopt.get("status") != "ok":
    errors.append("adopt_not_ok")
aa = adopt.get("attach_seconds")
if not isinstance(aa, int) or isinstance(aa, bool) or aa < 0 or aa >= 300:
    errors.append("adopt_attach_seconds_invalid")
if adopt.get("automount_observed") is not False:
    errors.append("adopt_automount_observed")
if adopt.get("blkid_type") != "crypto_LUKS":
    errors.append("adopt_blkid_not_crypto_luks")
if adopt.get("luks_uuid_match") is not True:
    errors.append("adopt_luks_uuid_mismatch")
if adopt.get("header_sha256_match") is not True:
    errors.append("adopt_header_sha256_mismatch")
if adopt.get("sentinel_sha256_match") is not True:
    errors.append("adopt_sentinel_sha256_mismatch")
if adopt.get("mapper") != "/dev/mapper/workspaces":
    errors.append("adopt_mapper_invalid")
if adopt.get("profile") != "primary":
    errors.append("adopt_profile_not_primary")

if teardown.get("destroy_ok") is not True:
    errors.append("teardown_destroy_not_ok")
surv = teardown.get("surviving_rehearsal_resources")
if not isinstance(surv, int) or isinstance(surv, bool) or surv != 0:
    errors.append("teardown_orphans_remaining")

if errors:
    print("HOLD reason=rehearsal_evidence_incomplete details=" + ",".join(errors))
    sys.exit(1)

print("PASS reason=layer2_rehearsal_evidence_verified")
PY
}
