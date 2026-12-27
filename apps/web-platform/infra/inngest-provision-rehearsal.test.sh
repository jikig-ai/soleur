#!/usr/bin/env bash
#
# (#9175) Drift-guards for the inngest-provision forced-race rehearsal route.
#
# WHAT THIS PROTECTS. The rehearsal boots the REAL cloud-init-inngest.yml on a throwaway
# host so the #8539 NIC race is rehearsed on demand rather than next-discovered in
# production. Its safety rests on a small number of properties that are individually cheap
# to break and collectively catastrophic to lose:
#
#   1. The rehearsal root references NO production address (no prod resource address, no
#      remote state; data.hcloud_network.private is the one permitted READ). `-target` is
#      TRANSITIVE ON DEPENDENCIES, so a single reference could drag hcloud_server.inngest
#      into a rehearsal apply's plan closure.
#   2. Every hcloud_*/doppler_* address in the root carries `.rehearsal` — a mechanical
#      contract, not a naming convention.
#   3. The scratch Doppler shape is a NON-INHERITING environment (doppler_environment), not
#      a branch config under prd — a branch resolves the root's secrets and a rehearsal
#      token would read all of prod soleur-inngest.
#   4. nic_attached has NO default (a run that forgot it must fail at plan time), and it
#      gates exactly one resource (hcloud_server_network.rehearsal) — the Phase-B delta the
#      plan-shape guard asserts.
#   5. The pinned checksums the render feeds the template are COPIES of the parent root's —
#      a pin bump that misses this root makes the rehearsal verify a different binary
#      (#6570's divergence class). They are pinned EQUAL here.
#   6. The workflow cannot commit its own evidence (contents: read + artifact upload only),
#      is dispatch-only, dry_run defaults true, joins the parent's widest apply
#      concurrency group, and runs under the reviewer-gated environment.
#   7. The parent apply workflow's push path excludes this root's files — a rehearsal-only
#      edit must never trigger a production apply.
#   8. The prefix's TRAILING HYPHEN — `soleur-inngest` is a prefix of
#      `soleur-inngest-rehearsal-…`; a sweep pattern missing it would match the PRODUCTION
#      host.
#
# EVERY ASSERTION OVER HCL OR YAML STRIPS COMMENTS FIRST — this route's rationale
# legitimately NAMES the production addresses it must not reference
# (cq-assert-anchor-not-bare-token).
#
# Presence under apps/web-platform/infra/ IS registration — derived and run by
# run-registered-suites.sh (#8736).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../../.." && pwd)"
REH="${DIR}/inngest-provision-rehearsal"
WF="${ROOT}/.github/workflows/inngest-provision-rehearsal.yml"
APPLY_WF="${ROOT}/.github/workflows/apply-web-platform-infra.yml"
DRIFT_WF="${ROOT}/.github/workflows/scheduled-terraform-drift.yml"
CAPTURE="${ROOT}/scripts/followthroughs/inngest-provision-rehearsal-capture.sh"
SHAPE="${ROOT}/scripts/inngest-provision-plan-shape.sh"
PROBE="${ROOT}/scripts/inngest-provision-rehearsal-probe.sh"

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1" >&2; [[ -n "${2:-}" ]] && printf '       %s\n' "$2" >&2; }
yes() { cases=$((cases + 1)); if eval "$2" >/dev/null 2>&1; then pass "$1"; else fail "$1"; fi; }
no()  { cases=$((cases + 1)); if eval "$2" >/dev/null 2>&1; then fail "$1"; else pass "$1"; fi; }

for f in "$REH/main.tf" "$REH/variables.tf" "$REH/rehearsal.tf" "$REH/.terraform.lock.hcl" "$WF" "$CAPTURE" "$SHAPE"; do
  yes "exists: ${f##*/}" "[[ -f '$f' ]]"
done

