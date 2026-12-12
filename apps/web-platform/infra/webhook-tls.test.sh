#!/usr/bin/env bash
# Guard 1: webhook-tls-config-and-parity (#13782, ADR-344).
#
# Verifies:
#   T1: webhook-tls.tf + server.tf — isolated doppler_project.webhook_tls & environment
#       (prevent_destroy = true), read-only doppler_service_token.webhook_tls_web, ECDSA P-256
#       key & leaf-as-trust-anchor cert (is_ca_certificate = false, prevent_destroy = true, no
#       early_renewal_hours), WEBHOOK_TLS_KEY/CERT in isolated project, base64 WEBHOOK_TLS_CA
#       in soleur/prd, zero tls_*.webhook_tls refs in hcloud_server.web user_data, and zero
#       credential refs in terraform_data.webhook_tls_ca_web2.
#   T2: webhook-tls.conf.tmpl + systemd units + webhook.service + cloud-init.yml — service-level
#       sslVersionMin = TLSv1.3, TLS 1.3 ciphersuites, options = NO_TICKET, renegotiation = no,
#       TIMEOUT* inside [webhook], no debug =, RuntimeDirectory=soleur-webhook-tls,
#       RuntimeDirectoryMode=0750, hardening flags, no EnvironmentFile=/User=/ConditionPathExists=,
#       SyslogIdentifier=webhook-tls-health, no webhook.service or cloud-init.yml unit coupling.
#   T3: soleur-webhook-tls.sh hermetic behavioral sandbox — fetch (sed token parse, tmpfs
#       DOPPLER_CONFIG_DIR, pubkey match, 0640/0644, fetch.rc, fallback on transient Doppler
#       failure, non-zero exit when no valid fallback), health (BIND_IP from webhook-tls.conf,
#       healthy SOLEUR_WEBHOOK_TLS_HEALTH, unit-down/missing-cert/tls13-fail/tls12-accepted/
#       cert-mismatch/expiring SOLEUR_WEBHOOK_TLS_REFUSED via emit_refusal()), and #7797 xtrace
#       refusal (bash -x exits 78 without invoking doppler).
#   M1-M6: mutation matrix + non-canonical valid input control + instrument self-test.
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

# Instrument self-test (ADR-193): verify pass/fail helpers move counters.
_sp=$passes; _sf=$fails; _sc=$cases
pass
fail "self-test probe (expected, unwound)" 2>/dev/null
if (( passes != _sp + 1 || fails != _sf + 1 || cases != _sc + 2 )); then
  printf '[FATAL] webhook-tls.test.sh: instrument self-test failed\n' >&2
  exit 1
fi
passes=$_sp; fails=$_sf; cases=$_sc

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ── Structural checker (Python, comment-stripped, reusable across real tree + mutations) ──
cat > "$TMP/check_struct.py" <<'PY'
import re, sys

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

