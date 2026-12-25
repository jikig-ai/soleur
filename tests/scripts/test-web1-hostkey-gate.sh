#!/usr/bin/env bash
# Hermetic TDD suite for tests/scripts/lib/web1-hostkey-gate.sh (Ref #14081, Vehicle #5).
# Covers:
#   1. Dynamic 28 web-1 / 10 web-2 SSH terraform_data HCL census (live repo + reordered sandbox)
#   2. Non-dial / no-writer proof before host-key capture
#   3. Off-host ECDSA-P256 fingerprint + ADMIN_IPS direct vantage + write-known-hosts.sh + H1 parity + CRLF must-PASS
#   4. Reviewed pin-PR single-file containment + concluded merge + continuous release exclusion during freeze
#   5. Fresh strictly post-merge freeze revalidation
#   6. Authenticated pinned 28 web-1 / 10 web-2 parity + 5-axis web-2 anti-substitution
#   7. Monotonic 7-stage chronology grading + cmp-verified library-copy mutation controls
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GATE_LIB="$REPO_ROOT/tests/scripts/lib/web1-hostkey-gate.sh"
INFRA_DIR="$REPO_ROOT/apps/web-platform/infra"

# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (#7652).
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

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193)
_st_p=$PASS; _st_f=$FAIL
pass "self-test pass" >/dev/null
fail "self-test fail" >/dev/null
if [[ $((PASS - _st_p)) -ne 1 || $((FAIL - _st_f)) -ne 1 ]]; then
  printf 'test-web1-hostkey-gate: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_whkg_floor() {
  local rc="${_whkg_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=48
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-hostkey-gate: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-hostkey-gate: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_whkg_rc=$?; _whkg_floor' EXIT

if [[ ! -r "$GATE_LIB" ]]; then
  printf 'test-web1-hostkey-gate: FAIL (gate library missing at %s)\n' "$GATE_LIB" >&2
  exit 1
fi
# shellcheck disable=SC1090,SC1091
source "$GATE_LIB"

# Generate ephemeral test-only keys at runtime (cq-test-fixtures-synthesized-only)
ssh-keygen -q -t ecdsa -b 256 -N "" -f "$TMPD/web1_ecdsa"
ssh-keygen -q -t ecdsa -b 256 -N "" -f "$TMPD/web2_ecdsa"
ssh-keygen -q -t ecdsa -b 256 -N "" -f "$TMPD/other_ecdsa"
ssh-keygen -q -t ed25519 -N "" -f "$TMPD/web1_ed25519"
ssh-keygen -q -t rsa -b 2048 -N "" -f "$TMPD/web1_rsa"

W1_KEY=$(awk '{print $1 " " $2}' "$TMPD/web1_ecdsa.pub")
W1_FP=$(ssh-keygen -lf "$TMPD/web1_ecdsa.pub" | awk '{print $2}')
W2_KEY=$(awk '{print $1 " " $2}' "$TMPD/web2_ecdsa.pub")
W2_FP=$(ssh-keygen -lf "$TMPD/web2_ecdsa.pub" | awk '{print $2}')
OTHER_KEY=$(awk '{print $1 " " $2}' "$TMPD/other_ecdsa.pub")
OTHER_FP=$(ssh-keygen -lf "$TMPD/other_ecdsa.pub" | awk '{print $2}')
ED_KEY=$(awk '{print $1 " " $2}' "$TMPD/web1_ed25519.pub")
ED_FP=$(ssh-keygen -lf "$TMPD/web1_ed25519.pub" | awk '{print $2}')
RSA_KEY=$(awk '{print $1 " " $2}' "$TMPD/web1_rsa.pub")
RSA_FP=$(ssh-keygen -lf "$TMPD/web1_rsa.pub" | awk '{print $2}')

write_pin_file() {
  local dest="$1" fp="$2" keyline="$3" crlf="${4:-0}"
  assert_fixture_dir "$TMPD"
  if [[ "$crlf" == "1" ]]; then
    printf '# synthesized web-1 pin\r\n# captured: 2026-12-25T10:05:00Z by scripts/capture-web-1-host-key.sh\r\n# fingerprint: %s\r\n%s\r\n' "$fp" "$keyline" > "$dest"
  else
    printf '# synthesized web-1 pin\n# captured: 2026-12-25T10:05:00Z by scripts/capture-web-1-host-key.sh\n# fingerprint: %s\n%s\n' "$fp" "$keyline" > "$dest"
  fi
}

