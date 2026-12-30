#!/usr/bin/env bash
# apps/keyward/infra gate: terraform fmt/validate plus Guard 3 (ADR-341).
#
# Guard 3 property: the KEK and passphrases exist only in label-DO storage and
# the release response. Nothing under apps/keyward/infra can mint, receive,
# store or emit key material, and only label-do.js touches `kek`; every DO id
# is derived through .jurisdiction("eu") at exactly one site.
#
# The scanner asserts CLOSED SETS, not names (review round 1, 14 escape
# inputs): an HCL lexer that understands strings, interpolation and heredocs
# (so a `#` inside a string hides nothing), labels quoted or bare, and
# allowlists for block kinds, resource/data types, providers, variables,
# outputs, the script's attributes, its bindings (literal values only) and its
# migrations. *.tf.json is refused outright. Anything new fails until this file
# names it, so widening the root is a reviewed act in this file.
#
# The scan set is the deploy set (review round 2): worker/src is walked
# recursively and may hold only top-level regular *.js files, and worker.tf's
# module selection (`worker_src`, `worker_modules`) and the script's
# `main_module`, `content_file`, `content_sha256`, `content_type` and `files`
# are pinned token-for-token, so nothing uploads that this scanner did not read.
# The script's `lifecycle` holds `prevent_destroy = true` and nothing else.
# The terraform block holds only backend/required_providers/required_version,
# and the one `backend "s3"` is a closed attribute set with every value pinned
# token-for-token (this file is the authority on the backend's shape; the
# worker's infra-parity test only ties it to keyward-admin's STATE_* exports).
# The one cloudflare_account_token (keyward_watch) has its whole `policies`
# expression pinned token-for-token.
# Outside label-do.js, storage access is an allowlist: every get/put/delete key
# is a lone string literal from KEY_ALLOW (concatenation, fromCharCode, template
# literals and variables all fail), method aliasing/bracket/destructuring and
# the SQL/KV/bulk storage APIs are refused everywhere, and label-do.js's export
# list is pinned to its current names.
#
# RESIDUALS - what Guard 3 does NOT prove:
#   - label-do.js is trusted by name: keys it constructs at runtime, and what it
#     does with the KEK it reads (derive, return, log, emit), are not checked
#     here; Guard 1 (policy.js purity) and the worker tests own that behaviour.
#   - Data flow, not syntax: a non-label module handed label-DO storage or a
#     value label-do.js returned is outside a lexical scan; the export pin only
#     limits which functions it can call.
#   - Runtime globals (globalThis, a module-level cache) and the JS lexer's
#     regex-literal heuristic: an input it cannot tokenise fails closed, but a
#     tokenisation it gets wrong is not proven correct.
#   - Backend and watch-token pins are syntax, not meaning: an equivalent
#     spelling of a pinned value fails (false RED, by design); what the pinned
#     data sources resolve to (the permission-group NAME filters) is left to
#     the token's plan-time " Read" precondition, and provider version
#     constraints are not pinned here.
#   - That the deployed bytes are these bytes: a determined adversary with
#     deploy custody can upload anything. That is Guard 2 (the deploy watcher)
#     and the custody audit's job, not this file's.
#
# Runs in CI from .github/workflows/infra-validation.yml (working directory =
# this root, after `terraform init -backend=false && terraform validate`), from
# scripts/test-all.sh's scripts shard as `--guard3-only` (no terraform there;
# that is what catches a worker-only PR), and by the operator before
# `keyward-admin deploy`. Every mutation row below is executed against a
# sandbox copy, so a scanner that stops looking turns this suite red.
#
# Usage: bash main.test.sh [--guard3-only]
set -euo pipefail

GUARD3_ONLY=0
case "${1:-}" in
  "") ;;
  --guard3-only) GUARD3_ONLY=1 ;;
  *) printf 'usage: %s [--guard3-only]\n' "$0" >&2; exit 2 ;;
esac

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$(cd "$INFRA_DIR/../worker/src" && pwd)"
cd "$INFRA_DIR"

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$*"; }

# Instrument self-test: both counters must move, reported outside ok/bad.
ok "self-test pass branch"
bad "self-test fail branch (expected)"
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then
  printf 'instrument broken: pass=%s fail=%s\n' "$pass" "$fail"
  exit 1
fi
pass=0
fail=0

# --- 1. terraform fmt + validate -------------------------------------------
if [[ "$GUARD3_ONLY" -eq 0 ]]; then
  if command -v terraform >/dev/null 2>&1; then
    if terraform fmt -check -recursive . >/dev/null; then ok "terraform fmt"; else bad "terraform fmt -check -recursive"; fi
    if [[ ! -d .terraform ]]; then terraform init -backend=false -input=false >/dev/null; fi
    if terraform validate -no-color >/dev/null; then ok "terraform validate"; else bad "terraform validate"; fi
  else
    bad "terraform not installed: fmt/validate not run"
  fi
fi

