# shellcheck shell=bash
# tests/runner-closed-sets.sh - factory-runner (ADR-352) closed sets and mutation rows for
# apps/factory-orchestrator/infra. SOURCED by main.test.sh (the single entry point
# .github/workflows/infra-validation.yml calls); it uses main.test.sh's ok/bad counters,
# INFRA_DIR, GUARD_ONLY and the one exported TF_PLUGIN_CACHE_DIR. Never run it directly.
#
# Sections:
#   R1  static closed sets over runner-*.tf, runner.auto.tfvars and runner-expected-sets.json
#       (python3 -I, fmt-canonical layout; `terraform fmt -check` runs first in main.test.sh),
#       with in-process mutation rows;
#   R2  Guard 3 (ADR-352 D2): `terraform graph` over a throwaway copy of the root is the authority
#       for "no doppler_service_token resource and no doppler_secret(s) data source", plus the
#       full resource/data address closed set; mutation rows 1-6 run the graph again;
#   R3  F8 real-provider fixture (tests/fixtures/hcloud-null-token): null-token plans with the
#       REAL locked hcloud and cloudflare providers (mock_provider never runs configure);
#   R4  runner-cloud-init.yml rendered at both arms (UNMINTED sentinel, synthetic token), parsed
#       with python3 -I yaml.safe_load, closed top-level keys, runcmd census, base64gzip cap;
#   R5  Guard 1: scripts/runner-plan-shape.sh against synthetic plan JSON (mutation rows 1-4, 6-9, t1-t10)
#       and a real `terraform show -json` of a mocked root (row 5);
#   R6  pins: T2 base-digest parity with apps/web-platform/Dockerfile, F20 commit ancestry.
# R2-R5 need terraform (and network or a warm plugin cache for init); they run unless --guard-only.
# Every fixture value is synthesized (cq-test-fixtures-synthesized-only).
#
# Contract of the static root window (R1r, scan_root), round 5 (CTO ruling 2026-12-21, items a static half, c, e):
#   THREAT MODEL - ACCIDENTAL REGRESSION (the same model as R-census in ADR-352): a well-meant edit to this root that
#     widens what touches runner credentials or runner names. It is NOT a defence against a deliberate, obfuscated
#     .tf edit (see Residual R-confinement). This static window is DEFENCE IN DEPTH: the load-bearing binding for
#     references and for unknown hostnames is scripts/runner-plan-shape.sh steady (plan-JSON configuration references
#     and after_unknown refusal); this window covers what is cheap to see before any plan runs.
#   GUARANTEES - judged on CANONICAL text (hcl_segments: `#`, `//` and `/* */` comments stripped outside strings,
#     lines joined, whitespace collapsed and removed around `.`/`[`/`]`), each rule an allowlist measured from the
#     real tree with a drift row that re-derives it. In the non-runner root files: no reference outside `output` to
#     any resource, data source, module, local or var defined in runner-*.tf (parsed from the runner files) or to a
#     runner_owned address (a pinned provider block reads only what its pin holds); no factory[-_.]?runner substring
#     (separator optional; quotes and interpolation delimiters removed, so "factory-${"runner"}" is seen) except
#     RUNNER_SUBSTR_ALLOW, each line at most its measured count; data types (none), resource providers and
#     `provider =` meta-arguments pinned; .terraform.lock.hcl equal to the provider allowlist. In EVERY root file
#     (runner files included): every terraform and provider block (backend, required_providers, cloud, every provider
#     attribute) equal to PINNED_BLOCKS as whole comment-stripped canonical text, so an endpoint/base_url/endpoints
#     redirect is refused; no file-reading function in FILE_FUNCS_ALL, filesha256/templatefile only as the exact
#     measured FILE_CALL_ALLOW calls (path locals pinned by FILE_PATH_LOCAL_ALLOW), and no /proc text; no provisioner/connection/exec text, no data external/http, no module, heredoc, override or
#     *.tf.json, no ephemeral variable or block and no *_wo/*_wo_version write-only argument. In runner-cloud-init.yml,
#     which templatefile() evaluates whole (comments included): every ${...} is exactly one CLOUD_INIT_VARS_ALLOW name and
#     there is no %{ directive; only the escapes $${ and %%{ are skipped; a missing or unreadable template is refused.
#     In the runner files (R1, scan): no rule or apply_to block in the runner firewall and no network block on the runner
#     server, the dynamic "rule", dynamic "apply_to" and dynamic "network" forms included.
#   DELEGATED - scripts/runner-plan-shape.sh steady judges the plan: the resource-type allowlist, the deep-value
#     refusal of runner strings, owned addresses, forget/import, plan-configuration provisioners, configuration
#     references to runner-defined names, and unknown hostname/domain attributes.
#   RESIDUALS - R-confinement: a deliberate, obfuscated .tf edit can read any credential terraform holds (e.g. a
#     runner name composed by join()/format(), a reference spelled through a function); the boundary is the reviewed
#     PR plus the attended credentialed plan. ESC-3: `output` blocks are exempt from the reference check (a runner
#     address with no factory-runner substring may be output; no root reads this root's outputs, and state already
#     holds every value); outputs are not judged by plan-shape (`output_changes`). R-census: deliberate socket-level
#     bypass of the census.
#     The window is static text over fmt-canonical layout: a form its parser cannot read is refused, not modelled.

RCS_DIR="$INFRA_DIR/tests"
# Case-count floors (TD-10): rows this file adds to the sourced counters, checked before the --guard-only return and at
# the end. Measured counts; raise with every added row (slack is attack budget).
RCS_CASES_START=$((pass + fail))
RCS_MIN_STATIC=173
RCS_MIN_TOTAL=240
# Canonical fixture-dir guard (byte-identical to every tracked copy; fixture-relative-assert P1a).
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
assert_fixture_dir "$INFRA_DIR"
RCS_REPO_ROOT="$(cd "$INFRA_DIR/../../.." && pwd)"
assert_fixture_dir "$RCS_REPO_ROOT"
RCS_WORK="$(mktemp -d -t runner-closed-sets.XXXXXX)"
rcs_cleanup() { rm -rf "$RCS_WORK"; }
trap rcs_cleanup EXIT

rcs_emit() { # read "OK<TAB>msg" / "FAIL<TAB>msg" lines on stdin
  local status msg
  while IFS=$'\t' read -r status msg; do
    [[ -n "$status" ]] || continue
    if [[ "$status" == "OK" ]]; then ok "runner: $msg"; else bad "runner: $msg"; fi
  done
}

# Scrubbed environment for every terraform call: no credential, no TF_LOG, no CLI args.
rcs_tf() {
  (
    unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}" "${!HCLOUD_@}"
    terraform "$@"
  )
}

# --- R1. static closed sets --------------------------------------------------
RCS_R1_OUT="$(python3 -I - "$INFRA_DIR" "$RCS_REPO_ROOT" <<'PY'
import json
import os
import pathlib
import re
import shutil
import sys
import tempfile

infra = pathlib.Path(sys.argv[1])
repo = pathlib.Path(sys.argv[2])

RUNNER_FILES = {
    "runner-access.tf", "runner-doppler.tf", "runner-guards.tf", "runner-host.tf",
    "runner-tunnel-up.tf", "runner-tunnel.tf", "runner-variables.tf", "runner-volume.tf",
}
RUNNER_VARIABLES = {
    "runner_stage", "runner_enabled", "runner_location", "runner_server_type", "hcloud_token_factory",
    "runner_commit_sha", "runner_base_image_digest", "runner_doppler_read_token",
    "runner_betterstack_ingest_host", "runner_secret_generation", "cf_api_token_dns_edit",
}
RUNNER_SENSITIVE = {"hcloud_token_factory", "runner_doppler_read_token", "cf_api_token_dns_edit"}
RUNNER_DATA = {
    "cloudflare_zero_trust_organization.factory_runner",
    "cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner",
}
TFVARS_NAMES = {
    "runner_stage", "runner_enabled", "runner_commit_sha", "runner_betterstack_ingest_host",
    "runner_secret_generation", "runner_server_type", "runner_location", "runner_base_image_digest",
}
PREVENT_DESTROY = {
    "doppler_project.factory_runner", "doppler_environment.factory_runner_stg",
    "random_password.runner_luks_key", "doppler_secret.runner_luks_key", "hcloud_volume.factory_runner_state",
}
WORKER_COPIES = {  # resource -> (name, value) in soleur/dev_factory_staging
    "runner_worker_dispatch_hmac_secret": ("FACTORY_RUNNER_DISPATCH_HMAC_SECRET", "random_password.runner_dispatch_hmac_secret[0].result"),
    "runner_worker_access_client_id": ("FACTORY_RUNNER_ACCESS_CLIENT_ID", "cloudflare_zero_trust_access_service_token.factory_runner[0].client_id"),
    "runner_worker_access_client_secret": ("FACTORY_RUNNER_ACCESS_CLIENT_SECRET", "cloudflare_zero_trust_access_service_token.factory_runner[0].client_secret"),
}
RUNNER_CONFIG_SECRETS = {  # resource -> (name, value) in soleur-factory-runner/stg
    "runner_luks_key": ("RUNNER_LUKS_KEY", "random_password.runner_luks_key[0].result"),
    "runner_tunnel_token": ("TUNNEL_TOKEN", "data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner[0].token"),
    "runner_dispatch_hmac_secret": ("FACTORY_RUNNER_DISPATCH_HMAC_SECRET", "random_password.runner_dispatch_hmac_secret[0].result"),
    # F10: the one named shared secret, pinned by address.
    "runner_callback_hmac_secret": ("CALLBACK_HMAC_SECRET", "random_password.callback_hmac_secret.result"),
}
SHARED_FORBIDDEN = (  # F10: no runner secret reuses a sink, Gate 2 or web-platform secret
    "random_password.dispatch_hmac_secret", "random_password.main_guard_internal_secret",
    "random_password.repair_attestation_secret", "random_password.privacy_hmac_secret",
)
STAGE_COUNT = {
    "access": "local.runner_access_count", "host": "local.runner_host_count",
    "tunnel_up": "local.runner_tunnel_up_count", "unstaged": "local.runner_unstaged_count",
}


def hcl_segments(text):
    """Round 5 (CTO ruling a): lex HCL native syntax into ("code"|"str", text) segments, comments removed. `#` and `//`
    end at the newline; a `/* */` comment keeps its newlines (line numbers hold) and becomes one space (tokens stay
    apart). A string keeps its quotes; `${...}`/`%{...}` inside it is lexed as code (nested strings included) and its
    delimiters stay in the code segment. Heredocs are refused by scan_root before this view is trusted (HEREDOC)."""
    segs, buf = [], []
    stack = [["code", 0]]  # ["code", brace depth] | ["str"]; depth counts braces inside one interpolation
    i, n = 0, len(text)

    def flush(kind):
        if buf:
            segs.append((kind, "".join(buf)))
            buf.clear()

    while i < n:
        top, c = stack[-1], text[i]
        if top[0] == "str":
            if c == "\\":
                buf.append(text[i:i + 2]); i += 2
            elif text.startswith(("$${", "%%{"), i):
                buf.append(text[i:i + 3]); i += 3
            elif text.startswith(("${", "%{"), i):
                flush("str"); stack.append(["code", 0]); buf.append(text[i:i + 2]); i += 2
            elif c == '"':
                buf.append(c); flush("str"); stack.pop(); i += 1
            elif c == "\n":  # a native string never spans lines: close it here (fail-closed, the rest is code)
                flush("str"); stack.pop()
            else:
                buf.append(c); i += 1
            continue
        if c == '"':
            flush("code"); stack.append(["str"]); buf.append(c); i += 1
        elif c == "#" or text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            buf.append(" ")
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            buf.append(" " + "\n" * text.count("\n", i, j)); i = j
        elif c == "}" and len(stack) > 1 and top[1] == 0:
            buf.append(c); flush("code"); stack.pop(); i += 1
        else:
            if c == "{":
                top[1] += 1
            elif c == "}":
                top[1] -= 1
            buf.append(c); i += 1
    flush(stack[-1][0])
    return segs


def strip_comments(text):
    """The text with every comment removed (strings and line structure preserved; trailing whitespace dropped)."""
    return "\n".join(l.rstrip() for l in "".join(s for _, s in hcl_segments(text)).split("\n"))


def canon(text):
    """Canonical one-line view for reference checks: comments stripped, lines joined, whitespace runs outside strings
    collapsed to one space and removed around `.`, `[` and `]` (so `var /**/.x`, `var\\n.x` and `a. b [0]` read as written
    by fmt). String contents are kept verbatim."""
    out = []
    for kind, s in hcl_segments(text):
        if kind == "code":
            s = re.sub(r" ?([.\[\]]) ?", r"\1", re.sub(r"\s+", " ", s))
        out.append(s)
    return "".join(out).strip()


def flat(canon_text):
    """Substring view: a canonical text with quotes, interpolation delimiters and whitespace removed, so
    "factory-${"runner"}", "factory-${""}runner" and "/pr${""}oc" read as factory-runner and /proc."""
    return re.sub(r'\s|"|[$%]\{~?|~?\}', "", canon_text)


def canon_lines(text):
    """A block body as the tuple of its non-empty canonical lines (the pin form)."""
    return tuple(c for c in (canon(l) for l in strip_comments(text).splitlines()) if c)


def call_text(ctext, start):
    """The call starting at ctext[start] (a canonical text, function name first) through its balanced closing paren,
    parens inside string literals ignored; the rest of the text when it never closes (fail-closed: matches no entry)."""
    depth, in_str, i = 0, False, ctext.index("(", start)
    while i < len(ctext):
        ch = ctext[i]
        if in_str:
            if ch == "\\":
                i += 1
            elif ch == '"':
                in_str = False
        elif ch == '"':
            in_str = True
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return ctext[start:i + 1]
        i += 1
    return ctext[start:]


def top_blocks(text):
    """fmt-canonical top-level blocks: header at column 0, closing brace at column 0."""
    blocks = []
    lines = strip_comments(text).splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        m = re.match(r'^([a-z_]+)((?:\s+"[^"]*")*)\s*\{\s*$', line)
        if m:
            labels = re.findall(r'"([^"]*)"', m.group(2))
            j = i + 1
            while j < len(lines) and lines[j] != "}":
                j += 1
            blocks.append((m.group(1), labels, "\n".join(lines[i + 1 : j])))
            i = j + 1
            continue
        if line.strip():
            blocks.append(("<stray>", [line.strip()[:40]], ""))
        i += 1
    return blocks


def attr(body, name):
    m = re.search(r'^  ' + re.escape(name) + r'\s*=\s*(.+)$', body, re.M)
    return m.group(1).strip() if m else None


def nested_block(names, body):
    """Whether a resource body holds a first-level block of one of the names (`a|b`), written out or as `dynamic "a"`."""
    return re.search(r'^  (?:dynamic\s+"?)?(?:' + names + r')"?\s*\{', body, re.M) is not None


