#!/usr/bin/env python3
"""Lints for the bastion's rendered user_data and Terraform (#12866, Guards 2-4 and SHAPE).

Called by apps/web-platform/infra/bastion.test.sh. Each mode prints one violation per line and exits
0 when clean, 1 on violations, 2 when its inputs cannot be read (a harness fault, never a pass).

  egress  <render.yml> <bastion.tf> [lock]   Guard 2: every accept row cites a consumer on the host
                                             and has a closed shape (destination or sending user);
                                             #12867 C-a Guard 3: the uid-cloudflared origin rows equal
                                             [lock] (default bastion-connector-origins.lock) as a set, and
                                             every 7844 row binds uid cloudflared and the two tunnel /24s
  emitter <render.yml>                       the comment-stripped runcmd sends fresh_boot_ready
  egresswhy <render.yml>                     both egress_load failures call _egress_why at the
                                             item's top level, no journalctl runs outside it, and
                                             each of its 6 reads is `timeout 10` (FAULT-B, #12941)
  settle  <cloud-init.yml> <bastion.yml>     Guard 3: the ADR-326 blocks are the web hosts' bytes
  hostkey <render.yml> <pub> <priv-file>     Guard 4: the only host key is the Terraform key, and the
                                             gate's pin file is that key's public half
  sshd    <render.yml> <bastion.tf>          #12867 PR B Guards 1, 3, 4: sshd starts only through the
                                             gate (bootcmd masks, drop-in, proof script, on_err, stage
                                             order) and the jump account reaches only the derived set
  jump    <infra-dir> <lock>                 #12867 PR B: bastion-jump-inputs.lock equals the jump set and
                                             ssh source derived from variables.tf and git-data.tf
  shape   <infra-dir> <repo-root>            SHAPE: firewall, IP, type, literals, push filters
  script-bytes <script>                      #13414: the script rides a raw `content: |` slot byte for
                                             byte (strict UTF-8, no CR, YAML-safe characters, one final
                                             LF, no trailing blank line, an unindented non-blank first line)
"""
import base64
import ipaddress
import os
import re
import subprocess
import sys

try:
    import yaml
except ImportError:  # pragma: no cover
    print("HARNESS: PyYAML is required", file=sys.stderr)
    sys.exit(2)

# Consumers that exist on every bastion without a write_files entry: the base image's own units and
# the nftables package's unit. An apt_install package is a consumer only when it owns one (a daemon
# user below, e.g. systemd-timesyncd; the image is not assumed to ship it, #12941 FAULT-A): curl, the
# kernel package and nftables are packages, not processes that send traffic. A citation outside these
# and the render's own files/units is RED.
BASE_CONSUMERS = {"cloud-init", "systemd-resolved", "systemd-networkd", "nftables.service"}
# Every user a rule names (`meta skuid <user>` or bare `skuid <user>`) must be one the image contract
# provides (IMAGE_ASSUMED_USERS, read from bastion-runcmd-rehearsal.test.sh, plus uid 0) or one owned
# by a package the apt_install line names; every group (`meta skgid` / `skgid`) likewise, against
# IMAGE_ASSUMED_GROUPS and GROUP_PACKAGE. nft resolves both names at parse time and refuses the WHOLE
# ruleset when one is missing ("User does not exist" / "Group does not exist").
USER_PACKAGE = {"systemd-timesync": "systemd-timesyncd"}
GROUP_PACKAGE = {"systemd-timesync": "systemd-timesyncd"}
IMAGE_ASSUMED_GROUPS = {"0", "root"}
SUITE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bastion-runcmd-rehearsal.test.sh")
STRUCTURAL = [re.compile(r'^(iif|oif) "lo"$'), re.compile(r"^ct state established,related$")]
BASELINE = "/etc/soleur/bastion-nftables.conf"
# The one input accept that is not structural: the DHCP client's replies.
INPUT_OPEN = {"udp sport 67 udp dport 68"}
# Output accepts must name WHERE (ip daddr) or WHO (meta skuid); these shapes widen a row past what
# its qualifier says and are refused outright.
WIDENERS = [(re.compile(r"\b\d+\s*-\s*\d+\b"), "a port range"), (re.compile(r"!="), "a negation"),
            (re.compile(r"\b[sd]port\s*\{"), "a port set"),
            (re.compile(r"\bth\b"), "a transport-header (th) match"),
            (re.compile(r"\bnfproto\b|\bip6\b"), "an IPv6 match"), (re.compile(r"\bl4proto\b"), "an l4proto match")]
PRIVATE = [ipaddress.ip_network(n) for n in
           ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16", "0.0.0.0/8",
            "100.64.0.0/10", "192.0.0.0/24", "192.88.99.0/24", "224.0.0.0/4", "240.0.0.0/4")]
# The only literal public IPv4 output rules permitted in bastion-nftables.conf (Hetzner DNS resolvers).
BASELINE_PUBLIC_DNS = {
    ("ip daddr { 185.12.64.1, 185.12.64.2 } udp dport 53", "systemd-resolved"),
    ("ip daddr { 185.12.64.1, 185.12.64.2 } tcp dport 53", "systemd-resolved"),
}
SCRIPT_SET_RULES = {
    ("ip daddr @soleur_egress_allow tcp dport 443 meta skuid { root, _apt }", "bastion-egress.service"),
    ("ip daddr @soleur_egress_beat tcp dport 443 meta skuid root", "bastion-heartbeat.service"),
    ("ip daddr @soleur_egress_logs tcp dport 443 meta skuid root", "bastion-kernel-marker.service"),
}
PINNED_SCRIPT_ELEMENTS = {
    'add element inet soleur_bastion soleur_egress_allow { ${ips} }',
    'add element inet soleur_bastion soleur_egress_beat { ${beat_ips} }',
    '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }',
    '[[ -z "$cf_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_cf_bootstrap { ${cf_ips} }',
}
PINNED_BATCH_BODY = [
    'BATCH="include \\"${BASELINE}\\"',
    'add set inet soleur_bastion soleur_egress_allow { type ipv4_addr; }',
    'add element inet soleur_bastion soleur_egress_allow { ${ips} }',
    'add set inet soleur_bastion soleur_egress_beat { type ipv4_addr; }',
    'add element inet soleur_bastion soleur_egress_beat { ${beat_ips} }',
    'add rule inet soleur_bastion output ip daddr @soleur_egress_allow tcp dport 443 meta skuid { root, _apt } accept comment \\"soleur-egress: bastion-egress.service\\"',
    'add rule inet soleur_bastion output ip daddr @soleur_egress_beat tcp dport 443 meta skuid root accept comment \\"soleur-egress: bastion-heartbeat.service\\"',
    'add set inet soleur_bastion soleur_egress_logs { type ipv4_addr; }',
    'add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \\"soleur-egress: bastion-kernel-marker.service\\"',
    '"',
]
RUNCMD_NFT_ALLOWED = {
    'if [ "$STAGE" = egress_load ]; then nft flush ruleset 2>/dev/null || :; fi',
    'install -m 0644 /etc/soleur/bastion-nftables.conf /etc/nftables.conf',
    'nft list set inet soleur_bastion soleur_egress_allow >/dev/null',
    'W=$(printf \'why=no_reason_line nft=%s egress=%s st=%s last=%s\' "$_ew_n" "$_ew_e" "$_ew_s" "$_ew_l" | head -c 180)',
}
METADATA_ROW = "meta skuid 0 ip daddr 169.254.169.254 tcp dport 80"
# (#12867 PR B) The infra directory the jump set is derived from (variables.tf web_hosts, git-data.tf), never
# the render: a diff that widens the render must also move those files. The suite points it at copies.
INFRA = os.environ.get("BASTION_LINT_INFRA") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
JUMP_USER = "soleur-jump"
# Output accepts with no destination: exactly these, each pinned to the one daemon that needs it.
# Anything else must say where it goes, so no row can reach git-data:22 or the registry by omission.
USER_ONLY = {"meta skuid systemd-timesync udp dport 123", "meta skuid systemd-network udp sport 68 udp dport 67"}
# (#12867 C-a, F3, F10, F15) The bastion's tunnel connector: the only user besides the jump account that may reach
# the private network, and only on the locked origins, as one concatenated (ip . port) set row; the edge only on
# 7844, tcp and udp, to the two tunnel-only /24s (Cloudflare's region1/region2.v2.argotunnel.com).
CF_USER = "cloudflared"
CF_UNIT = "/etc/systemd/system/soleur-cloudflared.service"
EDGE_7844 = ["198.41.192.0/24", "198.41.200.0/24"]
ORIGIN_RE = re.compile(r"^meta skuid %s ip daddr \. tcp dport \{ ([^}]*) \}$" % CF_USER)
EDGE_RE = re.compile(r"^meta skuid %s ip daddr \{ ([^}]*) \} (tcp|udp) dport 7844$" % CF_USER)
# (#14823, CTO T1) Conditional dynamic bootstrap set for TUN-11732 (api.cftunnel.com:443).
CF_BOOTSTRAP_SET = "add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }"
CF_BOOTSTRAP_MATCH = "meta skuid %s ip daddr @soleur_egress_cf_bootstrap tcp dport 443" % CF_USER
CF_BOOTSTRAP_CONSUMER = "soleur-cloudflared.service"
EGRESS_ENV = "/etc/soleur/bastion-egress.env"
PINNED_BATCH_APPENDS = {
    '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }',
    '[[ -z "$cf_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_cf_bootstrap { ${cf_ips} }',
}



def _read(path):
    with open(path) as f:
        return f.read()

