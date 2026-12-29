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
#       hcloud_server.web user_data admits ONLY doppler_service_token.webhook_tls_web.key (CTO R3;
#       tls_* and doppler_secret.webhook_tls_* banned), zero credentials on webhook_tls_ca_web2 and
#       webhook_tls_verify_web2_from_web1, and W2_CRED_RE-clean webhook_tls_install_web2.
#   T2: webhook-tls.conf.tmpl + systemd units + webhook.service + cloud-init.yml +
#       soleur-host-bootstrap.sh — single [webhook] section, syslog = yes, accept = ${bind_ip}:9443,
#       sslVersionMin = TLSv1.3, TLS 1.3 ciphersuites, TIMEOUTidle >= 150, no debug/sslVersionMax,
#       unit hardening + TimeoutStartSec=120, health timer AccuracySec=1s, no EnvironmentFile=/User=/ConditionPathExists=,
#       fresh-host fail-closed activation via /usr/local/bin/soleur-webhook-tls-activate (after webhook_bound + nonlocal-bind).
#   T3: soleur-webhook-tls.sh hermetic behavioral sandbox — flag-enforcing shims (exit 64 on
#       wrong flags, exit 3 on inactive systemctl is-active), nonexistent-env-file isolation for
#       health mode, sed-not-source proof, fetch happy/fallback/pubkey-mismatch/no-fallback,
#       ALL health refusal arms (listener_down, wildcard bind, bind_ip_missing, ca_missing,
#       cert_missing without cert_expiring, tls13_fail, tls12_accepted, cert_mismatch,
#       cert_expiring <90d, fetch_failed), #7797 xtrace refusal, and soleur-host-bootstrap.sh
#       STAGE=webhook_tls_ca fail-closed on every branch + hardened PEM gates (#13782 D3),
#       the webhook_tls_probe_silent alert (Guard 2, D5), the webhook_tls_peer_absent alert (Guard 2b, review round
#       Q1), both alerts' tag and marker read from soleur-webhook-tls.sh, and the bastion connector CA entry (T5, D4).
#   M1-M6: batched structural mutation matrix + non-canonical valid control + AP-023 conservation check.
#   G5: webhook-tls-peer-sessions (#13782 D12, PR 2a) - the health line's peer_sessions=<ip>:<n>[,...]|none|err
#       and self_sessions=<n>|err fields, graded over synthesized stunnel journal fixtures (self-only, rejected
#       peer, close-status variants, restart id reuse, one-way bytes, journal failure, interleaved peers,
#       reworded journal + parser self-check, non-canonical H1, blank-capture H2) plus code mutants that must red.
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
            if re.search(r'tls_private_key\.webhook_tls|doppler_service_token\.webhook_tls_web|doppler_secret\.webhook_tls_', loc_blk):
                errs.append(f"{sib_bn}: locals block must not alias webhook_tls private key, secret, or token")
            if sib_bn == "server.tf" and re.search(r'tls_self_signed_cert\.webhook_tls', loc_blk):
                errs.append(f"{sib_bn}: locals block must not alias tls_self_signed_cert.webhook_tls (web user_data coupling)")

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
        ("TimeoutStartSec", "90"),
    ):
        if svc_map.get(req_k) != req_v:
            errs.append(f"soleur-webhook-tls.service [Service] missing {req_k}={req_v}")
    svc_after = " ".join(v for k, v in svc_sec.get("Unit", []) if k == "After").split()
    for dep in ("network-online.target", "systemd-resolved.service"):
        if dep not in svc_after:
            errs.append(f"soleur-webhook-tls.service [Unit] After= missing {dep}")
    all_svc_keys = {k for pairs in svc_sec.values() for k, _ in pairs}
    # TimeoutSec= is shorthand for the start AND stop timeout, so it would override the pinned TimeoutStartSec=.
    for forbid in ("EnvironmentFile", "User", "ConditionPathExists", "TimeoutSec"):
        if forbid in all_svc_keys:
            errs.append(f"soleur-webhook-tls.service must NOT set {forbid}=")

    hsvc_sec = parse_ini(hsvc_path)
    hsvc_map = dict(hsvc_sec.get("Service", []))
    for req_k, req_v in (
        ("Type", "oneshot"),
        ("SyslogIdentifier", "webhook-tls-health"),
        ("TimeoutStartSec", "120"),
        ("NoNewPrivileges", "yes"),
        ("ProtectSystem", "strict"),
        ("ExecStart", "/usr/local/bin/soleur-webhook-tls"),
    ):
        if hsvc_map.get(req_k) != req_v:
            errs.append(f"soleur-webhook-tls-health.service [Service] missing {req_k}={req_v}")

    htmr_sec = parse_ini(htmr_path)
    htmr_map = dict(htmr_sec.get("Timer", []))
    for req_k, req_v in (("OnBootSec", "2min"), ("OnUnitActiveSec", "5min"), ("AccuracySec", "1s")):
        if htmr_map.get(req_k) != req_v:
            errs.append(f"soleur-webhook-tls-health.timer [Timer] missing {req_k}={req_v}")

    # server.tf user_data decoupling & web-2 zero-credential denylist (#14081 PR 1: CTO R2/R3/R9)
    srv = strip_hcl_comments(open(srv_path).read())
    web_srv = extract_block(srv, r'resource\s+"hcloud_server"\s+"web"\s*\{') or ""
    if not web_srv:
        errs.append("could not extract hcloud_server.web from server.tf")
    else:
        if re.search(r'tls_(?:private_key|self_signed_cert)\.webhook_tls|doppler_secret\.webhook_tls_|doppler_service_token\.webhook_tls_(?!web\.key\b)', web_srv):
            errs.append("hcloud_server.web user_data must not reference tls_*.webhook_tls, doppler_secret.webhook_tls_*, or non-web webhook_tls tokens")
        if not re.search(r'\bwebhook_tls_token\s*=\s*doppler_service_token\.webhook_tls_web\.key\b', web_srv):
            errs.append("hcloud_server.web user_data missing webhook_tls_token = doppler_service_token.webhook_tls_web.key")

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
        if "WEBHOOK_TLS_TOKEN=%s" not in w1_blk or "DOPPLER_TOKEN=%s" in w1_blk:
            errs.append("terraform_data.webhook_tls_install must write WEBHOOK_TLS_TOKEN= (not DOPPLER_TOKEN=)")

    w2i_blk = extract_block(srv, r'resource\s+"terraform_data"\s+"webhook_tls_install_web2"\s*\{') or ""
    if not w2i_blk:
        errs.append("missing terraform_data.webhook_tls_install_web2 in server.tf")
    else:
        if w2_blk and srv.index(w2i_blk) < srv.index(w2_blk):
            errs.append("terraform_data.webhook_tls_install_web2 must sit after webhook_tls_ca_web2 (M3b anchor)")
        for dep in (
            "terraform_data.journald_persistent_web2",
            "terraform_data.nonlocal_bind_sysctl_web2",
            "terraform_data.webhook_tls_ca_web2",
            "doppler_secret.webhook_tls_key",
            "doppler_secret.webhook_tls_cert",
        ):
            if dep not in w2i_blk:
                errs.append(f"terraform_data.webhook_tls_install_web2 missing depends_on {dep}")
        for banned_k in ("tls_private_key", "WEBHOOK_TLS_KEY"):
            if banned_k in w2i_blk:
                errs.append(f"terraform_data.webhook_tls_install_web2 must never embed {banned_k}")
        w2i_execs = [
            extract_block(w2i_blk[m_re.start():], r'\bprovisioner\s+"remote-exec"\s*\{') or ""
            for m_re in re.finditer(r'\bprovisioner\s+"remote-exec"\s*\{', w2i_blk)
        ]
        sec_execs = [eb for eb in w2i_execs if "WEBHOOK_TLS_TOKEN=%s" in eb or "doppler_service_token.webhook_tls_web.key" in eb]
        if len(sec_execs) != 1:
            errs.append(f"terraform_data.webhook_tls_install_web2 must have exactly one secret remote-exec block (found {len(sec_execs)})")
        else:
            sb = sec_execs[0]
            ordered = (
                'rm -f -- \\"$0\\"',
                "umask 0177",
                "install -m 0600 -o root -g root /dev/null /etc/default/webhook-tls-doppler",
                "WEBHOOK_TLS_TOKEN=%s",
            )
            pos = -1
            for tok in ordered:
                idx = sb.find(tok)
                if idx == -1 or idx < pos:
                    errs.append(f"terraform_data.webhook_tls_install_web2 secret remote-exec missing or out-of-order {tok}")
                    break
                pos = idx
        if re.search(r'doppler_token|DOPPLER_TOKEN|soleur-doppler-token|push-infra-config', w2i_blk):
            errs.append("terraform_data.webhook_tls_install_web2 must stay W2_CRED_RE clean")
        if "NEEDRESTART_MODE=l" not in w2i_blk or "NEEDRESTART_SUSPEND=1" not in w2i_blk:
            errs.append("terraform_data.webhook_tls_install_web2 missing NEEDRESTART suppression on apt-get")
        if "WEBHOOK_TLS_INSTALL_WEB2_OK" not in w2i_blk or "WEBHOOK_TLS_INSTALL_WEB2_NOT_READY" not in w2i_blk:
            errs.append("terraform_data.webhook_tls_install_web2 missing WEBHOOK_TLS_INSTALL_WEB2_OK/NOT_READY markers")
        if not re.search(r'^\s*reinstall_generation\s*=\s*"[0-9]+"\s*$', w2i_blk, re.M):
            errs.append('terraform_data.webhook_tls_install_web2 missing reinstall_generation = "<n>"')

    wv_blk = extract_block(srv, r'resource\s+"terraform_data"\s+"webhook_tls_verify_web2_from_web1"\s*\{') or ""
    if not wv_blk:
        errs.append("missing terraform_data.webhook_tls_verify_web2_from_web1 in server.tf")
    else:
        if w2_blk and srv.index(wv_blk) < srv.index(w2_blk):
            errs.append("terraform_data.webhook_tls_verify_web2_from_web1 must sit after webhook_tls_ca_web2 (M3b anchor)")
        for dep in ("terraform_data.webhook_tls_install", "terraform_data.webhook_tls_install_web2"):
            if dep not in wv_blk:
                errs.append(f"terraform_data.webhook_tls_verify_web2_from_web1 missing depends_on {dep}")
        for cred in ("doppler_service_token", "tls_private_key", "WEBHOOK_TLS_KEY", "doppler_secret.webhook_tls_", "webhook_tls_web"):
            if cred in wv_blk:
                errs.append(f"terraform_data.webhook_tls_verify_web2_from_web1 must never reference {cred}")
        if re.search(r'doppler_token|DOPPLER_TOKEN|soleur-doppler-token|push-infra-config', wv_blk):
            errs.append("terraform_data.webhook_tls_verify_web2_from_web1 must stay W2_CRED_RE clean")
        if re.search(r'\bprovisioner\s+"file"\b', wv_blk):
            errs.append("terraform_data.webhook_tls_verify_web2_from_web1 must be read-only (no file provisioner)")
        for tok in ("--tlsv1.3", "--cacert /etc/soleur/webhook-tls-ca.pem", "--tls-max 1.2", "-tls1_2", "WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK"):
            if tok not in wv_blk:
                errs.append(f"terraform_data.webhook_tls_verify_web2_from_web1 missing {tok}")

    # webhook.service decoupling + fresh-host fail-closed activation ordering (#14081 PR 1, CTO R3)
    wh_text = open(whsvc_path).read()
    if "soleur-webhook-tls" in wh_text:
        errs.append("webhook.service must not couple to soleur-webhook-tls")

    cinit_txt = "\n".join(l for l in open(cinit_path).read().splitlines() if not l.lstrip().startswith("#"))
    if re.search(r'systemctl\b[^\n]*(enable|start|restart)[^\n]*soleur-webhook-tls', cinit_txt):
        errs.append("cloud-init.yml must activate via /usr/local/bin/soleur-webhook-tls-activate, not inline systemctl")
    if "SOLEUR_PRIVATE_IP='${private_ip}'" not in cinit_txt:
        errs.append("cloud-init.yml missing SOLEUR_PRIVATE_IP='${private_ip}' passed to soleur-host-bootstrap.sh")
    m_inst = re.search(r'^[ \t]*-[ \t]+install -m 600 -o root -g root /dev/null /etc/default/webhook-tls-doppler[ \t]*$', cinit_txt, re.M)
    m_prnt = re.search(r"^[ \t]*-[ \t]+printf 'WEBHOOK_TLS_TOKEN=%s\\n' '\$\{webhook_tls_token\}' > /etc/default/webhook-tls-doppler[ \t]*$", cinit_txt, re.M)
    m_wb = re.search(r'soleur-wait-ready port 9000 webhook_bound \|\| exit 1', cinit_txt)
    m_nl = re.search(r'sysctl -p /etc/sysctl\.d/99-soleur-nonlocal-bind\.conf', cinit_txt)
    m_ac = re.search(r'^[ \t]*-[ \t]+/usr/local/bin/soleur-webhook-tls-activate \|\| exit 1[ \t]*$', cinit_txt, re.M)
    m_dr = re.search(r'\bdocker run\b', cinit_txt)
    if not m_inst or not m_prnt or m_inst.end() > m_prnt.start():
        errs.append("cloud-init.yml missing ordered 0600 install -> WEBHOOK_TLS_TOKEN= write for /etc/default/webhook-tls-doppler")
    if not m_ac:
        errs.append("cloud-init.yml missing fail-closed /usr/local/bin/soleur-webhook-tls-activate || exit 1")
    elif not m_wb or not m_nl or m_ac.start() < m_wb.end() or m_ac.start() < m_nl.end() or (m_prnt and m_ac.start() < m_prnt.end()):
        errs.append("cloud-init.yml must run soleur-webhook-tls-activate strictly after env write, webhook_bound, and 99-soleur-nonlocal-bind.conf")
    elif m_dr and m_ac.start() > m_dr.start():
        errs.append("cloud-init.yml must run soleur-webhook-tls-activate before terminal docker run")
    for m_coloc in re.finditer(r'%\{ if web_colocate_inngest ~\}.*?%\{ endif ~\}', cinit_txt, re.S):
        if m_ac and m_coloc.start() <= m_ac.start() <= m_coloc.end():
            errs.append("cloud-init.yml must not gate soleur-webhook-tls-activate inside web_colocate_inngest")

    boot_raw = open(boot_path).read()
    m_act_def = re.search(
        r"STAGE=webhook_tls_activate_helper; FAILED_FILE=soleur-webhook-tls-activate\ncat > /usr/local/bin/soleur-webhook-tls-activate <<'([A-Z0-9_]+)'\n(.*?)\n\1\nchmod 0755 /usr/local/bin/soleur-webhook-tls-activate\n",
        boot_raw,
        re.S,
    )
    if not m_act_def:
        errs.append("soleur-host-bootstrap.sh missing staged /usr/local/bin/soleur-webhook-tls-activate heredoc + chmod 0755")
    else:
        m_cfpq = re.search(r'^STAGE=cloudflared_pq;', boot_raw, re.M)
        if not m_cfpq or m_act_def.end() > m_cfpq.start():
            errs.append("soleur-host-bootstrap.sh must author soleur-webhook-tls-activate BEFORE STAGE=cloudflared_pq (PQ-2 slice)")
        m_ab = re.search(r'^STAGE=assert_baked\n(.*?)^STAGE=webhook_tls_ca;', boot_raw, re.S | re.M)
        if not m_ab:
            errs.append("soleur-host-bootstrap.sh missing STAGE=assert_baked block")
        else:
            ab_code = "\n".join(l for l in m_ab.group(1).splitlines() if not l.lstrip().startswith("#"))
            m_tx = re.search(r'^[ \t]*test -x /usr/local/bin/soleur-webhook-tls-activate[ \t]*$', ab_code, re.M)
            if not m_tx:
                errs.append("soleur-host-bootstrap.sh STAGE=assert_baked missing bare test -x /usr/local/bin/soleur-webhook-tls-activate")
            elif "FAILED_FILE=cloudflared-10-post-quantum.conf" in ab_code \
                 and m_tx.start() > ab_code.index("FAILED_FILE=cloudflared-10-post-quantum.conf"):
                errs.append("soleur-host-bootstrap.sh must assert soleur-webhook-tls-activate BEFORE cloudflared-10-post-quantum.conf")
        # Outside the activator heredoc, bootstrap itself must NOT enable/start soleur-webhook-tls
        boot_outside = boot_raw[:m_act_def.start()] + boot_raw[m_act_def.end():]
        boot_outside_code = "\n".join(l for l in boot_outside.splitlines() if not l.lstrip().startswith("#"))
        if re.search(r'systemctl\b[^\n]*(enable|start|restart)[^\n]*soleur-webhook-tls', boot_outside_code):
            errs.append("soleur-host-bootstrap.sh must not enable or start soleur-webhook-tls outside soleur-webhook-tls-activate")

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
            ("M3d: tls_private_key injected in user_data", "server.tf", 's = s.replace("webhook_tls_token = doppler_service_token.webhook_tls_web.key", "webhook_tls_token = doppler_service_token.webhook_tls_web.key\\n    leak_key = tls_private_key.webhook_tls.private_key_pem", 1)', 1, "must not reference tls_*.webhook_tls"),
            ("M3e: DOPPLER_TOKEN injected in webhook_tls_install_web2", "server.tf", 'i = s.index("resource \\"terraform_data\\" \\"webhook_tls_install_web2\\""); s = s[:i] + s[i:].replace("WEBHOOK_TLS_TOKEN=%s", "DOPPLER_TOKEN=%s", 1)', 1, "W2_CRED_RE clean"),
            ("M4a: is_ca_certificate = true", "webhook-tls.tf", 's = s.replace("is_ca_certificate = false", "is_ca_certificate = true")', 1, "is_ca_certificate = false"),
            ("M4b: early_renewal_hours added", "webhook-tls.tf", 's = s.replace("validity_period_hours = 87600", "validity_period_hours = 87600\\n  early_renewal_hours = 720")', 1, "early_renewal_hours"),
            ("M4c: drop prevent_destroy on project", "webhook-tls.tf", 's = s.replace("lifecycle {\\n    prevent_destroy = true", "lifecycle {\\n    prevent_destroy = false", 1)', 1, "prevent_destroy = true"),
            ("M4d: drop ignore_changes on cert", "webhook-tls.tf", 's = s.replace("ignore_changes = [ip_addresses]", "# removed")', 1, "ignore_changes = [ip_addresses]"),
            ("M4e: EnvironmentFile= added to service", "soleur-webhook-tls.service", 's = s + "\\nEnvironmentFile=/etc/default/webhook-tls-doppler\\n"', 1, "EnvironmentFile="),
            ("M4f: ConditionPathExists= added to service", "soleur-webhook-tls.service", 's = s + "\\nConditionPathExists=/etc/default/webhook-tls-doppler\\n"', 1, "ConditionPathExists="),
            ("M4k: After= drops systemd-resolved.service", "soleur-webhook-tls.service", 's = s.replace(" systemd-resolved.service", "", 1)', 1, "After= missing systemd-resolved.service"),
            ("M4l: TimeoutStartSec= lowered under the fetch bound", "soleur-webhook-tls.service", 's = s.replace("TimeoutStartSec=90", "TimeoutStartSec=60", 1)', 1, "missing TimeoutStartSec=90"),
            ("M4m: TimeoutSec= added after TimeoutStartSec=", "soleur-webhook-tls.service", 's = s.replace("TimeoutStartSec=90", "TimeoutStartSec=90\\nTimeoutSec=30", 1)', 1, "TimeoutSec"),
            ("M4g: activator moved above nonlocal-bind", "cloud-init.yml", 's = s.replace("  - sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf\\n  - /usr/local/bin/soleur-webhook-tls-activate || exit 1", "  - /usr/local/bin/soleur-webhook-tls-activate || exit 1\\n  - sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf", 1)', 1, "strictly after env write, webhook_bound, and 99-soleur-nonlocal-bind.conf"),
            ("M4h: activator || exit 1 dropped", "cloud-init.yml", 's = s.replace("/usr/local/bin/soleur-webhook-tls-activate || exit 1", "/usr/local/bin/soleur-webhook-tls-activate", 1)', 1, "fail-closed /usr/local/bin/soleur-webhook-tls-activate"),
            ("M4i: rm -f $0 dropped from webhook_tls_install_web2", "server.tf", 'i = s.index("resource \\"terraform_data\\" \\"webhook_tls_install_web2\\""); s = s[:i] + s[i:].replace("rm -f -- \\\\\\"$0\\\\\\"", "true", 1)', 1, "secret remote-exec missing or out-of-order"),
            ("M4j: second webhook_tls service token injected in user_data", "server.tf", 's = s.replace("webhook_tls_token = doppler_service_token.webhook_tls_web.key", "webhook_tls_token = doppler_service_token.webhook_tls_web.key\\n    extra_tok = doppler_service_token.webhook_tls_admin.key", 1)', 1, "non-web webhook_tls tokens"),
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

# Shared portable future-dated leaf synthesizer (+1d .. +31d, CA:FALSE, passing -checkend 86400; #14081 CTO R7)
_synth_future_leaf() { # <ca_dir> <key_pem> <subj> <out_pem> [san]
  local _cadir="$1" _key="$2" _subj="$3" _out="$4" _san="${5:-}"
  assert_fixture_dir "$_cadir"
  mkdir -p "$_cadir/newcerts" || return 1
  : > "$_cadir/index.txt"
  printf '1001\n' > "$_cadir/serial"
  cat > "$_cadir/ca.cnf" <<CACNF
[ca]
default_ca = CA_default
[CA_default]
dir = $_cadir
database = \$dir/index.txt
new_certs_dir = \$dir/newcerts
serial = \$dir/serial
default_md = sha256
policy = policy_any
x509_extensions = v3_leaf
[policy_any]
commonName = supplied
organizationName = optional
[v3_leaf]
basicConstraints = critical,CA:FALSE
CACNF
  if [[ -n "$_san" ]]; then
    printf 'subjectAltName = %s\n' "$_san" >> "$_cadir/ca.cnf"
  fi
  openssl req -new -key "$_key" -subj "$_subj" -out "$_cadir/future.csr" >/dev/null 2>&1 || return 1
  openssl ca -selfsign -batch -notext -rand_serial -config "$_cadir/ca.cnf" \
    -keyfile "$_key" -in "$_cadir/future.csr" -out "$_out" \
    -startdate "$(date -u -d '+1 day' +%Y%m%d%H%M%SZ)" \
    -enddate "$(date -u -d '+31 days' +%Y%m%d%H%M%SZ)" >/dev/null 2>&1 || return 1
}

