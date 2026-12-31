#!/usr/bin/env bash
# Per-root content invariant suite for infra/stage0-cpx32-conformance/ (Ref #9844, #9859, #14941).
# Executed automatically by .github/workflows/infra-validation.yml validate job and
# .github/workflows/stage0-cpx32-conformance.yml preview job.
#
# ANTI-VACUITY (ADR-193): independent cases counter incremented at call sites; positive control
# drives pass()/fail() before any assertion; floor enforced via printf + exit directly.
set -uo pipefail
export LC_ALL=C

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$DIR/../.." && pwd)"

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

check_re() {
  local label="$1" pattern="$2" file="$3"
  cases=$((cases + 1))
  if grep -Eq "$pattern" "$file"; then
    pass "$label"
  else
    fail "$label (pattern '$pattern' missing in $file)"
  fi
}

check_absent_re() {
  local label="$1" pattern="$2"
  shift 2
  cases=$((cases + 1))
  if grep -Eq "$pattern" "$@"; then
    fail "$label (forbidden pattern '$pattern' found)"
  else
    pass "$label"
  fi
}

# 1. R2 remote backend + .pr-plan-skip sentinel
check_re "R2 backend bucket is soleur-terraform-state" '^[[:space:]]*bucket[[:space:]]*=[[:space:]]*"soleur-terraform-state"' "$DIR/main.tf"
check_re "R2 backend key is stage0-cpx32-conformance/terraform.tfstate" '^[[:space:]]*key[[:space:]]*=[[:space:]]*"stage0-cpx32-conformance/terraform\.tfstate"' "$DIR/main.tf"
check_re "R2 backend sets use_lockfile = false" '^[[:space:]]*use_lockfile[[:space:]]*=[[:space:]]*false' "$DIR/main.tf"
check_re "required_version floor is >= 1.10" '^[[:space:]]*required_version[[:space:]]*=[[:space:]]*">= 1\.10"' "$DIR/main.tf"

cases=$((cases + 1))
if [[ -f "$DIR/.pr-plan-skip" && -s "$DIR/.pr-plan-skip" ]]; then
  pass ".pr-plan-skip sentinel exists and is non-empty regular file"
else
  fail ".pr-plan-skip sentinel missing or empty"
fi

# 2. Structural isolation invariants (zero prod network/volume/placement/firewall-attachment/doppler/cloudflare/SSH)
cases=$((cases + 1))
if [[ -z "$(find "$DIR" -maxdepth 1 -name '*.tf.json' -print)" ]]; then
  pass "Zero *.tf.json files in conformance root"
else
  fail "Forbidden *.tf.json file found in conformance root"
