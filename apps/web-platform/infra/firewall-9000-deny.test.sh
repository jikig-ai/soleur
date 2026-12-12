#!/usr/bin/env bash
#
# Drift guard (Guard 2): hcloud_firewall.web MUST NOT open TCP port 9000 (webhook.service)
# OR TCP port 9443 (soleur-webhook-tls.service, #13782 / ADR-346), any port range straddling
# 9000 or 9443, or port = "any" on the public interface (#5274 Phase 3, ADR-068).
#
# String/heredoc/comment-aware HCL structural parser over every hcloud_firewall attached to
# hcloud_server.web in apps/web-platform/infra/*.tf (rejecting override.tf / *_override.tf / *.tf.json),
# covering static `rule { ... }`, `dynamic "rule" { content { ... } }`, `apply_to`, inline `firewall_ids`,
# `label_selector` attachments, duplicate attachments, `count`/`for_each` disabling, and full-fleet
# `server_ids` coverage, failing closed on non-literal or HCL2-templated (`${...}`/`%{...}`) attributes.
#
# CONTRACT & RESIDUALS:
#   Guards: every root-level `hcloud_firewall`, `hcloud_firewall_attachment`, and `hcloud_server.web`
#           in `apps/web-platform/infra/*.tf` using literal HCL attributes.
#   R1 (residual): third-party Terraform child modules (`module "..."`) are outside this root-module
#                  static sweep (checked separately by `terraform-target-parity.test.ts` and plan gates).
#   R2 (residual): out-of-band Hetzner Cloud console / API firewall mutations outside Terraform are
#                  caught by `scheduled-terraform-drift.yml`, not this static file guard.
#
# Run: bash apps/web-platform/infra/firewall-9000-deny.test.sh
# Registered in .github/workflows/infra-validation.yml (via run-registered-suites.sh auto-glob).

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FW="${DIR}/firewall.tf"

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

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

# Instrument self-test (ADR-193 / AP-023): pass/fail move ONLY their own counter; cases moves at call site.
_sp=$passes; _sf=$fails; _sc=$cases
pass
fail "self-test probe (expected, unwound)" 2>/dev/null
if (( passes != _sp + 1 || fails != _sf + 1 || cases != _sc )); then
  printf '[FATAL] firewall-9000-deny.test.sh: instrument self-test failed\n' >&2
  exit 1
fi
passes=$_sp; fails=$_sf; cases=$_sc

[ -f "$FW" ] || { printf '[FATAL] firewall.tf not found at %s\n' "$FW" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/check_fw.py" <<'PY'
import glob, os, re, sys

DENIED_PORTS = (9000, 9443)

def strip_hcl_comments_and_heredocs(text):
    """String- and heredoc-aware comment stripper (replaces comments/heredocs with spaces)."""
    out = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        # Double-quoted HCL string: keep verbatim (so # or /* inside strings does not start comments)
        if ch == '"':
            out.append(ch)
            i += 1
            while i < n:
                c = text[i]
                out.append(c)
                i += 1
                if c == '\\' and i < n:
                    out.append(text[i])
                    i += 1
                elif c == '"':
                    break
            continue
        # Heredoc <<EOF or <<-EOF
        if text.startswith("<<", i):
            m = re.match(r'<<-?([A-Za-z_][A-Za-z0-9_]*)\r?\n', text[i:])
            if m:
                tag = m.group(1)
                end_re = re.compile(rf'(?m)^[ \t]*{re.escape(tag)}[ \t]*\r?$')
                start_body = i + m.end()
                em = end_re.search(text, start_body)
                if em:
                    out.append('""\n')
                    i = em.end()
                    continue
        # Line comment # or //
        if ch == '#' or text.startswith("//", i):
            while i < n and text[i] != '\n':
                i += 1
            continue
        # Block comment /* ... */
        if text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end == -1:
                break
            out.append(" " * (text[i:end + 2].count("\n") and 1 or 1))
            out.append("\n" * text[i:end + 2].count("\n"))
            i = end + 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)

def find_matching_brace(text, open_idx):
    depth = 0
    in_str = False
    i = open_idx
    n = len(text)
    while i < n:
        c = text[i]
        if in_str:
            if c == '\\' and i + 1 < n:
                i += 2
                continue
            if c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c == '{':
                depth += 1
            elif c == '}':
                depth -= 1
                if depth == 0:
                    return i
        i += 1
    return -1