cp "$SBX/src-cert.pem" "$SBX/etc/ca.pem"
# shellcheck disable=SC2016  # literal ${bind_ip} placeholder in template
sed 's|\${bind_ip}|10.0.1.12|g' "$CONF" > "$SBX/etc/webhook-tls.conf"
# Include an un-commented command-substitution decoy proving sed-not-source (#9639 F5) AND a wrong
# DOPPLER_TOKEN= line proving primary WEBHOOK_TLS_TOKEN= precedence over legacy DOPPLER_TOKEN= (#14081 CTO R2).
# shellcheck disable=SC2016  # intentional literal command substitution in fixture
printf 'DECOY=$(touch %s/pwned)\nDOPPLER_TOKEN=dp.st.test.wronglegacy999\nWEBHOOK_TLS_TOKEN=dp.st.test.synthesized000\n' "$SBX" > "$SBX/etc/doppler.env"
# shellcheck disable=SC2016  # intentional literal command substitution in legacy fallback fixture
printf 'DECOY=$(touch %s/pwned-legacy)\nDOPPLER_TOKEN=dp.st.test.synthesized000\n' "$SBX" > "$SBX/etc/doppler-legacy.env"
_synth_future_leaf "$SBX/ca" "$SBX/src-key.pem" "/CN=soleur-webhook-tls-future/O=Test" "$SBX/future-cert.pem" "IP:10.0.1.12"
_sbx_fut_nb="$(openssl x509 -in "$SBX/future-cert.pem" -noout -startdate 2>/dev/null || true)"
_sbx_fut_ep="$(LC_ALL=C date -u -d "${_sbx_fut_nb#notBefore=}" +%s 2>/dev/null || echo 0)"
if [[ ! -s "$SBX/future-cert.pem" ]] \
   || ! openssl x509 -in "$SBX/future-cert.pem" -noout -checkend 86400 >/dev/null 2>&1 \
   || [[ "$(openssl pkey -in "$SBX/src-key.pem" -pubout 2>/dev/null)" != "$(openssl x509 -in "$SBX/future-cert.pem" -noout -pubkey 2>/dev/null)" ]] \
   || ! [[ "$_sbx_fut_ep" =~ ^[0-9]+$ ]] || (( _sbx_fut_ep <= $(date -u +%s) + 300 )); then
  printf '[FATAL] webhook-tls.test.sh SBX: future-cert.pem synthesis precheck failed\n' >&2
  exit 1
fi
_MY_USER="$(id -un)"
_MY_GROUP="$(id -gn)"

# Flag-enforcing shims (TD-02 / TD-R1: refuse wrong flags/values with exit 64 and log to shim-refusals.log)
cat > "$SBX/bin/doppler" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$DOPPLER_CONFIG_DIR" > "$SBX_ROOT/doppler_config_dir.seen"
printf '%s\n' "$*" >> "$SBX_ROOT/doppler.invoked"
printf 'x\n' >> "$SBX_ROOT/doppler.calls"
_n="$(wc -l < "$SBX_ROOT/doppler.calls")"
# MOCK_DOPPLER_FAIL=1 fails every call. MOCK_DOPPLER_FAIL_CALLS=" 1 2 " fails those calls only (counted from the last
# reset of doppler.calls), after writing half a value to stdout as an interrupted download would.
if [[ "${MOCK_DOPPLER_FAIL:-0}" == "1" || "${MOCK_DOPPLER_FAIL_CALLS:-}" == *" $_n "* ]]; then
  printf 'PARTIAL\n'
  _v="MOCK_DOPPLER_STDERR_$_n" # MOCK_DOPPLER_STDERR_<n> overrides the text of call n
  printf '%s\n' "${!_v:-${MOCK_DOPPLER_STDERR:-}}" >&2
  exit "${MOCK_DOPPLER_FAIL_RC:-1}"
fi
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
    elif [[ "${MOCK_FUTURE_CERT:-0}" == "1" ]]; then cat "$SBX_ROOT/future-cert.pem"
    else cat "$SBX_ROOT/src-cert.pem"; fi ;;
  *) echo "SHIM_REFUSED(doppler): unexpected secret $3" >> "$SBX_ROOT/shim-refusals.log"; exit 64 ;;
esac
SH

# The fetch retry bound (#14797): sleep is recorded and never slept; timeout is recorded for doppler and
# logger calls, then real.
cat > "$SBX/bin/sleep" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$SBX_ROOT/sleep.log"
SH
REAL_TIMEOUT="$(command -v timeout)"
cat > "$SBX/bin/timeout" <<SH
#!/usr/bin/env bash
# Doppler calls must be "timeout -k <kill> <limit> doppler ...": record kill + limit, the most one attempt can take.
# The CLI's own --timeout must end first, or it is killed before it prints its error.
[[ "\$2" == "logger" ]] && printf '%s\n' "\$1" >> "\$SBX_ROOT/timeout.log"
if [[ "\$*" == *" doppler "* ]]; then
  if [[ "\$1" == "-k" && "\$2" =~ ^[0-9]+\$ && "\$3" =~ ^[0-9]+\$ && "\$4" == "doppler" ]] \
     && [[ "\$*" =~ \ --timeout\ ([0-9]+)s\$ ]] && (( \${BASH_REMATCH[1]} < \$3 )); then
    printf '%s\n' "\$((\$2 + \$3))" >> "\$SBX_ROOT/timeout.log"
  else
    echo "SHIM_REFUSED(timeout): doppler call without -k <n> <n>, or a CLI --timeout not under the limit: \$*" >> "\$SBX_ROOT/shim-refusals.log"
    exit 64
  fi
fi
exec "$REAL_TIMEOUT" "\$@"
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

# Guard 5 awk-failure row: MOCK_AWK_FAIL=1 fails only the session parser (the `-v self_ip=` call); every other
# awk use passes through to the real binary.
REAL_AWK="$(command -v awk)"
cat > "$SBX/bin/awk" <<SH
#!/usr/bin/env bash
# It prints a plausible partial result first, so only the script's rc check can turn it into err.
if [[ "\${MOCK_AWK_FAIL:-0}" == "1" && "\$*" == *"-v self_ip="* ]]; then printf 'self 1\npeer 10.0.1.13:1\n'; exit 2; fi
exec "$REAL_AWK" "\$@"
SH

# Guard 5 sort-failure row: MOCK_SORT_FAIL=1 fails sort (used only by the peers pipeline) after printing a
# plausible result, so only the script's pipeline rc check (_prc) can turn it into err.
REAL_SORT="$(command -v sort)"
cat > "$SBX/bin/sort" <<SH
#!/usr/bin/env bash
if [[ "\${MOCK_SORT_FAIL:-0}" == "1" ]]; then printf '10.0.1.13:1\n'; exit 2; fi
exec "$REAL_SORT" "\$@"
SH

cat > "$SBX/bin/logger" <<'SH'
#!/usr/bin/env bash
[[ "${MOCK_LOGGER_DROP:-0}" == "1" ]] && exit 0
printf '%s\n' "$*" >> "$SBX_ROOT/logger.log"
SH

# Guard 5 (#13782 D12): the health probe reads the terminator unit's journal. The shim refuses any other
# argument list (exact match: an added -f would block until the timeout), and prints a synthesized stunnel
# fixture (default: one completed self session).
cat > "$SBX/bin/journalctl" <<'SH'
#!/usr/bin/env bash
if [[ "$*" != "-u soleur-webhook-tls.service --since -16min -n 20000 -o cat --no-pager -q" ]]; then
  echo "SHIM_REFUSED(journalctl): unexpected args: $*" >> "$SBX_ROOT/shim-refusals.log"
  exit 64
fi
[[ "${MOCK_JOURNAL_FAIL:-0}" == "1" ]] && exit 1
cat "${MOCK_JOURNAL:-$SBX_ROOT/journal-default.txt}"
SH
cat > "$SBX/journal-default.txt" <<'LOG'
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[0]: Connection closed: 59 byte(s) sent to TLS, 19 byte(s) sent to socket
LOG

REAL_OPENSSL="$(command -v openssl)"
cat > "$SBX/bin/openssl" <<SH
#!/usr/bin/env bash
if [[ "\$1" == "s_client" ]]; then
  if [[ "\$*" != *"-connect 10.0.1.12:9443"* || "\$*" != *"-CAfile \$SBX_ROOT/etc/ca.pem"* || "\$*" != *"-verify_return_error"* || "\$*" != *"-verify_ip 10.0.1.12"* ]]; then
    echo "SHIM_REFUSED(openssl): missing required s_client verification args: \$*" >> "\$SBX_ROOT/shim-refusals.log"
    exit 64
  fi
  if [[ "\$*" == *"-tls1_3"* ]]; then
    # Recorded BEFORE the MOCK_TLS13_OK exit, so the "nothing sent when TLS 1.3 failed" arm can go red.
    [[ "\$*" == *"-quiet"* ]] && printf 'x\n' >> "\$SBX_ROOT/exchange.calls"
    [[ "\${MOCK_TLS13_OK:-1}" == "1" ]] || exit 1
    if [[ "\$*" == *"-quiet"* ]]; then
      # Guard 5 self-session exchange: record the request bytes the probe sends over TLS.
      cat > "\$SBX_ROOT/exchange.stdin"
      exit 0
    fi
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
    bash "${WTLS_SCRIPT_UNDER_TEST:-$SCRIPT}" "$@"
}

# T3a: Happy fetch (primary WEBHOOK_TLS_TOKEN=) + sed-not-source proof + tmpfs DOPPLER_CONFIG_DIR + 0640/0644 + fetch.rc=0
cases=$((cases + 1))
if _run_wtls fetch \
   && [[ ! -e "$SBX/pwned" ]] \
   && [[ "$(cat "$SBX/run/fetch.rc")" == "0" ]] \
   && [[ "$(stat -c %a "$SBX/run/key.pem")" == "640" ]] \
   && [[ "$(stat -c %a "$SBX/run/cert.pem")" == "644" ]] \
   && [[ "$(cat "$SBX/doppler_config_dir.seen")" == "$SBX/run/"* ]]; then
  pass
else fail "T3a: happy fetch (WEBHOOK_TLS_TOKEN=) failed or violated tmpfs/perms/sed-not-source contract"; fi

# T3a2: Legacy DOPPLER_TOKEN= fallback still works (#14081 CTO R2)
cases=$((cases + 1))
if WEBHOOK_TLS_ENV_FILE="$SBX/etc/doppler-legacy.env" _run_wtls fetch \
   && [[ ! -e "$SBX/pwned-legacy" ]] \
   && [[ "$(cat "$SBX/run/fetch.rc")" == "0" ]]; then
  pass
else fail "T3a2: legacy DOPPLER_TOKEN= fallback failed"; fi

# T3b1..T3b5 (#14797): bounded retry of the Doppler reads. _fetch_reset clears the call, sleep, timeout and log records.
_fetch_reset() { rm -f "$SBX/doppler.calls" "$SBX/sleep.log" "$SBX/timeout.log"; : > "$SBX/logger.log"; }
_sleeps() { cat "$SBX/sleep.log" 2>/dev/null | paste -sd' ' -; }
_calls() { cat "$SBX/doppler.calls" 2>/dev/null | wc -l; }

# T3b1: one failed first read (the 2026-12-25 DNS gap) recovers: fetch.rc goes from a latched 93 back to 0, the installed
# key is the served one (no bytes of the failed attempt), and the only row logged is the recovery with the last
# failed attempt's reason.
cases=$((cases + 1))
_fetch_reset
printf '93\n' > "$SBX/run/fetch.rc"
_t_rc=0; MOCK_DOPPLER_FAIL_CALLS=" 1 " MOCK_DOPPLER_STDERR='dial tcp: lookup api.doppler.com: no such host' _run_wtls fetch || _t_rc=$?
if [[ "$_t_rc" -eq 0 && "$(cat "$SBX/run/fetch.rc")" == "0" && "$(_calls)" -eq 3 && "$(_sleeps)" == "2" ]] \
   && cmp -s "$SBX/run/key.pem" "$SBX/src-key.pem" \
   && [[ "$(cat "$SBX/logger.log")" == "-p user.notice -t webhook-tls-health SOLEUR_WEBHOOK_TLS_FETCH_RECOVERED item=WEBHOOK_TLS_KEY attempts=2 reason=dns" ]]; then
  pass
else fail "T3b1: transient first read did not recover (rc=$_t_rc fetch.rc=$(cat "$SBX/run/fetch.rc") calls=$(_calls) sleeps=$(_sleeps) log=$(cat "$SBX/logger.log"))"; fi

# T3b2: a permanent failure stops after 4 attempts, keeps the tmpfs pair (exit 0, fetch.rc=93), and the next health probe
# still ends in the same refusal marker.
cases=$((cases + 1))
_fetch_reset
_p_rc=0; MOCK_DOPPLER_FAIL=1 _run_wtls fetch || _p_rc=$?
_p_calls="$(_calls)"; _p_sleeps="$(_sleeps)"; _p_frc="$(cat "$SBX/run/fetch.rc")"
_run_wtls || _p_rc=99
if [[ "$_p_rc" -eq 0 && "$_p_frc" == "93" && "$_p_calls" -eq 4 && "$_p_sleeps" == "2 4 8" ]] \
   && cmp -s "$SBX/run/key.pem" "$SBX/src-key.pem" \
   && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED reason=fetch_failed unit=active fetch_rc=93 ' "$SBX/logger.log"; then
  pass
else fail "T3b2: permanent failure mismatch (rc=$_p_rc fetch.rc=$_p_frc calls=$_p_calls sleeps=$_p_sleeps): $(cat "$SBX/logger.log")"; fi

# T3b3: time bound. Slowest path: the key succeeds on the last retry, then the cert fails. Both reads share ONE retry
# budget (5 calls, not 8), and the sum of every attempt limit, sleep and logger limit (one RECOVERED and one FAILED row) stays 10s or more under the unit's own
# TimeoutStartSec (systemd killing the fetch would skip the tmpfs fallback and leave the previous
# fetch.rc). It counts the waits that go through sleep and timeout on PATH; a wait added any other way is not seen here.
# The cert's row says attempts=1, because the key used the shared budget.
cases=$((cases + 1))
_fetch_reset
_b_rc=0; MOCK_DOPPLER_STDERR_1='dial tcp: lookup api.doppler.com: no such host' MOCK_DOPPLER_FAIL_CALLS=" 1 2 3 5 6 7 8 9 " _run_wtls fetch || _b_rc=$?
_b_start="$(sed -n 's/^TimeoutStartSec=\([0-9][0-9]*\)$/\1/p' "$SVC")"
_b_sum="$(cat "$SBX/timeout.log" "$SBX/sleep.log" 2>/dev/null | awk '{s += $1} END {print s + 0}')"
if [[ "$_b_rc" -eq 0 && "$(cat "$SBX/run/fetch.rc")" == "94" && "$(_calls)" -eq 5 && "$(_sleeps)" == "2 4 8" ]] \
   && [[ "$(wc -l < "$SBX/timeout.log")" -eq 7 && "$_b_start" =~ ^[0-9]+$ ]] && (( _b_sum + 10 <= _b_start )) \
   && grep -q ' SOLEUR_WEBHOOK_TLS_FETCH_RECOVERED item=WEBHOOK_TLS_KEY attempts=4 reason=other$' "$SBX/logger.log" \
   && grep -q ' SOLEUR_WEBHOOK_TLS_FETCH_FAILED item=WEBHOOK_TLS_CERT attempts=1 rc=1 reason=other$' "$SBX/logger.log"; then
  pass
else fail "T3b3: fetch bound (rc=$_b_rc fetch.rc=$(cat "$SBX/run/fetch.rc") calls=$(_calls) sleeps=$(_sleeps) worst=${_b_sum}s start_timeout=${_b_start:-unset})"; fi

# T3b4: the final failure logs one classified row, never the CLI's own text. Every fixture carries a synthesized token
# and a key header; the row must equal the expected line exactly, so nothing from stderr can ride along.
_fetch_reason_row() { # <label> <doppler rc> <stderr> <expected reason>
  cases=$((cases + 1))
  _fetch_reset
  MOCK_DOPPLER_FAIL=1 MOCK_DOPPLER_FAIL_RC="$2" \
    MOCK_DOPPLER_STDERR="$3 dp.st.test.synthesized000 PRIVATE KEY" _run_wtls fetch >"$SBX/fetch.out" 2>&1 || true
  if [[ "$(cat "$SBX/logger.log")" == "-p user.warning -t webhook-tls-health SOLEUR_WEBHOOK_TLS_FETCH_FAILED item=WEBHOOK_TLS_KEY attempts=4 rc=$2 reason=$4" \
        && ! -s "$SBX/fetch.out" ]]; then
    pass
  else fail "T3b4 $1: expected reason=$4, got: $(cat "$SBX/logger.log" "$SBX/fetch.out")"; fi
}
# The dns, network and client-timeout texts were captured offline from the CLI (v3.77.1; closed resolver, closed port,
# silent listener), with the host and address replaced. The others are standard Go or Doppler error forms, not captured.
_fetch_reason_row dns 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": dial tcp: lookup api.doppler.com on 127.0.0.53:53: read udp 127.0.0.1:32852->127.0.0.53:53: read: connection refused' dns
_fetch_reason_row network 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": dial tcp 192.0.2.1:443: connect: connection refused' network
_fetch_reason_row tls 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": tls: failed to verify certificate: x509: certificate has expired' tls
_fetch_reason_row dns-timeout 1 'Doppler Error: dial tcp: lookup api.doppler.com: i/o timeout' dns
_fetch_reason_row tls-alert 1 'Doppler Error: remote error: tls: handshake failure' tls
_fetch_reason_row deadline 1 'Doppler Error: context deadline exceeded' timeout
_fetch_reason_row x509 1 'Doppler Error: x509: certificate signed by unknown authority' tls
_fetch_reason_row auth 1 'Doppler Error: Invalid Service token' auth
_fetch_reason_row auth-token 1 'Doppler Error: Invalid Auth token' auth
_fetch_reason_row unauthorized 1 'Doppler Error: Unauthorized' auth
_fetch_reason_row no-access 1 'Doppler Error: This token does not have access to requested project' auth
_fetch_reason_row reset 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": read tcp 192.0.2.2:50000->192.0.2.1:443: read: connection reset by peer' network
_fetch_reason_row eof 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": EOF' network
_fetch_reason_row timeout 124 '' timeout
_fetch_reason_row killed 137 '' timeout
_fetch_reason_row client-timeout 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": context deadline exceeded (Client.Timeout exceeded while awaiting headers)' timeout
_fetch_reason_row handshake 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": net/http: TLS handshake timeout' timeout
_fetch_reason_row io-timeout 1 'Doppler Error: Get "https://api.doppler.com/v3/configs/config/secrets": dial tcp 192.0.2.1:443: i/o timeout' timeout
_fetch_reason_row other 1 'Doppler Error: something new' other

# T3b5: the CERT read is the one that fails once and recovers, from a latched 94. Every read also carries the CLI limits
# that let it print its own error before the 10s kill.
cases=$((cases + 1))
_fetch_reset
: > "$SBX/doppler.invoked"
printf '94\n' > "$SBX/run/fetch.rc"
_c_rc=0; MOCK_DOPPLER_FAIL_CALLS=" 2 " _run_wtls fetch || _c_rc=$?
if [[ "$_c_rc" -eq 0 && "$(cat "$SBX/run/fetch.rc")" == "0" && "$(_calls)" -eq 3 && "$(_sleeps)" == "2" ]] \
   && cmp -s "$SBX/run/cert.pem" "$SBX/src-cert.pem" \
   && [[ "$(cat "$SBX/logger.log")" == "-p user.notice -t webhook-tls-health SOLEUR_WEBHOOK_TLS_FETCH_RECOVERED item=WEBHOOK_TLS_CERT attempts=2 reason=other" ]] \
   && [[ "$(grep -c -- ' --attempts 1 --timeout 8s$' "$SBX/doppler.invoked")" -eq 3 ]]; then
  pass
else fail "T3b5: transient cert read did not recover (rc=$_c_rc fetch.rc=$(cat "$SBX/run/fetch.rc") calls=$(_calls) sleeps=$(_sleeps)): $(cat "$SBX/doppler.invoked")"; fi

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

# T3c2: Future-notBefore cert on empty tmpfs -> die 95 (exits 1, writes fetch.rc=95, no cert installed)
cases=$((cases + 1))
rm -f "$SBX/run/key.pem" "$SBX/run/cert.pem" "$SBX/run/fetch.rc"
_ft_rc=0
MOCK_FUTURE_CERT=1 _run_wtls fetch || _ft_rc=$?
if [[ "$_ft_rc" -eq 1 && "$(cat "$SBX/run/fetch.rc" 2>/dev/null || true)" == "95" && ! -e "$SBX/run/cert.pem" ]]; then
  pass
else fail "T3c2: fetch future-notBefore cert expected rc=1 + fetch.rc=95 + no cert (rc=$_ft_rc)"; fi

# T3d: Doppler failure with no valid fallback -> exits 1
cases=$((cases + 1))
_nf_rc=0
MOCK_DOPPLER_FAIL=1 _run_wtls fetch || _nf_rc=$?
if [[ "$_nf_rc" -eq 1 ]]; then pass
else fail "T3d: fetch without valid fallback must exit 1 (rc=$_nf_rc)"; fi

# T3d2: Doppler failure with future-notBefore tmpfs fallback -> refuses fallback (exits 1, fetch.rc=93)
cases=$((cases + 1))
cp "$SBX/src-key.pem" "$SBX/run/key.pem"
cp "$SBX/future-cert.pem" "$SBX/run/cert.pem"
_ffb_rc=0
MOCK_DOPPLER_FAIL=1 _run_wtls fetch || _ffb_rc=$?
_ffb_frc="$(cat "$SBX/run/fetch.rc" 2>/dev/null || true)"
rm -f "$SBX/run/key.pem" "$SBX/run/cert.pem" "$SBX/run/fetch.rc"
if [[ "$_ffb_rc" -eq 1 && "$_ffb_frc" == "93" ]]; then pass
else fail "T3d2: fetch die() must refuse future-notBefore tmpfs fallback (rc=$_ffb_rc fetch.rc=$_ffb_frc)"; fi

# T3d3: Doppler failure with symlinked tmpfs cert -> refuses fallback (exits 1, fetch.rc=93)
cases=$((cases + 1))
cp "$SBX/src-key.pem" "$SBX/run/key.pem"
ln -s "$SBX/src-cert.pem" "$SBX/run/cert.pem"
_sfb_rc=0
MOCK_DOPPLER_FAIL=1 _run_wtls fetch || _sfb_rc=$?
_sfb_frc="$(cat "$SBX/run/fetch.rc" 2>/dev/null || true)"
rm -f "$SBX/run/key.pem" "$SBX/run/cert.pem" "$SBX/run/fetch.rc"
if [[ "$_sfb_rc" -eq 1 && "$_sfb_frc" == "93" ]]; then pass
else fail "T3d3: fetch die() must refuse symlinked tmpfs cert fallback (rc=$_sfb_rc fetch.rc=$_sfb_frc)"; fi

# T3d4: Doppler failure with symlinked tmpfs key -> refuses fallback (exits 1, fetch.rc=93)
cases=$((cases + 1))
ln -s "$SBX/src-key.pem" "$SBX/run/key.pem"
cp "$SBX/src-cert.pem" "$SBX/run/cert.pem"
_kfb_rc=0
MOCK_DOPPLER_FAIL=1 _run_wtls fetch || _kfb_rc=$?
_kfb_frc="$(cat "$SBX/run/fetch.rc" 2>/dev/null || true)"
rm -f "$SBX/run/key.pem" "$SBX/run/cert.pem" "$SBX/run/fetch.rc"
if [[ "$_kfb_rc" -eq 1 && "$_kfb_frc" == "93" ]]; then pass
else fail "T3d4: fetch die() must refuse symlinked tmpfs key fallback (rc=$_kfb_rc fetch.rc=$_kfb_frc)"; fi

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
# Kept for Guard 2's run-time binding row: the stub logger recorded the real `-t <tag>` the probe emitted.
cp "$SBX/logger.log" "$TMP/t3e-logger.log"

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

