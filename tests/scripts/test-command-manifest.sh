#!/usr/bin/env bash
# Tests for scripts/lib/command-manifest.py (RFC 8785 JCS, soleur.command_manifest.v1,
# soleur.identity_attestation.v1, per-command semantic allowlist, Ref #14081).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CM_PY="$REPO_ROOT/scripts/lib/command-manifest.py"
VECTORS="$SCRIPT_DIR/fixtures/command-manifest-vectors.json"

# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (#7652).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir %s resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193)
_st_p=$PASS; _st_f=$FAIL
pass "self-test pass" >/dev/null
fail "self-test fail" >/dev/null
if [[ $((PASS - _st_p)) -ne 1 || $((FAIL - _st_f)) -ne 1 ]]; then
  printf 'test-command-manifest: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_cm_floor() {
  local rc="${_cm_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=57
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-command-manifest: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_cm_rc=$?; _cm_floor' EXIT

# Pick an independent ECMAScript runtime (node or bun) for cross-implementation JCS parity.
JS_RT=""
if command -v node >/dev/null 2>&1; then
  JS_RT="node"
elif command -v bun >/dev/null 2>&1; then
  JS_RT="bun"
else
  printf 'test-command-manifest: FAIL (neither node nor bun found for cross-implementation JCS oracle)\n' >&2
  exit 1
fi

echo "=== 1. RFC 8785 (JCS) valid vectors + cross-implementation $JS_RT parity ==="

valid_count=$(jq '.jcs_valid_vectors | length' "$VECTORS")
if [[ "$valid_count" -ge 8 ]]; then
  pass "VEC-0: vector fixture carries $valid_count valid vectors (>= 8)"
else
  fail "VEC-0: expected >= 8 valid vectors, got $valid_count"
fi

# Independent ECMAScript RFC 8785 canonicalizer using native JSON.stringify and UTF-16 code-unit sort.
cat > "$TMPD/jcs_oracle.mjs" <<'EOF'
import { readFileSync } from "fs";
const raw = readFileSync(process.argv[2], "utf8");
const parsed = JSON.parse(raw);
function jcs(v) {
  if (v === null || typeof v !== "object") return JSON.stringify(v);
  if (Array.isArray(v)) return "[" + v.map(jcs).join(",") + "]";
  const keys = Object.keys(v).sort();
  return "{" + keys.map((k) => JSON.stringify(k) + ":" + jcs(v[k])).join(",") + "}";
}
process.stdout.write(jcs(parsed));
EOF

for ((i = 0; i < valid_count; i++)); do
  vid=$(jq -r ".jcs_valid_vectors[$i].id" "$VECTORS")
  jq -r ".jcs_valid_vectors[$i].raw" "$VECTORS" > "$TMPD/in_${i}.json"
  jq -j ".jcs_valid_vectors[$i].expected" "$VECTORS" > "$TMPD/exp_${i}.bin"

  py_rc=0
  python3 -I "$CM_PY" canonicalize "$TMPD/in_${i}.json" > "$TMPD/py_${i}.bin" 2>"$TMPD/py_${i}.err" || py_rc=$?
  js_rc=0
  "$JS_RT" "$TMPD/jcs_oracle.mjs" "$TMPD/in_${i}.json" > "$TMPD/js_${i}.bin" 2>"$TMPD/js_${i}.err" || js_rc=$?

  if [[ "$py_rc" -eq 0 && "$js_rc" -eq 0 ]] && cmp -s "$TMPD/py_${i}.bin" "$TMPD/exp_${i}.bin" && cmp -s "$TMPD/py_${i}.bin" "$TMPD/js_${i}.bin"; then
    pass "JCS-VALID[$vid]: Python == $JS_RT oracle == expected bytes"
  else
    fail "JCS-VALID[$vid]: mismatch (py_rc=$py_rc js_rc=$js_rc py='$(cat "$TMPD/py_${i}.bin" 2>/dev/null || true)' js='$(cat "$TMPD/js_${i}.bin" 2>/dev/null || true)' exp='$(cat "$TMPD/exp_${i}.bin")' err='$(cat "$TMPD/py_${i}.err" 2>/dev/null || true)')"
  fi