def daddrs(match):
    """The literal addresses an `ip daddr` qualifier names ([] for a set reference, None if absent)."""
    m = re.search(r"\bip daddr\s+(\{[^}]*\}|@\S+|\S+)", match)
    if not m:
        return None
    v = m.group(1)
    if v.startswith("@"):
        return []
    return [a.strip() for a in v.strip("{}").split(",") if a.strip()]


def load_render(path):
    lines = _read(path).splitlines()
    if lines and lines[0].lstrip().startswith("<<"):
        lines = lines[1:-1]
    body = "\n".join(lines)
    doc = yaml.safe_load(body)
    if not isinstance(doc, dict):
        raise ValueError("render is not a YAML mapping")
    return doc, body


def derived_jump(infra=None):
    """(targets, sources): every web host's private_ip plus git-data's, sorted as HCL sort() does (lexically),
    and the private_ip of every var.web_hosts key named in var.tunnel_connector_holders' default other than
    "bastion" (bastion.tf: bastion_ssh_source_ip = the one web-host holder's address, #12867 C-a F11), read from
    the files bastion.tf derives them from. A holder that is not a web_hosts key adds no source (bastion.tf's
    precondition refuses it). Raises when either file cannot be read as expected (a harness fault, never a pass)."""
    infra = infra or INFRA
    v = _read(os.path.join(infra, "variables.tf"))
    m = re.search(r'^variable "web_hosts" \{\n.*?^  default = \{\n(.*?)^  \}\n', v, re.M | re.S)
    if not m:
        raise ValueError("no web_hosts default block in variables.tf")
    hosts = []
    # Each host must be written on one line; an entry this parser cannot read raises, never shrinks the set.
    opened = len(re.findall(r'^\s*"[^"]+"\s*=\s*\{', m.group(1), re.M))
    entries = re.findall(r'^\s*"([^"]+)"\s*=\s*\{(.*)\}\s*$', m.group(1), re.M)
    if opened != len(entries):
        raise ValueError("web_hosts default has %d host entries but %d are one-line (write each host on one line)" % (opened, len(entries)))
    for name, body in entries:
        ip = re.search(r'\bprivate_ip\s*=\s*"([0-9.]+)"', body)
        if not ip:
            raise ValueError("web host %s has no private_ip literal" % name)
        hosts.append((name, ip.group(1)))
    if not hosts:
        raise ValueError("no web host in the web_hosts default")
    hv = re.search(r'^variable "tunnel_connector_holders" \{\n.*?^  default\s*=\s*\[([^\]]*)\]\s*$', v, re.M | re.S)
    if not hv:
        raise ValueError("no one-line tunnel_connector_holders default in variables.tf")
    holders = re.findall(r'"([^"]+)"', hv.group(1))
    g = re.search(r'^\s*git_data_private_ip\s*=\s*"([0-9.]+)"', _read(os.path.join(infra, "git-data.tf")), re.M)
    if not g:
        raise ValueError("no git_data_private_ip literal in git-data.tf")
    return sorted([ip for _, ip in hosts] + [g.group(1)]), [ip for n, ip in hosts if n in holders and n != "bastion"]


def bastion_ip(tf):
    m = re.search(r'^\s*bastion_private_ip\s*=\s*"([0-9.]+)"', tf, re.M)
    return m.group(1) if m else None


def render_users(doc):
    """The system accounts the render's users: block creates (the jump account): nft resolves them from
    /etc/passwd, which cloud-init's users module writes before runcmd loads the ruleset."""
    return {u["name"] for u in doc.get("users") or [] if isinstance(u, dict) and u.get("system") is True and u.get("name")}


def files_of(doc):
    out = {}
    for f in doc.get("write_files") or []:
        content = f.get("content", "")
        if f.get("encoding") in ("b64", "base64"):
            content = base64.b64decode(content).decode()
        out[f["path"]] = content
    return out


def tf_block(text, kind, name):
    m = re.search(r'^resource "%s" "%s" \{\n(.*?)^\}' % (re.escape(kind), re.escape(name)), text, re.M | re.S)
    return m.group(1) if m else None


def image_assumed_users():
    m = re.search(r"^IMAGE_ASSUMED_USERS=\(([^)]*)\)$", _read(SUITE), re.M)
    if not m or not m.group(1).split():
        raise ValueError("no IMAGE_ASSUMED_USERS=(...) line in %s" % SUITE)
    return set(m.group(1).split()) | {"0"}


def apt_install_pkgs(doc):
    """The package list of the render's one bounded apt_install line (None when it is not exactly one);
    a line in a shell comment installs nothing, so comments are stripped first."""
    text = "\n".join(l for i in doc.get("runcmd") or [] for l in str(i).splitlines()
                     if not l.strip().startswith("#"))
    hits = PKG.findall(text)
    return hits[0][1].split() if len(hits) == 1 else None


def sk_names(stmt, key):
    """Every name a `[meta] skuid` / `[meta] skgid` match carries (`meta` is optional in nft)."""
    out = []
    for g1, g2 in re.findall(r"(?<![\w-])%s(?:\s*(\{[^}]*\})|\s+(\S+))" % key, stmt):
        v = g1 or g2
        out += [u.strip() for u in v.strip("{}").split(",") if u.strip()]
    return out


def origins_lock(path):
    """The (ip:port) set bastion-connector-origins.lock records; raises on an unreadable line."""
    out = set()
    for l in _read(path).splitlines():
        l = l.strip()
        if not l or l.startswith("#"):
            continue
        if not re.fullmatch(r"(\d{1,3}\.){3}\d{1,3}:\d{1,5}", l):
            raise ValueError("bastion-connector-origins.lock line %r is not <ip>:<port>" % l)
        out.add(l)
    if not out:
        raise ValueError("bastion-connector-origins.lock records no origin")
    return out