def extract_all_blocks(text, header_re):
    blocks = []
    pos = 0
    while True:
        m = re.search(header_re, text[pos:])
        if not m:
            break
        start = pos + m.start()
        brace = pos + m.end() - 1
        end = find_matching_brace(text, brace)
        if end == -1:
            blocks.append((m.groups(), text[start:]))
            break
        blocks.append((m.groups(), text[start:end + 1]))
        pos = end + 1
    return blocks

def extract_rules(fw_blk):
    """Extract both static `rule { ... }` and `dynamic "rule" { ... content { ... } }` blocks."""
    rules = []
    for _, blk in extract_all_blocks(fw_blk, r'\brule\s*\{'):
        rules.append(("static", blk))
    for _, dyn in extract_all_blocks(fw_blk, r'\bdynamic\s+"rule"\s*\{'):
        contents = extract_all_blocks(dyn, r'\bcontent\s*\{')
        if not contents:
            rules.append(("dynamic-no-content", dyn))
        for _, cblk in contents:
            rules.append(("dynamic", cblk))
    return rules

def parse_literal_attr(rule_blk, attr):
    m = re.search(rf'(?m)^\s*{attr}\s*=\s*(.+?)\s*$', rule_blk)
    if not m:
        return None, None
    raw_val = m.group(1).strip()
    sm = re.fullmatch(r'"([^"]*)"', raw_val)
    if sm and "${" not in sm.group(1) and "%{" not in sm.group(1):
        return "literal", sm.group(1)
    return "non-literal", raw_val

target = sys.argv[1]
errs = []

if os.path.isdir(target):
    overrides = sorted(
        p for p in glob.glob(os.path.join(target, "*.tf"))
        if os.path.basename(p) == "override.tf" or os.path.basename(p).endswith("_override.tf")
    ) + sorted(glob.glob(os.path.join(target, "*.tf.json")))
    if overrides:
        errs.append(f"unsupported override/json files in infra dir: {[os.path.basename(p) for p in overrides]}")
    tf_files = sorted(glob.glob(os.path.join(target, "*.tf")))
else:
    tf_files = [target]

fw_by_name = {}
attachments = []
attach_names_seen = set()
for path in tf_files:
    clean = strip_hcl_comments_and_heredocs(open(path).read())
    bn = os.path.basename(path)
    for groups, blk in extract_all_blocks(clean, r'resource\s+"hcloud_firewall"\s+"([^"]+)"\s*\{'):
        name = groups[0]
        if name in fw_by_name:
            errs.append(f"duplicate resource hcloud_firewall.{name}")
        fw_by_name[name] = (bn, blk)
    for groups, blk in extract_all_blocks(clean, r'resource\s+"hcloud_firewall_attachment"\s+"([^"]+)"\s*\{'):
        aname = groups[0]
        if aname in attach_names_seen:
            errs.append(f"duplicate resource hcloud_firewall_attachment.{aname}")
        attach_names_seen.add(aname)
        attachments.append((bn, aname, blk))
    for _, wblk in extract_all_blocks(clean, r'resource\s+"hcloud_server"\s+"web"\s*\{'):
        m_fids = re.search(r'(?m)^\s*firewall_ids\s*=\s*(.+?)\s*$', wblk)
        if m_fids:
            for fm in re.finditer(r'hcloud_firewall\.([A-Za-z0-9_-]+)\.id\b', m_fids.group(1)):
                attachments.append((bn, f"inline:{fm.group(1)}", f"firewall_id = hcloud_firewall.{fm.group(1)}.id\nserver_ids = [for h in hcloud_server.web : h.id]"))
            if not re.search(r'hcloud_firewall\.([A-Za-z0-9_-]+)\.id\b', m_fids.group(1)):
                errs.append(f"hcloud_server.web inline firewall_ids uses non-literal expression: {m_fids.group(1)}")

if "web" not in fw_by_name:
    print("FAIL: resource hcloud_firewall.web not found")
    sys.exit(1)

# Check inline apply_to blocks on every hcloud_firewall (Hetzner allows attaching via apply_to server/label_selector).
web_attached_fws = []
for fw_name, (_, fw_blk) in fw_by_name.items():
    for _, ablk in extract_all_blocks(fw_blk, r'\bapply_to\s*\{'):
        if re.search(r'hcloud_server\.web\b|label_selector\b', ablk) or re.search(r'\bserver\s*=\s*(?!hcloud_server\.(?:inngest|registry|git_data|bastion)\b)', ablk):
            web_attached_fws.append(fw_name)