def check_all(tf_path, conf_path, svc_path, hsvc_path, htmr_path, srv_path, whsvc_path, cinit_path):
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
    if not re.search(r'\baccess\s*=\s*"read"', tok_blk):
        errs.append("doppler_service_token.webhook_tls_web missing access = \"read\"")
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
    if not re.search(r'\bvalidity_period_hours\s*=\s*87600\b', cert_blk):
        errs.append("tls_self_signed_cert.webhook_tls must set validity_period_hours = 87600")

    for saddr, sname in (("doppler_secret.webhook_tls_key", "WEBHOOK_TLS_KEY"),
                         ("doppler_secret.webhook_tls_cert", "WEBHOOK_TLS_CERT")):
        sblk = blocks.get(saddr, "")
        if not re.search(r'\bproject\s*=\s*doppler_project\.webhook_tls\.name\b', sblk):
            errs.append(f"{saddr} must target doppler_project.webhook_tls.name (isolated project)")
        if re.search(r'\bproject\s*=\s*"soleur"', sblk):
            errs.append(f"{saddr} must NEVER target soleur/prd")
        if not re.search(rf'\bname\s*=\s*"{sname}"', sblk):
            errs.append(f"{saddr} name must be {sname}")

    ca_blk = blocks.get("doppler_secret.webhook_tls_ca", "")
    if not re.search(r'\bproject\s*=\s*"soleur"', ca_blk) or not re.search(r'\bconfig\s*=\s*"prd"', ca_blk):
        errs.append("doppler_secret.webhook_tls_ca must live in soleur/prd")
    if "base64encode(tls_self_signed_cert.webhook_tls.cert_pem)" not in ca_blk:
        errs.append("doppler_secret.webhook_tls_ca must base64encode tls_self_signed_cert.webhook_tls.cert_pem")

    # stunnel4 5.72 section-aware check
    conf_lines = [l.strip() for l in open(conf_path).read().splitlines()
                  if l.strip() and not l.lstrip().startswith("#") and not l.lstrip().startswith(";")]
    if not conf_lines:
        errs.append("vacuity: 0 directives extracted from webhook-tls.conf.tmpl")
        return errs
    section = "__global__"
    seen = {"__global__": {}, "webhook": {}}
    for line in conf_lines:
        m = re.match(r'^\[([^\]]+)\]$', line)
        if m:
            section = m.group(1).strip()
            seen.setdefault(section, {})
            continue
        if "=" in line:
            k, v = [x.strip() for x in line.split("=", 1)]
            seen.setdefault(section, {})[k] = v
    if "debug" in seen.get("__global__", {}) or "debug" in seen.get("webhook", {}):
        errs.append("webhook-tls.conf.tmpl must not set debug =")
    g = seen.get("__global__", {})
    for req_k, req_v in (("foreground", "yes"), ("setuid", "stunnel4"), ("setgid", "stunnel4"), ("syslog", "no")):
        if g.get(req_k) != req_v:
            errs.append(f"webhook-tls.conf.tmpl global missing {req_k} = {req_v}")
    for svc_only in ("ciphersuites", "sslVersionMin", "options", "renegotiation"):
        if svc_only in g:
            errs.append(f"webhook-tls.conf.tmpl {svc_only} must sit inside [webhook], not global")
    w = seen.get("webhook", {})
    if w.get("sslVersionMin") != "TLSv1.3":
        errs.append(f"webhook-tls.conf.tmpl [webhook] sslVersionMin must be TLSv1.3 (got {w.get('sslVersionMin')!r})")
    cs_tokens = [t.strip() for t in w.get("ciphersuites", "").split(":") if t.strip()]
    allowed_tls13 = {"TLS_AES_256_GCM_SHA384", "TLS_CHACHA20_POLY1305_SHA256", "TLS_AES_128_GCM_SHA256"}
    if not cs_tokens or not set(cs_tokens).issubset(allowed_tls13):
        errs.append(f"webhook-tls.conf.tmpl [webhook] ciphersuites invalid: {w.get('ciphersuites')!r}")
    if w.get("options") != "NO_TICKET":
        errs.append("webhook-tls.conf.tmpl [webhook] missing options = NO_TICKET")
    if w.get("renegotiation") != "no":
        errs.append("webhook-tls.conf.tmpl [webhook] missing renegotiation = no")
    for tk in ("TIMEOUTidle", "TIMEOUTconnect", "TIMEOUTbusy"):
        if not w.get(tk):
            errs.append(f"webhook-tls.conf.tmpl [webhook] missing {tk}")
    if w.get("connect") != "127.0.0.1:9000":
        errs.append("webhook-tls.conf.tmpl [webhook] connect must be 127.0.0.1:9000")

    # Systemd unit hardening checks
    svc_text = "\n".join(l.strip() for l in open(svc_path).read().splitlines() if l.strip() and not l.lstrip().startswith("#"))
    for req in ("RuntimeDirectory=soleur-webhook-tls", "RuntimeDirectoryMode=0750",
                "RuntimeDirectoryPreserve=restart", "ExecStartPre=+/usr/local/bin/soleur-webhook-tls fetch",
                "ExecStart=/usr/bin/stunnel4 /etc/soleur/webhook-tls.conf",
                "NoNewPrivileges=yes", "ProtectSystem=strict", "ProtectHome=yes",
                "PrivateTmp=yes", "PrivateDevices=yes", "MemoryDenyWriteExecute=yes"):
        if req not in svc_text:
            errs.append(f"soleur-webhook-tls.service missing {req}")
    for forbid in ("EnvironmentFile=", "User=", "ConditionPathExists="):
        if re.search(rf'^{re.escape(forbid)}', svc_text, re.M):
            errs.append(f"soleur-webhook-tls.service must NOT set {forbid}")

    hsvc_text = "\n".join(l.strip() for l in open(hsvc_path).read().splitlines() if l.strip() and not l.lstrip().startswith("#"))
    if "SyslogIdentifier=webhook-tls-health" not in hsvc_text:
        errs.append("soleur-webhook-tls-health.service missing SyslogIdentifier=webhook-tls-health")
    htmr_text = open(htmr_path).read()
    if "OnUnitActiveSec=5min" not in htmr_text:
        errs.append("soleur-webhook-tls-health.timer missing OnUnitActiveSec=5min")

    # server.tf user_data decoupling & web-2 zero-credential denylist
    srv = strip_hcl_comments(open(srv_path).read())
    web_srv = extract_block(srv, r'resource\s+"hcloud_server"\s+"web"\s*\{') or ""
    if not web_srv:
        errs.append("could not extract hcloud_server.web from server.tf")
    elif re.search(r'tls_(?:private_key|self_signed_cert)\.webhook_tls|doppler_secret\.webhook_tls_', web_srv):
        errs.append("hcloud_server.web user_data must not reference tls_*.webhook_tls or doppler_secret.webhook_tls_*")

    w2_blk = extract_block(srv, r'resource\s+"terraform_data"\s+"webhook_tls_ca_web2"\s*\{') or ""
    if not w2_blk:
        errs.append("missing terraform_data.webhook_tls_ca_web2 in server.tf")
    else:
        for cred in ("doppler_service_token", "tls_private_key", "WEBHOOK_TLS_KEY", "webhook_tls_web"):
            if cred in w2_blk:
                errs.append(f"terraform_data.webhook_tls_ca_web2 must never reference {cred}")

    w1_blk = extract_block(srv, r'resource\s+"terraform_data"\s+"webhook_tls_install"\s*\{') or ""
    if not w1_blk:
        errs.append("missing terraform_data.webhook_tls_install in server.tf")
    else:
        if 'rm -f -- \\"$0\\"' not in w1_blk:
            errs.append("terraform_data.webhook_tls_install missing rm -f -- \"$0\" in secret remote-exec")

    # No webhook.service or cloud-init.yml coupling
    wh_text = open(whsvc_path).read()
    if "soleur-webhook-tls" in wh_text:
        errs.append("webhook.service must not couple to soleur-webhook-tls")
    ci_text = open(cinit_path).read()
    if re.search(r'systemctl\s+(enable|start|restart).*soleur-webhook-tls', ci_text):
        errs.append("cloud-init.yml must not enable or start soleur-webhook-tls on fresh hosts")

    return errs