# T3n (Guard 3, #13782 PR 2 D3): soleur-host-bootstrap.sh STAGE=webhook_tls_ca is FAIL-CLOSED on every branch and keeps the
# hardened PEM gates, the -checkend among them. (Review round Q2 deleted the post-install [ -s ] + -checkend post-condition:
# under set -e and the if/else exit 1, the only path to it ran through the same -checkend, then openssl -out and install -D.)
# WHAT CARRIES THE PROPERTY: the BEHAVIOURAL rows further down (T3n-B). They run the real stage block with plain `sh`,
# behind the bootstrap's own top-level `set` lines, on synthesized certs and assert the outcome: a good leaf installs
# byte-equal to its canonical form, and every bad input (expiring, future-notBefore, CA:TRUE, keyCertSign, two PEMs,
# empty, a PRIVATE KEY block, a PRIVATE KEY text line, over 16384 bytes) stops non-zero with no anchor file. Their mutants
# keep every gate line a bare whole line and still disarm it (if/then :, a : heredoc, ! { }, a function called from an if,
# the -checkend moved below install -D, the top-level set -e deleted): the text pins below cannot see those, the
# behavioural rows must red on each.
# SUPPLEMENTARY: the static g3 rows below. Each review round found new set -e disarm spellings, so this text denylist
# is not a proof of fail-closed; it still catches what the ten fixtures cannot reach (an elif or case arm that swallows a
# failure, the WTLS_ABSENT latch, a dropped -k 5 or CR strip, WTLS_B64 not cleared, the symlink order). It runs on the
# real file (must pass) and on synthesized mutants (each must red). Each PEM gate is pinned as a WHOLE line, exactly
# once, in the comment-stripped stage block, and no gate-shaped line ([, test, openssl, grep) may carry ||, a && or
# continue onto the next line: in `a && b` or `a || b` a failing `a` does not trip set -e (#14073 fix round 2,
# test-design N0; the byte-count bounds are two lines since the escalated review). One `|| true` mutant per gate below
# must red on the gate's own message.
cat >"$TMP/g3gates.py" <<'PY'
GATES = [
    '[ "$WTLS_CA_BYTES" -gt 0 ]',
    '[ "$WTLS_CA_BYTES" -le 16384 ]',
    '[ "$(grep -c -- \'-----BEGIN \' "$WTLS_CA_TMP")" -eq 1 ]',
    '[ "$(grep -c -- \'-----END \' "$WTLS_CA_TMP")" -eq 1 ]',
    '[ "$(grep -c \'BEGIN CERTIFICATE\' "$WTLS_CA_TMP")" -eq 1 ]',
    '[ "$(grep -c \'END CERTIFICATE\' "$WTLS_CA_TMP")" -eq 1 ]',
    'openssl x509 -in "$WTLS_CA_TMP" -noout -checkend 86400 >/dev/null',
    'printf \'%s\\n\' "$WTLS_CA_NB" | grep \'[A-Za-z0-9]\' >/dev/null',
    '[ "$WTLS_CA_NB" != "$WTLS_CA_NB_RAW" ]',
    'printf \'%s\\n\' "$WTLS_CA_NB_EPOCH" | grep -xE \'[0-9]+\' >/dev/null',
    '[ "$WTLS_CA_NB_EPOCH" -le $((WTLS_NOW_EPOCH + 300)) ]',
]
PKEY = 'if grep -q \'PRIVATE KEY\' "$WTLS_CA_TMP"; then'
PY
cat >"$TMP/g3.py" <<'PY'
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[0])))
from g3gates import GATES, PKEY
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
assert blk.index('[ ! -L /etc/soleur ]') < blk.index('install -d -o root -g root -m 0755 /etc/soleur'), "symlink check must precede install -d"
assert 'WTLS_B64=""' in blk.split('break', 1)[1], "WTLS_B64 must be cleared on failed fetch (DIG-03)"
assert 'timeout -k 5 15' in blk, "missing -k 5 on timeout"
assert "tr -d '\\r'" in blk, "missing CR stripping before PEM count (DIG-02)"
for g in GATES + [PKEY]:
    n = len(re.findall(r'^[ \t]*' + re.escape(g) + r'[ \t]*$', blk, re.M))
    assert n == 1, f"PEM gate is not a bare whole line exactly once in the stage block (found {n}): {g}"
for l in blk.splitlines():
    t = l.strip()
    if re.match(r'(\[ |test |openssl |grep |printf )', t):
        assert not re.search(r'\|\||&&|\\$|\|$', t), f"gate softened: a gate line in the stage block carries ||, && or continues onto the next line: {t}"