# Comment-stripped code of the root — assertions below read THIS, never the raw files.
REH_CODE="$(mktemp)" || { echo "mktemp failed" >&2; exit 2; }
trap 'rm -f "$REH_CODE"' EXIT
for f in "$REH"/*.tf; do sed 's/^[[:space:]]*#.*$//' "$f"; done > "$REH_CODE"

# ── 0. The root's file inventory is closed ─────────────────────────────────────
# Terraform also loads *.tf.json, *.tfvars{,.json} (auto tfvars BEAT TF_VAR_* env), and any
# subdirectory reachable via module blocks. A file-shape escape carries real config outside
# every grep window this suite (and the workflow census) applies. The inventory is pinned.
_extra_files="$(ls -A "$REH" | grep -vE '^(main\.tf|variables\.tf|rehearsal\.tf|\.terraform\.lock\.hcl|\.terraform)$' || true)"
yes "the root contains EXACTLY {main,variables,rehearsal}.tf + the lockfile (no .tf.json/.tfvars/subdirs)" \
  "[[ -z '$_extra_files' ]]"

# ── 1. No production references (the separation is the safety argument) ─────────
yes "no production resource address is referenced (hcloud_*.inngest / doppler_*.inngest / remote state)" \
  "! grep -qE 'hcloud_(server|volume|firewall|network|ssh_key)\.inngest\b|doppler_(environment|project|config|service_token|secret)\.inngest|terraform_remote_state|data\.hcloud_server\.' '$REH_CODE'"
no "hcloud_network.private is referenced ONLY as a data source" \
  "grep -vqF 'data.hcloud_network.private' < <(grep -E '(^|[^.a-z_])hcloud_network\.private\b' '$REH_CODE')"
yes "a distinct state key carries the rehearsal root (comment-stripped — a comment literal cannot satisfy this)" \
  "grep -qF 'web-platform/inngest-provision-rehearsal/terraform.tfstate' '$REH_CODE'"
yes "the backend has no lockfile (R2 lacks conditional writes — the workflow's concurrency group is the serializer)" \
  "grep -qF 'use_lockfile = false' '$REH_CODE'"
no "the root carries no import or moved block (a rename-shaped adoption is how a prod address could ride in)" \
  "grep -qE '^(import|moved)[[:space:]]*\{|^[[:space:]]*(import|moved)[[:space:]]*\{' '$REH_CODE'"
yes "the scratch host's sdk_url is loopback (it can never adopt a prod registry or reach prod web)" \
  "grep -qE 'sdk_url[[:space:]]*=[[:space:]]*\"http://127\.0\.0\.1:3000/api/inngest\"' '$REH_CODE'"
yes "web_host_private_ips is loopback (the isolation self-check sees exactly one IP)" \
  "grep -qE 'web_host_private_ips[[:space:]]*=[[:space:]]*\"127\.0\.0\.1\"' '$REH_CODE'"
yes "the rehearsal private IP is 10.0.1.60 and feeds inngest_private_ip (collides with no prod allocation)" \
  "grep -qE 'rehearsal_private_ip[[:space:]]*=[[:space:]]*\"10\.0\.1\.60\"' '$REH_CODE' && grep -qE 'inngest_private_ip[[:space:]]*=[[:space:]]*local\.rehearsal_private_ip' '$REH_CODE'"

# ── 2. The .rehearsal addressing contract ─────────────────────────────────────
BAD_ADDR="$(grep -oE 'resource "(hcloud|doppler|random|tls)_[a-z_]+" "[a-z_]+"' "$REH_CODE" \
            | grep -vE '"rehearsal(_[a-z0-9_]+)?"' || true)"
yes "every managed resource address carries .rehearsal" "[[ -z '$BAD_ADDR' ]]"
yes "the ONLY data source is the private-network read, bound to soleur-private by name" \
  "[[ \$(grep -oE 'data \"[a-z_]+\" \"[a-z_]+\"' '$REH_CODE' | grep -vc 'hcloud_network.*private') -eq 0 ]] && grep -qE 'name[[:space:]]*=[[:space:]]*\"soleur-private\"' < <(awk '/data \"hcloud_network\" \"private\"/{f=1} f&&/^}/{exit} f' '$REH_CODE' )"

# ── 3. Non-inheriting scratch config ──────────────────────────────────────────
yes "the scratch config is a doppler_environment (non-inheriting root config)" \
  "grep -qF 'resource \"doppler_environment\" \"rehearsal\"' '$REH_CODE'"
no "no doppler_config branch exists (a branch under prd inherits prod secrets)" \
  "grep -qF 'resource \"doppler_config\"' '$REH_CODE'"
yes "the environment lives on the soleur-inngest project" \
  "grep -qF 'project = \"soleur-inngest\"' < <(grep -A4 'resource \"doppler_environment\" \"rehearsal\"' '$REH_CODE' )"
yes "the service token is READ-scoped (the provision path only reads)" \
  "grep -qE 'access[[:space:]]*=[[:space:]]*\"read\"' < <(awk '/resource \"doppler_service_token\" \"rehearsal\"/{f=1} f&&/^}/{print;exit} f' '$REH_CODE' )"
# Flip-token split (ADR-282 addendum 2026-10-30, #9927 item 4): the template gained `doppler_flip_token`, and
# this root renders the same template. The rehearsal host never arms the cutover flip, so it carries its
# READ-only token in both files; the pass-through is pinned to the rehearsal token itself so a rehearsal can
# never be handed a read/write one (no new rehearsal resource is created, so the plan-shape test is unchanged).
yes "the template's doppler_flip_token is the REHEARSAL (read) token, never a read/write one" \
  "grep -qE '^[[:space:]]*doppler_flip_token[[:space:]]*=[[:space:]]*doppler_service_token\.rehearsal\.key[[:space:]]*\$' '$REH_CODE'"
no "the rehearsal root declares no read/write service token (it has no flip-token resource)" \
  "grep -qE 'access[[:space:]]*=[[:space:]]*\"read/write\"' '$REH_CODE'"
yes "INNGEST_REDIS_LUKS_KEY is seeded in the scratch env (the LUKS stage FATALs on an empty key — 'refusing an unencrypted mount', attempt-3)" \
  "grep -qF 'name       = \"INNGEST_REDIS_LUKS_KEY\"' '$REH_CODE'"
yes "INNGEST_DIAGNOSTIC_BOOT is staged true (the rehearsal can never run a live scheduler)" \
  "grep -qE 'value[[:space:]]*=[[:space:]]*\"true\"' < <(awk '/resource \"doppler_secret\" \"rehearsal_diagnostic_boot\"/{f=1} f&&/^}/{print;exit} f' '$REH_CODE' )"

# ── 3b. Rehearsal TLS material & parent-to-rehearsal secret parity (#14638) ───
# Single-pass brace-depth-aware Python HCL checker reusing
# lib/hcl-server-image.py › strip_hcl_comments_and_heredocs() and find_override_files().
# Parses all rehearsal root *.tf files, tracks strings and ()/[]/{} nesting, checks
# non-empty extraction floors first, pins full TLS/subject/allowed_uses/no-count parity
# with inngest-tls.tf and parent soleur-inngest secrets, and runs 5 mutant self-tests.
while IFS='|' read -r _st _lbl _detail; do
  [[ -n "$_st" ]] || continue
  cases=$((cases + 1))
  if [[ "$_st" == "OK" ]]; then
    pass "$_lbl"
  else
    fail "$_lbl" "$_detail"
  fi
done < <(python3 - "$DIR" "$REH" <<'PYEOF'
import glob, importlib.util, os, re, sys
from pathlib import Path

infra_dir, reh_dir = sys.argv[1], sys.argv[2]

_spec = importlib.util.spec_from_file_location(
    "hcl_server_image", os.path.join(infra_dir, "lib", "hcl-server-image.py")
)
_hcl = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_hcl)
strip_hcl = _hcl.strip_hcl_comments_and_heredocs
find_overrides = _hcl.find_override_files

def _skip_str(s, i):
    i += 1
    n = len(s)
    while i < n:
        c = s[i]
        if c == '\\' and i + 1 < n:
            i += 2
            continue
        i += 1
        if c == '"':
            break
    return i

def _extract_block_body(s, brace_idx):
    depth = 1
    i = brace_idx + 1
    n = len(s)
    while i < n and depth > 0:
        c = s[i]
        if c == '"':
            i = _skip_str(s, i)
            continue
        if c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                return s[brace_idx + 1 : i], i + 1
        i += 1
    raise ValueError("unterminated HCL block")

def extract_resources(stripped, rtype=None):
    """String-aware top-level resource extractor (depth == 0 outside strings)."""
    blocks = []
    hdr_re = re.compile(r'resource\s+"([A-Za-z0-9_-]+)"\s+"([A-Za-z0-9_-]+)"\s*\{')
    i, n, depth = 0, len(stripped), 0
    while i < n:
        c = stripped[i]
        if c == '"':
            i = _skip_str(stripped, i)
            continue
        if c == '{':
            depth += 1
            i += 1
            continue
        if c == '}':
            depth = max(0, depth - 1)
            i += 1
            continue
        if depth == 0 and c == 'r' and (i == 0 or not re.match(r'[A-Za-z0-9_]', stripped[i - 1])):
            m = hdr_re.match(stripped, i)
            if m:
                t, label = m.group(1), m.group(2)
                body, end_i = _extract_block_body(stripped, m.end() - 1)
                if rtype is None or t == rtype:
                    blocks.append((t, label, body))
                i = end_i
                continue
        i += 1
    return blocks

def extract_named_blocks(stripped, kw):
    """String-aware extractor for top-level named blocks like locals { ... } or subject { ... }."""
    bodies = []
    hdr_re = re.compile(re.escape(kw) + r'\s*\{')
    i, n, depth = 0, len(stripped), 0
    while i < n:
        c = stripped[i]
        if c == '"':
            i = _skip_str(stripped, i)
            continue
        if c == '{':
            depth += 1
            i += 1
            continue
        if c == '}':
            depth = max(0, depth - 1)
            i += 1
            continue
        if depth == 0 and c == kw[0] and (i == 0 or not re.match(r'[A-Za-z0-9_]', stripped[i - 1])):
            m = hdr_re.match(stripped, i)
            if m:
                body, end_i = _extract_block_body(stripped, m.end() - 1)
                bodies.append(body)
                i = end_i
                continue
        i += 1
    return bodies

def attr_val(body, key):
    """Top-level (depth 0 inside block body) attribute extractor tracking (), [], {} and strings."""
    depth = 0
    i, n = 0, len(body)
    lines, buf = [], []
    while i < n:
        c = body[i]
        if c == '"':
            end = _skip_str(body, i)
            buf.append(body[i:end])
            i = end
            continue
        if c in '{[(':
            depth += 1
            buf.append(c)
        elif c in '}])':
            depth = max(0, depth - 1)
            buf.append(c)
        elif c == '\n' and depth == 0:
            lines.append(''.join(buf))
            buf = []
        else:
            buf.append(c)
        i += 1
    if buf:
        lines.append(''.join(buf))
    pat = re.compile(r'^\s*' + re.escape(key) + r'\s*=\s*(.+?)\s*$', re.S)
    for ln in lines:
        m = pat.match(ln)
        if m:
            return m.group(1).strip()
    return None

def parse_string_list(expr):
    if not expr:
        return []
    return re.findall(r'"([^"]+)"', expr)

def parse_parent_inngest_secrets(tf_texts):
    parent_proj_values = {
        'doppler_project.inngest.name',
        'doppler_environment.inngest_prd.project',
        '"soleur-inngest"',
    }
    unconditional, gated = set(), set()
    for name, src in tf_texts:
        stripped = strip_hcl(src)
        for _, label, body in extract_resources(stripped, 'doppler_secret'):
            proj = attr_val(body, 'project')
            if proj not in parent_proj_values:
                continue
            name_v = attr_val(body, 'name')
            assert name_v and name_v.startswith('"') and name_v.endswith('"'), f"non-literal name in {name}:{label}"
            sname = name_v.strip('"')
            if attr_val(body, 'count') is not None or attr_val(body, 'for_each') is not None:
                gated.add(sname)
            else:
                unconditional.add(sname)
    return unconditional, gated

def check_rehearsal_root(reh_all_stripped, tls_stripped, parent_uncond, parent_gated):
    OPTIONAL_ALLOWLIST = {'INNGEST_CONFIG_DIGEST'}
    reh_res = {(t, l): b for t, l, b in extract_resources(reh_all_stripped)}
    tls_res = {(t, l): b for t, l, b in extract_resources(tls_stripped)}

    locals_bodies = extract_named_blocks(reh_all_stripped, 'locals')
    user_data_plain_expr = ''
    for lb in locals_bodies:
        v = attr_val(lb, 'rehearsal_user_data_plain')
        if v:
            user_data_plain_expr = v
            break

    server_body = reh_res.get(('hcloud_server', 'rehearsal'), '')
    depends_tokens = [tok.strip() for tok in re.findall(r'[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+', attr_val(server_body, 'depends_on') or '')]
    reh_secrets = [(l, b) for (t, l), b in reh_res.items() if t == 'doppler_secret']
    reh_tokens = [(l, b) for (t, l), b in reh_res.items() if t == 'doppler_service_token']
    reh_tls_blocks = [(t, l, b) for (t, l), b in reh_res.items() if t.startswith('tls_')]

    reh_secret_names = set()
    for label, body in reh_secrets:
        nv = attr_val(body, 'name')
        assert nv and nv.startswith('"') and nv.endswith('"'), f"non-literal name in rehearsal:{label}"
        reh_secret_names.add(nv.strip('"'))

    return {
        'reh_res': reh_res,
        'tls_res': tls_res,
        'user_data_plain_expr': user_data_plain_expr,
        'depends_tokens': depends_tokens,
        'reh_secrets': reh_secrets,
        'reh_tokens': reh_tokens,
        'reh_tls_blocks': reh_tls_blocks,
        'reh_secret_names': reh_secret_names,
        'parent_uncond': parent_uncond,
        'parent_gated': parent_gated,
        'optional_allowlist': OPTIONAL_ALLOWLIST,
        'reh_all_stripped': reh_all_stripped,
    }

def emit(label, fn):
    try:
        fn()
        print(f"OK|{label}|")
    except Exception as exc:
        msg = str(exc).replace('|', '/').replace('\n', ' ')
        print(f"FAIL|{label}|{msg}")

reh_tf_files = sorted(glob.glob(os.path.join(reh_dir, '*.tf')))
reh_all_stripped = '\n'.join(strip_hcl(open(p, encoding='utf-8').read()) for p in reh_tf_files)
tls_stripped = strip_hcl(open(os.path.join(infra_dir, 'inngest-tls.tf'), encoding='utf-8').read())
parent_tf_texts = [(os.path.basename(p), open(p, encoding='utf-8').read()) for p in sorted(glob.glob(os.path.join(infra_dir, '*.tf')))]
parent_uncond, parent_gated = parse_parent_inngest_secrets(parent_tf_texts)
state = check_rehearsal_root(reh_all_stripped, tls_stripped, parent_uncond, parent_gated)

def c_floors():
    assert not find_overrides(Path(reh_dir)), f"override/json tf files in {reh_dir}"
    assert not find_overrides(Path(infra_dir)), f"override/json tf files in {infra_dir}"
    assert len(state['user_data_plain_expr']) > 0, "rehearsal_user_data_plain extraction empty"
    assert len(state['depends_tokens']) > 0, "hcloud_server.rehearsal depends_on extraction empty"
    assert len(state['parent_uncond']) >= 7, f"parent_unconditional floor failed: {sorted(state['parent_uncond'])}"
    assert len(state['reh_secrets']) == 8, f"rehearsal_secrets floor failed: got {len(state['reh_secrets'])}"
    assert len(state['reh_tokens']) >= 1, "doppler_service_token.rehearsal extraction empty"

def c_tls_parity():
    p_key = state['tls_res'].get(('tls_private_key', 'inngest_link'))
    r_key = state['reh_res'].get(('tls_private_key', 'rehearsal_tls'))
    assert p_key and r_key, "missing tls_private_key.inngest_link or tls_private_key.rehearsal_tls"
    for k in ('algorithm', 'ecdsa_curve'):
        assert attr_val(r_key, k) == attr_val(p_key, k), f"tls_private_key.{k} mismatch"
    p_cert = state['tls_res'].get(('tls_self_signed_cert', 'inngest_link'))
    r_cert = state['reh_res'].get(('tls_self_signed_cert', 'rehearsal_tls'))
    assert p_cert and r_cert, "missing tls_self_signed_cert.inngest_link or tls_self_signed_cert.rehearsal_tls"
    for k in ('is_ca_certificate', 'validity_period_hours'):
        assert attr_val(r_cert, k) == attr_val(p_cert, k), f"tls_self_signed_cert.{k} mismatch"
    p_subj = extract_named_blocks(p_cert, 'subject')
    r_subj = extract_named_blocks(r_cert, 'subject')
    assert len(p_subj) == 1 and len(r_subj) == 1, "expected 1 subject block on both certs"
    for k in ('common_name', 'organization'):
        assert attr_val(r_subj[0], k) == attr_val(p_subj[0], k), f"subject.{k} mismatch"
    p_uses = set(parse_string_list(attr_val(p_cert, 'allowed_uses')))
    r_uses = set(parse_string_list(attr_val(r_cert, 'allowed_uses')))
    assert p_uses and r_uses == p_uses, f"allowed_uses mismatch: {sorted(r_uses)} != {sorted(p_uses)}"

def c_tls_wiring(st=state):
    r_cert = st['reh_res'].get(('tls_self_signed_cert', 'rehearsal_tls'))
    r_skey = st['reh_res'].get(('doppler_secret', 'rehearsal_tls_key'))
    r_scert = st['reh_res'].get(('doppler_secret', 'rehearsal_tls_cert'))
    assert r_cert and r_skey and r_scert, "missing rehearsal TLS cert or doppler_secret resources"
    assert attr_val(r_cert, 'private_key_pem') == 'tls_private_key.rehearsal_tls.private_key_pem', "cert private_key_pem mismatch"
    ip_v = re.sub(r'\s+', '', attr_val(r_cert, 'ip_addresses') or '')
    assert ip_v == '[local.rehearsal_private_ip]', f"cert ip_addresses mismatch: {ip_v}"
    assert attr_val(r_skey, 'name') == '"INNGEST_TLS_KEY"', "rehearsal_tls_key name mismatch"
    assert attr_val(r_skey, 'visibility') == '"masked"', "rehearsal_tls_key not masked"
    assert attr_val(r_skey, 'value') == 'tls_private_key.rehearsal_tls.private_key_pem', "rehearsal_tls_key value mismatch"
    assert attr_val(r_scert, 'name') == '"INNGEST_TLS_CERT"', "rehearsal_tls_cert name mismatch"
    assert attr_val(r_scert, 'visibility') == '"masked"', "rehearsal_tls_cert not masked"
    assert attr_val(r_scert, 'value') == 'tls_self_signed_cert.rehearsal_tls.cert_pem', "rehearsal_tls_cert value mismatch"
    for label, body in st['reh_secrets']:
        assert attr_val(body, 'count') is None and attr_val(body, 'for_each') is None, f"doppler_secret.{label} must be unconditional"
    for t, label, body in st['reh_tls_blocks']:
        assert attr_val(body, 'count') is None and attr_val(body, 'for_each') is None, f"{t}.{label} must be unconditional"

def c_env_binding(st=state):
    assert len(st['reh_secrets']) == 8 and len(st['reh_tokens']) >= 1
    for kind, items in (('doppler_secret', st['reh_secrets']), ('doppler_service_token', st['reh_tokens'])):
        for label, body in items:
            assert attr_val(body, 'project') == 'doppler_environment.rehearsal.project', f"{kind}.{label} project mismatch"
            assert attr_val(body, 'config') == 'doppler_environment.rehearsal.slug', f"{kind}.{label} config mismatch"

def c_depends_on(st=state):
    assert len(st['reh_secrets']) == 8
    dep_set = set(st['depends_tokens'])
    for label, _ in st['reh_secrets']:
        tok = f'doppler_secret.{label}'
        assert tok in dep_set, f"missing {tok} from hcloud_server.rehearsal depends_on"

def c_parent_parity(st=state):
    unexpected_gated = st['parent_gated'] - st['optional_allowlist']
    assert not unexpected_gated, f"unexpected gated secret(s) in soleur-inngest: {sorted(unexpected_gated)}"
    expected = st['parent_uncond'] | {'INNGEST_DIAGNOSTIC_BOOT'}
    assert st['reh_secret_names'] == expected, f"parity drift: rehearsal={sorted(st['reh_secret_names'])} expected={sorted(expected)}"

def c_forbidden_tokens(st=state):
    for tok in ('INNGEST_TLS_CA', 'prevent_destroy', 'early_renewal_hours'):
        assert not re.search(r'(?<![A-Za-z0-9_])' + re.escape(tok) + r'(?![A-Za-z0-9_])', st['reh_all_stripped']), f"forbidden token {tok} found"

def c_user_data_non_coupling(st=state):
    assert len(st['user_data_plain_expr']) > 0
    assert 'rehearsal_tls' not in st['user_data_plain_expr'], "rehearsal_user_data_plain must not reference rehearsal_tls"

emit("HCL extractor non-empty floors (user_data_plain, depends_on, >=7 parent unconditional secrets, 8 rehearsal secrets, no override/json files)", c_floors)
emit("rehearsal TLS key/cert crypto, validity, subject, and allowed_uses match inngest-tls.tf", c_tls_parity)
emit("rehearsal TLS cert binds rehearsal_tls key + local.rehearsal_private_ip, feeds masked INNGEST_TLS_{KEY,CERT}, and all TLS/secret blocks are unconditional", c_tls_wiring)
emit("every doppler_secret and doppler_service_token in rehearsal root binds doppler_environment.rehearsal", c_env_binding)
emit("every doppler_secret.<label> in rehearsal root appears as an exact token in hcloud_server.rehearsal depends_on", c_depends_on)
emit("rehearsal secret names equal parent unconditional soleur-inngest secrets + INNGEST_DIAGNOSTIC_BOOT (closed optional allowlist)", c_parent_parity)
emit("INNGEST_TLS_CA, prevent_destroy, and early_renewal_hours are absent from comment-/heredoc-stripped rehearsal HCL", c_forbidden_tokens)
emit("rehearsal_user_data_plain (extracted via locals block) does not reference rehearsal_tls", c_user_data_non_coupling)

# ── Guard-1 mutant self-tests (drive actual checker fns + positive trailing controls) ──
def assert_fails(fn, label):
    try:
        fn()
    except AssertionError:
        return
    raise AssertionError(f"{label}: expected checker AssertionError, but passed")

def m_heredoc_decoy():
    decoy = (
        'locals {\n  sql = <<-SQL\n    unpaired " quote\n'
        '    resource "doppler_secret" "decoy" {\n      project = "soleur-inngest"\n      name = "INNGEST_DECOY"\n    }\n'
        '  SQL\n}\n'
        'resource "doppler_secret" "real_after" {\n  project = "soleur-inngest"\n  name = "INNGEST_REAL_AFTER"\n}\n'
    )
    u, g = parse_parent_inngest_secrets([('decoy.tf', decoy)])
    assert 'INNGEST_REAL_AFTER' in u, f"heredoc with unpaired quote desynchronized trailing resource: {u}"
    assert 'INNGEST_DECOY' not in u and 'INNGEST_DECOY' not in g, f"heredoc decoy leaked: {u} {g}"

def m_string_decoy():
    decoy = (
        'locals { note = "{ resource \\"doppler_secret\\" \\"decoy\\" { project = \\"soleur-inngest\\" name = \\"INNGEST_STR\\" }" }\n'
        'resource "doppler_secret" "real_after" {\n  project = "soleur-inngest"\n  name = "INNGEST_REAL_AFTER"\n}\n'
    )
    u, g = parse_parent_inngest_secrets([('str.tf', decoy)])
    assert 'INNGEST_REAL_AFTER' in u, f"unbalanced brace in string desynchronized trailing resource: {u}"
    assert 'INNGEST_STR' not in u and 'INNGEST_STR' not in g, f"string decoy leaked: {u} {g}"

def m_count_zero():
    mut = reh_all_stripped.replace('name       = "INNGEST_TLS_KEY"', 'count = 0\n  name       = "INNGEST_TLS_KEY"', 1)
    ms = check_rehearsal_root(mut, tls_stripped, parent_uncond, parent_gated)
    assert_fails(lambda: c_tls_wiring(ms), "m_count_zero")

def m_missing_depends():
    mut = reh_all_stripped.replace('doppler_secret.rehearsal_tls_cert,', '', 1)
    ms = check_rehearsal_root(mut, tls_stripped, parent_uncond, parent_gated)
    assert_fails(lambda: c_depends_on(ms), "m_missing_depends")

def m_prevent_destroy():
    raw_reh = '\n'.join(open(p, encoding='utf-8').read() for p in reh_tf_files)
    mut_raw = raw_reh.replace('ecdsa_curve = "P256"', 'ecdsa_curve = "P256"\n  lifecycle { prevent_destroy = true }', 1)
    ms = check_rehearsal_root(strip_hcl(mut_raw), tls_stripped, parent_uncond, parent_gated)
    assert_fails(lambda: c_forbidden_tokens(ms), "m_prevent_destroy")

emit("Guard-1 mutant 1 (heredoc with unpaired quote + doppler_secret decoy + trailing real secret) handled", m_heredoc_decoy)
emit("Guard-1 mutant 2 (unbalanced-brace string-literal decoy + trailing real secret) handled", m_string_decoy)
emit("Guard-1 mutant 3 (count = 0 on rehearsal secret rejected by c_tls_wiring)", m_count_zero)
emit("Guard-1 mutant 4 (dropped depends_on edge rejected by c_depends_on)", m_missing_depends)
emit("Guard-1 mutant 5 (planted prevent_destroy rejected by strip_hcl -> c_forbidden_tokens)", m_prevent_destroy)
PYEOF
)

# ── 4. The forced-race toggle ─────────────────────────────────────────────────
yes "nic_attached is a required variable (no default)" \
  "! grep -q 'default' < <(awk '/variable \"nic_attached\"/{f=1} f&&/^}/{print;exit} f' '$REH_CODE' )"
yes "rehearsal_run_id is digit-validated (it lands in names/slugs)" \
  "grep -qF '[0-9]' < <(grep -A8 'variable \"rehearsal_run_id\"' '$REH_CODE' )"
yes "the NIC attachment is count-gated on nic_attached — inside the hcloud_server_network block itself" \
  "grep -qE 'count[[:space:]]*=[[:space:]]*var\.nic_attached \? 1 : 0' < <(awk '/resource \"hcloud_server_network\" \"rehearsal\"/{f=1} f&&/^}/{exit} f' '$REH_CODE' )"
yes "the rehearsal host block carries NO inline network{} (Phase A is NIC-absent by definition)" \
  "! grep -qE '\\bnetwork[[:space:]]*\\{' < <(awk '/resource \"hcloud_server\" \"rehearsal\"/{f=1} f&&/^}/{exit} f' '$REH_CODE' )"

yes "Sentry is suppressed on the rehearsal (empty DSN — stage-filtered prod alerts must not page)" \
  "grep -qE 'sentry_dsn[[:space:]]*=[[:space:]]*\"\"' '$REH_CODE'"
yes "the zot endpoint literal equals the parent's registry_private_ip operand" \
  "grep -qE 'zot_registry_endpoint[[:space:]]*=[[:space:]]*\"10\.0\.1\.30:5000\"' '$REH_CODE' && grep -qF 'registry_private_ip = \"10.0.1.30\"' '$DIR/zot-registry.tf'"

# ── 5. Render parity: checksums copied from the parent must equal it ──────────
for pair in \
  'inngest_cli_sha256:9d65fd6968d077ac7350da6260bd7e866b01fe11a5b5493f86d0a28aa79ab0f8' \
  'inngest_cli_sha256_arm64:71107537849881dc460d526f0850c6fdc63505f4df71006e9c063cbccf97f4b6' \
  'vector_sha256:8a3cc62d18ec88bb8433159d1d3455d3c77fefff73ce46d4f8cc464e100f65f1' \
  'vector_sha256_arm64:365bab73244780083eb95b3e42161a9179f23a0811ffa6180f613c3af06ed8e6' \
  ; do
  key="${pair%%:*}"; sha="${pair##*:}"
  parent_file="$DIR/inngest.tf"; [[ "$key" == vector* ]] && parent_file="$DIR/vector.tf"
  cases=$((cases + 1))
  if grep -qF "$sha" "$parent_file" && grep -qF "$sha" "$REH/rehearsal.tf"; then
    pass "${key} matches the parent root's pinned checksum"
  else
    fail "${key} DIVERGED from the parent root (${parent_file##*/}) — a pin bump missed this root (#6570 class)"
  fi
done
# doppler_sha256 is a per-arch ternary in both files — pin the two operand literals.
for sha in f1954f3717fe4c5b65e906a3c6dfe0d20e97b032af35e43db41250931302e143 9c840cdd32cffff06d048329549ba2fa908146b385f21cd1d54bf34a0082d0db; do
  cases=$((cases + 1))
  if grep -qF "$sha" "$DIR/inngest-host.tf" && grep -qF "$sha" "$REH/rehearsal.tf"; then
    pass "doppler_sha256 operand ${sha:0:12}… matches inngest-host.tf"
  else
    fail "doppler_sha256 operand ${sha:0:12}… DIVERGED from inngest-host.tf"
  fi
done
yes "the render applies the same strip+gzip as prod (byte-fidelity is the evidence)" \
  "grep -qF 'base64gzip' '$REH_CODE' && grep -qF 'inngest_rationale_strip' '$REH_CODE'"
# (#13777) OS image literal parity between inngest-host.tf and inngest-provision-rehearsal/rehearsal.tf.
# Uses shared lib/hcl-server-image.py (comment-/heredoc-/string-aware depth == 1 + override/json refusal).
_INNG_HCL_HELPER="$DIR/lib/hcl-server-image.py"
_inng_check_image_parity() {
  local _p _r
  _p="$(printf '%s' "$1" | python3 "$_INNG_HCL_HELPER" --resource inngest 2>/dev/null)" || return 1
  _r="$(printf '%s' "$2" | python3 "$_INNG_HCL_HELPER" --resource rehearsal 2>/dev/null)" || return 1
  [[ -n "$_p" && "$_p" == "$_r" ]] || return 1
  printf '%s\n' "$_p"
}
cases=$((cases + 1))
_inng_err_dir="$(mktemp -d -t inngimg.XXXXXXXX)" || exit 2
_inng_p_rc=0; _inng_p="$(python3 "$_INNG_HCL_HELPER" --check-dir "$DIR" --file "$DIR/inngest-host.tf" --resource inngest 2>"$_inng_err_dir/prod.err")" || _inng_p_rc=$?
_inng_r_rc=0; _inng_r="$(python3 "$_INNG_HCL_HELPER" --check-dir "$REH" --file "$REH/rehearsal.tf" --resource rehearsal 2>"$_inng_err_dir/reh.err")" || _inng_r_rc=$?
if [[ "$_inng_p_rc" -eq 0 && "$_inng_r_rc" -eq 0 && -n "$_inng_p" && "$_inng_p" == "$_inng_r" && "$_inng_p" == "ubuntu-26.04" ]]; then
  pass "inngest-host.tf and inngest-provision-rehearsal/rehearsal.tf pin identical OS image (${_inng_p}) with no override/json tf files (#13777)"
else
  fail "inngest-host.tf (${_inng_p:-err:$(cat "$_inng_err_dir/prod.err")}) and inngest-provision-rehearsal/rehearsal.tf (${_inng_r:-err:$(cat "$_inng_err_dir/reh.err")}) OS image parity/26.04 or override check failed (#13777)"
fi
rm -rf "$_inng_err_dir"
cases=$((cases + 1))
if ! _inng_check_image_parity "" 'resource "hcloud_server" "rehearsal" {
  image = "ubuntu-26.04"
}' >/dev/null; then
  pass "image parity mutant 1 (missing hcloud_server block) rejected"
