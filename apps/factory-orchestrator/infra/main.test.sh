#!/usr/bin/env bash
# apps/factory-orchestrator/infra gate: terraform fmt/validate + ADR-344 Gate 2
# closed-set HCL & account/EU/isolation guard with negative mutation self-tests.
#
# Modeled on apps/keyward/infra/main.test.sh. Runs in CI via
# .github/workflows/infra-validation.yml (`validate` matrix) and locally before
# any operator-authorized live apply.
#
# Usage: bash main.test.sh [--guard-only]
set -euo pipefail

GUARD_ONLY=0
case "${1:-}" in
  "") ;;
  --guard-only) GUARD_ONLY=1 ;;
  *) printf 'usage: %s [--guard-only]\n' "$0" >&2; exit 2 ;;
esac

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKER_DIR="$(cd "$INFRA_DIR/../worker" && pwd)"
cd "$INFRA_DIR"

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$*"; }

# Instrument self-test: prove both counters move before resetting.
ok "self-test pass" >/dev/null
bad "self-test fail" >/dev/null
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then
  printf 'instrument broken: pass=%s fail=%s\n' "$pass" "$fail" >&2
  exit 1
fi
pass=0
fail=0

# --- 1. terraform fmt + validate ---------------------------------------------
if [[ "$GUARD_ONLY" -eq 0 ]]; then
  if command -v terraform >/dev/null 2>&1; then
    if terraform fmt -check -recursive . >/dev/null; then
      ok "terraform fmt -check -recursive"
    else
      bad "terraform fmt -check -recursive"
    fi
    if [[ ! -d .terraform ]]; then
      terraform init -backend=false -input=false >/dev/null
    fi
    if terraform validate -no-color >/dev/null; then
      ok "terraform validate"
    else
      bad "terraform validate"
    fi
  else
    bad "terraform not installed: fmt/validate not run"
  fi
fi

# --- 2. Worker compiled bundle parity ----------------------------------------
for bundle in index.js dispatch-sink.js; do
  if [[ -f "$WORKER_DIR/dist/$bundle" ]]; then
    ok "worker/dist/$bundle present"
  else
    bad "worker/dist/$bundle missing (run bun apps/factory-orchestrator/worker/scripts/build-worker.ts)"
  fi
done

if command -v bun >/dev/null 2>&1 && [[ -f "$WORKER_DIR/scripts/build-worker.ts" ]]; then
  if bun "$WORKER_DIR/scripts/build-worker.ts" --check >/dev/null 2>&1; then
    ok "worker bundles match src/cf-entrypoint.ts and src/dispatch-sink.ts"
  else
    bad "worker bundles drifted from src/"
  fi
else
  printf 'note bun not installed in this runner; bundle parity enforced by bun test suite\n'
fi