done

echo "=== 2. RFC 8785 / I-JSON strict pre-parse rejections ==="

inv_count=$(jq '.jcs_invalid_vectors | length' "$VECTORS")
for ((i = 0; i < inv_count; i++)); do
  iid=$(jq -r ".jcs_invalid_vectors[$i].id" "$VECTORS")
  hex=$(jq -r ".jcs_invalid_vectors[$i].raw_hex" "$VECTORS")
  want=$(jq -r ".jcs_invalid_vectors[$i].want_reason" "$VECTORS")
  python3 -I -c 'import sys; open(sys.argv[1], "wb").write(bytes.fromhex(sys.argv[2]))' "$TMPD/inv_${i}.bin" "$hex"

  rc=0
  out=$(python3 -I "$CM_PY" canonicalize "$TMPD/inv_${i}.bin" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"$want"* ]]; then
    pass "JCS-INV[$iid]: rejected with '$want'"
  else
    fail "JCS-INV[$iid]: expected rc!=0 + '$want', got rc=$rc out='$out'"
  fi
done

echo "=== 3. soleur.command_manifest.v1 schema, digest, and semantic allowlist ==="

PLAN_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
PLAN_SHA_ALT="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
COMMIT_SHA="4e09dd722d3d7679e902dd8a3faa91a9ceb3b159"
WF_SHA="cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
BUNDLE_SHA="dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
IMG_DIGEST="sha256:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
NOW_FRESH="2026-12-23T14:30:00Z"
NOW_STALE="2026-12-23T16:00:01Z"

cat > "$TMPD/manifest_deploy.json" <<EOF
{
  "schema_version": "soleur.command_manifest.v1",
  "phase": "MGMT_DEPLOY",
  "command_index": 2,
  "command": {
    "kind": "terraform_saved_plan_apply",
    "workflow": ".github/workflows/web1-mgmt-failover.yml",
    "ref": "refs/heads/main",
    "commit_sha": "$COMMIT_SHA",
    "inputs": {
      "route": "deploy",
      "target_service": "https://10.0.1.11:9443",
      "ca_pool": "/etc/soleur/webhook-tls-ca.pem",
      "no_tls_verify": false
    },
    "targets": ["cloudflare_zero_trust_tunnel_cloudflared_config.web"],
    "saved_plan_sha256": "$PLAN_SHA",
    "secret_refs": ["DOPPLER_TOKEN_INFRA_PRIVILEGED", "DOPPLER_TOKEN"]
  },
  "identity": {
    "identity_phase": "existing",
    "old_server_id": "123931471",
    "new_server_id": null,
    "computed_server_ref": null,
    "config_sha": "$COMMIT_SHA",
    "workflow_sha256": "$WF_SHA",
    "rendered_template_sha256": null,
    "app_image_digest": "$IMG_DIGEST",
    "hetzner_image_id": null,
    "provider_pins": {"hcloud": "1.63.0", "cloudflare": "4.52.0"}
  },
  "evidence_bundle": {
    "bundle_id": "mgmt-deploy-20261223-01",
    "bundle_sha256": "$BUNDLE_SHA",
    "collected_at": "2026-12-23T14:00:00Z",
    "valid_until": "2026-12-23T16:00:00Z"
  },
  "parent_run_id": "51338686602",
  "prior_run_id": null,
  "prior_attestation_sha256": null
}
EOF

# Digest computation + key-order permutation invariance
d1=$(python3 -I "$CM_PY" digest "$TMPD/manifest_deploy.json")
jq '{prior_attestation_sha256, prior_run_id, parent_run_id, evidence_bundle, identity, command, command_index, phase, schema_version}' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_deploy_reordered.json"
d2=$(python3 -I "$CM_PY" digest "$TMPD/manifest_deploy_reordered.json")
if [[ "$d1" =~ ^[0-9a-f]{64}$ && "$d1" == "$d2" ]]; then
  pass "CM-1a: MGMT_DEPLOY digest is 64-hex and invariant under key-order permutation"
