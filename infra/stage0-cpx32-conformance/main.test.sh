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

MIN_CASES=30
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