PIN_OK="$TMPD/web1.pin.pub"
write_pin_file "$PIN_OK" "$W1_FP" "$W1_KEY" 0
PIN_OK_SHA=$(sha256sum "$PIN_OK" | awk '{print $1}')

PIN_CRLF="$TMPD/web1.crlf.pub"
write_pin_file "$PIN_CRLF" "$W1_FP" "$W1_KEY" 1

COMMIT_SHA="1111111111111111111111111111111111111111"
PIN_MERGE_SHA="2222222222222222222222222222222222222222"
WF_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
REND_SHA="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
PARENT_SHA="cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
IMG_DIGEST="sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
W1_BOOT_ID="11111111-2222-4333-8444-555555555555"
W2_BOOT_ID="66666666-7777-4888-8999-aaaaaaaaaaaa"
W1_INV_SHA="eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
W2_INV_SHA="ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"

assert_hold() {
  local label="$1" want="$2"
  shift 2
  CASES=$((CASES + 1))
  local rc=0 out=""
  out=$("$@" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"$want"* ]]; then
    pass "$label"
  else
    fail "$label (want rc!=0 + '$want', got rc=$rc out='$out')"
  fi
}

assert_pass() {
  local label="$1" want="$2"
  shift 2
  CASES=$((CASES + 1))
  local rc=0 out=""
  out=$("$@" 2>&1) || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"$want"* ]]; then
    pass "$label"
  else
    fail "$label (want rc=0 + '$want', got rc=$rc out='$out')"
  fi
}

echo "=== 0. Committed pin validator ==="
write_pin_file "$TMPD/pin_bad_h1_early.pub" "$OTHER_FP" "$W1_KEY" 0
assert_pass "HKG-0a: committed repo web-1-ssh-host-key.pub passes write-known-hosts + H1 parity" "PASS stage=committed_pin" \
  web1_hostkey_verify_committed_pin "$INFRA_DIR/web-1-ssh-host-key.pub"
assert_hold "HKG-0b: drifted H1 fingerprint header rejected by committed pin validator" "header_fingerprint_mismatch" \
  web1_hostkey_verify_committed_pin "$TMPD/pin_bad_h1_early.pub"

echo "=== 1. Live 28 web-1 / 10 web-2 HCL provisioner census ==="

rc=0
CENSUS_JSON=$(web1_hostkey_derive_provisioner_census "$INFRA_DIR" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 ]] && printf '%s' "$CENSUS_JSON" | jq -e '.web1_count == 28 and .web2_count == 10 and .other_count == 0' >/dev/null 2>&1; then
  pass "HKG-1a: live HCL sweep derives exact 28 web-1, 10 web-2, 0 other SSH terraform_data resources"
else
  fail "HKG-1a: live HCL census failed (rc=$rc out='$CENSUS_JSON')"
fi

# Reordered synthetic sandbox infra_dir must also derive exact 28/10
mkdir -p "$TMPD/synth_infra"
python3 -I - "$TMPD/synth_infra" <<'PY'
import os, sys
d = sys.argv[1]
blocks = []
for i in range(10):
    blocks.append(f'resource "terraform_data" "synth_w2_{i:02d}" {{\n  connection {{\n    type = "ssh"\n    host = local.web_2_host\n  }}\n}}\n')
for i in range(28):
    blocks.append(f'resource "terraform_data" "synth_w1_{i:02d}" {{\n  connection {{\n    type = "ssh"\n    host = local.web_1_host\n  }}\n}}\n')
# Comment decoy must be ignored
blocks.append('# resource "terraform_data" "commented_decoy" { connection { type = "ssh" } }\n')
with open(os.path.join(d, "b_reordered.tf"), "w", encoding="utf-8") as fh:
    fh.write("\n".join(reversed(blocks)))
PY
assert_pass "HKG-1b (must-PASS non-canonical): reordered synthetic HCL sandbox derives 28 web-1 / 10 web-2" '"web1_count":28' \
  web1_hostkey_derive_provisioner_census "$TMPD/synth_infra"

# Drop 1 resource from synthetic infra_dir -> must fail closed
mkdir -p "$TMPD/synth_infra_short"
python3 -I - "$TMPD/synth_infra_short" <<'PY'
import os, sys
d = sys.argv[1]
blocks = [f'resource "terraform_data" "w1_{i}" {{ connection {{ type = "ssh" }} }}\n' for i in range(27)]
blocks += [f'resource "terraform_data" "w2_{i}_web2" {{ connection {{ type = "ssh" }} }}\n' for i in range(10)]
with open(os.path.join(d, "short.tf"), "w", encoding="utf-8") as fh:
    fh.write("\n".join(blocks))