else
  fail "CM-1a: digest mismatch or invalid (d1='$d1' d2='$d2')"
fi

# Full grade passes with exact digest, phase, fresh clock, and graded==applied plan bytes
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_deploy.json" \
  --expected-sha256 "$d1" --phase MGMT_DEPLOY \
  --graded-plan-sha256 "$PLAN_SHA" --applied-plan-sha256 "$PLAN_SHA" \
  --now "$NOW_FRESH" 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"PASS"* ]]; then
  pass "CM-1b: MGMT_DEPLOY full grade passes on canonical 10.0.1.11:9443"
else
  fail "CM-1b: expected PASS, got rc=$rc out='$out'"
fi

# Valid MGMT_SSH and MGMT_FALLBACK manifests
jq '.phase = "MGMT_SSH" | .command_index = 1 | .command.inputs = {"route":"ssh","target_service":"ssh://10.0.1.70:22"}' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_ssh.json"
d_ssh=$(python3 -I "$CM_PY" digest "$TMPD/manifest_ssh.json")
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_ssh.json" --expected-sha256 "$d_ssh" --phase MGMT_SSH --now "$NOW_FRESH" 2>&1) || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "CM-1c: MGMT_SSH full grade passes on ssh://10.0.1.70:22"; else fail "CM-1c: rc=$rc out='$out'"; fi

jq '.phase = "MGMT_FALLBACK" | .command_index = 3 | .command.targets = ["cloudflare_record.app"] | .command.inputs = {"route":"fallback","proxied":true,"record_type":"A","target_host":"web-2","target_ipv4":"198.51.100.22"}' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_fallback.json"
d_fb=$(python3 -I "$CM_PY" digest "$TMPD/manifest_fallback.json")
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_fallback.json" --expected-sha256 "$d_fb" --phase MGMT_FALLBACK --now "$NOW_FRESH" 2>&1) || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "CM-1d (must-PASS non-canonical): MGMT_FALLBACK passes with RFC 5737 test IPv4"; else fail "CM-1d: rc=$rc out='$out'"; fi

# Pre-create null semantics (phase R)
jq '.phase = "R" | .command_index = 10 | .command.workflow = ".github/workflows/web1-host-replace.yml" | .command.targets = ["hcloud_server.web[\"web-1\"]"] | .command.inputs = {"phase":"R"} | .identity.identity_phase = "pre_create" | .identity.new_server_id = null | .identity.computed_server_ref = "hcloud_server.web[\"web-1\"].id"' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_r_pre.json"
rc=0
out=$(python3 -I "$CM_PY" validate-manifest "$TMPD/manifest_r_pre.json" 2>&1) || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "CM-2a: pre_create manifest with new_server_id=null and computed_server_ref passes"; else fail "CM-2a: rc=$rc out='$out'"; fi

assert_cm_reject() {
  local label="$1" want="$2"
  shift 2
  local rc=0 out=""
  out=$(python3 -I "$CM_PY" "$@" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"$want"* ]]; then
    pass "$label"
  else
    fail "$label (want rc!=0 + '$want', got rc=$rc out='$out')"
  fi
}

# Schema / nullable / type rejections
jq 'del(.identity.new_server_id)' "$TMPD/manifest_r_pre.json" > "$TMPD/m_absent_null.json"
assert_cm_reject "CM-2b: absent required nullable new_server_id rejected" "missing_field" validate-manifest "$TMPD/m_absent_null.json"

jq '.identity.new_server_id = "999999"' "$TMPD/manifest_r_pre.json" > "$TMPD/m_pre_nonnull.json"
assert_cm_reject "CM-2c: non-null new_server_id in pre_create rejected" "pre_create_requires_null_new_server_id" validate-manifest "$TMPD/m_pre_nonnull.json"

