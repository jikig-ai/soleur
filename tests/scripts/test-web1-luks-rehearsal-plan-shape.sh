#!/usr/bin/env bash
# tests/scripts/test-web1-luks-rehearsal-plan-shape.sh
#
# Offline unit and mutation test suite for:
#   - scripts/web1-luks-rehearsal-plan-shape.sh (seed, detach, adopt, destroy modes + closed allowlist)
#   - tests/scripts/lib/web1-luks-rehearsal-gate.sh (pre-F volume parity + Layer 2 evidence grading)
#
# Ref #14081 (Gate G1 Layer 2). Zero cloud credentials, zero network calls, synthesized fixtures only.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
export LC_ALL=C

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
SCRIPT="$ROOT/scripts/web1-luks-rehearsal-plan-shape.sh"
GATE_LIB="$ROOT/tests/scripts/lib/web1-luks-rehearsal-gate.sh"

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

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

T="$(mktemp -d "${TMPDIR}/web1-luks-rehearsal-plan-shape.XXXXXX")"
trap 'rm -rf "$T"' EXIT
assert_fixture_dir "$T"

# shellcheck source=tests/scripts/lib/web1-luks-rehearsal-gate.sh
source "$GATE_LIB"

expect_rc() {
  local label="$1" want_rc="$2"
  shift 2
  local out="" got_rc=0
  out="$("$@" 2>&1)" || got_rc=$?
  cases=$((cases + 1))
  if [[ "$got_rc" -eq "$want_rc" ]]; then
    pass "$label"
  else
    fail "$label (expected rc=$want_rc got rc=$got_rc; output=$out)"
  fi
}

# Build valid synthesized plans matching the closed 8-resource + 1 data source contract
cat > "$T/seed-valid.json" <<'JSON'
{
  "format_version": "1.2",
  "configuration": {
    "root_module": {
      "resources": [
        {"address": "data.hcloud_server_type.rehearsal", "mode": "data", "type": "hcloud_server_type"},
        {"address": "hcloud_firewall.rehearsal", "mode": "managed", "type": "hcloud_firewall"},
        {"address": "hcloud_volume.web1_rehearsal_luks", "mode": "managed", "type": "hcloud_volume"},
        {"address": "hcloud_server.rehearsal", "mode": "managed", "type": "hcloud_server"},
        {"address": "hcloud_volume_attachment.web1_rehearsal_luks", "mode": "managed", "type": "hcloud_volume_attachment"}
      ]
    }
  },
  "resource_changes": [
    {
      "address": "data.hcloud_server_type.rehearsal",
      "mode": "data",
      "type": "hcloud_server_type",
      "change": { "actions": ["read"], "after": {} }
    },
    {
      "address": "hcloud_firewall.rehearsal",
      "mode": "managed",
      "type": "hcloud_firewall",
      "change": {
        "actions": ["create"],
        "after": {
          "name": "soleur-web1-luks-rehearsal-900001-fw",
          "apply_to": [],
          "rule": [
            {"direction": "out", "protocol": "tcp", "port": "443"}
          ]
        }
      }
    },
    {
      "address": "hcloud_volume.web1_rehearsal_luks",
      "mode": "managed",
      "type": "hcloud_volume",
      "change": {
        "actions": ["create"],
        "after": {
          "name": "soleur-web1-luks-rehearsal-900001-luks",
          "size": 20,
          "location": "hel1",
          "format": null,
          "delete_protection": false
        }
      }
    },
    {
      "address": "hcloud_server.rehearsal[0]",
      "mode": "managed",
      "type": "hcloud_server",
      "change": {
        "actions": ["create"],
        "after": {
          "name": "soleur-web1-luks-rehearsal-900001-seed",
          "location": "hel1",
          "server_type": "cpx22",
          "image": "ubuntu-24.04",
          "network": [],
          "placement_group_id": null
        }
      }
    },
    {
      "address": "hcloud_volume_attachment.web1_rehearsal_luks[0]",
      "mode": "managed",
      "type": "hcloud_volume_attachment",
      "change": {
        "actions": ["create"],
        "after": { "automount": false },
        "after_unknown": { "volume_id": true, "server_id": true }
      }
    }
  ]
}
JSON