PY
assert_hold "HKG-1c: HCL census with 27 web-1 fails closed" "provisioner_census_count_mismatch" \
  web1_hostkey_derive_provisioner_census "$TMPD/synth_infra_short"

echo "=== 2. Non-dial / no-writer proof ==="

cat > "$TMPD/nondial_ok.json" <<'EOF'
{
  "non_dial_boot": true,
  "ssh_dials_attempted": 0,
  "active_writers": 0,
  "containers_started": 0,
  "tofu_detected": false,
  "adhoc_ssh_parity_detected": false,
  "freeze_active": true,
  "exempt_configured": false,
  "verified_at": "2026-12-25T10:00:00Z"
}
EOF
assert_pass "HKG-2a: valid non-dial/no-writer proof passes" "PASS stage=nondial_nowriter" \
  web1_hostkey_verify_nondial_nowriter "$TMPD/nondial_ok.json"

jq '.ssh_dials_attempted = 1' "$TMPD/nondial_ok.json" > "$TMPD/nd_dial.json"
assert_hold "HKG-2b: ssh_dials_attempted=1 rejected" "nondial_violated" web1_hostkey_verify_nondial_nowriter "$TMPD/nd_dial.json"

jq '.active_writers = 1' "$TMPD/nondial_ok.json" > "$TMPD/nd_writer.json"
assert_hold "HKG-2c: active_writers=1 rejected" "writers_active" web1_hostkey_verify_nondial_nowriter "$TMPD/nd_writer.json"

jq '.tofu_detected = true' "$TMPD/nondial_ok.json" > "$TMPD/nd_tofu.json"
assert_hold "HKG-2d: tofu_detected=true rejected" "tofu_detected" web1_hostkey_verify_nondial_nowriter "$TMPD/nd_tofu.json"

jq '.exempt_configured = true' "$TMPD/nondial_ok.json" > "$TMPD/nd_exempt.json"
assert_hold "HKG-2e: exempt_configured=true rejected" "exempt_configured" web1_hostkey_verify_nondial_nowriter "$TMPD/nd_exempt.json"

jq '.adhoc_ssh_parity_detected = true' "$TMPD/nondial_ok.json" > "$TMPD/nd_adhoc.json"
assert_hold "HKG-2f: adhoc_ssh_parity_detected=true rejected" "adhoc_ssh_parity" web1_hostkey_verify_nondial_nowriter "$TMPD/nd_adhoc.json"

echo "=== 3. Identity attestation, off-host emission, ADMIN_IPS comparison & pin validation ==="

cat > "$TMPD/attestation_ok.json" <<EOF
{
  "schema_version": "soleur.identity_attestation.v1",
  "read_only": true,
  "authorizes_mutation": false,
  "new_server_id": "200000001",
  "new_hetzner_image_id": "300000001",
  "old_hetzner_image_id": "300000001",
  "config_merge_sha": "$COMMIT_SHA",
  "source_template_sha256": "$WF_SHA",
  "rendered_template_sha256": "$REND_SHA",
  "app_image_digest": "$IMG_DIGEST",
  "terraform_version": "1.10.5",
  "provider_pins": {"hcloud": "1.63.0"},
  "primary_render": {
    "volume_id": "400000001",
    "luks_profile": "primary",
    "mapper_path": "/dev/mapper/workspaces",
    "no_format": true
  },
  "volume_id": "400000001",
  "attachment_state": "attached",
  "retained_root_disk": {
    "id": "disk-old-100000001",
    "state": "retained",
    "size_gb": 80,
    "image": "ubuntu-24.04",
    "attachment": "detached",
    "purpose": "legal-reviewed-cleanup",
    "disposition": "pending-separate-vehicle"
  },
  "primary_ip": {
    "id": "900001",
    "address": "203.0.113.42",
    "attachment": "200000001"
  },
  "apply_epoch": 1766656800,
  "host_name": "soleur-web-1",
  "boot_id": "$W1_BOOT_ID",
  "parent_manifest_sha256": "$PARENT_SHA",
  "run_id": "50000000002"
}
EOF