jq '.identity.identity_phase = "post_create" | .identity.new_server_id = null' "$TMPD/manifest_r_pre.json" > "$TMPD/m_post_null.json"
assert_cm_reject "CM-2d: null new_server_id in post_create rejected" "post_create_requires_new_server_id" validate-manifest "$TMPD/m_post_null.json"

jq '.extra_unknown = 1' "$TMPD/manifest_deploy.json" > "$TMPD/m_unknown.json"
assert_cm_reject "CM-2e: unknown top-level field rejected" "unknown_field" validate-manifest "$TMPD/m_unknown.json"

sed 's/"command_index": 2/"command_index": 2.0/' "$TMPD/manifest_deploy.json" > "$TMPD/m_float_idx.json"
assert_cm_reject "CM-2f: float command_index rejected" "must_be_safe_int" validate-manifest "$TMPD/m_float_idx.json"

jq '.command.secret_refs = ["DOPPLER_TOKEN=dp.st.secret"]' "$TMPD/manifest_deploy.json" > "$TMPD/m_secret_val.json"
assert_cm_reject "CM-2g: secret value in secret_refs rejected" "invalid_secret_ref" validate-manifest "$TMPD/m_secret_val.json"

jq '.phase = "BOGUS_PHASE"' "$TMPD/manifest_deploy.json" > "$TMPD/m_bad_phase.json"
assert_cm_reject "CM-2h: unknown phase rejected" "invalid_phase" validate-manifest "$TMPD/m_bad_phase.json"

# Semantic allowlist rejections EVEN WITH VALID RECOMPUTED DIGEST
jq '.command.inputs.target_service = "https://10.0.1.20:9443"' "$TMPD/manifest_deploy.json" > "$TMPD/m_gitdata_ip.json"
d_gd=$(python3 -I "$CM_PY" digest "$TMPD/m_gitdata_ip.json")
assert_cm_reject "CM-3a: valid digest with MGMT_DEPLOY 10.0.1.20 (git-data wrong host) rejected" "semantic_allowlist" \
  grade "$TMPD/m_gitdata_ip.json" --expected-sha256 "$d_gd" --phase MGMT_DEPLOY --now "$NOW_FRESH"

jq '.command.inputs.target_service = "https://10.0.1.10:9443"' "$TMPD/manifest_deploy.json" > "$TMPD/m_web1_ip.json"
d_w1=$(python3 -I "$CM_PY" digest "$TMPD/m_web1_ip.json")
assert_cm_reject "CM-3b: valid digest with MGMT_DEPLOY 10.0.1.10 (web-1) rejected" "semantic_allowlist" \
  grade "$TMPD/m_web1_ip.json" --expected-sha256 "$d_w1" --phase MGMT_DEPLOY --now "$NOW_FRESH"

jq '.command.inputs.no_tls_verify = true' "$TMPD/manifest_deploy.json" > "$TMPD/m_notls.json"
d_nt=$(python3 -I "$CM_PY" digest "$TMPD/m_notls.json")
assert_cm_reject "CM-3c: valid digest with MGMT_DEPLOY no_tls_verify=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_notls.json" --expected-sha256 "$d_nt" --phase MGMT_DEPLOY --now "$NOW_FRESH"

jq '.command.kind = "ssh_exec" | .command.inputs.argv = ["ssh", "root@10.0.1.10"]' "$TMPD/manifest_deploy.json" > "$TMPD/m_direct_argv.json"
assert_cm_reject "CM-3d: direct guest/vendor argv kind rejected" "invalid_command_kind" \
  grade "$TMPD/m_direct_argv.json" --phase MGMT_DEPLOY --now "$NOW_FRESH"