def egress(render, tf_path, lock=None):
    bad = []
    doc, _ = load_render(render)
    files = files_of(doc)
    tf = _read(tf_path)
    pkgs = apt_install_pkgs(doc)
    if pkgs is None:
        bad.append("the render carries no single bounded apt_install line, so the users its skuid rows name cannot be traced to a package")
        pkgs = []
    assumed = image_assumed_users() | render_users(doc)
    consumers = set(BASE_CONSUMERS) | set(files) | (set(pkgs) & (set(USER_PACKAGE.values()) | set(GROUP_PACKAGE.values())))
    consumers |= {os.path.basename(p) for p in files if p.startswith("/etc/systemd/system/")}
    # A drop-in (/etc/systemd/system/<unit>.d/...) makes its unit, which the image ships, a consumer.
    consumers |= {m.group(1) for m in (re.match(r"^/etc/systemd/system/([\w@.-]+\.service)\.d/", p) for p in files) if m}
    targets, sources = derived_jump()
    bip = bastion_ip(tf)
    connector = "ip saddr %s ip daddr %s tcp dport 22" % (sources[0], bip) if len(sources) == 1 and bip else None
    if connector is None:
        bad.append("no single connector row can be derived (sources %s, bastion_private_ip %s): var.tunnel_connector_holders must name exactly one var.web_hosts key" % (sources, bip))
    jump_rows, ssh_inputs = [], []
    origin_rows, origin_elems, edge_rows, cf_boot_rows = [], [], [], []
    base = files.get(BASELINE)
    script = files.get("/usr/local/sbin/bastion-egress.sh")
    apt_cfg = doc.get("apt") if isinstance(doc.get("apt"), dict) else {}
    if any(p.startswith("/etc/apt/") for p in files) and apt_cfg.get("preserve_sources_list") is not True:
        bad.append("the render writes under /etc/apt/ without apt: {preserve_sources_list: true}; cc_apt_configure runs after write_files and regenerates ubuntu.sources from its http template")
    if "/etc/nftables.conf" in files:
        bad.append("the render writes /etc/nftables.conf, the nftables package's conffile (dpkg's conffile prompt kills apt_install); write %s" % BASELINE)
    if base is None:
        bad.append("baseline %s is absent from the render" % BASELINE)
        base = ""
    if script is None:
        bad.append("bastion-egress.sh is absent from the render")
        script = ""
    base_stmts = [l.strip() for l in base.splitlines() if l.strip() and not l.strip().startswith("#")]
    # (#14823, CTO T1) Close static-element / inline-elements / semicolon-chain / inline-block smuggling in bastion-nftables.conf.
    for s in base_stmts:
        if re.search(r"\belements\s*=", s):
            bad.append("bastion-nftables.conf carries inline elements = (forbidden; sets must be populated dynamically): %s" % s)
            continue
        # Reject any semicolon outside balanced { ... } (blocks `; add rule ...`, `; add element ...`, `; include ...`).
        no_braces = re.sub(r"\{[^{}]*\}", "{}", s)
        if ";" in no_braces or "{" in no_braces.replace("{}", "") or "}" in no_braces.replace("{}", ""):
            bad.append("bastion-nftables.conf carries a semicolon-chained or nested-brace statement: %s" % s)
            continue
        if s == "flush ruleset":
            pass
        elif re.fullmatch(r"add table \S+ soleur_bastion", s):
            pass
        elif re.fullmatch(r"add chain \S+ soleur_bastion (input|output) \{ type filter hook \1 priority 0; policy (?:drop|accept); \}", s):
            pass
        elif re.fullmatch(r"add set \S+ soleur_bastion [a-z0-9_]+ \{ type [a-z0-9_]+; \}", s):
            pass
        elif re.match(r"^add rule \S+ soleur_bastion\b", s):
            pass
        else:
            bad.append("bastion-nftables.conf carries a forbidden statement (only flush ruleset and single-statement add table/chain/set/rule are permitted): %s" % s)
    cf_set_decls = [s for s in base_stmts if s.startswith("add set ") and "soleur_egress_cf_bootstrap" in s]
    exact_cf_sets = [s for s in base_stmts if s == CF_BOOTSTRAP_SET]
    if CF_UNIT in files:
        if len(cf_set_decls) != 1 or len(exact_cf_sets) != 1:
            bad.append("soleur_egress_cf_bootstrap set declared %d time(s) (%d exact), expected exactly 1 [%s]" % (len(cf_set_decls), len(exact_cf_sets), CF_BOOTSTRAP_SET))
    elif cf_set_decls:
        bad.append("soleur_egress_cf_bootstrap set declared in a render that does not install %s" % CF_UNIT)
    # The script's batch rows: `add ...` lines inside the BATCH string (whitespace-normalised so `add rule\t` cannot evade).
    script_stmts = [re.sub(r"\s+", " ", l.strip().replace('\\"', '"')) for l in script.splitlines() if re.match(r'^\s*add\s+(rule|set|element|chain|table)\s+', l)]
    # (#14823, CTO T1) Threat model: guards against accidental regression and template/script drift across
    # bastion-nftables.conf, bastion-egress.sh, and runcmd/bootcmd; deliberate bash obfuscation (e.g. eval or
    # `read -r BATCH`) is an accepted static-reader residual outside this linter's scope.
    if script:
        sc_lines = [l for l in script.splitlines() if not l.lstrip().startswith("#")]
        sc_body = "\n".join(sc_lines)
        for rx, desc in ((re.compile(r"\b(insert|create|replace|delete|flush)\s+(rule|chain|table|set|element)\b"), "forbidden nft verb"),
                         (re.compile(r"\belements\s*="), "inline elements ="),
                         (re.compile(r"\btable\s+\S+\s*\{"), "declarative table block"),
                         (re.compile(r"(?<!add\s)\btable\s+(?:inet|ip|ip6|bridge|arp|netdev)\b"), "declarative table block"),
                         (re.compile(r"\badd\s+\$\{?|\$\{?[a-zA-Z_]\w*\}?\s+inet\s+soleur_bastion\b"), "indirect nft verb expansion"),
                         (re.compile(r"\b(?:printf\s+-v\s+BATCH|declare\b[^\n]*\bBATCH)\b"), "indirect BATCH assignment")):
            if rx.search(sc_body):
                bad.append("bastion-egress.sh carries %s outside comments" % desc)
        inc_lines = [l.strip() for l in sc_lines if re.search(r"\binclude\b", l)]
        if inc_lines != ['BATCH="include \\"${BASELINE}\\"']:
            bad.append("bastion-egress.sh carries unexpected include lines: %s" % inc_lines)
        batch_assigns = [l.strip() for l in sc_lines if re.search(r"(?<![A-Za-z0-9_])BATCH=", l)]
        if batch_assigns != ['BATCH="include \\"${BASELINE}\\"']:
            bad.append("bastion-egress.sh carries unexpected BATCH= assignments: %s" % batch_assigns)
        # Exact line-by-line whitelist over the BATCH="..." literal (blocks implicit-add, extra chain/set/table blocks).
        b_starts = [i for i, l in enumerate(sc_lines) if l.strip() == PINNED_BATCH_BODY[0]]
        if len(b_starts) == 1:
            b_end = next((i for i in range(b_starts[0] + 1, len(sc_lines)) if sc_lines[i].strip() == '"'), None)
            if b_end is None:
                bad.append("bastion-egress.sh BATCH literal is unclosed")
            else:
                got_batch = [l.strip() for l in sc_lines[b_starts[0]:b_end + 1]]
                if got_batch != PINNED_BATCH_BODY:
                    bad.append("bastion-egress.sh BATCH literal drifts from the pinned template: %s" % [x for x in got_batch if x not in PINNED_BATCH_BODY])
        allow_assigns = [l.strip() for l in sc_lines if re.search(r"(?<![A-Za-z0-9_])ALLOW\+?=", l)]
        if allow_assigns and allow_assigns != ["ALLOW='"]:
            bad.append("bastion-egress.sh carries unexpected ALLOW assignments: %s" % allow_assigns)
        top_add_n = sum(1 for l in sc_lines if re.match(r'^\s*add\s+(rule|chain|table|set)\b', l))
        any_add_n = len(re.findall(r"\badd\s+(rule|chain|table|set)\b", sc_body))
        if any_add_n != top_add_n:
            bad.append("bastion-egress.sh carries an unpinned add rule/chain/table/set outside top-level BATCH rows (%d total vs %d top-level)" % (any_add_n, top_add_n))
        elem_lines = [l.strip() for l in sc_lines if re.search(r"\badd\s+element\b", l)]
        if len(elem_lines) != len(PINNED_SCRIPT_ELEMENTS) or set(elem_lines) != PINNED_SCRIPT_ELEMENTS:
            bad.append("bastion-egress.sh add element rows drift from the 4 pinned rows: %s" % elem_lines)
        for idx, l in enumerate(sc_lines):
            if "BATCH+=" in l:
                if l.strip() not in PINNED_BATCH_APPENDS:
                    bad.append("bastion-egress.sh carries an unpinned BATCH+= line: %s" % l.strip())
                elif idx + 1 >= len(sc_lines) or sc_lines[idx + 1].strip() != '"':
                    bad.append("bastion-egress.sh BATCH+= line is not immediately closed on the next line: %s" % l.strip())
        # Guard against env-gated or stray mutations of the four IP-set accumulators.
        for var, allowed_rhs in (
                ("ips", ('""', '"${ips:+$ips, }$ip"')),
                ("beat_ips", ('""', '"${beat_ips:+$beat_ips, }$ip"')),
                ("logs_ips", ('""', '"${logs_ips:+$logs_ips, }$ip"')),
                ("cf_ips", ('""', '"${cf_ips:+$cf_ips, }$ip"'))):
            for l in sc_lines:
                for m_v in re.finditer(r'(?<![A-Za-z0-9_])%s(\+?=)("[^"]*"|\'[^\']*\'|\S+)' % var, l):
                    if m_v.group(1) != "=" or m_v.group(2).rstrip(";") not in allowed_rhs:
                        bad.append("bastion-egress.sh carries an unpinned %s assignment: %s" % (var, l.strip()))
        nft_cmds = []
        for l in sc_lines:
            ls = l.strip()
            if not re.search(r"(?<![\w.-])(?:/[\w./-]*/)?nft(?![\w.-])", ls):
                continue
            if ls == 'command -v nft >/dev/null || die "nft binary not found"':
                continue
            if ls.startswith(("die ", "log ")) and not re.search(r"[;&|`]|(?:\$\()", ls):
                continue
            nft_cmds.append(ls)
        for nc in nft_cmds:
            if not re.fullmatch(r'printf \'%s\' "\$BATCH" \| nft (-c )?-f - \|\| die "[^"$`;|&]+"', nc):
                bad.append("bastion-egress.sh invokes nft outside the canonical BATCH pipe: %s" % nc)
        if len(nft_cmds) != 2:
            bad.append("bastion-egress.sh carries %d nft invocations (expected 2: nft -c -f - and nft -f -)" % len(nft_cmds))
    # (#14823) Close connector-ON runcmd/bootcmd direct nft or bastion-nftables.conf / /etc/nftables.conf mutation.
    for bk in ("bootcmd", "runcmd"):
        for item in doc.get(bk) or []:
            text = item if isinstance(item, str) else " ".join(map(str, item))
            for rl in text.splitlines():
                rls = rl.strip()
                if not rls or rls.startswith("#"):
                    continue
                if re.search(r"(?<![\w.-])(?:/[\w./-]*/)?nft(?![\w.-])|/etc/soleur/bastion-nftables\.conf|/etc/nftables\.conf", rls):
                    if rls not in RUNCMD_NFT_ALLOWED:
                        bad.append("%s invokes nft or touches %s outside the pinned lines: %s" % (bk, BASELINE, rls))
    stmts = base_stmts + script_stmts
    base_rules = [s for s in base_stmts if s.startswith("add rule ")]
    script_rules = [s for s in script_stmts if s.startswith("add rule ")]
    rules = base_rules + script_rules
    base_rule_count = len(base_rules)
    if not rules:
        bad.append("0 rule rows checked")
    for s in rules:
        for key, what, have, hname, owners, oname in (
                ("skuid", "user", assumed, "IMAGE_ASSUMED_USERS", USER_PACKAGE, "USER_PACKAGE"),
                ("skgid", "group", IMAGE_ASSUMED_GROUPS, "IMAGE_ASSUMED_GROUPS", GROUP_PACKAGE, "GROUP_PACKAGE")):
            for u in sk_names(s, key):
                if u in have:
                    continue
                owner = owners.get(u)
                if owner is None:
                    bad.append("rule names %s %s, which is not in %s (%s) and has no owning package in %s: %s" % (what, u, hname, " ".join(sorted(have)), oname, s))
                elif owner not in pkgs:
                    bad.append("rule names %s %s, whose package %s is not in the apt_install list (%s); nft refuses the whole ruleset on a host without it: %s" % (what, u, owner, " ".join(pkgs), s))
    for s in stmts:
        if s.startswith(("add table", "add chain", "add rule", "add set", "add element")):
            fam = s.split()[2]
            if fam != "inet":
                bad.append("family is '%s', not inet: %s" % (fam, s))
    for chain in ("input", "output"):
        decl = [s for s in stmts if re.match(r"^add chain inet soleur_bastion %s \{" % chain, s)]
        if len(decl) != 1:
            bad.append("the %s chain is declared %d times (expected 1)" % (chain, len(decl)))
        elif not re.search(r"policy\s+drop\s*;", decl[0]):
            bad.append("the %s chain policy is not drop: %s" % (chain, decl[0]))
    md_drop = next((i for i, s in enumerate(rules) if re.search(r"output ip daddr 169\.254\.169\.254 drop\b", s)), None)
    if md_drop is None:
        bad.append("the output chain carries no ip daddr 169.254.169.254 drop row")
    # (#12867 J-log, Guard 2) A row with no accept is the metadata drop or the one jump log row: verdict-free, in
    # the output chain, the jump row's exact qualifiers plus a rate limit, directly above the jump accept row.
    log_want = ("add rule inet soleur_bastion output meta skuid %s ip daddr { %s } tcp dport 22 ct state new "
                "limit rate 30/minute burst 10 packets log prefix \"soleur-jump-open \" level info") % (JUMP_USER, ", ".join(targets))
    set_free = lambda r: re.sub(r"\{[^}]*\}", "{}", re.sub(r"\s+", " ", r))
    log_rows = []
    for i, s in enumerate(rules):
        if re.search(r"\baccept\b", s) or re.search(r"output ip daddr 169\.254\.169\.254 drop\b", s):
            continue
        if not re.search(r"\blog\b", s):
            bad.append("a row with no accept that is neither the metadata drop nor the jump log row: %s" % s)
            continue
        log_rows.append(s)
        if re.search(r"(^|\s)(drop|reject|jump|goto|queue|return|continue)(\s|$)", re.sub(r'"[^"]*"', '""', s)):
            bad.append("the jump log row carries a verdict (it must only log): %s" % s)
        elif set_free(s) != set_free(log_want) or sorted(daddrs(re.sub(r"^add rule inet soleur_bastion output\s+", "", s)) or []) != targets:
            bad.append("the jump log row is not exactly [%s] (any address order): %s" % (log_want, s))
        nxt = rules[i + 1] if i + 1 < len(rules) else ""
        if not (re.search(r"\baccept\b", nxt) and JUMP_USER in sk_names(nxt, "skuid")):
            bad.append("the jump log row is not directly above the jump accept row: %s" % s)
    if len(log_rows) != 1:
        bad.append("%d jump log rows (exactly one, prefix soleur-jump-open, feeds bastion-jump-log.sh's event=open)" % len(log_rows))
    for i, s in enumerate(rules):
        if not re.search(r"\baccept\b", s):
            continue
        m = re.search(r'\bcomment\s+"soleur-egress:\s*([^"]+?)\s*"$', s)
        if not m:
            bad.append("accept row with no soleur-egress citation: %s" % s)
            continue
        if m.group(1) not in consumers:
            bad.append("accept row cites '%s', which the render does not install: %s" % (m.group(1), s))
        match = re.sub(r'\s+comment\s+"[^"]*"$', "", s)
        match = re.sub(r"^add rule inet soleur_bastion (input|output)\s+", "", match)
        match = re.sub(r"\s*\baccept\b\s*$", "", match).strip()
        match = re.sub(r"\s+", " ", match)
        structural = any(p.match(match) for p in STRUCTURAL)
        if not (re.search(r"\b[sd]port\b", match) or structural):
            bad.append("accept row matches no port (accept-all shape): %s" % s)
        if structural:
            continue
        if re.match(r"^add rule inet soleur_bastion input\b", s):
            if re.search(r"\btcp dport 22\b", match):
                ssh_inputs.append(s)
            if match != connector and match not in INPUT_OPEN:
                bad.append("input accept row outside the closed set %s plus the connector row [%s]: %s" % (sorted(INPUT_OPEN), connector, s))
            continue
        # (#12867 C-a, Guard 3) A concatenated (ip . port) row is the connector's origin row; it is handled whole here.
        if re.search(r"\bip daddr \. ", match):
            om = ORIGIN_RE.match(match)
            if CF_USER not in sk_names(match, "skuid") or not om:
                bad.append("an origin row (ip daddr . tcp dport) not bound to meta skuid %s in the exact shape [meta skuid %s ip daddr . tcp dport { <ip> . <port>, ... }]: %s" % (CF_USER, CF_USER, s))
            else:
                origin_rows.append(s)
                origin_elems.extend(re.sub(r"\s+\.\s+", ":", e.strip()) for e in om.group(1).split(","))
            if md_drop is not None and i < md_drop:
                bad.append("output accept row on the wrong side of the metadata drop (only the root-only metadata accept may precede it, directly): %s" % s)
            continue
        if re.search(r"\bdport 7844\b", match):
            em = EDGE_RE.match(match)
            if not em or CF_USER not in sk_names(match, "skuid"):
                bad.append("a 7844 row (or a %s row) that is not exactly [meta skuid %s ip daddr { %s } tcp|udp dport 7844]: %s" % (CF_USER, CF_USER, ", ".join(EDGE_7844), s))
            elif sorted(a.strip() for a in em.group(1).split(",")) != EDGE_7844:
                bad.append("a 7844 row whose destination is not exactly the two tunnel /24s %s: %s" % (EDGE_7844, s))
            else:
                edge_rows.append(em.group(2))
            if md_drop is not None and i < md_drop:
                bad.append("output accept row on the wrong side of the metadata drop (only the root-only metadata accept may precede it, directly): %s" % s)
            continue
        if "@soleur_egress_cf_bootstrap" in match or CF_USER in sk_names(match, "skuid"):
            if i >= base_rule_count:
                bad.append("cf-bootstrap rule must live in %s, never in bastion-egress.sh: %s" % (BASELINE, s))
            elif match != CF_BOOTSTRAP_MATCH or m.group(1) != CF_BOOTSTRAP_CONSUMER:
                bad.append("cf-bootstrap / %s row is not exactly [%s] citing %s: %s" % (CF_USER, CF_BOOTSTRAP_MATCH, CF_BOOTSTRAP_CONSUMER, s))
            else:
                cf_boot_rows.append(s)
            if md_drop is not None and i < md_drop:
                bad.append("output accept row on the wrong side of the metadata drop (only the root-only metadata accept may precede it, directly): %s" % s)
            continue
        for rx, what in WIDENERS:
            if rx.search(match):
                bad.append("output accept row carries %s: %s" % (what, s))
        addrs = daddrs(match)
        # (#12867 PR B, Guard 4) The one private-destination row: the jump account, tcp/22, exactly the derived set.
        if JUMP_USER in sk_names(match, "skuid"):
            jump_rows.append(s)
            want = "meta skuid %s ip daddr { %s } tcp dport 22" % (JUMP_USER, ", ".join(targets))
            if len(jump_rows) > 1:
                bad.append("a second private-destination row (only the one jump row may reach the private network): %s" % s)
            elif re.sub(r"\{[^}]*\}", "{}", match) != re.sub(r"\{[^}]*\}", "{}", want) or sorted(addrs or []) != targets:
                bad.append("the private-destination row is not exactly [%s] (any address order): %s" % (want, s))
            if md_drop is not None and i < md_drop:
                bad.append("output accept row on the wrong side of the metadata drop (only the root-only metadata accept may precede it, directly): %s" % s)
            continue
        if addrs is None and match not in USER_ONLY:
            bad.append("output accept row names no destination (ip daddr); only %s may rely on the sending user alone: %s" % (sorted(USER_ONLY), s))
        if addrs == []:
            if i < base_rule_count:
                bad.append("bastion-nftables.conf output accept row references an unpinned @set (only @soleur_egress_cf_bootstrap is permitted): %s" % s)
            elif (match, m.group(1)) not in SCRIPT_SET_RULES:
                bad.append("bastion-egress.sh output accept row references an unpinned @set shape: %s" % s)
        for a in addrs or []:
            try:
                net = ipaddress.ip_network(a, strict=False)
            except ValueError:
                bad.append("output accept row names an unparseable destination '%s': %s" % (a, s))
                continue
            if any(net.overlaps(n) for n in PRIVATE) and match != METADATA_ROW:
                bad.append("output accept row reaches a private, loopback or link-local destination %s: %s" % (a, s))
        if addrs and match != METADATA_ROW and (match, m.group(1)) not in BASELINE_PUBLIC_DNS:
            bad.append("output accept row names a static literal destination outside the pinned DNS / metadata / jump / connector rows: %s" % s)
        if md_drop is not None and (i > md_drop) == (match == METADATA_ROW):
            bad.append("output accept row on the wrong side of the metadata drop (only the root-only metadata accept may precede it, directly): %s" % s)
    if len(ssh_inputs) > 1:
        bad.append("%d tcp/22 input rows (exactly one, the connector row): %s" % (len(ssh_inputs), " | ".join(ssh_inputs)))
    if not jump_rows:
        bad.append("no jump row (meta skuid %s ... tcp dport 22) in the ruleset" % JUMP_USER)
    if connector and not ssh_inputs:
        bad.append("no connector row (%s) in the input chain" % connector)
    # (#12867 C-a, Guard 3) With the connector unit rendered: exactly one origin row whose set is the lock's, and one
    # tcp and one udp 7844 row. Without it: none (the off render carries no connector row).
    if CF_UNIT in files:
        want = origins_lock(lock or os.path.join(INFRA, "bastion-connector-origins.lock"))
        if len(origin_rows) != 1 or sorted(origin_elems) != sorted(want):
            bad.append("the uid-%s origin rows admit %s in %d row(s), not exactly bastion-connector-origins.lock %s in one row" % (CF_USER, sorted(origin_elems), len(origin_rows), sorted(want)))
        if sorted(edge_rows) != ["tcp", "udp"]:
            bad.append("the connector's 7844 rows are %s, not exactly one tcp and one udp 7844 row" % sorted(edge_rows))
        if len(cf_boot_rows) != 1:
            bad.append("cf-bootstrap rule count is %d (expected 1 when %s is installed)" % (len(cf_boot_rows), CF_UNIT))
    elif origin_rows or edge_rows or cf_boot_rows:
        bad.append("connector rows (%d origin, %d 7844, %d cf-bootstrap) in a render that does not install %s" % (len(origin_rows), len(edge_rows), len(cf_boot_rows), CF_UNIT))
    # (#14823, CTO T1) Strict bastion-egress.env parity for CF_BOOTSTRAP_HOST.
    eg_env = files.get(EGRESS_ENV)
    if eg_env is None:
        bad.append("%s is absent from the render" % EGRESS_ENV)
    else:
        cf_env_lines = [l for l in eg_env.splitlines() if not l.lstrip().startswith("#") and "CF_BOOTSTRAP_HOST" in l]
        if CF_UNIT in files:
            if cf_env_lines != ["CF_BOOTSTRAP_HOST=api.cftunnel.com"]:
                bad.append("%s CF_BOOTSTRAP_HOST lines are %r, expected ['CF_BOOTSTRAP_HOST=api.cftunnel.com']" % (EGRESS_ENV, cf_env_lines))
        elif cf_env_lines:
            bad.append("%s carries CF_BOOTSTRAP_HOST in a connector-off render: %r" % (EGRESS_ENV, cf_env_lines))
    # Resolver allowlist rows (between ALLOW=' and the closing quote).
    m = re.search(r"^ALLOW='\n(.*?)^'", script, re.M | re.S)
    if script and not m:
        bad.append("bastion-egress.sh carries no ALLOW list")
    hosts = [l.split() for l in (m.group(1).splitlines() if m else []) if l.strip()]
    for row in hosts:
        if len(row) < 3 or row[1] != "soleur-egress:":
            bad.append("allowlist hostname without a soleur-egress citation: %s" % " ".join(row))
        elif row[2] not in consumers:
            bad.append("allowlist hostname %s cites '%s', which the render does not install" % (row[0], row[2]))
        elif len(row) > 4 or (len(row) == 4 and row[3] != "optional"):
            bad.append("allowlist row %s carries '%s' after its citation; the only fourth field is 'optional'" % (row[0], " ".join(row[3:])))
    # (#13157, ruling K7/R5) Exactly one row may be optional (a failed lookup empties its own set instead of
    # failing the load), and it is the Logs ingest row of the kernel marker: an optional Sentry or apt row
    # would let a boot or refresh silently lose a path the boot trail depends on.
    optional = [r for r in hosts if len(r) == 4 and r[3] == "optional"]
    if m and len(optional) != 1:
        bad.append("the ALLOW list carries %d optional rows; exactly one (the bastion-kernel-marker.service Logs row) may be optional" % len(optional))
    elif optional and optional[0][2] != "bastion-kernel-marker.service":
        bad.append("the optional ALLOW row cites '%s'; only bastion-kernel-marker.service's Logs row may be optional" % optional[0][2])
    if hosts and "/etc/systemd/system/bastion-egress.timer" not in files:
        bad.append("hostname rows remain but the refresh timer is not installed")
    if hosts and "/etc/systemd/system/bastion-egress.service" not in files:
        bad.append("hostname rows remain but bastion-egress.service is not installed")
    srv = tf_block(tf, "hcloud_server", "bastion")
    if srv is None:
        bad.append("hcloud_server.bastion is absent from bastion.tf")
    elif not re.search(r"^\s*ipv6_enabled\s*=\s*false\s*$", srv, re.M):
        bad.append("hcloud_server.bastion does not set ipv6_enabled = false")
    return bad


