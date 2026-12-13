#!/usr/bin/env bash
# Guard 1: webhook-tls-config-and-parity (#13782, ADR-346).
#
# Verifies:
#   T1: webhook-tls.tf + server.tf + sibling *.tf — isolated doppler_project.webhook_tls & environment
#       (prevent_destroy = true), read-only doppler_service_token.webhook_tls_web scoped to
#       soleur-webhook-tls/prd, ECDSA P-256 key & leaf-as-trust-anchor cert (is_ca_certificate =
#       false, prevent_destroy = true, ignore_changes = [ip_addresses], no early_renewal_hours,
#       no dns_names), masked WEBHOOK_TLS_KEY/CERT in isolated project with exact config/value,
#       zero extra doppler_secret leaks across *.tf, masked base64 WEBHOOK_TLS_CA in soleur/prd,
#       zero webhook_tls refs (direct or via locals) in hcloud_server.web user_data or
#       terraform_data.webhook_tls_ca_web2.
#   T2: webhook-tls.conf.tmpl + systemd units + webhook.service + cloud-init.yml +
#       soleur-host-bootstrap.sh — single [webhook] section, syslog = yes, accept = ${bind_ip}:9443,
#       sslVersionMin = TLSv1.3, TLS 1.3 ciphersuites, TIMEOUTidle >= 150, no debug/sslVersionMax,
#       unit hardening + TimeoutStartSec=45, no EnvironmentFile=/User=/ConditionPathExists=,
#       no fresh-host unit enablement.
#   T3: soleur-webhook-tls.sh hermetic behavioral sandbox — flag-enforcing shims (exit 64 on
#       wrong flags, exit 3 on inactive systemctl is-active), nonexistent-env-file isolation for
#       health mode, sed-not-source proof, fetch happy/fallback/pubkey-mismatch/no-fallback,
#       ALL health refusal arms (listener_down, wildcard bind, bind_ip_missing, ca_missing,
#       cert_missing without cert_expiring, tls13_fail, tls12_accepted, cert_mismatch,
#       cert_expiring <90d, fetch_failed), #7797 xtrace refusal, and soleur-host-bootstrap.sh
#       STAGE=webhook_tls_ca fail-closed on every branch + post-condition + hardened PEM gates (#13782 D3),
#       the webhook_tls_probe_silent alert (Guard 2, D5) and the bastion connector CA entry (T5, D4).
#   M1-M6: batched structural mutation matrix + non-canonical valid control + AP-023 conservation check.
#
# CONTRACT & RESIDUALS:
#   Guards: root-level HCL in apps/web-platform/infra/*.tf, stunnel4 INI, systemd units, and
#           soleur-webhook-tls.sh + soleur-host-bootstrap.sh STAGE=webhook_tls_ca.
#   R1 (residual): runtime stunnel4 binary TLS handshake behavior on live hosts is verified by
#                  Leg 2 remote-exec (webhook_tls_install + webhook_tls_ca_web2 3-leg TLS 1.3 test).
#   R2 (residual): Doppler project IAM outside Terraform is enforced by Doppler RBAC & drift runs.
#
# All fixtures are SYNTHESIZED (cq-test-fixtures-synthesized-only) and use 10.0.1.12 (web-3).
# Run: bash apps/web-platform/infra/webhook-tls.test.sh

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$DIR/soleur-webhook-tls.sh"
TF="$DIR/webhook-tls.tf"
CONF="$DIR/webhook-tls.conf.tmpl"
SVC="$DIR/soleur-webhook-tls.service"
HSVC="$DIR/soleur-webhook-tls-health.service"
HTMR="$DIR/soleur-webhook-tls-health.timer"
SRV="$DIR/server.tf"
WHSVC="$DIR/webhook.service"
CINIT="$DIR/cloud-init.yml"
BOOT="$DIR/soleur-host-bootstrap.sh"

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
  printf '[FATAL] webhook-tls.test.sh: instrument self-test failed\n' >&2
  exit 1
fi
passes=$_sp; fails=$_sf; cases=$_sc

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ── Structural checker (Python, string/comment-aware, reusable across real tree + mutations) ──
cat > "$TMP/check_struct.py" <<'PY'
import glob, os, re, sys

def strip_hcl_comments(text):
    out = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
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
        if ch == '#' or text.startswith("//", i):
            while i < n and text[i] != '\n':
                i += 1
            continue
        if text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end == -1:
                break
            out.append("\n" * text[i:end + 2].count("\n"))
            i = end + 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)

def extract_block(text, header_re):
    m = re.search(header_re, text)
    if not m:
        return None
    i = m.end() - 1
    depth = 0
    in_str = False
    j = i
    while j < len(text):
        c = text[j]
        if in_str:
            if c == '\\' and j + 1 < len(text):
                j += 2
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
                    return text[m.start():j + 1]
        j += 1
    return None

def parse_ini(path, case_insensitive=False):
    sections = {"__global__": []}
    cur = "__global__"
    for raw in open(path).read().splitlines():
        s = raw.strip()
        if not s or s.startswith("#") or s.startswith(";"):
            continue
        m = re.match(r'^\[([^\]]+)\]$', s)
        if m:
            cur = m.group(1).strip()
            sections.setdefault(cur, [])
            continue
        if "=" in s:
            k, v = [x.strip() for x in s.split("=", 1)]
            if case_insensitive:
                k = k.lower()
            sections.setdefault(cur, []).append((k, v))
    return sections