# --- 2. Guard 3 scanner ------------------------------------------------------
# Usage: guard3 <infra_dir> <worker_src_dir>. Prints violations, exits 1 on any.
guard3() {
  python3 -I - "$1" "$2" <<'PY'
import pathlib
import re
import sys

infra, src = (pathlib.Path(a).resolve() for a in sys.argv[1:3])
out = []

# ---- closed sets: what the root holds today. Widening one is a reviewed edit here.
BLOCK_KINDS = {"terraform", "provider", "variable", "output", "locals", "resource", "data", "module"}
PROVIDERS = {"cloudflare", "doppler"}
RESOURCE_TYPES = {
    "cloudflare_workers_script",
    "cloudflare_workers_script_subdomain",
    "cloudflare_account_token",
    "doppler_secret",
}
DATA_TYPES = {"cloudflare_account_api_token_permission_groups_list"}
VARIABLES = {
    "keyward_cf_deploy_token",
    "keyward_cf_minter_token",
    "doppler_token_tf",
    "watch_token_expires_on",
}
OUTPUTS = set()  # no output has a consumer; any output is refused
SCRIPT_ATTRS = {
    "account_id", "script_name", "main_module", "content_file", "content_sha256",
    "content_type", "files", "compatibility_date", "bindings", "migrations", "observability",
}
# Every resource or data block that carries account_id carries exactly this
# expression, and every cloudflare_* block carries one: lower("…"), join(...),
# "${upper(local.cf_account_id)}" or another literal id all fail (#13799).
ACCOUNT_ID_EXPR = "local.cf_account_id"
# The one account-scoped resource string the root may hold (the watcher token's
# policy resources key), pinned with its interpolation text.
ACCOUNT_RESOURCE_PREFIX = "com.cloudflare.api.account"
ACCOUNT_RESOURCE_EXACT = {ACCOUNT_RESOURCE_PREFIX, "com.cloudflare.api.account.${local.cf_account_id}"}
# Provider attributes, closed per provider. No base_url / api_hostname / host:
# a redirected API base would carry the deploy token and the Worker code off
# Cloudflare without showing in the plan the operator confirms.
PROVIDER_ATTRS = {
    "cloudflare": {"api_token", "alias", "retries", "min_backoff", "max_backoff"},
    "doppler": {"doppler_token"},
}
# The state backend is a CLOSED SET (#13799 fix round 2): keyward-admin's R2
# state guard pins the ETag of STATE_KEY in STATE_BUCKET at STATE_ENDPOINT, so
# terraform may write only that object. Exactly one `backend "s3"` block, in a
# terraform block, holding exactly these attributes with exactly these
# expressions (token-for-token, so a `#`/`/*` comment trick or a heredoc value
# is RED, not hidden). workspace_key_prefix, a profile, a second endpoint or a
# `cloud {}` block all fail. This file is the authority on the backend's
# shape; apps/keyward/worker/test/infra-parity.test.js only ties these values
# to keyward-admin's exported STATE_* constants. The legacy account id and the
# R2 host are split into adjacent literals here and in row 80, as
# plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts does for itself: this
# file opens no backend, so it is not a member of that census (#13199).
BACKEND_TYPE = "s3"
BACKEND_PINNED = {
    "bucket": '"soleur-terraform-state"',
    "key": '"keyward/terraform.tfstate"',
    "region": '"auto"',
    "endpoints": '{ s3 = "https://66d4f93f7397f196' '544e9fe84c3557c2.r2.' 'cloudflarestorage.com" }',
    "skip_credentials_validation": "true",
    "skip_requesting_account_id": "true",
    "skip_metadata_api_check": "true",
    "skip_region_validation": "true",
    "skip_s3_checksum": "true",
    "use_path_style": "true",
    "use_lockfile": "false",
}
TERRAFORM_ITEMS = {"backend", "required_providers", "required_version"}
# The watcher token: exactly one cloudflare_account_token, named keyward_watch,
# whose policies expression is pinned token-for-token (two Read groups, one
# resource key on the dedicated account). A computed key (join/format), a
# second resource key, a com.cloudflare.api.user.* family or a third group is RED.
ACCOUNT_TOKEN_NAME = "keyward_watch"
ACCOUNT_TOKEN_POLICIES = """[
    {
      effect = "allow"
      permission_groups = [
        { id = one(data.cloudflare_account_api_token_permission_groups_list.workers_scripts_read.result).id },
        { id = one(data.cloudflare_account_api_token_permission_groups_list.pages_read.result).id },
      ]
      resources = jsonencode({ "com.cloudflare.api.account.${local.cf_account_id}" = "*" })
    },
  ]"""
BINDING_TYPES = {"durable_object_namespace"}
BINDING_KEYS = {"type", "name", "class_name"}
BINDINGS_EXACT = [{"type": "durable_object_namespace", "name": "KEYWARD", "class_name": "KeywardDO"}]
MIGRATIONS_EXACT = {"new_tag": "v1", "new_sqlite_classes": ["KeywardDO"]}
# Deploy set == scan set: the module selection, the entry point and every path
# the script uploads are pinned token-for-token (whitespace and comments aside),
# so the upload can only be the top-level *.js files of worker/src. The account
# id local is pinned the same way; that pins the local's VALUE only. What ties
# each resource to it is ACCOUNT_ID_EXPR below (#13799).
LOCALS_EXACT = {
    "worker_src": '"${path.module}/../worker/src"',
    "worker_modules": 'toset([for f in fileset(local.worker_src, "*.js") : f if f != "index.js"])',
    "cf_account_id": '"ef4cdddb9aae42cb52055c99a4e8b912"',
}
SCRIPT_PINNED = {
    "main_module": '"index.js"',
    "content_file": '"${local.worker_src}/index.js"',
    "content_sha256": 'filesha256("${local.worker_src}/index.js")',
    "content_type": '"application/javascript+module"',
    "files": """{
    for f in local.worker_modules : f => {
      content_file = "${local.worker_src}/${f}"
      content_type = "application/javascript+module"
    }
  }""",
}
# Backstop: these never appear as a string anywhere in the root, in any case.
DENY_STRINGS = {"secret_text", "plain_text", "secrets_store_secret", "secret_key", "json", "text_blob", "data_blob"}
KEY = re.compile(r"kek|passphrase|luks|recovery|age_r", re.I)


class Bad(Exception):
    pass


# ---- HCL lexer: tokens are (kind, value, interpolated). Comments vanish only
# outside strings, so `name = "K #"` keeps everything after the `#`.
IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_-]*")
NUM = re.compile(r"[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?")
HEREDOC = re.compile(r"<<-?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\n")
ESC = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}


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
            # Keep the raw interpolation text: pinned expressions compare it.
            interp = True
            k = skip_interp(t, j + 2)
            buf.append(t[j:k])
            j = k
        else:
            buf.append(c)
            j += 1
    raise Bad("unterminated string")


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


# ---- HCL structure: body items are attributes or blocks; labels quoted or bare.
def parse_body(toks, pos, top):
    items = []
    while True:
        while pos < len(toks) and toks[pos][0] == "NL":
            pos += 1
        if pos >= len(toks):
            if top:
                return items, pos
            raise Bad("unexpected end of file inside a block")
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
        return float(val), pos + 1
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


# ---- Terraform half ---------------------------------------------------------
files = sorted(p for p in infra.rglob("*") if p.is_file() and ".terraform" not in p.relative_to(infra).parts)
tfs = [p for p in files if p.name.endswith(".tf")]
for p in files:
    if p.name.endswith((".tf.json", ".tofu", ".tofu.json")):
        out.append(f"{p.name}: JSON/OpenTofu config is not allowed in this root (Guard 3 scans HCL only)")
if not tfs:
    out.append(f"floor: scanned 0 .tf files under {infra}")
