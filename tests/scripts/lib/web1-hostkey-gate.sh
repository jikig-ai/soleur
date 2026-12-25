#!/usr/bin/env bash
# web1-hostkey-gate.sh — fail-closed host-key chronology, containment, live pin-PR readback,
# and 28/10 parity gate library for Vehicle #5 (Ref #14081, CTO conflict ruling Item 10 +
# CTO follow-up Items 6 & 8).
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

# 0. Canonical committed pin-file validator (write-known-hosts.sh + ECDSA-P256 + H1 header parity)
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
  if [[ ! -r "$writer" ]]; then
    echo "VERDICT=HOLD stage=committed_pin reason=pin_writer_missing" >&2
    return 1
  fi
  # Per-function RETURN trap owns the scratch dir cleanly without touching EXIT (ADR-129).
  scratch="$(mktemp -d)" || { echo "VERDICT=HOLD stage=committed_pin reason=scratch_dir_failed" >&2; return 1; }
  if [[ -z "$scratch" || ! -d "$scratch" ]]; then
    echo "VERDICT=HOLD stage=committed_pin reason=scratch_dir_failed" >&2
    return 1
  fi
  trap 'rm -rf -- "$scratch"' RETURN
  if ! bash "$writer" web-1 "$pin_file" "$scratch/known_hosts" >/dev/null 2>&1; then
    echo "VERDICT=HOLD stage=committed_pin reason=pin_shape_invalid" >&2
    return 1
  fi
  python3 -I - "$pin_file" "$WHKG_ECDSA_RE" <<'PY' || rc=$?
import re
import subprocess
import sys

pin_path, pat = sys.argv[1:3]
ecdsa_re = re.compile(pat)
fp_re = re.compile(r"\ASHA256:[A-Za-z0-9+/]{43}\Z")

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=committed_pin reason={reason}", file=sys.stderr)
    sys.exit(1)

try:
    raw = open(pin_path, "rb").read().decode("utf-8", errors="strict").replace("\r", "")
except (OSError, UnicodeDecodeError):
    hold("pin_shape_invalid")

fps: list[str] = []
keys: list[str] = []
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
    hold("pin_shape_invalid")

proc = subprocess.run(
    ["ssh-keygen", "-lf", "-"],
    input=(keys[0] + "\n").encode("utf-8"),
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    check=False,
)
if proc.returncode != 0:
    hold("ssh_keygen_failed")
parts = proc.stdout.decode("utf-8", errors="replace").strip().split()
if len(parts) < 2 or not fp_re.fullmatch(parts[1]):
    hold("ssh_keygen_invalid_output")
real_fp = parts[1]

if len(fps) != 1 or fps[0] != real_fp:
    hold("header_fingerprint_mismatch")
print(f"PASS stage=committed_pin fingerprint={real_fp}")
PY
  rm -rf -- "$scratch"
  return "$rc"
}