def check_all(tf_path, conf_path, svc_path, hsvc_path, htmr_path, srv_path, whsvc_path, cinit_path, boot_path):
    errs = []
    tf_raw = open(tf_path).read()
    if "/*" in tf_raw or "*/" in tf_raw:
        errs.append("webhook-tls.tf must not contain /* */ block comments")
    tf = strip_hcl_comments(tf_raw)

    required_resources = [
        ("doppler_project", "webhook_tls"),
        ("doppler_environment", "webhook_tls_prd"),
        ("doppler_service_token", "webhook_tls_web"),
        ("tls_private_key", "webhook_tls"),
        ("tls_self_signed_cert", "webhook_tls"),
        ("doppler_secret", "webhook_tls_key"),
        ("doppler_secret", "webhook_tls_cert"),
        ("doppler_secret", "webhook_tls_ca"),
    ]
    blocks = {}
    for rtype, rname in required_resources:
        blk = extract_block(tf, rf'resource\s+"{rtype}"\s+"{rname}"\s*\{{')
        if not blk:
            errs.append(f"missing resource {rtype}.{rname}")
        else:
            blocks[f"{rtype}.{rname}"] = blk
    if len(blocks) == 0:
        errs.append("vacuity: 0 resources extracted from webhook-tls.tf")
        return errs

    for addr in ("doppler_project.webhook_tls", "doppler_environment.webhook_tls_prd",
                 "tls_private_key.webhook_tls", "tls_self_signed_cert.webhook_tls"):
        blk = blocks.get(addr, "")
        if not re.search(r'\bprevent_destroy\s*=\s*true\b', blk):
            errs.append(f"{addr} missing prevent_destroy = true")

    tok_blk = blocks.get("doppler_service_token.webhook_tls_web", "")
    if not re.search(r'\bproject\s*=\s*doppler_project\.webhook_tls\.name\b', tok_blk):
        errs.append("doppler_service_token.webhook_tls_web must target doppler_project.webhook_tls.name")
    if not re.search(r'\bconfig\s*=\s*doppler_environment\.webhook_tls_prd\.slug\b', tok_blk):
        errs.append("doppler_service_token.webhook_tls_web must target doppler_environment.webhook_tls_prd.slug")
    if not re.search(r'\baccess\s*=\s*"read"', tok_blk):
        errs.append('doppler_service_token.webhook_tls_web missing access = "read"')
    if not re.search(r'\bcreate_before_destroy\s*=\s*true\b', tok_blk):
        errs.append("doppler_service_token.webhook_tls_web missing create_before_destroy = true")

    key_blk = blocks.get("tls_private_key.webhook_tls", "")
    if not re.search(r'\balgorithm\s*=\s*"ECDSA"', key_blk) or not re.search(r'\becdsa_curve\s*=\s*"P256"', key_blk):
        errs.append("tls_private_key.webhook_tls must be ECDSA P256")

    cert_blk = blocks.get("tls_self_signed_cert.webhook_tls", "")
    if not re.search(r'\bis_ca_certificate\s*=\s*false\b', cert_blk):
        errs.append("tls_self_signed_cert.webhook_tls must set is_ca_certificate = false")
    if re.search(r'\bearly_renewal_hours\b', cert_blk):
        errs.append("tls_self_signed_cert.webhook_tls must not set early_renewal_hours")
    if re.search(r'\bdns_names\b', cert_blk):
        errs.append("tls_self_signed_cert.webhook_tls must not set dns_names (IP SANs only)")
    if not re.search(r'\bip_addresses\s*=\s*\[for\s+\w+\s+in\s+values\(var\.web_hosts\)\s*:\s*\w+\.private_ip\]', cert_blk):
        errs.append("tls_self_signed_cert.webhook_tls must derive ip_addresses from var.web_hosts")
    if not re.search(r'\bignore_changes\s*=\s*\[\s*ip_addresses\s*\]', cert_blk):
        errs.append("tls_self_signed_cert.webhook_tls must set ignore_changes = [ip_addresses]")
    if not re.search(r'\bvalidity_period_hours\s*=\s*87600\b', cert_blk):
        errs.append("tls_self_signed_cert.webhook_tls must set validity_period_hours = 87600")

    for saddr, sname, sval in (
        ("doppler_secret.webhook_tls_key", "WEBHOOK_TLS_KEY", "tls_private_key.webhook_tls.private_key_pem"),
        ("doppler_secret.webhook_tls_cert", "WEBHOOK_TLS_CERT", "tls_self_signed_cert.webhook_tls.cert_pem"),
    ):
        sblk = blocks.get(saddr, "")
        if not re.search(r'\bproject\s*=\s*doppler_project\.webhook_tls\.name\b', sblk):
            errs.append(f"{saddr} must target doppler_project.webhook_tls.name (isolated project)")
        if not re.search(r'\bconfig\s*=\s*doppler_environment\.webhook_tls_prd\.slug\b', sblk):
            errs.append(f"{saddr} must target doppler_environment.webhook_tls_prd.slug")
        if re.search(r'\bproject\s*=\s*"soleur"', sblk):
            errs.append(f"{saddr} must NEVER target soleur/prd")
        if not re.search(rf'\bname\s*=\s*"{sname}"', sblk):
            errs.append(f"{saddr} name must be {sname}")
        if sval not in sblk:
            errs.append(f"{saddr} must reference {sval}")
        if not re.search(r'\bvisibility\s*=\s*"masked"', sblk):
            errs.append(f'{saddr} must set visibility = "masked"')

    # Sweep webhook-tls.tf + sibling *.tf for any extra doppler_secret leaking tls_private_key.webhook_tls
    # or locals aliasing webhook_tls private key / service token (SE-03).
    infra_dir = os.path.dirname(os.path.abspath(tf_path))
    for sib in sorted(glob.glob(os.path.join(infra_dir, "*.tf"))):
        sib_bn = os.path.basename(sib)
        sib_clean = tf if os.path.abspath(sib) == os.path.abspath(tf_path) else strip_hcl_comments(open(sib).read())
        for m_ds in re.finditer(r'resource\s+"doppler_secret"\s+"([^"]+)"\s*\{', sib_clean):
            ds_name = m_ds.group(1)
            ds_blk = extract_block(sib_clean[m_ds.start():], r'resource\s+"doppler_secret"\s+"[^"]+"\s*\{') or ""
            if ds_name != "webhook_tls_key" and re.search(r'tls_private_key\.webhook_tls|webhook_tls_key|WEBHOOK_TLS_KEY', ds_blk):
                errs.append(f"{sib_bn}: extra doppler_secret.{ds_name} leaks webhook_tls private key")
        for m_loc in re.finditer(r'\blocals\s*\{', sib_clean):
            loc_blk = extract_block(sib_clean[m_loc.start():], r'\blocals\s*\{') or ""
            if re.search(r'tls_private_key\.webhook_tls|doppler_service_token\.webhook_tls_web|doppler_secret\.webhook_tls_key', loc_blk):
                errs.append(f"{sib_bn}: locals block must not alias webhook_tls private key or token")

    ca_blk = blocks.get("doppler_secret.webhook_tls_ca", "")
    if not re.search(r'\bproject\s*=\s*"soleur"', ca_blk) or not re.search(r'\bconfig\s*=\s*"prd"', ca_blk):
        errs.append("doppler_secret.webhook_tls_ca must live in soleur/prd")
    if not re.search(r'\bname\s*=\s*"WEBHOOK_TLS_CA"', ca_blk):
        errs.append('doppler_secret.webhook_tls_ca name must be "WEBHOOK_TLS_CA"')
    if not re.search(r'\bvisibility\s*=\s*"masked"', ca_blk):
        errs.append('doppler_secret.webhook_tls_ca must set visibility = "masked"')
    if "base64encode(tls_self_signed_cert.webhook_tls.cert_pem)" not in ca_blk:
        errs.append("doppler_secret.webhook_tls_ca must base64encode tls_self_signed_cert.webhook_tls.cert_pem")

    # stunnel4 5.72 section-aware, case-insensitive, duplicate-rejecting check
    conf_sec = parse_ini(conf_path, case_insensitive=True)
    total_conf_kv = sum(len(v) for v in conf_sec.values())
    if total_conf_kv == 0:
        errs.append("vacuity: 0 directives extracted from webhook-tls.conf.tmpl")
        return errs
    extra_secs = set(conf_sec.keys()) - {"__global__", "webhook"}
    if extra_secs:
        errs.append(f"webhook-tls.conf.tmpl unexpected sections: {sorted(extra_secs)}")
    for sname, pairs in conf_sec.items():
        keys = [k for k, _ in pairs]
        if len(keys) != len(set(keys)):
            errs.append(f"webhook-tls.conf.tmpl duplicate directive in [{sname}]")
    g = dict(conf_sec.get("__global__", []))
    w = dict(conf_sec.get("webhook", []))
    for forb in ("debug", "sslversion", "sslversionmax"):
        if forb in g or forb in w:
            errs.append(f"webhook-tls.conf.tmpl must not set {forb} =")
    for req_k, req_v in (("foreground", "yes"), ("setuid", "stunnel4"), ("setgid", "stunnel4"), ("syslog", "yes")):
        if g.get(req_k) != req_v:
            errs.append(f"webhook-tls.conf.tmpl global missing {req_k} = {req_v}")
    for svc_only in ("ciphersuites", "sslversionmin", "options", "renegotiation"):
        if svc_only in g:
            errs.append(f"webhook-tls.conf.tmpl {svc_only} must sit inside [webhook], not global")
    if w.get("accept") != "${bind_ip}:9443":
        errs.append(f"webhook-tls.conf.tmpl [webhook] accept must be ${{bind_ip}}:9443 (got {w.get('accept')!r})")
    if w.get("connect") != "127.0.0.1:9000":
        errs.append("webhook-tls.conf.tmpl [webhook] connect must be 127.0.0.1:9000")
    if w.get("cert") != "/run/soleur-webhook-tls/cert.pem" or w.get("key") != "/run/soleur-webhook-tls/key.pem":
        errs.append("webhook-tls.conf.tmpl [webhook] cert/key must point into /run/soleur-webhook-tls/")
    if w.get("sslversionmin") != "TLSv1.3":
        errs.append(f"webhook-tls.conf.tmpl [webhook] sslVersionMin must be TLSv1.3 (got {w.get('sslversionmin')!r})")
    cs_tokens = [t.strip() for t in w.get("ciphersuites", "").split(":") if t.strip()]
    allowed_tls13 = {"TLS_AES_256_GCM_SHA384", "TLS_CHACHA20_POLY1305_SHA256", "TLS_AES_128_GCM_SHA256"}
    if not cs_tokens or not set(cs_tokens).issubset(allowed_tls13):
        errs.append(f"webhook-tls.conf.tmpl [webhook] ciphersuites invalid: {w.get('ciphersuites')!r}")
    if w.get("options") != "NO_TICKET":
        errs.append("webhook-tls.conf.tmpl [webhook] missing options = NO_TICKET")
    if w.get("renegotiation") != "no":
        errs.append("webhook-tls.conf.tmpl [webhook] missing renegotiation = no")
    ti = w.get("timeoutidle", "")
    if not ti.isdigit() or int(ti) < 150:
        errs.append(f"webhook-tls.conf.tmpl [webhook] TIMEOUTidle must be >= 150 (got {ti!r}; must exceed 120s hooks and 90s keepAlive)")
    for tk in ("timeoutconnect", "timeoutbusy"):
        if not w.get(tk, "").isdigit():
            errs.append(f"webhook-tls.conf.tmpl [webhook] missing numeric {tk}")

    # Systemd unit hardening checks (section-aware, comment-stripped, duplicate-rejecting)
    svc_sec = parse_ini(svc_path)
    svc_s = svc_sec.get("Service", [])
    svc_keys = [k for k, _ in svc_s]
    if len(svc_keys) != len(set(svc_keys)):
        errs.append("soleur-webhook-tls.service has duplicate [Service] directive")
    svc_map = dict(svc_s)
    for req_k, req_v in (
        ("RuntimeDirectory", "soleur-webhook-tls"),
        ("RuntimeDirectoryMode", "0750"),
        ("RuntimeDirectoryPreserve", "restart"),
        ("ExecStartPre", "+/usr/local/bin/soleur-webhook-tls fetch"),
        ("ExecStart", "/usr/bin/stunnel4 /etc/soleur/webhook-tls.conf"),
        ("NoNewPrivileges", "yes"),
        ("ProtectSystem", "strict"),
        ("ProtectHome", "yes"),
        ("PrivateTmp", "yes"),
        ("PrivateDevices", "yes"),
        ("CapabilityBoundingSet", "CAP_SETUID CAP_SETGID"),
        ("RestrictAddressFamilies", "AF_INET AF_INET6 AF_UNIX"),
        ("SystemCallFilter", "@system-service"),
        ("MemoryDenyWriteExecute", "yes"),
    ):
        if svc_map.get(req_k) != req_v:
            errs.append(f"soleur-webhook-tls.service [Service] missing {req_k}={req_v}")
    all_svc_keys = {k for pairs in svc_sec.values() for k, _ in pairs}
    for forbid in ("EnvironmentFile", "User", "ConditionPathExists"):
        if forbid in all_svc_keys:
            errs.append(f"soleur-webhook-tls.service must NOT set {forbid}=")

    hsvc_sec = parse_ini(hsvc_path)
    hsvc_map = dict(hsvc_sec.get("Service", []))
    for req_k, req_v in (
        ("Type", "oneshot"),
        ("SyslogIdentifier", "webhook-tls-health"),
        ("TimeoutStartSec", "45"),
        ("NoNewPrivileges", "yes"),
        ("ProtectSystem", "strict"),
        ("ExecStart", "/usr/local/bin/soleur-webhook-tls"),
    ):
        if hsvc_map.get(req_k) != req_v:
            errs.append(f"soleur-webhook-tls-health.service [Service] missing {req_k}={req_v}")

    htmr_sec = parse_ini(htmr_path)
    htmr_map = dict(htmr_sec.get("Timer", []))
    if htmr_map.get("OnUnitActiveSec") != "5min":
        errs.append("soleur-webhook-tls-health.timer [Timer] missing OnUnitActiveSec=5min")

    # server.tf user_data decoupling & web-2 zero-credential denylist
    srv = strip_hcl_comments(open(srv_path).read())
    web_srv = extract_block(srv, r'resource\s+"hcloud_server"\s+"web"\s*\{') or ""
    if not web_srv:
        errs.append("could not extract hcloud_server.web from server.tf")
    elif re.search(r'tls_(?:private_key|self_signed_cert)\.webhook_tls|doppler_(?:secret|service_token)\.webhook_tls_', web_srv):
        errs.append("hcloud_server.web user_data must not reference tls_*.webhook_tls or doppler_*.webhook_tls_*")

    w2_blk = extract_block(srv, r'resource\s+"terraform_data"\s+"webhook_tls_ca_web2"\s*\{') or ""
    if not w2_blk:
        errs.append("missing terraform_data.webhook_tls_ca_web2 in server.tf")
    else:
        for cred in ("doppler_service_token", "tls_private_key", "WEBHOOK_TLS_KEY", "doppler_secret.webhook_tls_key", "webhook_tls_web"):
            if cred in w2_blk:
                errs.append(f"terraform_data.webhook_tls_ca_web2 must never reference {cred}")

    w1_blk = extract_block(srv, r'resource\s+"terraform_data"\s+"webhook_tls_install"\s*\{') or ""
    if not w1_blk:
        errs.append("missing terraform_data.webhook_tls_install in server.tf")
    else:
        if 'rm -f -- \\"$0\\"' not in w1_blk:
            errs.append('terraform_data.webhook_tls_install missing rm -f -- "$0" in secret remote-exec')
        if "umask 0177" not in w1_blk:
            errs.append("terraform_data.webhook_tls_install missing umask 0177 in secret remote-exec")
        if "NEEDRESTART_MODE=l" not in w1_blk or "NEEDRESTART_SUSPEND=1" not in w1_blk:
            errs.append("terraform_data.webhook_tls_install missing NEEDRESTART suppression on apt-get")

    # No webhook.service, cloud-init.yml, or soleur-host-bootstrap.sh coupling
    wh_text = open(whsvc_path).read()
    if "soleur-webhook-tls" in wh_text:
        errs.append("webhook.service must not couple to soleur-webhook-tls")
    for label, p in (("cloud-init.yml", cinit_path), ("soleur-host-bootstrap.sh", boot_path)):
        txt = "\n".join(l for l in open(p).read().splitlines() if not l.lstrip().startswith("#"))
        if re.search(r'systemctl\b[^\n]*(enable|start|restart)[^\n]*soleur-webhook-tls', txt):
            errs.append(f"{label} must not enable or start soleur-webhook-tls on fresh hosts")

    return errs