# Collect EVERY hcloud_firewall attached to hcloud_server.web (additive Hetzner firewalls union rules).
web_attach_ok = False
for _, aname, ablk in attachments:
    if re.search(r'\blabel_selectors?\b', ablk):
        fm = re.search(r'\bfirewall_id\s*=\s*hcloud_firewall\.([A-Za-z0-9_-]+)\.id\b', ablk)
        if fm:
            web_attached_fws.append(fm.group(1))
        else:
            errs.append(f"hcloud_firewall_attachment.{aname} uses label_selector with non-literal firewall_id")
        continue
    if re.search(r'\bserver_ids\b.*hcloud_server\.web\b', ablk, re.S) or re.search(r'\bserver_ids\s*=\s*local\.', ablk):
        fm = re.search(r'\bfirewall_id\s*=\s*hcloud_firewall\.([A-Za-z0-9_-]+)\.id\b', ablk)
        if not fm:
            errs.append(f"hcloud_firewall_attachment.{aname} attaches non-literal firewall_id to hcloud_server.web")
        else:
            fw_name = fm.group(1)
            web_attached_fws.append(fw_name)
            if aname == "web" and fw_name == "web":
                if re.search(r'(?m)^\s*(count|for_each)\s*=', ablk):
                    errs.append("hcloud_firewall_attachment.web must not carry conditional count/for_each")
                elif not re.search(r'\bserver_ids\s*=\s*\[for\s+\w+\s+in\s+hcloud_server\.web\s*:\s*\w+\.id\]', ablk):
                    errs.append("hcloud_firewall_attachment.web server_ids must cover full hcloud_server.web fleet ([for h in hcloud_server.web : h.id])")
                else:
                    web_attach_ok = True

if not web_attach_ok:
    errs.append("resource hcloud_firewall_attachment.web missing or does not bind hcloud_firewall.web.id to full hcloud_server.web fleet")

total_rules = 0
tcp_ports_seen = 0
for fw_name in sorted(set(web_attached_fws) | {"web"}):
    if fw_name not in fw_by_name:
        errs.append(f"attached firewall hcloud_firewall.{fw_name} not defined")
        continue
    _, fw_blk = fw_by_name[fw_name]
    rules = extract_rules(fw_blk)
    if fw_name == "web" and len(rules) < 1:
        print("FAIL: extracted 0 rules from hcloud_firewall.web (vacuity floor >= 1)")
        sys.exit(1)
    total_rules += len(rules)
    for kind, rule in rules:
        if kind == "dynamic-no-content":
            errs.append(f'hcloud_firewall.{fw_name}: dynamic "rule" block missing content {{ ... }}')
            continue
        dk, dval = parse_literal_attr(rule, "direction")
        pk, pval_proto = parse_literal_attr(rule, "protocol")
        if dk != "literal":
            errs.append(f"hcloud_firewall.{fw_name}: non-literal or missing direction in {kind} rule: {dval!r}")
            continue
        if pk != "literal":
            errs.append(f"hcloud_firewall.{fw_name}: non-literal or missing protocol in {kind} rule: {pval_proto!r}")
            continue
        if dval != "in" or pval_proto != "tcp":
            continue
        port_k, port_v = parse_literal_attr(rule, "port")
        if port_k != "literal":
            errs.append(f"hcloud_firewall.{fw_name}: non-literal or missing port in inbound tcp {kind} rule: {port_v!r}")
            continue
        tcp_ports_seen += 1
        pval = port_v.strip().lower()
        if pval == "any":
            errs.append(f'hcloud_firewall.{fw_name} opens port = "any" — exposes 9000 and 9443')
            continue
        if "-" in pval:
            lo_s, hi_s = pval.split("-", 1)
            if lo_s.isdigit() and hi_s.isdigit():
                lo, hi = int(lo_s), int(hi_s)
                for dp in DENIED_PORTS:
                    if lo <= dp <= hi:
                        errs.append(f"hcloud_firewall.{fw_name} opens port range {pval} straddling {dp}")
            else:
                errs.append(f"hcloud_firewall.{fw_name}: unparseable port range: {pval}")
        elif pval.isdigit():
            p = int(pval)
            if p in DENIED_PORTS:
                errs.append(f"hcloud_firewall.{fw_name} opens denied port {p}")
        else:
            errs.append(f"hcloud_firewall.{fw_name}: unparseable port value: {pval}")

if tcp_ports_seen < 3:
    errs.append(f"extracted <3 inbound tcp rules (got {tcp_ports_seen}; static + dynamic) — parser drift")

if errs:
    for e in errs:
        print(e)
    sys.exit(1)
print(f"OK: {total_rules} rules across {len(set(web_attached_fws) | {'web'})} web firewall(s) ({tcp_ports_seen} inbound tcp) deny {DENIED_PORTS} and any")
PY