errs = check_all(*sys.argv[1:9])
for e in errs:
    print(e)
sys.exit(0 if not errs else 1)
PY

# T1 & T2: Real tree must pass cleanly.
_real_out="$(python3 "$TMP/check_struct.py" "$TF" "$CONF" "$SVC" "$HSVC" "$HTMR" "$SRV" "$WHSVC" "$CINIT" 2>&1)"
if [[ -z "$_real_out" ]]; then pass
else fail "T1/T2 real tree structural check failed: $_real_out"; fi

# Helper: copy real files into a fresh mutation dir and assert structural check returns RED.
run_mut() {
  local label="$1" target="$2" py_mut="$3" needle="$4"
  local mdir="$TMP/mut_${cases}"
  assert_fixture_dir "$mdir"
  mkdir -p "$mdir"
  cp "$TF" "$mdir/webhook-tls.tf"
  cp "$CONF" "$mdir/webhook-tls.conf.tmpl"
  cp "$SVC" "$mdir/soleur-webhook-tls.service"
  cp "$HSVC" "$mdir/soleur-webhook-tls-health.service"
  cp "$HTMR" "$mdir/soleur-webhook-tls-health.timer"
  cp "$SRV" "$mdir/server.tf"
  cp "$WHSVC" "$mdir/webhook.service"
  cp "$CINIT" "$mdir/cloud-init.yml"
  python3 - "$mdir/$target" "$py_mut" <<'PY'
import sys
p, code = sys.argv[1], sys.argv[2]
s = open(p).read()
ns = {"s": s}
exec(code, ns)
assert ns["s"] != s, "mutation was a no-op"
open(p, "w").write(ns["s"])
PY
  local out rc=0
  out="$(python3 "$TMP/check_struct.py" \
    "$mdir/webhook-tls.tf" "$mdir/webhook-tls.conf.tmpl" "$mdir/soleur-webhook-tls.service" \
    "$mdir/soleur-webhook-tls-health.service" "$mdir/soleur-webhook-tls-health.timer" \
    "$mdir/server.tf" "$mdir/webhook.service" "$mdir/cloud-init.yml" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"$needle"* ]]; then pass
  else fail "Mutation '$label' expected RED with '$needle' (rc=$rc out=$out)"; fi
}

