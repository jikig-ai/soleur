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
check_re "seed script wraps runtime body in main()" '^main\(\) \{$' "$DIR/cloud-init-seed.sh"
check_re "adopt script wraps runtime body in main()" '^main\(\) \{$' "$DIR/cloud-init-adopt.sh"
check_re "seed script invokes main \"\$@\" at end" '^main "\$@"$' "$DIR/cloud-init-seed.sh"
check_re "adopt script invokes main \"\$@\" at end" '^main "\$@"$' "$DIR/cloud-init-adopt.sh"
check_re "seed script cleanup shreds obj.pkl and cloud-config.txt" '^[[:space:]]*for _f in .*obj\.pkl.*cloud-config\.txt' "$DIR/cloud-init-seed.sh"
check_re "adopt script cleanup shreds obj.pkl and cloud-config.txt" '^[[:space:]]*for _f in .*obj\.pkl.*cloud-config\.txt' "$DIR/cloud-init-adopt.sh"
check_absent_re "cloud-init scripts never enable xtrace or verbose/insecure curl" \
  '^[[:space:]]*set[[:space:]].*(-[a-z]*x|-o[[:space:]]+xtrace)|--verbose|--insecure|^[[:space:]]*curl[[:space:]].*[[:space:]]-[vk]([[:space:]]|$)' "$DIR"/cloud-init-*.sh

# 6. Non-sensitive outputs check (never expose passphrase or tokens)
check_absent_re "outputs.tf never outputs passphrases, private keys, or tokens" 'web1_rehearsal_luks\.result|rehearsal_luks\.result|private_key_pem|betterstack_logs_token|hcloud_token' "$DIR/outputs.tf"

# 7. Rendered syntax checks + real bash execution regression tests for cloud-init-{seed,adopt}.sh
# Canonical copy from plugins/soleur/test/test-helpers.sh (byte-pinned by fixture-dir-operand-assert.test.sh).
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

render_rehearsal_template() {
  local phase="$1" dst="$2" patch_dir="${3:-}" bs_url="${4:-https://s2457081.eu-fsn-3.betterstackdata.com/}"
  local src="$DIR/cloud-init-${phase}.sh"
  python3 - "$src" "$dst" "$phase" "$patch_dir" "$bs_url" <<'PY'
import hashlib, sys

src, dst, phase, patch_dir, bs_url = sys.argv[1:6]
text = open(src, encoding="utf-8").read()

sentinel_hex = "a" * 32
sentinel_body = f"web1-luks-rehearsal run=1000000001 token={sentinel_hex}\n".encode("utf-8")
header_body = b"synthetic-luks-header\n"
exp_header_sha = hashlib.sha256(header_body).hexdigest()
exp_sentinel_sha = hashlib.sha256(sentinel_body).hexdigest()

rendered = (
    text
    .replace("${volume_id}", "12345")
    .replace("${betterstack_ingest_url}", bs_url)
    .replace("${betterstack_logs_token}", "synthTok123_abc")
    .replace("${host_name}", f"soleur-web1-luks-rehearsal-1000000001-{phase}")
    .replace("${run_id}", "1000000001")
    .replace("${luks_passphrase}", "synth-passphrase-for-test-only")
    .replace("${sentinel_hex}", sentinel_hex)
    .replace("${expected_luks_uuid}", "11111111-2222-3333-4444-555555555555")
    .replace("${expected_header_sha256}", exp_header_sha)
    .replace("${expected_sentinel_sha256}", exp_sentinel_sha)
    .replace("$${", "${")
    .replace("%%{", "%{")
)

if patch_dir:
    replacements = [
        ("/var/lib/cloud/instances", f"{patch_dir}/cloud/instances"),
        ("/dev/shm/rehearsal-luks-", f"{patch_dir}/shm/rehearsal-luks-"),
        ("/mnt/data", f"{patch_dir}/mnt"),
        ("/dev/disk/by-id/scsi-0HC_Volume_12345", f"{patch_dir}/dev/vol"),
        ('if [ -b "${DEV}" ]; then', 'if [ -f "${DEV}" ]; then'),
    ]
    for old, new in replacements:
        if old not in rendered:
            raise SystemExit(f"fail-closed render patch: literal {old!r} not found in {src}")
        rendered = rendered.replace(old, new)

with open(dst, "w", encoding="utf-8") as fh:
    fh.write(rendered)
PY
}