# --- 3. Closed-set HCL guard scanner -----------------------------------------
guard_hcl() {
  python3 -I - "$1" <<'PY'
import pathlib
import re
import sys

infra = pathlib.Path(sys.argv[1]).resolve()
out = []

SOLEUR_ACCOUNT_ID = "66d4f93f7397f196544e9fe84c3557c2"
SOLEUR_ZONE_ID = "951ce525552201ec6c696b24251abed7"
KEYWARD_ACCOUNT_ID = "ef4cdddb9aae42cb" "52055c99a4e8b912"
LEGACY_ACCOUNT_ID = "4d5ba6f096b2686f" "bdd404167dd4e125"

BLOCK_KINDS = {"terraform", "provider", "variable", "output", "locals", "resource", "data"}
PROVIDERS = {"cloudflare", "doppler", "random"}
PROVIDER_ATTRS = {
    "cloudflare": {"api_token", "retries", "min_backoff", "max_backoff"},
    "doppler": {"doppler_token"},
    "random": set(),
}
TERRAFORM_ITEMS = {"backend", "required_providers", "required_version"}
RESOURCE_TYPES = {
    "cloudflare_r2_bucket",
    "cloudflare_r2_bucket_lifecycle",
    "cloudflare_queue",
    "cloudflare_queue_consumer",
    "cloudflare_workers_script",
    "cloudflare_workers_script_subdomain",
    "cloudflare_workers_custom_domain",
    "cloudflare_workflow",
    "cloudflare_zero_trust_access_service_token",
    "cloudflare_zero_trust_access_policy",
    "cloudflare_zero_trust_access_application",
    "doppler_config",
    "doppler_secret",
    "random_password",
}
DATA_TYPES = set()
VARIABLES = {
    "cf_factory_api_token",
    "doppler_token_tf",
    "worker_origin",
}
OUTPUTS = {
    "account_id",
    "worker_script_name",
    "dispatch_sink_script_name",
    "dispatch_custom_domain_hostname",
    "workflow_name",
    "r2_bucket_name",
    "compounding_queue_name",
    "compounding_dlq_name",
    "access_application_domain",
    "doppler_config",
}
LOCALS_PINNED = {
    "cf_account_id": f'"{SOLEUR_ACCOUNT_ID}"',
    "soleur_zone_id": f'"{SOLEUR_ZONE_ID}"',
    "environment": '"staging"',
    "script_name": '"soleur-factory-orchestrator-staging"',
    "dispatch_sink_script_name": '"soleur-factory-dispatch-sink-staging"',
    "workflow_name": '"soleur-factory-run-staging"',
    "dispatch_hostname": '"dispatch-staging.soleur.ai"',
    "dispatch_url": '"https://${local.dispatch_hostname}/v1/dispatch"',
    "worker_dist_file": '"${path.module}/../worker/dist/index.js"',
    "dispatch_sink_dist_file": '"${path.module}/../worker/dist/dispatch-sink.js"',
}
FORBIDDEN_PROD_STRINGS = {
    "deploy.soleur.ai",
    "ssh.soleur.ai",
    "registry.soleur.ai",
    "app.soleur.ai",
    "deploy-bridge.soleur.ai",
    "WEBHOOK" "_DEPLOY_SECRET",
    "CF_ACCESS" "_CLIENT_ID",
    "CF_ACCESS" "_CLIENT_SECRET",
    KEYWARD_ACCOUNT_ID,
    LEGACY_ACCOUNT_ID,
}
SECRET_OUTPUT_RE = re.compile(r"secret|token|password|key", re.I)

BACKEND_PINNED = {
    "bucket": '"soleur-terraform-state"',
    "key": '"factory-orchestrator/terraform.tfstate"',
    "region": '"auto"',
    "endpoints": '{ s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }',
    "skip_credentials_validation": "true",
    "skip_requesting_account_id": "true",
    "skip_metadata_api_check": "true",
    "skip_region_validation": "true",
    "skip_s3_checksum": "true",
    "use_path_style": "true",
    "use_lockfile": "false",
}

EXPECTED_LIFECYCLE_RULES = {
    "v1/forensic-transcripts/": 2592000,
    "v1/structured-evidence/": 7776000,
    "v1/stage-manifests/": 7776000,
}

class Bad(Exception):
    pass

IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_-]*")
NUM = re.compile(r"[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?")
HEREDOC = re.compile(r"<<-?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\n")
ESC = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}

def skip_interp(t, j):
    depth = 1
    while j < len(t):
        c = t[j]
        if c == '"':
            j = lex_string(t, j)[2]
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    raise Bad("unterminated interpolation")

def lex_string(t, i):
    j, buf, interp = i + 1, [], False
    while j < len(t):
        c = t[j]
        if c == "\\":
            buf.append(ESC.get(t[j + 1 : j + 2], t[j : j + 2]))
            j += 2
        elif c == '"':
            return "".join(buf), interp, j + 1
        elif c == "\n":
            raise Bad("unterminated string")
        elif t.startswith("$${", j) or t.startswith("%%{", j):
            buf.append(t[j + 1 : j + 3])
            j += 3
        elif t.startswith("${", j) or t.startswith("%{", j):
            interp = True
            k = skip_interp(t, j + 2)
            buf.append(t[j:k])
            j = k
        else:
            buf.append(c)
            j += 1
    raise Bad("unterminated string")

def lex(t):
    toks, i, n = [], 0, len(t)
    while i < n:
        c = t[i]
        if c == "\n":
            toks.append(("NL", "\n", False))
            i += 1
        elif c in " \t\r":
            i += 1
        elif c == "#" or t.startswith("//", i):
            j = t.find("\n", i)
            i = n if j < 0 else j
        elif t.startswith("/*", i):
            j = t.find("*/", i + 2)
            if j < 0:
                raise Bad("unterminated /* comment")
            i = j + 2
        elif c == '"':
            val, interp, i = lex_string(t, i)
            toks.append(("STR", val, interp))
        elif t.startswith("<<", i) and HEREDOC.match(t, i):
            m = HEREDOC.match(t, i)
            end = re.compile(r"(?m)^[ \t]*" + re.escape(m.group(1)) + r"[ \t]*$").search(t, m.end())
            if not end:
                raise Bad("unterminated heredoc")
            body = t[m.end() : end.start()]
            toks.append(("STR", body, "${" in body or "%{" in body))
            i = end.end()
        elif IDENT.match(t, i):
            m = IDENT.match(t, i)
            toks.append(("IDENT", m.group(0), False))
            i = m.end()
        elif NUM.match(t, i):
            m = NUM.match(t, i)
            toks.append(("NUM", m.group(0), False))
            i = m.end()
        else:
            toks.append(("P", c, False))
            i += 1
    return toks