cat > "$TMPD/offhost_ok.json" <<EOF
{
  "emitted_off_host": true,
  "via_cloudflare_tunnel": false,
  "server_id": "200000001",
  "boot_id": "$W1_BOOT_ID",
  "apply_epoch": 1766656800,
  "host_key_algo": "ecdsa-sha2-nistp256",
  "key_line": "$W1_KEY",
  "fingerprint_sha256": "$W1_FP",
  "emitted_at": "2026-12-25T10:02:00Z"
}
EOF

cat > "$TMPD/admin_ips_ok.json" <<EOF
{
  "vantage": "admin_ips_direct",
  "ran_in_ci": false,
  "via_cloudflare_tunnel": false,
  "target_ipv4": "203.0.113.42",
  "scanned_key_count": 1,
  "key_type": "ecdsa-sha2-nistp256",
  "key_line": "$W1_KEY",
  "fingerprint_sha256": "$W1_FP",
  "known_hosts_conflict": false,
  "compared_at": "2026-12-25T10:03:00Z"
}
EOF

cat > "$TMPD/web2_identity.json" <<EOF
{
  "server_id": "181190882",
  "boot_id": "$W2_BOOT_ID",
  "host_key_fp": "$W2_FP",
  "inventory_sha256": "$W2_INV_SHA",
  "serve_row_id": "serve-row-web2-001"
}
EOF

assert_pass "HKG-3a: valid attestation + off-host + ADMIN_IPS + write-known-hosts pin passes" "PASS stage=offhost_admin_ips" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/admin_ips_ok.json" "$PIN_OK" "$TMPD/web2_identity.json"

assert_pass "HKG-3b (must-PASS non-canonical): CRLF-terminated pin with ephemeral key + RFC 5737 203.0.113.42 passes" "PASS stage=offhost_admin_ips" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/admin_ips_ok.json" "$PIN_CRLF" "$TMPD/web2_identity.json"

jq --arg k "$OTHER_KEY" --arg fp "$OTHER_FP" '.key_line = $k | .fingerprint_sha256 = $fp' "$TMPD/admin_ips_ok.json" > "$TMPD/adm_mismatch.json"
assert_hold "HKG-3c: ADMIN_IPS fingerprint mismatch vs off-host rejected" "fingerprint_mismatch" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/adm_mismatch.json" "$PIN_OK" "$TMPD/web2_identity.json"

jq '.ran_in_ci = true' "$TMPD/admin_ips_ok.json" > "$TMPD/adm_ci.json"
assert_hold "HKG-3d: ADMIN_IPS capture ran_in_ci=true rejected (CI keyscan is TOFU)" "ci_keyscan_forbidden" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/adm_ci.json" "$PIN_OK" "$TMPD/web2_identity.json"

jq '.via_cloudflare_tunnel = true' "$TMPD/admin_ips_ok.json" > "$TMPD/adm_tunnel.json"
assert_hold "HKG-3e: ADMIN_IPS capture via Cloudflare tunnel rejected" "tunnel_vantage_forbidden" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/adm_tunnel.json" "$PIN_OK" "$TMPD/web2_identity.json"

jq '.target_ipv4 = "10.0.1.10"' "$TMPD/admin_ips_ok.json" > "$TMPD/adm_priv.json"
assert_hold "HKG-3f: private RFC1918 target_ipv4 rejected" "private_ipv4_forbidden" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/adm_priv.json" "$PIN_OK" "$TMPD/web2_identity.json"

write_pin_file "$TMPD/pin_ed.pub" "$ED_FP" "$ED_KEY" 0
assert_hold "HKG-3g: ED25519 candidate pin rejected by write-known-hosts.sh" "pin_shape_invalid" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/admin_ips_ok.json" "$TMPD/pin_ed.pub" "$TMPD/web2_identity.json"

write_pin_file "$TMPD/pin_rsa.pub" "$RSA_FP" "$RSA_KEY" 0
assert_hold "HKG-3h: RSA candidate pin rejected by write-known-hosts.sh" "pin_shape_invalid" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/admin_ips_ok.json" "$TMPD/pin_rsa.pub" "$TMPD/web2_identity.json"

printf '# fingerprint: %s\n%s\n%s\n' "$W1_FP" "$W1_KEY" "$OTHER_KEY" > "$TMPD/pin_multi.pub"
assert_hold "HKG-3i: multi-key candidate pin rejected by write-known-hosts.sh" "pin_shape_invalid" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/admin_ips_ok.json" "$TMPD/pin_multi.pub" "$TMPD/web2_identity.json"