for _phase in seed adopt; do
  cases=$((cases + 1))
  _syntax_out="${EXEC_TMP}/syntax-${_phase}.sh"
  if render_rehearsal_template "${_phase}" "${_syntax_out}" "" && bash -n "${_syntax_out}"; then
    pass "cloud-init-${_phase}.sh rendered template passes bash -n"
  else
    fail "cloud-init-${_phase}.sh rendered template failed bash -n"
  fi
done

run_rehearsal_fixture() {
  local phase="$1" mode="$2" out_dir="$3"
  assert_fixture_dir "${out_dir}"
  mkdir -p "${out_dir}/cloud/instances/i-test/scripts" "${out_dir}/shm" "${out_dir}/mnt" "${out_dir}/dev" "${out_dir}/bin"
  printf 'user-data-secret\n' > "${out_dir}/cloud/instances/i-test/user-data.txt"
  printf 'obj-pkl-secret\n' > "${out_dir}/cloud/instances/i-test/obj.pkl"
  printf 'cloud-config-secret\n' > "${out_dir}/cloud/instances/i-test/cloud-config.txt"
  printf 'sibling-script-secret\n' > "${out_dir}/cloud/instances/i-test/scripts/part-002"
  printf 'synthetic-block-device\n' > "${out_dir}/dev/vol"

  if [[ "$phase" == "adopt" ]]; then
    printf 'web1-luks-rehearsal run=1000000001 token=%s\n' "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" > "${out_dir}/mnt/.web1-luks-rehearsal-sentinel"
  fi

  local bs_url="https://s2457081.eu-fsn-3.betterstackdata.com/"
  if [[ "$mode" == "fail_validate" ]]; then
    bs_url="https://example.invalid/"
  fi

  render_rehearsal_template "${phase}" "${out_dir}/cloud/instances/i-test/scripts/part-001" "${out_dir}" "${bs_url}" || return 99
  chmod 0755 "${out_dir}/cloud/instances/i-test/scripts/part-001"

  cat > "${out_dir}/bin/apt-get" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-o" ]]; then shift 2; fi
if [[ "\${1:-}" == "install" ]]; then
  ls -1 "${out_dir}/cloud/instances/i-test" "${out_dir}/cloud/instances/i-test/scripts" > "${out_dir}/apt_seen_files.txt" 2>/dev/null || true
fi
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

  cat > "${out_dir}/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

  if [[ "$phase" == "adopt" ]]; then
    cat > "${out_dir}/bin/blkid" <<'EOF'
#!/usr/bin/env bash
printf 'crypto_LUKS\n'
exit 0
EOF
  else
    cat > "${out_dir}/bin/blkid" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  fi

  cat > "${out_dir}/bin/cryptsetup" <<EOF
#!/usr/bin/env bash
sub="\${1:-}"
shift || true
case "\${sub}" in
  luksFormat)
    keyfile=""
    while [[ \$# -gt 0 ]]; do
      if [[ "\$1" == "--key-file" ]]; then keyfile="\$2"; shift 2; else shift; fi
    done
    [[ -n "\${keyfile}" && -r "\${keyfile}" ]] || exit 1
    exit 0
    ;;
  luksUUID)
    printf '11111111-2222-3333-4444-555555555555\n'
    exit 0
    ;;
  luksHeaderBackup)
    hdr=""
    while [[ \$# -gt 0 ]]; do
      if [[ "\$1" == "--header-backup-file" ]]; then hdr="\$2"; shift 2; else shift; fi
    done
    [[ -n "\${hdr}" ]] || exit 1
    printf 'synthetic-luks-header\n' > "\${hdr}"
    exit 0
    ;;
  open)
    if [[ "${mode}" == "fail_crypt" ]]; then
      exit 1
    fi
    keyfile=""
    while [[ \$# -gt 0 ]]; do
      if [[ "\$1" == "--key-file" ]]; then keyfile="\$2"; shift 2; else shift; fi
    done
    [[ -n "\${keyfile}" && -r "\${keyfile}" ]] || exit 1
    exit 0
    ;;
  close)
    exit 0
    ;;
  *)
    exit 1
    ;;
esac
EOF

  cat > "${out_dir}/bin/mkfs.ext4" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat > "${out_dir}/bin/mount" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat > "${out_dir}/bin/umount" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

  cat > "${out_dir}/bin/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${out_dir}/systemctl_calls.txt"
if [[ -e "${out_dir}/cloud/instances/i-test/scripts/part-001" ]]; then
  printf 'part001_exists=yes\n' > "${out_dir}/systemctl_state.txt"
else
  printf 'part001_exists=no\n' > "${out_dir}/systemctl_state.txt"
fi
exit 0
EOF

  chmod 0755 "${out_dir}/bin/"*
  PATH="${out_dir}/bin:${PATH}" bash "${out_dir}/cloud/instances/i-test/scripts/part-001" > "${out_dir}/stdout.log" 2> "${out_dir}/stderr.log"
}