# A group, subshell or compound closed by || or && disarms set -e for every gate inside it, and so does set +e: the
# whole-line pins above see each gate line unchanged, so these are checked over the block, not per gate line.
ors = [l.strip() for l in blk.splitlines() if "||" in l]
assert ors == ["WTLS_TOK=$(sed -n 's/^DOPPLER_TOKEN=//p' /etc/default/webhook-deploy 2>/dev/null | tail -n 1 || true)"], f"an || outside the WTLS_TOK read is in the stage block (it disarms set -e for what it follows): {ors!r}"
assert not re.search(r'^\s*(\}|\)|fi|done|esac)\s*(\|\||&&)', blk, re.M), "a closing }, ), fi, done or esac is followed by && or || (set -e is off inside it)"
assert not re.search(r'^\s*set\s+\+|errexit|^\s*trap\b', blk, re.M), "set +e, errexit or a trap in the stage block (the PEM gates rely on set -e)"
assert 'openssl x509 -in "$WTLS_CA_TMP" -out "$WTLS_CA_NORM"' in blk, "must canonicalize installed PEM via openssl x509 -out (VER-02)"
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
else fail "T3n: soleur-host-bootstrap.sh STAGE=webhook_tls_ca fail-closed/PEM-gate check failed: $(python3 "$TMP/g3.py" "$BOOT" 2>&1 | tail -1)"; fi
declare -a _G3M=(
  'm1|an elif branch that only emits (no exit 1)|s = s.replace("\nelse\n  exit 1\nfi\n", "\nelif [ -z \"$WTLS_B64\" ]; then\n  _sentry_emit x\nelse\n  exit 1\nfi\n", 1)'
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
# One `|| true` per PEM gate (GATES in g3gates.py, in order), one `|| :` on the -checkend, and one `|| :` on a gate-shaped
# line no whole-line pin covers ([ -n "$WTLS_TOK" ]): each must land AND red on its own message, not on an upstream shape.
_g3red() { # <mutant file> <expected message substring>
  local _o; _o=$(python3 "$TMP/g3.py" "$1" 2>&1) && return 1
  [[ "$_o" == *"$2"* ]]
}
for _gi in 0 1 2 3 4 5 6 7 8 9 10; do
  cases=$((cases + 1))
  if _g3mut "or$_gi" "exec(open('$TMP/g3gates.py').read()); g = GATES[$_gi]; s = s.replace(chr(10) + '  ' + g + chr(10), chr(10) + '  ' + g + ' || true' + chr(10), 1)" 2>/dev/null \
     && _g3red "$TMP/g3-or$_gi.sh" "PEM gate is not a bare whole line"; then pass
  else fail "T3n gate mutation or$_gi (PEM gate $_gi followed by || true) did not land or did not red on the whole-line gate pin"; fi
done
cases=$((cases + 1))
if _g3mut orc 's = s.replace("\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null\n", "\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null || :\n", 1)' 2>/dev/null \
   && _g3red "$TMP/g3-orc.sh" "PEM gate is not a bare whole line"; then pass
else fail "T3n gate mutation orc (-checkend followed by || :) did not land or did not red on the whole-line gate pin"; fi
cases=$((cases + 1))
if _g3mut ortok 's = s.replace("\n[ -n \"$WTLS_TOK\" ]\n", "\n[ -n \"$WTLS_TOK\" ] || :\n", 1)' 2>/dev/null \
   && _g3red "$TMP/g3-ortok.sh" "gate softened"; then pass
else fail "T3n gate mutation ortok ([ -n \"\$WTLS_TOK\" ] || :) did not land or did not red on the no-|| gate-line row"; fi
cases=$((cases + 1))
if _g3mut andtok 's = s.replace("\n[ -n \"$WTLS_TOK\" ]\n", "\n[ -n \"$WTLS_TOK\" ] && :\n", 1)' 2>/dev/null \
   && _g3red "$TMP/g3-andtok.sh" "gate softened"; then pass
else fail "T3n gate mutation andtok ([ -n \"\$WTLS_TOK\" ] && :, a failing first half does not trip set -e) did not land or did not red on the no-&& gate-line row"; fi
# Group-level disarms: every gate line stays a bare whole line, so only the block-level rows can red these.
cases=$((cases + 1))
if _g3mut grp 's = s.replace("\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null\n", "\n  {\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null\n  } || true\n", 1)' 2>/dev/null \
   && _g3red "$TMP/g3-grp.sh" "outside the WTLS_TOK read"; then pass
else fail "T3n group mutation grp (the -checkend gate wrapped in a group closed by || true) did not land or did not red on its block-level row"; fi
cases=$((cases + 1))
if _g3mut amp 's = s.replace("\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null\n", "\n  {\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null\n  } && :\n", 1)' 2>/dev/null \
   && _g3red "$TMP/g3-amp.sh" "is followed by"; then pass
else fail "T3n group mutation amp (the -checkend gate wrapped in a group closed by && :) did not land or did not red on its block-level row"; fi
cases=$((cases + 1))
if _g3mut sete 's = s.replace("\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null\n", "\n  set +e\n  openssl x509 -in \"$WTLS_CA_TMP\" -noout -checkend 86400 >/dev/null\n", 1)' 2>/dev/null \
   && _g3red "$TMP/g3-sete.sh" "set +e, errexit or a trap"; then pass
else fail "T3n group mutation sete (set +e before the -checkend gate) did not land or did not red on its block-level row"; fi
# Must-PASS non-canonical: extra comments/blank lines inside the block and a retry count 3 -> 4.
cases=$((cases + 1))
if _g3mut h1 's = s.replace("while [ \"$_wtls_try\" -lt 3 ]; do", "# a reviewer note\n\nwhile [ \"$_wtls_try\" -lt 4 ]; do", 1)' 2>/dev/null && _g3 "$TMP/g3-h1.sh"; then pass
else fail "T3n H1: a comment, a blank line and retry count 4 must still pass the Guard 3 checker"; fi

# T3n-B (behavioural, #14073 escalated review): the fail-closed property itself. wca_stage.py cuts the REAL stage block
# (from `STAGE=webhook_tls_ca;`, which must occur exactly once, to before `# Bounded private-NIC wait`) out of a bootstrap
# file and rewrites only its two fixed absolute paths (/etc/soleur, /etc/default/webhook-deploy) into a per-row dir.
# After the rewrite, any /-rooted token left in the block other than exactly /dev/null and /root makes it refuse, so a
# new literal path cannot escape the sandbox (the real-file good row is the must-PASS for that refusal). In front of the
# block it puts every `set -x`/`set +x` line (regex ^[ \t]*set[ \t]+[-+]) that appears above the stage in the bootstrap,
# in order (today the top-level set -e and three set -u lines, which sit in heredoc bodies; `( set +e` lines start with `(`
# and are not taken), and runs the result with plain `sh` (production runs the bootstrap with sh), so the errexit the
# gates rely on comes from the bootstrap itself and deleting its set -e reds the expiring-leaf row. No function
# definitions are copied. Three PATH stubs: doppler (prints the base64 of the row's fixture), install (drops -o/-g so a
# non-root run can copy) and sleep (no-op). openssl, grep, base64, timeout, mktemp and sed are the real ones.
# THREAT MODEL: accidental regression, not an adversarial edit of the bootstrap. RESIDUALS (not caught here): an
# openssl() (or grep, base64, ...) function defined above the stage overriding the real binary (S3); a gate disarmed only
# under the production environment, e.g. wrapped in an if keyed on $SEED, $1, id, /etc/soleur/webhook-tls.conf or the
# host DMI (S5-S8); a writer whose path the rewrite and the refusal both miss (string-joined or variable paths such as
# "/etc""/x", ${X:-/etc} or $SEED/...).
# Fixtures are synthesized here with openssl (never committed, cq-test-fixtures-synthesized-only; the Doppler token
# dp.st.test.t3nb is a fake): a good P-256 leaf (CA:FALSE, 30 days) made NON-canonical (a leading text line and a
# trailing headerless base64 line, so the byte-equality to `openssl x509 -in good` proves `-out` ran), an expiring leaf
# (1 day, so -checkend 86400 fails), a CA:TRUE + keyCertSign cert, a CA:FALSE + keyCertSign leaf (ksign), two PEMs, an
# empty secret, a cert plus its PRIVATE KEY (pkey), a PRIVATE KEY text line plus the good cert (pk1), padding lines
# plus the good cert past 16384 bytes (big), and a future-notBefore leaf (future). The FATAL precheck proves each of
# future, ksign, pk1 and big trips only its own gate.
WCA="$TMP/wca"
mkdir -p "$WCA/bin" "$WCA/fx"
_wca_cert() { # <out> <days> <basicConstraints> [keyUsage]
  local _ext=(-addext "basicConstraints=critical,$3")
  [[ -n "${4:-}" ]] && _ext+=(-addext "keyUsage=critical,$4")
  openssl req -x509 -config /dev/null -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj /CN=t3nb.invalid \
    -keyout "$1.key" -out "$1" -days "$2" "${_ext[@]}" >/dev/null 2>&1
}
_wca_cert "$WCA/fx/exp.pem" 1 CA:FALSE
_wca_cert "$WCA/fx/good.raw" 30 CA:FALSE
_wca_cert "$WCA/fx/ca.pem" 30 CA:TRUE keyCertSign
_wca_cert "$WCA/fx/ksign.pem" 30 CA:FALSE keyCertSign
# Portable future-notBefore leaf (+1d .. +31d, CA:FALSE, passing -checkend 86400; #14081 CTO R7)
_synth_future_leaf "$WCA/ca" "$WCA/fx/good.raw.key" "/CN=t3nb-future.invalid" "$WCA/fx/future.pem"
{ printf 'subject: t3nb synthesized leaf\n'; cat "$WCA/fx/good.raw"; printf 'dDNuYiB0cmFpbGluZyBsaW5l\n'; } >"$WCA/fx/good.pem"
cat "$WCA/fx/good.pem" "$WCA/fx/exp.pem" >"$WCA/fx/multi.pem"
: >"$WCA/fx/empty.pem"
cat "$WCA/fx/good.pem" "$WCA/fx/good.raw.key" >"$WCA/fx/pkey.pem"
{ printf 'note: this bundle carries no PRIVATE KEY block\n'; cat "$WCA/fx/good.pem"; } >"$WCA/fx/pk1.pem"
{ for _i in $(seq 700); do printf 'padding line %04d of the t3nb oversize bundle\n' "$_i"; done; cat "$WCA/fx/good.pem"; } >"$WCA/fx/big.pem"
# openssl reads a notAfter equal to now+86400 as "will not expire": wait (at most ~3 s) until the 1-day leaf is past it.
for _i in $(seq 30); do
  openssl x509 -in "$WCA/fx/exp.pem" -noout -checkend 86400 >/dev/null 2>&1 || break
  sleep 0.1
done
_wca_ck() { openssl x509 -in "$1" -noout -checkend 86400 >/dev/null 2>&1; }
_wca_nb() { grep -c -- '-----BEGIN ' "$1"; }
_wca_tx() { openssl x509 -in "$1" -noout -text 2>/dev/null; }
_wca_nb_epoch() {
  local _raw _nb
  _raw="$(openssl x509 -in "$1" -noout -startdate 2>/dev/null)" || return 1
  _nb="${_raw#notBefore=}"
  LC_ALL=C date -u -d "$_nb" +%s 2>/dev/null
}
# Each fixture must trip only its own gate: good none (and is non-canonical), future only notBefore,
# big only the byte bound, pk1 only the PRIVATE KEY line, ksign only the Certificate Sign arm.
_wca_fut_ep="$(_wca_nb_epoch "$WCA/fx/future.pem" || echo 0)"
_wca_now_ep="$(date -u +%s)"
if ! _wca_ck "$WCA/fx/good.pem" || [[ "$(_wca_nb "$WCA/fx/good.pem")" != 1 ]] \
   || cmp -s "$WCA/fx/good.pem" <(openssl x509 -in "$WCA/fx/good.pem") \
   || _wca_ck "$WCA/fx/exp.pem" \
   || ! _wca_ck "$WCA/fx/future.pem" || [[ "$(_wca_nb "$WCA/fx/future.pem")" != 1 || "$(wc -c <"$WCA/fx/future.pem")" -gt 16384 ]] \
   || grep -q 'PRIVATE KEY' "$WCA/fx/future.pem" || grep -qE 'CA:TRUE|Certificate Sign' <<<"$(_wca_tx "$WCA/fx/future.pem")" \
   || ! [[ "$_wca_fut_ep" =~ ^[0-9]+$ ]] || (( _wca_fut_ep <= _wca_now_ep + 300 )) \
   || grep -qE 'CA:TRUE|Certificate Sign' <<<"$(_wca_tx "$WCA/fx/good.pem")" \
   || ! grep -q 'CA:TRUE' <<<"$(_wca_tx "$WCA/fx/ca.pem")" \
   || [[ "$(_wca_nb "$WCA/fx/multi.pem")" != 2 ]] \
   || ! grep -q 'PRIVATE KEY' "$WCA/fx/pkey.pem" \
   || [[ "$(wc -c <"$WCA/fx/big.pem")" -le 16384 || "$(_wca_nb "$WCA/fx/big.pem")" != 1 ]] || ! _wca_ck "$WCA/fx/big.pem" \
   || grep -q 'PRIVATE KEY' "$WCA/fx/big.pem" \
   || [[ "$(_wca_nb "$WCA/fx/pk1.pem")" != 1 || "$(wc -c <"$WCA/fx/pk1.pem")" -gt 16384 ]] || ! _wca_ck "$WCA/fx/pk1.pem" \
   || ! grep -q 'PRIVATE KEY' "$WCA/fx/pk1.pem" \
   || grep -q 'CA:TRUE' <<<"$(_wca_tx "$WCA/fx/ksign.pem")" || ! grep -q 'Certificate Sign' <<<"$(_wca_tx "$WCA/fx/ksign.pem")" \
   || [[ "$(_wca_nb "$WCA/fx/ksign.pem")" != 1 ]] || ! _wca_ck "$WCA/fx/ksign.pem" || grep -q 'PRIVATE KEY' "$WCA/fx/ksign.pem"; then
  printf '[FATAL] webhook-tls.test.sh T3n-B: the synthesized fixtures are not what the rows need (openssl changed?)\n' >&2
  exit 1
fi
REAL_INSTALL="$(command -v install)"
cat >"$WCA/bin/doppler" <<'SH'
#!/usr/bin/env bash
printf 'x' >>"$WCA_ROW/doppler.calls"
[[ "$*" == "secrets get WEBHOOK_TLS_CA --plain --raw --project soleur --config prd" && "${DOPPLER_TOKEN:-}" == "dp.st.test.t3nb" ]] || exit 64
base64 -w0 <"$WCA_FIX"
SH
cat >"$WCA/bin/install" <<SH
#!/usr/bin/env bash
a=()
while [ \$# -gt 0 ]; do case "\$1" in -o|-g) shift 2 ;; *) a+=("\$1"); shift ;; esac; done
exec "$REAL_INSTALL" "\${a[@]}"
SH
printf '#!/bin/sh\nexit 0\n' >"$WCA/bin/sleep"
chmod +x "$WCA/bin/"*
cat >"$TMP/wca_stage.py" <<'PY'
import re, sys
s = open(sys.argv[1]).read(); d = sys.argv[2]
assert s.count('STAGE=webhook_tls_ca;') == 1, f"STAGE=webhook_tls_ca; must occur exactly once (found {s.count('STAGE=webhook_tls_ca;')})"
m = re.search(r'(STAGE=webhook_tls_ca;.*?)(?=\n# Bounded private-NIC wait)', s, re.S)
assert m, "STAGE=webhook_tls_ca block not found"
b = m.group(1)
assert '/etc/soleur/webhook-tls-ca.pem' in b and '/etc/default/webhook-deploy' in b, "the block lost its anchor path or token file (precondition)"
# The bootstrap's own errexit/nounset state at the stage: every set -x/+x line above it, in order (no functions copied).
sets = re.findall(r'^[ \t]*set[ \t]+[-+].*$', s[:m.start()], re.M)
b = '\n'.join(sets + [b])
b = b.replace('/etc/default/webhook-deploy', '@D@/etc/default/webhook-deploy').replace('/etc/soleur', '@D@/etc/soleur')
# Every /-rooted token left (a bare / included; a / after a word char, @, ., $, }, / or - is mid-token, not a root),
# outside whole-line comments, must be exactly /dev/null or /root. String-joined or variable paths are a residual.
code = '\n'.join(l for l in b.splitlines() if not l.lstrip().startswith('#'))
left = [t for t in re.findall(r'(?<![\w@.$}/-])/(?:[\w.][^\s"\'`;|&<>(){}]*|(?=[\s"\']|$))', code, re.M) if t not in ('/dev/null', '/root')]
assert not left, f"the block writes or reads an absolute path this harness does not sandbox: {left!r}"
open(d + '/stage.sh', 'w').write(b.replace('@D@', d) + '\n')
PY
# _wca <bootstrap file> <fixture> -> the stage's rc; the row dir is $WCA/row-<fixture>. 90 = the block could not be cut.
_wca() {
  local _d="$WCA/row-$2"
  rm -rf "$_d"; mkdir -p "$_d/etc/default" "$_d/home"
  printf 'DOPPLER_TOKEN=dp.st.test.t3nb\n' >"$_d/etc/default/webhook-deploy"
  python3 "$TMP/wca_stage.py" "$1" "$_d" >/dev/null 2>&1 || return 90
  WCA_ROW="$_d" WCA_FIX="$WCA/fx/$2.pem" HOME="$_d/home" PATH="$WCA/bin:$PATH" sh "$_d/stage.sh" >/dev/null 2>&1
}
# _wca_good <bootstrap>: rc 0, doppler asked, and the anchor is byte-equal to `openssl x509 -in good.pem` (good.pem itself
# is not canonical, so only a run of the stage's `openssl x509 -out` can produce those bytes).
_wca_good() {
  local _rc=0; _wca "$1" good || _rc=$?
  [[ "$_rc" -eq 0 && -s "$WCA/row-good/doppler.calls" ]] \
    && cmp -s "$WCA/row-good/etc/soleur/webhook-tls-ca.pem" <(openssl x509 -in "$WCA/fx/good.pem")
}
# _wca_bad <bootstrap> <fixture>: the stage ran (doppler asked), stopped non-zero, and left no anchor file.
_wca_bad() {
  local _rc=0; _wca "$1" "$2" || _rc=$?
  [[ "$_rc" -ne 0 && "$_rc" -ne 90 && -s "$WCA/row-$2/doppler.calls" && ! -e "$WCA/row-$2/etc/soleur/webhook-tls-ca.pem" ]]
}
cases=$((cases + 1))
if _wca_good "$BOOT"; then pass
else fail "T3n-B good: a valid P-256 leaf must install, byte-equal to its canonical PEM (rc=$(_wca "$BOOT" good; echo $?))"; fi
for _fx in exp future ca ksign multi empty pkey pk1 big; do
  cases=$((cases + 1))
  if _wca_bad "$BOOT" "$_fx"; then pass
  else fail "T3n-B $_fx: the stage must stop non-zero with no anchor file (rc=$(_wca "$BOOT" "$_fx"; echo $?), anchor $( [[ -e "$WCA/row-$_fx/etc/soleur/webhook-tls-ca.pem" ]] && echo present || echo absent))"; fi
done
# Dedicated sibling future.pem behavioural mutants (#14081 CTO R7): disarming the notBefore gate must keep good.pem
# green while letting future.pem slip through, proving the behavioural check (not only g3.py text pins) catches it.
_NB='  [ "$WTLS_CA_NB_EPOCH" -le $((WTLS_NOW_EPOCH + 300)) ]\n'
declare -a _WCANBM=(
  'nbif|the notBefore check inside if ...; then :; fi|s = s.replace(NB, "  if\n" + NB + "  then :; fi\n", 1)'
  'nbmv|the notBefore check moved below install -D|i = s.index("\"$WTLS_CA_NORM\" /etc/soleur/webhook-tls-ca.pem"); j = s.index("\n", i) + 1; s = s[:j] + NB + s[j:]; s = s.replace(NB, "", 1)'
)
for _m in "${_WCANBM[@]}"; do
  IFS='|' read -r _mn _md _me <<<"$_m"
  cases=$((cases + 1))
  if _g3mut "$_mn" "NB = '$_NB'; $_me" 2>/dev/null \
     && _wca_good "$TMP/g3-$_mn.sh" && ! _wca_bad "$TMP/g3-$_mn.sh" future; then pass
  else fail "T3n-B future.pem mutation $_mn ($_md) did not land, broke good, or left future.pem green"; fi
done
# Mutants that keep every gate line a bare whole line yet disarm the -checkend. Each must land, still install the good
# leaf (the mutant runs), and install (or leave) an anchor for the expiring leaf: the behavioural rows go red. mbse
# deletes the bootstrap's top-level set -e (far above the stage): the stage then runs with errexit off.
_CK='  openssl x509 -in "$WTLS_CA_TMP" -noout -checkend 86400 >/dev/null\n'
declare -a _WCAM=(
  'mbif|the -checkend inside if ...; then :; fi|s = s.replace(CK, "  if\n" + CK + "  then :; fi\n", 1)'
  'mbhd|the -checkend inside a : heredoc|s = s.replace(CK, "  : <<'"'"'X'"'"'\n" + CK + "X\n", 1)'
  'mbneg|the -checkend inside ! { }|s = s.replace(CK, "  ! {\n" + CK + "  }\n", 1)'
  'mbfn|the -checkend in a function called as if f; then :; fi|s = s.replace(CK, "  _wck() {\n" + CK + "  }\n  if _wck; then :; fi\n", 1)'
  'mbmv|the -checkend moved below install -D|i = s.index("\"$WTLS_CA_NORM\" /etc/soleur/webhook-tls-ca.pem"); j = s.index("\n", i) + 1; s = s[:j] + CK + s[j:]; s = s.replace(CK, "", 1)'
  'mbse|the top-level set -e deleted|s = s.replace("\nset -e\n", "\n", 1)'
)
for _m in "${_WCAM[@]}"; do
  IFS='|' read -r _mn _md _me <<<"$_m"
  cases=$((cases + 1))
  if _g3mut "$_mn" "CK = '$_CK'; $_me" 2>/dev/null \
     && [[ "$(grep -c -- '-checkend 86400' "$TMP/g3-$_mn.sh")" -eq "$(grep -c -- '-checkend 86400' "$BOOT")" ]] \
     && _wca_good "$TMP/g3-$_mn.sh" && ! _wca_bad "$TMP/g3-$_mn.sh" exp; then pass
  else fail "T3n-B mutation $_mn ($_md) did not land, broke the good row, or left the expiring-leaf row green"; fi
done

# Guard 2 (#13782 PR 2 D5; N-host since #14081 PR 2a, CTO F5 as amended by C3): webhook_tls_probe_silent, the ADR-218
# inverted missing-host scalar over EVERY roster web host's anchored SOLEUR_WEBHOOK_TLS_HEALTH rows. g2.py parses
# betterstack-logs-alerts.tf comment-stripped, quantifies EVERY logtail block whose name starts with
# webhook_tls_probe_silent and resolves the SQL through its local. Per block it asserts the roster literal
# toInt64(${length(var.web_hosts)}) in the scalar (no N resolver: Terraform resolves the interpolation, the literal pins
# that it is used), refuses any host_name equality conjunct, evaluates the WHERE conjuncts on synthesized rows at N=2
# ({web-1, web-2} 0, {web-1} 1, {web-2} 1, {} 2, refusal-only 2, a doppler row quoting the marker does not count), and
# checks the Leg-1 -target lines.
# The SYSLOG_IDENTIFIER and the health-line marker are READ from soleur-webhook-tls.sh (its LOG_TAG assignment and the one
# priority-less `logger -t "$LOG_TAG"` line), never copied from the query, so a renamed tag or marker reds here.
# CTO D5 (#14081 PR 2a): the WHERE must also carry host_name IN (...) built from values(local.web_host_name). g2.py reads
# that local and hcloud_server.web's `name = local.web_host_name[each.key]` from server.tf (G2_SERVER_TF), models the
# roster as its web-1/web-2 values, and adds a non-roster and an empty host_name row (neither may count as a host).
ALERTS="$DIR/betterstack-logs-alerts.tf"
export G2_SERVER_TF="$DIR/server.tf"
APPLYWF="$DIR/../../../.github/workflows/apply-web-platform-infra.yml"
cat >"$TMP/wtls_markers.py" <<'PY'
import re
def markers(path):
    sh = open(path).read()
    # A text pre-filter, not the binding: every LOG_TAG= line of the shapes below (plain, unquoted, export, readonly,
    # local, declare, indented) counts, so a second such assignment reds here; then that one line must be the plain
    # quoted literal the tag is read from. Other spellings (eval, a function, read) slip past it: the run-time row after
    # Guard 2's F4 mutants binds the tag and marker to what the real probe passed to logger -t in T3e.
    lines = re.findall(r'^[ \t]*(?:export[ \t]+|readonly[ \t]+|local[ \t]+|declare[ \t]+(?:-\w+[ \t]+)*)?LOG_TAG=.*$', sh, re.M)
    assert len(lines) == 1, f"soleur-webhook-tls.sh: expected exactly one LOG_TAG= line (any shape), got {lines!r}"
    tags = re.findall(r'^LOG_TAG="([^"$`\\]+)"[ \t]*$', lines[0])
    assert len(tags) == 1, f"soleur-webhook-tls.sh: the LOG_TAG= line must be one literal LOG_TAG=\"<tag>\" assignment, got {lines[0]!r}"
    marks = re.findall(r'^logger -t "\$LOG_TAG" "([A-Z][A-Z0-9_]+) ', sh, re.M)
    assert len(marks) == 1, f"soleur-webhook-tls.sh: expected exactly one health line (logger -t $LOG_TAG <MARKER> ...), got {marks!r}"
    return tags[0], marks[0] + ' ', sh
# TD-8 (#14081 PR 2a): HCL has three comment forms, `#`, `//` and `/* ... */`. A `#`-only stripper read a
# `/* */`-wrapped block as live. Blank every comment, keeping newlines (line anchors and offsets still hold).
# Quoted strings (with `${...}` interpolations, which may nest quotes) and heredocs are copied verbatim, so a
# `https://` URL or a `/*` inside SQL is never read as a comment.
def hcl_strip(t):
    out = []; i = 0; n = len(t); stack = []  # stack entries: 's' = in a quoted string, int = interpolation brace depth
    blank = lambda a, b: out.append(''.join('\n' if ch == '\n' else ' ' for ch in t[a:b]))
    while i < n:
        c = t[i]
        if stack and stack[-1] == 's':
            if c == '\\' and i + 1 < n: out.append(t[i:i + 2]); i += 2; continue
            if t.startswith('$${', i): out.append('$${'); i += 3; continue
            if t.startswith('${', i): out.append('${'); stack.append(1); i += 2; continue
            if c == '"' or c == '\n': stack.pop()
            out.append(c); i += 1; continue
        if c == '"': stack.append('s'); out.append(c); i += 1; continue
        if stack and c == '{': stack[-1] += 1
        if stack and c == '}':
            stack[-1] -= 1
            if stack[-1] == 0: stack.pop()
        if t.startswith('/*', i):
            j = t.find('*/', i + 2); j = n if j < 0 else j + 2; blank(i, j); i = j; continue
        if c == '#' or t.startswith('//', i):
            j = t.find('\n', i); j = n if j < 0 else j; blank(i, j); i = j; continue
        hd = re.match(r'<<-?([A-Za-z_][A-Za-z0-9_]*)\n', t[i:])
        if hd:
            e = re.compile(r'^[ \t]*%s[ \t]*$' % re.escape(hd.group(1)), re.M).search(t, i + hd.end())
            j = n if not e else e.end(); out.append(t[i:j]); i = j; continue
        out.append(c); i += 1
    return ''.join(out)
PY
cat >"$TMP/g2.py" <<'PY'
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[0])))
from wtls_markers import markers, hcl_strip
tf = open(sys.argv[1]).read(); wf = open(sys.argv[2]).read()
TAG, H, _ = markers(sys.argv[3])
heredocs = {}
def strip(src):
    # TD-8: every HCL comment form (`#`, `//`, `/* */`), not only full-line `#`.
    return hcl_strip(src)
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
# The roster literal, kept out of f-strings ({...} there is a Python expression).
NLIT = 'toInt64(${length(var.web_hosts)})'
SCALAR = "greatest(" + NLIT + "-toInt64(count(DISTINCTJSONExtractString(raw,'host_name'))),0)ASvalue"
N = 2  # the model roster: web-1 and web-2
W1, W2 = 'soleur-web-platform', 'soleur-web-2'
# CTO D5 (#14081 PR 2a): the host_name IN (...) roster conjunct is built from values(local.web_host_name) in server.tf,
# the map hcloud_server.web takes its name from. Model that map from its source for the keys web-1 and web-2 and bind
# it to the live host names above (read 2026-12-13 / 2026-12-17); the server.tf path comes from G2_SERVER_TF.
srv = strip(open(os.environ['G2_SERVER_TF']).read())
lm_ = re.findall(r'^\s*web_host_name\s*=\s*\{\s*for\s+(\w+)\s*,\s*_\s+in\s+var\.web_hosts\s*:\s*\1\s*=>\s*\1\s*==\s*"([^"]+)"\s*\?\s*"([^"$]+)"\s*:\s*"([^"$]*)\$\{\s*\1\s*\}"\s*\}\s*$', srv, re.M)
assert len(lm_) == 1, f"server.tf: expected one local web_host_name = {{ for k, _ in var.web_hosts : k => k == \"<key>\" ? \"<name>\" : \"<prefix>${{k}}\" }}, got {lm_!r}"
_, KEY1, NAME1, PFX = lm_[0]
ROSTER = {k: (NAME1 if k == KEY1 else PFX + k) for k in ('web-1', 'web-2')}
assert set(ROSTER.values()) == {W1, W2}, f"server.tf: local.web_host_name must name web-1 {W1!r} and web-2 {W2!r} (the live Better Stack host_name values), got {ROSTER!r}"
sm = re.search(r'^resource "hcloud_server" "web" \{', srv, re.M)
assert sm, "server.tf: resource hcloud_server.web not found"
assert re.search(r'^  name\s*=\s*local\.web_host_name\[\s*each\.key\s*\]\s*$', srv[sm.end():sm.end() + 4000], re.M), "server.tf: hcloud_server.web must take name = local.web_host_name[each.key], so the probe_silent roster IS the server names"
rin_ = re.findall(r"""^\s*webhook_tls_roster_in\s*=\s*(.+?)\s*$""", src, re.M)
ROSTER_IN_OK = len(rin_) == 1 and re.fullmatch(r"""join\(\s*",\s*"\s*,\s*\[\s*for\s+(\w+)\s+in\s+values\(\s*local\.web_host_name\s*\)\s*:\s*"'\$\{\s*\1\s*\}'"\s*\]\s*\)""", rin_[0]) is not None
assert ROSTER_IN_OK, f"alerts.tf: expected exactly one local webhook_tls_roster_in = join(\", \", [for n in values(local.web_host_name) : \"'${{n}}'\"]), got {rin_!r}"
h1 = {'SYSLOG_IDENTIFIER': TAG, 'host_name': W1, 'message': H + 'unit=active tls13_ok=1'}
h2 = {'SYSLOG_IDENTIFIER': TAG, 'host_name': W2, 'message': H + 'unit=active tls13_ok=1'}
ref1 = {'SYSLOG_IDENTIFIER': TAG, 'host_name': W1, 'message': 'SOLEUR_WEBHOOK_TLS_REFUSED reason=tls13_fail'}
ref2 = {'SYSLOG_IDENTIFIER': TAG, 'host_name': W2, 'message': 'SOLEUR_WEBHOOK_TLS_REFUSED reason=tls13_fail'}
# A doppler line on web-2 whose message starts with the marker: only the SYSLOG_IDENTIFIER conjunct keeps it out.
dop2 = {'SYSLOG_IDENTIFIER': 'doppler', 'host_name': W2, 'message': H + 'quoted by doppler'}
# Healthy rows from outside the roster: an extra emitter and an empty host_name (CTO D5).
xh = {'SYSLOG_IDENTIFIER': TAG, 'host_name': 'soleur-web-9', 'message': H + 'unit=active tls13_ok=1'}
eh = {'SYSLOG_IDENTIFIER': TAG, 'host_name': '', 'message': H + 'unit=active tls13_ok=1'}
for name, body in ex.items():
    q = attr(body, 'sql_query') or ''
    lm = re.search(r'local\.([a-z0-9_]+)', q)
    assert lm and 'replace(trimspace(' in q, f"{name}: sql_query must be replace(trimspace(local.<sql>), ...)"
    sql = heredocs.get(lm.group(1), '')
    assert sql.strip(), f"{name}: SQL non-empty (extractor precondition)"
    flat = re.sub(r'\s+', ' ', sql)
    nows = re.sub(r'\s+', '', sql)
    assert NLIT in flat.split('FROM', 1)[0], name + ": the scalar must subtract from the roster literal " + NLIT + " (a pinned constant such as toInt64(1) or toInt64(2) is refused)"
    assert SCALAR in nows, name + ": scalar must be greatest(" + NLIT + " - toInt64(count(DISTINCT host_name)), 0) AS value"
    assert 'FROM {{source}}' in flat and 'dt BETWEEN {{start_time}} AND {{end_time}}' in flat, f"{name}: source/window clause"
    where = flat.split('WHERE', 1)[1]
    assert not re.search(r"JSONExtractString\(\s*raw\s*,\s*'host_name'\s*\)\s*=\s*'", where), f"{name}: no host_name equality conjunct: the roster is every web host, not web-1"
    conj = [c.strip() for c in re.split(r'\bAND\b', where.replace('BETWEEN {{start_time}} AND {{end_time}}', 'BETWEEN_WINDOW'))]
    preds = []; lits = set()
    for c in conj:
        if c.startswith('dt BETWEEN_WINDOW'):
            continue
        m1 = re.fullmatch(r"JSONExtractString\(\s*raw\s*,\s*'(\w+)'\s*\)\s*=\s*'([^']*)'", c)
        m2 = re.fullmatch(r"startsWith\(\s*JSONExtractString\(\s*raw\s*,\s*'(\w+)'\s*\)\s*,\s*'([^']*)'\s*\)", c)
        # The roster conjunct (CTO D5): host_name IN (${local.webhook_tls_roster_in}), where that local (one definition,
        # comment-stripped) is join(", ", [for n in values(local.web_host_name) : "'${n}'"]). It is hoisted out of the
        # heredoc because the #12917 lexer subset refuses a quoted ${ } body. Only that source form is recognized, so a
        # hard-coded name list or another map is an unrecognized conjunct.
        m3 = re.fullmatch(r"""JSONExtractString\(\s*raw\s*,\s*'host_name'\s*\)\s*IN\s*\(\s*\$\{\s*local\.webhook_tls_roster_in\s*\}\s*\)""", c) and ROSTER_IN_OK
        if m1: preds.append(lambda r, k=m1.group(1), v=m1.group(2): r.get(k) == v); lits.add(('=',) + m1.groups())
        elif m2: preds.append(lambda r, k=m2.group(1), v=m2.group(2): str(r.get(k, '')).startswith(v)); lits.add(('startsWith',) + m2.groups())
        elif m3: preds.append(lambda r, ns=frozenset(ROSTER.values()): r.get('host_name') in ns); lits.add(('IN', 'host_name', 'local.web_host_name'))
        else: raise AssertionError(f"{name}: unrecognized WHERE conjunct {c!r}")
    assert ('=', 'SYSLOG_IDENTIFIER', TAG) in lits, f"{name}: SYSLOG_IDENTIFIER must equal soleur-webhook-tls.sh's LOG_TAG {TAG!r}"
    assert ('startsWith', 'message', H) in lits, f"{name}: the message anchor must be soleur-webhook-tls.sh's health marker {H!r}"
    assert ('IN', 'host_name', 'local.web_host_name') in lits, f"{name}: host_name IN (...) must restrict the count to the roster names, built from values(local.web_host_name) (CTO D5)"
    def value(rows):
        hosts = {r['host_name'] for r in rows if all(p(r) for p in preds)}
        return max(N - len(hosts), 0)
    assert value([h1, h2]) == 0, f"{name}: a healthy two-host window must read 0"
    assert value([h1]) == 1, f"{name}: a web-1-only window must read 1"
    assert value([h2]) == 1, f"{name}: a web-2-only window must read 1"
    assert value([]) == 2, f"{name}: a dark window must read 2 (the whole roster)"
    assert value([ref1, ref2]) == 2, f"{name}: a refusal-only window must read 2 (the startsWith anchor)"
    assert value([h1, dop2]) == 1, f"{name}: a doppler row quoting the marker must not count for web-2 (SYSLOG_IDENTIFIER field-isolated)"
    assert value([h1, h1]) == 1, f"{name}: repeated rows from one host count once (count DISTINCT host_name)"
    assert value([h1, h1, h2, h2]) == 0, f"{name}: repeated rows from both hosts stay 0"
    assert value([h1, xh]) == 1, f"{name}: a healthy row from a non-roster host_name must not stand in for silent web-2 (CTO D5)"
    assert value([h2, eh]) == 1, f"{name}: a healthy row with an empty host_name must not stand in for silent web-1 (CTO D5)"
    assert value([xh, eh]) == 2, f"{name}: non-roster and empty host_name rows alone read the whole roster"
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
_g2() { python3 "$TMP/g2.py" "$1" "${2:-$APPLYWF}" "${3:-$SCRIPT}" >/dev/null 2>&1; }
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
else fail "T4a (Guard 2): webhook_tls_probe_silent shape check failed: $(python3 "$TMP/g2.py" "$ALERTS" "$APPLYWF" "$SCRIPT" 2>&1 | tail -1)"; fi
_ALB='resource "logtail_exploration_alert" "webhook_tls_probe_silent" {'
# The probe_silent SQL rows edit only text after the local's own definition, so egress_gw_probe_silent_sql (which
# carries the same scalar) is never the one mutated. \x27 is a single quote inside the Python edit.
declare -a _G2M=(
  'm1a|tf|operator lower_than|i = s.index('"'$_ALB'"'); s = s[:i] + s[i:].replace("operator            = \"higher_than\"", "operator            = \"lower_than\"", 1)'
  'm1b|tf|on_missing_data trigger|i = s.index('"'$_ALB'"'); s = s[:i] + s[i:].replace("on_missing_data     = \"treat_as_zero\"", "on_missing_data     = \"trigger\"", 1)'
  'm1c|tf|the roster literal re-pinned to toInt64(1)|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("toInt64(${length(var.web_hosts)})", "toInt64(1)", 1)'
  'm1d|tf|the roster literal hard-coded to toInt64(2)|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("toInt64(${length(var.web_hosts)})", "toInt64(2)", 1)'
  'm2a|tf|the web-1 host_name conjunct re-added|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("\n      AND startsWith(JSONExtractString(raw, \x27message\x27)", "\n      AND JSONExtractString(raw, \x27host_name\x27) = \x27soleur-web-platform\x27\n      AND startsWith(JSONExtractString(raw, \x27message\x27)", 1)'
  'm2b|tf|startsWith anchor dropped|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("\n      AND startsWith(JSONExtractString(raw, \x27message\x27), \x27SOLEUR_WEBHOOK_TLS_HEALTH \x27)", "", 1)'
  'm2c|tf|the SYSLOG_IDENTIFIER conjunct dropped|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("\n      AND JSONExtractString(raw, \x27SYSLOG_IDENTIFIER\x27) = \x27webhook-tls-health\x27", "", 1)'
  'm3a|tf|greatest(..., 0) floor removed|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("greatest(toInt64(${length(var.web_hosts)}) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))), 0) AS value", "toInt64(${length(var.web_hosts)}) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))) AS value", 1)'
  'm3b|tf|toInt64 casts removed|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("greatest(toInt64(${length(var.web_hosts)}) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))), 0) AS value", "greatest(${length(var.web_hosts)} - count(DISTINCT JSONExtractString(raw, \x27host_name\x27)), 0) AS value", 1)'
  'ha|tf|harness (a): the roster literal kept, count(DISTINCT dropped|i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + s[i:].replace("greatest(toInt64(${length(var.web_hosts)}) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))), 0) AS value", "greatest(toInt64(${length(var.web_hosts)}) - toInt64(count(JSONExtractString(raw, \x27host_name\x27))), 0) AS value", 1)'
  'm4|wf|the alert -target line deleted|import re; s = re.sub(r"\n[ \t]*-target=logtail_exploration_alert\.webhook_tls_probe_silent[^\n]*", "", s, count=1)'
  'm5|tf|zero blocks (both renamed)|s = s.replace("\"logtail_exploration\" \"webhook_tls_probe_silent\"", "\"logtail_exploration\" \"webhook_tls_probe_quiet\"", 1).replace("\"logtail_exploration_alert\" \"webhook_tls_probe_silent\"", "\"logtail_exploration_alert\" \"webhook_tls_probe_quiet\"", 1)'
  'mh2|tf|the SQL local emptied (suite precondition)|import re; s = re.sub(r"(webhook_tls_probe_silent_sql = <{2}-SQL\n).*?(\n\s*SQL\n)", r"\1\2", s, count=1, flags=re.S)'
  'm7a|tf|the host_name IN roster conjunct dropped (CTO D5)|import re; i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + re.sub(r"\n[ ]*AND JSONExtractString\(raw, \x27host_name\x27\) IN \([^\n]*", "", s[i:], count=1)'
  'm7b|tf|the IN list hard-coded to the two live names|import re; i = s.index("webhook_tls_probe_silent_sql = "); s = s[:i] + re.sub(r"(AND JSONExtractString\(raw, \x27host_name\x27\) IN \()[^\n]*", lambda m: m.group(1) + "\x27soleur-web-platform\x27, \x27soleur-web-2\x27)", s[i:], count=1)'
  'm7c|tf|the IN list built from keys(var.web_hosts), not the server names|i = s.index("webhook_tls_roster_in "); s = s[:i] + s[i:].replace("values(local.web_host_name)", "keys(var.web_hosts)", 1)'
)
for _m in "${_G2M[@]}"; do
  IFS='|' read -r _mn _mf _md _me <<<"$_m"
  cases=$((cases + 1))
  if [[ "$_mf" == wf ]]; then _mok() { _g2 "$ALERTS" "$TMP/g2-$_mn.wf"; }; else _mok() { _g2 "$TMP/g2-$_mn.tf"; }; fi
  if _g2mut "$_mn" "$_mf" "$_me" 2>/dev/null && ! _mok; then pass
  else fail "T4 Guard 2 mutation $_mn ($_md) did not land or was not caught"; fi
done
# CTO D5 server.tf side: the roster g2.py models must be the hcloud server names. A mutated COPY of server.tf (via
# G2_SERVER_TF) must red g2 on the real alerts file.
declare -a _G2S=(
  'sv1|the web-1 name in local.web_host_name changed|s = s.replace("k => k == \"web-1\" ? \"soleur-web-platform\" :", "k => k == \"web-1\" ? \"soleur-web-1\" :", 1)'
  'sv2|hcloud_server.web name no longer read from the local|s = s.replace("  name        = local.web_host_name[each.key]\n", "  name        = \"soleur-${each.key}\"\n", 1)'
)
for _m in "${_G2S[@]}"; do
  IFS='|' read -r _mn _md _me <<<"$_m"
  cases=$((cases + 1))
  if python3 - "$G2_SERVER_TF" "$TMP/g2s-$_mn.tf" "$_me" <<'PY' 2>/dev/null && ! G2_SERVER_TF="$TMP/g2s-$_mn.tf" _g2 "$ALERTS"; then pass
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old, "mutation did not land"
open(sys.argv[2], "w").write(s)
PY
  else fail "T4 Guard 2 server.tf mutation $_mn ($_md) did not land or was not caught"; fi