# M1: downgrade sslVersionMin, move ciphersuites above [webhook], add debug = 7
run_mut "M1a: sslVersionMin TLSv1.2" "webhook-tls.conf.tmpl" 's = s.replace("sslVersionMin = TLSv1.3", "sslVersionMin = TLSv1.2")' "sslVersionMin"
run_mut "M1b: ciphersuites in global" "webhook-tls.conf.tmpl" 's = "ciphersuites = TLS_AES_256_GCM_SHA384\n" + s' "must sit inside [webhook]"
run_mut "M1c: debug = 7 added" "webhook-tls.conf.tmpl" 's = "debug = 7\n" + s' "must not set debug"

# M2: empty files (dispatch vacuity)
run_mut "M2a: empty webhook-tls.tf" "webhook-tls.tf" 's = "# empty\n"' "vacuity"
run_mut "M2b: empty webhook-tls.conf.tmpl" "webhook-tls.conf.tmpl" 's = "# empty\n"' "vacuity"

# M3: key moved to soleur/prd OR credential injected into webhook_tls_ca_web2
run_mut "M3a: WEBHOOK_TLS_KEY moved to soleur" "webhook-tls.tf" 's = s.replace("project    = doppler_project.webhook_tls.name", "project    = \"soleur\"", 1)' "isolated project"
run_mut "M3b: token injected in webhook_tls_ca_web2" "server.tf" 's = s.replace("ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)\n  }", "ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)\n    tok = doppler_service_token.webhook_tls_web.key\n  }", 1)' "must never reference"

# M4: is_ca_certificate=true, early_renewal_hours, drop prevent_destroy, add EnvironmentFile=/ConditionPathExists=
run_mut "M4a: is_ca_certificate = true" "webhook-tls.tf" 's = s.replace("is_ca_certificate = false", "is_ca_certificate = true")' "is_ca_certificate = false"
run_mut "M4b: early_renewal_hours added" "webhook-tls.tf" 's = s.replace("validity_period_hours = 87600", "validity_period_hours = 87600\n  early_renewal_hours = 720")' "early_renewal_hours"
run_mut "M4c: drop prevent_destroy on project" "webhook-tls.tf" 's = s.replace("lifecycle {\n    prevent_destroy = true", "lifecycle {\n    prevent_destroy = false", 1)' "prevent_destroy = true"
run_mut "M4d: EnvironmentFile= added to service" "soleur-webhook-tls.service" 's = s + "\nEnvironmentFile=/etc/default/webhook-tls-doppler\n"' "EnvironmentFile="
run_mut "M4e: ConditionPathExists= added to service" "soleur-webhook-tls.service" 's = s + "\nConditionPathExists=/etc/default/webhook-tls-doppler\n"' "ConditionPathExists="