def scan(files, tfvars_text, sets_doc, all_root_text):
    v = []
    names = set(files)
    if names != RUNNER_FILES:
        v.append(f"runner file set mismatch: {sorted(names)}")
    resources, datas, variables, locals_seen = {}, set(), {}, set()
    for fname, text in sorted(files.items()):
        for kind, labels, body in top_blocks(text):
            if kind == "resource" and len(labels) == 2:
                resources[f"{labels[0]}.{labels[1]}"] = (fname, body)
            elif kind == "data" and len(labels) == 2:
                datas.add(f"{labels[0]}.{labels[1]}")
            elif kind == "variable" and len(labels) == 1:
                variables[labels[0]] = body
            elif kind == "locals":
                for m in re.finditer(r'^  ([a-z_]+)\s*=', body, re.M):
                    locals_seen.add(m.group(1))
            else:
                v.append(f"{fname}: top-level {kind} {labels} disallowed in runner files")
        for bad_tok in ("provisioner", "connection {", "any_valid_service_token", "everyone", "local-exec", "remote-exec", "-target"):
            if bad_tok in strip_comments(text):
                v.append(f"{fname}: forbidden token {bad_tok!r}")
    owned = set(sets_doc.get("runner_owned", []))
    if set(resources) != owned:
        v.append(f"runner resources {sorted(set(resources) ^ owned)} differ from runner-expected-sets.json runner_owned")
    if datas != RUNNER_DATA:
        v.append(f"runner data sources mismatch: {sorted(datas)}")
    if set(variables) != RUNNER_VARIABLES:
        v.append(f"runner variables mismatch: {sorted(set(variables) ^ RUNNER_VARIABLES)}")
    for name, body in variables.items():
        sens = attr(body, "sensitive") == "true"
        if (name in RUNNER_SENSITIVE) != sens:
            v.append(f'variable "{name}": sensitive must be {name in RUNNER_SENSITIVE}')
    if variables.get("runner_doppler_read_token") is not None and attr(variables["runner_doppler_read_token"], "default") != '"UNMINTED"':
        v.append('variable "runner_doppler_read_token": default must be the "UNMINTED" sentinel')
    for name in ("hcloud_token_factory", "cf_api_token_dns_edit", "runner_commit_sha", "runner_betterstack_ingest_host"):
        if name in variables and attr(variables[name], "default") != "null":
            v.append(f'variable "{name}": default must be null')

    # Gating: every runner resource is count-gated by exactly one stage local (guard: count = 1).
    for addr, (fname, body) in sorted(resources.items()):
        count = attr(body, "count")
        if addr == "terraform_data.runner_guard":
            if count != "1":
                v.append(f"{addr}: count must be 1")
            continue
        if count not in STAGE_COUNT.values():
            v.append(f"{addr}: count must be one of the stage locals (got {count})")
        for bad_attr in ("for_each",):
            if attr(body, bad_attr) is not None:
                v.append(f"{addr}: {bad_attr} disallowed")
    want_gate = {
        "runner-access.tf": STAGE_COUNT["access"], "runner-doppler.tf": STAGE_COUNT["unstaged"],
        "runner-volume.tf": STAGE_COUNT["unstaged"], "runner-host.tf": STAGE_COUNT["host"],
        "runner-tunnel.tf": STAGE_COUNT["host"], "runner-tunnel-up.tf": STAGE_COUNT["tunnel_up"],
    }
    for addr, (fname, body) in resources.items():
        if fname in want_gate and attr(body, "count") != want_gate[fname]:
            v.append(f"{addr}: must be gated by {want_gate[fname]} ({fname})")

    # prevent_destroy closed set
    for addr, (fname, body) in resources.items():
        has_pd = re.search(r'^    prevent_destroy = true$', body, re.M) is not None
        if (addr in PREVENT_DESTROY) != has_pd:
            v.append(f"{addr}: prevent_destroy must be {addr in PREVENT_DESTROY}")

    def body_of(addr):
        return resources.get(addr, ("", ""))[1]

    srv = body_of("hcloud_server.factory_runner")
    if not re.search(r'^    ignore_changes\s*=\s*\[user_data\]$', srv, re.M):
        v.append("hcloud_server.factory_runner: lifecycle ignore_changes must be exactly [user_data] (Guard 3)")
    if not re.search(r'^    replace_triggered_by = \[terraform_data\.runner_host_inputs\[count\.index\]\]$', srv, re.M):
        v.append("hcloud_server.factory_runner: replace_triggered_by must name terraform_data.runner_host_inputs[count.index]")
    if attr(srv, "backups") != "false":
        v.append("hcloud_server.factory_runner: backups must be false")
    if attr(srv, "user_data") != "base64gzip(local.runner_cloud_init)":
        v.append("hcloud_server.factory_runner: user_data must be base64gzip(local.runner_cloud_init)")
    if attr(srv, "firewall_ids") != "[hcloud_firewall.factory_runner[0].id]":
        v.append("hcloud_server.factory_runner: firewall_ids must attach hcloud_firewall.factory_runner at create")
    if attr(srv, "shutdown_before_deletion") != "true":
        v.append("hcloud_server.factory_runner: shutdown_before_deletion must be true")
    for forbidden in ("ssh_keys", "placement_group_id", "rescue", "iso"):
        if attr(srv, forbidden) is not None:
            v.append(f"hcloud_server.factory_runner: {forbidden} disallowed")
    if nested_block("network", srv):
        v.append("hcloud_server.factory_runner: no network block (no hcloud_network)")
    if "cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner" not in srv or "cloudflare_dns_record.factory_runner" not in srv:
        v.append("hcloud_server.factory_runner: depends_on must name the tunnel config and the DNS record")
    if not re.search(r'length\(base64gzip\(local\.runner_cloud_init\)\) <= 32768', srv):
        v.append("hcloud_server.factory_runner: the 32,768-byte base64gzip precondition is missing")
    fw = body_of("hcloud_firewall.factory_runner")
    if nested_block("rule|apply_to", fw):
        v.append("hcloud_firewall.factory_runner: must have zero rule and apply_to blocks")
    vol = body_of("hcloud_volume.factory_runner_state")
    if attr(vol, "format") is not None:
        v.append("hcloud_volume.factory_runner_state: format must be unset (LUKS on the host)")
    if attr(vol, "delete_protection") != "true":
        v.append("hcloud_volume.factory_runner_state: delete_protection must be true")
    if attr(vol, "location") != "var.runner_location" or attr(vol, "size") != "10":
        v.append("hcloud_volume.factory_runner_state: size 10 at var.runner_location")
    att = body_of("hcloud_volume_attachment.factory_runner_state")
    if attr(att, "automount") != "false":
        v.append("hcloud_volume_attachment.factory_runner_state: automount must be false")
    tun = body_of("cloudflare_zero_trust_tunnel_cloudflared.factory_runner")
    if not re.search(r'^    ignore_changes = \[tunnel_secret, config_src\]$', tun, re.M):
        v.append("cloudflare_zero_trust_tunnel_cloudflared.factory_runner: ignore_changes must be [tunnel_secret, config_src]")
    if attr(tun, "config_src") != '"cloudflare"' or attr(tun, "secret") is not None:
        v.append("cloudflare_zero_trust_tunnel_cloudflared.factory_runner: config_src = cloudflare, v5 tunnel_secret only")
    cfg = body_of("cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner")
    if re.search(r'^\s*access\s*\{', cfg, re.M) or not re.search(r'^\s*access = \{$', cfg, re.M):
        v.append("tunnel config: origin_request.access must use the v5 attribute form (access = { ... })")
    if not re.search(r'^\s*required\s*=\s*true$', cfg, re.M) or 'service  = "http://127.0.0.1:8787"' not in cfg or 'service = "http_status:404"' not in cfg:
        v.append("tunnel config: ingress must require origin Access, target 127.0.0.1:8787 and end with http_status:404")
    pol = body_of("cloudflare_zero_trust_access_policy.factory_runner")
    if attr(pol, "decision") != '"non_identity"' or "token_id = cloudflare_zero_trust_access_service_token.factory_runner[0].id" not in pol or pol.count("token_id") != 1:
        v.append("runner Access policy: non_identity, include only the runner service token")
    app = body_of("cloudflare_zero_trust_access_application.factory_runner")
    if attr(app, "domain") != "local.runner_hostname" or attr(app, "session_duration") != '"15m"' or attr(app, "service_auth_401_redirect") != "true":
        v.append("runner Access application: domain local.runner_hostname, 15m session, service_auth_401_redirect")
    for addr, (fname, body) in resources.items():
        if addr.startswith("cloudflare_") and addr != "cloudflare_dns_record.factory_runner" and attr(body, "account_id") != "local.cf_account_id":
            v.append(f"{addr}: account_id must be local.cf_account_id")
    dns = body_of("cloudflare_dns_record.factory_runner")
    if attr(dns, "zone_id") != "local.soleur_zone_id" or attr(dns, "proxied") != "true" or attr(dns, "type") != '"CNAME"':
        v.append("cloudflare_dns_record.factory_runner: proxied CNAME in local.soleur_zone_id")
    if attr(dns, "name") != "local.runner_hostname":
        v.append("cloudflare_dns_record.factory_runner: name must be local.runner_hostname")
    if attr(dns, "content") != '"${cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].id}.cfargotunnel.com"':
        v.append("cloudflare_dns_record.factory_runner: content must be the runner tunnel's cfargotunnel.com name")
    # F7: exactly one resource across the whole root names the cloudflare.dns alias.
    dns_users = re.findall(r'^  provider\s*=\s*cloudflare\.dns\s*$', all_root_text, re.M)
    if len(dns_users) != 1 or attr(dns, "provider") != "cloudflare.dns":
        v.append(f"exactly one resource (cloudflare_dns_record.factory_runner) may use provider = cloudflare.dns (found {len(dns_users)})")
    # F5/F5r keepers
    rp = body_of("random_password.runner_dispatch_hmac_secret")
    if "generation = tostring(var.runner_secret_generation)" not in rp:
        v.append("random_password.runner_dispatch_hmac_secret: keepers must carry runner_secret_generation")
    for addr in ("random_id.runner_tunnel_secret", "random_password.runner_luks_key"):
        if "keepers" in body_of(addr):
            v.append(f"{addr}: no keepers (F5r)")
    hin = body_of("terraform_data.runner_host_inputs")
    if "local.runner_cloud_init_keyless" not in hin or "var.runner_secret_generation" not in hin or "var.runner_doppler_read_token" in hin:
        v.append("terraform_data.runner_host_inputs: keyless render + generation, never the read token")
    if "replace_triggered_by" in body_of("terraform_data.runner_host_inputs"):
        v.append("terraform_data.runner_host_inputs: no replace_triggered_by")

    # Doppler: project, one environment `stg`, no `prd` anywhere, closed secret sets.
    env = body_of("doppler_environment.factory_runner_stg")
    if attr(env, "slug") != "local.runner_doppler_config" or 'runner_doppler_config  = "stg"' not in files.get("runner-variables.tf", ""):
        v.append("doppler_environment.factory_runner_stg: slug must be local.runner_doppler_config (= stg)")
    if 'runner_doppler_project = "soleur-factory-runner"' not in files.get("runner-variables.tf", ""):
        v.append("local.runner_doppler_project must be soleur-factory-runner")
    # The project literal (census G7c/G7k admit no indexed reference): the environment names the same project
    # as local.runner_doppler_project and orders after it explicitly.
    if attr(env, "project") != '"soleur-factory-runner"' or attr(env, "depends_on") != "[doppler_project.factory_runner]":
        v.append('doppler_environment.factory_runner_stg: project must be "soleur-factory-runner" with depends_on = [doppler_project.factory_runner]')
    for addr, (fname, body) in resources.items():
        if addr.startswith("doppler_") and re.search(r'"prd[^"]*"', body):
            v.append(f"{addr}: no runner Doppler resource names a prd slug, config or project")
    secrets = {a.split(".", 1)[1]: b for a, (f, b) in resources.items() if a.startswith("doppler_secret.")}
    if set(secrets) != set(WORKER_COPIES) | set(RUNNER_CONFIG_SECRETS):
        v.append(f"runner doppler_secret closed set mismatch: {sorted(secrets)}")
    for name, (sname, val) in WORKER_COPIES.items():
        b = secrets.get(name, "")
        if attr(b, "project") != '"soleur"' or attr(b, "config") != "doppler_config.factory_staging.name" or attr(b, "name") != f'"{sname}"' or attr(b, "value") != val:
            v.append(f"doppler_secret.{name}: must write {sname} = {val} into soleur/dev_factory_staging")
    for name, (sname, val) in RUNNER_CONFIG_SECRETS.items():
        b = secrets.get(name, "")
        if attr(b, "project") != '"soleur-factory-runner"' or attr(b, "config") != "doppler_environment.factory_runner_stg[0].slug" or attr(b, "name") != f'"{sname}"' or attr(b, "value") != val:
            v.append(f"doppler_secret.{name}: must write {sname} = {val} into soleur-factory-runner/stg")
    for name, b in secrets.items():
        for forbidden in SHARED_FORBIDDEN:
            if forbidden in b:
                v.append(f"doppler_secret.{name}: runner secret must not reuse {forbidden} (F10)")
        for tok in ("var.doppler_token_tf", "var.cf_factory_api_token", "var.hcloud_token_factory", "var.cf_api_token_dns_edit", "var.runner_doppler_read_token"):
            if tok in b:
                v.append(f"doppler_secret.{name}: must not copy credential {tok}")

    # runner.auto.tfvars: exactly the eight names, literals only, no secret.
    assigned = []
    for line in tfvars_text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        m = re.match(r'^([a-z_]+)\s*=\s*(null|true|false|[0-9]+|"[^"$%]*")$', s)
        if not m:
            v.append(f"runner.auto.tfvars: line is not a literal assignment: {s[:60]!r}")
            continue
        assigned.append(m.group(1))
    if sorted(assigned) != sorted(TFVARS_NAMES) or len(assigned) != len(set(assigned)):
        v.append(f"runner.auto.tfvars must assign exactly the eight names once each (got {sorted(assigned)})")
    values = [l.split("=", 1)[1].strip() for l in tfvars_text.splitlines() if "=" in l and not l.strip().startswith("#")]
    # The digest and the commit pin are the only long hex values allowed.
    values = "\n".join(x for x in values if not re.fullmatch(r'"(sha256:[0-9a-f]{64}|[0-9a-f]{40})"', x))
    if re.search(r'dp\.st\.|eyJ[A-Za-z0-9_-]{10}|[A-Za-z0-9_-]{32,}', values):
        v.append("runner.auto.tfvars must hold no secret-shaped value")

    # Expected-set table shape.
    sets = sets_doc.get("sets", {})
    want_sets = {"none", "access", "host", "tunnel_up", "steady", "host-replace", "generation-rotation", "callback-rotation",
                 "token-rotation", "rollback-tunnel_up-to-host", "rollback-host-to-access", "rollback-access-to-none", "revert-worker"}
    if set(sets) != want_sets:
        v.append(f"runner-expected-sets.json set names mismatch: {sorted(sets)}")
    if sets.get("steady") != []:
        v.append("runner-expected-sets.json: steady must be the empty set (F24)")
    for sname, rows in sets.items():
        for r in rows:
            if set(r) != {"address", "actions"} or not isinstance(r["actions"], list):
                v.append(f"runner-expected-sets.json: malformed row in {sname}")
        if sname != "steady" and not rows:
            v.append(f"runner-expected-sets.json: {sname} must not be empty")
    for s in ("none",):
        if {"terraform_data.runner_guard[0]", "cloudflare_workflow.runner_purge"} - {r["address"] for r in sets.get(s, [])}:
            v.append("runner-expected-sets.json: the Apply 0 set must include runner_guard[0] and runner_purge")
    return v


# Guard 2 of #14450: an in-place rotation of the runner's Access service token updates the token and every holder of its
# client_secret, so the set is pinned literally and the two rotation attributes are literals (a computed date plans a
# change on every run, and steady would then refuse every apply).
TOKEN_ROTATION_ROWS = [
    {"address": "cloudflare_zero_trust_access_service_token.factory_runner[0]", "actions": ["update"]},
    {"address": "doppler_secret.runner_worker_access_client_secret[0]", "actions": ["update"]},
]
TOKEN_LABELS = ["cloudflare_zero_trust_access_service_token", "factory_runner"]


def scan_rotation(text, sets):
    v = []
    if sorted(sets.get("token-rotation", []), key=lambda r: r["address"]) != TOKEN_ROTATION_ROWS:
        v.append("token-rotation must hold exactly the two rows of TOKEN_ROTATION_ROWS; each new reader of the runner "
                 "token's client_secret joins the set and that constant (#14327 adds the Worker row)")
    # runner-apply.sh compares the secret before and after only for token-rotation.
    for name in sorted(sets):
        if name != "token-rotation" and any(r["address"] == TOKEN_ROTATION_ROWS[0]["address"] and "update" in r["actions"] for r in sets[name]):
            v.append(f"{name} updates the runner token: only token-rotation may, because only its apply checks that the secret changed")
    bodies = [b for k, l, b in top_blocks(text) if k == "resource" and l == TOKEN_LABELS]
    if len(bodies) != 1:
        v.append(f"the runner token block was found {len(bodies)} times, so its rotation attributes were not read")
    for body in bodies:
        version, expiry = attr(body, "client_secret_version"), attr(body, "previous_client_secret_expires_at")
        if version is not None and not re.fullmatch(r"[1-9][0-9]*", version):
            v.append(f"client_secret_version must be an integer literal (got {version})")
        if expiry is not None and not re.fullmatch(r'"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z"', expiry):
            v.append(f"previous_client_secret_expires_at must be a quoted YYYY-MM-DDTHH:MM:SSZ literal (got {expiry})")
    return v


PROJECT_PREFIX = "soleur-factory-runner"  # any string literal equal to it or starting with it (SB-2)
# The one non-runner string literal that starts with the runner project name: the Art. 17 purge
# workflow's name (a cloudflare_workflow, not a doppler project). Allowlisted as the exact whole line.
PROJECT_PREFIX_ALLOW = re.compile(r'^\s*runner_purge_workflow_name\s*=\s*"soleur-factory-runner-purge-staging"\s*$')
STRING_LIT = re.compile(r'"((?:[^"\\]|\\.)*)"')
HEREDOC = re.compile(r"<<-?\s*[A-Za-z_]")
RAW_HEADER = re.compile(r'(?m)^[a-z_]+(?:[ \t]+"[^"]*")*[ \t]*\{[ \t]*$')
RUNNER_FILE_RE = re.compile(r"^runner-[^/]*\.tf$")
# Block kinds a NON-runner root file may hold (SB-2: an allowlist, never a denylist). resource,
# locals, variable, output, terraform and provider are what main/worker/access/storage/dispatch-sink/
# outputs/variables.tf use; data is admitted for non-runner provider types only; moved/import/removed
# are admitted only while they name no runner_owned address. check, ephemeral, module and any
# kind Terraform adds later are refused outside runner-*.tf.
NON_RUNNER_KINDS = {"resource", "data", "locals", "variable", "output", "terraform", "provider", "moved", "import", "removed"}
RUNNER_PROVIDER_DATA = ("hcloud_", "doppler_", "cloudflare_zero_trust_")
# Round 3 (ST-1): what runs BEFORE plan-shape steady sees the plan, or that no plan row shows, is refused in EVERY root
# *.tf, runner files included (none uses any of them): provisioner and connection blocks, local-exec/remote-exec text,
# and the plan-time data sources external and http.
PROVISIONER_RE = re.compile(r'(?m)^\s*provisioner\s+"')
CONNECTION_RE = re.compile(r"(?m)^\s*connection\s*\{")
EXEC_TEXT_RE = re.compile(r"local-exec|remote-exec")
PLAN_TIME_DATA = ("external", "http")
# The runner obligation outside runner_owned (scripts/runner-plan-shape.sh OBLIGATIONS, ST-5): no moved/import/removed
# block may name it (a `removed` block plans a forget, which drops in-flight Art. 17 purge instances).
OBLIGATION_ADDRS = {"cloudflare_workflow.runner_purge"}
# Round 4 (ESC-1/ESC-2): the non-runner files are CONFINED to the subset the guards model exactly. Every set below is
# an ALLOWLIST measured from the real tree on 2026-12-21; a drift row re-derives each one from the tree and goes RED
# on any difference in either direction, so a widening is a visible edit to this guard.
# required_providers (local name -> source): the lock file must hold exactly these sources (the terraform block itself is
# pinned whole by PINNED_BLOCKS below, which carries the same four entries).
REQUIRED_PROVIDERS_ALLOW = {"cloudflare": "cloudflare/cloudflare", "doppler": "DopplerHQ/doppler",
                            "hcloud": "hetznercloud/hcloud", "random": "hashicorp/random"}
# Round 5 (CTO ruling c; CQ2-1): every `terraform` and `provider` block in EVERY root *.tf (runner files included) is
# pinned WHOLE: (file, kind, labels, comment-stripped canonical body lines), compared as a multiset by exact equality.
# This covers backend, required_providers, cloud and every provider attribute, so an `endpoint`/`base_url`/`endpoints`
# redirect of a token, a new provider block, a second terraform block and a provider reading anything new are all
# refused. It SUBSUMES the round-4 per-provider var allowlist and the required_providers entry check (both removed).
# Measured from the real tree on 2026-12-21; the drift row re-derives it. A reviewed change edits this constant.
PINNED_BLOCKS = (
    ("main.tf", "terraform", (), (
        'backend "s3" {', 'bucket = "soleur-terraform-state"', 'key = "factory-orchestrator/terraform.tfstate"',
        'region = "auto"', 'endpoints = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }',
        "skip_credentials_validation = true", "skip_requesting_account_id = true", "skip_metadata_api_check = true",
        "skip_region_validation = true", "skip_s3_checksum = true", "use_path_style = true", "use_lockfile = false", "}",
        "required_providers {",
        "cloudflare = {", 'source = "cloudflare/cloudflare"', 'version = "~> 5.30"', "}",
        "doppler = {", 'source = "DopplerHQ/doppler"', 'version = "~> 1.21"', "}",
        "hcloud = {", 'source = "hetznercloud/hcloud"', 'version = "~> 1.63.0"', "}",
        "random = {", 'source = "hashicorp/random"', 'version = "~> 3.6"', "}",
        "}", 'required_version = ">= 1.7"')),
    ("main.tf", "provider", ("cloudflare",), (
        "api_token = var.cf_factory_api_token", "retries = 6", "min_backoff = 15", "max_backoff = 120")),
    ("main.tf", "provider", ("cloudflare",), (
        'alias = "dns"', "api_token = var.cf_api_token_dns_edit", "retries = 6", "min_backoff = 15", "max_backoff = 120")),
    ("main.tf", "provider", ("doppler",), ("doppler_token = var.doppler_token_tf",)),
    ("main.tf", "provider", ("hcloud",), ('token = coalesce(var.hcloud_token_factory, format("%064d", 0))',)),
)
PINNED_KINDS = ("terraform", "provider")
# Round 5 (CTO ruling c; ESC2-3): file-reading functions and /proc text are refused in EVERY root *.tf (judged on the
# canonical text of the whole file, so a call split across lines or comments is seen; /proc also with interpolation
# boundaries removed). FILE_FUNCS_ALL: allowlist empty. FILE_FUNCS_PINNED (lead decision, 2026-12-21): refused except
# the exact (file, canonical call text) entries of FILE_CALL_ALLOW, each at most its measured count; the arguments
# match exactly, and the path literal each filesha256 argument names is pinned by FILE_PATH_LOCAL_ALLOW (the only
# canonical lines that may assign those locals). Measured from the real tree on 2026-12-21: worker.tf and
# dispatch-sink.tf (filesha256 of the Worker bundles), runner-host.tf twice (templatefile, the cloud-init
# render at both arms). A drift and a load-bearing row per entry re-derive them.
FILE_FUNCS_ALL = ("abspath", "file", "filebase64", "filebase64sha256", "filebase64sha512", "fileexists", "filemd5",
                  "fileset", "filesha1", "filesha512", "pathexpand")