done
# Row 6, second member: a compliant duplicate alert plus its target lines, while the FIRST alert is mutated per m1a.
cases=$((cases + 1))
if _g2mut m6 tf 'i = s.index('"'$_ALB'"'); j = s.index("\n}\n", i) + 3; blk = s[i:j]; dup = blk.replace("\"webhook_tls_probe_silent\"", "\"webhook_tls_probe_silent_dup\"", 1).replace("logtail_exploration.webhook_tls_probe_silent.id", "logtail_exploration.webhook_tls_probe_silent_dup.id", 1); s = s[:i] + blk.replace("operator            = \"higher_than\"", "operator            = \"lower_than\"", 1) + dup + s[j:]' 2>/dev/null \
   && ! _g2 "$TMP/g2-m6.tf"; then pass
else fail "T4 Guard 2 row 6: a compliant duplicate must not mask a mutated first alert"; fi
# H1 must-PASS: the SQL reflowed onto one line with extra spaces, and the alert's attribute order shuffled.
cases=$((cases + 1))
if _g2mut h1 tf 'import re; m = re.search(r"(webhook_tls_probe_silent_sql = <{2}-SQL\n)(.*?)(\n\s*SQL\n)", s, re.S); s = s[:m.start(2)] + "    " + re.sub(r"\s+", "   ", m.group(2).strip()) + s[m.end(2):]; i = s.index('"'$_ALB'"'); s = s[:i] + s[i:].replace("  operator            = \"higher_than\"\n  value               = 0\n", "  value               = 0\n  operator            = \"higher_than\"\n", 1)' 2>/dev/null \
   && _g2 "$TMP/g2-h1.tf"; then pass
else fail "T4 Guard 2 H1: reflowed SQL and shuffled attributes must still pass"; fi

# Guard 2 F4 (#14073 review, test-design F4): the probe_silent rows above read TAG and the marker from the emitter, so a
# renamed LOG_TAG or health marker in a COPY of soleur-webhook-tls.sh must red the probe_silent checker.
_shmut() { # <name> <python edit of s> -> $TMP/sh-<name>.sh, the mutant must differ from the real script.
  python3 - "$SCRIPT" "$TMP/sh-$1.sh" "$2" <<'PY'
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old, "mutation did not land"
open(sys.argv[2], "w").write(s)
PY
}
_g2red() { # <emitter mutant> <expected message substring>: g2 must fail on the real tf/workflow, with that message
  local _o; _o=$(python3 "$TMP/g2.py" "$ALERTS" "$APPLYWF" "$1" 2>&1) && return 1
  [[ "$_o" == *"$2"* ]]
}
# The tag mutant must parse (markers() reads the new tag) and red g2 on the SYSLOG_IDENTIFIER mismatch itself, not on the
# LOG_TAG shape check (#14073 fix round 2, test-design N4).
cases=$((cases + 1))
if _shmut tag 's = s.replace("\nLOG_TAG=\"webhook-tls-health\"\n", "\nLOG_TAG=\"webhook-tls-health-v2\"\n", 1)' 2>/dev/null \
   && [[ "$(cd "$TMP" && python3 -c 'import sys; from wtls_markers import markers; print(markers(sys.argv[1])[0])' "$TMP/sh-tag.sh" 2>&1)" == "webhook-tls-health-v2" ]] \
   && _g2red "$TMP/sh-tag.sh" "SYSLOG_IDENTIFIER must equal"; then pass
else fail "T4 Guard 2 F4: LOG_TAG renamed in soleur-webhook-tls.sh must red the probe_silent checker (its SYSLOG_IDENTIFIER no longer matches)"; fi
cases=$((cases + 1))
if _shmut mark 'import re; s = re.sub(r"(?m)^(logger -t \"\$LOG_TAG\" \")([A-Z][A-Z0-9_]+) ", r"\1\2_V2 ", s, count=1)' 2>/dev/null \
   && ! _g2 "$ALERTS" "$APPLYWF" "$TMP/sh-mark.sh"; then pass
else fail "T4 Guard 2 F4: the health marker renamed in soleur-webhook-tls.sh must red the probe_silent checker (its startsWith anchor no longer matches)"; fi
# A second LOG_TAG= line of another shape (unquoted, after the literal) changes the emitted identifier while the literal
# stays: markers() must refuse it on the line count (#14073 escalated review, test-design F2).
cases=$((cases + 1))
if _shmut tag2 's = s.replace("\nLOG_TAG=\"webhook-tls-health\"\n", "\nLOG_TAG=\"webhook-tls-health\"\nLOG_TAG=webhook-tls-health-v2\n", 1)' 2>/dev/null \
   && _g2red "$TMP/sh-tag2.sh" "expected exactly one LOG_TAG= line"; then pass
else fail "T4 Guard 2 F4: a second LOG_TAG= assignment in soleur-webhook-tls.sh must red markers() on the line count"; fi
# Run-time binding (#14073 escalated review 2): T3e ran the REAL probe with a stub logger that records its argv. Exactly
# one `-t <tag> SOLEUR_WEBHOOK_TLS_HEALTH ` entry must be in that log, and its tag and marker must be what markers()
# reads from the script text, so a tag the text pre-filter misreads (reassigned in a shape it does not see) reds here.
cases=$((cases + 1))
if python3 - "$TMP" "$SCRIPT" "$TMP/t3e-logger.log" <<'PY' >/dev/null 2>&1; then pass
import re, sys
sys.path.insert(0, sys.argv[1])
from wtls_markers import markers
TAG, H, _ = markers(sys.argv[2])
log = open(sys.argv[3]).read()
ent = re.findall(r'^-t (\S+) (SOLEUR_WEBHOOK_TLS_HEALTH) ', log, re.M)
assert len(ent) == 1, f"T3e's logger log must hold exactly one -t <tag> SOLEUR_WEBHOOK_TLS_HEALTH entry, got {ent!r}"
assert ent[0][0] == TAG and ent[0][1] + ' ' == H, f"emitted tag/marker {ent[0]!r} != markers() {(TAG, H)!r}"
PY
else fail "T4 Guard 2 run-time binding: T3e's emitted -t tag and health marker must equal markers() (log: $(head -c 300 "$TMP/t3e-logger.log" 2>/dev/null))"; fi

# T4c (#14081 PR 2a Edit 6, CTO C6): tls_self_signed_cert.webhook_tls's lifecycle carries a postcondition whose
# condition reads var.web_hosts and contains(self.ip_addresses, ...), next to ignore_changes = [ip_addresses]. The
# ignore_changes hides SAN drift; the postcondition refuses, at plan time, a roster private_ip missing from the stored
# cert (a scratch terraform_data and tls_self_signed_cert repro measured it evaluated on a no-op plan, with self = the
# prior state; see mutation-evidence-ws-d.md). Comment-stripped by hcl_strip (`#`, `//` and `/* */`, TD-8), so a
# commented-out postcondition reds in every HCL comment form (mutants pcc, pcs, pcb).
cat >"$TMP/g2p.py" <<'PY'
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[0])))
from wtls_markers import hcl_strip
tf = open(sys.argv[1]).read()
src = hcl_strip(tf)  # TD-8: `#`, `//` and `/* */` comments, so a block-commented postcondition reds
def body(text, start):
    i = text.index('{', start) + 1; j = i; d = 1
    while d and j < len(text):
        d += {'{': 1, '}': -1}.get(text[j], 0); j += 1
    return text[i:j - 1]
m = re.search(r'^resource "tls_self_signed_cert" "webhook_tls" \{', src, re.M)
assert m, "tls_self_signed_cert.webhook_tls not found"
lms = list(re.finditer(r'^\s*lifecycle\s*\{', body(src, m.start()), re.M))
assert len(lms) == 1, f"expected one lifecycle block in the cert, got {len(lms)}"
lc = body(body(src, m.start()), lms[0].start())
assert re.search(r'^\s*ignore_changes\s*=\s*\[\s*ip_addresses\s*\]', lc, re.M), "the cert lifecycle must keep ignore_changes = [ip_addresses]"
pcs = [body(lc, p.start()) for p in re.finditer(r'^\s*postcondition\s*\{', lc, re.M)]
assert pcs, "the cert lifecycle must carry a postcondition (ignore_changes = [ip_addresses] hides SAN drift)"
# TD-3 (#14081 PR 2a review): the condition's MEANING, not only its tokens. It must be exactly
# alltrue([for <h> in values(var.web_hosts) : contains(self.ip_addresses, <h>.private_ip)]): every roster private_ip in
# the stored SANs. anytrue( (one host suffices) and any || (a `|| true` inside or outside the for) are refused by name.
ALL = r'alltrue\(\s*\[\s*for\s+(\w+)\s+in\s+values\(\s*var\.web_hosts\s*\)\s*:\s*contains\(\s*self\.ip_addresses\s*,\s*\1\.private_ip\s*\)\s*\]\s*\)'
def ok(p):
    c = re.search(r'^\s*condition\s*=\s*(.+?)\s*$', p, re.M)
    if not c: return False
    cond = c.group(1)
    assert 'anytrue(' not in cond, f"the SAN postcondition must not use anytrue( (one roster host in the SANs would pass): {cond!r}"
    assert '||' not in cond, f"the SAN postcondition must not contain || (a `|| true` disarms it): {cond!r}"
    return bool(re.fullmatch(ALL, cond)) and bool(re.search(r'^\s*error_message\s*=\s*"', p, re.M))
assert any(ok(p) for p in pcs), "a postcondition condition must be alltrue([for h in values(var.web_hosts) : contains(self.ip_addresses, h.private_ip)]), with an error_message"
PY
_g2p() { python3 "$TMP/g2p.py" "$1" >/dev/null 2>&1; }
cases=$((cases + 1))
if _g2p "$TF"; then pass
else fail "T4c (Edit 6): the webhook_tls cert SAN postcondition check failed: $(python3 "$TMP/g2p.py" "$TF" 2>&1 | tail -1)"; fi
_pcmut() { # <name> <python edit of s> -> $TMP/pc-<name>.tf; the mutant must differ from webhook-tls.tf
  python3 - "$TF" "$TMP/pc-$1.tf" "$2" <<'PY'
import re, sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old, "mutation did not land"
open(sys.argv[2], "w").write(s)
PY
}
declare -a _PCM=(
  'pcd|the postcondition deleted|s = re.sub(r"\n    postcondition \{\n.*?\n    \}\n", "\n", s, count=1, flags=re.S)'
  'pcc|the postcondition commented out|m = re.search(r"\n    postcondition \{\n.*?\n    \}\n", s, re.S); s = s[:m.start()] + "\n" + "\n".join("    # " + l.strip() for l in m.group(0).strip("\n").split("\n")) + "\n" + s[m.end():]'
  'pca|alltrue( turned into anytrue( (TD-3)|s = s.replace("condition     = alltrue([for h in values(var.web_hosts)", "condition     = anytrue([for h in values(var.web_hosts)", 1)'
  'pco|a \x7c\x7c true inside the for-expression (TD-3)|s = s.replace("contains(self.ip_addresses, h.private_ip)])", "contains(self.ip_addresses, h.private_ip) \x7c\x7c true])", 1)'
  'pct|a \x7c\x7c true after the alltrue (TD-3)|s = s.replace("contains(self.ip_addresses, h.private_ip)])", "contains(self.ip_addresses, h.private_ip)]) \x7c\x7c true", 1)'
  'pcb|the postcondition wrapped in a /* */ block comment (TD-8)|m = re.search(r"\n    postcondition \{\n.*?\n    \}\n", s, re.S); s = s[:m.start()] + "\n    /*" + m.group(0) + "    */\n" + s[m.end():]'
  'pcs|the postcondition commented out with // (TD-8)|m = re.search(r"\n    postcondition \{\n.*?\n    \}\n", s, re.S); s = s[:m.start()] + "\n" + "\n".join("    // " + l.strip() for l in m.group(0).strip("\n").split("\n")) + "\n" + s[m.end():]'
)
for _m in "${_PCM[@]}"; do
  IFS='|' read -r _mn _md _me <<<"$_m"
  cases=$((cases + 1))
  if _pcmut "$_mn" "$_me" 2>/dev/null && ! _g2p "$TMP/pc-$_mn.tf"; then pass
  else fail "T4c mutation $_mn ($_md) did not land or was not caught"; fi
done

# Guard 2b (#14073 review round Q1, CTO ruling R3): webhook_tls_peer_absent, the standing check that pages when NO tunnel
# connector holder other than the terminator host reaches the :9443 terminator (value toInt64((t1 + ... + tN) = N)).
# CONTRACT: g6.py is a hand model of Terraform's render, NOT Terraform. This suite never compares it to `terraform
# console` or a plan. What it models: the terminator IP (a regex() capture over local.tunnel_origin_deploy, on the
# synthesized origins https://10.0.1.21:9443 and, the partial revert's shape, http://10.0.1.21:9000); the holder IP list
# (bastion -> local.bastion_private_ip, else var.web_hosts[k].private_ip; set semantics, sorted) and its `if ip != <terminator>` filter; the per-IP regex list
# (<v> or replace(<v>, "a", "b") with a literal pattern); the per-holder term template (its ${<v>} interpolations,
# same two forms); the sum local (join, whose separator must be exactly " + "); N (length of the holder list); and
# the value template, where only ${local.webhook_tls_peer_absent_sum} and ${local.webhook_tls_peer_holder_count} may
# be interpolated and the no-holder constant must be toInt64(0). It then EVALUATES the rendered SQL: the WHERE
# conjuncts on synthesized health rows, the value expression with the operator it parses (= N, >= 1, ...; none means
# the bare sum), and each per-holder regex on sample peer_sessions strings.
# FAILS CLOSED: a var./local. reference it does not model, a backslash or %{ in a template, a regex replace(), an
# unrecognized term, value or WHERE shape, or a ${...} left unrendered is an assertion failure, never a pass.
# RESIDUALS: Terraform's escapes, its other functions and HCL precedence are not executed; ClickHouse is modelled in
# Python (re.search for RE2 match(), Python ints for toInt64); Better Stack's evaluation (confirmation_period,
# treat_as_zero) is not exercised. Tag and marker come from soleur-webhook-tls.sh (as in Guard 2), the runbook anchor
# must resolve to a heading, and both -target lines must exist.
RUNBOOK="$DIR/../../../knowledge-base/engineering/operations/runbooks/betterstack-log-query.md"
cat >"$TMP/g6.py" <<'PY'
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[0])))
from wtls_markers import markers
tf = open(sys.argv[1]).read(); wf = open(sys.argv[2]).read(); rb = open(sys.argv[4]).read()
TAG, H, sh = markers(sys.argv[3])
N = 'webhook_tls_peer_absent'
assert re.search(r'^logger -t "\$LOG_TAG" "[^"\n]* peer_sessions=\$peer_sessions[ "]', sh, re.M), "the health line must carry peer_sessions=$peer_sessions as a space-separated field"
src = '\n'.join(re.sub(r'^\s*#.*$', '', l) for l in tf.split('\n'))
def local(name):
    m = re.findall(r'^[ \t]*%s[ \t]*=[ \t]*(.+?)[ \t]*$' % name, src, re.M)
    assert len(m) == 1, f"local {name}: expected exactly one assignment, got {len(m)}"
    return m[0]
def block(kind):
    m = [x for x in re.finditer(r'^resource "%s" "%s" \{' % (kind, N), src, re.M)]
    assert len(m) == 1, f"expected exactly one {kind}.{N}, got {len(m)}"
    i = m[0].end(); d = 1
    while d and i < len(src):
        d += {'{': 1, '}': -1}.get(src[i], 0); i += 1
    return src[m[0].end():i - 1]
def attr(body, k):
    m = re.search(r'^\s*%s\s*=\s*(.+?)\s*$' % k, body, re.M); return m.group(1) if m else None
# 1. the terminator IP and the holder list, evaluated (synthesized origin: the terminator host is 10.0.1.21).
ORIGIN = 'https://10.0.1.21:9443'
om = re.fullmatch(r'regex\("([^"\\]*)", local\.tunnel_origin_deploy\)\[(\d+)\]', local('webhook_tls_terminator_ip'))
assert om, "webhook_tls_terminator_ip must be regex(\"<pattern, no escapes>\", local.tunnel_origin_deploy)[i]"
def termip(origin):
    # Terraform regex() with capture groups returns the list of captures (an error when nothing matches).
    mm = re.search(om.group(1), origin)
    assert mm and mm.groups(), f"webhook_tls_terminator_ip: the pattern must match {origin!r} and capture the host"
    i = int(om.group(2)); return mm.groups()[i] if i < len(mm.groups()) else None
TERMIP = termip(ORIGIN)
assert termip('http://10.0.1.21:9000') == '10.0.1.21', "webhook_tls_terminator_ip must read the host of an http:// origin too (the partial revert's)"
am = re.fullmatch(r'\[for (\w+) in var\.tunnel_connector_holders : (.+?)(?: if (.+))?\]', local('webhook_tls_holder_all_ips'))
assert am, "webhook_tls_holder_all_ips must be [for k in var.tunnel_connector_holders : <ip> (if <filter>)]"
kv, val, kcond = am.groups()
hm = re.fullmatch(r'sort\(\[for (\w+) in local\.webhook_tls_holder_all_ips : (\w+) if (.+)\]\)', local('webhook_tls_peer_holder_ips'))
assert hm and hm.group(1) == hm.group(2), "webhook_tls_peer_holder_ips must be sort([for ip in local.webhook_tls_holder_all_ips : ip if <filter>])"
fv, cond = hm.group(1), hm.group(3)
def py(e):
    e = e.replace('local.bastion_private_ip', 'BASTION').replace('local.webhook_tls_terminator_ip', 'TERMIP')
    e = re.sub(r'var\.web_hosts\[%s\]\.private_ip' % kv, 'WEB[%s]' % kv, e)
    e = e.replace('&&', ' and ').replace('||', ' or ')
    e = re.sub(r'!(?!=)', ' not ', e)
    t = re.fullmatch(r'(.+?)\?(.+?):(.+)', e)
    if t: e = '((%s) if (%s) else (%s))' % (t.group(2), t.group(1), t.group(3))
    assert not re.search(r'\b(var|local)\.', e), f"holder expression references something this renderer does not model: {e!r}"
    return e
f_val = eval('lambda %s, BASTION, WEB: %s' % (kv, py(val)))
f_kcond = eval('lambda %s: %s' % (kv, py(kcond))) if kcond else (lambda k: True)
f_cond = eval('lambda %s, TERMIP: %s' % (fv, py(cond)))
def holder_ips(holders, web, bastion):
    return sorted(ip for ip in (f_val(k, bastion, web) for k in holders if f_kcond(k)) if f_cond(ip, TERMIP))
# 2. the per-IP regex, the per-holder term and the join, rendered.
def apply_expr(x, v, value):
    x = x.strip()
    if x == v: return value
    r = re.fullmatch(r'replace\(%s,\s*"([^"]*)",\s*"([^"]*)"\)' % v, x)
    assert r and not r.group(1).startswith('/'), f"unsupported expression {x!r} (only {v} or replace({v}, \"a\", \"b\") is modelled)"
    return value.replace(r.group(1), r.group(2))
rm = re.fullmatch(r'\[for (\w+) in local\.webhook_tls_peer_holder_ips : (.+)\]', local('webhook_tls_peer_holder_res'))
assert rm, "webhook_tls_peer_holder_res must be [for ip in local.webhook_tls_peer_holder_ips : <expr>]"
tm = re.fullmatch(r'\[for (\w+) in local\.webhook_tls_peer_holder_res : "(.*)"\]', local('webhook_tls_peer_absent_terms'))
assert tm, "webhook_tls_peer_absent_terms must be [for re in local.webhook_tls_peer_holder_res : \"<term>\"]"
iv, tmpl = tm.groups()
assert '\\' not in tmpl and '%{' not in tmpl, "the term template must hold no escapes or directives (the renderer reads it literally)"
def render_term(ip):
    rx = apply_expr(rm.group(2), rm.group(1), ip)
    return re.sub(r'\$\{([^}]*)\}', lambda mm: apply_expr(mm.group(1), iv, rx), tmpl)
sm = re.fullmatch(r'join\("([^"]*)", local\.webhook_tls_peer_absent_terms\)', local('webhook_tls_peer_absent_sum'))
assert sm, "webhook_tls_peer_absent_sum must be join(sep, local.webhook_tls_peer_absent_terms)"
sep = sm.group(1)
assert sep == ' + ', f'the per-holder terms must be joined by " + " inside (...) = N (summed), got {sep!r}'
assert re.fullmatch(r'length\(local\.(webhook_tls_peer_holder_ips|webhook_tls_peer_absent_terms)\)', local('webhook_tls_peer_holder_count')), "webhook_tls_peer_holder_count must be length(local.webhook_tls_peer_holder_ips): N, the number of watched holders"
vm = re.fullmatch(r'(?:local\.webhook_tls_peer_holder_count|length\(local\.webhook_tls_peer_absent_terms\)) > 0 \? "(.*)" : "([^"]*)"', local('webhook_tls_peer_absent_value'))
assert vm, 'webhook_tls_peer_absent_value must be <N> > 0 ? "<expression over the sum and N>" : "<constant>"'
vtmpl, empty = vm.groups()
assert empty == 'toInt64(0)', f"no holder to watch: the constant must be toInt64(0), got {empty!r}"
assert '\\' not in vtmpl and '%{' not in vtmpl, "the value template must hold no escapes or directives (the renderer reads it literally)"
def render_value(terms):
    if not terms: return empty
    def sub(mm):
        x = mm.group(1).strip()
        if x == 'local.webhook_tls_peer_absent_sum': return sep.join(terms)
        if x == 'local.webhook_tls_peer_holder_count': return str(len(terms))
        raise AssertionError(f"the value template interpolates something this renderer does not model: {x!r}")
    return re.sub(r'\$\{([^}]*)\}', sub, vtmpl)
hd = re.findall(r'^\s*webhook_tls_peer_absent_sql\s*=\s*<<-?SQL\n(.*?)\n\s*SQL\s*$', tf, re.S | re.M)
assert len(hd) == 1 and hd[0].strip(), "webhook_tls_peer_absent_sql heredoc missing or empty (suite precondition)"
ex = block('logtail_exploration'); al = block('logtail_exploration_alert')
assert attr(ex, 'sql_query') == 'replace(trimspace(local.webhook_tls_peer_absent_sql), "/\\\\s+/", " ")', f"exploration sql_query must flatten local.webhook_tls_peer_absent_sql, got {attr(ex, 'sql_query')}"
assert attr(ex, 'name') == '"soleur-webhook-tls-peer-absent-prd"' and attr(ex, 'values') == '[local.vector_prd_source_id]', "exploration name / source"
def render_sql(ips):
    terms = [render_term(ip) for ip in ips]
    v = render_value(terms)
    s = hd[0].replace('${local.webhook_tls_peer_absent_value}', v)
    assert '${' not in s, "unrendered interpolation left in the SQL"
    return re.sub(r'\s+', ' ', s.strip())