if __name__ == "__main__":
    if sys.argv[1] == "--batch":
        # PERF-03: run all structural mutations in one Python process (1x server.tf read instead of 16x).
        base_paths = sys.argv[2:11]
        base_names = [
            "webhook-tls.tf", "webhook-tls.conf.tmpl", "soleur-webhook-tls.service",
            "soleur-webhook-tls-health.service", "soleur-webhook-tls-health.timer",
            "server.tf", "webhook.service", "cloud-init.yml", "soleur-host-bootstrap.sh",
        ]
        import tempfile
        specs = [
            ("M1a: sslVersionMin TLSv1.2", "webhook-tls.conf.tmpl", 's = s.replace("sslVersionMin = TLSv1.3", "sslVersionMin = TLSv1.2")', 1, "sslVersionMin"),
            ("M1b: ciphersuites in global", "webhook-tls.conf.tmpl", 's = "ciphersuites = TLS_AES_256_GCM_SHA384\\n" + s', 1, "must sit inside [webhook]"),
            ("M1c: debug = 7 added", "webhook-tls.conf.tmpl", 's = "debug = 7\\n" + s', 1, "must not set debug"),
            ("M1d: TIMEOUTidle lowered to 60", "webhook-tls.conf.tmpl", 's = s.replace("TIMEOUTidle = 180", "TIMEOUTidle = 60")', 1, "TIMEOUTidle must be >= 150"),
            ("M2a: empty webhook-tls.tf", "webhook-tls.tf", 's = "# empty\\n"', 1, "vacuity"),
            ("M2b: empty webhook-tls.conf.tmpl", "webhook-tls.conf.tmpl", 's = "# empty\\n"', 1, "vacuity"),
            ("M3a: WEBHOOK_TLS_KEY moved to soleur", "webhook-tls.tf", 's = s.replace("project    = doppler_project.webhook_tls.name", "project    = \\"soleur\\"", 1)', 1, "isolated project"),
            ("M3b: token injected in webhook_tls_ca_web2", "server.tf", 's = s.replace("ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)\\n  }", "ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)\\n    tok = doppler_service_token.webhook_tls_web.key\\n  }", 1)', 1, "must never reference"),
            ("M3c: extra doppler_secret leaks private key", "webhook-tls.tf", 's = s + "\\nresource \\"doppler_secret\\" \\"leak\\" {\\n  project = \\"soleur\\"\\n  config = \\"prd\\"\\n  name = \\"LEAK\\"\\n  value = tls_private_key.webhook_tls.private_key_pem\\n}\\n"', 1, "extra doppler_secret.leak"),
            ("M4a: is_ca_certificate = true", "webhook-tls.tf", 's = s.replace("is_ca_certificate = false", "is_ca_certificate = true")', 1, "is_ca_certificate = false"),
            ("M4b: early_renewal_hours added", "webhook-tls.tf", 's = s.replace("validity_period_hours = 87600", "validity_period_hours = 87600\\n  early_renewal_hours = 720")', 1, "early_renewal_hours"),
            ("M4c: drop prevent_destroy on project", "webhook-tls.tf", 's = s.replace("lifecycle {\\n    prevent_destroy = true", "lifecycle {\\n    prevent_destroy = false", 1)', 1, "prevent_destroy = true"),
            ("M4d: drop ignore_changes on cert", "webhook-tls.tf", 's = s.replace("ignore_changes = [ip_addresses]", "# removed")', 1, "ignore_changes = [ip_addresses]"),
            ("M4e: EnvironmentFile= added to service", "soleur-webhook-tls.service", 's = s + "\\nEnvironmentFile=/etc/default/webhook-tls-doppler\\n"', 1, "EnvironmentFile="),
            ("M4f: ConditionPathExists= added to service", "soleur-webhook-tls.service", 's = s + "\\nConditionPathExists=/etc/default/webhook-tls-doppler\\n"', 1, "ConditionPathExists="),
            ("M6: non-canonical valid ciphersuites", "webhook-tls.conf.tmpl", 's = s.replace("ciphersuites = TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256", "# reordered\\nciphersuites = TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384")', 0, ""),
        ]
        raw_cache = {name: open(p).read() for name, p in zip(base_names, base_paths)}
        with tempfile.TemporaryDirectory() as td:
            for name, content in raw_cache.items():
                open(os.path.join(td, name), "w").write(content)
            for label, target, code, expect_rc, needle in specs:
                s = raw_cache[target]
                ns = {"s": s}
                exec(code, ns)
                if ns["s"] == s:
                    print(f"FAIL|{label}|mutator was a no-op")
                    continue
                tpath = os.path.join(td, target)
                open(tpath, "w").write(ns["s"])
                try:
                    m_errs = check_all(*[os.path.join(td, n) for n in base_names])
                finally:
                    open(tpath, "w").write(s)
                rc = 0 if not m_errs else 1
                out = "; ".join(m_errs)
                ok = (rc == 0 and not out) if expect_rc == 0 else (rc == 1 and needle in out)
                print(f"{'PASS' if ok else 'FAIL'}|{label}|rc={rc} out={out}")
        sys.exit(0)
    errs = check_all(*sys.argv[1:10])
    for e in errs:
        print(e)
    sys.exit(0 if not errs else 1)