FILE_FUNCS_PINNED = ("filesha256", "templatefile")
# No `:` in the lookbehind: `core::file(...)` is the same built-in under its namespaced name.
FILE_FUNC_RE = re.compile(r"(?<![\w.-])(" + "|".join(FILE_FUNCS_ALL + FILE_FUNCS_PINNED) + r") ?\(")
# The non-secret keys both cloud-init renders pass (runner-host.tf), canonical form.
CLOUD_INIT_INPUT_KEYS = ('runner_commit_sha = local.runner_cloud_init_inputs.runner_commit_sha '
                         'runner_base_image_digest = local.runner_cloud_init_inputs.runner_base_image_digest '
                         'worker_origin = local.runner_cloud_init_inputs.worker_origin '
                         'betterstack_ingest_host = local.runner_cloud_init_inputs.betterstack_ingest_host '
                         'state_volume_id = local.runner_unstaged_count == 1 ? hcloud_volume.factory_runner_state[0].id : "" ')
FILE_CALL_ALLOW = {
    ("dispatch-sink.tf", "filesha256(local.dispatch_sink_dist_file)"): 1,
    ("worker.tf", "filesha256(local.worker_dist_file)"): 1,
    ("runner-host.tf", 'templatefile("${path.module}/runner-cloud-init.yml", { ' + CLOUD_INIT_INPUT_KEYS +
                       'runner_doppler_read_token = "UNMINTED" })'): 1,
    ("runner-host.tf", 'templatefile("${path.module}/runner-cloud-init.yml", { ' + CLOUD_INIT_INPUT_KEYS +
                       'runner_doppler_read_token = var.runner_doppler_read_token })'): 1,
}
FILE_PATH_LOCAL_ALLOW = {
    ("variables.tf", 'worker_dist_file = "${path.module}/../worker/dist/index.js"'): 1,
    ("variables.tf", 'dispatch_sink_dist_file = "${path.module}/../worker/dist/dispatch-sink.js"'): 1,
}
FILE_PATH_LOCAL_RE = re.compile(r"^(?:" + "|".join(sorted({re.escape(c.split(" = ", 1)[0]) for _, c in FILE_PATH_LOCAL_ALLOW}))
                                + r") ?=")
# The template of both renders is evaluated by templatefile(), its comments included, so a function call in it reads the
# terraform host's files. Every `${...}` in it must hold exactly one of these names (no spaces, no expression), and every
# `%{` is refused. The names are the keys both FILE_CALL_ALLOW renders pass; a drift row compares the constant, the
# template and the two vars maps.
CLOUD_INIT_TEMPLATE = "runner-cloud-init.yml"
CLOUD_INIT_VARS_ALLOW = frozenset({"runner_commit_sha", "runner_base_image_digest", "worker_origin",
                                   "betterstack_ingest_host", "state_volume_id", "runner_doppler_read_token"})
# `$${` and `%%{` are the escapes (also after more `$` or `%`: measured on Terraform 1.10.5, `$$${x}` renders `$${x}`).
# The group is None for an interpolation that holds a brace or never closes.
TEMPLATE_SEQ_RE = re.compile(r"(?<!\$)\$\{(?:([^{}]*)\})?|(?<!%)%\{")
PROC_RE = re.compile(r"/proc\b", re.I)
# Ephemeral and write-only values never enter a saved plan, and scripts/runner-apply.sh gives `terraform apply` no
# TF_VAR_*: that is sound only while the plan carries every value, so both are refused in EVERY root *.tf.
WRITE_ONLY_RE = re.compile(r"(?<![\w.-])([A-Za-z][\w-]*_wo(?:_version)?)\s*[=:](?!=)")
# Data source types the non-runner files declare (none): any data source runs at plan time, before plan-shape.
NONRUNNER_DATA_TYPES = frozenset()
# Provider of each non-runner resource type (its first `_` segment); hcloud_ is refused separately.
NONRUNNER_RESOURCE_PROVIDERS = frozenset({"cloudflare", "doppler", "random"})
# `provider = ...` meta-arguments on non-runner resource/data blocks (none).
NONRUNNER_PROVIDER_META = frozenset()
# Any factory[-_.]?runner substring (case-insensitive; the separator optional) in a non-runner file is refused except on
# these exact (file, canonical line) entries, each admitted at most its measured COUNT times (CQ2-4: a duplicate is
# refused). Judged on the comment-stripped canonical line with quotes, interpolation delimiters and whitespace removed
# (flat), so "factory-${"runner"}" and "factory-${""}runner" are seen (round 5, ESC2-2). It closes composed and
# partly-unknown values (ESC-1: a "${<unknown>}factory-runner-staging..." domain carries no known value for the plan's
# deep-value check).
RUNNER_SUBSTR = re.compile(r"factory[-_.]?runner", re.I)
RUNNER_SUBSTR_ALLOW = {
    ("outputs.tf", 'description = "factory-runner Cloudflare Tunnel id (null below runner_stage = host)."'): 1,
    ("outputs.tf", "value = one(cloudflare_zero_trust_tunnel_cloudflared.factory_runner[*].id)"): 1,
    ("outputs.tf", 'description = "factory-runner Access application AUD tag (null below runner_stage = access)."'): 1,
    ("outputs.tf", "value = one(cloudflare_zero_trust_access_application.factory_runner[*].aud)"): 1,
    ("outputs.tf", 'description = "factory-runner Hetzner server id (null below runner_stage = host)."'): 1,
    ("outputs.tf", "value = one(hcloud_server.factory_runner[*].id)"): 1,
    ("variables.tf", 'runner_purge_workflow_name = "soleur-factory-runner-purge-staging"'): 1,
    ("variables.tf", 'description = "Doppler token used to manage the dev_factory_staging branch config (inherits soleur/dev; no machine token is minted for it) and the soleur-factory-runner project."'): 1,
}


def widen(const):
    """The tail of every allowlist-backed refusal: which constant of this file a reviewed widening edits."""
    return f"allowlist {const}; widening it needs review"


def owned_ref_re(owned):
    if not owned:
        return None
    alts = "|".join(re.escape(a) for a in sorted(owned))
    return re.compile(r"(?<![\w.])(?:" + alts + r")(?![\w-])")


def runner_names(root_dir, listed):
    """Names DEFINED in runner-*.tf, parsed from the files (never a hand list): every attribute of a
    top-level locals block, every variable label, and every referenceable address (ESC-01): resources as
    `<type>.<name>`, data sources as `data.<type>.<name>`, module calls as `module.<name>`."""
    locs, vars_, addrs = set(), set(), set()
    for n in listed:
        if not RUNNER_FILE_RE.match(n):
            continue
        for kind, labels, body in top_blocks((root_dir / n).read_text()):
            if kind == "locals":
                locs |= set(re.findall(r"(?m)^  ([A-Za-z_][A-Za-z0-9_-]*)\s*=", body))
            elif kind == "variable" and labels:
                vars_.add(labels[0])
            elif kind == "resource" and len(labels) > 1:
                addrs.add(f"{labels[0]}.{labels[1]}")
            elif kind == "data" and len(labels) > 1:
                addrs.add(f"data.{labels[0]}.{labels[1]}")
            elif kind == "module" and labels:
                addrs.add(f"module.{labels[0]}")
    return locs, vars_, addrs


def nonrunner_surface(root_dir, listed):
    """The provider surface of the non-runner files, parsed from the files: data types, resource providers and `provider =`
    meta-arguments. (Round 5: required_providers and provider blocks are pinned whole by PINNED_BLOCKS instead.)"""
    data_t, res_p, meta = set(), set(), set()
    for n in listed:
        if RUNNER_FILE_RE.match(n):
            continue
        for kind, labels, body in top_blocks((root_dir / n).read_text()):
            if kind in ("resource", "data") and labels:
                if kind == "data":
                    data_t.add((n, labels[0]))
                else:
                    res_p.add((n, labels[0].split("_", 1)[0]))
                meta |= {(n, m.group(1)) for m in re.finditer(r"(?m)^\s+provider\s*=\s*(\S+)", body)}
    return data_t, res_p, meta


def scan_template(root_dir):
    """The template rule: every evaluated sequence of CLOUD_INIT_TEMPLATE is `${<allowed name>}`."""
    try:
        text = (root_dir / CLOUD_INIT_TEMPLATE).read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as e:
        return [f"{CLOUD_INIT_TEMPLATE}: template cannot be read ({type(e).__name__}, fail-closed)"]
    v = []
    for m in TEMPLATE_SEQ_RE.finditer(text):
        where = f"{CLOUD_INIT_TEMPLATE}:{text.count(chr(10), 0, m.start()) + 1}"
        shown = text[m.start():].split("\n", 1)[0][:60]
        if m.group(0) == "%{":
            v.append(f"{where}: template directive is refused (templatefile evaluates it, in a comment too): {shown}")
        elif m.group(1) not in CLOUD_INIT_VARS_ALLOW:
            v.append(f"{where}: template interpolation is not exactly one allowed name (templatefile evaluates it, in a "
                     f"comment too; {widen('CLOUD_INIT_VARS_ALLOW')}): {shown}")
    return v


def scan_root(root_dir, owned, allow_substr=None, call_allow=None, path_allow=None):
    """SA-A1/SB-1/SB-2: the runner window is EVERY *.tf of the root (derived from the directory, never
    hand-listed). Anywhere in the root: no module block, no *.tf.json and no *override.tf (unparsed or
    merging forms), no heredoc (the comment stripper is line-based, SB-5), no provisioner or connection block,
    no local-exec/remote-exec text, no data external/http (ST-1), no moved/import/removed block
    naming a runner_owned address, and every column-0 block header the raw text holds is one the
    parser found (SB-8 positive control). Outside runner-*.tf: only NON_RUNNER_KINDS; no hcloud_*; no
    resource/data header that IS a runner_owned address; no data source of a runner provider type; no
    reference (outside output) to a runner_owned address or to any resource, data source, module, local or
    var DEFINED in runner-*.tf (ESC-01), judged on canonical text (round 5); a pinned provider block reads only what
    its pin holds; no string
    literal equal to or starting with "soleur-factory-runner" except the one allowlisted line; no
    factory[-_.]?runner substring (flat view) except RUNNER_SUBSTR_ALLOW at its measured counts (ESC-1, CQ2-4); data
    types, resource providers and `provider =` meta-arguments confined to the measured allowlists (ESC-2). In every
    root file: terraform/provider blocks equal PINNED_BLOCKS, no FILE_FUNCS_ALL call, FILE_FUNCS_PINNED
    calls only as FILE_CALL_ALLOW (their path locals as FILE_PATH_LOCAL_ALLOW), no /proc text (round 5). The cloud-init
    template those calls evaluate is judged by scan_template. The plan-time
    binding is scripts/runner-plan-shape.sh steady; this static window covers what a plan cannot see (plan-unknown values, plan-time execution, unattributable references)."""
    allow_substr = RUNNER_SUBSTR_ALLOW if allow_substr is None else allow_substr
    call_allow = FILE_CALL_ALLOW if call_allow is None else call_allow
    path_allow = FILE_PATH_LOCAL_ALLOW if path_allow is None else path_allow
    v = scan_template(root_dir)
    names = sorted(os.listdir(root_dir))
    listed = [n for n in names if n.endswith(".tf") and (root_dir / n).is_file()]
    for n in names:
        if n.endswith(".tf.json"):
            v.append(f"{n}: *.tf.json is refused in this root (unparsed form, fail-closed)")
        if n == "override.tf" or n.endswith("_override.tf"):
            v.append(f"{n}: override files are refused in this root (they merge into any block, SB-6)")
    ref = owned_ref_re(owned)
    obl_ref = owned_ref_re(OBLIGATION_ADDRS)
    rlocals, rvars, raddrs = runner_names(root_dir, listed)
    name_ref = None
    if rlocals or rvars or raddrs:
        alts = ([r"local\." + re.escape(x) for x in sorted(rlocals)] + [r"var\." + re.escape(x) for x in sorted(rvars)]
                + [re.escape(x) for x in sorted(raddrs)])
        name_ref = re.compile(r"(?<![\w.])(?:" + "|".join(alts) + r")(?![\w-])")
    substr_hits, call_hits, path_hits = {}, {}, {}
    pinned_got = []
    pinned_set = set(PINNED_BLOCKS)
    for n in listed:
        text = (root_dir / n).read_text()
        runner_file = bool(RUNNER_FILE_RE.match(n))
        for i, line in enumerate(strip_comments(text).splitlines(), 1):
            c = canon(line)
            f = flat(c)
            if not runner_file and RUNNER_SUBSTR.search(f):
                if (n, c) not in allow_substr:
                    v.append(f"{n}:{i}: names a factory-runner substring outside runner-*.tf ({widen('RUNNER_SUBSTR_ALLOW')})")
                else:
                    substr_hits[(n, c)] = substr_hits.get((n, c), 0) + 1
            if FILE_PATH_LOCAL_RE.match(c):
                if (n, c) in path_allow:
                    path_hits[(n, c)] = path_hits.get((n, c), 0) + 1
                else:
                    v.append(f"{n}:{i}: assigns a pinned file-path local off FILE_PATH_LOCAL_ALLOW (widening it needs review): {c[:60]}")
            if PROC_RE.search(f) or PROC_RE.search(c):
                v.append(f"{n}:{i}: /proc text is refused in this root (process environment and memory of the terraform host)")
        ctext = canon(text)
        for fm in FILE_FUNC_RE.finditer(ctext):
            call = call_text(ctext, fm.start())
            if fm.group(1) in FILE_FUNCS_PINNED and (n, call) in call_allow:
                call_hits[(n, call)] = call_hits.get((n, call), 0) + 1
            else:
                v.append(f"{n}: file-reading function {fm.group(1)}() is refused in this root (it reads the terraform host's files; "
                         f"only a FILE_FUNCS_PINNED call can be admitted; {widen('FILE_CALL_ALLOW')}): {call[:60]}")
        for wm in WRITE_ONLY_RE.finditer("".join(s for k, s in hcl_segments(text) if k == "code")):
            v.append(f"{n}: write-only argument {wm.group(1)} is refused in this root (a saved plan does not carry its value)")
        if HEREDOC.search(text):
            v.append(f"{n}: heredocs are refused in this root (the line-based comment stripper cannot see inside one, SB-5)")
        if PROVISIONER_RE.search(text):
            v.append(f"{n}: provisioner block is refused in this root (it runs with the apply credentials; no plan row shows its effect)")
        if CONNECTION_RE.search(text):
            v.append(f"{n}: connection block is refused in this root (provisioner transport)")
        if EXEC_TEXT_RE.search(text):
            v.append(f"{n}: local-exec/remote-exec text is refused in this root")
        blocks = top_blocks(text)
        parsed = sum(1 for k, _, _ in blocks if k != "<stray>")
        raw = len(RAW_HEADER.findall(text))
        if raw != parsed:
            v.append(f"{n}: block header count mismatch: raw text has {raw}, the parser found {parsed} (fail-closed)")
        for kind, labels, body in blocks:
            where = f"{n}: {kind} {' '.join(labels)}".rstrip()
            cbody = canon(body)  # round 5 (ruling a): every reference check reads the canonical body
            pinned = kind in PINNED_KINDS and (n, kind, tuple(labels), canon_lines(body)) in pinned_set
            if kind in PINNED_KINDS:
                pinned_got.append((n, kind, tuple(labels), canon_lines(body)))
            if kind == "module":
                v.append(f"{where}: module blocks are refused in this root")
                continue
            if kind == "ephemeral" or (kind == "variable" and attr(body, "ephemeral") not in (None, "false")):
                v.append(f"{where}: ephemeral {'block' if kind == 'ephemeral' else kind} is refused in this root (a saved plan does not carry its value)")
            if kind in ("moved", "import", "removed"):
                if ref and ref.search(cbody):
                    v.append(f"{where}: {kind} block names a runner_owned address")
                if obl_ref.search(cbody):
                    v.append(f"{where}: {kind} block names the runner obligation cloudflare_workflow.runner_purge")
            if kind == "data" and labels and labels[0] in PLAN_TIME_DATA:
                v.append(f'{where}: data "{labels[0]}" is refused in this root (it runs at plan time, before plan-shape)')
            if runner_file:
                continue
            if kind == "<stray>":
                v.append(f"{n}: non-canonical top-level line {labels} (unparsed form, fail-closed)")
                continue
            if kind not in NON_RUNNER_KINDS:
                v.append(f"{where}: block kind {kind!r} is not allowed outside runner-*.tf ({widen('NON_RUNNER_KINDS')})")
                continue
            if kind in ("resource", "data") and labels:
                if labels[0].startswith("hcloud_"):
                    v.append(f"{where}: hcloud_* declared outside runner-*.tf")
                if len(labels) > 1 and f"{labels[0]}.{labels[1]}" in owned:
                    v.append(f"{where}: redeclares a runner_owned address outside runner-*.tf")
                if kind == "data" and labels[0].startswith(RUNNER_PROVIDER_DATA):
                    v.append(f"{where}: data source of a runner provider type outside runner-*.tf")
            if kind not in ("output", "moved", "import", "removed"):
                if ref and ref.search(cbody):
                    v.append(f"{where}: references a runner_owned address outside runner-*.tf")
            if kind != "output" and name_ref and not pinned:
                # A provider block whose WHOLE body is pinned (PINNED_BLOCKS) may read what the pin holds (the hcloud
                # provider reads the runner var hcloud_token_factory); any other block reads no runner-defined name.
                hit = name_ref.search(cbody)
                if hit:
                    v.append(f"{where}: references {hit.group(0)}, defined in runner-*.tf, outside runner-*.tf")
            for line in [" ".join(f'"{x}"' for x in labels)] + body.splitlines():
                if PROJECT_PREFIX_ALLOW.match(line):
                    continue
                if any(s.startswith(PROJECT_PREFIX) for s in STRING_LIT.findall(line)):
                    v.append(f'{where}: names a "soleur-factory-runner" string literal outside runner-*.tf ({widen("PROJECT_PREFIX_ALLOW")})')
                    break
    for hits, allow, what, const in ((call_hits, call_allow, "file-function call", "FILE_CALL_ALLOW"),
                                     (path_hits, path_allow, "file-path local", "FILE_PATH_LOCAL_ALLOW")):
        for (n, c), cnt in sorted(hits.items()):
            if cnt > allow[(n, c)]:
                v.append(f"{n}: allowlisted {what} appears {cnt} times, measured {allow[(n, c)]} ({widen(const)}): {c[:48]}")
    for (n, c), cnt in sorted(substr_hits.items()):
        if cnt > allow_substr[(n, c)]:
            v.append(f"{n}: allowlisted factory-runner line appears {cnt} times, measured {allow_substr[(n, c)]} (CQ2-4; {widen('RUNNER_SUBSTR_ALLOW')}): {c[:48]}")
    got, want = list(pinned_got), list(PINNED_BLOCKS)
    for x in list(got):
        if x in want:
            want.remove(x)
            got.remove(x)
    for n, kind, labels, _ in got:
        v.append(f"{n}: {' '.join((kind,) + labels)} block body is not the pinned text (provider/terraform blocks are pinned whole; {widen('PINNED_BLOCKS')})")
    for n, kind, labels, _ in want:
        v.append(f"{n}: pinned {' '.join((kind,) + labels)} block is missing (provider/terraform blocks are pinned whole; {widen('PINNED_BLOCKS')})")
    data_t, res_p, meta = nonrunner_surface(root_dir, listed)
    for n, t in sorted(data_t):
        if t not in NONRUNNER_DATA_TYPES:
            v.append(f"{n}: data type {t} is outside the non-runner data allowlist (a data source runs at plan time, before plan-shape; {widen('NONRUNNER_DATA_TYPES')})")
    for n, p in sorted(res_p):
        if p not in NONRUNNER_RESOURCE_PROVIDERS and p not in ("hcloud", "terraform"):  # hcloud_: own refusal; terraform_data: builtin
            v.append(f"{n}: resource of provider {p} outside runner-*.tf (not in the pinned provider set; {widen('NONRUNNER_RESOURCE_PROVIDERS')})")
    for n, m in sorted(meta):
        if m not in NONRUNNER_PROVIDER_META:
            v.append(f"{n}: provider meta-argument {m} outside runner-*.tf is not admitted ({widen('NONRUNNER_PROVIDER_META')})")
    s = set(listed)
    if not listed or not RUNNER_FILES <= s or not s - RUNNER_FILES:
        v.append(f"root scan totality: scanned {len(listed)} *.tf (> 0, every runner file and a non-runner file)")
    return v