fi
check_absent_re "Zero forbidden prod network/volume/placement/firewall-attachment/doppler/cloudflare resources or data" \
  '^[[:space:]]*(resource|data)[[:space:]]+"(hcloud_server_network|hcloud_network|hcloud_network_subnet|hcloud_placement_group|hcloud_firewall_attachment|hcloud_volume|hcloud_volume_attachment|hcloud_primary_ip|doppler_|cloudflare_)' "$DIR"/*.tf
check_absent_re "Zero doppler or cloudflare provider blocks" '^[[:space:]]*provider[[:space:]]+"(doppler|cloudflare)"' "$DIR"/*.tf
check_absent_re "Zero inline network or placement_group_id or firewall apply_to blocks" '^[[:space:]]*(network[[:space:]]*\{|placement_group_id[[:space:]]*=|apply_to[[:space:]]*\{)' "$DIR"/*.tf
check_absent_re "Zero provisioner blocks (zero SSH / remote-exec / local-exec)" '^[[:space:]]*provisioner[[:space:]]+"' "$DIR"/*.tf
check_absent_re "Zero inbound firewall rules" '^[[:space:]]*direction[[:space:]]*=[[:space:]]*"in"' "$DIR"/*.tf
check_absent_re "outputs.tf exports zero tokens, private keys, or secrets" 'token|private_key|secret' "$DIR/outputs.tf"
check_absent_re "Zero production host/network/volume references" 'soleur-web-spread|soleur-web-platform([^a-z0-9-]|$)|soleur-web-2|soleur-private|10\.0\.1\.|workspaces_luks' "$DIR"/*.tf "$DIR"/cloud-init.sh

# 3. Hardware parity, prefix, & hard budget cap invariants
check_re "conformance prefix carries load-bearing trailing hyphen" '^[[:space:]]*conformance_prefix[[:space:]]*=[[:space:]]*"soleur-stage0-cpx32-"' "$DIR/main.tf"
check_re "NTE cap pinned to 5.00 USD" '^[[:space:]]*nte_cap_usd[[:space:]]*=[[:space:]]*5\.00' "$DIR/main.tf"
check_re "max_hours_cap pinned to 4" '^[[:space:]]*max_hours_cap[[:space:]]*=[[:space:]]*4' "$DIR/main.tf"
check_re "server image pinned to ubuntu-26.04" '^[[:space:]]*image[[:space:]]*=[[:space:]]*"ubuntu-26\.04"' "$DIR/conformance.tf"
check_re "ipv6_enabled disabled on disposable host" '^[[:space:]]*ipv6_enabled[[:space:]]*=[[:space:]]*false' "$DIR/conformance.tf"
check_re "Better Stack URL default pinned to shared source 2457081" '^[[:space:]]*default[[:space:]]*=[[:space:]]*"https://s2457081\.eu-fsn-3\.betterstackdata\.com/"' "$DIR/variables.tf"

# 4. Exact hetznercloud/hcloud lockfile parity with apps/web-platform/infra/.terraform.lock.hcl
cases=$((cases + 1))
if python3 - "$DIR/.terraform.lock.hcl" "$REPO_ROOT/apps/web-platform/infra/.terraform.lock.hcl" <<'PY'
import re, sys

def extract_hcloud(path):
    text = open(path, encoding="utf-8").read()
    m = re.search(r'provider "registry\.terraform\.io/hetznercloud/hcloud"\s*\{[^}]+\}', text, re.S)
    if not m:
        raise SystemExit(f"missing hcloud stanza in {path}")
    return m.group(0).strip()

a = extract_hcloud(sys.argv[1])
b = extract_hcloud(sys.argv[2])
if a != b:
    raise SystemExit("hcloud lockfile stanza drifted from apps/web-platform/infra/.terraform.lock.hcl")
PY
then
  pass "hetznercloud/hcloud lockfile stanza matches apps/web-platform/infra/.terraform.lock.hcl verbatim"
else
  fail "hetznercloud/hcloud lockfile stanza drifted from apps/web-platform/infra/.terraform.lock.hcl"
fi

# 5. cloud-init.sh size, security hygiene, & syntax checks
cases=$((cases + 1))
CLOUD_INIT_BYTES="$(wc -c < "$DIR/cloud-init.sh")"
if [[ "$CLOUD_INIT_BYTES" -gt 0 && "$CLOUD_INIT_BYTES" -lt 8192 ]]; then
  pass "cloud-init.sh size (${CLOUD_INIT_BYTES} bytes) is strictly < 8192 bytes"
else
  fail "cloud-init.sh size (${CLOUD_INIT_BYTES} bytes) outside (0, 8192)"
fi

check_re "cloud-init.sh inspects shell flags for xtrace" '^case "\$-" in$' "$DIR/cloud-init.sh"
check_re "cloud-init.sh carries statement-anchored xtrace-refusal exit 78" '^[[:space:]]*exit 78$' "$DIR/cloud-init.sh"
check_re "cloud-init.sh pins BS_URL_PINNED to source 2457081" '^readonly BS_URL_PINNED="https://s2457081\.eu-fsn-3\.betterstackdata\.com/"$' "$DIR/cloud-init.sh"
check_re "cloud-init.sh passes Better Stack token via curl -K - stdin" '^[[:space:]]*-K -([[:space:]]|\\|$)' "$DIR/cloud-init.sh"
check_re "cloud-init.sh shreds cloud-init user-data/scripts/obj.pkl on exit" '^[[:space:]]*shred -u ' "$DIR/cloud-init.sh"
check_re "cloud-init.sh wraps runtime body in main() to buffer AST before self-shred" '^main\(\) \{$' "$DIR/cloud-init.sh"
check_re "cloud-init.sh invokes main at EOF after function parse" '^main "\$@"$' "$DIR/cloud-init.sh"
check_re "cloud-init.sh checks out pinned repo_commit_sha and verifies HEAD" 'git -C "\$\$\{REPO_DIR\}" rev-parse HEAD' "$DIR/cloud-init.sh"
check_absent_re "cloud-init.sh has zero curl|sh patterns" 'curl[^|]*\|[[:space:]]*(ba)?sh' "$DIR/cloud-init.sh"
check_absent_re "cloud-init.sh forbids set -x, --verbose, --insecure, and curl -k" 'set[[:space:]]+-[a-zA-Z]*x|--verbose|--insecure|curl[^[:cntrl:]]*[[:space:]]-k([[:space:]]|$)' "$DIR/cloud-init.sh"

cases=$((cases + 1))
if python3 - "$DIR/cloud-init.sh" <<'PY'
import subprocess, sys, tempfile
text = open(sys.argv[1], encoding="utf-8").read()
rendered = (text
    .replace("${betterstack_ingest_url}", "https://s2457081.eu-fsn-3.betterstackdata.com/")
    .replace("${betterstack_logs_token}", "synthetic_token_ok")
    .replace("${host_name}", "soleur-stage0-cpx32-1000000001")
    .replace("${run_id}", "1000000001")
    .replace("${repo_commit_sha}", "a" * 40)
    .replace("$${", "${")
    .replace("%%{", "%{"))
with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=True) as tmp:
    tmp.write(rendered)
    tmp.flush()
    rc = subprocess.run(["bash", "-n", tmp.name], capture_output=True, text=True)
    if rc.returncode != 0:
        sys.stderr.write(rc.stderr)
        sys.exit(1)
PY
then
  pass "cloud-init.sh rendered template passes bash -n"
else
  fail "cloud-init.sh rendered template failed bash -n"
fi

# 6. Real bash execution regression tests for cloud-init.sh (self-shred, shred order, failure detail & redaction)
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

EXEC_TMP="$(mktemp -d)" || { printf '[FATAL] mktemp -d failed\n' >&2; exit 2; }
assert_fixture_dir "${EXEC_TMP}"
trap 'rm -rf "${EXEC_TMP}"' EXIT

run_cloud_init_fixture() {
  local mode="$1" out_dir="$2"
  assert_fixture_dir "${out_dir}"
  mkdir -p "${out_dir}/cloud/instances/i-test/scripts" "${out_dir}/work" "${out_dir}/bin"
  printf 'user-data-secret\n' > "${out_dir}/cloud/instances/i-test/user-data.txt"
  printf 'obj-pkl-secret\n' > "${out_dir}/cloud/instances/i-test/obj.pkl"
  printf 'cloud-config-secret\n' > "${out_dir}/cloud/instances/i-test/cloud-config.txt"
  printf 'sibling-script-secret\n' > "${out_dir}/cloud/instances/i-test/scripts/part-002"

  python3 - "$DIR/cloud-init.sh" "${out_dir}/cloud/instances/i-test/scripts/part-001" "${out_dir}/cloud/instances" "${out_dir}/work" <<'PY'
import sys
src, dst, cloud_dir, work_dir = sys.argv[1:5]
text = open(src, encoding="utf-8").read()
rendered = (text
    .replace("${betterstack_ingest_url}", "https://s2457081.eu-fsn-3.betterstackdata.com/")
    .replace("${betterstack_logs_token}", "synth/Tok+123_abc")
    .replace("${host_name}", "soleur-stage0-cpx32-1000000001")
    .replace("${run_id}", "1000000001")
    .replace("${repo_commit_sha}", "a" * 40)
    .replace("$${", "${")
    .replace("%%{", "%{")
    .replace("/var/lib/cloud/instances", cloud_dir)
    .replace("/var/lib/soleur-stage0", work_dir))
with open(dst, "w", encoding="utf-8") as fh:
    fh.write(rendered)
PY
  chmod 0755 "${out_dir}/cloud/instances/i-test/scripts/part-001"

  cat > "${out_dir}/bin/apt-get" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-o" ]]; then shift 2; fi
if [[ "\${1:-}" == "install" ]]; then
  ls -1 "${out_dir}/cloud/instances/i-test" "${out_dir}/cloud/instances/i-test/scripts" > "${out_dir}/apt_seen_files.txt" 2>/dev/null || true
fi
exit 0
EOF
  cat > "${out_dir}/bin/git" <<EOF
#!/usr/bin/env bash
if [[ "\$*" == *"rev-parse HEAD"* ]]; then
  printf '%s\n' "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  exit 0
fi
mkdir -p "${out_dir}/work/repo/apps/web-platform/test/s0-cpx32-conformance-spike"
touch "${out_dir}/work/repo/apps/web-platform/test/s0-cpx32-conformance-spike/run-cpx32-bundled.mjs"
exit 0
EOF
  cat > "${out_dir}/bin/curl" <<EOF
#!/usr/bin/env bash
data=""
while [[ \$# -gt 0 ]]; do
  if [[ "\$1" == "--data-raw" ]]; then
    data="\$2"
    shift 2
  else
    shift
  fi
done
printf '%s\n' "\${data}" >> "${out_dir}/curl_payloads.jsonl"
printf '202'
exit 0
EOF
  cat > "${out_dir}/bin/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${out_dir}/systemctl_calls.txt"
exit 0
EOF
  if [[ "$mode" == "ok" ]]; then
    cat > "${out_dir}/bin/node" <<EOF
#!/usr/bin/env bash
stage_dir="${out_dir}/work/stages"
mkdir -p "\${stage_dir}"
for s in baseline arm_a_s2 s5_nftables s6_parity arm_b_k3s summary; do
  printf '{"status":"ok","stage":"%s"}\n' "\$s" > "\${stage_dir}/\${s}.json"
  printf 'STAGE_READY\t%s\t%s/%s.json\n' "\$s" "\${stage_dir}" "\$s"
done
printf '%064d\n' 0 | tr '0' 'b' > "${out_dir}/work/report.sha256"
exit 0
EOF
  else
    cat > "${out_dir}/bin/node" <<EOF
#!/usr/bin/env bash
stage_dir="${out_dir}/work/stages"
mkdir -p "\${stage_dir}"
printf '{"status":"failed","cpus":4}\n' > "\${stage_dir}/baseline.json"
printf 'STAGE_READY\tbaseline\t%s/baseline.json\n' "\${stage_dir}"
printf '{"status":"failed","evaluation":{"overallPassed":false,"failedGates":["runsc_git_clone_ratio_exceeds_6x"]}}\n' > "\${stage_dir}/summary.json"
printf 'STAGE_READY\tsummary\t%s/summary.json\n' "\${stage_dir}"
printf 'stage_arm_b_k3s_failed: %s err_a\nerr_b; \$bad "q"\r\t\007 token=synth/Tok+123_abc json=synth\/Tok+123_abc end_marker_xyz\n' "\$(printf 'x%.0s' \$(seq 1 220))" >&2
exit 42
EOF
  fi
  chmod 0755 "${out_dir}/bin/"*
  PATH="${out_dir}/bin:${PATH}" bash "${out_dir}/cloud/instances/i-test/scripts/part-001" > "${out_dir}/stdout.log" 2> "${out_dir}/stderr.log"
}

OK_DIR="${EXEC_TMP}/ok"
OK_RC=0
run_cloud_init_fixture "ok" "${OK_DIR}" || OK_RC=$?

cases=$((cases + 1))
if [[ "$OK_RC" -eq 0 ]] && \
   [[ -f "${OK_DIR}/curl_payloads.jsonl" ]] && \
   grep -q 'stage=start status=started' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'stage=baseline status=ok json=' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'stage=arm_a_s2 status=ok json=' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'stage=s5_nftables status=ok json=' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'stage=s6_parity status=ok json=' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'stage=arm_b_k3s status=ok json=' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'stage=summary status=ok json=' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'stage=complete status=ok ' "${OK_DIR}/curl_payloads.jsonl" && \
   grep -qx 'poweroff --no-block' "${OK_DIR}/systemctl_calls.txt" 2>/dev/null; then
  pass "cloud-init.sh executes past startup cleanup to stage=start, all 6 stages, stage=complete, and poweroff"
else
  fail "cloud-init.sh failed happy-path execution from scripts/part-001 (rc=${OK_RC})"
fi

cases=$((cases + 1))
if [[ -f "${OK_DIR}/apt_seen_files.txt" ]] && \
   ! grep -qE '^(user-data\.txt|obj\.pkl|cloud-config\.txt|part-002)$' "${OK_DIR}/apt_seen_files.txt" && \
   grep -qx 'part-001' "${OK_DIR}/apt_seen_files.txt"; then
  pass "cloud-init.sh shreds user-data.txt/obj.pkl/cloud-config.txt/sibling scripts before apt-get while preserving running part-001"
else
  fail "cloud-init.sh pre-apt-get shred order violated (apt_seen=$(if [[ -f "${OK_DIR}/apt_seen_files.txt" ]]; then tr '\n' ',' < "${OK_DIR}/apt_seen_files.txt"; else echo missing; fi))"
fi

FAIL_DIR="${EXEC_TMP}/fail"
FAIL_RC=0
run_cloud_init_fixture "fail" "${FAIL_DIR}" || FAIL_RC=$?

cases=$((cases + 1))
OK_REM="$(find "${OK_DIR}/cloud/instances/i-test" -type f 2>/dev/null | wc -l)"
FAIL_REM="$(find "${FAIL_DIR}/cloud/instances/i-test" -type f 2>/dev/null | wc -l)"
if [[ "$OK_REM" -eq 0 && "$FAIL_REM" -eq 0 ]]; then
  pass "cloud-init.sh EXIT trap shreds scripts/part-001 leaving zero instance files on happy and failure paths"
else
  fail "cloud-init.sh left instance files after EXIT (ok_rem=${OK_REM}, fail_rem=${FAIL_REM})"
fi

cases=$((cases + 1))
if [[ "$FAIL_RC" -ne 0 ]] && \
   [[ -f "${FAIL_DIR}/curl_payloads.jsonl" ]] && \
   python3 - "${FAIL_DIR}/curl_payloads.jsonl" "${FAIL_DIR}/stdout.log" "${FAIL_DIR}/stderr.log" <<'PY'
import json, re, sys
payloads_path, out_path, err_path = sys.argv[1:4]
for p in (payloads_path, out_path, err_path):
    raw = open(p, encoding="utf-8").read()
    for leaked in ("synth/Tok+123_abc", "synth/Tok", "Tok", "123_abc"):
        if leaked in raw:
            raise SystemExit(f"secret fragment {leaked!r} leaked in {p}")
bench = None
for ln in open(payloads_path, encoding="utf-8"):
    ln = ln.strip()
    if not ln:
        continue
    msg = json.loads(ln).get("message", "")
    if "stage=benchmark status=failed reason=bundled_runner_nonzero " in msg:
        bench = msg
if not bench:
    raise SystemExit("missing stage=benchmark failure marker")
m = re.search(r'detail=(.*)$', bench)
if not m or not m.group(1):
    raise SystemExit(f"missing non-empty detail= in {bench!r}")
detail = m.group(1)
if len(detail) > 200:
    raise SystemExit(f"detail exceeds 200 chars ({len(detail)})")
if not re.fullmatch(r'[A-Za-z0-9._:=/ -]+', detail):
    raise SystemExit(f"detail contains forbidden chars: {detail!r}")
if "err_a err_b" not in detail:
    raise SystemExit(f"detail missing newline-to-space normalized marker: {detail!r}")
if "token=redacted" not in detail:
    raise SystemExit(f"detail missing active BS_TOKEN redaction marker: {detail!r}")
if "json=redacted" not in detail:
    raise SystemExit(f"detail missing post-tr JSON-escaped BS_TOKEN redaction marker: {detail!r}")
if "end_marker_xyz" not in detail:
    raise SystemExit(f"detail missing runner stderr tail: {detail!r}")
PY
then
  pass "cloud-init.sh emits sanitized <=200-char detail= on runner failure without leaking BS_TOKEN"
else
  fail "cloud-init.sh failure-path detail/redaction check failed (rc=${FAIL_RC})"
fi

cases=$((cases + 1))
if [[ -f "${FAIL_DIR}/curl_payloads.jsonl" ]] && \
   python3 - "${FAIL_DIR}/curl_payloads.jsonl" <<'PY'
import json, sys
found_summary = False
for ln in open(sys.argv[1], encoding="utf-8"):
    ln = ln.strip()
    if not ln:
        continue
    obj = json.loads(ln)
    msg = obj.get("message", "")
    if "emit_stage_failed_summary" in msg:
        raise SystemExit("unexpected emit_stage_failed_summary")
    if "stage=summary status=failed json=" in msg and "runsc_git_clone_ratio_exceeds_6x" in msg:
        if obj.get("level") != "error":
            raise SystemExit(f"expected level=error for failed summary, got {obj.get('level')!r}")
        found_summary = True
if not found_summary:
    raise SystemExit("missing stage=summary status=failed json= payload")
PY
then
  pass "cloud-init.sh emits summary status=failed checkpoint JSON with level=error and without emit_stage_failed_summary"
else
  fail "cloud-init.sh failed to emit summary status=failed checkpoint JSON with level=error"
fi

cases=$((cases + 1))
if [[ -f "${FAIL_DIR}/curl_payloads.jsonl" ]] && \
   grep -q 'stage=checkpoint status=failed reason=emit_stage_failed_baseline' "${FAIL_DIR}/curl_payloads.jsonl" && \
   ! grep -q 'stage=baseline status=failed json=' "${FAIL_DIR}/curl_payloads.jsonl"; then
  pass "cloud-init.sh still refuses status=failed on non-summary data stages (baseline)"
else
  fail "cloud-init.sh failed to reject status=failed on non-summary data stage (baseline)"
fi

MIN_CASES=38
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] case count %d below MIN_CASES %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '[FATAL] accounting mismatch: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'infra/stage0-cpx32-conformance/main.test.sh: FAIL (%d/%d failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'infra/stage0-cpx32-conformance/main.test.sh: PASS (%d/%d)\n' "$passes" "$cases"