def parse_body(toks, pos, top):
    items = []
    while True:
        while pos < len(toks) and toks[pos][0] == "NL":
            pos += 1
        if pos >= len(toks):
            if top:
                return items, pos
            raise Bad("unexpected EOF inside block")
        kind, val, _ = toks[pos]
        if (kind, val) == ("P", "}"):
            if top:
                raise Bad("unbalanced }")
            return items, pos + 1
        if kind != "IDENT":
            raise Bad(f"unexpected token {val!r}")
        pos += 1
        if pos < len(toks) and toks[pos][:2] == ("P", "="):
            pos += 1
            expr, depth = [], 0
            while pos < len(toks):
                k = toks[pos]
                if depth == 0 and (k[0] == "NL" or k[:2] == ("P", "}")):
                    break
                if k[0] == "P" and k[1] in "([{":
                    depth += 1
                elif k[0] == "P" and k[1] in ")]}":
                    depth -= 1
                expr.append(k)
                pos += 1
            items.append({"attr": val, "expr": expr})
            continue
        labels = []
        while pos < len(toks) and toks[pos][0] in ("STR", "IDENT"):
            if toks[pos][2]:
                raise Bad(f"interpolated label on {val}")
            labels.append(toks[pos][1])
            pos += 1
        if pos >= len(toks) or toks[pos][:2] != ("P", "{"):
            raise Bad(f"block {val} {labels}: expected {{")
        body, pos = parse_body(toks, pos + 1, False)
        items.append({"block": val, "labels": labels, "body": body})

class NonLiteral(Exception):
    pass

def literal(expr):
    toks = [k for k in expr if k[0] != "NL"]
    val, pos = lit_value(toks, 0)
    if pos != len(toks):
        raise NonLiteral()
    return val

def lit_value(toks, pos):
    if pos >= len(toks):
        raise NonLiteral()
    kind, val, interp = toks[pos]
    if kind == "STR" and not interp:
        return val, pos + 1
    if kind == "NUM":
        return int(val) if val.isdigit() else float(val), pos + 1
    if kind == "IDENT" and val in ("true", "false", "null"):
        return {"true": True, "false": False, "null": None}[val], pos + 1
    if (kind, val) == ("P", "["):
        items, pos = [], pos + 1
        while pos < len(toks) and toks[pos][:2] != ("P", "]"):
            v, pos = lit_value(toks, pos)
            items.append(v)
            if pos < len(toks) and toks[pos][:2] == ("P", ","):
                pos += 1
        if pos >= len(toks):
            raise NonLiteral()
        return items, pos + 1
    if (kind, val) == ("P", "{"):
        obj, pos = {}, pos + 1
        while pos < len(toks) and toks[pos][:2] != ("P", "}"):
            k = toks[pos]
            if k[0] not in ("IDENT", "STR") or k[2] or k[1] in obj:
                raise NonLiteral()
            if pos + 1 >= len(toks) or toks[pos + 1][:2] not in (("P", "="), ("P", ":")):
                raise NonLiteral()
            v, pos = lit_value(toks, pos + 2)
            obj[k[1]] = v
            if pos < len(toks) and toks[pos][:2] == ("P", ","):
                pos += 1
        if pos >= len(toks):
            raise NonLiteral()
        return obj, pos + 1
    raise NonLiteral()

def norm(expr):
    return [k for k in expr if k[0] != "NL"]

def pinned(expr, src_text):
    return norm(expr) == norm(lex(src_text))

def attrs(body):
    return {i["attr"]: i["expr"] for i in body if "attr" in i}

def blocks(body, name=None):
    return [i for i in body if "block" in i and (name is None or i["block"] == name)]

def has_prevent_destroy(body):
    lcs = blocks(body, "lifecycle")
    if len(lcs) != 1:
        return False
    la = attrs(lcs[0]["body"])
    if set(la.keys()) != {"prevent_destroy"}:
        return False
    try:
        return literal(la["prevent_destroy"]) is True
    except NonLiteral:
        return False

files = sorted(p for p in infra.rglob("*") if p.is_file() and ".terraform" not in p.relative_to(infra).parts)
tfs = [p for p in files if p.name.endswith(".tf")]
for p in files:
    if p.name.endswith((".tf.json", ".tofu", ".tofu.json")):
        out.append(f"{p.name}: JSON/OpenTofu config is disallowed in this root")
if not tfs:
    out.append(f"floor: scanned 0 .tf files under {infra}")

local_defs = {}
backends = []
resources = []