jq '.command.inputs.argv = ["hcloud", "server", "delete"]' "$TMPD/manifest_deploy.json" > "$TMPD/m_argv_key.json"
assert_cm_reject "CM-3e: forbidden argv key in inputs rejected" "forbidden_input_key" \
  grade "$TMPD/m_argv_key.json" --phase MGMT_DEPLOY --now "$NOW_FRESH"

jq '.command.targets += ["hcloud_server.web[\"web-1\"]"]' "$TMPD/manifest_ssh.json" > "$TMPD/m_ssh_extra.json"
d_se=$(python3 -I "$CM_PY" digest "$TMPD/m_ssh_extra.json")
assert_cm_reject "CM-3f: valid digest with extra target on MGMT_SSH rejected" "semantic_allowlist" \
  grade "$TMPD/m_ssh_extra.json" --expected-sha256 "$d_se" --phase MGMT_SSH --now "$NOW_FRESH"

jq '.command.inputs.proxied = false' "$TMPD/manifest_fallback.json" > "$TMPD/m_fb_unproxied.json"
d_fu=$(python3 -I "$CM_PY" digest "$TMPD/m_fb_unproxied.json")
assert_cm_reject "CM-3g: valid digest with unproxied MGMT_FALLBACK rejected" "semantic_allowlist" \
  grade "$TMPD/m_fb_unproxied.json" --expected-sha256 "$d_fu" --phase MGMT_FALLBACK --now "$NOW_FRESH"

jq '.command.ref = "refs/heads/feat-rogue"' "$TMPD/manifest_deploy.json" > "$TMPD/m_bad_ref.json"
assert_cm_reject "CM-3h: non-main ref rejected" "invalid_ref" \
  validate-manifest "$TMPD/m_bad_ref.json"

assert_cm_reject "CM-3i: stale evidence bundle rejected" "evidence_bundle_expired" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY --now "$NOW_STALE"

assert_cm_reject "CM-3j: digest mismatch rejected" "digest_mismatch" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$PLAN_SHA_ALT" --phase MGMT_DEPLOY --now "$NOW_FRESH"

assert_cm_reject "CM-3k: post-grade plan-byte substitution (graded != applied) rejected" "plan_hash_mismatch" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY \
  --graded-plan-sha256 "$PLAN_SHA" --applied-plan-sha256 "$PLAN_SHA_ALT" --now "$NOW_FRESH"

# Fresh-plan dispatch mode (saved_plan_sha256: null) enforces graded == applied without pre-plan deadlock
jq '.command.saved_plan_sha256 = null' "$TMPD/manifest_deploy.json" > "$TMPD/m_fresh_plan.json"
d_fp=$(python3 -I "$CM_PY" digest "$TMPD/m_fresh_plan.json")
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/m_fresh_plan.json" --expected-sha256 "$d_fp" --phase MGMT_DEPLOY \
  --commit-sha "$COMMIT_SHA" --workflow-sha256 "$WF_SHA" \
  --graded-plan-sha256 "$PLAN_SHA_ALT" --applied-plan-sha256 "$PLAN_SHA_ALT" --now "$NOW_FRESH" 2>&1) || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "CM-3l: fresh-plan dispatch (saved_plan_sha256=null) passes when graded==applied and commit/workflow pins match"; else fail "CM-3l: rc=$rc out='$out'"; fi

assert_cm_reject "CM-3m: fresh-plan dispatch rejects graded != applied" "plan_hash_mismatch" \
  grade "$TMPD/m_fresh_plan.json" --expected-sha256 "$d_fp" --phase MGMT_DEPLOY \
  --graded-plan-sha256 "$PLAN_SHA" --applied-plan-sha256 "$PLAN_SHA_ALT" --now "$NOW_FRESH"

assert_cm_reject "CM-3n: runtime commit_sha mismatch rejected" "commit_sha_mismatch" \
  grade "$TMPD/m_fresh_plan.json" --expected-sha256 "$d_fp" --phase MGMT_DEPLOY \
  --commit-sha "0000000000000000000000000000000000000000" --now "$NOW_FRESH"