# (#12867 PR B) sshd behind the gate.
ARMED = "/var/lib/soleur/ssh-armed"
PROOF = "/usr/local/sbin/bastion-hostkey-proof.sh"
DROPIN = "/etc/systemd/system/ssh.service.d/10-soleur-gate.conf"
DROPIN_TEXT = """[Unit]
Requires=nftables.service
After=nftables.service bastion-egress.service
Wants=bastion-egress.service
StartLimitIntervalSec=0
[Service]
ExecStart=
ExecStart=/usr/sbin/sshd -D
RestartSec=10s
ExecStartPre=/usr/local/sbin/bastion-hostkey-proof.sh gate
ExecStopPost=-/usr/bin/pkill -KILL -u soleur-jump
ExecReload=
ExecReload=/usr/sbin/sshd -t
ExecReload=/usr/local/sbin/bastion-hostkey-proof.sh gate
ExecReload=/bin/kill -HUP $MAINPID
"""
HARDENING_TEXT = ("PasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin no\nMaxAuthTries 3\n"
                  "LoginGraceTime 30\nHostKey /etc/ssh/ssh_host_ed25519_key\nAllowAgentForwarding no\n"
                  "AllowStreamLocalForwarding no\nX11Forwarding no\nPermitTunnel no\nGatewayPorts no\n"
                  "KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521\n"
                  "PermitUserEnvironment no\n")
