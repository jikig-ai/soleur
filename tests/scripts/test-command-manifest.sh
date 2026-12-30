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
  MIN_CASES=185
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-command-manifest: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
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
CASES=$((CASES + 1))
if [[ "$valid_count" -ge 8 ]]; then
  pass "VEC-0: vector fixture carries $valid_count valid vectors (>= 8)"
else
  fail "VEC-0: expected >= 8 valid vectors, got $valid_count"
fi

# Independent ECMAScript RFC 8785 canonicalizer using native JSON.stringify and UTF-16 code-unit sort.
cat > "$TMPD/jcs_oracle.mjs" <<'EOF'
import { readFileSync } from "node:fs";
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

  CASES=$((CASES + 1))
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
  CASES=$((CASES + 1))
  if [[ "$rc" -ne 0 && "$out" == *"$want"* ]]; then
    pass "JCS-INV[$iid]: rejected with '$want'"
  else
    fail "JCS-INV[$iid]: expected rc!=0 + '$want', got rc=$rc out='$out'"
  fi
done

echo "=== 3. soleur.command_manifest.v1 schema, digest, and semantic allowlist ==="

PLAN_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
PLAN_SHA_ALT="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
COMMIT_SHA="1111111111111111111111111111111111111111"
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
    "old_server_id": "100000001",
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
  "parent_run_id": "50000000001",
  "prior_run_id": null,
  "prior_attestation_sha256": null
}
EOF

# Digest computation + key-order permutation invariance
d1=$(python3 -I "$CM_PY" digest "$TMPD/manifest_deploy.json")
jq '{prior_attestation_sha256, prior_run_id, parent_run_id, evidence_bundle, identity, command, command_index, phase, schema_version}' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_deploy_reordered.json"
d2=$(python3 -I "$CM_PY" digest "$TMPD/manifest_deploy_reordered.json")
CASES=$((CASES + 1))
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
CASES=$((CASES + 1))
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
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 ]]; then pass "CM-1c: MGMT_SSH full grade passes on ssh://10.0.1.70:22"; else fail "CM-1c: rc=$rc out='$out'"; fi

jq '.phase = "MGMT_FALLBACK" | .command_index = 3 | .command.targets = ["cloudflare_record.app"] | .command.inputs = {"route":"fallback","proxied":true,"record_type":"A","target_host":"web-2","target_ipv4":"198.51.100.22"}' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_fallback.json"
d_fb=$(python3 -I "$CM_PY" digest "$TMPD/manifest_fallback.json")
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_fallback.json" --expected-sha256 "$d_fb" --phase MGMT_FALLBACK --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 ]]; then pass "CM-1d (must-PASS non-canonical): MGMT_FALLBACK passes with RFC 5737 test IPv4"; else fail "CM-1d: rc=$rc out='$out'"; fi

# Pre-create null semantics (phase R)
jq '.phase = "R" | .command_index = 10 | .command.workflow = ".github/workflows/web1-host-replace.yml" | .command.targets = ["hcloud_server.web[\"web-1\"]"] | .command.inputs = {"phase":"R"} | .identity.identity_phase = "pre_create" | .identity.new_server_id = null | .identity.computed_server_ref = "hcloud_server.web[\"web-1\"].id"' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_r_pre.json"
rc=0
out=$(python3 -I "$CM_PY" validate-manifest "$TMPD/manifest_r_pre.json" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 ]]; then pass "CM-2a: pre_create manifest with new_server_id=null and computed_server_ref passes"; else fail "CM-2a: rc=$rc out='$out'"; fi

assert_cm_reject() {
  local label="$1" want="$2"
  shift 2
  CASES=$((CASES + 1))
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

jq '.command.inputs.target_service = "https://10.0.1.12:9443"' "$TMPD/manifest_deploy.json" > "$TMPD/m_peer_ip.json"
d_w1=$(python3 -I "$CM_PY" digest "$TMPD/m_peer_ip.json")
assert_cm_reject "CM-3b: valid digest with MGMT_DEPLOY non-web-2 peer IP 10.0.1.12 rejected" "semantic_allowlist" \
  grade "$TMPD/m_peer_ip.json" --expected-sha256 "$d_w1" --phase MGMT_DEPLOY --now "$NOW_FRESH"

jq '.command.inputs.no_tls_verify = true' "$TMPD/manifest_deploy.json" > "$TMPD/m_notls.json"
d_nt=$(python3 -I "$CM_PY" digest "$TMPD/m_notls.json")
assert_cm_reject "CM-3c: valid digest with MGMT_DEPLOY no_tls_verify=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_notls.json" --expected-sha256 "$d_nt" --phase MGMT_DEPLOY --now "$NOW_FRESH"

jq '.command.kind = "ssh_exec" | .command.inputs.argv = ["ssh", "root@10.0.1.12"]' "$TMPD/manifest_deploy.json" > "$TMPD/m_direct_argv.json"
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
CASES=$((CASES + 1))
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
jq '.command.inputs.nested = {"argv": ["ssh", "root@10.0.1.12"]}' "$TMPD/manifest_deploy.json" > "$TMPD/m_nested_argv.json"
assert_cm_reject "CM-3q: nested forbidden argv key rejected recursively" "forbidden_input_key" \
  validate-manifest "$TMPD/m_nested_argv.json"

# Trailing newline smuggling in regex-validated fields (\A...\Z + fullmatch)
jq '.command.commit_sha = "1111111111111111111111111111111111111111\n"' "$TMPD/manifest_deploy.json" > "$TMPD/m_trail_nl.json"
assert_cm_reject "CM-3r: trailing newline in commit_sha rejected" "invalid_commit_sha" \
  validate-manifest "$TMPD/m_trail_nl.json"

# Invalid calendar date caught cleanly as ManifestError (not unhandled ValueError)
jq '.evidence_bundle.collected_at = "2026-02-30T00:00:00Z"' "$TMPD/manifest_deploy.json" > "$TMPD/m_bad_date.json"
assert_cm_reject "CM-3s: invalid calendar date 2026-02-30 rejected cleanly" "invalid_timestamp" \
  validate-manifest "$TMPD/m_bad_date.json"

# Forbidden direct-argv string value in allowed input field
jq '.command.inputs.route = "ssh root@10.0.1.12"' "$TMPD/manifest_deploy.json" > "$TMPD/m_direct_val.json"
assert_cm_reject "CM-3t: direct guest argv token in input value rejected" "forbidden_direct_argv" \
  validate-manifest "$TMPD/m_direct_val.json"

# graded == applied != saved_plan_sha256 rejected
assert_cm_reject "CM-3u: graded==applied != manifest saved_plan_sha256 rejected" "plan_hash_mismatch" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY \
  --graded-plan-sha256 "$PLAN_SHA_ALT" --applied-plan-sha256 "$PLAN_SHA_ALT" --now "$NOW_FRESH"

# Single plan-hash flag without its pair rejected
assert_cm_reject "CM-3v: single --graded-plan-sha256 without --applied-plan-sha256 rejected" "plan_hash_mismatch" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY \
  --graded-plan-sha256 "$PLAN_SHA" --now "$NOW_FRESH"

# Requested --phase mismatch
assert_cm_reject "CM-3w: --phase mismatch rejected" "phase_mismatch" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_SSH --now "$NOW_FRESH"

# Evidence TTL bounds (>24h, valid_until <= collected_at, collected_at > now + 5m)
jq '.evidence_bundle.valid_until = "2026-12-25T14:00:01Z"' "$TMPD/manifest_deploy.json" > "$TMPD/m_ttl_over.json"
assert_cm_reject "CM-3x: evidence_bundle TTL > 24h rejected" "invalid_validity_bound" \
  validate-manifest "$TMPD/m_ttl_over.json"

jq '.evidence_bundle.valid_until = "2026-12-23T14:00:00Z"' "$TMPD/manifest_deploy.json" > "$TMPD/m_ttl_eq.json"
assert_cm_reject "CM-3y: evidence_bundle valid_until <= collected_at rejected" "invalid_validity_bound" \
  validate-manifest "$TMPD/m_ttl_eq.json"

assert_cm_reject "CM-3z: future collected_at beyond 5m skew rejected" "evidence_bundle_future" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY --now "2026-12-23T13:50:00Z"

# identity_phase cross-field checks (existing & post_create)
jq '.identity.old_server_id = null' "$TMPD/manifest_deploy.json" > "$TMPD/m_exist_no_old.json"
assert_cm_reject "CM-4a: existing phase with null old_server_id rejected" "existing_requires_old_server_id" \
  validate-manifest "$TMPD/m_exist_no_old.json"

jq '.identity.new_server_id = "200000002"' "$TMPD/manifest_deploy.json" > "$TMPD/m_exist_new.json"
assert_cm_reject "CM-4b: existing phase with non-null new_server_id rejected" "existing_requires_null_new_server_id" \
  validate-manifest "$TMPD/m_exist_new.json"

jq '.identity.identity_phase = "post_create" | .identity.new_server_id = "100000001"' "$TMPD/manifest_r_pre.json" > "$TMPD/m_post_same.json"
assert_cm_reject "CM-4c: post_create with new_server_id == old_server_id rejected" "post_create_requires_distinct_server_id" \
  validate-manifest "$TMPD/m_post_same.json"

# MGMT_FALLBACK private/loopback target_ipv4 rejected + --eligibility-file cryptographic binding
jq '.command.inputs.target_ipv4 = "10.0.1.11"' "$TMPD/manifest_fallback.json" > "$TMPD/m_fb_priv.json"
d_fbp=$(python3 -I "$CM_PY" digest "$TMPD/m_fb_priv.json")
assert_cm_reject "CM-4d: MGMT_FALLBACK private RFC1918 target_ipv4 10.0.1.11 rejected" "semantic_allowlist" \
  grade "$TMPD/m_fb_priv.json" --expected-sha256 "$d_fbp" --phase MGMT_FALLBACK --now "$NOW_FRESH"

printf '{"holder_health_verdict":"PASS","lease_generation":"gen-1"}\n' > "$TMPD/elig_sample.json"
elig_sha=$(python3 -I "$CM_PY" canonicalize "$TMPD/elig_sample.json" | sha256sum | awk '{print $1}')
jq --arg esha "$elig_sha" '.evidence_bundle.bundle_sha256 = $esha' "$TMPD/manifest_fallback.json" > "$TMPD/m_fb_bound.json"
d_fbb=$(python3 -I "$CM_PY" digest "$TMPD/m_fb_bound.json")
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/m_fb_bound.json" --expected-sha256 "$d_fbb" --phase MGMT_FALLBACK \
  --eligibility-file "$TMPD/elig_sample.json" --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 ]]; then pass "CM-4e: --eligibility-file matches evidence_bundle.bundle_sha256"; else fail "CM-4e: rc=$rc out='$out'"; fi

printf '{"holder_health_verdict":"PASS","lease_generation":"gen-tampered"}\n' > "$TMPD/elig_tampered.json"
assert_cm_reject "CM-4f: tampered --eligibility-file rejected against bundle_sha256" "eligibility_hash_mismatch" \
  grade "$TMPD/m_fb_bound.json" --expected-sha256 "$d_fbb" --phase MGMT_FALLBACK \
  --eligibility-file "$TMPD/elig_tampered.json" --now "$NOW_FRESH"

# readback_verify kind allowed cleanly for MGMT_* with empty targets and saved_plan_sha256=null
jq '.command.kind = "readback_verify" | .command.targets = [] | .command.saved_plan_sha256 = null | .command.inputs = {"route":"deploy"}' \
  "$TMPD/manifest_deploy.json" > "$TMPD/m_rb_ok.json"
d_rbo=$(python3 -I "$CM_PY" digest "$TMPD/m_rb_ok.json")
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/m_rb_ok.json" --expected-sha256 "$d_rbo" --phase MGMT_DEPLOY --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 ]]; then pass "CM-4g: readback_verify kind passes for MGMT_DEPLOY with empty targets and null saved_plan_sha256"; else fail "CM-4g: rc=$rc out='$out'"; fi

jq '.command.inputs = {"route":"ssh"}' "$TMPD/m_rb_ok.json" > "$TMPD/m_rb_wrong_route.json"
d_rbw=$(python3 -I "$CM_PY" digest "$TMPD/m_rb_wrong_route.json")
assert_cm_reject "CM-4h: readback_verify with mismatched route rejected" "semantic_allowlist" \
  grade "$TMPD/m_rb_wrong_route.json" --expected-sha256 "$d_rbw" --phase MGMT_DEPLOY --now "$NOW_FRESH"

# P1 regression: readback_verify must NEVER pass apply-kind pin or plan-hash binding
assert_cm_reject "CM-4i: readback_verify rejected when --expected-kind terraform_saved_plan_apply" "command_kind_mismatch" \
  grade "$TMPD/m_rb_ok.json" --expected-sha256 "$d_rbo" --phase MGMT_DEPLOY \
  --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

assert_cm_reject "CM-4j: readback_verify rejected when plan hashes are supplied" "command_kind_mismatch" \
  grade "$TMPD/m_rb_ok.json" --expected-sha256 "$d_rbo" --phase MGMT_DEPLOY \
  --graded-plan-sha256 "$PLAN_SHA" --applied-plan-sha256 "$PLAN_SHA" --now "$NOW_FRESH"

# Multicast IPv4 rejected + deeply nested JSON handled cleanly (no raw RecursionError traceback)
jq '.command.inputs.target_ipv4 = "224.0.0.1"' "$TMPD/manifest_fallback.json" > "$TMPD/m_fb_mcast.json"
d_fbm=$(python3 -I "$CM_PY" digest "$TMPD/m_fb_mcast.json")
assert_cm_reject "CM-4k: MGMT_FALLBACK multicast IPv4 224.0.0.1 rejected" "semantic_allowlist" \
  grade "$TMPD/m_fb_mcast.json" --expected-sha256 "$d_fbm" --phase MGMT_FALLBACK --now "$NOW_FRESH"

python3 -I -c 'import sys; open(sys.argv[1], "w").write("[" * 500 + "1" + "]" * 500)' "$TMPD/deep_nest.json"
assert_cm_reject "CM-4l: deeply nested JSON returns structured HOLD reason=nesting_too_deep" "nesting_too_deep" \
  canonicalize "$TMPD/deep_nest.json"

echo "=== 4. soleur.identity_attestation.v1 read-only schema ==="

cat > "$TMPD/attestation.json" <<EOF
{
  "schema_version": "soleur.identity_attestation.v1",
  "read_only": true,
  "authorizes_mutation": false,
  "new_server_id": "200000001",
  "new_hetzner_image_id": "300000001",
  "old_hetzner_image_id": "300000001",
  "config_merge_sha": "$COMMIT_SHA",
  "source_template_sha256": "$WF_SHA",
  "rendered_template_sha256": "$BUNDLE_SHA",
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
    "address": "198.51.100.10",
    "attachment": "200000001"
  },
  "apply_epoch": 1766500000,
  "host_name": "soleur-web-1",
  "boot_id": "11111111-2222-4333-8444-555555555555",
  "parent_manifest_sha256": "$d1",
  "run_id": "50000000002"
}
EOF

