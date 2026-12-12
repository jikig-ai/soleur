#!/usr/bin/env bash
#
# Drift guard (Guard 2): hcloud_firewall.web MUST NOT open TCP port 9000 (webhook.service)
# OR TCP port 9443 (soleur-webhook-tls.service, #13782 / ADR-344), any port range straddling
# 9000 or 9443, or port = "any" on the public interface (#5274 Phase 3, ADR-068).
#
# Comment-stripped structural parser over resource "hcloud_firewall" "web" in firewall.tf,
# paired with a mutation matrix (9443 open, 9400-9500 range, port="any", empty rules, and
# non-canonical valid port 8080/9444 control).
#
# Run: bash apps/web-platform/infra/firewall-9000-deny.test.sh
# Registered in .github/workflows/infra-validation.yml.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FW="${DIR}/firewall.tf"

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); cases=$((cases + 1)); }
fail() { fails=$((fails + 1)); cases=$((cases + 1)); echo "FAIL: $1" >&2; }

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

# Instrument self-test (ADR-193)
_sp=$passes; _sf=$fails; _sc=$cases
pass
fail "self-test probe (expected, unwound)" 2>/dev/null
if (( passes != _sp + 1 || fails != _sf + 1 || cases != _sc + 2 )); then
  printf '[FATAL] firewall-9000-deny.test.sh: instrument self-test failed\n' >&2
  exit 1
fi
passes=$_sp; fails=$_sf; cases=$_sc