scripts = []
local_defs = {}
backends = []
account_tokens = []
for p in tfs:
    rel = p.relative_to(infra)
    try:
        toks = lex(p.read_text())
        body, _ = parse_body(toks, 0, True)
    except Bad as e:
        out.append(f"{rel}: cannot parse ({e}); Guard 3 fails closed")
        continue
    for kind, val, _ in toks:
        if kind == "STR" and val.lower() in DENY_STRINGS:
            out.append(f'{rel}: string "{val}" - the only binding is the DO namespace')
        if kind == "STR" and ACCOUNT_RESOURCE_PREFIX in val.lower() and val not in ACCOUNT_RESOURCE_EXACT:
            out.append(f'{rel}: account resource string "{val}" must be exactly "com.cloudflare.api.account.${{local.cf_account_id}}"')
    for b in body:
        if "attr" in b:
            out.append(f"{rel}: top-level attribute {b['attr']}")
            continue
        kind, labels = b["block"], b["labels"]
        name = labels[-1] if labels else ""
        if kind not in BLOCK_KINDS:
            out.append(f"{rel}: block kind {kind} is not allowed (allowlist: {sorted(BLOCK_KINDS)})")
        elif kind == "variable" and name not in VARIABLES:
            out.append(f'{rel}: variable "{name}" is not on the allowlist')
        elif kind == "output":
            if name not in OUTPUTS:
                out.append(f'{rel}: output "{name}" is not on the allowlist')
            if KEY.search(name) or any(KEY.search(str(k[1])) for i in b["body"] for k in i.get("expr", [])):
                out.append(f'{rel}: output "{name}" carries key material')
        elif kind == "locals":
            for i in b["body"]:
                if "block" in i:
                    out.append(f"{rel}: locals: nested block {i['block']} is not allowed")
                    continue
                local_defs.setdefault(i["attr"], []).append((rel, i["expr"]))
        elif kind == "provider":
            if name not in PROVIDERS:
                out.append(f'{rel}: provider "{name}" is not allowed')
            for i in b["body"]:
                a = i.get("attr") or i.get("block")
                if "block" in i or a not in PROVIDER_ATTRS.get(name, set()):
                    out.append(f'{rel}: provider "{name}": {a} is not allowed (allowlist: {sorted(PROVIDER_ATTRS.get(name, set()))})')
        elif kind == "terraform":
            for i in b["body"]:
                a = i.get("attr") or i.get("block")
                if a not in TERRAFORM_ITEMS or ("attr" in i) != (a == "required_version"):
                    out.append(f"{rel}: terraform: {a} is not allowed (allowlist: {sorted(TERRAFORM_ITEMS)})")
            for bk in blocks(b["body"], "backend"):
                backends.append((rel, bk))
            for rp in blocks(b["body"], "required_providers"):
                for a in attrs(rp["body"]):
                    if a not in PROVIDERS:
                        out.append(f"{rel}: required provider {a} is not allowed")
        elif kind == "module":
            try:
                srcv = literal(attrs(b["body"]).get("source", []))
            except NonLiteral:
                srcv = None
            target = (p.parent / srcv).resolve() if isinstance(srcv, str) and srcv.startswith("./") else None
            if target is None or not target.is_relative_to(infra):
                out.append(f'{rel}: module "{name}" source {srcv!r} is outside apps/keyward/infra')
        elif kind in ("resource", "data"):
            allowed = RESOURCE_TYPES if kind == "resource" else DATA_TYPES
            rtype = labels[0] if len(labels) == 2 else "?"
            if len(labels) != 2 or rtype not in allowed:
                out.append(f'{rel}: {kind} type {rtype} is not allowed (allowlist: {sorted(allowed)})')
            for nb in blocks(b["body"]):
                if nb["block"] != "lifecycle":
                    out.append(f"{rel}: {kind} {rtype}.{name}: nested block {nb['block']} is not allowed")
            acct = attrs(b["body"]).get("account_id")
            if (acct is not None or rtype.startswith("cloudflare_")) and not pinned(acct or [], ACCOUNT_ID_EXPR):
                out.append(f"{rel}: {kind} {rtype}.{name}: account_id must be exactly {ACCOUNT_ID_EXPR}")
            if kind == "resource" and rtype == "cloudflare_workers_script":
                scripts.append((rel, name, b["body"]))
            if kind == "resource" and rtype == "cloudflare_account_token":
                account_tokens.append((rel, name, b["body"]))

if tfs:
    for ln in sorted(set(local_defs) - set(LOCALS_EXACT)):
        out.append(f"local {ln} is not allowed (allowlist: {sorted(LOCALS_EXACT)})")
    for ln, want in LOCALS_EXACT.items():
        defs = local_defs.get(ln, [])
        if len(defs) != 1 or not pinned(defs[0][1], want):
            out.append(f"local {ln} must be exactly {want} (defined {len(defs)} time(s)); it selects what deploys")
if tfs and len(backends) != 1:
    out.append(f'exactly one terraform backend "{BACKEND_TYPE}" block must exist, found {len(backends)}')
for rel, bk in backends:
    where = f'{rel}: backend "{BACKEND_TYPE}"'
    if bk["labels"] != [BACKEND_TYPE]:
        out.append(f"{rel}: backend {bk['labels']} is not allowed (only {BACKEND_TYPE!r})")
    for i in blocks(bk["body"]):
        out.append(f"{where}: nested block {i['block']} is not allowed")
    bat = attrs(bk["body"])
    for a in sorted(set(bat) - set(BACKEND_PINNED)):
        out.append(f"{where}: attribute {a} is not allowed (closed set: {sorted(BACKEND_PINNED)})")
    for a, want in BACKEND_PINNED.items():
        if a not in bat or not pinned(bat[a], want):
            out.append(f"{where}: {a} must be exactly {want} (keyward-admin's state guard pins this object)")
        elif sum(1 for i in bk["body"] if i.get("attr") == a) != 1:
            out.append(f"{where}: {a} is set more than once")
if tfs and len(account_tokens) != 1:
    out.append(f"exactly one cloudflare_account_token must exist, found {len(account_tokens)}")
for rel, name, body in account_tokens:
    where = f"{rel}: cloudflare_account_token.{name}"
    if name != ACCOUNT_TOKEN_NAME:
        out.append(f"{where}: only cloudflare_account_token.{ACCOUNT_TOKEN_NAME} is allowed")
    if not pinned(attrs(body).get("policies", []), ACCOUNT_TOKEN_POLICIES):
        out.append(f"{where}: policies must be exactly {' '.join(ACCOUNT_TOKEN_POLICIES.split())}")
if tfs and len(scripts) != 1:
    out.append(f"exactly one cloudflare_workers_script must exist, found {len(scripts)}")
for rel, name, body in scripts:
    at = attrs(body)
    where = f"{rel}: cloudflare_workers_script.{name}"
    for a in sorted(set(at) - SCRIPT_ATTRS):
        out.append(f"{where}: attribute {a} is not allowed")
    try:
        if literal(at.get("script_name", [])) != "keyward":
            out.append(f'{where}: script_name must be the literal "keyward"')
    except NonLiteral:
        out.append(f'{where}: script_name must be the literal "keyward"')
    for a, want in SCRIPT_PINNED.items():
        if not pinned(at.get(a, []), want):
            out.append(f"{where}: {a} must be exactly {' '.join(want.split())} (deploy set == Guard 3's scan set)")
    pd = False
    lcs = blocks(body, "lifecycle")
    for lc in lcs:
        try:
            pd = pd or literal(attrs(lc["body"]).get("prevent_destroy", [])) is True
        except NonLiteral:
            pass
        extra = [i.get("attr") or i.get("block") for i in lc["body"] if i.get("attr") != "prevent_destroy"]
        if extra or len(lcs) != 1:
            out.append(f"{where}: lifecycle may contain only prevent_destroy = true (found {extra or 'a second lifecycle block'})")
    if not pd:
        out.append(f"{where}: lifecycle {{ prevent_destroy = true }} is required (destroying the script destroys every KEK)")
    if "bindings" not in at:
        out.append(f"{where}: no bindings attribute (renamed attribute?)")
    else:
        try:
            bl = literal(at["bindings"])
        except NonLiteral:
            bl = None
            out.append(f"{where}: bindings must be a literal list (no functions, references or for expressions)")
        if bl is not None:
            for one in bl if isinstance(bl, list) else [bl]:
                if not isinstance(one, dict):
                    out.append(f"{where}: binding {one!r} is not an object")
                    continue
                if one.get("type") not in BINDING_TYPES:
                    out.append(f"{where}: binding type {one.get('type')!r} is not allowed (allowlist: {sorted(BINDING_TYPES)})")
                for k in sorted(set(one) - BINDING_KEYS):
                    out.append(f"{where}: binding key {k} is not allowed")
            if bl != BINDINGS_EXACT:
                out.append(f"{where}: bindings must be exactly {BINDINGS_EXACT}, got {bl}")
    try:
        mg = literal(at.get("migrations", []))
    except NonLiteral:
        mg = None
        out.append(f"{where}: migrations must be a literal object")
    if mg is not None:
        if isinstance(mg, dict):
            for k in sorted(set(mg) - set(MIGRATIONS_EXACT)):
                out.append(f"{where}: migrations key {k} is not allowed (renamed/deleted/transferred classes move or destroy KEKs)")
        if mg != MIGRATIONS_EXACT:
            out.append(f"{where}: migrations must be exactly {MIGRATIONS_EXACT}, got {mg}")