rc=0
out=$(python3 -I "$CM_PY" validate-attestation "$TMPD/attestation.json" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 ]]; then pass "ATT-1a: valid read-only soleur.identity_attestation.v1 passes"; else fail "ATT-1a: rc=$rc out='$out'"; fi

jq '.authorizes_mutation = true' "$TMPD/attestation.json" > "$TMPD/att_mut.json"
assert_cm_reject "ATT-1b: authorizes_mutation=true rejected" "attestation_must_be_readonly" validate-attestation "$TMPD/att_mut.json"

assert_cm_reject "ATT-1c: identity attestation rejected as mutation manifest" "invalid_schema_version" validate-manifest "$TMPD/attestation.json"

jq '.primary_render.no_format = false' "$TMPD/attestation.json" > "$TMPD/att_fmt.json"
assert_cm_reject "ATT-1d: primary_render.no_format=false rejected" "no_format_required" validate-attestation "$TMPD/att_fmt.json"

jq '.primary_render.volume_id = "400000099"' "$TMPD/attestation.json" > "$TMPD/att_vol_mm.json"
assert_cm_reject "ATT-1e: primary_render.volume_id != volume_id rejected" "volume_id_mismatch" validate-attestation "$TMPD/att_vol_mm.json"

echo "=== 4b. HOSTKEY_PREP & HOSTKEY_CAPTURE multi-phase allowlist & kind isolation ==="

# Synthesized prep evidence, capture evidence, and web-2 identity JSON with exact JCS SHA-256
SYNTH_FP="SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
cat > "$TMPD/hk_prep_evidence.json" <<'EOF'
{"prep_ready":true,"non_dial_verified":true,"tofu_disabled":true,"freeze_exclusion_configured":true,"verified_at":"2026-12-23T11:30:00Z"}
EOF
cat > "$TMPD/hk_evidence.json" <<EOF
{
  "offhost_emission": {"fingerprint_sha256": "$SYNTH_FP"},
  "admin_ips_comparison": {"fingerprint_sha256": "$SYNTH_FP", "target_ipv4": "198.51.100.10"},
  "pin_pr": {"pr_number": 14999, "pr_body_fingerprint_sha256": "$SYNTH_FP"}
}
EOF
cat > "$TMPD/hk_web2_id.json" <<'EOF'
{
  "server_id": "200000002",
  "boot_id": "66666666-7777-4888-8999-aaaaaaaaaaaa",
  "host_key_fp": "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
  "inventory_sha256": "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
  "serve_row_id": "serve-row-web2-001"
}
EOF
HK_PREP_EV_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/hk_prep_evidence.json" | sha256sum | awk '{print $1}')
HK_EV_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/hk_evidence.json" | sha256sum | awk '{print $1}')
HK_W2_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/hk_web2_id.json" | sha256sum | awk '{print $1}')
ATT_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/attestation.json" | sha256sum | awk '{print $1}')

cat > "$TMPD/manifest_hk_prep.json" <<EOF
{
  "schema_version": "soleur.command_manifest.v1",
  "phase": "HOSTKEY_PREP",
  "command_index": 4,
  "command": {
    "kind": "hostkey_verify",
    "workflow": ".github/workflows/web1-hostkey-capture.yml",
    "ref": "refs/heads/main",
    "commit_sha": "$COMMIT_SHA",
    "inputs": {
      "stage": "prep_containment_check",
      "pin_path": "apps/web-platform/infra/web-1-ssh-host-key.pub",
      "allow_tofu": false,
      "expected_web1_provisioners": 28,
      "expected_web2_provisioners": 10
    },
    "targets": [],
    "saved_plan_sha256": null,
    "secret_refs": []
  },
  "identity": {
    "identity_phase": "existing",
    "old_server_id": "100000001",
    "new_server_id": null,
    "computed_server_ref": null,
    "config_sha": "$COMMIT_SHA",
    "workflow_sha256": "$WF_SHA",
    "rendered_template_sha256": null,
    "app_image_digest": null,
    "hetzner_image_id": null,
    "provider_pins": {"hcloud": "1.63.0"}
  },
  "evidence_bundle": {
    "bundle_id": "hk-prep-2026-12-25",
    "bundle_sha256": "$HK_PREP_EV_SHA",
    "collected_at": "2026-12-23T11:30:00Z",
    "valid_until": "2026-12-23T18:00:00Z"
  },
  "parent_run_id": null,
  "prior_run_id": null,
  "prior_attestation_sha256": null
}
EOF

# Permute key order in HOSTKEY_PREP
jq '{prior_attestation_sha256, prior_run_id, parent_run_id, evidence_bundle, identity, command, command_index, phase, schema_version}' \
  "$TMPD/manifest_hk_prep.json" > "$TMPD/manifest_hk_prep_perm.json"

d_hkp1=$(python3 -I "$CM_PY" digest "$TMPD/manifest_hk_prep.json" 2>/dev/null || true)
d_hkp2=$(python3 -I "$CM_PY" digest "$TMPD/manifest_hk_prep_perm.json" 2>/dev/null || true)
CASES=$((CASES + 1))
if [[ "$d_hkp1" =~ ^[0-9a-f]{64}$ && "$d_hkp1" == "$d_hkp2" ]]; then
  pass "HK-1a: HOSTKEY_PREP digest is 64-hex and invariant under key-order permutation"
else
  fail "HK-1a: digest invalid or mismatch (d1='$d_hkp1' d2='$d_hkp2')"
fi

rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_hk_prep.json" \
  --expected-sha256 "$d_hkp1" --phase HOSTKEY_PREP --expected-kind hostkey_verify \
  --commit-sha "$COMMIT_SHA" --workflow-sha256 "$WF_SHA" \
  --evidence-file "$TMPD/hk_prep_evidence.json" --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=HOSTKEY_PREP"* ]]; then
  pass "HK-1b: HOSTKEY_PREP full grade passes with --expected-kind hostkey_verify and --evidence-file"
else
  fail "HK-1b: expected PASS, got rc=$rc out='$out'"
fi

cat > "$TMPD/manifest_hk_cap.json" <<EOF
{
  "schema_version": "soleur.command_manifest.v1",
  "phase": "HOSTKEY_CAPTURE",
  "command_index": 12,
  "command": {
    "kind": "hostkey_verify",
    "workflow": ".github/workflows/web1-hostkey-capture.yml",
    "ref": "refs/heads/main",
    "commit_sha": "$COMMIT_SHA",
    "inputs": {
      "stage": "post_r_parity_verify",
      "pin_path": "apps/web-platform/infra/web-1-ssh-host-key.pub",
      "pin_pr_number": 14999,
      "expected_fingerprint_sha256": "$SYNTH_FP",
      "admin_ips_vantage_ipv4": "198.51.100.10",
      "web2_identity_sha256": "$HK_W2_SHA",
      "allow_tofu": false,
      "expected_web1_provisioners": 28,
      "expected_web2_provisioners": 10
    },
    "targets": [],
    "saved_plan_sha256": null,
    "secret_refs": []
  },
  "identity": {
    "identity_phase": "post_create",
    "old_server_id": "100000001",
    "new_server_id": "200000001",
    "computed_server_ref": null,
    "config_sha": "$COMMIT_SHA",
    "workflow_sha256": "$WF_SHA",
    "rendered_template_sha256": "$BUNDLE_SHA",
    "app_image_digest": "$IMG_DIGEST",
    "hetzner_image_id": "300000001",
    "provider_pins": {"hcloud": "1.63.0"}
  },
  "evidence_bundle": {
    "bundle_id": "hk-cap-2026-12-25",
    "bundle_sha256": "$HK_EV_SHA",
    "collected_at": "2026-12-23T11:30:00Z",
    "valid_until": "2026-12-23T18:00:00Z"
  },
  "parent_run_id": "50000000002",
  "prior_run_id": null,
  "prior_attestation_sha256": "$ATT_SHA"
}
EOF
d_hkc=$(python3 -I "$CM_PY" digest "$TMPD/manifest_hk_cap.json" 2>/dev/null || true)

rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_hk_cap.json" \
  --expected-sha256 "$d_hkc" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --commit-sha "$COMMIT_SHA" --workflow-sha256 "$WF_SHA" \
  --attestation-file "$TMPD/attestation.json" \
  --evidence-file "$TMPD/hk_evidence.json" \
  --web2-identity-file "$TMPD/hk_web2_id.json" --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=HOSTKEY_CAPTURE"* ]]; then
  pass "HK-1c (must-PASS non-canonical): HOSTKEY_CAPTURE passes with RFC 5737 198.51.100.10 + attestation + evidence + web2 bindings"
else
  fail "HK-1c: expected PASS, got rc=$rc out='$out'"
fi

# post_r_pin_verify stage also accepted
jq '.command.inputs.stage = "post_r_pin_verify"' "$TMPD/manifest_hk_cap.json" > "$TMPD/manifest_hk_pin_stage.json"
d_hkpst=$(python3 -I "$CM_PY" digest "$TMPD/manifest_hk_pin_stage.json")
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_hk_pin_stage.json" \
  --expected-sha256 "$d_hkpst" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/attestation.json" --evidence-file "$TMPD/hk_evidence.json" \
  --web2-identity-file "$TMPD/hk_web2_id.json" --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=HOSTKEY_CAPTURE"* ]]; then
  pass "HK-1d: HOSTKEY_CAPTURE stage=post_r_pin_verify passes"
else
  fail "HK-1d: expected PASS, got rc=$rc out='$out'"
fi

# Cross-kind isolation
assert_cm_reject "HK-2a: hostkey_verify rejected when --expected-kind terraform_saved_plan_apply" "command_kind_mismatch" \
  grade "$TMPD/manifest_hk_cap.json" --expected-sha256 "$d_hkc" --phase HOSTKEY_CAPTURE \
  --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

assert_cm_reject "HK-2b: hostkey_verify rejected when plan hashes supplied" "command_kind_mismatch" \
  grade "$TMPD/manifest_hk_cap.json" --expected-sha256 "$d_hkc" --phase HOSTKEY_CAPTURE \
  --graded-plan-sha256 "$PLAN_SHA" --applied-plan-sha256 "$PLAN_SHA" --now "$NOW_FRESH"

assert_cm_reject "HK-2c: terraform_saved_plan_apply rejected when --expected-kind hostkey_verify" "command_kind_mismatch" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY \
  --expected-kind hostkey_verify --now "$NOW_FRESH"