cat > "$T/detach-valid.json" <<'JSON'
{
  "format_version": "1.2",
  "resource_changes": [
    {
      "address": "hcloud_volume.web1_rehearsal_luks",
      "mode": "managed",
      "type": "hcloud_volume",
      "change": { "actions": ["no-op"], "before": {"id": "9000001"}, "after": {"id": "9000001"} }
    },
    {
      "address": "hcloud_server.rehearsal[0]",
      "mode": "managed",
      "type": "hcloud_server",
      "change": { "actions": ["delete"], "before": {"name": "soleur-web1-luks-rehearsal-900001-seed"}, "after": null }
    },
    {
      "address": "hcloud_volume_attachment.web1_rehearsal_luks[0]",
      "mode": "managed",
      "type": "hcloud_volume_attachment",
      "change": { "actions": ["delete"], "before": {"volume_id": 9000001}, "after": null }
    }
  ]
}
JSON

cat > "$T/adopt-valid.json" <<'JSON'
{
  "format_version": "1.2",
  "resource_changes": [
    {
      "address": "hcloud_volume.web1_rehearsal_luks",
      "mode": "managed",
      "type": "hcloud_volume",
      "change": { "actions": ["no-op"], "before": {"id": 9000001}, "after": {"id": 9000001} }
    },
    {
      "address": "hcloud_server.rehearsal[0]",
      "mode": "managed",
      "type": "hcloud_server",
      "change": {
        "actions": ["create"],
        "after": {
          "name": "soleur-web1-luks-rehearsal-900001-adopt",
          "location": "hel1",
          "server_type": "cpx32",
          "image": "ubuntu-24.04",
          "network": [],
          "placement_group_id": null
        }
      }
    },
    {
      "address": "hcloud_volume_attachment.web1_rehearsal_luks[0]",
      "mode": "managed",
      "type": "hcloud_volume_attachment",
      "change": {
        "actions": ["create"],
        "after": { "automount": false, "volume_id": 9000001 },
        "after_unknown": { "server_id": true }
      }
    }
  ]
}
JSON

cat > "$T/destroy-valid.json" <<'JSON'
{
  "format_version": "1.2",
  "resource_changes": [
    {
      "address": "hcloud_volume.web1_rehearsal_luks",
      "mode": "managed",
      "type": "hcloud_volume",
      "change": { "actions": ["delete"], "before": {"name": "soleur-web1-luks-rehearsal-900001-luks", "delete_protection": false}, "after": null }
    },
    {
      "address": "hcloud_firewall.rehearsal",
      "mode": "managed",
      "type": "hcloud_firewall",
      "change": { "actions": ["delete"], "before": {"name": "soleur-web1-luks-rehearsal-900001-fw"}, "after": null }
    },
    {
      "address": "hcloud_server.rehearsal[0]",
      "mode": "managed",
      "type": "hcloud_server",
      "change": { "actions": ["delete"], "before": {"name": "soleur-web1-luks-rehearsal-900001-adopt", "delete_protection": false}, "after": null }
    },
    {
      "address": "hcloud_volume_attachment.web1_rehearsal_luks[0]",
      "mode": "managed",
      "type": "hcloud_volume_attachment",
      "change": { "actions": ["delete"], "before": {"volume_id": 9000001}, "after": null }
    }
  ]
}
JSON

# Positive controls
expect_rc "seed mode admits valid closed-set plan with deferred data read" 0 bash "$SCRIPT" "$T/seed-valid.json" seed
expect_rc "detach mode admits valid server+attachment delete plan" 0 bash "$SCRIPT" "$T/detach-valid.json" detach
expect_rc "adopt mode admits valid server+attachment create plan" 0 bash "$SCRIPT" "$T/adopt-valid.json" adopt
expect_rc "destroy mode admits valid rehearsal-only destroy plan" 0 bash "$SCRIPT" "$T/destroy-valid.json" destroy