for p in tfs:
    rel = p.relative_to(infra)
    try:
        toks = lex(p.read_text())
        body, _ = parse_body(toks, 0, True)
    except Bad as e:
        out.append(f"{rel}: parse error ({e}); failing closed")
        continue
    for kind, val, _ in toks:
        if kind == "STR":
            low = val.lower()
            for bad_s in FORBIDDEN_PROD_STRINGS:
                if bad_s.lower() in low:
                    out.append(f'{rel}: forbidden production/isolated identifier "{bad_s}" in string literal')
    for b in body:
        if "attr" in b:
            out.append(f"{rel}: top-level attribute {b['attr']} disallowed")
            continue
        kind, labels = b["block"], b["labels"]
        name = labels[-1] if labels else ""
        if kind not in BLOCK_KINDS:
            out.append(f"{rel}: block kind {kind} disallowed")
        elif kind == "variable" and name not in VARIABLES:
            out.append(f'{rel}: variable "{name}" not in allowlist')
        elif kind == "output":
            if name not in OUTPUTS:
                out.append(f'{rel}: output "{name}" not in closed allowlist')
            if SECRET_OUTPUT_RE.search(name):
                out.append(f'{rel}: output "{name}" looks secret-bearing')
            for i in b["body"]:
                for k in i.get("expr", []):
                    if k[0] == "IDENT" and k[1] in ("random_password", "client_secret", "api_token"):
                        out.append(f'{rel}: output "{name}" references secret resource/attr {k[1]}')
        elif kind == "locals":
            for i in b["body"]:
                if "block" in i:
                    out.append(f"{rel}: locals nested block {i['block']} disallowed")
                    continue
                local_defs.setdefault(i["attr"], []).append((rel, i["expr"]))
        elif kind == "provider":
            if name not in PROVIDERS:
                out.append(f'{rel}: provider "{name}" disallowed')
            for i in b["body"]:
                a = i.get("attr") or i.get("block")
                if "block" in i or a not in PROVIDER_ATTRS.get(name, set()):
                    out.append(f'{rel}: provider "{name}": {a} disallowed (allowlist: {sorted(PROVIDER_ATTRS.get(name, set()))})')
        elif kind == "terraform":
            for i in b["body"]:
                a = i.get("attr") or i.get("block")
                if a not in TERRAFORM_ITEMS or ("attr" in i) != (a == "required_version"):
                    out.append(f"{rel}: terraform item {a} disallowed")
            for bk in blocks(b["body"], "backend"):
                backends.append((rel, bk))
            for rp in blocks(b["body"], "required_providers"):
                for a in attrs(rp["body"]):
                    if a not in PROVIDERS:
                        out.append(f"{rel}: required_provider {a} disallowed")
        elif kind == "data":
            rtype = labels[0] if len(labels) == 2 else "?"
            if rtype not in DATA_TYPES:
                out.append(f"{rel}: data type {rtype} disallowed")
        elif kind == "resource":
            rtype = labels[0] if len(labels) == 2 else "?"
            if len(labels) != 2 or rtype not in RESOURCE_TYPES:
                out.append(f"{rel}: resource type {rtype} disallowed")
            else:
                for nb in blocks(b["body"]):
                    if nb["block"] != "lifecycle":
                        out.append(f"{rel}: resource {rtype}.{name}: nested block {nb['block']} disallowed")
                resources.append((rel, rtype, name, b["body"]))

# 1. Pinned locals (closed set)
for ln in sorted(set(local_defs) - set(LOCALS_PINNED)):
    out.append(f"local.{ln} is not in closed allowlist")
for ln, want in LOCALS_PINNED.items():
    defs = local_defs.get(ln, [])
    if len(defs) != 1 or not pinned(defs[0][1], want):
        out.append(f"local.{ln} must be pinned to {want}")

# 2. Pinned s3 backend
if len(backends) != 1:
    out.append(f"expected exactly 1 s3 backend, found {len(backends)}")
else:
    rel, bk = backends[0]
    if bk["labels"] != ["s3"]:
        out.append(f"{rel}: backend must be s3")
    bat = attrs(bk["body"])
    if set(bat.keys()) != set(BACKEND_PINNED.keys()):
        out.append(f"{rel}: backend attributes mismatch (got {sorted(bat.keys())})")
    for k, want in BACKEND_PINNED.items():
        if k in bat and not pinned(bat[k], want):
            out.append(f"{rel}: backend {k} must be exactly {want}")

def parse_binding_objects(expr):
    """Parse HCL `bindings = [ { ... }, ... ]` into a list of {key: token_list} dicts."""
    toks = norm(expr)
    if len(toks) < 2 or toks[0][:2] != ("P", "[") or toks[-1][:2] != ("P", "]"):
        raise Bad("bindings must be a list")
    items = []
    pos = 1
    end = len(toks) - 1
    while pos < end:
        if toks[pos][:2] == ("P", ","):
            pos += 1
            continue
        if toks[pos][:2] != ("P", "{"):
            raise Bad("binding entry must be an object")
        pos += 1
        obj = {}
        while pos < end and toks[pos][:2] != ("P", "}"):
            if toks[pos][:2] == ("P", ","):
                pos += 1
                continue
            k = toks[pos]
            if k[0] not in ("IDENT", "STR") or k[2]:
                raise Bad("binding key must be a static identifier/string")
            if pos + 1 >= end or toks[pos + 1][:2] not in (("P", "="), ("P", ":")):
                raise Bad("binding attribute missing '='")
            pos += 2
            val_toks = []
            depth = 0
            while pos < end:
                cur = toks[pos]
                if depth == 0 and cur[:2] in (("P", ","), ("P", "}")):
                    break
                if depth == 0 and cur[0] in ("IDENT", "STR") and pos + 1 < end and toks[pos + 1][:2] == ("P", "=") and val_toks:
                    break
                if cur[0] == "P" and cur[1] in "([{":
                    depth += 1
                elif cur[0] == "P" and cur[1] in ")]}":
                    depth -= 1
                val_toks.append(cur)
                pos += 1
            if k[1] in obj:
                raise Bad(f"duplicate binding key {k[1]}")
            obj[k[1]] = val_toks
        if pos >= end or toks[pos][:2] != ("P", "}"):
            raise Bad("unterminated binding object")
        pos += 1
        items.append(obj)
    return items