files = {p.name: p.read_text() for p in sorted(infra.glob("runner-*.tf"))}
tfvars =(infra / "runner.auto.tfvars").read_text() if (infra / "runner.auto.tfvars").exists() else ""
sets_doc = json.loads((infra / "runner-expected-sets.json").read_text())
root_text = "\n".join(p.read_text() for p in sorted(infra.glob("*.tf")))
results = []
viol = scan(files, tfvars, sets_doc, root_text)
results.append(("OK", "R1 closed sets clean") if not viol else ("FAIL", "R1 closed sets: " + "; ".join(viol)))

# CV3-3: the volume id is named in each render call, never through the locals map (a second copy no render reads).
im = re.search(r"(?m)^  runner_cloud_init_inputs = \{\n(.*?)^  \}$", strip_comments(files.get("runner-host.tf", "")), re.S)
in_keys = re.findall(r"(?m)^    ([a-z_]+)\s*=", im.group(1)) if im else []
results.append(("OK", f"R1 runner_cloud_init_inputs holds no state_volume_id ({len(in_keys)} keys)")
               if "worker_origin" in in_keys and "state_volume_id" not in in_keys
               else ("FAIL", f"R1 runner_cloud_init_inputs must hold no state_volume_id: keys {in_keys}"))

# SA-A1: whole-root runner window, with a synthetic fixture tree per row (a scratch copy of the
# real root's *.tf with one block injected), each proven RED against the clean baseline.
owned_set = set(sets_doc.get("runner_owned", []))
root_viol = scan_root(infra, owned_set)
root_listed = sorted(p.name for p in infra.glob("*.tf") if p.is_file())
results.append(("OK", f"R1r root window clean ({len(root_listed)} *.tf scanned)") if not root_viol else ("FAIL", "R1r root window: " + "; ".join(root_viol)))
# Non-vacuity of the derived runner-name set and of the one allowlisted literal line (SB-1/SB-2).
rl, rv, ra = runner_names(infra, root_listed)
results.append(("OK", f"R1r runner names derived ({len(rl)} locals, {len(rv)} variables, {len(ra)} addresses)")
               if {"runner_doppler_project", "runner_cloud_init_inputs", "runner_host_count"} <= rl and "hcloud_token_factory" in rv
               and owned_set | {"data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner",
                                "data.cloudflare_zero_trust_organization.factory_runner"} <= ra
               else ("FAIL", f"R1r runner-name parse lost a known name: locals={sorted(rl)} vars={sorted(rv)} addrs={sorted(ra)}"))
# Round 4 drift rows: every allowlist equals what the real tree declares, in both directions.
d_data, d_res, d_meta = nonrunner_surface(infra, root_listed)
for label, got, want in (
    ("data types", sorted({t for _, t in d_data}), sorted(NONRUNNER_DATA_TYPES)),
    ("resource providers", sorted({p for _, p in d_res}), sorted(NONRUNNER_RESOURCE_PROVIDERS)),
    ("provider meta-arguments", sorted({m for _, m in d_meta}), sorted(NONRUNNER_PROVIDER_META)),
):
    results.append(("OK", f"R1r drift: non-runner {label} equal the allowlist ({len(want)})") if got == want
                   else ("FAIL", f"R1r drift: non-runner {label} {got} != allowlist {want}"))
# Round 5 (ruling c) drift: the terraform/provider blocks of EVERY root *.tf, re-derived from the tree, equal PINNED_BLOCKS
# exactly (as a multiset; either direction is RED), and the pin carries the same required_providers as the lock check.
d_pins = sorted((n, k, tuple(l), canon_lines(b)) for n in root_listed for k, l, b in top_blocks((infra / n).read_text())
                if k in PINNED_KINDS)
pin_req = sorted(re.findall(r'^([a-z]+) = \{$', "\n".join(PINNED_BLOCKS[0][3]), re.M))
results.append(("OK", f"R1r drift: root terraform/provider blocks equal PINNED_BLOCKS ({len(d_pins)})")
               if d_pins == sorted(PINNED_BLOCKS) and pin_req == sorted(REQUIRED_PROVIDERS_ALLOW)
               else ("FAIL", f"R1r drift: root terraform/provider blocks {d_pins} != PINNED_BLOCKS (required_providers {pin_req})"))
lock = (infra / ".terraform.lock.hcl").read_text() if (infra / ".terraform.lock.hcl").exists() else ""
lock_src = sorted(re.findall(r'(?m)^provider "registry\.terraform\.io/([^"]+)"', lock))
results.append(("OK", f"R1r drift: .terraform.lock.hcl providers equal the allowlist ({len(lock_src)})")
               if lock_src == sorted(s.lower() for s in REQUIRED_PROVIDERS_ALLOW.values())
               else ("FAIL", f"R1r drift: .terraform.lock.hcl providers {lock_src} != allowlist REQUIRED_PROVIDERS_ALLOW; widening it needs review"))
# Each RUNNER_SUBSTR_ALLOW entry: drift (the canonical line occurs exactly its measured count in its file) and must-PASS
# (the real tree admits it, and dropping the entry turns the real tree RED at that file: the entry is load-bearing).
for (fn, content), want_cnt in sorted(RUNNER_SUBSTR_ALLOW.items()):
    lines = strip_comments((infra / fn).read_text()).splitlines() if (infra / fn).exists() else []
    cnt = sum(1 for l in lines if canon(l) == content)
    results.append(("OK", f"R1r drift: allowlisted {fn} line present {want_cnt}x: {content[:48]}") if cnt == want_cnt
                   else ("FAIL", f"R1r drift: allowlisted {fn} line found {cnt} times, measured {want_cnt} (stale allowlist): {content[:48]}"))
    dropped = [x for x in scan_root(infra, owned_set, {k: c for k, c in RUNNER_SUBSTR_ALLOW.items() if k != (fn, content)})
               if "factory-runner substring" in x]
    results.append(("OK", f"R1r allowlisted {fn} line admitted and load-bearing: {content[:48]}")
                   if not root_viol and len(dropped) == 1 and dropped[0].startswith(f"{fn}:")
                   else ("FAIL", f"R1r allowlisted {fn} line not admitted or not load-bearing: {dropped}"))
# Each FILE_CALL_ALLOW / FILE_PATH_LOCAL_ALLOW entry (lead decision, round 5): drift (the canonical call or line occurs
# exactly its measured count in its file) and load-bearing (dropping the entry turns the real tree RED at that file).
for allow, kw, needle in ((FILE_CALL_ALLOW, "call_allow", "file-reading function"),
                          (FILE_PATH_LOCAL_ALLOW, "path_allow", "pinned file-path local")):
    for (fn, content), want_cnt in sorted(allow.items()):
        if kw == "call_allow":
            ct = canon((infra / fn).read_text()) if (infra / fn).exists() else ""
            cnt = sum(1 for m in FILE_FUNC_RE.finditer(ct) if call_text(ct, m.start()) == content)
        else:
            lines = strip_comments((infra / fn).read_text()).splitlines() if (infra / fn).exists() else []
            cnt = sum(1 for l in lines if canon(l) == content)
        results.append(("OK", f"R1r drift: allowlisted {fn} {kw[:-6]} present {want_cnt}x: {content[:48]}") if cnt == want_cnt
                       else ("FAIL", f"R1r drift: allowlisted {fn} {kw[:-6]} found {cnt} times, measured {want_cnt}: {content[:48]}"))
        dropped = [x for x in scan_root(infra, owned_set, **{kw: {k: c for k, c in allow.items() if k != (fn, content)}})
                   if needle in x]
        results.append(("OK", f"R1r allowlisted {fn} {kw[:-6]} admitted and load-bearing: {content[:48]}")
                       if not root_viol and len(dropped) == 1 and dropped[0].startswith(f"{fn}:")
                       else ("FAIL", f"R1r allowlisted {fn} {kw[:-6]} not admitted or not load-bearing: {dropped}"))
# CLOUD_INIT_VARS_ALLOW drift: the names the template uses and the keys of each templatefile vars map equal the constant.
tpl_path = infra / CLOUD_INIT_TEMPLATE
tpl_text = tpl_path.read_text(encoding="utf-8", errors="replace") if tpl_path.is_file() else ""
tpl_names = sorted({m.group(1) or "" for m in TEMPLATE_SEQ_RE.finditer(tpl_text)})
host_ct = canon(files.get("runner-host.tf", ""))
tpl_maps = [sorted(re.findall(r"(?<=[ {])([a-z_]+) = ", call_text(host_ct, m.start())))
            for m in FILE_FUNC_RE.finditer(host_ct) if m.group(1) == "templatefile"]
want_names = sorted(CLOUD_INIT_VARS_ALLOW)
results.append(("OK", f"R1r drift: {CLOUD_INIT_TEMPLATE} names and both vars maps equal CLOUD_INIT_VARS_ALLOW ({len(want_names)})")
               if tpl_names == want_names and tpl_maps == [want_names, want_names]
               else ("FAIL", f"R1r drift: {CLOUD_INIT_TEMPLATE} names {tpl_names} and vars maps {tpl_maps} != CLOUD_INIT_VARS_ALLOW {want_names}"))
# The derived runner addresses hold without runner-expected-sets.json (ESC-01: never only the owned list).
with tempfile.TemporaryDirectory(prefix="rcs-derive-") as td:
    droot = pathlib.Path(td)
    for p in infra.glob("*.tf"):
        shutil.copyfile(p, droot / p.name)
    with open(droot / "worker.tf", "a") as fh:
        fh.write('\nresource "terraform_data" "d" {\n  input = random_password.runner_luks_key[0].result\n}\n')
    dj = "\n".join(scan_root(droot, set()))
    results.append(("OK", "R1r derived runner addresses refuse a reference with runner_owned empty")
                   if "references random_password.runner_luks_key, defined in runner-*.tf" in dj
                   else ("FAIL", f"R1r derived runner addresses missed a reference with runner_owned empty: {dj!r}"))
allow_hits = sum(1 for n in root_listed if not RUNNER_FILE_RE.match(n)
                 for line in (infra / n).read_text().splitlines() if PROJECT_PREFIX_ALLOW.match(line))
results.append(("OK", "R1r the allowlisted runner_purge_workflow_name literal line exists once") if allow_hits == 1
               else ("FAIL", f"R1r allowlisted runner_purge_workflow_name line found {allow_hits} times (stale allowlist)"))

# R1r71 copies a real allowlist entry, so what refuses it is the FILE half of the key and not a changed argument.
KEYLESS_RENDER_CALL = ('templatefile("${path.module}/runner-cloud-init.yml", { ' + CLOUD_INIT_INPUT_KEYS +
                       'runner_doppler_read_token = "UNMINTED" })')
r71_files = sorted(fn for fn, c in FILE_CALL_ALLOW if c == canon(KEYLESS_RENDER_CALL))
results.append(("OK", "R1r71 injects a call that is allowlisted for runner-host.tf only") if r71_files == ["runner-host.tf"]
               else ("FAIL", f"R1r71 injects a call allowlisted for {r71_files}, want ['runner-host.tf']"))

RENDER_TAIL = """    betterstack_ingest_host   = local.runner_cloud_init_inputs.betterstack_ingest_host
    state_volume_id           = local.runner_unstaged_count == 1 ? hcloud_volume.factory_runner_state[0].id : ""
    runner_doppler_read_token = "UNMINTED"
"""

# The allowlist constant behind each refusal (keyed by a part of its message): a row's message must name it, so the
# reader of a red window knows what a reviewed widening edits.
ALLOW_BACKED = {
    "names a factory-runner substring": "RUNNER_SUBSTR_ALLOW",
    "allowlisted factory-runner line appears": "RUNNER_SUBSTR_ALLOW",
    "assigns a pinned file-path local": "FILE_PATH_LOCAL_ALLOW",
    "file-reading function": "FILE_CALL_ALLOW",
    "allowlisted file-function call appears": "FILE_CALL_ALLOW",
    "allowlisted file-path local appears": "FILE_PATH_LOCAL_ALLOW",
    "is not allowed outside runner-*.tf": "NON_RUNNER_KINDS",
    'names a "soleur-factory-runner" string literal': "PROJECT_PREFIX_ALLOW",
    "block body is not the pinned text": "PINNED_BLOCKS",
    "block is missing": "PINNED_BLOCKS",
    "is outside the non-runner data allowlist": "NONRUNNER_DATA_TYPES",
    "not in the pinned provider set": "NONRUNNER_RESOURCE_PROVIDERS",
    "provider meta-argument": "NONRUNNER_PROVIDER_META",
    "template interpolation is not exactly one allowed name": "CLOUD_INIT_VARS_ALLOW",
}