assert_cm_reject "CM-3o: runtime workflow_sha256 mismatch rejected" "workflow_sha256_mismatch" \
  grade "$TMPD/m_fresh_plan.json" --expected-sha256 "$d_fp" --phase MGMT_DEPLOY \
  --workflow-sha256 "$PLAN_SHA_ALT" --now "$NOW_FRESH"

# Fail-closed semantic allowlist on non-MGMT phases in CANONICAL_PHASES
d_r=$(python3 -I "$CM_PY" digest "$TMPD/manifest_r_pre.json")
assert_cm_reject "CM-3p: unconfigured phase R fails closed in grade semantic allowlist" "semantic_allowlist" \
  grade "$TMPD/manifest_r_pre.json" --expected-sha256 "$d_r" --phase R --now "$NOW_FRESH"

# Recursive forbidden input check inside nested object
jq '.command.inputs.nested = {"argv": ["ssh", "root@10.0.1.10"]}' "$TMPD/manifest_deploy.json" > "$TMPD/m_nested_argv.json"
assert_cm_reject "CM-3q: nested forbidden argv key rejected recursively" "forbidden_input_key" \
  validate-manifest "$TMPD/m_nested_argv.json"

echo "=== 4. soleur.identity_attestation.v1 read-only schema ==="

cat > "$TMPD/attestation.json" <<EOF
{
  "schema_version": "soleur.identity_attestation.v1",
  "read_only": true,
  "authorizes_mutation": false,
  "new_server_id": "199999999",
  "new_hetzner_image_id": "161547269",
  "old_hetzner_image_id": "161547269",
  "config_merge_sha": "$COMMIT_SHA",
  "source_template_sha256": "$WF_SHA",
  "rendered_template_sha256": "$BUNDLE_SHA",
  "app_image_digest": "$IMG_DIGEST",
  "terraform_version": "1.10.5",
  "provider_pins": {"hcloud": "1.63.0"},
  "primary_render": {
    "volume_id": "106443278",
    "luks_profile": "primary",
    "mapper_path": "/dev/mapper/workspaces",
    "no_format": true
  },
  "volume_id": "106443278",
  "attachment_state": "attached",
  "retained_root_disk": {
    "id": "disk-old-123931471",
    "state": "retained",
    "size_gb": 80,
    "image": "ubuntu-24.04",
    "attachment": "detached",
    "purpose": "legal-reviewed-cleanup",
    "disposition": "pending-separate-vehicle"
  },
  "primary_ip": {
    "id": "900001",
    "address": "198.51.100.10",
    "attachment": "199999999"
  },
  "apply_epoch": 1766500000,
  "host_name": "soleur-web-1",
  "boot_id": "11111111-2222-4333-8444-555555555555",
  "parent_manifest_sha256": "$d1",
  "run_id": "51338686603"
}
EOF

rc=0
out=$(python3 -I "$CM_PY" validate-attestation "$TMPD/attestation.json" 2>&1) || rc=$?
if [[ "$rc" -eq 0 ]]; then pass "ATT-1a: valid read-only soleur.identity_attestation.v1 passes"; else fail "ATT-1a: rc=$rc out='$out'"; fi

jq '.authorizes_mutation = true' "$TMPD/attestation.json" > "$TMPD/att_mut.json"
assert_cm_reject "ATT-1b: authorizes_mutation=true rejected" "attestation_must_be_readonly" validate-attestation "$TMPD/att_mut.json"

assert_cm_reject "ATT-1c: identity attestation rejected as mutation manifest" "invalid_schema_version" validate-manifest "$TMPD/attestation.json"

jq '.primary_render.no_format = false' "$TMPD/attestation.json" > "$TMPD/att_fmt.json"
assert_cm_reject "ATT-1d: primary_render.no_format=false rejected" "no_format_required" validate-attestation "$TMPD/att_fmt.json"

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
if (( FAIL > 0 )); then
  exit 1
fi