# M6: non-canonical valid input (reordered ciphersuites + extra comments inside [webhook]) MUST PASS
_nc_dir="$TMP/noncanon"
assert_fixture_dir "$_nc_dir"
mkdir -p "$_nc_dir"
cp "$TF" "$_nc_dir/webhook-tls.tf"
cp "$SVC" "$_nc_dir/soleur-webhook-tls.service"
cp "$HSVC" "$_nc_dir/soleur-webhook-tls-health.service"
cp "$HTMR" "$_nc_dir/soleur-webhook-tls-health.timer"
cp "$SRV" "$_nc_dir/server.tf"
cp "$WHSVC" "$_nc_dir/webhook.service"
cp "$CINIT" "$_nc_dir/cloud-init.yml"
sed 's|ciphersuites = .*|# reordered ciphersuites\nciphersuites = TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384|' "$CONF" > "$_nc_dir/webhook-tls.conf.tmpl"
_nc_out="$(python3 "$TMP/check_struct.py" \
  "$_nc_dir/webhook-tls.tf" "$_nc_dir/webhook-tls.conf.tmpl" "$_nc_dir/soleur-webhook-tls.service" \
  "$_nc_dir/soleur-webhook-tls-health.service" "$_nc_dir/soleur-webhook-tls-health.timer" \
  "$_nc_dir/server.tf" "$_nc_dir/webhook.service" "$_nc_dir/cloud-init.yml" 2>&1)"
if [[ -z "$_nc_out" ]]; then pass
else fail "M6 non-canonical valid config should PASS (got: $_nc_out)"; fi

# ── T3 & M5: Hermetic behavioral sandbox for soleur-webhook-tls.sh (uses 10.0.1.12 only) ──
SBX="$TMP/sbx"
assert_fixture_dir "$SBX"
mkdir -p "$SBX/bin" "$SBX/run" "$SBX/etc"

# Synthesize an ephemeral ECDSA P-256 keypair with IP SAN 10.0.1.12 (cq-test-fixtures-synthesized-only).
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -keyout "$SBX/src-key.pem" -out "$SBX/src-cert.pem" -days 3650 \
  -subj "/CN=soleur-webhook-tls-test/O=Test" \
  -addext "subjectAltName=IP:10.0.1.12" -addext "basicConstraints=CA:FALSE" >/dev/null 2>&1
cp "$SBX/src-cert.pem" "$SBX/etc/ca.pem"
# shellcheck disable=SC2016  # literal ${bind_ip} placeholder in template
sed 's|\${bind_ip}|10.0.1.12|g' "$CONF" > "$SBX/etc/webhook-tls.conf"
printf 'DOPPLER_TOKEN=dp.st.test.synthesized000\n' > "$SBX/etc/doppler.env"
_MY_USER="$(id -un)"
_MY_GROUP="$(id -gn)"

# Shims
cat > "$SBX/bin/doppler" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$DOPPLER_CONFIG_DIR" > "$SBX_ROOT/doppler_config_dir.seen"
if [[ "${MOCK_DOPPLER_FAIL:-0}" == "1" ]]; then
  exit 1
fi
case "$3" in
  WEBHOOK_TLS_KEY)  cat "$SBX_ROOT/src-key.pem" ;;
  WEBHOOK_TLS_CERT) cat "$SBX_ROOT/src-cert.pem" ;;
  *) exit 1 ;;
esac
SH
cat > "$SBX/bin/logger" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SBX_ROOT/logger.log"
SH
cat > "$SBX/bin/systemctl" <<'SH'
#!/usr/bin/env bash
case "$1" in
  is-active)
    echo "${MOCK_UNIT_STATE:-active}"
    [[ "${MOCK_UNIT_STATE:-active}" == "active" ]] && exit 0 || exit 3
    ;;
  show) echo "${MOCK_NRESTARTS:-0}" ;;
esac
SH
cat > "$SBX/bin/ss" <<'SH'
#!/usr/bin/env bash
if [[ "${MOCK_LISTENER:-1}" == "1" ]]; then
  echo "LISTEN 0 128 10.0.1.12:9443 0.0.0.0:*"