PY

# T1 & T2: Real tree must pass cleanly.
cases=$((cases + 1))
_real_rc=0
_real_out="$(python3 "$TMP/check_struct.py" "$TF" "$CONF" "$SVC" "$HSVC" "$HTMR" "$SRV" "$WHSVC" "$CINIT" "$BOOT" 2>&1)" || _real_rc=$?
if [[ "$_real_rc" -eq 0 && -z "$_real_out" ]]; then pass
else fail "T1/T2 real tree structural check failed (rc=$_real_rc): $_real_out"; fi

# M1-M6: Batched structural mutation matrix (PERF-03: single python3 process).
_bat_rc=0
_bat_out="$(python3 "$TMP/check_struct.py" --batch "$TF" "$CONF" "$SVC" "$HSVC" "$HTMR" "$SRV" "$WHSVC" "$CINIT" "$BOOT" 2>&1)" || _bat_rc=$?
if [[ "$_bat_rc" -ne 0 || -z "$_bat_out" ]]; then
  cases=$((cases + 1))
  fail "M1-M6 batch runner exited rc=$_bat_rc: $_bat_out"
else
  while IFS='|' read -r _res _lbl _det; do
    [[ -z "$_res" ]] && continue
    cases=$((cases + 1))
    if [[ "$_res" == "PASS" ]]; then pass
    else fail "Mutation '$_lbl' failed ($_det)"; fi
  done <<<"$_bat_out"
fi

# ── T3 & M5: Hermetic behavioral sandbox for soleur-webhook-tls.sh (uses 10.0.1.12 only) ──
SBX="$TMP/sbx"
assert_fixture_dir "$SBX"
mkdir -p "$SBX/bin" "$SBX/run" "$SBX/etc"

# Synthesize 3 ephemeral ECDSA P-256 keypairs (cq-test-fixtures-synthesized-only; IP 10.0.1.12):
#   src-*: 10y healthy cert; alt-*: second distinct keypair (mismatch); exp-*: 30d (<90d expiring) cert
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -keyout "$SBX/src-key.pem" -out "$SBX/src-cert.pem" -days 3650 \
  -subj "/CN=soleur-webhook-tls-test/O=Test" \
  -addext "subjectAltName=IP:10.0.1.12" -addext "basicConstraints=CA:FALSE" >/dev/null 2>&1
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -keyout "$SBX/alt-key.pem" -out "$SBX/alt-cert.pem" -days 3650 \
  -subj "/CN=soleur-webhook-tls-alt/O=Test" \
  -addext "subjectAltName=IP:10.0.1.12" -addext "basicConstraints=CA:FALSE" >/dev/null 2>&1
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -keyout "$SBX/exp-key.pem" -out "$SBX/exp-cert.pem" -days 30 \
  -subj "/CN=soleur-webhook-tls-exp/O=Test" \
  -addext "subjectAltName=IP:10.0.1.12" -addext "basicConstraints=CA:FALSE" >/dev/null 2>&1

cp "$SBX/src-cert.pem" "$SBX/etc/ca.pem"
# shellcheck disable=SC2016  # literal ${bind_ip} placeholder in template
sed 's|\${bind_ip}|10.0.1.12|g' "$CONF" > "$SBX/etc/webhook-tls.conf"
# Include an un-commented command-substitution decoy proving sed-not-source (#9639 F5)
# shellcheck disable=SC2016  # intentional literal command substitution in fixture
printf 'DECOY=$(touch %s/pwned)\nDOPPLER_TOKEN=dp.st.test.synthesized000\n' "$SBX" > "$SBX/etc/doppler.env"
_MY_USER="$(id -un)"
_MY_GROUP="$(id -gn)"

# Flag-enforcing shims (TD-02 / TD-R1: refuse wrong flags/values with exit 64 and log to shim-refusals.log)
cat > "$SBX/bin/doppler" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$DOPPLER_CONFIG_DIR" > "$SBX_ROOT/doppler_config_dir.seen"
printf '%s\n' "$*" >> "$SBX_ROOT/doppler.invoked"
[[ "${MOCK_DOPPLER_FAIL:-0}" == "1" ]] && exit 1
if [[ "${DOPPLER_TOKEN:-}" != "dp.st.test.synthesized000" ]]; then
  echo "SHIM_REFUSED(doppler): unexpected DOPPLER_TOKEN" >> "$SBX_ROOT/shim-refusals.log"
  exit 64
fi
if [[ "$*" != *"--project soleur-webhook-tls"* || "$*" != *"--config prd"* || "$*" != *"--plain"* || "$*" != *"--raw"* ]]; then
  echo "SHIM_REFUSED(doppler): missing required doppler flags: $*" >> "$SBX_ROOT/shim-refusals.log"
  exit 64
fi
case "$3" in
  WEBHOOK_TLS_KEY)  cat "$SBX_ROOT/src-key.pem" ;;
  WEBHOOK_TLS_CERT)
    if [[ "${MOCK_MISMATCH_CERT:-0}" == "1" ]]; then cat "$SBX_ROOT/alt-cert.pem"
    else cat "$SBX_ROOT/src-cert.pem"; fi ;;
  *) echo "SHIM_REFUSED(doppler): unexpected secret $3" >> "$SBX_ROOT/shim-refusals.log"; exit 64 ;;
esac
SH

cat > "$SBX/bin/systemctl" <<'SH'
#!/usr/bin/env bash
if [[ "$*" != *"soleur-webhook-tls"* ]]; then
  echo "SHIM_REFUSED(systemctl): unexpected args: $*" >> "$SBX_ROOT/shim-refusals.log"
  exit 64
fi
case "$1" in
  is-active)
    _st="${MOCK_UNIT_STATE:-active}"
    printf '%s\n' "$_st"
    [[ "$_st" == "active" ]] && exit 0 || exit 3
    ;;
  show)      printf '%s\n' "${MOCK_NRESTARTS:-0}" ;;
  *)         echo "SHIM_REFUSED(systemctl): unexpected verb $1" >> "$SBX_ROOT/shim-refusals.log"; exit 64 ;;
esac
SH

cat > "$SBX/bin/ss" <<'SH'
#!/usr/bin/env bash
if [[ "$*" != *"sport = :9443"* ]]; then
  echo "SHIM_REFUSED(ss): unexpected args: $*" >> "$SBX_ROOT/shim-refusals.log"
  exit 64
fi
if [[ "${MOCK_LISTENER:-1}" == "1" ]]; then
  printf 'LISTEN 0 128 %s 0.0.0.0:*\n' "${MOCK_BIND_ADDR:-10.0.1.12:9443}"
fi
SH

cat > "$SBX/bin/logger" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SBX_ROOT/logger.log"
SH

REAL_OPENSSL="$(command -v openssl)"
cat > "$SBX/bin/openssl" <<SH
#!/usr/bin/env bash
if [[ "\$1" == "s_client" ]]; then
  if [[ "\$*" != *"-connect 10.0.1.12:9443"* || "\$*" != *"-CAfile \$SBX_ROOT/etc/ca.pem"* || "\$*" != *"-verify_return_error"* || "\$*" != *"-verify_ip 10.0.1.12"* ]]; then
    echo "SHIM_REFUSED(openssl): missing required s_client verification args: \$*" >> "\$SBX_ROOT/shim-refusals.log"
    exit 64
  fi
  if [[ "\$*" == *"-tls1_3"* ]]; then
    [[ "\${MOCK_TLS13_OK:-1}" == "1" ]] || exit 1
    cat "\${MOCK_SERVED_CERT:-\$SBX_ROOT/src-cert.pem}"
    exit 0
  fi
  if [[ "\$*" == *"-tls1_2"* ]]; then
    [[ "\${MOCK_TLS12_ACCEPT:-0}" == "1" ]] && exit 0
    exit 1
  fi
  echo "SHIM_REFUSED(openssl): unexpected protocol args: \$*" >> "\$SBX_ROOT/shim-refusals.log"
  exit 64