else
  fail "image parity mutant 1 (missing hcloud_server block) was not rejected"
fi
cases=$((cases + 1))
if ! _inng_check_image_parity 'resource "hcloud_server" "inngest" {
  image = "ubuntu-26.04"
}' 'resource "hcloud_server" "rehearsal" {
  image = "ubuntu-24.04"
}' >/dev/null; then
  pass "image parity mutant 2 (cross-OS drift 26.04 vs 24.04) rejected"
else
  fail "image parity mutant 2 (cross-OS drift 26.04 vs 24.04) was not rejected"
fi
cases=$((cases + 1))
if ! _inng_check_image_parity 'resource "hcloud_server" "inngest" {
  image = "ubuntu-26.04"
}' 'resource "hcloud_server" "rehearsal" {
  # image = "ubuntu-26.04"
  labels = {
    note  = "}"
    image = "ubuntu-26.04"
  }
}' >/dev/null; then
  pass "image parity mutant 3 (comment + nested labels string-brace decoy) rejected"
else
  fail "image parity mutant 3 (comment + nested labels string-brace decoy) was not rejected"
fi
cases=$((cases + 1))
_inng_ovr_tmp="$(mktemp -d -t inngovr.XXXXXXXX)" || exit 2
printf '{"resource": {"hcloud_server": {"rehearsal": {"image": "ubuntu-24.04"}}}}\n' > "$_inng_ovr_tmp/override.tf.json"
_inng_ovr_err="$(python3 "$_INNG_HCL_HELPER" --check-dir "$_inng_ovr_tmp" --file "$REH/rehearsal.tf" --resource rehearsal 2>&1 >/dev/null)"; _inng_ovr_rc=$?
if [[ "$_inng_ovr_rc" -eq 1 && "$_inng_ovr_err" == *"override/json tf files present"* ]]; then
  pass "image parity mutant 4 (planted override.tf.json in root) rejected with diagnostic"