printf '{"format_version": "1.2"}\n' > "$T/destroy-empty.json"
expect_rc "destroy mode admits empty-state plan with omitted resource_changes" 0 bash "$SCRIPT" "$T/destroy-empty.json" destroy
expect_rc "seed mode still refuses omitted resource_changes" 1 bash "$SCRIPT" "$T/destroy-empty.json" seed

printf '{"format_version": "1.2", "resource_changes": null}\n' > "$T/destroy-null-rc.json"
expect_rc "destroy mode refuses explicit null resource_changes" 1 bash "$SCRIPT" "$T/destroy-null-rc.json" destroy

printf '{}\n' > "$T/destroy-no-fmt.json"
expect_rc "destroy mode refuses plan missing format_version" 1 bash "$SCRIPT" "$T/destroy-no-fmt.json" destroy

# Usage & malformed JSON
expect_rc "usage error on unknown mode" 64 bash "$SCRIPT" "$T/seed-valid.json" bogus
printf '{not-json' > "$T/bad.json"
expect_rc "unparseable JSON fails closed" 1 bash "$SCRIPT" "$T/bad.json" seed

# Seed negative mutations
jq '.resource_changes[2].change.importing = {"id": "999999"}' "$T/seed-valid.json" > "$T/seed-import.json"
expect_rc "seed refuses plan carrying importing block" 1 bash "$SCRIPT" "$T/seed-import.json" seed

jq '.resource_changes += [{"address":"hcloud_server_network.rehearsal","mode":"managed","type":"hcloud_server_network","change":{"actions":["create"],"after":{}}}]' "$T/seed-valid.json" > "$T/seed-net.json"
expect_rc "seed refuses hcloud_server_network" 1 bash "$SCRIPT" "$T/seed-net.json" seed

jq '.resource_changes += [{"address":"hcloud_firewall_attachment.rehearsal_prod","mode":"managed","type":"hcloud_firewall_attachment","change":{"actions":["create"],"after":{}}}]' "$T/seed-valid.json" > "$T/seed-fwatt.json"
expect_rc "seed refuses unlisted hcloud_firewall_attachment" 1 bash "$SCRIPT" "$T/seed-fwatt.json" seed

jq '.configuration.root_module.resources += [{"address":"data.hcloud_volume.prod","mode":"data","type":"hcloud_volume"}]' "$T/seed-valid.json" > "$T/seed-cfg-data.json"
expect_rc "seed refuses unlisted data source in configuration" 1 bash "$SCRIPT" "$T/seed-cfg-data.json" seed

jq '.resource_changes[1].change.after.apply_to = [{"label_selector":"managed_by=terraform"}]' "$T/seed-valid.json" > "$T/seed-fw-apply.json"
expect_rc "seed refuses firewall apply_to label_selector" 1 bash "$SCRIPT" "$T/seed-fw-apply.json" seed

jq '.resource_changes[1].change.after.rule += [{"direction":"in","protocol":"tcp","port":"22"}]' "$T/seed-valid.json" > "$T/seed-fw-in.json"
expect_rc "seed refuses inbound firewall rule" 1 bash "$SCRIPT" "$T/seed-fw-in.json" seed

jq '.resource_changes[2].change.after.size = 50' "$T/seed-valid.json" > "$T/seed-vol-size.json"
expect_rc "seed refuses volume size > 20 GB" 1 bash "$SCRIPT" "$T/seed-vol-size.json" seed

jq '.resource_changes[2].address = "hcloud_volume.workspaces_luks"' "$T/seed-valid.json" > "$T/seed-prod-addr.json"
expect_rc "seed refuses non-rehearsal production address" 1 bash "$SCRIPT" "$T/seed-prod-addr.json" seed

jq '.resource_changes[3].change.after.network = [{"network_id": 12345}]' "$T/seed-valid.json" > "$T/seed-inline-net.json"
expect_rc "seed refuses inline network block on hcloud_server" 1 bash "$SCRIPT" "$T/seed-inline-net.json" seed