# Real infra dir (all *.tf) must pass.
cases=$((cases + 1))
if _out="$(python3 "$TMP/check_fw.py" "$DIR" 2>&1)"; then pass; else fail "real infra dir: $_out"; fi

# Helper to mutate firewall.tf and assert exact expected exit code + reason needle.
_run_fw_mut() {
  local label="$1" py_mut="$2" expect_rc="$3" needle="$4"
  local mf="$TMP/fw_${cases}.tf"
  assert_fixture_dir "$TMP"
  cases=$((cases + 1))
  if ! python3 - "$FW" "$mf" "$py_mut" <<'PY'
import sys
src, dst, code = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(src).read()
ns = {"s": s}
exec(code, ns)
assert ns["s"] != s, "mutation was a no-op"
open(dst, "w").write(ns["s"])
PY
  then
    fail "$label: mutator failed to land"
    return
  fi
  local mout mrc=0
  mout="$(python3 "$TMP/check_fw.py" "$mf" 2>&1)" || mrc=$?
  if [[ "$expect_rc" == "0" ]]; then
    if [[ "$mrc" -eq 0 ]]; then pass
    else fail "$label expected PASS (rc=$mrc out=$mout)"; fi
  else
    if [[ "$mrc" -eq 1 && "$mout" == *"$needle"* ]]; then pass
    else fail "$label expected RED(rc=1) with '$needle' (rc=$mrc out=$mout)"; fi
  fi
}

# Structural insertion anchor (independent of prose comments)
ANCHOR='resource "hcloud_firewall" "web" {'

# M1a/M1b: open static port 9443 and port 9000
_run_fw_mut "M1a: open static port 9443" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9443\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n', 1)" \
  1 "9443"
_run_fw_mut "M1b: open static port 9000" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9000\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n', 1)" \
  1 "9000"

# M2a/M2b: straddling range 9400-9500 AND port = "any"
_run_fw_mut "M2a: straddling range 9400-9500" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9400-9500\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n', 1)" \
  1 "straddling 9443"
_run_fw_mut "M2b: port = any" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"any\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n', 1)" \
  1 'port = "any"'

# M3: dynamic "rule" opening 9443 MUST fail (SEC-02 / TD-01 / G2-01)
_run_fw_mut "M3: dynamic rule opening 9443" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  dynamic \"rule\" {\n    for_each = [1]\n    content {\n      direction = \"in\"\n      protocol = \"tcp\"\n      port = \"9443\"\n      source_ips = [\"0.0.0.0/0\"]\n    }\n  }\n', 1)" \
  1 "9443"