TERM = r"toInt64\(countIf\(match\(JSONExtractString\(raw, 'message'\), '([^']*)'\)\) = 0\)"
def compile_sql(flat):
    m = re.fullmatch(r"SELECT toDateTime\(\{\{end_time\}\}\) AS time, (.+) AS value FROM \{\{source\}\} WHERE dt BETWEEN \{\{start_time\}\} AND \{\{end_time\}\} AND (.+)", flat)
    assert m, f"rendered SQL shape: {flat[:160]!r}"
    vexpr, where = m.groups()
    lits = set(); preds = []
    for c in where.split(' AND '):
        m1 = re.fullmatch(r"JSONExtractString\(raw, '(\w+)'\) = '([^']*)'", c)
        m2 = re.fullmatch(r"startsWith\(JSONExtractString\(raw, '(\w+)'\), '([^']*)'\)", c)
        if m1: lits.add(('=',) + m1.groups()); preds.append(lambda r, k=m1.group(1), v=m1.group(2): r.get(k) == v)
        elif m2: lits.add(('startsWith',) + m2.groups()); preds.append(lambda r, k=m2.group(1), v=m2.group(2): r.get(k, '').startswith(v))
        else: raise AssertionError(f"unrecognized WHERE conjunct {c!r}")
    want = {('=', 'SYSLOG_IDENTIFIER', TAG), ('=', 'host_name', 'soleur-web-platform'), ('startsWith', 'message', H)}
    assert lits == want, f"WHERE must be exactly LOG_TAG {TAG!r}, host soleur-web-platform and the marker {H!r} from soleur-webhook-tls.sh, got {sorted(lits)}"
    rxs = []
    cm = re.fullmatch(r'toInt64\((\d+)\)', vexpr)
    if cm:
        combine = lambda absent, c=int(cm.group(1)): c
    else:
        em = re.fullmatch(r'toInt64\(\((.+)\)(?: (=|!=|>=|<=|>|<) (\d+))?\)', vexpr)
        assert em, f"value expression shape {vexpr[:160]!r} (expected toInt64((t1 + ... + tN) = N) or toInt64(<n>))"
        inner, op, n = em.groups()
        for t in inner.split(' + '):
            tmatch = re.fullmatch(TERM, t)
            assert tmatch, f"term shape {t!r}"
            rxs.append(tmatch.group(1))
        ops = {'=': lambda a, b: a == b, '!=': lambda a, b: a != b, '>=': lambda a, b: a >= b,
               '<=': lambda a, b: a <= b, '>': lambda a, b: a > b, '<': lambda a, b: a < b}
        combine = (lambda absent: int(ops[op](absent, int(n)))) if op else (lambda absent: absent)
    def value(rows):
        rows = [r for r in rows if all(p(r) for p in preds)]
        return combine(sum(1 for rx in rxs if not any(re.search(rx, r['message']) for r in rows)))
    return rxs, value
WEB = {'web-4': '10.0.1.21', 'web-3': '10.0.1.12'}; BAST = '10.0.1.70'
ips = holder_ips({'web-4', 'web-3', 'bastion'}, WEB, BAST)
rxs, value = compile_sql(render_sql(ips))
def hits(tok): return [rx for rx in rxs if re.search(rx, H + 'unit=active peer_sessions=' + tok + ' self_sessions=3')]
# (a) every holder but the terminator host is in the rendered SQL, (c) the terminator host is not.
for k, ip in (('web-3', '10.0.1.12'), ('bastion', BAST)):
    assert len(hits(ip + ':1')) == 1, f"(a) holder {k} {ip} missing from the rendered SQL (holders web-4 = terminator, web-3, bastion)"
assert not hits('10.0.1.21:5'), "(c) the terminator host (10.0.1.21) must be excluded: its connector is indistinguishable from the self-probe"
assert len(rxs) == 2, f"(a/c) expected one term per non-terminator holder (2), got {len(rxs)}"
assert TERMIP == '10.0.1.21', f"the terminator IP must be the host of local.tunnel_origin_deploy (10.0.1.21 for {ORIGIN}), got {TERMIP!r}"
assert holder_ips({'web-2'}, {'web-2': '10.0.1.11'}, BAST) == ['10.0.1.11'], "a lone web-2 holder renders its own IP"
assert compile_sql(render_sql(holder_ips({'web-4'}, WEB, BAST)))[0] == [], "the terminator host alone leaves nothing to watch (constant value)"
assert compile_sql(render_sql([]))[1]([]) == 0, "no holders: the constant reads 0"
# the value over synthesized windows (holders web-3 10.0.1.12 and bastion 10.0.1.70): 1 only when EVERY holder is absent.
def row(msg, tag=TAG, host='soleur-web-platform'): return {'SYSLOG_IDENTIFIER': tag, 'host_name': host, 'message': msg}
def hrow(peers): return row(H + 'unit=active bind=10.0.1.21:9443 tls13_ok=1 peer_sessions=' + peers + ' self_sessions=3')
cases = [
    ([hrow('10.0.1.12:2,10.0.1.70:1')], 0, '2 holders, both present'),
    ([hrow('10.0.1.12:1'), hrow('10.0.1.70:4')], 0, '2 holders present in different rows (union across rows)'),
    ([hrow('10.0.1.12:2')], 0, '2 holders, one absent (bastion): no page (ruling R3)'),
    ([hrow('10.0.1.70:3')], 0, '2 holders, one absent (web-3): no page (ruling R3)'),
    ([hrow('none')], 1, '2 holders, both absent: pages'),
    ([hrow('none'), hrow('err')], 1, 'none / err read as absent'),
    ([], 1, 'a dark window reads every holder absent'),
    ([hrow('10.0.1.121:4')], 1, '10.0.1.121 must not satisfy holder 10.0.1.12'),
    ([hrow('10.0.1.12:0')], 1, 'a zero count is not a session'),
    ([row(H + 'unit=active bind=10.0.1.12:9443 peer_sessions=none self_sessions=3')], 1, 'an IP in another field does not count'),
    ([row('SOLEUR_WEBHOOK_TLS_REFUSED reason=x peer_sessions=10.0.1.12:1,10.0.1.70:1')], 1, 'a refusal row does not count'),
    ([row(H + 'peer_sessions=10.0.1.12:1,10.0.1.70:1', host='soleur-web-2')], 1, 'another host does not count'),
    ([row(H + 'peer_sessions=10.0.1.12:1,10.0.1.70:1', tag='doppler')], 1, 'another identifier does not count'),
]
for rows, want, what in cases:
    assert value(rows) == want, f"value: {what}: want {want}, got {value(rows)}"
# one watched holder (web-3; web-4 is the terminator): the value is that holder's own term.
ips1 = holder_ips({'web-4', 'web-3'}, WEB, BAST)
assert ips1 == ['10.0.1.12'], f"holders web-4 (terminator) + web-3 must watch only 10.0.1.12, got {ips1}"
value1 = compile_sql(render_sql(ips1))[1]
assert value1([hrow('10.0.1.70:1')]) == 1, "value: 1 holder, absent: pages"
assert value1([hrow('10.0.1.12:1')]) == 0, "value: 1 holder, present: 0"
# (b) the regex itself, for holder 10.0.1.1, on sample strings.
rx = re.fullmatch(TERM, render_term('10.0.1.1')).group(1)
for ok in ('peer_sessions=10.0.1.1:1', 'peer_sessions=10.0.1.0:2,10.0.1.1:12 self_sessions=3', 'peer_sessions=10.0.1.1:3,10.0.1.70:1'):
    assert re.search(rx, H + ok), f"(b) holder 10.0.1.1 must match {ok!r}"
for bad in ('peer_sessions=10.0.1.12:3', 'peer_sessions=110.0.1.1:3', 'peer_sessions=10.0.1.1:0', 'peer_sessions=10.0.1.1:3x',
            'peer_sessions=10.0.111:3', 'bind=10.0.1.1:9443 peer_sessions=none', 'peer_sessions=none self_sessions=10.0.1.1:3'):
    assert not re.search(rx, H + bad), f"(b) holder 10.0.1.1 must NOT match {bad!r} (prefix collision / boundary / escape)"
# 3. the alert, its runbook anchor and the Leg-1 targets.
want = {'operator': '"higher_than"', 'value': '0', 'check_period': '300', 'query_period': '900', 'confirmation_period': '1800',
        'recovery_period': '900', 'on_missing_data': '"treat_as_zero"', 'alert_type': '"threshold"', 'paused': 'false',
        'email': 'true', 'push': 'false', 'call': 'false', 'sms': 'false', 'critical_alert': 'false',
        'name': '"soleur-webhook-tls-peer-absent-prd"', 'exploration_id': f'logtail_exploration.{N}.id'}
for k, v in want.items():
    assert attr(al, k) == v, f"alert {k} must be {v}, got {attr(al, k)}"
assert re.search(r'escalation_target\s*\{[^}]*betterstack_paid_tier', al, re.S), "paid-tier escalation_target shape"
_ic = attr(al, 'incident_cause') or ''
for frag in ('Value 1 = NONE of the watched tunnel connector holders',
             'First check that scheduled-inngest-health ran in the last hour AND its log shows a request reached a connector',
             'a connector that rejected the config push', 'trust anchor does not verify', 'pages only when every holder is absent',
             'one connector still serving :9000 does not page', 'about 55-70 min after the last session',
             'about 26-36 min if Better Stack does not honour confirmation_period', 'never revert on err',
             'A holder swap can page until the new holder', "no process on any watched holder's IP completed a TLS session"):
    assert frag in _ic, f"incident_cause must say {frag!r}"
assert re.search(r'metadata\s*=\s*\{\s*runbook\s*=\s*local\.webhook_tls_peer_runbook_url\s*\}', al, re.S), "metadata.runbook = local.webhook_tls_peer_runbook_url"
um = re.fullmatch(r'"https://github\.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/operations/runbooks/betterstack-log-query\.md#([^"]+)"', local('webhook_tls_peer_runbook_url'))
assert um, "the runbook URL must point at betterstack-log-query.md#<anchor>"
# Headings only outside fenced code: a shell comment inside a ``` or ~~~ block is not a heading on GitHub. An HTML
# comment span (<!-- ... -->) is stripped first (keeping its newlines): a heading inside one does not render.
heads, fence = [], None
rb_nc = re.sub(r'<!--.*?-->', lambda mm: '\n' * mm.group(0).count('\n'), rb, flags=re.S)
for l in rb_nc.split('\n'):
    fm = re.match(r'^[ \t]*(`{3,}|~{3,})', l)
    if fence:
        if fm and fm.group(1)[0] == fence[0] and len(fm.group(1)) >= len(fence) and not l.strip()[len(fm.group(1)):].strip():
            fence = None
    elif fm:
        fence = fm.group(1)
    else:
        hm = re.match(r'^#{1,6} (.+)$', l)
        if hm: heads.append(hm.group(1))
assert fence is None, f"betterstack-log-query.md: an unclosed {fence} fence (every heading after it would be skipped)"
slugs = {re.sub(r'[^\w\- ]', '', h.strip().lower()).replace(' ', '-') for h in heads}
assert um.group(1) in slugs, f"runbook anchor #{um.group(1)} resolves to no heading in betterstack-log-query.md"
for kind in ('logtail_exploration', 'logtail_exploration_alert'):
    assert re.search(r'^\s*-target=%s\.%s(\s|\\|$)' % (kind, N), wf, re.M), f"missing Leg-1 -target={kind}.{N}"
PY
_g6() { python3 "$TMP/g6.py" "${1:-$ALERTS}" "${2:-$APPLYWF}" "${3:-$SCRIPT}" "${4:-$RUNBOOK}" >/dev/null 2>&1; }
cases=$((cases + 1))
if _g6; then pass
else fail "T4b (Guard 2b): webhook_tls_peer_absent check failed: $(python3 "$TMP/g6.py" "$ALERTS" "$APPLYWF" "$SCRIPT" "$RUNBOOK" 2>&1 | tail -1)"; fi
# Mutants, one python edit each (name|file: tf, wf, sh or rb|what|edit). Every one must land and red the checker.
cat >"$TMP/g6mut.txt" <<'MUT'
pa1|tf|(a) a holder dropped from the holder list|s = s.replace(': var.web_hosts[k].private_ip]', ': var.web_hosts[k].private_ip if k != "bastion"]', 1)
pa2|tf|(c) the terminator host no longer excluded (the origin's port read as its IP)|s = s.replace('regex("^[a-z]+://([^:/]+)", local.tunnel_origin_deploy)[0]', 'regex("^[a-z]+://[^:/]+:([0-9]+)", local.tunnel_origin_deploy)[0]', 1)
pa3|tf|(b) the :<n> boundary dropped (10.0.1.1 then matches 10.0.1.12:3)|s = s.replace('${re}:[1-9][0-9]*(,| |$)', '${re}', 1)
pa4|tf|(b) the dot escape dropped|s = s.replace(': replace(ip, ".", "[.]")]', ': ip]', 1)
pa5|tf|(b) the = or , anchor loosened|s = s.replace(' peer_sessions=([^ ]*,)?${', ' peer_sessions=[^ ]*${', 1)
pa6|tf|(b) a zero count accepted|s = s.replace(':[1-9][0-9]*(,| |$)', ':[0-9]+(,| |$)', 1)
pa7|sh|LOG_TAG renamed in soleur-webhook-tls.sh (F4)|import re; s = re.sub(r'(?m)^LOG_TAG="([^"]+)"$', r'LOG_TAG="\1-v2"', s, count=1)
pa8|tf|confirmation_period 1800 -> 0|i = s.index('resource "logtail_exploration_alert" "webhook_tls_peer_absent" {'); s = s[:i] + s[i:].replace('confirmation_period = 1800', 'confirmation_period = 0', 1)
pa9|wf|the alert's -target line deleted|import re; s = re.sub(r'\n[ \t]*-target=logtail_exploration_alert\.webhook_tls_peer_absent[^\n]*', '', s, count=1)
pa10|tf|the runbook anchor misspelled|s = s.replace('#peer_sessions-and-self_sessions-the-tls-path-proof-d12"', '#peer-sessions-and-self-sessions"', 1)
pa11|tf|the terms multiplied, not summed (join " * ")|s = s.replace('join(" + ", local.webhook_tls_peer_absent_terms)', 'join(" * ", local.webhook_tls_peer_absent_terms)', 1)
pa12|tf|the terms joined by AND|s = s.replace('join(" + ", local.webhook_tls_peer_absent_terms)', 'join(" AND ", local.webhook_tls_peer_absent_terms)', 1)
pa13|tf|the no-holder constant toInt64(0) -> toInt64(1)|s = s.replace(': "toInt64(0)"', ': "toInt64(1)"', 1)
pa14|tf|the = N dropped (the bare sum pages on one absent holder)|s = s.replace('}) = ${local.webhook_tls_peer_holder_count})"', '}))"', 1)
pa15|tf|= N replaced by >= 1 (pages on any absent holder)|s = s.replace(') = ${local.webhook_tls_peer_holder_count})"', ') >= 1)"', 1)
pa16|rb|the runbook heading the anchor points at renamed|s = s.replace('### `peer_sessions` and `self_sessions` (the TLS-path proof, D12)', '### `peer_sessions` and `self_sessions` (the TLS-path proof)', 1)
pa17|tf|the anchor pointed at a shell comment inside a fenced code block (not a heading)|s = s.replace('#peer_sessions-and-self_sessions-the-tls-path-proof-d12"', '#last-1h-of-app-logs-mentioning-a-cron-excluding-host-metric-noise"', 1)
pa18|rb|the runbook heading the anchor points at moved inside an HTML comment (it no longer renders)|s = s.replace('### `peer_sessions` and `self_sessions` (the TLS-path proof, D12)\n', '<!--\n### `peer_sessions` and `self_sessions` (the TLS-path proof, D12)\n-->\n', 1)
mh1|tf|the term local renamed (suite precondition)|s = s.replace('webhook_tls_peer_absent_terms = [for', 'webhook_tls_peer_absent_termz = [for', 1)
MUT
_g6mut() { # <name> <kind> <python edit>
  local srcf
  case "$2" in tf) srcf="$ALERTS" ;; wf) srcf="$APPLYWF" ;; sh) srcf="$SCRIPT" ;; rb) srcf="$RUNBOOK" ;; esac
  python3 - "$srcf" "$TMP/g6-$1.$2" "$3" <<'PY'
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old, "mutation did not land"
open(sys.argv[2], "w").write(s)
PY
}
while IFS='|' read -r _mn _mf _md _me; do
  [[ -n "$_mn" ]] || continue
  cases=$((cases + 1))
  case "$_mf" in
    tf) _margs=("$TMP/g6-$_mn.tf") ;;
    wf) _margs=("$ALERTS" "$TMP/g6-$_mn.wf") ;;
    sh) _margs=("$ALERTS" "$APPLYWF" "$TMP/g6-$_mn.sh") ;;
    rb) _margs=("$ALERTS" "$APPLYWF" "$SCRIPT" "$TMP/g6-$_mn.rb") ;;
  esac
  if _g6mut "$_mn" "$_mf" "$_me" 2>/dev/null && ! _g6 "${_margs[@]}"; then pass
  else fail "T4b Guard 2b mutation $_mn ($_md) did not land or was not caught"; fi
done <"$TMP/g6mut.txt"
# mh2: the SQL heredoc emptied must red on g6's own suite precondition, not on a later shape check. (The pattern spells
# the opener <{2}-SQL, as Guard 2's mh2 does, so guard-vacuity-floor's heredoc scanner does not read a heredoc start.)
_g6red() { # <tf> <wf> <sh> <rb> <expected message substring>: g6 must fail, with that message (message last, as _g3red/_g2red)
  local _o; _o=$(python3 "$TMP/g6.py" "${@:1:$#-1}" 2>&1) && return 1
  [[ "$_o" == *"${!#}"* ]]
}
cases=$((cases + 1))
if _g6mut mh2 tf 'import re; s = re.sub(r"(webhook_tls_peer_absent_sql = <{2}-SQL\n).*?(\n[ \t]*SQL\n)", r"\1\2", s, count=1, flags=re.S)' 2>/dev/null \
   && _g6red "$TMP/g6-mh2.tf" "$APPLYWF" "$SCRIPT" "$RUNBOOK" "heredoc missing or empty (suite precondition)"; then pass
else fail "T4b Guard 2b mutation mh2 (the webhook_tls_peer_absent_sql heredoc emptied) did not land or did not red on the suite precondition"; fi
# H1 must-PASS: the bastion ternary inverted and the filter spelled with extra spaces render the same SQL.
cases=$((cases + 1))
if _g6mut h1 tf 's = s.replace('"'"'k == "bastion" ? local.bastion_private_ip : var.web_hosts[k].private_ip]'"'"', '"'"'k != "bastion" ? var.web_hosts[k].private_ip : local.bastion_private_ip]'"'"', 1).replace('"'"'ip if ip != local.webhook_tls_terminator_ip'"'"', '"'"'ip if  ip  !=  local.webhook_tls_terminator_ip'"'"', 1)' 2>/dev/null \
   && _g6 "$TMP/g6-h1.tf"; then pass
else fail "T4b Guard 2b H1: an inverted bastion ternary and a respaced filter must still pass"; fi
# H2 must-PASS: N spelled as length(local.webhook_tls_peer_absent_terms) renders the same SQL.
cases=$((cases + 1))
if _g6mut h2 tf 's = s.replace("webhook_tls_peer_holder_count = length(local.webhook_tls_peer_holder_ips)", "webhook_tls_peer_holder_count = length(local.webhook_tls_peer_absent_terms)", 1)' 2>/dev/null \
   && _g6 "$TMP/g6-h2.tf"; then pass
else fail "T4b Guard 2b H2: N as length(local.webhook_tls_peer_absent_terms) must still pass"; fi
# Holder-verdict traffic grep (#14073 escalated review 2): the runbook's `grep -m1 -E '<pattern>'` in its
# "`peer_sessions` and `self_sessions`" section judges whether a scheduled-inngest-health run reached a connector.
# GitHub prints each step's run: script into the log, so the pattern (READ from the runbook, never copied here) must
# match the workflow source 0 times and must match each synthesized line that only a run which sent a request prints.
INNGEST_WF="$DIR/../../../.github/workflows/scheduled-inngest-health.yml"
cases=$((cases + 1))
_tg_pat="$(python3 - "$RUNBOOK" <<'PY' 2>/dev/null
import re, sys
rb = open(sys.argv[1]).read()
m = re.search(r'^### `peer_sessions` and `self_sessions`[^\n]*\n(.*?)(?=^#{2,3} )', rb, re.S | re.M)
assert m, "section not found"
pats = re.findall(r"grep -m1 -E '([^'\n]+)'", m.group(1))
assert len(pats) == 1, f"expected exactly one grep -m1 -E in the section, got {len(pats)}"
print(pats[0])
PY
)"
_tg_ok=1
[[ -n "$_tg_pat" && -s "$INNGEST_WF" ]] || _tg_ok=0
[[ "$_tg_ok" == 1 && "$(grep -cE -- "$_tg_pat" "$INNGEST_WF")" == 0 ]] || _tg_ok=0
for _tg_line in 'Inngest healthy on attempt 1/3: functions=12' \
  'attempt 2/3: liveness 200 but functions registry EMPTY (cold start) — grace/retry' \
  'expected after cutover: web scheduler QUIESCED since 1765700000 (op=quiesce-web' \
  'attempt 1/3: liveness hook HTTP 503 inngest unreachable: upstream connect error' \
  'attempt 2/3: /v0/gql functions transiently unreachable but /health=200 (inngest-server serving)' \
  'attempt 3/3: liveness probe path unavailable (HTTP 502, not a well-formed down)'; do
  [[ "$_tg_ok" == 1 ]] && grep -qE -- "$_tg_pat" <<<"$_tg_line" || _tg_ok=0
done
# Lines a run that reached no connector prints: a Cloudflare 530, a 000 and a 403 must never count as traffic.
for _tg_line in 'attempt 3/3: liveness probe path unavailable (HTTP 530, not a well-formed down)' \
  'attempt 1/3: liveness probe path unavailable (HTTP 000, not a well-formed down)' \
  'attempt 2/3: liveness probe path unavailable (HTTP 403, not a well-formed down)'; do
  [[ "$_tg_ok" == 1 ]] && ! grep -qE -- "$_tg_pat" <<<"$_tg_line" || _tg_ok=0
done
if [[ "$_tg_ok" == 1 ]]; then pass
else fail "T4b traffic grep: the runbook's holder-verdict pattern must match scheduled-inngest-health.yml 0 times, each synthesized traffic line, and none of the 530/000/403 lines (pattern: ${_tg_pat:-<not extracted>})"; fi

# The 530-only remedy's grep (in the webhook_tls_peer_absent entry) is READ from the runbook: exactly one grep -E
# naming 530, matching the line the workflow's probe_unavailable arm prints for a 530 and 0 lines of its source.
cases=$((cases + 1))
_t5_pat="$(python3 - "$RUNBOOK" <<'PY' 2>/dev/null
import re, sys
pats = [p for p in re.findall(r"grep -E '([^'\n]+)'", open(sys.argv[1]).read()) if '530' in p]
assert len(pats) == 1, f"expected exactly one grep -E naming 530, got {len(pats)}"
print(pats[0])
PY
)"
if [[ -n "$_t5_pat" && -s "$INNGEST_WF" && "$(grep -cE -- "$_t5_pat" "$INNGEST_WF")" == 0 ]] \
  && grep -qE -- "$_t5_pat" <<<'attempt 3/3: liveness probe path unavailable (HTTP 530, not a well-formed down) — deploy-race window' \
  && ! grep -qE -- "$_t5_pat" <<<'attempt 3/3: liveness probe path unavailable (HTTP 502, not a well-formed down)'; then pass
else fail "T4b 530 grep: the runbook's 530-only remedy grep must match the workflow's 530 result line, not a 502, and 0 source lines (pattern: ${_t5_pat:-<not extracted>})"; fi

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