# HOSTKEY_PREP semantic allowlist rejections
jq '.command.inputs.allow_tofu = true' "$TMPD/manifest_hk_prep.json" > "$TMPD/m_hkp_tofu.json"
d_hkp_tofu=$(python3 -I "$CM_PY" digest "$TMPD/m_hkp_tofu.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-3a: HOSTKEY_PREP allow_tofu=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkp_tofu.json" --expected-sha256 "$d_hkp_tofu" --phase HOSTKEY_PREP --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.inputs.pin_path = "apps/web-platform/infra/web-2-ssh-host-key.pub"' "$TMPD/manifest_hk_prep.json" > "$TMPD/m_hkp_pin.json"
d_hkp_pin=$(python3 -I "$CM_PY" digest "$TMPD/m_hkp_pin.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-3b: HOSTKEY_PREP non-web-1 pin_path rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkp_pin.json" --expected-sha256 "$d_hkp_pin" --phase HOSTKEY_PREP --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.inputs.expected_web1_provisioners = 27' "$TMPD/manifest_hk_prep.json" > "$TMPD/m_hkp_cnt.json"
d_hkp_cnt=$(python3 -I "$CM_PY" digest "$TMPD/m_hkp_cnt.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-3c: HOSTKEY_PREP wrong expected_web1_provisioners=27 rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkp_cnt.json" --expected-sha256 "$d_hkp_cnt" --phase HOSTKEY_PREP --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.secret_refs = ["DOPPLER_TOKEN"]' "$TMPD/manifest_hk_prep.json" > "$TMPD/m_hkp_sec.json"
d_hkp_sec=$(python3 -I "$CM_PY" digest "$TMPD/m_hkp_sec.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-3d: HOSTKEY_PREP non-empty secret_refs rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkp_sec.json" --expected-sha256 "$d_hkp_sec" --phase HOSTKEY_PREP --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.targets = ["terraform_data.web_1_host_key_probe"]' "$TMPD/manifest_hk_prep.json" > "$TMPD/m_hkp_tgt.json"
d_hkp_tgt=$(python3 -I "$CM_PY" digest "$TMPD/m_hkp_tgt.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-3e: HOSTKEY_PREP non-empty targets rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkp_tgt.json" --expected-sha256 "$d_hkp_tgt" --phase HOSTKEY_PREP --expected-kind hostkey_verify --now "$NOW_FRESH"

# HOSTKEY_CAPTURE semantic allowlist + attestation/evidence bindings
jq '.prior_attestation_sha256 = null' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_noatt.json"
d_hkc_noatt=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_noatt.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-4a: HOSTKEY_CAPTURE missing prior_attestation_sha256 rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkc_noatt.json" --expected-sha256 "$d_hkc_noatt" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.inputs.admin_ips_vantage_ipv4 = "10.0.1.12"' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_priv.json"
d_hkc_priv=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_priv.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-4b: HOSTKEY_CAPTURE private RFC1918 vantage IP rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkc_priv.json" --expected-sha256 "$d_hkc_priv" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.inputs.expected_web2_provisioners = 9' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_w2.json"
d_hkc_w2=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_w2.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-4c: HOSTKEY_CAPTURE wrong expected_web2_provisioners=9 rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkc_w2.json" --expected-sha256 "$d_hkc_w2" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.run_id = "50000000099"' "$TMPD/attestation.json" > "$TMPD/att_other_hash.json"
assert_cm_reject "HK-4d: --attestation-file JCS SHA-256 mismatch rejected" "attestation_hash_mismatch" \
  grade "$TMPD/manifest_hk_cap.json" --expected-sha256 "$d_hkc" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/att_other_hash.json" --evidence-file "$TMPD/hk_evidence.json" --now "$NOW_FRESH"

jq '.new_server_id = "200000099" | .primary_ip.attachment = "200000099"' "$TMPD/attestation.json" > "$TMPD/att_wrong_srv.json"
ATT_WRONG_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/att_wrong_srv.json" | sha256sum | awk '{print $1}')
jq --arg sha "$ATT_WRONG_SHA" '.prior_attestation_sha256 = $sha' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_srv_mm.json"
d_hkc_smm=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_srv_mm.json" 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000")
assert_cm_reject "HK-4e: --attestation-file identity tuple mismatch (new_server_id) rejected even with matching hash" "attestation_identity_mismatch" \
  grade "$TMPD/m_hkc_srv_mm.json" --expected-sha256 "$d_hkc_smm" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/att_wrong_srv.json" --evidence-file "$TMPD/hk_evidence.json" --now "$NOW_FRESH"

cat > "$TMPD/hk_evidence_bad.json" <<'EOF'
{"stage":"hostkey_evidence","verified":false,"items":37}
EOF
assert_cm_reject "HK-4f: --evidence-file JCS SHA-256 mismatch rejected" "evidence_hash_mismatch" \
  grade "$TMPD/manifest_hk_cap.json" --expected-sha256 "$d_hkc" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/attestation.json" --evidence-file "$TMPD/hk_evidence_bad.json" --now "$NOW_FRESH"

# Manifest-to-evidence semantic binding + web2_identity hash + provider_pins + pin_pr_number edge cases
jq '.offhost_emission.fingerprint_sha256 = "SHA256:CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC"' "$TMPD/hk_evidence.json" > "$TMPD/hk_ev_fp_mm.json"
HK_EV_FPMM_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/hk_ev_fp_mm.json" | sha256sum | awk '{print $1}')
jq --arg sha "$HK_EV_FPMM_SHA" '.evidence_bundle.bundle_sha256 = $sha' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_fpmm.json"
d_hkc_fpmm=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_fpmm.json")
assert_cm_reject "HK-4g: HOSTKEY_CAPTURE evidence fingerprint mismatch vs manifest rejected even with valid bundle_sha256" "evidence_manifest_mismatch" \
  grade "$TMPD/m_hkc_fpmm.json" --expected-sha256 "$d_hkc_fpmm" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/attestation.json" --evidence-file "$TMPD/hk_ev_fp_mm.json" --web2-identity-file "$TMPD/hk_web2_id.json" --now "$NOW_FRESH"

jq '.pin_pr.pr_number = 15000' "$TMPD/hk_evidence.json" > "$TMPD/hk_ev_pr_mm.json"
HK_EV_PRMM_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/hk_ev_pr_mm.json" | sha256sum | awk '{print $1}')
jq --arg sha "$HK_EV_PRMM_SHA" '.evidence_bundle.bundle_sha256 = $sha' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_prmm.json"
d_hkc_prmm=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_prmm.json")
assert_cm_reject "HK-4h: HOSTKEY_CAPTURE evidence pin_pr.pr_number mismatch vs manifest rejected" "evidence_manifest_mismatch" \
  grade "$TMPD/m_hkc_prmm.json" --expected-sha256 "$d_hkc_prmm" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/attestation.json" --evidence-file "$TMPD/hk_ev_pr_mm.json" --web2-identity-file "$TMPD/hk_web2_id.json" --now "$NOW_FRESH"

jq '.server_id = "200000099"' "$TMPD/hk_web2_id.json" > "$TMPD/hk_web2_swapped.json"
assert_cm_reject "HK-4i: swapped --web2-identity-file rejected by web2_identity_sha256 pin" "web2_identity_hash_mismatch" \
  grade "$TMPD/manifest_hk_cap.json" --expected-sha256 "$d_hkc" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/attestation.json" --evidence-file "$TMPD/hk_evidence.json" --web2-identity-file "$TMPD/hk_web2_swapped.json" --now "$NOW_FRESH"

jq '.provider_pins = {"hcloud": "1.62.0"}' "$TMPD/attestation.json" > "$TMPD/att_wrong_pins.json"
ATT_WP_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/att_wrong_pins.json" | sha256sum | awk '{print $1}')
jq --arg sha "$ATT_WP_SHA" '.prior_attestation_sha256 = $sha' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_wp.json"
d_hkc_wp=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_wp.json")
assert_cm_reject "HK-4j: attestation provider_pins mismatch vs manifest rejected" "attestation_identity_mismatch" \
  grade "$TMPD/m_hkc_wp.json" --expected-sha256 "$d_hkc_wp" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify \
  --attestation-file "$TMPD/att_wrong_pins.json" --evidence-file "$TMPD/hk_evidence.json" --web2-identity-file "$TMPD/hk_web2_id.json" --now "$NOW_FRESH"

jq '.command.inputs.pin_pr_number = 0' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_pr0.json"
d_hkc_pr0=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_pr0.json")
assert_cm_reject "HK-4k: pin_pr_number=0 rejected" "must_be_safe_int" \
  grade "$TMPD/m_hkc_pr0.json" --expected-sha256 "$d_hkc_pr0" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.inputs.pin_pr_number = true' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_prbool.json"
d_hkc_prb=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_prbool.json")
assert_cm_reject "HK-4l: boolean pin_pr_number=true rejected" "must_be_safe_int" \
  grade "$TMPD/m_hkc_prbool.json" --expected-sha256 "$d_hkc_prb" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify --now "$NOW_FRESH"

jq '.command.inputs.expected_fingerprint_sha256 = "MD5:deadbeef"' "$TMPD/manifest_hk_cap.json" > "$TMPD/m_hkc_badfp.json"
d_hkc_bfp=$(python3 -I "$CM_PY" digest "$TMPD/m_hkc_badfp.json")
assert_cm_reject "HK-4m: invalid expected_fingerprint_sha256 rejected" "semantic_allowlist" \
  grade "$TMPD/m_hkc_badfp.json" --expected-sha256 "$d_hkc_bfp" --phase HOSTKEY_CAPTURE --expected-kind hostkey_verify --now "$NOW_FRESH"

echo "=== 4c. Q4 (host_quiesce) & Q1/Q2/Q3/F/R/IDENTITY_ATTEST/VERIFY/LB_REPOINT/RESTORE/POST_RELEASE_VERIFY ==="

B2_SHA="1212121212121212121212121212121212121212121212121212121212121212"
B1_SHA="1313131313131313131313131313131313131313131313131313131313131313"
B3_SHA="1414141414141414141414141414141414141414141414141414141414141414"
B4_SHA="1515151515151515151515151515151515151515151515151515151515151515"
Q4_EXIT_SHA="1616161616161616161616161616161616161616161616161616161616161616"
F_UNASS_SHA="1717171717171717171717171717171717171717171717171717171717171717"
W1_KEY='web-1'

jq -n --arg b2 "$B2_SHA" --arg w1 "$W1_KEY" \
  '{q1: {verified_at: "2026-12-23T13:55:00Z"}, b2: {bundle_sha256: $b2}, q4: {stage: "q4_offhost_verify", expected_host: $w1, provider_status: "off"}}' > "$TMPD/q4_evidence.json"
Q4_EV_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/q4_evidence.json" | sha256sum | awk '{print $1}')

jq -n \
  --arg commit "$COMMIT_SHA" \
  --arg wf "$WF_SHA" \
  --arg b2 "$B2_SHA" \
  --arg ev "$Q4_EV_SHA" \
  --arg w1 "$W1_KEY" \
  '{
    schema_version: "soleur.command_manifest.v1",
    phase: "Q4",
    command_index: 8,
    command: {
      kind: "host_quiesce",
      workflow: ".github/workflows/web1-host-quiesce.yml",
      ref: "refs/heads/main",
      commit_sha: $commit,
      inputs: {
        stage: "q4_offhost_verify",
        b2_bundle_sha256: $b2,
        expected_host: $w1,
        require_actual_off: true,
        allow_direct_argv: false
      },
      targets: [],
      saved_plan_sha256: null,
      secret_refs: []
    },
    identity: {
      identity_phase: "existing",
      old_server_id: "200000001",
      new_server_id: null,
      computed_server_ref: null,
      config_sha: $commit,
      workflow_sha256: $wf,
      rendered_template_sha256: null,
      app_image_digest: null,
      hetzner_image_id: null,
      provider_pins: {hcloud: "1.63.0"}
    },
    evidence_bundle: {
      bundle_id: "q4-quiesce-20261226-01",
      bundle_sha256: $ev,
      collected_at: "2026-12-23T14:00:00Z",
      valid_until: "2026-12-23T18:00:00Z"
    },
    parent_run_id: null,
    prior_run_id: null,
    prior_attestation_sha256: null
  }' > "$TMPD/manifest_q4.json"

jq '{prior_attestation_sha256, prior_run_id, parent_run_id, evidence_bundle, identity, command, command_index, phase, schema_version}' \
  "$TMPD/manifest_q4.json" > "$TMPD/manifest_q4_perm.json"
d_q4_1=$(python3 -I "$CM_PY" digest "$TMPD/manifest_q4.json" 2>/dev/null || true)
d_q4_2=$(python3 -I "$CM_PY" digest "$TMPD/manifest_q4_perm.json" 2>/dev/null || true)
CASES=$((CASES + 1))
if [[ "$d_q4_1" =~ ^[0-9a-f]{64}$ && "$d_q4_1" == "$d_q4_2" ]]; then
  pass "Q4-1a: Q4 host_quiesce digest is 64-hex and invariant under key-order permutation"
else
  fail "Q4-1a: digest invalid or mismatch (d1='$d_q4_1' d2='$d_q4_2')"
fi

rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_q4.json" \
  --expected-sha256 "$d_q4_1" --phase Q4 --expected-kind host_quiesce \
  --commit-sha "$COMMIT_SHA" --workflow-sha256 "$WF_SHA" \
  --evidence-file "$TMPD/q4_evidence.json" --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=Q4"* ]]; then
  pass "Q4-1b: Q4 full grade passes with --expected-kind host_quiesce and --evidence-file"
else
  fail "Q4-1b: expected PASS, got rc=$rc out='$out'"
fi

jq '.q4.stage = "pre_quiesce_verify"' "$TMPD/q4_evidence.json" > "$TMPD/q4_evidence_pre.json"
Q4_EV_PRE_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/q4_evidence_pre.json" | sha256sum | awk '{print $1}')
jq --arg ev "$Q4_EV_PRE_SHA" '.command.inputs.stage = "pre_quiesce_verify" | .evidence_bundle.bundle_sha256 = $ev' "$TMPD/manifest_q4.json" > "$TMPD/manifest_q4_pre.json"
d_q4_pre=$(python3 -I "$CM_PY" digest "$TMPD/manifest_q4_pre.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_q4_pre.json" \
  --expected-sha256 "$d_q4_pre" --phase Q4 --expected-kind host_quiesce \
  --evidence-file "$TMPD/q4_evidence_pre.json" --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=Q4"* ]]; then
  pass "Q4-1c: Q4 stage=pre_quiesce_verify passes with matching evidence q4.stage"
else
  fail "Q4-1c: expected PASS, got rc=$rc out='$out'"
fi

# Cross-kind isolation for host_quiesce
assert_cm_reject "Q4-2a: host_quiesce rejected when --expected-kind terraform_saved_plan_apply" "command_kind_mismatch" \
  grade "$TMPD/manifest_q4.json" --expected-sha256 "$d_q4_1" --phase Q4 --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"
assert_cm_reject "Q4-2b: host_quiesce rejected when --expected-kind readback_verify" "command_kind_mismatch" \
  grade "$TMPD/manifest_q4.json" --expected-sha256 "$d_q4_1" --phase Q4 --expected-kind readback_verify --now "$NOW_FRESH"
assert_cm_reject "Q4-2c: host_quiesce rejected when --expected-kind hostkey_verify" "command_kind_mismatch" \
  grade "$TMPD/manifest_q4.json" --expected-sha256 "$d_q4_1" --phase Q4 --expected-kind hostkey_verify --now "$NOW_FRESH"
assert_cm_reject "Q4-2d: host_quiesce rejected when plan hashes supplied" "command_kind_mismatch" \
  grade "$TMPD/manifest_q4.json" --expected-sha256 "$d_q4_1" --phase Q4 --expected-kind host_quiesce \
  --graded-plan-sha256 "$PLAN_SHA" --applied-plan-sha256 "$PLAN_SHA" --now "$NOW_FRESH"
assert_cm_reject "Q4-2e: terraform_saved_plan_apply rejected when --expected-kind host_quiesce" "command_kind_mismatch" \
  grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY --expected-kind host_quiesce --now "$NOW_FRESH"
assert_cm_reject "Q4-2f: readback_verify rejected when --expected-kind host_quiesce" "command_kind_mismatch" \
  grade "$TMPD/m_rb_ok.json" --expected-sha256 "$d_rbo" --phase MGMT_DEPLOY --expected-kind host_quiesce --now "$NOW_FRESH"
assert_cm_reject "Q4-2g: hostkey_verify rejected when --expected-kind host_quiesce" "command_kind_mismatch" \
  grade "$TMPD/manifest_hk_prep.json" --expected-sha256 "$d_hkp1" --phase HOSTKEY_PREP --expected-kind host_quiesce --now "$NOW_FRESH"

# Q4 semantic allowlist & evidence cross-binding rejections
jq '.command.inputs.allow_direct_argv = true' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_argv.json"
d_q4_argv=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_argv.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3a: Q4 allow_direct_argv=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_q4_argv.json" --expected-sha256 "$d_q4_argv" --phase Q4 --expected-kind host_quiesce --now "$NOW_FRESH"

jq '.command.inputs.require_actual_off = false' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_off.json"
d_q4_off=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_off.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3b: Q4 require_actual_off=false rejected" "semantic_allowlist" \
  grade "$TMPD/m_q4_off.json" --expected-sha256 "$d_q4_off" --phase Q4 --expected-kind host_quiesce --now "$NOW_FRESH"

jq --arg ev "$Q4_EV_SHA" '.command.inputs.b2_bundle_sha256 = $ev' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_reuse.json"
d_q4_reuse=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3c: Q4 b2_bundle_sha256 == evidence_bundle.bundle_sha256 rejected (non-reuse)" "semantic_allowlist" \
  grade "$TMPD/m_q4_reuse.json" --expected-sha256 "$d_q4_reuse" --phase Q4 --expected-kind host_quiesce --now "$NOW_FRESH"

jq '.command.targets = ["hcloud_volume_attachment.workspaces_luks"]' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_tgt.json"
d_q4_tgt=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_tgt.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3d: Q4 non-empty targets rejected" "semantic_allowlist" \
  grade "$TMPD/m_q4_tgt.json" --expected-sha256 "$d_q4_tgt" --phase Q4 --expected-kind host_quiesce --now "$NOW_FRESH"

jq '.command.secret_refs = ["DOPPLER_TOKEN"]' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_sec.json"
d_q4_sec=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_sec.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3e: Q4 non-empty secret_refs rejected" "semantic_allowlist" \
  grade "$TMPD/m_q4_sec.json" --expected-sha256 "$d_q4_sec" --phase Q4 --expected-kind host_quiesce --now "$NOW_FRESH"

jq --arg b1 "$B1_SHA" '.b2.bundle_sha256 = $b1' "$TMPD/q4_evidence.json" > "$TMPD/q4_ev_badb2.json"
Q4_BADB2_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/q4_ev_badb2.json" | sha256sum | awk '{print $1}')
jq --arg ev "$Q4_BADB2_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_badb2.json"
d_q4_badb2=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_badb2.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3f: Q4 evidence b2.bundle_sha256 mismatch rejected even with valid bundle_sha256" "evidence_manifest_mismatch" \
  grade "$TMPD/m_q4_badb2.json" --expected-sha256 "$d_q4_badb2" --phase Q4 --expected-kind host_quiesce \
  --evidence-file "$TMPD/q4_ev_badb2.json" --now "$NOW_FRESH"

jq '.q4.expected_host = "web-2"' "$TMPD/q4_evidence.json" > "$TMPD/q4_ev_badhost.json"
Q4_BADH_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/q4_ev_badhost.json" | sha256sum | awk '{print $1}')
jq --arg ev "$Q4_BADH_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_badhost.json"
d_q4_badhost=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_badhost.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3g: Q4 evidence q4.expected_host mismatch rejected" "evidence_manifest_mismatch" \
  grade "$TMPD/m_q4_badhost.json" --expected-sha256 "$d_q4_badhost" --phase Q4 --expected-kind host_quiesce \
  --evidence-file "$TMPD/q4_ev_badhost.json" --now "$NOW_FRESH"

jq '.q4.stage = "pre_quiesce_verify"' "$TMPD/q4_evidence.json" > "$TMPD/q4_ev_badstage.json"
Q4_BADST_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/q4_ev_badstage.json" | sha256sum | awk '{print $1}')
jq --arg ev "$Q4_BADST_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_badstage.json"
d_q4_badstage=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_badstage.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3h: Q4 evidence q4.stage mismatch vs manifest command.inputs.stage rejected (ARCH-3)" "evidence_manifest_mismatch" \
  grade "$TMPD/m_q4_badstage.json" --expected-sha256 "$d_q4_badstage" --phase Q4 --expected-kind host_quiesce \
  --evidence-file "$TMPD/q4_ev_badstage.json" --now "$NOW_FRESH"

jq '.q1.verified_at = "2026-12-23T15:00:00Z"' "$TMPD/q4_evidence.json" > "$TMPD/q4_ev_futq1.json"
Q4_FUTQ1_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/q4_ev_futq1.json" | sha256sum | awk '{print $1}')
jq --arg ev "$Q4_FUTQ1_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_futq1.json"
d_q4_futq1=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_futq1.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3i: Q4 future-dated q1.verified_at bypassing freeze containment rejected (SEC-06)" "evidence_timestamp_out_of_bounds" \
  grade "$TMPD/m_q4_futq1.json" --expected-sha256 "$d_q4_futq1" --phase Q4 --expected-kind host_quiesce \
  --evidence-file "$TMPD/q4_ev_futq1.json" --now "$NOW_FRESH"

jq '.q1.verified_at = "2026-12-22T10:00:00Z"' "$TMPD/q4_evidence.json" > "$TMPD/q4_ev_oldq1.json"
Q4_OLDQ1_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/q4_ev_oldq1.json" | sha256sum | awk '{print $1}')
jq --arg ev "$Q4_OLDQ1_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/manifest_q4.json" > "$TMPD/m_q4_oldq1.json"
d_q4_oldq1=$(python3 -I "$CM_PY" digest "$TMPD/m_q4_oldq1.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "Q4-3j: Q4 stale q1.verified_at (>24h before collected_at) rejected (SEC-06)" "evidence_timestamp_out_of_bounds" \
  grade "$TMPD/m_q4_oldq1.json" --expected-sha256 "$d_q4_oldq1" --phase Q4 --expected-kind host_quiesce \
  --evidence-file "$TMPD/q4_ev_oldq1.json" --now "$NOW_FRESH"

# Readback phases: Q1, Q2, IDENTITY_ATTEST, VERIFY, POST_RELEASE_VERIFY
jq --arg w1 "$W1_KEY" '.phase = "Q1" | .command_index = 5 | .command.kind = "readback_verify" | .command.inputs = {stage: "q1_freeze_readback", expected_host: $w1}' \
  "$TMPD/manifest_q4.json" > "$TMPD/manifest_q1.json"
d_q1=$(python3 -I "$CM_PY" digest "$TMPD/manifest_q1.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_q1.json" --expected-sha256 "$d_q1" --phase Q1 --expected-kind readback_verify --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=Q1"* ]]; then pass "MP-1a: Q1 readback_verify passes"; else fail "MP-1a: rc=$rc out='$out'"; fi

jq --arg w1 "$W1_KEY" '.phase = "Q2" | .command_index = 6 | .command.inputs = {stage: "q2_drain_readback", expected_host: $w1}' \
  "$TMPD/manifest_q1.json" > "$TMPD/manifest_q2.json"
d_q2=$(python3 -I "$CM_PY" digest "$TMPD/manifest_q2.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_q2.json" --expected-sha256 "$d_q2" --phase Q2 --expected-kind readback_verify --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=Q2"* ]]; then pass "MP-1b: Q2 readback_verify passes"; else fail "MP-1b: rc=$rc out='$out'"; fi

jq --arg w1 "$W1_KEY" --arg att "$ATT_SHA" --arg img "$IMG_DIGEST" --arg rend "$BUNDLE_SHA" \
  '.phase = "IDENTITY_ATTEST" | .command_index = 11 | .command.workflow = ".github/workflows/web1-host-replace.yml" | .command.inputs = {stage: "identity_attest_readback", expected_host: $w1} | .identity.identity_phase = "post_create" | .identity.new_server_id = "200000002" | .identity.rendered_template_sha256 = $rend | .identity.app_image_digest = $img | .identity.hetzner_image_id = "300000001" | .prior_attestation_sha256 = $att' \
  "$TMPD/manifest_q1.json" > "$TMPD/manifest_id_att.json"
d_id_att=$(python3 -I "$CM_PY" digest "$TMPD/manifest_id_att.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_id_att.json" --expected-sha256 "$d_id_att" --phase IDENTITY_ATTEST --expected-kind readback_verify --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=IDENTITY_ATTEST"* ]]; then pass "MP-1c: IDENTITY_ATTEST readback_verify passes"; else fail "MP-1c: rc=$rc out='$out'"; fi

jq --arg w1 "$W1_KEY" '.phase = "VERIFY" | .command_index = 13 | .command.inputs = {stage: "post_r_verify", expected_host: $w1, boundary_name: "B3"}' \
  "$TMPD/manifest_id_att.json" > "$TMPD/manifest_verify.json"
d_ver=$(python3 -I "$CM_PY" digest "$TMPD/manifest_verify.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_verify.json" --expected-sha256 "$d_ver" --phase VERIFY --expected-kind readback_verify --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=VERIFY"* ]]; then pass "MP-1d: VERIFY readback_verify (B3) passes"; else fail "MP-1d: rc=$rc out='$out'"; fi

jq --arg w1 "$W1_KEY" '.phase = "POST_RELEASE_VERIFY" | .command_index = 19 | .command.inputs = {stage: "post_release_verify", expected_host: $w1, boundary_name: "B5"}' \
  "$TMPD/manifest_id_att.json" > "$TMPD/manifest_post_rel.json"
d_prv=$(python3 -I "$CM_PY" digest "$TMPD/manifest_post_rel.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_post_rel.json" --expected-sha256 "$d_prv" --phase POST_RELEASE_VERIFY --expected-kind readback_verify --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=POST_RELEASE_VERIFY"* ]]; then pass "MP-1e: POST_RELEASE_VERIFY readback_verify (B5) passes"; else fail "MP-1e: rc=$rc out='$out'"; fi

# 1-to-1 workflow pinning on readback_verify phases (ARCH-2 / SEC-07)
jq '.command.workflow = ".github/workflows/web1-host-replace.yml"' "$TMPD/manifest_q1.json" > "$TMPD/m_q1_wrong_wf.json"
d_q1_wwf=$(python3 -I "$CM_PY" digest "$TMPD/m_q1_wrong_wf.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-1f: Q1 readback_verify pinned strictly to web1-host-quiesce.yml (rejects replace workflow)" "semantic_allowlist" \
  grade "$TMPD/m_q1_wrong_wf.json" --expected-sha256 "$d_q1_wwf" --phase Q1 --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.workflow = ".github/workflows/web1-host-replace.yml"' "$TMPD/manifest_q2.json" > "$TMPD/m_q2_wrong_wf.json"
d_q2_wwf=$(python3 -I "$CM_PY" digest "$TMPD/m_q2_wrong_wf.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-1g: Q2 readback_verify pinned strictly to web1-host-quiesce.yml (rejects replace workflow)" "semantic_allowlist" \
  grade "$TMPD/m_q2_wrong_wf.json" --expected-sha256 "$d_q2_wwf" --phase Q2 --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.workflow = ".github/workflows/web1-host-quiesce.yml"' "$TMPD/manifest_id_att.json" > "$TMPD/m_id_wrong_wf.json"
d_id_wwf=$(python3 -I "$CM_PY" digest "$TMPD/m_id_wrong_wf.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-1h: IDENTITY_ATTEST readback_verify pinned strictly to web1-host-replace.yml (rejects quiesce workflow)" "semantic_allowlist" \
  grade "$TMPD/m_id_wrong_wf.json" --expected-sha256 "$d_id_wwf" --phase IDENTITY_ATTEST --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.workflow = ".github/workflows/web1-host-quiesce.yml"' "$TMPD/manifest_verify.json" > "$TMPD/m_ver_wrong_wf.json"
d_ver_wwf=$(python3 -I "$CM_PY" digest "$TMPD/m_ver_wrong_wf.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-1i: VERIFY readback_verify pinned strictly to web1-host-replace.yml (rejects quiesce workflow)" "semantic_allowlist" \
  grade "$TMPD/m_ver_wrong_wf.json" --expected-sha256 "$d_ver_wwf" --phase VERIFY --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.workflow = ".github/workflows/web1-host-quiesce.yml"' "$TMPD/manifest_post_rel.json" > "$TMPD/m_prv_wrong_wf.json"
d_prv_wwf=$(python3 -I "$CM_PY" digest "$TMPD/m_prv_wrong_wf.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-1j: POST_RELEASE_VERIFY readback_verify pinned strictly to web1-host-replace.yml (rejects quiesce workflow)" "semantic_allowlist" \
  grade "$TMPD/m_prv_wrong_wf.json" --expected-sha256 "$d_prv_wwf" --phase POST_RELEASE_VERIFY --expected-kind readback_verify --now "$NOW_FRESH"

# LB transition phases: Q3, LB_REPOINT, RESTORE
jq --arg b1 "$B1_SHA" \
  '.phase = "Q3" | .command_index = 7 | .command.workflow = ".github/workflows/cf-lb-overlay.yml" | .command.targets = ["cloudflare_load_balancer_pool.web_1[0]"] | .command.inputs = {transition: "Q3", b1_bundle_sha256: $b1, web1_weight: 0, web2_weight: 1}' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_q3.json"
d_q3=$(python3 -I "$CM_PY" digest "$TMPD/manifest_q3.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_q3.json" --expected-sha256 "$d_q3" --phase Q3 --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=Q3"* ]]; then pass "MP-2a: Q3 cf-lb-overlay terraform_saved_plan_apply passes"; else fail "MP-2a: rc=$rc out='$out'"; fi

jq --arg b3 "$B3_SHA" --arg att "$ATT_SHA" \
  '.phase = "LB_REPOINT" | .command_index = 14 | .identity.identity_phase = "post_create" | .identity.new_server_id = "200000002" | .prior_attestation_sha256 = $att | .command.inputs = {transition: "LB_REPOINT", b3_bundle_sha256: $b3, new_web1_ipv4: "198.51.100.10", web1_weight: 0, web2_weight: 1}' \
  "$TMPD/manifest_q3.json" > "$TMPD/manifest_lbr.json"
d_lbr=$(python3 -I "$CM_PY" digest "$TMPD/manifest_lbr.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_lbr.json" --expected-sha256 "$d_lbr" --phase LB_REPOINT --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=LB_REPOINT"* ]]; then pass "MP-2b: LB_REPOINT passes with RFC 5737 new_web1_ipv4"; else fail "MP-2b: rc=$rc out='$out'"; fi

jq --arg b4 "$B4_SHA" \
  '.phase = "RESTORE" | .command_index = 16 | .command.inputs = {transition: "RESTORE", b4_bundle_sha256: $b4, web1_weight: 1, web2_weight: 0}' \
  "$TMPD/manifest_lbr.json" > "$TMPD/manifest_restore.json"
d_rst=$(python3 -I "$CM_PY" digest "$TMPD/manifest_restore.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_restore.json" --expected-sha256 "$d_rst" --phase RESTORE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=RESTORE"* ]]; then pass "MP-2c: RESTORE passes"; else fail "MP-2c: rc=$rc out='$out'"; fi

jq '.command.inputs.new_web1_ipv4 = "10.0.1.12"' "$TMPD/manifest_lbr.json" > "$TMPD/m_lbr_priv.json"
d_lbr_p=$(python3 -I "$CM_PY" digest "$TMPD/m_lbr_priv.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-2d: LB_REPOINT private RFC1918 new_web1_ipv4 rejected" "semantic_allowlist" \
  grade "$TMPD/m_lbr_priv.json" --expected-sha256 "$d_lbr_p" --phase LB_REPOINT --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.web1_weight = false' "$TMPD/manifest_q3.json" > "$TMPD/m_q3_bool.json"
d_q3_b=$(python3 -I "$CM_PY" digest "$TMPD/m_q3_bool.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-2e: Q3 boolean web1_weight=false rejected" "semantic_allowlist" \
  grade "$TMPD/m_q3_bool.json" --expected-sha256 "$d_q3_b" --phase Q3 --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq --arg att "$ATT_SHA" '.prior_attestation_sha256 = $att' "$TMPD/manifest_q3.json" > "$TMPD/m_q3_att.json"
d_q3_att=$(python3 -I "$CM_PY" digest "$TMPD/m_q3_att.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-2f: Q3 non-null prior_attestation_sha256 rejected (CQA-09)" "semantic_allowlist" \
  grade "$TMPD/m_q3_att.json" --expected-sha256 "$d_q3_att" --phase Q3 --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.b1_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_q3.json" > "$TMPD/m_q3_reuse.json"
d_q3_r=$(python3 -I "$CM_PY" digest "$TMPD/m_q3_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-2g: Q3 b1_bundle_sha256 == evidence_bundle.bundle_sha256 rejected (SEC-06)" "semantic_allowlist" \
  grade "$TMPD/m_q3_reuse.json" --expected-sha256 "$d_q3_r" --phase Q3 --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.b3_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_lbr.json" > "$TMPD/m_lbr_reuse.json"
d_lbr_r=$(python3 -I "$CM_PY" digest "$TMPD/m_lbr_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-2h: LB_REPOINT b3_bundle_sha256 == evidence_bundle.bundle_sha256 rejected (SEC-06)" "semantic_allowlist" \
  grade "$TMPD/m_lbr_reuse.json" --expected-sha256 "$d_lbr_r" --phase LB_REPOINT --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.b4_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_restore.json" > "$TMPD/m_rst_reuse.json"
d_rst_r=$(python3 -I "$CM_PY" digest "$TMPD/m_rst_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-2i: RESTORE b4_bundle_sha256 == evidence_bundle.bundle_sha256 rejected (SEC-06)" "semantic_allowlist" \
  grade "$TMPD/m_rst_reuse.json" --expected-sha256 "$d_rst_r" --phase RESTORE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

# Replacement phases F & R (programmatic web-1 address assembly — zero double-quoted web-1 literal)
jq --arg q4e "$Q4_EXIT_SHA" \
  '.phase = "F" | .command_index = 9 | .command.workflow = ".github/workflows/web1-host-replace.yml" | .command.targets = ["hcloud_volume_attachment.workspaces_luks"] | .command.inputs = {q4_exit_bundle_sha256: $q4e, expected_volume_id: "300000001", detach_mode: "removed_destroy_true", allow_server_mutation: false} | .identity.old_server_id = "200000001"' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_f.json"
d_f=$(python3 -I "$CM_PY" digest "$TMPD/manifest_f.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_f.json" --expected-sha256 "$d_f" --phase F --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=F"* ]]; then pass "MP-3a: Phase F singleton LUKS detach manifest passes"; else fail "MP-3a: rc=$rc out='$out'"; fi

jq --arg w1 "$W1_KEY" --arg fu "$F_UNASS_SHA" --arg rend "$BUNDLE_SHA" --arg img "$IMG_DIGEST" \
  '("hcloud_server.web[" + ($w1 | tojson) + "]") as $srv
   | ("hcloud_server_network.web[" + ($w1 | tojson) + "]") as $nic
   | .phase = "R"
   | .command_index = 10
   | .command.workflow = ".github/workflows/web1-host-replace.yml"
   | .command.targets = [$srv, $nic, "hcloud_volume_attachment.workspaces_luks", "hcloud_firewall_attachment.web"]
   | .command.inputs = {f_unassigned_bundle_sha256: $fu, expected_volume_id: "300000001", expected_placement_group_id: "400000001", shutdown_before_deletion: false, keep_disk: true, automount: false, prevent_destroy: true}
   | .identity.identity_phase = "pre_create"
   | .identity.old_server_id = "200000001"
   | .identity.new_server_id = null
   | .identity.computed_server_ref = ($srv + ".id")
   | .identity.rendered_template_sha256 = $rend
   | .identity.app_image_digest = $img
   | .identity.hetzner_image_id = "300000099"' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_r_ok.json"
jq '{prior_attestation_sha256, prior_run_id, parent_run_id, evidence_bundle, identity, command, command_index, phase, schema_version}' \
  "$TMPD/manifest_r_ok.json" > "$TMPD/manifest_r_ok_perm.json"
d_r_ok=$(python3 -I "$CM_PY" digest "$TMPD/manifest_r_ok.json" 2>/dev/null || true)
d_r_perm=$(python3 -I "$CM_PY" digest "$TMPD/manifest_r_ok_perm.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_r_ok.json" --expected-sha256 "$d_r_ok" --phase R --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=R"* && "$d_r_ok" == "$d_r_perm" && "$d_r_ok" != "$d_f" ]]; then
  pass "MP-3b (must-PASS non-canonical): Phase R passes with pre_create null + computed_server_ref, permutation-invariant and distinct from F"
else
  fail "MP-3b: rc=$rc out='$out' d_r='$d_r_ok' d_r_perm='$d_r_perm' d_f='$d_f'"
fi

jq --arg w1 "$W1_KEY" '.command.targets += [("hcloud_server.web[" + ($w1 | tojson) + "]")]' "$TMPD/manifest_f.json" > "$TMPD/m_f_extra.json"
d_fe=$(python3 -I "$CM_PY" digest "$TMPD/m_f_extra.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3c: Phase F with second unauthorized target rejected" "semantic_allowlist" \
  grade "$TMPD/m_f_extra.json" --expected-sha256 "$d_fe" --phase F --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.allow_server_mutation = true' "$TMPD/manifest_f.json" > "$TMPD/m_f_mut.json"
d_fm=$(python3 -I "$CM_PY" digest "$TMPD/m_f_mut.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3d: Phase F with allow_server_mutation=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_f_mut.json" --expected-sha256 "$d_fm" --phase F --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.targets += ["cloudflare_record.app"]' "$TMPD/manifest_r_ok.json" > "$TMPD/m_r_5th.json"
d_r5=$(python3 -I "$CM_PY" digest "$TMPD/m_r_5th.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3e: Phase R with 5th unauthorized target rejected" "semantic_allowlist" \
  grade "$TMPD/m_r_5th.json" --expected-sha256 "$d_r5" --phase R --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.automount = true' "$TMPD/manifest_r_ok.json" > "$TMPD/m_r_am.json"
d_ram=$(python3 -I "$CM_PY" digest "$TMPD/m_r_am.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3f: Phase R with automount=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_r_am.json" --expected-sha256 "$d_ram" --phase R --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.shutdown_before_deletion = true' "$TMPD/manifest_r_ok.json" > "$TMPD/m_r_sd.json"
d_rsd=$(python3 -I "$CM_PY" digest "$TMPD/m_r_sd.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3g: Phase R with shutdown_before_deletion=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_r_sd.json" --expected-sha256 "$d_rsd" --phase R --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.identity.computed_server_ref = "hcloud_server.web[\"web-2\"].id"' "$TMPD/manifest_r_ok.json" > "$TMPD/m_r_ref.json"
d_rref=$(python3 -I "$CM_PY" digest "$TMPD/m_r_ref.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3h: Phase R with wrong computed_server_ref rejected" "semantic_allowlist" \
  grade "$TMPD/m_r_ref.json" --expected-sha256 "$d_rref" --phase R --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.keep_disk = false' "$TMPD/manifest_r_ok.json" > "$TMPD/m_r_kd.json"
d_rkd=$(python3 -I "$CM_PY" digest "$TMPD/m_r_kd.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3i: Phase R with keep_disk=false rejected (DIG-09)" "semantic_allowlist" \
  grade "$TMPD/m_r_kd.json" --expected-sha256 "$d_rkd" --phase R --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.q4_exit_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_f.json" > "$TMPD/m_f_reuse.json"
d_f_r=$(python3 -I "$CM_PY" digest "$TMPD/m_f_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3j: Phase F q4_exit_bundle_sha256 == evidence_bundle.bundle_sha256 rejected (SEC-06)" "semantic_allowlist" \
  grade "$TMPD/m_f_reuse.json" --expected-sha256 "$d_f_r" --phase F --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.f_unassigned_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_r_ok.json" > "$TMPD/m_r_reuse.json"
d_r_r=$(python3 -I "$CM_PY" digest "$TMPD/m_r_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3k: Phase R f_unassigned_bundle_sha256 == evidence_bundle.bundle_sha256 rejected (SEC-06)" "semantic_allowlist" \
  grade "$TMPD/m_r_reuse.json" --expected-sha256 "$d_r_r" --phase R --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

# Post-R replacement-lifecycle phases: APEX_UPDATE, DEPLOY_FAILBACK, FINAL_RELEASE, UNPAUSE (Ref #14081, PR-2)
LB_EXIT_SHA="1818181818181818181818181818181818181818181818181818181818181818"
RST_RB_SHA="1919191919191919191919191919191919191919191919191919191919191919"
DF_RB_SHA="2020202020202020202020202020202020202020202020202020202020202020"
B5_SHA="2121212121212121212121212121212121212121212121212121212121212121"
W1_PRIV_IP="$(sed -nE '/^[[:space:]]*#/d; /luks_monitor_profile[[:space:]]*=[[:space:]]*"primary"/{s/.*private_ip[[:space:]]*=[[:space:]]*"([0-9.]+)".*/\1/p;q}' "$REPO_ROOT/apps/web-platform/infra/variables.tf")"
W1_DEPLOY_SVC="https://${W1_PRIV_IP}:9443"

# APEX_UPDATE
jq --arg w1 "$W1_KEY" --arg att "$ATT_SHA" --arg lbe "$LB_EXIT_SHA" --arg img "$IMG_DIGEST" --arg rend "$BUNDLE_SHA" \
  '.phase = "APEX_UPDATE"
   | .command_index = 15
   | .command.kind = "terraform_saved_plan_apply"
   | .command.workflow = ".github/workflows/web1-host-replace.yml"
   | .command.targets = ["cloudflare_record.app"]
   | .command.inputs = {route: "apex_primary", proxied: true, record_type: "A", target_host: $w1, target_ipv4: "198.51.100.10", lb_exit_bundle_sha256: $lbe}
   | .identity.identity_phase = "post_create"
   | .identity.old_server_id = "200000001"
   | .identity.new_server_id = "200000002"
   | .identity.rendered_template_sha256 = $rend
   | .identity.app_image_digest = $img
   | .identity.hetzner_image_id = "300000001"
   | .prior_attestation_sha256 = $att' \
  "$TMPD/manifest_deploy.json" > "$TMPD/manifest_apex.json"
jq '{prior_attestation_sha256, prior_run_id, parent_run_id, evidence_bundle, identity, command, command_index, phase, schema_version}' \
  "$TMPD/manifest_apex.json" > "$TMPD/manifest_apex_perm.json"
d_apex=$(python3 -I "$CM_PY" digest "$TMPD/manifest_apex.json" 2>/dev/null || true)
d_apex_perm=$(python3 -I "$CM_PY" digest "$TMPD/manifest_apex_perm.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_apex.json" --expected-sha256 "$d_apex" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=APEX_UPDATE"* && "$d_apex" == "$d_apex_perm" ]]; then
  pass "MP-3l: APEX_UPDATE passes with permutation-invariant digest"
else
  fail "MP-3l: rc=$rc out='$out' d='$d_apex' dp='$d_apex_perm'"
fi

jq '.command.inputs.target_ipv4 = "10.0.1.12"' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_priv.json"
d_ap=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_priv.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3m: APEX_UPDATE private RFC1918 target_ipv4 rejected" "semantic_allowlist" \
  grade "$TMPD/m_apex_priv.json" --expected-sha256 "$d_ap" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.proxied = false' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_unprox.json"
d_aup=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_unprox.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3n: APEX_UPDATE proxied=false rejected" "semantic_allowlist" \
  grade "$TMPD/m_apex_unprox.json" --expected-sha256 "$d_aup" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.target_host = "web-2"' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_w2.json"
d_aw2=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_w2.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3o: APEX_UPDATE target_host=web-2 rejected" "semantic_allowlist" \
  grade "$TMPD/m_apex_w2.json" --expected-sha256 "$d_aw2" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.lb_exit_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_reuse.json"
d_ar=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3p: APEX_UPDATE lb_exit_bundle_sha256 == evidence_bundle.bundle_sha256 rejected" "semantic_allowlist" \
  grade "$TMPD/m_apex_reuse.json" --expected-sha256 "$d_ar" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.identity.identity_phase = "existing" | .identity.new_server_id = null | .prior_attestation_sha256 = null' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_ex.json"
d_aex=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_ex.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3q: APEX_UPDATE existing identity_phase rejected" "semantic_allowlist" \
  grade "$TMPD/m_apex_ex.json" --expected-sha256 "$d_aex" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

# APEX_UPDATE attestation primary_ip cross-binding (positive + negative)
APEX_PINS=$(jq -c '.identity.provider_pins' "$TMPD/manifest_apex.json")
jq --arg ip "198.51.100.10" --arg rend "$BUNDLE_SHA" --arg img "$IMG_DIGEST" --argjson pins "$APEX_PINS" \
  '.primary_ip.address = $ip | .new_server_id = "200000002" | .new_hetzner_image_id = "300000001" | .rendered_template_sha256 = $rend | .app_image_digest = $img | .provider_pins = $pins' \
  "$TMPD/attestation.json" > "$TMPD/att_apex_ok.json"
ATT_APEX_OK_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/att_apex_ok.json" | sha256sum | awk '{print $1}')
jq --arg att "$ATT_APEX_OK_SHA" '.prior_attestation_sha256 = $att' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_attok.json"
d_aao=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_attok.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/m_apex_attok.json" --expected-sha256 "$d_aao" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --attestation-file "$TMPD/att_apex_ok.json" --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=APEX_UPDATE"* ]]; then pass "MP-3r0: APEX_UPDATE passes with matching --attestation-file primary_ip"; else fail "MP-3r0: rc=$rc out='$out'"; fi

jq --arg ip "203.0.113.99" '.primary_ip.address = $ip' "$TMPD/att_apex_ok.json" > "$TMPD/att_apex_badip.json"
ATT_BADIP_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/att_apex_badip.json" | sha256sum | awk '{print $1}')
jq --arg att "$ATT_BADIP_SHA" '.prior_attestation_sha256 = $att' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_attbad.json"
d_aab=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_attbad.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3r: APEX_UPDATE attestation primary_ip mismatch rejected" "attestation_identity_mismatch" \
  grade "$TMPD/m_apex_attbad.json" --expected-sha256 "$d_aab" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --attestation-file "$TMPD/att_apex_badip.json" --now "$NOW_FRESH"

jq '.host_name = "web-2"' "$TMPD/att_apex_ok.json" > "$TMPD/att_apex_w2host.json"
ATT_W2HOST_SHA=$(python3 -I "$CM_PY" canonicalize "$TMPD/att_apex_w2host.json" | sha256sum | awk '{print $1}')
jq --arg att "$ATT_W2HOST_SHA" '.prior_attestation_sha256 = $att' "$TMPD/manifest_apex.json" > "$TMPD/m_apex_w2host.json"
d_aw2h=$(python3 -I "$CM_PY" digest "$TMPD/m_apex_w2host.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3r2: APEX_UPDATE web-2 attestation host_name rejected (F-02)" "attestation_identity_mismatch" \
  grade "$TMPD/m_apex_w2host.json" --expected-sha256 "$d_aw2h" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --attestation-file "$TMPD/att_apex_w2host.json" --now "$NOW_FRESH"

# DEPLOY_FAILBACK
jq --arg rrb "$RST_RB_SHA" --arg svc "$W1_DEPLOY_SVC" \
  '.phase = "DEPLOY_FAILBACK"
   | .command_index = 17
   | .command.targets = ["cloudflare_zero_trust_tunnel_cloudflared_config.web"]
   | .command.inputs = {route: "deploy_failback", target_service: $svc, ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false, allow_ssh_failback: false, restore_readback_bundle_sha256: $rrb}' \
  "$TMPD/manifest_apex.json" > "$TMPD/manifest_df.json"
d_df=$(python3 -I "$CM_PY" digest "$TMPD/manifest_df.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_df.json" --expected-sha256 "$d_df" --phase DEPLOY_FAILBACK --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=DEPLOY_FAILBACK"* ]]; then pass "MP-3s: DEPLOY_FAILBACK passes with primary deploy service and allow_ssh_failback=false"; else fail "MP-3s: rc=$rc out='$out'"; fi

jq '.command.inputs.allow_ssh_failback = true' "$TMPD/manifest_df.json" > "$TMPD/m_df_ssh.json"
d_dfs=$(python3 -I "$CM_PY" digest "$TMPD/m_df_ssh.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3t: DEPLOY_FAILBACK allow_ssh_failback=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_df_ssh.json" --expected-sha256 "$d_dfs" --phase DEPLOY_FAILBACK --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.target_service = "https://10.0.1.11:9443"' "$TMPD/manifest_df.json" > "$TMPD/m_df_w2.json"
d_dfw=$(python3 -I "$CM_PY" digest "$TMPD/m_df_w2.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3u: DEPLOY_FAILBACK wrong target_service (10.0.1.11) rejected" "semantic_allowlist" \
  grade "$TMPD/m_df_w2.json" --expected-sha256 "$d_dfw" --phase DEPLOY_FAILBACK --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.no_tls_verify = true' "$TMPD/manifest_df.json" > "$TMPD/m_df_tls.json"
d_dft=$(python3 -I "$CM_PY" digest "$TMPD/m_df_tls.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3v: DEPLOY_FAILBACK no_tls_verify=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_df_tls.json" --expected-sha256 "$d_dft" --phase DEPLOY_FAILBACK --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

jq '.command.inputs.restore_readback_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_df.json" > "$TMPD/m_df_reuse.json"
d_dfr=$(python3 -I "$CM_PY" digest "$TMPD/m_df_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3w: DEPLOY_FAILBACK restore_readback_bundle_sha256 reuse rejected" "semantic_allowlist" \
  grade "$TMPD/m_df_reuse.json" --expected-sha256 "$d_dfr" --phase DEPLOY_FAILBACK --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH"

# FINAL_RELEASE
jq --arg w1 "$W1_KEY" --arg csha "$COMMIT_SHA" --arg dfrb "$DF_RB_SHA" \
  '.phase = "FINAL_RELEASE"
   | .command_index = 18
   | .command.inputs = {stage: "final_release_gate", expected_host: $w1, release_sha: $csha, allow_web2_exception: false, deploy_failback_readback_sha256: $dfrb}' \
  "$TMPD/manifest_id_att.json" > "$TMPD/manifest_fr.json"
d_fr=$(python3 -I "$CM_PY" digest "$TMPD/manifest_fr.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_fr.json" --expected-sha256 "$d_fr" --phase FINAL_RELEASE --expected-kind readback_verify --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=FINAL_RELEASE"* ]]; then pass "MP-3x: FINAL_RELEASE readback_verify passes"; else fail "MP-3x: rc=$rc out='$out'"; fi

jq '.command.inputs.allow_web2_exception = true' "$TMPD/manifest_fr.json" > "$TMPD/m_fr_w2.json"
d_frw=$(python3 -I "$CM_PY" digest "$TMPD/m_fr_w2.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3y: FINAL_RELEASE allow_web2_exception=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_fr_w2.json" --expected-sha256 "$d_frw" --phase FINAL_RELEASE --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.inputs.release_sha = "2222222222222222222222222222222222222222"' "$TMPD/manifest_fr.json" > "$TMPD/m_fr_sha.json"
d_frs=$(python3 -I "$CM_PY" digest "$TMPD/m_fr_sha.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3z: FINAL_RELEASE release_sha != commit_sha rejected" "semantic_allowlist" \
  grade "$TMPD/m_fr_sha.json" --expected-sha256 "$d_frs" --phase FINAL_RELEASE --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.inputs.deploy_failback_readback_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_fr.json" > "$TMPD/m_fr_reuse.json"
d_frr=$(python3 -I "$CM_PY" digest "$TMPD/m_fr_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3aa: FINAL_RELEASE deploy_failback_readback_sha256 reuse rejected" "semantic_allowlist" \
  grade "$TMPD/m_fr_reuse.json" --expected-sha256 "$d_frr" --phase FINAL_RELEASE --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.secret_refs = ["DOPPLER_TOKEN"]' "$TMPD/manifest_fr.json" > "$TMPD/m_fr_sec.json"
d_frsec=$(python3 -I "$CM_PY" digest "$TMPD/m_fr_sec.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3ab: FINAL_RELEASE non-empty secret_refs rejected" "semantic_allowlist" \
  grade "$TMPD/m_fr_sec.json" --expected-sha256 "$d_frsec" --phase FINAL_RELEASE --expected-kind readback_verify --now "$NOW_FRESH"

# UNPAUSE
jq --arg w1 "$W1_KEY" --arg b5 "$B5_SHA" \
  '.phase = "UNPAUSE"
   | .command_index = 20
   | .command.inputs = {stage: "unpause_gate", expected_host: $w1, b5_bundle_sha256: $b5, require_b5_inventory_match: true, allow_partial_unpause: false}' \
  "$TMPD/manifest_id_att.json" > "$TMPD/manifest_unpause.json"
d_unp=$(python3 -I "$CM_PY" digest "$TMPD/manifest_unpause.json" 2>/dev/null || true)
rc=0
out=$(python3 -I "$CM_PY" grade "$TMPD/manifest_unpause.json" --expected-sha256 "$d_unp" --phase UNPAUSE --expected-kind readback_verify --now "$NOW_FRESH" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS phase=UNPAUSE"* ]]; then pass "MP-3ac: UNPAUSE readback_verify passes"; else fail "MP-3ac: rc=$rc out='$out'"; fi

jq '.command.inputs.require_b5_inventory_match = false' "$TMPD/manifest_unpause.json" > "$TMPD/m_unp_b5.json"
d_ub5=$(python3 -I "$CM_PY" digest "$TMPD/m_unp_b5.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3ad: UNPAUSE require_b5_inventory_match=false rejected" "semantic_allowlist" \
  grade "$TMPD/m_unp_b5.json" --expected-sha256 "$d_ub5" --phase UNPAUSE --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.inputs.allow_partial_unpause = true' "$TMPD/manifest_unpause.json" > "$TMPD/m_unp_part.json"
d_up=$(python3 -I "$CM_PY" digest "$TMPD/m_unp_part.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3ae: UNPAUSE allow_partial_unpause=true rejected" "semantic_allowlist" \
  grade "$TMPD/m_unp_part.json" --expected-sha256 "$d_up" --phase UNPAUSE --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.inputs.b5_bundle_sha256 = .evidence_bundle.bundle_sha256' "$TMPD/manifest_unpause.json" > "$TMPD/m_unp_reuse.json"
d_ur=$(python3 -I "$CM_PY" digest "$TMPD/m_unp_reuse.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3af: UNPAUSE b5_bundle_sha256 == evidence_bundle.bundle_sha256 rejected" "semantic_allowlist" \
  grade "$TMPD/m_unp_reuse.json" --expected-sha256 "$d_ur" --phase UNPAUSE --expected-kind readback_verify --now "$NOW_FRESH"

jq '.command.workflow = ".github/workflows/web1-host-quiesce.yml"' "$TMPD/manifest_unpause.json" > "$TMPD/m_unp_wf.json"
d_uwf=$(python3 -I "$CM_PY" digest "$TMPD/m_unp_wf.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-3ag: UNPAUSE wrong workflow rejected" "semantic_allowlist" \
  grade "$TMPD/m_unp_wf.json" --expected-sha256 "$d_uwf" --phase UNPAUSE --expected-kind readback_verify --now "$NOW_FRESH"

# Unregistered post-replacement handoff phase remains explicitly fail-closed until Gate G7 (PR #14408)
unreg_phase="LISTENER_HANDOFF"
jq --arg p "$unreg_phase" '.phase = $p' "$TMPD/manifest_deploy.json" > "$TMPD/m_unreg_${unreg_phase}.json"
d_unreg=$(python3 -I "$CM_PY" digest "$TMPD/m_unreg_${unreg_phase}.json" 2>/dev/null || echo "$PLAN_SHA")
assert_cm_reject "MP-4a[$unreg_phase]: unregistered phase fails closed" "no semantic allowlist registered for phase" \
  grade "$TMPD/m_unreg_${unreg_phase}.json" --expected-sha256 "$d_unreg" --phase "$unreg_phase" --now "$NOW_FRESH"

echo "=== 5. Script-copy mutation controls (cmp-verified) ==="
# M1: break UTF-16 key sort back to Python code-point sort — must diverge cleanly (exit 0, non-empty output) on astral vs BMP vector
sed 's/key=lambda kv: kv\[0\]\.encode("utf-16-be")/key=lambda kv: kv[0]/' "$CM_PY" > "$TMPD/mut_sort.py"
CASES=$((CASES + 1))
if cmp -s "$CM_PY" "$TMPD/mut_sort.py"; then
  fail "CM-MUT1: sort mutant did not alter command-manifest.py"
else
  mut_div=0
  mut_crashed=0
  for ((i = 0; i < valid_count; i++)); do
    mrc=0
    python3 -I "$TMPD/mut_sort.py" canonicalize "$TMPD/in_${i}.json" > "$TMPD/mpy_${i}.bin" 2>"$TMPD/mpy_${i}.err" || mrc=$?
    if [[ "$mrc" -ne 0 || ! -s "$TMPD/mpy_${i}.bin" ]]; then
      mut_crashed=1
      break
    fi
    if ! cmp -s "$TMPD/mpy_${i}.bin" "$TMPD/exp_${i}.bin"; then
      mut_div=1
      break
    fi
  done
  if [[ "$mut_crashed" -eq 0 && "$mut_div" -eq 1 ]]; then
    pass "CM-MUT1: cmp-verified mutant breaking UTF-16 sort caught cleanly by JCS vectors"
  else
    fail "CM-MUT1: sort mutant failed oracle (crashed=$mut_crashed div=$mut_div)"
  fi
fi

# M2: weaken semantic allowlist to accept git-data 10.0.1.20 — canonical 10.0.1.11 manifest must now fail with exact 10.0.1.20 mismatch
sed 's|CANONICAL_WEB2_DEPLOY_SERVICE = "https://10.0.1.11:9443"|CANONICAL_WEB2_DEPLOY_SERVICE = "https://10.0.1.20:9443"|' "$CM_PY" > "$TMPD/mut_ip.py"
CASES=$((CASES + 1))
if cmp -s "$CM_PY" "$TMPD/mut_ip.py"; then
  fail "CM-MUT2: IP mutant did not alter command-manifest.py"
else
  mut_rc=0
  mut_out=$(python3 -I "$TMPD/mut_ip.py" grade "$TMPD/manifest_deploy.json" --expected-sha256 "$d1" --phase MGMT_DEPLOY --now "$NOW_FRESH" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 1 && "$mut_out" == *"semantic_allowlist"* && "$mut_out" == *"https://10.0.1.20:9443"* ]]; then
    pass "CM-MUT2: cmp-verified mutant flipping CANONICAL_WEB2_DEPLOY_SERVICE to 10.0.1.20 caught with exact mismatch"
  else
    fail "CM-MUT2: IP mutant was not caught (rc=$mut_rc out='$mut_out')"
  fi
fi

# M3: weaken CANONICAL_HOSTKEY_PIN_PATH — canonical HOSTKEY_PREP manifest must now fail with semantic_allowlist
sed 's|CANONICAL_HOSTKEY_PIN_PATH = "apps/web-platform/infra/web-1-ssh-host-key.pub"|CANONICAL_HOSTKEY_PIN_PATH = "apps/web-platform/infra/web-2-ssh-host-key.pub"|' "$CM_PY" > "$TMPD/mut_hkpin.py"
CASES=$((CASES + 1))
if cmp -s "$CM_PY" "$TMPD/mut_hkpin.py"; then
  fail "CM-MUT3: hostkey pin mutant did not alter command-manifest.py"
else
  mut_rc=0
  mut_out=$(python3 -I "$TMPD/mut_hkpin.py" grade "$TMPD/manifest_hk_prep.json" --expected-sha256 "$d_hkp1" --phase HOSTKEY_PREP --expected-kind hostkey_verify --now "$NOW_FRESH" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 1 && "$mut_out" == *"semantic_allowlist"* ]]; then
    pass "CM-MUT3: cmp-verified mutant flipping CANONICAL_HOSTKEY_PIN_PATH caught cleanly"
  else
    fail "CM-MUT3: hostkey pin mutant was not caught (rc=$mut_rc out='$mut_out')"
  fi
fi

# M4: weaken CANONICAL_QUIESCE_WORKFLOW — canonical Q4 manifest must now fail with semantic_allowlist
sed 's|CANONICAL_QUIESCE_WORKFLOW = ".github/workflows/web1-host-quiesce.yml"|CANONICAL_QUIESCE_WORKFLOW = ".github/workflows/other.yml"|' "$CM_PY" > "$TMPD/mut_q4wf.py"
CASES=$((CASES + 1))
if cmp -s "$CM_PY" "$TMPD/mut_q4wf.py"; then
  fail "CM-MUT4: quiesce workflow mutant did not alter command-manifest.py"
else
  mut_rc=0
  mut_out=$(python3 -I "$TMPD/mut_q4wf.py" grade "$TMPD/manifest_q4.json" --expected-sha256 "$d_q4_1" --phase Q4 --expected-kind host_quiesce --now "$NOW_FRESH" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 1 && "$mut_out" == *"semantic_allowlist"* ]]; then
    pass "CM-MUT4: cmp-verified mutant flipping CANONICAL_QUIESCE_WORKFLOW caught cleanly"
  else
    fail "CM-MUT4: quiesce workflow mutant was not caught (rc=$mut_rc out='$mut_out')"
  fi
fi

# M5: weaken CANONICAL_WEB1_DEPLOY_SERVICE — canonical DEPLOY_FAILBACK manifest must now fail with semantic_allowlist
sed 's|CANONICAL_WEB1_DEPLOY_SERVICE = _derive_primary_web_deploy_service()|CANONICAL_WEB1_DEPLOY_SERVICE = "https://10.0.1.20:9443"|' "$CM_PY" > "$TMPD/mut_w1dep.py"
CASES=$((CASES + 1))
if cmp -s "$CM_PY" "$TMPD/mut_w1dep.py"; then
  fail "CM-MUT5: web1 deploy service mutant did not alter command-manifest.py"
else
  mut_rc=0
  mut_out=$(python3 -I "$TMPD/mut_w1dep.py" grade "$TMPD/manifest_df.json" --expected-sha256 "$d_df" --phase DEPLOY_FAILBACK --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 1 && "$mut_out" == *"semantic_allowlist"* && "$mut_out" == *"https://10.0.1.20:9443"* ]]; then
    pass "CM-MUT5: cmp-verified mutant flipping CANONICAL_WEB1_DEPLOY_SERVICE caught cleanly"
  else
    fail "CM-MUT5: web1 deploy service mutant was not caught (rc=$mut_rc out='$mut_out')"
  fi
fi

# M6: weaken CANONICAL_REPLACE_WORKFLOW — canonical APEX_UPDATE manifest must now fail with semantic_allowlist
sed 's|CANONICAL_REPLACE_WORKFLOW = ".github/workflows/web1-host-replace.yml"|CANONICAL_REPLACE_WORKFLOW = ".github/workflows/other.yml"|' "$CM_PY" > "$TMPD/mut_repwf.py"
CASES=$((CASES + 1))
if cmp -s "$CM_PY" "$TMPD/mut_repwf.py"; then
  fail "CM-MUT6: replace workflow mutant did not alter command-manifest.py"
else
  mut_rc=0
  mut_out=$(python3 -I "$TMPD/mut_repwf.py" grade "$TMPD/manifest_apex.json" --expected-sha256 "$d_apex" --phase APEX_UPDATE --expected-kind terraform_saved_plan_apply --now "$NOW_FRESH" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 1 && "$mut_out" == *"semantic_allowlist"* ]]; then
    pass "CM-MUT6: cmp-verified mutant flipping CANONICAL_REPLACE_WORKFLOW caught cleanly"
  else
    fail "CM-MUT6: replace workflow mutant was not caught (rc=$mut_rc out='$mut_out')"
  fi
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="
if (( FAIL > 0 )); then
  exit 1
fi