fi
SH
cat > "$SBX/bin/openssl" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == "s_client" ]]; then
  if [[ "$*" == *"-tls1_3"* ]]; then
    if [[ "${MOCK_TLS13_OK:-1}" == "1" ]]; then
      cat "$SBX_ROOT/served-cert.pem"
      exit 0
    fi
    exit 1
  fi
  if [[ "$*" == *"-tls1_2"* ]]; then
    if [[ "${MOCK_TLS12_REFUSED:-1}" == "1" ]]; then
      exit 1
    fi
    exit 0
  fi
fi
exec /usr/bin/openssl "$@"
SH
chmod +x "$SBX/bin/"*
cp "$SBX/src-cert.pem" "$SBX/served-cert.pem"

# M5a: #7797 xtrace refusal — bash -x MUST exit 78 without invoking doppler.
rm -f "$SBX/doppler_config_dir.seen"
_xrc=0
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" WEBHOOK_TLS_RUN_DIR="$SBX/run" WEBHOOK_TLS_ENV_FILE="$SBX/etc/doppler.env" \
  WEBHOOK_TLS_OWNER="$_MY_USER" WEBHOOK_TLS_GROUP="$_MY_GROUP" \
  bash -x "$SCRIPT" fetch >/dev/null 2>&1 || _xrc=$?
if [[ "$_xrc" -eq 78 && ! -e "$SBX/doppler_config_dir.seen" ]]; then pass
else fail "M5a: bash -x fetch must exit 78 without invoking doppler (rc=$_xrc)"; fi

# T3a: fetch happy path — writes 0640 key, 0644 cert, fetch.rc=0, DOPPLER_CONFIG_DIR inside tmpfs RUN_DIR.
_frc=0
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" WEBHOOK_TLS_RUN_DIR="$SBX/run" WEBHOOK_TLS_ENV_FILE="$SBX/etc/doppler.env" \
  WEBHOOK_TLS_OWNER="$_MY_USER" WEBHOOK_TLS_GROUP="$_MY_GROUP" \
  bash "$SCRIPT" fetch || _frc=$?
_dcd="$(cat "$SBX/doppler_config_dir.seen" 2>/dev/null || true)"
_kmode="$(stat -c %a "$SBX/run/key.pem" 2>/dev/null || true)"
_cmode="$(stat -c %a "$SBX/run/cert.pem" 2>/dev/null || true)"
_rcfile="$(cat "$SBX/run/fetch.rc" 2>/dev/null || true)"
if [[ "$_frc" -eq 0 && "$_kmode" == "640" && "$_cmode" == "644" && "$_rcfile" == "0" && "$_dcd" == "$SBX/run/"* ]]; then pass
else fail "T3a: fetch happy path failed (rc=$_frc kmode=$_kmode cmode=$_cmode fetch.rc=$_rcfile dcd=$_dcd)"; fi

# T3b: fetch transient Doppler failure falls back to existing valid tmpfs pair and exits 0.
_fbrc=0
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" MOCK_DOPPLER_FAIL=1 WEBHOOK_TLS_RUN_DIR="$SBX/run" WEBHOOK_TLS_ENV_FILE="$SBX/etc/doppler.env" \
  WEBHOOK_TLS_OWNER="$_MY_USER" WEBHOOK_TLS_GROUP="$_MY_GROUP" \
  bash "$SCRIPT" fetch || _fbrc=$?
if [[ "$_fbrc" -eq 0 && "$(cat "$SBX/run/fetch.rc")" == "93" ]]; then pass
else fail "T3b: fetch fallback on transient Doppler failure failed (rc=$_fbrc)"; fi

# T3c: fetch fails non-zero when Doppler fails AND no existing valid pair exists.
mkdir -p "$SBX/run-empty"
_fempty=0
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" MOCK_DOPPLER_FAIL=1 WEBHOOK_TLS_RUN_DIR="$SBX/run-empty" WEBHOOK_TLS_ENV_FILE="$SBX/etc/doppler.env" \
  WEBHOOK_TLS_OWNER="$_MY_USER" WEBHOOK_TLS_GROUP="$_MY_GROUP" \
  bash "$SCRIPT" fetch || _fempty=$?