else
  fail "image parity mutant 4 (planted override.tf.json in root) rc=${_inng_ovr_rc} err=${_inng_ovr_err}"
fi
rm -rf "$_inng_ovr_tmp"
cases=$((cases + 1))
if _inng_check_image_parity 'resource "hcloud_server" "inngest" {
  image = "ubuntu-28.04" # pinned
}' 'resource "hcloud_server" "rehearsal" {
  image = "ubuntu-28.04" /* mirror */
}' >/dev/null; then
  pass "image parity mutant 5 (non-canonical matching ubuntu-28.04 with trailing comments) passes"
else
  fail "image parity mutant 5 (non-canonical matching ubuntu-28.04 with trailing comments) unexpectedly failed"
fi
yes "inngest_doppler_config threads the scratch config into the render" \
  "grep -qF 'inngest_doppler_config = local.rehearsal_doppler_config' '$REH_CODE'"
no "the rehearsal render never passes a literal prod config" \
  "grep -qE 'inngest_doppler_config[[:space:]]*=[[:space:]]*\"prd\"' '$REH_CODE'"

# ── 6. The workflow contract ──────────────────────────────────────────────────
yes "the workflow is dispatch-only (no push/pull/schedule trigger)" \
  "! grep -qE '^\s*(push|pull_request|pull_request_target|schedule|merge_group):' < <(awk '/^on:/{f=1;next} /^[a-z]/ {f=0} f' '$WF' )"