write_pin_file "$TMPD/pin_bad_h1.pub" "$OTHER_FP" "$W1_KEY" 0
assert_hold "HKG-3j: H1 # fingerprint header drift vs key line rejected" "header_fingerprint_mismatch" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/offhost_ok.json" "$TMPD/admin_ips_ok.json" "$TMPD/pin_bad_h1.pub" "$TMPD/web2_identity.json"

# Web-2 key substitution into web-1 pin
jq --arg k "$W2_KEY" --arg fp "$W2_FP" '.key_line = $k | .fingerprint_sha256 = $fp' "$TMPD/offhost_ok.json" > "$TMPD/off_w2.json"
jq --arg k "$W2_KEY" --arg fp "$W2_FP" '.key_line = $k | .fingerprint_sha256 = $fp' "$TMPD/admin_ips_ok.json" > "$TMPD/adm_w2.json"
write_pin_file "$TMPD/pin_w2.pub" "$W2_FP" "$W2_KEY" 0
assert_hold "HKG-3k: web-2 host key substituted for web-1 rejected" "web2_substitution_detected" \
  web1_hostkey_verify_offhost_and_admin_ips "$TMPD/attestation_ok.json" "$TMPD/off_w2.json" "$TMPD/adm_w2.json" "$TMPD/pin_w2.pub" "$TMPD/web2_identity.json"

echo "=== 4. Pin-PR containment & continuous release exclusion ==="

cat > "$TMPD/pin_pr_ok.json" <<EOF
{
  "pr_number": 14999,
  "state": "MERGED",
  "merged": true,
  "merge_commit_sha": "$PIN_MERGE_SHA",
  "merged_at": "2026-12-25T10:10:00Z",
  "changed_files": ["apps/web-platform/infra/web-1-ssh-host-key.pub"],
  "checks_concluded_success": true,
  "pending_or_failed_checks": 0,
  "same_turn_watch_terminal": true,
  "pr_body_fingerprint_sha256": "$W1_FP",
  "pin_file_sha256": "$PIN_OK_SHA"
}
EOF

cat > "$TMPD/release_runs_ok.json" <<'EOF'
{
  "freeze_exclusion_active": true,
  "web_platform_release_push_runs": 0,
  "web_platform_release_workflow_run_runs": 0,
  "unapproved_infra_apply_runs": 0,
  "runs": []
}
EOF

assert_pass "HKG-4a: single-file pin PR + concluded merge + zero release/apply runs passes" "PASS stage=pin_pr_containment" \
  web1_hostkey_verify_pin_pr_containment "$TMPD/pin_pr_ok.json" "$TMPD/release_runs_ok.json" "$W1_FP" "$PIN_OK"

jq '.changed_files = ["apps/web-platform/infra/web-1-ssh-host-key.pub", "apps/web-platform/infra/server.tf"]' "$TMPD/pin_pr_ok.json" > "$TMPD/pr_extra.json"
assert_hold "HKG-4b: pin PR touching extra file server.tf rejected" "pin_pr_path_violation" \
  web1_hostkey_verify_pin_pr_containment "$TMPD/pr_extra.json" "$TMPD/release_runs_ok.json" "$W1_FP" "$PIN_OK"

jq '.checks_concluded_success = false | .pending_or_failed_checks = 1' "$TMPD/pin_pr_ok.json" > "$TMPD/pr_unconcluded.json"
assert_hold "HKG-4c: pin PR without concluded success rejected" "pin_pr_checks_not_concluded" \
  web1_hostkey_verify_pin_pr_containment "$TMPD/pr_unconcluded.json" "$TMPD/release_runs_ok.json" "$W1_FP" "$PIN_OK"

jq '.web_platform_release_push_runs = 1' "$TMPD/release_runs_ok.json" > "$TMPD/rel_leak.json"
assert_hold "HKG-4d: uncontained web-platform-release push run during freeze rejected" "uncontained_release_run" \
  web1_hostkey_verify_pin_pr_containment "$TMPD/pin_pr_ok.json" "$TMPD/rel_leak.json" "$W1_FP" "$PIN_OK"

jq '.unapproved_infra_apply_runs = 1' "$TMPD/release_runs_ok.json" > "$TMPD/app_leak.json"
assert_hold "HKG-4e: unapproved infra apply run during freeze rejected" "uncontained_apply_run" \
  web1_hostkey_verify_pin_pr_containment "$TMPD/pin_pr_ok.json" "$TMPD/app_leak.json" "$W1_FP" "$PIN_OK"