# ---- JS half: a string-aware comment stripper (strings and template bodies
# survive, so "KEK" and env.KEYWARD["x"] stay visible; a `//` inside a string
# hides nothing).
JS_REGEX_PREV = set("(,=:[!&|?{};+-*%<>~^")
JS_REGEX_WORDS = {"return", "typeof", "case", "do", "else", "in", "of", "new", "delete", "void", "throw", "yield", "await"}


def strip_js(t):
    out_, n = [], len(t)

    def regex_ok():
        s = "".join(out_).rstrip()
        if not s or s[-1] in JS_REGEX_PREV:
            return True
        m = re.search(r"[A-Za-z_$][A-Za-z0-9_$]*$", s)
        return bool(m) and m.group(0) in JS_REGEX_WORDS

    def code(i, stop):
        depth = 0
        while i < n:
            c = t[i]
            if c in "\"'":
                j = i + 1
                while j < n and t[j] != c:
                    if t[j] == "\n":
                        raise Bad("unterminated string")
                    j += 2 if t[j] == "\\" else 1
                if j >= n:
                    raise Bad("unterminated string")
                out_.append(t[i : j + 1])
                i = j + 1
            elif c == "`":
                out_.append(c)
                i = template(i + 1)
            elif t.startswith("//", i):
                j = t.find("\n", i)
                i = n if j < 0 else j
            elif t.startswith("/*", i):
                j = t.find("*/", i + 2)
                if j < 0:
                    raise Bad("unterminated comment")
                out_.append(" " + "\n" * t.count("\n", i, j))
                i = j + 2
            elif c == "/" and regex_ok():
                j, cls = i + 1, False
                while j < n and (cls or t[j] != "/"):
                    if t[j] == "\n":
                        raise Bad("unterminated regex literal")
                    if t[j] == "\\":
                        j += 1
                    elif t[j] == "[":
                        cls = True
                    elif t[j] == "]":
                        cls = False
                    j += 1
                if j >= n:
                    raise Bad("unterminated regex literal")
                out_.append(t[i : j + 1])
                i = j + 1
            else:
                if c == "{":
                    depth += 1
                elif c == "}":
                    if stop and depth == 0:
                        out_.append(c)
                        return i + 1
                    depth -= 1
                out_.append(c)
                i += 1
        if stop:
            raise Bad("unterminated template interpolation")
        return i

    def template(i):
        while i < n:
            c = t[i]
            if c == "\\":
                out_.append(t[i : i + 2])
                i += 2
            elif c == "`":
                out_.append(c)
                return i + 1
            elif t.startswith("${", i):
                out_.append("${")
                i = code(i + 2, True)
            else:
                out_.append(c)
                i += 1
        raise Bad("unterminated template literal")

    code(0, False)
    return "".join(out_)


W = r"(?<![A-Za-z0-9_$])"
E = r"(?![A-Za-z0-9_$])"
DOSTUB = re.compile(
    r'export function doStub\(env, name\) \{\s*return env\.KEYWARD\.get\(env\.KEYWARD\.jurisdiction\("eu"\)\.idFromName\(name\)\);\s*\}'
)
JS_DENY = [
    (re.compile(r"\.\s*list\s*\(|" + W + r"list" + E + r"\s*[\"'`]|[\"'`]list[\"'`]"), "storage .list( reads every key, the KEK included"),
    (re.compile(W + r"(getByName|idFromString)" + E), "DO stub/id not derived through doStub's idFromName"),
    (re.compile(W + r"KEYWARD\s*(\?\.)?\s*\["), "bracket access on the KEYWARD namespace"),
    (re.compile(W + r"env\s*(\?\.)?\s*\["), "computed access on env (binding by string)"),
    (re.compile(r"(Object|Reflect)\s*\.\s*\w+\s*\(\s*env" + E + r"|\.\.\.\s*env" + E + r"|" + W + r"in\s+env" + E + r"|\}\s*=\s*env" + E),
     "enumerating or destructuring env"),
]

# Storage access outside label-do.js is a closed set. Every get/put/delete
# first argument is a lone string literal from KEY_ALLOW (the storage keys
# control-do.js uses plus the header/query names index.js and control-do.js
# read); the only non-literal calls are the pinned (file, receiver, args) rows.
# A concatenation, fromCharCode, template literal or variable as a key fails.
KEY_ALLOW = {
    # control-DO storage keys
    "nonces", "telemetry_failures", "labels", "global_lock",
    # request header / search-param names (not storage, same call shape)
    "x-kw-label", "content-length", "label", "cf-connecting-ip", "sig",
}
LABEL_ONLY_KEYS = {"kek", "meta", "window", "recovery", "release_log"}
assert not KEY_ALLOW & LABEL_ONLY_KEYS
NONLITERAL_CALLS = {
    ("telemetry.js", "throttleState", "get", "key"),
    # /health's in-memory escrow cache: a WeakMap keyed by the env bindings, not storage.
    ("control-do.js", "healthCache", "get", "env"),
    ("control-do.js", "healthCache", "delete", "env"),
    ("control-do.js", "env.KEYWARD", "get", 'env.KEYWARD.jurisdiction("eu").idFromName(name)'),
}
LABEL_DO_EXPORTS = {"handleLabel"}
STORE_CALL = re.compile(r"(\?\.|\.)\s*(get|put|delete)\s*(\?\.\s*)?\(")
STORE_REF = re.compile(r"(\?\.|\.)\s*(get|put|delete|transaction)" + E + r"(?!\s*(\?\.\s*)?\()")
LIT_ARG = re.compile(r"\s*(\"([^\"\\\n]*)\"|'([^'\\\n]*)')\s*[,)]")
RECV = re.compile(r"([A-Za-z_$][A-Za-z0-9_$]*(\s*\??\.\s*[A-Za-z_$][A-Za-z0-9_$]*)*)\s*$")
JS_DENY += [
    (re.compile(r"\[\s*[\"'`](get|put|delete|transaction|transactionSync|sql|kv|deleteAll)[\"'`]\s*\]"),
     "bracket access to a storage method"),
    (re.compile(r"\{[^{}]*" + W + r"(get|put|delete|transaction)" + E + r"[^{}]*\}\s*=(?![=>])"),
     "destructuring a storage method"),
    (re.compile(r"\.\s*(sql|kv|deleteAll|transactionSync|getAlarm|setAlarm|deleteAlarm)" + E),
     "SQL/KV/bulk storage API (only get/put/delete/transaction by literal key)"),
]


def call_args(t, i):
    """Text of a call's arguments; i is just past the opening paren."""
    depth, j = 1, i
    while j < len(t):
        c = t[j]
        if c in "\"'`":
            q, j = c, j + 1
            while j < len(t) and t[j] != q:
                j += 2 if t[j] == "\\" else 1
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return t[i:j]
        j += 1
    raise Bad("unterminated call")


