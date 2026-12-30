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
check_re "seed script cleanup shreds obj.pkl and cloud-config.txt" '(obj\.pkl.*cloud-config\.txt|cloud-config\.txt.*obj\.pkl)' "$DIR/cloud-init-seed.sh"
check_re "adopt script cleanup shreds obj.pkl and cloud-config.txt" '(obj\.pkl.*cloud-config\.txt|cloud-config\.txt.*obj\.pkl)' "$DIR/cloud-init-adopt.sh"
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

readonly FIXTURE_RUN_ID="1000000001"
readonly FIXTURE_VOLUME_ID="12345"
readonly FIXTURE_SENTINEL_HEX="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
readonly FIXTURE_LUKS_UUID="11111111-2222-3333-4444-555555555555"
readonly FIXTURE_HEADER_BODY="synthetic-luks-header"
readonly FIXTURE_BS_URL="https://s2457081.eu-fsn-3.betterstackdata.com/"
FIXTURE_HEADER_SHA="$(printf '%s\n' "${FIXTURE_HEADER_BODY}" | sha256sum | awk '{print $1}')"
FIXTURE_SENTINEL_SHA="$(printf 'web1-luks-rehearsal run=%s token=%s\n' "${FIXTURE_RUN_ID}" "${FIXTURE_SENTINEL_HEX}" | sha256sum | awk '{print $1}')"