echo "=== 5. Fresh post-merge freeze revalidation ==="

cat > "$TMPD/freeze_ok.json" <<'EOF'
{
  "revalidated_at": "2026-12-25T10:12:00Z",
  "freeze_status": "authoritative",
  "new_sessions_paused": true,
  "exempt_configured": false,
  "active_writers": 0,
  "agent_sessions_live": 0,
  "untracked_starts": 0,
  "fallback_used": false,
  "freshness_ok": true
}
EOF

assert_pass "HKG-5a: fresh post-merge authoritative freeze revalidation passes" "PASS stage=freeze_revalidation" \
  web1_hostkey_verify_fresh_freeze_revalidation "$TMPD/freeze_ok.json" "2026-12-25T10:10:00Z"

jq '.revalidated_at = "2026-12-25T10:09:59Z"' "$TMPD/freeze_ok.json" > "$TMPD/freeze_stale.json"
assert_hold "HKG-5b: stale pre-merge freeze revalidation rejected" "freeze_revalidation_pre_merge" \
  web1_hostkey_verify_fresh_freeze_revalidation "$TMPD/freeze_stale.json" "2026-12-25T10:10:00Z"

jq '.revalidated_at = "2026-12-25T10:10:00Z"' "$TMPD/freeze_ok.json" > "$TMPD/freeze_eq.json"
assert_hold "HKG-5c: equal-timestamp freeze revalidation rejected (must be strictly post-merge)" "freeze_revalidation_pre_merge" \
  web1_hostkey_verify_fresh_freeze_revalidation "$TMPD/freeze_eq.json" "2026-12-25T10:10:00Z"

jq '.fallback_used = true' "$TMPD/freeze_ok.json" > "$TMPD/freeze_fb.json"
assert_hold "HKG-5d: freeze revalidation with fallback_used=true rejected" "freeze_fail_open" \
  web1_hostkey_verify_fresh_freeze_revalidation "$TMPD/freeze_fb.json" "2026-12-25T10:10:00Z"

echo "=== 6. Authenticated pinned 28/10 parity & 5-axis web-2 anti-substitution ==="

python3 -I - "$CENSUS_JSON" "$TMPD/parity_ok.json" "$W1_FP" "$W2_FP" "$W1_BOOT_ID" "$W2_BOOT_ID" "$PIN_MERGE_SHA" "$W1_INV_SHA" "$W2_INV_SHA" <<'PY'
import json, sys
census = json.loads(sys.argv[1])
out_path, w1_fp, w2_fp, w1_boot, w2_boot, merge_sha, w1_inv, w2_inv = sys.argv[2:]
doc = {
    "verified_at": "2026-12-25T10:15:00Z",
    "web1_inventory_sha256": w1_inv,
    "web1_serve_row_id": "serve-row-web1-001",
    "web1_items": [
        {
            "resource": r,
            "status": "pass",
            "auth_mode": "pinned_host_key",
            "tofu_used": False,
            "adhoc_ssh": False,
            "server_id": "200000001",
            "boot_id": w1_boot,
            "host_key_fp": w1_fp,
            "pin_merge_sha": merge_sha,
            "verified_at": "2026-12-25T10:14:00Z",
        }
        for r in census["web1"]
    ],
    "web2_items": [
        {
            "resource": r,
            "status": "pass",
            "auth_mode": "pinned_host_key",
            "tofu_used": False,
            "adhoc_ssh": False,
            "server_id": "181190882",
            "boot_id": w2_boot,
            "host_key_fp": w2_fp,
            "pin_merge_sha": merge_sha,
            "verified_at": "2026-12-25T10:14:00Z",
        }
        for r in census["web2"]
    ],
}
with open(out_path, "w", encoding="utf-8") as fh:
    json.dump(doc, fh, indent=2)
PY

assert_pass "HKG-6a: complete 28 web-1 / 10 web-2 authenticated pinned parity passes" "web1_parity=28/28 web2_parity=10/10" \
  web1_hostkey_grade_parity "$TMPD/parity_ok.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

# Omit 1 of 28 web-1 items
jq '.web1_items |= map(select(.resource != "terraform_data.workspaces_boot_unlock_install"))' "$TMPD/parity_ok.json" > "$TMPD/par_missing_w1.json"
assert_hold "HKG-6b: omitting 1 of 28 web-1 items fails exact set check" "web1_parity_set_mismatch" \
  web1_hostkey_grade_parity "$TMPD/par_missing_w1.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