fi
exec "$REAL_OPENSSL" "\$@"
SH
chmod +x "$SBX/bin/"*

_run_wtls() {
  local _env_f="${WEBHOOK_TLS_ENV_FILE:-$SBX/etc/doppler.env}"
  if [[ "${1:-}" != "fetch" ]]; then
    _env_f="${WEBHOOK_TLS_ENV_FILE:-$SBX/nonexistent-must-not-read}"
  fi
  PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" \
    WEBHOOK_TLS_RUN_DIR="$SBX/run" WEBHOOK_TLS_ENV_FILE="$_env_f" \
    WEBHOOK_TLS_CONF_FILE="${WEBHOOK_TLS_CONF_FILE:-$SBX/etc/webhook-tls.conf}" \
    WEBHOOK_TLS_CA_FILE="${WEBHOOK_TLS_CA_FILE:-$SBX/etc/ca.pem}" \
    WEBHOOK_TLS_OWNER="$_MY_USER" WEBHOOK_TLS_GROUP="$_MY_GROUP" \
    bash "$SCRIPT" "$@"
}

# T3a: Happy fetch + sed-not-source proof + tmpfs DOPPLER_CONFIG_DIR + 0640/0644 + fetch.rc=0
cases=$((cases + 1))
if _run_wtls fetch \
   && [[ ! -e "$SBX/pwned" ]] \
   && [[ "$(cat "$SBX/run/fetch.rc")" == "0" ]] \
   && [[ "$(stat -c %a "$SBX/run/key.pem")" == "640" ]] \
   && [[ "$(stat -c %a "$SBX/run/cert.pem")" == "644" ]] \
   && [[ "$(cat "$SBX/doppler_config_dir.seen")" == "$SBX/run/"* ]]; then
  pass
else fail "T3a: happy fetch failed or violated tmpfs/perms/sed-not-source contract"; fi

# T3b: Transient Doppler failure falls back to valid tmpfs pair (exits 0, writes fetch.rc=93)
cases=$((cases + 1))
if MOCK_DOPPLER_FAIL=1 _run_wtls fetch && [[ "$(cat "$SBX/run/fetch.rc")" == "93" ]]; then
  pass
else fail "T3b: fetch fallback on transient Doppler failure did not preserve valid pair"; fi

# Restore fetch.rc=0 via happy fetch
_run_wtls fetch >/dev/null

# T3c: Pubkey mismatch on empty tmpfs -> die 95 (exits 1, writes fetch.rc=95)
cases=$((cases + 1))
rm -f "$SBX/run/key.pem" "$SBX/run/cert.pem" "$SBX/run/fetch.rc"
_mm_rc=0
MOCK_MISMATCH_CERT=1 _run_wtls fetch || _mm_rc=$?
if [[ "$_mm_rc" -ne 0 && "$(cat "$SBX/run/fetch.rc" 2>/dev/null || true)" == "95" ]]; then
  pass
else fail "T3c: fetch pubkey mismatch expected non-zero + fetch.rc=95 (rc=$_mm_rc)"; fi

# T3d: Doppler failure with no valid fallback -> exits non-zero
cases=$((cases + 1))
_nf_rc=0
MOCK_DOPPLER_FAIL=1 _run_wtls fetch || _nf_rc=$?
if [[ "$_nf_rc" -ne 0 ]]; then pass
else fail "T3d: fetch without valid fallback must exit non-zero"; fi

# Re-populate healthy tmpfs pair for health tests
_run_wtls fetch >/dev/null

# T3e: Healthy probe emits SOLEUR_WEBHOOK_TLS_HEALTH and ZERO SOLEUR_WEBHOOK_TLS_REFUSED
cases=$((cases + 1))
: > "$SBX/logger.log"
_h_rc=0
_run_wtls || _h_rc=$?
if [[ "$_h_rc" -eq 0 ]] && grep -q 'SOLEUR_WEBHOOK_TLS_HEALTH.*tls13_ok=1 tls12_refused=1' "$SBX/logger.log" \
   && ! grep -q 'SOLEUR_WEBHOOK_TLS_REFUSED' "$SBX/logger.log"; then
  pass
else fail "T3e: healthy probe output mismatch (rc=$_h_rc): $(cat "$SBX/logger.log")"; fi

# T3f1: Isolated unit inactive (listener still up) -> listener_down (exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
_rc=0; MOCK_UNIT_STATE=inactive _run_wtls || _rc=$?
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=listener_down ' "$SBX/logger.log"; then
  pass
else fail "T3f1: isolated unit inactive mismatch (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3f2: Listener down + missing tmpfs cert -> listener_down,cert_missing (NO cert_expiring on nd=-1; exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
mv "$SBX/run/cert.pem" "$SBX/run/cert.pem.bak"
_rc=0; MOCK_UNIT_STATE=inactive MOCK_LISTENER=0 _run_wtls || _rc=$?
mv "$SBX/run/cert.pem.bak" "$SBX/run/cert.pem"
if [[ "$_rc" -eq 0 ]] \
   && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=listener_down,cert_missing' "$SBX/logger.log" \
   && grep -q 'notafter_days=-1' "$SBX/logger.log" \
   && ! grep -q 'cert_expiring' "$SBX/logger.log"; then
  pass
else fail "T3f2: missing cert / unit down refusal mismatch (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3g: Wildcard bind 0.0.0.0:9443 -> listener_down (exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
_rc=0; MOCK_BIND_ADDR="0.0.0.0:9443" _run_wtls || _rc=$?
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=listener_down' "$SBX/logger.log"; then
  pass
else fail "T3g: wildcard bind 0.0.0.0:9443 did not trigger listener_down (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3h: TLS 1.3 handshake fail on live listener -> reason=tls13_fail (exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
_rc=0; MOCK_TLS13_OK=0 _run_wtls || _rc=$?
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=tls13_fail' "$SBX/logger.log"; then
  pass
else fail "T3h: tls13_fail did not trigger refusal (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3i: TLS 1.2 accepted -> reason=tls12_accepted (exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
_rc=0; MOCK_TLS12_ACCEPT=1 _run_wtls || _rc=$?
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=tls12_accepted' "$SBX/logger.log"; then
  pass
else fail "T3i: tls12_accepted did not trigger refusal (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3j: Served cert SHA-256 mismatch -> reason=cert_mismatch (exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
_rc=0; MOCK_SERVED_CERT="$SBX/alt-cert.pem" _run_wtls || _rc=$?
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=cert_mismatch' "$SBX/logger.log"; then
  pass
else fail "T3j: cert_mismatch did not trigger refusal (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3k: Cert expiring (<90 days, 30d synthesized cert) -> reason=cert_expiring (exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
cp "$SBX/exp-cert.pem" "$SBX/run/cert.pem"
_rc=0; MOCK_SERVED_CERT="$SBX/exp-cert.pem" _run_wtls || _rc=$?
cp "$SBX/src-cert.pem" "$SBX/run/cert.pem"
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=cert_expiring' "$SBX/logger.log"; then
  pass
else fail "T3k: <90d cert did not trigger cert_expiring (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3l: Non-zero fetch.rc with live listener -> reason=fetch_failed (exits 0)
cases=$((cases + 1))
: > "$SBX/logger.log"
printf '93\n' > "$SBX/run/fetch.rc"
_rc=0; _run_wtls || _rc=$?
printf '0\n' > "$SBX/run/fetch.rc"
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=fetch_failed' "$SBX/logger.log"; then
  pass
else fail "T3l: fetch_rc=93 did not trigger fetch_failed (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3l2: Missing bind_ip in conf -> reason=bind_ip_missing (exits 0) (SE-04)
cases=$((cases + 1))
: > "$SBX/logger.log"
printf '[webhook]\nconnect = 127.0.0.1:9000\n' > "$SBX/etc/no-bind.conf"
_rc=0; WEBHOOK_TLS_CONF_FILE="$SBX/etc/no-bind.conf" _run_wtls || _rc=$?
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*bind_ip_missing' "$SBX/logger.log"; then
  pass
else fail "T3l2: missing accept bind_ip did not trigger bind_ip_missing (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3l3: Missing pinned CA file -> reason=ca_missing (exits 0) (SE-04)
cases=$((cases + 1))
: > "$SBX/logger.log"
_rc=0; WEBHOOK_TLS_CA_FILE="$SBX/etc/no-such-ca.pem" _run_wtls || _rc=$?
if [[ "$_rc" -eq 0 ]] && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*ca_missing' "$SBX/logger.log"; then
  pass
else fail "T3l3: missing CA file did not trigger ca_missing (rc=$_rc): $(cat "$SBX/logger.log")"; fi