jq '.resource_changes[3].change.after.placement_group_id = 42' "$T/seed-valid.json" > "$T/seed-pg.json"
expect_rc "seed refuses placement_group_id on hcloud_server" 1 bash "$SCRIPT" "$T/seed-pg.json" seed

jq '.resource_changes[4].change.after.automount = true' "$T/seed-valid.json" > "$T/seed-automount.json"
expect_rc "seed refuses automount=true on volume attachment" 1 bash "$SCRIPT" "$T/seed-automount.json" seed

jq '.resource_changes[4].change.after.volume_id = 999999' "$T/seed-valid.json" > "$T/seed-lit-vol.json"
expect_rc "seed refuses hardcoded literal volume_id on attachment" 1 bash "$SCRIPT" "$T/seed-lit-vol.json" seed

jq '.resource_changes[2].change.after.format = "ext4"' "$T/seed-valid.json" > "$T/seed-format.json"
expect_rc "seed refuses non-null volume format" 1 bash "$SCRIPT" "$T/seed-format.json" seed

jq '.resource_changes[2].change.after.delete_protection = true' "$T/seed-valid.json" > "$T/seed-prot.json"
expect_rc "seed refuses delete_protection=true on disposable volume" 1 bash "$SCRIPT" "$T/seed-prot.json" seed

jq '.resource_changes[3].change.after.server_type = "cx33"' "$T/seed-valid.json" > "$T/seed-stype.json"
expect_rc "seed refuses disallowed server_type" 1 bash "$SCRIPT" "$T/seed-stype.json" seed

# Detach negative mutations
jq '.resource_changes[0].change.actions = ["delete"]' "$T/detach-valid.json" > "$T/detach-vol.json"
expect_rc "detach refuses deleting web1_rehearsal_luks volume" 1 bash "$SCRIPT" "$T/detach-vol.json" detach

jq '.resource_changes = [.resource_changes[0], .resource_changes[1]]' "$T/detach-valid.json" > "$T/detach-missing-att.json"
expect_rc "detach refuses plan missing attachment delete" 1 bash "$SCRIPT" "$T/detach-missing-att.json" detach

# Adopt negative mutations
jq '.resource_changes[0].change.actions = ["delete", "create"]' "$T/adopt-valid.json" > "$T/adopt-vol-replace.json"
expect_rc "adopt refuses replacing web1_rehearsal_luks volume" 1 bash "$SCRIPT" "$T/adopt-vol-replace.json" adopt

jq '.resource_changes[1].change.actions = ["delete", "create"]' "$T/adopt-valid.json" > "$T/adopt-in-place-replace.json"
expect_rc "adopt refuses in-place delete+create instead of post-detach create" 1 bash "$SCRIPT" "$T/adopt-in-place-replace.json" adopt

jq '.resource_changes[2].change.after.volume_id = 999999' "$T/adopt-valid.json" > "$T/adopt-wrong-vol.json"
expect_rc "adopt refuses attachment volume_id mismatch vs web1_rehearsal_luks" 1 bash "$SCRIPT" "$T/adopt-wrong-vol.json" adopt

jq '.resource_changes[2].change.after.automount = true' "$T/adopt-valid.json" > "$T/adopt-automount.json"
expect_rc "adopt refuses automount=true on volume attachment" 1 bash "$SCRIPT" "$T/adopt-automount.json" adopt

jq '.resource_changes[1].change.after.name = "soleur-web1-luks-rehearsal-900001-seed"' "$T/adopt-valid.json" > "$T/adopt-bad-name.json"
expect_rc "adopt refuses server name without -adopt suffix" 1 bash "$SCRIPT" "$T/adopt-bad-name.json" adopt

jq '.resource_changes[0].change.actions = ["forget"]' "$T/adopt-valid.json" > "$T/adopt-forget.json"
expect_rc "adopt refuses unknown/forget action verb" 1 bash "$SCRIPT" "$T/adopt-forget.json" adopt