# Duplicate 1 web-1 item to keep count 28 while dropping another
jq '.web1_items |= (map(select(.resource != "terraform_data.workspaces_boot_unlock_install")) + [.[0]])' "$TMPD/parity_ok.json" > "$TMPD/par_dup_w1.json"
assert_hold "HKG-6c: duplicated web-1 item masking missing resource rejected" "web1_parity_duplicate_or_missing" \
  web1_hostkey_grade_parity "$TMPD/par_dup_w1.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

# Omit 1 of 10 web-2 items
jq '.web2_items |= map(select(.resource != "terraform_data.root_authorized_keys_web2"))' "$TMPD/parity_ok.json" > "$TMPD/par_missing_w2.json"
assert_hold "HKG-6d: omitting 1 of 10 web-2 items fails exact set check" "web2_parity_set_mismatch" \
  web1_hostkey_grade_parity "$TMPD/par_missing_w2.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

# TOFU / adhoc_ssh / pre-merge parity item rejected
jq '.web1_items[0].tofu_used = true' "$TMPD/parity_ok.json" > "$TMPD/par_tofu.json"
assert_hold "HKG-6e: parity item with tofu_used=true rejected" "parity_item_invalid" \
  web1_hostkey_grade_parity "$TMPD/par_tofu.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

jq '.web1_items[0].adhoc_ssh = true' "$TMPD/parity_ok.json" > "$TMPD/par_adhoc.json"
assert_hold "HKG-6f: parity item with adhoc_ssh=true rejected" "parity_item_invalid" \
  web1_hostkey_grade_parity "$TMPD/par_adhoc.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

jq '.web1_items[0].verified_at = "2026-12-25T10:09:00Z"' "$TMPD/parity_ok.json" > "$TMPD/par_premerge.json"
assert_hold "HKG-6g: parity item verified before pin merge rejected" "parity_item_pre_merge" \
  web1_hostkey_grade_parity "$TMPD/par_premerge.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

# 5-axis web-2 -> web-1 anti-substitution tests
jq --arg fp "$W2_FP" '.web1_items[0].host_key_fp = $fp' "$TMPD/parity_ok.json" > "$TMPD/par_sub_fp.json"
assert_hold "HKG-6h: web-2 host_key_fp substituted in web-1 parity rejected" "web2_substitution_detected" \
  web1_hostkey_grade_parity "$TMPD/par_sub_fp.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

jq --arg b "$W2_BOOT_ID" '.web1_items[0].boot_id = $b' "$TMPD/parity_ok.json" > "$TMPD/par_sub_boot.json"
assert_hold "HKG-6i: web-2 boot_id substituted in web-1 parity rejected" "web2_substitution_detected" \
  web1_hostkey_grade_parity "$TMPD/par_sub_boot.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

jq '.web1_items[0].server_id = "181190882"' "$TMPD/parity_ok.json" > "$TMPD/par_sub_srv.json"
assert_hold "HKG-6j: web-2 server_id substituted in web-1 parity rejected" "web2_substitution_detected" \
  web1_hostkey_grade_parity "$TMPD/par_sub_srv.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

jq --arg inv "$W2_INV_SHA" '.web1_inventory_sha256 = $inv' "$TMPD/parity_ok.json" > "$TMPD/par_sub_inv.json"
assert_hold "HKG-6k: web-2 inventory_sha256 substituted for web-1 rejected" "web2_substitution_detected" \
  web1_hostkey_grade_parity "$TMPD/par_sub_inv.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

jq '.web1_serve_row_id = "serve-row-web2-001"' "$TMPD/parity_ok.json" > "$TMPD/par_sub_serve.json"
assert_hold "HKG-6l: web-2 serve_row_id substituted for web-1 rejected" "web2_substitution_detected" \
  web1_hostkey_grade_parity "$TMPD/par_sub_serve.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR"

echo "=== 7. Full 7-stage chronology grading & mutation controls ==="