# ── Guard 5: webhook-tls-peer-sessions (#13782 D12, ships in PR 2a) ──
# Property: a peer appears in peer_sessions=<ip>:<n> only when ONE stunnel connection [id] both accepted that
# non-self, non-loopback peer and closed with bytes sent in BOTH directions; self_sessions counts the same for
# the bind IP and loopback; a journal read failure renders err in both fields, never none / 0.
# Fixtures are synthesized stunnel 5.72 journal text. The accept/close shapes follow the measured
# vector-terminator-filter.test.toml (alpine, inngest terminator); the `stunnel 5.72 on ...` banner and the
# systemd Starting/Started and `LOG5[ui]: Configuration successful` lines are synthesized from memory, not
# measured. Both
# the syslog shape (no timestamp) and the foreground-stderr shape (timestamped). In this sandbox the
# terminator binds 10.0.1.12 (self); 10.0.1.13 and 10.0.1.70 are synthesized non-self peers.
G5="$SBX/g5"
assert_fixture_dir "$G5"
mkdir -p "$G5"
_G5_OK='Connection closed: 59 byte(s) sent to TLS, 19 byte(s) sent to socket'

# Row 1: only self and loopback peers, all completed (the false-green must-FAIL row for a self-exclusion bug).
cat > "$G5/r1-self-only.txt" <<LOG
Starting soleur-webhook-tls.service - Soleur deploy webhook TLS 1.3 terminator...
LOG5[ui]: stunnel 5.72 on x86_64-pc-linux-gnu platform
LOG5[ui]: Configuration successful
Started soleur-webhook-tls.service - Soleur deploy webhook TLS 1.3 terminator.
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[0]: s_connect: connected 127.0.0.1:9000
LOG5[0]: Service [webhook] connected remote server from 127.0.0.1:43996
LOG5[0]: $_G5_OK
LOG5[1]: Service [webhook] accepted connection from 127.0.0.1:40200
LOG5[1]: $_G5_OK
2026.12.13 10:00:01 LOG5[2]: Service [webhook] accepted connection from [::1]:40300
2026.12.13 10:00:01 LOG5[2]: $_G5_OK
LOG

# Row 2: a peer accepted, then the handshake is rejected (0 bytes both ways): never counted on accept alone.
cat > "$G5/r2-rejected.txt" <<LOG
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[0]: $_G5_OK
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
LOG3[1]: SSL_accept: ssl/statem/extensions.c:1234: error:0A000416:SSL routines::sslv3 alert certificate unknown
LOG5[1]: Connection reset: 0 byte(s) sent to TLS, 0 byte(s) sent to socket
LOG

# Row 2b: completed sessions closing as reset/closed, closed/reset, and an older build's "sent to SSL" wording.
cat > "$G5/r2b-statuses.txt" <<LOG
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[0]: $_G5_OK
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
LOG5[1]: Connection reset/closed: 120 byte(s) sent to TLS, 240 byte(s) sent to socket
LOG5[2]: Service [webhook] accepted connection from 10.0.1.13:50002
LOG5[2]: Connection closed/reset: 121 byte(s) sent to TLS, 241 byte(s) sent to socket
LOG5[3]: Service [webhook] accepted connection from 10.0.1.13:50003
LOG5[3]: Connection reset: 122 byte(s) sent to SSL, 242 byte(s) sent to socket
LOG

# Row 2c: a stunnel restart inside the window reuses ids; [1] accepted a peer before it and a [1] closes with
# bytes after it, which must never be joined. Startup lines (stunnel banner + systemd) mark the restart.
cat > "$G5/r2c-restart.txt" <<LOG
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[0]: $_G5_OK
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
Stopping soleur-webhook-tls.service - Soleur deploy webhook TLS 1.3 terminator...
Stopped soleur-webhook-tls.service - Soleur deploy webhook TLS 1.3 terminator.
Starting soleur-webhook-tls.service - Soleur deploy webhook TLS 1.3 terminator...
LOG5[ui]: stunnel 5.72 on x86_64-pc-linux-gnu platform
LOG5[ui]: Configuration successful
Started soleur-webhook-tls.service - Soleur deploy webhook TLS 1.3 terminator.
LOG5[1]: Connection closed: 700 byte(s) sent to TLS, 300 byte(s) sent to socket
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40500
LOG5[0]: $_G5_OK
LOG

# Row 2c2: the systemd Started line alone (no stunnel banner in the window) still separates the two [1]s.
cat > "$G5/r2c2-started-only.txt" <<LOG
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
Started soleur-webhook-tls.service - Soleur deploy webhook TLS 1.3 terminator.
LOG5[1]: Connection closed: 700 byte(s) sent to TLS, 300 byte(s) sent to socket
LOG5[2]: Service [webhook] accepted connection from 10.0.1.12:40500
LOG5[2]: $_G5_OK
LOG

# Row 2d: bytes in only ONE direction (upstream accepted but never replied, and the reverse) never count.
cat > "$G5/r2d-one-way.txt" <<LOG
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[0]: $_G5_OK
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
LOG5[1]: Connection closed: 0 byte(s) sent to TLS, 78 byte(s) sent to socket
LOG5[2]: Service [webhook] accepted connection from 10.0.1.70:50002
LOG5[2]: Connection closed: 78 byte(s) sent to TLS, 0 byte(s) sent to socket
LOG

# Row 5: a completed self session, two completed 10.0.1.13 sessions and one completed 10.0.1.70 session, ids
# interleaved (reds if only the first id is inspected or ids are mis-correlated).
cat > "$G5/r5-interleaved.txt" <<LOG
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
LOG5[2]: Service [webhook] accepted connection from 10.0.1.70:50002
LOG5[0]: $_G5_OK
LOG5[3]: Service [webhook] accepted connection from 10.0.1.13:50003
LOG5[2]: Connection closed: 800 byte(s) sent to TLS, 410 byte(s) sent to socket
LOG5[3]: Connection closed: 812 byte(s) sent to TLS, 402 byte(s) sent to socket
LOG5[1]: Connection closed: 805 byte(s) sent to TLS, 399 byte(s) sent to socket
LOG5[4]: Service [webhook] accepted connection from 10.0.1.9:50004
LOG5[4]: Connection closed: 790 byte(s) sent to TLS, 401 byte(s) sent to socket
LOG5[7]: Service [webhook] accepted connection from 10.0.11.2:50007
LOG5[7]: Connection closed: 780 byte(s) sent to TLS, 402 byte(s) sent to socket
LOG

# Row 7: the accept phrase on a line that is not stunnel's accept line must not record a peer.
cat > "$G5/r7-phrase-elsewhere.txt" <<LOG
LOG5[0]: Service [webhook] accepted connection from 10.0.1.12:40100
LOG5[0]: $_G5_OK
LOG5[5]: SSL_accept: peer note: accepted connection from 10.0.1.13:50005
LOG5[5]: Connection closed: 700 byte(s) sent to TLS, 300 byte(s) sent to socket
LOG5[6]: SSL_accept: Service [webhook] accepted connection from 10.0.1.13:50006
LOG5[6]: Connection closed: 700 byte(s) sent to TLS, 300 byte(s) sent to socket
LOG5[8]: Service [webhook] accepted connection from bogus-host:50008
LOG5[8]: Connection closed: 700 byte(s) sent to TLS, 300 byte(s) sent to socket
LOG

# Rows 2c3 / 2c4: each backup restart marker alone (stunnel banner; Configuration successful) separates ids.
cat > "$G5/r2c3-banner-only.txt" <<LOG
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
LOG5[ui]: stunnel 5.72 on x86_64-pc-linux-gnu platform
LOG5[1]: Connection closed: 700 byte(s) sent to TLS, 300 byte(s) sent to socket
LOG5[2]: Service [webhook] accepted connection from 10.0.1.12:40500
LOG5[2]: $_G5_OK
LOG
cat > "$G5/r2c4-config-only.txt" <<LOG
LOG5[1]: Service [webhook] accepted connection from 10.0.1.13:50001
LOG5[ui]: Configuration successful
LOG5[1]: Connection closed: 700 byte(s) sent to TLS, 300 byte(s) sent to socket
LOG5[2]: Service [webhook] accepted connection from 10.0.1.12:40500
LOG5[2]: $_G5_OK
LOG

# Row 6: the host's wording differs from what the parser matches (accept and close both reworded).
cat > "$G5/r6-reworded.txt" <<LOG
LOG5[0]: Service [webhook] took connection from 10.0.1.12:40100
LOG5[0]: Connection finished: 59 byte(s) to TLS, 19 byte(s) to socket
LOG

# H1 (must-PASS non-canonical): extra connected-remote-server line, IPv6-mapped loopback, a close logged before
# its accept, a session duplicated by the syslog + foreground-stderr streams, a LOG3 accept with a suffix (its
# session completes, so the LOG-level match and the ':' strip are both load-bearing), and a completed two-digit id
# [12] placed before id [1] (an id truncated to one digit merges [12] and [1] and loses a session, whichever accept wins).
cat > "$G5/h1-noncanonical.txt" <<LOG
LOG5[12]: Service [webhook] accepted connection from 10.0.1.9:50012
LOG5[12]: Connection closed: 610 byte(s) sent to TLS, 310 byte(s) sent to socket
LOG5[0]: Service [webhook] accepted connection from ::ffff:127.0.0.1:40500
LOG5[0]: Service [webhook] connected remote server from 127.0.0.1:43996
LOG5[0]: $_G5_OK
LOG5[1]: Connection closed: 640 byte(s) sent to TLS, 320 byte(s) sent to socket
LOG5[1]: Service [webhook] accepted connection from 10.0.1.70:50002
LOG5[2]: Service [webhook] accepted connection from 10.0.1.13:50003
2026.12.13 10:00:02 LOG5[2]: Service [webhook] accepted connection from 10.0.1.13:50003
LOG5[2]: Connection closed: 650 byte(s) sent to TLS, 330 byte(s) sent to socket
2026.12.13 10:00:03 LOG5[2]: Connection closed: 650 byte(s) sent to TLS, 330 byte(s) sent to socket
LOG3[4]: Service [webhook] accepted connection from 10.0.1.13:50004: Connection reset by peer (104)
LOG5[4]: Connection reset: 120 byte(s) sent to TLS, 60 byte(s) sent to socket
LOG
: > "$G5/empty.txt"

# g5_run <fixture|FAIL> [script]: one health run; sets G5_LINE / G5_PEERS / G5_SELF / G5_TLS13.
# Returns 90 when no SOLEUR_WEBHOOK_TLS_HEALTH line was captured (the H2 precondition: never grade a blank).
g5_run() {
  local _fx="$1" _scr="${2:-$SCRIPT}" _jfail=0
  [[ "$_fx" == "FAIL" ]] && { _jfail=1; _fx="$G5/empty.txt"; }
  : > "$SBX/logger.log"
  G5_LINE=""; G5_PEERS=""; G5_SELF=""; G5_TLS13=""
  MOCK_JOURNAL="$_fx" MOCK_JOURNAL_FAIL="$_jfail" WTLS_SCRIPT_UNDER_TEST="$_scr" _run_wtls >/dev/null 2>&1 || true
  G5_LINE="$(grep -m1 'SOLEUR_WEBHOOK_TLS_HEALTH' "$SBX/logger.log" || true)"
  [[ -n "$G5_LINE" ]] || return 90
  G5_PEERS="$(sed -n 's/.* peer_sessions=\([^ ]*\).*/\1/p' <<<"$G5_LINE")"
  G5_SELF="$(sed -n 's/.* self_sessions=\([^ ]*\).*/\1/p' <<<"$G5_LINE")"
  G5_TLS13="$(sed -n 's/.* tls13_ok=\([^ ]*\).*/\1/p' <<<"$G5_LINE")"
  return 0
}
# g5_selfcheck: the D12 parser self-check; tls13_ok=1 must carry self_sessions > 0.
g5_selfcheck() { [[ "$G5_TLS13" != 1 ]] || [[ "$G5_SELF" =~ ^[0-9]+$ && "$G5_SELF" -gt 0 ]]; }
g5_expect() {
  local _lbl="$1" _fx="$2" _wp="$3" _ws="$4" _rc=0
  cases=$((cases + 1))
  g5_run "$_fx" || _rc=$?
  if [[ "$_rc" -eq 0 && "$G5_PEERS" == "$_wp" && "$G5_SELF" == "$_ws" ]]; then pass
  else fail "$_lbl: expected peer_sessions=$_wp self_sessions=$_ws (rc=$_rc), got: $G5_LINE"; fi
}
# g5_mutant <label> <exact old text> <new text> <fixture|FAIL> <canonical peers> <canonical self>:
# the mutated script must NOT reproduce the canonical expectation (anchor must occur exactly once).
g5_mutant() {
  local _lbl="$1" _old="$2" _new="$3" _fx="$4" _wp="$5" _ws="$6" _mut="$G5/mutant.sh" _rc=0
  cases=$((cases + 1))
  if ! python3 - "$SCRIPT" "$_mut" "$_old" "$_new" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
if s.count(old) != 1:
    sys.exit(3)
open(dst, "w").write(s.replace(old, new))
PY
  then fail "$_lbl: mutation anchor not found exactly once in soleur-webhook-tls.sh"; return; fi
  g5_run "$_fx" "$_mut" || _rc=$?
  if [[ "$_rc" -eq 0 && ! ( "$G5_PEERS" == "$_wp" && "$G5_SELF" == "$_ws" ) ]]; then pass
  else fail "$_lbl: mutant survived (rc=$_rc): $G5_LINE"; fi
}

g5_expect "G5 row 1 (self + loopback only)" "$G5/r1-self-only.txt" "none" "3"
g5_expect "G5 row 2 (peer accepted, handshake rejected)" "$G5/r2-rejected.txt" "none" "1"
g5_expect "G5 row 2b (reset/closed, closed/reset, sent to SSL)" "$G5/r2b-statuses.txt" "10.0.1.13:3" "1"
g5_expect "G5 row 2c (ids not joined across a restart)" "$G5/r2c-restart.txt" "none" "2"
g5_expect "G5 row 2c2 (systemd Started line alone separates ids)" "$G5/r2c2-started-only.txt" "none" "1"
g5_expect "G5 row 2d (bytes in one direction only)" "$G5/r2d-one-way.txt" "none" "1"
g5_expect "G5 row 4 (journalctl fails -> err, never none/0)" "FAIL" "err" "err"
# Row 5 runs under a collating locale when the host has one (en_US.UTF-8 orders 10.0.11.2 first), so a dropped
# LC_ALL=C on the script's sort goes red; under C/C.UTF-8 only the order-vs-gawk-iteration half is pinned.
_G5_LOC="C.UTF-8"
if grep -qiE '^en_US\.utf-?8$' < <(locale -a 2>/dev/null); then _G5_LOC="en_US.UTF-8"
else printf '[NOTE] webhook-tls G5 row 5: no en_US.UTF-8 locale; the LC_ALL=C half of the sort pin is not exercised\n' >&2; fi
LC_ALL="$_G5_LOC" g5_expect "G5 row 5 (three peers, interleaved ids, C-sorted)" "$G5/r5-interleaved.txt" "10.0.1.13:2,10.0.1.70:1,10.0.1.9:1,10.0.11.2:1" "1"
g5_expect "G5 row 2c3 (stunnel banner alone separates ids)" "$G5/r2c3-banner-only.txt" "none" "1"
g5_expect "G5 row 2c4 (Configuration successful alone separates ids)" "$G5/r2c4-config-only.txt" "none" "1"
g5_expect "G5 row 7 (accept phrase off an accept line, non-IP peer)" "$G5/r7-phrase-elsewhere.txt" "none" "1"
g5_expect "G5 H1 (non-canonical but valid journal)" "$G5/h1-noncanonical.txt" "10.0.1.13:2,10.0.1.70:1,10.0.1.9:1" "1"

# Row 6: reworded journal while tls13_ok=1 renders self_sessions=0 (the script's half), and the test-side
# g5_selfcheck flags it and only it. g5_selfcheck mirrors the runbook's single-row condition, not script code; the
# two-consecutive-rows verdict is applied by the reader and is not modelled here.
cases=$((cases + 1))
_g6_rc=0; g5_run "$G5/r6-reworded.txt" || _g6_rc=$?
_g6_flag=0; g5_selfcheck || _g6_flag=1
_g1_rc=0; g5_run "$G5/r1-self-only.txt" || _g1_rc=$?
_g1_flag=0; g5_selfcheck || _g1_flag=1
if [[ "$_g6_rc" -eq 0 && "$_g1_rc" -eq 0 && "$_g6_flag" -eq 1 && "$_g1_flag" -eq 0 ]]; then pass
else fail "G5 row 6: self-check must flag tls13_ok=1 + self_sessions=0 and pass the healthy row (rc6=$_g6_rc flag6=$_g6_flag rc1=$_g1_rc flag1=$_g1_flag)"; fi

# H2: the logger shim captures nothing -> the harness refuses to grade (rc 90), never passes on a blank line.
cases=$((cases + 1))
_h2_rc=0; MOCK_LOGGER_DROP=1 g5_run "$G5/r1-self-only.txt" || _h2_rc=$?
if [[ "$_h2_rc" -eq 90 ]]; then pass
else fail "G5 H2: an empty capture must fail the harness precondition (rc=$_h2_rc)"; fi

# Field placement: the two new fields close the health line, after notafter_days= (key=token consumers).
cases=$((cases + 1))
g5_run "$G5/r5-interleaved.txt" || true
if [[ "$G5_LINE" =~ notafter_days=-?[0-9]+\ peer_sessions=[^\ ]+\ self_sessions=[^\ ]+$ ]]; then pass
else fail "G5 field placement: expected '... notafter_days=<n> peer_sessions=<v> self_sessions=<v>' at line end, got: $G5_LINE"; fi

# Real set options: an empty journal plus a refusal still emits both lines (no zero-match / pipefail abort).
cases=$((cases + 1))
: > "$SBX/logger.log"
_e_rc=0; MOCK_JOURNAL="$G5/empty.txt" MOCK_UNIT_STATE=inactive _run_wtls || _e_rc=$?
if [[ "$_e_rc" -eq 0 ]] && grep -q 'SOLEUR_WEBHOOK_TLS_HEALTH.* peer_sessions=none self_sessions=0$' "$SBX/logger.log" \
   && grep -q 'user\.crit.*SOLEUR_WEBHOOK_TLS_REFUSED.*reason=listener_down' "$SBX/logger.log"; then
  pass
else fail "G5 empty journal + refusal: both lines expected (rc=$_e_rc): $(cat "$SBX/logger.log")"; fi

# Self-session exchange: with TLS 1.3 verified, the probe sends one HTTP request over the verified path so its
# own session closes with bytes both ways (the self_sessions baseline); with TLS 1.3 failed it sends nothing.
cases=$((cases + 1))
rm -f "$SBX/exchange.stdin"
_x_rc=0; _run_wtls >/dev/null 2>&1 || _x_rc=$?
_x_ok=0; cmp -s "$SBX/exchange.stdin" <(printf 'X\r\n\r\n') && _x_ok=1
rm -f "$SBX/exchange.stdin" "$SBX/exchange.calls"
MOCK_TLS13_OK=0 _run_wtls >/dev/null 2>&1 || true
if [[ "$_x_rc" -eq 0 && "$_x_ok" -eq 1 && ! -e "$SBX/exchange.calls" ]]; then pass
else fail "G5 self-session exchange: expected exactly X\\r\\n\\r\\n only when tls13_ok=1 (rc=$_x_rc sent=$_x_ok)"; fi

# Code mutations (rows 3 and the parser's other load-bearing conditions): each must red its canonical row.
g5_mutant "G5 row 3 (self-IP exclusion removed)" \
  'if (ip == self_ip || ip ~ /^127\./ || ip == "::1") selfn++' \
  'if (ip ~ /^127\./ || ip == "::1") selfn++' \
  "$G5/r1-self-only.txt" "none" "3"
g5_mutant "G5 M-a (completed-session byte condition removed)" \
  'if (f[3] + 0 > 0 && f[8] + 0 > 0) done[id] = 1' \
  'done[id] = 1' \
  "$G5/r2-rejected.txt" "none" "1"
g5_mutant "G5 M-b (TLS-direction byte check removed)" \
  'if (f[3] + 0 > 0 && f[8] + 0 > 0) done[id] = 1' \
  'if (f[8] + 0 > 0) done[id] = 1' \
  "$G5/r2d-one-way.txt" "none" "1"
g5_mutant "G5 M-c (restart epoch removed)" \
  '{ epoch++; next }' \
  '{ next }' \
  "$G5/r2c-restart.txt" "none" "2"
g5_mutant "G5 M-d (journal failure folded into none/0)" \
  '2>/dev/null)" || _jrc=$?' \
  '2>/dev/null)" || true' \
  "FAIL" "err" "err"

# G5 awk failure: the parser failing renders err in both fields, never none / 0.
cases=$((cases + 1))
_aw_rc=0; MOCK_AWK_FAIL=1 g5_run "$G5/r1-self-only.txt" || _aw_rc=$?
if [[ "$_aw_rc" -eq 0 && "$G5_PEERS" == "err" && "$G5_SELF" == "err" ]]; then pass
else fail "G5 awk failure: expected peer_sessions=err self_sessions=err (rc=$_aw_rc): $G5_LINE"; fi

# G5 sort failure: a peers-pipeline failure renders err in both fields, never a partial peer list.
cases=$((cases + 1))
_so_rc=0; MOCK_SORT_FAIL=1 g5_run "$G5/r1-self-only.txt" || _so_rc=$?
if [[ "$_so_rc" -eq 0 && "$G5_PEERS" == "err" && "$G5_SELF" == "err" ]]; then pass
else fail "G5 sort failure: expected peer_sessions=err self_sessions=err (rc=$_so_rc): $G5_LINE"; fi

# G5 bounds: the exchange and the journal read keep their ruled timeouts (CTO 2026-12-13 budget).
# Comment-stripped; each call form must occur exactly once.
cases=$((cases + 1))
_g5_code="$(grep -v '^[[:space:]]*#' "$SCRIPT")"
_g5_tx="$(grep -cF '| timeout -k 2 5 openssl s_client -connect' <<<"$_g5_code" || true)"
# shellcheck disable=SC2016  # the literal ${UNIT} text of the call form is what is pinned
_g5_tj="$(grep -cF 'timeout -k 3 8 journalctl -u "${UNIT}.service" --since "-16min" -n 20000 ' <<<"$_g5_code" || true)"
if [[ "$_g5_tx" == 1 && "$_g5_tj" == 1 ]]; then pass
else fail "G5 bounds: expected one bounded exchange and one bounded journal read (exchange=$_g5_tx journal=$_g5_tj)"; fi

# G5 lever: reinstall_generation sits inside webhook_tls_install.triggers_replace (D16 no-SSH reinstall).
cases=$((cases + 1))
if python3 - "$DIR/server.tf" <<'PYLEVER'
import re, sys
src = "\n".join(l for l in open(sys.argv[1]).read().splitlines() if not l.lstrip().startswith("#"))
m = re.search(r'resource\s+"terraform_data"\s+"webhook_tls_install"\s*\{', src)
if not m: sys.exit(2)
i, depth = m.end(), 1
while depth and i < len(src):
    depth += {"{": 1, "}": -1}.get(src[i], 0); i += 1
blk = src[m.end():i]
t = re.search(r'triggers_replace\s*=\s*\{', blk)
if not t: sys.exit(3)
j, d = t.end(), 1
while d and j < len(blk):
    d += {"{": 1, "}": -1}.get(blk[j], 0); j += 1
sys.exit(0 if re.search(r'^\s*reinstall_generation\s*=\s*"[0-9]+"\s*$', blk[t.end():j], re.M) else 4)
PYLEVER
then pass
else fail "G5 lever: reinstall_generation = \"<n>\" missing from webhook_tls_install.triggers_replace"; fi

# T3p: Hermetic behavioral sandbox for /usr/local/bin/soleur-webhook-tls-activate (#14081 PR 1, CTO R3)
ACT="$TMP/act"
assert_fixture_dir "$ACT"
mkdir -p "$ACT/bin" "$ACT/etc/soleur" "$ACT/etc/default" "$ACT/run/wtls" "$ACT/detail"
_act_extract_rc=0
python3 - "$BOOT" "$ACT/activate.sh" <<'PYACT' || _act_extract_rc=$?
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r"cat > /usr/local/bin/soleur-webhook-tls-activate <<'([A-Z0-9_]+)'\n(.*?)\n\1\n", s, re.S)
if not m:
    sys.exit(2)