yes "dry_run defaults true (a bare 'check the plan' must not spend a host)" \
  "grep -qF 'default: true' < <(grep -A6 'dry_run:' '$WF' )"
yes "a teardown_only recovery arm exists" \
  "grep -qF 'teardown_only' '$WF'"
yes "the reviewer-gated environment is bound" \
  "grep -qF 'environment: web-platform-infra-apply' '$WF'"
yes "the workflow joins the parent's widest apply concurrency group" \
  "grep -qF 'group: terraform-apply-web-platform-host' '$WF'"
yes "every ZOT_PULL_TOKEN read pairs soleur/prd with the DOPPLER_TOKEN_PRD override (the default token is prd_terraform-scoped)" \
  "[[ \$(grep -c 'DOPPLER_TOKEN=.\$DOPPLER_TOKEN_PRD. doppler secrets get ZOT_PULL_TOKEN -p soleur -c prd' '$WF') -ge 4 ]] && [[ \$(grep 'secrets get ZOT_PULL_TOKEN' '$WF' | grep -vc 'DOPPLER_TOKEN_PRD') -eq 0 ]]"
no "no ZOT_PULL_TOKEN read targets the wrong project (soleur-registry is the mirror, not the root)" \
  "grep -qF 'get ZOT_PULL_TOKEN -p soleur-registry' '$WF'"