BOOT_RECORD = 'test -e /var/lib/soleur/ssh-at-first-bootcmd || { mkdir -p /var/lib/soleur && printf \'socket=%s/%s service=%s/%s\' "$(systemctl is-active ssh.socket 2>/dev/null)" "$(systemctl is-enabled ssh.socket 2>/dev/null)" "$(systemctl is-active ssh.service 2>/dev/null)" "$(systemctl is-enabled ssh.service 2>/dev/null)" > /var/lib/soleur/ssh-at-first-bootcmd; } || true'
BOOT_SOCKET = "systemctl unmask ssh.socket >/dev/null 2>&1; systemctl disable --now ssh.socket >/dev/null 2>&1; systemctl mask --now ssh.socket >/dev/null 2>&1 || true"
BOOT_SERVICE = "test -e %s || systemctl mask --now ssh.service >/dev/null 2>&1 || true" % ARMED
ON_ERR_HEAD = ["rm -f %s || :" % ARMED, "systemctl mask --now ssh.service ssh.socket >/dev/null 2>&1 || :",
               "pkill -KILL -u soleur-jump >/dev/null 2>&1 || :"]
STAGE_ORDER = ["egress_load", "apt_path", "private_ip", "ssh_hostkey", "heartbeat_timer", "kernel_marker_timer", "jump_log_timer", "ssh_listen"]
# (#12867 C-a, F4, F6) The connector's stages, checked only when its unit is rendered: the install between
# kernel_settle and egress_load, the probe and the start after egress_load (before ssh_listen, which stays last).
CONNECTOR_STAGE_ORDER = ["cloudflared_install", "tunnel_origin_probe", "tunnel_connector"]
# The jump account's sshd AuthorizedKeysFile (a path, not a secret: it holds the CI PUBLIC key).
JUMP_ACL_PATH = "/etc/ssh/authorized_keys.d/soleur-jump"


def _entry(doc, path):
    hits = [w for w in doc.get("write_files") or [] if w.get("path") == path]
    return hits[0] if len(hits) == 1 else None


