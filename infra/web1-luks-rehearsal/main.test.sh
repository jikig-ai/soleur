#!/usr/bin/env bash
# Per-root content invariant suite for infra/web1-luks-rehearsal/ (Ref #14081, Gate G1 Layer 2).
# Executed automatically by .github/workflows/infra-validation.yml validate job.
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
check_re "R2 backend key is web1-luks-rehearsal/terraform.tfstate" '^[[:space:]]*key[[:space:]]*=[[:space:]]*"web1-luks-rehearsal/terraform\.tfstate"' "$DIR/main.tf"
check_re "R2 backend sets use_lockfile = false" '^[[:space:]]*use_lockfile[[:space:]]*=[[:space:]]*false' "$DIR/main.tf"
check_re "required_version floor is >= 1.10" '^[[:space:]]*required_version[[:space:]]*=[[:space:]]*">= 1\.10"' "$DIR/main.tf"

cases=$((cases + 1))
if [[ -f "$DIR/.pr-plan-skip" && -s "$DIR/.pr-plan-skip" ]]; then
  pass ".pr-plan-skip sentinel exists and is non-empty regular file"
else
  fail ".pr-plan-skip sentinel missing or empty"
fi

# 2. Structural isolation invariants (zero prod network, inline network, Doppler, Cloudflare, firewall apply_to, prod volume)
check_absent_re "Zero forbidden prod network/placement/firewall-attachment/doppler/cloudflare resources or data" \
  '^[[:space:]]*(resource|data)[[:space:]]+"(hcloud_server_network|hcloud_network|hcloud_network_subnet|hcloud_placement_group|hcloud_firewall_attachment|doppler_|cloudflare_)' "$DIR"/*.tf
check_absent_re "Zero doppler or cloudflare provider blocks" '^[[:space:]]*provider[[:space:]]+"(doppler|cloudflare)"' "$DIR"/*.tf
check_absent_re "Zero inline network or placement_group_id or firewall apply_to blocks" '^[[:space:]]*(network[[:space:]]*\{|placement_group_id[[:space:]]*=|apply_to[[:space:]]*\{)' "$DIR"/*.tf
check_absent_re "Zero workspaces_luks resource/variable references" '(hcloud_volume|hcloud_volume_attachment)\.workspaces_luks|prd_workspaces_luks|soleur-web-platform-data-luks' "$DIR"/*.tf "$DIR"/cloud-init-*.sh
check_absent_re "Zero production placement group or prod server references" 'soleur-web-spread|soleur-web-platform([^a-z0-9-]|$)|soleur-web-2' "$DIR"/*.tf "$DIR"/cloud-init-*.sh
check_absent_re "Zero inbound firewall rules" '^[[:space:]]*direction[[:space:]]*=[[:space:]]*"in"' "$DIR"/*.tf
check_absent_re "Zero standalone hcloud_primary_ip resources (ephemeral server IPv4 avoids auto_delete detach drift)" '^[[:space:]]*resource[[:space:]]+"hcloud_primary_ip"' "$DIR"/*.tf

# 3. Critical LUKS rehearsal & attachment settings (anchored at statement start)
check_re "rehearsal volume pins format = null" '^[[:space:]]*format[[:space:]]*=[[:space:]]*null' "$DIR/rehearsal.tf"
check_re "rehearsal volume pins delete_protection = false" '^[[:space:]]*delete_protection[[:space:]]*=[[:space:]]*false' "$DIR/rehearsal.tf"
check_re "rehearsal volume attachment pins automount = false" '^[[:space:]]*automount[[:space:]]*=[[:space:]]*false' "$DIR/rehearsal.tf"
check_re "rehearsal prefix carries load-bearing trailing hyphen" '^[[:space:]]*rehearsal_prefix[[:space:]]*=[[:space:]]*"soleur-web1-luks-rehearsal-"' "$DIR/main.tf"
check_re "NTE cap pinned to 10.00 EUR" '^[[:space:]]*nte_cap_eur[[:space:]]*=[[:space:]]*10\.00' "$DIR/main.tf"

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
if 'version     = "1.63.0"' not in a:
    raise SystemExit("rehearsal lockfile must pin hcloud 1.63.0")
if a != b:
    raise SystemExit("hcloud lockfile stanza diverges from apps/web-platform/infra/.terraform.lock.hcl")
PY
then
  pass "hetznercloud/hcloud 1.63.0 lockfile stanza matches apps/web-platform/infra/.terraform.lock.hcl verbatim"
else
  fail "hetznercloud/hcloud lockfile stanza parity check failed"
fi

# 5. Cloud-init template hygiene and anchored adopt invariant checks
check_re "seed script pins BS_URL_PINNED" '^readonly BS_URL_PINNED="https://s2457081\.eu-fsn-3\.betterstackdata\.com/"$' "$DIR/cloud-init-seed.sh"
check_re "adopt script pins BS_URL_PINNED" '^readonly BS_URL_PINNED="https://s2457081\.eu-fsn-3\.betterstackdata\.com/"$' "$DIR/cloud-init-adopt.sh"
check_re "seed script passes Better Stack token via curl -K - stdin" '^[[:space:]]*-K -([[:space:]]|\\|$)' "$DIR/cloud-init-seed.sh"
check_re "adopt script passes Better Stack token via curl -K - stdin" '^[[:space:]]*-K -([[:space:]]|\\|$)' "$DIR/cloud-init-adopt.sh"
check_re "seed script shreds temporary key and cloud-init files" '^[[:space:]]*shred -u ' "$DIR/cloud-init-seed.sh"
check_re "adopt script shreds temporary key and cloud-init files" '^[[:space:]]*shred -u ' "$DIR/cloud-init-adopt.sh"
check_re "adopt script pins primary profile" '^LUKS_MONITOR_PROFILE="primary"$' "$DIR/cloud-init-adopt.sh"
check_re "adopt script checks findmnt for zero automount" 'findmnt -rn -S ' "$DIR/cloud-init-adopt.sh"
check_re "adopt script checks blkid TYPE == crypto_LUKS" 'blkid -o value -s TYPE ' "$DIR/cloud-init-adopt.sh"
check_re "adopt script checks cryptsetup luksUUID" 'cryptsetup luksUUID ' "$DIR/cloud-init-adopt.sh"
check_re "adopt script checks cryptsetup luksHeaderBackup + sha256sum" 'cryptsetup luksHeaderBackup ' "$DIR/cloud-init-adopt.sh"
check_re "seed script carries xtrace credential refusal preamble" '^case "\$-" in$' "$DIR/cloud-init-seed.sh"
check_re "adopt script carries xtrace credential refusal preamble" '^case "\$-" in$' "$DIR/cloud-init-adopt.sh"
check_absent_re "cloud-init scripts never enable xtrace or verbose/insecure curl" \
  '^[[:space:]]*set[[:space:]].*(-[a-z]*x|-o[[:space:]]+xtrace)|--verbose|--insecure|^[[:space:]]*curl[[:space:]].*[[:space:]]-[vk]([[:space:]]|$)' "$DIR"/cloud-init-*.sh

# 6. Non-sensitive outputs check (never expose passphrase or tokens)
check_absent_re "outputs.tf never outputs passphrases, private keys, or tokens" 'web1_rehearsal_luks\.result|rehearsal_luks\.result|private_key_pem|betterstack_logs_token|hcloud_token' "$DIR/outputs.tf"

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
  printf 'infra/web1-luks-rehearsal/main.test.sh: FAIL (%d/%d failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'infra/web1-luks-rehearsal/main.test.sh: PASS (%d/%d)\n' "$passes" "$cases"