jq -n \
  --arg att_at "2026-12-25T10:01:00Z" \
  --slurpfile nd "$TMPD/nondial_ok.json" \
  --slurpfile off "$TMPD/offhost_ok.json" \
  --slurpfile adm "$TMPD/admin_ips_ok.json" \
  --slurpfile pr "$TMPD/pin_pr_ok.json" \
  --slurpfile rel "$TMPD/release_runs_ok.json" \
  --slurpfile frz "$TMPD/freeze_ok.json" \
  --slurpfile par "$TMPD/parity_ok.json" \
  '{
    attestation_at: $att_at,
    nondial_nowriter: $nd[0],
    offhost_emission: $off[0],
    admin_ips_comparison: $adm[0],
    pin_pr: $pr[0],
    release_runs: $rel[0],
    freeze_revalidation: $frz[0],
    parity: $par[0]
  }' > "$TMPD/bundle_ok.json"

assert_pass "HKG-7a: full 7-stage post-R chronology emits ELIGIBLE_FOR_SERVE_GATE" "VERDICT=ELIGIBLE_FOR_SERVE_GATE" \
  web1_hostkey_grade_chronology "$TMPD/bundle_ok.json" "$TMPD/attestation_ok.json" "$PIN_OK" "$TMPD/web2_identity.json" "$INFRA_DIR"

# Invert timestamp ordering (admin_ips compared before offhost emitted)
jq '.admin_ips_comparison.compared_at = "2026-12-25T10:01:30Z"' "$TMPD/bundle_ok.json" > "$TMPD/bundle_inv_ts.json"
assert_hold "HKG-7b: inverted chronology timestamps (admin_ips < offhost) rejected" "chronology_order_violation" \
  web1_hostkey_grade_chronology "$TMPD/bundle_inv_ts.json" "$TMPD/attestation_ok.json" "$PIN_OK" "$TMPD/web2_identity.json" "$INFRA_DIR"

# Library-copy mutation controls (cmp -s verified)
sed 's/web2_substitution_detected/DISABLED_SUB_CHECK/g; s/if w1_fp == w2_fp or/if False and/g' "$GATE_LIB" > "$TMPD/mut_sub.sh"
CASES=$((CASES + 1))
if cmp -s "$GATE_LIB" "$TMPD/mut_sub.sh"; then
  fail "HKG-MUT1: substitution mutant did not alter gate library"
else
  mut_rc=0
  mut_out=$(bash -c 'set -euo pipefail; source "$1"; web1_hostkey_grade_parity "$2" "$3" "$4" "$5" "$6" "$7" "$8"' _ \
    "$TMPD/mut_sub.sh" "$TMPD/par_sub_inv.json" "$TMPD/attestation_ok.json" "$TMPD/web2_identity.json" "$W1_FP" "$PIN_MERGE_SHA" "2026-12-25T10:10:00Z" "$INFRA_DIR" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 0 || "$mut_out" != *"web2_substitution_detected"* ]]; then
    pass "HKG-MUT1: cmp-verified mutant neutering web-2 anti-substitution changes oracle verdict"
  else
    fail "HKG-MUT1: substitution mutant unexpectedly kept exact failure (rc=$mut_rc out='$mut_out')"
  fi
fi

sed 's/WHKG_EXPECTED_WEB1_PROVISIONERS=28/WHKG_EXPECTED_WEB1_PROVISIONERS=27/' "$GATE_LIB" > "$TMPD/mut_cnt.sh"
CASES=$((CASES + 1))
if cmp -s "$GATE_LIB" "$TMPD/mut_cnt.sh"; then
  fail "HKG-MUT2: count mutant did not alter gate library"
else
  mut_rc=0
  mut_out=$(bash -c 'set -euo pipefail; source "$1"; web1_hostkey_derive_provisioner_census "$2"' _ \
    "$TMPD/mut_cnt.sh" "$INFRA_DIR" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -ne 0 && "$mut_out" == *"provisioner_census_count_mismatch"* ]]; then
    pass "HKG-MUT2: cmp-verified mutant flipping expected web-1 count to 27 caught on live HCL census"
  else
    fail "HKG-MUT2: count mutant was not caught (rc=$mut_rc out='$mut_out')"
  fi
fi

# Verify xtrace refusal (rc 78) on direct library function call
CASES=$((CASES + 1))
xt_rc=0
bash -c 'set -x; source "$1"; web1_hostkey_verify_nondial_nowriter "$2"' _ "$GATE_LIB" "$TMPD/nondial_ok.json" >/dev/null 2>&1 || xt_rc=$?
if [[ "$xt_rc" -eq 78 ]]; then
  pass "HKG-7c: xtrace refusal exits 78 inside web1-hostkey-gate.sh"
else
  fail "HKG-7c: expected xtrace exit 78, got rc=$xt_rc"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="
if (( FAIL > 0 )); then
  exit 1
fi