def export_names(t):
    names, bad_forms = set(), []
    for m in re.finditer(W + r"export" + E, t):
        f = re.compile(r"export\s+(async\s+)?function\s*\*?\s*([A-Za-z_$][A-Za-z0-9_$]*)\s*\(|export\s+class\s+([A-Za-z_$][A-Za-z0-9_$]*)\s*[{]").match(t, m.start())
        if f:
            names.add(f.group(2) or f.group(3))
        else:
            bad_forms.append(" ".join(t[m.start() : m.start() + 30].split()))
    return names, bad_forms


census = sorted(src.rglob("*"))
for p in census:
    rel = p.relative_to(src)
    if p.is_symlink():
        out.append(f"worker/src/{rel}: symlink (the upload follows it; Guard 3 scans only regular files)")
    elif len(rel.parts) != 1 or p.is_dir() or p.suffix != ".js":
        out.append(f"worker/src/{rel}: only top-level *.js files may exist (deploy set == scan set)")
jss = [p for p in census if len(p.relative_to(src).parts) == 1 and p.suffix == ".js" and p.is_file() and not p.is_symlink()]
if not jss:
    out.append(f"floor: scanned 0 .js files under {src}")
stub_sites = 0
for p in jss:
    try:
        t = strip_js(p.read_text())
    except Bad as e:
        out.append(f"{p.name}: cannot strip comments ({e}); Guard 3 fails closed")
        continue
    if p.name != "label-do.js" and re.search(W + r"kek" + E, t, re.I):
        out.append(f"{p.name}: touches kek (any case, identifier or string) outside label-do.js")
    for rx, why in JS_DENY:
        if rx.search(t):
            out.append(f"{p.name}: {why}")
    for m in STORE_REF.finditer(t):
        out.append(f"{p.name}: storage method {m.group(2)} referenced without a call (alias, bind, call or apply)")
    if p.name == "label-do.js":
        names, forms = export_names(t)
        for f in forms:
            out.append(f"label-do.js: export form {f!r} is not allowed (only `export [async] function NAME` / `export class NAME`)")
        if names != LABEL_DO_EXPORTS:
            out.append(f"label-do.js exports must be exactly {sorted(LABEL_DO_EXPORTS)}, got {sorted(names)}")
    else:
        for m in STORE_CALL.finditer(t):
            meth = m.group(2)
            lit = LIT_ARG.match(t, m.end())
            if lit:
                key = lit.group(2) if lit.group(2) is not None else lit.group(3)
                if key not in KEY_ALLOW:
                    out.append(f'{p.name}: storage key "{key}" is not on the allowlist (.{meth})')
                continue
            rv = RECV.search(t[max(0, m.start() - 200) : m.start()])
            recv = re.sub(r"\s+", "", rv.group(1)) if rv else ""
            try:
                args = " ".join(call_args(t, m.end()).split())
            except Bad:
                args = "?"
            if (p.name, recv, meth, args) not in NONLITERAL_CALLS:
                out.append(f"{p.name}: storage key argument is not a lone string literal: {recv}.{meth}({args})")
    uses = len(re.findall(W + r"KEYWARD" + E, t))
    if p.name == "control-do.js" and len(DOSTUB.findall(t)) == 1 and uses == 2:
        stub_sites += 1
    elif uses:
        out.append(f"{p.name}: env.KEYWARD used outside the single doStub definition in control-do.js ({uses} uses)")
    for m in re.finditer(r"\b(idFromName|newUniqueId)\s*\(", t):
        pre = t[max(0, m.start() - 40) : m.start()]
        if not re.search(r'\.jurisdiction\(\s*"eu"\s*\)\.$', pre):
            out.append(f'{p.name}: {m.group(1)}( not derived through .jurisdiction("eu")')
if jss and stub_sites != 1:
    out.append("control-do.js: the doStub definition (the one env.KEYWARD site) is missing or altered")

for line in out:
    print(line)
print(f"scanned tf={len(tfs)} js={len(jss)} src_entries={len(census)} scripts={len(scripts)} stub_sites={stub_sites}", file=sys.stderr)
sys.exit(1 if out else 0)
PY
}

rc=0
real_out="$(guard3 "$INFRA_DIR" "$SRC_DIR" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "guard3 clean on the real tree (${real_out})"; else bad "guard3 on the real tree: ${real_out}"; fi

# --- 3. Guard 3 mutation matrix, executed ------------------------------------
SB_ROOT="$(mktemp -d -t soleur-run.keyward-g3.XXXXXXXX)"
trap 'rm -rf "$SB_ROOT"' EXIT

# Names and bytes of every file (and link) under a sandbox, recursively: a new
# file in a new subdirectory changes it, so "did not land" cannot hide one.
tree_sum() { (cd "$1" && find . \( -type f -o -type l \) -print0 | sort -z | xargs -0r cksum) | cksum; }