# T3m: #7797 xtrace refusal exits 78 before invoking doppler
cases=$((cases + 1))
rm -f "$SBX/doppler.invoked"
_xt_rc=0
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" WEBHOOK_TLS_RUN_DIR="$SBX/run" \
  WEBHOOK_TLS_ENV_FILE="$SBX/etc/doppler.env" bash -x "$SCRIPT" fetch >/dev/null 2>&1 || _xt_rc=$?
if [[ "$_xt_rc" -eq 78 && ! -f "$SBX/doppler.invoked" ]]; then pass
else fail "T3m: bash -x expected exit 78 without doppler invocation (rc=$_xt_rc)"; fi

# T3n (Guard 3, #13782 PR 2 D3): soleur-host-bootstrap.sh STAGE=webhook_tls_ca is FAIL-CLOSED on every branch, keeps the
# hardened PEM gates, and ends with the positive post-condition ([ -s ] + checkend) AFTER the install. The checker runs on
# the real file (must pass) and on synthesized mutants of it (each must red), so a weakened checker cannot stay green.
cat >"$TMP/g3.py" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r'STAGE=webhook_tls_ca;(.*?)(?=\n# Bounded private-NIC wait)', s, re.S)
assert m, "STAGE=webhook_tls_ca block not found"
blk = "\n".join(l for l in m.group(1).splitlines() if not l.lstrip().startswith("#") and l.strip())
assert 'install -D -m 0644 -o root -g root "$WTLS_CA_NORM" /etc/soleur/webhook-tls-ca.pem' in blk, "block empty or lost its install -D (precondition)"
for banned in ('WTLS_ABSENT', 'fail-open', 'Could not find requested secret', '_sentry_emit'):
    assert banned not in blk, f"fail-open remnant present: {banned!r}"
assert not re.search(r'^\s*elif\b', blk, re.M), "an elif branch is back (every non-success branch must exit 1)"
assert re.search(r'\nelse\n\s*exit 1\nfi', blk), "the fetch-failed else branch must be exactly exit 1"
cases = re.findall(r'case "\$(\w+)" in', blk)
assert cases == ['WTLS_CA_TEXT'], f"only the CA:TRUE case may exist (no error-class arm can swallow a failure), got {cases!r}"
inst = blk.index('install -D -m 0644 -o root -g root "$WTLS_CA_NORM" /etc/soleur/webhook-tls-ca.pem')
for post in ('[ -s /etc/soleur/webhook-tls-ca.pem ]', 'openssl x509 -in /etc/soleur/webhook-tls-ca.pem -noout -checkend 86400 >/dev/null'):
    assert post in blk, f"missing post-condition {post!r}"
    assert blk.index(post) > inst, f"post-condition {post!r} must follow the install -D"
assert blk.index('[ ! -L /etc/soleur ]') < blk.index('install -d -o root -g root -m 0755 /etc/soleur'), "symlink check must precede install -d"
assert 'WTLS_B64=""' in blk.split('break', 1)[1], "WTLS_B64 must be cleared on failed fetch (DIG-03)"
assert 'timeout -k 5 15' in blk, "missing -k 5 on timeout"
assert "tr -d '\\r'" in blk, "missing CR stripping before PEM count (DIG-02)"
assert '[ "$WTLS_CA_BYTES" -gt 0 ] && [ "$WTLS_CA_BYTES" -le 16384 ]' in blk, "missing PEM size bound"
for n in ("-- '-----BEGIN '", "-- '-----END '", "'BEGIN CERTIFICATE'", "'END CERTIFICATE'"):
    assert f'[ "$(grep -c {n} "$WTLS_CA_TMP")" -eq 1 ]' in blk, f"missing count == 1 for {n}"
assert 'openssl x509 -in "$WTLS_CA_TMP" -out "$WTLS_CA_NORM"' in blk, "must canonicalize installed PEM via openssl x509 -out (VER-02)"
assert "grep -q 'PRIVATE KEY'" in blk and "-checkend 86400" in blk, "missing PRIVATE KEY / checkend PEM gate"
ca_case = re.search(r'case "\$WTLS_CA_TEXT" in\n(.*?)\n\s*esac', blk, re.S)
assert ca_case and "*'CA:TRUE'*|*'Certificate Sign'*)" in ca_case.group(1) and "exit 1" in ca_case.group(1), "CA:TRUE / Certificate Sign gate must rm & exit 1"
PY
_g3() { python3 "$TMP/g3.py" "$1" >/dev/null 2>&1; }
# _g3mut <name> <python edit of s> -> $TMP/g3-<name>.sh, the mutant must differ from the real file.
_g3mut() {
  python3 - "$BOOT" "$TMP/g3-$1.sh" "$2" <<'PY'
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old, "mutation did not land"
open(sys.argv[2], "w").write(s)
PY
}
cases=$((cases + 1))
if _g3 "$BOOT"; then pass
else fail "T3n: soleur-host-bootstrap.sh STAGE=webhook_tls_ca fail-closed/post-condition/PEM-gate check failed: $(python3 "$TMP/g3.py" "$BOOT" 2>&1 | tail -1)"; fi
_G3_POST='[ -s /etc/soleur/webhook-tls-ca.pem ]'
declare -a _G3M=(
  'm1|an elif branch that only emits (no exit 1)|s = s.replace("\nelse\n  exit 1\nfi\n", "\nelif [ -z \"$WTLS_B64\" ]; then\n  _sentry_emit x\nelse\n  exit 1\nfi\n", 1)'
  'm2a|the [ -s ] post-condition deleted|s = s.replace("\n'"$_G3_POST"'\n", "\n", 1)'
  'm2b|the [ -s ] post-condition moved before the install -D|s = s.replace("\n'"$_G3_POST"'\n", "\n", 1).replace("  install -D -m 0644 -o root -g root \"$WTLS_CA_NORM\"", "  '"$_G3_POST"'\n  install -D -m 0644 -o root -g root \"$WTLS_CA_NORM\"", 1)'
  'm3|else exit 1 replaced by else :|s = s.replace("\nelse\n  exit 1\nfi\n", "\nelse\n  :\nfi\n", 1)'
  'm4|the stage renamed (block not found)|s = s.replace("STAGE=webhook_tls_ca;", "STAGE=webhook_tls_cafile;", 1)'
  'm5|a case arm that swallows an error class|s = s.replace("  if [ \"$_wtls_try\" -lt 3 ]; then sleep 3; fi\n", "  case \"$WTLS_B64\" in\n    *) WTLS_B64=\"\" ;;\n  esac\n  if [ \"$_wtls_try\" -lt 3 ]; then sleep 3; fi\n", 1)'
  'm6|the WTLS_ABSENT latch re-introduced|s = s.replace("WTLS_B64=\"\"\n: \"${HOME", "WTLS_B64=\"\"\nWTLS_ABSENT=0\n: \"${HOME", 1)'
  'mh2|the block emptied (the suite precondition must red, not pass vacuously)|import re; s = re.sub(r"(STAGE=webhook_tls_ca;)(.*?)(?=\n# Bounded private-NIC wait)", r"\1 FAILED_FILE=x\n", s, count=1, flags=re.S)'
)
for _m in "${_G3M[@]}"; do
  IFS='|' read -r _mn _md _me <<<"$_m"
  cases=$((cases + 1))
  if _g3mut "$_mn" "$_me" 2>/dev/null && ! _g3 "$TMP/g3-$_mn.sh"; then pass
  else fail "T3n mutation $_mn ($_md) did not land or was not caught"; fi
done
# Must-PASS non-canonical: extra comments/blank lines inside the block and a retry count 3 -> 4.
cases=$((cases + 1))
if _g3mut h1 's = s.replace("while [ \"$_wtls_try\" -lt 3 ]; do", "# a reviewer note\n\nwhile [ \"$_wtls_try\" -lt 4 ]; do", 1)' 2>/dev/null && _g3 "$TMP/g3-h1.sh"; then pass
else fail "T3n H1: a comment, a blank line and retry count 4 must still pass the Guard 3 checker"; fi

# Guard 2 (#13782 PR 2 D5): webhook_tls_probe_silent, the ADR-218 inverted missing-host scalar over web-1's anchored
# SOLEUR_WEBHOOK_TLS_HEALTH rows. g2.py parses betterstack-logs-alerts.tf comment-stripped, quantifies EVERY logtail
# block whose name starts with webhook_tls_probe_silent, resolves the SQL through its local, evaluates its WHERE conjuncts
# on synthesized rows (a refusal-only window, a web-2-only window, a dark window), and checks the Leg-1 -target lines.
ALERTS="$DIR/betterstack-logs-alerts.tf"
APPLYWF="$DIR/../../../.github/workflows/apply-web-platform-infra.yml"
cat >"$TMP/g2.py" <<'PY'
import re, sys
tf = open(sys.argv[1]).read(); wf = open(sys.argv[2]).read()
heredocs = {}
def strip(src):
    out = []
    for l in src.split('\n'):
        out.append(re.sub(r'^\s*#.*$', '', l))
    return '\n'.join(out)