# Destroy negative mutations
jq '.resource_changes[0].change.before.delete_protection = true' "$T/destroy-valid.json" > "$T/destroy-prot.json"
expect_rc "destroy refuses deleting delete-protected volume" 1 bash "$SCRIPT" "$T/destroy-prot.json" destroy

jq '.resource_changes[0].change.before.name = "soleur-web-platform-data-luks"' "$T/destroy-valid.json" > "$T/destroy-prod-name.json"
expect_rc "destroy refuses deleting non-rehearsal Hetzner volume name" 1 bash "$SCRIPT" "$T/destroy-prod-name.json" destroy

jq '.resource_changes[0].address = "hcloud_volume.workspaces_luks"' "$T/destroy-valid.json" > "$T/destroy-prod-addr.json"
expect_rc "destroy refuses deleting unlisted address" 1 bash "$SCRIPT" "$T/destroy-prod-addr.json" destroy

# Pre-F read-only volume metadata parity verifier tests (synthetic IDs only)
cat > "$T/parity-valid.json" <<'JSON'
{
  "schema": "soleur.web1_pref_volume_parity.v1",
  "rehearsal_volume": {
    "id": 9000001,
    "name": "soleur-web1-luks-rehearsal-900001-luks",
    "location": { "name": "hel1" },
    "format": null,
    "status": "available",
    "linux_device": "/dev/disk/by-id/scsi-0HC_Volume_9000001",
    "attachment_automount": false,
    "protection": { "delete": false }
  },
  "production_volume": {
    "id": 9000002,
    "name": "soleur-web-platform-data-luks",
    "location": { "name": "hel1" },
    "format": null,
    "status": "available",
    "linux_device": "/dev/disk/by-id/scsi-0HC_Volume_9000002",
    "attachment_automount": false,
    "protection": { "delete": true }
  }
}
JSON

expect_rc "pre-F volume parity gate admits valid parity bundle" 0 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-valid.json"

jq '.rehearsal_volume.id = 9000002 | .rehearsal_volume.linux_device = "/dev/disk/by-id/scsi-0HC_Volume_9000002"' "$T/parity-valid.json" > "$T/parity-same-id.json"
expect_rc "pre-F parity refuses rehearsal/production ID collision" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-same-id.json"

jq '.production_volume.protection.delete = false' "$T/parity-valid.json" > "$T/parity-prod-unprot.json"
expect_rc "pre-F parity refuses unprotected production volume" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-prod-unprot.json"

jq '.rehearsal_volume.protection.delete = true' "$T/parity-valid.json" > "$T/parity-reh-prot.json"
expect_rc "pre-F parity refuses delete-protected rehearsal volume" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-reh-prot.json"

jq '.rehearsal_volume.linux_device = "/dev/disk/by-id/scsi-0HC_Volume_9999999"' "$T/parity-valid.json" > "$T/parity-dev-id.json"
expect_rc "pre-F parity refuses linux_device ID mismatch" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-dev-id.json"

jq '.rehearsal_volume.name = "soleur-web1-luks-rehearsal900001"' "$T/parity-valid.json" > "$T/parity-no-hyphen.json"
expect_rc "pre-F parity refuses rehearsal name missing trailing hyphen" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-no-hyphen.json"

jq '.production_volume.format = "ext4"' "$T/parity-valid.json" > "$T/parity-format.json"
expect_rc "pre-F parity refuses non-null production format" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-format.json"

jq '.production_volume.attachment_automount = true' "$T/parity-valid.json" > "$T/parity-automount.json"
expect_rc "pre-F parity refuses production automount=true" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-automount.json"

jq '.rehearsal_volume.location.name = "fsn1"' "$T/parity-valid.json" > "$T/parity-loc.json"
expect_rc "pre-F parity refuses non-hel1 location" 1 web1_luks_rehearsal_grade_pref_volume_parity "$T/parity-loc.json"