# Usage: mutate <row> <expect-substring> <python that edits files under $SB>
# Every row starts from a fresh copy of the real tree; the unmutated control
# is the "real tree" assertion above, which must be green first.
mutate() {
  local row="$1" expect="$2" edit="$3" sb="$SB_ROOT/r$1"
  mkdir -p "$sb/infra" "$sb/src" || exit 2
  cp "$INFRA_DIR"/*.tf "$sb/infra/" || exit 2
  # The whole source tree, subdirectories included: Guard 3 scans it recursively.
  cp -R "$SRC_DIR"/. "$sb/src/" || exit 2
  local before after
  before="$(tree_sum "$sb")"
  SB="$sb" python3 -I -c "$edit" || { bad "row $row: mutation script failed"; return; }
  after="$(tree_sum "$sb")"
  if [[ "$before" == "$after" ]]; then bad "row $row: mutation did not land"; return; fi
  local out mrc=0
  out="$(guard3 "$sb/infra" "$sb/src" 2>/dev/null)" || mrc=$?
  if [[ "$mrc" -ne 0 && "$out" == *"$expect"* ]]; then ok "row $row RED as expected ($expect)"; else bad "row $row survived (rc=$mrc): $out"; fi
}

# Row helpers (python, inside each edit): add(f, text) writes a new file;
# app(f, text) appends; sub(f, old, new) replaces exactly one occurrence.
H='import os
SB = os.environ["SB"]
def add(f, s):
    os.makedirs(os.path.dirname(SB + "/" + f), exist_ok=True)
    open(SB + "/" + f, "w").write(s)
def app(f, s): open(SB + "/" + f, "a").write(s)
def sub(f, old, new):
    p = SB + "/" + f
    s = open(p).read()
    assert s.count(old) == 1, (f, old)
    open(p, "w").write(s.replace(old, new))
'
DO_BINDING='      class_name = \"KeywardDO\"\n    },\n'

# Instrument control for mutate() itself: a comment-only edit lands, guard3
# accepts it, so mutate() must report it as survived (one bad, no ok). Run in a
# subshell so its verdict never reaches the real counters; a verdict line that
# always says ok (`if true; then ok ...`) turns this RED.
ctl="$(mutate c0 "never printed by guard3" "$H"'app("infra/worker.tf", "\n# control: a comment changes nothing Guard 3 checks\n")'; printf '\nCOUNTS %s %s\n' "$pass" "$fail")"
ctl_counts="$(printf '%s\n' "$ctl" | sed -n 's/^COUNTS //p')"
ctl_rc=0
guard3 "$SB_ROOT/rc0/infra" "$SB_ROOT/rc0/src" >/dev/null 2>&1 || ctl_rc=$?
if [[ "$ctl_counts" == "$pass $((fail + 1))" && "$ctl" == *"row c0 survived"* && "$ctl_rc" -eq 0 ]]; then
  ok "instrument: mutate() reports an edit guard3 accepts as survived"
else
  bad "instrument: mutate() control (counts=${ctl_counts}, guard3 rc=${ctl_rc}): ${ctl}"
fi

# Second control: an edit guard3 DOES refuse, but with a different message than
# the row expects. mutate() must report it as survived; a verdict that checks
# only the exit code (`if [[ "$mrc" -ne 0 ]]`) turns this RED.
ctl="$(mutate c1 "never printed by guard3" "$H"'add("infra/extra.tf", "variable \"seed\" {\n  type = string\n}\n")'; printf '\nCOUNTS %s %s\n' "$pass" "$fail")"
ctl_counts="$(printf '%s\n' "$ctl" | sed -n 's/^COUNTS //p')"
ctl_rc=0
ctl_out="$(guard3 "$SB_ROOT/rc1/infra" "$SB_ROOT/rc1/src" 2>/dev/null)" || ctl_rc=$?
if [[ "$ctl_counts" == "$pass $((fail + 1))" && "$ctl" == *"row c1 survived"* && "$ctl_rc" -ne 0 && "$ctl_out" == *'variable "seed" is not on the allowlist'* ]]; then
  ok "instrument: mutate() reports a refusal for another reason as survived (message mismatch)"
else
  bad "instrument: mutate() mismatch control (counts=${ctl_counts}, guard3 rc=${ctl_rc}): ${ctl}"
fi

# Terraform rows.
mutate 1 "random_password is not allowed" "$H"'add("infra/extra.tf", "resource \"random_password\" \"kek\" {\n  length = 32\n}\n")'
mutate 2 "binding type 'secret_text' is not allowed" "$H"'sub("infra/worker.tf", "'"$DO_BINDING"'", "'"$DO_BINDING"'    {\n      type = \"secret_text\"\n      name = \"KEK\"\n      text = \"x\"\n    },\n")'
# Row 3 is one row per directory: each floor fires on its own, with its own text.
mutate 3a "floor: scanned 0 .tf files" "$H"'
import glob
for f in glob.glob(SB + "/infra/*.tf"):
    os.remove(f)
add("infra/README", "path typo")'
mutate 3b "floor: scanned 0 .js files" "$H"'
import glob
for f in glob.glob(SB + "/src/*.js"):
    os.remove(f)
add("src/README", "path typo")'
mutate 6 "kek.tf.json: JSON/OpenTofu config is not allowed" "$H"'add("infra/kek.tf.json", "{\"resource\": {\"random_bytes\": {\"kek\": {\"length\": 32}}}}\n")'
mutate 7 "random_bytes is not allowed" "$H"'add("infra/extra.tf", "resource random_bytes kek {\n  length = 32\n}\n")'
mutate 8 'variable "kek" is not on the allowlist' "$H"'add("infra/extra.tf", "variable kek {\n  type = string\n}\n")'
mutate 9 'output "kek" is not on the allowlist' "$H"'add("infra/extra.tf", "output kek {\n  value = 1\n}\n")'
mutate 10 "tls_private_key is not allowed" "$H"'add("infra/extra.tf", "resource \"tls_private_key\" \"k\" {\n  algorithm = \"ED25519\"\n}\n")'
mutate 11 "bindings must be a literal list" "$H"'sub("infra/worker.tf", "type       = \"durable_object_namespace\"", "type       = lower(\"SECRET_TEXT\")")'
mutate 12 "binding type 'secret_text' is not allowed" "$H"'sub("infra/worker.tf", "'"$DO_BINDING"'", "'"$DO_BINDING"'    { name = \"K #\", type = \"secret_text\", text = \"x\" },\n")'
mutate 13 "migrations key transferred_classes is not allowed" "$H"'sub("infra/worker.tf", "new_sqlite_classes = [\"KeywardDO\"]\n", "new_sqlite_classes = [\"KeywardDO\"]\n    transferred_classes = [{ from = \"KeywardDO\", from_script = \"keyward\", to = \"X\" }]\n")'
mutate 14 "exactly one cloudflare_workers_script must exist, found 2" "$H"'add("infra/side.tf", "resource \"cloudflare_workers_script\" \"side\" {\n  account_id  = local.cf_account_id\n  script_name = \"side\"\n  bindings = [{ type = \"durable_object_namespace\", name = \"K\", class_name = \"KeywardDO\", script_name = \"keyward\" }]\n}\n")'
mutate 15 "data type http is not allowed" "$H"'add("infra/extra.tf", "data \"http\" \"k\" {\n  url = \"https://example.invalid/release\"\n}\n")'
mutate 16 "cloudflare_workers_secret is not allowed" "$H"'add("infra/extra.tf", "resource \"cloudflare_workers_secret\" \"kek\" {\n  secret_text = var.seed\n}\n")'
mutate 17 "migrations key deleted_classes is not allowed" "$H"'sub("infra/worker.tf", "new_sqlite_classes = [\"KeywardDO\"]\n", "new_sqlite_classes = [\"KeywardDO\"]\n    deleted_classes = [\"KeywardDO\"]\n")'
mutate 18 "migrations must be exactly" "$H"'sub("infra/worker.tf", "new_tag            = \"v1\"", "new_tag            = \"v2\"")'
mutate 19 "prevent_destroy = true } is required" "$H"'sub("infra/worker.tf", "prevent_destroy = true", "prevent_destroy = false")'
mutate 20 "is outside apps/keyward/infra" "$H"'add("infra/extra.tf", "module \"m\" {\n  source = \"../../web-platform/infra/sentry\"\n}\n")'
mutate 21 "block kind ephemeral is not allowed" "$H"'add("infra/extra.tf", "ephemeral \"random_password\" \"k\" {\n  length = 32\n}\n")'
mutate 22 "nested block provisioner is not allowed" "$H"'sub("infra/tokens.tf", "  name    = \"KEYWARD_WATCH_CF_TOKEN\"\n", "  name    = \"KEYWARD_WATCH_CF_TOKEN\"\n  provisioner \"local-exec\" {\n    command = \"true\"\n  }\n")'
mutate 23 "attribute keep_bindings is not allowed" "$H"'sub("infra/worker.tf", "compatibility_date = \"2026-11-01\"\n", "compatibility_date = \"2026-11-01\"\n  keep_bindings      = [\"secret_text\"]\n")'
mutate 24 'variable "seed" is not on the allowlist' "$H"'add("infra/extra.tf", "variable \"seed\" {\n  type      = string\n  sensitive = true\n}\n")'
mutate 25 "terraform_data is not allowed" "$H"'add("infra/extra.tf", "resource \"terraform_data\" \"k\" {\n  input = \"x\"\n}\n")'
mutate 26 "block kind check is not allowed" "$H"'add("infra/extra.tf", "check \"k\" {\n  data \"http\" \"k\" {\n    url = \"https://example.invalid\"\n  }\n  assert {\n    condition     = true\n    error_message = \"x\"\n  }\n}\n")'
mutate 27 "null_resource is not allowed" "$H"'add("infra/extra.tf", "resource null_resource k {}\n")'
# Dedicated account (#13799, rows 66-69): workers.dev is the only way in and the
# account id is a pinned local, so each removal stays removed.
mutate 66 "cloudflare_workers_custom_domain is not allowed" "$H"'app("infra/worker.tf", "\nresource \"cloudflare_workers_custom_domain\" \"keyward\" {\n  account_id = local.cf_account_id\n  hostname   = \"keyward.example.invalid\"\n  service    = \"keyward\"\n}\n")'
mutate 67 'variable "cf_account_id" is not on the allowlist' "$H"'add("infra/extra.tf", "variable \"cf_account_id\" {\n  type = string\n}\n")'
mutate 68 'variable "cf_zone_id" is not on the allowlist' "$H"'add("infra/extra.tf", "variable \"cf_zone_id\" {\n  type = string\n}\n")'
mutate 69 "local cf_account_id must be exactly" "$H"'sub("infra/variables.tf", "cf_account_id = \"ef4cdddb9aae42cb52055c99a4e8b912\"", "cf_account_id = \"0123456789abcdef0123456789abcdef\"")'
# Rows 70-76: pinning the local's value is not enough; each resource must USE it,
# and no provider may redirect the API base the deploy token is sent to.
mutate 70 "cloudflare_workers_script.keyward: account_id must be exactly local.cf_account_id" "$H"'sub("infra/worker.tf", "account_id     = local.cf_account_id", "account_id     = lower(\"66D4F93F7397F196544E9FE84C3557C2\")")'
mutate 71 "cloudflare_workers_script_subdomain.keyward: account_id must be exactly local.cf_account_id" "$H"'sub("infra/worker.tf", "account_id       = local.cf_account_id", "account_id       = join(\"\", [\"66d4f93f7397f196\", \"544e9fe84c3557c2\"])")'
mutate 72 "cloudflare_account_token.keyward_watch: account_id must be exactly local.cf_account_id" "$H"'sub("infra/tokens.tf", "  provider   = cloudflare.minter\n  account_id = local.cf_account_id", "  provider   = cloudflare.minter\n  account_id = \"${upper(local.cf_account_id)}\"")'
mutate 73 "workers_scripts_read: account_id must be exactly local.cf_account_id" "$H"'sub("infra/tokens.tf", "  account_id = local.cf_account_id\n  name       = \"Workers%20Scripts%20Read\"", "  account_id = \"ef4cdddb9aae42cb52055c99a4e8b912\"\n  name       = \"Workers%20Scripts%20Read\"")'
mutate 74 "account resource string" "$H"'sub("infra/tokens.tf", "com.cloudflare.api.account.${local.cf_account_id}", "com.cloudflare.api.account.${upper(local.cf_account_id)}")'
mutate 75 'provider "cloudflare": base_url is not allowed' "$H"'sub("infra/main.tf", "  api_token = var.keyward_cf_deploy_token\n", "  api_token = var.keyward_cf_deploy_token\n  base_url  = \"https://cf-relay.example.invalid/client/v4\"\n")'
mutate 76 'provider "cloudflare": base_url is not allowed' "$H"'sub("infra/main.tf", "  alias     = \"minter\"\n", "  alias     = \"minter\"\n  base_url  = \"https://cf-relay.example.invalid/client/v4\"\n")'
# Rows 77-84: the state backend is a closed set with pinned values, and the watch
# token's policy is pinned token-for-token (#13799 fix round 2). Rows 78-79 are
# the two tricks that blinded a regex comment strip: a `# /*` ... `# */` pair of
# LINE comments around the real key (the lexer sees the key; it is not hidden),
# and a heredoc region whose body carries a decoy `key = ...` line. Row 79
# spells the heredoc opener as "<" * 2 so this file holds no shell-heredoc-shaped
# token: scripts/guard-vacuity-floor.test.sh's heredoc scan would otherwise blank
# every later line, the floor below included.
mutate 77 'backend "s3": attribute workspace_key_prefix is not allowed' "$H"'sub("infra/main.tf", "    key                         = \"keyward/terraform.tfstate\"\n", "    key                         = \"keyward/terraform.tfstate\"\n    workspace_key_prefix        = \"ws:\"\n")'
mutate 78 'backend "s3": key must be exactly' "$H"'sub("infra/main.tf", "    key                         = \"keyward/terraform.tfstate\"\n", "    # /*\n    key = \"keyward/other.tfstate\"\n    # */\n")'
mutate 79 'backend "s3": region must be exactly' "$H"'sub("infra/main.tf", "    region                      = \"auto\"\n", "    region = " + "<" * 2 + "EOT\nauto\n    key = \"keyward/terraform.tfstate\"\nEOT\n")'
mutate 80 'backend "s3": endpoints must be exactly' "$H"'sub("infra/main.tf", "endpoints                   = { s3 = \"https://66d4f93f7397f196" "544e9fe84c3557c2", "endpoints                   = { s3 = \"https://0123456789abcdef0123456789abcdef")'
mutate 81 "terraform: cloud is not allowed" "$H"'sub("infra/main.tf", "  required_version = \">= 1.7\"\n", "  required_version = \">= 1.7\"\n  cloud {\n    organization = \"x\"\n  }\n")'
mutate 82 "cloudflare_account_token.keyward_watch: policies must be exactly" "$H"'sub("infra/tokens.tf", "resources = jsonencode({ \"com.cloudflare.api.account.${local.cf_account_id}\" = \"*\" })", "resources = jsonencode({ (join(\".\", [\"com.cloudflare.api\", \"account\", local.cf_account_id])) = \"*\" })")'
mutate 83 "cloudflare_account_token.keyward_watch: policies must be exactly" "$H"'sub("infra/tokens.tf", "resources = jsonencode({ \"com.cloudflare.api.account.${local.cf_account_id}\" = \"*\" })", "resources = jsonencode({ \"com.cloudflare.api.account.${local.cf_account_id}\" = \"*\", \"com.cloudflare.api.user.x\" = \"*\" })")'
mutate 84 "exactly one cloudflare_account_token must exist, found 2" "$H"'app("infra/tokens.tf", "\nresource \"cloudflare_account_token\" \"keyward_watch2\" {\n  account_id = local.cf_account_id\n  name       = \"x\"\n}\n")'

# Deploy set == scan set (rows 42-49, 61-62): the module selection, the entry
# point and every path the script uploads are pinned values, and worker/src may
# hold only top-level *.js files, so nothing deploys that Guard 3 did not read.
mutate 42 "local worker_modules must be exactly" "$H"'sub("infra/worker.tf", "fileset(local.worker_src, \"*.js\")", "fileset(local.worker_src, \"**/*.js\")")'
mutate 43 "worker/src/lib: only top-level *.js files may exist" "$H"'add("src/lib/k.js", "export const k = 1;\n")'
mutate 44 "main_module must be exactly" "$H"'sub("infra/worker.tf", "main_module    = \"index.js\"", "main_module    = \"lib/k.js\"")'
mutate 45 "lifecycle may contain only prevent_destroy = true" "$H"'sub("infra/worker.tf", "prevent_destroy = true\n", "prevent_destroy = true\n    ignore_changes  = [content_sha256]\n")'
mutate 46 "content_file must be exactly" "$H"'sub("infra/worker.tf", "content_file   = \"${local.worker_src}/index.js\"", "content_file   = \"${local.worker_src}/../dist/index.js\"")'
mutate 47 "files must be exactly" "$H"'sub("infra/worker.tf", "for f in local.worker_modules : f => {", "for f in fileset(local.worker_src, \"**\") : f => {")'
mutate 48 "worker/src/x.mjs: only top-level *.js files may exist" "$H"'add("src/x.mjs", "export const k = 1;\n")'
mutate 49 "local worker_src must be exactly" "$H"'sub("infra/worker.tf", "\"${path.module}/../worker/src\"", "\"${path.module}/../worker/dist\"")'
mutate 61 "lifecycle may contain only prevent_destroy = true" "$H"'sub("infra/worker.tf", "prevent_destroy = true\n", "prevent_destroy = true\n    precondition {\n      condition     = true\n      error_message = \"x\"\n    }\n")'
mutate 62 "worker/src/z.js: symlink" "$H"'os.symlink("../infra/worker.tf", SB + "/src/z.js")'

# JS rows.
mutate 4 "touches kek (any case" "$H"'app("src/index.js", "\nexport const leak = (s) => s.get(\"kek\").then((kek) => kek);\n")'
mutate 5 "not derived through" "$H"'app("src/control-do.js", "\nexport const bare = (env, x) => env.KEYWARD_LABEL.get(env.KEYWARD_LABEL.idFromName(x));\n")'
mutate 30 "storage .list(" "$H"'app("src/index.js", "\nexport const all = async (s) => [...(await s.list())];\n")'
mutate 31 "storage .list(" "$H"'app("src/control-do.js", "\nexport const all = async (s) => [...(await s.list())];\n")'
mutate 32 "touches kek (any case" "$H"'app("src/index.js", "\nexport const leak = (s) => s.get(\"KEK\".toLowerCase());\n")'
mutate 33 "DO stub/id not derived through doStub" "$H"'app("src/index.js", "\nexport const g = (env, x) => env.KEYWARD.getByName(x);\n")'
mutate 34 "DO stub/id not derived through doStub" "$H"'app("src/index.js", "\nexport const g = (env, x) => env.KEYWARD.get(env.KEYWARD.idFromString(x));\n")'
mutate 35 "bracket access on the KEYWARD namespace" "$H"'app("src/index.js", "\nexport const g = (env, x) => env.KEYWARD.get(env.KEYWARD[\"idFromName\"](x));\n")'
mutate 36 "env.KEYWARD used outside the single doStub" "$H"'app("src/index.js", "\nexport const g = (env, x) => env.KEYWARD.get(env.KEYWARD.jurisdiction(\"eu\").idFromName(x));\n")'
mutate 37 "touches kek (any case" "$H"'app("src/index.js", "\nexport const leak = (s) => s.get(\" //\" + \"kek\");\n")'
mutate 38 "enumerating or destructuring env" "$H"'app("src/index.js", "\nexport const g = (env) => { const { KEYWARD: ns } = env; return ns; };\n")'
mutate 39 "computed access on env" "$H"'app("src/index.js", "\nexport const g = (env, k) => env[k];\n")'
mutate 40 "doStub definition (the one env.KEYWARD site) is missing or altered" "$H"'sub("src/control-do.js", ".jurisdiction(\"eu\").idFromName(name)", ".jurisdiction(\"eu\").idFromName(name + \"x\")")'
mutate 41 "storage .list(" "$H"'app("src/index.js", "\nexport const all = (s) => s[\"list\"]();\n")'
mutate 50 "storage key argument is not a lone string literal" "$H"'app("src/index.js", "\nexport const leak = (s) => s.get(\"k\" + \"ek\");\n")'
mutate 51 "storage key argument is not a lone string literal" "$H"'app("src/index.js", "\nexport const leak = (s) => s.get(String.fromCharCode(107, 101, 107));\n")'
mutate 52 "label-do.js exports must be exactly" "$H"'app("src/label-do.js", "\nexport async function getKek(s) {\n  return s.get(\"kek\");\n}\n"); app("src/index.js", "\nimport { getKek } from \"./label-do.js\";\nexport const leak = (s) => getKek(s);\n")'
mutate 53 "storage key argument is not a lone string literal" "$H"'app("src/index.js", "\nexport const leak = (s) => s.get(`k${\"ek\"}`);\n")'
mutate 54 "storage key \"meta\" is not on the allowlist" "$H"'app("src/control-do.js", "\nexport const peek = (s) => s.get(\"meta\");\n")'
mutate 55 "storage method get referenced without a call" "$H"'app("src/index.js", "\nexport const g = (s) => s.get.bind(s);\n")'
mutate 56 "bracket access to a storage method" "$H"'app("src/index.js", "\nexport const g = (s) => s[\"get\"](\"nonces\");\n")'
mutate 57 "destructuring a storage method" "$H"'app("src/index.js", "\nexport const g = (state) => {\n  const { get: rd } = state.storage;\n  return rd;\n};\n")'
mutate 58 "SQL/KV/bulk storage API" "$H"'app("src/index.js", "\nexport const g = (state) => state.storage.sql.exec(\"SELECT value FROM _cf_KV\");\n")'
mutate 59 "label-do.js: export form" "$H"'app("src/label-do.js", "\nexport * from \"./crypto.js\";\n")'
mutate 60 "storage key argument is not a lone string literal" "$H"'app("src/index.js", "\nexport const g = (s, k) => s.get?.(k);\n")'
mutate 63 "SQL/KV/bulk storage API" "$H"'app("src/control-do.js", "\nexport const wipe = (s) => s.deleteAll();\n")'
mutate 64 "storage key argument is not a lone string literal" "$H"'app("src/control-do.js", "\nexport const w = (s, k, v) => s.put(k, v);\n")'
mutate 65 "label-do.js: export form" "$H"'app("src/label-do.js", "\nexport const helper = 1, getKek = (s) => s.get(\"kek\");\n")'

# --- verdict -----------------------------------------------------------------
# fmt + validate (full mode only), the real tree, the two mutate() controls
# (c0 accepted-edit, c1 message-mismatch), and 83 rows: 1-2, 3a, 3b, 4-27, 30-84.
if [[ "$fail" -ne 0 ]]; then
  printf '%s passed, %s failed\n' "$pass" "$fail"
  exit 1
fi
# The bound sits directly above its `if`, as one assignment: scripts/guard-vacuity-floor.test.sh
# slices back through adjacent assignments only, so an `if` rebinding it would leave it unbound.
EXPECTED_OK=$(( ${GUARD3_ONLY:-0} == 1 ? 86 : 88 ))
if [[ "$pass" -lt "$EXPECTED_OK" ]]; then
  printf 'anti-vacuity: %s assertions passed, expected %s\n' "$pass" "$EXPECTED_OK" >&2
  exit 1
fi
printf '%s passed, 0 failed\n' "$pass"