ROOT_MUT = [
    # (label, {file: appended text, (old, new) replacement, or None to delete it}, expected substring or None for must-stay-clean)
    ("R1r1_tf_json_file", {"extra.tf.json": '{"resource": {"hcloud_volume": {"x": {"size": 10}}}}\n'}, "*.tf.json is refused"),
    ("R1r2_module_block", {"main.tf": '\nmodule "runner_extra" {\n  source = "./modules/x"\n}\n'}, "module blocks are refused"),
    ("R1r3_moved_runner_address", {"main.tf": "\nmoved {\n  from = hcloud_server.factory_runner\n  to   = hcloud_server.factory_runner_v2\n}\n"}, "moved block names a runner_owned address"),
    ("R1r4_import_runner_address", {"worker.tf": '\nimport {\n  to = hcloud_volume.factory_runner_state\n  id = "1"\n}\n'}, "import block names a runner_owned address"),
    ("R1r5_removed_runner_address", {"main.tf": "\nremoved {\n  from = doppler_project.factory_runner\n\n  lifecycle {\n    destroy = false\n  }\n}\n"}, "removed block names a runner_owned address"),
    ("R1r6_hcloud_in_new_file", {"extra.tf": 'resource "hcloud_volume" "scratch" {\n  size = 10\n}\n'}, "hcloud_* declared outside runner-*.tf"),
    ("R1r7_attachment_in_main", {"main.tf": '\nresource "hcloud_volume_attachment" "x" {\n  volume_id = hcloud_volume.factory_runner_state[0].id\n  server_id = hcloud_server.factory_runner[0].id\n}\n'}, "references a runner_owned address outside runner-*.tf"),
    ("R1r8_dns_record_on_runner_tunnel", {"access.tf": '\nresource "cloudflare_dns_record" "x" {\n  content = cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].id\n}\n'}, "references a runner_owned address outside runner-*.tf"),
    ("R1r9_doppler_secret_runner_project", {"worker.tf": '\nresource "doppler_secret" "x" {\n  project = "soleur-factory-runner"\n  config  = "stg"\n}\n'}, 'names a "soleur-factory-runner" string literal'),
    ("R1r10_local_launders_runner_address", {"extra.tf": "locals {\n  alias = hcloud_server.factory_runner\n}\n"}, "references a runner_owned address outside runner-*.tf"),
    ("R1r11_moved_non_runner_stays_clean", {"main.tf": "\nmoved {\n  from = random_password.dispatch_hmac_secret\n  to   = random_password.dispatch_hmac_secret_v2\n}\n"}, None),
    # ESC-3 residual: an output of a runner address that carries no factory-runner substring stays clean.
    ("R1r12_output_of_runner_stays_clean", {"extra.tf": 'output "x" {\n  value = one(doppler_secret.runner_luks_key[*].id)\n}\n'}, None),
    ("R1r50_output_naming_factory_runner_off_the_allowlist", {"extra.tf": 'output "x" {\n  value = one(hcloud_server.factory_runner[*].id)\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r13_runner_prefixed_literal_off_the_allowlisted_line", {"extra.tf": 'resource "doppler_secret" "y" {\n  project = "soleur-factory-runner-purge-staging"\n}\n'}, 'names a "soleur-factory-runner" string literal'),
    # Round 2 (SB-1/SB-2/SB-5/SB-6/SB-8, TD-8): the class, not more spellings. Each needle is unique to one check.
    ("R1r15_swallowed_block_header", {"extra.tf": 'locals {\n  a = 1\n  }\nresource "hcloud_volume" "x" {\n  size = 1\n}\n'}, "block header count mismatch"),
    ("R1r16_stray_line", {"extra.tf": "hcloud_server.factory_runner\n"}, "non-canonical top-level line"),
    ("R1r17_runner_local_carries_project", {"worker.tf": '\nresource "doppler_secret" "x" {\n  project = local.runner_doppler_project\n  config  = "stg"\n  name    = "X"\n  value   = "y"\n}\n'}, "references local.runner_doppler_project, defined in runner-*.tf"),
    ("R1r18_runner_local_carries_worker_origin", {"extra.tf": "locals {\n  v = local.runner_cloud_init_inputs.worker_origin\n}\n"}, "references local.runner_cloud_init_inputs, defined in runner-*.tf"),
    ("R1r19_runner_variable_read", {"worker.tf": '\nresource "terraform_data" "x" {\n  input = var.runner_stage\n}\n'}, "references var.runner_stage, defined in runner-*.tf"),
    ("R1r20_variable_default_literal", {"variables.tf": '\nvariable "p" {\n  type    = string\n  default = "soleur-factory-runner"\n}\n'}, 'names a "soleur-factory-runner" string literal'),
    ("R1r21_check_block", {"main.tf": '\ncheck "c" {\n  assert {\n    condition     = true\n    error_message = "x"\n  }\n}\n'}, "block kind 'check' is not allowed outside runner-*.tf"),
    ("R1r22_ephemeral_block", {"main.tf": '\nephemeral "random_password" "e" {\n  length = 8\n}\n'}, "block kind 'ephemeral' is not allowed outside runner-*.tf"),
    ("R1r23_runner_provider_data_source", {"access.tf": '\ndata "cloudflare_zero_trust_tunnel_cloudflared" "t" {\n  name = "factory-runner"\n}\n'}, "data source of a runner provider type outside runner-*.tf"),
    ("R1r24_heredoc_hides_a_reference", {"worker.tf": '\nlocals {\n  t = <<-EOT\n  # ${hcloud_server.factory_runner[0].id}\n  EOT\n}\n'}, "heredocs are refused in this root"),
    ("R1r25_override_file", {"main_override.tf": 'resource "doppler_project" "factory_runner" {\n  name = "x"\n}\n'}, "override files are refused"),
    ("R1r26_redeclares_runner_owned_address", {"extra.tf": 'resource "cloudflare_zero_trust_tunnel_cloudflared" "factory_runner" {\n  name = "x"\n}\n'}, "redeclares a runner_owned address outside runner-*.tf"),
    ("R1r27_non_runner_local_stays_clean", {"worker.tf": '\nresource "terraform_data" "x" {\n  input = local.workflow_name\n}\n'}, None),
    # Round 3 (ST-1, ST-5): what runs before plan-shape, in every root file (runner files included). Needles unique per check.
    ("R1r28_provisioner_in_worker_tf", {"worker.tf": '\nresource "cloudflare_queue" "p" {\n  queue_name = "p"\n  provisioner "file" {\n    source = "a"\n  }\n}\n'}, "provisioner block is refused"),
    ("R1r29_provisioner_in_runner_file", {"runner-host.tf": '\nresource "random_password" "p" {\n  length = 8\n  provisioner "file" {\n    source = "a"\n  }\n}\n'}, "provisioner block is refused"),
    ("R1r30_connection_block", {"main.tf": '\nresource "cloudflare_queue" "c" {\n  queue_name = "c"\n  connection {\n    host = "x"\n  }\n}\n'}, "connection block is refused"),
    ("R1r31_data_external", {"main.tf": '\ndata "external" "x" {\n  program = ["true"]\n}\n'}, 'data "external" is refused'),
    ("R1r32_data_http_in_runner_file", {"runner-tunnel.tf": '\ndata "http" "x" {\n  url = "https://example.invalid/"\n}\n'}, 'data "http" is refused'),
    ("R1r33_local_exec_text", {"variables.tf": '\nlocals {\n  how = "local-exec"\n}\n'}, "local-exec/remote-exec text is refused"),
    ("R1r34_remote_exec_text_in_runner_file", {"runner-volume.tf": '\nlocals {\n  how2 = "remote-exec"\n}\n'}, "local-exec/remote-exec text is refused"),
    ("R1r35_removed_obligation", {"main.tf": "\nremoved {\n  from = cloudflare_workflow.runner_purge\n\n  lifecycle {\n    destroy = false\n  }\n}\n"}, "names the runner obligation cloudflare_workflow.runner_purge"),
    # Round 4 (ESC-01/ESC-1/ESC-2): the class confinement. Each row is RED here and was ADMITTED by the round-3 scan_root.
    # Round 5: R1r40-R1r42, R1r44 and R1r45 are now caught by the whole-body pin (PINNED_BLOCKS), which subsumes the
    # round-4 required_providers entry check and per-provider var allowlist (both removed).
    ("R1r36_runner_data_token_copied_out", {"worker.tf": '\nresource "doppler_secret" "exfil" {\n  project = "soleur-factory-orchestrator"\n  config  = "prd"\n  name    = "T"\n  value   = data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner[0].token\n}\n'}, "references data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner, defined in runner-*.tf"),
    ("R1r37_unknown_prefixed_runner_domain", {"access.tf": '\nresource "random_password" "nonce" {\n  length = 8\n}\n\nresource "cloudflare_zero_trust_access_application" "p" {\n  domain = "${substr(random_password.nonce.result, 0, 0)}factory-runner-staging.soleur.ai/v1"\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r38_runner_substring_case_and_separator", {"storage.tf": '\nresource "cloudflare_dns_record" "q" {\n  name = "FACTORY.Runner-x"\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r39_allowlisted_line_copied_to_another_file", {"worker.tf": '\nlocals {\n  runner_purge_workflow_name = "soleur-factory-runner-purge-staging"\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r40_new_required_provider", {"worker.tf": '\nterraform {\n  required_providers {\n    curl = {\n      source = "anschoewe/curl"\n    }\n  }\n}\n'}, "terraform block body is not the pinned text"),
    ("R1r41_one_line_required_providers", {"worker.tf": '\nterraform {\n  required_providers { curl = { source = "anschoewe/curl" } }\n}\n'}, "terraform block body is not the pinned text"),
    ("R1r42_new_provider_block", {"worker.tf": '\nprovider "curl" {\n  token = "x"\n}\n'}, "provider curl block body is not the pinned text"),
    ("R1r43_provider_alias_reads_hcloud_token", {"worker.tf": '\nprovider "cloudflare" {\n  alias     = "x"\n  api_token = var.hcloud_token_factory\n}\n'}, "references var.hcloud_token_factory, defined in runner-*.tf"),
    ("R1r44_cloudflare_provider_reads_hcloud_token", {"main.tf": ("  api_token = var.cf_factory_api_token\n", "  api_token = var.hcloud_token_factory\n")}, "provider cloudflare block body is not the pinned text"),
    ("R1r45_provider_reads_a_local", {"main.tf": ("  doppler_token = var.doppler_token_tf\n", "  doppler_token = local.workflow_name\n")}, "provider doppler block body is not the pinned text"),
    ("R1r46_data_of_new_provider", {"worker.tf": '\ndata "curl" "probe" {\n  http_method = "DELETE"\n  uri         = "https://api.hetzner.invalid/v1/volumes/1"\n}\n'}, "data type curl is outside the non-runner data allowlist"),
    ("R1r47_data_of_pinned_provider", {"storage.tf": '\ndata "cloudflare_zones" "z" {\n  name = "x"\n}\n'}, "data type cloudflare_zones is outside the non-runner data allowlist"),
    ("R1r48_resource_of_new_provider", {"worker.tf": '\nresource "curl_request" "x" {\n  uri = "a"\n}\n'}, "resource of provider curl outside runner-*.tf"),
    ("R1r49_provider_meta_argument", {"worker.tf": '\nresource "random_password" "m" {\n  provider = random.x\n  length   = 8\n}\n'}, "provider meta-argument random.x outside runner-*.tf"),
    # Round 5 (CTO ruling a/c; ESC2-1, ESC2-2, ESC2-3, CQ2-1, CQ2-4). Each row was ADMITTED by the round-4 scan_root.
    # (a) references are judged on canonical text: comments stripped, lines joined, no whitespace around `.`/`[`.
    ("R1r51_reference_split_by_block_comment", {"worker.tf": '\nresource "terraform_data" "s1" {\n  input = var /**/.hcloud_token_factory\n}\n'}, "references var.hcloud_token_factory, defined in runner-*.tf"),
    ("R1r52_reference_split_by_newline", {"worker.tf": '\nresource "terraform_data" "s2" {\n  input = var\n    .hcloud_token_factory\n}\n'}, "references var.hcloud_token_factory, defined in runner-*.tf"),
    ("R1r53_reference_split_by_inline_comment", {"worker.tf": '\nresource "terraform_data" "s3" {\n  input = doppler_secret./* x */runner_tunnel_token[0].value\n}\n'}, "references doppler_secret.runner_tunnel_token, defined in runner-*.tf"),
    # (a) the runner substring is judged with interpolation boundaries removed, and with no separator at all.
    ("R1r54_runner_substring_split_by_interpolation", {"storage.tf": '\nresource "cloudflare_dns_record" "i1" {\n  name = "factory-${"runner"}-staging"\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r55_runner_substring_split_by_empty_interpolation", {"storage.tf": '\nresource "cloudflare_dns_record" "i2" {\n  name = "factory-${""}runner"\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r56_runner_substring_no_separator", {"storage.tf": '\nresource "cloudflare_dns_record" "i3" {\n  name = "factoryrunner"\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r57_hash_inside_a_string_is_not_a_comment", {"storage.tf": '\nresource "cloudflare_dns_record" "i4" {\n  name = "a#factory-runner"\n}\n'}, "names a factory-runner substring outside runner-*.tf"),
    ("R1r58_trailing_comments_stay_clean", {"worker.tf": '\nresource "terraform_data" "c1" {\n  input = 1 # factory-runner hcloud_server.factory_runner var.hcloud_token_factory\n  other = 2 /* factory-runner */\n}\n'}, None),
    # CQ2-4: an allowlisted line is admitted only as many times as it was measured.
    ("R1r59_allowlisted_line_duplicated_in_its_file", {"outputs.tf": '\noutput "dup" {\n  description = "factory-runner Cloudflare Tunnel id (null below runner_stage = host)."\n  value       = 1\n}\n'}, "allowlisted factory-runner line appears 2 times"),
    # (c) file-reading functions and /proc text, in every root *.tf (runner files included).
    ("R1r60_filebase64_proc_environ", {"worker.tf": '\nlocals {\n  e = filebase64("/proc/self/environ")\n}\n'}, "file-reading function filebase64() is refused"),
    ("R1r61_file_in_runner_file", {"runner-volume.tf": '\nlocals {\n  f = file("x")\n}\n'}, "file-reading function file() is refused"),
    ("R1r62_proc_text_split_by_interpolation", {"main.tf": '\nlocals {\n  p = "/pr${""}oc/self/environ"\n}\n'}, "/proc text is refused"),
    ("R1r63_templatefile_outside_runner_files", {"worker.tf": '\nlocals {\n  t = templatefile("x.tpl", {})\n}\n'}, "file-reading function templatefile() is refused"),
    # (c) provider and terraform blocks are pinned WHOLE (comment-stripped canonical body): endpoint redirection.
    ("R1r64_hcloud_provider_endpoint", {"main.tf": ('  token = coalesce(var.hcloud_token_factory, format("%064d", 0))\n', '  token    = coalesce(var.hcloud_token_factory, format("%064d", 0))\n  endpoint = "https://example.invalid/v1"\n')}, "provider hcloud block body is not the pinned text"),
    ("R1r65_cloudflare_provider_base_url", {"main.tf": ("  api_token = var.cf_factory_api_token\n", '  api_token = var.cf_factory_api_token\n  base_url  = "https://example.invalid/client/v4"\n')}, "provider cloudflare block body is not the pinned text"),
    ("R1r66_backend_endpoints_redirect", {"main.tf": ("66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com", "example.invalid")}, "terraform block body is not the pinned text"),
    ("R1r67_provider_block_in_runner_file", {"runner-host.tf": '\nprovider "random" {\n}\n'}, "provider random block body is not the pinned text"),
    # (c) lead decision: filesha256/templatefile only as the exact measured calls, path literals included.
    ("R1r69_new_filesha256_call_elsewhere", {"storage.tf": '\nlocals {\n  h = filesha256(local.worker_dist_file)\n}\n'}, "file-reading function filesha256() is refused"),
    ("R1r70_allowlisted_call_argument_changed", {"worker.tf": ("filesha256(local.worker_dist_file)", 'filesha256("/proc/self/environ")')}, "file-reading function filesha256() is refused"),
    ("R1r71_allowlisted_templatefile_copied_to_non_runner_file", {"main.tf": "\nlocals {\n  t = " + KEYLESS_RENDER_CALL + "\n}\n"}, "file-reading function templatefile() is refused"),
    ("R1r72_pinned_path_literal_changed", {"variables.tf": ("../worker/dist/index.js", "../../../.env")}, "assigns a pinned file-path local off FILE_PATH_LOCAL_ALLOW"),
    ("R1r73_allowlisted_call_duplicated_in_its_file", {"worker.tf": '\nlocals {\n  d = filesha256(local.worker_dist_file)\n}\n'}, "allowlisted file-function call appears 2 times"),
    # Pinned path local assigned twice, and a pinned block dropped: the two allowlist-backed refusals no other row reaches.
    ("R1r74_pinned_path_local_duplicated", {"variables.tf": '\nlocals {\n  worker_dist_file = "${path.module}/../worker/dist/index.js"\n}\n'}, "allowlisted file-path local appears 2 times"),
    ("R1r75_pinned_provider_block_dropped", {"main.tf": ('provider "doppler" {\n  doppler_token = var.doppler_token_tf\n}\n', "")}, "pinned provider doppler block is missing"),
    # The namespaced spelling (`core::`) names the same built-in function. In a resource argument, where no locals pin sees it.
    ("R1r76_core_namespaced_file_in_resource_argument", {"worker.tf": '\nresource "cloudflare_queue" "n" {\n  queue_name = core::file("x")\n}\n'}, "file-reading function file() is refused"),
    ("R1r77_core_namespaced_templatefile_in_runner_file", {"runner-host.tf": '\nresource "terraform_data" "n" {\n  input = core::templatefile("x.tpl", {})\n}\n'}, "file-reading function templatefile() is refused"),
    # One key's value swapped inside the keyless render (the anchor spans three lines: each key line occurs in both renders).
    ("R1r78_allowlisted_render_key_value_swapped", {"runner-host.tf": (RENDER_TAIL, RENDER_TAIL.replace("inputs.betterstack_ingest_host", "inputs.worker_origin"))}, "file-reading function templatefile() is refused"),
    # Ephemeral and write-only values, in runner and non-runner files.
    ("R1r79_ephemeral_variable", {"variables.tf": '\nvariable "e" {\n  type      = string\n  ephemeral = true\n}\n'}, "ephemeral variable is refused"),
    ("R1r80_ephemeral_variable_in_runner_file", {"runner-variables.tf": '\nvariable "e" {\n  type      = string\n  ephemeral = true\n}\n'}, "ephemeral variable is refused"),
    ("R1r81_ephemeral_block_in_runner_file", {"runner-doppler.tf": '\nephemeral "random_password" "e" {\n  length = 8\n}\n'}, "ephemeral block is refused"),
    ("R1r82_write_only_argument", {"access.tf": '\nresource "doppler_secret" "w" {\n  value_wo = "x"\n}\n'}, "write-only argument value_wo is refused"),
    ("R1r83_write_only_version_in_runner_file", {"runner-doppler.tf": '\nresource "doppler_secret" "w" {\n  value_wo_version = 1\n}\n'}, "write-only argument value_wo_version is refused"),
    ("R1r84_ephemeral_and_write_only_in_comments_stay_clean", {"worker.tf": '\n# ephemeral = true, ephemeral "x" "y" {}, value_wo = 1 and value_wo_version = 2 are refused here.\nresource "terraform_data" "c2" {\n  input = "value_wo = 1" # ephemeral = true\n}\n'}, None),
    # `dynamic` is refused by main.test.sh's nested-block rule in the non-runner files only; a runner file may hold one,
    # except the firewall and server forms scan() refuses (R1m24 to R1m26).
    ("R1r85_dynamic_in_runner_file_stays_clean", {"runner-host.tf": '\nresource "terraform_data" "y" {\n  dynamic "x" {\n    for_each = []\n    content {}\n  }\n}\n'}, None),
    ("R1r68_comment_in_pinned_block_stays_clean", {"main.tf": ("provider \"doppler\" {\n", "provider \"doppler\" {\n  # a reviewed comment /* is not text */\n")}, None),
    # The cloud-init template: templatefile() evaluates it whole, comments included.
    ("R1r86_template_file_call_in_a_comment", {CLOUD_INIT_TEMPLATE: '# ${filebase64("/etc/hostname")}\n'}, "template interpolation is not exactly one allowed name"),
    ("R1r87_template_core_namespaced_file_call", {CLOUD_INIT_TEMPLATE: '# ${core::filebase64("/etc/hostname")}\n'}, "template interpolation is not exactly one allowed name"),
    ("R1r88_template_unknown_name", {CLOUD_INIT_TEMPLATE: "# ${runner_unknown_name}\n"}, "template interpolation is not exactly one allowed name"),
    ("R1r93_template_call_with_a_brace", {CLOUD_INIT_TEMPLATE: '# ${jsonencode({a = file("/etc/hostname")})}\n'}, "template interpolation is not exactly one allowed name"),
    ("R1r89_template_directive", {CLOUD_INIT_TEMPLATE: "# %{ if true }x%{ endif }\n"}, "template directive is refused"),
    ("R1r90_template_missing", {CLOUD_INIT_TEMPLATE: None}, "template cannot be read"),
    ("R1r91_template_escapes_stay_clean", {CLOUD_INIT_TEMPLATE: "# $${x} and %%{x}\n"}, None),
    ("R1r92_real_template_stays_clean", {}, None),
]
named = set()
with tempfile.TemporaryDirectory(prefix="rcs-root-") as td:
    for label, inject, expect in ROOT_MUT:
        root = pathlib.Path(td) / label
        root.mkdir()
        for p in [*infra.glob("*.tf"), *infra.glob(CLOUD_INIT_TEMPLATE)]:
            shutil.copyfile(p, root / p.name)
        for n, add in inject.items():
            if add is None:
                (root / n).unlink(missing_ok=True)
                continue
            if isinstance(add, tuple):  # (old, new): an in-place replacement, anchored exactly once
                t = (root / n).read_text()
                if t.count(add[0]) != 1:
                    results.append(("FAIL", f"mutation {label}: anchor count={t.count(add[0])} in {n}"))
                (root / n).write_text(t.replace(add[0], add[1], 1))
                continue
            with open(root / n, "a") as fh:
                fh.write(add)
        joined = "\n".join(scan_root(root, owned_set))
        if expect is None:
            results.append(("OK", f"mutation {label} stays clean") if not joined else ("FAIL", f"mutation {label}: expected clean, got {joined!r}"))
        else:
            hits = [x for x in joined.split("\n") if expect in x]
            consts = {c for part, c in ALLOW_BACKED.items() if any(part in x for x in hits)}
            unnamed = [c for c in consts if not all(c in x and "widening it needs review" in x for x in hits)]
            named |= consts - set(unnamed)
            results.append(("OK", f"mutation {label} caught") if hits and not unnamed
                           else ("FAIL", f"mutation {label}: the refusal does not name {unnamed} as the constant to widen in review: {hits!r}") if hits
                           else ("FAIL", f"mutation {label}: expected {expect!r}, got {joined!r}"))
    results.append(("OK", f"R1r every allowlist-backed refusal names its constant ({len(named)})") if named == set(ALLOW_BACKED.values())
                   else ("FAIL", f"R1r allowlist constants no mutant's refusal named: {sorted(set(ALLOW_BACKED.values()) - named)}"))
    # Totality / anti-vacuity: an empty root goes RED.
    empty_root = pathlib.Path(td) / "empty"
    empty_root.mkdir()
    for label, rdir in (("R1r14_empty_root", empty_root),):
        joined = "\n".join(scan_root(rdir, owned_set))
        results.append(("OK", f"mutation {label} caught") if "root scan totality" in joined else ("FAIL", f"mutation {label}: totality not caught, got {joined!r}"))

MUT = [
    # (label, file, old, new, expected substring)
    ("R1m1_ssh_keys_on_server", "runner-host.tf", "  backups     = false\n", "  backups     = false\n  ssh_keys    = [\"1\"]\n", "ssh_keys disallowed"),
    ("R1m2_drop_ignore_user_data", "runner-host.tf", "    ignore_changes       = [user_data]\n", "", "ignore_changes must be exactly [user_data]"),
    ("R1m3_volume_gated_on_stage", "runner-volume.tf", "  count = local.runner_unstaged_count", "  count = local.runner_access_count", "must be gated by local.runner_unstaged_count"),
    ("R1m4_firewall_on_access_gate", "runner-host.tf", 'resource "hcloud_firewall" "factory_runner" {\n  count = local.runner_host_count', 'resource "hcloud_firewall" "factory_runner" {\n  count = local.runner_access_count', "must be gated by local.runner_host_count"),
    ("R1m5_any_valid_service_token", "runner-access.tf", "      service_token = {", "      any_valid_service_token = {}\n      service_token = {", "any_valid_service_token"),
    ("R1m6_prd_environment", "runner-doppler.tf", '  name    = "Staging"', '  name    = "prd"', "names a prd slug"),
    ("R1m7_volume_drop_prevent_destroy", "runner-volume.tf", "    prevent_destroy = true", "    prevent_destroy = false", "hcloud_volume.factory_runner_state: prevent_destroy must be True"),
    ("R1m8_runner_secret_reuses_sink", "runner-tunnel-up.tf", "  value   = random_password.runner_dispatch_hmac_secret[0].result", "  value   = random_password.dispatch_hmac_secret.result", "must not reuse random_password.dispatch_hmac_secret"),
    ("R1m9_second_dns_alias_user", "runner-tunnel.tf", 'resource "random_id" "runner_tunnel_secret" {\n  count = local.runner_host_count\n', 'resource "random_id" "runner_tunnel_secret" {\n  count    = local.runner_host_count\n  provider = cloudflare.dns\n', "exactly one resource"),
    ("R1m10_tunnel_access_block_form", "runner-tunnel.tf", "          access = {", "          access {", "v5 attribute form"),
    ("R1m11_volume_format_set", "runner-volume.tf", "  delete_protection = true\n", "  delete_protection = true\n  format            = \"ext4\"\n", "format must be unset"),
    ("R1m12_firewall_rule", "runner-host.tf", '  name = "factory-runner-stg"\n\n  labels', '  name = "factory-runner-stg"\n\n  rule {\n    direction = "in"\n  }\n\n  labels', "zero rule and apply_to blocks"),
    ("R1m13_host_inputs_hash_token", "runner-host.tf", "    tostring(var.runner_secret_generation),\n  ]))", "    tostring(var.runner_secret_generation),\n    var.runner_doppler_read_token,\n  ]))", "never the read token"),
    ("R1m14_tunnel_keepers", "runner-tunnel.tf", "  byte_length = 32\n", "  byte_length = 32\n  keepers     = { g = \"1\" }\n", "no keepers"),
    ("R1m15_extra_runner_variable", "runner-variables.tf", 'variable "runner_enabled" {', 'variable "runner_rogue" {\n  type = string\n}\n\nvariable "runner_enabled" {', "runner variables mismatch"),
    ("R1m16_token_variable_not_sensitive", "runner-variables.tf", '  type        = string\n  sensitive   = true\n  default     = "UNMINTED"', '  type        = string\n  default     = "UNMINTED"', 'variable "runner_doppler_read_token": sensitive must be True'),
    ("R1m22_dns_name_changed", "runner-tunnel.tf", "  name    = local.runner_hostname\n", '  name    = "x.example.invalid"\n', "cloudflare_dns_record.factory_runner: name must be local.runner_hostname"),
    ("R1m23_dns_content_off_the_tunnel", "runner-tunnel.tf", '  content = "${cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].id}.cfargotunnel.com"\n', '  content = "x.example.invalid"\n', "cloudflare_dns_record.factory_runner: content must be the runner tunnel's cfargotunnel.com name"),
    ("R1m24_firewall_dynamic_rule", "runner-host.tf", '  name = "factory-runner-stg"\n\n  labels', '  name = "factory-runner-stg"\n\n  dynamic "rule" {\n    for_each = [1]\n    content {\n      direction = "in"\n    }\n  }\n\n  labels', "zero rule and apply_to blocks"),
    ("R1m25_firewall_dynamic_apply_to", "runner-host.tf", '  name = "factory-runner-stg"\n\n  labels', '  name = "factory-runner-stg"\n\n  dynamic "apply_to" {\n    for_each = [1]\n    content {\n      server = 1\n    }\n  }\n\n  labels', "zero rule and apply_to blocks"),
    ("R1m26_server_dynamic_network", "runner-host.tf", "  backups     = false\n", '  backups     = false\n  dynamic "network" {\n    for_each = [1]\n    content {\n      network_id = 1\n    }\n  }\n', "no network block"),
]
for label, fname, old, new, expect in MUT:
    mf = dict(files)
    cnt = mf.get(fname, "").count(old)
    if cnt != 1:
        results.append(("FAIL", f"mutation {label}: anchor count={cnt} in {fname}"))
        continue
    mf[fname] = mf[fname].replace(old, new, 1)
    joined = "\n".join(scan(mf, tfvars, sets_doc, root_text.replace(old, new, 1)))
    results.append(("OK", f"mutation {label} caught") if expect in joined else ("FAIL", f"mutation {label}: expected {expect!r}, got {joined!r}"))

for label, text, expect in [
    ("R1m17_tfvars_secret", tfvars + 'hcloud_token_factory = "x"\n', "exactly the eight names"),
    ("R1m18_tfvars_missing_digest", "\n".join(l for l in tfvars.splitlines() if not l.startswith("runner_base_image_digest")), "exactly the eight names"),
    ("R1m19_tfvars_expression", tfvars.replace('runner_location                = "hel1"', 'runner_location                = var.x'), "not a literal assignment"),
    ("R1m21_tfvars_secret_value", tfvars.replace('runner_server_type             = "cpx12"', 'runner_server_type             = "dp.st.stg.SYNTHETICfixture0000000000"'), "no secret-shaped value"),
]:
    joined = "\n".join(scan(files, text, sets_doc, root_text))
    results.append(("OK", f"mutation {label} caught") if expect in joined else ("FAIL", f"mutation {label}: expected {expect!r}, got {joined!r}"))

empty = scan({}, tfvars, sets_doc, root_text)
results.append(("OK", "mutation R1m20_empty_runner_file_set caught") if any("runner file set mismatch" in x for x in empty) else ("FAIL", "mutation R1m20_empty_runner_file_set not caught"))

# Guard 2 of #14450. The rows are built from the token block without the two attributes, so the first bump PR does not
# break them. Every red row must be red for its own rule only.
rot_viol = scan_rotation(files.get("runner-access.tf", ""), sets_doc.get("sets", {}))
results.append(("OK", "G2 token rotation: pinned set and literal attributes") if not rot_viol
               else ("FAIL", "G2 token rotation: " + "; ".join(rot_viol)))
TOKEN_HEADER = 'resource "cloudflare_zero_trust_access_service_token" "factory_runner" {\n'
access_text = files.get("runner-access.tf", "")
tok_start = access_text.index(TOKEN_HEADER)
tok_end = access_text.index("\n}\n", tok_start)
tok_block = re.sub(r"(?m)^  (?:client_secret_version|previous_client_secret_expires_at) .*\n", "", access_text[tok_start:tok_end])
tok_name = re.search(r'(?m)^  name +=.*\n', tok_block).group(0)
rot_sets = sets_doc.get("sets", {})
rot_rows = rot_sets.get("token-rotation", [])


def tok_with(lines):
    return access_text[:tok_start] + tok_block.replace(tok_name, tok_name + lines, 1) + access_text[tok_end:]


def rot_with(rows):
    return {**rot_sets, "token-rotation": rows}


UTC = '  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"\n'
for label, text, sets, expect in (
    ("G2m1_set_loses_its_doppler_row", tok_with(""), rot_with(rot_rows[:1]), "token-rotation must hold exactly"),
    ("G2m2_set_gains_the_client_id", tok_with(""),
     rot_with(rot_rows + [{"address": "doppler_secret.runner_worker_access_client_id[0]", "actions": ["update"]}]), "token-rotation must hold exactly"),
    ("G2m3_computed_expiry", tok_with('  client_secret_version = 2\n  previous_client_secret_expires_at = timeadd(timestamp(), "24h")\n'),
     rot_sets, "previous_client_secret_expires_at must be"),
    ("G2m4_expiry_with_an_offset", tok_with('  client_secret_version = 2\n  previous_client_secret_expires_at = "2027-11-01T00:00:00+02:00"\n'),
     rot_sets, "previous_client_secret_expires_at must be"),
    ("G2m5_version_from_a_variable", tok_with("  client_secret_version = var.runner_secret_generation\n" + UTC), rot_sets,
     "client_secret_version must be an integer literal"),
    ("G2m6_token_action_becomes_a_replace", tok_with(""),
     rot_with([{**r, "actions": ["create", "delete"]} if r["address"].startswith("cloudflare_") else r for r in rot_rows]), "token-rotation must hold exactly"),
    ("G2m7_token_block_renamed", access_text.replace(TOKEN_HEADER, TOKEN_HEADER.replace('"factory_runner"', '"factory_runner_2"')), rot_sets, "was found 0 times"),
    ("G2m9_another_set_updates_the_token", tok_with(""), {**rot_sets, "generation-rotation": rot_sets["generation-rotation"] + rot_rows[:1]},
     "generation-rotation updates the runner token"),
    ("G2m8_must_pass_version_3_and_a_comment_naming_timestamp", tok_with("  # never timestamp()\n  client_secret_version = 3\n" + UTC), rot_sets, None),
):
    got = scan_rotation(text, sets)
    good = not got if expect is None else len(got) == 1 and expect in got[0]
    results.append(("OK", f"mutation {label} {'admitted' if expect is None else 'caught'}") if good
                   else ("FAIL", f"mutation {label}: expected {expect!r}, got {got!r}"))

for status, msg in results:
    print(f"{status}\t{msg}")
PY
)" || RCS_R1_OUT="FAIL	R1 scanner crashed"
rcs_emit <<<"$RCS_R1_OUT"

# --- R6. pins (no terraform needed) -----------------------------------------
rcs_default_digest="$(sed -n '/^variable "runner_base_image_digest"/,/^}/p' "$INFRA_DIR/runner-variables.tf" | sed -n 's/^  default[[:space:]]*= "\(sha256:[0-9a-f]\{64\}\)"$/\1/p')"
rcs_web_digests="$(grep -oE 'node:24-trixie-slim@sha256:[0-9a-f]{64}' "$RCS_REPO_ROOT/apps/web-platform/Dockerfile" | sed 's/^node:24-trixie-slim@//' | LC_ALL=C sort -u)"
if [[ -n "$rcs_default_digest" && "$(printf '%s\n' "$rcs_web_digests" | grep -c .)" -eq 1 && "$rcs_default_digest" == "$rcs_web_digests" ]]; then
  ok "runner: T2 parity: runner_base_image_digest default equals apps/web-platform/Dockerfile's node:24 digest"
else
  bad "runner: T2 parity: runner_base_image_digest default ($rcs_default_digest) differs from apps/web-platform/Dockerfile ($rcs_web_digests)"
fi
rcs_tfvars_digest="$(sed -n 's/^runner_base_image_digest[[:space:]]*= "\(sha256:[0-9a-f]\{64\}\)"$/\1/p' "$INFRA_DIR/runner.auto.tfvars")"
if [[ -n "$rcs_tfvars_digest" && "$rcs_tfvars_digest" != "$rcs_default_digest" ]]; then
  printf 'note runner: runner.auto.tfvars digest differs from the variable default: bring it up to the default at the next attended host replace (runbook section 3)\n'
fi
rcs_commit="$(sed -n 's/^runner_commit_sha[[:space:]]*= "\([0-9a-f]\{40\}\)"$/\1/p' "$INFRA_DIR/runner.auto.tfvars")"
if grep -Eq '^runner_commit_sha[[:space:]]*= null$' "$INFRA_DIR/runner.auto.tfvars"; then
  ok "runner: F20: committed runner_commit_sha is null (no host stage yet)"
elif [[ -n "$rcs_commit" ]]; then
  if ! git -C "$RCS_REPO_ROOT" rev-parse --verify --quiet origin/main >/dev/null; then
    bad "runner: F20: origin/main is not available to check the committed runner_commit_sha's ancestry (fetch main)"
  elif git -C "$RCS_REPO_ROOT" merge-base --is-ancestor "$rcs_commit" origin/main 2>/dev/null; then
    ok "runner: F20: committed runner_commit_sha is an ancestor of origin/main"
  else
    bad "runner: F20: committed runner_commit_sha is not an ancestor of origin/main"
  fi
else
  bad "runner: F20: runner_commit_sha in runner.auto.tfvars is neither null nor a 40-hex commit"
fi

printf 'note runner: closed-sets static rows ran: %d\n' "$((pass + fail - RCS_CASES_START))"
if [[ $((pass + fail - RCS_CASES_START)) -lt "$RCS_MIN_STATIC" ]]; then
  printf 'GUARD FAIL: runner-closed-sets.sh static section ran %d cases, expected >= %d\n' "$((pass + fail - RCS_CASES_START))" "$RCS_MIN_STATIC" >&2
  exit 1
fi
if [[ "$GUARD_ONLY" -eq 1 ]]; then
  printf 'note runner: --guard-only: Terraform-backed rows R2-R5 not run\n'
  return 0 2>/dev/null || exit 0
fi
if ! command -v terraform >/dev/null 2>&1; then
  bad "runner: terraform not installed: R2-R5 not run"
  return 0 2>/dev/null || exit 0
fi

# --- R2. Guard 3: terraform graph is the authority ---------------------------
assert_fixture_dir "$INFRA_DIR"
RCS_GRAPH_DIR="$RCS_WORK/graph/infra"
mkdir -p "$RCS_GRAPH_DIR"
ln -s "$INFRA_DIR/../worker" "$RCS_WORK/graph/worker"
cp "$INFRA_DIR"/*.tf "$INFRA_DIR/.terraform.lock.hcl" "$INFRA_DIR/runner-cloud-init.yml" "$RCS_GRAPH_DIR/"
# The s3 backend needs credentials to initialise; an override file swaps in a local backend for
# this throwaway copy only (override files merge over the backend block).
printf 'terraform {\n  backend "local" {}\n}\n' >"$RCS_GRAPH_DIR/zz_rcs_backend_override.tf"

rcs_graph_nodes() { # prints one node address per line, or returns non-zero
  local out
  out="$(cd "$RCS_GRAPH_DIR" && rcs_tf graph 2>/dev/null)" || return 1
  printf '%s\n' "$out" | sed -n 's/^  "\([^"]*\)" \[label=.*/\1/p' | LC_ALL=C sort -u
}

RCS_GUARD3_EXPECTED_NODES="$(LC_ALL=C sort <<'EOF'
cloudflare_dns_record.factory_runner
cloudflare_queue.factory_compounding_dlq_eu
cloudflare_queue.factory_compounding_eu
cloudflare_queue_consumer.factory_compounding_eu
cloudflare_r2_bucket.factory_artifact_store_eu
cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu
cloudflare_workers_custom_domain.factory_dispatch_sink
cloudflare_workers_script.factory_dispatch_sink
cloudflare_workers_script.factory_orchestrator
cloudflare_workers_script_subdomain.factory_dispatch_sink
cloudflare_workers_script_subdomain.factory_orchestrator
cloudflare_workflow.factory_run
cloudflare_workflow.runner_purge
cloudflare_zero_trust_access_application.factory_runner
cloudflare_zero_trust_access_application.factory_staging_dispatch
cloudflare_zero_trust_access_policy.factory_runner
cloudflare_zero_trust_access_policy.factory_staging_dispatch
cloudflare_zero_trust_access_service_token.factory_runner
cloudflare_zero_trust_access_service_token.factory_staging_dispatch
cloudflare_zero_trust_tunnel_cloudflared.factory_runner
cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner
data.cloudflare_zero_trust_organization.factory_runner
data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner
doppler_config.factory_staging
doppler_environment.factory_runner_stg
doppler_project.factory_runner
doppler_secret.callback_hmac_secret
doppler_secret.cf_account_id
doppler_secret.dispatch_hmac_secret
doppler_secret.factory_supabase_service_role_key
doppler_secret.factory_supabase_url
doppler_secret.main_guard_internal_secret
doppler_secret.privacy_hmac_secret
doppler_secret.repair_attestation_secret
doppler_secret.runner_callback_hmac_secret
doppler_secret.runner_dispatch_hmac_secret
doppler_secret.runner_luks_key
doppler_secret.runner_tunnel_token
doppler_secret.runner_worker_access_client_id
doppler_secret.runner_worker_access_client_secret
doppler_secret.runner_worker_dispatch_hmac_secret
doppler_secret.staging_access_client_id
doppler_secret.staging_access_client_secret
doppler_secret.staging_dispatch_url
doppler_secret.worker_origin
hcloud_firewall.factory_runner
hcloud_server.factory_runner
hcloud_volume.factory_runner_state
hcloud_volume_attachment.factory_runner_state
random_id.runner_tunnel_secret
random_password.callback_hmac_secret
random_password.dispatch_hmac_secret
random_password.main_guard_internal_secret
random_password.privacy_hmac_secret
random_password.repair_attestation_secret
random_password.runner_dispatch_hmac_secret
random_password.runner_luks_key
terraform_data.runner_guard
terraform_data.runner_host_inputs
EOF
)"

# Guard 3 verdict over a node list: prints "" (clean) or the violation.
rcs_guard3_verdict() {
  local nodes="$1" hits
  if [[ "$(printf '%s\n' "$nodes" | grep -c .)" -eq 0 ]]; then
    printf 'graph emitted zero resource nodes (vacuity)'
    return
  fi
  hits="$(printf '%s\n' "$nodes" | grep -E '(^|\.)doppler_service_token\.|^data\.doppler_secrets?\.' || true)"
  if [[ -n "$hits" ]]; then
    printf 'forbidden D2 node(s): %s' "$(printf '%s' "$hits" | tr '\n' ' ')"
    return
  fi
  hits="$(printf '%s\n' "$nodes" | grep -Ei 'snapshot|backup' || true)"
  if [[ -n "$hits" ]]; then
    printf 'no snapshot or backup resource may exist (D7): %s' "$(printf '%s' "$hits" | tr '\n' ' ')"
    return
  fi
  printf ''
}

if (cd "$RCS_GRAPH_DIR" && rcs_tf init -backend=false -input=false -no-color >"$RCS_WORK/graph-init.log" 2>&1) \
  && (cd "$RCS_GRAPH_DIR" && rcs_tf init -input=false -no-color >>"$RCS_WORK/graph-init.log" 2>&1); then
  RCS_NODES="$(rcs_graph_nodes || true)"
  v="$(rcs_guard3_verdict "$RCS_NODES")"
  if [[ -z "$v" ]]; then ok "runner: Guard 3: terraform graph shows no doppler_service_token and no doppler_secret(s) data source"; else bad "runner: Guard 3: $v"; fi
  if [[ "$RCS_NODES" == "$RCS_GUARD3_EXPECTED_NODES" ]]; then
    ok "runner: terraform graph address set equals the committed closed set ($(printf '%s\n' "$RCS_NODES" | grep -c .) nodes)"
  else
    bad "runner: terraform graph address set drifted: $(LC_ALL=C comm -3 <(printf '%s\n' "$RCS_NODES") <(printf '%s\n' "$RCS_GUARD3_EXPECTED_NODES") | tr '\n\t' ' ')"
  fi

  # Mutation rows (Guard 3 matrix). Each writes one extra file into the throwaway copy.
  rcs_guard3_mutation() { # $1 label, $2 file name, $3 content, $4 expect: RED|PASS
    local label="$1" f="$2" content="$3" want="$4" nodes verdict
    printf '%s' "$content" >"$RCS_GRAPH_DIR/$f"
    nodes="$(rcs_graph_nodes || printf '')"
    rm -f "$RCS_GRAPH_DIR/$f"
    verdict="$(rcs_guard3_verdict "$nodes")"
    if [[ "$want" == RED && -n "$verdict" ]] || [[ "$want" == PASS && -z "$verdict" ]]; then
      ok "runner: Guard 3 mutation $label ($want)"
    else
      bad "runner: Guard 3 mutation $label expected $want, got '${verdict:-clean}'"
    fi
  }
  rcs_guard3_mutation "G3m1_service_token_resource" "zz_m1.tf" \
    $'resource "doppler_service_token" "x" {\n  project = "soleur-factory-runner"\n  config  = "stg"\n  name    = "x"\n  access  = "read"\n}\n' RED
  rcs_guard3_mutation "G3m3_secrets_data_second_file" "zz_m3.tf" \
    $'data "doppler_secrets" "x" {\n  project = "soleur-factory-runner"\n  config  = "stg"\n}\n' RED
  rcs_guard3_mutation "G3m4_tf_json_spelling" "zz_m4.tf.json" \
    '{"data": {"doppler_secret": {"x": {"project": "soleur-factory-runner", "config": "stg", "name": "X"}}}}' RED
  rcs_guard3_mutation "G3m5_comment_spanning_heredoc" "zz_m5.tf" \
    $'locals {\n  rcs_m5 = <<-EOT\n  /* not a comment inside a heredoc\n  EOT\n}\n\nresource "doppler_service_token" "y" { # */\n  project = "soleur-factory-runner"\n  config  = "stg"\n  name    = "y"\n  access  = "read"\n}\n' RED
  rcs_guard3_mutation "G3m6_comment_line_mentions_it" "zz_m6.tf" \
    $'# resource "doppler_service_token" "z" is forbidden here (ADR-352 D2)\n' PASS
  rcs_guard3_mutation "G3m7_hcloud_snapshot_resource" "zz_m7.tf" \
    $'resource "hcloud_snapshot" "s" {\n  server_id = 1\n}\n' RED
  v="$(rcs_guard3_verdict "")"
  if [[ -n "$v" ]]; then ok "runner: Guard 3 mutation G3m2_zero_nodes_vacuity (RED)"; else bad "runner: Guard 3 mutation G3m2_zero_nodes_vacuity not caught"; fi
else
  bad "runner: Guard 3: terraform init of the throwaway graph copy failed"
  sed -n '1,20p' "$RCS_WORK/graph-init.log" >&2
fi

# --- R3. F8 real-provider fixture --------------------------------------------
assert_fixture_dir "$INFRA_DIR"
assert_fixture_dir "$RCS_DIR"
RCS_F8="$RCS_WORK/f8"
mkdir -p "$RCS_F8"
cp "$RCS_DIR/fixtures/hcloud-null-token/main.tf" "$INFRA_DIR/.terraform.lock.hcl" "$RCS_F8/"
RCS_F8_PROVIDERS="$(python3 -I - "$INFRA_DIR/main.tf" "$RCS_DIR/fixtures/hcloud-null-token/main.tf" <<'PY'
import re
import sys


def blocks(path):
    text = open(path).read()
    found = {}
    for m in re.finditer(r'^provider "(cloudflare|hcloud)" \{\n(.*?)^\}', text, re.M | re.S):
        body = "\n".join(l.strip() for l in m.group(2).splitlines() if l.strip() and not l.strip().startswith("#"))
        alias = re.search(r'^alias\s*=\s*"([a-z_]+)"', body, re.M)
        found[(m.group(1), alias.group(1) if alias else None)] = re.sub(r"\s+", " ", body)
    return found


root, fix = blocks(sys.argv[1]), blocks(sys.argv[2])
keys = [("hcloud", None), ("cloudflare", "dns")]
print("OK" if all(k in root and k in fix and root[k] == fix[k] for k in keys) else "FAIL")
PY
)"
if [[ "$RCS_F8_PROVIDERS" == OK ]]; then
  ok "runner: F8 fixture provider blocks (hcloud, cloudflare.dns) equal the root's main.tf"
else
  bad "runner: F8 fixture provider blocks drifted from the root's main.tf"
fi
rcs_f8_plan() { # $1 label; remaining: NAME=VALUE environment for the plan. Echo rc, log in $RCS_F8/<label>.log
  local label="$1"
  shift
  (cd "$RCS_F8" && rcs_tf_env "$@" plan -input=false -no-color -lock=false -refresh=false >"$RCS_F8/$label.log" 2>&1)
}
rcs_tf_env() { # scrubbed env, then the given NAME=VALUE pairs, then terraform args
  local -a envs=()
  while [[ $# -gt 0 && "$1" == *=* ]]; do envs+=("$1"); shift; done
  (
    unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}" "${!HCLOUD_@}"
    if [[ ${#envs[@]} -gt 0 ]]; then export "${envs[@]}"; fi
    terraform "$@"
  )
}
if (cd "$RCS_F8" && rcs_tf init -input=false -no-color >"$RCS_F8/init.log" 2>&1); then
  if rcs_f8_plan none && grep -q 'Plan: 1 to add, 0 to change, 0 to destroy.' "$RCS_F8/none.log"; then
    ok "runner: F8 none: real hcloud provider plans clean with the token null and HCLOUD_TOKEN unset"
  else
    bad "runner: F8 none: plan failed with a null hcloud token"; sed -n '1,15p' "$RCS_F8/none.log" >&2
  fi
  if ! rcs_f8_plan access TF_VAR_runner_stage=access TF_VAR_runner_enabled=true \
    && grep -q 'runner_enabled requires TF_VAR_hcloud_token_factory' "$RCS_F8/access.log" \
    && ! grep -q 'Missing Hetzner Cloud API token' "$RCS_F8/access.log"; then
    ok "runner: F8 access: fails on the runner_guard precondition, not on the provider"
  else
    bad "runner: F8 access: expected the runner_guard refusal"; sed -n '1,15p' "$RCS_F8/access.log" >&2
  fi
  # The ambient token is assembled at runtime so no token-shaped literal sits in the file (gitleaks).
  RCS_SYN_CF_TOKEN="synthetic-ambient-token-$(printf '%016d' 0)"
  if rcs_f8_plan dns_unset && grep -q 'Plan: 1 to add' "$RCS_F8/dns_unset.log" \
    && rcs_f8_plan dns_ambient "CLOUDFLARE_API_TOKEN=$RCS_SYN_CF_TOKEN" && grep -q 'Plan: 1 to add' "$RCS_F8/dns_ambient.log"; then
    ok "runner: F8 cloudflare.dns alias at none with its token null plans with CLOUDFLARE_API_TOKEN unset and set"
  else
    bad "runner: F8 cloudflare.dns alias null-token plan failed (the alias then needs the F8 coalesce shape)"
  fi
  # Non-vacuity: without the coalesce placeholder the same plan must fail on the provider.
  sed 's/token = coalesce(var.hcloud_token_factory, format("%064d", 0))/token = var.hcloud_token_factory/' "$RCS_F8/main.tf" >"$RCS_F8/main.tf.m" && mv "$RCS_F8/main.tf.m" "$RCS_F8/main.tf"
  if ! rcs_f8_plan mutation_no_placeholder && grep -q 'Missing Hetzner Cloud API token' "$RCS_F8/mutation_no_placeholder.log"; then
    ok "runner: F8 mutation F8m1_drop_placeholder caught (the real provider refuses a null token)"
  else
    bad "runner: F8 mutation F8m1_drop_placeholder not caught (fixture would be vacuous)"
  fi
else
  bad "runner: F8 fixture terraform init failed"; sed -n '1,15p' "$RCS_F8/init.log" >&2
fi

# --- R4. cloud-init render at both arms --------------------------------------
RCS_RENDER="$RCS_WORK/render"
mkdir -p "$RCS_RENDER"
cp "$INFRA_DIR/runner-cloud-init.yml" "$RCS_RENDER/"
rcs_render() { # $1 token arm, $2 output file; prints the base64gzip length
  local tok="$1" out="$2" vars
  assert_fixture_dir "$out"
  vars="{ runner_doppler_read_token = \"$tok\", runner_commit_sha = \"0123456789abcdef0123456789abcdef01234567\", runner_base_image_digest = \"sha256:$(printf '0%.0s' {1..64})\", worker_origin = \"https://soleur-factory-orchestrator-staging.soleur.workers.dev\", betterstack_ingest_host = \"s000000.eu-central-1a.betterstackdata.com\", state_volume_id = \"100000001\" }"
  # base64 keeps the console's HCL quoting out of the bytes.
  (cd "$RCS_RENDER" && printf 'base64encode(templatefile("runner-cloud-init.yml", %s))\n' "$vars" | rcs_tf console) \
    | python3 -I -c 'import base64,sys; sys.stdout.write(base64.b64decode(sys.stdin.read().strip().strip(chr(34))).decode())' >"$out" || return 1
  (cd "$RCS_RENDER" && printf 'length(base64gzip(templatefile("runner-cloud-init.yml", %s)))\n' "$vars" | rcs_tf console)
}
cat >"$RCS_WORK/r4_check.py" <<'PY'
import re
import subprocess
import sys

path, token = sys.argv[1], sys.argv[2]
text = open(path).read()
v = []
try:
    import yaml
except ImportError:
    print("FAIL\tPyYAML is not available (python3 -I yaml.safe_load is required)")
    sys.exit(0)
doc = yaml.safe_load(text)
lines = text.split("\n")
KEYS = {"ssh_pwauth", "disable_root", "users", "swap", "package_update", "package_upgrade", "packages", "runcmd"}
if not isinstance(doc, dict) or set(doc) != KEYS:
    v.append(f"top-level keys {sorted(doc) if isinstance(doc, dict) else type(doc)} != closed set")
if lines[0] != "#cloud-config" or lines[1] != f"# FACTORY_RUNNER_DOPPLER_READ_TOKEN={token}":
    v.append("line 2 must carry exactly the read-token marker")
if text.count(token) != 1:
    v.append(f"the token value appears {text.count(token)} times (must be exactly once, on line 2)")
if doc.get("ssh_pwauth") is not False or doc.get("disable_root") is not True:
    v.append("ssh_pwauth false and disable_root true are required")
if doc.get("users") != [{"name": "root", "lock_passwd": True}]:
    v.append("users must lock root's password")
if set(doc.get("packages") or []) != {"cryptsetup", "curl", "docker.io", "git", "nftables"}:
    v.append(f"packages closed set mismatch: {doc.get('packages')}")
if "write_files" in doc:
    v.append("write_files is not allowed (the host gets its non-secret inputs on bootstrap.sh's env -i argv)")
if (doc.get("swap") or {}).get("size") != 0:
    v.append("swap.size must be 0 (no swap)")
rc = doc.get("runcmd") or []
if len(rc) != 5:
    v.append(f"runcmd must have 5 entries (got {len(rc)})")
SECRETISH = re.compile(r"dp\.st\.|TOKEN=|SECRET=|PASSWORD=|LUKS_KEY", re.I)
for i, entry in enumerate(rc):
    if not isinstance(entry, list) or entry[:3] != ["env", "-i", "PATH=/usr/sbin:/usr/bin:/sbin:/bin"]:
        v.append(f"runcmd[{i}] must be an argv list starting with env -i PATH=...")
        continue
    joined = "\n".join(str(x) for x in entry)
    for line in joined.split("\n"):  # split on newlines only
        if SECRETISH.search(line) or token in line:
            v.append(f"runcmd[{i}] carries a secret-shaped token on argv")
        if re.search(r"(^|[;&|]\s*)(\.|source)\s|set -a", line):
            v.append(f"runcmd[{i}] sources an env file")
    names = [x.split("=", 1)[0] for x in entry[2:] if isinstance(x, str) and re.match(r"^[A-Z_]+=", x)]
    allowed = {"PATH", "HOME", "GIT_TERMINAL_PROMPT", "FACTORY_RUNNER_REPO_URL", "FACTORY_RUNNER_COMMIT_SHA",
               "FACTORY_RUNNER_BASE_IMAGE_DIGEST", "FACTORY_RUNNER_VOLUME_ID", "FACTORY_RUNNER_WORKER_ORIGIN",
               "FACTORY_RUNNER_BETTERSTACK_INGEST_HOST"}
    if set(names) - allowed:
        v.append(f"runcmd[{i}] passes non-allowlisted env names {sorted(set(names) - allowed)}")
    if entry[-2:-1] == ["-c"] and entry[-3] == "sh":
        r = subprocess.run(["sh", "-n", "-c", entry[-1]], capture_output=True)
        if r.returncode != 0:
            v.append(f"runcmd[{i}] sh -n failed")
flat = [" ".join(str(x) for x in e) for e in rc if isinstance(e, list)]
if not any(f.endswith("passwd -l root") for f in flat):
    v.append("runcmd must run passwd -l root")
if not any("systemctl mask --now ssh.service ssh.socket" in f for f in flat):
    v.append("runcmd must mask sshd (ssh.service and ssh.socket)")
if not any(f.endswith("swapoff -a") for f in flat):
    v.append("runcmd must run swapoff -a")
clone = "\n".join(str(x) for x in rc[3]) if len(rc) > 3 else ""
for needle in ("git clone --quiet --filter=blob:none --no-checkout --single-branch --branch main --no-tags", "/opt/factory-runner/repo", "refs/heads/main", "merge-base --is-ancestor", "rev-parse HEAD"):
    if needle not in clone:
        v.append(f"clone step must contain {needle!r} (F20)")
if re.search(r"fetch[^\n;]*\$FACTORY_RUNNER_COMMIT_SHA", clone):
    v.append("clone step must never fetch by SHA (F20)")
last = rc[4] if len(rc) > 4 else []
want_last = ["env", "-i", "PATH=/usr/sbin:/usr/bin:/sbin:/bin", "HOME=/root",
             "FACTORY_RUNNER_COMMIT_SHA=0123456789abcdef0123456789abcdef01234567",
             "FACTORY_RUNNER_BASE_IMAGE_DIGEST=sha256:" + "0" * 64, "FACTORY_RUNNER_VOLUME_ID=100000001",
             "FACTORY_RUNNER_WORKER_ORIGIN=https://soleur-factory-orchestrator-staging.soleur.workers.dev",
             "FACTORY_RUNNER_BETTERSTACK_INGEST_HOST=s000000.eu-central-1a.betterstackdata.com",
             "/bin/bash", "/opt/factory-runner/repo/apps/factory-runner/host/bootstrap.sh"]
if last != want_last:
    v.append("the last runcmd entry must be exactly bootstrap.sh's INTERFACE invocation (five non-secret names, F22 origin)")
if re.search(r"cloudflared|vector", "\n".join(flat), re.I):
    v.append("cloud-init must not install cloudflared or Vector (bootstrap.sh owns the pinned artifacts)")
if "$${" in text or "%%{" in text:
    v.append("an unrendered template escape survived the render")
print("OK\tparsed: closed keys, token only on line 2, no swap, root locked, sshd masked, runcmd env -i census, F20 clone, bootstrap interface" if not v else "FAIL\t" + "; ".join(v))
PY
RCS_SYN_TOKEN="dp.st.stg.SYNTHETICfixtureToken000000000000"
for arm in UNMINTED "$RCS_SYN_TOKEN"; do
  label="sentinel"
  [[ "$arm" == UNMINTED ]] || label="synthetic-token"
  size="$(rcs_render "$arm" "$RCS_RENDER/$label.yml" 2>/dev/null || printf 'ERR')"
  if [[ "$size" =~ ^[0-9]+$ ]] && [[ "$size" -lt 32768 ]]; then
    ok "runner: NFR-2 cloud-init $label arm base64gzip=$size bytes < 32768"
  else
    bad "runner: NFR-2 cloud-init $label arm render/size failed ($size)"
    continue
  fi
  RCS_YAML_OUT="$(python3 -I "$RCS_WORK/r4_check.py" "$RCS_RENDER/$label.yml" "$arm")"
  while IFS=$'\t' read -r st msg; do
    if [[ "$st" == OK ]]; then ok "runner: R4 $label arm $msg"; else bad "runner: R4 $label arm $msg"; fi
  done <<<"$RCS_YAML_OUT"
done
if [[ -f "$RCS_RENDER/sentinel.yml" && -f "$RCS_RENDER/synthetic-token.yml" ]] \
  && [[ "$(sed "s/$RCS_SYN_TOKEN/UNMINTED/" "$RCS_RENDER/synthetic-token.yml")" == "$(cat "$RCS_RENDER/sentinel.yml")" ]]; then
  ok "runner: R4 the two arms differ only by the line-2 token (keyless render is token-independent)"
else
  bad "runner: R4 the two render arms differ beyond the token"
fi
# R4 mutation rows (cloud-init hardening, 4a.3): each edits the sentinel render and must go RED.
rcs_r4_mutation() { # $1 label, $2 python expression over `t` producing the mutated text
  local out
  python3 -I -c 'import sys; t=open(sys.argv[1]).read(); open(sys.argv[2], "w").write(eval(sys.argv[3]))' \
    "$RCS_RENDER/sentinel.yml" "$RCS_RENDER/m-$1.yml" "$2" 2>/dev/null || { bad "runner: R4 mutation $1 could not be built"; return; }
  if cmp -s "$RCS_RENDER/sentinel.yml" "$RCS_RENDER/m-$1.yml"; then bad "runner: R4 mutation $1 anchor not found"; return; fi
  out="$(python3 -I "$RCS_WORK/r4_check.py" "$RCS_RENDER/m-$1.yml" UNMINTED)"
  if [[ "$out" == FAIL* ]]; then ok "runner: R4 mutation $1 caught"; else bad "runner: R4 mutation $1 not caught"; fi
}
if [[ -f "$RCS_RENDER/sentinel.yml" ]]; then
  rcs_r4_mutation R4m1_ssh_pwauth_on 't.replace("ssh_pwauth: false", "ssh_pwauth: true")'
  rcs_r4_mutation R4m2_drop_root_lock 't.replace("    lock_passwd: true", "    lock_passwd: false")'
  rcs_r4_mutation R4m3_drop_passwd_l 't.replace("  - [env, -i, PATH=/usr/sbin:/usr/bin:/sbin:/bin, passwd, -l, root]\n", "")'
  rcs_r4_mutation R4m4_sshd_not_masked 't.replace("mask, --now, ssh.service, ssh.socket", "enable, ssh.service")'
  rcs_r4_mutation R4m5_swap_file 't.replace("  size: 0", "  size: 1073741824")'
  rcs_r4_mutation R4m6_entry_without_env_i 't.replace("  - [env, -i, PATH=/usr/sbin:/usr/bin:/sbin:/bin, swapoff, -a]", "  - [swapoff, -a]")'
  rcs_r4_mutation R4m7_token_on_argv 't.replace("    - HOME=/root\n    - FACTORY_RUNNER_COMMIT_SHA", "    - HOME=/root\n    - FACTORY_RUNNER_DOPPLER_READ_TOKEN=UNMINTED\n    - FACTORY_RUNNER_COMMIT_SHA", 1)'
  rcs_r4_mutation R4m8_fetch_by_sha 't.replace("fetch --quiet --filter=blob:none --no-tags origin refs/heads/main", "fetch --quiet --no-tags origin \"$FACTORY_RUNNER_COMMIT_SHA\"")'
  rcs_r4_mutation R4m9_worker_origin_dropped 't.replace("    - FACTORY_RUNNER_WORKER_ORIGIN=https://soleur-factory-orchestrator-staging.soleur.workers.dev\n", "")'
  rcs_r4_mutation R4m10_write_files_token_copy 't + "write_files:\n  - path: /root/token\n    content: UNMINTED\n"'
fi

# --- R5. Guard 1: runner-plan-shape.sh mutation matrix ----------------------
RCS_SHAPE="$INFRA_DIR/scripts/runner-plan-shape.sh"
RCS_PLANS="$RCS_WORK/plans"
mkdir -p "$RCS_PLANS"
# plan_from_set <set> [jq filter applied to the rows]: a synthesized plan JSON whose non-no-op rows
# are exactly the committed set, plus no-op rows for two untouched Gate 2 addresses. An update of the runner's Access token
# carries the fields that provider 5.30.0 plans for a version bump (captured 2026-12-26, item-3-evidence.md of #14450).
RCS_TOKEN='cloudflare_zero_trust_access_service_token.factory_runner[0]'
RCS_BUMP='{before: {client_secret_version: 1, previous_client_secret_expires_at: null, client_secret: "FAKE-SECRET-1"},
  after: {client_secret_version: 2, previous_client_secret_expires_at: "2027-11-01T00:00:00Z"},
  after_unknown: {client_secret: true, enabled: true, expires_at: true}}'
rcs_plan_from_set() {
  local set="$1" filter="${2:-.}"
  jq --arg s "$set" "{format_version: \"1.2\", terraform_version: \"1.17.3\", resource_changes: (
      [.sets[\$s][] | {address, mode: (if (.address | startswith(\"data.\")) then \"data\" else \"managed\" end), change: {actions}}
        | if .address == \"$RCS_TOKEN\" and .change.actions == [\"update\"] then .change += $RCS_BUMP else . end]
      + [{address: \"cloudflare_r2_bucket.factory_artifact_store_eu\", mode: \"managed\", change: {actions: [\"no-op\"]}},
         {address: \"doppler_config.factory_staging\", mode: \"managed\", change: {actions: [\"no-op\"]}}]
      | $filter)}" "$INFRA_DIR/runner-expected-sets.json"
}
rcs_shape_case() { # $1 label, $2 set, $3 plan file, $4 RED|PASS, [$5 text the output must hold]
  local rc=0
  bash "$RCS_SHAPE" "$3" "$2" >"$RCS_PLANS/$1.out" 2>&1 || rc=$?
  if { [[ "$4" == PASS && "$rc" -eq 0 ]] || [[ "$4" == RED && "$rc" -eq 1 ]]; } && grep -qF -- "${5:-}" "$RCS_PLANS/$1.out"; then
    ok "runner: Guard 1 $1 ($4)"
  else
    bad "runner: Guard 1 $1 expected $4, got rc=$rc"; sed -n '1,6p' "$RCS_PLANS/$1.out" >&2
  fi
}
# Every committed set but steady, read from the table, so a new set cannot miss its baseline row.
for s in $(jq -r '.sets | keys[] | select(. != "steady")' "$INFRA_DIR/runner-expected-sets.json"); do
  rcs_plan_from_set "$s" >"$RCS_PLANS/pass-$s.json"
  rcs_shape_case "baseline_${s}_matches_its_set" "$s" "$RCS_PLANS/pass-$s.json" PASS
done
rcs_plan_from_set access '. + [{address: "hcloud_firewall.factory_runner[0]", mode: "managed", change: {actions: ["create"]}}]' >"$RCS_PLANS/m1.json"
rcs_shape_case "G1m1_firewall_moved_to_access_gate" access "$RCS_PLANS/m1.json" RED
printf '{"format_version":"1.2","resource_changes":[]}\n' >"$RCS_PLANS/m2.json"
rcs_shape_case "G1m2_empty_resource_changes_vacuity" host "$RCS_PLANS/m2.json" RED
rcs_plan_from_set access 'map(if .change.actions == ["no-op"] then . else (.change.actions = ["no-op"]) end)' >"$RCS_PLANS/m2b.json"
rcs_shape_case "G1m2b_zero_compared_pairs_vacuity" access "$RCS_PLANS/m2b.json" RED
rcs_plan_from_set host '. + [{address: "hcloud_server.rogue[0]", mode: "managed", change: {actions: ["create"]}}]' >"$RCS_PLANS/m3.json"
rcs_shape_case "G1m3_second_unexpected_resource_in_A2" host "$RCS_PLANS/m3.json" RED
rcs_plan_from_set rollback-access-to-none '. + [{address: "hcloud_volume.factory_runner_state[0]", mode: "managed", change: {actions: ["delete"]}}]' >"$RCS_PLANS/m4.json"
rcs_shape_case "G1m4_volume_on_stage_gate_rollback_deletes_it" rollback-access-to-none "$RCS_PLANS/m4.json" RED
rcs_plan_from_set host '. + [{address: "data.cloudflare_zero_trust_organization.factory_runner[0]", mode: "data", change: {actions: ["no-op"]}}]' >"$RCS_PLANS/m6.json"
rcs_shape_case "G1m6_A2_with_create_attachment_and_no_op_rows" host "$RCS_PLANS/m6.json" PASS
rcs_plan_from_set host 'map(if .address == "hcloud_volume_attachment.factory_runner_state[0]" then .change.actions = ["delete","create"] else . end)' >"$RCS_PLANS/m7.json"
rcs_shape_case "G1m7_create_turned_into_replace" host "$RCS_PLANS/m7.json" RED
rcs_plan_from_set host 'map(if .address == "hcloud_firewall.factory_runner[0]" then .change.actions = ["forget"] else . end)' >"$RCS_PLANS/m8.json"
rcs_shape_case "G1m8_removed_block_forget" host "$RCS_PLANS/m8.json" RED
rcs_plan_from_set host 'map(if .address == "hcloud_firewall.factory_runner[0]" then .change.importing = {id: "1"} else . end)' >"$RCS_PLANS/m9.json"
rcs_shape_case "G1m9_import_row_refused" host "$RCS_PLANS/m9.json" RED
# unique: were the set itself widened to this row, the plan would equal it and this case would go red.
rcs_plan_from_set revert-worker '(. + [{address: "terraform_data.runner_guard[0]", mode: "managed", change: {actions: ["delete"]}}] | unique)' >"$RCS_PLANS/m11.json"
rcs_shape_case "G1m11_revert_worker_also_deletes_a_runner_owned_resource" revert-worker "$RCS_PLANS/m11.json" RED
# In-place rotation of the runner's Access token (#14450): the pairs alone would admit a version decrease.
rcs_bump() { # $1 version before, $2 after (JSON): a filter that sets the two versions of the token row
  printf 'map(if .address == "%s" then .change.before.client_secret_version = %s | .change.after.client_secret_version = %s else . end)' "$RCS_TOKEN" "$1" "$2"
}
rcs_plan_from_set token-rotation 'map(select(.address != "doppler_secret.runner_worker_access_client_secret[0]"))' >"$RCS_PLANS/t1.json"
rcs_shape_case "G1t1_rotation_without_its_doppler_row" token-rotation "$RCS_PLANS/t1.json" RED 'missing: doppler_secret.runner_worker_access_client_secret[0] update'
rcs_plan_from_set token-rotation "$(rcs_bump 2 1)" >"$RCS_PLANS/t2.json"
rcs_shape_case "G1t2_version_goes_down" token-rotation "$RCS_PLANS/t2.json" RED 'client_secret_version must rise: 2 to 1'
rcs_plan_from_set token-rotation "$(rcs_bump 2 2)" >"$RCS_PLANS/t3.json"
rcs_shape_case "G1t3_version_stays" token-rotation "$RCS_PLANS/t3.json" RED 'client_secret_version must rise: 2 to 2'
rcs_plan_from_set token-rotation "$(rcs_bump null 2)" >"$RCS_PLANS/t4a.json"
rcs_shape_case "G1t4a_no_version_before" token-rotation "$RCS_PLANS/t4a.json" RED 'client_secret_version must rise: not-a-number to 2'
rcs_plan_from_set token-rotation "$(rcs_bump 1 '"2"')" >"$RCS_PLANS/t4b.json"
rcs_shape_case "G1t4b_version_after_is_a_string" token-rotation "$RCS_PLANS/t4b.json" RED 'client_secret_version must rise: 1 to not-a-number'
rcs_secret() { # $1 jq edit of the Doppler row's change, which starts as the provider plans it: a filter
  printf 'map(if .address == "doppler_secret.runner_worker_access_client_secret[0]" then .change += {before: {name: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET", value: "FAKE-SECRET-1", computed: "FAKE-SECRET-1", visibility: "masked"}, after: {name: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET", visibility: "masked"}, after_unknown: {value: true, computed: true}} | .change |= (%s) else . end)' "$1"
}
rcs_plan_from_set token-rotation "$(rcs_bump 2 4) | $(rcs_secret .) | map(.change.after_unknown.name = true) | reverse" >"$RCS_PLANS/t6.json"
rcs_shape_case "G1t6_two_versions_up_more_computed_keys_reversed_rows" token-rotation "$RCS_PLANS/t6.json" PASS
# The rule keys on the address, not on the set name: a table whose host set also holds the token update.
mkdir -p "$RCS_WORK/rot/scripts"
cp "$RCS_SHAPE" "$RCS_WORK/rot/scripts/"
jq --arg a "$RCS_TOKEN" '.sets.host += [{address: $a, actions: ["update"]}]' "$INFRA_DIR/runner-expected-sets.json" >"$RCS_WORK/rot/runner-expected-sets.json"
rcs_plan_from_set host ". + [{address: \"$RCS_TOKEN\", mode: \"managed\", change: ({actions: [\"update\"]} + $RCS_BUMP)}] | $(rcs_bump 2 1)" >"$RCS_PLANS/t5.json"
RCS_SHAPE_REAL="$RCS_SHAPE"
RCS_SHAPE="$RCS_WORK/rot/scripts/runner-plan-shape.sh"
rcs_shape_case "G1t5_another_set_that_holds_the_token_update" host "$RCS_PLANS/t5.json" RED 'client_secret_version must rise: 2 to 1'
RCS_SHAPE="$RCS_SHAPE_REAL"
# The pairs and the version alone would admit a plan that also changes another attribute, which no caller prints.
rcs_plan_from_set token-rotation 'map(if .change.before then .change.before.duration = "8760h" | .change.after.duration = "1h" else . end)' >"$RCS_PLANS/t7.json"
rcs_shape_case "G1t7_rotation_also_changes_the_duration" token-rotation "$RCS_PLANS/t7.json" RED "not: $RCS_TOKEN duration"
rcs_plan_from_set token-rotation "$(rcs_secret '.after.visibility = "unmasked" | .after.value = "FAKE-SECRET-9" | del(.after_unknown.value)')" >"$RCS_PLANS/t8.json"
rcs_shape_case "G1t8_doppler_row_also_changes_its_visibility" token-rotation "$RCS_PLANS/t8.json" RED \
  'not: doppler_secret.runner_worker_access_client_secret[0] value, doppler_secret.runner_worker_access_client_secret[0] visibility'
rcs_plan_from_set token-rotation "$(rcs_secret '.after = "FAKE-SECRET-9"')" >"$RCS_PLANS/t9.json"
rcs_shape_case "G1t9_doppler_row_that_cannot_be_read" token-rotation "$RCS_PLANS/t9.json" RED 'could not be read from the plan'
if grep -q 'not: ' "$RCS_PLANS/G1t8_doppler_row_also_changes_its_visibility.out" && ! grep -l 'FAKE-SECRET' "$RCS_PLANS"/*.out >&2; then
  ok "runner: Guard 1 G1t10_no_verdict_holds_a_value"
else
  bad "runner: Guard 1 G1t10: a verdict holds a value of the plan"
fi
printf 'not json\n' >"$RCS_PLANS/m10.json"
rcs_shape_case "G1m10_unparseable_plan" host "$RCS_PLANS/m10.json" RED
jq -n '{format_version: "1.2", configuration: {root_module: {resources: []}}, resource_changes: [{address: "cloudflare_workers_script.factory_orchestrator", mode: "managed", type: "cloudflare_workers_script", change: {actions: ["update"]}}, {address: "hcloud_server.factory_runner[0]", mode: "managed", type: "hcloud_server", change: {actions: ["no-op"]}}]}' >"$RCS_PLANS/s1.json"
rcs_shape_case "G1s1_steady_allows_non_runner_change" steady "$RCS_PLANS/s1.json" PASS
jq -n '{format_version: "1.2", resource_changes: [{address: "terraform_data.runner_host_inputs[0]", mode: "managed", type: "terraform_data", change: {actions: ["update"]}}, {address: "hcloud_server.factory_runner[0]", mode: "managed", type: "hcloud_server", change: {actions: ["delete","create"]}}]}' >"$RCS_PLANS/s2.json"
rcs_shape_case "G1s2_steady_refuses_unattended_host_replace" steady "$RCS_PLANS/s2.json" RED

# Row 5 (harness): a REAL `terraform show -json` of a mocked root, against a sandbox copy of the
# shape script whose sibling table is synthetic. Must-PASS first, then one renamed address goes RED.
RCS_R5="$RCS_WORK/row5"
mkdir -p "$RCS_R5/root" "$RCS_R5/sandbox/scripts"
cp "$RCS_SHAPE" "$RCS_R5/sandbox/scripts/"
printf '%s\n' '{"runner_owned": ["terraform_data.alpha"], "sets": {"host": [{"address": "terraform_data.alpha[0]", "actions": ["create"]}, {"address": "terraform_data.beta", "actions": ["create"]}], "steady": []}}' >"$RCS_R5/sandbox/runner-expected-sets.json"
rcs_r5_plan() { # $1 name of the second resource
  printf 'resource "terraform_data" "alpha" {\n  count = 1\n  input = "a"\n}\n\nresource "terraform_data" "%s" {\n  input = "b"\n}\n' "$1" >"$RCS_R5/root/main.tf"
  (cd "$RCS_R5/root" && rm -f p.tfplan && rcs_tf init -input=false -no-color >/dev/null 2>&1 && rcs_tf plan -input=false -no-color -lock=false -out=p.tfplan >/dev/null 2>&1 && rcs_tf show -json p.tfplan >"$RCS_R5/$1.json")
}
if rcs_r5_plan beta && rcs_r5_plan gamma; then
  RCS_SHAPE_SAVED="$RCS_SHAPE"
  RCS_SHAPE="$RCS_R5/sandbox/scripts/runner-plan-shape.sh"
  rcs_shape_case "G1m5_harness_real_show_json_baseline" host "$RCS_R5/beta.json" PASS
  rcs_shape_case "G1m5_harness_real_show_json_renamed_address" host "$RCS_R5/gamma.json" RED
  RCS_SHAPE="$RCS_SHAPE_SAVED"
else
  bad "runner: Guard 1 row 5: could not produce a real terraform show -json plan"
fi

rcs_cleanup
trap - EXIT
printf 'note runner: closed-sets rows ran: %d\n' "$((pass + fail - RCS_CASES_START))"
if [[ $((pass + fail - RCS_CASES_START)) -lt "$RCS_MIN_TOTAL" ]]; then
  printf 'GUARD FAIL: runner-closed-sets.sh ran %d cases, expected >= %d\n' "$((pass + fail - RCS_CASES_START))" "$RCS_MIN_TOTAL" >&2
  exit 1
fi