yes "contents: read (the workflow cannot commit its own evidence)" \
  "grep -qE '^\s+contents: read' '$WF'"
yes "the confirm token is REHEARSE-INNGEST-PROVISION" \
  "grep -qF 'REHEARSE-INNGEST-PROVISION' '$WF'"
yes "the rehearsal-directory env var names this root" \
  "grep -qF 'REHEARSAL_DIR: apps/web-platform/infra/inngest-provision-rehearsal' '$WF'"
yes "terraform init runs -lockfile=readonly (the committed lockfile IS the pin)" \
  "grep -qE '^[2-9]' < <(grep -cF 'lockfile=readonly' '$WF')"  # init runs in BOTH jobs
yes "terraform runs pinned at the repo's TERRAFORM_VERSION" \
  "grep -qF 'TERRAFORM_VERSION: \"1.10.5\"' '$WF'"
yes "the plan-shape guard runs in BOTH modes (additive AND nic-attach)" \
  "grep -qF 'plan-a.json additive' '$WF' && grep -qF 'plan-b.json nic-attach' '$WF'"
yes "the evidence capture runs in all three modes (phase-a, phase-b, post-reboot)" \
  "grep -qF -- '--mode phase-a' '$WF' && grep -qF -- '--mode phase-b' '$WF' && grep -qF -- '--mode post-reboot' '$WF'"