def parse_depends_on_refs(expr):
    """Parse HCL `depends_on = [ addr1, addr2 ]` into a set of dotted resource addresses."""
    toks = norm(expr)
    if len(toks) < 2 or toks[0][:2] != ("P", "[") or toks[-1][:2] != ("P", "]"):
        return None
    refs = set()
    cur = []
    for tok in toks[1:-1]:
        if tok[:2] == ("P", ","):
            if cur:
                refs.add("".join(cur))
                cur = []
        elif tok[0] == "IDENT" or tok[:2] == ("P", "."):
            cur.append(tok[1])
        else:
            return None
    if cur:
        refs.add("".join(cur))
    return refs

# 3. Resource-level invariants
seen_scripts = set()
seen_subdomains = set()
seen_custom_domains = 0
seen_buckets = 0
seen_lifecycles = 0
seen_queues = 0
seen_workflows = 0
seen_access_apps = 0

SINK_BINDINGS_PINNED = {
    ("plain_text", "DISPATCH_ORIGIN"): '"https://${local.dispatch_hostname}"',
    ("plain_text", "ACCESS_AUD"): "cloudflare_zero_trust_access_application.factory_staging_dispatch.aud",
    ("secret_text", "FACTORY_DISPATCH_HMAC_SECRET"): "random_password.dispatch_hmac_secret.result",
}