# Seed happy path + mid-run failure
SEED_OK_DIR="${EXEC_TMP}/seed-ok"
SEED_OK_RC=0
run_rehearsal_fixture "seed" "ok" "${SEED_OK_DIR}" || SEED_OK_RC=$?

cases=$((cases + 1))
if [[ "$SEED_OK_RC" -eq 0 ]] && \
   [[ -f "${SEED_OK_DIR}/curl_payloads.jsonl" ]] && \
   grep -q 'phase=seed run_id=1000000001 stage=start status=started' "${SEED_OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'phase=seed run_id=1000000001 stage=complete status=ok ' "${SEED_OK_DIR}/curl_payloads.jsonl" && \
   [[ -f "${SEED_OK_DIR}/systemctl_calls.txt" ]] && \
   [[ "$(cat "${SEED_OK_DIR}/systemctl_calls.txt")" == "poweroff --no-block" ]] && \
   [[ -f "${SEED_OK_DIR}/systemctl_state.txt" ]] && \
   [[ "$(cat "${SEED_OK_DIR}/systemctl_state.txt")" == "part001_exists=no" ]]; then
  pass "seed happy path executes systemctl poweroff --no-block after cleanup shreds \$0"
else
  fail "seed happy path failed (rc=${SEED_OK_RC}, systemctl=$(cat "${SEED_OK_DIR}/systemctl_calls.txt" 2>/dev/null || echo missing), state=$(cat "${SEED_OK_DIR}/systemctl_state.txt" 2>/dev/null || echo missing))"
fi

cases=$((cases + 1))
if [[ -f "${SEED_OK_DIR}/apt_seen_files.txt" ]] && \
   ! grep -Eq '^(user-data\.txt|obj\.pkl|cloud-config\.txt|part-002)$' "${SEED_OK_DIR}/apt_seen_files.txt" && \
   grep -qx 'part-001' "${SEED_OK_DIR}/apt_seen_files.txt"; then
  pass "seed shreds user-data, obj.pkl, cloud-config.txt, and sibling scripts before apt-get while preserving \$0"
else
  fail "seed pre-apt-get shred order failed (seen=$(tr '\n' ',' < "${SEED_OK_DIR}/apt_seen_files.txt" 2>/dev/null || echo missing))"
fi

SEED_FAIL_DIR="${EXEC_TMP}/seed-fail"
SEED_FAIL_RC=0
run_rehearsal_fixture "seed" "fail_crypt" "${SEED_FAIL_DIR}" || SEED_FAIL_RC=$?

cases=$((cases + 1))
if [[ "$SEED_FAIL_RC" -ne 0 ]] && \
   [[ ! -f "${SEED_FAIL_DIR}/systemctl_calls.txt" ]] && \
   [[ -z "$(find "${SEED_OK_DIR}/cloud/instances/i-test" "${SEED_OK_DIR}/shm" "${SEED_FAIL_DIR}/cloud/instances/i-test" "${SEED_FAIL_DIR}/shm" -type f 2>/dev/null)" ]]; then
  pass "seed leaves zero instance or /dev/shm files on happy-path and mid-run failure exits"
else
  fail "seed exit hygiene failed (fail_rc=${SEED_FAIL_RC})"
fi

# Adopt happy path + mid-run failure
ADOPT_OK_DIR="${EXEC_TMP}/adopt-ok"
ADOPT_OK_RC=0
run_rehearsal_fixture "adopt" "ok" "${ADOPT_OK_DIR}" || ADOPT_OK_RC=$?

