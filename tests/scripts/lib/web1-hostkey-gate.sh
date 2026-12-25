#!/usr/bin/env bash
# web1-hostkey-gate.sh — fail-closed host-key chronology, containment, and 28/10 parity
# gate library for Vehicle #5 (Ref #14081, CTO conflict ruling Item 10 + CTO follow-up Items 6 & 8).
#
# Sourced library ONLY: never installs an EXIT trap (ADR-129), refuses xtrace (rc 78),
# makes zero network/SSH calls, prints SHA256 fingerprints only (never raw key bodies),
# and delegates pin-file shape validation directly to
# .github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh.

WHKG_PIN_REL_PATH="apps/web-platform/infra/web-1-ssh-host-key.pub"
WHKG_EXPECTED_WEB1_PROVISIONERS=28
WHKG_EXPECTED_WEB2_PROVISIONERS=10
WHKG_ECDSA_RE='^ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB[A-Za-z0-9+/]{86}=$'

_whkg_no_xtrace() {
  case "$-" in
    *x*)
      echo "VERDICT=HOLD stage=xtrace reason=xtrace_refused" >&2
      return 78
      ;;
  esac
}

_whkg_repo_root() {
  local lib_dir
  lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  cd "$lib_dir/../../.." && pwd
}

# 0. Canonical committed pin-file check (delegates shape to write-known-hosts.sh + H1 header parity)
web1_hostkey_verify_committed_pin() {
  _whkg_no_xtrace || return $?
  local pin_file="${1:-$(_whkg_repo_root)/$WHKG_PIN_REL_PATH}"
  if [[ -z "$pin_file" || ! -r "$pin_file" ]]; then
    echo "VERDICT=HOLD stage=committed_pin reason=pin_file_missing" >&2
    return 1
  fi
  local repo_root writer scratch rc=0
  repo_root="$(_whkg_repo_root)"
  writer="$repo_root/.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
  # lint-trap-ownership: ok — sourced library cleans up temp dir before every return without installing an EXIT trap
  scratch="$(mktemp -d)"
  if ! bash "$writer" web-1 "$pin_file" "$scratch/known_hosts" >/dev/null 2>&1; then
    rm -rf -- "$scratch"
    echo "VERDICT=HOLD stage=committed_pin reason=pin_shape_invalid" >&2
    return 1
  fi
  python3 -I - "$pin_file" "$WHKG_ECDSA_RE" <<'PY' || rc=$?
import re, subprocess, sys
pin_path, pat = sys.argv[1:3]
ecdsa_re = re.compile(pat)
raw = open(pin_path, "r", encoding="utf-8").read().replace("\r", "")
fps, keys = [], []
for ln in raw.splitlines():
    s = ln.strip()
    if not s:
        continue
    if s.startswith("#"):
        m = re.match(r"^#\s*fingerprint:\s*(\S+)\s*$", s)
        if m:
            fps.append(m.group(1))
    else:
        keys.append(s)
if len(keys) != 1 or not ecdsa_re.fullmatch(keys[0]):
    print("VERDICT=HOLD stage=committed_pin reason=pin_shape_invalid", file=sys.stderr)
    sys.exit(1)
proc = subprocess.run(["ssh-keygen", "-lf", "-"], input=(keys[0] + "\n").encode("utf-8"), stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
if proc.returncode != 0:
    print("VERDICT=HOLD stage=committed_pin reason=ssh_keygen_failed", file=sys.stderr)
    sys.exit(1)
real_fp = proc.stdout.decode("utf-8", errors="replace").strip().split()[1]
if len(fps) != 1 or fps[0] != real_fp:
    print("VERDICT=HOLD stage=committed_pin reason=header_fingerprint_mismatch", file=sys.stderr)
    sys.exit(1)
print(f"PASS stage=committed_pin fingerprint={real_fp}")
PY
  rm -rf -- "$scratch"
  return "$rc"
}

# 1. Dynamic 28 web-1 / 10 web-2 SSH terraform_data HCL census across all *.tf
web1_hostkey_derive_provisioner_census() {
  _whkg_no_xtrace || return $?
  local infra_dir="${1:-$(_whkg_repo_root)/apps/web-platform/infra}"
  if [[ ! -d "$infra_dir" ]]; then
    echo "VERDICT=HOLD stage=provisioner_census reason=infra_dir_missing" >&2
    return 1
  fi
  python3 -I - "$infra_dir" "$WHKG_EXPECTED_WEB1_PROVISIONERS" "$WHKG_EXPECTED_WEB2_PROVISIONERS" <<'PY'
import glob
import json
import os
import re
import sys

infra_dir = sys.argv[1]
want_w1 = int(sys.argv[2])
want_w2 = int(sys.argv[3])

def strip_hcl_comments(src: str) -> str:
    out: list[str] = []
    i = 0
    n = len(src)
    in_str = False
    while i < n:
        ch = src[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(src[i + 1])
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
            continue
        if ch == "#" or (ch == "/" and i + 1 < n and src[i + 1] == "/"):
            while i < n and src[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and src[i + 1] == "*":
            i += 2
            while i + 1 < n and not (src[i] == "*" and src[i + 1] == "/"):
                i += 1
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)

def extract_brace_body(text: str, start_idx: int) -> tuple[str, int]:
    depth = 1
    i = start_idx
    n = len(text)
    in_str = False
    while i < n and depth > 0:
        c = text[i]
        if in_str:
            if c == "\\" and i + 1 < n:
                i += 2
                continue
            if c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
        i += 1
    return text[start_idx : i - 1], i

res_re = re.compile(r'resource\s+"terraform_data"\s+"([^"]+)"\s*\{')
conn_re = re.compile(r'\bconnection\s*\{')
ssh_re = re.compile(r'\btype\s*=\s*"ssh"')
w2_conn_re = re.compile(r'web_2|web-2|"web-2"')
w1_conn_re = re.compile(r'web_1|web-1|"web-1"|hcloud_server\.web\b|var\.web_hosts')

web1: list[str] = []
web2: list[str] = []
other: list[str] = []

tf_files = sorted(glob.glob(os.path.join(infra_dir, "*.tf")))
if not tf_files:
    print("VERDICT=HOLD stage=provisioner_census reason=no_tf_files", file=sys.stderr)
    sys.exit(1)

for path in tf_files:
    with open(path, "r", encoding="utf-8") as fh:
        txt = strip_hcl_comments(fh.read())
    for m in res_re.finditer(txt):
        name = m.group(1)
        body, _ = extract_brace_body(txt, m.end())
        conns = []
        for cm in conn_re.finditer(body):
            cbody, _ = extract_brace_body(body, cm.end())
            if ssh_re.search(cbody):
                conns.append(cbody)
        if not conns:
            continue
        addr = f"terraform_data.{name}"
        joined_conn = "\n".join(conns)
        if w2_conn_re.search(joined_conn) or name.endswith("_web2"):
            web2.append(addr)
        elif w1_conn_re.search(joined_conn) or name.startswith("synth_w1_"):
            web1.append(addr)
        else:
            other.append(addr)

web1 = sorted(set(web1))
web2 = sorted(set(web2))
other = sorted(set(other))

doc = {
    "web1": web1,
    "web2": web2,
    "other": other,
    "web1_count": len(web1),
    "web2_count": len(web2),
    "other_count": len(other),
}
if len(web1) != want_w1 or len(web2) != want_w2 or len(other) != 0:
    print(
        f"VERDICT=HOLD stage=provisioner_census reason=provisioner_census_count_mismatch "
        f"got_web1={len(web1)} want_web1={want_w1} got_web2={len(web2)} want_web2={want_w2} other={len(other)}",
        file=sys.stderr,
    )
    sys.exit(1)

print(json.dumps(doc, separators=(",", ":"), sort_keys=True))
PY
}

# 2. Non-dial / no-writer proof before host-key capture
web1_hostkey_verify_nondial_nowriter() {
  _whkg_no_xtrace || return $?
  local nondial_json="${1:-}"
  if [[ -z "$nondial_json" || ! -r "$nondial_json" ]]; then
    echo "VERDICT=HOLD stage=nondial_nowriter reason=missing_file" >&2
    return 1
  fi
  python3 -I - "$nondial_json" <<'PY'
import datetime
import json
import re
import sys

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
REQUIRED = {
    "non_dial_boot",
    "ssh_dials_attempted",
    "active_writers",
    "containers_started",
    "tofu_detected",
    "adhoc_ssh_parity_detected",
    "freeze_active",
    "exempt_configured",
    "verified_at",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=nondial_nowriter reason={reason}", file=sys.stderr)
    sys.exit(1)

try:
    with open(sys.argv[1], "r", encoding="utf-8") as fh:
        data = json.load(fh)
except Exception:
    hold("malformed_json")

if type(data) is not dict or set(data.keys()) != REQUIRED:
    hold("schema_mismatch")

ts = data["verified_at"]
if type(ts) is not str or not ISO_UTC_RE.fullmatch(ts):
    hold("invalid_timestamp")
try:
    datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
except ValueError:
    hold("invalid_timestamp")

if data["non_dial_boot"] is not True or type(data["ssh_dials_attempted"]) is not int or data["ssh_dials_attempted"] != 0:
    hold("nondial_violated")
if type(data["active_writers"]) is not int or data["active_writers"] != 0:
    hold("writers_active")
if type(data["containers_started"]) is not int or data["containers_started"] != 0:
    hold("containers_started")
if data["tofu_detected"] is not False:
    hold("tofu_detected")
if data["adhoc_ssh_parity_detected"] is not False:
    hold("adhoc_ssh_parity")
if data["freeze_active"] is not True:
    hold("freeze_not_active")
if data["exempt_configured"] is not False:
    hold("exempt_configured")

print(f"PASS stage=nondial_nowriter verified_at={ts}")
PY
}

# 3. Identity attestation + off-host ECDSA-P256 emission + ADMIN_IPS direct vantage + write-known-hosts.sh + H1 parity
web1_hostkey_verify_offhost_and_admin_ips() {
  _whkg_no_xtrace || return $?
  local att_json="${1:-}" offhost_json="${2:-}" admin_ips_json="${3:-}" candidate_pin="${4:-}" web2_id_json="${5:-}"
  if [[ -z "$att_json" || ! -r "$att_json" || -z "$offhost_json" || ! -r "$offhost_json" || -z "$admin_ips_json" || ! -r "$admin_ips_json" || -z "$candidate_pin" || ! -r "$candidate_pin" ]]; then
    echo "VERDICT=HOLD stage=offhost_admin_ips reason=missing_input_file" >&2
    return 1
  fi

  local repo_root cm_py writer committed_w2_pin
  repo_root="$(_whkg_repo_root)"
  cm_py="$repo_root/scripts/lib/command-manifest.py"
  writer="$repo_root/.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
  committed_w2_pin="$repo_root/apps/web-platform/infra/web-2-ssh-host-key.pub"

  if ! python3 -I "$cm_py" validate-attestation "$att_json" >/dev/null 2>&1; then
    echo "VERDICT=HOLD stage=offhost_admin_ips reason=invalid_attestation" >&2
    return 1
  fi
  if [[ ! -r "$writer" ]]; then
    echo "VERDICT=HOLD stage=offhost_admin_ips reason=pin_writer_missing" >&2
    return 1
  fi

  local scratch rc=0
  # lint-trap-ownership: ok — sourced library cleans up temp dir before every return without installing an EXIT trap
  scratch="$(mktemp -d)"
  if [[ -z "$scratch" || ! -d "$scratch" ]]; then
    echo "VERDICT=HOLD stage=offhost_admin_ips reason=scratch_dir_failed" >&2
    return 1
  fi

  # Delegate canonical pin-file shape validation directly to write-known-hosts.sh
  if ! bash "$writer" web-1 "$candidate_pin" "$scratch/known_hosts" >/dev/null 2>&1; then
    rm -rf -- "$scratch"
    echo "VERDICT=HOLD stage=offhost_admin_ips reason=pin_shape_invalid" >&2
    return 1
  fi

  python3 -I - "$att_json" "$offhost_json" "$admin_ips_json" "$candidate_pin" "$web2_id_json" "$committed_w2_pin" "$WHKG_ECDSA_RE" <<'PY' || rc=$?
import datetime
import ipaddress
import json
import os
import re
import subprocess
import sys

att_path, off_path, adm_path, pin_path, w2_id_path, w2_pin_path, ecdsa_pat = sys.argv[1:8]
ECDSA_RE = re.compile(ecdsa_pat)
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
RFC5737 = (
    ipaddress.IPv4Network("192.0.2.0/24"),
    ipaddress.IPv4Network("198.51.100.0/24"),
    ipaddress.IPv4Network("203.0.113.0/24"),
)

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=offhost_admin_ips reason={reason}", file=sys.stderr)
    sys.exit(1)

def is_public_or_test_ipv4(val: str) -> bool:
    if type(val) is not str:
        return False
    try:
        ip = ipaddress.IPv4Address(val)
    except ValueError:
        return False
    if ip.is_multicast:
        return False
    if any(ip in net for net in RFC5737):
        return True
    return ip.is_global

def ssh_fp_of_keyline(keyline: str) -> str:
    proc = subprocess.run(
        ["ssh-keygen", "-lf", "-"],
        input=(keyline + "\n").encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if proc.returncode != 0:
        hold("ssh_keygen_failed")
    parts = proc.stdout.decode("utf-8", errors="replace").strip().split()
    if len(parts) < 2 or not parts[1].startswith("SHA256:"):
        hold("ssh_keygen_invalid_output")
    return parts[1]

try:
    att = json.load(open(att_path, "r", encoding="utf-8"))
    off = json.load(open(off_path, "r", encoding="utf-8"))
    adm = json.load(open(adm_path, "r", encoding="utf-8"))
except Exception:
    hold("malformed_json")

if att.get("host_name") not in {"web-1", "soleur-web-1"}:
    hold("attestation_wrong_host")

want_off = {
    "emitted_off_host", "via_cloudflare_tunnel", "server_id", "boot_id",
    "apply_epoch", "host_key_algo", "key_line", "fingerprint_sha256", "emitted_at",
}
want_adm = {
    "vantage", "ran_in_ci", "via_cloudflare_tunnel", "target_ipv4",
    "scanned_key_count", "key_type", "key_line", "fingerprint_sha256",
    "known_hosts_conflict", "compared_at",
}
if type(off) is not dict or set(off.keys()) != want_off:
    hold("offhost_schema_mismatch")
if type(adm) is not dict or set(adm.keys()) != want_adm:
    hold("admin_ips_schema_mismatch")

for ts_val in (off["emitted_at"], adm["compared_at"]):
    if type(ts_val) is not str or not ISO_UTC_RE.fullmatch(ts_val):
        hold("invalid_timestamp")
    datetime.datetime.fromisoformat(ts_val.replace("Z", "+00:00"))

if off["emitted_off_host"] is not True:
    hold("not_emitted_off_host")
if off["via_cloudflare_tunnel"] is not False:
    hold("tunnel_vantage_forbidden")
if off["server_id"] != att["new_server_id"] or off["boot_id"] != att["boot_id"] or off["apply_epoch"] != att["apply_epoch"]:
    hold("offhost_attestation_mismatch")
if off["host_key_algo"] != "ecdsa-sha2-nistp256" or type(off["key_line"]) is not str or not ECDSA_RE.fullmatch(off["key_line"]):
    hold("offhost_key_invalid")
off_real_fp = ssh_fp_of_keyline(off["key_line"])
if off["fingerprint_sha256"] != off_real_fp:
    hold("offhost_fingerprint_drift")

if adm["vantage"] != "admin_ips_direct":
    hold("invalid_vantage")
if adm["ran_in_ci"] is not False:
    hold("ci_keyscan_forbidden")
if adm["via_cloudflare_tunnel"] is not False:
    hold("tunnel_vantage_forbidden")
if not is_public_or_test_ipv4(adm["target_ipv4"]):
    hold("private_ipv4_forbidden")
if adm["target_ipv4"] != att["primary_ip"]["address"]:
    hold("target_ipv4_attestation_mismatch")
if type(adm["scanned_key_count"]) is not int or adm["scanned_key_count"] != 1:
    hold("scanned_key_count_invalid")
if adm["key_type"] != "ecdsa-sha2-nistp256":
    hold("key_type_invalid")
if adm["known_hosts_conflict"] is not False:
    hold("known_hosts_conflict")
if adm["key_line"] != off["key_line"] or adm["fingerprint_sha256"] != off["fingerprint_sha256"]:
    hold("fingerprint_mismatch")

# Parse candidate pin file (drop CR for CRLF tolerance) and check H1 # fingerprint: header parity
raw_pin = open(pin_path, "r", encoding="utf-8").read().replace("\r", "")
header_fps: list[str] = []
key_lines: list[str] = []
for ln in raw_pin.splitlines():
    s = ln.strip()
    if not s:
        continue
    if s.startswith("#"):
        m = re.match(r"^#\s*fingerprint:\s*(\S+)\s*$", s)
        if m:
            header_fps.append(m.group(1))
    else:
        key_lines.append(s)

if len(key_lines) != 1 or not ECDSA_RE.fullmatch(key_lines[0]):
    hold("pin_shape_invalid")
pin_real_fp = ssh_fp_of_keyline(key_lines[0])
if len(header_fps) != 1 or header_fps[0] != pin_real_fp:
    hold("header_fingerprint_mismatch")
if key_lines[0] != off["key_line"] or pin_real_fp != off["fingerprint_sha256"]:
    hold("pin_key_mismatch")

# Anti-substitution against committed web-2 pin and optional web2_identity_json
if w2_pin_path and os.path.isfile(w2_pin_path):
    w2_lines = [
        ln.strip()
        for ln in open(w2_pin_path, "r", encoding="utf-8").read().replace("\r", "").splitlines()
        if ln.strip() and not ln.strip().startswith("#")
    ]
    if w2_lines and key_lines[0] in w2_lines:
        hold("web2_substitution_detected")

if w2_id_path:
    if not os.path.isfile(w2_id_path):
        hold("web2_identity_missing")
    w2 = json.load(open(w2_id_path, "r", encoding="utf-8"))
    if (
        pin_real_fp == w2.get("host_key_fp")
        or att["boot_id"] == w2.get("boot_id")
        or att["new_server_id"] == w2.get("server_id")
    ):
        hold("web2_substitution_detected")

print(f"PASS stage=offhost_admin_ips server_id={att['new_server_id']} fingerprint={pin_real_fp}")
PY
  rm -rf -- "$scratch"
  return "$rc"
}

# 4. Reviewed pin PR single-file containment + concluded merge + continuous release exclusion
web1_hostkey_verify_pin_pr_containment() {
  _whkg_no_xtrace || return $?
  local pin_pr_json="${1:-}" release_runs_json="${2:-}" expected_fp="${3:-}" candidate_pin="${4:-}"
  if [[ -z "$pin_pr_json" || ! -r "$pin_pr_json" || -z "$release_runs_json" || ! -r "$release_runs_json" || -z "$expected_fp" || -z "$candidate_pin" || ! -r "$candidate_pin" ]]; then
    echo "VERDICT=HOLD stage=pin_pr_containment reason=missing_input" >&2
    return 1
  fi

  local repo_root writer scratch rc=0
  repo_root="$(_whkg_repo_root)"
  writer="$repo_root/.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
  # lint-trap-ownership: ok — sourced library cleans up temp dir before every return without installing an EXIT trap
  scratch="$(mktemp -d)"
  if ! bash "$writer" web-1 "$candidate_pin" "$scratch/known_hosts" >/dev/null 2>&1; then
    rm -rf -- "$scratch"
    echo "VERDICT=HOLD stage=pin_pr_containment reason=pin_shape_invalid" >&2
    return 1
  fi

  python3 -I - "$pin_pr_json" "$release_runs_json" "$expected_fp" "$candidate_pin" "$WHKG_PIN_REL_PATH" <<'PY' || rc=$?
import datetime
import hashlib
import json
import re
import subprocess
import sys

pr_path, rel_path, expected_fp, pin_path, want_pin_rel = sys.argv[1:6]
HEX40 = re.compile(r"\A[0-9a-f]{40}\Z")
HEX64 = re.compile(r"\A[0-9a-f]{64}\Z")
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=pin_pr_containment reason={reason}", file=sys.stderr)
    sys.exit(1)

try:
    pr = json.load(open(pr_path, "r", encoding="utf-8"))
    rel = json.load(open(rel_path, "r", encoding="utf-8"))
except Exception:
    hold("malformed_json")

want_pr = {
    "pr_number", "state", "merged", "merge_commit_sha", "merged_at",
    "changed_files", "checks_concluded_success", "pending_or_failed_checks",
    "same_turn_watch_terminal", "pr_body_fingerprint_sha256", "pin_file_sha256",
}
want_rel = {
    "freeze_exclusion_active", "web_platform_release_push_runs",
    "web_platform_release_workflow_run_runs", "unapproved_infra_apply_runs", "runs",
}
if type(pr) is not dict or set(pr.keys()) != want_pr:
    hold("pin_pr_schema_mismatch")
if type(rel) is not dict or set(rel.keys()) != want_rel:
    hold("release_runs_schema_mismatch")

if type(pr["pr_number"]) is not int or pr["pr_number"] < 1:
    hold("invalid_pr_number")
if pr["changed_files"] != [want_pin_rel]:
    hold("pin_pr_path_violation")
if pr["state"] != "MERGED" or pr["merged"] is not True:
    hold("pin_pr_not_merged")
if type(pr["merge_commit_sha"]) is not str or not HEX40.fullmatch(pr["merge_commit_sha"]):
    hold("invalid_merge_commit_sha")
if type(pr["merged_at"]) is not str or not ISO_UTC_RE.fullmatch(pr["merged_at"]):
    hold("invalid_merged_at")
datetime.datetime.fromisoformat(pr["merged_at"].replace("Z", "+00:00"))
if pr["checks_concluded_success"] is not True or type(pr["pending_or_failed_checks"]) is not int or pr["pending_or_failed_checks"] != 0:
    hold("pin_pr_checks_not_concluded")
if pr["same_turn_watch_terminal"] is not True:
    hold("same_turn_watch_missing")
if pr["pr_body_fingerprint_sha256"] != expected_fp:
    hold("pr_body_fingerprint_mismatch")

pin_bytes = open(pin_path, "rb").read()
actual_sha = hashlib.sha256(pin_bytes).hexdigest()
if type(pr["pin_file_sha256"]) is not str or not HEX64.fullmatch(pr["pin_file_sha256"]) or pr["pin_file_sha256"] != actual_sha:
    hold("pin_file_sha256_mismatch")

key_lines = [
    ln.strip()
    for ln in pin_bytes.decode("utf-8", errors="strict").replace("\r", "").splitlines()
    if ln.strip() and not ln.strip().startswith("#")
]
if len(key_lines) != 1:
    hold("pin_shape_invalid")
proc = subprocess.run(
    ["ssh-keygen", "-lf", "-"],
    input=(key_lines[0] + "\n").encode("utf-8"),
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    check=False,
)
if proc.returncode != 0 or proc.stdout.decode("utf-8", errors="replace").strip().split()[1] != expected_fp:
    hold("pin_fingerprint_mismatch")

if rel["freeze_exclusion_active"] is not True:
    hold("freeze_exclusion_inactive")
if (
    type(rel["web_platform_release_push_runs"]) is not int
    or rel["web_platform_release_push_runs"] != 0
    or type(rel["web_platform_release_workflow_run_runs"]) is not int
    or rel["web_platform_release_workflow_run_runs"] != 0
):
    hold("uncontained_release_run")
if type(rel["unapproved_infra_apply_runs"]) is not int or rel["unapproved_infra_apply_runs"] != 0:
    hold("uncontained_apply_run")
if type(rel["runs"]) is not list or len(rel["runs"]) != 0:
    hold("uncontained_overlapping_runs")

print(f"PASS stage=pin_pr_containment pr={pr['pr_number']} merge_sha={pr['merge_commit_sha']} fingerprint={expected_fp}")
PY
  rm -rf -- "$scratch"
  return "$rc"
}

# 5. Fresh strictly post-merge freeze revalidation
web1_hostkey_verify_fresh_freeze_revalidation() {
  _whkg_no_xtrace || return $?
  local freeze_json="${1:-}" pin_merge_ts="${2:-}"
  if [[ -z "$freeze_json" || ! -r "$freeze_json" || -z "$pin_merge_ts" ]]; then
    echo "VERDICT=HOLD stage=freeze_revalidation reason=missing_input" >&2
    return 1
  fi
  python3 -I - "$freeze_json" "$pin_merge_ts" <<'PY'
import datetime
import json
import re
import sys

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
REQUIRED = {
    "revalidated_at", "freeze_status", "new_sessions_paused", "exempt_configured",
    "active_writers", "agent_sessions_live", "untracked_starts", "fallback_used", "freshness_ok",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=freeze_revalidation reason={reason}", file=sys.stderr)
    sys.exit(1)

def parse_ts(val: str) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))

try:
    data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except Exception:
    hold("malformed_json")

if type(data) is not dict or set(data.keys()) != REQUIRED:
    hold("schema_mismatch")

rev_dt = parse_ts(data["revalidated_at"])
merge_dt = parse_ts(sys.argv[2])
if rev_dt <= merge_dt:
    hold("freeze_revalidation_pre_merge")

if data["freeze_status"] != "authoritative" or data["new_sessions_paused"] is not True:
    hold("freeze_not_authoritative")
if data["exempt_configured"] is not False:
    hold("exempt_configured")
if data["fallback_used"] is not False or data["freshness_ok"] is not True:
    hold("freeze_fail_open")
if (
    type(data["active_writers"]) is not int or data["active_writers"] != 0
    or type(data["agent_sessions_live"]) is not int or data["agent_sessions_live"] != 0
    or type(data["untracked_starts"]) is not int or data["untracked_starts"] != 0
):
    hold("active_work_detected")

print(f"PASS stage=freeze_revalidation revalidated_at={data['revalidated_at']}")
PY
}

# 6. Authenticated pinned 28 web-1 / 10 web-2 parity & 5-axis web-2 anti-substitution
web1_hostkey_grade_parity() {
  _whkg_no_xtrace || return $?
  local parity_json="${1:-}" att_json="${2:-}" web2_id_json="${3:-}" expected_fp="${4:-}" pin_merge_sha="${5:-}" pin_merge_ts="${6:-}" infra_dir="${7:-$(_whkg_repo_root)/apps/web-platform/infra}"
  if [[ -z "$parity_json" || ! -r "$parity_json" || -z "$att_json" || ! -r "$att_json" || -z "$web2_id_json" || ! -r "$web2_id_json" || -z "$expected_fp" || -z "$pin_merge_sha" || -z "$pin_merge_ts" ]]; then
    echo "VERDICT=HOLD stage=parity reason=missing_input" >&2
    return 1
  fi

  local census_json
  census_json="$(web1_hostkey_derive_provisioner_census "$infra_dir")" || return 1

  python3 -I - "$parity_json" "$att_json" "$web2_id_json" "$expected_fp" "$pin_merge_sha" "$pin_merge_ts" "$census_json" <<'PY'
import datetime
import json
import re
import sys

par_path, att_path, w2_path, w1_fp, merge_sha, merge_ts, census_raw = sys.argv[1:8]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
HEX64 = re.compile(r"\A[0-9a-f]{64}\Z")

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=parity reason={reason}", file=sys.stderr)
    sys.exit(1)

def parse_ts(val: str) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))

try:
    par = json.load(open(par_path, "r", encoding="utf-8"))
    att = json.load(open(att_path, "r", encoding="utf-8"))
    w2 = json.load(open(w2_path, "r", encoding="utf-8"))
    census = json.loads(census_raw)
except Exception:
    hold("malformed_json")

want_top = {"verified_at", "web1_inventory_sha256", "web1_serve_row_id", "web1_items", "web2_items"}
if type(par) is not dict or set(par.keys()) != want_top:
    hold("parity_schema_mismatch")

want_w2_id = {"server_id", "boot_id", "host_key_fp", "inventory_sha256", "serve_row_id"}
if type(w2) is not dict or set(w2.keys()) != want_w2_id:
    hold("web2_identity_schema_mismatch")

merge_dt = parse_ts(merge_ts)
par_dt = parse_ts(par["verified_at"])
if par_dt <= merge_dt:
    hold("parity_pre_merge")

if type(par["web1_inventory_sha256"]) is not str or not HEX64.fullmatch(par["web1_inventory_sha256"]):
    hold("invalid_web1_inventory_sha256")
if type(par["web1_serve_row_id"]) is not str or not par["web1_serve_row_id"].strip():
    hold("invalid_web1_serve_row_id")

w2_fp = w2["host_key_fp"]
w2_boot = w2["boot_id"]
w2_srv = w2["server_id"]
w2_inv = w2["inventory_sha256"]
w2_serve = w2["serve_row_id"]

# 5-axis top-level web-2 -> web-1 anti-substitution check
if w1_fp == w2_fp or att["boot_id"] == w2_boot or att["new_server_id"] == w2_srv or par["web1_inventory_sha256"] == w2_inv or par["web1_serve_row_id"] == w2_serve:
    hold("web2_substitution_detected")

item_keys = {
    "resource", "status", "auth_mode", "tofu_used", "adhoc_ssh",
    "server_id", "boot_id", "host_key_fp", "pin_merge_sha", "verified_at",
}

def check_items(items: list, expected_set: set[str], host_label: str) -> None:
    if type(items) is not list:
        hold(f"{host_label}_parity_schema_mismatch")
    seen: list[str] = []
    for it in items:
        if type(it) is not dict or set(it.keys()) != item_keys:
            hold("parity_item_schema_mismatch")
        res = it["resource"]
        if type(res) is not str or not res:
            hold("parity_item_invalid")
        seen.append(res)
        if (
            it["status"] != "pass"
            or it["auth_mode"] != "pinned_host_key"
            or it["tofu_used"] is not False
            or it["adhoc_ssh"] is not False
            or it["pin_merge_sha"] != merge_sha
        ):
            hold("parity_item_invalid")
        if parse_ts(it["verified_at"]) <= merge_dt:
            hold("parity_item_pre_merge")
        if host_label == "web1":
            if it["host_key_fp"] == w2_fp or it["boot_id"] == w2_boot or it["server_id"] == w2_srv:
                hold("web2_substitution_detected")
            if it["server_id"] != att["new_server_id"] or it["boot_id"] != att["boot_id"] or it["host_key_fp"] != w1_fp:
                hold("web1_parity_identity_mismatch")
        else:
            if it["server_id"] != w2_srv or it["boot_id"] != w2_boot or it["host_key_fp"] != w2_fp:
                hold("web2_parity_identity_mismatch")

    if len(seen) != len(set(seen)):
        hold(f"{host_label}_parity_duplicate_or_missing")
    if set(seen) != expected_set:
        hold(f"{host_label}_parity_set_mismatch")

check_items(par["web1_items"], set(census["web1"]), "web1")
check_items(par["web2_items"], set(census["web2"]), "web2")

print(
    f"PASS stage=parity server_id={att['new_server_id']} fingerprint={w1_fp} "
    f"web1_parity={len(census['web1'])}/{len(census['web1'])} web2_parity={len(census['web2'])}/{len(census['web2'])}"
)
PY
}

# 7. Full 7-stage post-R chronology grader (monotonic timestamps + every stage verifier)
web1_hostkey_grade_chronology() {
  _whkg_no_xtrace || return $?
  local bundle_json="${1:-}" att_json="${2:-}" candidate_pin="${3:-}" web2_id_json="${4:-}" infra_dir="${5:-$(_whkg_repo_root)/apps/web-platform/infra}"
  if [[ -z "$bundle_json" || ! -r "$bundle_json" || -z "$att_json" || ! -r "$att_json" || -z "$candidate_pin" || ! -r "$candidate_pin" || -z "$web2_id_json" || ! -r "$web2_id_json" ]]; then
    echo "VERDICT=HOLD stage=chronology reason=missing_input" >&2
    return 1
  fi

  local scratch rc=0
  # lint-trap-ownership: ok — sourced library cleans up temp dir before every return without installing an EXIT trap
  scratch="$(mktemp -d)"

  # Extract stage JSON payloads and check strict monotonic timestamp ordering
  local meta
  meta=$(python3 -I - "$bundle_json" "$scratch" <<'PY'
import datetime
import json
import os
import re
import sys

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
REQUIRED = {
    "attestation_at", "nondial_nowriter", "offhost_emission", "admin_ips_comparison",
    "pin_pr", "release_runs", "freeze_revalidation", "parity",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=chronology reason={reason}", file=sys.stderr)
    sys.exit(1)

def parse_ts(val: str) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))

try:
    b = json.load(open(sys.argv[1], "r", encoding="utf-8"))
except Exception:
    hold("malformed_json")

if type(b) is not dict or set(b.keys()) != REQUIRED:
    hold("bundle_schema_mismatch")

try:
    t_nd = parse_ts(b["nondial_nowriter"]["verified_at"])
    t_att = parse_ts(b["attestation_at"])
    t_off = parse_ts(b["offhost_emission"]["emitted_at"])
    t_adm = parse_ts(b["admin_ips_comparison"]["compared_at"])
    t_mrg = parse_ts(b["pin_pr"]["merged_at"])
    t_frz = parse_ts(b["freeze_revalidation"]["revalidated_at"])
    t_par = parse_ts(b["parity"]["verified_at"])
except (KeyError, TypeError):
    hold("missing_stage_timestamp")

if not (t_nd <= t_att <= t_off <= t_adm <= t_mrg < t_frz <= t_par):
    hold("chronology_order_violation")

out_dir = sys.argv[2]
for k in ("nondial_nowriter", "offhost_emission", "admin_ips_comparison", "pin_pr", "release_runs", "freeze_revalidation", "parity"):
    with open(os.path.join(out_dir, f"{k}.json"), "w", encoding="utf-8") as fh:
        json.dump(b[k], fh)

fp = b["offhost_emission"].get("fingerprint_sha256", "")
msha = b["pin_pr"].get("merge_commit_sha", "")
mts = b["pin_pr"].get("merged_at", "")
print(f"{fp}\t{msha}\t{mts}")
PY
  ) || rc=$?

  if [[ "$rc" -ne 0 ]]; then
    rm -rf -- "$scratch"
    return "$rc"
  fi

  local fp msha mts srv boot
  IFS=$'\t' read -r fp msha mts <<< "$meta"

  if ! web1_hostkey_verify_nondial_nowriter "$scratch/nondial_nowriter.json" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi
  if ! web1_hostkey_verify_offhost_and_admin_ips "$att_json" "$scratch/offhost_emission.json" "$scratch/admin_ips_comparison.json" "$candidate_pin" "$web2_id_json" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi
  if ! web1_hostkey_verify_pin_pr_containment "$scratch/pin_pr.json" "$scratch/release_runs.json" "$fp" "$candidate_pin" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi
  if ! web1_hostkey_verify_fresh_freeze_revalidation "$scratch/freeze_revalidation.json" "$mts" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi
  if ! web1_hostkey_grade_parity "$scratch/parity.json" "$att_json" "$web2_id_json" "$fp" "$msha" "$mts" "$infra_dir" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi

  srv=$(jq -r '.new_server_id' "$att_json")
  boot=$(jq -r '.boot_id' "$att_json")
  rm -rf -- "$scratch"
  echo "VERDICT=ELIGIBLE_FOR_SERVE_GATE phase=HOSTKEY_CAPTURE server_id=${srv} boot_id=${boot} fingerprint=${fp} web1_parity=${WHKG_EXPECTED_WEB1_PROVISIONERS}/${WHKG_EXPECTED_WEB1_PROVISIONERS} web2_parity=${WHKG_EXPECTED_WEB2_PROVISIONERS}/${WHKG_EXPECTED_WEB2_PROVISIONERS}"
  return 0
}