for rel, rtype, name, body in resources:
    at = attrs(body)
    where = f"{rel}: {rtype}.{name}"
    if rtype.startswith("cloudflare_"):
        if "account_id" not in at or not pinned(at["account_id"], "local.cf_account_id"):
            out.append(f"{where}: account_id must be pinned to local.cf_account_id")
    if rtype == "cloudflare_r2_bucket":
        seen_buckets += 1
        if not pinned(at.get("jurisdiction", []), '"eu"'):
            out.append(f'{where}: jurisdiction must be "eu"')
        if not has_prevent_destroy(body):
            out.append(f"{where}: lifecycle {{ prevent_destroy = true }} is required")
    elif rtype == "cloudflare_r2_bucket_lifecycle":
        seen_lifecycles += 1
        if not pinned(at.get("jurisdiction", []), '"eu"'):
            out.append(f'{where}: jurisdiction must be "eu"')
        try:
            rules = literal(at.get("rules", []))
        except NonLiteral:
            rules = None
            out.append(f"{where}: rules must be literal")
        if isinstance(rules, list):
            found = {}
            rule_ids = []
            for r in rules:
                if not isinstance(r, dict) or r.get("enabled") is not True:
                    out.append(f"{where}: every lifecycle rule must be enabled = true")
                    continue
                rid = r.get("id")
                if not isinstance(rid, str) or not rid:
                    out.append(f"{where}: every lifecycle rule must have a non-empty string id")
                else:
                    rule_ids.append(rid)
                prefix = (r.get("conditions") or {}).get("prefix")
                cond = (r.get("delete_objects_transition") or {}).get("condition") or {}
                if cond.get("type") != "Age":
                    out.append(f"{where}: lifecycle rule for {prefix!r} must have condition.type == 'Age'")
                age = cond.get("max_age")
                if prefix in found:
                    out.append(f"{where}: duplicate lifecycle prefix {prefix!r}")
                if prefix is not None:
                    found[prefix] = age
            if found != EXPECTED_LIFECYCLE_RULES:
                out.append(f"{where}: lifecycle prefix/max_age mismatch: expected {EXPECTED_LIFECYCLE_RULES}, got {found}")
            if rule_ids != sorted(rule_ids):
                out.append(f"{where}: lifecycle rules must be sorted alphabetically by id (got {rule_ids}, expected {sorted(rule_ids)})")
    elif rtype == "cloudflare_queue":
        seen_queues += 1
        if not pinned(at.get("jurisdiction", []), '"eu"'):
            out.append(f'{where}: jurisdiction must be "eu"')
    elif rtype == "cloudflare_workflow":
        seen_workflows += 1
        if not pinned(at.get("jurisdiction", []), '"eu"'):
            out.append(f'{where}: jurisdiction must be "eu"')
    elif rtype == "cloudflare_workers_script":
        if name in seen_scripts:
            out.append(f"{where}: duplicate cloudflare_workers_script name {name}")
        seen_scripts.add(name)
        try:
            obs = literal(at.get("observability", []))
        except NonLiteral:
            obs = None
            out.append(f"{where}: observability must be literal")
        if not isinstance(obs, dict) or (obs.get("logs") or {}).get("invocation_logs") is not False:
            out.append(f"{where}: observability.logs.invocation_logs must be false")

        if name == "factory_orchestrator":
            if not pinned(at.get("main_module", []), '"index.js"'):
                out.append(f'{where}: main_module must be "index.js"')
            if not pinned(at.get("content_file", []), "local.worker_dist_file"):
                out.append(f"{where}: content_file must be local.worker_dist_file")
            if not pinned(at.get("content_sha256", []), "filesha256(local.worker_dist_file)"):
                out.append(f"{where}: content_sha256 must be filesha256(local.worker_dist_file)")
            # Verify ARTIFACT_BUCKET R2 binding carries jurisdiction = "eu"
            bindings_toks = norm(at.get("bindings", []))
            bindings_str = " ".join(k[1] for k in bindings_toks)
            if 'ARTIFACT_BUCKET' not in bindings_str or 'r2_bucket' not in bindings_str or 'jurisdiction = eu' not in bindings_str:
                out.append(f'{where}: ARTIFACT_BUCKET r2_bucket binding must pin jurisdiction = "eu"')
            if not has_prevent_destroy(body):
                out.append(f"{where}: lifecycle {{ prevent_destroy = true }} is required")
            try:
                mig = literal(at.get("migrations", []))
            except NonLiteral:
                mig = None
                out.append(f"{where}: migrations must be literal")
            if not isinstance(mig, dict) or set(mig.get("new_sqlite_classes") or []) != {
                "MainGuardDOEntrypoint",
                "CallbackInboxDOEntrypoint",
            }:
                out.append(f"{where}: migrations.new_sqlite_classes must contain MainGuardDOEntrypoint and CallbackInboxDOEntrypoint")
        elif name == "factory_dispatch_sink":
            if not pinned(at.get("script_name", []), "local.dispatch_sink_script_name"):
                out.append(f"{where}: script_name must be local.dispatch_sink_script_name")
            if not pinned(at.get("main_module", []), '"dispatch-sink.js"'):
                out.append(f'{where}: main_module must be "dispatch-sink.js"')
            if not pinned(at.get("content_file", []), "local.dispatch_sink_dist_file"):
                out.append(f"{where}: content_file must be local.dispatch_sink_dist_file")
            if not pinned(at.get("content_sha256", []), "filesha256(local.dispatch_sink_dist_file)"):
                out.append(f"{where}: content_sha256 must be filesha256(local.dispatch_sink_dist_file)")
            if "migrations" in at:
                out.append(f"{where}: stateless dispatch sink must not declare Durable Object migrations")
            try:
                sink_bindings = parse_binding_objects(at.get("bindings", []))
            except Bad as e:
                sink_bindings = None
                out.append(f"{where}: bindings parse error ({e})")
            if sink_bindings is not None:
                seen_pairs = []
                for obj in sink_bindings:
                    if set(obj.keys()) != {"type", "name", "text"}:
                        out.append(f"{where}: sink binding keys must be exactly type/name/text (got {sorted(obj.keys())})")
                        continue
                    try:
                        btype = literal(obj["type"])
                        bname = literal(obj["name"])
                    except NonLiteral:
                        out.append(f"{where}: sink binding type/name must be literal strings")
                        continue
                    pair = (btype, bname)
                    seen_pairs.append(pair)
                    want_text = SINK_BINDINGS_PINNED.get(pair)
                    if want_text is None:
                        out.append(f"{where}: unauthorized sink binding {pair!r}")
                    elif not pinned(obj["text"], want_text):
                        out.append(f"{where}: sink binding {bname} text must be pinned to {want_text}")
                if len(seen_pairs) != len(SINK_BINDINGS_PINNED) or set(seen_pairs) != set(SINK_BINDINGS_PINNED.keys()):
                    out.append(f"{where}: sink bindings mismatch (got {seen_pairs}, expected {sorted(SINK_BINDINGS_PINNED.keys())})")
        else:
            out.append(f"{where}: cloudflare_workers_script name {name!r} not in closed set")
    elif rtype == "cloudflare_workers_script_subdomain":
        if name in seen_subdomains:
            out.append(f"{where}: duplicate cloudflare_workers_script_subdomain name {name}")
        seen_subdomains.add(name)
        if not pinned(at.get("previews_enabled", []), "false"):
            out.append(f"{where}: previews_enabled must be false")
        if name == "factory_orchestrator":
            if not pinned(at.get("script_name", []), "cloudflare_workers_script.factory_orchestrator.script_name"):
                out.append(f"{where}: script_name must reference factory_orchestrator")
        elif name == "factory_dispatch_sink":
            if not pinned(at.get("script_name", []), "cloudflare_workers_script.factory_dispatch_sink.script_name"):
                out.append(f"{where}: script_name must reference factory_dispatch_sink")
            if not pinned(at.get("enabled", []), "false"):
                out.append(f"{where}: dispatch sink workers.dev subdomain must be enabled = false")
        else:
            out.append(f"{where}: cloudflare_workers_script_subdomain name {name!r} not in closed set")
    elif rtype == "cloudflare_workers_custom_domain":
        seen_custom_domains += 1
        if name != "factory_dispatch_sink":
            out.append(f"{where}: cloudflare_workers_custom_domain name {name!r} not in closed set")
        if not pinned(at.get("zone_id", []), "local.soleur_zone_id"):
            out.append(f"{where}: zone_id must be local.soleur_zone_id")
        if not pinned(at.get("hostname", []), "local.dispatch_hostname"):
            out.append(f"{where}: hostname must be local.dispatch_hostname")
        if not pinned(at.get("service", []), "cloudflare_workers_script.factory_dispatch_sink.script_name"):
            out.append(f"{where}: service must reference cloudflare_workers_script.factory_dispatch_sink.script_name")
        if not pinned(at.get("enabled", []), "true"):
            out.append(f"{where}: enabled must be true")
        if not pinned(at.get("previews_enabled", []), "false"):
            out.append(f"{where}: previews_enabled must be false")
        deps = parse_depends_on_refs(at.get("depends_on", []))
        required_deps = {
            "cloudflare_zero_trust_access_application.factory_staging_dispatch",
            "cloudflare_zero_trust_access_policy.factory_staging_dispatch",
        }
        if deps is None or not required_deps.issubset(deps):
            out.append(f"{where}: depends_on must include Access application and policy ({sorted(required_deps)})")
    elif rtype == "cloudflare_zero_trust_access_application":
        seen_access_apps += 1
        if not pinned(at.get("domain", []), "local.dispatch_hostname"):
            out.append(f"{where}: domain must be local.dispatch_hostname")
        if not pinned(at.get("service_auth_401_redirect", []), "true"):
            out.append(f"{where}: service_auth_401_redirect must be true")
    elif rtype == "doppler_config":
        if not pinned(at.get("project", []), '"soleur"'):
            out.append(f'{where}: project must be literal "soleur"')
        try:
            env_val = literal(at.get("environment", []))
            cfg_name = literal(at.get("name", []))
        except NonLiteral:
            env_val, cfg_name = None, None
        if env_val != "dev" or cfg_name != "dev_factory_staging":
            out.append(f"{where}: staging Doppler config must be environment='dev', name='dev_factory_staging'")
    elif rtype == "doppler_secret":
        if not pinned(at.get("project", []), '"soleur"'):
            out.append(f'{where}: doppler_secret project must be literal "soleur"')
        if not pinned(at.get("config", []), "doppler_config.factory_staging.name"):
            out.append(f"{where}: doppler_secret config must reference doppler_config.factory_staging.name")