yes "the reboot is the Hetzner API (never SSH)" \
  "grep -qF 'actions/reboot' '$WF' && ! grep -qE 'ssh |ssh-key' '$WF'"
yes "the phase ordering is apply_A -> capture_A -> plan_B -> apply_B -> settle -> reboot -> capture_C" \
  "awk '/id: apply_a/{a=NR} /id: cap_a/{b=NR} /id: plan_b/{c=NR} /id: apply_b/{d=NR} /id: settle/{s=NR} /id: reboot/{e=NR} /id: cap_c/{f=NR} END{exit !(a<b && b<c && c<d && d<s && s<e && e<f)}' '$WF'"
yes "teardown is its own job gated always() (a ceiling in rehearse cannot starve it)" \
  "grep -qF 'always()' < <(awk '/^  teardown:/{f=1} f&&/if:/{print;exit}' '$WF' )"
yes "teardown runs under the infra-privileged environment (state writes need the credential tier)" \
  "grep -qF 'infra-privileged' < <(awk '/^  teardown:/{f=1} f&&/environment:/{print;exit}' '$WF' )"
yes "teardown destroys with nic_attached=false (the prod-network data read stays out of the destroy graph)" \
  "grep -qF 'var nic_attached=false' '$WF'"
yes "the evidence artifact name carries run_attempt (immutable names collide on re-run)" \
  "grep -qF '\${{ github.run_id }}-\${{ github.run_attempt }}' '$WF'"
yes "every step carries a timeout-minutes bound" \
  "python3 -c 'import yaml,sys; d=yaml.safe_load(open(\"$WF\")); sys.exit(0 if all(\"timeout-minutes\" in s for j in d[\"jobs\"].values() for s in j[\"steps\"]) else 1)'"
yes "the job ceiling covers the step sum" \
  "python3 -c 'import yaml,sys; d=yaml.safe_load(open(\"$WF\")); cap=d[\"jobs\"][\"rehearse\"][\"timeout-minutes\"]; tot=sum(s[\"timeout-minutes\"] for s in d[\"jobs\"][\"rehearse\"][\"steps\"]); sys.exit(0 if cap>=tot else 1)'"
yes "the evidence is uploaded as an ARTIFACT (never committed)" \
  "grep -qF 'actions/upload-artifact' '$WF' && ! grep -qE 'git (add|commit|push)' '$WF'"
yes "the in-workflow orphan assertion lists all four hcloud kinds" \
  "grep -qF 'servers volumes ssh_keys firewalls' '$WF'"
yes "since-file writers emit the capture's contract (YYYY-MM-DDTHH:MM:SS — no zone suffix; a trailing Z is a rc=64 refusal)" \
  "[[ \$(grep -c 'date -u +%Y-%m-%dT%H:%M:%S > .*-since.txt' '$WF') -ge 3 ]] && ! grep -q 'date -u +%Y-%m-%dT%H:%M:%SZ' '$WF'"
yes "every parseDateTime64BestEffort call carries the precision arg (the 2-arg (s,'UTC') form is Code 43 — proven live)" \
  "! grep -qE \"parseDateTime64BestEffort\\([^,]+, 'UTC'\\)\" < <(grep -oE 'parseDateTime64BestEffort\\([^)]*\\)' '$ROOT/scripts/followthroughs/inngest-provision-rehearsal-capture.sh') && [[ \$(grep -cE 'parseDateTime64BestEffort.*, 3, .UTC.' '$ROOT/scripts/followthroughs/inngest-provision-rehearsal-capture.sh') -ge 2 ]]"
no "no comment line sits inside a doppler run -- backslash-continuation (a # there is an argv word — proven by the first teardown run)" \
  "awk '/doppler run.*--[[:space:]]*\\\\$/{n=NR} n && NR>n && /^[[:space:]]*#/{print; found=1} n && NR>n && !/^[[:space:]]*#/{n=0} END{exit found?0:1}' '$WF'"

# ── 7. The push-path exclusion ────────────────────────────────────────────────
yes "apply-web-platform-infra.yml excludes this root from its push trigger" \
  "grep -qF '\"!apps/web-platform/infra/inngest-provision-rehearsal/**\"' '$APPLY_WF'"
yes "the exclusion sits AFTER the glob it narrows (later patterns win)" \
  "awk '/paths:/{f=1} f&&/apps\/web-platform\/infra\/\*\*/{a=NR} f&&/inngest-provision-rehearsal/{b=NR} f&&/workflow_dispatch:/{exit} END{exit !(a && b && b>a)}' '$APPLY_WF'"