if [[ "$_fempty" -ne 0 ]]; then pass
else fail "T3c: fetch with Doppler fail and empty dir must exit non-zero"; fi

# T3d: health happy path emits SOLEUR_WEBHOOK_TLS_HEALTH with tls13_ok=1, tls12_refused=1, and NO refusal.
: > "$SBX/logger.log"
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" WEBHOOK_TLS_RUN_DIR="$SBX/run" WEBHOOK_TLS_CONF_FILE="$SBX/etc/webhook-tls.conf" \
  WEBHOOK_TLS_CA_FILE="$SBX/etc/ca.pem" WEBHOOK_TLS_ENV_FILE="$SBX/nonexistent-must-not-read" \
  bash "$SCRIPT" health
if grep -q 'SOLEUR_WEBHOOK_TLS_HEALTH .*listener=1 tls13_ok=1 tls12_refused=1 ' "$SBX/logger.log" \
   && ! grep -q 'SOLEUR_WEBHOOK_TLS_REFUSED' "$SBX/logger.log"; then pass
else fail "T3d: health happy path unexpected log: $(cat "$SBX/logger.log")"; fi

# M5b: health unit-down (systemctl is-active exit 3) must emit SOLEUR_WEBHOOK_TLS_REFUSED reason=listener_down.
: > "$SBX/logger.log"
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" MOCK_UNIT_STATE=inactive MOCK_LISTENER=0 \
  WEBHOOK_TLS_RUN_DIR="$SBX/run" WEBHOOK_TLS_CONF_FILE="$SBX/etc/webhook-tls.conf" WEBHOOK_TLS_CA_FILE="$SBX/etc/ca.pem" \
  bash "$SCRIPT" health
if grep -q -- '-p user.crit -t webhook-tls-health SOLEUR_WEBHOOK_TLS_REFUSED reason=listener_down' "$SBX/logger.log"; then pass
else fail "M5b: unit-down did not emit user.crit SOLEUR_WEBHOOK_TLS_REFUSED: $(cat "$SBX/logger.log")"; fi

# M5c: health missing cert.pem must not crash before emitting refusal (cert_expiring).
: > "$SBX/logger.log"
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" WEBHOOK_TLS_RUN_DIR="$SBX/run-empty" \
  WEBHOOK_TLS_CONF_FILE="$SBX/etc/webhook-tls.conf" WEBHOOK_TLS_CA_FILE="$SBX/etc/ca.pem" \
  bash "$SCRIPT" health
if grep -q 'SOLEUR_WEBHOOK_TLS_REFUSED .*cert_expiring' "$SBX/logger.log"; then pass
else fail "M5c: missing cert.pem did not emit refusal: $(cat "$SBX/logger.log")"; fi

# M5d: health tls12_accepted must emit SOLEUR_WEBHOOK_TLS_REFUSED reason=tls12_accepted.
: > "$SBX/logger.log"
PATH="$SBX/bin:$PATH" SBX_ROOT="$SBX" MOCK_TLS12_REFUSED=0 WEBHOOK_TLS_RUN_DIR="$SBX/run" \
  WEBHOOK_TLS_CONF_FILE="$SBX/etc/webhook-tls.conf" WEBHOOK_TLS_CA_FILE="$SBX/etc/ca.pem" \
  bash "$SCRIPT" health
if grep -q 'SOLEUR_WEBHOOK_TLS_REFUSED reason=tls12_accepted' "$SBX/logger.log"; then pass
else fail "M5d: tls12_accepted did not emit refusal: $(cat "$SBX/logger.log")"; fi

# Anti-vacuity floor (AP-023: self-contained, exits non-zero directly via printf >&2 + exit 1).
FLOOR=22
if [[ "$cases" -lt "$FLOOR" ]]; then
  printf '[FATAL] webhook-tls.test.sh anti-vacuity floor: only %d assertions ran (floor %d)\n' "$cases" "$FLOOR" >&2
  exit 1
fi

printf 'webhook-tls: %d passed, %d failed (%d cases, floor %d)\n' "$passes" "$fails" "$cases" "$FLOOR"
[[ "$fails" -eq 0 ]]