body = m.group(2)
# CRITICAL wca_stage.py + mbse invariant: activator sits above STAGE=webhook_tls_ca; so it MUST use set -u ONLY.
if re.search(r'^[ \t]*set[ \t]+[-+][a-zA-Z]*[ex]', body, re.M) or re.search(r'^[ \t]*set[ \t]+[-+]o[ \t]+errexit', body, re.M):
    sys.exit(3)
open(sys.argv[2], "w").write(body + "\n")
PYACT
cases=$((cases + 1))
if [[ "$_act_extract_rc" -eq 0 && -s "$ACT/activate.sh" ]] && dash -n "$ACT/activate.sh" 2>/dev/null; then
  pass
else
  fail "T3p0: soleur-webhook-tls-activate missing, failed dash -n, or used forbidden set -e/-x (rc=$_act_extract_rc)"
fi

if [[ "$_act_extract_rc" -eq 0 && -s "$ACT/activate.sh" ]]; then
  printf '#!/bin/sh\nexit 0\n' > "$ACT/bin/stunnel4"
  printf '#!/bin/sh\nexit 0\n' > "$ACT/bin/sleep"
  cat > "$ACT/bin/soleur-boot-emit" <<'SH'
#!/bin/sh
printf '%s %s\n' "$1" "$2" >> "$ACT_ROOT/boot-emit.log"
SH
  cat > "$ACT/bin/soleur-webhook-tls" <<'SH'
#!/bin/sh
printf 'invoked\n' >> "$ACT_ROOT/wtls-health.log"
exit 0
SH
  cat > "$ACT/bin/systemctl" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$ACT_ROOT/systemctl.log"
case "$*" in
  "enable soleur-webhook-tls.service soleur-webhook-tls-health.timer") exit "${MOCK_ACT_ENABLE_RC:-0}" ;;
  "restart soleur-webhook-tls.service") exit "${MOCK_ACT_RESTART_RC:-0}" ;;
  "restart soleur-webhook-tls-health.timer") exit 0 ;;
  "is-active soleur-webhook-tls.service"|"is-active --quiet soleur-webhook-tls.service") exit "${MOCK_ACT_ACTIVE_RC:-0}" ;;
  *) echo "SHIM_REFUSED(act-systemctl): unexpected args: $*" >> "$ACT_ROOT/shim-refusals.log"; exit 64 ;;
esac
SH
  cat > "$ACT/bin/ss" <<'SH'
#!/bin/sh
if [ "$*" != "-ltnH sport = :9443" ]; then
  echo "SHIM_REFUSED(act-ss): unexpected args: $*" >> "$ACT_ROOT/shim-refusals.log"
  exit 64
fi
if [ "${MOCK_ACT_LISTENING:-1}" = "1" ]; then
  printf 'LISTEN 0 128 %s:9443 0.0.0.0:*\n' "${MOCK_ACT_BIND:-10.0.1.12}"
fi
SH
  cat > "$ACT/bin/ip" <<'SH'
#!/bin/sh
if [ "$*" != "-4 -o addr show" ]; then
  echo "SHIM_REFUSED(act-ip): unexpected args: $*" >> "$ACT_ROOT/shim-refusals.log"
  exit 64
fi
if [ "${MOCK_ACT_IP_RC:-0}" != "0" ]; then exit "${MOCK_ACT_IP_RC}"; fi
if [ "${MOCK_ACT_IP_EMPTY:-0}" = "1" ]; then exit 0; fi
if [ "${MOCK_ACT_NIC_PRESENT:-1}" = "1" ]; then
  printf '3: ens10    inet %s/32 brd %s scope global ens10\n' "${MOCK_ACT_BIND:-10.0.1.12}" "${MOCK_ACT_BIND:-10.0.1.12}"
else
  printf '2: eth0    inet 203.0.113.10/32 scope global eth0\n'
fi
SH
  cat > "$ACT/bin/openssl" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$ACT_ROOT/openssl.log"
_want_ip="${MOCK_ACT_BIND:-10.0.1.12}"
_want_ca="${ACT_CA_FILE:-$ACT_ROOT/etc/soleur/webhook-tls-ca.pem}"
case "$*" in
  "s_client -connect ${_want_ip}:9443 -tls1_3 -CAfile ${_want_ca} -verify_return_error -verify_ip ${_want_ip}")
    exit "${MOCK_ACT_TLS_RC:-0}"
    ;;
  "s_client -connect ${_want_ip}:9443 -tls1_2")
    if [ "${MOCK_ACT_TLS12_ACCEPT:-0}" = "1" ]; then exit 0; fi
    exit 1
    ;;
  *)
    echo "SHIM_REFUSED(act-openssl): unexpected args: $*" >> "$ACT_ROOT/shim-refusals.log"
    exit 64
    ;;
esac
SH
  chmod +x "$ACT/bin/"*
  printf 'WEBHOOK_TLS_TOKEN=dp.st.test.synthesized000\n' > "$ACT/etc/default/webhook-tls-doppler"
  printf '[webhook]\naccept = 10.0.1.12:9443\nconnect = 127.0.0.1:9000\n' > "$ACT/etc/soleur/webhook-tls.conf"
  cp "$SBX/src-cert.pem" "$ACT/etc/soleur/webhook-tls-ca.pem"
  printf '0\n' > "$ACT/run/wtls/fetch.rc"

  _run_act() {
    : > "$ACT/boot-emit.log"; : > "$ACT/systemctl.log"; : > "$ACT/openssl.log"; : > "$ACT/wtls-health.log"
    rm -f "$ACT/detail/webhook_tls_ready"
    ACT_ROOT="$ACT" PATH="$ACT/bin:/usr/bin:/bin" \
      SOLEUR_WTLS_STUNNEL_BIN="${ACT_STUNNEL_BIN:-$ACT/bin/stunnel4}" \
      SOLEUR_WTLS_ENV_FILE="${ACT_ENV_FILE:-$ACT/etc/default/webhook-tls-doppler}" \
      SOLEUR_WTLS_CONF_FILE="${ACT_CONF_FILE:-$ACT/etc/soleur/webhook-tls.conf}" \
      SOLEUR_WTLS_CA_FILE="${ACT_CA_FILE:-$ACT/etc/soleur/webhook-tls-ca.pem}" \
      SOLEUR_WTLS_RUN_DIR="$ACT/run/wtls" \
      SOLEUR_STAGE_DETAIL_DIR="$ACT/detail" \
      SOLEUR_WTLS_IP_BIN="${ACT_IP_BIN:-$ACT/bin/ip}" \
      sh "$ACT/activate.sh" >/dev/null 2>&1
  }

  # T3p1: Happy path -> exit 0, enables units, verifies TLS 1.3 + TLS 1.2 refusal, runs health probe + timer, emits webhook_tls_ready info
  cases=$((cases + 1))
  _rc=0; _run_act || _rc=$?
  if [[ "$_rc" -eq 0 ]] && grep -q '^webhook_tls_ready info$' "$ACT/boot-emit.log" \
     && grep -q '^enable soleur-webhook-tls\.service soleur-webhook-tls-health\.timer$' "$ACT/systemctl.log" \
     && grep -q '^restart soleur-webhook-tls-health\.timer$' "$ACT/systemctl.log" \
     && grep -q -- '-tls1_3' "$ACT/openssl.log" && grep -q -- '-tls1_2' "$ACT/openssl.log" \
     && [[ -s "$ACT/wtls-health.log" ]]; then pass
  else fail "T3p1: activator happy path failed (rc=$_rc emit=$(cat "$ACT/boot-emit.log"))"; fi

  # T3p2: NIC absent (ip rc=0, omits BIND_IP) -> skips s_client AND immediate soleur-webhook-tls probe (no false page),
  # restarts health timer, emits webhook_tls_nic_deferred warning + webhook_tls_ready info, exit 0
  cases=$((cases + 1))
  _rc=0; MOCK_ACT_NIC_PRESENT=0 _run_act || _rc=$?
  if [[ "$_rc" -eq 0 ]] && grep -q '^webhook_tls_nic_deferred warning$' "$ACT/boot-emit.log" \
     && grep -q '^webhook_tls_ready info$' "$ACT/boot-emit.log" \
     && grep -q '^restart soleur-webhook-tls-health\.timer$' "$ACT/systemctl.log" \
     && [[ ! -s "$ACT/openssl.log" ]] && [[ ! -s "$ACT/wtls-health.log" ]]; then pass
  else fail "T3p2: activator late-NIC deferred path failed (rc=$_rc emit=$(cat "$ACT/boot-emit.log") health=$(wc -c <"$ACT/wtls-health.log"))"; fi

  # T3p3: ip binary exits non-zero -> MUST NOT silently skip TLS 1.3 verification (fail-closed, #6415 / S2)
  cases=$((cases + 1))
  _rc=0; MOCK_ACT_IP_RC=1 MOCK_ACT_TLS_RC=1 _run_act || _rc=$?
  if [[ "$_rc" -eq 1 ]] && grep -q '^webhook_tls_ready fatal$' "$ACT/boot-emit.log" \
     && grep -q '^reason=tls13_handshake_failed ' "$ACT/detail/webhook_tls_ready" \
     && ! grep -q '^webhook_tls_nic_deferred warning$' "$ACT/boot-emit.log"; then pass
  else fail "T3p3: activator must fail closed when ip command fails (rc=$_rc emit=$(cat "$ACT/boot-emit.log"))"; fi

  # T3p3b: ip binary exits non-zero while TLS 1.3 passes -> verifies TLS, emits ready info (never nic_deferred)
  cases=$((cases + 1))
  _rc=0; MOCK_ACT_IP_RC=1 MOCK_ACT_TLS_RC=0 _run_act || _rc=$?
  if [[ "$_rc" -eq 0 ]] && grep -q '^webhook_tls_ready info$' "$ACT/boot-emit.log" \
     && grep -q -- '-tls1_3' "$ACT/openssl.log" \
     && ! grep -q '^webhook_tls_nic_deferred warning$' "$ACT/boot-emit.log"; then pass
  else fail "T3p3b: activator with ip rc=1 and healthy TLS 1.3 must verify and pass (rc=$_rc)"; fi

  # T3p3c: ip binary exits 0 with empty stdout -> MUST NOT defer (fail-closed)
  cases=$((cases + 1))
  _rc=0; MOCK_ACT_IP_EMPTY=1 MOCK_ACT_TLS_RC=1 _run_act || _rc=$?
  if [[ "$_rc" -eq 1 ]] && grep -q '^webhook_tls_ready fatal$' "$ACT/boot-emit.log" \
     && ! grep -q '^webhook_tls_nic_deferred warning$' "$ACT/boot-emit.log"; then pass
  else fail "T3p3c: empty ip output with rc=0 must not silently defer TLS check (rc=$_rc)"; fi

  # T3p4: fetch.rc != 0 after retries -> detail summary, webhook_tls_ready fatal, exit 1
  cases=$((cases + 1))
  printf '93\n' > "$ACT/run/wtls/fetch.rc"
  _rc=0; _run_act || _rc=$?
  printf '0\n' > "$ACT/run/wtls/fetch.rc"
  if [[ "$_rc" -eq 1 ]] && grep -q '^webhook_tls_ready fatal$' "$ACT/boot-emit.log" \
     && [[ -s "$ACT/detail/webhook_tls_ready" ]] \
     && grep -q '^reason=not_ready .*fetch_rc=93 ' "$ACT/detail/webhook_tls_ready"; then pass
  else fail "T3p4: activator fetch failure detail/fatal mismatch (rc=$_rc detail=$(cat "$ACT/detail/webhook_tls_ready" 2>/dev/null))"; fi

  # T3p4b: Non-vacuous redaction proof -> synthetic Doppler token and PRIVATE KEY injected via fetch.rc are redacted
  cases=$((cases + 1))
  printf '93 %s%s PRIVATE KEY\n' 'dp.st.prd.' '0123456789abcdef' > "$ACT/run/wtls/fetch.rc"
  _rc=0; _run_act || _rc=$?
  printf '0\n' > "$ACT/run/wtls/fetch.rc"
  if [[ "$_rc" -eq 1 ]] && grep -q '^reason=not_ready ' "$ACT/detail/webhook_tls_ready" \
     && grep -q 'bind=10\.0\.1\.12:9443' "$ACT/detail/webhook_tls_ready" \
     && grep -q '\[REDACTED\]' "$ACT/detail/webhook_tls_ready" \
     && ! grep -q '0123456789abcdef' "$ACT/detail/webhook_tls_ready" \
     && ! grep -q 'PRIVATE KEY' "$ACT/detail/webhook_tls_ready"; then pass
  else fail "T3p4b: activator _fail() redactor did not scrub token/PRIVATE KEY (rc=$_rc detail=$(cat "$ACT/detail/webhook_tls_ready" 2>/dev/null))"; fi

  # T3p5: Non-vacuous loopback BIND_IP guard -> MOCK_ACT_BIND=127.0.0.1 would pass downstream unless guard refuses early
  cases=$((cases + 1))
  printf '[webhook]\naccept = 127.0.0.1:9443\nconnect = 127.0.0.1:9000\n' > "$ACT/etc/soleur/loopback.conf"
  _rc=0; MOCK_ACT_BIND=127.0.0.1 ACT_CONF_FILE="$ACT/etc/soleur/loopback.conf" _run_act || _rc=$?
  if [[ "$_rc" -eq 1 ]] && grep -q '^webhook_tls_ready fatal$' "$ACT/boot-emit.log" \
     && grep -q '^reason=bind_ip_invalid ' "$ACT/detail/webhook_tls_ready" \
     && ! grep -qE '^(enable|restart) ' "$ACT/systemctl.log"; then pass
  else fail "T3p5: activator must refuse loopback bind IP before systemctl enable/restart (rc=$_rc detail=$(cat "$ACT/detail/webhook_tls_ready" 2>/dev/null))"; fi

  # T3p6: Missing/non-executable stunnel4 -> stunnel4_missing, exit 1
  cases=$((cases + 1))
  _rc=0; ACT_STUNNEL_BIN="$ACT/bin/no-such-stunnel4" _run_act || _rc=$?
  if [[ "$_rc" -eq 1 ]] && grep -q '^reason=stunnel4_missing ' "$ACT/detail/webhook_tls_ready"; then pass
  else fail "T3p6: activator must fail with stunnel4_missing (rc=$_rc)"; fi

  # T3p7: Symlinked prerequisite file -> prereq_file_invalid:<basename>, exit 1
  cases=$((cases + 1))
  ln -sf "$ACT/etc/soleur/webhook-tls-ca.pem" "$ACT/etc/soleur/ca-link.pem"
  _rc=0; ACT_CA_FILE="$ACT/etc/soleur/ca-link.pem" _run_act || _rc=$?
  rm -f "$ACT/etc/soleur/ca-link.pem"
  if [[ "$_rc" -eq 1 ]] && grep -q '^reason=prereq_file_invalid:ca-link\.pem ' "$ACT/detail/webhook_tls_ready"; then pass
  else fail "T3p7: activator must refuse symlinked prereq file with basename (rc=$_rc detail=$(cat "$ACT/detail/webhook_tls_ready" 2>/dev/null))"; fi

  # T3p8: systemctl enable fails -> systemctl_enable_failed, exit 1
  cases=$((cases + 1))
  _rc=0; MOCK_ACT_ENABLE_RC=1 _run_act || _rc=$?
  if [[ "$_rc" -eq 1 ]] && grep -q '^reason=systemctl_enable_failed ' "$ACT/detail/webhook_tls_ready"; then pass
  else fail "T3p8: activator must fail with systemctl_enable_failed (rc=$_rc)"; fi

  # T3p9: TLS 1.3 handshake fails on present NIC -> tls13_handshake_failed, exit 1
  cases=$((cases + 1))
  _rc=0; MOCK_ACT_TLS_RC=1 _run_act || _rc=$?
  if [[ "$_rc" -eq 1 ]] && grep -q '^reason=tls13_handshake_failed ' "$ACT/detail/webhook_tls_ready"; then pass
  else fail "T3p9: activator must fail with tls13_handshake_failed (rc=$_rc)"; fi

  # T3p10: TLS 1.2 accepted on present NIC -> tls12_accepted, exit 1
  cases=$((cases + 1))
  _rc=0; MOCK_ACT_TLS12_ACCEPT=1 _run_act || _rc=$?
  if [[ "$_rc" -eq 1 ]] && grep -q '^reason=tls12_accepted ' "$ACT/detail/webhook_tls_ready"; then pass
  else fail "T3p10: activator must refuse TLS 1.2 acceptance (rc=$_rc)"; fi

  # T3p11: Zero activator shim refusals across all T3p rows
  cases=$((cases + 1))
  if [[ ! -s "$ACT/shim-refusals.log" ]]; then pass
  else fail "T3p11: activator shim refusals recorded: $(cat "$ACT/shim-refusals.log")"; fi
fi

# T3q: Behavioral validation of SOLEUR_PRIVATE_IP guard in soleur-host-bootstrap.sh (#14081 PR 1)
cases=$((cases + 1))
if python3 - "$BOOT" "$TMP/privip-guard.sh" <<'PYPIP'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r'(case "\$\{SOLEUR_PRIVATE_IP:-\}" in\n.*?grep -xE \'\[0-9\]\{1,3\}\(\\\.\[0-9\]\{1,3\}\)\{3\}\' >/dev/null\n)', s, re.S)
if not m:
    sys.exit(2)
open(sys.argv[2], "w").write("set -eu\n" + m.group(1))
PYPIP
then
  _pip_ok=1
  for _bad_ip in "" "127.0.0.1" "0.0.0.0" "10.0.1.12;id" "not-an-ip"; do
    if SOLEUR_PRIVATE_IP="$_bad_ip" sh "$TMP/privip-guard.sh" >/dev/null 2>&1; then _pip_ok=0; fi
  done
  if ! SOLEUR_PRIVATE_IP="10.0.1.12" sh "$TMP/privip-guard.sh" >/dev/null 2>&1; then _pip_ok=0; fi
  if [[ "$_pip_ok" -eq 1 ]]; then pass
  else fail "T3q: SOLEUR_PRIVATE_IP guard accepted bad input or rejected valid private IP"; fi
else
  fail "T3q: SOLEUR_PRIVATE_IP guard snippet not found in soleur-host-bootstrap.sh"
fi

# T3r: Leg-2 -target= lines for webhook_tls_install_web2 and webhook_tls_verify_web2_from_web1 + mutation
_check_leg2_targets() {
  python3 - "$1" <<'PYL2' >/dev/null 2>&1
import re, sys
wf = open(sys.argv[1]).read()
for addr in ("terraform_data.webhook_tls_install_web2", "terraform_data.webhook_tls_verify_web2_from_web1"):
    assert re.search(r'^\s*-target=%s(\s|\\|$)' % re.escape(addr), wf, re.M), f"missing -target={addr}"
PYL2
}
cases=$((cases + 1))
if _check_leg2_targets "$APPLYWF"; then pass
else fail "T3r: apply-web-platform-infra.yml missing Leg-2 -target for webhook_tls_install_web2 or webhook_tls_verify_web2_from_web1"; fi
cases=$((cases + 1))
if python3 - "$APPLYWF" "$TMP/wf-mut-w2.yml" <<'PYL2M' 2>/dev/null && ! _check_leg2_targets "$TMP/wf-mut-w2.yml"; then pass
import re, sys
s = open(sys.argv[1]).read(); old = s
s = re.sub(r'\n[ \t]*-target=terraform_data\.webhook_tls_verify_web2_from_web1[^\n]*', '', s, count=1)
assert s != old
open(sys.argv[2], "w").write(s)
PYL2M
else fail "T3r mutation: dropping Leg-2 -target=terraform_data.webhook_tls_verify_web2_from_web1 was not caught"; fi

# T3o: Zero shim refusals across the entire sandbox battery (TD-R1)
cases=$((cases + 1))
if [[ ! -s "$SBX/shim-refusals.log" ]]; then pass
else fail "T3o: shim refusals recorded: $(cat "$SBX/shim-refusals.log")"; fi

# Anti-vacuity floor + conservation identity (AP-023). 85 measured on 2026-12-13 after merging PR 2a (#14086):
# PR 2a's 61 (35 + 26 Guard 5 rows, D12) plus PR 2b's 24 (Guard 3's T3n + 8 mutants + H1, Guard 2's T4a + 9 mutants
# + row 6 + H1, T5 + 2 mutants, minus PR 1's T3n). 98 after the #14073 review round: minus T3n's m2a/m2b (Q2, 83), plus
# Guard 2's two F4 emitter mutants (85), plus Guard 2b's T4b + 11 mutants + H1 (Q1, 98). 112 after fix round 2: T3n's
# 6 per-gate `|| true` mutants + the -checkend `|| :` + the gate-line `|| :` (106), Guard 2b's pa11-pa15 (111) and H2
# (112). 115 after fix round 3: T3n's block-level grp, amp and sete mutants. 132 after the escalated review's fix
# round: the byte-count gate split in two (or6, 116) and the gate-line `&& :` mutant (117), T3n-B's 6 behavioural rows
# (123) and its 5 disarm mutants (128), the second-LOG_TAG= markers mutant (129), Guard 2b's pa16 (heading renamed),
# pa17 (anchor on a fenced comment) and mh2 (heredoc emptied) (132), pah renamed mh1. 139 after escalated review 2:
# T3n-B's ksign, pk1 and big fixtures (135) and its mbse mutant (top-level set -e deleted, 136), Guard 2's run-time
# tag/marker binding row (137), Guard 2b's pa18 (heading inside an HTML comment, 138) and the traffic grep row (139). #14073 review round 6: +1, the 530-only remedy grep row (140).
# #14081 PR 1: +36 (176): +6 structural mutations (M3d, M3e, M4g..M4j), +5 fetch/notBefore rows (T3a2, T3c2, T3d2..T3d4),
# +4 GATES `|| true` rows (or7..or10), +3 T3n-B future.pem + sibling mutants (nbif, nbmv), +15 activator sandbox rows
# (T3p0..T3p11 incl. T3p3b/T3p3c/T3p4b), +1 SOLEUR_PRIVATE_IP guard row (T3q), +2 Leg-2 -target rows (T3r + mutation).
# #14081 PR 2a: +7 (183): Guard 2 N-host rewrite +4 _G2M rows (m1c roster literal re-pinned to toInt64(1), m1d
# hard-coded toInt64(2), m2c SYSLOG_IDENTIFIER conjunct dropped, ha count(DISTINCT dropped with the literal kept, 180),
# then T4c, the cert SAN postcondition row (181), and its 2 mutants (pcd deleted, pcc commented out, 183).
# #14081 PR 2a review fix round: +8 (191, measured 2026-12-18): Guard 2's CTO D5 roster-conjunct mutants m7a (IN
# dropped), m7b (hard-coded names), m7c (keys(var.web_hosts)) (186) and server.tf mutants sv1, sv2 (188), then T4c's
# TD-3 mutants pca (anytrue), pco (`|| true` inside the for) and pct (`|| true` after it) (191).
# #14081 PR 2a fix round 2: +2 (193, measured 2026-12-18 in a sandbox): T4c's TD-8 mutants pcb (the postcondition
# wrapped in a block comment) and pcs (the postcondition commented out with //), red now that hcl_strip blanks every
# HCL comment form.
# #14797: +25 (218): the retry rows T3b1, T3b2, T3b3 and T3b5, T3b4's 19 reason rows and the unit mutants M4k, M4l and
# M4m, minus T3b, which T3b2 covers.
# Keep the FLOOR line free of a semicolon (guard-vacuity-floor).
FLOOR=218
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