# ── 8. Prefix + sweep wiring ──────────────────────────────────────────────────
_pfx_tf="$(grep -oE 'rehearsal_host_name[[:space:]]*=[[:space:]]*"[^"]*"' "$REH_CODE" | sed -n '1p' | sed 's/.*"\(.*\)"$/\1/')"
_pfx_wf="$(grep -oE '^[[:space:]]*REHEARSAL_PREFIX:[[:space:]]*\S+' "$WF" | sed -n '1p' | awk '{print $2}')"
_pfx_drift="$(grep -oE '^[[:space:]]*REHEARSAL_PREFIX:[[:space:]]*\S+' "$DRIFT_WF" | sed -n '1p' | awk '{print $2}')"
cases=$((cases + 1))
if [[ "$_pfx_wf" == "soleur-inngest-rehearsal-" ]]; then
  pass "the dispatch workflow pins the trailing-hyphen rehearsal prefix"
else
  fail "workflow REHEARSAL_PREFIX is '${_pfx_wf}' — expected soleur-inngest-rehearsal- (the trailing hyphen is load-bearing: soleur-inngest is a PREFIX of it)"
fi
cases=$((cases + 1))
if [[ "$_pfx_tf" == "${_pfx_wf}"* ]]; then
  pass "the Terraform host name starts with the prefix the sweep matches (${_pfx_wf})"
else
  fail "the Terraform host name '${_pfx_tf}' does not start with the sweep prefix '${_pfx_wf}' — the sweep would match zero servers while a paying host runs"
fi
yes "the drift sweep knows this prefix" \
  "grep -qF 'soleur-inngest-rehearsal-' '$DRIFT_WF'"
yes "the drift sweep knows the rehearsal label" \
  "grep -qF 'soleur-inngest-provision-rehearsal' '$DRIFT_WF'"
# #9919: the scratch-environment check MOVED to this workflow's always() teardown — the
# sweep job's token is config-scoped and could never enumerate soleur-inngest (#9919
# recorded the probe arm failing there, not merely unrun). Both halves of the move are
# pinned: the sweep carries no Doppler probe arm at all, and the teardown job runs the
# environments listing with a floor and a rehearsal_* prefix assert.
# Comment lines are stripped first — the sweep's own run-block comments NAME the moved arm
# (cq-assert-anchor-not-bare-token).
SWEEP_JOB="$(awk '/^  inngest-rehearsal-orphan-sweep:/{f=1} f' "$DRIFT_WF" | sed -E 's/^[[:space:]]*#.*$//')"
yes "the sweep-job extraction is non-empty (else the 'no' rows below are vacuous)" \
  'test -n "$SWEEP_JOB"'
no "the orphan sweep no longer probes scratch Doppler environments (#9919 — moved to teardown)" \
  'grep -q "doppler environments" <<<"$SWEEP_JOB"'
no "the sweep publishes no scratch_env_* outputs and keeps no blind-probe issue filer" \
  'grep -q "scratch_env" <<<"$SWEEP_JOB"'
TEARDOWN_STEP="$(awk '/- name: Assert no scratch Doppler environment remains/{f=1} f' "$WF" | sed -E 's/^[[:space:]]*#.*$//')"
yes "the teardown-step extraction is non-empty (presence pin)" \
  'test -n "$TEARDOWN_STEP"'
yes "the rehearsal teardown asserts on the Doppler environments listing (#9919)" \
  'grep -qF "doppler environments -p soleur-inngest --json" <<<"$TEARDOWN_STEP"'
yes "the teardown check fails on a surviving rehearsal_* environment (slug-or-name prefix match)" \
  'grep -qF "startswith(\"rehearsal_\")" <<<"$TEARDOWN_STEP" && grep -qF "::error::" <<<"$TEARDOWN_STEP"'
yes "the teardown check runs under always() — a failed destroy/assert must not skip it" \
  'grep -qE "if: always\(\)" <<<"$TEARDOWN_STEP"'
HETZ_STEP="$(awk '/- name: Assert no rehearsal orphans remain/{f=1} f&&/- name: Assert no scratch Doppler/{exit} f' "$WF" | sed -E 's/^[[:space:]]*#.*$//')"
yes "the Hetzner-step extraction is non-empty (presence pin)" \
  'test -n "$HETZ_STEP"'
yes "the Hetzner orphan assert also runs under always() — a failed destroy is exactly the case it exists for" \
  'grep -qE "if: always\(\)" <<<"$HETZ_STEP"'
yes "the teardown check demands a declared NON-ZERO floor (>=1 env listed — prd — or the verdict measured nothing)" \
  'grep -qE "ENV_FLOOR: [1-9][0-9]*$" <<<"$TEARDOWN_STEP" && grep -qE "env_total.*-lt.*ENV_FLOOR" <<<"$TEARDOWN_STEP"'

# ── Cross-checks on the sibling artifacts ─────────────────────────────────────
yes "the capture script is executable and bash-syntax-clean" \
  "[[ -x '$CAPTURE' ]] && bash -n '$CAPTURE'"
yes "the capture script carries the terminal verdict sentinel" \
  "grep -qF 'INNGEST_PROVISION_CAPTURE_VERDICT' '$CAPTURE'"
yes "the capture script confines reads to rehearsal hosts" \
  "grep -qF 'soleur-inngest-rehearsal-' '$CAPTURE'"
# The write-on-PASS property, pinned by POSITION: exactly one `$OUT` append exists and it
# sits after the LAST `exit 1`/`exit 2`, so no FAIL/TRANSIENT path can reach it.
_w_count="$(grep -cF '>> "$OUT"' "$CAPTURE")"
_w_pos="$(grep -nF '>> "$OUT"' "$CAPTURE" | head -1 | cut -d: -f1)"
_e_pos="$(grep -nE 'exit [12]' "$CAPTURE" | tail -1 | cut -d: -f1)"
cases=$((cases + 1))
if [[ "$_w_count" == 1 && "$_w_pos" -gt "${_e_pos:-0}" ]]; then
  pass "the capture writes on PASS only (the single evidence append sits past the last early exit)"
else
  fail "the capture writes on PASS only" "appends=${_w_count} at :${_w_pos}; last exit at :${_e_pos}"
fi
yes "the plan-shape guard is executable and bash-syntax-clean" \
  "[[ -x '$SHAPE' ]] && bash -n '$SHAPE'"
yes "the probe script exists and is executable" \
  "[[ -f '$PROBE' ]] && [[ -x '$PROBE' ]] && bash -n '$PROBE'"
# The passphrase state-loss rehearsal lives in a sibling suite, not in this root (this root's file
# inventory is closed and it is applied against real state); point at it so it cannot go missing.
yes "the passphrase import-rehearsal sibling suite exists and is executable" \
  "[[ -x '$DIR/inngest-redis-luks-import-rehearsal.test.sh' ]] && bash -n '$DIR/inngest-redis-luks-import-rehearsal.test.sh'"

# ── floor (ADR-193) ───────────────────────────────────────────────────────────
MIN=110
if (( cases < MIN )); then
  printf '[FATAL] anti-vacuity floor: only %s assertions ran, floor is %s\n' "$cases" "$MIN" >&2
  exit 1
fi
printf '\n=== inngest-provision-rehearsal: %s passed, %s failed (%s assertions) ===\n' "$passes" "$fails" "$cases"
exit $(( fails > 0 ))