for m in re.finditer(r'^\s*([a-z0-9_]+)\s*=\s*<<-?SQL\n(.*?)\n\s*SQL\s*$', tf, re.S | re.M):
    heredocs[m.group(1)] = m.group(2)
src = strip(tf)
def blocks(kind):
    res = {}
    for m in re.finditer(r'^resource "%s" "(webhook_tls_probe_silent[a-z0-9_]*)" \{' % kind, src, re.M):
        i = m.end(); d = 1
        while d and i < len(src):
            d += {'{': 1, '}': -1}.get(src[i], 0); i += 1
        res[m.group(1)] = src[m.end():i - 1]
    return res
ex = blocks('logtail_exploration'); al = blocks('logtail_exploration_alert')
assert 'webhook_tls_probe_silent' in ex and 'webhook_tls_probe_silent' in al, f"floor: expected the exploration and the alert named webhook_tls_probe_silent (found {sorted(ex)} / {sorted(al)})"
def attr(body, k):
    m = re.search(r'^\s*%s\s*=\s*(.+?)\s*$' % k, body, re.M); return m.group(1) if m else None
H = "SOLEUR_WEBHOOK_TLS_HEALTH "
rows_health = [{'SYSLOG_IDENTIFIER': 'webhook-tls-health', 'host_name': 'soleur-web-platform', 'message': H + 'unit=active tls13_ok=1'}]
rows_refused = [{'SYSLOG_IDENTIFIER': 'webhook-tls-health', 'host_name': 'soleur-web-platform', 'message': 'SOLEUR_WEBHOOK_TLS_REFUSED reason=tls13_fail'}]
rows_web2 = [{'SYSLOG_IDENTIFIER': 'webhook-tls-health', 'host_name': 'soleur-web-2', 'message': H + 'unit=active'}]
rows_doppler = [{'SYSLOG_IDENTIFIER': 'doppler', 'host_name': 'soleur-web-platform', 'message': 'quoting ' + H}]
for name, body in ex.items():
    q = attr(body, 'sql_query') or ''
    lm = re.search(r'local\.([a-z0-9_]+)', q)
    assert lm and 'replace(trimspace(' in q, f"{name}: sql_query must be replace(trimspace(local.<sql>), ...)"
    sql = heredocs.get(lm.group(1), '')
    assert sql.strip(), f"{name}: SQL non-empty (extractor precondition)"
    flat = re.sub(r'\s+', ' ', sql)
    nows = re.sub(r'\s+', '', sql)
    assert "greatest(toInt64(1)-toInt64(count(DISTINCTJSONExtractString(raw,'host_name'))),0)ASvalue" in nows, f"{name}: scalar must be greatest(toInt64(1) - toInt64(count(DISTINCT host_name)), 0) AS value"
    assert 'FROM {{source}}' in flat and 'dt BETWEEN {{start_time}} AND {{end_time}}' in flat, f"{name}: source/window clause"
    where = flat.split('WHERE', 1)[1]
    conj = [c.strip() for c in re.split(r'\bAND\b', where.replace('BETWEEN {{start_time}} AND {{end_time}}', 'BETWEEN_WINDOW'))]
    preds = []
    for c in conj:
        if c.startswith('dt BETWEEN_WINDOW'):
            continue
        m1 = re.fullmatch(r"JSONExtractString\(\s*raw\s*,\s*'(\w+)'\s*\)\s*=\s*'([^']*)'", c)
        m2 = re.fullmatch(r"startsWith\(\s*JSONExtractString\(\s*raw\s*,\s*'(\w+)'\s*\)\s*,\s*'([^']*)'\s*\)", c)
        if m1: preds.append(lambda r, k=m1.group(1), v=m1.group(2): r.get(k) == v)
        elif m2: preds.append(lambda r, k=m2.group(1), v=m2.group(2): str(r.get(k, '')).startswith(v))
        else: raise AssertionError(f"{name}: unrecognized WHERE conjunct {c!r}")
    def value(rows):
        hosts = {r['host_name'] for r in rows if all(p(r) for p in preds)}
        return max(1 - len(hosts), 0)
    assert value(rows_health) == 0, f"{name}: a healthy window must read 0"
    assert value(rows_refused) == 1, f"{name}: a refusal-only window must read 1 (the startsWith anchor)"
    assert value(rows_web2) == 1, f"{name}: a web-2-only window must read 1 (the host_name pin)"
    assert value(rows_doppler + rows_refused) == 1, f"{name}: doppler rows quoting the marker must not count (SYSLOG_IDENTIFIER field-isolated)"
    assert value([]) == 1, f"{name}: a dark window must read 1"
    assert value(rows_health + rows_health) == 0, f"{name}: repeated rows from one host stay 0 (no unsigned wrap)"
for name, body in al.items():
    want = {'operator': '"higher_than"', 'value': '0', 'query_period': '900', 'check_period': '300', 'on_missing_data': '"treat_as_zero"', 'alert_type': '"threshold"', 'paused': 'false'}
    for k, v in want.items():
        assert attr(body, k) == v, f"{name}: {k} must be {v}, got {attr(body, k)}"
    assert attr(body, 'exploration_id') == f'logtail_exploration.{name}.id', f"{name}: exploration_id must reference its own exploration"
    assert re.search(r'escalation_target\s*\{[^}]*betterstack_paid_tier', body, re.S), f"{name}: paid-tier escalation_target shape"
    assert attr(body, 'incident_cause') and re.search(r'metadata\s*=\s*\{[^}]*runbook', body, re.S), f"{name}: incident_cause + metadata.runbook"
for kind in ('logtail_exploration', 'logtail_exploration_alert'):
    for name in (ex if kind == 'logtail_exploration' else al):
        assert re.search(r'^\s*-target=%s\.%s(\s|\\|$)' % (kind, name), wf, re.M), f"missing Leg-1 -target={kind}.{name}"
PY
_g2() { python3 "$TMP/g2.py" "$1" "${2:-$APPLYWF}" >/dev/null 2>&1; }
_g2mut() { # <name> <file: tf|wf> <python edit of s>
  local srcf="$ALERTS"; [[ "$2" == wf ]] && srcf="$APPLYWF"
  python3 - "$srcf" "$TMP/g2-$1.$2" "$3" <<'PY'
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old, "mutation did not land"
open(sys.argv[2], "w").write(s)
PY
}
cases=$((cases + 1))
if _g2 "$ALERTS"; then pass
else fail "T4a (Guard 2): webhook_tls_probe_silent shape check failed: $(python3 "$TMP/g2.py" "$ALERTS" "$APPLYWF" 2>&1 | tail -1)"; fi
_ALB='resource "logtail_exploration_alert" "webhook_tls_probe_silent" {'
declare -a _G2M=(
  'm1a|tf|operator lower_than|i = s.index('"'$_ALB'"'); s = s[:i] + s[i:].replace("operator            = \"higher_than\"", "operator            = \"lower_than\"", 1)'
  'm1b|tf|on_missing_data trigger|i = s.index('"'$_ALB'"'); s = s[:i] + s[i:].replace("on_missing_data     = \"treat_as_zero\"", "on_missing_data     = \"trigger\"", 1)'
  'm2a|tf|host_name conjunct dropped|s = s.replace("      AND JSONExtractString(raw, '"'"'host_name'"'"') = '"'"'soleur-web-platform'"'"'\n      AND startsWith(JSONExtractString(raw, '"'"'message'"'"'), '"'"'SOLEUR_WEBHOOK_TLS_HEALTH '"'"')", "      AND startsWith(JSONExtractString(raw, '"'"'message'"'"'), '"'"'SOLEUR_WEBHOOK_TLS_HEALTH '"'"')", 1)'
  'm2b|tf|startsWith anchor dropped|s = s.replace("\n      AND startsWith(JSONExtractString(raw, '"'"'message'"'"'), '"'"'SOLEUR_WEBHOOK_TLS_HEALTH '"'"')", "", 1)'
  'm3a|tf|greatest(..., 0) floor removed|s = s.replace("greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, '"'"'host_name'"'"'))), 0) AS value\n    FROM {{source}}\n    WHERE dt BETWEEN {{start_time}} AND {{end_time}}\n      AND JSONExtractString(raw, '"'"'SYSLOG_IDENTIFIER'"'"') = '"'"'webhook-tls-health'"'"'", "1 - count(DISTINCT JSONExtractString(raw, '"'"'host_name'"'"')) AS value\n    FROM {{source}}\n    WHERE dt BETWEEN {{start_time}} AND {{end_time}}\n      AND JSONExtractString(raw, '"'"'SYSLOG_IDENTIFIER'"'"') = '"'"'webhook-tls-health'"'"'", 1)'
  'm3b|tf|toInt64 casts removed|s = s.replace("greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, '"'"'host_name'"'"'))), 0) AS value\n    FROM {{source}}\n    WHERE dt BETWEEN {{start_time}} AND {{end_time}}\n      AND JSONExtractString(raw, '"'"'SYSLOG_IDENTIFIER'"'"') = '"'"'webhook-tls-health'"'"'", "greatest(1 - count(DISTINCT JSONExtractString(raw, '"'"'host_name'"'"')), 0) AS value\n    FROM {{source}}\n    WHERE dt BETWEEN {{start_time}} AND {{end_time}}\n      AND JSONExtractString(raw, '"'"'SYSLOG_IDENTIFIER'"'"') = '"'"'webhook-tls-health'"'"'", 1)'
  'm4|wf|the alert -target line deleted|import re; s = re.sub(r"\n[ \t]*-target=logtail_exploration_alert\.webhook_tls_probe_silent[^\n]*", "", s, count=1)'
  'm5|tf|zero blocks (both renamed)|s = s.replace("\"logtail_exploration\" \"webhook_tls_probe_silent\"", "\"logtail_exploration\" \"webhook_tls_probe_quiet\"", 1).replace("\"logtail_exploration_alert\" \"webhook_tls_probe_silent\"", "\"logtail_exploration_alert\" \"webhook_tls_probe_quiet\"", 1)'
  'mh2|tf|the SQL local emptied (suite precondition)|import re; s = re.sub(r"(webhook_tls_probe_silent_sql = <<-SQL\n).*?(\n\s*SQL\n)", r"\1\2", s, count=1, flags=re.S)'
)
for _m in "${_G2M[@]}"; do
  IFS='|' read -r _mn _mf _md _me <<<"$_m"
  cases=$((cases + 1))
  if [[ "$_mf" == wf ]]; then _mok() { _g2 "$ALERTS" "$TMP/g2-$_mn.wf"; }; else _mok() { _g2 "$TMP/g2-$_mn.tf"; }; fi
  if _g2mut "$_mn" "$_mf" "$_me" 2>/dev/null && ! _mok; then pass
  else fail "T4 Guard 2 mutation $_mn ($_md) did not land or was not caught"; fi