# 0b. Pre-Q HOSTKEY_PREP readiness evidence validator (refuses empty {} or malformed JSON)
web1_hostkey_verify_prep_evidence() {
  _whkg_no_xtrace || return $?
  local prep_json="${1:-}"
  if [[ -z "$prep_json" || ! -r "$prep_json" ]]; then
    echo "VERDICT=HOLD stage=prep_evidence reason=missing_file" >&2
    return 1
  fi
  python3 -I - "$prep_json" <<'PY'
import datetime
import json
import re
import sys

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
REQUIRED = {
    "prep_ready",
    "non_dial_verified",
    "tofu_disabled",
    "freeze_exclusion_configured",
    "verified_at",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=prep_evidence reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("malformed_json")
    data = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
except Exception:
    hold("malformed_json")

if type(data) is not dict or set(data.keys()) != REQUIRED:
    hold("schema_mismatch")

for k in ("prep_ready", "non_dial_verified", "tofu_disabled", "freeze_exclusion_configured"):
    if data[k] is not True:
        hold(f"{k}_false")

ts = data["verified_at"]
if type(ts) is not str or not ISO_UTC_RE.fullmatch(ts):
    hold("invalid_timestamp")
try:
    datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
except ValueError:
    hold("invalid_timestamp")

print(f"PASS stage=prep_evidence verified_at={ts}")
PY
}

# 1. Dynamic 28 web-1 / 10 web-2 SSH terraform_data HCL census across all *.tf
#    (HCL-aware tokenizer: handles <<TAG/<<-TAG heredocs, ${...} string interpolation,
#     masks string/heredoc interiors, classifies strictly on connection.host, and requires
#     host_key = local.web_{1,2}_ssh_host_key pinning on every SSH connection block.)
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

def hold(reason: str, detail: str = "") -> None:
    suffix = f" {detail}" if detail else ""
    print(f"VERDICT=HOLD stage=provisioner_census reason={reason}{suffix}", file=sys.stderr)
    sys.exit(1)

def mask_hcl(src: str) -> tuple[str, str]:
    """Return (clean_src, masked_src) of identical length:
    - comments (#, //, /* */) replaced with spaces in both
    - heredoc bodies (<<TAG / <<-TAG) replaced with spaces in masked_src (preserved in clean_src)
    - quoted string interiors replaced with spaces in masked_src (keeping outer quotes; handling ${...})
    """
    n = len(src)
    clean = list(src)
    masked = list(src)
    i = 0

    def blank(arr: list[str], start: int, end: int) -> None:
        for k in range(start, end):
            if arr[k] != "\n":
                arr[k] = " "

    def scan_quoted(pos: int) -> int:
        # pos points to opening '"'
        j = pos + 1
        while j < n:
            c = src[j]
            if c == "\\" and j + 1 < n:
                blank(masked, j, j + 2)
                j += 2
                continue
            if c == "$" and j + 1 < n and src[j + 1] == "{":
                blank(masked, j, j + 2)
                j += 2
                interp_depth = 1
                while j < n and interp_depth > 0:
                    ic = src[j]
                    if ic == '"':
                        end_q = scan_quoted(j)
                        blank(masked, j, end_q)
                        j = end_q
                        continue
                    if ic == "{":
                        interp_depth += 1
                    elif ic == "}":
                        interp_depth -= 1
                    blank(masked, j, j + 1)
                    j += 1
                continue
            if c == '"':
                return j + 1
            blank(masked, j, j + 1)
            j += 1
        return n

    while i < n:
        c = src[i]
        # Line comment: # or //
        if c == "#" or (c == "/" and i + 1 < n and src[i + 1] == "/"):
            start = i
            while i < n and src[i] != "\n":
                i += 1
            blank(clean, start, i)
            blank(masked, start, i)
            continue
        # Block comment: /* ... */
        if c == "/" and i + 1 < n and src[i + 1] == "*":
            start = i
            i += 2
            while i + 1 < n and not (src[i] == "*" and src[i + 1] == "/"):
                i += 1
            i = min(n, i + 2)
            blank(clean, start, i)
            blank(masked, start, i)
            continue
        # Heredoc: <<TAG or <<-TAG
        if c == "<" and i + 1 < n and src[i + 1] == "<":
            m_hd = re.match(r"<<-?([A-Za-z_][A-Za-z0-9_-]*)[ \t]*\r?\n", src[i:])
            if m_hd:
                tag = m_hd.group(1)
                indented = src[i + 2] == "-"
                body_start = i + m_hd.end()
                pos = body_start
                while pos < n:
                    nl = src.find("\n", pos)
                    line_end = n if nl == -1 else nl
                    line_txt = src[pos:line_end].rstrip("\r")
                    cand = line_txt.lstrip(" \t") if indented else line_txt
                    if cand == tag:
                        end_all = n if nl == -1 else nl + 1
                        blank(masked, body_start, end_all)
                        i = end_all
                        break
                    pos = n if nl == -1 else nl + 1
                else:
                    blank(masked, body_start, n)
                    i = n
                continue
        # Quoted string
        if c == '"':
            i = scan_quoted(i)
            continue
        i += 1

    return "".join(clean), "".join(masked)

def find_matching_brace(masked: str, open_idx: int) -> int:
    depth = 1
    i = open_idx + 1
    n = len(masked)
    while i < n and depth > 0:
        c = masked[i]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
        i += 1
    return i - 1 if depth == 0 else -1

res_re = re.compile(r'\bresource\s+"([^"]+)"\s+"([^"]+)"\s*\{')
conn_re = re.compile(r'\bconnection\s*\{')
ssh_re = re.compile(r'\btype\s*=\s*"ssh"')
host_attr_re = re.compile(r'(?m)^\s*host\s*=\s*(.+)$')
hostkey_attr_re = re.compile(r'(?m)^\s*host_key\s*=\s*(.+)$')
w2_host_re = re.compile(r'web_2|web-2|"web-2"')
w1_host_re = re.compile(r'web_1|web-1|"web-1"|hcloud_server\.web\b|var\.web_hosts')
w1_key_re = re.compile(r'\blocal\.web_1_ssh_host_key\b')
w2_key_re = re.compile(r'\blocal\.web_2_ssh_host_key\b')

tf_files = sorted(glob.glob(os.path.join(infra_dir, "*.tf")))
if not tf_files:
    hold("no_tf_files")

web1: list[str] = []
web2: list[str] = []
other: list[str] = []

for path in tf_files:
    with open(path, "r", encoding="utf-8") as fh:
        raw = fh.read()
    clean, masked = mask_hcl(raw)
    # Match resource headers on masked (so string/heredoc interiors never match),
    # then read exact resource type/name from clean at the same offsets.
    for m in re.finditer(r'\bresource\s+"[^"]*"\s+"[^"]*"\s*\{', masked):
        hdr = clean[m.start() : m.end()]
        hm = res_re.fullmatch(hdr)
        if not hm or hm.group(1) != "terraform_data":
            continue
        name = hm.group(2)
        close_idx = find_matching_brace(masked, m.end() - 1)
        if close_idx < 0:
            hold("hcl_unbalanced_braces", f"resource=terraform_data.{name}")
        body_clean = clean[m.end() : close_idx]
        body_masked = masked[m.end() : close_idx]

        ssh_conns: list[str] = []
        for cm in conn_re.finditer(body_masked):
            c_close = find_matching_brace(body_masked, cm.end() - 1)
            if c_close < 0:
                hold("hcl_unbalanced_braces", f"connection=terraform_data.{name}")
            c_clean = body_clean[cm.end() : c_close]
            if ssh_re.search(c_clean):
                ssh_conns.append(c_clean)
        if not ssh_conns:
            continue

        addr = f"terraform_data.{name}"
        hosts_found = []
        keys_found = []
        for c_clean in ssh_conns:
            hm_attr = host_attr_re.search(c_clean)
            if hm_attr:
                hosts_found.append(hm_attr.group(1).strip())
            km_attr = hostkey_attr_re.search(c_clean)
            if km_attr:
                keys_found.append(km_attr.group(1).strip())

        if len(keys_found) != len(ssh_conns):
            hold("unpinned_or_wrong_host_key", f"resource={addr}")

        joined_hosts = "\n".join(hosts_found)
        joined_keys = "\n".join(keys_found)
        if w2_host_re.search(joined_hosts):
            if not all(w2_key_re.search(k) for k in keys_found):
                hold("unpinned_or_wrong_host_key", f"resource={addr}")
            web2.append(addr)
        elif w1_host_re.search(joined_hosts):
            if not all(w1_key_re.search(k) for k in keys_found):
                hold("unpinned_or_wrong_host_key", f"resource={addr}")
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
    hold(
        "provisioner_census_count_mismatch",
        f"got_web1={len(web1)} want_web1={want_w1} got_web2={len(web2)} want_web2={want_w2} other={len(other)}",
    )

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

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("malformed_json")
    data = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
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

# 3. Identity attestation + off-host ECDSA-P256 emission + ADMIN_IPS direct vantage + committed pin + web-2 anchor
web1_hostkey_verify_offhost_and_admin_ips() {
  _whkg_no_xtrace || return $?
  local att_json="${1:-}" offhost_json="${2:-}" admin_ips_json="${3:-}" candidate_pin="${4:-}" web2_id_json="${5:-}" web2_pin_file="${6:-}"
  if [[ -z "$att_json" || ! -r "$att_json" || -z "$offhost_json" || ! -r "$offhost_json" || -z "$admin_ips_json" || ! -r "$admin_ips_json" || -z "$candidate_pin" || ! -r "$candidate_pin" || -z "$web2_id_json" || ! -r "$web2_id_json" ]]; then
    echo "VERDICT=HOLD stage=offhost_admin_ips reason=missing_input_file" >&2
    return 1
  fi

  local repo_root cm_py
  repo_root="$(_whkg_repo_root)"
  cm_py="$repo_root/scripts/lib/command-manifest.py"
  if [[ -z "$web2_pin_file" ]]; then
    web2_pin_file="$repo_root/apps/web-platform/infra/web-2-ssh-host-key.pub"
  fi

  if ! python3 -I "$cm_py" validate-attestation "$att_json" >/dev/null 2>&1; then
    echo "VERDICT=HOLD stage=offhost_admin_ips reason=invalid_attestation" >&2
    return 1
  fi

  # Delegate canonical pin validation (write-known-hosts.sh + ECDSA-P256 + H1 header parity)
  local pin_check_out pin_rc=0
  pin_check_out="$(web1_hostkey_verify_committed_pin "$candidate_pin" 2>&1)" || pin_rc=$?
  if [[ "$pin_rc" -ne 0 ]]; then
    printf '%s\n' "$pin_check_out" | sed 's/stage=committed_pin/stage=offhost_admin_ips/' >&2
    return "$pin_rc"
  fi

  python3 -I - "$att_json" "$offhost_json" "$admin_ips_json" "$candidate_pin" "$web2_id_json" "$web2_pin_file" "$WHKG_ECDSA_RE" <<'PY'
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
NUM_STR_RE = re.compile(r"\A[1-9][0-9]*\Z")
UUID_RE = re.compile(r"\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z")
FP_RE = re.compile(r"\ASHA256:[A-Za-z0-9+/]{43}\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
RFC5737 = (
    ipaddress.IPv4Network("192.0.2.0/24"),
    ipaddress.IPv4Network("198.51.100.0/24"),
    ipaddress.IPv4Network("203.0.113.0/24"),
)

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=offhost_admin_ips reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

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
    if len(parts) < 2 or not FP_RE.fullmatch(parts[1]):
        hold("ssh_keygen_invalid_output")
    return parts[1]

att = strict_load(att_path)
off = strict_load(off_path)
adm = strict_load(adm_path)
w2 = strict_load(w2_id_path)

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
want_w2 = {"server_id", "boot_id", "host_key_fp", "inventory_sha256", "serve_row_id"}

if type(off) is not dict or set(off.keys()) != want_off:
    hold("offhost_schema_mismatch")
if type(adm) is not dict or set(adm.keys()) != want_adm:
    hold("admin_ips_schema_mismatch")
if type(w2) is not dict or set(w2.keys()) != want_w2:
    hold("web2_identity_schema_mismatch")
if (
    type(w2["server_id"]) is not str or not NUM_STR_RE.fullmatch(w2["server_id"])
    or type(w2["boot_id"]) is not str or not UUID_RE.fullmatch(w2["boot_id"])
    or type(w2["host_key_fp"]) is not str or not FP_RE.fullmatch(w2["host_key_fp"])
    or type(w2["inventory_sha256"]) is not str or not HEX64_RE.fullmatch(w2["inventory_sha256"])
    or type(w2["serve_row_id"]) is not str or not w2["serve_row_id"].strip()
):
    hold("web2_identity_schema_mismatch")

parse_ts(off["emitted_at"])
parse_ts(adm["compared_at"])

if off["emitted_off_host"] is not True:
    hold("not_emitted_off_host")
if off["via_cloudflare_tunnel"] is not False:
    hold("tunnel_vantage_forbidden")
if (
    off["server_id"] != att["new_server_id"]
    or off["boot_id"] != att["boot_id"]
    or type(off["apply_epoch"]) is not int
    or off["apply_epoch"] != att["apply_epoch"]
):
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

# Candidate pin key line must match off-host emission (shape + H1 already verified by web1_hostkey_verify_committed_pin)
raw_pin = open(pin_path, "rb").read().decode("utf-8", errors="strict").replace("\r", "")
key_lines = [ln.strip() for ln in raw_pin.splitlines() if ln.strip() and not ln.strip().startswith("#")]
if len(key_lines) != 1 or not ECDSA_RE.fullmatch(key_lines[0]):
    hold("pin_shape_invalid")
pin_real_fp = ssh_fp_of_keyline(key_lines[0])
if key_lines[0] != off["key_line"] or pin_real_fp != off["fingerprint_sha256"]:
    hold("pin_key_mismatch")

# Fail-closed anchor against committed web-2 pin + web2_identity_json
if not w2_pin_path or not os.path.isfile(w2_pin_path):
    hold("web2_pin_missing")
try:
    w2_raw = open(w2_pin_path, "rb").read().decode("utf-8", errors="strict").replace("\r", "")
except (OSError, UnicodeDecodeError):
    hold("web2_pin_invalid")
w2_key_lines = [ln.strip() for ln in w2_raw.splitlines() if ln.strip() and not ln.strip().startswith("#")]
if len(w2_key_lines) != 1:
    hold("web2_pin_invalid")
w2_committed_fp = ssh_fp_of_keyline(w2_key_lines[0])
if w2["host_key_fp"] != w2_committed_fp:
    hold("web2_identity_pin_mismatch")

if (
    key_lines[0] == w2_key_lines[0]
    or pin_real_fp == w2_committed_fp
    or pin_real_fp == w2["host_key_fp"]
    or att["boot_id"] == w2["boot_id"]
    or att["new_server_id"] == w2["server_id"]
):
    hold("web2_substitution_detected")

print(f"PASS stage=offhost_admin_ips server_id={att['new_server_id']} fingerprint={pin_real_fp}")
PY
}

# 4. Reviewed pin PR single-file containment + concluded merge + continuous release exclusion
web1_hostkey_verify_pin_pr_containment() {
  _whkg_no_xtrace || return $?
  local pin_pr_json="${1:-}" release_runs_json="${2:-}" expected_fp="${3:-}" candidate_pin="${4:-}"
  if [[ -z "$pin_pr_json" || ! -r "$pin_pr_json" || -z "$release_runs_json" || ! -r "$release_runs_json" || -z "$expected_fp" || -z "$candidate_pin" || ! -r "$candidate_pin" ]]; then
    echo "VERDICT=HOLD stage=pin_pr_containment reason=missing_input" >&2
    return 1
  fi

  # Delegate canonical pin validation (write-known-hosts.sh + ECDSA-P256 + H1 header parity)
  local pin_check_out pin_rc=0
  pin_check_out="$(web1_hostkey_verify_committed_pin "$candidate_pin" 2>&1)" || pin_rc=$?
  if [[ "$pin_rc" -ne 0 ]]; then
    printf '%s\n' "$pin_check_out" | sed 's/stage=committed_pin/stage=pin_pr_containment/' >&2
    return "$pin_rc"
  fi

  python3 -I - "$pin_pr_json" "$release_runs_json" "$expected_fp" "$candidate_pin" "$WHKG_PIN_REL_PATH" "$pin_check_out" <<'PY'
import datetime
import hashlib
import json
import re
import sys

pr_path, rel_path, expected_fp, pin_path, want_pin_rel, pin_out = sys.argv[1:7]
HEX40 = re.compile(r"\A[0-9a-f]{40}\Z")
HEX64 = re.compile(r"\A[0-9a-f]{64}\Z")
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=pin_pr_containment reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

pr = strict_load(pr_path)
rel = strict_load(rel_path)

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
try:
    datetime.datetime.fromisoformat(pr["merged_at"].replace("Z", "+00:00"))
except ValueError:
    hold("invalid_merged_at")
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

m_fp = re.search(r"fingerprint=(SHA256:[A-Za-z0-9+/]{43})", pin_out)
if not m_fp or m_fp.group(1) != expected_fp:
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
}

# 4b. Live GitHub API pin-PR, check-run, ancestry, and freeze-window run-exclusion readback verifier
web1_hostkey_verify_live_pin_pr_readback() {
  _whkg_no_xtrace || return $?
  local live_pr_json="${1:-}" live_files_json="${2:-}" live_checks_json="${3:-}" live_compare_json="${4:-}" live_runs_json="${5:-}" evidence_json="${6:-}" expected_fp="${7:-}" expected_pr_num="${8:-}"
  if [[ -z "$live_pr_json" || ! -r "$live_pr_json" || -z "$live_files_json" || ! -r "$live_files_json" || -z "$live_checks_json" || ! -r "$live_checks_json" || -z "$live_compare_json" || ! -r "$live_compare_json" || -z "$live_runs_json" || ! -r "$live_runs_json" || -z "$evidence_json" || ! -r "$evidence_json" || -z "$expected_fp" || -z "$expected_pr_num" ]]; then
    echo "VERDICT=HOLD stage=live_readback reason=missing_input" >&2
    return 1
  fi
  python3 -I - "$live_pr_json" "$live_files_json" "$live_checks_json" "$live_compare_json" "$live_runs_json" "$evidence_json" "$expected_fp" "$expected_pr_num" "$WHKG_PIN_REL_PATH" <<'PY'
import datetime
import json
import re
import sys

pr_p, files_p, checks_p, cmp_p, runs_p, ev_p, exp_fp, exp_pr_s, want_pin_rel = sys.argv[1:10]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
ALLOWED_CHECK_CONCLUSIONS = {"success", "skipped", "neutral"}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=live_readback reason={reason}", file=sys.stderr)
    sys.exit(1)

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"))
    except Exception:
        hold("malformed_json")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

try:
    exp_pr = int(exp_pr_s)
except ValueError:
    hold("invalid_pr_number")
if exp_pr < 1:
    hold("invalid_pr_number")

pr = strict_load(pr_p)
files = strict_load(files_p)
checks = strict_load(checks_p)
comp = strict_load(cmp_p)
runs = strict_load(runs_p)
ev = strict_load(ev_p)

if type(pr) is not dict or type(files) is not list or type(comp) is not dict or type(ev) is not dict:
    hold("schema_mismatch")

ev_pr = ev.get("pin_pr")
ev_nd = ev.get("nondial_nowriter")
if type(ev_pr) is not dict or type(ev_nd) is not dict:
    hold("evidence_schema_mismatch")

if pr.get("number") != exp_pr or ev_pr.get("pr_number") != exp_pr:
    hold("live_pr_number_mismatch")
if pr.get("state") != "closed" or pr.get("merged") is not True:
    hold("live_pr_not_merged")
base_obj = pr.get("base")
if type(base_obj) is not dict or base_obj.get("ref") != "main":
    hold("live_pr_wrong_base_branch")
if pr.get("changed_files") != 1:
    hold("live_pr_changed_files_count_violation")
if pr.get("merge_commit_sha") != ev_pr.get("merge_commit_sha"):
    hold("live_pr_merge_sha_mismatch")
if pr.get("merged_at") != ev_pr.get("merged_at"):
    hold("live_pr_merged_at_mismatch")
parse_ts(pr.get("merged_at"))
pr_body = pr.get("body")
if type(pr_body) is not str or exp_fp not in pr_body:
    hold("live_pr_body_fingerprint_missing")

if len(files) != 1 or type(files[0]) is not dict:
    hold("live_pr_files_violation")
f0 = files[0]
if f0.get("filename") != want_pin_rel or f0.get("status") not in {"modified", "added"} or f0.get("previous_filename") is not None:
    hold("live_pr_files_violation")

if comp.get("status") not in {"identical", "ahead"}:
    hold("live_pr_merge_not_ancestor_of_head")

check_list = checks.get("check_runs") if type(checks) is dict else checks
if type(check_list) is not list or len(check_list) == 0:
    hold("live_pr_checks_missing")
for cr in check_list:
    if type(cr) is not dict:
        hold("live_pr_checks_malformed")
    if cr.get("status") != "completed" or cr.get("conclusion") not in ALLOWED_CHECK_CONCLUSIONS:
        hold("live_pr_checks_not_concluded")

freeze_start_dt = parse_ts(ev_nd.get("verified_at"))
run_list = runs.get("workflow_runs") if type(runs) is dict else runs
if type(run_list) is not list:
    hold("live_runs_malformed")
for r in run_list:
    if type(r) is not dict:
        hold("live_runs_malformed")
    st = r.get("status")
    if st != "completed":
        hold("live_uncontained_active_run")
    r_created = parse_ts(r.get("created_at"))
    if r_created >= freeze_start_dt and r.get("conclusion") != "skipped":
        hold("live_uncontained_freeze_window_run")

print(f"PASS stage=live_readback pr={exp_pr} merge_sha={pr['merge_commit_sha']} checks={len(check_list)}")
PY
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

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("malformed_json")
    data = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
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
  local parity_json="${1:-}" att_json="${2:-}" web2_id_json="${3:-}" expected_fp="${4:-}" pin_merge_sha="${5:-}" pin_merge_ts="${6:-}" infra_dir="${7:-$(_whkg_repo_root)/apps/web-platform/infra}" freeze_rev_ts="${8:-}" web2_pin_file="${9:-}"
  if [[ -z "$parity_json" || ! -r "$parity_json" || -z "$att_json" || ! -r "$att_json" || -z "$web2_id_json" || ! -r "$web2_id_json" || -z "$expected_fp" || -z "$pin_merge_sha" || -z "$pin_merge_ts" ]]; then
    echo "VERDICT=HOLD stage=parity reason=missing_input" >&2
    return 1
  fi
  if [[ -z "$web2_pin_file" ]]; then
    web2_pin_file="$(_whkg_repo_root)/apps/web-platform/infra/web-2-ssh-host-key.pub"
  fi

  local census_json
  census_json="$(web1_hostkey_derive_provisioner_census "$infra_dir")" || return 1

  python3 -I - "$parity_json" "$att_json" "$web2_id_json" "$expected_fp" "$pin_merge_sha" "$pin_merge_ts" "$census_json" "$freeze_rev_ts" "$web2_pin_file" <<'PY'
import datetime
import json
import os
import re
import subprocess
import sys

par_path, att_path, w2_path, w1_fp, merge_sha, merge_ts, census_raw, freeze_ts, w2_pin_path = sys.argv[1:10]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
NUM_STR_RE = re.compile(r"\A[1-9][0-9]*\Z")
UUID_RE = re.compile(r"\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z")
FP_RE = re.compile(r"\ASHA256:[A-Za-z0-9+/]{43}\Z")
HEX64 = re.compile(r"\A[0-9a-f]{64}\Z")

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=parity reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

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
    if len(parts) < 2 or not FP_RE.fullmatch(parts[1]):
        hold("ssh_keygen_invalid_output")
    return parts[1]

par = strict_load(par_path)
att = strict_load(att_path)
w2 = strict_load(w2_path)
try:
    census = json.loads(census_raw)
except Exception:
    hold("malformed_json")

want_top = {"verified_at", "web1_inventory_sha256", "web1_serve_row_id", "web1_items", "web2_items"}
if type(par) is not dict or set(par.keys()) != want_top:
    hold("parity_schema_mismatch")

want_w2_id = {"server_id", "boot_id", "host_key_fp", "inventory_sha256", "serve_row_id"}
if type(w2) is not dict or set(w2.keys()) != want_w2_id:
    hold("web2_identity_schema_mismatch")
if (
    type(w2["server_id"]) is not str or not NUM_STR_RE.fullmatch(w2["server_id"])
    or type(w2["boot_id"]) is not str or not UUID_RE.fullmatch(w2["boot_id"])
    or type(w2["host_key_fp"]) is not str or not FP_RE.fullmatch(w2["host_key_fp"])
    or type(w2["inventory_sha256"]) is not str or not HEX64.fullmatch(w2["inventory_sha256"])
    or type(w2["serve_row_id"]) is not str or not w2["serve_row_id"].strip()
):
    hold("web2_identity_schema_mismatch")

# Fail-closed anchor against committed web-2 pin
if not w2_pin_path or not os.path.isfile(w2_pin_path):
    hold("web2_pin_missing")
try:
    w2_raw = open(w2_pin_path, "rb").read().decode("utf-8", errors="strict").replace("\r", "")
except (OSError, UnicodeDecodeError):
    hold("web2_pin_invalid")
w2_key_lines = [ln.strip() for ln in w2_raw.splitlines() if ln.strip() and not ln.strip().startswith("#")]
if len(w2_key_lines) != 1:
    hold("web2_pin_invalid")
w2_committed_fp = ssh_fp_of_keyline(w2_key_lines[0])
if w2["host_key_fp"] != w2_committed_fp:
    hold("web2_identity_pin_mismatch")

merge_dt = parse_ts(merge_ts)
par_dt = parse_ts(par["verified_at"])
freeze_dt = parse_ts(freeze_ts) if freeze_ts else None
if par_dt <= merge_dt:
    hold("parity_pre_merge")
if freeze_dt is not None and par_dt < freeze_dt:
    hold("parity_pre_freeze_revalidation")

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
        item_dt = parse_ts(it["verified_at"])
        if item_dt <= merge_dt:
            hold("parity_item_pre_merge")
        if freeze_dt is not None and item_dt < freeze_dt:
            hold("parity_item_pre_freeze_revalidation")
        if item_dt > par_dt:
            hold("parity_item_after_summary")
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

# 7. Full post-R chronology grader (supports stage=post_r_pin_verify [stages 1-4] and post_r_parity_verify [all 7 stages])
web1_hostkey_grade_chronology() {
  _whkg_no_xtrace || return $?
  local bundle_json="${1:-}" att_json="${2:-}" candidate_pin="${3:-}" web2_id_json="${4:-}" infra_dir="${5:-$(_whkg_repo_root)/apps/web-platform/infra}" stage="${6:-post_r_parity_verify}" expected_fp="${7:-}" expected_pr_num="${8:-}" manifest_collected_at="${9:-}" web2_pin_file="${10:-}"
  if [[ -z "$bundle_json" || ! -r "$bundle_json" || -z "$att_json" || ! -r "$att_json" || -z "$candidate_pin" || ! -r "$candidate_pin" || -z "$web2_id_json" || ! -r "$web2_id_json" ]]; then
    echo "VERDICT=HOLD stage=chronology reason=missing_input" >&2
    return 1
  fi
  if [[ "$stage" != "post_r_pin_verify" && "$stage" != "post_r_parity_verify" ]]; then
    echo "VERDICT=HOLD stage=chronology reason=invalid_stage" >&2
    return 1
  fi

  local scratch rc=0
  # Per-function RETURN trap owns the scratch dir cleanly without touching EXIT (ADR-129).
  scratch="$(mktemp -d)" || { echo "VERDICT=HOLD stage=chronology reason=scratch_dir_failed" >&2; return 1; }
  if [[ -z "$scratch" || ! -d "$scratch" ]]; then
    echo "VERDICT=HOLD stage=chronology reason=scratch_dir_failed" >&2
    return 1
  fi
  trap 'rm -rf -- "$scratch"' RETURN

  local meta
  meta=$(python3 -I - "$bundle_json" "$scratch" "$stage" "$expected_fp" "$expected_pr_num" "$manifest_collected_at" <<'PY'
import datetime
import json
import os
import re
import sys

bundle_path, out_dir, stage, exp_fp, exp_pr_s, collected_at_s = sys.argv[1:7]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
BASE_REQUIRED = {
    "attestation_at", "nondial_nowriter", "offhost_emission",
    "admin_ips_comparison", "pin_pr", "release_runs",
}
FULL_REQUIRED = BASE_REQUIRED | {"freeze_revalidation", "parity"}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=chronology reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

try:
    raw = open(bundle_path, "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("malformed_json")
    b = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
except Exception:
    hold("malformed_json")

want_keys = FULL_REQUIRED if stage == "post_r_parity_verify" else BASE_REQUIRED
if type(b) is not dict or set(b.keys()) != want_keys:
    hold("bundle_schema_mismatch")

try:
    t_nd = parse_ts(b["nondial_nowriter"]["verified_at"])
    t_att = parse_ts(b["attestation_at"])
    t_off = parse_ts(b["offhost_emission"]["emitted_at"])
    t_adm = parse_ts(b["admin_ips_comparison"]["compared_at"])
    t_mrg = parse_ts(b["pin_pr"]["merged_at"])
except (KeyError, TypeError):
    hold("missing_stage_timestamp")

if stage == "post_r_parity_verify":
    try:
        t_frz = parse_ts(b["freeze_revalidation"]["revalidated_at"])
        t_par = parse_ts(b["parity"]["verified_at"])
    except (KeyError, TypeError):
        hold("missing_stage_timestamp")
    if not (t_nd <= t_att <= t_off <= t_adm <= t_mrg < t_frz <= t_par):
        hold("chronology_order_violation")
    end_dt = t_par
    anchor_dt = t_frz
    frz_s = b["freeze_revalidation"]["revalidated_at"]
    keys_to_dump = ("nondial_nowriter", "offhost_emission", "admin_ips_comparison", "pin_pr", "release_runs", "freeze_revalidation", "parity")
else:
    if not (t_nd <= t_att <= t_off <= t_adm <= t_mrg):
        hold("chronology_order_violation")
    end_dt = t_mrg
    anchor_dt = t_mrg
    frz_s = ""
    keys_to_dump = ("nondial_nowriter", "offhost_emission", "admin_ips_comparison", "pin_pr", "release_runs")

if collected_at_s:
    coll_dt = parse_ts(collected_at_s)
    if end_dt > coll_dt + datetime.timedelta(minutes=5):
        hold("evidence_timestamp_future_vs_manifest")
    if coll_dt - anchor_dt > datetime.timedelta(hours=24):
        hold("evidence_timestamp_stale_vs_manifest")

fp = b["offhost_emission"].get("fingerprint_sha256", "")
pr_num = b["pin_pr"].get("pr_number")
if exp_fp and fp != exp_fp:
    hold("manifest_fingerprint_mismatch")
if exp_pr_s:
    try:
        exp_pr = int(exp_pr_s)
    except ValueError:
        hold("manifest_pr_number_mismatch")
    if pr_num != exp_pr:
        hold("manifest_pr_number_mismatch")

for k in keys_to_dump:
    with open(os.path.join(out_dir, f"{k}.json"), "w", encoding="utf-8") as fh:
        json.dump(b[k], fh)

msha = b["pin_pr"].get("merge_commit_sha", "")
mts = b["pin_pr"].get("merged_at", "")
print(f"{fp}\t{msha}\t{mts}\t{frz_s}")
PY
  ) || rc=$?

  if [[ "$rc" -ne 0 ]]; then
    rm -rf -- "$scratch"
    return "$rc"
  fi

  local fp msha mts frz_ts srv boot
  IFS=$'\t' read -r fp msha mts frz_ts <<< "$meta"

  if ! web1_hostkey_verify_nondial_nowriter "$scratch/nondial_nowriter.json" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi
  if ! web1_hostkey_verify_offhost_and_admin_ips "$att_json" "$scratch/offhost_emission.json" "$scratch/admin_ips_comparison.json" "$candidate_pin" "$web2_id_json" "$web2_pin_file" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi
  if ! web1_hostkey_verify_pin_pr_containment "$scratch/pin_pr.json" "$scratch/release_runs.json" "$fp" "$candidate_pin" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi

  srv=$(jq -r '.new_server_id' "$att_json")
  boot=$(jq -r '.boot_id' "$att_json")

  if [[ "$stage" == "post_r_pin_verify" ]]; then
    rm -rf -- "$scratch"
    echo "VERDICT=PIN_VERIFIED_AWAITING_PARITY phase=HOSTKEY_CAPTURE server_id=${srv} boot_id=${boot} fingerprint=${fp}"
    return 0
  fi

  if ! web1_hostkey_verify_fresh_freeze_revalidation "$scratch/freeze_revalidation.json" "$mts" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi
  if ! web1_hostkey_grade_parity "$scratch/parity.json" "$att_json" "$web2_id_json" "$fp" "$msha" "$mts" "$infra_dir" "$frz_ts" "$web2_pin_file" >/dev/null; then
    rm -rf -- "$scratch"
    return 1
  fi

  rm -rf -- "$scratch"
  echo "VERDICT=ELIGIBLE_FOR_SERVE_GATE phase=HOSTKEY_CAPTURE server_id=${srv} boot_id=${boot} fingerprint=${fp} web1_parity=${WHKG_EXPECTED_WEB1_PROVISIONERS}/${WHKG_EXPECTED_WEB1_PROVISIONERS} web2_parity=${WHKG_EXPECTED_WEB2_PROVISIONERS}/${WHKG_EXPECTED_WEB2_PROVISIONERS}"
  return 0
}