def sshd(render, tf_path):
    bad = []
    doc, _ = load_render(render)
    files = files_of(doc)
    targets, sources = derived_jump()
    src = sources[0] if len(sources) == 1 else None
    bip = bastion_ip(_read(tf_path))
    # Guard 1 row 8 / Guard 3 row 1: the two bootcmd masks, as whole items; no other bootcmd item names ssh.
    boot = [str(c).strip() for c in doc.get("bootcmd") or []]
    for want, what in ((BOOT_SOCKET, "ssh.socket is not unmasked, disabled and masked unconditionally in bootcmd (a start path the gate does not guard; a mask alone leaves ssh.service requiring it)"),
                       (BOOT_SERVICE, "ssh.service is not masked in bootcmd while the armed marker is absent")):
        if boot.count(want) != 1:
            bad.append("%s: want the item [%s]" % (what, want))
    # The whole list, exactly: no item may be appended to the record, and nothing else touches ssh at bootcmd.
    if boot != [BOOT_RECORD, BOOT_SOCKET, BOOT_SERVICE]:
        bad.append("bootcmd is not exactly [the first-bootcmd record, the ssh.socket mask, the ssh.service mask]: %r" % boot)
    # write_files may touch the ssh unit, sshd's config, the marker's directory or runtime units only at the
    # pinned paths (a drop-in under the sshd.service alias or service.d, a 03-*.conf, the marker itself).
    pinned = {DROPIN, "/etc/ssh/sshd_config.d/01-hardening.conf", "/etc/ssh/sshd_config.d/02-jump.conf", JUMP_ACL_PATH}
    for w in doc.get("write_files") or []:
        wp = str(w.get("path", ""))
        if re.match(r"/etc/systemd/system/(ssh|sshd|service)\b|/run/systemd/|/etc/ssh/|/var/lib/soleur/|/lib/systemd/", wp) and wp not in pinned:
            bad.append("write_files writes %s, outside the pinned ssh paths" % wp)
    # The users block: default first, then the jump account with no home, no password and no shell.
    users = doc.get("users") or []
    ju = [u for u in users if isinstance(u, dict) and u.get("name") == JUMP_USER]
    if not users or users[0] != "default":
        bad.append("users: does not keep default first (root's CI key and the image's default user)")
    if len(ju) != 1 or {k: ju[0].get(k) for k in ("system", "no_create_home", "lock_passwd", "shell")} != {
            "system": True, "no_create_home": True, "lock_passwd": True, "shell": "/usr/sbin/nologin"}:
        bad.append("users: %s is not exactly one system account with no home, a locked password and /usr/sbin/nologin" % JUMP_USER)
    # The drop-in, the proof script, the pin and the gate env file.
    d = _entry(doc, DROPIN)
    if d is None or d.get("content") != DROPIN_TEXT or (d.get("owner"), str(d.get("permissions"))) != ("root:root", "0644"):
        bad.append("%s is not exactly the gate drop-in (root:root 0644): %r" % (DROPIN, (d or {}).get("content")))
    pr = _entry(doc, PROOF)
    if pr is None or (pr.get("owner"), str(pr.get("permissions"))) != ("root:root", "0700") or "encoding" in pr:
        bad.append("%s is not one raw root:root 0700 write_files entry" % PROOF)
    elif pr.get("content") != _read(os.path.join(INFRA, "bastion-hostkey-proof.sh")):
        bad.append("%s is not byte-identical to bastion-hostkey-proof.sh" % PROOF)
    g = _entry(doc, "/etc/soleur/bastion-ssh-gate.env")
    if g is None or (g.get("owner"), str(g.get("permissions"))) != ("root:root", "0600") or g.get("content") != "SSH_SOURCE_IP=%s\nBASTION_PRIVATE_IP=%s\n" % (src, bip):
        bad.append("the gate env file is not root:root 0600 holding the connector row's two addresses (SSH_SOURCE_IP=%s, BASTION_PRIVATE_IP=%s)" % (src, bip))
    pin = _entry(doc, "/etc/soleur/bastion-ssh-pin")
    if pin is None or (pin.get("owner"), str(pin.get("permissions"))) != ("root:root", "0600"):
        bad.append("the pin file /etc/soleur/bastion-ssh-pin is not one root:root 0600 entry")
    # Guard 4 row 7: the key file, root-owned, from= exactly the source.
    # (#12867 C-a, F16) With the connector rendered, a second line: the same key, from= the bastion's own address
    # (the connector's loopback dials to its own sshd carry 10.0.1.70 as their source).
    a = _entry(doc, JUMP_ACL_PATH)
    lines = [l for l in str((a or {}).get("content", "")).splitlines() if l.strip()]
    conn = CF_UNIT in files
    if a is None or (a.get("owner"), str(a.get("permissions"))) != ("root:root", "0644") or len(lines) != (2 if conn else 1) \
            or not re.fullmatch(r'from="%s",restrict,port-forwarding ssh-ed25519 [A-Za-z0-9+/=]+( \S+)?' % re.escape(str(src)), lines[0]) \
            or (conn and lines[1] != lines[0].replace('from="%s",' % src, 'from="%s",' % bip, 1)):
        bad.append("%s is not one root:root 0644 line [from=\"%s\",restrict,port-forwarding ssh-ed25519 ...]%s: %r" % (
            JUMP_ACL_PATH, src, " plus the connector's second line, the same key from=\"%s\"" % bip if conn else "", lines))
    # Guard 4 rows 2-3: 02-jump.conf, exactly, with PermitOpen equal to the derived set at :22.
    want_jump = ("AllowUsers soleur-jump\nAllowTcpForwarding no\nMatch User soleur-jump\n  AuthorizedKeysFile %s\n"
                 "  AllowTcpForwarding local\n  PermitOpen %s\n  PermitTTY no\n  ForceCommand /usr/sbin/nologin\n") % (
                     JUMP_ACL_PATH, " ".join("%s:22" % t for t in targets))
    jc = files.get("/etc/ssh/sshd_config.d/02-jump.conf")
    if jc is None:
        bad.append("02-jump.conf is absent from the render")
    else:
        po = re.findall(r"^\s*PermitOpen\s+(.*)$", jc, re.M)
        if len(po) != 1 or sorted(po[0].split()) != sorted("%s:22" % t for t in targets):
            bad.append("PermitOpen is not exactly the derived jump set at :22 (%s): %r" % (" ".join(targets), po))
        if jc != want_jump:
            bad.append("02-jump.conf is not the pinned text")
    # The whole hardening file, so no second way to open a soleur-jump session (TrustedUserCAKeys,
    # AuthorizedKeysCommand, HostbasedAuthentication) and no second listener can be added to it.
    if files.get("/etc/ssh/sshd_config.d/01-hardening.conf") != HARDENING_TEXT:
        bad.append("01-hardening.conf is not the pinned text")
    # runcmd: on_err's head, the stage order, the proof call, the marker after the proof, ready last.
    text = "\n".join(str(i) for i in doc.get("runcmd") or [])
    lines = [l.strip() for l in text.splitlines() if l.strip() and not l.strip().startswith("#")]
    try:
        k = lines.index("on_err() {")
    except ValueError:
        bad.append("runcmd defines no on_err() {")
        k = None
    if k is not None:
        if lines[k + 1] != "trap - EXIT" or lines[k + 2:k + 5] != ON_ERR_HEAD:
            bad.append("on_err does not open with trap - EXIT, then %r (disarm, mask, kill before the flush): %r" % (ON_ERR_HEAD, lines[k + 1:k + 5]))
        body = []
        for l in lines[k + 1:]:
            if l == "}":
                break
            body.append(l)
        for l in body[1:]:
            if not (l.endswith("|| :") or l.endswith("|| :; fi") or l.startswith(("_emit ", "exit "))):
                bad.append("an on_err command does not end || : (set -e is on inside the trap): %s" % l)
    stages = [m.group(1) for m in (re.match(r"^STAGE=(\w+)", l) for l in lines) if m]
    seen = [x for x in stages if x in STAGE_ORDER]
    if seen != STAGE_ORDER:
        bad.append("stage order is %s, want %s" % (seen, STAGE_ORDER))
    if stages and stages[-1] != "ssh_listen":
        bad.append("ssh_listen is not the last stage (%s)" % stages[-1])
    cs = [x for x in stages if x in CONNECTOR_STAGE_ORDER]
    if conn:
        pos = lambda x: stages.index(x) if x in stages else -1
        if cs != CONNECTOR_STAGE_ORDER or not (pos("kernel_settle") < pos("cloudflared_install") < pos("egress_load") < pos("tunnel_origin_probe")):
            bad.append("connector stage order is %s, want %s with cloudflared_install between kernel_settle and egress_load" % (cs, CONNECTOR_STAGE_ORDER))
    elif cs:
        bad.append("connector stages %s in a render that does not install %s" % (cs, CF_UNIT))
    def stage_of(rx):
        cur, hits = None, []
        for l in lines:
            m = re.match(r"^STAGE=(\w+)", l)
            if m:
                cur = m.group(1)
            elif re.search(rx, l):
                hits.append(cur)
        return hits
    if stage_of(r"%s proof\b" % re.escape(PROOF)) != ["ssh_hostkey"]:
        bad.append("the proof is not called exactly once, in the ssh_hostkey stage: %s" % stage_of(r"%s proof\b" % re.escape(PROOF)))
    # Any line naming the marker, other than on_err's removal, is a write (`: >`, touch, install, cp).
    arm = stage_of(r"^(?!rm -f %s \|\| :$).*%s" % (re.escape(ARMED), re.escape(ARMED)))
    if arm != ["ssh_listen"]:
        bad.append("the armed marker is not written exactly once, in the ssh_listen stage (after the proof): %s" % arm)
    unit = r"(?<![\w/.-])sshd?(\.service|\.socket)?(?![\w/.-])"
    starts = stage_of(r"\bsystemctl\b[^\n]*\b(start|restart|reload|unmask|enable|reenable|link|revert|preset|preset-all|edit)\b[^\n]*%s" % unit)
    if not starts or set(starts) != {"ssh_listen"}:
        bad.append("a runcmd line starts, unmasks or enables ssh outside the ssh_listen stage: %s" % starts)
    # sshd run outside systemd, or a unit file or drop-in written from runcmd, bypasses the gate.
    for l in lines:
        if re.search(r"(^|[\s;&|(\"'])((/usr)?/s?bin/+)?sshd([\s;&|)\"']|$)|/etc/systemd/system/(ssh|sshd)(\.service)?(\.d)?\b"
                     r"|/etc/systemd/system/service\.d\b|/run/systemd/system/|/lib/systemd/system/sshd?\.", l):
            bad.append("a runcmd line runs sshd or writes an ssh unit outside write_files: %s" % l)
    return bad


def jump(infra, lock):
    targets, sources = derived_jump(infra)
    got = {}
    for l in _read(lock).splitlines():
        if l.strip() and not l.startswith("#"):
            k, _, v = l.partition(" ")
            got[k] = v.split()
    bad = []
    if got.get("jump_targets") != targets:
        bad.append("bastion-jump-inputs.lock jump_targets %s != derived %s: update the lock, and this PR owns a 'bastion replace follows' hold (bastion-host.md)" % (got.get("jump_targets"), targets))
    if got.get("ssh_source_ip") != sources:
        bad.append("bastion-jump-inputs.lock ssh_source_ip %s != derived %s: update the lock, and this PR owns a 'bastion replace follows' hold" % (got.get("ssh_source_ip"), sources))
    return bad


EMIT_READY = re.compile(r'^\s*_emit "soleur-cloud-init boot stage" fresh_boot_ready info\s*$')


def emitter(render):
    """The ready verdict is a live call in the rendered runcmd, after every check stage."""
    doc, _ = load_render(render)
    items = doc.get("runcmd") or []
    lines = [l for it in items for l in str(it).splitlines() if not l.strip().startswith("#")]
    hits = [i for i, l in enumerate(lines) if EMIT_READY.match(l)]
    if len(hits) != 1:
        return ["the comment-stripped runcmd carries %d live fresh_boot_ready _emit calls (expected 1)" % len(hits)]
    stages = [i for i, l in enumerate(lines) if re.match(r"^\s*STAGE=", l)]
    if stages and hits[0] < stages[-1]:
        return ["fresh_boot_ready is sent before the last STAGE= check (%s)" % lines[stages[-1]].strip()]
    return []


EW_SITES = ("systemctl enable --now nftables.service || { _egress_why; exit 1; }",
            "systemctl start bastion-egress.service || { _egress_why; exit 1; }")