# Layer 2 evidence artifact grader tests
cat > "$T/evidence-valid.json" <<'JSON'
{
  "schema": "soleur.web1_luks_rehearsal_evidence.v1",
  "nonreusable_for_ac2_exact_tuple": true,
  "server_type": "cpx22",
  "max_hours": 4,
  "worst_case_vat_incl_eur": 0.14,
  "seed": {
    "status": "ok",
    "attach_seconds": 15,
    "automount_observed": false
  },
  "detach": {
    "volume_unassigned_verified": true
  },
  "adopt": {
    "status": "ok",
    "profile": "primary",
    "mapper": "/dev/mapper/workspaces",
    "attach_seconds": 12,
    "automount_observed": false,
    "blkid_type": "crypto_LUKS",
    "luks_uuid_match": true,
    "header_sha256_match": true,
    "sentinel_sha256_match": true
  },
  "teardown": {
    "destroy_ok": true,
    "surviving_rehearsal_resources": 0
  }
}
JSON

expect_rc "evidence grader admits complete Layer 2 evidence bundle" 0 web1_luks_rehearsal_grade_evidence "$T/evidence-valid.json"

jq '.adopt.attach_seconds = 300' "$T/evidence-valid.json" > "$T/ev-slow.json"
expect_rc "evidence grader refuses attach_seconds >= 300" 1 web1_luks_rehearsal_grade_evidence "$T/ev-slow.json"

jq '.seed.attach_seconds = 300' "$T/evidence-valid.json" > "$T/ev-seed-slow.json"
expect_rc "evidence grader refuses seed attach_seconds >= 300" 1 web1_luks_rehearsal_grade_evidence "$T/ev-seed-slow.json"

jq '.adopt.header_sha256_match = false' "$T/evidence-valid.json" > "$T/ev-hdr.json"
expect_rc "evidence grader refuses mismatched LUKS2 header digest" 1 web1_luks_rehearsal_grade_evidence "$T/ev-hdr.json"

jq '.adopt.blkid_type = "ext4"' "$T/evidence-valid.json" > "$T/ev-blkid.json"
expect_rc "evidence grader refuses non-crypto_LUKS blkid_type" 1 web1_luks_rehearsal_grade_evidence "$T/ev-blkid.json"

jq '.teardown.destroy_ok = false' "$T/evidence-valid.json" > "$T/ev-destroy.json"
expect_rc "evidence grader refuses destroy_ok=false" 1 web1_luks_rehearsal_grade_evidence "$T/ev-destroy.json"

jq '.teardown.surviving_rehearsal_resources = false' "$T/evidence-valid.json" > "$T/ev-bool-zero.json"
expect_rc "evidence grader refuses boolean false coerced as 0 orphans" 1 web1_luks_rehearsal_grade_evidence "$T/ev-bool-zero.json"

jq '.teardown.surviving_rehearsal_resources = 1' "$T/evidence-valid.json" > "$T/ev-orphan.json"
expect_rc "evidence grader refuses surviving rehearsal orphans" 1 web1_luks_rehearsal_grade_evidence "$T/ev-orphan.json"

jq '.nonreusable_for_ac2_exact_tuple = false' "$T/evidence-valid.json" > "$T/ev-reuse.json"
expect_rc "evidence grader refuses missing supplemental-research boundary flag" 1 web1_luks_rehearsal_grade_evidence "$T/ev-reuse.json"

jq '.worst_case_vat_incl_eur = 10.01' "$T/evidence-valid.json" > "$T/ev-cap.json"
expect_rc "evidence grader refuses spend above EUR 10.00 NTE cap" 1 web1_luks_rehearsal_grade_evidence "$T/ev-cap.json"

sed 's/"worst_case_vat_incl_eur": 0.14/"worst_case_vat_incl_eur": NaN/' "$T/evidence-valid.json" > "$T/ev-nan.json"
expect_rc "evidence grader refuses non-standard NaN cost" 1 web1_luks_rehearsal_grade_evidence "$T/ev-nan.json"

MIN_CASES=50
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] case count %d below MIN_CASES %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '[FATAL] accounting mismatch: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'test-web1-luks-rehearsal-plan-shape: FAIL (%d/%d failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'test-web1-luks-rehearsal-plan-shape: PASS (%d/%d)\n' "$passes" "$cases"