# M4: non-literal protocol MUST fail closed (G2-02)
_run_fw_mut "M4: non-literal protocol" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  rule {\n    direction = \"in\"\n    protocol = var.proto\n    port = \"9443\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n', 1)" \
  1 "non-literal or missing protocol"

# M5: empty hcloud_firewall.web rules (vacuity floor)
_run_fw_mut "M5: empty rules" \
  's = "resource \"hcloud_firewall\" \"web\" {\n  name = \"empty\"\n}\nresource \"hcloud_firewall_attachment\" \"web\" {\n  firewall_id = hcloud_firewall.web.id\n  server_ids = [for s in hcloud_server.web : s.id]\n}\n"' \
  1 "0 rules"

# M6: dropped hcloud_firewall_attachment.web MUST fail (G2-05)
_run_fw_mut "M6: dropped firewall attachment" \
  's = s.replace("resource \"hcloud_firewall_attachment\" \"web\"", "resource \"hcloud_firewall_attachment\" \"other\"", 1)' \
  1 "hcloud_firewall_attachment.web missing"

# M7: additive 2nd firewall attached to hcloud_server.web opening 9443 MUST fail (V2 / G2-04)
_run_fw_mut "M7: additive 2nd web firewall opening 9443" \
  's = s + "\nresource \"hcloud_firewall\" \"web_extra\" {\n  name = \"extra\"\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9443\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n}\nresource \"hcloud_firewall_attachment\" \"web_extra\" {\n  firewall_id = hcloud_firewall.web_extra.id\n  server_ids = [for srv in hcloud_server.web : srv.id]\n}\n"' \
  1 "hcloud_firewall.web_extra opens denied port 9443"

# M8: non-canonical valid firewall adding unrelated port 8080 and 9444 MUST PASS
_run_fw_mut "M8: non-canonical valid port 8080 & 9444" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"8080\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9444\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n', 1)" \
  0 ""

# M9a: HCL2 %{...} directive in protocol MUST fail closed (TD-E1)
_run_fw_mut "M9a: HCL2 template directive in protocol" \
  "s = s.replace('$ANCHOR\n', '$ANCHOR\n  rule {\n    direction = \"in\"\n    protocol = \"%{if true}tcp%{endif}\"\n    port = \"9443\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n', 1)" \
  1 "non-literal or missing protocol"

# M9b: count = 0 on hcloud_firewall_attachment.web MUST fail (SE-01)
_run_fw_mut "M9b: count = 0 disables web attachment" \
  's = s.replace("resource \"hcloud_firewall_attachment\" \"web\" {\n", "resource \"hcloud_firewall_attachment\" \"web\" {\n  count = 0\n", 1)' \
  1 "must not carry conditional count/for_each"

# M9c: partial-fleet server_ids dropping web-1 MUST fail (SE-01)
_run_fw_mut "M9c: partial-fleet server_ids dropping web-1" \
  's = s.replace("[for h in hcloud_server.web : h.id]", "[hcloud_server.web[\"web-2\"].id]", 1)' \
  1 "must cover full hcloud_server.web fleet"

# M9d: apply_to firewall opening 9443 MUST fail (SE-01 / PAT-02)
_run_fw_mut "M9d: apply_to firewall opening 9443" \
  's = s + "\nresource \"hcloud_firewall\" \"web_apply\" {\n  name = \"apply\"\n  apply_to {\n    label_selector = \"role=web\"\n  }\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9443\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n}\n"' \
  1 "hcloud_firewall.web_apply opens denied port 9443"

# M9e: hcloud_firewall_attachment with plural label_selectors opening 9443 MUST fail (VER-01)
_run_fw_mut "M9e: plural label_selectors attachment opening 9443" \
  's = s + "\nresource \"hcloud_firewall\" \"web_lbls\" {\n  name = \"lbls\"\n  rule {\n    direction = \"in\"\n    protocol = \"tcp\"\n    port = \"9443\"\n    source_ips = [\"0.0.0.0/0\"]\n  }\n}\nresource \"hcloud_firewall_attachment\" \"web_lbls\" {\n  firewall_id     = hcloud_firewall.web_lbls.id\n  label_selectors = [\"role=web\"]\n}\n"' \
  1 "hcloud_firewall.web_lbls opens denied port 9443"

# M10: Directory-mode mutations (override.tf + inline firewall_ids on hcloud_server.web) (TD-E1 / PAT-02 / SE-01)
cases=$((cases + 1))
_D10="$TMP/dir_override"
mkdir -p "$_D10"
cp "$FW" "$_D10/firewall.tf"
printf 'resource "hcloud_firewall" "x" { name = "x" }\n' > "$_D10/override.tf"
_d10_rc=0; _d10_out="$(python3 "$TMP/check_fw.py" "$_D10" 2>&1)" || _d10_rc=$?
if [[ "$_d10_rc" -eq 1 && "$_d10_out" == *"override.tf"* ]]; then pass
else fail "M10a: directory-mode override.tf expected RED (rc=$_d10_rc out=$_d10_out)"; fi

cases=$((cases + 1))
_D11="$TMP/dir_inline_fw"
mkdir -p "$_D11"
cp "$FW" "$_D11/firewall.tf"
cat > "$_D11/extra.tf" <<'TF'
resource "hcloud_firewall" "inline_open" {
  name = "inline-open"
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "9443"
    source_ips = ["0.0.0.0/0"]
  }
}
resource "hcloud_server" "web" {
  firewall_ids = [hcloud_firewall.inline_open.id]
}
TF
_d11_rc=0; _d11_out="$(python3 "$TMP/check_fw.py" "$_D11" 2>&1)" || _d11_rc=$?
if [[ "$_d11_rc" -eq 1 && "$_d11_out" == *"hcloud_firewall.inline_open opens denied port 9443"* ]]; then pass
else fail "M10b: directory-mode inline firewall_ids expected RED (rc=$_d11_rc out=$_d11_out)"; fi

# Anti-vacuity floor + conservation identity (AP-023)
FLOOR=18
if [[ "$cases" -lt "$FLOOR" ]]; then
  printf '[FATAL] firewall-9000-deny.test.sh anti-vacuity floor: only %d assertions ran (floor %d)\n' "$cases" "$FLOOR" >&2
  exit 1
fi
if (( passes + fails != cases )); then
  printf '[FATAL] firewall-9000-deny.test.sh conservation violated: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi

echo "firewall-9000-deny: ${passes} passed, ${fails} failed (${cases} assertions, floor ${FLOOR})"
[ "$fails" -eq 0 ]