render_rehearsal_template() {
  local phase="$1" dst="$2" patch_dir="${3:-}" bs_url="${4:-${FIXTURE_BS_URL}}"
  local src="$DIR/cloud-init-${phase}.sh"
  python3 - "$src" "$dst" "$phase" "$patch_dir" "$bs_url" \
    "${FIXTURE_VOLUME_ID}" "${FIXTURE_RUN_ID}" "${FIXTURE_SENTINEL_HEX}" \
    "${FIXTURE_LUKS_UUID}" "${FIXTURE_HEADER_SHA}" "${FIXTURE_SENTINEL_SHA}" <<'PY'
import re, sys

(
    src, dst, phase, patch_dir, bs_url,
    vol_id, run_id, sentinel_hex, luks_uuid, exp_header_sha, exp_sentinel_sha,
) = sys.argv[1:12]
text = open(src, encoding="utf-8").read()

tf_vars = {
    "volume_id": vol_id,
    "betterstack_ingest_url": bs_url,
    "betterstack_logs_token": "synthTok123_abc",
    "host_name": f"soleur-web1-luks-rehearsal-{run_id}-{phase}",
    "run_id": run_id,
    "luks_passphrase": "synth-passphrase-for-test-only",
    "sentinel_hex": sentinel_hex,
    "expected_luks_uuid": luks_uuid,
    "expected_header_sha256": exp_header_sha,
    "expected_sentinel_sha256": exp_sentinel_sha,
}

# Single-pass Terraform templatefile() emulation: unescape $${ / %%{ atomically and fail closed
# on any unknown single ${...} interpolation or unescaped %{ directive.
TOKEN_RE = re.compile(r'\$\$\{|%%\{|\$\{([A-Za-z0-9_]+)\}|%\{')

def _sub(match):
    tok = match.group(0)
    if tok == "$${":
        return "${"
    if tok == "%%{":
        return "%{"
    if tok == "%{":
        raise SystemExit(f"unexpected unescaped Terraform directive in {src}")
    key = match.group(1)
    if key not in tf_vars:
        raise SystemExit(f"unknown Terraform variable ${{{key}}} in {src}")
    return tf_vars[key]

rendered = TOKEN_RE.sub(_sub, text)

if patch_dir:
    replacements = [
        ("/var/lib/cloud/instances", f"{patch_dir}/cloud/instances"),
        ("/dev/shm/rehearsal-luks-", f"{patch_dir}/shm/rehearsal-luks-"),
        ("/mnt/data", f"{patch_dir}/mnt"),
        (f"/dev/disk/by-id/scsi-0HC_Volume_{vol_id}", f"{patch_dir}/dev/vol"),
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
    printf 'web1-luks-rehearsal run=%s token=%s\n' "${FIXTURE_RUN_ID}" "${FIXTURE_SENTINEL_HEX}" > "${out_dir}/mnt/.web1-luks-rehearsal-sentinel"
  fi

  local bs_url="${FIXTURE_BS_URL}"
  if [[ "$mode" == "fail_validate" ]]; then
    bs_url="https://example.invalid/"
  fi

  render_rehearsal_template "${phase}" "${out_dir}/cloud/instances/i-test/scripts/part-001" "${out_dir}" "${bs_url}" || return 99
  chmod 0755 "${out_dir}/cloud/instances/i-test/scripts/part-001"

  cat > "${out_dir}/bin/apt-get" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-o" ]]; then shift 2; fi
if [[ "\${1:-}" == "install" ]]; then
  find "${out_dir}/cloud/instances/i-test" -type f 2>/dev/null | sort > "${out_dir}/apt_seen_files.txt"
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

  local _noop
  for _noop in findmnt mkfs.ext4 mount umount; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "${out_dir}/bin/${_noop}"
  done

  if [[ "$phase" == "adopt" ]]; then
    printf '#!/usr/bin/env bash\nprintf '\''crypto_LUKS\\n'\''\nexit 0\n' > "${out_dir}/bin/blkid"
  else
    printf '#!/usr/bin/env bash\nexit 0\n' > "${out_dir}/bin/blkid"
  fi

  cat > "${out_dir}/bin/cryptsetup" <<EOF
#!/usr/bin/env bash
sub="\${1:-}"
shift || true
case "\${sub}" in
  luksFormat|open)
    if [[ "\${sub}" == "open" && "${mode}" == "fail_crypt" ]]; then
      exit 1
    fi
    keyfile=""
    while [[ \$# -gt 0 ]]; do
      if [[ "\$1" == "--key-file" ]]; then keyfile="\$2"; shift 2; else shift; fi
    done
    [[ -n "\${keyfile}" && -r "\${keyfile}" ]] || exit 1
    exit 0
    ;;
  luksUUID)
    printf '%s\n' "${FIXTURE_LUKS_UUID}"
    exit 0
    ;;
  luksHeaderBackup)
    hdr=""
    while [[ \$# -gt 0 ]]; do
      if [[ "\$1" == "--header-backup-file" ]]; then hdr="\$2"; shift 2; else shift; fi
    done
    [[ -n "\${hdr}" ]] || exit 1
    printf '%s\n' "${FIXTURE_HEADER_BODY}" > "\${hdr}"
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

  cat > "${out_dir}/bin/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${out_dir}/systemctl_calls.txt"
p001="no"
if [[ -e "${out_dir}/cloud/instances/i-test/scripts/part-001" ]]; then
  p001="yes"
fi
shm_count="\$(find "${out_dir}/shm" -type f 2>/dev/null | wc -l | tr -d '[:space:]')"
printf 'part001_exists=%s shm_files=%s\n' "\${p001}" "\${shm_count}" > "${out_dir}/systemctl_state.txt"
exit 0
EOF

  chmod 0755 "${out_dir}/bin/"*
  PATH="${out_dir}/bin:${PATH}" bash "${out_dir}/cloud/instances/i-test/scripts/part-001" > "${out_dir}/stdout.log" 2> "${out_dir}/stderr.log"
}

for _phase in seed adopt; do
  _ok_dir="${EXEC_TMP}/${_phase}-ok"
  _ok_rc=0
  run_rehearsal_fixture "${_phase}" "ok" "${_ok_dir}" || _ok_rc=$?

  if [[ "${_phase}" == "seed" ]]; then
    _start_re="phase=seed run_id=${FIXTURE_RUN_ID} stage=start status=started"
    _complete_re="phase=seed run_id=${FIXTURE_RUN_ID} stage=complete status=ok attach_seconds=[0-9]+ automount_observed=false luks_uuid=${FIXTURE_LUKS_UUID} header_sha256=${FIXTURE_HEADER_SHA} sentinel_sha256=${FIXTURE_SENTINEL_SHA}"
  else
    _start_re="phase=adopt run_id=${FIXTURE_RUN_ID} stage=start status=started profile=primary"
    _complete_re="phase=adopt run_id=${FIXTURE_RUN_ID} stage=complete status=ok profile=primary mapper=/dev/mapper/workspaces attach_seconds=[0-9]+ automount_observed=false blkid_type=crypto_LUKS luks_uuid_match=true header_sha256_match=true sentinel_sha256_match=true"
  fi

  cases=$((cases + 1))
  if [[ "$_ok_rc" -eq 0 ]] && \
     [[ -f "${_ok_dir}/curl_payloads.jsonl" ]] && \
     grep -Eq "${_start_re}" "${_ok_dir}/curl_payloads.jsonl" && \
     grep -Eq "${_complete_re}" "${_ok_dir}/curl_payloads.jsonl" && \
     [[ -f "${_ok_dir}/systemctl_calls.txt" ]] && \
     [[ "$(cat "${_ok_dir}/systemctl_calls.txt")" == "poweroff --no-block" ]] && \
     [[ -f "${_ok_dir}/systemctl_state.txt" ]] && \
     [[ "$(cat "${_ok_dir}/systemctl_state.txt")" == "part001_exists=no shm_files=0" ]]; then
    pass "${_phase} happy path executes systemctl poweroff --no-block after cleanup shreds \$0 and /dev/shm"
  else
    fail "${_phase} happy path failed (rc=${_ok_rc}, systemctl=$(cat "${_ok_dir}/systemctl_calls.txt" 2>/dev/null || echo missing), state=$(cat "${_ok_dir}/systemctl_state.txt" 2>/dev/null || echo missing))"
  fi

  cases=$((cases + 1))
  if [[ -f "${_ok_dir}/apt_seen_files.txt" ]] && \
     [[ "$(cat "${_ok_dir}/apt_seen_files.txt")" == "${_ok_dir}/cloud/instances/i-test/scripts/part-001" ]]; then
    pass "${_phase} shreds user-data, obj.pkl, cloud-config.txt, and sibling scripts before apt-get while preserving \$0"
  else
    fail "${_phase} pre-apt-get shred order failed (seen=$(tr '\n' ',' < "${_ok_dir}/apt_seen_files.txt" 2>/dev/null || echo missing))"
  fi

  _fail_dir="${EXEC_TMP}/${_phase}-fail"
  _fail_rc=0
  run_rehearsal_fixture "${_phase}" "fail_crypt" "${_fail_dir}" || _fail_rc=$?

  cases=$((cases + 1))
  if [[ "$_fail_rc" -eq 1 ]] && \
     [[ -f "${_fail_dir}/curl_payloads.jsonl" ]] && \
     grep -q "phase=${_phase} run_id=${FIXTURE_RUN_ID} stage=open status=failed reason=luks_open_failed" "${_fail_dir}/curl_payloads.jsonl" && \
     [[ ! -f "${_fail_dir}/systemctl_calls.txt" ]] && \
     [[ -z "$(find "${_ok_dir}/cloud/instances/i-test" "${_ok_dir}/shm" "${_fail_dir}/cloud/instances/i-test" "${_fail_dir}/shm" -type f 2>/dev/null)" ]]; then
    pass "${_phase} leaves zero instance or /dev/shm files on happy-path and mid-run failure exits"
  else
    fail "${_phase} exit hygiene failed (fail_rc=${_fail_rc})"
  fi
done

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
   grep -q 'refusing — ingest URL or host label does not match pinned contract' "${SEED_VAL_DIR}/stderr.log" && \
   grep -q 'refusing — ingest URL or host label does not match pinned contract' "${ADOPT_VAL_DIR}/stderr.log" && \
   [[ ! -f "${SEED_VAL_DIR}/curl_payloads.jsonl" && ! -f "${ADOPT_VAL_DIR}/curl_payloads.jsonl" ]] && \
   [[ ! -f "${SEED_VAL_DIR}/apt_seen_files.txt" && ! -f "${ADOPT_VAL_DIR}/apt_seen_files.txt" ]] && \
   [[ ! -f "${SEED_VAL_DIR}/systemctl_calls.txt" && ! -f "${ADOPT_VAL_DIR}/systemctl_calls.txt" ]] && \
   ! grep -qi 'unbound variable' "${SEED_VAL_DIR}/stderr.log" "${ADOPT_VAL_DIR}/stderr.log" && \
   [[ -z "$(find "${SEED_VAL_DIR}/cloud/instances/i-test" "${SEED_VAL_DIR}/shm" "${ADOPT_VAL_DIR}/cloud/instances/i-test" "${ADOPT_VAL_DIR}/shm" -type f 2>/dev/null)" ]]; then
  pass "early validation failure shreds all cloud-init artifacts cleanly before main() with zero unbound-variable errors"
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