if (
    seen_scripts != {"factory_orchestrator", "factory_dispatch_sink"}
    or seen_subdomains != {"factory_orchestrator", "factory_dispatch_sink"}
    or seen_custom_domains != 1
    or seen_buckets != 1
    or seen_lifecycles != 1
    or seen_queues != 2
    or seen_workflows != 1
    or seen_access_apps != 1
):
    out.append(
        f"floor mismatch: scripts={sorted(seen_scripts)} subdomains={sorted(seen_subdomains)} "
        f"custom_domains={seen_custom_domains} buckets={seen_buckets} "
        f"lifecycles={seen_lifecycles} queues={seen_queues} workflows={seen_workflows} access_apps={seen_access_apps}"
    )

if out:
    for line in out:
        print(line)
    sys.exit(1)
PY
}

if guard_hcl "$INFRA_DIR"; then
  ok "closed-set HCL guard clean"
else
  bad "closed-set HCL guard reported violations"
fi

# --- 4. Negative mutation self-tests (sandbox copy) --------------------------
TMP_MUT="$(mktemp -d)"
trap 'rm -rf "$TMP_MUT"' EXIT

assert_mutation_caught() {
  local label="$1"
  local file="$2"
  local py_patch="$3"
  local box="$TMP_MUT/$label"
  mkdir -p "$box"
  cp "$INFRA_DIR"/*.tf "$box/"
  python3 -I - "$box/$file" "$py_patch" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
old, new = sys.argv[2].split("|||", 1)
txt = p.read_text()
assert old in txt, f"patch anchor not found in {p.name}: {old!r}"
p.write_text(txt.replace(old, new, 1))
PY
  if guard_hcl "$box" >/dev/null 2>&1; then
    bad "mutation $label NOT caught by guard"
  else
    ok "mutation $label caught"
  fi
}

assert_mutation_caught "M1_keyward_account" "variables.tf" \
  'cf_account_id             = "66d4f93f7397f196544e9fe84c3557c2"|||cf_account_id             = "ef4cdddb9aae42cb52055c99a4e8b912"'
assert_mutation_caught "M2_legacy_backend" "main.tf" \
  'https://66d4f93f7397f196544e9fe84c3557c2|||https://4d5ba6f096b2686f''bdd404167dd4e125'
assert_mutation_caught "M3_r2_non_eu" "storage.tf" \
  'jurisdiction = "eu"|||jurisdiction = "default"'
assert_mutation_caught "M4_invocation_logs_on" "worker.tf" \
  '      invocation_logs = false|||      invocation_logs = true'
assert_mutation_caught "M5_previews_enabled" "worker.tf" \
  '  previews_enabled = false|||  previews_enabled = true'
assert_mutation_caught "M6_prod_deploy_host" "variables.tf" \
  'dispatch-staging.soleur.ai|||deploy.soleur.ai'
assert_mutation_caught "M7_unauthorized_resource" "outputs.tf" \
  'output "account_id" {|||resource "cloudflare_zone" "rogue" { account_id = local.cf_account_id }
output "account_id" {'
assert_mutation_caught "M8_drop_prevent_destroy" "worker.tf" \
  '    prevent_destroy = true|||    prevent_destroy = false'
assert_mutation_caught "M9_drop_lifecycle_prefix" "storage.tf" \
  'prefix = "v1/forensic-transcripts/"|||prefix = "v1/other/"'
assert_mutation_caught "M10_secret_output" "outputs.tf" \
  'output "account_id" {|||output "callback_secret" { value = "redacted" }
output "account_id" {'
assert_mutation_caught "M11_provider_base_url" "main.tf" \
  '  api_token = var.cf_factory_api_token|||  api_token = var.cf_factory_api_token
  base_url  = "https://evil.invalid"'
assert_mutation_caught "M12_doppler_secret_prd" "access.tf" \
  '  config  = doppler_config.factory_staging.name|||  config  = "prd"'
assert_mutation_caught "M13_r2_binding_drop_eu" "worker.tf" \
  '      jurisdiction = "eu"|||      jurisdiction = "default"'
assert_mutation_caught "M14_provisioner_escape" "worker.tf" \
  '  lifecycle {|||  provisioner "local-exec" { command = "id" }
  lifecycle {'
assert_mutation_caught "M15_unpinned_output_secret_ref" "outputs.tf" \
  'value       = local.cf_account_id|||value       = random_password.callback_hmac_secret.result'
assert_mutation_caught "M16_r2_lifecycle_order_drift" "storage.tf" \
  '      id      = "stage-manifests-90d"|||      id      = "z-stage-manifests-90d"'
assert_mutation_caught "M17_sink_workers_dev_enabled" "dispatch-sink.tf" \
  '  enabled          = false|||  enabled          = true'
assert_mutation_caught "M18_sink_custom_domain_previews_enabled" "dispatch-sink.tf" \
  '  enabled          = true
  previews_enabled = false|||  enabled          = true
  previews_enabled = true'
assert_mutation_caught "M19_sink_invocation_logs_on" "dispatch-sink.tf" \
  '      invocation_logs = false|||      invocation_logs = true'
assert_mutation_caught "M20_sink_wrong_zone_id" "variables.tf" \
  'soleur_zone_id            = "951ce525552201ec6c696b24251abed7"|||soleur_zone_id            = "00000000000000000000000000000000"'
assert_mutation_caught "M21_sink_unauthorized_binding" "dispatch-sink.tf" \
  '      text = random_password.dispatch_hmac_secret.result
    },
  ]|||      text = random_password.dispatch_hmac_secret.result
    },
    {
      type = "secret_text"
      name = "CALLBACK_HMAC_SECRET"
      text = random_password.callback_hmac_secret.result
    },
  ]'
assert_mutation_caught "M22_sink_custom_domain_missing_access_depends_on" "dispatch-sink.tf" \
  '  depends_on = [
    cloudflare_zero_trust_access_application.factory_staging_dispatch,
    cloudflare_zero_trust_access_policy.factory_staging_dispatch,
  ]|||  depends_on = []'

# Anti-vacuity floor: empty directory with 0 .tf files must fail closed
mkdir -p "$TMP_MUT/M23_empty_dir_floor"
if guard_hcl "$TMP_MUT/M23_empty_dir_floor" >/dev/null 2>&1; then
  bad "mutation M23_empty_dir_floor NOT caught by guard"
else
  ok "mutation M23_empty_dir_floor caught"
fi

printf '\nSummary: %d passed, %d failed\n' "$pass" "$fail"
if [[ "$fail" -ne 0 ]]; then
  exit 1
fi