done
# Row 6, second member: a compliant duplicate alert plus its target lines, while the FIRST alert is mutated per m1a.
cases=$((cases + 1))
if _g2mut m6 tf 'i = s.index('"'$_ALB'"'); j = s.index("\n}\n", i) + 3; blk = s[i:j]; dup = blk.replace("\"webhook_tls_probe_silent\"", "\"webhook_tls_probe_silent_dup\"", 1).replace("logtail_exploration.webhook_tls_probe_silent.id", "logtail_exploration.webhook_tls_probe_silent_dup.id", 1); s = s[:i] + blk.replace("operator            = \"higher_than\"", "operator            = \"lower_than\"", 1) + dup + s[j:]' 2>/dev/null \
   && ! _g2 "$TMP/g2-m6.tf"; then pass
else fail "T4 Guard 2 row 6: a compliant duplicate must not mask a mutated first alert"; fi
# H1 must-PASS: the SQL reflowed onto one line with extra spaces, and the alert's attribute order shuffled.
cases=$((cases + 1))
if _g2mut h1 tf 'import re; m = re.search(r"(webhook_tls_probe_silent_sql = <<-SQL\n)(.*?)(\n\s*SQL\n)", s, re.S); s = s[:m.start(2)] + "    " + re.sub(r"\s+", "   ", m.group(2).strip()) + s[m.end(2):]; i = s.index('"'$_ALB'"'); s = s[:i] + s[i:].replace("  operator            = \"higher_than\"\n  value               = 0\n", "  value               = 0\n  operator            = \"higher_than\"\n", 1)' 2>/dev/null \
   && _g2 "$TMP/g2-h1.tf"; then pass
else fail "T4 Guard 2 H1: reflowed SQL and shuffled attributes must still pass"; fi

# T5 (#13782 PR 2 D4): the bastion connector render carries the trust anchor, b64, root:root 0644, never deferred, and
# ONLY inside the connector block (the off-render stays byte-identical); bastion.tf feeds it "" while off.
BCI="$DIR/bastion-cloud-init.yml"
BTF="$DIR/bastion.tf"
cat >"$TMP/g5.py" <<'PY'
import re, sys
s = open(sys.argv[1]).read(); tf = open(sys.argv[2]).read()
wf = s[s.index('write_files:'):s.index('\nruncmd:')]
on = [m.group(1) for m in re.finditer(r'%\{ if bastion_tunnel_connector ~\}\n(.*?)%\{ endif ~\}', wf, re.S)]
hits = [b for b in on if '- path: /etc/soleur/webhook-tls-ca.pem' in b]
assert len(hits) == 1, "the CA entry must sit in exactly one connector-ON write_files block"
assert wf.count('/etc/soleur/webhook-tls-ca.pem') == 1, "the CA path must appear once in write_files (never in an off block)"
e = hits[0].split('- path: /etc/soleur/webhook-tls-ca.pem', 1)[1]
e = e.split('\n  - path:', 1)[0]
for line in ('    encoding: b64', '    content: ${bastion_webhook_tls_ca_b64}', '    owner: root:root', "    permissions: '0644'"):
    assert line in e.split('\n'), f"CA entry lacks {line.strip()!r}"
assert 'defer:' not in e, "the CA must exist before runcmd's probe (no defer)"
assert re.search(r'^\s*bastion_webhook_tls_ca_b64\s*=\s*local\.bastion_tunnel_connector \? base64encode\(tls_self_signed_cert\.webhook_tls\.cert_pem\) : ""\s*$', tf, re.M), "bastion.tf must pass base64encode(cert_pem) only while the connector is on"
PY
cases=$((cases + 1))
if python3 "$TMP/g5.py" "$BCI" "$BTF" >/dev/null 2>&1; then pass
else fail "T5 (bastion CA): $(python3 "$TMP/g5.py" "$BCI" "$BTF" 2>&1 | tail -1)"; fi
cases=$((cases + 1))
if python3 - "$BCI" "$TMP/g5-out.yml" <<'PY' 2>/dev/null && ! python3 "$TMP/g5.py" "$TMP/g5-out.yml" "$BTF" >/dev/null 2>&1; then pass
import re, sys
s = open(sys.argv[1]).read(); old = s
m = re.search(r'  - path: /etc/soleur/webhook-tls-ca\.pem\n(?:    .*\n)+', s)
ent = m.group(0); s = s.replace(ent, '', 1)
s = s.replace('write_files:\n', 'write_files:\n' + ent, 1)
assert s != old
open(sys.argv[2], 'w').write(s)
PY
else fail "T5 mutation: the CA entry moved outside the connector block was not caught"; fi
cases=$((cases + 1))
if sed 's/^    encoding: b64$/    encoding: text/' "$BCI" >"$TMP/g5-enc.yml" && ! cmp -s "$BCI" "$TMP/g5-enc.yml" \
   && sed -E 's/(bastion_webhook_tls_ca_b64[[:space:]]*=[[:space:]]*)local\.bastion_tunnel_connector \? (.*) : ""/\1\2/' "$BTF" >"$TMP/g5-ungated.tf" && ! cmp -s "$BTF" "$TMP/g5-ungated.tf" \
   && ! python3 "$TMP/g5.py" "$TMP/g5-enc.yml" "$BTF" >/dev/null 2>&1 \
   && ! python3 "$TMP/g5.py" "$BCI" "$TMP/g5-ungated.tf" >/dev/null 2>&1; then pass
else fail "T5 mutation: a non-b64 CA entry or an ungated bastion_webhook_tls_ca_b64 (CA in the off render) was not caught"; fi

# T3o: Zero shim refusals across the entire sandbox battery (TD-R1)
cases=$((cases + 1))
if [[ ! -s "$SBX/shim-refusals.log" ]]; then pass
else fail "T3o: shim refusals recorded: $(cat "$SBX/shim-refusals.log")"; fi

# Anti-vacuity floor + conservation identity (AP-023). 59 measured on 2026-12-13 (#13782 PR 2: Guard 3's T3n + 8
# mutants + H1, Guard 2's T4a + 9 mutants + row 6 + H1, T5 + 2 mutants, replacing PR 1's T3n).
FLOOR=59
if [[ "$cases" -lt "$FLOOR" ]]; then
  printf '[FATAL] webhook-tls.test.sh anti-vacuity floor: only %d cases ran (floor %d)\n' "$cases" "$FLOOR" >&2
  exit 1
fi
if (( passes + fails != cases )); then
  printf '[FATAL] webhook-tls.test.sh conservation violated: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi

echo "webhook-tls: ${passes} passed, ${fails} failed (${cases} cases, floor ${FLOOR})"
[ "$fails" -eq 0 ]