[ -f "$FW" ] || { echo "FAIL: firewall.tf not found at $FW" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/check_fw.py" <<'PY'
import re, sys

DENIED_PORTS = (9000, 9443)

def strip_hcl_comments(text):
    out = []
    in_block = False
    for line in text.splitlines():
        if in_block:
            if "*/" in line:
                line = line.split("*/", 1)[1]
                in_block = False
            else:
                out.append("")
                continue
        s = line.lstrip()
        if s.startswith("#") or s.startswith("//"):
            out.append("")
            continue
        if "/*" in line:
            head, rest = line.split("/*", 1)
            if "*/" in rest:
                line = head + rest.split("*/", 1)[1]
            else:
                line = head
                in_block = True
        out.append(line)
    return "\n".join(out)

def extract_block(text, header_re):
    m = re.search(header_re, text)
    if not m:
        return None
    i = m.end() - 1
    depth = 0
    for j in range(i, len(text)):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return text[m.start():j + 1]
    return None

def extract_rules(web_blk):
    rules = []
    idx = 0
    while True:
        m = re.search(r'\brule\s*\{', web_blk[idx:])
        if not m:
            break
        start = idx + m.start()
        brace = idx + m.end() - 1
        depth = 0
        for j in range(brace, len(web_blk)):
            if web_blk[j] == "{":
                depth += 1
            elif web_blk[j] == "}":
                depth -= 1
                if depth == 0:
                    rules.append(web_blk[start:j + 1])
                    idx = j + 1
                    break
        else:
            break
    return rules

raw = open(sys.argv[1]).read()
clean = strip_hcl_comments(raw)
web_blk = extract_block(clean, r'resource\s+"hcloud_firewall"\s+"web"\s*\{')
if not web_blk:
    print("FAIL: resource hcloud_firewall.web not found")
    sys.exit(1)

rules = extract_rules(web_blk)
if len(rules) < 1:
    print("FAIL: extracted 0 rules from hcloud_firewall.web (vacuity floor >= 1)")
    sys.exit(1)

errs = []
tcp_ports_seen = 0
for rule in rules:
    dir_m = re.search(r'\bdirection\s*=\s*"([^"]+)"', rule)
    proto_m = re.search(r'\bprotocol\s*=\s*"([^"]+)"', rule)
    port_m = re.search(r'\bport\s*=\s*"([^"]+)"', rule)
    direction = dir_m.group(1) if dir_m else ""
    proto = proto_m.group(1) if proto_m else ""
    if direction != "in" or proto != "tcp":
        continue
    if not port_m:
        errs.append("inbound tcp rule missing port attribute")
        continue
    tcp_ports_seen += 1
    pval = port_m.group(1).strip().lower()
    if pval == "any":
        errs.append('hcloud_firewall.web opens port = "any" — exposes 9000 and 9443')
        continue
    if "-" in pval:
        lo_s, hi_s = pval.split("-", 1)
        if lo_s.isdigit() and hi_s.isdigit():
            lo, hi = int(lo_s), int(hi_s)
            for dp in DENIED_PORTS:
                if lo <= dp <= hi:
                    errs.append(f"hcloud_firewall.web opens port range {pval} straddling {dp}")
        else:
            errs.append(f"unparseable port range: {pval}")
    elif pval.isdigit():
        p = int(pval)
        if p in DENIED_PORTS:
            errs.append(f"hcloud_firewall.web opens denied port {p}")
    else:
        errs.append(f"unparseable port value: {pval}")

if tcp_ports_seen < 2:
    errs.append(f"extracted <2 inbound tcp ports (got {tcp_ports_seen}) — parser drift")

if errs:
    for e in errs:
        print(e)
    sys.exit(1)
print(f"OK: {len(rules)} rules ({tcp_ports_seen} inbound tcp) deny {DENIED_PORTS} and any")
PY

# Real firewall.tf must pass.
if _out="$(python3 "$TMP/check_fw.py" "$FW" 2>&1)"; then pass; else fail "real firewall.tf: $_out"; fi

# Helper to append a mutated rule inside hcloud_firewall.web
_run_fw_mut() {
  local label="$1" py_mut="$2" expect_rc="$3" needle="$4"
  local mf="$TMP/fw_${cases}.tf"
  assert_fixture_dir "$TMP"
  python3 - "$FW" "$mf" "$py_mut" <<'PY'
import sys
src, dst, code = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(src).read()
ns = {"s": s}
exec(code, ns)
assert ns["s"] != s, "mutation was a no-op"
open(dst, "w").write(ns["s"])
PY
  local mout mrc=0
  mout="$(python3 "$TMP/check_fw.py" "$mf" 2>&1)" || mrc=$?
  if [[ "$expect_rc" == "0" ]]; then
    if [[ "$mrc" -eq 0 ]]; then pass
    else fail "$label expected PASS (rc=$mrc out=$mout)"; fi
  else
    if [[ "$mrc" -ne 0 && "$mout" == *"$needle"* ]]; then pass
    else fail "$label expected RED with '$needle' (rc=$mrc out=$mout)"; fi
  fi
}

# M1: open port 9443 (and port 9000) after existing compliant rules
_run_fw_mut "M1a: open port 9443" \
  's = s.replace("  # HTTPS (restricted to CF edge IPs only, #1836)\n", "  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9443\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n  # HTTPS (restricted to CF edge IPs only, #1836)\n", 1)' \
  1 "9443"
_run_fw_mut "M1b: open port 9000" \
  's = s.replace("  # HTTPS (restricted to CF edge IPs only, #1836)\n", "  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9000\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n  # HTTPS (restricted to CF edge IPs only, #1836)\n", 1)' \
  1 "9000"

# M2: straddling range 9400-9500 AND port = "any"
_run_fw_mut "M2a: straddling range 9400-9500" \
  's = s.replace("  # HTTPS (restricted to CF edge IPs only, #1836)\n", "  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9400-9500\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n  # HTTPS (restricted to CF edge IPs only, #1836)\n", 1)' \
  1 "straddling 9443"
_run_fw_mut "M2b: port = any" \
  's = s.replace("  # HTTPS (restricted to CF edge IPs only, #1836)\n", "  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"any\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n  # HTTPS (restricted to CF edge IPs only, #1836)\n", 1)' \
  1 'port = "any"'

# M3: empty hcloud_firewall.web rules (vacuity floor)
_run_fw_mut "M3: empty rules" \
  's = "resource \"hcloud_firewall\" \"web\" {\n  name = \"empty\"\n}\n"' \
  1 "0 rules"

# M4: non-canonical valid firewall adding unrelated port 8080 and 9444 MUST PASS
_run_fw_mut "M4: non-canonical valid port 8080 & 9444" \
  's = s.replace("  # HTTPS (restricted to CF edge IPs only, #1836)\n", "  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"8080\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9444\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n  # HTTPS (restricted to CF edge IPs only, #1836)\n", 1)' \
  0 ""

# Anti-vacuity floor (AP-023)
FLOOR=7
if [[ "$cases" -lt "$FLOOR" ]]; then
  printf '[FATAL] firewall-9000-deny.test.sh anti-vacuity floor: only %d assertions ran (floor %d)\n' "$cases" "$FLOOR" >&2
  exit 1
fi

echo "firewall-9000-deny: ${passes} passed, ${fails} failed (${cases} assertions, floor ${FLOOR})"
[ "$fails" -eq 0 ]