# The reads _egress_why makes (journalctl --sync, the reason read, three systemctl show, the unit's
# last line): each must START its statement or command substitution with `timeout 10 ` (CTO Q29).
EW_READS = 6
# The kernel marker's first-post failure arm (#13157): its bounded journal reads are the one exception.
KM_ARM_OPEN = "timeout 90 systemctl start bastion-kernel-marker.service || {"
KM_ARM_CLOSE = '_emit "soleur-cloud-init boot stage" kernel_marker_first_post warning'
# (#12867 J-log) The jump login log's first-run arm, the same exemption on the same terms.
JL_ARM_OPEN = "timeout 70 systemctl start bastion-jump-log.service || {"
JL_ARM_CLOSE = '_emit "soleur-cloud-init boot stage" jump_log_first_post warning'
# (#14823) The tunnel connector's start failure arm (captures SKIP-CF: from bastion-egress.service), same terms.
CF_ARM_OPEN = "timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer > $D 2>&1 || {"
CF_ARM_CLOSE = '_emit "soleur-cloud-init boot stage" tunnel_connector_start warning'
EW_TOKEN = re.compile(r"(?<![\w-])(journalctl|systemctl)(?![\w-])")
EW_BOUNDED = re.compile(r"(?:^|\$\()timeout 10 (journalctl|systemctl)(?![\w-])")
OPENERS = {"if", "case", "while", "until", "for", "{"}
CLOSERS = {"fi", "esac", "done", "}"}


def depths(lines):
    """The nesting depth each (comment-stripped) shell line STARTS at: function bodies, brace groups,
    subshells, if/case/loops. None when the item cannot be balanced (fail closed)."""
    out, d = [], 0
    for l in lines:
        out.append(d)
        s = re.sub(r"'[^']*'|\"[^\"]*\"|\$\{[^}]*\}", " ", l)
        for tok in re.split(r"[\s;&|]+", s.replace("(", " ( ").replace(")", " ) ")):
            if tok in OPENERS or tok == "(":
                d += 1
            elif tok in CLOSERS or tok == ")":
                d -= 1
        if d < 0:
            return None
    return out if d == 0 else None


def egresswhy(render):
    """Both egress_load failure sites capture their reason through _egress_why (FAULT-B), each at the
    item's top level (a copy inside a function, brace group, subshell or `if` never runs on the failure
    path), nothing else reads the journal, and every read inside _egress_why is bounded by
    `timeout 10`: a reverted site falls back to systemd boilerplate with every other suite green, and
    an unbounded read can hang the fatal away (CTO Q29). The other bounded readers are the kernel marker's
    first-post failure arm (#13157), the jump login log's first-run arm (#12867 J-log), and the tunnel
    connector's start failure arm (#14823), each strictly paired from its open line to its warning close
    line with every journalctl read `timeout 10`-bounded."""
    bad = []
    doc, _ = load_render(render)
    items = [str(i) for i in doc.get("runcmd") or []]
    strip = lambda it: [l.strip() for l in it.splitlines() if l.strip() and not l.strip().startswith("#")]
    eg = [strip(it) for it in items if any(l.startswith("STAGE=egress_load") for l in strip(it))]
    if len(eg) != 1:
        return ["%d runcmd items set STAGE=egress_load (expected 1)" % len(eg)]
    dep = depths(eg[0])
    if dep is None:
        bad.append("the egress_load item's if/fi, {/}, (/) and loop keywords do not balance, so no call site can be placed at its top level")
    for site in EW_SITES:
        n = eg[0].count(site)
        if n != 1:
            bad.append("the egress_load item carries %d copies of '%s' (expected 1)" % (n, site))
        top = sum(1 for l, k in zip(eg[0], dep or []) if l == site and k == 0)
        if dep is not None and top != 1:
            bad.append("the egress_load item carries %d top-level copies of '%s' (expected 1; a copy inside a function, brace group, subshell or if never runs on the failure path)" % (top, site))
    arm_pairs = {KM_ARM_OPEN: KM_ARM_CLOSE, JL_ARM_OPEN: JL_ARM_CLOSE, CF_ARM_OPEN: CF_ARM_CLOSE}
    inside = False
    expect_close = None
    fns = 0
    body = []
    for it in items:
        for l in strip(it):
            if l == "_egress_why() {":
                inside, fns = True, fns + 1
                continue
            if inside and l == "}":
                inside = False
                continue
            if l in arm_pairs:
                if expect_close is not None:
                    bad.append("an unclosed first-post / connector-start failure arm before %s (expected %s)" % (l, expect_close))
                expect_close = arm_pairs[l]
                continue
            if expect_close is not None and l.startswith(expect_close):
                expect_close = None
                continue
            if inside:
                body.append(l)
            elif expect_close is not None and re.search(r"\bjournalctl\b", l):
                if len(EW_TOKEN.findall(l)) != len(EW_BOUNDED.findall(l)):
                    bad.append("an unbounded journalctl in a first-post arm (kernel_marker, jump_log, or tunnel_connector_start; every read begins with `timeout 10 `): %s" % l)
            elif re.search(r"\bjournalctl\b", l):
                bad.append("journalctl outside _egress_why: %s" % l)
        if expect_close is not None:
            bad.append("an unclosed first-post / connector-start failure arm (expected %s)" % expect_close)
            expect_close = None
    if fns != 1:
        bad.append("the runcmd defines _egress_why %d times (expected 1)" % fns)
    reads = sum(len(EW_TOKEN.findall(l)) for l in body)
    bounded = sum(len(EW_BOUNDED.findall(l)) for l in body)
    for l in body:
        if len(EW_TOKEN.findall(l)) != len(EW_BOUNDED.findall(l)):
            bad.append("a journalctl/systemctl read in _egress_why does not begin with `timeout 10 ` (a stalled journald or PID 1 would hang the fatal away): %s" % l)
    if fns == 1 and (reads != EW_READS or bounded != EW_READS):
        bad.append("_egress_why makes %d journalctl/systemctl reads, %d of them `timeout 10`-bounded (expected %d and %d)" % (reads, bounded, EW_READS, EW_READS))
    return bad


ANCHORS = ("STAGE=apt_update", "STAGE=apt_install")
PKG = re.compile(r"(apt-get install -y -o DPkg::Lock::Timeout=300) ([a-z0-9 .+-]+?);")


def settle_blocks(text):
    lines = text.splitlines()
    out = {}
    for a in ANCHORS:
        hits = [i for i, l in enumerate(lines) if l.strip() == a]
        out[a] = [lines[i] + "\n" + (lines[i + 1] if i + 1 < len(lines) else "") for i in hits]
    hits = [i for i, l in enumerate(lines) if l.strip() == "# ADR-326: one reboot onto the new kernel; runcmd re-runs."]
    blocks = []
    for i in hits:
        j = i + 1
        while j < len(lines) and lines[j] != "    fi":
            j += 1
        blocks.append("\n".join(lines[i:j + 1]))
    out["settle"] = blocks
    return out


def settle(web, bastion):
    bad = []
    w, b = settle_blocks(_read(web)), settle_blocks(_read(bastion))
    pkgs = None
    for k in list(ANCHORS) + ["settle"]:
        if len(w[k]) != 1:
            bad.append("cloud-init.yml carries %d '%s' blocks (expected 1)" % (len(w[k]), k))
            continue
        if len(b[k]) != 1:
            bad.append("bastion-cloud-init.yml carries %d '%s' blocks (expected 1)" % (len(b[k]), k))
            continue
        wb, bb = w[k][0], b[k][0]
        if k == "STAGE=apt_install":
            m = PKG.search(bb)
            pkgs = m.group(2).split() if m else []
            wb, bb = PKG.sub(r"\1 <pkgs>;", wb), PKG.sub(r"\1 <pkgs>;", bb)
        if wb != bb:
            bad.append("the '%s' block differs from cloud-init.yml's bytes: edit bastion-cloud-init.yml to match, then dispatch bastion-host-replace (#12879)" % k)
    if pkgs is not None and "linux-image-generic" not in pkgs:
        bad.append("linux-image-generic is not in the bastion's apt_install package list")
    return bad


def hostkey(render, pub, priv_file):
    bad = []
    doc, _ = load_render(render)
    # (#12867 PR B) The gate's pin is the Terraform public key, read from the render inputs, never the template.
    if str(files_of(doc).get("/etc/soleur/bastion-ssh-pin", "")).strip() != pub.strip():
        bad.append("the gate's pin file /etc/soleur/bastion-ssh-pin is not the Terraform key's public half")
    keys = doc.get("ssh_keys")
    if not isinstance(keys, dict):
        return ["the ssh_keys block is absent (sshd would mint its own keys)"]
    extra = sorted(set(keys) - {"ed25519_private", "ed25519_public"})
    if extra:
        bad.append("ssh_keys carries other key types: %s" % ", ".join(extra))
    if str(keys.get("ed25519_public", "")).strip() != pub.strip():
        bad.append("the rendered ed25519_public is not the Terraform key's public half")
    if str(keys.get("ed25519_private", "")).strip() != _read(priv_file).strip():
        bad.append("the rendered ed25519_private is not the Terraform key's private half")
    if doc.get("ssh_deletekeys") is not True:
        bad.append("ssh_deletekeys is not true")
    if "ssh_genkeytypes" in doc:
        bad.append("ssh_genkeytypes is set (keys other than the Terraform key could be generated)")
    return bad


# (#13414, CTO ruling B) The one definition of a script that rides raw in a `content: |` slot. PyYAML's
# Reader printable set, minus NEL, the two Unicode line separators and the BOM (each a line break or a
# stripped byte to some YAML reader); CR has its own fact. Escapes only, never literal separators.
YAML_UNSAFE = re.compile(r"[^\t\n\x20-\x7e\xa0-\u2027\u202a-\ud7ff\ue000-\ufefe\uff00-\ufffd\U00010000-\U0010ffff]")