cases=$((cases + 1))
if [[ "$ADOPT_OK_RC" -eq 0 ]] && \
   [[ -f "${ADOPT_OK_DIR}/curl_payloads.jsonl" ]] && \
   grep -q 'phase=adopt run_id=1000000001 stage=start status=started profile=primary' "${ADOPT_OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'phase=adopt run_id=1000000001 stage=complete status=ok profile=primary mapper=/dev/mapper/workspaces ' "${ADOPT_OK_DIR}/curl_payloads.jsonl" && \
   grep -q 'luks_uuid_match=true header_sha256_match=true sentinel_sha256_match=true' "${ADOPT_OK_DIR}/curl_payloads.jsonl" && \
   [[ -f "${ADOPT_OK_DIR}/systemctl_calls.txt" ]] && \
   [[ "$(cat "${ADOPT_OK_DIR}/systemctl_calls.txt")" == "poweroff --no-block" ]] && \
   [[ -f "${ADOPT_OK_DIR}/systemctl_state.txt" ]] && \
   [[ "$(cat "${ADOPT_OK_DIR}/systemctl_state.txt")" == "part001_exists=no" ]]; then
  pass "adopt happy path executes systemctl poweroff --no-block after cleanup shreds \$0"
else
  fail "adopt happy path failed (rc=${ADOPT_OK_RC}, systemctl=$(cat "${ADOPT_OK_DIR}/systemctl_calls.txt" 2>/dev/null || echo missing), state=$(cat "${ADOPT_OK_DIR}/systemctl_state.txt" 2>/dev/null || echo missing))"
fi

cases=$((cases + 1))
if [[ -f "${ADOPT_OK_DIR}/apt_seen_files.txt" ]] && \
   ! grep -Eq '^(user-data\.txt|obj\.pkl|cloud-config\.txt|part-002)$' "${ADOPT_OK_DIR}/apt_seen_files.txt" && \
   grep -qx 'part-001' "${ADOPT_OK_DIR}/apt_seen_files.txt"; then
  pass "adopt shreds user-data, obj.pkl, cloud-config.txt, and sibling scripts before apt-get while preserving \$0"
else
  fail "adopt pre-apt-get shred order failed (seen=$(tr '\n' ',' < "${ADOPT_OK_DIR}/apt_seen_files.txt" 2>/dev/null || echo missing))"
fi

ADOPT_FAIL_DIR="${EXEC_TMP}/adopt-fail"
ADOPT_FAIL_RC=0
run_rehearsal_fixture "adopt" "fail_crypt" "${ADOPT_FAIL_DIR}" || ADOPT_FAIL_RC=$?

cases=$((cases + 1))
if [[ "$ADOPT_FAIL_RC" -ne 0 ]] && \
   [[ ! -f "${ADOPT_FAIL_DIR}/systemctl_calls.txt" ]] && \
   [[ -z "$(find "${ADOPT_OK_DIR}/cloud/instances/i-test" "${ADOPT_OK_DIR}/shm" "${ADOPT_FAIL_DIR}/cloud/instances/i-test" "${ADOPT_FAIL_DIR}/shm" -type f 2>/dev/null)" ]]; then
  pass "adopt leaves zero instance or /dev/shm files on happy-path and mid-run failure exits"
else
  fail "adopt exit hygiene failed (fail_rc=${ADOPT_FAIL_RC})"
fi

# Early validation failure hygiene for both seed and adopt
SEED_VAL_DIR="${EXEC_TMP}/seed-val"
SEED_VAL_RC=0
run_rehearsal_fixture "seed" "fail_validate" "${SEED_VAL_DIR}" || SEED_VAL_RC=$?

ADOPT_VAL_DIR="${EXEC_TMP}/adopt-val"
ADOPT_VAL_RC=0
run_rehearsal_fixture "adopt" "fail_validate" "${ADOPT_VAL_DIR}" || ADOPT_VAL_RC=$?

cases=$((cases + 1))
if [[ "$SEED_VAL_RC" -eq 1 ]] && \
   [[ "$ADOPT_VAL_RC" -eq 1 ]] && \
   [[ ! -f "${SEED_VAL_DIR}/systemctl_calls.txt" ]] && \
   [[ ! -f "${ADOPT_VAL_DIR}/systemctl_calls.txt" ]] && \
   ! grep -qi 'unbound variable' "${SEED_VAL_DIR}/stderr.log" "${ADOPT_VAL_DIR}/stderr.log" && \
   [[ -z "$(find "${SEED_VAL_DIR}/cloud/instances/i-test" "${SEED_VAL_DIR}/shm" "${ADOPT_VAL_DIR}/cloud/instances/i-test" "${ADOPT_VAL_DIR}/shm" -type f 2>/dev/null)" ]]; then
  pass "early validation failure shreds all cloud-init artifacts cleanly with zero unbound-variable errors"
else
  fail "early validation failure hygiene failed (seed_rc=${SEED_VAL_RC}, adopt_rc=${ADOPT_VAL_RC})"
fi

MIN_CASES=48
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