def script_bytes(path):
    """One fact naming why `path` would not survive a clip-chomped literal block byte for byte."""
    name = os.path.basename(path)
    with open(path, "rb") as f:
        b = f.read()
    try:
        t = b.decode("utf-8", errors="strict")
    except UnicodeDecodeError:
        return ["%s: invalid UTF-8" % name]
    first = t.split("\n", 1)[0]
    m = YAML_UNSAFE.search(t)
    for bad, fact in (("\r" in t, "CR"),
                      (m, "YAML-unsafe character U+%04X" % ord(m.group()) if m else ""),
                      (not t.endswith("\n"), "no final LF"),
                      (t.endswith("\n\n"), "trailing blank line"),
                      (not first.strip(" \t"), "blank first line"),
                      (first[:1] in (" ", "\t"), "indented first line")):
        if bad:
            return ["%s: %s" % (name, fact)]
    return []


def glob_re(pat):
    out, i = "", 0
    while i < len(pat):
        if pat.startswith("**", i):
            out += ".*"
            i += 2
            if i < len(pat) and pat[i] == "/":
                i += 1
        elif pat[i] == "*":
            out += "[^/]*"
            i += 1
        elif pat[i] == "?":
            out += "[^/]"
            i += 1
        else:
            out += re.escape(pat[i])
            i += 1
    return re.compile("^" + out + "$")


# The workflows a bastion merge is expected to wake; any other push-path filter matching a bastion
# file is RED. The first three are the plan's (Proposed Solution). validate-vector-config.yml was
# measured here (#12866): its `apps/web-platform/infra/*.sh` filter matches every infra shell file,
# and it runs validation only (vector validate plus test suites), so it changes no production state.
EXPECTED_WAKE = {"apply-web-platform-infra.yml", "infra-validation.yml", "web-platform-release.yml",
                 "validate-vector-config.yml"}
# Push-triggered with NO path filter, so they wake on every merge whatever it touches. Reviewed
# (#12866 review; updated #12867 J-b2 R13): none applies Terraform, pushes an image or deploys. All
# except jump-drain-keeper.yml are read-only scanners/CI; jump-drain-keeper.yml runs in main-only
# environment infra-privileged, is inert unless local.jump_holder == "bastion", and mints a scoped
# contents:write + pull_requests:write App token solely to run `gh pr update-branch` on J-c/J-e. A
# new one is RED until it is reviewed into this set, because nothing about its paths says what a merge wakes.
EVERY_PUSH = {"ci.yml", "codeql-main-alert-gate.yml", "jump-drain-keeper.yml", "merge-bypass-audit.yml",
              "secret-scan.yml", "skill-security-scan-corpus.yml", "skill-security-scan-postmerge.yml",
              "tenant-integration.yml", "vendor-pin-verify.yml"}
BASTION_FILES = [
    "apps/web-platform/infra/bastion.tf",
    "apps/web-platform/infra/bastion-cloud-init.yml",
    "apps/web-platform/infra/bastion-egress.sh",
    "apps/web-platform/infra/bastion-heartbeat.sh",
    "apps/web-platform/infra/bastion-kernel-marker.sh",
    "apps/web-platform/infra/bastion-kernel-marker.test.sh",
    "apps/web-platform/infra/bastion-jump-log.sh",
    "apps/web-platform/infra/bastion-jump-log.test.sh",
    "apps/web-platform/infra/bastion.test.sh",
    "apps/web-platform/infra/lib/bastion-lint.py",
    "tests/scripts/lib/bastion-resources.txt",
    "tests/scripts/lib/bastion-host-birth-gate.sh",
    "tests/scripts/test-bastion-host-birth-gate.sh",
    "scripts/lib/bastion-boot-verify.sh",
    "tests/scripts/test-bastion-boot-verify.sh",
]


def shape(infra, root):
    bad = []
    tf = _read(os.path.join(infra, "bastion.tf"))
    fw = tf_block(tf, "hcloud_firewall", "bastion")
    if fw is None:
        bad.append("hcloud_firewall.bastion is absent")
    elif re.search(r"^\s*rule\s*\{", fw, re.M):
        bad.append("hcloud_firewall.bastion carries a rule block (it must have zero inbound rules)")
    srv = tf_block(tf, "hcloud_server", "bastion") or ""
    if not srv:
        bad.append("hcloud_server.bastion is absent")
    if not re.search(r'^\s*server_type\s*=\s*"cpx12"\s*$', srv, re.M):
        bad.append('hcloud_server.bastion server_type is not the literal "cpx12" (F4)')
    if not re.search(r'architecture\s*==\s*"x86"', srv):
        bad.append("hcloud_server.bastion carries no x86 architecture precondition")
    if re.search(r"firewall_ids", srv):
        bad.append("hcloud_server.bastion sets firewall_ids inline")
    m = re.search(r'^\s*bastion_private_ip\s*=\s*"([0-9.]+)"', tf, re.M)
    if not m:
        bad.append("local.bastion_private_ip is not a literal in bastion.tf")
    else:
        ip = ipaddress.ip_address(m.group(1))
        net = ipaddress.ip_network("10.0.1.0/24")
        if ip not in net or not (2 <= int(str(ip).split(".")[3]) <= 254):
            bad.append("bastion_private_ip %s is not a host address in %s" % (ip, net))
        taken = set()
        for name in sorted(os.listdir(infra)):
            if not name.endswith(".tf") or name == "bastion.tf":
                continue
            t = _read(os.path.join(infra, name))
            taken |= set(re.findall(r'private_ip\s*=\s*"(10\.0\.1\.[0-9]+)"', t))
            taken |= set(re.findall(r'_private_ip\s*=\s*"(10\.0\.1\.[0-9]+)"', t))
            if name == "variables.tf":
                g = re.search(r'variable "grok_dogfood_private_ip" \{.*?default\s*=\s*"([0-9.]+)"', t, re.S)
                if g:
                    taken.add(g.group(1))
        if not taken:
            bad.append("no other host private IP was found to compare against (0 checked)")
        if str(ip) in taken:
            bad.append("bastion_private_ip %s collides with another host's private IP" % ip)
    # (The 10.0.1.10 / "web-N" literal ban is web-hosts-generic.test.sh's ratchet, repo-wide.)
    files, bad_list = bastion_files(root)
    bad += bad_list
    wf_dir = os.path.join(root, ".github", "workflows")
    checked = 0
    loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)  # ~15x faster over 4 MB of workflows
    for name in sorted(os.listdir(wf_dir)):
        if not name.endswith((".yml", ".yaml")) or name in EXPECTED_WAKE:
            continue
        try:
            w = yaml.load(_read(os.path.join(wf_dir, name)), Loader=loader)
        except yaml.YAMLError as e:
            bad.append("%s does not parse, so its push filter cannot be read: %s" % (name, str(e).splitlines()[0]))
            continue
        on = (w or {}).get("on", (w or {}).get(True)) if isinstance(w, dict) else None
        if on == "push" or (isinstance(on, list) and "push" in on):
            on = {"push": None}
        if not isinstance(on, dict) or "push" not in on:
            continue
        push = on["push"] or {}
        if not isinstance(push, dict):
            continue
        checked += 1
        if push.get("tags") is not None and push.get("branches") is None and push.get("branches-ignore") is None:
            continue  # tag pushes only: a merge to main does not wake it
        pats, ign = push.get("paths"), push.get("paths-ignore")
        for rel in files:
            if pats is not None:
                pos = [p for p in pats if not p.startswith("!")]
                neg = [p[1:] for p in pats if p.startswith("!")]
                hit = any(glob_re(p).match(rel) for p in pos) and not any(glob_re(p).match(rel) for p in neg)
                why = "push path filter"
            elif ign is not None:
                hit = not any(glob_re(p).match(rel) for p in ign)
                why = "push paths-ignore filter (no ignore pattern covers it)"
            else:
                hit, why = name not in EVERY_PUSH, "push trigger with no path filter (not in the reviewed EVERY_PUSH set)"
            if hit:
                bad.append("%s's %s matches %s" % (name, why, rel))
    if checked == 0:
        bad.append("no workflow push trigger was read (0 checked)")
    return bad


def bastion_files(root):
    """The tracked code files named *bastion* (docs excluded), or the fixed list outside a checkout."""
    try:
        out = subprocess.run(["git", "-C", root, "ls-files", "-z", "--", "*bastion*"],
                             capture_output=True, check=True, timeout=30).stdout.decode()
    except (OSError, subprocess.SubprocessError):
        return BASTION_FILES, []
    tracked = sorted(p for p in out.split("\0") if p and not p.startswith(("knowledge-base/", "plugins/")))
    if not tracked:
        return BASTION_FILES, ["git ls-files found no *bastion* file under %s (0 checked)" % root]
    return tracked, []


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    mode, args = argv[1], argv[2:]
    try:
        if mode == "egress":
            bad = egress(*args)
        elif mode == "settle":
            bad = settle(*args)
        elif mode == "hostkey":
            bad = hostkey(args[0], _read(args[1]), args[2])
        elif mode == "shape":
            bad = shape(*args)
        elif mode == "emitter":
            bad = emitter(*args)
        elif mode == "egresswhy":
            bad = egresswhy(*args)
        elif mode == "sshd":
            bad = sshd(*args)
        elif mode == "jump":
            bad = jump(*args)
        elif mode == "script-bytes":
            bad = script_bytes(*args)
        else:
            print("HARNESS: unknown mode %s" % mode, file=sys.stderr)
            return 2
    except Exception as e:  # noqa: BLE001 — ANY crash is a harness fault (rc 2), never a RED (rc 1)
        print("HARNESS: %s: %s: %s" % (mode, type(e).__name__, e), file=sys.stderr)
        return 2
    for b in bad:
        print(b)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
